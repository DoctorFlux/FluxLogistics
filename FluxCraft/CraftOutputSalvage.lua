local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Salvage = {}
FC.CraftOutputSalvage = Salvage

local recyclingRecipeID, prospectingRecipeID, algariProspectingRecipeID = 1229930, 1231127, 434018
local unravelRecipeID, dragonProspectingRecipeID, reclaimRecipeID = 376562, 374627, 370748
local starfishLureRecipeID, starfishLureItemID, midnightFishing = 1231090, 241151, 2911
local starfish = {[274595] = true, [274596] = true, [274597] = true}
local starfishLureBuilds = {["12.1.5"] = 70961, ["12.1.7"] = 71138}

local comprehensionSkillLine = 3012
local comprehensionScrollSpell, comprehensionScrollSkill = 435563, 15
-- Forever 1.60.1.71139: SpellEffect consumes one selected scroll.
-- ItemSalvageLoot 255, 261, 262 and 263 expose only the input IDs and treasure IDs.
local comprehensionRecipes = {
    [1309973] = {requiredSkill = 1, inputs = {[211780] = true, [211785] = true, [211786] = true, [211787] = true}},
    [1309965] = {requiredSkill = 15, inputs = {[211784] = true, [211853] = true, [211854] = true, [211855] = true}},
    [1310029] = {requiredSkill = 50, inputs = {
        [213543] = true, [213544] = true, [213545] = true, [213546] = true, [213547] = true}},
    [1310030] = {requiredSkill = 175, inputs = {[281015] = true, [281016] = true, [281017] = true, [281018] = true}},
}

-- ItemSalvageLoot 112 and 104 identify the accepted input IDs in both
-- 12.1.5.70961 and 12.1.7.71138. Their treasure IDs do not expose item counts.
local recyclable = {}
for _, itemID in ipairs({
    238197, 238198, 238202, 238203, 238204, 238205, 239198, 239200, 239201, 239202,
    239700, 239701, 239702, 239703, 240164, 240165, 240166, 240167, 243574, 243575,
    243576, 243577, 244603, 244604, 244607, 244608, 244631, 244632, 244633, 244634,
    244635, 244636, 244637, 244638, 244674, 244675, 245764, 245765, 245766, 245767,
    245781, 245782, 245783, 245784, 245785, 245786, 245787, 245788, 245789, 245790,
    245791, 245792, 245801, 245802, 245803, 245804, 245805, 245806, 245807, 245808,
    245814, 245815, 245816, 245817, 245818, 245819, 245820, 245821, 245822, 245823,
    245824, 245825, 245826, 245827, 245871, 245872, 245873, 245874, 245875, 245876,
    245877, 245878, 270898, 270899, 273059, 273060, 273068, 273069,
}) do recyclable[itemID] = true end

-- TraitDefinition and ProfTraitPerkNode, scoped to the current trees for
-- Midnight Engineering (1132/1133) and Midnight Jewelcrafting (1137).
local recyclingEffects = {
    {kind = "recycling-yield", perkID = 15237},
    {kind = "recycling-reagent", perkID = 15263, guaranteed = false},
}
local prospectingEffects = {{kind = "prospecting-gem", perkID = 15425, guaranteed = false}}
local copper = {{kind = "prospecting-diamond", perkID = 15418, guaranteed = false}}
local tin = {{kind = "prospecting-diamond", perkID = 15411, guaranteed = false}}
local silver = {{kind = "prospecting-diamond", perkID = 15404, guaranteed = false}}
local thorium = {{kind = "prospecting-diamond-increased", perkID = 15397}}
local diamondEffects = {
    [237359] = copper, [237361] = copper,
    [237362] = tin, [237363] = tin,
    [237364] = silver, [237365] = silver,
    [237366] = thorium,
}

