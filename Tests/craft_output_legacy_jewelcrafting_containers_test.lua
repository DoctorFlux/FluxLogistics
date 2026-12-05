local FC = {}
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", FC)
local Legacy = FC.CraftOutputLegacy
local version, build
GetBuildInfo = function() return version, build end

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
    loadOutput("FluxLogistics", FC)
end

local containers = {
    {47280, 35945, 2523, 2}, -- Brilliant Glass
    {62242, 44943, 2522, 3}, -- Icy Prism
    {73478, 52304, 2521, 4}, -- Fire Prism
    {140050, 95469, 2520, 5}, -- Serpent's Heart
}
local function check(recipe, available, designs)
    local opening = Legacy.GetJewelcraftingContainerOpening(recipe)
    local minimum, maximum = FC.CraftOutput.ReadVerifiedStockYield(recipe)
    if available then
        assert(opening and opening.recipeID == (recipe.legacySpellID or recipe.recipeID)
            and opening.itemID == recipe.outputItemID, "The preview follows the exact container SKU")
        assert(opening.mayContainDesigns == designs and not opening.outputMin and not opening.outputMax
            and not opening.chance, "Opening outcomes are qualitative and separate from the craft")
        assert(minimum == 1 and maximum == 1, "The spell guarantees one container")
        local profile = assert(FC.CraftOutput.Resolve(recipe))
        assert(profile.outputMin == 1 and profile.outputMax == 1 and not FC.CraftOutput.IsVariableRecipe(recipe),
            "The container remains an ordinary fixed inventory output")
        assert(not FC.CraftOutput.Resolve(recipe, {foreign = true}),
            "Missing-output recovery stays scoped to the local profession")
    else
        assert(not opening and not minimum and not maximum, "Unverified combinations retain native behavior")
    end
end

for _, pin in ipairs({
    {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"classic", "4.4.2", 60895, 4},
    {"classic", "5.5.4", 70631, 5}, {"classic", "5.5.4", "71060", 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12},
}) do
    local target = pin[1]
    client(target, pin[2], pin[3])
    for _, row in ipairs(containers) do
        local glass = row[1] == 47280
        local recipe = {recipeID = row[1], outputItemID = glass and target == "classic" and 191061 or row[2],
            professionId = 755, professionSkillLineID = target == "retail" and row[3] or nil,
            learned = true, outputKind = "item"}
        check(recipe, pin[4] >= row[4], target == "classic" and row[1] == 140050 and true or nil)
        if glass then
            recipe.outputItemID = target == "classic" and 35945 or 191061
            check(recipe, false)
        end
    end
end

local icy = {recipeID = 62242, outputItemID = 44943, professionId = 755, professionSkillLineID = 2523}
check(icy, false)
icy.professionSkillLineID = 2522
icy.outputItemID = 36766 -- Dragon's Eye is possible opening loot, never the crafted item.
check(icy, false)
icy.outputItemID, icy.recipeLevel = 44943, 2
check(icy, false)
icy.recipeLevel, icy.yield, icy.yieldMax = nil, 2, 2
assert(FC.CraftOutput.Resolve(icy).outputMin == 2, "A larger native batch remains authoritative")

client("classic", "5.5.4", 71089)
local legacy = {legacy = true, id = 4, legacySpellID = 140050, professionId = 25229,
    professionSkillLineID = 755, outputItemID = 95469}
FC.Clients = {ProfessionSkillLineID = function(id) if id == 25229 then return 755 end end}
check(legacy, true, true)
legacy.id, legacy.legacySpellID = 140050, nil
check(legacy, false)
legacy.legacySpellID, legacy.outputItemID = 140050, 90470 -- Design: Jade Owl
check(legacy, false)
legacy.outputItemID = 95469
for _, pin in ipairs({
    {"era", "1.15.9", 70576}, {"forever", "1.60.1", 71139}, {"classic", "5.5.4", 71090},
}) do
    client(pin[1], pin[2], pin[3])
    check(legacy, false)
end

print("Exact legacy Jewelcrafting container yields and separate opening outcomes passed")
