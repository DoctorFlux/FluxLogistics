local _, FC = ...
local Integration = {}
FC.NetworkBaganator = Integration

local attached
local hooked = setmetatable({}, {__mode = "k"})
local badges = setmetatable({}, {__mode = "k"})
local mailHosts = setmetatable({}, {__mode = "k"})
local characterLists = setmetatable({}, {__mode = "k"})
local characterRows = setmetatable({}, {__mode = "k"})
local combatRefresh
local refreshQueued, waitingForView

local function isPublicString(value)
    return not (issecretvalue and issecretvalue(value)) and type(value) == "string" and value ~= ""
end

local function hasMethod(frame, mixin, method)
    local definition = _G[mixin]
    return definition and type(definition[method]) == "function" and frame[method] == definition[method]
end

local function isCached(button)
    return hasMethod(button, "BaganatorRetailCachedItemButtonMixin", "SetItemDetails")
        or hasMethod(button, "BaganatorClassicCachedItemButtonMixin", "SetItemDetails")
        or hasMethod(button, "BaganatorRetailCachedItemButtonMixin", "OnClick")
        or hasMethod(button, "BaganatorClassicCachedItemButtonMixin", "OnClick")
end

local function isBackpack(frame)
    return mailHosts[frame] ~= nil
        or hasMethod(frame, "BaganatorSingleViewBackpackViewMixin", "UpdateForCharacter")
        or hasMethod(frame, "BaganatorCategoryViewBackpackViewMixin", "UpdateForCharacter")
        or hasMethod(frame, "BaganatorItemViewCommonBackpackViewMixin", "UpdateForCharacter")
end

local function actorFor(providerKey)
    local inventory = FC.NetworkInventory
    if not isPublicString(providerKey) or not inventory or not inventory.GetActorByProviderKey then return end
    local actor = inventory.GetActorByProviderKey(providerKey)
    if actor and actor.scopeVerified == true then return actor end
end

local function sourceOf(button)
    if not button:IsVisible() then return end
    local parent = button:GetParent()
    for _ = 1, 20 do
        if not parent then return end
        local outer = parent:GetParent()
        local location
        if isBackpack(parent) then
            location = "bags"
        elseif outer and outer.currentTab == parent and hasMethod(outer, "BaganatorItemViewCommonBankViewMixin", "GetBankType") then
            if outer.Character == parent then location = "bank" end
            if outer.Warband == parent and parent.isLive ~= true and FC.NetworkInventory.HasWarband
                and FC.NetworkInventory.HasWarband() then return "warband" end
        end
        if location then
            local owner = parent.lastCharacter
            -- Baganator leaves cached bank live state unset until a native bank visit.
            if parent.isLive ~= true and isPublicString(owner) and parent.liveCharacter ~= owner then
                return "bags-bank", owner
            end
            return
        end
        parent = outer
    end
end

local function itemID(button)
    local details = button.BGR
    if not details then return end
    local link, id = details.itemLink, details.itemID
    if isPublicString(link) then
        id = tonumber(link:match("|Hitem:(%d+)[:|]") or link:match("^item:(%d+):") or link:match("^item:(%d+)$"))
    elseif issecretvalue and issecretvalue(id) or type(id) ~= "number" then
        return
    end
    if id and id > 0 and id < math.huge and id % 1 == 0 then return id end
end

local function activeChat()
    local read = ChatFrameUtil and ChatFrameUtil.GetActiveWindow or ChatEdit_GetActiveWindow
    return read and read()
end

local function requestedCount(button, id, stockBySource)
    local orders = FC.NetworkOrders
    if not orders or not orders.GetRequestedStock then return end
    local location, providerKey = sourceOf(button)
    if not location then return end
    id = id or itemID(button)
    if not id then return end
    local source = providerKey or 0 -- Warband has no character provider key.
    local counts = stockBySource and stockBySource[source]
    if counts == nil then
        local actor = actorFor(providerKey)
        counts = orders.GetRequestedStock(actor and actor.key, location)
        if stockBySource then stockBySource[source] = counts or false end
    end
    return counts and counts[id]
end

local function refreshBadge(button, id, stockBySource)
    local quantity = requestedCount(button, id, stockBySource)
    local badge = badges[button]
    if quantity and quantity > 0 then
        local layer = button.widgetContainer or button
        if not badge and layer.CreateFontString then
            badge = layer:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
            badge:SetPoint("TOPRIGHT", button, "TOPRIGHT", -2, -2)
            if badge.SetDrawLayer then badge:SetDrawLayer("OVERLAY", 7) end
            badge:SetTextColor(1, 0.82, 0)
            badges[button] = badge
        end
        if badge then badge:SetText(tostring(quantity)); badge:Show() end
    elseif badge then badge:Hide() end
