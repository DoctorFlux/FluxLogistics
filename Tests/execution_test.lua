local eventFrame
function CreateFrame()
    return {
        registered = {},
        unitRegistered = {},
        RegisterEvent = function(self, name) self.registered[name] = true end,
        RegisterUnitEvent = function(self, name, unit)
            if name == "UNIT_SPELLCAST_FAILED_QUIET" then return false end
            self.unitRegistered[name] = unit
            return true
        end,
        SetScript = function(self, _, fn)
            self.onEvent = fn
            if self.registered.TRADE_SKILL_CRAFT_BEGIN then eventFrame = self end
        end,
    }
end

local now, timers = 0, {}
local function schedule(seconds, fn)
    local timer = {at = now + seconds, run = fn, Cancel = function(self) self.cancelled = true end}
    timers[#timers + 1] = timer
    return timer
end
C_Timer = {After = schedule, NewTimer = schedule}
C_TradeSkillUI = {GetRemainingRecasts = function() return 0 end}
local function advance(seconds)
    now = now + seconds
    repeat
        local index
        for i, timer in ipairs(timers) do
            if timer.at <= now and (not index or timer.at < timers[index].at) then index = i end
        end
        if not index then return end
        local timer = table.remove(timers, index)
        if not timer.cancelled then timer.run() end
    until false
end
local function event(name, ...)
    eventFrame.onEvent(eventFrame, name, ...)
end

local FC = {target = "forever", version = "0.2.32-fixture",
    state = {characterKey = "actor-A", build = 16001, clientBuild = 71037}}
function FC:Emit() end
function FC:On() end
local function loadModule(module)
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
loadModule("Locale")
loadModule("CraftOutput")
loadModule("Planner")
loadModule("Queue")
local saved = {}
assert(FC.Queue.Initialize(saved))

local function accept(id, profession, executions, stamp)
    local outputID = 1000 + id
    local plan = {status = "ready", revision = stamp, rootRecipeId = id, rootItemID = outputID,
        tree = {itemID = outputID, required = executions * 2, source = "Make", children = {}},
        tasks = {{taskId = "t1", recipeId = id, professionId = profession,
            outputItemID = outputID, outputKind = "item", yield = 2, outputQuantity = executions * 2,
            executions = executions, recipeRevision = 1, dependencies = {}, inputs = {}}},
        requirements = {}, summary = {output = executions * 2}}
    return assert(FC.Queue.Accept(plan, function() return plan end))
end

local craftCalls, switches, proposedBatch, nativeLimit = 0, 0
local open, sourceCounter = 171, 1
local output, recipes = {}, {}
local mode = "complete"
FC.InventoryAdapter = {
    GetStatus = function() return {reliable = true} end,
    Count = function(id) return output[id] or 0 end,
    GetRevision = function() return "bags:1" end,
    Snapshot = function(items)
        local result = {}
        for _, id in ipairs(items) do result[id] = output[id] or 0 end
        return result
    end,
}
FC.Catalog = {
    Refresh = function() end,
    Snapshot = function() return {recipesById = recipes} end,
}
local function recipe(id, profession)
    local row = {id = id, recipeID = id, professionId = profession,
        outputItemID = 1000 + id, outputKind = "item", yield = 2, learned = true, revision = 1}
    recipes[id] = row
    return row
end
local watchedTask
FC.Clients = {
    CurrentProfessionID = function() return open, sourceCounter end,
    SwitchProfession = function(id)
        assert(id == 197)
        switches = switches + 1
        return true
    end,
    Resolve = function(task)
        if mode == "legacy" then return {kind = "classic", index = 1, maxYield = 2} end
        return {kind = "forever", recipeID = task.recipeId, maxYield = mode == "variable" and 3 or 2}
    end,
    Craft = function(task, _, batch, beforeClick)
        craftCalls = craftCalls + 1
        watchedTask = task
        proposedBatch = batch
        if mode == "disabled" then return false, "native output bags are full" end
        if mode == "changed-stock" then
            output[9001] = 0
            assert(not beforeClick(batch), "carried stock changed after craft preparation")
            return false, "queue intent was rejected"
        end
        if mode == "changed-session" then
            sourceCounter = sourceCounter + 1
            assert(not beforeClick(batch), "same-profession source changed after preparation")
            return false, "queue intent was rejected"
        end
        if nativeLimit then batch = math.min(batch, nativeLimit) end
        assert(beforeClick(batch), "intent was not persisted before native click")
        if task.status ~= "in_flight" then
            local newest = FC.Queue.GetJobs()[#FC.Queue.GetJobs()]
            assert(newest.goal.directCraft and newest.tasks[1].recipeId == task.recipeId
                and newest.tasks[1].executions >= batch and newest.tasks[1].status == "in_flight")
            assert(#newest.requirements == 0 and not newest.goal.autoBuyVendor)
            task, watchedTask = newest.tasks[1], newest.tasks[1]
        end
        if mode == "unsubmitted" then return false, "native form changed", "not_submitted" end
        if mode == "click-error" then error("native handler raised after an attempted click") end
        if mode == "legacy" then
            output[task.outputItemID] = 2
            event("UNIT_SPELLCAST_SUCCEEDED", "party1", "foreign-guid", task.recipeId)
            event("UNIT_SPELLCAST_SUCCEEDED", "player", "unrelated-guid", 999)
            assert(task.status == "in_flight", "unrelated Classic spell credited the output")
            event("UNIT_SPELLCAST_SUCCEEDED", "player", "legacy-cast-guid", task.recipeId)
            return true, nil, batch
        end
        if mode == "complete" then
            event("TRADE_SKILL_CRAFT_BEGIN", 999)
            event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = task.outputItemID, quantity = 2, operationID = 98})
            assert(not task.evidence.sawCraftEvent, "a same-item result without the exact craft begin was misattributed")
        end
        event("TRADE_SKILL_CRAFT_BEGIN", task.recipeId)
        if mode ~= "no-cast" then
            event("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-spell-guid-" .. craftCalls, task.recipeId)
        end
        assert(not task.evidence.sawCraftEvent, "Forever credited both a spell and an output result")
        if mode == "complete" or mode == "partial" or mode == "variable" then
            local previous = task.completedExecutions or 0
            local completed = mode == "complete" and batch or 1
            local actual = mode == "variable" and 3 or 2 * completed
            local result = {itemID = task.outputItemID, quantity = actual, operationID = 99}
            event("TRADE_SKILL_ITEM_CRAFTED_RESULT", result)
            event("TRADE_SKILL_ITEM_CRAFTED_RESULT", result)
            assert(task.evidence.matchedExecutions == completed, "duplicate operation was credited twice")
            assert(FC.Queue.VisibleCompletedExecutions(task) == previous + completed and task.completedExecutions == previous,
                "the native result updates the visible count before the carried snapshot settles")
            output[task.outputItemID] = (output[task.outputItemID] or 0) + actual
            event("BAG_UPDATE_DELAYED")
        end
        return true, nil, batch
    end,
}
loadModule("Execution")

assert(eventFrame.unitRegistered.UNIT_SPELLCAST_SUCCEEDED == "player"
    and not eventFrame.registered.UNIT_SPELLCAST_SUCCEEDED and eventFrame.registered.UNIT_SPELLCAST_FAILED_QUIET,
    "cast events should prefer native player filtering with a legacy fallback")
for _ = 1, 10 do
    event("BAG_UPDATE_DELAYED")
    event("PLAYER_REGEN_ENABLED")
    FC.Execution.InventoryChanged({reliable = true}, {regions = {mail = true}})
end
assert(#timers == 0, "background events cannot schedule craft recovery without work to review")

do
    local oldOn, oldEmit, oldExecution, oldFrame = FC.On, FC.Emit, FC.Execution, eventFrame
    local oldStart, oldRefresh, oldResample = FC.InventoryAdapter.Start, FC.Catalog.Refresh, FC.Catalog.RefreshStoredOutput
    local oldReady = FC.state.ready
    local start, order, possible = nil, {}, 1
    FC.state.ready = true
    function FC:On(name, callback)
        if name == "READY" then start = callback end
    end
    FC.InventoryAdapter.Start = function() end
    FC.Catalog.RefreshStoredOutput = function()
        order[#order + 1] = "sample"
        possible = 2
    end
    FC.Catalog.Refresh = function()
        order[#order + 1] = "closed book"
        return false
    end
    function FC:Emit(name)
        if name == "PROFESSION_CHANGED" then order[#order + 1] = "publish " .. possible end
    end
    local oldTarget = FC.target
    for _, target in ipairs({"forever", "era", "anniversary"}) do
        FC.target = target
        start, order, possible = nil, {}, 1
        loadModule("Execution")
        assert(start, "startup registers an initialized catalog callback")
        start()
        assert(table.concat(order, ", ") == "sample, closed book, publish 2",
            target .. " READY refreshes the current character's saved output before publishing with a closed book")
    end
    FC.target = oldTarget
    FC.On, FC.Emit, FC.Execution, eventFrame = oldOn, oldEmit, oldExecution, oldFrame
    FC.InventoryAdapter.Start, FC.Catalog.Refresh, FC.Catalog.RefreshStoredOutput = oldStart, oldRefresh, oldResample
    FC.state.ready = oldReady
end

do
    local oldConstants = Constants
    Constants = {LegacyConsts = {LEGACY_REWARD_TRACK_FACTION_ID = 2802}}
    local samples = 0
    FC.Catalog.RefreshStoredOutput = function() samples = samples + 1 end

    assert(eventFrame.registered.MAJOR_FACTION_UNLOCKED and eventFrame.registered.MAJOR_FACTION_RENOWN_LEVEL_CHANGED,
        "Forever subscribes to changes in the Legacy reward track")
    event("MAJOR_FACTION_UNLOCKED", 2801)
    event("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 3, 2)
    event("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", "2802", 1, 0)
    advance(0)
    assert(samples == 0, "unrelated factions, later rewards and malformed payloads cannot refresh locked-state forecasts")

    event("MAJOR_FACTION_UNLOCKED", 2802)
    event("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 1, 0)
    assert(samples == 0, "the unlock waits for the current client data")
    advance(0)
    assert(samples == 1, "unlock and initial renown coalesce into one saved forecast resample")

    event("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2802, 1, 0)
    advance(0)
    assert(samples == 2, "the first renown level can resample even without a separate unlock event")
    FC.Catalog.RefreshStoredOutput, Constants = nil, oldConstants
end

do
    local oldTarget, oldExecution, oldFrame, oldEmit = FC.target, FC.Execution, eventFrame, FC.Emit
    local oldResample = FC.Catalog.RefreshStoredOutput
    local samples, published, spellfire, output = 0, 0, false, 1
    FC.target = "anniversary"
    FC.Catalog.RefreshStoredOutput = function()
        samples, output = samples + 1, spellfire and 2 or 1
    end
    function FC:Emit(name)
        if name == "PROFESSION_CHANGED" then
            published = published + 1
            assert(output == 2, "FlowCraft must see the resampled output when the profession update is published")
        end
    end
    loadModule("Execution")
    assert(eventFrame.registered.LEARNED_SPELL_IN_SKILL_LINE, "Anniversary listens before loading the native profession window")
    event("LEARNED_SPELL_IN_SKILL_LINE", "26797", 3, false)
    advance(0)
    assert(samples == 0 and published == 0)
    event("LEARNED_SPELL_IN_SKILL_LINE", 26797, 3, false)
    event("LEARNED_SPELL_IN_SKILL_LINE", 26797, 3, false)
    assert(samples == 0 and output == 1, "the spellbook has a frame to settle")
    spellfire = true
    advance(0)
    assert(samples == 1 and published == 1 and output == 2,
        "the exact learn notification refreshes the new yield without a native window or generic spell event")
    event("NEW_RECIPE_LEARNED", 41458)
    advance(0)
    assert(samples == 2 and published == 2,
        "new recipe knowledge also refreshes stored forecasts that can depend on it")
    FC.target, FC.Execution, eventFrame, FC.Emit = oldTarget, oldExecution, oldFrame, oldEmit
    FC.Catalog.RefreshStoredOutput = oldResample
end

do
    local oldCraft, oldResolve, oldEmit = FC.Clients.Craft, FC.Clients.Resolve, FC.Emit
    local bolt = recipe(3865, 171)
    bolt.outputItemID, bolt.yield = 4339, 1
    local input, outputID = 4338, bolt.outputItemID
    local count, transaction, settlements
    local oldTrade = C_TradeSkillUI
    C_TradeSkillUI = {GetRemainingRecasts = function() return count end}
    local plan = {status = "ready", revision = "native-stock-25", rootRecipeId = bolt.id, rootItemID = outputID,
        tree = {itemID = outputID, required = 25, source = "Make", children = {}}, requirements = {},
        tasks = {{taskId = "bolt", recipeId = bolt.id, professionId = bolt.professionId, outputItemID = outputID,
            outputKind = "item", yield = 1, outputQuantity = 25, executions = 25, recipeRevision = 1,
            dependencies = {}, inputs = {{itemID = input, quantity = 125}}}}, summary = {output = 25}}
    FC.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = 1,
            choice = {{itemID = input, quantity = 5}}}
    end
    FC.Clients.ReadNativeCraftRecasts = function(recipeID)
        assert(recipeID == bolt.id)
        return count, transaction
    end
    function FC:Emit(signal)
        if signal == "NATIVE_CRAFT_SETTLED" then settlements = settlements + 1 end
    end
    local function start()
        assert(FC.Queue.Initialize({}))
        local entry, physicalPress
        FC.Clients.Craft = function(task, _, batch, attempt, nativeEntry)
            assert(task.recipeId == bolt.id and batch == 25)
            entry, physicalPress = nativeEntry, attempt
            return true, nil, "native_click", batch
        end
        count, transaction, settlements = 0, {}, 0
        output[input], output[outputID] = 125, 0
        local queued = assert(FC.Queue.Accept(plan, function() return plan end))
        assert(FC.Execution.ProcessNext(queued))
        entry()
        count = 24 -- The stock Create action has now started the first operation.
        assert(physicalPress(25) and queued.status == "running")
        return queued, queued.tasks[1]
    end
    local function carried(completed, recasts, spent)
        output[input], output[outputID], count = 125 - (spent or (completed * 5)), completed, recasts
        event("BAG_UPDATE_DELAYED")
    end

    local order, task = start()
    for completed = 5, 20, 5 do
        advance(20)
        carried(completed, 24 - completed)
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        assert(order.status == "running" and not task.evidence.matchedExecutions and settlements == 0,
            "native recasts keep the exact batch active between carried observations")
    end
    advance(20)
    carried(25, 0)
    assert(order.status == "complete" and task.completedExecutions == 25
        and task.evidence.confirmedByNativeStock == 25 and settlements == 0,
        "the native recasts and exact material/output balances settle all 25 with no craft-result event")

    order, task = start()
    advance(20)
    carried(6, 18)
    advance(20)
    carried(12, 0)
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(0)
    assert(order.status == "queued" and task.completedExecutions == 12 and task.remainingExecutions == 13
        and task.evidence.confirmedByNativeStock == 12 and settlements == 0,
        "stopped native recasts credit only the proved 12 bolts and leave 13 pending for a fresh press")

    for _, mismatch in ipairs({"materials", "transaction", "foreign begin"}) do
        order, task = start()
        carried(6, 18)
        if mismatch == "transaction" then transaction = {} end
        if mismatch == "foreign begin" then
            event("TRADE_SKILL_CRAFT_BEGIN", bolt.id)
            event("TRADE_SKILL_CRAFT_BEGIN", 9000)
        end
        carried(12, 0, mismatch == "materials" and 55 or nil)
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        advance(180)
        assert(task.completedExecutions == 0 and settlements == 0,
            "time alone cannot credit a mismatched input balance, native transaction or recipe")
        event("TRADE_SKILL_CLOSE")
        assert(order.status == "uncertain" and task.completedExecutions == 0 and settlements == 0,
            "closing the native source invalidates an unresolved mismatched receipt")
    end
    FC.Clients.ReadNativeCraftRecasts = nil
    FC.Clients.Craft, FC.Clients.Resolve, FC.Emit = oldCraft, oldResolve, oldEmit
    C_TradeSkillUI = oldTrade
    assert(FC.Queue.Initialize(saved))
end

local job = accept(222, 171, 1, "observed:1")
local catalogRecipe = recipe(222, 171)
job.characterKey = "other-actor"
FC.Execution.ProcessNext()
assert(craftCalls == 0, "wrong character crafted")
job.characterKey = "actor-A"
catalogRecipe.revision = 2
FC.Execution.ProcessNext()
assert(craftCalls == 0, "stale recipe revision crafted")
assert(not FC.Execution.GetReadyRestockCraft(job), "a stale recipe cannot appear on the Restock button")
catalogRecipe.revision = 1
do
    local restockTask, restockBatch, restockJob = FC.Execution.GetReadyRestockCraft()
    assert(restockTask == job.tasks[1] and restockBatch == 1 and restockJob == job and craftCalls == 0,
        "the ready queue query publishes an exact job and task without submitting it")
    job.acquisition = {status = "issued"}
    assert(not FC.Execution.GetReadyRestockCraft(), "an issued acquisition defers the craft reminder")
    job.acquisition = nil
    assert(FC.Queue.SetPaused(job.id, true))
    assert(not FC.Execution.GetReadyRestockCraft(), "a paused queue job cannot activate the craft reminder")
    assert(FC.Queue.SetPaused(job.id, false))
end
FC.Execution.ProcessNext()
assert(craftCalls == 1 and job.status == "complete", "synchronous native result was lost")

local nextJob = accept(333, 197, 2, "observed:2")
recipe(333, 197)
mode = "partial"
FC.Execution.ProcessTask(nextJob, nextJob.tasks[1])
assert(switches == 1 and craftCalls == 1, "switch and craft must be separate actions")
event("TRADE_SKILL_LIST_UPDATE")
advance(0)
FC.Execution.ProcessNext()
assert(switches == 1 and craftCalls == 1, "stale old profession event allowed a new cast or switch")
event("TRADE_SKILL_DATA_SOURCE_CHANGING")
open, sourceCounter = 197, 2
FC.Execution.ProcessNext()
assert(craftCalls == 1, "unready session could craft")
event("TRADE_SKILL_DATA_SOURCE_CHANGED")
advance(0)
FC.Execution.ProcessNext()
assert(craftCalls == 2 and watchedTask.status == "in_flight", "exact new session did not process")
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
advance(3)
assert(watchedTask.status == "pending" and watchedTask.remainingExecutions == 1,
    "partial stop should credit exactly one confirmed execution and leave one pending")
mode = "complete"
FC.Execution.ProcessNext()
assert(craftCalls == 3 and nextJob.status == "complete", "remaining work did not finish from the saved task")

local variableJob = accept(555, 197, 1, "observed:variable")
recipe(555, 197)
mode = "variable"
FC.Execution.ProcessNext()
assert(craftCalls == 4 and variableJob.status == "complete",
    "exact native quantity within the guaranteed range failed to reconcile")

local uncertainJob = accept(444, 197, 1, "observed:3")
recipe(444, 197)
mode = "no-cast"
FC.Execution.ProcessNext()
output[1444] = 2
event("BAG_UPDATE_DELAYED")
assert(uncertainJob.tasks[1].status == "in_flight", "bag gain by itself credited the craft")
advance(180)
assert(uncertainJob.status == "running" and FC.Execution.IsBusy(),
    "elapsed time and a bare bag gain cannot close the active attempt")
assert(not FC.Execution.BlocksPurchase() and FC.Execution.BlocksPurchase(1444)
    and not FC.Execution.BlocksPurchase(9999),
    "an active item craft allows auction purchases but reserves its own carried output")
FC.Execution.ProcessNext()
assert(craftCalls == 5, "an active attempt cannot be replayed while it lacks a terminal result")
FC.Execution.ReconcileUncertain()
assert(uncertainJob.status == "running", "manual inventory change qualified as native evidence")
FC.Queue.Initialize(saved)
loadModule("Execution")
FC.Execution.ProcessNext()
assert(craftCalls == 5 and uncertainJob.status == "uncertain", "reload restarted an uncertain craft")
assert(FC.Queue.Cancel(uncertainJob.id), "fixture could not clear reviewed work")

FC.target = "classic"
local legacyJob = accept(777, 197, 1, "observed:legacy")
recipe(777, 197).legacySpellID = 777
mode = "legacy"
FC.Execution.ProcessNext()
assert(craftCalls == 6 and legacyJob.status == "complete",
    "Classic exact cast GUID and bag delta failed to reconcile")

FC.target = "forever"
local retryJob = accept(817, 197, 1, "observed:unsubmitted")
recipe(817, 197)
retryJob.goal = nil -- An accepted job from before the goal field was persisted.
mode = "unsubmitted"
FC.Execution.ProcessNext()
assert(craftCalls == 7 and retryJob.status == "queued" and watchedTask.status == "pending"
    and watchedTask.completedExecutions == 0 and watchedTask.remainingExecutions == 1
    and not FC.Execution.IsBusy(), "a proven pre-submit rejection should leave retryable work")
mode = "complete"
FC.Execution.ProcessNext()
assert(craftCalls == 8 and retryJob.status == "complete", "a fresh click should finish the pending craft once")

local failedJob = accept(818, 197, 1, "observed:click-error")
recipe(818, 197)
mode = "click-error"
FC.Execution.ProcessNext()
assert(craftCalls == 9 and failedJob.status == "uncertain" and watchedTask.status == "uncertain",
    "an error after an attempted click cannot prove non-submission")
FC.Execution.ProcessNext()
assert(craftCalls == 9, "a potentially submitted craft must not be replayed")
assert(FC.Queue.Cancel(failedJob.id))

local directRecipe = recipe(900, open)
directRecipe.characterKey, directRecipe.completeness = FC.state.characterKey, "complete"
directRecipe.reagents = {{itemID = 9001, quantity = 1, slotIndex = 1}, {itemID = 9001, quantity = 1, slotIndex = 2}}
local alternate = {reagents = {{itemID = 9002, quantity = 1, slotIndex = 1}}}
local main = {reagents = directRecipe.reagents}
directRecipe.reagentChoices = {alternate, main}
local reserve = {status = "ready", revision = "reserved-by-other-job", rootRecipeId = 600, rootItemID = 1600,
    tree = {itemID = 1600, children = {{itemID = 9001, ownedUsed = 3}}},
    tasks = {{recipeId = 600, taskId = "t1", executions = 1}}, requirements = {}}
local reservedJob = assert(FC.Queue.Accept(reserve, function() return reserve end))
local function newestJob()
    local jobs = FC.Queue.GetJobs()
    return jobs[#jobs]
end

-- Direct Craft uses one execution, preserves the displayed reagent choice,
-- and does not touch the previously accepted work's reserves.
mode = "complete"
output[9001], output[9002] = 13, 20
local created, _, createdJob = FC.Execution.CraftSelected(900, false, main)
assert(created and createdJob == newestJob() and proposedBatch == 1
    and createdJob.tasks[1].completedExecutions == 1 and createdJob.status == "complete")
assert(newestJob().tasks[1].reagentChoice.reagents[1].itemID == 9001 and reservedJob.reservations["9001"] == 3)

output[9001] = 13
assert(FC.Execution.CraftSelected(900, false, main, 2))
assert(proposedBatch == 2 and newestJob().tasks[1].completedExecutions == 2 and newestJob().status == "complete",
    "the requested Craft amount must cap the real batch")

-- Two slots use the same item. Keep the other job's three units, and
-- continue the accepted remainder when the native button limits the first batch.
output[9001] = 13
nativeLimit = 3
local createdAll, _, createdAllJob = FC.Execution.CraftSelected(900, true, main)
assert(createdAll and createdAllJob == newestJob() and proposedBatch == 5 and createdAllJob.status == "queued")
assert(createdAllJob.tasks[1].executions == 5 and createdAllJob.tasks[1].completedExecutions == 3
    and createdAllJob.tasks[1].remainingExecutions == 2 and createdAllJob.reservations["9001"] == 4)
nativeLimit = nil
output[9001] = 7
assert(FC.Execution.ProcessNext(createdAllJob) and proposedBatch == 2 and createdAllJob.status == "complete"
    and createdAllJob.tasks[1].completedExecutions == 5 and next(createdAllJob.reservations) == nil)

local initialJobs, calls = #FC.Queue.GetJobs(), craftCalls
output[9001] = 4
assert(not FC.Execution.CraftSelected(900, false, main) and craftCalls == calls and #FC.Queue.GetJobs() == initialJobs,
    "a reserved slot must not become a purchase or switch to a different reagent choice")
assert(not FC.Execution.CraftSelected(900, true, main) and craftCalls == calls and #FC.Queue.GetJobs() == initialJobs,
    "Craft All cannot stage future crafts that need missing carries")

output[9001] = 13
mode = "changed-stock"
assert(not FC.Execution.CraftSelected(900, true, main) and #FC.Queue.GetJobs() == initialJobs,
    "changing stock between preparation and submission must not create a queue job")
output[9001] = 13
mode = "changed-session"
assert(not FC.Execution.CraftSelected(900, true, main) and #FC.Queue.GetJobs() == initialJobs,
    "an old profession generation must not create a queue job")
mode = "disabled"
assert(not FC.Execution.CraftSelected(900, true, main) and #FC.Queue.GetJobs() == initialJobs,
    "a disabled native action must not create a queue job")
mode = "unsubmitted"
for _ = 1, 2 do
    assert(not FC.Execution.CraftSelected(900, true, main) and #FC.Queue.GetJobs() == initialJobs,
        "proven non-submission must undo the provisional direct job")
end
mode = "click-error"
assert(not FC.Execution.CraftSelected(900, false, main) and newestJob().status == "uncertain")
calls = craftCalls
assert(not FC.Execution.CraftSelected(900, false, main) and craftCalls == calls,
    "uncertain native submission needs review before another direct craft")
assert(FC.Queue.Cancel(newestJob().id))

local function beginWaitingBatch(id, executions)
    local waitingJob = accept(id, open, executions, "observed:result-window:" .. id)
    local waitingRecipe = recipe(id, open)
    mode = "waiting"
    FC.Execution.ProcessNext()
    assert(waitingJob.status == "running" and waitingJob.tasks[1] == watchedTask)
    return waitingJob, waitingRecipe.outputItemID
end

local function observeOutput(itemID, operation)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = itemID, quantity = 2, operationID = operation})
    output[itemID] = (output[itemID] or 0) + 2
    event("BAG_UPDATE_DELAYED")
end

local foreignJob, foreignItem = beginWaitingBatch(950, 1)
local alternative = recipe(951, open)
alternative.outputItemID = foreignItem
event("TRADE_SKILL_CRAFT_BEGIN", alternative.id)
observeOutput(foreignItem, 951)
advance(1)
assert(foreignJob.status == "uncertain" and watchedTask.completedExecutions == 0,
    "another recipe producing the same item must not complete queued work")
assert(FC.Queue.Cancel(foreignJob.id))

local unsettledJob, unsettledItem = beginWaitingBatch(955, 2)
event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = unsettledItem, quantity = 2, operationID = 955})
assert(watchedTask.evidence.matchedExecutions == 1 and not watchedTask.evidence.carriedResult)
alternative.outputItemID = unsettledItem
event("TRADE_SKILL_CRAFT_BEGIN", alternative.id)
observeOutput(unsettledItem, 956)
advance(1)
assert(unsettledJob.status == "uncertain" and not watchedTask.evidence.carriedResult,
    "another recipe's output cannot supply the missing carried confirmation for a previously matched partial result")
assert(FC.Queue.Cancel(unsettledJob.id))

local restartedJob, restartedItem = beginWaitingBatch(952, 1)
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
event("TRADE_SKILL_CRAFT_BEGIN", 952)
observeOutput(restartedItem, 952)
advance(3)
assert(restartedJob.status == "uncertain" and watchedTask.completedExecutions == 0,
    "a new begin after the batch stops must not complete queued work")
assert(FC.Queue.Cancel(restartedJob.id))

local consecutiveJob, consecutiveItem = beginWaitingBatch(953, 2)
observeOutput(consecutiveItem, 0)
assert(watchedTask.status == "in_flight" and watchedTask.evidence.matchedExecutions == 1)
event("TRADE_SKILL_CRAFT_BEGIN", 953)
observeOutput(consecutiveItem, 0)
assert(consecutiveJob.status == "complete" and watchedTask.completedExecutions == 2)

local delayedJob, delayedItem = beginWaitingBatch(954, 2)
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
advance(180)
assert(delayedJob.status == "running" and watchedTask.completedExecutions == 0,
    "a verified native stop waits for its outstanding matched receipt without a time limit")
observeOutput(delayedItem, 954)
assert(delayedJob.status == "queued" and watchedTask.completedExecutions == 1
    and watchedTask.remainingExecutions == 1, "late exact results must settle a stopped batch partially")
assert(FC.Queue.Cancel(delayedJob.id))

do (function()
    local stoppedJob, stoppedItem = beginWaitingBatch(95491, 2)
    observeOutput(stoppedItem, 95491)
    local originalRecasts = C_TradeSkillUI.GetRemainingRecasts
    local recasts = 1
    C_TradeSkillUI.GetRemainingRecasts = function() return recasts end
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(0)
    assert(stoppedJob.status == "running", "a stop notification can arrive before native recasts clear")
    recasts = 0
    advance(0.1)
    C_TradeSkillUI.GetRemainingRecasts = originalRecasts
    assert(stoppedJob.status == "queued" and watchedTask.completedExecutions == 1
        and FC.Execution.GetReadyRestockCraft(stoppedJob) == watchedTask,
        "Process becomes ready after the native idle state settles without a second bag event")
    assert(FC.Queue.Cancel(stoppedJob.id))
end)() end

local reorderedJob, reorderedItem = beginWaitingBatch(956, 2)
observeOutput(reorderedItem, 9561)
event("TRADE_SKILL_CRAFT_BEGIN", 956)
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
advance(180)
assert(reorderedJob.status == "running" and watchedTask.completedExecutions == 0)
output[reorderedItem] = 4
event("BAG_UPDATE_DELAYED")
event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = reorderedItem, quantity = 2, operationID = 9562})
assert(reorderedJob.status == "complete" and watchedTask.completedExecutions == 2,
    "a final carried update and exact result following the native terminal can still finish the batch")

local missingResultJob, missingResultItem = beginWaitingBatch(957, 2)
observeOutput(missingResultItem, 9571)
event("TRADE_SKILL_CRAFT_BEGIN", 957)
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
event("UNIT_SPELLCAST_SUCCEEDED", "party1", "foreign-cast", 957)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "unrelated-cast", 956)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-spell-guid-" .. craftCalls, 957)
output[missingResultItem] = 4
event("BAG_UPDATE_DELAYED")
assert(missingResultJob.status == "running" and watchedTask.evidence.matchedExecutions == 1,
    "an unrelated full bag delta and duplicate spell event must not qualify missing proof")
event("UNIT_SPELLCAST_SUCCEEDED", "player", "exact-cast-2", 957)
assert(missingResultJob.status == "complete" and watchedTask.completedExecutions == 2
    and watchedTask.evidence.matchedExecutions == 2 and watchedTask.evidence.confirmedByExactCasts == 2
    and watchedTask.evidence.addonVersion == FC.version and watchedTask.evidence.clientBuild == FC.state.clientBuild,
    "the complete exact cast stream can corroborate a deterministic native batch without double counting item events")

assert(FC.Queue.Initialize({}))
local cooling = recipe(960, open)
local otherProfession = recipe(961, 171)
local ready = recipe(962, open)
local laterReady = recipe(963, open)
local function queueRecipe(row)
    row.characterKey, row.completeness, row.yieldMax, row.reagents = FC.state.characterKey, "complete", row.yield, {}
    local function preview()
        return FC.Planner.Preview({catalog = FC.Catalog.Snapshot(), rootRecipeId = row.id,
            characterKey = FC.state.characterKey, quantity = row.yield, now = now,
            revisions = {inventory = FC.InventoryAdapter.GetRevision()}})
    end
    return assert(FC.Queue.Accept(preview(), preview))
end
local coolingJob, otherJob = queueRecipe(cooling), queueRecipe(otherProfession)
local readyJob, laterJob = queueRecipe(ready), queueRecipe(laterReady)
local nativeCraft, nativeProfession = FC.Clients.Craft, FC.Clients.CurrentProfessionID
loadModule("Clients")
FC.Clients.Craft, FC.Clients.CurrentProfessionID = nativeCraft, nativeProfession
FC.Clients.GetCraftBagCapacity = function(_, _, batch) return batch end
local changedTo, resolved = nil, {}
FC.Clients.SwitchProfession = function(id) changedTo = id; return true end
FC.Catalog.ReadModernRecipe = function(id)
    local row = recipes[id]
    resolved[id] = (resolved[id] or 0) + 1
    return {outputItemID = row.outputItemID, minYield = row.yield, maxYield = row.yieldMax,
        info = {}, schematic = {}, choices = {{reagents = row.reagents}},
        constraints = row == cooling and {cooldownUntil = now + 60} or {}}
end
mode = "complete"
calls = craftCalls
local _, blocker = FC.Execution.ProcessNext(coolingJob, coolingJob.tasks[1])
assert(blocker == FC.L.clients.cooldown and craftCalls == calls, "explicit tasks must keep their cooldown blocker")
_, blocker = FC.Execution.ProcessNext(coolingJob)
assert(blocker == FC.L.clients.cooldown and craftCalls == calls, "a preferred job cannot process a different job")
FC.Execution.ProcessNext()
assert(readyJob.status == "complete" and laterJob.status == "queued" and craftCalls == calls + 1)
assert(resolved[ready.id] == 1 and not changedTo and otherJob.status == "queued",
    "independent ready work must keep queue order and reuse the resolved native step")
FC.Execution.ProcessNext()
assert(laterJob.status == "complete" and resolved[laterReady.id] == 1 and craftCalls == calls + 2)
do
    queueRecipe(recipe(964, 185))
    local _, _, target, phase, task = FC.Execution.ProcessClick()
    assert(changedTo == otherProfession.professionId and craftCalls == calls + 2
        and target == otherJob and phase == "profession_switch" and task == otherJob.tasks[1],
        "a cooling local craft allows Process to open the first ready other profession")
    assert(not FC.Execution.ProcessClick() and craftCalls == calls + 2,
        "a further click during the native switch must wait for readiness")
end

loadModule("Execution")
local blockedCases = {
    {reason = FC.L.execRecipeChanged, change = function(row) row.revision = row.revision + 1 end},
    {reason = FC.L.execNotLearned, change = function(row) row.learned = false end},
    {reason = FC.L.execWrongActor, change = function(_, job) job.characterKey = "other-actor" end},
    {reason = FC.L.clients.staleYield, change = function(row) row.liveOutputItemID = row.outputItemID + 1 end},
    {reason = FC.L.clients.supersededRank, invalidates = true, change = function(row)
        row.supersededByRecipeID, row.blockedReason = row.recipeID + 1, FC.L.clients.supersededRank
    end},
}
local readRecipe = FC.Catalog.ReadModernRecipe
FC.Catalog.ReadModernRecipe = function(id)
    local live = readRecipe(id)
    live.outputItemID = recipes[id].liveOutputItemID or live.outputItemID
    return live
end
for index, case in ipairs(blockedCases) do
    assert(FC.Queue.Initialize({}))
    changedTo, calls = nil, craftCalls
    local blocked = recipe(970 + index, open)
    local blockedJob = queueRecipe(blocked)
    local elsewhere = queueRecipe(otherProfession)
    case.change(blocked, blockedJob)

    local qualified = recipe(980 + index, open)
    local qualifiedJob = queueRecipe(qualified)
    local ok, why = FC.Execution.ProcessNext(blockedJob, blockedJob.tasks[1])
    assert(not ok and why == case.reason and craftCalls == calls, "an explicit task cannot dispatch a sibling")
    ok, why = FC.Execution.ProcessNext(blockedJob)
    assert(not ok and why == case.reason and craftCalls == calls, "a preferred job cannot dispatch another job")

    ok, why = FC.Execution.ProcessNext()
    assert(ok and why == FC.L.execReconciled and qualifiedJob.status == "complete" and craftCalls == calls + 1,
        "Process should dispatch and report success for the next qualified craft")
    assert(resolved[qualified.id] == 1 and blockedJob.status == (case.invalidates and "invalidated" or "queued")
        and elsewhere.status == "queued"
        and not changedTo, "prefer qualified work in the open profession and reuse its native resolution")
end

assert(FC.Queue.Initialize({}))
changedTo, calls = nil, craftCalls
local closedRank = recipe(992, otherProfession.professionId)
local closedRankJob = queueRecipe(closedRank)
closedRank.supersededByRecipeID, closedRank.blockedReason = 993, FC.L.clients.supersededRank
local _, rankBlocker = FC.Execution.ProcessNext()
assert(rankBlocker == FC.L.clients.supersededRank and closedRankJob.status == "invalidated"
    and not changedTo and craftCalls == calls, "a known superseded exact rank cannot trigger a profession switch")

assert(FC.Queue.Initialize({}))
local localRank = recipe(993, open)
local localRankJob = queueRecipe(localRank)
local fartherJob = queueRecipe(otherProfession)
local eligibleJob = queueRecipe(recipe(994, open))
localRank.supersededByRecipeID, localRank.blockedReason = 995, FC.L.clients.supersededRank
assert(FC.Execution.ProcessNext() and eligibleJob.status == "complete" and craftCalls == calls + 1
    and localRankJob.status == "invalidated" and fartherJob.status == "queued" and not changedTo,
    "the same Process press skips only to independent work in the open profession")

assert(FC.Queue.Initialize({}))
local peer = assert(FC.Queue.Accept(reserve, function() return reserve end))
local guarded = recipe(996, open)
guarded.characterKey, guarded.completeness, guarded.yieldMax = FC.state.characterKey, "complete", guarded.yield
guarded.reagents = {{itemID = 9001, quantity = 2, slotIndex = 1}}
output[9001] = 7
local function guardPreview()
    return FC.Planner.Preview({catalog = FC.Catalog.Snapshot(), rootRecipeId = guarded.id,
        characterKey = FC.state.characterKey, quantity = 4, now = now,
        inventory = FC.Queue.AvailableInventory({[9001] = output[9001]})})
end
local guardedJob = assert(FC.Queue.Accept(guardPreview(), guardPreview))
local guardedTask, submitted = guardedJob.tasks[1], false
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(task == guardedTask and batch == 2)
    output[9001] = 5 -- Native still sees enough total stock for two crafts.
    if not beforeClick(batch) then return false, FC.L.clients.queueIntent end
    submitted = true
    return true, nil, batch
end
local started, why = FC.Execution.ProcessNext(guardedJob, guardedTask)
assert(not started and why == FC.L.execMissingMaterials and not submitted and guardedTask.status == "pending"
    and not guardedTask.evidence and peer.reservations["9001"] == 3,
    "an accepted batch must preserve another job's reserves when inputs change during native preparation")
do
    local restockTask, restockBatch = FC.Execution.GetReadyRestockCraft(guardedJob)
    assert(restockTask == guardedTask and restockBatch == 1,
        "the Restock button offers only the craft that fits alongside other jobs' reservations")
end
FC.Clients.Craft = nativeCraft
assert(FC.Execution.ProcessNext(guardedJob, guardedTask) and guardedTask.completedExecutions == 1
    and guardedTask.remainingExecutions == 1 and peer.reservations["9001"] == 3,
    "a fresh Process click can use only the currently unreserved inputs")

output[9001] = 3
assert(FC.Queue.SetPaused(peer.id, true))
local remote = queueRecipe(otherProfession)
changedTo, calls = nil, craftCalls
local independent = queueRecipe(recipe(997, open))
started, why = FC.Execution.ProcessNext(guardedJob)
assert(not started and why == FC.L.execMissingMaterials and craftCalls == calls,
    "a selected job must retain its missing-reagent blocker")
started, why = FC.Execution.ProcessNext(guardedJob, guardedTask)
assert(not started and why == FC.L.execMissingMaterials and craftCalls == calls,
    "a selected task cannot process a different recipe when its reagents are missing")
assert(FC.Execution.ProcessNext() and independent.status == "complete" and craftCalls == calls + 1
    and not changedTo and remote.status == "queued" and guardedTask.remainingExecutions == 1,
    "unpreferred Process should use available materials on another ready task in the open profession")
do (function()
    local expected = assert(FC.Execution.GetRestockProfession())
    assert(expected.jobId == remote.id and expected.professionID == otherProfession.professionId
        and not FC.Execution.GetReadyRestockCraft(), "a blocked local craft leaves the exact remote HUD opener")
    local priorCasting = UnitCastingInfo
    UnitCastingInfo = function() return "Another native craft" end
    assert(not FC.Execution.GetRestockProfession() and not FC.Execution.ProcessClick() and not changedTo,
        "opening another profession must not interrupt an unrelated native cast")
    UnitCastingInfo = priorCasting
    local _, _, job, phase = FC.Execution.ProcessClick()
    assert(job == remote and phase == "profession_switch" and changedTo == otherProfession.professionId
        and craftCalls == calls + 1, "the general Process can switch past a local shortage without submitting")
    local previous = open
    open = otherProfession.professionId
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    advance(0)
    assert(FC.Execution.GetReadyRestockCraft() == remote.tasks[1] and craftCalls == calls + 1)
    open = previous
    event("TRADE_SKILL_CLOSE")
    advance(0)
end)() end

do (function()
    assert(FC.Queue.Initialize({}))
    local finalRecipe, inputRecipe = recipe(9961, open), recipe(9962, otherProfession.professionId)
    local final, input = queueRecipe(finalRecipe), queueRecipe(inputRecipe)
    local previousOrders, previousProfession = FC.NetworkOrders, open
    local order = {kind = "craft", status = "requested", linkedJobID = 10}
    input.goal.networkOrderID = 42
    FC.NetworkOrders = {Get = function(id) if id == 42 then return order end end}

    local opening = assert(FC.Execution.GetRestockProfession())
    assert(opening.jobId == input.id and opening.professionID == inputRecipe.professionId and opening.prerequisite
        and not FC.Execution.GetReadyRestockCraft(), "the HUD moves to a ready prerequisite even with a final recipe open")
    assert(FC.Execution.GetReadyRestockCraft(final) == final.tasks[1],
        "selecting a specific independent order retains its ready craft")

    open = inputRecipe.professionId
    assert(FC.Execution.GetReadyRestockCraft() == input.tasks[1])
    open = previousProfession
    assert(FC.Queue.SetPaused(input.id, true))
    assert(FC.Execution.GetReadyRestockCraft() == final.tasks[1] and not FC.Execution.GetRestockProfession(),
        "a paused prerequisite does not consume the pending slot")
    FC.NetworkOrders = previousOrders
end)() end

do (function()
    assert(FC.Queue.Initialize({}))
    local oldOpen, oldChanged = open, changedTo
    local oldSnapshot, oldResolve, oldLogistics = FC.Catalog.Snapshot, FC.Clients.Resolve, FC.Logistics
    local forecasts, wave = 0, nil
    FC.Logistics = {
        IsWorkflowBusy = function() return false end,
        GetCraftRestockWave = function() forecasts = forecasts + 1; return wave end,
    }
    local prerequisite, finalRecipe = recipe(9963, 171), recipe(9964, 171)
    for _, row in ipairs({prerequisite, finalRecipe}) do
        row.characterKey, row.completeness, row.yieldMax = FC.state.characterKey, "complete", row.yield
    end
    prerequisite.reagents = {{itemID = 9018, quantity = 1, slotIndex = 1}}
    finalRecipe.reagents = {{itemID = prerequisite.outputItemID, quantity = 3, slotIndex = 1}}
    FC.Catalog.Snapshot = function()
        return {recipesById = recipes, byOutput = {[prerequisite.outputItemID] = {prerequisite.id}}}
    end
    output[9018], output[prerequisite.outputItemID], output[finalRecipe.outputItemID] = 20, 6, 0
    local function preview()
        return FC.Planner.Preview({catalog = FC.Catalog.Snapshot(), rootRecipeId = finalRecipe.id,
            characterKey = FC.state.characterKey, quantity = 10, inventory = output, bagsOnly = true,
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"},
            choices = {[prerequisite.outputItemID] = {source = "Make", useOwned = true}}})
    end
    local job = assert(FC.Queue.Accept(preview(), preview))
    local producer, final = job.tasks[1], job.tasks[2]
    assert(producer.recipeId == prerequisite.id and final.recipeId == finalRecipe.id
        and FC.Queue.CanProcess(job, producer) and FC.Queue.CanProcess(job, final, 2))
    assert(FC.Queue.Begin(job, final, {beforeOutput = 0, batch = 1, maxYield = 2}))
    FC.Queue.CraftEvent(job, final, 1, 2)
    output[prerequisite.outputItemID], output[finalRecipe.outputItemID] = 3, 2
    assert(FC.Queue.Reconcile(job, final, 2))

    open = nil
    local before = craftCalls
    local opener = assert(FC.Execution.GetRestockProfession())
    assert(opener.jobId == job.id and opener.taskId == final.taskId and opener.quantity == 1 and opener.processOnOpen,
        "the closed-profession action offers the ready remainder of the final craft")
    open = 171
    local manualTask, manualBatch = FC.Execution.GetReadyRestockCraft()
    assert(manualTask == final and manualBatch == opener.quantity,
        "manually opening the same profession with the same bags agrees with the closed selection")
    open = nil
    local accepted, _, owner, phase = FC.Execution.OpenRestockProfession(opener, true)
    assert(accepted and owner == job and phase == "profession_switch" and changedTo == 171)
    local forecastsBeforeOpening = forecasts
    open = 171
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    advance(0)
    local readyTask, readyBatch, readyJob = FC.Execution.GetReadyRestockCraft()
    assert(readyTask == final and readyBatch == opener.quantity and readyJob == job
        and craftCalls == before and forecasts == forecastsBeforeOpening,
        "opening the profession preserves the advertised recipe and amount even with a ready prerequisite")

    FC.Clients.Resolve = function(task, row, reveal)
        if task == final then return nil, FC.L.clients.waitProfession end
        return oldResolve(task, row, reveal)
    end
    assert(not FC.Execution.GetReadyRestockCraft() and craftCalls == before,
        "a signed Pending action waits for its own native recipe instead of substituting a prerequisite")
    output[prerequisite.outputItemID] = 0
    assert(FC.Execution.GetReadyRestockCraft() == producer and craftCalls == before,
        "confirmed missing inputs allow the remaining producer to become the next action")
    output[prerequisite.outputItemID] = 3
    FC.Clients.Resolve = oldResolve
    readyTask, readyBatch, readyJob = FC.Execution.GetReadyRestockCraft()
    assert(readyTask == final and readyBatch == opener.quantity and readyJob == job and craftCalls == before)
    event("TRADE_SKILL_CLOSE")
    advance(0)
    wave = {task = producer, stageExecutions = 3, readyCraft = true,
        stages = {{task = producer, executions = 3}, {task = final, executions = 3}}}
    open = nil
    local larger = assert(FC.Execution.GetRestockProfession())
    assert(larger.taskId == producer.taskId and larger.quantity == 3,
        "combine the carried final casts with a reachable prerequisite instead of starting the final recipe twice")
    open = 171
    local nextTask, nextBatch = FC.Execution.GetReadyRestockCraft()
    assert(nextTask == producer and nextBatch == larger.quantity,
        "opening the skill window agrees with the larger ready wave")
    FC.Clients.Resolve = function(task, row, reveal)
        local live = oldResolve(task, row, reveal)
        if live and task == producer then live.maxExecutions = 1 end
        return live
    end
    nextTask, nextBatch = FC.Execution.GetReadyRestockCraft()
    assert(nextTask == final and nextBatch == 1,
        "a forecast alone cannot replace a ready final when the live prerequisite is too small")
    FC.Clients.Resolve = oldResolve
    open, changedTo, FC.Catalog.Snapshot, FC.Logistics = oldOpen, oldChanged, oldSnapshot, oldLogistics
end)() end

do
    assert(FC.Queue.Initialize({}))
    local blocked, carried = recipe(9971, open), recipe(9972, open)
    blocked.reagents = {{itemID = 9011, quantity = 2, slotIndex = 1}}
    carried.reagents = {{itemID = 9012, quantity = 1, slotIndex = 1}}
    blocked.completeness, blocked.yieldMax = "complete", blocked.yield
    carried.completeness, carried.yieldMax = "complete", carried.yield
    local function branch(row, id, inputs)
        return {taskId = id, recipeId = row.id, professionId = row.professionId,
            outputItemID = row.outputItemID, outputKind = "item", yield = row.yield,
            outputQuantity = row.yield, executions = 1, recipeRevision = 1, dependencies = {}, inputs = inputs}
    end
    local plan = {status = "ready", revision = "carried-branches", rootRecipeId = carried.id,
        rootItemID = carried.outputItemID, summary = {output = 2}, requirements = {},
        tree = {itemID = carried.outputItemID, source = "Make", required = 2, children = {}},
        tasks = {branch(blocked, "short", blocked.reagents), branch(carried, "carried", carried.reagents)}}
    output[9012] = 1
    local branches = assert(FC.Queue.Accept(plan, function() return plan end))
    local short, readyBranch = branches.tasks[1], branches.tasks[2]
    assert(FC.Execution.GetReadyRestockCraft(branches) == readyBranch,
        "Restock offers the ready branch while the other branch lacks materials")
    local ok, reason = FC.Execution.ProcessNext(branches, short)
    assert(not ok and reason == FC.L.execMissingMaterials and readyBranch.status == "pending",
        "an explicit Flowchart task keeps its exact missing-input reason")
    local originalProfession = FC.Clients.CurrentProfessionID
    FC.Clients.CurrentProfessionID = function() end
    local opening = assert(FC.Execution.GetRestockProfession())
    assert(opening.jobId == branches.id and opening.taskId == readyBranch.taskId)
    output[9012] = 0
    assert(not FC.Execution.OpenRestockProfession(opening), "the HUD rechecks the selected branch before opening")
    FC.Clients.CurrentProfessionID = originalProfession
    output[9011], output[9012] = 2, 1
    local previousLogistics = FC.Logistics
    local previousCapacity, previousFreeSlots = FC.Clients.GetCraftBagCapacity, FC.Clients.GetGenericFreeSlots
    local shortFits = false
    FC.Logistics = {IsWorkflowBusy = function() return false end, GetCraftRestockBagReserve = function() return 2 end}
    FC.Clients.GetGenericFreeSlots = function() return 2 end
    FC.Clients.GetCraftBagCapacity = function(task, _, count, estimate, reserve)
        assert(estimate and reserve == 2 or not estimate and not reserve,
            "only the make-space estimate uses the acquisition reserve")
        if task == readyBranch then return count, nil, 1 end
        if shortFits then return count, nil, 0 end
        return nil, FC.L.clients.noCapacity
    end
    local started, capacityReason = FC.Execution.ProcessNext(branches, short)
    assert(not started and capacityReason == FC.L.clients.noCapacity,
        "an exact step reports when its output cannot fit")
    assert(FC.Execution.GetReadyRestockCraft(branches) == readyBranch,
        "the Restock preview skips an output that cannot fit")
    shortFits = true
    assert(FC.Execution.GetReadyRestockCraft(branches) == readyBranch,
        "at the intake reserve a room-making craft takes precedence over a craft that merely fits")
    assert(FC.Execution.ProcessNext(branches) and readyBranch.status == "complete" and short.status == "pending",
        "Process uses the same room-making step without touching its sibling")
    FC.Clients.GetCraftBagCapacity, FC.Clients.GetGenericFreeSlots = previousCapacity, previousFreeSlots
    FC.Logistics, output[9011] = previousLogistics, 0
end

assert(FC.Queue.Initialize({}))
peer = assert(FC.Queue.Accept(reserve, function() return reserve end))
local reviewJob = accept(998, open, 1, "observed:queue-all-review")
local reviewTask = reviewJob.tasks[1]
assert(FC.Queue.Begin(reviewJob, reviewTask, {beforeOutput = 0, batch = 1}))
FC.Queue.MarkUncertain(reviewJob, reviewTask)
FC.state.db = {}
loadModule("Pricing")
loadModule("Logistics")
FC.MarketAdapter = {QuoteItems = function()
    return {[9001] = {itemID = 9001, unitPrice = 15, source = "fixture"},
        [guarded.outputItemID] = {itemID = guarded.outputItemID, unitPrice = 70, source = "fixture"}}
end}
local resolveRecipe = FC.Catalog.ReadModernRecipe
FC.Catalog.ReadModernRecipe = function(id)
    local live = resolveRecipe(id)
    live.constraints.maxExecutions = 3
    return live
end
output[9001], calls = 13, craftCalls
local queuedAll, reason, details = FC.Execution.QueueAllSelected(guarded.id)
assert(queuedAll, tostring(reason))
assert(queuedAll.status == "queued" and queuedAll.tasks[1].executions == 3 and not queuedAll.tasks[1].evidence
    and queuedAll.summary.requested == 6 and queuedAll.summary.fullValue == 90 and #queuedAll.requirements == 0
    and not queuedAll.goal.directCraft and not queuedAll.goal.autoBuyVendor and details.projection.estimatedProfit == 309
    and peer.reservations["9001"] == 3 and queuedAll.reservations["9001"] == 6 and craftCalls == calls
    and reviewJob.status == "uncertain",
    "Queue All must reserve the qualified carried-only maximum and capture its price without crafting")
output[9001] = 3
local absent, missing = FC.Execution.QueueAllSelected(guarded.id)
assert(not absent and missing == FC.L.planner.bags and #FC.Queue.GetJobs() == 3 and craftCalls == calls,
    "Queue All must not create an unbounded purchase when no unreserved materials are available")

do
    assert(FC.Queue.Initialize({}))
    local stationRecipe = recipe(12067, open)
    stationRecipe.outputItemID = 10019
    stationRecipe.characterKey, stationRecipe.completeness = FC.state.characterKey, "complete"
    stationRecipe.yieldMax = stationRecipe.yield
    stationRecipe.reagents = {{itemID = 9001, quantity = 2, slotIndex = 1}}
    local station = "Spinning Wheel"
    local required = FC.L.clients.requires:format(station)
    stationRecipe.constraints = {requirementsMet = false, requirements = {{name = station, met = false, kind = 0}}}
    local previousRead, stationAvailable = FC.Catalog.ReadModernRecipe, false
    FC.Catalog.ReadModernRecipe = function(id)
        local live = previousRead(id)
        live.constraints = {requirementsMet = stationAvailable,
            requirements = {{name = station, met = stationAvailable, kind = 0}}}
        return live
    end
    output[9001], output[stationRecipe.outputItemID] = 2, 0
    local previousCrafts = craftCalls
    local plan = FC.Logistics.Preview({recipeId = stationRecipe.id, quantity = stationRecipe.yield,
        deferRecipeRequirements = true})
    assert(plan.status == "ready" and plan.craftRequirement == required and #plan.tasks == 1)
    local ok, reason, job = FC.Execution.CreateSelected(stationRecipe.id, stationRecipe.yield, nil, nil, true)
    assert(ok and reason == required and job and job.status == "queued" and #FC.Queue.GetJobs() == 1
        and craftCalls == previousCrafts, "Create queues the explicit recipe while the native station is unavailable")
    local task = job.tasks[1]
    ok, reason = FC.Execution.ProcessClick(job, task)
    assert(not ok and reason == required and task.status == "pending" and not task.evidence
        and not FC.Execution.GetReadyRestockCraft(job) and craftCalls == previousCrafts)
    stationAvailable = true
    local ready, batch, owner = FC.Execution.GetReadyRestockCraft(job)
    assert(ready == task and batch == 1 and owner == job, "live station readiness takes precedence over the catalog")
    assert(FC.Execution.ProcessClick(owner, ready) and craftCalls == previousCrafts + 1
        and job.status == "complete" and task.completedExecutions == 1,
        "the exact queued recipe completes once the native station is available")
    FC.Catalog.ReadModernRecipe = previousRead
end

do
    assert(FC.Queue.Initialize({}))
    local oldCatalog, oldTrade = FC.Catalog.Snapshot, C_TradeSkillUI
    local root, bolt = recipe(12079, open), recipe(3865, open)
    root.outputItemID, root.yield, root.yieldMax, root.completeness = 10051, 1, 1, "complete"
    root.characterKey, bolt.characterKey = FC.state.characterKey, FC.state.characterKey
    root.reagents = {{itemID = 4339, quantity = 5}, {itemID = 2604, quantity = 2}, {itemID = 8343, quantity = 2}}
    bolt.outputItemID, bolt.yield, bolt.yieldMax, bolt.completeness = 4339, 1, 1, "complete"
    bolt.reagents = {{itemID = 4338, quantity = 5}}
    local catalog = {recipesById = recipes, byOutput = {[4339] = {3865}, [10051] = {12079}}, revision = 90}
    FC.Catalog.Snapshot = function() return catalog end
    local recasts = 0
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    local function preview()
        return FC.Logistics.Preview({recipeId = 12079, quantity = 5, bagsOnly = true, autoBuyVendor = false})
    end
    local function stoppedJob()
        assert(FC.Queue.Initialize({}))
        output[4338], output[4339], output[2604], output[8343] = 125, 0, 10, 10
        local previousPlan = preview()
        assert(previousPlan.status == "ready", previousPlan.blocker)
        local oldJob = assert(FC.Queue.Accept(previousPlan, preview))
        local failed = oldJob.tasks[1]
        assert(failed.recipeId == 3865 and failed.remainingExecutions == 25 and oldJob.tasks[2].remainingExecutions == 5)
        local settledAuction = {kind = "auction", requirementId = "old-1", quantity = 2, remaining = 0,
            auctionAwaiting = 0, auctionSpent = 992, itemID = 4338}
        oldJob.requirements[1] = settledAuction
        assert(FC.Queue.Begin(oldJob, failed, {batch = 25, beforeOutput = 0, maxYield = 1,
            recipeId = failed.recipeId, professionId = failed.professionId}))
        local journal = failed.evidence
        journal.clientBuild = tostring(journal.clientBuild)
        journal.addonVersion, journal.dispatch = "0.2.45-dev", "process"
        FC.Queue.MarkUncertain(oldJob, failed, FC.L.execTimedOut)
        return oldJob, failed, journal, settledAuction
    end
    local oldJob, failed, journal, settledAuction = stoppedJob()

    local recoverySkill, previousCrafts = open, craftCalls
    open = recoverySkill == 197 and 171 or 197
    assert(FC.Execution.GetRecoveryProfession(oldJob) == recoverySkill and not FC.Execution.CanReplanFromBags(oldJob))
    local shownRecovery = assert(FC.Execution.GetRestockProfession())
    assert(shownRecovery.jobId == oldJob.id and shownRecovery.taskId == failed.taskId
        and shownRecovery.professionID == recoverySkill and not FC.Execution.GetReadyRestockCraft())
    local opened, _, openingJob, phase, openingTask = FC.Execution.OpenRestockProfession(shownRecovery)
    assert(opened and openingJob == oldJob and phase == "profession_switch" and openingTask == failed
        and changedTo == recoverySkill and oldJob.status == "uncertain" and not FC.Execution.CanReplanFromBags(oldJob))
    open = recoverySkill
    recasts = 13
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    advance(0)
    assert(oldJob.status == "uncertain" and craftCalls == previousCrafts and not FC.Execution.GetRecoveryProfession(oldJob),
        "opening the exact historical craft profession cannot recover while native recasts remain active")

    output[4338], output[4339] = 65, 12
    recasts = 13
    assert(not FC.Execution.CanReplanFromBags(oldJob) and not FC.Execution.ReplanFromBags(oldJob))
    recasts = 0
    settledAuction.auctionAwaiting = 1
    assert(not FC.Execution.CanReplanFromBags(oldJob) and not FC.Execution.ReplanFromBags(oldJob))
    settledAuction.auctionAwaiting = 0
    assert(FC.Execution.CanReplanFromBags(oldJob) and not FC.Queue.CanReplace(oldJob))
    output[4338] = 60
    assert(not FC.Execution.ReplanFromBags(oldJob) and oldJob.status == "uncertain" and #FC.Queue.GetJobs() == 1,
        "recovery cannot buy the missing cloth or leave a partially accepted replacement")
    output[4338] = 65
    local beforeCalls = craftCalls
    local ok, _, replacement = FC.Execution.ReplanFromBags(oldJob)
    assert(ok and replacement.status == "queued" and oldJob.status == "replaced"
        and replacement.replaces == oldJob.id and oldJob.replacement == replacement.id
        and failed.evidence == journal and failed.completedExecutions == 0
        and oldJob.requirements[1] == settledAuction and settledAuction.auctionSpent == 992
        and next(oldJob.reservations) == nil and #FC.Queue.GetJobs() == 2 and craftCalls == beforeCalls,
        "explicit bags replan retains the previous attempt and settled purchase without credit or spending")
    assert(replacement.tasks[1].recipeId == 3865 and replacement.tasks[1].remainingExecutions == 13
        and replacement.tasks[2].recipeId == 12079 and replacement.tasks[2].remainingExecutions == 5
        and replacement.reservations["4339"] == 12 and replacement.reservations["4338"] == 65
        and #replacement.requirements == 0 and not FC.Execution.CanReplanFromBags(oldJob),
        "the new five-bag order uses 12 carried bolts and prepares just the remaining 13")
    advance(0)

    local originalOn, originalEmit, originalPreview = FC.On, FC.Emit, FC.Logistics.Preview
    local handlers, recovered, recoveryPreviews = {}, 0, 0
    function FC:On(signal, callback) handlers[signal] = callback end
    loadModule("Execution")
    FC.On = originalOn
    function FC:Emit(signal, ...)
        if signal == "CRAFT_RECOVERY_REPLANNED" then recovered = recovered + 1 end
        if handlers[signal] then handlers[signal](self, ...) end
        return originalEmit(self, signal, ...)
    end
    function FC.Logistics.Preview(args, ...)
        if args.replaces and args.bagsOnly then recoveryPreviews = recoveryPreviews + 1 end
        return originalPreview(args, ...)
    end

    oldJob, failed, journal, settledAuction = stoppedJob()
    output[4338], output[4339] = 60, 12
    beforeCalls = craftCalls
    FC:Emit("QUEUE_CHANGED")
    FC.Execution.InventoryChanged({reliable = true})
    advance(0)
    assert(oldJob.status == "uncertain" and recoveryPreviews == 1 and recovered == 0 and craftCalls == beforeCalls,
        "coalesced signals do one silent recovery check and leave insufficient cloth under review")
    output[4338] = 65
    FC.Execution.InventoryChanged({reliable = true})
    event("BAG_UPDATE_DELAYED")
    event("TRADE_SKILL_LIST_UPDATE")
    advance(0)
    local automatic = assert(FC.Queue.GetJob(oldJob.replacement))
    assert(oldJob.status == "replaced" and failed.evidence == journal and recoveryPreviews == 3 and recovered == 1
        and automatic.tasks[1].remainingExecutions == 13 and automatic.tasks[2].remainingExecutions == 5
        and craftCalls == beforeCalls and not automatic.tasks[1].evidence,
        "bags-only recovery accepts exactly once and does not craft or buy in the background")

    oldJob = stoppedJob()
    output[4338], output[4339] = 65, 12
    local originalResolve, originalCanDispatch, originalDispatch = FC.Clients.Resolve,
        FC.Clients.CanDispatchQueuedCraft, FC.Clients.DispatchQueuedCraft
    local presses = 0
    FC.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
    end
    FC.Clients.CanDispatchQueuedCraft = function() return true end
    FC.Clients.DispatchQueuedCraft = function(task, _, batch, beforeClick)
        presses = presses + 1
        assert(oldJob.status == "replaced" and task.recipeId == 3865 and batch == 13 and beforeClick(batch))
        output[4338], output[4339] = 0, 25
        event("TRADE_SKILL_CRAFT_BEGIN", task.recipeId)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = task.outputItemID, quantity = batch, operationID = 3865})
        event("BAG_UPDATE_DELAYED")
        return true, nil, batch
    end
    local dispatched, _, continued, craftPhase = FC.Execution.ProcessClick(oldJob)
    advance(0)
    assert(dispatched and craftPhase == "dispatched" and continued.id == oldJob.replacement and recovered == 2
        and presses == 1 and continued.tasks[1].status == "complete" and continued.tasks[2].status == "pending",
        "an explicit Process can continue exactly one recovered batch before the scheduled replan runs")
    FC.Clients.Resolve, FC.Clients.CanDispatchQueuedCraft, FC.Clients.DispatchQueuedCraft =
        originalResolve, originalCanDispatch, originalDispatch
    FC.Emit, FC.Logistics.Preview = originalEmit, originalPreview
    FC.Catalog.Snapshot, C_TradeSkillUI = oldCatalog, oldTrade
