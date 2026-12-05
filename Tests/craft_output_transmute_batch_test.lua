local FC = {target = "era", enchantingTarget = "era"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local output, legacy = FC.CraftOutput, FC.CraftOutputLegacy
local version, build = "1.15.9", 70576
GetBuildInfo = function() return version, tostring(build) end

local season, transmutationQuest = 2, false
C_Seasons = {GetActiveSeason = function() return season end}
C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 82089 and transmutationQuest end}
local fire = {legacy = true, professionId = 171, outputItemID = 7068, yield = 1}
local profile = output.Resolve(fire)
assert(profile.outputMin == 3 and profile.possibleOutputMax == 3 and profile.masteryQuestID == 82089
    and profile.masteryActive == false, "The inactive SoD quest retains the three-unit stock batch")
transmutationQuest = true
profile = output.Resolve(fire)
assert(profile.outputMin == 4 and profile.outputMax == 4 and not profile.possibleOutputMax
    and profile.masteryActive, "The stock floor must preserve SoD's guaranteed extra item")
fire.yield, fire.legacySpellID = 4, 25146
assert(output.Resolve(fire).outputMin == 4, "An already-correct native minimum is not applied twice")
transmutationQuest = false
assert(output.Resolve(fire).outputMin == 3, "The recognized native mastery count can be restored to stock")
season = 0
fire.yield = 1
assert(output.Resolve(fire).outputMin == 3, "Ordinary Era retains the actual stock yield")

local transmutationMaster = true
IsPlayerSpell = function(id) return transmutationMaster and id == 28672 end
for _, client in ipairs({
    {"era", "1.14.3", 43154, 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3}, {"classic", "4.4.2", 60895, 4},
    {"classic", "5.5.4", 70631, 5}, {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12},
    {"forever", "1.60.1", 69876, 1}, {"forever", "1.60.1", 71139, 1},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    local baseSkill = target == "retail" and 2485 or target == "forever" and 2937 or 171
    local cataSkill = target == "retail" and 2482 or 171
    local result = assert(legacy.Read({professionId = baseSkill}, 25146, 7068, major))
    assert(result.minimum == 3 and result.masteryActive == (major >= 2 and true or nil))
    for _, ids in ipairs({{80237, 52303, 2}, {80244, 51950, 3}}) do
        result = legacy.Read({professionId = cataSkill}, ids[1], ids[2], major)
        if major >= 4 then
            assert(result and result.minimum == ids[3] and result.masteryActive and result.masterySpellID == 28672
                and result.bonusPossible and not result.possibleOutputMax,
                "The known stock count keeps mastery separate with an unknown cap")
            transmutationMaster = false
            result = legacy.Read({professionId = cataSkill}, ids[1], ids[2], major)
            assert(result.minimum == ids[3] and result.masteryActive == false and not result.bonusPossible)
            transmutationMaster = true
        else
            assert(not result, "The Cataclysm formula does not qualify on older pins")
        end
    end
end

FC.target, FC.enchantingTarget, version, build = "classic", "classic", "5.5.4", 71089
local unlinked = {legacy = true, professionId = 171}
assert(legacy.Read(unlinked, 42, 51950, 5).minimum == 3, "Linkless Alchemy rows can identify the fixed transmute")
unlinked.professionId = 186
assert(not legacy.Read(unlinked, 42, 51950, 5), "Mining produces the same Pyrium Bar via a different recipe")
unlinked.professionId, unlinked.legacySpellID = 171, 74537
local result = legacy.Read(unlinked, 74537, 51950, 5)
assert(not result or not result.minimum, "An explicit unrelated spell cannot use the linkless fallback")
result = legacy.Read({professionId = 171}, 78866, 54464, 5)
assert(not result or not result.minimum, "Living Elements retains its independent variable output")
build = 71088
result = legacy.Read({professionId = 171}, 80244, 51950, 5)
assert(not result or not result.minimum, "Unaudited builds retain the native quantity")

local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
local samples = {
    {11479, 3577, 1}, {11480, 6037, 1}, {17187, 12360, 1}, {17561, 7080, 1}, {17563, 7080, 1},
    {28566, 21884, 2}, {28582, 21884, 2}, {29688, 23571, 2}, {32765, 25867, 2}, {32766, 25868, 2},
    {53771, 35627, 3}, {57425, 41266, 3}, {60350, 41163, 3},
}
for _, client in ipairs({
    {"era", "1.15.9", 70576, 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"era", "1.14.3", 43154}, {"era", "1.15.9", 70577}, {"anniversary", "2.5.6", 70578},
    {"classic", "3.4.5", 63698}, {"classic", "4.4.2", 60895}, {"forever", "1.60.1", 71139},
}) do
    FC.target, FC.enchantingTarget, version, build = client[1], client[1], client[2], client[3]
    loadOutput("FluxLogistics", FC)
    output = FC.CraftOutput
    for _, ids in ipairs(samples) do
        local recipe = {legacy = true, legacySpellID = ids[1], outputItemID = ids[2], professionId = 171,
            learned = true, outputKind = "item"}
        local result = output.Resolve(recipe)
        if client[4] and ids[3] <= client[4] then
            assert(result and result.outputMin == 1 and result.outputMax == 1,
                "The exact audited spell recovers one item when the native counts are unavailable")
            if client[4] >= 2 then
                assert(result.bonusPossible and result.masteryActive and result.masterySpellID == 28672
                    and not result.possibleOutputMax, "Existing Transmutation Master can add an uncertain bonus")
            end
            assert(not output.Resolve(recipe, {foreign = true}))
            recipe.yield, recipe.yieldMax = 2, 4
            assert(output.Resolve(recipe).outputMin == 2 and output.Resolve(recipe).outputMax == 4,
                "Readable native counts still supply the base")
        else
            assert(not result, "The recipe requires its audited target and minimum expansion")
        end
    end
end

FC.target, FC.enchantingTarget, version, build = "era", "era", "1.15.9", 70576
loadOutput("FluxLogistics", FC)
output = FC.CraftOutput
season, transmutationQuest = 2, true
local arcanite = {legacy = true, legacySpellID = 17187, outputItemID = 12360, professionId = 11611,
    outputKind = "item", learned = true}
profile = assert(output.Resolve(arcanite))
assert(profile.baseOutputMin == 1 and profile.outputMin == 2 and profile.masteryQuestID == 82089,
    "SoD applies the current quest to the recovered native base")
transmutationQuest = false
assert(output.Resolve(arcanite).outputMin == 1)
for field, mismatch in pairs({legacySpellID = 2657, outputItemID = 3577, professionId = 186,
    learned = false, recipeLevel = 2}) do
    local recipe = {}
    for key, value in pairs(arcanite) do recipe[key] = value end
    recipe[field] = mismatch
    recipe.professionSkillLineID = 171
    assert(not output.Resolve(recipe), "Mismatched or unavailable state cannot recover an output")
end
arcanite.legacySpellID, arcanite.recipeID = nil, 17187
assert(not output.Resolve(arcanite), "A legacy index cannot establish missing recipe identity")

print("Pinned stock Alchemy transmutation batches passed")
