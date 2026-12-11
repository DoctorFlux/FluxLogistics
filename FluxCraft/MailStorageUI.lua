local _, FC = ...
local Storage, L = FC.MailStorage, FC.L.mailStorage
if not (Storage and L and FC.NetworkGrid and CreateFrame) then return end

local SLOT, GAP, DEFAULT_ROWS = 36, 5, 5
local STEP = SLOT + GAP
local MENU_STACK_LIMIT, MENU_PAGE_JUMP = 12, 10
local WIDTH, GRID_TOP, GRID_BOTTOM, GRID_LEFT, GRID_RIGHT = 360, 65, 27, 15, 16
local MIN_WIDTH, MAX_WIDTH = 260, 720
local MIN_HEIGHT, MAX_HEIGHT = GRID_TOP + GRID_BOTTOM + STEP, GRID_TOP + GRID_BOTTOM + 11 * STEP
local ALT_ROWS, ALT_STEP = 4, 22
local DELIVERY_HEADER = 26
local ALT_LIST_HEIGHT = DELIVERY_HEADER + ALT_ROWS * ALT_STEP
local panel, hookedMail, toolbar, recipientPalette
local browseHadStorage
local recipients, altOffset, normalMail
local remoteKey
local EMPTY = {}
local view, sourceEntries, stacks, filtered
local columns, rows, scrollRow, lastScrollRow = 1, 1, 0, 0
local sortMode, sortDescending, sortStacks
local dismissed, obscured, automaticHide, hoveredTile, building
local query, visibleSlots = "", 0
local placementDirty, toolbarPlacementDirty, layoutQueued = true, true, false
local timer, scheduledAt, nextDetailAt, nextMarkerAt

local function viewportTop()
    return GRID_TOP + (panel.browseInset or 0)
end

local function expiresIn(entry, now)
    if not entry.expiresAt then return nil end
    return entry.expiresAt - now
end

local function countdown(entry, now)
    local remaining = expiresIn(entry, now)
    if not remaining then return L.expiryUnknown end
    if remaining <= 0 then return L.expired end
    local minutes = math.ceil(remaining / 60)
    return L.countdown:format(math.floor(minutes / 1440), math.floor(minutes / 60) % 24, minutes % 60)
end

local function itemName(item)
    local linkName = not item.name and item.link and item.link:match("|h%[(.-)%]|h")
    return item.name or linkName or L.unknownItem:format(item.itemID or 0)
end

local function deadlineText(entry)
    if not date then return end
    if entry.expectedReturnAt then
        return L.returnsAt:format(date(L.dateFormat, entry.expectedReturnAt))
    elseif entry.expiresAt then
        return L.expiresAt:format(date(L.dateFormat, entry.expiresAt))
    end
end

local function earlierStack(first, second)
    local firstDeadline, secondDeadline = first.entry.expiresAt or math.huge, second.entry.expiresAt or math.huge
    if firstDeadline ~= secondDeadline then return firstDeadline < secondDeadline end
    if first.entry.id ~= second.entry.id then return first.entry.id < second.entry.id end
    return first.item.slot < second.item.slot
end

local function groupMemberLabel(stack, detail)
    local text = L.groupedStackDeadline:format(stack.item.count, detail)
    if stack.entry.senderName then text = text .. " · " .. L.sender:format(stack.entry.senderName) end
    return text
end

local function sendTabVisible()
    return _G.SendMailFrame and _G.SendMailFrame:IsVisible()
end

local function label(parent, font, anchor, x, y, width)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetPoint(anchor, x, y)
    if width then text:SetWidth(width) end
    text:SetJustifyH("LEFT")
    return text
end

local function button(parent, text, width, click)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(width, 22)
    control:SetText(text)
    control:SetScript("OnClick", click)
    return control
end

local function enabled(control, value)
    value = not not value
    if control.storageEnabled ~= value then
        control.storageEnabled = value
        control:SetEnabled(value)
    end
end

local function setText(region, value)
    if region.storageText ~= value then
        region.storageText = value
        region:SetText(value)
    end
end