end

local reviewSave = {}
assert(FC.Queue.Initialize(reviewSave))
FC.Clients.Resolve = function(task)
    return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
end
local witnessed, witnessedItem = beginWaitingBatch(991, 2)
local witnessedTask = witnessed.tasks[1]
observeOutput(witnessedItem, 991)
assert(witnessedTask.status == "in_flight" and witnessedTask.evidence.carriedResult.outputCount == 2
    and witnessedTask.evidence.carriedResult.executions == 1,
    "the exact result and matching carried delta must both survive a mid-batch reload")
assert(FC.Queue.Initialize(reviewSave))
loadModule("Execution")
output[witnessedItem] = 0

local unwitnessed = accept(992, open, 2, "observed:missing-carried-proof")
local unwitnessedTask = unwitnessed.tasks[1]
assert(FC.Queue.Begin(unwitnessed, unwitnessedTask, {beforeOutput = 0, batch = 2, maxYield = 2}))
FC.Queue.CraftEvent(unwitnessed, unwitnessedTask, 1, 2)
assert(FC.Queue.Initialize(reviewSave))
output[unwitnessedTask.outputItemID] = 2 -- A separate item gain after reload.
local _, unresolved = FC.Execution.ReconcileUncertain(unwitnessed)
assert(unresolved == FC.L.execUnproved and unwitnessedTask.completedExecutions == 0
    and witnessed.status == "uncertain", "explicit review must reject later bag gains and must stay on its selected job")
