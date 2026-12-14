local _, FC = ...
local UI = {}
FC.NetworkUI = UI

local L = FC.L.network
if not CreateFrame or FC.disabled and not FC.enchantingTarget then return end

local personalSource = {bank = true, mail = true}
local craftDialog

local function baganatorLoaded()
    local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return Baganator ~= nil or isLoaded and isLoaded("Baganator")
end

local function button(parent, label, width, click)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(width, 22)
    control:SetText(label)
    control:SetScript("OnClick", click)
    return control
end

local function caption(parent, template, text, point, x, y)
    local label = parent:CreateFontString(nil, "OVERLAY", template)
    label:SetPoint(point, x, y)
    label:SetText(text)
    return label
end

local function refreshPendingButton(includeIncoming, useQueued)
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    if not followup then return end
    local merge = useQueued and FC.Logistics and FC.Logistics.MergePendingFollowupRefresh
    if merge and merge(followup) then
        if not includeIncoming then return end
        local sync = followup.RefreshLogisticsIfChanged
        if type(sync) == "function" then
            -- Update receipt facts before any other queued observer runs.
            sync()
            return
        end
    end
    local refresh = includeIncoming and followup.RefreshLogistics or followup.Refresh
    if refresh then refresh() end
end

function UI.RefreshPendingCharacterAction()
    refreshPendingButton()
end

local function clock()
    return GetServerTime and GetServerTime() or time and time() or 0
end

local function stockRequestKey(row)
    if row.identity == nil then return row.itemID end
    local key = FC.NetworkOrders.StockRequestKey
    return key and key(row.itemID, row.identity)
end

local function stockRequest(itemID, characterKey, location, identity)
    local requester = FC.NetworkInventory.GetCurrentActor()
    if not requester or not FC.Network.GetStockRequestLimit then return end
    if location == "warband" then characterKey = requester.key end
    local data = FC.Network.Snapshot()
    local source, item = data.byCharacter[characterKey], data.byItem[itemID]
    if not source or not item then return end
    local maximum = FC.Network.GetStockRequestLimit(data, itemID, requester.key, characterKey, location, clock(), identity)
    local orders = FC.NetworkOrders
    local reserved = orders.GetRequestedSourceCount and orders.GetRequestedSourceCount(itemID, characterKey, location, identity) or 0
    return requester, source, item, math.max(0, maximum - reserved)
end

local function requirementLimit(link, itemID)
    local queue = FC.Queue
    local job = queue and queue.GetJob(link.jobID)
    if not job or job.status ~= "queued" or queue.HasIssuedAcquisition(job) then return 0 end
    for _, entry in ipairs(queue.GetRequirements(job)) do
        if entry.id == link.requirementID and entry.itemID == itemID then
            return math.max(0, queue.AcquisitionRemaining(job, entry.requirement) - (entry.requirement.auctionAwaiting or 0))
        end
    end
    return 0
end

function UI.ValidateRequestLink(link, itemID, count)
    return not link or count <= requirementLimit(link, itemID)
end

local function showStockMessage(message, notify)
    local inventory = Flux and Flux.AccountInventory
    if inventory and inventory.ShowFeedback and inventory.ShowFeedback(message) then return end
    if notify and DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(message) end
end

local function stockRequestResult(result, reason, clear)
    local message = result and (clear and L.stockRequestCleared or L.stockRequestQuantity:format(result.quantity))
        or L.errors[reason] or reason or L.errors["source-unavailable"]
    showStockMessage(message, not result and reason ~= "request-nothing-to-clear")
    if result then refreshPendingButton() end
    return result ~= nil, message
end

local pendingStockLoads = {}

local function stockLoadKey(itemID, actorKey, sourceKey, location, operation, identity)
    return table.concat({tostring(itemID), actorKey, sourceKey or "", location or "", operation, identity or ""}, "\031")
end

local function deferStockRequest(itemID, key, actorKey, resume)
    if not (C_Item and C_Item.IsItemDataCachedByID and Item and Item.CreateFromItemID)
        or C_Item.IsItemDataCachedByID(itemID) ~= false then return false end
    local item = Item:CreateFromItemID(itemID)
    if not item or not item.ContinueOnItemLoad then return false end
    local request = {}
    pendingStockLoads[key] = request
    item:ContinueOnItemLoad(function()
        if pendingStockLoads[key] ~= request then return end
        pendingStockLoads[key] = nil
        local actor = FC.NetworkInventory.GetCurrentActor()
        if actor and actor.key == actorKey then resume() end
    end)
    local message = L.errors["request-item-data-loading"]
    if message and pendingStockLoads[key] == request then showStockMessage(message, true) end
    return true
end

function UI.OpenStockRequest(itemID, characterKey, location, anchor, bound, link, itemDataRetried, quiet, identity)
    local picker, orders = FC.NetworkQuantity, FC.NetworkOrders
    if not picker or InCombatLockdown and InCombatLockdown() then return false end
    local requester, source, item, maximum = stockRequest(itemID, characterKey, location, identity)
    if not maximum then return false end
    if not (requester.key == source.key and personalSource[location]) and FC.Network.CanRequestItem
        and FC.Network.CanRequestItem(itemID, bound, true) == false then
        return not quiet and stockRequestResult(nil, "item-not-transferable") or false
    end
    local operation = link and ("picker/" .. tostring(link.jobID) .. "/" .. tostring(link.requirementID)) or "picker"
    local key = stockLoadKey(itemID, requester.key, source.key, location, operation, identity)
    if pendingStockLoads[key] then return true end
    if maximum < 1 then
        if quiet then return false end
        if orders.SameWorld and not orders.SameWorld(requester, source) then
            return stockRequestResult(nil, "source-unavailable")
        end
        if not itemDataRetried then
            local sourceKey = source.key
            local requestLink = link and {jobID = link.jobID, requirementID = link.requirementID, quantity = link.quantity}
            if deferStockRequest(itemID, key, requester.key, function()
                UI.OpenStockRequest(itemID, sourceKey, location, anchor, bound, requestLink, true, nil, identity)
            end) then return true end
        end
        return stockRequestResult(nil, "request-stock-unavailable")
    end
    return picker.Open(anchor, {
        title = item.name, itemID = itemID, initial = link and link.quantity,
        getMaximum = function()
            local actor, _, _, limit = stockRequest(itemID, source.key, location, identity)
            if not actor or actor.key ~= requester.key then return 0 end
            if link then return math.min(limit, requirementLimit(link, itemID)) end
            return limit
        end,
        submit = function(count)
            local order, reason
            if link then
                if not UI.ValidateRequestLink(link, itemID, count) then
                    return stockRequestResult(nil, "linked-request-changed")
                end
                order, reason = orders.Create({kind = "item", itemID = itemID, quantity = count,
                    sourceKey = source.key, requesterKey = requester.key, sourceLocation = location,
                    linkedJobID = link.jobID, linkedRequirementID = link.requirementID, requestedIdentity = identity})
            else
                order, reason = orders.AdjustStockRequest(itemID, source.key, location, count, false, bound, nil, nil, identity)
            end
            return stockRequestResult(order, reason)
        end,
    })
end

function UI.ClickStockRequest(itemID, characterKey, location, mouseButton, bound, itemDataRetried, delta, identity)
    local orders, inventory = FC.NetworkOrders, FC.NetworkInventory
    if not orders.AdjustStockRequest or (InCombatLockdown and InCombatLockdown()) then return false end
    local active = inventory.GetCurrentActor()
    if not active or active.key == characterKey and location ~= "warband" and not personalSource[location] then return false end
    local clear = delta == nil and mouseButton == "RightButton"
    local removing = clear or delta and delta < 0
    local key = stockLoadKey(itemID, active.key, characterKey, location, "click", identity)
    if removing then pendingStockLoads[key] = nil
    elseif pendingStockLoads[key] then return true end
    local bulkAdd = mouseButton == "LeftButton" and delta and delta > 1
    local result, reason = orders.AdjustStockRequest(itemID, characterKey, location, delta or 1, clear, bound, nil, bulkAdd, identity)
    if not result and not removing and not itemDataRetried
        and (reason == "source-unavailable" or reason == "request-stock-unavailable") then
        local _, source = stockRequest(itemID, characterKey, location, identity)
        if source and (not orders.SameWorld or orders.SameWorld(active, source))
            and deferStockRequest(itemID, key, active.key, function()
                UI.ClickStockRequest(itemID, characterKey, location, mouseButton, bound, true, delta, identity)
            end) then return true end
    end
    local _, message = stockRequestResult(result, reason, clear or removing and result and result.quantity == 0)
    return true, message
end

local function accountStockRequest(item, mouseButton, anchor, itemDataRetried, chooseQuantity, sourceFilter, delta, identity)
    local orders, picker = FC.NetworkOrders, FC.NetworkQuantity
    if not orders.AdjustAccountStockRequest or InCombatLockdown and InCombatLockdown() then return false end
    local clear = delta == nil and mouseButton == "RightButton"
    local removing = clear or delta and delta < 0
    if chooseQuantity == nil then chooseQuantity = not clear and IsShiftKeyDown and IsShiftKeyDown() or false end
    local actor = FC.NetworkInventory.GetCurrentActor()
    local operation = chooseQuantity and "account-picker" or "account-click"
    local key = actor and stockLoadKey(item.itemID, actor.key, nil, sourceFilter, operation, identity)
    if key then
        if removing then pendingStockLoads[key] = nil
        elseif pendingStockLoads[key] then return true end
    end
    local function defer()
        return key and not itemDataRetried and deferStockRequest(item.itemID, key, actor.key, function()
            accountStockRequest(item, mouseButton, anchor, true, chooseQuantity, sourceFilter, delta, identity)
        end)
    end
    if chooseQuantity then
        if not (picker and orders.GetAccountStockRequest) then return false end
        if not actor then return stockRequestResult(nil, "actor-unavailable") end
        if orders.GetAccountStockRequest(item.itemID, sourceFilter, identity) < 1 then
            if defer() then return true end
            return stockRequestResult(nil, "request-stock-unavailable")
        end
        return picker.Open(anchor, {
            title = item.name, itemID = item.itemID,
            getMaximum = function() return orders.GetAccountStockRequest(item.itemID, sourceFilter, identity) end,
            submit = function(count)
                local result, reason = orders.AdjustAccountStockRequest(item.itemID, count, false, sourceFilter, false, true, identity)
                return stockRequestResult(result, reason)
            end,
        })
    end
    local bulkAdd = mouseButton == "LeftButton" and delta and delta > 1
    local result, reason = orders.AdjustAccountStockRequest(item.itemID, delta or 1, clear, sourceFilter, bulkAdd, true, identity)
    if not result and not removing and (reason == "source-unavailable" or reason == "request-stock-unavailable")
        and defer() then return true end
    local _, message = stockRequestResult(result, reason, clear or removing and result and result.quantity == 0)
    return true, message
