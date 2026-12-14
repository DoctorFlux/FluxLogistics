local _, FC = ...

local Queue = {}
FC.Queue = Queue
local state
local craftMaterialCache, jobListsCache, jobLookup
local accountQueuePublication
local markAccountCraftClears
local activeDeliveryBatch
local unprovedBeforeRecovery = "No matching output was recorded during the craft. Use X on this job before requeuing any remaining work."
local reloadCraftReason = "Craft outcome needs reconciliation after reload."

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = copy(child) end
    return result
end

local function wholeCount(value)
    return type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0
end

local function changed(journalChanged)
    jobListsCache = nil
    if journalChanged then jobLookup = nil end
    if state then
        state.revision = (state.revision or 0) + 1
    end
    Queue.PublishAccountCraftQueue()
    if type(FC.Emit) == "function" then FC:Emit("QUEUE_CHANGED") end
end

function Queue.GetRevision() return state and state.revision or 0 end

local function isOpen(job)
    return job.status ~= "complete" and job.status ~= "cancelled" and job.status ~= "replaced"
end

function Queue.IsClearing(job)
    return job ~= nil and isOpen(job) and job.clearRequested == true
end

function Queue.GetAcquisition(job, index)
    local primary = job and job.acquisition
    if index == nil or primary and primary.index == index then return primary end
    return job and job.vendorAcquisitions and job.vendorAcquisitions[index]
end

function Queue.Acquisitions(job)
    local actions = {}
    if job and job.vendorAcquisitions then
        for _, action in pairs(job.vendorAcquisitions) do actions[#actions + 1] = action end
        table.sort(actions, function(left, right) return left.index < right.index end)
    end
    if job and job.acquisition then table.insert(actions, 1, job.acquisition) end
    return actions
end

local function waitingVendorReceipt(action)
    return action.kind == "vendor" and action.status == "uncertain" and not action.dispatching
end

function Queue.CanCraftWithAcquisition(job)
    local primary = job and job.acquisition
    if not primary then return true end
    if not waitingVendorReceipt(primary) then return false end
    if job.vendorAcquisitions then
        for _, action in pairs(job.vendorAcquisitions) do
            if not waitingVendorReceipt(action) then return false end
        end
    end
    return true
end

local function promoteAcquisition(job)
    if job.acquisition or not job.vendorAcquisitions then return end
    local first
    for index in pairs(job.vendorAcquisitions) do
        if not first or index < first then first = index end
    end
    if first then
        job.acquisition = job.vendorAcquisitions[first]
        job.vendorAcquisitions[first] = nil
    end
    if not next(job.vendorAcquisitions) then job.vendorAcquisitions = nil end
end

-- Bank and auction actions retain their exclusive job slot. A merchant pass
-- may journal several unrelated SKUs under the same accepted craft order.
function Queue.AddVendorAcquisition(job, action)
    if not job or job.status ~= "queued" and job.status ~= "running" or job.invalidatedAfterAction
        or not action or action.kind ~= "vendor"
        or action.status ~= "issued" or Queue.IsClearing(job) then return false end
    local requirement = job.requirements and job.requirements[action.index]
    if not requirement or not requirement.itemID or Queue.GetAcquisition(job, action.index) then return false end
    for _, existing in ipairs(Queue.Acquisitions(job)) do
        local other = job.requirements[existing.index]
        if existing.kind ~= "vendor" or existing.status ~= "issued" or existing.dispatching
            or not other or tostring(other.itemID) == tostring(requirement.itemID) then return false end
    end
    if job.acquisition then
        job.vendorAcquisitions = job.vendorAcquisitions or {}
        job.vendorAcquisitions[action.index] = action
    else
        job.acquisition = action
    end
    return true
end

function Queue.RemoveAcquisition(job, action)
    if not job or not action or Queue.GetAcquisition(job, action.index) ~= action then return false end
    if job.acquisition == action then
        job.acquisition = nil
        promoteAcquisition(job)
    else
        job.vendorAcquisitions[action.index] = nil
        if not next(job.vendorAcquisitions) then job.vendorAcquisitions = nil end
    end
    return true
end

function Queue.HasIssuedAcquisition(job)
    if job and job.acquisition and job.acquisition.status == "issued" then return true end
    for _, action in pairs(job and job.vendorAcquisitions or {}) do
        if action.status == "issued" then return true end
    end
    return false
end

local function sameChoices(left, right)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    for key, value in pairs(left) do
        if not sameChoices(value, right[key]) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

local function recipeInputs(task)
    if not wholeCount(task.executions) or task.executions < 1 then return end
    local inputs = {}
    for _, input in ipairs(task.inputs or {}) do
        if type(input.quantity) ~= "number" then return end
        inputs[#inputs + 1] = table.concat({tostring(input.itemID), tostring(input.quantity / task.executions),
            tostring(input.slotIndex or input.reagentSlotIndex), tostring(input.itemLink)}, ":")
    end
    table.sort(inputs)
    return table.concat(inputs, ",")
end

local function isExactRecipeID(id)
    return type(id) == "string" and (id:match("^level:") ~= nil or id:match("^quality:") ~= nil)
end

local function exactRecipeIdentity(task)
    local id = task.recipeId
    if not isExactRecipeID(id) then
        if task.nativeRecipeID == nil and task.recipeLevel == nil and task.qualityID == nil
            and task.craftingQuality == nil and task.outputVariantKey == nil then return "" end
        return
    end
    local kind, nativeID, selection = id:match("^(%a+):([1-9]%d*):([1-9]%d*)$")
    if task.kind or task.outputKind and task.outputKind ~= "item"
        or not wholeCount(task.nativeRecipeID) or task.nativeRecipeID ~= tonumber(nativeID) then return end
    if kind == "level" then
        if wholeCount(task.recipeLevel) and task.recipeLevel == tonumber(selection) and not task.qualityID then return id end
    elseif kind == "quality" and task.recipeLevel == nil and wholeCount(task.qualityID)
        and task.qualityID == tonumber(selection) and wholeCount(task.craftingQuality) and task.craftingQuality > 0
        and type(task.outputVariantKey) == "string" and task.outputVariantKey ~= "" then
        return id
    end
end

local function validOutputVariant(itemID, variantKey)
    local adapter = FC.InventoryAdapter
    return type(variantKey) == "string" and adapter and adapter.CraftVariantKey
        and adapter.CraftVariantKey(itemID, variantKey) == variantKey
end

local function matchesCraftVariant(task, key, evidence)
    if not isExactRecipeID(task.recipeId) then return true end
    evidence = evidence or task.evidence
    return evidence and key == evidence.outputVariantKey and validOutputVariant(task.outputItemID, key)
        and (not task.qualityID or key == task.outputVariantKey and evidence.qualityID == task.qualityID
            and evidence.craftingQuality == task.craftingQuality)
end

local function recipeAssignment(task)
    local inputs = recipeInputs(task)
    local level = exactRecipeIdentity(task)
    if not inputs or not level then return end
    return table.concat({tostring(task.recipeId), tostring(task.recipeRevision), tostring(task.professionId),
        tostring(task.yield), tostring(task.yieldMax or task.yield), inputs}, "|")
        .. (level ~= "" and "|" .. level or "") .. (task.qualityID and "|" .. task.outputVariantKey or "")
end

local function recipeAssignments(job)
    local result = {}
    for _, task in ipairs(job.tasks or {}) do
        if task.outputItemID and type(task.executions) == "number" and task.executions > 0 then
            local key = recipeAssignment(task)
            if not key then return end
            local assignments = result[task.outputItemID] or {}
            result[task.outputItemID] = assignments
            assignments[key] = true
        end
    end
    return result
end

function Queue.SameCraft(left, right)
    if left.outputItemID ~= right.outputItemID then return false end
    local assignment = recipeAssignment(left)
    return assignment ~= nil and assignment == recipeAssignment(right)
end

function Queue.GetEnchantTask(job)
    if not job or job.outputKind ~= "enchant" then return end
    for _, task in ipairs(job.tasks or {}) do
        if task.kind == "enchant" then return task end
    end
end

local function hasVariableCraft(plan)
    local output = FC.CraftOutput
    return output and output.HasVariableYield and output.HasVariableYield(nil, plan)
end

function Queue.RequiresSeparateCraftPlan(plan)
    local goal = plan and plan.goal
    return goal and (goal.bonusPolicy ~= nil or goal.requestedCasts ~= nil) or hasVariableCraft(plan)
end

local function canSetBonusPolicy(job)
    local execution = FC.Execution
    if not job or Queue.GetJob(job.id) ~= job or (job.status ~= "queued" and job.status ~= "paused")
        or not job.goal or job.outputKind == "enchant" or Queue.IsClearing(job)
        or job.acquisition or Queue.HasIssuedAcquisition(job) or job.invalidatedAfterAction
        or job.invalidatedActiveTask or not hasVariableCraft(job)
        or execution and execution.HasNativeCraftPending and execution.HasNativeCraftPending(job) then return false end
    for _, task in ipairs(job.tasks or {}) do
        if task.status ~= "pending" or (task.completedExecutions or 0) > 0 or task.evidence then return false end
    end
    return true
end

local function linkedSupplyPolicy(job)
    local orders = FC.NetworkOrders
    return orders and orders.GetLinkedSupplyCraftPolicy and orders.GetLinkedSupplyCraftPolicy(job)
end

function Queue.CanSetBonusPolicy(job)
    return canSetBonusPolicy(job) and not linkedSupplyPolicy(job)
end

local function setBonusPolicy(job, policy)
    if job.goal.bonusPolicy ~= policy then
        job.goal.bonusPolicy = policy
        changed()
    end
    return true
end

function Queue.SetBonusPolicy(job, policy)
    if (policy ~= "adaptive" and policy ~= "minimum") or not Queue.CanSetBonusPolicy(job) then return false end
    local stored = (policy == "minimum" or job.goal.networkOrderID) and policy or nil
    return setBonusPolicy(job, stored)
end

function Queue.ApplyLinkedSupplyBonusPolicy(job, policy)
    if (policy ~= "adaptive" and policy ~= "minimum") or not canSetBonusPolicy(job)
        or linkedSupplyPolicy(job) ~= policy then return false end
    return setBonusPolicy(job, policy)
end

local function groupCompatibility(left, right, groupAssignments)
    if not left or not right or not left.rootRecipeId or left.rootRecipeId ~= right.rootRecipeId
        or (left.outputKind == "enchant") ~= (right.outputKind == "enchant")
        or left.rootItemID ~= right.rootItemID or left.characterKey ~= right.characterKey or left.build ~= right.build
        or Queue.RequiresSeparateCraftPlan(left) or Queue.RequiresSeparateCraftPlan(right) then
        return false
    end
    local a, b = left.goal or {}, right.goal or {}
    local destinationA, destinationB = a.destination or {}, b.destination or {}
    if (a.intent or a.type or "additional") ~= (b.intent or b.type or "additional")
        or a.demandId ~= b.demandId or a.networkOrderID ~= b.networkOrderID or a.outputVariant ~= b.outputVariant
        or (destinationA.actorKey or left.characterKey) ~= (destinationB.actorKey or right.characterKey)
        or (destinationA.locationKey or "bags") ~= (destinationB.locationKey or "bags")
        or not sameChoices(a.sourceChoices or {}, b.sourceChoices or {})
        or not sameChoices(a.auctionOnly or {}, b.auctionOnly or {}) then return false end
    if left.outputKind == "enchant" then
        local leftEnchant, rightEnchant = Queue.GetEnchantTask(left), Queue.GetEnchantTask(right)
        return leftEnchant ~= nil and rightEnchant ~= nil and Queue.SameCraft(leftEnchant, rightEnchant)
    end
    local choicesA, choicesB = groupAssignments or recipeAssignments(left), recipeAssignments(right)
    if not choicesA or not choicesB or not choicesA[left.rootItemID] or not choicesB[right.rootItemID] then return false end
    for itemID, assignments in pairs(choicesB) do
        if choicesA[itemID] and not sameChoices(choicesA[itemID], assignments) then return false end
    end
    return true, choicesA, choicesB
end

function Queue.CanGroup(left, right)
    local compatible = groupCompatibility(left, right)
    return compatible
end

-- Keep all members' exact recipe choices in the display group for this paint.
-- Shared item assignments must match across members. A carried material may
-- omit its producer, so only comparing with the first member is insufficient.
function Queue.MergeDisplayAssignments(first, job, groupAssignments)
    local compatible, existing, incoming = groupCompatibility(first, job, groupAssignments)
    if not compatible then return false end
    if existing then
        for itemID, assignments in pairs(incoming) do
            if not existing[itemID] then existing[itemID] = assignments end
        end
    end
    return true, existing
end

local function addCount(counts, itemID, quantity)
    local key = tostring(itemID)
    local total = (counts[key] or 0) + quantity
    counts[key] = total > 0 and total or nil
end

