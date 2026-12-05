local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local legacy = FC.CraftOutputLegacy
local unpack = table.unpack or unpack
local version, build
GetBuildInfo = function() return version, build end

local expected = {
    {42615, 22448, 22449, 3, 2, 2493},
    {45765, 22449, 22450, 2, 2, 2493},
    {104698, 52721, 52722, 2, 4, 2491},
    {118237, 74249, 74250, 3, 5, 2489},
    {118238, 74250, 74247, 3, 5, 2489},
    {118239, 74247, 74248, 2, 5, 2489},
}
for _, client in ipairs({
    {"anniversary", "2.5.6", 70577, 2}, {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"classic", "4.4.2", 60895, 4}, {"classic", "5.5.4", 70631, 5},
    {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    for _, ids in ipairs(expected) do
        local spell, item, reagent, quantity, first, child = unpack(ids)
        local recipe = {id = spell, professionId = target == "retail" and child or 333}
        if major >= first then
            assert(legacy.Read(recipe, spell, item, major).minimum == quantity)
            if target ~= "retail" then
                recipe.legacy = true
                recipe.reagents = {{itemID = reagent, quantity = 1}}
                assert(legacy.Read(recipe, nil, item, major).minimum == quantity, "Exact unlinked reagent formula")
                recipe.reagents[1].quantity = 2
                assert(not legacy.Read(recipe, nil, item, major), "Different reagent count does not qualify")
            end
        else
            assert(not legacy.Read(recipe, spell, item, major), "Later expansion formula does not qualify")
        end
    end
end

FC.target, FC.enchantingTarget, version, build = "classic", "classic", "5.5.4", 71089
local recipe = {legacy = true, legacySpellID = 42613, professionId = 333, outputItemID = 22448, yield = 1}
local output = FC.CraftOutput
assert(output.Resolve(recipe).outputMin == 1, "Nexus Transformation makes the same output item in a different amount")
recipe.legacySpellID = nil
recipe.reagents = {{itemID = 20725, quantity = 1}} -- Nexus Crystal
assert(output.Resolve(recipe).outputMin == 1, "Removing the spell link does not erase the reagent distinction")
recipe.reagents[1].itemID = 22449
local profile = output.Resolve(recipe)
assert(profile.outputMin == 3 and profile.possibleOutputMax == 3 and not profile.bonusPossible)
recipe.yield = 3
assert(output.Resolve(recipe).outputMin == 3, "The native per-cast count is not multiplied")
recipe.legacySpellID, recipe.professionId, recipe.yield = 42615, 202, 1
recipe.professionSkillLineID = 333
assert(output.Resolve(recipe).outputMin == 1, "Conflicting profession identities do not qualify")
recipe.professionId = 333
build = 71088
assert(output.Resolve(recipe).outputMin == 1, "Unaudited builds retain the native quantity")

local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
for _, client in ipairs({
    {"anniversary", "2.5.6", 70577, true}, {"classic", "3.4.3", 54261, true}, {"classic", "3.4.5", 63697, true},
    {"anniversary", "2.5.6", 70578}, {"era", "1.15.9", 70576}, {"classic", "4.4.2", 60895},
}) do
    FC.target, FC.enchantingTarget, version, build = client[1], client[1], client[2], client[3]
    loadOutput("FluxLogistics", FC)
    output = FC.CraftOutput
    for index = 1, 2 do
        local spell, item, reagent, quantity = unpack(expected[index])
        local shatter = {legacy = true, legacySpellID = spell, professionId = 333, outputItemID = item, learned = true,
            outputKind = "item", reagents = {{itemID = reagent, quantity = 1}}}
        local resolved = output.Resolve(shatter)
        if client[4] then
            assert(resolved and resolved.outputMin == quantity and resolved.outputMax == quantity)
            assert(not output.Resolve(shatter, {foreign = true}))
            shatter.yield, shatter.yieldMax = quantity, quantity + 1
            assert(output.Resolve(shatter).outputMax == quantity + 1, "Existing native ranges remain usable")
            shatter.legacySpellID = nil
            assert(not output.ReadVerifiedStockYield(shatter), "An exact link is required for a missing count")
            shatter.legacySpellID, shatter.professionId = spell, 202
            shatter.professionSkillLineID = 333
            assert(not output.ReadVerifiedStockYield(shatter), "Conflicting profession identities do not qualify")
        else
            assert(not resolved, "Only the audited Anniversary and historical Wrath builds use this fallback")
        end
    end
end

print("Pinned Enchanting conversion output quantities passed")
