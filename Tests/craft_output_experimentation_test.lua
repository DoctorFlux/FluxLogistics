local namespace = {target = "retail"}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutputSalvage.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutputExperimentation.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", namespace)
local read = namespace.CraftOutputSalvage.Read
local experiments, output = namespace.CraftOutputExperimentation, namespace.CraftOutput

local selected = {recipeID = 427174, learned = true, isSalvageRecipe = true}
local states, calls = {}, {}
local loading, localMode = false, true
Professions = {InLocalCraftingMode = function() return localMode end}
C_TradeSkillUI = {
    GetRecipeInfo = function(id) if id == selected.recipeID then return selected end end,
    IsDataSourceChanging = function() return loading end,
}
Enum = {ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
C_ProfSpecs = {
    GetConfigIDForSkillLine = function(id)
        assert(id == 2871 or id == 2823)
        return id == 2871 and 92 or 93
    end,
    GetStateForPerk = function(id, config)
        assert(config == (id >= 11000 and 92 or 93))
        calls[id] = true
        return states[id]
    end,
}

local earned = Enum.ProfessionsSpecPerkState.Earned
for _, family in ipairs({{210796, 11533, 11542}, {210799, 11523, 11532}, {210802, 11513, 11522},
    {210805, 11493, 11502}, {210808, 11503, 11512}}) do
    local firstItem, flaskPerk, maximumPerk = family[1], family[2], family[3]
    for _, recipeID in ipairs({427174, 430345}) do
        selected.recipeID = recipeID
        for itemID = firstItem, firstItem + 2 do
            states, calls = {[flaskPerk] = earned, [maximumPerk] = earned}, {}
            local profile = assert(read(recipeID, itemID))
            local flask, maximum = profile.effects[1], profile.effects[2]
            assert(profile.recipeID == recipeID and profile.inputItemID == itemID and #profile.effects == 2)
            assert(flask.kind == "experiment-flask" and flask.perkID == flaskPerk and flask.guaranteed == false)
            assert(maximum.kind == "experiment-potion-maximum" and maximum.perkID == maximumPerk
                and maximum.guaranteed == nil and maximum.quantity == nil and maximum.maximum == nil
                and profile.possibleOutputMax == nil)
            assert(calls[flaskPerk] and calls[maximumPerk])
        end
    end
end

states = {[11533] = Enum.ProfessionsSpecPerkState.Pending, [11502] = earned}
assert(#assert(read(430345, 210796)).effects == 0, "pending points and another herb do not count")
assert(not read(430345, 210811) and not read(430345, "210796") and not read(427174, 210796))
selected.isSalvageRecipe = false
assert(not read(430345, 210796))
selected.isSalvageRecipe, loading = true, true
assert(not read(430345, 210796))
loading, localMode = false, false
assert(not read(430345, 210796))
namespace.target = "forever"
assert(not read(430345, 210796))

namespace.target, localMode = "retail", true
for _, example in ipairs({{370743, 193365, "potion"}, {370745, 193367, "potion"},
    {370746, 192180, "phial"}, {370747, 193366, "phial"}}) do
    local recipeID, nominalItemID, family = example[1], example[2], example[3]
    local rule = assert(experiments.Get(recipeID, 2823))
    assert(rule.recipeID == recipeID and rule.nominalItemID == nominalItemID and rule.resultKind == family)
    assert(rule.kind == "dragon-experiment" and not rule.itemID and not rule.knownItemIDs and not rule.outputMin)
    assert(experiments.Get(recipeID, 171) and not experiments.Get(recipeID, 2871) and not experiments.Get(recipeID, 773))
    assert(output.IsVariableRecipe(recipeID, 2823) and output.IsVariableRecipeID(recipeID))
    assert(not output.CanRecordVariableOutput(recipeID), "the recipe's client treasure is not an exact item pool")
end
assert(not experiments.Get(427174, 2823) and not experiments.Get(370742, 2823))

selected = {recipeID = 370743, learned = true, isSalvageRecipe = false}
states, calls = {[2207] = earned, [2208] = Enum.ProfessionsSpecPerkState.Pending, [2210] = earned,
    [3440] = earned, [2242] = earned}, {}
local recipe = {recipeID = 370743, professionId = 171, name = "Basic Potion Experimentation"}
local potion = assert(output.GetVariableOutput(recipe))
assert(potion.kind == "dragon-experiment" and potion.resultKind == "potion" and not potion.candidateItemIDs)
assert(table.concat(potion.experimentPerks.breakthroughBonuses, ",") == "10,5" and potion.experimentPerks.decayDiscovery
    and not calls[3440], "only earned markers for the personal potion experiment are shown")
local fullText, caption = output.VariableOutputText(potion)
assert(caption == namespace.L.craftOutputDragonExperimentPotion and fullText:find("+10%, +5%", 1, true)
    and fullText:find(namespace.L.craftOutputDragonExperimentDecay, 1, true)
    and not fullText:find(namespace.L.craftOutputDragonExperimentAdvanced, 1, true))

selected.recipeID, recipe.recipeID, calls = 370747, 370747, {}
local phial = assert(output.GetVariableOutput(recipe))
assert(phial.resultKind == "phial" and phial.experimentAdvanced
    and table.concat(phial.experimentPerks.breakthroughBonuses, ",") == "10" and not calls[2207])
assert(output.VariableOutputText(phial):find(namespace.L.craftOutputDragonExperimentAdvanced, 1, true))
C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
    assert(id == 370747)
    return {parentProfessionID = 171, professionID = 2823}
end
C_TradeSkillUI.GetRecipeSchematic = function()
    return {recipeID = 370747, outputItemID = 193366, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {}}
end
local catalogRecipe = assert(namespace.Catalog.ReadModernRecipe(370747, 171))
assert(catalogRecipe.variableOutput and catalogRecipe.special and catalogRecipe.blocker == namespace.L.catalog.nativeOnly
    and not catalogRecipe.outputItemID and not catalogRecipe.minYield and not catalogRecipe.choices,
    "the nominal schematic output does not enter a fixed-item plan")
assert(experiments.ReadDragonPerks(370746) == nil, "a different recipe is stale")
assert(output.GetVariableOutput(recipe, {foreign = true}) == nil)
selected.isRecraft = true
assert(output.GetVariableOutput(recipe).experimentPerks == nil)
namespace.target = "forever"
assert(not output.GetVariableOutput(recipe))

print("Algari and Dragon Isles Experimentation output and committed perk effects passed")
