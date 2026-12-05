local namespace = {target = "retail"}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputSalvage", "CraftOutputEngineering"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", namespace)
end
local engineering = namespace.CraftOutputEngineering

local info, learnedPerks = {recipeID = 447322, learned = true}, {}
local foreign, ready, alternateRecipe = false, true
namespace.Catalog = {IsForeignSession = function() return foreign end}
C_TradeSkillUI = {
    GetRecipeInfo = function(id)
        if id == info.recipeID then return info end
        if alternateRecipe and id == alternateRecipe.requested then return alternateRecipe end
    end,
    IsTradeSkillReady = function() return ready end,
}
Enum = {ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
C_ProfSpecs = {
    GetConfigIDForSkillLine = function(id)
        assert(id == 2875 or id == 2827)
        return id == 2827 and 82 or 81
    end,
    GetStateForPerk = function(id, config)
        assert(config == ((id == 8161 or id == 8246 or id == 8249 or id == 8255) and 82 or 81))
        return learnedPerks[id]
    end,
}

local equipment = {recipeID = 447322, professionId = 202, outputItemID = 221786}
local invent = {recipeID = 447312, professionId = 2875}
assert(not engineering.ReadSideEffects(equipment))
learnedPerks[12828] = Enum.ProfessionsSpecPerkState.Pending
assert(not engineering.ReadSideEffects(equipment), "pending knowledge is not a committed perk")
learnedPerks[12828] = Enum.ProfessionsSpecPerkState.Earned
local result = assert(engineering.ReadSideEffects(equipment))
assert(#result.effects == 1 and result.effects[1].itemID == 219150 and result.effects[1].guaranteed == false)
assert(result.outputMin == nil and result.effects[1].quantity == nil and result.effects[1].chance == nil)
assert(not engineering.ReadSideEffects({recipeID = 447322, outputItemID = 221787}), "wrong output item")
assert(not engineering.ReadSideEffects({recipeID = 447322, professionId = 197}), "wrong crafter profession")
info.recipeID = 447321
assert(not engineering.ReadSideEffects({recipeID = 447321}), "engineering-only equipment is outside the perk")
info.recipeID = 447335
assert(engineering.ReadSideEffects({recipeID = 447335, outputItemID = 221800}))
info.recipeID = 447336
assert(not engineering.ReadSideEffects({recipeID = 447336}), "the equipment perk does not apply to Parts")
learnedPerks[12908] = Enum.ProfessionsSpecPerkState.Pending
assert(not engineering.ReadSideEffects({recipeID = 447336, outputItemID = 221853}))
learnedPerks[12908] = Enum.ProfessionsSpecPerkState.Earned
for id, first in pairs({[447336] = 221853, [447353] = 221911, [447361] = 221935, [459299] = 225987}) do
    info.recipeID = id
    for itemID = first, first + 2 do
        local part = assert(engineering.ReadSideEffects({recipeID = id, outputItemID = itemID, professionId = 2875}))
        local effect = assert(part.effects[1])
        assert(#part.effects == 1 and effect.perkID == 12908 and effect.itemID == 219150
            and effect.guaranteed == false and not effect.quantity and not effect.chance and not part.outputMin)
    end
    assert(not engineering.ReadSideEffects({recipeID = id, outputItemID = first + 3}))
end
info.recipeID = 447359
assert(not engineering.ReadSideEffects({recipeID = 447359}), "an adjacent spell without the Parts label is excluded")
info.recipeID = 447336
local selectedPart = {recipeID = 447336, professionId = 2875, outputItemID = 221855, outputKind = "item", yield = 2}
local partProfile = assert(namespace.CraftOutput.Resolve(selectedPart))
assert(partProfile.outputMin == 2 and partProfile.outputMax == 2 and partProfile.possibleOutputMax == 2)
assert(namespace.CraftOutput.BonusText(partProfile, true):find("Pile of Rusted Scrap as a byproduct", 1, true))
assert(not namespace.CraftOutput.Resolve(selectedPart, {foreign = true}).engineeringSideOutput
    and not namespace.CraftOutput.Resolve(selectedPart, {orderID = 12}).engineeringSideOutput)

do
    local pending, earned = Enum.ProfessionsSpecPerkState.Pending, Enum.ProfessionsSpecPerkState.Earned
    local bomb = {recipeID = 407005, professionId = 2827, outputItemID = 204825, yield = 2}
    info.recipeID = bomb.recipeID
    alternateRecipe = {requested = 407006, recipeID = 407006, learned = true}
    learnedPerks[8161] = pending
    assert(not engineering.ReadSideEffects(bomb), "pending Creation points do not add a byproduct")
    learnedPerks[8161], alternateRecipe.learned = earned, false
    assert(not engineering.ReadSideEffects(bomb), "the variant's exact schematic must be learned")
    alternateRecipe.learned, alternateRecipe.recipeID = true, 382355
    assert(not engineering.ReadSideEffects(bomb), "a different schematic cannot confirm the exact variant")
    alternateRecipe.recipeID = alternateRecipe.requested
    local profile = assert(namespace.CraftOutput.Resolve(bomb))
    local effect = assert(profile.engineeringSideOutput.effects[1])
    assert(profile.outputMin == 2 and profile.outputMax == 2 and profile.possibleOutputMax == 2)
    assert(effect.perkID == 8161 and effect.itemID == 204827 and effect.craftingQuality == 1
        and effect.guaranteed == false and not effect.quantity and not effect.chance)
    C_Item = {GetItemNameByID = function(id)
        if id == 204827 then return "EZ-Thro Polarity Bomb" end
    end}
    assert(namespace.CraftOutput.BonusText(profile, true):find("EZ-Thro Polarity Bomb at quality 1 as a byproduct", 1, true))
    C_Item = nil
    assert(not namespace.CraftOutput.Resolve(bomb, {foreign = true}).engineeringSideOutput
        and not namespace.CraftOutput.Resolve(bomb, {orderID = 12}).engineeringSideOutput)
    bomb.outputItemID = 204824
    assert(not engineering.ReadSideEffects(bomb), "Polarity Bomb's item IDs are not consecutive")
    bomb.outputItemID, bomb.professionId = 204826, 2875
    assert(not engineering.ReadSideEffects(bomb), "same profession's other expansion is outside the perk")
    bomb.professionId, namespace.target = 202, "forever"
    assert(not engineering.ReadSideEffects(bomb), "Forever's unrelated EZ-Thro recipes do not use Creation")
    namespace.target = "retail"

    local recipes = {
        {382322, 198280, 382357, 198210}, {382323, 198294, 386670, 199193},
        {382330, 198241, 382355, 198207}, {382343, 198230, 382356, 198213},
    }
    for _, row in ipairs(recipes) do
        info.recipeID = row[1]
        alternateRecipe.requested, alternateRecipe.recipeID = row[3], row[3]
        local side = assert(engineering.ReadSideEffects({recipeID = row[1], outputItemID = row[2]}))
        assert(#side.effects == 1 and side.effects[1].itemID == row[4] and side.effects[1].craftingQuality == 1)
    end
    info.recipeID = 382333
    assert(not engineering.ReadSideEffects({recipeID = 382333, outputItemID = 198282}), "no verified EZ-Thro sibling")
    info.recipeID = 382355
    assert(not engineering.ReadSideEffects({recipeID = 382355, outputItemID = 198207}), "crafting the variant cannot trigger itself")
    alternateRecipe = nil

    local parts = {
        [382345] = 198201, [382375] = 198183, [382376] = 198186, [382377] = 198189,
        [382378] = 198192, [382379] = 198195, [382380] = 198198,
    }
    info.recipeID, learnedPerks[8246] = 382375, pending
    assert(not engineering.ReadSideEffects({recipeID = 382375}), "pending Pieces Parts points do not add Rousing elements")
    learnedPerks[8246] = earned
    for recipeID, firstItem in pairs(parts) do
        info.recipeID = recipeID
        for itemID = firstItem, firstItem + 2 do
            local side = assert(engineering.ReadSideEffects({recipeID = recipeID, outputItemID = itemID}))
            local perk = assert(side.effects[1])
            assert(#side.effects == 1 and perk.kind == "engineering-rousing" and perk.perkID == 8246
                and perk.guaranteed == false and not (perk.itemID or perk.quantity or perk.chance))
        end
        assert(not engineering.ReadSideEffects({recipeID = recipeID, outputItemID = firstItem + 3}))
    end
    info.recipeID = 382375
    local side = assert(engineering.ReadSideEffects({recipeID = 382375}))
    assert(namespace.CraftOutput.SalvageBonusText(side):find("A random Rousing element as a byproduct", 1, true))
    info.recipeID = 382330
    assert(not engineering.ReadSideEffects({recipeID = 382330}), "the parts effect does not apply to a bomb")
end

local identity = assert(engineering.Get(447312, 202))
assert(identity.kind == "engineering-invent" and identity.nominalItemID == 224640 and identity.skillLineID == 2875
    and not identity.itemID and not identity.candidateItemIDs and not identity.outputMin)
assert(engineering.Get(447312, 2875) and not engineering.Get(447312, 171) and not engineering.Get(447322, 202))
info.recipeID = 447312
assert(not engineering.ReadSideEffects(invent), "equipment bonus is separate from the Invent perk")
learnedPerks[12924] = Enum.ProfessionsSpecPerkState.Earned
local effects = assert(engineering.ReadSideEffects(invent)).effects
assert(#effects == 3 and effects[1].itemID == 219150 and effects[2].kind == "engineering-invent-notes"
    and effects[2].itemID == nil and effects[3].kind == "engineering-spare-parts")
for _, effect in ipairs(effects) do assert(effect.guaranteed == false and effect.perkID == 12924) end
effects[1].itemID = 1
assert(engineering.ReadSideEffects(invent).effects[1].itemID == 219150)
info.isRecraft = true
assert(not engineering.ReadSideEffects(invent))
info.isRecraft, info.learned = false, false
assert(not engineering.ReadSideEffects(invent))
info.learned, foreign = true, true
assert(not engineering.ReadSideEffects(invent))
foreign, ready = false, false
assert(not engineering.ReadSideEffects(invent))

local targeted = namespace.CraftOutputSalvage.Read
ready, info.recipeID, info.isSalvageRecipe = true, 447311, true
learnedPerks[12916] = Enum.ProfessionsSpecPerkState.Pending
assert(#assert(targeted(447311, 4359)).effects == 0)
learnedPerks[12916] = Enum.ProfessionsSpecPerkState.Earned
for _, itemID in ipairs({4359, 198185, 221870}) do
    local profile = assert(targeted(447311, itemID))
    local effect = profile.effects[1]
    assert(profile.recipeID == 447311 and profile.inputItemID == itemID and #profile.effects == 1)
    assert(effect.kind == "engineering-pilfer-components" and effect.perkID == 12916 and effect.guaranteed == false
        and not effect.itemID and not effect.quantity and not effect.chance)
end
assert(not targeted(447311, 198651) and not targeted(447311, 219150) and not targeted(447311, 221871))

local equipped, skillID = nil, 2875
Enum.BagIndex = {Bag_1 = 1, Bag_4 = 4}
C_Container = {ContainerIDToInventoryID = function(id) return 19 + id end}
GetInventoryItemID = function(unit, slot)
    assert(unit == "player" and slot >= 20 and slot <= 23)
    if slot == 23 then return equipped end
end
C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
    assert(id == 447311)
    return {parentProfessionID = 202, professionID = skillID, skillLevel = 5, maxSkillLevel = 100}
end
assert(namespace.CraftOutputSalvage.UsesProfessionBag(447311) and not namespace.CraftOutputSalvage.UsesProfessionBag(447310))
assert(#targeted(447311, 4359).effects == 1)
equipped = 222863
local pilfer = assert(targeted(447311, 4359))
local bonus = assert(pilfer.effects[2])
assert(#pilfer.effects == 2 and bonus.kind == "engineering-toolbox-scrap" and bonus.itemID == 219150
    and not bonus.guaranteed and not bonus.chance and not pilfer.outputMin)
assert(namespace.CraftOutput.SalvageBonusText(pilfer):find("Prodigy's Toolbox adds 1 × Pile of Rusted Scrap when pilfering", 1, true))
local specs = C_ProfSpecs
C_ProfSpecs = nil
assert(#targeted(447311, 221853).effects == 1, "equipped Toolbox works independently of the committed Parts perks")
C_ProfSpecs = specs
skillID = 2827
assert(#targeted(447311, 4359).effects == 1, "another expansion's skill cannot activate Toolbox")
skillID, foreign = 2875, true
assert(not targeted(447311, 4359))
foreign = false
assert(not targeted(447310, 219150) and not targeted(447311, 221871))

local pending, earned = Enum.ProfessionsSpecPerkState.Pending, Enum.ProfessionsSpecPerkState.Earned
equipped = nil
learnedPerks[12893], learnedPerks[12891] = pending, pending
assert(#targeted(447311, 4359).effects == 1, "pending Scrapper points do not change output")
learnedPerks[12893] = earned
pilfer = assert(targeted(447311, 4359))
assert(#pilfer.effects == 2 and pilfer.effects[2].perkID == 12893 and pilfer.effects[2].itemID == 219150)
assert(not pilfer.effects[2].quantity and not pilfer.effects[2].guaranteed and not pilfer.effects[2].chance)
local text = namespace.CraftOutput.SalvageBonusText(pilfer)
assert(text:find("Scrapper (10 points) raises the maximum Pile of Rusted Scrap by 1 from eligible sources", 1, true))
assert(not text:find("20 points", 1, true))
learnedPerks[12891], equipped = earned, 222863
pilfer = assert(targeted(447311, 221870))
assert(#pilfer.effects == 4 and pilfer.effects[3].perkID == 12891 and pilfer.effects[4].kind == "engineering-toolbox-scrap")
assert(not (pilfer.outputMin or pilfer.outputMax or pilfer.effects[3].quantity or pilfer.effects[3].guaranteed
    or pilfer.effects[3].chance), "the separate known increases establish no universal cap or guaranteed quantity")
text = namespace.CraftOutput.SalvageBonusText(pilfer)
assert(text:find("Scrapper (10 points)", 1, true) and text:find("Scrapper (20 points)", 1, true))
assert(text:find("Prodigy's Toolbox adds 1", 1, true), "the equipped effect remains separate")
assert(not targeted(447311, 219150) and not targeted(447311, 221871))

info.recipeID = 382374
learnedPerks[8249] = Enum.ProfessionsSpecPerkState.Earned
learnedPerks[8255] = Enum.ProfessionsSpecPerkState.Pending
effects = assert(targeted(382374, 198651)).effects
assert(#effects == 1 and effects[1].kind == "engineering-rummage-parts" and effects[1].guaranteed == false)
learnedPerks[8255] = Enum.ProfessionsSpecPerkState.Earned
effects = assert(targeted(382374, 198651)).effects
assert(#effects == 2 and effects[2].kind == "engineering-rummage-treasure" and effects[2].guaranteed == false
    and not effects[2].itemID)
assert(not targeted(382374, 198650) and not targeted(382374, 4359))
foreign = true
assert(not targeted(382374, 198651))
foreign, info.isSalvageRecipe = false, false
assert(not targeted(382374, 198651))
namespace.target = "forever"
assert(not engineering.Get(447312, 202) and not engineering.ReadSideEffects(invent))
assert(not targeted(382374, 198651))

do
    namespace.target = "retail"
    info.recipeID, info.learned, info.isSalvageRecipe = 447310, true, true
    local output = namespace.CraftOutput
    local function verify(recipeID, itemID, count, text)
        info.recipeID = recipeID
        local profile = assert(targeted(recipeID, itemID))
        local conversion = profile.conversion
        assert(profile.recipeID == recipeID and profile.inputItemID == itemID and conversion.inputQuantity == count)
        assert(not (conversion.minimum or conversion.maximum or conversion.chance or conversion.outputItemIDs))
        local preview = output.SalvagePreviewText({inputItemID = itemID, inputQuantity = count, bonus = profile})
        assert(preview:find("Material per craft: " .. count, 1, true) and preview:find(text, 1, true))
        local mismatch = output.SalvagePreviewText({inputItemID = itemID, inputQuantity = count + 1, bonus = profile})
        assert(not mismatch:find(text, 1, true))
    end
    verify(447310, 219150, 5, "Engineering parts and forgotten prototypes")
    assert(not targeted(447310, 224822) and not targeted(447310, 221871) and not targeted(447310, 219191))
    for _, input in ipairs({221871, 221875, 221879, 221903, 221907, 221944, 221948, 221952,
        221956, 221958, 221960, 221961, 221963, 221965, 227890}) do
        verify(447313, input, 1, "Produces notes and recovers scrap")
    end
    assert(not targeted(447313, 225251) and not targeted(447313, 221872) and not targeted(447313, 219150))
    info.learned = false
    assert(not targeted(447313, 227890))
    info.learned, foreign = true, true
    assert(not targeted(447313, 227890))
    foreign, namespace.target = false, "forever"
    assert(not targeted(447313, 227890))
end

do
    namespace.target = "retail"
    local callback, shown, forbidden, version, build = nil, nil, false, "12.1.5", "70961"
    TooltipDataProcessor = {AddTooltipPostCall = function(kind, handler)
        assert(kind == 1)
        callback = handler
    end}
    Enum.BagIndex.Backpack, Enum.BagIndex.ReagentBag = 0, 5
    Enum.TooltipDataType = {Item = 1}
    GameTooltip = {IsForbidden = function() return forbidden end, AddLine = function(_, line) shown = line end}
    assert(loadfile("FluxCraft/CraftOutputEngineering.lua"))("FluxLogistics", namespace)
    local read = namespace.CraftOutputEngineering.ReadCarriedNotes
    assert(type(callback) == "function")
    local bag, slot, guid, currentGUID = 0, 1, "Item-notes", "Item-notes"
    local carried, spellID = {}, 448280
    local location = {IsBagAndSlot = function() return true end, GetBagAndSlot = function() return bag, slot end}
    local skill = {professionID = 2875, parentProfessionID = 202, skillLevel = 1}
    C_TradeSkillUI.GetProfessionInfoBySkillLineID = function(id) assert(id == 2875); return skill end
    GetBuildInfo = function() return version, build end
    C_Container.GetContainerItemInfo = function(b, s)
        if b == bag and s == slot then return carried end
    end
    C_Item = {
        GetItemSpell = function(link) if link == carried.hyperlink then return "Rearrange Notes", spellID end end,
        GetItemLocation = function(id) if id == guid then return location end end,
        GetItemGUID = function(at) if at == location then return currentGUID end end,
    }
    for itemID, expected in pairs({[219191] = 448280, [221968] = 448282}) do
        carried.itemID, carried.hyperlink, spellID = itemID, ("|Hitem:%d|h[Notes]|h"):format(itemID), expected
        local result = assert(read(bag, slot))
        assert(result.spellID == expected and result.inputItemID == itemID and result.inputQuantity == 15
            and result.outputItemID == 219192 and result.outputQuantity == 1)
        callback(GameTooltip, {guid = guid})
        assert(shown == "Uses 15 matching notes to create 1 × Comprehensibly Organized Ideas.")
    end
    version, build = "12.1.7", 71138
    assert(read(bag, slot))
    currentGUID, shown = "Item-different", nil
    callback(GameTooltip, {guid = guid})
    assert(not shown, "stale location cannot show another stack's output")
    currentGUID, forbidden = guid, true
    callback(GameTooltip, {guid = guid})
    assert(not shown)
    forbidden, build = false, 70961
    assert(not read(bag, slot), "version and build must match the same pin")
    build, skill.professionID = 71138, 2827
    assert(not read(bag, slot), "another expansion's Engineering skill does not qualify")
    skill.professionID, skill.skillLevel = 2875, 0
    assert(not read(bag, slot))
    skill.skillLevel, bag = 1, 6
    assert(not read(bag, slot), "bank locations do not qualify as carried notes")
    bag, spellID = 0, 452422
    assert(not read(bag, slot), "the separate learn-a-recipe item use does not qualify")
    spellID = carried.itemID == 219191 and 448280 or 448282
    carried.hyperlink = "|Hitem:219192|h[Ideas]|h"
    assert(not read(bag, slot), "the bag item and tooltip link must agree")

    -- The same carried-item hook also works for Midnight finishing reagents.
    assert(loadfile("FluxCraft/CraftOutputModern.lua"))("FluxLogistics", namespace)
    local conversion = namespace.CraftOutputModern.ReadFinishingReagentConversion
    skill.skillLevel = 0
    for _, row in ipairs({
        {247719, 1269427, 247724}, -- Multicraft Matrix
        {247725, 1269426, 247726}, -- Resourceful Rebar
        {260630, 1269429, 247788}, -- Ingenious Identifier
    }) do
        local itemID, useSpellID, resultItemID = row[1], row[2], row[3]
        carried.itemID, carried.hyperlink, spellID = itemID, ("|Hitem:%d|h[Material]|h"):format(itemID), useSpellID
        for _, patch in ipairs({{"12.1.5", "70961"}, {"12.1.7", 71138}}) do
            version, build = patch[1], patch[2]
            local profile = assert(conversion(itemID, carried.hyperlink))
            assert(profile.spellID == useSpellID and profile.inputItemID == itemID and profile.inputQuantity == 5
                and profile.outputItemID == resultItemID and profile.outputQuantity == 1)
            assert(not profile.chance and not profile.bonusPossible, "the conversion establishes only the created reagent quantity")
        end
        shown = nil
        callback(GameTooltip, {guid = guid})
        local names = namespace.L.craftOutputItemNames
        assert(shown == ("Uses 5 × %s to make 1 × %s."):format(names[itemID], names[resultItemID]))
    end
    build = 71139
    assert(not conversion(carried.itemID, carried.hyperlink), "the conversion amounts use the exact audited build")
    build, spellID = 71138, 1269427
    assert(not conversion(260630, carried.hyperlink), "a different use spell cannot establish the conversion")
    assert(not conversion(247719, carried.hyperlink))
    spellID, bag, shown = 1269429, 6, nil
    callback(GameTooltip, {guid = guid})
    assert(not shown, "the carried conversion path excludes bank inventory")
    bag, currentGUID = 0, "Item-different"
    callback(GameTooltip, {guid = guid})
    assert(not shown, "the tooltip location must still hold the exact carried item")
    namespace.target = "forever"
    assert(not conversion(260630, carried.hyperlink))
end

do
    local priorTarget, priorBuild = namespace.target, GetBuildInfo
    local targetVersion, targetBuild = "1.60.1", "71139"
    GetBuildInfo = function() return targetVersion, targetBuild end
    namespace.target = "forever"
    local output = namespace.CraftOutput
    local recipe = {recipeID = 13240, professionId = 2941, outputKind = "item", outputItemID = 10577,
        baseOutputMin = 1, baseOutputMax = 1}
    local identity = assert(engineering.Get(13240, 202))
    assert(identity.kind == "engineering-reload" and identity.nominalQuantity == 1
        and identity.nominalItemID == 10577 and identity.charges == 6 and identity.netStock == 0)
    assert(output.IsVariableRecipe(13240, 202) and output.IsVariableRecipe(recipe)
        and output.IsVariableRecipeID(13240))
    assert(not output.IsVariableOutputItem(13240, 10577), "a reload cannot fulfill a new mortar receipt")
    assert(not output.Resolve(recipe), "a native gross quantity of one must not become an item supply")
    local profile = assert(output.GetVariableOutput(recipe))
    assert(profile.itemID == 10577 and profile.charges == 6 and profile.netStock == 0)
    assert(output.VariableOutputText(profile) == "Reloads one Goblin Mortar to 6 charges and adds 0 new mortars.")
    assert(not output.GetVariableOutput(recipe, {foreign = true}))
    assert(not engineering.Get(12716, 202) and not engineering.Get(13240, 171))
    for _, pin in ipairs({
        {"era", "1.15.9", "70576"}, {"anniversary", "2.5.6", 70577},
        {"classic", "3.4.3", "54261"}, {"classic", "3.4.5", "63697"},
    }) do
        namespace.target, targetVersion, targetBuild = pin[1], pin[2], pin[3]
        local legacy = {id = "legacy:spell:13240", legacy = true, legacySpellID = 13240, professionId = 202,
            outputKind = "item", outputItemID = 10577, baseOutputMin = 1, baseOutputMax = 1}
        assert(output.IsVariableRecipe(legacy) and not output.Resolve(legacy))
        local reload = assert(output.GetVariableOutput(legacy))
        assert(reload.charges == 6 and reload.netStock == 0 and not output.IsVariableOutputItem(13240, 10577))
        assert(not output.GetVariableOutput(legacy, {foreign = true}))
        legacy.legacySpellID = 12716
        assert(not output.IsVariableRecipe(legacy) and output.Resolve(legacy).outputMin == 1,
            "making a fresh Goblin Mortar still supplies one")
        legacy.id, legacy.legacySpellID = "legacy:fp:202:10577:1:1:3860x1:10505x3:10577x1", nil
        legacy.legacyFingerprint = "10577:1:1:3860x1:10505x3:10577x1"
        assert(output.IsVariableRecipe(legacy) and not output.Resolve(legacy),
            "the exact linkless mortar reload has no net stock")
        legacy.legacyFingerprint = "10577:1:1:3860x1:10505x3:10577x2"
        assert(not output.IsVariableRecipe(legacy), "a different reagent signature cannot identify the reload")
        assert(not engineering.Get(13240, 2941), "Forever's child skill line applies only on Forever")
    end
    for _, pin in ipairs({{"3.4.3", "54262"}, {"3.4.5", "63698"}, {"4.4.2", "60895"}}) do
        namespace.target, targetVersion, targetBuild = "classic", pin[1], pin[2]
        assert(not engineering.Get(13240, 202), "Unverified Classic builds do not inherit the historical Wrath rule")
    end
    namespace.target, targetVersion = "forever", "1.60.1"
    targetBuild = 71140
    assert(not output.IsVariableRecipe(recipe), "a different Forever build has no audited reload rule")
    namespace.target, targetBuild = "retail", 71139
    assert(not output.IsVariableRecipe(recipe), "Forever's reload rule cannot affect another client")
    namespace.target, GetBuildInfo = priorTarget, priorBuild
end

do
    local priorTarget, priorBuild = namespace.target, GetBuildInfo
    local version, build = "2.5.6", "70577"
    namespace.target = "anniversary"
    GetBuildInfo = function() return version, build end
    local output = namespace.CraftOutput
    for _, row in ipairs({{30347, 34504, 45171, 23773}, {43676, 20475, 43674, 33803}}) do
        local spell, item, useSpell, ammo = (table.unpack or unpack)(row)
        local recipe = {legacy = true, legacySpellID = spell, professionId = 202,
            professionSkillLineID = 202, outputKind = "item", outputItemID = item, learned = true}
        assert(not output.IsVariableRecipe(recipe))
        local profile = assert(output.Resolve(recipe))
        assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1)
        local device = profile.ammunitionMachine
        assert(device.recipeID == spell and device.itemID == item and device.useSpellID == useSpell
            and device.ammunitionItemID == ammo and device.unitsPerUse == 200 and device.charges == 5
            and not profile.sideOutputItemIDs)
        assert(output.BonusText(profile) == namespace.L.craftOutputAmmunitionMachine:format(
            5, 200, namespace.L.craftOutputItemNames[ammo]))
        assert(not output.Resolve(recipe, {foreign = true}))
        recipe.yield = 2
        assert(output.Resolve(recipe).outputMin == 2, "A readable native count stays authoritative")
        assert(not output.Resolve(recipe, {foreign = true}).ammunitionMachine)
        recipe.yield, recipe.learned = nil, false
        assert(not output.Resolve(recipe), "An unlearned row cannot recover a stock count")
        recipe.learned, recipe.professionId = true, 197
        assert(not output.Resolve(recipe), "A conflicting Tailoring identity cannot use Engineering output")
        recipe.professionId, recipe.outputItemID = 202, ammo
        assert(not output.Resolve(recipe), "The ammunition is made by item use")
        recipe.outputItemID, recipe.legacySpellID = item, nil
        assert(not output.Resolve(recipe), "Stock recovery requires the exact linked recipe")
        recipe.legacySpellID, build = spell, "70578"
        assert(not output.Resolve(recipe), "Only the audited Anniversary build supplies the output")
        for _, pin in ipairs({{"3.4.3", "54261"}, {"3.4.5", "63697"}}) do
            namespace.target, version, build = "classic", pin[1], pin[2]
            local historical = assert(output.Resolve(recipe))
            local historicalDevice = historical.ammunitionMachine
            assert(historical.outputMin == 1 and historical.outputMax == 1 and historical.possibleOutputMax == 1
                and historicalDevice.itemID == item and historicalDevice.useSpellID == useSpell
                and historicalDevice.ammunitionItemID == ammo and historicalDevice.charges == 5
                and historicalDevice.unitsPerUse == 200 and not historical.sideOutputItemIDs)
            assert(output.BonusText(historical) == output.BonusText(profile))
            build = tostring(tonumber(build) + 1)
            assert(not output.Resolve(recipe), "An unverified Wrath build has no item-use rule")
        end
        namespace.target, version, build = "anniversary", "3.4.5", "63697"
        assert(not output.Resolve(recipe), "A historical Classic pin does not qualify a different client project")
        namespace.target, version, build = "anniversary", "2.5.6", "70577"
    end
    namespace.target, GetBuildInfo = priorTarget, priorBuild
end

do
    local priorBuild = GetBuildInfo
    for _, pin in ipairs({{"3.4.3", "54261"}, {"3.4.5", "63697"}}) do
        local build = pin[2]
        GetBuildInfo = function() return pin[1], build end
        local historical = {target = "classic", enchantingTarget = "classic"}
        for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "CraftOutputSalvage", "CraftOutputEngineering"}) do
            assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", historical)
        end
        local output, provider = historical.CraftOutput, historical.CraftOutputEngineering
        for _, row in ipairs({{56476, 37567, 48807, 33447, 41166}, {56477, 42546, 56403, 33448, 42545}}) do
            local spell, item, useSpell, potion, injector = (table.unpack or unpack)(row)
            local recipe = {legacy = true, legacySpellID = spell, professionId = 202,
                outputKind = "item", outputItemID = item, learned = true}
            local profile = assert(output.Resolve(recipe))
            local conversion = profile.injectorKitUse
            assert(profile.outputMin == 8 and profile.outputMax == 8 and profile.possibleOutputMax == 8
                and not output.IsVariableRecipe(recipe) and not profile.sideOutputItemIDs)
            assert(conversion.recipeID == spell and conversion.itemID == item and conversion.useSpellID == useSpell
                and conversion.potionItemID == potion and conversion.potionQuantity == 20
                and conversion.injectorItemID == injector and conversion.injectorQuantity == 20)
            local names = historical.L.craftOutputItemNames
            assert(output.BonusText(profile) == historical.L.craftOutputEngineeringInjectorKit:format(
                20, names[potion], 20, names[injector]))
            assert(not output.Resolve(recipe, {foreign = true}))
            recipe.yield = 8
            assert(not output.Resolve(recipe, {foreign = true}).injectorKitUse)
            recipe.outputItemID = injector
            assert(not provider.GetInjectorKitUse(recipe))
            recipe.outputItemID, recipe.professionSkillLineID = item, 171
            assert(not provider.GetInjectorKitUse(recipe))
            recipe.professionSkillLineID, recipe.learned = 202, false
            assert(not provider.GetInjectorKitUse(recipe))
            recipe.learned, historical.enchantingTarget = true, "anniversary"
            assert(not provider.GetInjectorKitUse(recipe))
            historical.enchantingTarget, build = "classic", tostring(tonumber(build) + 1)
            assert(not provider.GetInjectorKitUse(recipe))
            build = pin[2]
        end
    end
    GetBuildInfo = priorBuild
end

do
    local priorTarget, priorBuild = namespace.target, GetBuildInfo
    local priorItem, priorSpell = C_Item, C_Spell
    local output = namespace.CraftOutput
    C_Item = nil
    C_Spell = {GetSpellName = function(id)
        if id == 2108 then return "Localized Leatherworking" end
        if id == 4036 then return "Localized Engineering" end
    end}
    for _, pin in ipairs({
        {"anniversary", "2.5.6", "70577"}, {"classic", "3.4.3", "54261"}, {"classic", "3.4.5", "63697"},
    }) do
        local target, version, build = (table.unpack or unpack)(pin)
        GetBuildInfo = function() return version, build end
        for _, row in ipairs({
            {19567, 15846, 19566, 8150, 15409, 165, 250, "Localized Leatherworking"},
            {21940, 17716, 21935, 159, 17202, 202, 190, "Localized Engineering"},
        }) do
            namespace.target, build = target, pin[3]
            local spell, item, useSpell, reagent, result, skill, rank, skillName = (table.unpack or unpack)(row)
            local recipe = {legacy = true, legacySpellID = spell, professionId = 202, professionSkillLineID = 202,
                outputKind = "item", outputItemID = item, learned = true}
            local profile = assert(output.Resolve(recipe))
            local use = assert(profile.reusableDeviceUse)
            assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1
                and not output.IsVariableRecipe(recipe) and not profile.sideOutputItemIDs,
                "Only the manufactured device is direct stock")
            assert(use.recipeID == spell and use.itemID == item and use.useSpellID == useSpell
                and use.inputItemID == reagent and use.inputQuantity == 1
                and use.createdItemID == result and use.createdQuantity == 1
                and use.requiredProfessionID == skill and use.requiredSkill == rank)
            local L = namespace.L
            local text = assert(output.BonusText(profile))
            assert(text:find(L.craftOutputReusableEngineeringDevice:format(
                1, L.craftOutputItemNames[reagent], 1, L.craftOutputItemNames[result]), 1, true))
            assert(text:find(L.craftOutputReusableEngineeringRequirement:format(skillName, rank), 1, true))
            assert(not output.Resolve(recipe, {foreign = true}))
            local min, max = output.ReadMissingStockYield(recipe, nil, 1)
            assert(min == 1 and max == 1 and not output.ReadMissingStockYield(recipe, nil, 2))
            recipe.yield = 2
            assert(output.Resolve(recipe).outputMin == 2, "Readable native counts stay authoritative")
            assert(not output.Resolve(recipe, {foreign = true}).reusableDeviceUse)
            assert(not output.Resolve(recipe, {orderID = 1}).reusableDeviceUse)
            recipe.yield, recipe.outputItemID = nil, result
            assert(not output.Resolve(recipe), "The use result is not the recipe stock item")
            recipe.outputItemID, recipe.legacySpellID = item, useSpell
            assert(not output.Resolve(recipe), "The use spell is not the crafting recipe")
            recipe.legacySpellID, recipe.professionSkillLineID = spell, 165
            assert(not output.Resolve(recipe), "An unrelated profession cannot recover Engineering stock")
            recipe.professionSkillLineID, recipe.learned = 202, false
            assert(not output.Resolve(recipe), "The fallback does not qualify an unlearned recipe")
            recipe.learned, build = true, tostring(tonumber(pin[3]) + 1)
            assert(not output.Resolve(recipe), "An unmatched build does not inherit the rule")
            build, namespace.target = pin[3], "forever"
            assert(not output.Resolve(recipe), "This rule applies only on the audited progression projects")
        end
    end
    namespace.target, GetBuildInfo, C_Item, C_Spell = priorTarget, priorBuild, priorItem, priorSpell
end

print("Engineering yield, carried notes, finishing reagent conversions, mortar reload and device uses passed")
