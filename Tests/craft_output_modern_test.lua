local namespace = {}
assert(loadfile("FluxCraft/CraftOutputModernPerks.lua"))("FluxLogistics", namespace)
assert(loadfile("FluxCraft/CraftOutputModern.lua"))("FluxLogistics", namespace)
local read = namespace.CraftOutputModern.Read

local recipe = {recipeID = 444191} -- Boundless Cipher
local info = {recipeID = recipe.recipeID, learned = true, supportsCraftingStats = true}
local operation = {recipeID = recipe.recipeID, bonusStats = {
    {bonusStatName = "Ressourcenschonung", ratingPct = 15},
    {bonusStatName = "Mehrfachherstellung", ratingPct = 12.5, bonusRatingPct = 10},
}}
GetLocale = function() return "deDE" end
CRAFTING_DETAILS_MULTICRAFT = "Mehrfachherstellung"

local readerCalls, allocationReads = 0, 0
local transactionRecipeID, allocationItemGUID, applyConcentration = recipe.recipeID, "item", true
local selectedReagents = {{reagent = {itemID = 190329}, dataSlotIndex = 2, quantity = 1}}
C_TradeSkillUI = {
    GetRecipeInfo = function() return info end,
    GetCraftingOperationInfo = function(recipeID, craftingReagents, allocationGUID, concentration)
        assert(recipeID == recipe.recipeID and craftingReagents == selectedReagents)
        assert(allocationGUID == allocationItemGUID and concentration == applyConcentration)
        readerCalls = readerCalls + 1
        return operation
    end,
    GetCraftingOperationInfoForOrder = function(recipeID, craftingReagents, orderID, concentration)
        assert(recipeID == recipe.recipeID and craftingReagents == selectedReagents)
        assert(orderID == 123 and concentration == false)
        readerCalls = readerCalls + 1
        return operation
    end,
}
local transaction = {
    GetRecipeID = function() return transactionRecipeID end,
    GetRecraftAllocation = function() return nil, nil end,
    CreateCraftingReagentInfoTbl = function()
        allocationReads = allocationReads + 1
        return selectedReagents
    end,
    GetAllocationItemGUID = function() return allocationItemGUID end,
    IsApplyingConcentration = function() return applyConcentration end,
    SetApplyConcentration = function() error("preview modified concentration") end,
}
local form = {
    GetRecipeInfo = function() return info end,
    GetTransaction = function() return transaction end,
    GetRecipeOperationInfo = function() error("preview invoked a mutating Blizzard form method") end,
}

assert(read(recipe, {skipOperation = true, form = form}) == nil and readerCalls == 0)
assert(read(recipe) == nil and readerCalls == 0)
local bonus = assert(read(recipe, {form = form}))
assert(bonus.bonusKnown and bonus.bonusPossible and bonus.chance == 0.125)
assert(bonus.extraMin == 1 and bonus.extraMax == nil and bonus.bonusUnitsModifiers == nil and readerCalls == 1)
assert(read(recipe, {orderID = 123, craftingReagents = selectedReagents}).chance == 0.125 and readerCalls == 2)

local reagentEffect = {reagent = {itemID = 222512}, dataSlotIndex = 5, quantity = 1}
form.recipeSchematic = {recipeID = recipe.recipeID, reagentSlotSchematics = {
    {dataSlotIndex = 5, reagents = {{itemID = 222511}, {itemID = 222512}, {itemID = 222513}}},
}}
selectedReagents[2] = reagentEffect
selectedReagents[3] = {reagent = {itemID = 228406}, dataSlotIndex = 6, quantity = 0}
selectedReagents[4] = reagentEffect
selectedReagents[5] = {reagent = {itemID = 222513}, dataSlotIndex = 6, quantity = 1}
local boosted = assert(read(recipe, {form = form, operationInfo = operation, skipOperation = true}))
assert(boosted.chance == 0.125 and boosted.extraMin == 1 and boosted.extraMax == nil and readerCalls == 2)
assert(#boosted.bonusUnitsModifiers == 1 and boosted.bonusUnitsModifiers[1].itemID == 222512
    and boosted.bonusUnitsModifiers[1].factor == 0.1875, "require the exact recipe slot and positive allocated quality")
do
    local originalTarget = namespace.target
    for _, target in ipairs({"retail", "forever"}) do
        namespace.target = target
        local knownReads, knownAllocations = readerCalls, allocationReads
        transactionRecipeID = recipe.recipeID + 1
        assert(not read(recipe, {form = form}))
        local snapshot = assert(read(recipe, {form = form, operationInfo = operation}))
        assert(snapshot.chance == 0.125 and not snapshot.bonusUnitsModifiers
            and readerCalls == knownReads and allocationReads == knownAllocations,
            "an exact stock operation remains readable while Blizzard replaces the old allocation")
        transactionRecipeID = recipe.recipeID
        applyConcentration = nil
        assert(not read(recipe, {form = form}) and readerCalls == knownReads,
            "missing concentration state cannot be substituted")
        applyConcentration = false
        local allocationGetter = transaction.GetAllocationItemGUID
        transaction.GetAllocationItemGUID = function() error("allocation failed") end
        assert(not read(recipe, {form = form}) and readerCalls == knownReads,
            "a failed GUID read cannot stand in for an empty allocation")
        transaction.GetAllocationItemGUID = allocationGetter
        allocationItemGUID = nil
        local exact = assert(read(recipe, {form = form}))
        assert(exact.chance == 0.125 and exact.bonusUnitsModifiers[1].itemID == 222512
            and readerCalls == knownReads + 1, "an explicit empty allocation and disabled concentration are valid")
        allocationItemGUID, applyConcentration, readerCalls = "item", true, knownReads
    end
    namespace.target = originalTarget
end
selectedReagents[2], selectedReagents[3], selectedReagents[4], selectedReagents[5] = nil, nil, nil, nil
assert(read(recipe, {operationInfo = operation}).bonusUnitsModifiers == nil,
    "an operation alone does not establish a finishing reagent")

assert(read({recipeID = 25146}, {operationInfo = operation}) == nil)
assert(read(recipe, {operationInfo = operation, skipOperation = true}).chance == 0.125 and readerCalls == 2)
operation.bonusStats[2].ratingPct = 0
local zero = assert(read(recipe, {operationInfo = operation}))
assert(zero.bonusKnown and zero.applicable and not zero.bonusPossible and zero.chance == 0)
operation.bonusStats[2].ratingPct = 30
issecretvalue = function(value) return value == 30 end
assert(read(recipe, {operationInfo = operation}) == nil)
issecretvalue = nil
operation.bonusStats[2] = nil
assert(read(recipe, {operationInfo = operation}).bonusPossible == false)
CRAFTING_DETAILS_MULTICRAFT = nil
assert(read(recipe, {operationInfo = operation}) == nil)

