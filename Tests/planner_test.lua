-- Synthetic fixtures only. No IDs or prices here assert a live WoW recipe.
_G.FluxCraft = {}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FluxCraft)
dofile("FluxCraft/Planner.lua")
dofile("FluxCraft/Pricing.lua")
local Planner = FluxCraft.Planner
local Pricing = FluxCraft.Pricing

local function g(value) return value * 10000 end
local function equal(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end
local function yes(value, label) if not value then error(label) end end
local function quote(itemID, gold)
    return {itemID = itemID, unitPrice = g(gold), unit = "item", source = "synthetic", estimate = true}
end
local function recipe(id, profession, output, yield, reagents, character)
    return {id = id, professionId = profession, professionName = profession,
        outputItemID = output, outputKind = "item", yield = yield,
        reagents = reagents, learned = true, characterKey = character or "current",
        completeness = "complete", revision = 1}
end
local function catalog(recipes)
    local result = {recipesById = {}, byOutput = {}, revision = 1}
    for _, entry in ipairs(recipes) do
        result.recipesById[entry.id] = entry
        result.byOutput[entry.outputItemID] = result.byOutput[entry.outputItemID] or {}
        table.insert(result.byOutput[entry.outputItemID], entry.id)
    end
    return result
end
local function findTask(plan, recipeId)
    for _, task in ipairs(plan.tasks or {}) do if task.recipeId == recipeId then return task end end
end
local function sourceQuantity(plan, itemID)
    for _, item in ipairs(plan.requirements or {}) do
        if item.itemID == itemID then return item.quantity end
    end
    return 0
end
local function run(request)
    request.characterKey = request.characterKey or "current"
    request.revisions = {catalog = 1, inventory = 1, prices = 1}
    local plan = Planner.Preview(request)
    yes(plan.status ~= "blocked", plan.blocker or "blocked plan")
    return plan
end

-- A/B: price comparisons propagate through the final recipe and respect overrides.
local boltCatalog = catalog({
    recipe(2, "Tailoring", 200, 1, {{itemID = 100, quantity = 4}}),
    recipe(3, "Tailoring", 300, 1, {{itemID = 200, quantity = 10}, {itemID = 400, quantity = 1}}),
})
local boltQuotes = {[100] = quote(100, 1), [200] = quote(200, 3), [400] = quote(400, 5)}
local base = {rootRecipeId = 3, quantity = 1, catalog = boltCatalog, inventory = {}, quotes = boltQuotes}
local bought = run(base)
equal(bought.summary.fullValue, g(35), "A buy bolt cost")
equal(sourceQuantity(bought, 200), 10, "A buy bolt requirement")
equal(findTask(bought, 2), nil, "A no bolt craft")
local made = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog, inventory = {},
    quotes = boltQuotes, choices = {[200] = {source = "Make"}}})
equal(made.summary.fullValue, g(45), "A make bolt cost")
equal(made.tree.fullValue, made.summary.fullValue, "A tree and parent cost agree")
equal(findTask(made, 2).executions, 10, "A queue bolt count")
equal(made.tree.children[1].craftCount, 10, "A tree bolt count")
equal(findTask(made, 3).dependencies[1], findTask(made, 2).taskId, "A dependency feeds final")
equal(made.tasks[1].recipeId, 2, "A prerequisite precedes final in task order")
yes(made.revision ~= bought.revision, "A source choice changes plan revision")
do
    local request = {rootRecipeId = 3, quantity = 50, catalog = boltCatalog, inventory = {},
        quotes = boltQuotes, choices = {[200] = {source = "Make"}}, limits = {states = 40, craftChoices = 2}}
    local large = run(request)
    equal(findTask(large, 2).executions, 500, "only producing recipe covers the full large demand")
    equal(large.summary.optimality, "exact", "a single feasible amount does not consume a branching budget")
    request.catalog = catalog({
        recipe(2, "Tailoring", 200, 1, {{itemID = 100, quantity = 4}}),
        boltCatalog.recipesById[3],
    })
    request.catalog.recipesById[2].constraints = {maxExecutions = 499}
    local capped = Planner.Preview(request)
    equal(capped.status, "blocked", "a capped final source cannot fulfill a partial demand")
    equal(capped.diagnostics.bounded, false, "an impossible partial demand can be ruled out exactly")
