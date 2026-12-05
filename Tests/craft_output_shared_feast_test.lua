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

local function client(target, flavor, pin, activeSeason)
    FC.target, FC.enchantingTarget, version, build, season = target, target, flavor, pin, activeSeason
    loadOutput("FluxLogistics", FC)
    return FC.CraftOutput
end

local function cooking(spellID, itemID)
    return {legacy = true, legacySpellID = spellID, professionId = 185, learned = true,
        outputItemID = itemID, outputKind = "item"}
end

local function checkFeast(output, ids, expectedPlayers, expectedDuration)
    local recipe = cooking(ids[1], ids[2])
    local profile = assert(output.Resolve(recipe))
    local feast = assert(profile.sharedFeast)
    assert(feast.recipeID == ids[1] and feast.itemID == ids[2] and feast.useSpellID == ids[3])
    assert(feast.maxPlayers == expectedPlayers and feast.durationSeconds == expectedDuration)
    assert(profile.outputMin == 1 and profile.outputMax == 1 and not profile.bonusPossible,
        "A cast creates one feast item even if deployment serves multiple players")
    assert(not output.IsVariableRecipe(recipe), "Deployment does not change the craft output identity")
    assert(not output.Resolve(recipe, {foreign = true}))
    recipe.yield, recipe.yieldMax = 2, 2
    assert(output.Resolve(recipe).outputMin == 2, "Readable native yield is retained")
    return output.BonusText(profile, true)
end

local output = client("era", "1.15.9", "70576", 2)
for _, ids in ipairs({{1225762, 238641, 1225906}, {1225763, 238642, 1225907}}) do
    local caption = checkFeast(output, ids, 40, 180)
    assert(caption:find("serves up to 40 players", 1, true) and caption:find("Lasts 3 minutes", 1, true))
end
for _, ids in ipairs({{1225758, 238637}, {1225759, 238638}, {1225760, 238639}}) do
    local recipe = cooking(ids[1], ids[2])
    local profile = assert(output.Resolve(recipe))
    assert(profile.outputMin == 2 and profile.outputMax == 2 and not profile.sharedFeast,
        "Each individual Phase 8 dish creates two servings")
end

local sodFeast, sodFood = cooking(1225762, 238641), cooking(1225758, 238637)
for _, pin in ipairs({
    {"era", "1.15.9", 70576}, {"era", "1.15.9", 70576, 1}, {"era", "1.15.9", 70577, 2},
    {"era", "1.14.3", 43154, 2}, {"anniversary", "2.5.6", 70577}, {"forever", "1.60.1", 71139},
}) do
    output = client(pin[1], pin[2], pin[3], pin[4])
    assert(not legacy.GetSharedFeast(sodFeast) and not output.ReadVerifiedStockYield(sodFeast),
        "The Season of Discovery feast requires the audited build and current season")
    if pin[1] ~= "forever" then
        assert(not output.ReadVerifiedStockYield(sodFood))
    end
end

output = client("era", "1.15.9", 70576, 2)
for _, recipe in ipairs({
    cooking(1225762, 238642), cooking(1225906, 238641),
    {legacy = true, id = 1225762, professionId = 185, outputItemID = 238641},
    {legacy = true, legacySpellID = 1225762, professionId = 171, outputItemID = 238641},
    {legacy = true, legacySpellID = 1225762, professionId = 185, outputItemID = 238641, recipeLevel = 2},
}) do
    assert(not legacy.GetSharedFeast(recipe) and not output.ReadVerifiedStockYield(recipe),
        "Deployment spells and near-match crafting rows do not prove an output")
end
sodFeast.learned = false
assert(not legacy.GetSharedFeast(sodFeast))

local wrathFeasts = {{45554, 34753, 57301}, {57423, 43015, 57426}, {58527, 43478, 58465}, {58528, 43480, 58474}}
for _, pin in ipairs({{"3.4.3", 54261}, {"3.4.5", 63697}}) do
    output = client("classic", pin[1], pin[2])
    for _, ids in ipairs(wrathFeasts) do
        assert(checkFeast(output, ids) == FC.L.craftOutputSharedFeastUse,
            "The historical feast describes group use without an invented capacity or lifetime")
    end
end
for _, pin in ipairs({{"anniversary", "2.5.6", 70577}, {"anniversary", "3.4.5", 63697},
    {"classic", "3.4.5", 63698}, {"classic", "4.4.2", 60895}}) do
    output = client(pin[1], pin[2], pin[3])
    assert(not legacy.GetSharedFeast(cooking(57423, 43015)))
    assert(not output.ReadVerifiedStockYield(cooking(57423, 43015)))
end
output = client("anniversary", "2.5.6", 70577)
local fisher = cooking(42302, 33052)
assert(output.Resolve(fisher).outputMin == 6 and not legacy.GetSharedFeast(fisher),
    "Fisherman's Feast is six individually edible items")

print("Pinned SoD and historical Wrath shared feast crafts and individual servings passed")