Enum = {TradeskillSlotDataType = {Reagent = 1, ModifiedReagent = 2, Currency = 3}}
CRAFTING_DETAILS_MULTICRAFT = "Mehrfachherstellung"
operation.bonusStats[2] = {bonusStatName = "Mehrfachherstellung", ratingPct = 12.5}
C_TradeSkillUI.GetCraftingOperationInfo = function(recipeID, craftingReagents, allocationGUID, concentration)
    assert(recipeID == recipe.recipeID and type(craftingReagents) == "table" and not next(craftingReagents))
    assert(allocationGUID == nil and concentration == false)
    readerCalls = readerCalls + 1
    return operation
end
local regularAndOptional = {reagentSlotSchematics = {
    {dataSlotType = Enum.TradeskillSlotDataType.Reagent, required = true},
    {dataSlotType = Enum.TradeskillSlotDataType.Currency, required = true},
    {dataSlotType = Enum.TradeskillSlotDataType.ModifiedReagent, required = false},
}}
assert(read(recipe, {schematic = regularAndOptional}).chance == 0.125 and readerCalls == 3)
regularAndOptional.reagentSlotSchematics[3].required = true
assert(read(recipe, {schematic = regularAndOptional}) == nil and readerCalls == 3)

do
    Enum.ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}
    local state, configID = Enum.ProfessionsSpecPerkState.Earned, 52
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(skillLine)
            assert(skillLine == 2878)
            return configID
        end,
        GetStateForPerk = function(perkID, config)
            assert((perkID == 13259 or perkID == 13261 or perkID == 13263 or perkID == 13265) and config == 52)
            return perkID == 13259 and state or Enum.ProfessionsSpecPerkState.Unearned
        end,
    }
    local context = {operationInfo = operation, craftingReagents = {reagentEffect}, schematic = form.recipeSchematic}
    local perkOutput = assert(read(recipe, context))
    assert(perkOutput.chance == 0.125 and perkOutput.extraMin == 1 and perkOutput.extraMax == nil)
    assert(#perkOutput.bonusUnitsModifiers == 2 and perkOutput.bonusUnitsModifiers[2].kind == "profession-perk"
        and perkOutput.bonusUnitsModifiers[2].perkID == 13259 and perkOutput.bonusUnitsModifiers[2].factor == 0.25,
        "show both verified effects without computing their stack rule or a maximum")
    context.craftingReagents = nil
    state = Enum.ProfessionsSpecPerkState.Pending
    assert(read(recipe, context).bonusUnitsModifiers == nil, "a pending profession perk cannot affect the craft")
    state, configID = Enum.ProfessionsSpecPerkState.Earned, nil
    assert(read(recipe, context).bonusUnitsModifiers == nil, "an unavailable profession config cannot establish an effect")
    configID = 52
    local unrelated = {recipeID = 411006}
    assert(read(unrelated, {operationInfo = {recipeID = unrelated.recipeID, bonusStats = operation.bonusStats}})
        .bonusUnitsModifiers == nil, "an unrelated recipe never inherits the inscription perk")
end

