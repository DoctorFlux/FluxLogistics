
local listeners
function CreateFrame()
    return {
        RegisterEvent = function() end,
        RegisterUnitEvent = function() return true end,
        SetScript = function(self, _, handler) listeners = handler end,
    }
end
local function emit(event, ...) listeners(nil, event, ...) end
C_Timer = {After = function() end}
C_TradeSkillUI = {GetRemainingRecasts = function() return 0 end}
function GetCurrentRegion() return 1 end
function UnitGUID() return "Player-1-00000001" end
function GetServerTime() return 1760000000 end
function GetTime() return 40 end

local reagent, product, firstRecipe = 13463, 13503, 17635
local ingredientLink, outputLink = "item:13463:0:0", "item:13503:0:0"
local stock, scope = {[reagent] = 7}, {}
Flux = {
    Client = {branch = "forever"},
    Inventory = {Store = {GetSyncDB = function() return scope end}},
    Item = {GetInfo = function(id) if id == reagent then return "Dreamfoil", ingredientLink end end},
}
assert(loadfile("../_FluxUI/Inventory/AcquisitionCosts.lua"))("_FluxUI", {Flux = Flux})
local costs, owner = Flux.AcquisitionCosts
owner = costs.GetCurrentOwner()
for i, lot in ipairs({{key = ingredientLink, quantity = 2, copper = 14}, {key = "item:" .. reagent, quantity = 5, copper = 15}}) do
    assert(costs.RecordAcquisition({id = "known" .. i, owner = owner, identity = lot.key, quantity = lot.quantity,
        copper = lot.copper, source = "auction", confirmed = true, at = GetServerTime()}))
end

local FC = {target = "forever", version = "crafted-cost-fixture",
    state = {characterKey = "actor-A", build = 16001, clientBuild = 71037}}
function FC:Emit() end
function FC:On() end
local function load(module) assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC) end
load("Locale")
load("CraftOutput")
load("Planner")
load("Queue")
assert(FC.Queue.Initialize({}))

local status = {reliable = true, source = "builtin", sourceGeneration = 1}
local recipes, costReads, mixedCounts = {}, 0, nil
FC.InventoryAdapter = {
    GetStatus = function() return status end,
    Count = function(id) return stock[id] or 0 end,
    GetRevision = function() return "bags:" .. tostring(stock[product] or 0) end,
    Snapshot = function(items)
        local result = {}
        for _, id in ipairs(items) do result[id] = stock[id] or 0 end
        return result
    end,
    CaptureCraftCostStock = function(ids)
        costReads = costReads + 1
        local result = {}
        for id in pairs(ids) do
            result[id] = id == reagent and mixedCounts
                or {quantity = stock[id] or 0, identity = id == reagent and ingredientLink or outputLink}
        end
        return result, status
    end,
}
FC.Catalog = {Refresh = function() end, Snapshot = function() return {recipesById = recipes} end}
FC.Clients = {
    CurrentProfessionID = function() return 171, 1 end,
    Resolve = function(task)
        if FC.target == "era" then return {kind = "classic", index = 1, maxYield = 2} end
        return {kind = "forever", recipeID = task.recipeId, maxYield = 2}
    end,
    Craft = function(task, _, batch, beforeClick)
        assert(beforeClick(batch))
        if FC.target ~= "era" then emit("TRADE_SKILL_CRAFT_BEGIN", task.recipeId) end
        return true, nil, batch
    end,
}
load("Execution")

local function queued(id, casts, inputs)
    casts = casts or 1
    recipes[id] = {id = id, recipeID = id, professionId = 171, outputItemID = product, outputKind = "item", legacySpellID = FC.target == "era" and id or nil,
        yield = 2, learned = true, revision = 1, reagents = {{itemID = reagent, quantity = 4}}}
    local plan = {status = "ready", revision = "craft-cost-" .. id, rootRecipeId = id, rootItemID = product,
        tree = {itemID = product, required = 2 * casts, source = "Make", children = {}}, requirements = {},
        tasks = {{taskId = "t1", recipeId = id, professionId = 171, outputItemID = product, outputKind = "item",
            yield = 2, outputQuantity = 2 * casts, executions = casts, recipeRevision = 1, dependencies = {},
            inputs = inputs or {{itemID = reagent, quantity = 4 * casts}}}}, summary = {output = 2 * casts}}
    local job = assert(FC.Queue.Accept(plan, function() return plan end))
    FC.Execution.ProcessNext(job)
    assert(job.tasks[1].status == "in_flight", tostring(FC.Execution.message))
    return job
end
local function result(operation, returned)
    emit("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = product, quantity = 2, operationID = operation,
        hyperlink = outputLink, resourcesReturned = {{reagent = {itemID = reagent}, quantity = returned}}})