end

local function refreshButtonBadge(button)
    refreshBadge(button)
end

local function click(button, mouseButton, down)
    if down or (mouseButton ~= "LeftButton" and mouseButton ~= "RightButton")
        or IsAltKeyDown and IsAltKeyDown() or IsControlKeyDown and IsControlKeyDown()
        or InCombatLockdown and InCombatLockdown() or activeChat() then return end
    local shift = IsShiftKeyDown and IsShiftKeyDown()
    if shift and mouseButton == "RightButton" then return end
    local id = itemID(button)
    if not id then return end
    local location, providerKey = sourceOf(button)
    local ui = FC.NetworkUI
    local actor = location == "warband" and FC.NetworkInventory.GetCurrentActor() or actorFor(providerKey)
    if not actor or location ~= "warband" and actor.currentlyActive == true or not ui then return end
    local bound = button.BGR.isBound
    if issecretvalue and issecretvalue(bound) then return end
    if shift then
        if ui.OpenStockRequest then ui.OpenStockRequest(id, actor.key, location, button, bound) end
    elseif ui.ClickStockRequest then
        ui.ClickStockRequest(id, actor.key, location, mouseButton, bound)
    end
end

local function showHint(button)
    local tooltip = GameTooltip
    if not (tooltip and tooltip.IsOwned and tooltip:IsOwned(button) and itemID(button) and sourceOf(button)) then return end
    local locale = FC.L and FC.L.network
    if locale then
        local bound, network = button.BGR.isBound, FC.Network
        if not (issecretvalue and issecretvalue(bound))
            and not (network and network.CanRequestItem and network.CanRequestItem(itemID(button), bound, true) == false) then
            tooltip:AddLine(locale.baganatorRequestHint, 1, 0.82, 0)
        end
        local count = requestedCount(button)
        if count and count > 0 then tooltip:AddLine(locale.stockRequestQuantity:format(count), 1, 0.82, 0) end
    end
    tooltip:Show()
end

local function frameNumber(frame, method)
    local read = frame and frame[method]
    local value = type(read) == "function" and read(frame)
    if type(value) == "number" and not (issecretvalue and issecretvalue(value)) then return value end
end

local function mailLabel()
    local locale = FC.L and FC.L.network
    return locale and locale.locations and locale.locations.mail or "Mail"
end

local function hasMail(ui, actorKey)
    return actorKey and ui and ui.HasCharacterMail and ui.HasCharacterMail(actorKey) == true
end

local function closeMail(backpack)
    local ui = FC.NetworkUI
    if ui and ui.CloseBaganatorMail then ui.CloseBaganatorMail(backpack) end
end

local function newMailButton(backpack)
    local button = CreateFrame("Button", nil, backpack, "UIPanelButtonTemplate")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\INV_Letter_15")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon:SetPoint("TOPLEFT", 4, -3)
    icon:SetPoint("BOTTOMRIGHT", -4, 3)
    button:SetScript("OnClick", function()
        if InCombatLockdown and InCombatLockdown() or not backpack:IsVisible() then return end
        local actor, ui = actorFor(backpack.lastCharacter), FC.NetworkUI
        if actor and hasMail(ui, actor.key) and ui.ToggleBaganatorMail then
            ui.ToggleBaganatorMail(actor.key, backpack)
        end
    end)
    button:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(mailLabel())
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    button:Hide()
    return button
end

local function anchorMailButton(button, point, relative, opposite, x, y)
    if frameNumber(button, "GetNumPoints") == 1 and button.GetPoint then
        local current, parent, relativePoint, offsetX, offsetY = button:GetPoint(1)
        if not (issecretvalue and (issecretvalue(current) or issecretvalue(parent) or issecretvalue(relativePoint)
            or issecretvalue(offsetX) or issecretvalue(offsetY))) and current == point and parent == relative
            and relativePoint == opposite and offsetX == x and offsetY == y then return end
    end
    button:ClearAllPoints()
    button:SetPoint(point, relative, opposite, x, y)
end