-- Dragon Isles Prospecting uses ItemSalvageLoot 2 and trait tree 352.
-- Magma Thresher and Crumbled Stone also occur in that table, but the
-- ore-specific output perks have verified scope on the listed ore families.
local prismaticOre = 194545
local dragonProspectingOres = {
    [190394] = true, [190395] = true, [190396] = true, -- Serevite
    [189143] = true, [188658] = true, [190311] = true, -- Draconium
    [190312] = true, [190313] = true, [190314] = true, -- Khaz'gorite
}
local dragonGemEffects = {{kind = "prospecting-raw-gems", perkID = 5299}}
local dragonOreEffects = {
    {kind = "prospecting-glass", perkID = 5297},
    {kind = "prospecting-byproduct", perkID = 5295, itemID = prismaticOre, guaranteed = false},
}
local prismaticOreEffects = {{kind = "prospecting-khazgorite", perkID = 5300, guaranteed = false}}

-- Reclaim Concoctions uses ItemSalvageLoot 4 in both Retail pins. These
-- ranges cover all grades in the exact potion and phial treasure groups.
local reclaimInputEffects = {}
for perkID, ranges in pairs({
    [2183] = {{191351, 191353}, {191360, 191389}, {191393, 191401}, {207021, 207023}, {207039, 207041}}, -- Potion Mastery
    [3416] = {{191318, 191350}, {191354, 191359}, {197720, 197722}}, -- Phial Mastery
}) do
    local effects = {{kind = "reclaim-yield", perkID = perkID, itemID = 191570}}
    for _, range in ipairs(ranges) do
        for itemID = range[1], range[2] do reclaimInputEffects[itemID] = effects end
    end
end

-- Retail 12.1.5.70961 and 12.1.7.71138 use the same ItemSalvageLoot
-- table 68. Spell 427214 consumes five of the selected item, plus one
-- Dilution Solution. The four treasure records do not specify yield.
local neutralizeInputs = {
    [212289] = true, [212292] = true, [212295] = true, [212298] = true, [212301] = true,
    [244835] = true, [244838] = true, [244839] = true,
}
for _, range in ipairs({{211878, 211880}, {212239, 212283}, {212305, 212316}}) do
    for itemID = range[1], range[2] do neutralizeInputs[itemID] = true end
end

-- Both Retail pins distinguish three potions from one flask or phial.
-- ItemSalvageLoot tables 106 and 107 point to two opaque loot records.
local potionRecoveryInputs = {
    [241338] = true, [241339] = true, [268954] = true, [268955] = true,
    [271883] = true, [271884] = true, [271886] = true, [271887] = true, [271889] = true, [271890] = true,
}
for _, range in ipairs({{241286, 241289}, {241292, 241309}}) do
    for itemID = range[1], range[2] do potionRecoveryInputs[itemID] = true end
end
local flaskRecoveryInputs = {[241334] = true}
for itemID = 241320, 241327 do flaskRecoveryInputs[itemID] = true end
local alchemyRecovery = {
    [427214] = {inputs = neutralizeInputs, inputQuantity = 5, itemID = 210815, reagentID = 210828, reagentQuantity = 1},
    [1233129] = {inputs = potionRecoveryInputs, inputQuantity = 3, itemID = 242651, reagentID = 247811, reagentQuantity = 2},
    [1233130] = {inputs = flaskRecoveryInputs, inputQuantity = 1, itemID = 242651, reagentID = 247811, reagentQuantity = 2},
}

-- These learned Dragon Isles and Khaz Algar refinement recipes consume
-- five of one selected grade and produce one of the same material at the
-- next grade. Both Retail pins agree on the ItemSalvageLoot inputs and
-- CraftingReagentQuality categories and grades.
local refinements = {
    [375731] = {grade = 2, [193216] = 193217, [193222] = 193223}, -- Dragon Isles hides
    [375763] = {grade = 3, [193217] = 193218, [193223] = 193224},
    [376611] = {grade = 2, [193208] = 193210}, -- Dragon Isles leather
    [376612] = {grade = 3, [193210] = 193211},
    [376613] = {grade = 2, [193213] = 193214}, -- Dragon Isles scales
    [376614] = {grade = 3, [193214] = 193215},
    [391088] = {grade = 2, [191460] = 191461, [191464] = 191465, [191467] = 191468, [191470] = 191471},
    [391089] = {grade = 3, [191461] = 191462, [191465] = 191466, [191468] = 191469, [191471] = 191472},
    [438811] = {grade = 2, [210796] = 210797, [210799] = 210800, [210802] = 210803,
        [210805] = 210806, [210808] = 210809}, -- Khaz Algar herbs
    [438812] = {grade = 3, [210797] = 210798, [210800] = 210801, [210803] = 210804,
        [210806] = 210807, [210809] = 210810},
    [440929] = {grade = 2, [212670] = 212672, [212674] = 212675}, -- Khaz Algar hides
    [440934] = {grade = 3, [212672] = 212673, [212675] = 212676},
    [440937] = {grade = 2, [212664] = 212665}, -- Khaz Algar leather
    [440938] = {grade = 3, [212665] = 212666},
    [440942] = {grade = 2, [212667] = 212668}, -- Khaz Algar chitin
    [440943] = {grade = 3, [212668] = 212669},
}

