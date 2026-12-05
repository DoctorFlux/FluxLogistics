local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local read = FC.CraftOutputLegacy.Read
local version, build
GetBuildInfo = function() return version, build end

local expected = {
    {50599, 4419, 5, 3, nil, 2514}, -- Scroll of Intellect III
    {58476, 4425, 5, 3, nil, 2514}, -- Scroll of Agility III
    {58486, 4426, 5, 3, nil, 2514}, -- Scroll of Strength III
    {50600, 10308, 2, 3, nil, 2514}, -- Scroll of Intellect IV
    {50609, 33460, 2, 3, nil, 2514}, -- Scroll of Spirit VI is in the Classic book in Retail
    {50602, 33458, 2, 3, nil, 2513}, -- Scroll of Intellect VI is in the Outland book
    {50619, 37093, 2, 3, nil, 2512}, -- Scroll of Stamina VII
    {52739, 38682, 2, 3, nil, 2514}, -- Enchanting Vellum
    {52840, 39349, 2, 3, 3}, -- Wrath Armor Vellum II
    {59488, 39350, 2, 3, 3}, -- Wrath Armor Vellum III
    {59499, 37602, 2, 3, 3}, -- Wrath Weapon Vellum
    {59500, 43145, 2, 3, 3}, -- Wrath Weapon Vellum II
    {59501, 43146, 2, 3, 3}, -- Wrath Weapon Vellum III
    {69385, 49632, 5, 3, nil, 2512}, -- Runescroll of Fortitude
    {85785, 62251, 5, 4, nil, 2511}, -- Runescroll of Fortitude II
    {89373, 63308, 5, 4, nil, 2511}, -- Scroll of Protection IX
    {92027, 63388, 3, 4, 5}, -- Dust of Disappearance
    {112045, 79257, 5, 5, nil, 2510}, -- Runescroll of Fortitude III
}

for _, client in ipairs({
    {"era", "1.15.9", 70576, 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3}, {"classic", "4.4.2", 60895, 4},
    {"classic", "5.5.4", 70631, 5}, {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12}, {"forever", "1.60.1", 71139, 1},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    for _, ids in ipairs(expected) do
        local spell, item, count, first, last, child = ids[1], ids[2], ids[3], ids[4], ids[5], ids[6]
        local available = major >= first and (not last or major <= last) and (target ~= "retail" or child)
        local recipe = {professionId = target == "retail" and child or 773, yield = 1}
        local rule = read(recipe, spell, item, major)
        assert((rule and rule.minimum) == (available and count or nil), "Exact batch for Inscription spell " .. spell)
        if target == "classic" then
            recipe.legacy = true
            rule = read(recipe, nil, item, major)
            assert((rule and rule.minimum) == (available and count or nil), "Unique unlinked Inscription output " .. item)
        end
    end
end

FC.target, FC.enchantingTarget, version, build = "classic", "classic", "5.5.4", 71089
local resolve = FC.CraftOutput.Resolve
local recipe = {legacy = true, legacySpellID = 85785, professionId = 773, outputItemID = 62251, yield = 1}
local profile = resolve(recipe)
assert(profile.outputMin == 5 and profile.outputMax == 5 and profile.possibleOutputMax == 5
    and not profile.bonusPossible, "The ordinary profile carries the stock batch")
recipe.yield = 5
assert(resolve(recipe).outputMin == 5, "An already-correct native amount is preserved")
recipe.yield, recipe.legacySpellID = 1, 112045
assert(resolve(recipe).outputMin == 1, "An explicitly different recipe never falls back to the product ID")
recipe.legacySpellID, recipe.professionId = 85785, 333
assert(resolve(recipe).outputMin == 1, "Enchanting cannot inherit an Inscription batch")
assert(not read({professionId = 773}, 110955, 24507, 5), "Non-crafting action rows are excluded")
build = 71088
assert(not read({professionId = 773}, 85785, 62251, 5), "Unaudited builds retain the native quantity")

FC.target, FC.enchantingTarget, version, build = "retail", "retail", "12.1.7", 71138
assert(not read({professionId = 2514}, 85785, 62251, 12), "The wrong Inscription child book cannot qualify")

print("Pinned stock Inscription batch quantities passed")
