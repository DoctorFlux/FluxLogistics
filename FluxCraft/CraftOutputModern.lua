local _, FC = ...
local Modern = {}
FC.CraftOutputModern = Modern

-- Retail 12.1.7.71138 client data. CraftingReagentQuality scales each
-- category's ProfessionEffect.ModCraftExtraQuantity amount by reagent quality.
local finishingBonus = {
    [194902] = 0.25, -- Ooey-Gooey Chocolate
    [222511] = 0.125, [222512] = 0.1875, [222513] = 0.25, -- Adjustable Framework
    [222879] = 0.125, [222880] = 0.1875, [222881] = 0.25, -- Bright Polishing Cloth
    [223969] = 0.25, -- Secret Sauce
    [228404] = 0.125, [228405] = 0.1875, [228406] = 0.25, -- Petal Powder
    [265803] = 0.25, -- Bazaar Bites
}
-- ItemXItemEffect identifies these on-use spells. Both Retail pins give
-- one Create Item result with a five-item SpellReagents requirement.
local finishingConversions = {
    [247719] = {spellID = 1269427, outputItemID = 247724}, -- Multicraft Matrix
    [247725] = {spellID = 1269426, outputItemID = 247726}, -- Resourceful Rebar
    [260630] = {spellID = 1269429, outputItemID = 247788}, -- Ingenious Identifier
}
local finishingConversionBuilds = {["12.1.5"] = 70961, ["12.1.7"] = 71138}

-- Khaz Algar Bulk Production creates separate temporary items on the first
-- qualifying personal craft of the day. Other recipes share the trigger spell
-- labels, so use only the recipe IDs with an audited conjured output.
local potionBulkPerk, flaskBulkPerk = 11560, 11481
local firstBulkPotion, lastBulkPotion, firstFleetingPotion = 430591, 430600, 212945
local bulkFlasks = {
    [430601] = {[212725] = true, [212727] = true, [212728] = true}, -- Tempered Aggression
    [430602] = {[212729] = true, [212730] = true, [212731] = true}, -- Tempered Swiftness
    [430603] = {[212732] = true, [212733] = true, [212734] = true}, -- Tempered Versatility
    [430604] = {[212735] = true, [212736] = true, [212738] = true}, -- Tempered Mastery
    [430605] = {[212739] = true, [212740] = true, [212741] = true}, -- Alchemical Chaos
    [430612] = {[212745] = true, [212746] = true, [212747] = true}, -- Saving Graces
}
-- Khaz Algar Alchemy's three Spillover auras use separate recipe labels
-- 3062–3064 on both audited Retail builds.
local potionSpillover, flaskSpillover, phialSpillover = 433187, 433188, 433230
local everburningIgnition = 453734
local ambiguousIgnitionRecipes = {[1261892] = true, [1261896] = true}
local temporaryAuraByRecipe = {}
for auraSpellID, recipes in pairs({
    [potionSpillover] = {430590, 430591, 430592, 430593, 430594, 430595, 430596, 430597, 430598, 430599, 430600,
        432963, 1238010, 1246966},
    [flaskSpillover] = {430601, 430602, 430603, 430604, 430605, 430607, 430608, 430611, 430612, 432962},
    [phialSpillover] = {430614, 430615, 430616, 430617},
    -- SpellLabel 2853 + Khaz Algar Blacksmithing (2872) in SkillLineAbility.
    [everburningIgnition] = {
        425136, 438914, 438915, 438916, 438917, 438918, 438919, 438920, 438921, 450216,
        450217, 450218, 450219, 450220, 450221, 450222, 450223, 450224, 450225, 450226,
        450227, 450228, 450229, 450230, 450231, 450232, 450233, 450234, 450235, 450236,
        450237, 450238, 450239, 450240, 450241, 450242, 450245, 450246, 450250, 450251,
        450252, 450253, 450254, 450255, 450256, 450257, 450258, 450259, 450260, 450261,
        450262, 450263, 450264, 450265, 450266, 450267, 450268, 450269, 450270, 450271,
        450272, 450273, 450274, 450275, 450276, 450277, 450278, 450279, 450280, 450281,
        450282, 450283, 450284, 450285, 450286, 450287, 450288, 450289, 450291, 450292,
        453727, 454997, 454998, 454999, 455000, 455001, 455002, 455003, 455004, 1259675,
        1259681,
    },
    -- Inventor's Guile: SpellLabel 2856 + Khaz Algar Engineering (2875).
    [452519] = {
        425139, 438922, 438923, 438924, 438925, 438926, 438927, 438928, 438929, 443570,
        447310, 447311, 447312, 447313, 447314, 447315, 447316, 447317, 447318, 447319,
        447320, 447321, 447322, 447323, 447324, 447325, 447326, 447327, 447328, 447329,
        447330, 447331, 447332, 447333, 447334, 447335, 447336, 447337, 447338, 447339,
        447340, 447341, 447342, 447343, 447344, 447350, 447351, 447352, 447353, 447354,
        447355, 447356, 447357, 447358, 447360, 447361, 447362, 447363, 447364, 447365,
        447366, 447367, 447368, 447369, 447370, 447371, 447372, 447373, 447374, 447375,
        447376, 447377, 447378, 447379, 455005, 459299, 1213620, 1259724, 1259778,
    },
    -- Khaz Algar Shattered Essence: cast 445466 / SpellLabel 2855 / skill 2874.
    [445798] = {
        425138, 445317, 445318, 445319, 445320, 445321, 445322, 445323, 445324, 445325,
        445326, 445327, 445328, 445329, 445330, 445331, 445332, 445333, 445334, 445335,
        445336, 445337, 445338, 445339, 445340, 445341, 445342, 445343, 445344, 445345,
        445346, 445347, 445348, 445349, 445350, 445351, 445352, 445353, 445354, 445355,
        445356, 445357, 445358, 445359, 445360, 445361, 445362, 445363, 445364, 445365,
        445366, 445367, 445368, 445370, 445371, 445372, 445373, 445374, 445375, 445376,
        445377, 445378, 445379, 445380, 445381, 445382, 445383, 445384, 445385, 445386,
        445387, 445388, 445389, 445390, 445391, 445392, 445393, 445394, 445395, 445396,
        445397, 445398, 445399, 445400, 445401, 445402, 445403, 445466, 455488, 470726,
        1249469, 1259690, 1259715,
    },
    -- Midnight Shattered Essence: cast 1235731 / SpellLabel 4128 / skill 2909.
    [1235733] = {
        471042, 1235731, 1236054, 1236055, 1236056, 1236057, 1236058, 1236059, 1236060, 1236061,
        1236062, 1236063, 1236064, 1236065, 1236066, 1236067, 1236068, 1236069, 1236070, 1236071,
        1236072, 1236073, 1236074, 1236075, 1236076, 1236077, 1236078, 1236079, 1236080, 1236081,
        1236082, 1236083, 1236084, 1236085, 1236086, 1236087, 1236088, 1236089, 1236090, 1236091,
        1236092, 1236093, 1236094, 1236095, 1236097, 1236098, 1236099, 1236100, 1236461, 1236463,
        1236464, 1236465, 1236466, 1236467, 1236468, 1236469, 1236470, 1236471, 1236472, 1236473,
        1236474, 1236475, 1236476, 1236477, 1236478, 1236479, 1236480, 1236481, 1236482, 1236483,
        1236484, 1236485, 1236486, 1236487, 1236488, 1236489, 1236490, 1236491, 1236492, 1236493,
        1236594, 1246902, 1246903, 1246904, 1246905, 1246906, 1246907, 1246908, 1246909, 1280394,
        1280401, 1281342, 1281348, 1281349, 1291694, 1296498, 1296499, 1296500,
    },
}) do
    for _, recipeID in ipairs(recipes) do temporaryAuraByRecipe[recipeID] = auraSpellID end
