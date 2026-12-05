local FC = {target = "retail"}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputSalvage"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local read = FC.CraftOutputSalvage.Read
local recycling, prospecting, unravelling, algari, dragon = 1229930, 1231127, 376562, 434018, 374627
local reclaim = 370748
local selected = {recipeID = recycling, learned = true, isSalvageRecipe = true, isRecraft = false}
local foreign, localMode, loading, ready = false, true, false, true
FC.Catalog = {IsForeignSession = function() return foreign end}
Professions = {InLocalCraftingMode = function() return localMode end}
C_TradeSkillUI = {
    IsDataSourceChanging = function() return loading end,
    IsTradeSkillReady = function() return ready end,
    GetRecipeInfo = function() return selected end,
}
local states = {Unearned = 0, Pending = 1, Earned = 2}
Enum = {ProfessionsSpecPerkState = states}
local configIDs = {[2910] = 401, [2914] = 402, [2831] = 403, [2879] = 404, [2829] = 405, [2823] = 406}
local configByRecipe = {[recycling] = 401, [prospecting] = 402, [unravelling] = 403, [algari] = 404,
    [dragon] = 405, [reclaim] = 406}
local perkStates, queries = {}, {}
C_ProfSpecs = {
    GetConfigIDForSkillLine = function(id) return configIDs[id] end,
    GetStateForPerk = function(id, config)
        assert(config == configByRecipe[selected.recipeID])
        queries[id] = true
        return perkStates[id] or states.Unearned
    end,
}

for _, perk in ipairs({15237, 15263, 15425, 15397, 15404, 15411, 15418, 14944}) do
    perkStates[perk] = states.Earned
end

