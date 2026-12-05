local FC = {target = "classic", enchantingTarget = "classic", state = {characterKey = "fixture"}}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local legacy = FC.CraftOutputLegacy
local output, catalog = FC.CraftOutput, FC.Catalog

local version, build = "5.5.4", "70631"
GetBuildInfo = function() return version, build end
for _, supported in ipairs({{"3.4.3", "54261"}, {"3.4.5", 63697}, {"4.4.2", "60895"},
    {"5.5.4", "70631"}, {"5.5.4", 71060}, {"5.5.4", 71089}}) do
    version, build = supported[1], supported[2]
    for _, spellID in ipairs({61177, 61288}) do
        local research = assert(legacy.ReadInscriptionResearch(spellID, 773))
        assert(research.recipeID == spellID and research.kind == "research")
        assert(not research.items and not research.outputMin and not research.outputMax,
            "The randomized inventory result and the learned spell are distinct")
        assert(not legacy.ReadInscriptionResearch(spellID, 171))
    end
    assert(not legacy.ReadInscriptionResearch(112996, 773), "Scroll of Wisdom itself is a known fixed output")
    local alchemy = assert(legacy.ReadAlchemyResearch(60893, 171))
    assert(alchemy.recipeID == 60893 and alchemy.kind == "alchemy-research"
        and not alchemy.nominalItemID and not alchemy.knownItemIDs)
    assert(not legacy.ReadAlchemyResearch(60893, 773) and not legacy.ReadAlchemyResearch(60893, 2483))
end
build = "79999"
assert(not legacy.ReadInscriptionResearch(61177, 773), "Unaudited builds do not inherit random item metadata")
assert(not legacy.ReadAlchemyResearch(60893, 171))
version, build = "4.4.1", 60895
assert(not legacy.ReadInscriptionResearch(61177, 773), "The recorded build and client version must match")
assert(not legacy.ReadAlchemyResearch(60893, 171))
version, build = "5.5.4", 70631
FC.target, FC.enchantingTarget = "anniversary", "anniversary"
assert(not legacy.ReadInscriptionResearch(61177, 773))
assert(not legacy.ReadAlchemyResearch(60893, 171))

FC.target, FC.enchantingTarget = "classic", "classic"
do
    TradeSkillFrame = {}
    FC.Clients = {
        ListProfessions = function() return {{id = 171, name = "Alchemy"}} end,
        CurrentProfessionID = function(_, frame) return frame == TradeSkillFrame and 171 end,
    }
    GetTradeSkillLine = function() return "Alchemy" end
    GetTradeSkillSelectionIndex = function() return 1 end
    GetTradeSkillInfo = function() return "Northrend Alchemy Research", "optimal" end
    GetTradeSkillRecipeLink = function() return "|Henchant:60893|h[Northrend Alchemy Research]|h" end
    local profession, classicResearch = catalog.GetNativePrioritySelection(TradeSkillFrame, true)
    assert(profession == 171 and classicResearch.legacy and classicResearch.outputKind == "special")
    assert(output.GetVariableOutput(classicResearch).kind == "alchemy-research")
    assert(not output.GetVariableOutput(classicResearch, {foreign = true}))
    classicResearch.characterKey = "other-fixture"
    assert(not output.GetVariableOutput(classicResearch))
    classicResearch.characterKey, classicResearch.legacySpellID = "fixture", nil
    assert(not output.GetVariableOutput(classicResearch), "No learned spell identity can be inferred from its name")
    TradeSkillFrame, FC.Clients = nil, nil
    GetTradeSkillLine, GetTradeSkillSelectionIndex, GetTradeSkillInfo, GetTradeSkillRecipeLink = nil, nil, nil, nil
end

