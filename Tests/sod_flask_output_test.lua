local FC = {target = "era", enchantingTarget = "era"}
GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
UnitGUID = function() return "Player-fixture" end
local season, mixology, transmutation = 2, true, true
C_Seasons = {GetActiveSeason = function() return season end}
C_QuestLog = {IsQuestFlaggedCompleted = function(id)
    return id == 82090 and mixology or id == 82089 and transmutation or false
end}

GetSpellInfo = function(id)
    if id == 2259 or id == 11611 then return "Alchemie" end
    if id == 3908 or id == 12180 then return "Schneiderei" end
    if id == 4036 or id == 12656 then return "Ingenieurskunst" end
end
GetNumSpellTabs = function() return 1 end
GetSpellTabInfo = function() return "General", nil, 0, 1 end
GetSpellBookItemInfo = function() return "SPELL", 11611 end
GetSpellBookItemName = function() return "Alchemie" end
TradeSkillFrame = {IsShown = function() return true end, IsVisible = function() return true end}
GetTradeSkillLine = function() return "Alchemie", 300, 300 end
GetTradeSkillInfo = function() return "Flask of Ancient Knowledge", "optimal" end
GetNumTradeSkills = function() return 1 end
GetTradeSkillSelectionIndex = function() return 1 end
GetTradeSkillNumMade = function() return 1, 1 end
GetTradeSkillItemLink = function() return "|Hitem:233964|h[Flask of Ancient Knowledge]|h" end
C_Item = {GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 0, 0 end}
local ingredients, reagents = {8925, 13512, 16203, 234011}, {}
GetTradeSkillNumReagents = function() return #ingredients end
GetTradeSkillReagentInfo = function() return "reagent", nil, 1 end
GetTradeSkillReagentItemLink = function(_, index) return "|Hitem:" .. ingredients[index] .. "|h[reagent]|h" end
for i, item in ipairs(ingredients) do reagents[i] = {itemID = item, quantity = 1} end
Flux = {Inventory = {Professions = {ListCachedRecipes = function(id)
    if id ~= 11611 and id ~= "Alchemie" then return {} end
    return {{legacy = true, recipeID = 1, skillName = "Alchemie", name = "Flask of Ancient Knowledge",
        outputItemID = 233964, quantityMin = 1, quantityMax = 1, reagents = reagents}}, "complete"
end}}}

for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog", "Clients", "Graph", "RecipeList"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
_G.FluxCraft = FC
dofile("FluxCraft/Planner.lua")
assert(FC.Clients.ProfessionSkillLineID(11611, "Alchemie") == 171)
assert(FC.Clients.ProfessionSkillLineID(12180, "Schneiderei") == 197,
    "other ranked profession IDs use the same localized skill-line resolver")

local id = "legacy:fp:11611:233964:1:1:8925x1:13512x1:16203x1:234011x1"
local oldID = "legacy:fp:11611:233964:2:2:8925x1:13512x1:16203x1:234011x1"
local old = {id = oldID, name = "Flask of Ancient Knowledge", legacy = true, professionId = 11611,
    legacyFingerprint = "233964:2:2:8925x1:13512x1:16203x1:234011x1",
    professionName = "Alchemie", outputItemID = 233964, outputKind = "item", yield = 2, yieldMin = 2,
    yieldMax = 2, learned = true, reagents = reagents}
local build = {professions = {["11611"] = {id = 11611, name = "Alchemie", recipesById = {[oldID] = old}}}}
FluxLogisticsDB = {catalog = {characters = {["Player-fixture"] = {builds = {[11509] = build}}}}}

FC.Catalog.RefreshStoredOutput()
assert(FC.Catalog.Get(oldID).yield == 2 and FC.Catalog.Get(oldID).yieldMax == 5,
    "previously saved recipe identities obtain the same verified mastery")
assert(FC.Catalog.ResolveLive(FC.Catalog.Get(oldID)) == 1, "an older queue can still resolve the recipe's live row")
ingredients[4] = 234012
assert(not FC.Catalog.ResolveLive(FC.Catalog.Get(oldID)), "a different reagent fingerprint is never substituted")
ingredients[4] = 234011
assert(FC.Catalog.Refresh())
local snapshot = FC.Catalog.Snapshot()
local recipe = assert(snapshot.recipesById[id])
local function displayedRows(metadata)
    return FC.RecipeList.Select(FC.Catalog.Snapshot(), 11611, {}, metadata or {}, function(row) return row.name end, {[id] = 4})
end
local shown = displayedRows()
assert(snapshot.classicRecipeAliases[oldID] == id and #shown == 1 and shown[1].recipe == recipe
    and shown[1].available == 4 and FC.Catalog.ResolveLive(FC.Catalog.Get(oldID)) == 1,
    "only the currently observed yield identity should appear while the earlier ID remains executable")