_, unresolved = FC.Execution.ReconcileUncertain({id = witnessed.id, tasks = witnessed.tasks})
assert(unresolved == FC.L.execNothingToReview and witnessed.status == "uncertain", "review must use the exact saved job")
FC.state.characterKey = "actor-B"
_, unresolved = FC.Execution.ReconcileUncertain(witnessed)
assert(unresolved == FC.L.execWrongActor and witnessed.status == "uncertain")
FC.state.characterKey, FC.state.build = "actor-A", 11509
_, unresolved = FC.Execution.ReconcileUncertain(witnessed)
assert(unresolved == FC.L.execWrongActor and witnessed.status == "uncertain")
FC.state.build = 16001
FC.Execution.ReconcileUncertain()
assert(witnessedTask.completedExecutions == 1 and witnessedTask.remainingExecutions == 1
    and witnessedTask.evidence.afterOutput == 2 and witnessed.status == "queued",
    "review must credit previously witnessed carry once even if that output was subsequently used")
_, unresolved = FC.Execution.ReconcileUncertain(witnessed)
assert(unresolved == FC.L.execNothingToReview and witnessedTask.completedExecutions == 1 and unwitnessed.status == "uncertain")
assert(FC.Queue.Cancel(unwitnessed.id) and unwitnessedTask.evidence.matchedExecutions == 1,
    "explicit removal of an unproved batch must preserve its work history")

-- The observed Free Action Potion plan recorded nine of ten oil crafts,
-- while all ten oils were carried and there were no reagents for a recast.
local recoverySave = {}
assert(FC.Queue.Initialize(recoverySave))
local oil = recipe(7836, open)
oil.outputItemID, oil.yield, oil.yieldMax = 6370, 1, 1
oil.characterKey, oil.completeness = FC.state.characterKey, "complete"
oil.reagents = {{itemID = 6358, quantity = 2}, {itemID = 3371, quantity = 1}}
local potion = recipe(6624, open)
potion.outputItemID, potion.yield, potion.yieldMax = 5634, 1, 1
potion.characterKey, potion.completeness = FC.state.characterKey, "complete"
potion.reagents = {{itemID = 6370, quantity = 2}, {itemID = 3820, quantity = 1}, {itemID = 3372, quantity = 1}}
FC.Catalog.Snapshot = function() return {recipesById = recipes, byOutput = {[oil.outputItemID] = {oil.id}}} end
FC.MarketAdapter.QuoteItems = function()
    return {[6358] = 1, [3371] = 1, [3820] = 1, [3372] = 1, [6370] = 10}
end
output[6358], output[3371], output[3820], output[3372], output[6370], output[5634] = 0, 0, 0, 0, 0, 0
local function originalPlan()
    return FC.Logistics.Preview({recipeId = potion.id, quantity = 5, choices = {[6370] = {source = "Make"}}})
end
local original = assert(FC.Queue.Accept(originalPlan(), originalPlan))
local oilTask, potionTask = original.tasks[1], original.tasks[2]
assert(oilTask.recipeId == 7836 and oilTask.executions == 10 and potionTask.executions == 5)
for index, requirement in ipairs(original.requirements) do
    output[requirement.itemID] = requirement.quantity
    assert(FC.Queue.CreditAcquisition(original, index, requirement.quantity, requirement.quantity) == requirement.quantity)
end
assert(FC.Queue.Begin(original, oilTask, {beforeOutput = 0, batch = 10, maxYield = 1}))
FC.Queue.CraftEvent(original, oilTask, 9, 9)
assert(not FC.Queue.Reconcile(original, oilTask, 9) and oilTask.evidence.carriedResult)
FC.Queue.MarkUncertain(original, oilTask)
assert(FC.Queue.ReconcilePartial(original, oilTask))
output[6358], output[3371], output[6370] = 0, 0, 10
assert(FC.Queue.Initialize(recoverySave))

local rival = {status = "ready", revision = "recovery-other-job", rootRecipeId = 955, rootItemID = 1955,
    tree = {itemID = 1955, children = {{itemID = 6370, ownedUsed = 1}}}, requirements = {},
    tasks = {{recipeId = 955, taskId = "t1", executions = 1}}}
local rivalJob = assert(FC.Queue.Accept(rival, function() return rival end))
do
    local availableTask, availableBatch = FC.Execution.GetReadyRestockCraft(original)
    assert(availableTask == potionTask and availableBatch == 4 and original.status == "queued" and not original.replacement,
        "four potions can use confirmed oil while the other job's reservation stays protected")
end
assert(FC.Queue.Cancel(rivalJob.id))
local _, recoveryBlocker = FC.Execution.ProcessNext(original, oilTask)
assert(recoveryBlocker == FC.L.execMissingMaterials and not original.replacement,
    "an explicit subcraft request keeps the exact missing-material blocker")

local changeBeforeClick = true
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(task.recipeId == 6624 and batch == 5)
    if changeBeforeClick then
        output[6370] = 9
        assert(not beforeClick(batch), "carried recovery must recheck full stock just before dispatch")
        return false, FC.L.clients.queueIntent
    end
    assert(beforeClick(batch))
    output[6370], output[3820], output[3372], output[5634] = 0, 0, 0, 5
    event("TRADE_SKILL_CRAFT_BEGIN", 6624)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5634, quantity = 5, operationID = 6624})
    return true, nil, batch
end
assert(not FC.Execution.ProcessNext(original) and original.status == "queued" and not original.replacement)
output[6370], changeBeforeClick = 10, false
local recovered, _, replacement = FC.Execution.ProcessNext(original)
assert(recovered and replacement.replaces == original.id and original.status == "replaced"
    and replacement.status == "complete" and replacement.tasks[1].completedExecutions == 5
    and #replacement.requirements == 0 and next(original.reservations) == nil
    and original.producedReservations["6370"] == nil and next(replacement.reservations) == nil
    and oilTask.completedExecutions == 9 and oilTask.evidence.matchedExecutions == 9,
    "physical oil supports the exact remaining root without inventing a tenth historical operation")

-- Native form preparation, initial queue acceptance and the intent
-- notification can each publish a carried change before native submission.
assert(FC.Queue.Initialize({}))
local baselineRecipe = recipe(986, open)
baselineRecipe.characterKey, baselineRecipe.completeness, baselineRecipe.yieldMax = FC.state.characterKey, "complete", 2
baselineRecipe.reagents = {{itemID = 9010, quantity = 1}}
local baselineItem = baselineRecipe.outputItemID
output[9010], output[baselineItem] = 1, 0
local preparing, unavailableAtIntent, unavailable, presses = true, false, false, 0
local count = FC.InventoryAdapter.Count
FC.InventoryAdapter.Count = function(id)
    if id == baselineItem and unavailable then return nil, "Inventory changed before Create." end
    return count(id)
end
function FC:Emit(signal)
    if signal ~= "QUEUE_CHANGED" then return end
    local job = newestJob()
    if not job or job.rootRecipeId ~= baselineRecipe.id then return end
    if preparing and job.status == "queued" then output[baselineItem] = 2 end
    if job.status == "running" then
        if preparing then output[baselineItem] = 3 end
        if unavailableAtIntent then unavailable = true end
    end
end
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(task.recipeId == baselineRecipe.id and batch == 1)
    if preparing then output[baselineItem] = 1 end
    if not beforeClick(batch) then return false, FC.L.clients.queueIntent end
    presses = presses + 1
    assert(newestJob().tasks[1].evidence.beforeOutput == 3)
    event("TRADE_SKILL_CRAFT_BEGIN", baselineRecipe.id)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = baselineItem, quantity = 2, operationID = 986})
    output[baselineItem] = 5
    event("BAG_UPDATE_DELAYED")
    return true, nil, batch
end
local baselineStarted, _, baselineJob = FC.Execution.CraftSelected(baselineRecipe.id, false)
assert(baselineStarted and baselineJob.status == "complete" and presses == 1
    and baselineJob.tasks[1].evidence.beforeOutput == 3 and baselineJob.tasks[1].evidence.afterOutput == 5,
    "reordered pre-click output publications must be outside the exact craft delta")

preparing, unavailableAtIntent = false, true
local prior = #FC.Queue.GetJobs()
local rejected, missingBaseline, unsubmittedJob = FC.Execution.CraftSelected(baselineRecipe.id, false)
assert(not rejected and missingBaseline == "Inventory changed before Create." and not unsubmittedJob
    and presses == 1 and #FC.Queue.GetJobs() == prior and not FC.Execution.IsBusy(),
    "an unavailable final baseline must discard an unsubmitted provisional Create job")

unavailable = false
local queued = accept(986, open, 1, "unavailable-baseline")
rejected, missingBaseline = FC.Execution.ProcessNext(queued)
assert(not rejected and missingBaseline == "Inventory changed before Create." and presses == 1
    and queued.status == "queued" and queued.tasks[1].status == "pending"
    and not queued.tasks[1].evidence and not FC.Execution.IsBusy(),
    "an unavailable final baseline leaves an accepted job pending without a replayable attempt")

-- A data-source notification can precede the ready native profession.
-- A later provider publication can settle the switch without pressing Create.
assert(FC.Queue.Initialize({}))
unavailable, unavailableAtIntent = false, false
loadModule("Execution")
local observedProfession, observedSource = 171, 1
local switchRequests, nativePresses = 0, 0
FC.Clients.CurrentProfessionID = function() return observedProfession, observedSource end
FC.Clients.SwitchProfession = function(id)
    assert(id == 197)
    switchRequests = switchRequests + 1
    return true
end
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(observedProfession == 197 and batch == 1 and beforeClick(batch))
    nativePresses = nativePresses + 1
    event("TRADE_SKILL_CRAFT_BEGIN", task.recipeId)
    output[task.outputItemID] = (output[task.outputItemID] or 0) + 2
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = task.outputItemID, quantity = 2, operationID = task.recipeId})
    return true, nil, batch
end

local function beginSwitch(id)
    observedProfession = 171
    local job = accept(id, 197, 1, "late-profession-ready")
    recipe(id, 197)
    local pressed = nativePresses
    assert(not FC.Execution.ProcessNext(job) and FC.Execution.IsBusy() and nativePresses == pressed)
    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    observedProfession = nil
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    advance(0)
    assert(FC.Execution.IsBusy() and nativePresses == pressed, "unready native source must keep waiting")
    return job
end

do (function()
    local earlier = accept(986, 197, 1, "earlier-other-ready-task")
    recipe(986, 197)
    local lateProvider = beginSwitch(987)
    local readyJob, readyTask
    local emit = FC.Emit
    function FC:Emit(signal, ...)
        if signal == "PROFESSION_SWITCH_READY" then readyJob, readyTask = ... end
        return emit(self, signal, ...)
    end
    observedProfession = 185
    FC.Execution.InventoryChanged({reliable = true}, {regions = {professions = true}})
    advance(0)
    assert(FC.Execution.IsBusy() and nativePresses == 0 and not readyJob,
        "a different ready profession must not settle the switch")
    observedProfession, observedSource = 197, 2
    FC.Execution.InventoryChanged({reliable = true}, {regions = {professions = true}})
    advance(0)
    FC.Emit = emit
    assert(not FC.Execution.IsBusy() and nativePresses == 0 and readyJob == lateProvider
        and readyTask == lateProvider.tasks[1], "late exact readiness reports the accepted job and step without crafting")
    assert(FC.Execution.GetReadyRestockCraft() == readyTask and not FC.Execution.GetRestockProfession())
    assert(FC.Execution.ProcessClick() and lateProvider.status == "complete" and nativePresses == 1
        and earlier.status == "queued", "the next general Process keeps the target even with earlier work in the new profession")
    assert(FC.Queue.Cancel(earlier.id))
end)() end

local nextClick = beginSwitch(988)
observedProfession, observedSource = 197, 3
assert(FC.Execution.ProcessNext(nextClick) and nextClick.status == "complete" and nativePresses == 2,
    "a fresh user click can consume late exact readiness without another switch")

local timeoutCheck = beginSwitch(989)
observedProfession, observedSource = 197, 4
advance(8)
assert(not FC.Execution.IsBusy() and FC.Execution.message == FC.L.execSwitched
    and nativePresses == 2 and timeoutCheck.status == "queued" and switchRequests == 3,
    "the watchdog checks the exact ready profession before declaring a timeout and never creates an item")

do
    observedProfession = nil
    local synchronous = accept(9999, 197, 1, "synchronous-profession-reveal")
    recipe(9999, 197)
    local asynchronousSwitch = FC.Clients.SwitchProfession
    FC.Clients.SwitchProfession = function(id)
        assert(id == 197)
        observedProfession, observedSource = id, 5
        return true
    end
    local result, reason = FC.Execution.ProcessNext(synchronous)
    assert(not result and reason == FC.L.execSwitched and not FC.Execution.IsBusy()
        and nativePresses == 2 and synchronous.status == "queued"
        and FC.Execution.GetReadyRestockCraft(synchronous) == synchronous.tasks[1],
        "a synchronous reveal without a native event re-arms the craft immediately without submitting it")
    FC.Clients.SwitchProfession = asynchronousSwitch
end

assert(FC.Queue.Initialize({}))
local clearedRunning = accept(990, 197, 2, "clear-native-batch")
local clearedRecipe = recipe(990, 197)
local clearedOutput = clearedRecipe.outputItemID
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(task == clearedRunning.tasks[1] and batch == 2 and beforeClick(batch))
    nativePresses = nativePresses + 1
    event("TRADE_SKILL_CRAFT_BEGIN", task.recipeId)
    return true, nil, batch
end
assert(FC.Execution.ProcessNext(clearedRunning))
assert(FC.Queue.Clear() and FC.Queue.IsClearing(clearedRunning) and FC.Execution.IsBusy())
output[clearedOutput] = 2
event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = clearedOutput, quantity = 2, operationID = 990})
event("UPDATE_TRADESKILL_CAST_STOPPED", false)
advance(3)
local clearedTask = clearedRunning.tasks[1]
assert(clearedRunning.status == "cancelled" and clearedTask.completedExecutions == 1
    and clearedTask.remainingExecutions == 1 and clearedTask.evidence.matchedExecutions == 1
    and not FC.Execution.IsBusy() and nativePresses == 3,
    "Clear must let the issued result settle before cancelling the unstarted remainder")

local clearedUnknown = accept(995, 197, 1, "clear-unconfirmed-batch")
recipe(995, 197)
FC.Clients.Craft = function(_, _, batch, beforeClick)
    assert(batch == 1 and beforeClick(batch))
    nativePresses = nativePresses + 1
    return true, nil, batch
end
assert(FC.Execution.ProcessNext(clearedUnknown) and FC.Queue.Clear())
advance(180)
assert(clearedUnknown.status == "running" and FC.Execution.IsBusy(),
    "a pending Clear cannot discard the submission merely because a clock elapsed")
event("TRADE_SKILL_CLOSE")
assert(clearedUnknown.status == "cancelled" and clearedUnknown.tasks[1].status == "uncertain"
    and clearedUnknown.tasks[1].evidence and not FC.Execution.IsBusy() and nativePresses == 4,
    "closing the native source releases the hidden batch and retains its unconfirmed evidence")

local silkPack = recipe(6693, 197)
silkPack.outputItemID, silkPack.yield = 5764, 1
FC.InventoryAdapter.GetRevision = function() return "bags:silk-pack:" .. tostring(output[5764] or 0) end
FC.Clients.Craft = function(task, _, batch, beforeClick)
    assert(task.recipeId == silkPack.recipeID and batch == 1 and beforeClick(batch))
    return true, nil, batch
end
output[5764] = 0
local packJob = queueRecipe(silkPack)
assert(FC.Execution.ProcessNext(packJob))
event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-1", 6693)
assert(packJob.status == "running" and packJob.tasks[1].evidence.exactPlayerCastCount == 1
    and not packJob.tasks[1].evidence.sawCraftEvent, "an exact cast needs a carried result")
output[5764] = 1
event("BAG_UPDATE_DELAYED")
assert(packJob.status == "complete" and packJob.tasks[1].completedExecutions == 1
    and packJob.tasks[1].evidence.confirmedByExactCasts == 1 and not FC.Execution.IsBusy(),
    "an exact Green Silk Pack cast and carried output must complete without any profession craft events")

local secondPack = queueRecipe(silkPack)
assert(FC.Execution.ProcessNext(secondPack))
output[5764] = 2
event("BAG_UPDATE_DELAYED")
event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-1", 6693)
event("UNIT_SPELLCAST_SUCCEEDED", "party1", "green-silk-pack-2", 6693)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "wrong-spell-near-green-silk-pack", 12079)
assert(secondPack.status == "running" and not secondPack.tasks[1].evidence.exactPlayerCastCount,
    "bag gains, duplicated casts and successes for another player or spell must not settle a new batch")
event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-2", 6693)
assert(secondPack.status == "complete" and secondPack.tasks[1].completedExecutions == 1
    and not FC.Execution.IsBusy(), "an exact new success can arrive after the matching bag update")

local conflictingPack = queueRecipe(silkPack)
assert(FC.Execution.ProcessNext(conflictingPack))
event("TRADE_SKILL_CRAFT_BEGIN", 12079)
event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-3", 6693)
output[5764] = 3
event("BAG_UPDATE_DELAYED")
advance(180)
assert(conflictingPack.tasks[1].completedExecutions == 0)
event("TRADE_SKILL_CLOSE")
assert(conflictingPack.status == "uncertain" and conflictingPack.tasks[1].completedExecutions == 0,
    "a different observed native recipe begin invalidates the player-cast fallback")
assert(FC.Queue.Cancel(conflictingPack.id))

local changedSourcePack = queueRecipe(silkPack)
assert(FC.Execution.ProcessNext(changedSourcePack))
event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-4", 6693)
observedSource = observedSource + 1
output[5764] = 4
event("BAG_UPDATE_DELAYED")
advance(180)
assert(changedSourcePack.tasks[1].completedExecutions == 0)
event("TRADE_SKILL_DATA_SOURCE_CHANGED")
assert(changedSourcePack.status == "uncertain" and changedSourcePack.tasks[1].completedExecutions == 0
    and not changedSourcePack.tasks[1].evidence.carriedResult,
    "a cast cannot be corroborated from a different profession data source")
assert(not FC.Execution.ReconcileUncertain(changedSourcePack) and FC.Queue.Cancel(changedSourcePack.id))

local nativeRecipe = recipe(10002, 197)
local otherRestockJob = queueRecipe(recipe(10003, 171))
FC.InventoryAdapter.GetRevision = function() return "bags:handoff:" .. tostring(output[nativeRecipe.outputItemID] or 0) end
local native = {}
FC.Clients.Craft = function(task, _, batch, onAttempt, onEntry)
    assert(task.recipeId == nativeRecipe.id and batch == 1)
    native.attempt, native.entry = onAttempt, onEntry
    return true, nil, "native_click", batch
end
local restockProfessionBefore = assert(FC.Execution.GetRestockProfession())
local nativeJob = queueRecipe(nativeRecipe)
assert(restockProfessionBefore.jobId == otherRestockJob.id
    and FC.Execution.GetReadyRestockCraft(nativeJob) == nativeJob.tasks[1] and not FC.Execution.GetRestockProfession(),
    "the Restock opener must not override a ready craft in the current profession")
local staged, _, pending, stage = FC.Execution.ProcessNext(nativeJob)
assert(staged and stage == "native_click" and pending == nativeJob and FC.Execution.HasNativeCraftPending()
    and not FC.Execution.IsBusy() and not nativeJob.tasks[1].evidence,
    "handing off to Blizzard keeps the exact unpressed order pending")
local nativeSelection = assert(FC.Execution.GetNativeCraftRecipe())
assert(nativeSelection.recipeID == nativeRecipe.id and nativeSelection.professionId == 197 and nativeSelection.batch == 1
    and nativeSelection == FC.Execution.GetNativeCraftRecipe() and not FC.Execution.GetReadyRestockCraft(nativeJob)
    and not FC.Execution.GetRestockProfession() and not FC.Execution.OpenRestockProfession(restockProfessionBefore),
    "the armed batch stays exact and temporarily replaces both Restock prompts")
do
    local exact, quantity, candidate, direct, prepare = FC.Execution.GetReadyRestockCraft(nil, true)
    assert(exact == nativeJob.tasks[1] and quantity == 1 and candidate == nativeJob and not direct and prepare
        and not FC.Execution.GetReadyRestockCraft(otherRestockJob, true),
        "a hidden or out-of-date native form can reoffer its own armed task for preparation")
    local inputs = exact.inputs
    exact.inputs = {{itemID = 90188, quantity = 1}}
    assert(not FC.Execution.GetReadyRestockCraft(nil, true), "retry still requires every input in bags")
    exact.inputs = inputs
    local recasts = C_TradeSkillUI.GetRemainingRecasts
    C_TradeSkillUI.GetRemainingRecasts = function() return 1 end
    assert(not FC.Execution.GetReadyRestockCraft(nil, true), "active native work prevents rearming")
    C_TradeSkillUI.GetRemainingRecasts = recasts
    local oldAttempt = native.attempt
    local ok, _, job, phase = FC.Execution.ProcessNext(candidate, exact, true)
    assert(ok and job == nativeJob and phase == "native_click"
        and not oldAttempt(1) and not exact.evidence and nativeJob.status == "queued",
        "an explicit retry replaces the armed preparation without creating a craft or receipt")
end
observedSource = observedSource + 1
assert(not FC.Execution.GetNativeCraftRecipe(), "a different native source cannot read the armed batch")
observedSource = observedSource - 1
local abandonedAttempt = native.attempt
local refreshes, emit = 0, FC.Emit
function FC:Emit(signal, ...)
    if signal == "EXECUTION_CHANGED" then refreshes = refreshes + 1 end
    return emit(self, signal, ...)
end
FC.Execution.CancelNativeCraft()
FC.Emit = emit
assert(not abandonedAttempt(1) and not nativeJob.tasks[1].evidence and not FC.Execution.GetNativeCraftRecipe()
    and FC.Execution.GetReadyRestockCraft(nativeJob) == nativeJob.tasks[1]
    and not FC.Execution.GetRestockProfession() and refreshes == 1,
    "cancelling the handoff leaves no live action and restores the ready craft before the remote opener")
assert(FC.Queue.Cancel(otherRestockJob.id))

assert(FC.Execution.ProcessNext(nativeJob))
native.entry()
assert(not FC.Execution.GetReadyRestockCraft(nil, true), "a real native entry owns the handoff")
event("TRADE_SKILL_CRAFT_BEGIN", nativeRecipe.id)
event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = nativeRecipe.outputItemID, quantity = 2})
assert(not native.attempt(nil, FC.L.clients.staleReagents) and not FC.Execution.HasNativeCraftPending()
    and not nativeJob.tasks[1].evidence, "early results from a mismatched native press leave the queued order untouched")
assert(FC.Execution.ProcessNext(nativeJob) and native.attempt(1))
assert(not FC.Execution.HasNativeCraftPending() and FC.Execution.IsBusy()
    and nativeJob.tasks[1].evidence.batch == 1 and nativeJob.tasks[1].status == "in_flight",
    "a matching native press starts observing the same saved task")
event("UNIT_SPELLCAST_SUCCEEDED", "player", "native-handoff-1", nativeRecipe.id)
output[nativeRecipe.outputItemID] = 2
event("BAG_UPDATE_DELAYED")
assert(nativeJob.status == "complete" and not FC.Execution.IsBusy() and not native.attempt(1),
    "only the exact native cast and carried result can complete the handed-off task once")

do
    local originalResolve, originalRevalidate = FC.Clients.Resolve, FC.Clients.RevalidateCraft
    FC.Clients.Resolve = function(task)
        return {kind = "forever", recipe = nativeRecipe, recipeID = task.recipeId, maxYield = 3}
    end
    FC.Clients.RevalidateCraft = function(task, prepared)
        assert(task.yield == 2 and prepared.maxYield == 3)
        return {maxYield = 5}
    end
    local raisedCap = queueRecipe(nativeRecipe)
    assert(FC.Execution.ProcessNext(raisedCap))
    native.entry()
    event("TRADE_SKILL_CRAFT_BEGIN", nativeRecipe.id)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = nativeRecipe.outputItemID, quantity = 5, operationID = 503})
    assert(native.attempt(1) and raisedCap.tasks[1].evidence.maxYield == 5,
        "the exact native entry can adopt a new maximum before saving the submission")
    output[nativeRecipe.outputItemID] = 7
    event("BAG_UPDATE_DELAYED")
    assert(raisedCap.status == "complete" and raisedCap.tasks[1].completedExecutions == 1
        and raisedCap.tasks[1].yield == 2, "the typed result and stock verify one cast under the new cap")

    FC.Clients.RevalidateCraft = function() return nil, FC.L.clients.staleYield end
    local changedMinimum = queueRecipe(nativeRecipe)
    assert(FC.Execution.ProcessNext(changedMinimum))
    native.entry()
    assert(not native.attempt(1) and changedMinimum.status == "uncertain"
        and changedMinimum.tasks[1].evidence.batch == 1 and changedMinimum.tasks[1].completedExecutions == 0,
        "an exact native press after a lost guaranteed yield is retained for review")
    assert(FC.Queue.Cancel(changedMinimum.id))
    FC.Clients.Resolve, FC.Clients.RevalidateCraft = originalResolve, originalRevalidate
end

local unobserved = accept(nativeRecipe.id, 197, 2, "native-handoff-capped")
FC.Clients.Craft = function(task, _, batch, onAttempt)
    assert(task.recipeId == nativeRecipe.id and batch == 2)
    native.attempt = onAttempt
    return true, nil, "native_click", 1
end
assert(FC.Execution.ProcessNext(unobserved) and FC.Execution.GetNativeCraftRecipe().batch == 1,
    "Restock exposes the authorized native count even when the queued remainder is larger")
advance(180)
assert(FC.Execution.HasNativeCraftPending() and not unobserved.tasks[1].evidence and unobserved.status == "queued",
    "waiting for a native Create click does not expire or submit the queued order")
FC.Execution.CancelNativeCraft()
assert(not FC.Execution.HasNativeCraftPending() and not native.attempt(1) and not unobserved.tasks[1].evidence
    and unobserved.status == "queued", "cancelling the native handoff leaves the unsubmitted queue intact")

assert(FC.Queue.Initialize({}))
local mageweaveBag = recipe(12079, 197)
mageweaveBag.name, mageweaveBag.outputItemID, mageweaveBag.yield = "Red Mageweave Bag", 10051, 1
mageweaveBag.yieldMax, mageweaveBag.characterKey, mageweaveBag.completeness = 1, FC.state.characterKey, "complete"
mageweaveBag.reagents = {{itemID = 2604, quantity = 2}, {itemID = 4339, quantity = 5}, {itemID = 8343, quantity = 2}}
local mageweaveBolt = recipe(3865, 197)
mageweaveBolt.name, mageweaveBolt.outputItemID, mageweaveBolt.yield = "Bolt of Mageweave", 4339, 1
mageweaveBolt.yieldMax, mageweaveBolt.characterKey, mageweaveBolt.completeness = 1, FC.state.characterKey, "complete"
mageweaveBolt.reagents = {{itemID = 4338, quantity = 5}}
local mageweaveCatalog = {recipesById = recipes, byOutput = {[4339] = {3865}, [10051] = {12079}}, revision = 8}
FC.Catalog.Snapshot = function() return mageweaveCatalog end
output[4338], output[4339], output[2604], output[8343], output[10051] = 125, 0, 10, 10, 0
FC.InventoryAdapter.GetRevision = function() return "bags:mageweave:" .. tostring(output[4339]) end
local preparations = {}
FC.Clients.Resolve = function(task)
    assert(task.recipeId == mageweaveBolt.id or output[4339] == 25,
        "the final recipe cannot be resolved for action before making its 25 bolts")
    return {kind = "forever", recipeID = task.recipeId, maxYield = 1}