for _, supported in ipairs({{"3.4.3", 54261}, {"3.4.5", 63697}, {"4.4.2", 60895},
    {"5.5.4", 70631}, {"5.5.4", 71060}, {"5.5.4", 71089}}) do
    version, build = supported[1], supported[2]
    local shatter = assert(legacy.ReadAbyssalShatter(69412, 333))
    assert(shatter.recipeID == 69412 and shatter.kind == "shatter")
    assert(#shatter.knownItemIDs == 2 and shatter.knownItemIDs[1] == 34054 and shatter.knownItemIDs[2] == 34055)
    assert(not shatter.nominalQuantity and not shatter.outputMin and not shatter.outputMax,
        "The loot candidates do not establish counts")
    assert(not legacy.ReadAbyssalShatter(69412, 2492))
    local diamond = assert(output.GetVariableOutput({id = 62941, professionId = 755}))
    assert(diamond.kind == "prismatic-diamond" and not diamond.candidateItemIDs and not diamond.itemID)
    assert(not output.IsVariableRecipe(62941, 2523) and not output.IsVariableRecipe(62941, 171))
end
assert(not legacy.ReadAbyssalShatter(13262, 333), "Targeted Disenchant is separate from the shatter recipe")
assert(not legacy.ReadAbyssalShatter(nil, 333), "An unlinked recipe cannot establish identity")
assert(not legacy.ReadAbyssalShatter(69412, 171))
build = 79999
assert(not legacy.ReadAbyssalShatter(69412, 333))
assert(not legacy.ReadPrismaticDiamond(62941, 755))

for _, supported in ipairs({{"4.4.2", 60895}, {"5.5.4", 70631}, {"5.5.4", 71060}, {"5.5.4", 71089}}) do
    version, build = supported[1], supported[2]
    for _, expected in ipairs({
        {73494, 52306, 52310, 52311}, {73495, 52308, 52316, 52317},
        {73496, 52307, 52312, 52313}, {73497, 52309, 52314},
    }) do
        local recipeID, uncommon, rare, deprecated = expected[1], expected[2], expected[3], expected[4]
        local rule = assert(legacy.ReadRareGear(recipeID, 755))
        assert(rule.nominalItemID == uncommon and not rule.nominalQuantity)
        local gear = assert(output.GetVariableOutput({id = recipeID, professionId = 755}))
        assert(gear.kind == "rare-gear" and #gear.candidateItemIDs == 2
            and gear.candidateItemIDs[1] == uncommon and gear.candidateItemIDs[2] == rare)
        assert(output.CanRecordVariableOutput(recipeID) and not output.CanRecordVariableBatch(recipeID))
        assert(output.IsVariableMainItem(recipeID, uncommon) and output.IsVariableMainItem(recipeID, rare))
        assert(not deprecated or not output.IsVariableOutputItem(recipeID, deprecated))
        assert(not output.IsVariableRecipe(recipeID, 171))
    end
end
version, build = "3.4.5", 63697
assert(not output.IsVariableRecipe(73494, 755))

for _, pinnedBuild in ipairs({70631, 71060, 71089}) do
    version, build = "5.5.4", pinnedBuild
    for _, expected in ipairs({
        {122576, 164, 82903, 82927}, {122583, 164, 82910, 82934},
        {124571, 165, 85837, 90492}, {124586, 165, 85841, 90480},
        {125523, 197, 82397, 90479}, {125530, 197, 82404, 90472},
        {122661, 755, 83793, 90904}, {122662, 755, 83794, 90905},
    }) do
        local gear = assert(legacy.ReadRareGear(expected[1], expected[2]))
        assert(gear.recipeID == expected[1] and gear.kind == "rare-gear")
        assert(gear.nominalItemID == expected[3] and gear.nominalQuantity == 1)
        assert(#gear.knownItemIDs == 2 and gear.knownItemIDs[1] == expected[3] and gear.knownItemIDs[2] == expected[4])
        assert(not gear.outputMin and not gear.outputMax, "Neither item ID is individually guaranteed")
        assert(not legacy.ReadRareGear(expected[1], 333))
    end
end
local gear = assert(legacy.ReadRareGear(125523, 197))
gear.knownItemIDs[1] = 100
assert(legacy.ReadRareGear(125523, 197).knownItemIDs[1] == 82397, "Profiles must be detached")
assert(not legacy.ReadRareGear(125531, 197))
version, build = "4.4.2", 60895
assert(not legacy.ReadRareGear(125523, 197))
version, build = "5.5.4", 79999
assert(not legacy.ReadRareGear(125523, 197) and not legacy.ReadRareGear(73494, 755))

FC.target, FC.enchantingTarget = "retail", "retail"
for _, supported in ipairs({{"12.1.5", "70961"}, {"12.1.7", 71138}}) do
    version, build = supported[1], supported[2]
    assert(legacy.ReadAbyssalShatter(69412, 333) and legacy.ReadAbyssalShatter(69412, 2492))
    assert(not legacy.ReadAbyssalShatter(69412, 2488), "Another Enchanting child is outside the recipe scope")
    assert(not legacy.ReadRareGear(125523, 197), "The rare-quality behavior was verified on the Mists client")
    local alchemy = assert(output.GetVariableOutput({id = 60893, professionSkillLineID = 2483, outputItemID = 115460}))
    assert(alchemy.kind == "alchemy-research" and not alchemy.candidateItemIDs and not alchemy.itemID
        and not alchemy.outputMin and not alchemy.outputMax)
    local text, compact = output.VariableOutputText(alchemy)
    assert(text:find("discover an Alchemy recipe", 1, true) and compact == FC.L.craftOutputAlchemyResearchCompact)
    assert(not output.IsVariableRecipe(60893, 2478) and not output.IsVariableRecipe(115460, 171))
    local diamond = assert(output.GetVariableOutput({id = 62941, professionSkillLineID = 2523, outputItemID = 45054}))
    local description, caption = output.VariableOutputText(diamond)
    assert(diamond.kind == "prismatic-diamond" and description == FC.L.craftOutputPrismaticDiamond
        and caption == FC.L.craftOutputPrismaticDiamondCompact and type(description) == "string")
    assert(not output.IsVariableRecipe(62941, 2522) and not output.IsVariableRecipe(45054, 755))
    assert(not output.IsVariableRecipe(73494, 755))
end

for _, example in ipairs({
    {recipeID = 60893, placeholder = 115460, parent = 171, child = 2483, kind = "alchemy-research"},
    {recipeID = 62941, placeholder = 45054, parent = 755, child = 2523, kind = "prismatic-diamond"},
}) do
    local recipeID, placeholder = example.recipeID, example.placeholder
    local stored = {id = recipeID, learned = true, professionId = example.parent, outputKind = "item", yield = 1,
        outputItemID = placeholder, outputLink = ("|Hitem:%d|h[Displayed craft result]|h"):format(placeholder),
        completeness = "complete"}
    FC.state.catalogBuildStore = {revision = 1, professions = {
        [tostring(example.parent)] = {id = example.parent, recipesById = {[recipeID] = stored}},
    }}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) return {recipeID = id, learned = true} end,
        GetProfessionInfoByRecipeID = function() return {professionID = example.child, parentProfessionID = example.parent} end,
        GetRecipeSchematic = function() return {outputItemID = placeholder, quantityMin = 1, quantityMax = 1} end,
    }
    local current = assert(catalog.ReadModernRecipe(recipeID, example.parent))
    assert(current.special and current.variableOutput and not current.outputItemID and not current.minYield)
    local page = {SchematicForm = {
        GetRecipeInfo = function() return C_TradeSkillUI.GetRecipeInfo(recipeID) end,
        recipeSchematic = C_TradeSkillUI.GetRecipeSchematic(),
    }}
    ProfessionsFrame = {CraftingPage = page}
    local profession, selected = catalog.GetNativePrioritySelection(page, true)
    assert(profession == example.parent and selected.id == recipeID and selected.outputKind == "special"
        and not selected.outputItemID and output.GetVariableOutput(selected).kind == example.kind)
    local snapshot = catalog.Snapshot()
    local normalized = assert(snapshot.recipesById[recipeID])
    assert(normalized.outputKind == "special" and normalized.completeness == "partial"
        and not normalized.outputItemID and not normalized.yield and not snapshot.byOutput[placeholder],
        "Existing recipe observations must exclude the displayed placeholder from supply")
    assert(not catalog.RecordCraftOutput(recipeID, placeholder, placeholder, 1)
        and not output.CanRecordVariableOutput(recipeID) and not output.CanRecordVariableBatch(recipeID)
        and not catalog.RecordVariableCraftOutput(recipeID, {{itemID = 40076, quantity = 1}}),
        "No receipt without a verified set of result items")
    C_TradeSkillUI, FC.state.catalogBuildStore, ProfessionsFrame = nil, nil, nil
