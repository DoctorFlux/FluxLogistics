local ns = {}
for _, module in ipairs({"Locale", "Planner"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", ns)
end

local function reagent(itemID, quantity)
    return {itemID = itemID, quantity = quantity}
end

local function recipe(id, profession, outputItemID, reagents)
    return {id = id, professionId = profession, outputKind = outputItemID and "item" or "enchant",
        outputItemID = outputItemID, yield = 1, yieldMax = 1, learned = true, characterKey = "current",
        completeness = "complete", reagents = reagents, revision = 1}
end

local effect = recipe(701, 333, nil, {reagent(101, 2), reagent(102, 1)})
effect.name, effect.icon = "Enchant Chest - Health", 135913
local precursor = recipe(702, 171, 102, {reagent(103, 1)})
local request = {
    catalog = {recipesById = {[701] = effect, [702] = precursor}, byOutput = {[102] = {702}}},
    rootRecipeId = 701, quantity = 3, characterKey = "current",
    inventory = {[101] = 2, [103] = 1},
    quotes = {[101] = 100, [102] = 200, [103] = 17},
    choices = {[102] = {source = "make"}},
    acquisitions = {[103] = {
        {kind = "bank", offerId = "bank", locationKey = "bank", qualified = true, actorKey = "current",
            itemID = 103, bundleSize = 1, availableUnits = 1},
        {kind = "vendor", offerId = "vendor", locationKey = "merchant", qualified = true, actorKey = "current",
            itemID = 103, bundleSize = 1, bundlePrice = 8, availableUnits = 1},
    }},
}

local plan = ns.Planner.Preview(request)
assert(plan.status == "sourcing" and plan.outputKind == "enchant" and plan.goal.outputKind == "enchant")
assert(plan.rootItemID == nil and plan.goal.itemID == nil and plan.tree.itemID == nil and plan.tree.name == effect.name)
assert(plan.summary.requested == 3 and plan.summary.executions == 3 and plan.summary.output == 3)
local source, final = plan.tasks[1], plan.tasks[2]
assert(#plan.tasks == 2 and source.outputItemID == 102 and source.recipeId == 702 and source.executions == 3)
assert(final.kind == "enchant" and final.outputKind == "enchant" and final.outputItemID == nil
    and final.executions == 3 and final.inputs[1].quantity == 6 and final.inputs[2].quantity == 3
    and final.dependencies[1] == source.taskId, "craftable reagents must lead to the final effect")
local shopping = {}
for _, row in ipairs(plan.requirements) do shopping[row.kind] = row end
assert(#plan.requirements == 3 and shopping.auction.itemID == 101 and shopping.auction.quantity == 4)
assert(shopping.bank.itemID == 103 and shopping.bank.quantity == 1 and shopping.vendor.itemID == 103
    and shopping.vendor.quantity == 1, "enchant procurement shares carried, bank, merchant and auction sources")
for _, allocation in ipairs(plan.allocations) do
    assert(allocation.itemID and not allocation.goal, "the effect is not an item allocation")
end
assert(ns.Planner.DirectReagentItems(effect)[1] == 101)

request.intent = "stockUpTo"
assert(ns.Planner.Preview(request).status == "blocked", "an enchant cannot become an item restock target")
request.intent = "additional"
request.rootItemID = 999
assert(ns.Planner.Preview(request).status == "blocked", "an item cannot masquerade as the output")
request.rootItemID = nil

local alternate = {reagents = {reagent(104, 1)}}
effect.reagentChoices = {{reagents = effect.reagents}, alternate}
request.quotes[104] = 1
local cheapest = ns.Planner.Preview(request)
assert(#cheapest.tasks == 1 and cheapest.tasks[1].reagentChoice.reagents[1].itemID == 104
    and cheapest.requirements[1].quantity == 3, "enchant alternatives are planned once per recipe choice")
request.rootReagentChoice = effect.reagentChoices[1]
assert(#ns.Planner.Preview(request).tasks == 2, "selected reagent quality is retained")
request.rootReagentChoice = {reagents = {reagent(999, 1)}}
assert(ns.Planner.Preview(request).blocker == ns.L.clients.staleReagents)
print("Enchanting planner uses real reagent procurement without a synthetic enchant item")
