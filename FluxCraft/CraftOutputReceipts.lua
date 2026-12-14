local _, FC = ...
if FC.disabled and not FC.enchantingTarget or not CreateFrame or not hooksecurefunc
    or not (C_Timer and C_Timer.After and GetTime) then return end

local Receipts = {}
FC.CraftOutputReceipts = Receipts
local pending, latestBegin, latestSent, hookedLegacy
local modernHooks = setmetatable({}, {__mode = "k"})
local lastClassicReceipt
local seenClassicVariableLines, classicVariableLineOrder = {}, {}
local finishedModern, detachedModern, detachedComprehension = {}, {}, {}
local seenOperations, operationOrder = {}, {}
local receiptGrace = 5
local resultIdleTime = 0.35
local maximumExtraResults = 24
local livingElements = 78866
local legacyLivingElements = "legacy:spell:" .. livingElements

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function positive(value)
    return safe(value) and type(value) == "number" and value >= 1 and value < math.huge and value % 1 == 0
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

local function ownsSession()
    local catalog = FC.Catalog
    local api = C_TradeSkillUI
    return catalog and not catalog.IsForeignSession()
        and (not (api and api.IsDataSourceChanging) or call(api, "IsDataSourceChanging") == false)
end

local function expire(attempt, delay)
    local marker = {}
    attempt.expiry = marker
    C_Timer.After(delay, function()
        if pending == attempt and attempt.expiry == marker then pending = nil end
    end)
end