end
FC.Clients.Craft = function(task, _, batch, onAttempt, onEntry)
    preparations[#preparations + 1] = {task = task, batch = batch, press = onAttempt, entry = onEntry}
    return true, nil, "native_click", batch
end
local bagsOnlyOrder = assert(FC.Execution.QueueAllSelected(mageweaveBag.id))
assert(#preparations == 0 and bagsOnlyOrder.summary.executions == 5 and #bagsOnlyOrder.tasks == 2
    and #bagsOnlyOrder.requirements == 0 and FC.Queue.Cancel(bagsOnlyOrder.id),
    "Queue All finds the same bag-funded route without preparing a native action")

do (function()
    local order = assert(FC.Execution.QueueAllSelected(mageweaveBag.id))
    local intermediate = order.tasks[1]
    output[2604] = 0
    local originalPolicy = FC.Logistics.ShouldAcquireBeforeCraft
    local fitsBeforeCraft = true
    FC.Logistics.ShouldAcquireBeforeCraft = function(job, task)
        return fitsBeforeCraft and job == order and task == intermediate
    end
    assert(not FC.Execution.GetReadyRestockCraft(order),
        "Pending must wait for final-stage materials when the entire order fits before crafting")
    local started, feedback = FC.Execution.ProcessNext(order, intermediate)
    assert(not started and feedback == FC.L.execRestockFirst,
        "Process must recheck the acquisition order before starting the intermediate craft")
    fitsBeforeCraft = false
    local task, batch = FC.Execution.GetReadyRestockCraft(order)
    assert(task == intermediate and batch == 25 and FC.Execution.ProcessNext(order, intermediate),
        "the 25-bolt step is ready when only the final bags need dye")
    FC.Logistics.ShouldAcquireBeforeCraft = originalPolicy
    FC.Execution.InventoryChanged({reliable = true})
    assert(FC.Execution.HasNativeCraftPending() and preparations[1].batch == 25 and order.status == "queued")
    output[4338] = 121
    FC.Execution.InventoryChanged({reliable = true})
    assert(not FC.Execution.HasNativeCraftPending() and not preparations[1].press(25),
        "the armed handoff is invalidated by a shortage in its own reagents")
    task, batch = FC.Execution.GetReadyRestockCraft(order)
    assert(task == intermediate and batch == 24, "a new press may prepare the smaller batch")
    output[4338] = 125
    preparations = {}

    local capacity, checks = 25, 0
    FC.Clients.GetCraftBagCapacity = function(_, _, amount)
        checks = checks + 1
        if capacity == 0 then return nil, FC.L.clients.noCapacity end
        return math.min(capacity, amount)
    end
    assert(FC.Execution.ProcessNext(order, intermediate) and preparations[1].batch == 25)
    local bagsChanged = {regions = {bags = true}}
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 100}, bagsChanged)
    local checked = checks
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 100}, bagsChanged)
    assert(checks == checked, "a duplicate notification does not recheck armed craft output")
    capacity = 0
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 101}, bagsChanged)
    assert(not FC.Execution.HasNativeCraftPending() and not preparations[1].press(25)
        and not FC.Execution.GetReadyRestockCraft(order) and intermediate.status == "pending",
        "losing all output room clears the armed batch and keeps the accepted queue")
    local openProfession = FC.Clients.CurrentProfessionID
    FC.Clients.CurrentProfessionID = function() end
    assert(not FC.Execution.GetRestockProfession(), "Pending should pause before offering to open a full-bag craft")
    capacity = 5
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 102}, bagsChanged)
    assert(FC.Execution.GetRestockProfession().quantity == 5, "bag relief restores the opener with the fitting batch")
    FC.Clients.CurrentProfessionID = openProfession
    local ready, readyBatch = FC.Execution.GetReadyRestockCraft(order)
    assert(ready == intermediate and readyBatch == 5)
    preparations = {}

    local freesSlots = 2
    FC.Clients.GetCraftBagCapacity = function(candidate, _, amount, estimateSpace)
        assert(estimateSpace and candidate == intermediate)
        return math.min(20, amount), nil, freesSlots
    end
    local selection, fitting, owner, _, _, freeSlots = FC.Execution.GetReadyRestockCraft(order, nil, true)
    assert(selection == intermediate and fitting == 20 and owner == order and freeSlots == 2,
        "a bag-space action offers its exact queue task and only the batch that fits")
    local originalProfession = FC.Clients.CurrentProfessionID
    FC.Clients.CurrentProfessionID = function() end
    local opening = assert(FC.Execution.GetRestockProfession(true))
    assert(opening.taskId == intermediate.taskId and opening.quantity == 20 and opening.freeSlots == 2)
    freesSlots = 0
    assert(not FC.Execution.OpenRestockProfession(opening), "a stale bag-space opener cannot change professions")
    freesSlots = 2
    FC.Clients.CurrentProfessionID = originalProfession
    assert(FC.Execution.ProcessClick(order, intermediate, true, true) and preparations[1].batch == 20)
    FC.Execution.CancelNativeCraft()

    local canDispatch, dispatch = FC.Clients.CanDispatchQueuedCraft, FC.Clients.DispatchQueuedCraft
    FC.Clients.CanDispatchQueuedCraft = function() return true end
    FC.Clients.DispatchQueuedCraft = function(candidate, _, amount, beforeClick)
        assert(candidate == intermediate and amount == 20)
        freesSlots = 0
        assert(not beforeClick(amount), "direct dispatch rechecks net free slots before submitting")
        return false, FC.L.clients.queueIntent, "not_submitted"
    end
    assert(not FC.Execution.ProcessClick(order, intermediate, true, true)
        and not intermediate.evidence and order.status == "queued")
    FC.Clients.CanDispatchQueuedCraft, FC.Clients.DispatchQueuedCraft = canDispatch, dispatch
    assert(not FC.Execution.GetReadyRestockCraft(order, nil, true),
        "a craft without proven net free slots is ineligible for the bag-space action")
    FC.Clients.GetCraftBagCapacity = nil
    preparations = {}

    output[2604] = 10
    assert(FC.Execution.GetReadyRestockCraft(order) == intermediate and output[4339] == 0,
        "the exact pending producer supplies the future bag inputs without requiring its bolts before crafting")
    assert(FC.Queue.Cancel(order.id))
end)() end

local queuedAndReady, _, bagOrder, nativePhase = FC.Execution.CraftSelected(mageweaveBag.id, true)
assert(queuedAndReady and nativePhase == "native_click" and bagOrder.status == "queued"
    and bagOrder.summary.requested == 5 and #bagOrder.requirements == 0 and not bagOrder.goal.autoBuyVendor
    and bagOrder.reservations["4338"] == 125 and bagOrder.reservations["2604"] == 10 and bagOrder.reservations["8343"] == 10,
    "Create All accepts the full five-bag chain from carried stock before a native action")
local boltStep, bagStep = bagOrder.tasks[1], bagOrder.tasks[2]
assert(boltStep.recipeId == 3865 and boltStep.executions == 25 and bagStep.recipeId == 12079 and bagStep.executions == 5
    and preparations[1].task == boltStep and preparations[1].batch == 25,
    "the exact 25-bolt prerequisite is handed off before the five final bags")
assert(not FC.Execution.GetActiveRestockCraft(), "a prepared batch is idle until the native click")
do
    local boltPress = preparations[1]
    local emit, progress = FC.Emit, {}
    function FC:Emit(signal, ...)
        if signal == "CRAFT_PROGRESS" then
            local _, remaining = FC.Execution.GetActiveRestockCraft()
            progress[#progress + 1] = remaining
        end
        return emit(self, signal, ...)
    end
    boltPress.entry()
    event("TRADE_SKILL_CRAFT_BEGIN", boltStep.recipeId)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 10051, quantity = 25, operationID = 12079})
    local firstResult = {itemID = 4339, quantity = 5, operationID = 3865}
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", firstResult)
    assert(boltStep.status == "pending" and not boltStep.evidence,
        "early observations alone must not start or credit the pending task")
    assert(boltPress.press(25) and boltStep.evidence.matchedExecutions == 5 and boltStep.status == "in_flight",
        "the exact native post-hook preserves synchronous observations and waits for carried output")
    local itemID, quantity = FC.Execution.GetActiveRestockCraft()
    assert(itemID == boltStep.outputItemID and quantity == 20 and progress[1] == 20,
        "confirmed output reduces the active Pending amount")
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", firstResult)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "bolt-result-one", boltStep.recipeId)
    assert(#progress == 1, "duplicate receipts and the same cast's success do not reduce it again")
    event("TRADE_SKILL_CRAFT_BEGIN", boltStep.recipeId)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 4339, quantity = 20, operationID = 3866})
    itemID, quantity = FC.Execution.GetActiveRestockCraft()
    assert(itemID == boltStep.outputItemID and quantity == 0 and progress[2] == 0 and #progress == 2,
        "Pending shows zero remaining while the batch still awaits its carried output")
    FC.Emit = emit
end
output[4338], output[4339] = 0, 25
event("BAG_UPDATE_DELAYED")
assert(boltStep.status == "complete" and bagStep.status == "pending" and #preparations == 1
    and not FC.Execution.GetActiveRestockCraft(),
    "the completed prerequisite records its carried output without auto-starting the final craft")
local readyForBags, _, _, bagPhase = FC.Execution.ProcessNext(bagOrder)
assert(readyForBags and bagPhase == "native_click" and preparations[2].task == bagStep and preparations[2].batch == 5,
    "the next explicit Process prepares the five-bag craft using its reserved bolts")
do
    local bagPress = preparations[2]
    bagPress.entry()
    event("TRADE_SKILL_CRAFT_BEGIN", bagStep.recipeId)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 10051, quantity = 5, operationID = 12079})
    advance(0)
    assert(bagPress.press(5) and not bagStep.evidence.matchedExecutions,
        "an early result cannot be credited to a later native invocation")
end
event("TRADE_SKILL_CRAFT_BEGIN", bagStep.recipeId)
event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 10051, quantity = 5, operationID = 12079})
assert(bagStep.evidence.matchedExecutions == 5 and bagOrder.status == "running")
output[10051] = 5
event("BAG_UPDATE_DELAYED")
assert(bagOrder.status == "complete" and bagStep.completedExecutions == 5,
    "a fresh matching begin and carried bags settle the final five crafts")

do
    local function verifyGroupedCrafts(finishedBolts)
        assert(FC.Queue.Initialize({}))
        preparations = {}
        local bag = recipe(6693, 197)
        bag.name, bag.outputItemID, bag.yield, bag.yieldMax = "Green Silk Pack", 5764, 1, 1
        bag.characterKey, bag.completeness = FC.state.characterKey, "complete"
        bag.reagents = {{itemID = 4305, quantity = 5}, {itemID = 4234, quantity = 3},
            {itemID = 2321, quantity = 3}, {itemID = 2605, quantity = 1}}
        local bolt = recipe(3839, 197)
        bolt.name, bolt.outputItemID, bolt.yield, bolt.yieldMax = "Bolt of Silk Cloth", 4305, 1, 1
        bolt.characterKey, bolt.completeness = FC.state.characterKey, "complete"
        bolt.reagents = {{itemID = 4306, quantity = 4}}
        FC.Catalog.Snapshot = function()
            return {recipesById = recipes, byOutput = {[4305] = {bolt.id}, [5764] = {bag.id}}, revision = 9}
        end
        FC.Clients.Resolve = function(task)
            if task.recipeId == bag.id and output[4305] < 5 then return nil, FC.L.execMissingMaterials end
            return {kind = "forever", recipeID = task.recipeId, maxYield = 1}
        end
        output[4306], output[4305], output[4234], output[2321], output[2605], output[5764] = 60, 0, 9, 9, 3, 0
        local orders = {}
        for index = 1, 3 do
            local function preview()
                return FC.Logistics.Preview({recipeId = bag.id, quantity = 1, bagsOnly = true})
            end
            orders[index] = assert(FC.Queue.Accept(preview(), preview))
            assert(orders[index].tasks[1].executions == 5)
        end

        if finishedBolts > 0 then
            local first = orders[1]
            assert(FC.Queue.Begin(first, first.tasks[1], {batch = finishedBolts, beforeOutput = 0}))
            FC.Queue.CraftEvent(first, first.tasks[1], finishedBolts, finishedBolts)
            output[4306], output[4305] = output[4306] - finishedBolts * 4, finishedBolts
            assert(FC.Queue.Reconcile(first, first.tasks[1], finishedBolts))
        end
        local remaining = 15 - finishedBolts
        output[4306] = remaining * 4 - 1
        local _, short = FC.Execution.GetReadyRestockCraft()
        assert(#FC.Queue.GetJobs() == 3 and short and short < remaining,
            "missing cloth prevents grouping all 15 crafts while smaller batches remain eligible")
        output[4306] = remaining * 4
        local ready, batch = FC.Execution.GetReadyRestockCraft()
        assert(ready.recipeId == bolt.id and batch == remaining and #FC.Queue.GetJobs() == 3 and #preparations == 0,
            "the Restock reminder advertises the grouped prerequisite without mutating the queue")

        local ok, _, combined = FC.Execution.ProcessClick(orders[1])
        assert(ok and combined.summary.requested == 3 and preparations[1].batch == remaining
            and preparations[1].task.recipeId == bolt.id and #preparations == 1
            and combined.reservations["4306"] == remaining * 4,
            "Process prepares all remaining bolts first, even when the oldest bag already has enough bolts")
        for _, order in ipairs(orders) do
            assert(order.status == "replaced" and order.replacement == combined.id and not next(order.reservations))
        end
        assert(preparations[1].press(remaining))
        event("TRADE_SKILL_CRAFT_BEGIN", bolt.id)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 4305, quantity = remaining, operationID = 3839})
        output[4306], output[4305] = 0, 15
        event("BAG_UPDATE_DELAYED")
        assert(combined.tasks[1].status == "complete" and combined.tasks[2].status == "pending"
            and #preparations == 1, "the final recipe waits for a separate press even with all fifteen bolts ready")

        assert(FC.Execution.ProcessClick(combined))
        assert(preparations[2].task.recipeId == bag.id and preparations[2].batch == 3 and preparations[2].press(3))
        event("TRADE_SKILL_CRAFT_BEGIN", bag.id)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 3, operationID = 6693})
        output[4305], output[4234], output[2321], output[2605], output[5764] = 0, 0, 0, 0, 3
        event("BAG_UPDATE_DELAYED")
        assert(combined.status == "complete" and combined.tasks[2].completedExecutions == 3)
    end
    verifyGroupedCrafts(0)
    verifyGroupedCrafts(5)
end

do (function()
    local originalCapacity = FC.Clients.GetCraftBagCapacity
    local greenPack, bolt = recipes[6693], recipes[3839]
    local blackPack = recipe(6695, 197)
    blackPack.name, blackPack.outputItemID, blackPack.yield, blackPack.yieldMax = "Black Silk Pack", 5765, 1, 1
    blackPack.characterKey, blackPack.completeness = FC.state.characterKey, "complete"
    blackPack.reagents = {{itemID = 4305, quantity = 5}, {itemID = 2321, quantity = 3}}
    FC.Catalog.Snapshot = function()
        return {recipesById = recipes, byOutput = {[4305] = {bolt.id}, [5764] = {greenPack.id},
            [5765] = {blackPack.id}}, revision = 10}
    end
    FC.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = 1}
    end

    local function verifySharedBolts(capacity, stoppedAfter, makeSpace, carriedBolts)
        assert(FC.Queue.Initialize({}))
        preparations = {}
        carriedBolts = carriedBolts or 0
        local firstOrderCasts, totalCasts = 20 - carriedBolts, 50 - carriedBolts
        output[4306], output[4305] = totalCasts * 4, carriedBolts
        output[4234], output[2321], output[2605] = 12, 30, 4
        output[5764], output[5765] = 0, 0
        FC.Clients.GetCraftBagCapacity = function(task, _, proposed, estimateSpace)
            if task.recipeId ~= bolt.id then return proposed end
            local fitting = math.min(capacity, proposed)
            return fitting, nil, estimateSpace and math.floor(fitting / 20) or nil
        end
        local function queuePack(pack, quantity)
            local function preview()
                return FC.Logistics.Preview({recipeId = pack.id, quantity = quantity, bagsOnly = true})
            end
            return assert(FC.Queue.Accept(preview(), preview))
        end
        local greenOrder, blackOrder = queuePack(greenPack, 4), queuePack(blackPack, 6)
        local greenBolts, blackBolts = greenOrder.tasks[1], blackOrder.tasks[1]
        assert(greenBolts.recipeId == bolt.id and greenBolts.executions == firstOrderCasts
            and blackBolts.recipeId == bolt.id and blackBolts.executions == 30)

        local function makeBolts(order, expected, completed)
            local task, count, _, _, _, freeSlots = FC.Execution.GetReadyRestockCraft(order, nil, makeSpace)
            assert(task and task.recipeId == bolt.id and count == expected,
                "Pending offers the shared bolt batch that fits")
            if makeSpace then assert(freeSlots == 2, "the shared batch frees two bag slots") end
            local before = #preparations
            assert(FC.Execution.ProcessClick(order, nil, makeSpace, makeSpace))
            local action = preparations[before + 1]
            assert(#preparations == before + 1 and action.task.recipeId == bolt.id and action.batch == expected,
                "Process prepares a single native action for the same shared batch")
            assert(action.press(expected))
            event("TRADE_SKILL_CRAFT_BEGIN", bolt.id)
            local made = completed or expected
            event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 4305, quantity = made, operationID = before + 1})
            output[4306], output[4305] = output[4306] - made * 4, output[4305] + made
            event("BAG_UPDATE_DELAYED")
            if made < expected then
                event("UPDATE_TRADESKILL_CAST_STOPPED", false)
                advance(3)
            end
            assert(not FC.Execution.IsBusy())
        end

        local firstBatch = math.min(capacity, totalCasts)
        makeBolts(greenOrder, firstBatch, stoppedAfter)
        local made = stoppedAfter or firstBatch
        assert(greenBolts.completedExecutions == math.min(made, firstOrderCasts)
            and blackBolts.completedExecutions == math.max(0, made - firstOrderCasts)
            and greenOrder.status == "queued" and blackOrder.status == "queued",
            "only confirmed shared output is credited to the original orders in queue order")
        if made < totalCasts then
            local nextOrder = made < firstOrderCasts and greenOrder or blackOrder
            makeBolts(nextOrder, totalCasts - made)
        end
        assert(blackBolts.status == "complete" and blackBolts.completedExecutions == 30
            and output[4306] == 0 and output[4305] == 50)
        for _, order in ipairs({greenOrder, blackOrder}) do
            local task, count = FC.Execution.GetReadyRestockCraft(order)
            assert(task == order.tasks[2] and count == order.tasks[2].executions,
                "each original order can finish with its own reserved bolts")
        end
    end

    verifySharedBolts(50)
    verifySharedBolts(35)
    verifySharedBolts(50, 12)
    verifySharedBolts(50, nil, true)
    verifySharedBolts(50, nil, nil, 7)
    FC.Clients.GetCraftBagCapacity = originalCapacity
end)() end

local blockedSave = {}
assert(FC.Queue.Initialize(blockedSave))
preparations = {}
FC.Catalog.Snapshot = function() return mageweaveCatalog end
FC.Clients.Resolve = function(task)
    return {kind = "forever", recipeID = task.recipeId, maxYield = 1}
end
output[4338], output[4339], output[2604], output[8343] = 125, 0, 10, 10
local blockedOrder = assert(FC.Execution.QueueAllSelected(mageweaveBag.id))
local blockedBolt = blockedOrder.tasks[1]
local currentVersion = FC.version
FC.version = "0.2.38-dev"
assert(FC.Queue.Begin(blockedOrder, blockedBolt, {batch = 25, beforeOutput = 0, maxYield = 1,
    recipeId = 3865, professionId = 197, sessionGeneration = 4, sourceCounter = 137,
    inventoryRevision = "builtin:2:13:33"}))
local blockedEvidence = blockedBolt.evidence
local originalRevision = blockedOrder.planRevision
FC.Queue.MarkUncertain(blockedOrder, blockedBolt, FC.L.execBlockedByClient)
FC.version = currentVersion
assert(FC.Queue.Initialize(blockedSave))
assert(FC.Execution.CanRetryBlockedCraft(blockedOrder) and not FC.Execution.ReconcileUncertain(blockedOrder)
    and blockedOrder.status == "uncertain", "Review does not replay the historical attempt")

for _, field in ipairs({"matchedExecutions", "exactPlayerCastCount", "reportedOutput", "afterOutput", "carriedResult"}) do
    blockedEvidence[field] = 1
    assert(not FC.Execution.CanRetryBlockedCraft(blockedOrder), "reject historical evidence of " .. field)
    blockedEvidence[field] = nil
end
mageweaveBolt.revision = mageweaveBolt.revision + 1
assert(not FC.Execution.CanRetryBlockedCraft(blockedOrder))
mageweaveBolt.revision = mageweaveBolt.revision - 1

local getInventoryStatus = FC.InventoryAdapter.GetStatus
FC.InventoryAdapter.GetStatus = function() return {reliable = false} end
assert(FC.Execution.CanRetryBlockedCraft(blockedOrder) and not FC.Execution.RetryBlockedCraft(blockedOrder),
    "metadata controls availability while the action requires reliable carried stock")
FC.InventoryAdapter.GetStatus = getInventoryStatus
output[4339] = 1
assert(not FC.Execution.RetryBlockedCraft(blockedOrder), "changed output cannot qualify a retry")
output[4339], output[4338] = 0, 130
local competingWork = assert(FC.Execution.QueueAllSelected(mageweaveBolt.id))
assert(competingWork.reservations["4338"] == 5)
output[4338] = 125
assert(not FC.Execution.RetryBlockedCraft(blockedOrder) and FC.Queue.Cancel(competingWork.id)
    and #preparations == 0, "the whole original batch must be available after competing reservations")

assert(FC.Execution.RetryBlockedCraft(blockedOrder) and blockedOrder.status == "queued"
    and blockedBolt.status == "pending" and blockedBolt.remainingExecutions == 25 and not blockedBolt.evidence
    and blockedBolt.retriedAttempt.evidence == blockedEvidence and blockedOrder.planRevision == originalRevision
    and blockedOrder.reservations["4338"] == 125 and #preparations == 0
    and not FC.Execution.CanRetryBlockedCraft(blockedOrder), "Retry reopens the original task and retains its evidence once")
assert(FC.Queue.Initialize(blockedSave))
local retriedReady, _, retriedJob, retriedPhase = FC.Execution.ProcessNext(blockedOrder)
assert(retriedReady and retriedJob == blockedOrder and retriedPhase == "native_click"
    and preparations[1].task == blockedBolt and preparations[1].batch == 25 and not blockedBolt.evidence
    and blockedBolt.retriedAttempt.evidence == blockedEvidence, "only a separate Process prepares the original 25-bolt retry")
FC.Execution.CancelNativeCraft()

do (function()
    local row = recipe(1991, open)
    local directCalls, nativeCalls = 0, 0
    local recasts, casting, channel, mode = 0, nil, nil, "complete"
    FC.name = "FluxLogistics"
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    UnitCastingInfo = function(unit) assert(unit == "player"); return casting end
    UnitChannelInfo = function(unit) assert(unit == "player"); return channel end
    FC.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = 2, maxExecutions = 2,
            choice = task.inputs[1] and {{itemID = task.inputs[1].itemID, quantity = 1}} or nil}
    end
    FC.Clients.CanDispatchQueuedCraft = function(live) return live.recipeID == row.id end
    FC.Clients.Craft = function(_, _, batch)
        nativeCalls = nativeCalls + 1
        return true, nil, "native_click", batch
    end
    FC.Clients.DispatchQueuedCraft = function(task, live, batch, beforeClick)
        directCalls = directCalls + 1
        assert(task.recipeId == row.id and live.recipeID == row.id and batch == 2)
        if mode == "unsupported" then return false, "not supported", "unsupported" end
        if mode == "changed-before-submit" then
            recasts = 1
            assert(not beforeClick(1), "a craft appearing during preflight blocks journaling and dispatch")
            return false, FC.L.execBusy, "not_submitted"
        end
        local count = mode == "pending-partial" and 2 or 1
        local beforeOutput = output[task.outputItemID] or 0
        assert(beforeClick(count) and task.status == "in_flight" and task.evidence.batch == count
            and task.evidence.dispatch == "process"
            and task.evidence.beforeOutput == beforeOutput, "the authorized direct batch was journaled before the call")
        if mode == "not-submitted" then return false, "stale native state", "not_submitted" end
        if mode == "attempted" then return false, "the native call rejected the craft", "attempted" end
        if mode == "raised" then error("the native call raised after entry") end
        if mode == "pending" or mode == "pending-partial" then return true, nil, count end
        if mode == "denied-after-begin" then event("TRADE_SKILL_CRAFT_BEGIN", row.id) end
        if mode == "denied" or mode == "denied-after-begin" then
            event("ADDON_ACTION_BLOCKED", FC.name, "C_TradeSkillUI.CraftRecipe()")
            return true, nil, 1
        end
        event("TRADE_SKILL_CRAFT_BEGIN", row.id)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = task.outputItemID, quantity = 2, operationID = 1991})
        output[task.outputItemID] = 2
        event("BAG_UPDATE_DELAYED")
        return true, nil, 1
    end
    local function freshJob()
        assert(FC.Queue.Initialize({}))
        output[row.outputItemID] = 0
        return accept(row.id, open, 3, "direct-process")
    end

    local directJob = freshJob()
    local task = directJob.tasks[1]
    local readyTask, batch, readyJob, canDirect = FC.Execution.GetReadyRestockCraft(directJob)
    assert(readyTask == task and batch == 2 and readyJob == directJob and canDirect and directCalls == 0)
    local _, _, _, phase = FC.Execution.ProcessNext(directJob, task)
    assert(phase == "native_click" and nativeCalls == 1 and directCalls == 0 and not task.evidence,
        "an internal continuation can prepare a native handoff without direct dispatch")
    FC.Execution.CancelNativeCraft()
    local ok, _, returned
    ok, _, returned, phase = FC.Execution.ProcessClick(directJob, task)
    assert(ok and returned == directJob and phase == "dispatched" and directCalls == 1 and nativeCalls == 1
        and task.completedExecutions == 1 and task.remainingExecutions == 2 and directJob.status == "queued",
        "one explicit click dispatches one bounded batch and reconciles the carried result once")

    directJob, mode = freshJob(), "denied"
    task = directJob.tasks[1]
    ok, _, _, phase = FC.Execution.ProcessClick(directJob, task)
    assert(not ok and phase == "direct_denied" and task.status == "pending" and not task.evidence
        and nativeCalls == 1 and directCalls == 2, "proven denial does not start a second action on that click")
    _, _, _, canDirect = FC.Execution.GetReadyRestockCraft(directJob)
    assert(canDirect == false and not FC.Execution.IsBusy())
    ok, _, _, phase = FC.Execution.ProcessClick(directJob, task)
    assert(ok and phase == "native_click" and nativeCalls == 2 and directCalls == 2,
        "a fresh click selects the native fallback after a proven exact denial")
    FC.Execution.CancelNativeCraft()

    for _, result in ipairs({"attempted", "raised", "denied-after-begin"}) do
        directJob, mode = freshJob(), result
        local calls = directCalls
        assert(not FC.Execution.ProcessClick(directJob) and directJob.status == "uncertain"
            and directJob.tasks[1].evidence and not FC.Execution.ProcessClick(directJob)
            and directCalls == calls + 1 and nativeCalls == 2,
            "an attempted or ambiguous action requires review before another dispatch: " .. result)
    end

    directJob, mode = freshJob(), "pending"
    assert(FC.Execution.ProcessClick(directJob) and directJob.status == "running")
    event("ADDON_ACTION_FORBIDDEN", FC.name, "BuyMerchantItem()")
    event("ADDON_ACTION_FORBIDDEN", "OtherAddon", "CraftRecipe()")
    assert(directJob.status == "running", "a different protected action or addon cannot release the craft journal")
    event("ADDON_ACTION_FORBIDDEN", FC.name, "CraftRecipe()")
    assert(directJob.status == "queued" and not directJob.tasks[1].evidence and nativeCalls == 2,
        "a matching delayed denial without evidence releases the exact original task")

    directJob, mode = freshJob(), "not-submitted"
    ok = FC.Execution.ProcessClick(directJob)
    assert(not ok and directJob.status == "queued" and not directJob.tasks[1].evidence and nativeCalls == 2,
        "a proven pre-call rejection leaves the queue pending without a second action")

    directJob, mode = freshJob(), "unsupported"
    ok, _, _, phase = FC.Execution.ProcessClick(directJob)
    assert(ok and phase == "native_click" and nativeCalls == 3 and not directJob.tasks[1].evidence,
        "before any journal or action an unsupported dispatch can prepare the native fallback")
    FC.Execution.CancelNativeCraft()

    directJob, mode = freshJob(), "changed-before-submit"
    local calls = directCalls
    recasts = 1
    assert(not FC.Execution.GetReadyRestockCraft(directJob) and not FC.Execution.ProcessClick(directJob))
    recasts, casting = 0, "Another craft"
    assert(not FC.Execution.ProcessClick(directJob))
    casting, channel = nil, "Another channel"
    assert(not FC.Execution.ProcessClick(directJob))
    channel, recasts = nil, nil
    assert(not FC.Execution.ProcessClick(directJob) and directCalls == calls)
    recasts = 0
    assert(not FC.Execution.ProcessClick(directJob) and directCalls == calls + 1 and nativeCalls == 3
        and directJob.status == "queued" and not directJob.tasks[1].evidence,
        "another cast, channel, recast or unavailable native state cannot dispatch queued work")

    recasts = 0
    FC.InventoryAdapter.GetStatus = function() return {reliable = true, source = "builtin", sourceGeneration = 1} end
    for index, consumed in ipairs({true, false}) do
        directJob, mode = freshJob(), "pending-partial"
        task = directJob.tasks[1]
        task.inputs = {{itemID = 7000, quantity = 3}}
        output[7000] = 3
        assert(FC.Execution.ProcessClick(directJob) and task.evidence.batch == 2)
        local guid = "direct-partial-" .. index
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, row.id)
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, row.id)
        assert(FC.Queue.VisibleCompletedExecutions(task) == 0, "a cast alone leaves the visible quantity unchanged")
        output[task.outputItemID] = 2
        if consumed then output[7000] = 2 end
        event("BAG_UPDATE_DELAYED")
        assert(task.completedExecutions == 0 and task.status == "in_flight"
            and FC.Queue.VisibleCompletedExecutions(task) == (consumed and 1 or 0),
            "exact cast and matching output and inputs update the row before the batch ends")
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        advance(2)
        if consumed then
            assert(task.completedExecutions == 1 and task.remainingExecutions == 2 and directJob.status == "queued"
                and FC.Queue.VisibleCompletedExecutions(task) == 1,
                "the terminal cast credits one exact deterministic result and its consumed carried inputs")
        else
            assert(task.completedExecutions == 0 and directJob.status == "running",
                "without corresponding consumed inputs a partial cast cannot release the journal")
            event("TRADE_SKILL_CLOSE")
            assert(directJob.status == "uncertain")
        end
    end

    local function startInterruptibleBatch(guid, sawCraftBegin)
        local job = freshJob()
        local pending = job.tasks[1]
        pending.inputs = {{itemID = 7000, quantity = 3}}
        output[7000], mode = 3, "pending-partial"
        assert(FC.Execution.ProcessClick(job) and pending.evidence.batch == 2)
        if sawCraftBegin then event("TRADE_SKILL_CRAFT_BEGIN", row.id) end
        event("UNIT_SPELLCAST_SENT", "player", "", guid, row.id)
        event("UNIT_SPELLCAST_START", "player", guid, row.id)
        return job, pending
    end

    directJob, task = startInterruptibleBatch("interrupted-exact", true)
    local revision, pressed = directJob.planRevision, directCalls
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "interrupted-exact", row.id)
    assert(directJob.status == "queued" and not FC.Execution.IsBusy(),
        "a witnessed first-cast interruption with unchanged stock reopens the order in the stop event")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(3)
    assert(FC.Queue.GetJob(directJob.id) == directJob and directJob.planRevision == revision
        and directJob.status == "queued" and task.status == "pending" and task.completedExecutions == 0
        and task.remainingExecutions == 3 and directCalls == pressed and nativeCalls == 3,
        "an exact interrupted cast with unchanged stock returns the same job to Process without replay")
    assert(FC.Execution.ProcessClick(directJob, task) and directCalls == pressed + 1
        and task.evidence.batch == 2 and task.status == "in_flight", "a fresh click starts the same authorized batch")
    event("UNIT_SPELLCAST_START", "player", "interrupted-second-press", row.id)
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "interrupted-second-press", row.id)
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    assert(not FC.Execution.IsBusy())

    directJob, task = startInterruptibleBatch("interrupted-after-input-change", true)
    output[7000] = 2
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "interrupted-after-input-change", row.id)
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(3)
    assert(directJob.status == "running" and task.completedExecutions == 0,
        "changed carried inputs do not prove an interrupted batch made nothing")
    event("TRADE_SKILL_CLOSE")
    assert(directJob.status == "uncertain")

    directJob, task = startInterruptibleBatch("interrupted-expected-guid", false)
    pressed = directCalls
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "interrupted-different-guid", row.id)
    advance(180)
    assert(directJob.status == "running" and task.remainingExecutions == 3 and directCalls == pressed,
        "another cast's interruption cannot terminate the selected batch regardless of elapsed time")
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "interrupted-expected-guid", row.id)
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    assert(directJob.status == "queued" and task.remainingExecutions == 3 and directCalls == pressed,
        "the exact witnessed interruption reopens the unchanged batch without another submission")

    directJob, task = startInterruptibleBatch("interrupted-native-stop", true)
    pressed, recasts = directCalls, 1
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(0)
    assert(directJob.status == "running", "a native stop does not release a batch while recasts remain")
    recasts = 0
    event("BAG_UPDATE_DELAYED")
    assert(directJob.status == "queued" and task.remainingExecutions == 3 and directCalls == pressed
        and not FC.Execution.IsBusy(),
        "the pending native stop can resume from unchanged stock without a second stop event or spellcast GUID")

    do
        local clients = FC.Clients
        local resolve, dispatch, readAvailability = clients.Resolve, clients.DispatchQueuedCraft,
            clients.ReadQueuedCraftAvailability
        local nativeLimit, submitLimit, dispatched = 5, 5, 0
        clients.Resolve = function()
            return {kind = "forever", recipeID = row.id, maxYield = 2}
        end
        clients.ReadQueuedCraftAvailability = function(live)
            assert(live.recipeID == row.id)
            return nativeLimit
        end
        clients.DispatchQueuedCraft = function(_, _, batch, beforeClick)
            local count = math.min(batch, submitLimit)
            if not beforeClick(count) then return false, FC.L.clients.queueIntent, "not_submitted" end
            dispatched = dispatched + 1
            return true, nil, count
        end
        assert(FC.Queue.Initialize({}))
        output[row.outputItemID] = 0
        local order = accept(row.id, open, 20, "direct-availability")
        local pending = order.tasks[1]
        local _, count = FC.Execution.GetReadyRestockCraft(order)
        assert(count == 5, "Pending stays at the native count while the vendor receipt is settling")
        nativeLimit = 10
        _, count = FC.Execution.GetReadyRestockCraft(order)
        assert(count == 10, "the confirmed top-up enables the full ten casts")
        local ok, reason = FC.Execution.ProcessClick(order, pending, true, nil, 5)
        assert(not ok and reason == FC.L.offerChanged and dispatched == 0 and not pending.evidence,
            "a stale five-cast action does not submit the new ten-cast batch")
        ok, reason = FC.Execution.ProcessClick(order, pending, true, nil, 10)
        assert(not ok and reason == FC.L.clients.changedAmount and dispatched == 0 and not pending.evidence,
            "native availability shrinking during final validation never starts an unapproved partial batch")
        submitLimit = 10
        local _, _, _, phase = FC.Execution.ProcessClick(order, pending, true, nil, 10)
        assert(phase == "dispatched" and pending.evidence.batch == 10 and dispatched == 1,
            "one Pending press submits the exact ten casts advertised")
        event("TRADE_SKILL_CLOSE")
        assert(FC.Queue.Initialize({}))
        output[row.outputItemID], nativeLimit = 0, 2000
        order = accept(row.id, open, 2400, "native-count-cap")
        _, count = FC.Execution.GetReadyRestockCraft(order)
        assert(count == 999, "Pending respects the client's native batch ceiling before the click")
        clients.Resolve, clients.DispatchQueuedCraft, clients.ReadQueuedCraftAvailability = resolve, dispatch, readAvailability
    end

    row.name, row.outputItemID, row.yield, row.yieldMax = "Green Silk Pack", 5764, 1, 1
    row.characterKey, row.completeness = FC.state.characterKey, "complete"
    row.reagents = {{itemID = 4305, quantity = 5}, {itemID = 4234, quantity = 3},
        {itemID = 2321, quantity = 3}, {itemID = 2605, quantity = 1}}
    FC.Clients.Resolve = function()
        return {kind = "forever", recipeID = row.id, maxYield = 1, choice = row.reagents}
    end
    local function startBagBatch()
        assert(FC.Queue.Initialize({}))
        output[5764], output[4305], output[4234], output[2321], output[2605] = 1, 10, 6, 6, 2
        local function preview()
            return FC.Logistics.Preview({recipeId = row.id, quantity = 2, bagsOnly = true})
        end
        local job = assert(FC.Queue.Accept(preview(), preview))
        mode = "pending-partial"
        assert(FC.Execution.ProcessClick(job))
        return job, job.tasks[1]
    end
    local function bagUpdate(made, carried)
        output[5764] = carried
        for _, reagent in ipairs(row.reagents) do output[reagent.itemID] = (2 - made) * reagent.quantity end
        event("BAG_UPDATE_DELAYED")
    end

    directJob, task = startBagBatch()
    bagUpdate(2, 3)
    assert(directJob.status == "complete" and task.completedExecutions == 2
        and task.evidence.confirmedByDirectStock == 2 and not FC.Execution.IsBusy(),
        "the full bag and reagent deltas settle a successful dispatch without spellcast or profession results")

    local captureOrder, observePrefix, confirmOrder = FC.Clients.CaptureCraftStackOrder,
        FC.Clients.ObserveCraftStackPrefix, FC.Clients.ConfirmCraftStackOrder
    local observation, sampled, finalized = {}
    FC.Clients.CaptureCraftStackOrder = function() return observation end
    FC.Clients.ObserveCraftStackPrefix = function(capture, count)
        assert(capture == observation)
        sampled = count
    end
    FC.Clients.ConfirmCraftStackOrder = function(_, capture, count)
        assert(capture == observation)
        finalized = count
    end
    directJob, task = startBagBatch()
    output[5764] = 2
    event("BAG_UPDATE_DELAYED")
    assert(not sampled, "an output-only bag update cannot establish the reagent stack order")
    bagUpdate(1, 2)
    assert(task.status == "in_flight" and FC.Queue.VisibleCompletedExecutions(task) == 1 and sampled == 1,
        "an exact carried prefix can establish the first empty slot before the native batch ends")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(2)
    assert(directJob.status == "queued" and task.completedExecutions == 1 and task.remainingExecutions == 1 and finalized == 1,
        "after a verified partial craft only the outstanding bag remains")
    FC.Clients.CaptureCraftStackOrder, FC.Clients.ObserveCraftStackPrefix, FC.Clients.ConfirmCraftStackOrder =
        captureOrder, observePrefix, confirmOrder

    local originalGUID = UnitGUID
    UnitGUID = function(unit) assert(unit == "player"); return "fixture-player" end
    LOOT_ITEM_CREATED_SELF = "You |4make:makes;: %s."
    LOOT_ITEM_CREATED_SELF_MULTIPLE = "You make %2$d of %1$s."
    local link = "|cnIQ1:|Hitem:5764:0|h[Green Silk Pack]|h|r"
    local function loot(text, line, guid)
        event("CHAT_MSG_LOOT", text, "", "", "", "", "", 0, 0, "", 0, line, guid or "fixture-player")
    end
    directJob, task = startBagBatch()
    bagUpdate(2, 2)
    loot("You receive loot: " .. link .. ".", 1)
    loot("You make 2 of " .. link .. ".", 2, "other-player")
    loot("You make: " .. link .. ".", 3)
    loot("You make: " .. link .. ".", 3)
    assert(directJob.status == "running" and task.completedExecutions == 0,
        "ordinary loot, other players and duplicate chat lines cannot settle a craft")
    loot("You make: " .. link .. ".", 4)
    assert(directJob.status == "complete" and task.completedExecutions == 2
        and task.evidence.afterOutput == 2 and task.evidence.confirmedByCreatedOutput == 2,
        "two matching item-creation messages and the exact consumed reagents settle both bags despite the smaller net gain")

    directJob, task = startBagBatch()
    loot("You make 2 of " .. link .. ".", 5)
    assert(directJob.status == "running", "a creation message still waits for the carried reagent snapshot")
    bagUpdate(2, 2)
    assert(directJob.status == "complete" and task.evidence.confirmedByCreatedOutput == 2,
        "a localized aggregate creation notice can arrive before the bags update")

    directJob, task = startBagBatch()
    bagUpdate(1, 1)
    loot("You make: " .. link .. ".", 7)
    assert(directJob.status == "running" and task.completedExecutions == 0,
        "a single receipt with no net output waits until the batch stops")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    assert(directJob.status == "queued" and task.completedExecutions == 1 and task.remainingExecutions == 1
        and FC.Execution.GetReadyRestockCraft(directJob) == task,
        "the exact partial create and reagent usage restore Process and the Restock button after the output moved")

    directJob, task = startBagBatch()
    output[5764], output[4305], output[4234], output[2321] = 3, 0, 0, 0
    event("BAG_UPDATE_DELAYED")
    loot("You make 2 of " .. link .. ".", 6)
    advance(180)
    assert(directJob.status == "running" and task.completedExecutions == 0,
        "elapsed time, output and chat cannot settle the job with an inconsistent carried balance")
    event("TRADE_SKILL_CLOSE")
    assert(directJob.status == "uncertain" and task.completedExecutions == 0)
    UnitGUID = originalGUID
