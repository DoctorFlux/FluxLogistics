local namespace = {target = "retail"}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputInscription", "CraftOutputSalvage"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", namespace)
end
local get = namespace.CraftOutputInscription.Get

local function check(recipeID, kind, skillLineID, nominalItemID)
    local rule = assert(get(recipeID, 773))
    assert(rule.recipeID == recipeID and rule.kind == kind and rule.skillLineID == skillLineID)
    assert(rule.nominalItemID == nominalItemID and not rule.itemID and not rule.candidateItemIDs)
    assert(not rule.outputMin and not rule.outputMax and not rule.chance)
    assert(get(recipeID, skillLineID) and not get(recipeID, 755))
    return rule
end

for _, id in ipairs({165304, 165456, 165460, 165461, 165463, 165564}) do check(id, "research", 2514, 141644) end
check(165464, "research", 2513, 141644)
check(165465, "research", 2512, 141644)
check(165466, "research", 2511, 141644)
check(165467, "research", 2510, 141644)
assert(not get(165467, 2514) and not get(165467), "a foreign tier cannot qualify the recipe")

for _, id in ipairs({191659, 192859, 192890}) do check(id, "darkmoon-card", 2508, 128712) end
for _, id in ipairs({278527, 256245, 256246}) do check(id, "darkmoon-card", 2507, 153598) end
check(163294, "darkmoon-card", 2509, 112270)
assert(not check(324035, "darkmoon-card", 2756, 177874).blankCardItemIDs)
assert(not check(324036, "darkmoon-card", 2756, 177876).blankCardItemIDs)
assert(not check(324037, "darkmoon-card", 2756, 177875).blankCardItemIDs)
assert(not check(324039, "darkmoon-card", 2756, 177873).blankCardItemIDs)
local blank = check(311441, "darkmoon-card", 2756, 173066).blankCardItemIDs
assert(table.concat(blank, ",") == "177840,177841,177842,177843")
blank[1] = 1
assert(get(311441, 773).blankCardItemIDs[1] == 177840, "the data returned to callers is detached")

local book = check(64051, "ritual-book", 2512, 45854)
assert(book.nominalQuantity == 1 and table.concat(book.knownItemIDs, ",") == "45850,45851,45852,45853")
local receipts = check(176513, "merchant-receipt", 2509, 119126)
assert(receipts.nominalQuantity == 2 and #receipts.knownItemIDs == 10
    and receipts.knownItemIDs[1] == 118592 and receipts.knownItemIDs[10] == 119102)
receipts.knownItemIDs[1] = 1
assert(get(176513, 773).knownItemIDs[1] == 118592)

for _, id in ipairs({383512, 383325, 86609, 166669, 167950, 112996, 444224, 1230079, 1230070, 79318}) do
    assert(not get(id, 773), "item-use outputs, targeted recipes and unrelated fixed recipes are excluded")
end

for _, target in ipairs({"retail", "classic"}) do
    namespace.target = target
    check(59502, "darkmoon-card", 2514, 44316)
    check(59503, "darkmoon-card", 2513, 44317)
    check(59504, "darkmoon-card", 2512, 44318)
    check(86615, "darkmoon-card", 2511, 61987)
    check(111830, "darkmoon-card", 2510, 79318)
    check(130407, "darkmoon-card", 2510, 79318)
end
assert(not get(165304, 773) and not get(163294, 773) and not get(311441, 773))
assert(not get(176513, 773) and not check(64051, "ritual-book", 2512, 45854).nominalQuantity)
assert(not get(61177, 773), "older research is handled by its historical provider")

