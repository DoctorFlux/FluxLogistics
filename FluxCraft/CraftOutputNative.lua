local _, FC = ...
if not CreateFrame or FC.disabled and FC.enchantingTarget ~= "retail" then return end

local Native = {}
FC.CraftOutputNative = Native

local L = FC.L
local forms = setmetatable({}, {__mode = "k"})
local previews = setmetatable({}, {__mode = "k"})
local legacy = {}
local events, pending, changing, legacyHooked, legacyCraftHooked, tooltipHooked, silasActive, customerOrderForm
local selectedOutput, selectedSalvage, selectedVariable
local variableHover, variableTooltip, dedicatedStudyHooked, recipeLevelMenuHooked
local auraPending
local hookedRecipeTracker, recipeBaseTooltipOwner, recipeListHoverRegistry
local appendMinimizedSearchTooltip
local recipeHover, refreshRecipeHover, recipeTooltipSourceChanging
local recipeListHoverRows = setmetatable({}, {__mode = "k"})

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value >= 1 and value < math.huge and value % 1 == 0
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function call(object, method, ...)
    local fn = object and object[method]
    if type(fn) ~= "function" then return end
    local ok, a, b = pcall(fn, ...)
    if ok and safe(a) and safe(b) then return a, b end
end

local function visible(frame)
    return frame and frame.IsVisible and frame:IsVisible()
end

local function foreignSession()
    return changing or FC.Catalog and FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession()
end

local function canPaint(frame)
    return frame and not (InCombatLockdown and InCombatLockdown())
        and not (frame.IsForbidden and frame:IsForbidden())
end

local function range(minimum, maximum)
    if maximum > minimum then return L.recipeYieldRange:format(minimum, maximum) end
    return tostring(minimum)
end

local function displayMaximum(profile)
    local possible = profile.possibleOutputMax
    return positiveInteger(possible) and math.max(possible, profile.outputMax) or profile.outputMax
end

local function appendOutputRange(tooltip, profile, label)
    local output = FC.CraftOutput
    local before = output and output.BeforeBonusMaximum and output.BeforeBonusMaximum(profile, profile.outputMin)
    if before then
        tooltip:AddLine(L.recipeOutputBeforeBonus:format(range(profile.outputMin, before)), 1, 0.82, 0, true)
        return
    end
    local quantity = range(profile.outputMin, displayMaximum(profile))
    if tooltip.AddDoubleLine then tooltip:AddDoubleLine(label, quantity, 1, 0.82, 0, 1, 1, 1)
    else tooltip:AddLine(label .. "  " .. quantity) end
end

local function appendProfileNotes(tooltip, profile, personal)
    local output = FC.CraftOutput
    local specialization = output.SpecializationText and output.SpecializationText(profile)
    if specialization then tooltip:AddLine(specialization, 1, 1, 1, true) end
    local bonus = output.BonusText and output.BonusText(profile, personal)
    if bonus and bonus ~= "" then tooltip:AddLine(bonus, 1, 1, 1, true) end
end

local function restoreCount(state)
    if not state.applied or not canPaint(state.icon) then return end
    local current = state.count:GetText()
    if safe(current) and current == state.applied then
        state.count:SetText(state.original)
        if state.shadow and state.shadow.SetShown then state.shadow:SetShown(state.originalShadow) end
    end
    state.applied, state.original, state.originalShadow = nil, nil, nil
end

local function applyCount(state, icon, count, shadow, recipe, profile, quality, variable, salvage, enchant)
    if state.icon ~= icon then
        if state.icon then previews[state.icon] = nil end
        restoreCount(state)
        state.icon, state.count, state.shadow = icon, count, shadow
        state.applied, state.original, state.originalShadow = nil, nil, nil
    end
    if icon then
        previews[icon] = (profile or variable or salvage or enchant) and {profile = profile, recipe = recipe,
            personal = not state.orderView, baseOnly = state.baseOnly, quality = quality, variable = variable,
            salvage = salvage, enchant = enchant, orderView = state.orderView, orderScope = state.orderScope} or nil
    end
    local maximum = profile and displayMaximum(profile)
    local uncappedBonus = profile and recipe.legacy == true and not profile.skillOutput
        and profile.bonusKnown == true and profile.bonusPossible == true and not profile.possibleOutputMax
    if not (profile and canPaint(icon) and count and count.GetText and count.SetText)
        or not uncappedBonus and not recipe.recipeLevel and not recipe.stockQuantityFallback
        and profile.outputMin == recipe.baseOutputMin and maximum == recipe.baseOutputMax then
        restoreCount(state)
        return
    end
    local original = count:GetText()
    if not safe(original) then return end
    if not state.applied or original ~= state.applied then
        state.original = original
        state.originalShadow = shadow and shadow.IsShown and shadow:IsShown() or false
    end
    local text = uncappedBonus and L.graphBonusAmount:format(profile.outputMin)
        or maximum > 1 and range(profile.outputMin, maximum) or ""
    count:SetText(text)
    if not uncappedBonus and count.GetStringWidth and count:GetStringWidth() > 39 and maximum > profile.outputMin
        and maximum == profile.outputMax then
        -- Use Blizzard's compact icon convention. The tooltip retains the precise range.
        text = "~" .. math.floor((profile.outputMin + maximum) / 2)
        count:SetText(text)
    end
    if shadow and shadow.SetShown then shadow:SetShown(maximum > 1) end
    state.applied = text
end

local function resolve(recipe, context)
    if not (recipe and FC.CraftOutput and FC.CraftOutput.Resolve) then return end
    local profile = FC.CraftOutput.Resolve(recipe, context)
    if profile and positiveInteger(profile.outputMin) and positiveInteger(profile.outputMax)
        and profile.outputMax >= profile.outputMin then return profile end
end

local function ordinaryVariableTransaction(form, recipeID)
    local transaction = call(form, "GetTransaction", form)
    if not readableTable(transaction) or call(transaction, "GetRecipeID", transaction) ~= recipeID
        or call(transaction, "HasRecraftAllocation", transaction) ~= false then return false end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    if itemType == nil or not readableTable(schematic) or not safe(schematic.recipeID) or schematic.recipeID ~= recipeID
        or not safe(schematic.recipeType) or schematic.recipeType ~= itemType
        or not safe(schematic.isRecraft) or schematic.isRecraft then return false end
    local readTarget = transaction.GetAllocationItemGUID
    if type(readTarget) ~= "function" then return false end
    local ok, target = pcall(readTarget, transaction)
    return ok and safe(target) and target == nil, schematic
end

local function variableOutput(recipe, context)
    local output = FC.CraftOutput
    if not (recipe and output and output.GetVariableOutput) then return end
    local profile = output.GetVariableOutput(recipe, context)
    if not profile then return end
    local form = context.form
    if form and profile.kind ~= "location" then
        if not ordinaryVariableTransaction(form, recipe.recipeID) then return nil, true end
        if profile.kind ~= "skill" and (form.isRecraftOverride
            or call(Professions, "InLocalCraftingMode") ~= true) then return nil, true end
    end
    local material = profile.transmutation
    local thaumaturgy = FC.CraftOutputThaumaturgy
    if form and material and material.qualityBased and thaumaturgy and thaumaturgy.ReadVariableTransmutationQuality then
        local modern = FC.CraftOutputModern
        if modern and modern.ReadSelectedVariableOperation then
            local operation, info = modern.ReadSelectedVariableOperation(recipe.recipeID, form)
            material.craftingQuality = thaumaturgy.ReadVariableTransmutationQuality(material, info, operation)
        end
    end
    return profile, true
end

local function itemID(link)
    if type(link) == "string" then return tonumber(link:match("item:(%d+)")) end
end

local function legacySpellID(link)
    if type(link) == "string" then return tonumber(link:match("|Henchant:(%d+)") or link:match("|Hspell:(%d+)")) end
end

local function legacyProfession(frame)
    local name = call(_G, "GetTradeSkillLine")
    if not name or name == "" then return end
    if name ~= legacy.professionName or not positiveInteger(legacy.professionID) then
        local clients = FC.Clients
        local id = clients and clients.CurrentProfessionID and clients.CurrentProfessionID(nil, frame)
        local alchemy = call(C_Spell, "GetSpellName", 2259) or call(_G, "GetSpellInfo", 2259)
        local enchanting = call(C_Spell, "GetSpellName", 7411) or call(_G, "GetSpellInfo", 7411)
        if name == alchemy then id = 171 end
        if name == enchanting then id = 333 end
        legacy.professionName, legacy.professionID = name, id
    end
    return legacy.professionID
end

local function verifiedStockYield(recipe, rawMinimum, rawMaximum)
    local output = FC.CraftOutput
    local read = output and (rawMinimum == nil and rawMaximum == nil and output.ReadVerifiedStockYield
        or output.ReadMissingStockYield)
    if read and positiveInteger(recipe.professionId) and positiveInteger(recipe.outputItemID) then
        local minimum, maximum = read(recipe, rawMinimum, rawMaximum)
        if positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum then
            recipe.stockQuantityFallback = true
            return minimum, maximum
        end
    end
end

local function legacySelectedRow(frame)
    if not visible(frame) or not safe(frame.selectedSkill) then return end
    local index = call(_G, "GetTradeSkillSelectionIndex")
    if positiveInteger(index) and (frame.selectedSkill == nil or frame.selectedSkill == index) then return index end
end

local function proveLinklessMortar(frame, recipe)
    if recipe.legacySpellID then return true end
    local output = FC.CraftOutput
    local professionID = output and output.ProfessionID and output.ProfessionID(recipe)
    local reload = call(FC.CraftOutputEngineering, "Get", 13240, professionID)
    if not reload or recipe.outputItemID ~= reload.nominalItemID then return true end

    -- Fabrication and reload share the product link. Reuse the complete, live native row identity.
    local catalog = FC.Catalog
    if not (catalog and catalog.MatchLegacyLive) then return end
    local profession, live = call(catalog, "GetNativePrioritySelection", frame, true)
    if not (profession == recipe.professionId and readableTable(live) and live.legacy == true
        and live.legacySpellID == nil and live.name == recipe.name and live.professionName == recipe.professionName
        and type(live.legacyFingerprint) == "string"
        and (live.variableOutputRecipeID == reload.recipeID or live.outputItemID == recipe.outputItemID)
        and legacySelectedRow(frame) == recipe.legacyIndex) then return end
    recipe.legacyFingerprint, recipe.legacyOutputEvidence = live.legacyFingerprint, live
    return true
end

local function legacyRecipe(frame)
    local index = legacySelectedRow(frame)
    if not positiveInteger(index) then return end
    local name, difficulty = call(_G, "GetTradeSkillInfo", index)
    if not name or not difficulty or difficulty == "header" or difficulty == "subheader" then return end
    local outputItemID = itemID(call(_G, "GetTradeSkillItemLink", index))
    local spellID = legacySpellID(call(_G, "GetTradeSkillRecipeLink", index))
    local professionId = legacyProfession(frame)
    local recipe = {legacy = true, legacyIndex = index, legacySpellID = spellID or nil, professionId = professionId, name = name,
        professionName = legacy.professionName, outputItemID = outputItemID}
    local quantity = _G.GetTradeSkillNumMade
    if not outputItemID or type(quantity) ~= "function" then return nil, recipe end
    local ok, minimum, maximum = pcall(quantity, index)
    if not ok or not safe(minimum) or not safe(maximum) then return nil, recipe end
    if (minimum == nil or maximum == nil) and positiveInteger(spellID)
        and call(C_TradeSkillUI, "IsDataSourceChanging") ~= true then
        if professionId == 40 and (difficulty == "optimal" or difficulty == "medium"
            or difficulty == "easy" or difficulty == "trivial") then
            recipe.learned = true
        end
        local recoveredMinimum, recoveredMaximum = verifiedStockYield(recipe, minimum, maximum)
        minimum, maximum = recoveredMinimum or minimum, recoveredMaximum or maximum
    end
    maximum = maximum or minimum
    if not (positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum) then return nil, recipe end
    if not proveLinklessMortar(frame, recipe) then return nil, recipe end
    recipe.outputKind, recipe.baseOutputMin, recipe.baseOutputMax = "item", minimum, maximum
    return recipe
end

local function matchesLegacyPreview(preview, index)
    local recipe = preview and preview.recipe
    if not recipe or recipe.legacyIndex ~= index then return end
    local name, difficulty = call(_G, "GetTradeSkillInfo", index)
    return name == recipe.name and difficulty and difficulty ~= "header" and difficulty ~= "subheader"
        and recipe.professionName == call(_G, "GetTradeSkillLine")
        and recipe.legacySpellID == legacySpellID(call(_G, "GetTradeSkillRecipeLink", index))
        and recipe.outputItemID == itemID(call(_G, "GetTradeSkillItemLink", index))
        and (not recipe.legacyOutputEvidence
            or call(FC.Catalog, "MatchLegacyLive", recipe.legacyOutputEvidence, index) == true)
end

local function refreshLegacy()
    local frame, icon = _G.TradeSkillFrame, _G.TradeSkillSkillIcon
    if not icon then return end
    local recipe, identity
    if visible(frame) and not foreignSession() then recipe, identity = legacyRecipe(frame) end
    local context = {native = true}
    local variable = variableOutput(recipe or identity, context)
    local profile = not variable and resolve(recipe, context)
    applyCount(legacy, icon, _G.TradeSkillSkillIconCount, nil, recipe or identity, profile, nil, variable)
    if recipe and FC.ClassicProfessions and FC.ClassicProfessions.surfaces then
        local surface = FC.ClassicProfessions.surfaces[frame]
        if surface and surface.insight then surface.insight:Refresh() end
    end
end

local function modernProfession(recipeID)
    local skill = call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeID)
    if readableTable(skill) then
        return positiveInteger(skill.parentProfessionID) and skill.parentProfessionID
            or positiveInteger(skill.professionID) and skill.professionID or nil
    end
end

