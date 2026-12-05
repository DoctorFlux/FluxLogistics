local addon = {enchantingTarget = "retail"}
assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", addon)
assert(loadfile("FluxCraft/CraftOutputCooking.lua"))("FluxLogistics", addon)
local read = addon.CraftOutputCooking.Read

local recipes = {
    {160958, 111431, 2543}, -- Draenor
    {381365, 197758, 2824}, -- Dragon Isles
    {381417, 197794, 2824}, -- Shared banquet output
    {445082, 222702, 2873}, -- Khaz Algar
    {447869, 225876, 2873}, -- Prepared Ingredients
    {1226200, 242304, 2908}, -- Midnight
    {1226175, 255846, 2908}, -- Harandar Celebration
    {1296419, 275261, 2908}, -- Sweet-And-Sour Skewers
}

for _, ids in ipairs(recipes) do
    local recipeID, itemID, child = ids[1], ids[2], ids[3]
    C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
        assert(id == recipeID)
        return {professionID = child, parentProfessionID = 185, skillLevel = 42, maxSkillLevel = 100}
    end}
    local result = assert(read(recipeID, itemID))
    assert(result.skillLineID == child and result.rank == 42 and result.maxRank == 100)
    assert(result.minimum == nil and result.maximum == nil)
    assert(read(recipeID, itemID - 1) == nil)
end

assert(read(1226167, 222693) == nil, "Hearty Food derives its item from the selected input")
assert(read(447878, 223968) == nil, "An unused spell description cannot classify a recipe")
assert(read(1226200, nil) == nil)

local info
C_TradeSkillUI = {GetProfessionInfoByRecipeID = function() return info end}
local function assertNoRank()
    local result = assert(read(1226200, 242304))
    assert(result.skillLineID == 2908 and result.rank == nil and result.maxRank == nil)
end

assertNoRank()
info = {professionID = 185, parentProfessionID = 0, skillLevel = 42, maxSkillLevel = 100}
assertNoRank()
info = {professionID = 2873, parentProfessionID = 185, skillLevel = 42, maxSkillLevel = 100}
assertNoRank()
info = {professionID = 2908, parentProfessionID = 164, skillLevel = 42, maxSkillLevel = 100}
assertNoRank()
info.parentProfessionID, info.skillLevel = 185, 101
assertNoRank()
info.skillLevel, info.maxSkillLevel = 42, 0
assertNoRank()
info.maxSkillLevel = 100
canaccesstable = function(value) return value ~= info end
assertNoRank()
canaccesstable = nil
issecretvalue = function(value) return value == 42 end
assertNoRank()
issecretvalue = nil
C_TradeSkillUI.GetProfessionInfoByRecipeID = function() error("unavailable") end
assertNoRank()
C_TradeSkillUI = nil
assertNoRank()

local lookupCount = 0
local fallback = {professionID = 2908, parentProfessionID = 185, skillLevel = 54, maxSkillLevel = 100}
C_TradeSkillUI = {
    GetProfessionInfoByRecipeID = function() return info end,
    GetProfessionInfoBySkillLineID = function(id)
        assert(id == 2908)
        lookupCount = lookupCount + 1
        return fallback
    end,
}

info = {professionID = 185, skillLevel = 150, maxSkillLevel = 300}
assert(read(1226200, 242304).rank == 54, "Parent-only recipe scope uses the validated child")
info = {professionID = 0, parentProfessionID = 185}
assert(read(1226200, 242304).rank == 54)
info = nil
assert(read(1226200, 242304).rank == 54, "An unavailable recipe uses its audited child")
info = {professionID = 2873, parentProfessionID = 185}
assertNoRank()
info = {professionID = 2908, parentProfessionID = 164}
assertNoRank()
info = {professionID = 185, parentProfessionID = 164}
assertNoRank()
info = {professionID = 2908, parentProfessionID = 185, skillLevel = 39, maxSkillLevel = 100}
assert(read(1226200, 242304).rank == 39, "A validated recipe scope takes precedence")
assert(lookupCount == 3, "Contradictory recipe scopes must stop the fallback")
C_TradeSkillUI.GetProfessionInfoByRecipeID = nil
assert(read(1226200, 242304).rank == 54)
fallback.professionID = 2873
assertNoRank()
fallback.professionID, fallback.parentProfessionID = 2908, 164
assertNoRank()

