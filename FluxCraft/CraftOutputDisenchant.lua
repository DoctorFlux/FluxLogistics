local _, FC = ...
local forever = FC.enchantingTarget == "forever"
local classic = FC.enchantingTarget == "classic"
if FC.disabled or not (forever or classic or FC.enchantingTarget == "retail") then return end

local Disenchant = {}
FC.CraftOutputDisenchant = Disenchant

local disenchantSpellID, iwenRodID, bfaEnchantingID = 13262, 164766, 2486
local boostedDisenchantingAuraID = 1283701
local bountifulBagsSpellID = 83966
local bountifulBagsBuilds = {
    ["4.4.2"] = {[60895] = true},
    ["5.5.4"] = {[70631] = true, [71060] = true, [71089] = true},
}
local lootScopes = {}

-- ItemDisenchantLoot keys identify the resolved loot table, which can differ
-- from the source expansion and quality shown in ordinary item metadata.
local function addLootTables(skillLineID, firstID, perksByQuality)
    for group = 0, 2 do
        for quality = 1, 3 do
            lootScopes[firstID + group * 3 + quality - 1] = {skillLineID, perksByQuality[quality]}
        end
    end
end

local dragonflightPerks = {
    armor = {{8965, "extra-reagents"}, {8971, "higher-reagent-chance"}, {8969, "extra-vibrant-shards"}},
    weapon = {{8965, "extra-reagents"}, {8971, "higher-reagent-chance"}, {8973, "extra-resonant-crystals"}},
}
for lootTableID = 308, 316 do
    local perks = lootTableID >= 311 and lootTableID <= 313 and dragonflightPerks.weapon or dragonflightPerks.armor
    lootScopes[lootTableID] = {2825, perks}
end
addLootTables(2874, 317, {
    {{12166, "extra-storm-dust"}, {12164, "higher-storm-dust-chance"}},
    {{12159, "extra-gleaming-shards"}, {12157, "extra-reagents"}},
    {{12152, "extra-essences"}, {12150, "higher-essence-chance"}},
})
addLootTables(2909, 326, {
    {{15674, "extra-eversinging-dust"}, {15672, "higher-eversinging-dust-chance"}},
    {{15667, "extra-radiant-shards"}, {15665, "extra-reagents"}},
    {{15660, "extra-essences"}, {15658, "higher-essence-chance"}},
})

