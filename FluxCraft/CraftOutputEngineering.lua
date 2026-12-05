local _, FC = ...
local Salvage = FC.CraftOutputSalvage
if not Salvage then return end

local Engineering = {}
FC.CraftOutputEngineering = Engineering

local profession, skillLine, dragonSkillLine = 202, 2875, 2827
local invent, inventDisplayItem, scrap = 447312, 224640, 219150
local rummage, pilfer, toolbox = 382374, 447311, 222863
local scour, disassemble = 447310, 447313

-- ItemSalvageLoot 87 recognizes these 15 prototypes on both Retail pins.
-- Its one treasure table does not publish notes or recovered scrap counts.
local prototypes = {
    [221871] = true, [221875] = true, [221879] = true, [221903] = true, [221907] = true,
    [221944] = true, [221948] = true, [221952] = true, [221956] = true, [221958] = true,
    [221960] = true, [221961] = true, [221963] = true, [221965] = true, [227890] = true,
}

-- ItemSalvageLoot 89 matches on the pinned Retail builds. Its treasure IDs
-- differ by input, and do not establish which components can drop from each.
local pilferInputs = {}
for _, itemID in ipairs({
    4359, 4371, 4375, 4382, 4387, 4389, 4404, 7191, 9060, 10558,
    10559, 10560, 10561, 15994, 16000, 16006, 18631, 23782, 23783, 23784,
    23785, 23786, 23787, 39681, 39682, 39683, 60224, 67749, 77467, 144329,
    172934, 172936, 172937, 198183, 198184, 198185, 198186, 198187, 198188, 198192,
    198193, 198194, 198195, 198196, 198197, 198198, 198199, 198200, 198201, 198202,
    198203, 221853, 221854, 221855, 221856, 221857, 221858, 221859, 221860, 221861,
    221862, 221863, 221864, 221865, 221866, 221867, 221868, 221869, 221870,
}) do pilferInputs[itemID] = true end

-- Rummage's two tooltip conditions map to earned Scrapper perks.
local rummageEffects = {
    {kind = "engineering-rummage-parts", perkID = 8249, guaranteed = false},
    {kind = "engineering-rummage-treasure", perkID = 8255, guaranteed = false},
}
local pilferEffects = {
    {kind = "engineering-pilfer-components", perkID = 12916, guaranteed = false},
    -- Both Retail pins link these Scrapper milestones to tokenizer effect
    -- 256 (one additional maximum Scrap). The descriptions say "most
    -- sources" and do not establish an absolute or combined cap.
    {kind = "engineering-scrapper-ten", perkID = 12893, itemID = scrap},
    {kind = "engineering-scrapper-twenty", perkID = 12891, itemID = scrap},
}

-- Trait 129279's label 3475 maps to these equipment recipes on both Retail
-- pins. The item IDs are the fixed CraftedItemID rows for those spells.
local professionEquipment = {
    [447322] = 221786, [447323] = 221787, [447324] = 221788, [447325] = 221789,
    [447326] = 221790, [447327] = 221791, [447328] = 221792, [447329] = 221793,
    [447330] = 221795, [447331] = 221796, [447332] = 221797, [447333] = 221798,
    [447334] = 221799, [447335] = 221800,
}
local equipmentEffects = {{kind = "engineering-scrap", perkID = 12828, itemID = scrap, guaranteed = false}}
local inventScrap = {{kind = "engineering-scrap", perkID = 12924, itemID = scrap, guaranteed = false}}

-- Trait 129383 (perk 12908) and spell label 3474 identify Parts recipes.
-- CraftingDataItemQuality lists exactly three successive item IDs for each.
local firstPartItem = {
    [447336] = 221853, [447337] = 221856, [447338] = 221859,
    [447339] = 221862, [447340] = 221865, [447341] = 221868,
    [447353] = 221911, [447354] = 221914, [447355] = 221917,
    [447356] = 221920, [447357] = 221923, [447358] = 221926,
    [447360] = 221932, [447361] = 221935, [447362] = 221938,
    [447363] = 221941, [459299] = 225987,
}
local partsEffects = {{kind = "engineering-scrap", perkID = 12908, itemID = scrap, guaranteed = false}}