do
    namespace.enchantingTarget = "retail"
    for _, module in ipairs({"Locale", "CraftOutput"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", namespace)
    end
    local state, perk = Enum.ProfessionsSpecPerkState.Earned, 11560
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(skillLine)
            assert(skillLine == 2871)
            return 52
        end,
        GetStateForPerk = function(perkID, configID)
            assert(configID == 52)
            return perkID == perk and state or Enum.ProfessionsSpecPerkState.Unearned
        end,
    }
    local output = namespace.CraftOutput
    local function recipeProfile(id, learned, options)
        return output.Resolve({recipeID = id, outputItemID = 10, yield = 2,
            info = {recipeID = id, learned = learned}}, options or {skipOperation = true})
    end
    local potion = recipeProfile(430591, true)
    assert(potion.dailySideOutput == "potion" and potion.outputMin == 2 and potion.possibleOutputMax == 2)
    assert(output.BonusText(potion):find("5 separate temporary soulbound potions", 1, true))
    assert(not recipeProfile(430591, true, {foreign = true}).dailySideOutput)
    assert(not recipeProfile(430591, true, {orderID = 123, skipOperation = true}).dailySideOutput)
    assert(not recipeProfile(430591, false).dailySideOutput)
    assert(not recipeProfile(1238010, true).dailySideOutput, "an ambiguous future potion label is insufficient")
    state = Enum.ProfessionsSpecPerkState.Pending
    assert(not recipeProfile(430591, true).dailySideOutput)
    state, perk = Enum.ProfessionsSpecPerkState.Earned, 11481
    local flask = recipeProfile(430612, true)
    assert(flask.dailySideOutput == "flask" and flask.outputMin == 2 and flask.possibleOutputMax == 2)
    assert(output.BonusText(flask):find("may grant 1 separate temporary soulbound flask", 1, true))

    local match = namespace.CraftOutputModern.MatchDailySideOutput
    local function item(id, quantity, firstCraft)
        return {kind = "item", id = id, quantity = quantity, firstCraftReward = firstCraft}
    end
    local kind, id, quantity = match(430591, {item(212947, 5)})
    assert(kind == "potion" and id == 212947 and quantity == 5)
    assert(match(430593, {item(212942, 5)}) == "potion", "an eligible spell can substitute healing potions")
    assert(not match(430594, {item(212942, 5)}), "other potion spells do not get the healing substitution")
    assert(not match(430591, {item(212948, 5)}) and not match(430591, {item(212947, 4)}))
    assert(not match(430591, {item(212947, 5, true)}) and not match(430591, {item(212947, 5), item(212946, 5)}),
        "first-ever rewards and ambiguous amounts cannot establish daily use")
    kind, id, quantity = match(430601, {item(212727, 1)})
    assert(kind == "flask" and id == 212727 and quantity == 1 and not match(430601, {item(212726, 1)}),
        "each flask recipe accepts its exact quality IDs, including noncontiguous ones")
end

do
    local readSelected = namespace.CraftOutputModern.ReadSelectedOutput
    local id = 445001
    local qualityIDs = {31, 32, 33}
    local itemIDs = {234001, 234002, 234003}
    local concentrated, canCraft, localMode, loading = true, true, true, false
    local currentID, transactionID, allocation, recrafting = id, id, nil, false
    local proceeds, forecastOnly, missingLink, wrongItem = true, false, false, false
    local rawReagents = {{reagent = {itemID = 445100}, dataSlotIndex = 1, quantity = 2},
        {reagent = {itemID = 445101}, dataSlotIndex = 2, quantity = 3}}
    local rawModified = {{reagent = {itemID = 445100}, dataSlotIndex = 4, quantity = 1}}
    Enum.TradeskillRecipeType = {Item = 1, Enchant = 2}
    local schematic = {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, hasCraftingOperationInfo = true,
        reagentSlotSchematics = {{dataSlotType = Enum.TradeskillSlotDataType.Reagent},
            {dataSlotType = Enum.TradeskillSlotDataType.ModifiedReagent}}}
    local recipeInfo = {recipeID = id, learned = true, supportsQualities = true, qualityIDs = qualityIDs,
        qualityItemIDs = itemIDs}
    local transaction
    local selected = {
        GetRecipeInfo = function() recipeInfo.recipeID = currentID; return recipeInfo end,
        GetTransaction = function() return transaction end,
        GetRecipeOperationInfo = function() error("querying the form could disable Concentration") end,
        GetOutputOverrideQualityID = function() error("this calls the form's operation helper") end,
    }
    transaction = {
        GetRecipeID = function() return transactionID end,
        GetRecipeSchematic = function() return schematic end,
        HasRecraftAllocation = function() return recrafting end,
        GetAllocationItemGUID = function() return allocation end,
        IsApplyingConcentration = function() return concentrated end,
        HasMetAllRequirements = function() return canCraft end,
        CreateReagentInfoTbl = function() return rawReagents end,
        CreateCraftingReagentInfoTbl = function() return rawModified end,
        SetApplyConcentration = function() error("selection changed") end,
    }
    Professions = {InLocalCraftingMode = function() return localMode end}
    local operationCalls = 0
    local function link(itemID)
        return "|cff1eff00|Hitem:" .. itemID .. ":::::::::::13:2:10491:12345|h[Selected quality]|h|r"
    end
    C_TradeSkillUI = {
        IsDataSourceChanging = function() return loading end,
        GetRecipeQualityItemIDs = function(recipeID) assert(recipeID == id); return itemIDs end,
        GetCraftingOperationInfo = function(recipeID, modified, guid, useConcentration)
            operationCalls = operationCalls + 1
            assert(recipeID == id and modified == rawModified and guid == nil and useConcentration == concentrated)
            if not proceeds then return end
            local quality = useConcentration and 3 or 2
            return {recipeID = id, isQualityCraft = true, craftingQuality = quality,
                guaranteedCraftingQualityID = forecastOnly and qualityIDs[1] or qualityIDs[quality],
                concentrationCurrencyID = 992, concentrationCost = 25}
        end,
        GetRecipeOutputItemData = function(recipeID, modified, guid, override)
            assert(recipeID == id and modified == rawModified and guid == nil)
            assert(override == (concentrated and qualityIDs[3] or qualityIDs[2]))
            local itemID = concentrated and itemIDs[3] or itemIDs[2]
            return {itemID = wrongItem and itemID + 10 or itemID, hyperlink = not missingLink and link(itemID) or nil}
        end,
        GetRecipeItemLink = function() error("generic recipe links cannot establish the exact selected quality") end,
    }

    local outcome, op, allocated = readSelected(id, selected)
    assert(outcome.recipeID == id and outcome.itemID == itemIDs[3] and outcome.hyperlink == link(itemIDs[3])
        and outcome.craftingQuality == 3 and outcome.qualityID == qualityIDs[3] and outcome.qualityGuaranteed
        and outcome.distinctQualityItemID and outcome.applyConcentration and outcome.concentrationCost == 25
        and outcome.concentrationCurrencyID == 992 and op.craftingQuality == 3 and allocated == rawModified)
    assert(#outcome.reagents == 2 and outcome.reagents[1].itemID == 445100 and outcome.reagents[1].quantity == 3
        and outcome.reagents[2].itemID == 445101 and outcome.reagents[2].quantity == 3)
    rawModified[1].quantity = 2
    assert(outcome.reagents[1].quantity == 3 and readSelected(id, selected).reagents[1].quantity == 4,
        "the shopping quantities form a detached snapshot of current allocations")
    concentrated, canCraft, forecastOnly = false, false, true
    outcome = assert(readSelected(id, selected))
    assert(outcome.craftingQuality == 2 and outcome.hyperlink == link(itemIDs[2]) and not outcome.applyConcentration
        and not outcome.concentrationCost and not outcome.qualityGuaranteed and not outcome.reagents)
    canCraft, forecastOnly = true, false
    rawReagents[2].reagent = {currencyID = 445101}
    assert(not readSelected(id, selected).reagents, "a currency prevents exact item shopping quantities")
    rawReagents[2].reagent = {itemID = 445101}
    recipeInfo.qualityItemIDs = nil
    assert(readSelected(id, selected).distinctQualityItemID, "get explicit tier items from the native API if needed")
    itemIDs[1] = itemIDs[2]
    assert(not readSelected(id, selected).distinctQualityItemID, "shared item IDs require a link-aware price")
    wrongItem = true
    assert(not readSelected(id, selected))
    wrongItem, missingLink = false, true
    assert(not readSelected(id, selected))
    missingLink, proceeds, concentrated = false, false, true
    local calls = operationCalls
    assert(not readSelected(id, selected) and operationCalls == calls + 1,
        "an unavailable Concentration outcome cannot retry as a different quality")

    calls = operationCalls
    currentID = id + 1
    assert(not readSelected(id, selected))
    currentID, transactionID = id, id + 1
    assert(not readSelected(id, selected))
    transactionID, recrafting = id, true
    assert(not readSelected(id, selected))
    recrafting, allocation = false, "item"
    assert(not readSelected(id, selected))
    allocation, loading = nil, true
    assert(not readSelected(id, selected))
    loading, localMode = false, false
    assert(not readSelected(id, selected))
    localMode, selected.forCraftingOrders = true, true
    assert(not readSelected(id, selected))
    selected.forCraftingOrders, recipeInfo.unlockedRecipeLevel = nil, 2
    assert(not readSelected(id, selected))
    recipeInfo.unlockedRecipeLevel, schematic.recipeType = nil, Enum.TradeskillRecipeType.Enchant
    assert(not readSelected(id, selected) and operationCalls == calls,
        "stale selections, remote browsing, orders, recraft and special outputs do not reach the operation API")

    local readClaimed = namespace.CraftOutputModern.ReadClaimedOrderOutput
    local orderID = "order-731"
    local order = {orderID = orderID, spellID = id, orderState = 2, minQuality = 3}
    local claimed = order
    local orderView = {order = order, OrderDetails = {SchematicForm = selected},
        IsRecrafting = function(self) return self.order.isRecraft == true end}
    Enum.CraftingOrderState = {Created = 1, Claimed = 2}
    Enum.TooltipDataType = {Item = 0, Spell = 1}
    selected.forCraftingOrders = true
    schematic.recipeType = Enum.TradeskillRecipeType.Item
    selected.GetCurrentRecipeLevel = function() return 1 end
    local orderOperation = {recipeID = id, isQualityCraft = true, craftingQuality = 3, guaranteedCraftingQualityID = 33,
        concentrationCurrencyID = 992, concentrationCost = 25}
    local crafterReagents = {}
    local reportedQuality, outputType, outputLink, outputID = 3, Enum.TooltipDataType.Item, link(234003), 234003
    local tooltipCalls = 0
    C_CraftingOrders = {GetClaimedOrder = function() return claimed end}
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(hyperlink)
        assert(hyperlink == outputLink)
        return reportedQuality
    end
    C_TooltipInfo = {
        GetRecipeResultItemForOrder = function(recipeID, allocationList, actualOrderID, level, override)
            assert(recipeID == id and allocationList == rawModified and actualOrderID == orderID and level == 1
                and override == 33, "the native order tooltip uses the full transaction and explicit order quality")
            tooltipCalls = tooltipCalls + 1
            return {type = outputType, hyperlink = outputLink, id = outputID}
        end,
    }
    local function readOrder(queriedID, concentration)
        if concentration == nil then concentration = true end
        return readClaimed(orderView, orderOperation, crafterReagents, queriedID or orderID, concentration)
    end
    outcome = assert(readOrder())
    assert(outcome.recipeID == id and outcome.orderID == orderID and outcome.hyperlink == outputLink
        and outcome.itemID == outputID and outcome.craftingQuality == 3 and outcome.concentrationCost == 25
        and outcome.qualityGuaranteed and not outcome.reagents and tooltipCalls == 1 and operationCalls == calls,
        "the order preview reuses the order operation and never supplies personal pricing inputs")

    assert(not readOrder("another-order") and not readOrder(nil, false))
    claimed = {orderID = "another-order", spellID = id}
    assert(not readOrder())
    claimed, order.isFulfillable = order, true
    assert(not readOrder())
    order.isFulfillable, order.orderState = false, Enum.CraftingOrderState.Created
    assert(not readOrder())
    order.orderState, order.isRecraft = Enum.CraftingOrderState.Claimed, true
    assert(not readOrder())
    order.isRecraft, order.minQuality = false, 4
    assert(not readOrder())
    order.minQuality, canCraft = 3, false
    assert(not readOrder())
    canCraft, transactionID = true, id + 1
    assert(not readOrder() and tooltipCalls == 1,
        "changed claim, changed Concentration, invalid minimum, unavailable materials and stale transaction block the link")
    transactionID = id
    reportedQuality = 2
    assert(not readOrder())
    reportedQuality, outputID = 3, 234002
    assert(not readOrder())
    outputID, outputType = 234003, Enum.TooltipDataType.Spell
    assert(not readOrder())
    outputType, outputLink = Enum.TooltipDataType.Item, nil
    assert(not readOrder(), "orders without an exact link cannot fall back to a personal preview")
    outputLink = "item:234003:::::::::::13:2:10491:12345"
    assert(readOrder().hyperlink == outputLink, "keep a complete unformatted native item link without dropping bonus IDs")
end

do
    local readRefining = namespace.CraftOutputModern.ReadRefiningSideOutput
    namespace.enchantingTarget = "retail"
    local foreign, loading = false, false
    namespace.Catalog = {IsForeignSession = function() return foreign end}
    C_TradeSkillUI = {IsDataSourceChanging = function() return loading end}
    local states = {Unearned = 0, Pending = 1, Earned = 2}
    Enum = {ProfessionsSpecPerkState = states}
    local config, earned, lastPerk = 501, states.Earned
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(id)
            assert(id == 2833, "refining uses only Dragon Isles Mining")
            return config
        end,
        GetStateForPerk = function(id, skillConfig)
            assert(skillConfig == config)
            lastPerk = id
            return earned
        end,
    }
    local function recipe(id, item)
        return {recipeID = id, outputItemID = item, outputKind = "item", info = {recipeID = id, learned = true}}
    end
    assert(readRefining(recipe(383649, 190396)) == "serevite" and lastPerk == 8371)
    assert(readRefining(recipe(383792, 190394)) == "serevite" and lastPerk == 8371)
    assert(readRefining(recipe(383793, 188658)) == "draconium" and lastPerk == 8380)
    assert(readRefining(recipe(383795, 190311)) == "draconium" and lastPerk == 8380)
    assert(not readRefining(recipe(383796, 190313)) and not readRefining(recipe(442328, 210931))
        and not readRefining(recipe(383649, 190394)), "only the documented ore and exact refining ranks qualify")
    local row = recipe(383795, 190311)
    local stored = {recipeID = row.recipeID, outputItemID = row.outputItemID, learned = true}
    C_TradeSkillUI.GetRecipeInfo = function(id)
        assert(id == row.recipeID)
        return row.info
    end
    assert(readRefining(stored) == "draconium", "an exact live recipe authorizes a stored recipe without retained info")
    row.info.recipeID = 383793
    assert(not readRefining(row))
    row.info.recipeID, row.info.learned = 383795, false
    assert(not readRefining(row))
    row.info.learned, row.info.isRecraft = true, true
    assert(not readRefining(row))
    row.info.isRecraft, earned = false, states.Pending
    assert(not readRefining(row))
    earned, config = states.Earned, nil
    assert(not readRefining(row))
    config, foreign = 501, true
    assert(not readRefining(row))
    foreign, loading = false, true
    assert(not readRefining(row))
    loading, namespace.enchantingTarget = false, "forever"
    assert(not readRefining(row))