end)() end

do (function()
    local bags, bolt = recipe(6693, 197), recipe(3839, 197)
    bags.outputItemID, bolt.outputItemID = 5764, 4305
    for _, row in ipairs({bags, bolt}) do
        row.yield, row.yieldMax, row.completeness, row.characterKey = 1, 1, "complete", FC.state.characterKey
    end
    bags.reagents = {{itemID = 4305, quantity = 5}, {itemID = 4234, quantity = 3},
        {itemID = 2321, quantity = 3}, {itemID = 2605, quantity = 1}}
    bolt.reagents = {{itemID = 4306, quantity = 4}}
    FC.Catalog.Snapshot = function() return {recipesById = recipes, byOutput = {[4305] = {3839}}} end
    local recasts, clicks, nativeClicks = 0, 0, 0
    local reliable, source = true, "builtin"
    FC.InventoryAdapter.GetStatus = function()
        return {source = source, sourceGeneration = 1, reliable = reliable}
    end
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    UnitCastingInfo, UnitChannelInfo = function() end, function() end
    FC.Clients.Resolve = function(task)
        local row = recipes[task.recipeId]
        return {kind = "forever", recipeID = row.id, maxYield = 1, choice = row.reagents}
    end
    FC.Clients.CanDispatchQueuedCraft = function(live) return live.recipeID == 6693 end
    FC.Clients.DispatchQueuedCraft = function(task, _, batch, beforeClick)
        clicks = clicks + 1
        assert(task.recipeId == 6693 and (batch == 4 or batch == 2) and beforeClick(batch))
        return true, nil, batch
    end
    FC.Clients.Craft = function(task, _, batch)
        nativeClicks = nativeClicks + 1
        assert(task.recipeId == 6693 and batch == 2)
        return true, nil, "native_click", batch
    end
    FC.version = "0.2.52-dev"
    local function order(quantity, reserveMaterials)
        open, recasts, source, reliable, timers = 197, 0, "builtin", true, {}
        quantity = quantity or 4
        local state = {}
        assert(FC.Queue.Initialize(state))
        loadModule("Execution")
        output[5764], output[4305], output[4306] = 0, 0, 20 * quantity
        output[4234], output[2321], output[2605] = 3 * quantity, 3 * quantity, quantity
        local peer, missing = nil, false
        if reserveMaterials then peer, missing = reserveMaterials() end
        local function preview()
            return FC.Logistics.Preview({recipeId = 6693, quantity = quantity, intent = "additional", bagsOnly = not missing,
                choices = {[4305] = {source = "Make"}}})
        end
        local job = assert(FC.Queue.Accept(preview(), preview))
        local producer, root = job.tasks[1], job.tasks[2]
        local bolts = 5 * quantity
        assert(producer.recipeId == 3839 and producer.executions == bolts
            and root.recipeId == 6693 and root.executions == quantity)
        assert(FC.Queue.Begin(job, producer, {beforeOutput = 0, batch = bolts, maxYield = 1}))
        FC.Queue.CraftEvent(job, producer, bolts, bolts)
        output[4305], output[4306] = bolts, 0
        assert(FC.Queue.Reconcile(job, producer, bolts))
        return state, job, root, peer
    end
    local function reload(state)
        timers = {}
        assert(FC.Queue.Initialize(state))
        loadModule("Execution")
    end
    local function carryTwo()
        output[5764], output[4305], output[4234], output[2321], output[2605] = 2, 10, 6, 6, 2
    end
    local function inventoryChanged()
        event("BAG_UPDATE_DELAYED")
        advance(0)
    end

    local state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task) and task.evidence.carriedStock.inputs[4305].before == 20)
    carryTwo()
    inventoryChanged()
    assert(task.evidence.carriedStock.executions == 2 and task.completedExecutions == 0,
        "the precise two-pack receipt is durable while the accepted four-operation batch remains active")
    reload(state)
    recasts = 1
    inventoryChanged()
    assert(job.status == "uncertain" and task.completedExecutions == 0, "live recasts keep a saved batch held")
    recasts, output[5764] = 0, 0
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(0)
    assert(job.status == "queued" and task.completedExecutions == 2 and task.remainingExecutions == 2
        and task.recoveredAttempts[1].kind == "stock" and clicks == 1 and nativeClicks == 0,
        "the witnessed partial settles once after reload even if the observed output moved")

    state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task))
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-one", 6693)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "green-silk-pack-two", 6693)
    assert(task.evidence.exactPlayerCastCount == 2 and not task.evidence.carriedStock.executions)
    reload(state)
    carryTwo()
    output[5764], output[2605] = 0, 3
    inventoryChanged()
    assert(job.status == "uncertain" and task.completedExecutions == 0,
        "the output and casts still need consistent consumption of every exact reagent")
    output[2605], source = 2, "syndicator"
    inventoryChanged()
    assert(job.status == "uncertain", "a differently sourced bag count cannot corroborate this saved baseline")
    source, reliable = "builtin", false
    inventoryChanged()
    assert(job.status == "uncertain", "an unqualified bag snapshot cannot corroborate the attempt")
    reliable = true
    inventoryChanged()
    assert(job.status == "queued" and task.completedExecutions == 2 and task.remainingExecutions == 2,
        "exact persisted player casts plus corroborating reagent usage resume this job even after the output moved")

    state, job, task = order()
    assert(FC.Queue.Begin(job, task, {beforeOutput = 0, batch = 4, maxYield = 1,
        recipeId = 6693, professionId = 197, dispatch = "process", inventoryRevision = "builtin:1:2:3"}))
    FC.Queue.MarkUncertain(job, task, FC.L.execTimedOut)
    reload(state)
    carryTwo()
    open, recasts, output[4234] = nil, nil, 5 -- One already-acquired unit is currently outside bags.
    inventoryChanged()
    assert(job.status == "uncertain" and task.completedExecutions == 0, "a bare later stock gain stays unproved")
    local recovery = assert(FC.Execution.GetCarriedOutputRecovery(job))
    assert(recovery.jobId == job.id and recovery.taskId == task.taskId and recovery.itemID == 5764
        and recovery.quantity == 2 and recovery.remainingExecutions == 2)
    output[5764] = 1
    assert(not FC.Execution.ResumeWithCarriedOutput(job, recovery) and task.completedExecutions == 0,
        "a stale displayed output count cannot change the queue")
    output[5764] = 2
    local ok, _, exact = FC.Execution.ResumeWithCarriedOutput(job, recovery)
    assert(ok and exact == task and FC.Queue.GetJob(job.id) == job and job.status == "queued"
        and task.completedExecutions == 2 and task.remainingExecutions == 2 and task.fulfilledFromCarried == 2
        and task.recoveredAttempts[1].kind == "carried" and task.recoveredAttempts[1].evidence.sawCraftEvent == false
        and not task.nativeHandoffOnly and FC.Queue.OutstandingOutput(job) == 2 and clicks == 2 and nativeClicks == 0,
        "explicitly counting the two carried packs preserves the job and the unproved attempt without replay")
    assert(not FC.Execution.ResumeWithCarriedOutput(job, recovery) and task.completedExecutions == 2,
        "a reused confirmation cannot consume the same carried stock twice")
    task.nativeHandoffOnly = true -- A legacy saved recovery must not reroute the revised Process action.
    reload(state)
    assert(not FC.Queue.AreJobInputsCarried(job, FC.InventoryAdapter.Count))
    assert(not FC.Execution.GetReadyRestockCraft(job), "the direct action waits for verified native idle")
    open, recasts = 197, 0
    local ready, readyBatch, readyJob, direct = FC.Execution.GetReadyRestockCraft(job)
    assert(ready == task and readyBatch == 1 and readyJob == job and direct,
        "the recovered final step offers the one execution already covered by carried stock")
    output[4234] = 6
    assert(FC.Queue.AreJobInputsCarried(job, FC.InventoryAdapter.Count))
    ready, readyBatch, readyJob, direct = FC.Execution.GetReadyRestockCraft(job)
    assert(ready == task and readyBatch == 2 and readyJob == job and direct)
    local nextRecipe = recipe(6698, 197)
    nextRecipe.yield, nextRecipe.yieldMax, nextRecipe.completeness = 1, 1, "complete"
    nextRecipe.characterKey = FC.state.characterKey
    nextRecipe.reagents = {{itemID = 2321, quantity = 1}, {itemID = 2589, quantity = 1}}
    local carriedSilk, carriedLinen = output[4306], output[2589]
    output[4306], output[2589] = 1, 1
    output[2321] = output[2321] + 1
    local function previewNextRecipe()
        return FC.Logistics.Preview({recipeId = nextRecipe.id, quantity = 1, bagsOnly = true})
    end
    local nextJob = assert(FC.Queue.Accept(previewNextRecipe(), previewNextRecipe))
    local originalCapture, originalConfirm = FC.Clients.CaptureCraftStackOrder, FC.Clients.ConfirmCraftStackOrder
    local originalMove, originalMoveConfirmation = FC.Clients.MoveCraftReagentStack, FC.Clients.ConfirmCraftReagentMove
    local observations, stackCapture = 0, {status = {bagGeneration = 50}}
    local moves, placed, receipt = 0, false, {}
    FC.Clients.CaptureCraftStackOrder = function(capturedTask, _, batch)
        assert(capturedTask == task and batch == 2)
        return stackCapture
    end
    FC.Clients.ConfirmCraftStackOrder = function(capturedTask, capture, casts)
        assert(capturedTask == task and capture == stackCapture and casts == 2)
        observations = observations + 1
        if observations == 1 then return "pending" end
    end
    FC.Clients.MoveCraftReagentStack = function(scope)
        assert(scope.includeCarriedReagents and scope.outputItemID == task.outputItemID
            and job.status == "complete" and task.completedExecutions == 4 and recasts == 0)
        local reagents = {}
        for _, input in ipairs(scope.inputs) do
            assert(not reagents[input.itemID], "shared reagent IDs are inspected only once")
            reagents[input.itemID] = true
        end
        assert(reagents[4305] and reagents[4234] and reagents[2321] and reagents[2605],
            "packing keeps the finished task's direct reagents")
        assert(reagents[4306] and reagents[2589],
            "packing includes raw Silk Cloth from the finished prerequisite and Linen Cloth from the next local recipe")
        moves = moves + 1
        if moves == 1 then return "pending", receipt end
        return "blocked"
    end
    FC.Clients.ConfirmCraftReagentMove = function(pending)
        assert(pending == receipt)
        if placed then return true end
    end
    local _, _, _, phase = FC.Execution.ProcessClick(job, task)
    assert(phase == "dispatched" and clicks == 3 and nativeClicks == 0 and task.evidence.batch == 2,
        "once the missing material is gathered, a new press submits only the two remaining operations")
    output[5764], output[4305], output[4234], output[2321], output[2605] = 4, 0, 0, 1, 0
    inventoryChanged()
    assert(job.status == "complete" and task.completedExecutions == 4 and observations == 1 and moves == 0)
    FC.Execution.InventoryChanged({reliable = true}, {regions = {mail = true}})
    FC.Execution.InventoryChanged({reliable = false}, {regions = {bags = true}})
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 50}, {regions = {bags = true}})
    assert(observations == 1, "only a settled bag publication retries the confirmed cast observation")
    recasts = 1
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 51}, {regions = {bags = true}})
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 51}, {regions = {bags = true}})
    assert(observations == 2, "the stack observation is retried once without polling or later bag rescans")
    advance(0)
    assert(moves == 0, "the settled queue waits for the native batch to stop before touching a reagent stack")
    recasts = 0
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    advance(0)
    assert(moves == 1 and FC.Execution.IsBusy(), "a pending move is checked before starting another operation")
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 52}, {regions = {bags = true}})
    advance(0)
    assert(moves == 1 and FC.Execution.IsBusy(), "an unconfirmed move cannot create a new destination")
    placed = true
    FC.Execution.InventoryChanged({reliable = true, bagGeneration = 53}, {regions = {bags = true}})
    advance(0)
    assert(moves == 2 and not FC.Execution.IsBusy() and clicks == 3 and nextJob.status == "queued",
        "confirmed packing opens room and refreshes the queue without submitting another native batch")
    FC.Clients.CaptureCraftStackOrder, FC.Clients.ConfirmCraftStackOrder = originalCapture, originalConfirm
    FC.Clients.MoveCraftReagentStack, FC.Clients.ConfirmCraftReagentMove = originalMove, originalMoveConfirmation
    output[4306], output[2589] = carriedSilk, carriedLinen

    do
        local savedState, pendingJob, pendingTask = order()
        assert(FC.Queue.Begin(pendingJob, pendingTask, {beforeOutput = 0, batch = 2, maxYield = 1}))
        FC.Queue.CraftEvent(pendingJob, pendingTask, 2, 2)
        carryTwo()
        assert(FC.Queue.Reconcile(pendingJob, pendingTask, output[5764])
            and pendingTask.evidence.afterOutput == 2 and pendingTask.completedExecutions == 2)
        local freeSlots, packingChecks, beforeReload = 0, 0, clicks
        local slotsAfterPacking, outputsPerSlot = 1, 5
        local originalFreeSlots, originalCapacity = FC.Clients.GetGenericFreeSlots, FC.Clients.GetCraftBagCapacity
        FC.Clients.GetGenericFreeSlots = function() return freeSlots end
        FC.Clients.GetCraftBagCapacity = function(_, _, amount)
            if freeSlots == 0 then return nil, FC.L.clients.noCapacity end
            return math.min(amount, freeSlots * outputsPerSlot)
        end
        FC.Clients.MoveCraftReagentStack = function(scope)
            assert(scope.includeCarriedReagents and scope.outputItemID == pendingTask.outputItemID)
            packingChecks = packingChecks + 1
            if freeSlots < slotsAfterPacking then freeSlots = freeSlots + 1; return "moved" end
            return "unavailable"
        end
        FC.Clients.ConfirmCraftReagentMove = function() error("a synchronous move has no pending receipt") end
        local wasReady = FC.state.ready
        FC.state.ready = true
        reload(savedState)
        assert(not FC.Execution.GetReadyRestockCraft(pendingJob))
        event("PLAYER_ENTERING_WORLD")
        FC.Execution.InventoryChanged({reliable = true, bagGeneration = 54}, {regions = {bags = true}})
        advance(0)
        local readyAfterPacking, quantity = FC.Execution.GetReadyRestockCraft(pendingJob)
        assert(packingChecks == 1 and freeSlots == 1 and readyAfterPacking == pendingTask and quantity == 2
            and pendingTask.completedExecutions == 2 and clicks == beforeReload,
            "a saved settled batch with full normal bags can make room after reload without another craft")
        advance(0.1)
        local finishedChecks = packingChecks
        freeSlots = 0
        FC.Execution.InventoryChanged({reliable = true, bagGeneration = 55}, {regions = {bags = true}})
        advance(3)
        assert(packingChecks == finishedChecks and clicks == beforeReload, "startup packing does not repeat on bag pulses")

        freeSlots, slotsAfterPacking, outputsPerSlot, packingChecks = 1, 2, 1, 0
        reload(savedState)
        local _, limited = FC.Execution.GetReadyRestockCraft(pendingJob)
        assert(limited == 1, "one normal slot can still cap the next batch")
        FC.Execution.InventoryChanged({reliable = true, bagGeneration = 56}, {regions = {bags = true}})
        advance(0)
        local prepared, enlarged = FC.Execution.GetReadyRestockCraft(pendingJob)
        assert(packingChecks == 1 and freeSlots == 2 and prepared == pendingTask and enlarged == 2 and clicks == beforeReload,
            "reload also prepares more room when a smaller batch was already available")
        FC.state.ready = wasReady
        FC.Clients.GetGenericFreeSlots, FC.Clients.GetCraftBagCapacity = originalFreeSlots, originalCapacity
        FC.Clients.MoveCraftReagentStack, FC.Clients.ConfirmCraftReagentMove = originalMove, originalMoveConfirmation
    end

    state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task))
    local link = "|cnIQ1:|Hitem:5764:0|h[Green Silk Pack]|h|r"
    carryTwo()
    local function loot(line)
        event("CHAT_MSG_LOOT", "You make: " .. link .. ".", "", "", "", "", "", 0, 0, "", 0, line, "")
    end
    loot(200)
    loot(200)
    loot(201)
    assert(task.evidence.confirmedByCreatedStock == 2 and FC.Queue.VisibleOutstandingOutput(job) == 2
        and task.completedExecutions == 0 and job.status == "running",
        "two distinct localized results with exact consumed inputs update the four-pack row in the same event")
    event("TRADE_SKILL_CRAFT_BEGIN", 6693)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 1, operationID = 231})
    event("TRADE_SKILL_CRAFT_BEGIN", 6693)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 1, operationID = 232})
    assert(task.evidence.matchedExecutions == 2 and FC.Queue.VisibleOutstandingOutput(job) == 2,
        "the native and chat receipts for the same two units cannot count twice")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    local remainder, batch, owner, directNext = FC.Execution.GetReadyRestockCraft(job)
    assert(remainder == task and batch == 2 and owner == job and directNext and not FC.Execution.IsBusy(),
        "the factual terminal event immediately advertises the same two remaining crafts to the Restock button")
    do
        local emit = FC.Emit
        local refreshes, advertised, profession = 0
        function FC:Emit(signal, ...)
            emit(self, signal, ...)
            if signal == "EXECUTION_CHANGED" then
                refreshes = refreshes + 1
                advertised = FC.Execution.GetReadyRestockCraft(job)
                profession = FC.Execution.GetRestockProfession()
            end
        end
        recasts = 1
        assert(not FC.Execution.GetReadyRestockCraft(job) and not FC.Execution.IsBusy(),
            "lingering native recasts can suppress the reminder after its tracked craft settles")
        event("UNIT_SPELLCAST_STOP", "party1", "someone-else", 6693)
        advance(0)
        assert(refreshes == 0, "another unit cannot wake the pending reminder")
        event("UNIT_SPELLCAST_STOP", "player", "pack-native-idle", 6693)
        advance(0)
        assert(refreshes == 0, "a stop event cannot publish the remainder while native recasts are active")
        event("UNIT_SPELLCAST_STOP", "player", "pack-native-idle", 6693)
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        recasts = 0
        advance(0)
        assert(refreshes == 1 and advertised == task,
            "the next idle observation republishes the exact confirmed remainder without a second inventory change")
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        advance(0)
        assert(refreshes == 1, "a consumed idle notification absorbs repeated stop events")

        local currentProfession = FC.Clients.CurrentProfessionID
        FC.Clients.CurrentProfessionID = function() end
        recasts = 1
        assert(not FC.Execution.GetRestockProfession(), "a queued profession cannot open while native recasts remain")
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        recasts = nil
        advance(0)
        assert(refreshes == 2 and profession and profession.jobId == job.id
            and profession.taskId == task.taskId and profession.quantity == 2,
            "the exact profession opener republishes when the closed native session settles")
        FC.Clients.CurrentProfessionID, recasts = currentProfession, 0
        FC.Emit = emit
    end
    local beforeResume = clicks
    local resumed, _, sameJob, route = FC.Execution.ProcessClick(job, task)
    assert(resumed and sameJob == job and route == "dispatched" and clicks == beforeResume + 1
        and nativeClicks == 0 and task.completedExecutions == 2 and task.evidence.batch == 2,
        "a press immediately after the terminal event restarts only this order's witnessed remainder")
    advance(2)
    assert(job.status == "running" and task.evidence.batch == 2, "the stopped batch's timer cannot affect the new batch")
    output[5764], output[4305], output[4234], output[2321], output[2605] = 4, 0, 0, 0, 0
    inventoryChanged()
    assert(job.status == "complete" and task.completedExecutions == 4 and clicks == beforeResume + 1)

    state, job, task = order()
    local other = accept(6698, 197, 1, "unrelated-uncertain-head")
    recipe(6698, 197)
    assert(FC.Queue.Begin(other, other.tasks[1], {beforeOutput = 0, batch = 1}))
    local busy, busyReason = FC.Execution.ProcessClick(job, task)
    assert(not busy and busyReason == FC.L.execBusy, "an explicit target respects an unrelated active submission")
    FC.Queue.MarkUncertain(other, other.tasks[1])
    local selected, exactTask = FC.Queue.NextTask(197, job)
    assert(selected == job and exactTask == task)
    local beforeExact = clicks
    local hudTask, hudBatch, hudJob = FC.Execution.GetReadyRestockCraft()
    assert(hudTask == task and hudBatch == 4 and hudJob == job,
        "Craft Next skips an unconfirmed attempt for a different output")
    assert(FC.Execution.ProcessClick() and clicks == beforeExact + 1 and other.status == "uncertain",
        "Process starts the ready job and leaves the unconfirmed order in place")
    output[5764], output[4305], output[4234], output[2321], output[2605] = 4, 0, 0, 0, 0
    inventoryChanged()
    assert(job.status == "complete" and other.status == "uncertain")

    state, job, task = order()
    local conflicting = accept(6698, 197, 1, "same-output-uncertain")
    conflicting.tasks[1].outputItemID = task.outputItemID
    assert(FC.Queue.Begin(conflicting, conflicting.tasks[1], {beforeOutput = 0, batch = 1}))
    FC.Queue.MarkUncertain(conflicting, conflicting.tasks[1])
    assert(not FC.Execution.GetReadyRestockCraft(), "Craft Next holds an order that would produce the unconfirmed item")
    local blocked, reason = FC.Execution.ProcessClick(job, task)
    assert(not blocked and reason == FC.L.execReview and job.status == "queued",
        "a selected order cannot create output that an unresolved attempt could claim")

    local originalClock, originalCast, originalCharacterSave = GetTime, UnitCastingInfo, FC.state.char
    FC.state.char = {}
    local currentCast
    GetTime = function() return now end
    UnitCastingInfo = function(unit)
        assert(unit == "player")
        if currentCast then
            return "Green Silk Pack", "", nil, currentCast.start, currentCast.finish,
                true, currentCast.guid, false, currentCast.spell
        end
    end
    local function longCast(guid, spell)
        currentCast = {start = now * 1000, finish = (now + 44.8) * 1000, guid = guid, spell = spell}
    end
    local function carryMade(made)
        output[5764] = made
        for _, material in ipairs(bags.reagents) do output[material.itemID] = (4 - made) * material.quantity end
        inventoryChanged()
    end

    state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task))
    for turn = 1, 2 do
        local guid = "green-pack-slow-" .. turn
        longCast(guid, 6693)
        event("TRADE_SKILL_CRAFT_BEGIN", 6693)
        event("UNIT_SPELLCAST_START", "player", guid, 6693)
        local cast = assert(FC.Execution.GetActiveCast(job, task))
        assert(cast.spellID == 6693 and cast.guid == guid
            and cast.startTimeMs == currentCast.start and cast.endTimeMs == currentCast.finish
            and not FC.Execution.GetActiveCast(job, {}),
            "the selected task displays only its own observed Blizzard cast interval")
        recasts = 0
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        assert(FC.Execution.GetActiveCast(job, task).guid == guid,
            "zero remaining recasts cannot end the batch while Blizzard still reports its active last cast")
        event("UNIT_SPELLCAST_STOP", "player", "different-" .. guid, 6693)
        assert(FC.Execution.GetActiveCast(job, task).guid == guid,
            "a matching spell with a different cast GUID cannot clear the active interval")
        event("UNIT_SPELLCAST_SUCCEEDED", "player", "different-" .. guid, 6693)
        assert(not task.evidence.exactPlayerCastCount,
            "an unmatched success GUID must not become part of the selected craft's result stream")
        local revision = FC.Queue.GetRevision()
        advance(30.1)
        assert(task.status == "in_flight" and FC.Execution.IsBusy()
            and FC.Queue.GetRevision() == revision and FC.Queue.VisibleOutstandingOutput(job) == 5 - turn,
            "elapsed time alone does not alter the count or queue during a 44.8-second cast")
        advance(15)
        currentCast = nil
        event("UNIT_SPELLCAST_STOP", "player", guid, 6693)
        assert(not FC.Execution.GetActiveCast(job, task) and task.status == "in_flight",
            "an exact cast stop clears that interval without stopping the craft batch")
        recasts = 4 - turn
        event("UPDATE_TRADESKILL_CAST_STOPPED", false)
        local _, pendingReceipt = FC.Execution.GetActiveCast(job, task)
        assert(not pendingReceipt and task.status == "in_flight",
            "a per-operation stop with native recasts remaining cannot end the batch")
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 1, operationID = 669300 + turn})
        assert(FC.Queue.VisibleOutstandingOutput(job) == 4 - turn,
            "the native result updates each remaining count without waiting for the next recast or bag update")
        carryMade(turn)
    end
    recasts = 0
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    assert(task.completedExecutions == 2 and task.remainingExecutions == 2 and job.status == "queued",
        "the same batch continues through multiple long recasts and settles only its witnessed partial output")
    assert(not FC.Execution.GetCraftCastTiming(task), "native bar data and output alone cannot establish a successful timed cast")

    for _, mismatch in ipairs({"spell", "guid"}) do
        state, job, task = order()
        assert(FC.Execution.ProcessClick(job, task))
        event("UNIT_SPELLCAST_START", "player", "queued-cast", 6693)
        longCast(mismatch == "guid" and "unowned-cast" or "queued-cast", mismatch == "spell" and 6698 or 6693)
        assert(not FC.Execution.GetActiveCast(job, task), "unrelated spell or cast GUID must never supply the workbench timer")
        local revision = FC.Queue.GetRevision()
        advance(180)
        event("UNIT_SPELLCAST_INTERRUPTED", "player", currentCast.guid, currentCast.spell)
        assert(FC.Execution.IsBusy() and task.status == "in_flight" and FC.Queue.GetRevision() == revision,
            "a different cast does not time out or settle the queue's active submission")
        currentCast = nil
        event("TRADE_SKILL_CLOSE")
        assert(task.status == "uncertain" and not FC.Execution.IsBusy())
    end

    state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task))
    longCast("pack-terminal-late-receipt", 6693)
    event("TRADE_SKILL_CRAFT_BEGIN", 6693)
    event("UNIT_SPELLCAST_START", "player", "pack-terminal-late-receipt", 6693)
    advance(44.9)
    currentCast = nil
    event("UNIT_SPELLCAST_STOP", "player", "pack-terminal-late-receipt", 6693)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "pack-terminal-late-receipt", 6693)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "pack-terminal-late-receipt", 6693)
    assert(not FC.Execution.GetCraftCastTiming(task), "an exact success without the result still awaits its receipt")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    local timing, waiting = FC.Execution.GetActiveCast(job, task)
    assert(not timing and waiting, "the observed native end can wait for its last receipt without showing a stale clock")
    local revision = FC.Queue.GetRevision()
    advance(180)
    assert(task.status == "in_flight" and FC.Queue.GetRevision() == revision,
        "an exact terminal event can wait for delayed evidence without a deadline")
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 1, operationID = 669399})
    assert(FC.Queue.VisibleOutstandingOutput(job) == 3, "the delayed result updates the remaining count immediately")
    carryMade(1)
    assert(task.completedExecutions == 1 and task.remainingExecutions == 3 and job.status == "queued",
        "the delayed exact result settles the stopped attempt and makes the remainder available")
    local measured = assert(FC.Execution.GetCraftCastTiming(task))
    assert(measured.count == 1 and math.abs(measured.mean - 44.8) < 1e-6,
        "a confirmed native cast and result record one duration despite duplicate success notifications")
    local different = {}
    for key, value in pairs(task) do different[key] = value end
    different.inputs = {{itemID = 4234, quantity = 40}}
    assert(not FC.Execution.GetCraftCastTiming(different), "an unrelated reagent assignment cannot inherit the timing")
    local clientBuild = FC.state.clientBuild
    local savedTimings = FC.state.char.craftCastTimings
    local queuedRecipeReader = FC.Catalog.GetRecipeForQueue
    local timingRecipeReads = 0
    FC.Catalog.GetRecipeForQueue = function(...)
        timingRecipeReads = timingRecipeReads + 1
        local read = queuedRecipeReader or FC.Catalog.Get
        if read then return read(...) end
    end
    FC.state.char.craftCastTimings = nil
    assert(not FC.Execution.GetCraftCastTiming(task), "an absent store has no witnessed timing")
    FC.state.char.craftCastTimings = {version = 1, scope = savedTimings.scope, byRecipe = {}, order = {}}
    assert(not FC.Execution.GetCraftCastTiming(task), "an empty store has no witnessed timing")
    FC.state.char.craftCastTimings = {version = 2, scope = savedTimings.scope,
        byRecipe = savedTimings.byRecipe, order = savedTimings.order}
    assert(not FC.Execution.GetCraftCastTiming(task), "an unsupported timing store has no witnessed timing")
    FC.state.char.craftCastTimings = savedTimings
    FC.state.clientBuild = clientBuild + 1
    assert(not FC.Execution.GetCraftCastTiming(task), "another build cannot reuse a saved craft timing")
    assert(timingRecipeReads == 0, "unmatchable timing stores skip the exact reagent key lookup")
    FC.state.clientBuild = clientBuild
    assert(FC.Execution.GetCraftCastTiming(task).count == 1 and timingRecipeReads == 1,
        "an eligible store still reads the exact current recipe")
    FC.Catalog.GetRecipeForQueue = function(...)
        FC.state.char.craftCastTimings = nil
        local read = queuedRecipeReader or FC.Catalog.Get
        if read then return read(...) end
    end
    assert(not FC.Execution.GetCraftCastTiming(task), "a recipe read can retire the timing store before use")
    FC.state.char.craftCastTimings = savedTimings
    FC.Catalog.GetRecipeForQueue = queuedRecipeReader
    loadModule("Execution")
    assert(FC.Execution.GetCraftCastTiming(task).count == 1, "witnessed timings survive reload in character settings")

    state, job, task = order()
    assert(FC.Execution.ProcessClick(job, task))
    local lateSuccess = "pack-result-before-success"
    longCast(lateSuccess, 6693)
    event("TRADE_SKILL_CRAFT_BEGIN", 6693)
    event("UNIT_SPELLCAST_START", "player", lateSuccess, 6693)
    advance(44.9)
    currentCast = nil
    event("UNIT_SPELLCAST_STOP", "player", lateSuccess, 6693)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 5764, quantity = 1, operationID = 669400})
    carryMade(1)
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    assert(task.completedExecutions == 1 and job.status == "queued" and not FC.Execution.IsBusy())
    assert(FC.Execution.GetCraftCastTiming(task).count == 1, "a confirmed output cannot replace exact cast success")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "foreign-pack-success", 6693)
    assert(FC.Execution.GetCraftCastTiming(task).count == 1)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", lateSuccess, 6693)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", lateSuccess, 6693)
    assert(FC.Execution.GetCraftCastTiming(task).count == 2 and task.completedExecutions == 1,
        "a late exact success records timing without applying the craft result again")

    FC.state.char = originalCharacterSave
    GetTime, UnitCastingInfo = originalClock, originalCast

    local leatherUser = recipe(6699, 197)
    leatherUser.yield, leatherUser.yieldMax, leatherUser.completeness = 1, 1, "complete"
    leatherUser.characterKey, leatherUser.reagents = FC.state.characterKey, {{itemID = 4234, quantity = 3}}
    local originalQuotes = FC.MarketAdapter.QuoteItems
    FC.MarketAdapter.QuoteItems = function() return {[4234] = 1} end
    local function verifyShortFinalBatch(creditRequirement, pendingOpen)
        local _, job, task, peer = order(6, function()
            output[4234] = creditRequirement and 3 or 21
            local function peerPreview()
                return FC.Logistics.Preview({recipeId = leatherUser.id, quantity = 1, bagsOnly = true})
            end
            return assert(FC.Queue.Accept(peerPreview(), peerPreview)), creditRequirement
        end)
        local leather = job.requirements[1]
        output[4234] = 18
        if creditRequirement then
            assert(leather and leather.itemID == 4234 and leather.quantity == 18)
            assert(FC.Queue.CreditAcquisition(job, leather.id, 15, output[4234]) == 15 and leather.remaining == 3)
        else
            assert(not leather)
        end
        assert(job.tasks[1].status == "complete" and job.producedReservations["4305"] == 30
            and peer.reservations["4234"] == 3 and not FC.Queue.AreJobInputsCarried(job, FC.InventoryAdapter.Count))
        assert(FC.Queue.SetPaused(peer.id, true))

        local submitted = {}
        FC.Clients.DispatchQueuedCraft = function(exactTask, _, batch, authorize)
            assert(exactTask == task and authorize(batch))
            submitted[#submitted + 1] = batch
            return true, nil, batch
        end
        local currentProfession, switchProfession = FC.Clients.CurrentProfessionID, FC.Clients.SwitchProfession
        local profession, requestedProfession
        FC.Clients.CurrentProfessionID = function() return profession, 2 end
        FC.Clients.SwitchProfession = function(id)
            requestedProfession = id
            if pendingOpen ~= "later" then profession = id end
            return true
        end
        local opener = assert(FC.Execution.GetRestockProfession())
        assert(opener.jobId == job.id and opener.taskId == task.taskId and opener.quantity == 5
            and opener.professionID == 197 and opener.processOnOpen)
        local ok, _, processed, phase = FC.Execution.OpenRestockProfession(opener, pendingOpen ~= nil)
        assert(ok and processed == job and requestedProfession == 197)
        if pendingOpen ~= "now" then
            assert(phase == "profession_switch" and #submitted == 0,
                "the ordinary or asynchronous opener must leave submission for the next press")
            if pendingOpen == "later" then
                -- Extra stock arrives while waiting. It may not expand the signed
                -- pending action or consume the peer's reserved materials.
                output[4234], profession = 21, requestedProfession
                FC.Execution.InventoryChanged({reliable = true}, {regions = {professions = true}})
                advance(0)
                assert(#submitted == 0, "session publication must never send a craft")
            end
            local ready, amount, owner, direct = FC.Execution.GetReadyRestockCraft(job)
            assert(ready == task and amount == 5 and owner == job and direct)
            ok, _, processed, phase = FC.Execution.ProcessClick(owner, ready, true)
        end
        assert(ok and processed == job and profession == 197 and phase == "dispatched"
            and submitted[1] == 5 and #submitted == 1,
            "one Restock press launches all five craftable packs without consuming the other order's leather")
        output[5764] = 5
        for _, material in ipairs(bags.reagents) do
            output[material.itemID] = output[material.itemID] - 5 * material.quantity
        end
        inventoryChanged()
        assert(job.status == "queued" and task.completedExecutions == 5 and task.remainingExecutions == 1
            and FC.Queue.OutstandingOutput(job) == 1 and job.producedReservations["4305"] == 5
            and peer.reservations["4234"] == 3 and output[4234] == (pendingOpen == "later" and 6 or 3))
        output[4234] = 3
        assert(not FC.Execution.GetReadyRestockCraft(job) and not FC.Execution.ProcessClick(job) and #submitted == 1,
            "Process and Restock wait when only the other order's leather remains")
        output[4234] = 6
        if creditRequirement then
            assert(leather.remaining == 3 and FC.Queue.CreditAcquisition(job, leather.id, 3, output[4234]) == 3)
        end
        assert(FC.Execution.ProcessClick(job) and submitted[2] == 1 and #submitted == 2)
        output[5764], output[4305], output[4234], output[2321], output[2605] = 6, 0, 3, 0, 0
        inventoryChanged()
        assert(job.status == "complete" and task.completedExecutions == 6 and peer.reservations["4234"] == 3,
            "the final press fulfills the original six-pack order once")
        FC.Clients.CurrentProfessionID, FC.Clients.SwitchProfession = currentProfession, switchProfession
    end
    verifyShortFinalBatch(false)
    verifyShortFinalBatch(true, "now")
    verifyShortFinalBatch(false, "later")
    FC.MarketAdapter.QuoteItems = originalQuotes

    local currentProfession, switchProfession, canDispatch, craft, combat =
        FC.Clients.CurrentProfessionID, FC.Clients.SwitchProfession, FC.Clients.CanDispatchQueuedCraft,
        FC.Clients.Craft, InCombatLockdown
    for _, combatAfterOpen in ipairs({false, true}) do
        local _, pendingJob, pendingTask = order(2)
        local opened, inCombat, preparations
        InCombatLockdown = function() return inCombat == true end
        FC.Clients.CurrentProfessionID = function() return opened, 2 end
        FC.Clients.SwitchProfession = function(id)
            opened, inCombat = id, combatAfterOpen
            return true
        end
        FC.Clients.CanDispatchQueuedCraft = function() return false end
        FC.Clients.Craft = function(candidate, _, amount)
            assert(candidate == pendingTask and amount == 2)
            preparations = (preparations or 0) + 1
            return true, nil, "native_click", amount
        end
        local pending = assert(FC.Execution.GetRestockProfession())
        local ok, feedback, owner, phase = FC.Execution.OpenRestockProfession(pending, true)
        if combatAfterOpen then
            assert(not ok and feedback == FC.L.execCombat and not preparations and not FC.Execution.HasNativeCraftPending(),
                "entering combat during the opener must block both preparation and submission")
        else
            local native = assert(FC.Execution.GetNativeCraftRecipe())
            assert(ok and owner == pendingJob and phase == "native_click" and native.batch == 2 and preparations == 1,
                "a native-only recipe is prepared at the exact amount during the original press")
            FC.Execution.CancelNativeCraft()
        end
        assert(pendingTask.status == "pending" and not pendingTask.evidence,
            "native preparation and blocked opens must await the player's actual craft")
    end
    FC.Clients.CurrentProfessionID, FC.Clients.SwitchProfession, FC.Clients.CanDispatchQueuedCraft,
        FC.Clients.Craft, InCombatLockdown = currentProfession, switchProfession, canDispatch, craft, combat
end)() end

do (function()
    local id, item, material = "legacy:fp:197:621:2:3:410x2", 621, 410
    local recipe = {id = id, name = "Synthetic Classic Bolt", professionId = 197, learned = true,
        characterKey = FC.state.characterKey,
        revision = 1, outputKind = "item", outputItemID = item, yield = 2, yieldMax = 3,
        completeness = "complete", legacy = true, reagents = {{itemID = material, quantity = 2}}}
    local catalog = {recipesById = {[id] = recipe}}
    FC.target = "era"
    FC.Catalog = {Snapshot = function() return catalog end, Refresh = function() end}
    FC.InventoryAdapter.GetStatus = function() return {reliable = true, source = "builtin", sourceGeneration = 1} end
    local stationProbes, stationResults = {}, {}
    FC.Clients = {
        CurrentProfessionID = function() return 197 end,
        Resolve = function() return {kind = "classic", choice = recipe.reagents, maxYield = 3} end,
        Craft = function(_, _, batch, authorize, entered)
            local accepted = authorize(batch)
            if accepted then
                local probe = {}
                stationProbes[#stationProbes + 1] = probe
                entered(probe)
            end
            return accepted, nil, batch
        end,
    }
    C_TradeSkillUI = nil
    loadModule("Execution")
    local activeCast
    UnitCastingInfo = function()
        if activeCast then
            return activeCast.name, activeCast.name, 1, 10, 5000, true, activeCast.guid, nil, 8101
        end
    end
    local function cast(guid, name)
        activeCast = {name = name or recipe.name, guid = guid}
        event("UNIT_SPELLCAST_START", "player", guid, 8101)
    end
    local function acceptClassic()
        assert(FC.Queue.Initialize({}))
        output[item], output[material] = 0, 4
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = id, quantity = 4, inventory = output,
            characterKey = FC.state.characterKey})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        return job, job.tasks[1]
    end

    local job, task = acceptClassic()
    local oldEmit, oldUI, oldDiagnostics, requirementConfirmations = FC.Emit, FC.UI, FC.Diagnostics, 0
    FC.Diagnostics = {RecordClassicStation = function(probe) stationResults[#stationResults + 1] = probe end}
    local currentContext = {}
    local expectedContext = currentContext
    FC.UI = {GetClassicRequirementContext = function(idRead)
        assert(idRead == id)
        return currentContext
    end}
    FC.Emit = function(self, signal, recipeID, missing, context, ...)
        if signal == "CLASSIC_REQUIREMENT_ATTEMPT" then
            assert(recipeID == id, "the native craft result must retain its fingerprint recipe ID")
            assert(not missing and context == expectedContext, "the success must carry the context from the original native Create")
            requirementConfirmations = requirementConfirmations + 1
        end
        return oldEmit(self, signal, recipeID, missing, context, ...)
    end
    assert(FC.Execution.ProcessNext(job, task))
    currentContext = {}
    output[item], output[material] = 3, 2
    event("BAG_UPDATE_DELAYED")
    cast("unrelated", "Other Cast")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "unrelated", 8101)
    assert(task.status == "in_flight" and not task.evidence.sawCraftEvent,
        "matching stock and an unrelated cast cannot confirm an unlinked recipe")
    cast("unlinked-craft-1")
    assert(FC.Execution.GetActiveCast(job, task).guid == "unlinked-craft-1")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "wrong-guid", 8101)
    assert(not task.evidence.sawCraftEvent and requirementConfirmations == 0 and #stationResults == 0)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "unlinked-craft-1", 8101)
    assert(task.evidence.reportedOutput == 3 and FC.Queue.VisibleCompletedExecutions(task) == 1
        and requirementConfirmations == 1 and #stationResults == 1 and stationResults[1] == stationProbes[1])
    cast("unlinked-craft-interrupted")
    activeCast = nil
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "unlinked-craft-interrupted", 8101)
    assert(job.status == "queued" and task.completedExecutions == 1 and task.remainingExecutions == 1,
        "interruption retains only the qualified output and leaves the next craft ready")
    expectedContext = currentContext
    assert(FC.Execution.ProcessNext(job, task))
    cast("unlinked-craft-2")
    activeCast = nil
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "unlinked-craft-2", 8101)
    output[item], output[material] = 5, 0
    event("BAG_UPDATE_DELAYED")
    assert(job.status == "complete" and task.completedExecutions == 2,
        "cast identity learned during the native click reconciles a ranged-yield Classic batch")
    assert(requirementConfirmations == 2)

    advance(0)
    local cooldownRefreshes = 0
    FC.Catalog.Refresh = function() cooldownRefreshes = cooldownRefreshes + 1 end
    FC.Clients.Resolve = function() return {kind = "classic", choice = recipe.reagents, maxYield = 3, maxExecutions = 2} end
    job, task = acceptClassic()
    expectedContext = currentContext
    assert(FC.Execution.ProcessNext(job, task))
    currentContext = {}
    local link = "|Hitem:" .. item .. "|h[Synthetic Classic Bolt]|h"
    local function loot(message, line)
        event("CHAT_MSG_LOOT", message, "", "", "", "", "", 0, 0, "", 0, line, "")
    end
    output[item], output[material] = 5, 0
    loot("You receive loot: " .. link .. ".", 422000)
    assert(not task.evidence.sawCraftEvent and requirementConfirmations == 2,
        "ordinary loot cannot supply the native creation receipt or confirm the station")
    loot("You make 4 of " .. link .. ".", 422001)
    assert(job.status == "running" and not task.evidence.sawCraftEvent and requirementConfirmations == 2,
        "a self-creation message alone cannot confirm the station with a different carried output count")
    output[item] = 4
    event("BAG_UPDATE_DELAYED")
    assert(job.status == "complete" and task.completedExecutions == 2 and requirementConfirmations == 3
        and not recipe.legacySpellID,
        "an exact self-creation receipt confirms the station with the saved fingerprint when no cast start was observed")
    assert(cooldownRefreshes == 0)
    advance(0)
    assert(cooldownRefreshes == 1, "a settled cooldown craft refreshes observed charges without another native event")

    job, task = acceptClassic()
    expectedContext = currentContext
    assert(FC.Execution.ProcessNext(job, task))
    output[item], output[material] = 3, 2
    loot("You make 3 of " .. link .. ".", 422002)
    assert(job.status == "running" and FC.Queue.VisibleCompletedExecutions(task) == 1 and requirementConfirmations == 4,
        "the first exact receipt confirms the station while a native batch is still running")
    cast("unlinked-later-cast")
    activeCast = nil
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "unlinked-later-cast", 8101)
    output[item], output[material] = 5, 0
    loot("You make 2 of " .. link .. ".", 422003)
    assert(job.status == "complete" and task.completedExecutions == 2 and requirementConfirmations == 4,
        "later cast success and receipts share one station confirmation per native request")
    assert(#stationResults == requirementConfirmations and stationResults[2] == stationProbes[2],
        "station records pair exact verified outcomes with their original submission samples")
    FC.Emit, FC.UI, FC.Diagnostics = oldEmit, oldUI, oldDiagnostics
end)() end