end

local function craftingVisible()
    local crafting = FC.NetworkCrafting
    return crafting ~= nil and (not crafting.IsVisible or crafting.IsVisible())
end

local function priorityText(control)
    local crafting = FC.NetworkCrafting
    if not control.actorKey or not crafting then return "" end
    local value
    if control.professionID ~= nil then
        value = crafting.GetPriority(control.actorKey, control.professionID, control.recipeID)
    else
        value = crafting.GetCharacterPriority(control.actorKey) or 0
    end
    return value ~= nil and tostring(value) or ""
end

local function makePriorityControl(parent, titleText, width, refresh, report, scoped)
    local control = CreateFrame("Frame", nil, parent)
    control:SetSize(width, 22)
    caption(control, "GameFontHighlightSmall", titleText, "LEFT", 0, 0)
    local input = CreateFrame("EditBox", nil, control, "InputBoxTemplate")
    input:SetAutoFocus(false)
    input:SetNumeric(true)
    input:SetMaxLetters(3)
    input:SetSize(44, 22)
    input:SetPoint("RIGHT", 0, 0)
    local function apply(repaint)
        if not control.actorKey or not control.editing then return end
        control.editing = nil
        local text = input:GetText()
        if text == priorityText(control) then return end
        local value, ok, why = tonumber(text)
        if text ~= "" or not scoped then
            if not value or value < 0 or value > 999 or value % 1 ~= 0 then
                input:SetText(priorityText(control))
                report(L.craftPriorityInvalid)
                return
            end
        end
        local crafting = FC.NetworkCrafting
        if scoped then ok, why = crafting.SetPriority(control.actorKey, control.professionID, control.recipeID, value)
        else ok, why = crafting.SetCharacterPriority(control.actorKey, value) end
        input:SetText(priorityText(control))
        if ok and repaint then refresh() end
        report(ok and L.craftPrioritySaved or L.errors[why] or why or L.errors["source-unavailable"])
    end
    input:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.craftPriorityHint, 1, 1, 1, 1, true)
        if scoped and control.actorKey then
            local _, value = FC.NetworkCrafting.GetPriority(control.actorKey, control.professionID, control.recipeID)
            GameTooltip:AddLine(L.craftPriorityInherit, 0.8, 0.8, 0.8, true)
            GameTooltip:AddLine(L.craftPriorityCurrent:format(value or 0), 0.8, 0.8, 0.8, true)
            local profile, output = control.outputProfile, FC.CraftOutput
            if profile and output then
                local amount = profile.skillOutput and FC.L.queueEstimatedPerCraft or FC.L.craftOutputGuaranteed
                GameTooltip:AddLine(amount:format(profile.outputMin), 1, 1, 1, true)
                local specialization = output.SpecializationText(profile, control.outputRecorded)
                if specialization then GameTooltip:AddLine(specialization, 1, 1, 1, true) end
            end
            local observation = output and output.ObservationText(control.outputObservation)
            if observation then GameTooltip:AddLine(observation, 1, 1, 1, true) end
        end
        GameTooltip:Show()
    end)
    input:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    control.input, control.apply = input, apply
    input:HookScript("OnTextChanged", function(_, user) if user then control.editing = true end end)
    input:SetScript("OnEditFocusLost", function() apply(true) end)
    input:SetScript("OnEnterPressed", function() apply(true); input:ClearFocus() end)
    input:SetScript("OnEscapePressed", function()
        control.editing = nil
        input:SetText(priorityText(control))
        input:ClearFocus()
    end)
    control:Hide()
    return control
end

local function paintPriority(control, actorKey, professionID, recipeID)
    if not control then return false end
    if control.actorKey ~= actorKey or control.professionID ~= professionID or control.recipeID ~= recipeID then
        control.apply(false)
        control.actorKey, control.professionID, control.recipeID = actorKey, professionID, recipeID
        control.input:ClearFocus()
    end
    control:SetShown(actorKey ~= nil)
    if actorKey and not control.editing then control.input:SetText(priorityText(control)) end
    return actorKey ~= nil
end

local function craftCopper(amount)
    if FC.Pricing and FC.Pricing.FormatCopper then return FC.Pricing.FormatCopper(amount) end
    local format = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString
    if format then return format(amount, 10) end
    return ("%dg %ds %dc"):format(math.floor(amount / 10000), math.floor(amount / 100) % 100, amount % 100)
end

local function craftCost(route)
    local split = route.purchaseSplit
    if split then
        local confidence = split.estimated and L.priceConfidence.estimate or ""
        if split.make == 0 then return L.craftBuyFinished:format(split.buy, craftCopper(split.copper), confidence) end
        return L.craftSplitOrder:format(split.buy, split.make, craftCopper(split.total), confidence)
    end
    if route.purchaseCopper and route.purchaseCopper > 0 then
        return L.routeCost:format(craftCopper(route.purchaseCopper), L.priceConfidence[route.priceConfidence] or "")
    end
    if route.purchaseCopper == 0 then return L.craftUsesStock end
    return L.craftCostUnknown
end

local function craftRouteLabel(route)
    local actorName = route.actor.name
    return L.craftDialogCrafter:format(actorName, L.craftStatus[route.status] or L.unknownStock)
end

local function craftRecipeLabel(recipe)
    if not recipe then return "" end
    local profession = recipe.profession
    if not profession then return recipe.name or "" end
    if recipe.skillRank and recipe.skillMax then return ("%s %d/%d"):format(profession, recipe.skillRank, recipe.skillMax) end
    return profession
end

