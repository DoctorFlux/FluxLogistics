local _, FC = ...
if FC.disabled then return end

local visible = {}
local hooked
local redrawing

local function paintRow(prefix, button, index, selected)
    local package, stationery, sender, subject, money, cod, days, items, read, _, _, _, gm, quantity, item =
        GetInboxHeaderInfo(index)
    local icon = _G[prefix .. "ButtonIcon"]
    local senderText = _G[prefix .. "Sender"]
    local subjectText = _G[prefix .. "Subject"]
    local expires = _G[prefix .. "ExpireTime"]
    local slot = _G[prefix .. "ButtonSlot"]

    button.index, button.hasItem, button.itemCount = index, items, items
    button.money = money and money > 0 and money or nil
    button.cod = cod and cod > 0 and cod or nil
    _G[prefix .. "ButtonCOD"]:SetShown(button.cod ~= nil)
    _G[prefix .. "ButtonCODBackground"]:SetShown(button.cod ~= nil)
    SetItemButtonCount(button, quantity)
    if quantity and item then
        local getItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        SetItemButtonQuality(button, select(3, getItemInfo(item)), item)
    else
        if button.IconBorder then button.IconBorder:Hide() end
        if button.IconOverlay then button.IconOverlay:Hide() end
        if button.ProfessionQualityOverlay then button.ProfessionQualityOverlay:Hide() end
    end
    icon:SetTexture(not gm and package or stationery)
    if SetDesaturation then
        SetDesaturation(icon, read == true)
    else
        icon:SetDesaturated(read == true)
    end
    senderText:SetText(sender or UNKNOWN)
    subjectText:SetText(subject)
    if read then
        senderText:SetTextColor(0.75, 0.75, 0.75)
        subjectText:SetTextColor(0.75, 0.75, 0.75)
        slot:SetVertexColor(0.5, 0.5, 0.5)
        if button.IconBorder then button.IconBorder:SetVertexColor(0.5, 0.5, 0.5) end
    else
        senderText:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
        subjectText:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b)
        slot:SetVertexColor(1, 0.82, 0)
    end
    if days and days >= 1 then
        expires:SetText(GREEN_FONT_COLOR_CODE .. string.format(DAYS_ABBR, math.floor(days)) .. " " .. FONT_COLOR_CODE_CLOSE)
    elseif days then
        expires:SetText(RED_FONT_COLOR_CODE .. SecondsToTime(math.floor(days * 86400)) .. FONT_COLOR_CODE_CLOSE)
    else
        expires:SetText("")
    end
    expires.tooltip = InboxItemCanDelete(index) and TIME_UNTIL_DELETED or TIME_UNTIL_RETURNED
    expires:Show()
    button:SetChecked(selected)
    if selected and OpenMailFrame then
        if OpenMailFrame.SetPortraitToAsset then
            OpenMailFrame:SetPortraitToAsset(stationery)
        elseif OpenMailFramePortrait then
            OpenMailFramePortrait:SetTexture(stationery)
        end
    end
    button:Show()
end

local function filterInbox()
    local inbox = InboxFrame
    local isStorage = _G.FluxLogistics_IsStorageMail
    if redrawing or not inbox or not isStorage or not MailFrame:IsShown() then return end

    local count = GetInboxNumItems() or 0
    local length, openStorage = 0, false
    for index = 1, count do
        if isStorage(index) then
            if inbox.openMailID == index then openStorage = true end
        else
            length = length + 1
            visible[length] = index
        end
    end
    local rows = INBOXITEMS_TO_DISPLAY
    local page = inbox.pageNum or 1
    local lastPage = math.max(1, math.ceil(length / rows))
    if length == count and page <= lastPage then return end
    page = math.min(page, lastPage)
    inbox.pageNum = page
    local offset = (page - 1) * rows
    local refreshSelection = FluxUI_RefreshMailSelectionRows
    local refreshExpiry = FluxUI_RefreshMailDoNotWantRows
    for row = 1, rows do
        local prefix = "MailItem" .. row
        local button = _G[prefix .. "Button"]
        local position = offset + row
        local index = position <= length and visible[position]
        if not index then
            button.index, button.hasItem, button.itemCount, button.money, button.cod = nil, nil, nil, nil, nil
            button:SetChecked(false)
            button:Hide()
            _G[prefix .. "Sender"]:SetText("")
            _G[prefix .. "Subject"]:SetText("")
            _G[prefix .. "ExpireTime"]:Hide()
        elseif button.index ~= index or not button:IsShown() then
            paintRow(prefix, button, index, inbox.openMailID == index)
        end
        -- Older FluxUI controls use raw page offsets. Hide any that would target a different mail.
        if not refreshSelection then
            local checkbox = _G["FluxMailSelect" .. row]
            if checkbox and (not index or checkbox.mailIndex ~= index) then checkbox:Hide() end
        end
        if not refreshExpiry and index ~= position then
            local action = _G["FluxMailExpiryAction" .. row]
            if action then action:Hide() end
        end
    end
    local prev = inbox.PrevPageButton or InboxPrevPageButton
    local nextPage = inbox.NextPageButton or InboxNextPageButton
    if prev then prev:SetEnabled(page > 1) end
    if nextPage then nextPage:SetEnabled(page < lastPage) end
    if inbox.PageTurnIndicatorLeft then inbox.PageTurnIndicatorLeft:SetEnabled(page > 1) end
    if inbox.PageTurnIndicatorRight then inbox.PageTurnIndicatorRight:SetEnabled(page < lastPage) end
    if openStorage then
        inbox.openMailID = nil
        if OpenMailFrame and OpenMailFrame:IsShown() then
            redrawing = true
            HideUIPanel(OpenMailFrame)
            redrawing = nil
            -- The native close handler has just redrawn the raw list.
            filterInbox()
            return
        end
    end
    -- Companion controls use the final row indexes after Blizzard and this filter finish.
    if type(refreshSelection) == "function" then refreshSelection() end
    if type(refreshExpiry) == "function" then refreshExpiry() end
end

local function install()
    if hooked or not InboxFrame or not hooksecurefunc then return end
    if type(InboxFrame.Update) == "function" then
        hooksecurefunc(InboxFrame, "Update", filterInbox)
    elseif type(InboxFrame_Update) == "function" then
        hooksecurefunc("InboxFrame_Update", filterInbox)
    else
        return
    end
    hooked = true
    filterInbox()
end

local events = CreateFrame("Frame")
events:RegisterEvent("MAIL_SHOW")
events:SetScript("OnEvent", install)