local function schematicRecipe(recipeID, schematic, info, fallbackForm)
    if not positiveInteger(recipeID) or not readableTable(schematic) or not safe(schematic.isRecraft)
        or schematic.isRecraft then return end
    if not safe(schematic.recipeID) or schematic.recipeID and schematic.recipeID ~= recipeID then return end
    local recipeTypes = Enum and Enum.TradeskillRecipeType
    local recipeType = schematic.recipeType
    if not safe(recipeType) or recipeTypes and recipeType ~= nil and recipeType ~= recipeTypes.Item then return end
    local minimum, maximum = schematic.quantityMin, schematic.quantityMax
    if not safe(minimum) or not safe(maximum) then return end
    local missing = minimum == nil and maximum == nil
    if missing and not fallbackForm then return end
    if maximum == nil then maximum = minimum end
    if not missing and not (positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum) then return end
    local outputItemID = schematic.outputItemID
    local api = C_TradeSkillUI
    if not positiveInteger(outputItemID) then
        outputItemID = itemID(call(api, "GetRecipeItemLink", recipeID))
        if not outputItemID then return end
    end
    local recipe = {recipeID = recipeID, professionId = info and modernProfession(recipeID), info = info, schematic = schematic,
        name = info and info.name, outputKind = "item", outputItemID = outputItemID}
    if missing then
        local profession = call(api, "GetBaseProfessionInfo")
        local ordinary, selected = ordinaryVariableTransaction(fallbackForm, recipeID)
        if not (positiveInteger(recipe.professionId) and readableTable(profession) and safe(profession.professionID)
            and profession.professionID == recipe.professionId and schematic.recipeID == recipeID
            and call(Professions, "InLocalCraftingMode") == true and safe(fallbackForm.isRecraftOverride)
            and not fallbackForm.isRecraftOverride and safe(info.supportsQualities) and not info.supportsQualities
            and safe(info.qualityItemIDs) and (info.qualityItemIDs == nil or readableTable(info.qualityItemIDs)
                and #info.qualityItemIDs <= 1) and ordinary and positiveInteger(selected.outputItemID)
            and selected.outputItemID == outputItemID and safe(selected.quantityMin) and selected.quantityMin == nil
            and safe(selected.quantityMax) and selected.quantityMax == nil) then return end
        minimum, maximum = verifiedStockYield(recipe)
        if minimum == nil then return end
    end
    recipe.baseOutputMin, recipe.baseOutputMax = minimum, maximum
    return recipe
end

local function personalItemRecipeInfo(form)
    if not form or form.isInspection or form.isRecraft or form.forCraftingOrders then return end
    local api = C_TradeSkillUI
    if api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true
        or call(api, "IsDataSourceChanging") == true then return end
    local info = call(form, "GetRecipeInfo", form)
    if readableTable(info) and safe(info.learned) and info.learned == true and positiveInteger(info.recipeID)
        and safe(info.isRecraft) and not info.isRecraft and safe(info.isDummyRecipe) and not info.isDummyRecipe
        and safe(info.isEnchantingRecipe) and not info.isEnchantingRecipe
        and safe(info.isGatheringRecipe) and not info.isGatheringRecipe and safe(info.isSalvageRecipe)
        and not info.isSalvageRecipe then return info end
end

local function modernRecipe(form, personal)
    local info = personalItemRecipeInfo(form)
    if not info then return end
    local schematic, leveled = form.recipeSchematic
    local unlocked = info.unlockedRecipeLevel
    if positiveInteger(unlocked) and unlocked > 1 then
        leveled, schematic = call(FC.CraftOutputModern, "ReadSelectedLeveledOutput", info.recipeID, form)
    end
    local fallbackForm = personal and safe(unlocked) and (unlocked == nil or unlocked == 0 or unlocked == 1) and form
    local recipe = schematicRecipe(info.recipeID, schematic, info, fallbackForm)
    if recipe then
        recipe.recipeLevel, recipe.selectedOutput = leveled and leveled.recipeLevel, leveled
        return recipe
    end
    return nil, {recipeID = info.recipeID, professionId = modernProfession(info.recipeID), info = info, name = info.name}
end

local function personalCraftingForm()
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    local form = page and page.SchematicForm
    if visible(form) and not foreignSession() then return form end
end

local function personalForm()
    local form = personalCraftingForm()
    if form and visible(form.OutputIcon) then return form end
end

local function salvageInputButton(form)
    local slot = form and form.salvageSlot
    return slot and slot.Button
end

function Native.GetSelectedVariableOutput(recipeID)
    if not positiveInteger(recipeID) then return end
    local form = personalForm()
    if not form then return end
    local recipe, fallback = modernRecipe(form)
    recipe = recipe or fallback
    if not recipe or recipe.recipeID ~= recipeID then return end
    local profile = variableOutput(recipe, {native = true, form = form})
    return profile
end

local function readSelectedSalvage(form, expectedRecipe)
    local receipts, api = FC.CraftOutputReceipts, C_TradeSkillUI
    if not form or not receipts or not receipts.GetSalvageSelection or form.forCraftingOrders
        or not safe(form.isRecraftOverride) or form.isRecraftOverride
        or (api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true)
        or call(api, "IsDataSourceChanging") == true
        or (Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true) then return end
    local recipeID, inputItemID, inputQuantity, guid = receipts.GetSalvageSelection(form)
    if not positiveInteger(recipeID) or not positiveInteger(inputItemID)
        or (expectedRecipe and expectedRecipe ~= recipeID) then return end
    local salvage = FC.CraftOutputSalvage
    local bonus = salvage and salvage.Read and salvage.Read(recipeID, inputItemID)
    local modern = FC.CraftOutputModern
    local operationBonus = modern and modern.ReadSelectedSalvageBonus
        and modern.ReadSelectedSalvageBonus(recipeID, form, inputItemID, guid)
    local info = call(form, "GetRecipeInfo", form)
    return {recipeID = recipeID, inputItemID = inputItemID, inputQuantity = inputQuantity,
        name = readableTable(info) and info.name or nil, bonus = bonus, operationBonus = operationBonus}
end

function Native.GetSelectedSalvageOutput(recipeID)
    if positiveInteger(recipeID) then return readSelectedSalvage(personalForm(), recipeID) end
end

local function readSelectedEnchant(form)
    local api = C_TradeSkillUI
    local types = Enum and Enum.TradeskillRecipeType
    if not (form and types and types.Enchant ~= nil and call(Professions, "InLocalCraftingMode") == true)
        or (api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true)
        or call(api, "IsDataSourceChanging") == true then return end
    for _, flag in ipairs({"isInspection", "isRecraft", "isRecraftOverride", "forCraftingOrders"}) do
        if not safe(form[flag]) or form[flag] then return end
    end
    local info = call(form, "GetRecipeInfo", form)
    if not (readableTable(info) and positiveInteger(info.recipeID) and safe(info.learned) and info.learned == true
        and safe(info.isEnchantingRecipe) and info.isEnchantingRecipe == true) then return end
    for _, flag in ipairs({"isRecraft", "isSalvageRecipe", "isDummyRecipe", "isGatheringRecipe"}) do
        if not safe(info[flag]) or info[flag] then return end
    end
    local transaction = call(form, "GetTransaction", form)
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == info.recipeID
        and call(transaction, "HasRecraftAllocation", transaction) == false) then return end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    if not (readableTable(schematic) and schematic == form.recipeSchematic and safe(schematic.recipeID)
        and schematic.recipeID == info.recipeID and safe(schematic.recipeType) and schematic.recipeType == types.Enchant
        and safe(schematic.isRecraft) and schematic.isRecraft == false) then return end

    local readTarget = transaction.GetEnchantAllocation
    if type(readTarget) ~= "function" then return end
    local ok, target = pcall(readTarget, transaction)
    if not ok or not safe(target) then return end
    local profile = {recipeID = info.recipeID, name = info.name}
    if target then
        if not readableTable(target) then return end
        local guid, targetItem = call(target, "GetItemGUID", target), call(target, "GetItemID", target)
        if type(guid) ~= "string" or guid == "" or not positiveInteger(targetItem)
            or call(transaction, "GetAllocationItemGUID", transaction) ~= guid then return end
        profile.targetGUID, profile.targetItemID = guid, targetItem
        profile.scroll = call(api, "CanStoreEnchantInItem", guid) == true or nil
    end
    return profile
end

local function readSelectedRecraft(form)
    local api = C_TradeSkillUI
    local types = Enum and Enum.TradeskillRecipeType
    if not (safe(form.isRecraft) and form.isRecraft == true and types and types.Item ~= nil
        and call(Professions, "InLocalCraftingMode") == true)
        or (api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true)
        or call(api, "IsDataSourceChanging") == true then return end
    for _, flag in ipairs({"isInspection", "forCraftingOrders"}) do
        if not safe(form[flag]) or form[flag] then return end
    end
    local info = call(form, "GetRecipeInfo", form)
    if not (readableTable(info) and positiveInteger(info.recipeID) and safe(info.learned) and info.learned == true) then return end
    local transaction = call(form, "GetTransaction", form)
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == info.recipeID
        and call(transaction, "HasRecraftAllocation", transaction) == true) then return end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    if not (readableTable(schematic) and schematic == form.recipeSchematic and safe(schematic.recipeID)
        and schematic.recipeID == info.recipeID and safe(schematic.recipeType) and schematic.recipeType == types.Item
        and safe(schematic.isRecraft) and schematic.isRecraft == true) then return end

    local guid, orderID = call(transaction, "GetRecraftAllocation", transaction)
    if type(guid) ~= "string" or guid == "" or orderID ~= nil
        or call(transaction, "GetAllocationItemGUID", transaction) ~= guid then return end
    local location = call(C_Item, "GetItemLocation", guid)
    local targetItem = location and call(C_Item, "GetItemID", location)
    if positiveInteger(targetItem) and call(C_Item, "GetItemGUID", location) == guid then
        return {info = info, transaction = transaction, guid = guid, targetItemID = targetItem}
    end
end

local function readSelectedQuality(recipeID, form)
    local modern = FC.CraftOutputModern
    if modern and modern.ReadSelectedOutput then return modern.ReadSelectedOutput(recipeID, form) end
end

local function includeSelectedQuantity(quality, profile)
    if quality and profile then
        quality.outputMin, quality.outputMax = profile.outputMin, profile.outputMax
        quality.possibleOutputMax = profile.possibleOutputMax
        quality.profile = profile
        quality.bonusText = FC.CraftOutput.BonusText and FC.CraftOutput.BonusText(profile, true)
    end
    return quality
end

function Native.GetSelectedOutput(recipeID)
    if not positiveInteger(recipeID) then return end
    local form = personalForm()
    local recipe = form and modernRecipe(form)
    if not recipe or recipe.recipeID ~= recipeID then return end
    local _, variableRecipe = variableOutput(recipe, {native = true, form = form})
    if variableRecipe then return end
    local quality, operation, reagents = recipe.selectedOutput
    if not quality then quality, operation, reagents = readSelectedQuality(recipeID, form) end
    if not quality then return end
    local profile = resolve(recipe, {native = true, form = form, skipOperation = recipe.recipeLevel ~= nil,
        operationInfo = operation, craftingReagents = reagents})
    return includeSelectedQuantity(quality, profile)
end

local function orderRecipe(form, order, crafter)
    local states = Enum and Enum.CraftingOrderState
    if not states or not readableTable(order) or not safe(order.isRecraft) or order.isRecraft
        or not positiveInteger(order.spellID) or not safe(order.orderState) or not safe(order.orderID)
        or not safe(order.isFulfillable) or order.isFulfillable then return end
    if order.orderID ~= nil and order.orderState ~= states.Created and order.orderState ~= states.Claimed then return end
    local transaction = form.transaction
    local transactionRecipeID = call(transaction, "GetRecipeID", transaction)
    if transactionRecipeID == order.spellID then
        local schematic = crafter and form.recipeSchematic or call(transaction, "GetRecipeSchematic", transaction)
        return schematicRecipe(order.spellID, schematic), transaction
    end
    if not crafter or not positiveInteger(transactionRecipeID) then return end
    -- SetOrder can display the highest learned rank. CraftOrder still submits order.spellID.
    local displayed = schematicRecipe(transactionRecipeID, form.recipeSchematic)
    local recipeLevel = call(form, "GetCurrentRecipeLevel", form)
    local schematic = call(C_TradeSkillUI, "GetRecipeSchematic", order.spellID, false, recipeLevel)
    local recipe = schematicRecipe(order.spellID, schematic)
    if displayed and recipe and displayed.outputItemID == recipe.outputItemID then return recipe, transaction end
end

local function nativeResultLevel(form)
    if type(form.GetCurrentRecipeLevel) ~= "function" then return nil, true end
    local ok, level = pcall(form.GetCurrentRecipeLevel, form)
    if ok and safe(level) then return level, true end
end

local function specialResultTooltipScope(form, recipeID, salvage)
    local transaction = call(form, "GetTransaction", form)
    local level, levelKnown = nativeResultLevel(form)
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == recipeID and levelKnown
        and type(transaction.GetAllocationItemGUID) == "function") then return end
    local ok, guid = pcall(transaction.GetAllocationItemGUID, transaction)
    if not ok or not safe(guid) or (salvage and (type(guid) ~= "string" or guid == ""))
        or (not salvage and guid ~= nil) then return end
    local reagents = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    if readableTable(reagents) then return {transaction = transaction, level = level, guid = guid, reagents = reagents} end
end

local function matchesClaimedOrder(orderID, recipeID)
    local claimed = call(C_CraftingOrders, "GetClaimedOrder")
    return readableTable(claimed) and safe(claimed.orderID) and claimed.orderID == orderID
        and safe(claimed.spellID) and claimed.spellID == recipeID and safe(claimed.isRecraft) and not claimed.isRecraft
        and safe(claimed.isFulfillable) and not claimed.isFulfillable
end

local function claimedOrderOperation(orderView, order, recipe, transaction)
    local orderID = order.orderID
    if order.orderState ~= Enum.CraftingOrderState.Claimed or not orderID
        or not safe(recipe.schematic.hasCraftingOperationInfo) or recipe.schematic.hasCraftingOperationInfo ~= true then return end
    if Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true then return end
    if not matchesClaimedOrder(orderID, recipe.recipeID) then return end
    local slots = orderView.reagentSlotProvidedByCustomer
    local modified = Enum.TradeskillSlotDataType and Enum.TradeskillSlotDataType.ModifiedReagent
    if not readableTable(slots) or modified == nil then return end
    local function needsCrafterReagent(reagent, slotIndex)
        return reagent.reagentSlotSchematic.dataSlotType == modified and not slots[slotIndex]
    end
    local reagents = call(transaction, "CreateCraftingReagentInfoTblIf", transaction, needsCrafterReagent)
    local concentration = call(transaction, "IsApplyingConcentration", transaction)
    if not readableTable(reagents) or type(concentration) ~= "boolean" then return end
    local operation = call(C_TradeSkillUI, "GetCraftingOperationInfoForOrder", recipe.recipeID, reagents,
        orderID, concentration)
    if readableTable(operation) and safe(operation.recipeID) and operation.recipeID == recipe.recipeID then
        return operation, reagents, orderID, concentration
    end
end