local function recipeItem(data, itemID, professionID)
    local item = data.byItem[itemID]
    if not item or professionID == nil then return item end
    local recipes = {}
    for _, recipe in ipairs(item.recipes) do
        if recipe.professionId == professionID then recipes[#recipes + 1] = recipe end
    end
    return {itemID = item.itemID, name = item.name, recipes = recipes}
end

local function craftTooltipPreview(record)
    if not FC.NetworkCraftTooltip then return end
    local data = FC.Network.Snapshot()
    local item = recipeItem(data, record.item.itemID, record.professionID)
    local route = item and FC.NetworkCrafting.Preview(data, item, 1, record.crafterKey)
    if route then return {data = data, item = item, route = route} end
end

local function addCraftTooltip(itemTooltip, preview, comparison)
    local tooltip, crafting = FC.NetworkCraftTooltip, FC.NetworkCrafting
    local data, item, route = preview.data, preview.item, preview.route
    local projection = crafting.Project and crafting.Project(data, item, route, comparison)
    tooltip.AddLines(itemTooltip, data, item, route, projection, craftRouteLabel(route))
end

local function compareCraftTile(record, fresh)
    local data = FC.Network.Snapshot()
    local item = data.byItem[record.item.itemID]
    if item then return FC.NetworkCrafting.ComparePurchase(data, item, 1, record.crafterKey, record.professionID, fresh) end
end

local function addCraftButton(entries, item, recipe, stock, crafterKey, professionID, cooldowns, cooldownCandidates)
    local entry = {key = "craft:" .. item.itemID, item = item, craft = true,
        crafterKey = crafterKey, professionID = professionID, tooltip = L.craftTileHint,
        fallbackIcon = recipe.icon, craftOutputLink = recipe.outputLink, addCraftTooltip = addCraftTooltip,
        craftTooltipPreview = craftTooltipPreview,
        cooldowns = cooldowns, cooldownCandidates = cooldownCandidates, cooldownRecipe = cooldownCandidates and recipe,
        getCraftComparison = FC.NetworkCrafting.ComparePurchase and compareCraftTile}
    if stock then
        stock.pairedCraft = entry
    else
        entries[#entries + 1] = entry
    end
end

local function firstCraft(data, item, mode, crafterKey, professionID, at, candidates)
    if mode == "items" or #item.recipes == 0 then return end
    local first, cooldowns
    local view = FC.NetworkCooldownView
    local matches = FC.NetworkRecipes and FC.NetworkRecipes.SameRecipe
    candidates = candidates or FC.NetworkCrafting.Candidates(data, item, crafterKey)
    for _, recipe in ipairs(candidates) do
        if professionID == nil or recipe.professionId == professionID then
            first = first or recipe
            if not view then return first end
            if matches and matches(first, recipe) or not matches and (first == recipe
                or first.recipeId ~= nil and first.recipeId == recipe.recipeId and first.professionId == recipe.professionId) then
                local row = view.Entry(data, recipe, at)
                if row then cooldowns = cooldowns or {}; cooldowns[#cooldowns + 1] = row end
            end
        end
    end
    return first, cooldowns, cooldowns and candidates
end

local WINDOW_MARGIN = 6

local function craftQuantity(dialog)
    local units = tonumber(dialog.quantity:GetText())
    local limit = FC.NetworkCrafting.MaxQuantity or 10000
    return units and units >= 1 and units <= limit and units % 1 == 0 and units or nil
end

local function updateDialogCooldown(dialog, at)
    local route = dialog.routes[dialog.index]
    local view = FC.NetworkCooldownView
    local text = view and route and (not route.purchaseSplit or route.purchaseSplit.make > 0) and view.Text(route.recipe, at) or ""
    if dialog.cooldown:GetText() ~= text then dialog.cooldown:SetText(text) end
    dialog.cooldown:SetShown(text ~= "")
end

local function paintCraftDialog(dialog)
    local route = dialog.routes[dialog.index]
    local recipe = route and route.recipe
    local crafting = FC.NetworkCrafting
    dialog.crafter:SetText(route and craftRouteLabel(route) or L.errors["source-recipe-unavailable"])
    local label = craftRecipeLabel(recipe)
    if route and crafting.GetCharacterPriority then
        local priority = route.priority or crafting.GetCharacterPriority(route.actor.key) or 0
        label = (label ~= "" and label .. " · " or "") .. L.craftPriorityValue:format(priority)
    end
    dialog.recipe:SetText(label)
    dialog.cost:SetText(route and craftCost(route) or "")
    local scope = recipe and recipe.professionId ~= nil and crafting.GetPriority and crafting.SetPriority
    local actorKey = scope and route.actor.key or nil
    local professionID = actorKey and recipe.professionId or nil
    local hasProfessionPriority = paintPriority(dialog.professionPriority, actorKey, professionID)
    local hasRecipePriority = paintPriority(dialog.recipePriority, actorKey, professionID, actorKey and recipe.recipeId)
    dialog.recipePriority.outputProfile = recipe and recipe.outputProfile
    dialog.recipePriority.outputRecorded = recipe and recipe.current == false
    dialog.recipePriority.outputObservation = recipe and recipe.outputObservation
    updateDialogCooldown(dialog, clock())
    dialog.variableYield = recipe and recipe.completeness == "complete" and not recipe.stale and not recipe.nativePreview
        and crafting.HasVariableYield and crafting.HasVariableYield(route) or false
    local showQuantity = dialog.castsMode or dialog.variableYield
        and crafting.CanRequestCasts and crafting.CanRequestCasts(recipe)
    local showPolicy = dialog.variableYield or dialog.bonusPolicy ~= nil
    dialog.quantityMode:SetShown(not not showQuantity)
    dialog.quantityMode:SetText(dialog.castsMode and L.craftUnitCasts or L.craftUnitItems)
    dialog.bonusMode:SetShown(showPolicy)
    dialog.bonusMode:SetText(dialog.bonusPolicy == "minimum" and FC.L.orderKeepMinimum or FC.L.orderUseBonus)
    local cooldownSpace = dialog.cooldown:IsShown() and 17 or 0
    dialog.professionPriority:SetPoint("TOPLEFT", 16, -99 - cooldownSpace)
    dialog.recipePriority:SetPoint("TOPRIGHT", -16, -99 - cooldownSpace)
    dialog:SetHeight(((hasProfessionPriority or hasRecipePriority) and 179 or 151) + cooldownSpace
        + ((showQuantity or showPolicy) and 27 or 0))
    local view = FC.NetworkCooldownView
    if view then
        if cooldownSpace > 0 then view.Watch(dialog, updateDialogCooldown) else view.Unwatch(dialog) end
    end
    dialog.previous:SetEnabled(dialog.index > 1)
    dialog.next:SetEnabled(dialog.index < #dialog.routes)
    local split = route and route.purchaseSplit
    dialog.queue:SetText(split and (split.make == 0 and L.queuePurchase or L.queueSplitOrder) or L.queueCraft)
    dialog.queue:SetEnabled(route ~= nil and route.orderable == true and craftQuantity(dialog) ~= nil)
end

local function calculateCraftDialog(dialog, quantity, selected, checkpoint)
    local data = FC.Network.Snapshot()
    local item = recipeItem(data, dialog.itemID, dialog.professionID)
    if item then
        local _, routes, index = FC.NetworkCrafting.Preview(data, item, quantity, dialog.crafterKey, nil,
            {selected = selected, checkpoint = checkpoint, orderPricing = not dialog.mailboxRequest,
                requestedCasts = dialog.castsMode and quantity or nil})
        return routes, index
    end
end

local submitCraft
local function refreshCraftDialog(dialog, preserve, delay, submit)
    dialog.previewTask = nil
    if dialog.purchaseScan then
        dialog.purchaseScan = nil
        dialog.status:SetText("")
    end
    if not dialog.itemID or not dialog:IsShown() then return end
    local quantity = craftQuantity(dialog)
    if not quantity then
        dialog.previewQuantity = nil
        paintCraftDialog(dialog)
        return
    end
    local previous = preserve and dialog.routes[dialog.index]
    local selected = previous and previous.recipe
    local castsMode = dialog.castsMode
    local function finish(routes, index)
        dialog.routes, dialog.index = routes or {}, index or 1
        dialog.previewQuantity, dialog.previewCasts = quantity, castsMode
        paintCraftDialog(dialog)
    end
    local after = C_Timer and C_Timer.After
    if not (after and coroutine) then
        finish(calculateCraftDialog(dialog, quantity, selected))
        if submit then submitCraft(dialog) end
        return
    end

    local profile = debugprofilestop
    local deadline, operations
    -- Route evaluation pauses at Lua checkpoints and resumes on a later frame.
    local function checkpoint()
        operations = operations + 1
        if profile and profile() >= deadline or not profile and operations >= 24 then coroutine.yield() end
    end
    local task = {quantity = quantity, castsMode = castsMode, submit = submit}
    local worker = coroutine.create(function() return calculateCraftDialog(dialog, quantity, selected, checkpoint) end)
    dialog.previewTask = task
    local function advance()
        if dialog.previewTask ~= task then return end
        operations, deadline = 0, profile and profile() + 2
        local ok, routes, index = coroutine.resume(worker)
        if dialog.previewTask ~= task then return end
        if ok and coroutine.status(worker) ~= "dead" then
            after(0, advance)
            return
        end
        dialog.previewTask = nil
        if ok then
            finish(routes, index)
            if task.submit then submitCraft(dialog) end
        else
            finish()
            dialog.previewQuantity = nil
            dialog.status:SetText(FC.L.previewFailed)
            if geterrorhandler then geterrorhandler()(routes) end
        end
    end
    if delay then after(delay, advance) else advance() end
end

local function scanCraftOrder(dialog, route)
    local logistics = FC.Logistics
    if dialog.purchaseScanned or not logistics or not logistics.ScanFinishedPurchasePrice then return false end
    if dialog.purchaseScan then return true end
    local scan = {}
    dialog.purchaseScan = scan
    local started = logistics.ScanFinishedPurchasePrice(dialog.itemID, route.recipe.outputLink, function()
        if dialog.purchaseScan ~= scan then return end
        dialog.purchaseScan, dialog.purchaseScanned = nil, true
        dialog.status:SetText("")
        refreshCraftDialog(dialog, true, nil, true)
    end)
    if dialog.purchaseScan == scan then
        if started then dialog.status:SetText(FC.L.auctionCheckingPrices)
        else dialog.purchaseScan = nil end
    end
    return started
end

submitCraft = function(dialog)
    local count = craftQuantity(dialog)
    if not count or not dialog:IsShown() or not (dialog.mailboxRequest or craftingVisible())
        or InCombatLockdown and InCombatLockdown() then return end
    if dialog.previewTask and dialog.previewTask.quantity == count
        and dialog.previewTask.castsMode == dialog.castsMode then
        dialog.previewTask.submit = true
        return
    end
    if count ~= dialog.previewQuantity or dialog.previewCasts ~= dialog.castsMode then
        refreshCraftDialog(dialog, dialog.chosen, nil, true)
        return
    end
    local route = dialog.routes[dialog.index]
    if not route or route.orderable ~= true then return end
    if dialog.mailboxRequest and (not FC.NetworkOrders.SupportsMailboxCraftRequests
        or route.actor.key ~= dialog.crafterKey) then
        dialog.status:SetText(L.errors["source-queue-unavailable"])
        return
    end
    local crafting = FC.NetworkCrafting
    if route.orderPricingRevision and route.orderPricingRevision ~= crafting.GetOrderPricingRevision()
        or route.orderPricingSnapshot and route.orderPricingSnapshot ~= FC.Network.Snapshot() then
        refreshCraftDialog(dialog, true, nil, true)
        return
    end
    if not FC.NetworkCrafting.IsRecipeVisible(route.recipe.professionId, route.recipe.recipeId, route.recipe.characterKey) then
        refreshCraftDialog(dialog, false)
        return
    end
    if not dialog.mailboxRequest and not dialog.castsMode and scanCraftOrder(dialog, route) then return end
    local settings
    local policy = dialog.bonusPolicy or (dialog.variableYield and "adaptive" or nil)
    if dialog.castsMode or policy or dialog.mailboxRequest then
        settings = {requestedCasts = dialog.castsMode and count or nil, bonusPolicy = policy,
            mailboxRequest = dialog.mailboxRequest, delivery = dialog.delivery}
    end
    local order, why = crafting.RequestOutput(dialog.itemID, route, count, settings)
    if order then
        dialog:Hide()
        local split = route.purchaseSplit
        showStockMessage(split and (split.make == 0 and L.finishedPurchaseQueued:format(split.buy)
            or L.splitPurchaseQueued:format(split.buy, split.make)) or dialog.cooldown:IsShown() and L.cooldownOrderQueued
            or order.sourceQueueID and L.queuedCraft or L.craftBagsCraftQueued:format(route.actor.name))
        refreshPendingButton()
    else
        dialog.status:SetText(L.errors[why] or why or L.errors["source-queue-unavailable"])
    end
end

local function makeCraftDialog()
    local dialog = FC.NetworkGrid.Window("FluxLogisticsCraftOrder", "")
    dialog:SetSize(390, 151)
    dialog:SetPoint("CENTER")
    dialog:SetFrameStrata("FULLSCREEN_DIALOG")
    dialog:SetClampedToScreen(true)
    dialog.crafter = caption(dialog, "GameFontNormal", "", "TOP", 0, -39)
    dialog.crafter:SetWidth(312)
    dialog.crafter:SetWordWrap(false)
    dialog.recipe = caption(dialog, "GameFontHighlightSmall", "", "TOP", 0, -59)
    dialog.recipe:SetWidth(346)
    dialog.recipe:SetWordWrap(false)
    local function cycle(step)
        local index = dialog.index + step
        if index < 1 or index > #dialog.routes then return end
        dialog.index, dialog.chosen = index, true
        refreshCraftDialog(dialog, true)
    end
    dialog.previous = button(dialog, "<", 26, function() cycle(-1) end)
    dialog.previous:SetPoint("TOPLEFT", 14, -32)
    dialog.next = button(dialog, ">", 26, function() cycle(1) end)
    dialog.next:SetPoint("TOPRIGHT", -14, -32)
    dialog.cost = caption(dialog, "GameFontHighlightSmall", "", "TOPLEFT", 16, -81)
    dialog.cooldown = caption(dialog, "GameFontHighlightSmall", "", "TOPLEFT", 16, -99)
    dialog.status = caption(dialog, "GameFontHighlightSmall", "", "BOTTOMLEFT", 16, 9)
    local function repaintPriority() refreshCraftDialog(dialog, true) end
    local function priorityMessage(message) dialog.status:SetText(message) end
    dialog.professionPriority = makePriorityControl(dialog, L.craftPriorityProfession, 163, repaintPriority, priorityMessage, true)
    dialog.professionPriority:SetPoint("TOPLEFT", 16, -99)
    dialog.recipePriority = makePriorityControl(dialog, L.craftPriorityRecipe, 143, repaintPriority, priorityMessage, true)
    dialog.recipePriority:SetPoint("TOPRIGHT", -16, -99)
    caption(dialog, "GameFontHighlight", L.quantity, "BOTTOMLEFT", 16, 35)
    local quantity = CreateFrame("EditBox", nil, dialog, "InputBoxTemplate")
    quantity:SetAutoFocus(false)
    quantity:SetSize(80, 22)
    quantity:SetPoint("BOTTOMLEFT", 48, 29)
    quantity:SetNumeric(true)
    quantity:SetMaxLetters(#tostring(FC.NetworkCrafting.MaxQuantity or 10000))
    dialog.quantity = quantity
    dialog.quantityMode = button(dialog, L.craftUnitItems, 110, function()
        dialog.castsMode = not dialog.castsMode
        refreshCraftDialog(dialog, true)
    end)
    dialog.quantityMode:SetPoint("BOTTOMLEFT", 14, 54)
    dialog.bonusMode = button(dialog, FC.L.orderUseBonus, 199, function()
        dialog.bonusPolicy = dialog.bonusPolicy == "minimum" and "adaptive" or "minimum"
        paintCraftDialog(dialog)
    end)
    dialog.bonusMode:SetPoint("BOTTOMRIGHT", -14, 54)
    dialog.queue = button(dialog, L.queueCraft, 120, function() submitCraft(dialog) end)
    dialog.queue:SetPoint("BOTTOMRIGHT", -14, 29)
    dialog.queue:SetScript("OnEnter", function(self)
        local route = dialog.routes[dialog.index]
        if not (route and GameTooltip) then return end
        local cooling = dialog.cooldown:IsShown()
        if not cooling and not route.recipe.nativePreview then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        local help = dialog.castsMode and L.cooldownExactCastsHelp or L.cooldownRouteHelp
        GameTooltip:SetText(cooling and help or L.craftNativePreview, 1, 1, 1, 1, true)
        if cooling and route.recipe.nativePreview then GameTooltip:AddLine(L.craftNativePreview, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    dialog.queue:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    quantity:SetScript("OnEscapePressed", function() dialog:Hide() end)
    quantity:SetScript("OnEnterPressed", function() submitCraft(dialog) end)
    quantity:HookScript("OnTextChanged", function(_, userInput)
        if not userInput then return end
        local count = craftQuantity(dialog)
        if count and dialog.previewTask and dialog.previewTask.quantity == count then return end
        if count and not dialog.previewTask and count == dialog.previewQuantity then return end
        refreshCraftDialog(dialog, dialog.chosen, 0.14)
    end)
    dialog:HookScript("OnHide", function()
        dialog.previewTask, dialog.purchaseScan, dialog.purchaseScanned = nil, nil, nil
        if FC.NetworkCooldownView then FC.NetworkCooldownView.Unwatch(dialog) end
        quantity:ClearFocus()
        dialog.professionPriority.input:ClearFocus()
        dialog.recipePriority.input:ClearFocus()
    end)
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = dialog:GetName() end
    return dialog
end

local function openCraft(record, mailboxRequest, delivery)
    if not FC.NetworkOrders.RequestCraft or mailboxRequest and not FC.NetworkOrders.SupportsMailboxCraftRequests then
        return false
    end
    craftDialog = craftDialog or makeCraftDialog()
    craftDialog.itemID, craftDialog.crafterKey, craftDialog.professionID = record.item.itemID, record.crafterKey, record.professionID
    craftDialog.mailboxRequest, craftDialog.delivery = mailboxRequest, delivery
    craftDialog.chosen, craftDialog.previewQuantity = false, nil
    craftDialog.castsMode, craftDialog.previewCasts, craftDialog.bonusPolicy = false, false, nil
    craftDialog.routes, craftDialog.index = {}, 1
    FC.NetworkGrid.SetWindowTitle(craftDialog, L.craftDialogTitle:format(record.item.name))
    craftDialog.quantity:SetText("1")
    craftDialog.status:SetText("")
    paintCraftDialog(craftDialog)
    if GameTooltip then GameTooltip:Hide() end
    craftDialog:Show()
    refreshCraftDialog(craftDialog)
    return true
end

local function addMailboxCraftGroups(groups, data, item, crafterKey, now)
    local crafting = FC.NetworkCrafting
    local candidates, binding, activeKey = (crafting.MailboxCandidates or crafting.Candidates)(data, item, crafterKey)
    if #candidates == 0 then return end
    local byCrafter, keys = {}, {}
    for _, recipe in ipairs(candidates) do
        local key = recipe.characterKey
        local detail = byCrafter[key]
        if not detail then
            detail = {recipes = {}, count = 0}
            byCrafter[key], keys[#keys + 1] = detail, key
        end
        detail.recipes[#detail.recipes + 1] = recipe
    end
    for _, stock in ipairs(item.stock) do
        local detail = byCrafter[stock.characterKey]
        if detail and (stock.location == "bags" or stock.location == "bank"
            or stock.location == "mail" and FC.Network.IsObservedMail(stock, now))
            and stock.status ~= "expired" and (not stock.expiresAt or stock.expiresAt > now) then
            detail.count = detail.count + stock.quantity
            detail.quality, detail.icon = detail.quality or stock.quality, detail.icon or stock.icon
            detail.link = detail.link or stock.link
        end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local detail = byCrafter[key]
        local recipe, cooldowns, cooldownCandidates = firstCraft(data, item, "crafts", key, nil, now, detail.recipes)
        local entries = {}
        addCraftButton(entries, item, recipe, nil, key, nil, cooldowns, cooldownCandidates)
        local craft = entries[1]
        local actor = data.byCharacter and data.byCharacter[key]
        groups[#groups + 1] = {key = craft.key .. ":" .. key, craft = craft, sourceKey = key, recipeId = recipe.recipeId, recipe = recipe,
            crafterName = actor and (actor.providerKey or actor.name), count = detail.count, quality = detail.quality,
            boundOutput = binding == false and key ~= activeKey,
            item = {itemID = item.itemID, name = item.name, link = recipe.outputLink or item.link or detail.link,
                texture = detail.icon or recipe.icon}}
    end
end

function UI.GetMailboxCraftGroups(data, crafterKey)
    local groups = {}
    if not FC.NetworkCrafting then return groups end
    local now = clock()
    local items = crafterKey and FC.Network.Search(data, "", crafterKey, true) or data.items
    for _, item in ipairs(items) do
        if #item.recipes > 0 then addMailboxCraftGroups(groups, data, item, crafterKey, now) end
    end
    return groups
end

local function mailboxRecraftAvailable(group)
    local crafting, inventory = FC.NetworkCrafting, FC.NetworkInventory
    if not (crafting and crafting.SupportsMailboxRecraft and crafting.SupportsMailboxRecraft()) then return false end
    local active = inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
    return active and group.craft.crafterKey ~= active.key
end

local function mailboxRecraftLabel(group, target)
    local link, location = target.link or group.item.name, target.location
    if location.IsBagAndSlot and location:IsBagAndSlot() and L.mailboxRecraftBagSlot then
        local bag, slot = location:GetBagAndSlot()
        return L.mailboxRecraftBagSlot:format(link, bag, slot)
    elseif location.IsEquipmentSlot and location:IsEquipmentSlot() and L.mailboxRecraftEquippedSlot then
        return L.mailboxRecraftEquippedSlot:format(link, location:GetEquipmentSlot())
    end
    return link
end

local function stageMailboxRecraft(group, tile)
    if not mailboxRecraftAvailable(group) then
        if group.boundOutput then showStockMessage(L.errors["item-not-transferable"]) end
        return false
    end
    local crafting, itemID, crafterKey = FC.NetworkCrafting, group.item.itemID, group.craft.crafterKey
    local function stage(guid)
        local target = crafting.StageMailboxRecraft(FC.Network.Snapshot(), itemID, crafterKey, guid, function()
            showStockMessage(L.mailboxRecraftChanged or L.errors["source-recipe-unavailable"])
        end)
        if not target then
            showStockMessage(L.mailboxRecraftUnavailable or L.errors["source-recipe-unavailable"])
            return false
        end
        if L.mailboxRecraftStaged then showStockMessage(L.mailboxRecraftStaged:format(target)) end
        return true
    end
    local targets = crafting.GetMailboxRecraftTargets(FC.Network.Snapshot(), itemID, crafterKey)
    if #targets == 0 then
        showStockMessage(L.mailboxRecraftUnavailable or L.errors["source-recipe-unavailable"])
        return false
    end
    if not (tile and MenuUtil and MenuUtil.CreateContextMenu) then
        return #targets == 1 and stage(targets[1].guid) or false
    end
    MenuUtil.CreateContextMenu(tile, function(_, root)
        root:CreateTitle(_G.RECRAFT or _G.PROFESSIONS_RECRAFT or "Recraft")
        for _, target in ipairs(targets) do
            local guid = target.guid
            root:CreateButton(mailboxRecraftLabel(group, target), function() stage(guid) end)
        end
    end)
    return true
end

function UI.ClickMailboxCraft(group, mouseButton, tile, delivery)
    if not group or not group.craft or InCombatLockdown and InCombatLockdown() then return false end
    if mouseButton == "RightButton" or mouseButton == "LeftButton" and group.boundOutput then
        return stageMailboxRecraft(group, tile)
    end
    if mouseButton ~= "LeftButton" then return false end
    return openCraft(group.craft, true, delivery == "storage" and delivery or nil)
end

function UI.MailboxCraftTooltip(group, tile)
    GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
    if group.item.link then GameTooltip:SetHyperlink(group.item.link) else GameTooltip:SetText(group.item.name) end
    if group.crafterName then GameTooltip:AddLine(group.crafterName) end
    if not group.boundOutput then GameTooltip:AddLine(L.craftTileHint, 0.8, 0.8, 0.8, true) end
    local hint
    if mailboxRecraftAvailable(group) then
        local targets = FC.NetworkCrafting.GetMailboxRecraftTargets(FC.Network.Snapshot(), group.item.itemID,
            group.craft.crafterKey)
        if #targets > 0 then hint = L.mailboxRecraftHint
        elseif group.boundOutput then hint = L.mailboxRecraftUnavailable end
    end
    hint = hint or group.boundOutput and L.errors["item-not-transferable"]
    if hint then GameTooltip:AddLine(hint, 0.8, 0.8, 0.8, true) end
    GameTooltip:Show()
end

function UI.HasCharacterMail(actorKey)
    return actorKey and FC.Network.HasObservedMail(FC.Network.Snapshot(), actorKey, clock())
end

local function inventoryAnchor(inventory)
    return inventory.GetStandaloneWindow and inventory.GetStandaloneWindow() or _G.FluxUIAccountInventoryWindow or UIParent
end

function UI.OpenAccountStock(_, itemFilter, source)
    local inventory = Flux and Flux.AccountInventory
    if not inventory then return end
    local opened
    if itemFilter or source then
        opened = inventory.Open and inventory.Open({query = itemFilter or "", source = source, all = true})
    elseif inventory.OpenAll then
        opened = inventory.OpenAll()
    elseif inventory.Open then
        opened = inventory.Open({query = ""})
    end
    if opened then return inventoryAnchor(inventory) end
end

function UI.OpenAllCharacterStock(actorKey, _, location, query)
    local inventory = Flux and Flux.AccountInventory
    if not inventory or not actorKey then return false end
    local actor = FC.Network.Snapshot().byCharacter[actorKey]
    if not actor or not actor.providerKey and not actor.currentlyActive then return false end
    local source = personalSource[location] and location or location == "bags" and "bags" or nil
    if inventory.OpenCharacter then return inventory.OpenCharacter(actor.providerKey, source, query) end
    if inventory.Open then
        return inventory.Open({character = actor.providerKey, current = actor.currentlyActive, source = source, query = query or ""})
    end
    return false
end

function UI.Open(mode)
    if mode == "characters" or mode == "items" or not mode then return UI.OpenAccountStock() end
end

function UI.OpenCharacter(actorKey, _, anchor, location, itemFilter)
    if actorKey then return UI.OpenAllCharacterStock(actorKey, anchor, location, itemFilter) end
    return UI.OpenAccountStock(anchor, itemFilter)
end

function UI.Refresh()
    local inventory = Flux and Flux.AccountInventory
    if inventory and inventory.RefreshStockDetails then inventory.RefreshStockDetails() end
end

function UI.OpenItem(itemID, link, itemDataRetried)
    local pane = UI.OpenAccountStock(nil, tostring(itemID))
    if not link then return pane ~= nil end
    local anchor = pane or UIParent
    local actor = FC.NetworkInventory.GetCurrentActor()
    local network = FC.Network
    if actor and requirementLimit(link, itemID) > 0 then
        local operation = "linked/" .. tostring(link.jobID) .. "/" .. tostring(link.requirementID)
        local key = stockLoadKey(itemID, actor.key, nil, nil, operation)
        if pendingStockLoads[key] then return true end
        for _, source in ipairs(network.TransferSources(network.Snapshot(), itemID, actor.key, clock())) do
            if UI.OpenStockRequest(itemID, source.characterKey, source.location, anchor, nil, link, itemDataRetried, true) then
                return true
            end
        end
        if not itemDataRetried then
            local requestLink = {jobID = link.jobID, requirementID = link.requirementID, quantity = link.quantity}
            if deferStockRequest(itemID, key, actor.key, function()
                UI.OpenItem(itemID, requestLink, true)
            end) then return true end
        end
        return stockRequestResult(nil, "request-stock-unavailable")
    end
    return stockRequestResult(nil, itemDataRetried and "linked-request-changed" or "source-unavailable")
end

function UI.OpenQueueSupply(entry, existingOnly)
    local inventory, network, queue = FC.NetworkInventory, FC.Network, FC.Queue
    if not entry or not (inventory and network and network.TransferSources and queue) then return false end
    local actor = inventory.GetCurrentActor()
    if not actor or not actor.scopeVerified then return false end
    local function matchesRequirement(order)
        return order.requesterKey == actor.key and order.linkedJobID == entry.job.id
            and order.linkedRequirementID == entry.id
    end
    for _, order in ipairs(FC.NetworkOrders.GetOpen(nil, matchesRequirement)) do
        if matchesRequirement(order) then
            UI.OpenItem(entry.itemID)
            stockRequestResult(order)
            return true
        end
    end
    if existingOnly then return false end
    local uncovered = queue.AcquisitionRemaining(entry.job, entry.requirement) - (entry.requirement.auctionAwaiting or 0)
    local link = {jobID = entry.job.id, requirementID = entry.id}
    if uncovered <= 0 or not UI.ValidateRequestLink(link, entry.itemID, uncovered) then return false end
    link.quantity = uncovered
    return UI.OpenItem(entry.itemID, link)
end

function UI.IsShown()
    local inventory = Flux and Flux.AccountInventory
    return inventory and inventory.GetStandaloneWindow and inventory.GetStandaloneWindow() ~= nil
end

function UI.GetCharacterAction()
    local followup = FC.NetworkFollowup
    if followup and followup.GetAction then return followup.GetAction() end
end

function UI.GetCharacterActions()
    local followup = FC.NetworkFollowup
    if followup and followup.GetActions then return followup.GetActions() end
    local action = UI.GetCharacterAction()
    return action and {action} or {}
end

function UI.OpenCharacterAction(selection)
    local followup = FC.NetworkFollowup
    if not (followup and followup.Click) then return false end
    local ok, reason = followup.Click(selection)
    local phase = selection and selection.phase
    if ok and not reason and phase == "prepare-mail" and followup.AutoStageAtMailbox then
        followup.AutoStageAtMailbox()
    end
    local waitingForSend = phase == "send-mail" and reason == "mail-send-waiting"
    if reason and not waitingForSend then
        showStockMessage(L.errors[reason] or reason, true)
    end
    UI.Refresh()
    refreshPendingButton()
    return ok or waitingForSend
end

if SlashCmdList then
    _G.SLASH_FLUXLOGISTICSNETWORK1 = "/fluxnetwork"
    SlashCmdList.FLUXLOGISTICSNETWORK = function(message)
        if message and message:lower():match("^%s*characters%s*$") then UI.Open("characters")
        elseif message and message:lower():match("^%s*bank%s*$") then
            local actor = FC.NetworkInventory.GetCurrentActor()
            if actor then UI.OpenAllCharacterStock(actor.key, nil, "bank") end
        else UI.OpenAccountStock() end
    end
end

local observedNativeBags = {}

local function isCarriedNativeBag(bag)
    local bagID = bag:GetID()
    local lastCarriedBag = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or _G.NUM_TOTAL_BAG_FRAMES
        or ((_G.NUM_BAG_SLOTS or _G.NUM_BAG_FRAMES or 4) + (_G.NUM_REAGENTBAG_SLOTS or 0))
    return type(bagID) == "number" and bagID >= 0 and bagID <= lastCarriedBag and bagID ~= _G.KEYRING_CONTAINER
end

local function bagHeaderButton(bag, label, texture, click)
    local control = button(bag, "", 16, click)
    control:SetHeight(16)
    control.tooltipText = label
    local icon = control:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(texture)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetPoint("TOPLEFT", 2, -2)
    icon:SetPoint("BOTTOMRIGHT", -2, 2)
    control:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.tooltipText)
        GameTooltip:Show()
    end)
    local function hideTooltip(self)
        if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end
    control:SetScript("OnLeave", hideTooltip)
    control:SetScript("OnHide", hideTooltip)
    return control
end

local function fitBagTitle(bag, before)
    if InCombatLockdown and InCombatLockdown() then return end
    local state = observedNativeBags[bag]
    local saved = state.title
    if not before then
        if saved then
            saved.region:ClearAllPoints()
            for _, point in ipairs(saved.points) do
                saved.region:SetPoint(point[1], point[2], point[3], point[4], point[5])
            end
            state.title = nil
        end
        return
    end
    local container, name = bag.TitleContainer, bag:GetName()
    local title = container and container.TitleText or bag.TitleText or (name and _G[name .. "Name"])
    if not title or not title.GetNumPoints or saved and saved.before == before then return end
    if not saved then
        local points = {}
        for index = 1, title:GetNumPoints() do points[index] = {title:GetPoint(index)} end
        saved = {region = title, points = points}
        state.title = saved
    end
    saved.before = before
    title:ClearAllPoints()
    if container then
        title:SetPoint("LEFT", container, "LEFT")
    else
        title:SetPoint("LEFT", bag, "TOPLEFT", 47, -16)
    end
    title:SetPoint("RIGHT", before, "LEFT", -3, 0)
end

local function attachNativeBags()
    local inventory = Flux and Flux.AccountInventory
    local unified = inventory and (inventory.OpenAll or inventory.Open)
    local useNative = unified and not baganatorLoaded()
    local visibleBag, priority
    local candidates = {}
    local function openFromBag(bag, combined, location)
        if baganatorLoaded() or not (combined or isCarriedNativeBag(bag)) then return end
        local actor = FC.NetworkInventory.GetCurrentActor()
        if not actor then return end
        if location ~= "mail" or UI.HasCharacterMail(actor.key) then UI.OpenCharacter(actor.key, nil, bag, location) end
    end
    local function attach(bag, combined, rank)
        if not bag then return end
        candidates[#candidates + 1] = bag
        if useNative and not observedNativeBags[bag] then
            -- Blizzard reuses numbered frames for different bag IDs.
            observedNativeBags[bag] = {}
            bag:HookScript("OnShow", attachNativeBags)
            bag:HookScript("OnHide", attachNativeBags)
            bag:HookScript("OnSizeChanged", attachNativeBags)
        end
        if useNative and (combined or isCarriedNativeBag(bag)) then
            rank = rank or (bag:GetID() == 0 and 3 or 4)
            -- The short one-slot containers have no room between their portrait and close button.
            if bag:IsVisible() and bag:GetWidth() >= 144 and (not priority or rank < priority) then
                visibleBag, priority = bag, rank
            end
            if not bag.fluxLogisticsCharacters then
                local link = bagHeaderButton(bag, L.characters, "Interface\\Icons\\INV_Misc_GroupNeedMore", function()
                    if not bag.fluxLogisticsCharacters:IsVisible() or InCombatLockdown and InCombatLockdown() then return end
                    UI.OpenAccountStock()
                end)
                local name = bag:GetName()
                local close = bag.CloseButton or (name and _G[name .. "CloseButton"])
                if close then link:SetPoint("RIGHT", close, "LEFT", -2, 0)
                else link:SetPoint("TOPRIGHT", bag, "TOPRIGHT", -24, -5) end
                bag.fluxLogisticsCharacters = link
                local bank = bagHeaderButton(bag, L.locations.bank, "Interface\\Icons\\INV_Misc_Coin_01", function()
                    if bag.fluxLogisticsBank:IsVisible() then openFromBag(bag, combined, "bank") end
                end)
                bank:SetPoint("RIGHT", link, "LEFT", -2, 0)
                bag.fluxLogisticsBank = bank
                local mail = bagHeaderButton(bag, L.locations.mail, "Interface\\Icons\\INV_Letter_15", function()
                    if bag.fluxLogisticsMail:IsVisible() then openFromBag(bag, combined, "mail") end
                end)
                mail:SetPoint("RIGHT", bank, "LEFT", -2, 0)
                bag.fluxLogisticsMail = mail
                local title = bag.TitleContainer
                local titleLevel = title and title.GetFrameLevel and title:GetFrameLevel() or 0
                local level = math.max(bag:GetFrameLevel(), titleLevel, close and close:GetFrameLevel() or 0) + 1
                link:SetFrameLevel(level)
                bank:SetFrameLevel(level)
                mail:SetFrameLevel(level)
            end
        end
    end
    attach(_G.FluxCombinedBags, true, 1)
    attach(_G.ContainerFrameCombinedBags, true, 2)
    for index = 1, _G.NUM_CONTAINER_FRAMES or 13 do
        attach(_G["ContainerFrame" .. index], false)
    end
    local actor = visibleBag and FC.NetworkInventory.GetCurrentActor()
    local hasMail = actor and UI.HasCharacterMail(actor.key) or false
    for _, bag in ipairs(candidates) do
        if bag.fluxLogisticsCharacters then
            local show = bag == visibleBag
            bag.fluxLogisticsCharacters.tooltipText = unified and L.accountInventory or L.characters
            bag.fluxLogisticsCharacters:SetShown(show)
            if inventory and inventory.SetNativeBagHeaderLauncher then
                inventory.SetNativeBagHeaderLauncher(bag, show and unified ~= nil)
            end
            bag.fluxLogisticsBank:SetShown(show)
            bag.fluxLogisticsMail:SetShown(show and hasMail)
            fitBagTitle(bag, show and (hasMail and bag.fluxLogisticsMail or bag.fluxLogisticsBank))
        end
    end
end

local function attachBaganator()
    attachNativeBags()
    if not baganatorLoaded() then return end
    if FC.NetworkBaganator then FC.NetworkBaganator.Attach() end
end

local function registerRetailFollowup()
    if not FC.disabled then return end
    local auction = FC.enchantingTarget == "retail" and _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    if followup and followup.RegisterLogisticsCraft then
        followup.RegisterLogisticsCraft({
            GetReady = function() end, Process = function() return false end,
            GetNetworkIncoming = FC.NetworkFollowup and FC.NetworkFollowup.GetIncoming,
            GetCharacter = UI.GetCharacterAction, OpenCharacter = UI.OpenCharacterAction,
            GetCharacterActions = UI.GetCharacterActions,
        })
    end
end

local refreshPending, refreshMailControls

function UI.RefreshCraftPrices()
    UI.Refresh()
end

local function deferRefresh()
    local picker = FC.NetworkQuantity
    if refreshPending or not (refreshMailControls
        or picker and picker.IsShown()) then return end
    local function update()
        refreshPending = nil
        if refreshMailControls then
            refreshMailControls = nil
            if baganatorLoaded() then
                local bridge = FC.NetworkBaganator
                if bridge and bridge.RefreshMail then bridge.RefreshMail() end
            else attachNativeBags() end
        end
        if picker and picker.IsShown() then picker.Refresh() end
    end
    if C_Timer and C_Timer.After then
        refreshPending = true
        C_Timer.After(0.12, update)
    else update() end
end

function UI.RefreshCraftPreferences()
    if craftDialog and craftDialog:IsShown() then
        local route = craftDialog.routes[craftDialog.index]
        if not (craftDialog.mailboxRequest or craftingVisible()) or route and not FC.NetworkCrafting.IsRecipeVisible(
            route.recipe.professionId, route.recipe.recipeId, route.recipe.characterKey) then
            craftDialog:Hide()
        end
    end
    deferRefresh()
end

local events = CreateFrame("Frame")
if FC.NetworkRestock then FC.NetworkRestock.OnChanged = deferRefresh end
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
for _, event in ipairs({"DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "BAG_UPDATE_DELAYED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE",
    "MAIL_SEND_INFO_UPDATE", "MAIL_SEND_SUCCESS", "MAIL_SUCCESS", "MAIL_FAILED",
    "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
    "PLAYER_REGEN_ENABLED", "ITEM_LOCK_CHANGED", "CURSOR_UPDATE", "MERCHANT_CLOSED", "AUCTION_HOUSE_CLOSED", "TRADE_CLOSED"}) do
    pcall(events.RegisterEvent, events, event)
end
local mailRefreshQueued, mailRefreshRunning, mailRefreshAgain, observeMailbox
local function mailAutomationOpen()
    local mail = _G.MailFrame
    local visible = mail and (mail.IsVisible or mail.IsShown)
    return visible and visible(mail) and FC.NetworkFollowup ~= nil
end

local function deferMailFollowup(observe)
    if observe then observeMailbox = true end
    if mailRefreshQueued then
        if mailRefreshRunning then mailRefreshAgain = true end
        return
    end
    local function update()
        mailRefreshRunning = true
        local followup, inspect = FC.NetworkFollowup, observeMailbox
        observeMailbox = nil
        local atMailbox = followup and mailAutomationOpen()
        if atMailbox then
            if followup.AutoCollectAtMailbox(nil, inspect) then
                observeMailbox = observeMailbox or inspect
            else
                if inspect then followup.ReconcileMailbox() end
                followup.AutoStageAtMailbox()
            end
        elseif followup and followup.AutoPrepareInBags then
            followup.AutoPrepareInBags()
        end
        mailRefreshQueued, mailRefreshRunning = nil, nil
        refreshPendingButton(FC.enchantingTarget == "retail", not atMailbox)
        if mailRefreshAgain then
            mailRefreshAgain = nil
            deferMailFollowup()
        end
    end
    mailRefreshQueued = true
    if C_Timer and C_Timer.After then
        C_Timer.After(0, update)
    else update() end
end

events:SetScript("OnEvent", function(_, event, arg)
    if event == "ITEM_LOCK_CHANGED" or event == "CURSOR_UPDATE" then
        local followup = FC.NetworkFollowup
        if followup and followup.HasPendingMailPreparation and followup.HasPendingMailPreparation() then
            deferMailFollowup()
        end
        return
    end
    local interaction = (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
        or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE") and Enum and Enum.PlayerInteractionType
    local playerMail = interaction and interaction.MailInfo ~= nil and arg == interaction.MailInfo
    if event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE"
        or playerMail and event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        deferMailFollowup(true)
    elseif event == "MAIL_CLOSED" or playerMail and event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local followup = FC.NetworkFollowup
        if followup then
            followup.AutoCollectAtMailbox(true)
            followup.AutoStageAtMailbox(true)
        end
        deferMailFollowup()
    elseif event == "MAIL_SEND_SUCCESS" then
        deferMailFollowup()
    elseif event == "BANKFRAME_OPENED" or event == "BANKFRAME_CLOSED" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE"
        or event == "MERCHANT_CLOSED" or event == "AUCTION_HOUSE_CLOSED" or event == "TRADE_CLOSED" then
        deferMailFollowup()
    elseif event == "GET_ITEM_INFO_RECEIVED" and FC.NetworkFollowup and FC.NetworkFollowup.IsWaitingForMaterial
        and FC.NetworkFollowup.IsWaitingForMaterial(arg) then
        deferMailFollowup()
    elseif event == "BAG_UPDATE_DELAYED" or event == "PLAYER_REGEN_ENABLED"
        or (event == "MAIL_SEND_INFO_UPDATE" or event == "MAIL_SUCCESS" or event == "MAIL_FAILED") and mailAutomationOpen() then
        deferMailFollowup()
    end
    if event == "PLAYER_LOGIN" then
        registerRetailFollowup()
        deferMailFollowup()
        local market = FC.enchantingTarget == "retail" and (FC.MarketAdapter or FC.AuctionatorAdapter)
        if market and market.Start then market.Start(UI.RefreshCraftPrices) end
    end
    if event == "PLAYER_LOGIN" or event == "ADDON_LOADED"
        and (arg == "Baganator" or arg == "Blizzard_ContainerUI" or arg == "Blizzard_UIPanels_Game" or arg == "_FluxUI") then
        if C_Timer and C_Timer.After then C_Timer.After(0, attachBaganator) else attachBaganator() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if FC.Network.InvalidateItem(arg) then deferRefresh() end
    elseif event ~= "ADDON_LOADED" then deferRefresh()
    end
end)

local function inventoryCraftKey(itemID, source)
    return itemID .. "\031" .. source
end

local function inventoryCraftQueue()
    local queue = FC.Queue
    local active = FC.NetworkInventory.GetCurrentActor()
    local entries, linked = {}, {}
    local function add(row)
        if not (row.itemID and row.ownerKey and row.recipeId and row.quantity and row.quantity > 0) then return end
        local key = inventoryCraftKey(row.itemID, row.ownerKey)
        local list = entries[key] or {}
        list[#list + 1] = row
        entries[key] = list
    end
    if active and queue and queue.GetOpenJobs and queue.VisibleOutstandingOutput then
        for _, job in ipairs(queue.GetOpenJobs()) do
            if not (queue.IsClearing and queue.IsClearing(job)) then
                local id = job.goal and job.goal.networkOrderID
                if id then linked[id] = true end
                add({job = job, orderID = id, itemID = job.rootItemID, ownerKey = active.key,
                    recipeId = job.rootRecipeId, quantity = queue.VisibleOutstandingOutput(job)})
            end
        end
    end
    for _, row in ipairs(queue and queue.GetAccountCraftQueue and queue.GetAccountCraftQueue() or {}) do
        if not linked[row.orderID] then add(row) end
    end
    return entries
end

local function inventoryCraftEntry(entries, group)
    local matches = FC.NetworkRecipes and FC.NetworkRecipes.MatchesRecipe
    local quantity, selected = 0
    for _, row in ipairs(entries[inventoryCraftKey(group.item.itemID, group.sourceKey)] or {}) do
        if row.recipeId == group.recipeId or matches and group.recipe and matches(group.recipe, row.recipeId) then
            quantity, selected = quantity + row.quantity, row
        end
    end
    return quantity, selected
end

local function adjustInventoryCraft(group, delta)
    if not group or group.boundOutput or InCombatLockdown and InCombatLockdown() then return false end
    local orders, queue = FC.NetworkOrders, FC.Queue
    local active = FC.NetworkInventory.GetCurrentActor()
    if not (active and orders and queue) then return false end
    local _, row = inventoryCraftEntry(inventoryCraftQueue(), group)
    local job = row and row.job
    local order = row and row.orderID and orders.Get(row.orderID)
    if not order and row and row.orderID then return false end
    if order and order.requesterKey ~= active.key then return false, L.errors["invalid-transition"] end
    local goal = job and job.goal
    if job then
        if not goal or goal.demandId or goal.auctionRestock or goal.intent ~= "additional"
            or not queue.CanReplace(job) or (queue.GetRootObservedOutput and queue.GetRootObservedOutput(job)) then
            return false, L.errors["source-queue-busy"]
        end
        for _, task in ipairs(job.tasks or {}) do
            if (task.completedExecutions or 0) > 0 or task.inFlight then return false, L.errors["source-queue-busy"] end
        end
    end
    if row then
        local quantity = row.quantity + delta
        if order then
            if delta < 0 and quantity == 0 then
                return queue.CancelAccountCraft({orderID = order.id, ownerKey = row.ownerKey,
                    jobID = row.jobID, planRevision = row.planRevision, scope = orders.GetScope(active),
                    build = tostring(FC.state and FC.state.build or active.interface)})
            end
            if orders.ResizeInventoryCraft then
                local revised, reason = orders.ResizeInventoryCraft(order.id, row.ownerKey, order.quantity, quantity)
                if revised then return true end
                if delta < 0 then return false, L.errors[reason] or reason end
            end
        elseif job then
            if quantity == 0 then return queue.Cancel(job.id) end
            local logistics = FC.Logistics
            if not (logistics and logistics.Preview and queue.AcceptCurrent) or goal.requestedCasts then
                return false, L.errors["source-queue-busy"]
            end
            local revised, reason = queue.AcceptCurrent(function()
                return logistics.Preview({recipeId = group.recipeId, quantity = quantity, intent = "additional",
                    bonusPolicy = goal.bonusPolicy, destination = goal.destination, choices = goal.choices,
                    outputDisposition = goal.outputDisposition, autoBuyVendor = goal.autoBuyVendor, replaces = job})
            end, job)
            return revised ~= nil, reason
        elseif delta < 0 then
            return queue.CancelAccountCraft and quantity == 0 and queue.CancelAccountCraft(row) or false
        end
    elseif delta < 0 then
        return false
    end
    local data = FC.Network.Snapshot()
    local item = data.byItem[group.item.itemID]
    local crafting = FC.NetworkCrafting
    local route = item and crafting.Preview(data, item, 1, group.sourceKey, group.recipeId)
    if not route or not route.orderable or route.actor.key ~= group.sourceKey or route.recipe.recipeId ~= group.recipeId
        and not (FC.NetworkRecipes and FC.NetworkRecipes.MatchesRecipe
            and FC.NetworkRecipes.MatchesRecipe(route.recipe, group.recipeId)) then
        return false, L.errors["source-recipe-unavailable"]
    end
    local queued, reason = crafting.RequestOutput(group.item.itemID, route, 1,
        {mailboxRequest = group.sourceKey ~= active.key or nil, inventoryIncrement = true,
            bonusPolicy = route.recipe.variableYield and "adaptive" or nil})
    return queued ~= nil, L.errors[reason] or reason
end

if FC.On then
    FC:On("READY", function()
        local mail, orders, followup = Flux and Flux.Mail, FC.NetworkOrders, FC.NetworkFollowup
        if mail and mail.RegisterTrackedDeliveryCollector and followup and followup.AutoCollectAtMailbox
            and orders and orders.HasMailTransport and orders.HasMailTransport() then
            mail.RegisterTrackedDeliveryCollector(function() return followup.AutoCollectAtMailbox(nil, true) end)
        end
        local inventory = Flux and Flux.AccountInventory
        if inventory and inventory.RegisterActions then
            local function resolve(row)
                for _, owner in ipairs(inventory.GetCharacters()) do
                    if owner.id == row.owner then
                        local data = FC.Network.Snapshot()
                        for key, character in pairs(data.byCharacter or {}) do
                            if character.providerKey == owner.key then return key end
                        end
                    end
                end
                local directory = FC.NetworkInventory
                if row.source == "storage" and directory.GetActorByStorageOwner then
                    local actor = directory.GetActorByStorageOwner(row.owner)
                    return actor and actor.key
                end
            end
            -- Mail Storage is a display source. Both inbox sources share
            -- the same pickup workflow and reservations in NetworkOrders.
            local stockSources = {bags = "bags", bank = "bank", mail = "mail", storage = "mail", warband = "warband"}
            local function stockScope(row, pooled, source, resolveOwner, stacks, key)
                local location = stockSources[row.source]
                if pooled and (not source or stockSources[source]) then
                    local filter = stockSources[source]
                    if location and not row.soulbound then return "account", nil, filter end
                    for _, stack in ipairs(stacks or {}) do
                        if stockSources[stack.source] and not stack.soulbound and stockRequestKey(stack) == key then
                            return "account", nil, filter
                        end
                    end
                else
                    local representative = row
                    if not pooled and (not location or row.soulbound) then
                        for _, stack in ipairs(stacks or {}) do
                            local stackLocation = stockSources[stack.source]
                            if stackLocation and stack.owner == row.owner and not stack.soulbound
                                and (not source or stockSources[source] == stackLocation) and stockRequestKey(stack) == key then
                                representative, location = stack, stackLocation
                                break
                            end
                        end
                    end
                    if location == "warband" then
                        local active = FC.NetworkInventory.GetCurrentActor()
                        return active and "character", active and active.key, location, representative
                    elseif location then
                        local owner = resolveOwner(representative)
                        if owner then return "character", owner, location, representative end
                    end
                end
            end
            local craftSnapshot, craftOwner, craftRows
            local function stockHoldReader(craftOnly)
                local inventory, orders, network, queue = FC.NetworkInventory, FC.NetworkOrders, FC.Network, FC.Queue
                local active = inventory and inventory.GetCurrentActor()
                if not (active and orders and network and queue and queue.Reserved) then return end
                local holds, qualified = orders.GetSupplyReservations(nil, craftOnly)
                if not qualified then return end
                local carried
                if craftOnly then
                    if not queue.GetCraftReservations then return end
                    carried = queue.GetCraftReservations()
                else
                    carried = queue.Reserved()
                end
                local actors = {}
                return function(providerKey, location, itemID)
                    if location == "warband" then
                        return holds[network.SupplyStockKey(nil, location, itemID)] or 0
                    end
                    local actor = actors[providerKey]
                    if actor == nil then
                        actor = inventory.GetActorByProviderKey(providerKey)
                        actor = orders.SameWorld(active, actor) and actor or false
                        actors[providerKey] = actor
                    end
                    if not actor then return end
                    local direct = holds[network.SupplyStockKey(actor.key, location, itemID)] or 0
                    if actor.key == active.key and location == "bags" then
                        direct = direct + (carried[tostring(itemID)] or 0)
                    end
                    local shared
                    if location == "bags" or location == "bank" then
                        shared = holds[network.SupplyStockKey(actor.key, "bags-bank", itemID)] or 0
                    end
                    return direct, shared
                end
            end
            inventory.RegisterActions({
                version = 1,
                GetOpenLegacyInvoice = function()
                    local sales = FC.AuctionSales
                    if sales and sales.GetOpenLegacyInvoice then return sales.GetOpenLegacyInvoice() end
                end,
                RecheckLegacyInvoice = function(reviewed)
                    local sales = FC.AuctionSales
                    if sales and sales.RecheckLegacyInvoice then return sales.RecheckLegacyInvoice(reviewed) end
                end,
                GetCharacterProfessions = function(providerKey, guid)
                    local recipes = FC.NetworkRecipes
                    if recipes and recipes.GetCharacterProfessions then return recipes.GetCharacterProfessions(providerKey, guid) end
                end,
                GetStorageProfessionIndex = function()
                    local catalog = FC.Catalog
                    if catalog and catalog.GetStorageProfessionIndex then return catalog.GetStorageProfessionIndex() end
                end,
                RequestStock = function(row, anchor)
                    local key = stockRequestKey(row)
                    if not key then return false end
                    local identity = type(key) == "string" and key or nil
                    local location = stockSources[row.source]
                    local owner = location and location ~= "warband" and resolve(row)
                    if owner then
                        return UI.OpenStockRequest(row.itemID, owner, location, anchor, row.bound, nil, nil, nil, identity)
                    end
                end,
                ClickStock = function(row, button, anchor, pooled, source, stacks, delta, aggregate)
                    local key = stockRequestKey(row)
                    if not key then return false end
                    local identity = type(key) == "string" and key or nil
                    if aggregate and not pooled and not source and button == "RightButton" then
                        if InCombatLockdown and InCombatLockdown() then return false end
                        local orders = FC.NetworkOrders
                        local owner = resolve(row)
                        local actor = FC.NetworkInventory.GetCurrentActor()
                        if actor and owner and orders.ReduceVisibleCharacterStock then
                            for _, location in pairs(stockSources) do
                                pendingStockLoads[stockLoadKey(row.itemID, actor.key, owner, location, "click", identity)] = nil
                            end
                            local result, reason = orders.ReduceVisibleCharacterStock(row.itemID, owner,
                                delta and -delta or math.huge, identity)
                            if result or reason ~= "request-nothing-to-clear" then
                                local _, message = stockRequestResult(result, reason, result and result.quantity == 0)
                                return true, message
                            end
                        end
                    end
                    local scope, owner, location, representative = stockScope(row, pooled, source, resolve, stacks, key)
                    if not scope and pooled and button == "RightButton" and (delta == nil or delta < 0)
                        and (row.source == "transit" or row.source == "incoming")
                        and (not source or source == row.source) then
                        -- These tiles show the pooled total across request locations.
                        return accountStockRequest(row, button, anchor, nil, false, nil, delta, identity)
                    end
                    if scope == "account" then
                        return accountStockRequest(row, button, anchor, nil, false, location, delta, identity)
                    elseif scope == "character" and (button == "RightButton" or not representative.soulbound) then
                        return UI.ClickStockRequest(row.itemID, owner, location, button, representative.bound, nil, delta, identity)
                    end
                    return false
                end,
                GetStockRequestReader = function(pooled, source, aggregate)
                    local orders = FC.NetworkOrders
                    local owners, countsByOwner, characterTotals = {}, {}, {}
                    local account = pooled and orders.GetRequestedAccountStock(stockSources[source], true, true)
                    local showAcrossLocations = pooled and (not source or source == "transit" or source == "incoming")
                    local function resolveOnce(row)
                        if not row.owner then return end
                        if owners[row.owner] == nil then owners[row.owner] = resolve(row) or false end
                        return owners[row.owner]
                    end
                    return function(row, stacks)
                        local key = stockRequestKey(row)
                        if not key then return end
                        if showAcrossLocations then return account and account[key] end
                        if aggregate and not pooled and not source and orders.GetVisibleCharacterStock then
                            local owner = resolveOnce(row)
                            if owner then
                                if characterTotals[owner] == nil then
                                    characterTotals[owner] = orders.GetVisibleCharacterStock(owner, true) or false
                                end
                                local counts = characterTotals[owner]
                                return counts and counts[key]
                            end
                        end
                        local scope, owner, location = stockScope(row, pooled, source, resolveOnce, stacks, key)
                        if scope == "account" then return account and account[key] end
                        if scope ~= "character" then return end
                        local locations = countsByOwner[owner]
                        if not locations then locations = {}; countsByOwner[owner] = locations end
                        if locations[location] == nil then
                            locations[location] = orders.GetRequestedStock(owner, location, true) or false
                        end
                        local counts = locations[location]
                        return counts and counts[key]
                    end
                end,
                ListMailboxLogisticsActions = function()
                    local followup = FC.NetworkFollowup
                    return followup and followup.GetMailboxActions and followup.GetMailboxActions() or {}
                end,
                ProcessMailboxLogisticsAction = function(selection)
                    local followup = FC.NetworkFollowup
                    if not (followup and followup.ClickMailboxAction) then
                        return false, L.errors["mail-unavailable"], "mail-unavailable"
                    end
                    local ok, reason = followup.ClickMailboxAction(selection)
                    return ok, reason and (L.errors[reason] or reason), reason
                end,
                GetPostageFundingStacks = function(providerKey)
                    local followup = FC.NetworkFollowup
                    return followup and followup.GetPostageFundingStacks and followup.GetPostageFundingStacks(providerKey)
                end,
                ListCrafts = function(providerKey)
                    local owner = providerKey and FC.NetworkInventory.GetActorByProviderKey(providerKey)
                    if providerKey and not owner then return {} end
                    local data = FC.Network.Snapshot()
                    local key = owner and owner.key
                    if data ~= craftSnapshot or key ~= craftOwner then
                        craftSnapshot, craftOwner = data, key
                        craftRows = UI.GetMailboxCraftGroups(data, key)
                    end
                    return craftRows
                end,
                GetCraftQueueReader = function()
                    local entries = inventoryCraftQueue()
                    return function(group)
                        return inventoryCraftEntry(entries, group)
                    end
                end,
                AdjustCraftQueue = adjustInventoryCraft,
                PaintCraftCooldown = function(tile, craft)
                    local view = FC.NetworkCooldownView
                    if not view then return end
                    tile.record = craft
                    view.PaintTile(tile)
                    local overlay = tile.cooldownCharges and tile.cooldownCharges:GetParent()
                    if overlay and tile.craftCount and tile.craftCount:GetParent() ~= overlay then
                        tile.craftCount:SetParent(overlay)
                    end
                end,
                AddCraftCooldownTooltip = function(tooltip, group)
                    local view = FC.NetworkCooldownView
                    if view and group.craft then view.AddTooltip(tooltip, group.craft.cooldowns) end
                end,
                OpenCraft = function(craft, anchor) return UI.ClickMailboxCraft(craft, "LeftButton", anchor) end,
                OpenRecipes = function(row, anchor) return UI.OpenAccountStock(anchor, tostring(row.itemID), "crafts") end,
                OpenStockpile = function(row, host, onRelease)
                    if FC.Stockpile then return FC.Stockpile.Open(row, host, onRelease) end
                end,
                GetHistoryOrder = function(world, id, createdAt)
                    local orders = FC.NetworkOrders
                    local order = orders and orders.GetHistoryOrder and orders.GetHistoryOrder(world, id, createdAt)
                    if order then
                        return {itemID = order.itemID, quantity = order.quantity, receivedQuantity = order.receivedQuantity,
                            status = L.orderStatus[order.status]}
                    end
                end,
                GetStockHolds = function() return stockHoldReader(false) end,
                GetCraftStockHolds = function() return stockHoldReader(true) end,
                GetStockpilePolicy = function(row)
                    local stockpile = FC.Stockpile
                    if stockpile then return stockpile.GetPolicyForItem(row) end
                end,
                HasStockpilePolicies = function()
                    for _, policy in pairs(FC.Stockpile and FC.Stockpile.GetPolicies() or {}) do
                        if policy.enabled then return true end
                    end
                    return false
                end,
                GetStockpileDestinations = function(itemID)
                    local stockpile = FC.Stockpile
                    local policy = stockpile and stockpile.GetPolicyForItem({itemID = itemID, identity = "item:" .. itemID})
                    if policy then return policy.destination, policy.overflow end
                end,
                GetMarketEstimate = function(row)
                    return FC.Pricing.GetAuctionPurchaseEstimate(row.itemID, 1, row.link, FC.Logistics.GetSettings())
                end,
                HasCharacterDependencies = function(id, row)
                    for _, policy in pairs(FC.Stockpile and FC.Stockpile.GetPolicies() or {}) do
                        if policy.destination == id or policy.overflow == id then return true end
                    end
                    local inventory, orders = FC.NetworkInventory, FC.NetworkOrders
                    local actor = row and inventory and inventory.GetActorByProviderKey
                        and inventory.GetActorByProviderKey(row.key)
                    return actor and orders and orders.HasCharacterDependencies
                        and orders.HasCharacterDependencies(actor) or false
                end,
            })
        end
        deferMailFollowup()
    end)
    FC:On("CATALOG_CHANGED", function()
        local inventory = Flux and Flux.AccountInventory
        if inventory and inventory.NotifyCategoryMetadataChanged then inventory.NotifyCategoryMetadataChanged() end
    end)
    FC:On("CRAFTING_PREFERENCES_CHANGED", UI.RefreshCraftPreferences)
    FC:On("RESTOCK_POLICY_CHANGED", UI.RefreshCraftPrices)
    FC:On("INVENTORY_CHANGED", function(_, _, context)
        local regions = context and context.regions
        if not regions or regions.mail then refreshMailControls = true end
        deferRefresh()
        if not regions or regions.bags or regions.bank or regions.warband or regions.mail then deferMailFollowup() end
    end)
    FC:On("CATALOG_CHANGED", function()
        deferRefresh()
    end)
    FC:On("MAIL_STORAGE_STOCK_CHANGED", deferRefresh)
    local function refreshAccountStockDetails()
        local inventory = Flux and Flux.AccountInventory
        if inventory and inventory.RefreshStockDetails then inventory.RefreshStockDetails() end
    end
    FC:On("QUEUE_CHANGED", refreshAccountStockDetails)
    FC:On("STOCKPILE_CHANGED", refreshAccountStockDetails)
    FC:On("NETWORK_ORDERS_CHANGED", function()
        local mail = Flux and Flux.Mail
        if mail and mail.NotifyLogisticsOrdersChanged then mail.NotifyLogisticsOrdersChanged() end
        refreshAccountStockDetails()
        deferRefresh()
        deferMailFollowup()
    end)
end