end

local job = queued(firstRecipe)
result(123, 1)
result(123, 1)
assert(costs.GetStockSummary(ingredientLink, owner).known == 7 and not costs.GetSummary(outputLink, owner))
stock[reagent], stock[product] = 4, 2
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete")
local consumed, crafted = costs.GetStockSummary(ingredientLink, owner), costs.GetSummary(outputLink, owner)
assert(consumed.known == 4 and consumed.remainingCopper == 12)
assert(crafted.known == 2 and crafted.remainingCopper == 17 and crafted.acquired == 2)

job = queued(firstRecipe + 1)
result(124, 1)
stock[reagent], stock[product] = 2, 4
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete")
assert(costs.GetStockSummary(ingredientLink, owner).known == 4, "inconsistent consumption cannot debit the ledger")
crafted = costs.GetSummary(outputLink, owner)
assert(crafted.known == 2 and crafted.unknown == 2 and crafted.remainingCopper == 17)
print("Confirmed native craft returns, canonical reagent costs, and uncertain output basis passed.")


FC.target = "era"
stock[reagent] = 4
job = queued(firstRecipe + 2)
stock[reagent], stock[product] = 0, 6
emit("UNIT_SPELLCAST_SUCCEEDED", "player", "classic-cost-receipt", firstRecipe + 2)
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete", tostring(FC.Execution.message))
assert(costs.GetStockSummary(ingredientLink, owner).known == 0)
crafted = costs.GetSummary(outputLink, owner)
assert(crafted.known == 4 and crafted.unknown == 2 and crafted.remainingCopper == 29)
print("Confirmed fixed-input Classic spell and carried product qualify for craft cost.")

FC.target = "forever"
stock[reagent] = 8
assert(costs.RecordAcquisition({id = "known-later", owner = owner, identity = ingredientLink, quantity = 8,
    copper = 24, source = "auction", confirmed = true, at = GetServerTime()}))
job = queued(firstRecipe + 3, 2)
local openingReads = costReads
result(125, 0)
stock[reagent], stock[product] = 4, 8
emit("BAG_UPDATE_DELAYED")
assert(job.status == "running" and costReads == openingReads, "in-flight progress skips another cost snapshot")
emit("TRADE_SKILL_CRAFT_BEGIN", firstRecipe + 3)
result(126, 0)
stock[reagent], stock[product] = 0, 10
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete" and costReads == openingReads + 1, "the settled batch reads costs once")
crafted = costs.GetSummary(outputLink, owner)
assert(crafted.known == 8 and crafted.unknown == 2 and crafted.remainingCopper == 53)
print("A native batch defers the second carried cost snapshot until settlement.")

local other = "item:13463:0:1"
assert(costs.RecordAcquisition({id = "known-mixed-first", owner = owner, identity = ingredientLink, quantity = 3,
    copper = 12, source = "auction", confirmed = true, at = GetServerTime()}))
assert(costs.RecordAcquisition({id = "known-mixed-second", owner = owner, identity = other, quantity = 6,
    copper = 42, source = "auction", confirmed = true, at = GetServerTime()}))
local function mixed(first, second)
    return {quantity = first + second, identity = other, mixed = true, variants = {
        [ingredientLink] = first, [other] = second}}
end
local selected = {{itemID = reagent, itemLink = ingredientLink, quantity = 2, slotIndex = 1},
    {itemID = reagent, itemLink = other, quantity = 2, slotIndex = 2}}
stock[reagent], mixedCounts = 9, mixed(3, 6)
job = queued(firstRecipe + 4, 1, selected)
result(127, 1)
stock[reagent], stock[product], mixedCounts = 6, 12, mixed(1, 5)
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete")
assert(costs.GetSummary(ingredientLink, owner).known == 1 and costs.GetSummary(other, owner).known == 5,
    "the verified two-variant craft debits the observed units after the aggregate resource return")
crafted = costs.GetSummary(outputLink, owner)
assert(crafted.known == 10 and crafted.unknown == 2 and crafted.remainingCopper == 68)

assert(costs.RecordAcquisition({id = "known-mixed-third", owner = owner, identity = ingredientLink, quantity = 2,
    copper = 8, source = "auction", confirmed = true, at = GetServerTime()}))
stock[reagent], mixedCounts = 8, mixed(3, 5)
job = queued(firstRecipe + 5, 1, selected)
result(128, 1)
stock[reagent], stock[product], mixedCounts = 5, 14, mixed(3, 2)
emit("BAG_UPDATE_DELAYED")
assert(job.status == "complete" and costs.GetSummary(other, owner).known == 5,
    "an equal total cannot debit a variant that moved beyond the submitted quantity")