local function markOperation(id)
    if seenOperations[id] then return end
    seenOperations[id] = true
    operationOrder[#operationOrder + 1] = id
    if #operationOrder > 32 then seenOperations[table.remove(operationOrder, 1)] = nil end
end

local function saveRankedReceipt(attempt, outputs, previous)
    local details = attempt.rankedReceiptDetails
    if details then
        return FC.Catalog.RecordCraftOutput(attempt.recipeID, attempt.resultItemID, attempt.resultItemID,
            attempt.quantity, outputs, previous, details)
    end
end

local function finishModern(attempt, primary, ranked)
    if not primary and not ranked then return end
    local id = attempt.receiptID
    local modern = FC.CraftOutputModern
    local dailyReset = attempt.dailyReset
    if dailyReset and (not modern or not modern.IsSameDailyReset(dailyReset)) then dailyReset = nil end
    finishedModern[id] = attempt
    attempt.extraReceivedAt = GetTime()
    local deadline = attempt.extraReceivedAt + receiptGrace
    local function saveExtraResults()
        if finishedModern[id] ~= attempt then return end
        local now = GetTime()
        local remaining = math.min(deadline, attempt.extraReceivedAt + resultIdleTime) - now
        if remaining > 0 then C_Timer.After(remaining, saveExtraResults); return end
        finishedModern[id] = nil
        local rows = attempt.extras[id]
        if not rows then return end
        local outputs = {}
        for _, row in pairs(rows) do if row then outputs[#outputs + 1] = row end end
        if #outputs == 0 then return end
        table.sort(outputs, function(a, b)
            if a.firstCraftReward ~= b.firstCraftReward then return not a.firstCraftReward end
            if a.kind ~= b.kind then return a.kind == "item" end
            if a.id ~= b.id then return a.id < b.id end
            return a.quantity < b.quantity
        end)
        if dailyReset and FC.Catalog.RecordDailySideOutput then
            FC.Catalog.RecordDailySideOutput(attempt.recipeID, outputs, dailyReset)
        end
        if primary then
            FC.Catalog.RecordCraftOutput(attempt.recipeID, attempt.outputItemID, attempt.resultItemID, attempt.quantity,
                outputs, primary, attempt.receiptDetails)
        end
        if ranked then saveRankedReceipt(attempt, outputs, ranked) end
    end
    C_Timer.After(resultIdleTime, saveExtraResults)
end

local function recordVariableTotals(recipeID, totals, context)
    local outputs = {}
    for id, quantity in pairs(totals) do
        outputs[#outputs + 1] = {kind = "item", id = id, quantity = quantity}
    end
    table.sort(outputs, function(a, b) return a.id < b.id end)
    FC.Catalog.RecordVariableCraftOutput(recipeID, outputs, nil, context)
end

local function settleClassicVariable(attempt)
    if not (attempt.succeeded and attempt.receivedAt) or attempt.settling then return end
    attempt.settling = true
    local function saveSample()
        if pending ~= attempt then return end
        local remaining = attempt.receivedAt + resultIdleTime - GetTime()
        if remaining > 0 then C_Timer.After(remaining, saveSample); return end
        pending = nil
        recordVariableTotals(attempt.spellID, attempt.totals, attempt.variableContext)
    end
    C_Timer.After(resultIdleTime, saveSample)
end

local function recordSettled(attempt)
    if attempt.mode == "modern" then markOperation(attempt.receiptID)
    else lastClassicReceipt = attempt.receiptID end
    local receipt = FC.Catalog.RecordCraftOutput(attempt.recipeID, attempt.outputItemID, attempt.resultItemID,
        attempt.quantity, nil, nil, attempt.receiptDetails)
    if attempt.mode == "modern" then
        local key = not attempt.qualityConflict and attempt.rankedVariantKey
        local details = attempt.receiptDetails
        if key and details and details.craftingQuality then
            attempt.rankedReceiptDetails = {baseQuantity = details.baseQuantity, multicraft = details.multicraft,
                skill = details.skill, craftingQuality = details.craftingQuality, outputVariantKey = key}
        end
        finishModern(attempt, receipt, saveRankedReceipt(attempt))
    end
end

local function reconcileSalvageCost(attempt)
    local stock = attempt.costStock
    if not (stock and type(attempt.guid) == "string" and attempt.guid ~= "" and ownsSession()) then return end
    local flux = rawget(_G, "Flux")
    local costs = flux and flux.AcquisitionCosts
    if costs ~= stock.ledger or costs.GetCurrentOwner() ~= stock.owner then return end
    local counts, status = FC.InventoryAdapter.CaptureCraftCostStock(stock.ids)
    if not (counts and status.source ~= "none" and status.source == stock.source
        and status.sourceGeneration == stock.sourceGeneration and status.bagGeneration > stock.bagGeneration) then return end
    local remaining = counts[attempt.inputItemID]
    if remaining.mixed or (remaining.quantity > 0 and remaining.identity ~= stock.identity)
        or stock.before - remaining.quantity ~= stock.quantity then return end
    costs.RecordDisposition({id = "salvage:" .. stock.owner .. ":" .. attempt.guid, owner = stock.owner,
        identity = stock.identity, quantity = stock.quantity, at = GetServerTime(), confirmed = true, source = "salvage"})
end

local function settle(attempt)
    if attempt.mode == "classic-variable" then return settleClassicVariable(attempt) end
    if not (attempt.receiptID and attempt.succeeded and (attempt.mode == "classic" or attempt.began)) then return end
    if attempt.mode == "salvage" or attempt.mode == "variable" then
        if attempt.settling then return end
        attempt.settling = true
        local function saveSample()
            local current = pending == attempt
            local detached = detachedComprehension[attempt.receiptID] == attempt
            if not current and not detached then return end
            local idle = GetTime() - attempt.receivedAt
            if idle < resultIdleTime then C_Timer.After(resultIdleTime - idle, saveSample); return end
            if current then pending = nil end
            if detached then detachedComprehension[attempt.receiptID] = nil end
            markOperation(attempt.receiptID)
            if attempt.mode == "variable" then
                local totals = {}
                for _, row in ipairs(attempt.outputs) do
                    totals[row.id] = (totals[row.id] or 0) + row.quantity
                end
                recordVariableTotals(attempt.recipeID, totals, attempt.variableContext)
            else
                FC.Catalog.RecordSalvageOutput(attempt.recipeID, attempt.inputItemID, attempt.outputs)
                reconcileSalvageCost(attempt)
            end
        end
        C_Timer.After(resultIdleTime, saveSample)
        return
    end
    if attempt.settling then return end
    attempt.settling = true
    C_Timer.After(0, function()
        local current = pending == attempt
        if not current and attempt.detachedQueue ~= detachedModern then return end
        if current then pending = nil end
        if #detachedModern > 0 then
            -- A new attempt can settle on the same frame as the old one.
            local detached = detachedModern
            detachedModern = {}
            for _, completed in ipairs(detached) do
                completed.detachedQueue = nil
                recordSettled(completed)
            end
        end
        if current then recordSettled(attempt) end
    end)
end

local function bindCast(attempt, expectedGUID, expectedSpell, fromHook)
    if not UnitCastingInfo then return end
    local name, display, _, startMs, endMs, tradeSkill, guid, _, spellID = UnitCastingInfo("player")
    if not (safe(tradeSkill) and tradeSkill == true and safe(guid) and type(guid) == "string" and guid ~= ""
        and positive(spellID) and safe(startMs) and safe(endMs) and type(startMs) == "number"
        and type(endMs) == "number" and startMs >= 0 and endMs > startMs and endMs < math.huge) then return end
    if fromHook and math.abs(GetTime() - startMs / 1000) > 1 then return end
    if expectedGUID and (expectedGUID ~= guid or expectedSpell ~= spellID) then return end
    if attempt.guid and attempt.guid ~= guid then pending = nil; return end
    if attempt.spellID then
        if attempt.spellID ~= spellID then return end
    elseif not attempt.name or not ((safe(name) and attempt.name == name) or (safe(display) and attempt.name == display)) then
        return
    end
    attempt.spellID, attempt.guid = spellID, guid
    expire(attempt, math.max(0, endMs / 1000 - GetTime()) + receiptGrace)
end

local function submit(mode, recipe, spellID, earlyBegin, earlySent, skill, recipeLevel, variantKey, levelVariants)
    if not (recipe and safe(recipe.id)
        and (positive(recipe.id) or type(recipe.id) == "string" and recipe.id ~= "")) then return end
    local classicVariable = mode == "classic-variable"
    if mode ~= "variable" and not classicVariable
        and (recipe.outputKind ~= "item" or not positive(recipe.outputItemID)) then return end
    local attempt = {mode = mode, recipeID = recipe.id, outputItemID = recipe.outputItemID, spellID = spellID,
        name = safe(recipe.name) and recipe.name or nil}
    if mode == "variable" or classicVariable then
        local output = FC.CraftOutput
        local readContext = output and output.ReadVariableCastContext
        attempt.variableContext = readContext and readContext(spellID)
    end
    if mode ~= "classic" and not classicVariable then
        attempt.began = earlyBegin and earlyBegin.spellID == spellID and GetTime() - earlyBegin.at <= 1 or nil
    end
    if mode == "modern" then
        attempt.extras, attempt.extraCount = {}, 0
        attempt.skill = skill
        attempt.recipeLevel, attempt.outputVariantKey, attempt.levelVariants = recipeLevel, variantKey, levelVariants
        local variants = not recipeLevel and call(C_TradeSkillUI, "GetRecipeQualityItemIDs", spellID)
        if levelVariants then
            attempt.variants = {}
            for _, candidate in ipairs(levelVariants) do attempt.variants[candidate.itemID] = true end
        elseif readableTable(variants) then
            attempt.variants = {}
            for _, itemID in ipairs(variants) do
                if positive(itemID) then attempt.variants[itemID] = true end
            end
        end
    elseif mode == "variable" then
        attempt.outputs, attempt.rows = {}, {}
        attempt.earlySides, attempt.earlySideCount = {}, 0
    elseif classicVariable then
        attempt.totals, attempt.lines = {}, {}
        local context = FC.UI and FC.UI.GetClassicRequirementContext
        attempt.requirementContext = context and context(recipe.id)
    end
    if earlySent and earlySent.spellID == spellID and GetTime() - earlySent.at <= 1 then attempt.guid = earlySent.guid end
    pending = attempt
    expire(attempt, receiptGrace)
    -- Some secure casts are already visible when their submission hook runs.
    bindCast(attempt, nil, nil, true)
end

local function readSkillSample(recipe, reagents, recipeLevel, concentration)
    if not recipe or not positive(recipe.outputItemID) then return end
    local output = FC.CraftOutput
    local skill = output and output.GetSkillOutput and output.GetSkillOutput(recipe.id, recipe.outputItemID)
    if not (safe(skill) and type(skill) == "table" and (not canaccesstable or canaccesstable(skill))
        and positive(skill.skillLineID)) then return end
    local sample = {skillLineID = skill.skillLineID, rank = positive(skill.rank) and skill.rank or nil,
        maxRank = positive(skill.maxRank) and skill.maxRank or nil}
    if safe(skill.kind) and skill.kind == "draenorMaterial" then sample.kind = skill.kind end
    -- Operation info has no recipe-level argument. Use the actual submitted allocation for an unranked craft.
    if safe(recipeLevel) and recipeLevel == nil
        and safe(reagents) and type(reagents) == "table" and (not canaccesstable or canaccesstable(reagents))
        and safe(concentration) and (concentration == nil or type(concentration) == "boolean") then
        local operation = call(C_TradeSkillUI, "GetCraftingOperationInfo", recipe.id, reagents, nil, concentration == true)
        if type(operation) == "table" and (not canaccesstable or canaccesstable(operation))
            and safe(operation.recipeID) and operation.recipeID == recipe.id
            and safe(operation.baseSkill) and type(operation.baseSkill) == "number"
            and safe(operation.bonusSkill) and type(operation.bonusSkill) == "number" then
            local effective = operation.baseSkill + operation.bonusSkill
            if effective >= 0 and effective < math.huge then sample.effectiveSkill = effective end
        end
    end
    return sample
end

local function leveledReceiptRecipe(modern, form, info, spellID, recipeLevel, concentration)
    if not (positive(recipeLevel) and readableTable(info) and safe(info.recipeID) and info.recipeID == spellID
        and safe(info.learned) and info.learned == true and safe(info.supportsQualities) and type(info.supportsQualities) == "boolean"
        and modern and modern.ReadSelectedLeveledOutput) then return end
    local api = C_TradeSkillUI
    if api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true then return end
    local selected, schematic = modern.ReadSelectedLeveledOutput(spellID, form)
    if not (readableTable(selected) and readableTable(schematic)
        and safe(selected.recipeID) and selected.recipeID == spellID
        and safe(selected.recipeLevel) and selected.recipeLevel == recipeLevel
        and safe(schematic.recipeID) and schematic.recipeID == spellID and positive(schematic.outputItemID)
        and call(form, "GetCurrentRecipeLevel", form) == recipeLevel) then return end

    local recipe = {id = spellID, outputKind = "item", outputItemID = schematic.outputItemID, name = info.name}
    if info.supportsQualities then
        local variants = selected.qualityVariants
        if modern.MatchLeveledQualityResult and readableTable(variants) and #variants > 0 then
            return recipe, nil, variants
        end
        return
    end
    if concentration or not positive(selected.itemID) or selected.itemID ~= schematic.outputItemID then return end
    local key = call(FC.InventoryAdapter, "CraftVariantKey", selected.itemID, selected.hyperlink)
    if key then return recipe, key end
end

local function submittedModern(spellID, count, reagents, recipeLevel, orderID, concentration)
    local overlap, earlyBegin, earlySent = pending, latestBegin, latestSent
    pending, latestBegin, latestSent = nil, nil, nil
    if overlap or not (positive(spellID) and safe(count) and (count == nil or count == 1)
        and safe(recipeLevel) and safe(orderID) and orderID == nil and ownsSession()) then return end
    local catalog = FC.Catalog
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    local form = page and page.SchematicForm
    if not (host and host.IsVisible and host:IsVisible() and page and page.IsVisible and page:IsVisible())
        or (form and (form.isInspection or form.isRecraft or form.forCraftingOrders))
        or (Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true) then return end
    local profession, recipe = catalog.GetNativePrioritySelection(page)
    if recipe and not (safe(recipe.id) and recipe.id == spellID) then return end
    local output = FC.CraftOutput
    if recipe and output and output.IsVariableRecipe and output.IsVariableRecipe(recipe, profession) then
        if not output.CanRecordVariableOutput or output.CanRecordVariableOutput(spellID) then
            submit("variable", recipe, spellID, earlyBegin, earlySent)
        end
        return
    end
    local modern = FC.CraftOutputModern
    local info = call(form, "GetRecipeInfo", form)
    local unlocked
    if readableTable(info) and safe(info.recipeID) and info.recipeID == spellID then
        unlocked = info.unlockedRecipeLevel
    end
    if not safe(unlocked) or unlocked ~= nil and not positive(unlocked)
        or recipeLevel ~= nil and recipeLevel ~= 0 and not positive(recipeLevel) then return end
    local shownLevel = call(form, "GetCurrentRecipeLevel", form)
    local variantKey, levelVariants
    if (positive(recipeLevel) and recipeLevel > 1) or (positive(unlocked) and unlocked > 1)
        or (positive(shownLevel) and shownLevel > 1) then
        if not safe(concentration) or (concentration ~= nil and type(concentration) ~= "boolean")
            or output and output.IsVariableRecipeID and output.IsVariableRecipeID(spellID) then return end
        recipe, variantKey, levelVariants = leveledReceiptRecipe(modern, form, info, spellID, recipeLevel, concentration)
        if not recipe then return end
    else
        if not recipe or recipe.outputKind ~= "item" then return end
        if not recipe.outputItemID and catalog.Get then recipe = catalog.Get(spellID) end
    end
    local dailyReset = modern and modern.GetDailySideKind and modern.GetDailySideKind(spellID) and modern.GetNextDailyReset()
    submit("modern", recipe, spellID, earlyBegin, earlySent, readSkillSample(recipe, reagents, recipeLevel, concentration),
        (variantKey or levelVariants) and recipeLevel, variantKey, levelVariants)
    if pending and pending.spellID == spellID then
        pending.dailyReset = dailyReset
        pending.ranked = not pending.recipeLevel and readableTable(info) and safe(info.recipeID)
            and info.recipeID == spellID and safe(info.supportsQualities) and info.supportsQualities == true
    end
end

local function submittedLegacy(index, count)
    local overlap, earlySent = pending, latestSent
    pending, latestBegin, latestSent = nil, nil, nil
    if overlap or not (positive(index) and safe(count) and (count == nil or count == 1) and ownsSession()) then return end
    local frame = _G.TradeSkillFrame
    if not (frame and frame.IsVisible and frame:IsVisible()
        and call(_G, "GetTradeSkillSelectionIndex") == index) then return end
    local profession, recipe = FC.Catalog.GetNativePrioritySelection(frame)
    local rawSpell = recipe and recipe.legacySpellID
    local spellID = positive(rawSpell) and rawSpell or nil
    local output = FC.CraftOutput
    if recipe and safe(recipe.id) and (spellID == livingElements or recipe.id == legacyLivingElements
        or output and output.IsVariableRecipe and output.IsVariableRecipe(recipe, profession)) then
        local classic = FC.ClassicProfessions
        if count == 1 and spellID and recipe.id == "legacy:spell:" .. spellID and recipe.legacy == true
            and safe(frame.selectedSkill) and frame.selectedSkill == index and (not classic or classic.GetActiveOwner() == frame)
            and output and output.IsVariableRecipe and output.IsVariableRecipe(recipe, profession)
            and output.CanRecordVariableOutput and output.CanRecordVariableOutput(spellID) then
            submit("classic-variable", recipe, spellID, nil, earlySent)
        end
        return
    end
    submit("classic", recipe, spellID, nil, earlySent)
end

function Receipts.GetSalvageSelection(form)
    if not form or form.isInspection or form.isRecraft or form.forCraftingOrders then return end
    local info = call(form, "GetRecipeInfo", form)
    if type(info) ~= "table" or (canaccesstable and not canaccesstable(info)) or not safe(info.isSalvageRecipe)
        or info.isSalvageRecipe ~= true or not safe(info.learned) or info.learned ~= true or not positive(info.recipeID) then return end
    local transaction = call(form, "GetTransaction", form)
    if call(transaction, "GetRecipeID", transaction) ~= info.recipeID then return end
    local target = call(transaction, "GetSalvageAllocation", transaction)
    local itemID = type(target) == "table" and (not canaccesstable or canaccesstable(target))
        and call(target, "GetItemID", target)
    if not positive(itemID) then return end
    local schematic = form.recipeSchematic
    local quantity = safe(schematic) and type(schematic) == "table" and (not canaccesstable or canaccesstable(schematic))
        and safe(schematic.recipeID) and schematic.recipeID == info.recipeID and schematic.quantityMax
    return info.recipeID, itemID, positive(quantity) and quantity or nil, call(target, "GetItemGUID", target)
end

local function captureSalvageCost(itemTarget, itemID, quantity)
    local flux = rawget(_G, "Flux")
    local costs, inventory = flux and flux.AcquisitionCosts, flux and flux.Inventory
    local containers, adapter = inventory and inventory.Containers, FC.InventoryAdapter
    if not (quantity and GetServerTime and costs and costs.RecordDisposition and costs.GetCurrentOwner
        and costs.GetIdentity and containers and containers.GetCarriedBagIDs and adapter and adapter.CaptureCraftCostStock
        and readableTable(itemTarget) and call(itemTarget, "IsBagAndSlot", itemTarget) == true) then return end
    local bag = call(itemTarget, "GetBagAndSlot", itemTarget)
    local carried
    for _, carriedBag in ipairs(containers.GetCarriedBagIDs() or {}) do
        if bag == carriedBag then carried = true; break end
    end
    if not carried then return end
    local owner = costs.GetCurrentOwner()
    local identity = costs.GetIdentity(call(C_Item, "GetItemLink", itemTarget))
    if type(owner) ~= "string" or owner == "" or not identity then return end
    local ids = {[itemID] = true}
    local counts, status = adapter.CaptureCraftCostStock(ids)
    if not (counts and status.source ~= "none") then return end
    local entry = counts[itemID]
    if entry.mixed or entry.identity ~= identity or entry.quantity < quantity then return end
    return {ledger = costs, owner = owner, ids = ids, identity = identity, before = entry.quantity, quantity = quantity,
        source = status.source, sourceGeneration = status.sourceGeneration, bagGeneration = status.bagGeneration}
end

local function submittedSalvage(spellID, count, itemTarget)
    local overlap, earlyBegin, earlySent = pending, latestBegin, latestSent
    pending, latestBegin, latestSent = nil, nil, nil
    if overlap or not (positive(spellID) and safe(count) and (count == nil or count == 1)
        and safe(itemTarget) and itemTarget and ownsSession()) then return end
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    if not (host and host.IsVisible and host:IsVisible() and page and page.IsVisible and page:IsVisible())
        or (Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true) then return end
    local recipeID, inputItemID, inputQuantity, guid = Receipts.GetSalvageSelection(page.SchematicForm)
    if recipeID ~= spellID or type(guid) ~= "string" or guid == "" or guid ~= call(C_Item, "GetItemGUID", itemTarget)
        or inputItemID ~= call(C_Item, "GetItemID", itemTarget) then return end
    local attempt = {mode = "salvage", recipeID = spellID, spellID = spellID, inputItemID = inputItemID,
        outputs = {}, rows = {}, began = earlyBegin and earlyBegin.spellID == spellID and GetTime() - earlyBegin.at <= 1}
    attempt.costStock = captureSalvageCost(itemTarget, inputItemID, inputQuantity)
    if FC.target == "forever" then
        local profile = call(FC.CraftOutputSalvage, "Read", recipeID, inputItemID)
        attempt.comprehension = profile and profile.comprehension ~= nil
    end
    if earlySent and earlySent.spellID == spellID and GetTime() - earlySent.at <= 1 then attempt.guid = earlySent.guid end
    pending = attempt
    expire(attempt, receiptGrace)
    bindCast(attempt, nil, nil, true)
end

local function attach()
    local api = C_TradeSkillUI
    if api then
        local hooks = modernHooks[api] or {}
        modernHooks[api] = hooks
        if not hooks.item and type(api.CraftRecipe) == "function" then
            hooksecurefunc(api, "CraftRecipe", submittedModern)
            hooks.item = true
        end
        if not hooks.salvage and type(api.CraftSalvage) == "function" then
            hooksecurefunc(api, "CraftSalvage", submittedSalvage)
            hooks.salvage = true
        end
    end
    if not hookedLegacy and type(DoTradeSkill) == "function" then
        hooksecurefunc("DoTradeSkill", submittedLegacy)
        hookedLegacy = true
    end
end

local function observedQuality(data)
    local quality, link = data.craftingQuality, data.hyperlink
    if not positive(quality) then return end
    if safe(link) and type(link) == "string" and link ~= "" then
        local itemID = tonumber(link:match("|Hitem:(%d+)[:|]") or link:match("^item:(%d+):")
            or link:match("^item:(%d+)$"))
        if itemID ~= data.itemID then return end
        local linkQuality = call(C_TradeSkillUI, "GetItemCraftedQualityByItemInfo", link)
        if positive(linkQuality) and linkQuality ~= quality then return end
    end
    return quality
end

local function recordReceipt(attempt, itemID, quantity, id, baseQuantity, multicraft, data)
    if not (positive(itemID) and positive(quantity) and positive(id))
        or (attempt.mode == "modern" and seenOperations[id] or attempt.mode == "classic" and id == lastClassicReceipt)
        or not (itemID == attempt.outputItemID or attempt.variants and attempt.variants[itemID]) then return end
    local craftingQuality, variantKey
    if attempt.levelVariants then
        local variant = data and call(FC.CraftOutputModern, "MatchLeveledQualityResult", attempt.levelVariants,
            itemID, data.craftingQuality, data.hyperlink)
        if not variant or attempt.receiptID and attempt.outputVariantKey ~= variant.outputVariantKey then
            pending = nil
            return
        end
        craftingQuality, variantKey = variant.craftingQuality, variant.outputVariantKey
    elseif attempt.outputVariantKey then
        local quality = data and data.craftingQuality
        if not data or not safe(quality) or (quality ~= nil and quality ~= 0)
            or call(FC.InventoryAdapter, "CraftVariantKey", itemID, data.hyperlink) ~= attempt.outputVariantKey then
            pending = nil
            return
        end
        variantKey = attempt.outputVariantKey
    elseif data then
        craftingQuality = observedQuality(data)
    end
    local rankedKey = attempt.ranked and craftingQuality
        and call(FC.InventoryAdapter, "CraftVariantKey", itemID, data.hyperlink)
    if attempt.receiptID then
        local details = attempt.receiptDetails
        if attempt.receiptID ~= id or attempt.resultItemID ~= itemID or attempt.quantity ~= quantity
            or details and (details.baseQuantity ~= baseQuantity or details.multicraft ~= multicraft) then
            pending = nil
        elseif details and craftingQuality and not attempt.qualityConflict then
            if details.craftingQuality and details.craftingQuality ~= craftingQuality then
                details.craftingQuality, attempt.qualityConflict = nil, true
            else
                details.craftingQuality = craftingQuality
                if rankedKey and not attempt.variantConflict then
                    if attempt.rankedVariantKey and attempt.rankedVariantKey ~= rankedKey then
                        attempt.rankedVariantKey, attempt.variantConflict = nil, true
                    else
                        attempt.rankedVariantKey = rankedKey
                    end
                end
            end
        end
        return
    end
    if attempt.levelVariants then attempt.outputItemID, attempt.outputVariantKey = itemID, variantKey end
    attempt.rankedVariantKey = rankedKey
    attempt.resultItemID, attempt.quantity, attempt.receiptID = itemID, quantity, id
    if baseQuantity or attempt.skill or attempt.recipeLevel then
        attempt.receiptDetails = {baseQuantity = baseQuantity, multicraft = multicraft, skill = attempt.skill,
            craftingQuality = craftingQuality, recipeLevel = attempt.recipeLevel, outputVariantKey = variantKey}
    end
    settle(attempt)
end

local function modernReceipt(attempt, data)
    if not (safe(data) and type(data) == "table" and (not canaccesstable or canaccesstable(data))
        and safe(data.isEnchant) and safe(data.bonusCraft) and safe(data.firstCraftReward)
        and not (data.isEnchant or data.bonusCraft or data.firstCraftReward)) then return end
    local total, base, extra = FC.CraftOutput.CraftResultCounts(data)
    recordReceipt(attempt, data.itemID, total, data.operationID, base, extra, data)
end

local function extraReceipt(data, currency)
    if not (safe(data) and type(data) == "table" and (not canaccesstable or canaccesstable(data))
        and positive(data.operationID) and positive(data.quantity) and safe(data.firstCraftReward)) then return end
    local firstCraft = data.firstCraftReward == true
    if not currency and (not safe(data.isEnchant) or data.isEnchant) then return end
    local id
    if currency then id = data.currencyID else id = data.itemID end
    if not positive(id) then return end
    local operation = data.operationID
    local attempt = finishedModern[operation]
    if attempt then
        if GetTime() - attempt.extraReceivedAt > resultIdleTime then return end
    elseif pending and pending.mode == "modern" and (not pending.receiptID or pending.receiptID == operation) then
        if seenOperations[operation] then return end
        attempt = pending
    else
        return
    end
    if not currency and (id == attempt.outputItemID or attempt.variants and attempt.variants[id]) then return end
    local quantity = data.quantity
    if not currency then quantity = FC.CraftOutput.CraftResultCounts(data) end
    if not positive(quantity) then return end
    local guid = not currency and data.itemGUID
    if not safe(guid) then return end
    local kind = currency and "currency" or "item"
    local key = kind .. ":" .. id .. ":" .. (type(guid) == "string" and guid or "")
    local rows = attempt.extras[operation]
    local existing = rows and rows[key]
    if existing ~= nil then
        if existing and (existing.quantity ~= quantity or (existing.firstCraftReward == true) ~= firstCraft) then
            rows[key] = false
        end
        return
    elseif attempt.extraCount < maximumExtraResults then
        if not rows then rows = {}; attempt.extras[operation] = rows end
        rows[key] = {kind = kind, id = id, quantity = quantity, firstCraftReward = firstCraft or nil}
        attempt.extraCount = attempt.extraCount + 1
        attempt.extraReceivedAt = GetTime()
    end
end

local function variableOutputGroup(attempt, id, operationID)
    local output = FC.CraftOutput
    if not output or not output.IsVariableOutputItem or not output.IsVariableMainItem
        or not output.IsVariableOutputItem(attempt.recipeID, id) then return end
    local main = output.IsVariableMainItem(attempt.recipeID, id)
    if attempt.receiptID then
        if attempt.receiptID == operationID then return attempt end
        if main then pending = nil end
        return
    end
    local early = attempt.earlySides[operationID]
    if main then
        if early and not early.invalid then attempt.outputs, attempt.rows = early.outputs, early.rows end
        attempt.earlySides = nil
        return attempt
    end
    -- Side items can arrive before their main result, but cannot identify its operation alone.
    if attempt.earlySideCount >= maximumExtraResults or early and early.invalid then return end
    if not early then
        early = {outputs = {}, rows = {}}
        attempt.earlySides[operationID] = early
    end
    return early
end

local function collectOutputRow(attempt, data, currency)
    if not (safe(data) and type(data) == "table" and (not canaccesstable or canaccesstable(data))
        and safe(data.firstCraftReward) and not data.firstCraftReward and positive(data.operationID)
        and positive(data.quantity)) or seenOperations[data.operationID] then return end
    local id = currency and data.currencyID or data.itemID
    if not positive(id) or (not currency and (not safe(data.isEnchant) or data.isEnchant)) then return end
    local quantity = data.quantity
    if not currency then quantity = FC.CraftOutput.CraftResultCounts(data) end
    if not positive(quantity) then return end
    local variable = attempt.mode == "variable"
    if not variable and attempt.receiptID and attempt.receiptID ~= data.operationID then pending = nil; return end
    local guid = not currency and data.itemGUID
    if not safe(guid) then return end
    local group = attempt
    if variable then
        if currency then return end
        group = variableOutputGroup(attempt, id, data.operationID)
        if not group then return end
    end
    local kind = currency and "currency" or "item"
    local row = kind .. ":" .. id .. ":" .. (type(guid) == "string" and guid or "")
    local recorded = group.rows[row]
    if recorded then
        if recorded ~= quantity then
            if group ~= attempt then
                group.invalid = true
            elseif pending == attempt then
                pending = nil
            elseif detachedComprehension[data.operationID] == attempt then
                detachedComprehension[data.operationID] = nil
                markOperation(data.operationID)
            end
        end
        return
    end
    group.rows[row] = quantity
    group.outputs[#group.outputs + 1] = {kind = kind, id = id, quantity = quantity}
    if group ~= attempt then
        attempt.earlySideCount = attempt.earlySideCount + 1
        return
    end
    attempt.receiptID, attempt.receivedAt = data.operationID, GetTime()
    settle(attempt)
end

local function collectDetachedComprehension(data, currency)
    if not readableTable(data) or not positive(data.operationID) then return end
    local attempt = detachedComprehension[data.operationID]
    if not attempt then return end
    if GetTime() - attempt.receivedAt <= resultIdleTime then collectOutputRow(attempt, data, currency) end
    return true
end

local function classicReceipt(attempt, message, lineID, guid)
    if not (safe(message) and type(message) == "string" and positive(lineID) and safe(guid)) then return end
    if guid and guid ~= "" and guid ~= call(_G, "UnitGUID", "player") then return end
    local itemID, quantity
    if FC.Execution and FC.Execution.ParseCreatedItem then itemID, quantity = FC.Execution.ParseCreatedItem(message) end
    recordReceipt(attempt, itemID, quantity, lineID)
end

local function classicVariableReceipt(attempt, message, lineID, sender)
    if not (attempt.guid and safe(message) and type(message) == "string" and positive(lineID) and safe(sender)) then return end
    if sender and sender ~= "" and sender ~= call(_G, "UnitGUID", "player") then return end
    local now = GetTime()
    if attempt.succeededAt and (now - attempt.succeededAt > receiptGrace
        or attempt.receivedAt and now - attempt.receivedAt > resultIdleTime) then return end
    local parse = FC.Execution and FC.Execution.ParseCreatedItem
    if not parse then return end
    local itemID, quantity = parse(message)
    local output = FC.CraftOutput
    if not (positive(itemID) and positive(quantity) and output and output.IsVariableOutputItem
        and output.IsVariableOutputItem(attempt.spellID, itemID)) then return end
    local existing = attempt.lines[lineID]
    if existing then
        if existing.id ~= itemID or existing.quantity ~= quantity then pending = nil end
        return
    end
    if seenClassicVariableLines[lineID] then return end
    local total = (attempt.totals[itemID] or 0) + quantity
    if not positive(total) then pending = nil; return end
    attempt.lines[lineID], attempt.totals[itemID], attempt.receivedAt = {id = itemID, quantity = quantity}, total, now
    seenClassicVariableLines[lineID] = true
    classicVariableLineOrder[#classicVariableLineOrder + 1] = lineID
    if #classicVariableLineOrder > 32 then
        seenClassicVariableLines[table.remove(classicVariableLineOrder, 1)] = nil
    end
    settle(attempt)
end

local function sent(unit, guid, spellID)
    if not (safe(unit) and unit == "player" and safe(guid) and type(guid) == "string" and guid ~= ""
        and positive(spellID)) then return end
    if pending then
        if pending.mode == "classic-variable" and pending.spellID ~= spellID then
            pending = nil
        elseif pending.spellID == spellID then
            if pending.guid and pending.guid ~= guid then pending = nil
            else pending.guid = guid end
        end
    else
        local host = _G.ProfessionsFrame or _G.TradeSkillFrame
        if host and host.IsVisible and host:IsVisible() then latestSent = {guid = guid, spellID = spellID, at = GetTime()} end
    end
end

local events = CreateFrame("Frame")
for _, event in ipairs({"ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_DATA_SOURCE_CHANGING",
    "TRADE_SKILL_CRAFT_BEGIN", "TRADE_SKILL_ITEM_CRAFTED_RESULT", "TRADE_SKILL_CURRENCY_REWARD_RESULT",
    "CHAT_MSG_LOOT", "PLAYER_ENTERING_WORLD",
    "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED"}) do
    local registered = false
    if events.RegisterUnitEvent and event:find("^UNIT_SPELLCAST_") then
        local ok, accepted = pcall(events.RegisterUnitEvent, events, event, "player")
        registered = ok and accepted == true
    end
    if not registered then pcall(events.RegisterEvent, events, event) end
end

events:SetScript("OnEvent", function(_, event, first, second, third, ...)
    if event == "ADDON_LOADED" then
        if first == "Blizzard_Professions" or first == "Blizzard_TradeSkillUI" then attach() end
        return
    elseif event == "TRADE_SKILL_SHOW" then
        attach()
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        finishedModern, detachedModern, detachedComprehension = {}, {}, {}
        seenOperations, operationOrder = {}, {}
        lastClassicReceipt = nil
        seenClassicVariableLines, classicVariableLineOrder = {}, {}
        pending, latestBegin, latestSent = nil, nil, nil
        return
    elseif event == "TRADE_SKILL_CLOSE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGING" then
        if (FC.enchantingTarget or FC.target) == "forever" and pending and pending.mode == "modern" and pending.settling then
            -- The exact item result and cast are known. Finish the receipt without
            -- matching any further primary results to the closed profession source.
            pending.detachedQueue = detachedModern
            detachedModern[#detachedModern + 1] = pending
            markOperation(pending.receiptID)
        elseif pending and pending.comprehension and pending.settling then
            -- The cast and operation are established. Only that operation may finish collecting rows.
            detachedComprehension[pending.receiptID] = pending
        end
        pending, latestBegin, latestSent = nil, nil, nil
        return
    end
    if event == "UNIT_SPELLCAST_SENT" then sent(first, third, ...); return end
    local attempt = pending
    if event == "TRADE_SKILL_CRAFT_BEGIN" then
        if not positive(first) or not ownsSession() then return end
        if not attempt then
            latestBegin = {spellID = first, at = GetTime()}
        elseif attempt.mode ~= "classic" and attempt.mode ~= "classic-variable" then
            if attempt.spellID ~= first or attempt.began then pending = nil; return end
            attempt.began = true
            settle(attempt)
        end
        return
    end
    if event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        if collectDetachedComprehension(first) then return end
        extraReceipt(first)
        if attempt and attempt.mode == "modern" then modernReceipt(attempt, first) end
        if attempt and (attempt.mode == "salvage" or attempt.mode == "variable") then collectOutputRow(attempt, first) end
        return
    elseif event == "TRADE_SKILL_CURRENCY_REWARD_RESULT" then
        if collectDetachedComprehension(first, true) then return end
        extraReceipt(first, true)
        if attempt and attempt.mode == "salvage" then collectOutputRow(attempt, first, true) end
        return
    elseif event == "CHAT_MSG_LOOT" then
        if attempt and attempt.mode == "classic" then classicReceipt(attempt, first, select(8, ...)) end
        if attempt and attempt.mode == "classic-variable" then classicVariableReceipt(attempt, first, select(8, ...)) end
        return
    end
    if not attempt then return end
    if not (safe(first) and first == "player" and safe(second) and type(second) == "string" and second ~= ""
        and positive(third)) then return end
    if attempt.mode == "classic-variable" and (event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED")
        and (attempt.spellID ~= third or attempt.guid and attempt.guid ~= second) then
        pending = nil
        return
    end
    if event == "UNIT_SPELLCAST_START" then
        bindCast(attempt, second, third)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if attempt.guid == second and attempt.spellID == third then
            local requirementContext = attempt.mode == "classic-variable" and not attempt.succeeded
                and attempt.requirementContext
            if attempt.mode == "classic-variable" and not attempt.succeeded then
                attempt.succeededAt = GetTime()
                if attempt.receivedAt then attempt.receivedAt = attempt.succeededAt end
                expire(attempt, receiptGrace)
            end
            attempt.succeeded = true
            settle(attempt)
            if requirementContext and FC.Emit then
                FC:Emit("CLASSIC_REQUIREMENT_ATTEMPT", attempt.recipeID, nil, requirementContext)
            end
        end
    elseif attempt.guid == second and attempt.spellID == third then
        pending = nil
    end
end)

attach()