end

version, build = "12.1.5", 71138
assert(not legacy.ReadAbyssalShatter(69412, 333))
assert(not legacy.ReadAlchemyResearch(60893, 171))
assert(not legacy.ReadPrismaticDiamond(62941, 755))
FC.target, FC.enchantingTarget = "forever", "forever"
version, build = "5.5.4", 70631
assert(not legacy.ReadAbyssalShatter(69412, 333) and not legacy.ReadRareGear(125523, 197))
assert(not legacy.ReadAlchemyResearch(60893, 171))
assert(not legacy.ReadPrismaticDiamond(62941, 755))

version, build = "1.60.1", "71139"
do
    local entries = {136850}
    C_Traits = {
        GetConfigIDByTreeID = function(id)
            assert(id == 1187)
            return 555
        end,
        GetNodeInfo = function(config, id)
            assert(config == 555 and id == 110289)
            return {ID = id, activeRank = 3, entryIDsWithCommittedRanks = entries}
        end,
        ConfigHasStagedChanges = function() return false end,
    }
    local food = {recipeID = 2538, outputItemID = 2679, outputKind = "item", baseOutputMin = 1, baseOutputMax = 1}
    local function verifyChef()
        local profile = assert(output.Resolve(food))
        assert(profile.masterySpellID == 1225457 and profile.masteryActive and profile.chance == 0.3
            and profile.outputMin == 1 and profile.possibleOutputMax == 2)
    end
    food.professionId = 185
    verifyChef()
    food.professionId = 2939
    verifyChef()
    food.professionId, food.professionSkillLineID = 185, 2939
    verifyChef()
    food.professionId = 165
    assert(not output.Resolve(food).masteryActive, "Conflicting profession fields cannot imply a Cooking bonus")
    food.professionId, entries = 185, {}
    local untrained = assert(output.Resolve(food))
    assert(untrained.masteryActive == false and untrained.bonusKnown
        and untrained.outputMin == 1 and untrained.possibleOutputMax == 1)

    local hide = {recipeID = 19047, outputItemID = 15407, outputKind = "item", baseOutputMin = 1, baseOutputMax = 1}
    hide.professionId = 165
    assert(output.Resolve(hide).outputMin == 2)
    hide.professionId = 2945
    assert(output.Resolve(hide).outputMin == 2)
    hide.professionId = 2947
    assert(output.Resolve(hide).outputMin == 1, "The Skinning child cannot claim the leatherworking recipe modifier")
    hide.professionId, hide.outputItemID = 2945, 8170
    assert(output.Resolve(hide).outputMin == 1, "Another leatherworking output cannot borrow the hide count")
