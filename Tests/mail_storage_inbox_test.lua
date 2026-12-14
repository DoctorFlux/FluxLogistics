local function widget(parent)
    local frame = {shown = true, enabled = true, parent = parent, events = {}, scripts = {}}
    function frame:Show() self.shown = true end
    function frame:Hide() self.shown = false end
    function frame:SetShown(value) self.shown = value end
    function frame:IsShown() return self.shown end
    function frame:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function frame:GetParent() return self.parent end
    function frame:Enable() self.enabled = true end
    function frame:Disable() self.enabled = false end
    function frame:SetEnabled(value) self.enabled = value end
    function frame:IsEnabled() return self.enabled end
    function frame:SetChecked(value) self.checked = value end
    function frame:GetChecked() return self.checked end
    function frame:SetText(value) self.text = value end
    function frame:SetTextColor(...) self.textColor = {...} end
    function frame:SetTexture(value) self.texture = value end
    function frame:SetVertexColor(...) self.vertexColor = {...} end
    function frame:SetDesaturated(value) self.desaturated = value end
    function frame:SetPortraitToAsset(value) self.portrait = value end
    function frame:RegisterEvent(event) self.events[event] = true end
    function frame:UnregisterEvent(event) self.events[event] = nil end
    function frame:SetScript(name, callback) self.scripts[name] = callback end
    return frame
end