assert(recipe.professionId == 11611 and recipe.professionSkillLineID == 171
    and recipe.yield == 2 and recipe.yieldMax == 5 and recipe.outputProfile.masteryQuestID == 82090)
local _, selected = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
assert(selected.id == id and selected.yieldMin == 2 and selected.yieldMax == 5)
local plan = FC.Planner.Preview({rootRecipeId = id, quantity = 1, characterKey = "Player-fixture", catalog = snapshot,
    inventory = {[8925] = 4, [13512] = 4, [16203] = 4, [234011] = 4}})
assert(plan.summary.output == 2 and plan.tasks[1].executions == 1)
assert(FC.CraftOutput.RecipeRangeText(recipe) == FC.L.recipeOutputRange:format("2–5"))
assert(FC.Graph.OutputAmount(nil, plan.summary) == "2")

do
    local originalBuild = GetBuildInfo
    local engineering = {
        {435964, 215127, 2, 5}, {435966, 215168, 2, 5},
        {1226206, 238737, 2, 4}, {1226207, 238734, 1, 2},
        {1226208, 238735, 1, 2}, {1226209, 238736, 1, 2},
    }
    for _, row in ipairs(engineering) do
        local spellID, itemID, minimum, maximum = (table.unpack or unpack)(row)
        local formula = {legacy = true, legacySpellID = spellID, outputItemID = itemID, outputKind = "item",
            professionId = 202, yield = 1}
        local output = FC.CraftOutput
        local profile = assert(output.Resolve(formula))
        assert(profile.outputMin == minimum and profile.outputMax == maximum
            and profile.possibleOutputMax == maximum and not profile.chance and not profile.masteryActive)
        formula.yield = nil
        profile = assert(output.Resolve(formula))
        assert(profile.baseOutputMin == minimum and profile.baseOutputMax == maximum,
            "An exact seasonal Engineering recipe recovers both missing native counts")
        formula.learned = false
        assert(not output.ReadVerifiedStockYield(formula))
        formula.learned = nil
        assert(not output.Resolve(formula, {foreign = true}))
        formula.legacySpellID = nil
        assert(not output.ReadVerifiedStockYield(formula), "A missing count requires an explicit recipe link")
        formula.yield = 1
        assert(output.Resolve(formula).outputMax == maximum, "A unique local item can identify the linkless formula")
        formula.legacySpellID = spellID + 10
        assert(output.Resolve(formula).outputMax == 1, "An unrelated linked spell cannot borrow this output")
        formula.legacySpellID, formula.professionId = spellID, 171
        formula.professionSkillLineID = 202
        assert(output.Resolve(formula).outputMax == 1, "Contradictory profession identity cannot supply an output")
        formula.professionId, formula.professionSkillLineID = 12656, nil
        assert(output.Resolve(formula).outputMax == maximum, "The learned Artisan Engineering opener qualifies")
        formula.yield, formula.yieldMax = minimum, maximum
        assert(output.Resolve(formula).possibleOutputMax == maximum, "An existing native range is not added twice")
        formula.yieldMax = maximum + 1
        assert(output.Resolve(formula).outputMax == maximum + 1, "A wider native result range is preserved")
        formula.yield, formula.yieldMax = 1, nil
        assert(output.Resolve(formula, {foreign = true}).outputMax == 1)
        season = 0
        assert(output.Resolve(formula).outputMax == 1, "Ordinary Era must not inherit seasonal outputs")
        season = 2
        GetBuildInfo = function() return "1.15.9", "70577", "", 11509 end
        assert(output.Resolve(formula).outputMax == 1, "Unverified client builds preserve the native result")
        GetBuildInfo = originalBuild
    end
end

local function seasonal(item, raw)
    return {legacy = true, professionId = 11611, professionName = "Alchemie", outputItemID = item,
        outputKind = "item", yield = raw, yieldMax = raw}
end
assert(FC.CraftOutput.Resolve(seasonal(215162, 5)).outputMin == 6)
local discolored = seasonal(241650, 2)
discolored.name, discolored.yieldMax = "Major Discolored Healing Potion", 4
local mixedDiscolored = FC.CraftOutput.Resolve(discolored)
assert(mixedDiscolored.outputMin == 3 and mixedDiscolored.outputMax == 5 and not mixedDiscolored.possibleOutputMax)
assert(FC.CraftOutput.Resolve(seasonal(12360, 1)).outputMin == 2, "Master of Transmutation uses the same ranked ID")
assert(FC.CraftOutput.Resolve(seasonal(222952, 1)).outputMin == 1, "reusable quest flasks do not become two items")

