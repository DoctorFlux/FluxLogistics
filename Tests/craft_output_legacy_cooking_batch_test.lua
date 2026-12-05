local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local legacy, output = FC.CraftOutputLegacy, FC.CraftOutput
local version, build
GetBuildInfo = function() return version, build end

local expected = {
    {2549, 1017, 3, 1, 2548, true}, -- Seasoned Wolf Kabob
    {6416, 5477, 2, 1, 2548, true}, -- Strider Stew
    {13028, 10841, 4, 1, 2548, true}, -- Goldthorn Tea
    {25659, 21023, 5, 1, 2548, true}, -- Dirge's Kickin' Chimaerok Chops
    {42302, 33052, 6, 2, 2547}, -- Fisherman's Feast
    {45695, 34832, 5, 2, 2548}, -- Captain Rumsey's Lager
    {57435, 43004, 4, 3, 2546}, -- Critter Bites
    {88044, 62672, 5, 4, 2545}, -- South Island Iced Tea
    {105190, 74919, 10, 5, 2544, nil, 5}, -- Pandaren Banquet
    {125120, 86073, 10, 5, 2544, nil, 5}, -- Spicy Salmon
    {145038, 101630, 5, 5, 2544}, -- Noodle Cart Kit
    {145197, 101740, 5, 5, 2544}, -- Grand Pandaren Treasure Noodle Cart Kit
    {125141, 87226, 10, 5, 975, nil, 5}, -- Banquet of the Grill
    {104303, 74648, 10, 5, 976, nil, 5}, -- Sea Mist Rice Noodles
    {125596, 87234, 10, 5, 977, nil, 5}, -- Banquet of the Pot
    {104309, 74653, 10, 5, 978, nil, 5}, -- Steamed Crab Surprise
    {125601, 87244, 10, 5, 979, nil, 5}, -- Great Banquet of the Oven
    {124054, 75038, 10, 5, 980, nil, 5}, -- Mad Brewer's Breakfast
    {1225758, 238637, 2, nil, nil, true}, -- Prowler Steak
    {1225759, 238638, 2, nil, nil, true}, -- Filet o' Flank
    {1225760, 238639, 2, nil, nil, true}, -- Sunrise Omelette
}
local function known(recipe, major, minimum, maximum)
    local low, high = legacy.ReadVerifiedStockBase(recipe, recipe.legacySpellID or recipe.recipeID,
        recipe.outputItemID, major)
    assert(low == minimum and high == (maximum or minimum), "Verified bounds for item " .. recipe.outputItemID)
end

for _, client in ipairs({
    {"era", "1.14.3", 43154, 1}, {"era", "1.15.9", 70576, 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3}, {"classic", "4.4.2", 60895, 4},
    {"classic", "5.5.4", 70631, 5}, {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12},
    {"forever", "1.60.1", 69876, 1}, {"forever", "1.60.1", 71139, 1},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    for _, ids in ipairs(expected) do
        local spell, item, count, first, child, forever, retailCount = ids[1], ids[2], ids[3], ids[4], ids[5], ids[6], ids[7]
        local available = target == "forever" and forever or target ~= "forever" and first and major >= first
        local recipe = {recipeID = spell, professionId = target == "forever" and 2939 or child or 185, outputItemID = item}
        if target ~= "forever" and target ~= "retail" then
            recipe.legacy, recipe.legacySpellID, recipe.professionId = true, spell, 185
        end
        known(recipe, major, available and ((target == "retail" and retailCount) or count) or nil)
    end
end

local brew = {legacy = true, legacySpellID = 124054, professionId = 980, outputItemID = 75038}
FC.target, FC.enchantingTarget, version, build = "classic", "classic", "5.5.4", 71089
known(brew, 5, 10)
brew.professionId = 979
FC.Clients = {ProfessionSkillLineID = function() return 185 end}
known(brew, 5, nil)
brew.professionId, brew.legacySpellID = 980, nil
known(brew, 5, nil)
assert(not legacy.ReadVerifiedStockBase(brew, 124054, 75038, 5), "A caller cannot supply a missing legacy recipe link")
assert(legacy.Read(brew, nil, 75038, 5).minimum == 10, "A unique product may improve an observed count")
FC.Clients = nil
brew.legacySpellID, brew.outputKind = 124054, "special"
known(brew, 5, nil)
brew.outputKind = nil
assert(not legacy.ReadVerifiedStockBase(brew, 125602, 75038, 5), "The supplied spell must match the linked recipe")
assert(not legacy.ReadVerifiedStockBase(brew, 124054, 87246, 5), "The supplied item must match the explicit product")
known({legacy = true, legacySpellID = 124231, professionId = 185, outputItemID = 81410}, 5, 2, 3)
known({legacy = true, legacySpellID = 2659, professionId = 186, outputItemID = 2841}, 5, 2)
FC.target, FC.enchantingTarget, version, build = "retail", "retail", "12.1.7", 71138
known({recipeID = 124231, professionId = 2544, outputItemID = 81410}, 12, 2)
known({recipeID = 124054, professionId = 2544, outputItemID = 75038}, 12, 5)

FC.target, FC.enchantingTarget, version, build = "forever", "forever", "1.60.1", 71139
local committed, staged = {136850}, false
C_Traits = {
    GetConfigIDByTreeID = function(id) if id == 1187 then return 7 end end,
    GetNodeInfo = function(id, node)
        if id == 7 and node == 110289 then return {ID = node, activeRank = 3, entryIDsWithCommittedRanks = committed} end
    end,
    ConfigHasStagedChanges = function() return staged end,
}
local stew = {recipeID = 6416, professionId = 2939, outputItemID = 5477, yield = 1}
known(stew, 1, 2)
local profile = output.Resolve(stew)
assert(profile.outputMin == 2 and profile.possibleOutputMax == 3 and profile.chance == 0.3
    and profile.masteryActive, "Committed Master Chef adds one independent unit to the known batch")
staged = true
profile = output.Resolve(stew)
assert(profile.outputMin == 2 and profile.possibleOutputMax == 3 and not profile.chance)
committed = {}
profile = output.Resolve(stew)
assert(profile.outputMin == 2 and profile.possibleOutputMax == 2 and profile.masteryActive == false)
build = 71140
known(stew, 1, nil)

print("Pinned stock Cooking batches, exact missing-base recovery and Master Chef passed")
