local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local CraftOutput = {}
FC.CraftOutput = CraftOutput

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function units(value)
    return safe(value) and type(value) == "number" and value >= 1 and value < math.huge
        and value % 1 == 0 and value or nil
end

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value = pcall(method, ...)
    if ok and safe(value) then return value end
end

function CraftOutput.ReadChildProfessionRank(recipeID, childID, parentID)
    local api = C_TradeSkillUI
    local function read(method, id)
        local info = call(api, method, id)
        if type(info) == "table" and (not canaccesstable or canaccesstable(info)) then return info end
    end
    local info = read("GetProfessionInfoByRecipeID", recipeID)
    if info then
        local child, parent = info.professionID, info.parentProfessionID
        if not (safe(child) and safe(parent)) then return end
        local parentOnly = child == parentID and (parent == nil or parent == 0 or parent == parentID)
            or parent == parentID and (child == nil or child == 0)
        if parentOnly then info = nil end
    end
    info = info or read("GetProfessionInfoBySkillLineID", childID)
    if not info or units(info.professionID) ~= childID or units(info.parentProfessionID) ~= parentID then return end
    local rank, maximum = units(info.skillLevel), units(info.maxSkillLevel)
    if rank and maximum and rank <= maximum then return rank, maximum end
end

function CraftOutput.CraftResultCounts(data)
    if not safe(data) or type(data) ~= "table" or (canaccesstable and not canaccesstable(data)) then return end
    local base = units(data.quantity)
    local extra = data.multicraft
    if not base or not safe(extra) then return end
    if extra == nil then return base, base end
    if extra ~= 0 and not units(extra) then return end
    local total = units(base + extra)
    if total then return total, base, extra end
end

function CraftOutput.GetSkillOutput(recipeID, itemID)
    local cooking = FC.CraftOutputCooking
    local legacy = FC.CraftOutputLegacy
    return cooking and cooking.Read(recipeID, itemID)
        or legacy and legacy.ReadDraenorSkill and legacy.ReadDraenorSkill(recipeID, itemID)
end

local function hasVariableSupply(routes)
    for _, work in ipairs(routes or {}) do
        if work.kind == "craft" then
            local minimum, maximum = units(work.outputMin), units(work.outputMax)
            if work.unboundedBonus == true or work.skillScaled == true
                or minimum and maximum and maximum > minimum or hasVariableSupply(work.dependencies) then return true end
        end
    end
end

function CraftOutput.HasVariableYield(recipe, plan)
    if type(recipe) == "table" and (not recipe.outputKind or recipe.outputKind == "item") then
        local minimum, maximum = units(recipe.yield), units(recipe.yieldMax)
        local profile = type(recipe.outputProfile) == "table" and recipe.outputProfile
        if recipe.variableYield == true or (minimum and maximum and maximum > minimum)
            or (profile and (profile.bonusPossible == true or profile.skillOutput ~= nil)) then return true end
    end
    for _, task in ipairs(plan and plan.tasks or {}) do
        if CraftOutput.HasVariableYield(task) then return true end
    end
    for _, supply in pairs(plan and plan.networkSupply or {}) do
        if hasVariableSupply(supply.routes) then return true end
    end
    return false
end

function CraftOutput.ProfessionID(recipe)
    local skillLine = units(recipe.professionSkillLineID)
    if skillLine then return skillLine end
    local id = units(recipe.professionId)
    local clients = FC.Clients
    if recipe.legacy and clients and clients.ProfessionSkillLineID then
        return clients.ProfessionSkillLineID(id, recipe.professionName) or id
    end
    return id
end

function CraftOutput.KnowsSpell(spellID)
    local known = call(C_SpellBook, "IsSpellKnown", spellID)
    if known == true then return true end
    local playerSpell = call(_G, "IsPlayerSpell", spellID)
    if playerSpell == true then return true end
    local legacyKnown = call(_G, "IsSpellKnown", spellID)
    if legacyKnown == true then return true end
    if known == false or playerSpell == false or legacyKnown == false then return false end
end

local TRANSMUTATION_MASTER = 28672
local variableRecipes = {
    [78866] = {kind = "location", professionID = 171, items = {52325, 52326, 52327, 52328}},
    [169092] = {kind = "skill", professionID = 333, skillLineID = 2488, items = {113588, 115504},
        sideItems = {113264, 113261}},
}
local variableProviders = {
    [171] = {"CraftOutputThaumaturgy", "GetVariableTransmutation"},
    [197] = {"CraftOutputRanks", "GetDragonIslesConversion"},
    [202] = {"CraftOutputEngineering", "Get"},
    [333] = {"CraftOutputLegacy", "ReadAbyssalShatter"},
    [755] = {"CraftOutputGems", "Get"},
    [773] = {"CraftOutputLegacy", "ReadInscriptionResearch"},
}
local variableProviderParents = {
    [2479] = 171, [2483] = 171, [2492] = 333, [2823] = 171, [2831] = 197, [2875] = 202, [2941] = 202,
}
local elementByMap = {
    [198] = 52325, -- Mount Hyjal
    [203] = 52326, [201] = 52326, [204] = 52326, [205] = 52326, -- Vashj'ir and its outdoor subzones
    [207] = 52327, -- Deepholm
    [249] = 52328, -- Original Uldum
}

function CraftOutput.NormalizeVariableCastContext(recipeID, context)
    if recipeID ~= 78866 or not safe(context) or type(context) ~= "table"
        or (canaccesstable and not canaccesstable(context)) then return end
    local mapID, mastery = units(context.mapID), context.masteryActive
    if not safe(mastery) or type(mastery) ~= "boolean" then mastery = nil end
    if mapID or mastery ~= nil then return {mapID = mapID, masteryActive = mastery} end
end

function CraftOutput.ReadVariableCastContext(recipeID)
    if recipeID ~= 78866 then return end
    return CraftOutput.NormalizeVariableCastContext(recipeID, {
        mapID = call(C_Map, "GetBestMapForUnit", "player"),
        masteryActive = CraftOutput.KnowsSpell(TRANSMUTATION_MASTER),
    })
end

local function inscriptionRule(recipeID, professionID)
    local provider = FC.CraftOutputInscription
    if not provider then return end
    return provider.Get and provider.Get(recipeID, professionID)
        or provider.GetMassMilling and provider.GetMassMilling(recipeID, professionID)
end

local function alchemyRule(recipeID, professionID)
    local experiments, legacy, ranks = FC.CraftOutputExperimentation, FC.CraftOutputLegacy, FC.CraftOutputRanks
    return experiments and experiments.Get and experiments.Get(recipeID, professionID)
        or legacy and legacy.ReadAlchemyResearch and legacy.ReadAlchemyResearch(recipeID, professionID)
        or ranks and ranks.GetWildTransmutation and ranks.GetWildTransmutation(recipeID, professionID)
        or ranks and ranks.GetDragonIslesConversion and ranks.GetDragonIslesConversion(recipeID, professionID)
end

local rareGearProfessions = {164, 165, 197, 755}

local function rareGearRule(recipeID, professionID)
    local legacy = FC.CraftOutputLegacy
    local read = legacy and legacy.ReadRareGear
    if not recipeID or not read then return end
    if professionID then return read(recipeID, professionID) end
    for _, profession in ipairs(rareGearProfessions) do
        local rule = read(recipeID, profession)
        if rule then return rule end
    end
end