do
    local output = namespace.CraftOutput
    local recipes = {
        {48247, 37168, "37140,37143,37156"},
        {59480, 44142, "37145,37147,37159,37160"},
        {59487, 44161, "44165,44144,44145,44146,44147"},
        {59491, 44163, "44143,44154,44155,44156,44157"},
    }
    local version, build
    GetBuildInfo = function() return version, build end
    C_Item = {GetItemNameByID = function(id) return "Card " .. id end}
    for _, client in ipairs({
        {"classic", "3.4.3", 54261}, {"classic", "3.4.5", 63697},
        {"classic", "4.4.2", 60895, true}, {"classic", "5.5.4", 70631, true},
        {"classic", "5.5.4", 71060, true}, {"classic", "5.5.4", 71089, true},
        {"retail", "12.1.5", "70961", true}, {"retail", "12.1.7", 71138, true},
    }) do
        namespace.target, version, build = client[1], client[2], client[3]
        for _, entry in ipairs(recipes) do
            local recipeID, placeholder = entry[1], entry[2]
            local rule = check(recipeID, "tarot-card", 2514, placeholder)
            local profile = assert(output.GetVariableOutput({id = recipeID, professionId = 773, outputItemID = placeholder}))
            local text, caption = output.VariableOutputText(profile)
            assert(caption == namespace.L.craftOutputTarotCard and type(caption) == "string")
            assert(output.IsVariableRecipeID(recipeID) and not output.IsVariableRecipe(recipeID, 2512))
            assert(not output.IsVariableOutputItem(recipeID, placeholder) and not get(placeholder, 773))
            if client[4] then
                assert(rule.nominalQuantity == 1 and table.concat(rule.knownItemIDs, ",") == entry[3])
                assert(table.concat(profile.candidateItemIDs, ",") == entry[3]
                    and text:find("Card " .. rule.knownItemIDs[1], 1, true))
                assert(output.CanRecordVariableOutput(recipeID) and output.CanRecordVariableBatch(recipeID))
                assert(output.IsVariableMainItem(recipeID, rule.knownItemIDs[1]))
                rule.knownItemIDs[1] = 100
                assert(table.concat(get(recipeID, 773).knownItemIDs, ",") == entry[3])
            else
                assert(not (rule.nominalQuantity or rule.knownItemIDs or profile.candidateItemIDs))
                assert(not output.CanRecordVariableOutput(recipeID) and not output.CanRecordVariableBatch(recipeID))
            end
        end
        for _, assembly in ipairs({48239, 59953, 59962}) do assert(not get(assembly, 773)) end
    end
    assert(not output.IsVariableOutputItem(59480, 44143), "A Demons card cannot count as a Swords result")
    assert(not output.IsVariableOutputItem(48247, 37157) and not output.IsVariableOutputItem(48247, 37158)
        and not output.IsVariableOutputItem(48247, 37163) and not output.IsVariableOutputItem(48247, 37145),
        "Deprecated Rogues cards, assembled decks and another Tarot family cannot count as Mysterious Tarot results")
    build = 70961
    assert(not get(59480, 773), "The pinned build and client version must match")
    version, build, namespace.target = "12.1.7", 71138, "anniversary"
    assert(not get(59480, 773))
    namespace.target = "classic"
    C_Item, GetBuildInfo = nil, nil
end

issecretvalue = function(value) return value == 130407 or value == 773 end
assert(not get(130407, 2510) and not get(111830, 773))
issecretvalue = nil
for _, target in ipairs({"era", "anniversary", "forever", "unsupported"}) do
    namespace.target = target
    assert(not get(111830, 773))
end

local getMassMilling = namespace.CraftOutputInscription.GetMassMilling
namespace.target = "retail"
for _, example in ipairs({
    {190381, 2509, 109124, 114931},
    {209659, 2508, 124102, 136926},
    {210116, 2508, 128304, 129032},
    {298927, 2507, 168487, 168487},
    {359490, 2756, 187699, 187699},
}) do
    local spellID, skill, input, nominal = example[1], example[2], example[3], example[4]
    local milling = assert(getMassMilling(spellID, 773))
    assert(milling.kind == "mass-milling" and milling.recipeID == spellID and milling.skillLineID == skill
        and milling.inputItemID == input and milling.inputQuantity == 20 and milling.nominalItemID == nominal)
    assert(not milling.knownItemIDs and not milling.nominalQuantity and not milling.chance)
    assert(getMassMilling(spellID, skill) and not getMassMilling(spellID, 2514))
