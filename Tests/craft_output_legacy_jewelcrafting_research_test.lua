local FC = {}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local Legacy = FC.CraftOutputLegacy
local version, build
GetBuildInfo = function() return version, build end

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
end

local recipes = {
    {131593, 90395, 76138}, -- River's Heart
    {131686, 90401, 76131}, -- Primordial Ruby
    {131688, 90397, 76139}, -- Wild Jade
    {131690, 90400, 76140}, -- Vermilion Onyx
    {131691, 90399, 76141}, -- Imperial Amethyst
    {131695, 90398, 76142}, -- Sun's Radiance
    {131759, 90406, 76061}, -- Secrets of the Stone
}
local function recipe(spec, professionID)
    return {recipeID = spec[1], outputItemID = spec[2], outputKind = "item", professionId = professionID}
end

for _, pin in ipairs({
    {"classic", "5.5.4", 70631}, {"classic", "5.5.4", "71060"}, {"classic", "5.5.4", 71089},
    {"retail", "12.1.5", 70961}, {"retail", "12.1.7", 71138},
}) do
    client(pin[1], pin[2], pin[3])
    local pandaria = pin[1] == "retail" and 2520 or 755
    for _, spec in ipairs(recipes) do
        local descriptor = recipe(spec, pandaria)
        local research = assert(Legacy.GetJewelcraftingResearch(descriptor))
        assert(research.recipeID == spec[1] and research.itemID == spec[2] and research.inputItemID == spec[3],
            "The spell identifies its own physical Facets container and reagent")
        assert(research.sharedDailyCooldown == (spec[1] ~= 131759), "The Spirit of Harmony research is separate")
        assert(not research.outputMin and not research.outputMax and not research.bonusPossible,
            "The research preview adds no manufactured or opening-loot count")
        assert(not FC.CraftOutput.ReadVerifiedStockYield(descriptor),
            "An absent native quantity stays unknown")
        assert(not FC.CraftOutput.IsVariableRecipe(descriptor),
            "The research still crafts a distinct stock item")
        descriptor.yield = 1
        local profile = assert(FC.CraftOutput.Resolve(descriptor))
        assert(profile.outputMin == 1 and profile.outputMax == 1, "The native count remains authoritative")
        descriptor.outputItemID = spec[3]
        assert(not Legacy.GetJewelcraftingResearch(descriptor), "The uncut input gem is not the crafted result")
        descriptor.outputItemID, descriptor.recipeID = spec[2], 84038
        assert(not Legacy.GetJewelcraftingResearch(descriptor), "The item cannot qualify a different spell")
    end
end

local exact = recipe(recipes[1], 755)
exact.professionSkillLineID = 2520
assert(Legacy.GetJewelcraftingResearch(exact), "Retail accepts both canonical profession identities")
exact.professionSkillLineID = 2521
assert(not Legacy.GetJewelcraftingResearch(exact), "The wrong Jewelcrafting tier is rejected")
exact.professionSkillLineID, exact.professionId = 2520, 773
assert(not Legacy.GetJewelcraftingResearch(exact), "Contradictory parent evidence is rejected")
exact.professionId, exact.recipeLevel = 755, 2
assert(not Legacy.GetJewelcraftingResearch(exact), "Adjustable recipe levels do not use static discovery metadata")
exact.recipeLevel, exact.learned = nil, false
assert(not Legacy.GetJewelcraftingResearch(exact), "The selected recipe cannot explicitly be unlearned")
exact.learned, exact.outputKind = true, "service"
assert(not Legacy.GetJewelcraftingResearch(exact), "A service does not physically create Facets")
exact.outputKind, exact.outputItemID = "item", 90397
assert(not Legacy.GetJewelcraftingResearch(exact), "Same-named Facets have distinct IDs")

client("classic", "5.5.4", 71089)
local legacy = {legacy = true, id = 4, legacySpellID = 131593, professionId = 25229,
    professionSkillLineID = 755, outputItemID = 90395, outputKind = "item"}
FC.Clients = {ProfessionSkillLineID = function(id) if id == 25229 then return 755 end end}
assert(Legacy.GetJewelcraftingResearch(legacy), "An exact legacy spell link and normalized opener qualify")
legacy.id, legacy.legacySpellID = 131593, nil
assert(not Legacy.GetJewelcraftingResearch(legacy), "An arbitrary legacy row index cannot substitute for its spell link")
legacy.legacySpellID = 131593
client("classic", "4.4.2", 60895)
assert(not Legacy.GetJewelcraftingResearch(legacy), "An earlier progression build cannot borrow the Pandaria result")
client("classic", "5.5.4", 71090)
assert(not Legacy.GetJewelcraftingResearch(legacy), "An unaudited progression build retains only its native details")
client("forever", "1.60.1", 71139)
assert(not Legacy.GetJewelcraftingResearch(legacy), "Forever does not inherit Pandaria research")
client("retail", "12.1.7", 71138)
assert(not Legacy.GetJewelcraftingResearch(legacy), "Retail requires its modern recipe identity")

print("Exact Mists and Retail Jewelcrafting research container and discovery scopes passed")