local function refreshModern(form, state)
    local icon = form.OutputIcon
    if not icon then return end
    local info, recipeID = state.operationInfo, state.operationRecipeID
    state.operationInfo, state.operationRecipeID = nil, nil
    state.baseOnly, state.orderScope = nil, nil
    local recipe, profile, quality, variable, identity, salvage, enchant, personal
    if visible(form) and visible(icon) and not foreignSession() then
        local orderView = state.orderView
        if orderView and not form.isInspection and not form.isRecraft then
            local order = orderView.order
            local transaction
            recipe, transaction = orderRecipe(form, order, true)
            if recipe then
                local displayedRecipeID = call(transaction, "GetRecipeID", transaction)
                local level, levelKnown = nativeResultLevel(form)
                if positiveInteger(displayedRecipeID) and levelKnown then
                    state.orderScope = {order = order, orderID = order.orderID, orderState = order.orderState,
                        transaction = transaction, displayedRecipeID = displayedRecipeID, level = level}
                end
                local operation, reagents, queriedOrderID, concentration = claimedOrderOperation(orderView, order, recipe, transaction)
                if state.orderScope then state.orderScope.concentration = concentration end
                state.baseOnly = operation == nil
                profile = resolve(recipe, {native = true, orderID = order.orderID, foreign = state.baseOnly,
                    skipOperation = true, operationInfo = operation, craftingReagents = reagents})
                local modern = FC.CraftOutputModern
                if operation and FC.enchantingTarget == "retail" and modern and modern.ReadClaimedOrderOutput then
                    quality = modern.ReadClaimedOrderOutput(orderView, operation, reagents, queriedOrderID, concentration)
                end
            end
        elseif not orderView then
            personal = form == personalForm()
            recipe, identity = modernRecipe(form, personal)
            local variableRecipe
            if personal then
                variable, variableRecipe = variableOutput(recipe or identity, {native = true, form = form})
                if not recipe and not variableRecipe then
                    salvage = readSelectedSalvage(form)
                    if not salvage then enchant = readSelectedEnchant(form) end
                end
            end
            if recipe and not variableRecipe then
                quality = recipe.selectedOutput
                local operation, reagents
                if personal and not quality then quality, operation, reagents = readSelectedQuality(recipe.recipeID, form) end
                local leveled = recipe.recipeLevel ~= nil
                profile = resolve(recipe, {native = true, form = form, skipOperation = leveled,
                    operationInfo = not leveled and (operation or (recipe.recipeID == recipeID and info or nil)) or nil,
                    craftingReagents = reagents})
                includeSelectedQuantity(quality, profile)
            end
        end
    end
    applyCount(state, icon, icon.Count, icon.CountShadow, recipe or identity, profile, quality, variable, salvage, enchant)
    local special = variable or salvage
    if special then previews[icon].specialScope = specialResultTooltipScope(form, special.recipeID, salvage) end
    if profile and personal and not recipe.recipeLevel and FC.Catalog and FC.Catalog.ObserveModernOutput then
        FC.Catalog.ObserveModernOutput(recipe.recipeID, profile, recipe)
    end
    if not state.orderView then
        local selection = quality
        if personal and profile and profile.source == "multicraft" and not selection then
            selection = includeSelectedQuantity({recipeID = recipe.recipeID, itemID = recipe.outputItemID}, profile)
        end
        return selection, salvage, variable
    end
end

local function appendRecipeVariableText(tooltip, preview)
    local output = FC.CraftOutput
    local text = output.VariableOutputText and output.VariableOutputText(preview.variable)
    local observed = output.VariableObservationsText and output.VariableObservationsText(preview.variable.recipeID)
    if text then tooltip:AddLine(text, 1, 1, 1, true) end
    if observed then tooltip:AddLine(observed, 1, 1, 1, true) end
    return text ~= nil or observed ~= nil
end

local function appendSalvageText(tooltip, profile)
    local output = FC.CraftOutput
    local text = output and output.SalvagePreviewText and output.SalvagePreviewText(profile)
    local catalog = FC.Catalog
    local lookup = catalog and catalog.GetLastSalvageOutput
    local sample = lookup and lookup(profile.recipeID, profile.inputItemID)
    local observed = sample and output and output.SalvageText and output.SalvageText(sample)
    if text then tooltip:AddLine(text, 1, 1, 1, true) end
    if observed then tooltip:AddLine(observed, 1, 1, 1, true) end
    return text ~= nil or observed ~= nil
end

local function appendEnchantText(tooltip, profile)
    local text = profile.scroll and L.enchanting.nativeScrollOutput or L.enchanting.nativeApplicationOutput
    tooltip:AddLine(text, 1, 1, 1, true)
    return true
end

local function appendVariableText(tooltip, preview)
    if preview.variable then return appendRecipeVariableText(tooltip, preview) end
    if preview.enchant then return appendEnchantText(tooltip, preview.enchant) end
    return appendSalvageText(tooltip, preview.salvage)
end

local function hasVariableHover(preview)
    return preview and (preview.variable or preview.salvage or preview.enchant)
end

local function refreshVariableHover()
    if not variableHover then return end
    local preview = previews[variableHover]
    local stock = _G.GameTooltip
    if not (hasVariableHover(preview) and visible(variableHover) and canPaint(stock)) or foreignSession()
        or (variableHover == _G.TradeSkillSkillIcon
            and not matchesLegacyPreview(preview, legacySelectedRow(_G.TradeSkillFrame)))
        or (call(stock, "IsShown", stock) == true and call(stock, "GetOwner", stock) == variableHover) then
        if variableTooltip then variableTooltip:Hide() end
        return
    end
    -- Some native results have no stock tooltip. Keep their output readable without changing the icon's scripts.
    variableTooltip = variableTooltip or CreateFrame("GameTooltip", "FluxCraftVariableOutputTooltip", UIParent, "GameTooltipTemplate")
    variableTooltip:SetOwner(variableHover, "ANCHOR_RIGHT")
    local ownerProfile = preview.salvage or preview.enchant
    local name = preview.recipe and preview.recipe.name or ownerProfile and ownerProfile.name
    variableTooltip:SetText(safe(name) and type(name) == "string" and name or L.classicOutputPerCraft)
    if appendVariableText(variableTooltip, preview) then variableTooltip:Show() else variableTooltip:Hide() end
end

local function stopVariableHover(icon)
    if variableHover ~= icon then return end
    variableHover = nil
    if variableTooltip then variableTooltip:Hide() end
end

