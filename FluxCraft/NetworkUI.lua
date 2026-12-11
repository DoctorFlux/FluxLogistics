local _, FC = ...
local UI = {}
FC.NetworkUI = UI

local L = FC.L.network
if not CreateFrame or FC.disabled and not FC.enchantingTarget then return end

local ROWS, ROW_HEIGHT = 15, 22
local CHARACTER_WIDTH, STOCK_WIDTH, WINDOW_GAP = 735, 450, 7
local INVENTORY_X, ROSTER_WIDTH = 285, 246
local current = {offset = 0, detailOffset = 0}
local frame, list, detail, search, title, summary, info
local rows = {}
local actorGrid, leftRange, rightRange
local characterStorage = {"bags", "bank", "mail", "warband"}
local stockStorage = {"all", "bags", "bank", "mail", "warband", "restock"}
local personalSource = {bank = true, mail = true}
local storageTabs = {}
local baganatorMail, stockPane
local rosterAccount, rosterSeparator, stockSearch, boundFilter, rosterPaging, stockPaging
local unsavedPreferences = {}
local sortModes = {"name", "quantity", "quality"}
local sortModeWidth, sortModeGap = 92, 6
local sortDirectionWidth = 42
local sortDirectionExtra = sortDirectionWidth - 22
local inventoryModes, inventoryModeWidth = {"both", "items", "crafts"}, 62
local stockSortControls, rosterRestock, rosterInventoryMode, rosterPriority, rosterCraftVisibility, craftDialog
local selectedProfession, accountTotals

local function inventoryPreferences(write)
    local db = FC.state and FC.state.db or _G.FluxLogisticsDB or _G.FluxCraftDB
    if db == nil and write then
        db = {}
        _G.FluxLogisticsDB = db
    end
    if type(db) ~= "table" or (tonumber(db.schema) or 0) > 2 then return unsavedPreferences end
    if type(db.networkInventoryView) ~= "table" then
        if not write then return unsavedPreferences end
        db.networkInventoryView = {}
    end
    return db.networkInventoryView
end

local function preferredStorage()
    local saved = inventoryPreferences().storageTab
    for _, location in ipairs(stockStorage) do
        if location == saved then return location end
    end
    return "all"
end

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

local function rosterLine(parent, click)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(ROSTER_WIDTH, ROW_HEIGHT)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.highlight = row:CreateTexture(nil, "BACKGROUND")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(0.63, 0.46, 0.20, 0.26)
    row.highlight:Hide()
    row:SetScript("OnClick", click)
    return row
end

local function characterEntry(parent, index, click)
    local row = rosterLine(parent, click)
    row.characterRecord = {}
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.arrow = caption(row, "GameFontNormalLarge", ">", "LEFT", 4, 0)
    row.characterIcon = FC.NetworkGrid.CreateCharacterIcon(row)
    row.characterIcon:SetPoint("LEFT", 20, 0)
    row.name = caption(row, "GameFontHighlight", "", "LEFT", 40, 0)
    row.name:SetPoint("RIGHT", row, "LEFT", ROSTER_WIDTH - 88, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.faction = row:CreateTexture(nil, "ARTWORK")
    row.faction:SetPoint("RIGHT", -6, 0)
    row.faction:SetSize(20, 20)
    row.faction:SetTexCoord(0.10, 0.90, 0.10, 0.90)
    row.realm = caption(row, "GameFontHighlightSmall", "", "RIGHT", -29, 0)
    row.realm:SetWidth(55)
    row.realm:SetJustifyH("RIGHT")
    row.realm:SetWordWrap(false)
    row.realm:SetTextColor(0.70, 0.70, 0.70)
    return row
end

local function storageTab(parent, label, width, click)
    local tab = rosterLine(parent, click)
    tab:SetWidth(width)
    tab:SetNormalFontObject("GameFontHighlightSmall")
    tab:SetDisabledFontObject("GameFontNormalSmall")
    tab:SetText(label)
    return tab
end

local function showReason(reason, success)
    info:SetText(reason and (L.errors[reason] or reason) or success or "")
end

local function activate(characterKey, storage, itemFilter)
    current.offset, current.detailOffset = 0, 0
    current.characterKey = characterKey
    current.accountStock = storage == "account"
    current.bankView = storage == "bank"
    current.characterStorage = not current.accountStock and (storage or preferredStorage()) or nil
    current.revealCharacter = characterKey ~= nil
    search:SetText("")
    stockSearch:SetText(itemFilter or "")
    showReason()
    UI.Refresh()
end

local relayPublisher

local function relayFollowupRow(row)
    local labels = FC.L.mailStorageRelayFollowup
    local label, help
    if row.phase == "visit-alt" then
        if row.confirmedSent then
            label, help = labels.visit, labels.visitHelp
        else
            label, help = labels.check, labels.unconfirmedHelp
        end
        return {label = label:format(row.alt), help = help:format(row.alt, row.home)}
    elseif row.phase == "relay" then
        if row.active then
            local label = labels.relayActive or "Mail relay queued for %s"
            local help = labels.relayActiveHelp or "Your mailbox is open. FluxLogistics will collect and forward the queued parcels to %s automatically."
            return {label = label:format(row.home), help = help:format(row.home)}
        end
        return {label = labels.relay:format(row.home), help = labels.relayHelp:format(row.home)}
    elseif row.phase == "retry" then
        return {label = labels.waiting or "Mail relay waiting",
            help = labels.waitingHelp or "Keep the mailbox open. FluxLogistics will continue when the relay is ready."}
    elseif row.phase == "waiting" then
        return {label = labels.waiting, help = row.waitReason or labels.waitingHelp}
    elseif row.phase == "home" then
        return {label = labels.home:format(row.home), help = labels.homeHelp:format(row.home)}
    elseif row.phase == "return-expected" then
        return {label = labels.check:format(row.home), help = labels.returnHelp:format(row.home)}
    elseif row.phase == "resend" then
        return {label = labels.resend:format(row.alt), help = labels.resendHelp:format(row.home, row.alt)}
    end
end

local function publishMailStorageRelays(force)
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    local publish = followup and followup.SetStorageRelayActions
    if not publish or not force and relayPublisher == publish then return end
    local storage = FC.MailStorage
    if not storage or not storage.GetRelayActions then return end
    local actions = {}
    for _, row in ipairs(storage.GetRelayActions() or {}) do
        actions[#actions + 1] = relayFollowupRow(row)
    end
    relayPublisher = publish
    publish(actions)
end

if FC.On then
    FC:On("MAIL_STORAGE_RELAY_CHANGED", function() publishMailStorageRelays(true) end)
end

local function refreshPendingButton(includeIncoming, useQueued)
    publishMailStorageRelays()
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

local function stockRequest(itemID, characterKey, location)
    local requester = FC.NetworkInventory.GetCurrentActor()
    if not requester or not FC.Network.GetStockRequestLimit then return end
    if location == "warband" then characterKey = requester.key end
    local data = FC.Network.Snapshot()
    local source, item = data.byCharacter[characterKey], data.byItem[itemID]
    if not source or not item then return end
    local maximum = FC.Network.GetStockRequestLimit(data, itemID, requester.key, characterKey, location, clock())
    local orders = FC.NetworkOrders
    local reserved = orders.GetRequestedSourceCount and orders.GetRequestedSourceCount(itemID, characterKey, location) or 0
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
    if frame and frame:IsShown() then
        showReason(nil, message)
    else
        local pane = stockPane and stockPane:IsShown() and stockPane
            or baganatorMail and baganatorMail:IsShown() and baganatorMail
        if pane then
            pane.requestNote = message
            pane.hint:SetText(message)
        elseif notify and DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(message)
        end
    end
end

local function stockRequestResult(result, reason, clear)
    local message = result and (clear and L.stockRequestCleared or L.stockRequestQuantity:format(result.quantity))
        or L.errors[reason] or reason or L.errors["source-unavailable"]
    showStockMessage(message, not result and reason ~= "request-nothing-to-clear")
    if result then refreshPendingButton() end
    return result ~= nil
end

local pendingStockLoads = {}

local function stockLoadKey(itemID, actorKey, sourceKey, location, operation)
    return table.concat({tostring(itemID), actorKey, sourceKey or "", location or "", operation}, "\031")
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

function UI.OpenStockRequest(itemID, characterKey, location, anchor, bound, link, itemDataRetried, quiet)
    local picker, orders = FC.NetworkQuantity, FC.NetworkOrders
    if not picker or InCombatLockdown and InCombatLockdown() then return false end
    local requester, source, item, maximum = stockRequest(itemID, characterKey, location)
    if not maximum then return false end
    if not (requester.key == source.key and personalSource[location]) and FC.Network.CanRequestItem
        and FC.Network.CanRequestItem(itemID, bound, true) == false then
        return not quiet and stockRequestResult(nil, "item-not-transferable") or false
    end
    local operation = link and ("picker/" .. tostring(link.jobID) .. "/" .. tostring(link.requirementID)) or "picker"
    local key = stockLoadKey(itemID, requester.key, source.key, location, operation)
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
                UI.OpenStockRequest(itemID, sourceKey, location, anchor, bound, requestLink, true)
            end) then return true end
        end
        return stockRequestResult(nil, "request-stock-unavailable")
    end
    return picker.Open(anchor, {
        title = item.name, itemID = itemID, initial = link and link.quantity,
        getMaximum = function()
            local actor, _, _, limit = stockRequest(itemID, source.key, location)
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
                    linkedJobID = link.jobID, linkedRequirementID = link.requirementID})
            else
                order, reason = orders.AdjustStockRequest(itemID, source.key, location, count, false, bound)
            end
            return stockRequestResult(order, reason)
        end,
    })
