local setup = dofile("Tests/ui_fixture.lua")
local host, foreign, gamepad = nil, false, false
local handedOff, prepared, outcome, saleIdentity
local priceIsExact = true
InputUtil = {IsGamepadUIEnabled = function() return gamepad end}
C_TradeSkillUI = {IsDataSourceChanging = function() return false end}

local addon, flush, _, events = setup("retail", nil, function(namespace)
    host = ProfessionsFrame
    ProfessionsFrame = nil
    host:SetSize(942, 658)
    host.CraftingPage.CreateButton:SetAlpha(0.75)
    host.CraftingPage.SchematicForm:SetAlpha(0.85)
    namespace.Catalog.IsForeignSession = function() return foreign end
    namespace.Clients.OpenNativeCraftRecipe = function(recipe)
        handedOff = recipe
        return true
    end
    namespace.Clients.PrepareNativeCraftBatch = function(id, amount)
        prepared = {id, amount}
        return amount
    end
    namespace.CraftOutputNative = {GetSelectedOutput = function(id)
        if outcome and outcome.recipeID == id then return outcome end
    end}
    namespace.MarketAdapter = {GetQuote = function(id, identity)
        if id == 110 then
            saleIdentity = identity
            return {itemID = id, unitPrice = 500, unit = "item", variantExact = priceIsExact}
        end
        if id == 321 then return {itemID = id, unitPrice = 20, unit = "item"} end
    end}
end)
local ui = addon.UI
assert(not ui.window, "Retail can load before Blizzard_Professions")

local function fire(event, ...)
    events[event]:Fire("OnEvent", event, ...)
    flush()
end

ProfessionsFrame = host
local page = host.CraftingPage
fire("ADDON_LOADED", "Blizzard_Professions")
assert(ui.window:GetParent() == page and ui.returnButton:GetParent() == page)
assert(ui.returnButton.points.RIGHT[1] == host.MaximizeMinimize, "The toggle stays above the native gear, rank and link row")
assert(ui.saved.nativeMode and not ui.window:IsVisible() and ui.returnButton:IsVisible())
local button = ui.returnButton
fire("TRADE_SKILL_SHOW")
assert(ui.returnButton == button, "Repeated profession events reuse the existing entry point")
button:Fire("OnClick")
flush()
assert(ui.window:IsVisible() and not ui.returnButton:IsVisible() and ui.selectedRecipeId == 11)
assert(ui.graph.frame:IsVisible() and not ui.resizeGrip and not ui.coveredNativeSurface)
assert(host:GetWidth() == 942 and page.SchematicForm:GetAlpha() == 0.85 and page.CreateButton:GetAlpha() == 0.75)

for _, sibling in ipairs({host.SpecPage, host.OrdersPage}) do
    page:Hide()
    sibling:Show()
    assert(sibling:IsVisible() and not ui.window:IsVisible() and not ui.returnButton:IsVisible())
    sibling:Hide()
    page:Show()
    flush()
    assert(ui.window:IsVisible() and host:GetWidth() == 942)
end

page.RecipeList:Hide()
assert(not ui.window:IsVisible() and not ui.returnButton:IsVisible(), "The minimized Recipes page keeps native behavior")
page.RecipeList:Show()
flush()
assert(ui.window:IsVisible())

fire("TRADE_SKILL_DATA_SOURCE_CHANGING")
assert(not ui.window:IsVisible() and not ui.returnButton:IsVisible())
foreign = true
fire("TRADE_SKILL_DATA_SOURCE_CHANGED")
assert(not ui.window:IsVisible() and not ui.returnButton:IsVisible(), "Linked or NPC professions retain their native form")
foreign = false
fire("TRADE_SKILL_DATA_SOURCE_CHANGED")
assert(ui.window:IsVisible())

gamepad = true
fire("INPUT_DEVICE_INTERFACE_TRANSITION")
assert(not ui.window:IsVisible() and not ui.returnButton:IsVisible())
gamepad = false
fire("INPUT_DEVICE_INTERFACE_TRANSITION")
assert(ui.window:IsVisible())