function Native.LeveledQualityText(selection)
    if not selection or not selection.hasLeveledQualities then return end
    local lines, shownBatches = {}, {}
    if selection.craftingQuality and selection.hyperlink then
        lines[1] = L.craftOutputProjectedQuality:format(selection.craftingQuality, selection.hyperlink)
    else
        lines[1] = L.craftOutputLeveledQualityPending
    end
    local catalog, output = FC.Catalog, FC.CraftOutput
    if not (catalog and output and output.ObservationText) then return lines[1] end
    for _, variant in ipairs(selection.qualityVariants or {}) do
        local id, itemID, level, link = selection.recipeID, variant.itemID, selection.recipeLevel, variant.hyperlink
        local receipt = catalog.GetLastCraftOutput and catalog.GetLastCraftOutput(id, itemID, level, link)
        local batch = catalog.GetLastNativeCraftBatch and catalog.GetLastNativeCraftBatch(id, itemID, level, link)
        local mixed = batch and batch.mixedLevelQualities
        local observed = output.ObservationText(receipt, not mixed and batch or nil)
        if observed then
            lines[#lines + 1] = L.craftOutputObservedQuality:format(variant.craftingQuality, link) .. "\n" .. observed
        end
        if mixed then
            local wholeBatch = output.ObservationText(nil, batch)
            if wholeBatch and not shownBatches[wholeBatch] then
                shownBatches[wholeBatch] = true
                lines[#lines + 1] = wholeBatch
            end
        end
    end
    return table.concat(lines, "\n")
end

local function nativeTooltipArguments(tooltip, getter, tooltipData)
    local primary = call(tooltip, "GetPrimaryTooltipInfo", tooltip)
    if readableTable(primary) and safe(primary.getterName) and primary.getterName == getter
        and readableTable(primary.getterArgs)
        and (not tooltipData or safe(primary.tooltipData) and primary.tooltipData == tooltipData) then return primary.getterArgs end
end

local function sameModifiedReagents(previous, current)
    if not readableTable(previous) or not readableTable(current) or #previous ~= #current then return false end
    for index, old in ipairs(previous) do
        local new = current[index]
        if not (readableTable(old) and readableTable(new) and safe(old.dataSlotIndex) and safe(new.dataSlotIndex)
            and old.dataSlotIndex == new.dataSlotIndex and safe(old.quantity) and safe(new.quantity)
            and old.quantity == new.quantity and readableTable(old.reagent) and readableTable(new.reagent)) then return false end
        local a, b = old.reagent, new.reagent
        if not (safe(a.itemID) and safe(b.itemID) and a.itemID == b.itemID
            and safe(a.currencyID) and safe(b.currencyID) and a.currencyID == b.currencyID) then return false end
    end
    return true
end

local function matchesSpecialResultTooltip(tooltip, data, form, preview)
    if not form or not safe(form.isRecraftOverride) or form.isRecraftOverride
        or form.forCraftingOrders or form.isInspection or form.isRecraft then return end
    if data == nil then return true end
    local scope = preview.specialScope
    local profile = preview.variable or preview.salvage
    local transaction = call(form, "GetTransaction", form)
    if not scope or transaction ~= scope.transaction or call(transaction, "GetRecipeID", transaction) ~= profile.recipeID then return end
    local level, levelKnown = nativeResultLevel(form)
    local ok, guid = pcall(transaction.GetAllocationItemGUID, transaction)
    if not levelKnown or scope.level ~= level or not ok or not safe(guid) or guid ~= scope.guid then return end
    local args = nativeTooltipArguments(tooltip, "GetRecipeResultItem", data)
    return args and safe(args[1]) and args[1] == profile.recipeID and safe(args[3]) and args[3] == guid
        and safe(args[4]) and args[4] == level and sameModifiedReagents(args[2], scope.reagents)
end

local function appendLearnedRankOutput(tooltip, tooltipData, form)
    local target = FC.enchantingTarget or FC.target
    if (target ~= "retail" and target ~= "forever") or not readableTable(tooltipData)
        or call(Professions, "InLocalCraftingMode") ~= true
        or not safe(form.isRecraftOverride) or form.isRecraftOverride then return end
    local selected = personalItemRecipeInfo(form)
    if not selected then return end
    local id = selected.recipeID
    local native = call(C_TradeSkillUI, "GetRecipeInfo", id)
    if not (readableTable(native) and safe(native.recipeID) and native.recipeID == id
        and safe(native.learned) and native.learned == true
        and positiveInteger(call(Professions, "HasRecipeRanks", native))) then return end

    local args = nativeTooltipArguments(tooltip, "GetRecipeRankInfo", tooltipData)
    local rank = call(Professions, "GetRecipeRank", native)
    if not (positiveInteger(rank) and args and safe(args[1]) and args[1] == id
        and safe(args[2]) and args[2] == rank and call(Professions, "GetRecipeRankLearned", native) == rank
        and ordinaryVariableTransaction(form, id)) then return end
    local shown = form.recipeSchematic
    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    if not (readableTable(shown) and safe(shown.recipeID) and shown.recipeID == id
        and safe(shown.isRecraft) and shown.isRecraft == false
        and itemType ~= nil and safe(shown.recipeType) and shown.recipeType == itemType) then return end

    local recipe = schematicRecipe(id, shown, native)
    local identity = recipe or {recipeID = id, professionId = modernProfession(id), info = native, name = native.name}
    local output = FC.CraftOutput
    local context = {native = true, form = form, skipOperation = true}
    local variable = output and output.GetVariableOutput and output.GetVariableOutput(identity, context)
    if variable then
        local text = output.VariableOutputText and output.VariableOutputText(variable)
        if text then tooltip:AddLine(text, 1, 1, 1, true); return true end
        return
    end
    local profile = resolve(recipe, context)
    if not profile then return end
    appendOutputRange(tooltip, profile, L.classicOutputPerCraft)
    if (profile.source == "recipe-rank" or profile.source == "silas") and FC.CraftOutput.BonusText then
        local bonus = FC.CraftOutput.BonusText(profile, true)
        if bonus and bonus ~= "" then tooltip:AddLine(bonus, 1, 1, 1, true) end
    end
    return true
end

local function recipeLevelOption(form, owner, id, level)
    if form ~= personalCraftingForm() or not visible(owner) or call(Professions, "InLocalCraftingMode") ~= true
        or not safe(form.isRecraftOverride) or form.isRecraftOverride then return end
    local selected, menuInfo = personalItemRecipeInfo(form), owner.recipeInfo
    local current = owner.currentLevel
    if not (selected and selected.recipeID == id and readableTable(menuInfo)
        and safe(menuInfo.recipeID) and menuInfo.recipeID == id
        and positiveInteger(current) and call(form, "GetCurrentRecipeLevel", form) == current
        and ordinaryVariableTransaction(form, id)) then return end
    local api = C_TradeSkillUI
    local live = call(api, "GetRecipeInfo", id)
    if not (readableTable(live) and safe(live.recipeID) and live.recipeID == id
        and safe(live.learned) and live.learned == true and positiveInteger(live.unlockedRecipeLevel)
        and current <= live.unlockedRecipeLevel and level <= live.unlockedRecipeLevel) then return end

    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    local schematic = call(api, "GetRecipeSchematic", id, false, level)
    if not (itemType ~= nil and readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == id
        and safe(schematic.recipeType) and schematic.recipeType == itemType
        and safe(schematic.isRecraft) and schematic.isRecraft == false
        and positiveInteger(schematic.outputItemID)) then return end
    local recipe = schematicRecipe(id, schematic, live)
    if not recipe then return end
    local output = FC.CraftOutput
    if output and output.GetVariableOutput and output.GetVariableOutput(recipe, {native = true}) then return end
    return resolve(recipe, {native = true, foreign = true})
end

local function attachRecipeLevelMenu()
    local target = FC.enchantingTarget or FC.target
    if recipeLevelMenuHooked or (target ~= "retail" and target ~= "forever")
        or not (Menu and Menu.ModifyMenu and MenuUtil and MenuUtil.ShowTooltipEx) then return end
    recipeLevelMenuHooked = true
    Menu.ModifyMenu("MENU_PROFESSIONS_RECIPE_LEVEL", function(owner, root)
        local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
        local form = page and page.SchematicForm
        if not (form and owner and owner == form.RecipeLevelDropdown and root.EnumerateElementDescriptions) then return end
        local info = owner.recipeInfo
        if not (readableTable(info) and positiveInteger(info.recipeID) and positiveInteger(info.unlockedRecipeLevel)) then return end
        local id = info.recipeID
        for _, entry in root:EnumerateElementDescriptions() do
            local level = call(entry, "GetData", entry)
            if positiveInteger(level) and level <= info.unlockedRecipeLevel and call(entry, "IsRadio", entry) == true
                and entry.HookOnEnter and not call(entry, "GetOnEnter", entry) then
                entry:HookOnEnter(function(frame)
                    if not visible(frame) or call(frame, "GetElementDescription", frame) ~= entry
                        or call(entry, "GetData", entry) ~= level then return end
                    local tooltip = call(entry, "GetTooltipFrame", entry)
                    if not canPaint(tooltip) then return end
                    local profile = recipeLevelOption(form, owner, id, level)
                    if profile then MenuUtil.ShowTooltipEx(frame, tooltip, appendOutputRange, profile, L.craftOutputOrderBase) end
                end)
            end
        end
    end)
end

local function appendCraftLogTooltip(tooltip, tooltipData, owner)
    local target = FC.enchantingTarget or FC.target
    if target ~= "retail" and target ~= "forever" then return end
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    local log = page and page.CraftingOutputLog
    if not visible(log) or not visible(owner) or foreignSession() then return end

    local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    if not (itemType ~= nil and readableTable(tooltipData) and safe(tooltipData.type) and tooltipData.type == itemType
        and positiveInteger(tooltipData.id)) then return end
    local container = call(owner, "GetParent", owner)
    local row = call(container, "GetParent", container)
    local scroll = log.ScrollBox
    if not (row and row.ItemContainer == container and container.Item == owner
        and positiveInteger(call(scroll, "FindFrameElementDataIndex", scroll, row))) then return end

    local result = call(row, "GetElementData", row)
    local args = nativeTooltipArguments(tooltip, "GetHyperlink", tooltipData)
    if not (readableTable(result) and safe(result.firstCraftReward) and result.firstCraftReward == false
        and safe(result.isEnchant) and result.isEnchant == false and positiveInteger(result.itemID)
        and result.itemID == tooltipData.id and safe(result.hyperlink) and itemID(result.hyperlink) == result.itemID
        and args and safe(args[1]) and args[1] == result.hyperlink) then return end

    local output = FC.CraftOutput
    if not (output and output.CraftResultCounts) then return end
    local total, base, extra = output.CraftResultCounts(result)
    if not total or extra == nil then return end
    tooltip:AddLine(L.craftOutputLogResult:format(total), 1, 1, 1, true)
    if extra > 0 then tooltip:AddLine(L.craftOutputResultMulticraft:format(base, extra), 1, 1, 1, true) end
    return true
end

local function matchesOutputItem(recipe, item)
    if item == recipe.outputItemID then return true end
    local qualityItems = call(C_TradeSkillUI, "GetRecipeQualityItemIDs", recipe.recipeID)
    if readableTable(qualityItems) then
        for _, qualityItem in ipairs(qualityItems) do
            if safe(qualityItem) and qualityItem == item then return true end
        end
    end
end

local function nativeTooltipItemLink(tooltipData)
    if not safe(tooltipData.guid) then return end
    if tooltipData.guid then return call(C_Item, "GetItemLinkByGUID", tooltipData.guid) end
    if safe(tooltipData.hyperlink) then return tooltipData.hyperlink end
end

local function nativeRecipeResultProduct(tooltip, tooltipData, recipeID, level)
    local args = nativeTooltipArguments(tooltip, "GetRecipeResultItem", tooltipData)
    if not (args and safe(args[1]) and args[1] == recipeID and readableTable(args[2])
        and safe(args[3]) and args[3] == nil and safe(args[4]) and args[4] == level) then return end
    local types = Enum and Enum.TooltipDataType
    if not (types and types.Item ~= nil and readableTable(tooltipData) and safe(tooltipData.type)
        and tooltipData.type == types.Item and safe(tooltipData.id)) then return end
    local product = tooltipData.id
    if product == nil then product = itemID(nativeTooltipItemLink(tooltipData)) end
    if positiveInteger(product) then return product, args end
end

local function matchesPersonalItemTooltip(tooltip, tooltipData, form, preview)
    if not form or not safe(form.isRecraftOverride) or form.isRecraftOverride then return end
    local recipe, info = preview.recipe, personalItemRecipeInfo(form)
    local schematic = form.recipeSchematic
    if not (recipe and info and info.recipeID == recipe.recipeID and readableTable(schematic)
        and safe(schematic.recipeID) and (schematic.recipeID == nil or schematic.recipeID == recipe.recipeID)
        and safe(schematic.isRecraft) and not schematic.isRecraft) then return end
    local level = recipe.recipeLevel
    local currentLevel, levelKnown = nativeResultLevel(form)
    if not levelKnown or level ~= nil and currentLevel ~= level
        or level == nil and currentLevel ~= nil and currentLevel ~= 0 and currentLevel ~= 1 then return end
    if tooltipData == nil then return true end

    local product, args = nativeRecipeResultProduct(tooltip, tooltipData, recipe.recipeID, currentLevel)
    if not product then return end
    local quality = preview.quality
    if quality and positiveInteger(quality.qualityID) and (not safe(args[5]) or args[5] ~= quality.qualityID) then return end
    if quality and positiveInteger(quality.itemID) then return product == quality.itemID end
    return matchesOutputItem(recipe, product)
end

local function matchesPersonalVariant(tooltipData, quality)
    local product, expectedLink = quality.itemID, quality.hyperlink
    local displayedLink = nativeTooltipItemLink(tooltipData)
    if not (positiveInteger(product) and safe(expectedLink) and itemID(expectedLink) == product
        and itemID(displayedLink) == product) then return false end
    if displayedLink == expectedLink then return true end
    local adapter = FC.InventoryAdapter
    local key = adapter and adapter.CraftVariantKey
    if type(key) ~= "function" then return false end
    local expectedVariant = key(product, expectedLink)
    return expectedVariant and expectedVariant == key(product, displayedLink)
end

local function matchesCrafterOrderTooltip(tooltip, tooltipData, owner, preview)
    local host = _G.ProfessionsFrame
    local view = host and host.OrdersPage and host.OrdersPage.OrderView
    local form = view and view.OrderDetails and view.OrderDetails.SchematicForm
    local scope, recipe = preview.orderScope, preview.recipe
    if not (scope and recipe and view == preview.orderView and form and visible(form) and form.OutputIcon == owner
        and visible(owner) and not foreignSession() and safe(form.isInspection) and not form.isInspection
        and safe(form.isRecraft) and not form.isRecraft and form.transaction == scope.transaction) then return end
    local order, schematic = view.order, form.recipeSchematic
    if not (readableTable(order) and order == scope.order and safe(order.orderID) and order.orderID == scope.orderID
        and safe(order.orderState) and order.orderState == scope.orderState and safe(order.spellID) and order.spellID == recipe.recipeID
        and safe(order.isRecraft) and not order.isRecraft and safe(order.isFulfillable) and not order.isFulfillable
        and readableTable(schematic) and safe(schematic.recipeID)
        and (schematic.recipeID == nil or schematic.recipeID == scope.displayedRecipeID)
        and call(scope.transaction, "GetRecipeID", scope.transaction) == scope.displayedRecipeID) then return end
    local level, levelKnown = nativeResultLevel(form)
    if not levelKnown or level ~= scope.level then return end
    if not preview.baseOnly then
        if Professions and Professions.InLocalCraftingMode and call(Professions, "InLocalCraftingMode") ~= true
            or call(scope.transaction, "IsApplyingConcentration", scope.transaction) ~= scope.concentration then return end
        if not matchesClaimedOrder(scope.orderID, recipe.recipeID) then return end
    end
    if tooltipData == nil then return true end
    local product = nativeRecipeResultProduct(tooltip, tooltipData, scope.displayedRecipeID, level)
    return product and (matchesOutputItem(recipe, product)
        or preview.quality and product == preview.quality.itemID)
end

local function customerBrowseRecipe(tooltip, tooltipData, owner)
    if (FC.enchantingTarget or FC.target) ~= "retail" or not visible(owner) then return end
    local types = Enum and Enum.TooltipDataType
    if not (types and types.Item ~= nil and readableTable(tooltipData) and safe(tooltipData.type)
        and tooltipData.type == types.Item and positiveInteger(tooltipData.id)) then return end
    local customer = _G.ProfessionsCustomerOrdersFrame
    local browse = customer and customer.BrowseOrders
    if not browse or customer.currentPage ~= browse then return end
    local list = browse.RecipeList
    local scroll = list and list.ScrollBox
    if not (visible(list) and positiveInteger(call(scroll, "FindFrameElementDataIndex", scroll, owner))) then return end
    local option = owner.option
    if not (readableTable(option) and positiveInteger(option.spellID) and positiveInteger(option.itemID)) then return end
    local recipeID = option.spellID
    local args = nativeTooltipArguments(tooltip, "GetRecipeResultItem")
    if not (args and safe(args[1]) and args[1] == recipeID and readableTable(args[2])
        and safe(args[3]) and args[3] == nil and safe(args[4]) and args[4] == nil) then return end
    local reagent = next(args[2])
    if not safe(reagent) or reagent ~= nil then return end

    local schematic = call(C_TradeSkillUI, "GetRecipeSchematic", recipeID, false)
    if not (readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == recipeID
        and safe(schematic.isRecraft) and schematic.isRecraft == false) then return end
    local recipe = schematicRecipe(recipeID, schematic)
    if recipe and (tooltipData.id == option.itemID or matchesOutputItem(recipe, tooltipData.id)) then return recipe end
end

local function externalSchematicRecipe(tooltip, tooltipData, owner)
    local target = FC.enchantingTarget or FC.target
    if target ~= "retail" and target ~= "forever" then return end
    local inspect = _G.InspectRecipeFrame
    local form = inspect and inspect.SchematicForm
    local standalone = form and owner == form.OutputIcon
    if standalone then
        if not (visible(inspect) and safe(form.isInspection) and form.isInspection == true) then return end
    else
        if changing then return end
        local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
        form = page and page.SchematicForm
    end
    if not (visible(form) and owner == form.OutputIcon and visible(owner)) then return end
    local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    local recipeType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    if not (itemType ~= nil and recipeType ~= nil and readableTable(tooltipData) and safe(tooltipData.type)
        and tooltipData.type == itemType and positiveInteger(tooltipData.id)) then return end
    local api = C_TradeSkillUI
    -- Standalone inspection opens a recipe directly and does not open a tradeskill data source.
    if not standalone and ((api and api.IsTradeSkillReady and call(api, "IsTradeSkillReady") ~= true)
        or (api and api.IsDataSourceChanging and call(api, "IsDataSourceChanging") ~= false)) then return end
    for _, flag in ipairs({"isRecraft", "isRecraftOverride", "forCraftingOrders"}) do
        if not safe(form[flag]) or form[flag] then return end
    end
    local info = call(form, "GetRecipeInfo", form)
    if not (readableTable(info) and positiveInteger(info.recipeID) and safe(info.learned) and safe(form.isInspection)
        and (info.learned == false or form.isInspection == true or call(Professions, "InLocalCraftingMode") == false)) then return end
    for _, flag in ipairs({"isRecraft", "isDummyRecipe", "isEnchantingRecipe", "isGatheringRecipe", "isSalvageRecipe"}) do
        if not safe(info[flag]) or info[flag] then return end
    end

    local id = info.recipeID
    local output = FC.CraftOutput
    if standalone and output and output.IsVariableRecipeID and output.IsVariableRecipeID(id) then return end
    local transaction = call(form, "GetTransaction", form)
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == id
        and call(transaction, "HasRecraftAllocation", transaction) == false
        and type(transaction.GetAllocationItemGUID) == "function") then return end
    local ok, allocation = pcall(transaction.GetAllocationItemGUID, transaction)
    if not ok or not safe(allocation) or allocation ~= nil then return end

    if type(form.GetCurrentRecipeLevel) ~= "function" then return end
    local readLevel, level = pcall(form.GetCurrentRecipeLevel, form)
    local args = nativeTooltipArguments(tooltip, "GetRecipeResultItem", tooltipData)
    if not (readLevel and safe(level) and (level == nil or positiveInteger(level)) and args
        and safe(args[1]) and args[1] == id and safe(args[3]) and args[3] == nil
        and safe(args[4]) and args[4] == level) then return end
    if standalone and level and (not positiveInteger(info.unlockedRecipeLevel) or level > info.unlockedRecipeLevel) then return end

    local schematic = form.recipeSchematic
    if level then schematic = call(api, "GetRecipeSchematic", id, false, level) end
    if not (readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == id
        and safe(schematic.isRecraft) and schematic.isRecraft == false
        and safe(schematic.recipeType) and schematic.recipeType == recipeType) then return end
    local recipe = schematicRecipe(id, schematic)
    if recipe and matchesOutputItem(recipe, tooltipData.id) then return recipe end
end

local function appendModernEnchantTooltip(tooltip, tooltipData, form, output)
    local profile = readSelectedEnchant(form)
    local args = profile and nativeTooltipArguments(tooltip, output and "GetRecipeResultItem" or "GetItemByGUID")
    if not args then return end
    if output then
        if not safe(args[1]) or args[1] ~= profile.recipeID
            or not safe(args[3]) or args[3] ~= profile.targetGUID then return end
    else
        local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
        if not (profile.targetGUID and safe(args[1]) and args[1] == profile.targetGUID
            and itemType ~= nil and readableTable(tooltipData) and safe(tooltipData.type) and tooltipData.type == itemType
            and safe(tooltipData.id) and tooltipData.id == profile.targetItemID) then return end
    end
    return appendEnchantText(tooltip, profile)
end

local function projectedRecraftQuality(form, profile, itemType)
    local api, info, transaction = C_TradeSkillUI, profile.info, profile.transaction
    local level = call(form, "GetCurrentRecipeLevel", form)
    if not (safe(info.supportsQualities) and info.supportsQualities == true and readableTable(info.qualityIDs)
        and safe(info.unlockedRecipeLevel) and (info.unlockedRecipeLevel == nil or info.unlockedRecipeLevel == 1)
        and (level == nil or level == 0 or level == 1)) then return end
    local reagents = call(transaction, "CreateCraftingReagentInfoTbl", transaction)
    local concentration = call(transaction, "IsApplyingConcentration", transaction)
    if not readableTable(reagents) or type(concentration) ~= "boolean" then return end
    -- The stock form helper may turn Concentration off. Query the operation without changing the transaction.
    local operation = call(api, "GetCraftingOperationInfo", info.recipeID, reagents, profile.guid, concentration)
    if not (readableTable(operation) and safe(operation.isQualityCraft) and operation.isQualityCraft == true
        and safe(operation.recipeID) and operation.recipeID == info.recipeID and positiveInteger(operation.craftingQuality)) then return end
    local rank = operation.craftingQuality
    local qualityID = info.qualityIDs[rank]
    if not positiveInteger(qualityID) then return end
    local result = call(C_TooltipInfo, "GetRecipeResultItem", info.recipeID, reagents, profile.guid, level, qualityID)
    if not (readableTable(result) and safe(result.type) and result.type == itemType
        and safe(result.id) and result.id == profile.targetItemID and safe(result.hyperlink)) then return end
    local link = result.hyperlink
    if itemID(link) == profile.targetItemID and call(api, "GetItemCraftedQualityByItemInfo", link) == rank then
        return rank, link
    end
end

local function appendModernRecraftTooltip(tooltip, tooltipData, form, output)
    local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    if not (itemType ~= nil and readableTable(tooltipData) and safe(tooltipData.type) and tooltipData.type == itemType
        and positiveInteger(tooltipData.id)) then return end
    local profile = readSelectedRecraft(form)
    if not profile or tooltipData.id ~= profile.targetItemID then return end
    local args = nativeTooltipArguments(tooltip, output and "GetRecipeResultItem" or "GetItemByGUID")
    if not args or not safe(args[1]) then return end
    if output then
        if args[1] ~= profile.info.recipeID or not safe(args[3]) or args[3] ~= profile.guid then return end
    elseif args[1] ~= profile.guid then
        return
    end
    tooltip:AddLine(L.craftOutputOneRecraft, 1, 1, 1, true)
    if not output then
        local rank, link = projectedRecraftQuality(form, profile, itemType)
        if rank then tooltip:AddLine(L.craftOutputProjectedQuality:format(rank, link), 1, 1, 1, true) end
    end
    return true
end

local function appendOrderRecraftTooltip(tooltip, tooltipData, form, order, output, crafter)
    local types = Enum and Enum.TooltipDataType
    local states = Enum and Enum.CraftingOrderState
    local recipes = Enum and Enum.TradeskillRecipeType
    if not (types and types.Item ~= nil and states and recipes and recipes.Item ~= nil
        and readableTable(tooltipData) and safe(tooltipData.type) and tooltipData.type == types.Item
        and positiveInteger(tooltipData.id) and visible(form) and readableTable(order)
        and safe(order.isRecraft) and order.isRecraft == true and positiveInteger(order.spellID)
        and safe(order.orderID) and safe(order.isFulfillable) and not order.isFulfillable) then return end
    if crafter and (foreignSession() or not safe(form.isInspection) or form.isInspection
        or not safe(form.isRecraft) or form.isRecraft ~= true) then return end

    local orderID = order.orderID
    if orderID ~= nil then
        if not safe(order.orderState) or (order.orderState ~= states.Created and order.orderState ~= states.Claimed) then return end
    elseif crafter then
        return
    end
    if not crafter and (not safe(form.committed) or form.committed ~= (orderID ~= nil)) then return end

    local transaction = form.transaction
    if not (readableTable(transaction) and call(transaction, "GetRecipeID", transaction) == order.spellID) then return end
    local schematic = call(transaction, "GetRecipeSchematic", transaction)
    if not (readableTable(schematic) and safe(schematic.isRecraft) and schematic.isRecraft == true
        and safe(schematic.recipeType) and schematic.recipeType == recipes.Item) then return end
    local guid, allocationOrderID = call(transaction, "GetRecraftAllocation", transaction)
    if allocationOrderID ~= orderID then return end

    if orderID == nil then
        if type(guid) ~= "string" or guid == "" or not safe(form.recraftGUID) or form.recraftGUID ~= guid then return end
        local location = call(C_Item, "GetItemLocation", guid)
        if not location or call(C_Item, "GetItemGUID", location) ~= guid then return end
        local args = nativeTooltipArguments(tooltip, output and "GetRecipeResultItem" or "GetItemByGUID")
        if not args or not safe(args[1]) then return end
        if output then
            if args[1] ~= order.spellID or not safe(args[3]) or args[3] ~= guid then return end
        elseif args[1] ~= guid or call(C_Item, "GetItemID", location) ~= tooltipData.id then
            return
        end
    elseif guid ~= nil then
        return
    elseif output then
        local args = nativeTooltipArguments(tooltip, "GetRecipeResultItemForOrder")
        if not (args and safe(args[1]) and args[1] == order.spellID and safe(args[3]) and args[3] == orderID) then return end
    else
        if not safe(order.recraftItemHyperlink) or crafter and not safe(order.outputItemHyperlink) then return end
        local link = crafter and order.outputItemHyperlink or order.recraftItemHyperlink
        local args = nativeTooltipArguments(tooltip, "GetHyperlink")
        if not (type(link) == "string" and itemID(link) == tooltipData.id and args
            and safe(args[1]) and args[1] == link) then return end
    end
    tooltip:AddLine(L.craftOutputOneRecraft, 1, 1, 1, true)
    return true
end

local function addTooltip(tooltip, skipLegacy, tooltipData)
    if not canPaint(tooltip) or tooltip ~= _G.GameTooltip or not tooltip.GetOwner then return end
    local owner = tooltip:GetOwner()
    if not safe(owner) or skipLegacy and owner == _G.TradeSkillSkillIcon then return end
    if appendCraftLogTooltip(tooltip, tooltipData, owner) then return true end
    if appendMinimizedSearchTooltip(tooltip, tooltipData, owner) then return true end
    local craftingForm = owner and personalCraftingForm()
    if craftingForm and owner == craftingForm.Stars and visible(owner) then
        return appendLearnedRankOutput(tooltip, tooltipData, craftingForm)
    end
    local recraftSlot = craftingForm and craftingForm.recraftSlot
    if recraftSlot and (owner == recraftSlot.InputSlot or owner == recraftSlot.OutputSlot) and visible(owner) then
        return appendModernRecraftTooltip(tooltip, tooltipData, craftingForm, owner == recraftSlot.OutputSlot)
    end
    if (FC.enchantingTarget or FC.target) == "retail" and owner and visible(owner) then
        local host = _G.ProfessionsFrame
        local orderView = host and host.OrdersPage and host.OrdersPage.OrderView
        local orderForm = orderView and orderView.OrderDetails and orderView.OrderDetails.SchematicForm
        local orderSlot = orderForm and orderForm.recraftSlot
        if orderSlot and (owner == orderSlot.InputSlot or owner == orderSlot.OutputSlot) then
            return appendOrderRecraftTooltip(tooltip, tooltipData, orderForm, orderView.order, owner == orderSlot.OutputSlot, true)
        end
        local customerSlot = customerOrderForm and customerOrderForm.RecraftSlot
        if customerSlot and (owner == customerSlot.InputSlot or owner == customerSlot.OutputSlot) then
            return appendOrderRecraftTooltip(tooltip, tooltipData, customerOrderForm, customerOrderForm.order,
                owner == customerSlot.OutputSlot, false)
        end
    end
    local form = craftingForm and visible(craftingForm.OutputIcon) and craftingForm
    if form and owner == salvageInputButton(form) and visible(owner) then
        local salvage = readSelectedSalvage(form)
        local itemType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
        if salvage and itemType ~= nil and readableTable(tooltipData) and safe(tooltipData.type)
            and tooltipData.type == itemType and safe(tooltipData.id) and tooltipData.id == salvage.inputItemID then
            return appendSalvageText(tooltip, salvage)
        end
        return
    end
    local preview = previews[owner]
    if preview and preview.personal and owner ~= _G.TradeSkillSkillIcon and not craftingForm then preview = nil end
    if form and visible(owner) then
        local enchantSlot = form.enchantSlot
        if enchantSlot and enchantSlot.Button == owner then return appendModernEnchantTooltip(tooltip, tooltipData, form, false) end
        if owner == form.OutputIcon and preview and preview.enchant then
            if variableTooltip and variableHover == owner then variableTooltip:Hide() end
            return appendModernEnchantTooltip(tooltip, tooltipData, form, true)
        end
    end
    if preview and (preview.variable or preview.salvage) then
        if foreignSession() or not visible(owner) then return end
        if owner ~= _G.TradeSkillSkillIcon and (not form or owner ~= form.OutputIcon
            or not matchesSpecialResultTooltip(tooltip, tooltipData, form, preview)) then return end
        if variableTooltip and variableHover == owner then variableTooltip:Hide() end
        return appendVariableText(tooltip, preview)
    end
    if preview and preview.profile and preview.personal and owner ~= _G.TradeSkillSkillIcon then
        if not form or owner ~= form.OutputIcon or not matchesPersonalItemTooltip(tooltip, tooltipData, form, preview) then return end
        local quality = preview.quality
        if tooltipData ~= nil and quality and not quality.qualityVariants and not matchesPersonalVariant(tooltipData, quality) then
            -- The stock tooltip retains its OnEnter reagent allocation until the next hover.
            local base = resolve(preview.recipe, {native = true, foreign = true})
            if base then
                appendOutputRange(tooltip, base, L.craftOutputOrderBase)
                return true
            end
            return
        end
    end
    if preview and preview.profile and preview.orderView
        and not matchesCrafterOrderTooltip(tooltip, tooltipData, owner, preview) then return end
    local profile = preview and preview.profile
    local baseOnly = preview and preview.baseOnly
    if not profile and customerOrderForm and owner == customerOrderForm.OutputIcon and visible(owner) then
        local recipe = orderRecipe(customerOrderForm, customerOrderForm.order)
        local product = recipe and tooltipData and nativeRecipeResultProduct(tooltip, tooltipData, recipe.recipeID)
        if recipe and (tooltipData == nil or product and matchesOutputItem(recipe, product)) then
            profile = resolve(recipe, {native = true, foreign = true})
            baseOnly = true
        end
    end
    if not profile then
        local recipe = externalSchematicRecipe(tooltip, tooltipData, owner)
            or customerBrowseRecipe(tooltip, tooltipData, owner)
        if recipe then
            profile = resolve(recipe, {native = true, foreign = true})
            baseOnly = true
        end
    end
    if not profile then return end
    local label = (baseOnly and L.craftOutputOrderBase) or L.classicOutputPerCraft
    appendOutputRange(tooltip, profile, label)
    local quality = preview and preview.quality
    local leveledQuality
    if quality and not foreignSession() and visible(owner) then
        if quality.recipeLevel then tooltip:AddLine(L.craftOutputSelectedRecipeLevel:format(quality.recipeLevel)) end
        leveledQuality = preview.personal and Native.LeveledQualityText(quality)
        if leveledQuality then
            tooltip:AddLine(leveledQuality, 1, 1, 1, true)
        elseif quality.craftingQuality and L.craftOutputSelectedQuality then
            tooltip:AddLine(L.craftOutputSelectedQuality:format(quality.craftingQuality, quality.hyperlink), 1, 1, 1, true)
        end
    end
    appendProfileNotes(tooltip, profile, preview and preview.personal == true)
    local catalog = FC.Catalog
    if preview and preview.personal and not leveledQuality and catalog and catalog.GetLastCraftOutput
        and FC.CraftOutput.ObservationText then
        local recipe = preview.recipe
        local recipeID = recipe.recipeID
        if recipe.legacy then
            if positiveInteger(recipe.legacySpellID) then
                recipeID = "legacy:spell:" .. recipe.legacySpellID
            elseif catalog.GetNativePrioritySelection then
                local _, selected = catalog.GetNativePrioritySelection(_G.TradeSkillFrame, true)
                if selected and selected.outputItemID == recipe.outputItemID then recipeID = selected.id end
            end
        end
        if recipeID then
            local rank = not recipe.recipeLevel and quality and quality.craftingQuality or nil
            local itemID = rank and quality.itemID or recipe.outputItemID
            local outputLink = rank and quality.hyperlink or recipe.selectedOutput and recipe.selectedOutput.hyperlink
            local readOutput = recipe.legacy and catalog.GetLastClassicCraftOutput or catalog.GetLastCraftOutput
            local result = readOutput(recipeID, itemID, recipe.recipeLevel, outputLink, rank)
            local readBatch = recipe.legacy and catalog.GetLastClassicNativeCraftBatch or catalog.GetLastNativeCraftBatch
            local batch = readBatch and readBatch(recipeID, itemID, recipe.recipeLevel, outputLink, rank)
            local observed = FC.CraftOutput.ObservationText(result, batch)
            if observed then tooltip:AddLine(observed, 1, 1, 1, true) end
        end
    end
    return true
end

local selectedFields = {"recipeID", "recipeLevel", "itemID", "hyperlink", "qualityID", "craftingQuality", "applyConcentration",
    "concentrationCost", "concentrationCurrencyID", "distinctQualityItemID", "qualityGuaranteed", "outputMin",
    "outputMax", "possibleOutputMax", "bonusText", "hasLeveledQualities"}

local function sameSelectedReagents(previous, current)
    if not previous or not current then return previous == current end
    if #previous ~= #current then return false end
    for index, old in ipairs(previous) do
        local new = current[index]
        if old.slotIndex ~= new.slotIndex or old.dataSlotIndex ~= new.dataSlotIndex
            or old.itemID ~= new.itemID or old.quantity ~= new.quantity then return false end
    end
    return true
end

local function sameSelectedOutput(previous, current)
    if not previous or not current then return previous == current end
    for _, key in ipairs(selectedFields) do
        if previous[key] ~= current[key] then return false end
    end
    local oldVariants, newVariants = previous.qualityVariants or {}, current.qualityVariants or {}
    if #oldVariants ~= #newVariants then return false end
    for rank, oldVariant in ipairs(oldVariants) do
        local newVariant = newVariants[rank]
        if oldVariant.outputVariantKey ~= newVariant.outputVariantKey
            or oldVariant.qualityID ~= newVariant.qualityID then return false end
    end
    local oldChance = previous.profile and previous.profile.chance
    local newChance = current.profile and current.profile.chance
    if oldChance ~= newChance then return false end
    return sameSelectedReagents(previous.reagents, current.reagents)
        and sameSelectedReagents(previous.reagentChoice and previous.reagentChoice.reagents,
            current.reagentChoice and current.reagentChoice.reagents)
end

local function sameEffects(previous, current)
    if not previous or not current then return previous == current end
    if #previous ~= #current then return false end
    for index, old in ipairs(previous) do
        local new = current[index]
        if old.kind ~= new.kind or old.perkID ~= new.perkID or old.guaranteed ~= new.guaranteed
            or old.itemID ~= new.itemID or old.factor ~= new.factor then return false end
    end
    return true
end

local function sameSelectedSalvage(previous, current)
    if not previous or not current then return previous == current end
    if previous.recipeID ~= current.recipeID or previous.inputItemID ~= current.inputItemID
        or previous.inputQuantity ~= current.inputQuantity then return false end
    local oldOperation, newOperation = previous.operationBonus, current.operationBonus
    if (oldOperation and oldOperation.chance) ~= (newOperation and newOperation.chance)
        or not sameEffects(oldOperation and oldOperation.bonusUnitsModifiers,
            newOperation and newOperation.bonusUnitsModifiers) then return false end
    local oldBonus, newBonus = previous.bonus, current.bonus
    if not oldBonus or not newBonus then return oldBonus == newBonus end
    local oldSkill, newSkill = oldBonus.comprehension, newBonus.comprehension
    if (oldSkill and oldSkill.effectiveSkill) ~= (newSkill and newSkill.effectiveSkill)
        or (oldSkill and oldSkill.scrollBonus) ~= (newSkill and newSkill.scrollBonus) then return false end
    return oldBonus.family == newBonus.family and oldBonus.inputKind == newBonus.inputKind
        and sameEffects(oldBonus.effects, newBonus.effects)
end

local function sameSelectedVariable(previous, current)
    if not previous or not current then return previous == current end
    if previous.recipeID ~= current.recipeID or previous.kind ~= current.kind or previous.itemID ~= current.itemID
        or previous.masteryActive ~= current.masteryActive or previous.bonusPossible ~= current.bonusPossible
        or previous.perfectionKnown ~= current.perfectionKnown
        or previous.skillRank ~= current.skillRank or previous.maxSkillRank ~= current.maxSkillRank then return false end
    local oldMaterial, material = previous.transmutation, current.transmutation
    if oldMaterial and material then
        if oldMaterial.craftingQuality ~= material.craftingQuality then return false end
    elseif oldMaterial ~= material then
        return false
    end
    local oldSide = previous.transmutationSideOutput or previous.engineeringSideOutput
    local newSide = current.transmutationSideOutput or current.engineeringSideOutput
    return sameEffects(oldSide and oldSide.effects, newSide and newSide.effects)
end

local function refreshShownVariableOutput()
    local host, tooltip = _G.ProfessionsFrame, _G.GameTooltip
    local page = host and host.CraftingPage
    local form = page and page.SchematicForm
    if not (form and canPaint(tooltip) and call(tooltip, "IsShown", tooltip) == true) then return end
    local owner = call(tooltip, "GetOwner", tooltip)
    if visible(owner) and (owner == form.OutputIcon or owner == salvageInputButton(form)) then
        call(tooltip, "RefreshDataNextUpdate", tooltip)
    end
end

local function publishSelection(quality, salvage, variable)
    local variableChanged = not sameSelectedVariable(selectedVariable, variable)
    local salvageChanged = not sameSelectedSalvage(selectedSalvage, salvage)
    local changed = variableChanged or salvageChanged or not sameSelectedOutput(selectedOutput, quality)
    local selection = quality or salvage or variable or selectedOutput or selectedSalvage or selectedVariable
    selectedOutput, selectedSalvage, selectedVariable = quality, salvage, variable
    if variableChanged or salvageChanged then refreshShownVariableOutput() end
    if changed and FC.Emit then FC:Emit("NATIVE_OUTPUT_CHANGED", selection.recipeID) end
end

local function refresh()
    pending = nil
    refreshLegacy()
    local quality, salvage, variable
    for form, state in pairs(forms) do
        local currentQuality, currentSalvage, currentVariable = refreshModern(form, state)
        if currentQuality then quality = currentQuality end
        if currentSalvage then salvage = currentSalvage end
        if currentVariable then variable = currentVariable end
    end
    refreshVariableHover()
    publishSelection(quality, salvage, variable)
    refreshRecipeHover()
end

local function schedule()
    if pending then return end
    pending = true
    if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
end

local function invalidateProfessionOperation(matches)
    if foreignSession() then return end
    local changed
    for form, state in pairs(forms) do
        if visible(form) and visible(form.OutputIcon) then
            local recipeID
            if state.orderView then
                local order, states = state.orderView.order, Enum and Enum.CraftingOrderState
                if states and readableTable(order) and safe(order.orderState) and order.orderState == states.Claimed then
                    recipeID = order.spellID
                end
            else
                local info = personalItemRecipeInfo(form)
                recipeID = info and info.recipeID
            end
            local skill = positiveInteger(recipeID) and call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeID)
            if readableTable(skill) and matches(skill) then
                state.operationInfo, state.operationRecipeID = nil, nil
                changed = true
            end
        end
    end
    return changed
