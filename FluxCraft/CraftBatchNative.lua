local addonName, FC = ...
if not CreateFrame or FC.disabled and FC.enchantingTarget ~= "retail" then return end

local Native = {}
FC.CraftBatchNative = Native

local active, completedOutputBatch, modernSubmission, lastModernBegin
local seenLootLines, lootLineOrder = {}, {}
local seenOperations, operationOrder = {}, {}
local hookedPages = setmetatable({}, {__mode = "k"})
local hookedCraftAPIs = setmetatable({}, {__mode = "k"})
local hookedLegacy
local eventGrace = 3
local outputGrace = 0.35

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value >= 1 and value < math.huge and value % 1 == 0
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function call(object, name, ...)
    local method = object and object[name]
    if type(method) ~= "function" then return end
    local ok, value, extra = pcall(method, ...)
    if ok and safe(value) then
        if safe(extra) then return value, extra end
        return value
    end
end

local function shown(frame)
    return frame and frame.IsShown and frame:IsShown()
end

local function refresh()
    if FC.CraftBatch and FC.CraftBatch.Refresh then FC.CraftBatch.Refresh() end
end

local function cancelExpiry(batch)
    if batch.expiry and batch.expiry.timer then batch.expiry.timer:Cancel() end
    batch.expiry = nil
end

local function clear()
    local shownBatch = active and active.lastStartedGUID
    if active then cancelExpiry(active) end
    active = nil
    if shownBatch then refresh() end
end

local function expireAfter(batch, delay)
    if not (C_Timer and C_Timer.After) then return end
    cancelExpiry(batch)
    local marker = {}
    batch.expiry = marker
    local function expire()
        if active == batch and batch.expiry == marker then clear() end
    end
    if C_Timer.NewTimer then marker.timer = C_Timer.NewTimer(delay, expire)
    else C_Timer.After(delay, expire) end
end

local function playerCast(guid, spellID)
    if not UnitCastingInfo then return end
    local name, displayName, _, startMs, endMs, tradeSkill, liveGUID, _, liveSpellID = UnitCastingInfo("player")
    if not (safe(liveGUID) and type(liveGUID) == "string" and liveGUID ~= "" and positiveInteger(liveSpellID)
        and safe(tradeSkill) and tradeSkill == true
        and safe(startMs) and safe(endMs) and type(startMs) == "number" and type(endMs) == "number"
        and startMs >= 0 and endMs > startMs and endMs < math.huge) then return end
    if guid and (guid ~= liveGUID or spellID ~= liveSpellID) then return end
    return {startTimeMs = startMs, endTimeMs = endMs, guid = liveGUID, spellID = liveSpellID,
        name = safe(name) and name or nil, displayName = safe(displayName) and displayName or nil}
end

local function observe(batch, cast)
    if not cast or batch.finishedGUID == cast.guid then return end
    local previous = batch.cast
    if previous and previous.guid == cast.guid and previous.startTimeMs == cast.startTimeMs
        and previous.endTimeMs == cast.endTimeMs then return end
    if batch.spellID and batch.spellID ~= cast.spellID then
        batch.outputLoot = nil
        return
    elseif not batch.spellID and batch.name and (batch.name == cast.name or batch.name == cast.displayName) then
        -- Some legacy recipe links omit the spell. Learn it from the matched tradeskill cast.
        batch.spellID = cast.spellID
    elseif not batch.spellID then
        batch.outputLoot = nil
        return
    end
    local loot, priorGUID = batch.outputLoot, batch.lastStartedGUID
    if loot and loot.itemID and priorGUID and priorGUID ~= cast.guid
        and (not loot.castLines[priorGUID] or batch.finishedGUID ~= priorGUID or loot.castLines[cast.guid]) then
        -- A line after the next cast starts cannot resolve a missing earlier result.
        batch.outputLoot = nil
    end
    batch.lastStartedGUID = cast.guid
    batch.casts[cast.guid], batch.cast = cast, cast
    FC.CraftBatch.ObserveCastTiming(batch, cast, batch.completed)
    local duration = (cast.endTimeMs - cast.startTimeMs) / 1000
    batch.secondsPerCraft = batch.completed > 0 and batch.totalSeconds / batch.completed or duration
    local now = GetTime and GetTime() or cast.startTimeMs / 1000
    expireAfter(batch, math.max(0, cast.endTimeMs / 1000 - now) + eventGrace)
    refresh()
end

local function submit(page, professionID, recipe, spellID, count)
    local name = recipe.name
    active = {page = page, professionID = professionID, name = safe(name) and name or nil,
        recipeId = safe(recipe.id) and recipe.id or nil, spellID = spellID,
        total = count, completed = 0, totalSeconds = 0, casts = {}}
    expireAfter(active, eventGrace)
    -- If START was synchronous, the matching cast may already be visible after the native hook.
    local cast = playerCast()
    local now = GetTime and GetTime()
    if cast and now and math.abs(now - cast.startTimeMs / 1000) <= 1 then observe(active, cast) end
    return active