page.SchematicForm.selectedID = 33
local recipe = addon.Catalog.Get(33)
recipe.completeness, recipe.constraints = "partial", nil
events["Professions.RecipeSelected"](page)
flush()
assert(ui.selectedRecipeId == 33, "FlowCraft follows the exact selected native recipe")
assert(not ui.craftOne.enabled, "Unplannable recipes cannot dispatch from the workbench")
assert(ui.emptyPlan:GetText():find(addon.L.classicOutputPerCraft, 1, true),
    "An exact native-only recipe still shows the verified output per craft")
local link = "|Hitem:110:0:0:0:0:0:0:0:0:0:0:0:1:7341|h[Selected quality]|h"
outcome = {recipeID = 33, itemID = 110, hyperlink = link, craftingQuality = 2,
    outputMin = 2, outputMax = 4, qualityGuaranteed = true, concentrationCost = 8,
    reagents = {{itemID = 321, quantity = 4}}}
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
local variant = ui.graph.root
assert(variant.nativePreview and variant.itemLink == link and variant.craftingQuality == 2 and ui.graph.outputAmount == "2")
assert(ui.graph.cards[1].count:GetText() == "2–4" and ui.graph.cards[1].count.points.BOTTOMRIGHT[1] == ui.graph.cards[1].icon,
    "The selected native setup shows its random yield directly on the item icon")
outcome.profile = {bonusKnown = false}
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
assert(ui.graph.cards[1].count:GetText() == "2", "The base maximum does not cap an unverified bonus")
outcome.profile = {bonusKnown = true, bonusPossible = true}
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
assert(ui.graph.cards[1].count:GetText() == "2+", "A verified bonus with an unknown cap uses a plus")
outcome.profile = nil
assert(variant.children[1].required == 4 and variant.children[1].fullValue == 80)
assert(saleIdentity.requireExact and saleIdentity.itemLink == link and ui.graph.outputPrices.auction ~= nil)
assert(not ui.queuePlan.enabled and not ui.craftOne.enabled and recipe.outputLink ~= link,
    "The live quality preview is display-only, and never qualifies the stored plan")
local summary, projected = addon.Pricing.GetSelectedCraftProjection(outcome)
assert(summary.output == 2 and projected.estimatedProfit == 870,
    "Price the true output variant using the guaranteed item count, with the normal AH cut")
priceIsExact = false
summary, projected = addon.Pricing.GetSelectedCraftProjection(outcome)
assert(summary.fullValue == 80 and projected == nil, "An inexact item-ID fallback cannot price a selected variant")
priceIsExact, outcome.distinctQualityItemID = true, true
summary, projected = addon.Pricing.GetSelectedCraftProjection(outcome)
assert(projected.estimatedProfit == 870 and saleIdentity == link, "Distinct tiers still use the full selected item link")
outcome.reagents = nil
summary, projected = addon.Pricing.GetSelectedCraftProjection(outcome)
assert(not summary.valueKnown and projected.estimatedGrossSaleProceeds == 1000 and projected.estimatedProfit == nil,
    "Without a verified allocation, display sale value without a profit estimate")
outcome.qualityGuaranteed = nil
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
assert(ui.graph.root.itemLink == link and ui.graph.outputPrices.auction == nil,
    "A predicted quality can be displayed without counting on its sale price")
do
    outcome.reagents = {{itemID = 321, quantity = 4}}
    outcome.outputMax = 2
    outcome.profile = {outputMin = 2, outputMax = 2, bonusKnown = true, bonusPossible = true,
        chance = 0.25, extraMin = 2, extraMax = 2, possibleOutputMax = 4}
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    local detail = ui.planExpectedDetail
    assert(detail and detail:find(addon.L.planExpectedOutput:format(2.5), 1, true)
        and detail:find(addon.L.planExpectedCost:format(addon.Pricing.FormatCopper(32)), 1, true)
        and ui.graph.outputPrices.auction == nil and not ui.queuePlan.enabled,
        "A selected native result keeps its verified average yield and cost without an auction projection")
    outcome.reagents, outcome.outputMax, outcome.profile = nil, 4, nil