end

local function refreshEquipment(skillLineID)
    if not positiveInteger(skillLineID) then return end
    if invalidateProfessionOperation(function(skill)
        return safe(skill.professionID) and skill.professionID == skillLineID
            or safe(skill.parentProfessionID) and skill.parentProfessionID == skillLineID
    end) then schedule() end
end

local function refreshSpecialization(configID)
    local types = Enum and Enum.TraitConfigType
    if not (positiveInteger(configID) and types and types.Profession ~= nil and C_ProfSpecs
        and not foreignSession() and call(C_TradeSkillUI, "IsDataSourceChanging") ~= true) then return end
    local config = call(C_Traits, "GetConfigInfo", configID)
    if not (readableTable(config) and safe(config.ID) and config.ID == configID
        and safe(config.type) and config.type == types.Profession) then return end

    local matchingSkills = {}
    local function matchesSkillLine(skillLineID)
        if not positiveInteger(skillLineID) then return false end
        if matchingSkills[skillLineID] == nil then
            matchingSkills[skillLineID] = call(C_ProfSpecs, "GetConfigIDForSkillLine", skillLineID) == configID
        end
        return matchingSkills[skillLineID]
    end
    invalidateProfessionOperation(function(skill) return matchesSkillLine(skill.professionID) end)
    local catalog = FC.Catalog
    if catalog and catalog.Snapshot and catalog.InvalidateProfessionOutput then
        local snapshot = catalog.Snapshot()
        local canCheckObserved = catalog.HasObservedOutputOperation
        for _, recipe in pairs(snapshot and snapshot.recipesById or {}) do
            local profile = recipe.outputProfile
            local observed = canCheckObserved and canCheckObserved(recipe)
                or not canCheckObserved and profile and profile.source == "multicraft" and profile.baselineOperation == true
            if recipe.learned == true and observed and positiveInteger(recipe.recipeID)
                and positiveInteger(recipe.professionId) then
                if positiveInteger(recipe.professionSkillLineID) then
                    matchesSkillLine(recipe.professionSkillLineID)
                else
                    local skill = call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipe.recipeID)
                    if readableTable(skill) and safe(skill.parentProfessionID) and safe(skill.professionID) then
                        local scope = positiveInteger(skill.parentProfessionID) and skill.parentProfessionID or skill.professionID
                        if scope == recipe.professionId then matchesSkillLine(skill.professionID) end
                    end
                end
            end
        end
        for skillLineID, matched in pairs(matchingSkills) do
            if matched then catalog.InvalidateProfessionOutput(skillLineID, false) end
        end
    end
