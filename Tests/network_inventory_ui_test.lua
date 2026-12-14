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

alice.providerKey, bob.providerKey = "Alice-World", "Bob-World"
local opened, standalone = {}, {}
local function record(character, source, query)
    opened[#opened + 1] = {character, source, query}
    return true
end
Flux = {AccountInventory = {
    OpenAll = function() return record("all") end,
    OpenCharacter = record,
    Open = function(options) return record(options.all and "all", options.source, options.query) end,
    GetStandaloneWindow = function() return standalone end,
}}

local ns, bags = setup(false)
bags:SetSize(220, 180)
bags:Show()
ns.NetworkUI.HasCharacterMail = function(key) return key == alice.key end
dispatch("ADDON_LOADED", "_FluxUI")
for index, button in ipairs({bags.fluxLogisticsCharacters, bags.fluxLogisticsBank, bags.fluxLogisticsMail}) do
    assert(button:IsShown(), "native bag shortcut " .. index .. " is available")
    button:Fire("OnClick")
end
assert(#opened == 3 and opened[1][1] == "all")
assert(opened[2][1] == alice.providerKey and opened[2][2] == "bank")
assert(opened[3][1] == alice.providerKey and opened[3][2] == "mail")
assert(ns.NetworkUI.OpenAllCharacterStock(bob.key, bags, "bank"))
assert(opened[4][1] == bob.providerKey and opened[4][2] == "bank")
assert(ns.NetworkUI.OpenAccountStock(nil, "20", "crafts") == standalone)
assert(opened[5][1] == "all" and opened[5][2] == "crafts" and opened[5][3] == "20")
assert(ns.NetworkUI.OpenItem(10) and opened[6][3] == "10")
assert(not ns.NetworkUI.OpenAllCharacterStock("missing", bags, "mail") and #opened == 6)

local baga, native = setup(true)
assert(not native.fluxLogisticsCharacters, "Baganator owns its bag shortcuts")
assert(baga.NetworkUI.Open("characters") == standalone and opened[7][1] == "all")
assert(baga.NetworkUI.OpenAllCharacterStock(bob.key, nil, "mail"))
assert(opened[8][1] == bob.providerKey and opened[8][2] == "mail")
Flux = nil
assert(not baga.NetworkUI.Open("characters"))
assert(not FluxLogisticsCharacters and not FluxLogisticsStockView and not FluxLogisticsBaganatorMail)
do
    local callbacks, collector, calls = {}, nil, 0
    Flux = {Mail = {RegisterTrackedDeliveryCollector = function(callback) collector = callback end}}
    local companion = setup(false, nil, callbacks)
    local transport = false
    companion.NetworkOrders.HasMailTransport = function() return transport end
    companion.NetworkFollowup = {AutoCollectAtMailbox = function(closed, inboxChanged)
        assert(closed == nil and inboxChanged == true)
        calls = calls + 1
        return true
    end}
    for _, callback in ipairs(callbacks.READY) do callback() end
    assert(not collector and calls == 0, "a client without tracked transport registers no action")
    transport = true
    for _, callback in ipairs(callbacks.READY) do callback() end
    assert(collector and calls == 0, "registration only exposes the action")
    assert(collector() and calls == 1, "an explicit action rechecks the existing tracked delivery pass")
    Flux = nil
end
do
    local callbacks, actions = {}, nil
    Flux = {AccountInventory = {
        RegisterActions = function(bridge) actions = bridge end,
        GetCharacters = function() return {{id = "banker-inventory-id", key = bob.providerKey}} end,
    }}
    local bridge = setup(false, nil, callbacks)
    for _, ready in ipairs(callbacks.READY) do ready() end
    assert(actions, "the live registration path must publish the shared inventory actions")
    assert(#actions.ListMailboxLogisticsActions() == 0)
    local mailboxRow = {orderID = 77, itemID = 10, phase = "prepare-mail", quantity = 3}
    bridge.NetworkFollowup = {
        GetMailboxActions = function() return {mailboxRow} end,
        ClickMailboxAction = function(selection)
            assert(selection == mailboxRow, "the mailbox sends the full selection token to its owner")
            return false, "mail-draft-in-use"
        end,
    }
    assert(actions.ListMailboxLogisticsActions()[1] == mailboxRow)
    local worked, feedback, code = actions.ProcessMailboxLogisticsAction(mailboxRow)
    assert(not worked and feedback == bridge.L.network.errors["mail-draft-in-use"] and code == "mail-draft-in-use")
    bridge.NetworkFollowup = nil
    local pooled, personal = 0, 0
    local orders = bridge.NetworkOrders
    orders.AdjustAccountStockRequest = function(itemID, delta, clear, source)
        assert(itemID == 10 and clear == false and (source == nil or source == "mail"))
        pooled = math.max(0, pooled + delta)
        return {quantity = pooled}
    end
    orders.AdjustStockRequest = function(itemID, owner, location, delta, clear, bound)
        assert(itemID == 10 and owner == bob.key and location == "mail" and clear == false and bound ~= true)
        personal = math.max(0, personal + delta)
        return {quantity = personal}
    end
    orders.GetRequestedAccountStock = function(source)
        assert(source == nil or source == "mail")
        return {[10] = pooled}
    end
    orders.GetRequestedStock = function(owner, source)
        assert(owner == bob.key and source == "mail")
        return {[10] = personal}
    end
    local stored = {itemID = 10, owner = "banker-inventory-id", source = "storage"}
    assert(actions.ClickStock(stored, "LeftButton", nil, true, nil, nil, 1))
    assert(actions.ClickStock(stored, "LeftButton", nil, true, "storage", nil, 10))
    local read = actions.GetStockRequestReader(true, "storage")
    assert(read(stored) == 11)
    local transit = {itemID = 10, source = "transit"}
    assert(actions.GetStockRequestReader(true)(transit) == 11
        and actions.GetStockRequestReader(true, "transit")(transit) == 11,
        "a pooled request stays visible once the last physical stack moves to a sent envelope")
    local incoming = {itemID = 10, source = "incoming"}
    assert(actions.ClickStock(transit, "RightButton", nil, true, nil, nil, -1) and pooled == 10,
        "an all-items transit tile can reduce the pooled request")
    assert(actions.ClickStock(transit, "RightButton", nil, true, "transit", nil, -1) and pooled == 9)
    assert(actions.ClickStock(incoming, "RightButton", nil, true, "incoming", nil, -10) and pooled == 0,
        "the incoming view can reduce an editable pooled request to zero")
    assert(not actions.ClickStock(transit, "LeftButton", nil, true, nil, nil, 1)
        and not actions.ClickStock(transit, "RightButton", nil, false, nil, nil, -1),
        "transit is not a new supply source or a character request scope")
    assert(actions.ClickStock(stored, "LeftButton", nil, true, "storage", nil, 10))
    assert(actions.ClickStock(stored, "LeftButton", nil, true, nil, nil, 1))
    assert(actions.ClickStock(stored, "RightButton", nil, true, "storage", nil, -10) and pooled == 1)
    assert(actions.ClickStock(stored, "RightButton", nil, true, "storage", nil, -1) and pooled == 0)
    assert(actions.ClickStock(stored, "LeftButton", nil, false, "storage", nil, 1))
    assert(actions.GetStockRequestReader(false, "storage")(stored) == 1)
    assert(actions.ClickStock(stored, "RightButton", nil, false, "storage", nil, -1) and personal == 0)
    local bound = {itemID = 10, owner = stored.owner, source = "bags", bound = true, soulbound = true}
    local equipped = {itemID = 10, owner = stored.owner, source = "equipped"}
    local anotherAlt = {itemID = 10, owner = "another-alt", source = "storage"}
    assert(not actions.ClickStock(bound, "LeftButton", nil, false, "bags", {bound, stored}, 1))
    assert(not actions.ClickStock(equipped, "LeftButton", nil, false, nil, {equipped, anotherAlt}, 1))
    assert(actions.ClickStock(bound, "LeftButton", nil, false, nil, {bound, stored}, 1) and personal == 1,
        "an aggregate tile can request an unbound copy held by the same character")
    assert(actions.GetStockRequestReader(false)(equipped, {equipped, stored}) == 1,
        "the badge resolves the same request location when the representative changes")
    assert(actions.ClickStock(equipped, "RightButton", nil, false, nil, {equipped, stored}, -1) and personal == 0)
    bridge.NetworkInventory.GetActorByStorageOwner = function(key)
        if key == "Player-1-00000001" then return bob end
    end
    local storageOnly = {itemID = 10, owner = "Player-1-00000001", source = "storage"}
    assert(actions.ClickStock(storageOnly, "LeftButton", nil, false, "storage", nil, 1) and personal == 1)
    assert(not actions.ClickStock({itemID = 10, source = "transit"}, "LeftButton", nil, true, nil, nil, 1))

    load("NetworkOrders", bridge)
    for _, actor in ipairs({alice, bob}) do
        actor.client, actor.region, actor.scopeVerified = "forever", 1, true
    end
    bridge.NetworkInventory.GetActor = function(key) return key == alice.key and alice or key == bob.key and bob end
    local storedQuantity, snapshotRevision = 193, 2
    bridge.NetworkInventory.Snapshot = function()
        return {revision = snapshotRevision, characters = {alice, bob}, byItem = {
            [5634] = {
                {characterKey = bob.key, location = "mail", status = "cached", quantity = storedQuantity,
                    mailStorage = true, transferable = true},
                {characterKey = bob.key, location = "bags", status = "cached", quantity = 10, transferable = true, available = true},
                {characterKey = alice.key, location = "auctions", status = "cached", quantity = 173},
            },
        }}
    end
    local potion = {itemID = 5634, owner = "banker-inventory-id", source = "storage"}
    assert(bridge.NetworkOrders.GetAccountStockRequest(5634, "mail") == 193)
    assert(actions.ClickStock(potion, "LeftButton", nil, true, "storage", nil, 1))
    local remaining, requested = bridge.NetworkOrders.GetAccountStockRequest(5634, "mail")
    assert(remaining == 192 and requested == 1 and actions.GetStockRequestReader(true, "storage")(potion) == 1,
        "193 stored potions contribute once and the inventory click reserves one through the real order service")
    assert(actions.ClickStock(potion, "RightButton", nil, true, "storage", nil, -1))
    assert(bridge.NetworkOrders.GetAccountStockRequest(5634, "mail") == 193)

    assert(actions.ClickStock(potion, "LeftButton", nil, false, "storage", nil, 1))
    assert(actions.GetStockRequestReader(false, "storage")(potion) == 1)
    assert(actions.GetStockRequestReader(true)(potion) == 1
        and actions.GetStockRequestReader(true, "storage")(potion) == 1,
        "an exact-character request remains visible after switching to All characters")
    assert(actions.ClickStock(potion, "RightButton", nil, true, "storage", nil, -1))
    assert(not actions.GetStockRequestReader(false, "storage")(potion)
        and not actions.GetStockRequestReader(true)(potion),
        "the pooled decrement edits the same saved request")
    assert(bridge.NetworkOrders.GetAccountStockRequest(5634, "mail") == 193)

    local bagsPotion = {itemID = 5634, owner = potion.owner, source = "bags"}
    assert(actions.ClickStock(bagsPotion, "LeftButton", nil, false, "bags", nil, 1))
    assert(actions.ClickStock(potion, "LeftButton", nil, false, "storage", nil, 1))
    local aggregateRead = actions.GetStockRequestReader(false, nil, true)
    assert(aggregateRead(bagsPotion, {bagsPotion, potion}) == 2
        and aggregateRead(potion, {potion, bagsPotion}) == 2,
        "an aggregate character request badge includes both sources whichever stack represents the item")
    assert(actions.GetStockRequestReader(false, "bags", true)(bagsPotion) == 1)
    assert(actions.GetStockRequestReader(false, nil, false)(bagsPotion) == 1,
        "physical slots continue to show their own scope")
    assert(actions.ClickStock(bagsPotion, "RightButton", nil, false, nil, {bagsPotion, potion}, -1, true))
    assert(not actions.GetStockRequestReader(false, "storage", true)(potion)
        and actions.GetStockRequestReader(false, "bags", true)(bagsPotion) == 1,
        "the aggregate decrement reduces the newest request across sources")
    assert(actions.ClickStock(potion, "RightButton", nil, false, nil, {potion, bagsPotion}, -10, true))
    assert(not actions.GetStockRequestReader(false, nil, true)(potion))
    assert(bridge.NetworkOrders.GetAccountStockRequest(5634, "mail") == 193)

    storedQuantity, snapshotRevision = 10, 3
    for _, isPooled in ipairs({true, false}) do
        for _ = 1, 5 do assert(actions.ClickStock(potion, "LeftButton", nil, isPooled, "storage", nil, 1)) end
        local readRequest = actions.GetStockRequestReader(isPooled, "storage")
        assert(readRequest(potion) == 5)
        local _, exactError
        if isPooled then
            _, exactError = bridge.NetworkOrders.AdjustAccountStockRequest(5634, 10, false, "mail")
        else
            _, exactError = bridge.NetworkOrders.AdjustStockRequest(5634, bob.key, "mail", 10, false)
        end
        assert(exactError == "request-stock-limit", "exact quantities keep their existing validation")
        assert(actions.ClickStock(potion, "LeftButton", nil, isPooled, "storage", nil, 10))
        readRequest = actions.GetStockRequestReader(isPooled, "storage")
        assert(readRequest(potion) == 10, "Shift-left-click adds the five available units to the existing five")
        local revision = bridge.NetworkOrders.GetRevision()
        assert(actions.ClickStock(potion, "LeftButton", nil, isPooled, "storage", nil, 10)
            and bridge.NetworkOrders.GetRevision() == revision, "repeating the shortcut at the limit changes no order")
        assert(actions.ClickStock(potion, "RightButton", nil, isPooled, "storage", nil, -10))
    end

    do
        Flux.AcquisitionCosts = {GetIdentity = function(link)
            if type(link) == "string" then return link:match("|H(item:[%d:%-]+)|h") or link:match("^(item:[%d:%-]+)$") end
        end}
        local identities = {}
        load("NetworkInventory", identities)
        bridge.NetworkInventory.GetItemIdentity = identities.NetworkInventory.GetItemIdentity
        bridge.NetworkInventory.GetStockIdentityQuantity = identities.NetworkInventory.GetStockIdentityQuantity
        local firstIdentity, secondIdentity = "item:5634:1", "item:5634:2"
        local first = {itemID = 5634, owner = potion.owner, source = "storage", identity = firstIdentity}
        local second = {itemID = 5634, owner = potion.owner, source = "storage", identity = secondIdentity,
            link = "|Hitem:5634:2|h[Second variant]|h"}
        local secondBags = {itemID = 5634, owner = potion.owner, source = "bags", identity = secondIdentity}
        local function recorded(identity, quantity, location)
            return {characterKey = bob.key, location = location, status = "cached", quantity = quantity,
                transferable = true, available = true, mailStorage = location == "mail",
                identity = identity, link = identity and ("|H" .. identity .. "|h[Potion]|h")}
        end
        local exactRows = {recorded(firstIdentity, 4, "mail"), recorded(secondIdentity, 9, "mail"),
            recorded(secondIdentity, 3, "bags"), recorded(nil, 100, "mail")}
        snapshotRevision = snapshotRevision + 1
        bridge.NetworkInventory.Snapshot = function()
            return {revision = snapshotRevision, characters = {alice, bob}, byItem = {[5634] = exactRows}}
        end

        assert(actions.ClickStock(first, "LeftButton", nil, true, "storage", nil, 10))
        local pooled = actions.GetStockRequestReader(true, "storage")
        assert(pooled(first) == 4 and not pooled(second), "a bulk click reserves only the positively identified variant")
        assert(actions.ClickStock(second, "LeftButton", nil, false, "storage", nil, 1))
        assert(actions.ClickStock(secondBags, "LeftButton", nil, false, "bags", nil, 1))
        local aggregate = actions.GetStockRequestReader(false, nil, true)
        assert(aggregate(second, {second, secondBags}) == 2)
        assert(actions.ClickStock(secondBags, "RightButton", nil, false, nil, {secondBags, second}, -1, true))
        assert(not actions.GetStockRequestReader(false, "bags", true)(secondBags)
            and actions.GetStockRequestReader(false, "storage", true)(second) == 1,
            "aggregate decrement selects the newest request for the clicked variant")

        local picker = bridge.NetworkQuantity
        local anchorButton = CreateFrame("Button")
        assert(actions.RequestStock(second, anchorButton) and picker.anchor == anchorButton and picker.Refresh() == 8,
            "the exact item link opens an ordinary quantity picker instead of entering the linked-job path")
        assert(picker.Confirm(2))
        local transit = {itemID = 5634, source = "transit", identity = secondIdentity}
        assert(actions.GetStockRequestReader(true, "transit")(transit) == 3)
        assert(actions.ClickStock(transit, "RightButton", nil, true, "transit", nil, -1))
        pooled = actions.GetStockRequestReader(true)
        assert(pooled(first) == 4 and pooled(second) == 2, "transit changes only the matching variant's badge")
        local mismatched = {itemID = 5634, owner = potion.owner, source = "storage", identity = "item:10:2"}
        assert(not actions.ClickStock(mismatched, "LeftButton", nil, true, "storage", nil, 1)
            and not actions.RequestStock(mismatched) and not pooled(mismatched), "malformed identity cannot broaden a request")
        local wrongRepresentative = {itemID = 5634, owner = potion.owner, source = "equipped", identity = firstIdentity}
        assert(not actions.ClickStock(wrongRepresentative, "LeftButton", nil, false, nil, {wrongRepresentative, second}, 1),
            "scope fallback cannot use another variant's stack")
        assert(actions.ClickStock(first, "RightButton", nil, true, "storage", nil, -10))
        pooled = actions.GetStockRequestReader(true, "storage")
        assert(not pooled(first) and pooled(second) == 2, "a bulk decrease clears just the matching variant")

        local priorCached, priorItem = C_Item.IsItemDataCachedByID, Item
        local loadCallbacks = {}
        C_Item.IsItemDataCachedByID = function() return false end
        Item = {CreateFromItemID = function(_, id)
            assert(id == 5634)
            return {ContinueOnItemLoad = function(_, loaded) loadCallbacks[#loadCallbacks + 1] = loaded end}
        end}
        local waitingFirst = {itemID = 5634, owner = potion.owner, source = "storage", identity = "item:5634:3"}
        local waitingSecond = {itemID = 5634, owner = potion.owner, source = "storage", identity = "item:5634:4"}
        assert(actions.ClickStock(waitingFirst, "LeftButton", nil, true, "storage", nil, 1))
        assert(actions.ClickStock(waitingSecond, "LeftButton", nil, true, "storage", nil, 1))
        assert(#loadCallbacks == 2, "two variants share item data but not pending request keys")
        assert(actions.ClickStock(waitingFirst, "RightButton", nil, true, "storage", nil, -1))
        exactRows[#exactRows + 1] = recorded(waitingFirst.identity, 2, "mail")
        exactRows[#exactRows + 1] = recorded(waitingSecond.identity, 2, "mail")
        snapshotRevision = snapshotRevision + 1
        for _, ready in ipairs(loadCallbacks) do ready() end
        pooled = actions.GetStockRequestReader(true, "storage")
        assert(not pooled(waitingFirst) and pooled(waitingSecond) == 1,
            "clearing one pending item-load request retains the other variant's request")
        C_Item.IsItemDataCachedByID, Item = priorCached, priorItem
    end

    local oldServerTime, oldUptime = GetServerTime, GetTime
    GetServerTime, GetTime = function() return 100000 end, function() return 500 end
    bridge.NetworkRecipes.GetCooldown = function(recipe)
        return {known = true, charges = 0, maxCharges = 1, duration = 200, readyAt = recipe.readyAt}
    end
    load("NetworkCooldownView", bridge)
    local recipe = {recipeId = 101, characterKey = bob.key, readyAt = 100180}
    local craft = {cooldownCandidates = {recipe}, cooldownRecipe = recipe}
    local function newTile()
        local tile = CreateFrame("Button", nil, UIParent)
        tile.icon = tile:CreateTexture()
        tile.craftLabel = tile:CreateFontString()
        tile.craftBackground = tile:CreateTexture()
        tile.craftCount = tile:CreateFontString()
        return tile
    end
    local first, second = newTile(), newTile()
    actions.PaintCraftCooldown(first, craft)
    assert(first.record == craft and first.cooldownText:GetText() == "3:00" and first.cooldownSwipe:IsShown())
    actions.PaintCraftCooldown(first, nil)
    actions.PaintCraftCooldown(second, craft)
    assert(not first.cooldownText:IsShown() and not first.cooldownSwipe:IsShown() and first.record == nil,
        "an ordinary or empty slot loses the old recipe's cooldown")
    assert(second.record == craft and second.cooldownText:GetText() == "3:00" and second.cooldownSwipe:IsShown(),
        "the recipe cooldown follows the craft when the grid reuses a different tile")
    GetServerTime, GetTime, Flux = oldServerTime, oldUptime, nil
end
print("shared inventory launcher, Mail Storage request and craft cooldown tests passed")