local function verifyClient(usesMixin)
    local events, letters, rows, hooks = {}, {}, {}, {}
    local openCalls, nativeClick, nativeShiftClick = 0, nil, nil
    INBOXITEMS_TO_DISPLAY = 7
    UNKNOWN, DAYS_ABBR = "Unknown", "%d d"
    GREEN_FONT_COLOR_CODE, RED_FONT_COLOR_CODE, FONT_COLOR_CODE_CLOSE = "|cff00ff00", "|cffff0000", "|r"
    TIME_UNTIL_DELETED, TIME_UNTIL_RETURNED = "delete", "return"
    NORMAL_FONT_COLOR = {r = 1, g = 0.82, b = 0}
    HIGHLIGHT_FONT_COLOR = {r = 1, g = 1, b = 1}
    FluxUI_RefreshMailSelectionRows, FluxUI_RefreshMailDoNotWantRows = nil, nil
    SecondsToTime = function(seconds) return seconds .. " seconds" end
    SetDesaturation = function(texture, value) texture.desaturated = value end
    SetItemButtonCount = function(button, count) button.count = count end
    SetItemButtonQuality = function(button, quality, item) button.quality, button.qualityItem = quality, item end
    GetItemInfo = function() return "Item", nil, 2 end
    C_Item = {GetItemInfo = GetItemInfo, GetItemQualityByID = function() return 2 end}
    GameTooltip = widget()
    MailFrame = widget()
    InboxFrame = widget(MailFrame)
    MailFrame.InboxFrame = InboxFrame
    InboxFrame.pageNum, InboxFrame.openMailID = 1, 0
    OpenMailFrame = widget(MailFrame)
    SendMailFrame = widget(MailFrame)
    OpenMailFrame:Hide()
    SendMailFrame:Hide()
    InboxTooMuchMail = widget(InboxFrame)
    local previous, following = widget(InboxFrame), widget(InboxFrame)
    if usesMixin then
        InboxPrevPageButton, InboxNextPageButton = nil, nil
        InboxFrame.PrevPageButton, InboxFrame.NextPageButton = previous, following
        InboxFrame.PageTurnIndicatorLeft = widget(InboxFrame)
        InboxFrame.PageTurnIndicatorRight = widget(InboxFrame)
    else
        InboxPrevPageButton, InboxNextPageButton = previous, following
    end
    for slot = 1, INBOXITEMS_TO_DISPLAY do
        local name = "MailItem" .. slot
        local row = {frame = widget(InboxFrame)}
        row.button = widget(row.frame)
        row.icon, row.background = widget(row.button), widget(row.button)
        row.sender, row.subject, row.expiry = widget(row.frame), widget(row.frame), widget(row.frame)
        row.cod, row.codBackground = widget(row.button), widget(row.button)
        row.button.IconBorder, row.button.IconOverlay = widget(row.button), widget(row.button)
        if usesMixin then row.button.ProfessionQualityOverlay = widget(row.button) end
        if not usesMixin then row.icon.SetDesaturated = nil end
        _G[name], _G[name .. "Button"] = row.frame, row.button
        _G[name .. "ButtonIcon"], _G[name .. "ButtonSlot"] = row.icon, row.background
        _G[name .. "Sender"], _G[name .. "Subject"], _G[name .. "ExpireTime"] = row.sender, row.subject, row.expiry
        _G[name .. "ButtonCOD"], _G[name .. "ButtonCODBackground"] = row.cod, row.codBackground
        _G["FluxMailSelect" .. slot], _G["FluxMailExpiryAction" .. slot] = nil, nil
        rows[slot] = row
        function row.button:Click(modified)
            if not self:IsVisible() then return end
            -- The pinned native XML calls its normal and modified handlers with this exact field.
            if modified then nativeShiftClick = self.index else nativeClick = self.index end
        end
    end

    GetInboxNumItems = function() return #letters, #letters end
    GetInboxHeaderInfo = function(index)
        local letter = letters[index]
        if not letter then return end
        return "attachment" .. index, "stationery" .. index, "sender" .. index, "subject" .. index,
            letter.money or 0, letter.cod or 0, letter.days or 5, letter.count, letter.read,
            false, false, true, letter.gm, letter.quantity, usesMixin and "item:100" or 100
    end
    InboxItemCanDelete = function(index) return index == 4 end
    local function IsStorageMail(index)
        assert(type(index) == "number", "the stored parcel predicate gets a native inbox index")
        return letters[index] and letters[index].managed
    end
    hooksecurefunc = function(object, method, callback)
        if type(object) == "string" then object, method, callback = _G, object, method end
        local original = assert(object[method])
        hooks[#hooks + 1] = method
        object[method] = function(...)
            original(...)
            callback(...)
        end
    end

    local function stockUpdate()
        local start = (InboxFrame.pageNum - 1) * INBOXITEMS_TO_DISPLAY
        for slot, row in ipairs(rows) do
            local index = start + slot
            row.button.index = index
            row.button:SetShown(letters[index] ~= nil)
            row.subject:SetText("native stock subject " .. index)
        end
        previous:SetEnabled(InboxFrame.pageNum > 1)
        following:SetEnabled(start + INBOXITEMS_TO_DISPLAY < #letters)
        if usesMixin then
            InboxFrame.PageTurnIndicatorLeft:SetEnabled(previous:IsEnabled())
            InboxFrame.PageTurnIndicatorRight:SetEnabled(following:IsEnabled())
        end
    end
    if usesMixin then
        InboxFrame.Update, InboxFrame_Update = stockUpdate, nil
    else
        InboxFrame_Update = stockUpdate
    end
    local function update()
        if usesMixin then InboxFrame:Update() else InboxFrame_Update() end
    end
    HideUIPanel = function(frame)
        if frame == OpenMailFrame then
            assert(InboxFrame.openMailID == nil, "native OnHide must not read or delete the managed letter")
            openCalls = openCalls + 1
            frame:Hide()
            update()
        else
            frame:Hide()
        end
    end
    GetInboxText = function() error("hiding a managed row never reads its mail body") end
    DeleteInboxItem = function() error("list presentation never deletes mail") end
    local ns = {MailStorageContext = {}, Flux = {
        Mail = {}, MailStorage = {IsStorageMail = IsStorageMail},
        Events = {Register = function(event, callback)
            events[event] = events[event] or {}
            table.insert(events[event], callback)
        end},
    }}
    assert(loadfile("../_FluxUI/Mail/Inbox.lua"))("_FluxUI", ns)
    assert(loadfile("../_FluxUI/Mail/MailStorageInbox.lua"))("_FluxUI", ns)
    for _, callback in ipairs(events.MAIL_SHOW) do callback("MAIL_SHOW") end
    assert(#hooks == 1 and hooks[1] == (usesMixin and "Update" or "InboxFrame_Update"))

    letters = {{}}
    update()
    assert(rows[1].subject.text == "native stock subject 1" and rows[1].button:IsVisible(),
        "normal-only inbox stays under the stock renderer")
    local function expectPage(indices, prev, nextPage)
        for slot, row in ipairs(rows) do
            local expected = indices[slot]
            assert(row.button:IsVisible() == (expected ~= nil))
            if expected then
                assert(row.button.index == expected and row.subject.text == "subject" .. expected
                    and row.sender.text == "sender" .. expected)
            end
        end
        assert(previous:IsEnabled() == prev and following:IsEnabled() == nextPage)
        if usesMixin then
            assert(InboxFrame.PageTurnIndicatorLeft:IsEnabled() == prev
                and InboxFrame.PageTurnIndicatorRight:IsEnabled() == nextPage)
        end
    end
    for index = 1, 22 do letters[index] = {managed = true} end
    InboxFrame.pageNum, InboxFrame.openMailID = 3, 18
    OpenMailFrame:Show()
    update()
    expectPage({}, false, false)
    assert(InboxFrame.pageNum == 1 and openCalls == 1 and not OpenMailFrame:IsShown())

    local visible = {2, 4, 8, 9, 13, 15, 20, 22}
    for _, index in ipairs(visible) do letters[index] = {} end
    letters[2].count, letters[2].quantity, letters[2].read = 1, 12, true
    letters[4].cod, letters[8].money, letters[8].days = 1200, 900, 0.5
    InboxFrame.openMailID = 13
    local selectionIndex, expiryIndex
    FluxUI_RefreshMailSelectionRows = function() selectionIndex = rows[1].button.index end
    FluxUI_RefreshMailDoNotWantRows = function() expiryIndex = rows[7].button.index end
    update()
    expectPage({2, 4, 8, 9, 13, 15, 20}, false, true)
    assert(selectionIndex == 2 and expiryIndex == 20,
        "companion overlays refresh once visual rows point to their native letters")
    assert(rows[1].button.count == 12 and rows[1].button.itemCount == 1
        and rows[1].icon.texture == "attachment2" and rows[1].icon.desaturated)
    assert(rows[2].button.cod == 1200 and rows[2].cod:IsShown() and rows[2].codBackground:IsShown())
    assert(rows[3].button.money == 900 and rows[5].button:GetChecked() and openCalls == 1)
    rows[5].button:Click()
    rows[3].button:Click(true)
    assert(nativeClick == 13 and nativeShiftClick == 8)

    InboxFrame.pageNum = 2
    update()
    expectPage({22}, true, false)
    assert(not rows[1].button.cod and not rows[1].button.money and not rows[1].button:GetChecked())
    InboxFrame.pageNum = 3
    update()
    expectPage({22}, true, false)
    assert(InboxFrame.pageNum == 2, "paging stays inside the filtered ordinary inbox")

    FluxUI_RefreshMailSelectionRows, FluxUI_RefreshMailDoNotWantRows = nil, nil
    FluxMailSelect1, FluxMailSelect2, FluxMailExpiryAction1 = widget(), widget(), widget()
    FluxMailSelect1.mailIndex, FluxMailSelect2.mailIndex = 1, 4
    InboxFrame.pageNum = 1
    update()
    expectPage({2, 4, 8, 9, 13, 15, 20}, false, true)
    assert(not FluxMailSelect1:IsShown() and not FluxMailExpiryAction1:IsShown() and FluxMailSelect2:IsShown(),
        "old companion actions at mismatched indices cannot select or return a different letter")
end

verifyClient(false)
verifyClient(true)
print("Mail Storage native inbox filtering and native index mapping passed")
