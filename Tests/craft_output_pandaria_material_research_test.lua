local FC = {}
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", FC)
local Legacy = FC.CraftOutputLegacy
local version, build
GetBuildInfo = function() return version, build end

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
    -- The running addon caches its client's major version once per load.
    loadOutput("FluxLogistics", FC)
end

local crafts = {
    {125557, 92960, 197, 2536, true}, -- Imperial Silk daily craft
    {130325, 82447, 197, 2536}, -- Song of Harmony
    {131865, 72163, 165, 2528}, -- Magnificent Hide
    {138646, 94111, 164, 2473, true}, -- Lightning Steel Ingot
    {140040, 72163, 165, 2528, true}, -- Magnificence of Leather
    {140041, 72163, 165, 2528, true}, -- Magnificence of Scales
    {142976, 98617, 165, 2528, true}, -- Hardened Magnificent Hide
    {143011, 98619, 197, 2536, true}, -- Celestial Cloth
    {143255, 98717, 164, 2473, true}, -- Balanced Trillium Ingot
    {146921, 98717, 164, 2473}, -- Accelerated Balanced Trillium Ingot
    {146923, 98617, 165, 2528}, -- Accelerated Hardened Magnificent Hide
    {146925, 98619, 197, 2536}, -- Accelerated Celestial Cloth
}

for _, pin in ipairs({
    {"classic", "5.5.4", 70631}, {"classic", "5.5.4", "71060"}, {"classic", "5.5.4", 71089},
    {"retail", "12.1.5", 70961}, {"retail", "12.1.7", 71138},
}) do
    local retail = pin[1] == "retail"
    client(pin[1], pin[2], pin[3])
    for _, craft in ipairs(crafts) do
        local descriptor = {recipeID = craft[1], outputItemID = craft[2], outputKind = "item", learned = true,
            professionId = craft[3], professionSkillLineID = retail and craft[4] or nil}
        local research = Legacy.GetPandariaMaterialResearch(descriptor)
        if craft[5] then
            assert(research and research.recipeID == craft[1] and research.itemID == craft[2],
                "The daily research belongs to the exact physical craft")
            assert(not research.chance and not research.outputMin and not research.outputMax,
                "Learning a recipe does not add manufactured units or imply a proc rate")
        else
            assert(not research, "Creating the same material by another formula does not imply discovery")
        end
        local profile = assert(FC.CraftOutput.Resolve(descriptor))
        assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1
            and not FC.CraftOutput.IsVariableRecipe(descriptor),
            "The exact item still has one guaranteed unit and one stock identity")
        assert(not FC.CraftOutput.Resolve(descriptor, {foreign = true}),
            "The fallback is limited to the local profession")
    end
end

local cocoon = {recipeID = 125557, professionId = 197, professionSkillLineID = 2536, outputItemID = 92960}
local research = assert(Legacy.GetPandariaMaterialResearch(cocoon))
assert(research.openingItemID == 82447 and research.itemID == 92960 and not research.openingQuantity,
    "Imperial Silk comes from opening the physical Cocoon")
cocoon.outputItemID = 82447
assert(not Legacy.GetPandariaMaterialResearch(cocoon) and not FC.CraftOutput.ReadVerifiedStockYield(cocoon),
    "The direct craft cannot credit an item from opening the cocoon")
cocoon.outputItemID, cocoon.professionSkillLineID = 92960, 2537
assert(not Legacy.GetPandariaMaterialResearch(cocoon) and not FC.CraftOutput.ReadVerifiedStockYield(cocoon),
    "A different expansion's Tailoring skill line cannot claim the recipe")
cocoon.professionSkillLineID, cocoon.recipeLevel = 2536, 2
assert(not Legacy.GetPandariaMaterialResearch(cocoon) and not FC.CraftOutput.ReadVerifiedStockYield(cocoon),
    "An adjustable selected level keeps its native output")

client("classic", "5.5.4", 71089)
local leather = {legacy = true, id = 4, legacySpellID = 140040, outputItemID = 72163, professionId = 165}
assert(Legacy.GetPandariaMaterialResearch(leather).sharedCooldownRecipeID == 140041)
leather.legacySpellID = 140041
assert(Legacy.GetPandariaMaterialResearch(leather).sharedCooldownRecipeID == 140040)
leather.legacySpellID = nil
assert(not Legacy.GetPandariaMaterialResearch(leather) and not FC.CraftOutput.ReadVerifiedStockYield(leather)
    and not Legacy.Read(leather, 140041, 72163, 5),
    "A linkless Magnificent Hide row cannot establish which process creates it")
leather.legacySpellID, leather.yield, leather.yieldMax = 140041, 2, 2
assert(FC.CraftOutput.Resolve(leather).outputMin == 2, "A larger native result remains authoritative")

for _, pin in ipairs({
    {"classic", "4.4.2", 60895}, {"classic", "5.5.4", 71090},
    {"forever", "1.60.1", 71139}, {"retail", "12.1.7", 71139},
}) do
    client(pin[1], pin[2], pin[3])
    local unverified = {recipeID = 143255, professionId = 164, outputItemID = 98717}
    assert(not Legacy.GetPandariaMaterialResearch(unverified) and not FC.CraftOutput.ReadVerifiedStockYield(unverified),
        "A build outside the audited recipe scope retains native behavior")
end

print("Exact Pandaria daily material research, cocoon opening, and alternate item yields passed")