end

local function nativeRecipe(page)
    if FC.Catalog and FC.Catalog.GetNativePrioritySelection then
        return FC.Catalog.GetNativePrioritySelection(page, true)
    end
end

local function currentModernSubmission(submission, spellID)
    return positiveInteger(spellID) and submission and submission.spellID == spellID
        and GetTime and GetTime() - submission.at <= 1
end

local function executionOwnsRecipe(recipeID)
    local execution = FC.Execution
    local activeBatch = execution and execution.GetActiveBatch and execution.GetActiveBatch(true)
    if activeBatch and activeBatch.task and (not recipeID or activeBatch.task.recipeId == recipeID) then return true end
    local handoff = execution and execution.GetNativeCraftRecipe and execution.GetNativeCraftRecipe()
    return handoff and (not recipeID or handoff.recipeID == recipeID)
end

local function submittedCraftRecipe(spellID, count, reagents, recipeLevel, orderID, concentration)
    if active and active.outputLoot and active.outputLoot.mode == "modern" then active.outputLoot = nil end
    if completedOutputBatch and completedOutputBatch.outputLoot and completedOutputBatch.outputLoot.mode == "modern" then
        completedOutputBatch = nil
    end
    local began = currentModernSubmission(lastModernBegin, spellID)
    modernSubmission, lastModernBegin = nil, nil
    if positiveInteger(spellID) and positiveInteger(count) and count > 1 and safe(orderID) and orderID == nil and GetTime then
        modernSubmission = {spellID = spellID, count = count, at = GetTime(), begins = began and 1 or 0,
            reagents = reagents, recipeLevel = recipeLevel, concentration = concentration,
            managed = executionOwnsRecipe(spellID)}
    end
end

local function ordinaryModernRecipe(page, spellID)
    local host, api = _G.ProfessionsFrame, C_TradeSkillUI
    local form = page.SchematicForm
    if not (host and host.CraftingPage == page and call(host, "IsVisible", host) == true and form
        and call(form, "IsVisible", form) == true and not form.isInspection and not form.isRecraft and not form.isRecraftOverride
        and not form.forCraftingOrders and call(Professions, "InLocalCraftingMode") == true)
        or (api and api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false) then return false end
    local info = call(form, "GetRecipeInfo", form)
    if not (readableTable(info) and safe(info.recipeID)
        and info.recipeID == spellID and safe(info.learned) and info.learned == true) then return false end
    for _, key in ipairs({"isRecraft", "isDummyRecipe", "isEnchantingRecipe", "isGatheringRecipe", "isSalvageRecipe"}) do
        if not safe(info[key]) or info[key] then return false end
    end
    local transaction = call(form, "GetTransaction", form)
    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    if not (readableTable(transaction)
        and itemType ~= nil and call(transaction, "GetRecipeID", transaction) == spellID
        and call(transaction, "IsRecipeType", transaction, itemType) == true
        and call(transaction, "HasRecraftAllocation", transaction) == false) then return false end
    local allocation = transaction.GetAllocationItemGUID
    if type(allocation) ~= "function" then return false end
    local ok, item = pcall(allocation, transaction)
    if ok and safe(item) and item == nil then return form, info, transaction end
end

local function fixedItemLoot(mode, recipe, profile, begins)
    local minimum = profile and profile.outputMin or recipe.yield
    local maximum = profile and profile.possibleOutputMax
    if not profile then maximum = recipe.yieldMax or minimum end
    if not positiveInteger(recipe.outputItemID) or not positiveInteger(minimum)
        or (maximum ~= nil and (not positiveInteger(maximum) or maximum < minimum)) then return end
    return {mode = mode, itemID = recipe.outputItemID, minimum = minimum, maximum = maximum,
        begins = begins, count = 0, quantity = 0, lines = {}, castLines = {}}
end

local function linkItemIdentity(link)
    if safe(link) and type(link) == "string" then
        local payload = link:match("|H(item:[^|]+)|h") or link:match("^(item:[^|]+)$")
        if payload then
            return tonumber(payload:match("^item:(%d+):") or payload:match("^item:(%d+)$")), payload
        end
    end
end