end

function UI.ClickStockRequest(itemID, characterKey, location, mouseButton, bound, itemDataRetried)
    local orders, inventory = FC.NetworkOrders, FC.NetworkInventory
    if not orders.AdjustStockRequest or (InCombatLockdown and InCombatLockdown()) then return false end
    local active = inventory.GetCurrentActor()
    if not active or active.key == characterKey and location ~= "warband" and not personalSource[location] then return false end
    local clear = mouseButton == "RightButton"
    local key = stockLoadKey(itemID, active.key, characterKey, location, "click")
    if clear then pendingStockLoads[key] = nil
    elseif pendingStockLoads[key] then return true end
    local result, reason = orders.AdjustStockRequest(itemID, characterKey, location, 1, clear, bound)
    if not result and not clear and not itemDataRetried
        and (reason == "source-unavailable" or reason == "request-stock-unavailable") then
        local _, source = stockRequest(itemID, characterKey, location)
        if source and (not orders.SameWorld or orders.SameWorld(active, source))
            and deferStockRequest(itemID, key, active.key, function()
                UI.ClickStockRequest(itemID, characterKey, location, mouseButton, bound, true)
            end) then return true end
    end
    stockRequestResult(result, reason, clear)
    return true
end

local function accountStockRequest(item, mouseButton, anchor, itemDataRetried, chooseQuantity)
    local orders, picker = FC.NetworkOrders, FC.NetworkQuantity
    if not orders.AdjustAccountStockRequest or InCombatLockdown and InCombatLockdown() then return false end
    local clear = mouseButton == "RightButton"
    if chooseQuantity == nil then chooseQuantity = not clear and IsShiftKeyDown and IsShiftKeyDown() or false end
    local actor = FC.NetworkInventory.GetCurrentActor()
    local key = actor and stockLoadKey(item.itemID, actor.key, nil, nil, chooseQuantity and "account-picker" or "account-click")
    if key then
        if clear then pendingStockLoads[key] = nil
        elseif pendingStockLoads[key] then return true end
    end
    local function defer()
        return key and not itemDataRetried and deferStockRequest(item.itemID, key, actor.key, function()
            accountStockRequest(item, mouseButton, anchor, true, chooseQuantity)
        end)
    end
    if chooseQuantity then
        if not (picker and orders.GetAccountStockRequest) then return false end
        if not actor then return stockRequestResult(nil, "actor-unavailable") end
        if orders.GetAccountStockRequest(item.itemID) < 1 then
            if defer() then return true end
            return stockRequestResult(nil, "request-stock-unavailable")
        end
        return picker.Open(anchor, {
            title = item.name, itemID = item.itemID,
            getMaximum = function() return orders.GetAccountStockRequest(item.itemID) end,
            submit = function(count)
                local result, reason = orders.AdjustAccountStockRequest(item.itemID, count, false)
                return stockRequestResult(result, reason)
            end,
        })
    end
    local result, reason = orders.AdjustAccountStockRequest(item.itemID, 1, clear)
    if not result and not clear and (reason == "source-unavailable" or reason == "request-stock-unavailable")
        and defer() then return true end
    stockRequestResult(result, reason, clear)
    return true
end

local function createBoundFilter(parent, refresh)
    local control = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    control:SetSize(22, 22)
    control.caption = caption(control, "GameFontHighlightSmall", L.showBoundStock, "LEFT", 23, 0)
    control:SetHitRectInsets(0, -105, 0, 0)
    control:SetScript("OnClick", function(self)
        if not self.scope then return end
        inventoryPreferences(true)[self.scope] = self:GetChecked() and true or false
        refresh()
    end)
    return control
end

local function refreshBoundFilter(control, actor, data, location)
    if location == "mail" then
        if control then
            control.scope = nil
            control:Hide()
        end
        return true
    end
    if not control then return false end
    local active = data.activeCharacter
    if actor and not active then active = FC.NetworkInventory.GetCurrentActor() end
    control.scope = actor and (active and actor.key == active.key and "showBoundActive" or "showBoundAlts")
    control:SetShown(actor ~= nil)
    if not actor then return false end
    local showBound = inventoryPreferences()[control.scope]
    if type(showBound) ~= "boolean" then showBound = control.scope == "showBoundActive" end
    control:SetChecked(showBound)
    return showBound
end

local function stockSortPreference()
    local prefs = inventoryPreferences()
    local index = sortModes[prefs.sortIndex] and prefs.sortIndex or 1
    local descending = prefs.sortDescending
    if type(descending) ~= "boolean" then descending = index ~= 1 end
    return index, descending
end

local function craftingVisible()
    local crafting = FC.NetworkCrafting
    return crafting ~= nil and (not crafting.IsVisible or crafting.IsVisible())
end

local function inventoryMode(available)
    if not available or not craftingVisible() then return "items" end
    local prefs = inventoryPreferences()
    return inventoryModes[prefs.modeIndex] or inventoryModes[1]
end

local function makeInventoryMode(parent, searchBox, refresh)
    local control = button(parent, "", inventoryModeWidth, function()
        local prefs = inventoryPreferences(true)
        local index = inventoryModes[prefs.modeIndex] and prefs.modeIndex or 1
        prefs.modeIndex = index % #inventoryModes + 1
        refresh()
    end)
    control:SetPoint("LEFT", searchBox, "RIGHT", 6, 0)
    control:Hide()
    control:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.inventoryViewHint)
        GameTooltip:Show()
    end)
    control:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    return control
end

local function paintInventoryMode(control, sort, searchBox, available)
    if not control then return end
    if available then control:SetText(L.inventoryViewModes[inventoryMode(true)]) end
    if control:IsShown() == available then return end
    control:SetShown(available)
    sort.mode:ClearAllPoints()
    sort.mode:SetPoint("LEFT", available and control or searchBox, "RIGHT", 6, 0)
end

local function makeCraftVisibility(parent, refresh)
    local control = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    control:SetSize(22, 22)
    control.caption = caption(control, "GameFontHighlightSmall", L.craftShowToggle, "LEFT", 23, 0)
    control:SetHitRectInsets(0, -105, 0, 0)
    control:SetScript("OnClick", function(self)
        local crafting = FC.NetworkCrafting
        if crafting and crafting.SetVisible then crafting.SetVisible(not not self:GetChecked()) end
        refresh()
    end)
    control:Hide()
    return control
end

local function paintCraftVisibility(control, available)
    if not control then return false end
    local crafting = FC.NetworkCrafting
    local shown = available and crafting ~= nil and crafting.SetVisible ~= nil
    control:SetShown(not not shown)
    if shown then control:SetChecked(craftingVisible()) end
    return shown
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

local function paintCharacterPriority(control, actor)
    local crafting = FC.NetworkCrafting
    local actorKey = actor and crafting and crafting.GetCharacterPriority and crafting.SetCharacterPriority and actor.key or nil
    return paintPriority(control, actorKey)
end

local function paintStockSort(controls, shown)
    if not controls then return end
    local index, descending = stockSortPreference()
    local mode = L.stockSortModes[sortModes[index]]
    controls.mode:SetText(L.stockSortBy:format(mode))
    controls.direction:SetText(descending and L.stockSortDesc or L.stockSortAsc)
    controls.mode:SetShown(shown)
    controls.direction:SetShown(shown)
end