end

do
    local originalAPI, originalProfession, originalTooltip = C_TradeSkillUI, Professions, C_TooltipInfo
    local oldEnum = Enum
    Enum = {TooltipDataType = {Item = 0}, TradeskillRecipeType = {Item = 1},
        TradeskillSlotDataType = {Reagent = 1, ModifiedReagent = 2}}
    local id = 310879
    local function levelSchematic(itemID, minimum, maximum, materials)
        return {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, outputItemID = itemID,
            quantityMin = minimum, quantityMax = maximum, hasCraftingOperationInfo = false,
            reagentSlotSchematics = {{dataSlotType = Enum.TradeskillSlotDataType.Reagent, quantityRequired = materials,
                required = true, reagents = {{itemID = 173202}}}}}
    end
    local levelOne = levelSchematic(173241, 1, 1, 55)
    local levelTwo = levelSchematic(173241, 1, 1, 90)
    local levelThree = levelSchematic(173242, 2, 4, 140)
    local levels, level, localMode = {levelOne, levelTwo, levelThree}, 1, true
    local info = {recipeID = id, learned = true, supportsQualities = false, unlockedRecipeLevel = 3}
    local form = {recipeSchematic = levelOne, GetCurrentRecipeLevel = function() return level end,
        GetRecipeInfo = function() return info end}
    local transaction = {GetRecipeID = function() return id end, HasRecraftAllocation = function() return false end,
        GetAllocationItemGUID = function() return nil end, GetRecipeSchematic = function() return form.recipeSchematic end,
        HasMetAllRequirements = function() return true end, CreateCraftingReagentInfoTbl = function() return {} end,
        CreateReagentInfoTbl = function() return {{reagent = {itemID = 173202},
            quantity = form.recipeSchematic.reagentSlotSchematics[1].quantityRequired}} end}
    form.GetTransaction = function() return transaction end
    Professions = {InLocalCraftingMode = function() return localMode end}
    C_TradeSkillUI = {GetRecipeSchematic = function(recipeID, recraft, requestedLevel)
        assert(recipeID == id and recraft == false and requestedLevel == level)
        return levels[requestedLevel]
    end}
    C_TooltipInfo = {GetRecipeResultItem = function(recipeID, reagents, allocation, requestedLevel)
        assert(recipeID == id and type(reagents) == "table" and not allocation and requestedLevel == level)
        local itemID = levels[requestedLevel].outputItemID
        return {type = Enum.TooltipDataType.Item, id = itemID, hyperlink = ("|Hitem:%d|h[Selected level]|h"):format(itemID)}
    end}
    local readLevel = namespace.CraftOutputModern.ReadSelectedLeveledOutput
    local first, schematic = readLevel(id, form)
    assert(first.recipeLevel == 1 and first.reagents[1].quantity == 55 and first.qualityGuaranteed and schematic == levelOne)
    level = 2
    local stale, fresh = readLevel(id, form)
    assert(stale.recipeLevel == 2 and fresh == levelTwo and not stale.reagents and not stale.hyperlink,
        "equal native output quantities cannot mask an out-of-date reagent schematic")
    form.recipeSchematic = levelTwo
    local second = assert(readLevel(id, form))
    assert(second.reagents[1].quantity == 90 and second.qualityGuaranteed)
    level = 3
    local third, selected = readLevel(id, form)
    assert(third.itemID == 173242 and selected.quantityMin == 2 and selected.quantityMax == 4 and not third.reagents,
        "the explicit level schematic supplies the correct yield before the form finishes updating")
    form.recipeSchematic, info.supportsQualities = levelThree, true
    local qualityLevel = assert(readLevel(id, form))
    assert(not qualityLevel.qualityGuaranteed and not qualityLevel.hyperlink)
    assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", namespace)
    local originalTooltip = C_TooltipInfo.GetRecipeResultItem
    local qualityIDs = {7001, 7002, 7003}
    local qualityLinks = {"|Hitem:173242:301|h[First quality]|h", "|Hitem:173242:302|h[Second quality]|h",
        "|Hitem:173243:303|h[Third quality]|h"}
    info.qualityIDs = qualityIDs
    local concentrating, wrongOverride, operationReads = false, false, 0
    transaction.IsApplyingConcentration = function() return concentrating end
    C_TradeSkillUI.GetCraftingOperationInfo = function() operationReads = operationReads + 1 end
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(link)
        for rank, candidate in ipairs(qualityLinks) do if link == candidate then return rank end end
    end
    C_TooltipInfo.GetRecipeResultItem = function(recipeID, reagents, allocation, requestedLevel, override)
        assert(recipeID == id and type(reagents) == "table" and not allocation and requestedLevel == 3)
        assert(override or concentrating == false, "Do not project a level using the unconcentrated tooltip while Concentration is active")
        local rank = override and override - 7000 or 3
        if wrongOverride and rank == 1 then rank = 2 end
        return {type = Enum.TooltipDataType.Item, hyperlink = qualityLinks[rank], id = rank == 3 and 173243 or 173242}
    end
    qualityLevel = assert(readLevel(id, form))
    assert(qualityLevel.hasLeveledQualities and #qualityLevel.qualityVariants == 3
        and qualityLevel.craftingQuality == 3 and qualityLevel.itemID == 173243 and qualityLevel.hyperlink == qualityLinks[3]
        and not qualityLevel.qualityGuaranteed and operationReads == 0,
        "The level-aware tooltip can project a quality and distinct item without promising it")
    local match = namespace.CraftOutputModern.MatchLeveledQualityResult
    assert(match(qualityLevel.qualityVariants, 173242, 2, qualityLinks[2]) == qualityLevel.qualityVariants[2]
        and not match(qualityLevel.qualityVariants, 173242, 2, qualityLinks[1]),
        "Even when item IDs are shared, result identity requires the exact quality and link")
    concentrating = true
    local concentrated = assert(readLevel(id, form))
    assert(concentrated.applyConcentration and #concentrated.qualityVariants == 3
        and not concentrated.hyperlink and not concentrated.craftingQuality and not concentrated.qualityGuaranteed,
        "Candidate links remain available for actual receipts without a verified projected quality under Concentration")
    wrongOverride = true
    local inconsistent = assert(readLevel(id, form))
    assert(not inconsistent.qualityVariants and not inconsistent.hyperlink,
        "A contradictory override cannot seed exact observations")
    C_TooltipInfo.GetRecipeResultItem = originalTooltip
    level = 4
    assert(not readLevel(id, form), "an unlocked cap is required to verify the selected level")
    level, localMode = 3, false
    assert(not readLevel(id, form))

    local originalHost = ProfessionsFrame
    local owner = "fixture-crafter"
    local base = {id = id, recipeID = id, learned = true, outputKind = "item", professionId = 197,
        outputItemID = 173241, characterKey = owner, name = "Fixture Robe", completeness = "partial"}
    local store = {professions = {["197"] = {id = 197, recipesById = {[id] = base}}}}
    local catalogNS = {L = namespace.L, CraftOutput = namespace.CraftOutput, CraftOutputModern = namespace.CraftOutputModern,
        state = {characterKey = owner, build = 120107, catalogBuildStore = store}}
    assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", catalogNS)
    local catalog = catalogNS.Catalog
    form.IsVisible = function() return true end
    ProfessionsFrame = {CraftingPage = {SchematicForm = form, IsVisible = function() return true end}}
    info.supportsQualities, localMode, level, form.recipeSchematic = false, true, 2, levelTwo
    transaction.HasMetAllRequirements = function() return false end
    local recorded = assert(catalog.ObserveSelectedRecipeLevel(id))
    assert(recorded.id == "level:310879:2" and recorded.reagentChoices[1].reagents[1].slotIndex == 1
        and recorded.reagents[1].quantity == 90 and recorded.outputItemID == 173241 and recorded.yield == 1,
        "verified fixed schematic inputs can be planned before they are in bags")
    assert(catalog.ObserveSelectedRecipeLevel(id) == recorded and not catalog.ObserveSelectedRecipeLevel(id, 1))
    level, form.recipeSchematic = 3, levelThree
    local thirdLevel = assert(catalog.ObserveSelectedRecipeLevel(id))
    local saved = catalog.Snapshot()
    assert(thirdLevel.yield == 2 and thirdLevel.yieldMax == 4 and thirdLevel.outputItemID == 173242
        and saved.recipesById[recorded.id] == recorded and saved.recipesById[thirdLevel.id] == thirdLevel
        and #saved.byOutput[base.outputItemID] == 1 and not saved.byOutput[thirdLevel.outputItemID]
        and saved.learnedRecipeCounts["197"] == 1,
        "exact level recipes stay available to the local queue without becoming automatic or duplicate learned recipes")
    base.learned, store.revision = false, store.revision + 1
    assert(not catalog.Get(recorded.id) and not catalog.Get(thirdLevel.id),
        "a revoked base recipe removes its levels from the current queue catalog")
    ProfessionsFrame = originalHost
    C_TradeSkillUI, Professions, C_TooltipInfo, Enum = originalAPI, originalProfession, originalTooltip, oldEnum
