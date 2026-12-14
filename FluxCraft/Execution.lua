local _, FC = ...
if FC.disabled then return end

local Execution = {}
FC.Execution = Execution

local L = FC.L
local active, switching, switchedStep, essenceAttempt, pendingCraftStackOrder
local nativeHandoff, reagentPacking
local restorePackingOnLoad = FC.target == "forever"
local nativeOnlyTasks = setmetatable({}, {__mode = "k"})
local armedCraftChains = setmetatable({}, {__mode = "k"})
local modernResult, chooseQueuedStep, recoverFromBags, recoveryProfessionTask, scheduleRecovery
local previewBagRecovery
local generation = 0
local changing = false
local refreshPending = false
local validatedCatalog, validatedQueueRevision
local recovering, recoveryPending
local recoveryQueue, recoveryQueueRevision, recoveryCandidates
local restockIdleBlocked, restockIdleWake
local recentCastGUIDs, recentCastOrder = {}, {}
local recentCastIndex, recentCastLimit = 1, 1024

local function message(text)
    Execution.message = text
    FC:Emit("EXECUTION_CHANGED", text)
    return false, text
end

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function usesModernCrafting(client)
    return client == "forever" or client == "retail"
end

local function rememberPlayerCast(castGUID)
    if recentCastGUIDs[castGUID] then return false end
    local expired = recentCastOrder[recentCastIndex]
    if expired then recentCastGUIDs[expired] = nil end
    recentCastOrder[recentCastIndex] = castGUID
    recentCastGUIDs[castGUID] = true
    recentCastIndex = recentCastIndex % recentCastLimit + 1
    return true
end

local function later(delay, callback)
    if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(delay, callback)
    else
        callback()
    end
end

local function refresh(resampleOutput)
    if not FC.Catalog or FC.state.ready == false then return end
    if resampleOutput and FC.Catalog.RefreshStoredOutput then FC.Catalog.RefreshStoredOutput() end
    FC.Catalog.Refresh()
    local catalog, revision = FC.Catalog.Snapshot(), FC.Queue.GetRevision()
    if catalog ~= validatedCatalog or revision ~= validatedQueueRevision then
        validatedCatalog, validatedQueueRevision = catalog, revision
        FC.Queue.InvalidateRecipes(catalog)
    end
    FC:Emit("PROFESSION_CHANGED")
    scheduleRecovery()
end

local refreshStoredOutput
local function refreshSoon(resampleOutput)
    refreshStoredOutput = refreshStoredOutput or resampleOutput
    if refreshPending then return end
    refreshPending = true
    later(0, function()
        refreshPending = false
        local resample = refreshStoredOutput
        refreshStoredOutput = nil
        refresh(resample)
    end)
end

if FC.target == "era" or FC.target == "anniversary" or FC.target == "classic" then
    function Execution.RefreshClassicCatalog() refreshSoon() end
end

local function currentProfession()
    if changing then return nil end
    return FC.Clients.CurrentProfessionID()
end

local function nativeCraftIdle(allowUnavailable)
    local recasts = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts
    if type(recasts) == "function" then
        local ok, remaining = pcall(recasts)
        if not ok or not safe(remaining) or remaining ~= 0 and not (allowUnavailable and remaining == nil) then
            return false
        end
    elseif not allowUnavailable then return false end
    local casting = UnitCastingInfo and UnitCastingInfo("player")
    local channel = UnitChannelInfo and UnitChannelInfo("player")
    return safe(casting) and casting == nil and safe(channel) and channel == nil
end

local function restockNativeIdle(allowUnavailable)
    if nativeCraftIdle(allowUnavailable) then return true end
    restockIdleBlocked = true
    return false
end

local function wakeRestockWhenIdle()
    if restockIdleWake then return end
    restockIdleWake = true
    -- Native recasts and the player cast can still be visible in the stop handler.
    later(0, function()
        restockIdleWake = nil
        if not restockIdleBlocked or active or not nativeCraftIdle(true) then return end
        restockIdleBlocked = nil
        FC:Emit("EXECUTION_CHANGED", Execution.message)
    end)
end

local function activeSession()
    local request = active
    if not request or request.generation ~= generation then return nil end
    local profession, sourceCounter = currentProfession()
    if tonumber(profession) ~= tonumber(request.task.professionId)
        or request.sourceCounter ~= sourceCounter then return nil end
    return request
end

local function activeCount(itemID)
    return FC.InventoryAdapter.Count(itemID)
end

local function craftVariantKey(itemID, link)
    local key = FC.InventoryAdapter.CraftVariantKey
    local value = key and key(itemID, link)
    if safe(value) and type(value) == "string" and value ~= "" then return value end
end

local function outputCount(itemID, variantKey)
    if variantKey then
        local count = FC.InventoryAdapter.CountVariant
        if count then return count(itemID, variantKey) end
        return nil, L.execUnreliable
    end
    return activeCount(itemID)
end

local function sameVariantSource(expected, current)
    local source = expected.source
    return expected.reliable and current.reliable and safe(source) and type(source) == "string" and source ~= ""
        and safe(current.source) and current.source == source and current.sourceGeneration == expected.sourceGeneration
end

local function inputsPerExecution(task)
    local inputs = {}
    for _, input in ipairs(task.inputs or {}) do
        local itemID = tonumber(input.itemID)
        local perExecution = input.quantity / task.executions
        if not itemID or perExecution <= 0 or perExecution ~= math.floor(perExecution) then
            return nil
        end
        inputs[itemID] = (inputs[itemID] or 0) + perExecution
    end
    return inputs
end

local function maxExecutionsFromInputs(job, task, live)
    local allowed = FC.Queue.CraftExecutionLimit(job, task, live)
    local inputs = inputsPerExecution(task)
    if not inputs then return nil, L.execInvalidQty end
    for itemID, perExecution in pairs(inputs) do
        local count, reason = activeCount(itemID)
        if count == nil then return nil, reason end
        allowed = math.min(allowed, math.floor(FC.Queue.AvailableCount(itemID, count, job) / perExecution))
    end
    if allowed < 1 then return nil, L.execMissingMaterials end
    return allowed
end

local function canSharePrerequisite(job, task)
    local logistics = FC.Logistics
    return not nativeOnlyTasks[task] and not (logistics and logistics.ShouldAcquireBeforeCraft
        and logistics.ShouldAcquireBeforeCraft(job, task))
end

local function carriedCraftBatchLimit(batch, executions)
    local inputs = inputsPerExecution(batch[1].task)
    if not inputs then return nil, L.execInvalidQty end
    local included = {}
    for _, member in ipairs(batch) do included[member.job] = true end
    local reserved = FC.Queue.Reserved(nil, included)
    for itemID, perExecution in pairs(inputs) do
        local count, reason = activeCount(itemID)
        if count == nil then return nil, reason end
        local available = math.max(0, count - (reserved[tostring(itemID)] or 0))
        executions = math.min(executions, math.floor(available / perExecution))
    end
    return executions
end

local function craftBatchInputsRemain(batch, executions)
    if not FC.Queue.CanProcessCraftBatch(batch, executions) then return false, L.noReadyCraft end
    local goal = batch[1].job.goal
    if not (goal and goal.networkOrderID) then
        for _, member in ipairs(batch) do
            if not canSharePrerequisite(member.job, member.task) then return false, L.noReadyCraft end
        end
    end
    local carried, reason = carriedCraftBatchLimit(batch, executions)
    if carried ~= executions then return false, reason or L.execMissingMaterials end
    return true
end

