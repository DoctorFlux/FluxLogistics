local _, FC = ...
local target = FC.enchantingTarget or FC.target
if FC.disabled or (target ~= "anniversary" and target ~= "classic") then return end

local Salvage = {}
FC.CraftOutputLegacySalvage = Salvage

local prospecting, milling = 31252, 51005
local builds = {
    anniversary = {version = "2.5.6", number = {[70577] = true}},
    classic = {version = "5.5.4", number = {[70631] = true, [71060] = true, [71089] = true}},
}
local wrathBuilds = {[54261] = "3.4.3", [63697] = "3.4.5"}

local function itemSet(items)
    local set = {}
    for _, itemID in ipairs(items) do set[itemID] = true end
    return set
end

local function rankByItem(groups)
    local ranks = {}
    for rank, items in pairs(groups) do
        for _, itemID in ipairs(items) do ranks[itemID] = rank end
    end
    return ranks
end

-- Exact ItemSparse input flags and skill lines agree on builds 54261 and 63697.
-- Test ores, powder outputs and herbs without a processing skill stay out of Wrath.
local classicOres = {[2770] = 1, [2771] = 50, [2772] = 125, [3858] = 175,
    [10620] = 250, [23424] = 275, [23425] = 325}
local wrathOres = {[36909] = 350, [36910] = 450, [36912] = 400} -- Titanium returned in 3.4.2.
local laterOres = itemSet({52183, 52185, 53038, 72092, 72093, 72094, 72103})
local wrathHerbs = rankByItem({
    [0] = {785},
    [1] = {765, 2447, 2449},
    [25] = {2450, 2452, 2453, 3820},
    [75] = {3355, 3356, 3357, 3369},
    [125] = {3358, 3818, 3819, 3821},
    [175] = {4625, 8831, 8836, 8838, 8839, 8845, 8846},
    [225] = {13463, 13464, 13465, 13466, 13467},
    [275] = {22785, 22786, 22787, 22789, 22790, 22791, 22792, 22793},
    [325] = {36901, 36903, 36904, 36905, 36906, 36907, 37921, 39969, 39970},
})
local laterHerbs = itemSet({
    44299, 52983, 52984, 52985, 52986, 52987, 52988, 52989,
    72234, 72235, 72237, 79010, 79011, 87821, 89639,
})

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function whole(value)
    return safe(value) and type(value) == "number" and value % 1 == 0
end

local function clientScope()
    if type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not (ok and safe(version) and type(version) == "string" and safe(build)) then return end
    local number = tonumber(build)
    local rule = builds[target]
    if version == rule.version and rule.number[number] then return target end
    if target == "classic" and wrathBuilds[number] == version then return "wrath" end
end

local function actionForItem(itemID)
    if not safe(itemID) or type(itemID) ~= "number" or itemID ~= itemID then return end
    local scope = clientScope()
    if not scope then return end
    local oreRank = classicOres[itemID]
    if oreRank then return prospecting, scope ~= "classic" and oreRank or nil end
    if scope == "anniversary" then return end
    if scope == "wrath" then
        if wrathOres[itemID] then
            -- Blizzard identified Titanium Powder as a result of prospecting Titanium Ore.
            return prospecting, wrathOres[itemID], itemID == 36910 and 46849 or nil
        end
        if wrathHerbs[itemID] then return milling, wrathHerbs[itemID] end
        return
    end
    if wrathOres[itemID] or laterOres[itemID] then return prospecting end
    if wrathHerbs[itemID] or laterHerbs[itemID] then return milling end
end

local function professionName(action)
    local opener = action == prospecting and 25229 or 45357
    local read = C_Spell and C_Spell.GetSpellName or GetSpellInfo
    if type(read) ~= "function" then return end
    local ok, name = pcall(read, opener)
    if ok and safe(name) and type(name) == "string" and name ~= "" then return name end
end