end
for _, id in ipairs({51005, 382982, 382984, 382986, 382987, 382981, 444224, 1230079}) do
    assert(not getMassMilling(id, 773), "targeted milling and fixed recipes use separate paths")
end
issecretvalue = function(value) return value == 190381 or value == 773 end
assert(not getMassMilling(190381, 2509) and not getMassMilling(209659, 773))
issecretvalue = nil
for _, target in ipairs({"classic", "era", "anniversary", "forever", "unsupported"}) do
    namespace.target = target
    assert(not getMassMilling(190381, 773))
end

do
    local read = namespace.CraftOutputSalvage.Read
    local preview = namespace.CraftOutput.SalvagePreviewText
    local currentRecipe, learned, isSalvage, foreign = nil, true, true, false
    namespace.target = "retail"
    C_TradeSkillUI = {GetRecipeInfo = function()
        return {recipeID = currentRecipe, learned = learned, isSalvageRecipe = isSalvage}
    end}
    namespace.Catalog = {IsForeignSession = function() return foreign end}

    local algariCards = {222654, 222663, 222672, 222681}
    local thalassianCards = {245830, 245838, 245847, 245856}
    local recipes = {
        {444224, 222681, "ascension", 2, algariCards}, {444225, 222672, "vivacity", 2, algariCards},
        {444226, 222654, "symbiosis", 2, algariCards}, {444227, 222663, "radiance", 2, algariCards},
        {1230078, 245838, "void", 1, thalassianCards}, {1230080, 245847, "rot", 1, thalassianCards},
        {1230082, 245830, "hunt", 1, thalassianCards}, {1230084, 245856, "blood", 1, thalassianCards},
        {1230079, 245838, "void", 2}, {1230081, 245847, "rot", 2},
        {1230083, 245830, "hunt", 2}, {1230085, 245856, "blood", 2},
    }
    for _, recipe in ipairs(recipes) do
        local recipeID, firstOutput, suit, quantity, cards = recipe[1], recipe[2], recipe[3], recipe[4], recipe[5]
        currentRecipe = recipeID
        local function checkTarget(input)
            local profile = assert(read(recipeID, input))
            local card = profile.cardOutput
            assert(profile.recipeID == recipeID and profile.inputItemID == input and not profile.conversion)
            assert(card.suit == suit and card.inputQuantity == quantity and #card.outputItemIDs == 8)
            for index, itemID in ipairs(card.outputItemIDs) do assert(itemID == firstOutput + index - 1) end
            local text = assert(preview({inputItemID = input, inputQuantity = quantity, bonus = profile}))
            assert(text:find("Material per craft: " .. quantity, 1, true))
            assert(text:find("Ace through Eight of " .. namespace.L.craftOutputTargetedCardSuits[suit], 1, true))
            assert(not get(recipeID, 773), "targeted output must use the exact selected material")
            return card
        end
        if cards then
            for _, firstInput in ipairs(cards) do
                for input = firstInput, firstInput + 7 do
                    if firstInput == firstOutput then
                        assert(not read(recipeID, input), "cards in the output suit are invalid inputs")
                    else
                        checkTarget(input)
                    end
                end
            end
            assert(not read(recipeID, cards == algariCards and 245830 or 222654))
            assert(not read(recipeID, 245802))
        else
            for _, input in ipairs({245802, 245806, 251923}) do checkTarget(input) end
            assert(not read(recipeID, 245801) and not read(recipeID, 245805) and not read(recipeID, firstOutput))
        end
    end

    local id, input = 1230078, 245830
    currentRecipe = id
    local profile = assert(read(id, input))
    profile.cardOutput.outputItemIDs[1] = 1
    assert(read(id, input).cardOutput.outputItemIDs[1] == 245838)
    assert(not read(id, input + 0.5) and not read(id, 245846))
    local mismatch = preview({inputItemID = input, inputQuantity = 2, bonus = profile})
    assert(mismatch:find(namespace.L.craftOutputSalvageVariable, 1, true))
    assert(not mismatch:find("Ace through Eight", 1, true))
    learned = false
    assert(not read(id, input))
    learned, isSalvage = true, false
    assert(not read(id, input))
    isSalvage, foreign = true, true
    assert(not read(id, input))
    foreign, currentRecipe = false, 1230080
    assert(not read(id, input))
    currentRecipe = id
    issecretvalue = function(value) return value == input end
    assert(not read(id, input))
    issecretvalue = nil
    namespace.target = "forever"
    assert(not read(id, input))
    namespace.Catalog, C_TradeSkillUI = nil, nil
end

do
    local read = namespace.CraftOutputSalvage.Read
    local preview = namespace.CraftOutput.SalvagePreviewText
    local info = {learned = true, isSalvageRecipe = true}
    local foreign = false
    namespace.target = "retail"
    C_TradeSkillUI = {GetRecipeInfo = function() return info end}
    namespace.Catalog = {IsForeignSession = function() return foreign end}
    for _, recipe in ipairs({
        {388274, "fire", {194785, 194786, 194787, 194788, 194789, 194790, 194792, 194799}},
        {388280, "frost", {194791, 194793, 194794, 194795, 194796, 194797, 194798, 194800}},
        {388281, "earth", {194809, 194810, 194811, 194812, 194813, 194814, 194815, 194816}},
        {388282, "air", {194801, 194802, 194803, 194804, 194805, 194806, 194807, 194808}},
    }) do
        local recipeID, element, valid = recipe[1], recipe[2], {}
        info.recipeID = recipeID
        for _, itemID in ipairs(recipe[3]) do valid[itemID] = true end
        for itemID = 194785, 194816 do
            local output = read(recipeID, itemID)
            if valid[itemID] then
                assert(output and output.recipeID == recipeID and output.inputItemID == itemID)
                assert(output.extraction.element == element and output.extraction.inputQuantity == 1)
                assert(not (output.extraction.minimum or output.extraction.outputItemID or output.extraction.outputItemIDs))
                local label = preview({inputItemID = itemID, inputQuantity = 1, bonus = output})
                assert(label:find("Material per craft: 1", 1, true))
                assert(label:find("Elemental output: " .. namespace.L.craftOutputCardExtractionElements[element], 1, true))
            else
                assert(not output, "extraction only accepts a card of the matching element")
            end
        end
        assert(not read(recipeID, 245830) and not get(recipeID, 773))
    end
    info.recipeID = 388274
    local air = 194801
    assert(not read(388282, air), "an unrelated open recipe cannot verify this selection")
    info.recipeID, info.learned = 388282, false
    assert(not read(388282, air))
    info.learned, info.isRecraft = true, true
    assert(not read(388282, air))
    info.isRecraft, foreign = false, true
    assert(not read(388282, air))
    foreign = false
    local output = assert(read(388282, air))
    local mismatch = preview({inputItemID = air, inputQuantity = 2, bonus = output})
    assert(not mismatch:find(namespace.L.craftOutputCardExtractionElements.air .. " reagents", 1, true))
    issecretvalue = function(value) return value == air end
    assert(not read(388282, air))
    issecretvalue = nil
    namespace.target = "forever"
    assert(not read(388282, air))
    namespace.Catalog, C_TradeSkillUI = nil, nil
end

do
    local read = namespace.CraftOutputSalvage.Read
    local preview = namespace.CraftOutput.SalvagePreviewText
    local info = {learned = true, isSalvageRecipe = true}
    local foreign = false
    namespace.target = "retail"
    C_TradeSkillUI = {GetRecipeInfo = function() return info end}
    namespace.Catalog = {IsForeignSession = function() return foreign end}
    local fixtures = {
        {382981, 5, 200061, {
            {198421, "Shimmering Pigment", 191460, 191461, 191462}, {198418, "Blazing Pigment", 191464, 191465, 191466},
            {198412, "Serene Pigment", 191467, 191468, 191469}, {198415, "Flourishing Pigment", 191470, 191471, 191472},
        }},
        {444181, 10, 220141, {
            {222618, "Nacreous Pigment", 210796, 210797, 210798}, {222612, "Luredrop Pigment", 210799, 210800, 210801},
            {224800, "Orbinid Pigment", 210802, 210803, 210804}, {224803, "Blossom Pigment", 210805, 210806, 210807},
        }},
        {1269575, 10, nil, {
            {245807, "Powder Pigment", 236761, 236767}, {245864, "Sanguithorn Pigment", 236770, 236771},
            {245803, "Argentleaf Pigment", 236776, 236777}, {245866, "Mana Lily Pigment", 236778, 236779},
        }},
    }
    for _, fixture in ipairs(fixtures) do
        local recipeID, quantity, fish, families = fixture[1], fixture[2], fixture[3], fixture[4]
        info.recipeID = recipeID
        for _, family in ipairs(families) do
            for index = 3, #family do
                local input = family[index]
                local result = assert(read(recipeID, input))
                local conversion = result.conversion
                assert(result.recipeID == recipeID and result.inputItemID == input and conversion.inputQuantity == quantity)
                assert(conversion.outputFamilyItemID == family[1] and not conversion.millingFish)
                assert(not (conversion.minimum or conversion.maximum or conversion.qualityCap or conversion.outputItemIDs))
                local text = assert(preview({inputItemID = input, inputQuantity = quantity, bonus = result}))
                assert(text:find("Material per craft: " .. quantity .. " ×", 1, true))
                assert(text:find("Output: " .. family[2] .. ". Quality and quantity unverified.", 1, true))
                local mismatch = assert(preview({inputItemID = input, inputQuantity = quantity + 1, bonus = result}))
                assert(not mismatch:find(family[2], 1, true))
                assert(not read(recipeID, family[1]), "produced pigment is not the selected material")
            end
        end
        if fish then
            local result = assert(read(recipeID, fish))
            assert(result.conversion.inputQuantity == quantity and result.conversion.millingFish
                and not (result.conversion.outputFamilyItemID or result.conversion.outputItemIDs
                    or result.conversion.minimum or result.conversion.maximum))
            local text = assert(preview({inputItemID = fish, bonus = result}))
            assert(text:find("Material per craft: " .. quantity .. " ×", 1, true))
            assert(text:find("Pigment types, quality and quantity unverified.", 1, true))
        end
        for _, other in ipairs(fixtures) do
            if other ~= fixture then assert(not read(recipeID, other[4][1][3])) end
        end
    end
    assert(not read(1269575, 236768) and not read(1269575, 262908) and not read(1269575, 220141))
    assert(not read(382981, 191460), "stale selected profession recipe")
    assert(not read(190381, 109124), "Mass Milling does not have a target selection")
    info.recipeID = 382981
    assert(not read(382981, 191463) and not read(382981, 198390))
    info.recipeID = 444181
    assert(not read(444181, 210808) and not read(444181, 222545), "require exact herb and avoid the display item")
    info.learned = false
    assert(not read(444181, 210796))
    info.learned, foreign = true, true
    assert(not read(444181, 210796))
    foreign, namespace.target = false, "forever"
    assert(not read(444181, 210796))
    namespace.Catalog, C_TradeSkillUI = nil, nil
end

print("Inscription research, cards, elemental extraction, books, receipts, and milling passed")