crafted = costs.GetSummary(outputLink, owner)
assert(crafted.known == 10 and crafted.unknown == 4 and crafted.remainingCopper == 68)
print("Confirmed mixed reagents preserve separate variant debits and reject a mismatched movement.")


do
    local bankGUID, crafterGUID, actorGUID = "Player-1-00000003", "Player-1-00000004", "Player-1-00000003"
    UnitGUID = function() return actorGUID end
    local bank, crafter = costs.OwnerForGUID(bankGUID), costs.OwnerForGUID(crafterGUID)
    for i, copper in ipairs({320, 480}) do
        assert(costs.RecordAcquisition({id = "banked-pack-" .. i, owner = bank, identity = ingredientLink,
            quantity = 4, copper = copper, confirmed = true, source = "auction", at = GetServerTime()}))
    end
    local reference = "FL-NET-91-1"
    assert(costs.SendMailTransfer(reference, {sender = bank, recipient = crafter,
        senderAddress = "HerbBank", recipientAddress = "Crafter", items = {[ingredientLink] = 6}}))
    actorGUID = crafterGUID
    local picks = {[ingredientLink] = {quantity = 6, before = 6}}
    assert(costs.ReceiveMailTransfer(reference, crafter, false, picks))
    assert(not costs.ReceiveMailTransfer(reference, crafter, false, picks))
    assert(costs.GetStockSummary(ingredientLink, bank).remainingCopper == 240
        and costs.GetStockSummary(ingredientLink, crafter).remainingCopper == 560)

    local oldGlobal = FluxCraft
    FluxCraft, FC.state.db = FC, {}
    load("Pricing")
    load("Stockpile")
    assert(FC.Stockpile.SetPolicy(reagent, {link = ingredientLink, target = 20, hardCap = 15000,
        allowCrafting = true, minimumReserve = 2}))
    stock[reagent], stock[product], mixedCounts = 6, 0, nil
    local recipeID = firstRecipe + 6
    recipes[recipeID] = {id = recipeID, recipeID = recipeID, professionId = 171, outputItemID = product,
        outputKind = "item", yield = 2, learned = true, revision = 1, completeness = "complete",
        characterKey = FC.state.characterKey, outputLink = outputLink, reagents = {{itemID = reagent, itemLink = ingredientLink, quantity = 4}}}
    local catalog = {recipesById = recipes}
    local function preview()
        return FC.Planner.Preview({catalog = catalog, characterKey = FC.state.characterKey,
            rootRecipeId = recipeID, quantity = 2, destination = {actorKey = FC.state.characterKey, locationKey = "bags"},
            inventory = {[reagent] = FC.Stockpile.AvailableForCraft(reagent, stock[reagent])},
            quotes = {[reagent] = 200}})
    end
    local plan = preview()
    assert(plan.status == "ready", plan.blocker)
    assert(plan.summary.fullValue == 800 and plan.summary.additionalCash == 0)
    local displayed, historical = FC.Pricing.ProjectDisplayBasis(plan.tree, plan.summary,
        {displayCostBasis = "historical"}, FC.state.characterKey)
    assert(historical.fullValue == 373 and displayed.children[1].displayHistoricalKnown == 4,
        "transferred lots give the accepted craft its weighted historical estimate")
    assert(plan.summary.fullValue == 800 and plan.summary.additionalCash == 0,
        "the historical view does not change the accepted procurement values")

    local actual = assert(FC.Queue.Accept(plan, preview))
    assert(FC.Queue.GetCraftReservations()[tostring(reagent)] == 4
        and costs.GetStockSummary(ingredientLink, crafter).remainingCopper == 560,
        "reserving transferred stock does not consume any acquisition lots")
    FC.Execution.ProcessNext(actual)
    assert(actual.tasks[1].status == "in_flight", tostring(FC.Execution.message))
    result(130, 0)
    result(130, 0)
    assert(costs.GetStockSummary(ingredientLink, crafter).remainingCopper == 560)
    stock[reagent], stock[product] = 2, 2
    emit("BAG_UPDATE_DELAYED")
    emit("BAG_UPDATE_DELAYED")
    local output = assert(costs.GetSummary(outputLink, crafter))
    local remaining = costs.GetStockSummary(ingredientLink, crafter)
    assert(actual.status == "complete" and output.known == 2 and output.remainingCopper == 320
        and remaining.known == 2 and remaining.remainingCopper == 240
        and costs.GetStockSummary(ingredientLink, bank).remainingCopper == 240)
    assert(not FC.Queue.GetCraftReservations()[tostring(reagent)], "completion releases the exact quantity held for crafting")
    FluxCraft = oldGlobal
    print("Transferred Stockpile costs survive historical display, reservation, and verified FIFO craft settlement.")
end