end
do
    local inputs, quotes = {}, {}
    for id = 1001, 1012 do
        inputs[#inputs + 1], quotes[id] = {itemID = id, quantity = 1}, quote(id, 1)
    end
    local request = {rootRecipeId = 999, quantity = 1, characterKey = "current",
        catalog = catalog({recipe(999, "Tailoring", 1000, 1, inputs)}), quotes = quotes}
    local baseline = Planner.Preview(request)
    local originalClock, simulatedMS, pauses = debugprofilestop, 0, 0
    debugprofilestop = function()
        simulatedMS = simulatedMS + 3
        return simulatedMS
    end
    local sliced = Planner.Preview(request, nil, function() pauses = pauses + 1 end)
    debugprofilestop = originalClock
    yes(pauses > 0 and baseline.diagnostics.visited < 96, "a slow search can pause before the state cap")
    equal(sliced.diagnostics.visited, baseline.diagnostics.visited, "time slicing preserves the search budget")
    equal(sliced.summary.fullValue, baseline.summary.fullValue, "time slicing preserves the chosen cost")
end
local quoteA = {itemID = 400, unitPrice = g(5), source = "synthetic",
    marketContext = {realm = "A", faction = "B"}}
local quoteB = {itemID = 400, unitPrice = g(5), source = "synthetic",
    marketContext = {faction = "B", realm = "A"}}
local stableA = Planner.Preview({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {}, quotes = {[100] = boltQuotes[100], [200] = boltQuotes[200], [400] = quoteA},
    characterKey = "current"})
local stableB = Planner.Preview({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {}, quotes = {[100] = boltQuotes[100], [200] = boltQuotes[200], [400] = quoteB},
    characterKey = "current"})
equal(stableA.revision, stableB.revision, "A equivalent quote records have stable revision")

local reverse = {[100] = quote(100, 0.5), [200] = quote(200, 3), [400] = quote(400, 5)}
local reverseAuto = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog, inventory = {}, quotes = reverse})
equal(reverseAuto.summary.fullValue, g(25), "B make wins")
equal(findTask(reverseAuto, 2).executions, 10, "B auto makes")
local reverseBuy = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog, inventory = {},
    quotes = reverse, choices = {[200] = {source = "Buy"}}})
equal(reverseBuy.summary.fullValue, g(35), "B forced Buy")

-- C: integer batches permit a mixed craft and purchase.
local mixCatalog = catalog({
    recipe(11, "Alchemy", 510, 10, {{itemID = 511, quantity = 1}}),
    recipe(12, "Tailoring", 512, 1, {{itemID = 510, quantity = 11}}),
})
local mixed = run({rootRecipeId = 12, quantity = 1, catalog = mixCatalog, inventory = {},
    quotes = {[510] = quote(510, 1), [511] = quote(511, 6)}})
equal(mixed.summary.fullValue, g(7), "C mixed optimum")
equal(findTask(mixed, 11).executions, 1, "C one craft")
equal(sourceQuantity(mixed, 510), 1, "C one purchase")
equal(mixed.tree.children[1].source, "Mixed", "C mixed tree")
equal(mixed.tree.fullValue, mixed.summary.fullValue, "C tree and parent cost agree")

-- D/H: additional outputs do not subtract finished stock; stock-up does.
local yieldCatalog = catalog({recipe(21, "Alchemy", 600, 2, {})})
local yieldPlan = run({rootRecipeId = 21, quantity = 5, catalog = yieldCatalog,
    inventory = {[600] = 50}, quotes = {}})
equal(yieldPlan.summary.executions, 3, "D executions")
equal(yieldPlan.summary.output, 6, "D output")
equal(yieldPlan.summary.surplus, 1, "D surplus")
local stockPlan = run({rootRecipeId = 21, quantity = 5, intent = "stockUpTo",
    catalog = yieldCatalog, inventory = {[600] = 2}, committedCoverage = {[600] = 6}, quotes = {}})