do
    local retail = {target = "retail"}
    local callback, shown
    Enum = {BagIndex = {Backpack = 0, ReagentBag = 5}, TooltipDataType = {Item = 0}}
    TooltipDataProcessor = {AddTooltipPostCall = function(kind, update)
        assert(kind == Enum.TooltipDataType.Item)
        callback = update
    end}
    GameTooltip = {IsForbidden = function() return false end, AddLine = function(_, text) shown = text end}
    for _, module in ipairs({"Locale", "CraftOutputCooking"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", retail)
    end
    local readPrepared = retail.CraftOutputCooking.ReadPreparedIngredients
    local version, build = "12.1.7", 71138
    GetBuildInfo = function() return version, build end
    local bag, slot, guid = 5, 1, "Item-Prepared"
    local item = {itemID = 146757, hyperlink = "|Hitem:146757|h[Prepared Ingredients]|h"}
    local location = {IsBagAndSlot = function() return true end, GetBagAndSlot = function() return bag, slot end}
    local spellID = 239550
    C_Container = {GetContainerItemInfo = function(b, s) if b == bag and s == slot then return item end end}
    C_Item = {
        GetItemSpell = function(link) if link == item.hyperlink then return "Prepared Ingredients", spellID end end,
        GetItemLocation = function() return location end,
        GetItemGUID = function(candidate) if candidate == location then return guid end end,
    }
    local skills = {professionID = 2542, parentProfessionID = 185, skillLevel = 1}
    C_TradeSkillUI = {GetProfessionInfoBySkillLineID = function(id) if id == 2542 then return skills end end}

    local result = assert(readPrepared(bag, slot))
    assert(result.spellID == 239550 and result.inputItemID == 146757 and result.inputQuantity == 10
        and result.maximumServings == 10 and not result.outputItemID and not result.minimum)
    assert(not retail.CraftOutputCooking.Read(239550, 146757), "The item-use action is separate from recipes")
    callback(GameTooltip, {guid = guid})
    assert(shown and shown:find("10 ingredients", 1, true) and shown:find("up to 10 servings", 1, true))
    shown = nil
    callback(GameTooltip, {guid = "stale"})
    assert(not shown, "Tooltip GUID must still identify the exact carried input")

    version, build = "12.1.5", "70961"
    assert(readPrepared(bag, slot))
    build = "71138"
    assert(not readPrepared(bag, slot), "Do not combine a different audited version and build")
    version, build = "12.1.7", 71138
    skills.skillLevel = 0
    assert(not readPrepared(bag, slot), "An untrained cook does not qualify")
    skills.skillLevel, skills.professionID = 100, 2873
    assert(not readPrepared(bag, slot), "Another expansion's Cooking rank does not qualify")
    skills.professionID = 2542
    bag = 6
    callback(GameTooltip, {guid = guid})
    assert(not shown, "A bank slot does not qualify")
    bag, spellID = 1, 0
    assert(not readPrepared(bag, slot), "The client must report the exact item-use spell")
    spellID = 239550
    item.hyperlink = "|Hitem:146758|h[Prepared Ingredients]|h"
    assert(not readPrepared(bag, slot), "An item ID and link mismatch does not qualify")
end

do
    local retail = {target = "retail"}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputCooking", "CraftOutputSalvage"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", retail)
    end
    local readSelected = retail.CraftOutputSalvage.Read
    local selected, rankReads, foreign, ready = {}, 0, false, true
    retail.Catalog = {IsForeignSession = function() return foreign end}
    local skill = {professionID = 2908, parentProfessionID = 185, skillLevel = 42, maxSkillLevel = 100}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) if id == selected.recipeID then return selected end end,
        IsTradeSkillReady = function() return ready end,
        GetProfessionInfoByRecipeID = function(id)
            assert(id == selected.recipeID)
            rankReads = rankReads + 1
            return skill
        end,
    }
    C_Item = nil
    Professions = nil
    local cases = {
        {1296449, 242639, "Practically Pork", {275280, 275281, 275282, 275283, 275284}},
        {1296450, 242640, "Plant Protein", {275285, 275286, 275287, 275288, 275289}},
        {1259655, 253403, "Thalassian Fillet", {238365, 238384, 274587, 274594, 279091, 279093, 279094}},
        {445117, 222737, "Chopped Mycobloom", {210796, 210797, 210798}, 5},
        {445118, 222738, "Portioned Steak", {223512, 225565, 225566, 225567, 225568, 225569, 225911}, 5},
        {445119, 222739, "Spiced Meat Stock", {223512, 225565, 225566, 225567, 225568, 225569, 225911}, 5},
        {445127, 222741, "Fresh Fillet", {220134, 220139, 220141, 220145, 220153, 222533, 227673}, 5},
    }
    selected.learned, selected.isSalvageRecipe = true, true
    for _, case in ipairs(cases) do
        local recipeID, itemID, name = case[1], case[2], case[3]
        local inputQuantity = case[5] or 1
        local skillLineID = case[5] and 2873 or 2908
        local fishRarity = recipeID == 1259655 or recipeID == 445127
        skill.professionID = skillLineID
        selected.recipeID = recipeID
        for index, inputItemID in ipairs(case[4]) do
            local bonus = assert(readSelected(recipeID, inputItemID))
            local conversion = bonus.conversion
            assert(bonus.inputItemID == inputItemID and bonus.recipeID == recipeID)
            assert(conversion.inputQuantity == inputQuantity and #conversion.outputItemIDs == 1
                and conversion.outputItemIDs[1] == itemID)
            assert(not (conversion.minimum or conversion.maximum or conversion.qualityCap))
            local readSkill = conversion.cookingSkill
            assert(readSkill.skillLineID == skillLineID and readSkill.rank == 42 and readSkill.maxRank == 100)
            local profile = {bonus = bonus, inputItemID = inputItemID, inputQuantity = inputQuantity}
            local text = assert(retail.CraftOutput.SalvagePreviewText(profile))
            assert(text:find(name .. ". Quantity unverified.", 1, true) and text:find("Cooking skill: 42/100", 1, true))
            assert((text:find("fish's rarity", 1, true) ~= nil) == fishRarity)
            if recipeID == 445117 then
                assert(conversion.reagentQuality == index and text:find("herb's quality (" .. index .. ")", 1, true))
            else
                assert(not conversion.reagentQuality)
            end
            profile.inputQuantity = inputQuantity + 1
            assert(not retail.CraftOutput.SalvagePreviewText(profile):find(name, 1, true),
                "mismatched live input quantity does not reuse the audited conversion")
        end
    end
    local before = rankReads
    assert(not readSelected(445127, 220140) and not readSelected(445127, 238365),
        "unused item IDs and fish from a different expansion are excluded")
    selected.recipeID = 445117
    assert(not readSelected(445117, 210799) and not readSelected(445117, 223512))
    assert(not readSelected(1259655, 279092) and not readSelected(1259655, 275280))
    selected.recipeID = 1296450
    assert(not readSelected(1296450, 275284) and not readSelected(1296450, 242640))
    assert(rankReads == before, "unsupported material never reads crafting skill")
    skill.professionID = 2873
    assert(not readSelected(1296450, 275285).conversion.cookingSkill.rank, "other expansion rank does not qualify")
    skill.professionID, skill.parentProfessionID = 2908, 356
    assert(not readSelected(1296450, 275285).conversion.cookingSkill.rank, "parent skill must be Cooking")
    before = rankReads
    foreign = true
    assert(not readSelected(1296450, 275285))
    foreign, ready = false, false
    assert(not readSelected(1296450, 275285))
    ready, selected.learned = true, false
    assert(not readSelected(1296450, 275285))
    selected.learned, selected.isSalvageRecipe = true, false
    assert(not readSelected(1296450, 275285))
    selected.isSalvageRecipe, retail.target = true, "forever"
    assert(not readSelected(1296450, 275285) and rankReads == before, "only exact local Retail selections can read rank")
