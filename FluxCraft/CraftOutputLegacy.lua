local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Legacy = {}
FC.CraftOutputLegacy = Legacy

local ALCHEMY, COOKING, TAILORING, LEATHERWORKING, INSCRIPTION = 171, 185, 197, 165, 773
-- Legacy profession books can retain the opener's spell ID as the catalog
-- identity, including Artisan Alchemy (11611). Keep those IDs in the catalog.
local alchemyProfessions = {[ALCHEMY] = true, [2259] = true, [3101] = true, [3464] = true, [11611] = true,
    [28596] = true, [51304] = true, [80731] = true, [105206] = true}
local POTION, ELIXIR, FLASK = 1, 2, 3
local MASTER_CHEF, MASTER_CHEF_NODE, MASTER_CHEF_ENTRY = 1225457, 110289, 136850
local DEDICATED_STUDY, DEDICATED_STUDY_NODE, DEDICATED_STUDY_ENTRY = 1225469, 110284, 136844
local LUREMASTER, LUREMASTER_NODE, LUREMASTER_ENTRY = 1225455, 110293, 136849
local MIXOLOGY_QUEST, TRANSMUTATION_QUEST = 82090, 82089
local TRANSMUTATION_MASTER, POTION_MASTER, ELIXIR_MASTER = 28672, 28675, 28677
local seasonalCooldowns = {
    [17187] = {itemID = 12360, professionID = ALCHEMY}, -- Arcanite Bar
    [18560] = {itemID = 14342, professionID = TAILORING}, -- Mooncloth
    [19047] = {itemID = 15407, professionID = LEATHERWORKING}, -- Cured Rugged Hide
}
local seasonalCooldownByItem = {}
for _, rule in pairs(seasonalCooldowns) do seasonalCooldownByItem[rule.itemID] = rule end

local discoveryEngineering = {
    [435964] = {215127, 2, 5}, -- High-Yield Radiation Bomb
    [435966] = {215168, 2, 5}, -- Ez-Thro Radiation Bomb
    [1226206] = {238737, 2, 4}, -- Tinkerbox
    [1226207] = {238734, 1, 2}, -- Tinkerbox: Teleport
    [1226208] = {238735, 1, 2}, -- Tinkerbox: Nitro Boosts
    [1226209] = {238736, 1, 2}, -- Tinkerbox: Magnetic Displacement
}
local discoveryEngineeringByItem = {}
for _, rule in pairs(discoveryEngineering) do discoveryEngineeringByItem[rule[1]] = rule end

-- SoD retains the generic subclass on many alchemy outputs. Classify them by
-- item ID, including the four flasks from Ahn'Qiraj. Clients with specific
-- subclasses can supply their own classification for newer recipes.
local classicConsumables = {}
local discoveryFlasks = {[1213544] = 233966, [1213546] = 233964, [1213548] = 233965, [1213552] = 233962}
local seasonPotionBases = {
    [215162] = {5, 5, spellID = 435971}, -- Mildly Irradiated Rejuvenation Potion
    [241650] = {2, 4, spellID = 1231583}, -- Major Discolored Healing Potion
}
for _, itemID in ipairs({
    118, 858, 929, 1710, 2455, 2456, 2459, 3384, 3385, 3387, 3823, 3827, 3928, 4596, 4623, 5631, 5633,
    5634, 6048, 6049, 6050, 6051, 6052, 6149, 6372, 9030, 9036, 9144, 9172, 12190, 13442, 13443, 13444,
    13446, 13455, 13456, 13457, 13458, 13459, 13460, 13461, 13462, 18253, 20002, 20008,
}) do classicConsumables[itemID] = POTION end
for _, itemID in ipairs({
    2454, 2457, 2458, 3382, 3383, 3386, 3388, 3389, 3390, 3391, 3825, 3826, 3828, 5996, 5997, 6373, 6662,
    8949, 8951, 9154, 9155, 9179, 9187, 9197, 9206, 9224, 9233, 9264, 10592, 13445, 13447, 13452, 13453,
    13454, 17708, 18294, 20004, 20007, 21546, 210708, 217398, 233967, 233968, 233969, 233977,
}) do classicConsumables[itemID] = ELIXIR end
for _, itemID in ipairs({13506, 13510, 13511, 13512, 13513}) do
    classicConsumables[itemID] = FLASK
end
for _, itemID in pairs(discoveryFlasks) do classicConsumables[itemID] = FLASK end

-- Blizzard's recipe spell IDs distinguish transmutes from smelting, other
-- conversions, and alchemy crafts that happen to yield metal or gems.
local classicTransmutes = {
    [11479] = 3577, [11480] = 6037, [17187] = 12360,
    [17559] = 7078, [17560] = 7076, [17561] = 7080, [17562] = 7082,
    [17563] = 7080, [17564] = 12808, [17565] = 7076, [17566] = 12803,
    [25146] = 7068, -- Turns one Heart of Fire into three Elemental Fires.
}
local classicTransmuteYields = {}
for spellID, itemID in pairs(classicTransmutes) do
    classicTransmuteYields[itemID] = spellID == 25146 and 3 or 1
end
-- Fixed-item recipes from the stock Alchemy transmutation categories in
-- SpellName, SpellEffect and SkillLineAbility. A reverse lookup requires
-- the Alchemy profession because some outputs can also be made elsewhere.
local fixedTransmutesByExpansion = {
    classicTransmutes,
    { -- Outland
        [28566] = 21884, [28567] = 21885, [28568] = 22452, [28569] = 22451,
        [28580] = 21885, [28581] = 22456, [28582] = 21884, [28583] = 22457, [28584] = 22452, [28585] = 21886,
        [29688] = 23571, [32765] = 25867, [32766] = 25868,
    },
    { -- Northrend
        [53771] = 35627, [53773] = 36860, [53774] = 35622, [53775] = 35625, [53776] = 35622,
        [53777] = 35624, [53779] = 35624, [53780] = 35625, [53781] = 35623, [53782] = 35627,
        [53783] = 35623, [53784] = 36860, [57425] = 41266, [57427] = 41334, [60350] = 41163,
        [66658] = 36931, [66659] = 36919, [66660] = 36922, [66662] = 36928, [66663] = 36925, [66664] = 36934,
    },
    { -- Cataclysm
        [80237] = 52303, [80243] = 58480, [80244] = 51950, [80245] = 52190, [80246] = 52191,
        [80247] = 52195, [80248] = 52194, [80250] = 52193, [80251] = 52192,
    },
    { -- Pandaria, including the alternate Living Steel recipe
        [114766] = 76138, [114767] = 76139, [114776] = 76140, [114777] = 76141, [114778] = 76142,
        [114780] = 72104, [114781] = 76132, [114783] = 72095, [114784] = 76131, [130326] = 72104,
    },
}
local fixedTransmutes, firstTransmutedItemExpansion = {}, {}
for expansion, recipes in ipairs(fixedTransmutesByExpansion) do
    for spellID, itemID in pairs(recipes) do
        fixedTransmutes[spellID] = {itemID = itemID, expansion = expansion}
        firstTransmutedItemExpansion[itemID] = firstTransmutedItemExpansion[itemID] or expansion
    end
end

function Legacy.IsTransmutationSpellID(spellID)
    return fixedTransmutes[spellID] ~= nil
end

-- Draenor daily material recipes with an explicit minimum in the spell text.
-- The max-skill recipes have separate spell IDs even when they share an item.
local draenorYields = {
    [156587] = {itemID = 108996, child = 2480, parent = 171}, -- Alchemical Catalyst
    [168042] = {itemID = 108996, fixed = 10},
    [168835] = {itemID = 111556, child = 2535, parent = 197}, -- Hexweave Cloth
    [169669] = {itemID = 111556, fixed = 10},
    [169080] = {itemID = 111366, child = 2501, parent = 202, currentFloor = 4}, -- Gearspring Parts
    [178242] = {itemID = 111366, fixed = 10},
    [169081] = {itemID = 112377, child = 2509, parent = 773, currentFloor = 4}, -- War Paints
    [178240] = {itemID = 112377, fixed = 10},
    [170700] = {itemID = 115524, child = 2519, parent = 755}, -- Taladite Crystal
    [170832] = {itemID = 115524, fixed = 10},
    [171391] = {itemID = 110611, child = 2527, parent = 165}, -- Burnished Leather
    [171713] = {itemID = 110611, fixed = 10},
    [171690] = {itemID = 108257, child = 2472, parent = 164}, -- Truesteel Ingot
    [171718] = {itemID = 108257, fixed = 10},
    [178241] = {itemID = 113588, fixed = 1}, -- Temporal Crystal recipe without the fracture mechanic.
}