equal(#stockPlan.tasks, 0, "H stock-up complete")
equal(#stockPlan.requirements, 0, "H covered stock-up has no purchases")
equal(#stockPlan.allocations, 0, "H covered stock-up does not reserve more bags")
equal(stockPlan.tree.required, 5, "H covered stock-up can display the target")
equal(stockPlan.tree.ownedUsed, 2, "H covered stock-up displays carried units")
equal(stockPlan.tree.committed, 3, "H covered stock-up keeps commitments separate from carried units")

-- E: current-character cross-profession production, alt knowledge excluded.
local crossCatalog = catalog({
    recipe(31, "Alchemy", 700, 1, {{itemID = 701, quantity = 1}}),
    recipe(32, "Tailoring", 702, 1, {{itemID = 700, quantity = 1}}),
})
local crossPlan = run({rootRecipeId = 32, quantity = 1, catalog = crossCatalog,
    inventory = {}, quotes = {[700] = quote(700, 10), [701] = quote(701, 1)}})
yes(findTask(crossPlan, 31), "E Alchemy task exists")
equal(findTask(crossPlan, 32).dependencies[1], findTask(crossPlan, 31).taskId, "E cross profession dependency")
local alt = recipe(31, "Alchemy", 700, 1, {{itemID = 701, quantity = 1}}, "alt")
local altPlan = run({rootRecipeId = 32, quantity = 1, catalog = catalog({alt, crossCatalog.recipesById[32]}),
    inventory = {}, quotes = {[700] = quote(700, 10), [701] = quote(701, 1)}})
equal(findTask(altPlan, 31), nil, "E alt recipe excluded")

-- F: one owned stack and one planned surplus are each consumed at most once.
local sharedCatalog = catalog({
    recipe(41, "Tailoring", 801, 1, {{itemID = 800, quantity = 1}}),
    recipe(42, "Tailoring", 802, 1, {{itemID = 800, quantity = 1}}),
    recipe(43, "Tailoring", 803, 1, {{itemID = 801, quantity = 1}, {itemID = 802, quantity = 1}}),
})
local shared = run({rootRecipeId = 43, quantity = 1, catalog = sharedCatalog,
    inventory = {[800] = 1}, quotes = {[800] = quote(800, 1), [801] = quote(801, 10), [802] = quote(802, 10)}})
equal(sourceQuantity(shared, 800), 1, "F shared input sourced once")
equal(shared.summary.ownedValue, g(1), "F one owned input")
local surplusCatalog = catalog({
    recipe(44, "Alchemy", 804, 2, {{itemID = 805, quantity = 1}}),
    recipe(45, "Tailoring", 806, 1, {{itemID = 804, quantity = 1}, {itemID = 804, quantity = 1}}),
})
local surplus = run({rootRecipeId = 45, quantity = 1, catalog = surplusCatalog,
    inventory = {}, quotes = {[804] = quote(804, 10), [805] = quote(805, 1)}})
equal(findTask(surplus, 44).executions, 1, "F surplus credited once")
equal(sourceQuantity(surplus, 805), 1, "F one reagent for surplus batch")

-- G: owned intermediate terminates its branch but keeps its economic value.
local owned = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {[200] = 10}, quotes = boltQuotes})
equal(owned.summary.fullValue, g(35), "G full value")
equal(owned.summary.additionalCash, g(5), "G additional cash")
equal(owned.summary.ownedValue, g(30), "G owned value")
equal(findTask(owned, 2), nil, "G no hypothetical cloth consumption")
local forcedSkillup = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {[200] = 10}, quotes = boltQuotes, choices = {[200] = {source = "Make"}}})
equal(findTask(forcedSkillup, 2).executions, 10, "G forced Make remains available with owned stock")
local cashPlan = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {[200] = 10}, quotes = boltQuotes, objective = "cash"})
equal(cashPlan.summary.additionalCash, g(5), "G cash objective")
equal(cashPlan.summary.fullValue, g(35), "G cash objective keeps full value")

-- I: an absent or stale quote is unknown, not free or guaranteed profit.
local absent = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {}, quotes = {[100] = boltQuotes[100], [200] = boltQuotes[200]}})
equal(absent.summary.fullValue, nil, "I unknown full value")
equal(absent.summary.additionalCash, nil, "I unknown cash")
local stale = run({rootRecipeId = 3, quantity = 1, catalog = boltCatalog,
    inventory = {}, quotes = {[100] = boltQuotes[100], [200] = boltQuotes[200],
        [400] = {itemID = 400, unitPrice = 0, stale = true}}})
equal(stale.summary.fullValue, nil, "I stale quote unknown")
local projection = Pricing.Project(absent, {saleQuote = quote(300, 100), market = {cutRate = 0.05}})
equal(projection.estimatedProfit, nil, "I no guaranteed profit")
local valued = Pricing.Project(bought, {saleQuote = quote(300, 50),
    market = {cutRate = 0.05, deposit = g(2), depositRefundable = true}})
equal(valued.estimatedProfit, g(12.5), "I refundable deposit not lost")
equal(valued.realizedProfit, nil, "I no realized profit without evidence")

