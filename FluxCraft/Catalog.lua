-- Character-owned recipe memory, normalized from FluxUI's profession cache.
-- FluxUI owns profession observation; this module adds stable identities and
-- stores previously observed skills without reading another character's cache.
local _, ns = ...
ns = ns or {}

local Catalog = {}
ns.Catalog = Catalog
local snapshotCache
local activeOutputSample
local classicAvailability, classicAvailabilityRevision = nil, 0
local L = ns.L.catalog
local foreignSessionChecks = {"IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting"}

local function CharacterKey()
    if ns.state and ns.state.characterKey then
        return ns.state.characterKey
    end
    local guid = UnitGUID and UnitGUID("player")
    if guid then return guid end
    local realm = GetRealmName and GetRealmName() or "unknown-realm"
    local name = UnitName and UnitName("player") or "unknown-character"
    return realm .. ":" .. name
end

local function Build()
    if ns.state and ns.state.build then return ns.state.build end
    return GetBuildInfo and select(4, GetBuildInfo()) or "unknown-build"
end

local function CopySaved(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, entry in pairs(value) do copy[key] = CopySaved(entry) end
    return copy
end

-- Retail's companion can observe a profession without initializing Flowcraft.
-- Use the same account schema and copy-on-migration behavior as Init.lua.
function Catalog.GetAccountDatabase(create)
    local db = ns.state and ns.state.db or rawget(_G, "FluxLogisticsDB")
    local migrated = type(db) ~= "table"
    if migrated then db = rawget(_G, "FluxCraftDB") end
    if type(db) == "table" and (tonumber(db.schema) or 0) > 2 then return end
    if create and migrated then
        db = type(db) == "table" and CopySaved(db) or {}
        _G.FluxLogisticsDB = db
    end
    return type(db) == "table" and db or nil
end

local function Store()
    if ns.state and ns.state.catalogBuildStore then
        return ns.state.catalogBuildStore
    end
    local db = Catalog.GetAccountDatabase(true)
    if not db then return end
    db.catalog = type(db.catalog) == "table" and db.catalog or {}
    db.catalog.characters = type(db.catalog.characters) == "table" and db.catalog.characters or {}
    local chars = db.catalog.characters
    local key = CharacterKey()
    chars[key] = chars[key] or { builds = {} }
    local builds = chars[key].builds
    local build = Build()
    builds[build] = builds[build] or { professions = {}, revision = 0 }
    return builds[build]
end

local function ProfStore()
    local store = Store()
    if not store then return end
    store.professions = store.professions or {}
    return store, store.professions
end

local function InventoryProfessions()
    local flux = rawget(_G, "Flux")
    local inv = flux and flux.Inventory
    return inv and inv.Professions or nil
end

function Catalog.IsForeignSession()
    local function foreign(api)
        if type(api) ~= "table" then return false end
        for _, method in ipairs(foreignSessionChecks) do
            if type(api[method]) == "function" then
                local ok, shown = pcall(api[method])
                if not ok or (issecretvalue and issecretvalue(shown)) or shown and shown ~= 0 then return true end
            end
        end
        return false
    end
    return foreign(_G) or foreign(rawget(_G, "C_TradeSkillUI"))
end

local function PositiveInteger(n)
    if issecretvalue and issecretvalue(n) then return end
    n = tonumber(n)
    return n and n > 0 and n < math.huge and n == math.floor(n) and n or nil
end

local function EqualValue(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for key, value in pairs(a) do
        if not EqualValue(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

local outputSideFields = {
    "refiningSideOutput", "transmutationSideOutput", "engineeringSideOutput", "gemHoardOpening", "transmutationOpening",
    "jewelcraftingResearch", "jewelcraftingContainerOpening", "inscriptionResearch", "pandariaMaterialResearch",
    "anniversaryCauldron", "sharedFeast", "discoveryCraftedItem", "spellclothEncounter", "wrathEpicGemQuest", "ammunitionMachine",
    "injectorKitUse",
    "reusableDeviceUse",
}

local function SameOutputSideEffects(a, b)
    for _, field in ipairs(outputSideFields) do
        if not EqualValue(a and a[field], b and b[field]) then return false end
    end
    return true
end

local function ItemIDFromLink(link)
    if type(link) ~= "string" or (issecretvalue and issecretvalue(link)) then return nil end
    return PositiveInteger(link:match("item:(%d+)"))
end

local function SpellIDFromRecipeLink(link)
    if type(link) ~= "string" or (issecretvalue and issecretvalue(link)) then return nil end
    return PositiveInteger(link:match("|Henchant:(%d+)"))
        or PositiveInteger(link:match("|Hspell:(%d+)"))
end

local function reagentOrder(a, b)
    return a.itemID < b.itemID
end

local function NormalizeReagents(rows)
    if type(rows) ~= "table" then return nil end
    local totals, reagents = {}, {}
    for _, r in ipairs(rows) do
        local id = PositiveInteger(r and r.itemID)
        local quantity = PositiveInteger(r and (r.quantity or r.count))
        if not id or not quantity then return nil end
        totals[id] = (totals[id] or 0) + quantity
    end
    for id, quantity in pairs(totals) do
        reagents[#reagents + 1] = { itemID = id, quantity = quantity }
    end
    table.sort(reagents, reagentOrder)
    return reagents
end

-- Native rows are private and already validated. Keep the first row for each
-- item so duplicate amounts are summed in the original slot order.
local function NormalizeNativeReagents(reagents)
    if not reagents or #reagents < 2 then return reagents end
    local first = reagents[1]
    local count, byItem = 1, {[first.itemID] = first}
    for index = 2, #reagents do
        local reagent = reagents[index]
        local existing = byItem[reagent.itemID]
        if existing then
            existing.quantity = existing.quantity + reagent.quantity
        else
            byItem[reagent.itemID] = reagent
            count = count + 1
            reagents[count] = reagent
        end
    end
    if count < #reagents then
        local compact = {}
        for index = 1, count do compact[index] = reagents[index] end
        reagents = compact
    end
    if count > 1 then table.sort(reagents, reagentOrder) end
    return reagents
end

local function Call(api, name, ...)
    if api and type(api[name]) == "function" then
        local ok, a, b, c, d = pcall(api[name], ...)
        if ok then return a, b, c, d end
    end
end

local function RecipeDescription(value)
    if not (issecretvalue and issecretvalue(value)) and type(value) == "string" and value:find("%S") then
        return value
    end
end

local ENCHANTING, RUNEFORGING = 333, 960
local enchantFamilies = {
    {names = {"Chest"}, example = 7420, slots = {INVTYPE_CHEST = true, INVTYPE_ROBE = true}},
    {names = {"Bracer", "Bracers", "Wrist"}, example = 7418, slots = {INVTYPE_WRIST = true}},
    {names = {"Glove", "Gloves", "Hands"}, example = 13887, slots = {INVTYPE_HAND = true}},
    {names = {"Cloak", "Cape", "Back"}, example = 13421, slots = {INVTYPE_CLOAK = true}},
    {names = {"Boot", "Boots", "Feet"}, example = 13644, slots = {INVTYPE_FEET = true}},
    {names = {"Shield", "Shields"}, example = 13378, slots = {INVTYPE_SHIELD = true}},
    {names = {"2H Weapon", "Two-Handed Weapon", "Staff"}, example = 7793, slots = {INVTYPE_2HWEAPON = true}},
    {names = {"Weapon", "Weapons"}, example = 7788, slots = {INVTYPE_WEAPON = true,
        INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_2HWEAPON = true}},
    {names = {"Ring", "Rings"}, slots = {INVTYPE_FINGER = true}},
    {names = {"Shoulder", "Shoulders"}, slots = {INVTYPE_SHOULDER = true}},
    {names = {"Leg", "Legs"}, slots = {INVTYPE_LEGS = true}},
    {names = {"Head", "Helm"}, slots = {INVTYPE_HEAD = true}},
    {names = {"Neck", "Necklace"}, slots = {INVTYPE_NECK = true}},
    {names = {"Belt", "Waist"}, slots = {INVTYPE_WAIST = true}},
    {names = {"Off-Hand", "Off Hand", "Offhand"}, slots = {INVTYPE_HOLDABLE = true, INVTYPE_SHIELD = true}},
}

local familiesByPrefix, familiesByCategoryName = {}, {}
local localizedFamilies, nativeEnchantCategories = {}, {}
for _, family in ipairs(enchantFamilies) do
    for _, name in ipairs(family.names) do
        familiesByPrefix["Enchant " .. name] = family.slots
        familiesByCategoryName[name .. " Enchants"] = family.slots
        familiesByCategoryName[name] = family.slots
    end
end

local function SpellName(id)
    return Call(C_Spell, "GetSpellName", id) or Call(_G, "GetSpellInfo", id)
end

local function EnchantPrefix(name)
    if type(name) == "string" and not (issecretvalue and issecretvalue(name)) then
        return name:match("^(.-) %- ") or name:match("^(.-) – ")
    end
end

local function ObserveEnchantFamilies(modern)
    local locale = GetLocale and GetLocale()
    local translated = locale and locale ~= "enUS" and locale ~= "enGB"
    for _, family in ipairs(enchantFamilies) do
        if translated and family.example then
            local prefix = EnchantPrefix(SpellName(family.example))
            if prefix then localizedFamilies[prefix] = family.slots end
        end
        if modern and family.example and (not family.slots.INVTYPE_2HWEAPON or family.slots.INVTYPE_WEAPON) then
            -- The known family refers to a native category, which remains the
            -- same even when the client presents it in a different language.
            local row = Call(C_TradeSkillUI, "GetRecipeInfo", family.example)
            local category = type(row) == "table" and PositiveInteger(row.categoryID)
            if category and row.isEnchantingRecipe == true then nativeEnchantCategories[category] = family.slots end
        end
    end
end

local function EnchantSlots(name, categoryID)
    local prefix = EnchantPrefix(name)
    local slots = prefix and (familiesByPrefix[prefix] or localizedFamilies[prefix])
    if slots then return slots end
    if not categoryID or categoryID == 0 then return end
    if nativeEnchantCategories[categoryID] then return nativeEnchantCategories[categoryID] end
    local category = Call(C_TradeSkillUI, "GetCategoryInfo", categoryID)
    slots = type(category) == "table" and type(category.name) == "string"
        and not (issecretvalue and issecretvalue(category.name))
        and familiesByCategoryName[category.name]
    if slots then nativeEnchantCategories[categoryID] = slots end
    return slots
end

local function CooldownTime()
    return PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
end

local function CooldownNumber(value)
    if issecretvalue and issecretvalue(value) then return end
    return type(value) == "number" and value > -math.huge and value < math.huge and value or nil
end

local function SpellInterval(spellID, charged)
    local method = charged and "GetSpellCharges" or "GetSpellCooldown"
    if C_Spell and type(C_Spell[method]) == "function" then
        local info = Call(C_Spell, method, spellID)
        if (issecretvalue and issecretvalue(info)) or type(info) ~= "table"
            or (canaccesstable and not canaccesstable(info)) then return end
        local active = info.isActive
        if (issecretvalue and issecretvalue(active)) or active == false then return end
        if charged then return info.cooldownStartTime, info.cooldownDuration, info.chargeModRate end
        local enabled, gcd = info.isEnabled, info.isOnGCD
        if issecretvalue and (issecretvalue(enabled) or issecretvalue(gcd)) then return end
        if enabled ~= false and gcd ~= true then return info.startTime, info.duration, info.modRate end
        return
    end
    local get = _G[method]
    if type(get) ~= "function" then return end
    local ok, a, b, c, d, e = pcall(get, spellID)
    if not ok then return end
    if charged then return c, d, e end
    if not (issecretvalue and issecretvalue(c)) and (c == true or type(c) == "number" and c > 0) then
        return a, b, d
    end
end

local function ReadCooldownDuration(spellID, seconds, dayCooldown, charged)
    spellID = PositiveInteger(spellID)
    if not spellID then return end
    local start, duration, rate = SpellInterval(spellID, charged)
    if not (issecretvalue and issecretvalue(rate)) then
        rate = rate == nil and 1 or CooldownNumber(rate)
        start, duration = CooldownNumber(start), CooldownNumber(duration)
        local clock = CooldownNumber(Call(_G, "GetTime"))
        if start and start ~= 0 and duration and duration > 0 and rate and rate > 0 and clock and start <= clock then
            local elapsedDuration = duration / rate
            -- Spell queries can report a GCD or a different shared timer. Use
            -- the interval only when it matches the native recipe deadline.
            if math.abs(elapsedDuration - (clock - start) - seconds) <= 2 then
                return math.ceil(math.max(elapsedDuration, seconds))
            end
        end
    end
    if dayCooldown == false and not charged then
        local baseMS = CooldownNumber(Call(_G, "GetSpellBaseCooldown", spellID))
        if baseMS and baseMS > 0 and baseMS / 1000 >= seconds then return math.ceil(baseMS / 1000) end
    end
end

-- Capture availability only from the owned native recipe, and retain the
-- observed next recharge in server time so other characters can show it.
local function CaptureCooldown(getCooldown, id, spellID)
    if type(getCooldown) ~= "function" then return {} end
    local ok, seconds, dayCooldown, charges, maxCharges = pcall(getCooldown, id)
    if not ok or issecretvalue and (issecretvalue(seconds) or issecretvalue(dayCooldown)
        or issecretvalue(charges) or issecretvalue(maxCharges)) then return {} end
    local timed = type(seconds) == "number" and seconds > 0 and seconds < math.huge
    local maximum = PositiveInteger(maxCharges)
    local limited = timed or dayCooldown == true or maximum ~= nil
    local now = limited and CooldownTime() or nil
    local expires = timed and now and math.ceil(now + seconds) or nil
    local limit
    if limited then
        maximum = maximum or 1
        if type(charges) == "number" and charges >= 0 and charges <= maximum and charges % 1 == 0 then
            limit = charges
        elseif maximum == 1 then
            limit = timed and 0 or 1
        end
    end
    local maxExecutions = limit
    if limited and not limit then maxExecutions = 0
    elseif limit == 0 and expires then maxExecutions = nil end
    return {
        cooldownUntil = (not limit or limit == 0) and expires or nil,
        cooldownRechargeAt = limit and limit > 0 and expires or nil,
        maxExecutions = maxExecutions,
        cooldownCharges = limit,
        maxCooldownCharges = maximum,
        sharedCooldownUnverified = limited or nil,
        cooldownSampled = true,
        cooldownObservedAt = limited and now or nil,
        cooldownDuration = timed and ReadCooldownDuration(spellID, seconds, dayCooldown, maximum > 1) or nil,
    }
end

local function ClassicTarget()
    return ns.target == "era" or ns.target == "anniversary" or ns.target == "classic"
end

local legacyFocusRange = setmetatable({}, {__mode = "k"})
local legacyRequirementNames = setmetatable({}, {__mode = "k"})

-- Representative items for named portable tools. A missing representative
-- cannot establish absence because the game can accept other items in its category.
local classicToolItems = {
    [9149] = {"Philosopher's Stone", 13, 14},
    [6219] = {"Arclight Spanner"},
    [10498] = {"Gyromatic Micro-Adjustor"},
    [5956] = {"Blacksmith Hammer", 16, 17},
    [2901] = {"Mining Pick", 16, 17},
    [7005] = {"Skinning Knife", 16, 17},
    [6218] = {"Runed Copper Rod"},
    [6339] = {"Runed Silver Rod"},
    [11130] = {"Runed Golden Rod"},
    [11145] = {"Runed Truesilver Rod"},
    [16207] = {"Runed Arcanite Rod"},
    [22461] = {"Runed Fel Iron Rod"},
    [22462] = {"Runed Adamantite Rod"},
    [22463] = {"Runed Eternium Rod"},
    [44452] = {"Runed Titanium Rod"},
    [20815] = {"Jeweler's Kit"},
    [20824] = {"Simple Grinder"},
    [4471] = {"Flint and Tinder"},
    [31080] = {"Mercurial Stone", 13, 14},
    [39505] = {"Virtuoso Inking Set"},
    [60223] = {"High-Powered Bolt Gun"},
}
local burningCrusadeRods = {6218, 6339, 11130, 11145, 16207, 22461, 22462, 22463}
local rodRankByItem = {}
for rank, itemID in ipairs(burningCrusadeRods) do rodRankByItem[itemID] = rank end
-- The Mists Army Knife tooltip identifies these tools. Its gathering skill
-- bonuses do not establish that it substitutes for either gathering tool.
local mistsArmyKnifeTools = {[5956] = true, [6219] = true, [10498] = true}
local localizedToolItems, localizedToolNames = {}, {}

local function ClassicToolName(id)
    if not localizedToolNames[id] then
        local label = Call(C_Item, "GetItemNameByID", id)
        if type(label) ~= "string" then label = Call(C_Item, "GetItemInfo", id) end
        if type(label) ~= "string" then label = Call(_G, "GetItemInfo", id) end
        if not (issecretvalue and issecretvalue(label)) and type(label) == "string" and label ~= "" then
            localizedToolNames[id], localizedToolItems[label] = label, id
        end
    end
    return localizedToolNames[id]
end

local function EnglishToolNames()
    local locale = Call(_G, "GetLocale")
    return not locale or locale == "enUS" or locale == "enGB"
end

local function ClassicToolID(name)
    local id = localizedToolItems[name]
    if id then return id end
    local english = EnglishToolNames()
    for itemID, tool in pairs(classicToolItems) do
        if english and tool[1] == name then return itemID end
        if ClassicToolName(itemID) == name then return itemID end
    end
end

local function CarriedItemCount(id)
    if C_Item and type(C_Item.GetItemCount) == "function" then
        return Call(C_Item, "GetItemCount", id, false, false, false, false)
    end
    return Call(_G, "GetItemCount", id, false, false, false)
end

local function IsCarriedToolItem(id, slots)
    if PositiveInteger(CarriedItemCount(id)) then return true end
    local equipped = Call(C_Item, "IsEquippedItem", id)
    if not (issecretvalue and issecretvalue(equipped)) and equipped == true then return true end
    for index = 2, #slots do
        if PositiveInteger(Call(_G, "GetInventoryItemID", "player", slots[index])) == id then return true end
    end
    return false
end

local equipSlotsByInventoryType = {
    [1] = {1}, [4] = {4}, [5] = {5}, [12] = {13, 14}, [13] = {16, 17},
    [17] = {16}, [20] = {5}, [21] = {16}, [22] = {17}, [23] = {17},
}

local function ReadExactEquippedTool(item, inventoryType)
    local equipped = Call(C_Item, "IsEquippedItem", item)
    if not (issecretvalue and issecretvalue(equipped)) and type(equipped) == "boolean" then return equipped end
    local slots = equipSlotsByInventoryType[inventoryType]
    if not slots or type(GetInventoryItemID) ~= "function" then return end
    local incomplete = false
    for _, slot in ipairs(slots) do
        local ok, id = pcall(GetInventoryItemID, "player", slot)
        if not ok or (issecretvalue and issecretvalue(id))
            or (id ~= nil and (type(id) ~= "number" or (id ~= 0 and not PositiveInteger(id)))) then
            incomplete = true
        elseif id == item then return true end
    end
    if not incomplete then return false end
end

local function ReadExactToolAvailability(tool)
    local incomplete = false
    for _, item in ipairs(tool.items) do
        local count = CarriedItemCount(item)
        local known = not (issecretvalue and issecretvalue(count)) and type(count) == "number"
        local present, absent = known and PositiveInteger(count) ~= nil, known and count == 0
        local equipment = tool.equipment and tool.equipment[item]
        if equipment and not present then
            local equipped = ReadExactEquippedTool(item, equipment)
            present, absent = equipped == true, absent and equipped == false
        end
        if present and not (tool.uncertain and tool.uncertain[item]) then return true end
        if not absent then incomplete = true end
    end
    if not incomplete then return false end
end

local function IsClassicToolCarried(id, recipeID)
    local slots = classicToolItems[id]
    if IsCarriedToolItem(id, slots) then return true end
    local rodRank = rodRankByItem[id]
    -- Mists tooltips confirm these legacy rods can serve as the lower Runed Copper Rod.
    local mistsCopperRod = ns.target == "classic" and id == 6218
    if rodRank and (ns.target == "anniversary" or mistsCopperRod) then
        for rank = rodRank + 1, #burningCrusadeRods do
            if IsCarriedToolItem(burningCrusadeRods[rank], slots) then return true end
        end
    end
    if ns.target == "classic" then
        if rodRank then
            return IsCarriedToolItem(44452, slots) or (mistsCopperRod and IsCarriedToolItem(52723, slots))
        end
        if mistsArmyKnifeTools[id] then return IsCarriedToolItem(40772, slots) end
        local alchemy = ns.CraftOutputLegacy
        if id == 9149 and alchemy and alchemy.IsTransmutationSpellID and alchemy.IsTransmutationSpellID(recipeID) then
            return IsCarriedToolItem(13503, slots) or IsCarriedToolItem(75274, slots)
        end
    end
    return false
end

local function ClassicRecipeSkillLine(recipe)
    local skill = recipe.professionSkillLineID
    if not skill and not recipe.legacySpellID and ns.Clients and ns.Clients.ProfessionSkillLineID then
        skill = ns.Clients.ProfessionSkillLineID(recipe.professionId, recipe.professionName)
    end
    return skill
end

local function ExactClassicTools(recipe)
    local data = ns.ClassicToolRequirements
    if not recipe or not data then return end
    local skill = ClassicRecipeSkillLine(recipe)
    local build = PositiveInteger(ns.state and ns.state.clientBuild)
    if skill == ENCHANTING and recipe.outputKind == "enchant" and not recipe.legacySpellID then
        return data.ForEnchant(ns.target, build, recipe.legacyEnchantName or recipe.name, recipe.legacyFingerprint, SpellName)
    end
    return data.ForRecipe(ns.target, build, recipe.legacySpellID, skill, recipe.outputItemID, recipe.legacyFingerprint)
end

local function ExactClassicStation(recipe)
    local data = ns.ClassicStationRequirements
    if not recipe or not data or recipe.legacy ~= true then return end
    return data.ForRecipe(ns.target, PositiveInteger(ns.state and ns.state.clientBuild), recipe.legacySpellID,
        ClassicRecipeSkillLine(recipe), recipe.outputItemID, recipe.legacyFingerprint, Call(_G, "GetLocale"))
end

local function AddClassicStation(requirements, recipe)
    local focus, name, spell = ExactClassicStation(recipe)
    if not focus then return requirements end
    local match
    for _, requirement in ipairs(requirements or {}) do
        if requirement.name == name then
            if match then return requirements end
            match = requirement
        end
    end
    if match then
        match.stationID, match.stationSpellID = focus, spell
        return requirements
    end
    requirements = requirements or {}
    requirements[#requirements + 1] = {name = name, stationID = focus, stationSpellID = spell, proximityUnchecked = true}
    return requirements
end

local function ReadClassicFallbacks(requirements, recipeID, legacyCraft, exactRecipe)
    if not ClassicTarget() then return requirements end
    if legacyCraft then
        if not Catalog.IsActiveCraftEnchanting(_G.CraftFrame) then return requirements end
    elseif Catalog.IsForeignSession() then return requirements end
    local exact = ExactClassicTools(exactRecipe)
    local observed = exact and {}
    for _, requirement in ipairs(requirements or {}) do
        if exact or requirement.met == nil then
            local id = ClassicToolID(requirement.name)
            local tool = exact and exact[id]
            if tool then observed[id] = true end
            if id and requirement.met == nil then
                local available
                if tool then available = ReadExactToolAvailability(tool)
                elseif IsClassicToolCarried(id, recipeID) then available = true end
                if available ~= nil then
                    requirement.met, requirement.proximityUnchecked = available, nil
                end
            end
        end
    end
    if exact then
        local omitted = {}
        for id in pairs(exact) do
            if not observed[id] then omitted[#omitted + 1] = id end
        end
        table.sort(omitted)
        for _, id in ipairs(omitted) do
            local name = EnglishToolNames() and classicToolItems[id][1] or ClassicToolName(id)
            if name then
                local available = ReadExactToolAvailability(exact[id])
                requirements = requirements or {}
                requirements[#requirements + 1] = {name = name, met = available,
                    proximityUnchecked = available == nil or nil}
            end
        end
    end
    return AddClassicStation(requirements, exactRecipe)
end

local function RequirementFlag(value)
    if issecretvalue and issecretvalue(value) then return end
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
end

local function RequirementEvidenceValue(value)
    if issecretvalue and issecretvalue(value) then return "restricted" end
    local kind = type(value)
    if kind == "boolean" or kind == "number" then
        return kind .. " " .. tostring(value)
    end
    if kind == "string" then return kind .. " " .. value:sub(1, 80):gsub("[%c|]", " ") end
    return kind
end

local function ReadLegacyRequirements(getter, index, recipeID, verify, evidence)
    local function CollectTools(ok, ...)
        if verify and not verify() then return nil, false end
        if not ok then
            if evidence then evidence.status = "error" end
            return nil, true
        end
        if evidence then evidence.status = "read" end
        local requirements = {}
        local fields = select("#", ...)
        for field = 1, fields, 2 do
            local name, available = select(field, ...)
            if not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= "" then
                if evidence then
                    evidence.rows[#evidence.rows + 1] = {name = name, flag = RequirementEvidenceValue(available)}
                end
                local met = RequirementFlag(available)
                local unchecked
                if not (issecretvalue and issecretvalue(available)) then
                    local missing = available == false or available == 0 or available == nil and field < fields
                    if missing or available == 1 then
                        local key = recipeID and (tostring(recipeID) .. ":" .. name)
                        local seen = legacyFocusRange[getter]
                        if missing then
                            met = false
                            if verify and not evidence and key and available ~= false then
                                seen = seen or {}
                                seen[key] = true
                                legacyFocusRange[getter] = seen
                            end
                        -- A static numeric marker alone cannot establish that a station is in range.
                        elseif available == 1 and not (key and seen and seen[key]) then
                            met, unchecked = nil, true
                        end
                    end
                end
                requirements[#requirements + 1] = {name = name, met = met, proximityUnchecked = unchecked}
            end
        end
        return requirements, true
    end
    if type(getter) ~= "function" then return nil, not verify or verify() end
    return CollectTools(pcall(getter, index))
end

local function ReadModernRequirements(recipeID, evidence)
    local getter = C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements
    if type(getter) ~= "function" then return end
    if not recipeID then
        if evidence then evidence.status = "noSpell" end
        return
    end
    local ok, nativeRequirements = pcall(getter, recipeID)
    if not ok then
        if evidence then evidence.status = "error" end
        return
    end
    if issecretvalue and issecretvalue(nativeRequirements)
        or type(nativeRequirements) == "table" and canaccesstable and not canaccesstable(nativeRequirements) then
        if evidence then evidence.status = "restricted" end
        return
    end
    if type(nativeRequirements) ~= "table" then
        if evidence then evidence.status = "noResult" end
        return
    end
    if evidence then evidence.status = "read" end
    local requirements = {}
    for _, requirement in ipairs(nativeRequirements) do
        local name = type(requirement) == "table" and requirement.name
        if not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= "" then
            local kind = requirement.type
            if evidence then
                evidence.rows[#evidence.rows + 1] = {name = name, flag = RequirementEvidenceValue(requirement.met),
                    kind = RequirementEvidenceValue(kind)}
            end
            if issecretvalue and issecretvalue(kind) then kind = nil end
            requirements[#requirements + 1] = {name = name, met = RequirementFlag(requirement.met), kind = kind}
        end
    end
    return requirements
end

local function ReadRequirements(recipeID, legacyIndex, legacyCraft, legacyIdentity, verify, evidence, exactRecipe)
    local nativeSpellID = recipeID
    -- Some owned Classic rows omit the spell link while the installed recipe data identifies it exactly.
    if not nativeSpellID and legacyIndex and verify and C_TradeSkillUI
        and type(C_TradeSkillUI.GetRecipeRequirements) == "function" then
        local _, _, stationSpellID = ExactClassicStation(exactRecipe)
        if stationSpellID and verify() then nativeSpellID = stationSpellID end
    end
    local modern = ReadModernRequirements(nativeSpellID, evidence and evidence.modern)
    if not legacyIndex then return modern end
    local getter = not legacyCraft and GetTradeSkillTools or legacyCraft and GetCraftSpellFocus
    local legacy, valid = ReadLegacyRequirements(getter, legacyIndex, recipeID or legacyIdentity, verify,
        evidence and evidence.legacy)
    if not valid then return nil, false end
    if not legacy then return ReadClassicFallbacks(modern, recipeID, legacyCraft, exactRecipe), true end
    if not modern then return ReadClassicFallbacks(legacy, recipeID, legacyCraft, exactRecipe), true end
    local byName = {}
    for _, requirement in ipairs(legacy) do byName[requirement.name] = requirement end
    for _, requirement in ipairs(modern) do
        local entry = byName[requirement.name]
        if not entry then legacy[#legacy + 1] = requirement
        else
            entry.kind = requirement.kind
            if requirement.met ~= nil then entry.met, entry.proximityUnchecked = requirement.met, nil end
        end
    end
    return ReadClassicFallbacks(legacy, recipeID, legacyCraft, exactRecipe), true
end

-- Keep previously observed names while a current result is nil, empty or partial.
-- Cached availability can never confirm a current requirement.
function Catalog.ReconcileRequirements(live, known)
    local requirements, seen, unverified = {}, {}, false
    for _, requirement in ipairs(live or {}) do
        seen[requirement.name] = true
        requirements[#requirements + 1] = requirement
        if requirement.met == nil and not requirement.proximityUnchecked then unverified = true end
    end
    for _, requirement in ipairs(known or {}) do
        if type(requirement.name) == "string" and requirement.name ~= "" and not seen[requirement.name] then
            seen[requirement.name], unverified = true, true
            requirements[#requirements + 1] = {name = requirement.name, kind = requirement.kind}
        end
    end
    return #requirements > 0 and requirements or live, unverified
end

local function reconcileLegacyRequirementNames(owner, identity, live, remember)
    if not owner or not identity then return live end
    local recipes = legacyRequirementNames[owner]
    local known = recipes and recipes[identity]
    if remember and live and #live > 0 then
        if not recipes then
            recipes = {}
            legacyRequirementNames[owner] = recipes
        end
        if not known then
            known = {byName = {}, names = {}}
            recipes[identity] = known
        end
        for _, requirement in ipairs(live) do
            if not known.byName[requirement.name] then
                known.byName[requirement.name] = true
                known.names[#known.names + 1] = {name = requirement.name, kind = requirement.kind}
            end
        end
    end
    -- Names are shared with the executor. Only the current native read supplies availability.
    if known then return (Catalog.ReconcileRequirements(live, known.names)) end
    return live
end

local function ApplyRequirements(result, requirements)
    result.requirements = requirements
    for _, requirement in ipairs(requirements or {}) do
        if requirement.met == false then result.requirementsMet = false; break end
    end
    return result
end

function Catalog.ReadConstraints(recipeID, legacyIndex, legacyCraft, legacyIdentity, exactRecipe, verify)
    local result
    if legacyCraft then
        result = CaptureCooldown(_G.GetCraftCooldown, legacyIndex, recipeID)
    elseif legacyIndex then
        result = CaptureCooldown(_G.GetTradeSkillCooldown, legacyIndex, recipeID)
    else
        return ApplyRequirements(CaptureCooldown(C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown, recipeID, recipeID),
            ReadRequirements(recipeID))
    end
    local owner = legacyCraft and _G.CraftFrame or not legacyCraft and _G.TradeSkillFrame
    local live = ReadRequirements(recipeID, legacyIndex, legacyCraft, legacyIdentity, verify, nil, exactRecipe)
    return ApplyRequirements(result, reconcileLegacyRequirementNames(owner, legacyIdentity or recipeID, live))
end

local function ReagentChoices(schematic)
    local types = Enum and Enum.CraftingReagentType
    local slotTypes = Enum and Enum.TradeskillSlotDataType
    local choices = { { reagents = {} } }
    for index, slot in ipairs(schematic.reagentSlotSchematics) do
        local basic = not types or slot.reagentType == nil or slot.reagentType == types.Basic
        if basic or slot.required == true then
            local quantity = PositiveInteger(slot.quantityRequired)
            local slotIndex = PositiveInteger(slot.slotIndex) or index
            if not quantity or (type(slot.variableQuantities) == "table" and next(slot.variableQuantities)) then
                return nil, L.variableReagents
            end
            local options, seen = {}, {}
            for _, reagent in ipairs(slot.reagents or {}) do
                local id = PositiveInteger(reagent.itemID)
                if not id then
                    return nil, L.nonItemReagents
                end
                if not seen[id] then options[#options + 1] = id; seen[id] = true end
            end
            if #options == 0 then return nil, L.slotsLoading end
            if #options > 1 and slotTypes and slot.dataSlotType ~= slotTypes.ModifiedReagent then
                return nil, L.alternateSlotUnsupported
            end
            if #choices * #options > 128 then
                return nil, L.reagentLimit
            end
            if #options == 1 then
                local id = options[1]
                for _, choice in ipairs(choices) do
                    local reagents = choice.reagents
                    reagents[#reagents + 1] = { itemID = id, quantity = quantity, slotIndex = slotIndex }
                end
            else
                table.sort(options)
                local expanded = {}
                for _, choice in ipairs(choices) do
                    for _, id in ipairs(options) do
                        local reagents = {}
                        for i, reagent in ipairs(choice.reagents) do reagents[i] = reagent end
                        reagents[#reagents + 1] = { itemID = id, quantity = quantity, slotIndex = slotIndex }
                        expanded[#expanded + 1] = { reagents = reagents }
                    end
                end
                choices = expanded
            end
        end
    end
    return choices
end

function Catalog.GetSupersedingRank(info, recipeID)
    if type(info) ~= "table"
        or info.recipeID ~= recipeID or info.learned ~= true or not PositiveInteger(info.nextRecipeID) then return end
    local highest = Call(Professions, "GetHighestLearnedRecipe", info)
    local highestID = type(highest) == "table" and highest.learned == true and PositiveInteger(highest.recipeID)
    if not highestID or highestID == recipeID then return end
    -- A partial rank chain can stop before the input rank. Only a positive
    -- higher learned rank makes the exact lower recipe unavailable.
    local currentRank = PositiveInteger(Call(Professions, "GetRecipeRank", info))
    local highestRank = PositiveInteger(Call(Professions, "GetRecipeRank", highest))
    if currentRank and highestRank and highestRank > currentRank then return highestID end
end

local function ResolveOutput(recipe, options)
    return ns.CraftOutput and ns.CraftOutput.Resolve(recipe, options)
end

function Catalog.CurrentClientBuild()
    return PositiveInteger(ns.state and ns.state.clientBuild) or PositiveInteger(select(2, Call(_G, "GetBuildInfo")))
end

local function MissingStockYield(recipe, rawMin, rawMax)
    if (issecretvalue and (issecretvalue(rawMin) or issecretvalue(rawMax)))
        or (rawMin ~= nil and rawMax ~= nil) or Catalog.IsForeignSession() then return end
    local output = ns.CraftOutput
    if output and output.ReadMissingStockYield then
        local minimum, maximum = output.ReadMissingStockYield(recipe, rawMin, rawMax)
        if minimum then return minimum, maximum, Catalog.CurrentClientBuild() end
    end
end

function Catalog.WithCurrentStockYield(recipe)
    if type(recipe) ~= "table" or recipe.stockYieldClientBuild == nil
        or recipe.stockYieldClientBuild == Catalog.CurrentClientBuild() then return recipe end
    local stale = {}
    for key, value in pairs(recipe) do stale[key] = value end
    stale.stockYieldClientBuild, stale.outputProfile = nil, nil
    stale.baseOutputMin, stale.baseOutputMax = nil, nil
    stale.yield, stale.yieldMin, stale.yieldMax = nil, nil, nil
    stale.completeness, stale.blocker = "partial", L.missingOutput
    return stale
end

local function IsLocationRecipe(recipe, professionID)
    return ns.CraftOutput and ns.CraftOutput.IsLocationRecipe(recipe, professionID)
end

local function IsVariableRecipe(recipe, professionID)
    local output = ns.CraftOutput
    return output and output.IsVariableRecipe and output.IsVariableRecipe(recipe, professionID)
end

local function IsVariableRecipeID(id)
    local output = ns.CraftOutput
    return output and output.IsVariableRecipeID and output.IsVariableRecipeID(id)
end

local function IsVariableReceiptID(id)
    if issecretvalue and issecretvalue(id) then return end
    local spellID = PositiveInteger(id)
    if not spellID and type(id) == "string" then
        spellID = PositiveInteger(id:match("^legacy:spell:(%d+)$")
            or id:match("^quality:([1-9]%d*):[1-9]%d*$") or id:match("^level:([1-9]%d*):[1-9]%d*$"))
    end
    return spellID and IsVariableRecipeID(spellID)
end

local function ApplyOutputProfile(recipe, profile)
    if not profile then return recipe end
    recipe.baseOutputMin, recipe.baseOutputMax = profile.baseOutputMin, profile.baseOutputMax
    recipe.yield, recipe.yieldMin = profile.outputMin, profile.outputMin
    recipe.yieldMax = profile.possibleOutputMax or profile.outputMax
    recipe.outputProfile = profile
    return recipe
end

local function WithoutFixedVariableOutput(recipe, professionID)
    local output = ns.CraftOutput
    local spellID = recipe.learned ~= false and output and output.VariableRecipeID
        and output.VariableRecipeID(recipe, professionID)
    local previous = recipe.outputProfile
    if not spellID and previous and previous.source == "gem-perfection" then
        spellID = PositiveInteger(previous.recipeID)
    end
    if not spellID then return recipe end
    local fixed = recipe.completeness == "complete" and recipe.characterKey == CharacterKey()
        and output and output.GetGuaranteedVariableRecipeOutput and output.GetGuaranteedVariableRecipeOutput(recipe)
    if fixed then
        if EqualValue(recipe.outputProfile, fixed) then return recipe end
        local copy = {}
        for key, value in pairs(recipe) do copy[key] = value end
        return ApplyOutputProfile(copy, fixed)
    end
    local legacyIdentity = recipe.legacy and not PositiveInteger(recipe.legacySpellID) and spellID or nil
    if recipe.outputKind == "special" and recipe.completeness == "partial" and recipe.blocker == L.nativeOnly
        and recipe.variableOutputRecipeID == legacyIdentity
        and not (recipe.outputItemID or recipe.outputLink or recipe.outputProfile or recipe.yield or recipe.yieldMin
            or recipe.yieldMax or recipe.baseOutputMin or recipe.baseOutputMax or recipe.reagentChoices
            or recipe.nativePreview or recipe.enchantSlots) then return recipe end
    local copy = {}
    for key, value in pairs(recipe) do copy[key] = value end
    copy.outputItemID, copy.outputLink, copy.outputProfile = nil, nil, nil
    copy.yield, copy.yieldMin, copy.yieldMax, copy.baseOutputMin, copy.baseOutputMax = nil, nil, nil, nil, nil
    copy.reagentChoices, copy.nativePreview, copy.enchantSlots = nil, nil, nil
    copy.outputKind, copy.completeness, copy.blocker = "special", "partial", L.nativeOnly
    copy.variableOutputRecipeID = legacyIdentity
    return copy
end

local function WithoutOperationProfile(profile, preservePerks)
    local generic = {}
    for key, value in pairs(profile) do generic[key] = value end
    generic.observedOperation, generic.baselineOperation = nil, nil
    generic.temporaryStats, generic.temporaryStatsVerified = nil, nil
    generic.chance, generic.bonusPossible, generic.bonusApplicable = nil, nil, nil
    generic.extraMin, generic.extraMax, generic.possibleOutputMax, generic.bonusUnitsModifiers = nil, nil, nil, nil
    generic.bonusKnown = false
    if preservePerks then
        local perks = {}
        if type(profile.bonusUnitsModifiers) == "table" then
            for _, modifier in ipairs(profile.bonusUnitsModifiers) do
                if type(modifier) == "table" and modifier.kind == "profession-perk" then perks[#perks + 1] = modifier end
            end
        end
        if #perks > 0 then generic.bonusUnitsModifiers = perks end
    end
    return generic
end

function Catalog.StoredOutputProfile(profile, recipeID)
    if type(profile) ~= "table" or profile.source ~= "multicraft" then return profile end
    if profile.observedOperation == true and profile.baselineOperation ~= true then
        -- Older saved stats came from whichever allocation was open in the native window.
        return WithoutOperationProfile(profile)
    end
    local modern = ns.CraftOutputModern
    if profile.temporaryStats or modern and modern.HasTemporaryOutputStats and modern.HasTemporaryOutputStats(recipeID)
        and (profile.bonusKnown == true or profile.observedOperation == true or profile.chance ~= nil)
        and profile.temporaryStatsVerified ~= true then
        return WithoutOperationProfile(profile, true)
    end
    return profile
end

local function WithoutUnscopedOperation(recipe)
    local profile = Catalog.StoredOutputProfile(recipe.outputProfile, recipe.recipeID or recipe.id)
    if profile == recipe.outputProfile then return recipe end
    local clean = {}
    for key, value in pairs(recipe) do clean[key] = value end
    clean.outputProfile = profile
    clean.yieldMax = profile.outputMax or recipe.yieldMax
    return clean
end

local function ModernConstraints(recipeID, info, enchant)
    local constraints = Catalog.ReadConstraints(recipeID)
    constraints.canCreateMultiple = info.canCreateMultiple ~= false
    if info.disabled == true or not enchant and info.craftable == false then
        constraints.requirementsMet = false
        constraints.blockedReason = info.disabledReason or L.missingRequirements
    end
    return constraints
end

local function ModernProfessionScope(recipeID)
    local profession = Call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeID)
    if (issecretvalue and issecretvalue(profession)) or type(profession) ~= "table"
        or (canaccesstable and not canaccesstable(profession)) then return end
    local skillLine = PositiveInteger(profession.professionID)
    return PositiveInteger(profession.parentProfessionID) or skillLine, skillLine
end

function Catalog.ReadModernRecipe(recipeID, professionID, knownInfo, readOperation)
    local api = C_TradeSkillUI
    local info = knownInfo or Call(api, "GetRecipeInfo", recipeID)
    if type(info) ~= "table" or info.learned ~= true or (info.recipeID and info.recipeID ~= recipeID) then
        return nil, L.recipeUnavailable
    end
    local parent, skillLine = ModernProfessionScope(recipeID)
    if not parent then return nil, L.missingProfession end
    if parent and parent ~= professionID then return nil, L.differentProfession end
    local schematic = Call(api, "GetRecipeSchematic", recipeID, false)
    local recipeTypes = Enum and Enum.TradeskillRecipeType
    local enchant = not (info.isDummyRecipe or info.isGatheringRecipe or info.isSalvageRecipe or info.isRecraft)
        and not (type(schematic) == "table" and schematic.isRecraft)
        and (info.isEnchantingRecipe == true or (recipeTypes and recipeTypes.Enchant ~= nil
            and type(schematic) == "table" and schematic.recipeType == recipeTypes.Enchant))
    local result = { info = info, schematic = schematic, enchant = enchant == true or nil,
        professionSkillLineID = skillLine,
        supersededByRecipeID = Catalog.GetSupersedingRank(info, recipeID) }
    result.variableOutput = IsVariableRecipe(recipeID, parent) or nil
    result.targetedSalvage = info.isSalvageRecipe == true and not (info.isRecraft or info.isDummyRecipe)
        and not (type(schematic) == "table" and schematic.isRecraft) or nil
    if result.variableOutput or result.targetedSalvage then
        result.enchant, result.special, result.blocker = nil, true, L.nativeOnly
        result.constraints = ModernConstraints(recipeID, info)
        return result
    end
    if enchant then
        result.enchantSlots = EnchantSlots(info.name, PositiveInteger(info.categoryID))
        result.description = RecipeDescription(Call(api, "GetRecipeDescription", recipeID, {}))
    end
    if type(schematic) ~= "table" or type(schematic.reagentSlotSchematics) ~= "table" then
        result.loading = true
        result.blocker = L.schematicLoading
        return result
    end
    if #schematic.reagentSlotSchematics == 0 and Call(api, "HasNoReagentCost", recipeID) ~= true then
        result.loading = true
        result.blocker = L.emptyReagents
        return result
    end
    if not enchant then
        result.minYield = PositiveInteger(schematic.quantityMin)
        result.maxYield = PositiveInteger(schematic.quantityMax)
        local output = Call(api, "GetRecipeOutputItemData", recipeID)
        local outputLink = type(output) == "table" and output.hyperlink
        local outputLinkItemID = ItemIDFromLink(outputLink)
        result.outputItemID = PositiveInteger(schematic.outputItemID)
            or (type(output) == "table" and (PositiveInteger(output.itemID) or outputLinkItemID))
        if not result.outputItemID or outputLinkItemID ~= result.outputItemID then
            outputLink = Call(api, "GetRecipeItemLink", recipeID)
            local linkItemID = ItemIDFromLink(outputLink)
            result.outputItemID = result.outputItemID or linkItemID
            if linkItemID ~= result.outputItemID then outputLink = nil end
        end
        result.outputLink = outputLink
    end
    result.qualityOutput = info.supportsQualities == true
        or (type(info.qualityItemIDs) == "table" and #info.qualityItemIDs > 1)
    if enchant then
        result.minYield, result.maxYield = 1, 1
        result.choices, result.blocker = ReagentChoices(schematic)
    elseif info.isDummyRecipe or info.isGatheringRecipe or info.isEnchantingRecipe
        or info.isSalvageRecipe or info.isRecraft or schematic.isRecraft
        or (Enum and Enum.TradeskillRecipeType and schematic.recipeType ~= nil
            and schematic.recipeType ~= Enum.TradeskillRecipeType.Item) then
        result.special = true
        result.blocker = L.nativeOnly
    elseif result.qualityOutput or info.supportsCraftingStats == true
        and (ns.target ~= "retail" or info.supportsQualities ~= false) then
        result.blocker = L.qualityVariant
        if ns.enchantingTarget == "retail" and result.outputItemID and result.minYield and result.maxYield
            and result.maxYield >= result.minYield then
            local choices = ReagentChoices(schematic)
            result.nativePreview = choices and NormalizeReagents(choices[1].reagents)
        end
    elseif (tonumber(info.unlockedRecipeLevel) or 0) > 1 then
        result.blocker = L.levelVariant
    else
        if result.outputItemID and (not result.minYield or not result.maxYield)
            and PositiveInteger(schematic.recipeID) == recipeID then
            local minimum, maximum, build = MissingStockYield({
                recipeID = recipeID, outputItemID = result.outputItemID,
                outputKind = "item", professionId = professionID, professionSkillLineID = result.professionSkillLineID},
                schematic.quantityMin, schematic.quantityMax)
            if minimum then result.minYield, result.maxYield, result.stockYieldClientBuild = minimum, maximum, build end
        end
        if result.outputItemID and result.minYield and result.maxYield and result.maxYield >= result.minYield then
            result.choices, result.blocker = ReagentChoices(schematic)
        else
            result.blocker = L.missingOutput
        end
    end
    if result.outputItemID and result.minYield and not enchant and not result.special then
        result.outputProfile = ResolveOutput({recipeID = recipeID, outputItemID = result.outputItemID,
            outputKind = "item", professionId = professionID, professionSkillLineID = result.professionSkillLineID,
            baseOutputMin = result.minYield,
            baseOutputMax = result.maxYield, info = info},
            {recipeInfo = info, schematic = schematic, skipOperation = not readOperation})
        local profile = result.outputProfile
        if profile then
            if profile.source == "silas" then profile.source = "recipe-rank" end
            if not profile.source and info.supportsCraftingStats == true and schematic.hasCraftingOperationInfo ~= false
                and type(api.GetCraftingOperationInfo) == "function" then
                profile.source, profile.bonusKnown, profile.possibleOutputMax = "multicraft", false, nil
            end
            local sample = activeOutputSample
            if not readOperation and profile.source == "multicraft" and sample and sample.id == recipeID
                and sample.professionId == professionID and sample.professionSkillLineID == result.professionSkillLineID
                and sample.outputItemID == result.outputItemID
                and sample.actor == CharacterKey() and sample.build == Build()
                and sample.profile.dailySideOutput == profile.dailySideOutput
                and SameOutputSideEffects(sample.profile, profile)
                and sample.profile.outputMin == profile.outputMin
                and sample.profile.baseOutputMin == profile.baseOutputMin and sample.profile.baseOutputMax == profile.baseOutputMax then
                profile = sample.profile
                result.outputProfile = profile
            end
            result.minYield = profile.outputMin
            result.maxYield = profile.possibleOutputMax or profile.outputMax
        end
    end
    result.constraints = ModernConstraints(recipeID, info, enchant)
    return result
end

local function Fingerprint(outputItemID, minYield, maxYield, reagents)
    if not PositiveInteger(outputItemID) or not PositiveInteger(minYield)
        or not PositiveInteger(maxYield) or type(reagents) ~= "table" then
        return nil
    end
    local parts = { tostring(outputItemID), tostring(minYield), tostring(maxYield) }
    for _, r in ipairs(reagents) do
        parts[#parts + 1] = tostring(r.itemID) .. "x" .. tostring(r.quantity)
    end
    return table.concat(parts, ":")
end

local function EnchantFingerprint(reagents)
    if type(reagents) ~= "table" then return end
    local parts = {"enchant"}
    for _, reagent in ipairs(reagents) do
        parts[#parts + 1] = tostring(reagent.itemID) .. "x" .. tostring(reagent.quantity)
    end
    return table.concat(parts, ":")
end

local function IsEnchantingName(name)
    if type(name) ~= "string" or issecretvalue and issecretvalue(name) then return false end
    local learned = SpellName(7411)
    if not (issecretvalue and issecretvalue(learned)) and name == learned then return true end
    if not GetLocale or GetLocale() == "enUS" or GetLocale() == "enGB" then return name == "Enchanting" end
    return false
end

function Catalog.ReadClassicCraftEnchanting(professions)
    local confirmed = type(CraftIsEnchanting) == "function"
    if confirmed then
        local mode = Call(_G, "CraftIsEnchanting")
        if (issecretvalue and issecretvalue(mode)) or (mode ~= true and mode ~= 1) then return false end
    end
    local name, rank, maximum = Call(_G, "GetCraftDisplaySkillLine")
    if issecretvalue and issecretvalue(name) then return confirmed or nil end
    if not name or name == "" then
        name, rank, maximum = Call(_G, "GetCraftName"), nil, nil
        if issecretvalue and issecretvalue(name) then return confirmed or nil end
    end
    if type(name) ~= "string" or name == "" then
        name = confirmed and SpellName(7411) or nil
        if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then name = nil end
        rank, maximum = nil, nil
    end
    if issecretvalue and (issecretvalue(rank) or issecretvalue(maximum)) then rank, maximum = nil, nil end
    if confirmed or IsEnchantingName(name) then return true, name, rank, maximum end
    local listProfessions = ns.Clients and ns.Clients.ListProfessions
    if name and (professions or listProfessions) then
        for _, profession in ipairs(professions or listProfessions()) do
            if profession.id == ENCHANTING and name == profession.name then return true, name, rank, maximum end
        end
    end
    return nil, name, rank, maximum
end

local function LegacyEnchantData(name, outputLink, recipeLink)
    local slots = EnchantSlots(name)
    local enchantLink = type(outputLink) == "string" and not (issecretvalue and issecretvalue(outputLink))
        and outputLink:match("|Henchant:(%d+)")
    local spellID = PositiveInteger(enchantLink) or SpellIDFromRecipeLink(recipeLink)
    if not ItemIDFromLink(outputLink) and (slots or enchantLink) then return slots, spellID, true end
end

local function LegacyGroups(craft)
    if not ClassicTarget() then return end
    local count = craft and GetNumCrafts or GetNumTradeSkills
    local info = craft and GetCraftInfo or GetTradeSkillInfo
    if not (count and info) then return end
    local groups, group, subgroup = {}, nil, nil
    local groupOrder, subgroupOrder = 0, 0
    for index = 1, (PositiveInteger(count()) or 0) do
        local name, second, third = info(index)
        local kind = craft and third or second
        if type(name) == "string" and name ~= "" then
            if kind == "header" or kind == "subheader" and not group then
                group, subgroup = name, nil
                groupOrder, subgroupOrder = groupOrder + 1, 0
            elseif kind == "subheader" then
                subgroup, subgroupOrder = name, subgroupOrder + 1
            elseif group then
                groups[index] = {group, subgroup, groupOrder, subgroup and subgroupOrder or nil}
            end
        end
    end
    return groups
end

local function ClassifyLegacyRecipe(recipe, group)
    if group then
        recipe.classicGroup, recipe.classicSubgroup = group[1], group[2]
        recipe.classicGroupOrder, recipe.classicSubgroupOrder = group[3], group[4]
    end
    return recipe
end

local function ClassicTradeSourceChanging()
    local classic = ns.ClassicProfessions
    return classic and classic.IsTradeSourceChanging and classic.IsTradeSourceChanging()
end

local function RuneforgingOpen()
    local owner, classic = _G.TradeSkillFrame, ns.ClassicProfessions
    local clients = ns.Clients
    if not (ns.target == "classic" and clients and clients.ProfessionSkillLineID
        and owner and owner.IsVisible and owner:IsVisible())
        or (classic and classic.GetActiveOwner and classic.GetActiveOwner() ~= owner)
        or Catalog.IsForeignSession() or ClassicTradeSourceChanging() then return false end
    local name = Call(_G, "GetTradeSkillLine")
    local id = Call(clients, "CurrentProfessionID", nil, owner)
    return clients.ProfessionSkillLineID(id, name) == RUNEFORGING
end

local function LegacyRow(index, knownProfession)
    index = PositiveInteger(index)
    if not index or not GetTradeSkillInfo then return nil end
    local name, kind, available, _, alternate = GetTradeSkillInfo(index)
    if not name or kind == "header" or kind == "subheader" then return nil end
    local outputLink = GetTradeSkillItemLink and GetTradeSkillItemLink(index)
    local outputItemID = ItemIDFromLink(outputLink)
    local rawMin, rawMax = Call(_G, "GetTradeSkillNumMade", index)
    local qtyMin = PositiveInteger(rawMin)
    local qtyMax = PositiveInteger(rawMax or qtyMin)
    local stockYieldClientBuild
    local reagents, reagentCount = {}, nil
    if not (GetTradeSkillNumReagents and GetTradeSkillReagentInfo and GetTradeSkillReagentItemLink) then
        reagents = nil
    else
        reagentCount = GetTradeSkillNumReagents(index)
        if type(reagentCount) ~= "number" or (issecretvalue and issecretvalue(reagentCount)) then return nil end
        for reagentIndex = 1, reagentCount do
            local _, _, count = GetTradeSkillReagentInfo(index, reagentIndex)
            local link = GetTradeSkillReagentItemLink(index, reagentIndex)
            local id = ItemIDFromLink(link)
            count = PositiveInteger(count)
            if not id or not count then
                reagents = nil
                break
            end
            reagents[#reagents + 1] = { itemID = id, quantity = count }
        end
        reagents = NormalizeNativeReagents(reagents)
    end
    local recipeLink = Call(_G, "GetTradeSkillRecipeLink", index)
    local recipeSpellID = SpellIDFromRecipeLink(recipeLink)
    if (not qtyMin or rawMax == nil) and outputItemID and recipeSpellID and not ClassicTradeSourceChanging() then
        local clients = ns.Clients
        local profession = knownProfession or Call(clients, "CurrentProfessionID", nil, _G.TradeSkillFrame)
        if profession then
            -- In the open personal book, these difficulty colors identify acquired recipes.
            -- MissingStockYield excludes linked and other foreign profession sessions.
            local owner = _G.TradeSkillFrame
            local learned = owner and owner.IsVisible and owner:IsVisible()
                and (kind == "optimal" or kind == "medium" or kind == "easy" or kind == "trivial")
            local minimum, maximum, build = MissingStockYield({
                legacy = true, legacySpellID = recipeSpellID, outputItemID = outputItemID,
                outputKind = "item", professionId = profession, professionName = Call(_G, "GetTradeSkillLine"),
                learned = learned or nil,
            }, rawMin, rawMax)
            if minimum then qtyMin, qtyMax, stockYieldClientBuild = minimum, maximum, build end
        end
    end
    local runeSpellID
    if not outputItemID and type(GetTradeSkillItemLink) == "function" and reagentCount == 0
        and not (issecretvalue and (issecretvalue(alternate) or issecretvalue(outputLink)))
        and type(alternate) == "string" and alternate:find("%S") and RuneforgingOpen() then
        local outputSpellID = SpellIDFromRecipeLink(outputLink)
        if (outputLink == nil or outputLink == "" or outputSpellID)
            and (not recipeSpellID or not outputSpellID or recipeSpellID == outputSpellID) then
            runeSpellID = recipeSpellID or outputSpellID
        end
    end
    local enchantSlots, enchantSpell, enchant
    if not runeSpellID and not outputItemID and IsEnchantingName(Call(_G, "GetTradeSkillLine")) then
        enchantSlots, enchantSpell, enchant = LegacyEnchantData(name, outputLink, recipeLink)
    end
    if runeSpellID then qtyMin, qtyMax = nil, nil
    elseif enchant then qtyMin, qtyMax = 1, 1 end
    return {
        name = name,
        description = enchant and RecipeDescription(Call(_G, "GetTradeSkillDescription", index)) or nil,
        outputLink = outputLink,
        legacy = true,
        difficulty = kind,
        canSkillUp = kind == "optimal" or kind == "medium" or kind == "easy",
        outputItemID = outputItemID,
        yieldMin = qtyMin,
        yieldMax = qtyMax,
        stockYieldClientBuild = stockYieldClientBuild,
        reagents = reagents,
        enchant = enchant,
        enchantSlots = enchantSlots,
        nativeRuneforge = runeSpellID ~= nil or nil,
        legacySpellID = runeSpellID or enchantSpell or recipeSpellID,
        legacyFingerprint = runeSpellID and ("runeforge:" .. runeSpellID)
            or enchant and EnchantFingerprint(reagents) or Fingerprint(outputItemID, qtyMin, qtyMax, reagents),
    }, available
end

local function CraftEnchantUnlinkedID(name, fingerprint)
    return "legacy:craft:" .. name .. ":" .. fingerprint
end

local function CraftEnchantAliasKey(recipe)
    if not (recipe and recipe.legacyCraft and recipe.learned == true and recipe.completeness == "complete"
        and recipe.outputKind == "enchant" and recipe.professionId == ENCHANTING
        and type(recipe.name) == "string" and recipe.name ~= ""
        and type(recipe.legacyFingerprint) == "string" and type(recipe.reagents) == "table" and #recipe.reagents > 0) then return end
    local spell = PositiveInteger(recipe.legacySpellID)
    local id = spell and "legacy:spell:" .. spell or CraftEnchantUnlinkedID(recipe.name, recipe.legacyFingerprint)
    if id == recipe.id then return recipe.name .. "\n" .. recipe.legacyFingerprint end
end

local function CraftEnchant(index, skipConstraints)
    local name, subName, kind, available = Call(_G, "GetCraftInfo", index)
    if (issecretvalue and (issecretvalue(name) or issecretvalue(kind))) or type(name) ~= "string"
        or not kind or kind == "header" or kind == "subheader" then return end
    local link = Call(_G, "GetCraftItemLink", index)
    local slots, spellID, enchant = LegacyEnchantData(name, link, Call(_G, "GetCraftRecipeLink", index))
    if not enchant then return end
    local count = Call(_G, "GetCraftNumReagents", index)
    if type(count) ~= "number" or count < 0 then return end
    local reagents = {}
    for reagentIndex = 1, count do
        local _, _, amount = Call(_G, "GetCraftReagentInfo", index, reagentIndex)
        local id = ItemIDFromLink(Call(_G, "GetCraftReagentItemLink", index, reagentIndex))
        amount = PositiveInteger(amount)
        if not id or not amount then return end
        reagents[#reagents + 1] = {itemID = id, quantity = amount}
    end
    reagents = NormalizeNativeReagents(reagents)
    local signature = EnchantFingerprint(reagents)
    local nativeName
    if type(subName) == "string" and not (issecretvalue and issecretvalue(subName)) and subName ~= "" then
        nativeName, name = name, name .. " (" .. subName .. ")"
    end
    local id = spellID and "legacy:spell:" .. spellID or CraftEnchantUnlinkedID(name, signature)
    local constraints = not skipConstraints and Catalog.ReadConstraints(spellID, index, true, id)
    return {
        id = id,
        legacy = true, legacyCraft = true, legacySpellID = spellID, legacyFingerprint = signature, legacyEnchantName = nativeName,
        name = name, description = RecipeDescription(Call(_G, "GetCraftDescription", index)),
        outputKind = "enchant", enchantSlots = slots, professionId = ENCHANTING,
        professionName = select(2, Catalog.ReadClassicCraftEnchanting()), icon = Call(_G, "GetCraftIcon", index),
        yield = 1, yieldMin = 1, yieldMax = 1, learned = true, completeness = "complete",
        reagents = reagents, constraints = constraints, difficulty = kind,
        canSkillUp = kind == "optimal" or kind == "medium" or kind == "easy",
        characterKey = CharacterKey(), build = Build(),
    }, available
end

local function CraftEnchantingOpen()
    return CraftFrame and CraftFrame.IsVisible and CraftFrame:IsVisible()
        and Catalog.ReadClassicCraftEnchanting() == true
end

function Catalog.IsActiveCraftEnchanting(owner)
    if not (ClassicTarget() and owner and owner == _G.CraftFrame and CraftEnchantingOpen()) then return false end
    local classic = ns.ClassicProfessions
    return not (classic and classic.GetActiveOwner) or classic.GetActiveOwner() == owner
end

local function matchesLegacyProfession(recipe)
    if ClassicTradeSourceChanging() then return false end
    if recipe.professionName and GetTradeSkillLine then
        local openName = GetTradeSkillLine()
        if openName ~= recipe.professionName and not (ns.Clients and tonumber(recipe.professionId)
            and ns.Clients.CurrentProfessionID(nil, _G.TradeSkillFrame) == tonumber(recipe.professionId)) then return false end
    end
    return true
end

local function matchesLegacyOutput(minimum, maximum, profile)
    return minimum == profile.baseOutputMin and maximum == profile.baseOutputMax
        or minimum == profile.outputMin and (maximum == profile.outputMax or maximum == profile.possibleOutputMax)
end

local function isCorrectedLegacyOutput(minimum, maximum, profile)
    return profile and (profile.masteryQuestID or profile.adjustedLegacyCount)
        and not matchesLegacyOutput(minimum, maximum, profile)
        and matchesLegacyOutput(minimum / 2, maximum / 2, profile)
end

local function matchesLegacyRow(recipe, rowIndex, row)
    row = row or LegacyRow(rowIndex)
    if not row then return end
    if recipe.nativeRuneforge or row.nativeRuneforge then
        if recipe.nativeRuneforge == true and row.nativeRuneforge == true and recipe.legacySpellID == row.legacySpellID
            and recipe.legacyFingerprint == row.legacyFingerprint then return "exact" end
        return
    end
    if PositiveInteger(recipe.legacySpellID) and IsVariableRecipe(recipe) then
        local expected, current = recipe.reagents, row.reagents
        if row.legacySpellID ~= recipe.legacySpellID or type(expected) ~= "table" or not current
            or #expected == 0 or #expected ~= #current then return end
        for index, reagent in ipairs(current) do
            local previous = expected[index]
            if type(previous) ~= "table" or reagent.itemID ~= previous.itemID
                or reagent.quantity ~= previous.quantity then return end
        end
        return "exact"
    end
    if type(recipe.legacyFingerprint) ~= "string" then return end
    if recipe.legacySpellID then
        if recipe.legacySpellID ~= row.legacySpellID then return end
    elseif recipe.name ~= row.name then return end
    if recipe.legacyFingerprint == row.legacyFingerprint then return "exact" end

    -- Check the full ingredient fingerprint before comparing observations of a perk or output hook.
    if not row.legacyFingerprint or not row.outputItemID or row.outputItemID ~= recipe.outputItemID then return end
    local oldMin, oldMax = recipe.legacyFingerprint:match("^%d+:(%d+):(%d+)")
    oldMin, oldMax = PositiveInteger(oldMin), PositiveInteger(oldMax)
    if not oldMin or not oldMax or recipe.legacyFingerprint ~= Fingerprint(row.outputItemID, oldMin, oldMax, row.reagents) then return end
    if PositiveInteger(recipe.legacySpellID) and recipe.outputKind == "item" and row.yieldMin == oldMin then
        return "alternate-yield"
    end
    row.professionId, row.professionName = recipe.professionId, recipe.professionName
    row.professionSkillLineID = recipe.professionSkillLineID
    local profile = ResolveOutput(row)
    if not profile then return end
    local base, minimum, maximum = profile.fixedBase, row.yieldMin, row.yieldMax
    if base and minimum == maximum and oldMin == oldMax
        and (minimum == base and oldMin == base + 1 or minimum == base + 1 and oldMin == base) then
        return "alternate-yield"
    end

    -- Legacy output already recognizes corrected doubled observations from AlchemyOutputFix.
    local corrected = isCorrectedLegacyOutput(minimum, maximum, profile)
    if corrected and matchesLegacyOutput(oldMin, oldMax, profile) then return "alternate-yield" end
    local previous = recipe.outputProfile
    if previous and previous.masteryQuestID == profile.masteryQuestID
        and previous.baseOutputMin == profile.baseOutputMin and previous.baseOutputMax == profile.baseOutputMax
        and isCorrectedLegacyOutput(oldMin, oldMax, previous)
        and (corrected or matchesLegacyOutput(minimum, maximum, profile)) then
        return "alternate-yield"
    end
end

function Catalog.MatchLegacyLive(recipe, rowIndex)
    if type(recipe) ~= "table" or recipe.legacy ~= true then return false end
    if recipe.nativeRuneforge then
        local index = PositiveInteger(rowIndex)
        return index ~= nil and Catalog.ResolveLive(recipe) == index
    end
    return matchesLegacyProfession(recipe) and matchesLegacyRow(recipe, rowIndex) ~= nil
end

-- Returns a fresh row index only after unique identity matching.
function Catalog.ResolveLive(recipe)
    if type(recipe) ~= "table" then return nil, L.missingRecipe end
    if recipe.nativeRuneforge then
        if Catalog.IsForeignSession() then return nil, L.ownProfession end
        if not recipe.legacy or recipe.legacyCraft or not RuneforgingOpen() then return nil, L.notVisible end
        local count = PositiveInteger(Call(_G, "GetNumTradeSkills"))
        if not count then return nil, L.notVisible end
        local found
        for index = 1, count do
            local row = LegacyRow(index)
            if row and row.legacySpellID == recipe.legacySpellID then
                if found then return nil, L.ambiguous end
                found = index
            end
        end
        if found and matchesLegacyRow(recipe, found) == "exact" and RuneforgingOpen()
            and Call(_G, "GetNumTradeSkills") == count then return found end
        return nil, L.notVisible
    end
    if recipe.legacyCraft then
        if not Catalog.IsActiveCraftEnchanting(_G.CraftFrame) then
            return nil, Catalog.IsForeignSession() and L.ownProfession or L.closed
        end
        local found
        for i = 1, (Call(_G, "GetNumCrafts") or 0) do
            local row = CraftEnchant(i, true)
            if row and row.id == recipe.id and row.legacyFingerprint == recipe.legacyFingerprint then
                if found then return nil, L.ambiguous end
                found = i
            end
        end
        return found, not found and L.notVisible or nil
    end
    if Catalog.IsForeignSession() then return nil, L.ownProfession end
    if not recipe.legacy then
        local api = rawget(_G, "C_TradeSkillUI")
        if not (api and type(api.GetRecipeInfo) == "function") then
            return nil, L.modernUnavailable
        end
        local id = PositiveInteger(recipe.recipeID or recipe.id)
        if not id then return nil, L.missingRecipeID end
        local ok, info = pcall(api.GetRecipeInfo, id)
        if not ok or type(info) ~= "table" or info.learned ~= true then
            return nil, L.notLearned
        end
        return id
    end
    if not (GetNumTradeSkills and GetTradeSkillInfo) then
        return nil, L.closed
    end
    if not matchesLegacyProfession(recipe) then return nil, L.notVisible end
    local found, alternate, multipleAlternates
    for i = 1, (GetNumTradeSkills() or 0) do
        local match = matchesLegacyRow(recipe, i)
        if match == "exact" then
            if found then return nil, L.ambiguous end
            found = i
        elseif match == "alternate-yield" then
            multipleAlternates = alternate ~= nil
            alternate = i
        end
    end
    if found then return found end
    if multipleAlternates then return nil, L.ambiguous end
    return alternate, not alternate and L.notVisible or nil
end

function Catalog.ReadLegacyOutput(recipe, index)
    if ClassicTradeSourceChanging() then return end
    local row = index and LegacyRow(index)
    if not row or not row.outputItemID or not row.yieldMin then return end
    row.professionId, row.professionName = recipe.professionId, recipe.professionName
    row.professionSkillLineID = recipe.professionSkillLineID
    return ResolveOutput(row)
end

function Catalog.ReadLiveRequirements(recipe, legacyIndex, evidence)
    if recipe.legacyCraft then
        local owner = _G.CraftFrame
        if not Catalog.IsActiveCraftEnchanting(owner) then return end
        local function verify()
            if not Catalog.IsActiveCraftEnchanting(owner) then return false end
            local row = legacyIndex and CraftEnchant(legacyIndex, true)
            return row and row.id == recipe.id and row.legacyFingerprint == recipe.legacyFingerprint
        end
        if not verify() then legacyIndex = Catalog.ResolveLive(recipe) end
        if not legacyIndex then return end
        local live, valid = ReadRequirements(recipe.legacySpellID, legacyIndex, true, recipe.id, verify, evidence, recipe)
        if valid then return reconcileLegacyRequirementNames(owner, recipe.id, live, not evidence), legacyIndex end
        return
    end
    if Catalog.IsForeignSession() then return end
    if not recipe.legacy then
        local id = PositiveInteger(recipe.recipeID or recipe.id)
        if id then return ReadRequirements(id) end
        return
    end
    local owner = _G.TradeSkillFrame
    if not legacyIndex or not Catalog.MatchLegacyLive(recipe, legacyIndex) then legacyIndex = Catalog.ResolveLive(recipe) end
    if not legacyIndex then return end
    local live, valid = ReadRequirements(recipe.legacySpellID, legacyIndex, false, recipe.id, function()
        return owner == _G.TradeSkillFrame and not Catalog.IsForeignSession() and Catalog.MatchLegacyLive(recipe, legacyIndex)
    end, evidence, recipe)
    if valid then return reconcileLegacyRequirementNames(owner, recipe.id, live, not evidence), legacyIndex end
end

function Catalog.ReadLinkedRequirements(index)
    if PositiveInteger(index) and Catalog.IsForeignSession() and not ClassicTradeSourceChanging() then
        return (ReadLegacyRequirements(GetTradeSkillTools, index))
    end
end

local function KnownProfessions(includeSecondary)
    if ns.Clients and ns.Clients.ListProfessions then return ns.Clients.ListProfessions(includeSecondary) end
    local out = {}
    if not (GetProfessions and GetProfessionInfo) then return out end
    local count = select("#", GetProfessions())
    local indices = { GetProfessions() }
    for slot = 1, count do
        local index = indices[slot]
        if index then
            local name, _, rank, maxRank, _, _, skillLineID = GetProfessionInfo(index)
            if name then
                out[#out + 1] = {id = PositiveInteger(skillLineID), name = name, index = index,
                    rank = PositiveInteger(rank), maxRank = PositiveInteger(maxRank)}
            end
        end
    end
    return out
end

function Catalog.KnownProfessions()
    return KnownProfessions()
end

local function ObserveProfessionRoster(store, known)
    local roster = {}
    for _, profession in ipairs(known) do
        local id, name = PositiveInteger(profession.id), profession.name
        if id and not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= "" then
            roster[id] = name
        end
    end
    -- Some clients briefly report no professions during login or a skill switch.
    if not next(roster) then return end
    local previous = type(store.networkProfessions) == "table" and store.networkProfessions or {}
    local changed
    for id, name in pairs(roster) do
        if previous[id] ~= name then changed = true; break end
    end
    if not changed then
        for id in pairs(previous) do
            if not roster[id] then changed = true; break end
        end
    end
    if not changed then return end
    store.networkProfessions = roster
    store.networkRevision = (store.networkRevision or 0) + 1
    if ns.Emit then ns:Emit("CATALOG_CHANGED") end
end

local foreverComprehension = 3012
local foreverComprehensionRecipes = {1302508, 1309973, 1309965, 1310029, 1310030}

local function OpenForeverComprehension(known, owner)
    if ns.target ~= "forever" or not ns.Clients or not ns.Clients.CurrentProfessionID
        or ns.Clients.CurrentProfessionID(known, owner) ~= foreverComprehension then return end
    local api = C_TradeSkillUI
    if (api and api.IsDataSourceChanging and Call(api, "IsDataSourceChanging") ~= false)
        or (Professions and Professions.InLocalCraftingMode
            and Call(Professions, "InLocalCraftingMode") ~= true) then return end
    for _, method in ipairs({"GetChildProfessionInfo", "GetBaseProfessionInfo"}) do
        local info = Call(api, method)
        if not (issecretvalue and issecretvalue(info)) and type(info) == "table"
            and (not canaccesstable or canaccesstable(info))
            and PositiveInteger(info.professionID) == foreverComprehension then
            local name = info.professionName
            if not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= "" then
                return {id = foreverComprehension, name = name,
                    rank = PositiveInteger(info.skillLevel), maxRank = PositiveInteger(info.maxSkillLevel)}
            end
        end
    end
end

local function OpenOwnProfession(known, owner)
    local craft = (not owner or owner == _G.CraftFrame) and Catalog.IsActiveCraftEnchanting(_G.CraftFrame)
    if not craft and Catalog.IsForeignSession() then return nil, L.ownProfession end
    if owner and owner == _G.CraftFrame and not craft then return nil, L.readyProfession end
    local id, name
    if ns.Clients and ns.Clients.CurrentProfessionID then
        id = ns.Clients.CurrentProfessionID(known, owner)
        if id == ENCHANTING and craft then
            local _, title, rank, maximum = Catalog.ReadClassicCraftEnchanting()
            return {id = id, name = title, rank = rank, maxRank = maximum}
        end
        if id and ns.target ~= "forever" and ns.enchantingTarget ~= "retail" and GetTradeSkillLine then
            name = GetTradeSkillLine()
        end
    elseif ns.enchantingTarget == "retail" then
        local native = _G.ProfessionsFrame
        local page = native and native.CraftingPage
        local api = C_TradeSkillUI
        if not (page and page.IsVisible and page:IsVisible() and api)
            or Call(api, "IsDataSourceChanging") == true
            or (api.IsTradeSkillReady and Call(api, "IsTradeSkillReady") ~= true) then return nil, L.stillLoading end
        local info = Call(api, "GetBaseProfessionInfo")
        id = type(info) == "table" and PositiveInteger(info.professionID)
        if not id then
            info = Call(api, "GetChildProfessionInfo")
            id = type(info) == "table" and (PositiveInteger(info.parentProfessionID) or PositiveInteger(info.professionID))
        end
    elseif C_TradeSkillUI and type(C_TradeSkillUI.GetBaseProfessionInfo) == "function" then
        if type(C_TradeSkillUI.IsTradeSkillReady) == "function"
            and not C_TradeSkillUI.IsTradeSkillReady() then return nil, L.stillLoading end
        local info = Call(C_TradeSkillUI, "GetBaseProfessionInfo")
        id = type(info) == "table" and PositiveInteger(info.professionID)
    elseif GetTradeSkillLine and GetNumTradeSkills and (GetNumTradeSkills() or 0) > 0 then
        name = GetTradeSkillLine()
    end
    for _, profession in ipairs(known) do
        if profession.id and (profession.id == id or (not id and name and name == profession.name)) then
            if name and name ~= profession.name then
                return {id = profession.id, skillLineID = profession.skillLineID, name = name,
                    rank = profession.rank, maxRank = profession.maxRank}
            end
            return profession
        end
    end
    return nil, L.readyProfession
end

local function ObservedLegacyRecipe(index, live, open, skipConstraints, captureOwnedOutput)
    if not live or not (live.legacySpellID or live.legacyFingerprint) then return end
    local id = live.legacySpellID and "legacy:spell:" .. live.legacySpellID
        or "legacy:fp:" .. open.id .. ":" .. live.legacyFingerprint
    local complete = live.legacyFingerprint ~= nil
    local recipe = {
        id = id,
        legacy = true,
        legacySpellID = live.legacySpellID,
        legacyFingerprint = live.legacyFingerprint,
        nativeRuneforge = live.nativeRuneforge,
        professionId = open.id,
        professionName = open.name,
        professionSkillLineID = open.skillLineID,
        name = live.name,
        description = live.description,
        outputKind = live.enchant and "enchant" or live.outputItemID and "item" or "special",
        enchantSlots = live.enchantSlots,
        outputItemID = live.outputItemID,
        outputLink = live.outputLink,
        yield = live.yieldMin,
        yieldMin = live.yieldMin,
        yieldMax = live.yieldMax,
        stockYieldClientBuild = live.stockYieldClientBuild,
        reagents = live.reagents or {},
        difficulty = live.difficulty,
        canSkillUp = live.canSkillUp,
        constraints = not skipConstraints and Catalog.ReadConstraints(live.legacySpellID, index, false, id) or nil,
        completeness = complete and "complete" or "partial",
        blocker = live.nativeRuneforge and L.nativeOnly or not complete and L.incompleteRecipe or nil,
    }
    if live.nativeRuneforge then return recipe end
    if IsVariableRecipe(recipe) then
        return captureOwnedOutput and recipe or WithoutFixedVariableOutput(recipe)
    end
    if recipe.outputKind == "item" and live.yieldMin then
        return ApplyOutputProfile(recipe, ResolveOutput(recipe))
    end
    return recipe
end

local function LegacyRecipe(row, open)
    local index = PositiveInteger(row.recipeID)
    local live = index and LegacyRow(index, open.id)
    if not live then return end
    local outputItemID = row.outputItemID or ItemIDFromLink(row.outputLink)
    local reagents = NormalizeReagents(row.reagents)
    local signature
    if live.enchant and open.id == ENCHANTING and not outputItemID then
        signature = EnchantFingerprint(reagents)
        if not row.reagents and row.name == live.name then signature = live.legacyFingerprint end
    else
        signature = Fingerprint(outputItemID, row.quantityMin, row.quantityMax, reagents)
    end
    if signature ~= live.legacyFingerprint or (not signature and live.name ~= row.name) then
        -- Cached legacy rows can have changed indices after search or filter changes.
        return
    end
    return ObservedLegacyRecipe(index, live, open, nil, true)
end

local function ClassicTradeRowsAvailable()
    if not ClassicTarget() or ClassicTradeSourceChanging() then return false end
    local owner = _G.TradeSkillFrame
    return owner and owner.IsVisible and owner:IsVisible() and type(GetNumTradeSkills) == "function"
        and type(GetTradeSkillLine) == "function" and type(GetTradeSkillInfo) == "function"
end

local function ObserveClassicTradeRows(open, actor, build)
    if not ClassicTradeRowsAvailable() or Catalog.IsForeignSession()
        or GetTradeSkillLine() ~= open.name then return end
    local count = PositiveInteger(GetNumTradeSkills())
    if not count then return end
    local groups = LegacyGroups(false)
    local recipes, observedRows = {}, {}
    for index = 1, count do
        local live, available = LegacyRow(index, open.id)
        local recipe = ObservedLegacyRecipe(index, live, open, nil, true)
        if recipe then
            ClassifyLegacyRecipe(recipe, groups and groups[index])
            recipe.professionId, recipe.professionName = open.id, open.name
            recipe.characterKey, recipe.build, recipe.learned = actor, build, true
            recipe.observationSource = "native"
            recipe = WithoutFixedVariableOutput(recipe)
            -- Item or reagent links can still be loading when the native frame opens.
            recipe.loading = recipe.completeness ~= "complete" or nil
            recipes[#recipes + 1] = recipe
            observedRows[#observedRows + 1] = {recipe = recipe, index = index, available = available, live = live}
        end
    end
    if not ClassicTradeRowsAvailable() or GetTradeSkillLine() ~= open.name or GetNumTradeSkills() ~= count
        or Catalog.IsForeignSession() then return end
    return recipes, observedRows, count
end

local function ModernRecipe(row, open, knownInfo)
    local id = PositiveInteger(row.recipeID)
    if not id then return nil end
    local live = Catalog.ReadModernRecipe(id, open.id, knownInfo)
    if not live then return nil end
    local info = live.info
    local variableOutput = live.variableOutput or live.targetedSalvage
    return ApplyOutputProfile({
        id = id,
        recipeID = id,
        name = info.name or row.name,
        description = live.description,
        professionSkillLineID = live.professionSkillLineID,
        outputKind = live.enchant and "enchant" or live.outputItemID and not live.special and "item" or "special",
        targetedSalvage = live.targetedSalvage,
        outputItemID = not live.enchant and not variableOutput and (live.outputItemID or PositiveInteger(row.outputItemID)) or nil,
        outputLink = not live.enchant and not variableOutput and (live.outputLink
            or (ItemIDFromLink(row.outputLink) == live.outputItemID and row.outputLink or nil)) or nil,
        enchantSlots = live.enchantSlots,
        icon = info.icon,
        yield = live.minYield,
        yieldMin = live.minYield,
        yieldMax = live.maxYield,
        stockYieldClientBuild = live.stockYieldClientBuild,
        reagents = live.choices and NormalizeReagents(live.choices[1].reagents)
            or NormalizeReagents(row.reagents) or {},
        reagentChoices = live.choices,
        nativePreview = live.nativePreview,
        constraints = live.constraints or {},
        supersededByRecipeID = live.supersededByRecipeID,
        difficulty = info.relativeDifficulty,
        canSkillUp = info.canSkillUp,
        numSkillUps = PositiveInteger(info.numSkillUps),
        maxTrivialLevel = PositiveInteger(info.maxTrivialLevel),
        categoryID = info.categoryID,
        completeness = live.choices and "complete" or "partial",
        blocker = live.blocker,
        -- Only incomplete loading reads may preserve the previous qualified shape.
        loading = live.loading,
    }, live.outputProfile)
end

local function NormalizeRow(row, open, completeness, actor, build, knownInfo)
    if type(row) ~= "table" or row.learned == false then return nil end
    if row.legacy then
        if row.skillName ~= open.name then return nil end
    elseif tonumber(row.skillLineID) ~= open.id
        and (row.skillLineID ~= nil or row.skillName ~= open.name) then
        return nil
    end
    local recipe
    if row.legacy then recipe = LegacyRecipe(row, open)
    else recipe = ModernRecipe(row, open, knownInfo) end
    if not recipe then return nil end
    recipe.professionId = open.id
    recipe.professionName = open.name
    recipe.characterKey = actor
    recipe.build = build
    recipe.learned = true
    recipe.observationSource = completeness or "cached"
    return row.legacy and WithoutFixedVariableOutput(recipe) or recipe
end

function Catalog.GetNativePrioritySelection(frame, skipConstraints)
    if frame and frame == _G.CraftFrame then
        if not Catalog.IsActiveCraftEnchanting(frame) then return end
        local index = PositiveInteger(Call(_G, "GetCraftSelectionIndex"))
        local recipe = index and CraftEnchant(index, skipConstraints)
        return ENCHANTING, recipe, (select(2, Catalog.ReadClassicCraftEnchanting()))
    end
    if Catalog.IsForeignSession() then return end
    local native = _G.ProfessionsFrame
    if native and frame == native.CraftingPage then
        local api = C_TradeSkillUI
        if Call(api, "IsDataSourceChanging") == true
            or (api and api.IsTradeSkillReady and Call(api, "IsTradeSkillReady") ~= true) then return end
        local base = Call(api, "GetBaseProfessionInfo")
        local id = type(base) == "table" and PositiveInteger(base.professionID)
        local profession = type(base) == "table" and base.professionName
        local form = frame.SchematicForm
        local info = Call(form, "GetRecipeInfo", form)
        local recipeID = type(info) == "table" and info.learned == true and not info.isRecraft
            and PositiveInteger(info.recipeID)
        if recipeID then
            local skill = Call(api, "GetProfessionInfoByRecipeID", recipeID)
            local parent = type(skill) == "table" and (PositiveInteger(skill.parentProfessionID)
                or PositiveInteger(skill.professionID))
            if parent and (not id or parent == id) then
                local special = IsVariableRecipe(recipeID, parent) or info.isEnchantingRecipe or info.isGatheringRecipe
                    or info.isSalvageRecipe or info.isDummyRecipe
                local schematic = form and form.recipeSchematic
                local outputItemID
                if not special and type(schematic) == "table" and not (issecretvalue and issecretvalue(schematic))
                    and (not canaccesstable or canaccesstable(schematic))
                    and not (issecretvalue and (issecretvalue(schematic.recipeID) or issecretvalue(schematic.isRecraft)))
                    and not schematic.isRecraft and (not schematic.recipeID or schematic.recipeID == recipeID) then
                    outputItemID = PositiveInteger(schematic.outputItemID)
                end
                return parent, {id = recipeID, name = info.name, professionId = parent, outputKind = special and "special" or "item",
                    outputItemID = outputItemID or nil},
                    profession or skill.professionName
            end
        end
        return id, nil, profession
    end
    local open = OpenOwnProfession(KnownProfessions(), frame)
    if not open then return end
    local index = PositiveInteger(Call(_G, "GetTradeSkillSelectionIndex"))
    local row = index and LegacyRow(index, open.id)
    local recipe = row and ObservedLegacyRecipe(index, row, open, skipConstraints)
    return open.id, recipe, open.name
end

function Catalog.ProbeClassicRequirements(owner)
    if not (ClassicTarget() and owner and owner.IsVisible and owner:IsVisible()) then return end
    local activeOwner = ns.ClassicProfessions and ns.ClassicProfessions.GetActiveOwner
    if activeOwner and activeOwner() ~= owner then return end
    local craft = owner == _G.CraftFrame
    if not craft and owner ~= _G.TradeSkillFrame then return end
    local selectionAPI = craft and "GetCraftSelectionIndex" or "GetTradeSkillSelectionIndex"
    local index = PositiveInteger(Call(_G, selectionAPI))
    if not index then return end
    local _, recipe = Catalog.GetNativePrioritySelection(owner, true)
    if not (recipe and recipe.legacy) then return end
    local sample = {
        name = recipe.name, recipeId = recipe.id, index = index,
        outputItemID = recipe.outputItemID, legacySpellID = recipe.legacySpellID,
        legacy = {name = craft and "GetCraftSpellFocus" or "GetTradeSkillTools", status = "unavailable", rows = {}},
        modern = {name = "C_TradeSkillUI.GetRecipeRequirements", status = "unavailable", rows = {}},
    }
    local requirements, matched = Catalog.ReadLiveRequirements(recipe, index, sample)
    if matched ~= index or Call(_G, selectionAPI) ~= index or not owner:IsVisible()
        or activeOwner and activeOwner() ~= owner then return end
    sample.requirements = requirements
    return sample
end

local function NativeEnchantRecipeIDs(info)
    local api, ids, seen = C_TradeSkillUI, {}, {}
    local function append(source)
        for _, raw in ipairs(type(source) == "table" and source or {}) do
            local id = PositiveInteger(raw)
            if id and not seen[id] then
                seen[id] = true
                ids[#ids + 1] = id
            end
        end
    end
    append(Call(api, "GetAllRecipeIDs"))
    append(Call(api, "GetFilteredRecipeIDs"))
    if info.profession ~= nil then
        local skillLine = PositiveInteger(info.professionID)
        if skillLine then append(Call(api, "GetProfessionSpells", info.profession, skillLine)) end
        if skillLine ~= ENCHANTING then
            append(Call(api, "GetProfessionSpells", info.profession, ENCHANTING))
        end
    end
    return ids
end

function Catalog.GetOpenEnchantRecipes(owner, captureAvailability)
    local recipes = {}
    if (not owner or owner == _G.CraftFrame) and Catalog.IsActiveCraftEnchanting(_G.CraftFrame) then
        ObserveEnchantFamilies(false)
        local groups = LegacyGroups(true)
        local count = PositiveInteger(Call(_G, "GetNumCrafts"))
        local observedRows = captureAvailability and {}
        for index = 1, count or 0 do
            local row, available = CraftEnchant(index)
            if row then
                recipes[#recipes + 1] = ClassifyLegacyRecipe(row, groups and groups[index])
                if observedRows then observedRows[#observedRows + 1] = {recipe = row, index = index, available = available} end
            end
        end
        if observedRows and Catalog.IsActiveCraftEnchanting(_G.CraftFrame) and Call(_G, "GetNumCrafts") == count then
            return recipes, observedRows, count
        end
        return recipes
    end
    if (owner and owner == _G.CraftFrame) or Catalog.IsForeignSession() then return end
    local api = C_TradeSkillUI
    local info = Call(api, "GetChildProfessionInfo")
    local professionID = type(info) == "table" and (PositiveInteger(info.parentProfessionID)
        or PositiveInteger(info.professionID))
    if not professionID then
        info = Call(api, "GetBaseProfessionInfo")
        professionID = type(info) == "table" and PositiveInteger(info.professionID)
    end
    local name = Call(_G, "GetTradeSkillLine")
    if professionID == ENCHANTING then
        if Call(api, "IsTradeSkillReady") == false then return recipes end
        ObserveEnchantFamilies(true)
        local open = {id = ENCHANTING, name = info.professionName or info.name or name or SpellName(7411)}
        for _, id in ipairs(NativeEnchantRecipeIDs(info)) do
            local native = Call(api, "GetRecipeInfo", id)
            if type(native) == "table" and native.learned == true
                and (native.isEnchantingRecipe == true or native.isEnchantingRecipe == nil and EnchantPrefix(native.name)) then
                local recipe = ModernRecipe({recipeID = id}, open, native)
                if recipe and recipe.outputKind == "enchant" then
                    recipe.professionId, recipe.professionName, recipe.learned = ENCHANTING, open.name, true
                    recipe.characterKey, recipe.build = CharacterKey(), Build()
                    recipe.observationSource = "native"
                    recipes[#recipes + 1] = recipe
                end
            end
        end
        if #recipes > 0 or not IsEnchantingName(name) then return recipes end
    elseif not IsEnchantingName(name) then
        return
    end
    ObserveEnchantFamilies(false)
    local open = {id = ENCHANTING, name = name}
    local groups = LegacyGroups(false)
    for index = 1, (Call(_G, "GetNumTradeSkills") or 0) do
        local live = LegacyRow(index)
        if live and live.enchant then
            local recipe = NormalizeRow({recipeID = index, name = live.name, legacy = true, skillName = name,
                reagents = live.reagents, learned = true}, open, "native")
            if recipe then recipes[#recipes + 1] = ClassifyLegacyRecipe(recipe, groups and groups[index]) end
        end
    end
    return recipes
end

local function classicAvailabilitySource(owner)
    if not (ClassicTarget() and owner and owner.IsVisible and owner:IsVisible()) then return end
    local classic = ns.ClassicProfessions
    if classic and ((classic.GetActiveOwner and classic.GetActiveOwner() ~= owner)
        or (classic.IsPreparing and classic.IsPreparing(owner))) then return end
    local name, count
    if Catalog.IsActiveCraftEnchanting(owner) then
        name, count = select(2, Catalog.ReadClassicCraftEnchanting()), Call(_G, "GetNumCrafts")
    elseif owner == _G.TradeSkillFrame and ClassicTradeRowsAvailable() and not Catalog.IsForeignSession() then
        name, count = Call(_G, "GetTradeSkillLine"), Call(_G, "GetNumTradeSkills")
    end
    if not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= "" then
        return name, PositiveInteger(count)
    end
end

local function hasRequirements(constraints)
    return constraints and type(constraints.requirements) == "table" and #constraints.requirements > 0
end

local function hasCooldown(constraints)
    return constraints and (constraints.sharedCooldownUnverified or constraints.cooldownUntil
        or constraints.cooldownRechargeAt or constraints.maxExecutions ~= nil)
end

local function makeableCount(entry, amount, constraints)
    local count = type(amount) == "number" and PositiveInteger(amount)
    if not count or not constraints or constraints.requirementsMet == false
        or (entry.requireToolSample and not constraints.requirements)
        or (entry.requireCooldownSample and not constraints.cooldownSampled)
        or constraints.cooldownUntil or constraints.maxExecutions == 0 or constraints.cooldownCharges == 0 then return end
    local known = entry.knownRequirements
    if hasRequirements(constraints) or known and #known > 0 then
        local requirements = Catalog.ReconcileRequirements(constraints.requirements, known)
        for _, requirement in ipairs(requirements or {}) do if requirement.met ~= true then return end end
    end
    if entry.location then return 1 end
    local limit = PositiveInteger(constraints.maxExecutions) or PositiveInteger(constraints.cooldownCharges)
    return limit and math.min(count, limit) or count
end

local function readClassicAvailabilityRow(entry)
    local recipe = entry.recipe
    local row, amount
    if recipe.legacyCraft then row, amount = CraftEnchant(entry.index, true)
    else row, amount = LegacyRow(entry.index) end
    if not row then return end

    local exact = entry.location and matchesLegacyRow(recipe, entry.index, row) == "exact"
        or not entry.location and row.legacyFingerprint == recipe.legacyFingerprint
            and (recipe.legacySpellID and row.legacySpellID == recipe.legacySpellID
                or not recipe.legacySpellID and row.name == recipe.name)
    if exact then return true, amount end
end

local function readClassicAvailabilityConstraints(entry)
    if not readClassicAvailabilityRow(entry) then return end
    local recipe = entry.recipe
    local verify
    if not recipe.legacySpellID and C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeRequirements) == "function" then
        verify = function() return readClassicAvailabilityRow(entry) end
    end
    local constraints = Catalog.ReadConstraints(recipe.legacySpellID, entry.index, recipe.legacyCraft, recipe.id, recipe, verify)
    -- A filter or reorder can replace the native row without changing its book or row count.
    local exact, amount = readClassicAvailabilityRow(entry)
    if exact then return constraints, amount end
end

local function buildClassicAvailability(owner, profession, observedRows, rowCount, observed, duplicate, bucket)
    if not (owner and observedRows and rowCount) then return end
    local line, currentCount = classicAvailabilitySource(owner)
    if line ~= profession.name or currentCount ~= rowCount then return end
    local craft = owner == _G.CraftFrame
    local toolAPI = craft and GetCraftSpellFocus or not craft and GetTradeSkillTools
    local cooldownAPI = craft and GetCraftCooldown or not craft and GetTradeSkillCooldown
    local state = {owner = owner, professionID = profession.id, line = line, rowCount = rowCount,
        counts = {}, dynamic = {}}
    local seen = {}
    for _, entry in ipairs(observedRows) do
        local recipe = entry.recipe
        local id = recipe.id
        local location = IsLocationRecipe(recipe) and #recipe.reagents > 0
        local variable = IsVariableRecipe(recipe) and #recipe.reagents > 0
            and (PositiveInteger(recipe.legacySpellID) or recipe.legacyFingerprint)
        if seen[id] then
            state.counts[id], state.dynamic[id] = nil, nil
        elseif observed[id] == recipe and not duplicate[id]
            and (variable or recipe.legacyFingerprint and recipe.completeness == "complete") then
            entry.location = location
            local exactRequirements = ExactClassicTools(recipe) or ExactClassicStation(recipe)
            local constraints, amount = recipe.constraints, entry.available
            if exactRequirements then constraints, amount = readClassicAvailabilityConstraints(entry) end
            local old = bucket and bucket.recipesById and bucket.recipesById[id]
            local prior = old and old.constraints
            local station = hasRequirements(constraints) or hasRequirements(prior)
            local cooldown = hasCooldown(constraints) or hasCooldown(prior)
            -- Availability is built before MergeRecipe restores names omitted from the native sample.
            if station then
                entry.knownRequirements = Catalog.ReconcileRequirements(constraints and constraints.requirements,
                    prior and prior.requirements)
            end
            entry.requireToolSample = type(toolAPI) == "function" or station
            entry.requireCooldownSample = type(cooldownAPI) == "function" or cooldown
            state.counts[id] = makeableCount(entry, amount, constraints)
            if station or cooldown or exactRequirements then state.dynamic[id] = entry end
        end
        seen[id] = true
    end
    return state
end

local function publishClassicAvailability(state, catalogChanged)
    local previous = classicAvailability
    local changed = previous ~= state and (not previous or not state or previous.owner ~= state.owner
        or previous.professionID ~= state.professionID or not EqualValue(previous.counts, state.counts)
        or (next(previous.dynamic) ~= nil) ~= (next(state.dynamic) ~= nil))
    classicAvailability = state
    if changed then
        classicAvailabilityRevision = classicAvailabilityRevision + 1
        if not catalogChanged and ns.Emit then ns:Emit("CLASSIC_AVAILABILITY_CHANGED") end
    end
end

local function exactClassicAvailability(owner, professionID)
    local state = classicAvailability
    if not state or state.owner ~= owner or state.professionID ~= professionID then return end
    local line, count = classicAvailabilitySource(owner)
    if line == state.line and count == state.rowCount then return state end
end

function Catalog.GetClassicAvailability(owner, professionID)
    local state = exactClassicAvailability(owner, PositiveInteger(professionID))
    return state and state.counts, classicAvailabilityRevision, state ~= nil and next(state.dynamic) ~= nil
end

function Catalog.PollClassicAvailability(owner)
    local state = classicAvailability and exactClassicAvailability(owner, classicAvailability.professionID)
    if not state then return end
    local changes = {}
    for id, entry in pairs(state.dynamic) do
        local constraints, amount = readClassicAvailabilityConstraints(entry)
        local count = makeableCount(entry, amount, constraints)
        if state.counts[id] ~= count then changes[id] = count or false end
    end
    if next(changes) and exactClassicAvailability(owner, state.professionID) == state then
        for id, count in pairs(changes) do state.counts[id] = count or nil end
        classicAvailabilityRevision = classicAvailabilityRevision + 1
        if ns.Emit then ns:Emit("CLASSIC_AVAILABILITY_CHANGED") end
    end
end

local function ClassicRecipeAliasKey(recipe)
    if not (recipe.legacy and not recipe.legacyCraft and recipe.learned == true and recipe.outputKind == "item"
        and type(recipe.name) == "string" and recipe.name ~= "" and type(recipe.legacyFingerprint) == "string") then return end
    local fingerprint = Fingerprint(recipe.outputItemID, 1, 1, NormalizeReagents(recipe.reagents))
    if fingerprint then return recipe.name .. "\n" .. fingerprint end
end

local function confirmsTailoringYieldAlias(old, entry, linked)
    local recipe, live = entry.recipe, entry.live
    if old.completeness ~= "complete" or old.characterKey ~= recipe.characterKey or old.build ~= recipe.build
        or ClassicRecipeSkillLine(recipe) ~= 197 then return false end
    local oldMin, oldMax = old.legacyFingerprint:match("^%d+:(%d+):(%d+)")
    oldMin, oldMax = PositiveInteger(oldMin), PositiveInteger(oldMax)
    if not (oldMin and oldMin == oldMax and live.yieldMin == live.yieldMax
        and (oldMin == 1 and live.yieldMin == 2 or oldMin == 2 and live.yieldMin == 1)
        and old.legacyFingerprint == Fingerprint(live.outputItemID, oldMin, oldMax, live.reagents)) then return false end
    local output = ns.CraftOutput
    if not (output and output.GetGuaranteedMasteryOutput and output.ReadVerifiedStockYield) then return false end
    local mastery = output.GetGuaranteedMasteryOutput(recipe)
    if not (mastery and mastery.masterySpellID and mastery.fixedBase == 1
        and mastery.outputMin == live.yieldMin and mastery.outputMax == live.yieldMax) then return false end
    local minimum, maximum = output.ReadVerifiedStockYield(linked or recipe)
    return minimum == 1 and maximum == 1
end

local function restoreClassicAliasGroup(recipe, source)
    if not recipe.classicGroup and source.classicGroup then
        recipe.classicGroup, recipe.classicSubgroup = source.classicGroup, source.classicSubgroup
        recipe.classicGroupOrder, recipe.classicSubgroupOrder = source.classicGroupOrder, source.classicSubgroupOrder
    end
end

local function ObserveClassicCraftAliases(bucket, liveRows, observed)
    if not (bucket and liveRows) then return false end
    local recipes = bucket.recipesById or {}
    local previous = bucket.classicRecipeAliases or {}
    local liveByShape, savedSpells, aliases = {}, {}, {}
    for _, entry in ipairs(liveRows) do
        local recipe = entry.recipe
        local key = CraftEnchantAliasKey(recipe)
        if key then
            liveByShape[key] = liveByShape[key] == nil and observed[recipe.id] == recipe and recipe or false
        end
    end
    for _, recipe in pairs(recipes) do
        local key = recipe.legacySpellID and CraftEnchantAliasKey(recipe)
        if key then savedSpells[key] = savedSpells[key] == nil and recipe or false end
    end
    for id, target in pairs(previous) do
        local source, destination = recipes[id], recipes[target]
        local key = CraftEnchantAliasKey(source)
        if not (source and source.legacyCraft) then
            aliases[id] = target
        elseif key and liveByShape[key] == nil and savedSpells[key] and CraftEnchantAliasKey(destination) == key then
            aliases[id] = target
        end
    end
    for key, recipe in pairs(liveByShape) do
        local stable = savedSpells[key]
        if recipe and stable ~= false then
            if recipe.legacySpellID then
                local rawID = CraftEnchantUnlinkedID(recipe.name, recipe.legacyFingerprint)
                if (not stable or recipe.id == stable.id) and CraftEnchantAliasKey(recipes[rawID]) == key then
                    aliases[rawID] = recipe.id
                end
            elseif stable then
                -- Keep the visible representation exact without authorizing another saved identity to craft.
                aliases[stable.id] = recipe.id
            end
        end
    end
    if EqualValue(previous, aliases) then return false end
    bucket.classicRecipeAliases = next(aliases) and aliases or nil
    return true
end

local function ObserveClassicRecipeAliases(bucket, liveRows, observed, duplicate)
    if not (bucket and liveRows) then return false end
    local liveByShape, aliases = {}, {}
    for _, entry in ipairs(liveRows) do
        local recipe = entry.recipe
        local key = ClassicRecipeAliasKey(recipe)
        if key then
            if liveByShape[key] == nil and not duplicate[recipe.id]
                and observed[recipe.id] == recipe and recipe.completeness == "complete" then
                liveByShape[key] = entry
            else liveByShape[key] = false end
        end
    end

    local recipes = bucket.recipesById or {}
    local previous = bucket.classicRecipeAliases or {}
    local savedSpells = {}
    for id, recipe in pairs(recipes) do
        local key = recipe.legacySpellID and ClassicRecipeAliasKey(recipe)
        if key then savedSpells[key] = savedSpells[key] == nil and id or false end
    end
    local previouslyLinked = {}
    for id, target in pairs(previous) do
        local source, destination = recipes[id], recipes[target]
        if source then
            if source.legacyCraft then
                if not observed[id] and not observed[target] then aliases[id] = target end
            elseif source.legacySpellID and destination and not destination.legacySpellID then
                local key = ClassicRecipeAliasKey(source)
                if key and source.legacyFingerprint == destination.legacyFingerprint
                    and ClassicRecipeAliasKey(destination) == key then
                    previouslyLinked[target] = previouslyLinked[target] == nil and id or false
                    if not observed[id] and not observed[target] and savedSpells[key] == id and liveByShape[key] == nil then
                        aliases[id] = target
                    end
                end
            end
        end
    end
    for id, old in pairs(recipes) do
        local current, prior = observed[id], recipes[previous[id] or previouslyLinked[id]]
        local priorSpell = prior and prior.legacySpellID and prior.learned == true
        local key = (not current or priorSpell) and not old.legacySpellID and ClassicRecipeAliasKey(old)
        if key and id == "legacy:fp:" .. tostring(old.professionId) .. ":" .. old.legacyFingerprint then
            local entry = liveByShape[key]
            if priorSpell then
                -- A previously verified link can disappear while Blizzard reloads its list.
                -- Keep the browse alias while the unlinked row still has no competing match.
                local linked = observed[prior.id]
                local exactLink = linked and not duplicate[prior.id] and linked.completeness == "complete"
                    and ClassicRecipeAliasKey(linked) == key and (linked.legacyFingerprint == old.legacyFingerprint
                        or entry and entry.recipe == linked and savedSpells[key] == prior.id
                            and matchesLegacyRow(old, entry.index, entry.live) == "alternate-yield"
                            and confirmsTailoringYieldAlias(old, entry))
                if (not current and (exactLink or entry == nil and savedSpells[key] == prior.id))
                    or (entry and entry.recipe == current and savedSpells[key] == prior.id and not linked
                        and current.legacyFingerprint == prior.legacyFingerprint) then
                    aliases[id] = prior.id
                end
            elseif entry then
                local recipe = entry.recipe
                local match = matchesLegacyRow(old, entry.index, entry.live)
                if not recipe.legacySpellID and match == "alternate-yield" then
                    aliases[id] = recipe.id
                elseif recipe.legacySpellID and (savedSpells[key] == nil or savedSpells[key] == recipe.id) then
                    -- A loaded spell link can replace a unique exact fingerprint, including
                    -- an older yield alias whose current destination matches that row exactly.
                    local source = (match == "exact"
                        or match == "alternate-yield" and confirmsTailoringYieldAlias(old, entry)) and old
                    if not source and match == "alternate-yield" and prior
                        and matchesLegacyRow(prior, entry.index, entry.live) == "exact" then source = prior end
                    if source then
                        aliases[id] = recipe.id
                        restoreClassicAliasGroup(recipe, source)
                    end
                end
            elseif entry == nil then
                -- A hidden recipe does not disprove an earlier exact observation.
                aliases[id] = previous[id]
            end
        end
    end

    -- Render a uniquely verified unlinked row while its saved spell link is unavailable.
    -- Queue and native actions still resolve the original identifiers independently.
    local unlinked = {}
    for key, entry in pairs(liveByShape) do
        local recipe = entry and entry.recipe
        local stableID = savedSpells[key]
        local stable = stableID and not observed[stableID] and recipes[stableID]
        if recipe and not recipe.legacySpellID and stable and stable.completeness == "complete"
            and (stable.legacyFingerprint == recipe.legacyFingerprint or confirmsTailoringYieldAlias(stable, entry, stable)) then
            unlinked[stableID] = recipe.id
            restoreClassicAliasGroup(recipe, stable)
        end
    end
    for id, target in pairs(aliases) do
        local current = unlinked[target]
        if current then aliases[id] = id ~= current and current or nil end
    end
    -- Older rows already verified against the spell follow its unique visible replacement.
    for id, target in pairs(previous) do
        local current, source, stable = unlinked[target], recipes[id], recipes[target]
        if current and id ~= current and not aliases[id] and not observed[id] and source and not source.legacySpellID
            and source.characterKey == stable.characterKey and source.build == stable.build
            and ClassicRecipeAliasKey(source) == ClassicRecipeAliasKey(stable) then
            aliases[id] = current
        end
    end
    for stableID, current in pairs(unlinked) do aliases[stableID] = current end

    if EqualValue(previous, aliases) then return false end
    bucket.classicRecipeAliases = next(aliases) and aliases or nil
    return true
end

local function SameLegacyFingerprint(a, b)
    if a.legacyFingerprint == b.legacyFingerprint then return true end
    if not (PositiveInteger(a.legacySpellID) and a.legacy and not a.legacyCraft and a.outputKind == "item"
        and type(a.legacyFingerprint) == "string" and type(b.legacyFingerprint) == "string") then return false end
    local old, oldFields = a.legacyFingerprint:gsub("^(%d+:%d+):%d+", "%1")
    local new, newFields = b.legacyFingerprint:gsub("^(%d+:%d+):%d+", "%1")
    return oldFields == 1 and newFields == 1 and old == new
end

local function SameRecipeShape(a, b)
    -- Planning uses the guaranteed yield. Changes to the possible maximum
    -- refresh the catalog without invalidating the recipe's accepted inputs.
    return a.id == b.id and a.recipeID == b.recipeID and a.recipeLevel == b.recipeLevel
        and a.qualityID == b.qualityID and a.craftingQuality == b.craftingQuality
        and a.outputVariantKey == b.outputVariantKey
        and a.legacySpellID == b.legacySpellID and SameLegacyFingerprint(a, b)
        and a.professionId == b.professionId and a.outputKind == b.outputKind
        and a.outputItemID == b.outputItemID and a.yield == b.yield
        and a.completeness == b.completeness
        and a.learned == b.learned and EqualValue(a.reagents, b.reagents)
        and EqualValue(a.reagentChoices, b.reagentChoices)
        and EqualValue(a.enchantSlots, b.enchantSlots)
end

local cooldownConstraintKeys = {"cooldownUntil", "cooldownRechargeAt", "cooldownCharges",
    "maxCooldownCharges", "sharedCooldownUnverified", "maxExecutions"}

local function MergeCooldown(before, after)
    if not before or not after then return end
    local previousLimit = before.sharedCooldownUnverified or before.cooldownUntil or before.cooldownRechargeAt
    if not after.cooldownSampled or previousLimit and not after.sharedCooldownUnverified then
        -- A legacy query may return no tuple when its previously observed
        -- single-use cooldown is ready. A missing/failed sample cannot reset it.
        local observedAt = after.cooldownSampled and CooldownTime()
        local previousTimer = before.cooldownUntil or before.cooldownRechargeAt
        if observedAt and (not previousTimer or previousTimer <= observedAt)
            and (not before.maxCooldownCharges or before.maxCooldownCharges == 1) then
            after.cooldownCharges, after.maxCooldownCharges, after.maxExecutions = 1, 1, 1
            after.sharedCooldownUnverified, after.cooldownObservedAt = true, observedAt
        else
            for _, key in ipairs(cooldownConstraintKeys) do after[key] = before[key] end
            after.cooldownSampled = after.cooldownSampled or before.cooldownSampled
            after.cooldownObservedAt = before.cooldownObservedAt
            after.cooldownDuration = before.cooldownDuration
            return
        end
    end

    -- A regularly refreshed cooldown uses the same absolute observation;
    -- time spent counting down alone does not invalidate the catalog.
    local previousTimer = before.cooldownUntil or before.cooldownRechargeAt
    local currentTimer = after.cooldownUntil or after.cooldownRechargeAt
    if previousTimer and currentTimer and math.abs(previousTimer - currentTimer) <= 1 then
        local key = after.cooldownUntil and "cooldownUntil" or "cooldownRechargeAt"
        after[key] = previousTimer
        after.cooldownDuration = after.cooldownDuration or before.cooldownDuration
    end
    for _, key in ipairs(cooldownConstraintKeys) do if before[key] ~= after[key] then return end end
    after.cooldownObservedAt = before.cooldownObservedAt or after.cooldownObservedAt
end

local function MergeRecipe(old, new, lostRecipes)
    local higherID = new.supersededByRecipeID
    if not higherID and old and old.learned and not lostRecipes[old.supersededByRecipeID] then
        higherID = old.supersededByRecipeID
    end
    if old and new.loading then
        if old.supersededByRecipeID == higherID or not old.learned then return old end
        new = {}
        for key, value in pairs(old) do new[key] = value end
    end
    new.supersededByRecipeID = higherID
    if higherID then
        new.blockedReason = ns.L.clients.supersededRank
    elseif old and old.supersededByRecipeID then
        new.blockedReason = nil
    end
    if not old then new.revision = 1; return new end
    if new.legacy and not new.classicGroup and old.classicGroup then
        new.classicGroup, new.classicSubgroup = old.classicGroup, old.classicSubgroup
        new.classicGroupOrder, new.classicSubgroupOrder = old.classicGroupOrder, old.classicSubgroupOrder
    end
    if old.constraints ~= new.constraints then
        MergeCooldown(old.constraints, new.constraints)
        local known = old.constraints and old.constraints.requirements
        if new.constraints and known and #known > 0 then
            new.constraints.requirements = Catalog.ReconcileRequirements(new.constraints.requirements, known)
        end
    end
    local revision = tonumber(old.revision) or 0
    local prior, profile = Catalog.StoredOutputProfile(old.outputProfile, old.recipeID or old.id), new.outputProfile
    if prior and prior.baselineOperation and profile and profile.source == prior.source
        and new.outputItemID == old.outputItemID and new.professionId == old.professionId
        and (not old.professionSkillLineID or new.professionSkillLineID == old.professionSkillLineID)
        and profile.chance == nil and profile.baseOutputMin == prior.baseOutputMin
        and profile.outputMin == prior.outputMin
        and profile.dailySideOutput == prior.dailySideOutput
        and SameOutputSideEffects(profile, prior)
        and profile.baseOutputMax == prior.baseOutputMax then
        ApplyOutputProfile(new, prior)
    end
    if SameRecipeShape(old, new) then
        if new.outputKind == "enchant" and not new.description then new.description = old.description end
        new.revision = revision
        if EqualValue(old, new) then return old end
    else
        new.revision = revision + 1
    end
    return new
end

local function Revocation(bucket, id, reason)
    local recipe = bucket.recipesById and bucket.recipesById[id]
    if not recipe or recipe.learned == false then return false end
    local retired = {}
    for key, value in pairs(recipe) do retired[key] = value end
    retired.learned = false
    retired.revision = (tonumber(recipe.revision) or 0) + 1
    retired.blocker = reason
    bucket.recipesById[id] = retired
    return true
end

local function RevokeProfession(bucket)
    local changed = false
    for id in pairs(bucket.recipesById or {}) do
        if Revocation(bucket, id, L.unlearnedProfession) then changed = true end
    end
    return changed
end

local function Changed(store)
    store.revision = (tonumber(store.revision) or 0) + 1
    snapshotCache = nil
end

local function NotifyOutputChanged()
    if ns.Emit then
        ns:Emit("CATALOG_CHANGED")
        ns:Emit("PROFESSION_CHANGED")
    elseif ns.NetworkUI and ns.NetworkUI.IsShown and ns.NetworkUI.IsShown() then
        ns.NetworkUI.Refresh()
    end
end

local function PublishCraftReceipt(store)
    store.networkRevision = (tonumber(store.networkRevision) or 0) + 1
    if ns.Emit then ns:Emit("CATALOG_CHANGED")
    elseif ns.NetworkUI and ns.NetworkUI.IsShown and ns.NetworkUI.IsShown() then ns.NetworkUI.Refresh() end
end

local function CraftReceiptKey(id, itemID, recipeLevel, outputLink, craftingQuality)
    if issecretvalue and (issecretvalue(id) or issecretvalue(recipeLevel) or issecretvalue(outputLink)
        or issecretvalue(craftingQuality)) then return end
    if type(id) == "string" and id:match("^quality:") then
        local nativeID, qualityID = id:match("^quality:([1-9]%d*):([1-9]%d*)$")
        nativeID, qualityID = tonumber(nativeID), tonumber(qualityID)
        if not nativeID or recipeLevel ~= nil then return end
        local recipe = Catalog.Get(id)
        if not (recipe and recipe.recipeID == nativeID and recipe.qualityID == qualityID
            and recipe.outputItemID == itemID
            and (craftingQuality == nil or recipe.craftingQuality == craftingQuality)) then return end
        outputLink = outputLink or recipe.outputLink
        craftingQuality = recipe.craftingQuality
        if not PositiveInteger(craftingQuality) or not outputLink then return end
        id = nativeID
    end
    if type(id) == "string" and id:match("^level:") then
        local nativeID, level = id:match("^level:([1-9]%d*):([1-9]%d*)$")
        nativeID, level = tonumber(nativeID), tonumber(level)
        if not nativeID or (recipeLevel ~= nil and recipeLevel ~= level) then return end
        if not outputLink then
            local recipe = Catalog.Get(id)
            if not (recipe and recipe.recipeID == nativeID and recipe.recipeLevel == level
                and recipe.outputItemID == itemID) then return end
            outputLink = recipe.outputLink
        end
        id, recipeLevel = nativeID, level
    end
    if recipeLevel == nil and craftingQuality == nil then return id end
    if recipeLevel ~= nil and craftingQuality ~= nil then return end
    local adapter = ns.InventoryAdapter
    local variant = adapter and adapter.CraftVariantKey and adapter.CraftVariantKey(itemID, outputLink)
    if PositiveInteger(id) and PositiveInteger(recipeLevel) and variant then
        return ("level:%d:%d\031%s"):format(id, recipeLevel, variant), recipeLevel, variant
    elseif recipeLevel == nil and PositiveInteger(id) and type(craftingQuality) == "number"
        and PositiveInteger(craftingQuality) and variant then
        return ("quality:%d:%d\031%s"):format(id, craftingQuality, variant), nil, variant, craftingQuality
    end
end

local function CraftReceiptWriteKey(id, itemID, level, variant, craftingQuality)
    if issecretvalue and (issecretvalue(level) or issecretvalue(variant) or issecretvalue(craftingQuality)) then return end
    if level == nil and variant == nil and craftingQuality == nil then
        if type(id) ~= "string" or not (id:match("^level:") or id:match("^quality:")) then return id end
        return
    end
    if not (PositiveInteger(id) and type(variant) == "string") then return end
    local key, _, canonical = CraftReceiptKey(id, itemID, level, variant, craftingQuality)
    if canonical == variant then return key end
end

local function MatchesCraftReceiptScope(receipt, recipeLevel, variant, craftingQuality)
    if (issecretvalue and issecretvalue(receipt)) or type(receipt) ~= "table"
        or (canaccesstable and not canaccesstable(receipt)) then return end
    local storedLevel, storedVariant, storedQuality = receipt.recipeLevel, receipt.outputVariantKey, receipt.craftingQuality
    return not (issecretvalue and (issecretvalue(storedLevel) or issecretvalue(storedVariant)
        or craftingQuality and issecretvalue(storedQuality)))
        and storedLevel == recipeLevel and storedVariant == variant
        and (not craftingQuality or storedQuality == craftingQuality)
end

function Catalog.RecordCraftOutput(id, outputItemID, resultItemID, quantity, outputs, previous, details)
    if (issecretvalue and issecretvalue(id)) or (type(id) ~= "string" and not PositiveInteger(id)) or not PositiveInteger(outputItemID)
        or not PositiveInteger(resultItemID) or not PositiveInteger(quantity) or IsVariableReceiptID(id) then return end
    details = details or previous
    local recipeLevel, variant, craftingQuality
    if type(details) == "table" then
        if (issecretvalue and issecretvalue(details)) or (canaccesstable and not canaccesstable(details)) then return end
        recipeLevel, variant, craftingQuality = details.recipeLevel, details.outputVariantKey,
            PositiveInteger(details.craftingQuality)
    end
    if issecretvalue and (issecretvalue(recipeLevel) or issecretvalue(variant)) then return end
    local rank = recipeLevel == nil and variant ~= nil and craftingQuality or nil
    local key = CraftReceiptWriteKey(id, outputItemID, recipeLevel, variant, rank)
    if not key or ((recipeLevel or rank) and outputItemID ~= resultItemID) then return end
    local store = Store()
    if not store then return end
    local at = previous and previous.at or PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    local receipt = {outputItemID = outputItemID, itemID = resultItemID, quantity = quantity, at = at,
        recipeLevel = recipeLevel, outputVariantKey = variant}
    if type(outputs) == "table" and #outputs > 0 then receipt.outputs = CopySaved(outputs) end
    if type(details) == "table" then
        local base = PositiveInteger(details.baseQuantity)
        local extra = PositiveInteger(details.multicraft)
        receipt.craftingQuality = craftingQuality
        if not (issecretvalue and issecretvalue(details.multicraft)) and details.multicraft == 0 then extra = 0 end
        if base and base + (extra or 0) == quantity then
            receipt.baseQuantity, receipt.multicraft = base, extra
        end
        local skill = details.skill
        if type(skill) == "table" and PositiveInteger(skill.skillLineID) then
            local rank, maxRank = PositiveInteger(skill.rank), PositiveInteger(skill.maxRank)
            local effective = skill.effectiveSkill
            local sample = {skillLineID = skill.skillLineID}
            if not (issecretvalue and issecretvalue(skill.kind)) and skill.kind == "draenorMaterial" then
                sample.kind = skill.kind
            end
            if rank and maxRank and rank <= maxRank then sample.rank, sample.maxRank = rank, maxRank end
            if type(effective) == "number" and effective > 0 and effective < math.huge then sample.effectiveSkill = effective end
            if sample.rank or sample.effectiveSkill then receipt.skill = sample end
        end
    end
    store.craftOutcomes = type(store.craftOutcomes) == "table" and store.craftOutcomes or {}
    local current = store.craftOutcomes[key]
    if previous and current ~= previous then return end
    store.craftOutcomes[key] = receipt
    if not EqualValue(current, receipt) then PublishCraftReceipt(store) end
    return receipt
end

local function NativeBatchRows(outputs, quantity, casts)
    if (issecretvalue and issecretvalue(outputs)) or type(outputs) ~= "table"
        or (canaccesstable and not canaccesstable(outputs)) or #outputs == 0 or #outputs > casts then return end
    local rows, seen, total = {}, {}, 0
    for _, row in ipairs(outputs) do
        if (issecretvalue and issecretvalue(row)) or type(row) ~= "table"
            or (canaccesstable and not canaccesstable(row)) or (issecretvalue and issecretvalue(row.kind))
            or row.kind ~= "item" or not PositiveInteger(row.id) or not PositiveInteger(row.quantity)
            or (issecretvalue and issecretvalue(row.craftingQuality))
            or (row.craftingQuality ~= nil and not PositiveInteger(row.craftingQuality)) then return end
        local key = row.id .. ":" .. (row.craftingQuality or 0)
        if seen[key] then return end
        seen[key] = true
        rows[#rows + 1] = {kind = "item", id = row.id, quantity = row.quantity, craftingQuality = row.craftingQuality}
        total = total + row.quantity
    end
    if #rows == #outputs and total == quantity then return rows end
end

function Catalog.RecordNativeCraftBatch(id, outputItemID, quantity, casts, outputs, recipeLevel, outputVariantKey,
        craftingQuality)
    if not (PositiveInteger(outputItemID) and PositiveInteger(quantity) and PositiveInteger(casts))
        or casts < 2 or quantity < casts or (issecretvalue and issecretvalue(id)) or IsVariableReceiptID(id)
        or (issecretvalue and issecretvalue(outputs))
        or (issecretvalue and issecretvalue(recipeLevel)) or (recipeLevel ~= nil and not PositiveInteger(recipeLevel))
        or (not PositiveInteger(id) and (type(id) ~= "string" or id == "")) then return end
    local key = CraftReceiptWriteKey(id, outputItemID, recipeLevel, outputVariantKey, craftingQuality)
    local recipe = key and Catalog.Get(id)
    if not (recipe and recipe.learned == true and recipe.outputKind == "item"
        and (recipeLevel or craftingQuality or recipe.outputItemID == outputItemID)) then return end
    local rows = outputs ~= nil and NativeBatchRows(outputs, quantity, casts)
    if outputs ~= nil and not rows then return end
    if recipeLevel and rows and (#rows ~= 1 or rows[1].id ~= outputItemID) then return end
    if craftingQuality and (not rows or #rows ~= 1 or rows[1].id ~= outputItemID
        or rows[1].craftingQuality ~= craftingQuality) then return end
    local store = Store()
    if not store then return end
    store.nativeCraftBatches = type(store.nativeCraftBatches) == "table" and store.nativeCraftBatches or {}
    local at = PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    local receipt = {outputItemID = outputItemID, quantity = quantity, casts = casts, at = at, outputs = rows or nil,
        recipeLevel = recipeLevel, outputVariantKey = outputVariantKey, craftingQuality = craftingQuality}
    if not EqualValue(store.nativeCraftBatches[key], receipt) then
        store.nativeCraftBatches[key] = receipt
        PublishCraftReceipt(store)
    end
end

function Catalog.RecordNativeLeveledQualityBatch(id, recipeLevel, casts, results)
    if not (PositiveInteger(id) and PositiveInteger(recipeLevel) and PositiveInteger(casts))
        or casts < 2 or IsVariableReceiptID(id) or (issecretvalue and issecretvalue(results))
        or type(results) ~= "table" or (canaccesstable and not canaccesstable(results))
        or #results < 2 or #results > casts then return end
    local rows, scopes, ranks, quantity, observedCasts = {}, {}, {}, 0, 0
    for _, result in ipairs(results) do
        if (issecretvalue and issecretvalue(result)) or type(result) ~= "table"
            or (canaccesstable and not canaccesstable(result)) then return end
        local itemID, rank = PositiveInteger(result.itemID), PositiveInteger(result.craftingQuality)
        local units, count = PositiveInteger(result.quantity), PositiveInteger(result.casts)
        local key = itemID and CraftReceiptWriteKey(id, itemID, recipeLevel, result.outputVariantKey)
        if not (key and rank and units and count) or units < count or ranks[rank] or scopes[key] then return end
        ranks[rank], scopes[key] = true, result
        rows[#rows + 1] = {kind = "item", id = itemID, craftingQuality = rank, quantity = units}
        quantity, observedCasts = quantity + units, observedCasts + count
    end
    if #rows ~= #results or observedCasts ~= casts or not PositiveInteger(quantity) then return end
    table.sort(rows, function(a, b) return a.craftingQuality < b.craftingQuality end)
    local store = Store()
    if not store then return end
    store.nativeCraftBatches = type(store.nativeCraftBatches) == "table" and store.nativeCraftBatches or {}
    local at = PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    local changed
    for key, result in pairs(scopes) do
        local receipt = {outputItemID = result.itemID, quantity = quantity, casts = casts, at = at,
            outputs = rows, recipeLevel = recipeLevel, outputVariantKey = result.outputVariantKey,
            mixedLevelQualities = true}
        if not EqualValue(store.nativeCraftBatches[key], receipt) then
            store.nativeCraftBatches[key], changed = receipt, true
        end
    end
    if changed then PublishCraftReceipt(store) end
end

function Catalog.RecordNativeRankedBatch(id, casts, results)
    id, casts = PositiveInteger(id), PositiveInteger(casts)
    if not (id and casts) or IsVariableReceiptID(id)
        or (issecretvalue and issecretvalue(results)) or type(results) ~= "table"
        or (canaccesstable and not canaccesstable(results)) or #results < 2 or #results > casts then return end
    local recipe = Catalog.Get(id)
    if not (recipe and recipe.learned == true and recipe.outputKind == "item") then return end

    local scopes, total, observedCasts, variants = {}, 0, 0, 0
    for _, result in ipairs(results) do
        if (issecretvalue and issecretvalue(result)) or type(result) ~= "table"
            or (canaccesstable and not canaccesstable(result)) then return end
        local itemID, rank = PositiveInteger(result.itemID), result.craftingQuality
        local quantity, count = PositiveInteger(result.quantity), PositiveInteger(result.casts)
        local key = itemID and type(rank) == "number" and PositiveInteger(rank)
            and CraftReceiptWriteKey(id, itemID, nil, result.outputVariantKey, rank)
        if not (key and quantity and count) or quantity < count or scopes[key] then return end
        scopes[key] = {outputItemID = itemID, craftingQuality = rank, outputVariantKey = result.outputVariantKey,
            quantity = quantity, casts = count,
            outputs = {{kind = "item", id = itemID, craftingQuality = rank, quantity = quantity}}}
        total, observedCasts, variants = total + quantity, observedCasts + count, variants + 1
    end
    if variants ~= #results or observedCasts ~= casts or not PositiveInteger(total) then return end

    local store = Store()
    if not store then return end
    store.nativeCraftBatches = type(store.nativeCraftBatches) == "table" and store.nativeCraftBatches or {}
    local at = PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    local changed
    for key, receipt in pairs(scopes) do
        receipt.batchQuantity, receipt.batchCasts, receipt.at = total, casts, at
        if not EqualValue(store.nativeCraftBatches[key], receipt) then
            store.nativeCraftBatches[key], changed = receipt, true
        end
    end
    if changed then PublishCraftReceipt(store) end
end

function Catalog.ReadNativeCraftBatch(store, id, outputItemID, recipeLevel, outputLink, craftingQuality)
    local batches = store and store.nativeCraftBatches
    local key, level, variant, rank = CraftReceiptKey(id, outputItemID, recipeLevel, outputLink, craftingQuality)
    local receipt = key and type(batches) == "table" and batches[key]
    if MatchesCraftReceiptScope(receipt, level, variant, rank) and PositiveInteger(outputItemID)
        and not (issecretvalue and issecretvalue(receipt.outputItemID)) and receipt.outputItemID == outputItemID
        and not IsVariableReceiptID(id) and type(receipt.quantity) == "number" and PositiveInteger(receipt.quantity)
        and type(receipt.casts) == "number" and PositiveInteger(receipt.casts) and receipt.quantity >= receipt.casts then
        local total, casts = receipt.batchQuantity, receipt.batchCasts
        if issecretvalue and (issecretvalue(total) or issecretvalue(casts)) then return end
        if total ~= nil or casts ~= nil then
            if not (rank and type(total) == "number" and PositiveInteger(total)
                and type(casts) == "number" and PositiveInteger(casts) and casts > receipt.casts
                and total - receipt.quantity >= casts - receipt.casts) then return end
        elseif receipt.casts < 2 then return end
        local outputs = receipt.outputs
        if issecretvalue and issecretvalue(outputs) then return end
        local rows = outputs ~= nil and NativeBatchRows(outputs, receipt.quantity, receipt.casts)
        if outputs ~= nil and not rows or rank and (not rows or #rows ~= 1 or rows[1].id ~= outputItemID
            or rows[1].craftingQuality ~= rank) then return end
        return receipt
    end
end

function Catalog.GetLastNativeCraftBatch(id, outputItemID, recipeLevel, outputLink, craftingQuality)
    return Catalog.ReadNativeCraftBatch(Store(), id, outputItemID, recipeLevel, outputLink, craftingQuality)
end

local function ReadClassicCraftHistory(id, outputItemID, read)
    if Catalog.IsForeignSession() then return end
    local newest = read(id, outputItemID)
    local spellID = not (issecretvalue and issecretvalue(id)) and type(id) == "string"
        and PositiveInteger(id:match("^legacy:spell:(%d+)$"))
    if not spellID then return newest end
    local snapshot = Catalog.Snapshot()
    local recipe = snapshot.recipesById[id]
    local sources = snapshot.classicRecipeAliasSourcesById[id]
    local shape = sources and recipe and recipe.legacySpellID == spellID and recipe.outputItemID == outputItemID
        and ClassicRecipeAliasKey(recipe)
    if not shape then return newest end
    local newestAt = newest and PositiveInteger(newest.at) or 0
    for _, sourceID in ipairs(sources) do
        local source = snapshot.recipesById[sourceID]
        if source and not source.legacySpellID and snapshot.classicRecipeAliases[sourceID] == id
            and Catalog.IsUsableClassicRecipeAlias(source, recipe) and ClassicRecipeAliasKey(source) == shape
            and sourceID == "legacy:fp:" .. source.professionId .. ":" .. source.legacyFingerprint then
            local receipt = read(sourceID, outputItemID)
            local at = receipt and PositiveInteger(receipt.at) or 0
            if receipt and (not newest or at > newestAt) then newest, newestAt = receipt, at end
        end
    end
    return newest
end

function Catalog.GetLastClassicNativeCraftBatch(id, outputItemID)
    return ReadClassicCraftHistory(id, outputItemID, Catalog.GetLastNativeCraftBatch)
end

function Catalog.RecordDailySideOutput(recipeID, outputs, reset)
    local modern = ns.CraftOutputModern
    if not modern or not modern.IsSameDailyReset(reset) then return end
    local kind, itemID, quantity = modern.MatchDailySideOutput(recipeID, outputs)
    if not kind then return end
    local store = Store()
    if not store then return end
    store.dailyCraftOutputs = type(store.dailyCraftOutputs) == "table" and store.dailyCraftOutputs or {}
    local previous = store.dailyCraftOutputs[kind]
    if type(previous) == "table" and modern.IsSameDailyReset(previous.reset) then return end
    store.dailyCraftOutputs[kind] = {reset = reset, itemID = itemID, quantity = quantity}
    if ns.Emit then ns:Emit("CATALOG_CHANGED") end
end

function Catalog.GetDailySideOutput(kind)
    local modern = ns.CraftOutputModern
    if not modern or ns.enchantingTarget ~= "retail" or (kind ~= "potion" and kind ~= "flask") then return end
    local store = Store()
    local records = store and store.dailyCraftOutputs
    local observed = type(records) == "table" and records[kind]
    if type(observed) == "table" and PositiveInteger(observed.itemID) and PositiveInteger(observed.quantity)
        and modern.IsSameDailyReset(observed.reset) then
        return observed.itemID, observed.quantity
    end
end

function Catalog.GetLastCraftOutput(id, outputItemID, recipeLevel, outputLink, craftingQuality)
    if not PositiveInteger(outputItemID) or IsVariableReceiptID(id) then return end
    local store = Store()
    local key, level, variant, rank = CraftReceiptKey(id, outputItemID, recipeLevel, outputLink, craftingQuality)
    local receipt = key and store and type(store.craftOutcomes) == "table" and store.craftOutcomes[key]
    if MatchesCraftReceiptScope(receipt, level, variant, rank)
        and ((level or rank) and receipt.outputItemID == outputItemID and receipt.itemID == outputItemID
            or not (level or rank) and (receipt.outputItemID == outputItemID or receipt.itemID == outputItemID))
        and PositiveInteger(receipt.quantity) then
        return receipt
    end
end

local function ReadClassicSingleCraft(id, outputItemID)
    local receipt = Catalog.GetLastCraftOutput(id, outputItemID)
    if receipt and receipt.outputItemID == outputItemID and receipt.itemID == outputItemID then return receipt end
end

function Catalog.GetLastClassicCraftOutput(id, outputItemID)
    return ReadClassicCraftHistory(id, outputItemID, ReadClassicSingleCraft)
end

local function VariableOutputRows(id, outputs, casts)
    local output = ns.CraftOutput
    if (issecretvalue and issecretvalue(outputs)) or type(outputs) ~= "table"
        or (canaccesstable and not canaccesstable(outputs)) then return end
    local rows, seen, main = {}, {}, false
    for _, row in ipairs(outputs) do
        if (issecretvalue and issecretvalue(row)) or type(row) ~= "table"
            or (canaccesstable and not canaccesstable(row)) or (issecretvalue and issecretvalue(row.kind))
            or row.kind ~= "item" then return end
        local itemID, quantity = PositiveInteger(row.id), PositiveInteger(row.quantity)
        if not itemID or not quantity or seen[itemID] or not output.IsVariableOutputItem(id, itemID) then return end
        seen[itemID] = true
        main = main or output.IsVariableMainItem(id, itemID)
        rows[#rows + 1] = {kind = "item", id = itemID, quantity = quantity}
    end
    local validQuantity = output.ValidVariableOutputQuantity
    if main and #rows == #outputs and (validQuantity and validQuantity(id, rows, casts)
        or not validQuantity and not casts) then return rows end
end

function Catalog.RecordVariableCraftOutput(id, outputs, casts, context)
    id = PositiveInteger(id)
    if not id or not IsVariableRecipeID(id) then return end
    if casts ~= nil then
        casts = PositiveInteger(casts)
        if not casts or casts < 2 then return end
    end
    local rows = VariableOutputRows(id, outputs, casts)
    if not rows then return end
    local store = Store()
    if not store then return end
    local key = casts and "variableCraftBatches" or "variableCraftOutcomes"
    store[key] = type(store[key]) == "table" and store[key] or {}
    local at = PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    local normalize = ns.CraftOutput.NormalizeVariableCastContext
    store[key][id] = {at = at, casts = casts, outputs = rows, context = not casts and normalize and normalize(id, context) or nil}
    if ns.Emit then ns:Emit("VARIABLE_CRAFT_OUTPUT_CHANGED", id) end
end

function Catalog.GetLastVariableCraftOutput(id, batch)
    id = PositiveInteger(id)
    if not id or not IsVariableRecipeID(id) then return end
    local store = Store()
    local saved = store and store[batch and "variableCraftBatches" or "variableCraftOutcomes"]
    local receipt = type(saved) == "table" and saved[id]
    if (issecretvalue and issecretvalue(receipt)) or type(receipt) ~= "table"
        or (canaccesstable and not canaccesstable(receipt)) then return end
    local casts = batch and PositiveInteger(receipt.casts) or nil
    if batch and (not casts or casts < 2) then return end
    local rows = VariableOutputRows(id, receipt.outputs, casts)
    if rows then
        local normalize = ns.CraftOutput.NormalizeVariableCastContext
        return {recipeID = id, at = PositiveInteger(receipt.at), casts = casts, outputs = rows,
            context = not batch and normalize and normalize(id, receipt.context) or nil}
    end
end

function Catalog.RecordSalvageOutput(id, inputItemID, outputs)
    id, inputItemID = PositiveInteger(id), PositiveInteger(inputItemID)
    if not id or not inputItemID or type(outputs) ~= "table" or #outputs == 0 then return end
    local store = Store()
    if not store then return end
    local at = PositiveInteger(Call(_G, "GetServerTime")) or PositiveInteger(Call(_G, "time"))
    store.salvageOutcomes = type(store.salvageOutcomes) == "table" and store.salvageOutcomes or {}
    local byInput = store.salvageOutcomes[id]
    if type(byInput) ~= "table" then byInput = {}; store.salvageOutcomes[id] = byInput end
    byInput[inputItemID] = {inputItemID = inputItemID, at = at, outputs = CopySaved(outputs)}
    if ns.Emit then ns:Emit("VARIABLE_CRAFT_OUTPUT_CHANGED", id) end
end

function Catalog.GetLastSalvageOutput(id, inputItemID)
    local store = Store()
    local byInput = store and type(store.salvageOutcomes) == "table" and store.salvageOutcomes[id]
    return type(byInput) == "table" and byInput[inputItemID] or nil
end

function Catalog.ObserveModernOutput(id, selected, recipe)
    if not recipe or recipe.recipeID ~= id or not selected or selected.source ~= "multicraft" then return end
    -- Build the account forecast without a native transaction or its finishing
    -- reagents. The operation reader requires a provable default allocation.
    local profile = ResolveOutput(recipe, {recipeInfo = recipe.info, schematic = recipe.schematic})
    if not profile or profile.source ~= "multicraft" or profile.bonusKnown ~= true then return end
    profile = CopySaved(profile)
    profile.observedOperation, profile.baselineOperation = true, true
    if Catalog.StoredOutputProfile(profile, id) ~= profile then return end
    local professionID = PositiveInteger(recipe.professionId)
    local parent, skillLine = ModernProfessionScope(id)
    if parent and professionID and parent ~= professionID then return end
    local recipeSkillLine = PositiveInteger(recipe.professionSkillLineID)
    if skillLine and recipeSkillLine and skillLine ~= recipeSkillLine then return end
    professionID, skillLine = professionID or parent, skillLine or recipeSkillLine
    activeOutputSample = {id = id, professionId = professionID, professionSkillLineID = skillLine,
        outputItemID = recipe.outputItemID, actor = CharacterKey(), build = Build(), profile = profile}
    local store, professions = ProfStore()
    for _, bucket in pairs(professions or {}) do
        local recipe = bucket.recipesById and bucket.recipesById[id]
        if recipe and recipe.learned and recipe.outputKind == "item" and recipe.outputItemID == activeOutputSample.outputItemID
            and (not professionID or recipe.professionId == professionID)
            and (not skillLine or not recipe.professionSkillLineID or recipe.professionSkillLineID == skillLine)
            and recipe.baseOutputMin == profile.baseOutputMin and recipe.baseOutputMax == profile.baseOutputMax then
            if not EqualValue(recipe.outputProfile, profile) or skillLine and not recipe.professionSkillLineID then
                local updated = {}
                for key, value in pairs(recipe) do updated[key] = value end
                updated.professionSkillLineID = skillLine or updated.professionSkillLineID
                ApplyOutputProfile(updated, profile)
                if not SameRecipeShape(recipe, updated) then updated.revision = (tonumber(recipe.revision) or 0) + 1 end
                bucket.recipesById[id] = updated
                Changed(store)
                NotifyOutputChanged()
            end
            return
        end
    end
end

function Catalog.HasObservedOutputOperation(recipe)
    local profile = type(recipe) == "table" and recipe.outputProfile
    return type(profile) == "table" and profile.source == "multicraft"
        and (profile.baselineOperation == true or recipe.qualityID and profile.bonusKnown == true)
end

function Catalog.InvalidateProfessionOutput(skillLineID, preservePerks)
    if not PositiveInteger(skillLineID) or type(skillLineID) ~= "number" then return end
    local store, professions = ProfStore()
    if not professions then return end
    local baseBucket = professions[tostring(skillLineID)] or professions[skillLineID]
    local function matches(recipeID, professionID, recipeSkillLine)
        if professionID == skillLineID then return true end
        recipeSkillLine = PositiveInteger(recipeSkillLine)
        if recipeSkillLine then return recipeSkillLine == skillLineID end
        if baseBucket or not PositiveInteger(recipeID) then return false end
        local parent, skillLine = ModernProfessionScope(recipeID)
        return skillLine == skillLineID and (not professionID or parent == professionID)
    end

    local sample = activeOutputSample
    if sample and sample.actor == CharacterKey() and sample.build == Build() then
        local professionID = PositiveInteger(sample.professionId)
        if not professionID or matches(sample.id, professionID, sample.professionSkillLineID) then activeOutputSample = nil end
    end

    local changed
    local function clearSavedOperations(recipes, professionID)
        if type(recipes) ~= "table" then return end
        for id, recipe in pairs(recipes) do
            if Catalog.HasObservedOutputOperation(recipe)
                and matches(recipe.recipeID, PositiveInteger(recipe.professionId) or professionID,
                    recipe.professionSkillLineID) then
                local updated = {}
                for field, value in pairs(recipe) do updated[field] = value end
                updated.outputProfile = WithoutOperationProfile(recipe.outputProfile, preservePerks ~= false)
                updated.yieldMax = recipe.outputProfile.outputMax or recipe.yieldMax
                recipes[id] = updated
                changed = true
            end
        end
    end
    for key, bucket in pairs(professions) do
        if not baseBucket or bucket == baseBucket then
            clearSavedOperations(bucket.recipesById, PositiveInteger(bucket.id) or PositiveInteger(key))
        end
    end
    clearSavedOperations(store.recipeQualities)
    if changed then
        Changed(store)
        NotifyOutputChanged()
    end
end

function Catalog.RefreshStoredOutput()
    if not ns.CraftOutput then return end
    local store, professions = ProfStore()
    local changed
    for _, bucket in pairs(professions or {}) do
        for id, recipe in pairs(bucket.recipesById or {}) do
            local current = Catalog.WithCurrentStockYield(recipe)
            local updated = WithoutUnscopedOperation(WithoutFixedVariableOutput(current, bucket.id))
            local profile = current == recipe and updated.learned and updated.outputKind == "item"
                and ResolveOutput(updated, {skipModern = true})
            local stockBuild
            if profile then
                local _, _, recoveredBuild = MissingStockYield(updated, updated.baseOutputMin or updated.yieldMin or updated.yield,
                    updated.baseOutputMax or updated.yieldMax)
                stockBuild = recoveredBuild
            end
            if profile and profile.source == "silas" then profile.source = "recipe-rank" end
            local previousProfile = updated.outputProfile
            local sideEffectsChanged = profile and not SameOutputSideEffects(profile, previousProfile)
            if not stockBuild and sideEffectsChanged and not profile.source and previousProfile then
                -- Stable perks can change independently of a captured operation.
                local fresh = profile
                profile = CopySaved(previousProfile)
                for _, field in ipairs(outputSideFields) do profile[field] = fresh[field] end
            end
            if profile and (stockBuild or (profile.source or sideEffectsChanged) and not EqualValue(profile, previousProfile)) then
                if updated == recipe then
                    updated = {}
                    for key, value in pairs(recipe) do updated[key] = value end
                end
                if stockBuild then updated.stockYieldClientBuild = stockBuild end
                ApplyOutputProfile(updated, profile)
            end
            if updated ~= recipe then
                if not SameRecipeShape(recipe, updated) then updated.revision = (tonumber(recipe.revision) or 0) + 1 end
                bucket.recipesById[id] = updated
                changed = true
            end
        end
    end
    if changed then
        Changed(store)
        if ns.Emit then ns:Emit("CATALOG_CHANGED") end
    end
end

local function RecordLosses(provider, professions)
    local changed, lostProfessions, lostRecipes = false, {}, {}
    for _, bucket in pairs(professions) do
        -- The companion's normal profession roster can omit the class skill.
        local classSkill = ns.target == "forever" and bucket.id == foreverComprehension
        local prof = not classSkill and provider or nil
        local learned = Call(prof, "GetProfessionKnowledge", bucket.name, bucket.id)
        if learned == false then
            if bucket.id then lostProfessions[bucket.id] = true end
            if RevokeProfession(bucket) then changed = true end
        elseif prof and type(prof.GetSkillInfo) == "function" then
            -- FluxUI publishes retained tombstones from an owned, settled native scan.
            local idData = Call(prof, "GetSkillInfo", bucket.id)
            local nameData = bucket.name and Call(prof, "GetSkillInfo", bucket.name)
            local byID = type(idData) == "table" and idData.unlearnedRecipeIDs
            local byName = type(nameData) == "table" and nameData.unlearnedRecipeIDs
            byID = type(byID) == "table" and next(byID) and byID or nil
            byName = type(byName) == "table" and next(byName) and byName or nil
            if byID or byName then
                for id, recipe in pairs(bucket.recipesById or {}) do
                    local modernID = recipe.recipeID
                    if modernID and ((byID and byID[modernID] == true) or (byName and byName[modernID] == true)) then
                        lostRecipes[id] = true
                        if Revocation(bucket, id, L.unlearnedRecipe) then changed = true end
                    end
                end
            end
        end
    end
    return changed, lostProfessions, lostRecipes
end

function Catalog.Refresh()
    local classic = ns.ClassicProfessions
    if classic and classic.IsPreparing and classic.IsPreparing() then return false, L.stillLoading end
    local owner = classic and classic.GetActiveOwner and classic.GetActiveOwner()
    local prof = InventoryProfessions()
    local network = ns.NetworkRecipes
    local known = KnownProfessions(network ~= nil)
    local canReadRecipes = prof and type(prof.ListCachedRecipes) == "function"
    local canReadClassic = (not owner or owner == _G.TradeSkillFrame) and ClassicTradeRowsAvailable()
    local canReadClassicCraft = (not owner or owner == _G.CraftFrame) and Catalog.IsActiveCraftEnchanting(_G.CraftFrame)
    local comprehension = OpenForeverComprehension(known, owner)
    if not canReadClassic and not canReadClassicCraft then publishClassicAvailability(nil) end
    local canRead = canReadRecipes or canReadClassic or canReadClassicCraft or comprehension
    if not canRead and not (network and #known > 0) then
        return false, L.noProvider
    end
    local store, professions = ProfStore()
    if not store then return false, ns.L.newerSave end
    local actor, build = CharacterKey(), Build()
    if network then
        network.RememberCurrentActor(actor)
        ObserveProfessionRoster(store, known)
    end
    if not canRead then return false, L.noProvider end
    local roster = {}
    for _, profession in ipairs(known) do
        roster[#roster + 1] = tostring(profession.id) .. "=" .. profession.name
    end
    local rosterKey = table.concat(roster, ";")
    if rosterKey ~= Catalog.rosterKey then
        Catalog.rosterKey = rosterKey
        snapshotCache = nil
    end
    local changed, lostProfessions, lostRecipes = RecordLosses(prof, professions)
    local open, reason = comprehension
    if not open then open, reason = OpenOwnProfession(known, owner) end
    if not open then
        if changed then Changed(store) end
        publishClassicAvailability(nil, changed)
        return false, reason
    end
    if lostProfessions[open.id] then
        if changed then Changed(store) end
        publishClassicAvailability(nil, changed)
        return false, L.unlearnedProfession
    end
    local useDirect = canReadClassic and not canReadClassicCraft
    local direct, liveRows, rowCount
    if useDirect then direct, liveRows, rowCount = ObserveClassicTradeRows(open, actor, build) end
    if useDirect and not direct then
        if changed then Changed(store) end
        publishClassicAvailability(nil, changed)
        return false, L.stillLoading
    end
    local skillKey, rows, completeness = open.id
    if not direct and canReadRecipes then
        rows, completeness = prof.ListCachedRecipes(skillKey)
        if (type(rows) ~= "table" or #rows == 0) and open.name then
            skillKey = open.name
            rows, completeness = prof.ListCachedRecipes(skillKey)
        end
    end
    if not direct and type(rows) ~= "table" and open.id ~= ENCHANTING and not comprehension then
        if changed then Changed(store) end
        return false, L.noRecipes
    end

    local observed, duplicate, higherRanks = {}, {}, {}
    local professionKey = tostring(open.id)
    local bucket = professions[professionKey]
    local function record(recipe)
        if recipe and not lostRecipes[recipe.id] then
            if observed[recipe.id] then duplicate[recipe.id] = true end
            observed[recipe.id] = recipe
            if recipe.supersededByRecipeID then higherRanks[recipe.supersededByRecipeID] = true end
        end
    end
    if direct then
        for _, recipe in ipairs(direct) do record(recipe) end
    else
        local groups = not canReadClassicCraft and LegacyGroups(false)
        for _, row in ipairs(type(rows) == "table" and rows or {}) do
            local recipe = NormalizeRow(row, open, completeness, actor, build)
            if recipe and row.legacy then ClassifyLegacyRecipe(recipe, groups and groups[tonumber(row.recipeID)]) end
            record(recipe)
        end
    end
    -- The inventory owner intentionally only caches recipes that make items.
    -- Supplement the open Enchanting catalog from its native recipe list.
    if open.id == ENCHANTING then
        local enchants, craftRows, craftCount = Catalog.GetOpenEnchantRecipes(owner, canReadClassicCraft)
        if canReadClassicCraft then liveRows, rowCount = craftRows, craftCount end
        for _, recipe in ipairs(enchants or {}) do
            if not lostRecipes[recipe.id] and not observed[recipe.id] then
                recipe.professionName = open.name
                observed[recipe.id] = recipe
            end
        end
    end
    -- Class recipes can be absent from the normal profession roster and the item cache.
    if comprehension then
        local api = C_TradeSkillUI
        local checked = {}
        local function observe(ids)
            if (issecretvalue and issecretvalue(ids)) or type(ids) ~= "table"
                or (canaccesstable and not canaccesstable(ids)) then return end
            for _, value in ipairs(ids) do
                local id = PositiveInteger(value)
                if id and not observed[id] and not checked[id] then
                    checked[id] = true
                    if Call(api, "IsRecipeInSkillLine", id, open.id) == true then
                        local info = Call(api, "GetRecipeInfo", id)
                        if not (issecretvalue and issecretvalue(info)) and type(info) == "table"
                            and (not canaccesstable or canaccesstable(info)) and PositiveInteger(info.recipeID) == id
                            and not (issecretvalue and issecretvalue(info.learned)) then
                            if info.learned == true then
                                record(NormalizeRow({recipeID = id, skillLineID = open.id}, open, "native", actor, build, info))
                            elseif info.learned == false and bucket then
                                lostRecipes[id] = true
                                if Revocation(bucket, id, L.unlearnedRecipe) then changed = true end
                            end
                        end
                    end
                end
            end
        end
        observe(Call(api, "GetFilteredRecipeIDs"))
        -- The native list is subject to search and learned/unlearned filters.
        local version, clientBuild = Call(_G, "GetBuildInfo")
        if not (issecretvalue and issecretvalue(version)) and version == "1.60.1"
            and PositiveInteger(clientBuild) == 71139 then observe(foreverComprehensionRecipes) end
    end
    -- The native list may supply only the first rank. Qualify a directly
    -- observed higher sibling against the same open profession before using it.
    for id in pairs(higherRanks) do
        if not observed[id] and not lostRecipes[id] then
            observed[id] = NormalizeRow({recipeID = id, skillLineID = open.id}, open, completeness, actor, build)
        end
    end
    local availabilityOwner = useDirect and _G.TradeSkillFrame or canReadClassicCraft and _G.CraftFrame
    local tradeAliasesChanged = useDirect and ObserveClassicRecipeAliases(bucket, liveRows, observed, duplicate)
    local craftAliasesChanged = canReadClassicCraft and ObserveClassicCraftAliases(bucket, liveRows, observed)
    local aliasesChanged = tradeAliasesChanged or craftAliasesChanged
    if aliasesChanged then changed = true end
    local availability = buildClassicAvailability(availabilityOwner, open, liveRows, rowCount, observed, duplicate, bucket)
    local cache = network and not direct and Call(prof, "GetSkillInfo", skillKey)
    local scannedAt = type(cache) == "table" and PositiveInteger(cache.scannedAt)
    local firstObservedAt = network and (Call(_G, "GetServerTime") or Call(_G, "time"))
    local observationsChanged
    for id, recipe in pairs(observed) do
        if not bucket then
            bucket = { id = open.id, name = open.name, recipesById = {}, observed = true }
            professions[professionKey] = bucket
        end
        bucket.recipesById = bucket.recipesById or {}
        bucket.name = open.name
        bucket.observed = true
        if recipe.legacy and duplicate[id] then
            recipe.completeness = "partial"
            recipe.blocker = L.duplicateIdentity
        end
        local old = bucket.recipesById[id]
        local merged = MergeRecipe(old, recipe, lostRecipes)
        if old ~= merged then
            bucket.recipesById[id] = merged
            changed = true
        end
        if network and recipe.outputKind == "item" and not recipe.loading
            and (recipe.completeness == "complete" or recipe.nativePreview) then
            bucket.observedAtByRecipe = bucket.observedAtByRecipe or {}
            local previous = bucket.observedAtByRecipe[id]
            local observedAt = scannedAt or (not previous and PositiveInteger(firstObservedAt))
            if observedAt and (not previous or observedAt > previous) then
                bucket.observedAtByRecipe[id] = observedAt
                observationsChanged = true
            end
        end
    end
    if network and bucket then
        local rank, maximum = PositiveInteger(open.rank), PositiveInteger(open.maxRank)
        if rank and maximum and rank <= maximum and (bucket.skillRank ~= rank or bucket.skillMax ~= maximum) then
            bucket.skillRank, bucket.skillMax = rank, maximum
            observationsChanged = true
        end
    end
    if observationsChanged then store.networkRevision = (store.networkRevision or 0) + 1 end
    publishClassicAvailability(availability, changed)
    if changed then Changed(store) end
    if aliasesChanged and ns.Emit then ns:Emit("CATALOG_CHANGED") end
    return true, changed
end

function Catalog.IsUsableClassicRecipeAlias(source, current)
    return type(source) == "table" and source.learned == true
        and type(current) == "table" and current.learned == true
        and current.completeness == "complete" and source.professionId == current.professionId
end

function Catalog.Snapshot()
    local store, professions = ProfStore()
    if not store then store, professions = {}, {} end
    local clientBuild = Catalog.CurrentClientBuild()
    if snapshotCache and snapshotCache.store == store and snapshotCache.revision == store.revision
        and snapshotCache.clientBuild == clientBuild then
        return snapshotCache.value
    end
    local snapshot = {
        recipesById = {}, byOutput = {}, learnedRecipeCounts = {}, unobservedProfessions = {}, invalidatedRecipes = {},
        classicRecipeAliases = {}, classicRecipeAliasSourcesById = {},
        revision = tonumber(store.revision) or 0,
        characterKey = CharacterKey(), build = Build(),
    }
    local rank = {}
    for _, bucket in pairs(professions) do
        for id, saved in pairs(bucket.recipesById or {}) do
            local recipe = Catalog.WithCurrentStockYield(saved)
            local quality = recipe.learned ~= true and 0 or (recipe.completeness == "complete" and 2 or 1)
            if rank[id] == nil or quality > rank[id] then
                rank[id] = quality
                snapshot.recipesById[id] = WithoutUnscopedOperation(WithoutFixedVariableOutput(recipe, bucket.id))
            end
        end
    end
    for _, bucket in pairs(professions) do
        for id, target in pairs(bucket.classicRecipeAliases or {}) do
            local recipe, live = snapshot.recipesById[id], snapshot.recipesById[target]
            if Catalog.IsUsableClassicRecipeAlias(recipe, live) then
                snapshot.classicRecipeAliases[id] = target
                local sources = snapshot.classicRecipeAliasSourcesById[target] or {}
                sources[#sources + 1] = id
                snapshot.classicRecipeAliasSourcesById[target] = sources
            end
        end
    end
    for _, sources in pairs(snapshot.classicRecipeAliasSourcesById) do table.sort(sources) end
    for id, recipe in pairs(snapshot.recipesById) do
        if recipe.learned == false then
            snapshot.invalidatedRecipes[id] = recipe.blocker or true
        elseif recipe.learned == true and not snapshot.classicRecipeAliases[id] then
            if recipe.characterKey == snapshot.characterKey and recipe.professionId then
                local key = tostring(recipe.professionId)
                local counts = snapshot.learnedRecipeCounts
                counts[key] = (counts[key] or 0) + 1
            end
            if recipe.outputKind == "item" and recipe.outputItemID and not recipe.supersededByRecipeID then
                local list = snapshot.byOutput[recipe.outputItemID]
                if not list then list = {}; snapshot.byOutput[recipe.outputItemID] = list end
                list[#list + 1] = id
            end
        end
    end
    for _, list in pairs(snapshot.byOutput) do
        if #list > 1 then table.sort(list, function(a, b) return tostring(a) < tostring(b) end) end
    end
    for _, profession in ipairs(KnownProfessions()) do
        local bucket = profession.id and professions[tostring(profession.id)]
        if not (bucket and bucket.observed) then
            snapshot.unobservedProfessions[#snapshot.unobservedProfessions + 1] = {
                id = profession.id, name = profession.name,
                message = L.discover:format(profession.name),
            }
        end
    end
    -- Explicit output selections resolve for the local queue without becoming
    -- automatic producers or additional learned rows in the profession book.
    for _, key in ipairs({"recipeLevels", "recipeQualities"}) do
        local variants = type(store[key]) == "table" and store[key] or {}
        for id, recipe in pairs(variants) do
            local base = type(recipe) == "table" and snapshot.recipesById[recipe.recipeID]
            if base and base.learned == true and base.outputKind == "item" and not base.supersededByRecipeID
                and base.professionId == recipe.professionId and recipe.characterKey == snapshot.characterKey
                and tostring(recipe.build) == tostring(snapshot.build) then
                snapshot.recipesById[id] = WithoutUnscopedOperation(recipe)
            end
        end
    end
    snapshotCache = { store = store, revision = store.revision, clientBuild = clientBuild, value = snapshot }
    return snapshot
end

local storageProfessionIndex

function Catalog.GetStorageProfessionIndex()
    local snapshot = Catalog.Snapshot()
    local db = Catalog.GetAccountDatabase(false)
    local catalog = db and db.catalog
    local characters = type(catalog) == "table" and catalog.characters or nil
    if storageProfessionIndex and storageProfessionIndex.snapshot == snapshot
        and storageProfessionIndex.characters == characters then
        return storageProfessionIndex.byItem
    end

    local byItem = {}
    local function associate(itemID, profession, name)
        itemID = PositiveInteger(itemID)
        if not itemID then return end
        local associations = byItem[itemID]
        if not associations then associations = {}; byItem[itemID] = associations end
        local previous = associations[profession]
        local fallback = tostring(profession)
        if previous == nil or previous == fallback or name ~= fallback and name < previous then
            associations[profession] = name
        end
    end

    local function collect(recipe, characterKey, build)
        if type(recipe) ~= "table" or recipe.learned ~= true or recipe.completeness ~= "complete"
            or recipe.characterKey ~= characterKey or tostring(recipe.build) ~= tostring(build)
            or recipe.supersededByRecipeID then return end
        local profession = PositiveInteger(recipe.professionId)
        if not profession then return end
        local name = recipe.professionName
        if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then
            name = tostring(profession)
        end
        if recipe.outputKind == "item" then associate(recipe.outputItemID, profession, name) end
        for _, reagent in ipairs(recipe.reagents or {}) do associate(reagent.itemID, profession, name) end
        for _, choice in ipairs(recipe.reagentChoices or {}) do
            for _, reagent in ipairs(choice.reagents or {}) do associate(reagent.itemID, profession, name) end
        end
    end

    if snapshot.characterKey and snapshot.build then
        for id, recipe in pairs(snapshot.recipesById) do
            if not snapshot.classicRecipeAliases[id] then collect(recipe, snapshot.characterKey, snapshot.build) end
        end

        -- These catalog buckets are written by the account's own profession
        -- observations. Read other characters only for item classification.
        -- Those buckets stay read-only during this character's session.
        if type(characters) == "table" and PositiveInteger(snapshot.build) then
            for key, character in pairs(characters) do
                local builds = type(character) == "table" and character.builds
                local saved = key ~= snapshot.characterKey and type(key) == "string" and key ~= ""
                    and type(builds) == "table" and builds[snapshot.build]
                local professions = type(saved) == "table" and saved.professions
                for _, bucket in pairs(type(professions) == "table" and professions or {}) do
                    local recipes = type(bucket) == "table" and bucket.observed == true and bucket.recipesById
                    local aliases = recipes and bucket.classicRecipeAliases
                    for id, recipe in pairs(type(recipes) == "table" and recipes or {}) do
                        local target = type(aliases) == "table" and recipes[aliases[id]]
                        if not (Catalog.IsUsableClassicRecipeAlias(recipe, target) and target.characterKey == key
                            and tostring(target.build) == tostring(snapshot.build)) then
                            collect(recipe, key, snapshot.build)
                        end
                    end
                end
            end
        end
    end
    storageProfessionIndex = { snapshot = snapshot, characters = characters, byItem = byItem }
    return byItem
end

function Catalog.Get(recipeId)
    return Catalog.Snapshot().recipesById[recipeId]
end

function Catalog.GetRecipeForQueue(recipeId, snapshot)
    snapshot = snapshot or Catalog.Snapshot()
    local recipe = snapshot.recipesById[recipeId]
    local alias = snapshot.classicRecipeAliases and snapshot.classicRecipeAliases[recipeId]
    local current = alias and snapshot.recipesById[alias]
    if not (current and alias ~= recipeId and current.id == alias and PositiveInteger(current.legacySpellID)
        and Catalog.IsUsableClassicRecipeAlias(recipe, current) and recipe.completeness == "complete"
        and recipe.characterKey == snapshot.characterKey and current.characterKey == snapshot.characterKey
        and recipe.build == snapshot.build and current.build == snapshot.build) then return recipe end
    local key = ClassicRecipeAliasKey(recipe)
    if not key or ClassicRecipeAliasKey(current) ~= key then return recipe end
    local view = {}
    for field, value in pairs(current) do view[field] = value end
    -- Existing tasks keep their saved identity and revision when the link fills in.
    view.id, view.revision = recipeId, recipe.revision
    return view, alias
end

local function SelectedRecipeContext(recipeID)
    if not PositiveInteger(recipeID) or Catalog.IsForeignSession() then return end
    local snapshot = Catalog.Snapshot()
    local base = snapshot.recipesById[recipeID]
    if not (base and base.id == recipeID and base.learned == true and base.outputKind == "item"
        and not base.supersededByRecipeID and base.characterKey == snapshot.characterKey) then return end
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    local form = page and page.SchematicForm
    if not (form and form.IsVisible and form:IsVisible() and page.IsVisible and page:IsVisible()) then return end
    return snapshot, base, form
end

local function RememberSelectedRecipe(recipe, field)
    local store = Store()
    if not store then return end
    store[field] = type(store[field]) == "table" and store[field] or {}
    local old = store[field][recipe.id]
    recipe.revision = old and (tonumber(old.revision) or 1) or 1
    if old and (not SameRecipeShape(old, recipe) or old.outputLink ~= recipe.outputLink) then
        recipe.revision = recipe.revision + 1
    end
    if EqualValue(old, recipe) then return old end
    store[field][recipe.id] = recipe
    Changed(store)
    return recipe
end

function Catalog.ObserveSelectedRecipeLevel(recipeID, expectedLevel)
    local snapshot, base, form = SelectedRecipeContext(recipeID)
    if not form then return end
    local selected, schematic = Call(ns.CraftOutputModern, "ReadSelectedLeveledOutput", recipeID, form)
    if not (selected and selected.recipeID == recipeID and PositiveInteger(selected.recipeLevel)
        and (not expectedLevel or selected.recipeLevel == expectedLevel) and selected.qualityGuaranteed == true
        and PositiveInteger(selected.itemID) and ItemIDFromLink(selected.hyperlink) == selected.itemID
        and type(schematic) == "table" and type(schematic.reagentSlotSchematics) == "table") then return end

    local types = Enum and Enum.CraftingReagentType
    local slotTypes = Enum and Enum.TradeskillSlotDataType
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        if not (slotTypes and (slot.dataSlotType == slotTypes.Reagent or slot.dataSlotType == slotTypes.ModifiedReagent)
            and (slot.required == true or types and slot.reagentType == types.Basic)) then return end
    end
    local choices = ReagentChoices(schematic)
    if not choices or #choices ~= 1 then return end
    local reagents = NormalizeReagents(choices[1].reagents)
    if not reagents or selected.reagents and not EqualValue(reagents, selected.reagents) then return end
    local id = ("level:%d:%d"):format(recipeID, selected.recipeLevel)
    local recipe = {id = id, recipeID = recipeID, recipeLevel = selected.recipeLevel,
        name = ns.L.craftOutputRecipeLevelName:format(base.name, selected.recipeLevel), icon = base.icon,
        professionId = base.professionId, professionSkillLineID = base.professionSkillLineID,
        professionName = base.professionName, outputKind = "item",
        outputItemID = selected.itemID, outputLink = selected.hyperlink, learned = true, completeness = "complete",
        characterKey = snapshot.characterKey, build = snapshot.build, reagents = reagents, reagentChoices = choices,
        baseOutputMin = schematic.quantityMin, baseOutputMax = schematic.quantityMax,
        constraints = base.constraints}
    local profile = ResolveOutput(recipe, {skipOperation = true, schematic = schematic})
    if not profile or profile.skillOutput then return end
    ApplyOutputProfile(recipe, profile)
    return RememberSelectedRecipe(recipe, "recipeLevels")
end

function Catalog.ObserveSelectedRecipeQuality(recipeID, expectedQuality)
    local snapshot, base, form = SelectedRecipeContext(recipeID)
    if not form then return end
    local selected, operation, modified, schematic = Call(ns.CraftOutputModern, "ReadSelectedOutput", recipeID, form)
    if not (selected and selected.recipeID == recipeID and selected.recipeLevel == nil
        and PositiveInteger(selected.qualityID) and PositiveInteger(selected.craftingQuality)
        and (not expectedQuality or selected.qualityID == expectedQuality)
        and selected.qualityGuaranteed == true and selected.applyConcentration == false
        and type(selected.reagentChoice) == "table" and type(selected.reagentChoice.reagents) == "table"
        and type(schematic) == "table" and PositiveInteger(schematic.quantityMin)
        and PositiveInteger(schematic.quantityMax) and schematic.quantityMax >= schematic.quantityMin
        and operation and operation.guaranteedCraftingQualityID == selected.qualityID) then return end
    local adapter = ns.InventoryAdapter
    local variant = adapter and adapter.CraftVariantKey and adapter.CraftVariantKey(selected.itemID, selected.hyperlink)
    local reagents = NormalizeReagents(selected.reagentChoice.reagents)
    if not variant or not reagents or not EqualValue(reagents, selected.reagents) then return end
    local id = ("quality:%d:%d"):format(recipeID, selected.qualityID)
    local recipe = {id = id, recipeID = recipeID, qualityID = selected.qualityID,
        craftingQuality = selected.craftingQuality, outputVariantKey = variant,
        name = ns.L.craftOutputRecipeQualityName:format(base.name, selected.craftingQuality), icon = base.icon,
        professionId = base.professionId, professionSkillLineID = base.professionSkillLineID,
        professionName = base.professionName, outputKind = "item",
        outputItemID = selected.itemID, outputLink = selected.hyperlink, learned = true, completeness = "complete",
        characterKey = snapshot.characterKey, build = snapshot.build, reagents = reagents,
        reagentChoices = {CopySaved(selected.reagentChoice)}, constraints = base.constraints,
        baseOutputMin = schematic.quantityMin, baseOutputMax = schematic.quantityMax}
    local profile = ResolveOutput(recipe, {schematic = schematic, form = form,
        operationInfo = operation, craftingReagents = modified})
    if not profile or profile.skillOutput then return end
    ApplyOutputProfile(recipe, Catalog.StoredOutputProfile(profile, recipeID))
    return RememberSelectedRecipe(recipe, "recipeQualities")
end

-- Read-only summaries for UI; never included in Snapshot/eligible planning.
function Catalog.OtherCharacters()
    local db = Catalog.GetAccountDatabase(false)
    local chars = db and db.catalog and db.catalog.characters or {}
    local out = {}
    for key, record in pairs(chars) do
        if key ~= CharacterKey() then
            local builds = record.builds or {}
            local current = builds[Build()]
            if current then
                local professionCount, recipeCount = 0, 0
                for _, bucket in pairs(current.professions or {}) do
                    professionCount = professionCount + 1
                    for _ in pairs(bucket.recipesById or {}) do recipeCount = recipeCount + 1 end
                end
                out[#out + 1] = { characterKey = key, professionCount = professionCount,
                    recipeCount = recipeCount, informationalOnly = true }
            end
        end
    end
    return out
end

return Catalog