local function meetsSkillRequirement(name, required)
    if required == 0 then return true end
    if not name or type(GetNumSkillLines) ~= "function" or type(GetSkillLineInfo) ~= "function" then return end
    local ok, count = pcall(GetNumSkillLines)
    if not ok or not whole(count) or count < 1 then return end
    local seen, met
    for index = 1, count do
        local read, skillName, header, _, rank, temporary, modifier, maximum = pcall(GetSkillLineInfo, index)
        if not read or not safe(skillName) or not safe(header) then return end
        if skillName == name and not header then
            if seen or not (whole(rank) and whole(maximum) and rank > 0 and rank <= maximum
                and whole(temporary) and whole(modifier)) then return end
            seen = true
            -- The Skills pane reports these bonuses separately. Classify only
            -- when whether they apply cannot change which side meets the requirement.
            local minimum = rank + math.min(0, temporary) + math.min(0, modifier)
            local maximumWithModifiers = rank + math.max(0, temporary) + math.max(0, modifier)
            if minimum >= required then met = true
            elseif maximumWithModifiers < required then met = false end
        end
    end
    return met
end

function Salvage.ReadAction(spellID, itemID)
    local action, requiredSkill, sideItemID = actionForItem(itemID)
    local output = FC.CraftOutput
    if not (action and safe(spellID) and spellID == action and output and output.KnowsSpell
        and output.KnowsSpell(action) == true) then return end
    local profile = {spellID = action, inputItemID = itemID, inputQuantity = 5,
        outputFamily = action == prospecting and "gems" or "pigments",
        sideOutputItemIDs = sideItemID and {sideItemID} or nil}
    if requiredSkill ~= nil then
        profile.requiredSkill = requiredSkill
        profile.professionName = professionName(action)
        profile.skillMet = meetsSkillRequirement(profile.professionName, requiredSkill)
    end
    return profile
end

function Salvage.ReadBagTarget(bag, slot)
    local bags = Enum and Enum.BagIndex
    if not (bags and bags.Bag_4 and safe(bag) and type(bag) == "number" and bag % 1 == 0
        and bag >= bags.Backpack and bag <= bags.Bag_4 and safe(slot) and type(slot) == "number"
        and slot > 0 and slot % 1 == 0) then return end
    local getItem = C_Container and C_Container.GetContainerItemInfo
    if type(getItem) ~= "function" then return end
    local ok, item = pcall(getItem, bag, slot)
    if not (ok and safe(item) and type(item) == "table" and (not canaccesstable or canaccesstable(item))
        and safe(item.hyperlink) and type(item.hyperlink) == "string") then return end
    local action = actionForItem(item.itemID)
    local linkID = action and tonumber(item.hyperlink:match("|Hitem:(%d+)[:|]"))
    local profile = linkID and linkID == item.itemID and Salvage.ReadAction(action, item.itemID)
    if profile then
        profile.itemLink = item.hyperlink
        return profile
    end
end

if GameTooltip and type(GameTooltip.SetBagItem) == "function" and type(hooksecurefunc) == "function" then
    hooksecurefunc(GameTooltip, "SetBagItem", function(tooltip, bag, slot)
        if tooltip ~= GameTooltip or type(tooltip.IsForbidden) ~= "function" or tooltip:IsForbidden()
            or type(tooltip.GetItem) ~= "function" then return end
        local profile = Salvage.ReadBagTarget(bag, slot)
        if not profile then return end
        local _, link = tooltip:GetItem()
        if not safe(link) or link ~= profile.itemLink then return end
        local label = profile.spellID == prospecting and FC.L.craftOutputClassicProspecting or FC.L.craftOutputClassicMilling
        tooltip:AddLine(label:format(profile.inputQuantity), 0.9, 0.82, 0.62, true)
        if profile.sideOutputItemIDs and FC.CraftOutput.BonusText then
            local side = FC.CraftOutput.BonusText(profile)
            if side then tooltip:AddLine(side, 0.9, 0.82, 0.62, true) end
        end
        if profile.requiredSkill and profile.requiredSkill > 0 and profile.skillMet ~= true and profile.professionName
            and safe(ITEM_MIN_SKILL) and type(ITEM_MIN_SKILL) == "string" then
            local ok, requirement = pcall(string.format, ITEM_MIN_SKILL, profile.professionName, profile.requiredSkill)
            if ok then
                if profile.skillMet == false then tooltip:AddLine(requirement, 1, 0.1, 0.1, true)
                else tooltip:AddLine(requirement, 0.8, 0.8, 0.8, true) end
            end
        end
    end)
end

return Salvage