end

do
    local originalAPI, originalProfession, originalSpecs, oldEnum = C_TradeSkillUI, Professions, C_ProfSpecs, Enum
    local originalTarget, originalStat = namespace.target, CRAFTING_DETAILS_MULTICRAFT
    local recipeID, inputID, guid = 1269575, 236776, "Item-1-fixture"
    local selectedGUID, operationRecipeID, localMode = guid, recipeID, true
    local concentrate, perkState, operationReads = false, 2, 0
    local reagents = {}
    local selectedRecipe = {recipeID = recipeID, learned = true, isSalvageRecipe = true, supportsCraftingStats = true}
    Enum = {TradeskillRecipeType = {Salvage = 3}, ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
    local schematic = {recipeID = recipeID, recipeType = Enum.TradeskillRecipeType.Salvage, isRecraft = false,
        hasCraftingOperationInfo = true}
    local target = {
        GetItemID = function() return inputID end,
        GetItemGUID = function() return selectedGUID end,
    }
    local transaction = {
        GetRecipeID = function() return recipeID end,
        GetRecipeSchematic = function() return schematic end,
        HasRecraftAllocation = function() return false end,
        GetSalvageAllocation = function() return target end,
        GetAllocationItemGUID = function() return selectedGUID end,
        CreateCraftingReagentInfoTbl = function() return reagents end,
        IsApplyingConcentration = function() return concentrate end,
        SetApplyConcentration = function() error("salvage reader changed Concentration") end,
    }
    local form = {
        recipeSchematic = schematic,
        GetRecipeInfo = function() return selectedRecipe end,
        GetTransaction = function() return transaction end,
        GetRecipeOperationInfo = function() error("salvage reader called the mutating form helper") end,
    }
    CRAFTING_DETAILS_MULTICRAFT = "Mehrfachherstellung"
    local statName = CRAFTING_DETAILS_MULTICRAFT
    C_TradeSkillUI = {
        GetCraftingOperationInfo = function(id, allocation, itemGUID, applyConcentration)
            operationReads = operationReads + 1
            assert(id == recipeID and allocation == reagents and itemGUID == selectedGUID and applyConcentration == concentrate)
            return {recipeID = operationRecipeID, bonusStats = {
                {bonusStatName = statName, ratingPct = concentrate and 25 or 12.5, bonusRatingPct = 5},
            }}
        end,
    }
    Professions = {InLocalCraftingMode = function() return localMode end}
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(id) assert(id == 2913); return 42 end,
        GetStateForPerk = function(id, config)
            assert(config == 42)
            return id == 14808 and perkState or Enum.ProfessionsSpecPerkState.Unearned
        end,
    }
    namespace.target = "retail"
    local readSelected = namespace.CraftOutputModern.ReadSelectedSalvageBonus
    local bonus = assert(readSelected(recipeID, form, inputID, guid))
    assert(bonus.applicable and bonus.bonusKnown and bonus.bonusPossible and bonus.chance == 0.125
        and bonus.extraMin == 1 and bonus.extraMax == nil,
        "native ratingPct gives selected-roll chance without prescribing an upper quantity")
    assert(#bonus.bonusUnitsModifiers == 1 and bonus.bonusUnitsModifiers[1].perkID == 14808
        and bonus.bonusUnitsModifiers[1].factor == 0.25)
    local preview = namespace.CraftOutput.SalvagePreviewText({inputItemID = inputID, inputQuantity = 5, operationBonus = bonus})
    assert(preview and preview:find("12.5%", 1, true) and preview:find("25%", 1, true),
        "the selected material preview includes both the native chance and the committed bonus quantity modifier")

    concentrate, perkState, reagents = true, Enum.ProfessionsSpecPerkState.Pending, {
        {reagent = {itemID = 236777}, quantity = 1, dataSlotIndex = 5},
    }
    namespace.target = "forever"
    local changed = assert(readSelected(recipeID, form, inputID, guid))
    assert(changed.chance == 0.25 and not changed.bonusUnitsModifiers and operationReads == 2,
        "the API uses the exact modified allocation and current Concentration without including a pending perk")

    namespace.target = "classic"
    assert(not readSelected(recipeID, form, inputID, guid))
    namespace.target = "retail"
    localMode = false
    assert(not readSelected(recipeID, form, inputID, guid))
    localMode, form.forCraftingOrders = true, true
    assert(not readSelected(recipeID, form, inputID, guid))
    form.forCraftingOrders, selectedGUID = false, "Item-1-different-stack"
    assert(not readSelected(recipeID, form, inputID, guid) and not readSelected(recipeID, form, inputID + 1, selectedGUID))
    selectedGUID, schematic.hasCraftingOperationInfo = guid, false
    assert(not readSelected(recipeID, form, inputID, guid))
    schematic.hasCraftingOperationInfo = true
    assert(not readSelected(recipeID + 1, form, inputID, guid) and operationReads == 2)

    operationRecipeID = recipeID + 1
    assert(not readSelected(recipeID, form, inputID, guid), "a stale operation is never displayed")
    operationRecipeID, statName = recipeID, "Ressourcenschonung"
    assert(not readSelected(recipeID, form, inputID, guid), "only a typed exact Multicraft row establishes its rate")
    C_TradeSkillUI, Professions, C_ProfSpecs, Enum = originalAPI, originalProfession, originalSpecs, oldEnum
    namespace.target, CRAFTING_DETAILS_MULTICRAFT = originalTarget, originalStat