local updateTime
local function showExpiryTooltip(tile, now)
    local stack = tile.stack
    if not stack or not GameTooltip then return end
    now = now or Storage.Now()
    GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
    GameTooltip:SetText(itemName(stack.item))
    if stack.members then
        GameTooltip:AddLine(L.groupedStacks:format(stack.count, #stack.members), 1, 1, 1)
    end
    local expiry = countdown(stack.entry, now)
    if stack.entry.returned then expiry = L.returned .. " · " .. expiry end
    GameTooltip:AddLine(expiry, 1, 0.83, 0.25)
    GameTooltip:AddLine(L.selectHint, 0.75, 0.75, 0.75, true)
    local remaining = expiresIn(stack.entry, now)
    nextDetailAt = remaining and remaining > 0 and now + (remaining - 1) % 60 + 1 or nil
    GameTooltip:Show()
    hoveredTile = tile
end

local function hideExpiryTooltip()
    if not hoveredTile then return end
    if GameTooltip and GameTooltip:IsOwned(hoveredTile) then GameTooltip:Hide() end
    hoveredTile, nextDetailAt = nil, nil
end

local function updateMarkers(now)
    nextMarkerAt = nil
    for index = 1, visibleSlots do
        local tile = panel.tiles[index]
        local stack = tile.stack
        local remaining = not remoteKey and expiresIn(stack.entry, now) or nil
        local urgent = remaining ~= nil and remaining <= 86400
        local marker = urgent and "urgent" or not remoteKey and stack.hasReturned and "returned" or nil
        if marker ~= tile.marker then
            tile.marker = marker
            if marker == "urgent" then
                tile.expiry:SetColorTexture(0.94, 0.33, 0.23)
            elseif marker then
                tile.expiry:SetColorTexture(1, 0.68, 0.24)
            end
            tile.expiry:SetShown(marker ~= nil)
        end
        if remaining and not urgent then
            local deadline = stack.entry.expiresAt - 86400
            nextMarkerAt = math.min(nextMarkerAt or deadline, deadline)
        end
    end
end

local function cancelTimer()
    if not timer then return end
    timer:Cancel()
    timer, scheduledAt = nil, nil
end

local function scheduleTime(now)
    local deadline = nextDetailAt or nextMarkerAt
    if nextDetailAt and nextMarkerAt then deadline = math.min(nextDetailAt, nextMarkerAt) end
    if deadline == scheduledAt then return end
    cancelTimer()
    if not deadline or not C_Timer.NewTimer then return end
    scheduledAt = deadline
    timer = C_Timer.NewTimer(math.max(0.1, deadline - now), function()
        timer, scheduledAt = nil, nil
        if panel:IsShown() then updateTime() end
    end)
end

updateTime = function(markers)
    local now = Storage.Now()
    if markers or nextMarkerAt and now >= nextMarkerAt then updateMarkers(now) end
    if nextDetailAt and now >= nextDetailAt then
        if hoveredTile and GameTooltip:IsOwned(hoveredTile) then
            showExpiryTooltip(hoveredTile, now)
        else
            hoveredTile, nextDetailAt = nil, nil
        end
    end
    scheduleTime(now)
end

local makeTile
local function fitGrid(compact)
    local width, height = panel:GetSize()
    local top = viewportTop()
    local availableWidth = math.max(0, width - GRID_LEFT - GRID_RIGHT)
    local newColumns = math.max(1, math.floor((availableWidth + GAP) / STEP))
    if compact and not panel.fixedSize and not panel.sizing then
        local compactRows = math.min(DEFAULT_ROWS, math.max(1, math.ceil(#filtered / newColumns)))
        local compactHeight = top + GRID_BOTTOM + compactRows * STEP
        if height ~= compactHeight then
            panel.layingOut = true
            panel:SetHeight(compactHeight)
            panel.layingOut = nil
            height = compactHeight
        end
    end
    local availableHeight = math.max(0, height - top - GRID_BOTTOM)
    local contentWidth, contentHeight = math.max(1, availableWidth), math.max(1, availableHeight)
    if panel.contentWidth ~= contentWidth or panel.contentHeight ~= contentHeight then
        panel.contentWidth, panel.contentHeight = contentWidth, contentHeight
        panel.content:SetSize(contentWidth, contentHeight)
    end
    local newRows = availableWidth >= SLOT and math.floor((availableHeight + GAP) / STEP) or 0
    local changed = newColumns ~= columns or newRows ~= rows
    if newColumns ~= columns then scrollRow = math.floor(scrollRow * columns / newColumns) end
    columns, rows = newColumns, newRows
    return changed
end

local function renderRequested(tile)
    local group = tile.stack and tile.stack.remoteGroup
    local requested = group and group.requested
    setText(tile.requested, requested and requested > 0 and tostring(requested) or "")
end

local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local itemIconRequests = {}

local resolveTileTexture = FC.NetworkGrid.ResolveItemTexture or function(_, savedTexture) return savedTexture end

local function setTileTexture(tile, texture)
    if tile.texture ~= texture then
        tile.texture = texture
        tile.icon:SetTexture(texture)
    end
end

local function requestTileTexture(itemID)
    if issecretvalue and issecretvalue(itemID) or type(itemID) ~= "number"
        or itemID < 1 or itemID % 1 ~= 0 or itemIconRequests[itemID]
        or not Item or not Item.CreateFromItemID then return end
    if C_Item then
        if C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(itemID) then return end
        if C_Item.IsItemDataCachedByID and C_Item.IsItemDataCachedByID(itemID) then return end
    end
    local item = Item:CreateFromItemID(itemID)
    if not item or not item.ContinueOnItemLoad then return end

    itemIconRequests[itemID] = true
    local texture
    item:ContinueOnItemLoad(function()
        texture = resolveTileTexture(itemID)
        if not texture or not panel or not panel:IsShown() then return end
        for index = 1, visibleSlots do
            local tile = panel.tiles[index]
            local stack = tile.stack
            if tile.texture == UNKNOWN_ICON and stack and stack.item.itemID == itemID and tile:IsVisible() then
                setTileTexture(tile, texture)
            end
        end
    end)
    return texture
end

local function renderGrid()
    if not (panel and panel.content and panel.scroll and panel.tiles and filtered) then return end
    lastScrollRow = rows > 0 and math.max(0, math.ceil(#filtered / columns) - rows) or 0
    scrollRow = math.min(scrollRow, lastScrollRow)
    local scroll = panel.scroll
    scroll.syncing = true
    if scroll.maximumRow ~= lastScrollRow then
        scroll.maximumRow = lastScrollRow
        scroll:SetMinMaxValues(0, math.max(1, lastScrollRow))
        scroll:SetShown(lastScrollRow > 0)
    end
    if scroll:GetValue() ~= scrollRow then scroll:SetValue(scrollRow) end
    scroll.syncing = nil
    local first = scrollRow * columns
    local count = math.min(columns * rows, #filtered - first)
    for index = 1, math.max(visibleSlots, count) do
        local tile = panel.tiles[index]
        if not tile then
            tile = makeTile(panel.content)
            panel.tiles[index] = tile
        end
        if index <= count and tile.columns ~= columns then
            tile.columns = columns
            tile:ClearAllPoints()
            tile:SetPoint("TOPLEFT", (index - 1) % columns * STEP, -math.floor((index - 1) / columns) * STEP)
        end
        local stack = index <= count and filtered[first + index] or nil
        if tile == hoveredTile and tile.stack ~= stack then hideExpiryTooltip() end
        tile.stack = stack
        local quantity = stack and stack.count
        setText(tile.count, quantity and tostring(quantity) or "")
        renderRequested(tile)
        local occupied = stack ~= nil
        if tile.occupied ~= occupied then
            tile.occupied = occupied
            tile:SetShown(occupied)
        end
        if stack then
            local item = stack.item
            local texture = resolveTileTexture(item.itemID, item.texture)
                or requestTileTexture(item.itemID)
            setTileTexture(tile, texture or UNKNOWN_ICON)
        elseif tile.marker then
            tile.marker = nil
            tile.expiry:Hide()
        end
    end
    visibleSlots = count
    setText(panel.empty, query == "" and L.inventoryEmpty or L.searchEmpty)
    panel.empty:SetShown(#filtered == 0)
end

local function stackSearchText(stack)
    local search = stack.searchText
    if search then return search end
    local words, seen = {itemName(stack.item)}, {}
    if stack.members then
        for _, member in ipairs(stack.members) do
            local sender = member.entry.senderName
            if sender and not seen[sender] then
                seen[sender] = true
                words[#words + 1] = sender
            end
        end
    elseif stack.entry and stack.entry.senderName then
        words[#words + 1] = stack.entry.senderName
    end
    search = table.concat(words, " "):lower()
    stack.searchText = search
    return search
end

local function filterGrid()
    filtered = stacks
    if query ~= "" then
        filtered = {}
        for _, stack in ipairs(stacks) do
            if stackSearchText(stack):find(query, 1, true) then filtered[#filtered + 1] = stack end
        end
    end
    fitGrid(true)
    renderGrid()
end

local function renderStatus()
    local outside = math.max(0, (view.total or 0) - (view.loaded or 0))
    local renewals = view.renewals or 0
    local message = view.status
    if (not message or message == "") and view.busy then message = L.preparing end
    setText(panel.status, message and message ~= "" and message or outside > 0 and L.moreMail:format(outside)
        or renewals > 0 and L.renewals:format(renewals) or "")
end

local function scrollTo(row)
    if not filtered then return end
    row = math.min(lastScrollRow, math.max(0, math.floor(row + 0.5)))
    if row == scrollRow then return end
    scrollRow = row
    renderGrid()
    updateTime(true)
end

local function mouseWheel(_, delta)
    scrollTo(scrollRow - delta)
end

local showSendError, openParcelActions

local function takeStack(stack, observedEntries)
    if not view or view.busy or not panel:IsShown() then return end
    if observedEntries and observedEntries ~= sourceEntries then
        showSendError(L.stackChanged)
        return
    end
    local ok, reason = Storage.Take(stack.entry.id, stack.item.slot)
    if not ok then showSendError(reason) end
end

makeTile = function(parent)
    local tile = CreateFrame("Button", nil, parent)
    tile:SetSize(SLOT, SLOT)
    tile:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    tile:EnableMouseWheel(true)
    tile:SetScript("OnMouseWheel", mouseWheel)
    tile:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

    local background = tile:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.12, 0.10, 0.08, 0.90)

    tile.icon = tile:CreateTexture(nil, "ARTWORK")
    tile.icon:SetPoint("TOPLEFT", 2, -2)
    tile.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    tile.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    tile.expiry = tile:CreateTexture(nil, "OVERLAY")
    tile.expiry:SetSize(8, 3)
    tile.expiry:SetPoint("TOPLEFT", 3, -3)
    tile.expiry:Hide()

    tile.count = tile:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    tile.count:SetPoint("BOTTOMRIGHT", tile.icon, "BOTTOMRIGHT", -1, 1)
    tile.count:SetJustifyH("RIGHT")
    tile.requested = tile:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    tile.requested:SetPoint("TOPRIGHT", tile.icon, "TOPRIGHT", -2, -2)
    tile.requested:SetTextColor(1, 0.82, 0)
    tile:SetScript("OnEnter", function(self)
        if self.stack and self.stack.remoteGroup then
            FC.MailStorageBrowse.Tooltip(self.stack.remoteGroup, self)
            hoveredTile = self
            return
        end
        local now = Storage.Now()
        showExpiryTooltip(self, now)
        scheduleTime(now)
    end)
    tile:SetScript("OnLeave", function(self)
        if hoveredTile == self then
            hideExpiryTooltip()
            scheduleTime(Storage.Now())
        end
    end)
    tile:SetScript("OnClick", function(self, mouseButton)
        if self.stack and self.stack.remoteGroup then
            FC.MailStorageBrowse.Click(self.stack.remoteGroup, mouseButton, self)
            return
        end
        local stack = self.stack
        if not stack then return end
        if mouseButton == "RightButton" then
            hideExpiryTooltip()
            scheduleTime(Storage.Now())
            openParcelActions(self, stack)
        else
            takeStack(stack)
        end
    end)
    return tile
end

local refresh, closeVisit
showSendError = function(reason)
    if not reason or reason == "" then return end
    if UIErrorsFrame and UIErrorsFrame.AddMessage then
        UIErrorsFrame:AddMessage(reason, 1, 0.30, 0.23)
    elseif print then
        print(reason)
    end
end

local function addRenewAction(menu, stack)
    menu:CreateButton(stack.entry.returned and L.resendParcel or L.returnParcel, function()
        if view and not view.busy then
            local ok, reason = Storage.Renew(stack.entry.id)
            if not ok then showSendError(reason) end
        end
    end):SetEnabled(not view.busy)
end

openParcelActions = function(tile, stack, memberPage)
    if not (view and MenuUtil and MenuUtil.CreateContextMenu) then return end
    MenuUtil.CreateContextMenu(tile, function(_, root)
        root:CreateTitle(itemName(stack.item))
        if stack.members then
            local now, observedEntries = Storage.Now(), sourceEntries
            local total = #stack.members
            local pages = math.ceil(total / MENU_STACK_LIMIT)
            memberPage = math.min(pages, math.max(1, memberPage or 1))
            local first = (memberPage - 1) * MENU_STACK_LIMIT + 1
            local last = math.min(total, first + MENU_STACK_LIMIT - 1)
            if pages > 1 then
                root:CreateTitle(L.groupedStackRange:format(first, last, total))
                if root.SetScrollMode then root:SetScrollMode(320) end
            end
            for index = first, last do
                local attachment = stack.members[index]
                local text = groupMemberLabel(attachment, deadlineText(attachment.entry) or countdown(attachment.entry, now))
                local actions = root:CreateButton(text)
                actions:CreateButton(L.takeStack, function() takeStack(attachment, observedEntries) end):SetEnabled(not view.busy)
                addRenewAction(actions, attachment)
            end
            if pages > 1 then
                local function addPage(label, destination)
                    root:CreateButton(label, function()
                        C_Timer.After(0, function()
                            if panel:IsShown() and tile.stack == stack and sourceEntries == observedEntries then
                                openParcelActions(tile, stack, destination)
                            end
                        end)
                    end)
                end
                if memberPage > 1 then addPage(L.previousStackPage, memberPage - 1) end
                if memberPage < pages then addPage(L.nextStackPage, memberPage + 1) end
                if memberPage > 2 and pages > MENU_PAGE_JUMP then
                    addPage(L.earlierStackPages, math.max(1, memberPage - MENU_PAGE_JUMP))
                end
                if memberPage < pages - 1 and pages > MENU_PAGE_JUMP then
                    addPage(L.laterStackPages, math.min(pages, memberPage + MENU_PAGE_JUMP))
                end
            end
        else
            local deadline = deadlineText(stack.entry)
            if deadline then root:CreateTitle(deadline) end
            addRenewAction(root, stack)
        end
        root:CreateCheckbox(L.autoRenew, function() return view and view.autoRenew == true end, function()
            if view then Storage.SetAutoRenew(not view.autoRenew) end
        end)
    end)
end

local function nativeSendAvailable()
    local tab = _G.MailFrameTab2
    return sendTabVisible() or (tab and tab:IsShown() and (not tab.IsEnabled or tab:IsEnabled()))
end

local function openSendTab()
    if InCombatLockdown and InCombatLockdown() then return false end
    if not nativeSendAvailable() then return false end
    if not sendTabVisible() then
        local tab = _G.MailFrameTab2
        if tab and type(MailFrameTab_OnClick) == "function" then
            MailFrameTab_OnClick(tab, 2)
        elseif tab and tab.Click then
            tab:Click()
        end
    end
    return sendTabVisible()
end

local function draftHasAttachments()
    for slot = 1, ATTACHMENTS_MAX_SEND or 12 do
        if HasSendMailItem and HasSendMailItem(slot) or GetSendMailItemLink and GetSendMailItemLink(slot) then
            return true
        end
    end
    return false
end

local function deposit(recipient)
    if not view or view.busy or not Storage.IsOpen() or not openSendTab() then return end
    if not recipient and not draftHasAttachments() then return end
    toolbar.showStatus = true
    local ok, reason
    if recipient then
        if normalMail then
            if type(Storage.SendNormal) ~= "function" then return end
            ok, reason = Storage.SendNormal(recipient)
        else
            ok, reason = Storage.Deposit(recipient)
        end
    else
        ok, reason = Storage.DepositSelf()
    end
    if not ok and (not view or view.status ~= reason) then showSendError(reason) end
    return ok
end

local function deferRefresh()
    placementDirty, toolbarPlacementDirty = true, true
    if layoutQueued then return end
    layoutQueued = true
    C_Timer.After(0, function()
        layoutQueued = false
        refresh()
    end)
end

local function makeScrollBar(parent, top, bottom, onValue, wheel)
    local scroll = CreateFrame("Slider", nil, parent)
    scroll:SetWidth(12)
    scroll:SetPoint("TOPRIGHT", -5, top)
    scroll:SetPoint("BOTTOMRIGHT", -5, bottom)
    scroll:SetOrientation("VERTICAL")
    scroll:SetMinMaxValues(0, 1)
    scroll:SetValueStep(1)
    if scroll.SetObeyStepOnDrag then scroll:SetObeyStepOnDrag(true) end
    scroll:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    scroll:GetThumbTexture():SetSize(12, 16)
    local track = scroll:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("TOP", 0, -2)
    track:SetPoint("BOTTOM", 0, 2)
    track:SetWidth(2)
    track:SetColorTexture(0.65, 0.65, 0.65, 0.3)
    scroll:SetScript("OnValueChanged", function(self, value)
        if not self.syncing then onValue(value) end
    end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", wheel)
    scroll:Hide()
    return scroll
end

local function setSizeBounds()
    local inset = viewportTop() - GRID_TOP
    if panel.SetResizeBounds then
        panel:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT + inset, MAX_WIDTH, MAX_HEIGHT + inset)
    else
        panel:SetMinResize(MIN_WIDTH, MIN_HEIGHT + inset)
        panel:SetMaxResize(MAX_WIDTH, MAX_HEIGHT + inset)
    end
end

local function positionGrid()
    local top = viewportTop()
    panel.viewport:SetPoint("TOPLEFT", GRID_LEFT, -top)
    panel.viewport:SetPoint("BOTTOMRIGHT", -GRID_RIGHT, GRID_BOTTOM)
    panel.empty:SetPoint("TOPLEFT", 17, -top)
    panel.empty:SetPoint("TOPRIGHT", -17, -top)
    panel.scroll:SetPoint("TOPRIGHT", -5, -top)
end

local function canSendToAlt(recipient)
    if normalMail then return type(Storage.SendNormal) == "function" and recipient.normalEligible == true end
    return recipient.eligible ~= false
end

local function paintRecipientRow(control, recipient)
    FC.NetworkGrid.SetCharacterIcon(control.actorIcon, recipient)
    local name = recipient.name or recipient.address:match("^[^-]+")
    local realm = recipient.realm or recipient.address:match("^[^-]+%-(.+)$")
    setText(control.nameText, name or recipient.address)
    local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
    local color = colors and recipient.class and colors[recipient.class]
    control.nameText:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
    setText(control.realmText, realm or "")
    local faction = recipient.faction
    local hasFaction = faction == "Alliance" or faction == "Horde"
    if hasFaction then control.factionIcon:SetTexture("Interface\\TargetingFrame\\UI-PVP-" .. faction) end
    control.factionIcon:SetShown(hasFaction)
end

local function paintRecipients()
    local area = recipientPalette
    if not area or not area:IsShown() or not view then return end
    recipients = recipients or Storage.Recipients(nil, true)
    enabled(area.normalMail, type(Storage.SendNormal) == "function" and not view.busy)
    enabled(area.storageMail, not view.busy)
    area.normalMail:SetChecked(normalMail == true)
    area.storageMail:SetChecked(not normalMail)

    local maxOffset = math.max(0, #recipients - ALT_ROWS)
    altOffset = math.max(0, math.min(altOffset or 0, maxOffset))
    local scroll = area.scroll
    scroll.syncing = true
    if scroll.maximumRow ~= maxOffset then
        scroll.maximumRow = maxOffset
        scroll:SetMinMaxValues(0, math.max(1, maxOffset))
        scroll:SetShown(maxOffset > 0)
    end
    scroll:SetValue(altOffset)
    scroll.syncing = nil
    for index, control in ipairs(area.buttons) do
        local recipient = recipients[altOffset + index]
        local changed = control.recipient ~= recipient
        control.recipient = recipient
        if recipient then
            if changed then paintRecipientRow(control, recipient) end
            local available = not view.busy and canSendToAlt(recipient)
            if control.storageEnabled ~= available then
                enabled(control, available)
                control:SetAlpha(available and 1 or 0.5)
            end
        end
        control:SetShown(recipient ~= nil)
    end
    area.empty:SetShown(#recipients == 0)
end

local function deliveryChoice(parent, text, x, ordinary)
    local control = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    control:SetSize(22, 22)
    control:SetPoint("TOPLEFT", x, 0)
    if control.SetHitRectInsets then control:SetHitRectInsets(0, -75, 0, 0) end
    label(control, "GameFontHighlightSmall", "LEFT", 22, 0):SetText(text)
    control:SetScript("OnClick", function()
        if not view or view.busy or ordinary and type(Storage.SendNormal) ~= "function" then return end
        normalMail = ordinary
        paintRecipients()
    end)
    return control
end

local function recipientButton(parent, top)
    local control = CreateFrame("Button", nil, parent)
    control:SetHeight(ALT_STEP)
    control:SetPoint("TOPLEFT", 0, top)
    control:SetPoint("TOPRIGHT", -20, top)
    control:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    control.actorIcon = FC.NetworkGrid.CreateCharacterIcon(control)
    control.actorIcon:SetPoint("LEFT", 4, 0)
    control.factionIcon = control:CreateTexture(nil, "ARTWORK")
    control.factionIcon:SetSize(20, 20)
    control.factionIcon:SetPoint("RIGHT", -6, 0)
    control.factionIcon:SetTexCoord(0.10, 0.90, 0.10, 0.90)
    control.realmText = label(control, "GameFontHighlightSmall", "RIGHT", -29, 0, 55)
    control.realmText:SetJustifyH("RIGHT")
    control.realmText:SetWordWrap(false)
    control.realmText:SetTextColor(0.70, 0.70, 0.70)
    control.nameText = label(control, "GameFontHighlight", "LEFT", 24, 0)
    control.nameText:SetPoint("RIGHT", control.realmText, "LEFT", -4, 0)
    control.nameText:SetWordWrap(false)
    control:SetScript("OnClick", function(self)
        if view and not view.busy and self.recipient and canSendToAlt(self.recipient)
            and deposit(self.recipient.address) then
            recipientPalette:Hide()
        end
    end)
    return control
end

local function placeWindow(window, point, relative, relativePoint, x, y)
    local anchors = window.GetNumPoints and window:GetNumPoints()
    if not (issecretvalue and issecretvalue(anchors)) and anchors == 1 and window.GetPoint then
        local current, parent, opposite, offsetX, offsetY = window:GetPoint(1)
        if not (issecretvalue and (issecretvalue(current) or issecretvalue(parent) or issecretvalue(opposite)
            or issecretvalue(offsetX) or issecretvalue(offsetY))) and current == point and parent == relative
            and opposite == relativePoint and offsetX == x and offsetY == y then return end
    end
    window:ClearAllPoints()
    window:SetPoint(point, relative, relativePoint, x, y)
end

local function positionSendToolbar(mail)
    local tab = _G.MailFrameTab1 or _G.MailFrameTab2
    local anchor = tab or mail
    local y = tab and -4 or -28
    local bottom = anchor.GetBottom and anchor:GetBottom()
    toolbar.aboveMailbox = bottom and bottom + y < toolbar:GetHeight()
    if toolbar.aboveMailbox then
        placeWindow(toolbar, "BOTTOMLEFT", mail, "TOPLEFT", 12, 4)
    else
        placeWindow(toolbar, "TOPLEFT", anchor, "BOTTOMLEFT", tab and 0 or 12, y)
    end
end

local function positionRecipientPalette(mail)
    local bottom = toolbar.GetBottom and toolbar:GetBottom()
    local top = toolbar.GetTop and toolbar:GetTop()
    local width, height = recipientPalette:GetSize()
    local right = mail:GetRight()
    if not toolbar.aboveMailbox and (not bottom or bottom >= height + 4) then
        placeWindow(recipientPalette, "TOPLEFT", toolbar, "BOTTOMLEFT", 0, -4)
    elseif toolbar.aboveMailbox and (not top or UIParent:GetHeight() - top >= height + 4) then
        placeWindow(recipientPalette, "BOTTOMLEFT", toolbar, "TOPLEFT", 0, 4)
    elseif (mail:GetLeft() or 0) >= width + 4 then
        placeWindow(recipientPalette, "BOTTOMRIGHT", mail, "BOTTOMLEFT", -4, 0)
    elseif right and right + width + 4 <= UIParent:GetWidth() then
        placeWindow(recipientPalette, "BOTTOMLEFT", mail, "BOTTOMRIGHT", 4, 0)
    else
        placeWindow(recipientPalette, "BOTTOMLEFT", mail, "TOPLEFT", 0, 4)
    end
end

local function buildSendControls(mail)
    toolbar = CreateFrame("Frame", "FluxLogisticsMailActions", mail)
    toolbar:SetSize(228, 39)
    toolbar.self = button(toolbar, L.depositSelf, 124, function() deposit() end)
    toolbar.self:SetPoint("TOPLEFT")
    toolbar.self:SetScript("OnEnter", function(control)
        if not GameTooltip then return end
        GameTooltip:SetOwner(control, "ANCHOR_TOP")
        GameTooltip:SetText(control:GetText())
        GameTooltip:AddLine(L.depositHelp, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    toolbar.self:SetScript("OnLeave", function(control)
        if GameTooltip and GameTooltip:IsOwned(control) then GameTooltip:Hide() end
    end)
    toolbar.status = label(toolbar, "GameFontHighlightSmall", "BOTTOMLEFT", 1, 1, 310)
    toolbar.status:SetWordWrap(false)

    local title = L.sendToAlt or "Send to Alt"
    local palette = FC.NetworkGrid.Window("FluxLogisticsStorageRecipients", title, mail)
    recipientPalette = palette
    palette:SetSize(288, ALT_LIST_HEIGHT + 48)
    palette:SetFrameStrata("DIALOG")
    palette:SetClampedToScreen(true)
    palette:EnableMouse(true)
    palette:HookScript("OnHide", function()
        recipients, altOffset = nil, nil
    end)
    toolbar.toggle = button(toolbar, title, 88, function()
        if palette:IsShown() then
            palette:Hide()
        elseif view and not view.busy and openSendTab() then
            positionRecipientPalette(mail)
            palette:Show()
            paintRecipients()
        end
    end)
    toolbar.toggle:SetPoint("LEFT", toolbar.self, "RIGHT", 6, 0)

    palette.list = CreateFrame("Frame", nil, palette)
    palette.list:SetPoint("TOPLEFT", 14, -34)
    palette.list:SetPoint("TOPRIGHT", -14, -34)
    palette.list:SetHeight(ALT_LIST_HEIGHT)
    palette.normalMail = deliveryChoice(palette.list, L.normalMail or "Normal Mail", 0, true)
    palette.storageMail = deliveryChoice(palette.list, L.title, 105, false)
    palette.buttons = {}
    local function scrollToAlt(offset)
        if not recipients then return end
        local nextOffset = math.min(math.max(0, #recipients - ALT_ROWS), math.max(0, math.floor(offset + 0.5)))
        if altOffset == nextOffset then return end
        altOffset = nextOffset
        paintRecipients()
    end
    local function scrollAlts(_, delta)
        if recipients then scrollToAlt((altOffset or 0) - delta) end
    end
    palette.list:EnableMouseWheel(true)
    palette.list:SetScript("OnMouseWheel", scrollAlts)
    palette.scroll = makeScrollBar(palette.list, -DELIVERY_HEADER, 0, scrollToAlt, scrollAlts)
    for index = 1, ALT_ROWS do
        local control = recipientButton(palette.list, -DELIVERY_HEADER - (index - 1) * ALT_STEP)
        control:EnableMouseWheel(true)
        control:SetScript("OnMouseWheel", scrollAlts)
        control:Hide()
        palette.buttons[index] = control
    end
    palette.empty = label(palette.list, "GameFontHighlightSmall", "TOPLEFT", 0, -DELIVERY_HEADER - 3)
    palette.empty:SetPoint("TOPRIGHT", -20, -DELIVERY_HEADER - 3)
    palette.empty:SetText(L.noEligibleDraft)
    palette:Hide()
    toolbar:Hide()
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = palette:GetName() end
end

local function updateSendControls()
    toolbar:Show()
    if toolbarPlacementDirty then
        toolbarPlacementDirty = false
        positionSendToolbar(hookedMail)
        if recipientPalette:IsShown() then positionRecipientPalette(hookedMail) end
    end
    local ready = not view.busy and nativeSendAvailable()
    enabled(toolbar.self, ready)
    enabled(toolbar.toggle, ready or recipientPalette:IsShown())
    setText(toolbar.status, (toolbar.showStatus or view.waiting) and (view.status or "") or "")
    paintRecipients()
end

local function setupResize()
    local db = FC.state and FC.state.db
    if type(db) ~= "table" then db = nil end
    local saved = db and db.mailStorageWindow
    local width = type(saved) == "table" and tonumber(saved.width)
    local height = type(saved) == "table" and tonumber(saved.height)
    panel.fixedSize = width and height and true or nil
    panel:SetResizable(true)
    setSizeBounds()
    panel:SetSize(math.min(MAX_WIDTH, math.max(MIN_WIDTH, panel.fixedSize and width or WIDTH)),
        math.min(MAX_HEIGHT, math.max(MIN_HEIGHT, panel.fixedSize and height or MIN_HEIGHT)) + viewportTop() - GRID_TOP)
    local grip = CreateFrame("Button", nil, panel)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight", "ADD")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    local function stopSizing()
        local started = panel.sizing
        if not started then return end
        panel:StopMovingOrSizing()
        panel.sizing = nil
        if panel.SetUserPlaced then panel:SetUserPlaced(false) end
        local newWidth, newHeight = panel:GetSize()
        if newWidth ~= started.width or newHeight ~= started.height then
            panel.fixedSize = true
            if db then db.mailStorageWindow = {width = newWidth, height = newHeight - viewportTop() + GRID_TOP} end
        end
        placementDirty = true
    end
    grip:SetScript("OnMouseDown", function(_, mouseButton)
        if mouseButton ~= "LeftButton" then return end
        local startWidth, startHeight = panel:GetSize()
        panel.sizing = {width = startWidth, height = startHeight}
        panel:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function(_, mouseButton)
        if mouseButton ~= "LeftButton" then return end
        stopSizing()
        deferRefresh()
    end)
    panel:HookScript("OnHide", stopSizing)
    panel:HookScript("OnSizeChanged", function()
        if not panel.layingOut and filtered and fitGrid(false) then
            renderGrid()
            if panel:IsShown() then updateTime(true) end
        end
    end)
    panel.resize = grip
end

local function build(mail)
    local name = UnitName and UnitName("player")
    panel = FC.NetworkGrid.Window("FluxLogisticsMailStorage", name and L.characterTitle:format(name) or L.title, mail)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", mouseWheel)
    panel:SetScript("OnHide", function()
        cancelTimer()
        if not automaticHide and mail:IsVisible() and Storage.IsOpen() then dismissed = true end
        hideExpiryTooltip()
        panel.search:ClearFocus()
    end)

    local sort = FC.NetworkStockSort
    panel.search = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
    panel.search:SetHeight(22)
    panel.search:SetPoint("TOPLEFT", 17, -33)
    panel.search:SetPoint("TOPRIGHT", -17 - (sort and sort.width or 0), -33)
    panel.search:SetAutoFocus(false)
    panel.search:SetMaxLetters(80)
    if sort then
        panel.sort = sort.Create(panel, panel.search, function()
            if stacks and sortStacks() then
                scrollRow = 0
                filterGrid()
                updateTime(true)
            end
        end)
    end
    panel.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    panel.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    panel.search:HookScript("OnTextChanged", function(self)
        local text = self:GetText():match("^%s*(.-)%s*$"):lower()
        if text == query then return end
        query, scrollRow = text, 0
        if stacks and panel:IsShown() then
            filterGrid()
            updateTime(true)
        end
    end)

    panel.empty = label(panel, "GameFontHighlightSmall", "TOPLEFT", 17, -GRID_TOP)
    panel.empty:SetPoint("TOPRIGHT", -17, -GRID_TOP)
    panel.status = label(panel, "GameFontHighlightSmall", "BOTTOMLEFT", 15, 12)
    panel.status:SetPoint("BOTTOMRIGHT", -24, 12)
    panel.status:SetWordWrap(false)
    local browse = FC.MailStorageBrowse
    if browse and browse.CreateSelector then
        panel.selector = browse.CreateSelector(panel, function()
            scrollRow = 0
            refresh()
        end)
        if panel.selector then
            panel.selector:SetPoint("TOPLEFT", 17, -59)
            panel.selector:SetPoint("TOPRIGHT", -17, -59)
            local text = panel.selector.GetFontString and panel.selector:GetFontString()
            if text then
                text:ClearAllPoints()
                text:SetPoint("LEFT", panel.selector, "LEFT", 9, 0)
                text:SetPoint("RIGHT", panel.selector, "RIGHT", -9, 0)
                text:SetWordWrap(false)
                text:SetJustifyH("LEFT")
            end
            panel.browseInset = 28
        end
    end
    panel.viewport = CreateFrame("ScrollFrame", nil, panel)
    if panel.viewport.SetClipsChildren then panel.viewport:SetClipsChildren(true) end
    panel.viewport:EnableMouseWheel(true)
    panel.viewport:SetScript("OnMouseWheel", mouseWheel)
    panel.content = CreateFrame("Frame", nil, panel.viewport)
    panel.content:SetSize(1, 1)
    panel.viewport:SetScrollChild(panel.content)
    panel.tiles = {}
    panel.scroll = makeScrollBar(panel, -viewportTop(), GRID_BOTTOM, scrollTo, mouseWheel)
    positionGrid()
    setupResize()
    panel:Hide()
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = panel:GetName() end
end

local function installControls(mail)
    hookedMail = mail
    mail:HookScript("OnHide", closeVisit)
    buildSendControls(mail)
    local send = _G.SendMailFrame
    if send then
        local function tabChanged()
            recipients = nil
            deferRefresh()
        end
        send:HookScript("OnShow", tabChanged)
        send:HookScript("OnHide", tabChanged)
    end
    if _G.OpenMailFrame then
        _G.OpenMailFrame:HookScript("OnShow", deferRefresh)
        _G.OpenMailFrame:HookScript("OnHide", deferRefresh)
    end
end

local function place(mail)
    local letter = _G.OpenMailFrame
    local viewingLetter = letter and letter:IsVisible()
    local anchor = viewingLetter and letter or mail
    local gap = 0
    local right, width = anchor:GetRight(), panel:GetWidth()
    if right and right + width + gap <= UIParent:GetWidth() then
        placeWindow(panel, "TOPLEFT", anchor, "TOPRIGHT", gap, 0)
    elseif (mail:GetLeft() or 0) >= width + gap then
        placeWindow(panel, "TOPRIGHT", mail, "TOPLEFT", -gap, 0)
    elseif viewingLetter then
        panel:ClearAllPoints()
        return false
    else
        placeWindow(panel, "TOPLEFT", mail, "TOPRIGHT", gap, 0)
    end
    return true
end

local function hideGrid()
    if not panel or not panel:IsShown() then return end
    automaticHide = true
    panel:Hide()
    automaticHide = false
end

local function releaseStacks()
    if sourceEntries then
        for index = 1, visibleSlots do panel.tiles[index].stack = nil end
    end
    visibleSlots = 0
    sourceEntries, stacks, filtered, scrollRow, remoteKey = nil, nil, nil, 0, nil
end

closeVisit = function()
    if not view then return end
    hideGrid()
    releaseStacks()
    if panel and query ~= "" then panel.search:SetText("") end
    if toolbar then
        toolbar.showStatus = nil
        recipientPalette:Hide()
        toolbar:Hide()
    end
    view, dismissed, obscured, browseHadStorage = nil, nil, nil, nil
    recipients, altOffset, normalMail = nil, nil, nil
    placementDirty, toolbarPlacementDirty = true, true
end

local function groupStacks(entries)
    local groups, byRank = {}, {}
    for _, entry in ipairs(entries) do
        for _, item in ipairs(entry.items) do
            local rank, matches = item.rank or false
            if type(item.identity) == "string" and item.identity ~= "" and type(item.count) == "number" and item.count > 0 then
                matches = byRank[rank]
                if not matches then
                    matches = {}
                    byRank[rank] = matches
                end
            end
            local group = matches and matches[item.identity]
            if group then
                if not group.members then group.members = {{entry = group.entry, item = group.item}} end
                group.members[#group.members + 1] = {entry = entry, item = item}
                group.count = group.count + item.count
                group.quality = group.quality or item.quality
                group.hasReturned = group.hasReturned or entry.returned
            else
                group = {entry = entry, item = item, count = item.count, quality = item.quality, hasReturned = entry.returned}
                groups[#groups + 1] = group
                if matches then matches[item.identity] = group end
            end
        end
    end
    for _, group in ipairs(groups) do
        if group.members then
            table.sort(group.members, earlierStack)
            local first = group.members[1]
            group.entry, group.item = first.entry, first.item
        end
        group.sortName = itemName(group.item):lower()
    end
    return groups
end

sortStacks = function(contentChanged)
    if not panel.sort then return false end
    local sort = FC.NetworkStockSort
    local mode, descending = sort.Preference()
    local preferenceChanged = mode ~= sortMode or descending ~= sortDescending
    if preferenceChanged then
        sortMode, sortDescending = mode, descending
        sort.Paint(panel.sort, true)
    end
    if preferenceChanged or contentChanged then
        sort.Sort(stacks, true)
        return true
    end
    return false
end

local sourceRequestVersion
local function updateStacks()
    local browse = FC.MailStorageBrowse
    local selected = browse and browse.Selected()
    local selection = selected
    if browse and browse.IsOwnMail then
        selection = not browse.IsOwnMail() and (selected or browse) or nil
    end
    local source, requestVersion
    if selection then
        source, requestVersion = browse.GetGroups(selected)
    else
        source = view.entries
    end
    source = source or EMPTY
    local requestsChanged = sourceRequestVersion ~= requestVersion
    sourceRequestVersion = requestVersion
    local contentChanged = sourceEntries ~= source or selection ~= remoteKey
    if contentChanged then
        if selection ~= remoteKey then scrollRow = 0 end
        sourceEntries, remoteKey = source, selection
        if selection then
            stacks = {}
            for index, group in ipairs(source) do
                local tileData = {}
                for key, value in pairs(group) do tileData[key] = value end
                tileData.sortName = tileData.sortName or itemName(tileData.item):lower()
                tileData.remoteGroup = group
                stacks[index] = tileData
            end
        else
            stacks = groupStacks(sourceEntries)
        end
    end
    local sortChanged = sortStacks(contentChanged)
    if not (contentChanged or sortChanged) then
        if requestsChanged then
            for index = 1, visibleSlots do renderRequested(panel.tiles[index]) end
        end
        return false
    end
    filterGrid()
    return true
end

refresh = function()
    if building then return end
    if not Storage.IsOpen() then
        closeVisit()
        return
    end

    local mail = _G.MailFrame
    if not view and not (mail and mail:IsVisible()) then return end
    if not hookedMail then
        building = true
        installControls(mail)
        building = nil
    end
    view = Storage.View()
    updateSendControls()
    if #view.entries == 0 and not FC.MailStorageBrowse then
        hideGrid()
        releaseStacks()
        return
    end
    if dismissed then
        hideGrid()
        return
    end

    local showing = panel and panel:IsShown()
    if not panel then
        building = true
        build(mail)
        building = nil
    end
    local browse = FC.MailStorageBrowse
    local hasStorage = #view.entries > 0
    if panel.selector and browse and browse.Initialize and browseHadStorage ~= hasStorage then
        browseHadStorage = hasStorage
        browse.Initialize(hasStorage)
    end
    if not panel.sizing and (placementDirty or not showing and not obscured) then
        placementDirty = false
        obscured = not place(mail)
        if obscured then hideGrid() end
    end
    if obscured then return end

    local gridChanged = updateStacks()
    if not showing then
        panel:Show()
        if not gridChanged then renderGrid() end
    end
    renderStatus()
    if gridChanged or not showing then updateTime(true) end
end

FC:On("MAIL_STORAGE_CHANGED", function() refresh() end)
FC:On("MAIL_STORAGE_BROWSE_CHANGED", function() refresh() end)

local events = CreateFrame("Frame")
events:RegisterEvent("MAIL_SHOW")
events:RegisterEvent("MAIL_CLOSED")
events:RegisterEvent("MAIL_SEND_INFO_UPDATE")
events:RegisterEvent("UI_SCALE_CHANGED")
events:RegisterEvent("DISPLAY_SIZE_CHANGED")
events:SetScript("OnEvent", function(_, event)
    if event == "MAIL_SHOW" then
        deferRefresh()
    elseif event == "MAIL_CLOSED" then
        closeVisit()
    elseif event == "MAIL_SEND_INFO_UPDATE" then
        recipients = nil
        if recipientPalette and recipientPalette:IsShown() then refresh() end
    else
        placementDirty, toolbarPlacementDirty = true, true
        refresh()
    end
end)
