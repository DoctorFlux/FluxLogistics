local FC = {target = "era", enchantingTarget = "era"}
GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
UnitGUID = function() return "Player-fixture" end
C_Seasons = {GetActiveSeason = function() return 2 end}
C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 82090 end}
C_Item = {GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 0, 0 end}
GetSpellInfo = function(id) if id == 2259 or id == 11611 then return "Alchemy" end end
GetNumSpellTabs = function() return 1 end
GetSpellTabInfo = function() return "General", nil, 0, 1 end
GetSpellBookItemInfo = function() return "SPELL", 11611 end
GetSpellBookItemName = function() return "Alchemy" end
TradeSkillFrame = {IsShown = function() return true end, IsVisible = function() return true end}
GetTradeSkillLine = function() return "Alchemy", 300, 300 end

local vial, dreamfoil, silversage, lotus = 8925, 13463, 13465, 13468
local supreme, essence, venom, ancient = 13512, 16203, 234011, 233964
local function reagent(itemID, quantity) return {itemID = itemID, quantity = quantity} end
local rows = {
    {spellID = 17637, itemID = supreme, name = "Flask of Supreme Power", reagents = {
        reagent(dreamfoil, 30), reagent(silversage, 10), reagent(lotus, 1), reagent(vial, 1),
    }},
    {spellID = 1213546, itemID = ancient, name = "Flask of Ancient Knowledge", reagents = {
        reagent(essence, 1), reagent(venom, 1), reagent(supreme, 1), reagent(vial, 1),
    }},
}
local function itemLink(id) return "|Hitem:" .. id .. "|h[Fixture item]|h" end
GetNumTradeSkills = function() return #rows end
GetTradeSkillInfo = function(i) return rows[i].name, "optimal" end
GetTradeSkillNumMade = function() return 1, 1 end
GetTradeSkillItemLink = function(i) return itemLink(rows[i].itemID) end
GetTradeSkillRecipeLink = function(i) return "|Henchant:" .. rows[i].spellID .. "|h[" .. rows[i].name .. "]|h" end
GetTradeSkillNumReagents = function(i) return #rows[i].reagents end
GetTradeSkillReagentInfo = function(i, j) return "Fixture reagent", nil, rows[i].reagents[j].quantity end
GetTradeSkillReagentItemLink = function(i, j) return itemLink(rows[i].reagents[j].itemID) end

for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog", "Clients", "Queue"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
_G.FluxCraft = FC
dofile("FluxCraft/Planner.lua")
dofile("FluxCraft/Pricing.lua")
assert(FC.Catalog.Refresh())
local catalog = FC.Catalog.Snapshot()
local supremeID, ancientID = "legacy:spell:17637", "legacy:spell:1213546"
for _, id in ipairs({supremeID, ancientID}) do
    local recipe = assert(catalog.recipesById[id])
    assert(recipe.yield == 2 and recipe.yieldMax == 5 and recipe.outputProfile.masteryActive)
end

local prices = {[vial] = 5, [dreamfoil] = 2, [silversage] = 3, [lotus] = 100,
    [supreme] = 300, [essence] = 7, [venom] = 11, [ancient] = 1000}
local function totals(records)
    local result = {}
    for _, record in ipairs(records) do result[record.itemID] = (result[record.itemID] or 0) + record.quantity end
    return result
end
local function assertQuantities(records, expected)
    local actual = totals(records)
    for itemID, quantity in pairs(expected) do
        assert((actual[itemID] or 0) == quantity, "Wrong quantity for item " .. itemID)
        actual[itemID] = nil
    end
    assert(not next(actual), "The plan contains an unexpected item")
end
local function findNode(parent, itemID)
    for _, child in ipairs(parent.children) do if child.itemID == itemID then return child end end