local function positionMailButton(backpack, button)
    local manager = backpack.ButtonsManager
    local left = manager and manager.active and manager.active.topLeft
    local neighbor = type(left) == "table" and left[#left]
    local edge = frameNumber(neighbor, "GetRight")
    local center, backpackWidth = frameNumber(backpack, "GetCenter"), frameNumber(backpack, "GetWidth")
    if not edge or not center or not backpackWidth then return false end
    local size = frameNumber(neighbor, "GetHeight") or 20
    local width = frameNumber(neighbor, "GetWidth") or size
    local title = backpack.TitleContainer and backpack.TitleContainer.TitleText or backpack.TitleText
    local titleWidth = frameNumber(title, "GetStringWidth") or math.min(backpackWidth / 2, 200)
    local titleLeft = (frameNumber(title, "GetCenter") or center) - titleWidth / 2
    if edge + width + 4 <= titleLeft then
        anchorMailButton(button, "LEFT", neighbor, "RIGHT", 2, 0)
    else
        -- Narrow backpacks can still host an adjacent control without covering the title.
        local leftEdge, rightEdge = frameNumber(backpack, "GetLeft"), frameNumber(backpack, "GetRight")
        local screenLeft, screenRight = frameNumber(UIParent, "GetLeft"), frameNumber(UIParent, "GetRight")
        local scale, screenScale = frameNumber(backpack, "GetEffectiveScale"), frameNumber(UIParent, "GetEffectiveScale")
        if not (leftEdge and rightEdge and screenLeft and screenRight and scale and screenScale and screenScale > 0) then
            button:ClearAllPoints()
            return false
        end
        local offset = (frameNumber(neighbor, "GetTop") or 0) - (frameNumber(backpack, "GetTop") or 0)
        local ratio = scale / screenScale
        if (rightEdge + width + 2) * ratio <= screenRight then
            anchorMailButton(button, "TOPLEFT", backpack, "TOPRIGHT", 2, offset)
        elseif (leftEdge - width - 2) * ratio >= screenLeft then
            anchorMailButton(button, "TOPRIGHT", backpack, "TOPLEFT", -2, offset)
        else
            button:ClearAllPoints()
            return false
        end
    end
    if frameNumber(button, "GetWidth") ~= width or frameNumber(button, "GetHeight") ~= size then
        button:SetSize(width, size)
    end
    local level = (frameNumber(neighbor, "GetFrameLevel") or backpack:GetFrameLevel()) + 1
    if frameNumber(button, "GetFrameLevel") ~= level then button:SetFrameLevel(level) end
    return true
end

local refreshMailHosts, refreshCharacterLists
local function refreshAfterCombat()
    if not combatRefresh then
        combatRefresh = CreateFrame("Frame")
        combatRefresh:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_REGEN_ENABLED")
            refreshMailHosts()
            refreshCharacterLists()
        end)
    end
    combatRefresh:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local function refreshMailHost(backpack)
    local state = mailHosts[backpack]
    if not state or not backpack:IsVisible() then return end
    if InCombatLockdown and InCombatLockdown() then
        refreshAfterCombat()
        return
    end

    local providerKey, ui = backpack.lastCharacter, FC.NetworkUI
    if not isPublicString(providerKey) then providerKey = nil end
    local actorKey = state.actorKey
    if providerKey ~= state.providerKey or not actorKey then
        local actor = actorFor(providerKey)
        actorKey, state.providerKey = actor and actor.key, providerKey
    end
    local visibleMail = hasMail(ui, actorKey)
    if visibleMail then
        if (actorKey ~= state.actorKey or not state.visibleMail) and ui.UpdateBaganatorMail then
            ui.UpdateBaganatorMail(actorKey, backpack)
        end
        if not state.button then state.button = newMailButton(backpack) end
    elseif state.visibleMail or actorKey ~= state.actorKey then
        closeMail(backpack)
    end
    state.actorKey, state.visibleMail = actorKey, visibleMail
    if state.button then state.button:SetShown(visibleMail == true and positionMailButton(backpack, state.button)) end
end

function refreshMailHosts()
    for backpack in pairs(mailHosts) do refreshMailHost(backpack) end
end

function Integration.RefreshMail()
    refreshMailHosts()
end

