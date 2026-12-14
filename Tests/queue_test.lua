local FC = {state = {characterKey = "actor-A", build = 16001}}
local listeners = {}
function FC:On(signal, callback) listeners[signal] = callback end
function FC:Emit(signal, ...)
    if listeners[signal] then listeners[signal](self, ...) end
end
assert(loadfile("FluxCraft/Queue.lua"))("FluxLogistics", FC)

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = copy(child) end
    return result
end

local function plan(owned)
    return {
        status = "ready", revision = "r1", rootRecipeId = "final", rootItemID = 900,
        summary = {output = 1}, requirements = {},
        tree = {itemID = 900, required = 1, source = "Make", children = {
            {itemID = 100, required = owned, ownedUsed = owned, source = "Owned", children = {}},
        }},
        tasks = {
            {taskId = "t1", recipeId = "final", professionId = 197,
                outputItemID = 900, outputKind = "item", yield = 1,
                outputQuantity = 1, executions = 1, dependencies = {"t2"}, inputs = {}},
            {taskId = "t2", recipeId = "bolt", professionId = 171,
                outputItemID = 200, outputKind = "item", yield = 2,
                outputQuantity = 2, executions = 1, dependencies = {}, inputs = {}},
        },
    }
end

local saved = {}
assert(FC.Queue.Initialize(saved))
local first = plan(4)
local job = assert(FC.Queue.Accept(first, function() return copy(first) end))
assert(job.id == 1 and FC.Queue.Reserved()["100"] == 4)
do
    local journal = saved.queueByBuild["16001"]
    local legacy = {id = 2, status = "queued", reservations = {["100"] = 20},
        tasks = {{kind = "disenchant"}}}
    local priorDB = FC.state.db
    local accountHistory = {["actor-A"] = {["16001"] = {jobs = {legacy}, order = {legacy.id}}}}
    FC.state.db = {disenchantQueue = accountHistory}
    journal.jobs[2], journal.nextId = legacy, 3
    assert(FC.Queue.Initialize(saved) and #FC.Queue.GetOpenJobs() == 1 and FC.Queue.GetOpenJobs()[1] == job)
    assert(journal.retiredJobs[1] == legacy and FC.state.db.disenchantQueue == accountHistory
        and FC.Queue.Reserved()["100"] == 4 and FC.Queue.GetJob(2) == nil,
        "retired jobs remain archived and contribute no work or reservations")
    local oldPreview = plan(1)
    oldPreview.goal = {outputDisposition = "disenchant"}
    assert(not FC.Queue.Accept(oldPreview, function() return copy(oldPreview) end))
    assert(FC.Queue.Initialize(saved) and #journal.retiredJobs == 1, "reload must not duplicate archived work")
    FC.state.db, journal.nextId = priorDB, 2
end
assert(FC.Queue.AvailableInventory({[100] = 7})[100] == 3)
local nextJob, task = FC.Queue.NextTask(171)
assert(nextJob == job and task.taskId == "t2")
assert(FC.Queue.Begin(job, task, {beforeOutput = 0, batch = 1}))
assert(not FC.Queue.Reconcile(job, task, 2), "output alone is not craft evidence")
FC.Queue.CraftEvent(job, task)
assert(FC.Queue.Reconcile(job, task, 2))
assert(task.status == "complete" and job.producedReservations["200"] == 2)
nextJob, task = FC.Queue.NextTask(197)
assert(nextJob == job and task.taskId == "t1")
assert(FC.Queue.Begin(job, task, {beforeOutput = 0, batch = 1}))
FC.Queue.CraftEvent(job, task)
assert(FC.Queue.Reconcile(job, task, 1))
assert(job.status == "complete" and next(FC.Queue.Reserved()) == nil)

local second = plan(3)
second.revision = "r2"
local third = plan(2)
third.revision = "r3"
local job2 = assert(FC.Queue.Accept(second, function() return copy(second) end))
local job3 = assert(FC.Queue.Accept(third, function() return copy(third) end))
assert(FC.Queue.Reserved()["100"] == 5)
assert(FC.Queue.Cancel(job2.id))
assert(FC.Queue.Reserved()["100"] == 2, "cancel released another job's stock")
assert(job3.status == "queued")

local stale = copy(third)
stale.revision = "changed"
assert(not FC.Queue.Accept(third, function() return stale end), "stale acceptance succeeded")

local activeJob, activeTask = FC.Queue.NextTask(171)
assert(activeJob == job3 and activeTask.taskId == "t2")
assert(FC.Queue.Begin(activeJob, activeTask, {beforeOutput = 5, batch = 1}))
FC.Queue.Initialize(saved) -- simulate reload
assert(activeTask.status == "uncertain" and activeJob.status == "uncertain")
assert(not FC.Queue.Reconcile(activeJob, activeTask, 7), "reload replayed without cast evidence")
assert(FC.Queue.Cancel(activeJob.id), "explicit cancellation should release only this job")
assert(next(FC.Queue.Reserved()) == nil)

local partialPlan = plan(0)
partialPlan.revision = "partial"
partialPlan.tasks[2].executions = 2
partialPlan.tasks[2].outputQuantity = 4
local partialJob = assert(FC.Queue.Accept(partialPlan, function() return copy(partialPlan) end))
local _, partialTask = FC.Queue.NextTask(171)
assert(FC.Queue.Begin(partialJob, partialTask, {beforeOutput = 5, batch = 2}))
FC.Queue.CraftEvent(partialJob, partialTask, 1)
assert(not FC.Queue.Reconcile(partialJob, partialTask, 7) and partialTask.evidence.carriedResult,
    "a live partial result must retain its matching carried output until the batch stops")
FC.Queue.MarkUncertain(partialJob, partialTask, "batch interrupted")
assert(FC.Queue.ReconcilePartial(partialJob, partialTask))
assert(partialTask.completedExecutions == 1 and partialTask.remainingExecutions == 1)
assert(partialTask.status == "pending" and partialJob.status == "queued")

local laterResultPlan = copy(partialPlan)
laterResultPlan.revision = "unwitnessed-later-result"
local laterResultJob = assert(FC.Queue.Accept(laterResultPlan, function() return copy(laterResultPlan) end))
local laterResult = laterResultJob.tasks[2]
assert(FC.Queue.Begin(laterResultJob, laterResult, {beforeOutput = 0, batch = 2}))
FC.Queue.CraftEvent(laterResultJob, laterResult, 1, 2)
assert(not FC.Queue.Reconcile(laterResultJob, laterResult, 2) and laterResult.evidence.carriedResult)
FC.Queue.CraftEvent(laterResultJob, laterResult, 1, 2)
FC.Queue.MarkUncertain(laterResultJob, laterResult)
assert(not FC.Queue.Reconcile(laterResultJob, laterResult, 4) and not FC.Queue.ReconcilePartial(laterResultJob, laterResult),
    "an earlier checkpoint cannot settle or replay a later native result with no matching carried observation")
assert(FC.Queue.Cancel(laterResultJob.id))

local rivalPlan = plan(2)
rivalPlan.revision = "unrelated-edit"
local rival = assert(FC.Queue.Accept(rivalPlan, function() return copy(rivalPlan) end))
local revised = plan(1)
revised.revision = "edit-only-remaining"
local replacement = assert(FC.Queue.Accept(revised, function() return copy(revised) end, partialJob))
assert(partialJob.status == "replaced" and partialJob.replacement == replacement.id)
assert(not FC.Queue.Cancel(partialJob.id) and partialJob.status == "replaced", "replacement history must stay intact")
assert(partialTask.completedExecutions == 1 and partialTask.evidence.afterOutput == 7,
    "editing remaining work lost completed craft history")
assert(FC.Queue.GetJob(rival.id) == rival and FC.Queue.Reserved()["100"] == 3)

local prerequisite = replacement.tasks[2]
assert(FC.Queue.Begin(replacement, prerequisite, {beforeOutput = 0, batch = 1}))
FC.Queue.InvalidateRecipes({recipesById = {final = {learned = false}}})
assert(replacement.status == "running" and replacement.invalidatedAfterAction)
assert(replacement.reservations["100"] == 1, "unlearning released stock during an active action")
FC.Queue.CraftEvent(replacement, prerequisite, 1)
assert(FC.Queue.Reconcile(replacement, prerequisite, 2))
assert(replacement.status == "invalidated" and next(replacement.reservations) == nil)

local interruptedPlan = plan(1)
interruptedPlan.revision = "unlearn-uncertain-batch"
interruptedPlan.tasks[2].executions = 2
interruptedPlan.tasks[2].outputQuantity = 4
local interrupted = assert(FC.Queue.Accept(interruptedPlan, function() return copy(interruptedPlan) end))
local interruptedTask = interrupted.tasks[2]
assert(FC.Queue.Begin(interrupted, interruptedTask, {beforeOutput = 0, batch = 2}))
FC.Queue.CraftEvent(interrupted, interruptedTask, 1)
assert(not FC.Queue.AbortBeforeSubmission(interrupted, interruptedTask, interruptedTask.evidence),
    "matched craft evidence prevents aborting a dispatched attempt")
assert(not FC.Queue.Reconcile(interrupted, interruptedTask, 2) and interruptedTask.evidence.carriedResult)
FC.Queue.MarkUncertain(interrupted, interruptedTask, "batch interrupted")
FC.Queue.InvalidateRecipes({recipesById = {bolt = {learned = false}}})
assert(interrupted.status == "uncertain" and interrupted.reservations["100"] == 1)
FC.Queue.Initialize(saved) -- the deferred invalidation survives reload
assert(FC.Queue.ReconcilePartial(interrupted, interruptedTask))
assert(interrupted.status == "invalidated" and next(interrupted.reservations) == nil
    and interruptedTask.completedExecutions == 1 and interruptedTask.remainingExecutions == 1,
    "verified partial output survives invalidation of the unlearned remainder")

local completedPlan = plan(1)
completedPlan.revision = "unlearn-but-final-action-complete"
completedPlan.tasks = {completedPlan.tasks[2]}
completedPlan.rootRecipeId, completedPlan.rootItemID = "bolt", 200
completedPlan.tree.itemID = 200
local completed = assert(FC.Queue.Accept(completedPlan, function() return copy(completedPlan) end))
local completedTask = completed.tasks[1]
assert(FC.Queue.Begin(completed, completedTask, {beforeOutput = 0, batch = 1}))
FC.Queue.InvalidateRecipes({recipesById = {bolt = {learned = false}}})
assert(completed.status == "running" and completed.reservations["100"] == 1)
FC.Queue.CraftEvent(completed, completedTask, 1)
assert(FC.Queue.Reconcile(completed, completedTask, 2))
assert(completed.status == "complete" and completedTask.completedExecutions == 1
    and next(completed.reservations) == nil, "a fully confirmed final craft remains complete")

assert(FC.Queue.Initialize({}))
local function acceptForOrdering(label, owned)
    local request = plan(owned)
    request.revision = label
    return assert(FC.Queue.Accept(request, function() return copy(request) end))
end
local first = acceptForOrdering("first", 1)
local invalidated = acceptForOrdering("invalidated", 2)
local last = acceptForOrdering("last", 3)
invalidated.status, invalidated.reservations = "invalidated", {}
local reserved = FC.Queue.Reserved()["100"]
assert(FC.Queue.Move(last.id, -1))
local ordered = FC.Queue.GetJobs()
assert(ordered[1] == last and ordered[2] == invalidated and ordered[3] == first
    and FC.Queue.Reserved()["100"] == reserved, "an invalidated job must preserve its history without obstructing reordering")

-- Two sub-combines share one shopping line. The first can use the credited
-- units before the rest arrive, and its finished work cannot spend them twice.
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Planner.lua"))("FluxLogistics", FC)
local partialSaved = {}
assert(FC.Queue.Initialize(partialSaved))
local physical = 0
FC.InventoryAdapter = {Count = function() return physical end}
local function knownRecipe(id, output, reagents)
    return {id = id, professionId = 171, characterKey = FC.state.characterKey, outputItemID = output,
        outputKind = "item", learned = true, completeness = "complete", yield = 1, reagents = reagents}
end
local short = knownRecipe(1, 201, {{itemID = 300, quantity = 2}})
local long = knownRecipe(2, 202, {{itemID = 300, quantity = 8}})
local final = knownRecipe(3, 203, {{itemID = 202, quantity = 1}, {itemID = 201, quantity = 1}})
local function previewShared()
    return FC.Planner.Preview({rootRecipeId = 3, quantity = 1, characterKey = FC.state.characterKey,
        catalog = {recipesById = {short, long, final}, byOutput = {[201] = {1}, [202] = {2}}},
        quotes = {[300] = 10}})
end
local shared = assert(FC.Queue.Accept(previewShared(), previewShared))
assert(#shared.tasks == 3 and #shared.requirements == 1 and shared.requirements[1].quantity == 10)
local longTask, shortTask = shared.tasks[1], shared.tasks[2]
assert(shortTask.recipeId == 1 and longTask.recipeId == 2 and not FC.Queue.NextTask(171, shared))
physical = 2
assert(FC.Queue.CreditAcquisition(shared, 1, 2, physical) == 2)
local selectedJob, selectedTask = FC.Queue.NextTask(171, shared)
assert(selectedJob == shared and selectedTask == shortTask and not FC.Queue.CanProcess(shared, longTask))
assert(FC.Queue.Begin(shared, shortTask, {beforeOutput = 0, batch = 1}))
FC.Queue.CraftEvent(shared, shortTask, 1)
physical = 0
assert(FC.Queue.Reconcile(shared, shortTask, 1))
assert(shortTask.status == "complete" and not shared.reservations["300"] and not FC.Queue.NextTask(171, shared))

local longBranch, shortBranch = shared.tree.children[1], shared.tree.children[2]
assert(longBranch.itemID == 202 and shortBranch.itemID == 201)
assert(FC.Queue.AcquisitionRemaining(shared, shared.requirements[1]) == 8,
    "receipts stay shared by both branches of the plan")


physical = 6
assert(FC.Queue.CreditAcquisition(shared, 1, 6, physical) == 6)
FC.Queue.Initialize(partialSaved)
assert(shared.requirements[1].remaining == 2 and shared.reservations["300"] == 6
    and not FC.Queue.CanProcess(shared, longTask), "the prior craft's two units cannot count toward its sibling")
physical = 8
assert(FC.Queue.CreditAcquisition(shared, 1, 2, physical) == 2)
selectedJob, selectedTask = FC.Queue.NextTask(171, shared)
assert(selectedJob == shared and selectedTask == longTask)
assert(FC.Queue.Begin(shared, longTask, {beforeOutput = 0, batch = 1}))
FC.Queue.CraftEvent(shared, longTask, 1)
assert(FC.Queue.Reconcile(shared, longTask, 1) and not shared.reservations["300"])
selectedJob, selectedTask = FC.Queue.NextTask(171, shared)
assert(selectedJob == shared and selectedTask.recipeId == 3)

-- A positive learned-rank observation invalidates outstanding work while
-- retaining exact accepted recipes and native evidence after a reload.
FC.target = "forever"
local rankSaved = {}
assert(FC.Queue.Initialize(rankSaved))
local rankPlan = plan(2)
rankPlan.tasks[2].recipeId, rankPlan.tasks[2].executions = 41, 2
rankPlan.requirements = {{kind = "vendor", itemID = 300, quantity = 1}}
local function acceptRankPlan(revision)
    rankPlan.revision = revision
    return assert(FC.Queue.Accept(rankPlan, function() return copy(rankPlan) end))
end
local idleRank, activeRank = acceptRankPlan("idle-rank"), acceptRankPlan("active-rank")
local rankTask = activeRank.tasks[2]
assert(FC.Queue.Begin(activeRank, rankTask, {beforeOutput = 0, batch = 2}))
FC.Queue.CraftEvent(activeRank, rankTask, 1)
assert(not FC.Queue.Reconcile(activeRank, rankTask, 2) and rankTask.evidence.carriedResult)

local rankReason = FC.L.clients.supersededRank
local rankCatalog = {recipesById = {[41] = {id = 41, learned = true,
    supersededByRecipeID = 42, blockedReason = rankReason}}}
FC.Queue.InvalidateRecipes(rankCatalog)
assert(idleRank.status == "invalidated" and idleRank.invalidationReason == rankReason
    and idleRank.tasks[2].recipeId == 41 and idleRank.tasks[2].blocker == rankReason
    and next(idleRank.reservations) == nil and #FC.Queue.GetRequirements(idleRank) == 0)
assert(FC.Queue.CreditAcquisition(idleRank, 1, 1, 1) == 0 and not next(idleRank.reservations),
    "a stale carried-stock reconciliation cannot reallocate inventory to an invalidated job")
assert(activeRank.status == "running" and activeRank.reservations["100"] == 2
    and activeRank.invalidatedActiveReason == rankReason, "active craft retains the exact handle and its reservations")
FC.Queue.Initialize(rankSaved)
assert(FC.Queue.ReconcilePartial(activeRank, rankTask))
assert(activeRank.status == "invalidated" and activeRank.invalidationReason == rankReason
    and rankTask.recipeId == 41 and rankTask.blocker == rankReason and rankTask.completedExecutions == 1
    and next(activeRank.reservations) == nil and #FC.Queue.GetRequirements(activeRank) == 0)

local clearSaved = {}
assert(FC.Queue.Initialize(clearSaved))
local function clearPlan(revision, owned)
    local candidate = plan(owned)
    candidate.revision = revision
    candidate.tasks[2].executions, candidate.tasks[2].outputQuantity = 2, 4
    candidate.summary.requested = 1
    return candidate
end
local clearablePlan = clearPlan("clearable", 3)
local clearable = assert(FC.Queue.Accept(clearablePlan, function() return copy(clearablePlan) end))
local livePlan = clearPlan("live-craft-clear", 1)
livePlan.requirements = {{kind = "auction", itemID = 380, quantity = 5}}
local liveJob = assert(FC.Queue.Accept(livePlan, function() return copy(livePlan) end))
local unrelatedPlan = clearPlan("not-cleared-by-row", 2)
local unrelated = assert(FC.Queue.Accept(unrelatedPlan, function() return copy(unrelatedPlan) end))
assert(FC.Queue.CanGroup(clearable, liveJob), "only the accepted job lots keep separate material limits")
local directRoute = copy(liveJob)
directRoute.tasks = {directRoute.tasks[1]}
assert(FC.Queue.CanGroup(liveJob, directRoute), "carried intermediates can replace default Auto production")
directRoute.tasks[1].inputs = {{itemID = 920, quantity = 1, slotIndex = 1}}
assert(not FC.Queue.CanGroup(liveJob, directRoute), "different exact reagent selections stay separate")
local otherDestination = copy(liveJob)
otherDestination.goal.destination = {actorKey = "actor-B", locationKey = "bags"}
assert(not FC.Queue.CanGroup(liveJob, otherDestination))
local explicitSource = copy(liveJob)
explicitSource.goal.sourceChoices = {["380"] = {source = "vendor"}}
assert(not FC.Queue.CanGroup(liveJob, explicitSource))
local liveTask = liveJob.tasks[2]
assert(FC.Queue.Begin(liveJob, liveTask, {beforeOutput = 0, batch = 2}))
FC.Queue.CraftEvent(liveJob, liveTask, 1, 2)
assert(not FC.Queue.Reconcile(liveJob, liveTask, 2) and liveTask.evidence.carriedResult)
assert(not FC.Queue.Cancel(liveJob.id) and not FC.Queue.Clear({clearable, copy(liveJob)}) and clearable.status == "queued",
    "immediate cancel leaves an active craft alone and scoped Clear rejects stale job objects")
assert(FC.Queue.Clear({clearable, liveJob}) and clearable.status == "cancelled" and FC.Queue.IsClearing(liveJob)
    and unrelated.status == "queued" and FC.Queue.Cancel(unrelated.id),
    "clearing a row hides only its jobs and defers the active craft result")
assert(liveJob.reservations["100"] == 1 and not FC.Queue.CanProcess(liveJob, liveJob.tasks[1])
    and not FC.Queue.CanReplace(liveJob) and FC.Queue.OutstandingOutput(liveJob) == 0
    and #FC.Queue.GetRequirements(liveJob) == 0 and liveTask.status == "in_flight",
    "Clear hides future work but preserves the exact native attempt and holds")
assert(FC.Queue.Initialize(clearSaved))
assert(liveJob.status == "cancelled" and liveTask.completedExecutions == 1 and liveTask.evidence.afterOutput == 2
    and liveTask.remainingExecutions == 1 and next(FC.Queue.Reserved()) == nil
    and FC.Queue.CanGroup(clearable, liveJob), "reload archives cleared work and retains the exact confirmed partial result")

for _, source in ipairs({"auction", "vendor"}) do
    local shoppingPlan = clearPlan("issued-shopping-clear-" .. source, 2)
    shoppingPlan.requirements = {{kind = source, itemID = 381, quantity = 5}}
    local shoppingJob = assert(FC.Queue.Accept(shoppingPlan, function() return copy(shoppingPlan) end))
    local shoppingRequirement = shoppingJob.requirements[1]
    shoppingRequirement.auctionAwaiting, shoppingRequirement.auctionSpent = 2, 120
    shoppingJob.acquisition = {kind = "auction", status = "issued", index = 1, quantity = 2}
    assert(FC.Queue.Clear() and FC.Queue.IsClearing(shoppingJob) and shoppingJob.auctionReceiptsReleased
        and shoppingJob.reservations["100"] == 2 and shoppingJob.acquisition.status == "issued")
    shoppingRequirement.auctionAwaiting, shoppingRequirement.auctionSpent = 4, 240
    local confirmedAction = shoppingJob.acquisition
    confirmedAction.status, shoppingJob.lastAcquisition, shoppingJob.acquisition = "confirmed", confirmedAction, nil
    assert(FC.Queue.FinishDeferredInvalidation(shoppingJob) and shoppingJob.status == "cancelled"
        and shoppingJob.lastAcquisition == confirmedAction and #FC.Queue.GetRequirements(shoppingJob) == 0
        and shoppingRequirement.kind == source
        and shoppingRequirement.auctionAwaiting == 4 and shoppingRequirement.auctionSpent == 240
        and next(FC.Queue.Reserved()) == nil, "clearing preserves paid receipts for either planned source")
end

local uncertainPlan = clearPlan("unconfirmed-shopping-clear", 2)
uncertainPlan.requirements = {{kind = "vendor", itemID = 382, quantity = 5}}
local uncertainJob = assert(FC.Queue.Accept(uncertainPlan, function() return copy(uncertainPlan) end))
local uncertainAction = {kind = "vendor", status = "issued", index = 1, quantity = 5}
uncertainJob.acquisition = uncertainAction
assert(FC.Queue.Clear() and FC.Queue.IsClearing(uncertainJob))
uncertainAction.status = "uncertain"
FC:Emit("ACQUISITION_CHANGED", "uncertain", {job = uncertainJob})
assert(uncertainJob.status == "cancelled" and uncertainJob.acquisition == uncertainAction
    and uncertainJob.acquisition.status == "uncertain" and next(FC.Queue.Reserved()) == nil,
    "an unresolved receipt retains its journal and cannot leave a hidden clearing job in the way")

do
    local vendorSave = {}
    assert(FC.Queue.Initialize(vendorSave))
    local purchasePlan = clearPlan("parallel-vendor-receipts", 2)
    purchasePlan.requirements = {
        {kind = "vendor", itemID = 811, quantity = 5},
        {kind = "vendor", itemID = 812, quantity = 7},
        {kind = "vendor", itemID = 813, quantity = 9},
        {kind = "vendor", itemID = 811, quantity = 2},
    }
    local function accept(revision)
        purchasePlan.revision = revision
        return assert(FC.Queue.Accept(purchasePlan, function() return copy(purchasePlan) end))
    end
    local function journal(index, quantity)
        return {kind = "vendor", status = "issued", index = index, quantity = quantity, credited = 0}
    end
    local order = accept("parallel-vendor-receipts")
    local thread, dye, leather = journal(1, 5), journal(2, 7), journal(3, 9)
    order.acquisition = {kind = "bank", status = "issued", index = 1}
    assert(not FC.Queue.AddVendorAcquisition(order, dye), "a non-vendor receipt remains exclusive")
    order.acquisition = nil
    assert(FC.Queue.AddVendorAcquisition(order, thread))
    thread.dispatching = true
    assert(not FC.Queue.AddVendorAcquisition(order, dye), "a native call cannot re-enter the vendor pass")
    thread.dispatching = nil
    assert(not FC.Queue.AddVendorAcquisition(order, journal(4, 2)), "the same SKU still waits for its earlier receipt")
    assert(FC.Queue.AddVendorAcquisition(order, leather) and FC.Queue.AddVendorAcquisition(order, dye))
    local actions = FC.Queue.Acquisitions(order)
    assert(actions[1] == thread and actions[2] == dye and actions[3] == leather
        and FC.Queue.GetAcquisition(order) == thread and FC.Queue.GetAcquisition(order, 3) == leather)
    assert(not FC.Queue.CanReplace(order) and not FC.Queue.Cancel(order.id), "all issued materials protect the order")
    assert(FC.Queue.CreditAcquisition(order, 3, 9, 9) == 9 and leather.status == "confirmed"
        and not FC.Queue.GetAcquisition(order, 3) and FC.Queue.GetAcquisition(order) == thread,
        "stock for a supplemental material only resolves its own receipt")
    assert(FC.Queue.CreditAcquisition(order, 1, 5, 5) == 5 and thread.status == "confirmed"
        and FC.Queue.GetAcquisition(order) == dye and not order.vendorAcquisitions,
        "settling the primary material promotes the outstanding receipt")
    assert(FC.Queue.HasIssuedAcquisition(order) and not FC.Queue.Cancel(order.id))
    assert(FC.Queue.CreditAcquisition(order, 2, 7, 7) == 7 and dye.status == "confirmed"
        and not FC.Queue.GetAcquisition(order) and FC.Queue.CanReplace(order))

    local reloaded = accept("parallel-vendor-reload")
    thread, dye = journal(1, 5), journal(2, 7)
    assert(FC.Queue.AddVendorAcquisition(reloaded, thread) and FC.Queue.AddVendorAcquisition(reloaded, dye))
    thread.status, dye.dispatching = "uncertain", true
    assert(FC.Queue.HasIssuedAcquisition(reloaded) and not FC.Queue.Cancel(reloaded.id),
        "an uncertain primary receipt cannot hide a still-issued supplemental receipt")
    assert(FC.Queue.Initialize(copy(vendorSave)))
    reloaded = assert(FC.Queue.GetJob(reloaded.id))
    actions = FC.Queue.Acquisitions(reloaded)
    assert(#actions == 2 and actions[1].status == "uncertain" and actions[2].status == "uncertain"
        and not actions[2].dispatching and not FC.Queue.HasIssuedAcquisition(reloaded)
        and not FC.Queue.CanReplace(reloaded), "all outstanding receipts survive reload and require observation or review")
    assert(FC.Queue.CanCraftWithAcquisition(reloaded),
        "uncertain vendor receipts leave unrelated carried craft steps eligible")
    actions[2].dispatching = true
    assert(not FC.Queue.CanCraftWithAcquisition(reloaded), "an active supplemental dispatch blocks the craft")
    actions[2].dispatching, actions[2].status = nil, "issued"
    assert(not FC.Queue.CanCraftWithAcquisition(reloaded), "an issued supplemental receipt still blocks the craft")
    actions[2].status, actions[1].kind = "uncertain", "bank"
    assert(not FC.Queue.CanCraftWithAcquisition(reloaded), "non-vendor acquisitions remain exclusive")
    actions[1].kind = "vendor"
    assert(FC.Queue.CanCraftWithAcquisition(reloaded)
        and FC.Queue.Acquisitions(reloaded)[2] == actions[2], "receipt order and ownership stay intact")
    assert(not FC.Queue.CloseAcquisition(reloaded, thread), "a superseded receipt cannot affect a reloaded order")
    assert(FC.Queue.CloseAcquisition(reloaded, actions[2]) and FC.Queue.GetAcquisition(reloaded) == actions[1])
    assert(FC.Queue.CloseAcquisition(reloaded) and not FC.Queue.GetAcquisition(reloaded))

    local clearing = accept("parallel-vendor-clear")
    thread, dye = journal(1, 5), journal(2, 7)
    assert(FC.Queue.AddVendorAcquisition(clearing, thread) and FC.Queue.AddVendorAcquisition(clearing, dye))
    thread.status = "uncertain"
    assert(FC.Queue.Clear() and FC.Queue.IsClearing(clearing))
    assert(FC.Queue.CreditAcquisition(clearing, 2, 7, 7) == 7
        and clearing.status == "cancelled" and FC.Queue.GetAcquisition(clearing) == thread,
        "Clear waits for all issued receipts and archives unresolved items separately")
end

local materialSave = {}
assert(FC.Queue.Initialize(materialSave))
local materialPlan = plan(0)
materialPlan.revision = "material-protection"
materialPlan.tasks[1].inputs = {{itemID = 200, quantity = 2}, {itemID = 8100, quantity = 1}}
materialPlan.tasks[2].inputs = {{itemID = "8101", quantity = 2}}
assert(next(FC.Queue.GetCraftMaterialIDs()) == nil, "an unaccepted plan does not protect items")
local materialJob = assert(FC.Queue.Accept(materialPlan, function() return copy(materialPlan) end))
local producer, parent = materialJob.tasks[2], materialJob.tasks[1]
producer.remainingExecutions = nil -- Saved jobs can predate the cached execution remainder.
assert(FC.Queue.Initialize(materialSave))
assert(FC.Queue.SetPaused(materialJob.id, true))
local needed = FC.Queue.GetCraftMaterialIDs()
assert(needed[200] and needed[8100] and needed[8101] and not needed[900] and not needed[100]
    and needed == FC.Queue.GetCraftMaterialIDs(), "accepted exact pending inputs stay protected while paused")
FC.state.characterKey = "actor-B"
assert(next(FC.Queue.GetCraftMaterialIDs()) == nil, "actor change invalidates the cached material set")
FC.state.characterKey = "actor-A"
assert(FC.Queue.SetPaused(materialJob.id, false))
assert(FC.Queue.Begin(materialJob, producer, {beforeOutput = 0, batch = 1}))
FC.Queue.CraftEvent(materialJob, producer, 1, 2)
assert(FC.Queue.Reconcile(materialJob, producer, 2))
needed = FC.Queue.GetCraftMaterialIDs()
assert(needed[200] and needed[8100] and not needed[8101], "only the unfinished parent keeps protection")
assert(FC.Queue.Begin(materialJob, parent, {beforeOutput = 0, batch = 1}))
FC.Queue.CraftEvent(materialJob, parent, 1, 1)
assert(FC.Queue.Reconcile(materialJob, parent, 1) and next(FC.Queue.GetCraftMaterialIDs()) == nil)

materialPlan.revision = "material-protection-clear"
local clearingMaterials = assert(FC.Queue.Accept(materialPlan, function() return copy(materialPlan) end))
assert(FC.Queue.Begin(clearingMaterials, clearingMaterials.tasks[2], {beforeOutput = 0, batch = 1}))
assert(FC.Queue.Clear() and FC.Queue.IsClearing(clearingMaterials))
needed = FC.Queue.GetCraftMaterialIDs()
assert(needed[8101] and not needed[8100] and not needed[200], "clearing protects only the issued task's inputs")
FC.Queue.MarkUncertain(clearingMaterials, clearingMaterials.tasks[2])
assert(FC.Queue.GetCraftMaterialIDs()[8101], "unreconciled exact inputs remain protected")
assert(FC.Queue.FinishDeferredInvalidation(clearingMaterials) and next(FC.Queue.GetCraftMaterialIDs()) == nil)

do
    local previousVersion, previousBuild = FC.version, FC.state.clientBuild
    FC.version, FC.state.clientBuild = "0.2.44-dev", 71037
    local recoverySave = {}
    assert(FC.Queue.Initialize(recoverySave))
    local fiveBags = plan(125)
    fiveBags.revision, fiveBags.rootRecipeId, fiveBags.rootItemID = "stopped-tailoring", 12079, 10051
    fiveBags.summary.requested = 5
    fiveBags.goal = {intent = "additional", destination = {actorKey = FC.state.characterKey, locationKey = "bags"}}
    fiveBags.tree.children[1].itemID = 4338
    local root, bolts = fiveBags.tasks[1], fiveBags.tasks[2]
    root.recipeId, root.outputItemID, root.executions, root.outputQuantity = 12079, 10051, 5, 5
    bolts.recipeId, bolts.professionId, bolts.outputItemID, bolts.yield = 3865, 197, 4339, 1
    bolts.executions, bolts.outputQuantity, bolts.inputs = 25, 25, {{itemID = 4338, quantity = 125}}
    local order = assert(FC.Queue.Accept(fiveBags, function() return copy(fiveBags) end))
    local bags, boltTask = order.tasks[1], order.tasks[2]
    local function beginBatch(batch, beforeOutput)
        assert(FC.Queue.Begin(order, boltTask, {batch = batch, beforeOutput = beforeOutput, maxYield = 1,
            recipeId = 3865, professionId = 197}))
    end
    beginBatch(12, 0)
    FC.Queue.CraftEvent(order, boltTask, 12, 12)
    assert(FC.Queue.Reconcile(order, boltTask, 12))
    beginBatch(13, 12)
    FC.Queue.MarkUncertain(order, boltTask, "The native craft stopped. Review any unconfirmed output.")
    local evidence = boltTask.evidence
    assert(evidence.sawCraftEvent == false and not evidence.carriedResult
        and FC.Queue.GetNativeReplanTask(order) == boltTask, "the stopped handoff can be replanned on 0.2.44")

    FC.version = "0.2.46-dev"
    assert(FC.Queue.Initialize(recoverySave))
    local interrupted = FC.L.execInterrupted
    FC.L.execInterrupted = "The craft stopped."
    local failed, pendingRoot = FC.Queue.GetNativeReplanTask(order)
    FC.L.execInterrupted = interrupted
    assert(failed == boltTask and pendingRoot == bags and boltTask.status == "uncertain"
        and boltTask.evidence == evidence and boltTask.completedExecutions == 12 and boltTask.remainingExecutions == 13
        and order.reservations["4338"] == 65 and order.producedReservations["4339"] == 12,
        "upgrading preserves eligibility for explicit recovery and never credits or replays unobserved work")
    FC.state.clientBuild = 71038
    assert(not FC.Queue.GetNativeReplanTask(order), "historical evidence still needs the same client build")
    FC.state.clientBuild, evidence.addonVersion = 71037, "0.2.43-dev"
    assert(not FC.Queue.GetNativeReplanTask(order), "other historical evidence formats remain ineligible")
    for _, version in ipairs({"0.2.45-dev", "0.2.46-dev", "0.2.47-dev"}) do
        evidence.addonVersion, evidence.dispatch = version, "process"
        assert(FC.Queue.GetNativeReplanTask(order) == boltTask,
            "a previously stopped direct Process attempt remains eligible for bags recovery")
    end
    evidence.dispatch = "other"
    assert(not FC.Queue.GetNativeReplanTask(order), "an unrecognized historical dispatch mode remains ineligible")
    FC.version, FC.state.clientBuild = previousVersion, previousBuild
end

do
    local previousVersion, previousBuild = FC.version, FC.state.clientBuild
    FC.version, FC.state.clientBuild = "0.2.46-dev", 71037
    local interruptedSave = {}
    assert(FC.Queue.Initialize(interruptedSave))
    local interruptedPlan = plan(4)
    local order = assert(FC.Queue.Accept(interruptedPlan, function() return copy(interruptedPlan) end))
    local current = order.tasks[2]
    local context = {batch = 1, beforeOutput = 12, recipeId = current.recipeId, professionId = current.professionId}
    assert(FC.Queue.Begin(order, current, context))
    local stopped = current.evidence
    stopped.interruptedCastGUID = "Cast-exact-interruption"
    assert(not FC.Queue.ResumeInterrupted(order, current, copy(stopped)), "only the active journal may return to Queue")
    assert(FC.Queue.ResumeInterrupted(order, current, stopped, "interrupted"))
    assert(order.status == "queued" and current.status == "pending" and not current.evidence
        and order.reservations["100"] == 4 and current.remainingExecutions == 1 and current.completedExecutions == 0)
    assert(FC.Queue.Initialize(interruptedSave))
    local archived = current.interruptedAttempts[1]
    assert(FC.Queue.GetJob(order.id) == order and FC.Queue.CanProcess(order, current)
        and archived.evidence.interruptedCastGUID == "Cast-exact-interruption" and archived.reason == "interrupted",
        "the same pending operation and its stopped history survive a reload")
    assert(FC.Queue.Begin(order, current, context))
    assert(not FC.Queue.ResumeInterrupted(order, current, stopped), "old cancellation cannot end a new submission")
    FC.Queue.CraftEvent(order, current, 1, 2)
    assert(not FC.Queue.ResumeInterrupted(order, current, current.evidence), "a matched craft must reconcile normally")
    assert(FC.Queue.Reconcile(order, current, 14) and #current.interruptedAttempts == 1
        and current.completedExecutions == 1 and order.tasks[1].status == "pending")
    FC.version, FC.state.clientBuild = previousVersion, previousBuild
end

do
    local bolts = {taskId = "bolts", recipeId = 3839, outputItemID = 4305, status = "pending",
        executions = 5, remainingExecutions = 5, inputs = {{itemID = 4306, quantity = 20}},
        allocations = {{requirementId = "cloth", itemID = 4306, quantity = 20}}}
    local final = {taskId = "pack", recipeId = 6693, outputItemID = 5764, status = "pending",
        executions = 1, remainingExecutions = 1, dependencies = {"bolts"},
        inputs = {{itemID = 4305, quantity = 5}, {itemID = 2605, quantity = 1}},
        allocations = {{requirementId = "dye", itemID = 2605, quantity = 1}}}
    local order = {status = "queued", rootRecipeId = final.recipeId, rootItemID = final.outputItemID,
        tasks = {bolts, final}, allocations = {}, reservations = {["4306"] = 8}, producedReservations = {},
        requirements = {{requirementId = "cloth", itemID = 4306, kind = "auction", quantity = 20, remaining = 12},
            {requirementId = "dye", itemID = 2605, kind = "vendor", quantity = 1, remaining = 1}}}
    assert(FC.Queue.CanProcess(order, bolts, 2) and not FC.Queue.CanProcess(order, bolts, 3),
        "already credited cloth allows a partial bolt batch even when a later step needs green dye")
    assert(not FC.Queue.CanProcess(order, final), "a blocked consumer still requires its own materials and bolts")
    final.inputs[#final.inputs + 1] = {itemID = 4306, quantity = 4}
    assert(FC.Queue.CraftExecutionLimit(order, bolts) == 1, "keep the shared cloth earmarked for another step")
end

do
    local previousVersion, previousBuild = FC.version, FC.state.clientBuild
    FC.version, FC.state.clientBuild = "0.2.74-dev", 71139
    local craftSave = {}
    assert(FC.Queue.Initialize(craftSave))
    local inputs = {{itemID = 4305, quantity = 90}, {itemID = 2605, quantity = 18},
        {itemID = 2321, quantity = 54}, {itemID = 4234, quantity = 54}}
    local root = {taskId = "t1", recipeId = 6693, professionId = 197, outputItemID = 5764, outputKind = "item",
        executions = 18, outputQuantity = 18, yield = 1, yieldMax = 1, inputs = inputs}
    local children = {}
    for _, input in ipairs(inputs) do
        children[#children + 1] = {itemID = input.itemID, required = input.quantity, ownedUsed = input.quantity,
            source = "Owned", children = {}}
    end
    local packPlan = {status = "ready", revision = "stopped-packs", rootRecipeId = 6693, rootItemID = 5764,
        summary = {requested = 18, output = 18}, tasks = {root}, allocations = {}, requirements = {},
        goal = {intent = "additional", destination = {actorKey = FC.state.characterKey, locationKey = "bags"}},
        tree = {itemID = 5764, required = 18, source = "Make", children = children}}
    local job = assert(FC.Queue.Accept(packPlan, function() return copy(packPlan) end))
    local task = job.tasks[1]
    assert(FC.Queue.Begin(job, task, {batch = 18, beforeOutput = 0, maxYield = 1, recipeId = 6693,
        professionId = 197, dispatch = "process", inventoryRevision = "syndicator:2:225:1023"}))
    FC.Queue.SaveCraftStock(job, task, "syndicator", {[4305] = {before = 91, perCraft = 5},
        [2605] = {before = 18, perCraft = 1}, [2321] = {before = 54, perCraft = 3},
        [4234] = {before = 54, perCraft = 3}})
    FC.Queue.CraftEvent(job, task, 2, 2)
    FC.Queue.RecordCraftProgress(job, task, 2, true)
    assert(not FC.Queue.Reconcile(job, task, 2) and task.evidence.carriedResult.executions == 2)
    FC.Queue.CraftEvent(job, task, 1, 1)
    task.evidence.exactPlayerCastCount = 3
    FC.Queue.MarkUncertain(job, task, FC.L.execClosed)

    FC.version = "0.2.75-dev"
    assert(FC.Queue.Initialize(craftSave))
    local counts = {[5764] = 0, [4305] = 76, [2605] = 15, [2321] = 45, [4234] = 45}
    local function carried(itemID) return counts[itemID] end
    assert(not FC.Queue.ReconcilePartial(job, task), "the two carried packs predate the third matched craft")
    assert(not FC.Queue.ReconcileSavedCraft(job, "builtin", carried),
        "a different source cannot corroborate the saved result or release the two-unit checkpoint")
    task.blocker = FC.L.execProviderChanged
    assert(not FC.Queue.ReconcileSavedCraft(job, "syndicator", carried),
        "a provider handover is different from a profession close even if the provider name matches")
    task.blocker = FC.L.execClosed
    counts[2605] = 16
    assert(not FC.Queue.ReconcileSavedCraft(job, "syndicator", carried) and job.status == "uncertain"
        and task.completedExecutions == 0, "a stale dye reading must not under-credit the third craft")
    counts[2605] = 15
    local dye = task.evidence.carriedStock.inputs[2605]
    task.evidence.carriedStock.inputs[2605] = nil
    assert(not FC.Queue.ReconcileSavedCraft(job, "syndicator", carried), "all four reagents must confirm the craft")
    task.evidence.carriedStock.inputs[2605] = dye
    assert(FC.Queue.ReconcileSavedCraft(job, "syndicator", carried) and job.status == "queued"
        and task.completedExecutions == 3 and task.remainingExecutions == 15
        and job.reservations["4305"] == 75 and job.reservations["2605"] == 15
        and job.reservations["2321"] == 45 and job.reservations["4234"] == 45
        and FC.Queue.CanProcess(job, task, 15) and not FC.Queue.ReconcileSavedCraft(job, "syndicator", carried),
        "three exact results with matching reagent use resume the same order once, even after posting all outputs")
    FC.version, FC.state.clientBuild = previousVersion, previousBuild
end

do
    local enchantSave = {}
    assert(FC.Queue.Initialize(enchantSave))
    local precursorID, dustID, baseID = 8108, 8109, 8110
    local craftAllocation = {producerTaskId = "mix", consumerTaskId = "apply", itemID = precursorID, quantity = 2}
    local vendorAllocation = {requirementId = "dust", consumerTaskId = "apply", itemID = dustID, quantity = 2}
    local preview = {
        status = "sourcing", revision = "two-enchants", rootRecipeId = 7420, outputKind = "enchant",
        goal = {intent = "additional", outputKind = "enchant",
            destination = {actorKey = FC.state.characterKey, locationKey = "bags"}},
        summary = {requested = 2, output = 2}, allocations = {craftAllocation, vendorAllocation},
        requirements = {{requirementId = "dust", kind = "vendor", itemID = dustID, quantity = 2}},
        tree = {source = "Make", required = 2, children = {
            {itemID = dustID, required = 4, ownedUsed = 2},
            {itemID = precursorID, required = 2, children = {{itemID = baseID, required = 1, ownedUsed = 1}}},
        }},
        tasks = {
            {taskId = "apply", kind = "enchant", outputKind = "enchant", recipeId = 7420, professionId = 333,
                executions = 2, yield = 1, outputQuantity = 2, dependencies = {"mix"},
                inputs = {{itemID = dustID, quantity = 4}, {itemID = precursorID, quantity = 2}},
                allocations = {craftAllocation, vendorAllocation}},
            {taskId = "mix", recipeId = 7777, professionId = 333, outputKind = "item", outputItemID = precursorID,
                executions = 1, yield = 2, outputQuantity = 2, inputs = {{itemID = baseID, quantity = 1}}, allocations = {}},
        },
    }
    local fabricatedOutput = copy(preview)
    fabricatedOutput.tasks[1].outputItemID = 1000
    assert(not FC.Queue.Accept(fabricatedOutput, function() return copy(fabricatedOutput) end),
        "equipment applications must never create inventory item IDs")
    local job = assert(FC.Queue.Accept(preview, function() return copy(preview) end))
    local apply = assert(FC.Queue.GetEnchantTask(job))
    local requirements = FC.Queue.GetRequirements(job)
    local counts = {[dustID] = 2, [baseID] = 1, [precursorID] = 0}
    local function carried(itemID) return counts[itemID] end
    assert(job.outputKind == "enchant" and not job.rootItemID and not apply.outputItemID
        and FC.Queue.VisibleOutstandingOutput(job) == 2 and not FC.Queue.GetBatchOrders(job))
    assert(#requirements == 1 and requirements[1].kind == "vendor"
        and requirements[1].itemID == dustID and requirements[1].quantity == 2
        and FC.Queue.GetCraftMaterialIDs()[dustID], "shopping and junk protection use real enchant inputs")
    assert(not FC.Queue.GetReadyEnchant(job, carried) and not FC.Queue.RecordEnchant(job, apply, "Cast-premature"))
    local nextJob, mix = FC.Queue.NextTask(333, job)
    assert(nextJob == job and mix.taskId == "mix" and FC.Queue.Begin(job, mix, {beforeOutput = 0, batch = 1}))
    FC.Queue.CraftEvent(job, mix)
    assert(FC.Queue.Reconcile(job, mix, 2) and job.producedReservations[tostring(precursorID)] == 2)
    assert(not FC.Queue.GetReadyEnchant(job, carried), "reservation alone cannot prove current carried reagents")
    counts[baseID], counts[precursorID] = 0, 2
    assert(FC.Queue.GetReadyEnchant(job, carried) == apply and not FC.Queue.CanProcess(job, apply)
        and not FC.Queue.NextTask(333, job), "only the native target route can perform the application")
    assert(FC.Queue.SetPaused(job.id, true) and not FC.Queue.GetReadyEnchant(job, carried))
    assert(not FC.Queue.RecordEnchant(job, copy(apply), "Cast-foreign-task"))
    counts[dustID], counts[precursorID] = 0, 1
    assert(FC.Queue.RecordEnchant(job, apply, "Cast-first-application"), "confirmed result can arrive while pausing")
    assert(job.status == "paused" and FC.Queue.VisibleOutstandingOutput(job) == 1
        and job.producedReservations[tostring(precursorID)] == 1 and job.reservations[tostring(dustID)] == nil)
    assert(FC.Queue.SetPaused(job.id, false) and not FC.Queue.GetReadyEnchant(job, carried))
    counts[dustID] = 2
    assert(FC.Queue.CreditAcquisition(job, 1, 2, counts[dustID]) == 2 and #FC.Queue.GetRequirements(job) == 0)
    assert(FC.Queue.Initialize(enchantSave) and FC.Queue.GetReadyEnchant(job, carried) == apply)
    assert(not FC.Queue.RecordEnchant(job, apply, "Cast-first-application")
        and FC.Queue.VisibleOutstandingOutput(job) == 1, "reload must not credit the same cast twice")
    counts[dustID], counts[precursorID] = 0, 0
    assert(FC.Queue.RecordEnchant(job, apply, "Cast-second-application") and job.status == "complete"
        and FC.Queue.VisibleOutstandingOutput(job) == 0 and #FC.Queue.GetOpenJobs() == 0
        and not next(FC.Queue.Reserved()) and not next(FC.Queue.GetCraftMaterialIDs()),
        "both applications are removed and their materials released after verified native completion")
end

do
    local crafter = {key = "fixture-crafter", name = "Fixture Crafter", currentlyActive = true}
    local alternate = {key = "fixture-alt", name = "Fixture Alt", currentlyActive = true}
    local active = crafter
    local namespace = {target = "era", state = {characterKey = active.key, build = 11509, db = {}},
        Pricing = {MaterialUnitPrice = function() end},
        NetworkInventory = {GetCurrentActor = function() return active end, GetActor = function() end},
        NetworkOrders = {GetScope = function() return "fixture-world" end}}
    local listeners = {}
    function namespace:On(event, listener) listeners[event] = listener end
    for _, name in ipairs({"Locale", "CraftOutput", "Graph", "NetworkCraftTooltip", "Queue"}) do
        assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", namespace)
    end
    local queue = namespace.Queue
    assert(queue.Initialize({}))
    local preview = plan(0)
    preview.summary.requested, preview.summary.output, preview.tree.required = 4, 4, 4
    local root, child = preview.tasks[1], preview.tasks[2]
    root.executions, root.yield, root.yieldMax, root.outputQuantity = 2, 2, 5, 4
    root.outputMastery = {masteryActive = true, masterySpellID = 26797}
    child.yieldMax = 5
    preview.tree.children[1] = {itemID = child.outputItemID, required = 1,
        source = "Make", recipeId = child.recipeId, taskId = child.taskId}
    local savedJob = assert(queue.Accept(preview, function() return copy(preview) end))
    local world = namespace.state.db.accountCraftQueue["fixture-world"]
    local initial = assert(world[crafter.key].jobs[1])
    assert(initial.rootOutputForecast.recipeId == preview.rootRecipeId
        and initial.rootOutputForecast.outputItemID == preview.rootItemID
        and initial.rootOutputForecast.yield == 2 and initial.rootOutputForecast.yieldMax == 5
        and initial.remainingRootCasts == 2 and initial.quantity == 4,
        "Publishing retains the exact accepted root forecast without changing the guaranteed request")
    local initialChild = assert(initial.tree.children[1].craftOutputs[1])
    assert(initialChild.minimum == 2 and initialChild.maximum == 5 and initialChild.casts == 1)

    savedJob.tasks[1].outputRangeUnknown, savedJob.tasks[1].yieldMaxBeforeBonus = true, 5
    listeners.CATALOG_CHANGED()
    local beforeBonus = assert(world[crafter.key].jobs[1].rootOutputForecast)
    assert(beforeBonus.yield == 2 and beforeBonus.yieldMaxBeforeBonus == 5 and not beforeBonus.yieldMax,
        "The published root retains the verified pre-bonus range separately from an unknown total cap")
    savedJob.tasks[1].outputRangeUnknown, savedJob.tasks[1].yieldMaxBeforeBonus = nil, nil
    listeners.CATALOG_CHANGED()

    savedJob.tasks[2].yieldMax = 6
    assert(queue.SetPaused(savedJob.id, true))
    local changed = assert(world[crafter.key].jobs[1])
    assert(initial.tree ~= changed.tree and initialChild.maximum == 5
        and changed.tree.children[1].craftOutputs[1].maximum == 6
        and changed.tree.children[1].craftOutputs[1].casts == 1,
        "Publishing updates a prerequisite's range when the existing task table and cast count are unchanged")

    local current = {id = child.recipeId, characterKey = crafter.key, outputItemID = child.outputItemID,
        outputKind = "item", learned = true, yield = child.yield, yieldMax = 7}
    namespace.Catalog = {Get = function(id) if id == current.id then return current end end}
    listeners.CATALOG_CHANGED()
    local refreshed = assert(world[crafter.key].jobs[1])
    assert(refreshed.tree.children[1].craftOutputs[1].maximum == 7 and savedJob.tasks[2].yieldMax == 6,
        "The Account queue republishes the same live prerequisite forecast used by FlowCraft")
    current.yieldMax = current.yield
    listeners.CATALOG_CHANGED()
    local baseline = assert(world[crafter.key].jobs[1])
    assert(baseline.tree.children[1].craftOutputs[1].maximum == 6,
        "A minimum-only recipe row preserves the accepted prerequisite range")

    local currentRoot = {id = root.recipeId, characterKey = crafter.key, build = 11509, outputItemID = root.outputItemID,
        legacy = true, outputKind = "item", learned = true, yield = 2, yieldMax = 4,
        outputProfile = {outputMin = 2, outputMax = 4, masteryActive = false, masterySpellID = 26797}}
    namespace.Catalog.GetRecipeForQueue = function(id)
        if id == currentRoot.id then return currentRoot end
        return namespace.Catalog.Get(id)
    end
    listeners.CATALOG_CHANGED()
    local rootNow = assert(world[crafter.key].jobs[1])
    assert(rootNow.rootOutputForecast.yieldMax == 4 and not rootNow.rootOutputForecast.outputMastery.masteryActive
        and rootNow.quantity == 4 and rootNow.remainingRootCasts == 2 and savedJob.tasks[1].yieldMax == 5
        and savedJob.tasks[1].outputMastery.masteryActive,
        "The Account queue republishes the current root forecast as one record without changing its casting commitment")
    currentRoot.yield = 1
    listeners.CATALOG_CHANGED()
    assert(world[crafter.key].jobs[1].rootOutputForecast.yieldMax == 5,
        "A different current minimum cannot replace the accepted forecast")
    currentRoot.yield, currentRoot.build = 2, 99999
    listeners.CATALOG_CHANGED()
    assert(world[crafter.key].jobs[1].rootOutputForecast.yieldMax == 5,
        "A current-looking recipe from another client build cannot replace the accepted forecast")
    namespace.Catalog.GetRecipeForQueue = nil

    local mixed = copy(preview)
    mixed.revision = "different-maxima"
    local extra = copy(root)
    extra.taskId, extra.yieldMax = "alternate-root", 3
    extra.outputMastery.masteryActive = false
    mixed.tasks[#mixed.tasks + 1] = extra
    mixed.summary.requested, mixed.summary.output, mixed.tree.required = 8, 8, 8
    local mixedJob = assert(queue.Accept(mixed, function() return copy(mixed) end))
    local mixedSnapshot = assert(world[crafter.key].jobs[2])
    assert(mixedSnapshot.rootOutputForecast.yield == 2 and not mixedSnapshot.rootOutputForecast.yieldMax
        and mixedSnapshot.remainingRootCasts == 4 and mixedSnapshot.rootOutputForecast.batch.minimum == 8
        and mixedSnapshot.rootOutputForecast.batch.maximum == 16,
        "Different exact per-cast caps keep their combined batch range")
    local updatedTask = mixedJob.tasks[#mixedJob.tasks]
    updatedTask.yield, updatedTask.yieldMax, updatedTask.outputQuantity = 3, 4, 6
    listeners.CATALOG_CHANGED()
    local mixedMinimum = assert(world[crafter.key].jobs[2].rootOutputForecast)
    assert(not mixedMinimum.yield and mixedMinimum.batch.minimum == 10 and mixedMinimum.batch.maximum == 18,
        "Different exact per-cast minimums keep their combined batch range")

    local batchPlan = copy(preview)
    local batchTask = batchPlan.tasks[1]
    batchPlan.revision, batchPlan.tasks = "own-batch-history", {batchTask}
    batchTask.executions, batchTask.outputQuantity, batchTask.dependencies = 3, 6, {}
    batchTask.outputMastery.masteryActive = false
    batchPlan.summary.requested, batchPlan.summary.output, batchPlan.tree.required = 6, 6, 6
    batchPlan.tree.children = {}
    local batchJob = assert(queue.Accept(batchPlan, function() return copy(batchPlan) end))
    batchTask = batchJob.tasks[1]
    assert(queue.Begin(batchJob, batchTask, {beforeOutput = 0, batch = 2, maxYield = 5,
        recipeId = batchTask.recipeId, professionId = batchTask.professionId}))
    queue.CraftEvent(batchJob, batchTask, 2, 7, 7)
    assert(queue.Reconcile(batchJob, batchTask, 7))
    namespace.state.clientBuild = 70576
    assert(queue.Begin(batchJob, batchTask, {beforeOutput = 7, batch = 1, maxYield = 6, sessionGeneration = 1,
        recipeId = batchTask.recipeId, professionId = batchTask.professionId}))
    local batchSnapshot = assert(world[crafter.key].jobs[3])
    assert(batchSnapshot.id == batchJob.id and batchSnapshot.rootCraftBatch.quantity == 7
        and batchSnapshot.rootCraftBatch.casts == 2 and not world[crafter.key].jobs[1].rootCraftBatch,
        "Only the job that settled the batch publishes the last verified result")
    assert(batchSnapshot.rootOutputForecast.yieldMax == 6 and batchSnapshot.remainingRootCasts == 1
        and batchTask.yieldMax == 5,
        "The Account snapshot publishes the submission cap for the submitted cast and preserves the accepted plan")

    active = alternate
    namespace.state.characterKey = active.key
    assert(queue.Initialize({}))
    local rows = queue.GetAccountCraftQueue()
    assert(rows[1].ownerKey == crafter.key and rows[1].recipeId == preview.rootRecipeId
        and rows[1].rootOutputForecast.yieldMax == 5 and rows[1].remainingRootCasts == 2
        and rows[1].rootOutputForecast.outputMastery.masterySpellID == 26797
        and rows[1].rootOutputForecast.outputMastery.masteryActive,
        "An alt can read the queued root range and mastery without the crafter's catalog")
    assert(rows[2].rootOutputForecast.batch.minimum == 10 and rows[2].rootOutputForecast.batch.maximum == 18,
        "A published mixed batch transfers to the alt with its exact minimum and maximum")
    assert(not rows[2].rootOutputForecast.outputMastery, "Conflicting mastery states cannot represent the whole order")
    assert(not rows[1].rootObservedOutput and rows[3].rootObservedOutput.quantity == 7
        and rows[3].rootObservedOutput.casts == 2,
        "An alt reads the confirmed total only for the order that settled the exact output")
    local recorded = batchSnapshot.rootObservedOutput
    recorded.ownerKey = alternate.key
    assert(not queue.GetAccountCraftQueue()[3].rootObservedOutput,
        "A record for a different owner cannot supply this order's confirmed count")
    recorded.ownerKey = crafter.key
    assert(not rows[1].rootCraftBatch and not rows[2].rootCraftBatch
        and rows[3].rootCraftBatch.quantity == 7 and rows[3].rootCraftBatch.casts == 2
        and rows[3].remainingRootCasts == 1 and rows[3].rootOutputForecast.outputMastery.masteryActive == false,
        "The alternate character sees the order's settled batch, remaining casts, and verified inactive mastery")
    batchSnapshot.rootCraftBatch.ownerKey = alternate.key
    assert(not queue.GetAccountCraftQueue()[3].rootCraftBatch, "A batch from a different owner is ignored")
    batchSnapshot.rootCraftBatch.ownerKey = crafter.key
    batchSnapshot.rootCraftBatch.jobID = savedJob.id
    assert(not queue.GetAccountCraftQueue()[3].rootCraftBatch, "A batch from another order is ignored")
    world[crafter.key].jobs[2].rootOutputForecast.batch.casts = 99
    local invalidBatch = queue.GetAccountCraftQueue()[2].rootOutputForecast
    assert(invalidBatch.mixed and not invalidBatch.batch,
        "A stale total cannot replace an unresolved mixed forecast")
    local published = assert(world[crafter.key].jobs[1])
    published.rootOutputForecast.outputMastery.masteryQuestID = 82090
    assert(not queue.GetAccountCraftQueue()[1].rootOutputForecast.outputMastery, "A record cannot mix two mastery identities")
    published.rootOutputForecast.outputItemID = 99999
    assert(not queue.GetAccountCraftQueue()[1].rootOutputForecast, "A mismatched item cannot supply an alt's accepted forecast")
    published.rootOutputForecast = nil
    local older = queue.GetAccountCraftQueue()[1]
    assert(not older.rootOutputForecast and older.remainingRootCasts == 2 and older.tree == published.tree,
        "An older saved queue remains readable with only its guaranteed quantities and branch forecast")
end

do
    local journal = {}
    local queue = FC.Queue
    assert(queue.Initialize(journal))
    local first = plan(0)
    first.tasks[1].dependencies = {}
    first.tasks[1].executions, first.tasks[1].outputQuantity = 2, 2
    first.tasks[2] = nil
    first.summary, first.goal = {requested = 2, output = 2}, {intent = "additional", quantity = 2, networkOrderID = 101}
    local second = copy(first)
    second.goal.networkOrderID = 102
    local orderA = assert(queue.Accept(first, function() return copy(first) end))
    local orderB = assert(queue.Accept(second, function() return copy(second) end))
    assert(orderA.id ~= orderB.id and not queue.CanGroup(orderA, orderB),
        "Identical recipes and quantities keep separate queue entries for each request")

    local unlinked = copy(first)
    unlinked.goal.networkOrderID = nil
    orderA.planSignature = queue.PlanSignature(unlinked)
    assert(queue.Initialize(journal))
    first.revision = "fresh-preview-of-existing-order"
    assert(not queue.Accept(first, function() return copy(first) end),
        "Reload must detect an existing request even when its old signature omitted the order ID")

    local third = copy(second)
    third.goal.networkOrderID = 103
    assert(not queue.Accept(third, function() return copy(second) end),
        "Revalidation must prove the same request as the displayed craft")

    for index, order in ipairs({orderA, orderB}) do
        local job, task = queue.NextReadyTask(197)
        assert(job == order and task.remainingExecutions == 2)
        assert(queue.Begin(job, task, {beforeOutput = (index - 1) * 2, batch = 2}))
        queue.CraftEvent(job, task, 2, 2)
        assert(queue.Reconcile(job, task, index * 2) and job.status == "complete")
        assert(job.goal.networkOrderID == 100 + index and task.completedExecutions == 2)
    end
end

do
    local queue = FC.Queue
    local journal = {}
    assert(queue.Initialize(journal))
    local first = plan(3)
    first.tasks[1].dependencies, first.tasks[2] = {}, nil
    local previousTarget = FC.target
    FC.target = "era"
    first.tasks[1].executions, first.tasks[1].yield, first.tasks[1].outputQuantity = 3, 2, 6
    first.summary = {requested = 6, output = 6}
    first.goal = {intent = "additional", quantity = 6, autoBuyVendor = false,
        destination = {actorKey = FC.state.characterKey, locationKey = "bags"}}
    local order = assert(queue.Accept(first, function() return copy(first) end))
    local root = order.tasks[1]
    assert(queue.Begin(order, root, {beforeOutput = 0, batch = 1, maxYield = 4,
        recipeId = root.recipeId, professionId = root.professionId}))
    queue.CraftEvent(order, root, 1, 3, 3)
    assert(queue.Reconcile(order, root, 3))
    root.confirmedProductionCasts, root.confirmedProduced = nil, nil
    assert(queue.GetYieldReplacementRequest(order).quantity == 3,
        "a prior saved receipt can establish the first settlement")
    assert(queue.Begin(order, root, {beforeOutput = 3, batch = 1, maxYield = 4,
        recipeId = root.recipeId, professionId = root.professionId}))
    queue.CraftEvent(order, root, 1, 2, 2)
    assert(queue.Reconcile(order, root, 5))
    local remainder = assert(queue.GetYieldReplacementRequest(order))
    assert(remainder.creditedOutput == 5 and remainder.quantity == 1 and root.confirmedProductionCasts == 2,
        "an item review credits confirmed output across multiple batches")

    local nextPlan = copy(first)
    nextPlan.revision, nextPlan.goal.quantity, nextPlan.tree.required = "revised-yield", 1, 1
    nextPlan.tasks[1].executions, nextPlan.tasks[1].yield, nextPlan.tasks[1].outputQuantity = 1, 1, 1
    nextPlan.tree.children[1].required, nextPlan.tree.children[1].ownedUsed = 1, 1
    nextPlan.summary = {requested = 1, output = 1}
    local review = {request = remainder, rootYield = 1}
    local result = queue.AcceptYieldReplacement(nextPlan, function()
        assert(queue.SetPaused(order.id, true))
        return copy(nextPlan)
    end, order, review)
    assert(not result and order.status == "paused" and queue.Reserved()["100"] == 3,
        "an intervening job change leaves its original holds in place")
    review.request = assert(queue.GetYieldReplacementRequest(order))
    local replacement = assert(queue.AcceptYieldReplacement(nextPlan, function() return copy(nextPlan) end, order, review))
    assert(queue.GetJobs()[1] == replacement and replacement.status == "paused" and order.status == "replaced"
        and root.confirmedProduced == 5 and queue.Reserved()["100"] == 1,
        "replacement keeps order position and pause while preserving the original production history")
    local quantity, casts = queue.GetRootObservedOutput(replacement)
    assert(quantity == 5 and casts == 2 and replacement.tasks[1].remainingExecutions == 1,
        "Yield review retains exact completed output separately from its newly planned cast")
    assert(queue.Initialize(journal))
    replacement = assert(queue.GetJob(replacement.id))
    assert(queue.GetRootObservedOutput(replacement) == 5
        and not queue.GetRootObservedOutput(copy(replacement)),
        "Reload keeps the receipt within its real queue record")
    assert(queue.SetPaused(replacement.id, false))
    local final = replacement.tasks[1]
    assert(queue.Begin(replacement, final, {beforeOutput = 5, batch = 1, maxYield = 1,
        recipeId = final.recipeId, professionId = final.professionId}))
    queue.CraftEvent(replacement, final, 1, 1, 1)
    assert(queue.Reconcile(replacement, final, 6))
    quantity, casts = queue.GetRootObservedOutput(replacement)
    assert(quantity == 6 and casts == 3 and replacement.status == "complete",
        "Confirmed results before and after the review total exactly once")
    FC.target = previousTarget
end

do
    for _, module in ipairs({"Locale", "Planner"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    local queue = FC.Queue
    local journal = {}
    assert(queue.Initialize(journal))
    local actor, nativeID, product = FC.state.characterKey, 310879, 900
    local firstID, secondID = "level:310879:1", "level:310879:2"
    assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", FC)
    local firstKey, secondKey = "item:900:::::::::::1:101", "item:900:::::::::::1:102"
    local function recipe(id, level, quantity, reagent)
        return {id = id, recipeID = nativeID, recipeLevel = level, learned = true, characterKey = actor,
            completeness = "complete", professionId = 197, outputKind = "item", outputItemID = product,
            yield = quantity, reagents = {{itemID = reagent, quantity = 1}}}
    end
    local recipes = {[firstID] = recipe(firstID, 1, 1, 100), [secondID] = recipe(secondID, 2, 3, 101),
        [nativeID] = recipe(nativeID, 1, 1, 100)}
    local function preview(id)
        return FC.Planner.Preview({rootRecipeId = id, quantity = 4, characterKey = actor,
            destination = {actorKey = actor, locationKey = "bags"},
            outputVariant = id == firstID and firstKey or id == secondID and secondKey or nil,
            catalog = {recipesById = recipes}, inventory = {[100] = 4, [101] = 2}})
    end
    local first, second = preview(firstID), preview(secondID)
    assert(first.status == "ready" and second.status == "ready")
    assert(first.tasks[1].recipeLevel == 1 and first.tasks[1].nativeRecipeID == nativeID
        and first.tasks[1].inputs[1].quantity == 4 and first.summary.output == 4)
    assert(second.tasks[1].recipeId == secondID and second.tasks[1].recipeLevel == 2
        and second.tasks[1].nativeRecipeID == nativeID and second.tasks[1].inputs[1].itemID == 101
        and second.tasks[1].inputs[1].quantity == 2 and second.summary.output == 6)
    local ordinary = preview(nativeID).tasks[1]
    assert(ordinary.recipeId == nativeID and ordinary.recipeLevel == nil and ordinary.nativeRecipeID == nil)
    recipes[secondID].recipeLevel = 1
    assert(preview(secondID).status == "blocked", "The catalog level must agree with the synthetic identity")
    recipes[secondID].recipeLevel = 2

    local invalid = copy(second)
    invalid.tasks[1].nativeRecipeID = nativeID + 1
    assert(not queue.PlanSignature(invalid) and not queue.Accept(invalid, function() return copy(invalid) end)
        and not queue.Accept(second, function() return invalid end),
        "Preview acceptance and revalidation reject inconsistent level metadata")
    local accepted = assert(queue.Accept(first, function() return copy(first) end))
    assert(not queue.Accept(second, function() return copy(second) end, accepted),
        "A replacement cannot silently switch the selected recipe level")
    local other = assert(queue.Accept(second, function() return copy(second) end))
    assert(not queue.CanGroup(accepted, other) and not queue.SameCraft(accepted.tasks[1], other.tasks[1]))
    assert(queue.OutstandingVariantOutput(firstID, product, firstKey) == 4
        and queue.OutstandingVariantOutput(secondID, product, secondKey) == 6
        and queue.OutstandingVariantOutput(firstID, product, secondKey) == 0
        and queue.OutstandingVariantOutput(secondID, product, secondKey, other) == 0,
        "Committed minimum credits the exact level and variant, including guaranteed spare output")
    second.tasks[1].recipeLevel = 1
    assert(queue.Initialize(journal))
    local restoredJob = assert(queue.GetJob(other.id))
    local restored = restoredJob.tasks[1]
    assert(restored.recipeId == secondID and restored.nativeRecipeID == nativeID and restored.recipeLevel == 2,
        "The exact native spell and level survive both preview copying and queue reload")

    local retired = {id = nativeID, recipeID = nativeID, learned = false, professionId = 197,
        characterKey = "other-actor", build = tostring(FC.state.build)}
    queue.InvalidateRecipes({recipesById = {}})
    queue.InvalidateRecipes({recipesById = {[nativeID] = retired}})
    assert(accepted.status == "queued" and restoredJob.status == "queued" and queue.OutstandingOutput(accepted) == 4,
        "Missing observations and foreign unlearn evidence do not release an accepted level")
    retired.characterKey = actor
    retired.build = "different-build"
    queue.InvalidateRecipes({recipesById = {[nativeID] = retired}})
    assert(accepted.status == "queued", "The base recipe must belong to the same build")
    retired.build = tostring(FC.state.build)
    assert(not queue.Begin(restoredJob, restored, {beforeOutput = 0, batch = 1, maxYield = 3}))
    assert(not queue.Begin(restoredJob, restored, {beforeOutput = 0, batch = 1, maxYield = 3, outputVariantKey = firstKey}))
    assert(queue.Begin(restoredJob, restored, {beforeOutput = 0, batch = 1, maxYield = 3, outputVariantKey = secondKey}))
    assert(queue.OutstandingVariantOutput(secondID, product, secondKey) == 0,
        "A running craft cannot be counted again while its output is entering bags")
    queue.InvalidateRecipes({recipesById = {[nativeID] = retired}})
    assert(accepted.status == "invalidated" and queue.OutstandingOutput(accepted) == 0,
        "Explicit base unlearn must withdraw pending synthetic-level credit")
    assert(restoredJob.status == "running" and restoredJob.invalidatedActiveTask == restored.taskId,
        "An in-flight level must keep its native reconciliation")
    queue.CraftEvent(restoredJob, restored, 1, 3, 3, firstKey)
    assert(not queue.Reconcile(restoredJob, restored, 3, secondKey), "A same-ID result for another level cannot settle")
    queue.CraftEvent(restoredJob, restored, 1, 3, 3, secondKey)
    assert(not queue.Reconcile(restoredJob, restored, 3) and not queue.Reconcile(restoredJob, restored, 3, firstKey),
        "Even a matched result needs carried units of the same variant")
    assert(queue.Reconcile(restoredJob, restored, 3, secondKey) and restoredJob.status == "invalidated"
        and restored.completedExecutions == 1 and queue.OutstandingOutput(restoredJob) == 0)

    local reloadJournal = {}
    local previousBuild = FC.state.clientBuild
    FC.state.clientBuild = 71138
    assert(queue.Initialize(reloadJournal))
    local reloadPlan = preview(secondID)
    local reloadJob = assert(queue.Accept(reloadPlan, function() return copy(reloadPlan) end))
    local reloadTask = reloadJob.tasks[1]
    assert(queue.Begin(reloadJob, reloadTask, {beforeOutput = 4, batch = 2, maxYield = 3,
        recipeId = secondID, professionId = reloadTask.professionId,
        outputVariantKey = secondKey, outputVariantSource = "builtin"}))
    queue.CraftEvent(reloadJob, reloadTask, 1, 3, 3, secondKey)
    assert(queue.Initialize(reloadJournal) and reloadJob.status == "uncertain")
    local exactCount, reads = 4, 0
    local function countVariant(itemID, key)
        assert(itemID == product and key == secondKey)
        reads = reads + 1
        return exactCount
    end
    local function aggregate() error("a saved level must never check aggregate stock") end
    assert(not queue.ReconcileSavedCraft(reloadJob, "syndicator", aggregate, countVariant) and reads == 0)
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate))
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant) and reads == 1,
        "A same-ID receipt still needs the exact increase in carried items")
    exactCount = 10
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant),
        "An unexplained extra increase does not match the saved receipt")
    exactCount = 7
    local receipt = reloadTask.evidence
    receipt.exactPlayerCastCount = 2
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant),
        "A verified cast beyond the saved result prevents an automatic replay of that cast")
    receipt.exactPlayerCastCount, receipt.exactOutputReceipt = 1, nil
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant))
    receipt.exactOutputReceipt = 3
    FC.state.clientBuild = 70961
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant))
    FC.state.clientBuild = 71138
    assert(queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant)
        and reloadJob.status == "queued" and reloadTask.remainingExecutions == 1
        and reloadTask.completedExecutions == 1 and reloadTask.confirmedProduced == 3
        and reloadTask.recoveredAttempts[1].kind == "variant",
        "Reload recovers the proved cast and leaves the remaining cast on the same job")
    assert(not queue.ReconcileSavedCraft(reloadJob, "builtin", aggregate, countVariant),
        "the recovered cast cannot settle twice")
    FC.state.clientBuild = previousBuild

    assert(queue.Initialize({}))
    local function finishVariant(key, quantity)
        local batchPlan = preview(secondID)
        batchPlan.goal.outputVariant = key
        local batchJob = assert(queue.Accept(batchPlan, function() return copy(batchPlan) end))
        local batchTask = batchJob.tasks[1]
        assert(queue.Begin(batchJob, batchTask, {beforeOutput = 0, batch = 2, maxYield = 4,
            recipeId = secondID, professionId = batchTask.professionId, outputVariantKey = key}))
        queue.CraftEvent(batchJob, batchTask, 2, quantity, quantity, key)
        assert(queue.Reconcile(batchJob, batchTask, quantity, key))
        return batchJob
    end
    local oldVariant = finishVariant(firstKey, 7)
    local newVariant = finishVariant(secondKey, 8)
    assert(queue.GetLastCraftBatch(oldVariant) == 7 and queue.GetLastCraftBatch(newVariant) == 8,
        "A more recent batch at the same recipe level cannot replace another variant's batch")
    oldVariant.goal.outputVariant = nil
    assert(queue.GetLastCraftBatch(oldVariant) == 7, "An older job can report its own proved batch")

    local previousTarget = FC.target
    FC.target = "forever"
    assert(queue.Initialize({}))
    local superseded = assert(queue.Accept(first, function() return copy(first) end))
    retired.learned, retired.supersededByRecipeID, retired.blockedReason = true, nativeID + 1, "A higher rank was learned."
    queue.InvalidateRecipes({recipesById = {[nativeID] = retired}})
    assert(superseded.status == "invalidated" and queue.OutstandingOutput(superseded) == 0
        and superseded.tasks[1].blocker == retired.blockedReason)
    FC.target = previousTarget