-- J: a conversion cycle terminates; a direct purchase remains viable.
local cycleCatalog = catalog({
    recipe(51, "Alchemy", 901, 1, {{itemID = 902, quantity = 1}}),
    recipe(52, "Alchemy", 902, 1, {{itemID = 901, quantity = 1}}),
})
local cycle = run({rootRecipeId = 51, quantity = 1, catalog = cycleCatalog,
    inventory = {}, quotes = {[901] = quote(901, 10), [902] = quote(902, 5)}})
equal(cycle.summary.fullValue, g(5), "J purchase breaks cycle")
yes(cycle.diagnostics.cycle, "J cycle detected")
equal(cycle.summary.optimality, "incomplete", "J cycle labels comparison")

-- Vendor bundles retain fractional unit values and count unspent units once.
local bundleCatalog = catalog({recipe(61, "Tailoring", 960, 1,
    {{itemID = 961, quantity = 3}, {itemID = 961, quantity = 1}})})
local bundle = run({rootRecipeId = 61, quantity = 1, catalog = bundleCatalog,
    inventory = {}, acquisitions = {[961] = {{itemID = 961, kind = "vendor",
        offerId = "vendor:mock:961", locationKey = "vendor:mock", actorKey = "current",
        bundleSize = 5, bundlePrice = g(4), unit = "item", qualified = true}}}})
equal(sourceQuantity(bundle, 961), 5, "bundle purchased once")
equal(bundle.summary.additionalCash, g(4), "bundle cost paid once")
equal(bundle.summary.fullValue, g(3.2), "value includes the four units consumed instead of the full five-pack")
equal(bundle.tree.fullValue, bundle.summary.fullValue, "bundle tree agrees")
equal(bundle.tree.children[1].fullValue, g(2.4), "the first sibling accounts for three consumed units")
equal(bundle.tree.children[2].fullValue, g(0.8), "the second sibling accounts for one reused unit")

do
    local request = {rootRecipeId = 62, quantity = 1, inventory = {},
        catalog = catalog({recipe(62, "Alchemy", 962, 1, {{itemID = 963, quantity = 2}})}),
        quotes = {[963] = {itemID = 963, unitPrice = 7, unit = "item", estimate = true}},
        vendorEstimates = {[963] = {itemID = 963, unit = "item", source = "vendor", estimate = true,
            bundleSize = 5, bundlePrice = 18, unitPrice = 18 / 5, provenance = "synthetic catalog"}}}
    local value = run(request)
    equal(value.requirements[1].kind, "vendor", "vendor value beats 7 copper at auction")
    equal(value.requirements[1].quantity, 5, "the vendor order still carries the full bundle")
    equal(value.requirements[1].maxTotalPrice, 18, "vendor purchase ceiling uses real bundle cost")
    equal(value.summary.fullValue, 2 * (18 / 5), "two units consume only their portion of the bundle")
    equal(value.summary.additionalCash, 18, "the full vendor bundle still needs to be paid for")
    equal(value.tree.children[1].fullValue, value.summary.fullValue, "nested material and recipe economics agree")
    equal(Pricing.MaterialUnitPrice(value.tree.children[1]), 18 / 5, "vendor card uses consumed quantity")
    request.objective = "cash"
    local cash = run(request)
    equal(cash.requirements[1].kind, "auction", "cash objective prefers 14 copper to the full 18-copper bundle")
    equal(cash.summary.additionalCash, 14, "cash objective preserves the cheaper actual outlay")

    local terms = request.vendorEstimates[963]
    terms.exactQuantity = true
    local exact = run(request)
    equal(exact.requirements[1].kind, "vendor", "exact purchase wins on cash outlay too")
    equal(exact.requirements[1].quantity, 2, "order exactly the two needed items")
    equal(exact.requirements[1].maxTotalPrice, 8, "round the actual two-item purchase to eight copper")
    equal(exact.summary.additionalCash, 8, "record the exact vendor cash cost")

    request.catalog = catalog({recipe(62, "Alchemy", 962, 1, {{itemID = 963, quantity = 1}})})
    exact = run(request)
    equal(exact.requirements[1].quantity, 1, "one potion needs just one vial")
    equal(exact.requirements[1].maxTotalPrice, 4, "round a single vial's price to four copper")
    equal(exact.summary.additionalCash, 4, "a single vial costs four copper at checkout")

    request.acquisitions = {[963] = {{itemID = 963, kind = "vendor", offerId = "vendor:exact:963",
        locationKey = "vendor:exact", actorKey = "current", bundleSize = 5, bundlePrice = 18, unit = "item",
        qualified = true, exactQuantity = true, availableUnits = 1}}}
    request.quantity = 2
    exact = run(request)
    local byKind = {}
    for _, requirement in ipairs(exact.requirements) do byKind[requirement.kind] = requirement end
    equal(byKind.vendor.quantity, 1, "the only vial in finite stock is purchasable")
    equal(byKind.auction.quantity, 1, "the other vial must come from the auction")
    equal(exact.summary.additionalCash, 11, "nonvendor and exact vendor costs add in copper")