local function addMailHost(details)
    local backpack = details.region
    if details.regionType ~= "ButtonFrame" or type(details.tags) ~= "table"
        or not backpack or mailHosts[backpack] or type(backpack.HookScript) ~= "function"
        or type(backpack.IsVisible) ~= "function" or type(CreateFrame) ~= "function" then return end
    local isBackpackRegion
    for _, tag in ipairs(details.tags) do
        if tag == "backpack" then isBackpackRegion = true; break end
    end
    if not isBackpackRegion or not isBackpack(backpack) then return end
    mailHosts[backpack] = {}
    backpack:HookScript("OnShow", refreshMailHost)
    backpack:HookScript("OnSizeChanged", refreshMailHost)
    backpack:HookScript("OnDragStop", refreshMailHost)
    backpack:HookScript("OnHide", function(self)
        mailHosts[self].actorKey, mailHosts[self].visibleMail = nil, nil
        closeMail(self)
    end)
    if hooksecurefunc then
        hooksecurefunc(backpack, "UpdateForCharacter", function(self)
            local state = mailHosts[self]
            local key = self.lastCharacter
            if not isPublicString(key) or not state.actorKey or state.providerKey ~= key then refreshMailHost(self) end
        end)
    end
    refreshMailHost(backpack)
end

local function characterMouseDown(row, mouseButton)
    if mouseButton ~= "RightButton" then return end
    characterRows[row].down = isPublicString(row.fullName) and row.fullName or nil
end

local function characterMouseUp(row, mouseButton)
    if mouseButton ~= "RightButton" then return end
    local state, providerKey = characterRows[row], row.fullName
    local down = state.down
    state.down = nil
    if not row:IsVisible() or row.IsMouseOver and not row:IsMouseOver() or not isPublicString(providerKey) or providerKey ~= down
        or InCombatLockdown and InCombatLockdown() then return end
    local actor, ui = actorFor(providerKey), FC.NetworkUI
    if actor and ui and ui.OpenAllCharacterStock then ui.OpenAllCharacterStock(actor.key, state.panel) end
end

local function refreshCharacterRow(row)
    local state = characterRows[row]
    local disabled = row.IsEnabled and not row:IsEnabled()
    if InCombatLockdown and InCombatLockdown() then
        if disabled and not state.mouse then refreshAfterCombat() end
        return
    end
    if disabled and not state.mouse then
        -- Baganator disables the selected row, so its normal mouse scripts
        -- cannot run. An ordinary child accepts right-click until that row
        -- becomes selectable again.
        local mouse = CreateFrame("Frame", nil, row)
        mouse:SetAllPoints()
        mouse:EnableMouse(true)
        if mouse.SetPropagateMouseMotion then mouse:SetPropagateMouseMotion(true) end
        mouse:SetScript("OnMouseDown", function(_, button) characterMouseDown(row, button) end)
        mouse:SetScript("OnMouseUp", function(_, button) characterMouseUp(row, button) end)
        state.mouse = mouse
    end
    if state.mouse then state.mouse:SetShown(disabled == true) end
end

local function hookCharacterRow(panel, row)
    if not row or not row.HookScript or not row.IsVisible or row.IsProtected and row:IsProtected() then return end
    if not characterRows[row] then
        characterRows[row] = {panel = panel}
        row:HookScript("OnMouseDown", characterMouseDown)
        row:HookScript("OnMouseUp", characterMouseUp)
        row:HookScript("OnEnable", refreshCharacterRow)
        row:HookScript("OnDisable", refreshCharacterRow)
        row:HookScript("OnHide", function(self) characterRows[self].down = nil end)
    end
    refreshCharacterRow(row)
end

local function setupCharacterList(panel)
    if not panel:IsVisible() then return end
    if InCombatLockdown and InCombatLockdown() then refreshAfterCombat(); return end
    local state, scrollBox = characterLists[panel], panel.ScrollBox
    if not state.button then
        local locale = FC.L and FC.L.network
        local button = CreateFrame("Button", nil, panel)
        button:SetHeight(20)
        button:SetPoint("TOPLEFT", panel.SearchBox, "BOTTOMLEFT", 0, -4)
        button:SetPoint("TOPRIGHT", panel.SearchBox, "BOTTOMRIGHT", 0, -4)
        if button.SetHighlightAtlas then button:SetHighlightAtlas("search-highlight") end
        button:SetNormalFontObject(GameFontHighlight)
        button:SetText(locale and locale.accountStock or "Account stock")
        local label = button:GetFontString()
        label:ClearAllPoints()
        label:SetPoint("LEFT", 8, 0)
        label:SetPoint("RIGHT", -8, 0)
        label:SetJustifyH("LEFT")
        button:SetScript("OnClick", function()
            local ui = FC.NetworkUI
            if ui and ui.OpenAccountStock and not (InCombatLockdown and InCombatLockdown()) then
                ui.OpenAccountStock(panel)
            end
        end)
        state.button = button

        local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -4)
        hint:SetPoint("TOPRIGHT", button, "BOTTOMRIGHT", 0, -4)
        hint:SetText(locale and locale.baganatorCharacterStockHint or "Right-click a character for all storage.")
        panel.ScrollBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -95)
        scrollBox:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -90)
        if ScrollUtil and ScrollUtil.AddInitializedFrameCallback then
            ScrollUtil.AddInitializedFrameCallback(scrollBox, function(_, row) hookCharacterRow(panel, row) end, panel)
        elseif hooksecurefunc and scrollBox.Update then
            hooksecurefunc(scrollBox, "Update", function()
                for _, row in ipairs(scrollBox:GetFrames()) do hookCharacterRow(panel, row) end
            end)
        end
    end
    for _, row in ipairs(scrollBox:GetFrames()) do hookCharacterRow(panel, row) end