SmartCraftCostClassic = {ADDON_NAME = "AlchemyOutputFix", VERSION = "2.0", _numMadeHooked = true}
local doubledDiscolored = seasonal(241650, 4)
doubledDiscolored.name, doubledDiscolored.yieldMax = discolored.name, 8
local doubledIrradiated = seasonal(215162, 10)
doubledIrradiated.name = "Mildly Irradiated Rejuvenation Potion"
local irradiatedOutput = FC.CraftOutput.Resolve(doubledIrradiated)
assert(irradiatedOutput.baseOutputMin == 5 and irradiatedOutput.outputMin == 6)
assert(FC.CraftOutput.Resolve(doubledDiscolored).outputMax == 5)
local doubledFlask = seasonal(233964, 4)
doubledFlask.name, doubledFlask.yieldMax = "Flask of Ancient Knowledge", 10
local adjustedFlask = FC.CraftOutput.Resolve(doubledFlask)
assert(adjustedFlask.outputMin == 2 and adjustedFlask.possibleOutputMax == 5)
doubledIrradiated.yield, doubledIrradiated.yieldMax = 12, 12
assert(FC.CraftOutput.Resolve(doubledIrradiated).outputMin == 6, "recognize an already adjusted base doubled by the reference addon")
mixology = false
assert(FC.CraftOutput.Resolve(doubledDiscolored).outputMin == 2 and FC.CraftOutput.Resolve(doubledDiscolored).outputMax == 4)
local doubledStandard = seasonal(13446, 2)
doubledStandard.name = "Major Healing Potion"
assert(FC.CraftOutput.Resolve(doubledStandard).outputMin == 1, "the reference addon does not confer Mixology")
mixology = true
do
    local originalInfo, originalQuantity, originalLink = GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink
    local originalSpell, originalBuild = GetTradeSkillRecipeLink, GetBuildInfo
    local rawMin, rawMax, spell = 4, 8, 1231583
    GetTradeSkillInfo = function() return discolored.name, "optimal" end
    GetTradeSkillNumMade = function() return rawMin, rawMax end
    GetTradeSkillItemLink = function() return "|Hitem:241650|h[Major Discolored Healing Potion]|h" end
    GetTradeSkillRecipeLink = function() return "|Henchant:" .. spell .. "|h[Major Discolored Healing Potion]|h" end
    local _, potionRecipe = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
    assert(potionRecipe.outputProfile.baseOutputMin == 2 and potionRecipe.outputProfile.baseOutputMax == 4
        and potionRecipe.yieldMin == 3 and potionRecipe.yieldMax == 5,
        "the owned legacy recipe uses the corrected base while the reference hook is running")
    local function expectSelectedRange(minimum, maximum)
        local _, selectedPotion = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        assert(selectedPotion.yieldMin == minimum and selectedPotion.yieldMax == maximum)
    end
    mixology, rawMax = false, 4
    expectSelectedRange(2, 4) -- The reference wrapper sees (2, nil) and returns (4, 4).
    mixology, rawMin, rawMax = true, 6, 6
    expectSelectedRange(3, 5) -- The wrapper can also see the already-adjusted native minimum.
    rawMin, rawMax = 4, 12
    expectSelectedRange(4, 12)
    rawMin, rawMax = 6, 6
    spell = 1231584
    expectSelectedRange(6, 6)
    spell = 1231583
    GetBuildInfo = function() return "1.15.9", "70577", "", 11509 end
    expectSelectedRange(6, 6)
    GetBuildInfo = originalBuild
    local activeHook = SmartCraftCostClassic
    SmartCraftCostClassic = nil
    expectSelectedRange(6, 6)
    SmartCraftCostClassic = activeHook
    GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink = originalInfo, originalQuantity, originalLink
    GetTradeSkillRecipeLink = originalSpell
end
SmartCraftCostClassic = nil