end

do
    local cases = {
        {3449, 3824, 171, 2937, 1, 2}, {3454, 3829, 171, 2937, 1, 2},
        {7837, 6371, 171, 2937, 1, 2}, {11456, 9061, 171, 2937, 1, 2},
        {11473, 9210, 171, 2937, 1, 2}, {17551, 13423, 171, 2937, 1, 2},
        {23787, 19440, 129, 2942, 1, 3},
        {26416, 21558, 202, 2941, 3, 5}, {26417, 21559, 202, 2941, 3, 5},
        {26418, 21557, 202, 2941, 3, 5}, {26420, 21589, 202, 2941, 3, 5},
        {26421, 21590, 202, 2941, 3, 5}, {26422, 21592, 202, 2941, 3, 5},
        {26423, 21571, 202, 2941, 3, 5}, {26424, 21574, 202, 2941, 3, 5},
        {26425, 21576, 202, 2941, 3, 5}, {26426, 21714, 202, 2941, 3, 5},
        {26427, 21716, 202, 2941, 3, 5}, {26428, 21718, 202, 2941, 3, 5},
    }
    for _, row in ipairs(cases) do
        local spellID, itemID, parent, child, eraYield, foreverYield = (table.unpack or unpack)(row)
        local recipe = {recipeID = spellID, outputItemID = itemID, outputKind = "item", yield = eraYield,
            professionId = parent, professionSkillLineID = child}
        local profile = output.Resolve(recipe)
        assert(profile.outputMin == foreverYield and profile.outputMax == foreverYield and not profile.masteryActive)
        recipe.professionId = nil
        assert(output.Resolve(recipe).outputMin == foreverYield)
        recipe.yield = foreverYield
        assert(output.Resolve(recipe).outputMin == foreverYield, "Native output already includes the fixed yield")
        recipe.yield, recipe.yieldMax = foreverYield + 1, foreverYield + 2
        assert(output.Resolve(recipe).outputMax == foreverYield + 2, "Higher native output remains intact")
        recipe.yield, recipe.yieldMax = eraYield, nil
        recipe.professionId = 197
        assert(output.Resolve(recipe).outputMin == eraYield, "Conflicting profession fields do not qualify")
        recipe.professionId, recipe.outputItemID = parent, 999
        assert(output.Resolve(recipe).outputMin == eraYield, "The exact output item is required")
        recipe.outputItemID = itemID
        assert(output.Resolve(recipe, {foreign = true}).outputMin == eraYield)
        FC.target, FC.enchantingTarget, version, build = "era", "era", "1.15.9", "70576"
        assert(output.Resolve(recipe).outputMin == eraYield)
        FC.target, FC.enchantingTarget, version, build = "forever", "forever", "1.60.1", "71139"
    end
    local oil = {recipeID = 3454, outputItemID = 3829, professionId = 171, yield = 1}
    build = "69876"
    assert(output.Resolve(oil).outputMin == 2, "The earliest audited Forever build contains the change")
    for _, outOfScope in ipairs({"69875", "71140"}) do
        build = outOfScope
        assert(output.Resolve(oil).outputMin == 1, "Unaudited builds retain the native quantity")
    end
    build = "71139"