-- Creation 25 (72239) requires the learned sibling recipe and produces its
-- first quality. CraftingDataItemQuality supplies each exact bomb variant.
local dragonBombs = {
    [382322] = {items = {[198278] = true, [198279] = true, [198280] = true}, schematic = 382357, bonusItem = 198210},
    [382323] = {items = {[198292] = true, [198293] = true, [198294] = true}, schematic = 386670, bonusItem = 199193},
    [382330] = {items = {[198239] = true, [198240] = true, [198241] = true}, schematic = 382355, bonusItem = 198207},
    [382343] = {items = {[198228] = true, [198229] = true, [198230] = true}, schematic = 382356, bonusItem = 198213},
    [407005] = {items = {[204823] = true, [204825] = true, [204826] = true}, schematic = 407006, bonusItem = 204827},
}
local bombEffects = {{kind = "engineering-ez-thro", perkID = 8161, guaranteed = false}}

-- Pieces Parts 30 (72349) can yield a random Rousing element. Spell label
-- 1693 and skill category 1718 identify these Dragon Isles Parts recipes.
local dragonParts = {
    [382345] = 198201, [382375] = 198183, [382376] = 198186, [382377] = 198189,
    [382378] = 198192, [382379] = 198195, [382380] = 198198,
}
local rousingEffects = {{kind = "engineering-rousing", perkID = 8246, guaranteed = false}}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function professionMatches(professionID, expectedSkillLine)
    return safe(professionID) and (professionID == profession or professionID == (expectedSkillLine or skillLine))
end

local function partItemMatches(itemID, first)
    return type(itemID) == "number" and itemID >= first and itemID <= first + 2 and itemID % 1 == 0
end

local function readDragonSideEffects(recipeID, itemID, part, bomb)
    if itemID ~= nil then
        if part and not partItemMatches(itemID, part) then return end
        if bomb and not bomb.items[itemID] then return end
    end
    local config = Salvage.ReadContext(recipeID, dragonSkillLine, true)
    if not config then return end
    local effects = {}
    Salvage.AppendEarned(effects, config, part and rousingEffects or bombEffects)
    if #effects == 0 then return end
    if bomb then
        if not Salvage.ReadContext(bomb.schematic, dragonSkillLine, true) then return end
        effects[1].itemID, effects[1].craftingQuality = bomb.bonusItem, 1
    end
    return {effects = effects}
end

function Engineering.UsesProfessionBag(recipeID)
    return safe(recipeID) and recipeID == pilfer
end

