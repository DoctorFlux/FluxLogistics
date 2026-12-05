local namespace = {target = "retail"}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutputSalvage.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutputThaumaturgy.lua"))("FluxLogistics", namespace)
local read = namespace.CraftOutputSalvage.Read
local thaumaturgy = namespace.CraftOutputThaumaturgy
local readTransmutation = thaumaturgy.ReadNonSalvageSideEffects

local recipeID = 430315
local selected = {recipeID = recipeID, learned = true, isSalvageRecipe = true}
local foreign, localMode, loading, configID = false, true, false, 71
namespace.Catalog = {IsForeignSession = function() return foreign end}
Professions = {InLocalCraftingMode = function() return localMode end}
C_TradeSkillUI = {
    GetRecipeInfo = function(id) if id == selected.recipeID then return selected end end,
    IsDataSourceChanging = function() return loading end,
}
Enum = {ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
local earned = Enum.ProfessionsSpecPerkState.Earned
local perkStates, queried = {}, {}
C_ProfSpecs = {
    GetConfigIDForSkillLine = function(id) assert(id == 2871); return configID end,
    GetStateForPerk = function(id, config)
        assert(config == 71)
        queried[id] = true
        return perkStates[id] or Enum.ProfessionsSpecPerkState.Unearned
    end,
}

for _, id in ipairs({11580, 11582, 11584, 11586, 12441, 12421, 12423, 12426, 12429, 12432, 12435, 12438}) do
    perkStates[id] = earned
end
perkStates[12418] = Enum.ProfessionsSpecPerkState.Pending
local function lookup(profile)
    local byID = {}
    for _, effect in ipairs(profile.effects) do
        assert(effect.quantity == nil and effect.chance == nil and effect.maximum == nil)
        byID[effect.perkID] = effect
    end
    return byID
end

local ominous = assert(read(recipeID, 212668)) -- Gloom Chitin, rank 2
assert(ominous.recipeID == recipeID and ominous.inputItemID == 212668 and ominous.family == "ominous"
    and ominous.inputKind == "material")
local effects = lookup(ominous)
assert(effects[11580].kind == "gleaming-transmutagen" and effects[11580].itemID == 211805 and effects[11580].guaranteed)
assert(effects[11584].kind == "coreway-catalyst" and effects[11584].itemID == 210815 and effects[11584].guaranteed == false)
assert(effects[11582].kind == "gemstone" and effects[11582].itemID == nil and effects[11582].guaranteed == false)
assert(effects[11586].kind == "additional-transmutagen" and effects[11586].guaranteed == false)
assert(effects[12441].kind == "daily-transmutagen" and effects[12441].guaranteed == nil)
assert(effects[12421].guaranteed == false and not effects[12418], "pending perk points do not change output")
assert(effects[12423].itemID == 211804 and effects[12423].guaranteed
    and effects[12426].itemID == 211802 and effects[12426].guaranteed == false)
assert(not queried[12429] and not queried[12435] and not queried[11518], "irrelevant or inactive nodes are not consulted")

local volatile = assert(read(recipeID, 228232)) -- Weavercloth, rank 3
effects = lookup(volatile)
assert(volatile.family == "volatile" and volatile.inputKind == "material" and effects[12429].itemID == 211803
    and effects[12432].itemID == 211804 and not effects[12423], "use the specialization branch, not the base drop color")
local mercurial = assert(read(recipeID, 211803))
effects = lookup(mercurial)
assert(mercurial.family == "mercurial" and mercurial.inputKind == "transmutagen"
    and effects[12435].itemID == 211802 and effects[12438].itemID == 211803 and not effects[12429])
effects[12435].itemID = 1
assert(lookup(read(recipeID, 211803))[12435].itemID == 211802, "the current profile is detached")
assert(read(recipeID, 210805).family == "mercurial")
assert(read(recipeID, 211802).family == "ominous" and read(recipeID, 211804).family == "volatile")

assert(not read(recipeID, 211805) and not read(recipeID, 211796) and not read(recipeID, 1)
    and not read(recipeID, "212668") and not read(449938, 212668))
issecretvalue = function(value) return value == 212668 end
assert(not read(recipeID, 212668))
issecretvalue = nil
foreign = true
assert(not read(recipeID, 212668))
foreign, localMode = false, false
assert(not read(recipeID, 212668))
localMode, loading = true, true
assert(not read(recipeID, 212668))
loading, selected.learned = false, false
assert(not read(recipeID, 212668))
selected.learned, selected.isSalvageRecipe = true, false
assert(not read(recipeID, 212668))
selected.isSalvageRecipe, configID = true, nil
assert(not read(recipeID, 212668))
configID, perkStates = 71, {}
assert(#read(recipeID, 212668).effects == 0)

for _, id in ipairs({11580, 11582, 11584, 11586, 12441, 12422, 12421, 12423, 12426, 12429, 12432, 12435, 12438}) do
    perkStates[id] = earned
end
perkStates[12418] = Enum.ProfessionsSpecPerkState.Pending
selected = {recipeID = 430623, learned = true, isSalvageRecipe = false}
local transmutation = {recipeID = selected.recipeID}
queried = {}
local result = assert(readTransmutation(transmutation))
effects = lookup(result)
assert(#result.effects == 2 and result.family == nil and result.inputItemID == nil)
assert(effects[12421].kind == "transmutation-byproduct" and effects[12421].itemID == 211805
    and effects[12421].guaranteed == false and not effects[12418])
assert(effects[12426].itemID == 211802 and effects[12426].guaranteed == false and not queried[12432])
assert(not queried[12422] and not queried[12423] and not queried[11580] and not queried[12441],
    "only verified conditional transmutation perks apply")
effects[12426].itemID = 1
assert(lookup(readTransmutation(transmutation))[12426].itemID == 211802)

selected.recipeID, transmutation.recipeID = 449572, 449572 -- Ominous Herbs (Ominous and Volatile labels)
effects = lookup(assert(readTransmutation(transmutation)))
assert(effects[12426].itemID == 211802 and effects[12432].itemID == 211804 and not effects[12438])
selected.recipeID, transmutation.recipeID = 449573, 449573 -- Mercurial Coalescence consumes Volatile and Ominous
effects = lookup(assert(readTransmutation(transmutation)))
assert(effects[12426].itemID == 211802 and effects[12432].itemID == 211804 and not effects[12438])
selected.recipeID, transmutation.recipeID = 449574, 449574
effects = lookup(assert(readTransmutation(transmutation)))
assert(effects[12432].itemID == 211804 and effects[12438].itemID == 211803 and not effects[12426])
assert(not readTransmutation({recipeID = 430619}), "a stale context cannot read a different recipe's perks")

for _, id in ipairs({430315, 430624, 449938, 427174, 430345, 444939}) do
    selected.recipeID = id
    assert(not readTransmutation({recipeID = id}))
end
selected.recipeID, transmutation.recipeID = 430619, 430619
assert(readTransmutation(transmutation))
selected.learned = false
assert(not readTransmutation(transmutation))
selected.learned, selected.isSalvageRecipe = true, true
assert(not readTransmutation(transmutation))
selected.isSalvageRecipe, selected.isRecraft = false, true
assert(not readTransmutation(transmutation))
selected.isRecraft, foreign = false, true
assert(not readTransmutation(transmutation))
foreign, configID = false, nil
assert(not readTransmutation(transmutation))
configID, perkStates = 71, {}
assert(not readTransmutation(transmutation))
perkStates[12421] = earned

local getVariable = thaumaturgy.GetVariableTransmutation
local nominalItems = {[430618] = 223883, [430619] = 223883, [430620] = 223884, [430621] = 223884,
    [430622] = 223885, [430623] = 223885, [449571] = 223886, [449572] = 223887, [449938] = 225677}
for id, nominal in pairs(nominalItems) do
    local metadata = assert(getVariable(id, 171))
    assert(metadata.recipeID == id and metadata.kind == "transmutation" and metadata.nominalItemID == nominal)
    assert(metadata.qualityBased == (id ~= 449938))
    assert(metadata.itemID == nil and metadata.candidateItemIDs == nil and metadata.outputMin == nil)
end
for _, id in ipairs({430315, 430624, 449573, 449574, 449575, 444939}) do
    assert(not getVariable(id, 171), "fixed coalescence and Blasphemite recipes stay ordinary")
end
assert(not getVariable(430623, 755) and not getVariable("430623", 171) and not getVariable(430623))
local metadata = assert(getVariable(430623, 171))
metadata.nominalItemID = 1
assert(getVariable(430623, 171).nominalItemID == 223885)

local readQuality = thaumaturgy.ReadVariableTransmutationQuality
local info = {recipeID = 430623, learned = true, supportsQualities = true, qualityIDs = {12, 24, 36}}
local operation = {recipeID = 430623, isQualityCraft = true, craftingQuality = 2}
metadata.craftingQuality = assert(readQuality(metadata, info, operation))
local details, compact = thaumaturgy.VariableTransmutationText(metadata)
assert(metadata.craftingQuality == 2 and details:find("assortment of Ominous materials", 1, true)
    and details:find("Selected recipe quality 2", 1, true) and compact == namespace.L.craftOutputVariableTransmutation)
assert(thaumaturgy.VariableTransmutationText(getVariable(449571, 171)):find("assortment of herbs", 1, true))
assert(thaumaturgy.VariableTransmutationText(getVariable(449938, 171)):find("random materials", 1, true))
operation.craftingQuality = 4
assert(not readQuality(metadata, info, operation), "the live recipe must advertise the operation's tier")
operation.craftingQuality, operation.recipeID = 2, 430622
assert(not readQuality(metadata, info, operation), "a named route sharing the same icon is still another recipe")
operation.recipeID, info.isRecraft = 430623, true
assert(not readQuality(metadata, info, operation))
info.recipeID, info.isRecraft, operation.recipeID = 449938, false, 449938
assert(not readQuality(getVariable(449938, 171), info, operation), "Gleaming Chaos has no defined quality preview")

namespace.target = "forever"
assert(not read(recipeID, 212668))
assert(not readTransmutation(transmutation))
assert(not getVariable(430623, 171))

print("Thaumaturgy selected input and named transmutation earned bonus tests passed")