end

local function scheduleAuraRefresh(unit)
    if not safe(unit) or unit ~= "player" or auraPending or not (C_Timer and C_Timer.After) then return end
    local form = personalForm()
    local state = form and forms[form]
    if not state or not canPaint(form) then return end
    local scroll = FC.target == "forever" and selectedSalvage
    if scroll and not (scroll.bonus and scroll.bonus.comprehension) then scroll = nil end
    if not scroll and not personalItemRecipeInfo(form) then return end
    auraPending = true
    C_Timer.After(0.25, function()
        auraPending = nil
        if form ~= personalForm() or not canPaint(form) then return end
        if scroll then
            if sameSelectedSalvage(scroll, selectedSalvage)
                and not sameSelectedSalvage(scroll, readSelectedSalvage(form, scroll.recipeID)) then
                publishSelection(refreshModern(form, state))
            end
            return
        end
        local current = personalItemRecipeInfo(form)
        if not current then return end
        if not (safe(current.supportsCraftingStats) and current.supportsCraftingStats == true) then
            local ranks = FC.CraftOutputRanks
            if FC.enchantingTarget ~= "retail" or not (ranks and ranks.HasSilasBoost) then return end
            local boosted = ranks.HasSilasBoost()
            if boosted == silasActive then return end
            silasActive = boosted
        end
        state.operationInfo, state.operationRecipeID = nil, nil
        publishSelection(refreshModern(form, state))
    end)
end

local function attachForm(form, orderView)
    if not form or forms[form] or not form.HookScript or not hooksecurefunc then return end
    local state = {orderView = orderView}
    forms[form] = state
    local function clearPreview()
        local icon = form.OutputIcon
        if not icon then return end
        previews[icon] = nil
        if variableTooltip and variableHover == icon then variableTooltip:Hide() end
    end
    local function stockPainted()
        state.applied, state.original, state.originalShadow = nil, nil, nil
        clearPreview()
        schedule()
    end
    if type(form.Init) == "function" then
        hooksecurefunc(form, "Init", function()
            state.operationInfo, state.operationRecipeID = nil, nil
            clearPreview()
            schedule()
        end)
    end
    if type(form.UpdateOutputItem) == "function" then hooksecurefunc(form, "UpdateOutputItem", stockPainted) end
    if not orderView and type(form.SetSelectedRecipeLevel) == "function" then
        hooksecurefunc(form, "SetSelectedRecipeLevel", function()
            state.operationInfo, state.operationRecipeID = nil, nil
            clearPreview()
            schedule()
        end)
    end
    if type(form.UpdateDetailsStats) == "function" then
        hooksecurefunc(form, "UpdateDetailsStats", function(_, info)
            state.operationInfo, state.operationRecipeID = nil, nil
            clearPreview()
            if not orderView and readableTable(info) and positiveInteger(info.recipeID) then
                state.operationInfo, state.operationRecipeID = info, info.recipeID
            end
            schedule()
        end)
    end
    local icon = form.OutputIcon
    if not orderView and icon and icon.HookScript then
        icon:HookScript("OnEnter", function()
            variableHover = icon
            if hasVariableHover(previews[icon]) then schedule() end
        end)
        icon:HookScript("OnLeave", function() stopVariableHover(icon) end)
    end
    form:HookScript("OnShow", schedule)
    form:HookScript("OnHide", function()
        clearPreview()
        schedule()
    end)
end

local function addDedicatedStudyTooltip(_, button, tooltip)
    if tooltip ~= _G.GameTooltip or not canPaint(tooltip) or not visible(button) or not tooltip.AddLine
        or call(tooltip, "GetOwner", tooltip) ~= button or call(button, "IsInspecting", button) ~= false
        or call(button, "GetNodeID", button) ~= 110284 or call(button, "GetEntryID", button) ~= 136844
        or call(button, "GetSpellID", button) ~= 1225469 then return end

    local constants = Constants and Constants.LegacyConsts
    local treeID = constants and constants.LEGACY_TREE_PROFESSIONS_ID
    local frame = call(button, "GetTalentFrame", button)
    if not positiveInteger(treeID) or call(frame, "GetTalentTreeID", frame) ~= treeID then return end
    local config = call(frame, "GetConfigID", frame)
    if not positiveInteger(config) or config ~= call(C_Traits, "GetConfigIDByTreeID", treeID) then return end

    local study = call(FC.CraftOutputLegacy, "ReadDedicatedStudy")
    if not readableTable(study) or study.kind ~= "dedicated-study" or study.spellID ~= 1225469 then return end
    local text
    if study.masteryActive == true and study.essenceEligible == true and positiveInteger(study.outputMin)
        and positiveInteger(study.outputMax) and study.outputMax >= study.outputMin then
        text = L.craftOutputDedicatedStudyEssences:format(study.outputMin, study.outputMax)
    elseif (study.masteryActive == false or study.essenceEligible == false) and positiveInteger(study.requiredSkill) then
        text = L.craftOutputDedicatedStudyRequirement:format(study.requiredSkill)
    elseif study.masteryActive == true then
        text = L.craftOutputDedicatedStudyUnknown
    end
    if text then
        tooltip:AddLine(text, 1, 1, 1, true)
        if tooltip.Show then tooltip:Show() end
    end
end

local function appendClassicEffect(tooltip, frame, craftFrame)
    local catalog = FC.Catalog
    if not (canPaint(tooltip) and visible(frame) and catalog and catalog.GetNativePrioritySelection)
        or (not craftFrame and foreignSession()) then return end
    local _, recipe = catalog.GetNativePrioritySelection(frame, true)
    if not (readableTable(recipe) and safe(recipe.legacy) and recipe.legacy == true
        and safe(recipe.learned) and recipe.learned == true and safe(recipe.outputItemID) and recipe.outputItemID == nil
        and safe(recipe.outputKind) and safe(recipe.legacyCraft) and (recipe.legacyCraft == true) == craftFrame) then return end
    local label
    if recipe.outputKind == "enchant" and safe(recipe.yield) and recipe.yield == 1 then
        label = L.enchanting.nativeApplicationOutput
    elseif not craftFrame and recipe.outputKind == "special" and safe(recipe.nativeRuneforge) and recipe.nativeRuneforge == true then
        label = L.enchanting.nativeRuneforgeOutput
    end
    if label then tooltip:AddLine(label, 1, 1, 1, true); return true end
end

local function classicTradeSkillLinked()
    if FC.target ~= "classic" then return false end
    local linked = call(_G, "IsTradeSkillLinked")
    return linked == true or linked == 1
end

local function appendClassicLinkedOutput(tooltip, frame, icon)
    if changing or not (canPaint(tooltip) and visible(frame) and visible(icon))
        or call(C_TradeSkillUI, "IsDataSourceChanging") == true then return end
    local index = call(_G, "GetTradeSkillSelectionIndex")
    if not positiveInteger(index) then return end
    local name, difficulty = call(_G, "GetTradeSkillInfo", index)
    if not (name and difficulty) or difficulty == "header" or difficulty == "subheader"
        or not itemID(call(_G, "GetTradeSkillItemLink", index)) then return end
    local spellID = legacySpellID(call(_G, "GetTradeSkillRecipeLink", index))
    local output = FC.CraftOutput
    if not (positiveInteger(spellID) and output and output.IsVariableRecipeID)
        or output.IsVariableRecipeID(spellID) then return end
    local minimum, maximum = call(_G, "GetTradeSkillNumMade", index)
    if not (positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum) then return end
    appendOutputRange(tooltip, {outputMin = minimum, outputMax = maximum}, L.craftOutputOrderBase)
    return true
