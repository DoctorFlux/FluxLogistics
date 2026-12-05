local FC = {}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputInscription"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local Inscription = FC.CraftOutputInscription
local version, build
GetBuildInfo = function() return version, build end

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
end

local function check(recipe, available, discovers)
    local minimum, maximum = Inscription.ReadScrollOfWisdomYield(recipe)
    local research = Inscription.GetScrollOfWisdomResearch(recipe)
    if available then
        assert(minimum == 1 and maximum == 1, "The exact inventory result is one Scroll of Wisdom")
        assert(not FC.CraftOutput.IsVariableRecipe(recipe), "Learning a glyph does not change the inventory item")
        local profile = assert(FC.CraftOutput.Resolve(recipe, {skipModern = true}))
        assert(profile.outputMin == 1 and profile.outputMax == 1)
        assert((profile.inscriptionResearch ~= nil) == discovers)
        local bonus = FC.CraftOutput.BonusText(profile)
        assert(not discovers or bonus:find(FC.L.craftOutputScrollResearchDiscovery, 1, true))
    else
        assert(minimum == nil and maximum == nil, "An unmatched recipe keeps the native output")
    end
    if discovers then
        assert(research and research.recipeID == 112996 and research.itemID == 79731
            and research.olderGlyphsAfterPandaria == true)
        assert(not research.outputMin and not research.outputMax and not research.chance,
            "The glyph research never becomes a second inventory item or a guaranteed outcome")
    else
        assert(not research, "This client or recipe does not qualify for the research effect")
    end
end

local modern = {recipeID = 112996, outputItemID = 79731, professionId = 773, outputKind = "item", learned = true}
local legacy = {legacy = true, id = 6, legacySpellID = 112996, outputItemID = 79731,
    professionId = 45357, professionSkillLineID = 773, learned = true}
FC.Clients = {ProfessionSkillLineID = function(id) if id == 45357 then return 773 end end}

for _, pin in ipairs({70631, "71060", 71089}) do
    client("classic", "5.5.4", pin)
    check(modern, true, true)
    check(legacy, true, true)
end

legacy.id, legacy.legacySpellID = 112996, nil
check(legacy, false, false)
legacy.legacySpellID = 112996
legacy.professionId = 171
check(legacy, false, false)
legacy.professionId = 45357

for _, pin in ipairs({{"12.1.5", 70961}, {"12.1.7", 71138}}) do
    client("retail", pin[1], pin[2])
    modern.professionSkillLineID = 2510
    check(modern, true, false)
    check(legacy, false, false)
    modern.professionSkillLineID = 2511
    check(modern, false, false)
end
modern.professionSkillLineID = nil
check(modern, true, false)

client("classic", "5.5.4", 71089)
modern.recipeID = 61177
check(modern, false, false)
modern.recipeID, modern.outputItemID = 112996, 141644
check(modern, false, false)
modern.outputItemID, modern.recipeLevel = 79731, 2
check(modern, false, false)
modern.recipeLevel, modern.learned = nil, false
check(modern, false, false)
modern.learned, modern.outputKind = true, "service"
check(modern, false, false)
modern.outputKind = "item"
for _, pin in ipairs({
    {"classic", "4.4.2", 60895}, {"classic", "5.5.4", 71090},
    {"forever", "1.60.1", 71139}, {"retail", "12.1.7", 71139},
}) do
    client(pin[1], pin[2], pin[3])
    check(modern, false, false)
end

print("Exact Scroll of Wisdom item yield and Mists-only glyph research passed")