local function signature(plan, replacementOrderID)
    if type(plan) ~= "table" then return nil end
    local parts = {tostring(plan.revision), tostring(plan.rootRecipeId), tostring(plan.status)}
    local function supplyRoutes(routes)
        for _, route in ipairs(routes or {}) do
            parts[#parts + 1] = table.concat({route.kind, route.itemID, route.quantity, route.sourceKey,
                route.sourceLocation, tostring(route.recipeId)}, ":")
            if route.requestedIdentity then parts[#parts + 1] = "variant=" .. route.requestedIdentity end
            supplyRoutes(route.dependencies)
            parts[#parts + 1] = "/"
        end
    end
    if plan.outputKind == "enchant" then parts[#parts + 1] = plan.outputKind end
    for _, task in ipairs(plan.tasks or {}) do
        local level = exactRecipeIdentity(task)
        if not level then return end
        parts[#parts + 1] = table.concat({tostring(task.taskId), tostring(task.recipeId),
            tostring(task.professionId), tostring(task.outputItemID), tostring(task.executions)}, ":")
        if level ~= "" then parts[#parts + 1] = level end
        if task.qualityID then parts[#parts + 1] = tostring(task.craftingQuality) .. ":" .. task.outputVariantKey end
        local deps = copy(task.dependencies or {})
        table.sort(deps)
        parts[#parts + 1] = table.concat(deps, ",")
        if task.kind == "enchant" then
            parts[#parts + 1] = table.concat({task.kind, tostring(task.outputKind), tostring(task.yield),
                tostring(task.outputQuantity)}, ":")
        end
        for _, input in ipairs(task.inputs or {}) do
            parts[#parts + 1] = table.concat({tostring(input.itemID), tostring(input.quantity),
                tostring(input.slotIndex or input.reagentSlotIndex), tostring(input.itemLink)}, ":")
        end
        for _, allocation in ipairs(task.allocations or {}) do
            parts[#parts + 1] = table.concat({tostring(allocation.kind), tostring(allocation.itemID),
                tostring(allocation.quantity), tostring(allocation.requirementId),
                tostring(allocation.producerTaskId), tostring(allocation.locationKey)}, ":")
        end
    end
    for index, requirement in ipairs(plan.requirements or {}) do
        parts[#parts + 1] = table.concat({tostring(requirement.itemID), tostring(requirement.quantity),
            tostring(requirement.kind), tostring(requirement.offerId), tostring(requirement.source),
            tostring(requirement.requirementId)}, "=")
        local supply = plan.networkSupply and plan.networkSupply[index]
        if supply then supplyRoutes(supply.routes) end
    end
    local function walk(node)
        if not node then return end
        parts[#parts + 1] = table.concat({tostring(node.itemID), tostring(node.required),
            tostring(node.source), tostring(node.recipeId), tostring(node.ownedUsed),
            tostring(node.buy), tostring(node.craftCount)}, ":")
        for _, child in ipairs(node.children or {}) do walk(child) end
    end
    walk(plan.tree)
    local goal = plan.goal or {}
    if goal.outputVariant then parts[#parts + 1] = "outputVariant=" .. tostring(goal.outputVariant) end
    local destination = type(goal.destination) == "table" and goal.destination or {}
    parts[#parts + 1] = table.concat({tostring(goal.intent), tostring(goal.quantity),
        tostring(goal.demandId), tostring(destination.actorKey), tostring(destination.locationKey),
        tostring(goal.outputDisposition), tostring(goal.bonusPolicy or "adaptive"), tostring(goal.requestedCasts)}, ":")
    local orderID = goal.networkOrderID or replacementOrderID
    if orderID then parts[#parts + 1] = "order=" .. tostring(orderID) end
    return table.concat(parts, "|")
end

Queue.PlanSignature = signature

local function ownedAllocations(tree, into)
    if not tree then return into end
    if tree.itemID and type(tree.ownedUsed) == "number" and tree.ownedUsed > 0 then
        local key = tostring(tree.itemID)
        into[key] = (into[key] or 0) + tree.ownedUsed
    end
    for _, child in ipairs(tree.children or {}) do ownedAllocations(child, into) end
    return into
end

function Queue.VendorIncrement(job, quote)
    if quote.exactQuantity == true then return 1 end
    -- Older crafting plans approved a vendor pack even when their allocations
    -- only required a few units. Keep receipts and approval limits intact.
    local owner = Flux and Flux.RestockPolicy
    if job.allocations and job.rootRecipeId and owner and owner.SupportsExactVendorQuantities
        and owner.SupportsExactVendorQuantities() then return 1 end
    return type(quote.bundleSize) == "number" and quote.bundleSize >= 1 and quote.bundleSize or 1
end

function Queue.AcquisitionRemaining(job, requirement)
    local remainder = requirement.remaining or requirement.quantity
    if requirement.kind ~= "vendor" then
        local released = requirement.releasedCraftQuantity
        if wholeCount(released) then remainder = math.max(0, remainder - released) end
        return remainder, remainder
    end

    local allocated
    if job.allocations and requirement.requirementId then
        for _, allocation in ipairs(job.allocations) do
            if allocation.requirementId == requirement.requirementId then
                allocated = (allocated or 0) + allocation.quantity
            end
        end
    end
    -- The vendor quote can include a whole-bundle surplus. Only the units
    -- actually allocated to this goal or a craft are necessary for readiness.
    local needed = math.min(allocated or requirement.quantity, requirement.quantity)
    needed = math.max(0, needed - (requirement.quantity - remainder))
    local quote = requirement.offer or requirement.quote or requirement
    local step = Queue.VendorIncrement(job, quote)
    return needed, math.ceil(needed / step) * step
end

local function settle(job)
    for _, task in ipairs(job.tasks) do
        if task.status ~= "complete" then return end
    end
    for _, requirement in ipairs(job.requirements or {}) do
        if Queue.AcquisitionRemaining(job, requirement) > 0 then return end
    end
    local goal = job.goal
    local destination = goal and goal.destination
    if goal and goal.intent == "delivery" and (type(destination) ~= "table"
        or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags") then
        job.status = "awaiting_delivery"
        return
    end
    job.status = "complete"
    job.reservations, job.producedReservations = {}, {}
end

local function releaseAuctionReceipts(job)
    for _, requirement in ipairs(job.requirements or {}) do
        if (requirement.auctionAwaiting or 0) > 0 then
            job.auctionReceiptsReleased = true
            return
        end
    end
end

local function cancel(job)
    if job.status ~= "invalidated" then releaseAuctionReceipts(job) end
    job.status, job.reservations, job.producedReservations = "cancelled", {}, {}
    job.clearRequested = nil
end

local function cancellationBlocker(job)
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "in_flight" then
            return FC.L and FC.L.queueCancelCraft or "Wait for the active craft before cancelling its job."
        end
    end
    if Queue.HasIssuedAcquisition(job) then
        return FC.L and FC.L.queueCancelAcquisition or "Reconcile the active acquisition before cancelling its job."
    end

end

local function uncertainDeliveryTask(job)
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "uncertain" and task.evidence and task.evidence.deliveryLeadJobID then return task end
    end
end

local function deliveryLead(evidence)
    local job = Queue.GetJob(evidence.deliveryLeadJobID)
    for _, task in ipairs(job and job.tasks or {}) do
        if task.taskId == evidence.deliveryLeadTaskID then return job, task end
    end
end

local function settleClearing(job)
    if not Queue.IsClearing(job) or cancellationBlocker(job) then return false end
    local task = uncertainDeliveryTask(job)
    if task then
        local lead, leadTask = deliveryLead(task.evidence)
        local batch = leadTask and activeDeliveryBatch(lead, leadTask)
        if not batch then return false end
        for _, member in ipairs(batch) do
            if not Queue.IsClearing(member.job) then return false end
        end
        for _, member in ipairs(batch) do cancel(member.job) end
        return true
    end
    job.clearRequested = nil
    settle(job)
    if isOpen(job) then cancel(job) end
    return true
end

local function settleQuietClear(job)
    if not Queue.IsClearing(job) or cancellationBlocker(job) then return false end
    if job.status == "uncertain" then
        for _, task in ipairs(job.tasks or {}) do
            if task.status == "uncertain" and (Queue.Reconcile(job, task) or Queue.ReconcilePartial(job, task)) then
                return true
            end
        end
    end
    return settleClearing(job)
end

local function markForClear(job)
    job.clearRequested = true
    releaseAuctionReceipts(job)
end

local unlearned = "Recipe was unlearned. Explicitly replan from fresh recipe data."

local function invalidate(job, reason)
    local deferred = job.invalidatedAfterAction
    job.invalidationReason = reason or type(deferred) == "string" and deferred or unlearned
    job.status = "invalidated"
    job.invalidatedAfterAction = nil
    job.invalidatedActiveTask, job.invalidatedActiveReason = nil, nil
    job.reservations, job.producedReservations = {}, {}
    releaseAuctionReceipts(job)
end

local function settleDeferredInvalidation(job)
    if settleClearing(job) then return true end
    if not isOpen(job) or job.status == "invalidated" or not job.invalidatedAfterAction
        or job.acquisition or job.status == "running" or job.status == "uncertain" then return false end
    invalidate(job)
    return true
end

function Queue.FinishDeferredInvalidation(job)
    if job and Queue.GetJob(job.id) == job and settleDeferredInvalidation(job) then
        changed()
        return true
    end
    return false
end

local function settleAfterCraft(job, task)
    if job.invalidatedActiveTask == task.taskId and task.status ~= "complete" then
        task.blocker = job.invalidatedActiveReason or unlearned
        job.invalidatedAfterAction = job.invalidatedAfterAction or task.blocker
    end
    job.invalidatedActiveTask, job.invalidatedActiveReason = nil, nil
    if not settleDeferredInvalidation(job) then settle(job) end
end

local function retiredShuffleJob(job)
    local goal = job.goal or {}
    if job.accountJobID or goal.scenarioOnly or goal.outputDisposition == "disenchant" or goal.ownedDisenchant
        or goal.disenchantDemandID or goal.disenchantBudget ~= nil then return true end
    for _, task in ipairs(job.tasks or {}) do
        if task.disenchantTaskID or task.kind == "disenchant" or task.kind == "material-conversion" then return true end
    end
    for _, requirement in ipairs(job.requirements or {}) do
        if requirement.exactEquipment then return true end
    end
    return false
end

function Queue.Initialize(charDB)
    if type(charDB) ~= "table" then return false, "Character SavedVariables are unavailable." end
    local build = tostring(FC.state and FC.state.build or "unknown")
    charDB.queueByBuild = charDB.queueByBuild or {}
    state = charDB.queueByBuild[build]
    if type(state) ~= "table" then
        state = {jobs = {}, nextId = 1, build = build}
        charDB.queueByBuild[build] = state
    end
    state.jobs = state.jobs or {}
    state.nextId = tonumber(state.nextId) or 1
    for index = #state.jobs, 1, -1 do
        local job = state.jobs[index]
        if retiredShuffleJob(job) then
            state.retiredJobs = state.retiredJobs or {}
            state.retiredJobs[#state.retiredJobs + 1] = table.remove(state.jobs, index)
        end
    end
    for _, job in ipairs(state.jobs) do
        job.reservations = job.reservations or {}
        job.producedReservations = job.producedReservations or {}
        promoteAcquisition(job)
        for _, action in ipairs(Queue.Acquisitions(job)) do
            action.dispatching = nil
            if action.status == "issued" then action.status = "uncertain" end
        end
        if job.status == "running" then job.status = "uncertain" end
        for _, task in ipairs(job.tasks or {}) do
            if task.status == "in_flight" then
                task.status = "uncertain"
                task.blocker = reloadCraftReason
                job.status = "uncertain"
            end
        end
    end
    markAccountCraftClears()
    for _, job in ipairs(state.jobs) do
        settleQuietClear(job)
    end
    changed(true)
    return true
end

function Queue.GetJobs()
    return state and state.jobs or {}
end

local function jobLists()
    local source = Queue.GetJobs()
    local cacheable = state and source == state.jobs
    if cacheable and jobListsCache then return jobListsCache end
    local lists = {open = {}, reconcile = {}, released = {}}
    for _, job in ipairs(source) do
        local open = isOpen(job)
        if open then lists.open[#lists.open + 1] = job end
        -- A saved job can still carry an outstanding receipt after closing.
        if open or job.acquisition or job.vendorAcquisitions then lists.reconcile[#lists.reconcile + 1] = job end
        if job.auctionReceiptsReleased then lists.released[#lists.released + 1] = job end
    end
    if cacheable then jobListsCache = lists end
    return lists
end

-- The queue owns these ordered lists. Consumers may read the lists and jobs.
function Queue.GetOpenJobs() return jobLists().open end
function Queue.GetAcquisitionJobs() return jobLists().reconcile end
function Queue.GetReleasedAuctionJobs() return jobLists().released end

local function accountQueueContext()
    local db, inventory, orders = FC.state and FC.state.db, FC.NetworkInventory, FC.NetworkOrders
    if not (state and db and inventory and inventory.GetCurrentActor and inventory.GetActor and orders and orders.GetScope) then return end
    local actor = inventory.GetCurrentActor()
    local scope = orders.GetScope(actor)
    if scope and actor.currentlyActive == true then return db, actor, scope, tostring(FC.state.build) end
end

local function accountQueueOwner(db, scope, ownerKey, build)
    local index = db.accountCraftQueue
    local world = type(index) == "table" and index[scope]
    local entry = type(world) == "table" and world[ownerKey]
    if type(entry) == "table" and entry.build == build then return entry end
end

local function stopCraftSupply(ownerKey, build, jobID, orderID)
    local procurement, orders = FC.Procurement, FC.NetworkOrders
    if procurement and procurement.StopQueuedCraft then procurement.StopQueuedCraft(ownerKey, build, jobID) end
    if orders and orders.StopQueuedCraftSupply then orders.StopQueuedCraftSupply(ownerKey, build, jobID, orderID) end
end

local function stopLocalCraftSupply(job)
    local _, actor, _, build = accountQueueContext()
    if actor and job.characterKey == FC.state.characterKey and tostring(job.build) == build then
        stopCraftSupply(actor.key, build, job.id, job.goal and job.goal.networkOrderID)
    end
end

markAccountCraftClears = function()
    local db, actor, scope, build = accountQueueContext()
    local entry = db and accountQueueOwner(db, scope, actor.key, build)
    if not entry or not entry.clearing then return end
    local clearing = entry.clearing
    entry.clearing = nil
    accountQueuePublication = nil
    local pending = {}
    for _, job in ipairs(Queue.GetJobs()) do
        local request = clearing[job.id]
        if isOpen(job) and job.characterKey == FC.state.characterKey and tostring(job.build) == build
            and (request == true or type(request) == "table" and request.orderID == (job.goal and job.goal.networkOrderID)
                and (request.planRevision == nil or request.planRevision == job.planRevision)) then
            markForClear(job)
            pending[#pending + 1] = job
        end
    end
    return pending
end

local function applyAccountCraftClears()
    local pending = markAccountCraftClears()
    if not pending then return end
    for _, job in ipairs(pending) do
        stopLocalCraftSupply(job)
        settleQuietClear(job)
    end
    changed()
end

local function accountRootForecast(job, craftTasks)
    local graph = FC.Graph
    local readMastery = FC.CraftOutput and FC.CraftOutput.ReadSpecialization
    local profession, casts, forecast, mixedMinimum, mixedRange, mixedBeforeBonus
    local mastery
    local outputs = {}
    for _, task in ipairs(job.tasks or {}) do
        if not profession and task.recipeId == job.rootRecipeId then profession = task.professionName end
        if job.rootItemID and task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
            and (not task.actorKey or task.actorKey == job.characterKey)
            and (not task.outputKind or task.outputKind == "item") and task.kind ~= "essence-conversion"
            and wholeCount(task.executions) then
            local remaining = task.executions - Queue.VisibleCompletedExecutions(task)
            casts = (casts or 0) + remaining
            if graph and remaining > 0 then
                local view = craftTasks and craftTasks[task.taskId] or task
                local rows = graph.QueueTaskOutputRows(job, task, view, remaining)
                for _, row in ipairs(rows) do
                    outputs[#outputs + 1] = row
                    local candidate = readMastery and readMastery(row.outputMastery)
                    if #outputs == 1 then
                        mastery = candidate
                    elseif mastery and (not candidate or mastery.masteryActive ~= candidate.masteryActive
                        or mastery.masterySpellID ~= candidate.masterySpellID or mastery.masteryQuestID ~= candidate.masteryQuestID) then
                        mastery = nil
                    end
                    if not row.minimum or forecast and (forecast.yield ~= row.minimum
                        or forecast.skillScaled ~= (row.skillScaled == true)) then
                        mixedMinimum = true
                    elseif forecast then
                        if forecast.yieldMax ~= row.maximum or forecast.unboundedBonus ~= (row.unboundedBonus == true) then
                            mixedRange = true
                        end
                        if forecast.yieldMaxBeforeBonus ~= row.maximumBeforeBonus then mixedBeforeBonus = true end
                    else
                        forecast = {recipeId = task.recipeId, outputItemID = task.outputItemID, yield = row.minimum,
                            yieldMax = row.maximum, yieldMaxBeforeBonus = row.maximumBeforeBonus,
                            unboundedBonus = row.unboundedBonus == true, skillScaled = row.skillScaled == true}
                    end
                end
            end
        end
    end
    local mixed = #outputs > 1 and (mixedMinimum or mixedRange or mixedBeforeBonus)
    local batch
    if mixed then
        batch = graph.CraftOutputTotals(outputs)
    end
    if mixedMinimum then
        forecast = mixed and {recipeId = job.rootRecipeId, outputItemID = job.rootItemID} or nil
    elseif mixedRange then
        forecast.yieldMax, forecast.unboundedBonus = nil, false
    end
    if forecast and mixedBeforeBonus then forecast.yieldMaxBeforeBonus = nil end
    if forecast then
        forecast.batch, forecast.mixed, forecast.outputMastery = batch, mixed and true or nil, mastery
    end
    return profession, casts, forecast
end

local function recordedRootForecast(job)
    local forecast = job.rootOutputForecast
    if type(forecast) ~= "table" or forecast.recipeId ~= job.recipeId or forecast.outputItemID ~= job.itemID
        or not job.recipeId or not wholeCount(job.itemID) or job.itemID < 1 then return end
    local graph = FC.Graph
    local batch = graph and graph.ValidateCraftOutputTotals(forecast.batch, job.remainingRootCasts)
    local mixed = forecast.mixed == true and wholeCount(job.remainingRootCasts) and job.remainingRootCasts > 0
    local readMastery = FC.CraftOutput and FC.CraftOutput.ReadSpecialization
    local mastery = readMastery and readMastery(forecast.outputMastery)
    local minimum, maximum = forecast.yield, forecast.yieldMax
    if not wholeCount(minimum) or minimum < 1
        or maximum ~= nil and (not wholeCount(maximum) or maximum < minimum) then
        if batch or mixed then
            return {recipeId = job.recipeId, outputItemID = job.itemID, batch = batch, mixed = mixed, outputMastery = mastery}
        end
        return
    end
    local before = forecast.yieldMaxBeforeBonus
    if not wholeCount(before) or before <= minimum then before = nil end
    return {recipeId = job.recipeId, outputItemID = job.itemID, yield = minimum, yieldMax = maximum,
        yieldMaxBeforeBonus = before, unboundedBonus = forecast.unboundedBonus == true, skillScaled = forecast.skillScaled == true,
        batch = batch, mixed = mixed and true or nil, outputMastery = mastery}
end

local function recordedRequestForecast(order, build)
    local casts = order.requestedCasts
    if not wholeCount(casts) or casts == 0 or order.interface ~= tonumber(build) then return end
    local forecast = recordedRootForecast(order)
    if forecast and forecast.yield and forecast.yield * casts == order.quantity then return forecast end
end

local function recordedRootObservation(job, ownerKey, build, batch, minimumCasts)
    local recipeId = job.rootRecipeId or job.recipeId
    local itemID = job.rootItemID or job.itemID
    local variant = job.goal and job.goal.outputVariant or job.outputVariant
    if type(batch) ~= "table" or batch.jobID ~= job.id or batch.ownerKey ~= ownerKey or batch.build ~= build
        or not recipeId or batch.recipeId ~= recipeId or not wholeCount(itemID) or itemID == 0
        or batch.itemID ~= itemID or not wholeCount(batch.casts) or batch.casts < minimumCasts
        or not wholeCount(batch.quantity) or batch.quantity < batch.casts then return end
    if variant and batch.variantKey ~= variant
        or isExactRecipeID(recipeId) and not validOutputVariant(itemID, batch.variantKey) then return end
    return {quantity = batch.quantity, casts = batch.casts}
end

local function publishCraftQueue(db, actor, scope, build)
    local previous = accountQueuePublication
    local revision = Queue.GetRevision()
    if previous and previous.state == state and previous.revision == revision and previous.db == db
        and previous.actor == actor.key and previous.scope == scope and previous.build == build then return end
    local jobs = {}
    for _, job in ipairs(Queue.GetOpenJobs()) do
        if (job.rootRecipeId or job.outputKind == "enchant" or job.goal and job.goal.finishedPurchase) and not Queue.IsClearing(job)
            and job.characterKey == FC.state.characterKey and tostring(job.build) == build then
            local graph = FC.Graph
            local craftTasks = graph and graph.QueueCraftTasks(job, true)
            local profession, remainingRootCasts, rootOutputForecast = accountRootForecast(job, craftTasks)
            local castSummary = FC.CraftBatch and FC.CraftBatch.GetQueueSummary({job}, true)
            if castSummary then castSummary.tasks = nil end
            local tooltip = FC.NetworkCraftTooltip
            local tree = tooltip and tooltip.SnapshotGraph(job.tree, job.networkSupply, job, craftTasks)
            local economics
            if FC.Pricing and FC.Pricing.QueueTotals then
                local cost, unit, profit = FC.Pricing.QueueTotals({job})
                if cost ~= nil then economics = {cost = cost, unit = unit, profit = profit} end
            end
            local goal = job.goal or {}
            local quantity, casts, variantKey = Queue.GetLastCraftBatch(job, true)
            local rootCraftBatch = quantity and {quantity = quantity, casts = casts, variantKey = variantKey,
                jobID = job.id, ownerKey = actor.key, build = build, recipeId = job.rootRecipeId, itemID = job.rootItemID}
            quantity, casts, variantKey = Queue.GetRootObservedOutput(job)
            local rootObservedOutput = quantity and {quantity = quantity, casts = casts, variantKey = variantKey,
                jobID = job.id, ownerKey = actor.key, build = build, recipeId = job.rootRecipeId, itemID = job.rootItemID}
            jobs[#jobs + 1] = {id = job.id, itemID = job.rootItemID, name = job.tree and job.tree.name,
                profession = profession, status = job.status, quantity = Queue.VisibleOutstandingOutput(job),
                orderID = goal.networkOrderID, castSummary = castSummary, planRevision = job.planRevision,
                tree = tree, recipeId = job.rootRecipeId, economics = economics, remainingRootCasts = remainingRootCasts,
                rootOutputForecast = rootOutputForecast, requestedCasts = goal.requestedCasts, bonusPolicy = goal.bonusPolicy,
                rootCraftBatch = rootCraftBatch, rootObservedOutput = rootObservedOutput, outputVariant = goal.outputVariant}
        end
    end
    db.accountCraftQueue = type(db.accountCraftQueue) == "table" and db.accountCraftQueue or {}
    local world = type(db.accountCraftQueue[scope]) == "table" and db.accountCraftQueue[scope] or {}
    db.accountCraftQueue[scope] = world
    local previousEntry = accountQueueOwner(db, scope, actor.key, build)
    local clearing = previousEntry and previousEntry.clearing
    world[actor.key] = (#jobs > 0 or clearing) and {build = build, owner = actor.name or actor.key,
        jobs = jobs, clearing = clearing} or nil
    accountQueuePublication = {state = state, revision = revision, db = db, actor = actor.key, scope = scope, build = build}
end

function Queue.PublishAccountCraftQueue()
    local db, actor, scope, build = accountQueueContext()
    if db then publishCraftQueue(db, actor, scope, build) end
end

-- Entries are for display. Crafting and acquisition use the character's own queue.
function Queue.GetAccountCraftQueue()
    local rows = {}
    local db, actor, scope, build = accountQueueContext()
    if not db then return rows end
    publishCraftQueue(db, actor, scope, build)
    local orders = FC.NetworkOrders
    local requested = orders.GetQueuedCrafts and orders.GetQueuedCrafts() or {}
    local assignments = {}
    for _, order in ipairs(requested) do assignments[order.id] = order end
    local function requesterName(order)
        if not order or not order.requesterKey then return end
        local requester = order.requesterKey == actor.key and actor or FC.NetworkInventory.GetActor(order.requesterKey)
        return requester and requester.name or order.requesterKey
    end
    local linked, owners = {}, {}
    local world = db.accountCraftQueue[scope]
    for key, entry in pairs(world) do
        if entry.build == build then
            if key ~= actor.key then owners[#owners + 1] = key end
            for _, job in ipairs(entry.jobs) do
                local order = job.orderID and assignments[job.orderID]
                if order and order.sourceKey == key then linked[job.orderID] = true end
            end
        end
    end
    table.sort(owners)
    for _, key in ipairs(owners) do
        local entry = world[key]
        for _, job in ipairs(entry.jobs) do
            local order = job.orderID and assignments[job.orderID]
            if not (entry.clearing and entry.clearing[job.id]) and (not job.orderID or order and order.sourceKey == key) then
                rows[#rows + 1] = {owner = entry.owner, ownerKey = key, scope = scope, build = build, jobID = job.id,
                    orderID = job.orderID, itemID = job.itemID, name = job.name, profession = job.profession,
                    status = job.status, quantity = job.quantity, castSummary = job.castSummary,
                    tree = job.tree, recipeId = job.recipeId, economics = job.economics,
                    remainingRootCasts = job.remainingRootCasts, planRevision = job.planRevision,
                    rootOutputForecast = recordedRootForecast(job),
                    rootCraftBatch = recordedRootObservation(job, key, build, job.rootCraftBatch, 2),
                    rootObservedOutput = recordedRootObservation(job, key, build, job.rootObservedOutput, 1),
                    requesterKey = order and order.requesterKey,
                    requesterName = requesterName(order), requestedQuantity = order and order.quantity,
                    requestedCasts = job.requestedCasts or order and order.requestedCasts,
                    bonusPolicy = job.bonusPolicy or order and order.bonusPolicy}
            end
        end
    end
    for _, order in ipairs(requested) do
        if not linked[order.id] then
            local source = order.sourceKey == actor.key and actor or FC.NetworkInventory.GetActor(order.sourceKey)
            local forecast = recordedRequestForecast(order, build)
            local tree = forecast and order.pendingCraftTree
            if type(tree) ~= "table" or tree.recipeId ~= order.recipeId or tree.itemID ~= order.itemID
                or tree.required ~= order.quantity or type(tree.children) ~= "table" then tree = nil end
            rows[#rows + 1] = {owner = source and source.name or order.sourceKey, ownerKey = order.sourceKey,
                scope = scope, build = build, orderID = order.id, itemID = order.itemID, status = "queued",
                quantity = order.quantity, recipeId = order.recipeId, requesterKey = order.requesterKey,
                requesterName = requesterName(order), requestedQuantity = order.quantity,
                requestedCasts = order.requestedCasts, bonusPolicy = order.bonusPolicy,
                rootOutputForecast = forecast, tree = tree,
                current = order.sourceKey == actor.key}
        end
    end
    return rows
end

local function publishedCraft(entry, jobID, orderID)
    if not entry then return end
    for _, job in ipairs(entry.jobs) do
        if (not jobID or job.id == jobID) and job.orderID == orderID
            and not (entry.clearing and entry.clearing[job.id]) then return job end
    end
end

function Queue.CancelAccountCraft(row)
    local db, actor, scope, build = accountQueueContext()
    local missing = FC.L.queueMissingJob
    if not db or not row or not row.ownerKey or row.scope ~= scope or row.build ~= build then return false, missing end
    local own = row.ownerKey == actor.key
    local entry, jobID = accountQueueOwner(db, scope, row.ownerKey, build), row.jobID
    local published
    if jobID then
        published = not own and publishedCraft(entry, jobID, row.orderID)
        if not published or published.planRevision ~= row.planRevision then return false, missing end
    elseif not row.orderID then return false, missing end

    local orders = FC.NetworkOrders
    if row.orderID then
        local order, reason = orders.CancelQueuedCraft(row.orderID, row.ownerKey)
        if not order then return false, FC.L.network.errors[reason] or reason end
        if not jobID and tostring(order.interface) == build then
            published = not own and publishedCraft(entry, nil, row.orderID)
            jobID = published and published.id or order.sourceQueueID
        end
    end
    local localJob, marked
    if own then
        for _, job in ipairs(Queue.GetJobs()) do
            if job.characterKey == FC.state.characterKey and tostring(job.build) == build
                and job.goal and job.goal.networkOrderID == row.orderID then
                localJob = job
                if isOpen(job) then break end
            end
        end
        jobID = localJob and localJob.id
        if localJob and isOpen(localJob) then
            markForClear(localJob)
            settleQuietClear(localJob)
            marked = true
        end
    elseif jobID then
        if not entry then
            publishCraftQueue(db, actor, scope, build)
            entry = {build = build, owner = row.owner or row.ownerKey, jobs = {}}
            db.accountCraftQueue[scope][row.ownerKey] = entry
        end
        entry.clearing = entry.clearing or {}
        entry.clearing[jobID] = {orderID = row.orderID, planRevision = published and published.planRevision}
    end
    if localJob or published then
        stopCraftSupply(row.ownerKey, build, jobID, row.orderID)
    end
    if marked then changed()
    elseif FC.Emit then FC:Emit("QUEUE_CHANGED") end
    return true
end

local function remainingCraftExecutions(task, actor, activeOnly)
    if task.actorKey and task.actorKey ~= actor then return 0 end
    if task.status ~= "in_flight" and task.status ~= "uncertain" and (task.status ~= "pending" or activeOnly) then
        return 0
    end
    return task.remainingExecutions or (task.executions or 0) - (task.completedExecutions or 0)
end

-- The set belongs to the queue. Consumers may read its numeric item IDs.
function Queue.GetCraftMaterialIDs()
    local actor = FC.state and FC.state.characterKey
    local build = tostring(FC.state and FC.state.build)
    local revision = Queue.GetRevision()
    local orders = FC.NetworkOrders
    local supplyRevision = orders and orders.GetRevision and orders.GetRevision()
    local cached = craftMaterialCache
    if cached and cached.state == state and cached.revision == revision and cached.actor == actor and cached.build == build
        and cached.supplyRevision == supplyRevision then
        return cached.items
    end

    local items = {}
    for _, job in ipairs(Queue.GetOpenJobs()) do
        if actor and job.characterKey == actor and job.build == build and (job.status == "queued"
            or job.status == "running" or job.status == "paused" or job.status == "uncertain") then
            local activeOnly = Queue.IsClearing(job) or job.invalidatedAfterAction
            for _, task in ipairs(job.tasks or {}) do
                if remainingCraftExecutions(task, actor, activeOnly) > 0 then
                    for _, input in ipairs(task.inputs or {}) do
                        local itemID = tonumber(input.itemID)
                        if itemID and itemID > 0 and itemID < math.huge and itemID % 1 == 0
                            and (tonumber(input.quantity) or 0) > 0 then items[itemID] = true end
                    end
                end
            end
        end
    end
    if orders and orders.GetCarriedSupplyHolds then
        for itemID in pairs(orders.GetCarriedSupplyHolds()) do items[tonumber(itemID)] = true end
    end
    craftMaterialCache = {state = state, revision = revision,
        supplyRevision = supplyRevision, actor = actor, build = build, items = items}
    return items
end

local function addReservations(reserved, entries, itemKey)
    if not entries then return end
    if itemKey and getmetatable(entries) == nil then
        local count = entries[itemKey]
        if count ~= nil then reserved[itemKey] = (reserved[itemKey] or 0) + count end
        return
    end
    for itemID, count in pairs(entries) do
        if not itemKey or itemID == itemKey then reserved[itemID] = (reserved[itemID] or 0) + count end
    end
end

function Queue.Reserved(exceptJob, batchOrders, exceptOrderID, itemKey)
    local reserved = {}
    if not state then return reserved end
    for _, job in ipairs(Queue.GetOpenJobs()) do
        if job ~= exceptJob and not (batchOrders and batchOrders[job]) and isOpen(job) then
            addReservations(reserved, job.reservations, itemKey)
            addReservations(reserved, job.producedReservations, itemKey)
        end
    end
    local orders = FC.NetworkOrders
    if orders and orders.GetCarriedSupplyHolds then
        local except = exceptOrderID or exceptJob and exceptJob.goal and exceptJob.goal.networkOrderID
        for itemID, quantity in pairs(orders.GetCarriedSupplyHolds(except)) do
            if not itemKey or tostring(itemID) == itemKey then addCount(reserved, itemID, quantity) end
        end
    end
    return reserved
end

-- Attribute only existing holds to uncompleted craft inputs.
function Queue.GetCraftReservations()
    local committed = {}
    local actor = FC.state and FC.state.characterKey
    if not (state and actor) then return committed end
    local build = tostring(FC.state.build)
    for _, job in ipairs(Queue.GetOpenJobs()) do
        if job.characterKey == actor and job.build == build and (job.rootRecipeId or job.outputKind == "enchant")
            and (job.status == "queued" or job.status == "running" or job.status == "paused" or job.status == "uncertain") then
            local required = {}
            local activeOnly = Queue.IsClearing(job) or job.invalidatedAfterAction
            for _, task in ipairs(job.tasks or {}) do
                local remaining = remainingCraftExecutions(task, actor, activeOnly)
                local executions = task.executions or 0
                if remaining > 0 and executions > 0 then
                    for _, input in ipairs(task.inputs or {}) do
                        if input.itemID and input.quantity then
                            addCount(required, input.itemID, math.floor(input.quantity * math.min(remaining, executions) / executions))
                        end
                    end
                end
            end
            for key, quantity in pairs(required) do
                local held = (job.reservations and job.reservations[key] or 0)
                    + (job.producedReservations and job.producedReservations[key] or 0)
                if held > 0 then addCount(committed, key, math.min(held, quantity)) end
            end
        end
    end
    local orders = FC.NetworkOrders
    if orders and orders.GetCarriedSupplyHolds then
        addReservations(committed, orders.GetCarriedSupplyHolds(nil, true))
    end
    return committed
end

function Queue.AvailableCount(itemID, physicalCount, job, exceptOrderID)
    local itemKey = tostring(itemID)
    return math.max(0, physicalCount - (Queue.Reserved(job, nil, exceptOrderID, itemKey)[itemKey] or 0))
end

function Queue.AvailableInventory(counts, exceptJob, batchOrders, exceptOrderID)
    local result = copy(counts or {})
    for itemID, count in pairs(Queue.Reserved(exceptJob, batchOrders, exceptOrderID)) do
        local numeric = tonumber(itemID)
        local current = result[numeric] or result[itemID] or 0
        result[numeric or itemID] = math.max(0, current - count)
        if numeric then result[itemID] = nil end
    end
    return result
end

function Queue.CanReplace(job)
    if not job or Queue.GetJob(job.id) ~= job or not isOpen(job)
        or Queue.IsClearing(job)
        or job.status == "uncertain" or job.status == "running" or job.status == "awaiting_delivery"
        or job.acquisition then return false end
    for _, requirement in ipairs(job.requirements or {}) do
        if (requirement.auctionAwaiting or 0) > 0 then return false, "reviseAfterDelivery" end
    end
    if job.networkSupply then
        for id, requirement in ipairs(job.requirements or {}) do
            local _, pending = Queue.PurchaseRemaining(job, requirement, id)
            if pending and pending > 0 then return false, "reviseAfterDelivery" end
        end
    end
    return true
end

function Queue.CanRefreshStock(job)
    local goal = job and job.goal
    local orders = FC.NetworkOrders
    if not (goal and goal.intent == "additional" and job.rootRecipeId and job.rootItemID
        and Queue.GetJob(job.id) == job and job.status == "queued" and job.characterKey == FC.state.characterKey
        and job.build == tostring(FC.state.build) and not Queue.IsClearing(job)
        and not goal.demandId and not goal.networkOrderID and not goal.finishedPurchase and not goal.outputVariant
        and not job.acquisition and not next(job.vendorAcquisitions or {})
        and not job.invalidatedAfterAction and not job.invalidatedActiveTask
        and orders and orders.CanReplaceUntouchedJobSupply) then return false end
    for _, task in ipairs(job.tasks or {}) do
        if task.status ~= "pending" or (task.completedExecutions or 0) > 0
            or task.remainingExecutions ~= task.executions or task.inFlight then return false end
    end
    local procurement = FC.Procurement
    for id, requirement in ipairs(job.requirements or {}) do
        if (requirement.auctionAwaiting or 0) > 0 or (requirement.auctionSpent or 0) > 0
            or (requirement.vendorIssuedUnits or 0) > 0 or (requirement.vendorIssuedCopper or 0) > 0
            or requirement.remaining and requirement.remaining < requirement.quantity
            or procurement and procurement.HasReceipts and procurement.HasReceipts(job, id) then return false end
    end
    return orders.CanReplaceUntouchedJobSupply(job)
end

local function settledBatchOutput(task, casts)
    local evidence = task.evidence
    local delivery = evidence and evidence.deliveryBatchCredit
    if delivery and delivery.casts == casts then return delivery.quantity end
    if not evidence or evidence.sawCraftEvent ~= true
        or (evidence.matchedExecutions or evidence.batch) ~= casts
        or evidence.recipeId and evidence.recipeId ~= task.recipeId then return end
    local minimum = task.yield * casts
    if evidence.confirmedByCreatedOutput == casts and evidence.reportedOutput == minimum then return minimum end
    if not wholeCount(evidence.beforeOutput) or not wholeCount(evidence.afterOutput) then return end
    local made = evidence.afterOutput - evidence.beforeOutput
    if made == minimum and (not evidence.reportedOutput or evidence.reportedOutput == made) then return made end
    if made > minimum and evidence.reportedOutput == made
        and (evidence.uncappedYield and casts == 1
            or wholeCount(evidence.maxYield) and made <= casts * evidence.maxYield) then return made end
end

local function settledTaskOutput(task, casts)
    if casts == 0 then return 0 end
    if task.confirmedProductionCasts == casts and wholeCount(task.confirmedProduced) then
        return task.confirmedProduced
    end
    return settledBatchOutput(task, casts)
end

local function verifiedCraftBatch(task, receipt, includeSingle)
    if type(receipt) ~= "table" or task.outputKind ~= "item" or receipt.sawCraftEvent ~= true
        or receipt.recipeId ~= task.recipeId or receipt.professionId ~= task.professionId
        or not matchesCraftVariant(task, receipt.resultVariantKey, receipt) then return end
    local casts, quantity = receipt.matchedExecutions, receipt.exactOutputReceipt
    if wholeCount(casts) and casts >= (includeSingle and 1 or 2) and wholeCount(receipt.batch) and casts <= receipt.batch
        and wholeCount(task.completedExecutions) and casts <= task.completedExecutions
        and wholeCount(quantity) and quantity > 0 and quantity == receipt.reportedOutput
        and wholeCount(receipt.beforeOutput) and wholeCount(receipt.afterOutput)
        and receipt.afterOutput - receipt.beforeOutput == quantity and wholeCount(receipt.startedAt) then
        return receipt
    end
end

local function canObserveTaskOutput(job, task)
    local target, interface = FC.target, FC.expectedInterface
    local supported = target == "forever" or target == "era" or target == "anniversary"
        or target == "classic" and (interface == 30403 or interface == 30405)
    return supported and job.rootRecipeId and job.rootItemID and task.outputKind == "item" and not task.kind
        and (not task.actorKey or task.actorKey == job.characterKey)
end

local function observedTaskOutput(task, completed)
    local observed = task.observedCraftOutput
    if type(observed) == "table" and observed.recipeId == task.recipeId and observed.itemID == task.outputItemID
        and observed.variantKey == task.outputVariantKey and wholeCount(observed.casts) and observed.casts > 0 and observed.casts <= completed
        and wholeCount(observed.quantity) and observed.quantity >= observed.casts then return observed end
end

local function recordTaskOutput(job, task, receipt, previousCasts)
    if not canObserveTaskOutput(job, task) then return end
    local previous = observedTaskOutput(task, previousCasts)
    task.observedCraftOutput = {recipeId = task.recipeId, itemID = task.outputItemID, variantKey = task.outputVariantKey,
        casts = (previous and previous.casts or 0) + receipt.matchedExecutions,
        quantity = (previous and previous.quantity or 0) + receipt.exactOutputReceipt}
end

function Queue.GetYieldReplacementRequest(job)
    local goal = job and job.goal
    local destination = goal and goal.destination
    if not (job and FC.state and (job.status == "queued" or job.status == "paused")
        and job.characterKey == FC.state.characterKey and job.build == tostring(FC.state.build)
        and job.rootRecipeId and job.rootItemID and job.outputKind ~= "enchant"
        and not (job.invalidatedAfterAction or job.invalidatedActiveTask or job.networkSupply)
        and goal and goal.intent == "additional" and not (goal.demandId or goal.finishedPurchase)
        and destination and destination.actorKey == job.characterKey and destination.locationKey == "bags"
        and Queue.CanReplace(job)) then return end
    local orderID, orders = goal.networkOrderID, FC.NetworkOrders
    if orderID and not (orders and orders.CanReviewCraftYield and orders.CanReviewCraftYield(job)) then return end
    for _, requirement in ipairs(job.requirements or {}) do
        if Queue.AcquisitionRemaining(job, requirement) > 0 then return end
    end
    local root
    for _, task in ipairs(job.tasks or {}) do
        if (task.status ~= "pending" and task.status ~= "complete")
            or task.actorKey and task.actorKey ~= job.characterKey then return end
        if task.outputItemID == job.rootItemID then
            if root or task.recipeId ~= job.rootRecipeId or task.kind or task.outputKind ~= "item" then return end
            root = task
        end
    end
    if not root or root.status ~= "pending" or not wholeCount(root.yield) or root.yield < 1
        or not wholeCount(root.executions) or not wholeCount(root.completedExecutions)
        or root.completedExecutions >= root.executions or root.remainingExecutions ~= root.executions - root.completedExecutions then
        return
    end
    if orderID and root.completedExecutions ~= 0 then return end
    for _, allocation in ipairs(job.allocations or {}) do
        if allocation.goal and allocation.producerTaskId ~= root.taskId then return end
    end
    local credited = settledTaskOutput(root, root.completedExecutions)
    local casts, quantity
    if goal.requestedCasts ~= nil then
        if goal.requestedCasts ~= root.executions then return end
        casts = root.remainingExecutions
    else
        local requested = job.summary and job.summary.requested
        if not wholeCount(requested) or credited == nil then return end
        quantity = requested - credited
        if quantity < 1 then return end
    end
    return {root = root, requestedCasts = casts, quantity = quantity, creditedOutput = credited, networkOrderID = orderID,
        sourceChoices = goal.sourceChoices, bonusPolicy = goal.bonusPolicy, outputDisposition = goal.outputDisposition,
        destination = destination, previousStatus = job.status, revision = job.planRevision}
end

local function yieldReplacementMatches(plan, job, review)
    local current = Queue.GetYieldReplacementRequest(job)
    local requested = review.request
    if not current or not requested or current.root ~= requested.root or current.quantity ~= requested.quantity
        or current.networkOrderID ~= requested.networkOrderID
        or current.requestedCasts ~= requested.requestedCasts or current.creditedOutput ~= requested.creditedOutput
        or current.revision ~= requested.revision or current.previousStatus ~= requested.previousStatus
        or not plan or plan.status ~= "ready" or #(plan.requirements or {}) > 0 or plan.networkSupply
        or plan.rootItemID ~= job.rootItemID or plan.rootRecipeId ~= job.rootRecipeId or not plan.summary then return false end
    local goal = plan.goal
    local destination = goal and goal.destination
    if not (goal and goal.intent == "additional" and goal.autoBuyVendor == false
        and goal.requestedCasts == current.requestedCasts
        and (goal.outputDisposition or "keep") == (current.outputDisposition or "keep")
        and (goal.bonusPolicy or "adaptive") == (current.bonusPolicy or "adaptive")
        and sameChoices(goal.sourceChoices or {}, current.sourceChoices or {})
        and not (goal.demandId or goal.networkOrderID) and destination
        and destination.actorKey == current.destination.actorKey and destination.locationKey == current.destination.locationKey) then
        return false
    end
    local root
    for _, task in ipairs(plan.tasks or {}) do
        if task.outputItemID == job.rootItemID then
            if root or task.recipeId ~= job.rootRecipeId or task.professionId ~= current.root.professionId
                or task.kind or task.outputKind ~= "item"
                or exactRecipeIdentity(task) ~= exactRecipeIdentity(current.root) then return false end
            root = task
        end
    end
    if not root or not wholeCount(root.yield) or root.yield < 1 or root.yield ~= review.rootYield then return false end
    local inputs = recipeInputs(current.root)
    if not inputs or inputs ~= recipeInputs(root) then return false end
    local casts = current.requestedCasts or math.ceil(current.quantity / root.yield)
    return root.executions == casts and plan.summary.requested == (current.quantity or casts * root.yield)
        and plan.summary.output == casts * root.yield
        and (not current.networkOrderID or plan.summary.requested <= (FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000))
end

local function batchable(job)
    local goal = job and job.goal
    local destination = goal and goal.destination
    if not job or job.outputKind == "enchant" or job.status ~= "queued" or not job.rootRecipeId
        or Queue.RequiresSeparateCraftPlan(job)
        or job.characterKey ~= FC.state.characterKey
        or job.build ~= tostring(FC.state.build) or not goal or goal.intent ~= "additional" or goal.demandId or goal.networkOrderID
        or not destination or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags"
        or job.invalidatedAfterAction or job.invalidatedActiveTask
        or not Queue.CanReplace(job) or Queue.OutstandingOutput(job) <= 0 then return false end
    for _, requirement in ipairs(job.requirements or {}) do
        if Queue.AcquisitionRemaining(job, requirement) > 0 then return false end
    end
    return true
end

function Queue.GetBatchOrders(job)
    if not batchable(job) then return end
    local orders = {}
    local hasPrerequisites
    for _, candidate in ipairs(Queue.GetOpenJobs()) do
        if candidate == job or Queue.CanGroup(job, candidate) and batchable(candidate) then
            local compatible = true
            for _, member in ipairs(orders) do
                if not Queue.CanGroup(member, candidate) then compatible = false; break end
            end
            if compatible then
                orders[#orders + 1] = candidate
                hasPrerequisites = hasPrerequisites or #candidate.tasks > 1
            end
        end
    end
    if hasPrerequisites and #orders > 1 then return orders end
end

-- Rebuild only the outstanding work. Carried intermediates can replace
-- producer crafts, but each final recipe and reagent assignment stays bounded.
function Queue.MatchesBatchPlan(plan, orders)
    if not plan or plan.status ~= "ready" or #(plan.requirements or {}) > 0
        or not orders or #orders < 2 or not plan.goal or plan.goal.intent ~= "additional"
        or plan.goal.demandId or plan.goal.autoBuyVendor ~= false or Queue.RequiresSeparateCraftPlan(plan) then return false end
    local destination = plan.goal.destination
    if not destination or destination.actorKey ~= FC.state.characterKey or destination.locationKey ~= "bags" then
        return false
    end
    local available, included = {}, {}
    local quantity, rootExecutions = 0, 0
    for index, job in ipairs(orders) do
        if included[job] or not batchable(job)
            or job.rootRecipeId ~= plan.rootRecipeId or job.rootItemID ~= plan.rootItemID then return false end
        for earlier = 1, index - 1 do
            if not Queue.CanGroup(job, orders[earlier]) then return false end
        end
        included[job] = true
        quantity = quantity + Queue.OutstandingOutput(job)
        for _, task in ipairs(job.tasks) do
            local key = recipeAssignment(task)
            if not key then return false end
            local remaining = task.remainingExecutions or task.executions - (task.completedExecutions or 0)
            available[key] = (available[key] or 0) + remaining
            if task.recipeId == job.rootRecipeId then rootExecutions = rootExecutions + remaining end
        end
    end
    if not plan.summary or plan.summary.requested ~= quantity then return false end
    local plannedRoot = 0
    for _, task in ipairs(plan.tasks or {}) do
        local key = recipeAssignment(task)
        if not key or task.executions > (available[key] or 0) then return false end
        available[key] = available[key] - task.executions
        if task.recipeId == plan.rootRecipeId then plannedRoot = plannedRoot + task.executions end
    end
    return plannedRoot > 0 and plannedRoot == rootExecutions
end

function Queue.GetNativeReplanTask(job)
    if FC.target ~= "forever" or not job or Queue.GetJob(job.id) ~= job or job.status ~= "uncertain"
        or job.outputKind == "enchant"
        or Queue.IsClearing(job) or job.acquisition or job.invalidatedAfterAction or job.invalidatedActiveTask
        or job.characterKey ~= FC.state.characterKey or tostring(job.build) ~= tostring(FC.state.build) then return end
    local goal = job.goal
    local destination = goal and goal.destination
    if not goal or goal.intent ~= "additional" or goal.demandId or not destination
        or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags" then return end
    -- Historical settled purchases stay on the archived job. No unfinished
    -- acquisition or incoming delivery can move to a bags-only replacement.
    for _, requirement in ipairs(job.requirements or {}) do
        if requirement.remaining ~= 0 or (requirement.auctionAwaiting or 0) ~= 0 then return end
    end

    local failed, root
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "uncertain" then
            if failed then return end
            failed = task
        elseif task.status == "in_flight" then return
        elseif task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then
            if root or task.status ~= "pending" or (task.completedExecutions or 0) ~= 0 then return end
            root = task
        end
    end
    local evidence = failed and failed.evidence
    if evidence and evidence.deliveryLeadJobID then return end
    -- Keep prior native handoff and direct Process evidence usable after upgrading.
    local version = evidence and evidence.addonVersion
    local legacyNativeEvidence = evidence and (
        version == "0.2.44-dev" and evidence.dispatch == nil
        or (version == "0.2.45-dev" or version == "0.2.46-dev" or version == "0.2.47-dev"
            or version == "0.2.48-dev" or version == "0.2.49-dev" or version == "0.2.50-dev"
            or version == "0.2.51-dev" or version == "0.2.52-dev" or version == "0.2.53-dev"
            or version == "0.2.54-dev" or version == "0.2.55-dev" or version == "0.2.56-dev"
            or version == "0.2.57-dev" or version == "0.2.58-dev" or version == "0.2.59-dev"
            or version == "0.2.60-dev" or version == "0.2.61-dev" or version == "0.2.62-dev"
            or version == "0.2.63-dev" or version == "0.2.64-dev" or version == "0.2.65-dev"
            or version == "0.2.66-dev" or version == "0.2.67-dev" or version == "0.2.68-dev"
            or version == "0.2.69-dev" or version == "0.2.70-dev" or version == "0.2.71-dev"
            or version == "0.2.72-dev" or version == "0.2.73-dev" or version == "0.2.74-dev"
            or version == "0.2.75-dev" or version == "0.2.76-dev" or version == "0.2.77-dev"
            or version == "0.2.78-dev" or version == "0.2.79-dev" or version == "0.2.80-dev"
            or version == "0.2.81-dev" or version == "0.2.82-dev" or version == "0.2.83-dev" or version == "0.2.84-dev"
            or version == "0.2.85-dev" or version == "0.2.86-dev" or version == "0.2.87-dev"
            or version == "0.2.88-dev" or version == "0.2.89-dev" or version == "0.2.90-dev"
            or version == "0.2.91-dev" or version == "0.2.92-dev" or version == "0.2.180-dev"
            or version == "0.2.181-dev" or version == "0.2.182-dev" or version == "0.2.183-dev" or version == "0.2.184-dev"
            or version == "0.2.185-dev" or version == "0.2.186-dev" or version == "0.2.187-dev"
            or version == "0.2.188-dev" or version == "0.2.189-dev"
            or version == "0.2.190-dev" or version == "0.2.191-dev" or version == "0.2.192-dev"
            or version == "0.2.199-dev" or version == "0.2.200-dev" or version == "0.2.201-dev"
            or version == "0.2.202-dev" or version == "0.2.203-dev" or version == "0.2.204-dev"
            or version == "0.2.205-dev" or version == "0.2.206-dev" or version == "0.2.207-dev"
            or version == "0.2.208-dev" or version == "0.2.209-dev" or version == "0.2.210-dev"
            or version == "0.2.211-dev" or version == "0.2.212-dev" or version == "0.2.213-dev"
            or version == "0.2.214-dev" or version == "0.2.215-dev" or version == "0.2.216-dev"
            or version == "0.2.217-dev" or version == "0.2.218-dev" or version == "0.2.219-dev"
            or version == "0.2.220-dev" or version == "0.2.221-dev" or version == "0.2.222-dev"
            or version == "0.2.223-dev" or version == "0.2.224-dev" or version == "0.2.225-dev"
            or version == "0.2.226-dev" or version == "0.2.227-dev" or version == "0.2.228-dev"
            or version == "0.2.229-dev" or version == "0.2.230-dev" or version == "0.2.231-dev"
            or version == "0.2.232-dev" or version == "0.2.233-dev" or version == "0.2.234-dev"
            or version == "0.2.235-dev" or version == "0.2.236-dev" or version == "0.2.237-dev"
            or version == "0.2.238-dev" or version == "0.2.239-dev" or version == "0.2.240-dev"
            or version == "0.2.241-dev" or version == "0.2.242-dev" or version == "0.2.243-dev"
            or version == "0.2.244-dev" or version == "0.2.245-dev" or version == "0.2.246-dev"
            or version == "0.2.247-dev")
        and (evidence.dispatch == nil or evidence.dispatch == "process"))
    if not root or not evidence or failed.outputItemID == job.rootItemID
        or not FC.version or (tostring(evidence.addonVersion) ~= tostring(FC.version) and not legacyNativeEvidence)
        or not FC.state.clientBuild or tostring(evidence.clientBuild) ~= tostring(FC.state.clientBuild)
        or evidence.recipeId ~= failed.recipeId or evidence.professionId ~= failed.professionId
        or type(evidence.batch) ~= "number" or evidence.batch < 1 or evidence.batch % 1 ~= 0
        or evidence.maxYield ~= failed.yield or type(evidence.beforeOutput) ~= "number" then return end
    if failed.blocker ~= FC.L.execTimedOut and failed.blocker ~= FC.L.execInterrupted
        and failed.blocker ~= FC.L.execUnproved and failed.blocker ~= unprovedBeforeRecovery
        and not (legacyNativeEvidence and failed.blocker == "The native craft stopped. Review any unconfirmed output.")
        and failed.blocker ~= reloadCraftReason then return end
    for _, dependency in ipairs(root.dependencies or {}) do
        if dependency == failed.taskId then return failed, root end
    end
end

local function recoveryMatches(plan, job, task)
    local current, root = Queue.GetNativeReplanTask(job)
    if not current or current ~= task or not plan or plan.status ~= "ready" or #(plan.requirements or {}) ~= 0
        or plan.rootRecipeId ~= job.rootRecipeId or plan.rootItemID ~= job.rootItemID
        or not plan.summary or plan.summary.requested ~= Queue.OutstandingOutput(job) then return false end
    local goal = plan.goal
    local destination = goal and goal.destination
    if not goal or goal.intent ~= "additional" or goal.demandId or goal.autoBuyVendor ~= false
        or not destination or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags" then
        return false
    end
    for _, replacement in ipairs(plan.tasks or {}) do
        if replacement.recipeId == root.recipeId and replacement.outputItemID == root.outputItemID
            and replacement.yield == root.yield and replacement.professionId == root.professionId
            and exactRecipeIdentity(replacement) == exactRecipeIdentity(root)
            and replacement.executions == root.remainingExecutions then return true end
    end
    return false
end

local function validEnchantPlan(plan)
    local effect
    for _, task in ipairs(plan.tasks or {}) do
        if task.kind == "enchant" then
            if effect then return false end
            effect = task
        end
    end
    if plan.outputKind ~= "enchant" then return not effect end
    return effect and effect.outputKind == "enchant" and effect.outputItemID == nil and plan.rootItemID == nil
        and plan.rootRecipeId ~= nil and effect.recipeId == plan.rootRecipeId and effect.yield == 1
        and type(effect.inputs) == "table" and type(effect.allocations) == "table" and type(plan.allocations) == "table"
        and plan.goal and plan.goal.outputKind == "enchant" and plan.goal.intent == "additional"
        and not plan.goal.demandId and not plan.goal.outputDisposition
        and plan.summary and wholeCount(effect.executions) and effect.executions > 0
        and effect.outputQuantity == effect.executions and plan.summary.requested == effect.executions
end

local function acceptPlan(plan, revalidate, replaces, recovery, batch, details, yieldReview, stockRefresh)
    if not state then return nil, "Queue is not initialized." end
    if not plan or (plan.status ~= "ready" and plan.status ~= "sourcing") then
        return nil, "The selected plan is blocked."
    end
    if not validEnchantPlan(plan) then return nil, "The selected enchant plan is invalid." end
    if retiredShuffleJob(plan) then return nil, "This plan is no longer supported." end
    if batch and not Queue.MatchesBatchPlan(plan, batch) then return nil, FC.L.execMissingMaterials end
    if replaces then
        local canReplace, reason
        if yieldReview then canReplace = yieldReplacementMatches(plan, replaces, yieldReview)
        elseif recovery then canReplace = recoveryMatches(plan, replaces, recovery)
        elseif stockRefresh then
            canReplace = Queue.CanRefreshStock(replaces) and plan.rootRecipeId == replaces.rootRecipeId
                and plan.summary and plan.summary.requested == replaces.goal.quantity and plan.networkSupply ~= nil
        else canReplace, reason = Queue.CanReplace(replaces) end
        if not canReplace or plan.rootItemID ~= replaces.rootItemID
            or plan.rootRecipeId ~= replaces.rootRecipeId
                and (isExactRecipeID(plan.rootRecipeId) or isExactRecipeID(replaces.rootRecipeId))
            or isExactRecipeID(plan.rootRecipeId) and replaces.goal and replaces.goal.outputVariant
                and (not plan.goal or plan.goal.outputVariant ~= replaces.goal.outputVariant)
            or (plan.outputKind == "enchant") ~= (replaces.outputKind == "enchant")
            or plan.outputKind == "enchant" and plan.rootRecipeId ~= replaces.rootRecipeId then
            return nil, reason and FC.L and FC.L[reason]
                or "Review the job and its active operations before revising remaining work."
        end
    end
    local replacementOrderID = replaces and replaces.goal and replaces.goal.networkOrderID
    local orderID = plan.goal and plan.goal.networkOrderID or replacementOrderID
    if replacementOrderID and orderID ~= replacementOrderID then return nil, "The craft request changed." end
    local planSignature = signature(plan, replacementOrderID)
    if not planSignature then return nil, "The selected plan is blocked." end
    for _, job in ipairs(state.jobs) do
        if job ~= replaces and (job.planSignature == planSignature
            or orderID and job.status ~= "replaced" and job.goal and job.goal.networkOrderID == orderID) then
            return nil, "This preview was already accepted. Make a new preview to create another job."
        end
    end
    if revalidate then
        local fresh
        fresh, details = revalidate()
        if signature(fresh, replacementOrderID) ~= planSignature or not validEnchantPlan(fresh)
            or yieldReview and not yieldReplacementMatches(fresh, replaces, yieldReview)
            or recovery and not recoveryMatches(fresh, replaces, recovery)
            or batch and not Queue.MatchesBatchPlan(fresh, batch) then
            return nil, "Recipe, inventory, price or route changed. Preview the revised plan first."
        end
    end
    local tasks = copy(plan.tasks or {})
    if #tasks == 0 and #(plan.requirements or {}) == 0 and #(plan.allocations or {}) == 0 then
        return nil, "There is no outstanding work to queue."
    end
    local id = state.nextId
    local job = {id = id, characterKey = FC.state.characterKey, build = state.build,
        rootRecipeId = plan.rootRecipeId, rootItemID = plan.rootItemID,
        outputKind = plan.outputKind == "enchant" and plan.outputKind or nil,
        planRevision = plan.revision, planSignature = planSignature,
        status = yieldReview and replaces.status == "paused" and "paused" or "queued",
        goal = copy(plan.goal or {}), tree = copy(plan.tree), allocations = copy(plan.allocations),
        networkSupply = copy(plan.networkSupply),
        tasks = tasks, requirements = copy(plan.requirements or {}),
        summary = copy(plan.summary), projection = type(details) == "table" and copy(details.projection) or nil,
        reservations = ownedAllocations(plan.tree, {}),
        producedReservations = {}, createdAt = type(time) == "function" and time() or 0}
    if replaces and replaces.goal and replaces.goal.networkOrderID then
        job.goal.networkOrderID = replaces.goal.networkOrderID
    end
    for _, task in ipairs(job.tasks) do
        task.status = "pending"
        task.remainingExecutions = task.executions
        task.completedExecutions = 0
    end
    for index, requirement in ipairs(job.requirements) do
        requirement.id = index
        requirement.remaining = requirement.quantity
        if requirement.kind == "vendor" then
            requirement.vendorIssuedUnits, requirement.vendorIssuedCopper = 0, 0
        end
        requirement.baseline = FC.InventoryAdapter and FC.InventoryAdapter.Count(requirement.itemID)
    end
    local insertAt = #state.jobs + 1
    if yieldReview or stockRefresh then
        for index, candidate in ipairs(state.jobs) do
            if candidate == replaces then insertAt = index; break end
        end
    end
    if batch then
        -- Preserve queue order and keep the original orders and receipts in the journal.
        for index, candidate in ipairs(state.jobs) do
            if candidate == batch[1] then insertAt = index; break end
        end
        job.replaces = batch[1].id
        for _, member in ipairs(batch) do
            member.status, member.replacement = "replaced", job.id
            member.reservations, member.producedReservations = {}, {}
        end
    end
    local previous
    if stockRefresh then
        previous = {replacement = replaces.replacement, reservations = replaces.reservations,
            producedReservations = replaces.producedReservations}
        job.replaces = replaces.id
        replaces.status, replaces.replacement = "replaced", id
        replaces.reservations, replaces.producedReservations = {}, {}
    end
    table.insert(state.jobs, insertAt, job)
    if job.networkSupply then
        jobLookup, jobListsCache = nil, nil
        local orders = FC.NetworkOrders
        local committed, reason
        if orders and orders.CommitJobSupply then
            committed, reason = orders.CommitJobSupply(job, stockRefresh and replaces or nil)
        end
        if not committed then
            table.remove(state.jobs, insertAt)
            if previous then
                replaces.status, replaces.replacement = "queued", previous.replacement
                replaces.reservations, replaces.producedReservations = previous.reservations, previous.producedReservations
            end
            jobLookup, jobListsCache = nil, nil
            return nil, reason and FC.L.network and FC.L.network.errors[reason] or FC.L.networkSupplyChanged
        end
    end
    state.nextId = id + 1
    if replaces and not stockRefresh then
        if yieldReview then
            local quantity, casts, variant = Queue.GetRootObservedOutput(replaces)
            if quantity and variant == job.goal.outputVariant then
                job.reviewedRootObservation = {quantity = quantity, casts = casts, variantKey = variant,
                    jobID = job.id, ownerKey = job.characterKey, build = job.build,
                    recipeId = job.rootRecipeId, itemID = job.rootItemID}
            end
        end
        job.replaces = replaces.id
        replaces.status, replaces.replacement = "replaced", job.id
        replaces.reservations, replaces.producedReservations = {}, {}
    end
    settle(job)
    changed(true)
    return job
end

function Queue.Accept(plan, revalidate, replaces)
    if type(revalidate) ~= "function" then return nil, "A fresh plan check is required." end
    return acceptPlan(plan, revalidate, replaces)
end

function Queue.AcceptCurrent(preview, replaces, stockRefresh)
    if not state then return nil, "Queue is not initialized." end
    local journal, revision, actor = state, Queue.GetRevision(), FC.state.characterKey
    local plan, details = preview()
    -- Observation callbacks can update reservations or replace the queue.
    if state ~= journal or actor ~= FC.state.characterKey then return nil, FC.L.offerChanged end
    if revision ~= Queue.GetRevision() then
        revision = Queue.GetRevision()
        plan, details = preview()
        if state ~= journal or actor ~= FC.state.characterKey or revision ~= Queue.GetRevision() then
            return nil, FC.L.offerChanged
        end
    end
    if not plan then return nil, details end
    if plan.status == "blocked" then return nil, plan.blocker end
    local job, reason = acceptPlan(plan, nil, replaces, nil, nil, details, nil, stockRefresh)
    return job, reason, details
end

function Queue.AcceptNativeReplan(plan, revalidate, job, task)
    if not job or not task then return end
    if type(revalidate) ~= "function" then return nil, "A fresh plan check is required." end
    return acceptPlan(plan, revalidate, job, task)
end

function Queue.AcceptYieldReplacement(plan, revalidate, job, review)
    if not (job and review and review.request and type(revalidate) == "function") then return end
    local replacement, reason = acceptPlan(plan, revalidate, job, nil, nil, nil, review)
    if replacement and replacement.goal.networkOrderID then
        FC.NetworkOrders.QueueCraft(replacement.goal.networkOrderID)
    end
    return replacement, reason
end

function Queue.AcceptBatch(plan, revalidate, orders)
    if not orders then return end
    if type(revalidate) ~= "function" then return nil, "A fresh plan check is required." end
    return acceptPlan(plan, revalidate, nil, nil, orders)
end

local function taskMap(job)
    local map = {}
    for _, task in ipairs(job.tasks or {}) do map[task.taskId] = task end
    return map
end

function Queue.AreJobInputsCarried(job, countItem)
    if not job or job.status ~= "queued" or job.acquisition or Queue.IsClearing(job) then return false end
    for _, requirement in ipairs(job.requirements or {}) do
        if Queue.AcquisitionRemaining(job, requirement) > 0 or (requirement.auctionAwaiting or 0) > 0 then return false end
    end

    local byID, pending, future = taskMap(job), {}, {}
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "pending" then
            local remaining = task.remainingExecutions or task.executions
            if type(remaining) ~= "number" or type(task.executions) ~= "number" or remaining < 1
                or remaining > task.executions or remaining % 1 ~= 0 or type(task.yield) ~= "number"
                or task.yield < 1 or task.yield % 1 ~= 0 then return false end
            pending[task], future[task.taskId] = remaining, remaining * task.yield
        elseif task.status ~= "complete" then
            return false
        end
    end

    local needed = {}
    for _, task in ipairs(job.tasks or {}) do
        if pending[task] then
            local inputs = {}
            for _, input in ipairs(task.inputs or {}) do
                local itemID = tonumber(input.itemID)
                local perCraft = type(input.quantity) == "number" and input.quantity / task.executions
                if not itemID or itemID <= 0 or itemID % 1 ~= 0 or not perCraft or perCraft < 1
                    or perCraft % 1 ~= 0 then return false end
                inputs[itemID] = (inputs[itemID] or 0) + perCraft * pending[task]
            end
            local promised = {}
            for _, allocation in ipairs(task.allocations or {}) do
                if allocation.producerTaskId then
                    local producer = byID[allocation.producerTaskId]
                    if not producer or tonumber(producer.outputItemID) ~= tonumber(allocation.itemID)
                        or type(allocation.quantity) ~= "number" or allocation.quantity < 1
                        or allocation.quantity % 1 ~= 0 then return false end
                    promised[producer] = (promised[producer] or 0) + allocation.quantity
                end
            end
            for _, id in ipairs(task.dependencies or {}) do
                local producer = byID[id]
                if not producer or producer == task then return false end
                if pending[producer] then
                    local itemID = tonumber(producer.outputItemID)
                    local quantity = inputs[itemID] or 0
                    local assigned = task.allocations and (promised[producer] or 0) or quantity
                    local made = math.min(assigned, quantity, future[id])
                    if made > 0 then
                        inputs[itemID], future[id] = quantity - made, future[id] - made
                    end
                end
            end
            for itemID, quantity in pairs(inputs) do needed[itemID] = (needed[itemID] or 0) + quantity end
        end
    end
    local reserved = Queue.Reserved(job)
    for itemID, quantity in pairs(needed) do
        if quantity > 0 then
            local carried = countItem(itemID)
            if (issecretvalue and issecretvalue(carried)) or type(carried) ~= "number"
                or carried < quantity + (reserved[tostring(itemID)] or 0) then return false end
        end
    end
    return true
end

local function acquiredAllocations(task)
    local totals = {}
    for _, allocation in ipairs(task.allocations or {}) do
        if allocation.requirementId then addCount(totals, allocation.requirementId, allocation.quantity) end
    end
    return totals
end

local function inputUnits(task, itemID)
    local total = 0
    local key = tostring(itemID)
    for _, input in ipairs(task.inputs) do
        if tostring(input.itemID) == key then total = total + input.quantity end
    end
    return total
end

local function hasAcquiredInputs(job, task)
    local planned = acquiredAllocations(task)
    if not next(planned) then return true end
    local open, needed, items = {}, {}, {}
    for _, requirement in ipairs(job.requirements or {}) do
        local id = requirement.requirementId
        if planned[id] then
            if Queue.AcquisitionRemaining(job, requirement) > 0 then
                open[id], needed[id] = requirement, planned[id]
                items[tostring(requirement.itemID)] = requirement.itemID
            end
            planned[id] = nil
        end
    end
    if next(planned) then return false end
    if not next(open) then return true end
    if not job.allocations or not task.inputs or not task.executions or task.executions < 1 then return false end

    -- A receipt covers this task's lifetime allocation and any share already
    -- used by siblings. For a partial sibling batch, charge up to its confirmed
    -- consumption of that ingredient because the physical units are fungible.
    for _, sibling in ipairs(job.tasks or {}) do
        local completed = sibling.completedExecutions or 0
        if sibling ~= task and completed > 0 then
            if not sibling.allocations or not sibling.inputs or not sibling.executions
                or sibling.executions < completed then return false end
            local used = acquiredAllocations(sibling)
            for id, requirement in pairs(open) do
                if used[id] then
                    local consumed = inputUnits(sibling, requirement.itemID) / sibling.executions * completed
                    needed[id] = needed[id] + math.min(used[id], consumed)
                end
            end
        end
    end
    for id, requirement in pairs(open) do
        local credited = requirement.quantity - (requirement.remaining or requirement.quantity)
        if credited < needed[id] then return false end
    end

    local remaining = task.remainingExecutions or task.executions
    for key, itemID in pairs(items) do
        local neededUnits = inputUnits(task, itemID) / task.executions * remaining
        local reserved = (job.reservations[key] or 0) + (job.producedReservations[key] or 0)
        if neededUnits <= 0 or reserved < neededUnits then return false end
    end
    return true
end

local function currentStandaloneTask(job, task)
    local id = task.taskId
    if type(id) ~= "string" then return taskMap(job)[id] == task end
    local current
    for _, candidate in ipairs(job.tasks or {}) do
        local candidateID = candidate.taskId
        if candidateID == id then
            current = candidate
        elseif type(candidateID) ~= "string" then
            return taskMap(job)[id] == task
        end
    end
    return current == task
end

local function dependenciesComplete(job, task)
    local dependencies = task.dependencies
    if not dependencies or type(dependencies) == "table" and getmetatable(dependencies) == nil
        and dependencies[1] == nil then return currentStandaloneTask(job, task) end
    local byId = taskMap(job)
    if byId[task.taskId] ~= task then return false end
    for _, dependency in ipairs(dependencies) do
        if not byId[dependency] or byId[dependency].status ~= "complete" then return false end
    end
    return true
end

local noDependencyShortfalls = {}

local function dependencyShortfalls(job, task)
    local dependencies = task.dependencies
    if not dependencies or type(dependencies) == "table" and getmetatable(dependencies) == nil
        and dependencies[1] == nil then
        if currentStandaloneTask(job, task) then return noDependencyShortfalls, false end
        return
    end
    local byId, shortfalls, pending = taskMap(job), {}, false
    if byId[task.taskId] ~= task then return end
    for _, dependency in ipairs(dependencies) do
        local producer = byId[dependency]
        if not producer then return end
        if producer.status ~= "complete" then
            if producer == task or producer.status ~= "pending" or producer.kind or task.kind
                or not Queue.CanCraftWithAcquisition(job) or job.goal and job.goal.networkOrderID or not job.allocations
                or not task.inputs or not producer.outputItemID or producer.fulfilledFromCarried
                or producer.outputKind and producer.outputKind ~= "item"
                or producer.actorKey and producer.actorKey ~= job.characterKey
                or not wholeCount(producer.yield) or producer.yield < 1 then return end
            -- Older fixed-yield tasks may omit the redundant maximum.
            local evidence = producer.evidence
            if producer.unboundedBonus or producer.yieldMax and producer.yieldMax ~= producer.yield
                or evidence and (evidence.uncappedYield or evidence.maxYield and evidence.maxYield ~= producer.yield)
                then return end
            local itemID, assigned = producer.outputItemID, 0
            for _, allocation in ipairs(task.allocations or {}) do
                if allocation.producerTaskId == dependency and allocation.kind == "production"
                    and not allocation.stochasticConsumer and not allocation.requirementId
                    and (not allocation.actorKey or allocation.actorKey == job.characterKey)
                    and tostring(allocation.itemID) == tostring(itemID)
                    and wholeCount(allocation.quantity) then assigned = assigned + allocation.quantity end
            end
            if assigned < 1 or assigned > inputUnits(task, itemID) then return end
            local completed = producer.completedExecutions or 0
            if not wholeCount(completed) or not wholeCount(producer.executions)
                or completed >= producer.executions then return end
            addCount(shortfalls, itemID, math.max(0, assigned - completed * producer.yield))
            pending = true
        end
    end
    return shortfalls, pending
end

function Queue.IsFinalCraftReady(job, task)
    if not job or not task or task.kind == "enchant" or not Queue.CanCraftWithAcquisition(job) or task.status ~= "pending"
        or task.recipeId ~= job.rootRecipeId or task.outputItemID ~= job.rootItemID then return false end
    for _, candidate in ipairs(job.tasks or {}) do
        if candidate ~= task and candidate.status ~= "complete" then return false end
    end
    return dependenciesComplete(job, task)
end

local function dependsOn(task, source)
    for _, dependency in ipairs(task.dependencies or {}) do
        if dependency == source.taskId then return true end
    end
end

local function completedProducer(job, producer)
    local evidence = producer and producer.evidence
    return producer and producer.status == "complete" and producer.outputKind == "item" and not producer.kind
        and (not producer.actorKey or producer.actorKey == job.characterKey)
        and not producer.fulfilledFromCarried
        and wholeCount(producer.executions) and producer.executions > 0
        and producer.completedExecutions == producer.executions
        and evidence and evidence.sawCraftEvent == true and evidence.recipeId == producer.recipeId
        and wholeCount(evidence.beforeOutput) and wholeCount(evidence.afterOutput)
        and evidence.afterOutput > evidence.beforeOutput
end

local function producedInputsCarried(job, selected, produced)
    if not next(produced) then return true end
    local inventory = FC.InventoryAdapter
    if not inventory or not inventory.GetStatus or not inventory.Count then return end
    -- During reconciliation the selected cast may have already consumed its
    -- inputs. Live bags are checked again after the queue records consumption.
    local checkCarried = selected.status ~= "in_flight"
    local status = checkCarried and inventory.GetStatus()
    if checkCarried and not (status and status.reliable == true) then return end
    for key, source in pairs(produced) do
        local outstanding = 0
        for _, task in ipairs(job.tasks) do
            local allocated = source.claims[task.taskId] or 0
            if not task.inputs or inputUnits(task, source.itemID) ~= allocated then return end
            if allocated > 0 then
                local total, completed = task.executions, task.completedExecutions or 0
                if task.status ~= "pending" and task.status ~= "complete" and task ~= selected
                    or not wholeCount(total) or total < 1 or not wholeCount(completed)
                    or completed > total or allocated % total ~= 0 then return end
                local matched = 0
                for _, allocation in ipairs(task.allocations or {}) do
                    if allocation.itemID == source.itemID then
                        if allocation.kind ~= "production" or allocation.producerTaskId ~= source.producer.taskId
                            or not wholeCount(allocation.quantity) then return end
                        matched = matched + allocation.quantity
                    end
                end
                if matched ~= allocated then return end
                outstanding = outstanding + allocated / total * (total - completed)
            end
        end
        local held = job.producedReservations[key] or 0
        if held < outstanding or (job.reservations[key] or 0) > 0 then return end
        if checkCarried then
            local count = inventory.Count(source.itemID)
            if (issecretvalue and issecretvalue(count)) or not wholeCount(count)
                or Queue.AvailableCount(source.itemID, count, job) < held then return end
        end
    end
    return true
end

local function attemptedYield(task)
    local evidence = task.evidence
    if evidence and evidence.recipeId == task.recipeId then return evidence end
end

local function consumedLocalProduction(job, producer, tasks, claims, mixedSources)
    local consumed = 0
    for consumerID, quantity in pairs(claims) do
        local consumer = tasks[consumerID]
        local completed = consumer.completedExecutions or 0
        if completed ~= 0 then
            local casts = consumer.executions
            if mixedSources or (job.reservations[tostring(producer.outputItemID)] or 0) > 0
                or not wholeCount(completed) or not wholeCount(casts) or completed >= casts
                or quantity % casts ~= 0 or inputUnits(consumer, producer.outputItemID) ~= quantity then return end
            local matched = 0
            for _, allocation in ipairs(consumer.allocations or {}) do
                if allocation.itemID == producer.outputItemID then
                    if allocation.kind ~= "production" or allocation.producerTaskId ~= producer.taskId
                        or allocation.actorKey and allocation.actorKey ~= job.characterKey
                        or not wholeCount(allocation.quantity) then return end
                    matched = matched + allocation.quantity
                end
            end
            if matched ~= quantity then return end
            consumed = consumed + quantity / casts * completed
        end
    end
    return consumed
end

local function adaptivePrerequisite(job, task, forecast)
    if not job or not task or job.characterKey ~= FC.state.characterKey or job.build ~= tostring(FC.state.build) then return end
    local goal = job.goal
    local destination = goal and goal.destination
    if not destination or goal.intent ~= "additional" or goal.demandId or goal.bonusPolicy == "minimum"
        or goal.networkOrderID and goal.bonusPolicy ~= "adaptive"
        or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags"
        or job.acquisition or job.vendorAcquisitions
        or not job.allocations or not task.allocations or task.outputKind ~= "item"
        or task.actorKey and task.actorKey ~= job.characterKey
        or task.kind
        or not wholeCount(task.yield) or task.yield < 1
        or not wholeCount(task.executions) or task.executions < 1 then return end
    local supplyTarget
    if task.outputItemID == job.rootItemID then
        local orders = FC.NetworkOrders
        local target = orders and orders.GetAdaptiveSupplyTarget
        if task.recipeId ~= job.rootRecipeId or (task.fulfilledFromCarried or 0) > 0 or not target then return end
        supplyTarget = target(job)
        if not supplyTarget then return end
    end
    local maximum = task.yieldMax
    local currentMaximum = forecast and forecast.maxYield
    if wholeCount(currentMaximum) and (not wholeCount(maximum) or currentMaximum > maximum) then
        maximum = currentMaximum
    end
    local uncapped = task.unboundedBonus == true or forecast and forecast.uncappedYield == true
        or task.evidence and task.evidence.uncappedYield == true
    if not uncapped and (not wholeCount(maximum) or maximum <= task.yield) then return end
    local tasks = taskMap(job)
    if tasks[task.taskId] ~= task then return end

    local expected, allocated, requirements, sources, produced = {}, {}, {}, {}, {}
    local claims, mixedSources, quantity = {}, false, 0
    for _, input in ipairs(task.inputs or {}) do
        if not wholeCount(input.quantity) or input.quantity < 1 or input.quantity % task.executions ~= 0 then return end
        addCount(expected, input.itemID, input.quantity)
    end
    for _, dependency in ipairs(task.dependencies or {}) do
        local producer = tasks[dependency]
        if producer == task or not completedProducer(job, producer) then return end
        local itemID = producer.outputItemID
        local key = tostring(itemID)
        if not expected[key] or produced[key] then return end
        produced[key] = {producer = producer, itemID = itemID, claims = {}}
    end
    for _, candidate in ipairs(job.tasks) do
        if candidate ~= task then
            local key = tostring(candidate.outputItemID)
            if candidate.outputItemID == task.outputItemID
                or expected[key] and (not produced[key] or produced[key].producer ~= candidate) then return end
        end
    end
    for index, requirement in ipairs(job.requirements or {}) do
        if requirement.requirementId then requirements[requirement.requirementId] = {row = requirement, index = index, total = 0} end
    end
    for _, allocation in ipairs(job.allocations) do
        local requirement = requirements[allocation.requirementId]
        local source = produced[tostring(allocation.itemID)]
        if allocation.itemID == task.outputItemID and allocation.producerTaskId ~= task.taskId then
            mixedSources = true
        end
        if source then
            local consumer = tasks[allocation.consumerTaskId]
            if not consumer or allocation.kind ~= "production" or allocation.goal or allocation.stochasticConsumer
                or allocation.producerTaskId ~= source.producer.taskId or allocation.requirementId
                or allocation.actorKey and allocation.actorKey ~= job.characterKey
                or consumer.actorKey and consumer.actorKey ~= job.characterKey
                or not wholeCount(allocation.quantity) or not dependsOn(consumer, source.producer) then return end
            addCount(source.claims, consumer.taskId, allocation.quantity)
        end
        if requirement then
            if not wholeCount(allocation.quantity) then return end
            requirement.total = requirement.total + allocation.quantity
        end
        if allocation.producerTaskId == task.taskId then
            if allocation.kind ~= "production" or allocation.stochasticConsumer or allocation.itemID ~= task.outputItemID
                or allocation.actorKey and allocation.actorKey ~= job.characterKey
                or not wholeCount(allocation.quantity) or allocation.quantity < 1 then return end
            if supplyTarget then
                if allocation.goal ~= true or allocation.consumerTaskId then return end
            else
                local consumer = tasks[allocation.consumerTaskId]
                if allocation.goal or not consumer or consumer == task or consumer.status ~= "pending"
                    or consumer.actorKey and consumer.actorKey ~= job.characterKey or not dependsOn(consumer, task) then return end
                addCount(claims, consumer.taskId, allocation.quantity)
            end
            quantity = quantity + allocation.quantity
        elseif allocation.consumerTaskId == task.taskId then
            if allocation.actorKey and allocation.actorKey ~= job.characterKey
                or not wholeCount(allocation.quantity) then return end
            if allocation.kind == "owned" then
                if allocation.locationKey ~= "bags" or allocation.requirementId then return end
            elseif allocation.kind == "acquisition" then
                if not requirement or requirement.row.itemID ~= allocation.itemID then return end
            elseif allocation.kind == "production" then
                if not source or not allocation.producerTaskId then return end
            else return end
            local taskAllocation = task.allocations[#sources + 1]
            if not taskAllocation or not sameChoices(taskAllocation, allocation) then return end
            sources[#sources + 1] = {allocation = allocation, taskAllocation = taskAllocation, requirement = requirement,
                produced = source ~= nil}
            addCount(allocated, allocation.itemID, allocation.quantity)
        end
    end
    if not supplyTarget then
        local consumed = consumedLocalProduction(job, task, tasks, claims, mixedSources)
        if not consumed then return end
        quantity = quantity - consumed
    end
    if quantity == 0 or supplyTarget and quantity ~= supplyTarget
        or #sources ~= #task.allocations or not sameChoices(expected, allocated)
        or not producedInputsCarried(job, task, produced) then return end
    for _, source in ipairs(sources) do
        local requirement = source.requirement
        if requirement then
            local row = requirement.row
            local remaining = row.remaining or row.quantity
            if not wholeCount(row.quantity) or not wholeCount(remaining) or remaining > row.quantity
                or requirement.total > row.quantity or (row.auctionAwaiting or 0) > 0 then return end
            if Queue.AcquisitionRemaining(job, row) > 0 then
                local supply = job.networkSupply and job.networkSupply[requirement.index]
                local procurement = FC.Procurement
                if not supply or row.kind ~= "manual" and row.kind ~= "auction"
                    or requirement.total ~= row.quantity - (row.releasedCraftQuantity or 0)
                    or procurement and procurement.HasReceipts and procurement.HasReceipts(job, requirement.index) then return end
            end
            requirement.received = row.quantity - remaining
        end
    end
    return quantity, sources, supplyTarget ~= nil, uncapped, maximum
end

function Queue.IsAdaptivePrerequisite(job, task)
    local forecast = task and task.status == "in_flight" and attemptedYield(task)
    return adaptivePrerequisite(job, task, forecast) ~= nil
end

local function adaptiveSupplyQuantity(job, task, casts)
    local receipt = task.adaptiveSupplyReceipt
    if type(receipt) == "table" and receipt.orderID == job.goal.networkOrderID
        and receipt.casts == casts and wholeCount(receipt.quantity) then return receipt.quantity end
    return 0
end

local function adaptiveExecutionLimit(job, task, remaining, forecast)
    if remaining <= 1 then return remaining end
    local assigned, _, supply, uncapped, maximum = adaptivePrerequisite(job, task, forecast)
    if not assigned then return remaining end
    if uncapped then return 1 end
    local held = supply and adaptiveSupplyQuantity(job, task, task.completedExecutions)
        or job.producedReservations[tostring(task.outputItemID)] or 0
    local shortage = assigned - held
    -- Batch only casts still needed at the best supported yield.
    return math.min(remaining, math.max(1, math.ceil(shortage / maximum)))
end

local function isCarriedRoot(job, task)
    if not job.allocations or task.recipeId ~= job.rootRecipeId or task.outputItemID ~= job.rootItemID then return end
    local goal = job.goal
    local destination = goal and goal.destination
    if not goal or goal.intent ~= "additional" or goal.demandId or not destination
        or destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags" then return end
    for _, allocation in ipairs(job.allocations) do
        if allocation.producerTaskId == task.taskId and not allocation.goal then return end
    end
    return true
end

local function hasChangedTailYield(task, forecast)
    return forecast and (forecast.uncappedYield or forecast.maxYield and forecast.maxYield ~= task.yield)
end

local function carriedFinalInputs(job, task, pendingDependency)
    if not pendingDependency or task.remainingExecutions ~= 1 or job.characterKey ~= FC.state.characterKey
        or job.build ~= tostring(FC.state.build) or job.vendorAcquisitions or job.goal and job.goal.networkOrderID
        or task.kind or task.outputKind ~= "item" or task.outputRangeUnknown or task.unboundedBonus
        or task.yieldMax and task.yieldMax ~= task.yield or isExactRecipeID(task.recipeId)
        or not wholeCount(task.executions) or task.executions < 1
        or not isCarriedRoot(job, task) then return false end

    local tasks, related, unused = taskMap(job), {}, {}
    local function visit(id)
        local prerequisite = tasks[id]
        if not prerequisite or prerequisite == task or related[id] == "visiting" then return false end
        if related[id] then return true end
        related[id] = "visiting"
        for _, dependency in ipairs(prerequisite.dependencies or {}) do
            if not visit(dependency) then return false end
        end
        related[id] = true
        return true
    end
    for _, dependency in ipairs(task.dependencies or {}) do
        if not visit(dependency) then return false end
    end
    for _, prerequisite in ipairs(job.tasks) do
        if prerequisite ~= task and prerequisite.status ~= "complete" then
            if not related[prerequisite.taskId] or prerequisite.status ~= "pending" or prerequisite.kind
                or prerequisite.actorKey and prerequisite.actorKey ~= job.characterKey then return false end
            unused[prerequisite.taskId] = true
        end
    end
    -- Keep paid purchases collectable. An unpaid material may still be needed by another queued step.
    for _, requirement in ipairs(job.requirements or {}) do
        local remaining = Queue.AcquisitionRemaining(job, requirement)
        if remaining > 0 and (requirement.kind ~= "auction" and requirement.kind ~= "manual"
            or (requirement.auctionAwaiting or 0) < remaining) then return false end
    end

    local inventory = FC.InventoryAdapter
    local status = inventory and inventory.GetStatus and inventory.GetStatus()
    if not (status and status.reliable and inventory.Count) then return false end
    local amounts = {}
    for _, input in ipairs(task.inputs or {}) do
        addCount(amounts, input.itemID, input.quantity)
    end
    for itemID, quantity in pairs(amounts) do
        local id = tonumber(itemID)
        local required = quantity / task.executions
        if not id or not wholeCount(required) or required < 1 then return false end
        local carried = inventory.Count(id)
        if issecretvalue and issecretvalue(carried) or not wholeCount(carried)
            or Queue.AvailableCount(id, carried, job) < required then return false end
    end
    return next(amounts) and unused or false
end

function Queue.CraftExecutionLimit(job, task, forecast)
    local remaining = task.remainingExecutions or task.executions
    local shortfalls, pendingDependency = dependencyShortfalls(job, task)
    if not shortfalls then return 0 end
    if not hasChangedTailYield(task, forecast) and carriedFinalInputs(job, task, pendingDependency) then return 1 end
    if not pendingDependency and hasAcquiredInputs(job, task) then
        return adaptiveExecutionLimit(job, task, remaining, forecast)
    end
    local singleCreate = job.goal and job.goal.createOnQueue and #job.tasks == 1 and job.tasks[1] == task
    local final = Queue.IsFinalCraftReady(job, task)
    if not task.inputs or #task.inputs == 0 then return 0 end
    if not (singleCreate or final)
        and (not Queue.CanCraftWithAcquisition(job) or not job.allocations or not task.allocations) then return 0 end

    local materials = {}
    for _, input in ipairs(task.inputs) do addCount(materials, input.itemID, input.quantity) end
    local siblings = {}
    if not (singleCreate or final) then
        -- Keep the planned share for other steps that need the same material.
        -- Only the selected step's carried batch can advance before restock.
        for _, sibling in ipairs(job.tasks) do
            if sibling ~= task and sibling.status ~= "complete" then
                for _, input in ipairs(sibling.inputs or {}) do
                    if materials[tostring(input.itemID)] then
                        local total = sibling.executions
                        if type(total) ~= "number" or total < 1 then return 0 end
                        local left = sibling.remainingExecutions or total
                        addCount(siblings, input.itemID, math.ceil(input.quantity / total * left))
                    end
                end
            end
        end
    end
    for itemID, quantity in pairs(materials) do
        local allocated = (job.reservations[itemID] or 0) + (job.producedReservations[itemID] or 0)
        local free = math.max(0, allocated - (siblings[itemID] or 0))
        local perExecution = quantity / task.executions
        local shortfall = shortfalls[itemID]
        if shortfall then
            local used = (task.completedExecutions or 0) * perExecution
            free = math.min(free, math.max(0, quantity - shortfall - used))
        end
        remaining = math.min(remaining, math.floor(free / perExecution))
    end
    return adaptiveExecutionLimit(job, task, remaining, forecast)
end

function Queue.CanPrepareCraft(job, task)
    return not not (job and task
        and task.kind ~= "enchant"
        and task.status == "pending" and not job.invalidatedAfterAction
        and not Queue.IsClearing(job) and (job.status == "queued" or job.status == "running")
        and Queue.CanCraftWithAcquisition(job)
        and (dependenciesComplete(job, task) or Queue.CraftExecutionLimit(job, task) > 0))
end

function Queue.CanProcess(job, task, batch)
    return Queue.CanPrepareCraft(job, task) and Queue.CraftExecutionLimit(job, task) >= (batch or 1)
end

function Queue.GetDeliveryGroup(job)
    local orders = FC.NetworkOrders
    local id = job and job.goal and job.goal.networkOrderID
    if id and orders and orders.GetPendingCraftGroup then return orders.GetPendingCraftGroup(id) end
end

local function isFinalCraft(job, task)
    return task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
end

local function deliveryStageProcessable(job, task)
    local casts = Queue.IsAdaptivePrerequisite(job, task) and 1 or task.remainingExecutions
    return job.status == "queued" and Queue.CanProcess(job, task, casts)
end

function Queue.CanStartDeliveryStage(job, task)
    local group = Queue.GetDeliveryGroup(job)
    if not group or #group < 2 then return true end
    if not deliveryStageProcessable(job, task) then return false end
    local final = isFinalCraft(job, task)
    for _, share in ipairs(group) do
        if share.id ~= job.goal.networkOrderID then
            local peer = share.sourceQueueID and Queue.GetJob(share.sourceQueueID)
            if not peer or not peer.goal or peer.goal.networkOrderID ~= share.id then return false end
            for _, candidate in ipairs(peer.tasks or {}) do
                if candidate.status ~= "complete" and (final and isFinalCraft(peer, candidate)
                    or not final and Queue.SameCraft(task, candidate))
                    and not deliveryStageProcessable(peer, candidate) then return false end
            end
        end
    end
    return true
end

local function sharesOutput(job, itemID)
    if not itemID then return false end
    for _, task in ipairs(job.tasks or {}) do
        if task.status ~= "complete" and task.outputItemID == itemID then return true end
    end
    return false
end

function Queue.GetBlockingCraft(preferredJob, allowIndependent)
    if not state then return end
    local uncertain
    for _, job in ipairs(Queue.GetOpenJobs()) do
        if isOpen(job) then
            for _, task in ipairs(job.tasks or {}) do
                if task.status == "in_flight" then return task end
                if not uncertain and task.status == "uncertain"
                    and (preferredJob and (job == preferredJob or sharesOutput(preferredJob, task.outputItemID))
                        or not preferredJob and not allowIndependent) then
                    uncertain = task
                end
            end
        end
    end
    return uncertain
end

local function hasUnconfirmedOutput(job, outputs)
    if not outputs then return false end
    for _, task in ipairs(job.tasks or {}) do
        if task.status ~= "complete" and outputs[task.outputItemID] then return true end
    end
    return false
end

local function nextReadyTask(jobs, currentProfessionID, preferredJob, eligible, outputs)
    local fallbackJob, fallbackTask
    for _, job in ipairs(jobs) do
        if (not preferredJob or job == preferredJob) and (job.status == "queued" or job.status == "running")
            and (not outputs or Queue.CanCraftWithAcquisition(job))
            and not hasUnconfirmedOutput(job, outputs) then
            for _, task in ipairs(job.tasks) do
                if Queue.CanProcess(job, task) and Queue.CanStartDeliveryStage(job, task)
                    and (not eligible or eligible(job, task)) then
                    if currentProfessionID and tostring(task.professionId) == tostring(currentProfessionID) then
                        return job, task
                    end
                    if not fallbackTask then fallbackJob, fallbackTask = job, task end
                end
            end
        end
    end
    return fallbackJob, fallbackTask
end

local function firstInterruptedTask(jobs, preferredJob)
    for _, job in ipairs(jobs) do
        if (not preferredJob or job == preferredJob) and isOpen(job) then
            for _, task in ipairs(job.tasks or {}) do
                if task.status == "uncertain" or task.status == "in_flight" then return job, task end
            end
        end
    end
end

function Queue.GetFirstInterruptedTask()
    if state then return firstInterruptedTask(Queue.GetOpenJobs()) end
end

function Queue.NextTask(currentProfessionID, preferredJob, eligible)
    if not state then return end
    local jobs = Queue.GetOpenJobs()
    local job, task = firstInterruptedTask(jobs, preferredJob)
    if job then return job, task end
    return nextReadyTask(jobs, currentProfessionID, preferredJob, eligible)
end

function Queue.NextReadyTask(currentProfessionID, preferredJob, eligible)
    local jobs = Queue.GetOpenJobs()
    local outputs = {}
    for _, job in ipairs(jobs) do
        for _, task in ipairs(job.tasks or {}) do
            if task.status == "in_flight" then return end
            if task.status == "uncertain" and task.outputItemID then
                outputs[task.outputItemID] = true
            end
        end
    end
    return nextReadyTask(jobs, currentProfessionID, preferredJob, eligible, outputs)
end

function Queue.NextReadyDeliveryTask(professionID, preferredJob, eligible)
    local job, task = Queue.NextReadyTask(professionID, preferredJob, eligible)
    if job or not preferredJob then return job, task end
    local peers = {}
    for _, share in ipairs(Queue.GetDeliveryGroup(preferredJob) or {}) do
        if share.sourceQueueID and share.sourceQueueID ~= preferredJob.id then peers[share.sourceQueueID] = true end
    end
    if not next(peers) then return end
    return Queue.NextReadyTask(professionID, nil, function(candidate, nextTask)
        return peers[candidate.id] and (not eligible or eligible(candidate, nextTask))
    end)
end

local function ownsCraft(job, task)
    if not job or not task or job.characterKey ~= FC.state.characterKey or job.build ~= tostring(FC.state.build)
        or Queue.GetJob(job.id) ~= job then return false end
    for _, candidate in ipairs(job.tasks or {}) do
        if candidate == task then return true end
    end
    return false
end

local function deliveryCraftCasts(job, task)
    if job.status ~= "queued" or not job.goal or not job.goal.networkOrderID
        or not ownsCraft(job, task)
        or not job.rootRecipeId or not job.rootItemID or task.kind or task.outputKind ~= "item"
        or not task.outputItemID or not task.recipeId or not wholeCount(task.yield) or task.yield < 1
        or Queue.IsAdaptivePrerequisite(job, task) then return end
    local casts = task.remainingExecutions
    if wholeCount(casts) and casts > 0 and Queue.CanProcess(job, task, casts) then return casts end
end

-- Each delivery keeps the job and reservations it was accepted with.
function Queue.GetDeliveryCraftBatch(job, task)
    if not job or not task or not Queue.CanStartDeliveryStage(job, task) then return end
    local casts = deliveryCraftCasts(job, task)
    if not casts then return end
    local batch = {{job = job, task = task, casts = casts}}
    local included = {[job.goal.networkOrderID] = true}
    for _, candidate in ipairs(Queue.GetOpenJobs()) do
        local orderID = candidate.goal and candidate.goal.networkOrderID
        if orderID and not included[orderID] and candidate.rootRecipeId == job.rootRecipeId
            and candidate.rootItemID == job.rootItemID then
            for _, nextTask in ipairs(candidate.tasks or {}) do
                if Queue.SameCraft(task, nextTask) then
                    local nextCasts = deliveryCraftCasts(candidate, nextTask)
                    if nextCasts and Queue.CanStartDeliveryStage(candidate, nextTask) then
                        batch[#batch + 1] = {job = candidate, task = nextTask, casts = nextCasts}
                        included[orderID] = true
                        break
                    end
                end
            end
        end
    end
    if #batch > 1 then return batch end
end

function Queue.CanProcessDeliveryBatch(batch, nativeBatch)
    local lead = batch and batch[1]
    local current = lead and Queue.GetDeliveryCraftBatch(lead.job, lead.task)
    if not current or #batch < 2 or #current < #batch then return false end
    local total = 0
    for index, member in ipairs(batch) do
        local expected = current[index]
        if member.job ~= expected.job or member.task ~= expected.task or not wholeCount(member.casts)
            or member.casts < 1 or member.casts > expected.casts
            or index < #batch and member.casts ~= expected.casts then
            return false
        end
        total = total + member.casts
    end
    return total == nativeBatch
end

local function sharedPrerequisiteCasts(job, task)
    if not ownsCraft(job, task) or job.status ~= "queued" or not job.goal or job.goal.intent ~= "additional"
        or job.goal.networkOrderID or job.acquisition or job.vendorAcquisitions
        or not job.rootRecipeId or not job.rootItemID or isFinalCraft(job, task)
        or task.kind or task.outputKind ~= "item" or not task.outputItemID or not task.recipeId
        or isExactRecipeID(task.recipeId) or task.outputRangeUnknown or task.unboundedBonus
        or not wholeCount(task.yield) or task.yield < 1 or (task.yieldMax or task.yield) ~= task.yield
        or not Queue.CanPrepareCraft(job, task) then return end
    local casts = Queue.CraftExecutionLimit(job, task)
    if wholeCount(casts) and casts > 0 then return casts end
end

function Queue.GetSharedPrerequisiteBatch(job, task, eligible)
    local casts = sharedPrerequisiteCasts(job, task)
    if not casts or not eligible(job, task) then return end
    local batch = {{job = job, task = task, casts = casts}}
    local differentRoot
    for _, peer in ipairs(Queue.GetOpenJobs()) do
        if peer ~= job then
            for _, candidate in ipairs(peer.tasks or {}) do
                if candidate.status == "pending" and Queue.SameCraft(task, candidate) then
                    local count = sharedPrerequisiteCasts(peer, candidate)
                    if count and eligible(peer, candidate) then
                        batch[#batch + 1] = {job = peer, task = candidate, casts = count}
                        differentRoot = differentRoot or peer.rootRecipeId ~= job.rootRecipeId
                            or peer.rootItemID ~= job.rootItemID
                        break
                    end
                end
            end
        end
    end
    if differentRoot then return batch end
end

function Queue.CanProcessCraftBatch(batch, nativeBatch)
    local lead = batch and batch[1]
    if not lead or #batch < 2 then return false end
    if lead.job.goal and lead.job.goal.networkOrderID then return Queue.CanProcessDeliveryBatch(batch, nativeBatch) end
    local seen, total = {}, 0
    for _, member in ipairs(batch) do
        local casts = sharedPrerequisiteCasts(member.job, member.task)
        if not casts or seen[member.job] or not Queue.SameCraft(lead.task, member.task)
            or not wholeCount(member.casts) or member.casts < 1 or member.casts > casts then return false end
        seen[member.job] = true
        total = total + member.casts
    end
    return total == nativeBatch
end

local function isDeliveryFollower(evidence)
    return evidence and evidence.deliveryLeadJobID and not evidence.deliveryMembers
end

activeDeliveryBatch = function(job, task)
    local evidence = task.evidence
    if not evidence or not evidence.deliveryMembers then return end
    local batch = {}
    local total = 0
    for index, saved in ipairs(evidence.deliveryMembers) do
        local memberJob = Queue.GetJob(saved.jobID)
        local memberTask = memberJob and taskMap(memberJob)[saved.taskID]
        local memberEvidence = memberTask and memberTask.evidence
        if not ownsCraft(memberJob, memberTask) or not memberEvidence or not memberJob.goal
            or memberJob.goal.networkOrderID ~= saved.orderID or memberJob.planRevision ~= saved.planRevision
            or memberTask.status ~= task.status or memberJob.status ~= job.status
            or memberEvidence.deliveryLeadJobID ~= job.id or memberEvidence.deliveryLeadTaskID ~= task.taskId
            or memberEvidence.deliveryShare ~= saved.casts or not wholeCount(saved.casts) or saved.casts < 1
            or not wholeCount(memberTask.remainingExecutions) or memberTask.remainingExecutions < saved.casts
            or not Queue.SameCraft(task, memberTask)
            or index == 1 and (memberJob ~= job or memberTask ~= task)
            or index > 1 and memberEvidence.deliveryMembers then return end
        total = total + saved.casts
        batch[index] = {job = memberJob, task = memberTask, casts = saved.casts}
    end
    if #batch > 1 and total == evidence.batch then return batch end
end

local function repairEssencePair(job, lesser, greater, countItem, reserved)
    if job.rootItemID == lesser or job.rootItemID == greater then return end
    local function inPair(itemID)
        itemID = tonumber(itemID)
        return itemID == lesser or itemID == greater
    end
    for _, requirement in ipairs(job.requirements or {}) do
        if inPair(requirement.itemID) and (Queue.AcquisitionRemaining(job, requirement) > 0
            or (requirement.auctionAwaiting or 0) > 0) then return end
    end
    for _, allocation in ipairs(job.allocations or {}) do
        if inPair(allocation.itemID) and (allocation.goal or allocation.stochasticConsumer) then return end
    end

    local needed, plannedInput, plannedOutput, obsolete = {}, {}, {}, {}
    local consumers = {}
    for _, task in ipairs(job.tasks) do
        if task.status == "pending" then
            if inPair(task.outputItemID) then
                local route = FC.Essences.FromOutput(task.outputItemID)
                if task.kind ~= "essence-conversion" or not route or not task.remainingExecutions then return end
                obsolete[task.taskId] = route
                addCount(plannedInput, route.input, task.remainingExecutions * route.count)
                addCount(plannedOutput, route.output, task.remainingExecutions * route.yield)
            else
                for _, input in ipairs(task.inputs or {}) do
                    if inPair(input.itemID) then
                        local quantity = input.quantity / task.executions * task.remainingExecutions
                        if not wholeCount(quantity) or quantity < 1 then return end
                        consumers[task] = consumers[task] or {}
                        addCount(consumers[task], input.itemID, quantity)
                        addCount(needed, input.itemID, quantity)
                    end
                end
            end
        elseif task.status ~= "complete" then
            return
        end
    end
    if not next(consumers) then return end

    local available, shortage, planFits = {}, {}, true
    local forms = {lesser, greater}
    for _, itemID in ipairs(forms) do
        local carried = countItem(itemID)
        if (issecretvalue and issecretvalue(carried)) or not wholeCount(carried) then return end
        local key = tostring(itemID)
        local demand, use, make = needed[key] or 0, plannedInput[key] or 0, plannedOutput[key] or 0
        available[key] = math.max(0, carried - (reserved[key] or 0))
        shortage[key] = math.max(0, demand - available[key])
        if available[key] < use or available[key] + make < demand + use then planFits = false end
    end
    if planFits then return end

    local conversion, count, produced
    for _, itemID in ipairs(forms) do
        local key = tostring(itemID)
        if shortage[key] > 0 then
            if conversion then return end
            conversion = FC.Essences.FromOutput(itemID)
            if not conversion then return end
            local source = tostring(conversion.input)
            count = math.ceil(shortage[key] / conversion.yield)
            if available[source] < (needed[source] or 0) + count * conversion.count then return end
            produced = shortage[key]
        end
    end

    -- Preserve confirmed executions and procurement receipts on the same job.
    -- Only pending conversions for this pair and their remaining dependencies change.
    for index = #job.tasks, 1, -1 do
        local task = job.tasks[index]
        local route = obsolete[task.taskId]
        if route then
            local done = task.completedExecutions or 0
            if done == 0 then
                table.remove(job.tasks, index)
            else
                task.executions, task.remainingExecutions, task.status = done, 0, "complete"
                task.outputQuantity = done * route.yield
                task.inputs[1].quantity = done * route.count
            end
        end
    end
    local function discardPendingLinks(allocations)
        for index = #(allocations or {}), 1, -1 do
            local allocation = allocations[index]
            if obsolete[allocation.producerTaskId] or obsolete[allocation.consumerTaskId] then
                table.remove(allocations, index)
            end
        end
    end
    discardPendingLinks(job.allocations)
    for _, itemID in ipairs(forms) do
        local key = tostring(itemID)
        job.producedReservations[key] = nil
        local direct = (needed[key] or 0) - shortage[key]
        if conversion and itemID == conversion.input then direct = direct + count * conversion.count end
        job.reservations[key] = direct > 0 and direct or nil
    end

    local taskId, remaining
    if conversion then
        job.essenceStepSequence = (job.essenceStepSequence or 0) + 1
        taskId = "essence-repair:" .. job.essenceStepSequence
        table.insert(job.tasks, 1, {
            taskId = taskId, recipeId = "essence:" .. conversion.output, actorKey = job.characterKey,
            kind = "essence-conversion", outputKind = "item", status = "pending", outputItemID = conversion.output,
            executions = count, remainingExecutions = count, completedExecutions = 0,
            outputQuantity = count * conversion.yield, yield = conversion.yield, yieldMax = conversion.yield,
            inputs = {{itemID = conversion.input, quantity = count * conversion.count}},
            dependencies = {}, allocations = {},
        })
        job.allocations = job.allocations or {}
        remaining = produced
    end
    -- Assign the replacement output to the same consumers in queue order.
    -- Every affected consumer waits for conversion, even if some units are already carried.
    for _, task in ipairs(job.tasks) do
        local demand = consumers[task]
        if demand then
            local dependencies = task.dependencies or {}
            task.dependencies = dependencies
            for index = #dependencies, 1, -1 do
                if obsolete[dependencies[index]] then table.remove(dependencies, index) end
            end
            discardPendingLinks(task.allocations)
            local wanted = conversion and demand[tostring(conversion.output)]
            if wanted then
                dependencies[#dependencies + 1] = taskId
                local quantity = math.min(remaining, wanted)
                if quantity > 0 then
                    local allocation = {itemID = conversion.output, quantity = quantity,
                        producerTaskId = taskId, consumerTaskId = task.taskId}
                    task.allocations = task.allocations or {}
                    task.allocations[#task.allocations + 1] = allocation
                    job.allocations[#job.allocations + 1] = allocation
                    remaining = remaining - quantity
                end
            end
        end
    end
    return true
end

function Queue.RepairCarriedEssences(countItem)
    if not FC.Essences then return end
    local jobs, getPair = Queue.GetOpenJobs(), FC.Essences.GetPair
    local withoutEssencePairs
    -- Task replacements and status changes discard the queue's open-job cache.
    -- Only remember which jobs had no pending pair in that publication.
    if jobListsCache and jobListsCache.open == jobs then
        if jobListsCache.essencePairLookup ~= getPair then
            jobListsCache.essencePairLookup = getPair
            jobListsCache.withoutEssencePairs = {}
        end
        withoutEssencePairs = jobListsCache.withoutEssencePairs
    end
    local modified
    for _, job in ipairs(jobs) do
        if not (withoutEssencePairs and withoutEssencePairs[job])
            and job.characterKey == FC.state.characterKey and job.build == tostring(FC.state.build)
            and job.status == "queued" and job.allocations and not job.acquisition and not Queue.HasIssuedAcquisition(job)
            and not Queue.IsClearing(job) and not job.invalidatedAfterAction then
            local pairsByLesser
            for _, task in ipairs(job.tasks) do
                if task.status == "pending" and task.kind ~= "essence-conversion" then
                    for _, input in ipairs(task.inputs or {}) do
                        local lesser, greater = getPair(input.itemID)
                        if lesser then
                            pairsByLesser = pairsByLesser or {}
                            pairsByLesser[lesser] = greater
                        end
                    end
                end
            end
            if pairsByLesser then
                local reserved = Queue.Reserved(job)
                for lesser, greater in pairs(pairsByLesser) do
                    if repairEssencePair(job, lesser, greater, countItem, reserved) then modified = true end
                end
            elseif withoutEssencePairs then
                withoutEssencePairs[job] = true
            end
        end
    end
    if modified then changed() end
end

local blockedCraftReason38 = "The client blocked the crafting action. Review the queue before retrying."
local blockedCraftMetadata38 = {
    addonVersion = true, clientBuild = true, beforeOutput = true, batch = true, maxYield = true,
    recipeId = true, professionId = true, inventoryRevision = true, sessionGeneration = true,
    sourceCounter = true, startedAt = true, sawCraftEvent = true,
}
local blockedCraftCounts38 = {matchedExecutions = true, reportedOutput = true,
    confirmedByExactCasts = true, exactPlayerCastCount = true}

function Queue.GetRetryableBlockedCraft(job)
    if FC.target ~= "forever" or tonumber(FC.state.clientBuild) ~= 71037 or tostring(FC.state.build) ~= "16001"
        or type(job) ~= "table" or job.status ~= "uncertain" or job.acquisition or Queue.IsClearing(job)
        or job.invalidatedAfterAction or job.invalidatedActiveTask then return end
    local task
    for _, candidate in ipairs(job.tasks or {}) do
        if candidate.status == "uncertain" then
            if task then return end
            task = candidate
        elseif candidate.status == "in_flight" then
            return
        end
    end
    if not task or not ownsCraft(job, task) or not dependenciesComplete(job, task)
        or task.actorKey and task.actorKey ~= job.characterKey or task.outputKind ~= "item"
        or task.blocker ~= blockedCraftReason38 or task.retriedAttempt or isExactRecipeID(task.recipeId)
        or not wholeCount(task.executions) or task.executions < 1 or type(task.inputs) ~= "table" then return end
    local evidence = task.evidence
    if type(evidence) ~= "table" or evidence.addonVersion ~= "0.2.38-dev" or tonumber(evidence.clientBuild) ~= 71037
        or evidence.sawCraftEvent ~= false or evidence.recipeId ~= task.recipeId or evidence.professionId ~= task.professionId
        or not wholeCount(evidence.beforeOutput) or not wholeCount(evidence.batch) or evidence.batch < 1
        or not wholeCount(task.remainingExecutions) or task.remainingExecutions < evidence.batch
        or task.remainingExecutions > task.executions
        or type(evidence.inventoryRevision) ~= "string" or evidence.inventoryRevision == ""
        or evidence.maxYield ~= (task.yieldMax or task.yield) then return end
    for key, value in pairs(evidence) do
        if not blockedCraftMetadata38[key] and (not blockedCraftCounts38[key] or value ~= 0) then return end
    end
    return task
end

function Queue.RetryBlockedCraft(job, task, evidence)
    if not task or Queue.GetRetryableBlockedCraft(job) ~= task or task.evidence ~= evidence then return false end
    task.retriedAttempt = {evidence = task.evidence, blocker = task.blocker}
    task.status, task.evidence, task.blocker = "pending", nil, nil
    job.status = "queued"
    changed()
    return true
end

local function beginCraft(job, task, evidence)
    local completed = task.completedExecutions or 0
    local produced = wholeCount(task.yield) and task.yield > 0 and settledTaskOutput(task, completed)
    if produced then task.confirmedProductionCasts, task.confirmedProduced = completed, produced end
    -- Preserve the last settled batch while the next attempt owns task.evidence.
    local previous = verifiedCraftBatch(task, task.evidence, true)
    if previous and not observedTaskOutput(task, completed) then recordTaskOutput(job, task, previous, 0) end
    if previous and previous.matchedExecutions > 1 then
        task.lastVerifiedCraftBatch = {sawCraftEvent = true, recipeId = previous.recipeId,
            professionId = previous.professionId, batch = previous.batch, matchedExecutions = previous.matchedExecutions,
            exactOutputReceipt = previous.exactOutputReceipt, reportedOutput = previous.reportedOutput,
            beforeOutput = previous.beforeOutput, afterOutput = previous.afterOutput, startedAt = previous.startedAt,
            resultVariantKey = previous.resultVariantKey, outputVariantKey = previous.outputVariantKey,
            qualityID = previous.qualityID, craftingQuality = previous.craftingQuality}
    end
    task.status = "in_flight"
    task.evidence = evidence
    task.evidence.startedAt = type(time) == "function" and time() or 0
    task.evidence.addonVersion, task.evidence.clientBuild = FC.version, FC.state.clientBuild
    task.evidence.sawCraftEvent = false
    task.blocker = nil
    job.status = "running"
end

function Queue.Begin(job, task, evidence)
    if not ownsCraft(job, task) then return false end
    local batch = evidence and evidence.deliveryBatch
    if isExactRecipeID(task.recipeId) then
        local expected = job.goal and job.goal.outputVariant
        if batch or not exactRecipeIdentity(task)
            or not (evidence and validOutputVariant(task.outputItemID, evidence.outputVariantKey))
            or expected and evidence.outputVariantKey ~= expected
            or task.qualityID and (evidence.batch ~= 1 or evidence.qualityID ~= task.qualityID
                or evidence.craftingQuality ~= task.craftingQuality
                or evidence.outputVariantKey ~= task.outputVariantKey) then return false end
    end
    if batch then
        if not Queue.CanProcessCraftBatch(batch, evidence.batch)
            or batch[1].job ~= job or batch[1].task ~= task
            or evidence.uncappedYield or evidence.maxYield ~= (task.yieldMax or task.yield) then return false end
        local leadEvidence = {}
        for key, value in pairs(evidence) do
            if key ~= "deliveryBatch" then leadEvidence[key] = copy(value) end
        end
        local saved = {}
        leadEvidence.deliveryMembers = saved
        local offset = 0
        for index, member in ipairs(batch) do
            saved[index] = {jobID = member.job.id, taskID = member.task.taskId,
                orderID = member.job.goal.networkOrderID, planRevision = member.job.planRevision, casts = member.casts}
            local memberEvidence = index == 1 and leadEvidence or {}
            memberEvidence.deliveryLeadJobID, memberEvidence.deliveryLeadTaskID = job.id, task.taskId
            memberEvidence.deliveryShare, memberEvidence.deliveryOffset = member.casts, offset
            beginCraft(member.job, member.task, memberEvidence)
            offset = offset + member.casts
        end
    else
        if not Queue.CanProcess(job, task, evidence and evidence.batch) then return false end
        local attempt = copy(evidence or {})
        local _, pendingDependency = dependencyShortfalls(job, task)
        attempt.unusedPrerequisites = carriedFinalInputs(job, task, pendingDependency) or nil
        if attempt.unusedPrerequisites and hasChangedTailYield(task, attempt) then
            if Queue.CraftExecutionLimit(job, task, attempt) < (attempt.batch or 1) then return false end
            attempt.unusedPrerequisites = nil
        end
        beginCraft(job, task, attempt)
    end
    changed()
    return true
end

local function resetCraftAttempt(job, task, reason)
    task.status, task.evidence, task.blocker = "pending", nil, reason
    job.status = "queued"
    settleAfterCraft(job, task)
end

function Queue.AbortBeforeSubmission(job, task, evidence, reason)
    if not job or Queue.GetJob(job.id) ~= job or job.status ~= "running"
        or not task or taskMap(job)[task.taskId] ~= task or task.status ~= "in_flight"
        or not evidence or task.evidence ~= evidence or evidence.sawCraftEvent or isDeliveryFollower(evidence) then return false end
    if evidence.deliveryMembers then
        local batch = activeDeliveryBatch(job, task)
        if not batch then return false end
        for _, member in ipairs(batch) do resetCraftAttempt(member.job, member.task, reason) end
    else
        resetCraftAttempt(job, task, reason)
    end
    changed()
    return true
end

-- Execution has already matched the interruption and verified carried stock.
function Queue.ResumeInterrupted(job, task, evidence, reason, variantKey)
    if not ownsCraft(job, task) or job.status ~= "running" or task.status ~= "in_flight"
        or Queue.IsClearing(job) or not Queue.CanCraftWithAcquisition(job)
        or job.invalidatedAfterAction or job.invalidatedActiveTask
        or type(evidence) ~= "table" or task.evidence ~= evidence or evidence.sawCraftEvent ~= false or isDeliveryFollower(evidence)
        or evidence.recipeId ~= task.recipeId or evidence.professionId ~= task.professionId
        or evidence.addonVersion ~= FC.version or not FC.state.clientBuild
        or tostring(evidence.clientBuild) ~= tostring(FC.state.clientBuild)
        or not wholeCount(evidence.batch) or evidence.batch < 1 or not wholeCount(evidence.beforeOutput)
        or not wholeCount(task.remainingExecutions) or task.remainingExecutions < (evidence.deliveryShare or evidence.batch)
        or (evidence.matchedExecutions or 0) ~= 0 or (evidence.reportedOutput or 0) ~= 0
        or evidence.carriedResult or evidence.afterOutput ~= nil or (evidence.exactPlayerCastCount or 0) ~= 0
        or evidence.confirmedByExactCasts or evidence.confirmedByNativeStock
        or not matchesCraftVariant(task, variantKey) then return false end
    local batch = activeDeliveryBatch(job, task)
    if evidence.deliveryMembers and not batch then return false end
    task.interruptedAttempts = task.interruptedAttempts or {}
    task.interruptedAttempts[#task.interruptedAttempts + 1] = {evidence = copy(evidence), reason = reason}
    if batch then
        for _, member in ipairs(batch) do resetCraftAttempt(member.job, member.task) end
    else
        task.status, task.evidence, task.blocker = "pending", nil, nil
        job.status = "queued"
    end
    changed()
    return true
end

function Queue.DiscardUnsubmittedDirectCraft(job)
    if not state or not job.goal or not job.goal.directCraft or job.status ~= "queued"
        or not job.tasks or #job.tasks ~= 1 then return end
    local task = job.tasks[1]
    if task.status ~= "pending" or task.evidence or task.completedExecutions ~= 0 then return end
    for index, candidate in ipairs(state.jobs) do
        if candidate == job then
            table.remove(state.jobs, index)
            changed(true)
            return
        end
    end
end

function Queue.CraftEvent(job, task, count, outputQuantity, exactOutputQuantity, variantKey, craftingQuality)
    if ownsCraft(job, task) and task.status == "in_flight" and task.evidence and not isDeliveryFollower(task.evidence) then
        local evidence = task.evidence
        if isExactRecipeID(task.recipeId) then
            if not matchesCraftVariant(task, variantKey) or not wholeCount(count) or count == 0
                or not wholeCount(outputQuantity) or outputQuantity == 0
                or task.qualityID and craftingQuality ~= task.craftingQuality then return end
            evidence.resultVariantKey = variantKey
            evidence.resultCraftingQuality = craftingQuality
        end
        evidence.sawCraftEvent = true
        if type(count) == "number" and count > 0 then
            evidence.matchedExecutions = math.min(evidence.batch, (evidence.matchedExecutions or 0) + count)
        end
        if type(outputQuantity) == "number" and outputQuantity > 0 then
            evidence.reportedOutput = (evidence.reportedOutput or 0) + outputQuantity
        end
        if wholeCount(exactOutputQuantity) and exactOutputQuantity > 0 and exactOutputQuantity == evidence.reportedOutput then
            evidence.exactOutputReceipt = exactOutputQuantity
        end
        changed()
    end
end

local function matchesCraftStockInputs(task, batch, inputs)
    if not wholeCount(batch) or batch < 1 or not wholeCount(task.executions) or task.executions < 1
        or type(inputs) ~= "table" or not next(inputs) then return end
    local expected = {}
    for _, input in ipairs(task.inputs or {}) do
        local itemID = tonumber(input.itemID)
        local perCraft = (tonumber(input.quantity) or 0) / task.executions
        if not wholeCount(itemID) or itemID < 1 or itemID == task.outputItemID
            or not wholeCount(perCraft) or perCraft < 1 then return end
        expected[itemID] = (expected[itemID] or 0) + perCraft
    end
    for itemID, input in pairs(inputs) do
        if type(input) ~= "table" or not wholeCount(input.perCraft) or input.perCraft < 1
            or expected[itemID] ~= input.perCraft or not wholeCount(input.before)
            or input.before < input.perCraft * batch then return end
        expected[itemID] = nil
    end
    return not next(expected)
end

function Queue.SaveCraftStock(job, task, source, inputs)
    if not ownsCraft(job, task) or task.status ~= "in_flight" or not task.evidence
        or isExactRecipeID(task.recipeId) or type(source) ~= "string" or source == "none" or source == "" then return end
    local evidence = task.evidence
    if not wholeCount(evidence.beforeOutput) or evidence.maxYield ~= task.yield
        or not matchesCraftStockInputs(task, evidence.batch, inputs) then return end
    evidence.carriedStock = {source = source, inputs = copy(inputs), itemID = task.outputItemID,
        characterKey = job.characterKey, build = job.build, taskId = task.taskId, planRevision = job.planRevision}
end

local function consume(job, task, completed)
    if job.acquisition then
        for _, action in ipairs(Queue.Acquisitions(job)) do
            local requirement = job.requirements[action.index]
            if action.kind == "vendor" and action.status == "uncertain" and requirement
                and task.inputs and inputUnits(task, requirement.itemID) > 0 then
                -- Once a craft uses these reagents, the old bag count can no
                -- longer prove this purchase. Retain the review and spend cap.
                requirement.autoBuyBlocked = true
                if action.substitutedAuction then requirement.auctionNeedsReplan = true end
                Queue.RemoveAcquisition(job, action)
                job.lastAcquisition = action
            end
        end
    end
    for _, input in ipairs(task.inputs or {}) do
        local key = tostring(input.itemID)
        local count = input.quantity * completed / task.executions
        local manufactured = math.min(count, job.producedReservations[key] or 0)
        addCount(job.producedReservations, key, -manufactured)
        count = count - manufactured
        local allocated = math.min(count, job.reservations[key] or 0)
        addCount(job.reservations, key, -allocated)
        count = count - allocated
        if not task.allocations then
            -- Older saved jobs captured only the item's sourcing total.
            for _, requirement in ipairs(job.requirements or {}) do
                if count <= 0 then break end
                if tostring(requirement.itemID) == key then
                    local remaining = requirement.remaining or requirement.quantity
                    local used = math.min(remaining, count)
                    requirement.remaining = remaining - used
                    count = count - used
                end
            end
        end
    end
end

local function completeExecutions(job, task, completed)
    consume(job, task, completed)
    task.completedExecutions = (task.completedExecutions or 0) + completed
    task.remainingExecutions = task.executions - task.completedExecutions
    task.blocker = nil
    task.status = task.remainingExecutions == 0 and "complete" or "pending"
end

local function reservedEnchantInputs(job, task)
    if not task or task ~= Queue.GetEnchantTask(job) or not ownsCraft(job, task) or task.status ~= "pending"
        or (job.status ~= "queued" and job.status ~= "paused") or Queue.IsClearing(job)
        or job.invalidatedAfterAction or job.invalidatedActiveTask or not dependenciesComplete(job, task)
        or (task.actorKey and task.actorKey ~= job.characterKey) or task.recipeId ~= job.rootRecipeId
        or task.outputKind ~= "enchant" or task.outputItemID ~= nil or task.yield ~= 1
        or not wholeCount(task.remainingExecutions) or task.remainingExecutions < 1
        or not wholeCount(task.completedExecutions) or not wholeCount(task.executions)
        or task.remainingExecutions + task.completedExecutions ~= task.executions
        or type(task.inputs) ~= "table" then return end

    local materials = {}
    for _, input in ipairs(task.inputs) do
        local itemID = tonumber(input.itemID)
        local perApplication = (tonumber(input.quantity) or 0) / task.executions
        if not wholeCount(itemID) or itemID < 1 or not wholeCount(perApplication) or perApplication < 1 then return end
        addCount(materials, itemID, perApplication)
    end
    for key, quantity in pairs(materials) do
        if (job.reservations[key] or 0) + (job.producedReservations[key] or 0) < quantity then return end
    end
    return materials
end

function Queue.GetReadyEnchant(job, countItem)
    if not job or job.status ~= "queued" or Queue.HasIssuedAcquisition(job) or type(countItem) ~= "function" then return end
    local task = Queue.GetEnchantTask(job)
    local materials = reservedEnchantInputs(job, task)
    if not materials then return end
    local reserved = Queue.Reserved(job)
    for key, quantity in pairs(materials) do
        local count = countItem(tonumber(key))
        if (issecretvalue and issecretvalue(count)) or not wholeCount(count)
            or count - (reserved[key] or 0) < quantity then return end
    end
    return task
end

-- The native observer calls this only after it verifies one application to the selected target.
function Queue.RecordEnchant(job, task, castGUID)
    if (issecretvalue and issecretvalue(castGUID)) or type(castGUID) ~= "string" or castGUID == ""
        or not reservedEnchantInputs(job, task) then return false end
    local casts = task.enchantCasts or {}
    if casts[castGUID] then return false end
    casts[castGUID] = true
    task.enchantCasts = casts
    completeExecutions(job, task, 1)
    settleAfterCraft(job, task)
    changed()
    return true
end

local function reserveRangedPrerequisite(job, task, outputCount, produced, assigned, sources, supplyCredit)
    local item = tostring(task.outputItemID)
    local previous = supplyCredit or job.producedReservations[item] or 0
    local held
    if supplyCredit then
        -- The linked order holds this output. The queue holds only its own inputs.
        local confirmed = math.min(assigned, previous + math.max(0, produced))
        task.adaptiveSupplyReceipt = {orderID = job.goal.networkOrderID, casts = task.completedExecutions,
            quantity = confirmed}
        held = confirmed
    else
        local available = Queue.AvailableCount(task.outputItemID, outputCount, job) - (job.reservations[item] or 0)
        local added = math.max(0, math.min(assigned - previous, available - previous, produced))
        addCount(job.producedReservations, item, added)
        held = previous + added
    end

    local remaining = math.ceil((assigned - held) / task.yield)
    if remaining >= task.remainingExecutions then return end
    local before = task.executions
    local executions = task.completedExecutions + remaining
    local unneeded = {}
    for _, input in ipairs(task.inputs) do
        local used = input.quantity / before * executions
        addCount(unneeded, input.itemID, input.quantity - used)
        input.quantity = used
    end
    local function release(source, limit)
        local allocation, requirement = source.allocation, source.requirement
        local key = tostring(allocation.itemID)
        local quantity = math.min(unneeded[key] or 0, allocation.quantity, limit)
        if quantity == 0 then return end
        local held = quantity
        if requirement then
            local row = requirement.row
            local beforeHeld = math.min(requirement.total, requirement.received)
            requirement.total = requirement.total - quantity
            held = beforeHeld - math.min(requirement.total, requirement.received)
            if row.kind ~= "vendor" and (row.remaining or 0) > 0 then
                row.releasedCraftQuantity = (row.releasedCraftQuantity or 0) + quantity
            end
            if row.consumers then addCount(row.consumers, task.taskId, -quantity) end
            if task.sourcingRequirements then addCount(task.sourcingRequirements, key, -quantity) end
        end
        allocation.quantity = allocation.quantity - quantity
        source.taskAllocation.quantity = allocation.quantity
        addCount(unneeded, key, -quantity)
        if source.produced then
            addCount(job.producedReservations, key, -quantity)
        else
            addCount(job.reservations, key, -held)
        end
    end
    -- Retain received material for the remaining casts before releasing its reservation.
    for _, source in ipairs(sources) do
        local requirement = source.requirement
        if requirement then release(source, math.max(0, requirement.total - requirement.received)) end
    end
    for _, source in ipairs(sources) do
        release(source, source.allocation.quantity)
    end
    task.executions, task.remainingExecutions = executions, remaining
    task.outputQuantity = executions * task.yield
    if remaining == 0 then task.status = "complete" end
end

local function finishCraft(job, task, completed, outputCount)
    local previousCasts = task.completedExecutions or 0
    local previousOutput = task.confirmedProductionCasts == previousCasts and task.confirmedProduced
        or previousCasts == 0 and 0
    completeExecutions(job, task, completed)
    local unusedPrerequisites = task.evidence.unusedPrerequisites
    if task.status == "complete" and unusedPrerequisites then
        for _, prerequisite in ipairs(job.tasks) do
            if unusedPrerequisites[prerequisite.taskId] and prerequisite.status == "pending" then
                prerequisite.skippedExecutions = prerequisite.remainingExecutions
                prerequisite.remainingExecutions, prerequisite.status = 0, "complete"
            end
        end
    end
    task.evidence.afterOutput = outputCount
    local receipt = verifiedCraftBatch(task, task.evidence, true)
    if receipt and receipt.matchedExecutions == completed then recordTaskOutput(job, task, receipt, previousCasts) end
    local produced = settledBatchOutput(task, completed)
    if produced and previousOutput then
        task.confirmedProductionCasts, task.confirmedProduced = task.completedExecutions, previousOutput + produced
    end
    local destination = job.goal and job.goal.destination
    local delivery = job.goal and job.goal.intent == "delivery" and destination
        and (destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags")
    local allocated, forGoal = 0, 0
    local assigned, sources, supply
    local exact = task.evidence.exactOutputReceipt and task.evidence.exactOutputReceipt == task.evidence.reportedOutput
    if exact or job.goal and job.goal.networkOrderID and task.outputItemID == job.rootItemID then
        assigned, sources, supply = adaptivePrerequisite(job, task, attemptedYield(task))
    end
    local credited = assigned and (exact and outputCount - task.evidence.beforeOutput
        or supply and produced and math.min(produced, completed * task.yield))
    if assigned and credited then
        local supplyCredit = supply and adaptiveSupplyQuantity(job, task, previousCasts) or nil
        reserveRangedPrerequisite(job, task, outputCount, credited, assigned, sources, supplyCredit)
    elseif job.allocations then
        for _, allocation in ipairs(job.allocations) do
            if allocation.producerTaskId == task.taskId then
                if allocation.goal then forGoal = forGoal + allocation.quantity
                elseif not allocation.stochasticConsumer then allocated = allocated + allocation.quantity end
            end
        end
        local promised = allocated + (delivery and forGoal or 0)
        local previous = (task.completedExecutions - completed) * task.yield
        local added = math.max(0, math.min(promised, task.completedExecutions * task.yield) - previous)
        if added > 0 and not exact then
            local demand, _, accountSupply = adaptivePrerequisite(job, task, attemptedYield(task))
            if demand and not accountSupply then
                local held = job.producedReservations[tostring(task.outputItemID)] or 0
                added = math.max(0, math.min(added, demand - held))
            end
        end
        if added > 0 then addCount(job.producedReservations, task.outputItemID, added) end
    else
        if task.taskId ~= "t1" then
            addCount(job.producedReservations, task.outputItemID, completed * task.yield)
        end
    end
    job.status = "queued"
    settleAfterCraft(job, task)
end

local function recordCraftCost(job, task, completed, outputCount)
    local costs = Flux and Flux.AcquisitionCosts
    local owner = costs and costs.RecordCraftResult and GetServerTime and costs.GetCurrentOwner()
    local evidence = task.evidence
    local receipt = evidence and evidence.costReceipt
    if not owner or not receipt or receipt.casts ~= completed or not wholeCount(outputCount)
        or not wholeCount(evidence.beforeOutput) or receipt.quantity ~= outputCount - evidence.beforeOutput then return end
    local output = receipt.identity and {identity = receipt.identity, quantity = receipt.quantity}
    costs.RecordCraftResult({id = table.concat({"craft-basis", owner, job.build, job.id, task.taskId,
        task.completedExecutions or 0}, ":"), at = GetServerTime(), confirmed = true, owner = owner,
        inputs = receipt.inputs, output = output, job = job.id})
end

local function finish(job, task, completed, outputCount)
    local evidence = task.evidence
    if isDeliveryFollower(evidence) then return false end
    if evidence.deliveryMembers then
        local batch = activeDeliveryBatch(job, task)
        if not batch or not wholeCount(completed) or completed < 1 or completed > evidence.batch then return false end
        -- The native receipt belongs to the whole batch. The per-order
        -- receipts only claim the output guaranteed by their proved casts.
        evidence.afterOutput = outputCount
        evidence.settledExecutions = completed
        task.deliveryBatchReceipt = evidence
        recordCraftCost(job, task, completed, outputCount)
        local remaining = completed
        for _, member in ipairs(batch) do
            local casts = math.min(member.casts, remaining)
            if casts == 0 then
                resetCraftAttempt(member.job, member.task)
            else
                member.task.evidence = {deliveryBatchCredit = {casts = casts, quantity = casts * task.yield,
                    jobID = job.id, taskID = task.taskId, startedAt = evidence.startedAt}}
                finishCraft(member.job, member.task, casts)
                remaining = remaining - casts
            end
        end
    else
        recordCraftCost(job, task, completed, outputCount)
        finishCraft(job, task, completed, outputCount)
    end
    changed()
    return true
end

local function confirmedCrafts(task, outputCount)
    local evidence = task.evidence
    if not evidence or not evidence.sawCraftEvent or evidence.recipeId and evidence.recipeId ~= task.recipeId then return end
    if not matchesCraftVariant(task, evidence.resultVariantKey) then return end
    if task.qualityID and evidence.resultCraftingQuality ~= task.craftingQuality then return end
    local before, batch, perCraft = evidence.beforeOutput, evidence.batch, task.yield
    if type(before) ~= "number" or type(outputCount) ~= "number" or type(batch) ~= "number"
        or type(perCraft) ~= "number" or perCraft < 1 then return end
    local completed, made = evidence.matchedExecutions or batch, outputCount - before
    if type(completed) ~= "number" or completed < 1 or completed > batch or completed % 1 ~= 0 then return end
    local guaranteed = completed * perCraft
    local reported = evidence.reportedOutput
    if reported then
        if made ~= reported or made < guaranteed or (made > completed * (evidence.maxYield or perCraft)
            and not (evidence.uncappedYield == true and batch == 1)) then return end
    elseif made ~= guaranteed then return end
    return completed
end

local function observedResult(job, task)
    local evidence = task.evidence
    local carried = evidence and evidence.carriedResult
    if type(carried) ~= "table" or carried.characterKey ~= job.characterKey or carried.build ~= job.build
        or carried.executions ~= evidence.matchedExecutions or not matchesCraftVariant(task, carried.variantKey) then return end
    if confirmedCrafts(task, carried.outputCount) ~= carried.executions then return end
    return carried.executions, carried.outputCount
end

function Queue.RecordCraftProgress(job, task, executions, stockProved, variantKey)
    if not ownsCraft(job, task) or job.status ~= "running" or task.status ~= "in_flight" then return end
    local evidence = task.evidence
    if isDeliveryFollower(evidence) or not matchesCraftVariant(task, variantKey) then return end
    local observed = false
    if stockProved and evidence and evidence.carriedStock and wholeCount(executions)
        and executions > (evidence.carriedStock.executions or 0) and executions <= evidence.batch then
        evidence.carriedStock.executions = executions
        observed = true
    end
    if evidence and executions > (evidence.carriedProgress or 0) and executions < evidence.batch then
        -- The cast still owns its allocations until the full batch or a terminal partial result settles.
        evidence.carriedProgress = executions
        observed = true
    end
    if observed then changed() end
end

function Queue.VisibleCompletedExecutions(task)
    local completed = task.completedExecutions or 0
    local evidence = task.evidence
    if evidence and (task.status == "in_flight" or task.status == "uncertain") then
        local attempt = evidence
        if isDeliveryFollower(evidence) then
            local _, leadTask = deliveryLead(evidence)
            attempt = leadTask and leadTask.evidence
        end
        if attempt and matchesCraftVariant(task, attempt.resultVariantKey) then
            local carried = attempt.carriedResult
            local reported = task.status == "in_flight" and attempt.reportedOutput and attempt.matchedExecutions
            local progress = math.max(attempt.carriedProgress or 0, carried and carried.executions or 0, reported or 0)
            if evidence.deliveryShare then
                progress = math.min(evidence.deliveryShare, math.max(0, progress - evidence.deliveryOffset))
            end
            completed = completed + progress
        end
    end
    return math.min(task.executions, completed)
end

function Queue.GetTaskObservedOutput(job, task)
    if not (job and task and canObserveTaskOutput(job, task) and ownsCraft(job, task)) then return end
    local observed = observedTaskOutput(task, task.completedExecutions or 0)
    if observed then return observed.quantity, observed.casts end
    if task.status == "complete" or task.status == "pending" then
        local receipt = verifiedCraftBatch(task, task.evidence, true)
        if receipt then return receipt.exactOutputReceipt, receipt.matchedExecutions end
    end
end

function Queue.GetRootObservedOutput(job)
    local active = FC.state
    if not (active and job and job.rootRecipeId and job.rootItemID and job.characterKey == active.characterKey
        and job.build == tostring(active.build) and Queue.GetJob(job.id) == job) then return end
    local prior = recordedRootObservation(job, job.characterKey, job.build, job.reviewedRootObservation, 1)
    local quantity, casts = prior and prior.quantity or 0, prior and prior.casts or 0
    local variant = job.goal and job.goal.outputVariant
    for _, task in ipairs(job.tasks or {}) do
        if task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
            and (not variant or task.outputVariantKey == variant) then
            local made, completed = Queue.GetTaskObservedOutput(job, task)
            if made then quantity, casts = quantity + made, casts + completed end
        end
    end
    if casts > 0 then return quantity, casts, variant end
end

function Queue.GetLastCraftBatch(job, thisJobOnly)
    local active = FC.state
    if not (active and job and job.outputKind ~= "enchant" and job.rootRecipeId and job.rootItemID
        and job.characterKey == active.characterKey and job.build == tostring(active.build)
        and Queue.GetJob(job.id) == job) then return end

    local exact = isExactRecipeID(job.rootRecipeId)
    local variant = exact and job.goal and job.goal.outputVariant
    local latestQuantity, latestCasts, latestStart, latestVariant
    local function consider(candidate, task, evidence)
        local receipt = verifiedCraftBatch(task, evidence)
        if receipt and (not exact or variant and receipt.resultVariantKey == variant or not variant and candidate == job)
            and (not latestStart or receipt.startedAt > latestStart) then
            latestQuantity, latestCasts, latestStart = receipt.exactOutputReceipt, receipt.matchedExecutions, receipt.startedAt
            latestVariant = receipt.resultVariantKey
        end
    end
    local jobs = thisJobOnly and {job} or Queue.GetJobs()
    for index = #jobs, 1, -1 do
        local candidate = jobs[index]
        if candidate.characterKey == job.characterKey and candidate.build == job.build
            and candidate.rootRecipeId == job.rootRecipeId and candidate.rootItemID == job.rootItemID then
            for _, task in ipairs(candidate.tasks or {}) do
                if task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
                    and (not task.actorKey or task.actorKey == job.characterKey) then
                    if task.status == "complete" or task.status == "pending" then
                        consider(candidate, task, task.evidence)
                    end
                    consider(candidate, task, task.lastVerifiedCraftBatch)
                end
            end
        end
    end
    return latestQuantity, latestCasts, latestVariant
end

function Queue.Reconcile(job, task, currentOutputCount, variantKey)
    if not ownsCraft(job, task) or isDeliveryFollower(task.evidence) then return false end
    if task.status == "uncertain" and job.status == "uncertain" then
        local completed, outputCount = observedResult(job, task)
        return not not (completed and completed == task.evidence.batch and finish(job, task, completed, outputCount))
    end
    if task.status ~= "in_flight" or job.status ~= "running" or not matchesCraftVariant(task, variantKey) then return false end
    local completed = confirmedCrafts(task, currentOutputCount)
    if not completed then return false end
    local evidence = task.evidence
    if completed == evidence.batch then return finish(job, task, completed, currentOutputCount) end

    -- A partial result can settle only when the native batch ends. Retain the
    -- carried observation while this cast still owns the matched result.
    local carried = evidence.carriedResult
    if type(carried) ~= "table" or carried.executions ~= completed or carried.outputCount ~= currentOutputCount then
        evidence.carriedResult = {executions = completed, outputCount = currentOutputCount,
            characterKey = job.characterKey, build = job.build, variantKey = variantKey}
        changed()
    end
    return false
end

-- A final carried order can be verified by matching item-creation messages
-- and consumed reagents even if one of its outputs has already left the bags.
function Queue.ReconcileCreatedOutput(job, task, currentOutputCount, createdOutput, completed)
    if not ownsCraft(job, task) or job.status ~= "running" or task.status ~= "in_flight"
        or isExactRecipeID(task.recipeId) or not wholeCount(currentOutputCount) or not isCarriedRoot(job, task) then return false end
    local evidence = task.evidence
    if not evidence then return false end
    completed = completed or evidence.batch
    if not wholeCount(evidence.batch) or not wholeCount(completed) or completed < 1 or completed > evidence.batch
        or evidence.maxYield ~= task.yield or createdOutput ~= completed * task.yield then return false end
    evidence.sawCraftEvent = true
    evidence.matchedExecutions = completed
    evidence.reportedOutput = createdOutput
    evidence.confirmedByCreatedOutput = completed
    return finish(job, task, completed, currentOutputCount)
end

function Queue.MarkUncertain(job, task, reason)
    if not task or task.status ~= "in_flight" or isDeliveryFollower(task.evidence) then return end
    local batch = activeDeliveryBatch(job, task) or {{job = job, task = task}}
    for _, member in ipairs(batch) do
        member.task.status = "uncertain"
        member.task.blocker = reason or "Craft outcome is uncertain; inspect inventory before retrying."
        member.job.status = "uncertain"
    end
    changed()
end

-- A later absolute bag count cannot prove the output of a stopped batch.
function Queue.ReconcilePartial(job, task, stopped)
    if not ownsCraft(job, task) or isDeliveryFollower(task.evidence) then return false end
    if task.status ~= "uncertain" or job.status ~= "uncertain" then
        if not stopped or task.status ~= "in_flight" or job.status ~= "running" then return false end
    end
    local completed, outputCount = observedResult(job, task)
    return not not (completed and completed < task.evidence.batch and finish(job, task, completed, outputCount))
end

local function uncertainCraftTask(job)
    if not job or job.status ~= "uncertain" or job.acquisition then return end
    local task
    for _, candidate in ipairs(job.tasks or {}) do
        if candidate.status == "in_flight" then return end
        if candidate.status == "uncertain" then
            if task then return end
            task = candidate
        end
    end
    if task and ownsCraft(job, task) and dependenciesComplete(job, task)
        and (not task.actorKey or task.actorKey == job.characterKey) and task.outputKind == "item"
        and wholeCount(task.yield) and task.yield > 0 then return task end
end

local function recoverableCraftBlocker(blocker)
    local locale = FC.L or {}
    return blocker and (blocker == reloadCraftReason or blocker == locale.execTimedOut
        or blocker == locale.execInterrupted or blocker == locale.execUnproved or blocker == unprovedBeforeRecovery)
end

local function savedCraftAttempt(job, task, useWitness)
    if FC.target ~= "forever" or not task or job.invalidatedAfterAction or job.invalidatedActiveTask
        or isExactRecipeID(task.recipeId) or task.yieldMax and task.yieldMax ~= task.yield then return end
    local evidence = task.evidence
    if type(evidence) ~= "table" or isDeliveryFollower(evidence)
        or Queue.IsClearing(job) and not evidence.deliveryMembers
        or evidence.recipeId ~= task.recipeId or evidence.professionId ~= task.professionId
        or not FC.state.clientBuild or tostring(evidence.clientBuild) ~= tostring(FC.state.clientBuild)
        or not wholeCount(evidence.beforeOutput) or evidence.maxYield ~= task.yield
        or not wholeCount(evidence.batch) or evidence.batch < 1 or not wholeCount(task.remainingExecutions)
        or task.remainingExecutions < (evidence.deliveryShare or evidence.batch) or evidence.afterOutput ~= nil then return end
    local locale = FC.L or {}
    local canConfirm = recoverableCraftBlocker(task.blocker)
    if not canConfirm and not (useWitness and task.blocker
        and (task.blocker == locale.execClosed or task.blocker == locale.execProviderChanged)) then
        return
    end
    return evidence, canConfirm
end

local function settleRecovery(job, task, count, output, kind)
    local evidence = task.evidence
    task.recoveredAttempts = task.recoveredAttempts or {}
    task.recoveredAttempts[#task.recoveredAttempts + 1] = {kind = kind, executions = count,
        outputCount = output, blocker = task.blocker, evidence = copy(evidence)}
    return finish(job, task, count, output)
end

local function exactSavedRootResult(job, task, evidence)
    local count = evidence.exactPlayerCastCount
    if not evidence.stockAttributionLost and evidence.sawCraftEvent == true and wholeCount(count)
        and count > 0 and count <= evidence.batch and evidence.matchedExecutions == count
        and evidence.reportedOutput == count * task.yield
        and isCarriedRoot(job, task) then return count end
end

local function reconcileSavedVariant(job, task, source, countVariant)
    if type(countVariant) ~= "function" or type(source) ~= "string" or source == "" or source == "none"
        or not exactRecipeIdentity(task) then return false end
    local evidence, goal = task.evidence, job.goal
    if type(evidence) ~= "table" or evidence.deliveryMembers or isDeliveryFollower(evidence)
        or evidence.stockAttributionLost or evidence.afterOutput ~= nil
        or evidence.recipeId ~= task.recipeId or evidence.professionId ~= task.professionId
        or not FC.state.clientBuild or tostring(evidence.clientBuild) ~= tostring(FC.state.clientBuild)
        or evidence.outputVariantSource ~= source
        or not matchesCraftVariant(task, evidence.resultVariantKey)
        or goal and goal.outputVariant and goal.outputVariant ~= evidence.outputVariantKey then return false end
    if not recoverableCraftBlocker(task.blocker)
        and not (FC.L and FC.L.execClosed and task.blocker == FC.L.execClosed) then return false end
    local casts, receipt = evidence.matchedExecutions, evidence.exactOutputReceipt
    local playerCasts = evidence.exactPlayerCastCount
    if not wholeCount(evidence.beforeOutput) or not wholeCount(evidence.batch) or evidence.batch < 1
        or not wholeCount(evidence.maxYield) or evidence.maxYield < task.yield
        or not wholeCount(task.remainingExecutions) or task.remainingExecutions < evidence.batch
        or not wholeCount(casts) or casts < 1 or casts > evidence.batch
        or playerCasts ~= nil and (not wholeCount(playerCasts) or playerCasts > casts)
        or not wholeCount(receipt) or receipt < 1 or receipt ~= evidence.reportedOutput then return false end
    local output = countVariant(task.outputItemID, evidence.outputVariantKey)
    if not wholeCount(output) or confirmedCrafts(task, output) ~= casts then return false end
    return settleRecovery(job, task, casts, output, "variant")
end

function Queue.ReconcileSavedCraft(job, source, countItem, countVariant)
    local delivery = job and uncertainDeliveryTask(job)
    if delivery and isDeliveryFollower(delivery.evidence) then
        local lead, task = deliveryLead(delivery.evidence)
        if not task then return false end
        if Queue.Reconcile(lead, task) or Queue.ReconcilePartial(lead, task) then return true end
        job = lead
    end
    local task = uncertainCraftTask(job)
    if task and isExactRecipeID(task.recipeId) then return reconcileSavedVariant(job, task, source, countVariant) end
    local evidence, canConfirm = savedCraftAttempt(job, task, true)
    local stock = evidence and evidence.carriedStock
    if type(stock) ~= "table" or stock.characterKey ~= job.characterKey or stock.build ~= job.build
        or stock.taskId ~= task.taskId or stock.planRevision ~= job.planRevision
        or stock.itemID ~= task.outputItemID then return false end
    local witnessed = wholeCount(stock.executions) and stock.executions <= evidence.batch and stock.executions or 0
    local exact = exactSavedRootResult(job, task, evidence)
    -- A profession change can arrive before the intermediate craft's native result.
    -- For that case require the fixed output and every reagent to corroborate the same batch size.
    local closed = task.blocker and task.blocker == (FC.L or {}).execClosed
    local closedRoot = closed and exact
    local closedIntermediate = closed and task.recipeId ~= job.rootRecipeId and task.outputItemID ~= job.rootItemID
        and evidence.dispatch == "process" and evidence.sawCraftEvent == false
        and (evidence.exactPlayerCastCount or 0) == 0 and (evidence.matchedExecutions or 0) == 0
        and not evidence.reportedOutput and not evidence.deliveryMembers and not evidence.uncappedYield
    if (canConfirm or closedRoot or closedIntermediate) and stock.source == source and type(countItem) == "function"
        and not evidence.stockAttributionLost and matchesCraftStockInputs(task, evidence.batch, stock.inputs) then
        local output = countItem(task.outputItemID)
        local made = wholeCount(output) and (output - evidence.beforeOutput) / task.yield
        local castCount = evidence.exactPlayerCastCount
        -- A deterministic final craft still counts after output is auctioned or moved.
        -- Exact saved player casts and the full per-craft reagent receipt must agree.
        local movedOutput = made and wholeCount(castCount) and castCount > 0 and castCount <= evidence.batch
            and made < castCount and (evidence.matchedExecutions or 0) <= castCount and isCarriedRoot(job, task)
        if closedRoot and wholeCount(output) then made = closedRoot
        elseif movedOutput then made = castCount end
        if wholeCount(made) and made > witnessed and made <= evidence.batch
            and (closedIntermediate or castCount == made or confirmedCrafts(task, output) == made) then
            local corroborated = true
            for itemID, input in pairs(stock.inputs) do
                local carried = countItem(itemID)
                if not wholeCount(carried) or input.before - carried ~= input.perCraft * made then
                    corroborated = false
                    break
                end
            end
            if corroborated then return settleRecovery(job, task, made, output, "stock") end
        end
    end
    -- A lower checkpoint would put an already-matched craft back on the queue.
    if witnessed > 0 and (not exact or witnessed >= exact) then
        return settleRecovery(job, task, witnessed, evidence.beforeOutput + witnessed * task.yield, "stock")
    end
    return false
end

function Queue.GetCarriedOutputRecovery(job, outputCount)
    local task = uncertainCraftTask(job)
    local evidence = savedCraftAttempt(job, task)
    if not evidence or evidence.deliveryMembers or not isCarriedRoot(job, task) or not wholeCount(outputCount)
        or (evidence.addonVersion ~= FC.version and evidence.addonVersion ~= "0.2.52-dev"
            and evidence.addonVersion ~= "0.2.53-dev" and evidence.addonVersion ~= "0.2.54-dev"
            and evidence.addonVersion ~= "0.2.55-dev" and evidence.addonVersion ~= "0.2.56-dev"
            and evidence.addonVersion ~= "0.2.57-dev" and evidence.addonVersion ~= "0.2.58-dev"
            and evidence.addonVersion ~= "0.2.59-dev" and evidence.addonVersion ~= "0.2.60-dev"
            and evidence.addonVersion ~= "0.2.61-dev" and evidence.addonVersion ~= "0.2.62-dev"
            and evidence.addonVersion ~= "0.2.63-dev" and evidence.addonVersion ~= "0.2.64-dev"
            and evidence.addonVersion ~= "0.2.65-dev" and evidence.addonVersion ~= "0.2.66-dev"
            and evidence.addonVersion ~= "0.2.67-dev" and evidence.addonVersion ~= "0.2.68-dev"
            and evidence.addonVersion ~= "0.2.69-dev" and evidence.addonVersion ~= "0.2.70-dev"
            and evidence.addonVersion ~= "0.2.71-dev" and evidence.addonVersion ~= "0.2.72-dev"
            and evidence.addonVersion ~= "0.2.73-dev" and evidence.addonVersion ~= "0.2.74-dev"
            and evidence.addonVersion ~= "0.2.75-dev" and evidence.addonVersion ~= "0.2.76-dev"
            and evidence.addonVersion ~= "0.2.77-dev" and evidence.addonVersion ~= "0.2.78-dev"
            and evidence.addonVersion ~= "0.2.79-dev" and evidence.addonVersion ~= "0.2.80-dev"
            and evidence.addonVersion ~= "0.2.81-dev" and evidence.addonVersion ~= "0.2.82-dev"
            and evidence.addonVersion ~= "0.2.83-dev" and evidence.addonVersion ~= "0.2.84-dev"
            and evidence.addonVersion ~= "0.2.85-dev" and evidence.addonVersion ~= "0.2.86-dev"
            and evidence.addonVersion ~= "0.2.87-dev" and evidence.addonVersion ~= "0.2.88-dev"
            and evidence.addonVersion ~= "0.2.89-dev" and evidence.addonVersion ~= "0.2.90-dev"
            and evidence.addonVersion ~= "0.2.91-dev" and evidence.addonVersion ~= "0.2.92-dev"
            and evidence.addonVersion ~= "0.2.180-dev" and evidence.addonVersion ~= "0.2.181-dev"
            and evidence.addonVersion ~= "0.2.182-dev" and evidence.addonVersion ~= "0.2.183-dev"
            and evidence.addonVersion ~= "0.2.184-dev" and evidence.addonVersion ~= "0.2.185-dev"
            and evidence.addonVersion ~= "0.2.186-dev" and evidence.addonVersion ~= "0.2.187-dev"
            and evidence.addonVersion ~= "0.2.188-dev" and evidence.addonVersion ~= "0.2.189-dev"
            and evidence.addonVersion ~= "0.2.190-dev" and evidence.addonVersion ~= "0.2.191-dev"
            and evidence.addonVersion ~= "0.2.192-dev" and evidence.addonVersion ~= "0.2.199-dev"
            and evidence.addonVersion ~= "0.2.200-dev" and evidence.addonVersion ~= "0.2.201-dev"
            and evidence.addonVersion ~= "0.2.202-dev" and evidence.addonVersion ~= "0.2.203-dev"
            and evidence.addonVersion ~= "0.2.204-dev" and evidence.addonVersion ~= "0.2.205-dev"
            and evidence.addonVersion ~= "0.2.206-dev" and evidence.addonVersion ~= "0.2.207-dev"
            and evidence.addonVersion ~= "0.2.208-dev" and evidence.addonVersion ~= "0.2.209-dev"
            and evidence.addonVersion ~= "0.2.210-dev" and evidence.addonVersion ~= "0.2.211-dev"
            and evidence.addonVersion ~= "0.2.212-dev" and evidence.addonVersion ~= "0.2.213-dev"
            and evidence.addonVersion ~= "0.2.214-dev" and evidence.addonVersion ~= "0.2.215-dev"
            and evidence.addonVersion ~= "0.2.216-dev" and evidence.addonVersion ~= "0.2.217-dev"
            and evidence.addonVersion ~= "0.2.218-dev" and evidence.addonVersion ~= "0.2.219-dev"
            and evidence.addonVersion ~= "0.2.220-dev" and evidence.addonVersion ~= "0.2.221-dev"
            and evidence.addonVersion ~= "0.2.222-dev" and evidence.addonVersion ~= "0.2.223-dev"
            and evidence.addonVersion ~= "0.2.224-dev" and evidence.addonVersion ~= "0.2.225-dev"
            and evidence.addonVersion ~= "0.2.226-dev" and evidence.addonVersion ~= "0.2.227-dev"
            and evidence.addonVersion ~= "0.2.228-dev" and evidence.addonVersion ~= "0.2.229-dev"
            and evidence.addonVersion ~= "0.2.230-dev" and evidence.addonVersion ~= "0.2.231-dev"
            and evidence.addonVersion ~= "0.2.232-dev" and evidence.addonVersion ~= "0.2.233-dev"
            and evidence.addonVersion ~= "0.2.234-dev" and evidence.addonVersion ~= "0.2.235-dev"
            and evidence.addonVersion ~= "0.2.236-dev" and evidence.addonVersion ~= "0.2.237-dev"
            and evidence.addonVersion ~= "0.2.238-dev" and evidence.addonVersion ~= "0.2.239-dev"
            and evidence.addonVersion ~= "0.2.240-dev" and evidence.addonVersion ~= "0.2.241-dev"
            and evidence.addonVersion ~= "0.2.242-dev" and evidence.addonVersion ~= "0.2.243-dev"
            and evidence.addonVersion ~= "0.2.244-dev" and evidence.addonVersion ~= "0.2.245-dev"
            and evidence.addonVersion ~= "0.2.246-dev" and evidence.addonVersion ~= "0.2.247-dev")
        or (evidence.dispatch and evidence.dispatch ~= "process") or type(evidence.inventoryRevision) ~= "string"
        or evidence.inventoryRevision == "" then return end
    for _, candidate in ipairs(job.tasks) do
        if candidate ~= task and candidate.status ~= "complete" then return end
    end
    for _, candidate in ipairs(Queue.GetOpenJobs()) do
        if candidate ~= job and candidate.characterKey == job.characterKey and candidate.rootItemID == task.outputItemID
            and candidate.status == "uncertain" then return end
    end
    local otherReserved = Queue.Reserved()[tostring(task.outputItemID)] or 0
    local carriedNew = math.max(0, math.min(outputCount - evidence.beforeOutput, outputCount - otherReserved))
    local outstanding = Queue.OutstandingOutput(job)
    local count = math.min(evidence.batch, math.floor(math.min(carriedNew, outstanding) / task.yield))
    local exact = exactSavedRootResult(job, task, evidence)
    if count > 0 and (not exact or count >= exact) then return task, count end
end

function Queue.FulfillFromCarriedOutput(job, task, evidence, outputCount, executions)
    local current, count = Queue.GetCarriedOutputRecovery(job, outputCount)
    if not current or current ~= task or current.evidence ~= evidence or count ~= executions then return false end
    task.fulfilledFromCarried = (task.fulfilledFromCarried or 0) + count * task.yield
    return settleRecovery(job, task, count, outputCount, "carried")
end

function Queue.GetJob(jobID)
    if jobID == nil then return end
    local jobs = Queue.GetJobs()
    if not state or jobs ~= state.jobs then
        for _, job in ipairs(jobs) do
            if job.id == jobID then return job end
        end
        return
    end
    if not jobLookup then
        jobLookup = {}
        for _, job in ipairs(jobs) do
            if job.id ~= nil and jobLookup[job.id] == nil then jobLookup[job.id] = job end
        end
    end
    return jobLookup[jobID]
end

function Queue.PurchaseRemaining(job, requirement, requirementID)
    local remaining = Queue.AcquisitionRemaining(job, requirement)
    local supply = job.networkSupply and job.networkSupply[requirementID]
    local orders, procurement = FC.NetworkOrders, FC.Procurement
    if not (supply or procurement and procurement.HasReceipts(job, requirementID))
        or not orders or not orders.GetLinkedSupply then return remaining end
    local linked = orders.GetLinkedSupply(job.id, requirementID)
    local pending, spent = 0, 0
    for _, order in ipairs(linked) do
        if supply or order.procurementReceiptID then
            pending = pending + (order.pendingSupplyQuantity or math.max(0, order.quantity - (order.receivedQuantity or 0)))
        end
    end
    if procurement then
        local waiting
        waiting, spent = procurement.Pending(job, requirementID, linked)
        pending = pending + waiting
    end
    return math.max(0, remaining - pending), math.min(remaining, pending), spent
end

local function collectRequirements(job, admit, first)
    local requirements = not first and {}
    for _, candidate in ipairs(Queue.GetOpenJobs()) do
        if (not job or candidate == job) and isOpen(candidate) and candidate.status ~= "invalidated"
            and not Queue.IsClearing(candidate) then
            for index, requirement in ipairs(candidate.requirements or {}) do
                local remaining, quantity
                if not admit or admit(candidate, requirement) then
                    remaining, quantity = Queue.AcquisitionRemaining(candidate, requirement)
                end
                if remaining and remaining > 0 then
                    local uncovered, pending = Queue.PurchaseRemaining(candidate, requirement, index)
                    local supply = candidate.networkSupply and candidate.networkSupply[index]
                    local entry = {
                        job = candidate, requirement = requirement, id = index, quantity = quantity,
                        itemID = requirement.itemID,
                        kind = requirement.kind == "manual" and "auction" or requirement.kind,
                        offerId = requirement.offerId,
                        source = requirement.source,
                        networkSupply = pending and pending > 0 and {itemID = requirement.itemID,
                            quantity = remaining, covered = pending, remaining = uncovered,
                            routes = supply and supply.routes or {}} or nil,
                    }
                    if first then return entry end
                    requirements[#requirements + 1] = entry
                end
            end
        end
    end
    return requirements or nil
end

function Queue.GetRequirements(job, admit)
    return collectRequirements(job, admit)
end

function Queue.GetFirstRequirement(job)
    return collectRequirements(job, nil, true)
end

function Queue.CreditAcquisition(job, index, count, physical, externalReceipt, observedVendorReceipt)
    local requirement = job and isOpen(job) and job.status ~= "invalidated" and job.requirements[index]
    if not requirement or count <= 0 then return 0 end
    local key = tostring(requirement.itemID)
    local unallocated = Queue.AvailableCount(key, physical, job)
        - (job.reservations[key] or 0) - (job.producedReservations[key] or 0)
    local remaining = requirement.remaining or requirement.quantity
    local available = math.max(0, math.min(count, unallocated))
    local needed = requirement.releasedCraftQuantity and Queue.AcquisitionRemaining(job, requirement) or remaining
    local credited = math.min(available, needed)
    local action = not externalReceipt and Queue.GetAcquisition(job, index)
    if action and action.kind == "auction" then action = nil end
    -- A final vendor bundle can contain more units than the unmet allocation.
    -- Confirm the physical receipt independently of the units applied to the job.
    local received = action and action.kind == "vendor" and available or credited
    if action and action.kind == "vendor" and observedVendorReceipt == action then
        received = math.min(count, math.max(0, action.quantity - (action.credited or 0)))
    end
    if received > 0 then
        requirement.remaining = remaining - credited
        if requirement.auctionAwaiting and not externalReceipt then
            requirement.auctionAwaiting = math.max(0, requirement.auctionAwaiting - credited)
        end
        -- A single observed gain may be claimed once, even if two open jobs
        -- requested this item before it arrived and neither holds the output.
        for _, otherJob in ipairs(Queue.GetOpenJobs()) do
            if isOpen(otherJob) then
                for _, other in ipairs(otherJob.requirements or {}) do
                    if tostring(other.itemID) == key then
                        other.baseline = math.min(physical, (other.baseline or physical) + credited)
                    end
                end
            end
        end
        local destination = job.goal and job.goal.destination
        local held = 0
        if job.allocations and requirement.requirementId then
            for _, allocation in ipairs(job.allocations) do
                if not allocation.stochasticConsumer and allocation.requirementId == requirement.requirementId and (not allocation.goal
                    or destination and (destination.actorKey ~= job.characterKey or destination.locationKey ~= "bags")) then
                    held = held + allocation.quantity
                end
            end
        else held = requirement.quantity end
        local previouslyReceived = requirement.quantity - remaining
        local newlyHeld = math.min(credited, math.max(0, held - previouslyReceived))
        if newlyHeld > 0 then addCount(job.reservations, key, newlyHeld) end
        if action then
            action.credited = (action.credited or 0) + received
            if action.credited >= action.quantity then
                action.status, job.lastAcquisition = "confirmed", action
                Queue.RemoveAcquisition(job, action)
            end
        end
        if not settleDeferredInvalidation(job) and not job.acquisition then settle(job) end
        changed()
    end
    return received
end

function Queue.ReviewStockpileCommodityRemainder(job)
    local stockpile = FC.Stockpile
    local terms = stockpile and stockpile.GetCommodityPurchaseTerms and stockpile.GetCommodityPurchaseTerms(job)
    -- Native commodity search always needs finite bounds even when the policy
    -- has no maximum price. The reviewed wallet/budget limit supplies them.
    if not terms or not wholeCount(terms.quantity) or terms.quantity == 0
        or not wholeCount(terms.maxUnitPrice) or terms.maxUnitPrice == 0
        or not wholeCount(terms.maxTotalPrice) or terms.maxTotalPrice == 0 then return end
    local goal, requirement = job.goal, job.requirements[1]
    local priceRevision = stockpile.GetPurchasePriceRevision(goal.finishedPurchase)
    local spent = requirement.auctionSpent or 0
    if priceRevision == nil or not wholeCount(spent) then return end
    local total = spent + terms.maxTotalPrice
    if not wholeCount(total) then return end
    if goal.stockpileQuotePriceRevision ~= priceRevision or not goal.stockpileCommodityReview
        or goal.stockpileCommodityQuoteQuantity ~= terms.quantity or requirement.auctionNeedsReplan
        or requirement.maxUnitPrice ~= terms.maxUnitPrice or requirement.maxTotalPrice ~= total then
        job.planRevision = ("stockpile-quote/%d/%d"):format(job.id, Queue.GetRevision() + 1)
        goal.stockpileQuotePriceRevision, goal.stockpileCommodityReview = priceRevision, true
        goal.stockpileCommodityQuoteQuantity = terms.quantity
        requirement.maxUnitPrice, requirement.maxTotalPrice = terms.maxUnitPrice, total
        requirement.auctionNeedsReplan = nil
        changed(true)
    end
    return terms
end

function Queue.CloseAcquisition(job, action)
    action = action or Queue.GetAcquisition(job)
    if not action or action.status ~= "uncertain" or not Queue.RemoveAcquisition(job, action) then return false end
    job.lastAcquisition = action
    if not settleDeferredInvalidation(job) and not job.acquisition then settle(job) end
    changed()
    return true
end

local function outstandingOutput(job, includeInvalidated, completedExecutions)
    if not job or not isOpen(job) or Queue.IsClearing(job)
        or (job.status == "invalidated" and not includeInvalidated) then return 0, 0 end
    if job.outputKind == "enchant" then
        local task = Queue.GetEnchantTask(job)
        return task and math.max(0, task.executions - completedExecutions(task)) or 0, 0
    end
    local remaining = job.summary and job.summary.requested or 0
    local viaBank = 0
    local taskByID = taskMap(job)
    if job.allocations then
        local produced, acquired, craftInputs, sourcedInputs
        for _, allocation in ipairs(job.allocations) do
            if allocation.producerTaskId then
                if allocation.goal then
                    produced = produced or {}
                    addCount(produced, allocation.producerTaskId, allocation.quantity)
                else
                    craftInputs = craftInputs or {}
                    addCount(craftInputs, allocation.producerTaskId, allocation.quantity)
                end
            elseif allocation.requirementId then
                if allocation.goal then
                    acquired = acquired or {}
                    addCount(acquired, allocation.requirementId, allocation.quantity)
                else
                    sourcedInputs = sourcedInputs or {}
                    addCount(sourcedInputs, allocation.requirementId, allocation.quantity)
                end
            elseif allocation.goal and allocation.kind == "owned" then
                remaining = remaining - allocation.quantity
            end
        end
        if produced then
            for taskID, promised in pairs(produced) do
                local task = taskByID[taskID]
                local available = task and math.max(0, completedExecutions(task) * task.yield
                    - (craftInputs and craftInputs[taskID] or 0)) or 0
                remaining = remaining - math.min(promised, available)
            end
        end
        local action = job.acquisition
        for index, requirement in ipairs(job.requirements or {}) do
            local id = tostring(requirement.requirementId)
            local received = requirement.quantity - (requirement.remaining or requirement.quantity)
            local inputs = sourcedInputs and sourcedInputs[id] or 0
            local available = math.max(0, received - inputs)
            local expected = acquired and acquired[id] or 0
            local confirmed = math.min(expected, available)
            remaining = remaining - confirmed
            if requirement.kind == "bank" then
                viaBank = viaBank + expected - confirmed
            elseif action and action.kind == "bank" and action.index == index then
                -- An alternate bank withdrawal covers craft inputs before the final target.
                local unconfirmed = (action.quantity or 0) - (action.credited or 0)
                local inputShortfall = math.max(0, inputs - received)
                viaBank = viaBank + math.min(expected - confirmed, math.max(0, unconfirmed - inputShortfall))
            end
        end
    elseif taskByID.t1 then
        remaining = remaining - completedExecutions(taskByID.t1) * taskByID.t1.yield
    end
    remaining = math.max(0, remaining)
    return remaining, math.min(remaining, viaBank)
end

local function settledExecutions(task)
    return task.completedExecutions or 0
end

function Queue.OutstandingOutput(job, includeInvalidated)
    return outstandingOutput(job, includeInvalidated, settledExecutions)
end

function Queue.VisibleOutstandingOutput(job)
    return outstandingOutput(job, true, Queue.VisibleCompletedExecutions)
end

local function hasPendingCarriedOutput(job)
    local active = FC.state
    local destination = job and job.goal and job.goal.destination
    return active and destination and destination.actorKey == active.characterKey and destination.locationKey == "bags"
        and job.characterKey == active.characterKey and tostring(job.build) == tostring(active.build)
        and job.outputKind ~= "enchant" and (job.status == "queued" or job.status == "paused")
        and not (job.invalidatedAfterAction or job.invalidatedActiveTask or job.acquisition or Queue.IsClearing(job))
        and type(job.allocations) == "table"
end

function Queue.OutstandingVariantOutput(recipeId, itemID, variantKey, exceptJob)
    if not isExactRecipeID(recipeId) or not validOutputVariant(itemID, variantKey) then return 0 end
    local total = 0
    for _, job in ipairs(Queue.GetOpenJobs()) do
        local goal = job.goal
        if job ~= exceptJob and job.rootRecipeId == recipeId and job.rootItemID == itemID and hasPendingCarriedOutput(job)
            and goal.outputVariant == variantKey and not (goal.networkOrderID or goal.demandId)
            and (not goal.outputDisposition or goal.outputDisposition == "keep") then
            local allocated = {}
            for _, allocation in ipairs(job.allocations) do
                if allocation.producerTaskId and not allocation.goal then
                    addCount(allocated, allocation.producerTaskId, allocation.quantity)
                end
            end
            for _, task in ipairs(job.tasks or {}) do
                if task.status == "pending" and exactRecipeIdentity(task) == recipeId and task.outputItemID == itemID
                    and (not task.qualityID or task.outputVariantKey == variantKey)
                    and (not task.actorKey or task.actorKey == job.characterKey)
                    and wholeCount(task.remainingExecutions) and wholeCount(task.yield) then
                    total = total + math.max(0, task.remainingExecutions * task.yield - (allocated[tostring(task.taskId)] or 0))
                end
            end
        end
    end
    return total
end

function Queue.PendingCarriedSurplus(job)
    if not hasPendingCarriedOutput(job) then return 0 end
    local allocated = {}
    for _, allocation in ipairs(job.allocations) do
        if allocation.producerTaskId then addCount(allocated, allocation.producerTaskId, allocation.quantity) end
    end
    local surplus = 0
    for _, task in ipairs(job.tasks) do
        if task.status == "pending" and task.outputItemID == job.rootItemID then
            local completed = task.completedExecutions or 0
            local future = (task.executions - completed) * task.yield
            local stillAllocated = math.max(0, (allocated[task.taskId] or 0) - completed * task.yield)
            surplus = surplus + math.max(0, future - stillAllocated)
        end
    end
    return surplus
end

function Queue.Coverage(demand)
    local coverage = {}
    for _, job in ipairs(Queue.GetOpenJobs()) do
        local eligible = job.outputKind ~= "enchant" and (job.rootItemID == demand.itemID
            or demand.tierKind and demand.eligible and demand.eligible(demand.tierKind, job.rootItemID))
        if eligible and job.goal and job.goal.demandId == demand.id
            and (not demand.actorKey or job.characterKey == demand.actorKey)
            and demand.units ~= "charge" then
            local quantity, viaBank = Queue.OutstandingOutput(job)
            local id = "FluxLogistics/" .. job.id
            if quantity > viaBank then
                coverage[#coverage + 1] = {id = id, quantity = quantity - viaBank}
            end
            if viaBank > 0 then
                coverage[#coverage + 1] = {id = id .. "/bank", quantity = viaBank, kind = "bank"}
            end
        end
    end
    return coverage
end

function Queue.SetPaused(jobID, paused)
    local job = Queue.GetJob(jobID)
    if not job or Queue.IsClearing(job) or (paused and job.status ~= "queued") or (not paused and job.status ~= "paused") then
        return false
    end
    job.status = paused and "paused" or "queued"
    changed()
    return true
end

function Queue.Move(jobID, direction)
    if not state then return false end
    for index, job in ipairs(state.jobs) do
        if job.id == jobID and not Queue.IsClearing(job) and (job.status == "queued" or job.status == "paused") then
            local target = index + (direction < 0 and -1 or 1)
            while state.jobs[target] and (not isOpen(state.jobs[target]) or state.jobs[target].status == "invalidated"
                or Queue.IsClearing(state.jobs[target])) do
                target = target + (direction < 0 and -1 or 1)
            end
            local other = state.jobs[target]
            if not other or (other.status ~= "queued" and other.status ~= "paused") then return false end
            state.jobs[index], state.jobs[target] = other, job
            changed(true)
            return true
        end
    end
    return false
end

function Queue.SupersededRecipeReason(recipe)
    local higherID = recipe and recipe.supersededByRecipeID
    if FC.target == "forever" and recipe and recipe.learned == true and type(higherID) == "number"
        and higherID > 0 and higherID < math.huge and higherID % 1 == 0
        and higherID ~= recipe.recipeID and higherID ~= recipe.id
        and type(recipe.blockedReason) == "string" and recipe.blockedReason ~= "" then
        return recipe.blockedReason
    end
end

local function invalidationReason(recipe, job)
    if not recipe then return end
    if recipe.learned == false then return unlearned end
    if job.characterKey == FC.state.characterKey and job.build == tostring(FC.state.build)
        and (not recipe.characterKey or recipe.characterKey == job.characterKey)
        and (not recipe.build or tostring(recipe.build) == job.build) then
        return Queue.SupersededRecipeReason(recipe)
    end
end

local function invalidatedVariantReason(catalog, job, task)
    local level = exactRecipeIdentity(task)
    if not level or level == "" or job.characterKey ~= FC.state.characterKey
        or job.build ~= tostring(FC.state.build)
        or (task.actorKey and task.actorKey ~= job.characterKey) then return end
    local base = catalog.recipesById[task.nativeRecipeID]
    if type(base) ~= "table" or base.id ~= task.nativeRecipeID
        or (base.recipeID and base.recipeID ~= task.nativeRecipeID) or base.professionId ~= task.professionId
        or base.characterKey ~= job.characterKey or not base.build or tostring(base.build) ~= job.build then return end
    return invalidationReason(base, job)
end

function Queue.InvalidateRecipes(catalog)
    local dirty
    local jobs = Queue.GetJobs()
    local lists = state and jobs == state.jobs and jobListsCache
    if lists and #lists.open < #jobs then jobs = lists.open end
    for _, job in ipairs(jobs) do
        if settleDeferredInvalidation(job) then
            dirty = true
        elseif isOpen(job) and job.status ~= "invalidated" and not Queue.IsClearing(job) then
            for _, task in ipairs(job.tasks) do
                local recipe = catalog.recipesById[task.recipeId]
                local reason = invalidationReason(recipe, job) or (not recipe and invalidatedVariantReason(catalog, job, task))
                if reason then
                    if task.status == "pending" then
                        if job.status == "running" or job.status == "uncertain" or job.acquisition then
                            if task.blocker ~= reason then task.blocker = reason; dirty = true end
                            if not job.invalidatedAfterAction then job.invalidatedAfterAction = reason; dirty = true end
                        else
                            task.blocker = reason
                            invalidate(job, reason)
                            dirty = true
                            break
                        end
                    elseif (task.status == "in_flight" or task.status == "uncertain")
                        and (job.invalidatedActiveTask ~= task.taskId or job.invalidatedActiveReason ~= reason) then
                        job.invalidatedActiveTask, job.invalidatedActiveReason = task.taskId, reason
                        dirty = true
                    end
                end
            end
        end
    end
    if dirty then changed() end
end

function Queue.Cancel(jobID)
    local job = Queue.GetJob(jobID)
    if not job or not isOpen(job) then return false, FC.L and FC.L.queueMissingJob or "Job not found." end
    local blocker = cancellationBlocker(job)
    if blocker then return false, blocker end
    if uncertainDeliveryTask(job) then
        markForClear(job)
        stopLocalCraftSupply(job)
        settleQuietClear(job)
        changed()
        return true
    end
    cancel(job)
    stopLocalCraftSupply(job)
    changed()
    return true
end

function Queue.Clear(jobs)
    if jobs then
        for _, job in ipairs(jobs) do
            if Queue.GetJob(job.id) ~= job then
                return false, FC.L and FC.L.queueMissingJob or "Job not found."
            end
        end
    end
    local pending = {}
    for _, job in ipairs(jobs or Queue.GetJobs()) do
        if isOpen(job) and not Queue.IsClearing(job) then
            markForClear(job)
            pending[#pending + 1] = job
        end
    end
    if #pending == 0 then return false, FC.L and FC.L.queueEmpty or "The queue is empty." end
    for _, job in ipairs(pending) do
        stopLocalCraftSupply(job)
        settleQuietClear(job)
    end
    changed()
    return true
end

function Queue.Signature(plan) return signature(plan) end

if not FC.disabled and FC.On then
    FC:On("READY", function()
        applyAccountCraftClears()
        Queue.PublishAccountCraftQueue()
    end)
    FC:On("INVENTORY_CHANGED", applyAccountCraftClears)
    FC:On("CATALOG_CHANGED", function()
        accountQueuePublication = nil
        Queue.PublishAccountCraftQueue()
    end)
    FC:On("ACQUISITION_CHANGED", function(_, status, entry)
        local job = entry and entry.job
        if status == "uncertain" and Queue.IsClearing(job) then Queue.FinishDeferredInvalidation(job) end
    end)
end