end

-- Adapter boundary: the real normalizer's complete cached snapshot can feed
-- the planner without a second profession scan or hand-built recipe IDs.
FluxCraft.state = {characterKey = "synthetic-current", build = 16001}
_G.FluxCraftDB = nil
_G.GetProfessions = function() return 1, 2 end
_G.GetProfessionInfo = function(index)
    if index == 1 then return "Alchemy", nil, nil, nil, nil, nil, 171 end
    return "Tailoring", nil, nil, nil, nil, nil, 197
end
local openProfession = 171
local observedRows = {
        {recipeID = 2001, skillLineID = 171, skillName = "Alchemy", learned = true,
            outputItemID = 990, quantityMin = 1, quantityMax = 1,
            reagents = {{itemID = 989, count = 1}}},
        {recipeID = 2002, skillLineID = 197, skillName = "Tailoring", learned = true,
            outputItemID = 991, quantityMin = 1, quantityMax = 1,
            reagents = {{itemID = 990, count = 1}}},
}
_G.C_TradeSkillUI = {
    GetBaseProfessionInfo = function() return {professionID = openProfession} end,
    IsTradeSkillReady = function() return true end,
    GetRecipeInfo = function(id) return {recipeID = id, learned = true} end,
    GetProfessionInfoByRecipeID = function(id)
        return {professionID = id == 2001 and 171 or 197}
    end,
    GetRecipeSchematic = function(id)
        local row = id == 2001 and observedRows[1] or observedRows[2]
        return {outputItemID = row.outputItemID, quantityMin = 1, quantityMax = 1,
            reagentSlotSchematics = {{quantityRequired = 1,
                reagents = {{itemID = row.reagents[1].itemID}}}}}
    end,
}
_G.Flux = {Inventory = {Professions = {
    ListCachedRecipes = function(professionID)
        local rows = {}
        for _, row in ipairs(observedRows) do
            if row.skillLineID == professionID then rows[#rows + 1] = row end
        end
        return rows
    end,
    GetCompleteness = function() return "cached" end,
}}}
local Catalog = assert(loadfile("FluxCraft/Catalog.lua"))("FluxCraft", FluxCraft)
equal(Catalog.Refresh(), true, "catalog Alchemy session refresh")
openProfession = 197
equal(Catalog.Refresh(), true, "catalog Tailoring session refresh")
local normalized = Catalog.Snapshot()
equal(normalized.recipesById[2001].completeness, "complete", "catalog normalized completeness")
local integrated = run({rootRecipeId = 2002, quantity = 1, catalog = normalized,
    characterKey = "synthetic-current", inventory = {},
    quotes = {[989] = quote(989, 1), [990] = quote(990, 10)}})
equal(findTask(integrated, 2001).professionId, 171, "catalog cross-profession task")
equal(integrated.summary.fullValue, g(1), "catalog planner cost")

do
    local firstSchematic, firstEnum = C_TradeSkillUI.GetRecipeSchematic, Enum
    Enum = {CraftingReagentType = {Basic = 0, Optional = 1},
        TradeskillSlotDataType = {Reagent = 0, ModifiedReagent = 1}}
    local slots = {
        {slotIndex = 8, quantityRequired = 2, reagents = {{itemID = 60}, {itemID = 60}}},
        {slotIndex = 3, quantityRequired = 1, dataSlotType = 1, reagents = {{itemID = 51}, {itemID = 50}}},
        {slotIndex = 4, quantityRequired = 5, reagents = {{itemID = 60}}},
        {slotIndex = 5, reagentType = 1, quantityRequired = 2, reagents = {{itemID = 90}}},
        {slotIndex = 2, quantityRequired = 3, dataSlotType = 1, reagents = {{itemID = 42}, {itemID = 41}}},
        {quantityRequired = 1, reagents = {{itemID = 72}}},
    }
    C_TradeSkillUI.GetRecipeSchematic = function(id)
        local result = firstSchematic(id)
        result.reagentSlotSchematics = slots
        return result
    end
    local numericSorts, order = 0, {}
    local sort = table.sort
    table.sort = function(values, compare)
        if compare == nil and type(values[1]) == "number" then numericSorts = numericSorts + 1 end
        return sort(values, compare)
    end
    local refresh, changed = Catalog.Refresh()
    table.sort = sort
    yes(refresh and changed, "publish changed reagent choices")
    local record = Catalog.Get(2002)
    for index, choice in ipairs(record.reagentChoices) do
        local fields = {}
        for _, reagent in ipairs(choice.reagents) do
            fields[#fields + 1] = ("%d:%d:%d"):format(reagent.itemID, reagent.quantity, reagent.slotIndex)
        end
        order[index] = table.concat(fields, ",")
    end
    equal(table.concat(order, "|"), "60:2:8,50:1:3,60:5:4,41:3:2,72:1:6|60:2:8,50:1:3,60:5:4,42:3:2,72:1:6|60:2:8,51:1:3,60:5:4,41:3:2,72:1:6|60:2:8,51:1:3,60:5:4,42:3:2,72:1:6",
        "recipe slots keep input order and expand only genuine alternatives")
    equal(record.reagents[3].itemID, 60, "shared reagent is canonically sorted")
    equal(record.reagents[3].quantity, 7, "shared reagent quantities are added across slots")
    equal(numericSorts, 2, "only the two branching reagent slots need option sorting")
    local _, refreshed = Catalog.Refresh()
    yes(not refreshed and Catalog.Get(2002) == record, "matching slot observations retain the published recipe")
    slots[3].quantityRequired = 6
    local _, updated = Catalog.Refresh()
    yes(updated and Catalog.Get(2002).revision == record.revision + 1 and record.reagents[3].quantity == 7,
        "changed required quantity revises the recipe without altering old snapshot")
    slots[3].variableQuantities = {[60] = 2}
    Catalog.Refresh()
    equal(Catalog.Get(2002).blocker, FluxCraft.L.catalog.variableReagents, "variable slot keeps its original blocker")
    C_TradeSkillUI.GetRecipeSchematic, Enum = firstSchematic, firstEnum
end

do
    local rejectedItem, wantedItem, common = 77641, 77642, 77643
    local other = {reagents = {{itemID = common, quantity = 1, slotIndex = 5},
        {itemID = rejectedItem, quantity = 2, slotIndex = 8}}}
    local selected = {reagents = {{itemID = common, quantity = 1, slotIndex = 5},
        {itemID = wantedItem, quantity = 2, slotIndex = 8}}}
    local requested = {reagents = {{itemID = common, quantity = 1, slotIndex = 5},
        {itemID = wantedItem, quantity = 2, slotIndex = 8}}}
    local resultRecipe = recipe(18, 171, 77644, 1, selected.reagents)
    resultRecipe.reagentChoices = {other, selected}
    local request = {catalog = {recipesById = {[18] = resultRecipe}}, rootRecipeId = 18,
        characterKey = "current", quantity = 1, bagsOnly = true, inventory = {[common] = 3, [wantedItem] = 6},
        rootReagentChoice = requested}
    local format, rejected = string.format, 0
    string.format = function(pattern, value, ...)
        if pattern == "%q" and value == tostring(rejectedItem) then rejected = rejected + 1 end
        return format(pattern, value, ...)
    end
    local direct = Planner.PreviewDirect(request, 3, requested)
    local planned = Planner.Preview(request)
    string.format = format
    yes(direct and direct.goal.directCraft and direct.tasks[1].executions == 3, "direct craft accepts exact carried allocation")
    equal(planned.status, "ready", "forced choice is ready with exact stock")
    equal(planned.tasks[1].reagentChoice.reagents[2].itemID, wantedItem, "forced choice retains exact item")
    equal(planned.tasks[1].reagentChoice.reagents[2].slotIndex, 8, "forced choice retains exact slot")
    equal(rejected, 0, "different item IDs avoid full reagent signature work")
    requested.reagents[2].quantity = 1
    yes(not Planner.PreviewDirect(request, 3, requested), "same IDs cannot authorize a different quantity")
    equal(Planner.Preview(request).blocker, FluxCraft.L.clients.staleReagents, "changed quantity invalidates exact plan")
    requested.reagents[2].quantity, requested.reagents[2].slotIndex = 2, 9
    yes(not Planner.PreviewDirect(request, 3, requested), "same IDs and quantity cannot authorize another slot")
    equal(Planner.Preview(request).blocker, FluxCraft.L.clients.staleReagents, "changed slot invalidates exact plan")
end

print("FluxCraft planner synthetic fixtures: PASS")
