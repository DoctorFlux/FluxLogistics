local _, FC = ...
local Salvage = FC.CraftOutputSalvage
if not Salvage then return end
local Thaumaturgy = {}
FC.CraftOutputThaumaturgy = Thaumaturgy

local recipeID, skillLineID = 430315, 2871
-- SpellEffect supplies the display item. CraftingData links each of these
-- nine recipes to a distinct treasure with no fixed crafted item record.
local variableTransmutations = {
    [430618] = {nominalItemID = 223883, resultKind = "mercurial", qualityBased = true},
    [430619] = {nominalItemID = 223883, resultKind = "mercurial", qualityBased = true},
    [430620] = {nominalItemID = 223884, resultKind = "volatile", qualityBased = true},
    [430621] = {nominalItemID = 223884, resultKind = "volatile", qualityBased = true},
    [430622] = {nominalItemID = 223885, resultKind = "ominous", qualityBased = true},
    [430623] = {nominalItemID = 223885, resultKind = "ominous", qualityBased = true},
    [449571] = {nominalItemID = 223886, resultKind = "herbs", qualityBased = true},
    [449572] = {nominalItemID = 223887, resultKind = "herbs", qualityBased = true},
    [449938] = {nominalItemID = 225677, resultKind = "random", qualityBased = false},
}
local gleamingEffects = {
    {kind = "gleaming-transmutagen", perkID = 12421, itemID = 211805, guaranteed = false},
    {kind = "gleaming-transmutagen", perkID = 12418, itemID = 211805, guaranteed = false},
}
local mainEffects = {
    {kind = "additional-transmutagen", perkID = 11586, guaranteed = false},
    {kind = "coreway-catalyst", perkID = 11584, itemID = 210815, guaranteed = false},
    {kind = "gemstone", perkID = 11582, guaranteed = false},
    {kind = "gleaming-transmutagen", perkID = 11580, itemID = 211805, guaranteed = true},
    {kind = "daily-transmutagen", perkID = 12441},
}