local function variableRecipe(recipe, professionID)
    local descriptor = type(recipe) == "table" and recipe
    if descriptor then
        local spellID = units(descriptor.legacySpellID)
        if descriptor.legacy then
            recipe = spellID or (descriptor.outputKind == "special" and units(descriptor.variableOutputRecipeID))
        else
            recipe = spellID or units(descriptor.recipeID) or units(descriptor.id)
        end
    end
    local id = units(recipe)
    local rule = variableRecipes[id]
    local profession = descriptor and CraftOutput.ProfessionID(descriptor) or units(professionID)
    if rule then
        if profession == rule.professionID then return id, rule end
        return
    end
    local alchemy = (variableProviderParents[profession] or profession) == 171 and alchemyRule(id, profession)
    if alchemy then return id, alchemy end
    local inscription = inscriptionRule(id, profession)
    if inscription then return id, inscription end
    local legacy = FC.CraftOutputLegacy
    local diamond = legacy and legacy.ReadPrismaticDiamond and legacy.ReadPrismaticDiamond(id, profession)
    if diamond then return id, diamond end
    local rareGear = profession and rareGearRule(id, profession)
    if rareGear then return id, rareGear end
    local entry = variableProviders[variableProviderParents[profession] or profession]
        or descriptor and variableProviders[units(descriptor.professionId)]
        or variableProviders[755] -- The gem rules also validate exact child skill lines.
    local provider = entry and FC[entry[1]]
    local read = provider and provider[entry[2]]
    local result = id and read and read(id, profession)
    if not result and id and provider and provider == FC.CraftOutputGems and provider.GetMassProspecting then
        result = provider.GetMassProspecting(id, profession)
    end
    if not id and descriptor and descriptor.legacy and provider and provider == FC.CraftOutputGems and provider.GetByNormalItem then
        result = provider.GetByNormalItem(descriptor.outputItemID, profession)
    end
    if not id and descriptor and descriptor.legacy and provider and provider == FC.CraftOutputEngineering and provider.GetLegacyReload then
        result = provider.GetLegacyReload(descriptor, profession)
    end
    if result then return result.recipeID, result end
end

function CraftOutput.IsLocationRecipe(recipe, professionID)
    local _, rule = variableRecipe(recipe, professionID)
    return rule ~= nil and rule.kind == "location"
end

function CraftOutput.VariableRecipeID(recipe, professionID)
    local id = variableRecipe(recipe, professionID)
    return id
end

function CraftOutput.IsVariableRecipe(recipe, professionID)
    return CraftOutput.VariableRecipeID(recipe, professionID) ~= nil
end

function CraftOutput.GetGuaranteedVariableRecipeOutput(recipe, context)
    local actor = FC.state and FC.state.characterKey
    if not (type(actor) == "string" and actor ~= "" and type(recipe) == "table" and recipe.learned == true
        and recipe.outputKind == "item" and (not recipe.characterKey or recipe.characterKey == actor))
        or context and (context.foreign or context.orderID)
        or recipe.build and tostring(recipe.build) ~= tostring(FC.state.build) then return end

    local recipeID = recipe.legacy and units(recipe.legacySpellID) or not recipe.legacy and units(recipe.recipeID)
    local gems = FC.CraftOutputGems
    if not (recipeID and gems and gems.Read) then return end
    local normal = gems.Read(recipeID, CraftOutput.ProfessionID(recipe))
    if not (normal and normal.masteryActive == false and recipe.outputItemID == normal.normalItemID
        and units(recipe.baseOutputMin or recipe.yieldMin or recipe.yield) == 1
        and units(recipe.baseOutputMax or recipe.yieldMax) == 1) then return end
    return {source = "gem-perfection", recipeID = recipeID, itemID = normal.normalItemID,
        baseOutputMin = 1, baseOutputMax = 1, outputMin = 1, outputMax = 1,
        masterySpellID = normal.masterySpellID, masteryActive = false, bonusKnown = true}
end

function CraftOutput.IsVariableRecipeID(recipeID)
    local id = units(recipeID)
    if variableRecipes[id] or rareGearRule(id) then return true end
    for profession in pairs(variableProviders) do
        if variableRecipe(id, profession) then return true end
    end
    return false
end

local function gemCut(recipeID)
    local _, rule = variableRecipe(recipeID, 755)
    if rule and rule.kind == "gem-cut" then return rule end
end

local function knownVariableRule(recipeID)
    local inscription = inscriptionRule(recipeID, 773)
    if inscription and inscription.knownItemIDs then return inscription end
    local _, enchantment = variableRecipe(recipeID, 333)
    if enchantment and enchantment.knownItemIDs then return enchantment end
    return rareGearRule(recipeID)
end

function CraftOutput.CanRecordVariableOutput(recipeID)
    local id = units(recipeID)
    if variableRecipes[id] then return true end
    return gemCut(id) ~= nil or knownVariableRule(id) ~= nil
end

local function containsItem(items, itemID)
    itemID = units(itemID)
    if items and itemID then
        for _, candidate in ipairs(items) do if candidate == itemID then return true end end
    end
    return false
end

function CraftOutput.IsVariableMainItem(recipeID, itemID)
    local id = units(recipeID)
    local rule = variableRecipes[id]
    if rule then return containsItem(rule.items, itemID) end
    local gems = gemCut(id)
    itemID = units(itemID)
    if gems then return itemID ~= nil and (itemID == gems.normalItemID or itemID == gems.perfectItemID) end
    local known = knownVariableRule(id)
    return known ~= nil and containsItem(known.knownItemIDs, itemID)
end

function CraftOutput.IsVariableOutputItem(recipeID, itemID)
    local rule = variableRecipes[units(recipeID)]
    return CraftOutput.IsVariableMainItem(recipeID, itemID) or rule ~= nil and containsItem(rule.sideItems, itemID)
end

function CraftOutput.CanRecordVariableBatch(recipeID)
    local id = units(recipeID)
    local known = knownVariableRule(id)
    return gemCut(id) ~= nil or known ~= nil and known.nominalQuantity == 1
end

function CraftOutput.ValidVariableOutputQuantity(recipeID, rows, casts)
    local id = units(recipeID)
    local known = knownVariableRule(id)
    local perCast = gemCut(id) and 1 or known and known.nominalQuantity
    if casts and perCast ~= 1 then return false end
    local expected = casts or perCast
    if not expected then return true end
    local total = 0
    for _, row in ipairs(rows) do total = total + row.quantity end
    return total == expected
end

local function copyItems(items)
    if not items then return end
    local copy = {}
    for i, id in ipairs(items) do copy[i] = id end
    return copy
end

function CraftOutput.GetVariableOutput(recipe, context)
    if type(recipe) ~= "table" or context and context.foreign then return end
    local id, rule = variableRecipe(recipe)
    if not rule then return end
    local actor = FC.state and FC.state.characterKey
    if actor and recipe.characterKey and recipe.characterKey ~= actor then return end
    local profile = {recipeID = id, kind = rule.kind, candidateItemIDs = copyItems(rule.items or rule.knownItemIDs),
        sideOutputItemIDs = copyItems(rule.sideItems)}
    if rule.kind == "transmutation" then
        local thaumaturgy = FC.CraftOutputThaumaturgy
        profile.transmutation = rule
        profile.transmutationSideOutput = thaumaturgy.ReadNonSalvageSideEffects and thaumaturgy.ReadNonSalvageSideEffects(recipe)
    elseif rule.kind == "dragon-experiment" then
        local experiments = FC.CraftOutputExperimentation
        profile.resultKind = rule.resultKind
        profile.experimentAdvanced = rule.advanced
        profile.experimentPerks = experiments.ReadDragonPerks(id)
    elseif rule.kind == "wild-transmutation" then
        profile.recipeRank, profile.bonusPossible = rule.rank, rule.bonusPossible
    elseif rule.kind == "dragon-conversion" then
        profile.conversionMode, profile.reagents = rule.mode, rule.reagents
        profile.reportedBladeItemIDs = rule.reportedBladeItemIDs
    elseif rule.kind == "engineering-invent" then
        local engineering = FC.CraftOutputEngineering
        profile.engineeringSideOutput = engineering.ReadSideEffects and engineering.ReadSideEffects(recipe)
    elseif rule.kind == "engineering-reload" then
        profile.itemID, profile.charges, profile.netStock = rule.nominalItemID, rule.charges, rule.netStock
    elseif rule.kind == "gem-cut" then
        profile.candidateItemIDs = {rule.normalItemID, rule.perfectItemID}
        profile.perfectAvailabilityUnverified = rule.perfectAvailabilityUnverified
        local gems = FC.CraftOutputGems
        local current = gems.Read and gems.Read(id, 755)
        profile.perfectionKnown = current and current.masteryActive
        if profile.perfectionKnown == false then profile.candidateItemIDs[2] = nil end
    elseif rule.kind == "mass-milling" or rule.kind == "mass-prospecting" then
        profile.inputItemID, profile.inputQuantity = rule.inputItemID, rule.inputQuantity
    elseif rule.kind == "darkmoon-card" then
        profile.sideOutputItemIDs = copyItems(rule.blankCardItemIDs)
    elseif rule.kind == "location" then
        local context = CraftOutput.ReadVariableCastContext(id)
        profile.itemID = context and elementByMap[context.mapID]
        local mastery = context and context.masteryActive
        profile.masterySpellID, profile.masteryActive, profile.bonusPossible = TRANSMUTATION_MASTER, mastery, mastery == true
    elseif rule.kind == "skill" and not recipe.legacy then
        profile.skillRank, profile.maxSkillRank = CraftOutput.ReadChildProfessionRank(id, rule.skillLineID, rule.professionID)
    end
    return profile