end

do
    local crafter = {target = "anniversary", enchantingTarget = "anniversary",
        state = {characterKey = "potion-master", build = 20506, clientBuild = 70577, db = {}, char = {}, ready = true}}
    crafter.On = function() end
    GetBuildInfo = function() return "2.5.6", "70577", "", 20506 end
    IsPlayerSpell = function(id) return id == 28675 end
    C_Item = {GetItemInfoInstant = function(id)
        if id == 22832 then return id, nil, nil, nil, nil, 0, 1 end
    end}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Planner", "Pricing", "Queue", "Logistics"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", crafter)
    end
    local potion = {id = "legacy:spell:28555", legacy = true, legacySpellID = 28555, professionId = 171,
        characterKey = "potion-master", outputItemID = 22832, outputKind = "item", yield = 1, yieldMax = 1,
        learned = true, completeness = "complete", reagents = {
            {itemID = 22786, quantity = 2}, {itemID = 22785, quantity = 1}, {itemID = 18256, quantity = 1},
        }}
    potion.outputProfile = assert(crafter.CraftOutput.Resolve(potion))
    assert(potion.outputProfile.masteryActive and potion.outputProfile.bonusPossible
        and not potion.outputProfile.possibleOutputMax)
    local injector = {id = "legacy:spell:30552", legacy = true, legacySpellID = 30552, professionId = 202,
        characterKey = "potion-master", outputItemID = 33093, outputKind = "item", yield = 20, yieldMax = 20,
        learned = true, completeness = "complete", reagents = {
            {itemID = 22832, quantity = 20}, {itemID = 23782, quantity = 1},
            {itemID = 23783, quantity = 1}, {itemID = 21887, quantity = 2},
        }}
    local items = {[22832] = 17, [22786] = 6, [22785] = 3, [18256] = 3, [23782] = 1, [23783] = 1, [21887] = 2}
    crafter.InventoryAdapter = {Snapshot = function() return items end, Count = function(id) return items[id] or 0 end,
        GetStatus = function() return {reliable = true, source = "fixture"} end,
        GetRevision = function() return "anniversary-potion-bags" end}
    local recipeBook = {recipesById = {[injector.id] = injector, [potion.id] = potion},
        byOutput = {[injector.outputItemID] = {injector.id}, [potion.outputItemID] = {potion.id}}}
    local queue = crafter.Queue
    local function accept(policy)
        assert(queue.Initialize({}))
        local function preview()
            return crafter.Logistics.Preview({recipeId = injector.id, requestedCasts = 1, bonusPolicy = policy,
                bagsOnly = true, autoBuyVendor = false}, recipeBook)
        end
        return assert(queue.Accept(assert(preview()), preview))
    end
    local fixed = accept("minimum")
    assert(fixed.tasks[1].recipeId == potion.id and queue.CraftExecutionLimit(fixed, fixed.tasks[1]) == 3,
        "minimum policy retains the original three potion casts")
    local adaptive = accept("adaptive")
    local reagent, final = adaptive.tasks[1], adaptive.tasks[2]
    assert(reagent.recipeId == potion.id and reagent.unboundedBonus and reagent.executions == 3)
    assert(queue.IsAdaptivePrerequisite(adaptive, reagent) and queue.CraftExecutionLimit(adaptive, reagent) == 1,
        "the learned Potion Master queues one cast at a time when the maximum is still unknown")
    assert(queue.Begin(adaptive, reagent, {batch = 1, beforeOutput = 17, recipeId = potion.id, uncappedYield = true}))
    queue.CraftEvent(adaptive, reagent, 1, 5, 5)
    items[22832], items[22786], items[22785], items[18256] = 22, 4, 2, 2
    assert(queue.Reconcile(adaptive, reagent, 22) and reagent.completedExecutions == 1 and reagent.status == "complete"
        and final.recipeId == injector.id and final.remainingExecutions == 1 and queue.CanProcess(adaptive, final),
        "a verified five-potion result covers the remaining materials and preserves the requested final cast")
