local unpackArgs = unpack or table.unpack
local clock, timers, handlers = 100, {}, {}
GetTime = function() return clock end
GetServerTime = function() return 100000 + math.floor(clock) end
C_Timer = {After = function(delay, fn) timers[#timers + 1] = {at = clock + delay, callback = fn} end}
local function flush()
    local remaining = {}
    for _, timer in ipairs(timers) do
        if timer.at <= clock then timer.callback()
        else remaining[#remaining + 1] = timer end
    end
    timers = remaining
end

CreateFrame = function()
    return {RegisterEvent = function() end, SetScript = function(frame, _, fn) handlers[#handlers + 1] = {frame, fn} end}
end
local function dispatch(event, ...)
    for _, handler in ipairs(handlers) do handler[2](handler[1], event, ...) end
end

hooksecurefunc = function(object, method, callback)
    if type(object) == "string" then object, method, callback = _G, object, method end
    local original = assert(object[method])
    object[method] = function(...)
        original(...)
        callback(...)
    end
end

local actor, casting, foreign = "player-one"
UnitGUID = function() return actor end
UnitCastingInfo = function() if casting then return unpackArgs(casting, 1, 9) end end
local tradeskill, modernPage = {}, {}
TradeSkillFrame = tradeskill
TradeSkillFrame.IsVisible = function() return true end
modernPage.IsVisible = function() return true end
ProfessionsFrame = {CraftingPage = modernPage, IsVisible = function() return true end}
GetTradeSkillSelectionIndex = function() return 7 end
local selectedFish = {itemID = 440, guid = "Item-selected", bag = 0,
    IsBagAndSlot = function() return true end, GetBagAndSlot = function(self) return self.bag, 1 end}
local selectedFishMixin = {GetItemID = function() return selectedFish.itemID end,
    GetItemGUID = function() return selectedFish.guid end}
local transactionRecipeID = 445127
modernPage.SchematicForm = {
    GetRecipeInfo = function() return {recipeID = 445127, learned = true, isSalvageRecipe = true} end,
    GetTransaction = function() return {GetRecipeID = function() return transactionRecipeID end,
        GetSalvageAllocation = function() return selectedFishMixin end} end,
    recipeSchematic = {recipeID = 445127, quantityMin = 5, quantityMax = 5},
}
C_Item = {GetItemID = function(item) assert(item ~= selectedFishMixin); return item.itemID end,
    GetItemGUID = function(item) return item.guid end,
    GetItemLink = function(item) return "item:" .. item.itemID end,
    GetItemNameByID = function(id) return ({[440] = "Fish", [441] = "Other fish", [450] = "Fillet"})[id] end}
C_CurrencyInfo = {GetCurrencyInfo = function() return {name = "Recycling tokens"} end}
local craftCalls = 0
DoTradeSkill = function() craftCalls = craftCalls + 1 end
C_TradeSkillUI = {
    CraftRecipe = function() craftCalls = craftCalls + 1 end,
    CraftSalvage = function() craftCalls = craftCalls + 1 end,
    GetRecipeQualityItemIDs = function() return {4567, 4568} end,
}

local observations, salvage, variable = {}, {}, {}
local selectedVariable, variableProfession, legacyLivingRecipe, cookingObservation, draenorObservation
local leveledObservation, firstLevelObservation, sameItemLevelObservation, leveledQualityObservation
local FC = {target = "forever"}
assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", FC)
local variableOutput = FC.CraftOutput
FC.Catalog = {
    IsForeignSession = function() return foreign end,
    GetNativePrioritySelection = function(page)
        if page == tradeskill then
            if legacyLivingRecipe then return 171, legacyLivingRecipe end
            return 197, {id = "legacy:cloth", name = "Cloth", outputKind = "item", outputItemID = 1234}
        end
        if page == modernPage then
            if selectedVariable then return variableProfession, selectedVariable end
            return 197, {id = 56005, name = "Bolt", outputKind = "item", outputItemID = 4567}
        end
    end,
    RecordCraftOutput = function(...) observations[#observations + 1] = {...} end,
    RecordSalvageOutput = function(...) salvage[#salvage + 1] = {...} end,
    RecordVariableCraftOutput = function(...) variable[#variable + 1] = {...} end,
}
FC.Execution = {ParseCreatedItem = function(text) if text == "created cloth" then return 1234, 3 end end}
assert(loadfile("FluxCraft/CraftOutputReceipts.lua"))("FluxLogistics", FC)

local function sent(guid, spellID) dispatch("UNIT_SPELLCAST_SENT", "player", "", guid, spellID) end
local function start(guid, spellID, name)
    casting = {name, name, 1, clock * 1000, (clock + 2) * 1000, true, guid, false, spellID}
    dispatch("UNIT_SPELLCAST_START", "player", guid, spellID)
end
local function finish(guid, spellID)
    casting = nil
    dispatch("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
end
local function result(id, quantity, itemID, extra, itemGUID, multicraft, quality, hyperlink)
    dispatch("TRADE_SKILL_ITEM_CRAFTED_RESULT", {operationID = id, quantity = quantity, itemID = itemID or 4567,
        bonusCraft = extra, itemGUID = itemGUID, multicraft = multicraft, craftingQuality = quality,
        hyperlink = hyperlink})
end
local function chat(line, message, sender)
    dispatch("CHAT_MSG_LOOT", message or "created cloth", "", "", "", "", "", 0, 0, "", 0, line, sender or actor)
end

sent("retail-1", 56005)
dispatch("TRADE_SKILL_CRAFT_BEGIN", 56005)
C_TradeSkillUI.CraftRecipe(56005, 1)
result(1, 50, 4567, true)
result(1, 4, 4568)
finish("retail-wrong", 56005)
flush()
assert(#observations == 0, "another cast GUID must not qualify the result")
finish("retail-1", 56005)
flush()
assert(#observations == 1 and observations[1][1] == 56005 and observations[1][2] == 4567
    and observations[1][3] == 4568 and observations[1][4] == 4, "record the actual quality variant and quantity")

C_TradeSkillUI.CraftRecipe(56005, 1)
sent("retail-2", 56005)
dispatch("TRADE_SKILL_CRAFT_BEGIN", 56005)
result(1, 4, 4568)
result(2, 2)
result(2, 2)
finish("retail-2", 56005)
flush()
assert(#observations == 2 and observations[2][4] == 2, "ignore stale and duplicate operation receipts")

for _, cast in ipairs({{count = 2}, {count = 1, order = 42}, {count = 1, foreign = true}}) do
    foreign = cast.foreign
    C_TradeSkillUI.CraftRecipe(56005, cast.count, nil, nil, cast.order)
    sent("excluded", 56005)
    dispatch("TRADE_SKILL_CRAFT_BEGIN", 56005)
    result(3, 5)
    finish("excluded", 56005)
    dispatch("TRADE_SKILL_CLOSE")
    flush()
end
foreign = nil
assert(#observations == 2, "batches, orders and foreign books cannot create personal per-craft observations")

DoTradeSkill(7, 1)
start("classic-1", 18560, "Cloth")
chat(11, "looted cloth")
chat(12, "created cloth", "other-player")
chat(13)
finish("classic-1", 18560)
flush()
assert(#observations == 3 and observations[3][1] == "legacy:cloth" and observations[3][4] == 3,
    "a unique self-created receipt and matched spell-less selection establish the actual output")

DoTradeSkill(7, 1)
start("classic-2", 18560, "Cloth")
chat(14)
chat(15)
finish("classic-2", 18560)
flush()
DoTradeSkill(7, 1)
start("classic-3", 18560, "Cloth")
dispatch("UNIT_SPELLCAST_INTERRUPTED", "player", "classic-3", 18560)
finish("classic-3", 18560)
chat(16)
flush()
assert(#observations == 3 and craftCalls == 8, "ambiguous or interrupted operations are ignored")

local selectedRecipeID, selectedItemID, inputQuantity = FC.CraftOutputReceipts.GetSalvageSelection(modernPage.SchematicForm)
assert(selectedRecipeID == 445127 and selectedItemID == 440 and inputQuantity == 5)
transactionRecipeID = 430315
assert(not FC.CraftOutputReceipts.GetSalvageSelection(modernPage.SchematicForm), "reject a previous recipe's transaction")
transactionRecipeID = 445127
local previousFlux, capture = Flux, FC.InventoryAdapter.CaptureCraftCostStock
local carried, generation, provider, sourceGeneration, costReceipts = 20, 1, "test", 4, {}
Flux = {
    AcquisitionCosts = {GetIdentity = function(link) return link end, GetCurrentOwner = function() return actor end,
        RecordDisposition = function(receipt) costReceipts[#costReceipts + 1] = receipt end},
    Inventory = {Containers = {GetCarriedBagIDs = function() return {0} end}},
}
FC.InventoryAdapter.CaptureCraftCostStock = function(ids)
    assert(ids[440] == true and next(ids) == 440)
    return {[440] = {quantity = carried, identity = "item:440"}},
        {source = provider, sourceGeneration = sourceGeneration, bagGeneration = generation}
end
C_TradeSkillUI.CraftSalvage(445127, 1, selectedFish)
sent("salvage-1", 445127)
dispatch("TRADE_SKILL_CRAFT_BEGIN", 445127)
result(2, 2)
result(90, 8, 450)
result(90, 8, 450)
finish("salvage-1", 445127)
carried, generation = 15, 2
clock = clock + 0.20
dispatch("TRADE_SKILL_CURRENCY_REWARD_RESULT", {operationID = 90, currencyID = 451, quantity = 2})
dispatch("TRADE_SKILL_CURRENCY_REWARD_RESULT", {operationID = 90, currencyID = 452, quantity = 5, firstCraftReward = true})
clock = clock + 0.25
flush()
assert(#salvage == 0, "give later rows time to arrive for the same operation")
clock = clock + 0.50
flush()
assert(#salvage == 1 and salvage[1][1] == 445127 and salvage[1][2] == 440 and #salvage[1][3] == 2
    and salvage[1][3][1].quantity == 8 and salvage[1][3][2].kind == "currency" and salvage[1][3][2].quantity == 2)

C_TradeSkillUI.CraftSalvage(445127, 1, {itemID = 440, guid = "Item-other"})
sent("salvage-wrong", 445127)
dispatch("TRADE_SKILL_CRAFT_BEGIN", 445127)
result(91, 4, 450)
finish("salvage-wrong", 445127)
clock = clock + 1
flush()
assert(#salvage == 1, "the submitted target must match the personal schematic selection")
assert(#costReceipts == 1 and costReceipts[1].id == "salvage:player-one:salvage-1"
    and costReceipts[1].quantity == 5 and costReceipts[1].identity == "item:440"
    and costReceipts[1].source == "salvage" and costReceipts[1].confirmed)

local function settleSalvage(operation, outcome)
    local castGUID = "salvage-" .. operation
    C_TradeSkillUI.CraftSalvage(445127, 1, selectedFish)
    sent(castGUID, 445127)
    dispatch("TRADE_SKILL_CRAFT_BEGIN", 445127)
    result(operation, 4, 450)
    finish(castGUID, 445127)
    outcome()
    clock = clock + 1
    flush()
end

settleSalvage(90, function() end)
assert(#costReceipts == 1 and #salvage == 1, "a replayed native operation does not debit again")
clock = clock + 5
flush()
settleSalvage(92, function() carried, generation = 11, 3 end)
assert(#costReceipts == 1 and #salvage == 2, "a different bag delta does not establish consumed quantity")
settleSalvage(93, function() carried, generation, sourceGeneration = 6, 4, 5 end)
assert(#costReceipts == 1 and #salvage == 3, "a changed inventory source generation prevents attribution")
settleSalvage(94, function() carried = 1 end)
assert(#costReceipts == 1 and #salvage == 4, "a delta without a fresh bag publication cannot be attributed")
carried, selectedFish.bag = 5, 6
settleSalvage(95, function() carried, generation = 0, 5 end)
assert(#costReceipts == 1 and #salvage == 5, "a non-carried target cannot debit carried lots")
selectedFish.bag, carried = 0, 5
settleSalvage(96, function() carried, generation = 0, 6 end)
assert(#costReceipts == 2 and #salvage == 6 and costReceipts[2].quantity == 5,
    "a fully consumed target can debit the last carried stack")
Flux, FC.InventoryAdapter.CaptureCraftCostStock = previousFlux, capture

do
    local spellID, scrollID = 1309973, 211780
    local scroll = {itemID = scrollID, guid = "Item-Comprehension"}
    local form, oldBuild, oldProvider = modernPage.SchematicForm, GetBuildInfo, FC.CraftOutputSalvage
    local oldInfo, oldSkillLine = C_TradeSkillUI.GetRecipeInfo, C_TradeSkillUI.IsRecipeInSkillLine
    local oldForeign, oldEnchantingTarget = foreign, FC.enchantingTarget
    foreign, FC.enchantingTarget = false, "forever"
    GetBuildInfo = function() return "1.60.1", "71139", "", 16001 end
    C_TradeSkillUI.GetRecipeInfo = function(id)
        if id == spellID then return {recipeID = spellID, learned = true, isSalvageRecipe = true} end
    end
    C_TradeSkillUI.IsRecipeInSkillLine = function(id, skill)
        return id == spellID and skill == 3012
    end
    local selection = {GetItemID = function() return scroll.itemID end, GetItemGUID = function() return scroll.guid end}
    modernPage.SchematicForm = {
        GetRecipeInfo = function() return C_TradeSkillUI.GetRecipeInfo(spellID) end,
        GetTransaction = function() return {GetRecipeID = function() return spellID end,
            GetSalvageAllocation = function() return selection end} end,
        recipeSchematic = {recipeID = spellID, quantityMax = 1},
    }
    assert(loadfile("FluxCraft/CraftOutputSalvage.lua"))("FluxLogistics", FC)
    assert(FC.CraftOutputSalvage.Read(spellID, scrollID).comprehension.inputQuantity == 1)
    local previous = #salvage
    local function comprehend(guid, operationID)
        C_TradeSkillUI.CraftSalvage(spellID, 1, scroll)
        sent(guid, spellID)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
        result(operationID, 1, 88001, nil, "Item-Book")
    end

    comprehend("forever-comprehend-close", 9201)
    finish("forever-comprehend-close", spellID)
    dispatch("TRADE_SKILL_CLOSE")
    clock = clock + 0.2
    result(9202, 99, 88002, nil, "Item-Foreign")
    result(9201, 1, 88001, nil, "Item-Book")
    result(9201, 2, 88003, nil, "Item-Late")
    clock = clock + 0.2
    flush()
    assert(#salvage == previous, "a late correlated Comprehension row extends the collection window")
    clock = clock + 0.5
    flush()
    local observed = salvage[previous + 1]
    assert(#salvage == previous + 1 and observed[1] == spellID and observed[2] == scrollID
        and #observed[3] == 2 and observed[3][1].id == 88001 and observed[3][1].quantity == 1
        and observed[3][2].id == 88003 and observed[3][2].quantity == 2,
        "an exact Forever Comprehension receipt survives closing with both correlated typed rows")

    comprehend("forever-comprehend-conflict", 9203)
    finish("forever-comprehend-conflict", spellID)
    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
    result(9203, 4, 88001, nil, "Item-Book")
    clock = clock + 1
    flush()
    assert(#salvage == previous + 1, "conflicting rows cannot replace the last exact scroll observation")

    comprehend("forever-comprehend-unfinished", 9204)
    dispatch("TRADE_SKILL_CLOSE")
    finish("forever-comprehend-unfinished", spellID)
    clock = clock + 1
    flush()
    assert(#salvage == previous + 1, "closing before cast success cannot publish a Comprehension receipt")
    foreign, FC.enchantingTarget = oldForeign, oldEnchantingTarget
    modernPage.SchematicForm, GetBuildInfo, FC.CraftOutputSalvage = form, oldBuild, oldProvider
    C_TradeSkillUI.GetRecipeInfo, C_TradeSkillUI.IsRecipeInSkillLine = oldInfo, oldSkillLine
end

do
    local spellID = 78866
    local oldMap, oldKnows = C_Map, IsPlayerSpell
    local mapID, mastered = 198, true
    C_Map = {GetBestMapForUnit = function() return mapID end}
    IsPlayerSpell = function(id) return id == 28672 and mastered end
    selectedVariable = {id = spellID, name = "Transmute: Living Elements", outputKind = "special", outputItemID = 54464}
    variableProfession = 171
    local function begin(guid)
        C_TradeSkillUI.CraftRecipe(spellID, 1)
        sent(guid, spellID)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
    end
    begin("living-1")
    mapID, mastered = 203, false
    result(201, 15, 54464)
    result(201, 20, 52329)
    result(201, 4, 52328, true)
    result(201, 4, 52328, true)
    finish("wrong-guid", spellID)
    clock = clock + 1
    flush()
    assert(#variable == 0, "the nominal item, input item, and wrong cast GUID cannot settle Living Elements")
    finish("living-1", spellID)
    clock = clock + 0.2
    result(201, 15, 52325)
    dispatch("TRADE_SKILL_CURRENCY_REWARD_RESULT", {operationID = 201, currencyID = 600, quantity = 50})
    clock = clock + 0.2
    flush()
    assert(#variable == 0, "same-operation outputs have time to arrive")
    clock = clock + 0.3
    flush()
    local outputs = assert(variable[1][2])
    assert(#variable == 1 and variable[1][1] == spellID and #outputs == 2
        and outputs[1].kind == "item" and outputs[1].id == 52325 and outputs[1].quantity == 15
        and outputs[2].kind == "item" and outputs[2].id == 52328 and outputs[2].quantity == 4,
        "the physical results are separate entries even when the schematic has a nominal output")
    assert(variable[1][4].mapID == 198 and variable[1][4].masteryActive == true,
        "the modern sample retains the map and mastery recorded at submission")

    selectedVariable.outputItemID = nil
    begin("living-2")
    result(201, 4, 52328) -- replay of the prior operation
    result(202, 7, 52326)
    finish("living-2", spellID)
    clock = clock + 0.5
    flush()
    assert(#variable == 2 and #variable[2][2] == 1 and variable[2][2][1].id == 52326
        and variable[2][2][1].quantity == 7, "an exact selection requires no nominal output item")

    begin("living-overlap")
    result(203, 15, 52327)
    result(204, 4, 52328)
    finish("living-overlap", spellID)
    clock = clock + 0.5
    flush()
    assert(#variable == 2, "different operation IDs cannot be merged under one cast")

    begin("living-placeholder")
    result(205, 15, 54464)
    result(0, 15, 52325)
    finish("living-placeholder", spellID)
    clock = clock + 6
    flush()
    assert(#variable == 2, "no receipt is saved without a real volatile item and a valid operation ID")
    selectedVariable = nil
    C_Map, IsPlayerSpell = oldMap, oldKnows
end

do
    local spellID, recipeID = 78866, "legacy:spell:78866"
    local name = "Transmute: Living Elements"
    FC.target = "classic"
    tradeskill.selectedSkill = 7
    legacyLivingRecipe = {id = recipeID, legacy = true, legacySpellID = spellID, name = name, outputKind = "special",
        professionId = 171}
    FC.CraftOutput = variableOutput
    local parse = FC.Execution.ParseCreatedItem
    local localizedLines = {createdFire = {52325, 15}, bonusFire = {52325, 4}, createdWater = {52326, 6},
        unrelated = {52329, 10}, placeholder = {54464, 15}, zero = {52328, 0}}
    FC.Execution.ParseCreatedItem = function(message)
        local line = localizedLines[message]
        if line then return unpackArgs(line) end
        return parse(message)
    end
    local oldUI, oldEmit = FC.UI, FC.Emit
    local oldMap, oldKnows = C_Map, IsPlayerSpell
    local mapID, mastered = 198, false
    C_Map = {GetBestMapForUnit = function() return mapID end}
    IsPlayerSpell = function(id) return id == 28672 and mastered end
    local context, confirmations = {}, {}
    FC.UI = {GetClassicRequirementContext = function(id)
        assert(id == recipeID, "the native receipt asks for the selected variable recipe's context")
        return context
    end}
    FC.Emit = function(_, signal, id, missing, token)
        if signal == "CLASSIC_REQUIREMENT_ATTEMPT" then
            assert(id == recipeID and missing == nil and token, "success evidence requires its original UI context")
            confirmations[#confirmations + 1] = token
        end
    end
    local function settleCast()
        clock = clock + 0.6
        flush()
    end

    sent("classic-living", spellID)
    DoTradeSkill(7, 1)
    mapID, mastered = 203, true
    start("classic-living", spellID, name)
    chat(30, "createdFire")
    chat(30, "createdFire")
    chat(31, "placeholder")
    chat(32, "unrelated")
    chat(33, "createdWater", "other-player")
    chat(34, "zero")
    chat(35, "received fire")
    result(206, 12, 52327) -- Classic observation uses created-item loot.
    clock = clock + 1.5
    flush()
    dispatch("UNIT_SPELLCAST_SUCCEEDED", "party1", "classic-living", spellID)
    assert(#variable == 2 and #confirmations == 0, "loot or a foreign cast alone cannot confirm the station")
    local submittedContext = context
    context = {}
    finish("classic-living", spellID)
    finish("classic-living", spellID)
    assert(#confirmations == 1 and confirmations[1] == submittedContext,
        "only the first exact success carries the station context captured at submission")
    clock = clock + 0.20
    chat(36, "bonusFire", "")
    clock = clock + 0.20
    chat(37, "createdWater")
    flush()
    assert(#variable == 2, "loot after cast completion extends the settling window")
    settleCast()
    local rows = variable[3] and variable[3][2]
    assert(#variable == 3 and variable[3][1] == spellID and #rows == 2
        and rows[1].kind == "item" and rows[1].id == 52325 and rows[1].quantity == 19
        and rows[2].id == 52326 and rows[2].quantity == 6 and #observations == 3,
        "combine distinct created lines by physical element and store them under the numeric spell without a fixed receipt")
    assert(variable[3][4].mapID == 198 and variable[3][4].masteryActive == false,
        "the Classic sample retains its submission context when the current player context changes")

    local currentContext = context
    context = nil
    DoTradeSkill(7, 1)
    sent("classic-living-replay", spellID)
    finish("classic-living-replay", spellID)
    chat(30, "createdFire")
    chat(38, "createdWater")
    settleCast()
    assert(#variable == 4 and #variable[4][2] == 1 and variable[4][2][1].id == 52326 and #confirmations == 1,
        "a prior line cannot seed another cast and fresh loot can arrive after a matched success")
    context = currentContext

    DoTradeSkill(7, 1)
    sent("classic-living-duplicate", spellID)
    chat(39, "createdFire")
    chat(39, "createdWater")
    finish("classic-living-duplicate", spellID)
    settleCast()
    local previouslyConfirmed = #confirmations

    DoTradeSkill(7, 1)
    sent("classic-living-mismatch", spellID)
    chat(40, "createdFire")
    finish("classic-living-other", spellID)
    finish("classic-living-mismatch", spellID)
    settleCast()
    assert(#confirmations == previouslyConfirmed,
        "a mismatched GUID cancels station evidence even if the original GUID returns")

    DoTradeSkill(7, 1)
    sent("classic-living-overlap", spellID)
    chat(41, "createdFire")
    finish("classic-living-overlap", spellID)
    sent("unrelated-cast", 18560)
    settleCast()
    assert(#confirmations == previouslyConfirmed + 1 and confirmations[#confirmations] == currentContext,
        "the exact cast confirms its station once without waiting for the output observation")
    previouslyConfirmed = #confirmations

    DoTradeSkill(7, 1)
    sent("classic-living-interrupted", spellID)
    chat(42, "createdFire")
    dispatch("UNIT_SPELLCAST_INTERRUPTED", "player", "classic-living-interrupted", spellID)
    finish("classic-living-interrupted", spellID)
    settleCast()

    for i, count in ipairs({2, 0, false, 1, 1}) do
        foreign = i == 4 and true or nil
        tradeskill.selectedSkill = i == 5 and 8 or 7
        DoTradeSkill(7, count or nil)
        sent("classic-living-unqualified", spellID)
        finish("classic-living-unqualified", spellID)
        chat(42 + i, "createdFire")
        dispatch("TRADE_SKILL_CLOSE")
        settleCast()
    end
    assert(#variable == 4, "ambiguous or interrupted casts, batches, implicit counts, foreign books and different selections produce no sample")
    assert(#confirmations == previouslyConfirmed,
        "interrupted or unqualified submissions do not emit any additional station evidence")
    FC.Execution.ParseCreatedItem, FC.target, legacyLivingRecipe = parse, "forever", nil
    FC.UI, FC.Emit = oldUI, oldEmit
    C_Map, IsPlayerSpell = oldMap, oldKnows
    foreign, tradeskill.selectedSkill = nil, 7
end

do
    local spellID = 169092
    FC.target, FC.CraftOutput = "retail", variableOutput
    selectedVariable = {id = spellID, name = "Temporal Crystal", outputKind = "special", outputItemID = 113588}
    variableProfession = 333
    local function begin(guid)
        C_TradeSkillUI.CraftRecipe(spellID, 1)
        sent(guid, spellID)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
    end
    local function settleCast()
        clock = clock + 0.6
        flush()
    end

    begin("temporal-fractured")
    result(301, 3, 113264, true) -- Air arrives before its main item.
    result(302, 8, 113261, true) -- A different operation cannot anchor.
    result(301, 6, 115504)
    result(301, 99, 52325)
    finish("temporal-fractured", spellID)
    settleCast()
    local outputs = assert(variable[5][2])
    assert(#variable == 5 and variable[5][1] == spellID and #outputs == 2
        and outputs[1].id == 113264 and outputs[1].quantity == 3
        and outputs[2].id == 115504 and outputs[2].quantity == 6,
        "a fractured-only result qualifies and keeps its same-operation early side item")

    begin("temporal-mixed")
    result(303, 1, 113588)
    result(304, 9, 113264, true)
    finish("temporal-mixed", spellID)
    result(303, 2, 115504)
    result(303, 5, 113261, true, "Item-fire-one")
    result(303, 5, 113261, true, "Item-fire-one")
    result(303, 2, 113261, true, "Item-fire-two")
    settleCast()
    outputs = assert(variable[6][2])
    assert(#variable == 6 and #outputs == 3 and outputs[1].id == 113261 and outputs[1].quantity == 7
        and outputs[2].id == 113588 and outputs[2].quantity == 1
        and outputs[3].id == 115504 and outputs[3].quantity == 2,
        "record mixed native results and count separate item stacks once each")

    begin("temporal-side-only")
    result(305, 1, 113261, true)
    result(305, 2, 113264, true)
    finish("temporal-side-only", spellID)
    clock = clock + 6
    flush()
    assert(#variable == 6, "side items alone cannot produce a receipt")

    variableProfession = 171
    begin("temporal-wrong-profession")
    result(306, 1, 113588)
    finish("temporal-wrong-profession", spellID)
    settleCast()
    assert(#variable == 6, "only the corresponding local profession can establish the variable recipe")
    FC.target, selectedVariable = "forever", nil
end

do
    local spellID, itemID = 1226200, 242304
    FC.target = "retail"
    selectedVariable = {id = spellID, name = "Spiced Biscuits", outputKind = "item", outputItemID = itemID}
    variableProfession = 185
    local rank, operationCalls, operationRecipe = 37, 0, spellID
    local getSkillOutput = variableOutput.GetSkillOutput
    local selectedReagents = {{reagent = {itemID = 265803}, dataSlotIndex = 1, quantity = 1}}
    variableOutput.GetSkillOutput = function(id, outputItemID)
        if id == spellID and outputItemID == itemID then return {skillLineID = 2908, rank = rank, maxRank = 100} end
    end
    C_TradeSkillUI.GetCraftingOperationInfo = function(id, reagents, allocationGUID, concentration)
        assert(id == spellID and reagents == selectedReagents and not allocationGUID and concentration == false)
        operationCalls = operationCalls + 1
        return {recipeID = operationRecipe, baseSkill = 37, bonusSkill = 15}
    end
    local function begin(guid, recipeLevel)
        C_TradeSkillUI.CraftRecipe(spellID, 1, selectedReagents, recipeLevel, nil, false)
        sent(guid, spellID)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
    end
    local count = #observations
    begin("cooking-1")
    rank = 38
    result(401, 3, itemID, nil, nil, 2)
    result(401, 3, itemID, nil, nil, 2)
    finish("cooking-1", spellID)
    flush()
    local first = assert(observations[count + 1])
    cookingObservation = first
    assert(#observations == count + 1 and first[4] == 5 and first[7].baseQuantity == 3 and first[7].multicraft == 2,
        "the typed event records base and multicraft totals once")
    assert(first[7].skill.rank == 37 and first[7].skill.maxRank == 100 and first[7].skill.skillLineID == 2908
        and first[7].skill.effectiveSkill == 52 and operationCalls == 1, "record the exact recipe's submission skill")

    begin("cooking-ranked", 1)
    result(401, 3, itemID, nil, nil, 2)
    result(402, 3, itemID, nil, nil, 0)
    finish("cooking-ranked", spellID)
    flush()
    local second = assert(observations[count + 2])
    assert(#observations == count + 2 and second[4] == 3 and second[7].skill.rank == 38
        and not second[7].skill.effectiveSkill and operationCalls == 1,
        "never borrow an unranked operation preview or replay an earlier operation")

    operationRecipe = spellID + 1
    begin("cooking-stale-operation")
    result(403, 4, itemID, nil, nil, 0)
    finish("cooking-stale-operation", spellID)
    flush()
    assert(observations[count + 3][7].skill.rank == 38 and not observations[count + 3][7].skill.effectiveSkill
        and operationCalls == 2, "ignore a mismatching operation preview")

    begin("cooking-invalid-count")
    result(404, 4, itemID, nil, nil, -1)
    finish("cooking-invalid-count", spellID)
    clock = clock + 6
    flush()
    assert(#observations == count + 3, "malformed bonus quantity cannot change the observed total")
    variableOutput.GetSkillOutput = getSkillOutput
    assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", FC)
    GetBuildInfo = function() return "12.1.7", "71138", "", 120107 end
    spellID, itemID, operationRecipe, variableProfession = 169080, 111366, 169080, 202
    selectedVariable = {id = spellID, name = "Gearspring Parts", outputKind = "item", outputItemID = itemID}
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
        assert(id == spellID)
        return {professionID = 2501, parentProfessionID = 202, skillLevel = 38, maxSkillLevel = 100}
    end
    begin("draenor-material")
    result(405, 9, itemID)
    finish("draenor-material", spellID)
    flush()
    draenorObservation = assert(observations[count + 4])
    assert(draenorObservation[4] == 9 and draenorObservation[7].skill.kind == "draenorMaterial"
        and draenorObservation[7].skill.rank == 38, "record the actual output and exact Draenor child rank")
    C_TradeSkillUI.GetProfessionInfoByRecipeID = nil
    variableOutput.GetSkillOutput, C_TradeSkillUI.GetCraftingOperationInfo = getSkillOutput, nil
    FC.target, selectedVariable = "forever", nil
end

do
    local spellID, canonical, levelResult = 310879, 173241, 173242
    local originalForm, originalEnum, originalProfessions = modernPage.SchematicForm, Enum, Professions
    local originalTooltip = C_TooltipInfo
    local selectedLevel = 2
    local applyingConcentration, qualityLinks = false, nil
    local modified = {}
    local function link(itemID, bonusID)
        return ("|Hitem:%d::::::::::::1:%d|h[Fixture Robe]|h"):format(itemID, bonusID)
    end
    local levelOneLink, levelTwoLink = link(canonical, 6601), link(levelResult, 6602)
    local levelTwoSameItemLink = link(canonical, 6602)
    local recipeInfo = {recipeID = spellID, name = "Fixture Robe", learned = true, unlockedRecipeLevel = 2,
        supportsQualities = false}
    Enum = {TradeskillRecipeType = {Item = 0}, TooltipDataType = {Item = 0},
        TradeskillSlotDataType = {Reagent = 0, ModifiedReagent = 1}}
    Professions = {InLocalCraftingMode = function() return true end}
    local function schematic(itemID, quantity)
        return {recipeID = spellID, outputItemID = itemID, quantityMin = quantity, quantityMax = quantity,
            recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false, reagentSlotSchematics = {}}
    end
    local base, leveled = schematic(canonical, 1), schematic(levelResult, 2)
    modernPage.SchematicForm = {
        GetCurrentRecipeLevel = function() return selectedLevel end,
        GetRecipeInfo = function() return recipeInfo end,
        recipeSchematic = leveled,
    }
    local form = modernPage.SchematicForm
    form.GetTransaction = function()
        return {GetRecipeID = function() return spellID end, GetRecipeSchematic = function() return form.recipeSchematic end,
            HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() end,
            HasMetAllRequirements = function() return true end, CreateReagentInfoTbl = function() return {} end,
            CreateCraftingReagentInfoTbl = function() return modified end,
            IsApplyingConcentration = function() return applyingConcentration end}
    end
    C_TooltipInfo = {GetRecipeResultItem = function(id, allocations, allocationGUID, level, override)
        assert(id == spellID and allocations == modified and allocationGUID == nil and level == selectedLevel)
        if qualityLinks then return qualityLinks[override or 721] end
        assert(override == nil)
        local itemID = form.recipeSchematic.outputItemID
        return {type = Enum.TooltipDataType.Item, id = itemID,
            hyperlink = level == 1 and levelOneLink or itemID == canonical and levelTwoSameItemLink or levelTwoLink}
    end}
    C_TradeSkillUI.GetRecipeSchematic = function(id, recraft, level)
        assert(id == spellID and recraft == false)
        return level == 2 and leveled or base
    end
    assert(loadfile("FluxCraft/CraftOutputModern.lua"))("FluxLogistics", FC)
    selectedVariable = {id = spellID, name = "Fixture Robe", outputKind = "special"}
    variableProfession = 197
    FC.Catalog.Get = function(id)
        return id == spellID and {id = id, outputKind = "item", outputItemID = canonical, learned = true}
    end
    local function cast(operation, submittedLevel, items, hyperlink, quality, concentrate)
        local guid = "exact-level-" .. operation
        applyingConcentration = concentrate == true
        C_TradeSkillUI.CraftRecipe(spellID, 1, modified, submittedLevel, nil, applyingConcentration)
        sent(guid, spellID)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
        for _, item in ipairs(items) do result(operation, 2, item, nil, nil, 0, quality, hyperlink) end
        finish(guid, spellID)
        flush()
        clock = clock + 6
        flush()
    end

    local count = #observations
    cast(9410, 2, {canonical, 4568})
    assert(#observations == count, "The canonical SKU and generic quality variants cannot settle a different level's result")
    cast(9411, 1, {levelResult}, levelTwoLink)
    cast(9412, nil, {levelResult}, levelTwoLink)
    recipeInfo.supportsQualities = true
    cast(9413, 2, {levelResult}, levelTwoLink)
    recipeInfo.supportsQualities = nil
    cast(9414, 2, {levelResult}, levelTwoLink)
    assert(#observations == count, "Unproven submitted levels and quality combinations do not create receipts")

    recipeInfo.supportsQualities = false
    cast(9415, 2, {levelResult}, "|cffffffff" .. levelTwoLink .. "|r")
    local saved = assert(observations[count + 1])
    assert(#observations == count + 1 and saved[1] == spellID and saved[2] == levelResult and saved[3] == levelResult
        and saved[4] == 2 and saved[7].recipeLevel == 2 and not saved[7].craftingQuality
        and saved[7].outputVariantKey == FC.InventoryAdapter.CraftVariantKey(levelResult, levelTwoLink),
        "A receipt identifies the actual linked item produced at the verified submitted level")
    leveledObservation = saved
    FC.Catalog.Get = nil
    local originalSelection = FC.Catalog.GetNativePrioritySelection
    FC.Catalog.GetNativePrioritySelection = function() end
    cast(9416, 2, {levelResult}, levelTwoLink)
    local inferred = assert(observations[count + 2])
    assert(inferred[2] == levelResult and inferred[3] == levelResult and inferred[7].recipeLevel == 2,
        "Exact native schematics can qualify a selected level that the planner excludes")
    FC.Catalog.GetNativePrioritySelection = originalSelection
    selectedLevel, modernPage.SchematicForm.recipeSchematic = 1, base
    cast(9417, 1, {canonical}, levelOneLink)
    local firstLevel = assert(observations[count + 3])
    assert(firstLevel[2] == canonical and firstLevel[3] == canonical and firstLevel[7].recipeLevel == 1
        and firstLevel[7].outputVariantKey == FC.InventoryAdapter.CraftVariantKey(canonical, levelOneLink),
        "The first selectable level has its own exact output link")
    firstLevelObservation = firstLevel

    selectedLevel, modernPage.SchematicForm.recipeSchematic = 2, leveled
    leveled.outputItemID = canonical
    cast(9418, 2, {canonical}, levelOneLink)
    cast(9419, 2, {canonical})
    cast(9420, 2, {canonical}, levelTwoSameItemLink, 2)
    assert(#observations == count + 3, "A same-ID wrong, missing, or contradictory native result cannot create a receipt")
    selectedVariable.outputKind, selectedVariable.outputItemID = "item", canonical
    recipeInfo.unlockedRecipeLevel = nil
    cast(9422, 1, {canonical}, levelTwoSameItemLink)
    assert(#observations == count + 3, "The displayed second level cannot fall back to a generic single receipt")
    recipeInfo.unlockedRecipeLevel = 2
    cast(9421, 2, {canonical}, levelTwoSameItemLink)
    sameItemLevelObservation = assert(observations[count + 4])
    assert(sameItemLevelObservation[2] == canonical and sameItemLevelObservation[7].recipeLevel == 2
        and sameItemLevelObservation[7].outputVariantKey == FC.InventoryAdapter.CraftVariantKey(canonical, levelTwoSameItemLink))

    local qualityOneLink, qualityTwoLink = link(canonical, 6711), link(levelResult, 6712)
    recipeInfo.supportsQualities, recipeInfo.qualityIDs = true, {721, 841}
    qualityLinks = {[721] = {type = 0, id = canonical, hyperlink = qualityOneLink},
        [841] = {type = 0, id = levelResult, hyperlink = qualityTwoLink}}
    local originalGetQuality = C_TradeSkillUI.GetItemCraftedQualityByItemInfo
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(hyperlink)
        if hyperlink == qualityOneLink then return 1 end
        if hyperlink == qualityTwoLink then return 2 end
    end
    cast(9423, 2, {levelResult}, qualityTwoLink)
    cast(9424, 2, {levelResult}, qualityTwoLink, 1)
    cast(9425, 2, {levelResult}, levelTwoLink, 2)
    cast(9426, 1, {levelResult}, qualityTwoLink, 2)
    assert(#observations == count + 4,
        "Exact recipe level and a matching typed quality and hyperlink are all needed for the combined receipt")
    cast(9427, 2, {levelResult}, qualityTwoLink, 2, true)
    leveledQualityObservation = assert(observations[count + 5])
    assert(leveledQualityObservation[2] == levelResult and leveledQualityObservation[3] == levelResult
        and leveledQualityObservation[7].recipeLevel == 2 and leveledQualityObservation[7].craftingQuality == 2
        and leveledQualityObservation[7].outputVariantKey == FC.InventoryAdapter.CraftVariantKey(levelResult, qualityTwoLink),
        "A confirmed concentrated result records the actual level and quality item independently of the default output")
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = originalGetQuality

    selectedVariable, FC.CraftOutputModern, C_TradeSkillUI.GetRecipeSchematic = nil, nil, nil
    modernPage.SchematicForm, Enum, Professions, C_TooltipInfo = originalForm, originalEnum, originalProfessions, originalTooltip
end

do
    local previousRecord = FC.Catalog.RecordCraftOutput
    local primaryToken = {}
    FC.Catalog.RecordCraftOutput = function(...)
        previousRecord(...)
        return primaryToken
    end
    local function begin(guid)
        C_TradeSkillUI.CraftRecipe(56005, 1)
        sent(guid, 56005)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", 56005)
    end
    local function complete(guid)
        finish(guid, 56005)
        flush()
        return assert(observations[#observations])
    end
    local gearLink = "|Hitem:4567:20|h[Gear]|h"
    local variantLink = "|Hitem:4568|h[Other quality]|h"
    local linkRank = 3
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(link)
        if link == gearLink then return linkRank end
    end

    begin("typed-quality-gear")
    result(410, 1, 4567, nil, nil, 0, 3, gearLink)
    result(410, 1, 4567, nil, nil, 0)
    local gear = complete("typed-quality-gear")
    assert(gear[3] == 4567 and gear[4] == 1 and gear[7].craftingQuality == 3,
        "same-ID gear records its actual rank and a repeated packet can omit it")
    clock = clock + 0.1
    result(410, 1, 4600, true, "Item-side", 0, 5)
    clock = clock + 0.4
    flush()
    local enriched = assert(observations[#observations])
    assert(enriched ~= gear and enriched[5][1].id == 4600 and enriched[6] == primaryToken
        and enriched[7].craftingQuality == 3,
        "correlated supplemental output preserves the primary rank")

    linkRank = nil
    begin("typed-quality-no-link-cache")
    result(411, 2, 4568, nil, nil, 0, 2, variantLink)
    local variant = complete("typed-quality-no-link-cache")
    assert(variant[3] == 4568 and variant[7].craftingQuality == 2,
        "an exact variant's typed rank qualifies when the link lookup is unavailable")

    begin("typed-quality-wrong-item-link")
    result(412, 2, 4567, nil, nil, 0, 2, variantLink)
    local mismatch = complete("typed-quality-wrong-item-link")
    assert(mismatch[4] == 2 and not mismatch[7].craftingQuality,
        "a contradictory link cannot label the fixed item or erase its quantity")

    linkRank = 3
    begin("typed-quality-wrong-tiers")
    result(413, 1, 4567, nil, nil, 0, 2, gearLink)
    assert(not complete("typed-quality-wrong-tiers")[7].craftingQuality,
        "a native link rank contradicting the payload strips the optional annotation")

    begin("typed-quality-conflicting-replay")
    result(414, 1, 4567, nil, nil, 0, 2)
    result(414, 1, 4567, nil, nil, 0, 3)
    result(414, 1, 4567, nil, nil, 0, 2)
    local conflicting = complete("typed-quality-conflicting-replay")
    assert(conflicting[4] == 1 and not conflicting[7].craftingQuality,
        "two plausible ranks for one item and operation do not produce a quality claim")

    begin("typed-quality-from-event")
    result(415, 1, 4567, nil, nil, 0, 2)
    assert(complete("typed-quality-from-event")[7].craftingQuality == 2,
        "the attached typed rank can describe the primary without a loaded link")
    FC.Catalog.RecordCraftOutput = previousRecord
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = nil
end

GetBuildInfo = function() return "1.60.1", "fixture", "", 16001 end
local selectedRecipe = FC.Catalog.GetNativePrioritySelection
for _, module in ipairs({"Locale", "CraftOutput", "Catalog"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local before = FC.Catalog.Snapshot()
FC.Catalog.RecordCraftOutput(unpackArgs(observations[1]))
local receipt = FC.Catalog.GetLastCraftOutput(56005, 4567)
assert(receipt.quantity == 4 and receipt.itemID == 4568 and receipt.at == GetServerTime())
assert(FC.CraftOutput.ObservationText(receipt) == "Last recorded craft: 4 produced")
FC.Catalog.RecordCraftOutput(unpackArgs(leveledObservation, 1, 7))
FC.Catalog.RecordCraftOutput(unpackArgs(firstLevelObservation, 1, 7))
FC.Catalog.RecordCraftOutput(unpackArgs(sameItemLevelObservation, 1, 7))
FC.Catalog.RecordCraftOutput(unpackArgs(leveledQualityObservation, 1, 7))
local leveledReceipt = assert(FC.Catalog.GetLastCraftOutput(310879, 173242, 2, leveledObservation[7].outputVariantKey))
local firstLevelReceipt = assert(FC.Catalog.GetLastCraftOutput(310879, 173241, 1, firstLevelObservation[7].outputVariantKey))
local sameItemLevelReceipt = assert(FC.Catalog.GetLastCraftOutput(310879, 173241, 2, sameItemLevelObservation[7].outputVariantKey))
local leveledQualityReceipt = assert(FC.Catalog.GetLastCraftOutput(310879, 173242, 2, leveledQualityObservation[7].outputVariantKey))
assert(leveledReceipt.outputItemID == 173242 and leveledReceipt.itemID == 173242
    and leveledReceipt.recipeLevel == 2 and leveledReceipt.quantity == 2
    and firstLevelReceipt.recipeLevel == 1 and sameItemLevelReceipt.recipeLevel == 2
    and leveledQualityReceipt.craftingQuality == 2 and not leveledReceipt.craftingQuality
    and not FC.Catalog.GetLastCraftOutput(310879, 173241, 2, firstLevelObservation[7].outputVariantKey)
    and not FC.Catalog.GetLastCraftOutput(310879, 173241)
    and not FC.Catalog.GetLastCraftOutput(310879, 173242),
    "The same-ID levels and a separate output ID each keep their own exact observation")
do
    local lookup = FC.Catalog.Get
    local flaskID = "legacy:spell:17637"
    local recipes = {[56005] = {learned = true, outputKind = "item", outputItemID = 4567},
        [flaskID] = {learned = true, outputKind = "item", outputItemID = 13512},
        [78866] = {learned = true, outputKind = "item", outputItemID = 54464}}
    FC.Catalog.Get = function(id) return recipes[id] end
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 7, 2)
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 1, 2)
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 6, 1)
    FC.Catalog.RecordNativeCraftBatch(56005, 9999, 50, 2)
    FC.Catalog.RecordNativeCraftBatch(flaskID, 13512, 9, 3)
    FC.Catalog.RecordNativeCraftBatch(78866, 54464, 30, 2)
    FC.Catalog.Get = lookup
    local batch = assert(FC.Catalog.GetLastNativeCraftBatch(56005, 4567))
    local flaskBatch = assert(FC.Catalog.GetLastNativeCraftBatch(flaskID, 13512))
    assert(batch.quantity == 7 and batch.casts == 2 and flaskBatch.quantity == 9 and flaskBatch.casts == 3
        and not FC.Catalog.GetLastNativeCraftBatch(56005, 9999) and not FC.Catalog.GetLastNativeCraftBatch(78866, 54464))
    assert(FC.Catalog.GetLastCraftOutput(56005, 4567) == receipt
        and FC.CraftOutput.ObservationText(receipt, batch) == "Last recorded craft: 4 produced\n"
            .. FC.L.craftOutputLastNativeBatch:format(7, 2)
        and FC.CraftOutput.ObservationText(nil, flaskBatch) == FC.L.craftOutputLastNativeBatch:format(9, 3),
        "verified native batches are displayed independently of a single-craft observation")

    local rows = {{kind = "item", id = 4568, quantity = 2, craftingQuality = 2},
        {kind = "item", id = 4569, quantity = 5, craftingQuality = 3}}
    FC.Catalog.Get = function(id) return recipes[id] end
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 7, 2, rows)
    local qualified = assert(FC.Catalog.GetLastNativeCraftBatch(56005, 4567))
    assert(qualified.outputs ~= rows and qualified.outputs[1].id == 4568 and qualified.outputs[1].craftingQuality == 2
        and qualified.outputs[2].id == 4569 and qualified.outputs[2].quantity == 5)
    local previousGetName = C_Item.GetItemNameByID
    C_Item.GetItemNameByID = function(id) if id == 4568 or id == 4569 then return "Crafted reagent" end end
    assert(FC.CraftOutput.ObservationText(nil, qualified) == FC.L.craftOutputLastNativeBatch:format(7, 2)
        .. "\n2 × Crafted reagent (quality 2)\n5 × Crafted reagent (quality 3)")
    C_Item.GetItemNameByID = previousGetName
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 8, 2, rows)
    rows[2] = rows[1]
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 4, 2, rows)
    FC.Catalog.Get = lookup
    assert(FC.Catalog.GetLastNativeCraftBatch(56005, 4567) == qualified
        and not FC.Catalog.GetLastNativeCraftBatch(56005, 4568),
        "bad breakdowns do not replace the exact recipe's batch or relabel its historical total as a single quality")

    local crafted = assert(FC.Catalog.RecordCraftOutput(56006, 4567, 4567, 2, nil, nil, {craftingQuality = 3}))
    local withSideReward = assert(FC.Catalog.RecordCraftOutput(56006, 4567, 4567, 2,
        {{kind = "item", id = 219150, quantity = 1}}, crafted))
    assert(withSideReward.craftingQuality == 3 and FC.CraftOutput.ObservationText(withSideReward):find(
        FC.L.craftOutputRecordedQuality:format(3), 1, true), "same-item quality survives the supplemental receipt")
end
FC.Catalog.RecordCraftOutput(unpackArgs(cookingObservation, 1, 7))
local cookingReceipt = assert(FC.Catalog.GetLastCraftOutput(1226200, 242304))
assert(cookingReceipt.quantity == 5 and cookingReceipt.baseQuantity == 3 and cookingReceipt.multicraft == 2
    and cookingReceipt.skill.rank == 37 and cookingReceipt.skill.effectiveSkill == 52,
    "persist actual Cooking quantities and their skill context independently")
FC.Catalog.RecordCraftOutput(unpackArgs(draenorObservation, 1, 7))
local draenorReceipt = assert(FC.Catalog.GetLastCraftOutput(169080, 111366))
assert(draenorReceipt.quantity == 9 and draenorReceipt.skill.kind == "draenorMaterial"
    and FC.CraftOutput.ObservationText(draenorReceipt):find(FC.L.craftOutputSampleDraenorRank:format(38, 100), 1, true))
assert(FC.Catalog.Snapshot() == before, "a result observation does not revise the planning catalog")
FC.Catalog.RecordSalvageOutput(unpackArgs(salvage[1]))
local sample = FC.Catalog.GetLastSalvageOutput(445127, 440)
local text = FC.CraftOutput.SalvageText(sample)
assert(text:find("Fish", 1, true) and text:find("8 × Fillet", 1, true)
    and text:find("2 × Recycling tokens", 1, true) and not FC.Catalog.GetLastSalvageOutput(445127, 441))
FC.Catalog.RecordVariableCraftOutput(variable[3][1], variable[3][2], nil, variable[3][4])
local classicVariable = assert(FC.Catalog.GetLastVariableCraftOutput(78866))
assert(#classicVariable.outputs == 2 and classicVariable.outputs[1].quantity == 19
    and not FC.Catalog.GetLastCraftOutput("legacy:spell:78866", 52325)
    and FC.Catalog.Snapshot() == before, "the variable observation is persisted without changing the catalog or fixed output")
local oldMap = C_Map
C_Map = {GetBestMapForUnit = function() return 249 end,
    GetMapInfo = function(id) return id == 198 and {name = "Mount Hyjal"} or {name = "Uldum"} end}
local contextualText = FC.CraftOutput.VariableObservationText(classicVariable)
assert(classicVariable.context.mapID == 198 and classicVariable.context.masteryActive == false
    and contextualText:find(FC.L.craftOutputVariableSampleLocation:format("Mount Hyjal"), 1, true)
    and not contextualText:find("Uldum", 1, true), "the saved sample displays its original map, independently of the current location")
C_Map = oldMap
FC.Catalog.RecordVariableCraftOutput(unpackArgs(variable[6]))
local temporalVariable = assert(FC.Catalog.GetLastVariableCraftOutput(169092))
assert(#temporalVariable.outputs == 3 and temporalVariable.outputs[1].id == 113261
    and temporalVariable.outputs[1].quantity == 7 and temporalVariable.outputs[2].id == 113588
    and temporalVariable.outputs[3].id == 115504 and not FC.Catalog.GetLastCraftOutput(169092, 113588),
    "persist one per-item aggregate for the actual variable recipe")
assert(not FC.Catalog.GetLastCraftOutput(56005, 9999))
actor = "player-two"
assert(not FC.Catalog.GetLastCraftOutput(56005, 4567), "receipts belong to their original character")
assert(not FC.Catalog.GetLastNativeCraftBatch(56005, 4567), "native batch receipts belong to their original character")
assert(not FC.Catalog.GetLastSalvageOutput(445127, 440), "salvage receipts belong to their original character")
assert(not FC.Catalog.GetLastVariableCraftOutput(78866), "variable receipts belong to their original character")
assert(not FC.Catalog.GetLastVariableCraftOutput(169092))

actor = "player-one"
FC.Catalog.GetNativePrioritySelection = selectedRecipe
local function beginPersonal(guid)
    C_TradeSkillUI.CraftRecipe(56005, 1)
    sent(guid, 56005)
    dispatch("TRADE_SKILL_CRAFT_BEGIN", 56005)
end
local function bonusItem(operation, id, quantity, guid, multicraft)
    dispatch("TRADE_SKILL_ITEM_CRAFTED_RESULT", {operationID = operation, itemID = id,
        quantity = quantity, bonusCraft = true, itemGUID = guid, multicraft = multicraft})
end
local function firstCraftCurrency(operation, id, quantity)
    dispatch("TRADE_SKILL_CURRENCY_REWARD_RESULT", {operationID = operation, currencyID = id,
        quantity = quantity, firstCraftReward = true})
end

beginPersonal("extra-101")
firstCraftCurrency(101, 501, 2)
firstCraftCurrency(102, 502, 99) -- same time, different operation
bonusItem(0, 504, 9)
result(101, 4, 4568, nil, nil, 1)
finish("extra-101", 56005)
flush()
local primary = assert(FC.Catalog.GetLastCraftOutput(56005, 4567))
assert(primary.quantity == 5 and primary.baseQuantity == 4 and primary.multicraft == 1
    and primary.itemID == 4568 and not primary.outputs)
clock = clock + 0.1
bonusItem(101, 503, 5, "new-bonus-item", 2)
bonusItem(101, 503, 5, "new-bonus-item", 2)
bonusItem(101, 4568, 99) -- same item as the annotated main result
bonusItem(101, 505, 3)
bonusItem(101, 505, 4) -- conflicting packets with no disambiguating GUID
result(101, 1, 508)
dispatch("TRADE_SKILL_CURRENCY_REWARD_RESULT", {operationID = 101, currencyID = 509, quantity = 6})
clock = clock + 0.5
flush()
local combined = assert(FC.Catalog.GetLastCraftOutput(56005, 4567))
assert(combined.quantity == 5 and combined.baseQuantity == 4 and combined.multicraft == 1
    and combined.itemID == 4568 and combined.at == primary.at)
assert(FC.Catalog.GetLastCraftOutput(56005, 4568) == combined, "the actual quality variant can retrieve its receipt")
assert(#combined.outputs == 4 and combined.outputs[1].kind == "item" and combined.outputs[1].id == 503
    and combined.outputs[1].quantity == 7 and not combined.outputs[1].firstCraftReward
    and combined.outputs[2].id == 508 and combined.outputs[2].quantity == 1
    and combined.outputs[3].kind == "currency" and combined.outputs[3].id == 509
    and combined.outputs[3].quantity == 6 and not combined.outputs[3].firstCraftReward
    and combined.outputs[4].kind == "currency" and combined.outputs[4].id == 501
    and combined.outputs[4].quantity == 2 and combined.outputs[4].firstCraftReward,
    "include exact same-operation extras in either arrival order without changing primary output")
assert(FC.Catalog.Snapshot() == before, "supplemental outcomes do not influence planner yield")
bonusItem(101, 506, 1)
clock = clock + 1
flush()
assert(FC.Catalog.GetLastCraftOutput(56005, 4567) == combined, "a late packet outside the observation window is ignored")

beginPersonal("extra-103")
result(103, 2)
finish("extra-103", 56005)
flush()
local earlier = assert(FC.Catalog.GetLastCraftOutput(56005, 4567))
bonusItem(103, 507, 1)
beginPersonal("extra-104")
result(101, 4, 4568) -- replay of a now older operation
result(104, 2)
finish("extra-104", 56005)
flush()
local latest = assert(FC.Catalog.GetLastCraftOutput(56005, 4567))
assert(latest ~= earlier and latest.quantity == 2 and latest.at == earlier.at)
clock = clock + 0.5
flush()
assert(FC.Catalog.GetLastCraftOutput(56005, 4567) == latest and not latest.outputs,
    "enriching an earlier craft cannot overwrite a newer identical craft")

do
    local form = modernPage.SchematicForm
    local oldInfo = form.GetRecipeInfo
    local normal = "|Hitem:4567:0:0:0:0:0:0:0:80:62:13:1:901|h[First quality]|h"
    local higher = "|Hitem:4567:0:0:0:0:0:0:0:80:62:13:1:902|h[Second quality]|h"
    local modified = "|Hitem:4567:0:0:0:0:0:0:0:80:62:13:2:902:710|h[Different modifier]|h"
    form.GetRecipeInfo = function() return {recipeID = 56005, learned = true, supportsQualities = true} end
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(link)
        if link == normal then return 1 end
        if link == higher or link == modified then return 2 end
    end
    local function craft(operation, rank, link, quantity, multicraft)
        local guid = "ranked-" .. operation
        beginPersonal(guid)
        result(operation, quantity, 4567, nil, nil, multicraft, rank, link)
        finish(guid, 56005)
        flush()
    end
    local function history(rank, link)
        return FC.Catalog.GetLastCraftOutput(56005, 4567, nil, link, rank)
    end
    craft(8701, 1, normal, 2, 0)
    bonusItem(8701, 503, 1)
    craft(8702, 2, higher, 3, 2)
    clock = clock + 1
    flush()
    local first, second = assert(history(1, normal)), assert(history(2, higher))
    assert(first.quantity == 2 and first.outputs[1].id == 503 and second.quantity == 5
        and second.baseQuantity == 3 and second.multicraft == 2 and not second.outputs,
        "the earlier rank keeps its own same-operation byproduct after a newer rank finished")
    craft(8703, 2, modified, 6, 0)
    assert(history(2, higher) == second and history(2, modified).quantity == 6 and not history(1, higher),
        "the same item and rank can have distinct exact receipts for different item modifiers")
    craft(8704, nil, higher, 7, 0)
    craft(8705, 2, nil, 8, 0)
    craft(8706, 2, normal, 9, 0)
    assert(history(1, normal) == first and history(2, higher) == second
        and FC.Catalog.GetLastCraftOutput(56005, 4567).quantity == 9,
        "missing or contradictory rank evidence leaves exact receipts intact")
    beginPersonal("ranked-conflicting-link")
    result(8707, 10, 4567, nil, nil, 0, 2, higher)
    result(8707, 10, 4567, nil, nil, 0, 2, modified)
    finish("ranked-conflicting-link", 56005)
    flush()
    assert(history(2, higher) == second and history(2, modified).quantity == 6,
        "conflicting links for one operation cannot refresh either exact variant")
    local get = FC.Catalog.Get
    local alias = "quality:56005:902"
    FC.Catalog.Get = function(id)
        if id == 56005 then return {learned = true, outputKind = "item", outputItemID = 4567} end
        if id == alias then return {recipeID = 56005, qualityID = 902, craftingQuality = 2,
            outputItemID = 4567, outputLink = modified} end
        return get(id)
    end
    local key = assert(FC.InventoryAdapter.CraftVariantKey(4567, higher))
    local fixedRows = {{kind = "item", id = 4567, quantity = 5, craftingQuality = 2}}
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 5, 2, fixedRows, nil, key, 2)
    local batch = assert(FC.Catalog.GetLastNativeCraftBatch(alias, 4567, nil, key))
    assert(batch.quantity == 5 and batch.craftingQuality == 2
        and FC.Catalog.GetLastCraftOutput(alias, 4567, nil, key) == second
        and FC.Catalog.GetLastCraftOutput(alias, 4567).quantity == 6
        and not FC.Catalog.GetLastCraftOutput(alias, 4567, nil, key, 1)
        and not FC.Catalog.GetLastNativeCraftBatch(56005, 4567, nil, higher, 1)
        and not FC.Catalog.GetLastNativeCraftBatch(alias, 4567),
        "an accepted alias can load its exact batch without borrowing history from another rank or modifier")
    FC.Catalog.RecordNativeCraftBatch(56005, 4567, 8, 2, {{kind = "item", id = 4567, quantity = 8,
        craftingQuality = 1}}, nil, key, 2)
    assert(FC.Catalog.GetLastNativeCraftBatch(alias, 4567, nil, key) == batch,
        "a saved exact batch requires matching native result rows")
    local otherItemKey = "item:4568:103"
    FC.Catalog.RecordNativeCraftBatch(56005, 4568, 2, 2,
        {{kind = "item", id = 4568, quantity = 2, craftingQuality = 2}}, nil, otherItemKey, 2)
    assert(FC.Catalog.GetLastNativeCraftBatch(56005, 4568, nil, otherItemKey, 2)
        and not FC.Catalog.GetLastNativeCraftBatch(alias, 4568, nil, otherItemKey),
        "an explicit link cannot select another item for a quality alias")

    local normalKey = assert(FC.InventoryAdapter.CraftVariantKey(4567, normal))
    local modifiedKey = assert(FC.InventoryAdapter.CraftVariantKey(4567, modified))
    local mixed = {{itemID = 4567, craftingQuality = 1, outputVariantKey = normalKey, quantity = 2, casts = 1},
        {itemID = 4567, craftingQuality = 2, outputVariantKey = key, quantity = 5, casts = 2},
        {itemID = 4567, craftingQuality = 2, outputVariantKey = modifiedKey, quantity = 3, casts = 1}}
    FC.Catalog.RecordNativeRankedBatch(56005, 4, mixed)
    local rankTwo = assert(FC.Catalog.GetLastNativeCraftBatch(alias, 4567, nil, key))
    local modifiedBatch = assert(FC.Catalog.GetLastNativeCraftBatch(alias, 4567))
    local rankOne = assert(FC.Catalog.GetLastNativeCraftBatch(56005, 4567, nil, normal, 1))
    assert(rankTwo.quantity == 5 and rankTwo.casts == 2 and rankTwo.batchQuantity == 10 and rankTwo.batchCasts == 4
        and modifiedBatch.quantity == 3 and modifiedBatch.casts == 1 and rankOne.quantity == 2 and rankOne.casts == 1
        and FC.CraftOutput.ObservationText(nil, modifiedBatch) == FC.L.craftOutputLastNativeVariantBatch:format(3, 10, 1, 4),
        "mixed batch history shows the selected variant's items and casts separately from the whole batch")
    FC.Catalog.RecordNativeRankedBatch(56005, 5, mixed)
    mixed[3].outputVariantKey = key
    FC.Catalog.RecordNativeRankedBatch(56005, 4, mixed)
    mixed[3].craftingQuality, mixed[3].outputVariantKey = nil, nil
    FC.Catalog.RecordNativeRankedBatch(56005, 4, mixed)
    assert(FC.Catalog.GetLastNativeCraftBatch(alias, 4567, nil, key) == rankTwo
        and FC.Catalog.GetLastNativeCraftBatch(alias, 4567) == modifiedBatch,
        "incomplete, duplicate, or unscoped groups cannot replace a previously verified batch")
    FC.Catalog.Get = get
    actor = "player-two"
    assert(not history(2, higher), "the exact rank observation belongs to the original crafter")
    actor = "player-one"
    form.GetRecipeInfo, C_TradeSkillUI.GetItemCraftedQualityByItemInfo = oldInfo, nil
end

do
    FC.target, FC.enchantingTarget = "retail", "retail"
    GetBuildInfo = function() return "12.1.7", "71138", "", 120107 end
    assert(loadfile("FluxCraft/CraftOutputModern.lua"))("FluxLogistics", FC)
    local potionSpell, potionItem, fleeting = 430591, 212239, 212945
    selectedVariable = {id = potionSpell, name = "Algari Mana Potion", outputKind = "item", outputItemID = potionItem}
    variableProfession = 171
    local nextReset = GetServerTime() + 60
    C_DateAndTime = {GetSecondsUntilDailyReset = function() return nextReset - GetServerTime() end}
    local function prepare(guid)
        C_TradeSkillUI.CraftRecipe(potionSpell, 1)
        sent(guid, potionSpell)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", potionSpell)
    end

    prepare("bulk-unrelated")
    bonusItem(801, fleeting, 5)
    result(802, 2, potionItem)
    finish("bulk-unrelated", potionSpell)
    flush()
    clock = clock + 1
    flush()
    assert(not FC.Catalog.GetDailySideOutput("potion"), "an unrelated operation cannot consume the observed daily perk")

    prepare("bulk-confirmed")
    bonusItem(803, fleeting, 5)
    result(803, 2, potionItem)
    finish("bulk-confirmed", potionSpell)
    flush()
    clock = clock + 1
    flush()
    local itemID, quantity = FC.Catalog.GetDailySideOutput("potion")
    local primaryPotion = assert(FC.Catalog.GetLastCraftOutput(potionSpell, potionItem))
    assert(itemID == fleeting and quantity == 5 and not FC.Catalog.GetDailySideOutput("flask")
        and primaryPotion.quantity == 2 and primaryPotion.outputs[1].id == fleeting,
        "verified Bulk Production is separate from the primary craft and the flask reset family")
    local buff = {dailySideOutput = "potion"}
    local observedText = FC.L.craftOutputDailyObserved:format(5, FC.L.item:format(fleeting))
    assert(FC.CraftOutput.BonusText(buff, true) == observedText and FC.CraftOutput.BonusText(buff, false) ~= observedText)
    actor = "player-two"
    assert(not FC.Catalog.GetDailySideOutput("potion"), "the current character cannot inherit an alt's observation")
    actor = "player-one"

    nextReset = GetServerTime() + 4
    prepare("bulk-crossed-reset")
    clock = clock + 4
    nextReset = nextReset + 86400
    result(804, 2, potionItem)
    bonusItem(804, fleeting, 5)
    finish("bulk-crossed-reset", potionSpell)
    flush()
    clock = clock + 1
    flush()
    assert(not FC.Catalog.GetDailySideOutput("potion"), "a craft that straddles reset proves no use in the new reset")
end

do
    assert(loadfile("FluxCraft/CraftOutputGems.lua"))("FluxLogistics", FC)
    local spellID, normalItem, perfectItem = 107657, 76528, 76594
    local recipe = {id = spellID, name = "Potent Tiger Opal", outputKind = "special", professionId = 755}
    selectedVariable, variableProfession = recipe, 755
    C_TradeSkillUI.CraftRecipe(spellID, 1)
    sent("perfect-retail", spellID)
    dispatch("TRADE_SKILL_CRAFT_BEGIN", spellID)
    result(900, 1, 76595)
    result(901, 1, perfectItem)
    finish("perfect-retail", spellID)
    clock = clock + 1
    flush()
    local perfect = assert(FC.Catalog.GetLastVariableCraftOutput(spellID))
    assert(#perfect.outputs == 1 and perfect.outputs[1].id == perfectItem
        and not FC.Catalog.GetLastCraftOutput(spellID, perfectItem),
        "Retail records the exact alternate item without promoting it to a fixed output")

    local ambiguousSpell, ambiguousNormal = 53832, 39905
    selectedVariable = {id = ambiguousSpell, name = "Delicate Bloodstone", outputKind = "special", professionId = 755}
    local function modernCut(castGUID, operation, itemID, quantity)
        C_TradeSkillUI.CraftRecipe(ambiguousSpell, 1)
        sent(castGUID, ambiguousSpell)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", ambiguousSpell)
        result(operation, quantity, itemID)
        finish(castGUID, ambiguousSpell)
        clock = clock + 1
        flush()
        clock = clock + 5
        flush()
        return FC.Catalog.GetLastVariableCraftOutput(ambiguousSpell)
    end
    assert(not modernCut("ambiguous-perfect-first", 902, 41433, 1), "An unverified Perfect item cannot establish the recipe's result")
    local normal = assert(modernCut("ambiguous-normal", 903, ambiguousNormal, 1))
    assert(#normal.outputs == 1 and normal.outputs[1].id == ambiguousNormal and normal.outputs[1].quantity == 1
        and not FC.Catalog.GetLastCraftOutput(ambiguousSpell, ambiguousNormal),
        "Retail records a verified normal cut without making it a fixed recipe output")
    local afterward = assert(modernCut("ambiguous-perfect-second", 904, 41434, 1))
    assert(afterward.at == normal.at and afterward.outputs[1].id == ambiguousNormal,
        "A later unverified alternate leaves the last verified cut unchanged")
    assert(modernCut("ambiguous-invalid-quantity", 905, ambiguousNormal, 2).at == normal.at,
        "Gem receipts still require exactly one item")

    FC.target, FC.enchantingTarget = "classic", "classic"
    GetBuildInfo = function() return "5.5.4", "70631", "", 50504 end
    local classic = {id = "legacy:spell:" .. spellID, name = recipe.name, outputKind = "special",
        professionId = 755, legacy = true, legacySpellID = spellID}
    FC.Catalog.GetNativePrioritySelection = function(page) if page == tradeskill then return 755, classic end end
    FC.Execution.ParseCreatedItem = function(message)
        if message == "normal cut" then return normalItem, 1 end
        if message == "perfect cut" then return perfectItem, 1 end
    end
    tradeskill.selectedSkill = 7
    DoTradeSkill(7, 1)
    sent("cut-classic", spellID)
    finish("cut-classic", spellID)
    chat(990, "perfect cut", "other-player")
    chat(991, "normal cut")
    clock = clock + 1
    flush()
    local classicResult = assert(FC.Catalog.GetLastVariableCraftOutput(spellID))
    assert(#classicResult.outputs == 1 and classicResult.outputs[1].id == normalItem,
        "Classic records the actual cut from the current character's matching created-item line")

    classic.id, classic.legacySpellID, classic.name = "legacy:spell:" .. ambiguousSpell, ambiguousSpell, "Delicate Bloodstone"
    FC.Execution.ParseCreatedItem = function(message)
        if message == "delicate normal" then return ambiguousNormal, 1 end
        if message == "delicate perfect" then return 41434, 1 end
    end
    DoTradeSkill(7, 1)
    sent("ambiguous-classic-normal", ambiguousSpell)
    finish("ambiguous-classic-normal", ambiguousSpell)
    chat(992, "delicate normal")
    clock = clock + 1
    flush()
    local classicNormal = assert(FC.Catalog.GetLastVariableCraftOutput(ambiguousSpell))
    assert(classicNormal.at > normal.at and #classicNormal.outputs == 1 and classicNormal.outputs[1].id == ambiguousNormal,
        "Classic records the verified normal item from a fresh single craft")
    DoTradeSkill(7, 1)
    sent("ambiguous-classic-perfect", ambiguousSpell)
    finish("ambiguous-classic-perfect", ambiguousSpell)
    chat(993, "delicate perfect")
    clock = clock + 6
    flush()
    assert(FC.Catalog.GetLastVariableCraftOutput(ambiguousSpell).at == classicNormal.at,
        "A Classic Perfect candidate does not become an exact recorded result")
end

do
    FC.target, FC.enchantingTarget = "retail", "retail"
    GetBuildInfo = function() return "12.1.7", "71138", "", 120107 end
    FC.Catalog.GetNativePrioritySelection = selectedRecipe
    assert(loadfile("FluxCraft/CraftOutputInscription.lua"))("FluxLogistics", FC)
    local function prepare(id, guid)
        selectedVariable = {id = id, name = "Variable Inscription output", outputKind = "special", professionId = 773}
        variableProfession = 773
        C_TradeSkillUI.CraftRecipe(id, 1)
        sent(guid, id)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", id)
    end
    prepare(64051, "ritual-book")
    result(1001, 1, 45854)
    result(1002, 1, 45852)
    finish("ritual-book", 64051)
    clock = clock + 1
    flush()
    local book = assert(FC.Catalog.GetLastVariableCraftOutput(64051))
    assert(book.outputs[1].id == 45852 and book.outputs[1].quantity == 1,
        "the recorded book is the crafted color, not the schematic alias")

    prepare(176513, "merchant-order")
    result(1003, 1, 118592, nil, "partial-one")
    result(1003, 1, 119096, nil, "partial-two")
    finish("merchant-order", 176513)
    clock = clock + 1
    flush()
    local order = assert(FC.Catalog.GetLastVariableCraftOutput(176513))
    assert(#order.outputs == 2 and order.outputs[1].id == 118592 and order.outputs[2].id == 119096)
    prepare(176513, "merchant-incomplete")
    result(1004, 1, 119101)
    finish("merchant-incomplete", 176513)
    clock = clock + 1
    flush()
    assert(FC.Catalog.GetLastVariableCraftOutput(176513).at == order.at,
        "an incomplete result leaves the previous exact two-fragment receipt")
end

do
    FC.target, FC.enchantingTarget = "classic", "classic"
    GetBuildInfo = function() return "5.5.4", "70631", "", 50504 end
    assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", FC)
    local recipe
    FC.Catalog.GetNativePrioritySelection = function(page)
        if page == tradeskill then return recipe.professionId, recipe end
    end
    local outputs = {dust = {34054, 7}, essence = {34055, 2}, hood = {90479, 1}}
    FC.Execution.ParseCreatedItem = function(message)
        local row = outputs[message]
        if row then return unpackArgs(row) end
    end
    local function craft(guid, id, profession)
        recipe = {id = "legacy:spell:" .. id, legacySpellID = id, legacy = true, outputKind = "special",
            name = guid, professionId = profession}
        DoTradeSkill(7, 1)
        sent(guid, id)
        finish(guid, id)
    end
    craft("shatter", 69412, 333)
    chat(1200, "dust")
    chat(1201, "essence")
    clock = clock + 1
    flush()
    local shatter = assert(FC.Catalog.GetLastVariableCraftOutput(69412))
    assert(#shatter.outputs == 2 and shatter.outputs[1].quantity == 7 and shatter.outputs[2].id == 34055)
    craft("rare hood", 125523, 197)
    chat(1202, "hood")
    clock = clock + 1
    flush()
    assert(FC.Catalog.GetLastVariableCraftOutput(125523).outputs[1].id == 90479
        and not FC.Catalog.GetLastCraftOutput(125523, 82397))
end

do
    FC.target, FC.enchantingTarget = "forever", "forever"
    local records = {}
    local recipe = {id = 56005, recipeID = 56005, name = "Bolt", outputKind = "item", outputItemID = 4567, learned = true}
    FC.Catalog.GetNativePrioritySelection = function(page)
        if page == modernPage then return 197, recipe end
    end
    FC.Catalog.IsForeignSession = function() return foreign end
    FC.Catalog.RecordCraftOutput = function(...) records[#records + 1] = {...} end
    C_TradeSkillUI.IsDataSourceChanging = function() return false end
    C_TradeSkillUI.GetRecipeInfo = function(id) if id == recipe.id then return recipe end end
    foreign = false
    dispatch("PLAYER_ENTERING_WORLD")

    local function begin(guid)
        C_TradeSkillUI.CraftRecipe(recipe.id, 1)
        sent(guid, recipe.id)
        dispatch("TRADE_SKILL_CRAFT_BEGIN", recipe.id)
    end
    begin("completed-before-close")
    result(2001, 3)
    finish("completed-before-close", recipe.id)
    dispatch("TRADE_SKILL_CLOSE")
    assert(#records == 0, "the proven receipt still settles on its original timer")
    flush()
    assert(#records == 1 and records[1][1] == recipe.id and records[1][4] == 3,
        "closing the panel must preserve an already matched cast and item result")

    begin("completed-before-switch")
    result(2002, 4)
    finish("completed-before-switch", recipe.id)
    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
    foreign = true
    result(2002, 99)
    foreign = false
    begin("next-cast")
    result(2002, 99)
    result(2003, 5)
    finish("next-cast", recipe.id)
    local newSettlement = table.remove(timers)
    assert(newSettlement.at == clock)
    newSettlement.callback()
    flush()
    assert(#records == 3 and records[2][4] == 4 and records[3][4] == 5,
        "source changes keep the captured result and prevent its replay from claiming the subsequent cast")

    begin("incomplete-before-close")
    result(2004, 6)
    dispatch("TRADE_SKILL_CLOSE")
    finish("incomplete-before-close", recipe.id)
    flush()
    assert(#records == 3, "an unconfirmed cast must not publish after closing")

    begin("completed-before-world-change")
    result(2005, 6)
    finish("completed-before-world-change", recipe.id)
    dispatch("TRADE_SKILL_CLOSE")
    dispatch("PLAYER_ENTERING_WORLD")
    flush()
    assert(#records == 3, "detached receipts must not cross a world-entry reset")
end

print("personal craft, variable-output, targeted salvage, and daily side-output receipts passed")
