dofile("Tests/ui_fixture.lua")

local baseFrame = CreateFrame
local widgets, registrations
local function noop() end

function CreateFrame(kind, name, parent, template)
    local widget = baseFrame(kind, name, parent, template)
    widget.kind, widget.template = kind, template
    widget.GetName = function() return name end
    widget.GetID = function(self) return self.bagID end
    widget.GetFontString = function(self) return self end
    widget.IsObjectType = function(self, objectType) return self.kind == objectType end
    widget.RegisterEvent = function(self, event) registrations[event] = self end
    widget.EnableMouse = function(self, enabled) self.mouse = enabled end
    widget.SetFocus = function(self) self.focused = true end
    widget.HighlightText = function(self) self.highlighted = true end
    widget.ClearFocus = function(self) self.focused = nil end
    widget.SetFontObject = noop
    if kind == "Cooldown" then
        local function setCooldown(self, start, duration, basis)
            self.start, self.duration, self.timingBasis = start, duration, basis
            self.applications = (self.applications or 0) + 1
            self:SetShown(duration > 0)
        end
        function widget:SetCooldown(start, duration) setCooldown(self, start, duration, "uptime") end
        function widget:SetCooldownUNIX(start, duration) setCooldown(self, start, duration, "unix") end
        function widget:Clear()
            self.start, self.duration, self.timingBasis = nil, nil, nil
            self:Hide()
        end
        function widget:SetDrawSwipe(enabled) self.drawSwipe = enabled end
        function widget:SetDrawEdge(enabled) self.drawEdge = enabled end
        function widget:SetHideCountdownNumbers(hidden) self.hideCountdownNumbers = hidden end
        widget.SetSwipeColor = noop
        widget.SetDrawBling = noop
    end
    local texture = widget.CreateTexture
    widget.CreateTexture = function(self, ...)
        local region = texture(self, ...)
        region.SetTexCoord, region.SetBlendMode, region.SetDesaturated = noop, noop, noop
        return region
    end
    local fontString = widget.CreateFontString
    widget.fontRegions = {}
    widget.CreateFontString = function(self, ...)
        local region = fontString(self, ...)
        self.fontRegions[#self.fontRegions + 1] = region
        region.SetFontObject, region.SetFont = noop, noop
        region.GetStringWidth = function(self)
            local plain = self:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            return #plain * 5
        end
        return region
    end
    if name then _G[name] = widget end
    widgets[#widgets + 1] = widget
    return widget
end

local function dispatch(event, ...)
    assert(registrations[event]):Fire("OnEvent", event, ...)
end

local function load(path, namespace)
    return assert(loadfile("FluxCraft/" .. path .. ".lua"))("FluxLogistics", namespace)
end

local alice = {key = "alice-world", name = "Alice", currentlyActive = true, mailRecipient = "Alice",
    realm = "World", faction = "Alliance"}
local bob = {key = "bob-world", name = "Bob", mailRecipient = "Bob", realm = "World", faction = "Alliance"}
local inventory = {revision = 1, ready = true, provider = "syndicator", characters = {alice, bob}, byItem = {
    [10] = {
        {characterKey = alice.key, location = "bags", status = "live", available = true, transferable = true, quantity = 2,
            link = "|Hitem:10|h[Cloth]|h"},
        {characterKey = bob.key, location = "bank", status = "cached", available = true, transferable = true, quantity = 3},
    },
}}
local recipes = {revision = 1, byItem = {
    [20] = {{recipeId = 101, characterKey = bob.key, name = "Woven Bag"}},
    [30] = {{recipeId = 102, characterKey = alice.key, name = "Linen Spool"}},
}}

local function quantityFixture()
    local picker = {}
    function picker.Open(anchor, options)
        local maximum = options.getMaximum()
        if not maximum or maximum < 1 then return false end
        picker.anchor, picker.options = anchor, options
        picker.initial = math.min(options.initial or 1, maximum)
        return true
    end
    function picker.IsShown() return picker.options ~= nil end
    function picker.Refresh() return picker.options and picker.options.getMaximum() end
    function picker.Confirm(count)
        local maximum = picker.Refresh()
        if not maximum or count < 1 or count > maximum then return false end
        if not picker.options.submit(count) then return false end
        picker.options = nil
        return true
    end
    function picker.Dismiss() picker.options = nil end
    return picker
end

local function setup(baganatorPresent, savedDB, listeners)
    widgets, registrations = {}, {}
    C_Timer, FluxLogisticsCharacters, FluxLogisticsNetworkTerminal = nil, nil, nil
    FluxLogisticsBaganatorMail, FluxLogisticsStockView = nil, nil
    C_Item = {GetItemIconByID = function(id) return 1000 + id end}
    C_AddOns = {IsAddOnLoaded = function(name) return name == "Baganator" and baganatorPresent end}
    Baganator = baganatorPresent and {} or nil
    local bags = CreateFrame("Frame", "ContainerFrameCombinedBags", UIParent)
    local backpack = CreateFrame("Frame", "ContainerFrame1", UIParent)
    for _, bag in ipairs({bags, backpack}) do
        bag.CloseButton = CreateFrame("Button", nil, bag)
        bag.CloseButton:SetSize(22, 22)
        bag.CloseButton:SetPoint("TOPRIGHT", -2, -2)
    end
    bags.TitleContainer = CreateFrame("Frame", nil, bags)
    local title = bags.TitleContainer:CreateFontString()
    bags.TitleContainer.TitleText = title
    title:SetPoint("CENTER", bags.TitleContainer, "CENTER", 0, 0)
    function title:GetNumPoints()
        local count = 0
        for _ in pairs(self.points) do count = count + 1 end
        return count
    end
    function title:GetPoint(index)
        for point, arguments in pairs(self.points) do
            index = index - 1
            if index == 0 then return point, (table.unpack or unpack)(arguments) end
        end
    end
    backpack.bagID = 0
    NUM_TOTAL_EQUIPPED_BAG_SLOTS, KEYRING_CONTAINER = 5, -2
    ContainerFrame2, ContainerFrame3, ContainerFrame4, ContainerFrame5 = nil, nil, nil, nil
    local ns = {target = "forever", state = {ready = true, db = savedDB or {}},
        NetworkQuantity = quantityFixture(), NetworkInventory = {
        Snapshot = function() return inventory end,
        GetCurrentActor = function() return alice end,
    }, NetworkRecipes = {Snapshot = function() return recipes end}, NetworkOrders = {
        SameWorld = function(first, second)
            return first.realm == second.realm and first.faction == second.faction
        end,
    }}
    if listeners then
        function ns:On(event, listener)
            local callbacks = listeners[event] or {}
            callbacks[#callbacks + 1] = listener
            listeners[event] = callbacks
        end
    end
    for _, module in ipairs({"Locale", "Pricing", "Network", "Graph", "NetworkCraftTooltip", "NetworkGrid", "NetworkUI"}) do
        load(module, ns)
    end
    dispatch("PLAYER_LOGIN")
    return ns, bags, backpack
end

local function isChild(widget, parent, descendants)
    local container = widget.parent
    while descendants and container and container ~= parent do container = container.parent end
    return container == parent
end

local function childButton(parent, label, descendants)
    for _, widget in ipairs(widgets) do
        if isChild(widget, parent, descendants) and widget.kind == "Button" and widget:GetText() == label then return widget end
    end
end

local function bagControl(bag, suffix, label)
    local control = assert(bag["fluxLogistics" .. suffix], "the bag frame owns its " .. label .. " control")
    assert(control:GetParent() == bag and control.tooltipText == label, "the header button has a descriptive label")
    return control
end

local function bagHeader(bag, labels)
    local characters = bagControl(bag, "Characters", labels.characters)
    local bank = bagControl(bag, "Bank", labels.locations.bank)
    local mail = bagControl(bag, "Mail", labels.locations.mail)
    local besideClose = characters.points.RIGHT
    local withinHeader = characters.points.TOPRIGHT
    if bag.CloseButton then
        assert(besideClose and besideClose[1] == bag.CloseButton and besideClose[2] == "LEFT",
            "All Characters is positioned beside the native bag close button")
    else
        assert(withinHeader and withinHeader[1] == bag and withinHeader[2] == "TOPRIGHT"
            and withinHeader[3] < 0 and withinHeader[4] < 0,
            "without a named close button, All Characters remains inside the top of the bag")
    end
    local bankPoint = bank.points.RIGHT
    assert(bankPoint and bankPoint[1] == characters and bankPoint[2] == "LEFT",
        "Bank shares the same header row as All Characters")
    return characters, bank, mail
end

local function visibleTiles(parent)
    local items, count, freeSlots = {}, 0
    for _, widget in ipairs(widgets) do
        if (not parent or isChild(widget, parent, true)) and widget.kind == "Button"
            and widget.icon and widget.count and widget:IsVisible() then
            local record = assert(widget.record, "unused pooled item slots stay hidden")
            local item = record.item
            if record.freeSlots then
                local label = tostring(record.freeSlots) .. (record.freeSlotsPartial and "+" or "")
                assert(not freeSlots and widget.count:GetText() == label and widget.empty:IsShown() and not widget.icon:IsShown(),
                    "physical free space appears once as a count tile")
                freeSlots = record.freeSlots
            end
            if item then
                assert(not items[item.itemID], "a visible grid should paint each indexed item exactly once")
                assert(widget.icon.texture == 1000 + item.itemID)
                items[item.itemID] = widget.count:GetText()
                count = count + 1
            end
        end
    end
    return items, count, freeSlots
end

local function coldStockMetadata(itemID)
    local originalItem, originalCache = Item, C_Item.IsItemDataCachedByID
    local metadata = {callbacks = {}}
    C_Item.IsItemDataCachedByID = function(id)
        if id == itemID then return metadata.loaded == true end
        if originalCache then return originalCache(id) end
        return true
    end
    Item = {CreateFromItemID = function(_, id)
        assert(id == itemID)
        return {ContinueOnItemLoad = function(_, callback)
            metadata.callbacks[#metadata.callbacks + 1] = callback
        end}
    end}
    function metadata:Complete(success)
        self.loaded = success ~= false
        local callback = assert(table.remove(self.callbacks, 1))
        callback()
    end
    function metadata:Restore()
        Item, C_Item.IsItemDataCachedByID = originalItem, originalCache
    end
    return metadata
end

do
    inventory.byItem[11] = {
        {characterKey = alice.key, location = "bags", status = "live", available = true,
            transferable = true, quantity = 7},
    }
    for _, useBaganator in ipairs({true, false}) do
        local fixture = setup(useBaganator)
        local filters, search = {}, fixture.Network.Search
        fixture.Network.Search = function(data, filter, ...)
            filters[#filters + 1] = filter
            return search(data, filter, ...)
        end
        assert(fixture.NetworkUI.OpenItem(10))
        local pane = assert(useBaganator and FluxLogisticsStockView or FluxLogisticsCharacters)
        local items, count = visibleTiles(pane)
        assert(pane:IsShown() and #filters == 1 and filters[1] == "10" and count == 1 and items[10] == "5",
            "opening an item paints only the pre-filtered account stock in either host")
        assert(fixture.NetworkUI.OpenAccountStock() == pane)
        items, count = visibleTiles(pane)
        assert(#filters == 1 and count == 2 and items[11] == "7",
            "ordinary account stock open still clears the item filter")
        pane:Hide()
        assert(fixture.NetworkUI.OpenItem(11))
        items, count = visibleTiles(pane)
        assert(#filters == 2 and filters[2] == "11" and count == 1 and items[11] == "7",
            "reopening the pane applies the new item filter before rendering")
    end
    inventory.byItem[11] = nil
end

local ns, bags, backpack = setup(true)
assert(not bags.fluxLogisticsCharacters and not backpack.fluxLogisticsCharacters,
    "Baganator supplies the sole character entry")
inventory.freeSlots = {[alice.key] = {bags = 17, bank = 0}, [bob.key] = {bags = 12, bank = 6}}
inventory.revision = inventory.revision + 1
ns.NetworkUI.Open("items")
local stock = assert(FluxLogisticsStockView)
local items, count, freeSlots = visibleTiles(stock)
assert(stock:IsShown() and stock.mode == "account" and not FluxLogisticsCharacters
    and count == 1 and items[10] == "5" and freeSlots == 35,
    "with Baganator, opening account stock shows eligible stock directly")
local capacityTile = assert(stock.grid.tiles[2])
assert(capacityTile.record.tooltip == ns.L.network.accountFreeSlots:format("29", "6") and not stock.freeSlots,
    "account capacity follows the items as one empty tile with the bags and bank breakdown")
local accountActions = {}
ns.NetworkOrders.GetAccountStockRequest = function(itemID)
    assert(itemID == 10)
    return 30
end
ns.NetworkOrders.AdjustAccountStockRequest = function(itemID, quantity, clear)
    accountActions[#accountActions + 1] = {itemID = itemID, quantity = quantity, clear = clear}
    return {quantity = quantity}
end
capacityTile:Fire("OnClick", "LeftButton")
capacityTile:Fire("OnClick", "RightButton")
assert(#accountActions == 0, "free slots are informational")
local accountTile = assert(stock.grid.tiles[1])
IsShiftKeyDown = function() return true end
accountTile:Fire("OnClick", "LeftButton")
IsShiftKeyDown = nil
assert(ns.NetworkQuantity.anchor == accountTile and ns.NetworkQuantity.Refresh() == 30
    and not FluxLogisticsCharacters and not FluxLogisticsNetworkTerminal and #accountActions == 0,
    "shift-click opens the quantity picker directly from an Account stock item")
assert(ns.NetworkQuantity.Confirm(30) and #accountActions == 1
    and accountActions[1].itemID == 10 and accountActions[1].quantity == 30 and not accountActions[1].clear,
    "the chosen quantity goes to the multi-character account allocator")
accountTile:Fire("OnClick", "RightButton")
assert(#accountActions == 2 and accountActions[2].clear, "right-click clears only the Account stock request")
assert(not childButton(stock, "Requests"), "Account stock has no Requests launcher")
do
    local metadata = coldStockMetadata(10)
    local formerLimit, formerAdjust = ns.NetworkOrders.GetAccountStockRequest, ns.NetworkOrders.AdjustAccountStockRequest
    ns.NetworkOrders.GetAccountStockRequest = function(itemID)
        return metadata.loaded and formerLimit(itemID) or 0
    end
    ns.NetworkOrders.AdjustAccountStockRequest = function(itemID, quantity, clear)
        if not metadata.loaded and not clear then return nil, "request-stock-unavailable" end
        return formerAdjust(itemID, quantity, clear)
    end
    accountTile:Fire("OnClick", "LeftButton")
    accountTile:Fire("OnClick", "LeftButton")
    assert(#metadata.callbacks == 1 and #accountActions == 2, "one account request waits for the item definition")
    metadata:Complete()
    assert(#accountActions == 3 and accountActions[3].quantity == 1)

    metadata.loaded = false
    IsShiftKeyDown = function() return true end
    accountTile:Fire("OnClick", "LeftButton")
    IsShiftKeyDown = nil
    assert(#metadata.callbacks == 1 and not ns.NetworkQuantity.IsShown())
    metadata:Complete()
    assert(ns.NetworkQuantity.IsShown() and ns.NetworkQuantity.anchor == accountTile and #accountActions == 3,
        "the account amount action retains its original Shift-click intent")
    ns.NetworkQuantity.Dismiss()
    ns.NetworkOrders.GetAccountStockRequest = function() return 0 end
    IsShiftKeyDown = function() return true end
    accountTile:Fire("OnClick", "LeftButton")
    IsShiftKeyDown = nil
    assert(not ns.NetworkQuantity.IsShown() and stock.requestNote ==
        (ns.L.network.errors["request-stock-unavailable"] or "request-stock-unavailable"),
        "known empty account stock reports stock availability")
    ns.NetworkOrders.GetAccountStockRequest, ns.NetworkOrders.AdjustAccountStockRequest = formerLimit, formerAdjust
    metadata:Restore()
end

inventory.byItem[61] = {{characterKey = bob.key, location = "bank", status = "cached", quantity = 1, isBound = true}}
inventory.freeSlots = {[bob.key] = {bank = 21, bankPartial = true}}
inventory.revision = inventory.revision + 1
ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "bank")
items, count, freeSlots = visibleTiles(stock)
assert(stock.mode == "character" and stock.boundFilter:IsShown() and not stock.boundFilter:GetChecked()
    and not stock.storageTabs.bags:IsShown() and count == 1 and items[10] == "3" and freeSlots == 21,
    "Baganator's character inventory opens cached bank stock with the same default filters and capacity")
assert(stock.grid.tiles[2].record.freeSlotsPartial and stock.grid.tiles[2].count:GetText() == "21+",
    "a per-character free-space row carries its partial capacity into the shared grid")
stock.boundFilter:SetChecked(true)
stock.boundFilter:Fire("OnClick")
items, count = visibleTiles(stock)
assert(count == 2 and items[61] == "1", "the integrated inventory can reveal bound stock")
inventory.byItem[61], inventory.freeSlots = nil, nil
inventory.revision = inventory.revision + 1

ns, bags, backpack = setup(false)
local native, nativeBank, nativeMail = bagHeader(bags, ns.L.network)
local separate, separateBank = bagHeader(backpack, ns.L.network)
assert(native:IsVisible() and not separate:IsShown(), "the visible combined bag supplies the character entry")
assert(nativeBank:IsVisible() and not nativeMail:IsShown(), "the native bag shows Bank and hides Mailbox with no observed mail")
assert(bags.TitleContainer.TitleText.points.RIGHT[1] == nativeBank,
    "the bag title stops before the leftmost visible header control")
native:Fire("OnClick")
items, count = visibleTiles(FluxLogisticsCharacters)
assert(not FluxLogisticsStockView and count == 1 and items[10] == "2" and not items[30],
    "native bags open the current character's carried stock")
assert(not FluxLogisticsCharacters.freeSlots, "the native roster has no account-capacity caption")
bags:Hide()
assert(separate:IsVisible() and separateBank:IsVisible(), "the separate backpack supplies both actions when the combined bag closes")
assert(not bags.TitleContainer.TitleText.points.RIGHT
    and bags.TitleContainer.TitleText.points.CENTER[1] == bags.TitleContainer,
    "Blizzard's title placement is restored when the bag no longer hosts the shortcuts")
local fluxBags = CreateFrame("Frame", "FluxCombinedBags", UIParent)
dispatch("ADDON_LOADED", "_FluxUI")
local combinedFallback = bagHeader(fluxBags, ns.L.network)
assert(combinedFallback:IsVisible() and not separate:IsShown(), "the visible FluxUI combined bag is the preferred host")
fluxBags:Hide()
assert(separate:IsVisible(), "closing FluxUI's combined bag restores the native backpack entry")
local higherBag = CreateFrame("Frame", "ContainerFrame2", UIParent)
local bankBag = CreateFrame("Frame", "ContainerFrame3", UIParent)
local keyring = CreateFrame("Frame", "ContainerFrame4", UIParent)
local warbandBag = CreateFrame("Frame", "ContainerFrame5", UIParent)
higherBag.bagID, bankBag.bagID, keyring.bagID, warbandBag.bagID = 5, 6, KEYRING_CONTAINER, 13
dispatch("ADDON_LOADED", "Blizzard_UIPanels_Game")
local higherEntry, higherBank = bagHeader(higherBag, ns.L.network)
assert(separate:IsVisible() and not higherEntry:IsShown(), "the first visible carried bag keeps priority")
backpack:Hide()
assert(higherEntry:IsVisible() and higherBank:IsVisible(), "a higher numbered carried bag hosts the fallback when opened by itself")
assert(not bankBag.fluxLogisticsCharacters and not keyring.fluxLogisticsCharacters and not warbandBag.fluxLogisticsCharacters,
    "character bank, keyring, and Warband containers do not get the fallback")
higherBag:Hide()
higherBag.bagID = 6
higherBag:Show()
assert(not higherEntry:IsShown(), "reusing a carried frame for a bank bag hides its entry")
FluxLogisticsCharacters:Hide()
higherEntry:Fire("OnClick")
assert(not ns.NetworkUI.IsShown(), "a previously attached entry cannot open from a bank bag")
higherBag:Hide()
higherBag.bagID = 3
higherBag:Show()
assert(higherBag.fluxLogisticsCharacters == higherEntry and higherEntry:IsVisible(),
    "reusing the frame for a carried bag restores the same entry")
bankBag:Hide()
bankBag.bagID = 4
bankBag:Show()
assert(bankBag.fluxLogisticsCharacters and not bankBag.fluxLogisticsCharacters:IsShown(),
    "a frame first seen displaying bank stock is still observed for later carried bag use")
backpack:Show()
C_AddOns.IsAddOnLoaded = function(name) return name == "Baganator" end
dispatch("ADDON_LOADED", "Baganator")
assert(not native:IsShown() and not separate:IsShown() and not higherEntry:IsShown(),
    "loading Baganator hides the previously attached native fallback")
C_AddOns.IsAddOnLoaded = function() return false end
dispatch("ADDON_LOADED", "Baganator")

local terminal = assert(FluxLogisticsCharacters)
terminal:Hide()
ns.NetworkUI.Open("orders")
assert(not terminal:IsShown() and not ns.NetworkUI.OpenOrder and not childButton(terminal, "Requests"),
    "All Characters has no Requests launcher or page")

local mailboxOpen, receiving = true, false
local stageAttempts, inboxScans, collectAttempts = 0, 0, 0
ns.NetworkFollowup = {
    ReconcileMailbox = function() inboxScans = inboxScans + 1 end,
    AutoCollectAtMailbox = function(closed)
        if closed or not mailboxOpen then return false end
        collectAttempts = collectAttempts + 1
        return receiving
    end,
    AutoStageAtMailbox = function(closed)
        if not closed and mailboxOpen then stageAttempts = stageAttempts + 1 end
    end,
}
MailFrame = {IsShown = function() return mailboxOpen end}
dispatch("MAIL_SHOW")
assert(stageAttempts == 1 and inboxScans == 1 and collectAttempts == 1 and not terminal:IsShown(),
    "opening mail immediately checks collection and starts outbound processing from a closed inventory")
dispatch("MAIL_SEND_INFO_UPDATE")
dispatch("BAG_UPDATE_DELAYED")
assert(stageAttempts == 3, "native draft and carried-stock updates wake outbound processing")
Enum = {PlayerInteractionType = {MailInfo = 5}}
dispatch("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5)
assert(stageAttempts == 4 and inboxScans == 2, "the mailbox interaction also starts automatic processing")
dispatch("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 6)
mailboxOpen = false
dispatch("BAG_UPDATE_DELAYED")
assert(stageAttempts == 4, "other interactions and closed mailboxes do not wake mail automation")

mailboxOpen, receiving = true, true
local beforeCollect = collectAttempts
dispatch("MAIL_INBOX_UPDATE")
assert(collectAttempts == beforeCollect + 1 and stageAttempts == 4,
    "verified inbound work runs before any outbound draft")
local nestedUpdate = false
ns.NetworkFollowup.AutoCollectAtMailbox = function()
    collectAttempts = collectAttempts + 1
    if not nestedUpdate then
        nestedUpdate = true
        dispatch("MAIL_INBOX_UPDATE")
    end
    return true
end
dispatch("MAIL_INBOX_UPDATE")
assert(collectAttempts == beforeCollect + 3 and stageAttempts == 4 and not terminal:IsShown(),
    "a native update during collection schedules one more pass with the stock view still closed")
MailFrame, Enum = nil, nil

local sendReason, sendClicks = "mail-send-waiting", 0
ns.NetworkFollowup.Click = function(selection)
    assert(selection.phase == "send-mail")
    sendClicks = sendClicks + 1
    return sendReason == nil, sendReason, 43
end
assert(ns.NetworkUI.OpenCharacterAction({phase = "send-mail"}) and not terminal:IsShown(),
    "a Send mail click waiting for native readiness leaves the mailbox in view")
sendReason = nil
assert(ns.NetworkUI.OpenCharacterAction({phase = "send-mail"}) and sendClicks == 2 and not terminal:IsShown(),
    "the pending Send mail action dispatches directly without opening the requests window")

local bankReason, bankStatus
ns.NetworkFollowup.Click = function(selection)
    assert(selection.phase == "retrieve-bank")
    return not bankReason, bankReason, 43
end
UIErrorsFrame = {AddMessage = function() error("request messages must stay off the middle of the screen") end}
DEFAULT_CHAT_FRAME = {AddMessage = function(_, message) bankStatus = message end}
assert(ns.NetworkUI.OpenCharacterAction({phase = "retrieve-bank"}) and not terminal:IsShown(),
    "a successful withdrawal keeps the bank in view")
bankReason = "bank-not-open"
assert(not ns.NetworkUI.OpenCharacterAction({phase = "retrieve-bank"}) and bankStatus == ns.L.network.errors[bankReason]
    and not terminal:IsShown(), "bank errors show while the inventory stays closed")
UIErrorsFrame, DEFAULT_CHAT_FRAME = nil, nil

local handoffClicks, pendingRefreshes = 0, 0
ns.NetworkFollowup.Click = function(selection)
    assert(selection.phase == "log-out" and selection.actorKey == bob.key)
    handoffClicks = handoffClicks + 1
    return true, nil, 43
end
FluxAuctionRestock = {Followup = {Refresh = function() pendingRefreshes = pendingRefreshes + 1 end}}
assert(ns.NetworkUI.OpenCharacterAction({phase = "log-out", actorKey = bob.key})
    and handoffClicks == 1 and not terminal:IsShown(), "a logout handoff runs through Pending while the inventory stays closed")
ns.NetworkUI.RefreshPendingCharacterAction()
assert(pendingRefreshes == 2, "a handoff timeout can refresh the FluxUI button while the inventory is closed")
do
    local oldStorage, relayRows, resume = ns.MailStorage
    ns.MailStorage = {
        GetRelayActions = function() return {{id = "relay-1", phase = "retry", active = true}} end,
        ResumeRelay = function() error("automatic relay waiting must not publish a manual action") end,
    }
    FluxAuctionRestock.Followup.SetStorageRelayActions = function(actions, action)
        relayRows, resume = actions, action
    end
    ns.NetworkUI.RefreshPendingCharacterAction()
    assert(#relayRows == 1 and not relayRows[1].canResume and resume == nil,
        "an active storage relay is informational while waiting for automatic continuation")
    assert(relayRows[1].help:lower():find("mailbox", 1, true) and not terminal:IsShown(),
        "waiting relay guidance is available through Pending while the inventory stays closed")
    ns.MailStorage = oldStorage
end
FluxAuctionRestock = nil

local originalRequestLimit = ns.Network.GetStockRequestLimit
local inBags, available, checked, requested = 10, 30, 0, {}
ns.Network.GetStockRequestLimit = function(data, itemID, recipientKey, sourceKey, location)
    assert(data.byItem[itemID] and itemID == 10 and recipientKey == alice.key and sourceKey == bob.key and location == "bags-bank")
    checked = checked + 1
    return inBags + available, {bags = inBags, bank = available}
end
ns.NetworkOrders.Create = function(args)
    requested[#requested + 1] = args
    return {id = 44, quantity = args.quantity}
end
ns.NetworkOrders.AdjustStockRequest = function(itemID, sourceKey, location, count)
    return ns.NetworkOrders.Create({kind = "item", itemID = itemID, sourceKey = sourceKey,
        requesterKey = alice.key, sourceLocation = location, quantity = count})
end
assert(ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack))
local picker = ns.NetworkQuantity
assert(picker.IsShown() and not terminal:IsShown() and picker.anchor == backpack
    and picker.Refresh() == 40 and picker.initial == 1,
    "the common quantity picker receives a source-specific limit while the inventory stays closed")
inBags, available = 0, 18
assert(picker.Refresh() == 18 and #requested == 0, "Max checks the latest bank stock while the picker is open")
available = 12
local beforeLimitChange = checked
assert(not picker.Confirm(18) and checked > beforeLimitChange and picker.IsShown() and #requested == 0,
    "submission rechecks source stock and rejects a quantity that no longer fits")
assert(picker.Refresh() == 12 and picker.Confirm(7))
local order = assert(requested[1])
assert(#requested == 1 and order.kind == "item" and order.itemID == 10 and order.sourceKey == bob.key
    and order.requesterKey == alice.key and order.sourceLocation == "bags-bank" and order.quantity == 7,
    "confirming creates one combined request for the exact character")
assert(not picker.IsShown() and not terminal:IsShown(), "creating a source request leaves the inventory closed")
available = 0
assert(not ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack) and not picker.IsShown() and #requested == 1,
    "the picker cannot open for depleted stock")
inBags, available = 10, 180
ns.NetworkOrders.GetRequestedSourceCount = function() return 1 end
assert(ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack) and picker.Refresh() == 189,
    "Max adds only stock left after an existing reservation")
picker.Dismiss()
ns.NetworkOrders.GetRequestedSourceCount = nil
do
    local metadata = coldStockMetadata(10)
    local formerAdjust = ns.NetworkOrders.AdjustStockRequest
    ns.NetworkOrders.AdjustStockRequest = function(...)
        if not metadata.loaded then return nil, "request-stock-unavailable" end
        return formerAdjust(...)
    end
    inBags, available = 0, 0
    assert(ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack))
    assert(ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack))
    assert(#metadata.callbacks == 1 and not picker.IsShown())
    available = 18
    metadata:Complete()
    assert(picker.IsShown() and picker.anchor == backpack and picker.Refresh() == 18)
    picker.Dismiss()

    metadata.loaded = false
    local previous = #requested
    assert(ns.NetworkUI.ClickStockRequest(10, bob.key, "bags-bank", "LeftButton"))
    assert(ns.NetworkUI.ClickStockRequest(10, bob.key, "bags-bank", "LeftButton"))
    assert(#metadata.callbacks == 1 and #requested == previous)
    metadata:Complete()
    local admitted = requested[previous + 1]
    assert(#requested == previous + 1 and admitted.requesterKey == alice.key
        and admitted.sourceKey == bob.key and admitted.sourceLocation == "bags-bank" and admitted.quantity == 1)

    metadata.loaded = false
    assert(ns.NetworkUI.ClickStockRequest(10, bob.key, "bags-bank", "LeftButton"))
    metadata:Complete(false)
    assert(#metadata.callbacks == 0 and #requested == previous + 1,
        "an unresolved item does not queue another retry")
    local originalErrors, reported = ns.L.network.errors
    ns.L.network.errors = setmetatable({}, {__index = function(_, reason)
        reported = reason
        return originalErrors[reason]
    end})
    metadata.loaded = true
    inBags, available = 0, 0
    assert(not ns.NetworkUI.OpenStockRequest(10, bob.key, "bags-bank", backpack)
        and reported == "request-stock-unavailable" and #metadata.callbacks == 0,
        "known empty same-world stock reports stock availability")
    ns.L.network.errors = originalErrors
    requested[previous + 1] = nil
    inBags, available = 10, 180
    ns.NetworkOrders.AdjustStockRequest = formerAdjust
    metadata:Restore()
end
ns.Network.GetStockRequestLimit = originalRequestLimit

local cloth = inventory.byItem[10]
cloth[#cloth + 1] = {characterKey = alice.key, location = "bank", status = "cached", available = true,
    transferable = true, quantity = 9}
cloth[#cloth + 1] = {characterKey = alice.key, location = "mail", status = "expected", transferable = true, quantity = 4}
cloth[#cloth + 1] = {location = "warband", status = "cached", quantity = 17}
inventory.warbandCoverage = "cached"
inventory.warbandSupported = true
inventory.revision = inventory.revision + 1
backpack:SetSize(260, 410)
backpack.left, backpack.top = 1270, 840

local backpackBank = bagControl(backpack, "Bank", ns.L.network.locations.bank)
local backpackMail = bagControl(backpack, "Mail", ns.L.network.locations.mail)
assert(backpackBank:IsVisible() and not backpackMail:IsShown(), "expected mail cannot make the fallback mailbox available")
inventory.freeSlots = {[alice.key] = {bags = 17, bank = 38}}
inventory.revision = inventory.revision + 1
backpackBank:Fire("OnClick")
items, count, freeSlots = visibleTiles(terminal)
local bankFilter = assert(childButton(terminal, ns.L.network.locations.bank))
local bagsFilter = assert(childButton(terminal, ns.L.network.locations.bags))
assert(terminal:IsShown() and not FluxLogisticsStockView and not bankFilter.enabled
    and not bagsFilter:IsShown() and count == 1 and items[10] == "9" and freeSlots == 38,
    "the Bank shortcut shows cached bank stock and one free-space count without the redundant Bags tab")

local function visibleItemTile(window, itemID)
    for _, widget in ipairs(widgets) do
        if isChild(widget, window, true) and widget:IsVisible() and widget.record
            and widget.record.item and widget.record.item.itemID == itemID and widget.icon then return widget end
    end
end

local adjustments = {}
ns.NetworkOrders.AdjustStockRequest = function(itemID, sourceKey, location, quantity, clear)
    adjustments[#adjustments + 1] = {itemID = itemID, sourceKey = sourceKey, location = location,
        quantity = quantity, clear = clear}
    return {id = 45, quantity = quantity}
end
assert(not FluxAuctionRestock, "a FluxUI restock target is unnecessary for a local source request")
assert(visibleItemTile(terminal, 10)):Fire("OnClick", "LeftButton")
local bankRequest = assert(adjustments[1], "the current character's Bank tile creates a request")
assert(bankRequest.itemID == 10 and bankRequest.sourceKey == alice.key and bankRequest.location == "bank"
    and bankRequest.quantity == 1 and not bankRequest.clear, "own bank stock requests withdraw one unit from the Bank")

terminal:Hide()
cloth[#cloth - 1].status = "cached"
inventory.revision = inventory.revision + 1
backpack:Hide()
backpack:Show()
assert(backpackMail:IsVisible(), "known mail makes the native Mailbox button available")
backpackMail:Fire("OnClick")
items, count, freeSlots = visibleTiles(terminal)
assert(terminal:IsShown() and not FluxLogisticsBaganatorMail and count == 1 and items[10] == "4" and not freeSlots,
    "the Mailbox bag button opens the same character window with observed mail")
local previousShiftState = IsShiftKeyDown
IsShiftKeyDown = function() return true end
assert(visibleItemTile(terminal, 10)):Fire("OnClick", "LeftButton")
IsShiftKeyDown = previousShiftState
assert(picker.IsShown() and picker.Refresh() == 4,
    "shift-clicking your own mail opens the shared picker for the observed mailbox stock")
assert(picker.Confirm(3))
local mailRequest = assert(adjustments[2], "the current character's Mail tile creates a request")
assert(mailRequest.itemID == 10 and mailRequest.sourceKey == alice.key and mailRequest.location == "mail"
    and mailRequest.quantity == 3 and not mailRequest.clear and not picker.IsShown(),
    "own mailbox stock requests use the exact quantity and location")

bagsFilter:Fire("OnClick")
assert(visibleItemTile(terminal, 10)):Fire("OnClick", "LeftButton")
assert(#adjustments == 2, "stock already carried by the current character does not create a retrieval request")
ns.NetworkOrders.AdjustStockRequest = nil
terminal:Hide()

ns.NetworkUI.OpenCharacter(alice.key, false, backpack)
local characterWidth = terminal:GetWidth()
for _, storage in ipairs({{"bags", "2", 17}, {"bank", "9", 38}, {"mail", "4"}, {"warband", "17"}}) do
    local tab = assert(childButton(terminal, ns.L.network.locations[storage[1]], true))
    assert(tab:IsVisible() and tab:GetParent() == terminal, "the unified window offers the " .. storage[1] .. " tab")
    tab:Fire("OnClick")
    items, count, freeSlots = visibleTiles(terminal)
    assert(count == 1 and items[10] == storage[2] and freeSlots == storage[3],
        storage[1] .. " displays the selected stock and available capacity")
end
local function assertVisiblePlacement(window, width)
    local point = assert(window.points.TOPLEFT, "the window has a screen-relative placement")
    assert(point[1] == UIParent and point[2] == "BOTTOMLEFT")
    local scale = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local x, y = point[3] * scale, point[4] * scale
    assert(x >= 0 and x + width * scale <= UIParent:GetWidth() + 0.001
        and y <= UIParent:GetHeight() + 0.001 and y + 0.001 >= window:GetHeight() * scale,
        "the window stays fully on screen at its effective scale")
    return x, scale
end
local function assertCompactPlacement() return assertVisiblePlacement(terminal, characterWidth) end
local warbandTab = assert(childButton(terminal, ns.L.network.locations.warband, true))
inventory.warbandSupported = false
inventory.revision = inventory.revision + 1
ns.NetworkUI.Refresh()
items, count = visibleTiles()
assert(not warbandTab:IsShown() and count == 1 and items[10] == "15",
    "cached Warband coverage falls back to All items on an unsupported client")
inventory.warbandSupported = true
inventory.revision = inventory.revision + 1
ns.NetworkUI.Refresh()
assert(warbandTab:IsVisible(), "a supported client can open the shared bank again")
local left = assertCompactPlacement()
assert(left + characterWidth <= backpack:GetLeft() or left >= backpack:GetRight(),
    "the character window avoids covering the bag when a side has enough space")
backpack.left = 42
ns.NetworkUI.OpenCharacter(alice.key, false, backpack)
assert(assertCompactPlacement() >= backpack:GetRight(),
    "the compact group switches to the right of a bag on the left edge")
backpack.left, backpack.top = 560, UIParent:GetHeight() + 90
backpack:SetWidth(500)
ns.NetworkUI.OpenCharacter(alice.key, false, backpack)
assertCompactPlacement()

local characters = inventory.characters
characters[#characters + 1] = {key = "z-bob-two-world", name = "Bob Two"}
for index = 1, 16 do
    characters[#characters + 1] = {key = "spare-" .. index, name = "Spare " .. index}
end
local last = {key = "zed-last-world", name = "Zed Last"}
characters[#characters + 1] = last
inventory.byItem[16] = {{characterKey = bob.key, location = "bags", status = "cached", quantity = 8}}
inventory.revision = inventory.revision + 1
local function visibleActorRow(key)
    for _, widget in ipairs(widgets) do
        local actor = widget.record and widget.record.actor
        if actor and actor.key == key and widget:IsVisible() then return widget end
    end
end
local aliceRow = assert(visibleActorRow(alice.key), "the current character appears in the roster")
assert(aliceRow.template == nil and aliceRow.highlight:IsShown(), "character selection uses a flat row with a highlight")
aliceRow:Fire("OnClick", "RightButton")
items, count, freeSlots = visibleTiles(terminal)
local allFilter = assert(childButton(terminal, ns.L.network.storageAll))
assert(terminal:IsShown() and not FluxLogisticsStockView and not allFilter.enabled
    and count == 1 and items[10] == "15" and freeSlots == 55,
    "right-clicking a roster row shows combined stock and one free-space count in the same window")
bankFilter:Fire("OnClick")
items, count = visibleTiles(terminal)
assert(not bankFilter.enabled and count == 1 and items[10] == "9", "the combined window can filter to bank stock")

local accountButton = assert(childButton(terminal, ns.L.network.accountStock))
accountButton:Fire("OnClick")
items, count, freeSlots = visibleTiles(terminal)
assert(terminal:IsShown() and not FluxLogisticsStockView and accountButton.highlight:IsShown()
    and count == 1 and items[10] == "18" and freeSlots == 55,
    "standalone Account stock has one empty tile for all observed personal slots")
inventory.freeSlots[bob.key] = {bags = 12, bank = 6}
inventory.revision = inventory.revision + 1
dispatch("BAG_UPDATE_DELAYED")
items, count, freeSlots = visibleTiles(terminal)
assert(count == 1 and freeSlots == 73, "the account tile updates as the other character's capacity is observed")
inventory.freeSlots[bob.key] = nil
inventory.revision = inventory.revision + 1
assert(not bankFilter:IsShown(), "the account total does not display character storage filters")
local oldWidth, oldHeight = UIParent:GetWidth(), UIParent:GetHeight()
UIParent:SetSize(350, 285)
dispatch("DISPLAY_SIZE_CHANGED")
local _, compactStockScale = assertCompactPlacement()
assert(compactStockScale < 1 and accountButton.highlight:IsShown(), "account stock fits while retaining its selection")
UIParent:SetSize(oldWidth, oldHeight)
dispatch("UI_SCALE_CHANGED")
local _, restoredStockScale = assertCompactPlacement()
assert(restoredStockScale == 1, "the account stock returns to normal scale when it fits")
do
    local getLeft, getTop = terminal.GetLeft, terminal.GetTop
    function terminal:GetLeft()
        local anchor = self.points.TOPLEFT
        return anchor and anchor[3] or getLeft(self)
    end
    function terminal:GetTop()
        local anchor = self.points.TOPLEFT
        return anchor and anchor[4] or getTop(self)
    end
    dispatch("DISPLAY_SIZE_CHANGED")
    local original, writes = {}, 0
    for _, method in ipairs({"SetScale", "ClearAllPoints", "SetPoint"}) do
        local apply = terminal[method]
        original[method] = apply
        terminal[method] = function(...)
            writes = writes + 1
            return apply(...)
        end
    end
    dispatch("DISPLAY_SIZE_CHANGED")
    dispatch("UI_SCALE_CHANGED")
    assert(writes == 0, "matching native stock geometry skips the scale and anchor writes")

    original.SetPoint(terminal, "BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", 1, 2)
    dispatch("DISPLAY_SIZE_CHANGED")
    assert(writes == 3 and terminal:GetNumPoints() == 1,
        "an extra native anchor restores the full scale and anchor write path")
    assertCompactPlacement()
    dispatch("UI_SCALE_CHANGED")
    assert(writes == 3, "the repaired pose also skips the next matching notification")
    for method, apply in pairs(original) do terminal[method] = apply end
    terminal.GetLeft, terminal.GetTop = getLeft, getTop
end
terminal:Hide()

inventory.byItem[61] = {
    {characterKey = alice.key, location = "bags", status = "live", quantity = 1, isBound = true},
    {characterKey = bob.key, location = "bags", status = "cached", quantity = 2, isBound = true},
    {characterKey = bob.key, location = "bags", status = "cached", quantity = 3, isBound = false},
}
inventory.revision = inventory.revision + 1
local boundToggle
for _, widget in ipairs(widgets) do
    if widget.parent == terminal and widget.kind == "CheckButton" and widget.caption
        and widget.caption:GetText() == ns.L.network.showBoundStock then boundToggle = widget; break end
end
assert(boundToggle, "character inventory has a Show bound items checkbox")
ns.NetworkUI.OpenCharacter(alice.key, false, backpack)
bagsFilter:Fire("OnClick")
items = visibleTiles(terminal)
assert(boundToggle:GetChecked() and items[61] == "1", "current inventory includes bound stock by default")
ns.NetworkUI.OpenCharacter(bob.key, false, backpack)
items = visibleTiles(terminal)
assert(not boundToggle:GetChecked() and items[61] == "3", "an alt's bound quantity is hidden by default")
boundToggle:SetChecked(true)
boundToggle:Fire("OnClick")
items = visibleTiles(terminal)
assert(items[61] == "5", "checking Show bound items restores the alt's bound quantity")
boundToggle:SetChecked(false)
boundToggle:Fire("OnClick")
items = visibleTiles(terminal)
assert(items[61] == "3", "unchecking Show bound items reapplies the alt's filter")
inventory.byItem[61] = nil
inventory.revision = inventory.revision + 1

ns.NetworkUI.OpenCharacter(last.key, false, backpack)
local lastRow = assert(visibleActorRow(last.key), "opening an actor below the first page scrolls them into view")
assert(lastRow.highlight:IsShown(), "the visible actor row highlights the selected character")
do
    local lower, actorKeyReads = string.lower, 0
    string.lower = function(value)
        if value == alice.key or value == bob.key or value == last.key then actorKeyReads = actorKeyReads + 1 end
        return lower(value)
    end
    local refreshed, failure = pcall(ns.NetworkUI.Refresh)
    string.lower = lower
    assert(refreshed, failure)
    assert(actorKeyReads == 0 and visibleActorRow(last.key) == lastRow and lastRow.highlight:IsShown(),
        "a blank search keeps the current page and selection without matching every actor")
end
local rosterSearch
for _, widget in ipairs(widgets) do
    if widget.parent == terminal and widget.template == "SearchBoxTemplate" then rosterSearch = widget; break end
end
assert(rosterSearch, "the roster has a character search")
rosterSearch:SetText("bOB")
rosterSearch:Fire("OnTextChanged", true)
local bobRow = assert(visibleActorRow(bob.key), "the filtered roster shows the first matching character")
assert(not visibleActorRow(last.key) and bobRow.highlight:IsShown(),
    "filtering selects and highlights the first matching actor when the previous actor disappears")
items, count = visibleTiles()
assert(count == 1 and items[16] == "8", "the inventory updates to the filtered selection in the same window")
rosterSearch:SetText("does-not-match-fixture-character")
rosterSearch:Fire("OnTextChanged", true)
_, count = visibleTiles()
assert(not visibleActorRow(bob.key) and count == 0, "an empty roster filter clears the previous actor's stock")
local screenWidth, screenHeight = UIParent:GetWidth(), UIParent:GetHeight()
ns.NetworkUI.OpenCharacter(bob.key, false, backpack)
UIParent:SetSize(680, 430)
dispatch("DISPLAY_SIZE_CHANGED")
local _, smallScale = assertCompactPlacement()
assert(smallScale < 1 and bankFilter:IsVisible() and bankFilter:GetEffectiveScale() == terminal:GetEffectiveScale(),
    "reducing the viewport scales one roster and inventory window together")
terminal:Fire("OnDragStop")
assertCompactPlacement()
UIParent:SetSize(screenWidth, screenHeight)
dispatch("UI_SCALE_CHANGED")
local _, restoredScale = assertCompactPlacement()
assert(restoredScale == 1, "the window returns to normal scale when it fits")
terminal:Hide()

inventory.byItem[17] = {
    {characterKey = bob.key, location = "mail", status = "cached", quantity = 3},
    {characterKey = bob.key, location = "mail", status = "expected", quantity = 2},
}
inventory.byItem[18] = {
    {characterKey = bob.key, location = "mail", status = "expired", quantity = 1},
    {characterKey = bob.key, location = "bank", status = "cached", quantity = 20},
}
inventory.revision = inventory.revision + 1
ns.NetworkUI.ToggleBaganatorMail(bob.key, backpack)
local mailPane = assert(FluxLogisticsBaganatorMail, "Baganator gets a separate Mail companion")
assert(mailPane:IsShown() and not terminal:IsShown(), "the Mail companion opens without the Terminal")
assert(not mailPane.boundFilter and mailPane.search:GetWidth() == mailPane:GetWidth() - 30,
    "the mail companion gives the search field the space formerly occupied by the bound-items filter")
UIParent:SetSize(300, 255)
dispatch("DISPLAY_SIZE_CHANGED")
local _, smallMailScale = assertVisiblePlacement(mailPane, 360)
assert(smallMailScale < 1 and mailPane.actorKey == bob.key, "mail fits without changing the selected character")
UIParent:SetSize(screenWidth, screenHeight)
dispatch("UI_SCALE_CHANGED")
local _, restoredMailScale = assertVisiblePlacement(mailPane, 360)
assert(restoredMailScale == 1, "the mailbox returns to normal scale when it fits")
items, count = visibleTiles()
assert(count == 1 and items[17] == "5" and not items[10] and not items[18],
    "the Mail companion shows the selected alt's live or cached mail and incoming quantity with no expired or bank stock")
local requestedMail = 0
UIErrorsFrame = {AddMessage = function() error("Baganator requests must stay off the middle of the screen") end}
DEFAULT_CHAT_FRAME = {AddMessage = function() error("successful quick requests and empty clears need no popup or chat line") end}
ns.NetworkOrders.GetRequestedStock = function(actor, location)
    if actor == bob.key and location == "mail" then return {[17] = requestedMail} end
end
ns.NetworkOrders.AdjustStockRequest = function(itemID, actor, location, quantity, clear)
    assert(itemID == 17 and actor == bob.key and location == "mail" and quantity == 1)
    if clear and requestedMail == 0 then return nil, "request-nothing-to-clear" end
    requestedMail = clear and 0 or requestedMail + quantity
    return {quantity = requestedMail}
end
local mailTile = mailPane.grid.tiles[1]
mailTile:Fire("OnClick", "LeftButton")
mailTile:Fire("OnClick", "LeftButton")
ns.NetworkUI.UpdateBaganatorMail(bob.key, backpack)
assert(mailTile.requested:GetText() == "2" and mailTile.count:GetText() == "5")
mailTile:Fire("OnClick", "RightButton")
mailTile:Fire("OnClick", "RightButton")
ns.NetworkUI.UpdateBaganatorMail(bob.key, backpack)
assert(mailTile.requested:GetText() == "")
UIErrorsFrame, DEFAULT_CHAT_FRAME = nil, nil
mailPane.search:SetText("does-not-match-fixture-stock")
mailPane.search:Fire("OnTextChanged", true)
_, count = visibleTiles()
assert(count == 0, "search filters the Mail companion's item grid")
mailPane.search:SetText("")
mailPane.search:Fire("OnTextChanged", true)
ns.NetworkUI.UpdateBaganatorMail(alice.key, bags)
ns.NetworkUI.CloseBaganatorMail(bags)
items, count = visibleTiles()
assert(mailPane:IsShown() and count == 1 and items[17] == "5",
    "another bag host cannot retarget or close the visible Mail companion")
ns.NetworkUI.UpdateBaganatorMail(alice.key, backpack)
items, count = visibleTiles()
assert(count == 1 and items[10] == "4" and not items[17], "the owning bag host can retarget the companion")
ns.NetworkUI.CloseBaganatorMail(backpack)
assert(not mailPane:IsShown() and not terminal:IsShown(), "closing the owning bag hides its Mail companion")
ns.NetworkUI.ToggleBaganatorMail(bob.key, backpack)
ns.NetworkUI.ToggleBaganatorMail(bob.key, backpack)
assert(not mailPane:IsShown() and not terminal:IsShown(), "the same host button toggles the separate Mail window")

local storedMail = {characterKey = bob.key, location = "mail", status = "cached", quantity = 9, transferable = true}
inventory.byItem[19] = {
    {characterKey = bob.key, location = "mail", status = "expected", quantity = 2},
    {characterKey = bob.key, location = "mail", status = "expired", quantity = 4},
    storedMail,
    {characterKey = bob.key, location = "mail", status = "expected", quantity = 2},
}
inventory.revision = inventory.revision + 1
ns.Network.TransferSources = function(_, itemID, recipientKey)
    if itemID == 19 and recipientKey == alice.key then
        return {{characterKey = bob.key, location = "mail", quantity = storedMail.quantity}}
    end
    return {}
end
assert(ns.NetworkUI.OpenItem(19))
items, count = visibleTiles(terminal)
assert(count == 1 and items[19] == "9" and not FluxLogisticsNetworkTerminal,
    "a deep link opens the filtered Account stock view with only observed mail")

local linkedJob = {id = 70, status = "queued"}
local mailRequirement = {id = 71, job = linkedJob, itemID = 19, requirement = {}}
alice.scopeVerified = true
ns.Queue = {
    GetJob = function(id) if id == linkedJob.id then return linkedJob end end,
    HasIssuedAcquisition = function() return false end,
    GetRequirements = function() return {mailRequirement} end,
    AcquisitionRemaining = function() return 4 end,
}
ns.NetworkOrders.GetOpen = function() return {} end
ns.NetworkOrders.Get = noop
local linkedMetadata = coldStockMetadata(mailRequirement.itemID)
local formerTransfer = ns.Network.TransferSources
ns.Network.TransferSources = function(...)
    return linkedMetadata.loaded and formerTransfer(...) or {}
end
assert(ns.NetworkUI.OpenQueueSupply(mailRequirement) and ns.NetworkUI.OpenQueueSupply(mailRequirement))
assert(#linkedMetadata.callbacks == 1 and not picker.IsShown())
linkedMetadata:Complete()
ns.Network.TransferSources = formerTransfer
linkedMetadata:Restore()
assert(picker.IsShown() and picker.Refresh() == 4,
    "a queue-linked mailbox source opens the same quantity picker with the requirement cap")
storedMail.quantity = 6
inventory.revision = inventory.revision + 1
ns.NetworkUI.Refresh()
assert(picker.Refresh() == 4, "availability changes revalidate the linked quantity")
local earlierRequests = #requested
assert(picker.Confirm(4) and not FluxLogisticsNetworkTerminal)
local linkedMail = requested[earlierRequests + 1]
assert(linkedMail and linkedMail.sourceKey == bob.key and linkedMail.sourceLocation == "mail"
    and linkedMail.quantity == 4 and linkedMail.linkedJobID == linkedJob.id and linkedMail.linkedRequirementID == mailRequirement.id,
    "the linked request preserves the actor, mailbox, amount and queue requirement")
assert(not ns.NetworkUI.OpenQueueSupply(mailRequirement, true) and not picker.IsShown(),
    "looking up a planned route without an order does not create a duplicate request")
ns.NetworkOrders.GetOpen = function() return {linkedMail} end
assert(ns.NetworkUI.OpenQueueSupply(mailRequirement, true) and terminal:IsShown() and not picker.IsShown(),
    "an existing linked order opens filtered Account stock without a request window or a new quantity prompt")
items, count = visibleTiles(terminal)
assert(count == 1 and items[19] == "6" and not childButton(terminal, "Requests"))

do
    local function holding(id, name, actor, location, quantity, quality)
        return {characterKey = actor.key, location = location, status = "cached", available = true, transferable = true,
            quantity = quantity, quality = quality, link = ("|Hitem:%d|h[%s]|h"):format(id, name)}
    end
    inventory = {revision = 1, ready = true, provider = "syndicator", characters = {alice, bob},
        freeSlots = {[alice.key] = {bags = 8, bank = 20}}, byItem = {
            [101] = {holding(101, "Aegis", alice, "bags", 4, 4)},
            [102] = {holding(102, "Bark", alice, "bank", 10, 1)},
            [103] = {holding(103, "Copper", alice, "bags", 1, 2), holding(103, "Copper", bob, "bags", 2, 2)},
        }}
    recipes = {revision = 1, byItem = {}}
    FluxCombinedBags = nil
    alice.race, alice.sex, bob.class = "Human", 3, "WARRIOR"
    alice.professions = {{name = "Fixture Tailoring"}}
    C_Texture = {GetAtlasInfo = function(atlas)
        return atlas == "raceicon-human-female" or atlas == "classicon-warrior"
    end}

    local function orderedStock(window)
        local order = {}
        for _, widget in ipairs(widgets) do
            if isChild(widget, window, true) and widget.icon and widget.count and widget.record and widget:IsVisible() then
                local record = widget.record
                order[#order + 1] = record.item and record.item.itemID or "free:" .. record.freeSlots
            end
        end
        return table.concat(order, ",")
    end

    local function checkStockSort(window, labels, suffix)
        local function click(label)
            local control = assert(childButton(window, label, true), "missing sort control " .. label)
            assert(control:IsVisible())
            control:Fire("OnClick")
        end
        local function mode(currentMode)
            click(labels.stockSortBy:format(labels.stockSortModes[currentMode]))
        end
        assert(orderedStock(window) == "101,102,103" .. suffix, "Name sorts A to Z by default")
        click(labels.stockSortAsc)
        assert(orderedStock(window) == "103,102,101" .. suffix, "Name supports Z to A")
        mode("name")
        assert(orderedStock(window) == "102,101,103" .. suffix, "Quantity starts with the highest total")
        click(labels.stockSortDesc)
        assert(orderedStock(window) == "103,101,102" .. suffix, "Quantity can start with the lowest total")
        mode("quantity")
        assert(orderedStock(window) == "101,103,102" .. suffix, "Rarity starts with highest quality")
        click(labels.stockSortDesc)
        assert(orderedStock(window) == "102,103,101" .. suffix, "Rarity can start with lowest quality")
    end

    local function boundControl(window)
        for _, widget in ipairs(widgets) do
            if widget.parent == window and widget.kind == "CheckButton" and widget.caption
                and widget.caption:GetText() == ns.L.network.showBoundStock then return widget end
        end
        error("missing Show bound items control")
    end

    local function savedCopy()
        local accountDB = {networkInventoryView = {}}
        for key, value in pairs(ns.state.db.networkInventoryView) do
            assert(type(value) == "boolean" or type(value) == "number" or type(value) == "string")
            accountDB.networkInventoryView[key] = value
        end
        return accountDB
    end

    local edited, opened = {}, 0
    dofile("../_FluxUI/ExtraButtonSystem/Shared/FluxConsumablesGridUI.lua")
    local previousOptions = FluxOptions
    local previousDropdown = FluxBlizzardDropdown
    FluxOptions = {ShowConfig = function() opened = opened + 1 end}
    FluxBlizzardDropdown = {Create = function(parent, name)
        local dropdown = CreateFrame("Frame", name, parent)
        dropdown.FluxSetText = dropdown.SetText
        function dropdown:FluxSetMenu(entries)
            self.entries = entries
            assert(#entries() > 1, "menu is safe to build immediately")
        end
        return dropdown
    end}
    local function installRestock(namespace)
        local profiles = {
            [alice.key] = {pending = {}, conflicts = {}, rows = {
                {key = "manual/101", kind = "manual", name = "Aegis", itemID = 101, target = 4,
                    bagCount = 2, bankCount = 3, countBank = false, bankRestock = true, bankStash = true},
                {key = "manual/102", kind = "manual", name = "Bark", itemID = 102, target = 5},
                {key = "consumable/103/Travel", kind = "consumable", name = "Copper", itemID = 103,
                    target = 7, preset = "Travel"},
            }},
            [bob.key] = {pending = {}, conflicts = {}, rows = {
                {key = "consumable/103/default", kind = "consumable", name = "Copper", itemID = 103,
                    target = 2, preset = "default"},
                {key = "consumable/103/Raid", kind = "consumable", name = "Copper", itemID = 103,
                    target = 8, countBank = true, preset = "Raid"},
            }},
        }
        for index = 8, 1, -1 do
            local kind = index <= 5 and "tier" or "reagent"
            table.insert(profiles[alice.key].rows, 1, {key = kind .. "/" .. index, kind = kind,
                name = "Preset " .. index, target = index, bagCount = 2, bankCount = 1})
        end
        load("NetworkRestock", namespace)
        local restock = namespace.NetworkRestock
        restock.GetProfile = function(actor) return profiles[actor.key] end
        restock.Edit = function(actor, key, field, value)
            edited[#edited + 1] = {actor.key, key, field, value}
            return true
        end
        load("NetworkRestockView", namespace)
    end
    local function cell(window, key)
        for _, widget in ipairs(widgets) do
            if widget.row and widget.row.key == key and isChild(widget, window, true) and widget:IsVisible() then return widget end
        end
    end
    local function checkPresetPicker(window, picker)
        assert(picker:IsVisible() and picker:GetText() == ns.L.network.restockAllPresets)
        assert(cell(window, "consumable/103/default") and cell(window, "consumable/103/Raid"))
        local entries = picker.entries()
        assert(#entries == 3 and entries[1].checked and entries[2].text == "Raid" and entries[3].text == "default")
        entries[2].func()
        assert(picker:GetText() == "Raid" and picker.entries()[2].checked)
        assert(not cell(window, "consumable/103/default") and cell(window, "consumable/103/Raid"),
            "switching presets hides surplus pooled rows")
        picker.entries()[1].func()
        local editBox = picker.points.LEFT[1]
        editBox:SetText("no matching items")
        editBox:Fire("OnTextChanged", true)
        assert(not cell(window, "consumable/103/default") and not cell(window, "consumable/103/Raid"),
            "searching safely hides every pooled row")
        editBox:SetText("")
        editBox:Fire("OnTextChanged", true)
        assert(cell(window, "consumable/103/default") and cell(window, "consumable/103/Raid"))
        picker.entries()[2].func()
    end
    ns, bags, backpack = setup(false)
    installRestock(ns)
    ns.NetworkUI.OpenCharacter(alice.key, nil, backpack, "all")
    terminal = assert(FluxLogisticsCharacters)
    local playerRow, altRow = assert(visibleActorRow(alice.key)), assert(visibleActorRow(bob.key))
    local raceIcon, classIcon = playerRow.characterIcon, altRow.characterIcon
    assert(raceIcon:IsShown() and raceIcon:GetText() == "|A:raceicon-human-female:13:13|a"
        and classIcon:IsShown() and classIcon:GetText() == "|A:classicon-warrior:13:13|a",
        "the roster uses race and gender for observed characters and falls back to their class when needed")
    assert(playerRow.faction:IsShown() and playerRow.faction:GetWidth() >= 19 and playerRow.faction:GetHeight() <= playerRow:GetHeight()
        and playerRow.faction.texture == "Interface\\TargetingFrame\\UI-PVP-Alliance")
    assert(playerRow.arrow:IsShown() and playerRow.arrow:GetText() == ">" and not altRow.arrow:IsShown())
    for _, field in ipairs(terminal.fontRegions) do
        assert(field:GetText() ~= "Fixture Tailoring", "the inventory window omits professions")
    end
    checkStockSort(terminal, ns.L.network, ",free:28")
    local nativeBound = boundControl(terminal)
    nativeBound:SetChecked(false)
    nativeBound:Fire("OnClick")
    assert(childButton(terminal, ns.L.network.restockTab, true)):Fire("OnClick")
    local manual = assert(cell(terminal, "manual/101"))
    local second, presetRow = assert(cell(terminal, "manual/102")), assert(cell(terminal, "consumable/103/Travel"))
    assert(manual._icon:GetWidth() == FluxConsumablesGridUI.TEX and manual:GetWidth() == FluxConsumablesGridUI.CELL_MIN
        and manual._countStr:GetText() == FluxConsumablesGridUI.FormatCellMainLine(2, 3, 4, false)
        and orderedStock(terminal) == "" and opened == 0, "the same FluxUI tile renderer appears inside the standalone roster")
    local firstPreset, eighthPreset = assert(cell(terminal, "tier/1")), assert(cell(terminal, "reagent/8"))
    assert(firstPreset.points.TOPLEFT[2] == eighthPreset.points.TOPLEFT[2]
        and eighthPreset.points.TOPLEFT[1] - firstPreset.points.TOPLEFT[1] == 7 * FluxConsumablesGridUI.CELL_MIN,
        "eight typical targets fit together under one Preset restock section")
    assert(manual.points.TOPLEFT[2] == second.points.TOPLEFT[2] and second.points.TOPLEFT[1] > manual.points.TOPLEFT[1]
        and presetRow.points.TOPLEFT[2] ~= manual.points.TOPLEFT[2], "each preset and source wraps into its own tile grid")
    assert(not manual.target:IsShown())
    manual:Fire("OnClick", "LeftButton")
    assert(manual.target:IsShown() and manual.target:GetText() == "4" and not manual._countStr:IsShown())
    manual.target:SetText("6")
    manual.target:Fire("OnEnterPressed")
    assert(table.concat(edited[1], " ") == alice.key .. " manual/101 target 6")
    for _, widget in ipairs(widgets) do
        if widget:GetParent() == manual._chrome and widget.kind == "Button" then
            assert(widget == manual._bankBtn, "the cell only offers Count bank stock")
        end
    end
    manual._bankBtn:Fire("OnClick")
    assert(edited[2][1] == alice.key and edited[2][3] == "countBank" and edited[2][4] == true)
    assert(not FluxLogisticsCharactersRestockPreset, "a single preset does not need a dropdown")
    ns.NetworkUI.OpenCharacter(bob.key, nil, backpack, "all")
    assert(altRow.arrow:IsShown() and not playerRow.arrow:IsShown())
    nativeBound:SetChecked(true)
    nativeBound:Fire("OnClick")
    if not cell(terminal, "consumable/103/Raid") then
        assert(childButton(terminal, ns.L.network.restockTab, true)):Fire("OnClick")
    end
    checkPresetPicker(terminal, assert(FluxLogisticsCharactersRestockPreset))

    ns, bags, backpack = setup(true, savedCopy())
    installRestock(ns)
    ns.NetworkUI.Open("items")
    stock = assert(FluxLogisticsStockView)
    local labels = ns.L.network
    local rarity = labels.stockSortBy:format(labels.stockSortModes.quality)
    assert(childButton(stock, rarity, true) and childButton(stock, labels.stockSortAsc, true)
        and orderedStock(stock) == "102,103,101,free:28",
        "Baganator account stock restores rarity and ascending order and keeps the empty slot last")
    ns.NetworkUI.OpenAllCharacterStock(alice.key, bags, "all")
    assert(not boundControl(stock):GetChecked(), "Baganator restores the hidden bound items preference for the active character")
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    assert(boundControl(stock):GetChecked(), "Baganator restores the visible bound items preference for alts")
    assert(childButton(stock, ns.L.network.restockTab, true)):Fire("OnClick")
    checkPresetPicker(stock, assert(FluxLogisticsStockViewRestockPreset))
    local preset = assert(cell(stock, "consumable/103/Raid"))
    preset:Fire("OnClick", "RightButton")
    assert(preset.target:IsShown() and preset.target:GetText() == "8" and opened == 0 and not cell(stock, "manual/101"),
        "the Baganator character pane shows its selected alt's preset cells")
    preset.target:SetText("12")
    preset.target:Fire("OnEnterPressed")
    assert(table.concat(edited[3], " ") == bob.key .. " consumable/103/Raid target 12")
    ns.NetworkUI.OpenAccountStock(bags)
    assert(childButton(stock, rarity, true)):Fire("OnClick")
    assert(childButton(stock, labels.stockSortAsc, true)):Fire("OnClick")
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    boundControl(stock):SetChecked(false)
    boundControl(stock):Fire("OnClick")

    ns, bags, backpack = setup(false, savedCopy())
    ns.NetworkUI.OpenCharacter(alice.key, nil, backpack, "all")
    terminal = assert(FluxLogisticsCharacters)
    assert(childButton(terminal, labels.stockSortDesc, true) and orderedStock(terminal) == "103,102,101,free:28",
        "the standalone roster restores the sort preference chosen in Baganator")
    ns.NetworkUI.OpenCharacter(bob.key, nil, backpack, "all")
    assert(not boundControl(terminal):GetChecked(), "the standalone roster restores an explicitly disabled preference")
    alice.professions = nil
    FluxOptions = previousOptions
    FluxBlizzardDropdown = previousDropdown
end

do
    local previousInventory = inventory
    inventory = {revision = 1, ready = true, provider = "fluxui", characters = {alice, bob}, byItem = {
        [51] = {{characterKey = alice.key, location = "bags", status = "live", quantity = 2}},
        [52] = {{characterKey = alice.key, location = "bank", status = "cached", quantity = 3}},
        [53] = {{characterKey = alice.key, location = "mail", status = "cached", quantity = 4}},
        [54] = {{characterKey = bob.key, location = "bags", status = "cached", quantity = 1}},
    }}
    for _, baganator in ipairs({false, true}) do
        local saved = {}
        local namespace, anchor = setup(baganator, saved)
        local labels = namespace.L.network
        local function open(actor, location)
            namespace.NetworkUI.OpenAllCharacterStock(actor.key, anchor, location)
            return assert(baganator and FluxLogisticsStockView or FluxLogisticsCharacters)
        end
        local function tab(window, location)
            local label = location == "all" and labels.storageAll or labels.locations[location]
            return assert(childButton(window, label))
        end

        local window = open(alice)
        assert(not tab(window, "all").enabled and visibleTiles(window)[51] == "2"
            and visibleTiles(window)[52] == "3" and visibleTiles(window)[53] == "4",
            "All items is the default in both inventory surfaces")
        tab(window, "bank"):Fire("OnClick")
        assert(saved.networkInventoryView.storageTab == "bank")
        namespace, anchor = setup(baganator, {networkInventoryView = {storageTab = saved.networkInventoryView.storageTab}})
        window = open(alice)
        assert(not tab(window, "bank").enabled and tab(window, "bags"):IsShown() and visibleTiles(window)[52] == "3",
            "a fresh login restores the selected Bank tab inside All Characters")

        window = open(alice, "mail")
        assert(not tab(window, "mail").enabled and visibleTiles(window)[53] == "4",
            "explicit Mail opens the requested tab")
        window = open(alice)
        assert(not tab(window, "bank").enabled, "an explicit Mail visit keeps the saved preference")
        tab(window, "mail"):Fire("OnClick")
        window = open(alice, "bank")
        assert(not tab(window, "bank").enabled and not tab(window, "bags"):IsShown(),
            "the explicit Bank shortcut keeps its bank-specific view")
        window = open(bob)
        assert(not tab(window, "all").enabled and not tab(window, "mail"):IsShown() and visibleTiles(window)[54] == "1",
            "a missing saved Mail tab falls back to All items for this character")
        window = open(alice)
        assert(not tab(window, "mail").enabled and visibleTiles(window)[53] == "4",
            "fallback and shortcut visits preserve Mail when the next character has it")
    end
    inventory = previousInventory
end

do
    local saved = {}
    local rankedRecipes = {
        {recipeId = 21, characterKey = bob.key, name = "Craftable bag", profession = "Tailoring", professionId = 197,
            outputLink = "|Hitem:11|h[Craftable bag]|h"},
        {recipeId = 22, characterKey = alice.key, name = "Craftable bag", profession = "Tailoring", professionId = 197},
    }
    inventory = {revision = 1, ready = true, provider = "fluxui", characters = {alice, bob}, byItem = {
        [10] = {{characterKey = bob.key, location = "bags", status = "cached", available = true, transferable = true,
            quantity = 4, link = "|Hitem:10|h[Thread]|h"}},
        [12] = {{characterKey = bob.key, location = "bank", status = "cached", available = true, transferable = true,
            quantity = 2, link = "|Hitem:12|h[Woven bag]|h"}},
    }}
    local alchemyRecipe = {recipeId = 23, characterKey = bob.key, name = "Alchemy output",
        profession = "Alchemy", professionId = 171}
    local mixedRecipe = {recipeId = 24, characterKey = bob.key, name = "Woven bag pattern",
        profession = "Tailoring", professionId = 197, outputLink = "|Hitem:12|h[Woven bag pattern]|h"}
    recipes = {revision = 1, byItem = {
        [11] = {rankedRecipes[1], rankedRecipes[2], alchemyRecipe}, [12] = {mixedRecipe}, [13] = {alchemyRecipe},
    }}
    local previewCalls, priority, calls, scoped = 0, {}, {}, {}
    local previewCheckpoints
    local craftingShown = true
    local listed = {[21] = true, [22] = true, [23] = true, [24] = true}
    local function mockCrafting(namespace)
        local craft = {}
        local function scopeKey(actor, profession, recipe)
            return actor .. "/" .. tostring(profession) .. "/" .. tostring(recipe or "")
        end
        function craft.IsVisible() return craftingShown end
        function craft.SetVisible(shown) craftingShown = shown end
        function craft.IsRecipeVisible(_, recipe) return listed[recipe] == true end
        function craft.GetPriority(actor, profession, recipe)
            local override = scoped[scopeKey(actor, profession, recipe)]
            return override, override or scoped[scopeKey(actor, profession)] or priority[actor] or 0
        end
        function craft.SetPriority(actor, profession, recipe, value)
            scoped[scopeKey(actor, profession, recipe)] = value
            return true
        end
        function craft.Candidates(_, item, crafter)
            local candidates = {}
            for _, recipe in ipairs(item.recipes) do
                if listed[recipe.recipeId] and (not crafter or recipe.characterKey == crafter) then
                    candidates[#candidates + 1] = recipe
                end
            end
            return candidates
        end
        function craft.Professions()
            return {{id = 171, name = "Alchemy"}, {id = 197, name = "Tailoring"}}
        end
        function craft.Preview(data, item, count, crafter, recipeId, options)
            previewCalls = previewCalls + 1
            if previewCheckpoints and options and options.checkpoint then
                for _ = 1, previewCheckpoints do options.checkpoint() end
            end
            local routes = {}
            for _, recipe in ipairs(craft.Candidates(data, item, crafter)) do
                if not recipeId or recipe.recipeId == recipeId then
                    local actor = data.byCharacter[recipe.characterKey]
                    local _, effective = craft.GetPriority(actor.key, recipe.professionId, recipe.recipeId)
                    routes[#routes + 1] = {recipe = recipe, actor = actor, orderable = true, status = "materials",
                        order = #routes + 1, outputMin = (recipe.yield or 1) * count, crafts = count, priority = effective,
                        purchaseCopper = 18 * count, priceConfidence = "estimate",
                        reagents = {{itemID = 10, name = "Thread", covered = 2, missing = 1, quantity = 3},
                            {itemID = 18, name = "Dye", covered = 0, craftQuantity = 1, uncovered = 0, quantity = 1}},
                        materialSupply = {[18] = {routes = {{kind = "craft", itemID = 18, quantity = 1,
                            sourceKey = actor.key, dependencies = {{kind = "owned", itemID = 17, quantity = 1,
                                sourceKey = actor.key, sourceLocation = "bags"}},
                            purchaseRemainder = {{itemID = 19, quantity = 2}}}}}},
                        purchases = {{itemID = 19, name = "Cloth", quantity = 2,
                            purchase = {source = "vendor", copper = 18, materialValue = 7.2, quantity = 5}}},
                    }
                end
            end
            table.sort(routes, function(a, b)
                if a.priority ~= b.priority then return a.priority > b.priority end
                return a.order < b.order
            end)
            local selected = options and options.selected
            if selected then
                for index, route in ipairs(routes) do
                    if route.recipe == selected then return route, routes, index end
                end
            end
            return routes[1], routes, 1
        end
        function craft.Project(data, item, route)
            assert(data.byItem[item.itemID] and route.actor == data.byCharacter[route.recipe.characterKey])
            if item.itemID == 13 then return end
            return {manufacturingEstimate = 57.2, estimatedProfit = -2.2, profitOnCostPercent = -3.8}
        end
        function craft.GetCharacterPriority(actor) return priority[actor] or 0 end
        function craft.SetCharacterPriority(actor, value) priority[actor] = value; return true end
        function craft.RequestOutput(itemID, route, count)
            return namespace.NetworkOrders.RequestCraft(itemID, route.recipe.recipeId, route.actor.key, count)
        end
        namespace.NetworkCrafting = craft
        namespace.NetworkOrders.GetAccountStockRequest = function() return 4 end
        namespace.NetworkOrders.AdjustAccountStockRequest = function(...)
            calls[#calls + 1] = {"stock", ...}
            return {quantity = 4}
        end
        namespace.NetworkOrders.AdjustStockRequest = function(...)
            calls[#calls + 1] = {"character stock", ...}
            return {quantity = 1}
        end
        namespace.NetworkOrders.RequestCraft = function(...)
            calls[#calls + 1] = {"craft", ...}
            return {id = 1}
        end
    end

    local function findTile(window, itemID, craft)
        for _, widget in ipairs(widgets) do
            if isChild(widget, window, true) and widget:IsVisible() and widget.record
                and widget.record.item and widget.record.item.itemID == itemID
                and (craft == nil or (widget.record.craft == true) == craft) then return widget end
        end
    end
    local function assertStockCraftPair(window)
        local stockTile, craftTile = findTile(window, 12, false), findTile(window, 12, true)
        assert(stockTile and craftTile and stockTile.record.key ~= craftTile.record.key
            and stockTile.count:GetText() == "2" and craftTile.count:GetText() == ""
            and craftTile.craftLabel:IsVisible(), "stock and Craft are distinct tiles with separate counts and identities")
        local previous, tileCount = nil, 0
        for _, widget in ipairs(widgets) do
            if isChild(widget, window, true) and widget:IsVisible() and widget.record and widget.record.item then
                if widget.record.item.itemID == 12 then tileCount = tileCount + 1 end
                if widget == craftTile then assert(previous == stockTile, "Craft stays next to its stock in the grid") end
                previous = widget
            end
        end
        assert(tileCount == 2)
        return stockTile, craftTile
    end
    local function edit(input, value, commit)
        input:SetText(value)
        input:Fire("OnTextChanged", true)
        if commit then input:Fire(commit) end
    end
    local function craftToggle(window)
        for _, widget in ipairs(widgets) do
            if widget:GetParent() == window and widget.kind == "CheckButton" and widget.caption
                and widget.caption:GetText() == ns.L.network.craftShowToggle then return widget end
        end
    end
    local previousDropdown = FluxBlizzardDropdown
    FluxBlizzardDropdown = {Create = function(parent, name)
        local dropdown = CreateFrame("Frame", name, parent)
        dropdown.FluxSetText = dropdown.SetText
        function dropdown:FluxSetMenu(entries) self.entries = entries end
        return dropdown
    end}
    local listeners = {}
    ns, bags, backpack = setup(false, saved, listeners)
    mockCrafting(ns)
    ns.NetworkUI.OpenAccountStock(backpack)
    terminal = assert(FluxLogisticsCharacters)
    local labels = ns.L.network
    local first = assert(findTile(terminal, 11, true))
    local mixed, mixedCraft = assertStockCraftPair(terminal)
    assert(first.craftLabel:GetText() == labels.craftTile and first.craftLabel:IsVisible() and first.count:GetText() == "")
    assert(previewCalls == 0, "rendering the separate tiles does not preview crafts")
    for _, mode in ipairs({"name", "quantity", "quality"}) do
        local direction = childButton(terminal, labels.stockSortAsc, true) or childButton(terminal, labels.stockSortDesc, true)
        assert(direction):Fire("OnClick")
        assertStockCraftPair(terminal)
        assert(childButton(terminal, labels.stockSortBy:format(labels.stockSortModes[mode]), true)):Fire("OnClick")
        assertStockCraftPair(terminal)
    end
    first = assert(findTile(terminal, 11, true))
    mixed, mixedCraft = assertStockCraftPair(terminal)
    local previousTip, previousInsertFrame = GameTooltip, GameTooltip_InsertFrame
    GameTooltip = CreateFrame("Frame", nil, UIParent)
    local itemTip = GameTooltip
    GameTooltip:SetSize(250, 96)
    GameTooltip:Hide()
    function GameTooltip:SetOwner(owner, anchor)
        self:Fire("OnTooltipCleared")
        self.owner, self.anchor, self.link, self.item, self.lines = owner, anchor, nil, nil, {}
        self.embedded = nil
    end
    function GameTooltip:GetOwner() return self.owner end
    function GameTooltip:IsOwned(owner) return self.owner == owner end
    function GameTooltip:SetItemByID(id) self.item = id end
    function GameTooltip:SetHyperlink(link) self.link = link end
    function GameTooltip:GetMinimumWidth() return self.minWidth or 0 end
    function GameTooltip:SetMinimumWidth(width) self.minWidth = width end
    GameTooltip:SetMinimumWidth(190)
    function GameTooltip:NumLines() return #self.lines end
    function GameTooltip:GetLeftLine() return {GetLineHeight = function() return 14 end} end
    function GameTooltip:GetCustomLineSpacing() return 0 end
    local function recordLine(self, left)
        self.lines[#self.lines + 1] = {left = left}
    end
    GameTooltip.AddLine = recordLine
    function GameTooltip:AddDoubleLine(left, right) self.lines[#self.lines + 1] = {left = left, right = right} end
    local function tipLine(left)
        for index, row in ipairs(itemTip.lines) do
            if row.left:find(left, 1, true) then return row, index end
        end
    end
    function GameTooltip_InsertFrame(tip, body, padding)
        assert(tip == itemTip and body:GetParent() == tip, "native insertion requires a tooltip-owned body")
        tip.embedded = body
        tip:SetMinimumWidth(math.max(tip:GetMinimumWidth(), body:GetWidth() + 18))
        tip:AddLine(" ")
        body:Show()
        return body:GetHeight() + (padding or 0)
    end
    local function materialCard(id)
        local body = itemTip.embedded
        for _, card in ipairs(body and body.graph.cards or {}) do
            if card:IsVisible() and card.entry and card.entry.node.itemID == id then return card end
        end
    end
    do
        local widgetCount = #widgets
        first:Fire("OnEnter")
        assert(GameTooltip:IsShown() and GameTooltip:IsOwned(first) and GameTooltip.anchor == "ANCHOR_RIGHT"
            and GameTooltip.link == rankedRecipes[1].outputLink,
            "the recipe item and its craft details use the native item tooltip")
        local embedded = assert(GameTooltip.embedded)
        assert(embedded:GetParent() == GameTooltip and embedded:IsVisible() and embedded.graph.passive
            and GameTooltip:GetMinimumWidth() > 190,
            "the Flowcraft cards are decorative content within the item tooltip")
        for index = widgetCount + 1, #widgets do
            assert(isChild(widgets[index], itemTip, true), "hover creates no detached tooltip or cards")
        end
        assert(tipLine("Bob") and tipLine(labels.craftMaterials))
        assert(tipLine(ns.L.planToCraft:format(ns.Pricing.FormatCopper(57.2)))
            and tipLine(ns.L.planProfitCompact:format(ns.Pricing.FormatProfit(-2.2),
                ns.L.planProfitRate:format(ns.Pricing.FormatProfitPercent(-3.8)))),
            "inline economics show the full material cost, net profit and return")
        assert(tipLine(labels.craftPurchaseCost:format(ns.Pricing.FormatCopper(18), " " .. labels.priceConfidence.estimate)),
            "the inline tooltip still discloses the estimated upfront purchase")
        local thread, dye = assert(materialCard(10)), assert(materialCard(18))
        local cloth, owned = assert(materialCard(19)), assert(materialCard(17))
        assert(thread.icon.texture == 1010 and dye.icon.texture == 1018 and cloth.icon.texture == 1019
            and owned.icon.texture == 1017 and tonumber(thread.count:GetText()) == 3 and tonumber(cloth.count:GetText()) == 2,
            "reagent cards use the item icons and display the required quantities")
        assert(cloth.entry.parent == dye.entry and owned.entry.parent == dye.entry
            and cloth.source:GetText():find(ns.L.Vendor, 1, true)
            and owned.source:GetText() == ns.L.Owned
            and cloth.cost:GetText():find(ns.Pricing.FormatCopper(4), 1, true),
            "the material tree includes covered and vendor ingredients inside the subcraft")

        local function catalogChanged()
            recipes.revision = recipes.revision + 1
            for _, listener in ipairs(assert(listeners.CATALOG_CHANGED)) do listener() end
        end
        local oldHeight = GetScreenHeight
        GetScreenHeight = function() return 180 end
        first:Fire("OnEnter")
        assert(ns.NetworkCraftTooltip.Scroll(GameTooltip, first, -1) and embedded.graph.y < 0)
        local scroll = embedded.graph.y
        local sameRecipe = rankedRecipes[1]
        sameRecipe.yield, sameRecipe.yieldMax = 2, 5
        sameRecipe.outputProfile = {outputMin = 2, outputMax = 2, possibleOutputMax = 5, bonusPossible = true}
        ns.NetworkUI.Refresh()
        assert(GameTooltip:IsOwned(first) and not tipLine("2–5"), "A routine redraw does not replace the held tooltip")
        catalogChanged()
        assert(GameTooltip:IsShown() and GameTooltip:IsOwned(first) and tipLine("2–5")
            and embedded.graph.y == scroll, "The same hovered recipe refreshes its range without losing material scroll")
        embedded.graph:Pan(0, -embedded.graph.y)
        assert(materialCard(11).count:GetText():find("2–5", 1, true),
            "The embedded result badge and per-craft caption refresh together")

        mixed:Fire("OnEnter")
        catalogChanged()
        assert(GameTooltip:IsOwned(mixed) and GameTooltip:IsShown() and not GameTooltip.embedded,
            "Catalog changes do not replace a tooltip owned by the plain stock tile")

        first:Fire("OnEnter")
        listed[21] = false
        catalogChanged()
        assert(not GameTooltip:IsShown() and not embedded:IsShown(),
            "A distinct crafter cannot take over a held craft tooltip during refresh")
        listed[21] = true
        sameRecipe.yield, sameRecipe.yieldMax, sameRecipe.outputProfile = nil, nil, nil
        GetScreenHeight = oldHeight
        catalogChanged()
        first:Fire("OnEnter")
        first:Fire("OnLeave")
        assert(not GameTooltip:IsShown() and not embedded:IsShown() and GameTooltip:GetMinimumWidth() == 190,
            "leaving the tile restores the native tooltip's previous minimum width")

        local nativeSupply
        for itemID = 32, 27, -1 do
            nativeSupply = {kind = "craft", itemID = itemID, quantity = 1, sourceKey = bob.key,
                dependencies = nativeSupply and {nativeSupply}}
        end
        local nativeRoute = {recipe = {yield = 1, nativePreview = true}, outputMin = 1, crafts = 1,
            purchaseCopper = 123456, priceConfidence = "estimate", materialSupply = {[26] = {routes = {
                {kind = "craft", itemID = 26, quantity = 1, sourceKey = bob.key, dependencies = {nativeSupply}},
            }}}, reagents = {{itemID = 26, name = "Base", quantity = 1, craftQuantity = 1},
                {itemID = 23, name = "Ore", quantity = 1, covered = 1}, {itemID = 24, name = "Flax", quantity = 1, covered = 1},
                {itemID = 25, name = "Twine", quantity = 1, covered = 1}}}
        GameTooltip:SetOwner(first)
        ns.NetworkCraftTooltip.AddLines(GameTooltip, {byItem = {}, byCharacter = {[bob.key] = bob}},
            {itemID = 11, name = "Root"}, nativeRoute, nil, "Bob")
        GameTooltip:Show()
        assert(tipLine(ns.L.planToCraft:format(ns.L.unknown))
            and tipLine(ns.L.planProfitCompact:format(ns.L.unknown, "")),
            "missing market data leaves both economics fields unknown")
        assert(GameTooltip.embedded == embedded and tipLine(labels.craftNativePreview)
            and not tipLine("more materials"), "a long preview reuses the embedded graph and keeps the native preview note")
        local allMaterials = {}
        for _, entry in ipairs(embedded.graph.layout) do allMaterials[entry.node.itemID] = true end
        for id = 23, 32 do
            assert(allMaterials[id] and materialCard(id), "ample screen space shows the card for reagent #" .. id)
        end
        GameTooltip:SetMinimumWidth(410)
        GameTooltip:Fire("OnTooltipCleared")
        assert(not embedded:IsShown() and GameTooltip:GetMinimumWidth() == 410,
            "clearing native tooltip content hides the cards and preserves another tooltip owner's newer width")
        GameTooltip:SetMinimumWidth(190)

        local oldScreenHeight, oldParentHeight = GetScreenHeight, UIParent:GetHeight()
        GetScreenHeight = function() return 300 end
        UIParent:SetHeight(300)
        GameTooltip:SetOwner(first)
        ns.NetworkCraftTooltip.AddLines(GameTooltip, {byItem = {}, byCharacter = {[bob.key] = bob}},
            {itemID = 11, name = "Root"}, nativeRoute, nil, "Bob")
        GameTooltip:Show()
        local initialY = embedded.graph.y
        assert(embedded.graph.height > embedded.graph.frame:GetHeight() and not materialCard(25),
            "a short screen scrolls the card section while leaving native item details in place")
        local oldShift = IsShiftKeyDown
        IsShiftKeyDown = function() return true end
        for step = 1, 16 do first:Fire("OnMouseWheel", -1) end
        IsShiftKeyDown = oldShift
        assert(embedded.graph.y < initialY and materialCard(25) and GameTooltip:IsOwned(first)
            and GameTooltip.embedded == embedded, "wheel scrolling reaches the final material inside the same tooltip")
        GetScreenHeight = oldScreenHeight
        UIParent:SetHeight(oldParentHeight)

        local embedFrame = GameTooltip_InsertFrame
        GameTooltip_InsertFrame = nil
        GameTooltip:SetOwner(first)
        ns.NetworkCraftTooltip.AddLines(GameTooltip, {byItem = {}, byCharacter = {[bob.key] = bob}},
            {itemID = 11, name = "Root"}, nativeRoute, nil, "Bob")
        assert(not GameTooltip.embedded and not embedded:IsShown())
        for id = 23, 32 do
            local icon = "|T" .. (1000 + id) .. ":"
            local matches = 0
            for _, row in ipairs(GameTooltip.lines) do
                if row.left:find(icon, 1, true) then matches = matches + 1 end
            end
            assert(matches == 1, "the native fallback shows one icon for reagent #" .. id)
        end
        GameTooltip_InsertFrame = embedFrame

        first:Fire("OnEnter")
        first:Hide()
        assert(not GameTooltip:IsShown() and not embedded:IsShown(), "hiding the hovered tile clears the tooltip and card body")
        first:Show()
        local beforePreview = previewCalls
        mixed:Fire("OnEnter")
        assert(GameTooltip.link == "|Hitem:12|h[Woven bag]|h" and not GameTooltip.embedded and not embedded:IsShown()
            and previewCalls == beforePreview,
            "the stock tile keeps the actual item link and skips the craft preview")
        mixed:Fire("OnLeave")
        mixedCraft:Fire("OnEnter")
        assert(GameTooltip.link == mixedRecipe.outputLink and GameTooltip.embedded == embedded and previewCalls == beforePreview + 1,
            "the separate Craft tile opens the recipe item tooltip and reuses the embedded material cards")
        GameTooltip:Hide()
        assert(findTile(terminal, 10)):Fire("OnEnter")
        assert(GameTooltip:IsShown() and not GameTooltip.embedded and not embedded:IsShown(),
            "ordinary stock still opens the Blizzard item tooltip without Craft details")
    end
    mixedCraft:Fire("OnClick", "RightButton")
    assert(not (FluxLogisticsCraftOrder and FluxLogisticsCraftOrder:IsShown()) and #calls == 0)
    mixed:Fire("OnClick", "LeftButton")
    assert(table.concat({calls[1][1], calls[1][2], calls[1][3]}, ":") == "stock:12:1" and calls[1][4] == false,
        "ordinary left click requests one existing unit")
    mixed:Fire("OnClick", "RightButton")
    assert(calls[2][1] == "stock" and calls[2][2] == 12 and calls[2][4] == true)
    IsShiftKeyDown = function() return true end
    mixed:Fire("OnClick", "LeftButton")
    IsShiftKeyDown = nil
    assert(ns.NetworkQuantity.options and ns.NetworkQuantity.anchor == mixed)
    ns.NetworkQuantity.Dismiss()
    mixedCraft:Fire("OnClick", "LeftButton")
    local dialog = assert(FluxLogisticsCraftOrder)
    assert(dialog:IsShown())
    dialog.quantity:SetText("3")
    dialog.queue:Fire("OnClick")
    assert(table.concat(calls[3], ":") == "craft:12:24:bob-world:3" and not dialog:IsShown(),
        "the Craft button queues more output while existing stock is listed")
    GameTooltip = previousTip
    ns.NetworkUI.OpenCharacter(alice.key, nil, backpack, "all")
    local priorityInput
    for _, widget in ipairs(widgets) do
        if widget:GetParent() == terminal and widget.input and widget:IsVisible() then priorityInput = widget.input; break end
    end
    assert(priorityInput and not childButton(terminal, "Save", true))
    edit(priorityInput, "1000", "OnEnterPressed")
    assert(priority[alice.key] == nil)
    edit(priorityInput, "23")
    assert(priority[alice.key] == nil, "typing priority doesn't commit partial numbers")
    priorityInput:Fire("OnEditFocusLost")
    assert(priority[alice.key] == 23)

    ns.NetworkUI.OpenAccountStock(backpack)
    local profession = assert(terminal.craftProfession)
    local options = profession.entries()
    assert(#options == 3 and options[1].checked and options[2].text == "Alchemy" and options[3].text == "Tailoring")
    options[3].func()
    assert(profession:GetText() == "Tailoring" and not findTile(terminal, 13) and not findTile(terminal, 10))
    first = assert(findTile(terminal, 11))
    first:Fire("OnClick", "LeftButton")
    dialog = assert(FluxLogisticsCraftOrder)
    assert(dialog:IsShown() and dialog.crafter:GetText():find("Alice", 1, true)
        and dialog.recipe:GetText():find(labels.craftPriorityValue:format(23), 1, true))
    assert(dialog.professionPriority:IsShown() and dialog.recipePriority:IsShown())
    edit(dialog.professionPriority.input, "40", "OnEditFocusLost")
    edit(dialog.recipePriority.input, "73", "OnEnterPressed")
    assert(scoped["alice-world/197/"] == 40 and scoped["alice-world/197/22"] == 73)
    assert(dialog.recipe:GetText():find(labels.craftPriorityValue:format(73), 1, true))
    edit(dialog.recipePriority.input, "", "OnEditFocusLost")
    assert(scoped["alice-world/197/22"] == nil and dialog.recipe:GetText():find(labels.craftPriorityValue:format(40), 1, true))
    local beforeCycle = previewCalls
    dialog.next:Fire("OnClick")
    assert(not dialog.next.enabled and dialog.crafter:GetText():find("Bob", 1, true),
        "the wrong tradeskill is excluded from the same output's candidate list")
    assert(previewCalls == beforeCycle + 1, "an alternate crafter is expanded during the same ranking pass")
    local pending = {}
    C_Timer = {After = function(_, callback) pending[#pending + 1] = callback end}
    previewCheckpoints = 25
    edit(dialog.quantity, "6")
    edit(dialog.quantity, "67")
    edit(dialog.quantity, "7")
    assert(previewCalls == beforeCycle + 1)
    dialog.queue:Fire("OnClick")
    assert(#calls == 3, "queue waits until the current quantity has been evaluated")
    local initialCallbacks = #pending
    for index = 1, initialCallbacks do pending[index]() end
    assert(#calls == 3 and #pending == initialCallbacks + 1, "large previews resume on a later frame")
    pending[#pending]()
    assert(table.concat(calls[4], ":") == "craft:11:21:bob-world:7" and not dialog:IsShown())
    assert(previewCalls == beforeCycle + 2, "rapid quantity edits preview only the final value")
    previewCheckpoints = nil
    C_Timer = nil
    do
        local crafting = ns.NetworkCrafting
        local beforePreview, beforeRequest, beforeLogistics = crafting.Preview, crafting.RequestOutput, ns.Logistics
        local receivePrice, priced, submitted
        ns.Logistics = {ScanFinishedPurchasePrice = function(itemID, _, callback)
            assert(itemID == 11)
            receivePrice = callback
            return true
        end}
        crafting.Preview = function(...)
            local route, routes, index = beforePreview(...)
            if priced then routes[index].purchaseSplit = {buy = 1, make = 0, copper = 4, total = 4} end
            return route, routes, index
        end
        crafting.RequestOutput = function(itemID, route, count)
            assert(itemID == 11 and count == 1 and route.purchaseSplit.buy == 1 and route.purchaseSplit.make == 0)
            assert(dialog.queue:GetText() == labels.queuePurchase)
            submitted = true
            return {id = 1}
        end
        first:Fire("OnClick", "LeftButton")
        dialog.queue:Fire("OnClick")
        assert(receivePrice and not submitted and dialog.status:GetText() == ns.L.auctionCheckingPrices)
        dialog:Hide()
        receivePrice()
        assert(not submitted, "closing the dialog cancels the pricing callback's queued intent")
        first:Fire("OnClick", "LeftButton")
        dialog.queue:Fire("OnClick")
        priced = true
        receivePrice()
        assert(submitted and not dialog:IsShown(), "live prices can redirect a submitted craft to shopping")
        crafting.Preview, crafting.RequestOutput, ns.Logistics = beforePreview, beforeRequest, beforeLogistics
    end
    do
        local crafting = ns.NetworkCrafting
        local beforePreview, beforeRequest = crafting.Preview, crafting.RequestOutput
        local beforeVariable, beforeCasts = crafting.HasVariableYield, crafting.CanRequestCasts
        local submissions, observedRecipe, previousCompleteness = {}
        crafting.Preview = function(data, item, count, caster, recipeId, options)
            local route, routes, index = beforePreview(data, item, count, caster, recipeId, options)
            if not observedRecipe then
                observedRecipe, previousCompleteness = route.recipe, route.recipe.completeness
            end
            observedRecipe.completeness = "complete"
            route.subcrafts = {{variableYield = true}}
            if options.requestedCasts then
                assert(options.requestedCasts == count)
                route.requested = count * 2
            end
            return route, routes, index
        end
        crafting.HasVariableYield = function(route)
            return route.subcrafts and route.subcrafts[1] and route.subcrafts[1].variableYield == true
        end
        crafting.CanRequestCasts = function() return true end
        crafting.RequestOutput = function(itemID, route, count, options)
            assert(itemID == 11 and count == 2)
            submissions[#submissions + 1] = {options = assert(options), requested = route.requested}
            return {id = 22}
        end
        first:Fire("OnClick", "LeftButton")
        assert(dialog.quantityMode:IsShown() and dialog.quantityMode:GetText() == labels.craftUnitItems)
        assert(dialog.bonusMode:IsShown() and dialog.bonusMode:GetText() == ns.L.orderUseBonus)
        edit(dialog.quantity, "2")
        dialog.queue:Fire("OnClick")
        assert(#submissions == 1 and submissions[1].options.bonusPolicy == "adaptive"
            and not submissions[1].options.requestedCasts and not dialog:IsShown(),
            "the default item request uses adaptive bonus policy for a variable-yield craft")
        first:Fire("OnClick", "LeftButton")
        dialog.quantityMode:Fire("OnClick")
        dialog.bonusMode:Fire("OnClick")
        edit(dialog.quantity, "2")
        assert(dialog.quantityMode:GetText() == labels.craftUnitCasts and dialog.bonusMode:GetText() == ns.L.orderKeepMinimum)
        dialog.queue:Fire("OnClick")
        assert(#submissions == 2 and submissions[2].options.requestedCasts == 2
            and submissions[2].options.bonusPolicy == "minimum" and submissions[2].requested == 4 and not dialog:IsShown())
        observedRecipe.completeness = previousCompleteness
        crafting.Preview, crafting.RequestOutput = beforePreview, beforeRequest
        crafting.HasVariableYield, crafting.CanRequestCasts = beforeVariable, beforeCasts
    end
    profession.entries()[1].func()

    assert(childButton(terminal, labels.inventoryViewModes.both)):Fire("OnClick")
    mixed = assert(findTile(terminal, 12, false))
    assert(not findTile(terminal, 11) and not findTile(terminal, 12, true)
        and (not mixed.craftLabel or not mixed.craftLabel:IsVisible()))
    assert(childButton(terminal, labels.inventoryViewModes.items)):Fire("OnClick")
    assert(findTile(terminal, 11, true) and findTile(terminal, 12, true)
        and not findTile(terminal, 10) and not findTile(terminal, 12, false))
    local toggle = assert(craftToggle(terminal))
    toggle:SetChecked(false)
    toggle:Fire("OnClick")
    assert(toggle:IsVisible() and not toggle:GetChecked() and not profession:IsShown()
        and not childButton(terminal, labels.inventoryViewModes.crafts):IsShown() and findTile(terminal, 10)
        and not findTile(terminal, 11), "hidden crafting leaves stock and a visible way to turn crafting back on")

    mixedRecipe.outputLink = nil
    ns, bags, backpack = setup(true, saved)
    mockCrafting(ns)
    stock = ns.NetworkUI.OpenAccountStock(bags)
    toggle = assert(craftToggle(stock))
    assert(toggle:IsVisible() and not toggle:GetChecked() and not findTile(stock, 11))
    toggle:SetChecked(true)
    toggle:Fire("OnClick")
    assert(childButton(stock, labels.inventoryViewModes.crafts) and findTile(stock, 11) and not findTile(stock, 10))
    assert(stock.craftProfession.entries()[2].text == "Alchemy", "Baganator shares the tradeskill choices")
    assert(childButton(stock, labels.inventoryViewModes.crafts)):Fire("OnClick")
    assertStockCraftPair(stock)
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    assert(stock.priority:IsVisible() and not stock.craftProfession:IsShown())
    mixed, mixedCraft = assertStockCraftPair(stock)
    GameTooltip = itemTip
    mixedCraft:Fire("OnEnter")
    assert(GameTooltip.link == "|Hitem:12|h[Woven bag]|h" and materialCard(19) and tipLine("To Craft"),
        "Baganator's Craft tile combines item details, materials, and costs without a recorded recipe link")
    mixedCraft:Fire("OnLeave")
    GameTooltip, GameTooltip_InsertFrame = previousTip, previousInsertFrame
    mixed:Fire("OnClick", "LeftButton")
    assert(table.concat({calls[5][1], calls[5][2], calls[5][3], calls[5][4], calls[5][5]}, ":")
        == "character stock:12:bob-world:bags-bank:1" and calls[5][6] == false,
        "Baganator character stock still requests existing units from that character")
    mixedCraft:Fire("OnClick", "LeftButton")
    dialog = assert(FluxLogisticsCraftOrder)
    assert(dialog:IsShown() and dialog.crafter:GetText():find("Bob", 1, true))
    dialog.queue:Fire("OnClick")
    assert(table.concat(calls[6], ":") == "craft:12:24:bob-world:1")
    edit(stock.priority.input, "16", "OnEnterPressed")
    assert(priority[bob.key] == 16)
    first = assert(findTile(stock, 11))
    first:Fire("OnClick", "LeftButton")
    dialog = assert(FluxLogisticsCraftOrder)
    assert(dialog.crafter:GetText():find("Bob", 1, true) and dialog.next.enabled)
    dialog.queue:Fire("OnClick")
    assert(table.concat(calls[7], ":") == "craft:11:21:bob-world:1")
    first:Fire("OnClick", "LeftButton")
    listed[21] = nil
    ns.NetworkUI.RefreshCraftPreferences()
    assert(not dialog:IsShown(), "opting a recipe out closes its pending craft dialog")
    listed[21] = true
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "bank")
    assert(not findTile(stock, 11) and findTile(stock, 12, false) and not findTile(stock, 12, true)
        and not childButton(stock, labels.inventoryViewModes.both):IsShown())

    local beforeClock, beforeUptime, previousProfessions = GetServerTime, GetTime, ProfessionsFrame
    local clockTime, uptimeOffset, tickers = 100, 900, {}
    GetServerTime = function() return clockTime end
    GetTime = function() return uptimeOffset + clockTime end
    -- Both characters now know the same recipe. The earlier order tests use
    -- distinct recipe IDs to exercise the priority controls.
    rankedRecipes[2].recipeId = rankedRecipes[1].recipeId
    local recharge = {
        [bob.key] = {observedAt = 90, readyAt = 130, charges = 0, maxCharges = 1},
        [alice.key] = {observedAt = 95, readyAt = 165, charges = 0, maxCharges = 1},
    }
    local unrelatedCooldown
    local function attachCooldowns(namespace)
        C_Timer = {NewTicker = function(interval, update)
            assert(interval == 1, "the countdown refreshes at second resolution")
            local timer = {tick = update, Cancel = function(self) self.cancelled = true end}
            tickers[#tickers + 1] = timer
            return timer
        end}
        namespace.NetworkRecipes.GetCooldown = function(recipe, at)
            if unrelatedCooldown and recipe == alchemyRecipe then
                return {known = true, maxCharges = 4, charges = 4}
            end
            local sample = recipe.recipeId == 21 and recharge[recipe.characterKey]
            if not sample then return end
            local recovered = at >= sample.readyAt
            return {known = true, maxCharges = sample.maxCharges,
                charges = recovered and math.min(sample.maxCharges, sample.charges + 1) or sample.charges,
                readyAt = not recovered and sample.readyAt or nil,
                seconds = not recovered and sample.readyAt - at or nil,
                observedAt = sample.observedAt, duration = sample.duration}
        end
        load("NetworkCooldownView", namespace)
    end
    local function openCooldowns(window)
        assert(childButton(window, labels.cooldownOverview)):Fire("OnClick")
        for _, widget in ipairs(widgets) do
            if widget:GetParent() == window and widget:IsVisible() and widget.rows and widget.lines then return widget end
        end
        error("the cooldown board did not open")
    end

    ns, bags, backpack = setup(false)
    mockCrafting(ns)
    local book = CreateFrame("Frame", nil, UIParent)
    ProfessionsFrame = {BookPage = book}
    attachCooldowns(ns)
    ns.NetworkUI.OpenAccountStock(backpack)
    terminal = assert(FluxLogisticsCharacters)
    first = assert(findTile(terminal, 11, true))
    local swipe = assert(first.cooldownSwipe, "the Craft tile has a native cooldown widget")
    assert(swipe.kind == "Cooldown" and swipe:GetParent() == first and not swipe.mouse
        and swipe:IsVisible() and swipe.drawSwipe and swipe.start + swipe.duration == 1030,
        "Account Stock sweeps to the earliest recharge when all characters are cooling down")
    assert(first.cooldownText:GetText() == "0:30" and first.cooldownText.points.CENTER
        and first.cooldownCharges:GetText() == "0" and first.cooldownCharges.points.BOTTOMRIGHT,
        "the exact time is centered and the charge count has its own corner")
    GameTooltip = itemTip
    local tipLines = {}
    function GameTooltip:AddLine(text) tipLines[#tipLines + 1] = text end
    first:Fire("OnEnter")
    assert(table.concat(tipLines, "\n"):find("Bob · 0/1 charges · Next in 0:30", 1, true)
        and table.concat(tipLines, "\n"):find("Alice · 0/1 charges · Next in 1:05", 1, true),
        "the account craft tooltip retains each crafter's own countdown")
    first:Fire("OnLeave")
    GameTooltip.AddLine, GameTooltip = noop, previousTip
    first:Fire("OnClick", "LeftButton")
    dialog = assert(FluxLogisticsCraftOrder)
    assert(dialog:IsShown() and dialog.cooldown:IsShown() and dialog.cooldown:GetText():find("Next in", 1, true),
        "the selected craft order displays its crafter's cooldown")
    local previousCountdown = dialog.cooldown:GetText()
    local candidates = ns.NetworkCrafting.Candidates
    ns.NetworkCrafting.Candidates = function(data, item, actorKey)
        assert(#item.recipes > 0, "the cooldown overview does not route stock-only items")
        return candidates(data, item, actorKey)
    end
    local nativeBoard, accountBoard = openCooldowns(book), openCooldowns(terminal)
    ns.NetworkCrafting.Candidates = candidates
    assert(#nativeBoard.rows == 2 and #accountBoard.rows == 2
        and nativeBoard.lines[1].name:GetText():find("Alice", 1, true), "the native overview lists cooldown crafts by character")
    assert(#tickers == 1, "cooldown views reuse the same ticker")
    local firstApplication = swipe.applications
    clockTime = 107
    tickers[1].tick()
    assert(first.cooldownText:GetText() == "0:23" and dialog.cooldown:GetText() ~= previousCountdown
        and nativeBoard.lines[1].status:GetText():find("0:58", 1, true)
        and swipe.applications == firstApplication, "countdowns tick without restarting the swipe or repainting the grid")
    local aliceSample = recharge[alice.key]
    recharge[alice.key], rankedRecipes[2].cooldownSampled, unrelatedCooldown = nil, true, true
    tickers[1].tick()
    assert(first.cooldownCharges:GetText() == "1" and first.cooldownText:GetText() == "0:23"
        and not swipe.drawSwipe and swipe.start + swipe.duration == 1030,
        "a successful legacy sample counts one ready craft and an unrelated recipe contributes no charges")
    recharge[alice.key], rankedRecipes[2].cooldownSampled, unrelatedCooldown = aliceSample, nil, nil
    clockTime = 131
    tickers[1].tick()
    assert(first.cooldownCharges:IsVisible() and first.cooldownCharges:GetText() == "1"
        and first.cooldownText:IsVisible() and first.cooldownText:GetText() == "0:34"
        and swipe:IsVisible() and not swipe.drawSwipe and swipe.drawEdge
        and swipe.start + swipe.duration == 1065,
        "the first ready character adds a charge and leaves the next recharge as an action-bar edge")
    clockTime = 166
    tickers[1].tick()
    assert(first.cooldownCharges:GetText() == "2" and not swipe:IsVisible() and not first.cooldownText:IsVisible(),
        "Account Stock shows both ready crafts once both characters recover")
    dialog:Hide()
    terminal:Hide()
    book:Hide()
    tickers[1].tick()
    assert(tickers[1].cancelled, "the cooldown ticker stops when all of its views close")

    clockTime, uptimeOffset = 107, -104
    ns, bags = setup(true)
    mockCrafting(ns)
    ProfessionsFrame = nil
    attachCooldowns(ns)
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    stock = assert(FluxLogisticsStockView)
    first = assert(findTile(stock, 11, true))
    local savedSwipe = assert(first.cooldownSwipe)
    assert(savedSwipe.timingBasis == "unix" and savedSwipe.start == 90 and savedSwipe.duration == 40
        and savedSwipe.start + savedSwipe.duration - clockTime == 23,
        "opening stock three seconds into the session preserves the saved cooldown's elapsed progress")
    local characterBoard = openCooldowns(stock)
    assert(#characterBoard.rows == 1 and characterBoard.rows[1].name == "Bob"
        and first.cooldownText:GetText() == "0:23" and first.cooldownSwipe:IsVisible()
        and (not first.cooldownCharges or not first.cooldownCharges:IsVisible()),
        "a selected Baganator character shows a single cooldown instead of an account charge count")
    local characterTicker = assert(tickers[2])
    local savedApplication = savedSwipe.applications
    clockTime = 108
    characterTicker.tick()
    assert(first.cooldownText:IsVisible() and first.cooldownText:GetText() == "0:22"
        and savedSwipe.applications == savedApplication, "the recorded countdown keeps advancing without resetting its swipe")
    clockTime = 131
    characterTicker.tick()
    assert(not first.cooldownSwipe:IsVisible() and (not first.cooldownCharges or not first.cooldownCharges:IsVisible()),
        "a ready single-use recipe clears the character's cooldown icon without adding a count")
    recharge[bob.key] = {observedAt = 131, readyAt = 160, charges = 2, maxCharges = 3, duration = 45}
    ns.NetworkUI.RefreshCraftPreferences()
    assert(first.cooldownCharges:IsVisible() and first.cooldownCharges:GetText() == "2"
        and first.cooldownText:IsVisible() and first.cooldownText:GetText() == "0:29"
        and first.cooldownSwipe:IsVisible() and not first.cooldownSwipe.drawSwipe and first.cooldownSwipe.drawEdge
        and first.cooldownSwipe.duration == 45 and first.cooldownSwipe.start + 45 - GetTime() == 29,
        "a native charge recipe draws the full recharge period with the actual time remaining")
    ns.NetworkUI.OpenAccountStock(bags)
    local accountTile = assert(findTile(stock, 11, true))
    assert(accountTile.cooldownCharges:IsVisible() and accountTile.cooldownCharges:GetText() == "2",
        "Baganator Account Stock counts the two ready charges without the other character's pending charge")
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "bank")
    assert(not accountTile.cooldownSwipe:IsVisible() and not accountTile.cooldownCharges:IsVisible(),
        "recycled stock tiles clear native cooldowns and charge counts")

    clockTime = 1000000
    uptimeOffset = 3 - clockTime
    local fixedDuration, fixedRemaining = 95 * 3600, 49 * 3600
    local fixedEnd = clockTime + fixedRemaining
    recharge[bob.key] = {observedAt = clockTime - 60, readyAt = fixedEnd, charges = 0, maxCharges = 1,
        duration = fixedDuration}
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    first = assert(findTile(stock, 11, true))
    local fixedSwipe = assert(first.cooldownSwipe)
    assert(fixedSwipe.timingBasis == "unix" and fixedSwipe.duration == fixedDuration
        and fixedSwipe.start == fixedEnd - fixedDuration and fixedSwipe.start + fixedSwipe.duration - clockTime == fixedRemaining
        and first.cooldownText:GetText() == "2d1h",
        "reopening a multi-day cooldown late keeps full sweep progress and the precise expiry")
    -- An uptime-only widget needs a valid start in the current client session.
    fixedSwipe.SetCooldownUNIX = nil
    stock:Hide()
    first:Fire("OnHide")
    ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "all")
    first = assert(findTile(stock, 11, true))
    fixedSwipe = assert(first.cooldownSwipe)
    assert(fixedSwipe.timingBasis == "uptime" and fixedSwipe.start == 0
        and fixedSwipe.start + fixedSwipe.duration - GetTime() == fixedRemaining,
        "the uptime fallback clamps its start and leaves the actual expiry intact")
    stock:Hide()
    rankedRecipes[2].recipeId = 22
    GetServerTime, GetTime, ProfessionsFrame, C_Timer = beforeClock, beforeUptime, previousProfessions, nil

    local function red(color)
        return color and color[1] == 1 and color[2] < 0.5 and color[3] < 0.5
    end
    for _, withBaganator in ipairs({false, true}) do
        ns, bags, backpack = setup(withBaganator)
        mockCrafting(ns)
        local pending, priceReads = {}, {}
        local comparison = {
            [11] = {buy = 1700, make = 1500, quantity = 1, cheaper = "make"},
            [12] = {buy = 760, make = 1040, quantity = 1, cheaper = "buy", estimated = true},
        }
        local expectedCrafter
        function ns.NetworkCrafting.ComparePurchase(data, item, quantity, crafterKey, professionID)
            assert(data.byItem[item.itemID] and quantity == 1 and crafterKey == expectedCrafter and professionID == nil)
            priceReads[#priceReads + 1] = item.itemID
            return comparison[item.itemID]
        end
        C_Timer = {After = function(_, callback) pending[#pending + 1] = callback end}
        local function flushPrices()
            local rounds = 0
            while #pending > 0 do
                rounds = rounds + 1
                assert(rounds <= 50, "craft quote work must finish for an unchanged viewport")
                table.remove(pending, 1)()
            end
        end
        local window = ns.NetworkUI.OpenAccountStock(withBaganator and bags or backpack)
        for _, widget in ipairs(widgets) do
            if widget.craftLabel then
                function widget.craftLabel:SetTextColor(r, g, b) self.renderedColor = {r, g, b} end
            end
        end
        assert(#priceReads == 0 and #pending > 0, "opening the stock grid defers visible Craft pricing")
        table.remove(pending, 1)()
        assert(#priceReads <= 1 and #pending > 0, "a pricing slice does at most one comparison")
        flushPrices()
        local stocked, undervalued = assertStockCraftPair(window)
        local profitable = assert(findTile(window, 11, true))
        local unknown = assert(findTile(window, 13, true))
        assert(#priceReads == 3, "only visible Craft tiles need a price comparison")
        assert(red(undervalued.border.vertexColor) and red(undervalued.craftLabel.renderedColor)
            and not red(stocked.border.vertexColor), "a cheaper auction highlights only the Craft tile and its label")
        assert(not red(profitable.border.vertexColor) and not red(profitable.craftLabel.renderedColor)
            and not red(unknown.border.vertexColor) and not red(unknown.craftLabel.renderedColor),
            "cheaper crafts and incomplete prices keep the usual tile colors")

        local priceLine, priceColor
        GameTooltip = itemTip
        function GameTooltip:AddLine(line, r, g, b)
            if line == ns.Pricing.BuyInsteadText(comparison[12]) then priceLine, priceColor = line, {r, g, b} end
        end
        undervalued:Fire("OnEnter")
        assert(priceLine and red(priceColor) and priceLine:find(ns.Pricing.FormatCopper(760), 1, true)
            and priceLine:find(ns.Pricing.FormatCopper(1040), 1, true),
            "the Craft item tooltip gives both prices when buying is cheaper")
        undervalued:Fire("OnLeave")
        priceLine = nil
        stocked:Fire("OnEnter")
        assert(not priceLine, "ordinary stock tooltips do not gain Craft advice")
        stocked:Fire("OnLeave")
        GameTooltip.AddLine, GameTooltip = noop, previousTip

        comparison[13] = comparison[12]
        comparison[12] = nil
        ns.NetworkUI.RefreshCraftPrices()
        flushPrices()
        assert(not red(undervalued.border.vertexColor) and not red(undervalued.craftLabel.renderedColor),
            "a price update clears obsolete advice in the open window")
        ns.NetworkUI.OpenItem(13)
        flushPrices()
        local reused = assert(findTile(window, 13, true))
        assert(red(reused.border.vertexColor) and red(reused.craftLabel.renderedColor))
        priceReads = {}
        ns.NetworkUI.OpenItem(10)
        flushPrices()
        assert(findTile(window, 10, false) == reused and not red(reused.border.vertexColor)
            and not reused.craftLabel:IsVisible() and #priceReads == 0,
            "recycled stock tiles clear Craft colors and skip offscreen comparisons")

        expectedCrafter, comparison[12] = bob.key, comparison[13]
        ns.NetworkUI.OpenAllCharacterStock(bob.key, withBaganator and bags or backpack, "all")
        flushPrices()
        local personalStock, personalCraft = assertStockCraftPair(window)
        assert(red(personalCraft.border.vertexColor) and red(personalCraft.craftLabel.renderedColor)
            and not red(personalStock.border.vertexColor), "character stock prices Craft for the selected crafter")
    end
    C_Timer = nil
    FluxBlizzardDropdown = previousDropdown
end

do
    local oldInventory, oldRecipes, oldClock = inventory, recipes, GetServerTime
    local now, itemID = 100, 44001
    GetServerTime = function() return now end
    for _, separate in ipairs({false, true}) do
        inventory = {revision = 1, ready = true, provider = "syndicator", characters = {alice, bob}, byItem = {
            [itemID] = {{characterKey = alice.key, location = "bags", status = "live", available = true,
                transferable = true, quantity = 7, link = "|Hitem:44001|h[First Cloth]|h"},
                {characterKey = alice.key, location = "mail", status = "cached", expiresAt = now + 5,
                    transferable = true, quantity = 3}},
            [itemID + 1] = {{characterKey = alice.key, location = "bags", status = "live", available = true,
                transferable = true, quantity = 1, link = "|Hitem:44002|h[Second Cloth]|h"}},
        }}
        recipes = {revision = 1, byItem = {}}
        local fixture = setup(separate)
        local requests = {[itemID] = 2}
        fixture.NetworkOrders.GetRequestedAccountStock = function() return requests end
        local pane = fixture.NetworkUI.OpenAccountStock()
        local function refresh()
            if separate then pane.scrollStock(nil, -1) else fixture.NetworkUI.Refresh() end
        end
        local function record()
            for _, tile in ipairs(widgets) do
                local row = tile.record
                if row and row.item and row.item.itemID == itemID and isChild(tile, pane, true)
                    and tile:IsVisible() then return row end
            end
        end
        assert(record().count == 10 and record().requested == 2)
        refresh()
        assert(record().count == 10 and record().requested == 2)
        requests = {[itemID] = 4}
        refresh()
        assert(record().count == 10 and record().requested == 4)
        now = now + 5
        refresh()
        assert(record().count == 7 and record().requested == 4, "mail expiry updates the same inventory snapshot")
        inventory.byItem[itemID][1].quantity = 9
        inventory.revision = inventory.revision + 1
        refresh()
        assert(record().count == 9, "a new inventory publication updates the visible item count")
        assert(fixture.NetworkUI.OpenItem(itemID + 1) and not record())
        pane:Hide()
        if separate then assert(pane.accountItems == nil) end
    end
    inventory, recipes, GetServerTime = oldInventory, oldRecipes, oldClock
end

do
    local oldInventory, oldRecipes, oldClock = inventory, recipes, GetServerTime
    local now, itemID = 100, 44021
    GetServerTime = function() return now end
    inventory = {revision = 1, ready = true, provider = "syndicator", characters = {alice, bob}, byItem = {
        [itemID] = {
            {characterKey = alice.key, location = "mail", status = "cached", expiresAt = 120,
                transferable = true, quantity = 9, link = "|Hitem:44021|h[Tracked Cloth]|h"},
            {characterKey = bob.key, location = "bank", status = "cached", transferable = true, quantity = 4},
            {characterKey = bob.key, location = "mail", status = "cached", expiresAt = 105,
                transferable = true, quantity = 3},
        },
    }}
    recipes = {revision = 1, byItem = {}}
    local fixture = setup(true)
    local selected, unrelatedChecks = bob.key, 0
    local isObserved = fixture.Network.IsObservedMail
    fixture.Network.IsObservedMail = function(stock, time)
        if stock.characterKey ~= selected then unrelatedChecks = unrelatedChecks + 1 end
        return isObserved(stock, time)
    end
    fixture.NetworkOrders.GetRequestedStock = function(actor, storage)
        if actor == bob.key and storage == "bags-bank" then return {[itemID] = 2} end
    end
    local function record()
        for _, widget in ipairs(widgets) do
            local value = widget.record
            if value and value.item and value.item.itemID == itemID and widget:IsVisible()
                and isChild(widget, FluxLogisticsStockView, true) then return value, widget end
        end
    end
    local labels, oldTooltip = fixture.L.network, GameTooltip
    local actorStock, formats = labels.actorStock, 0
    labels.actorStock = {format = function(_, ...)
        formats = formats + 1
        return actorStock:format(...)
    end}
    local lines
    GameTooltip = {SetOwner = noop, SetHyperlink = noop, SetItemByID = noop, SetText = noop,
        Hide = noop, Show = noop, AddLine = function(_, text) lines[#lines + 1] = text end}
    local function hover(expected)
        local _, widget = record()
        lines = {}
        widget:Fire("OnEnter")
        assert(#lines == 1 and lines[1] == expected, "hover uses the same stock counts and exact request hints")
    end
    fixture.NetworkUI.OpenAllCharacterStock(bob.key, nil, "all")
    assert(record().count == 7 and record().requested == 2 and record().stockActorKey == bob.key
        and record().stockLocation == "bags-bank", "character stock retains local rows, counts and request targets")
    assert(unrelatedChecks == 0, "character stock checks mail observation only for the selected character")
    local initialFormats = formats
    local beforeExpiry = table.concat({actorStock:format(bob.name, 7), labels.stockLocationCount:format(labels.locations.bank, 4),
        labels.stockLocationCount:format(labels.locations.mail, 3), labels.stockRequestQuantity:format(2)}, "\n")
    hover(beforeExpiry)
    hover(beforeExpiry)
    now = 105
    FluxLogisticsStockView.scrollStock(nil, -1)
    assert(record().count == 4 and record().requested == 2, "character mail expires without a new inventory revision")
    hover(table.concat({actorStock:format(bob.name, 4), labels.stockLocationCount:format(labels.locations.bank, 4),
        labels.stockRequestQuantity:format(2)}, "\n"))
    selected = alice.key
    fixture.NetworkUI.OpenAllCharacterStock(alice.key, nil, "all")
    assert(record().count == 9 and record().stockLocation == "mail" and unrelatedChecks == 0,
        "switching actors uses the new character's visible and requestable mail")
    hover(table.concat({actorStock:format(alice.name, 9), labels.stockLocationCount:format(labels.locations.mail, 9),
        labels.baganatorRequestHint, labels.localMailStackTip}, "\n"))
    labels.actorStock, GameTooltip = actorStock, oldTooltip
    assert(initialFormats == 0 and formats == 3, "character stock should format only newly hovered rows")
    inventory, recipes, GetServerTime = oldInventory, oldRecipes, oldClock
end

do
    local fixture = setup(false)
    local current = fixture.NetworkInventory.GetCurrentActor()
    local oldClient, oldRegion, oldVerified = current.client, current.region, current.scopeVerified
    current.client, current.region, current.scopeVerified = "forever", 3, true
    fixture.NetworkInventory.GetActor = function(key) return key == current.key and current or bob end
    local hasWarband, probes = true, 0
    fixture.NetworkInventory.HasWarband = function() probes = probes + 1; return hasWarband end
    load("NetworkOrders", fixture)
    local orders = fixture.NetworkOrders
    local function request(id, quantity, jobID, requirementID, requester)
        return {id = id, kind = "item", status = "requested", itemID = 10, quantity = quantity,
            requesterKey = requester or current.key, sourceKey = bob.key, sourceLocation = "bank",
            linkedJobID = jobID, linkedRequirementID = requirementID}
    end
    local rows = {
        [2] = request(2, 12, 70, 71, bob.key),
        [3] = request(3, 11, 70, 72),
        [8] = request(8, 4, 70, 71),
        [20] = request(20, 9, 70, 71),
        [30] = request(30, 7, 80, 71),
        [31] = "old journal scalar",
    }
    rows[1] = request(1, 15, 70, 71)
    rows[1].kind = "purchase"
    local world, revision = assert(orders.GetScope(current)), 55
    fixture.state.db.networkOrders = {schema = 1, worlds = {[world] = {orders = rows, revision = revision}}}
    local result
    local openOrders = orders.GetOpen
    orders.GetOpen = function(...)
        local opened = openOrders(...)
        result = #opened
        return opened
    end
    fixture.Queue = {AcquisitionRemaining = function() error("existing-only must preserve the read path") end}
    local entry = {job = {id = 70}, itemID = 10, id = 71}
    local function shown(quantity)
        local roster = FluxLogisticsCharacters
        if not roster or not roster:IsShown() then return false end
        local wanted = fixture.L.network.stockRequestQuantity:format(quantity)
        for _, font in ipairs(roster.fontRegions) do
            if font:GetText() == wanted then return true end
        end
    end
    assert(fixture.NetworkUI.OpenQueueSupply(entry, true) and shown(4)
        and not fixture.NetworkQuantity.IsShown() and orders.GetRevision() == revision)
    local scoped = result
    assert(not fixture.NetworkUI.OpenQueueSupply({job = {id = 99}, itemID = 10, id = 71}, true))
    local absent = result

    rows[7] = request(7, 3, 70, 71)
    rows[7].sourceLocation = "warband"
    assert(fixture.NetworkUI.OpenQueueSupply(entry, true) and shown(3) and result == 6 and probes > 0)
    hasWarband = false
    assert(fixture.NetworkUI.OpenQueueSupply(entry, true) and shown(4) and result == 5,
        "an unavailable Warband order cannot replace the earlier eligible match")
    rows[7] = nil
    rows[5] = setmetatable(request(5, 6, 70, 71), {})
    assert(fixture.NetworkUI.OpenQueueSupply(entry, true) and shown(6) and result == 6,
        "saved dynamic rows keep the original ordered list projection")
    assert(scoped == 2 and absent == 0, "queue supply should project only the matching open order rows")
    current.client, current.region, current.scopeVerified = oldClient, oldRegion, oldVerified
end

print("Network inventory sorting, restock targets, character storage, native bag entry and request controls passed")