local function qualityVariants(recipe, info, submission)
    local api = C_TradeSkillUI
    local qualityIDs = info.qualityIDs
    if not readableTable(qualityIDs) or #qualityIDs < 2 then return end
    local items = info.qualityItemIDs
    if not safe(items) then return end
    if items == nil then items = call(api, "GetRecipeQualityItemIDs", recipe.id) end
    if items ~= nil and (not readableTable(items) or #items == 0 or #items > #qualityIDs) then return end

    local candidates, itemGroups, variants, links, usedQualities = {}, {}, {}, {}, {}
    if items then
        for index = 1, #items do
            local itemID = items[index]
            if not positiveInteger(itemID) then return end
            candidates[itemID] = true
        end
    end
    for rank = 1, #qualityIDs do
        local qualityID = qualityIDs[rank]
        if not positiveInteger(qualityID) or usedQualities[qualityID] then return end
        usedQualities[qualityID] = true
        -- Blizzard selects its quality link with qualityIDs[craftingQuality].
        local actual = call(api, "GetRecipeOutputItemData", recipe.id, submission.reagents, nil, qualityID)
        if not readableTable(actual) then return end
        local itemID, payload = linkItemIdentity(actual.hyperlink)
        if not positiveInteger(itemID) or not safe(actual.itemID)
            or (actual.itemID ~= nil and actual.itemID ~= itemID) or (items and not candidates[itemID]) then return end
        local group = itemGroups[itemID]
        if group then
            if group.byLink[payload] then return end
            group.onlyRank = nil
        else
            group = {onlyRank = rank, byLink = {}, byRank = {}}
            itemGroups[itemID] = group
        end
        local variant = {kind = "item", id = itemID, quantity = 0, craftingQuality = rank}
        group.byRank[rank], group.byLink[payload] = variant, rank
        variants[rank], links[rank] = variant, actual.hyperlink
    end
    for itemID in pairs(candidates) do
        if not itemGroups[itemID] then return end
    end
    for rank, variant in ipairs(variants) do
        if not itemGroups[variant.id].onlyRank then
            local decoded = call(api, "GetItemCraftedQualityByItemInfo", links[rank])
            if positiveInteger(decoded) and decoded ~= rank then return end
        end
    end
    return itemGroups, variants
end

local function observedQuality(group, data)
    local itemID, payload = linkItemIdentity(data.hyperlink)
    local typed = data.craftingQuality
    if itemID ~= data.itemID or not safe(typed) then return end
    if group.onlyRank then
        if typed == nil or typed == group.onlyRank then return group.byRank[group.onlyRank] end
        return
    end

    local predictedLinkRank = group.byLink[payload]
    local decoded = call(C_TradeSkillUI, "GetItemCraftedQualityByItemInfo", data.hyperlink)
    if not positiveInteger(decoded) then decoded = nil end
    local rank = typed or decoded or predictedLinkRank
    if positiveInteger(rank) and (not decoded or decoded == rank)
        and (not predictedLinkRank or predictedLinkRank == rank) then return group.byRank[rank] end
end

local function matchesItemSchematic(schematic, recipeID, itemID)
    return readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == recipeID
        and safe(schematic.outputItemID) and schematic.outputItemID == itemID
        and safe(schematic.isRecraft) and not schematic.isRecraft
        and positiveInteger(schematic.quantityMin) and positiveInteger(schematic.quantityMax)
        and schematic.quantityMax >= schematic.quantityMin
end

local function leveledItem(recipe, form, info, transaction, submission, pageLevel)
    local level = submission.recipeLevel
    local concentration = submission.concentration
    if not positiveInteger(level) or not safe(pageLevel) or level ~= pageLevel
        or (concentration ~= nil and type(concentration) ~= "boolean") then return end
    local modern = FC.CraftOutputModern
    local selected, schematic = call(modern, "ReadSelectedLeveledOutput", recipe.id, form)
    if not readableTable(selected) or not safe(selected.recipeID) or selected.recipeID ~= recipe.id
        or not safe(selected.recipeLevel) or selected.recipeLevel ~= level or not readableTable(schematic)
        or not positiveInteger(schematic.outputItemID)
        or not matchesItemSchematic(schematic, recipe.id, schematic.outputItemID) then return end
    local shownSchematic = form.recipeSchematic
    if not matchesItemSchematic(shownSchematic, recipe.id, schematic.outputItemID)
        or shownSchematic.quantityMin ~= schematic.quantityMin or shownSchematic.quantityMax ~= schematic.quantityMax
        or call(transaction, "GetRecipeSchematic", transaction) ~= shownSchematic then return end

    if info.supportsQualities then
        local variants = selected.qualityVariants
        if modern.MatchLeveledQualityResult and readableTable(variants) and #variants > 0 then
            return schematic, nil, variants
        end
        return
    end
    if concentration or not positiveInteger(selected.itemID) or selected.itemID ~= schematic.outputItemID then return end
    local key = call(FC.InventoryAdapter, "CraftVariantKey", selected.itemID, selected.hyperlink)
    if key then return schematic, key end
end

local function modernItemLoot(recipe, form, info, transaction, submission, pageLevel)
    local output = FC.CraftOutput
    local level = submission.recipeLevel
    local qualities = info.qualityItemIDs
    local unlocked = info.unlockedRecipeLevel
    if not (output and output.Resolve and recipe.outputKind == "item"
        and safe(info.supportsQualities) and type(info.supportsQualities) == "boolean"
        and safe(level) and safe(unlocked) and (unlocked == nil or positiveInteger(unlocked))
        and safe(submission.reagents) and safe(submission.concentration)) then return end
    local recipeLevel, variantKey, levelVariants
    local schematic, itemID = form.recipeSchematic, recipe.outputItemID
    if unlocked and unlocked > 1 then
        schematic, variantKey, levelVariants = leveledItem(recipe, form, info, transaction, submission, pageLevel)
        if not schematic then return end
        recipeLevel, itemID = level, schematic.outputItemID
    elseif (level ~= nil and level ~= 0 and level ~= 1) or (positiveInteger(pageLevel) and pageLevel > 1)
        or not positiveInteger(itemID)
        or not matchesItemSchematic(schematic, recipe.id, itemID) then return end

    local qualityItems, variants
    if levelVariants then
        qualityItems, variants = {}, {}
        for rank, candidate in ipairs(levelVariants) do
            local outputID = candidate.itemID
            qualityItems[outputID] = true
            variants[rank] = {itemID = outputID, outputVariantKey = candidate.outputVariantKey,
                craftingQuality = rank, quantity = 0, casts = 0}
        end
    elseif info.supportsQualities then
        qualityItems, variants = qualityVariants(recipe, info, submission)
        if not qualityItems then return end
    elseif not safe(qualities) or (qualities ~= nil and (not readableTable(qualities) or #qualities > 1)) then
        return
    end
    local descriptor = {recipeID = recipe.id, professionId = recipe.professionId, info = info,
        outputItemID = itemID, outputKind = "item", baseOutputMin = schematic.quantityMin,
        baseOutputMax = schematic.quantityMax}
    if output.IsVariableRecipe and output.IsVariableRecipe(descriptor) then return end
    local profile = output.Resolve(descriptor, {recipeInfo = info, schematic = schematic,
        craftingReagents = submission.reagents, applyConcentration = submission.concentration,
        skipOperation = recipeLevel ~= nil})
    if not profile then return end
    local loot = fixedItemLoot("modern", descriptor, profile, submission.begins)
    if not loot then return end
    loot.qualityItems, loot.variants = qualityItems, variants
    loot.recipeLevel, loot.outputVariantKey, loot.levelVariants = recipeLevel, variantKey, levelVariants
    if profile.source == "multicraft" and not profile.skillOutput then
        loot.maximumBase = profile.outputMax
    elseif not profile.source and not profile.skillOutput
        and safe(info.supportsCraftingStats) and info.supportsCraftingStats == true then
        -- Only a typed Multicraft contribution can exceed an otherwise fixed base.
        loot.maximumBase, loot.maximum = loot.maximum, nil
    end
    return loot
end

local function submittedModern(page, spellID, count, pageLevel)
    local submission = modernSubmission
    modernSubmission, lastModernBegin = nil, nil
    completedOutputBatch = nil
    clear()
    if not (positiveInteger(count) and count > 1 and positiveInteger(spellID) and shown(page)) then return end
    local professionID, recipe = nativeRecipe(page)
    if recipe and positiveInteger(recipe.id) and recipe.id == spellID then
        local batch = submit(page, professionID, recipe, spellID, count)
        local output = FC.CraftOutput
        if not currentModernSubmission(submission, spellID) or submission.count ~= count then return end
        local form, info, transaction = ordinaryModernRecipe(page, spellID)
        if not form then return end
        if output and output.CanRecordVariableBatch and output.CanRecordVariableBatch(spellID)
            and output.IsVariableRecipe(spellID, professionID) then
            batch.outputLoot = {mode = "modern", count = 0, items = {}, lines = {}, begins = submission.begins}
        elseif not submission.managed and not executionOwnsRecipe(spellID) then
            batch.outputLoot = modernItemLoot(recipe, form, info, transaction, submission, pageLevel)
        end
    end
end

local function submittedLegacy(index, count)
    modernSubmission, lastModernBegin = nil, nil
    completedOutputBatch = nil
    clear()
    local page = _G.TradeSkillFrame
    if not (shown(page) and positiveInteger(count) and count > 1 and positiveInteger(index)
        and GetTradeSkillSelectionIndex) then return end
    local selected = GetTradeSkillSelectionIndex()
    if not positiveInteger(selected) or selected ~= index then return end
    local professionID, recipe = nativeRecipe(page)
    if not recipe then return end
    local spellID = recipe.legacySpellID
    local batch = submit(page, professionID, recipe, positiveInteger(spellID) and spellID or nil, count)
    local output = FC.CraftOutput
    if not (recipe.legacy == true and safe(page.selectedSkill) and page.selectedSkill == index and safe(recipe.id)) then return end
    local linked = positiveInteger(spellID) and recipe.id == "legacy:spell:" .. spellID
    local fingerprint = recipe.legacyFingerprint
    local unlinked = safe(spellID) and spellID == nil and positiveInteger(professionID) and recipe.professionId == professionID
        and recipe.completeness == "complete" and type(fingerprint) == "string" and safe(fingerprint) and fingerprint ~= ""
        and recipe.id == "legacy:fp:" .. professionID .. ":" .. fingerprint
    if not (linked or unlinked) then return end
    local variable = output and output.IsVariableRecipe and output.IsVariableRecipe(linked and spellID or recipe, professionID)
    if linked and variable and output.CanRecordVariableBatch and output.CanRecordVariableBatch(spellID) then
        batch.outputLoot = {mode = "classic", count = 0, items = {}, lines = {}}
    elseif recipe.outputKind == "item" and not variable and not executionOwnsRecipe(linked and recipe.id or nil) then
        batch.outputLoot = fixedItemLoot("classic", recipe, recipe.outputProfile)
    end
end

local function remember(key, seen, order)
    if seen[key] then return end
    seen[key] = true
    order[#order + 1] = key
    if #order > 128 then seen[table.remove(order, 1)] = nil end
end

local function recordOutputLoot(batch, key, itemID, quantity, seen, order)
    local loot = batch.outputLoot
    local previous = loot.lines[key]
    if previous then
        if previous.itemID ~= itemID or previous.quantity ~= quantity then batch.outputLoot = nil end
        return
    end
    if seen[key] then return end
    if loot.count + quantity > batch.total then batch.outputLoot = nil; return end
    loot.items[itemID] = (loot.items[itemID] or 0) + quantity
    loot.lines[key] = {itemID = itemID, quantity = quantity}
    loot.count = loot.count + quantity
    remember(key, seen, order)
end

local function recordFixedOutput(batch, key, itemID, quantity, base, seen, order, matchingSupplement, variant, rankedKey)
    local loot = batch.outputLoot
    local previous = loot.lines[key]
    if previous then
        if previous.itemID ~= itemID or previous.quantity ~= quantity or previous.base ~= base
            or previous.variant ~= variant then batch.outputLoot = nil end
        if rankedKey and not previous.rankedConflict then
            if previous.rankedKey and previous.rankedKey ~= rankedKey then
                previous.rankedKey, previous.rankedConflict = nil, true
            else
                previous.rankedKey = rankedKey
            end
        end
        return
    end
    if seen[key] and not matchingSupplement then return end
    local guid = batch.lastStartedGUID
    if loot.castLines[guid] or not positiveInteger(quantity) or quantity < loot.minimum
        or (loot.maximum and quantity > loot.maximum)
        or (base and (base < loot.minimum or loot.maximumBase and base > loot.maximumBase)) then
        remember(key, seen, order)
        batch.outputLoot = nil
        return
    end
    loot.lines[key] = {itemID = itemID, quantity = quantity, base = base, variant = variant, rankedKey = rankedKey}
    loot.castLines[guid] = key
    loot.quantity = loot.quantity + quantity
    loot.count = loot.count + 1
    if variant then
        variant.quantity = variant.quantity + quantity
        if loot.levelVariants then variant.casts = variant.casts + 1 end
    end
    remember(key, seen, order)
end

local function observeOutputLoot(message, lineID, sender)
    local batch = active or completedOutputBatch
    local loot = batch and batch.outputLoot
    local parse = FC.Execution and FC.Execution.ParseCreatedItem
    if not (parse and positiveInteger(lineID) and safe(message) and type(message) == "string" and safe(sender)) then return end
    if sender and sender ~= "" then
        local player = UnitGUID and UnitGUID("player")
        if not safe(player) or sender ~= player then return end
    end
    local itemID, quantity = parse(message)
    if not (positiveInteger(itemID) and positiveInteger(quantity)) then return end
    if not (loot and loot.mode == "classic" and batch.lastStartedGUID)
        or loot.sourceClosed and not loot.lines[lineID] then
        remember(lineID, seenLootLines, lootLineOrder)
    elseif loot.itemID then
        if loot.lines[lineID] or itemID == loot.itemID then
            recordFixedOutput(batch, lineID, itemID, quantity, nil, seenLootLines, lootLineOrder)
        else
            remember(lineID, seenLootLines, lootLineOrder)
        end
    elseif loot.lines[lineID] or FC.CraftOutput.IsVariableMainItem(batch.spellID, itemID) then
        recordOutputLoot(batch, lineID, itemID, quantity, seenLootLines, lootLineOrder)
    else
        remember(lineID, seenLootLines, lootLineOrder)
    end
end

local function observeOutputOperation(data)
    if not (readableTable(data)
        and positiveInteger(data.operationID) and positiveInteger(data.itemID)
        and safe(data.firstCraftReward) and not data.firstCraftReward
        and safe(data.isEnchant) and not data.isEnchant and safe(data.bonusCraft) and not data.bonusCraft) then return end
    local operation, itemID = data.operationID, data.itemID
    local batch = active or completedOutputBatch
    local loot = batch and batch.outputLoot
    if not (loot and loot.mode == "modern" and loot.begins > 0 and batch.lastStartedGUID) then
        remember(operation, seenOperations, operationOrder)
        return
    end
    local matchingSupplement = loot.supplementalOperations
        and loot.supplementalOperations[operation] == batch.lastStartedGUID
    if not loot.lines[operation] and seenOperations[operation] and not matchingSupplement then return end
    if loot.itemID then
        local group = loot.qualityItems and loot.qualityItems[itemID]
        local variant
        if group then
            if loot.levelVariants then
                local candidate = call(FC.CraftOutputModern, "MatchLeveledQualityResult", loot.levelVariants,
                    itemID, data.craftingQuality, data.hyperlink)
                variant = candidate and loot.variants[candidate.craftingQuality]
            else
                variant = observedQuality(group, data)
            end
        end
        if group and not variant then
            remember(operation, seenOperations, operationOrder)
            batch.outputLoot = nil
        elseif variant or (not loot.qualityItems and itemID == loot.itemID) then
            local quality = data.craftingQuality
            if loot.outputVariantKey and (not safe(quality) or (quality ~= nil and quality ~= 0)
                or call(FC.InventoryAdapter, "CraftVariantKey", itemID, data.hyperlink) ~= loot.outputVariantKey) then
                remember(operation, seenOperations, operationOrder)
                batch.outputLoot = nil
                return
            end
            local total, base = FC.CraftOutput.CraftResultCounts(data)
            local rankedKey
            if variant and not loot.levelVariants and positiveInteger(quality) and quality == variant.craftingQuality then
                local linkRank = group.onlyRank and call(C_TradeSkillUI, "GetItemCraftedQualityByItemInfo", data.hyperlink)
                if not positiveInteger(linkRank) or linkRank == quality then
                    rankedKey = call(FC.InventoryAdapter, "CraftVariantKey", itemID, data.hyperlink)
                end
            end
            recordFixedOutput(batch, operation, itemID, total, base, seenOperations, operationOrder, matchingSupplement,
                variant, rankedKey)
        elseif not loot.lines[operation] then
            -- A byproduct can precede the primary packet for the same operation.
            -- A later batch still must not accept a replay of this operation.
            loot.supplementalOperations = loot.supplementalOperations or {}
            loot.supplementalOperations[operation] = batch.lastStartedGUID
            remember(operation, seenOperations, operationOrder)
        end
        return
    end
    if not loot.lines[operation] and not FC.CraftOutput.IsVariableMainItem(batch.spellID, itemID) then
        remember(operation, seenOperations, operationOrder)
        return
    end
    local quantity = FC.CraftOutput.CraftResultCounts(data)
    local started = batch.completed
    for _ in pairs(batch.casts) do started = started + 1 end
    if quantity ~= 1 or not loot.lines[operation] and loot.count >= started then
        remember(operation, seenOperations, operationOrder)
        batch.outputLoot = nil
        return
    end
    recordOutputLoot(batch, operation, itemID, quantity, seenOperations, operationOrder)
end

local function observeModernBegin(spellID)
    local loot = active and active.outputLoot
    if loot and loot.mode == "modern" then
        if not positiveInteger(spellID) or spellID ~= active.spellID or loot.begins == active.total then
            active.outputLoot = nil
        else
            loot.begins = loot.begins + 1
        end
        return
    end
    if completedOutputBatch and completedOutputBatch.outputLoot and completedOutputBatch.outputLoot.mode == "modern" then
        completedOutputBatch = nil
    end
    if modernSubmission then
        if currentModernSubmission(modernSubmission, spellID) and modernSubmission.begins < modernSubmission.count then
            modernSubmission.begins = modernSubmission.begins + 1
        else
            modernSubmission = nil
        end
    elseif positiveInteger(spellID) and GetTime then
        lastModernBegin = {spellID = spellID, at = GetTime()}
    end
end

local function saveLeveledQualityBatch(catalog, batch, loot)
    local rows = {}
    for _, variant in ipairs(loot.variants) do
        if variant.casts > 0 then rows[#rows + 1] = variant end
    end
    if #rows == 1 and catalog.RecordNativeCraftBatch then
        local row = rows[1]
        local output = {kind = "item", id = row.itemID, quantity = row.quantity, craftingQuality = row.craftingQuality}
        catalog.RecordNativeCraftBatch(batch.recipeId, row.itemID, row.quantity, batch.completed, {output},
            loot.recipeLevel, row.outputVariantKey)
    elseif #rows > 1 and catalog.RecordNativeLeveledQualityBatch then
        catalog.RecordNativeLeveledQualityBatch(batch.recipeId, loot.recipeLevel, batch.completed, rows)
    end
end

local function saveRankedBatch(catalog, batch, loot)
    local byVariant, rows = {}, {}
    for _, result in pairs(loot.lines) do
        if not result.rankedKey or not result.variant then return end
        local rank = result.variant.craftingQuality
        local key = rank .. "\031" .. result.rankedKey
        local row = byVariant[key]
        if not row then
            row = {itemID = result.itemID, craftingQuality = rank, outputVariantKey = result.rankedKey,
                quantity = 0, casts = 0}
            byVariant[key], rows[#rows + 1] = row, row
        end
        row.quantity, row.casts = row.quantity + result.quantity, row.casts + 1
    end
    if #rows == 1 then
        local row = rows[1]
        local output = {kind = "item", id = row.itemID, craftingQuality = row.craftingQuality, quantity = row.quantity}
        catalog.RecordNativeCraftBatch(batch.recipeId, row.itemID, row.quantity, batch.completed, {output},
            nil, row.outputVariantKey, row.craftingQuality)
    elseif #rows > 1 and catalog.RecordNativeRankedBatch then
        catalog.RecordNativeRankedBatch(batch.recipeId, batch.completed, rows)
    end
end

local function finishOutputBatch(batch)
    if not batch.outputLoot or not (C_Timer and C_Timer.After) then return end
    completedOutputBatch = batch
    C_Timer.After(outputGrace, function()
        if completedOutputBatch ~= batch then return end
        completedOutputBatch = nil
        local loot = batch.outputLoot
        local catalog = FC.Catalog
        if not loot or loot.count ~= batch.completed or not catalog then return end
        if loot.itemID then
            if loot.mode == "classic" and batch.completed == 1 then
                local result = loot.lines[loot.castLines[batch.finishedGUID]]
                if result and catalog.RecordCraftOutput then
                    catalog.RecordCraftOutput(batch.recipeId, loot.itemID, result.itemID, result.quantity)
                end
            elseif loot.levelVariants then
                saveLeveledQualityBatch(catalog, batch, loot)
            elseif catalog.RecordNativeCraftBatch then
                local variants
                if loot.variants then
                    variants = {}
                    for _, variant in ipairs(loot.variants) do
                        if variant.quantity > 0 then variants[#variants + 1] = variant end
                    end
                    table.sort(variants, function(a, b)
                        if a.id == b.id then return a.craftingQuality < b.craftingQuality end
                        return a.id < b.id
                    end)
                end
                catalog.RecordNativeCraftBatch(batch.recipeId, loot.itemID, loot.quantity, batch.completed, variants,
                    loot.recipeLevel, loot.outputVariantKey)
                if variants then saveRankedBatch(catalog, batch, loot) end
            end
            return
        end
        if not catalog.RecordVariableCraftOutput then return end
        local outputs = {}
        for itemID, quantity in pairs(loot.items) do outputs[#outputs + 1] = {kind = "item", id = itemID, quantity = quantity} end
        table.sort(outputs, function(a, b) return a.id < b.id end)
        catalog.RecordVariableCraftOutput(batch.spellID, outputs, batch.completed)
    end)
end

local function attach()
    if not hooksecurefunc then return end
    local native = _G.ProfessionsFrame
    local page = native and native.CraftingPage
    if page and not hookedPages[page] and type(page.CreateInternal) == "function" then
        hooksecurefunc(page, "CreateInternal", submittedModern)
        hookedPages[page] = true
    end
    local api = C_TradeSkillUI
    if api and not hookedCraftAPIs[api] and type(api.CraftRecipe) == "function" then
        hooksecurefunc(api, "CraftRecipe", submittedCraftRecipe)
        hookedCraftAPIs[api] = true
    end
    if not hookedLegacy and type(DoTradeSkill) == "function" then
        hooksecurefunc("DoTradeSkill", submittedLegacy)
        hookedLegacy = true
    end
end

function Native.GetActiveBatch()
    if active and active.lastStartedGUID then return active end
end

local function acknowledgeNativeStop(batch, lastGUID)
    if active ~= batch or batch.lastStartedGUID ~= lastGUID then return end
    local getRecasts = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts
    if getRecasts then
        local ok, remaining = pcall(getRecasts)
        if not ok or not safe(remaining) or remaining ~= 0 then return end
    end
    local casting = UnitCastingInfo and UnitCastingInfo("player")
    if not safe(casting) or casting ~= nil then return end

    local loot = batch.outputLoot
    if FC.enchantingTarget == "forever" and getRecasts and UnitCastingInfo
        and batch.completed > 1 and batch.completed < batch.total and batch.finishedGUID == lastGUID
        and not next(batch.casts) and loot and loot.mode == "modern" and loot.itemID
        and not loot.qualityItems and not loot.recipeLevel then
        -- Allow the final successful cast's result packet to arrive during the usual output grace period.
        finishOutputBatch(batch)
    end
    clear()
end

local events = CreateFrame("Frame")
for _, event in ipairs({"ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_DATA_SOURCE_CHANGING",
    "CHAT_MSG_LOOT", "PLAYER_ENTERING_WORLD", "TRADE_SKILL_CRAFT_BEGIN", "TRADE_SKILL_ITEM_CRAFTED_RESULT",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
    "UPDATE_TRADESKILL_CAST_STOPPED"}) do
    local registered = false
    if events.RegisterUnitEvent and event:find("^UNIT_SPELLCAST_") then
        local ok, accepted = pcall(events.RegisterUnitEvent, events, event, "player")
        registered = ok and accepted == true
    end
    if not registered then pcall(events.RegisterEvent, events, event) end
end

events:SetScript("OnEvent", function(_, event, unit, guid, spellID, ...)
    if event == "ADDON_LOADED" then
        if unit == addonName or unit == "Blizzard_Professions" or unit == "Blizzard_TradeSkillUI" then attach() end
        return
    elseif event == "TRADE_SKILL_SHOW" then
        attach()
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        completedOutputBatch, modernSubmission, lastModernBegin = nil, nil, nil
        seenLootLines, lootLineOrder = {}, {}
        seenOperations, operationOrder = {}, {}
        clear()
        return
    elseif event == "TRADE_SKILL_CLOSE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGING" then
        local batch = completedOutputBatch
        local loot = batch and batch.outputLoot
        if loot and loot.mode == "classic" and loot.itemID and loot.count == batch.completed
            and loot.castLines[batch.finishedGUID] then
            loot.sourceClosed = true
        else
            completedOutputBatch = nil
        end
        modernSubmission, lastModernBegin = nil, nil
        clear()
        return
    elseif event == "CHAT_MSG_LOOT" then
        observeOutputLoot(unit, select(8, ...))
        return
    elseif event == "TRADE_SKILL_CRAFT_BEGIN" then
        observeModernBegin(unit)
        return
    elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        observeOutputOperation(unit)
        return
    end
    local batch = active
    if not batch then return end
    if event == "UPDATE_TRADESKILL_CAST_STOPPED" then
        if batch.lastStartedGUID and batch.page ~= _G.TradeSkillFrame and safe(unit) and unit == false then
            -- Let this operation's success settle before checking that the batch has ended.
            local lastGUID = batch.lastStartedGUID
            if C_Timer and C_Timer.After then
                C_Timer.After(0, function() acknowledgeNativeStop(batch, lastGUID) end)
            else
                acknowledgeNativeStop(batch, lastGUID)
            end
        end
        return
    end
    if not (safe(unit) and unit == "player" and safe(guid) and type(guid) == "string" and guid ~= ""
        and positiveInteger(spellID)) then return end
    if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_DELAYED" then
        local cast = playerCast(guid, spellID)
        observe(batch, cast)
        return
    end
    local cast = batch.casts[guid]
    if not cast or cast.spellID ~= spellID then return end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        batch.casts[guid], batch.finishedGUID = nil, guid
        batch.completed = batch.completed + 1
        if batch.completed >= batch.total then
            finishOutputBatch(batch)
            clear()
            return
        end
        batch.totalSeconds = batch.totalSeconds + (cast.endTimeMs - cast.startTimeMs) / 1000
        batch.secondsPerCraft = batch.totalSeconds / batch.completed
        FC.CraftBatch.FinishCastTiming(batch, cast)
        if batch.cast == cast then batch.cast = nil end
        if not batch.cast then expireAfter(batch, eventGrace) end
        refresh()
    elseif event == "UNIT_SPELLCAST_STOP" then
        -- STOP and SUCCEEDED can arrive in either order. The next cast can still follow.
        if batch.cast == cast then
            batch.cast = nil
            expireAfter(batch, eventGrace)
            refresh()
        end
    else
        local loot = batch.outputLoot
        if event == "UNIT_SPELLCAST_INTERRUPTED" and guid == batch.lastStartedGUID and batch.completed > 0
            and loot and loot.mode == "classic" and loot.itemID and loot.count == batch.completed
            and not loot.castLines[guid] then
            finishOutputBatch(batch)
        end
        clear()
    end
end)

attach()