end
local function assertFlaskPlan(ancientCasts, inventory, expectedOwned, supremeCasts)
    local plan = FC.Planner.Preview({rootRecipeId = ancientID, quantity = ancientCasts * 2,
        catalog = catalog, characterKey = "Player-fixture", inventory = inventory, quotes = prices})
    assert(plan.status == "sourcing")
    local final = plan.tasks[#plan.tasks]
    assert(final.recipeId == ancientID and final.executions == ancientCasts)
    assert(final.outputMastery and final.outputMastery.masteryQuestID == 82090 and final.outputMastery.masteryActive,
        "planned casts retain the exact character's verified Mixology status")
    assert(final.yield == 2 and final.yieldMax == 5 and final.outputQuantity == ancientCasts * 2)
    assert(plan.summary.output == ancientCasts * 2 and plan.summary.surplus == 0)
    assertQuantities(final.inputs, {[vial] = ancientCasts, [supreme] = ancientCasts,
        [essence] = ancientCasts, [venom] = ancientCasts})
    assertQuantities(plan.requirements, {[vial] = ancientCasts + supremeCasts, [essence] = ancientCasts,
        [venom] = ancientCasts, [dreamfoil] = supremeCasts * 30, [silversage] = supremeCasts * 10, [lotus] = supremeCasts})
    assert(plan.summary.additionalCash == ancientCasts * 23 + supremeCasts * 195)
    assert(plan.summary.fullValue == plan.summary.additionalCash + expectedOwned * prices[supreme])
    assert(plan.tree.fullValue == plan.summary.fullValue)

    local node = assert(findNode(plan.tree, supreme))
    assert(node.required == ancientCasts and node.ownedUsed == expectedOwned)
    local produced, owned = 0, 0
    for _, allocation in ipairs(final.allocations) do
        if allocation.itemID == supreme then
            if allocation.kind == "production" then produced = produced + allocation.quantity end
            if allocation.kind == "owned" then owned = owned + allocation.quantity end
        end
    end
    assert(owned == expectedOwned and produced == ancientCasts - expectedOwned)
    if supremeCasts > 0 then
        local stage, preview = plan.tasks[1], node.crafts[1]
        assert(#plan.tasks == 2 and final.dependencies[1] == stage.taskId)
        assert(stage.recipeId == supremeID and stage.executions == supremeCasts)
        assert(stage.yield == 2 and stage.yieldMax == 5 and stage.outputQuantity == supremeCasts * 2)
        assert(preview.executions == supremeCasts and preview.yield == 2
            and preview.outputQuantity == stage.outputQuantity)
        assertQuantities(stage.inputs, {[vial] = supremeCasts, [dreamfoil] = supremeCasts * 30,
            [silversage] = supremeCasts * 10, [lotus] = supremeCasts})
        assert(stage.outputQuantity - produced == (ancientCasts - expectedOwned) % 2)
        if expectedOwned == 0 then assert(FC.Pricing.MaterialUnitPrice(node) == 97.5) end
    else
        assert(#plan.tasks == 1 and #final.dependencies == 0 and #node.crafts == 0)
    end
end

for casts = 1, 4 do
    assertFlaskPlan(casts, {}, 0, math.ceil(casts / 2))
    assertFlaskPlan(casts, {[supreme] = 1}, 1, math.ceil((casts - 1) / 2))
    assertFlaskPlan(casts, {[supreme] = 6}, casts, 0)
end

local function previewTwo(quotes, choices, inventory)
    return FC.Planner.Preview({rootRecipeId = ancientID, quantity = 4,
        catalog = catalog, characterKey = "Player-fixture", inventory = inventory, choices = choices, quotes = quotes})
end
local unpriced = previewTwo({})
assert(findNode(unpriced.tree, supreme).source == "Make" and #unpriced.tasks == 2)
assert(unpriced.tasks[1].recipeId == supremeID and unpriced.tasks[1].executions == 1
    and unpriced.tasks[2].recipeId == ancientID and unpriced.tasks[2].executions == 2)
assert(unpriced.summary.fullValue == nil and unpriced.summary.output == 4)
assertQuantities(unpriced.requirements, {[vial] = 3, [dreamfoil] = 30,
    [silversage] = 10, [lotus] = 1, [essence] = 2, [venom] = 2})

local lowPrices = {}
for itemID, price in pairs(prices) do lowPrices[itemID] = price end
lowPrices[supreme] = 70
local cheaperBuy = previewTwo(lowPrices)
assert(findNode(cheaperBuy.tree, supreme).source == "Buy" and #cheaperBuy.tasks == 1
    and cheaperBuy.summary.fullValue == 186, "A cheaper priced buy retains priority in Auto")
lowPrices[venom] = nil
local partlyPriced = previewTwo(lowPrices)
assert(findNode(partlyPriced.tree, supreme).source == "Buy" and #partlyPriced.tasks == 1,
    "An unrelated missing price preserves the ordering of priced acquisitions")
local forcedBuy = previewTwo({}, {[supreme] = {source = "Buy"}})
assert(findNode(forcedBuy.tree, supreme).source == "Buy" and #forcedBuy.tasks == 1)

local carriedPrices = {}
for itemID, price in pairs(prices) do carriedPrices[itemID] = price end
carriedPrices[supreme], carriedPrices[lotus] = 1, nil
local allMaterials = {[vial] = 3, [dreamfoil] = 30, [silversage] = 10, [lotus] = 1, [essence] = 2, [venom] = 2}
local stocked = previewTwo(carriedPrices, nil, allMaterials)
assert(stocked.status == "ready" and #stocked.tasks == 2 and stocked.summary.fullValue == nil)
assert(findNode(stocked.tree, supreme).source == "Make" and stocked.summary.additionalCash == 0,
    "Use the carried recipe inputs when their value is unknown, even against a low quoted purchase")
local heldBuy = previewTwo(carriedPrices, {[supreme] = {source = "Buy"}}, allMaterials)
assert(findNode(heldBuy.tree, supreme).source == "Buy" and #heldBuy.tasks == 1)
allMaterials[vial] = 2
local sharedShortage = previewTwo(carriedPrices, nil, allMaterials)
assert(findNode(sharedShortage.tree, supreme).source == "Buy" and #sharedShortage.tasks == 1,
    "Two shared vials cannot qualify a chain requiring three")
allMaterials[vial] = 3
carriedPrices[lotus] = prices[lotus]
local knownValues = previewTwo(carriedPrices, nil, allMaterials)
assert(findNode(knownValues.tree, supreme).source == "Buy" and knownValues.summary.fullValue == 48,
    "Carried materials with known valuations stay under the selected cost objective")

local supplier = catalog.recipesById[supremeID]
local constraints = supplier.constraints
supplier.constraints = {requirementsMet = false}
local stationMissing = previewTwo({})
assert(findNode(stationMissing.tree, supreme).source == "Buy" and #stationMissing.tasks == 1)
supplier.constraints = constraints
supplier.characterKey = "Player-alt"
local differentCrafter = previewTwo({})
assert(findNode(differentCrafter.tree, supreme).source == "Buy" and #differentCrafter.tasks == 1)
supplier.characterKey = "Player-fixture"

local itemGoal = FC.Planner.Preview({rootItemID = ancient, quantity = 4, catalog = catalog,
    characterKey = "Player-fixture", choices = {[ancient] = {source = "Make"}}})
assert(findNode(itemGoal.tree, supreme).source == "Buy" and #itemGoal.tasks == 1,
    "Sourcing an item keeps the existing unknown-price ordering")

local carried = {[vial] = 2, [dreamfoil] = 25, [silversage] = 10, [lotus] = 1, [essence] = 2, [venom] = 1}
FC.state = {characterKey = "Player-fixture", build = 11509}
FC.InventoryAdapter = {Count = function(itemID) return carried[itemID] or 0 end}
assert(FC.Queue.Initialize({}))
local function partlyStocked() return previewTwo({}, nil, carried) end
local job = assert(FC.Queue.Accept(partlyStocked(), partlyStocked))
assert(#job.tasks == 2 and job.tasks[1].recipeId == supremeID and job.tasks[1].remainingExecutions == 1)
assert(job.tasks[2].recipeId == ancientID and job.tasks[2].remainingExecutions == 2
    and job.tasks[2].dependencies[1] == job.tasks[1].taskId)
assertQuantities(job.requirements, {[vial] = 1, [dreamfoil] = 5, [venom] = 1})
local reserved = FC.Queue.Reserved()
for itemID, quantity in pairs(carried) do
    assert(reserved[tostring(itemID)] == quantity)
    reserved[tostring(itemID)] = nil
end
assert(not next(reserved), "Only actual carried materials should be reserved")

-- This fixture-only downstream recipe consumes surplus from the real chain.
local downstream = "fixture:downstream"
catalog.recipesById[downstream] = {id = downstream, learned = true, completeness = "complete",
    characterKey = "Player-fixture", outputItemID = downstream, outputKind = "item", yield = 1,
    reagents = {reagent(ancient, 1), reagent(supreme, 1)}}
local shared = FC.Planner.Preview({rootRecipeId = downstream, quantity = 1,
    characterKey = "Player-fixture", catalog = catalog, quotes = prices})
assert(shared.status == "sourcing" and #shared.tasks == 3)
local first, second, last = shared.tasks[1], shared.tasks[2], shared.tasks[3]
assert(first.recipeId == supremeID and first.executions == 1)
assert(second.recipeId == ancientID and second.executions == 1)
assert(last.recipeId == downstream and #last.dependencies == 2)
local reused = assert(findNode(shared.tree, supreme))
assert(reused.surplusUsed == 1 and #reused.crafts == 0)
assertQuantities(shared.requirements, {[vial] = 2, [dreamfoil] = 30, [silversage] = 10,
    [lotus] = 1, [essence] = 1, [venom] = 1})
assert(shared.summary.additionalCash == 218)

print("SoD flask chain planner passed")
