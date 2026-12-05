local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local output, legacy = FC.CraftOutput, FC.CraftOutputLegacy
local version, build = "5.5.4", 71089
GetBuildInfo = function() return version, build end
local elixirMaster = false
IsPlayerSpell = function(id) return elixirMaster and id == 28677 end

local shared = {
    {17634, 13506, 2485}, {17635, 13510, 2485}, {17636, 13511, 2485}, {17637, 13512, 2485},
    {28587, 22851, 2484}, {28588, 22853, 2484}, {28589, 22854, 2484}, {28590, 22861, 2484}, {28591, 22866, 2484},
    {53901, 46376, 2483}, {53902, 46379, 2483}, {53903, 46377, 2483}, {54213, 46378, 2483},
}
local function quantity(major, spell, item, skill)
    local recipe = {id = spell, professionId = skill or 171, outputItemID = item, yield = 1}
    local result = legacy.Read(recipe, spell, item, major)
    return result and result.minimum
end

for _, client in ipairs({
    {"3.4.3", 54261, 3}, {"3.4.5", 63697, 3}, {"4.4.2", 60895, 4},
    {"5.5.4", 70631, 5}, {"5.5.4", 71060, 5}, {"5.5.4", 71089, 5},
}) do
    local major = client[3]
    version, build = client[1], client[2]
    for _, ids in ipairs(shared) do
        assert(quantity(major, ids[1], ids[2]) == 2, "Two per cast on this Classic pin")
    end
    assert(quantity(major, 17638, 13513) == (major < 5 and 2 or nil), "Chromatic Resistance ends before MoP")
    assert(quantity(major, 42736, 33208) == (major == 4 and 2 or nil), "Only Cataclysm's Chromatic Wonder yields two")
    assert(not quantity(major, 80720, 58086), "Cataclysm's own flask recipes keep the native count")
    assert(not quantity(major, 114769, 76084), "Pandaria's own flask recipes keep the native count")
end

local recipe = {legacy = true, professionId = 171, outputItemID = 13512, yield = 1}
local profile = output.Resolve(recipe)
assert(profile.outputMin == 2 and profile.outputMax == 2 and profile.possibleOutputMax == 2
    and profile.masterySpellID == 28677 and profile.masteryActive == false,
    "An exact unlinked flask recipe gets the same base and unlearned mastery state")
elixirMaster = true
profile = output.Resolve(recipe)
assert(profile.outputMin == 2 and profile.outputMax == 2 and profile.masteryActive and profile.bonusPossible
    and not profile.possibleOutputMax, "Elixir Master independently adds possible output with no inferred cap")
recipe.legacySpellID, recipe.yield = 17637, 2
assert(output.Resolve(recipe).outputMin == 2, "An already-correct native minimum is not applied twice")
recipe.legacySpellID, recipe.yield = 17636, 1
assert(output.Resolve(recipe).outputMin == 1, "An explicit mismatched spell is not rescued by the output ID")

FC.target, FC.enchantingTarget = "retail", "retail"
for _, client in ipairs({{"12.1.5", 70961}, {"12.1.7", 71138}}) do
    version, build = client[1], client[2]
    for _, ids in ipairs(shared) do
        assert(quantity(12, ids[1], ids[2], ids[3]) == 2, "Retail's exact expansion skill line qualifies")
        assert(not quantity(12, ids[1], ids[2], 2481), "An unrelated expansion skill line does not qualify")
    end
end
assert(not quantity(12, 17638, 13513) and not quantity(12, 42736, 33208), "Removed Retail recipes stay unlisted")
FC.target, FC.enchantingTarget, version, build = "anniversary", "anniversary", "2.5.6", 70577
assert(not quantity(2, 17637, 13512) and not quantity(2, 28587, 22851), "TBC predates the two-flask reform")
FC.target, FC.enchantingTarget, version, build = "forever", "forever", "1.60.1", 71139
assert(not quantity(1, 17637, 13512, 2937), "Forever's native one-flask output is independent")
FC.target, FC.enchantingTarget, version, build = "classic", "classic", "5.5.4", 71088
assert(not quantity(5, 17637, 13512), "An unaudited build uses the native count")

local originalFlasks = {
    {17634, 13506, 1}, {17635, 13510, 1}, {17636, 13511, 1}, {17637, 13512, 1}, {17638, 13513, 1},
    {28587, 22851, 2}, {28588, 22853, 2}, {28589, 22854, 2}, {28590, 22861, 2}, {28591, 22866, 2}, {42736, 33208, 2},
}
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
GetBuildInfo = function() return version, tostring(build) end
C_Item = {GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 0, 3 end}
for _, client in ipairs({
    {"era", "1.15.9", 70576, 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"era", "1.15.9", 70577}, {"anniversary", "2.5.6", 70578}, {"classic", "3.4.5", 63698},
}) do
    FC.target, FC.enchantingTarget, version, build = client[1], client[1], client[2], client[3]
    loadOutput("FluxLogistics", FC)
    output = FC.CraftOutput
    for _, ids in ipairs(originalFlasks) do
        local flask = {legacy = true, legacySpellID = ids[1], outputItemID = ids[2], professionId = 171, learned = true}
        local forecast = output.Resolve(flask)
        if client[4] and client[4] >= ids[3] then
            local amount = client[4] == 3 and ids[1] ~= 42736 and 2 or 1
            assert(forecast and forecast.baseOutputMin == amount and forecast.baseOutputMax == amount)
            assert(not output.Resolve(flask, {foreign = true}))
            if client[4] >= 2 then
                assert(forecast.masteryActive and forecast.masterySpellID == 28677 and forecast.bonusPossible,
                    "Elixir Master remains independent of the exact native-missing base")
            end
            flask.yield, flask.yieldMax = 3, 4
            forecast = output.Resolve(flask)
            assert(forecast.baseOutputMin == 3 and forecast.baseOutputMax == 4,
                "Both readable native amounts remain authoritative")
        else
            assert(not forecast, "A flask needs the audited build and the exact expansion")
        end
    end
end
FC.target, FC.enchantingTarget, version, build = "anniversary", "anniversary", "2.5.6", 70577
loadOutput("FluxLogistics", FC)
for _, mismatch in ipairs({
    {legacy = true, id = 17637, professionId = 171, outputItemID = 13512},
    {legacy = true, legacySpellID = 17637, professionId = 171, outputItemID = 13510},
    {legacy = true, legacySpellID = 17637, professionId = 202, professionSkillLineID = 171, outputItemID = 13512},
    {legacy = true, legacySpellID = 1213546, professionId = 171, outputItemID = 233964},
}) do
    assert(not FC.CraftOutput.ReadVerifiedStockYield(mismatch), "Exact build, spell, item, and profession identity are required")
end

print("Pinned stock Alchemy flask batch quantities passed")
