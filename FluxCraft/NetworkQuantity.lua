local _, FC = ...

local Quantity = {}
FC.NetworkQuantity = Quantity
if FC.disabled and FC.enchantingTarget ~= "retail" then return end

local active, fallback
local watchedAnchors = setmetatable({}, {__mode = "k"})

local function whole(value)
    if issecretvalue and issecretvalue(value) then return end
    local number = tonumber(value)
    if number and number >= 1 and number < math.huge and number % 1 == 0 then return number end
end

local function maximum(options)
    return whole(options.getMaximum()) or 0
end

local function itemStack(itemID)
    local compat = _G.FluxBuyEmAllCompat
    if itemID and compat and compat.GetPurchasableBagSpace then
        local room, stack = compat.GetPurchasableBagSpace(itemID)
        stack = whole(stack)
        if stack then return stack, (whole(room) or 0) % stack end
    end
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    return itemID and info and whole(select(8, info(itemID))) or 1, 0
end

local function submitRequest(session, count)
    if active ~= session then return false end
    local limit = maximum(session.options)
    count = whole(count)
    if not count or count > limit then
        Quantity.Refresh()
        return false
    end
    local accepted = session.options.submit(count)
    if accepted and active == session then active = nil end
    return accepted
end

local function addButton(parent, label, width, click)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(width, 22)
    control:SetText(label)
    control:SetScript("OnClick", click)
    return control
end

local function buildFallback()
    local panel = FC.NetworkGrid.Window("FluxLogisticsStockRequest", "")
    panel:SetSize(232, 118)
    panel:SetFrameStrata("FULLSCREEN_DIALOG")
    panel:SetClampedToScreen(true)
    local input = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    input:SetAutoFocus(false)
    input:SetNumeric(true)
    input:SetMaxLetters(12)
    input:SetSize(72, 22)
    input:SetPoint("TOP", 0, -29)
    panel.input = input
    local function setCount(count)
        local limit = active and maximum(active.options) or 0
        if limit < 1 then
            panel:Hide()
        else
            input:SetText(tostring(math.max(1, math.min(count, limit))))
        end
    end
    local function currentCount()
        return whole(input:GetText()) or 1
    end
    local function change(delta)
        setCount(currentCount() + delta)
    end
    local function submit()
        local session = active
        if session and session == panel.request and session.accept(input:GetText()) and panel.request == session then
            panel:Hide()
        end
    end
    addButton(panel, "‹", 24, function() change(-1) end):SetPoint("RIGHT", input, "LEFT", -4, 0)
    addButton(panel, "›", 24, function() change(1) end):SetPoint("LEFT", input, "RIGHT", 4, 0)
    local stack = addButton(panel, BUYEMALL_STACK or "Stack", 86, function(_, mouse)
        if not active then return end
        local count, increment = currentCount(), active.stack
        if mouse == "RightButton" then change(-increment)
        else
            local at = active.partial ~= 0 and active.partial or increment
            local step = at - count % increment
            change(step ~= 0 and step or increment)
        end
    end)
    stack:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    stack:SetPoint("TOPRIGHT", panel, "TOP", -3, -55)
    addButton(panel, BUYEMALL_MAX or FC.L.network.maximum, 86, function()
        if active then setCount(maximum(active.options)) end
    end):SetPoint("TOPLEFT", panel, "TOP", 3, -55)
    addButton(panel, OKAY or "OK", 86, submit):SetPoint("BOTTOMRIGHT", panel, "BOTTOM", -3, 10)
    addButton(panel, CANCEL or FC.L.network.cancel, 86, function() panel:Hide() end)
        :SetPoint("BOTTOMLEFT", panel, "BOTTOM", 3, 10)
    input:SetScript("OnEnterPressed", submit)
    input:SetScript("OnEscapePressed", function() panel:Hide() end)
    input:SetScript("OnArrowPressed", function(_, key)
        if key == "LEFT" or key == "DOWN" then change(-1)
        elseif key == "RIGHT" or key == "UP" then change(1) end
    end)
    panel:HookScript("OnHide", function()
        if active == panel.request then active = nil end
        panel.request = nil
        input:ClearFocus()
    end)
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = panel:GetName() end
    return panel
end

function Quantity.IsShown()
    if not active then return false end
    if active.owner then return active.owner:IsQuantityRequestOpen(active.accept) end
    return fallback ~= nil and active == fallback.request and fallback:IsShown()
end

function Quantity.Close()
    local session = active
    if not session then return end
    active = nil
    if session.owner then
        if session.owner:IsQuantityRequestOpen(session.accept) then
            session.owner:RefreshQuantityRequest(session.accept, 0)
        end
    elseif fallback and fallback.request == session then
        fallback:Hide()
    end
end

function Quantity.Refresh()
    if not Quantity.IsShown() then
        active = nil
        return
    end
    local session = active
    local limit = maximum(session.options)
    if limit < 1 then
        Quantity.Close()
    elseif session.owner then
        session.owner:RefreshQuantityRequest(session.accept, limit)
    else
        local count = whole(fallback.input:GetText())
        if count and count > limit then fallback.input:SetText(tostring(limit)) end
    end
end

function Quantity.Open(anchor, options)
    if type(options) ~= "table" or type(options.getMaximum) ~= "function" or type(options.submit) ~= "function" then
        return false
    end
    local limit = maximum(options)
    if limit < 1 then return false end
    Quantity.Close()
    local stack, partial = itemStack(options.itemID)
    local session = {options = options, stack = stack, partial = partial, anchor = anchor}
    session.accept = function(count) return submitRequest(session, count) end
    active = session
    if anchor and anchor.HookScript and not watchedAnchors[anchor] then
        watchedAnchors[anchor] = true
        anchor:HookScript("OnHide", function(self)
            if active and active.anchor == self then Quantity.Close() end
        end)
    end
    local owner = _G.FluxBuyEmAll
    local initial = math.min(whole(options.initial) or 1, limit)
    if owner and owner.OpenQuantityRequest and owner.IsQuantityRequestOpen and owner.RefreshQuantityRequest then
        session.owner = owner
        if owner:OpenQuantityRequest(anchor, limit, stack, session.accept, initial, partial) then return true end
        session.owner = nil
    end
    fallback = fallback or buildFallback()
    fallback.request = session
    FC.NetworkGrid.SetWindowTitle(fallback, options.title or "")
    fallback:ClearAllPoints()
    if anchor then fallback:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 0)
    else fallback:SetPoint("CENTER") end
    fallback.input:SetText(tostring(initial))
    fallback:Show()
    fallback.input:SetFocus()
    fallback.input:HighlightText()
    return true
end
