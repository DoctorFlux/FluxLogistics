local _, FC = ...
local Enchanting = {}
FC.Enchanting = Enchanting

local L = FC.L.enchanting

local function readable(value)
    return not (issecretvalue and issecretvalue(value))
end

function Enchanting.MatchesTarget(recipe, target)
    if not target then return true end
    if not target.equipLoc then return false end
    return recipe.enchantSlots and recipe.enchantSlots[target.equipLoc] == true
end

local function reagentCoverage(reagents, count)
    if not reagents then return false, {} end
    local stock, byItem = {}, {}
    for _, reagent in ipairs(reagents) do
        local row = byItem[reagent.itemID]
        if not row then
            local have = count(reagent.itemID)
            row = {itemID = reagent.itemID, quantity = 0, have = type(have) == "number" and have or nil}
            byItem[reagent.itemID] = row
            stock[#stock + 1] = row
        end
        row.quantity = row.quantity + reagent.quantity
    end
    for _, row in ipairs(stock) do
        if not row.have or row.have < row.quantity then return false, stock end
    end
    return true, stock
end

function Enchanting.BuildRows(recipes, target, readyOnly, search, readCount)
    search = (search or ""):lower()
    local countCache, result = {}, {}
    local function count(itemID)
        local have = countCache[itemID]
        if have == nil then
            local value = readCount(itemID)
            have = readable(value) and type(value) == "number" and value or false
            countCache[itemID] = have
        end
        return have
    end
    for _, recipe in ipairs(recipes or {}) do
        if recipe.learned == true and recipe.outputKind == "enchant" and type(recipe.name) == "string"
            and Enchanting.MatchesTarget(recipe, target) and recipe.name:lower():find(search, 1, true) then
            local choice, ready, stock
            for _, candidate in ipairs(recipe.reagentChoices or {}) do
                local covered, materials = reagentCoverage(candidate.reagents, count)
                if not choice or covered then choice, ready, stock = candidate, covered, materials end
                if covered then break end
            end
            if not choice then ready, stock = reagentCoverage(recipe.reagents, count) end
            if ready or not readyOnly then
                result[#result + 1] = { recipe = recipe, choice = choice, stock = stock, ready = ready }
            end
        end
    end
    table.sort(result, function(a, b)
        if a.ready ~= b.ready then return a.ready end
        if a.recipe.name ~= b.recipe.name then return a.recipe.name < b.recipe.name end
        return tostring(a.recipe.id) < tostring(b.recipe.id)
    end)
    return result
end

local carried = {bags = true, bank = false, warband = false, equipped = false,
    mail = false, void = false, auctions = false, guild = false, charges = false}

local function liveCount(itemID)
    local adapter = FC.InventoryAdapter
    local have
    if adapter and FC.state and FC.state.ready then
        if not adapter.GetStatus().reliable then return end
        have = adapter.Count(itemID)
    else
        local inventory = Flux and Flux.Inventory
        if inventory and inventory.GetLiveCount and inventory.IsReliable and inventory.IsReliable() then
            have = inventory.GetLiveCount(itemID, carried)
        end
    end
    if readable(have) and type(have) == "number" then return have end
end

local function carriedCount(itemID, job)
    local have = liveCount(itemID)
    if have and FC.Queue then return FC.Queue.AvailableCount(tostring(itemID), have, job) end
    return have
end

function Enchanting.TargetLabel(target)
    if not target then return end
    local name = target.name or target.link or L.target
    if target.scope == "trade" then return L.tradeTarget:format(name) end
    if target.scope == "equipment" then return L.equippedTarget:format(name) end
    return name
end

function Enchanting.Preview(recipe, target, job, quantity)
    local task = job and FC.Queue.GetEnchantTask(job)
    local preview
    if task and task.recipeId == recipe.id then
        local choice = task.reagentChoice
        local ready, stock = reagentCoverage(choice and choice.reagents or recipe.reagents,
            function(itemID) return carriedCount(itemID, job) end)
        preview = {recipe = recipe, choice = choice, ready = ready and FC.Queue.GetReadyEnchant(job, liveCount) == task,
            stock = stock}
    elseif not job then
        preview = recipe and Enchanting.BuildRows({recipe}, nil, false, nil, carriedCount)[1]
    end
    if not preview then return end
    quantity = not job and quantity or 1
    local tree = {outputKind = "enchant", recipeID = recipe.id, name = recipe.name, icon = recipe.icon,
        applicationCount = quantity > 1 and quantity or nil,
        targetLabel = Enchanting.MatchesTarget(recipe, target) and Enchanting.TargetLabel(target) or nil, children = {}}
    for _, material in ipairs(preview.stock) do
        local needed = material.quantity * quantity
        local allocated = math.max(0, math.min(material.have or 0, needed))
        tree.children[#tree.children + 1] = {
            itemID = material.itemID,
            source = allocated == needed and "Owned" or "Missing",
            materialCount = (material.have or "?") .. "/" .. needed,
            quantity = needed,
            needed = needed,
            required = needed,
            allocated = allocated,
        }
    end
    preview.tree = tree
    return preview
end

function Enchanting.Targets(recipe)
    local clients = FC.Clients
    if not recipe or recipe.outputKind ~= "enchant" or not (clients and clients.GetEnchantTargets) then return {} end
    local matches = {}
    for _, target in ipairs(clients.GetEnchantTargets() or {}) do
        if Enchanting.MatchesTarget(recipe, target) then matches[#matches + 1] = target end
    end
    return matches
end

function Enchanting.CurrentTradeTarget()
    local clients = FC.Clients
    if clients and clients.GetTradeEnchantTarget then return clients.GetTradeEnchantTarget() end
end

function Enchanting.TradeMatches()
    local target = Enchanting.CurrentTradeTarget()
    local catalog = FC.Catalog
    if not target or not (catalog and catalog.GetOpenEnchantRecipes) then return {}, target end
    return Enchanting.BuildRows(catalog.GetOpenEnchantRecipes(), target, false, nil, carriedCount), target
end

local application

function Enchanting.IsApplying()
    return application ~= nil and not application.submitting
end

function Enchanting.GetActiveBatch()
    local attempt = application
    if not (attempt and attempt.job and attempt.castGUID) then return end
    local batch = {job = attempt.job, task = attempt.task, total = 1, baseline = attempt.baseline,
        completed = attempt.succeeded and 1 or 0, waiting = attempt.succeeded}
    if not batch.waiting and UnitCastingInfo then
        local _, _, _, startMs, endMs, _, guid, _, spellID = UnitCastingInfo("player")
        if readable(guid) and guid == attempt.castGUID and readable(spellID) and spellID == attempt.spellID
            and readable(startMs) and readable(endMs) and type(startMs) == "number" and type(endMs) == "number"
            and startMs >= 0 and endMs > startMs and endMs < math.huge then
            batch.cast = {guid = guid, startTimeMs = startMs, endTimeMs = endMs}
            batch.secondsPerCraft = (endMs - startMs) / 1000
        end
    end
    return batch
end

function Enchanting.ReadyOrder(preferred)
    local queue = FC.Queue
    if preferred and preferred.outputKind ~= "enchant" then return end
    if preferred and queue.GetReadyEnchant(preferred, liveCount) then return preferred end
    for _, job in ipairs(queue.GetOpenJobs()) do
        if job ~= preferred and job.outputKind == "enchant" and (not preferred or queue.CanGroup(preferred, job))
            and queue.GetReadyEnchant(job, liveCount) then return job end
    end
end

local function finishApplication(attempt, message)
    if application ~= attempt then return end
    application = nil
    if FC.Emit then FC:Emit("ENCHANT_APPLICATION_CHANGED", message, attempt.job) end
end

local function enchantLinkFields(link)
    if type(link) == "string" then return link:match("item:(%d+):(%d*)([^|]*)") end
end

local function confirmsSelectedTarget(attempt)
    local target = attempt.target
    local current = FC.Clients.ReadEnchantTarget and FC.Clients.ReadEnchantTarget(target)
    if not current or current.scope ~= target.scope or current.itemID ~= target.itemID or current.slot ~= target.slot
        or current.bag ~= target.bag or current.guid ~= target.guid or current.tradeSession ~= target.tradeSession then return end
    if attempt.usedTarget and current.link == target.link then return true end
    if current.scope == "trade" and current.link == target.link and current.tradeEnchant
        and current.tradeEnchant ~= target.tradeEnchant then return true end
    local item, enchant, other = enchantLinkFields(current.link)
    local beforeItem, beforeEnchant, beforeOther = enchantLinkFields(target.link)
    return item and item == beforeItem and other == beforeOther and enchant ~= beforeEnchant and (tonumber(enchant) or 0) > 0
end

local function reconcileApplication(attempt)
    if application ~= attempt or attempt.submitting then return end
    if attempt.target and attempt.castGUID then
        attempt.matchedTarget = attempt.matchedTarget or confirmsSelectedTarget(attempt)
    end
    if not attempt.succeeded then return end
    if not attempt.nativeResult then
        if attempt.target then
            if not attempt.matchedTarget then return end
        elseif not next(attempt.reagents) then return end
        for itemID, stock in pairs(attempt.reagents) do
            local after = liveCount(itemID)
            if after == nil or stock.before - after ~= stock.quantity then return end
        end
    end
    if attempt.job and not FC.Queue.RecordEnchant(attempt.job, attempt.task, attempt.castGUID) then
        finishApplication(attempt, L.resultUnverified)
    else
        finishApplication(attempt, L.confirmed)
        if attempt.requirementContext and FC.Emit then
            FC:Emit("CLASSIC_REQUIREMENT_ATTEMPT", attempt.recipeID, nil, attempt.requirementContext)
        end
    end
end

function Enchanting.Apply(preview, target, job)
    if not preview or not preview.recipe or not FC.Clients or not FC.Clients.Enchant then
        return false, L.unavailable
    end
    if target and not Enchanting.MatchesTarget(preview.recipe, target) then return false, L.badTarget end
    if not preview.ready then return false, L.missingReagents end
    if application then return false, L.working end
    local recipe = preview.recipe
    local task = job and FC.Queue.GetReadyEnchant(job, liveCount)
    if job and (not task or task.recipeId ~= recipe.id) then return false, L.missingReagents end
    local choice = task and task.reagentChoice or preview.choice
    local spellID = recipe.legacySpellID or recipe.recipeID
    local attempt
    if C_Timer and C_Timer.After and spellID then
        attempt = {target = target, job = job, task = task, spellID = spellID, reagents = {}, submitting = true,
            baseline = task and task.completedExecutions or 0}
        local context = recipe.legacy and FC.UI and FC.UI.GetClassicRequirementContext
        if context then
            attempt.recipeID = recipe.id
            attempt.requirementContext = context(recipe.id)
        end
        for _, reagent in ipairs(choice and choice.reagents or recipe.reagents or {}) do
            local itemID = reagent.itemID
            local stock = attempt.reagents[itemID]
            if not stock then
                local before = liveCount(itemID)
                if before == nil then return false, L.missingReagents end
                stock = {before = before, quantity = 0}
                attempt.reagents[itemID] = stock
            end
            stock.quantity = stock.quantity + reagent.quantity
        end
        application = attempt
    elseif job then
        return false, L.unavailable
    end
    local ok, reason, phase, usedTarget = FC.Clients.Enchant(recipe, target, choice, job)
    if attempt then
        attempt.submitting = nil
        if not ok or attempt.failed then
            application = nil
            return false, reason or attempt.failed or L.unavailable
        end
        attempt.phase = phase
        attempt.usedTarget = usedTarget == true
        C_Timer.After(0, function() reconcileApplication(attempt) end)
        C_Timer.After(60, function()
            reconcileApplication(attempt)
            finishApplication(attempt, attempt.succeeded and L.resultUnverified or L.interrupted)
        end)
    end
    if ok and phase == "native_target" then
        if target then reason = target.scope == "trade" and L.nativeTradeTarget or L.nativeTarget
        else reason = L.nativeChooseTarget end
    end
    return ok, reason or (ok and L.submitted or L.unavailable), phase
end

local function observeApplication(event, ...)
    local attempt = application
    if not attempt then return end
    local first, second, third, fourth = ...
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if first ~= "FluxLogistics" or type(second) ~= "string" or not (second:find("Craft", 1, true)
            or second:find("Enchant", 1, true)) then return end
        if attempt.submitting then attempt.failed = L.blocked else finishApplication(attempt, L.blocked) end
        return
    end
    if event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        local target = attempt.target
        if readable(first) and type(first) == "table" and readable(first.isEnchant) and first.isEnchant == true
            and (target and target.guid and readable(first.itemGUID) and first.itemGUID == target.guid
                or not target and attempt.castGUID) then
            attempt.nativeResult = true
        end
    elseif event:find("^UNIT_SPELLCAST_") then
        local guid, spellID = second, third
        if event == "UNIT_SPELLCAST_SENT" then guid, spellID = third, fourth end
        if not readable(first) or first ~= "player" or not readable(spellID) or spellID ~= attempt.spellID
            or not readable(guid) or type(guid) ~= "string" or guid == "" then return end
        if event == "UNIT_SPELLCAST_SENT" or event == "UNIT_SPELLCAST_START" then
            attempt.castGUID = attempt.castGUID or guid
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" and not attempt.castGUID then
            -- Some instant applications report success without START/SENT.
            -- Keep waiting for the enchant result or the carried reagent evidence.
            attempt.castGUID, attempt.succeeded = guid, true
        elseif attempt.castGUID == guid then
            if event == "UNIT_SPELLCAST_SUCCEEDED" then attempt.succeeded = true
            elseif not attempt.succeeded then
                finishApplication(attempt, L.interrupted)
                return
            end
        end
        if attempt.job and FC.Emit then FC:Emit("CRAFT_CAST_CHANGED") end
    elseif event == "CURRENT_SPELL_CAST_CHANGED" and attempt.phase == "native_target" and not attempt.castGUID then
        local isTargeting = C_Spell and C_Spell.IsSpellTargeting or SpellIsTargeting
        if not isTargeting or isTargeting() then return end
        -- Targeting can clear immediately before the spell's SENT event.
        C_Timer.After(0.3, function()
            if not attempt.castGUID and not isTargeting() then finishApplication(attempt, L.interrupted) end
        end)
    end
    reconcileApplication(attempt)
end

local nativeTargetPicker

local function isVisible(frame)
    return frame and frame.IsVisible and frame:IsVisible()
end

local function currentEnchantTransaction(recipe)
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    local form = page and page.SchematicForm
    if not isVisible(page) or not (form and form.GetRecipeInfo and form.GetTransaction) then return end
    local info = form:GetRecipeInfo()
    if not readable(info) or type(info) ~= "table" or not readable(info.recipeID) or info.recipeID ~= recipe.recipeID
        or not readable(info.learned) or info.learned ~= true then return end
    local transaction = form:GetTransaction()
    if transaction and transaction.GetRecipeID and transaction.CreateCraftingReagentInfoTbl then
        local id = transaction:GetRecipeID()
        if readable(id) and id == recipe.recipeID then return transaction, page end
    end
end

local function ownsNativeTargetPicker(picker)
    return picker and picker.flyout and picker.flyout.GetBehavior and picker.flyout:GetBehavior() == picker.behavior
end

function Enchanting.CloseNativeTargetPicker()
    local picker = nativeTargetPicker
    nativeTargetPicker = nil
    if picker and picker.flyout and picker.event and picker.owner and type(picker.flyout.UnregisterCallback) == "function" then
        pcall(picker.flyout.UnregisterCallback, picker.flyout, picker.event, picker.owner)
    end
    if ownsNativeTargetPicker(picker) then CloseProfessionsItemFlyout() end
end

local function nativeItemGUID(item)
    if not item or not item.GetItemGUID then return end
    local guid = item:GetItemGUID()
    if readable(guid) and type(guid) == "string" then return guid end
end

function Enchanting.OpenNativeTargetPicker(owner, preview, onPicked)
    local recipe = preview and preview.recipe
    local clients = FC.Clients
    local events = ProfessionsFlyoutMixin and ProfessionsFlyoutMixin.Event
    if not recipe or recipe.outputKind ~= "enchant" or not recipe.recipeID or not recipe.learned
        or not isVisible(owner) or type(onPicked) ~= "function"
        or not (clients and clients.IsEnchantingOpen and clients.IsEnchantingOpen())
        or not (clients.SameEnchantTarget and events and events.ItemSelected)
        or type(CreateProfessionsEnchantFlyout) ~= "function" or type(OpenProfessionsItemFlyout) ~= "function"
        or type(IsProfessionsItemFlyoutOpen) ~= "function" or type(CloseProfessionsItemFlyout) ~= "function"
        or (InCombatLockdown and InCombatLockdown()) then return false end

    local transaction, page = currentEnchantTransaction(recipe)
    if not transaction then return false end
    if IsProfessionsItemFlyoutOpen() then
        nativeTargetPicker = nil
        CloseProfessionsItemFlyout()
        return true
    end

    local owned = {}
    for _, target in ipairs(Enchanting.Targets(recipe)) do
        if target.scope ~= "trade" and readable(target.guid) and type(target.guid) == "string" then
            owned[target.guid] = target
        end
    end
    local behavior = CreateProfessionsEnchantFlyout(transaction)
    local getElements = behavior and behavior.GetElements
    if type(getElements) ~= "function" then return false end
    behavior.GetElements = function(self, filterAvailable)
        local elements = getElements(self, filterAvailable)
        local items = {}
        for _, item in ipairs(elements.items or {}) do
            if owned[nativeItemGUID(item)] then items[#items + 1] = item end
        end
        return {items = items}
    end

    -- Attach to the profession page so Flowcraft's clipped plan does not
    -- crop Blizzard's picker. The anchor still follows the Flowcraft button.
    local flyout = OpenProfessionsItemFlyout(owner, page, behavior)
    local flyoutType = type(flyout)
    if (flyoutType ~= "table" and flyoutType ~= "userdata") or type(flyout.GetBehavior) ~= "function"
        or type(flyout.RegisterCallback) ~= "function" then
        if IsProfessionsItemFlyoutOpen() then CloseProfessionsItemFlyout() end
        return false
    end
    local picker = {flyout = flyout, behavior = behavior, event = events.ItemSelected, owner = owner}
    nativeTargetPicker = picker
    if type(flyout.UnregisterCallback) == "function" then
        pcall(flyout.UnregisterCallback, flyout, events.ItemSelected, owner)
    end
    flyout:RegisterCallback(events.ItemSelected, function(_, _, element)
        if nativeTargetPicker ~= picker or not ownsNativeTargetPicker(picker) or not isVisible(owner)
            or currentEnchantTransaction(recipe) ~= transaction
            or (InCombatLockdown and InCombatLockdown()) then return end
        local expected = element and owned[nativeItemGUID(element.item)]
        if not expected then return end
        for _, target in ipairs(Enchanting.Targets(recipe)) do
            if target.scope ~= "trade" and clients.SameEnchantTarget(expected, target) then
                nativeTargetPicker = nil
                onPicked(target)
                return
            end
        end
    end, owner)
    return true
end

if not FC.enchantingTarget or not CreateFrame or not (FC.Clients and FC.Clients.IsEnchantingOpen) then return end

local function nativeOnly()
    return FC.enchantingTarget == "retail" or FC.enchantingTarget == "era"
        or FC.enchantingTarget == "anniversary" or isVisible(_G.CraftFrame)
        or FC.UI and FC.UI.saved and FC.UI.saved.nativeMode == true
end

local function sameTarget(a, b)
    if not a or not b then return a == b end
    if FC.Clients.SameEnchantTarget then return FC.Clients.SameEnchantTarget(a, b) end
    return a == b or a.key and a.key == b.key
end

local function selectNativeRecipe(recipe, target)
    if not sameTarget(target, Enchanting.CurrentTradeTarget()) then return end
    local index = FC.Catalog.ResolveLive(recipe)
    if not index then return end
    if recipe.legacy then
        local select = recipe.legacyCraft and _G.CraftFrame_SetSelection or _G.TradeSkillFrame_SetSelection
        if type(select) == "function" then select(index) end
        return
    end
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    local api = _G.C_TradeSkillUI
    local info = api and api.GetRecipeInfo and api.GetRecipeInfo(index)
    if isVisible(page) and page.SelectRecipe and type(info) == "table" and readable(info.recipeID)
        and info.recipeID == index and info.learned == true then page:SelectRecipe(info) end
end

local function openNativeTradeRecipes(button)
    if not Enchanting.CurrentTradeTarget() then return end
    if not FC.Clients.IsEnchantingOpen() then
        if FC.Clients.OpenEnchanting then FC.Clients.OpenEnchanting() end
        return
    end
    local rows, target = Enchanting.TradeMatches()
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(button, function(_, root)
            root:CreateTitle(Enchanting.TargetLabel(target) or L.title)
            if #rows == 0 then
                root:CreateTitle(L.noRecipes)
            else
                if #rows > 12 and root.SetScrollMode then root:SetScrollMode(280) end
                for _, row in ipairs(rows) do
                    local recipe = row.recipe
                    local label = row.ready and "|cff69e084" .. recipe.name .. "|r" or recipe.name
                    root:CreateButton(label, function() selectNativeRecipe(recipe, target) end)
                end
            end
        end)
    elseif rows[1] then
        selectNativeRecipe(rows[1].recipe, target)
    end
end

local tradeButton, lastTarget, scheduled
local function refreshTrade()
    scheduled = nil
    local target = Enchanting.CurrentTradeTarget()
    if not sameTarget(lastTarget, target) then
        lastTarget = target
        if FC.Emit then FC:Emit("ENCHANT_TARGET_CHANGED", target) end
    end

    local frame = _G.TradeFrame
    if target and nativeOnly() and isVisible(frame) and FC.Clients.CanOpenEnchanting
        and FC.Clients.CanOpenEnchanting() then
        if not tradeButton then
            tradeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
            tradeButton:SetSize(98, 22)
            tradeButton:SetText(L.title)
            tradeButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -34, -6)
            tradeButton:SetScript("OnClick", openNativeTradeRecipes)
        end
        tradeButton:Show()
    elseif tradeButton then
        tradeButton:Hide()
    end
end

local events = CreateFrame("Frame")
local tradeEvents = {TRADE_SHOW = true, TRADE_TARGET_ITEM_CHANGED = true, TRADE_CLOSED = true,
    TRADE_SKILL_SHOW = true, CRAFT_SHOW = true, GET_ITEM_INFO_RECEIVED = true}
for event in pairs(tradeEvents) do pcall(events.RegisterEvent, events, event) end
for _, event in ipairs({"BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "CURRENT_SPELL_CAST_CHANGED",
    "TRADE_SKILL_ITEM_CRAFTED_RESULT", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN"}) do
    local register = event:find("^UNIT_SPELLCAST_") and events.RegisterUnitEvent
    if register then pcall(register, events, event, "player") else pcall(events.RegisterEvent, events, event) end
end
if FC.On then FC:On("INVENTORY_CHANGED", function() if application then reconcileApplication(application) end end) end
events:SetScript("OnEvent", function(_, event, ...)
    observeApplication(event, ...)
    if not tradeEvents[event] then return end
    if event == "GET_ITEM_INFO_RECEIVED" and not isVisible(_G.TradeFrame) then return end
    if scheduled then return end
    if C_Timer and C_Timer.After then
        -- The client adapter publishes the new trade slot revision during the same event.
        scheduled = true
        C_Timer.After(0, refreshTrade)
    else
        refreshTrade()
    end
end)