local function makeStockSort(parent, searchBox, refresh)
    local mode = button(parent, "", sortModeWidth, function()
        local index = stockSortPreference() % #sortModes + 1
        local prefs = inventoryPreferences(true)
        prefs.sortIndex, prefs.sortDescending = index, index ~= 1
        refresh()
    end)
    mode:SetPoint("LEFT", searchBox, "RIGHT", sortModeGap, 0)
    local function showDirectionHint(control)
        if not GameTooltip then return end
        local _, descending = stockSortPreference()
        GameTooltip:SetOwner(control, "ANCHOR_TOP")
        GameTooltip:SetText(descending and L.stockSortDescending or L.stockSortAscending)
        GameTooltip:Show()
    end
    local direction = button(parent, "", sortDirectionWidth, function(self)
        local _, descending = stockSortPreference()
        inventoryPreferences(true).sortDescending = not descending
        refresh()
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then showDirectionHint(self) end
    end)
    direction:SetPoint("LEFT", mode, "RIGHT", 2, 0)
    direction:SetScript("OnEnter", showDirectionHint)
    direction:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    return {mode = mode, direction = direction}
end

local function sortStock(entries, needsNameSort)
    local index, descending = stockSortPreference()
    local mode = sortModes[index]
    if mode == "name" and not descending and not needsNameSort then return entries end
    local function byName(a, b)
        local first, second = a.sortName or a.item.searchName, b.sortName or b.item.searchName
        if first ~= second then return first < second end
        return (a.item.itemID or 0) < (b.item.itemID or 0)
    end
    if mode == "name" then
        if descending then
            table.sort(entries, function(a, b) return byName(b, a) end)
        else
            table.sort(entries, byName)
        end
        return entries
    end
    local quality = mode == "quality"
    if quality then
        for _, row in ipairs(entries) do row.quality = FC.NetworkGrid.GetItemQuality(row) end
    end
    table.sort(entries, function(a, b)
        local first, second = a.count or 0, b.count or 0
        if quality then
            first, second = a.quality, b.quality
            if first == nil and second ~= nil then return false end
            if second == nil and first ~= nil then return true end
        end
        if first == second then return byName(a, b) end
        if descending then return first > second end
        return first < second
    end)
    return entries
end

FC.NetworkStockSort = {
    Create = makeStockSort,
    Paint = paintStockSort,
    Preference = stockSortPreference,
    Sort = sortStock,
    width = sortModeGap + sortModeWidth + 2 + sortDirectionWidth,
}