-- Hearty recipes use a display item for the schematic and the selected
-- normal meal or feast for the real result. The four input tables
-- (99, 100, 108, 109) and corresponding item records match both Retail pins.
local hearty = {
    [445120] = {inputQuantity = 5, [235805] = 235853}, -- Khaz Algar food
    [462857] = {inputQuantity = 10, [222732] = 222780, [222733] = 222781},
    [1226167] = {inputQuantity = 5, [255847] = 268679, [255848] = 268680,
        [275258] = 275259, [275260] = 275262, [275261] = 275263}, -- Midnight food
    [1232247] = {inputQuantity = 10, [242272] = 242744, [242273] = 242745, [255845] = 266985, [255846] = 266996,
        [275264] = 275267, [275265] = 275268, [275266] = 275269},
}
local function addHeartyRange(recipeID, first, last, firstOutput)
    local inputs = hearty[recipeID]
    for itemID = first, last do inputs[itemID] = firstOutput + itemID - first end
end
addHeartyRange(445120, 222702, 222730, 222750)
addHeartyRange(445120, 222735, 222736, 222783)
addHeartyRange(1226167, 242274, 242278, 242746)
addHeartyRange(1226167, 242280, 242296, 242752)
addHeartyRange(1226167, 242302, 242309, 242769)

-- ItemSalvageLoot 46, 50, 70 and 105 identify the exact Crushing inputs.
-- Both Retail pins consume three gems. Modified crafting slots 262 and
-- 417 identify the additional Bismuth and Dusk-Shrouded Stone.
local cataclysmGems = {}
for itemID = 52177, 52182 do cataclysmGems[itemID] = true end
for itemID = 52190, 52195 do cataclysmGems[itemID] = true end
for itemID = 71805, 71810 do cataclysmGems[itemID] = true end
local dragonGems = {}
for itemID = 192837, 192868 do dragonGems[itemID] = true end
dragonGems[192854], dragonGems[192864] = nil, nil
local algariGems = {
    [212495] = true, [212498] = true, [212505] = true, [212508] = true, [212511] = true,
    [213515] = true, [213516] = true, [213517] = true,
}
for itemID = 213453, 213512 do algariGems[itemID] = true end
local midnightGems = {
    [242553] = true, [242554] = true, [242606] = true, [242607] = true, [242608] = true,
    [242610] = true, [242611] = true, [242612] = true, [242613] = true, [242712] = true,
    [242720] = true, [242721] = true, [242722] = true, [242723] = true, [242724] = true,
    [242725] = true, [242726] = true, [242727] = true,
}
local gemCrushing = {
    [404740] = {inputs = cataclysmGems, itemID = 204356},
    [395696] = {inputs = dragonGems, outputFamilyItemID = 193368},
    [434020] = {inputs = algariGems, outputFamilyItemID = 213219, reagentFamilyItemID = 210930, reagentQuantity = 10},
    [1231132] = {inputs = midnightGems, outputFamilyItemID = 242620, reagentFamilyItemID = 242788, reagentQuantity = 1},
}

