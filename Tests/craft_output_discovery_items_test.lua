local FC = {}
for _, module in ipairs({"Locale", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local legacy = FC.CraftOutputLegacy
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
local version, build, season
GetBuildInfo = function() return version, build end
C_Seasons = {GetActiveSeason = function() return season end}
Enum = {SeasonID = {SeasonOfDiscovery = 2}}
C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 82090 end}
C_Item = {GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 0, 0 end}

local function client(target, flavor, pin, activeSeason)
    FC.target, FC.enchantingTarget, version, build, season = target, target, flavor, pin, activeSeason
    loadOutput("FluxLogistics", FC)
    return FC.CraftOutput
end

local recipes = {
    {446226, 221024, 171, "Flask of Everlasting Nightmares", "nightmare-flask", 446228},
    {448085, 222952, 171, "Flask of Restless Dreams", "nightmare-flask", 448084},
    {446851, 221313, 171, "Flask of Nightmarish Mojo", "reagent"},
    {439156, 217308, 333, "Sigil of Innovation", "sigil", 439155},
    {446243, 221028, 333, "Sigil of Living Dreams", "sigil", 446240},
    {463866, 228978, 333, "Sigil of Flowing Waters", "sigil", 463864, true},
}
local function recipeByID(data)
    return {legacy = true, legacySpellID = data[1], outputItemID = data[2], outputKind = "item", learned = true,
        professionId = data[3], name = data[4]}
end

local output = client("era", "1.15.9", "70576", 2)
for _, data in ipairs(recipes) do
    local recipe = recipeByID(data)
    local detailed = assert(legacy.GetDiscoveryCraftedItem(recipe))
    assert(detailed.recipeID == data[1] and detailed.itemID == data[2] and detailed.kind == data[5]
        and detailed.useSpellID == data[6] and detailed.groupUse == data[7])
    local profile = assert(output.Resolve(recipe))
    assert(profile.outputMin == 1 and profile.outputMax == 1 and not profile.bonusPossible,
        "Each exact recipe creates one inventory item with the Mixology quest completed")
    local expectedText = data[5] == "nightmare-flask" and FC.L.craftOutputDiscoveryNightmareFlask
        or data[5] == "reagent" and FC.L.craftOutputDiscoveryNightmareReagent
        or data[7] and FC.L.craftOutputDiscoveryRaidSigil or FC.L.craftOutputDiscoverySigil
    assert(profile.discoveryCraftedItem.kind == data[5] and output.BonusText(profile, true) == expectedText,
        "The tooltip separates the crafted item from its specific use")
    assert(not output.Resolve(recipe, {foreign = true}) and not output.IsVariableRecipe(recipe))
    recipe.yield, recipe.yieldMax = 2, 2
    assert(output.Resolve(recipe).outputMin == 2, "Native quantities retain precedence in the absence of the old hook")
    SmartCraftCostClassic = {ADDON_NAME = "AlchemyOutputFix", VERSION = "2.0", _numMadeHooked = true}
    profile = assert(output.Resolve(recipe))
    local ae = data[3] == 171
    assert(profile.outputMin == (ae and 1 or 2) and profile.outputMax == (ae and 1 or 2))
    assert((profile.adjustedLegacyCount == true) == ae)
    SmartCraftCostClassic.VERSION = "2.1"
    assert(output.Resolve(recipe).outputMin == 2, "Unrecognized hooks do not authorize a count correction")
    SmartCraftCostClassic = nil
end

local potion = {name = "Flask of Supreme Power", legacy = true, legacySpellID = 17637,
    outputItemID = 13512, professionId = 171, yield = 1}
local flaskOutput = assert(output.Resolve(potion))
assert(flaskOutput.outputMin == 2 and flaskOutput.possibleOutputMax == 5 and flaskOutput.masteryQuestID == 82090,
    "Ordinary SoD flasks continue to benefit from Mixology")

local customFlask = recipeByID(recipes[1])
for _, pin in ipairs({
    {"era", "1.15.9", 70576}, {"era", "1.15.9", 70576, 1}, {"era", "1.15.9", 70577, 2},
    {"anniversary", "2.5.6", 70577, 2}, {"forever", "1.60.1", 71139},
}) do
    output = client(pin[1], pin[2], pin[3], pin[4])
    assert(not legacy.GetDiscoveryCraftedItem(customFlask) and not output.ReadVerifiedStockYield(customFlask))
end
output = client("era", "1.15.9", 70576, 2)
for key, value in pairs({legacySpellID = 446228, outputItemID = 222952, professionId = 333, recipeLevel = 2}) do
    local mismatch = recipeByID(recipes[1])
    mismatch[key] = value
    assert(not legacy.GetDiscoveryCraftedItem(mismatch) and not output.ReadVerifiedStockYield(mismatch))
end
customFlask.legacySpellID, customFlask.id = nil, 446226
assert(not legacy.GetDiscoveryCraftedItem(customFlask) and not output.ReadVerifiedStockYield(customFlask))

print("Exact SoD reusable flasks, reagent and sigil yields passed")