do (function()
    local id, item, material, profession = 92912, 43211, 43212, 197
    local recipe = {id = id, recipeID = id, name = "Retail test bolt", professionId = profession, learned = true,
        characterKey = FC.state.characterKey, build = 120107,
        revision = 1, outputKind = "item", outputItemID = item, yield = 2, yieldMax = 2,
        completeness = "complete", reagents = {{itemID = material, quantity = 1}}}
    local catalog = {recipesById = {[id] = recipe}, byOutput = {[item] = {id}}}
    FC.target = "retail"
    FC.state.build, FC.state.clientBuild = 120107, 71138
    FC.Catalog = {Snapshot = function() return catalog end, Refresh = function() end}
    FC.Enchanting, FC.Logistics, FC.Essences = nil, nil, nil
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = true, source = "builtin", sourceGeneration = 1} end,
        Count = function(itemID) return output[itemID] or 0 end,
        GetRevision = function() return "retail-bags" end,
    }
    local recasts, transaction = 0, {}
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    UnitCastingInfo, UnitChannelInfo, InCombatLockdown = nil, nil, nil
    local enter, click, offered, unsupported, uncappedYield
    FC.Clients = {
        CurrentProfessionID = function() return profession, 18 end,
        Resolve = function(task)
            assert(task.recipeId == id)
            if unsupported then return nil, FC.L.clients.special end
            return {kind = "retail", recipeID = id, maxYield = 2, choice = recipe.reagents, uncappedYield = uncappedYield}
        end,
        ReadNativeCraftRecasts = function() return recasts, transaction end,
        CanDispatchQueuedCraft = function() return true end,
        DispatchQueuedCraft = function() error("Retail may not dispatch from a FlowCraft click") end,
        Craft = function(task, live, count, accept, onEntry)
            assert(task.recipeId == id and live.kind == "retail")
            enter, click, offered = onEntry, accept, count
            return true, nil, "native_click", count
        end,
    }
    loadModule("Execution")

    local function prepare(crafts)
        enter, click, offered = nil, nil, nil
        assert(FC.Queue.Initialize({}))
        output[item], output[material] = 0, crafts
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = id, quantity = crafts * recipe.yield,
            inventory = output, characterKey = FC.state.characterKey})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        return job, job.tasks[1]
    end

    for _, amount in ipairs({1, 3}) do
        local job, task = prepare(amount)
        local ok, _, _, phase = FC.Execution.ProcessClick(job, task)
        assert(ok and phase == "native_click" and offered == amount and task.status == "pending" and not task.evidence,
            "a Retail FlowCraft click prepares an exact Blizzard batch without submitting it")
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = amount * 2, operationID = 30})
        assert(job.status == "queued" and not task.evidence)
        enter()
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        assert(click(amount) and job.status == "running")
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, bonusCraft = true, operationID = 31})
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item + 1, quantity = 2, operationID = 32})
        assert(not task.evidence.sawCraftEvent)
        local result = {itemID = item, quantity = amount * 2, operationID = 33}
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", result)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", result)
        assert(task.evidence.matchedExecutions == amount and task.completedExecutions == 0)
        output[item], output[material] = amount * 2, 0
        event("BAG_UPDATE_DELAYED")
        assert(job.status == "complete" and task.completedExecutions == amount and task.evidence.afterOutput == amount * 2,
            "the exact Retail operation and carried receipt settle once")
    end

    uncappedYield = true
    local procJob, procTask = prepare(1)
    assert(FC.Execution.ProcessClick(procJob, procTask))
    enter()
    event("TRADE_SKILL_CRAFT_BEGIN", id)
    recasts = 1
    assert(click(1) and procTask.evidence.uncappedYield and procTask.evidence.carriedStock)
    recasts = 0
    output[item], output[material] = recipe.yield, 0
    event("BAG_UPDATE_DELAYED")
    assert(procTask.status == "in_flight" and not procTask.evidence.sawCraftEvent,
        "the guaranteed-sized bag change alone cannot settle a recipe with an unknown Multicraft maximum")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "retail-multicraft-1", id)
    assert(procTask.evidence.exactPlayerCastCount == 1 and not procTask.evidence.sawCraftEvent,
        "even a matching cast must wait for the bonus-sensitive result")
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, multicraft = -1, operationID = 34})
    assert(not procTask.evidence.sawCraftEvent, "invalid Multicraft quantities do not qualify as exact results")
    local procResult = {itemID = item, quantity = 2, multicraft = 3, operationID = 34}
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", procResult)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", procResult)
    assert(procTask.evidence.reportedOutput == 5 and procTask.completedExecutions == 0,
        "the base quantity and Multicraft extras both count once toward the total")
    output[item] = 4
    event("BAG_UPDATE_DELAYED")
    assert(procTask.status == "in_flight" and procTask.completedExecutions == 0,
        "settlement needs the full reported output in bags")
    output[item] = 5
    event("BAG_UPDATE_DELAYED")
    assert(procJob.status == "complete" and procTask.completedExecutions == 1 and procTask.evidence.afterOutput == 5,
        "a Multicraft receipt settles exactly one craft at the full produced quantity")

    do
        local levelID = "level:" .. id .. ":2"
        local expectedKey = "item:" .. item .. ":150"
        local expectedLink, wrongLink = "|H" .. expectedKey .. "|h[Selected level]|h",
            "|Hitem:" .. item .. ":99|h[Different level]|h"
        local level = {id = levelID, recipeID = id, recipeLevel = 2, name = "Retail test bolt (level 2)",
            professionId = profession, learned = true, characterKey = FC.state.characterKey, build = 120107,
            revision = 1, outputKind = "item", outputItemID = item, yield = 3, yieldMax = 3,
            outputLink = expectedLink, completeness = "complete", reagents = {{itemID = material, quantity = 2}}}
        catalog.recipesById[levelID] = level
        local oldResolve, oldRead, oldCraft = FC.Clients.Resolve, FC.Clients.ReadNativeCraftRecasts, FC.Clients.Craft
        local inventory = FC.InventoryAdapter
        local originalKey, originalCount = inventory.CraftVariantKey, inventory.CountVariant
        local originalStatus, originalRevision = inventory.GetStatus, inventory.GetRevision
        local source, sourceGeneration, revision, revisionChangesDuringRead = "builtin", 7, 1, false
        local exactCarried = nil
        inventory.GetStatus = function()
            return {reliable = true, source = source, sourceGeneration = sourceGeneration}
        end
        inventory.GetRevision = function() return tostring(revision) end
        inventory.CraftVariantKey = function(itemID, link)
            assert(itemID == item)
            if type(link) ~= "string" then return end
            return link:match("|H(item:[^|]+)|h") or link:match("^(item:[%d:]+)$")
        end
        inventory.CountVariant = function(itemID, key)
            assert(itemID == item and key == expectedKey)
            if revisionChangesDuringRead then revision = revision + 1 end
            return exactCarried
        end
        FC.Clients.Resolve = function(task)
            if task.recipeId ~= levelID then return oldResolve(task) end
            assert(task.nativeRecipeID == id and task.recipeLevel == 2)
            return {kind = "retail", recipe = level, recipeID = id, recipeLevel = 2, maxYield = 3,
                outputLink = expectedLink, choice = level.reagents}
        end
        local levelChecks = 0
        FC.Clients.ReadNativeCraftRecasts = function(nativeID, nativeLevel)
            assert(nativeID == id and nativeLevel == 2)
            levelChecks = levelChecks + 1
            return recasts, transaction
        end
        FC.Clients.Craft = function(task, live, count, accept, onEntry)
            assert(task.recipeId == levelID and live.recipeID == id and live.recipeLevel == 2 and count == 2)
            enter, click = onEntry, accept
            return true, nil, "native_click", count
        end
        assert(FC.Queue.Initialize({}))
        output[item], output[material] = 0, 4
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = levelID, quantity = 6,
            inventory = output, characterKey = FC.state.characterKey})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local task = job.tasks[1]
        assert(not FC.Execution.ProcessClick(job, task) and not task.evidence,
            "an unavailable variant count cannot use the ordinary item's fresh bag total")
        exactCarried = 0
        assert(FC.Execution.ProcessClick(job, task))
        local selection = assert(FC.Execution.GetNativeCraftRecipe())
        assert(selection.recipeID == id and selection.recipeLevel == 2
            and selection.yield == 3 and selection.batch == 2 and not task.evidence)
        enter()
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        assert(not click(nil, FC.L.clients.stalePlan) and not task.evidence and job.status == "queued",
            "a mismatched level's native event leaves the queue ready for the verified level")
        assert(FC.Execution.ProcessClick(job, task))
        enter()
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 35, hyperlink = wrongLink})
        assert(click(2))
        assert(task.evidence.outputVariantKey == expectedKey and not task.evidence.sawCraftEvent,
            "a wrong variant in the early native packet cannot witness any result")
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 36, hyperlink = wrongLink})
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 37})
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 0, hyperlink = expectedLink})
        event("UNIT_SPELLCAST_SUCCEEDED", "player", "selected-level-first", id)
        event("UNIT_SPELLCAST_SUCCEEDED", "player", "selected-level-second", id)
        output[item], output[material] = 6, 0
        event("BAG_UPDATE_DELAYED")
        assert(job.status == "running" and not task.evidence.sawCraftEvent,
            "wrong or missing result variants and same-item stock cannot settle the queued level")
        exactCarried = 6
        event("BAG_UPDATE_DELAYED")
        assert(job.status == "running" and not task.evidence.sawCraftEvent,
            "even the exact bag variant needs its attributed typed result")
        exactCarried = 0
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 38,
            hyperlink = "|cffffffff|H" .. expectedKey .. "|h[Crafted item]|h|r"})
        assert(job.status == "running" and task.evidence.exactOutputReceipt == 6,
            "the exact typed result must also arrive in carried stock")
        exactCarried = 6
        event("BAG_UPDATE_DELAYED")
        assert(job.status == "complete" and task.completedExecutions == 2 and levelChecks > 0,
            "the exact level settles with both the normalized result link and the matching carried delta")

        local saved = {}
        assert(FC.Queue.Initialize(saved))
        exactCarried, output[item], output[material] = 0, 0, 4
        plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = levelID, quantity = 6,
            inventory = output, characterKey = FC.state.characterKey})
        job = assert(FC.Queue.Accept(plan, function() return plan end))
        task = job.tasks[1]
        assert(FC.Execution.ProcessClick(job, task))
        enter()
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        assert(click(2))
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 6, operationID = 39,
            hyperlink = expectedLink})
        assert(job.status == "running" and task.evidence.exactOutputReceipt == 6
            and task.evidence.outputVariantSource == "builtin" and not task.evidence.carriedResult,
            "the exact typed result and provider are saved before bags corroborate the craft")

        timers = {}
        assert(FC.Queue.Initialize(saved))
        loadModule("Execution")
        sourceGeneration = 1
        output[item], output[material] = 6, 0
        assert(not FC.Execution.ReconcileUncertain(job) and job.status == "uncertain",
            "aggregate same-item stock after reload cannot verify the selected level")
        exactCarried, source = 6, "syndicator"
        event("BAG_UPDATE_DELAYED")
        advance(0)
        assert(job.status == "uncertain", "a different inventory provider cannot corroborate the baseline")
        source, revisionChangesDuringRead = "builtin", true
        assert(not FC.Execution.ReconcileUncertain(job) and job.status == "uncertain",
            "a changed inventory snapshot cannot verify the exact carried delta")
        revisionChangesDuringRead = false
        recasts = 1
        assert(not FC.Execution.ReconcileUncertain(job) and job.status == "uncertain",
            "native recasts must stop before recovery can settle the exact output")
        recasts = nil
        assert(not FC.Execution.ReconcileUncertain(job) and job.status == "uncertain",
            "an unavailable recast count does not confirm the end of the exact native batch")
        recasts = 0
        event("BAG_UPDATE_DELAYED")
        advance(0)
        assert(job.status == "complete" and task.completedExecutions == 2 and task.recoveredAttempts[1].kind == "variant",
            "a fresh reliable same-provider variant count corroborates the exact saved typed result after reload")

        assert(FC.Queue.Initialize({}))
        exactCarried, output[item], output[material] = 0, 0, 4
        plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = levelID, quantity = 6,
            inventory = output, characterKey = FC.state.characterKey})
        job = assert(FC.Queue.Accept(plan, function() return plan end))
        task = job.tasks[1]
        assert(FC.Execution.ProcessClick(job, task))
        local oldRevalidate = FC.Clients.RevalidateCraft
        FC.Clients.RevalidateCraft = function(candidate, live)
            assert(candidate == task and live.outputLink == expectedLink)
            return {kind = live.kind, recipe = level, recipeID = id, recipeLevel = 2, maxYield = 3,
                outputLink = wrongLink, choice = level.reagents}
        end
        enter()
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        assert(not click(2) and job.status == "uncertain" and not task.evidence.sawCraftEvent,
            "a physical press at a changed output link leaves the accepted level uncertain")
        FC.Clients.RevalidateCraft = oldRevalidate
        FC.Clients.Resolve, FC.Clients.ReadNativeCraftRecasts, FC.Clients.Craft = oldResolve, oldRead, oldCraft
        inventory.CraftVariantKey, inventory.CountVariant = originalKey, originalCount
        inventory.GetStatus, inventory.GetRevision = originalStatus, originalRevision
        catalog.recipesById[levelID] = nil
    end

    do
        local qualityID, rank = 902, 2
        local rankedID = ("quality:%d:%d"):format(id, qualityID)
        local expectedKey = "item:" .. item .. ":902"
        local expectedLink, wrongLink = "|H" .. expectedKey .. "|h[Selected quality]|h",
            "|Hitem:" .. item .. ":701|h[Different quality]|h"
        local choice = {reagents = {{itemID = material, quantity = 1, slotIndex = 1}}}
        local ranked = {id = rankedID, recipeID = id, qualityID = qualityID, craftingQuality = rank,
            outputVariantKey = expectedKey, name = "Retail test bolt (rank 2)", characterKey = FC.state.characterKey,
            build = FC.state.build, professionId = profession, learned = true, revision = 1, outputKind = "item",
            outputItemID = item, yield = 2, yieldMax = 2, outputLink = expectedLink,
            completeness = "complete", reagents = choice.reagents, reagentChoices = {choice}}
        catalog.recipesById[rankedID] = ranked
        local inventory = FC.InventoryAdapter
        local oldKey, oldCount = inventory.CraftVariantKey, inventory.CountVariant
        local oldResolve, oldRead, oldCraft = FC.Clients.Resolve, FC.Clients.ReadNativeCraftRecasts, FC.Clients.Craft
        local exactCarried = 0
        inventory.CraftVariantKey = function(itemID, link)
            assert(itemID == item)
            if type(link) ~= "string" then return end
            return link:match("|H(item:[^|]+)|h") or link:match("^(item:[%d:]+)$")
        end
        inventory.CountVariant = function(itemID, key)
            assert(itemID == item and key == expectedKey)
            return exactCarried
        end
        local live = {kind = "retail", recipe = ranked, recipeID = id, qualityID = qualityID, craftingQuality = rank,
            outputLink = expectedLink, outputVariantKey = expectedKey, maxYield = 2, choice = choice.reagents, singleResult = true}
        FC.Clients.Resolve = function(task)
            if task.recipeId ~= rankedID then return oldResolve(task) end
            assert(task.nativeRecipeID == id and task.qualityID == qualityID and task.craftingQuality == rank)
            return live
        end
        FC.Clients.ReadNativeCraftRecasts = function(nativeID, nativeLevel)
            assert(nativeID == id and nativeLevel == nil)
            return recasts, transaction
        end
        FC.Clients.Craft = function(task, resolved, count, accept, onEntry)
            assert(task.recipeId == rankedID and resolved == live and count == 1)
            enter, click = onEntry, accept
            return true, nil, "native_click", count
        end
        assert(FC.Queue.Initialize({}))
        output[item], output[material] = 0, 2
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = rankedID, quantity = 4,
            outputVariant = expectedKey, inventory = output, characterKey = FC.state.characterKey})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local task = job.tasks[1]
        assert(task.executions == 2 and FC.Execution.ProcessClick(job, task))
        local selection = assert(FC.Execution.GetNativeCraftRecipe())
        assert(selection.recipeID == id and selection.batch == 1 and selection.qualityID == qualityID
            and selection.craftingQuality == rank and selection.outputVariantKey == expectedKey)
        enter(live)
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, operationID = 9430,
            hyperlink = expectedLink, craftingQuality = 1})
        assert(click(1))
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, operationID = 9431,
            hyperlink = wrongLink, craftingQuality = rank})
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, operationID = 9432,
            hyperlink = expectedLink})
        event("UNIT_SPELLCAST_SUCCEEDED", "player", "ranked-first", id)
        output[item], output[material], exactCarried = 2, 1, 2
        event("BAG_UPDATE_DELAYED")
        assert(job.status == "running" and not task.evidence.sawCraftEvent,
            "the exact bag delta, cast success, and same-ID wrong or missing typed rank cannot settle the variant")
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 2, operationID = 9433,
            hyperlink = expectedLink, craftingQuality = rank})
        assert(job.status == "queued" and task.completedExecutions == 1 and task.remainingExecutions == 1
            and task.evidence.resultCraftingQuality == rank and task.evidence.outputVariantSource == "builtin",
            "the exact rank and carried delta credit only the verified one-cast attempt")

        assert(FC.Execution.ProcessClick(job, task))
        enter(nil, FC.L.clients.staleYield)
        event("TRADE_SKILL_CRAFT_BEGIN", id)
        assert(not click(1, FC.L.clients.staleYield) and job.status == "uncertain"
            and task.completedExecutions == 1 and not task.evidence.sawCraftEvent,
            "a physical second press with stale quality proof leaves the remaining cast uncertain")
        output[item], output[material], exactCarried = 4, 0, 4
        assert(not FC.Execution.ReconcileUncertain(job), "aggregate and unqualified matching output cannot recover a stale rank")
        FC.Clients.Resolve, FC.Clients.ReadNativeCraftRecasts, FC.Clients.Craft = oldResolve, oldRead, oldCraft
        inventory.CraftVariantKey, inventory.CountVariant = oldKey, oldCount
        catalog.recipesById[rankedID] = nil
    end

    unsupported = true
    local job, task = prepare(1)
    assert(not FC.Execution.ProcessClick(job, task) and not enter and not task.evidence,
        "an unqualified Retail recipe cannot be prepared or accounted for as an ordinary task")