end

do
    local forever = {target = "forever"}
    local count, usable, level, spellID, build = 1, true, 35, 1292332, "71139"
    local fishing = {professionID = 2943, parentProfessionID = 356, skillLevel = 275}
    local fish, bag, slot, guid = {}, 4, 2, "fish-guid"
    local text, callback
    Enum = {BagIndex = {Backpack = 0, Bag_4 = 4, ReagentBag = 5}, TooltipDataType = {Item = 1}}
    local location = {IsBagAndSlot = function() return true end, GetBagAndSlot = function() return bag, slot end}
    GameTooltip = {IsForbidden = function() return false end, AddLine = function(_, line) text = line end}
    TooltipDataProcessor = {AddTooltipPostCall = function(kind, f)
        assert(kind == Enum.TooltipDataType.Item)
        callback = f
    end}
    C_Container = {GetContainerItemInfo = function(foundBag, foundSlot)
        assert(foundBag == bag and foundSlot == slot)
        return fish
    end}
    C_Item = {
        GetItemLocation = function() return location end,
        GetItemGUID = function() return guid end,
        GetItemCount = function(id, bank, charges, reagent, account)
            assert(id == 273636 and bank == false and charges == false and reagent == false and account == false)
            return count
        end,
        IsUsableItem = function(id) assert(id == 273636); return usable end,
        GetItemSpell = function(id) assert(id == 273636); return "Prepare Fish", spellID end,
    }
    C_TradeSkillUI = {GetProfessionInfoBySkillLineID = function(id) assert(id == 2943); return fishing end}
    UnitLevel = function(unit) assert(unit == "player"); return level end
    GetBuildInfo = function() return "1.60.1", build end
    for _, module in ipairs({"Locale", "CraftOutputCooking"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", forever)
    end
    local read = forever.CraftOutputCooking.ReadPreparedFish
    for _, id in ipairs({13755, 13756}) do
        fish.itemID, fish.hyperlink = id, ("|Hitem:%d|h[fish]|h"):format(id)
        local profile = assert(read(bag, slot))
        assert(profile.inputItemID == id and profile.inputQuantity == 1 and profile.outputItemID == 273295)
        assert(not (profile.outputQuantity or profile.minimum or profile.maximum))
        callback(GameTooltip, {guid = guid})
        assert(text == "Prepare 1 of this fish with Chef's Knife to produce Seasonal Fish Steaks. Quantity unverified.")
    end
    text = nil
    callback(GameTooltip, {guid = "another-item"})
    assert(not text, "the current tooltip must identify the matching carried fish")
    bag = 5
    assert(not read(bag, slot))
    bag, count = 4, 0
    assert(not read(bag, slot))
    count, usable = 1, false
    assert(not read(bag, slot))
    usable, level = true, 34
    assert(not read(bag, slot))
    level, fishing.skillLevel = 35, 274
    assert(not read(bag, slot))
    fishing.skillLevel, fishing.parentProfessionID = 275, 185
    assert(not read(bag, slot))
    fishing.parentProfessionID, spellID = 356, 123
    assert(not read(bag, slot))
    spellID, build = 1292332, "71140"
    assert(not read(bag, slot))
    build, fish.hyperlink = "71139", "|Hitem:13755|h[fish]|h"
    assert(not read(bag, slot))
    fish.itemID = 13757
    fish.hyperlink = "|Hitem:13757|h[another fish]|h"
    assert(not read(bag, slot))
end

do
    local forever = {target = "forever"}
    local equippedID, subclass, slot, guid = 6365, 20, 16, "fishing-pole"
    local committed, rank, staged = {136849}, 1, false
    local enchant = {hasEnchant = true, enchantID = 263, timeLeft = 10000}
    local activeAura, build, shown, callback = nil, "71139"
    local reportedAura
    INVSLOT_MAINHAND = 16
    Constants = nil
    Enum = {ItemClass = {Weapon = 2}, ItemWeaponSubclass = {Fishingpole = 20}, WeaponSlot = {MainHand = 0},
        TooltipDataType = {Item = 1}}
    local location = {IsEquipmentSlot = function() return true end, GetEquipmentSlot = function() return slot end}
    GetBuildInfo = function() return "1.60.1", build end
    GetInventoryItemID = function(unit, index)
        assert(unit == "player" and index == INVSLOT_MAINHAND)
        return equippedID
    end
    C_Item = {
        GetItemLocation = function() return location end,
        GetItemGUID = function() return guid end,
        GetItemID = function() return 6365 end,
        GetWeaponEnchantInfo = function(weapon)
            assert(weapon == Enum.WeaponSlot.MainHand)
            return {enchant}
        end,
        GetItemInfoInstant = function(itemID) return itemID, nil, nil, nil, nil, 2, subclass end,
    }
    C_UnitAuras = {GetPlayerAuraBySpellID = function(id)
        assert(id == 1280341 or id == 1280342)
        if id == activeAura then return {spellId = reportedAura or id} end
    end}
    C_Traits = {
        GetConfigIDByTreeID = function(tree) assert(tree == 1187); return 42 end,
        GetNodeInfo = function(config, node)
            assert(config == 42 and node == 110293)
            return {ID = node, activeRank = rank, entryIDsWithCommittedRanks = committed}
        end,
        ConfigHasStagedChanges = function(config) assert(config == 42); return staged end,
    }
    GameTooltip = {IsForbidden = function() return false end, AddLine = function(_, line) shown = line end}
    TooltipDataProcessor = {AddTooltipPostCall = function(kind, f)
        assert(kind == Enum.TooltipDataType.Item)
        callback = f
    end}
    for _, module in ipairs({"Locale", "CraftOutputLegacy", "CraftOutputCooking"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", forever)
    end
    local read = forever.CraftOutputLegacy.ReadFishingLureYield
    for id = 263, 266 do
        enchant.enchantID = id
        for points = 1, 2 do
            rank = points
            local profile = assert(read())
            assert(profile.spellID == 1225455 and profile.enchantID == id and profile.chance == points / 4
                and not profile.outputItemID and not profile.maximum)
            callback(GameTooltip, {guid = guid})
            assert(shown == ("Luremaster gives a %d%% chance to catch an extra fish with this lure."):format(points * 25))
        end
    end
    shown = nil
    callback(GameTooltip, {guid = "stale"})
    assert(not shown)
    slot = 17
    callback(GameTooltip, {guid = guid})
    assert(not shown)
    slot, equippedID = 16, 6366
    callback(GameTooltip, {guid = guid})
    assert(not shown, "a different pole in the slot cannot update this tooltip")
    equippedID, subclass = 6365, 0
    assert(not read(), "other weapons cannot activate the fishing preview")
    subclass, enchant.enchantID = 20, 8773
    assert(not read(), "rack-derived Camper's Lure outcome is unverified")
    enchant.enchantID, enchant.timeLeft = 263, 0
    assert(not read())
    enchant.timeLeft, activeAura = 10000, 1280341
    assert(not read())
    callback(GameTooltip, {guid = guid})
    assert(shown == forever.L.craftOutputUncommonFishing)
    activeAura = 1280342
    assert(not read())
    callback(GameTooltip, {guid = guid})
    assert(shown == forever.L.craftOutputRareFishing)
    shown, reportedAura = nil, 1280341
    callback(GameTooltip, {guid = guid})
    assert(not shown, "a different reported aura cannot qualify for either camp fishing effect")
    reportedAura, equippedID = nil, 6366
    callback(GameTooltip, {guid = guid})
    assert(not shown, "a camp bonus cannot be attached to a different fishing pole")
    equippedID, subclass = 6365, 0
    callback(GameTooltip, {guid = guid})
    assert(not shown, "a camp bonus requires an equipped fishing pole")
    subclass, build = 20, "71140"
    callback(GameTooltip, {guid = guid})
    assert(not shown, "camp auras are scoped to the audited Forever build")
    build, activeAura = "71139", nil
    callback(GameTooltip, {guid = guid})
    assert(shown == forever.L.craftOutputLuremasterChance:format(50), "the standard lure preview returns after the aura ends")
    activeAura, staged = nil, true
    assert(not read(), "pending ranks cannot qualify")
    staged, committed = false, {136850}
    assert(not read(), "Master Chef's entry cannot be substituted")
    committed, build = {136849}, "71140"
    assert(not read())
    build, forever.target = "71139", "retail"
    assert(not read())
end

do
    local forever = {target = "forever"}
    local bag, slot, guid, build = 4, 2, "carried-scroll", "71139"
    local class, usable, count = "MAGE", true, 1
    local scroll, selected, currentSpell, shown, callback = {}
    local cases = {
        {217496, 1302286, 7714, 217497, "Hypnotic Blade", "Narpas Sword"},
        {277490, 1302293, 273637, 276631, "Blade of Silverlaine", "Coldflame Saber"},
        {277504, 1302294, 13964, 276632, "Witchblade", "Wit's Edge"},
    }
    local location = {IsBagAndSlot = function() return true end, GetBagAndSlot = function() return bag, slot end}
    Enum = {BagIndex = {Backpack = 0, Bag_4 = 4}, TooltipDataType = {Item = 1}}
    GetBuildInfo = function() return "1.60.1", build end
    UnitClass = function(who) assert(who == "player"); return "Player class", class end
    C_Container = {GetContainerItemInfo = function(container, index)
        assert(container == bag and index == slot)
        return scroll
    end}
    C_Item = {
        GetItemLocation = function() return location end,
        GetItemGUID = function() return guid end,
        IsUsableItem = function(link) assert(link == scroll.hyperlink); return usable end,
        GetItemSpell = function(link) assert(link == scroll.hyperlink); return "Use scroll", currentSpell end,
        GetItemCount = function(itemID, bank, uses, reagentBank, accountBank)
            assert(itemID == selected[3] and bank == false and uses == false and reagentBank == false and accountBank == false)
            return count
        end,
        GetItemNameByID = function(itemID)
            if itemID == selected[3] then return selected[5] end
            if itemID == selected[4] then return selected[6] end
        end,
    }
    GameTooltip = {IsForbidden = function() return false end, AddLine = function(_, line) shown = line end}
    TooltipDataProcessor = {AddTooltipPostCall = function(kind, f) assert(kind == 1); callback = f end}
    for _, module in ipairs({"Locale", "CraftOutputLegacy", "CraftOutputCooking"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", forever)
    end
    local function hover(itemID, itemGUID)
        shown = nil
        callback(GameTooltip, {id = itemID or scroll.itemID, guid = itemGUID or guid})
        return shown
    end
    for _, row in ipairs(cases) do
        selected, currentSpell = row, row[2]
        scroll.itemID, scroll.hyperlink = row[1], ("|Hitem:%d|h[Scroll]|h"):format(row[1])
        assert(hover() == forever.L.craftOutputScrollWeaponUpgrade:format(1, row[5], 1, row[6]))
    end
    assert(not hover(217496) and not hover(nil, "stale-scroll"))
    bag = 5
    assert(not hover(), "the enhancement preview requires the exact carried scroll")
    bag, count = 4, 0
    assert(not hover(), "a weapon outside carried stock does not qualify")
    count, class = 1, "WARRIOR"
    assert(not hover())
    class, usable = "MAGE", false
    assert(not hover())
    usable, currentSpell = true, 1302286
    assert(not hover(), "a different use spell cannot borrow this scroll's output")
    currentSpell, build = 1302294, "71140"
    assert(not hover())
    build, forever.target = "71139", "retail"
    assert(not hover(), "the scroll upgrade is specific to Forever")

    forever.target = "forever"
    local readHybridization = forever.CraftOutputLegacy.ReadSeedHybridization
    for seed, spellID in pairs({[268415] = 1282617, [268416] = 1282618, [268417] = 1282619}) do
        scroll.itemID, scroll.hyperlink = seed, ("|Hitem:%d|h[Seeds]|h"):format(seed)
        local profile = assert(readHybridization(seed))
        assert(profile.spellID == spellID and profile.inputItemID == seed and profile.inputQuantity == 2)
        assert(not (profile.outputItemID or profile.outputQuantity or profile.minimum or profile.maximum))
        assert(hover() == forever.L.craftOutputSeedHybridization:format(2))
    end
    scroll.itemID, scroll.hyperlink = 268416, "|Hitem:268416|h[Seeds]|h"
    assert(not hover(268417) and not hover(nil, "stale-seeds"))
    bag = 5
    assert(not hover(), "a seed preview requires a physical bag item")
    bag, build = 4, "71140"
    assert(not hover())
    build, forever.target = "71139", "retail"
    assert(not hover() and not readHybridization(268416))
    forever.target = "forever"
    scroll.itemID, scroll.hyperlink = 268418, "|Hitem:268418|h[Scarce Herb Seeds]|h"
    assert(not hover() and not readHybridization(268418), "the current hotfix excludes Scarce Herb Seeds")
    assert(not readHybridization(268419), "unknown seed types do not borrow the preview")

    scroll.itemID, scroll.hyperlink, currentSpell = 9719, "|Hitem:9719|h[Broken Blade of Heroes]|h", 11923
    local smithing = {professionID = 2938, parentProfessionID = 164, skillLevel = 190}
    C_TradeSkillUI = {GetProfessionInfoBySkillLineID = function(id) assert(id == 2938); return smithing end}
    local stock = {[3859] = 4, [3466] = 4, [7068] = 2, [3486] = 2}
    C_Item.GetItemCount = function(id, bank, uses, reagentBank, accountBank)
        assert(stock[id] and bank == false and uses == false and reagentBank == false and accountBank == false)
        return stock[id]
    end
    C_Item.GetItemNameByID = function(id) assert(id == 9718); return "Reforged Blade of Heroes" end
    local reforge = assert(forever.CraftOutputLegacy.ReadSmithingReforge(scroll.itemID, scroll.hyperlink))
    assert(reforge.spellID == 11923 and reforge.inputItemID == 9719 and reforge.inputQuantity == 1
        and reforge.outputItemID == 9718 and reforge.outputQuantity == 1)
    assert(hover() == forever.L.craftOutputBrokenBladeReforge:format(1, "Reforged Blade of Heroes"))
    assert(not hover(9718) and not hover(nil, "stale-blade"))
    bag = 5
    assert(not hover())
    bag, smithing.skillLevel = 4, 189
    assert(not hover(), "the blade requires Blacksmithing 190")
    smithing.skillLevel, smithing.parentProfessionID = 190, 202
    assert(not hover())
    smithing.parentProfessionID, stock[3466] = 164, 3
    assert(not hover(), "the exact Strong Flux quantity must be carried")
    stock[3466], currentSpell = 4, 1302286
    assert(not hover())
    currentSpell, build = 11923, "71140"
    assert(not hover())

    local oldLevel, level = UnitLevel, 45
    UnitLevel = function(unit) assert(unit == "player"); return level end
    build, currentSpell, smithing.skillLevel = "71139", 1320864, 225
    scroll.itemID, scroll.hyperlink = 286644, "|Hitem:286644|h[Shattered Atal'ai Spear]|h"
    stock = {[3860] = 40, [6037] = 10, [7909] = 8, [7966] = 4, [7068] = 2}
    C_Item.GetItemNameByID = function(id) assert(id == 286645); return "Reforged Atal'ai Spear" end
    reforge = assert(forever.CraftOutputLegacy.ReadSmithingReforge(scroll.itemID, scroll.hyperlink))
    assert(reforge.spellID == 1320864 and reforge.inputItemID == 286644 and reforge.inputQuantity == 1
        and reforge.outputItemID == 286645 and reforge.outputQuantity == 1 and reforge.bindsOnPickup)
    assert(hover() == forever.L.craftOutputBoundSmithingReforge:format(1, "Reforged Atal'ai Spear", 225, 45))
    assert(not hover(286645) and not hover(nil, "stale-spear"))
    level = 44
    assert(not hover(), "the spear requires level 45")
    level, smithing.skillLevel = 45, 224
    assert(not hover(), "the spear requires Blacksmithing 225")
    smithing.skillLevel, stock[3860] = 225, 39
    assert(not hover(), "all forty Mithril Bars must be carried")
    stock[3860], currentSpell = 40, 11923
    assert(not hover(), "the spear must expose its exact current native use spell")
    currentSpell, build = 1320864, "71140"
    assert(not hover(), "the repair preview is scoped to the verified Forever build")
    UnitLevel = oldLevel
end

print("craft_output_cooking_test passed")