-- SpellEffects 454803 and 455548 apply an equipped bag's +1 maximum.
-- ItemSalvageLoot 101 identifies the Khaz Algar Unraveling selections.
local unravelingCloth = {
    [224824] = true, [224826] = true, [224828] = true,
    [228231] = true, [228232] = true, [228233] = true,
    [228234] = true, [228235] = true, [228236] = true,
}
local bagYield = {
    [434020] = {bag = 222867, skill = 2879, profession = 755},
    [446926] = {bag = 224852, skill = 2883, profession = 197, inputs = unravelingCloth},
}

-- Algari Prospecting uses ItemSalvageLoot 69 and Jewelcrafting tree 951.
-- Match reagent grades by CraftingReagentQuality ordering for the dust perk.
local algariOreDust = {
    [210930] = 213219, [210931] = 213220, [210932] = 213221,
    [210933] = 213219, [210934] = 213220, [210935] = 213221,
    [210936] = 213219, [210937] = 213220, [210938] = 213221,
}
local nullStone = 210939
local algariOtherMaterials = {[nullStone] = true, [213398] = true, [240216] = true, [249218] = true}
-- Blizzard's October 25, 2024 hotfix guarantees byproducts from Algari
-- ore, naming Glittering Glass (213399) and Handful of Pebbles (213398).
-- The guaranteed output is from the group as a whole.
local algariOreByproduct = "algari-prospecting-base-byproducts"
local sapphire, ruby, onyx, emerald, amber = 212508, 212495, 212511, 212505, 212498
local algariProspectingEffects = {
    {kind = "prospecting-reagents", perkID = 11224, guaranteed = false},
    {kind = "prospecting-byproduct", perkID = 11216, itemID = amber, guaranteed = false},
    {kind = "prospecting-second-gem", perkID = 11196, itemID = sapphire, guaranteed = false},
    {kind = "prospecting-second-gem", perkID = 11201, itemID = ruby, guaranteed = false},
    {kind = "prospecting-second-gem", perkID = 11206, itemID = onyx, guaranteed = false},
    {kind = "prospecting-second-gem", perkID = 11211, itemID = emerald, guaranteed = false},
}
local nullStoneEffects = {
    {kind = "prospecting-byproduct", perkID = 11198, itemID = sapphire, guaranteed = false},
    {kind = "prospecting-byproduct", perkID = 11203, itemID = ruby, guaranteed = false},
    {kind = "prospecting-byproduct", perkID = 11208, itemID = onyx, guaranteed = false},
    {kind = "prospecting-byproduct", perkID = 11213, itemID = emerald, guaranteed = false},
}
local aqiriteEffects = {
    {kind = "prospecting-ore-gem", perkID = 11205, itemID = ruby, guaranteed = false},
    {kind = "prospecting-ore-gem", perkID = 11210, itemID = onyx, guaranteed = false},
}
local ironclawEffects = {
    {kind = "prospecting-ore-gem", perkID = 11200, itemID = sapphire, guaranteed = false},
    {kind = "prospecting-ore-gem", perkID = 11215, itemID = emerald, guaranteed = false},
}
local algariMaterialEffects = {
    [210933] = aqiriteEffects, [210934] = aqiriteEffects, [210935] = aqiriteEffects,
    [210936] = ironclawEffects, [210937] = ironclawEffects, [210938] = ironclawEffects,
    [nullStone] = nullStoneEffects,
}

local function rousingPerks(itemID)
    return {
        guaranteed = {{kind = "rousing-element", perkID = 6566, itemID = itemID, guaranteed = true}},
        chance = {{kind = "rousing-element", perkID = 6560, itemID = itemID, guaranteed = false}},
    }
end