local function craftBatchPrefix(batch, executions)
    if executions <= batch[1].casts then return end
    local prefix = {}
    for _, member in ipairs(batch) do
        local casts = math.min(member.casts, executions)
        prefix[#prefix + 1] = {job = member.job, task = member.task, casts = casts}
        executions = executions - casts
        if executions == 0 then return prefix end
    end
end

local function nativeInputsRemain(handoff)
    if not handoff.checkStep then return true end
    if handoff.deliveryBatch then
        return craftBatchInputsRemain(handoff.deliveryBatch, handoff.recipeSelection.batch)
    end
    local job, task = handoff.expectedJob, handoff.expectedTask
    if not FC.Queue.CanPrepareCraft(job, task) or not FC.Queue.CanStartDeliveryStage(job, task) then return false end
    local available = maxExecutionsFromInputs(job, task)
    return available and available >= handoff.recipeSelection.batch
end

local function clearActive()
    local finished = active
    active = nil
    return finished
end

function Execution.IsBusy()
    return active ~= nil or switching ~= nil or essenceAttempt ~= nil
        or reagentPacking and reagentPacking.receipt ~= nil
        or FC.Enchanting and FC.Enchanting.IsApplying() or false
end

function Execution.BlocksPurchase(itemID)
    if switching or essenceAttempt or reagentPacking and (reagentPacking.receipt or reagentPacking.exclusive)
        or FC.Enchanting and FC.Enchanting.IsApplying() then return true end
    -- Auction purchases go to mail. Merchant receipts change the carried
    -- item counts that are also used to verify a craft.
    return active and itemID ~= nil and active.craftStock[tonumber(itemID)] == true or false
end

function Execution.HasNativeCraftPending(job)
    return nativeHandoff ~= nil and (not job or nativeHandoff.expectedJob == job)
end

function Execution.GetNativeCraftRecipe()
    local handoff = nativeHandoff
    if not handoff or handoff.generation ~= generation then return end
    local job = handoff.expectedJob
    if job and (job.status ~= "queued" or FC.Queue.GetJob(job.id) ~= job or FC.Queue.IsClearing(job)
        or job.invalidatedAfterAction or job.characterKey ~= FC.state.characterKey
        or job.build ~= tostring(FC.state.build)) then return end
    local profession, counter = currentProfession()
    local selection = handoff.recipeSelection
    if tonumber(profession) ~= tonumber(selection.professionId) or counter ~= handoff.sourceCounter then return end
    if not handoff.nativeEntry and not nativeInputsRemain(handoff) then return end
    return selection
end

local function clearNativeHandoff()
    local pending = nativeHandoff
    nativeHandoff = nil
    if FC.Clients and FC.Clients.CancelNativeCraft then FC.Clients.CancelNativeCraft() end
    return pending ~= nil
end

function Execution.CancelNativeCraft()
    if clearNativeHandoff() then FC:Emit("EXECUTION_CHANGED") end
end

local function liveCast(request)
    if not UnitCastingInfo or activeSession() ~= request or request.ending
        or request.castAttributionLost or request.resultAttributionLost then return end
    local _, _, _, startMs, endMs, tradeSkill, guid, _, spellID = UnitCastingInfo("player")
    if not safe(tradeSkill) or tradeSkill ~= true or not safe(spellID) or spellID ~= request.recipeSpellID
        or not safe(guid) or type(guid) ~= "string" or guid == "" or guid == request.stoppedCastGUID
        or (request.castGUID and guid ~= request.castGUID)
        or not safe(startMs) or not safe(endMs) or type(startMs) ~= "number" or type(endMs) ~= "number"
        or startMs < 0 or not (endMs > startMs and endMs < math.huge) then return end
    return {spellID = spellID, guid = guid, startTimeMs = startMs, endTimeMs = endMs}
end

local MAX_CRAFT_TIMING_RECIPES = 256
local MAX_CRAFT_TIMING_SAMPLES = 24
local settledCastTiming

local function timingPart(value)
    local text = value == nil and "" or tostring(value)
    return #text .. ":" .. text
end

local function craftTimingKey(task, expectedScope)
    local state = FC.state
    if not task or not task.recipeId or not task.recipeRevision or not task.outputItemID or not state.char
        or not state.characterKey or task.actorKey ~= state.characterKey or not tonumber(state.clientBuild)
        or type(task.executions) ~= "number" or task.executions < 1 then return end
    local scope = table.concat({timingPart(FC.target), timingPart(state.build), timingPart(state.clientBuild),
        timingPart(state.characterKey)})
    if expectedScope and scope ~= expectedScope then return end
    local catalog = FC.Catalog
    local read = catalog and (catalog.GetRecipeForQueue or catalog.Get)
    local recipe = read and read(task.recipeId)
    if recipe and (recipe.learned ~= true or recipe.revision ~= task.recipeRevision) then return end
    local link = recipe and recipe.outputLink
    if not safe(link) then return end
    local ingredients = {}
    for _, input in ipairs(task.inputs or {}) do
        if not input.itemID or type(input.quantity) ~= "number" or input.quantity <= 0
            or not safe(input.itemLink) then return end
        ingredients[#ingredients + 1] = timingPart(input.itemID) .. timingPart(input.quantity / task.executions)
            .. timingPart(input.slotIndex or input.reagentSlotIndex) .. timingPart(input.itemLink)
    end
    table.sort(ingredients)
    local key = table.concat({timingPart(task.recipeId), timingPart(task.recipeRevision), timingPart(task.professionId),
        timingPart(task.outputItemID), timingPart(link), timingPart(task.yield), timingPart(task.yieldMax),
        table.concat(ingredients)})
    return scope, key
end

local function craftTimingStore(scope, create)
    local char = FC.state and FC.state.char
    if not char then return end
    local saved = char.craftCastTimings
    if type(saved) == "table" and saved.version == 1 and type(saved.scope) == "string"
        and (not scope or saved.scope == scope)
        and type(saved.byRecipe) == "table" and type(saved.order) == "table" then return saved end
    if not create then return end
    saved = {version = 1, scope = scope, byRecipe = {}, order = {}}
    char.craftCastTimings = saved
    return saved
end

function Execution.GetCraftCastTiming(task)
    local timings = craftTimingStore()
    if not timings or not next(timings.byRecipe) then return end
    local scope, key = craftTimingKey(task, timings.scope)
    local saved = scope and craftTimingStore(scope)
    local durations = saved and saved.byRecipe[key]
    if type(durations) ~= "table" or #durations == 0 or #durations > MAX_CRAFT_TIMING_SAMPLES then return end
    local total = 0
    for _, duration in ipairs(durations) do
        if type(duration) ~= "number" or not (duration > 0 and duration < math.huge) then return end
        total = total + duration
    end
    return {count = #durations, mean = total / #durations}
end

local function batchCompleted(request)
    return math.min(request.batch, math.max(request.matched,
        request.castAttributionLost and 0 or request.castSuccesses,
        request.evidence.carriedProgress or 0))
end

local function captureCastTiming(request, guid)
    local cast = liveCast(request)
    if cast and cast.guid == guid then
        cast.seconds = (cast.endTimeMs - cast.startTimeMs) / 1000
        request.currentCastTiming = cast
        if FC.CraftBatch then
            FC.CraftBatch.ObserveCastTiming(request, cast, batchCompleted(request))
        end
    end
end

local function saveCraftTimings(scope, key, samples)
    local saved = craftTimingStore(scope, true)
    local durations = saved.byRecipe[key]
    if type(durations) ~= "table" then
        if #saved.order >= MAX_CRAFT_TIMING_RECIPES then saved.byRecipe[table.remove(saved.order, 1)] = nil end
        saved.order[#saved.order + 1] = key
        durations = {}
        saved.byRecipe[key] = durations
    end
    for _, seconds in ipairs(samples) do
        if #durations == MAX_CRAFT_TIMING_SAMPLES then table.remove(durations, 1) end
        durations[#durations + 1] = seconds
    end
end

local function settleCraftTiming(request)
    if not request.timingKey or request.castAttributionLost or request.resultAttributionLost then return end
    local completed = request.task.completedExecutions - request.timingBaseline
    if request.deliveryBatch then
        completed = 0
        for index, member in ipairs(request.deliveryBatch) do
            completed = completed + (member.task.completedExecutions - request.deliveryTimingBaselines[index])
        end
    end
    local timed = request.timedSuccessCount or 0
    if completed < timed then return end
    local scope, key = craftTimingKey(request.task)
    if scope ~= request.timingScope or key ~= request.timingKey then return end
    if timed > 0 then saveCraftTimings(scope, key, request.timedSuccesses) end
    local final = request.currentCastTiming
    if final and completed > timed and request.castGUID == final.guid and request.interruptedCastGUID ~= final.guid then
        -- The exact cast's output can settle before its spellcast success arrives.
        local pending = {guid = final.guid, spellID = request.recipeSpellID, seconds = final.seconds,
            task = request.task, scope = scope, key = key}
        settledCastTiming = pending
        later(2, function() if settledCastTiming == pending then settledCastTiming = nil end end)
    end
end

function Execution.GetActiveCast(job, task)
    local request = active
    if not request or request.job ~= job or request.task ~= task then return end
    local cast = liveCast(request)
    local waiting = not cast and (request.ending or request.castSuccesses >= request.batch or request.matched >= request.batch)
    return cast, not not waiting
end

local function activeRestockAmount(request)
    local task = request and request.task
    if not task or not task.outputItemID or task.outputKind and task.outputKind ~= "item" then return end
    local remaining = (request.batch - batchCompleted(request)) * task.yield
    return task.outputItemID, math.min(remaining, request.restockRemaining or remaining)
end

function Execution.GetActiveRestockCraft()
    return activeRestockAmount(active)
end

function Execution.GetActiveIntakeCraft()
    local request = active
    local task = request and request.task
    if not task or not task.outputItemID or task.outputKind and task.outputKind ~= "item" then return end
    local lost = request.resultAttributionLost or request.evidence.stockAttributionLost
    local progress = not lost and request.evidence.carriedProgress or 0
    return task, math.max(0, request.batch - progress), request.maxYield, request.uncappedYield
end

local function publishRestockCraftProgress(request)
    if active ~= request or request.resultAttributionLost then return end
    local itemID, remaining = activeRestockAmount(request)
    if not itemID or remaining == (request.restockRemaining or request.batch * request.task.yield) then return end
    request.restockRemaining = remaining
    FC:Emit("CRAFT_PROGRESS")
end

function Execution.GetActiveBatch(includeSingle)
    local request = activeSession()
    if not request or request.batch < 2 and not includeSingle or request.resultAttributionLost then return end
    local completed = batchCompleted(request)
    local waiting = not not (request.ending or completed == request.batch)
    local cast = not waiting and liveCast(request) or nil
    local seconds = cast and (cast.endTimeMs - cast.startTimeMs) / 1000
    if not seconds then
        local samples = request.timedSuccesses
        if samples and #samples > 0 then
            local total = 0
            for _, duration in ipairs(samples) do total = total + duration end
            seconds = total / #samples
        else
            seconds = request.priorCraftSeconds
        end
    end
    return {total = request.batch, completed = completed, cast = cast, secondsPerCraft = seconds,
        timing = not request.castAttributionLost and request.timing or nil, baseline = request.timingBaseline,
        waiting = waiting, name = request.recipeName, job = request.job, task = request.task,
        professionID = request.task.professionId, deliveryBatch = request.deliveryBatch}
end

local function sampleNativeRecasts(request)
    local receipt = request.nativeReceipt
    if not receipt or request.resultAttributionLost or activeSession() ~= request then return end
    local recasts, transaction = FC.Clients.ReadNativeCraftRecasts(request.recipeSpellID, request.recipeLevel)
    if recasts == nil or transaction ~= receipt.transaction or recasts > request.batch
        or receipt.recasts and recasts > receipt.recasts then
        request.nativeReceipt = nil
        return
    end
    if recasts > 0 or receipt.recasts then receipt.recasts = recasts end
    return recasts
end

local function consumedExecutions(request, receipt)
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable or status.source ~= receipt.source or status.sourceGeneration ~= receipt.sourceGeneration then return end
    local used
    for itemID, input in pairs(receipt.inputs) do
        local carried = activeCount(itemID)
        if not safe(carried) or type(carried) ~= "number" then return end
        local executions = (input.before - carried) / input.perCraft
        if executions < 0 or executions > request.batch or executions % 1 ~= 0
            or used and used ~= executions then return end
        used = executions
    end
    return used
end

local function carriedExecutions(request, output, receipt, allowZero)
    local made = consumedExecutions(request, receipt)
    if made and (allowZero or made > 0) and output - request.evidence.beforeOutput == made * request.task.yield then
        return made
    end
end

local function hasFixedYield(request)
    -- Selected variants require an exact native result and a carried variant delta.
    return not request.outputVariantKey and not request.uncappedYield and request.maxYield == request.task.yield
end

local function confirmStockResult(request, made, method)
    request.evidence[method] = made
    if made <= request.matched then return end
    local remaining = made - request.matched
    request.matched = made
    FC.Queue.CraftEvent(request.job, request.task, remaining, remaining * request.task.yield)
end

local function recordNativeCarried(request, count, allowPartial)
    local recasts = sampleNativeRecasts(request)
    local receipt = request.nativeReceipt
    if recasts == nil or count == nil or not receipt or not receipt.recasts or not next(receipt.inputs)
        or not hasFixedYield(request) then return end
    local made = carriedExecutions(request, count, receipt)
    if not made then return end
    FC.Queue.RecordCraftProgress(request.job, request.task, made, true)
    if recasts > 0 or made < request.matched or (made < request.batch and not allowPartial) then return end
    confirmStockResult(request, made, "confirmedByNativeStock")
end

local function recordDirectCarried(request, count, allowPartial)
    local receipt = request.directReceipt
    if not request.directSubmitted or not receipt or request.castAttributionLost
        or not hasFixedYield(request) or activeSession() ~= request then return end
    local made = carriedExecutions(request, count, receipt)
    if not made or made < request.matched then return end
    if request.craftStackOrder and FC.Clients.ObserveCraftStackPrefix then
        FC.Clients.ObserveCraftStackPrefix(request.craftStackOrder, made)
    end
    if made == request.batch or allowPartial and nativeCraftIdle() then
        confirmStockResult(request, made, "confirmedByDirectStock")
    elseif made > (request.evidence.carriedProgress or 0) then
        FC.Queue.RecordCraftProgress(request.job, request.task, made, true)
    end
end

local function confirmClassicRequirement(request)
    if request.kind ~= "classic" or not request.requirementContext or request.requirementConfirmed
        or request.castAttributionLost or request.resultAttributionLost then return end
    request.requirementConfirmed = true
    if request.stationProbe then pcall(FC.Diagnostics.RecordClassicStation, request.stationProbe) end
    FC:Emit("CLASSIC_REQUIREMENT_ATTEMPT", request.task.recipeId, nil, request.requirementContext)
end

local function recordClassicOutput(request, count)
    local receipt = request.classicReceipt
    if not receipt or activeSession() ~= request then return end
    local made = consumedExecutions(request, receipt)
    local quantity = count - request.evidence.beforeOutput
    if not next(receipt.inputs) then
        local status = FC.InventoryAdapter.GetStatus()
        if not status.reliable or status.source ~= receipt.source or status.sourceGeneration ~= receipt.sourceGeneration then return end
        made = request.castSuccesses
    end
    if not made or made <= request.matched or quantity < made * request.task.yield then return end
    local hasReceipt = not request.createdOutputInvalid and request.createdOutput == quantity
    if request.requiresExactClassicOutput and (not hasReceipt or made ~= request.castSuccesses) then return end
    if quantity > made * request.maxYield and not (request.uncappedYield and hasReceipt) then return end
    -- A stock change needs an independently matched player cast or self-create receipt.
    if made ~= request.castSuccesses and not hasReceipt then return end
    -- The first carried sample may only contain the guaranteed units.
    if not hasReceipt and request.waitedForExactOutput ~= made
        and not request.createdOutputInvalid and FC.Queue.IsAdaptivePrerequisite(request.job, request.task) then
        if request.waitingForExactOutput ~= made then
            request.waitingForExactOutput = made
            later(0.35, function()
                if activeSession() == request and request.waitingForExactOutput == made then
                    request.waitedForExactOutput = made
                    Execution.ReconcileActive(request.ending)
                end
            end)
        end
        return
    end
    local additional = made - request.matched
    request.matched = made
    FC.Queue.CraftEvent(request.job, request.task, additional, quantity - (request.evidence.reportedOutput or 0),
        hasReceipt and quantity or nil)
    if hasReceipt and request.evidence.exactOutputReceipt == quantity then
        confirmClassicRequirement(request)
    end
end

local function reconcileCreatedOutput(request, count, allowPartial)
    local receipt = request.directSubmitted and request.directReceipt or request.nativeReceipt
    if not receipt or request.castAttributionLost or not hasFixedYield(request)
        or request.createdOutputInvalid or activeSession() ~= request then return false end
    if not request.createdOutput and not (allowPartial and request.castSuccesses > 0) then return false end
    local made = consumedExecutions(request, receipt)
    if not made or made < 1 or made < request.matched or made < request.castSuccesses then return false end
    local quantity = made * request.task.yield
    if request.createdOutput and request.createdOutput > quantity then return false end
    if made < request.batch then
        if not allowPartial or not nativeCraftIdle() then return false end
        if request.createdOutput == quantity or request.castSuccesses == made then
            return FC.Queue.ReconcileCreatedOutput(request.job, request.task, count, quantity, made)
        end
        return false
    end
    if request.createdOutput ~= quantity then return false end
    return FC.Queue.ReconcileCreatedOutput(request.job, request.task, count, quantity, made)
end

local function recordCreatedProgress(request, count)
    local receipt = request.directSubmitted and request.directReceipt or request.nativeReceipt
    if not receipt or request.castAttributionLost or not hasFixedYield(request)
        or not request.createdOutput or request.createdOutputInvalid or activeSession() ~= request then return end
    local made = carriedExecutions(request, count, receipt)
    if made and made < request.batch and request.createdOutput == made * request.task.yield then
        confirmStockResult(request, made, "confirmedByCreatedStock")
    end
end

local function confirmCraftStackOrder(request)
    if request.craftStackOrder and not request.castAttributionLost and not request.resultAttributionLost
        and FC.Clients.ConfirmCraftStackOrder then
        local executions = (request.task.completedExecutions or 0) - request.timingBaseline
        if FC.Clients.ConfirmCraftStackOrder(request.task, request.craftStackOrder, executions) == "pending" then
            pendingCraftStackOrder = {task = request.task, capture = request.craftStackOrder, executions = executions}
        end
    end
end

local function finishReagentPacking(packing)
    if reagentPacking ~= packing then return end
    reagentPacking = nil
    if packing.touched or packing.exclusive then FC:Emit("EXECUTION_CHANGED", Execution.message) end
    if packing.nativeRecipe then FC:Emit("NATIVE_CRAFT_SETTLED", packing.job, packing.nativeRecipe) end
end

local function scheduleReagentPacking()
    local packing = reagentPacking
    if not packing or packing.scheduled then return end
    packing.scheduled = true
    later(0, function()
        if reagentPacking ~= packing then return end
        packing.scheduled = nil
        local clients, inventory = FC.Clients, FC.InventoryAdapter
        if not inventory.GetStatus().reliable then return end
        if packing.receipt then
            local confirmed = clients.ConfirmCraftReagentMove(packing.receipt)
            if confirmed == nil then return end
            if not confirmed then finishReagentPacking(packing); return end
            packing.receipt = nil
        end
        if packing.remaining == 0 then finishReagentPacking(packing); return end
        if active or nativeHandoff or switching or essenceAttempt or pendingCraftStackOrder
            or FC.Enchanting and FC.Enchanting.IsApplying() or not nativeCraftIdle(true)
            or FC.Logistics and FC.Logistics.IsWorkflowBusy() then
            if packing.touched then finishReagentPacking(packing) end
            return
        end

        packing.remaining = packing.remaining - 1
        local result, receipt = clients.MoveCraftReagentStack(packing.reagents)
        if result == "pending" and receipt then
            packing.touched, packing.receipt = true, receipt
        elseif result == "moved" then
            packing.touched = true
            if packing.remaining == 0 then
                finishReagentPacking(packing)
            else
                -- Let the carried index publish the new destination before
                -- looking for another stack that can merge into it.
                later(0.1, function()
                    if reagentPacking == packing then scheduleReagentPacking() end
                end)
            end
        elseif result ~= "blocked" or packing.remaining == 0 or packing.touched then
            finishReagentPacking(packing)
        end
    end)
end

local function reagentPackingScope(request)
    local job, task = request.job, request.task
    if request.packingTarget then return request.packingTarget end
    local scope = {outputItemID = task.outputItemID, inputs = {}, includeCarriedReagents = true}
    local seen = {}
    local function addInputs(candidate)
        for _, line in ipairs(candidate.inputs or {}) do
            local itemID = line.itemID
            if safe(itemID) and type(itemID) == "number" and itemID > 0 and itemID % 1 == 0 and not seen[itemID] then
                seen[itemID] = true
                scope.inputs[#scope.inputs + 1] = {itemID = itemID}
            end
        end
    end
    addInputs(task)
    -- Include raw materials for craftable intermediates, even when the
    -- final recipe has already used up its carried supply of the intermediate.
    for _, candidate in ipairs(job.tasks or {}) do
        if candidate ~= task and (candidate.status == "pending" or candidate.status == "complete") then
            addInputs(candidate)
        end
    end
    for _, queued in ipairs(FC.Queue.GetOpenJobs()) do
        if queued ~= job and queued.status == "queued" and queued.characterKey == job.characterKey
            and queued.build == job.build and not (queued.goal and queued.goal.networkOrderID) then
            for _, candidate in ipairs(queued.tasks or {}) do
                if candidate.status == "pending" then addInputs(candidate) end
            end
        end
    end
    return scope
end

local function startReagentPacking(request)
    if not FC.Clients.MoveCraftReagentStack or not FC.Clients.ConfirmCraftReagentMove
        or not C_Timer or type(C_Timer.After) ~= "function" then return end
    local packing = {reagents = reagentPackingScope(request), remaining = 4,
        exclusive = request.packingTarget ~= nil}
    reagentPacking = packing
    scheduleReagentPacking()
    later(3, function() finishReagentPacking(packing) end)
    if reagentPacking == packing then return packing end
end

local function queueReagentPacking(request)
    if request.packReagents and (request.task.completedExecutions or 0) > request.timingBaseline then
        return startReagentPacking(request)
    end
end

local function packingCouldExtendBatch(job, task)
    if task.variableYield or task.skillScaled or task.unboundedBonus or task.outputRangeUnknown
        or task.outputVariantKey or task.qualityID or task.recipeLevel then return false end
    local capacity = FC.Clients.GetCraftBagCapacity
    if not capacity then return false end
    local available = maxExecutionsFromInputs(job, task)
    if not available or available < 1 then return false end
    local profile = {kind = "forever", maxYield = task.yieldMax or task.yield, outputLink = task.outputLink}
    local fitting, reason = capacity(task, profile, available, nil, nil, true)
    return reason == L.clients.noCapacity or fitting and fitting < available
end

local function restoreSettledReagentPacking(status)
    if not restorePackingOnLoad or not FC.state.ready or not status or not status.reliable then return end
    local getFree = FC.Clients.GetGenericFreeSlots
    local free = getFree and getFree()
    if not safe(free) or type(free) ~= "number" then return end
    restorePackingOnLoad = false
    if active or reagentPacking then return end

    -- Reloading can discard a finished batch's deferred bag moves. Resume
    -- packing once when bag room limits the next batch from the settled order.
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if job.status == "queued" and job.characterKey == FC.state.characterKey
            and job.build == tostring(FC.state.build) and not (job.goal and job.goal.networkOrderID) then
            for _, task in ipairs(job.tasks or {}) do
                local after = task.evidence and task.evidence.afterOutput
                if task.status == "pending" and not task.kind and (task.completedExecutions or 0) > 0
                    and safe(after) and type(after) == "number" and (free == 0 or packingCouldExtendBatch(job, task)) then
                    startReagentPacking({job = job, task = task})
                    return
                end
            end
        end
    end
end

function Execution.ReconcileActive(allowPartial)
    local request = active
    if not request or request.resultAttributionLost then return false end
    local count = outputCount(request.task.outputItemID, request.outputVariantKey)
    if not safe(count) or type(count) ~= "number" then count = nil end
    recordNativeCarried(request, count, allowPartial)
    if count == nil then
        publishRestockCraftProgress(request)
        return false
    end
    recordClassicOutput(request, count)
    -- A complete stream of exact player casts and their carried output can
    -- settle a deterministic batch even when the profession events are missing.
    local casts = request.castSuccesses
    if not request.classicReceipt and not request.castAttributionLost and casts > request.matched and hasFixedYield(request)
        and count - request.evidence.beforeOutput == casts * request.task.yield and activeSession() == request then
        local full = casts == request.batch and not request.nativeInterrupted
        local receipt = request.directReceipt
        local carried = casts < request.batch and receipt and carriedExecutions(request, count, receipt) == casts
        if carried and next(receipt.inputs) then FC.Queue.RecordCraftProgress(request.job, request.task, casts, true) end
        local partial = allowPartial and carried and nativeCraftIdle()
        if full or partial then
            local remaining = casts - request.matched
            request.matched = casts
            request.evidence.confirmedByExactCasts = casts
            FC.Queue.CraftEvent(request.job, request.task, remaining, remaining * request.task.yield)
        end
    end
    recordDirectCarried(request, count, allowPartial)
    recordCreatedProgress(request, count)
    if allowPartial or request.evidence.matchedExecutions == request.batch then
        Execution.SetCraftCostEvidence(request, count)
    end
    if not FC.Queue.Reconcile(request.job, request.task, count, request.outputVariantKey)
        and not reconcileCreatedOutput(request, count, allowPartial) then
        publishRestockCraftProgress(request)
        return false
    end
    confirmCraftStackOrder(request)
    settleCraftTiming(request)
    clearActive()
    local packing = queueReagentPacking(request)
    if request.cooldownTracked then refreshSoon() end
    local continue = request.handoff and request.expectedJob == request.job and request.job.status == "queued"
        and not request.nativeInterrupted and request.generation == generation
    message(L.execReconciled)
    if continue then
        if packing and reagentPacking == packing then
            packing.job, packing.nativeRecipe = request.job, request.recipeSelection
        else
            FC:Emit("NATIVE_CRAFT_SETTLED", request.job, request.recipeSelection)
        end
    end
    if request.kind == "classic" and armedCraftChains[request.job] and request.job.status == "queued"
        and not request.nativeInterrupted and request.generation == generation then
        local job, task = FC.Queue.NextReadyTask(currentProfession(), request.job)
        if job == request.job and task then FC:Emit("CRAFT_CHAIN_READY", job, task) end
    end
    return true
end

local function resumeInterruptedCraft(request)
    if request.outputVariantKey then return false end
    local receipt = request.directReceipt or request.nativeReceipt or request.classicReceipt
    local evidence = request.evidence
    if not (usesModernCrafting(request.kind) or request.classicReceipt) or activeSession() ~= request or not receipt or not receipt.source
        or not receipt.sourceGeneration or request.castAttributionLost or request.resultAttributionLost
        or request.matched ~= 0 or request.castSuccesses ~= 0 or evidence.sawCraftEvent or evidence.carriedProgress
        or not (request.interruptedCastGUID or request.nativeStopped and request.begins > 0)
        or not nativeCraftIdle(request.kind == "classic") then return false end
    local output = activeCount(request.task.outputItemID)
    if not safe(output) or output ~= evidence.beforeOutput
        or carriedExecutions(request, output, receipt, true) ~= 0 then return false end
    evidence.interruptedCastGUID = request.interruptedCastGUID
    return FC.Queue.ResumeInterrupted(request.job, request.task, evidence, L.execInterruptedReady)
end

local function finishInterrupted(request)
    if not resumeInterruptedCraft(request) then return false end
    local guid = request.interruptedCastGUID or request.castGUID
    if guid then rememberPlayerCast(guid) end
    clearActive()
    message(L.execInterruptedReady)
    return true
end

local function stopActive(request, reason, allowPartial)
    if not request or active ~= request then return end
    if allowPartial and Execution.ReconcileActive(true) then return end
    if allowPartial and FC.Queue.ReconcilePartial(request.job, request.task, true) then
        confirmCraftStackOrder(request)
        settleCraftTiming(request)
        clearActive()
        queueReagentPacking(request)
        if request.cooldownTracked then refreshSoon() end
        message(L.execPartial)
        return
    end
    if allowPartial and reason == L.execInterrupted and finishInterrupted(request) then return end
    local finished = clearActive()
    FC.Queue.MarkUncertain(finished.job, finished.task, reason)
    if (allowPartial or FC.Queue.IsClearing(finished.job)) and FC.Queue.ReconcilePartial(finished.job, finished.task) then
        confirmCraftStackOrder(finished)
        queueReagentPacking(finished)
        if finished.cooldownTracked then refreshSoon() end
        message(L.execPartial)
        return
    end
    if FC.Queue.IsClearing(finished.job) then FC.Queue.FinishDeferredInvalidation(finished.job) end
    message(reason)
end

local function settleObservedStop(request)
    if active ~= request or not (request.nativeStopped or request.nativeInterrupted)
        or not nativeCraftIdle(request.kind == "classic") then return end
    local carried = request.evidence.carriedResult
    local output = carried and outputCount(request.task.outputItemID, request.outputVariantKey)
    if carried and carried.executions == request.matched and carried.executions >= request.castSuccesses
        and (request.createdOutput or 0) <= carried.outputCount - request.evidence.beforeOutput
        and (request.nativeInterrupted or request.begins <= carried.executions)
        and safe(output) and carried.outputCount == output then
        stopActive(request, L.execInterrupted, true)
        return true
    end
    if not carried and (request.interruptedCastGUID or request.nativeStopped) and request.begins <= 1 then
        return finishInterrupted(request)
    end
end

local function reconcileObserved(request)
    if not request or active ~= request then return false end
    if Execution.ReconcileActive(request.ending) then return true end
    if request.ending then return settleObservedStop(request) end
    return false
end

local function recheckStoppedCraft(callback)
    later(0, callback)
    later(0.1, callback)
    later(0.5, callback)
end

local function observeTerminal(request)
    if request.ending then return reconcileObserved(request) end
    request.ending = true
    if reconcileObserved(request) then return end
    message(L.execAwaitingCastResult)
    -- Native recasts can clear after the terminal event and first bag update.
    recheckStoppedCraft(function()
        if activeSession() == request then reconcileObserved(request) end
    end)
end

local function observeTradeStop(request, recheck)
    if not request or not usesModernCrafting(request.kind) or activeSession() ~= request or request.nativeStopped then return end
    local recasts = sampleNativeRecasts(request)
    local observed = request.nativeReceipt and request.nativeReceipt.recasts
    local sawCast = request.castGUID or request.castSuccesses > 0 or request.createdOutput or request.evidence.carriedProgress
    if request.begins == 0 and not observed and not sawCast then return end
    if recasts and recasts > 0 or not nativeCraftIdle() then
        request.tradeStopPending = true
        if not recheck then
            local guid = request.castGUID
            recheckStoppedCraft(function()
                if request.tradeStopPending and request.castGUID == guid then observeTradeStop(request, true) end
            end)
        end
        return
    end
    request.nativeStopped, request.tradeStopPending = true, nil
    observeTerminal(request)
end

local function finishSwitch(professionID, sourceCounter)
    if not switching or professionID ~= switching.profession then return false end
    local request = switching
    switching = nil
    request.sourceCounter, request.generation = sourceCounter, generation
    switchedStep = request
    message(L.execSwitched)
    FC:Emit("PROFESSION_SWITCH_READY", request.job, request.task)
    scheduleRecovery()
    return true
end

local function checkSwitch()
    if not switching then return false end
    return finishSwitch(currentProfession())
end

local function requestSwitch(job, task, openingOnly, restockAuthorization)
    if switching then return message(L.execSwitchPending) end
    if changing then return message(L.execSwitchPending) end
    if usesModernCrafting(FC.target) and not nativeCraftIdle(true) then return message(L.execBusy) end
    local request = {profession = tonumber(task.professionId), job = job, task = task,
        restockAuthorization = restockAuthorization}
    switchedStep = nil
    switching = request
    local ok, reason = FC.Clients.SwitchProfession(request.profession)
    if not ok then
        switching = nil
        return message(reason)
    end
    if switching ~= request or checkSwitch() then
        return openingOnly == true, Execution.message, job, "profession_switch", task
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(8, function()
            if switching == request and not checkSwitch() then
                switching = nil
                message(L.execSwitchTimedOut)
            end
        end)
    end
    local _, feedback = message(L.execSwitch:format(task.professionName or L.execRequiredProfession))
    return openingOnly == true, feedback, job, "profession_switch", task
end

local function craftContext(preferredJob, queuedOnly)
    local queue, clients, catalog, inventory = FC.Queue, FC.Clients, FC.Catalog, FC.InventoryAdapter
    if not (queue and clients and catalog and inventory) then return nil, L.execServicesUnavailable end
    if active or essenceAttempt or reagentPacking and (reagentPacking.receipt or reagentPacking.exclusive) then
        return nil, L.execBusy
    end
    local status = inventory.GetStatus()
    if not status.reliable then return nil, status.reason or L.execUnreliable end

    local openID, sourceCounter = currentProfession()
    local blocker = queue.GetBlockingCraft(preferredJob, queuedOnly)
    if blocker then return nil, blocker.status == "in_flight" and L.execBusy or L.execReview end
    local nextTaskFor = queuedOnly and queue.NextReadyTask or queue.NextTask
    local nextJob, nextTask = nextTaskFor(openID, preferredJob)
    if type(InCombatLockdown) == "function" and InCombatLockdown() then return nil, L.execCombat end
    if FC.Logistics and FC.Logistics.IsWorkflowBusy() then return nil, L.workflowBusy end
    return {openID = openID, counter = sourceCounter, job = nextJob, task = nextTask}
end

local function carriedCraftBaseline(task, live, beforeOutput, variantKey)
    if not live.choice then return end
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable or outputCount(task.outputItemID, variantKey) ~= beforeOutput then return end
    local inputs = {}
    for _, reagent in ipairs(live.choice) do
        local itemID, quantity = reagent.itemID, reagent.quantity
        if not safe(itemID) or type(itemID) ~= "number" or itemID <= 0 or itemID % 1 ~= 0
            or itemID == task.outputItemID or not safe(quantity) or type(quantity) ~= "number"
            or quantity < 1 or quantity % 1 ~= 0 then return end
        local input = inputs[itemID]
        if not input then
            local before = activeCount(itemID)
            if not safe(before) or type(before) ~= "number" then return end
            input = {before = before, perCraft = 0}
            inputs[itemID] = input
        end
        input.perCraft = input.perCraft + quantity
    end
    return {inputs = inputs, source = status.source, sourceGeneration = status.sourceGeneration}
end

function Execution.PrepareCraftCostStock(task)
    local ledger = Flux and Flux.AcquisitionCosts
    local inventory = FC.InventoryAdapter
    if not (ledger and ledger.RecordCraftResult and inventory.CaptureCraftCostStock
        and task.outputKind == "item" and not task.kind and task.outputItemID
        and type(task.executions) == "number" and task.executions > 0) then return end
    local ids, perCraft, variants = {[task.outputItemID] = true}, {}, {}
    for _, input in ipairs(task.inputs or {}) do
        local itemID = input.itemID
        if type(itemID) ~= "number" or itemID < 1 or itemID % 1 ~= 0 or itemID == task.outputItemID
            or type(input.quantity) ~= "number" then return end
        local quantity = input.quantity / task.executions
        if quantity < 1 or quantity % 1 ~= 0 then return end
        ids[itemID] = true
        perCraft[itemID] = (perCraft[itemID] or 0) + quantity
        local identity = ledger.GetIdentity(input.itemLink or input.link)
        if not identity or tonumber(identity:match("^item:(%d+)")) ~= itemID then
            variants[itemID] = false
        elseif variants[itemID] ~= false then
            local choices = variants[itemID] or {}
            choices[identity] = (choices[identity] or 0) + quantity
            variants[itemID] = choices
        end
    end
    local counts, status = inventory.CaptureCraftCostStock(ids)
    if not counts then return end
    for _, input in ipairs(task.inputs or {}) do
        local expected = ledger.GetIdentity(input.itemLink or input.link)
        local entry = counts[input.itemID]
        if expected and entry.identity ~= expected then entry.unmatchedInput = true end
    end
    return {ids = ids, counts = counts, perCraft = perCraft, variants = variants,
        source = status.source, generation = status.sourceGeneration}
end

local function recordMixedCraftInputs(inputs, before, after, chosen, casts, expected)
    if not chosen or not before.identity or before.mixed and not before.variants
        or after.mixed and not after.variants then return false end
    local old = before.variants or {[before.identity] = before.quantity}
    local current = after.variants or (after.identity and {[after.identity] = after.quantity}) or {}
    for identity in pairs(current) do if old[identity] == nil then return false end end
    local used = 0
    for identity, quantity in pairs(old) do
        local decrease = quantity - (current[identity] or 0)
        if decrease < 0 or decrease > (chosen[identity] or 0) * casts then return false end
        if decrease > 0 then inputs[identity] = decrease end
        used = used + decrease
    end
    return used == expected
end

function Execution.SetCraftCostEvidence(request, outputCount)
    local stock, evidence = request.costStock, request.evidence
    evidence.costReceipt = nil
    local casts = evidence.matchedExecutions
    if not stock or not evidence.sawCraftEvent or not casts or casts <= 0 or casts > request.batch
        or request.castAttributionLost or request.resultAttributionLost then return end
    local produced = outputCount - evidence.beforeOutput
    if produced <= 0 or produced % 1 ~= 0 or evidence.reportedOutput and evidence.reportedOutput ~= produced then return end
    local after, status = FC.InventoryAdapter.CaptureCraftCostStock(stock.ids)
    if not after or status.source ~= stock.source or status.sourceGeneration ~= stock.generation then return end
    local native = request.costResult
    local outputID = request.task.outputItemID
    local product = after[outputID]
    local outputIdentity
    if native and not native.mixed and native.casts == casts and native.quantity == produced then
        outputIdentity = native.identity
    elseif not stock.counts[outputID].mixed and not product.mixed
        and (not stock.counts[outputID].identity or stock.counts[outputID].identity == product.identity)
        and product.quantity - stock.counts[outputID].quantity == produced then
        outputIdentity = product.identity
    end
    local inputs = next(stock.perCraft) and {} or nil
    local returns = native and not native.invalidReturns and native.casts == casts and native.returns
    for itemID, perCraft in pairs(stock.perCraft) do
        local before, now = stock.counts[itemID], after[itemID]
        local expected = perCraft * casts - (returns and returns[itemID] or 0)
        if expected < 0 or before.quantity - now.quantity ~= expected or native and native.invalidReturns then
            inputs = nil
            break
        elseif before.mixed or now.mixed then
            if not recordMixedCraftInputs(inputs, before, now, stock.variants and stock.variants[itemID], casts, expected) then
                inputs = nil
                break
            end
        elseif before.unmatchedInput or not before.identity or now.identity and now.identity ~= before.identity then
            inputs = nil
            break
        else
            inputs[before.identity] = expected
        end
    end
    evidence.costReceipt = {casts = casts, quantity = produced, identity = outputIdentity, inputs = inputs}
end

local function nativeStockBaseline(task, live, beforeOutput, variantKey)
    local read = FC.Clients.ReadNativeCraftRecasts
    if not read then return end
    local recasts, transaction = read(live.recipeID, live.recipeLevel)
    if recasts ~= 0 or not transaction then return end
    local receipt = carriedCraftBaseline(task, live, beforeOutput, variantKey)
    if not receipt then return end
    receipt.transaction = transaction
    return receipt
end

local function canDispatchQueuedCraft(task, live)
    local clients = FC.Clients
    return live and live.kind == "forever" and not live.recipeLevel and not live.qualityID and not nativeOnlyTasks[task]
        and type(clients.CanDispatchQueuedCraft) == "function"
        and type(clients.DispatchQueuedCraft) == "function"
        and clients.CanDispatchQueuedCraft(live)
end

local function abortDeniedDirectCraft(request)
    local evidence = request.evidence
    if activeSession() ~= request or request.ending or request.nativeInterrupted
        or request.castAttributionLost or request.resultAttributionLost
        or request.begins ~= 0 or request.matched ~= 0 or request.castSuccesses ~= 0
        or evidence.sawCraftEvent or evidence.inventoryRevision ~= FC.InventoryAdapter.GetRevision()
        or evidence.beforeOutput ~= activeCount(request.task.outputItemID) then return false end
    local reason = L.execDirectRetryNative or L.execBlockedByClient
    if not FC.Queue.AbortBeforeSubmission(request.job, request.task, evidence, reason) then return false end
    nativeOnlyTasks[request.task] = true
    clearActive()
    message(reason)
    return true
end

local function submit(task, recipe, live, batch, sourceCounter, accept, queuedJob, fromClick, checkStep, deliveryBatch,
    exactDispatch, packingTarget)
    if reagentPacking and (reagentPacking.receipt or reagentPacking.exclusive) then return message(L.execBusy) end
    local qualityID = live.qualityID
    local rank = qualityID and live.craftingQuality
    local variantKey
    if task.recipeLevel or live.recipeLevel or task.qualityID or qualityID then
        if task.recipeLevel ~= live.recipeLevel or task.qualityID ~= qualityID or task.craftingQuality ~= rank then
            return message(L.execRecipeChanged)
        end
        variantKey = craftVariantKey(task.outputItemID, live.outputLink)
        if not variantKey or (recipe.outputLink and craftVariantKey(task.outputItemID, recipe.outputLink) ~= variantKey) then
            return message(L.execRecipeChanged)
        end
        if qualityID then
            if deliveryBatch or not rank or live.outputVariantKey ~= variantKey or task.outputVariantKey ~= variantKey then
                return message(L.execRecipeChanged)
            end
            batch = 1
        end
    end
    local dispatch = fromClick and canDispatchQueuedCraft(task, live)
    if dispatch and not nativeCraftIdle() then return message(L.execBusy) end
    local requiresExactClassicOutput = live.kind == "classic" and live.outputProfile
        and live.outputProfile.source == "gem-perfection" and live.outputProfile.masteryActive == false
    local classicNeedsReceipt = live.kind == "classic" and (requiresExactClassicOutput or not recipe.legacySpellID or live.uncappedYield
        or live.maxYield and live.maxYield > task.yield)
    if classicNeedsReceipt and not nativeCraftIdle(true) then return message(L.execBusy) end
    local inventory = FC.InventoryAdapter
    local variantStatus = variantKey and inventory.GetStatus()
    local availableOutput, outputReason = outputCount(task.outputItemID, variantKey)
    if availableOutput == nil or variantStatus and not sameVariantSource(variantStatus, inventory.GetStatus()) then
        return message(outputReason or L.execUnreliable)
    end
    if queuedJob then FC:Emit("QUEUED_CRAFT_SELECTED", queuedJob, task, recipe, live) end
    clearNativeHandoff()
    local preparedInventory = inventory.GetRevision()
    local token = {kind = live.kind, generation = generation, recipeName = recipe.name,
        recipeSpellID = live.recipeID or recipe.legacySpellID, recipeLevel = live.recipeLevel, sourceCounter = sourceCounter,
        outputVariantKey = variantKey, qualityID = qualityID, craftingQuality = rank,
        maxYield = live.maxYield or task.yield, uncappedYield = live.uncappedYield,
        requiresExactClassicOutput = requiresExactClassicOutput,
        seen = {}, matched = 0, begins = 0,
        castSuccesses = 0, checkStep = checkStep, deliveryBatch = deliveryBatch, packingTarget = packingTarget,
        cooldownTracked = live.maxExecutions ~= nil
            or recipe.constraints and recipe.constraints.sharedCooldownUnverified == true}
    local acceptFailure
    local function sessionMatches()
        local professionID, counter = currentProfession()
        return generation == token.generation and counter == sourceCounter
            and tonumber(professionID) == tonumber(task.professionId)
    end
    local function begin(nativeBatch)
        if token.job or active or type(nativeBatch) ~= "number" or nativeBatch < 1 or nativeBatch > batch
            or nativeBatch % 1 ~= 0 then return false end
        if token.directDispatch and exactDispatch and nativeBatch ~= batch then
            acceptFailure = L.clients.changedAmount
            return false
        end
        if not sessionMatches() then acceptFailure = L.clients.sessionChanged; return false end
        if token.directDispatch and not nativeCraftIdle() then acceptFailure = L.execBusy; return false end
        local submittedBatch = deliveryBatch
        if submittedBatch and nativeBatch < batch then submittedBatch = craftBatchPrefix(submittedBatch, nativeBatch) end
        local job, acceptedTask, reason = accept(nativeBatch, token.handoff, submittedBatch)
        if not job then acceptFailure = reason; return false end
        token.job, token.task, token.deliveryBatch = job, acceptedTask, submittedBatch
        if not FC.Queue.Begin(job, acceptedTask, {
            batch = nativeBatch, maxYield = token.maxYield, uncappedYield = token.uncappedYield,
            outputVariantKey = variantKey, qualityID = qualityID, craftingQuality = rank,
            deliveryBatch = submittedBatch,
            recipeId = acceptedTask.recipeId,
            professionId = acceptedTask.professionId, sessionGeneration = generation, sourceCounter = sourceCounter,
            dispatch = token.directDispatch and "process" or nil}) then
            return false
        end
        token.batch, token.evidence = nativeBatch, acceptedTask.evidence
        token.packReagents = queuedJob and checkStep and not submittedBatch and token.kind == "forever"
            and not acceptedTask.kind and not (job.goal and job.goal.networkOrderID)
        token.timingScope, token.timingKey = craftTimingKey(acceptedTask)
        token.timingBaseline = acceptedTask.completedExecutions or 0
        if submittedBatch then
            token.deliveryTimingBaselines = {}
            for index, member in ipairs(submittedBatch) do
                token.deliveryTimingBaselines[index] = member.task.completedExecutions or 0
            end
        end
        if nativeBatch > 1 then
            local timing = Execution.GetCraftCastTiming(acceptedTask)
            token.priorCraftSeconds = timing and timing.mean
        end
        -- Direct dispatch can observe changes while saving. A native handoff
        -- has already seen the physical click and must retain its earlier baseline.
        local beforeOutput, countReason = outputCount(acceptedTask.outputItemID, variantKey)
        local inventoryRevision = inventory.GetRevision()
        local clearing = FC.Queue.IsClearing(job)
        local providerChanged = variantStatus and not sameVariantSource(variantStatus, inventory.GetStatus())
        if token.handoff and (beforeOutput ~= availableOutput or providerChanged or not sessionMatches() or clearing) then
            -- Blizzard already handled the physical click. Without a qualified
            -- pre-click count the result must be reviewed instead of replayed.
            acceptFailure = L.execUnproved
            FC.Queue.MarkUncertain(job, acceptedTask, acceptFailure)
            return false
        end
        local directBusy = token.directDispatch and not nativeCraftIdle()
        if clearing or not sessionMatches() or beforeOutput == nil or directBusy then
            acceptFailure = clearing and L.queueCleared
                or beforeOutput == nil and (countReason or L.execUnreliable)
                or directBusy and L.execBusy or L.clients.sessionChanged
            FC.Queue.AbortBeforeSubmission(job, acceptedTask, token.evidence, acceptFailure)
            return false
        end
        token.evidence.beforeOutput = beforeOutput
        token.evidence.outputVariantSource = variantStatus and variantStatus.source or nil
        token.evidence.inventoryRevision = token.handoff and preparedInventory or inventoryRevision
        if not token.handoff then token.costStock = Execution.PrepareCraftCostStock(acceptedTask) end
        if token.directDispatch then
            local receipt = carriedCraftBaseline(acceptedTask, live, beforeOutput)
            if receipt and receipt.source and receipt.sourceGeneration then token.directReceipt = receipt end
            if queuedJob and checkStep and not submittedBatch and FC.Clients.CaptureCraftStackOrder then
                token.craftStackOrder = FC.Clients.CaptureCraftStackOrder(acceptedTask, live, nativeBatch)
            end
        end
        if classicNeedsReceipt then
            local receipt = carriedCraftBaseline(acceptedTask, live, beforeOutput)
            if not receipt or not receipt.source or not receipt.sourceGeneration or not nativeCraftIdle(true) then
                acceptFailure = L.execUnreliable
                FC.Queue.AbortBeforeSubmission(job, acceptedTask, token.evidence, acceptFailure)
                return false
            end
            token.classicReceipt, token.classicName = receipt, recipe.name
        end
        if token.kind == "classic" and FC.UI and FC.UI.GetClassicRequirementContext then
            token.requirementContext = FC.UI.GetClassicRequirementContext(acceptedTask.recipeId)
        end
        token.craftStock = {[tonumber(acceptedTask.outputItemID)] = true}
        for _, input in ipairs(acceptedTask.inputs or {}) do
            local itemID = tonumber(input.itemID)
            if itemID then token.craftStock[itemID] = true end
        end
        pendingCraftStackOrder = nil
        reagentPacking = nil
        active = token
        return true
    end

    local function onNativeEntry(probe, verifyReason)
        if token.kind == "classic" then
            if active == token then token.stationProbe = probe end
            return
        end
        if nativeHandoff ~= token or token.nativeEntry or not sessionMatches() then return end
        if not (C_Timer and C_Timer.After) then return end
        local entry = {begins = 0, results = {}, itemID = task.outputItemID, yield = task.yield,
            outputVariantKey = variantKey, craftingQuality = rank}
        local fresh = live
        local reason
        if qualityID and (probe or verifyReason) then
            fresh, reason = probe, verifyReason
        elseif FC.Clients.RevalidateCraft and live.recipe then
            fresh, reason = FC.Clients.RevalidateCraft(task, live)
        elseif qualityID then
            fresh = nil
        end
        if not fresh then entry.forecastProblem = reason or L.execRecipeChanged end
        if fresh and variantKey and (fresh.recipeLevel ~= token.recipeLevel
            or fresh.qualityID ~= qualityID or fresh.craftingQuality ~= rank
            or craftVariantKey(task.outputItemID, fresh.outputLink) ~= variantKey) then
            entry.forecastProblem, fresh = L.execRecipeChanged, nil
        end
        if fresh then
            entry.live = fresh
            entry.stock = nativeStockBaseline(task, fresh, availableOutput, variantKey)
            entry.costStock = Execution.PrepareCraftCostStock(task)
            if queuedJob and checkStep and not deliveryBatch and FC.Clients.CaptureCraftStackOrder then
                entry.craftStackOrder = FC.Clients.CaptureCraftStackOrder(task, fresh, token.recipeSelection.batch)
            end
        end
        token.nativeEntry = entry
        -- Allow only observations from this native invocation, including when
        -- Blizzard stops before reaching the CreateInternal post-hook.
        C_Timer.After(0, function()
            if token.nativeEntry == entry then token.nativeEntry = nil end
        end)
    end

    local function onNativeAttempt(nativeBatch, mismatch)
        if not token.handoff then return begin(nativeBatch) end
        if nativeHandoff ~= token then return false end
        local entry = token.nativeEntry
        token.nativeEntry, nativeHandoff = nil, nil
        local fresh = entry and entry.live
        local deliveryYieldChanged = token.deliveryBatch and fresh
            and ((fresh.maxYield or task.yield) ~= token.maxYield or fresh.uncappedYield or fresh.singleResult)
        if fresh and not deliveryYieldChanged then
            token.maxYield = fresh.maxYield or task.yield
            token.uncappedYield = fresh.uncappedYield
        end
        if not nativeBatch or not begin(nativeBatch) then
            message(acceptFailure or mismatch or L.execNativeMismatch or L.execUnavailable)
            return false
        end
        if qualityID and (mismatch or not entry) then
            stopActive(token, mismatch or L.execUnproved, false)
            return false
        end
        if entry then
            if entry.forecastProblem or deliveryYieldChanged
                or fresh and (fresh.singleResult or fresh.uncappedYield) and nativeBatch > 1 then
                -- The matching native press has already submitted. Preserve it
                -- for review when its output cannot be attributed safely.
                stopActive(token, entry.forecastProblem or L.execNativeBatchYieldChanged, false)
                return false
            end
            if not entry.mismatch and entry.begins <= nativeBatch then
                token.begins = entry.begins
                token.castGUID = entry.castGUID
                if token.castGUID then captureCastTiming(token, token.castGUID) end
                token.nativeReceipt, token.costStock = entry.stock, entry.costStock
                token.craftStackOrder = entry.craftStackOrder
                if entry.stock and not token.outputVariantKey then
                    FC.Queue.SaveCraftStock(token.job, token.task, entry.stock.source, entry.stock.inputs)
                end
                sampleNativeRecasts(token)
            else
                token.castAttributionLost = true
                token.resultAttributionLost = true
            end
        end
        message(L.execRequested)
        if entry and not token.resultAttributionLost then
            for _, observed in ipairs(entry.results) do
                if active ~= token then break end
                modernResult(observed.result, observed.begins)
            end
        end
        return true
    end

    local ok, started, craftReason, submission, nativeMaximum
    if dispatch then
        token.directDispatch, token.invokingDirect = true, true
        ok, started, craftReason, submission = pcall(FC.Clients.DispatchQueuedCraft, task, live, batch, begin)
        token.invokingDirect = nil
        if token.directDenied then
            if abortDeniedDirectCraft(token) then return false, Execution.message, token.job, "direct_denied" end
            ok, started, craftReason, submission = true, false, L.execBlockedByClient, "attempted"
        end
        if ok and not started and submission == "unsupported" and not token.job then
            token.directDispatch = nil
        end
    end
    if not token.directDispatch then
        ok, started, craftReason, submission, nativeMaximum =
            pcall(FC.Clients.Craft, task, live, batch, onNativeAttempt, onNativeEntry)
    end
    if not ok or not started then
        local failure = acceptFailure or (ok and craftReason) or L.execUnavailable
        if ok and submission == "not_submitted" and active == token
            and FC.Queue.AbortBeforeSubmission(token.job, token.task, token.evidence, failure) then
            clearActive()
        else
            stopActive(token, failure, false)
        end
        if token.job then FC.Queue.DiscardUnsubmittedDirectCraft(token.job) end
        local _, feedback = message(failure)
        local retained = token.job and FC.Queue.GetJob(token.job.id) == token.job and token.job
        return false, feedback, retained or nil
    end
    if submission == "native_click" then
        if deliveryBatch and nativeMaximum < batch then token.deliveryBatch = craftBatchPrefix(deliveryBatch, nativeMaximum) end
        token.recipeSelection = {recipeID = live.recipeID, recipeLevel = live.recipeLevel, professionId = task.professionId,
            qualityID = qualityID, craftingQuality = rank, outputVariantKey = variantKey,
            batch = nativeMaximum, itemID = task.outputItemID, yield = task.yield, name = recipe.name}
        token.expectedJob, token.expectedTask, token.capacityProfile = queuedJob, task, live
        token.handoff, nativeHandoff = true, token
        local text = L.execNativeClick and L.execNativeClick:format(nativeMaximum, recipe.name or tostring(task.recipeId))
            or L.execUnavailable
        message(text)
        return true, text, queuedJob, "native_click"
    end
    token.directSubmitted = token.directDispatch == true
    if active == token and token.directSubmitted and token.directReceipt then
        FC.Queue.SaveCraftStock(token.job, token.task, token.directReceipt.source, token.directReceipt.inputs)
    end
    if active == token and not Execution.ReconcileActive() then
        message(L.execRequested)
    end
    return true, Execution.message or L.execReconciled, token.job, token.directDispatch and "dispatched" or nil
end

local function validateTaskRecipe(job, task)
    local snapshot = FC.Catalog.Snapshot()
    local recipe
    if task.kind == "essence-conversion" then
        recipe = FC.Essences and FC.Essences.Recipe(task.outputItemID, job.characterKey)
        local expected = recipe and recipe.reagents[1]
        local input = task.inputs and task.inputs[1]
        if not expected or recipe.id ~= task.recipeId or not input or #task.inputs ~= 1
            or input.itemID ~= expected.itemID or input.quantity ~= expected.quantity * task.executions then
            return nil, L.essenceUnavailable
        end
    else
        if FC.Catalog.GetRecipeForQueue then recipe = FC.Catalog.GetRecipeForQueue(task.recipeId, snapshot)
        else recipe = snapshot.recipesById[task.recipeId] end
    end
    if not recipe or recipe.learned ~= true or (recipe.characterKey and recipe.characterKey ~= job.characterKey)
        or (recipe.build and tostring(recipe.build) ~= job.build) then
        return nil, L.execNotLearned
    end
    local supersededReason = FC.Queue.SupersededRecipeReason(recipe)
    if supersededReason then return nil, supersededReason, snapshot end
    if task.recipeRevision and recipe.revision and task.recipeRevision ~= recipe.revision then
        return nil, L.execRecipeChanged
    end
    if recipe.professionId ~= task.professionId or recipe.outputItemID ~= task.outputItemID
        or recipe.yield ~= task.yield then
        return nil, L.execRecipeChanged
    end
    return recipe
end

local function validateQueuedStep(job, task)
    if not job or FC.Queue.GetJob(job.id) ~= job then return nil, L.noReadyCraft end
    if job.characterKey ~= FC.state.characterKey or job.build ~= tostring(FC.state.build) then
        return nil, L.execWrongActor
    end
    if job.status == "invalidated" then return nil, job.invalidationReason or L.noReadyCraft end
    if not FC.Queue.CanProcess(job, task) then return nil, L.noReadyCraft end
    return validateTaskRecipe(job, task)
end

local function nativeBatchLimit(task, live)
    local read = FC.Clients.ReadQueuedCraftAvailability
    if read and canDispatchQueuedCraft(task, live) then return read(live) end
end

local function liveBatch(live, wanted, nativeLimit)
    if usesModernCrafting(live and live.kind or FC.target) then wanted = math.min(wanted, 999) end
    if not live then return wanted end
    local count = math.min(wanted, live.maxExecutions or wanted, nativeLimit or wanted)
    if live.info and live.info.canCreateMultiple == false then count = math.min(count, 1) end
    return count
end

local function craftRestockBagReserve()
    local logistics = FC.Logistics
    return logistics and logistics.GetCraftRestockBagReserve and logistics.GetCraftRestockBagReserve() or 0
end

local function fittingCraftBatch(task, live, batch)
    local capacity = FC.Clients.GetCraftBagCapacity
    if not capacity then return batch end
    return capacity(task, live, batch, nil, nil, true)
end

local function includeCraftBatch(step, makeSpace)
    local queue, live = FC.Queue, step.live
    if step.accept or step.essence or step.packingTarget or live and (live.singleResult or live.uncappedYield
        or (live.maxYield or step.task.yield) ~= (step.task.yieldMax or step.task.yield)) then return end

    local shared = not step.deliveryCandidates
    local freesSpace = makeSpace or step.freesRestockSpace
    local capacity = live and FC.Clients.GetCraftBagCapacity
    if freesSpace and (not shared or not capacity) then return end

    local batch = step.deliveryCandidates or queue.GetSharedPrerequisiteBatch(step.job, step.task, canSharePrerequisite)
    if not batch then return end
    local executions = 0
    for _, member in ipairs(batch) do executions = executions + member.casts end
    local limit = liveBatch(live, math.min(executions, step.authorizedBatch or executions, 999), step.nativeLimit)
    if live then
        local clients = FC.Clients
        if live.kind == "classic" and clients.ReadClassicTradeSkillAvailability then
            local available = clients.ReadClassicTradeSkillAvailability(live.index)
            limit = math.min(limit, available or 0)
        end
        if not freesSpace and capacity and limit > batch[1].casts then
            limit = fittingCraftBatch(step.task, live, limit) or 0
        end
    end
    if limit < executions then
        batch = craftBatchPrefix(batch, limit)
        if not batch then return end
    end
    if shared then
        -- A shorter prefix can leave another queue job's materials reserved.
        -- Recheck those holds whenever a job drops out of the batch.
        while batch do
            local carried = carriedCraftBatchLimit(batch, limit)
            if not carried then return end
            if carried == limit then break end
            batch, limit = craftBatchPrefix(batch, carried), carried
        end
        if not batch then return end
    end
    local freeSlots
    if freesSpace then
        local fitting, _, netSlots = capacity(step.task, live, limit, makeSpace, craftRestockBagReserve(), true)
        if not fitting or not netSlots or netSlots < 1 then return end
        if fitting < limit then
            batch, limit = craftBatchPrefix(batch, fitting), fitting
            if not batch then return end
        end
        if makeSpace then freeSlots = netSlots end
    end
    if not craftBatchInputsRemain(batch, limit) then return end
    step.deliveryBatch, step.batch = batch, limit
    if freeSlots then step.freeSlots = freeSlots end
end

local function resolveQueuedStep(job, task, openID, revealLegacy)
    local recipe, blocker, supersededCatalog = validateQueuedStep(job, task)
    if not recipe then return nil, blocker, nil, supersededCatalog end
    local queue = FC.Queue
    if not queue.CanStartDeliveryStage(job, task) then return nil, L.network.flowWaiting, recipe end
    local delivery = queue.GetDeliveryCraftBatch(job, task)
    if delivery then
        local executions = 0
        for _, member in ipairs(delivery) do executions = executions + member.casts end
        local ready, reason = craftBatchInputsRemain(delivery, executions)
        if not ready then return nil, reason or L.execMissingMaterials, recipe end
    end
    local live
    if task.kind == "essence-conversion" then
        if nativeHandoff or not nativeCraftIdle(true) then return nil, L.execBusy end
        local batch, reason = maxExecutionsFromInputs(job, task)
        if not batch then return nil, reason, recipe end
        return {job = job, task = task, recipe = recipe, batch = 1, essence = true}
    elseif tonumber(task.professionId) == openID then
        live, blocker = FC.Clients.Resolve(task, recipe, revealLegacy)
        if not live then return nil, blocker, recipe end
    else
        local cooldown = recipe.constraints and recipe.constraints.cooldownUntil
        local now = cooldown and GetServerTime and GetServerTime()
        if cooldown and (not now or cooldown > now) then return nil, L.clients.cooldown, recipe end
    end
    local batch, inputReason = maxExecutionsFromInputs(job, task, live)
    if not batch then return nil, inputReason, recipe end
    local nativeLimit = nativeBatchLimit(task, live)
    if nativeLimit == 0 then return nil, L.clients.nothingAvailable, recipe end
    batch = liveBatch(live, batch, nativeLimit)
    if batch < 1 then return nil, L.execMissingMaterials, recipe end
    return {job = job, task = task, recipe = recipe, live = live, batch = batch,
        nativeLimit = nativeLimit, deliveryCandidates = delivery}
end

local function queuedCapacityProfile(step)
    if step.live then return step.live end
    local recipe, task = step.recipe, step.task
    local maxYield = recipe.yieldMax or recipe.yield
    local fixed = not task.kind and task.outputKind == "item" and not task.variableYield and not task.skillScaled
        and not task.outputRangeUnknown and not task.unboundedBonus and maxYield == task.yield
    -- The opener can estimate known fixed crafts. Execution rechecks the
    -- native recipe, its yield and live bag capacity after it opens.
    return {kind = fixed and FC.target or nil, maxYield = maxYield, outputLink = recipe.outputLink}
end

local function canFreeBagSpace(step, reserve, wholeBatch)
    local capacity = FC.Clients.GetCraftBagCapacity
    if not capacity or step.essence then return false end
    local batch, _, freeSlots = capacity(step.task, queuedCapacityProfile(step), step.batch, true, reserve, true)
    if not batch or not freeSlots or freeSlots < 1 or wholeBatch and batch ~= step.batch then return false end
    step.batch, step.freeSlots = batch, freeSlots
    return true
end

local function carriedRootStep(job, prerequisite, openID)
    if not FC.Logistics or not job.goal or job.goal.intent ~= "additional" or job.status ~= "queued"
        or job.goal.networkOrderID or FC.Queue.RequiresSeparateCraftPlan(job)
        or (prerequisite.completedExecutions or 0) < 1 or prerequisite.outputItemID == job.rootItemID
        or not FC.Queue.CanReplace(job) or #FC.Queue.GetRequirements(job) > 0 then return end
    local root
    for _, candidate in ipairs(job.tasks) do
        if candidate.recipeId == job.rootRecipeId and candidate.outputItemID == job.rootItemID
            and candidate.status == "pending" then
            if root then return end
            root = candidate
        end
    end
    if not root or tonumber(root.professionId) ~= openID then return end
    local dependsOnPrerequisite
    for _, dependency in ipairs(root.dependencies or {}) do
        if dependency == prerequisite.taskId then dependsOnPrerequisite = true; break end
    end
    local executions = root.remainingExecutions
    if not dependsOnPrerequisite or not executions or executions < 1
        or FC.Queue.OutstandingOutput(job) ~= executions * root.yield then return end
    local recipe = validateTaskRecipe(job, root)
    if not recipe then return end
    local live = FC.Clients.Resolve(root, recipe)
    if not live then return end

    local function preview()
        if not FC.Queue.CanReplace(job) or job.status ~= "queued" or not validateTaskRecipe(job, root) then return end
        local plan, details = FC.Logistics.Preview({recipeId = root.recipeId, directMaximum = executions,
            reagentChoice = root.reagentChoice, bagsOnly = true, autoBuyVendor = false, replaces = job})
        if plan and plan.status == "ready" and #plan.requirements == 0 and #plan.tasks == 1
            and plan.tasks[1].executions == executions then return plan, details end
    end
    local plan = preview()
    if not plan then return end
    return plan.tasks[1], recipe, live, preview
end

function Execution.IsPrerequisiteCraft(job, task)
    if job.rootRecipeId and task.recipeId ~= job.rootRecipeId then return true end
    local orderID = job.goal and job.goal.networkOrderID
    local orders = FC.NetworkOrders
    local order = orderID and orders and orders.Get and orders.Get(orderID)
    return order and order.kind == "craft" and order.status == "requested" and not order.chainStopped
        and (order.parentOrderID ~= nil or order.linkedJobID ~= nil) or nil
end

local function restockProfession(makeSpace)
    local queue, clients, catalog, inventory = FC.Queue, FC.Clients, FC.Catalog, FC.InventoryAdapter
    if not (queue and clients and catalog and inventory) then return end
    if active or switching or changing or essenceAttempt or (InCombatLockdown and InCombatLockdown()) then return end
    if Execution.GetNativeCraftRecipe() then return end
    if catalog.IsForeignSession and catalog.IsForeignSession() then return end
    local modern = usesModernCrafting(FC.target)
    local trade = modern and C_TradeSkillUI
    if trade and trade.IsDataSourceChanging and trade.IsDataSourceChanging() then return end
    local profession = currentProfession()
    local openID = tonumber(profession)
    local function selection(job, task, quantity, freeSlots, processOnOpen, packingTarget)
        return {jobId = job.id, planRevision = job.planRevision, taskId = task.taskId,
            itemID = task.outputItemID, quantity = quantity, outputQuantity = quantity * task.yield,
            professionID = tonumber(task.professionId), professionName = task.professionName or L.execRequiredProfession,
            prerequisite = Execution.IsPrerequisiteCraft(job, task),
            freeSlots = freeSlots, processOnOpen = processOnOpen,
            packingTaskId = packingTarget and packingTarget.taskId},
            task, job
    end
    local context = craftContext(nil, true)
    if context then
        local step = chooseQueuedStep(context, nil, nil, true, nil, makeSpace)
        if step then
            if not step.live and not step.essence and (not modern or restockNativeIdle(true)) then
                local processOnOpen = modern or nil
                if not makeSpace then
                    local single = step.batch
                    includeCraftBatch(step)
                    if step.batch > single then
                        step.batch = fittingCraftBatch(step.task, queuedCapacityProfile(step), step.batch) or single
                    end
                end
                return selection(step.job, step.task, step.batch, step.freeSlots, processOnOpen, step.packingTarget)
            end
        elseif not makeSpace then
            for _, job in ipairs(queue.GetOpenJobs()) do
                if job.status == "uncertain" then
                    local task, root = recoveryProfessionTask(job)
                    if task and inventory.GetStatus().reliable
                        and previewBagRecovery(job, root, queue.OutstandingOutput(job)) then
                        return selection(job, task, task.remainingExecutions)
                    end
                end
            end
        end
    end
end

function Execution.GetRestockProfession(makeSpace)
    local selection = restockProfession(makeSpace)
    return selection
end

function chooseQueuedStep(context, preferredJob, preferredTask, forRestock, revealLegacy, makeSpace)
    if switching then return nil, L.execSwitchPending end
    local openID = tonumber(context.openID)
    local prior = switchedStep
    local matchesSession = prior and prior.generation == generation and prior.profession == openID
        and prior.sourceCounter == context.counter
    local authorization = forRestock and matchesSession and prior.restockAuthorization
    local reserve = craftRestockBagReserve()
    local readFreeSlots = FC.Clients.GetGenericFreeSlots
    local freeSlots = reserve > 0 and not makeSpace and readFreeSlots and readFreeSlots()
    local needsSpace = freeSlots and freeSlots <= reserve
    local job, task = preferredJob or context.job, preferredTask or context.task
    if preferredJob and not preferredTask then
        job, task = FC.Queue.NextReadyDeliveryTask(context.openID, preferredJob)
        job = job or preferredJob
    end
    local logistics = FC.Logistics
    local final = job and task and task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
    local wave, waveTask
    local function resolve(candidateJob, candidateTask, alternate)
        if forRestock and candidateJob
            and (candidateJob.status ~= "queued" or not FC.Queue.CanCraftWithAcquisition(candidateJob)) then
            return nil, L.workflowBusy
        end
        if not makeSpace and logistics and logistics.ShouldAcquireBeforeCraft
            and logistics.ShouldAcquireBeforeCraft(candidateJob, candidateTask) then
            return nil, L.execRestockFirst
        end
        local step, blocker, recipe, supersededCatalog = resolveQueuedStep(candidateJob, candidateTask, openID,
            revealLegacy and not alternate)
        if step and authorization and candidateJob == prior.job and candidateTask == prior.task then
            if candidateJob.planRevision ~= authorization.planRevision or candidateTask.taskId ~= authorization.taskId then
                return nil, L.noReadyCraft
            end
            step.batch = math.min(step.batch, authorization.quantity)
            step.authorizedBatch = authorization.quantity
            step.fromPendingOpen = true
            if authorization.packingTaskId then
                for _, queued in ipairs(candidateJob.tasks) do
                    if queued.taskId == authorization.packingTaskId and queued.status == "pending" then
                        step.packingTarget = queued
                        break
                    end
                end
            end
        end
        if step and makeSpace and not canFreeBagSpace(step, reserve) then
            return nil, L.clients.noCapacity
        end
        if step and not step.essence and not makeSpace and (step.live or forRestock) then
            local batch, reason = fittingCraftBatch(step.task, queuedCapacityProfile(step), step.batch)
            if batch then
                step.batch = batch
            elseif step.live or reason == L.clients.noCapacity then
                return nil, reason or L.clients.noCapacity, step.recipe
            end
        end
        if not forRestock then
            if supersededCatalog and not alternate then
                FC.Queue.InvalidateRecipes(supersededCatalog)
            elseif blocker == L.clients.supersededRank then
                refreshSoon()
            end
        end
        return step, blocker, recipe
    end
    local signedSelection = authorization and not preferredTask and (not preferredJob or prior.job == preferredJob)
        and not FC.Queue.GetBlockingCraft(prior.job)
    if signedSelection then
        -- Opening the profession from Pending binds the displayed recipe.
        -- Wait out live recipe data arriving before looking at other crafts.
        local selected, blocker = resolve(prior.job, prior.task)
        if selected then return selected end
        local loading = blocker == L.clients.waitProfession or blocker == L.clients.selectionLoading
            or blocker == L.clients.nothingAvailable or blocker == L.catalog.recipeUnavailable
            or blocker == L.catalog.schematicLoading or blocker == L.catalog.missingProfession
            or blocker == L.catalog.slotsLoading or blocker == L.catalog.emptyReagents
        if loading and prior.job.planRevision == authorization.planRevision
            and prior.task.taskId == authorization.taskId and FC.Queue.CanProcess(prior.job, prior.task)
            and maxExecutionsFromInputs(prior.job, prior.task) then return nil, blocker end
    end
    local function findReady(excludedTask, prerequisitesOnly, spaceOnly)
        local byTask = {}
        local _, candidate = FC.Queue.NextReadyDeliveryTask(context.openID, preferredJob, function(candidateJob, candidateTask)
            if candidateTask == excludedTask
                or prerequisitesOnly and not Execution.IsPrerequisiteCraft(candidateJob, candidateTask) then return false end
            local step = resolve(candidateJob, candidateTask, true)
            if step and (not spaceOnly or canFreeBagSpace(step, reserve, true)) then
                if spaceOnly then
                    step.freesRestockSpace, step.freeSlots = true, nil
                end
                byTask[candidateTask] = step
                return true
            end
            return false
        end)
        return byTask[candidate]
    end
    local continuation
    if job and task and not final and not makeSpace and not preferredTask and not matchesSession
        and job.status == "queued" and not (job.goal and job.goal.networkOrderID) then
        for _, candidate in ipairs(job.tasks) do
            if candidate.status == "pending" and candidate.recipeId == job.rootRecipeId
                and candidate.outputItemID == job.rootItemID and (candidate.completedExecutions or 0) > 0
                and (candidate.professionId == task.professionId or tonumber(candidate.professionId) == openID)
                and FC.Queue.CanProcess(job, candidate) then
                continuation = resolve(job, candidate, true)
                if continuation then break end
            end
        end
    end
    wave = not makeSpace and not preferredTask and not matchesSession and job and not final
        and logistics and logistics.GetCraftRestockWave
        and logistics.GetCraftRestockWave(job)
    waveTask = wave and wave.readyCraft and wave.task
    local function resolveWave()
        local step = resolve(job, waveTask)
        if step and Execution.IsPrerequisiteCraft(job, waveTask) then
            local extend = logistics.ExtendReadyCraftWave
            local limit = step.batch > wave.stageExecutions and extend and extend(job, wave, step.batch)
            step.batch = math.min(step.batch, limit or wave.stageExecutions)
        end
        return step
    end
    if continuation then
        -- A ready precursor can combine the carried final casts with the next
        -- lot. Only prefer it when the larger final batch fits the same wave.
        if waveTask and waveTask ~= continuation.task then
            for _, stage in ipairs(wave.stages) do
                if stage.needed and next(stage.needed) then break end
                if stage.task == continuation.task and stage.executions > continuation.batch then
                    local precursor = resolveWave()
                    if precursor and precursor.batch >= wave.stageExecutions then return precursor end
                    break
                end
            end
        end
        local capacity = FC.Clients.GetCraftBagCapacity
        if capacity and continuation.batch < continuation.task.remainingExecutions then
            local precursor = resolve(job, task)
            if precursor and not precursor.essence and logistics.CanPrepareLargerCraft
                and task.outputItemID ~= continuation.task.outputItemID
                and task.professionId == continuation.task.professionId then
                local usable = maxExecutionsFromInputs(job, continuation.task, continuation.live)
                if usable and liveBatch(continuation.live, usable, continuation.nativeLimit) > continuation.batch
                    and logistics.CanPrepareLargerCraft(job, task, precursor.batch,
                        continuation.task, continuation.batch + 1) then
                    precursor.packingTarget = continuation.task
                    return precursor
                end
            end
            if precursor and precursor.batch > continuation.batch and not precursor.essence then
                local fitting, _, netSlots = capacity(precursor.task, queuedCapacityProfile(precursor),
                    precursor.batch, true, nil, true)
                -- A larger subcraft can go first when all of it fits and
                -- leaves at least the same number of slots for the final item.
                if fitting == precursor.batch and netSlots and netSlots >= 0 then
                    precursor.freesRestockSpace, precursor.freeSlots = true, nil
                    return precursor
                end
            end
        end
        return continuation
    end
    if needsSpace and not preferredTask and not matchesSession then
        local spaceStep = findReady(nil, nil, true)
        if spaceStep then return spaceStep end
    end
    local preferPrerequisites = forRestock and not preferredJob and not preferredTask and not makeSpace
    local selected
    if matchesSession and not signedSelection and not preferredTask and (not preferredJob or prior.job == preferredJob)
        and not FC.Queue.GetBlockingCraft(prior.job) then
        selected = resolve(prior.job, prior.task)
        if selected and (not preferPrerequisites or Execution.IsPrerequisiteCraft(selected.job, selected.task)) then
            return selected
        end
    end
    if waveTask and not preferredTask and not matchesSession then
        local planned = resolveWave()
        if planned then return planned end
    end
    if preferPrerequisites then
        local prerequisite = findReady(nil, true)
        if prerequisite then return prerequisite end
    end
    if selected then return selected end
    local step, blocker, recipe = resolve(job, task)
    -- A stopped batch can leave enough physical output to supply its parent
    -- without proving another craft. Replace only the remaining local work.
    if not step and not forRestock and not makeSpace and not preferredTask and blocker == L.execMissingMaterials and recipe then
        local root, rootRecipe, live, preview = carriedRootStep(job, task, openID)
        local batch, capacityReason
        if root then
            local maximum = liveBatch(live, root.executions, nativeBatchLimit(root, live))
            if maximum > 0 then batch, capacityReason = fittingCraftBatch(root, live, maximum) end
        end
        if batch then
            return {job = job, task = root, recipe = rootRecipe, live = live, batch = batch,
                accept = function()
                    local plan, details = preview()
                    if not plan then return nil, nil, L.execMissingMaterials end
                    local replacement, reason = FC.Queue.Accept(plan, preview, job)
                    if not replacement then return nil, nil, reason end
                    replacement.projection = details and details.projection
                    return replacement, replacement.tasks[1]
                end}
        end
        blocker = capacityReason or blocker
    end
    if not step and not preferredTask then step = findReady(task) end
    return step, blocker
end

local function queuedBatch(step, preferredTask)
    if step.accept or step.freesRestockSpace or step.packingTarget or not step.live or nativeHandoff or not FC.Logistics then
        return
    end
    local owner = step.job
    local orders = FC.Queue.GetBatchOrders(owner)
    if not orders then return end
    local quantity, included, root = 0, {}
    for _, job in ipairs(orders) do
        quantity = quantity + FC.Queue.OutstandingOutput(job)
        included[job] = true
        for _, task in ipairs(job.tasks) do
            if task.status == "pending" then
                if nativeOnlyTasks[task] then return end
                if job == owner and task.recipeId == owner.rootRecipeId then root = task end
            end
        end
    end
    if not root or not validateTaskRecipe(owner, root) then return end

    local function preview()
        return FC.Logistics.Preview({
            recipeId = root.recipeId, quantity = quantity, destination = owner.goal.destination,
            choices = owner.goal.sourceChoices, reagentChoice = root.reagentChoice,
            batchOrders = included, bagsOnly = true, autoBuyVendor = false,
        })
    end
    local plan, details = preview()
    if not FC.Queue.MatchesBatchPlan(plan, orders) then return end

    -- The plan is ordered with producers first. Resolve a dependency-free
    -- task in the open profession and retain its original queue reference.
    for _, planned in ipairs(plan.tasks) do
        if #planned.dependencies == 0 and planned.professionId == step.task.professionId then
            for _, job in ipairs(orders) do
                for _, task in ipairs(job.tasks) do
                    if task.status == "pending" and FC.Queue.SameCraft(task, planned) then
                        local recipe = validateQueuedStep(job, task)
                        local live = recipe and FC.Clients.Resolve(planned, recipe)
                        local count = live and liveBatch(live, planned.executions, nativeBatchLimit(task, live))
                        if count and count > 0 then count = fittingCraftBatch(planned, live, count) end
                        if count and count > 0 then
                            if preferredTask and not FC.Queue.SameCraft(preferredTask, planned) then return end
                            return {job = job, task = task, batch = count, live = live, plan = plan,
                                plannedTaskId = planned.taskId, details = details, orders = orders, preview = preview}
                        end
                    end
                end
            end
        end
    end
end

function Execution.GetReadyRestockCraft(job, reprepareNative, makeSpace)
    if Execution.GetNativeCraftRecipe() then
        local request = nativeHandoff
        local exactJob, exactTask = request.expectedJob, request.expectedTask
        if not reprepareNative or request.nativeEntry or not exactJob or not exactTask
            or job and job ~= exactJob then return end
        local context = craftContext(exactJob)
        local step = context and chooseQueuedStep(context, exactJob, exactTask, true, nil, makeSpace)
        if step and step.live and restockNativeIdle() then
            -- Reoffer the armed task when its native controls are unavailable.
            -- The next press can prepare the same task without submitting a craft.
            local batch = request.deliveryBatch and request.recipeSelection.batch or step.batch
            return exactTask, batch, exactJob, false, true, step.freeSlots
        end
        return
    end
    local context = craftContext(job, true)
    if not context then return end
    local step = chooseQueuedStep(context, job, nil, true, nil, makeSpace)
    if step and step.essence then return step.task, 1, step.job end
    if not step or not step.live then return end
    includeCraftBatch(step, makeSpace)
    if not makeSpace and not step.deliveryBatch and not step.fromPendingOpen then step = queuedBatch(step) or step end
    local direct = canDispatchQueuedCraft(step.task, step.live) == true
    if direct and not restockNativeIdle() then return end
    return step.task, step.batch, step.job, direct, nil, step.freeSlots
end

local function reconcileEssence()
    local attempt = essenceAttempt
    if not attempt or not FC.InventoryAdapter.GetStatus().reliable then return false end
    local job, task, route = attempt.job, attempt.task, attempt.route
    local currentInput, currentOutput = activeCount(route.input), activeCount(route.output)
    if not safe(currentInput) or type(currentInput) ~= "number" or not safe(currentOutput) or type(currentOutput) ~= "number"
        or currentInput ~= attempt.beforeInput - route.count or currentOutput ~= attempt.beforeOutput + route.yield then
        return false
    end
    essenceAttempt = nil
    FC.Queue.CraftEvent(job, task, 1, route.yield)
    local done = FC.Queue.Reconcile(job, task, currentOutput)
    if done then message(L.execReconciled) end
    return done
end

function Execution.GetQueuedEssence(job, task, forRestock)
    local context = craftContext(job, true)
    local step = context and chooseQueuedStep(context, job, task, forRestock)
    if step and step.essence then return step end
end

function Execution.PrepareEssenceClick(step)
    if not step or not step.essence or essenceAttempt then return message(L.noReadyCraft) end
    local job, task = step.job, step.task
    local route = FC.Essences.FromOutput(task.outputItemID)
    if not route then return message(L.essenceUnavailable) end
    if not FC.Essences.CanUse() then return message(L.essenceCloseInteraction) end
    local beforeInput, beforeOutput = activeCount(route.input), activeCount(route.output)
    if not safe(beforeInput) or type(beforeInput) ~= "number" or beforeInput < route.count
        or not safe(beforeOutput) or type(beforeOutput) ~= "number" then return message(L.execMissingMaterials) end
    local bag, slot, waiting = FC.Essences.FindCarriedSlot(route.input)
    if bag == nil then return message(waiting and L.essenceNotReady or L.execMissingMaterials) end
    local used
    -- PreClick selects the verified slot. PostClick records the attempt and
    -- watches for the exact inputs and outputs after Blizzard uses the item.
    return ("%d %d"):format(bag, slot), function()
        if used then return end
        used = true
        local attempt = {job = job, task = task, route = route, beforeInput = beforeInput, beforeOutput = beforeOutput}
        essenceAttempt = attempt
        if not FC.Queue.Begin(job, task, {batch = 1, maxYield = route.yield, beforeOutput = beforeOutput,
            recipeId = task.recipeId}) then
            essenceAttempt = nil
            return message(L.noReadyCraft)
        end
        if reconcileEssence() then return end
        message(L.execAwaitingCastResult)
        later(4, function()
            if essenceAttempt ~= attempt or reconcileEssence() then return end
            essenceAttempt = nil
            FC.Queue.MarkUncertain(job, task, L.essenceUnconfirmed)
            message(L.essenceUnconfirmed)
        end)
    end
end

local function submitQueuedStep(step, sourceCounter, fromClick, makeSpace, expectedBatch)
    local job, task = step.job, step.task
    if expectedBatch and step.batch ~= expectedBatch then return message(L.offerChanged) end
    if not step.fromPendingOpen then switchedStep = nil end
    if step.essence then return message(L.essenceUseClick) end
    local function accept(nativeBatch, nativeHandoffSubmitted, submittedBatch)
        -- The native form counts all carried units. Recheck the queue's
        -- usable share after it has finished preparing the exact batch.
        -- Blizzard's native callback runs after the craft click. An explicit
        -- make-space action still has to deliver the space it promises.
        local capacity = FC.Clients.GetCraftBagCapacity
        if capacity and makeSpace and not nativeHandoffSubmitted then
            local fitting, capacityReason, freeSlots = capacity(
                task, step.live, nativeBatch, true, craftRestockBagReserve(), true)
            if fitting ~= nativeBatch or not freeSlots or freeSlots < 1 then
                return nil, nil, capacityReason or L.clients.noCapacity
            end
        end
        if step.accept then return step.accept(nativeBatch) end
        if submittedBatch then
            local ready, reason = craftBatchInputsRemain(submittedBatch, nativeBatch)
            if ready then return job, task end
            return nil, nil, reason or L.execMissingMaterials
        end
        if not FC.Queue.CanPrepareCraft(job, task) or not FC.Queue.CanStartDeliveryStage(job, task) then
            return nil, nil, L.noReadyCraft
        end
        local available, reason = maxExecutionsFromInputs(job, task)
        if not available or available < nativeBatch then
            return nil, nil, reason or L.execMissingMaterials
        end
        return job, task
    end
    local ok, feedback, accepted, phase = submit(task, step.recipe, step.live, step.batch, sourceCounter,
        accept, job, fromClick, not step.accept, step.deliveryBatch, expectedBatch ~= nil, step.packingTarget)
    if phase == "dispatched" then switchedStep = nil end
    return ok, feedback, accepted, phase
end

local function processQueuedCraft(preferredJob, preferredTask, fromClick, forRestock, makeSpace, expectedBatch)
    local context, problem = craftContext(preferredJob, true)
    if not context then return message(problem) end
    finishSwitch(tonumber(context.openID), context.counter)
    local step, blocker
    if expectedBatch and preferredTask then
        step, blocker = chooseQueuedStep(context, preferredJob, nil, forRestock, fromClick, makeSpace)
        if step and (step.job ~= preferredJob or step.task ~= preferredTask) then step = nil end
    end
    if not step then
        step, blocker = chooseQueuedStep(context, preferredJob, preferredTask, forRestock, fromClick, makeSpace)
    end
    if not step then return message(blocker) end
    includeCraftBatch(step, makeSpace)
    local batch = not makeSpace and not step.deliveryBatch and not step.fromPendingOpen and queuedBatch(step, preferredTask)
    local combined
    if batch then
        if expectedBatch and batch.batch ~= expectedBatch then return message(L.offerChanged) end
        local reason
        combined, reason = FC.Queue.AcceptBatch(batch.plan, batch.preview, batch.orders)
        if not combined then return message(reason) end
        combined.projection = batch.details and batch.details.projection
        step = nil
        for _, task in ipairs(combined.tasks) do
            if task.taskId == batch.plannedTaskId then
                step, blocker = chooseQueuedStep(context, combined, task)
                break
            end
        end
        if not step then
            local _, feedback = message(blocker or L.noReadyCraft)
            return false, feedback, combined
        end
    end
    if not step.live and not step.essence then return requestSwitch(step.job, step.task) end
    local ok, feedback, accepted, phase = submitQueuedStep(step, context.counter, fromClick, makeSpace, expectedBatch)
    return ok, feedback, accepted or combined, phase
end

function Execution.OpenRestockProfession(selection, processOnOpen)
    if type(selection) ~= "table" then return false, L.noReadyCraft end
    local makeSpace = selection.freeSlots ~= nil
    local current, task, job = restockProfession(makeSpace)
    if not current or current.jobId ~= selection.jobId or current.taskId ~= selection.taskId
        or current.planRevision ~= selection.planRevision or current.itemID ~= selection.itemID
        or current.quantity ~= selection.quantity or current.outputQuantity ~= selection.outputQuantity
        or current.professionID ~= selection.professionID or current.freeSlots ~= selection.freeSlots then
        return false, L.noReadyCraft
    end
    local authorization = processOnOpen == true and selection.processOnOpen == true and current.processOnOpen and current
    local opened, feedback, owner, phase, openedTask = requestSwitch(job, task, true, authorization or nil)
    -- A later profession publication preserves the task for a new click.
    -- Only the current click may submit or prepare the selected batch.
    if not opened or not authorization or switching or not switchedStep
        or switchedStep.restockAuthorization ~= authorization then
        return opened, feedback, owner, phase, openedTask
    end
    if job.planRevision ~= current.planRevision or task.taskId ~= current.taskId then return message(L.noReadyCraft) end
    if FC.Enchanting and FC.Enchanting.IsApplying() then return message(L.enchanting.working) end
    local context, problem = craftContext(job)
    if not context then return message(problem) end
    if tonumber(context.openID) ~= current.professionID or context.counter ~= switchedStep.sourceCounter then
        return message(L.clients.sessionChanged)
    end
    local step, blocker = chooseQueuedStep(context, job, task, true, nil, makeSpace)
    if not step or not step.live or not step.fromPendingOpen then return message(blocker or L.noReadyCraft) end
    includeCraftBatch(step, makeSpace)
    return submitQueuedStep(step, context.counter, true, makeSpace, canDispatchQueuedCraft(task, step.live)
        and current.quantity or nil)
end

function Execution.ProcessNext(preferredJob, preferredTask, forRestock, makeSpace)
    return processQueuedCraft(preferredJob, preferredTask, nil, forRestock, makeSpace)
end

function Execution.ProcessClick(preferredJob, preferredTask, forRestock, makeSpace, expectedBatch)
    if FC.Enchanting and FC.Enchanting.IsApplying() then return message(L.enchanting.working) end
    local request = active
    if request and request.ending and (not preferredJob or preferredJob == request.job)
        and (not preferredTask or preferredTask == request.task) then
        if not reconcileObserved(request) then return message(L.execAwaitingCastResult) end
        -- A press for a just-completed order must not run a different order.
        preferredJob = request.job
    end
    if FC.target == "forever" and FC.Queue then
        checkSwitch()
        local profession = currentProfession()
        if not makeSpace and (preferredJob or not FC.Queue.NextReadyTask(profession)) then
            local job, task = FC.Queue.NextTask(profession, preferredJob)
            if task and task.status == "uncertain"
                and (not preferredTask or preferredTask == task) and Execution.CanReplanFromBags(job) then
                local replacement, feedback = recoverFromBags(job)
                if not replacement then return message(feedback) end
                local ok, result, accepted, phase, exactTask = processQueuedCraft(replacement, nil, true, forRestock)
                return ok, result, accepted or replacement, phase, exactTask
            end
        end
    end
    return processQueuedCraft(preferredJob, preferredTask, true, forRestock, makeSpace, expectedBatch)
end

local function selectedCraftRecipe(recipeID, context)
    local catalog = FC.Catalog.Snapshot()
    local recipe = catalog.recipesById[recipeID]
    if not recipe or recipe.learned ~= true or recipe.characterKey ~= FC.state.characterKey
        or (recipe.build and tostring(recipe.build) ~= tostring(FC.state.build)) then
        return nil, L.execNotLearned
    end
    if not context.openID or tonumber(context.openID) ~= tonumber(recipe.professionId) then
        return nil, L.clients.waitProfession
    end
    return recipe, catalog
end

function Execution.QueueAllSelected(recipeID, choice, keepNativeRemainder, useAccountPriority, options)
    if active or essenceAttempt then return nil, L.execBusy end
    if switching then return nil, L.execSwitchPending end
    if not FC.Logistics or not FC.Planner then return nil, L.execServicesUnavailable end
    local inventory = FC.InventoryAdapter.GetStatus()
    if not inventory.reliable then return nil, inventory.reason or L.execUnreliable end
    local recipe, catalog = selectedCraftRecipe(recipeID, {openID = currentProfession()})
    if not recipe then return nil, catalog end
    local function preview(maximum, exactChoice)
        local snapshot = FC.Catalog.Snapshot()
        if not snapshot.recipesById[recipeID] or snapshot.recipesById[recipeID].revision ~= recipe.revision then
            return nil, L.execRecipeChanged
        end
        local bonusPolicy = options and options.bonusPolicy
        local direct, directDetails = FC.Logistics.Preview({recipeId = recipeID, directMaximum = maximum, reagentChoice = exactChoice,
            bagsOnly = true, autoBuyVendor = false, bonusPolicy = bonusPolicy}, snapshot)
        if not FC.Logistics.PreviewAvailableCrafts or direct and direct.summary.executions == maximum then
            return direct, directDetails
        end
        local chain, chainDetails = FC.Logistics.PreviewAvailableCrafts(recipeID, maximum, exactChoice, snapshot)
        if chain and (not direct or chain.summary.executions > direct.summary.executions) then
            for _, task in ipairs(chain.tasks) do
                if task.recipeId ~= recipeID then
                    if bonusPolicy == "minimum" then chain.goal.bonusPolicy = bonusPolicy end
                    return chain, chainDetails
                end
            end
        end
        if direct then return direct, directDetails end
        return nil, type(chainDetails) == "string" and chainDetails or directDetails
    end
    local maximum, exactChoice = 999, choice
    local plan, detail = preview(maximum, exactChoice)
    if not plan then return nil, detail end
    if plan.status ~= "ready" or #plan.requirements > 0 then return nil, plan.blocker or L.execMissingMaterials end
    -- A direct order can be checked on the open profession. Its native form
    -- cannot qualify a final recipe whose prerequisite is still unmade.
    if #plan.tasks == 1 then
        local task = plan.tasks[1]
        local live, blocker = FC.Clients.Resolve(task, recipe)
        if not live then return nil, blocker or L.execUnavailable end
        local nativeMaximum = math.min(task.executions, live.maxExecutions or task.executions)
        if not keepNativeRemainder and live.info and live.info.canCreateMultiple == false then
            nativeMaximum = math.min(nativeMaximum, 1)
        end
        if nativeMaximum < 1 then return nil, L.execMissingMaterials end
        if nativeMaximum < task.executions then
            maximum, exactChoice = nativeMaximum, task.reagentChoice
            plan, detail = preview(maximum, exactChoice)
            if not plan then return nil, detail end
        end
    end
    if useAccountPriority and FC.NetworkCrafting and FC.NetworkCrafting.QueueOnPreferredCrafter then
        local order, reason, attempted = FC.NetworkCrafting.QueueOnPreferredCrafter(recipe, plan.summary.requested, options)
        if attempted then return nil, reason, detail, order end
    end
    local job, reason = FC.Queue.Accept(plan, function() return preview(maximum, exactChoice) end)
    return job, reason, detail
end

function Execution.CreateSelected(recipeID, quantity, choice, sourceChoices, fromClick, options)
    if not FC.Logistics then return message(L.execServicesUnavailable) end
    if type(quantity) ~= "number" or quantity < 1 or quantity % 1 ~= 0 then return message(L.quantityError) end
    local recipe, catalog = selectedCraftRecipe(recipeID, {openID = currentProfession()})
    if not recipe then return message(catalog) end
    if type(choice) ~= "table" or not choice.reagents then choice = nil end
    if not recipe.yield or recipe.yield < 1 then return message(L.yieldUnknown) end
    local executions = math.ceil(quantity / recipe.yield)
    local requestedCasts, bonusPolicy = options and options.requestedCasts, options and options.bonusPolicy

    local function preview()
        local snapshot = FC.Catalog.Snapshot()
        local current = snapshot.recipesById[recipeID]
        if not current or current.revision ~= recipe.revision then return nil, L.execRecipeChanged end
        if requestedCasts == nil and (not sourceChoices or not next(sourceChoices)) then
            local carried, details = FC.Logistics.Preview({recipeId = recipeID, directMaximum = executions,
                reagentChoice = choice, bagsOnly = true, autoBuyVendor = false, bonusPolicy = bonusPolicy}, snapshot)
            if carried and carried.summary.executions == executions then
                if carried.summary.requested == quantity then return carried, details end
                return FC.Logistics.Preview({recipeId = recipeID, quantity = quantity,
                    reagentChoice = carried.tasks[1].reagentChoice, bagsOnly = true, autoBuyVendor = false,
                    bonusPolicy = bonusPolicy}, snapshot)
            end
            local chain, chainDetails = FC.Logistics.Preview({recipeId = recipeID, quantity = quantity,
                reagentChoice = choice, bagsOnly = true, autoBuyVendor = false, bonusPolicy = bonusPolicy}, snapshot)
            if chain and chain.status == "ready" and #chain.requirements == 0 and chain.summary.additionalCash == 0 then
                return chain, chainDetails
            end
        end
        local plan, details = FC.Logistics.Preview({recipeId = recipeID, quantity = quantity, requestedCasts = requestedCasts,
            bonusPolicy = bonusPolicy, reagentChoice = choice, choices = sourceChoices, deferRecipeRequirements = true}, snapshot)
        if plan and plan.goal then plan.goal.createOnQueue = true end
        return plan, details
    end

    local plan, details = preview()
    if not plan or plan.status == "blocked" then return message(plan and plan.blocker or details) end
    local job, reason = FC.Queue.Accept(plan, preview)
    if not job then return message(reason) end
    job.projection = details and details.projection
    if fromClick and #job.tasks > 1 then armedCraftChains[job] = true end
    local readyJob, task = FC.Queue.NextTask(currentProfession(), job)
    if readyJob ~= job or not task then
        local _, feedback = message(L.queueAccepted:format(job.id))
        return true, feedback, job
    end
    local process = fromClick and Execution.ProcessClick or Execution.ProcessNext
    local _, feedback, accepted, phase = process(job)
    return true, feedback, accepted or job, phase
end

function Execution.CraftSelected(recipeID, all, choice, maximum, fromClick, options)
    local classicNativeDetails = options and options.classicNativeDetails == true
    if classicNativeDetails and (type(maximum) ~= "number" or maximum < 1 or maximum > 999 or maximum % 1 ~= 0) then
        return message(L.clients.classicUnavailable)
    end
    if not classicNativeDetails and options and options.requestedCasts ~= nil and FC.Logistics then
        local casts = options.requestedCasts
        if type(casts) ~= "number" or casts < 1 or casts > 9999 or casts % 1 ~= 0 then return message(L.quantityError) end
        local recipe, reason = selectedCraftRecipe(recipeID, {openID = currentProfession()})
        if not recipe then return message(reason) end
        if not recipe.yield or recipe.yield < 1 then return message(L.yieldUnknown) end
        return Execution.CreateSelected(recipeID, casts * recipe.yield, choice, options.sourceChoices, fromClick, options)
    end
    if not classicNativeDetails and all and FC.Logistics and (FC.Logistics.PreviewAvailableCrafts
        or FC.Clients and FC.Clients.UsesNativeCraftHandoff and FC.Clients.UsesNativeCraftHandoff()) then
        local job, reason, details = Execution.QueueAllSelected(recipeID, choice, true, nil, options)
        if not job then return message(reason) end
        job.projection = details and details.projection
        if fromClick and #job.tasks > 1 then armedCraftChains[job] = true end
        local process = fromClick and Execution.ProcessClick or Execution.ProcessNext
        local _, feedback, accepted, phase = process(job)
        return true, feedback, accepted or job, phase
    end
    local context, problem = craftContext()
    if not context then return message(problem) end
    if not FC.Planner then return message(L.execServicesUnavailable) end
    if switching then return message(L.execSwitchPending) end
    local recipe, catalog = selectedCraftRecipe(recipeID, context)
    if not recipe then return message(catalog) end
    if classicNativeDetails and (not recipe.legacy or recipe.legacyCraft or recipe.outputKind ~= "item") then
        return message(L.execUnavailable)
    end
    if type(choice) ~= "table" or not choice.reagents then choice = nil end

    local function preview(maximum, snapshot, requested)
        local counts, reason = FC.InventoryAdapter.Snapshot(FC.Planner.DirectReagentItems(recipe))
        if not counts then return nil, reason or L.execUnreliable end
        local now = GetServerTime and GetServerTime() or type(time) == "function" and time() or nil
        local plan, blocker = FC.Planner.PreviewDirect({catalog = snapshot, rootRecipeId = recipeID,
            characterKey = FC.state.characterKey, now = now, inventory = FC.Queue.AvailableInventory(counts),
            revisions = {inventory = FC.InventoryAdapter.GetRevision() .. "/" .. FC.Queue.GetRevision()}},
            maximum, requested)
        if plan and classicNativeDetails then
            plan.goal.requestedCasts = plan.tasks[1].executions
            plan.goal.bonusPolicy = options.bonusPolicy == "minimum" and "minimum" or nil
        end
        return plan, blocker
    end

    local limit = classicNativeDetails and maximum or all and 999 or maximum or 1
    local plan, reason = preview(limit, catalog, choice)
    if not plan then return message(reason) end
    local task = plan.tasks[1]
    local live, blocker = FC.Clients.Resolve(task, recipe)
    if not live then return message(blocker or L.execUnavailable) end
    if classicNativeDetails and live.kind ~= "classic" then return message(L.execUnavailable) end
    return submit(task, recipe, live, task.executions, context.counter, function(nativeBatch)
        local function exactPreview()
            local snapshot = FC.Catalog.Snapshot()
            local current = snapshot.recipesById[recipeID]
            if not current or current.revision ~= recipe.revision then return nil, L.execRecipeChanged end
            -- Native Details starts one native batch. Workbench plans can retain a remainder.
            local exact, why = preview(classicNativeDetails and nativeBatch or task.executions, snapshot, task.reagentChoice)
            if not exact then return nil, why end
            if exact.tasks[1].executions < nativeBatch then return nil, L.execMissingMaterials end
            return exact
        end
        local exact, why = exactPreview()
        if not exact then return nil, nil, why end
        local job, rejected = FC.Queue.Accept(exact, exactPreview)
        if not job then return nil, nil, rejected end
        return job, job.tasks[1]
    end)
end

function Execution.ProcessTask(job, task)
    return Execution.ProcessNext(job, task)
end

local function retryableBlockedCraft(job)
    if active or switching or nativeHandoff then return nil, L.execBusy end
    local task = FC.Queue.GetRetryableBlockedCraft(job)
    if not task or task.recipeLevel or task.qualityID then return nil, L.execNothingToReview end
    local recipe, reason = validateTaskRecipe(job, task)
    if not recipe then return nil, reason end
    if recipe.completeness ~= "complete" or task.recipeRevision == nil or recipe.revision ~= task.recipeRevision then
        return nil, L.execRecipeChanged
    end
    return task
end

function Execution.CanRetryBlockedCraft(job)
    return retryableBlockedCraft(job) ~= nil
end

function Execution.RetryBlockedCraft(job)
    local task, reason = retryableBlockedCraft(job)
    if not task then return message(reason) end
    if FC.Logistics and FC.Logistics.IsWorkflowBusy() then return message(L.workflowBusy) end
    local inventory = FC.InventoryAdapter
    local status = inventory.GetStatus()
    local changed = L.execBlockedRetryChanged or L.execUnproved
    if not status.reliable then return message(status.reason or changed) end

    local evidence, revision = task.evidence, inventory.GetRevision()
    local output = activeCount(task.outputItemID)
    local available = maxExecutionsFromInputs(job, task)
    if output ~= evidence.beforeOutput or not available or available < evidence.batch
        or revision ~= inventory.GetRevision() or not inventory.GetStatus().reliable then return message(changed) end
    if retryableBlockedCraft(job) ~= task or not FC.Queue.RetryBlockedCraft(job, task, evidence) then
        return message(L.execNothingToReview)
    end
    local _, feedback = message(L.execBlockedRetryReady or L.ready)
    return true, feedback
end

local function matchesYieldReviewRecipe(recipe, job, task)
    return recipe and recipe.id == task.recipeId and recipe.learned == true and recipe.completeness == "complete"
        and recipe.outputKind == "item" and recipe.outputItemID == task.outputItemID
        and recipe.professionId == task.professionId and recipe.characterKey == job.characterKey
        and tostring(recipe.build) == job.build and not FC.Queue.SupersededRecipeReason(recipe)
end

local function positiveWholeNumber(value)
    return safe(value) and type(value) == "number" and value >= 1 and value < math.huge and value % 1 == 0
end

local function perCastInputs(rows, executions, slots)
    if type(rows) ~= "table" or not positiveWholeNumber(executions) then return end
    local quantities = {}
    for _, row in ipairs(rows) do
        if type(row) ~= "table" or not positiveWholeNumber(row.itemID) or not positiveWholeNumber(row.quantity)
            or row.quantity % executions ~= 0 then return end
        local position = row.slotIndex
        local quantity = row.quantity / executions
        if slots then
            if not positiveWholeNumber(position) or quantities[position] then return end
            quantities[position] = {itemID = row.itemID, quantity = quantity}
        else
            quantities[row.itemID] = {itemID = row.itemID,
                quantity = quantity + (quantities[row.itemID] and quantities[row.itemID].quantity or 0)}
        end
    end
    return quantities
end

local function samePerCastInputs(expected, observed)
    if not expected or not observed then return false end
    for key, row in pairs(expected) do
        local actual = observed[key]
        if not actual or row.itemID ~= actual.itemID or row.quantity ~= actual.quantity then return false end
    end
    for key in pairs(observed) do
        if not expected[key] then return false end
    end
    return true
end

local function matchesStoredYieldInputs(task, recipe)
    local choices = recipe.reagentChoices
    if type(choices) ~= "table" or #choices == 0 then
        return not task.reagentChoice and samePerCastInputs(perCastInputs(task.inputs, task.executions),
            perCastInputs(recipe.reagents, 1))
    end
    local accepted = type(task.reagentChoice) == "table" and perCastInputs(task.reagentChoice.reagents, 1, true)
    if not samePerCastInputs(accepted, perCastInputs(task.inputs, task.executions, true)) then return false end
    for _, choice in ipairs(choices) do
        if type(choice) == "table" and samePerCastInputs(accepted, perCastInputs(choice.reagents, 1, true)) then
            return true
        end
    end
    return false
end

local function verifyYieldChange(task, recipe, openID)
    if openID == task.professionId then
        local proposed = {}
        for key, value in pairs(task) do proposed[key] = value end
        proposed.yield = recipe.yield
        return FC.Clients.Resolve(proposed, recipe)
    end
    local output = FC.CraftOutput
    local profile = output and output.GetGuaranteedMasteryOutput and output.GetGuaranteedMasteryOutput(recipe)
    if not profile or profile.outputMin ~= recipe.yield then return nil, L.clients.waitProfession end
    if not matchesStoredYieldInputs(task, recipe) then return nil, L.clients.staleReagents end
    return true
end

function Execution.GetYieldReview(job)
    local queue, logistics = FC.Queue, FC.Logistics
    local unavailable = L.reviewYieldUnavailable or L.execRecipeChanged
    if not queue.GetYieldReplacementRequest or not logistics or not logistics.Preview then return nil, unavailable end
    if Execution.IsBusy() or changing or nativeHandoff or (InCombatLockdown and InCombatLockdown())
        or logistics.IsWorkflowBusy and logistics.IsWorkflowBusy() or not nativeCraftIdle(true) then
        return nil, L.execBusy
    end
    if FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession() then return nil, unavailable end
    local request, reason = queue.GetYieldReplacementRequest(job)
    if not request then return nil, reason or unavailable end

    local catalog = FC.Catalog.Snapshot()
    local aliasRecipes = {}
    local function reviewRecipe(task)
        if not FC.Catalog.GetRecipeForQueue then return catalog.recipesById[task.recipeId] end
        local recipe, linked = FC.Catalog.GetRecipeForQueue(task.recipeId, catalog)
        if linked and matchesYieldReviewRecipe(recipe, job, task) then aliasRecipes[task.recipeId] = recipe end
        return recipe, linked
    end
    local root, rootAlias = reviewRecipe(request.root)
    if not matchesYieldReviewRecipe(root, job, request.root) or not positiveWholeNumber(root.yield) then
        return nil, unavailable
    end
    local openID, changes = currentProfession(), {}
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "pending" and not task.kind and task.outputKind == "item" then
            local recipe, alias = reviewRecipe(task)
            if matchesYieldReviewRecipe(recipe, job, task)
                and positiveWholeNumber(task.yield) and positiveWholeNumber(recipe.yield)
                and task.yield ~= recipe.yield then
                local verified, blocker = verifyYieldChange(task, recipe, openID)
                if not verified then return nil, blocker or unavailable end
                changes[#changes + 1] = {task = task, previousYield = task.yield, currentYield = recipe.yield, alias = alias}
            end
        end
    end
    if #changes == 0 then return nil, unavailable end
    local primary = changes[1]
    for _, change in ipairs(changes) do
        if change.task == request.root then primary = change; break end
    end
    return {job = job, request = request, changes = changes, rootYield = root.yield, rootAlias = rootAlias,
        task = primary.task, previousYield = primary.previousYield, currentYield = primary.currentYield}, nil, catalog, aliasRecipes
end

local function sameYieldReview(expected, current)
    if type(expected) ~= "table" or type(expected.request) ~= "table" or type(expected.changes) ~= "table"
        or not current or expected.job ~= current.job or expected.rootYield ~= current.rootYield
        or expected.rootAlias ~= current.rootAlias
        or expected.request.root ~= current.request.root or expected.request.quantity ~= current.request.quantity
        or expected.request.networkOrderID ~= current.request.networkOrderID
        or expected.request.requestedCasts ~= current.request.requestedCasts
        or expected.request.creditedOutput ~= current.request.creditedOutput
        or expected.request.revision ~= current.request.revision
        or expected.request.previousStatus ~= current.request.previousStatus
        or expected.request.bonusPolicy ~= current.request.bonusPolicy
        or expected.request.outputDisposition ~= current.request.outputDisposition
        or #expected.changes ~= #current.changes then return false end
    for index, change in ipairs(expected.changes) do
        local fresh = current.changes[index]
        if change.task ~= fresh.task or change.previousYield ~= fresh.previousYield
            or change.currentYield ~= fresh.currentYield or change.alias ~= fresh.alias then return false end
    end
    return true
end

function Execution.PreviewYieldReview(job, review)
    local current, reason, catalog, aliasRecipes = Execution.GetYieldReview(job)
    if not current then return nil, reason end
    if not sameYieldReview(review, current) then return nil, L.offerChanged end

    local request = current.request
    if next(aliasRecipes) then
        local refreshed = {}
        for field, value in pairs(catalog) do refreshed[field] = value end
        refreshed.recipesById = {}
        for id, recipe in pairs(catalog.recipesById) do refreshed.recipesById[id] = aliasRecipes[id] or recipe end
        refreshed.byOutput = {}
        for item, producers in pairs(catalog.byOutput) do refreshed.byOutput[item] = producers end
        for item, choice in pairs(request.sourceChoices or {}) do
            local id = type(choice) == "table" and choice.recipeId
            local recipe = id and aliasRecipes[id]
            local output = recipe and recipe.outputItemID
            if output and output == tonumber(item) and refreshed.byOutput[output] then
                local producers, alias = {}, catalog.classicRecipeAliases[id]
                for index, producer in ipairs(refreshed.byOutput[output]) do
                    producers[index] = producer == alias and id or producer
                end
                refreshed.byOutput[output] = producers
            end
        end
        catalog = refreshed
    end
    local plan, context = FC.Logistics.Preview({recipeId = request.root.recipeId, quantity = request.quantity,
        requestedCasts = request.requestedCasts, bonusPolicy = request.bonusPolicy,
        outputDisposition = request.outputDisposition, intent = "additional", destination = request.destination,
        choices = request.sourceChoices, reagentChoice = request.root.reagentChoice,
        replaces = job, bagsOnly = true, autoBuyVendor = false}, catalog)
    if not plan then return nil, context end
    if plan.status ~= "ready" or #(plan.requirements or {}) > 0 then
        return nil, plan.blocker or L.execReplanNeedsBags or L.execMissingMaterials
    end
    return plan, context
end

function Execution.AcceptYieldReview(job, review, displayedPlan)
    if not displayedPlan or not review or review.job ~= job or not FC.Queue.AcceptYieldReplacement then
        return nil, L.offerChanged
    end
    local function preview()
        return Execution.PreviewYieldReview(job, review)
    end
    return FC.Queue.AcceptYieldReplacement(displayedPlan, preview, job, review)
end

function recoveryProfessionTask(job)
    if active or switching or changing or nativeHandoff or (InCombatLockdown and InCombatLockdown())
        or not FC.Logistics or FC.Logistics.IsWorkflowBusy()
        or FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession()
        or not nativeCraftIdle(true) then return end
    local task, root = FC.Queue.GetNativeReplanTask(job)
    local openID = currentProfession()
    if not task or tonumber(openID) == tonumber(task.professionId) or not validateTaskRecipe(job, root) then return end
    return task, root
end

function Execution.GetRecoveryProfession(job)
    local task = recoveryProfessionTask(job)
    if task then return tonumber(task.professionId), task.professionName or L.execRequiredProfession end
end

function Execution.OpenRecoveryProfession(job)
    local task = recoveryProfessionTask(job)
    if not task then return message(L.execReplanUnavailable or L.execUnproved) end
    return requestSwitch(job, task, true)
end

local function nativeReplanTask(job)
    if active or switching or nativeHandoff or (InCombatLockdown and InCombatLockdown())
        or not FC.Logistics or FC.Logistics.IsWorkflowBusy() then return end
    local task, root = FC.Queue.GetNativeReplanTask(job)
    local openID = currentProfession()
    if not task or tonumber(openID) ~= tonumber(task.professionId) then return end
    if not nativeCraftIdle() then return end
    if not FC.InventoryAdapter.GetStatus().reliable or not validateTaskRecipe(job, root) then return end
    return task, root
end

function Execution.CanReplanFromBags(job)
    return nativeReplanTask(job) ~= nil
end

function previewBagRecovery(job, root, quantity)
    if quantity < 1 then return end
    local plan, context = FC.Logistics.Preview({
        recipeId = root.recipeId, quantity = quantity, intent = "additional",
        destination = job.goal.destination, choices = job.goal.sourceChoices, reagentChoice = root.reagentChoice,
        replaces = job, bagsOnly = true, autoBuyVendor = false,
    })
    if plan and plan.status == "ready" and #plan.requirements == 0 then return plan, context end
end

local function buildRecovery(job)
    local task, root = nativeReplanTask(job)
    local unavailable = L.execReplanUnavailable or L.execUnproved
    if not task then return nil, unavailable end
    local quantity = FC.Queue.OutstandingOutput(job)
    if quantity < 1 then return nil, unavailable end
    local function preview()
        if nativeReplanTask(job) ~= task or FC.Queue.OutstandingOutput(job) ~= quantity then return end
        return previewBagRecovery(job, root, quantity)
    end
    local plan, context = preview()
    if not plan then return nil, L.execReplanNeedsBags or L.execMissingMaterials end
    local replacement, reason = FC.Queue.AcceptNativeReplan(plan, preview, job, task)
    if not replacement then return nil, reason or unavailable end
    replacement.projection = context and context.projection
    return replacement
end

function recoverFromBags(job)
    if recovering then return nil, L.execBusy end
    recovering = true
    local ok, replacement, reason = pcall(buildRecovery, job)
    recovering = nil
    if not ok then error(replacement, 0) end
    if not replacement then return nil, reason end
    local text = L.execReplannedFromBags or L.ready
    FC:Emit("CRAFT_RECOVERY_REPLANNED", job, replacement)
    message(text)
    scheduleRecovery()
    return replacement, text
end

local function recoveryInventory()
    if active or essenceAttempt or switching or changing or nativeHandoff or (InCombatLockdown and InCombatLockdown())
        or FC.Logistics and FC.Logistics.IsWorkflowBusy()
        or FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession() or not nativeCraftIdle(true) then return end
    local inventory = FC.InventoryAdapter
    local status = inventory.GetStatus()
    if not status.reliable then return end
    local revision = inventory.GetRevision()
    local function validatedCount(count)
        if safe(count) and type(count) == "number" and revision == inventory.GetRevision()
            and inventory.GetStatus().reliable then return count end
    end
    local function countItem(itemID)
        return validatedCount(activeCount(itemID))
    end
    local function countVariant(itemID, variantKey)
        if not variantKey then return end
        local count = validatedCount(outputCount(itemID, variantKey))
        if count and sameVariantSource(status, inventory.GetStatus()) then return count end
    end
    return countItem, status.source, countVariant
end

local essenceRepairPending
local function repairCarriedEssences()
    if not FC.Essences then return end
    local countItem = recoveryInventory()
    if countItem then FC.Queue.RepairCarriedEssences(countItem) end
end

local function reconcileSavedCraft(job, task, countItem, source, countVariant)
    if not countItem or not job or not task
        or task.status ~= "uncertain" or (task.recipeLevel or task.qualityID) and not nativeCraftIdle() then return false end
    return FC.Queue.Reconcile(job, task) or FC.Queue.ReconcilePartial(job, task)
        or FC.Queue.ReconcileSavedCraft(job, source, countItem, countVariant)
end

function Execution.GetCarriedOutputRecovery(job)
    if FC.target ~= "forever" or not job or job.status ~= "uncertain" or not job.rootItemID then return end
    local id = job.rootRecipeId
    if type(id) == "string" and (id:match("^level:") or id:match("^quality:")) then return end
    local countItem = recoveryInventory()
    if not countItem then return end
    local outputCount = countItem(job.rootItemID)
    local task, count = FC.Queue.GetCarriedOutputRecovery(job, outputCount)
    if not task or not validateTaskRecipe(job, task) then return end
    return {jobId = job.id, taskId = task.taskId, planRevision = job.planRevision,
        itemID = task.outputItemID, professionID = task.professionId, professionName = task.professionName,
        quantity = count * task.yield, executions = count, remainingExecutions = task.remainingExecutions - count,
        outputCount = outputCount, evidence = task.evidence}
end

function Execution.ResumeWithCarriedOutput(job, selection)
    local current = Execution.GetCarriedOutputRecovery(job)
    local reason = L.execCarriedOutputChanged or L.execUnproved
    if not current or type(selection) ~= "table" then return message(reason) end
    for key, value in pairs(current) do
        if selection[key] ~= value then return message(reason) end
    end
    local task
    for _, candidate in ipairs(job.tasks) do
        if candidate.taskId == current.taskId then task = candidate; break end
    end
    if not FC.Queue.FulfillFromCarriedOutput(job, task, current.evidence, current.outputCount, current.executions) then
        return message(reason)
    end
    local _, text = message(L.execCarriedOutputResumed or L.execReconciled)
    return true, text, task
end

local function jobsForRecovery()
    local queue = FC.Queue
    local jobs, revision = queue.GetJobs(), queue.GetRevision()
    if jobs == recoveryQueue and revision == recoveryQueueRevision then return recoveryCandidates end
    local candidates = {}
    for _, job in ipairs(queue.GetOpenJobs and queue.GetOpenJobs() or jobs) do
        if job.status == "uncertain" then
            for _, task in ipairs(job.tasks or {}) do
                if task.status == "uncertain" then
                    candidates[#candidates + 1] = job
                    break
                end
            end
        end
    end
    recoveryQueue, recoveryQueueRevision, recoveryCandidates = jobs, revision, candidates
    return candidates
end

function scheduleRecovery()
    if FC.state.ready == false or recovering or recoveryPending
        or not (C_Timer and type(C_Timer.After) == "function") or #jobsForRecovery() == 0 then return end
    recoveryPending = true
    C_Timer.After(0, function()
        recoveryPending = nil
        if FC.state.ready == false or recovering or not FC.Queue then return end
        local candidates = jobsForRecovery()
        if #candidates == 0 then return end
        local countItem, source, countVariant = recoveryInventory()
        if countItem then
            for _, candidate in ipairs(candidates) do
                if candidate.status == "uncertain" then
                    for _, failed in ipairs(candidate.tasks or {}) do
                        if reconcileSavedCraft(candidate, failed, countItem, source, countVariant) then
                            message(L.execReconciled)
                            return
                        end
                    end
                    if FC.Queue.GetRetryableBlockedCraft(candidate) and Execution.RetryBlockedCraft(candidate) then return end
                end
            end
        end
        if FC.target == "forever" then
            local profession = currentProfession()
            local job, task = FC.Queue.NextTask(profession)
            if task and task.status == "uncertain" then recoverFromBags(job) end
        end
    end)
end

function Execution.ReplanFromBags(job)
    local replacement, text = recoverFromBags(job)
    if not replacement then return message(text) end
    return true, text, replacement
end

function Execution.ReconcileUncertain(preferredJob)
    if active or essenceAttempt then return message(L.execBusy) end
    local job, task
    if preferredJob then
        if FC.Queue.GetJob(preferredJob.id) ~= preferredJob then return message(L.execNothingToReview) end
        job = preferredJob
        for _, candidate in ipairs(job.tasks or {}) do
            if candidate.status == "uncertain" then task = candidate; break end
        end
    else
        job, task = FC.Queue.NextTask()
    end
    if not task or task.status ~= "uncertain" or job.status ~= "uncertain" then return message(L.execNothingToReview) end
    if job.characterKey ~= FC.state.characterKey or job.build ~= tostring(FC.state.build) then
        return message(L.execWrongActor)
    end
    local countItem, source, countVariant = recoveryInventory()
    if reconcileSavedCraft(job, task, countItem, source, countVariant) then
        local _, text = message(L.execReconciled)
        return true, text
    end
    if L.execReplanSuggested and Execution.CanReplanFromBags(job) then
        return message(L.execReplanSuggested)
    end
    return message(L.execUnproved)
end

function Execution.InventoryChanged(status, context)
    local regions = context and context.regions
    if status and status.handover then
        pendingCraftStackOrder = nil
        if reagentPacking then finishReagentPacking(reagentPacking) end
    elseif pendingCraftStackOrder and status and status.reliable and (not regions or regions.bags) then
        local pending = pendingCraftStackOrder
        local previous = pending.capture.status
        if not previous or not status.bagGeneration or status.bagGeneration == 0
            or status.bagGeneration ~= previous.bagGeneration then
            pendingCraftStackOrder = nil
            FC.Clients.ConfirmCraftStackOrder(pending.task, pending.capture, pending.executions)
        end
    end
    if regions and regions.professions then
        refreshSoon()
        if switching then later(0, checkSwitch) end
    end
    if status and status.handover and nativeHandoff then
        clearNativeHandoff()
        message(L.execProviderChanged)
    elseif nativeHandoff and nativeHandoff.checkStep and not nativeHandoff.nativeEntry and (not regions or regions.bags)
        and status and status.reliable then
        local prepared = nativeHandoff
        if not nativeInputsRemain(prepared) then
            clearNativeHandoff()
            message(L.execMissingMaterials)
        elseif not prepared.checkedBagGeneration or prepared.checkedBagGeneration ~= status.bagGeneration then
            prepared.checkedBagGeneration = status.bagGeneration ~= 0 and status.bagGeneration or nil
            local batch = prepared.recipeSelection.batch
            local fitting, reason = fittingCraftBatch(prepared.expectedTask, prepared.capacityProfile, batch)
            if reason == L.clients.noCapacity or fitting and fitting < batch then
                clearNativeHandoff()
                if fitting then FC:Emit("EXECUTION_CHANGED")
                else message(L.clients.noCapacity) end
            end
        end
    end
    if essenceAttempt and (not regions or regions.bags) then
        if status and status.handover then
            local attempt = essenceAttempt
            essenceAttempt = nil
            FC.Queue.MarkUncertain(attempt.job, attempt.task, L.essenceUnconfirmed)
        else
            reconcileEssence()
        end
    end
    if status and status.handover and active then
        stopActive(active, L.execProviderChanged, false)
    else
        if active and active.tradeStopPending and (not regions or regions.bags) then observeTradeStop(active, true) end
        reconcileObserved(active)
    end
    if (not regions or regions.bags) and status and status.reliable then repairCarriedEssences() end
    FC:Emit("INVENTORY_CHANGED", status, context)
    if status and status.reliable and (not regions or regions.bags) then
        restoreSettledReagentPacking(status)
        scheduleReagentPacking()
    end
    scheduleRecovery()
end

local function recordExecution(request, key, count, quantity, exact, costResult)
    local total = (request.resultMatches or 0) + count
    if request.seen[key] or total > request.batch then return end
    request.seen[key] = true
    request.resultMatches = total
    if exact and costResult and request.costStock then
        local ledger = Flux.AcquisitionCosts
        local cost = request.costResult or {returns = {}, casts = 0, quantity = 0}
        local identity = safe(costResult.hyperlink) and ledger.GetIdentity(costResult.hyperlink)
        if not identity or tonumber(identity:match("^item:(%d+)")) ~= request.task.outputItemID
            or cost.identity and cost.identity ~= identity then cost.mixed = true end
        cost.identity = identity
        cost.casts, cost.quantity = cost.casts + count, cost.quantity + quantity
        local resources = costResult.resourcesReturned
        if not safe(resources) or resources ~= nil and type(resources) ~= "table" then
            cost.invalidReturns = true
        elseif resources then
            local returned = {}
            for _, row in pairs(resources) do
                local reagent = safe(row) and type(row) == "table" and row.reagent
                local itemID = safe(reagent) and type(reagent) == "table" and reagent.itemID
                local saved = safe(itemID) and type(itemID) == "number" and row.quantity
                local planned = safe(itemID) and type(itemID) == "number" and request.costStock.perCraft[itemID]
                if not planned or not safe(saved) or type(saved) ~= "number" or saved < 0 or saved % 1 ~= 0 then
                    cost.invalidReturns = true
                    break
                end
                returned[itemID] = (returned[itemID] or 0) + saved
                if returned[itemID] > planned * count then cost.invalidReturns = true; break end
            end
            for itemID, saved in pairs(returned) do cost.returns[itemID] = (cost.returns[itemID] or 0) + saved end
        end
        request.costResult = cost
    end
    if quantity then
        request.resultQuantity = (request.resultQuantity or 0) + quantity
        if not exact then request.resultUnproved = true end
    end
    if total > request.matched then
        local additional = total - request.matched
        request.matched = total
        -- Carried/chat and native receipts can describe the same result.
        local output = quantity and request.resultQuantity - (request.evidence.reportedOutput or 0)
        FC.Queue.CraftEvent(request.job, request.task, additional, output,
            quantity and not request.resultUnproved and request.resultQuantity or nil,
            request.outputVariantKey, request.craftingQuality)
    end
    reconcileObserved(request)
end

local function validPlayerCast(unit, castGUID, spellID)
    return safe(unit) and unit == "player" and safe(castGUID) and type(castGUID) == "string"
        and castGUID ~= "" and safe(spellID) and type(spellID) == "number"
end

local function observeCraftCast(unit, castGUID, spellID, sent)
    if not validPlayerCast(unit, castGUID, spellID) or recentCastGUIDs[castGUID] then return end
    local request = activeSession()
    if request and request.classicReceipt and not request.recipeSpellID and not sent and UnitCastingInfo then
        local name, display, _, _, _, tradeSkill, guid, _, nativeID = UnitCastingInfo("player")
        if safe(tradeSkill) and tradeSkill == true and safe(guid) and guid == castGUID and safe(nativeID)
            and nativeID == spellID and (safe(name) and name == request.classicName
                or safe(display) and display == request.classicName) then
            -- Learn the cast identity for this native click without changing the saved recipe key.
            request.recipeSpellID = spellID
        end
    end
    if request and not request.ending and request.recipeSpellID == spellID then
        if sent then request.sentCastGUID = castGUID
        else
            request.castGUID, request.interruptedCastGUID, request.stoppedCastGUID = castGUID, nil, nil
            request.currentCastTiming = nil
            captureCastTiming(request, castGUID)
            FC:Emit("CRAFT_CAST_CHANGED")
        end
        return
    end
    local handoff = nativeHandoff
    if handoff and handoff.nativeEntry and handoff.recipeSpellID == spellID and Execution.GetNativeCraftRecipe() then
        handoff.nativeEntry.castGUID = castGUID
    end
end

local function spellcastSuccess(unit, castGUID, spellID)
    if not validPlayerCast(unit, castGUID, spellID) then return end
    local settled = settledCastTiming
    if settled and settled.guid == castGUID and settled.spellID == spellID then
        settledCastTiming = nil
        local scope, key = craftTimingKey(settled.task)
        if scope == settled.scope and key == settled.key and rememberPlayerCast(castGUID) then
            saveCraftTimings(scope, key, {settled.seconds})
        end
        return
    end
    local request = activeSession()
    if not request or request.resultAttributionLost or spellID ~= request.recipeSpellID
        or (request.classicReceipt and castGUID ~= request.castGUID)
        or (request.castGUID and castGUID ~= request.castGUID) or not rememberPlayerCast(castGUID) then return end
    local timing = request.currentCastTiming
    if timing and timing.guid == castGUID and not request.castAttributionLost and request.interruptedCastGUID ~= castGUID then
        if FC.CraftBatch then FC.CraftBatch.FinishCastTiming(request, timing) end
        request.timedSuccesses = request.timedSuccesses or {}
        request.timedSuccessCount = (request.timedSuccessCount or 0) + 1
        if #request.timedSuccesses == MAX_CRAFT_TIMING_SAMPLES then table.remove(request.timedSuccesses, 1) end
        request.timedSuccesses[#request.timedSuccesses + 1] = timing.seconds
    end
    request.currentCastTiming = nil
    request.stoppedCastGUID = castGUID
    request.castGUID, request.sentCastGUID = nil, nil
    if request.classicReceipt then
        if request.castSuccesses < request.batch then request.castSuccesses = request.castSuccesses + 1 end
        reconcileObserved(request)
    elseif request.kind == "classic" then
        recordExecution(request, castGUID, 1)
    elseif usesModernCrafting(request.kind) and not request.castAttributionLost then
        if request.castSuccesses == request.batch then
            request.castAttributionLost = true
            request.evidence.stockAttributionLost = true
            return
        end
        request.castSuccesses = request.castSuccesses + 1
        request.evidence.exactPlayerCastCount = request.castSuccesses
        reconcileObserved(request)
    end
    confirmClassicRequirement(request)
    if active == request then FC:Emit("CRAFT_CAST_CHANGED") end
end

local function observeCastStop(unit, castGUID, spellID)
    local request = activeSession()
    if not request or not validPlayerCast(unit, castGUID, spellID) or spellID ~= request.recipeSpellID
        or castGUID ~= (request.castGUID or request.stoppedCastGUID) then return end
    request.stoppedCastGUID = castGUID
    if not reconcileObserved(request) then FC:Emit("CRAFT_CAST_CHANGED") end
end

local function matchingResultCounts(result, itemID, minimum, variantKey, rank)
    if not (safe(result) and type(result) == "table" and (not canaccesstable or canaccesstable(result))
        and safe(result.itemID) and result.itemID == itemID
        and safe(result.bonusCraft) and safe(result.isEnchant) and safe(result.firstCraftReward)
        and not result.bonusCraft and not result.isEnchant and not result.firstCraftReward) then return end
    if variantKey then
        local operation = result.operationID
        if not safe(operation) or type(operation) ~= "number" or operation < 1 or operation >= math.huge
            or operation % 1 ~= 0 or craftVariantKey(itemID, result.hyperlink) ~= variantKey then return end
    end
    if rank and (not safe(result.craftingQuality) or result.craftingQuality ~= rank) then return end
    local output = FC.CraftOutput
    if not (output and output.CraftResultCounts) then return end
    local total, base = output.CraftResultCounts(result)
    if total and base >= minimum then return total, base end
end

function modernResult(result, earlyBegins)
    local request = activeSession()
    if not request or not usesModernCrafting(request.kind) or request.begins == 0 or request.resultAttributionLost then return end
    local total, base = matchingResultCounts(result, request.task.outputItemID, request.task.yield,
        request.outputVariantKey, request.craftingQuality)
    if not total then return end
    local count = 1
    if request.uncappedYield then
        if request.batch ~= 1 then return end
    elseif request.maxYield == request.task.yield then
        if base % request.task.yield ~= 0 then return end
        count = base / request.task.yield
    elseif base > request.maxYield then
        return -- aggregate executions with variable yield cannot be separated from this result
    end
    local operation = result.operationID
    if not safe(operation) then return end
    local exact = type(operation) == "number" and operation > 0 and operation < math.huge and operation % 1 == 0
    local key = exact and operation or ("begin" .. (earlyBegins or request.begins))
    recordExecution(request, key, count, total, exact, result)
end

local creationPatterns
local function addCreationPatterns(patterns, formatText, multiple)
    if type(formatText) ~= "string" then return end
    local prefix, alternatives, suffix = formatText:match("^(.-)|[14]([^;]*);(.*)$")
    if alternatives then
        for alternative in (alternatives .. ":"):gmatch("(.-):") do
            addCreationPatterns(patterns, prefix .. alternative .. suffix, multiple)
        end
        return
    end
    local fields, linkIndex, countIndex = 0, nil, nil
    local template = formatText:gsub("%%[%d$]*([sd])", function(kind)
        fields = fields + 1
        if kind == "s" then linkIndex = fields else countIndex = fields end
        return kind == "s" and "\001" or "\002"
    end)
    if not linkIndex or multiple and not countIndex or fields ~= (multiple and 2 or 1) then return end
    local pattern = template:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
        :gsub("\001", "(.+)"):gsub("\002", "(%%d+)")
    patterns[#patterns + 1] = {pattern = "^" .. pattern .. "$", linkIndex = linkIndex, countIndex = countIndex}
end

function Execution.ParseCreatedItem(message)
    if not safe(message) or type(message) ~= "string" then return end
    if not creationPatterns then
        creationPatterns = {}
        -- A single-item %s can also match a hyperlink followed by the count.
        addCreationPatterns(creationPatterns, LOOT_ITEM_CREATED_SELF_MULTIPLE, true)
        addCreationPatterns(creationPatterns, LOOT_ITEM_CREATED_SELF, false)
    end
    for _, entry in ipairs(creationPatterns) do
        local link, countText = message:match(entry.pattern)
        if entry.linkIndex == 2 then link, countText = countText, link end
        local itemID = link and tonumber(link:match("|Hitem:(%d+)[^|]*|h"))
        if itemID then
            local count = not entry.countIndex and 1 or tonumber(countText)
            if count and count >= 1 and count < math.huge then return itemID, count end
            return
        end
    end
end

local function observeCreatedItem(message, lineID, guid)
    local request = activeSession()
    if not request or request.outputVariantKey or request.resultAttributionLost or request.castAttributionLost
        or not (request.classicReceipt or request.directReceipt or request.nativeReceipt) or request.createdOutputInvalid
        or not safe(message) or type(message) ~= "string" or not safe(lineID)
        or type(lineID) ~= "number" or lineID < 1 or not safe(guid) then return end
    if guid and guid ~= "" and UnitGUID then
        local player = UnitGUID("player")
        if not safe(player) or guid ~= player then return end
    end
    local itemID, count = Execution.ParseCreatedItem(message)
    if not itemID or not count or count < 1 then return end
    if itemID ~= request.task.outputItemID then
        local output = FC.CraftOutput
        if request.requiresExactClassicOutput and output and output.IsVariableMainItem
            and output.IsVariableMainItem(request.recipeSpellID, itemID) then
            request.createdOutputInvalid = true
        end
        return
    end
    request.createdLines = request.createdLines or {}
    if request.createdLines[lineID] then return end
    request.createdLines[lineID] = true
    request.createdOutput = (request.createdOutput or 0) + count
    if not request.uncappedYield and request.createdOutput > request.batch * request.maxYield then
        request.createdOutputInvalid = true
    else
        reconcileObserved(request)
    end
end

local events = CreateFrame("Frame")
local playerCastEnds = {
    UNIT_SPELLCAST_STOP = true,
    UNIT_SPELLCAST_INTERRUPTED = true,
    UNIT_SPELLCAST_FAILED = true,
    UNIT_SPELLCAST_FAILED_QUIET = true,
}
local names = {
    "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED",
    "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "UNIT_SPELLCAST_SUCCEEDED",
    "SPELLS_CHANGED", "QUEST_TURNED_IN", "PLAYER_ENTERING_WORLD", "TRAIT_CONFIG_UPDATED",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_FAILED_QUIET", "TRADE_SKILL_CRAFT_BEGIN",
    "TRADE_SKILL_ITEM_CRAFTED_RESULT", "UPDATE_TRADESKILL_CAST_STOPPED",
    "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "BAG_UPDATE_DELAYED", "CHAT_MSG_LOOT", "PLAYER_REGEN_ENABLED",
}
if Execution.RefreshClassicCatalog then
    for _, name in ipairs({"CRAFT_SHOW", "CRAFT_UPDATE", "TRADE_SKILL_FILTER_UPDATE", "LEARNED_SPELL_IN_SKILL_LINE"}) do
        names[#names + 1] = name
    end
end
if FC.target == "era" then names[#names + 1] = "PLAYER_LEVEL_UP" end
if FC.target == "era" or FC.target == "anniversary" then
    names[#names + 1] = "TRADE_SKILL_DETAILS_UPDATE"
end
if FC.target == "forever" then
    names[#names + 1] = "MAJOR_FACTION_UNLOCKED"
    names[#names + 1] = "MAJOR_FACTION_RENOWN_LEVEL_CHANGED"
end
for _, event in ipairs(names) do
    local registered = false
    if events.RegisterUnitEvent and event:find("^UNIT_SPELLCAST_") then
        local ok, accepted = pcall(events.RegisterUnitEvent, events, event, "player")
        registered = ok and accepted == true
    end
    if not registered then pcall(events.RegisterEvent, events, event) end
end
events:SetScript("OnEvent", function(_, event, a, b, c, d, ...)
    if FC.state.ready == false then return end
    if restockIdleBlocked and (event == "UPDATE_TRADESKILL_CAST_STOPPED"
        or playerCastEnds[event] and safe(a) and a == "player") then
        wakeRestockWhenIdle()
    end
    if reagentPacking and (event == "UPDATE_TRADESKILL_CAST_STOPPED"
        or playerCastEnds[event] and safe(a) and a == "player") then scheduleReagentPacking() end
    if event == "TRADE_SKILL_DATA_SOURCE_CHANGING" or event == "TRADE_SKILL_CLOSE" then
        local cancelledHandoff = nativeHandoff ~= nil
        clearNativeHandoff()
        generation = generation + 1
        changing = event == "TRADE_SKILL_DATA_SOURCE_CHANGING"
        if cancelledHandoff then message(L.execClosed) end
        stopActive(active, L.execClosed, true)
        refreshSoon()
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE"
        or event == "TRADE_SKILL_UPDATE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
        if event == "TRADE_SKILL_DATA_SOURCE_CHANGED" or event == "TRADE_SKILL_SHOW" then changing = false end
        if active then
            local open, counter = currentProfession()
            if open and (tonumber(open) ~= tonumber(active.task.professionId)
                or (counter ~= nil and counter ~= active.sourceCounter)) then
                generation = generation + 1
                stopActive(active, L.execClosed, true)
            end
        end
        if switching then later(0, checkSwitch) end
        refreshSoon()
    elseif event == "CRAFT_SHOW" or event == "CRAFT_UPDATE" or event == "TRADE_SKILL_FILTER_UPDATE"
        or event == "TRADE_SKILL_DETAILS_UPDATE" then
        refreshSoon()
    elseif event == "SPELLS_CHANGED" or event == "QUEST_TURNED_IN" or event == "PLAYER_ENTERING_WORLD"
        or event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_LEVEL_UP" then
        refreshSoon(true)
    elseif event == "NEW_RECIPE_LEARNED" then
        refreshSoon(Execution.RefreshClassicCatalog ~= nil or FC.target == "forever")
    elseif event == "LEARNED_SPELL_IN_SKILL_LINE" then
        if safe(a) and type(a) == "number" and a > 0 and a % 1 == 0 then refreshSoon(true) end
    elseif FC.target == "forever" and (event == "MAJOR_FACTION_UNLOCKED" or event == "MAJOR_FACTION_RENOWN_LEVEL_CHANGED") then
        local constants = Constants and Constants.LegacyConsts
        local factionID = constants and constants.LEGACY_REWARD_TRACK_FACTION_ID
        if safe(factionID) and type(factionID) == "number" and safe(a) and a == factionID
            and (event == "MAJOR_FACTION_UNLOCKED" or safe(b) and type(b) == "number" and b > 0 and safe(c) and c == 0) then
            refreshSoon(true)
        end
    elseif event == "SKILL_LINES_CHANGED" then
        refreshSoon(FC.target == "era")
    elseif event == "TRADE_SKILL_CRAFT_BEGIN" then
        local request = activeSession()
        local pending = nativeHandoff
        if not request and pending and pending.nativeEntry and Execution.GetNativeCraftRecipe() then
            local entry = pending.nativeEntry
            if safe(a) and a == pending.recipeSpellID then
                entry.begins = entry.begins + 1
            else
                entry.mismatch = true
            end
        elseif request and usesModernCrafting(request.kind) then
            if not request.ending and safe(a) and a == request.recipeSpellID and request.begins < request.batch then
                request.tradeStopPending = nil
                request.begins = request.begins + 1
            elseif not safe(a) or a ~= request.recipeSpellID or request.begins >= request.batch then
                request.castAttributionLost = true
                request.evidence.stockAttributionLost = true
                if request.begins > 0 or request.castSuccesses > 0 then
                    -- The result payload has no recipe ID. A new craft can produce the same item.
                    request.resultAttributionLost = true
                    stopActive(request, L.execUnproved, false)
                end
            end
        end
    elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        local pending = nativeHandoff
        local entry = pending and pending.nativeEntry
        if entry and not entry.mismatch and entry.begins > 0 and #entry.results < pending.recipeSelection.batch
            and matchingResultCounts(a, entry.itemID, entry.yield, entry.outputVariantKey, entry.craftingQuality)
            and Execution.GetNativeCraftRecipe() then
            entry.results[#entry.results + 1] = {result = a, begins = entry.begins}
        else
            modernResult(a)
        end
    elseif event == "UNIT_SPELLCAST_START" then
        observeCraftCast(a, b, c)
    elseif event == "UNIT_SPELLCAST_SENT" then
        observeCraftCast(a, c, d, true)
    elseif event == "UNIT_SPELLCAST_DELAYED" then
        local request = activeSession()
        if request and validPlayerCast(a, b, c) and c == request.recipeSpellID and b == request.castGUID then
            captureCastTiming(request, b)
            FC:Emit("CRAFT_CAST_CHANGED")
        end
    elseif event == "UNIT_SPELLCAST_STOP" then
        observeCastStop(a, b, c)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        spellcastSuccess(a, b, c)
    elseif event == "CHAT_MSG_LOOT" then
        observeCreatedItem(a, select(7, ...))
    elseif event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_FAILED_QUIET" then
        local settled = settledCastTiming
        if settled and validPlayerCast(a, b, c) and settled.guid == b and settled.spellID == c then
            settledCastTiming = nil
            return
        end
        local request = activeSession()
        if not request or not validPlayerCast(a, b, c) or c ~= request.recipeSpellID or recentCastGUIDs[b] then return end
        if usesModernCrafting(request.kind) or request.classicReceipt then
            if b ~= request.castGUID and (request.castGUID or b ~= request.sentCastGUID) then return end
            request.interruptedCastGUID, request.stoppedCastGUID = b, b
        elseif event == "UNIT_SPELLCAST_FAILED_QUIET" then return end
        request.nativeInterrupted = true
        observeTerminal(request)
    elseif event == "UPDATE_TRADESKILL_CAST_STOPPED" then
        if not active then scheduleRecovery() end
        if safe(a) and a == false then observeTradeStop(activeSession()) end
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if safe(a) and a == FC.name then
            local request = active
            if request and request.directDispatch and safe(b) and type(b) == "string" then
                local action = b:gsub("%(%)$", "")
                if action == "C_TradeSkillUI.CraftRecipe" or action == "CraftRecipe" then
                    if request.invokingDirect then
                        request.directDenied = true
                    elseif not abortDeniedDirectCraft(request) then
                        stopActive(request, L.execBlockedByClient, true)
                    end
                end
                return
            end
            if nativeHandoff then clearNativeHandoff(); message(L.execBlockedByClient) end
            stopActive(active, L.execBlockedByClient, true)
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        reconcileEssence()
        if active and active.tradeStopPending then observeTradeStop(active, true) end
        reconcileObserved(active)
        scheduleRecovery()
    elseif event == "PLAYER_REGEN_ENABLED" then
        repairCarriedEssences()
        scheduleRecovery()
    end
end)

FC:On("QUEUE_CHANGED", function()
    local job = nativeHandoff and nativeHandoff.expectedJob
    if job and (job.status ~= "queued" or FC.Queue.GetJob(job.id) ~= job or FC.Queue.IsClearing(job)
        or job.invalidatedAfterAction) then
        clearNativeHandoff()
        message(L.execRecipeChanged)
    end
    if FC.Essences and not essenceRepairPending and C_Timer and C_Timer.After then
        essenceRepairPending = true
        C_Timer.After(0, function()
            essenceRepairPending = nil
            repairCarriedEssences()
        end)
    end
    scheduleRecovery()
end)

FC:On("READY", function()
    FC.InventoryAdapter.Start(Execution.InventoryChanged)
    restoreSettledReagentPacking(FC.InventoryAdapter.GetStatus())
    repairCarriedEssences()
    if EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
        -- The native confirmation can precede the persisted roster change.
        EventRegistry:RegisterCallback("Professions.SkillAbandoned", refreshSoon, Execution)
    end
    refresh(FC.target == "forever" or FC.target == "era" or FC.target == "anniversary")
end)