end
do
    local oldTooltip, oldBatch = GameTooltip, addon.Catalog.GetLastNativeCraftBatch
    local selectedLink = "|Hitem:111|h[Selected higher quality]|h"
    outcome.itemID, outcome.hyperlink = 111, selectedLink
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    assert(ui.graph.root.itemID == 111 and recipe.outputItemID == 110)
    addon.Catalog.GetLastNativeCraftBatch = function(id, itemID, level, itemLink, rank)
        assert(id == 33 and itemID == 111 and level == nil and itemLink == selectedLink and rank == 2,
            "the selected variant requests its item, exact link and rank")
        return {quantity = 3, casts = 2, outputs = {{kind = "item", id = 111, quantity = 3, craftingQuality = 2}}}
    end
    local tip = {lines = {}, SetOwner = function() end, SetHyperlink = function(self, itemLink) self.link = itemLink end,
        AddLine = function(self, line) self.lines[#self.lines + 1] = line end,
        Show = function() end, Hide = function() end}
    GameTooltip = tip
    ui.graph.cards[1]:Fire("OnEnter")
    local shown = table.concat(tip.lines, "\n")
    assert(tip.link == selectedLink and shown:find(addon.L.craftOutputLastNativeBatch:format(3, 2), 1, true)
        and shown:find("(quality 2)", 1, true), "the selected variant shows the previous batch at that exact rank")
    ui.graph.cards[1]:Fire("OnLeave")
    GameTooltip, addon.Catalog.GetLastNativeCraftBatch = oldTooltip, oldBatch
end
outcome = {recipeID = 33, recipeLevel = 2, itemID = 111, outputMin = 3, outputMax = 5,
    hyperlink = "|Hitem:111:0:0:2|h[Selected item level]|h",
    reagents = {{itemID = 321, quantity = 7}}}
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
assert(ui.graph.root.recipeLevel == 2 and ui.graph.cards[1].count:GetText() == "3–5"
    and ui.graph.root.children[1].required == 7 and recipe.outputItemID == 110 and not ui.queuePlan.enabled,
    "the selected level shows its own output and materials while the level-specific order is native only")
do
    local oldTooltip, oldBatch = GameTooltip, addon.Catalog.GetLastNativeCraftBatch
    addon.Catalog.GetLastNativeCraftBatch = function(id, itemID, level, itemLink)
        assert(id == 33 and itemID == 111 and level == 2 and itemLink == outcome.hyperlink,
            "FlowCraft previews request the last batch for the exact selected level and link")
        return {quantity = 9, casts = 2}
    end
    local tip = {lines = {}, SetOwner = function() end, SetHyperlink = function(self, itemLink) self.link = itemLink end,
        AddLine = function(self, line) self.lines[#self.lines + 1] = line end,
        Show = function() end, Hide = function() end}
    GameTooltip = tip
    ui.graph.cards[1]:Fire("OnEnter")
    assert(tip.link == outcome.hyperlink
        and table.concat(tip.lines, "\n"):find(addon.L.craftOutputLastNativeBatch:format(9, 2), 1, true))
    ui.graph.cards[1]:Fire("OnLeave")
    local oldQualityText = addon.CraftOutputNative.LeveledQualityText
    addon.CraftOutputNative.LeveledQualityText = function(selection)
        assert(selection.recipeLevel == 2 and selection.hyperlink == outcome.hyperlink)
        return addon.L.craftOutputProjectedQuality:format(selection.craftingQuality, selection.hyperlink)
    end
    outcome.hasLeveledQualities, outcome.craftingQuality = true, 2
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    tip.lines = {}
    ui.graph.cards[1]:Fire("OnEnter")
    assert(table.concat(tip.lines, "\n"):find(addon.L.craftOutputProjectedQuality:format(2, outcome.hyperlink), 1, true)
        and not ui.graph.outputPrices.auction and not ui.queuePlan.enabled,
        "FlowCraft shows a projected quality at its selected level without counting on a sale or a fixed-quality order")
    ui.graph.cards[1]:Fire("OnLeave")
    outcome.hasLeveledQualities, outcome.craftingQuality = nil, nil
    addon.CraftOutputNative.LeveledQualityText = oldQualityText
    GameTooltip, addon.Catalog.GetLastNativeCraftBatch = oldTooltip, oldBatch
end
do
    local catalog = addon.Catalog.Snapshot()
    local levelID = "level:33:2"
    local level = {id = levelID, recipeID = 33, recipeLevel = 2, professionId = recipe.professionId,
        characterKey = addon.state.characterKey, build = addon.state.build, name = "Fixture recipe (level 2)",
        outputKind = "item", outputItemID = 111, outputLink = "|Hitem:111:0:0:0|h[Selected level]|h",
        learned = true, completeness = "complete", yield = 3, yieldMax = 5, revision = 1,
        reagents = {{itemID = 321, quantity = 7}},
        reagentChoices = {{reagents = {{itemID = 321, quantity = 7, slotIndex = 1}}}}}
    catalog.recipesById[levelID] = level
    local originalQuotes = addon.MarketAdapter.QuoteItems
    local exactIdentity
    addon.MarketAdapter.QuoteItems = function(_, links)
        if links and links[level.outputItemID] then exactIdentity = links[level.outputItemID] end
        return {[321] = {itemID = 321, unitPrice = 20}, [111] = {itemID = 111, unitPrice = 500}}, {}
    end
    addon.Catalog.ObserveSelectedRecipeLevel = function(id, expectedLevel)
        if id == 33 and outcome and outcome.recipeLevel == 2 and (not expectedLevel or expectedLevel == 2) then return level end
    end
    ui.saved.quantityMode, ui.saved.intent = "Crafts", "additional"
    ui.quantity:SetText("2")
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    flush()
    local planned = assert(ui.preview)
    assert(planned.rootRecipeId == levelID and planned.summary.executions == 2 and planned.summary.output == 6
        and ui.graph.cards[1].count:GetText() == "6–10" and ui.queuePlan.enabled
        and exactIdentity.requireExact and exactIdentity.itemLink == level.outputLink
        and not ui.context.projection.estimatedGrossSaleProceeds,
        "FlowCraft queues the selected level's minimum and suppresses generic item-ID sale pricing")
    ui.queuePlan:Fire("OnClick")
    local queued = assert(ui.job)
    local rootTask = queued.tasks[#queued.tasks]
    assert(queued.rootRecipeId == levelID and rootTask.recipeLevel == 2 and rootTask.nativeRecipeID == 33
        and rootTask.outputItemID == 111 and rootTask.executions == 2 and rootTask.inputs[1].quantity == 14)

    -- Same item ID, separate native variants, and one item-ID-only reservation.
    local inventory = addon.InventoryAdapter
    local originalSnapshot = inventory.Snapshot
    local levelOneID, consumerID = "level:33:1", 7033
    local levelOne = {
        id = levelOneID, recipeID = 33, recipeLevel = 1, professionId = recipe.professionId,
        characterKey = level.characterKey, build = level.build, name = "Fixture recipe (level 1)",
        outputKind = "item", outputItemID = 111, outputLink = "|Hitem:111:0:0:1|h[First level]|h",
        learned = true, completeness = "complete", yield = 1, reagents = {{itemID = 321, quantity = 4}},
    }
    catalog.recipesById[levelOneID] = levelOne
    catalog.recipesById[consumerID] = {
        id = consumerID, recipeID = consumerID, professionId = recipe.professionId,
        characterKey = level.characterKey, name = "Uses the same item ID",
        outputKind = "item", outputItemID = 112, learned = true, completeness = "complete", yield = 1,
        reagents = {{itemID = 111, quantity = 1}},
    }
    local exactInventory = {}
    assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", exactInventory)
    inventory.CraftVariantKey = exactInventory.InventoryAdapter.CraftVariantKey
    local variant, exactCarried = assert(inventory.CraftVariantKey(111, level.outputLink)), 2
    inventory.Snapshot = function() return {[111] = 10, [321] = 100} end
    inventory.CountVariant = function(itemID, key)
        if itemID == 111 and key == variant then return exactCarried end
    end
    local function queue(recipeID, quantity)
        return assert(addon.Queue.AcceptCurrent(function()
            return addon.Logistics.Preview({recipeId = recipeID, quantity = quantity}, catalog)
        end))
    end
    local wrongLevel = queue(levelOneID, 1)
    local matching = queue(levelID, 3)
    local consumer = queue(consumerID, 1)
    assert(wrongLevel.goal.outputVariant ~= variant and matching.goal.outputVariant == variant
        and not queued.goal.outputVariant and consumer.reservations["111"] == 1)

    ui.job = nil
    ui.saved.quantityMode, ui.saved.intent = "Items", "stockUpTo"
    ui.quantity:SetText("7")
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    flush()
    local stock = assert(ui.preview)
    assert(stock.goal.intent == "stockUpTo" and stock.goal.outputVariant == variant
        and stock.summary.requested == 3 and stock.summary.executions == 1
        and stock.tasks[1].recipeLevel == 2 and stock.tasks[1].inputs[1].quantity == 7 and ui.queuePlan.enabled,
        "Only one unreserved exact-level bag item and three exact pending items cover the stock target")
    ui.queuePlan:Fire("OnClick")
    local stockJob = assert(ui.job)
    assert(stockJob.goal.intent == "stockUpTo" and stockJob.goal.outputVariant == variant
        and stockJob.tasks[1].recipeLevel == 2 and stockJob.tasks[1].executions == 1)

    local function stockPreview(quantity, destination, replaces)
        return addon.Logistics.Preview({recipeId = levelID, quantity = quantity, intent = "stockUpTo",
            destination = destination, replaces = replaces}, catalog)
    end
    local covered = assert(stockPreview(7))
    assert(covered.summary.requested == 0 and covered.tree.ownedUsed == 1 and covered.tree.committed == 6)
    assert(stockPreview(7, nil, stockJob).summary.requested == 3, "A replacement does not credit its own pending cast")
    local remote, remoteReason = stockPreview(7, {actorKey = "other", locationKey = "bags"})
    assert(not remote and remoteReason == addon.L.catalog.levelAdditional)
    local bank, bankReason = stockPreview(7, {actorKey = level.characterKey, locationKey = "bank"})
    assert(not bank and bankReason == addon.L.catalog.levelAdditional)
    exactCarried = nil
    local uncertain, reason = stockPreview(7)
    assert(not uncertain and reason == addon.L.catalog.levelStockUnverified,
        "Generic same-ID counts cannot qualify an unavailable exact bag observation")

    inventory.Snapshot, inventory.CraftVariantKey, inventory.CountVariant = originalSnapshot, nil, nil
    catalog.recipesById[levelOneID], catalog.recipesById[consumerID] = nil, nil
    ui.job, outcome = nil, nil
    addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
    flush()
    addon.Catalog.ObserveSelectedRecipeLevel = nil
    addon.MarketAdapter.QuoteItems = originalQuotes
    catalog.recipesById[levelID] = nil
    ui.saved.quantityMode, ui.saved.intent = "Items", "additional"
end
outcome = nil
addon:Emit("NATIVE_OUTPUT_CHANGED", 33)
assert(ui.graph.root == nil and ui.emptyPlan:IsShown(), "A cleared native setup removes the previous variant")

assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", addon)
local mapID, lastReceipt = 198, nil
C_Map = {GetBestMapForUnit = function() return mapID end}
addon.Catalog.GetLastVariableCraftOutput = function(id) if id == 78866 then return lastReceipt end end
local living = {id = 78866, recipeID = 78866, name = "Living Elements", learned = true, professionId = 171,
    outputKind = "special", completeness = "partial", blocker = addon.L.catalog.nativeOnly}
addon.Catalog.Snapshot().recipesById[78866] = living
local previousProfession = addon.Clients.CurrentProfessionID
addon.Clients.CurrentProfessionID = function() return 171 end
ui.professionID, page.SchematicForm.selectedID = 171, 78866
events["Professions.RecipeSelected"](page)
flush()
assert(ui.emptyPlan:GetText():find("Volatile Fire", 1, true) and not ui.graph.root)
assert(not ui.quantity:IsShown() and not ui.queuePlan.enabled and not ui.craftOne.enabled)
mapID = 207
fire("ZONE_CHANGED_NEW_AREA")
assert(ui.emptyPlan:GetText():find("Volatile Earth", 1, true) and not ui.emptyPlan:GetText():find("Volatile Fire", 1, true))
lastReceipt = {outputs = {{kind = "item", id = 52325, quantity = 14}}}
addon:Emit("VARIABLE_CRAFT_OUTPUT_CHANGED", 78866)
assert(ui.emptyPlan:GetText():find("Last recorded craft output", 1, true) and not ui.graph.root)

local crystal = {id = 169092, recipeID = 169092, name = "Temporal Crystal", learned = true, professionId = 333,
    outputKind = "special", completeness = "partial", blocker = addon.L.catalog.nativeOnly}
addon.Catalog.Snapshot().recipesById[crystal.id] = crystal
local locationReceiptLookup = addon.Catalog.GetLastVariableCraftOutput
addon.Catalog.GetLastVariableCraftOutput = function(id)
    if id == crystal.id then return {outputs = {{kind = "item", id = 115504, quantity = 4}}} end
    return locationReceiptLookup(id)
end
C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
    if id == crystal.id then return {professionID = 2488, parentProfessionID = 333, skillLevel = 25, maxSkillLevel = 100} end
end
addon.Clients.CurrentProfessionID = function() return 333 end
ui.professionID, page.SchematicForm.selectedID = 333, crystal.id
events["Professions.RecipeSelected"](page)
flush()
local crystalText = ui.emptyPlan:GetText()
assert(crystalText:find("Possible results: Temporal Crystal, Fractured Temporal Crystal", 1, true)
    and crystalText:find("4 × Fractured Temporal Crystal", 1, true) and crystalText:find("25/100", 1, true))
assert(not ui.graph.root and not ui.queuePlan.enabled and not ui.quantity:IsShown())
addon.Clients.CurrentProfessionID = function() return 171 end
ui.professionID = 171

local salvage = {id = 430315, recipeID = 430315, name = "Thaumaturgy", learned = true, professionId = 171,
    outputKind = "special", targetedSalvage = true, completeness = "partial", blocker = addon.L.catalog.nativeOnly}
addon.Catalog.Snapshot().recipesById[salvage.id] = salvage
local allocation, salvageReceipt
addon.CraftOutputNative.GetSelectedSalvageOutput = function(id)
    if id == salvage.id then return allocation end
end
addon.Catalog.GetLastSalvageOutput = function(id, input)
    if id == salvage.id and input == 210930 then return salvageReceipt end
end
C_Item = {GetItemNameByID = function(id) return ({[210930] = "Bismuth", [210931] = "Bismuth rank 2"})[id] end}
page.SchematicForm.selectedID = salvage.id
events["Professions.RecipeSelected"](page)
flush()
assert(ui.emptyPlan:GetText():find(addon.L.craftOutputSelectSalvage, 1, true) and not ui.quantity:IsShown())
allocation = {recipeID = salvage.id, inputItemID = 210930, inputQuantity = 20,
    bonus = {family = "volatile", effects = {
        {kind = "family-transmutagen", itemID = 211803, guaranteed = true},
        {kind = "gleaming-transmutagen", itemID = 211805, guaranteed = false},
    }}}
addon:Emit("NATIVE_OUTPUT_CHANGED", salvage.id)
local preview = ui.emptyPlan:GetText()
assert(preview:find("20 × Bismuth", 1, true) and preview:find("Mercurial Transmutagen (guaranteed perk trigger)", 1, true)
    and preview:find("Gleaming Transmutagen (chance)", 1, true) and not ui.graph.root and not ui.queuePlan.enabled)
salvageReceipt = {inputItemID = 210930, outputs = {{kind = "item", id = 211803, quantity = 6}}}
addon:Emit("VARIABLE_CRAFT_OUTPUT_CHANGED", salvage.id)
assert(ui.emptyPlan:GetText():find("6 × Mercurial Transmutagen", 1, true))
allocation.inputItemID, allocation.bonus = 210931, nil
addon:Emit("NATIVE_OUTPUT_CHANGED", salvage.id)
assert(ui.emptyPlan:GetText():find("Bismuth rank 2", 1, true)
    and not ui.emptyPlan:GetText():find("6 × Mercurial Transmutagen", 1, true), "receipts use the exact material quality")

do
    local originalTarget = addon.enchantingTarget
    addon.enchantingTarget = "retail"
    assert(loadfile("FluxCraft/CraftOutputDisenchant.lua"))("FluxLogistics", addon)
    addon.enchantingTarget = originalTarget
    local shatter = {id = 1280394, recipeID = 1280394, name = "Radiant Shatter", learned = true, professionId = 333,
        outputKind = "special", targetedSalvage = true, completeness = "partial", blocker = addon.L.catalog.nativeOnly}
    addon.Catalog.Snapshot().recipesById[shatter.id] = shatter
    local previousSelection = addon.CraftOutputNative.GetSelectedSalvageOutput
    local input = 243602
    addon.CraftOutputNative.GetSelectedSalvageOutput = function(id)
        if id ~= shatter.id then return previousSelection(id) end
        return {recipeID = id, inputItemID = input, inputQuantity = 1,
            bonus = addon.CraftOutputDisenchant.ReadShatter(id, input)}
    end
    addon.Clients.CurrentProfessionID = function() return 333 end
    ui.professionID, page.SchematicForm.selectedID = 333, shatter.id
    events["Professions.RecipeSelected"](page)
    flush()
    local preview = ui.emptyPlan:GetText()
    assert(preview:find("1 × Radiant Shard", 1, true) and preview:find("3 × Eversinging Dust", 1, true)
        and preview:find(addon.L.craftOutputShatterExactQuality:format(1), 1, true)
        and not ui.queuePlan.enabled)
    input = 243603
    addon:Emit("NATIVE_OUTPUT_CHANGED", shatter.id)
    local higher = ui.emptyPlan:GetText()
    assert(higher:find("3 × Eversinging Dust", 1, true)
        and higher:find(addon.L.craftOutputShatterQualityCap:format(2), 1, true),
        "a higher-grade input keeps the three-item yield and shows the cap without presuming a result grade")
    addon.CraftOutputNative.GetSelectedSalvageOutput = previousSelection
end

addon.Clients.CurrentProfessionID = previousProfession
ui.professionID, page.SchematicForm.selectedID = 5, 33
events["Professions.RecipeSelected"](page)
flush()
assert(ui.quantity:IsShown(), "returning to a fixed-output recipe restores the quantity controls")

assert(ui.ShowNative(recipe) and handedOff == recipe)
assert(ui.saved.nativeMode and not ui.window:IsVisible() and ui.returnButton:IsVisible())

recipe.completeness = "complete"
local accepted, amount = ui.RevealNativeCraft(33, 2)
assert(accepted and amount == 2 and prepared[1] == 33 and prepared[2] == 2)
assert(ui.nativeCraftHint:IsVisible() and page.CreateButton:IsVisible(), "Batch guidance leaves the native Create button accessible")
assert(page.SchematicForm:GetAlpha() == 0.85 and page.CreateButton:GetAlpha() == 0.75)
print("Retail FlowCraft entry point, recipe selection, and native page isolation passed")