-- ItemSalvageLoot 71 identifies the accepted inputs. The specialization
-- family names follow their associated transmutations, independent of the
-- transmutagen the underlying loot table usually gives for each input.
-- TraitDefinition and ProfTraitPerkNode agree on these perks in 12.1.5 and 12.1.7.
-- The native recipes in Alchemy category 1976 with labels 3506, 3504 and
-- 3505 share these material perks. A mixed recipe can have two labels.
local families = {
    {name = "ominous", inputTransmutagen = 211802,
        transmutations = {430622, 430623, 449572, 449573, 449575}, materials = {
        210933, 210934, 210935, 212667, 212668, 212669, 210799, 210800, 210801, 210802, 210803, 210804,
    }, effects = {
        {kind = "family-transmutagen", perkID = 12426, itemID = 211802, guaranteed = false},
        {kind = "family-transmutagen", perkID = 12424, itemID = 211802, guaranteed = false},
    }, extra = {{kind = "family-transmutagen", perkID = 12423, itemID = 211804, guaranteed = true}}},
    {name = "volatile", inputTransmutagen = 211804,
        transmutations = {430620, 430621, 449571, 449572, 449573, 449574}, materials = {
        210930, 210931, 210932, 210796, 210797, 210798, 219946, 219947, 219948, 224828, 228231, 228232,
    }, effects = {
        {kind = "family-transmutagen", perkID = 12432, itemID = 211804, guaranteed = false},
        {kind = "family-transmutagen", perkID = 12430, itemID = 211804, guaranteed = false},
    }, extra = {{kind = "family-transmutagen", perkID = 12429, itemID = 211803, guaranteed = true}}},
    {name = "mercurial", inputTransmutagen = 211803,
        transmutations = {430618, 430619, 449571, 449574, 449575}, materials = {
        210808, 210809, 210810, 210805, 210806, 210807, 210936, 210937, 210938, 212664, 212665, 212666,
    }, effects = {
        {kind = "family-transmutagen", perkID = 12438, itemID = 211803, guaranteed = false},
        {kind = "family-transmutagen", perkID = 12436, itemID = 211803, guaranteed = false},
    }, extra = {{kind = "family-transmutagen", perkID = 12435, itemID = 211802, guaranteed = true}}},
}
local familyByInput, familiesByTransmutation = {}, {}
for _, family in ipairs(families) do
    familyByInput[family.inputTransmutagen] = family
    for _, itemID in ipairs(family.materials) do familyByInput[itemID] = family end
    for _, spellID in ipairs(family.transmutations) do
        local matching = familiesByTransmutation[spellID] or {}
        matching[#matching + 1] = family
        familiesByTransmutation[spellID] = matching
    end
end

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

function Thaumaturgy.GetVariableTransmutation(spellID, professionID)
    if FC.target ~= "retail" or not positiveInteger(spellID) or not safe(professionID) or professionID ~= 171 then return end
    local rule = variableTransmutations[spellID]
    if rule then
        return {recipeID = spellID, kind = "transmutation", nominalItemID = rule.nominalItemID,
            resultKind = rule.resultKind, qualityBased = rule.qualityBased}
    end
end

-- The native caller supplies recipe info and operation from the same current
-- personal allocation. Recipe quality describes the operation, not a SKU.
function Thaumaturgy.ReadVariableTransmutationQuality(metadata, info, operation)
    if FC.target ~= "retail" or not readableTable(metadata) or not positiveInteger(metadata.recipeID)
        or not readableTable(info) or not readableTable(operation) then return end
    local spellID = metadata.recipeID
    local rule = variableTransmutations[spellID]
    if not rule or not rule.qualityBased or not safe(info.recipeID) or info.recipeID ~= spellID
        or not safe(info.learned) or info.learned ~= true or not safe(info.supportsQualities) or info.supportsQualities ~= true
        or not readableTable(info.qualityIDs) or not safe(operation.recipeID) or operation.recipeID ~= spellID
        or not safe(operation.isQualityCraft) or operation.isQualityCraft ~= true then return end
    for _, key in ipairs({"isRecraft", "isDummyRecipe", "isGatheringRecipe", "isEnchantingRecipe", "isSalvageRecipe"}) do
        if not safe(info[key]) or info[key] then return end
    end
    local rank = operation.craftingQuality
    if positiveInteger(rank) and positiveInteger(info.qualityIDs[rank]) then return rank end
end

function Thaumaturgy.VariableTransmutationText(data)
    if not readableTable(data) or not positiveInteger(data.recipeID) then return end
    local rule = variableTransmutations[data.recipeID]
    if not rule then return end
    local L = FC.L
    local family = L.craftOutputSalvageFamilies[rule.resultKind]
    local details = L.craftOutputVariableTransmutationDetails
    local text = family and details.family:format(family) or details[rule.resultKind]
    if rule.qualityBased and positiveInteger(data.craftingQuality) then
        text = text .. "\n" .. L.craftOutputVariableTransmutationQuality:format(data.craftingQuality)
    end
    return text, L.craftOutputVariableTransmutation
end

-- The caller supplies the input from the character's current personal salvage
-- form. An effect describes an earned perk's trigger, never an item minimum.
function Thaumaturgy.Read(selectedRecipeID, inputItemID)
    if FC.target ~= "retail" or not safe(selectedRecipeID) or selectedRecipeID ~= recipeID
        or not safe(inputItemID) or type(inputItemID) ~= "number" then return end
    local family = familyByInput[inputItemID]
    local config = family and Salvage.ReadContext(recipeID, skillLineID)
    if not config then return end
    local effects = {}
    Salvage.AppendEarned(effects, config, mainEffects)
    Salvage.AppendEarned(effects, config, gleamingEffects)
    Salvage.AppendEarned(effects, config, family.effects)
    Salvage.AppendEarned(effects, config, family.extra)
    return {recipeID = recipeID, inputItemID = inputItemID, family = family.name,
        inputKind = inputItemID == family.inputTransmutagen and "transmutagen" or "material", effects = effects}
end

function Thaumaturgy.ReadNonSalvageSideEffects(recipe)
    if not readableTable(recipe) or not safe(recipe.legacy) or recipe.legacy then return end
    local transmutationID = recipe.recipeID
    if not safe(transmutationID) or type(transmutationID) ~= "number" then return end
    local matching = familiesByTransmutation[transmutationID]
    local config = matching and Salvage.ReadContext(transmutationID, skillLineID, true)
    if not config then return end

    local effects = {}
    Salvage.AppendEarned(effects, config, gleamingEffects)
    for _, family in ipairs(matching) do
        Salvage.AppendEarned(effects, config, family.effects)
    end
    for _, effect in ipairs(effects) do effect.kind = "transmutation-byproduct" end
    if #effects > 0 then return {effects = effects} end
end