-- Selected-input shatters consume one reagent and produce at least three
-- of the lesser reagent named by the recipe. For ranked materials,
-- CraftingReagentQuality identifies the variants up to the input's grade.
local crystallineOutputs = {[200113] = 194124, [194124] = 194123}
local rankedShatters = {
    [470726] = {inputGrades = {[219949] = 1, [219950] = 2, [219951] = 3},
        outputByGrade = {219946, 219947, 219948}}, -- Gleaming Shard to Storm Dust
    [1280394] = {inputGrades = {[243602] = 1, [243603] = 2},
        outputByGrade = {243599, 243600}}, -- Radiant Shard to Eversinging Dust
    [1280401] = {inputGrades = {[243605] = 1, [243606] = 2},
        outputByGrade = {243602, 243603}}, -- Dawn Crystal to Radiant Shard
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value = pcall(method, ...)
    if ok and safe(value) then return value end
end

function Disenchant.ReadShatter(recipeID, inputItemID)
    if forever or classic or not (safe(recipeID) and type(recipeID) == "number"
        and safe(inputItemID) and type(inputItemID) == "number") then return end
    local outputs, gradeCap = {}
    if recipeID == 391302 then
        local itemID = crystallineOutputs[inputItemID]
        if not itemID then return end
        outputs[1] = itemID
    else
        local rule = rankedShatters[recipeID]
        gradeCap = rule and rule.inputGrades[inputItemID]
        if not gradeCap then return end
        for grade = 1, gradeCap do outputs[grade] = rule.outputByGrade[grade] end
    end
    return {recipeID = recipeID, inputItemID = inputItemID,
        conversion = {inputQuantity = 1, minimum = 3, outputItemIDs = outputs, qualityCap = gradeCap}}
end

local function knowsSpell(spellID)
    local output = FC.CraftOutput
    return output and output.KnowsSpell and output.KnowsSpell(spellID) == true
end

local function hasBountifulBags()
    if type(GetBuildInfo) ~= "function" then return false end
    local ok, version, build = pcall(GetBuildInfo)
    if not (ok and safe(version) and type(version) == "string" and safe(build)) then return false end
    local builds = bountifulBagsBuilds[version]
    return builds and builds[tonumber(build)] and knowsSpell(bountifulBagsSpellID)
end

function Disenchant.ReadAction(spellID, lootTableID)
    if not safe(spellID) or spellID ~= disenchantSpellID or not knowsSpell(disenchantSpellID) then return end
    if forever then
        local aura = call(C_UnitAuras, "GetPlayerAuraBySpellID", boostedDisenchantingAuraID)
        if readableTable(aura) and safe(aura.spellId) and aura.spellId == boostedDisenchantingAuraID then
            return {effects = {{kind = "boosted-disenchanting", auraSpellID = boostedDisenchantingAuraID,
                guaranteed = false, requiresNearbyArcaneSalvager = true}}}
        end
        return
    end
    if classic then
        if hasBountifulBags() then
            return {effects = {{kind = "bountiful-bags", passiveSpellID = bountifulBagsSpellID, guaranteed = false}}}
        end
        return
    end
    -- Retail perk scope requires the item's resolved loot table.
    if not safe(lootTableID) or type(lootTableID) ~= "number" or lootTableID ~= lootTableID then return end
    local scope = lootScopes[lootTableID]
    local states = Enum and Enum.ProfessionsSpecPerkState
    if not scope or not states or states.Earned == nil then return end
    local config = call(C_ProfSpecs, "GetConfigIDForSkillLine", scope[1])
    if type(config) ~= "number" or not (config > 0 and config % 1 == 0) then return end
    local effects = {}
    for _, perk in ipairs(scope[2]) do
        if call(C_ProfSpecs, "GetStateForPerk", perk[1], config) == states.Earned then
            effects[#effects + 1] = {perkID = perk[1], kind = perk[2], guaranteed = false}
        end
    end
    if #effects > 0 then return {lootTableID = lootTableID, skillLineID = scope[1], effects = effects} end
end

local function carriedSlot(bag, slot)
    local bags = Enum and Enum.BagIndex
    -- Classic's slot 5 can be a bank bag despite its shared enum name.
    local last = bags and (not classic and bags.ReagentBag or bags.Bag_4)
    return bags and safe(bag) and type(bag) == "number" and bag % 1 == 0
        and last and bag >= bags.Backpack and bag <= last
        and safe(slot) and type(slot) == "number" and slot > 0 and slot % 1 == 0
end

local function equipmentCandidate(itemLink, requiredExpansion)
    local getItemInfo = C_Item and C_Item.GetItemInfo
    if type(getItemInfo) ~= "function" then return false end
    local ok, _, _, quality, _, _, _, _, _, _, _, _, class, _, _, expansion = pcall(getItemInfo, itemLink)
    return ok and (requiredExpansion == nil or safe(expansion) and expansion == requiredExpansion)
        and safe(class) and (class == 2 or class == 4)
        and safe(quality) and type(quality) == "number" and quality >= 2 and quality <= 4
end

function Disenchant.ReadBagTarget(bag, slot)
    if not carriedSlot(bag, slot) then return end
    local effect
    if forever or classic then
        effect = Disenchant.ReadAction(disenchantSpellID)
        if not effect then return end
    elseif not knowsSpell(disenchantSpellID) then return end
    local item = call(C_Container, "GetContainerItemInfo", bag, slot)
    if not readableTable(item) or not safe(item.hyperlink) or type(item.hyperlink) ~= "string" then return end
    if effect then
        if equipmentCandidate(item.hyperlink) then
            effect.itemLink = item.hyperlink
            return effect
        end
        return
    end
    if not equipmentCandidate(item.hyperlink, 7) then return end
    local count = call(C_Item, "GetItemCount", iwenRodID, false, false, false, false)
    if type(count) ~= "number" or not (count > 0) then return end

    local profile = {itemLink = item.hyperlink, rodCarried = true}
    local skill = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", bfaEnchantingID)
    local level = call(_G, "UnitLevel", "player")
    if readableTable(skill) and safe(skill.professionID) and skill.professionID == bfaEnchantingID
        and safe(skill.parentProfessionID) and skill.parentProfessionID == 333
        and safe(skill.skillLevel) and type(skill.skillLevel) == "number" and type(level) == "number" then
        profile.rodRequirementsMet = skill.skillLevel >= 150 and level >= 50
    end
    return profile
end

local function onItemTooltip(tooltip, data)
    if tooltip ~= GameTooltip or not tooltip or tooltip:IsForbidden() or not readableTable(data)
        or not safe(data.guid) or type(data.guid) ~= "string" then return end
    local location = call(C_Item, "GetItemLocation", data.guid)
    if not readableTable(location) or call(location, "IsBagAndSlot", location) ~= true
        or type(location.GetBagAndSlot) ~= "function" then return end
    local ok, bag, slot = pcall(location.GetBagAndSlot, location)
    if not ok or not carriedSlot(bag, slot) or call(C_Item, "GetItemGUID", location) ~= data.guid then return end
    local profile = Disenchant.ReadBagTarget(bag, slot)
    if not profile then return end
    local L = FC.L
    local label = forever and L.craftOutputArcaneSalvager
        or profile.rodRequirementsMet == true and L.craftOutputIwenReady
        or profile.rodRequirementsMet == false and L.craftOutputIwenRequirements or L.craftOutputIwenCarried
    tooltip:AddLine(label, 0.9, 0.82, 0.62, true)
end

if classic then
    if GameTooltip and type(GameTooltip.SetBagItem) == "function" and type(hooksecurefunc) == "function" then
        hooksecurefunc(GameTooltip, "SetBagItem", function(tooltip, bag, slot)
            if tooltip ~= GameTooltip or tooltip:IsForbidden() or not carriedSlot(bag, slot) then return end
            local profile = Disenchant.ReadBagTarget(bag, slot)
            if not profile or type(tooltip.GetItem) ~= "function" then return end
            local _, link = tooltip:GetItem()
            if safe(link) and link == profile.itemLink then
                tooltip:AddLine(FC.L.craftOutputBountifulBags, 0.9, 0.82, 0.62, true)
            end
        end)
    end
else
    local processor, types = TooltipDataProcessor, Enum and Enum.TooltipDataType
    if processor and type(processor.AddTooltipPostCall) == "function" and types and types.Item ~= nil then
        processor.AddTooltipPostCall(types.Item, onItemTooltip)
    end
end