end)() end

do (function()
    local profession, supremeItem, ancientItem = 11611, 13512, 233964
    FC.target = "era"
    FC.state.build, FC.state.clientBuild = 11509, 70576
    GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
    C_Seasons = {GetActiveSeason = function() return 2 end}
    C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 82090 end}
    loadModule("CraftOutputLegacy")
    local function flask(spellID, itemID, name, reagents)
        local id = "legacy:spell:" .. spellID
        local row = {id = id, legacy = true, legacySpellID = spellID, name = name, professionId = profession,
            learned = true, completeness = "complete", revision = 1, characterKey = FC.state.characterKey,
            build = 11509, outputItemID = itemID, outputKind = "item", yield = 1, yieldMax = 1, reagents = reagents}
        local bonus = FC.CraftOutput.Resolve(row)
        row.yield, row.yieldMax = bonus.outputMin, bonus.possibleOutputMax
        assert(row.yield == 2 and row.yieldMax == 5)
        return row
    end
    local supreme = flask(17637, supremeItem, "Flask of Supreme Power", {{itemID = 13463, quantity = 30},
        {itemID = 13465, quantity = 10}, {itemID = 13468, quantity = 1}, {itemID = 8925, quantity = 1}})
    local ancient = flask(1213546, ancientItem, "Flask of Ancient Knowledge", {{itemID = supremeItem, quantity = 1},
        {itemID = 16203, quantity = 1}, {itemID = 234011, quantity = 1}, {itemID = 8925, quantity = 1}})
    local catalog = {recipesById = {[supreme.id] = supreme, [ancient.id] = ancient},
        byOutput = {[supremeItem] = {supreme.id}, [ancientItem] = {ancient.id}}}
    FC.Catalog = {Snapshot = function() return catalog end, Refresh = function() end}
    C_TradeSkillUI, UnitCastingInfo, UnitChannelInfo, InCombatLockdown = nil, nil, nil, nil
    local dispatches = {}
    FC.Clients = {
        CurrentProfessionID = function() return profession end,
        Resolve = function(_, row) return {kind = "classic", choice = row.reagents, maxYield = row.yieldMax} end,
        Craft = function(task, _, count, authorize)
            assert(authorize(count))
            dispatches[#dispatches + 1] = {id = task.recipeId, count = count}
            return true, nil, count
        end,
    }
    loadModule("Execution")
    local serial = 500000
    local function beginCast(row)
        serial = serial + 1
        local guid = "SoD-flask-" .. serial
        event("UNIT_SPELLCAST_START", "player", guid, row.legacySpellID)
        return guid
    end
    local function materialReceipt(row, quantity)
        local link = ("|Hitem:%d|h[%s]|h"):format(row.outputItemID, row.name)
        event("CHAT_MSG_LOOT", ("You make %d of %s."):format(quantity, link), "", "", "", "", "",
            0, 0, "", 0, serial, "")
    end
    local function finishCast(row, quantity, guid, skipReceipt)
        for _, reagent in ipairs(row.reagents) do output[reagent.itemID] = output[reagent.itemID] - reagent.quantity end
        output[row.outputItemID] = (output[row.outputItemID] or 0) + quantity
        if not skipReceipt then materialReceipt(row, quantity) end
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, row.legacySpellID)
        event("BAG_UPDATE_DELAYED")
    end

    do
        assert(FC.Queue.Initialize({}))
        dispatches = {}
        output[supremeItem], output[ancientItem] = 0, 0
        output[13463], output[13465], output[13468], output[8925] = 150, 50, 5, 14
        output[16203], output[234011] = 9, 9
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 18,
            inventory = output, characterKey = FC.state.characterKey, choices = {[supremeItem] = "make"},
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"}})
        assert(plan.status == "ready" and #plan.tasks == 2, "local flask plan shape")
        plan.goal.requestedCasts = 9
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local _, precursor = FC.Queue.NextReadyTask(profession, job)
        local root
        for _, task in ipairs(job.tasks) do if task.recipeId == ancient.id then root = task end end
        local key = tostring(supremeItem)
        assert(precursor and precursor.recipeId == supreme.id and precursor.executions == 5 and root.executions == 9
            and job.goal.requestedCasts == 9, "must start with five Supreme and nine Ancient casts")
        assert(FC.Execution.ProcessNext(job, precursor) and dispatches[#dispatches].count == 2,
            "native cap stages two prerequisite casts")
        finishCast(supreme, 2, beginCast(supreme))
        finishCast(supreme, 2, beginCast(supreme))
        assert(precursor.completedExecutions == 2 and precursor.remainingExecutions == 3 and root.executions == 9
            and job.producedReservations[key] == 4, "first native batch reserves its precise four")
        assert(FC.Execution.ProcessNext(job, precursor) and dispatches[#dispatches].count == 1)
        finishCast(supreme, 4, beginCast(supreme))
        assert(precursor.completedExecutions == 3 and precursor.remainingExecutions == 1 and root.executions == 9
            and job.producedReservations[key] == 8 and FC.Queue.AvailableCount(13463, output[13463]) == 30,
            "second exact batch reserves eight in total and releases one skipped cast")
        assert(FC.Execution.ProcessNext(job, precursor) and dispatches[#dispatches].count == 1)
        finishCast(supreme, 2, beginCast(supreme), true)
        advance(0.35)
        assert(precursor.status == "complete" and precursor.completedExecutions == 4 and precursor.remainingExecutions == 0
            and not precursor.evidence.exactOutputReceipt
            and root.executions == 9 and root.remainingExecutions == 9 and job.goal.requestedCasts == 9,
            "stock-only final prerequisite settles conservatively and preserves all nine final casts")
        assert(job.producedReservations[key] == 9 and FC.Queue.AvailableCount(supremeItem, output[supremeItem]) == 1,
            ("only nine promised flasks may be held after the third batch; actual held %s"):format(job.producedReservations[key]))
        assert(FC.Execution.ProcessNext(job, root))
        assert(dispatches[#dispatches].count == 9, "all nine intended final casts submit")
        for _ = 1, 9 do finishCast(ancient, 2, beginCast(ancient)) end
        assert(job.status == "complete" and root.completedExecutions == 9 and output[ancientItem] == 18
            and output[supremeItem] == 1 and not next(FC.Queue.Reserved()),
            "All nine final casts settle and leave the actual unallocated flask in bags")
    end

    for _, supremeOutput in ipairs({2, 5}) do
        assert(FC.Queue.Initialize({}))
        dispatches = {}
        output[supremeItem], output[ancientItem] = 0, 0
        output[13463], output[13465], output[13468], output[8925] = 30, 10, 1, 3
        output[16203], output[234011] = 2, 2
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 4,
            inventory = output, characterKey = FC.state.characterKey, choices = {[supremeItem] = "make"},
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"}})
        assert(plan.status == "ready" and #plan.tasks == 2 and #plan.requirements == 0)
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local _, precursor = FC.Queue.NextReadyTask(profession, job)
        local root
        for _, task in ipairs(job.tasks) do if task.recipeId == ancient.id then root = task end end
        assert(precursor.recipeId == supreme.id and precursor.executions == 1 and root.executions == 2
            and not FC.Queue.CanProcess(job, root), "a single Supreme Power cast supplies two planned Ancient Knowledge casts")
        assert(FC.Execution.ProcessNext(job, precursor))
        finishCast(supreme, supremeOutput, beginCast(supreme))
        assert(precursor.status == "complete" and precursor.evidence.reportedOutput == supremeOutput
            and job.producedReservations[tostring(supremeItem)] == 2
            and FC.Queue.AvailableCount(supremeItem, supremeOutput) == supremeOutput - 2,
            "reserve only the two allocated flasks while retaining surplus physically")
        assert(not FC.Queue.GetLastCraftBatch(job), "prerequisite receipts do not stand in for the root batch")
        assert(FC.Execution.ProcessNext(job, root) and dispatches[2].id == ancient.id and dispatches[2].count == 2)
        local firstOutput = supremeOutput == 5 and 4 or 2
        finishCast(ancient, firstOutput, beginCast(ancient))
        assert(FC.Queue.VisibleCompletedExecutions(root) == 1 and root.status == "in_flight")
        assert(not FC.Queue.GetLastCraftBatch(job), "the active batch has yet to settle")
        if supremeOutput == 5 then
            local interrupted = beginCast(ancient)
            event("UNIT_SPELLCAST_INTERRUPTED", "player", interrupted, ancient.legacySpellID)
            assert(job.status == "queued" and root.completedExecutions == 1 and root.remainingExecutions == 1
                and job.producedReservations[tostring(supremeItem)] == 1,
                "a verified bonus yield settles a stopped partial batch and consumes one reserved flask")
            assert(FC.Execution.ProcessNext(job, root) and dispatches[3].count == 1)
        end
        finishCast(ancient, 2, beginCast(ancient))
        assert(job.status == "complete" and root.completedExecutions == 2 and #dispatches == (supremeOutput == 5 and 3 or 2)
            and output[supremeItem] == supremeOutput - 2 and output[ancientItem] == firstOutput + 2
            and output[8925] == 0 and output[16203] == 0 and output[234011] == 0
            and not next(FC.Queue.Reserved()), "two root crafts consume two intermediate flasks and leave bonus stock available")
        local batchOutput, batchCasts = FC.Queue.GetLastCraftBatch(job)
        if supremeOutput == 2 then
            assert(batchOutput == 4 and batchCasts == 2, "two exact craft receipts and carried stock verify the root batch")
            output[supremeItem], output[16203], output[234011], output[8925] = 2, 2, 2, 2
            local nextPlan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 4,
                inventory = output, characterKey = FC.state.characterKey,
                destination = {actorKey = FC.state.characterKey, locationKey = "bags"}})
            assert(nextPlan.status == "ready")
            local nextJob = assert(FC.Queue.Accept(nextPlan, function() return nextPlan end))
            assert(FC.Queue.GetLastCraftBatch(nextJob) == 4, "the next queue for the same actor and recipe sees the settled batch")
            local characterKey = job.characterKey
            job.characterKey = "fixture-unrelated-crafter"
            assert(not FC.Queue.GetLastCraftBatch(nextJob), "the same recipe on another actor cannot provide the observation")
            job.characterKey = characterKey
            root.evidence.afterOutput = 3
            assert(not FC.Queue.GetLastCraftBatch(nextJob), "an unmatched bag increase cannot corroborate the receipt")
            root.evidence.afterOutput = 4
            root.evidence.exactOutputReceipt = nil
            assert(not FC.Queue.GetLastCraftBatch(nextJob), "an unchanged stock-only result cannot become a verified batch receipt")
        else
            assert(not batchOutput, "two settled singleton casts do not masquerade as one batch")
        end
    end

    for _, supremeOutput in ipairs({2, 5}) do
        assert(FC.Queue.Initialize({}))
        dispatches = {}
        output[supremeItem], output[ancientItem] = 2, 0
        output[13463], output[13465], output[13468], output[8925] = 60, 20, 2, 5
        output[16203], output[234011] = 3, 3
        local reservedPlan = {status = "ready", revision = "other-flask-plan", rootRecipeId = 42, rootItemID = 43,
            tree = {itemID = 43, children = {{itemID = supremeItem, ownedUsed = 1}}}, requirements = {},
            tasks = {{recipeId = 42, taskId = "t1", executions = 1}}}
        local otherJob = assert(FC.Queue.Accept(reservedPlan, function() return reservedPlan end))
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 6,
            inventory = output, characterKey = FC.state.characterKey,
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"},
            choices = {[supremeItem] = {source = "Make", ignoreOwned = true}}})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local _, precursor = FC.Queue.NextReadyTask(profession, job)
        local root
        for _, task in ipairs(job.tasks) do if task.recipeId == ancient.id then root = task end end
        assert(precursor.recipeId == supreme.id and precursor.executions == 2 and root.executions == 3)
        assert(FC.Execution.ProcessNext(job, precursor) and dispatches[1].count == 1,
            "wait for the actual prerequisite yield before submitting optional recasts")
        finishCast(supreme, supremeOutput, beginCast(supreme))
        if supremeOutput == 2 then
            assert(precursor.status == "pending" and precursor.remainingExecutions == 1
                and job.producedReservations[tostring(supremeItem)] == 2 and not FC.Queue.CanProcess(job, root),
                "unallocated flasks that predate the job cannot stand in for observed output")
            assert(FC.Execution.ProcessNext(job, precursor) and dispatches[2].count == 1)
            finishCast(supreme, 2, beginCast(supreme))
        else
            assert(precursor.status == "complete" and precursor.completedExecutions == 1 and precursor.remainingExecutions == 0
                and precursor.evidence.reportedOutput == 5 and job.reservations["8925"] == 3
                and not job.reservations["13463"] and FC.Queue.AvailableCount(13463, output[13463]) == 30,
                "the verified bonus covers the allocation and releases the unneeded craft's material shares")
        end
        assert(job.producedReservations[tostring(supremeItem)] == 3 and FC.Queue.CanProcess(job, root, 3))
        local _, nextTask = FC.Queue.NextReadyTask(profession, job)
        assert(nextTask == root and FC.Execution.ProcessNext(job, root) and dispatches[#dispatches].count == 3)
        for _ = 1, 3 do finishCast(ancient, 2, beginCast(ancient)) end
        local reserved = FC.Queue.Reserved()
        assert(job.status == "complete" and root.completedExecutions == 3 and output[ancientItem] == 6
            and output[supremeItem] == (supremeOutput == 2 and 3 or 4) and reserved[tostring(supremeItem)] == 1
            and otherJob.status == "queued", "the three root crafts consume their allocation and preserve another job's flask")
        assert(FC.Queue.Cancel(otherJob.id) and not next(FC.Queue.Reserved()))
    end

    local continued = {}
    local previousEmit = FC.Emit
    function FC:Emit(signal, job, task)
        if signal == "CRAFT_CHAIN_READY" then continued[#continued + 1] = {job = job, task = task} end
        previousEmit(self, signal, job, task)
    end
    FC.NetworkOrders = {CommitJobSupply = function() return true end}
    FC.Logistics = {IsWorkflowBusy = function() return false end, Preview = function(args, snapshot)
        assert(args.recipeId == ancient.id and args.requestedCasts == 5 and args.quantity == 10)
        local plan = FC.Planner.Preview({catalog = snapshot, rootRecipeId = args.recipeId, quantity = args.quantity,
            inventory = FC.Queue.AvailableInventory(output), characterKey = FC.state.characterKey,
            choices = args.choices, destination = {actorKey = FC.state.characterKey, locationKey = "bags"}})
        plan.goal.requestedCasts, plan.goal.bonusPolicy = args.requestedCasts, args.bonusPolicy
        plan.networkSupply = {}
        for id, requirement in ipairs(plan.requirements) do
            plan.networkSupply[id] = {itemID = requirement.itemID, covered = requirement.quantity,
                routes = {{kind = "item", itemID = requirement.itemID, quantity = requirement.quantity,
                    sourceKey = id % 2 == 0 and "alt-B" or "alt-C", sourceLocation = "bags"}}}
        end
        return plan
    end}
    for _, scenario in ipairs({
        {produced = 5, partial = true, late = true},
        {produced = 5, late = true, previousCap = 2},
        {produced = 5},
        {produced = 2},
        {produced = 5, noReceipt = true},
        {produced = 5, minimum = true},
    }) do
        assert(FC.Queue.Initialize({}))
        dispatches, continued = {}, {}
        output[supremeItem], output[ancientItem] = 0, 0
        output[13463], output[13465], output[13468], output[8925] = 0, 0, 0, 1
        output[16203], output[234011] = 5, 5
        local choices = {[supremeItem] = {source = "Make", ignoreOwned = true}}
        local options = {requestedCasts = 5, sourceChoices = choices,
            bonusPolicy = scenario.minimum and "minimum" or nil}
        local ok, reason, job
        local liveCap = supreme.yieldMax
        supreme.yieldMax = scenario.previousCap or liveCap
        if scenario.partial then
            ok, reason, job = FC.Execution.CraftSelected(ancient.id, true, nil, nil, true, options)
        else
            ok, reason, job = FC.Execution.CreateSelected(ancient.id, 10, nil, choices, true, options)
        end
        supreme.yieldMax = liveCap
        assert(ok and job, reason)
        local precursor, root
        for _, task in ipairs(job.tasks) do
            if task.recipeId == supreme.id then precursor = task else root = task end
        end
        assert(#dispatches == 0 and #job.requirements == 4 and precursor.executions == 3 and root.executions == 5
            and job.goal.requestedCasts == 5 and FC.Queue.CanSetBonusPolicy(job) and not FC.Queue.CanGroup(job, job))
        if scenario.previousCap then
            assert(precursor.yield == 2 and precursor.yieldMax == scenario.previousCap,
                "the accepted plan retains the previous bound while the live recipe resolves the current cap")
        end
        if scenario.minimum then
            assert(job.goal.bonusPolicy == "minimum" and FC.Queue.SetBonusPolicy(job, "adaptive")
                and job.goal.bonusPolicy == nil and FC.Queue.SetBonusPolicy(job, "minimum"))
        end
        local pendingIndex
        for index, requirement in ipairs(job.requirements) do
            local partial = scenario.partial and requirement.itemID == 13463
            local received = partial and 30 or requirement.quantity
            output[requirement.itemID] = output[requirement.itemID] + received
            assert(FC.Queue.CreditAcquisition(job, index, received, output[requirement.itemID], true) == received)
            if partial then pendingIndex = index end
        end
        assert(FC.Execution.ProcessClick(job, precursor) and dispatches[1].count == (scenario.minimum and 3 or 1),
            "Adaptive uses the current cap at dispatch when the guaranteed yield still matches the plan")
        assert(not FC.Queue.CanSetBonusPolicy(job), "a started job cannot change its craft policy")
        finishCast(supreme, scenario.produced, beginCast(supreme), scenario.late or scenario.noReceipt)
        if scenario.late or scenario.noReceipt then
            assert(precursor.status == "in_flight", "an improved bag result gives its exact native receipt time to arrive")
            if scenario.late then materialReceipt(supreme, scenario.produced) else advance(0.35) end
        end
        local adaptiveBonus = scenario.produced == 5 and not scenario.minimum and not scenario.noReceipt
        if adaptiveBonus then
            assert(precursor.status == "complete" and precursor.executions == 1 and precursor.completedExecutions == 1
                and job.producedReservations[tostring(supremeItem)] == 5 and job.reservations["8925"] == 5
                and not job.reservations["13465"] and not job.reservations["13468"]
                and #continued == 1 and continued[1].job == job and continued[1].task == root and #dispatches == 1,
                "one exact five-flask receipt releases two material shares and offers the same job's five casts")
            if pendingIndex then
                local pending = job.requirements[pendingIndex]
                assert(pending.remaining == 60 and FC.Queue.AcquisitionRemaining(job, pending) == 0
                    and #FC.Queue.GetRequirements(job) == 0, "unnecessary in-transit units no longer block the final recipe")
                output[13463] = output[13463] + 60
                assert(FC.Queue.CreditAcquisition(job, pendingIndex, 60, output[13463], true) == 0
                    and not job.reservations["13463"], "an already-sent surplus is free when it arrives")
            end
        else
            assert(precursor.remainingExecutions == (scenario.minimum and 3 or 2) and #dispatches == 1,
                "the guaranteed floor, unproved bonus, and explicit minimum policy keep the original commitment")
            for _ = 1, 2 do
                if not scenario.minimum then assert(FC.Execution.ProcessClick(job, precursor)) end
                finishCast(supreme, 2, beginCast(supreme))
            end
            assert(precursor.completedExecutions == 3 and job.producedReservations[tostring(supremeItem)] == 5)
        end
        assert(root.executions == 5 and root.remainingExecutions == 5 and FC.Queue.CanProcess(job, root, 5))
        local issued = #dispatches
        assert(FC.Execution.ProcessClick(job, root) and #dispatches == issued + 1 and dispatches[#dispatches].count == 5,
            "a fresh click submits all five original Ancient Knowledge casts")
        for _ = 1, 5 do finishCast(ancient, 2, beginCast(ancient)) end
        assert(job.status == "complete" and root.completedExecutions == 5 and output[ancientItem] == 10
            and not next(FC.Queue.Reserved()))
    end
    FC.Emit = previousEmit

    -- This job has two leaf branches. A bonus on one branch leaves the other
    -- branch and the user's five final casts untouched.
    FC.Logistics, FC.NetworkOrders = nil, nil
    local branchMaterial, branchItem = 77772, 77773
    local branch = {id = "legacy:spell:77774", legacy = true, legacySpellID = 77774, name = "Fixture branch",
        professionId = profession, learned = true, completeness = "complete", revision = 1, characterKey = FC.state.characterKey,
        build = 11509, outputItemID = branchItem, outputKind = "item", yield = 1, yieldMax = 1,
        reagents = {{itemID = branchMaterial, quantity = 1}}}
    catalog.recipesById[branch.id], catalog.byOutput[branchItem] = branch, {branch.id}
    ancient.reagents[#ancient.reagents + 1] = {itemID = branchItem, quantity = 1}
    local function branchedJob()
        assert(FC.Queue.Initialize({}))
        dispatches = {}
        output[supremeItem], output[ancientItem], output[branchItem] = 0, 0, 0
        output[13463], output[13465], output[13468], output[8925] = 300, 100, 10, 15
        output[16203], output[234011], output[branchMaterial] = 5, 5, 5
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 10,
            inventory = output, characterKey = FC.state.characterKey,
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"},
            choices = {[supremeItem] = "Make", [branchItem] = "Make"}})
        assert(plan.status == "ready" and #plan.requirements == 0)
        return assert(FC.Queue.Accept(plan, function() return plan end))
    end
    local job = branchedJob()
    local precursor, otherBranch, root
    for _, task in ipairs(job.tasks) do
        if task.recipeId == supreme.id then precursor = task
        elseif task.recipeId == branch.id then otherBranch = task
        elseif task.recipeId == ancient.id then root = task end
    end
    assert(#job.tasks == 3 and FC.Queue.IsAdaptivePrerequisite(job, precursor))
    assert(FC.Execution.ProcessClick(job, precursor) and dispatches[1].count == 1)
    finishCast(supreme, 5, beginCast(supreme))
    assert(precursor.executions == 1 and precursor.status == "complete" and otherBranch.executions == 5
        and not FC.Queue.CanProcess(job, root), "a different dependency still gates the final craft")
    assert(FC.Execution.ProcessClick(job, otherBranch) and dispatches[2].count == 5)
    for _ = 1, 5 do finishCast(branch, 1, beginCast(branch)) end
    assert(FC.Queue.CanProcess(job, root, 5) and FC.Execution.ProcessClick(job, root) and dispatches[3].count == 5)
    for _ = 1, 5 do finishCast(ancient, 2, beginCast(ancient)) end
    assert(job.status == "complete" and output[ancientItem] == 10)

    branch.reagents = {{itemID = supremeItem, quantity = 2}}
    local ambiguous = branchedJob()
    local producers = 0
    for _, task in ipairs(ambiguous.tasks) do
        if task.outputItemID == supremeItem then
            producers = producers + 1
            assert(not FC.Queue.IsAdaptivePrerequisite(ambiguous, task)
                and FC.Queue.CraftExecutionLimit(ambiguous, task) == task.executions,
                "two tasks producing the same item cannot claim each other's stock")
        end
    end
    assert(producers == 2, "the ambiguous fixture has two accepted producers of Supreme Power")

    local precursorInput, precursorReagent = 77775, 77776
    local sourceRecipe = {id = "legacy:spell:77777", legacy = true, legacySpellID = 77777, name = "Fixture producer",
        professionId = profession, learned = true, completeness = "complete", revision = 1, characterKey = FC.state.characterKey,
        build = 11509, outputItemID = precursorInput, outputKind = "item", yield = 20, yieldMax = 20,
        reagents = {{itemID = precursorReagent, quantity = 1}}}
    catalog.recipesById[sourceRecipe.id], catalog.byOutput[precursorInput] = sourceRecipe, {sourceRecipe.id}
    branch.reagents = {{itemID = precursorInput, quantity = 1}}
    supreme.reagents[#supreme.reagents + 1] = {itemID = precursorInput, quantity = 1}
    ancient.reagents[#ancient.reagents + 1] = {itemID = precursorInput, quantity = 1}
    local function prepareProducedInput(mixed)
        assert(FC.Queue.Initialize({}))
        dispatches = {}
        output[supremeItem], output[ancientItem], output[branchItem] = 0, 0, 0
        output[13463], output[13465], output[13468], output[8925] = 90, 30, 3, 8
        output[16203], output[234011] = 5, 5
        output[precursorInput], output[precursorReagent] = mixed and 3 or 2, 1
        local reserve = {status = "ready", revision = "other-producer-plan", rootRecipeId = 42, rootItemID = 43,
            tree = {itemID = 43, children = {{itemID = precursorInput, ownedUsed = 2}}}, requirements = {},
            tasks = {{recipeId = 42, taskId = "t1", executions = 1}}}
        local otherJob = assert(FC.Queue.Accept(reserve, function() return reserve end))
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = ancient.id, quantity = 10,
            inventory = FC.Queue.AvailableInventory(output), characterKey = FC.state.characterKey,
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"},
            choices = {[supremeItem] = "Make", [branchItem] = "Make",
                [precursorInput] = mixed and {source = "Make", useOwned = true} or "Make"}})
        assert(plan.status == "ready" and #plan.requirements == 0 and #plan.tasks == 4)
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local found = {}
        for _, task in ipairs(job.tasks) do found[task.recipeId] = task end
        local source = found[sourceRecipe.id]
        assert(not FC.Queue.IsAdaptivePrerequisite(job, found[supreme.id]), "a pending producer supplies no evidence yet")
        assert(FC.Execution.ProcessClick(job, source) and dispatches[1].count == 1)
        finishCast(sourceRecipe, 20, beginCast(sourceRecipe))
        assert(source.status == "complete" and job.producedReservations[tostring(precursorInput)] == (mixed and 12 or 13))
        return job, found, otherJob
    end

    local craftedJob, taskByRecipe, separateJob = prepareProducedInput()
    local finishedSource, variableTask = taskByRecipe[sourceRecipe.id], taskByRecipe[supreme.id]
    local sibling, final = taskByRecipe[branch.id], taskByRecipe[ancient.id]
    assert(FC.Queue.IsAdaptivePrerequisite(craftedJob, variableTask) and FC.Queue.CraftExecutionLimit(craftedJob, variableTask) == 1)
    local originalObservation = finishedSource.evidence.recipeId
    finishedSource.evidence.recipeId = "unrelated-recipe"
    assert(not FC.Queue.IsAdaptivePrerequisite(craftedJob, variableTask), "completion without matching recipe evidence is insufficient")
    finishedSource.evidence.recipeId = originalObservation

    local producedKey = tostring(precursorInput)
    output[precursorInput] = 14
    assert(not FC.Queue.IsAdaptivePrerequisite(craftedJob, variableTask)
        and FC.Queue.CraftExecutionLimit(craftedJob, variableTask) == 3,
        "physical stock below this job's holds after another job's claim prevents shortening")
    output[precursorInput] = 22
    assert(FC.Execution.ProcessClick(craftedJob, sibling) and dispatches[2].count == 5)
    for _ = 1, 5 do finishCast(branch, 1, beginCast(branch)) end
    assert(craftedJob.producedReservations[producedKey] == 8 and FC.Queue.IsAdaptivePrerequisite(craftedJob, variableTask),
        "a prior sibling's five consumed inputs are distinguished from the outstanding claims")
    assert(FC.Execution.ProcessClick(craftedJob, variableTask) and dispatches[3].count == 1)
    finishCast(supreme, 5, beginCast(supreme))
    assert(variableTask.status == "complete" and variableTask.executions == 1
        and craftedJob.producedReservations[producedKey] == 5
        and FC.Queue.AvailableCount(precursorInput, output[precursorInput]) == 9
        and separateJob.reservations[producedKey] == 2,
        "exact output frees two skipped inputs and protects the final and other job's shares")
    assert(FC.Queue.CanProcess(craftedJob, final, 5) and FC.Execution.ProcessClick(craftedJob, final)
        and dispatches[4].count == 5, "shortening the prerequisite preserves all five final casts")
    for _ = 1, 5 do finishCast(ancient, 2, beginCast(ancient)) end
    assert(craftedJob.status == "complete" and output[ancientItem] == 10 and output[precursorInput] == 11
        and FC.Queue.Reserved()[producedKey] == 2)

    local mixedJob, mixedTasks = prepareProducedInput(true)
    assert(not FC.Queue.IsAdaptivePrerequisite(mixedJob, mixedTasks[supreme.id])
        and FC.Queue.CraftExecutionLimit(mixedJob, mixedTasks[supreme.id]) == 3,
        "mixed owned and produced stock keeps the accepted casts when its shares cannot be attributed")
end)() end

do (function()
    local spellID, itemID, reagentID, profession = 98901, 98902, 98903, 197
    local recipe = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, name = "Fixture Native Cloth",
        professionId = profession, characterKey = FC.state.characterKey, build = 11509, learned = true,
        revision = 1, outputKind = "item", outputItemID = itemID, yield = 2, yieldMax = 2,
        completeness = "complete", reagents = {{itemID = reagentID, quantity = 1}}}
    local snapshot = {recipesById = {[recipe.id] = recipe}, byOutput = {[itemID] = {recipe.id}}}
    local carried, liveCap, nativeCap, attempts = {}, nil, nil, 0
    FC.target = "era"
    FC.state.build, FC.state.clientBuild = 11509, 70576
    FC.Catalog = {Snapshot = function() return snapshot end, Refresh = function() end}
    FC.Logistics = {
        IsWorkflowBusy = function() return false end,
        Preview = function() error("Native Details must not use the Flowcraft order builder") end,
        PreviewAvailableCrafts = function() error("Native Details cannot build a prerequisite craft chain") end,
    }
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = true} end,
        GetRevision = function() return "native-details-fixture" end,
        Snapshot = function() return carried end,
        Count = function(id) return carried[id] or 0 end,
    }
    FC.Clients = {
        CurrentProfessionID = function() return profession, 1 end,
        Resolve = function(task)
            assert(task.recipeId == recipe.id)
            return {kind = "classic", index = 1, recipe = recipe, choice = recipe.reagents,
                maxYield = 2, maxExecutions = liveCap}
        end,
        Craft = function(task, live, offered, beforeClick)
            assert(task.recipeId == recipe.id and live.recipe == recipe)
            attempts = attempts + 1
            local submitted = math.min(offered, live.maxExecutions or offered, nativeCap or offered)
            assert(beforeClick(submitted))
            for index = 1, submitted do
                event("UNIT_SPELLCAST_SUCCEEDED", "player", "classic-direct-" .. attempts .. "-" .. index, spellID)
            end
            carried[itemID], carried[reagentID] = submitted * recipe.yield, carried[reagentID] - submitted
            event("BAG_UPDATE_DELAYED")
            return true, nil, submitted
        end,
    }
    C_TradeSkillUI, InCombatLockdown = nil, nil
    assert(FC.Queue.Initialize({}))
    loadModule("Execution")

    local refreshes = 0
    local previousRefresh = FC.Catalog.Refresh
    FC.Catalog.Refresh = function() refreshes = refreshes + 1 end
    assert(eventFrame.registered.TRADE_SKILL_DETAILS_UPDATE,
        "Classic Workbench listens when selected native recipe data arrives")
    event("TRADE_SKILL_DETAILS_UPDATE")
    event("TRADE_SKILL_DETAILS_UPDATE")
    assert(refreshes == 0, "Classic details must use the deferred catalog refresh")
    advance(0)
    assert(refreshes == 1, "late native recipe details refresh Workbench and Account once per frame")
    FC.Catalog.Refresh = previousRefresh

    local options = {classicNativeDetails = true}
    local function submitExact(createAll, requested, effective)
        carried[itemID] = 0
        local ok, reason, job = FC.Execution.CraftSelected(recipe.id, createAll, nil, requested, true, options)
        assert(ok, tostring(reason))
        local task = job.tasks[1]
        assert(#job.tasks == 1 and #job.requirements == 0 and task.recipeId == recipe.id and job.goal.directCraft
            and job.goal.requestedCasts == effective
            and task.executions == effective and task.completedExecutions == effective and task.remainingExecutions == 0
            and job.summary.output == effective * recipe.yield and job.status == "complete",
            "Native Details accepts only the actual single-recipe batch, with no pending remainder or prerequisite")
    end

    carried[reagentID] = 20
    submitExact(true, 2, 2)
    carried[reagentID], liveCap, nativeCap = 4, 3, 2
    submitExact(true, 7, 2)
    carried[reagentID], liveCap, nativeCap = 20, nil, nil
    submitExact(false, 3, 3)
    local jobs = #FC.Queue.GetJobs()
    assert(not FC.Execution.CraftSelected(recipe.id, true, nil, 0, true, options)
        and not FC.Execution.CraftSelected(recipe.id, true, nil, nil, true, options)
        and not FC.Execution.CraftSelected(recipe.id, true, nil, 1.5, true, options)
        and #FC.Queue.GetJobs() == jobs and attempts == 3,
        "an absent or invalid native cap cannot create an order or reach the client")
end)() end

do (function()
    local recipeID, itemID, reagentID, profession = 98911, 98912, 98913, 197
    local actor, build = FC.state.characterKey, FC.state.build
    local row = {id = recipeID, recipeID = recipeID, outputItemID = itemID, name = "Reviewed Cloth",
        characterKey = actor, build = build, professionId = profession, completeness = "complete",
        learned = true, outputKind = "item", yield = 2, yieldMax = 3, revision = 1,
        reagents = {{itemID = reagentID, quantity = 1, slotIndex = 1}}}
    row.reagentChoices = {{reagents = row.reagents}}
    local snapshot = {recipesById = {[recipeID] = row}, byOutput = {[itemID] = {recipeID}}, revision = 1}
    local bags, recasts, nativeYield = {}, 0, 2
    FC.target = "retail"
    FC.state.db = {}
    FC.Catalog = {Snapshot = function() return snapshot end, IsForeignSession = function() return false end}
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = true, source = "review-fixture"} end,
        GetRevision = function() return "review-fixture" end,
        Snapshot = function() return bags end,
        Count = function(id) return bags[id] or 0 end,
    }
    FC.Clients = {
        CurrentProfessionID = function() return profession end,
        Resolve = function(task, exact)
            assert(task.recipeId == recipeID and task.outputItemID == itemID and exact == row)
            assert(task.reagentChoice.reagents[1].itemID == reagentID and task.inputs[1].quantity == task.executions)
            if task.yield ~= nativeYield then return nil, FC.L.clients.staleYield end
            return {kind = "retail", recipe = exact, recipeID = recipeID, maxYield = nativeYield}
        end,
        Craft = function() error("yield review submitted a cast") end,
    }
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    FC.MarketAdapter = nil
    loadModule("Logistics")
    loadModule("Execution")
    local function prepare(goal, settled)
        assert(FC.Queue.Initialize({}))
        row.yield, row.yieldMax, row.revision, snapshot.revision = 2, 3, 1, 1
        bags[reagentID], bags[itemID] = 15, 0
        goal.recipeId, goal.bagsOnly = recipeID, true
        local function preview() return FC.Logistics.Preview(goal, snapshot) end
        local job = assert(FC.Queue.Accept(preview(), preview))
        local task = job.tasks[1]
        if settled then
            assert(FC.Queue.Begin(job, task, {batch = 1, beforeOutput = 0, maxYield = 3, recipeId = recipeID}))
            assert(not FC.Execution.GetYieldReview(job), "even an exact job cannot be reviewed while in flight")
            FC.Queue.CraftEvent(job, task, 1, settled, settled)
            bags[reagentID], bags[itemID] = 14, settled
            assert(FC.Queue.Reconcile(job, task, settled))
        end
        return job, task
    end

    local continuing, continuingTask = prepare({requestedCasts = 3})
    local queue = FC.Queue
    assert(queue.Begin(continuing, continuingTask, {batch = 2, beforeOutput = 0, maxYield = 3,
        recipeId = recipeID, professionId = profession}))
    queue.CraftEvent(continuing, continuingTask, 2, 5, 5)
    bags[reagentID], bags[itemID] = 13, 5
    assert(queue.Reconcile(continuing, continuingTask, 5))
    assert(continuingTask.remainingExecutions == 1 and queue.GetLastCraftBatch(continuing) == 5)
    assert(queue.Begin(continuing, continuingTask, {batch = 1, beforeOutput = 5, maxYield = 3,
        recipeId = recipeID, professionId = profession}))
    local previousQuantity, previousCasts = queue.GetLastCraftBatch(continuing)
    assert(continuingTask.status == "in_flight" and previousQuantity == 5 and previousCasts == 2,
        "starting the final cast keeps the previous verified batch in the queue tooltip")
    queue.CraftEvent(continuing, continuingTask, 1, 2, 2)
    bags[reagentID], bags[itemID] = 12, 7
    assert(queue.Reconcile(continuing, continuingTask, 7))
    assert(continuingTask.completedExecutions == 3 and continuingTask.confirmedProduced == 7
        and queue.GetLastCraftBatch(continuing) == 5,
        "an individual last cast settles normally and keeps the separate two-cast receipt")

    local clean, cleanTask = prepare({quantity = 5, bonusPolicy = "minimum"})
    nativeYield, row.yieldMax = 2, 4
    assert(not FC.Execution.GetYieldReview(clean), "a changed bonus cap does not require replacing the order")
    row.yield, row.revision, snapshot.revision = 3, 2, 2
    assert(not FC.Execution.GetYieldReview(clean), "a stale changed Catalog count cannot overrule the currently open recipe")
    nativeYield = 3
    local review = assert(FC.Execution.GetYieldReview(clean))
    assert(review.task == cleanTask and review.previousYield == 2 and review.currentYield == 3
        and review.request.quantity == 5 and not review.request.requestedCasts)
    local plan = assert(FC.Execution.PreviewYieldReview(clean, review))
    assert(plan.tasks[1].executions == 2 and plan.summary.requested == 5 and plan.summary.output == 6
        and plan.goal.bonusPolicy == "minimum")
    assert(clean.status == "queued" and clean.reservations[tostring(reagentID)] == 3 and #FC.Queue.GetJobs() == 1,
        "showing the forecast does not release the accepted old holds")
    recasts = 1
    assert(not FC.Execution.AcceptYieldReview(clean, review, plan) and clean.status == "queued",
        "a native batch started after review prevents acceptance")
    recasts = 0
    bags[reagentID] = 1
    assert(not FC.Execution.AcceptYieldReview(clean, review, plan) and clean.status == "queued",
        "an inventory change cannot silently turn a carried replacement into a sourcing order")
    bags[reagentID] = 15
    plan = assert(FC.Execution.PreviewYieldReview(clean, review))
    local replacement = assert(FC.Execution.AcceptYieldReview(clean, review, plan))
    assert(replacement.replaces == clean.id and clean.status == "replaced" and cleanTask.yield == 2
        and replacement.reservations[tostring(reagentID)] == 2 and not next(clean.reservations))
    assert(not FC.Execution.AcceptYieldReview(clean, review, plan) and #FC.Queue.GetJobs() == 2,
        "a displayed review cannot be accepted again")
    for _, intent in ipairs({"items", "casts"}) do
        local job, task = prepare(intent == "casts" and {requestedCasts = 5} or {quantity = 7}, 3)
        local evidence = task.evidence
        row.yield, row.yieldMax, row.revision, snapshot.revision, nativeYield = 1, 1, 2, 2, 1
        review = assert(FC.Execution.GetYieldReview(job))
        assert(review.request.creditedOutput == 3 and task.completedExecutions == 1)
        assert((intent == "casts" and review.request.requestedCasts or review.request.quantity) == 4,
            "cast intent carries the remaining cast commitment and item intent credits actual completed output")
        plan = assert(FC.Execution.PreviewYieldReview(job, review))
        assert(plan.summary.requested == 4 and plan.tasks[1].executions == 4
            and plan.goal.requestedCasts == (intent == "casts" and 4 or nil))
        replacement = assert(FC.Execution.AcceptYieldReview(job, review, plan))
        assert(job.status == "replaced" and task.completedExecutions == 1 and task.evidence == evidence
            and task.evidence.reportedOutput == 3 and replacement.tasks[1].completedExecutions == 0
            and replacement.tasks[1].yield == 1 and bags[itemID] == 3,
            "the original production stays in its journal and is never rewritten or repeated")
    end

    local closed, closedTask = prepare({requestedCasts = 3})
    local validProof = {outputMin = 1, bonusKnown = true, masteryActive = false, masterySpellID = 26797}
    local proof, foreign = nil, false
    local resolve, openProfession = FC.Clients.Resolve, FC.Clients.CurrentProfessionID
    FC.Clients.CurrentProfessionID = function() end
    FC.Clients.Resolve = function() error("closed mastery review reached native recipe execution") end
    FC.Catalog.IsForeignSession = function() return foreign end
    FC.CraftOutput.GetGuaranteedMasteryOutput = function(exact)
        assert(exact == row)
        return proof
    end
    row.yield, row.yieldMax, row.revision, snapshot.revision = 1, 1, 2, 2
    assert(not FC.Execution.GetYieldReview(closed), "closed catalog yield alone cannot prove a mastery change")
    proof = {outputMin = 2, bonusKnown = true, masteryActive = true, masterySpellID = 26797}
    assert(not FC.Execution.GetYieldReview(closed), "live mastery must agree with the catalog minimum")
    proof, foreign = validProof, true
    assert(not FC.Execution.GetYieldReview(closed), "even verified mastery cannot cross inspection context")
    foreign = false
    row.reagents[1].slotIndex = 2
    assert(not FC.Execution.GetYieldReview(closed), "a changed native reagent slot is a changed input allocation")
    row.reagents[1].slotIndex = 1
    review = assert(FC.Execution.GetYieldReview(closed))
    assert(review.task == closedTask and review.request.requestedCasts == 3 and review.currentYield == 1,
        "verified loss of guaranteed mastery supports review with the profession closed")
    plan = assert(FC.Execution.PreviewYieldReview(closed, review))
    proof = nil
    assert(not FC.Execution.AcceptYieldReview(closed, review, plan) and closed.status == "queued"
        and closed.reservations[tostring(reagentID)] == 3, "mastery is rechecked at acceptance before reserving")
    proof = validProof
    replacement = assert(FC.Execution.AcceptYieldReview(closed, review, plan))
    assert(replacement.tasks[1].executions == 3 and replacement.summary.output == 3 and closedTask.yield == 2)
    FC.Clients.Resolve, FC.Clients.CurrentProfessionID = resolve, openProfession

    local precursorID, rawItem = 98914, 98915
    local precursor = {id = precursorID, recipeID = precursorID, outputItemID = reagentID, name = "Reviewed Thread",
        characterKey = actor, build = build, professionId = 171, completeness = "complete",
        learned = true, outputKind = "item", yield = 1, yieldMax = 1, revision = 1,
        reagents = {{itemID = rawItem, quantity = 1}}}
    snapshot.recipesById[precursorID], snapshot.byOutput[reagentID] = precursor, {precursorID}
    FC.CraftOutput.GetGuaranteedMasteryOutput = function(exact)
        assert(exact == precursor)
        return {outputMin = 3, bonusKnown = true, masteryActive = true, masteryQuestID = 100000}
    end
    assert(FC.Queue.Initialize({}))
    row.yield, row.yieldMax, row.revision, snapshot.revision = 2, 3, 1, 1
    bags[itemID], bags[reagentID], bags[rawItem] = 0, 0, 8
    local function combinedPreview()
        return FC.Logistics.Preview({recipeId = recipeID, quantity = 5, bagsOnly = true,
            choices = {[reagentID] = {source = "Make", ignoreOwned = true}}}, snapshot)
    end
    local chain = assert(FC.Queue.Accept(combinedPreview(), combinedPreview))
    assert(#chain.tasks == 2 and chain.tasks[1].recipeId == precursorID and chain.tasks[1].executions == 3)
    precursor.yield, precursor.yieldMax, precursor.revision, snapshot.revision = 3, 3, 2, 2
    precursor.reagents[1].quantity = 2
    assert(not FC.Execution.GetYieldReview(chain), "canonical Classic input quantity must still match per cast")
    precursor.reagents[1].quantity = 1
    row.yield, row.revision, nativeYield = 3, 2, 3
    local both = assert(FC.Execution.GetYieldReview(chain))
    assert(#both.changes == 2 and both.task == chain.tasks[2] and both.rootYield == 3,
        "live native proof and closed mastery proof can qualify in the same review")
    row.yield, row.revision, nativeYield = 2, 1, 2
    review = assert(FC.Execution.GetYieldReview(chain))
    assert(#review.changes == 1 and review.task == chain.tasks[1] and review.rootYield == 2,
        "closed cross-profession mastery can revise an intermediate without changing the open root guarantee")
    plan = assert(FC.Execution.PreviewYieldReview(chain, review))
    replacement = assert(FC.Execution.AcceptYieldReview(chain, review, plan))
    assert(replacement.tasks[1].recipeId == precursorID and replacement.tasks[1].executions == 1
        and replacement.tasks[2].recipeId == recipeID and replacement.tasks[2].executions == 3,
        "new precursor guarantee shortens only the prerequisite and preserves the original item request")
end)() end

do (function()
    FC.target, FC.enchantingTarget = "forever", "forever"
    FC.state = {characterKey = "actor-A", build = 16001, clientBuild = 71139}
    FC.Logistics, FC.Enchanting, FC.Essences = nil, nil, nil
    GetBuildInfo = function() return "1.60.1", "71139", "", 16001 end
    C_Traits = {GetConfigIDByTreeID = function() end}
    local recasts, transaction = 0, {}
    C_TradeSkillUI = {GetRemainingRecasts = function() return recasts end}
    UnitCastingInfo, UnitChannelInfo, InCombatLockdown = nil, nil, nil
    loadModule("CraftOutput")
    loadModule("CraftOutputLegacy")
    loadModule("Clients")

    local id, item, profession = 6416, 5477, 185
    local row = {id = id, recipeID = id, name = "Strider Stew", professionId = profession,
        outputItemID = item, outputKind = "item", yield = 2, yieldMax = 2, baseOutputMin = 2, baseOutputMax = 2,
        revision = 1, learned = true, completeness = "complete", characterKey = "actor-A", build = 16001,
        reagents = {{itemID = 5469, quantity = 1}, {itemID = 4536, quantity = 1}}}
    row.outputProfile = assert(FC.CraftOutput.Resolve(row))
    assert(row.outputProfile.bonusKnown == false and not row.outputProfile.possibleOutputMax)
    local snapshot = {recipesById = {[id] = row}, byOutput = {[item] = {id}}}
    local bags = {[5469] = 1, [4536] = 1}
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = true, source = "builtin", sourceGeneration = 1} end,
        Count = function(itemID) return bags[itemID] or 0 end,
        GetRevision = function() return "forever-bags" end,
    }
    FC.Catalog = {
        Snapshot = function() return snapshot end,
        Refresh = function() end,
        ReadModernRecipe = function(spell, skill)
            assert(spell == id and skill == profession)
            return {outputItemID = item, minYield = 2, maxYield = 2, outputProfile = row.outputProfile,
                choices = {{reagents = row.reagents}}, constraints = {}, info = {supportsCraftingStats = false}}
        end,
    }
    local begin, enter
    FC.Clients.CurrentProfessionID = function() return profession, 18 end
    FC.Clients.GetCraftBagCapacity = function(_, _, count) return count end
    FC.Clients.ReadNativeCraftRecasts = function() return recasts, transaction end
    FC.Clients.CanDispatchQueuedCraft = nil
    FC.Clients.RevalidateCraft = function(task, live)
        return FC.Clients.Resolve(task, live.recipe)
    end
    FC.Clients.Craft = function(_, live, count, accept, onEntry)
        assert(live.kind == "forever" and count == 1)
        begin, enter = accept, onEntry
        return true, nil, "native_click", count
    end
    loadModule("Execution")
    assert(FC.Queue.Initialize({}))
    local plan = FC.Planner.Preview({catalog = snapshot, rootRecipeId = id, quantity = 2,
        inventory = bags, characterKey = FC.state.characterKey})
    local job = assert(FC.Queue.Accept(plan, function() return plan end))
    local task = job.tasks[1]
    local live = assert(FC.Clients.Resolve(task, row))
    assert(task.yield == 2 and live.singleResult and live.uncappedYield,
        "unreadable Master Chef preserves the guarantee and requires an exact single result")
    assert(FC.Execution.ProcessClick(job, task))
    enter()
    event("TRADE_SKILL_CRAFT_BEGIN", id)
    recasts = 1
    assert(begin(1) and task.evidence.uncappedYield)
    recasts = 0
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "forever-unknown-chef", id)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = item, quantity = 3, multicraft = 0, operationID = 1801})
    assert(task.evidence.reportedOutput == 3 and task.completedExecutions == 0,
        "the exact native result can exceed the guaranteed base while stock is pending")
    bags[item], bags[5469], bags[4536] = 3, 0, 0
    event("BAG_UPDATE_DELAYED")
    assert(job.status == "complete" and task.completedExecutions == 1 and task.evidence.afterOutput == 3,
        "one same-character craft settles with the confirmed three-item result")
end)() end

do (function()
    local spellID, itemID, perfectID, material, profession = 53834, 39911, 41438, 36917, 755
    local id = "legacy:spell:" .. spellID
    FC.target = "classic"
    FC.state.build, FC.state.clientBuild = 30405, 63697
    local recipe = {id = id, legacy = true, legacySpellID = spellID, name = "Flashing Bloodstone",
        professionId = profession, learned = true, characterKey = FC.state.characterKey, build = FC.state.build,
        revision = 1, outputKind = "item", outputItemID = itemID, yield = 1, yieldMax = 1,
        completeness = "complete", reagents = {{itemID = material, quantity = 1}}}
    local catalog = {recipesById = {[id] = recipe}, byOutput = {[itemID] = {id}}}
    local stock = {}
    FC.Catalog = {Snapshot = function() return catalog end, Refresh = function() end}
    FC.UI, FC.Enchanting, FC.Logistics, FC.Essences = nil, nil, nil, nil
    FC.CraftOutput = {IsVariableMainItem = function(recipeID, resultID)
        return recipeID == spellID and (resultID == itemID or resultID == perfectID)
    end}
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = true, source = "builtin", sourceGeneration = 1} end,
        Count = function(input) return stock[input] or 0 end,
        GetRevision = function() return "wrath-cut-fixture" end,
    }
    FC.Clients = {
        CurrentProfessionID = function() return profession end,
        Resolve = function() return {kind = "classic", choice = recipe.reagents, maxYield = 1,
            outputProfile = {source = "gem-perfection", masteryActive = false}} end,
        Craft = function(_, _, count, authorize)
            assert(count == 1 and authorize(count))
            return true, nil, count
        end,
    }
    C_TradeSkillUI, UnitCastingInfo, UnitChannelInfo, InCombatLockdown = nil, nil, nil, nil
    LOOT_ITEM_CREATED_SELF = "You create: %s."
    LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %sx%d."
    loadModule("Execution")
    assert(select(2, FC.Execution.ParseCreatedItem("You create: |Hitem:13512|h[Flask]|hx5.")) == 5,
        "An exact counted self-create line takes precedence over the overlapping one-item format")
    assert(select(2, FC.Execution.ParseCreatedItem("You create: |Hitem:13512|h[Flask]|h.")) == 1)
    assert(not FC.Execution.ParseCreatedItem("You create: |Hitem:13512|h[Flask]|hx0."))
    assert(not FC.Execution.ParseCreatedItem("Another player creates: |Hitem:13512|h[Flask]|hx5."))
    local function prepare(guid)
        assert(FC.Queue.Initialize({}))
        stock[itemID], stock[perfectID], stock[material] = 0, 3, 1
        local plan = FC.Planner.Preview({catalog = catalog, rootRecipeId = id, quantity = 1,
            inventory = stock, characterKey = FC.state.characterKey})
        local job = assert(FC.Queue.Accept(plan, function() return plan end))
        local task = job.tasks[1]
        assert(FC.Execution.ProcessNext(job, task))
        event("UNIT_SPELLCAST_START", "player", guid, spellID)
        return job, task
    end
    local function receipt(resultID, line)
        event("CHAT_MSG_LOOT", ("You create: |Hitem:%d|h[Cut gem]|h."):format(resultID),
            "", "", "", "", "", 0, 0, "", 0, line, "")
    end

    local job, task = prepare("wrath-normal-exact")
    stock[itemID], stock[material] = 1, 0
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "wrath-normal-exact", spellID)
    event("BAG_UPDATE_DELAYED")
    assert(task.status == "in_flight" and not task.evidence.sawCraftEvent,
        "A known cast and normal-sized carried delta cannot substitute for the normal gem receipt")
    receipt(itemID, 685001)
    assert(job.status == "complete" and task.completedExecutions == 1 and task.evidence.exactOutputReceipt == 1,
        "The exact normal self-create line confirms the same cast and carried gem")

    job, task = prepare("wrath-perfect-late")
    stock[itemID], stock[perfectID], stock[material] = 1, 4, 0
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "wrath-perfect-late", spellID)
    receipt(perfectID, 685002)
    receipt(itemID, 685003)
    event("BAG_UPDATE_DELAYED")
    assert(task.status == "in_flight" and task.completedExecutions == 0 and not task.evidence.sawCraftEvent,
        "A late Perfect result leaves the normal demand uncredited even when unrelated normal stock and a line appear")
    event("TRADE_SKILL_CLOSE")
    assert(job.status == "uncertain" and not FC.Execution.ReconcileUncertain(job)
        and task.completedExecutions == 0 and not task.evidence.exactOutputReceipt,
        "Closing or recovering cannot turn this alternate outcome into normal queue progress")
end)() end

print("native craft lifecycle and recovery tests passed")