end

do
    local priorTarget, priorAuras, priorStat = namespace.target, C_UnitAuras, CRAFTING_DETAILS_MULTICRAFT
    local priorSpecs, priorSpell, priorSecrets = C_ProfSpecs, C_Spell, C_Secrets
    namespace.target = "retail"
    C_ProfSpecs, C_Spell, C_Secrets = nil, nil, nil
    CRAFTING_DETAILS_MULTICRAFT = "Mehrfachherstellung"
    local modern, output = namespace.CraftOutputModern, namespace.CraftOutput
    local potion, flask, phial = 433187, 433188, 433230
    local available = {
        [potion] = {spellId = potion, applications = 3},
        [flask] = {spellId = flask, applications = 2},
        [phial] = {spellId = phial, applications = 5},
    }
    C_UnitAuras = {GetPlayerAuraBySpellID = function(id) return available[id] end}
    for aura, recipes in pairs({
        [potion] = {430590, 430591, 430592, 430593, 430594, 430595, 430596, 430597, 430598, 430599, 430600,
            432963, 1238010, 1246966},
        [flask] = {430601, 430602, 430603, 430604, 430605, 430607, 430608, 430611, 430612, 432962},
        [phial] = {430614, 430615, 430616, 430617},
    }) do
        for _, recipeID in ipairs(recipes) do
            assert(modern.HasTemporaryOutputStats(recipeID))
            local active, observed = modern.ReadTemporaryOutputStats(recipeID)
            assert(observed and active.spellID == aura and active.stacks == available[aura].applications)
        end
    end
    assert(not modern.HasTemporaryOutputStats(430613) and not modern.HasTemporaryOutputStats(430315))

    local recipe = {recipeID = 430591, outputKind = "item", yield = 2}
    local operation = {recipeID = recipe.recipeID, bonusStats = {
        {bonusStatName = CRAFTING_DETAILS_MULTICRAFT, ratingPct = 23.5},
    }}
    local options = {operationInfo = operation, skipOperation = true}
    local selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == true and selected.temporaryStats.spellID == potion
        and selected.temporaryStats.stacks == 3 and selected.chance == 0.235
        and selected.outputMin == 2 and selected.possibleOutputMax == nil,
        "the live operation already includes the temporary effect without guaranteeing any extra output")
    assert(output.BonusText(selected, true):find("Potion Spillover is active (×3).", 1, true))
    assert(not output.BonusText(selected):find("Spillover", 1, true))
    assert(not output.Resolve(recipe, {foreign = true}).temporaryStats)

    available[potion] = nil
    selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == true and not selected.temporaryStats and selected.chance == 0.235)
    C_Secrets = {ShouldSpellAuraBeSecret = function(id) return id == potion end}
    selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == false and not selected.temporaryStats,
        "a filtered nil from a restricted aura query does not prove a buff is absent")
    C_Secrets = nil
    available[potion] = {spellId = flask, applications = 3}
    local observed, verified = modern.ReadTemporaryOutputStats(recipe.recipeID)
    assert(not observed and verified == false, "an inconsistent aura return cannot establish its absence")
    available[potion].spellId = potion
    local secretStack = {}
    available[potion].applications = secretStack
    issecretvalue = function(value) return value == secretStack end
    selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == true and selected.temporaryStats.spellID == potion
        and not selected.temporaryStats.stacks and output.BonusText(selected, true):find("Potion Spillover is active.", 1, true))
    issecretvalue = function(value) return value == available[potion] end
    selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == false and not selected.temporaryStats)
    issecretvalue = nil

    available[flask] = nil
    local possible, checked = modern.ReadTemporaryOutputStats(430601)
    assert(checked and possible.spellID == phial and possible.unverifiedRecipeEffect)
    assert(not output.BonusText({temporaryStats = possible}, true), "conflicting phial text cannot establish a flask effect")
    available[phial] = nil
    possible, checked = modern.ReadTemporaryOutputStats(430601)
    assert(checked and not possible)
    C_UnitAuras = nil
    selected = assert(output.Resolve(recipe, options))
    assert(selected.temporaryStatsVerified == false and not selected.temporaryStats and selected.chance == 0.235)

    namespace.target = "forever"
    assert(not modern.HasTemporaryOutputStats(recipe.recipeID) and not modern.ReadTemporaryOutputStats(recipe.recipeID))
    namespace.target, C_UnitAuras, CRAFTING_DETAILS_MULTICRAFT = priorTarget, priorAuras, priorStat
    C_ProfSpecs, C_Spell, C_Secrets = priorSpecs, priorSpell, priorSecrets