local function stockButtons(entries, mode)
    sortStock(entries)
    if mode ~= "both" then return entries end
    local buttons = {}
    for _, entry in ipairs(entries) do
        buttons[#buttons + 1] = entry
        if entry.pairedCraft then
            buttons[#buttons + 1] = entry.pairedCraft
            entry.pairedCraft = nil
        end
    end
    return buttons
end

local restockPresetWidth = 168

local function hasPreset(names, preset)
    for _, name in ipairs(names) do
        if name == preset then return true end
    end
    return false
end

local function paintPresetPicker(parent, searchBox, state, names, refresh)
    local dropdown = state.restockPresetPicker
    local owner = _G.FluxBlizzardDropdown
    if not names or #names < 2 or not (owner and owner.Create) then
        if dropdown then dropdown:Hide() end
        return false
    end
    if dropdown then
        dropdown.presetNames = names
    else
        dropdown = owner.Create(parent, parent:GetName() .. "RestockPreset", restockPresetWidth, {stretch = true})
        dropdown.presetNames = names
        dropdown:SetWidth(restockPresetWidth)
        dropdown:SetPoint("LEFT", searchBox, "RIGHT", 5, 0)
        dropdown:FluxSetMenu(function()
            local actorKey = state.restockPresetActor
            local function selectPreset(preset)
                if not dropdown:IsVisible() or actorKey ~= state.restockPresetActor
                    or preset and not hasPreset(dropdown.presetNames, preset) then return end
                state.restockPreset = preset
                refresh()
            end
            local options = {{text = L.restockAllPresets, checked = state.restockPreset == nil,
                func = function() selectPreset(nil) end}}
            for _, name in ipairs(dropdown.presetNames) do
                local preset = name
                options[#options + 1] = {text = preset, checked = state.restockPreset == preset,
                    func = function() selectPreset(preset) end}
            end
            return options
        end)
        state.restockPresetPicker = dropdown
    end
    dropdown:FluxSetText(state.restockPreset or L.restockAllPresets)
    dropdown:Show()
    return true
end

local function restockCells(actor, filter, state)
    local restock = FC.NetworkRestock
    local profile = restock.GetProfile(actor)
    if not profile and actor.currentlyActive then profile = restock.Observe() end
    local names = restock.PresetNames(profile)
    if state.restockPresetActor ~= actor.key or not hasPreset(names, state.restockPreset) then
        state.restockPresetActor, state.restockPreset = actor.key, nil
    end
    if not profile then return {}, L.restockUnrecorded:format(actor.name) end
    local cells = restock.Cells(profile, filter, state.restockPreset)
    local status = ""
    if next(profile.conflicts) then status = L.restockEditConflict
    elseif next(profile.pending) then
        status = actor.currentlyActive and L.restockPendingCurrent or L.restockPendingLogin:format(actor.name)
    elseif #cells == 0 then status = filter == "" and L.restockEmpty or L.restockNoMatches end
    return cells, status, profile, names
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

local function craftEmptyStatus(mode, fallback)
    return mode == "crafts" and L.craftNoRecipes or mode == "both" and L.craftNoStockOrRecipes or fallback
end

local function professionSelection(data)
    local crafting = FC.NetworkCrafting
    if not (crafting and crafting.Professions) or inventoryMode(true) == "items" then return end
    local professions = crafting.Professions(data)
    for _, profession in ipairs(professions) do
        if profession.id == selectedProfession then return selectedProfession, professions end
    end
    return nil, professions
end

local function paintProfessionPicker(parent, professions, selection, refresh, x, y)
    local control = parent.craftProfession
    if not professions or #professions == 0 then
        if control then control:Hide() end
        return false
    end
    if not control then
        local owner = _G.FluxBlizzardDropdown
        if owner and owner.Create then
            control = owner.Create(parent, parent:GetName() .. "CraftProfession", 184, {stretch = true})
            control:SetWidth(184)
            control:FluxSetMenu(function()
                local function select(id)
                    if not control:IsVisible() then return end
                    selectedProfession = id
                    refresh()
                end
                local options = {{text = L.craftAllProfessions, checked = not control.selection,
                    func = function() select(nil) end}}
                for _, profession in ipairs(control.professions or {}) do
                    local id = profession.id
                    options[#options + 1] = {text = profession.name, checked = id == control.selection,
                        func = function() select(id) end}
                end
                return options
            end)
        else
            control = button(parent, "", 184, function(self)
                local index = 0
                for i, profession in ipairs(self.professions) do
                    if profession.id == self.selection then index = i; break end
                end
                local nextProfession = self.professions[index + 1]
                selectedProfession = nextProfession and nextProfession.id
                refresh()
            end)
        end
        control:SetPoint("TOPLEFT", x, y)
        parent.craftProfession = control
    end
    control.professions, control.selection = professions, selection
    local label = L.craftAllProfessions
    for _, profession in ipairs(professions) do
        if profession.id == selection then label = profession.name; break end
    end
    local setText = control.FluxSetText or control.SetText
    setText(control, label)
    control:Show()
    return true
end

local function accountFreeSlotTile(data)
    local slots = FC.Network.GetAccountFreeSlots(data)
    if slots.total == nil then return end
    local function count(value, partial)
        if value == nil then return "?" end
        return tostring(value) .. (partial and "+" or "")
    end
    local tooltip = L.accountFreeSlots:format(count(slots.bags, slots.bagsPartial), count(slots.bank, slots.bankPartial))
    if slots.partial then tooltip = tooltip .. "\n" .. L.freeSlotsPartial end
    return {key = "account-free-slots", freeSlots = slots.total, freeSlotsPartial = slots.partial,
        text = L.freeSlotCount:format(slots.total), tooltip = tooltip}
end

local function accountRows(data, filter, professionID, window)
    local player = data.activeCharacter or FC.NetworkInventory.GetCurrentActor()
    if not player then
        window.accountItems = nil
        return {}, L.noAccountStock
    end
    local mode = inventoryMode(FC.NetworkCrafting ~= nil)
    local now, cached = clock(), accountTotals
    if mode ~= "crafts" and (not cached or cached.data ~= data or cached.key ~= player.key or now < cached.now
        or cached.expiresAt and now >= cached.expiresAt) then
        local totals, expiresAt = FC.Network.GetTransferableTotals(data, player.key, now)
        cached = {data = data, key = player.key, now = now, totals = totals, expiresAt = expiresAt}
        accountTotals = cached
    end
    local getRequested = FC.NetworkOrders.GetRequestedAccountStock
    local requested = mode ~= "crafts" and getRequested and getRequested()
    local sortIndex, descending = stockSortPreference()
    local sort = sortModes[sortIndex]
    local reusable = mode == "items" and not professionID and (sort == "name" or sort == "quantity")
    -- Each ledger revision publishes a new request map. The totals also
    -- change when mail expires even if the inventory snapshot is the same.
    local previous = window.accountItems
    if reusable and previous and previous.totals == cached.totals and previous.requested == requested
        and previous.filter == filter and previous.sort == sort and previous.descending == descending then
        return previous.entries, previous.empty
    end
    window.accountItems = nil
    local entries = {}
    local items = filter == "" and data.items or FC.Network.Search(data, filter)
    for _, item in ipairs(items) do
        local count = mode ~= "crafts" and cached.totals[item.itemID]
        local craft, cooldowns, cooldownCandidates = firstCraft(data, item, mode, nil, professionID, now)
        local stocked = mode ~= "crafts" and count and count > 0 and (not professionID or craft ~= nil)
        local stock
        if stocked then
            local sample = item.stock[1]
            local tooltip = L.accountStockQuantity:format(count) .. "\n" .. L.baganatorRequestHint
            local pending = requested and requested[item.itemID]
            if pending and pending > 0 then tooltip = tooltip .. "\n" .. L.stockRequestQuantity:format(pending) end
            stock = {key = item.itemID, item = item, count = count, tooltip = tooltip,
                accountItem = true, requested = pending,
                quality = sample and sample.quality, icon = sample and sample.icon}
            entries[#entries + 1] = stock
        end
        if craft then addCraftButton(entries, item, craft, stock, nil, professionID, cooldowns, cooldownCandidates) end
    end
    entries = stockButtons(entries, mode)
    local empty = #entries == 0 and craftEmptyStatus(mode, L.noAccountStock) or ""
    if mode ~= "crafts" then entries[#entries + 1] = accountFreeSlotTile(data) end
    if reusable then
        window.accountItems = {totals = cached.totals, requested = requested, filter = filter,
            sort = sort, descending = descending, entries = entries, empty = empty}
    end
    return entries, empty
end

local function characterStockTooltip(record)
    local text = L.actorStock:format(record.stockName, record.count)
    if record.stockBags then text = text .. "\n" .. L.stockLocationCount:format(L.locations.bags, record.stockBags) end
    if record.stockBank then text = text .. "\n" .. L.stockLocationCount:format(L.locations.bank, record.stockBank) end
    if record.stockMail then text = text .. "\n" .. L.stockLocationCount:format(L.locations.mail, record.stockMail) end
    if record.stockExpected then text = text .. " · " .. L.mailExpectedCount:format(record.stockExpected) end
    if record.requested > 0 then text = text .. "\n" .. L.stockRequestQuantity:format(record.requested) end
    if record.stockRequestHint then
        text = text .. "\n" .. L.baganatorRequestHint
        if record.stockLocation == "mail" then text = text .. "\n" .. L.localMailStackTip end
    end
    return text
end

local function inventoryRows(data, actor, location, filter, showBound)
    local details = {}
    local all = location == "all"
    local mode = inventoryMode(all and FC.NetworkCrafting ~= nil)
    local active = data.activeCharacter or FC.NetworkInventory.GetCurrentActor()
    local own = active and active.key == actor.key
    local owner
    if location ~= "warband" then owner = actor.key end
    local orders = FC.NetworkOrders
    local primaryLocation = location
    if own then
        if location == "all" then primaryLocation = "bank"
        elseif location == "bags" then primaryLocation = nil end
    elseif location == "bags" or location == "bank" or location == "all" then
        primaryLocation = "bags-bank"
    end
    local requestActor = owner or active and active.key
    local requested = primaryLocation and requestActor and orders.GetRequestedStock
        and orders.GetRequestedStock(requestActor, primaryLocation)
    local requestedMail = location == "all" and orders.GetRequestedStock and orders.GetRequestedStock(requestActor, "mail")
    local now = clock()
    local bindings = not showBound and {}
    local emptyStock = mode == "crafts" and {}
    for _, item in ipairs(FC.Network.Search(data, filter or "", owner)) do
        local craft, cooldowns, cooldownCandidates = firstCraft(data, item, mode, actor.key, nil, now)
        local total, expected = 0, 0
        local bags, bank, mail, quality, icon
        for _, stock in ipairs(emptyStock or item.stock) do
            local storage = stock.location
            if stock.characterKey == owner and (storage == location or all and (storage == "bags" or storage == "bank"
                or storage == "mail" and FC.Network.IsObservedMail(stock, now))) and stock.status ~= "expired"
                and (not stock.expiresAt or stock.expiresAt > now)
                and (showBound or not FC.Network.IsBoundStock(item.itemID, stock, bindings)) then
                total = total + stock.quantity
                quality, icon = quality or stock.quality, icon or stock.icon
                if all then
                    if storage == "bags" then bags = (bags or 0) + stock.quantity
                    elseif storage == "bank" then bank = (bank or 0) + stock.quantity
                    else mail = (mail or 0) + stock.quantity end
                end
                if stock.status == "expected" then expected = expected + stock.quantity end
            end
        end
        local stocked
        if total > 0 then
            local sourceLocation = primaryLocation
            if all and not (bank or not own and bags) then
                sourceLocation = mail and "mail" or nil
            end
            local pending = (requested and requested[item.itemID] or 0)
                + (requestedMail and requestedMail[item.itemID] or 0)
            stocked = {key = item.itemID, item = item, count = total, getTooltip = characterStockTooltip,
                stockName = owner and actor.name or L.sharedStorage, stockBags = bags, stockBank = bank, stockMail = mail,
                stockExpected = expected > 0 and expected or nil, stockRequestHint = sourceLocation and (own or craft) and true or nil,
                quality = quality, icon = icon, stockActorKey = sourceLocation and requestActor,
                stockLocation = sourceLocation, requested = pending}
            details[#details + 1] = stocked
        end
        if craft then addCraftButton(details, item, craft, stocked, actor.key, nil, cooldowns, cooldownCandidates) end
    end
    details = stockButtons(details, mode)
    local free, partial = FC.Network.GetFreeSlots(data, actor.key, location)
    if mode ~= "crafts" and free ~= nil then
        local tooltip = L.freeSlotCount:format(free)
        if location == "all" then
            for _, storage in ipairs({"bags", "bank"}) do
                local slots = FC.Network.GetFreeSlots(data, actor.key, storage)
                if slots ~= nil then
                    tooltip = tooltip .. "\n" .. L.stockLocationCount:format(L.locations[storage], slots)
                end
            end
        end
        if partial then tooltip = tooltip .. "\n" .. L.freeSlotsPartial end
        details[#details + 1] = {freeSlots = free, freeSlotsPartial = partial, text = L.freeSlots, tooltip = tooltip}
    end
    return details
end

local function displayCharacter(data, actor, professionID)
    local filter = stockSearch:GetText()
    local location = current.characterStorage or "all"
    local restock = location == "restock"
    local showBound = refreshBoundFilter(boundFilter, not current.accountStock and not restock and actor or nil,
        data, not current.accountStock and location or nil)
    if current.accountStock then
        title:SetText(L.accountStock)
        local stock, empty = accountRows(data, filter, professionID, frame)
        summary:SetText(empty)
        return stock
    end
    frame.accountItems = nil
    if not actor then
        title:SetText(L.characters)
        summary:SetText(L.selectCharacter)
        return {}
    end
    title:SetText(actor.name .. (actor.realm and " · " .. actor.realm or ""))
    if restock then
        local cells, status, profile, presets = restockCells(actor, filter, current)
        summary:SetText(status)
        return cells, profile, presets
    end
    local details = inventoryRows(data, actor, location, filter, showBound)
    summary:SetText(#details == 0 and craftEmptyStatus(inventoryMode(location == "all" and FC.NetworkCrafting ~= nil), L.noObservations) or "")
    return details
end

local function paintCharacters(entries, offset, selection)
    local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
    for index, row in ipairs(rows) do
        local actor = entries[index + offset]
        local record = row.characterRecord
        record.actor, record.key = actor, actor and actor.key
        row.record = actor and record or nil
        row:SetShown(actor ~= nil)
        if actor then
            local selected = actor.key == selection
            local color = colors and actor.class and colors[actor.class]
            row.arrow:SetShown(selected)
            row.highlight:SetShown(selected)
            FC.NetworkGrid.SetCharacterIcon(row.characterIcon, actor)
            row.name:SetText(actor.name)
            row.name:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
            local faction = actor.faction == "Alliance" or actor.faction == "Horde"
            if faction then row.faction:SetTexture("Interface\\TargetingFrame\\UI-PVP-" .. actor.faction) end
            row.faction:SetShown(faction)
            row.realm:SetText(actor.realm or "")
        end
    end
end

local function rangeLabel(label, entries, offset, capacity)
    local finish = math.min(#entries, offset + capacity)
    label:SetText(finish > 0 and L.range:format(offset + 1, finish, #entries) or "")
end

local WINDOW_MARGIN = 6

local function windowFit(window, width)
    local screenWidth, screenHeight = UIParent:GetWidth(), UIParent:GetHeight()
    local scale = math.min(1, (screenWidth - 2 * WINDOW_MARGIN) / width,
        (screenHeight - 2 * WINDOW_MARGIN) / window:GetHeight())
    return scale, screenWidth, screenHeight
end

local function positionWindow(window, width, left, top)
    local scale, screenWidth, screenHeight = windowFit(window, width)
    if scale <= 0 then return end
    local x = math.max(WINDOW_MARGIN, math.min(left, screenWidth - width * scale - WINDOW_MARGIN))
    local y = math.min(screenHeight - WINDOW_MARGIN, math.max(top, window:GetHeight() * scale + WINDOW_MARGIN))
    local pointX, pointY = x / scale, y / scale
    if window.GetParent and window:GetParent() == UIParent and window.GetScale and window:GetScale() == scale
        and window.GetNumPoints and window.GetPoint and window:GetNumPoints() == 1 then
        local point, parent, relativePoint, currentX, currentY = window:GetPoint(1)
        if point == "TOPLEFT" and parent == UIParent and relativePoint == "BOTTOMLEFT"
            and currentX == pointX and currentY == pointY then return end
    end
    window:SetScale(scale)
    window:ClearAllPoints()
    window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pointX, pointY)
end

local function placeBeside(window, width, anchor)
    local fit, screenWidth, screenHeight = windowFit(window, width)
    if fit <= 0 then return end
    local visibleWidth = width * fit
    local left, top = (screenWidth - visibleWidth) / 2, (screenHeight + window:GetHeight() * fit) / 2
    if anchor and anchor.GetLeft and anchor.GetRight and anchor.GetTop then
        local before, after, anchorTop = anchor:GetLeft(), anchor:GetRight(), anchor:GetTop()
        if before and after and anchorTop then
            local scale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
            before, after = before * scale, after * scale
            local candidate = before - visibleWidth - WINDOW_GAP
            if candidate >= WINDOW_MARGIN
                or (after + visibleWidth + WINDOW_GAP > screenWidth - WINDOW_MARGIN and before >= screenWidth - after) then
                left = candidate
            else
                left = after + WINDOW_GAP
            end
            top = anchorTop * scale
        end
    end
    positionWindow(window, width, left, top)
end

local function refitWindow(window, width)
    local left, top = window:GetLeft(), window:GetTop()
    if not left or not top then return placeBeside(window, width) end
    local scale = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
    positionWindow(window, width, left * scale, top * scale)
end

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
        groups[#groups + 1] = {key = craft.key .. ":" .. key, craft = craft, sourceKey = key,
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

local function stockTileRequest(tile, mouseButton)
    local record = tile.record
    if not record or not record.item or (mouseButton ~= "LeftButton" and mouseButton ~= "RightButton") then return false end
    if record.craft then
        return mouseButton == "LeftButton" and openCraft(record)
    end
    if record.accountItem then return accountStockRequest(record.item, mouseButton, tile) end
    if not record.stockActorKey then return false end
    if mouseButton ~= "RightButton" and IsShiftKeyDown and IsShiftKeyDown() then
        return UI.OpenStockRequest(record.item.itemID, record.stockActorKey, record.stockLocation, tile)
    end
    return UI.ClickStockRequest(record.item.itemID, record.stockActorKey, record.stockLocation, mouseButton)
end

local function baganatorMailShown()
    return baganatorMail and baganatorMail:IsShown()
end

function UI.HasCharacterMail(actorKey)
    return actorKey and FC.Network.HasObservedMail(FC.Network.Snapshot(), actorKey, clock())
end

local function storageLabel(location)
    if location == "all" then return L.storageAll end
    if location == "restock" then return L.restockTab end
    return L.locations[location]
end

local function hasRestockGrid()
    local view = FC.NetworkRestockView
    return view and view.IsAvailable()
end

local function storageAvailable(location, data, bankView, observedMail)
    return (location ~= "bags" or not bankView) and (location ~= "mail" or observedMail)
        and (location ~= "warband" or data.warbandSupported) and (location ~= "restock" or hasRestockGrid())
end

local function refreshStorageTabs(tabs, data, actorKey, selection, bankView, x, step, y)
    local mail = actorKey and FC.Network.HasObservedMail(data, actorKey, clock())
    local index = 0
    for _, location in ipairs(stockStorage) do
        local control = tabs[location]
        if control then
            local shown = actorKey ~= nil and storageAvailable(location, data, bankView, mail) or false
            control:SetShown(shown)
            if shown then
                if control.stockPosition ~= index then
                    control:ClearAllPoints()
                    control:SetPoint("TOPLEFT", x + index * step, y)
                    control.stockPosition = index
                end
                control:SetEnabled(location ~= selection)
                control.highlight:SetShown(location == selection)
                index = index + 1
            end
        end
    end
end

local function refreshInventoryPane(pane, refreshCraftTooltip)
    if not (pane and pane:IsShown()) then return end
    local data = FC.Network.Snapshot()
    local filter = pane.search:GetText()
    local entries, empty = {}, L.noObservations
    local account = pane.mode == "account"
    if pane.cooldownScope and FC.NetworkCooldownView then
        FC.NetworkCooldownView.RefreshStock(pane, craftingVisible(), pane.cooldownScope)
    end
    local actor = not account and data.byCharacter[pane.actorKey]
    local observedMail = actor and FC.Network.HasObservedMail(data, actor.key, clock())
    if not account and (not actor or pane.mode == "mail" and not observedMail) then
        pane:Hide()
        return
    end
    if not account and not storageAvailable(pane.location, data, pane.bankView, observedMail) then
        pane.location, pane.offset = pane.bankView and "bank" or "all", 0
    end
    local restock = not account and pane.location == "restock"
    local restockActor, profile, presets
    local hasProfessionPicker, hasPriority
    local hasCraftToggle = paintCraftVisibility(pane.craftVisibility, account or pane.location == "all")
    if account then
        local profession, choices = professionSelection(data)
        entries, empty = accountRows(data, filter, profession, pane)
        refreshBoundFilter(pane.boundFilter, nil, data)
        hasProfessionPicker = paintProfessionPicker(pane, choices, profession, pane.refreshStock, 15, -57)
        paintCharacterPriority(pane.priority)
        FC.NetworkGrid.SetWindowTitle(pane, L.accountStock)
    else
        pane.accountItems = nil
        FC.NetworkGrid.SetWindowTitle(pane, actor.name .. " · " .. storageLabel(pane.location))
        paintProfessionPicker(pane)
        hasPriority = paintCharacterPriority(pane.priority, pane.location == "all" and craftingVisible() and actor or nil)
        local showBound = refreshBoundFilter(pane.boundFilter, not restock and actor or nil, data, pane.location)
        if restock then
            restockActor = actor
            entries, empty, profile, presets = restockCells(actor, filter, pane)
            pane.restock = pane.restock or FC.NetworkRestockView.New(pane.content, pane:GetWidth() - 32, pane.scrollStock)
            entries = FC.NetworkRestockView.Rows(pane.restock, entries, profile)
        else
            entries = inventoryRows(data, actor, pane.location, filter, showBound)
            empty = craftEmptyStatus(inventoryMode(pane.location == "all" and FC.NetworkCrafting ~= nil), empty)
        end
        if pane.location == "mail" then empty = filter == "" and L.emptyCharacterMail or L.noMailMatches end
        refreshStorageTabs(pane.storageTabs, data, actor.key, pane.location, pane.bankView, 15, 71, -59)
    end
    if account then
        for _, control in pairs(pane.storageTabs) do control:Hide() end
    end
    local addonHeader = hasPriority or not account and hasCraftToggle
    local gridTop = account and ((hasProfessionPicker or hasCraftToggle) and -93 or -64)
        or pane.mode == "mail" and -64 or addonHeader and -121 or -94
    if pane.gridTop ~= gridTop then
        pane.gridTop = gridTop
        pane.content:ClearAllPoints()
        pane.content:SetPoint("TOPLEFT", 17, gridTop)
    end
    local height = pane.baseHeight + (addonHeader and 27 or 0)
    if pane:GetHeight() ~= height then
        pane:SetHeight(height)
        refitWindow(pane, pane:GetWidth())
    end
    paintStockSort(pane.sort, not restock)
    if pane.sort then
        local craftView = craftingVisible() and (account or pane.location == "all")
        paintInventoryMode(pane.inventoryMode, pane.sort, pane.search, craftView)
        if hasCraftToggle then
            pane.craftVisibility:ClearAllPoints()
            pane.craftVisibility:SetPoint("TOPRIGHT", -124, account and -57 or -87)
        end
        local hasPicker = paintPresetPicker(pane, pane.search, pane, presets, pane.refreshStock)
        local withBoundFilter = not account and pane.location ~= "mail"
        local reserved = restock and 32 or (withBoundFilter and 282 or 152) + sortDirectionExtra
        if craftView then reserved = reserved + inventoryModeWidth + 6 end
        if hasPicker then reserved = reserved + restockPresetWidth + 5 end
        pane.search:SetWidth(pane:GetWidth() - reserved)
    end
    local capacity, maxOffset
    if restock then
        pane.offset, capacity, maxOffset = FC.NetworkRestockView.Page(pane.restock, entries, pane.offset)
    else
        capacity = pane.grid.capacity
        maxOffset = math.max(0, #entries - capacity)
        pane.offset = math.max(0, math.min(pane.offset, maxOffset))
    end
    pane.grid:Render(restock and {} or entries, pane.offset, nil, not restock, refreshCraftTooltip)
    if pane.restock then
        FC.NetworkRestockView.Paint(pane.restock, restockActor, profile, restock and entries or nil,
            pane.offset, restock and capacity or 0)
    end
    pane.hint:SetText(restock and empty or pane.requestNote or (account or #entries == 0) and empty or "")
    if maxOffset > 0 then rangeLabel(pane.range, entries, pane.offset, capacity)
    else pane.range:SetText("") end
    pane.previous:SetShown(maxOffset > 0)
    pane.previous:SetEnabled(pane.offset > 0)
    pane.next:SetShown(maxOffset > 0)
    pane.next:SetEnabled(pane.offset < maxOffset)
end

local function makeInventoryPane(name, mailOnly)
    local pane = FC.NetworkGrid.Window(name, "")
    local width, height = mailOnly and 360 or STOCK_WIDTH, mailOnly and 295 or 408
    pane.baseHeight = height
    pane:SetSize(width, height)
    pane:SetFrameStrata("DIALOG")
    pane:SetClampedToScreen(true)
    pane:EnableMouse(true)
    pane:SetMovable(true)
    pane:RegisterForDrag("LeftButton")
    pane:SetScript("OnDragStart", pane.StartMoving)
    pane:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        refitWindow(self, width)
    end)
    pane:SetScript("OnHide", function(self)
        self.actorKey, self.anchor = nil, nil
        self.requestNote, self.accountItems = nil, nil
        self.search:ClearFocus()
    end)
    pane.search = CreateFrame("EditBox", nil, pane, "SearchBoxTemplate")
    pane.search:SetSize(width - (mailOnly and 30 or 160), 22)
    pane.search:SetPoint("TOPLEFT", 15, -32)
    pane.search:SetAutoFocus(false)
    pane.search:SetMaxLetters(80)
    pane.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    pane.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    pane.search:HookScript("OnTextChanged", function(_, byUser)
        if byUser then
            pane.offset = 0
            refreshInventoryPane(pane)
        end
    end)
    if not mailOnly then
        pane.boundFilter = createBoundFilter(pane, function()
            pane.offset = 0
            refreshInventoryPane(pane)
        end)
        pane.boundFilter:SetPoint("TOPRIGHT", -116, -32)
    end
    pane.storageTabs = {}
    if not mailOnly then
        pane.cooldownScope = function() return pane.mode ~= "account" and pane.actorKey or nil end
        pane.refreshStock = function()
            pane.offset = 0
            refreshInventoryPane(pane)
        end
        pane.sort = makeStockSort(pane, pane.search, pane.refreshStock)
        pane.inventoryMode = makeInventoryMode(pane, pane.search, pane.refreshStock)
        pane.priority = makePriorityControl(pane, L.craftPriority, 128, pane.refreshStock, showStockMessage)
        pane.priority:SetPoint("TOPLEFT", 16, -87)
        pane.craftVisibility = makeCraftVisibility(pane, pane.refreshStock)
        for _, location in ipairs(stockStorage) do
            local storage = location
            local control = storageTab(pane, storageLabel(storage), 69, function()
                inventoryPreferences(true).storageTab = storage
                pane.location, pane.offset = storage, 0
                pane.requestNote = nil
                refreshInventoryPane(pane)
            end)
            pane.storageTabs[storage] = control
        end
    end
    local function scrollStock(_, delta)
        local step = pane.location == "restock" and 1 or pane.grid.columns
        pane.offset = pane.offset - step * delta
        refreshInventoryPane(pane)
    end
    pane.scrollStock = scrollStock
    local content = CreateFrame("Frame", nil, pane)
    content:SetPoint("TOPLEFT", 17, mailOnly and -64 or -94)
    content:SetSize(width - 32, mailOnly and 205 or 286)
    content:EnableMouseWheel(true)
    content:SetScript("OnMouseWheel", scrollStock)
    pane.content = content
    pane.grid = FC.NetworkGrid.New(content, mailOnly and 8 or 10, mailOnly and 5 or 7, stockTileRequest, scrollStock, true)
    pane.hint = caption(pane, "GameFontHighlightSmall", "", "BOTTOMLEFT", 16, 13)
    pane.hint:SetWidth(width - 92)
    pane.hint:SetJustifyH("LEFT")
    pane.range = caption(pane, "GameFontHighlightSmall", "", "BOTTOMRIGHT", -77, 13)
    pane.previous = button(pane, "<", 24, function() scrollStock(nil, 1) end)
    pane.previous:SetPoint("BOTTOMRIGHT", -42, 8)
    pane.next = button(pane, ">", 24, function() scrollStock(nil, -1) end)
    pane.next:SetPoint("BOTTOMRIGHT", -15, 8)
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = pane:GetName() end
    return pane
end

local function openInventoryPane(pane, mode, actorKey, anchor, location, itemFilter)
    pane.mode, pane.actorKey, pane.anchor, pane.offset = mode, actorKey, anchor, 0
    pane.location = mode == "character" and (location or preferredStorage()) or location
    pane.requestNote = nil
    pane.bankView = mode == "character" and location == "bank"
    pane.search:SetText(itemFilter or "")
    placeBeside(pane, pane:GetWidth(), anchor)
    pane:Show()
    refreshInventoryPane(pane)
end

function UI.OpenAccountStock(anchor, itemFilter)
    if not baganatorLoaded() then
        UI.OpenCharacter(nil, nil, anchor, "account", itemFilter)
        return frame
    end
    stockPane = stockPane or makeInventoryPane("FluxLogisticsStockView")
    openInventoryPane(stockPane, "account", nil, anchor, nil, itemFilter)
    return stockPane
end

function UI.OpenAllCharacterStock(actorKey, anchor, location)
    if not actorKey or not FC.Network.Snapshot().byCharacter[actorKey] then return end
    if not baganatorLoaded() then
        UI.OpenCharacter(actorKey, nil, anchor, location)
        return
    end
    stockPane = stockPane or makeInventoryPane("FluxLogisticsStockView")
    openInventoryPane(stockPane, "character", actorKey, anchor, location)
end

function UI.CloseBaganatorMail(anchor)
    if baganatorMailShown() and anchor == baganatorMail.anchor then baganatorMail:Hide() end
end

function UI.UpdateBaganatorMail(actorKey, anchor)
    if not baganatorMailShown() or anchor ~= baganatorMail.anchor then return end
    if actorKey ~= baganatorMail.actorKey then
        baganatorMail.actorKey, baganatorMail.offset = actorKey, 0
        baganatorMail.search:SetText("")
    end
    refreshInventoryPane(baganatorMail)
end

function UI.ToggleBaganatorMail(actorKey, anchor)
    if baganatorMailShown() and baganatorMail.anchor == anchor and baganatorMail.actorKey == actorKey then
        baganatorMail:Hide()
        return
    end
    if not UI.HasCharacterMail(actorKey) then return end
    baganatorMail = baganatorMail or makeInventoryPane("FluxLogisticsBaganatorMail", true)
    openInventoryPane(baganatorMail, "mail", actorKey, anchor, "mail")
end

local function refreshRosterStock()
    current.detailOffset = 0
    UI.Refresh()
end

function UI.Refresh(refreshCraftTooltip)
    if not (frame and frame:IsShown()) then return end
    local data = FC.Network.Snapshot()
    if FC.NetworkCooldownView then
        FC.NetworkCooldownView.RefreshStock(frame, craftingVisible(), frame.cooldownScope)
    end
    local header = current.bankView and L.locations.bank or L.characters
    if frame.stockHeader ~= header then
        FC.NetworkGrid.SetWindowTitle(frame, header)
        frame.stockHeader = header
    end
    local left, selected, selectedIndex = data.characters
    local filter = search:GetText():lower()
    if filter == "" then
        selected = data.byCharacter[current.characterKey]
        if selected and current.revealCharacter then
            for index, actor in ipairs(left) do
                if actor == selected then
                    selectedIndex = index
                    break
                end
            end
        end
    else
        left = {}
        for _, actor in ipairs(data.characters) do
            if actor.key:lower():find(filter, 1, true) or actor.name:lower():find(filter, 1, true) then
                left[#left + 1] = actor
                if actor.key == current.characterKey then selected, selectedIndex = actor, #left end
            end
        end
    end
    if not selected then
        selected = left[1]
        current.characterKey, current.detailOffset = selected and selected.key, 0
    elseif current.revealCharacter and selectedIndex then
        current.offset = math.max(0, selectedIndex - ROWS)
    end
    current.revealCharacter = nil
    if not current.accountStock then
        local mail = current.characterStorage == "mail" and selected and FC.Network.HasObservedMail(data, selected.key, clock())
        if not storageAvailable(current.characterStorage, data, current.bankView, mail) then
            current.characterStorage, current.detailOffset = current.bankView and "bank" or "all", 0
        end
    end

    local profession, choices
    if current.accountStock then profession, choices = professionSelection(data) end
    local right, profile, presets = displayCharacter(data, selected, profession)
    local restock = not current.accountStock and selected and current.characterStorage == "restock"
    rosterAccount.highlight:SetShown(current.accountStock == true)
    local hasProfessionPicker = paintProfessionPicker(frame, choices, profession, refreshRosterStock, INVENTORY_X + 4, -88)
    local hasPriority = paintCharacterPriority(rosterPriority, not current.accountStock and craftingVisible() and selected or nil)
    title:SetWidth(hasPriority and 277 or 425)
    local hasCraftToggle = paintCraftVisibility(rosterCraftVisibility, current.accountStock or current.characterStorage == "all")
    info:SetWidth(hasCraftToggle and 298 or 325)
    local top = current.accountStock and (hasProfessionPicker and -119 or -93) or -120
    if detail.stockTop ~= top then
        detail.stockTop = top
        detail:ClearAllPoints()
        detail:SetPoint("TOPLEFT", INVENTORY_X, top)
    end
    refreshStorageTabs(storageTabs, data, not current.accountStock and current.characterKey or nil,
        current.characterStorage or "all", current.bankView, INVENTORY_X, 71, -91)
    local hasPicker = paintPresetPicker(frame, stockSearch, current, presets, refreshRosterStock)
    local craftView = craftingVisible() and (current.accountStock or current.characterStorage == "all")
    paintInventoryMode(rosterInventoryMode, stockSortControls, stockSearch, craftView)
    stockSearch:SetWidth(restock and (hasPicker and 425 - restockPresetWidth - 5 or 425)
        or (current.accountStock and 285 or 166) - sortDirectionExtra - (craftView and inventoryModeWidth + 6 or 0))
    paintStockSort(stockSortControls, not restock)
    local rightCapacity, rightMaxOffset
    if restock then
        rosterRestock = rosterRestock or FC.NetworkRestockView.New(detail, detail:GetWidth(), detail.scrollStock)
        right = FC.NetworkRestockView.Rows(rosterRestock, right, profile)
        current.detailOffset, rightCapacity, rightMaxOffset = FC.NetworkRestockView.Page(rosterRestock, right, current.detailOffset)
    else
        rightCapacity = actorGrid.capacity
        rightMaxOffset = math.max(0, #right - rightCapacity)
        current.detailOffset = math.max(0, math.min(current.detailOffset, rightMaxOffset))
    end
    current.offset = math.max(0, math.min(current.offset, #left - ROWS))
    actorGrid:Render(restock and {} or right, current.detailOffset, nil, not restock, refreshCraftTooltip)
    if rosterRestock then
        FC.NetworkRestockView.Paint(rosterRestock, selected, profile, restock and right or nil,
            current.detailOffset, restock and rightCapacity or 0)
    end
    paintCharacters(left, current.offset, not current.accountStock and current.characterKey)
    rangeLabel(leftRange, left, current.offset, ROWS)
    for index, control in ipairs(rosterPaging) do
        control:SetShown(#left > ROWS)
        control:SetEnabled(index == 1 and current.offset > 0 or index == 2 and current.offset < #left - ROWS)
    end
    if rightMaxOffset == 0 then rightRange:SetText("")
    else rangeLabel(rightRange, right, current.detailOffset, rightCapacity) end
    for index, control in ipairs(stockPaging) do
        control:SetShown(rightMaxOffset > 0)
        control:SetEnabled(index == 1 and current.detailOffset > 0
            or index == 2 and current.detailOffset < rightMaxOffset)
    end
end

local function choose(row, mouseButton)
    local record = row.record
    if not record then return end
    if record.item then
        stockTileRequest(row, mouseButton)
    elseif record.actor then
        if mouseButton == "RightButton" then current.characterStorage = "all"
        else current.characterStorage = current.bankView and "bank" or preferredStorage() end
        current.accountStock = false
        current.characterKey, current.detailOffset = record.actor.key, 0
        stockSearch:SetText("")
        showReason()
        UI.Refresh()
    end
end

local function scroll(pane, field)
    pane:EnableMouseWheel(true)
    local function onScroll(_, delta)
        local step = 3
        if field == "detailOffset" then step = current.characterStorage == "restock" and 1 or actorGrid.columns end
        current[field] = current[field] - delta * step
        UI.Refresh()
    end
    pane:SetScript("OnMouseWheel", onScroll)
    return onScroll
end

local function make()
    if frame then return end
    frame = FC.NetworkGrid.Window("FluxLogisticsCharacters", L.characters)
    frame.cooldownScope = function() return not current.accountStock and current.characterKey or nil end
    frame:SetSize(CHARACTER_WIDTH, 480)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        refitWindow(self, CHARACTER_WIDTH)
    end)
    frame:HookScript("OnHide", function(self) self.accountItems = nil end)
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = frame:GetName() end
    search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    search:SetAutoFocus(false)
    search:SetMaxLetters(160)
    search:SetSize(ROSTER_WIDTH, 22)
    search:SetPoint("TOPLEFT", 19, -65)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    search:HookScript("OnTextChanged", function(_, byUser)
        if byUser then
            current.offset = 0
            UI.Refresh()
        end
    end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI.Refresh() end)
    rosterAccount = rosterLine(frame, function()
        current.accountStock, current.detailOffset = true, 0
        stockSearch:SetText("")
        UI.Refresh()
    end)
    rosterAccount:SetPoint("TOPLEFT", 14, -37)
    rosterAccount:SetNormalFontObject("GameFontNormal")
    rosterAccount:SetText(L.accountStock)
    rosterAccount:GetFontString():ClearAllPoints()
    rosterAccount:GetFontString():SetPoint("LEFT", 22, 0)
    rosterSeparator = frame:CreateTexture(nil, "ARTWORK")
    rosterSeparator:SetColorTexture(0.40, 0.32, 0.22, 0.6)
    rosterSeparator:SetPoint("TOPLEFT", 271, -34)
    rosterSeparator:SetPoint("BOTTOMLEFT", 271, 16)
    rosterSeparator:SetWidth(1)
    stockSearch = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    stockSearch:SetAutoFocus(false)
    stockSearch:SetMaxLetters(80)
    stockSearch:SetSize(278, 22)
    stockSearch:SetPoint("TOPLEFT", INVENTORY_X + 4, -61)
    stockSearch:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    stockSearch:SetScript("OnEnterPressed", function(self) self:ClearFocus(); UI.Refresh() end)
    stockSearch:SetScript("OnHide", function(self) self:ClearFocus() end)
    stockSearch:HookScript("OnTextChanged", function(_, byUser)
        if byUser then
            current.detailOffset = 0
            UI.Refresh()
        end
    end)
    stockSortControls = makeStockSort(frame, stockSearch, function()
        current.detailOffset = 0
        UI.Refresh()
    end)
    rosterInventoryMode = makeInventoryMode(frame, stockSearch, refreshRosterStock)
    boundFilter = createBoundFilter(frame, function()
        current.detailOffset = 0
        UI.Refresh()
    end)
    boundFilter:SetPoint("TOPLEFT", 584, -61)
    list = CreateFrame("Frame", nil, frame)
    list:SetPoint("TOPLEFT", 14, -94)
    list:SetSize(ROSTER_WIDTH + 9, ROWS * ROW_HEIGHT)
    local scrollItems = scroll(list, "offset")
    detail = CreateFrame("Frame", nil, frame)
    detail:SetPoint("TOPLEFT", INVENTORY_X, -120)
    detail:SetSize(427, 286)
    local scrollDetails = scroll(detail, "detailOffset")
    detail.scrollStock = scrollDetails
    for index = 1, ROWS do
        rows[index] = characterEntry(list, index, choose)
    end
    actorGrid = FC.NetworkGrid.New(detail, 10, 7, choose, scrollDetails, true)
    leftRange = caption(frame, "GameFontHighlightSmall", "", "BOTTOMLEFT", 15, 47)
    rightRange = caption(frame, "GameFontHighlightSmall", "", "BOTTOMRIGHT", -78, 40)
    rosterPaging, stockPaging = {}, {}
    for index, direction in ipairs({1, -1}) do
        local previous = direction == 1
        local control = button(frame, previous and "<" or ">", 24, function() scrollItems(nil, direction) end)
        control:SetPoint("BOTTOMLEFT", 143 + (index - 1) * 26, 42)
        rosterPaging[index] = control
        local stockControl = button(frame, previous and "<" or ">", 24, function() scrollDetails(nil, direction) end)
        stockControl:SetPoint("BOTTOMRIGHT", -43 + (index - 1) * 26, 34)
        stockPaging[index] = stockControl
    end
    title = caption(frame, "GameFontNormalLarge", "", "TOPLEFT", INVENTORY_X, -39)
    title:SetWidth(425)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    rosterPriority = makePriorityControl(frame, L.craftPriority, 128, refreshRosterStock, showStockMessage)
    rosterPriority:SetPoint("TOPRIGHT", -22, -31)
    rosterCraftVisibility = makeCraftVisibility(frame, refreshRosterStock)
    rosterCraftVisibility:SetPoint("BOTTOMRIGHT", -125, 8)
    summary = caption(frame, "GameFontHighlightSmall", "", "TOPLEFT", INVENTORY_X, -413)
    for _, location in ipairs(stockStorage) do
        local storage = location
        local control = storageTab(frame, storageLabel(storage), 69, function()
            inventoryPreferences(true).storageTab = storage
            current.characterStorage, current.detailOffset = storage, 0
            UI.Refresh()
        end)
        storageTabs[storage] = control
    end
    info = caption(frame, "GameFontHighlightSmall", "", "BOTTOMLEFT", INVENTORY_X, 15)
    info:SetWidth(325)
    info:SetJustifyH("LEFT")
end

function UI.Open(mode)
    if mode == "characters" then
        local registry = Baganator and Baganator.CallbackRegistry
        if registry and registry.TriggerEvent then
            registry:TriggerEvent("CharacterSelectToggle")
        elseif not baganatorLoaded() then
            local actor = FC.NetworkInventory.GetCurrentActor()
            UI.OpenCharacter(actor and actor.key)
        else UI.OpenAccountStock() end
    elseif not mode or mode == "items" then
        UI.OpenAccountStock()
    end
end

function UI.OpenCharacter(actorKey, _, anchor, location, itemFilter)
    make()
    frame:Show()
    activate(actorKey, location, itemFilter)
    if anchor ~= frame then placeBeside(frame, CHARACTER_WIDTH, anchor) end
end

function UI.OpenItem(itemID, link, itemDataRetried)
    local pane = UI.OpenAccountStock(nil, tostring(itemID))
    local tile, searchBox
    if pane == stockPane then
        tile, searchBox = pane.grid.tiles[1], pane.search
    else
        tile, searchBox = actorGrid.tiles[1], stockSearch
    end
    if not link then return true end
    local anchor = tile and tile:IsShown() and tile.record and tile.record.item
        and tile.record.item.itemID == itemID and tile or searchBox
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
    return frame and frame:IsShown()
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
    local useNative = not baganatorLoaded()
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
                    if bag.fluxLogisticsCharacters:IsVisible() then openFromBag(bag, combined) end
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
            bag.fluxLogisticsCharacters:SetShown(show)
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

local refreshPending, refreshMailControls, refreshCatalogTooltip
local function stockPaneShown()
    return stockPane and stockPane:IsShown()
end

function UI.RefreshCraftPrices()
    if UI.IsShown() and actorGrid then actorGrid:RefreshCraftPrices() end
    if stockPaneShown() then stockPane.grid:RefreshCraftPrices() end
end

local function deferRefresh()
    local picker = FC.NetworkQuantity
    if refreshPending or not (UI.IsShown() or baganatorMailShown() or stockPaneShown() or refreshMailControls
        or picker and picker.IsShown()) then return end
    local function update()
        refreshPending = nil
        local refreshCraftTooltip = refreshCatalogTooltip
        refreshCatalogTooltip = nil
        if refreshMailControls then
            refreshMailControls = nil
            if baganatorLoaded() then
                local bridge = FC.NetworkBaganator
                if bridge and bridge.RefreshMail then bridge.RefreshMail() end
            else attachNativeBags() end
        end
        UI.Refresh(refreshCraftTooltip)
        refreshInventoryPane(baganatorMail)
        refreshInventoryPane(stockPane, refreshCraftTooltip)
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
    if event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
        if frame then refitWindow(frame, CHARACTER_WIDTH) end
        if baganatorMailShown() then refitWindow(baganatorMail, baganatorMail:GetWidth()) end
        if stockPaneShown() then refitWindow(stockPane, stockPane:GetWidth()) end
        return
    end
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
    if event == "PLAYER_LOGIN" or event == "ADDON_LOADED" and arg == "_FluxUI" then
        publishMailStorageRelays()
    end
    if event == "PLAYER_LOGIN" or event == "ADDON_LOADED"
        and (arg == "Baganator" or arg == "Blizzard_ContainerUI" or arg == "Blizzard_UIPanels_Game" or arg == "_FluxUI") then
        if C_Timer and C_Timer.After then C_Timer.After(0, attachBaganator) else attachBaganator() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        local restock = UI.IsShown() and current.characterStorage == "restock"
            or stockPaneShown() and stockPane.location == "restock"
        if FC.Network.InvalidateItem(arg) or restock then deferRefresh() end
    elseif event ~= "ADDON_LOADED" then deferRefresh()
    end
end)

if FC.On then
    FC:On("READY", function() deferMailFollowup() end)
    FC:On("CRAFTING_PREFERENCES_CHANGED", UI.RefreshCraftPreferences)
    FC:On("RESTOCK_POLICY_CHANGED", UI.RefreshCraftPrices)
    FC:On("INVENTORY_CHANGED", function(_, _, context)
        local regions = context and context.regions
        if not regions or regions.mail then refreshMailControls = true end
        deferRefresh()
        if not regions or regions.bags or regions.bank or regions.warband or regions.mail then deferMailFollowup() end
    end)
    FC:On("CATALOG_CHANGED", function()
        if UI.IsShown() or stockPaneShown() then refreshCatalogTooltip = true end
        deferRefresh()
    end)
    FC:On("MAIL_STORAGE_STOCK_CHANGED", deferRefresh)
    FC:On("NETWORK_ORDERS_CHANGED", function()
        deferRefresh()
        deferMailFollowup()
    end)
end