-- Dragon Isles Spinning applies to elemental Wildercloth. The unmodified
-- cloth and Tattered Wildercloth do not have one of the elemental treasures.
local rousingByCloth = {
    [193923] = rousingPerks(190330), -- Decayed Wildercloth
    [193924] = rousingPerks(190328), -- Frostbitten Wildercloth
    [193925] = rousingPerks(190320), -- Singed Wildercloth
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value = pcall(method, ...)
    if ok and safe(value) then return value end
end

local function localRecipeInfo(recipeID, nonSalvage)
    local api, catalog = C_TradeSkillUI, FC.Catalog
    if (catalog and catalog.IsForeignSession and call(catalog, "IsForeignSession") ~= false)
        or (api and api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false)
        or (api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true)
        or (Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true) then return end
    local info = call(api, "GetRecipeInfo", recipeID)
    local expectsSalvage = nonSalvage ~= true
    if type(info) ~= "table" or (canaccesstable and not canaccesstable(info))
        or not safe(info.recipeID) or info.recipeID ~= recipeID or not safe(info.learned) or info.learned ~= true
        or not safe(info.isSalvageRecipe) or (info.isSalvageRecipe == true) ~= expectsSalvage
        or not safe(info.isRecraft) or info.isRecraft then return end
    return info
end

local function readForeverComprehension(recipeID, inputItemID)
    local recipe = comprehensionRecipes[recipeID]
    if not recipe or not recipe.inputs[inputItemID] or type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not (ok and safe(version) and version == "1.60.1" and safe(build) and tonumber(build) == 71139)
        or not localRecipeInfo(recipeID)
        or call(C_TradeSkillUI, "IsRecipeInSkillLine", recipeID, comprehensionSkillLine) ~= true then return end
    local comprehension = {inputQuantity = 1, requiredSkill = recipe.requiredSkill}
    local skill = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", comprehensionSkillLine)
    if type(skill) == "table" and (not canaccesstable or canaccesstable(skill)) and safe(skill.professionID)
        and skill.professionID == comprehensionSkillLine and positiveInteger(skill.skillLevel) then
        local modifier = skill.skillModifier
        if safe(modifier) and type(modifier) == "number" and modifier % 1 == 0
            and positiveInteger(skill.skillLevel + modifier) then
            comprehension.effectiveSkill = skill.skillLevel + modifier
            if modifier >= comprehensionScrollSkill then
                local aura = call(C_UnitAuras, "GetPlayerAuraBySpellID", comprehensionScrollSpell)
                if type(aura) == "table" and (not canaccesstable or canaccesstable(aura))
                    and safe(aura.spellId) and aura.spellId == comprehensionScrollSpell then
                    comprehension.scrollBonus = comprehensionScrollSkill
                end
            end
        end
    end
    return {recipeID = recipeID, inputItemID = inputItemID, comprehension = comprehension}
end

local function knownStarfishLureBuild()
    if type(GetBuildInfo) ~= "function" then return false end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or not safe(build) then return false end
    local knownBuild = starfishLureBuilds[version]
    return knownBuild ~= nil and tonumber(build) == knownBuild
end

local function specConfig(skillLineID)
    local specs, states = C_ProfSpecs, Enum and Enum.ProfessionsSpecPerkState
    if not specs or type(specs.GetStateForPerk) ~= "function" or not states or states.Earned == nil then return end
    local config = call(specs, "GetConfigIDForSkillLine", skillLineID)
    if positiveInteger(config) then return config end
end

-- The native reader supplies the selection from the current personal salvage form.
function Salvage.ReadContext(recipeID, skillLineID, nonSalvage)
    if FC.target ~= "retail" or (FC.disabled and not FC.enchantingTarget) or not positiveInteger(recipeID)
        or not localRecipeInfo(recipeID, nonSalvage) then return end
    return specConfig(skillLineID)
end

local function equippedBag(itemID)
    local bags = Enum and Enum.BagIndex
    if not bags or not positiveInteger(bags.Bag_1) or not positiveInteger(bags.Bag_4) then return end
    for bag = bags.Bag_1, bags.Bag_4 do
        local inventorySlot = call(C_Container, "ContainerIDToInventoryID", bag)
        if positiveInteger(inventorySlot) and call(_G, "GetInventoryItemID", "player", inventorySlot) == itemID then
            return true
        end
    end
end

function Salvage.UsesProfessionBag(recipeID)
    local engineering = FC.CraftOutputEngineering
    return positiveInteger(recipeID) and (bagYield[recipeID] ~= nil
        or engineering and engineering.UsesProfessionBag and engineering.UsesProfessionBag(recipeID))
end

function Salvage.HasActiveProfessionBag(recipeID, bag, skillLineID, professionID)
    if FC.target ~= "retail" or (FC.disabled and not FC.enchantingTarget)
        or not positiveInteger(recipeID) or not equippedBag(bag) or not localRecipeInfo(recipeID) then return end
    local output = FC.CraftOutput
    if output and output.ReadChildProfessionRank
        and output.ReadChildProfessionRank(recipeID, skillLineID, professionID) then return true end
end

function Salvage.AppendEarned(effects, config, rules)
    local earned = Enum.ProfessionsSpecPerkState.Earned
    for _, effect in ipairs(rules) do
        if call(C_ProfSpecs, "GetStateForPerk", effect.perkID, config) == earned then
            effects[#effects + 1] = {
                kind = effect.kind, perkID = effect.perkID, itemID = effect.itemID, guaranteed = effect.guaranteed,
            }
        end
    end
end

function Salvage.Read(recipeID, inputItemID)
    if (FC.disabled and not FC.enchantingTarget) or not positiveInteger(recipeID) or not positiveInteger(inputItemID) then return end
    if FC.target == "forever" then return readForeverComprehension(recipeID, inputItemID) end
    if FC.target ~= "retail" then return end
    local effects = {}
    if recipeID == recyclingRecipeID then
        local config = recyclable[inputItemID] and Salvage.ReadContext(recipeID, 2910)
        if not config then return end
        Salvage.AppendEarned(effects, config, recyclingEffects)
    elseif recipeID == prospectingRecipeID then
        local diamond = diamondEffects[inputItemID]
        local config = diamond and Salvage.ReadContext(recipeID, 2914)
        if not config then return end
        Salvage.AppendEarned(effects, config, prospectingEffects)
        Salvage.AppendEarned(effects, config, diamond)
    elseif recipeID == dragonProspectingRecipeID then
        local prismatic = inputItemID == prismaticOre
        local config = (prismatic or dragonProspectingOres[inputItemID]) and Salvage.ReadContext(recipeID, 2829)
        if not config then return end
        Salvage.AppendEarned(effects, config, dragonGemEffects)
        Salvage.AppendEarned(effects, config, prismatic and prismaticOreEffects or dragonOreEffects)
    elseif recipeID == reclaimRecipeID then
        local reclaim = reclaimInputEffects[inputItemID]
        local config = reclaim and Salvage.ReadContext(recipeID, 2823)
        if not config then return end
        Salvage.AppendEarned(effects, config, reclaim)
    elseif alchemyRecovery[recipeID] then
        local rule = alchemyRecovery[recipeID]
        if not (rule.inputs[inputItemID] and localRecipeInfo(recipeID)) then return end
        return {recipeID = recipeID, inputItemID = inputItemID,
            conversion = {inputQuantity = rule.inputQuantity, outputItemIDs = {rule.itemID},
                reagent = {itemID = rule.reagentID, quantity = rule.reagentQuantity}}}
    elseif recipeID == starfishLureRecipeID then
        if not (starfish[inputItemID] and knownStarfishLureBuild() and localRecipeInfo(recipeID)
            and call(C_TradeSkillUI, "IsRecipeInSkillLine", recipeID, midnightFishing) == true) then return end
        -- SpellEffect consumes five starfish. ItemSalvageLoot 254 identifies
        -- three separate treasures without publishing their yield counts.
        return {recipeID = recipeID, inputItemID = inputItemID,
            conversion = {inputQuantity = 5, outputItemIDs = {starfishLureItemID}, starfishRarity = true}}
    elseif refinements[recipeID] or hearty[recipeID] then
        local rule = refinements[recipeID] or hearty[recipeID]
        local outputItemID = rule[inputItemID]
        if not (outputItemID and localRecipeInfo(recipeID)) then return end
        return {recipeID = recipeID, inputItemID = inputItemID,
            conversion = {inputQuantity = rule.inputQuantity or 5, minimum = 1,
                outputItemIDs = {outputItemID}, qualityCap = rule.grade}}
    elseif gemCrushing[recipeID] or bagYield[recipeID] then
        local crushing, bag = gemCrushing[recipeID], bagYield[recipeID]
        local rule = crushing or bag
        if not (rule.inputs[inputItemID] and localRecipeInfo(recipeID)) then return end
        if bag and Salvage.HasActiveProfessionBag(recipeID, bag.bag, bag.skill, bag.profession) then
            effects[1] = {kind = "profession-bag-maximum", itemID = bag.bag}
        end
        if crushing then
            return {recipeID = recipeID, inputItemID = inputItemID, effects = effects, conversion = {
                inputQuantity = 3, outputItemIDs = crushing.itemID and {crushing.itemID} or nil,
                outputFamilyItemID = crushing.outputFamilyItemID,
                reagent = crushing.reagentFamilyItemID and {
                    familyItemID = crushing.reagentFamilyItemID, quantity = crushing.reagentQuantity,
                } or nil,
            }}
        end
    elseif recipeID == algariProspectingRecipeID then
        local dust = algariOreDust[inputItemID]
        if not ((dust or algariOtherMaterials[inputItemID]) and localRecipeInfo(recipeID)) then return end
        local config = specConfig(2879)
        if not (dust or config) then return end
        if dust then effects[1] = {kind = algariOreByproduct} end
        if config then
            Salvage.AppendEarned(effects, config, algariProspectingEffects)
            local materialEffects = algariMaterialEffects[inputItemID]
            if materialEffects then Salvage.AppendEarned(effects, config, materialEffects) end
            if dust then
                Salvage.AppendEarned(effects, config, {
                    {kind = "prospecting-dust", perkID = 11220, itemID = dust, guaranteed = false},
                })
            end
        end
    elseif recipeID == unravelRecipeID then
        local rousing = rousingByCloth[inputItemID]
        local config = rousing and Salvage.ReadContext(recipeID, 2831)
        if not config then return end
        Salvage.AppendEarned(effects, config, rousing.guaranteed)
        if #effects == 0 then Salvage.AppendEarned(effects, config, rousing.chance) end
    else
        local cooking = FC.CraftOutputCooking
        local prepared = cooking and cooking.GetSalvagePreparation and cooking.GetSalvagePreparation(recipeID, inputItemID)
        if prepared then
            if not localRecipeInfo(recipeID) then return end
            local skill, output = prepared.conversion.cookingSkill, FC.CraftOutput
            if output and output.ReadChildProfessionRank then
                skill.rank, skill.maxRank = output.ReadChildProfessionRank(recipeID, skill.skillLineID, 185)
            end
            return prepared
        end
        local disenchant = FC.CraftOutputDisenchant
        local shatter = disenchant and disenchant.ReadShatter and disenchant.ReadShatter(recipeID, inputItemID)
        if shatter then
            if localRecipeInfo(recipeID) then return shatter end
            return
        end
        local inscription = FC.CraftOutputInscription
        local milling = inscription and inscription.ReadSelectedMilling and inscription.ReadSelectedMilling(recipeID, inputItemID)
        if milling then
            if localRecipeInfo(recipeID) then return milling end
            return
        end
        local card = inscription and inscription.ReadTargetedCard and inscription.ReadTargetedCard(recipeID, inputItemID)
        local extraction = not card and inscription and inscription.ReadCardExtraction
            and inscription.ReadCardExtraction(recipeID, inputItemID)
        if card or extraction then
            if localRecipeInfo(recipeID) then return card or extraction end
            return
        end
        local experimentation = FC.CraftOutputExperimentation
        local experiment = experimentation and experimentation.Read(recipeID, inputItemID)
        if experiment then return experiment end
        local engineering = FC.CraftOutputEngineering
        local scrap = engineering and engineering.GetScrapOperation and engineering.GetScrapOperation(recipeID, inputItemID)
        if scrap then
            if localRecipeInfo(recipeID) then return scrap end
            return
        end
        local targeted = engineering and engineering.ReadTargeted(recipeID, inputItemID)
        if targeted then return targeted end
        local thaumaturgy = FC.CraftOutputThaumaturgy
        if thaumaturgy then return thaumaturgy.Read(recipeID, inputItemID) end
        return
    end
    return {recipeID = recipeID, inputItemID = inputItemID, effects = effects}
end