end

local function outputItemName(id)
    local L = FC.L
    local name = call(C_Item, "GetItemNameByID", id)
    return type(name) == "string" and name ~= "" and name or L.craftOutputItemNames[id] or L.item:format(id)
end

local function itemNames(ids)
    local names = {}
    for _, id in ipairs(ids) do names[#names + 1] = outputItemName(id) end
    return table.concat(names, ", ")
end

function CraftOutput.VariableOutputText(profile)
    if type(profile) ~= "table" then return end
    local L = FC.L
    if profile.kind == "alchemy-research" then
        return L.craftOutputAlchemyResearch, L.craftOutputAlchemyResearchCompact
    end
    if profile.kind == "research" then
        return L.craftOutputResearch .. "\n" .. L.craftOutputResearchDiscovery, L.craftOutputResearch
    end
    if profile.kind == "mass-milling" or profile.kind == "mass-prospecting" then
        local title = profile.kind == "mass-milling" and L.craftOutputMassMilling or L.craftOutputMassProspecting
        local input = L.craftOutputSalvageInputCount:format(profile.inputQuantity, outputItemName(profile.inputItemID))
        return title .. "\n" .. input, title
    end
    if profile.kind == "darkmoon-card" then
        local title = L.craftOutputDarkmoonCard
        local side = profile.sideOutputItemIDs and L.craftOutputSideItems:format(itemNames(profile.sideOutputItemIDs))
        return side and title .. "\n" .. side or title, title
    end
    if profile.kind == "tarot-card" then
        local title = L.craftOutputTarotCard
        local cards = profile.candidateItemIDs and L.craftOutputVariablePossible:format(itemNames(profile.candidateItemIDs))
        return cards and title .. "\n" .. cards or title, title
    end
    if profile.kind == "dragon-experiment" then
        local title = profile.resultKind == "potion" and L.craftOutputDragonExperimentPotion or L.craftOutputDragonExperimentPhial
        local lines = {title}
        if profile.experimentAdvanced then lines[#lines + 1] = L.craftOutputDragonExperimentAdvanced end
        local perks = profile.experimentPerks
        if perks and #perks.breakthroughBonuses > 0 then
            local bonuses = {}
            for index, bonus in ipairs(perks.breakthroughBonuses) do bonuses[index] = ("+%d%%"):format(bonus) end
            lines[#lines + 1] = L.craftOutputDragonExperimentBreakthrough:format(table.concat(bonuses, ", "))
        end
        if perks and perks.decayDiscovery then lines[#lines + 1] = L.craftOutputDragonExperimentDecay end
        return table.concat(lines, "\n"), title
    end
    if profile.kind == "wild-transmutation" then
        local title = L.craftOutputWildTransmutation
        local lines = {title, L.craftOutputWildTransmutationRank:format(profile.recipeRank)}
        if profile.bonusPossible then lines[#lines + 1] = L.craftOutputWildTransmutationExtra end
        return table.concat(lines, "\n"), title
    end
    if profile.kind == "dragon-conversion" then
        local title = L.craftOutputDragonConversions[profile.conversionMode]
        if not title then return end
        local lines = {title}
        for _, reagent in ipairs(profile.reagents or {}) do
            lines[#lines + 1] = L.craftOutputSalvageInputCount:format(reagent.quantity, outputItemName(reagent.itemID))
        end
        if profile.reportedBladeItemIDs then
            lines[#lines + 1] = L.craftOutputReportedBlades:format(itemNames(profile.reportedBladeItemIDs))
        end
        return table.concat(lines, "\n"), title
    end
    if profile.kind == "ritual-book" or profile.kind == "merchant-receipt" then
        local title = profile.kind == "ritual-book" and L.craftOutputRitualBook or L.craftOutputMerchantReceipt
        return title, title
    end
    if profile.kind == "shatter" then
        local title = L.craftOutputVariablePossible:format(itemNames(profile.candidateItemIDs))
        return title, title
    end
    if profile.kind == "prismatic-diamond" then
        return L.craftOutputPrismaticDiamond, L.craftOutputPrismaticDiamondCompact
    end
    if profile.kind == "rare-gear" then return L.craftOutputRareGear, L.craftOutputRareGear end
    if profile.kind == "engineering-invent" then
        local title = L.craftOutputEngineeringInvent
        local side = CraftOutput.SalvageBonusText(profile.engineeringSideOutput)
        return side and title .. "\n" .. side or title, title
    end
    if profile.kind == "engineering-reload" then
        local title = L.craftOutputEngineeringReload:format(outputItemName(profile.itemID), profile.charges, profile.netStock)
        return title, title
    end
    if profile.kind == "gem-cut" then
        local items = profile.candidateItemIDs
        if profile.perfectAvailabilityUnverified or profile.perfectionKnown == false then
            local primary = L.craftOutputNormalGem:format(outputItemName(items[1]))
            local status = profile.perfectAvailabilityUnverified and L.craftOutputPerfectAvailabilityUnknown
                or L.craftOutputGemPerfectionInactive
            return primary .. "\n" .. status, primary
        end
        local primary = items[2] and L.craftOutputVariablePossible:format(itemNames(items))
            or L.craftOutputPerfectGem:format(outputItemName(items[1]))
        local mastery = profile.perfectionKnown and L.craftOutputGemPerfection or L.craftOutputGemPerfectionUnknown
        return primary .. "\n" .. mastery, primary
    end
    if profile.kind == "transmutation" then
        local thaumaturgy = FC.CraftOutputThaumaturgy
        if not thaumaturgy or not thaumaturgy.VariableTransmutationText then return end
        local text, compact = thaumaturgy.VariableTransmutationText(profile.transmutation)
        local side = profile.transmutationSideOutput and CraftOutput.SalvageBonusText(profile.transmutationSideOutput)
        return text and side and text .. "\n" .. side or text, compact
    end
    if profile.kind == "skill" then
        local primary = L.craftOutputVariablePossible:format(itemNames(profile.candidateItemIDs))
        local lines = {primary, L.craftOutputCrystalFracture}
        if profile.skillRank then
            lines[#lines + 1] = L.craftOutputCrystalSkill:format(profile.skillRank, profile.maxSkillRank)
        end
        if profile.sideOutputItemIDs then
            lines[#lines + 1] = L.craftOutputSideItems:format(itemNames(profile.sideOutputItemIDs))
        end
        return table.concat(lines, "\n"), primary
    end
    if profile.kind ~= "location" then return end
    local primary
    if profile.itemID then
        primary = L.craftOutputLocationPrimary:format(outputItemName(profile.itemID))
    else
        primary = L.craftOutputLocationPossible:format(itemNames(profile.candidateItemIDs))
    end
    local lines = {primary}
    local mastery = CraftOutput.SpecializationText(profile)
    if mastery then lines[#lines + 1] = mastery end
    if profile.bonusPossible then lines[#lines + 1] = L.craftOutputLocationBonus end
    return table.concat(lines, "\n"), primary
end

-- Historical input is recipe-scoped. Each entry specifies the version on
-- which its output rule exists and the passive that is checked on this actor.
local tailoring = {
    [26751] = {itemID = 21845, spellID = 26798, first = 2}, -- Primal Mooncloth
    [31373] = {itemID = 24271, spellID = 26797, first = 2}, -- Spellcloth
    [36686] = {itemID = 24272, spellID = 26801, first = 2}, -- Shadowcloth
    [56001] = {itemID = 41594, spellID = 26798, first = 3}, -- Moonshroud
    [56002] = {itemID = 41593, spellID = 26801, first = 3}, -- Ebonweave
    [56003] = {itemID = 41595, spellID = 26797, first = 3}, -- Spellweave
}
local tailoringByItem = {}
for _, rule in pairs(tailoring) do tailoringByItem[rule.itemID] = rule end

local majorVersion
local function clientMajor()
    if majorVersion then return majorVersion end
    local version = call(_G, "GetBuildInfo")
    majorVersion = type(version) == "string" and tonumber(version:match("^(%d+)%.")) or nil
    return majorVersion
end

local function tailoringProfession(recipe)
    local skillLine, profession = units(recipe.professionSkillLineID), units(recipe.professionId)
    local clients = FC.Clients
    if recipe.legacy and clients and clients.ProfessionSkillLineID then
        profession = clients.ProfessionSkillLineID(profession, recipe.professionName) or profession
    end
    if skillLine and profession and skillLine ~= profession then return false end
    return skillLine or profession
end

local function legacyBonus(recipe, base)
    local id = units(recipe.legacySpellID) or units(recipe.recipeID) or units(recipe.id)
    local itemID = units(recipe.outputItemID)
    local rule
    if id then rule = tailoring[id]
    elseif itemID then rule = tailoringByItem[itemID] end
    if rule and (not itemID or rule.itemID == itemID) then
        local major = clientMajor()
        local profession = tailoringProfession(recipe)
        if major and major >= rule.first and major <= 3 and (profession == 197 or profession == nil and id) then
            local learned = CraftOutput.KnowsSpell(rule.spellID)
            local rawMin, rawMax = base.baseOutputMin, base.baseOutputMax
            local guaranteedMastery = learned ~= nil and itemID == rule.itemID
                and profession == 197 and (rawMin == 1 or rawMin == 2) and rawMin == rawMax
            return {source = "mastery", masterySpellID = rule.spellID, bonusKnown = learned ~= nil,
                masteryActive = learned, minimum = learned and 2 or nil, fixedBase = 1,
                guaranteedMastery = guaranteedMastery}
        end
    end
    local rules = FC.CraftOutputLegacy
    local bonus = rules and rules.Read(recipe, id, itemID, clientMajor())
    local ranks = FC.CraftOutputRanks
    return bonus or ranks and ranks.Read(recipe, id, itemID, clientMajor())
end

local function includeBonus(profile, bonus)
    if type(bonus) ~= "table" then return end
    local chance = bonus.chance
    if not safe(chance) or type(chance) ~= "number" or not (chance >= 0 and chance <= 1) then chance = nil end
    profile.source = bonus.source
    profile.masterySpellID = bonus.masterySpellID
    profile.masteryQuestID = bonus.masteryQuestID
    profile.masteryActive = bonus.masteryActive
    profile.requiredSkill = units(bonus.requiredSkill)
    profile.requiredLevel = units(bonus.requiredLevel)
    profile.bonusKnown = bonus.bonusKnown
    profile.bonusPossible = bonus.bonusPossible == true or (chance and chance > 0) or nil
    profile.bonusApplicable = bonus.applicable
    profile.adjustedLegacyCount = bonus.adjustedLegacyCount
    profile.chance = chance
    profile.extraMin = units(bonus.extraMin)
    profile.extraMax = units(bonus.extraMax)
    local baseMin, baseMax = units(bonus.baseOutputMin), units(bonus.baseOutputMax)
    if baseMin and baseMax and baseMax >= baseMin then
        profile.baseOutputMin, profile.baseOutputMax = baseMin, baseMax
        profile.outputMin, profile.outputMax = baseMin, baseMax
    end
    profile.bonusUnitsModifiers = bonus.bonusUnitsModifiers
    profile.temporaryStats = bonus.temporaryStats
    profile.temporaryStatsVerified = bonus.temporaryStatsVerified
    if type(bonus.sideOutputItemIDs) == "table" then
        profile.sideOutputItemIDs = {}
        for i, id in ipairs(bonus.sideOutputItemIDs) do profile.sideOutputItemIDs[i] = id end
    end
    local fixedBase = units(bonus.fixedBase)
    profile.fixedBase = fixedBase
    if fixedBase and profile.outputMin == profile.outputMax and profile.outputMin == fixedBase + 1 then
        -- Earlier providers can have already included the extra unit. Recover
        -- the known base so a saved recipe can be resampled after a perk change.
        profile.baseOutputMin, profile.baseOutputMax = fixedBase, fixedBase
        if bonus.masteryActive == false then profile.outputMin, profile.outputMax = fixedBase, fixedBase end
    end
    -- Some clients already include the guaranteed perk. A fixed recipe floor
    -- fills in a missing adjustment without applying it twice.
    profile.outputMin = math.max(profile.outputMin, units(bonus.minimum) or 0)
    profile.outputMax = math.max(profile.outputMax, profile.outputMin, units(bonus.maximumFloor) or 0)
    local possible = units(bonus.possibleOutputMax)
        or (profile.extraMax and profile.outputMax + profile.extraMax)
    if possible then profile.possibleOutputMax = math.max(profile.outputMax, possible)
    elseif not profile.bonusPossible and profile.bonusKnown ~= false then profile.possibleOutputMax = profile.outputMax end
end

function CraftOutput.ReadVerifiedStockYield(recipe)
    if type(recipe) ~= "table" or (recipe.outputKind and recipe.outputKind ~= "item")
        or CraftOutput.IsVariableRecipe(recipe) then return end
    local ranks = FC.CraftOutputRanks
    if ranks and ranks.ReadTransmutationContainerYield then
        local minimum, maximum = ranks.ReadTransmutationContainerYield(recipe)
        if minimum then return minimum, maximum end
    end
    local inscription = FC.CraftOutputInscription
    if inscription and inscription.ReadScrollOfWisdomYield then
        local minimum, maximum = inscription.ReadScrollOfWisdomYield(recipe)
        if minimum then return minimum, maximum end
    end
    local engineering = FC.CraftOutputEngineering
    if engineering and engineering.ReadLegacyDeviceYield then
        local minimum, maximum = engineering.ReadLegacyDeviceYield(recipe)
        if minimum then return minimum, maximum end
    end
    local legacy = FC.CraftOutputLegacy
    local read = legacy and legacy.ReadVerifiedStockBase
    if not read then return end
    local id
    if recipe.legacy then id = units(recipe.legacySpellID)
    else id = units(recipe.recipeID) or units(recipe.id) end
    local itemID = units(recipe.outputItemID)
    if id and itemID then return read(recipe, id, itemID, clientMajor()) end
end

function CraftOutput.ReadMissingStockYield(recipe, rawMin, rawMax)
    if not safe(rawMin) or not safe(rawMax) or (rawMin ~= nil and rawMax ~= nil) then return end
    local minimum, maximum = CraftOutput.ReadVerifiedStockYield(recipe)
    if not minimum or not maximum then return end
    if (rawMin == nil or units(rawMin) == minimum) and (rawMax == nil or units(rawMax) == maximum) then
        return minimum, maximum
    end
end

local function baseProfile(recipe, foreign)
    if type(recipe) ~= "table" or (recipe.outputKind and recipe.outputKind ~= "item")
        or CraftOutput.IsVariableRecipe(recipe) then return end
    local rawMin, rawMax = recipe.baseOutputMin or recipe.yieldMin or recipe.yield, recipe.baseOutputMax or recipe.yieldMax
    local minimum, maximum = units(rawMin), units(rawMax)
    if not foreign then
        local knownMin, knownMax = CraftOutput.ReadMissingStockYield(recipe, rawMin, rawMax)
        if knownMin then minimum, maximum = knownMin, knownMax end
    end
    maximum = maximum or minimum
    if not minimum or maximum < minimum then return end
    return {baseOutputMin = minimum, baseOutputMax = maximum, outputMin = minimum,
        outputMax = maximum, possibleOutputMax = maximum}
end

function CraftOutput.GetGuaranteedMasteryOutput(recipe)
    local profile = baseProfile(recipe)
    if not profile then return end
    local bonus = legacyBonus(recipe, profile)
    if not (bonus and bonus.guaranteedMastery and bonus.bonusKnown == true
        and type(bonus.masteryActive) == "boolean" and (bonus.masterySpellID or bonus.masteryQuestID)) then return end
    profile.possibleOutputMax = nil
    includeBonus(profile, bonus)
    return profile
end

function CraftOutput.Resolve(recipe, options)
    local profile = baseProfile(recipe, options and options.foreign)
    if not profile then return CraftOutput.GetGuaranteedVariableRecipeOutput(recipe, options) end
    if recipe.outputProfile and not options then return recipe.outputProfile end
    if options and options.foreign then return profile end
    local bonus = legacyBonus(recipe, profile)
    local modern = FC.CraftOutputModern
    if not bonus and modern and not recipe.legacy and not (options and options.skipModern) then
        bonus = modern.Read(recipe, options)
    end
    if bonus then
        profile.possibleOutputMax = nil
        includeBonus(profile, bonus)
    end
    if modern and modern.ReadDailySideOutput and not recipe.legacy
        and not (options and (options.skipModern or options.orderID)) then
        profile.dailySideOutput = modern.ReadDailySideOutput(recipe)
    end
    if modern and modern.ReadRefiningSideOutput and not recipe.legacy and not (options and options.orderID) then
        profile.refiningSideOutput = modern.ReadRefiningSideOutput(recipe)
    end
    local thaumaturgy = FC.CraftOutputThaumaturgy
    if thaumaturgy and thaumaturgy.ReadNonSalvageSideEffects and not recipe.legacy and not (options and options.orderID) then
        profile.transmutationSideOutput = thaumaturgy.ReadNonSalvageSideEffects(recipe)
    end
    local engineering = FC.CraftOutputEngineering
    if engineering and engineering.ReadSideEffects and not recipe.legacy and not (options and options.orderID) then
        profile.engineeringSideOutput = engineering.ReadSideEffects(recipe)
    end
    if engineering and engineering.GetAmmunitionMachineOutput and not (options and options.orderID) then
        profile.ammunitionMachine = engineering.GetAmmunitionMachineOutput(recipe)
    end
    if engineering and engineering.GetInjectorKitUse and not (options and options.orderID) then
        profile.injectorKitUse = engineering.GetInjectorKitUse(recipe)
    end
    if engineering and engineering.GetReusableDeviceUse and not (options and options.orderID) then
        profile.reusableDeviceUse = engineering.GetReusableDeviceUse(recipe)
    end
    local gems = FC.CraftOutputGems
    if gems and gems.ReadGemcuttingSideOutput and not (options and options.orderID) then
        profile.gemcuttingSideOutput = gems.ReadGemcuttingSideOutput(recipe)
    end
    if gems and gems.GetGemHoardOpening and not (options and options.orderID) then
        profile.gemHoardOpening = gems.GetGemHoardOpening(recipe)
    end
    if not (options and options.orderID) then
        local skill = CraftOutput.GetSkillOutput(recipe.legacySpellID or recipe.recipeID or recipe.id, recipe.outputItemID)
        if skill and skill.kind == "draenorMaterial" then profile.materialSkill = skill
        else profile.skillOutput = skill end
        if profile.skillOutput then profile.possibleOutputMax = nil end
        local ranks = FC.CraftOutputRanks
        if ranks and ranks.SmithingHammerRecipe then profile.smithingHammerRecipeID = ranks.SmithingHammerRecipe(recipe) end
        if ranks and ranks.GetTransmutationOpening then profile.transmutationOpening = ranks.GetTransmutationOpening(recipe) end
        local legacy = FC.CraftOutputLegacy
        if legacy and legacy.GetJewelcraftingResearch then
            profile.jewelcraftingResearch = legacy.GetJewelcraftingResearch(recipe)
        end
        if legacy and legacy.GetJewelcraftingContainerOpening then
            profile.jewelcraftingContainerOpening = legacy.GetJewelcraftingContainerOpening(recipe)
        end
        local inscription = FC.CraftOutputInscription
        if inscription and inscription.GetScrollOfWisdomResearch then
            profile.inscriptionResearch = inscription.GetScrollOfWisdomResearch(recipe)
        end
        if legacy and legacy.GetPandariaMaterialResearch then
            profile.pandariaMaterialResearch = legacy.GetPandariaMaterialResearch(recipe)
        end
        if legacy and legacy.GetAnniversaryCauldronOutput then
            profile.anniversaryCauldron = legacy.GetAnniversaryCauldronOutput(recipe)
        end
        if legacy and legacy.GetSharedFeast then profile.sharedFeast = legacy.GetSharedFeast(recipe) end
        if legacy and legacy.GetDiscoveryCraftedItem then
            profile.discoveryCraftedItem = legacy.GetDiscoveryCraftedItem(recipe)
        end
        if legacy and legacy.GetSpellclothEncounter then profile.spellclothEncounter = legacy.GetSpellclothEncounter(recipe) end
        if legacy and legacy.GetWrathEpicGemQuestOutput then
            profile.wrathEpicGemQuest = legacy.GetWrathEpicGemQuestOutput(recipe)
        end
    end
    return profile
end

function CraftOutput.BeforeBonusMaximum(profile, minimum)
    if type(profile) ~= "table" or profile.skillOutput or profile.possibleOutputMax
        or not (profile.bonusPossible == true or profile.bonusKnown == false) then return end
    local low, high = units(profile.outputMin), units(profile.outputMax)
    if low and low == minimum and high and high > low then return high end
end

function CraftOutput.RecipeRangeText(recipe, profile)
    if type(recipe) ~= "table" or recipe.outputKind and recipe.outputKind ~= "item" then return end
    profile = profile or recipe.outputProfile
    if type(profile) ~= "table" then profile = nil end
    local minimum = profile and units(profile.outputMin) or units(recipe.yield)
    local maximum = profile and (units(profile.possibleOutputMax) or units(profile.outputMax)) or units(recipe.yieldMax)
    if minimum and maximum and maximum > minimum then
        local L = FC.L
        local label = CraftOutput.BeforeBonusMaximum(profile, minimum) and L.recipeOutputBeforeBonus or L.recipeOutputRange
        return label:format(L.recipeYieldRange:format(minimum, maximum))
    end
end

function CraftOutput.DailySideOutputText(profile, personal)
    local daily = profile and profile.dailySideOutput
    if daily ~= "potion" and daily ~= "flask" then return end
    local catalog = FC.Catalog
    if personal and catalog and catalog.GetDailySideOutput then
        local itemID, quantity = catalog.GetDailySideOutput(daily)
        if itemID then return FC.L.craftOutputDailyObserved:format(quantity, outputItemName(itemID)) end
    end
    return daily == "potion" and FC.L.craftOutputDailyPotion or FC.L.craftOutputDailyFlask
end

function CraftOutput.BonusText(profile, personal)
    if type(profile) ~= "table" then return end
    local L = FC.L
    if profile.source == "silas" then return L.craftOutputBonusSilas end
    if profile.source == "season-observed" then return L.craftOutputSeasonObserved end
    if profile.requiredSkill and profile.bonusKnown == true then
        if profile.requiredLevel then
            local label = profile.bonusPossible and L.craftOutputLevelBonusActive or L.craftOutputLevelBonusInactive
            return label:format(profile.requiredSkill, profile.requiredLevel)
        end
        local label = profile.bonusPossible and L.craftOutputSkillBonusActive or L.craftOutputSkillBonusInactive
        return label:format(profile.requiredSkill)
    end
    local lines = {}
    if profile.chance and (profile.bonusPossible or profile.bonusApplicable) then
        local label = profile.observedOperation and L.craftOutputBonusObservedChance or L.craftOutputBonusChance
        lines[1] = label:format(profile.chance * 100)
    elseif profile.bonusPossible and not profile.materialSkill then
        lines[1] = L.craftOutputBonusPossible
    elseif profile.bonusKnown == false then
        lines[1] = L.craftOutputBonusUnknown
    end
    local temporary = personal and profile.temporaryStats
    if type(temporary) == "table" and not temporary.unverifiedRecipeEffect then
        local name = call(C_Spell, "GetSpellName", temporary.spellID)
        if type(name) ~= "string" or name == "" then name = L.craftOutputTemporaryBuffNames[temporary.spellID] end
        if name then
            lines[#lines + 1] = temporary.stacks and L.craftOutputTemporaryBuffStacks:format(name, temporary.stacks)
                or L.craftOutputTemporaryBuffActive:format(name)
        end
    end
    for _, modifier in ipairs(type(profile.bonusUnitsModifiers) == "table" and profile.bonusUnitsModifiers or {}) do
        local factor = type(modifier) == "table" and modifier.factor
        if type(factor) == "number" and factor > 0 and factor < math.huge then
            local itemID = units(modifier.itemID)
            local label = itemID and (call(C_Item, "GetItemNameByID", itemID) or L.item:format(itemID))
                or L.craftOutputBonusUnitsPerk
            local text = L.craftOutputBonusUnits:format(label, ("%g"):format(factor * 100))
            lines[#lines + 1] = profile.observedOperation and L.craftOutputBonusUnitsObserved:format(text) or text
        end
    end
    lines[#lines + 1] = CraftOutput.DailySideOutputText(profile, personal)
    local refining = L.craftOutputRefiningSide
    if refining and refining[profile.refiningSideOutput] then
        lines[#lines + 1] = refining[profile.refiningSideOutput]
    end
    local sideOutput = profile.transmutationSideOutput or profile.engineeringSideOutput or profile.gemcuttingSideOutput
    lines[#lines + 1] = CraftOutput.SalvageBonusText(sideOutput)
    local opening = profile.gemHoardOpening
    if opening then
        lines[#lines + 1] = opening.gemItemID and L.craftOutputGemHoardOpening:format(outputItemName(opening.gemItemID))
            or L.craftOutputGemHoardDragonHeart
        local gems = FC.CraftOutputGems
        local perks = personal and gems and gems.ReadGemHoardOpeningPerks and gems.ReadGemHoardOpeningPerks(opening.recipeID)
        if perks then lines[#lines + 1] = L.craftOutputGemHoardPerks[perks[2] and "both" or perks[1].perkID] end
    end
    local transmutation = profile.transmutationOpening
    if transmutation then
        if transmutation.maturationDays then
            lines[#lines + 1] = L.craftOutputPetSacOpening:format(transmutation.maturationDays)
        else
            local contents = transmutation.items and itemNames(transmutation.items)
                or L.craftOutputTransmutationContents[transmutation.kind]
            if contents then lines[#lines + 1] = L.craftOutputTransmutationOpening:format(contents) end
        end
        if transmutation.sideItemID then
            lines[#lines + 1] = L.craftOutputTransmutationOpeningBonus:format(outputItemName(transmutation.sideItemID))
        end
    end
    if profile.jewelcraftingResearch then
        lines[#lines + 1] = L.craftOutputJewelResearchDiscovery
        lines[#lines + 1] = L.craftOutputJewelResearchOpening
    end
    local gemContainer = profile.jewelcraftingContainerOpening
    if gemContainer then
        lines[#lines + 1] = L.craftOutputJewelContainerOpening
        if gemContainer.mayContainDesigns then lines[#lines + 1] = L.craftOutputJewelContainerDesigns end
    end
    local machine = profile.ammunitionMachine
    if machine then
        lines[#lines + 1] = L.craftOutputAmmunitionMachine:format(machine.charges, machine.unitsPerUse,
            outputItemName(machine.ammunitionItemID))
    end
    local injector = profile.injectorKitUse
    if injector then
        lines[#lines + 1] = L.craftOutputEngineeringInjectorKit:format(injector.potionQuantity,
            outputItemName(injector.potionItemID), injector.injectorQuantity, outputItemName(injector.injectorItemID))
    end
    local device = profile.reusableDeviceUse
    if device then
        lines[#lines + 1] = L.craftOutputReusableEngineeringDevice:format(device.inputQuantity,
            outputItemName(device.inputItemID), device.createdQuantity, outputItemName(device.createdItemID))
        local opener = device.requiredProfessionID == 165 and 2108 or 4036
        local name = call(C_Spell, "GetSpellName", opener) or call(_G, "GetSpellInfo", opener)
        if type(name) ~= "string" or name == "" then
            name = L.craftOutputReusableEngineeringProfessions[device.requiredProfessionID]
        end
        if name then
            lines[#lines + 1] = L.craftOutputReusableEngineeringRequirement:format(name, device.requiredSkill)
        end
    end
    if profile.inscriptionResearch then
        lines[#lines + 1] = L.craftOutputScrollResearchDiscovery
    end
    local pandariaResearch = profile.pandariaMaterialResearch
    if pandariaResearch then
        lines[#lines + 1] = L.craftOutputPandariaMaterialDiscovery
        if pandariaResearch.openingItemID then
            lines[#lines + 1] = L.craftOutputImperialSilkCocoon:format(outputItemName(pandariaResearch.openingItemID))
        end
    end
    local cauldron = profile.anniversaryCauldron
    if cauldron and cauldron.kind == "cauldron" then
        lines[#lines + 1] = L.craftOutputAnniversaryCauldron:format(cauldron.maxWithdrawals,
            cauldron.withdrawalQuantity, outputItemName(cauldron.withdrawalItemID))
    elseif cauldron and cauldron.kind == "discovery" then
        local name = outputItemName(cauldron.cauldronItemID)
        if cauldron.cauldronRecipeKnown == true then
            local known = L.craftOutputAnniversaryCauldronKnown:format(name)
            lines[#lines + 1] = personal and known or L.craftOutputRecorded:format(known)
        else
            lines[#lines + 1] = L.craftOutputAnniversaryCauldronDiscovery:format(name)
        end
    end
    local feast = profile.sharedFeast
    if feast then
        local use = feast.maxPlayers and L.craftOutputSharedFeastCapacity:format(feast.maxPlayers)
            or L.craftOutputSharedFeastUse
        if feast.durationSeconds then
            use = use .. " " .. L.craftOutputSharedFeastDuration:format(feast.durationSeconds / 60)
        end
        lines[#lines + 1] = use
    end
    local discoveryItem = profile.discoveryCraftedItem
    if discoveryItem then
        if discoveryItem.kind == "nightmare-flask" then
            lines[#lines + 1] = L.craftOutputDiscoveryNightmareFlask
        elseif discoveryItem.kind == "reagent" then
            lines[#lines + 1] = L.craftOutputDiscoveryNightmareReagent
        elseif discoveryItem.kind == "sigil" then
            lines[#lines + 1] = discoveryItem.groupUse and L.craftOutputDiscoveryRaidSigil or L.craftOutputDiscoverySigil
        end
    end
    local encounter = profile.spellclothEncounter
    if encounter then
        lines[#lines + 1] = L.craftOutputSpellclothEncounter:format(itemNames(encounter.lootItemIDs))
    end
    local epicGem = profile.wrathEpicGemQuest
    if epicGem and epicGem.kind == "reward" then
        lines[#lines + 1] = L.craftOutputCardinalRubyReward
    elseif personal and epicGem and epicGem.kind == "credit" then
        local legacy = FC.CraftOutputLegacy
        if legacy and legacy.HasIncompleteCardinalRubyQuest and legacy.HasIncompleteCardinalRubyQuest() then
            lines[#lines + 1] = L.craftOutputCardinalRubyQuest
        end
    end
    if personal and profile.smithingHammerRecipeID then
        local ranks = FC.CraftOutputRanks
        local state = ranks and ranks.ReadSmithingHammer and ranks.ReadSmithingHammer(profile.smithingHammerRecipeID)
        if state then lines[#lines + 1] = L.craftOutputSmithingHammer[state] end
    end
    if type(profile.sideOutputItemIDs) == "table" and #profile.sideOutputItemIDs > 0 then
        lines[#lines + 1] = L.craftOutputSideItems:format(itemNames(profile.sideOutputItemIDs))
    end
    local skill = profile.skillOutput
    if skill then
        lines[#lines + 1] = L.craftOutputCookingScaled
        if skill.rank and skill.maxRank then
            lines[#lines + 1] = L.craftOutputCookingRank:format(skill.rank, skill.maxRank)
        end
    end
    local materialSkill = profile.materialSkill
    if materialSkill then
        lines[#lines + 1] = L.craftOutputDraenorScaled
        if materialSkill.rank and materialSkill.maxRank then
            lines[#lines + 1] = L.craftOutputDraenorRank:format(materialSkill.rank, materialSkill.maxRank)
        end
    end
    if #lines > 0 then return table.concat(lines, "\n") end
end

function CraftOutput.ReadSpecialization(profile)
    if not safe(profile) or type(profile) ~= "table" or (canaccesstable and not canaccesstable(profile))
        or not safe(profile.masteryActive) or type(profile.masteryActive) ~= "boolean" then return end
    local spellID, questID = units(profile.masterySpellID), units(profile.masteryQuestID)
    if (not spellID and not questID) or (spellID and questID) then return end
    return {masteryActive = profile.masteryActive, masterySpellID = spellID, masteryQuestID = questID}
end

function CraftOutput.SpecializationText(profile, recorded)
    if type(profile) ~= "table" or type(profile.masteryActive) ~= "boolean" then return end
    local L = FC.L
    local id = profile.masterySpellID
    local name = id and (call(C_Spell, "GetSpellName", id) or call(_G, "GetSpellInfo", id))
        or L.craftOutputQuestMastery[profile.masteryQuestID]
    if type(name) ~= "string" or name == "" then
        name = id == TRANSMUTATION_MASTER and L.craftOutputTransmutationMaster or L.craftOutputMastery
    end
    local status = (profile.masteryActive and L.craftOutputMasteryActive or L.craftOutputMasteryInactive):format(name)
    return recorded and L.craftOutputRecorded:format(status) or status
end

local function observedOutputRows(outputs, acceptItem, describeItem)
    if not safe(outputs) or type(outputs) ~= "table" or (canaccesstable and not canaccesstable(outputs)) then return end
    local L = FC.L
    local lines = {}
    for _, row in ipairs(outputs) do
        local id = safe(row) and type(row) == "table" and (not canaccesstable or canaccesstable(row)) and units(row.id)
        local quantity = id and units(row.quantity)
        local kind = quantity and row.kind
        local name
        if safe(kind) and kind == "item" then
            name = outputItemName(id)
            if describeItem then name = describeItem(id, name, row) end
        elseif safe(kind) and kind == "currency" then
            local info = call(C_CurrencyInfo, "GetCurrencyInfo", id)
            name = type(info) == "table" and (not canaccesstable or canaccesstable(info)) and safe(info.name) and info.name
            if type(name) ~= "string" or name == "" then name = L.craftOutputCurrency:format(id) end
        end
        if name and (not acceptItem or acceptItem(id)) then
            local label = safe(row.firstCraftReward) and row.firstCraftReward == true and L.craftOutputFirstReward
                or L.craftOutputResultRow
            lines[#lines + 1] = label:format(quantity, name)
        end
    end
    if #lines > 0 then return table.concat(lines, "\n") end
end

local function batchItemName(id, name, row)
    local L = FC.L
    local quality = units(row.craftingQuality)
    if quality then return L.craftOutputBatchQuality:format(name, quality) end
    return name == L.item:format(id) and name or L.craftOutputBatchItem:format(name, id)
end

function CraftOutput.ObservationText(receipt, batch)
    local L = FC.L
    local batchQuantity = type(batch) == "table" and units(batch.quantity)
    local batchCasts = batchQuantity and units(batch.casts)
    local wholeQuantity = batchCasts and units(batch.batchQuantity)
    local wholeCasts = wholeQuantity and units(batch.batchCasts)
    local mixed = wholeCasts and wholeCasts > batchCasts and batchQuantity >= batchCasts
        and wholeQuantity - batchQuantity >= wholeCasts - batchCasts and units(batch.craftingQuality)
    local batchText
    if mixed then
        batchText = L.craftOutputLastNativeVariantBatch:format(batchQuantity, wholeQuantity, batchCasts, wholeCasts)
    elseif batchCasts and batchCasts >= 2 and batchQuantity >= batchCasts then
        batchText = L.craftOutputLastNativeBatch:format(batchQuantity, batchCasts)
    end
    local batchLevel = batchText and units(batch.recipeLevel)
    if batchLevel then batchText = batchText .. "\n" .. L.craftOutputRecordedRecipeLevel:format(batchLevel) end
    local variants = batchText and not mixed and observedOutputRows(batch.outputs, nil, batchItemName)
    if variants then batchText = batchText .. "\n" .. variants end
    local quantity = type(receipt) == "table" and units(receipt.quantity)
    if not quantity then return batchText end
    local lines = {L.craftOutputLastCraft:format(quantity)}
    local quality = units(receipt.craftingQuality)
    if quality then lines[#lines + 1] = L.craftOutputRecordedQuality:format(quality) end
    local level = units(receipt.recipeLevel)
    if level then lines[#lines + 1] = L.craftOutputRecordedRecipeLevel:format(level) end
    local base, extra = units(receipt.baseQuantity), units(receipt.multicraft)
    if base and extra and base + extra == quantity then
        lines[#lines + 1] = L.craftOutputResultMulticraft:format(base, extra)
    end
    local skill = receipt.skill
    if type(skill) == "table" then
        local rank, maxRank = units(skill.rank), units(skill.maxRank)
        if rank and maxRank and rank <= maxRank then
            local label = skill.kind == "draenorMaterial" and L.craftOutputSampleDraenorRank or L.craftOutputSampleCookingRank
            lines[#lines + 1] = label:format(rank, maxRank)
        end
        local effective = skill.effectiveSkill
        if safe(effective) and type(effective) == "number" and effective > 0 and effective < math.huge then
            lines[#lines + 1] = L.craftOutputSampleEffectiveSkill:format(effective)
        end
    end
    local additional = observedOutputRows(receipt.outputs)
    if additional then
        lines[#lines + 1] = L.craftOutputAdditional
        lines[#lines + 1] = additional
    end
    if batchText then lines[#lines + 1] = batchText end
    return table.concat(lines, "\n")
end

function CraftOutput.SalvageText(receipt)
    local input = type(receipt) == "table" and units(receipt.inputItemID)
    local outputs = input and observedOutputRows(receipt.outputs)
    if not outputs then return end
    local L = FC.L
    return L.craftOutputSalvageSample:format(outputItemName(input)) .. "\n" .. outputs
end

function CraftOutput.SalvageBonusText(profile)
    if type(profile) ~= "table" then return end
    local L = FC.L
    local lines, seen = {}, {}
    local family = L.craftOutputSalvageFamilies[profile.family]
    if family then lines[1] = L.craftOutputSalvageFamily:format(family) end
    for _, effect in ipairs(profile.effects or {}) do
        local name = effect.itemID and outputItemName(effect.itemID) or L.craftOutputSalvagePerks[effect.kind]
        if name then
            local templates = L.craftOutputSalvageItemPerks
            local template = effect.itemID and templates and templates[effect.kind]
            if template then name = template:format(name) end
            local label = effect.guaranteed == true and L.craftOutputSalvagePerkGuaranteed
                or effect.guaranteed == false and L.craftOutputSalvagePerkChance
            local line = label and label:format(name) or name
            if not seen[line] then
                lines[#lines + 1], seen[line] = line, true
            end
        end
    end
    if #lines > 0 then return table.concat(lines, "\n") end
end

local function salvagePreviewText(profile)
    local input = type(profile) == "table" and units(profile.inputItemID)
    if not input then return end
    local L = FC.L
    local quantity = units(profile.inputQuantity)
    local material = outputItemName(input)
    local selected = quantity and L.craftOutputSalvageInputCount:format(quantity, material) or L.craftOutputSalvageInput:format(material)
    local conversion = type(profile.bonus) == "table" and profile.bonus.conversion
    local required = type(conversion) == "table" and units(conversion.inputQuantity)
    local minimum = required and units(conversion.minimum)
    local items = required and conversion.outputItemIDs
    local family = required and units(conversion.outputFamilyItemID)
    local first = family or type(items) == "table" and units(items[1])
    if first and (family or minimum or #items == 1) and (profile.inputQuantity == nil or quantity == required) then
        local name = outputItemName(first)
        local line = minimum and L.craftOutputShatterMinimum:format(minimum, name)
            or family and L.craftOutputConversionFamily:format(name)
            or L.craftOutputConversionItem:format(name)
        local cap = units(conversion.qualityCap)
        if cap and not family then
            local label = #items == 1 and L.craftOutputShatterExactQuality or L.craftOutputShatterQualityCap
            line = line .. "\n" .. label:format(cap)
        end
        local skill = conversion.cookingSkill
        if type(skill) == "table" then
            local quality = units(conversion.reagentQuality)
            local dependency = quality and L.craftOutputPreparationHerb:format(quality)
                or conversion.fishRarity and L.craftOutputPreparationFish or L.craftOutputPreparationSkill
            line = line .. "\n" .. dependency
            local rank, maxRank = units(skill.rank), units(skill.maxRank)
            if rank and maxRank and rank <= maxRank then
                line = line .. "\n" .. L.craftOutputCookingRank:format(rank, maxRank)
            end
        elseif conversion.starfishRarity then
            line = line .. "\n" .. L.craftOutputStarfishLureYield
        end
        local materials = L.craftOutputSalvageInputCount:format(required, material)
        local reagent = conversion.reagent
        local reagentItem = type(reagent) == "table" and (units(reagent.itemID) or units(reagent.familyItemID))
        local reagentQuantity = reagentItem and units(reagent.quantity)
        if reagentQuantity then
            materials = materials .. "\n" .. L.craftOutputAdditionalMaterial:format(reagentQuantity, outputItemName(reagentItem))
        end
        local bonus = CraftOutput.SalvageBonusText(profile.bonus)
        return materials .. "\n" .. line .. (bonus and "\n" .. bonus or "")
    end
    local operation = required and (conversion.millingFish and L.craftOutputMillingFish
        or L.craftOutputEngineeringOperations[conversion.engineeringOperation])
    if operation and (profile.inputQuantity == nil or quantity == required) then
        return L.craftOutputSalvageInputCount:format(required, material) .. "\n" .. operation
    end
    local card = type(profile.bonus) == "table" and profile.bonus.cardOutput
    local cardInput = type(card) == "table" and units(card.inputQuantity)
    local suit = cardInput and L.craftOutputTargetedCardSuits[card.suit]
    if suit and (profile.inputQuantity == nil or quantity == cardInput) then
        return L.craftOutputSalvageInputCount:format(cardInput, material)
            .. "\n" .. L.craftOutputTargetedCardSuit:format(suit)
    end
    local extraction = type(profile.bonus) == "table" and profile.bonus.extraction
    local extractionInput = type(extraction) == "table" and units(extraction.inputQuantity)
    local element = extractionInput and L.craftOutputCardExtractionElements[extraction.element]
    if element and (profile.inputQuantity == nil or quantity == extractionInput) then
        return L.craftOutputSalvageInputCount:format(extractionInput, material)
            .. "\n" .. L.craftOutputCardExtraction:format(element)
    end
    local comprehension = type(profile.bonus) == "table" and profile.bonus.recipeID == profile.recipeID
        and profile.bonus.inputItemID == input and profile.bonus.comprehension
    local scrollInput = type(comprehension) == "table" and units(comprehension.inputQuantity)
    local requiredSkill = scrollInput and units(comprehension.requiredSkill)
    if requiredSkill and (profile.inputQuantity == nil or quantity == scrollInput) then
        local text = L.craftOutputSalvageInputCount:format(scrollInput, material)
            .. "\n" .. L.craftOutputComprehensionScroll
            .. "\n" .. L.craftOutputComprehensionRequired:format(requiredSkill)
        local effectiveSkill = units(comprehension.effectiveSkill)
        if not effectiveSkill then return text end
        local scrollBonus = units(comprehension.scrollBonus)
        local skillText = scrollBonus and L.craftOutputComprehensionScrollSkill:format(effectiveSkill, scrollBonus)
            or L.craftOutputComprehensionCurrentSkill:format(effectiveSkill)
        return text .. "\n" .. skillText
    end
    local text = selected .. "\n" .. L.craftOutputSalvageVariable
    local bonus = CraftOutput.SalvageBonusText(profile.bonus)
    return bonus and text .. "\n\n" .. bonus or text
end

function CraftOutput.SalvagePreviewText(profile)
    local text = salvagePreviewText(profile)
    local operation = text and profile.operationBonus
    if type(operation) == "table" and operation.applicable then
        local bonus = CraftOutput.BonusText({chance = operation.chance, bonusPossible = operation.bonusPossible,
            bonusApplicable = true, bonusUnitsModifiers = operation.bonusUnitsModifiers}, true)
        if bonus then text = text .. "\n" .. bonus end
    end
    return text
end

function CraftOutput.VariableObservationText(receipt)
    if type(receipt) ~= "table" then return end
    local recipeID = receipt.recipeID
    local rule = variableRecipes[units(recipeID)]
    local L = FC.L
    if not rule or not rule.sideItems then
        local rare = rareGearRule(units(recipeID))
        local function gearQuality(id, name)
            if id == rare.knownItemIDs[1] then return L.craftOutputUncommonGear:format(name) end
            if id == rare.knownItemIDs[2] then return L.craftOutputRareGearResult:format(name) end
            return name
        end
        local outputs = observedOutputRows(receipt.outputs, nil, rare and gearQuality)
        if outputs then
            local casts = units(receipt.casts)
            local title = casts and casts > 1 and L.craftOutputVariableBatch:format(casts) or L.craftOutputVariableSample
            local context = not casts and CraftOutput.NormalizeVariableCastContext(recipeID, receipt.context)
            if not context then return title .. "\n" .. outputs end
            if context.mapID then
                local map = call(C_Map, "GetMapInfo", context.mapID)
                local name = safe(map) and type(map) == "table" and (not canaccesstable or canaccesstable(map)) and map.name
                if not safe(name) or type(name) ~= "string" or name == "" then
                    name = L.craftOutputVariableSampleMap:format(context.mapID)
                end
                title = L.craftOutputVariableSampleLocation:format(name)
            end
            local mastery = CraftOutput.SpecializationText({masterySpellID = TRANSMUTATION_MASTER,
                masteryActive = context.masteryActive})
            if mastery then title = title .. "\n" .. L.craftOutputVariableSampleMastery:format(mastery) end
            return title .. "\n" .. outputs
        end
        return
    end
    local main = observedOutputRows(receipt.outputs, function(id) return containsItem(rule.items, id) end)
    if not main then return end
    local extra = observedOutputRows(receipt.outputs, function(id) return containsItem(rule.sideItems, id) end)
    local details = L.craftOutputVariableSample .. "\n" .. main
    return extra and details .. "\n" .. L.craftOutputAdditional .. "\n" .. extra or details
end

function CraftOutput.VariableObservationsText(recipeID)
    local catalog = FC.Catalog
    local read = catalog and catalog.GetLastVariableCraftOutput
    if not read then return end
    local single = CraftOutput.VariableObservationText(read(recipeID))
    local batch = CraftOutput.VariableObservationText(read(recipeID, true))
    if single and batch then return single .. "\n\n" .. batch end
    return single or batch
end

return CraftOutput