end

function refreshCharacterLists()
    for panel in pairs(characterLists) do setupCharacterList(panel) end
end

local function addCharacterList(details)
    local panel = details.region
    if details.regionType ~= "ButtonFrame" or characterLists[panel] or not panel.SearchBox
        or not panel.ScrollBox or not panel.ScrollBox.GetFrames or not panel.ScrollBar or not panel.ManageCharactersButton
        or not panel.HookScript or not panel.IsVisible or not CreateFrame then return end
    if not hasMethod(panel, "BaganatorCharacterSelectMixin", "UpdateList") then
        local name = panel.GetName and panel:GetName()
        if not isPublicString(name) or not name:find("^Baganator_CharacterSelectFrame") then return end
    end
    characterLists[panel] = {}
    panel:HookScript("OnShow", setupCharacterList)
    setupCharacterList(panel)
end

local function hookFrame(details)
    if type(details) ~= "table" then return end
    local button = details.region
    if type(button) ~= "table" and type(button) ~= "userdata" then return end
    addMailHost(details)
    addCharacterList(details)
    if not button or hooked[button] or type(button.HookScript) ~= "function"
        or not button.GetParent or not button.IsVisible or not isCached(button)
        or button.IsProtected and button:IsProtected() then return end
    hooked[button] = true
    if button.RegisterForClicks then button:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    button:HookScript("OnClick", click)
    button:HookScript("OnShow", refreshButtonBadge)
    if hooksecurefunc and type(button.UpdateTooltip) == "function" then
        hooksecurefunc(button, "UpdateTooltip", showHint)
    else
        button:HookScript("OnEnter", showHint)
    end
    if hooksecurefunc then hooksecurefunc(button, "SetItemDetails", refreshButtonBadge) end
    refreshBadge(button)
end

local function refreshBadges(item)
    local stockBySource = {}
    for button in pairs(hooked) do
        if button:IsVisible() and (not item or itemID(button) == item) then
            refreshBadge(button, item, stockBySource)
        end
    end
end

local function deferViewRefresh()
    if refreshQueued then return end
    refreshQueued = true
    local function update()
        refreshQueued = nil
        refreshBadges()
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, update) else update() end
end

if not FC.disabled and FC.On then
    FC:On("NETWORK_ORDERS_CHANGED", function(_, id)
        if not attached then return end
        local orders = FC.NetworkOrders
        local order = id and orders.Get and orders.Get(id)
        refreshBadges(order and order.itemID)
    end)
end

function Integration.Attach()
    if attached then return true end
    local skins = Baganator and Baganator.API and Baganator.API.Skins
    if not (skins and type(skins.GetAllFrames) == "function" and type(skins.RegisterListener) == "function") then
        return false
    end
    attached = true
    local registry = Baganator.CallbackRegistry
    if registry and type(registry.RegisterCallback) == "function" then
        registry:RegisterCallback("SetButtonsShown", refreshMailHosts)
        registry:RegisterCallback("CharacterSelect", function()
            waitingForView = true
            deferViewRefresh()
        end)
        registry:RegisterCallback("BankViewChanged", deferViewRefresh)
        registry:RegisterCallback("ViewComplete", function()
            if not waitingForView then return end
            waitingForView = nil
            deferViewRefresh()
        end)
    end
    skins.RegisterListener(hookFrame)
    local frames = skins.GetAllFrames()
    if type(frames) == "table" then
        for _, details in ipairs(frames) do hookFrame(details) end
    end
    return true
end