local FIRE, WATER, EARTH, AIR = 113261, 113262, 113263, 113264
local draenorSideItems = {
    [108996] = {FIRE, WATER}, -- Alchemy
    [111556] = {WATER, AIR}, -- Tailoring
    [111366] = {FIRE, AIR}, -- Engineering
    [112377] = {WATER, EARTH}, -- Inscription
    [115524] = {EARTH, AIR}, -- Jewelcrafting
    [110611] = {EARTH, WATER}, -- Leatherworking
    [108257] = {FIRE, EARTH}, -- Blacksmithing
    [113588] = {AIR, FIRE}, -- Enchanting
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function number(value)
    return safe(value) and type(value) == "number" and value or nil
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value, second = pcall(method, ...)
    if ok and safe(value) then return value, safe(second) and second or nil end
end

local function isAlchemy(recipe, profession)
    if alchemyProfessions[profession] then return true end
    if not recipe.legacy or type(recipe.professionName) ~= "string" then return false end
    local name = call(C_Spell, "GetSpellName", 2259) or call(_G, "GetSpellInfo", 2259)
    return type(name) == "string" and name ~= "" and recipe.professionName == name
end

local function consumableSubclass(itemID, classID, subclassID)
    if not itemID then return end
    if seasonPotionBases[itemID] then return POTION end
    if classID == nil then
        local instant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
        if type(instant) == "function" then
            local ok, _, _, _, _, _, itemClassID, itemSubclassID = pcall(instant, itemID)
            if ok then classID, subclassID = itemClassID, itemSubclassID end
        end
    end
    local subclass = number(classID) == 0 and number(subclassID)
    if subclass == POTION or subclass == ELIXIR or subclass == FLASK then return subclass end
    return classicConsumables[itemID]
end

Legacy.ConsumableSubclass = consumableSubclass

local function activeSeason(key, fallback)
    local seasonEnum = Enum and Enum.SeasonID
    return call(C_Seasons, "GetActiveSeason") == (seasonEnum and seasonEnum[key] or fallback)
end

local function isOriginalAlchemy(spellID, major)
    if major and major >= 2 and major <= 5 then return true end
    if not major or major < 6 or not spellID then return false end
    local info = call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", spellID)
    local skill = type(info) == "table" and number(info.professionID)
    local parent = type(info) == "table" and number(info.parentProfessionID)
    -- Dedicated skill lines for Classic, Outland, Northrend, Cataclysm and Pandaria.
    return (skill and skill >= 2481 and skill <= 2485) or (parent and parent >= 2481 and parent <= 2485)
end

local function mastery(spellID, active)
    return {source = "mastery", masterySpellID = spellID, masteryActive = active, bonusKnown = active ~= nil,
        bonusPossible = active == true}
end

local function wasDoubledByAlchemyOutputFix(recipe, minimum, maximum, masteryActive, masteryMaximum, knownRange)
    local addon = rawget(_G, "SmartCraftCostClassic")
    if type(addon) ~= "table" or addon.ADDON_NAME ~= "AlchemyOutputFix" or addon.VERSION ~= "2.0"
        or addon._numMadeHooked ~= true or type(recipe.name) ~= "string" then return false end
    local name = recipe.name:lower()
    if not (name:find("potion", 1, true) or name:find("elixir", 1, true) or name:find("flask", 1, true)) then
        return false
    end
    local rawMin = number(recipe.baseOutputMin or recipe.yieldMin or recipe.yield)
    local rawMax = number(recipe.baseOutputMax or recipe.yieldMax) or rawMin
    -- The wrapper uses the minimum when the native maximum is absent.
    local collapsed = knownRange and rawMax == rawMin
    return rawMin == minimum * 2 and (rawMax == maximum * 2 or collapsed)
        or masteryActive == true and rawMin == (minimum + 1) * 2
            and (rawMax == (maximum + 1) * 2 or masteryMaximum and rawMax == masteryMaximum * 2 or collapsed)
end

local function restoreEraAlchemyCount(recipe, itemID, bonus)
    if not recipe.legacy or not classicConsumables[itemID]
        or not wasDoubledByAlchemyOutputFix(recipe, 1, 1) then return bonus end
    bonus = bonus or {source = "legacy-count"}
    bonus.baseOutputMin, bonus.baseOutputMax = 1, 1
    bonus.adjustedLegacyCount = true
    return bonus
end

local function readSeasonOfDiscovery(recipe, spellID, itemID)
    local subclass = consumableSubclass(itemID)
    local transmuteItem = spellID and classicTransmutes[spellID]
    local transmuteBase
    if transmuteItem and (not itemID or transmuteItem == itemID) then
        transmuteBase = classicTransmuteYields[transmuteItem]
    elseif not spellID or (recipe.legacy and not number(recipe.legacySpellID)) then
        -- Distinct Alchemy outputs are sufficient when the legacy window has
        -- only a row index. Gold and truesilver can also be made by Mining.
        transmuteBase = classicTransmuteYields[itemID]
    end
    local questID
    if transmuteBase then
        questID = TRANSMUTATION_QUEST
    elseif subclass == POTION or subclass == ELIXIR or subclass == FLASK then
        questID = MIXOLOGY_QUEST
    else
        return
    end
    local active = call(C_QuestLog, "IsQuestFlaggedCompleted", questID)
    if type(active) ~= "boolean" then active = call(_G, "IsQuestFlaggedCompleted", questID) end
    if type(active) ~= "boolean" then active = nil end
    local result = mastery(nil, active)
    result.masteryQuestID = questID
    local range = seasonPotionBases[itemID]
    local minimum = transmuteBase or range and range[1] or classicConsumables[itemID] and 1
    local maximum = range and range[2] or minimum
    local masteryMaximum = questID == MIXOLOGY_QUEST and subclass == FLASK and 5 or nil
    if minimum and minimum == maximum then result.fixedBase = minimum end
    if minimum and itemID then
        local rawMin = number(recipe.baseOutputMin or recipe.yieldMin or recipe.yield)
        local rawMax = number(recipe.baseOutputMax or recipe.yieldMax) or rawMin
        local knownRange
        if range and recipe.legacy == true and minimum < maximum and range.spellID == spellID
            and number(recipe.legacySpellID) == spellID then
            local version, build = call(_G, "GetBuildInfo")
            knownRange = (FC.enchantingTarget or FC.target) == "era" and version == "1.15.9" and tonumber(build) == 70576
        end
        local doubled = wasDoubledByAlchemyOutputFix(recipe, minimum, maximum, active, masteryMaximum, knownRange)
        local adjusted = rawMin == minimum + 1 and (rawMax == maximum + 1 or rawMax == masteryMaximum)
        if doubled or (active ~= nil and adjusted) then
            result.baseOutputMin, result.baseOutputMax = minimum, maximum
        end
        result.guaranteedMastery = active ~= nil and (doubled or adjusted or rawMin == minimum and rawMax == maximum)
    end
    if active then
        -- July 2024 hotfix guarantees one bonus item on specialization recipes.
        -- A floor preserves native data where the client already shows the perk.
        result.minimum = minimum and minimum + 1 or 2
        if maximum and maximum ~= minimum then result.maximumFloor = maximum + 1 end
        result.possibleOutputMax = masteryMaximum -- Blizzard's December 2024 flask clarification.
    end
    return result
end

local function readAlchemy(recipe, spellID, itemID, major, stockRule)
    if activeSeason("SeasonOfDiscovery", 2) then return readSeasonOfDiscovery(recipe, spellID, itemID) end
    if major == 1 then return restoreEraAlchemyCount(recipe, itemID) end
    if not stockRule and not isOriginalAlchemy(spellID, major) then return end
    local legacySpell = number(recipe.legacySpellID)
    local transmute
    if recipe.legacy and not (legacySpell and legacySpell > 0) and major <= 5 then
        -- Some legacy records carry a row index in place of the missing link.
        local expansion = firstTransmutedItemExpansion[itemID]
        transmute = expansion and major >= expansion
    else
        local rule = fixedTransmutes[spellID]
        if rule then
            if major < rule.expansion or (itemID and itemID ~= rule.itemID) then return end
            transmute = true
        end
    end

    local subclass = (stockRule and stockRule.flask and FLASK)
        or (major >= 5 and itemID == 76092 and POTION) or consumableSubclass(itemID)
    local masteryID
    if transmute then
        masteryID = TRANSMUTATION_MASTER
    elseif subclass == POTION then
        masteryID = POTION_MASTER
    elseif subclass == ELIXIR or subclass == FLASK then
        masteryID = ELIXIR_MASTER
    end
    if masteryID then return mastery(masteryID, FC.CraftOutput.KnowsSpell(masteryID)) end
end

local function classicPatchAtLeast(minimumMinor, minimumPatch)
    local version = call(_G, "GetBuildInfo")
    if type(version) ~= "string" then return end
    local minor, patch = version:match("^1%.(%d+)%.(%d+)")
    minor, patch = tonumber(minor), tonumber(patch)
    return minor and (minor > minimumMinor or minor == minimumMinor and patch >= minimumPatch)
end

local function seasonalCooldown(recipe, spellID, itemID)
    local rule = seasonalCooldowns[spellID]
    if not rule and recipe.legacy and not number(recipe.legacySpellID) then rule = seasonalCooldownByItem[itemID] end
    return rule
end

local function readSeasonOfMastery(recipe, profession, spellID, itemID)
    local laterPatch = classicPatchAtLeast(14, 3)
    if not laterPatch then
        local version, build = call(_G, "GetBuildInfo")
        build = tonumber(build)
        if version ~= "1.14.2" or not build or build < 42214 then return end
    end
    local rule = seasonalCooldown(recipe, spellID, itemID)
    local alchemy = isAlchemy(recipe, profession)
    local skillLine
    if rule then
        if not laterPatch or itemID and rule.itemID ~= itemID or rule.professionID ~= profession
            and not (rule.professionID == ALCHEMY and alchemy) then return end
        skillLine = rule.professionID
    elseif alchemy and consumableSubclass(itemID) then
        skillLine = ALCHEMY
    end
    if not skillLine then return end

    local rank = number(call(FC.Clients, "GetClassicProfessionRank", skillLine))
    local level = not laterPatch and number(call(_G, "UnitLevel", "player"))
    return {source = "season-skill", requiredSkill = 300, requiredLevel = not laterPatch and 60 or nil,
        bonusKnown = rank ~= nil and (laterPatch or level ~= nil or rank < 300),
        bonusPossible = rank and rank >= 300 and (laterPatch or level and level >= 60) or nil}
end

local function readDiscoveryCooldown(recipe, profession, spellID, itemID)
    local rule = seasonalCooldown(recipe, spellID, itemID)
    if not rule or rule.professionID == ALCHEMY or rule.professionID ~= profession
        or itemID and rule.itemID ~= itemID or not classicPatchAtLeast(15, 3) then return end
    -- Live reports establish extra output on this season. The profession rank
    -- that enables it and its guaranteed range are not established.
    return {source = "season-observed", bonusKnown = false, bonusPossible = true}
end

local function readDiscoveryEngineering(recipe, spellID, itemID)
    if (FC.enchantingTarget or FC.target) ~= "era" then return end
    local rule = discoveryEngineering[spellID]
    -- On the audited Era build these items each have one creation spell.
    if not spellID and recipe.legacy then rule = discoveryEngineeringByItem[itemID] end
    if not rule or rule[1] ~= itemID then return end
    local declared = number(recipe.professionId)
    if declared and declared ~= 202
        and (not recipe.legacy or call(FC.Clients, "ProfessionSkillLineID", declared, recipe.professionName) ~= 202) then
        return
    end
    local version, build = call(_G, "GetBuildInfo")
    if version == "1.15.9" and tonumber(build) == 70576 then
        return {source = "recipe-rank", minimum = rule[2], maximumFloor = rule[3]}
    end
end

local function readDraenorMaterial(spellID, itemID, major)
    local rule = spellID and draenorYields[spellID]
    if not rule or rule.itemID ~= itemID or not major or major < 6 then return end
    local sideItems = draenorSideItems[itemID]
    if rule.fixed then return {source = "skill", minimum = rule.fixed, sideOutputItemIDs = sideItems} end

    local minimum = major == 6 and 8 or rule.currentFloor or 8
    if major == 6 then
        local version = call(_G, "GetBuildInfo")
        local minor = type(version) == "string" and tonumber(version:match("^6%.(%d+)%."))
        if not minor then return end
        if minor < 2 then minimum = 4 end
    end
    return {source = "skill", minimum = minimum, bonusPossible = true, sideOutputItemIDs = sideItems}
end

function Legacy.ReadDraenorSkill(spellID, itemID)
    if not (number(spellID) and number(itemID)) or FC.target == "forever" or FC.enchantingTarget == "forever" then return end
    local rule = draenorYields[spellID]
    if not rule or rule.itemID ~= itemID or not rule.child then return end
    local version = call(_G, "GetBuildInfo")
    local major = type(version) == "string" and tonumber(version:match("^(%d+)%."))
    if not major or major < 6 then return end
    local rank, maximum = FC.CraftOutput.ReadChildProfessionRank(spellID, rule.child, rule.parent)
    return {skillLineID = rule.child, kind = "draenorMaterial", rank = rank, maxRank = maximum}
end

local classicSpecialBuilds = {
    ["3.4.3"] = {[54261] = true},
    ["3.4.5"] = {[63697] = true},
    ["4.4.2"] = {[60895] = true},
    ["5.5.4"] = {[70631] = true, [71060] = true, [71089] = true},
}
local retailSpecialBuilds = {
    ["12.1.5"] = {[70961] = true},
    ["12.1.7"] = {[71138] = true},
}

-- Item-creation quantities in the stock recipes. Forever shares fixed
-- ammunition and poison batches, and has two additional ammunition recipes.
local stockQuantities = {
    -- The base cast produces one cloth. The known specialization can add a second.
    [26751] = {profession = TAILORING, item = 21845, min = 1, first = 2, last = 3}, -- Primal Mooncloth
    [31373] = {profession = TAILORING, item = 24271, min = 1, first = 2, last = 3, spellclothEncounter = true},
    [36686] = {profession = TAILORING, item = 24272, min = 1, first = 2, last = 3}, -- Shadowcloth
    [56001] = {profession = TAILORING, item = 41594, min = 1, first = 3, last = 3}, -- Moonshroud
    [56002] = {profession = TAILORING, item = 41593, min = 1, first = 3, last = 3}, -- Ebonweave
    [56003] = {profession = TAILORING, item = 41595, min = 1, first = 3, last = 3}, -- Spellweave
    -- Older clients use different batch sizes for these otherwise identical formulas.
    [2543] = {profession = COOKING, item = 733, min = 2, wrathMin = 5, first = 3, retailChild = 2548}, -- Westfall Stew
    [2549] = {profession = COOKING, item = 1017, min = 3, first = 1, retailChild = 2548, forever = true}, -- Seasoned Wolf Kabob
    [3371] = {profession = COOKING, item = 3220, min = 2, first = 1, retailChild = 2548, forever = true}, -- Blood Sausage
    [6414] = {profession = COOKING, item = 5474, min = 2, first = 1, retailChild = 2548, forever = true}, -- Roasted Kodo Meat
    [6415] = {profession = COOKING, item = 5476, min = 2, first = 1, retailChild = 2548, forever = true}, -- Fillet of Frenzy
    [6416] = {profession = COOKING, item = 5477, min = 2, first = 1, retailChild = 2548, forever = true}, -- Strider Stew
    [6417] = {profession = COOKING, item = 5478, min = 2, first = 1, retailChild = 2548, forever = true}, -- Dig Rat Stew
    [6418] = {profession = COOKING, item = 5479, min = 2, first = 1, retailChild = 2548, forever = true}, -- Crispy Lizard Tail
    [6419] = {profession = COOKING, item = 5480, min = 2, first = 1, retailChild = 2548, forever = true}, -- Lean Venison
    [13028] = {profession = COOKING, item = 10841, min = 4, first = 1, retailChild = 2548, forever = true}, -- Goldthorn Tea
    [15861] = {profession = COOKING, item = 12212, min = 2, first = 1, retailChild = 2548, forever = true}, -- Jungle Stew
    [15910] = {profession = COOKING, item = 12215, min = 2, first = 1, retailChild = 2548, forever = true}, -- Heavy Kodo Stew
    [20626] = {profession = COOKING, item = 16766, min = 2, first = 1, retailChild = 2548, forever = true}, -- Undermine Clam Chowder
    [25659] = {profession = COOKING, item = 21023, min = 5, first = 1, retailChild = 2548, forever = true}, -- Dirge's Kickin' Chimaerok Chops
    [42302] = {profession = COOKING, item = 33052, min = 6, first = 2, retailChild = 2547}, -- Fisherman's Feast
    [42305] = {profession = COOKING, item = 33053, min = 2, first = 2, retailChild = 2547}, -- Hot Buttered Trout
    [45022] = {profession = COOKING, item = 34411, min = 2, first = 2, retailChild = 2548}, -- Hot Apple Cider
    [45695] = {profession = COOKING, item = 34832, min = 5, first = 2, retailChild = 2548}, -- Captain Rumsey's Lager
    [53056] = {profession = COOKING, item = 39520, min = 5, first = 3, retailChild = 2546}, -- Kungaloosh
    [57435] = {profession = COOKING, item = 43004, min = 4, first = 3, retailChild = 2546}, -- Critter Bites
    [58512] = {profession = COOKING, item = 43490, min = 5, first = 3, retailChild = 2546}, -- Tasty Cupcake
    [58521] = {profession = COOKING, item = 43488, min = 5, first = 3, retailChild = 2546}, -- Last Week's Mammoth
    [58523] = {profession = COOKING, item = 43491, min = 5, first = 3, retailChild = 2546}, -- Bad Clams
    [58525] = {profession = COOKING, item = 43492, min = 5, first = 3, retailChild = 2546}, -- Haunted Herring
    [88015] = {profession = COOKING, item = 62790, min = 4, first = 4, retailChild = 2545}, -- Darkbrew Lager
    [88044] = {profession = COOKING, item = 62672, min = 5, first = 4, retailChild = 2545}, -- South Island Iced Tea
    [105190] = {profession = COOKING, item = 74919, min = 10, retailMin = 5, first = 5, retailChild = 2544}, -- Pandaren Banquet
    [105194] = {profession = COOKING, item = 75016, min = 10, retailMin = 5, first = 5, retailChild = 2544}, -- Great Pandaren Banquet
    [125120] = {profession = COOKING, item = 86073, min = 10, retailMin = 5, first = 5, retailChild = 2544}, -- Spicy Salmon
    [125123] = {profession = COOKING, item = 86074, min = 10, retailMin = 5, first = 5, retailChild = 2544}, -- Spicy Vegetable Chips
    [145038] = {profession = COOKING, item = 101630, min = 5, first = 5, retailChild = 2544}, -- Noodle Cart Kit
    [145061] = {profession = COOKING, item = 101661, min = 5, first = 5, retailChild = 2544}, -- Deluxe Noodle Cart Kit
    [145062] = {profession = COOKING, item = 101662, min = 5, first = 5, retailChild = 2544}, -- Pandaren Treasure Noodle Cart Kit
    [145167] = {profession = COOKING, item = 101727, min = 5, first = 5, retailChild = 2544}, -- Grand Noodle Cart Kit
    [145170] = {profession = COOKING, item = 101729, min = 5, first = 5, retailChild = 2544}, -- Grand Deluxe Noodle Cart Kit
    [145197] = {profession = COOKING, item = 101740, min = 5, first = 5, retailChild = 2544}, -- Grand Pandaren Treasure Noodle Cart Kit
    [1225758] = {profession = COOKING, item = 238637, min = 2, first = 1, discovery = true, forever = true}, -- Prowler Steak
    [1225759] = {profession = COOKING, item = 238638, min = 2, first = 1, discovery = true, forever = true}, -- Filet o' Flank
    [1225760] = {profession = COOKING, item = 238639, min = 2, first = 1, discovery = true, forever = true}, -- Sunrise Omelette
    [3919] = {profession = 202, item = 4358, min = 2, first = 1, last = 3, forever = true}, -- Rough Dynamite
    [3923] = {profession = 202, item = 4360, min = 2, first = 1, last = 3, forever = true}, -- Rough Copper Bomb
    [3973] = {profession = 202, item = 4404, min = 5, first = 1, last = 3, forever = true}, -- Silver Contact
    [23096] = {profession = 202, item = 18645, min = 2, first = 3, retailChild = 2506}, -- Alarm-O-Bot
    [26443] = {profession = 202, item = 21570, min = 2, first = 3, retailChild = 2506}, -- Firework Cluster Launcher
    [30551] = {profession = 202, item = 33092, min = 20, first = 2, retailChild = 2505}, -- Healing Potion Injector
    [30552] = {profession = 202, item = 33093, min = 20, first = 2, retailChild = 2505}, -- Mana Potion Injector
    [30568] = {profession = 202, item = 23841, min = 3, first = 2, retailChild = 2505}, -- Gnomish Flame Turret
    [39895] = {profession = 202, item = 7191, min = 5, first = 3, retailChild = 2506}, -- Fused Wiring
    [56476] = {profession = 202, item = 37567, min = 8, first = 3, retailChild = 2504}, -- Healing Injector Kit
    [56477] = {profession = 202, item = 42546, min = 8, first = 3, retailChild = 2504}, -- Mana Injector Kit
    [84430] = {profession = 202, item = 68049, min = 2, first = 4, retailChild = 2503}, -- Heat-Treated Spinning Lure
    -- Exact item-creation effects for Smelting, Blacksmithing and Leatherworking.
    [2659] = {profession = 186, item = 2841, min = 2, first = 1, retailChild = 2572, forever = true}, -- Smelt Bronze
    [35750] = {profession = 186, item = 22573, min = 10, first = 2, retailChild = 2571}, -- Earth Shatter
    [35751] = {profession = 186, item = 22574, min = 10, first = 2, retailChild = 2571}, -- Fire Sunder
    [8768] = {profession = 164, item = 7071, min = 2, first = 1, retailChild = 2477, forever = true}, -- Iron Buckle
    [19666] = {profession = 164, item = 15869, min = 2, first = 1, retailChild = 2477, forever = true}, -- Silver Skeleton Key
    [19667] = {profession = 164, item = 15870, min = 2, first = 1, retailChild = 2477, forever = true}, -- Golden Skeleton Key
    [19668] = {profession = 164, item = 15871, min = 2, first = 1, retailChild = 2477, forever = true}, -- Truesilver Skeleton Key
    [19669] = {profession = 164, item = 15872, min = 2, first = 1, retailChild = 2477, forever = true}, -- Arcanite Skeleton Key
    [59405] = {profession = 164, item = 43854, min = 10, first = 3, retailChild = 2475}, -- Cobalt Skeleton Key
    [59406] = {profession = 164, item = 43853, min = 20, first = 3, retailChild = 2475}, -- Titanium Skeleton Key
    [76438] = {profession = 164, item = 55053, min = 2, first = 4, retailChild = 2474}, -- Obsidium Skeleton Key
    [146613] = {profession = LEATHERWORKING, item = 102351, min = 20, first = 5, retailChild = 2528}, -- Drums of Rage
    -- Retail moved these two First Aid recipes to Classic Alchemy.
    [7934] = {profession = 129, item = 6452, min = 3, first = 1, retailParent = ALCHEMY, retailChild = 2485, forever = true},
    [7935] = {profession = 129, item = 6453, min = 3, first = 1, retailParent = ALCHEMY, retailChild = 2485, forever = true},
    [1259341] = {profession = 129, item = 255715, min = 3, forever = true}, -- Potent Anti-Venom
    [1259342] = {profession = 129, item = 255716, min = 3, forever = true}, -- Simple Poultice
    [1259343] = {profession = 129, item = 255717, min = 3, forever = true}, -- Clever Poultice
    [1259344] = {profession = 129, item = 255718, min = 3, forever = true}, -- Superior Poultice
    [1259345] = {profession = 129, item = 255719, min = 3, forever = true}, -- Powerful Poultice
    -- Ammunition and Rogue poison reagents.
    [3920] = {profession = 202, item = 8067, min = 200, first = 1, last = 3, forever = true}, -- Light Shot
    [3930] = {profession = 202, item = 8068, min = 200, first = 1, last = 3, forever = true}, -- Heavy Shot
    [3947] = {profession = 202, item = 8069, min = 200, first = 1, last = 3, forever = true}, -- Solid Shot
    [6510] = {profession = 40, item = 5530, min = 3, first = 1, last = 1, forever = true}, -- Blinding Powder
    [12596] = {profession = 202, item = 10512, min = 200, first = 1, last = 3, forever = true}, -- Hi-Impact Mithril Slugs
    [12621] = {profession = 202, item = 10513, min = 200, first = 1, last = 3, forever = true}, -- Mithril Gyro-Shot
    [12719] = {profession = 202, item = 10579, min = 100, first = 1, last = 2, forever = true}, -- Explosive Arrow
    [19800] = {profession = 202, item = 15997, min = 200, first = 1, last = 3, forever = true}, -- Thorium Shells
    [30346] = {profession = 202, item = 23772, min = 200, first = 2, last = 3}, -- Fel Iron Shells
    [56474] = {profession = 202, item = 41164, min = 1000, first = 3, last = 3}, -- Mammoth Cutters
    [56475] = {profession = 202, item = 41165, min = 1000, first = 3, last = 3}, -- Saronite Razorheads
    [72952] = {profession = 202, item = 52020, min = 1000, first = 3, last = 3}, -- Shatter Rounds
    [72953] = {profession = 202, item = 52021, min = 1000, first = 3, last = 3}, -- Iceblade Arrow
    [1293849] = {profession = 202, item = 274387, min = 200, forever = true}, -- Swiftfeather Arrow
    [1293850] = {profession = 202, item = 274388, min = 200, forever = true}, -- Swiftstrike Shot
    -- Fixed transmutation batches. Mastery can add separately to these quantities.
    [25146] = {profession = ALCHEMY, item = 7068, min = 3, first = 1, retailChild = 2485, forever = true},
    [80237] = {profession = ALCHEMY, item = 52303, min = 2, first = 4, retailChild = 2482},
    [80244] = {profession = ALCHEMY, item = 51950, min = 3, first = 4, retailChild = 2482},
    -- The Wrath flask change applies to these exact recipes. Chromatic
    -- Wonder keeps one until Cataclysm and both chromatic flasks exit in MoP.
    [17634] = {profession = ALCHEMY, item = 13506, min = 2, first = 3, singleFrom = 1, flask = true, retailChild = 2485}, -- Petrification
    [17635] = {profession = ALCHEMY, item = 13510, min = 2, first = 3, singleFrom = 1, flask = true, retailChild = 2485}, -- Titans
    [17636] = {profession = ALCHEMY, item = 13511, min = 2, first = 3, singleFrom = 1, flask = true, retailChild = 2485}, -- Distilled Wisdom
    [17637] = {profession = ALCHEMY, item = 13512, min = 2, first = 3, singleFrom = 1, flask = true, retailChild = 2485}, -- Supreme Power
    [17638] = {profession = ALCHEMY, item = 13513, min = 2, first = 3, singleFrom = 1, last = 4, flask = true}, -- Chromatic Resistance
    [28587] = {profession = ALCHEMY, item = 22851, min = 2, first = 3, singleFrom = 2, flask = true, retailChild = 2484}, -- Fortification
    [28588] = {profession = ALCHEMY, item = 22853, min = 2, first = 3, singleFrom = 2, flask = true, retailChild = 2484}, -- Mighty Restoration
    [28589] = {profession = ALCHEMY, item = 22854, min = 2, first = 3, singleFrom = 2, flask = true, retailChild = 2484}, -- Relentless Assault
    [28590] = {profession = ALCHEMY, item = 22861, min = 2, first = 3, singleFrom = 2, flask = true, retailChild = 2484}, -- Blinding Light
    [28591] = {profession = ALCHEMY, item = 22866, min = 2, first = 3, singleFrom = 2, flask = true, retailChild = 2484}, -- Pure Death
    [42736] = {profession = ALCHEMY, item = 33208, min = 2, first = 4, singleFrom = 2, last = 4, flask = true}, -- Chromatic Wonder
    [53901] = {profession = ALCHEMY, item = 46376, min = 2, first = 3, flask = true, retailChild = 2483}, -- Frost Wyrm
    [53902] = {profession = ALCHEMY, item = 46379, min = 2, first = 3, flask = true, retailChild = 2483}, -- Stoneblood
    [53903] = {profession = ALCHEMY, item = 46377, min = 2, first = 3, flask = true, retailChild = 2483}, -- Endless Rage
    [54213] = {profession = ALCHEMY, item = 46378, min = 2, first = 3, flask = true, retailChild = 2483}, -- Pure Mojo
    -- Coarse Dynamite becomes fixed in Cataclysm. Forever retains the original roll.
    [3931] = {profession = 202, item = 4365, min = 1, max = 3, first = 1, last = 3, forever = true}, -- Coarse Dynamite
    [3937] = {profession = 202, item = 4370, min = 2, max = 4, first = 1, retailChild = 2506, forever = true}, -- Large Copper Bomb
    [3941] = {profession = 202, item = 4374, min = 1, max = 3, first = 1, retailChild = 2506, forever = true}, -- Small Bronze Bomb
    [3946] = {profession = 202, item = 4378, min = 1, max = 5, first = 1, retailChild = 2506, forever = true}, -- Heavy Dynamite
    [3950] = {profession = 202, item = 4380, min = 2, max = 4, first = 1, retailChild = 2506, forever = true}, -- Big Bronze Bomb
    [3962] = {profession = 202, item = 4390, min = 2, max = 4, first = 1, retailChild = 2506, forever = true}, -- Iron Grenade
    [8339] = {profession = 202, item = 6714, min = 1, max = 3, first = 1, retailChild = 2506, forever = true}, -- EZ-Thro Dynamite
    [53812] = {profession = ALCHEMY, item = 40195, min = 1, max = 2, first = 3}, -- Pygmy Oil
    [56349] = {profession = 202, item = 39681, min = 1, max = 3, first = 3, retailChild = 2504}, -- Handful of Cobalt Bolts
    [80269] = {profession = ALCHEMY, item = 58489, min = 1, max = 2, first = 4, retailChild = 2482}, -- Potion of Illusion
    [80486] = {profession = ALCHEMY, item = 56850, min = 1, max = 2, first = 4, retailChild = 2482}, -- Deepstone Oil
    [84403] = {profession = 202, item = 60224, min = 2, max = 4, first = 4, retailChild = 2503}, -- Handful of Obsidium Bolts
    [94748] = {profession = 202, item = 67749, min = 2, max = 3, first = 4, retailChild = 2503}, -- Electrified Ether
    [124231] = {profession = COOKING, item = 81410, min = 2, max = 3, retailMax = 2, first = 5, retailChild = 2544}, -- Green Curry Fish
    [24266] = {profession = ALCHEMY, item = 19931, min = 3, first = 1, classicLast = 3, retailChild = 2485, forever = true}, -- Gurubashi Mojo Madness
    [28571] = {profession = ALCHEMY, item = 22841, min = 5, first = 2, retailChild = 2484}, -- Major Fire Protection Potion
    [28572] = {profession = ALCHEMY, item = 22842, min = 5, first = 2, retailChild = 2484}, -- Major Frost Protection Potion
    [28573] = {profession = ALCHEMY, item = 22844, min = 5, first = 2, retailChild = 2484}, -- Major Nature Protection Potion
    [28575] = {profession = ALCHEMY, item = 22845, min = 5, first = 2, retailChild = 2484}, -- Major Arcane Protection Potion
    [28576] = {profession = ALCHEMY, item = 22846, min = 5, first = 2, retailChild = 2484}, -- Major Shadow Protection Potion
    [28577] = {profession = ALCHEMY, item = 22847, min = 5, first = 2, retailChild = 2484}, -- Major Holy Protection Potion
    [31460] = {profession = TAILORING, item = 24268, min = 2, first = 2, retailChild = 2539}, -- Netherweave Net
    [55898] = {profession = TAILORING, item = 41509, min = 5, first = 3, retailChild = 2538}, -- Frostweave Net
    [75247] = {profession = TAILORING, item = 54442, min = 3, first = 4, retailChild = 2537}, -- Embersilk Net
    [80479] = {profession = ALCHEMY, item = 58142, min = 2, first = 4, retailChild = 2482}, -- Deathblood Venom
    [114761] = {profession = ALCHEMY, item = 87872, min = 2, first = 5, retailChild = 2481}, -- Desecrated Oil
    [114775] = {profession = ALCHEMY, item = 76098, min = 2, first = 5, retailChild = 2481}, -- Master Mana Potion
    [435971] = {profession = ALCHEMY, item = 215162, min = 5, forever = true}, -- Mildly Irradiated Rejuvenation Potion
    [1245320] = {profession = 333, item = 247786, min = 3, forever = true}, -- Dust to Motes
    [1249637] = {profession = 186, item = 249726, min = 1, forever = true, foreverBuild = 71139,
        explicitSpell = true, foreverLearned = true}, -- Smelt Azerothium
    [1306126] = {profession = 186, item = 251291, min = 1, forever = true, foreverBuild = 71139,
        explicitSpell = true, foreverLearned = true}, -- Smelt Heavy Thorium
    -- The class tradeskill's cast creates one bundle. The teaching spell and
    -- the contents of the resulting item have separate effects.
    [1302508] = {profession = 3012, item = 277651, min = 1, forever = true, foreverBuild = 71139,
        explicitSpell = true}, -- Study
    -- This client ships the four-unit effect with a deprecated reagent.
    -- Only a current learned recipe can use its quantity fallback.
    [30021] = {profession = 129, item = 23684, min = 4, forever = true, foreverBuild = 71139,
        explicitSpell = true, foreverLearned = true}, -- Crystal Infused Bandage
}

-- Each Pandaria Cooking Way has one top-tier dish and two banquet recipes.
-- The Ways belong to Cooking on Classic and to Pandaria Cooking on Retail.
for child, outputs in pairs({
    [975] = {[104300] = 74646, [125141] = 87226, [125142] = 87228}, -- Grill
    [976] = {[104303] = 74648, [125594] = 87230, [125595] = 87232}, -- Wok
    [977] = {[104306] = 74650, [125596] = 87234, [125597] = 87236}, -- Pot
    [978] = {[104309] = 74653, [125598] = 87238, [125599] = 87240}, -- Steamer
    [979] = {[104312] = 74656, [125600] = 87242, [125601] = 87244}, -- Oven
    [980] = {[124054] = 75038, [125602] = 87246, [125603] = 87248}, -- Brew
}) do
    for spellID, itemID in pairs(outputs) do
        stockQuantities[spellID] = {profession = COOKING, item = itemID, min = 10, retailMin = 5, first = 5,
            classicChild = child, retailChild = child, retailTier = 2544}
    end
end

-- Shipped Inscription batches for old stat scrolls and vellum. Retail
-- classifies older spells by child book; Cataclysm retired the tiered vellums.
for _, batch in ipairs({
    {min = 2, first = 3, retailChild = 2514, outputs = {
        [50600] = 10308, [50601] = 27499, [50606] = 4424, [50607] = 10306, [50608] = 27501,
        [50609] = 33460, [50614] = 4422, [50616] = 10307, [50617] = 27502, [50618] = 33461,
        [52739] = 38682, [58478] = 10309, [58480] = 27498, [58487] = 10310, [58488] = 27503,
    }},
    {min = 5, first = 3, retailChild = 2514, outputs = {
        [50599] = 4419, [58476] = 4425, [58486] = 4426,
    }},
    {min = 2, first = 3, retailChild = 2513, outputs = {
        [50602] = 33458, [58481] = 33457, [58489] = 33462,
    }},
    {min = 2, first = 3, retailChild = 2512, outputs = {
        [50603] = 37091, [50604] = 37092, [50610] = 37097, [50611] = 37098, [50619] = 37093,
        [50620] = 37094, [58482] = 43463, [58483] = 43464, [58490] = 43465, [58491] = 43466,
    }},
    {min = 2, first = 3, last = 3, outputs = {
        [52840] = 39349, [59488] = 39350, [59499] = 37602, [59500] = 43145, [59501] = 43146,
    }},
    {min = 5, first = 3, retailChild = 2512, outputs = {[69385] = 49632}}, -- Runescroll of Fortitude
    {min = 5, first = 4, retailChild = 2511, outputs = {
        [85785] = 62251, [89368] = 63305, [89369] = 63304, [89370] = 63303,
        [89371] = 63307, [89372] = 63306, [89373] = 63308,
    }},
    {min = 3, first = 4, last = 5, outputs = {[92027] = 63388}}, -- Dust of Disappearance
    {min = 5, first = 5, retailChild = 2510, outputs = {[112045] = 79257}}, -- Runescroll of Fortitude III
}) do
    for spellID, itemID in pairs(batch.outputs) do
        stockQuantities[spellID] = {profession = INSCRIPTION, item = itemID, min = batch.min, first = batch.first,
            last = batch.last, retailChild = batch.retailChild}
    end
end

-- Direct Engineering item creation effects, grouped by the profession book
-- that offers the recipe.
for _, batch in ipairs({
    {first = 1, retailChild = 2506, forever = true, outputs = {
        [3967] = {4394, 2}, [9271] = {6533, 3}, [12584] = {10558, 3},
        [12586] = {10507, 2}, [12603] = {10514, 3}, [12619] = {10562, 4},
        [12754] = {10586, 2}, [19790] = {15993, 3}, [19799] = {16005, 3},
        [19831] = {16040, 3}, [23066] = {9318, 3}, [23067] = {9312, 3},
        [23068] = {9313, 3}, [23070] = {18641, 2}, [23507] = {19026, 4},
    }},
    {first = 2, retailChild = 2505, outputs = {
        [30303] = {23781, 4}, [30310] = {23736, 4}, [30311] = {23737, 3},
        [30341] = {23768, 3}, [30344] = {23771, 3}, [30547] = {23819, 2},
        [30558] = {23826, 3}, [30560] = {23827, 2}, [32814] = {25886, 3},
        [39971] = {32423, 10}, [39973] = {32413, 5}, [44391] = {34113, 5},
    }},
    {first = 3, retailChild = 2504, outputs = {
        [53281] = {39690, 2}, [55252] = {40769, 5}, [56460] = {40771, 3},
        [56463] = {40536, 5}, [56514] = {42641, 5},
    }},
    {first = 4, retailChild = 2503, outputs = {[95707] = {63396, 3}}}, -- Big Daddy
    {first = 5, retailChild = 2502, outputs = {
        [127113] = {77467, 2}, [127114] = {77468, 2}, [127127] = {77589, 3},
        [128260] = {88493, 5}, [128261] = {88491, 5}, [128262] = {87764, 5},
        [131256] = {89893, 5}, [131258] = {89888, 5}, [131563] = {90146, 2},
    }},
    {forever = true, outputs = {
        [1317270] = {284869, 3}, -- Unsanctified Grenade
        [1319154] = {21560, 5}, [1319155] = {21561, 5}, [1319156] = {21562, 5}, -- Small rockets
        [1319157] = {21591, 5}, [1319158] = {21593, 5}, [1319159] = {21595, 5}, -- Large rockets
        [1319160] = {21575, 5}, [1319161] = {21577, 5}, [1319162] = {21578, 5}, -- Rocket clusters
        [1319163] = {21717, 5}, [1319164] = {21719, 5}, [1319165] = {21720, 5}, -- Large rocket clusters
    }},
}) do
    for spellID, result in pairs(batch.outputs) do
        stockQuantities[spellID] = {profession = 202, item = result[1], min = result[2],
            first = batch.first, retailChild = batch.retailChild, forever = batch.forever}
    end
end

for spellID, itemID in pairs({
    [26416] = 21558, [26417] = 21559, [26418] = 21557, -- Small rockets
    [26420] = 21589, [26421] = 21590, [26422] = 21592, -- Large rockets
    [26423] = 21571, [26424] = 21574, [26425] = 21576, -- Rocket clusters
    [26426] = 21714, [26427] = 21716, [26428] = 21718, -- Large rocket clusters
}) do
    stockQuantities[spellID] = {profession = 202, item = itemID, min = 3, first = 1, retailChild = 2506,
        forever = true, foreverMin = 5}
end

stockQuantities[1213573] = {profession = 202, item = 233984, min = 5, first = 1, discovery = true, forever = true}
stockQuantities[1213578] = {profession = 202, item = 233986, min = 3, first = 1, discovery = true, forever = true}

-- Forever 1.60.1.71139 First Aid (2942) has one direct item creation effect for each of these.
for spellID, itemID in pairs({
    [3275] = 1251, -- Linen Bandage
    [3276] = 2581, -- Heavy Linen Bandage
    [3277] = 3530, -- Wool Bandage
    [3278] = 3531, -- Heavy Wool Bandage
    [7928] = 6450, -- Silk Bandage
    [7929] = 6451, -- Heavy Silk Bandage
    [10840] = 8544, -- Mageweave Bandage
    [10841] = 8545, -- Heavy Mageweave Bandage
    [18629] = 14529, -- Runecloth Bandage
    [18630] = 14530, -- Heavy Runecloth Bandage
    [470349] = 232433, -- Dense Runecloth Bandage
    [1244431] = 118, -- Minor Healing Potion
    [1244432] = 858, -- Lesser Healing Potion
    [1244433] = 929, -- Healing Potion
    [1244434] = 1710, -- Greater Healing Potion
    [1244435] = 3928, -- Superior Healing Potion
    [1244436] = 13446, -- Major Healing Potion
    [1259347] = 255720, -- Woolen Tourniquet
    [1259348] = 255721, -- Leather Tourniquet
    [1259349] = 255722, -- Surgical Tourniquet
    [1230117] = 279968, -- First Aid Kit
    [1262996] = 279940, -- Toxin Study
    [1263001] = 279951, -- Plague Doctor's Laboratory
}) do
    stockQuantities[spellID] = {profession = 129, item = itemID, min = 1, forever = true, foreverBuild = 71139,
        explicitSpell = true, foreverLearned = true}
end

-- These original Rogue poison recipes each make one item on the audited
-- Era, TBC Anniversary and Forever builds.
local originalPoisons = {
    [2835] = 2892, [2837] = 2893, [11357] = 8984, [11358] = 8985, [25347] = 20844, -- Deadly Poison
    [3420] = 3775, [3421] = 3776, -- Crippling Poison
    [5763] = 5237, [8694] = 6951, [11400] = 9186, -- Mind-numbing Poison
    [8681] = 6947, [8687] = 6949, [8691] = 6950, [11341] = 8926, [11342] = 8927, [11343] = 8928, -- Instant Poison
    [13220] = 10918, [13228] = 10920, [13229] = 10921, [13230] = 10922, -- Wound Poison
}
for spellID, itemID in pairs(originalPoisons) do
    stockQuantities[spellID] = {profession = 40, item = itemID, min = 1, forever = true, foreverBuild = 71139,
        explicitSpell = true, foreverLearned = true}
end

local discoveryPoisons = {
    [439500] = 217345, [439503] = 217347, [439505] = 217346, -- Sebacious, Atrophic, Numbing
    [458822] = 226374, [1214168] = 234444, -- Occult I and II
}

local anniversaryPoisons = {
    [26786] = 21835, [26892] = 21927, [26969] = 22053, [27282] = 22054, [27283] = 22055,
}

-- Forever 1.60.1.71139 creates one camp item for each of these recipes.
-- The separate item use places a feature and may have its own effects.
local foreverCampStock = {
    [ALCHEMY] = {[1230564] = 279956, [1263005] = 279970, [1263078] = 279990},
    [164] = {[1230171] = 279944, [1263041] = 279988, [1263073] = 279955},
    [LEATHERWORKING] = {[1229432] = 279978, [1263031] = 279941, [1263079] = 279945},
    [182] = {[1229705] = 279962, [1262980] = 279964, [1263070] = 279947},
    [186] = {[1230161] = 279960, [1262975] = 279948, [1263071] = 279952},
    [TAILORING] = {[1229504] = 279972, [1263032] = 279943, [1263080] = 279959, [1263425] = 279973},
    [202] = {[1230656] = 279950, [1263034] = 279949, [1263083] = 279989},
    [333] = {[1230643] = 279976, [1263056] = 279985, [1263082] = 279987},
    [356] = {[1229745] = 279967, [1262990] = 279965, [1262998] = 279966},
    [393] = {[1229517] = 279979, [1262982] = 279938, [1262985] = 279969},
}
for profession, recipes in pairs(foreverCampStock) do
    for spellID, itemID in pairs(recipes) do
        stockQuantities[spellID] = {profession = profession, item = itemID, min = 1, forever = true,
            foreverBuild = 71139, explicitSpell = true, foreverLearned = true}
    end
end

-- These seasonal formulas create inventory items. The two Nightmare
-- flasks are reusable and the Mojo is a reagent. None is a standard flask.
local discoveryCraftedItems = {
    [446226] = {profession = ALCHEMY, item = 221024, discoveryCraftKind = "nightmare-flask", useSpellID = 446228},
    [448085] = {profession = ALCHEMY, item = 222952, discoveryCraftKind = "nightmare-flask", useSpellID = 448084},
    [446851] = {profession = ALCHEMY, item = 221313, discoveryCraftKind = "reagent"},
    [439156] = {profession = 333, item = 217308, discoveryCraftKind = "sigil", useSpellID = 439155},
    [446243] = {profession = 333, item = 221028, discoveryCraftKind = "sigil", useSpellID = 446240},
    [463866] = {profession = 333, item = 228978, discoveryCraftKind = "sigil", useSpellID = 463864, groupUse = true},
}
for spellID, rule in pairs(discoveryCraftedItems) do
    rule.min, rule.first, rule.explicitSpell, rule.discovery = 1, 1, true, true
    stockQuantities[spellID] = rule
end

local anniversaryCauldrons = {
    [41458] = {itemID = 32839, useSpellID = 41443, withdrawalItemID = 32840, potionRecipeID = 28575}, -- Arcane
    [41500] = {itemID = 32849, useSpellID = 41494, withdrawalItemID = 32846, potionRecipeID = 28571}, -- Fire
    [41501] = {itemID = 32850, useSpellID = 41495, withdrawalItemID = 32847, potionRecipeID = 28572}, -- Frost
    [41502] = {itemID = 32851, useSpellID = 41497, withdrawalItemID = 32844, potionRecipeID = 28573}, -- Nature
    [41503] = {itemID = 32852, useSpellID = 41498, withdrawalItemID = 32845, potionRecipeID = 28576}, -- Shadow
}
local anniversaryCauldronByPotion = {}
for spellID, cauldron in pairs(anniversaryCauldrons) do
    anniversaryCauldronByPotion[cauldron.potionRecipeID] = spellID
    stockQuantities[spellID] = {profession = ALCHEMY, item = cauldron.itemID, min = 1, first = 2, last = 2,
        explicitSpell = true}
end

local CARDINAL_RUBY_QUEST = 14151
-- These formulas each create one gem. Five distinct recipe spells also
-- award credit for the Cardinal Ruby quest, independently of mastery output.
for spellID, itemID in pairs({
    [66658] = 36931, [66659] = 36919, [66660] = 36922,
    [66662] = 36928, [66663] = 36925, [66664] = 36934,
}) do
    stockQuantities[spellID] = {profession = ALCHEMY, item = itemID, min = 1, first = 3, last = 3,
        explicitSpell = true, wrathEpicGemQuest = spellID == 66659 and "reward" or "credit"}
end

-- Crafting creates one feast item. The item-use spell places the shared meal.
local sharedFeasts = {
    [45554] = {item = 34753, useSpellID = 57301, first = 3, last = 3}, -- Great Feast
    [57423] = {item = 43015, useSpellID = 57426, first = 3, last = 3}, -- Fish Feast
    [58527] = {item = 43478, useSpellID = 58465, first = 3, last = 3}, -- Gigantic Feast
    [58528] = {item = 43480, useSpellID = 58474, first = 3, last = 3}, -- Small Feast
    [1225762] = {item = 238641, useSpellID = 1225906, first = 1, discovery = true, maxPlayers = 40, durationSeconds = 180},
    [1225763] = {item = 238642, useSpellID = 1225907, first = 1, discovery = true, maxPlayers = 40, durationSeconds = 180},
}
for spellID, rule in pairs(sharedFeasts) do
    rule.profession, rule.min, rule.explicitSpell, rule.sharedFeast = COOKING, 1, true, true
    stockQuantities[spellID] = rule
end

-- Opening these Jewelcrafting items is separate from manufacturing them.
-- Wrath, Cataclysm and Mists Classic create a different Brilliant Glass item.
for spellID, rule in pairs({
    [47280] = {item = 35945, classicItem = 191061, first = 2, retailChild = 2523}, -- Brilliant Glass
    [62242] = {item = 44943, first = 3, retailChild = 2522}, -- Icy Prism
    [73478] = {item = 52304, first = 4, retailChild = 2521}, -- Fire Prism
    [140050] = {item = 95469, first = 5, retailChild = 2520, classicOpeningDesigns = true}, -- Serpent's Heart
}) do
    rule.profession, rule.min, rule.explicitSpell, rule.jewelcraftingContainer = 755, 1, true, true
    stockQuantities[spellID] = rule
end

-- Pandaria daily crafts create one item and attempt their research separately.
-- The alternate formulas share some outputs but have no discovery script.
for spellID, rule in pairs({
    [125557] = {profession = TAILORING, item = 92960, retailChild = 2536, materialResearch = true, openingItemID = 82447},
    [130325] = {profession = TAILORING, item = 82447, retailChild = 2536}, -- Song of Harmony
    [131865] = {profession = LEATHERWORKING, item = 72163, retailChild = 2528}, -- Magnificent Hide
    [138646] = {profession = 164, item = 94111, retailChild = 2473, materialResearch = true}, -- Lightning Steel Ingot
    [140040] = {profession = LEATHERWORKING, item = 72163, retailChild = 2528, materialResearch = true,
        sharedCooldownRecipeID = 140041}, -- Magnificence of Leather
    [140041] = {profession = LEATHERWORKING, item = 72163, retailChild = 2528, materialResearch = true,
        sharedCooldownRecipeID = 140040}, -- Magnificence of Scales
    [142976] = {profession = LEATHERWORKING, item = 98617, retailChild = 2528, materialResearch = true},
    [143011] = {profession = TAILORING, item = 98619, retailChild = 2536, materialResearch = true}, -- Celestial Cloth
    [143255] = {profession = 164, item = 98717, retailChild = 2473, materialResearch = true}, -- Balanced Trillium Ingot
    [146921] = {profession = 164, item = 98717, retailChild = 2473}, -- Accelerated Balanced Trillium Ingot
    [146923] = {profession = LEATHERWORKING, item = 98617, retailChild = 2528}, -- Accelerated Hardened Magnificent Hide
    [146925] = {profession = TAILORING, item = 98619, retailChild = 2536}, -- Accelerated Celestial Cloth
}) do
    rule.min, rule.first, rule.explicitSpell = 1, 5, true
    stockQuantities[spellID] = rule
end

-- These ranks are distinct learned recipe spells sharing the same output item.
-- The recipe ID identifies the rank; the product ID alone cannot do so.
local rankedCookingServings = {5, 7, 10}
for child, outputs in pairs({
    [2542] = { -- Legion Cooking
        [133557] = {201413, 201524, 201544}, -- Salt and Pepper Shank
        [133561] = {201496, 201525, 201545}, -- Deep-Fried Mossgill
        [133562] = {201497, 201526, 201546}, -- Pickled Stormray
        [133563] = {201498, 201527, 201547}, -- Faronaar Fizz
        [133564] = {201499, 201528, 201548}, -- Spiced Rib Roast
        [133565] = {201500, 201529, 201549}, -- Leybeque Ribs
        [133566] = {201501, 201530, 201550}, -- Suramar Surf and Turf
        [133567] = {201502, 201531, 201551}, -- Barracuda Mrglgagh
        [133568] = {201503, 201532, 201552}, -- Koi-Scented Stormray
        [133569] = {201504, 201533, 201553}, -- Drogbar-Style Salmon
        [133570] = {201505, 201534, 201554}, -- The Hungry Magister
        [133571] = {201506, 201535, 201555}, -- Azshari Salad
        [133572] = {201507, 201536, 201556}, -- Nightborne Delicacy Platter
        [133573] = {201508, 201537, 201557}, -- Seed-Battered Fish Plate
        [133574] = {201511, 201538, 201558}, -- Fishbrul Special
        [133575] = {201512, 201539, 201559}, -- Dried Mackerel Strips
        [133576] = {201513, 201540, 201560}, -- Bear Tartare
        [133577] = {201514, 201541, 201561}, -- Fighter Chow
        [133681] = {201683, 201684, 201685}, -- Crispy Bacon
    },
    [2541] = { -- Kul Tiran or Zandalari Cooking
        [154881] = {259411, 259412, 259413}, -- Kul Tiramisu
        [154882] = {259414, 259415, 259416}, -- Honey-Glazed Haunches
        [154883] = {259424, 259425, 259426}, -- Ravenberry Tarts
        [154884] = {259427, 259428, 259429}, -- Swamp Fish 'n Chips
        [154885] = {259442, 259443, 259444}, -- Mon'Dazi
        [154886] = {259445, 259446, 259447}, -- Spiced Snapper
        [154887] = {259436, 259437, 259438}, -- Loa Loaf
        [154888] = {259439, 259440, 259441}, -- Sailor's Pie
        [154889] = {259430, 259431, 259432}, -- Grilled Catfish
        [154891] = {259433, 259434, 259435}, -- Seasoned Loins
        [166343] = {288027, 288028, 288029}, -- Wild Berry Bread
        [166344] = {288030, 288032, 288033}, -- Seasoned Steak and Potatoes
        [166804] = {290471, 290472, 290473}, -- Boralus Blood Sausage
        [168310] = {297078, 297079, 297080}, -- Mech-Dowel's "Big Mech"
        [168311] = {297084, 297085, 297086}, -- Abyssal-Fried Rissole
        [168312] = {297077, 297075, 297074}, -- Fragrant Kakavia
        [168313] = {297081, 297082, 297083}, -- Baked Port Tato
        [168314] = {297087, 297088, 297089}, -- Bil'Tong
    },
}) do
    for itemID, spells in pairs(outputs) do
        for rank, spellID in ipairs(spells) do
            stockQuantities[spellID] = {profession = COOKING, item = itemID, min = rankedCookingServings[rank],
                first = child == 2542 and 7 or 8, retailChild = child, explicitSpell = true}
        end
    end
end

local stockQuantitiesByItem = {}
for spellID, rule in pairs(stockQuantities) do
    if not rule.explicitSpell then stockQuantitiesByItem[rule.item] = spellID end
end

local foreverSkillParents = {
    [2937] = ALCHEMY, [2938] = 164, [2939] = COOKING, [2940] = 333,
    [2941] = 202, [2942] = 129, [2943] = 356, [2944] = 182, [2945] = LEATHERWORKING,
    [2946] = 186, [2947] = 393, [2948] = TAILORING, [2988] = 40, -- Poisons
}

local function nativeLearnedStock(recipeID)
    local api = C_TradeSkillUI
    if not api or call(FC.Catalog, "IsForeignSession") == true
        or (Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true)
        or (api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false)
        or (api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true) then return end
    local info = call(api, "GetRecipeInfo", recipeID)
    return readableTable(info) and number(info.recipeID) == recipeID and safe(info.learned) and info.learned == true
        and safe(info.isRecraft) and not info.isRecraft
end

local function knownStockRecipe(recipe, profession, spellID, itemID, major)
    if not major then return end
    if recipe.legacy then spellID = number(recipe.legacySpellID) or stockQuantitiesByItem[itemID] end
    local rule = stockQuantities[spellID]
    if not rule then return end
    local target = FC.enchantingTarget or FC.target
    local output = (target == "classic" and rule.classicItem) or rule.item
    if output ~= itemID or rule.explicitSpell and (not safe(recipe.recipeLevel) or recipe.recipeLevel ~= nil) then return end
    local retailChild = target == "retail" and rule.retailChild
    local child = retailChild or (target == "classic" and major == 5 and rule.classicChild)
    local tier = target == "retail" and rule.retailTier
    local parent = (retailChild and rule.retailParent) or rule.profession
    local declared = number(recipe.professionId)
    if target == "forever" then
        profession = foreverSkillParents[profession] or profession
        declared = foreverSkillParents[declared] or declared
    end
    if not profession or (profession ~= parent and profession ~= child and profession ~= tier) then return end
    local declaredWay = declared and declared >= 975 and declared <= 980
    if declared and declared ~= parent and declared ~= child and declared ~= tier
        and (declaredWay or not recipe.legacy
            or call(FC.Clients, "ProfessionSkillLineID", declared, recipe.professionName) ~= parent) then
        return
    end
    local version, build = call(_G, "GetBuildInfo")
    build = tonumber(build)
    if target == "forever" then
        if rule.forever and version == "1.60.1" and build and build >= 69876 and build <= 71139
            and (not rule.foreverBuild or rule.foreverBuild == build)
            and (not rule.foreverLearned or nativeLearnedStock(spellID)) then
            return rule, spellID, target
        end
        return
    end
    if rule.discovery and (target ~= "era" or version ~= "1.15.9" or build ~= 70576
        or not activeSeason("SeasonOfDiscovery", 2)) then return end
    local last = rule.last or (target ~= "retail" and rule.classicLast)
    if not rule.first or major < rule.first or last and major > last then return end
    local classicBuilds = classicSpecialBuilds[version]
    local retailBuilds = retailSpecialBuilds[version]
    local supported = target == "era" and (version == "1.15.9" and build == 70576
        or version == "1.14.3" and build == 43154)
        or target == "anniversary" and version == "2.5.6" and build == 70577
        or target == "classic" and classicBuilds and classicBuilds[build]
        or retailChild and not recipe.legacy and retailBuilds and retailBuilds[build]
    if supported then return rule, spellID, target end
end

local function stockBounds(rule, major, target)
    local minimum = (target == "forever" and rule.foreverMin) or (target == "retail" and rule.retailMin)
        or (major == 3 and rule.wrathMin) or rule.min
    local maximum = (target == "retail" and rule.retailMax) or rule.max or minimum
    return minimum, maximum
end

local function explicitRecipeSpell(recipe)
    if recipe.legacy then return number(recipe.legacySpellID) end
    return number(recipe.recipeID) or number(recipe.id)
end

local function describedStockRecipe(recipe, field)
    if not readableTable(recipe) or not safe(recipe.legacy) or not safe(recipe.outputKind)
        or (recipe.outputKind and recipe.outputKind ~= "item") or not safe(recipe.learned)
        or recipe.learned == false or not safe(recipe.professionId) or not safe(recipe.professionSkillLineID) then return end
    local spellID, itemID = explicitRecipeSpell(recipe), number(recipe.outputItemID)
    local rule = stockQuantities[spellID]
    if not rule or not rule[field] or not itemID then return end
    local version = call(_G, "GetBuildInfo")
    local major = type(version) == "string" and tonumber(version:match("^(%d+)%."))
    local qualified, _, target = knownStockRecipe(recipe, FC.CraftOutput.ProfessionID(recipe), spellID, itemID, major)
    if qualified then return qualified, spellID, itemID, target end
end

function Legacy.GetPandariaMaterialResearch(recipe)
    local rule, spellID, itemID = describedStockRecipe(recipe, "materialResearch")
    if rule then
        return {recipeID = spellID, itemID = itemID, sharedCooldownRecipeID = rule.sharedCooldownRecipeID,
            openingItemID = rule.openingItemID}
    end
end

function Legacy.GetJewelcraftingContainerOpening(recipe)
    local rule, spellID, itemID, target = describedStockRecipe(recipe, "jewelcraftingContainer")
    if rule then
        return {recipeID = spellID, itemID = itemID,
            mayContainDesigns = target == "classic" and rule.classicOpeningDesigns or nil}
    end
end

function Legacy.GetSharedFeast(recipe)
    local rule, spellID, itemID = describedStockRecipe(recipe, "sharedFeast")
    if rule then
        return {recipeID = spellID, itemID = itemID, useSpellID = rule.useSpellID,
            maxPlayers = rule.maxPlayers, durationSeconds = rule.durationSeconds}
    end
end

function Legacy.GetDiscoveryCraftedItem(recipe)
    local rule, spellID, itemID = describedStockRecipe(recipe, "discoveryCraftKind")
    if rule then
        return {recipeID = spellID, itemID = itemID, kind = rule.discoveryCraftKind, useSpellID = rule.useSpellID,
            groupUse = rule.groupUse}
    end
end

function Legacy.GetSpellclothEncounter(recipe)
    local rule, spellID, itemID, target = describedStockRecipe(recipe, "spellclothEncounter")
    -- The same encounter trigger remains on both pinned Wrath builds.
    if rule and (target == "anniversary" or target == "classic") then
        return {recipeID = spellID, itemID = itemID, npcID = 17870, triggerSpellID = 31374,
            lootItemIDs = {22574, 22576}}
    end
end

function Legacy.GetWrathEpicGemQuestOutput(recipe)
    local rule, spellID, itemID = describedStockRecipe(recipe, "wrathEpicGemQuest")
    if rule then
        return {recipeID = spellID, itemID = itemID, questID = CARDINAL_RUBY_QUEST, kind = rule.wrathEpicGemQuest}
    end
end

function Legacy.HasIncompleteCardinalRubyQuest()
    if (FC.enchantingTarget or FC.target) ~= "classic" then return end
    local version, build = call(_G, "GetBuildInfo")
    local builds = (version == "3.4.3" or version == "3.4.5") and classicSpecialBuilds[version]
    if not builds or not builds[tonumber(build)] or call(C_QuestLog, "IsOnQuest", CARDINAL_RUBY_QUEST) ~= true then return end
    local objectives = call(C_QuestLog, "GetQuestObjectives", CARDINAL_RUBY_QUEST)
    if not readableTable(objectives) or #objectives ~= 1 then return end
    local objective = objectives[1]
    if not readableTable(objective) or not safe(objective.finished) or objective.finished ~= false
        or number(objective.numRequired) ~= 5 then return end
    local count = number(objective.numFulfilled)
    return count and count >= 0 and count < 5 and count % 1 == 0
end

local function knownAnniversaryCauldron(recipeID, itemID)
    if FC.CraftOutput.KnowsSpell(recipeID) == true then return true end
    -- The Classic list may be filtered. A positive row is usable only in
    -- the current character's own Alchemy window.
    if not _G.TradeSkillFrame or call(FC.Catalog, "IsForeignSession") ~= false then return end
    local professionID = number(call(FC.Clients, "CurrentProfessionID", nil, _G.TradeSkillFrame))
    if not alchemyProfessions[professionID] then return end
    local count = number(call(_G, "GetNumTradeSkills"))
    if not count or count < 1 or count % 1 ~= 0 then return end
    for index = 1, count do
        local recipeLink = call(_G, "GetTradeSkillRecipeLink", index)
        if safe(recipeLink) and type(recipeLink) == "string"
            and tonumber(recipeLink:match("|Henchant:(%d+)")) == recipeID then
            local itemLink = call(_G, "GetTradeSkillItemLink", index)
            if safe(itemLink) and type(itemLink) == "string" and tonumber(itemLink:match("|Hitem:(%d+)")) == itemID then
                return true
            end
        end
    end
end

function Legacy.GetAnniversaryCauldronOutput(recipe)
    if (FC.enchantingTarget or FC.target) ~= "anniversary" or not readableTable(recipe)
        or not safe(recipe.legacy) or not safe(recipe.outputKind) or (recipe.outputKind and recipe.outputKind ~= "item")
        or not safe(recipe.learned) or recipe.learned == false or not safe(recipe.recipeLevel) or recipe.recipeLevel ~= nil
        or not safe(recipe.professionId) or not safe(recipe.professionSkillLineID) then return end
    local spellID, itemID = explicitRecipeSpell(recipe), number(recipe.outputItemID)
    local discovery = anniversaryCauldronByPotion[spellID]
    local cauldron = anniversaryCauldrons[discovery or spellID]
    if not cauldron or not knownStockRecipe(recipe, FC.CraftOutput.ProfessionID(recipe), spellID, itemID, 2) then return end
    if discovery then
        return {kind = "discovery", recipeID = spellID, itemID = itemID, cauldronRecipeID = discovery,
            cauldronItemID = cauldron.itemID, cauldronRecipeKnown = knownAnniversaryCauldron(discovery, cauldron.itemID)}
    end
    -- Deploying the finished cauldron is a separate item use. Its shared
    -- charges dispense conjured potions with their own inventory item IDs.
    return {kind = "cauldron", recipeID = spellID, itemID = itemID, useSpellID = cauldron.useSpellID,
        withdrawalItemID = cauldron.withdrawalItemID, withdrawalQuantity = 1, maxWithdrawals = 25}
end

local function readStockQuantity(recipe, profession, spellID, itemID, major)
    local rule, knownSpell, target = knownStockRecipe(recipe, profession, spellID, itemID, major)
    if not rule then return end
    local bonus
    if target ~= "forever" and rule.profession == ALCHEMY then
        if not discoveryCraftedItems[knownSpell] then
            bonus = readAlchemy(recipe, knownSpell, itemID, major, rule)
        elseif recipe.legacy and wasDoubledByAlchemyOutputFix(recipe, 1, 1) then
            bonus = {source = "legacy-count", baseOutputMin = 1, baseOutputMax = 1, adjustedLegacyCount = true}
        end
    end
    bonus = bonus or {source = "recipe-rank"}
    local minimum, maximum = stockBounds(rule, major, target)
    bonus.minimum = math.max(minimum, bonus.minimum or 0)
    if maximum > minimum then bonus.maximumFloor = math.max(maximum, bonus.maximumFloor or 0) end
    return bonus
end

function Legacy.ReadInscriptionResearch(spellID, professionID)
    spellID = number(spellID)
    if number(professionID) ~= INSCRIPTION or (spellID ~= 61177 and spellID ~= 61288)
        or (FC.enchantingTarget ~= "classic" and FC.target ~= "classic") then return end
    local version, build = call(_G, "GetBuildInfo")
    local builds = classicSpecialBuilds[version]
    if builds and builds[tonumber(build)] then
        -- Both recipes create randomized goods and have a separate discovery
        -- effect. Neither the items nor their counts are in the client table.
        return {recipeID = spellID, kind = "research"}
    end
end

local function historicalSpecialAvailable(professionID, parentID, retailChildID)
    professionID = number(professionID)
    local versions
    if FC.target == "retail" and (professionID == parentID or professionID == retailChildID) then
        versions = retailSpecialBuilds
    elseif (FC.enchantingTarget == "classic" or FC.target == "classic") and professionID == parentID then
        versions = classicSpecialBuilds
    end
    if not versions then return end
    local version, build = call(_G, "GetBuildInfo")
    local builds = versions[version]
    return builds and builds[tonumber(build)]
end

-- These learned conversion recipes create a fixed count of one stock item.
-- Crafting a shared product by a different formula can yield another count.
local fixedShatters = {
    [42615] = {item = 22448, reagent = 22449, quantity = 3, first = 2, child = 2493}, -- Small Prismatic Shard
    [45765] = {item = 22449, reagent = 22450, quantity = 2, first = 2, child = 2493}, -- Void Shatter
    [104698] = {item = 52721, reagent = 52722, quantity = 2, first = 4, child = 2491}, -- Maelstrom Shatter
    [118237] = {item = 74249, reagent = 74250, quantity = 3, first = 5, child = 2489}, -- Mysterious Diffusion
    [118238] = {item = 74250, reagent = 74247, quantity = 3, first = 5, child = 2489}, -- Ethereal Shatter
    [118239] = {item = 74247, reagent = 74248, quantity = 2, first = 5, child = 2489}, -- Sha Shatter
}
local shatterByItem = {}
for _, rule in pairs(fixedShatters) do shatterByItem[rule.item] = rule end

local function readFixedShatter(recipe, profession, spellID, itemID, major)
    if not major then return end
    local rule = fixedShatters[spellID]
    if recipe.legacy then
        local linkedSpellID = number(recipe.legacySpellID)
        rule = fixedShatters[linkedSpellID]
        if not linkedSpellID then
            rule = shatterByItem[itemID]
            local reagents = recipe.reagents
            if not rule or not readableTable(reagents) or #reagents ~= 1 then return end
            local reagent = reagents[1]
            if not readableTable(reagent) or number(reagent.itemID) ~= rule.reagent
                or number(reagent.quantity) ~= 1 then return end
        end
    end
    if not rule or rule.item ~= itemID or major < rule.first then return end
    local target = FC.enchantingTarget or FC.target
    local declared = number(recipe.professionId)
    if declared and declared ~= 333 and not (target == "retail" and declared == rule.child)
        and (not recipe.legacy or call(FC.Clients, "ProfessionSkillLineID", declared, recipe.professionName) ~= 333) then
        return
    end
    local supported = historicalSpecialAvailable(profession, 333, rule.child)
    if target == "anniversary" and profession == 333 then
        local version, build = call(_G, "GetBuildInfo")
        supported = version == "2.5.6" and tonumber(build) == 70577
    end
    if supported then return {source = "recipe-rank", minimum = rule.quantity} end
end

local function readDiscoveryStockBase(recipe, profession, spellID, itemID)
    if not activeSeason("SeasonOfDiscovery", 2) then return end
    if profession == 202 then
        local engineering = readDiscoveryEngineering(recipe, spellID, itemID)
        if engineering then return engineering.minimum, engineering.maximumFloor end
        return
    end
    local range = seasonPotionBases[itemID]
    local declared = number(recipe.professionId)
    if not range or range.spellID ~= spellID or not alchemyProfessions[profession]
        or declared and not alchemyProfessions[declared] then return end
    local version, build = call(_G, "GetBuildInfo")
    if version == "1.15.9" and tonumber(build) == 70576 then return range[1], range[2] end
end

local function readHistoricalAlchemyBase(profession, declared, spellID, itemID, major, target)
    if not major or major > 3 or not alchemyProfessions[profession]
        or declared and not alchemyProfessions[declared] then return end
    local transmute, flask = fixedTransmutes[spellID], stockQuantities[spellID]
    local quantity
    if transmute and transmute.itemID == itemID and transmute.expansion <= major then
        quantity = transmute.expansion == 1 and classicTransmuteYields[itemID] or 1
    elseif flask and flask.singleFrom and flask.item == itemID and major >= flask.singleFrom and major < flask.first then
        quantity = 1
    elseif target == "era" and major == 1 and discoveryFlasks[spellID] == itemID
        and activeSeason("SeasonOfDiscovery", 2) then
        quantity = 1
    end
    if not quantity then return end
    local version, build = call(_G, "GetBuildInfo")
    build = tonumber(build)
    local supported = target == "era" and major == 1 and version == "1.15.9" and build == 70576
        or target == "anniversary" and major == 2 and version == "2.5.6" and build == 70577
        or target == "classic" and major == 3 and (version == "3.4.3" or version == "3.4.5")
            and classicSpecialBuilds[version][build]
    if supported then return quantity, quantity end
end

local function knownClassicPoisonStock(recipe, profession, spellID, itemID, major, target)
    if profession ~= 40 or recipe.legacy ~= true or recipe.learned ~= true then return end
    local declared = number(recipe.professionId)
    if declared and declared ~= 40 and call(FC.Clients, "ProfessionSkillLineID", declared, recipe.professionName) ~= 40 then
        return
    end
    local version, build = call(_G, "GetBuildInfo")
    build = tonumber(build)
    local expected = originalPoisons[spellID]
    if target == "era" and major == 1 and version == "1.15.9" and build == 70576 then
        if not expected and activeSeason("SeasonOfDiscovery", 2) then expected = discoveryPoisons[spellID] end
    elseif target == "anniversary" and major == 2 and version == "2.5.6" and build == 70577 then
        expected = expected or anniversaryPoisons[spellID]
    else
        return
    end
    return expected == itemID
end

function Legacy.ReadVerifiedStockBase(recipe, spellID, itemID, major)
    if not readableTable(recipe) or not safe(recipe.legacy) or not safe(recipe.outputKind)
        or (recipe.outputKind and recipe.outputKind ~= "item") or not number(itemID)
        or number(recipe.outputItemID) ~= itemID then return end
    local explicitSpell = explicitRecipeSpell(recipe)
    if not explicitSpell or explicitSpell ~= number(spellID) then return end
    local profession = FC.CraftOutput.ProfessionID(recipe)
    local rule, _, target = knownStockRecipe(recipe, profession, explicitSpell, itemID, major)
    if rule then return stockBounds(rule, major, target) end
    if not safe(recipe.learned) or recipe.learned == false or not safe(recipe.recipeLevel) or recipe.recipeLevel ~= nil
        or not safe(recipe.professionId) or not safe(recipe.professionSkillLineID) then return end
    target = FC.enchantingTarget or FC.target
    if knownClassicPoisonStock(recipe, profession, explicitSpell, itemID, major, target) then return 1, 1 end
    local minimum, maximum = readHistoricalAlchemyBase(profession, number(recipe.professionId), explicitSpell, itemID, major, target)
    if minimum then return minimum, maximum end
    if major == 1 and target == "era" then
        return readDiscoveryStockBase(recipe, profession, explicitSpell, itemID)
    end
    if (major == 2 and target == "anniversary" or major == 3 and target == "classic")
        and (explicitSpell == 42615 or explicitSpell == 45765) then
        local shatter = readFixedShatter(recipe, profession, explicitSpell, itemID, major)
        if shatter then return shatter.minimum, shatter.minimum end
    end
end

function Legacy.ReadAbyssalShatter(spellID, professionID)
    if number(spellID) ~= 69412 or not historicalSpecialAvailable(professionID, 333, 2492) then return end
    -- The displayed Essence or Dust item represents the craft loot table.
    return {recipeID = spellID, kind = "shatter", knownItemIDs = {34054, 34055}}
end

function Legacy.ReadAlchemyResearch(spellID, professionID)
    if number(spellID) ~= 60893 or not historicalSpecialAvailable(professionID, ALCHEMY, 2483) then return end
    -- The crafting loot table and recipe discovery are separate effects.
    -- On Retail the schematic displays the research placeholder item (115460).
    return {recipeID = spellID, kind = "alchemy-research"}
end

local pandariaGemResearch = {
    [131593] = {itemID = 90395, inputItemID = 76138}, -- River's Heart
    [131686] = {itemID = 90401, inputItemID = 76131}, -- Primordial Ruby
    [131688] = {itemID = 90397, inputItemID = 76139}, -- Wild Jade
    [131690] = {itemID = 90400, inputItemID = 76140}, -- Vermilion Onyx
    [131691] = {itemID = 90399, inputItemID = 76141}, -- Imperial Amethyst
    [131695] = {itemID = 90398, inputItemID = 76142}, -- Sun's Radiance
    [131759] = {itemID = 90406, inputItemID = 76061}, -- Secrets of the Stone
}

function Legacy.GetJewelcraftingResearch(recipe)
    if not readableTable(recipe) or not safe(recipe.legacy) or not safe(recipe.outputKind)
        or (recipe.outputKind and recipe.outputKind ~= "item") or not safe(recipe.recipeLevel)
        or recipe.recipeLevel ~= nil or not safe(recipe.learned) or recipe.learned == false then return end
    local spellID
    if recipe.legacy then spellID = number(recipe.legacySpellID)
    else spellID = number(recipe.recipeID) or number(recipe.id) end
    local research = pandariaGemResearch[spellID]
    if not research or number(recipe.outputItemID) ~= research.itemID
        or not safe(recipe.professionId) or not safe(recipe.professionSkillLineID) then return end

    local target = FC.enchantingTarget or FC.target
    local child = target == "retail" and 2520 or nil
    local profession = FC.CraftOutput.ProfessionID(recipe)
    local declared = recipe.professionId
    if not profession or (profession ~= 755 and profession ~= child) then return end
    if declared and declared ~= 755 and declared ~= child
        and (not recipe.legacy
            or call(FC.Clients, "ProfessionSkillLineID", declared, recipe.professionName) ~= 755) then return end

    local version, build = call(_G, "GetBuildInfo")
    local builds = target == "classic" and version == "5.5.4" and classicSpecialBuilds[version]
        or target == "retail" and not recipe.legacy and retailSpecialBuilds[version]
    if not builds or not builds[tonumber(build)] then return end
    -- The spell creates a physical container and separately attempts discovery.
    -- The game's quantity and any loot from opening are independent.
    return {recipeID = spellID, itemID = research.itemID, inputItemID = research.inputItemID,
        sharedDailyCooldown = spellID ~= 131759}
end

function Legacy.ReadPrismaticDiamond(spellID, professionID)
    if number(spellID) ~= 62941 or not historicalSpecialAvailable(professionID, 755, 2523) then return end
    -- Prismatic Black Diamond (45054) represents the random cut in the schematic.
    return {recipeID = spellID, kind = "prismatic-diamond"}
end

local cataclysmRareJewelry = {
    [73494] = {755, 52306, 52310}, -- Jasper Ring
    [73495] = {755, 52308, 52316}, -- Hessonite Band
    [73496] = {755, 52307, 52312}, -- Alicite Pendant
    [73497] = {755, 52309, 52314}, -- Nightstone Choker
}

-- The Mists craft-loot recipes show the uncommon item and have a rare
-- counterpart with a distinct ID. Counts describe the cast across both outcomes.
local pandariaRareGear = {
    [122576] = {164, 82903, 82927}, -- Ghost-Forged
    [122577] = {164, 82904, 82928},
    [122578] = {164, 82905, 82929},
    [122579] = {164, 82906, 82930},
    [122580] = {164, 82907, 82931},
    [122581] = {164, 82908, 82932},
    [122582] = {164, 82909, 82933},
    [122583] = {164, 82910, 82934},
    [122661] = {755, 83793, 90904}, -- Ornate Band
    [122662] = {755, 83794, 90905}, -- Shadowfire Necklace
    [124571] = {165, 85837, 90492}, -- Misthide
    [124572] = {165, 85839, 90490},
    [124573] = {165, 85835, 90494},
    [124574] = {165, 85836, 90493},
    [124575] = {165, 85838, 90491},
    [124576] = {165, 85834, 90495},
    [124577] = {165, 85833, 90496},
    [124578] = {165, 85832, 90497},
    [124579] = {165, 85846, 90485}, -- Stormscale
    [124580] = {165, 85848, 90487},
    [124581] = {165, 85844, 90483},
    [124582] = {165, 85845, 90484},
    [124583] = {165, 85847, 90486},
    [124584] = {165, 85843, 90482},
    [124585] = {165, 85842, 90481},
    [124586] = {165, 85841, 90480},
    [125523] = {197, 82397, 90479}, -- Windwool
    [125524] = {197, 82398, 90478},
    [125525] = {197, 82399, 90477},
    [125526] = {197, 82400, 90476},
    [125527] = {197, 82401, 90475},
    [125528] = {197, 82402, 90474},
    [125529] = {197, 82403, 90473},
    [125530] = {197, 82404, 90472},
}

function Legacy.ReadRareGear(spellID, professionID)
    if FC.target ~= "classic" and FC.enchantingTarget ~= "classic" then return end
    spellID = number(spellID)
    local pandaria = pandariaRareGear[spellID]
    local rule = pandaria or cataclysmRareJewelry[spellID]
    if not rule or rule[1] ~= number(professionID) then return end
    local version, build = call(_G, "GetBuildInfo")
    if (version == "5.5.4" or (not pandaria and version == "4.4.2")) and classicSpecialBuilds[version][tonumber(build)] then
        return {recipeID = spellID, kind = "rare-gear", nominalItemID = rule[2], nominalQuantity = pandaria and 1 or nil,
            knownItemIDs = {rule[2], rule[3]}}
    end
end

local function professionsLegacyNode(nodeID)
    local constants = Constants and Constants.LegacyConsts
    local tree = constants and constants.LEGACY_TREE_PROFESSIONS_ID or 1187
    local config = number(call(C_Traits, "GetConfigIDByTreeID", tree))
    if not config or config < 1 then return end

    local node = call(C_Traits, "GetNodeInfo", config, nodeID)
    if readableTable(node) and number(node.ID) == nodeID and readableTable(node.entryIDsWithCommittedRanks) then
        return node, config
    end
    return nil, config
end

local function masterChefState()
    local node, config = professionsLegacyNode(MASTER_CHEF_NODE)
    if not node then
        if config then return end
        local constants = Constants and Constants.LegacyConsts
        local factionID = constants and number(constants.LEGACY_REWARD_TRACK_FACTION_ID)
        if not factionID or factionID <= 0 then return end
        local track = call(C_MajorFactions, "GetMajorFactionData", factionID)
        -- Blizzard unlocks Legacy with the first point and gates the panel on this track's renown.
        if readableTable(track) and number(track.factionID) == factionID
            and safe(track.isUnlocked) and track.isUnlocked == false and number(track.renownLevel) == 0
            and number(call(C_MajorFactions, "GetCurrentRenownLevel", factionID)) == 0 then return false end
        return
    end
    local entries = node.entryIDsWithCommittedRanks
    if #entries == 0 then return false end
    if #entries ~= 1 or number(entries[1]) ~= MASTER_CHEF_ENTRY then return end
    -- activeRank can be a preview while the tree is being edited.
    if call(C_Traits, "ConfigHasStagedChanges", config) ~= false then return true end
    local rank = number(node.activeRank)
    if rank and rank >= 1 and rank <= 5 and rank % 1 == 0 then return true, rank end
end

-- These fixed item-creation effects differ between Forever and Era.
local foreverFixedYields = {
    [3449] = {ALCHEMY, 3824, 2}, -- Shadow Oil
    [3454] = {ALCHEMY, 3829, 2}, -- Frost Oil
    [7837] = {ALCHEMY, 6371, 2}, -- Fire Oil
    [11456] = {ALCHEMY, 9061, 2}, -- Goblin Rocket Fuel
    [11473] = {ALCHEMY, 9210, 2}, -- Ghost Dye
    [17551] = {ALCHEMY, 13423, 2}, -- Stonescale Oil
    [19047] = {LEATHERWORKING, 15407, 2}, -- Cured Rugged Hide
    [23787] = {129, 19440, 3}, -- Powerful Anti-Venom
}
local studyPrimaries = {[164] = true, [LEATHERWORKING] = true, [ALCHEMY] = true, [182] = true,
    [186] = true, [TAILORING] = true, [202] = true, [333] = true, [393] = true}
local studySecondaries = {[129] = true, [COOKING] = true, [356] = true}

local function studyEssenceEligibility()
    local professions = call(FC.Clients, "ListProfessions", true)
    if not readableTable(professions) then return end
    local ranks, primaryCount, secondaryCount, minimum = {}, 0, 0, math.huge
    for _, profession in ipairs(professions) do
        if not readableTable(profession) then return end
        local id = number(profession.id)
        id = foreverSkillParents[id] or id
        local primary, secondary = studyPrimaries[id], studySecondaries[id]
        if primary or secondary then
            local rank = number(profession.rank)
            if not rank or rank < 0 or rank >= math.huge or rank % 1 ~= 0 or not safe(profession.secondary)
                or profession.secondary ~= (secondary == true) then return end
            if ranks[id] and ranks[id] ~= rank then return end
            if not ranks[id] then
                ranks[id], minimum = rank, math.min(minimum, rank)
                if primary then primaryCount = primaryCount + 1 else secondaryCount = secondaryCount + 1 end
            end
        end
    end
    if primaryCount == 2 and secondaryCount == 3 then return minimum >= 300 end
end

function Legacy.ReadDedicatedStudy()
    if FC.enchantingTarget ~= "forever" and FC.target ~= "forever" then return end
    local version, build = call(_G, "GetBuildInfo")
    if version ~= "1.60.1" or tonumber(build) ~= 71139 then return end
    local node = professionsLegacyNode(DEDICATED_STUDY_NODE)
    if not node then return end
    local entries = node.entryIDsWithCommittedRanks
    local result = {kind = "dedicated-study", spellID = DEDICATED_STUDY, requiredSkill = 300, masteryActive = false}
    if #entries == 0 then return result end
    if #entries ~= 1 or number(entries[1]) ~= DEDICATED_STUDY_ENTRY then return end
    result.masteryActive = true
    result.essenceEligible = studyEssenceEligibility()
    if result.essenceEligible then result.outputMin, result.outputMax = 2, 4 end
    return result
end

local fishingLures = {[263] = true, [264] = true, [265] = true, [266] = true}
local campFishingAuras = {1280341, 1280342}

local function equippedFishingPole()
    local itemID = number(call(_G, "GetInventoryItemID", "player", INVSLOT_MAINHAND))
    local itemInfo = C_Item and C_Item.GetItemInfoInstant
    local classes, subclasses = Enum and Enum.ItemClass, Enum and Enum.ItemWeaponSubclass
    if not itemID or not classes or classes.Weapon == nil or not subclasses or subclasses.Fishingpole == nil
        or type(itemInfo) ~= "function" then return end
    local ok, resolvedID, _, _, _, _, classID, subclassID = pcall(itemInfo, itemID)
    if ok and number(resolvedID) == itemID and number(classID) == classes.Weapon
        and number(subclassID) == subclasses.Fishingpole then return itemID end
end

local function appliedFishingLure()
    local slots = Enum and Enum.WeaponSlot
    if not slots or slots.MainHand == nil then return end
    local enchants = call(C_Item, "GetWeaponEnchantInfo", slots.MainHand)
    if not readableTable(enchants) then return end
    for _, enchant in ipairs(enchants) do
        if readableTable(enchant) and safe(enchant.hasEnchant) and enchant.hasEnchant == true
            and fishingLures[number(enchant.enchantID)] and (number(enchant.timeLeft) or 0) > 0 then
            return enchant.enchantID
        end
    end
end

-- Forever 1.60.1.71139 links each scroll to a single-use spell with one
-- weapon reagent and one direct item result.
local foreverWeaponScrolls = {
    [217496] = {spellID = 1302286, reagentItemID = 7714, outputItemID = 217497},
    [277490] = {spellID = 1302293, reagentItemID = 273637, outputItemID = 276631},
    [277504] = {spellID = 1302294, reagentItemID = 13964, outputItemID = 276632},
}

local function knownForeverItemConversionBuild()
    local version, build = call(_G, "GetBuildInfo")
    return version == "1.60.1" and tonumber(build) == 71139
end

function Legacy.ReadScrollUpgrade(itemID, link)
    if FC.target ~= "forever" or not safe(itemID) or not safe(link) or type(link) ~= "string" then return end
    local rule = foreverWeaponScrolls[itemID]
    if not rule or tonumber(link:match("|Hitem:(%d+)[:|]")) ~= itemID then return end
    if not knownForeverItemConversionBuild() then return end
    local _, class = call(_G, "UnitClass", "player")
    if class ~= "MAGE" or call(C_Item, "IsUsableItem", link) ~= true then return end
    local _, spellID = call(C_Item, "GetItemSpell", link)
    if spellID ~= rule.spellID then return end
    local carried = number(call(C_Item, "GetItemCount", rule.reagentItemID, false, false, false, false))
    if not carried or carried < 1 or carried % 1 ~= 0 then return end
    return {spellID = spellID, inputItemID = itemID, inputQuantity = 1,
        reagentItemID = rule.reagentItemID, reagentQuantity = 1, outputItemID = rule.outputItemID, outputQuantity = 1}
end

-- November 19's hotfix excludes Scarce Herb Seeds despite its reagent row.
local foreverHybridization = {[268415] = 1282617, [268416] = 1282618, [268417] = 1282619}

function Legacy.ReadSeedHybridization(itemID)
    if FC.target ~= "forever" or not safe(itemID) then return end
    local spellID = foreverHybridization[itemID]
    if spellID and knownForeverItemConversionBuild() then
        return {spellID = spellID, inputItemID = itemID, inputQuantity = 2}
    end
end

local foreverSmithingReforges = {
    [9719] = {spellID = 11923, outputItemID = 9718, skill = 190,
        reagents = {[3859] = 4, [3466] = 4, [7068] = 2, [3486] = 2}},
    -- 71139 item use effect 238188 consumes the Shattered Atal'ai Spear and creates one bound spear.
    [286644] = {spellID = 1320864, outputItemID = 286645, skill = 225, level = 45, bindsOnPickup = true,
        reagents = {[3860] = 40, [6037] = 10, [7909] = 8, [7966] = 4, [7068] = 2}},
}

function Legacy.ReadSmithingReforge(itemID, link)
    local rule = foreverSmithingReforges[number(itemID)]
    if FC.target ~= "forever" or not rule or not safe(link) or type(link) ~= "string"
        or tonumber(link:match("|Hitem:(%d+)[:|]")) ~= itemID or not knownForeverItemConversionBuild() then return end
    local _, spellID = call(C_Item, "GetItemSpell", link)
    if number(spellID) ~= rule.spellID or call(C_Item, "IsUsableItem", link) ~= true then return end
    if rule.level then
        local level = number(call(_G, "UnitLevel", "player"))
        if not level or level < rule.level or level % 1 ~= 0 then return end
    end
    local smithing = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", 2938)
    if not readableTable(smithing) or number(smithing.professionID) ~= 2938
        or number(smithing.parentProfessionID) ~= 164 then return end
    local rank = number(smithing.skillLevel)
    if not rank or rank < rule.skill or rank % 1 ~= 0 then return end
    for reagentID, quantity in pairs(rule.reagents) do
        local count = number(call(C_Item, "GetItemCount", reagentID, false, false, false, false))
        if not count or count < quantity or count % 1 ~= 0 then return end
    end
    return {spellID = rule.spellID, inputItemID = itemID, inputQuantity = 1, outputItemID = rule.outputItemID,
        outputQuantity = 1, skill = rule.skill, level = rule.level, bindsOnPickup = rule.bindsOnPickup}
end

function Legacy.ReadFishingLureYield()
    if (FC.enchantingTarget or FC.target) ~= "forever" then return end
    local version, build = call(_G, "GetBuildInfo")
    if version ~= "1.60.1" or tonumber(build) ~= 71139 then return end
    local itemID = equippedFishingPole()
    local lure = itemID and appliedFishingLure()
    if not lure then return end
    -- Standard lure enchants share Fishing Lure (1277246). Fishing Rack and
    -- Fishing Hut change the catch table and have separate aura conditions.
    local getAura = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(getAura) ~= "function" then return end
    for _, spellID in ipairs(campFishingAuras) do
        local ok, aura = pcall(getAura, spellID)
        if not ok or not safe(aura) or aura ~= nil then return end
    end
    local node, config = professionsLegacyNode(LUREMASTER_NODE)
    if not node then return end
    local entries, rank = node.entryIDsWithCommittedRanks, number(node.activeRank)
    if #entries ~= 1 or number(entries[1]) ~= LUREMASTER_ENTRY or (rank ~= 1 and rank ~= 2)
        or call(C_Traits, "ConfigHasStagedChanges", config) ~= false then return end
    return {spellID = LUREMASTER, itemID = itemID, enchantID = lure, chance = rank / 4}
end

function Legacy.Read(recipe, spellID, itemID, major)
    local profession = FC.CraftOutput.ProfessionID(recipe)
    if FC.enchantingTarget == "forever" or FC.target == "forever" then
        -- The native recipe API can expose only the expansion skill line.
        profession = foreverSkillParents[profession] or profession
        local declared = number(recipe.professionId)
        if declared and (foreverSkillParents[declared] or declared) ~= profession then return end
        local stockQuantity = readStockQuantity(recipe, profession, spellID, itemID, major)
        if stockQuantity and profession ~= COOKING then return stockQuantity end
        local fixed = foreverFixedYields[spellID]
        if fixed and profession == fixed[1] and itemID == fixed[2] then
            local version, build = call(_G, "GetBuildInfo")
            build = tonumber(build)
            -- Cured Rugged Hide keeps its established fallback coverage.
            if version == "1.60.1" and build and build >= 69876 and (build <= 71139 or spellID == 19047) then
                return {source = "recipe-rank", minimum = fixed[3]}
            end
        end
        if profession ~= COOKING or not itemID then return end
        local active, rank = masterChefState()
        local result = mastery(MASTER_CHEF, active)
        if stockQuantity then
            result.minimum, result.maximumFloor = stockQuantity.minimum, stockQuantity.maximumFloor
        end
        if active then
            result.chance = rank and rank / 10 or nil
            result.extraMin, result.extraMax = 1, 1
        end
        return result
    end
    local shatter = readFixedShatter(recipe, profession, spellID, itemID, major)
    if shatter then return shatter end
    local stockQuantity = readStockQuantity(recipe, profession, spellID, itemID, major)
    if stockQuantity then return stockQuantity end
    if major == 1 and activeSeason("SeasonOfMastery", 1) then
        local bonus = readSeasonOfMastery(recipe, profession, spellID, itemID)
        return isAlchemy(recipe, profession) and restoreEraAlchemyCount(recipe, itemID, bonus) or bonus
    end
    if major == 1 and activeSeason("SeasonOfDiscovery", 2) then
        if profession == TAILORING or profession == LEATHERWORKING then
            return readDiscoveryCooldown(recipe, profession, spellID, itemID)
        end
        if profession == 202 then return readDiscoveryEngineering(recipe, spellID, itemID) end
    end
    local draenor = readDraenorMaterial(spellID, itemID, major)
    if draenor then return draenor end
    if isAlchemy(recipe, profession) then return readAlchemy(recipe, spellID, itemID, major) end
end

return Legacy