do
    local originalInfo, originalQuantity, originalItem, originalLink =
        GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink, GetTradeSkillRecipeLink
    local spellID, itemID, name
    GetTradeSkillInfo = function() return name, "optimal" end
    GetTradeSkillNumMade = function() end
    GetTradeSkillItemLink = function() return ("|Hitem:%d|h[%s]|h"):format(itemID, name) end
    GetTradeSkillRecipeLink = function() return ("|Henchant:%d|h[%s]|h"):format(spellID, name) end
    for _, row in ipairs({
        {1231583, 241650, "Major Discolored Healing Potion", 2, 4},
        {435971, 215162, "Mildly Irradiated Rejuvenation Potion", 5, 5},
        {1213544, 233966, "Flask of Unyielding Sorrow", 1, 1, 5},
        {1213546, 233964, "Flask of Ancient Knowledge", 1, 1, 5},
        {1213548, 233965, "Flask of the Old Gods", 1, 1, 5},
        {1213552, 233962, "Flask of Madness", 1, 1, 5},
        {17637, 13512, "Flask of Supreme Power", 1, 1, 5, true},
    }) do
        spellID, itemID, name = row[1], row[2], row[3]
        local _, selectedPotion = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        assert(selectedPotion and selectedPotion.legacySpellID == spellID)
        assert(selectedPotion.outputProfile.baseOutputMin == row[4] and selectedPotion.outputProfile.baseOutputMax == row[5]
            and selectedPotion.yieldMin == row[4] + 1 and selectedPotion.yieldMax == (row[6] or row[5] + 1),
            "Catalog recovers the exact SoD consumable base before applying the current character's mastery")
        mixology = false
        local _, unmastered = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        assert(unmastered.yieldMin == row[4] and unmastered.yieldMax == row[5])
        mixology = true
        season = 0
        local _, offSeason = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        if row[7] then
            assert(offSeason.yieldMin == 1 and offSeason.yieldMax == 1 and not offSeason.outputProfile.masteryQuestID,
                "The standard flask keeps its one-unit base in ordinary Era")
        else
            assert(not (offSeason and offSeason.outputProfile))
        end
        season = 2
    end
    spellID, itemID, name = 1231583, 241650, "Major Discolored Healing Potion"
    mixology = false
    for _, partial in ipairs({{minimum = 2}, {maximum = 4}}) do
        GetTradeSkillNumMade = function() return partial.minimum, partial.maximum end
        local _, selected = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        assert(selected and selected.yieldMin == 2 and selected.yieldMax == 4 and selected.stockYieldClientBuild == 70576,
            "An undoubled partial count matching the audited recipe recovers the missing bound")
    end
    GetTradeSkillNumMade = function() return 3, nil end
    local _, mismatch = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
    assert(mismatch and mismatch.yieldMin == 3 and not mismatch.stockYieldClientBuild,
        "A different live minimum cannot borrow the audited upper bound")
    mixology = true
    GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink, GetTradeSkillRecipeLink =
        originalInfo, originalQuantity, originalItem, originalLink
end

local questState = C_QuestLog.IsQuestFlaggedCompleted
C_QuestLog.IsQuestFlaggedCompleted = nil
local unknownMastery = FC.CraftOutput.Resolve(seasonal(233964, 2))
assert(unknownMastery.outputMin == 2 and unknownMastery.bonusKnown == false,
    "an unavailable quest flag preserves the native minimum")
C_QuestLog.IsQuestFlaggedCompleted = questState

mixology = false
FC.Catalog.RefreshStoredOutput()
assert(FC.Catalog.Get(id).yield == 1 and FC.Catalog.Get(oldID).yield == 1,
    "active discovery and earlier doubled rows both return to the audited base after mastery loss")
assert(FC.CraftOutput.Resolve(seasonal(12360, 1)).outputMin == 2, "the two quests remain independent")
season = nil
assert(FC.CraftOutput.Resolve(seasonal(12360, 1)).outputMin == 1, "ordinary Era has no SoD quest bonus")
do
    local oldInfo, oldCount, oldLink = GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink
    local eraPotion = seasonal(13446, 2)
    eraPotion.name = "Major Healing Potion"
    assert(FC.CraftOutput.Resolve(eraPotion).outputMin == 2, "preserve native counts when the hook is absent")
    SmartCraftCostClassic = {ADDON_NAME = "AlchemyOutputFix", VERSION = "2.0", _numMadeHooked = true}
    GetTradeSkillInfo = function() return eraPotion.name, "optimal" end
    GetTradeSkillNumMade = function() return 2, 2 end
    GetTradeSkillItemLink = function() return "|Hitem:13446|h[Major Healing Potion]|h" end
    local _, potion = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
    assert(potion.yieldMin == 1 and potion.yieldMax == 1 and not potion.outputProfile.masteryQuestID,
        "ordinary Era also repairs the reference addon's hook without importing the seasonal mastery")
    local previouslyObserved = {}
    for key, value in pairs(potion) do previouslyObserved[key] = value end
    previouslyObserved.legacyFingerprint = potion.legacyFingerprint:gsub("^13446:2:2:", "13446:1:1:")
    assert(FC.Catalog.ResolveLive(previouslyObserved) == 1,
        "an existing unhooked recipe identity still resolves the corrected live row")
    eraPotion.name = "Großer Heiltrank"
    assert(FC.CraftOutput.Resolve(eraPotion).outputMin == 2, "the English-only hook does not match the localized row")
    eraPotion.name, eraPotion.outputItemID = "Quest Potion", 222952
    assert(FC.CraftOutput.Resolve(eraPotion).outputMin == 2, "unverified recipes keep their own reported yield")
    season = 1
    eraPotion.name, eraPotion.outputItemID = "Major Healing Potion", 13446
    local rank = FC.Clients.GetClassicProfessionRank
    FC.Clients.GetClassicProfessionRank = function(id) assert(id == 171); return 300 end
    local seasonalOutput = FC.CraftOutput.Resolve(eraPotion)
    assert(seasonalOutput.outputMin == 1 and seasonalOutput.bonusPossible and not seasonalOutput.possibleOutputMax,
        "Season of Mastery keeps its verified chance separately from the repaired one-unit base")
    FC.Clients.GetClassicProfessionRank = rank
    season, SmartCraftCostClassic = nil, nil
    GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink = oldInfo, oldCount, oldLink