end

do
    local priorTarget, priorAuras, priorSecrets = namespace.target, C_UnitAuras, C_Secrets
    local priorSpell, priorStat = C_Spell, CRAFTING_DETAILS_MULTICRAFT
    namespace.target = "retail"
    C_Secrets, C_Spell = nil, nil
    CRAFTING_DETAILS_MULTICRAFT = "Mehrfachherstellung"
    local modern, output = namespace.CraftOutputModern, namespace.CraftOutput
    local activeAuras = {
        [453734] = {spellId = 453734, applications = 0},
        [452519] = {spellId = 452519, applications = 0},
        [445798] = {spellId = 445798, applications = 0},
        [1235733] = {spellId = 1235733, applications = 0},
        [457732] = {spellId = 457732, applications = 0},
    }
    C_UnitAuras = {GetPlayerAuraBySpellID = function(id)
        assert(id ~= 457732, "the DNT profession debug aura is never a candidate")
        return activeAuras[id]
    end}
    for _, scope in ipairs({
        {453734, {438914, 450216, 1259681}}, -- Core Alloy and other Khaz Algar Blacksmithing recipes
        {452519, {438922, 447315, 1259778}}, -- Khaz Algar Engineering
        {445798, {445327, 445466, 1259715}}, -- Khaz Algar Enchanting
        {1235733, {1236078, 1236491, 1296500}}, -- Midnight Enchanting
    }) do
        for _, recipeID in ipairs(scope[2]) do
            assert(modern.HasTemporaryOutputStats(recipeID))
            local aura, verified = modern.ReadTemporaryOutputStats(recipeID)
            assert(verified and aura.spellID == scope[1] and not aura.unverifiedRecipeEffect)
        end
    end
    for _, recipeID in ipairs({365735, 450243, 1231112, 447349, 445369, 1236096, 457732}) do
        assert(not modern.HasTemporaryOutputStats(recipeID), "remaining expansions or gaps do not inherit an effect")
    end
    for _, recipeID in ipairs({1261892, 1261896}) do
        assert(modern.HasTemporaryOutputStats(recipeID))
        local aura, verified = modern.ReadTemporaryOutputStats(recipeID)
        assert(verified and aura.spellID == 453734 and aura.unverifiedRecipeEffect)
        assert(not output.BonusText({temporaryStats = aura}, true), "only a label match cannot establish a definite effect")
    end
    local recipe = {recipeID = 450216, yield = 2, outputKind = "item", professionId = 164, professionSkillLineID = 2872}
    local options = {operationInfo = {recipeID = 450216, bonusStats = {
        {bonusStatName = CRAFTING_DETAILS_MULTICRAFT, ratingPct = 22},
    }}}
    local profile = assert(output.Resolve(recipe, options))
    assert(profile.temporaryStatsVerified and profile.temporaryStats.spellID == 453734
        and profile.chance == 0.22 and profile.outputMin == 2 and profile.possibleOutputMax == nil)
    assert(output.BonusText(profile, true):find("Everburning Ignition is active.", 1, true))
    activeAuras[453734] = nil
    profile = assert(output.Resolve(recipe, options))
    assert(profile.temporaryStatsVerified and not profile.temporaryStats,
        "unrelated active auras do not disqualify an unbuffed recipe sample")
    local essence, verified = modern.ReadTemporaryOutputStats(1236491)
    assert(verified and essence.spellID == 1235733, "the two Shattered Essence spells have independent IDs")
    activeAuras[1235733] = nil
    essence, verified = modern.ReadTemporaryOutputStats(1236491)
    assert(verified and not essence)
    namespace.target, C_UnitAuras, C_Secrets = priorTarget, priorAuras, priorSecrets
    C_Spell, CRAFTING_DETAILS_MULTICRAFT = priorSpell, priorStat