local profile = assert(read(recycling, 239701))
assert(profile.recipeID == recycling and profile.inputItemID == 239701 and #profile.effects == 2)
assert(profile.effects[1].kind == "recycling-yield" and profile.effects[1].perkID == 15237 and not profile.effects[1].itemID)
assert(profile.effects[2].kind == "recycling-reagent" and profile.effects[2].guaranteed == false and not queries[14944])
assert(FC.CraftOutput.SalvageBonusText(profile):find("100% more material", 1, true))
profile.effects[1].perkID = 0
assert(read(recycling, 270898).effects[1].perkID == 15237, "the current profile does not share rule rows")
assert(read(recycling, 273069) and not read(recycling, 253849) and not read(recycling, 237359),
    "accept verified material IDs and reject the placeholder and prospecting inputs")

perkStates[15237], perkStates[15263] = states.Pending, states.Unearned
assert(#read(recycling, 239701).effects == 0, "queued Knowledge and inactive prototype nodes do not affect output")

selected.recipeID = prospecting
for id, perk in pairs({[237359] = 15418, [237361] = 15418, [237362] = 15411, [237363] = 15411,
    [237364] = 15404, [237365] = 15404, [237366] = 15397}) do
    queries = {}
    profile = assert(read(prospecting, id))
    assert(#profile.effects == 2 and profile.effects[1].perkID == 15425 and profile.effects[2].perkID == perk)
    if id == 237366 then
        assert(profile.effects[2].kind == "prospecting-diamond-increased" and not profile.effects[2].guaranteed)
    else
        assert(profile.effects[2].kind == "prospecting-diamond" and profile.effects[2].guaranteed == false)
    end
    for _, effect in ipairs(profile.effects) do
        assert(not effect.itemID and not effect.quantity and not effect.chance, "leave variant, quantity and chance unknown")
    end
    local consulted = 0
    for _ in pairs(queries) do consulted = consulted + 1 end
    assert(consulted == 2, "query the common perk and only this material's ore perk")
end

assert(not read(prospecting, 237360) and not read(prospecting, 239701) and not read(1231132, 237359))
assert(not read(recycling, 239701), "reject another recipe's active context")
selected.isRecraft = true
assert(not read(prospecting, 237359))
selected.isRecraft, selected.learned = false, false
assert(not read(prospecting, 237359))
selected.learned, foreign = true, true
assert(not read(prospecting, 237359))
foreign, localMode = false, false
assert(not read(prospecting, 237359))
localMode, loading = true, true
assert(not read(prospecting, 237359))
loading, ready = false, false
assert(not read(prospecting, 237359))
ready = true
issecretvalue = function(value) return value == 237359 end
assert(not read(prospecting, 237359))
issecretvalue, configIDs[2914] = nil, nil
assert(not read(prospecting, 237359))
configIDs[2914], FC.disabled = 402, true
assert(not read(prospecting, 237359))
FC.disabled, FC.target = nil, "forever"
assert(not read(prospecting, 237359))

FC.target = "retail"
selected.recipeID = unravelling
assert(not read(unravelling, 193050) and not read(unravelling, 193922) and not read(unravelling, 224828))
assert(not read(446926, 193923), "Khaz Algar Unraveling cannot use the Dragon Isles perk")
for cloth, itemID in pairs({[193923] = 190330, [193924] = 190328, [193925] = 190320}) do
    perkStates[6560], perkStates[6566] = states.Earned, states.Pending
    profile = assert(read(unravelling, cloth))
    assert(#profile.effects == 1 and profile.effects[1].itemID == itemID and profile.effects[1].perkID == 6560
        and profile.effects[1].guaranteed == false)
    perkStates[6566], queries = states.Earned, {}
    profile = assert(read(unravelling, cloth))
    assert(#profile.effects == 1 and profile.effects[1].itemID == itemID and profile.effects[1].perkID == 6566
        and profile.effects[1].guaranteed == true and not profile.effects[1].quantity and not queries[6560],
        "the committed Spinning milestone guarantees an elemental trigger without predicting a quantity")
end
assert(FC.CraftOutput.SalvageBonusText(read(unravelling, 193925)):find("Rousing Fire", 1, true))
perkStates[6560], perkStates[6566] = states.Unearned, states.Unearned
assert(#read(unravelling, 193925).effects == 0)

selected.recipeID = algari
for _, perk in ipairs({11224, 11216, 11196, 11201, 11206, 11211, 11198, 11203, 11208, 11213,
    11205, 11210, 11200, 11215, 11220}) do
    perkStates[perk] = states.Earned
end
local function algariEffects(input)
    queries = {}
    local byPerk = {}
    for _, effect in ipairs(assert(read(algari, input)).effects) do
        if effect.perkID then
            assert(effect.guaranteed == false and not effect.quantity and not effect.chance)
            byPerk[effect.perkID] = effect
        else
            assert(effect.kind == "algari-prospecting-base-byproducts")
        end
    end
    assert(byPerk[11224] and byPerk[11216].itemID == 212498 and byPerk[11196].itemID == 212508
        and not queries[11197], "a replacement weight perk is separate from additional output")
    return byPerk
end
local byPerk = algariEffects(210932)
assert(byPerk[11220].itemID == 213221 and not queries[11205] and not queries[11200] and not queries[11198])
byPerk = algariEffects(210934)
assert(byPerk[11220].itemID == 213220 and byPerk[11205].itemID == 212495 and byPerk[11210].itemID == 212511
    and not queries[11200] and not queries[11198])
byPerk = algariEffects(210936)
assert(byPerk[11220].itemID == 213219 and byPerk[11200].itemID == 212508 and byPerk[11215].itemID == 212505
    and not queries[11205] and not queries[11198])
byPerk = algariEffects(210939)
assert(byPerk[11198].itemID == 212508 and byPerk[11203].itemID == 212495 and byPerk[11208].itemID == 212511
    and byPerk[11213].itemID == 212505 and not queries[11220] and not queries[11205] and not queries[11200])
for _, material in ipairs({213398, 240216, 249218}) do
    algariEffects(material)
    assert(not queries[11198] and not queries[11220], "a shared treasure does not establish a Null Stone perk")
end
local note = FC.CraftOutput.SalvageBonusText(read(algari, 210939))
assert(note:find("Stunning Sapphire as a byproduct", 1, true)
    and note:find("A second Stunning Sapphire when one is found", 1, true))
perkStates[11198] = states.Pending
assert(not algariEffects(210939)[11198])
assert(not read(algari, 194709) and not read(algari, 237359) and not read(prospecting, 210938))

local specs = C_ProfSpecs
C_ProfSpecs = nil
for ore = 210930, 210938 do
    local byproducts = assert(read(algari, ore))
    local effect = assert(byproducts.effects[1])
    assert(#byproducts.effects == 1 and effect.kind == "algari-prospecting-base-byproducts"
        and not effect.itemID and not effect.perkID)
    assert(FC.CraftOutput.SalvageBonusText(byproducts)
        == "At least one ore byproduct per cast. Possible items include Glittering Glass and Handful of Pebbles.")
end
for _, nonOre in ipairs({210939, 213398, 240216, 249218}) do assert(not read(algari, nonOre)) end
selected.learned = false
assert(not read(algari, 210930), "the byproduct guarantee uses the current learned native recipe")
selected.learned, foreign = true, true
assert(not read(algari, 210930))
foreign, C_ProfSpecs = false, specs
for _, nonOre in ipairs({210939, 213398, 240216, 249218}) do
    local effect = assert(read(algari, nonOre)).effects[1]
    assert(effect and effect.kind ~= "algari-prospecting-base-byproducts")
end

selected.recipeID = dragon
for _, perk in ipairs({5295, 5297, 5299, 5300}) do perkStates[perk] = states.Earned end
for _, ore in ipairs({190394, 190395, 190396, 189143, 188658, 190311, 190312, 190313, 190314}) do
    queries = {}
    profile = assert(read(dragon, ore))
    local rawGems, glass, byproduct = profile.effects[1], profile.effects[2], profile.effects[3]
    assert(profile.inputItemID == ore and #profile.effects == 3 and not queries[5300])
    assert(rawGems.perkID == 5299 and glass.perkID == 5297 and byproduct.perkID == 5295
        and byproduct.itemID == 194545 and byproduct.guaranteed == false)
    for _, effect in ipairs(profile.effects) do assert(not effect.quantity and not effect.chance) end
end
queries = {}
profile = assert(read(dragon, 194545))
assert(#profile.effects == 2 and profile.effects[1].perkID == 5299 and profile.effects[2].perkID == 5300
    and not profile.effects[2].itemID and profile.effects[2].guaranteed == false
    and not queries[5295] and not queries[5297], "only Prismatic Ore receives the Khaz'gorite perk, with unspecified grade")
note = FC.CraftOutput.SalvageBonusText(profile)
assert(note:find("Increased chance to find raw gems", 1, true) and note:find("Khaz'gorite Ore", 1, true))
note = FC.CraftOutput.SalvageBonusText(read(dragon, 190314))
assert(note:find("Prismatic Ore as a byproduct", 1, true) and note:find("Increased chance to find glass", 1, true))
for _, other in ipairs({199344, 192880, 194709, 210938, 237359}) do
    assert(not read(dragon, other), "different materials cannot inherit ore-specific perks through the salvage table")
end
perkStates[5299], perkStates[5300] = states.Pending, states.Unearned
assert(#read(dragon, 194545).effects == 0)
foreign = true
assert(not read(dragon, 194545))

foreign, selected.recipeID = false, reclaim
perkStates[2183], perkStates[3416] = states.Earned, states.Earned
for id, perk in pairs({[191351] = 2183, [191360] = 2183, [191389] = 2183, [191401] = 2183,
    [207023] = 2183, [207041] = 2183, [191318] = 3416, [191350] = 3416, [191354] = 3416,
    [191359] = 3416, [197720] = 3416, [197722] = 3416}) do
    queries = {}
    profile = assert(read(reclaim, id))
    local effect = assert(profile.effects[1])
    assert(profile.inputItemID == id and #profile.effects == 1 and effect.perkID == perk
        and effect.kind == "reclaim-yield" and effect.itemID == 191570)
    assert(queries[perk] and not queries[perk == 2183 and 3416 or 2183])
    assert(not effect.quantity and not effect.chance and effect.guaranteed == nil)
end
note = FC.CraftOutput.SalvageBonusText(read(reclaim, 197720))
assert(note == "Increased Dragon's Alchemical Solution yield")
perkStates[2183] = states.Pending
assert(#read(reclaim, 191378).effects == 0 and #read(reclaim, 197720).effects == 1)
perkStates[2183], perkStates[3416] = states.Earned, states.Unearned
assert(#read(reclaim, 191378).effects == 1 and #read(reclaim, 197720).effects == 0)
for _, invalid in ipairs({191390, 191392, 191570, 194973, 197723, 211878}) do
    assert(not read(reclaim, invalid), "input gaps, placeholders and other expansions cannot inherit a mastery")
end
selected.isSalvageRecipe = false
assert(not read(reclaim, 191378), "require an active native salvage recipe")

local crushing, khazUnraveling = 434020, 446926
local bags = {Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5}
local slots = {[1] = 20, [2] = 21, [3] = 22, [4] = 23, [5] = 24}
local equipped, bagCalls = {}, 0
Enum.BagIndex = bags
C_Container = {ContainerIDToInventoryID = function(bag)
    assert(bag >= bags.Bag_1 and bag <= bags.Bag_4)
    bagCalls = bagCalls + 1
    return slots[bag]
end}
GetInventoryItemID = function(unit, slot)
    assert(unit == "player" and slot >= slots[1] and slot <= slots[4])
    return equipped[slot]
end
local profession, child, rank = 755, 2879, 1
C_TradeSkillUI.GetProfessionInfoByRecipeID = function(recipeID)
    assert(recipeID == selected.recipeID)
    return {parentProfessionID = profession, professionID = child, skillLevel = rank, maxSkillLevel = 100}
end
C_ProfSpecs = nil
selected.recipeID, selected.isSalvageRecipe = crushing, true
equipped[slots[5]] = 222867
assert(#read(crushing, 213517).effects == 0, "holding the right bag outside an ordinary equipped bag slot does not apply the effect")
equipped[slots[2]], equipped[slots[3]] = 222867, 222867
for _, itemID in ipairs({212495, 212498, 213453, 213512, 213515, 213517}) do
    profile = assert(read(crushing, itemID))
    local effect = assert(profile.effects[1])
    assert(#profile.effects == 1 and effect.kind == "profession-bag-maximum" and effect.itemID == 222867
        and not effect.guaranteed and not effect.quantity and not effect.chance and not effect.outputMax)
end
assert(FC.CraftOutput.SalvageBonusText(profile) == "Maximum yield increases by 1 with Jeweler's Purse equipped")
bagCalls = 0
for _, itemID in ipairs({201926, 210930, 213452, 213513, 213514, 213518, 224824}) do
    assert(not read(crushing, itemID))
end
assert(bagCalls == 0, "only exact crushing materials inspect equipped bags")
rank = 0
assert(#read(crushing, 213453).effects == 0, "the equipment effect requires the current character's child skill")
rank, child = 1, 2829
assert(#read(crushing, 213453).effects == 0, "another expansion's jewelcrafting skill cannot activate this bag")

selected.recipeID, profession, child = khazUnraveling, 197, 2883
equipped[slots[4]] = 224852
for _, itemID in ipairs({224824, 224826, 224828, 228231, 228232, 228233, 228234, 228235, 228236}) do
    profile = assert(read(khazUnraveling, itemID))
    assert(#profile.effects == 1 and profile.effects[1].itemID == 224852)
end
assert(FC.CraftOutput.SalvageBonusText(profile) == "Maximum yield increases by 1 with The Severed Satchel equipped")
assert(not read(khazUnraveling, 222788) and not read(khazUnraveling, 193923) and not read(crushing, 213453))
equipped[slots[4]] = 222857
assert(#read(khazUnraveling, 224824).effects == 0, "an obsolete item reference cannot qualify as an equipped bag")
equipped[slots[4]], foreign = 224852, true
assert(not read(khazUnraveling, 224824), "a foreign craft view cannot read local bag effects")

do
    local neutralize, catalyst, solution = 427214, 210815, 210828
    local preview = FC.CraftOutput.SalvagePreviewText
    selected.recipeID, foreign = neutralize, false
    local count = 0
    local function verifyInput(itemID)
        local result = assert(read(neutralize, itemID))
        local conversion = result.conversion
        assert(result.recipeID == neutralize and result.inputItemID == itemID)
        assert(conversion.inputQuantity == 5 and #conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == catalyst)
        assert(conversion.reagent.itemID == solution and conversion.reagent.quantity == 1)
        assert(not (conversion.minimum or conversion.maximum or conversion.chance),
            "opaque treasure data leaves the number of catalysts unknown")
        count = count + 1
        return result
    end
    for _, material in ipairs({211878, 211879, 211880, 212289, 212292, 212295, 212298, 212301, 244835, 244838, 244839}) do
        verifyInput(material)
    end
    for material = 212239, 212283 do verifyInput(material) end
    for material = 212305, 212316 do verifyInput(material) end
    assert(count == 68)
    for _, invalid in ipairs({191378, catalyst, solution, 210829, 212284, 212287, 212288, 212302, 212304, 244836}) do
        assert(not read(neutralize, invalid))
    end
    local input = 212289
    local result = assert(read(neutralize, input))
    local text = assert(preview({inputItemID = input, inputQuantity = 5, bonus = result}))
    assert(text:find("Material per craft: 5", 1, true) and text:find("Also requires 1 × Dilution Solution", 1, true))
    assert(text:find("Output: Coreway Catalyst. Quantity unverified.", 1, true))
    local mismatch = preview({inputItemID = input, inputQuantity = 10, bonus = result})
    assert(not mismatch:find("Coreway Catalyst", 1, true))
    result.conversion.outputItemIDs[1] = solution
    assert(read(neutralize, input).conversion.outputItemIDs[1] == catalyst)
    selected.learned = false
    assert(not read(neutralize, input))
    selected.learned, selected.isRecraft = true, true
    assert(not read(neutralize, input))
    selected.isRecraft, selected.recipeID = false, reclaim
    assert(not read(neutralize, input))
    selected.recipeID, foreign = neutralize, true
    assert(not read(neutralize, input))
    foreign, FC.target = false, "forever"
    assert(not read(neutralize, input))
end

do
    FC.target = "retail"
    local goods = {
        {375731, 375763, {{193216, 193217, 193218}, {193222, 193223, 193224}}},
        {376611, 376612, {{193208, 193210, 193211}}},
        {376613, 376614, {{193213, 193214, 193215}}},
        {391088, 391089, {{191460, 191461, 191462}, {191464, 191465, 191466},
            {191467, 191468, 191469}, {191470, 191471, 191472}}},
        {438811, 438812, {{210796, 210797, 210798}, {210799, 210800, 210801},
            {210802, 210803, 210804}, {210805, 210806, 210807}, {210808, 210809, 210810}}},
        {440929, 440934, {{212670, 212672, 212673}, {212674, 212675, 212676}}},
        {440937, 440938, {{212664, 212665, 212666}}},
        {440942, 440943, {{212667, 212668, 212669}}},
    }
    local preview = FC.CraftOutput.SalvagePreviewText
    local checked = 0
    for _, group in ipairs(goods) do
        for grade = 1, 2 do
            selected.recipeID = group[grade]
            for _, item in ipairs(group[3]) do
                local result = assert(read(selected.recipeID, item[grade]))
                local conversion = result.conversion
                assert(result.recipeID == selected.recipeID and result.inputItemID == item[grade])
                assert(conversion.inputQuantity == 5 and not conversion.reagent and conversion.minimum == 1
                    and #conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == item[grade + 1])
                assert(conversion.qualityCap == grade + 1 and not read(selected.recipeID, item[grade + 1]))
                checked = checked + 1
            end
        end
    end
    assert(checked == 34)

    local recipeID, input = 376611, 193208
    selected.recipeID = recipeID
    local result = assert(read(recipeID, input))
    local text = assert(preview({inputItemID = input, inputQuantity = 5, bonus = result}))
    assert(text:find("Material per craft: 5", 1, true) and text:find("Output per cast: 1", 1, true)
        and text:find("Output quality 2", 1, true))
    local mismatch = assert(preview({inputItemID = input, inputQuantity = 10, bonus = result}))
    assert(not mismatch:find("Output quality", 1, true))
    assert(not read(recipeID, 193213) and not read(recipeID, 212664) and not read(recipeID, 198425))
    result.conversion.outputItemIDs[1] = 123456
    assert(read(recipeID, input).conversion.outputItemIDs[1] == 193210)
    selected.learned = false
    assert(not read(recipeID, input))
    selected.learned, foreign = true, true
    assert(not read(recipeID, input))
    foreign, selected.isRecraft = false, true
    assert(not read(recipeID, input))
    selected.isRecraft = false
    issecretvalue = function(value) return value == input end
    assert(not read(recipeID, input))
    issecretvalue, FC.target = nil, "forever"
    assert(not read(recipeID, input))
end

do
    FC.target = "retail"
    local fixtures = {
        {445120, 5, {[235805] = 235853}, {{222702, 222730, 222750}, {222735, 222736, 222783}}},
        {462857, 10, {[222732] = 222780, [222733] = 222781}},
        {1226167, 5, {[255847] = 268679, [255848] = 268680, [275258] = 275259, [275260] = 275262, [275261] = 275263},
            {{242274, 242278, 242746}, {242280, 242296, 242752}, {242302, 242309, 242769}}},
        {1232247, 10, {[242272] = 242744, [242273] = 242745, [255845] = 266985, [255846] = 266996,
            [275264] = 275267, [275265] = 275268, [275266] = 275269}},
    }
    local checked = 0
    for _, fixture in ipairs(fixtures) do
        local recipeID, inputQuantity, expected, ranges = fixture[1], fixture[2], fixture[3], fixture[4]
        selected.recipeID = recipeID
        for _, range in ipairs(ranges or {}) do
            for input = range[1], range[2] do expected[input] = range[3] + input - range[1] end
        end
        for input, outputItemID in pairs(expected) do
            local result = assert(read(recipeID, input))
            local conversion = result.conversion
            assert(result.recipeID == recipeID and result.inputItemID == input and not conversion.qualityCap)
            assert(conversion.inputQuantity == inputQuantity and conversion.minimum == 1
                and #conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == outputItemID)
            assert(not read(recipeID, outputItemID), "Hearty versions are results and cannot be selected as inputs")
            checked = checked + 1
        end
        assert(not read(recipeID, 222693) and not read(recipeID, 228721), "schematic display items are not real food")
    end
    assert(checked == 76)
    selected.recipeID = 1226167
    assert(not read(1226167, 242279) and not read(1226167, 242301) and not read(1226167, 242273))
    assert(not read(1226167, 222720) and not read(1226167, 275264))
    local biscuits = assert(read(1226167, 242304))
    local preview = FC.CraftOutput.SalvagePreviewText
    local text = assert(preview({inputItemID = 242304, inputQuantity = 5, bonus = biscuits}))
    assert(text:find("Material per craft: 5", 1, true) and text:find("Output per cast: 1", 1, true))
    local mismatch = assert(preview({inputItemID = 242304, inputQuantity = 10, bonus = biscuits}))
    assert(not mismatch:find("Output per cast", 1, true))
    selected.learned = false
    assert(not read(1226167, 242304))
    selected.learned, foreign = true, true
    assert(not read(1226167, 242304))
    foreign, FC.target = false, "forever"
    assert(not read(1226167, 242304))
end

do
    FC.target = "retail"
    local potions, flasks, derivate, oil = 1233129, 1233130, 242651, 247811
    local acceptedPotions = {241286, 241287, 241288, 241289, 241292, 241293, 241294, 241295, 241296, 241297,
        241298, 241299, 241300, 241301, 241302, 241303, 241304, 241305, 241306, 241307, 241308, 241309,
        241338, 241339, 268954, 268955, 271883, 271884, 271886, 271887, 271889, 271890}
    local acceptedFlasks = {241320, 241321, 241322, 241323, 241324, 241325, 241326, 241327, 241334}
    local function verifyConversion(recipe, inputs, inputQuantity, rejected)
        selected.recipeID = recipe
        for _, input in ipairs(inputs) do
            local result = assert(read(recipe, input))
            local conversion = result.conversion
            assert(result.recipeID == recipe and result.inputItemID == input and conversion.inputQuantity == inputQuantity)
            assert(#conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == derivate)
            assert(conversion.reagent.itemID == oil and conversion.reagent.quantity == 2)
            assert(not (conversion.minimum or conversion.maximum or conversion.chance),
                "recycling loot records do not specify the number of Derivates")
        end
        for _, input in ipairs(rejected) do assert(not read(recipe, input)) end
        for _, input in ipairs({210828, 241290, 241291, 242637, 242638, derivate, oil, 271885, 271888}) do
            assert(not read(recipe, input), "placeholder, output, secondary reagent and incomplete quality groups are excluded")
        end
        local input = inputs[1]
        local result = assert(read(recipe, input))
        local preview = FC.CraftOutput.SalvagePreviewText
        local text = assert(preview({inputItemID = input, inputQuantity = inputQuantity, bonus = result}))
        assert(text:find("Material per craft: " .. inputQuantity, 1, true))
        assert(text:find("Also requires 2 × Oil of Heartwood", 1, true))
        assert(text:find("Output: Stabilized Derivate. Quantity unverified.", 1, true))
        local mismatch = assert(preview({inputItemID = input, inputQuantity = inputQuantity + 1, bonus = result}))
        assert(not mismatch:find("Stabilized Derivate", 1, true))
    end
    verifyConversion(potions, acceptedPotions, 3, acceptedFlasks)
    verifyConversion(flasks, acceptedFlasks, 1, acceptedPotions)
    local input = acceptedFlasks[1]
    selected.learned = false
    assert(not read(flasks, input))
    selected.learned, foreign = true, true
    assert(not read(flasks, input))
    foreign, selected.isRecraft = false, true
    assert(not read(flasks, input))
    selected.isRecraft, FC.target = false, "forever"
    assert(not read(flasks, input))
end

do
    FC.target = "retail"
    local recipeID, outputItemID = 1231090, 241151
    local version, build, sameSkill, reads = "12.1.5", "70961", true, 0
    GetBuildInfo = function() return version, build end
    C_TradeSkillUI.IsRecipeInSkillLine = function(id, skill)
        assert(id == recipeID and skill == 2911)
        reads = reads + 1
        return sameSkill
    end
    selected.recipeID = recipeID
    selected.learned, selected.isSalvageRecipe, selected.isRecraft = true, true, false
    local names = {[274595] = "Pristine Polygon", [274596] = "Beached Asteroid", [274597] = "Bulbous Benthos"}
    local preview = FC.CraftOutput.SalvagePreviewText
    for _, pin in ipairs({{"12.1.5", "70961"}, {"12.1.7", 71138}}) do
        version, build = pin[1], pin[2]
        for input, name in pairs(names) do
            local result = assert(read(recipeID, input))
            local conversion = result.conversion
            assert(result.recipeID == recipeID and result.inputItemID == input and conversion.inputQuantity == 5)
            assert(conversion.starfishRarity and #conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == outputItemID)
            assert(not (conversion.minimum or conversion.maximum or conversion.chance),
                "the three server treasure records do not specify output quantities")
            local text = assert(preview({inputItemID = input, inputQuantity = 5, bonus = result}))
            assert(text:find("Material per craft: 5 × " .. name, 1, true))
            assert(text:find("Output: Coiled Stargorger Lure. Quantity unverified.", 1, true))
            assert(text:find("depends on the selected starfish's rarity", 1, true))
            local mismatch = assert(preview({inputItemID = input, inputQuantity = 1, bonus = result}))
            assert(not mismatch:find("Coiled Stargorger Lure", 1, true))
        end
    end
    local before = reads
    assert(not read(recipeID, 274594) and not read(recipeID, 274598) and not read(recipeID, outputItemID))
    assert(reads == before, "invalid target does not query the native profession")
    build = "70961"
    assert(not read(recipeID, 274595), "version and build must belong to the same audited pin")
    build, sameSkill = 71138, false
    assert(not read(recipeID, 274595), "native recipe must belong to Midnight Fishing")
    sameSkill, selected.learned = true, false
    assert(not read(recipeID, 274595))
    selected.learned, foreign = true, true
    assert(not read(recipeID, 274595))
    foreign, selected.isSalvageRecipe = false, false
    assert(not read(recipeID, 274595))
    selected.isSalvageRecipe, FC.target = true, "forever"
    assert(not read(recipeID, 274595))
end

do
    FC.target = "retail"
    selected.learned, selected.isSalvageRecipe, selected.isRecraft = true, true, false
    profession, child, rank = 755, 2879, 5
    equipped[slots[2]], C_Item = 222867, nil
    local cases = {
        {recipe = 404740, item = 204356, name = "Illustrious Gemdust",
            targets = {52177, 52182, 52190, 52195, 71805, 71810}, gaps = {52183, 52189, 71811}},
        {recipe = 395696, family = 193368, name = "Silken Gemdust",
            targets = {192837, 192851, 192852, 192853, 192855, 192863, 192865, 192868}, gaps = {192854, 192864}},
        {recipe = 434020, family = 213219, name = "Crushed Gemstones", reagent = 210930, amount = 10, extra = "Bismuth",
            targets = {212498, 213453, 213512, 213515, 213517}, gaps = {213513, 213514, 213518}},
        {recipe = 1231132, family = 242620, name = "Glimmering Gemdust", reagent = 242788, amount = 1, extra = "Dusk-Shrouded Stone",
            targets = {242553, 242608, 242610, 242712, 242720, 242727}, gaps = {242605, 242609, 242719, 242728}},
    }
    local preview = FC.CraftOutput.SalvagePreviewText
    for _, case in ipairs(cases) do
        selected.recipeID = case.recipe
        for _, input in ipairs(case.targets) do
            local result = assert(read(case.recipe, input))
            local conversion = result.conversion
            assert(result.recipeID == case.recipe and result.inputItemID == input and conversion.inputQuantity == 3)
            assert(not (conversion.minimum or conversion.maximum or conversion.chance or conversion.qualityCap),
                "crushing input quantities do not establish dust output counts or grade")
            if case.item then
                assert(#conversion.outputItemIDs == 1 and conversion.outputItemIDs[1] == case.item
                    and not conversion.outputFamilyItemID)
            else
                assert(not conversion.outputItemIDs and conversion.outputFamilyItemID == case.family)
            end
            local text = assert(preview({inputItemID = input, inputQuantity = 3, bonus = result}))
            local caveat = case.item and ". Quantity unverified." or ". Quality and quantity unverified."
            assert(text:find("Material per craft: 3 ×", 1, true) and text:find("Output: " .. case.name .. caveat, 1, true))
            if case.reagent then
                assert(conversion.reagent.familyItemID == case.reagent and conversion.reagent.quantity == case.amount
                    and not conversion.reagent.itemID, "required material family is not the selected variant")
                assert(text:find("Also requires " .. case.amount .. " × " .. case.extra, 1, true))
            else
                assert(not conversion.reagent)
            end
            assert((text:find("Maximum yield increases by 1 with Jeweler's Purse equipped", 1, true) ~= nil)
                == (case.recipe == 434020))
            assert(not preview({inputItemID = input, inputQuantity = 1, bonus = result}):find(case.name, 1, true))
        end
        for _, excluded in ipairs(case.gaps) do assert(not read(case.recipe, excluded)) end
        assert(not read(case.recipe, 201926), "the nominal placeholder is neither input nor produced dust")
        for _, other in ipairs(cases) do
            if other ~= case then assert(not read(case.recipe, other.targets[1])) end
        end
    end
    selected.isSalvageRecipe = false
    assert(not read(1231132, 242553))
    selected.isSalvageRecipe, foreign = true, true
    assert(not read(1231132, 242553))
    foreign, FC.target = false, "forever"
    assert(not read(1231132, 242553))
end

do
    FC.target = "forever"
    local version, build, skillMatch = "1.60.1", "71139", true
    GetBuildInfo = function() return version, build end
    C_TradeSkillUI.IsRecipeInSkillLine = function(id, skill)
        assert(id == selected.recipeID and skill == 3012)
        return skillMatch
    end
    local tiers = {
        {1309973, 1, {211780, 211785, 211786, 211787}},
        {1309965, 15, {211784, 211853, 211854, 211855}},
        {1310029, 50, {213543, 213544, 213545, 213546, 213547}},
        {1310030, 175, {281015, 281016, 281017, 281018}},
    }
    selected.learned, selected.isSalvageRecipe, selected.isRecraft = true, true, false
    for _, tier in ipairs(tiers) do
        local recipeID, requiredSkill, items = tier[1], tier[2], tier[3]
        selected.recipeID = recipeID
        for _, input in ipairs(items) do
            local result = assert(read(recipeID, input))
            local scroll = result.comprehension
            assert(scroll.inputQuantity == 1 and scroll.requiredSkill == requiredSkill)
            assert(not (scroll.minimum or scroll.maximum or scroll.outputItemIDs),
                "server treasure IDs do not publish output identities or quantities")
            local view = {recipeID = recipeID, inputItemID = input, inputQuantity = 1, bonus = result}
            local text = assert(FC.CraftOutput.SalvagePreviewText(view))
            assert(text:find("Material per craft: 1 × ", 1, true)
                and text:find("Exact item and quantity unverified.", 1, true)
                and text:find(("Requires Comprehension %d."):format(requiredSkill), 1, true))
            view.inputQuantity = 2
            assert(not FC.CraftOutput.SalvagePreviewText(view):find("Requires Comprehension", 1, true))
            view.inputQuantity, view.inputItemID = 1, input + 1
            assert(not FC.CraftOutput.SalvagePreviewText(view):find("Requires Comprehension", 1, true))
        end
        for _, other in ipairs(tiers) do
            if other ~= tier then assert(not read(recipeID, other[3][1])) end
        end
    end
    local recipeID, input = 1310030, 281015
    local preview = FC.CraftOutput.SalvagePreviewText
    local skill = {professionID = 3012, skillLevel = 160, skillModifier = 0}
    local playerAura
    C_TradeSkillUI.GetProfessionInfoBySkillLineID = function(id) assert(id == 3012); return skill end
    C_UnitAuras = {GetPlayerAuraBySpellID = function(id) assert(id == 435563); return playerAura end}
    local view = {recipeID = recipeID, inputItemID = input, inputQuantity = 1, bonus = assert(read(recipeID, input))}
    assert(view.bonus.comprehension.effectiveSkill == 160 and not view.bonus.comprehension.scrollBonus)
    assert(preview(view):find("Current Comprehension 160.", 1, true))
    playerAura, skill.skillModifier = {spellId = 435563}, 15
    view.bonus = assert(read(recipeID, input))
    assert(view.bonus.comprehension.effectiveSkill == 175 and view.bonus.comprehension.scrollBonus == 15)
    local text = preview(view)
    assert(text:find("Current Comprehension 175 (includes 15 from Scroll of Comprehension).", 1, true)
        and text:find("Exact item and quantity unverified.", 1, true))
    playerAura = {spellId = 435564}
    local otherAura = assert(read(recipeID, input)).comprehension
    assert(otherAura.effectiveSkill == 175 and not otherAura.scrollBonus)
    playerAura, skill.skillModifier = nil, 0
    view.bonus = assert(read(recipeID, input))
    assert(preview(view):find("Current Comprehension 160.", 1, true))
    skill.skillModifier = nil
    view.bonus = assert(read(recipeID, input))
    assert(not preview(view):find("Current Comprehension", 1, true))
    skill.skillModifier, skill.professionID = 15, 185
    assert(not assert(read(recipeID, input)).comprehension.effectiveSkill)
    skillMatch = false
    assert(not read(recipeID, input))
    skillMatch, selected.learned = true, false
    assert(not read(recipeID, input))
    selected.learned, selected.isSalvageRecipe = true, false
    assert(not read(recipeID, input))
    selected.isSalvageRecipe, foreign = true, true
    assert(not read(recipeID, input))
    foreign, build = false, "71140"
    assert(not read(recipeID, input))
    build, FC.target = "71139", "retail"
    assert(not read(recipeID, input))
end

print("Selected salvage inputs, refinement, Cooking, recovery, Fishing, crushing, profession bonuses and Comprehension passed")