end

do
    season, mixology = 2, true
    GetNumTradeSkills = function() return 2 end
    GetTradeSkillNumMade = function(index) return index, index end
    assert(FC.Catalog.Refresh())
    assert(#displayedRows() == 2 and not next(FC.Catalog.Snapshot().classicRecipeAliases),
        "even matching names, outputs and reagents cannot hide two actively observed rows")

    GetNumTradeSkills = function() return 1 end
    GetTradeSkillNumMade = function() return 2, 2 end
    assert(FC.Catalog.Refresh())
    assert(#displayedRows() == 1 and displayedRows()[1].recipe.id == oldID
        and FC.Catalog.Snapshot().classicRecipeAliases[id] == oldID,
        "an observed yield change switches the displayed identity without deleting either record")

    GetTradeSkillNumMade = function() return 3, 3 end
    assert(FC.Catalog.Refresh())
    assert(#displayedRows() == 3 and not next(FC.Catalog.Snapshot().classicRecipeAliases),
        "an unverified output change cannot hide either previous identity")
end

do
    local elixirs = {
        {name = "Arcane Elixir", output = 9155, inputs = {3821, 8839, 8925}, available = 0},
        {name = "Catseye Elixir", output = 10592, inputs = {3372, 3818, 3821}, available = 1},
    }
    local records, metadata = {}, {}
    local catalogBuild = {professions = {["11611"] = {id = 11611, name = "Alchemie", recipesById = records}}}
    FluxLogisticsDB.catalog.characters["Player-fixture"].builds[11509] = catalogBuild
    for _, elixir in ipairs(elixirs) do
        local reagents, outputs = {}, {}
        for i, itemID in ipairs(elixir.inputs) do
            reagents[i] = {itemID = itemID, quantity = 1}
            outputs[i] = itemID .. "x1"
        end
        local inputs = table.concat(outputs, ":")
        local oldFingerprint = elixir.output .. ":2:2:" .. inputs
        elixir.old = "legacy:fp:11611:" .. oldFingerprint
        elixir.current = "legacy:fp:11611:" .. elixir.output .. ":1:1:" .. inputs
        records[elixir.old] = {id = elixir.old, name = elixir.name, legacy = true, professionId = 11611,
            professionName = "Alchemie", outputItemID = elixir.output, outputKind = "item", legacyFingerprint = oldFingerprint,
            reagents = reagents, learned = true, completeness = "complete", yield = 2, yieldMin = 2, yieldMax = 2}
    end
    metadata[elixirs[2].old] = {favorite = true, note = "legacy note", group = "Elixirs"}
    GetNumTradeSkills = function() return #elixirs end
    GetTradeSkillInfo = function(index)
        local elixir = elixirs[index]
        return elixir.name, "optimal", elixir.available
    end
    GetTradeSkillNumMade = function() return 1, 1 end
    GetTradeSkillItemLink = function(index) return "|Hitem:" .. elixirs[index].output .. "|h[item]|h" end
    GetTradeSkillNumReagents = function(index) return #elixirs[index].inputs end
    GetTradeSkillReagentItemLink = function(index, i) return "|Hitem:" .. elixirs[index].inputs[i] .. "|h[reagent]|h" end
    assert(FC.Catalog.Refresh())
    local current = FC.Catalog.Snapshot()
    local availability = FC.Catalog.GetClassicAvailability(TradeSkillFrame, 11611)
    local shown = FC.RecipeList.Select(current, 11611, {}, metadata, function(row) return row.name end, availability)
    assert(#shown == 2 and shown[1].recipe.id == elixirs[1].current and shown[2].recipe.id == elixirs[2].current
        and shown[2].available == 1 and shown[2].favorite,
        "historical doubled elixirs share one current browse row with native availability and saved favorites")
    assert(current.classicRecipeAliases[elixirs[1].old] == elixirs[1].current
        and FC.Catalog.ResolveLive(FC.Catalog.Get(elixirs[1].old)) == 1)
    local filtered = FC.RecipeList.Select(current, 11611, {filter = "favorites", search = "legacy note", group = "Elixirs"},
        metadata, function(row) return row.name end, availability)
    assert(#filtered == 1 and filtered[1].recipe.id == elixirs[2].current, "saved metadata remains searchable under either identity")
end

do
    -- Older saved rows can have native one-item fingerprints and normalized mastery output.
    local records, oldIDs, metadata = {}, {}, {}
    local inputs = {3821, 8839, 8925}
    local name, itemID = "Arcane Elixir", 9155
    FluxLogisticsDB.catalog.characters["Player-fixture"].builds[11509] = {
        professions = {["11611"] = {id = 11611, name = "Alchemie", recipesById = records}},
    }
    for index = 1, 2 do
        local fingerprint = ("9155:1:1:3821x1:8839x1:8925x%d"):format(index)
        local historicalID = "legacy:fp:11611:" .. fingerprint
        oldIDs[index] = historicalID
        records[historicalID] = {
            id = historicalID, name = name, legacy = true, professionId = 11611, professionName = "Alchemie",
            outputItemID = itemID, outputKind = "item", legacyFingerprint = fingerprint,
            reagents = {{itemID = inputs[1], quantity = 1}, {itemID = inputs[2], quantity = 1},
                {itemID = inputs[3], quantity = index}},
            learned = true, completeness = "complete", yield = 2, yieldMin = 2, yieldMax = 2,
            baseOutputMin = 1, baseOutputMax = 1, characterKey = "Player-fixture", build = 11509,
        }
    end
    local legacyTwoFingerprint = "9155:2:2:3821x1:8839x1:8925x1"
    local legacyTwoID = "legacy:fp:11611:" .. legacyTwoFingerprint
    local legacyTwo = {}
    for key, value in pairs(records[oldIDs[1]]) do legacyTwo[key] = value end
    legacyTwo.id, legacyTwo.legacyFingerprint = legacyTwoID, legacyTwoFingerprint
    records[legacyTwoID] = legacyTwo
    metadata[oldIDs[1]] = {favorite = true, note = "saved Arcane Elixir note"}
    metadata[legacyTwoID] = {group = "First Elixir"}

    local rawYield = 4
    GetNumTradeSkills = function() return 2 end
    GetTradeSkillInfo = function(index) return name, "optimal", index == 1 and 3 or 7 end
    GetTradeSkillNumMade = function() return rawYield, rawYield end
    GetTradeSkillItemLink = function() return "|Hitem:9155|h[Arcane Elixir]|h" end
    GetTradeSkillNumReagents = function() return #inputs end
    GetTradeSkillReagentInfo = function(index, slot) return "reagent", nil, slot == 3 and index or 1 end
    GetTradeSkillReagentItemLink = function(_, slot) return "|Hitem:" .. inputs[slot] .. "|h[reagent]|h" end
    assert(not FC.Catalog.ResolveLive(records[oldIDs[1]]),
        "an unaudited raw four-item result cannot redirect a previously recorded craft")
    SmartCraftCostClassic = {ADDON_NAME = "AlchemyOutputFix", VERSION = "2.0", _numMadeHooked = true}

    local function verifyCurrentRows()
        assert(FC.Catalog.Refresh())
        local current = FC.Catalog.Snapshot()
        local availability = FC.Catalog.GetClassicAvailability(TradeSkillFrame, 11611)
        local shown = FC.RecipeList.Select(current, 11611, {}, metadata, function(row) return row.name end, availability)
        assert(#shown == 2 and #current.byOutput[itemID] == 2 and current.learnedRecipeCounts["11611"] == 2,
            "only the two live elixirs count toward the browser, learned total and craft candidates")
        local live = {}
        for _, row in ipairs(shown) do live[row.available or -1] = row end
        assert(live[3] and live[7] and live[3].recipe.id ~= live[7].recipe.id
            and live[3].recipe.yield == 2 and live[7].recipe.yield == 2
            and FC.Catalog.ResolveLive(live[3].recipe) == 1 and FC.Catalog.ResolveLive(live[7].recipe) == 2,
            "same-name, same-output crafts with different reagents remain distinct and resolve their exact live rows")
        local _, selected = FC.Catalog.GetNativePrioritySelection(TradeSkillFrame)
        assert(selected and selected.id == live[3].recipe.id and FC.Catalog.ResolveLive(FC.Catalog.Get(oldIDs[1])) == 1
            and FC.Catalog.ResolveLive(FC.Catalog.Get(legacyTwoID)) == 1,
            "the currently selected recipe and both existing queue identities resolve the same exact craft")
        local filtered = FC.RecipeList.Select(current, 11611,
            {filter = "favorites", search = "saved Arcane Elixir note", group = "First Elixir"}, metadata,
            function(row) return row.name end, availability)
        assert(#filtered == 1 and filtered[1].recipe.id == live[3].recipe.id and filtered[1].available == 3,
            "the exact live elixir retains its saved favorite, note and group without borrowing them for its twin")
        return live[3].recipe
    end

    local hooked = verifyCurrentRows()
    local originalTime = GetServerTime
    GetServerTime = function() return 100 end
    FC.Catalog.RecordNativeCraftBatch(hooked.id, itemID, 7, 2)
    local originalBatch = assert(FC.Catalog.GetLastNativeCraftBatch(hooked.id, itemID))
    FC.Catalog.RecordCraftOutput(hooked.id, itemID, itemID, 4)
    local originalSingle = assert(FC.Catalog.GetLastCraftOutput(hooked.id, itemID))
    SmartCraftCostClassic, rawYield = nil, 1
    verifyCurrentRows()
    assert(FC.Catalog.ResolveLive(hooked) == 1,
        "removing the known output hook restores the native identity without stranding a queued recipe")
    GetTradeSkillRecipeLink = function(index)
        if index == 1 then return "|Hspell:11461|h[Arcane Elixir]|h" end
    end
    local hydrated = verifyCurrentRows()
    local aliases = FC.Catalog.Snapshot().classicRecipeAliases
    assert(hydrated.id == "legacy:spell:11461" and aliases[oldIDs[1]] == hydrated.id
        and aliases[legacyTwoID] == hydrated.id and aliases[hooked.id] == hydrated.id,
        "known alternate-yield rows follow their exact destination when its spell link arrives")
    local readSingle = FC.Catalog.GetLastClassicCraftOutput
    assert(readSingle(hydrated.id, itemID) == originalSingle and not FC.Catalog.GetLastCraftOutput(hydrated.id, itemID)
        and not readSingle(hydrated.id, itemID + 1) and not readSingle(oldIDs[2], itemID),
        "an exact personal singleton must remain visible after its canonical spell link arrives")
    local read = FC.Catalog.GetLastClassicNativeCraftBatch
    assert(read(hydrated.id, itemID) == originalBatch and not FC.Catalog.GetLastNativeCraftBatch(hydrated.id, itemID)
        and not read(hydrated.id, itemID + 1) and not read(oldIDs[2], itemID),
        "only current personal display follows the same physical recipe's verified batch through hydration")
    GetServerTime = function() return 200 end
    FC.Catalog.RecordCraftOutput(hydrated.id, itemID, itemID, 5)
    local linkedSingle = assert(FC.Catalog.GetLastCraftOutput(hydrated.id, itemID))
    assert(linkedSingle.quantity == 5 and readSingle(hydrated.id, itemID) == linkedSingle
        and FC.Catalog.GetLastCraftOutput(hooked.id, itemID) == originalSingle,
        "a newer linked singleton is displayed under the same exact current product")
    FC.Catalog.RecordNativeCraftBatch(hydrated.id, itemID, 8, 2)
    local linkedBatch = assert(read(hydrated.id, itemID))
    assert(linkedBatch.quantity == 8 and FC.Catalog.GetLastNativeCraftBatch(hooked.id, itemID) == originalBatch)
    GetServerTime = function() return 300 end
    FC.Catalog.RecordNativeCraftBatch(hooked.id, itemID, 9, 2)
    assert(read(hydrated.id, itemID).quantity == 9 and FC.Catalog.GetLastNativeCraftBatch(hydrated.id, itemID) == linkedBatch,
        "the display follows the most recent exact observation while saved recipe IDs keep separate records")
    GetServerTime = originalTime
end

do
    local rawMin, rawMax, inputID = 1, 3, 8925
    GetNumTradeSkills = function() return 1 end
    GetTradeSkillInfo = function() return "Linked craft", "optimal", 5 end
    GetTradeSkillRecipeLink = function() return "|Hspell:3451|h[Linked craft]|h" end
    GetTradeSkillItemLink = function() return "|Hitem:3824|h[Linked output]|h" end
    GetTradeSkillNumMade = function() return rawMin, rawMax end
    GetTradeSkillNumReagents = function() return 1 end
    GetTradeSkillReagentInfo = function() return "Reagent", nil, 1 end
    GetTradeSkillReagentItemLink = function() return "|Hitem:" .. inputID .. "|h[Reagent]|h" end
    assert(FC.Catalog.Refresh())
    local catalog = FC.Catalog.Snapshot()
    local linkedID = "legacy:spell:3451"
    local first = assert(catalog.recipesById[linkedID])
    assert(first.yield == 1 and first.yieldMax == 3)
    rawMax = 5
    assert(FC.Catalog.ResolveLive(first) == 1, "the exact linked recipe remains available as its native cap changes")
    inputID = 3821
    assert(not FC.Catalog.ResolveLive(first), "a different live reagent cannot qualify through a cap change")
    inputID = 8925
    assert(FC.Catalog.Refresh())
    local updated = FC.Catalog.Snapshot()
    local nextRecipe = assert(updated.recipesById[linkedID])
    assert(updated.revision > catalog.revision and nextRecipe.revision == first.revision
        and nextRecipe.yield == 1 and nextRecipe.yieldMax == 5,
        "new maximum updates the public chart but preserves the accepted minimum recipe shape")
    rawMin = 2
    assert(FC.Catalog.Refresh())
    local altered = assert(FC.Catalog.Get(linkedID))
    assert(altered.revision > nextRecipe.revision and altered.yield == 2,
        "changing the minimum requires a new plan")
end

do
    local name, itemID, reagentID = "Fixture Steel Flask", 999801, 8925
    local groupName, subgroupName = "Fixture Native Vessels", "Fixture Native Flasks"
    local firstSpell, secondSpell = 999802, 999803
    local unlinkedID = "legacy:fp:11611:999801:1:1:8925x1"
    local firstID, secondID = "legacy:spell:" .. firstSpell, "legacy:spell:" .. secondSpell
    local nativeRows = {{name = groupName, kind = "header"}, {name = subgroupName, kind = "subheader"}, {name = name}}
    local linked
    FluxLogisticsDB.catalog.characters["Player-fixture"].builds[11509] = {professions = {}}
    IsTradeSkillLinked = function() return linked end
    GetNumTradeSkills = function() return #nativeRows end
    GetTradeSkillInfo = function(index)
        local row = nativeRows[index]
        return row.name, row.kind or "optimal", 4
    end
    GetTradeSkillRecipeLink = function(index)
        local spell = nativeRows[index].spell
        if spell then return "|Hspell:" .. spell .. "|h[Fixture Steel Flask]|h" end
    end
    GetTradeSkillItemLink = function() return "|Hitem:" .. itemID .. "|h[Fixture Steel Flask]|h" end
    GetTradeSkillNumMade = function() return 1, 1 end
    GetTradeSkillNumReagents = function() return 1 end
    GetTradeSkillReagentInfo = function() return "Reagent", nil, 1 end
    GetTradeSkillReagentItemLink = function() return "|Hitem:" .. reagentID .. "|h[Reagent]|h" end
    local metadata = {[unlinkedID] = {favorite = true, note = "saved native vessel"}}
    local function readBook()
        assert(FC.Catalog.Refresh())
        local current = FC.Catalog.Snapshot()
        local availability = FC.Catalog.GetClassicAvailability(TradeSkillFrame, 11611)
        local rows, _, groups = FC.RecipeList.Select(current, 11611, {}, metadata, function(row) return row.name end, availability)
        return current, rows, groups
    end

    local current, rows = readBook()
    assert(#rows == 1 and rows[1].recipe.id == unlinkedID and rows[1].recipe.classicSubgroup == subgroupName)
    nativeRows = {{name = name, spell = firstSpell}}
    linked = true
    assert(not FC.Catalog.Refresh() and not FC.Catalog.Get(firstID),
        "a linked book cannot replace the local fingerprint with its spell link")
    linked = false
    local groups
    current, rows, groups = readBook()
    assert(current.classicRecipeAliases[unlinkedID] == firstID and #rows == 1 and rows[1].recipe.id == firstID
        and rows[1].favorite and rows[1].available == 4 and current.learnedRecipeCounts["11611"] == 1
        and #current.byOutput[itemID] == 1, "hydrating the exact spell link keeps one recipe in the list and catalog counts")
    assert(groups[1].name == groupName and groups[2].name == subgroupName and FC.Catalog.ResolveLive(rows[1].recipe) == 1,
        "a headerless update preserves the existing native group and subgroup")

    nativeRows[1].spell = nil
    current, rows = readBook()
    assert(current.classicRecipeAliases[firstID] == unlinkedID and #rows == 1 and rows[1].recipe.id == unlinkedID
        and rows[1].favorite and rows[1].available == 4 and FC.Catalog.ResolveLive(rows[1].recipe) == 1
        and not FC.Catalog.ResolveLive(current.recipesById[firstID]),
        "link loss uses one verified current fingerprint without authorizing the saved spell")

    nativeRows[1].spell = firstSpell
    nativeRows[2] = {name = name, spell = secondSpell}
    current, rows = readBook()
    assert(current.classicRecipeAliases[unlinkedID] == firstID and #rows == 2 and #current.byOutput[itemID] == 2
        and current.learnedRecipeCounts["11611"] == 2 and FC.Catalog.ResolveLive(current.recipesById[firstID]) == 1
        and FC.Catalog.ResolveLive(current.recipesById[secondID]) == 2,
        "genuine same-name recipes retain their separate native spell links and neither inherits the older fingerprint row")
    assert(not FC.Catalog.ResolveLive(current.recipesById[unlinkedID]),
        "the old fingerprint remains ambiguous for crafting even after its browse alias is established")
end

print("Actual ranked SoD flask catalog, recipe range, and minimum FlowCraft output passed")