end

local committed = {136844}
Constants = {LegacyConsts = {LEGACY_TREE_PROFESSIONS_ID = 1187}}
C_Traits = {
    GetConfigIDByTreeID = function(tree)
        assert(tree == 1187)
        return 555
    end,
    GetNodeInfo = function(config, id)
        assert(config == 555 and id == 110284)
        return {ID = id, activeRank = 1, entryIDsWithCommittedRanks = committed}
    end,
}
local professions = {
    {id = 2948, secondary = false, rank = 300},
    {id = 186, secondary = false, rank = 300},
    {id = 129, secondary = true, rank = 300},
    {id = 2939, secondary = true, rank = 300},
    {id = 2943, secondary = true, rank = 300},
}
FC.Clients = {ListProfessions = function(includeSecondary)
    assert(includeSecondary == true)
    return professions
end}

local study = assert(legacy.ReadDedicatedStudy())
assert(study.spellID == 1225469 and study.masteryActive and study.essenceEligible)
assert(study.outputMin == 2 and study.outputMax == 4 and study.requiredSkill == 300 and not study.itemID)
professions[5].rank, professions[5].skillModifier = 299, 20
study = assert(legacy.ReadDedicatedStudy())
assert(study.essenceEligible == false and not study.outputMin, "Fishing lure points cannot satisfy the base requirement")
professions[5].rank = 300
professions[2].id = 197
assert(legacy.ReadDedicatedStudy().essenceEligible == nil, "Parent and child aliases do not count as two primary skills")
professions[2].id = 186
professions[5].id = 794
assert(legacy.ReadDedicatedStudy().essenceEligible == nil, "Archaeology does not qualify as a Forever secondary")
professions[5].id, professions[5].rank = 2943, nil
assert(legacy.ReadDedicatedStudy().essenceEligible == nil, "Unreadable rank cannot imply production")
committed = {}
study = assert(legacy.ReadDedicatedStudy())
assert(study.masteryActive == false and not study.outputMin, "A staged Legacy rank has no committed output")
committed = {136850}
assert(not legacy.ReadDedicatedStudy(), "Master Chef's entry cannot be substituted for Dedicated Study")
committed, build = {136844}, "70577"
assert(not legacy.ReadDedicatedStudy())

print("Legacy research, shatter, diamond cutting, rare gear, and Dedicated Study output tests passed")