end

local function appendClassicCraftOutput(tooltip, index)
    local frame, icon, catalog = _G.CraftFrame, _G.CraftIcon, FC.Catalog
    if not (positiveInteger(index) and canPaint(tooltip) and visible(frame) and visible(icon)
        and call(tooltip, "GetOwner", tooltip) == icon and index == call(_G, "GetCraftSelectionIndex")
        and catalog and catalog.IsActiveCraftEnchanting and catalog.IsActiveCraftEnchanting(frame)) then return end
    local product = itemID(call(_G, "GetCraftItemLink", index))
    if not positiveInteger(product) then return appendClassicEffect(tooltip, frame, true) end
    local minimum, maximum = call(_G, "GetCraftNumMade", index)
    if not (positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum and type(GetCraftInfo) == "function") then return end
    local ok, name, _, difficulty = pcall(GetCraftInfo, index)
    if not (ok and safe(name) and type(name) == "string" and safe(difficulty) and type(difficulty) == "string"
        and difficulty ~= "header" and difficulty ~= "subheader") then return end
    local recipe = {legacy = true, legacySpellID = legacySpellID(call(_G, "GetCraftRecipeLink", index)),
        name = name, professionId = 333, outputKind = "item", outputItemID = product,
        baseOutputMin = minimum, baseOutputMax = maximum}
    local context = {native = true}
    local variable = variableOutput(recipe, context)
    if variable then return appendRecipeVariableText(tooltip, {variable = variable}) end
    local profile = resolve(recipe, context)
    if not profile then return end
    local quantity = range(profile.outputMin, displayMaximum(profile))
    if tooltip.AddDoubleLine then tooltip:AddDoubleLine(L.classicOutputPerCraft, quantity, 1, 0.82, 0, 1, 1, 1)
    else tooltip:AddLine(L.classicOutputPerCraft .. "  " .. quantity) end
    return true
end

local function nativeRecipeSourceLocal(api)
    if Professions and type(Professions.InLocalCraftingMode) == "function" then
        return call(Professions, "InLocalCraftingMode") == true
    end
    -- The tracker can be available before the load-on-demand profession templates.
    return call(api, "IsNPCCrafting") == false and call(api, "IsTradeSkillGuild") == false
        and call(api, "IsTradeSkillGuildMember") == false and call(api, "IsTradeSkillLinked") == false
end

local function nativeRecipeOutput(recipeID)
    local api, output = C_TradeSkillUI, FC.CraftOutput
    if not (positiveInteger(recipeID) and output and output.IsVariableRecipeID)
        or output.IsVariableRecipeID(recipeID) then return end
    local info = call(api, "GetRecipeInfo", recipeID)
    if not (readableTable(info) and safe(info.recipeID) and info.recipeID == recipeID and safe(info.isDummyRecipe)
        and not info.isDummyRecipe and safe(info.unlockedRecipeLevel)) then return end
    local level = info.unlockedRecipeLevel
    if level ~= nil and level ~= 0 and level ~= 1 then return end
    local schematic = call(api, "GetRecipeSchematic", recipeID, false)
    local itemType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item
    if not (itemType ~= nil and readableTable(schematic) and safe(schematic.recipeID) and schematic.recipeID == recipeID
        and safe(schematic.recipeType) and schematic.recipeType == itemType and safe(schematic.isRecraft)
        and schematic.isRecraft == false and safe(schematic.name) and type(schematic.name) == "string"
        and schematic.name ~= "" and positiveInteger(schematic.outputItemID)
        and safe(schematic.quantityMin) and safe(schematic.quantityMax)) then return end
    local recipe = {recipeID = recipeID, outputItemID = schematic.outputItemID, outputKind = "item"}
    local minimum, maximum = schematic.quantityMin, schematic.quantityMax
    local missing = minimum == nil and maximum == nil
    local forever = (FC.enchantingTarget or FC.target) == "forever"
    local learned
    if missing or forever then
        local catalog = FC.Catalog
        learned = safe(info.learned) and info.learned == true and safe(info.supportsQualities) and not info.supportsQualities
            and safe(info.qualityItemIDs) and (info.qualityItemIDs == nil or readableTable(info.qualityItemIDs)
                and #info.qualityItemIDs <= 1) and not (catalog and catalog.IsForeignSession and catalog.IsForeignSession())
            and not (forever and recipeTooltipSourceChanging)
            and call(api, "IsDataSourceChanging") ~= true
    end
    if missing then
        if not learned then return end
        local skill = call(api, "GetProfessionInfoByRecipeID", recipeID)
        if not (readableTable(skill) and positiveInteger(skill.professionID) and safe(skill.parentProfessionID)) then return end
        recipe.professionSkillLineID = skill.professionID
        recipe.professionId = positiveInteger(skill.parentProfessionID) and skill.parentProfessionID or skill.professionID
        minimum, maximum = verifiedStockYield(recipe)
    end
    if not (positiveInteger(minimum) and positiveInteger(maximum) and maximum >= minimum) then return end
    recipe.baseOutputMin, recipe.baseOutputMax = minimum, maximum
    if forever and learned and nativeRecipeSourceLocal(api) then
        recipe.professionId = recipe.professionId or modernProfession(recipeID)
        if recipe.professionId == 185 or recipe.professionId == 2939 then
            local profile = resolve(recipe, {native = true, skipModern = true, skipOperation = true})
            if profile and profile.source == "mastery" then return profile, schematic.name, true, recipe.outputItemID, info end
        end
    end
    return resolve(recipe, {native = true, foreign = true}), schematic.name, nil, recipe.outputItemID, info
end

local function minimizedSearchResult(page, owner)
    local search = page.MinimizedSearchBox
    local buttons = visible(search) and call(search, "GetButtons", search)
    if readableTable(buttons) then
        for _, button in ipairs(buttons) do
            if safe(button) and button == owner then return owner.recipeInfo end
        end
    end

    local results = page.MinimizedSearchResults
    if not visible(results) then return end
    local scroll = results.ScrollBox
    local data = call(owner, "GetElementData", owner)
    if readableTable(data) and call(scroll, "FindFrame", scroll, data) == owner then return data end
end

appendMinimizedSearchTooltip = function(tooltip, tooltipData, owner)
    if (FC.enchantingTarget or FC.target) ~= "forever" or not readableTable(tooltipData) then return end
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    local form = page and page.SchematicForm
    if not (visible(page) and visible(owner) and form and safe(form.isRecraft) and not form.isRecraft
        and safe(form.isRecraftOverride) and not form.isRecraftOverride and safe(form.isInspection) and not form.isInspection
        and safe(form.forCraftingOrders) and not form.forCraftingOrders
        and call(ProfessionsUtil, "IsCraftingMinimized") == true) or foreignSession()
        or call(Professions, "InLocalCraftingMode") ~= true or call(C_TradeSkillUI, "IsDataSourceChanging") == true then return end

    local displayed = minimizedSearchResult(page, owner)
    if not (readableTable(displayed) and positiveInteger(displayed.recipeID) and safe(displayed.learned)
        and displayed.learned == true and safe(displayed.unlockedRecipeLevel)) then return end
    local recipeID, level = displayed.recipeID, displayed.unlockedRecipeLevel
    local product, args = nativeRecipeResultProduct(tooltip, tooltipData, recipeID, level)
    if not product or next(args[2]) ~= nil then return end

    local profile, _, personal, item, info = nativeRecipeOutput(recipeID)
    if not (profile and item == product and safe(info.learned) and info.learned == true
        and info.unlockedRecipeLevel == level) then return end
    appendOutputRange(tooltip, profile, personal and L.classicOutputPerCraft or L.craftOutputOrderBase)
    if personal then appendProfileNotes(tooltip, profile, true) end
    return true
end

local function hideRecipeBaseTooltip(owner)
    if not owner or recipeBaseTooltipOwner ~= owner then return end
    recipeBaseTooltipOwner = nil
    if recipeHover and recipeHover.owner == owner then recipeHover = nil end
    local tooltip = _G.GameTooltip
    if call(tooltip, "GetOwner", tooltip) == owner then tooltip:Hide() end
end

local function showRecipeBaseTooltip(tooltip, owner, profile, name, appendExisting, personal)
    if not appendExisting then
        if recipeBaseTooltipOwner ~= owner and call(tooltip, "GetOwner", tooltip) == owner
            and call(tooltip, "IsShown", tooltip) == true then return end
        tooltip:SetOwner(owner, "ANCHOR_RIGHT")
        tooltip:SetText(name)
    end
    appendOutputRange(tooltip, profile, personal and L.classicOutputPerCraft or L.craftOutputOrderBase)
    if personal then appendProfileNotes(tooltip, profile, true) end
    recipeBaseTooltipOwner = owner
    tooltip:Show()
    return true
end

local function markRecipeHover()
    if not recipeHover then return end
    recipeHover.dirty = true
    return true
end

refreshRecipeHover = function()
    local held, tooltip = recipeHover, _G.GameTooltip
    if not (held and held.dirty) then return end
    if call(tooltip, "GetOwner", tooltip) ~= held.owner or call(tooltip, "IsShown", tooltip) ~= true then
        recipeHover, recipeBaseTooltipOwner = nil, nil
        return
    end
    if not canPaint(tooltip) then return end
    held.dirty = nil
    local profile, name, personal = held.read()
    if not profile then return hideRecipeBaseTooltip(held.owner) end
    if not (held.personal or personal) then return end
    local row = held.stockRow
    if row then
        local mixin = _G.ProfessionsRecipeListRecipeMixin
        if not (mixin and type(mixin.OnEnter) == "function" and type(tooltip.ClearLines) == "function"
            and call(row.Label, "IsTruncated", row.Label) == true) then return hideRecipeBaseTooltip(held.owner) end
        tooltip:ClearLines()
        -- Recreate Blizzard's caption before extending the tooltip again.
        local ok = pcall(mixin.OnEnter, row)
        if recipeHover ~= held then return end
        if not (ok and call(tooltip, "GetOwner", tooltip) == held.owner and call(tooltip, "IsShown", tooltip) == true) then
            return hideRecipeBaseTooltip(held.owner)
        end
    end
    showRecipeBaseTooltip(tooltip, held.owner, profile, name, row ~= nil, personal)
    held.personal = personal
end

local function trackedRecipeOutput(tracker, block)
    if not readableTable(block) or block.parentModule ~= tracker or block.used ~= true or not visible(block.HeaderButton)
        or not positiveInteger(block.id) or call(tracker, "GetExistingBlock", tracker, block.id) ~= block then return end
    local tracked = call(C_TradeSkillUI, "GetRecipesTracked", false)
    if not readableTable(tracked) then return end
    for _, id in ipairs(tracked) do
        if safe(id) and id == block.id then return nativeRecipeOutput(id) end
    end
end

local function attachTrackedRecipeTooltip()
    local target = FC.enchantingTarget or FC.target
    local tracker = _G.ProfessionsRecipeTracker
    if (target ~= "retail" and target ~= "forever") or not tracker or tracker == hookedRecipeTracker or not hooksecurefunc
        or type(tracker.OnBlockHeaderEnter) ~= "function" or type(tracker.OnBlockHeaderLeave) ~= "function"
        or type(tracker.OnFreeBlock) ~= "function" then return end
    local function hide(_, block)
        if readableTable(block) then hideRecipeBaseTooltip(block.HeaderButton) end
    end
    hooksecurefunc(tracker, "OnBlockHeaderEnter", function(self, block)
        local tooltip = _G.GameTooltip
        if self ~= _G.ProfessionsRecipeTracker or not canPaint(tooltip) then return end
        local profile, name, personal = trackedRecipeOutput(self, block)
        if not profile then return hide(self, block) end
        if showRecipeBaseTooltip(tooltip, block.HeaderButton, profile, name, false, personal) then
            recipeHover = nil
            if target == "forever" then
                local recipeID, owner = block.id, block.HeaderButton
                recipeHover = {owner = owner, personal = personal, read = function()
                    if self ~= _G.ProfessionsRecipeTracker or not safe(block.id) or block.id ~= recipeID
                        or block.HeaderButton ~= owner then return end
                    return trackedRecipeOutput(self, block)
                end}
            end
        end
    end)
    hooksecurefunc(tracker, "OnBlockHeaderLeave", hide)
    hooksecurefunc(tracker, "OnFreeBlock", hide)
    hookedRecipeTracker = tracker
end

local function craftingRecipeList()
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    return page and page.RecipeList, page and page.SchematicForm
end

local function hideRecipeListTooltip(row)
    hideRecipeBaseTooltip(row)
    hideRecipeBaseTooltip(row.Label)
end

local function recipeListSelection(row, original)
    local list, form = craftingRecipeList()
    local scroll = list and list.ScrollBox
    if not (readableTable(row) and type(row.HookScript) == "function" and visible(row) and visible(list)
        and positiveInteger(call(scroll, "FindFrameElementDataIndex", scroll, row))
        and readableTable(original) and positiveInteger(original.recipeID) and form
        and safe(form.isRecraftOverride) and not form.isRecraftOverride and safe(form.isRecraft) and not form.isRecraft
        and call(Professions, "InLocalCraftingMode") == true) or foreignSession()
        or call(C_TradeSkillUI, "IsDataSourceChanging") == true then return end
    local node = call(row, "GetElementData", row)
    local data = call(node, "GetData", node)
    if not (readableTable(data) and safe(data.recipeInfo) and data.recipeInfo == original
        and type(Professions.GetHighestLearnedRecipe) == "function") then return end
    local ok, highest = pcall(Professions.GetHighestLearnedRecipe, original)
    if not ok or not safe(highest) then return end
    local shown = highest or original
    local label = row.Label
    if not (readableTable(shown) and safe(shown.name) and shown.name == call(label, "GetText", label)) then return end
    return shown, label
end

local function onRecipeListHover(_, row, original)
    local tooltip = _G.GameTooltip
    if not canPaint(tooltip) then return end
    local shown, label = recipeListSelection(row, original)
    if not shown then return end
    local profile, name, personal = nativeRecipeOutput(shown.recipeID)
    if not profile then return end
    if not recipeListHoverRows[row] then
        row:HookScript("OnLeave", hideRecipeListTooltip)
        row:HookScript("OnHide", hideRecipeListTooltip)
        recipeListHoverRows[row] = true
    end
    local stockLabel = label and call(tooltip, "GetOwner", tooltip) == label and call(tooltip, "IsShown", tooltip) == true
    local owner = stockLabel and label or row
    if showRecipeBaseTooltip(tooltip, owner, profile, name, stockLabel, personal) then
        recipeHover = nil
        if (FC.enchantingTarget or FC.target) == "forever" then
            local recipeID = shown.recipeID
            recipeHover = {owner = owner, personal = personal, stockRow = stockLabel and row or nil, read = function()
                local current, currentLabel = recipeListSelection(row, original)
                if not current or not safe(current.recipeID) or current.recipeID ~= recipeID
                    or (stockLabel and currentLabel ~= owner) then return end
                return nativeRecipeOutput(recipeID)
            end}
        end
    end
end

local function attachRecipeListTooltip()
    local target = FC.enchantingTarget or FC.target
    local list = craftingRecipeList()
    local registry = EventRegistry
    if (target == "retail" or target == "forever") and list and list.ScrollBox and registry and registry ~= recipeListHoverRegistry
        and type(registry.RegisterCallback) == "function" then
        registry:RegisterCallback("ProfessionsDebug.CraftingRecipeListRecipeEntered", onRecipeListHover, Native)
        recipeListHoverRegistry = registry
    end
end

local function attach()
    attachRecipeLevelMenu()
    attachTrackedRecipeTooltip()
    attachRecipeListTooltip()
    if not dedicatedStudyHooked and (FC.enchantingTarget or FC.target) == "forever" and EventRegistry
        and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("TalentDisplay.TooltipCreated", addDedicatedStudyTooltip, Native)
        dedicatedStudyHooked = true
    end
    local host = _G.ProfessionsFrame
    local page = host and host.CraftingPage
    attachForm(page and page.SchematicForm)
    local orderView = host and host.OrdersPage and host.OrdersPage.OrderView
    attachForm(orderView and orderView.OrderDetails and orderView.OrderDetails.SchematicForm, orderView)
    local customer = _G.ProfessionsCustomerOrdersFrame
    customerOrderForm = customer and customer.Form

    local tooltip = _G.GameTooltip
    if not legacyCraftHooked and _G.CraftFrame and _G.CraftIcon and hooksecurefunc and tooltip
        and type(tooltip.SetCraftSpell) == "function" then
        legacyCraftHooked = true
        hooksecurefunc(tooltip, "SetCraftSpell", function(tip, index)
            if appendClassicCraftOutput(tip, index) then tip:Show() end
        end)
    end

    local frame, icon = _G.TradeSkillFrame, _G.TradeSkillSkillIcon
    if frame and frame.HookScript and icon and icon.HookScript and not legacyHooked
        and type(TradeSkillFrame_SetSelection) == "function" and hooksecurefunc then
        legacyHooked = true
        pcall(events.RegisterEvent, events, "LEARNED_SPELL_IN_SKILL_LINE")
        hooksecurefunc("TradeSkillFrame_SetSelection", function(index)
            -- Blizzard rewrites this font string only for its selected recipe.
            local selected = legacySelectedRow(frame)
            if positiveInteger(index) and index == selected then
                legacy.applied, legacy.original = nil, nil
                previews[icon] = nil
                if variableHover == icon then refreshVariableHover() end
            end
            schedule()
        end)
        frame:HookScript("OnShow", schedule)
        frame:HookScript("OnHide", function()
            previews[icon] = nil
            stopVariableHover(icon)
            schedule()
        end)
        local refreshesItem = tooltip and type(tooltip.SetTradeSkillItem) == "function"
        local function appendLegacyTooltip(tip, stockIndex)
            local index = legacySelectedRow(frame)
            if not index or stockIndex and stockIndex ~= index or not visible(icon)
                or call(tip, "GetOwner", tip) ~= icon then return end
            if classicTradeSkillLinked() then
                if appendClassicLinkedOutput(tip, frame, icon) then tip:Show() end
            elseif not foreignSession() and (matchesLegacyPreview(previews[icon], index) and addTooltip(tip)
                or appendClassicEffect(tip, frame, false)) then
                tip:Show()
            end
        end
        if refreshesItem then
            -- The Blizzard icon calls SetTradeSkillItem again while hovered.
            hooksecurefunc(tooltip, "SetTradeSkillItem", function(tip, index, reagentIndex)
                if safe(reagentIndex) and reagentIndex == nil and positiveInteger(index) then
                    appendLegacyTooltip(tip, index)
                end
            end)
        end
        icon:HookScript("OnEnter", function()
            if not refreshesItem then appendLegacyTooltip(_G.GameTooltip) end
            if hasVariableHover(previews[icon]) then
                variableHover = icon
                schedule()
            end
        end)
        icon:HookScript("OnLeave", function() stopVariableHover(icon) end)
    end
    if (page or orderView or customerOrderForm or _G.InspectRecipeFrame) and not tooltipHooked
        and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall then
        tooltipHooked = true
        TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(tooltip, tooltipData)
            addTooltip(tooltip, legacyHooked, tooltipData)
        end)
    end