end

do
    local crafter = {target = "era", state = {characterKey = "engineer", build = 11509, clientBuild = 70576}}
    function crafter:On() end
    function crafter:Emit() end
    for _, module in ipairs({"Locale", "Planner", "Queue"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", crafter)
    end
    local function recipe(spellID, itemID, minimum, maximum, reagents)
        return {id = "legacy:spell:" .. spellID, legacySpellID = spellID, professionId = 202, outputItemID = itemID,
            outputKind = "item", yield = minimum, yieldMax = maximum, learned = true, completeness = "complete",
            characterKey = crafter.state.characterKey, reagents = reagents}
    end
    local box = recipe(1226206, 238737, 2, 2, {{itemID = 10561, quantity = 1}, {itemID = 10558, quantity = 2}})
    local teleport = recipe(1226207, 238734, 1, 2, {{itemID = 238737, quantity = 1},
        {itemID = 10560, quantity = 1}, {itemID = 15994, quantity = 1}})
    local carried = {[10561] = 2, [10558] = 4, [10560] = 3, [15994] = 3}
    crafter.InventoryAdapter = {Count = function(id) return carried[id] or 0 end}
    local catalog = {recipesById = {[box.id] = box, [teleport.id] = teleport},
        byOutput = {[box.outputItemID] = {box.id}, [teleport.outputItemID] = {teleport.id}}}
    local plan = crafter.Planner.Preview({catalog = catalog, rootRecipeId = teleport.id, quantity = 3,
        inventory = carried, characterKey = crafter.state.characterKey, choices = {[box.outputItemID] = "make"},
        destination = {actorKey = crafter.state.characterKey, locationKey = "bags"}})
    plan.goal.requestedCasts = 3
    local queue = crafter.Queue
    assert(queue.Initialize({}))
    local job = assert(queue.Accept(plan, function() return plan end))
    local prerequisite, root = job.tasks[1], job.tasks[2]
    local current = {maxYield = 4, batch = 1, beforeOutput = 0, recipeId = box.id}
    assert(prerequisite.recipeId == box.id and prerequisite.executions == 2 and root.recipeId == teleport.id
        and queue.CraftExecutionLimit(job, prerequisite) == 2 and queue.CraftExecutionLimit(job, prerequisite, current) == 1,
        "SoD Tinkerbox uses its newly verified native cap for the intermediate batch")
    assert(queue.Begin(job, prerequisite, current))
    queue.CraftEvent(job, prerequisite, 1, 3, 3)
    carried[10561], carried[10558], carried[box.outputItemID] = 1, 2, 3
    assert(queue.Reconcile(job, prerequisite, 3) and prerequisite.status == "complete"
        and prerequisite.completedExecutions == 1 and root.remainingExecutions == 3 and queue.CanProcess(job, root, 3),
        "one confirmed native three-item result fulfils the prerequisite and keeps all three Teleport casts")

    assert(queue.Initialize({}))
    carried[10561], carried[10558], carried[box.outputItemID] = 2, 4, nil
    local fixed = copy(plan)
    fixed.goal.bonusPolicy = "minimum"
    local two = assert(queue.Accept(fixed, function() return fixed end))
    local producer = two.tasks[1]
    local total = 0
    for _, result in ipairs({3, 2}) do
        assert(queue.Begin(two, producer, {batch = 1, maxYield = 4, beforeOutput = total,
            recipeId = producer.recipeId, professionId = producer.professionId}))
        queue.CraftEvent(two, producer, 1, result, result)
        total = total + result
        carried[10561], carried[10558], carried[box.outputItemID] = carried[10561] - 1, carried[10558] - 2, total
        assert(queue.Reconcile(two, producer, total))
    end
    local produced, casts = queue.GetTaskObservedOutput(two, producer)
    assert(produced == 5 and casts == 2 and producer.status == "complete",
        "Successive exact receipts retain their combined quantity across submissions")

    do
        local final = two.tasks[2]
        local totalOutput = 0
        for _, quantity in ipairs({2, 1}) do
            assert(queue.Begin(two, final, {batch = 1, maxYield = 2, beforeOutput = totalOutput,
                recipeId = final.recipeId, professionId = final.professionId}))
            queue.CraftEvent(two, final, 1, quantity, quantity)
            totalOutput = totalOutput + quantity
            carried[box.outputItemID] = carried[box.outputItemID] - 1
            carried[teleport.outputItemID] = totalOutput
            assert(queue.Reconcile(two, final, totalOutput))
        end
        local observed, completed = queue.GetRootObservedOutput(two)
        assert(observed == 3 and completed == 2 and final.remainingExecutions == 1
            and not queue.GetRootObservedOutput(copy(two)),
            "A pending final item keeps only this order's exact settled output")
        carried[teleport.outputItemID] = nil
    end

    function crafter.InventoryAdapter.GetStatus() return {reliable = true, source = "fixture"} end
    for _, secondOutput in ipairs({3, 4}) do
        assert(queue.Initialize({}))
        carried[10561], carried[10558], carried[10560], carried[15994] = 3, 6, 6, 6
        carried[box.outputItemID], carried[teleport.outputItemID] = nil, nil
        local partial = crafter.Planner.Preview({catalog = catalog, rootRecipeId = teleport.id, quantity = 6,
            inventory = carried, characterKey = crafter.state.characterKey, choices = {[box.outputItemID] = "make"},
            destination = {actorKey = crafter.state.characterKey, locationKey = "bags"}})
        partial.goal.requestedCasts = 6
        local pending = assert(queue.Accept(partial, function() return partial end))
        local boxes, final = pending.tasks[1], pending.tasks[2]
        assert(boxes.recipeId == box.id and boxes.executions == 3 and final.recipeId == teleport.id and final.executions == 6)
        local function craft(task, output, maximum, exact)
            local before = carried[task.outputItemID] or 0
            assert(queue.Begin(pending, task, {batch = 1, maxYield = maximum, beforeOutput = before,
                recipeId = task.recipeId, professionId = task.professionId}))
            if exact then queue.CraftEvent(pending, task, 1, output, output)
            else queue.CraftEvent(pending, task, 1) end
            for _, input in ipairs(task.inputs) do
                carried[input.itemID] = carried[input.itemID] - input.quantity / task.executions
            end
            carried[task.outputItemID] = before + output
            assert(queue.Reconcile(pending, task, before + output))
        end
        craft(boxes, 2, 2, true)
        assert(queue.CraftExecutionLimit(pending, final) == 2)
        craft(final, 1, 2, true)
        assert(final.completedExecutions == 1 and final.remainingExecutions == 5
            and pending.producedReservations[tostring(box.outputItemID)] == 1)
        local verified = {maxYield = 4}
        assert(queue.CraftExecutionLimit(pending, boxes, verified) == 1,
            "The verified cap considers only the boxes needed by the remaining five Teleport casts")
        for _, allocation in ipairs(pending.allocations) do
            if allocation.producerTaskId == boxes.taskId then
                local actor = allocation.actorKey
                allocation.actorKey = "Player-different-owner"
                assert(queue.CraftExecutionLimit(pending, boxes, verified) == 2,
                    "A foreign production allocation cannot qualify for local adaptive stock")
                allocation.actorKey = actor
            end
        end
        craft(boxes, secondOutput, 4, true)
        local expectedPhysical = 5
        if secondOutput == 3 then
            assert(boxes.remainingExecutions == 1)
            craft(boxes, 2, 4, false)
            expectedPhysical = 6
        else
            assert(boxes.completedExecutions == 2 and carried[10561] == 1 and carried[10558] == 2,
                "The exact four-box result releases the last unneeded cast and restores its material availability")
        end
        assert(boxes.status == "complete" and pending.producedReservations[tostring(box.outputItemID)] == 5
            and carried[box.outputItemID] == expectedPhysical and final.completedExecutions == 1
            and final.remainingExecutions == 5 and carried[teleport.outputItemID] == 1
            and queue.CanProcess(pending, final, 5),
            "The remaining dependency hold, physical surplus, and completed final cast are accounted for separately")
    end
end

do
    local partialChainSave = {}
    assert(FC.Queue.Initialize(partialChainSave))
    local producerInput = {itemID = 100, quantity = 4}
    local ownedInput = {kind = "owned", itemID = 100, quantity = 2, consumerTaskId = "t2"}
    local vendorInput = {kind = "acquisition", itemID = 100, quantity = 2, requirementId = "vendor-100",
        consumerTaskId = "t2"}
    local intermediate = {kind = "production", itemID = 200, quantity = 4, producerTaskId = "t2",
        consumerTaskId = "t1"}
    local order = {
        status = "sourcing", revision = "partial-sourcing-chain", rootRecipeId = "final", rootItemID = 900,
        tree = {itemID = 900, required = 4, children = {{itemID = 100, ownedUsed = 2}}},
        allocations = {ownedInput, vendorInput, intermediate},
        requirements = {{kind = "vendor", itemID = 100, quantity = 2, requirementId = "vendor-100"}},
        tasks = {{taskId = "t1", recipeId = "final", professionId = 197, outputItemID = 900,
            outputKind = "item", yield = 1, outputQuantity = 4, executions = 4, dependencies = {"t2"},
            inputs = {{itemID = 200, quantity = 4}}, allocations = {intermediate}},
            {taskId = "t2", recipeId = "bolt", professionId = 171, outputItemID = 200,
                outputKind = "item", yield = 1, outputQuantity = 4, executions = 4, dependencies = {},
                inputs = {producerInput}, allocations = {ownedInput, vendorInput}}},
    }
    local job = assert(FC.Queue.Accept(order, function() return copy(order) end))
    local consumer, producer = job.tasks[1], job.tasks[2]
    assert(FC.Queue.CraftExecutionLimit(job, producer) == 2 and not FC.Queue.CanProcess(job, consumer),
        "carried inputs should permit a partial prerequisite batch while vendor stock is missing")
    assert(FC.Queue.Begin(job, producer, {beforeOutput = 0, batch = 2}))
    FC.Queue.CraftEvent(job, producer, 2)
    assert(FC.Queue.Reconcile(job, producer, 2))
    assert(producer.status == "pending" and producer.remainingExecutions == 2)
    producer.yieldMax = 2
    assert(not FC.Queue.CanProcess(job, consumer), "a variable-yield producer must finish before its consumer")
    producer.yieldMax, producer.unboundedBonus = nil, true
    assert(not FC.Queue.CanProcess(job, consumer), "an uncapped producer must finish before its consumer")
    producer.unboundedBonus = nil
    local savedMaximum = producer.evidence.maxYield
    producer.evidence.maxYield = 2
    assert(not FC.Queue.CanProcess(job, consumer), "an observed variable yield overrides an older fixed-yield plan")
    producer.evidence.maxYield = savedMaximum

    assert(FC.Queue.Initialize(partialChainSave))
    local _, nextTask = FC.Queue.NextTask(197, job)
    assert(nextTask == consumer and FC.Queue.CraftExecutionLimit(job, consumer) == 2,
        "confirmed intermediate output should permit the matching downstream batch")
    assert(not FC.Queue.Begin(job, consumer, {beforeOutput = 0, batch = 3}))
    assert(FC.Queue.Begin(job, consumer, {beforeOutput = 0, batch = 2}))
    FC.Queue.CraftEvent(job, consumer, 2)
    assert(FC.Queue.Reconcile(job, consumer, 2))
    assert(job.status == "queued" and consumer.remainingExecutions == 2
        and #FC.Queue.GetRequirements(job) == 1 and not FC.Queue.CanProcess(job, consumer),
        "settling the partial chain should retain the remaining work and vendor requirement")

    assert(FC.Queue.CreditAcquisition(job, 1, 2, 2) == 2)
    assert(FC.Queue.Begin(job, producer, {beforeOutput = 0, batch = 2}))
    FC.Queue.CraftEvent(job, producer, 2)
    assert(FC.Queue.Reconcile(job, producer, 2))
    assert(FC.Queue.Begin(job, consumer, {beforeOutput = 2, batch = 2}))
    FC.Queue.CraftEvent(job, consumer, 2)
    assert(FC.Queue.Reconcile(job, consumer, 4) and job.status == "complete")
end

do
    local savedTail = {}
    local queue = FC.Queue
    assert(queue.Initialize(savedTail))
    local priorInventory = FC.InventoryAdapter
    local stock, reliable = {[100] = 6}, true
    FC.InventoryAdapter = {Count = function(itemID) return stock[itemID] or 0 end,
        GetStatus = function() return {reliable = reliable} end}
    local ownedInput = {kind = "owned", itemID = 100, quantity = 6, consumerTaskId = "t2"}
    local mailInput = {kind = "acquisition", itemID = 100, quantity = 2,
        requirementId = "mail-100", consumerTaskId = "t2"}
    local intermediate = {kind = "production", itemID = 200, quantity = 4,
        producerTaskId = "t2", consumerTaskId = "t1"}
    local output = {kind = "production", itemID = 900, quantity = 2, producerTaskId = "t1", goal = true}
    local order = {
        status = "sourcing", revision = "paid-tail", rootRecipeId = "final", rootItemID = 900,
        goal = {intent = "additional", destination = {actorKey = "actor-A", locationKey = "bags"}},
        summary = {requested = 2}, tree = {itemID = 900, required = 2, children = {{itemID = 100, ownedUsed = 6}}},
        allocations = {ownedInput, mailInput, intermediate, output},
        requirements = {{kind = "auction", itemID = 100, quantity = 2, requirementId = "mail-100"}},
        tasks = {{taskId = "t2", recipeId = "bolt", professionId = 197, outputItemID = 200,
            outputKind = "item", yield = 1, outputQuantity = 4, executions = 4, dependencies = {},
            inputs = {{itemID = 100, quantity = 8}}, allocations = {ownedInput, mailInput}},
            {taskId = "t1", recipeId = "final", professionId = 197, outputItemID = 900,
                outputKind = "item", yield = 1, outputQuantity = 2, executions = 2, dependencies = {"t2"},
                inputs = {{itemID = 200, quantity = 4}}, allocations = {intermediate}}},
    }
    local job = assert(queue.Accept(order, function() return copy(order) end))
    local producer, consumer = job.tasks[1], job.tasks[2]
    local receipt = job.requirements[1]
    receipt.auctionAwaiting = 2
    assert(queue.Begin(job, producer, {beforeOutput = 0, batch = 3}))
    queue.CraftEvent(job, producer, 3)
    stock[100], stock[200] = 0, 3
    assert(queue.Reconcile(job, producer, 3))
    assert(queue.Begin(job, consumer, {beforeOutput = 0, batch = 1}))
    queue.CraftEvent(job, consumer, 1)
    stock[200], stock[900] = 1, 1
    assert(queue.Reconcile(job, consumer, 1))
    assert(queue.OutstandingOutput(job) == 1 and not queue.CanProcess(job, consumer))

    stock[200] = 2
    local otherPlan = plan(0)
    otherPlan.tree.children[1] = {itemID = 200, ownedUsed = 1}
    local other = assert(queue.Accept(otherPlan, function() return copy(otherPlan) end))
    assert(not queue.CanProcess(job, consumer), "the tail must leave another order's stock in its bags")
    assert(queue.Cancel(other.id))
    reliable = false
    assert(not queue.CanProcess(job, consumer), "unconfirmed bags cannot replace pending intermediate production")
    reliable = true
    receipt.auctionAwaiting = 1
    assert(not queue.CanProcess(job, consumer), "the tail only bypasses a settled route or fully paid raw materials")
    receipt.auctionAwaiting = 2
    local independent = copy(producer)
    independent.taskId = "independent"
    job.tasks[#job.tasks + 1] = independent
    assert(not queue.CanProcess(job, consumer), "the tail cannot retire an independent step")
    table.remove(job.tasks)
    local _, nextTask = queue.NextTask(197, job)
    assert(nextTask == consumer and queue.CanProcess(job, consumer),
        "two carried intermediates can finish the single remaining local craft")
    assert(not queue.Begin(job, consumer, {beforeOutput = 1, batch = 1, maxYield = 2}),
        "a changed live yield cannot use the fixed final-craft bypass")
    assert(queue.Begin(job, consumer, {beforeOutput = 1, batch = 1}))
    assert(producer.status == "pending", "starting the final cast does not cancel its incomplete precursor")
    queue.CraftEvent(job, consumer, 1)
    stock[200], stock[900] = 0, 2
    assert(queue.Reconcile(job, consumer, 2))
    assert(queue.OutstandingOutput(job) == 0 and producer.status == "complete"
        and producer.completedExecutions == 3 and producer.skippedExecutions == 1,
        "the final output settles without counting a new precursor cast")
    assert(queue.Initialize(savedTail))
    assert(job.status == "queued" and #queue.GetRequirements(job) == 1 and receipt.auctionAwaiting == 2,
        "a successful final cast keeps already-paid auction mail on the order")
    stock[100] = 2
    assert(queue.CreditAcquisition(job, 1, 2, 2) == 2 and job.status == "complete"
        and receipt.auctionAwaiting == 0 and next(queue.Reserved()) == nil,
        "settling the final mail closes the queue and frees its reservations")
    FC.InventoryAdapter = priorInventory
end

do
    local queue = FC.Queue
    local oldJobs, oldOrders = queue.GetJobs, FC.NetworkOrders
    local ownedKey, unrelated = "90001", "90002"
    local selected = {status = "queued", goal = {networkOrderID = 29}, reservations = {[ownedKey] = 8}}
    local peer = {status = "running", reservations = {[ownedKey] = 3, [unrelated] = 11, [90001] = 90},
        producedReservations = {[ownedKey] = 4}}
    local paused = {status = "paused", reservations = {[ownedKey] = 5}}
    local retired = {status = "complete", reservations = {[ownedKey] = 600}}
    queue.GetJobs = function() return {selected, peer, paused, retired} end
    local networkReads, latestExcept = 0
    FC.NetworkOrders = {GetCarriedSupplyHolds = function(except)
        networkReads, latestExcept = networkReads + 1, except
        return {[90001] = except == 29 and 2 or 3, [unrelated] = 13}
    end}
    local scoped = queue.Reserved(selected, nil, nil, ownedKey)
    assert(scoped[ownedKey] == 14 and scoped[unrelated] == nil and scoped[90001] == nil,
        "single-item reservation does not materialize unrelated item keys")
    assert(queue.AvailableCount(90001, 20, selected) == 6 and latestExcept == 29,
        "single-item availability shares the same job and network exclusions")
    assert(queue.AvailableCount(ownedKey, 20, selected, 31) == 5 and latestExcept == 31,
        "an explicit network exclusion takes precedence")
    peer.reservations[ownedKey] = 6
    assert(queue.AvailableCount(ownedKey, 20, selected) == 3 and networkReads == 4,
        "an in-place change is observed without waiting for a queue revision")
    local bulk = queue.Reserved(selected)
    assert(bulk[ownedKey] == 17 and bulk[unrelated] == 24 and bulk[90001] == 90,
        "ordinary bulk reservation retains existing legacy key representation")
    local batch = queue.Reserved(selected, {[paused] = true}, nil, ownedKey)
    assert(batch[ownedKey] == 12, "a scoped read preserves batch job exclusion")
    queue.GetJobs, FC.NetworkOrders = oldJobs, oldOrders
end

do
    local queue = FC.Queue
    local oldJobs, oldOrders, oldProcurement = queue.GetOpenJobs, FC.NetworkOrders, FC.Procurement
    local routes = {{sourceKey = "alt"}}
    local job = {id = 210, status = "queued", requirements = {
        {kind = "bank", itemID = 1101, quantity = 2, remaining = 0},
        {kind = "manual", itemID = 1102, quantity = 6, remaining = 5},
        {kind = "vendor", itemID = 1103, quantity = 8, remaining = 7},
    }, networkSupply = {[2] = {routes = routes}, [3] = {routes = routes}}}
    local peer = {id = 211, status = "queued", requirements = {
        {kind = "bank", itemID = 1199, quantity = 1},
    }}
    queue.GetOpenJobs = function() return {peer, job} end
    local calls = {}
    local pending = 5
    FC.Procurement = nil
    FC.NetworkOrders = {GetLinkedSupply = function(jobID, requirementID)
        assert(jobID == job.id, "only the requested job is projected")
        calls[#calls + 1] = requirementID
        return {{quantity = pending}}
    end}
    local first = queue.GetFirstRequirement(job)
    assert(first.id == 2 and first.requirement == job.requirements[2] and first.kind == "auction"
        and first.quantity == 5 and first.networkSupply.remaining == 0 and first.networkSupply.routes == routes,
        "the first outstanding requirement preserves its manual kind mapping and full pending supply")
    assert(#calls == 1 and calls[1] == 2, "the first requirement leaves later supply rows untouched")
    local all = queue.GetRequirements(job)
    assert(#all == 2 and all[1].requirement == first.requirement and all[2].id == 3
        and calls[2] == 2 and calls[3] == 3, "the full buyer projection retains later requirements")
    job.requirements[2].remaining, pending = 0, 3
    first = queue.GetFirstRequirement(job)
    assert(first.id == 3 and first.kind == "vendor" and first.networkSupply.remaining == 4,
        "an in-place receipt immediately selects the next remaining requirement")
    job.status = "invalidated"
    assert(queue.GetFirstRequirement(job) == nil and queue.GetFirstRequirement({status = "queued"}) == nil,
        "invalidated and nonmember jobs have no visible requirement")
    queue.GetOpenJobs, FC.NetworkOrders, FC.Procurement = oldJobs, oldOrders, oldProcurement
end

do
    local queue = FC.Queue
    local oldJobs = queue.GetOpenJobs
    local original = {taskId = "t1", status = "pending", executions = 2, remainingExecutions = 2,
        yield = 1, outputItemID = 1101, recipeId = "original", professionId = 197, inputs = {}}
    local replacement = copy(original)
    replacement.recipeId, replacement.dependencies = "replacement", {}
    local job = {id = 210, status = "queued", requirements = {}, tasks = {original, replacement}}
    queue.GetOpenJobs = function() return {job} end
    local _, selected = queue.NextReadyTask(197)
    assert(selected == replacement and not queue.CanPrepareCraft(job, original),
        "the last saved task with a duplicate ID retains task lookup priority")
    job.tasks[2] = nil
    _, selected = queue.NextReadyTask(197)
    assert(selected == original and queue.CraftExecutionLimit(job, replacement) == 0,
        "an in-place replacement is visible on the next readiness check")
    original.dependencies = {"t2"}
    assert(not queue.NextReadyTask(197), "a missing prerequisite blocks the standalone task")
    job.tasks[2] = {taskId = "t2", status = "complete", recipeId = "prerequisite"}
    _, selected = queue.NextReadyTask(197)
    assert(selected == original, "a completed prerequisite permits the task through the dependency owner")

    original.dependencies = nil
    local equalKeys = {__eq = function() return true end}
    original.taskId, replacement.taskId = setmetatable({}, equalKeys), setmetatable({}, equalKeys)
    job.tasks = {original, replacement}
    _, selected = queue.NextReadyTask(197)
    assert(selected == original and queue.CraftExecutionLimit(job, replacement) == 2,
        "table task IDs retain raw key identity")
    original.taskId, replacement.taskId = 24, 24
    _, selected = queue.NextReadyTask(197)
    assert(selected == replacement and queue.CraftExecutionLimit(job, original) == 0,
        "numeric task IDs retain last-match behavior")

    original.taskId = "t1"
    for _, malformed in ipairs({{}, {taskId = 0 / 0}}) do
        job.tasks = {original, malformed}
        assert(not pcall(queue.CanPrepareCraft, job, original) and not pcall(queue.CraftExecutionLimit, job, original),
            "a nil or NaN saved task key retains the task-map error")
    end
    job.tasks = {original}
    original.dependencies = "legacy"
    local iterates = pcall(function() for _ in ipairs(original.dependencies) do end end)
    local prepared, ready = pcall(queue.CanPrepareCraft, job, original)
    local checked, limit = pcall(queue.CraftExecutionLimit, job, original)
    assert(prepared == iterates and checked == iterates and (not checked or ready and limit == 2),
        "non-table dependencies retain the Lua engine's original iterator behavior")
    local dependencyReads = 0
    original.dependencies = setmetatable({}, {__index = function(_, key)
        if key == 1 then
            dependencyReads = dependencyReads + 1
            return "missing"
        end
    end})
    local hasDependency = false
    for _ in ipairs(original.dependencies) do
        hasDependency = true
        break
    end
    dependencyReads = 0
    assert(queue.CanPrepareCraft(job, original) == not hasDependency and dependencyReads == (hasDependency and 2 or 0),
        "virtual dependency entries follow the original ipairs behavior")
    queue.GetOpenJobs = oldJobs
end

do
    local queue = FC.Queue
    local original = queue.GetOpenJobs
    queue.GetOpenJobs = function()
        local task = {status = "pending", executions = 4, completedExecutions = 2,
            inputs = {{itemID = 100, quantity = 16}, {itemID = 200, quantity = 8}, {itemID = 300, quantity = 4}}}
        return {
            {characterKey = FC.state.characterKey, build = tostring(FC.state.build), status = "queued",
                rootRecipeId = "recipe", tasks = {task}, reservations = {["100"] = 11, ["900"] = 6},
                producedReservations = {["200"] = 3}},
            {characterKey = FC.state.characterKey, build = tostring(FC.state.build), status = "queued",
                tasks = {task}, reservations = {["100"] = 20}},
        }
    end
    local holds = queue.GetCraftReservations()
    assert(holds["100"] == 8 and holds["200"] == 3 and not holds["300"] and not holds["900"],
        "Craft commitments use remaining inputs, held intermediates and verified stock only")
    assert(queue.Reserved()["100"] == 31, "total reservations retain noncrafting holds")
    queue.GetOpenJobs = original
end

print("queue tests passed")