function Engineering.GetScrapOperation(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or not safe(inputItemID) then return end
    local operation, quantity
    if recipeID == scour and inputItemID == scrap then
        operation, quantity = "scour", 5
    elseif recipeID == disassemble and prototypes[inputItemID] then
        operation, quantity = "disassemble", 1
    end
    if operation then
        return {recipeID = recipeID, inputItemID = inputItemID,
            conversion = {inputQuantity = quantity, engineeringOperation = operation}}
    end
end

function Engineering.ReadSideEffects(recipe)
    if FC.target ~= "retail" or not safe(recipe) or type(recipe) ~= "table" or (canaccesstable and not canaccesstable(recipe))
        or not safe(recipe.legacy) or recipe.legacy or not safe(recipe.recipeID) then return end
    local recipeID, itemID, professionID = recipe.recipeID, recipe.outputItemID, recipe.professionId
    if type(recipeID) ~= "number" or not safe(itemID) or not safe(professionID) then return end
    local dragonPart, dragonBomb = dragonParts[recipeID], dragonBombs[recipeID]
    if dragonPart or dragonBomb then
        if professionID ~= nil and not professionMatches(professionID, dragonSkillLine) then return end
        return readDragonSideEffects(recipeID, itemID, dragonPart, dragonBomb)
    end
    if professionID ~= nil and not professionMatches(professionID) then return end
    local invention = recipeID == invent
    local part = firstPartItem[recipeID]
    if part then
        if itemID ~= nil and not partItemMatches(itemID, part) then return end
    else
        local nominalItemID = invention and inventDisplayItem or professionEquipment[recipeID]
        if not nominalItemID or (itemID ~= nil and itemID ~= nominalItemID) then return end
    end
    local config = Salvage.ReadContext(recipeID, skillLine, true)
    if not config then return end

    local effects = {}
    Salvage.AppendEarned(effects, config, invention and inventScrap or part and partsEffects or equipmentEffects)
    if #effects == 0 then return end
    if invention then
        -- Invent can produce different notes as discoveries progress.
        effects[#effects + 1] = {kind = "engineering-invent-notes", perkID = 12924, guaranteed = false}
        effects[#effects + 1] = {kind = "engineering-spare-parts", perkID = 12924, guaranteed = false}
    end
    return {effects = effects}
end

-- The two item-use spells consume only their own notes and each has a
-- one-item Create Item effect. Neither spell is a learned craft-list recipe.
local rearrangeNotes = {[219191] = 448280, [221968] = 448282}
local ideas, notesPerUse = 219192, 15
local notesBuilds = {["12.1.5"] = 70961, ["12.1.7"] = 71138}

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value, second = pcall(method, ...)
    if ok and safe(value) then return value, safe(second) and second or nil end
end

local eraBuilds = {["1.15.9"] = 70576}
local anniversaryBuilds = {["2.5.6"] = 70577}
local historicalWrathBuilds = {["3.4.3"] = 54261, ["3.4.5"] = 63697}
local reloadBuilds = {
    forever = {["1.60.1"] = 71139},
    era = eraBuilds,
    anniversary = anniversaryBuilds,
    classic = historicalWrathBuilds,
}

local function matchesPinnedBuild(builds)
    local version, build = call(_G, "GetBuildInfo")
    local expected = builds[version]
    return expected ~= nil and tonumber(build) == expected
end

function Engineering.Get(recipeID, professionID)
    if not safe(recipeID) or not safe(professionID) then return end
    if FC.target == "retail" and recipeID == invent and professionMatches(professionID) then
        return {kind = "engineering-invent", recipeID = invent, skillLineID = skillLine, nominalItemID = inventDisplayItem}
    end
    local target = FC.enchantingTarget or FC.target
    local builds = reloadBuilds[target]
    if not builds or recipeID ~= 13240
        or (professionID ~= profession and not (target == "forever" and professionID == 2941)) then return end
    if matchesPinnedBuild(builds) then
        -- The reload consumes one mortar and creates its replacement with six charges.
        return {kind = "engineering-reload", recipeID = recipeID, skillLineID = target == "forever" and 2941 or profession,
            nominalItemID = 10577, nominalQuantity = 1, charges = 6, netStock = 0}
    end
end

function Engineering.GetLegacyReload(recipe, professionID)
    if safe(recipe.outputItemID) and recipe.outputItemID == 10577
        and safe(recipe.legacyFingerprint) and recipe.legacyFingerprint == "10577:1:1:3860x1:10505x3:10577x1" then
        return Engineering.Get(13240, professionID)
    end
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function integer(value)
    return safe(value) and type(value) == "number" and value < math.huge and value % 1 == 0
end

-- The pinned Anniversary and Wrath effects create one machine with five
-- charges. Each charge invokes a separate Create Item effect for 200 rounds.
local ammunitionMachines = {
    [30347] = {34504, 45171, 23773}, -- Adamantite Shell Machine
    [43676] = {20475, 43674, 33803}, -- Adamantite Arrow Maker
}
local legacyDeviceBuilds = {
    anniversary = anniversaryBuilds,
    classic = historicalWrathBuilds,
}

-- A separate on-use spell converts a reagent and leaves the device in bags.
local reusableDevices = {
    [19567] = {15846, 19566, 8150, 15409, 165, 250}, -- Salt Shaker
    [21940] = {17716, 21935, 159, 17202, 202, 190}, -- Snowmaster 9000
}

-- An expendable kit and its separate potion reagent are both consumed on use.
local injectorKits = {
    [56476] = {37567, 48807, 33447, 41166}, -- Healing Injector Kit
    [56477] = {42546, 56403, 33448, 42545}, -- Mana Injector Kit
}

local function knownLegacyDevice(recipe, devices, builds)
    if not builds or not readableTable(recipe)
        or not safe(recipe.legacy) or recipe.legacy ~= true
        or not safe(recipe.learned) or recipe.learned == false
        or not safe(recipe.outputKind) or recipe.outputKind ~= "item"
        or not integer(recipe.legacySpellID) or not integer(recipe.outputItemID) then return end
    local device = devices[recipe.legacySpellID]
    if not device or recipe.outputItemID ~= device[1] then return end

    local declared, skill = recipe.professionId, recipe.professionSkillLineID
    if not safe(declared) or not safe(skill) or (skill ~= nil and skill ~= profession) then return end
    if declared ~= nil and declared ~= profession then
        local clients = FC.Clients
        local resolve = clients and clients.ProfessionSkillLineID
        if not resolve or resolve(declared, recipe.professionName) ~= profession then return end
    elseif declared == nil and skill ~= profession then return end
    if matchesPinnedBuild(builds) then return device end
end

local function knownAmmunitionMachine(recipe)
    return knownLegacyDevice(recipe, ammunitionMachines, legacyDeviceBuilds[FC.enchantingTarget or FC.target])
end

local function knownReusableDevice(recipe)
    local target = FC.enchantingTarget or FC.target
    local builds = target == "era" and eraBuilds or legacyDeviceBuilds[target]
    return knownLegacyDevice(recipe, reusableDevices, builds)
end

function Engineering.ReadLegacyDeviceYield(recipe)
    if knownAmmunitionMachine(recipe) or knownReusableDevice(recipe) then return 1, 1 end
end

function Engineering.GetAmmunitionMachineOutput(recipe)
    local machine = knownAmmunitionMachine(recipe)
    if machine then
        return {recipeID = recipe.legacySpellID, itemID = machine[1], useSpellID = machine[2],
            ammunitionItemID = machine[3], unitsPerUse = 200, charges = 5}
    end
end

function Engineering.GetInjectorKitUse(recipe)
    if (FC.enchantingTarget or FC.target) ~= "classic" then return end
    local kit = knownLegacyDevice(recipe, injectorKits, historicalWrathBuilds)
    if kit then
        return {recipeID = recipe.legacySpellID, itemID = kit[1], useSpellID = kit[2],
            potionItemID = kit[3], potionQuantity = 20, injectorItemID = kit[4], injectorQuantity = 20}
    end
end

function Engineering.GetReusableDeviceUse(recipe)
    local device = knownReusableDevice(recipe)
    if device then
        return {recipeID = recipe.legacySpellID, itemID = device[1], useSpellID = device[2],
            inputItemID = device[3], inputQuantity = 1, createdItemID = device[4], createdQuantity = 1,
            requiredProfessionID = device[5], requiredSkill = device[6]}
    end
end

local function readCarriedItem(bag, slot)
    local bags = Enum and Enum.BagIndex
    if FC.target ~= "retail" or not bags or not integer(bags.Backpack) or not integer(bags.ReagentBag)
        or not integer(bag) or bag < bags.Backpack or bag > bags.ReagentBag or not integer(slot) or slot < 1 then return end
    local item = call(C_Container, "GetContainerItemInfo", bag, slot)
    if readableTable(item) and integer(item.itemID) and item.itemID > 0
        and safe(item.hyperlink) and type(item.hyperlink) == "string" then return item.itemID, item.hyperlink end
end

local function readNotes(itemID, link)
    local spellID = rearrangeNotes[itemID]
    if not spellID or tonumber(link:match("|Hitem:(%d+)[:|]")) ~= itemID then return end
    local version, build = call(_G, "GetBuildInfo")
    if not notesBuilds[version] or tonumber(build) ~= notesBuilds[version] then return end
    local _, itemSpellID = call(C_Item, "GetItemSpell", link)
    if itemSpellID ~= spellID then return end
    local info = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", skillLine)
    if not (readableTable(info) and safe(info.professionID) and info.professionID == skillLine
        and safe(info.parentProfessionID) and info.parentProfessionID == profession
        and integer(info.skillLevel) and info.skillLevel >= 1) then return end
    return {spellID = spellID, inputItemID = itemID, inputQuantity = notesPerUse, outputItemID = ideas, outputQuantity = 1}
end

function Engineering.ReadCarriedNotes(bag, slot)
    local itemID, link = readCarriedItem(bag, slot)
    if itemID then return readNotes(itemID, link) end
end

local function conversionItemName(itemID)
    local name = call(C_Item, "GetItemNameByID", itemID)
    if type(name) == "string" and name ~= "" then return name end
    return FC.L.craftOutputItemNames[itemID] or FC.L.item:format(itemID)
end

local function addItemConversionTooltip(tooltip, data)
    if tooltip ~= GameTooltip or not tooltip or tooltip:IsForbidden() or not readableTable(data)
        or not safe(data.guid) or type(data.guid) ~= "string" or data.guid == "" then return end
    local location = call(C_Item, "GetItemLocation", data.guid)
    if not (readableTable(location) and call(location, "IsBagAndSlot", location) == true
        and call(C_Item, "GetItemGUID", location) == data.guid) then return end
    local bag, slot = call(location, "GetBagAndSlot", location)
    local itemID, link = readCarriedItem(bag, slot)
    if not itemID then return end
    local profile = readNotes(itemID, link)
    local L = FC.L
    if profile then
        tooltip:AddLine(L.craftOutputEngineeringCombineNotes:format(profile.inputQuantity, profile.outputQuantity,
            conversionItemName(profile.outputItemID)), 0.9, 0.82, 0.62, true)
        return
    end
    local modern = FC.CraftOutputModern
    profile = modern and modern.ReadFinishingReagentConversion and modern.ReadFinishingReagentConversion(itemID, link)
    if profile then
        tooltip:AddLine(L.craftOutputFinishingReagentConversion:format(profile.inputQuantity, conversionItemName(itemID),
            profile.outputQuantity, conversionItemName(profile.outputItemID)), 0.9, 0.82, 0.62, true)
    end
end

local processor, types = TooltipDataProcessor, Enum and Enum.TooltipDataType
if FC.target == "retail" and processor and type(processor.AddTooltipPostCall) == "function" and types and types.Item ~= nil then
    processor.AddTooltipPostCall(types.Item, addItemConversionTooltip)
end

function Engineering.ReadTargeted(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or not safe(inputItemID) then return end
    local config, perks
    local hasToolbox
    if recipeID == rummage and inputItemID == 198651 then
        config, perks = Salvage.ReadContext(recipeID, 2827), rummageEffects
    elseif recipeID == pilfer and type(inputItemID) == "number" and pilferInputs[inputItemID] then
        config, perks = Salvage.ReadContext(recipeID, skillLine), pilferEffects
        -- The bag's equipment spell 454801 adds one on eligible sources.
        -- Pilfer itself is verified; other scrap-producing spells vary.
        hasToolbox = Salvage.HasActiveProfessionBag(recipeID, toolbox, skillLine, profession)
    end
    if not config and not hasToolbox then return end
    local effects = {}
    if config then Salvage.AppendEarned(effects, config, perks) end
    if hasToolbox then effects[#effects + 1] = {kind = "engineering-toolbox-scrap", itemID = scrap} end
    return {recipeID = recipeID, inputItemID = inputItemID, effects = effects}
end