end

local function invalidateLegacyOutput()
    local icon = _G.TradeSkillSkillIcon
    local previous = icon and previews[icon]
    if icon then previews[icon] = nil end
    if not previous or matchesLegacyPreview(previous, legacySelectedRow(_G.TradeSkillFrame)) then
        restoreCount(legacy)
    else
        -- The native frame may already have painted a different recipe.
        legacy.applied, legacy.original = nil, nil
    end
    legacy.professionName, legacy.professionID = nil, nil
    if variableHover and variableHover == icon then refreshVariableHover() end
end

local function refreshLegacyCauldron(preview, event, id, isGuildPerkSpell)
    local profile = preview.profile
    local cauldron = profile and profile.anniversaryCauldron
    if not cauldron or cauldron.kind ~= "discovery" then return end
    local learned = event == "NEW_RECIPE_LEARNED" or event == "LEARNED_SPELL_IN_SKILL_LINE" and isGuildPerkSpell == false
    if event ~= "SPELLS_CHANGED" and not (learned and positiveInteger(id)
        and id == cauldron.cauldronRecipeID and cauldron.cauldronRecipeKnown ~= true) then return end
    local current = call(FC.CraftOutputLegacy, "GetAnniversaryCauldronOutput", preview.recipe)
    if not current or current.recipeID ~= cauldron.recipeID or current.cauldronRecipeID ~= cauldron.cauldronRecipeID
        or (learned and current.cauldronRecipeKnown ~= true) then
        profile.anniversaryCauldron = nil
    elseif current.cauldronRecipeKnown ~= cauldron.cauldronRecipeKnown then
        profile.anniversaryCauldron = current
    end
end

local function invalidateLegacyMastery(event, id, isGuildPerkSpell)
    local icon = _G.TradeSkillSkillIcon
    local preview = icon and previews[icon]
    if not (preview and not foreignSession() and matchesLegacyPreview(preview, legacySelectedRow(_G.TradeSkillFrame))) then return end
    refreshLegacyCauldron(preview, event, id, isGuildPerkSpell)
    if event == "NEW_RECIPE_LEARNED" then return end
    local variable = preview.variable
    if variable and variable.kind == "gem-cut" then
        local current = variableOutput(preview.recipe, {native = true})
        if not current or current.recipeID ~= variable.recipeID or current.perfectionKnown ~= variable.perfectionKnown then
            invalidateLegacyOutput()
        end
        return
    end
    local profile = preview.profile
    if not profile then return end

    local changed
    if event == "QUEST_TURNED_IN" then
        changed = positiveInteger(id) and id == profile.masteryQuestID and profile.masteryActive ~= true
    elseif event == "LEARNED_SPELL_IN_SKILL_LINE" then
        changed = positiveInteger(id) and id == profile.masterySpellID and profile.masteryActive ~= true
    else
        local knowsSpell = FC.CraftOutput and FC.CraftOutput.KnowsSpell
        if knowsSpell and positiveInteger(profile.masterySpellID) then
            changed = knowsSpell(profile.masterySpellID) ~= profile.masteryActive
        end
    end
    if changed then invalidateLegacyOutput() end
end

function Native.Install()
    if events then return end
    events = CreateFrame("Frame")
    for _, event in ipairs({"ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_UPDATE", "CRAFT_SHOW",
        "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_LIST_UPDATE",
        "TRADE_SKILL_DETAILS_UPDATE",
        "SPELLS_CHANGED", "SKILL_LINES_CHANGED", "QUEST_TURNED_IN", "NEW_RECIPE_LEARNED", "CRAFTING_DETAILS_UPDATE",
        "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
        "CRAFTINGORDERS_CLAIMED_ORDER_ADDED", "CRAFTINGORDERS_CLAIMED_ORDER_UPDATED", "CRAFTINGORDERS_CLAIMED_ORDER_REMOVED",
        "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_REGEN_ENABLED"}) do
        pcall(events.RegisterEvent, events, event)
    end
    if FC.target == "era" then pcall(events.RegisterEvent, events, "PLAYER_LEVEL_UP") end
    local target = FC.enchantingTarget or FC.target
    if target == "retail" then pcall(events.RegisterEvent, events, "BAG_UPDATE") end
    if target == "forever" then
        pcall(events.RegisterEvent, events, "MAJOR_FACTION_UNLOCKED")
        pcall(events.RegisterEvent, events, "MAJOR_FACTION_RENOWN_LEVEL_CHANGED")
    end
    if target == "retail" or target == "forever" then
        pcall(events.RegisterEvent, events, "PROFESSION_EQUIPMENT_CHANGED")
        local registered
        if events.RegisterUnitEvent then
            local ok, accepted = pcall(events.RegisterUnitEvent, events, "UNIT_AURA", "player")
            registered = ok and accepted == true
        end
        if not registered then pcall(events.RegisterEvent, events, "UNIT_AURA") end
    end
    events:SetScript("OnEvent", function(_, event, addon, detail, previousRenown)
        if event == "ADDON_LOADED" then
            if addon ~= "Blizzard_Professions" and addon ~= "Blizzard_TradeSkillUI"
                and addon ~= "Blizzard_ProfessionsCustomerOrders" and addon ~= "Blizzard_LegacySystem"
                and addon ~= "Blizzard_CraftUI" and addon ~= "Blizzard_ObjectiveTracker" then return end
            attach()
        elseif event == "TRADE_SKILL_SHOW" then
            changing, recipeTooltipSourceChanging = nil, nil
            invalidateLegacyOutput()
            markRecipeHover()
            attach()
        elseif event == "CRAFT_SHOW" then
            attach()
        elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGING" or event == "TRADE_SKILL_CLOSE" then
            changing = true
            recipeTooltipSourceChanging = event == "TRADE_SKILL_DATA_SOURCE_CHANGING"
            invalidateLegacyOutput()
            markRecipeHover()
        elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
            changing, recipeTooltipSourceChanging = nil, nil
            invalidateLegacyOutput()
            markRecipeHover()
        elseif event == "TRADE_SKILL_DETAILS_UPDATE" then
            local icon = _G.TradeSkillSkillIcon
            if not icon or not visible(_G.TradeSkillFrame) then return end
            previews[icon] = nil
            restoreCount(legacy)
        elseif event == "CRAFTINGORDERS_CLAIMED_ORDER_ADDED" or event == "CRAFTINGORDERS_CLAIMED_ORDER_UPDATED"
            or event == "CRAFTINGORDERS_CLAIMED_ORDER_REMOVED" then
            for form, state in pairs(forms) do
                if state.orderView and form.OutputIcon then previews[form.OutputIcon] = nil end
            end
        elseif event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED" then
            legacy.professionName = nil
            if event == "SPELLS_CHANGED" then invalidateLegacyMastery(event, addon) end
        elseif event == "LEARNED_SPELL_IN_SKILL_LINE" then
            if not positiveInteger(addon) or not visible(_G.TradeSkillFrame) or foreignSession() then return end
            legacy.professionName = nil
            invalidateLegacyMastery(event, addon, previousRenown)
        elseif event == "QUEST_TURNED_IN" or event == "NEW_RECIPE_LEARNED" then
            invalidateLegacyMastery(event, addon)
        elseif event == "PROFESSION_EQUIPMENT_CHANGED" then
            local catalog = FC.Catalog
            if catalog and catalog.InvalidateProfessionOutput and safe(detail) and type(detail) == "boolean" then
                catalog.InvalidateProfessionOutput(addon)
            end
            return refreshEquipment(addon)
        elseif event == "TRAIT_CONFIG_UPDATED" then
            if target == "retail" or target == "forever" then refreshSpecialization(addon) end
            if recipeHover and positiveInteger(addon) then
                local constants = Constants and Constants.LegacyConsts
                local treeID = constants and constants.LEGACY_TREE_PROFESSIONS_ID
                if positiveInteger(treeID) and call(C_Traits, "GetConfigIDByTreeID", treeID) == addon then markRecipeHover() end
            end
        elseif event == "MAJOR_FACTION_UNLOCKED" or event == "MAJOR_FACTION_RENOWN_LEVEL_CHANGED" then
            local constants = Constants and Constants.LegacyConsts
            local factionID = constants and constants.LEGACY_REWARD_TRACK_FACTION_ID
            if target ~= "forever" or not positiveInteger(factionID) or not safe(addon) or addon ~= factionID then return end
            if event == "MAJOR_FACTION_RENOWN_LEVEL_CHANGED"
                and not (positiveInteger(detail) and safe(previousRenown) and previousRenown == 0) then return end
            if not markRecipeHover() then
                local info = personalItemRecipeInfo(personalForm())
                local professionID = info and modernProfession(info.recipeID)
                if professionID ~= 185 and professionID ~= 2939 then return end
            end
        elseif event == "BAG_UPDATE" then
            local bags, salvage = Enum and Enum.BagIndex, FC.CraftOutputSalvage
            if not (selectedSalvage and salvage and salvage.UsesProfessionBag and bags and positiveInteger(addon)
                and bags.Bag_1 and bags.Bag_4 and addon >= bags.Bag_1 and addon <= bags.Bag_4
                and salvage.UsesProfessionBag(selectedSalvage.recipeID)) then return end
        elseif event == "UNIT_AURA" then
            return scheduleAuraRefresh(addon)
        end
        schedule()
    end)
    if FC.On then
        FC:On("VARIABLE_CRAFT_OUTPUT_CHANGED", function(_, recipeID)
            local preview = variableHover and previews[variableHover]
            local output = preview and (preview.variable or preview.salvage)
            if output and output.recipeID == recipeID then refreshVariableHover() end
            if (selectedVariable and selectedVariable.recipeID == recipeID)
                or (selectedSalvage and selectedSalvage.recipeID == recipeID) then refreshShownVariableOutput() end
        end)
    end
    attach()
    schedule()
end

Native.Install()