end
-- Two Dragon Isles decor recipes also carry label 2853. Treat the live
-- value as temporary while Ignition is active without asserting its scope.
for recipeID in pairs(ambiguousIgnitionRecipes) do temporaryAuraByRecipe[recipeID] = everburningIgnition end
-- Dragon Isles Metallurgy's TraitDefinitions 79601 and 79611 match
-- SpellLabels 1729 and 1728, respectively, on both refining ranks.
local refiningPerks = {
    [383649] = {itemID = 190396, perkID = 8371, kind = "serevite"},
    [383792] = {itemID = 190394, perkID = 8371, kind = "serevite"},
    [383793] = {itemID = 188658, perkID = 8380, kind = "draconium"},
    [383795] = {itemID = 190311, perkID = 8380, kind = "draconium"},
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function readableTable(value)
    return safe(value) and type(value) == "table"
        and (not canaccesstable or canaccesstable(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value > 0 and value % 1 == 0
end

local function call(object, name, ...)
    local method = object and object[name]
    if type(method) ~= "function" then return end
    local ok, first, second = pcall(method, ...)
    if ok and safe(first) and safe(second) then return first, second end
end

function Modern.ReadFinishingReagentConversion(itemID, link)
    if FC.target ~= "retail" or not positiveInteger(itemID) or not safe(link) or type(link) ~= "string" then return end
    local conversion = finishingConversions[itemID]
    if not conversion or tonumber(link:match("|Hitem:(%d+)[:|]")) ~= itemID then return end
    local version, build = call(_G, "GetBuildInfo")
    if not finishingConversionBuilds[version] or tonumber(build) ~= finishingConversionBuilds[version] then return end
    local _, spellID = call(C_Item, "GetItemSpell", link)
    if spellID ~= conversion.spellID then return end
    return {spellID = spellID, inputItemID = itemID, inputQuantity = 5,
        outputItemID = conversion.outputItemID, outputQuantity = 1}
end

function Modern.HasTemporaryOutputStats(recipeID)
    return FC.target == "retail" and positiveInteger(recipeID) and temporaryAuraByRecipe[recipeID] ~= nil
end

local function readTemporaryAura(spellID)
    local read = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(read) ~= "function" then return nil, false end
    local ok, aura = pcall(read, spellID)
    if not ok or not safe(aura) then return nil, false end
    if aura == nil then
        local secrets = C_Secrets
        if secrets and type(secrets.ShouldSpellAuraBeSecret) == "function" then
            return nil, call(secrets, "ShouldSpellAuraBeSecret", spellID) == false
        end
        return nil, true
    end
    if not (readableTable(aura) and safe(aura.spellId) and aura.spellId == spellID) then return nil, false end
    return {spellID = spellID, stacks = positiveInteger(aura.applications) and aura.applications or nil}, true
end

function Modern.ReadTemporaryOutputStats(recipeID)
    if not Modern.HasTemporaryOutputStats(recipeID) then return end
    local spellID = temporaryAuraByRecipe[recipeID]
    local active, verified = readTemporaryAura(spellID)
    if active and ambiguousIgnitionRecipes[recipeID] then active.unverifiedRecipeEffect = true end
    if active or not verified or spellID ~= flaskSpillover then return active, verified end
    -- Phial Spillover's general spell text also names flasks. Its aura text
    -- and recipe label name phials. Keep an overlapping aura out of saved
    -- flask chances without claiming an effect in the flask preview.
    active, verified = readTemporaryAura(phialSpillover)
    if active then active.unverifiedRecipeEffect = true end
    return active, verified
end

local function noMulticraft(applicable)
    return {source = "multicraft", bonusKnown = true, bonusPossible = false, chance = 0,
        applicable = applicable}
end

local function multicraftNames()
    local names = {}
    for _, key in ipairs({"CRAFTING_DETAILS_MULTICRAFT", "ITEM_MOD_MULTICRAFT_SHORT"}) do
        local label = _G[key]
        if type(label) == "string" and label ~= "" then names[label:lower()] = true end
    end
    local locale = GetLocale and GetLocale()
    if locale == nil or locale == "enUS" or locale == "enGB" then names.multicraft = true end
    return names
end

local function readStats(operation, recipeID)
    if not readableTable(operation) or not safe(operation.recipeID) or operation.recipeID ~= recipeID
        or not readableTable(operation.bonusStats) then return end
    local names = multicraftNames()
    if not next(names) then return end
    for _, stat in pairs(operation.bonusStats) do
        if not readableTable(stat) or not safe(stat.bonusStatName) or type(stat.bonusStatName) ~= "string" then return end
        if names[stat.bonusStatName:lower()] then
            -- The details panel uses ratingPct as the total chance. bonusRatingPct is the rating contribution in its tooltip.
            local percent = stat.ratingPct
            if not safe(percent) or type(percent) ~= "number" or not (percent >= 0 and percent <= 100) then return end
            if percent == 0 then return noMulticraft(true) end
            -- The operation API does not expose a maximum Multicraft quantity.
            return {source = "multicraft", bonusKnown = true, bonusPossible = true, chance = percent / 100,
                extraMin = 1, applicable = true}
        end
    end
    return noMulticraft()
end

local function defaultReagents(schematic)
    local types = Enum and Enum.TradeskillSlotDataType
    local reagentTypes = Enum and Enum.CraftingReagentType
    if not types or types.ModifiedReagent == nil or not readableTable(schematic)
        or not readableTable(schematic.reagentSlotSchematics) then return end
    for _, slot in ipairs(schematic.reagentSlotSchematics) do
        if not readableTable(slot) then return end
        local slotType = slot.dataSlotType
        if not safe(slotType) or slotType == nil then return end
        if slotType == types.ModifiedReagent then
            if not safe(slot.required) or slot.required ~= false or not safe(slot.reagentType)
                or reagentTypes and reagentTypes.Basic ~= nil and slot.reagentType == reagentTypes.Basic then return end
        elseif slotType ~= types.Reagent and slotType ~= types.Currency then
            return
        end
    end
    -- Blizzard serializes ModifiedReagent allocations only. Optional slots start empty here.
    return {}
end

local function selectedTransaction(form, recipeID)
    local selected = call(form, "GetRecipeInfo", form)
    if readableTable(selected) and safe(selected.recipeID) and selected.recipeID == recipeID then
        local transaction = call(form, "GetTransaction", form)
        -- Blizzard sets the new recipe on the form before replacing the old transaction.
        if readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == recipeID then
            return transaction
        end
    end
end

local function distinctQualityItemID(api, info, recipeID, quality, itemID)
    local items = info.qualityItemIDs
    if not readableTable(items) then items = call(api, "GetRecipeQualityItemIDs", recipeID) end
    if not readableTable(items) or #items < 2 or #items ~= #info.qualityIDs then return end
    local seen = {}
    for tier = 1, #items do
        local tierItem = items[tier]
        if not positiveInteger(info.qualityIDs[tier]) or not positiveInteger(tierItem) or seen[tierItem] then return end
        seen[tierItem] = true
    end
    if items[quality] == itemID then return true end
end

local function selectedItemReagents(transaction, schematic, modified)
    if call(transaction, "HasMetAllRequirements", transaction) ~= true then return end
    local regular = call(transaction, "CreateReagentInfoTbl", transaction)
    local types = Enum and Enum.TradeskillSlotDataType
    local slots = schematic.reagentSlotSchematics
    if not readableTable(regular) or not readableTable(slots) or not types
        or types.Reagent == nil or types.ModifiedReagent == nil then return end
    for _, slot in pairs(slots) do
        local slotType = readableTable(slot) and slot.dataSlotType
        if not safe(slotType) or (slotType ~= types.Reagent and slotType ~= types.ModifiedReagent) then return end
    end
    local totals = {}
    for _, allocations in ipairs({regular, modified}) do
        for _, line in pairs(allocations) do
            local reagent = readableTable(line) and line.reagent
            if not readableTable(reagent) or not positiveInteger(line.quantity) or not positiveInteger(reagent.itemID)
                or not safe(reagent.currencyID) or reagent.currencyID ~= nil then return end
            totals[reagent.itemID] = (totals[reagent.itemID] or 0) + line.quantity
        end
    end
    local reagents = {}
    for itemID, quantity in pairs(totals) do
        reagents[#reagents + 1] = {itemID = itemID, quantity = quantity}
    end
    table.sort(reagents, function(a, b) return a.itemID < b.itemID end)
    return reagents
end

local function ordinaryLearnedRecipe(info, recipeID)
    if not readableTable(info) or not safe(info.recipeID) or info.recipeID ~= recipeID
        or not safe(info.learned) or info.learned ~= true then return end
    for _, key in ipairs({"isRecraft", "isDummyRecipe", "isGatheringRecipe", "isEnchantingRecipe", "isSalvageRecipe"}) do
        if not safe(info[key]) or info[key] then return end
    end
    return true
end

local function qualityRecipe(info, recipeID)
    return ordinaryLearnedRecipe(info, recipeID) and safe(info.supportsQualities) and info.supportsQualities == true
        and readableTable(info.qualityIDs) or nil
end

local function selectedQualityID(info, operation, recipeID)
    if not readableTable(operation) or not safe(operation.recipeID) or operation.recipeID ~= recipeID
        or not safe(operation.isQualityCraft) or operation.isQualityCraft ~= true
        or not positiveInteger(operation.craftingQuality) then return end
    -- The native output icon uses this quality ID as its explicit Concentration-aware override.
    local qualityID = info.qualityIDs[operation.craftingQuality]
    if positiveInteger(qualityID) then return qualityID end
end

local function linkedItemID(hyperlink, reportedID)
    if not safe(hyperlink) or type(hyperlink) ~= "string" or not safe(reportedID) then return end
    local itemID = tonumber(hyperlink:match("|Hitem:(%d+)[:|]") or hyperlink:match("^item:(%d+):")
        or hyperlink:match("^item:(%d+)$"))
    if positiveInteger(itemID) and (reportedID == nil or reportedID == itemID) then return itemID end
end

local function itemIdentity(api, info, operation, qualityID, concentrated, hyperlink, reportedID)
    local itemID = linkedItemID(hyperlink, reportedID)
    if not itemID then return end
    local recipeID, quality = operation.recipeID, operation.craftingQuality
    local result = {recipeID = recipeID, itemID = itemID, hyperlink = hyperlink, craftingQuality = quality,
        qualityID = qualityID, applyConcentration = concentrated,
        distinctQualityItemID = distinctQualityItemID(api, info, recipeID, quality, itemID)}
    if positiveInteger(operation.guaranteedCraftingQualityID) and operation.guaranteedCraftingQualityID == qualityID then
        result.qualityGuaranteed = true
    end
    if concentrated and positiveInteger(operation.concentrationCurrencyID) then
        result.concentrationCurrencyID = operation.concentrationCurrencyID
        local cost = operation.concentrationCost
        if safe(cost) and type(cost) == "number" and cost >= 0 and cost % 1 == 0 then result.concentrationCost = cost end
    end
    return result
end

local function ordinaryItemSchematic(schematic, recipeID, allowNoOperation)
    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    return itemType ~= nil and readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == recipeID
        and safe(schematic.recipeType) and schematic.recipeType == itemType
        and safe(schematic.isRecraft) and not schematic.isRecraft
        and (allowNoOperation or safe(schematic.hasCraftingOperationInfo) and schematic.hasCraftingOperationInfo == true)
end

local function ordinarySchematic(transaction, recipeID, allowNoOperation)
    if not readableTable(transaction) or call(transaction, "GetRecipeID", transaction) ~= recipeID
        or call(transaction, "HasRecraftAllocation", transaction) ~= false then return end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    if not ordinaryItemSchematic(schematic, recipeID, allowNoOperation) then return end
    local allocationReader = transaction.GetAllocationItemGUID
    if type(allocationReader) ~= "function" then return end
    local ok, allocation = pcall(allocationReader, transaction)
    if ok and safe(allocation) and allocation == nil then return schematic end
end

local function selectedPersonalRecipeInfo(recipeID, form)
    local api = C_TradeSkillUI
    if not positiveInteger(recipeID) or not readableTable(form) or not api
        or call(Professions, "InLocalCraftingMode") ~= true or call(api, "IsDataSourceChanging") == true then return end
    for _, key in ipairs({"isInspection", "isRecraft", "isRecraftOverride", "forCraftingOrders"}) do
        if not safe(form[key]) or form[key] then return end
    end
    return call(form, "GetRecipeInfo", form)
end

local function selectedRecipeInfo(recipeID, form)
    local info = selectedPersonalRecipeInfo(recipeID, form)
    if ordinaryLearnedRecipe(info, recipeID) then return info end
end

-- Blizzard's form helper can turn Concentration off. The operation API is read-only.
local function readSelectedOperation(recipeID, form, requireQuality)
    local info = selectedRecipeInfo(recipeID, form)
    if not info or requireQuality and not qualityRecipe(info, recipeID) then return end
    local api = C_TradeSkillUI
    -- This API can override quality, but it has no argument for a selected recipe level.
    if not safe(info.unlockedRecipeLevel) or (info.unlockedRecipeLevel ~= nil
        and (type(info.unlockedRecipeLevel) ~= "number" or info.unlockedRecipeLevel > 1)) then return end
    local transaction = call(form, "GetTransaction", form)
    local schematic = ordinarySchematic(transaction, recipeID)
    if not schematic then return end

    local modified = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    local concentrated = call(transaction, "IsApplyingConcentration", transaction)
    if not readableTable(modified) or type(concentrated) ~= "boolean" then return end
    local operation = call(api, "GetCraftingOperationInfo", recipeID, modified, nil, concentrated)
    return operation, info, modified, concentrated, transaction, schematic
end

local function sameSchematicFields(first, second, fields)
    if not readableTable(first) or not readableTable(second) then return false end
    for _, key in ipairs(fields) do
        local a, b = first[key], second[key]
        if not safe(a) or not safe(b) or a ~= b then return false end
    end
    return true
end

local slotFields = {"slotIndex", "dataSlotIndex", "dataSlotType", "reagentType", "required", "quantityRequired"}
local reagentFields = {"itemID", "currencyID", "quantity"}

local function sameReagentSlots(first, second)
    if not readableTable(first) or not readableTable(second) or #first ~= #second then return false end
    for i, slot in ipairs(first) do
        local other = second[i]
        if not sameSchematicFields(slot, other, slotFields) or not readableTable(slot.reagents)
            or not readableTable(other.reagents) or #slot.reagents ~= #other.reagents then return false end
        for index, reagent in ipairs(slot.reagents) do
            if not sameSchematicFields(reagent, other.reagents[index], reagentFields) then return false end
        end
    end
    return true
end

local function leveledItemLink(recipeID, modified, level, qualityID)
    local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    if itemType == nil then return end
    local data = call(C_TooltipInfo, "GetRecipeResultItem", recipeID, modified, nil, level, qualityID)
    if readableTable(data) and safe(data.type) and data.type == itemType then
        local itemID = linkedItemID(data.hyperlink, data.id)
        if itemID then return data.hyperlink, itemID end
    end
end

function Modern.MatchLeveledQualityResult(variants, itemID, rank, hyperlink)
    local adapter = FC.InventoryAdapter
    if not (adapter and adapter.CraftVariantKey and positiveInteger(rank) and positiveInteger(itemID)
        and readableTable(variants)) then return end
    local candidate = variants[rank]
    local key = adapter.CraftVariantKey(itemID, hyperlink)
    if key and readableTable(candidate) and safe(candidate.itemID) and candidate.itemID == itemID
        and safe(candidate.craftingQuality) and candidate.craftingQuality == rank
        and safe(candidate.outputVariantKey) and candidate.outputVariantKey == key then return candidate end
end

local function leveledQualityVariants(info, modified, result)
    local adapter = FC.InventoryAdapter
    local ids = info.qualityIDs
    if not (adapter and adapter.CraftVariantKey and readableTable(ids) and #ids > 0) then return end
    local variants, seenIDs, seenLinks = {}, {}, {}
    for rank, qualityID in ipairs(ids) do
        if not positiveInteger(qualityID) or seenIDs[qualityID] then return end
        local link, itemID = leveledItemLink(result.recipeID, modified, result.recipeLevel, qualityID)
        local key = itemID and adapter.CraftVariantKey(itemID, link)
        if not key or seenLinks[key]
            or call(C_TradeSkillUI, "GetItemCraftedQualityByItemInfo", link) ~= rank then return end
        seenIDs[qualityID], seenLinks[key] = true, true
        variants[rank] = {craftingQuality = rank, qualityID = qualityID, itemID = itemID,
            hyperlink = link, outputVariantKey = key}
    end
    for rank in pairs(ids) do
        if not positiveInteger(rank) or not variants[rank] then return end
    end
    return variants
end

function Modern.ReadSelectedLeveledOutput(recipeID, form)
    local info = selectedRecipeInfo(recipeID, form)
    local unlocked = info and info.unlockedRecipeLevel
    if not positiveInteger(unlocked) or unlocked < 2 then return end
    local level = call(form, "GetCurrentRecipeLevel", form)
    if not positiveInteger(level) or level > unlocked then return end

    local selected = form.recipeSchematic
    local schematic = call(C_TradeSkillUI, "GetRecipeSchematic", recipeID, false, level)
    if not ordinaryItemSchematic(selected, recipeID, true) or not ordinaryItemSchematic(schematic, recipeID, true)
        or not positiveInteger(schematic.outputItemID) or not positiveInteger(schematic.quantityMin)
        or not positiveInteger(schematic.quantityMax) or schematic.quantityMax < schematic.quantityMin then return end

    local result = {recipeID = recipeID, recipeLevel = level, itemID = schematic.outputItemID,
        hasLeveledQualities = safe(info.supportsQualities) and info.supportsQualities == true or nil}
    -- On initial load Blizzard can select the unlocked level after loading the form.
    -- Use the explicit schematic for yield and wait for the level's transaction before costing its inputs.
    if not safe(selected.outputItemID) or selected.outputItemID ~= schematic.outputItemID
        or not safe(selected.quantityMin) or selected.quantityMin ~= schematic.quantityMin
        or not safe(selected.quantityMax) or selected.quantityMax ~= schematic.quantityMax then return result, schematic end
    local transaction = call(form, "GetTransaction", form)
    if ordinarySchematic(transaction, recipeID, true) ~= selected
        or not sameReagentSlots(selected.reagentSlotSchematics, schematic.reagentSlotSchematics) then
        return result, schematic
    end
    local modified = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    if not readableTable(modified) then return result, schematic end
    result.reagents = selectedItemReagents(transaction, selected, modified)

    -- The level-aware native tooltip can establish the full item link for a fixed-output level.
    if not safe(info.supportsQualities) then return result, schematic end
    if info.supportsQualities == false then
        local link, itemID = leveledItemLink(recipeID, modified, level)
        if itemID == result.itemID then result.hyperlink, result.qualityGuaranteed = link, true end
    elseif info.supportsQualities == true and result.reagents then
        result.qualityVariants = leveledQualityVariants(info, modified, result)
        local concentration = call(transaction, "IsApplyingConcentration", transaction)
        if type(concentration) == "boolean" then result.applyConcentration = concentration end
        -- With no override the native tooltip projects the current result without Concentration.
        if result.qualityVariants and concentration == false then
            local link, itemID = leveledItemLink(recipeID, modified, level)
            local rank = link and call(C_TradeSkillUI, "GetItemCraftedQualityByItemInfo", link)
            local projected = Modern.MatchLeveledQualityResult(result.qualityVariants, itemID, rank, link)
            if projected then
                result.itemID, result.hyperlink = projected.itemID, projected.hyperlink
                result.craftingQuality, result.qualityID = projected.craftingQuality, projected.qualityID
            end
        end
    end
    return result, schematic
end

function Modern.ReadSelectedVariableOperation(recipeID, form)
    local operation, info = readSelectedOperation(recipeID, form, false)
    return operation, info
end

local function selectedQualityChoice(transaction, schematic, reagents)
    if not reagents or type(transaction.EnumerateAllocations) ~= "function" then return end
    local remaining, choice, usedSlots = {}, {}, {}
    for _, reagent in ipairs(reagents) do remaining[reagent.itemID] = reagent.quantity end
    for index, slot in ipairs(schematic.reagentSlotSchematics) do
        local slotIndex, dataSlotIndex = slot.slotIndex, slot.dataSlotIndex
        if not safe(slotIndex) or not safe(dataSlotIndex) then return end
        slotIndex = slotIndex or index
        if not positiveInteger(slotIndex) or usedSlots[slotIndex]
            or dataSlotIndex ~= nil and not positiveInteger(dataSlotIndex) then return end
        usedSlots[slotIndex] = true
        local quantities, items = {}, {}
        for _, allocation in transaction:EnumerateAllocations(index) do
            local quantity = call(allocation, "GetQuantity", allocation)
            if not (quantity == 0 or positiveInteger(quantity)) then return end
            if quantity > 0 then
                local reagent = call(allocation, "GetReagent", allocation)
                local itemID = readableTable(reagent) and reagent.itemID
                if not positiveInteger(itemID) or not safe(reagent.currencyID) or reagent.currencyID ~= nil
                    or (remaining[itemID] or 0) < quantity then return end
                if not quantities[itemID] then items[#items + 1] = itemID end
                quantities[itemID] = (quantities[itemID] or 0) + quantity
                local left = remaining[itemID] - quantity
                remaining[itemID] = left > 0 and left or nil
            end
        end
        table.sort(items)
        for _, itemID in ipairs(items) do
            choice[#choice + 1] = {itemID = itemID, quantity = quantities[itemID], slotIndex = slotIndex,
                dataSlotIndex = dataSlotIndex}
        end
    end
    if not next(remaining) then return {reagents = choice} end
end

function Modern.ReadSelectedOutput(recipeID, form)
    local operation, info, modified, concentrated, transaction, schematic = readSelectedOperation(recipeID, form, true)
    if not operation then return end
    local qualityID = selectedQualityID(info, operation, recipeID)
    if not qualityID then return end
    local api = C_TradeSkillUI
    local output = call(api, "GetRecipeOutputItemData", recipeID, modified, nil, qualityID)
    if not readableTable(output) then return end
    local result = itemIdentity(api, info, operation, qualityID, concentrated, output.hyperlink, output.itemID)
    if not result then return end
    result.reagents = selectedItemReagents(transaction, schematic, modified)
    if result.qualityGuaranteed and concentrated == false
        and call(api, "GetItemCraftedQualityByItemInfo", result.hyperlink) == result.craftingQuality then
        local ok, choice = pcall(selectedQualityChoice, transaction, schematic, result.reagents)
        if ok then result.reagentChoice = choice end
    end
    return result, operation, modified, schematic
end

-- The native order adapter supplies the queried order and crafter-only allocation
-- used by GetCraftingOperationInfoForOrder. The order tooltip resolves the item link.
function Modern.ReadClaimedOrderOutput(orderView, operation, reagents, orderID, concentrated)
    local states = Enum and Enum.CraftingOrderState
    local tooltipItem = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    local api = C_TradeSkillUI
    if not states or states.Claimed == nil or tooltipItem == nil or not api or not readableTable(orderView)
        or not readableTable(reagents) or not safe(orderID) or orderID == nil or orderID == 0
        or not safe(concentrated) or type(concentrated) ~= "boolean"
        or call(Professions, "InLocalCraftingMode") ~= true or call(api, "IsDataSourceChanging") == true then return end
    local order = orderView.order
    if not readableTable(order) or not safe(order.orderID) or order.orderID ~= orderID
        or not safe(order.orderState) or order.orderState ~= states.Claimed or not positiveInteger(order.spellID)
        or not safe(order.isRecraft) or order.isRecraft or not safe(order.isFulfillable) or order.isFulfillable
        or call(orderView, "IsRecrafting", orderView) ~= false then return end
    local recipeID = order.spellID
    local claimed = call(C_CraftingOrders, "GetClaimedOrder")
    if not readableTable(claimed) or not safe(claimed.orderID) or claimed.orderID ~= orderID
        or not safe(claimed.spellID) or claimed.spellID ~= recipeID or not safe(claimed.isRecraft) or claimed.isRecraft
        or not safe(claimed.isFulfillable) or claimed.isFulfillable then return end
    local details = orderView.OrderDetails
    local form = readableTable(details) and details.SchematicForm
    if not readableTable(form) or not safe(form.isInspection) or form.isInspection
        or not safe(form.isRecraft) or form.isRecraft then return end
    local info = call(form, "GetRecipeInfo", form)
    if not qualityRecipe(info, recipeID) then return end
    local transaction = call(form, "GetTransaction", form)
    if not ordinarySchematic(transaction, recipeID)
        or call(transaction, "IsApplyingConcentration", transaction) ~= concentrated
        or call(transaction, "HasMetAllRequirements", transaction) ~= true then return end
    local qualityID = selectedQualityID(info, operation, recipeID)
    local minimum = order.minQuality
    if not qualityID or not safe(minimum) or (minimum ~= nil
        and (type(minimum) ~= "number" or minimum > operation.craftingQuality)) then return end
    local getLevel = form.GetCurrentRecipeLevel
    if type(getLevel) ~= "function" then return end
    local ok, level = pcall(getLevel, form)
    if not ok or not safe(level) or (level ~= nil and not positiveInteger(level)) then return end

    -- The native order tooltip uses the full transaction, including customer
    -- allocations, even though the operation/submission list is crafter-only.
    local tooltipReagents = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    if not readableTable(tooltipReagents) then return end
    local output = call(C_TooltipInfo, "GetRecipeResultItemForOrder", recipeID, tooltipReagents, orderID, level, qualityID)
    if not readableTable(output) or not safe(output.type) or output.type ~= tooltipItem then return end
    local result = itemIdentity(api, info, operation, qualityID, concentrated, output.hyperlink, output.id)
    if result and call(api, "GetItemCraftedQualityByItemInfo", result.hyperlink) == result.craftingQuality then
        result.orderID = orderID
        return result
    end
end

local function readOperation(recipeID, recipe, options, transaction, reagents, schematic)
    local api = C_TradeSkillUI
    if not api or type(api.GetCraftingOperationInfo) ~= "function" then return end
    if Professions and type(Professions.InLocalCraftingMode) == "function"
        and call(Professions, "InLocalCraftingMode") ~= true then return end

    local info = options.recipeInfo or recipe.info or call(api, "GetRecipeInfo", recipeID)
    if not readableTable(info) or not safe(info.recipeID) or info.recipeID ~= recipeID
        or not safe(info.learned) or info.learned ~= true or not safe(info.supportsCraftingStats)
        or info.supportsCraftingStats == false then return end

    if readableTable(schematic) and safe(schematic.hasCraftingOperationInfo)
        and schematic.hasCraftingOperationInfo == false then return end

    local orderID = options.orderID
    local allocationGUID = options.allocationItemGUID
    local concentration = options.applyConcentration
    if not safe(orderID) or not safe(allocationGUID) or not safe(concentration) then return end
    if transaction then
        if orderID == nil then
            local getRecraft = transaction.GetRecraftAllocation
            if type(getRecraft) ~= "function" then return end
            local ok, recraftGUID, recraftOrderID = pcall(getRecraft, transaction)
            if not (ok and safe(recraftGUID) and safe(recraftOrderID)) then return end
            orderID = recraftOrderID
        end
        if orderID == nil and allocationGUID == nil then
            local getAllocation = transaction.GetAllocationItemGUID
            if type(getAllocation) ~= "function" then return end
            local ok, guid = pcall(getAllocation, transaction)
            if not (ok and safe(guid)) then return end
            allocationGUID = guid
        end
        if concentration == nil then concentration = call(transaction, "IsApplyingConcentration", transaction) end
        if type(concentration) ~= "boolean" then return end
    elseif reagents == nil and orderID == nil and allocationGUID == nil then
        reagents = defaultReagents(schematic)
    end
    -- Require a known allocation so finishing reagents and tool effects belong to the requested craft.
    if not readableTable(reagents) or (orderID ~= nil and not positiveInteger(orderID))
        or (allocationGUID ~= nil and (type(allocationGUID) ~= "string" or allocationGUID == ""))
        or (concentration ~= nil and type(concentration) ~= "boolean") then return end
    if orderID ~= nil then
        return call(api, "GetCraftingOperationInfoForOrder", recipeID, reagents, orderID, concentration == true)
    end
    return call(api, "GetCraftingOperationInfo", recipeID, reagents, allocationGUID, concentration == true)
end

local function reagentFitsSlot(slots, slotIndex, itemID)
    for _, slot in ipairs(slots) do
        if readableTable(slot) and safe(slot.dataSlotIndex) and slot.dataSlotIndex == slotIndex
            and readableTable(slot.reagents) then
            for _, reagent in ipairs(slot.reagents) do
                if readableTable(reagent) and safe(reagent.itemID) and reagent.itemID == itemID then return true end
            end
        end
    end
end

local function addReagentModifiers(modifiers, reagents, schematic, recipeID)
    if not readableTable(reagents) or not readableTable(schematic) or not safe(schematic.recipeID)
        or schematic.recipeID ~= recipeID or not readableTable(schematic.reagentSlotSchematics) then return end
    local seen = {}
    for _, allocation in ipairs(reagents) do
        if readableTable(allocation) and readableTable(allocation.reagent) then
            local itemID, quantity, slotIndex = allocation.reagent.itemID, allocation.quantity, allocation.dataSlotIndex
            local factor = safe(itemID) and type(itemID) == "number" and finishingBonus[itemID]
            if factor and not seen[itemID] and safe(quantity) and type(quantity) == "number"
                and quantity > 0 and quantity < math.huge and quantity % 1 == 0
                and safe(slotIndex) and type(slotIndex) == "number" and slotIndex > 0
                and reagentFitsSlot(schematic.reagentSlotSchematics, slotIndex, itemID) then
                seen[itemID] = true
                modifiers[#modifiers + 1] = {kind = "finishing-reagent", itemID = itemID, factor = factor}
            end
        end
    end
end

local function addPerkModifiers(modifiers, recipeID)
    local scopes = FC.CraftOutputModernPerks and FC.CraftOutputModernPerks[recipeID]
    local states = Enum and Enum.ProfessionsSpecPerkState
    if not scopes or not states or states.Earned == nil or not C_ProfSpecs then return end
    for _, scope in ipairs(scopes) do
        local configID = call(C_ProfSpecs, "GetConfigIDForSkillLine", scope.skillLineID)
        if type(configID) == "number" and configID > 0 then
            for _, perk in ipairs(scope.perks) do
                if call(C_ProfSpecs, "GetStateForPerk", perk.id, configID) == states.Earned then
                    modifiers[#modifiers + 1] = {kind = "profession-perk", perkID = perk.id, factor = perk.factor}
                end
            end
        end
    end
end

local function readBonus(operation, recipeID, reagents, schematic)
    local result = readStats(operation, recipeID)
    if result and result.applicable then
        result.temporaryStats, result.temporaryStatsVerified = Modern.ReadTemporaryOutputStats(recipeID)
        local modifiers = {}
        addReagentModifiers(modifiers, reagents, schematic, recipeID)
        addPerkModifiers(modifiers, recipeID)
        if #modifiers > 0 then result.bonusUnitsModifiers = modifiers end
    end
    return result
end

function Modern.ReadSelectedSalvageBonus(recipeID, form, inputItemID, guid)
    if FC.target ~= "retail" and FC.target ~= "forever" then return end
    if not positiveInteger(inputItemID) or not safe(guid) or type(guid) ~= "string" or guid == "" then return end
    local info = selectedPersonalRecipeInfo(recipeID, form)
    if not (readableTable(info) and safe(info.recipeID) and info.recipeID == recipeID
        and safe(info.learned) and info.learned == true and safe(info.isSalvageRecipe) and info.isSalvageRecipe == true
        and safe(info.supportsCraftingStats) and info.supportsCraftingStats == true) then return end
    for _, flag in ipairs({"isRecraft", "isDummyRecipe", "isGatheringRecipe", "isEnchantingRecipe"}) do
        if not safe(info[flag]) or info[flag] then return end
    end
    if not safe(info.unlockedRecipeLevel) or (info.unlockedRecipeLevel ~= nil
        and (type(info.unlockedRecipeLevel) ~= "number" or info.unlockedRecipeLevel > 1)) then return end
    local transaction = call(form, "GetTransaction", form)
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == recipeID
        and call(transaction, "HasRecraftAllocation", transaction) == false) then return end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    local types = Enum and Enum.TradeskillRecipeType
    if not (types and types.Salvage ~= nil and readableTable(schematic) and safe(form.recipeSchematic)
        and schematic == form.recipeSchematic and safe(schematic.recipeID) and schematic.recipeID == recipeID
        and safe(schematic.recipeType) and schematic.recipeType == types.Salvage
        and safe(schematic.hasCraftingOperationInfo) and schematic.hasCraftingOperationInfo == true
        and safe(schematic.isRecraft) and schematic.isRecraft == false) then return end
    local target = call(transaction, "GetSalvageAllocation", transaction)
    if not (readableTable(target) and call(target, "GetItemID", target) == inputItemID
        and call(target, "GetItemGUID", target) == guid
        and call(transaction, "GetAllocationItemGUID", transaction) == guid) then return end
    local reagents = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    local concentration = call(transaction, "IsApplyingConcentration", transaction)
    if not readableTable(reagents) or type(concentration) ~= "boolean" then return end

    -- Read the same allocation as Blizzard's details panel without running
    -- the form helper that can toggle the character's Concentration setting.
    local operation = call(C_TradeSkillUI, "GetCraftingOperationInfo", recipeID, reagents, guid, concentration)
    local result = readBonus(operation, recipeID, reagents, schematic)
    if result and result.applicable then return result end
end

local function earnedProfessionPerk(skillLineID, perk)
    local states = Enum and Enum.ProfessionsSpecPerkState
    local config = states and call(C_ProfSpecs, "GetConfigIDForSkillLine", skillLineID)
    return positiveInteger(config) and states.Earned ~= nil
        and call(C_ProfSpecs, "GetStateForPerk", perk, config) == states.Earned
end

function Modern.GetDailySideKind(recipeID)
    if FC.enchantingTarget ~= "retail" or not positiveInteger(recipeID) then return end
    if recipeID >= firstBulkPotion and recipeID <= lastBulkPotion then return "potion" end
    if bulkFlasks[recipeID] then return "flask" end
end

function Modern.ReadDailySideOutput(recipe)
    if not readableTable(recipe) then return end
    local recipeID = recipe.recipeID
    local kind = Modern.GetDailySideKind(recipeID)
    if not kind then return end
    local api, catalog = C_TradeSkillUI, FC.Catalog
    if (catalog and catalog.IsForeignSession and call(catalog, "IsForeignSession") ~= false)
        or (api and api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false) then return end
    local info = recipe.info
    if safe(info) and info == nil then info = call(api, "GetRecipeInfo", recipeID) end
    if not readableTable(info) or not safe(info.recipeID) or info.recipeID ~= recipeID
        or not safe(info.learned) or info.learned ~= true or not safe(info.isRecraft) or info.isRecraft then return end
    local perk = kind == "potion" and potionBulkPerk or flaskBulkPerk
    if earnedProfessionPerk(2871, perk) then return kind end
end

function Modern.MatchDailySideOutput(recipeID, outputs)
    local kind = Modern.GetDailySideKind(recipeID)
    if not kind or not readableTable(outputs) then return end
    local expected = kind == "potion" and 5 or 1
    local first = kind == "potion" and (firstFleetingPotion + 3 * (recipeID - firstBulkPotion)) or nil
    local found
    for _, row in ipairs(outputs) do
        if readableTable(row) and safe(row.kind) and row.kind == "item" and positiveInteger(row.id) then
            local id = row.id
            local matches
            if first then
                matches = (id >= first and id <= first + 2)
                    -- Blizzard substitutes a Healing Potion on classes unable to use mana.
                    or (recipeID <= 430593 and id >= 212942 and id <= 212944)
            else
                matches = bulkFlasks[recipeID][id]
            end
            if matches then
                if found or not safe(row.firstCraftReward) or row.firstCraftReward
                    or not safe(row.quantity) or row.quantity ~= expected then return end
                found = id
            end
        end
    end
    if found then return kind, found, expected end
end

function Modern.GetNextDailyReset()
    local now = call(_G, "GetServerTime")
    local remaining = call(C_DateAndTime, "GetSecondsUntilDailyReset")
    if positiveInteger(now) and now < math.huge and type(remaining) == "number"
        and remaining > 2 and remaining < 27 * 3600 then
        return math.floor(now + remaining + 0.5)
    end
end

function Modern.IsSameDailyReset(reset)
    local current = Modern.GetNextDailyReset()
    return current and positiveInteger(reset) and math.abs(current - reset) <= 2 or false
end

function Modern.ReadRefiningSideOutput(recipe)
    if FC.enchantingTarget ~= "retail" or not readableTable(recipe) or not positiveInteger(recipe.recipeID)
        or not safe(recipe.outputItemID) or not safe(recipe.legacy) or recipe.legacy
        or not safe(recipe.outputKind) or recipe.outputKind and recipe.outputKind ~= "item" then return end
    local perk = refiningPerks[recipe.recipeID]
    if not perk or recipe.outputItemID ~= perk.itemID then return end
    local catalog, api = FC.Catalog, C_TradeSkillUI
    if (catalog and catalog.IsForeignSession and call(catalog, "IsForeignSession") ~= false)
        or (api and api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false) then return end
    local info = recipe.info
    if safe(info) and info == nil then info = call(api, "GetRecipeInfo", recipe.recipeID) end
    if not readableTable(info) or not safe(info.recipeID) or info.recipeID ~= recipe.recipeID
        or not safe(info.learned) or info.learned ~= true or not safe(info.isRecraft) or info.isRecraft then return end
    if earnedProfessionPerk(2833, perk.perkID) then return perk.kind end
end

function Modern.Read(recipe, options)
    local recipeID = recipe and recipe.recipeID
    if not safe(recipeID) or type(recipeID) ~= "number" or recipeID <= 0 or recipeID % 1 ~= 0 then return end
    options = options or {}
    local operation, reagents = options.operationInfo, options.craftingReagents
    if not safe(operation) or not safe(reagents) or (operation == nil and options.skipOperation) then return end

    local form = options.form
    local transaction = form and selectedTransaction(form, recipeID)
    if form and not transaction then return readBonus(operation, recipeID) end
    if reagents == nil and transaction then reagents = call(transaction, "CreateCraftingReagentInfoTbl", transaction) end
    local schematic = options.schematic or (form and form.recipeSchematic) or recipe.schematic
    if operation == nil then operation = readOperation(recipeID, recipe, options, transaction, reagents, schematic) end
    return readBonus(operation, recipeID, reagents, schematic)
end

local function plannedModifiedReagents(schematic, choice)
    local dataTypes = Enum and Enum.TradeskillSlotDataType
    local reagentTypes = Enum and Enum.CraftingReagentType
    local slots = schematic.reagentSlotSchematics
    if not dataTypes or dataTypes.Reagent == nil or dataTypes.ModifiedReagent == nil
        or not reagentTypes or reagentTypes.Basic == nil or not readableTable(slots)
        or not readableTable(choice) then return end

    local bySlot, modified, usedDataSlots = {}, {}, {}
    for _, line in pairs(choice) do
        if not readableTable(line) or not positiveInteger(line.slotIndex) or bySlot[line.slotIndex]
            or not positiveInteger(line.itemID) or not positiveInteger(line.quantity) then return end
        bySlot[line.slotIndex] = line
    end

    for _, slot in ipairs(slots) do
        if not readableTable(slot) or not positiveInteger(slot.slotIndex) or not safe(slot.reagentType)
            or not safe(slot.required) or type(slot.required) ~= "boolean" then return end
        local line = bySlot[slot.slotIndex]
        if slot.required or slot.reagentType == reagentTypes.Basic then
            local slotType = slot.dataSlotType
            local variable = slot.variableQuantities
            if not line or not positiveInteger(slot.quantityRequired) or slot.quantityRequired ~= line.quantity
                or not safe(variable) or (variable ~= nil and (not readableTable(variable) or next(variable)))
                or not readableTable(slot.reagents) or not safe(slotType) then return end
            local itemMatches
            for _, reagent in ipairs(slot.reagents) do
                if not readableTable(reagent) or not positiveInteger(reagent.itemID)
                    or not safe(reagent.currencyID) or reagent.currencyID ~= nil then return end
                if reagent.itemID == line.itemID then itemMatches = true end
            end
            if not itemMatches then return end
            if slotType == dataTypes.ModifiedReagent then
                local dataSlot = slot.dataSlotIndex
                if not positiveInteger(dataSlot) or usedDataSlots[dataSlot] then return end
                usedDataSlots[dataSlot] = true
                modified[#modified + 1] = {reagent = {itemID = line.itemID}, dataSlotIndex = dataSlot,
                    quantity = line.quantity}
            elseif slotType ~= dataTypes.Reagent or #slot.reagents ~= 1 then
                return
            end
            bySlot[slot.slotIndex] = nil
        elseif line then
            -- The planner does not allocate optional or finishing slots.
            return
        end
    end
    if not next(bySlot) then return modified end
end

function Modern.ResolveChoice(recipe, info, schematic, choice)
    local api, clients, output = C_TradeSkillUI, FC.Clients, FC.CraftOutput
    if not readableTable(recipe) or not api or not clients or not output or not output.Resolve
        or not positiveInteger(recipe.recipeID) or not positiveInteger(recipe.professionId)
        or not positiveInteger(recipe.outputItemID) or not safe(recipe.outputKind) or recipe.outputKind ~= "item"
        or call(clients, "CurrentProfessionID") ~= recipe.professionId
        or call(Professions, "InLocalCraftingMode") ~= true then return end

    local recipeID = recipe.recipeID
    local profession = call(api, "GetProfessionInfoByRecipeID", recipeID)
    if not readableTable(profession) or not safe(profession.parentProfessionID) or not safe(profession.professionID)
        or (positiveInteger(profession.parentProfessionID) and profession.parentProfessionID
            or profession.professionID) ~= recipe.professionId then return end
    if output.IsVariableRecipe and output.IsVariableRecipe(recipe) then return end
    if info == nil then info = call(api, "GetRecipeInfo", recipeID) end
    if not ordinaryLearnedRecipe(info, recipeID) or not safe(info.supportsQualities) or info.supportsQualities ~= false
        or not safe(info.supportsCraftingStats) or info.supportsCraftingStats ~= true
        or not safe(info.qualityItemIDs) or (info.qualityItemIDs ~= nil
            and (not readableTable(info.qualityItemIDs) or #info.qualityItemIDs > 1))
        or not safe(info.unlockedRecipeLevel) or (info.unlockedRecipeLevel ~= nil
            and (type(info.unlockedRecipeLevel) ~= "number" or info.unlockedRecipeLevel > 1)) then return end
    if schematic == nil then schematic = call(api, "GetRecipeSchematic", recipeID, false) end
    if not ordinaryItemSchematic(schematic, recipeID) or not safe(schematic.outputItemID)
        or (schematic.outputItemID ~= nil and schematic.outputItemID ~= recipe.outputItemID)
        or not positiveInteger(schematic.quantityMin) or not positiveInteger(schematic.quantityMax)
        or schematic.quantityMax < schematic.quantityMin then return end
    if schematic.outputItemID == nil then
        local item = call(api, "GetRecipeOutputItemData", recipeID)
        if not readableTable(item) or not safe(item.itemID) or item.itemID ~= recipe.outputItemID then return end
    end
    local modified = plannedModifiedReagents(schematic, choice)
    if not modified or (#schematic.reagentSlotSchematics == 0
        and call(api, "HasNoReagentCost", recipeID) ~= true) then return end
    local operation = call(api, "GetCraftingOperationInfo", recipeID, modified, nil, false)
    if not readableTable(operation) or not safe(operation.isQualityCraft) or operation.isQualityCraft then return end
    local descriptor = {recipeID = recipeID, outputItemID = recipe.outputItemID, outputKind = "item",
        professionId = recipe.professionId, info = info, baseOutputMin = schematic.quantityMin,
        baseOutputMax = schematic.quantityMax}
    local profile = output.Resolve(descriptor, {recipeInfo = info, schematic = schematic,
        craftingReagents = modified, operationInfo = operation})
    if profile and profile.source == "multicraft" and profile.bonusKnown then return profile end
end