end

print("modern craft output and temporary profession buffs passed")


do
    local actor, build = "category-crafter", 120107
    local chemistry = {id = 9400, learned = true, outputKind = "item", outputItemID = 9401, professionId = 171,
        professionName = "Alchemy", characterKey = actor, build = build, completeness = "complete",
        reagents = {{itemID = 9402, quantity = 1}},
        reagentChoices = {{reagents = {{itemID = 9402, quantity = 1}}}, {reagents = {{itemID = 9403, quantity = 1}}}}}
    local cloth = {id = "legacy:spell:9404", learned = true, outputKind = "item", outputItemID = 9405,
        professionId = 197, professionName = "Tailoring", characterKey = actor, build = build, completeness = "complete",
        reagents = {{itemID = "9402", quantity = 2}}}
    local water = {id = 9406, learned = true, outputKind = "item", outputItemID = 9407, professionId = 171,
        characterKey = "another-character", build = build, completeness = "complete"}
    local cold = {id = 9408, learned = true, outputKind = "item", outputItemID = 9409, professionId = 171,
        characterKey = actor, build = build, completeness = "partial"}
    local previousBuild = {id = 9410, learned = true, outputKind = "item", outputItemID = 9411, professionId = 171,
        characterKey = actor, build = build - 1, completeness = "complete"}
    local store = {revision = 1, professions = {
        ["171"] = {id = 171, recipesById = {[chemistry.id] = chemistry, [water.id] = water,
            [cold.id] = cold, [previousBuild.id] = previousBuild}},
        ["197"] = {id = 197, recipesById = {[cloth.id] = cloth}},
    }}
    local altKey = "other-crafter"
    local function altRecipe(id, output, characterKey, interface)
        return {id = id, learned = true, outputKind = "item", outputItemID = output, professionId = 333,
            professionName = "Enchanting", characterKey = characterKey, build = interface, completeness = "complete"}
    end
    local enchant = altRecipe(9412, 9413, altKey, build)
    enchant.reagents = {{itemID = 9402, quantity = 1}}
    enchant.reagentChoices = {{reagents = {{itemID = 9414, quantity = 1}}}}
    local alias = altRecipe(9415, 9416, altKey, build)
    local foreign = altRecipe(9417, 9418, actor, build)
    local retired = altRecipe(9419, 9420, altKey, build)
    retired.learned = false
    local unobserved = altRecipe(9421, 9422, altKey, build)
    local obsolete = altRecipe(9423, 9424, altKey, build - 1)
    local altStore = {professions = {
        [333] = {observed = true, recipesById = {[enchant.id] = enchant, [alias.id] = alias,
            [foreign.id] = foreign, [retired.id] = retired}, classicRecipeAliases = {[alias.id] = enchant.id}},
        [444] = {recipesById = {[unobserved.id] = unobserved}},
    }}
    local db = {catalog = {characters = {[actor] = {builds = {[build] = store}},
        [altKey] = {builds = {[build] = altStore, [build - 1] = {professions = {
            [333] = {observed = true, recipesById = {[obsolete.id] = obsolete}},
        }}}},
    }}}
    local owner = {L = namespace.L, state = {characterKey = actor, build = build, catalogBuildStore = store, db = db}}
    assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", owner)
    local catalog = owner.Catalog
    local index = catalog.GetStorageProfessionIndex()
    assert(index == catalog.GetStorageProfessionIndex(), "repeat reads reuse the account index")
    assert(index[9401][171] == "Alchemy" and index[9402][171] == "Alchemy" and index[9402][197] == "Tailoring")
    assert(index[9403][171] == "Alchemy" and index[9405][197] == "Tailoring",
        "alternate reagent choices and verified legacy observations join the same index")
    assert(index[9407] == nil and index[9409] == nil and index[9411] == nil,
        "foreign, partial and cross-build evidence cannot supply an association")
    assert(index[9413][333] == "Enchanting" and index[9414][333] == "Enchanting" and index[9402][333] == "Enchanting",
        "saved alt observations add outputs, shared reagents and alternate inputs")
    assert(not index[9416] and not index[9418] and not index[9420] and not index[9422] and not index[9424],
        "duplicate aliases, misattributed, retired, unobserved and stale interface records are excluded")
    assert(not catalog.Snapshot().recipesById[enchant.id] and not catalog.Snapshot().byOutput[9413],
        "storage classification cannot promote an alt recipe into local crafting")
    assert(altStore.professions[333].recipesById[enchant.id] == enchant and altStore.revision == nil,
        "reading alt storage evidence does not write into saved recipes")
    chemistry.learned, store.revision = false, store.revision + 1
    local refreshed = catalog.GetStorageProfessionIndex()
    assert(refreshed ~= index and not refreshed[9403] and refreshed[9402][197] == "Tailoring"
        and refreshed[9402][333] == "Enchanting")
    db.catalog.characters = {}
    local replaced = catalog.GetStorageProfessionIndex()
    assert(replaced ~= refreshed and not replaced[9413] and replaced[9402][197] == "Tailoring",
        "replacing the saved catalog invalidates alt evidence even when the current character's store is stable")
end
