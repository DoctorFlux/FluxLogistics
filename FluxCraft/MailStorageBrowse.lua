local _, FC = ...
if FC.disabled or not (FC.NetworkOrders and FC.NetworkOrders.AdjustMailboxStockRequest) then return end

local Browse = {}
FC.MailStorageBrowse = Browse

local L = FC.L.mailStorage
local ACCOUNT = {}
local selected, selectedName, selector, refresh
local chosenView, currentKey
local location = "all"
local cachedStock, cachedKey, cachedLocation, cachedGroups
local locationSnapshot, extraLocations
local requestCountsDirty, requestCountsVersion = nil, 0
local pendingItemLoads = {}

local function displayName(character)
    return character.providerKey or character.name
end

local function locationName(value)
    if value == "all" then return FC.L.network.storageAll or "All Stock" end
    if value == "crafts" then return L.characterCrafts end
    local names = FC.L.network.locations
    return names and names[value] or value
end

local function selectorText()
    if not selected then return L.myMailStorage end
    if selected == currentKey and location == "mail" then return L.myMail end
    return selectedName .. " · " .. locationName(location)
end

local function selectView(key, name, scope, automatic)
    if not automatic then chosenView = true end
    if selected == key and location == scope then return end
    selected, selectedName, location = key, name, scope
    pendingItemLoads = {}
    if selector then selector:SetText(selectorText()) end
    if not automatic then refresh() end
end

local function choices()
    local data = FC.Network.Snapshot()
    local active = FC.NetworkInventory.GetCurrentActor()
    currentKey = active and active.key
    local shortcuts = {{name = L.myMailStorage}, {key = ACCOUNT, name = L.accountScope}}
    if active then
        shortcuts[#shortcuts + 1] = {
            key = active.key, name = L.myMail, characterName = displayName(active), scope = "mail",
        }
    end
    local list = {}
    for _, character in ipairs(data.characters or {}) do
        if not character.hidden then
            list[#list + 1] = {key = character.key, name = displayName(character)}
        end
    end
    table.sort(list, function(a, b)
        return a.name < b.name
    end)
    for _, character in ipairs(list) do shortcuts[#shortcuts + 1] = character end
    return shortcuts
end

local function choiceMatches(choice)
    if selected ~= choice.key then return false end
    if choice.scope then return location == choice.scope end
    return selected ~= currentKey or location ~= "mail"
end

local function chooseCharacter(choice)
    selectView(choice.key, choice.characterName or choice.name, choice.scope or (choice.key and location or "all"))
end

function Browse.Initialize(hasStorage)
    local active = FC.NetworkInventory.GetCurrentActor()
    currentKey = active and active.key
    if chosenView then return end
    if hasStorage then selectView(nil, nil, "all", true)
    else selectView(ACCOUNT, L.accountScope, "all", true) end
end

function Browse.IsOwnMail()
    return selected == nil
end

local function locationChoices()
    if not selected then return {} end
    local rows = {"all", "bags", "bank", "mail"}
    local data = FC.Network.Snapshot()
    if data ~= locationSnapshot then
        locationSnapshot, extraLocations = data, {}
        local seen = {bags = true, bank = true, mail = true}
        local function addLocation(name)
            if not name or seen[name] then return end
            seen[name] = true
            extraLocations[#extraLocations + 1] = name
        end
        for _, item in ipairs(data.items or {}) do
            for _, stock in ipairs(item.stock or {}) do addLocation(stock.location) end
        end
        for _, stock in ipairs(data.observedBrowseRows or {}) do addLocation(stock.location) end
        table.sort(extraLocations)
    end
    for _, name in ipairs(extraLocations or {}) do rows[#rows + 1] = name end
    if FC.NetworkUI and FC.NetworkUI.GetMailboxCraftGroups then rows[#rows + 1] = "crafts" end
    return rows
end

function Browse.CreateSelector(parent, onChange)
    selector = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    selector:SetText(selectorText())
    refresh = onChange
    selector:SetScript("OnHide", function() pendingItemLoads = {} end)
    selector:SetScript("OnClick", function(self)
        local list = choices()
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(self, function(_, root)
                if selected then root:CreateTitle(L.sourceFilter) end
                for _, scope in ipairs(locationChoices()) do
                    root:CreateRadio(locationName(scope), function() return location == scope end,
                        function() selectView(selected, selectedName, scope) end)
                end
                if selected and root.CreateDivider then root:CreateDivider() end
                root:CreateTitle(L.viewCharacter)
                if root.SetScrollMode then root:SetScrollMode(270) end
                for _, choice in ipairs(list) do
                    root:CreateRadio(choice.name, function() return choiceMatches(choice) end,
                        function() chooseCharacter(choice) end)
                end
            end)
        elseif UIDropDownMenu_Initialize and ToggleDropDownMenu then
            self.menu = self.menu or CreateFrame("Frame", nil, self, "UIDropDownMenuTemplate")
            UIDropDownMenu_Initialize(self.menu, function()
                for _, scope in ipairs(locationChoices()) do
                    local info = UIDropDownMenu_CreateInfo()
                    info.text, info.checked = locationName(scope), location == scope
                    info.func = function() selectView(selected, selectedName, scope) end
                    UIDropDownMenu_AddButton(info)
                end
                if selected then
                    local heading = UIDropDownMenu_CreateInfo()
                    heading.text, heading.isTitle, heading.notCheckable = L.viewCharacter, true, true
                    UIDropDownMenu_AddButton(heading)
                end
                for _, choice in ipairs(list) do
                    local info = UIDropDownMenu_CreateInfo()
                    info.text, info.checked = choice.name, choiceMatches(choice)
                    info.func = function() chooseCharacter(choice) end
                    UIDropDownMenu_AddButton(info)
                end
            end, "MENU")
            ToggleDropDownMenu(1, nil, self.menu, self, 0, 0)
        end
    end)
    return selector
end

function Browse.Selected()
    return selected
end

local function updateRequestCounts(groups, key, data)
    local orders = FC.NetworkOrders
    local get = orders.GetRequestedMailboxStock
    local sourceLocation = location ~= "all" and location or nil
    local counts
    if key == ACCOUNT then
        counts = {}
        local function add(source)
            for itemID, count in pairs(source or {}) do counts[itemID] = (counts[itemID] or 0) + count end
        end
        if get and sourceLocation ~= "warband" then
            for _, character in ipairs(data.characters or {}) do
                if not character.hidden then add(get(character.key, sourceLocation)) end
            end
        end
        if orders.GetRequestedStock and (not sourceLocation or sourceLocation == "warband") then
            add(orders.GetRequestedStock(nil, "warband"))
        end
    else
        counts = get and get(key, sourceLocation)
    end
    for _, group in ipairs(groups) do
        group.requested = counts and counts[group.item.itemID]
    end
    requestCountsDirty = nil
    requestCountsVersion = requestCountsVersion + 1
end

local function stockInView(stock, key, data)
    if location ~= "all" and stock.location ~= location then return false end
    local owner = stock.characterKey
    local character = data.byCharacter and data.byCharacter[owner]
    if character and character.hidden then return false end
    return key == ACCOUNT or owner == key or stock.members and stock.members[key] == true
        or not owner and location == "warband" and key == currentKey and stock.location == "warband"
end

function Browse.GetGroups(key)
    local network = FC.Network
    local data = network.Snapshot()
    if data == cachedStock and key == cachedKey and location == cachedLocation then
        if requestCountsDirty and location ~= "crafts" then updateRequestCounts(cachedGroups, key, data) end
        return cachedGroups, location ~= "crafts" and requestCountsVersion or nil
    end
    local account = key == ACCOUNT
    local sourceKey = not account and key or nil
    if location == "crafts" then
        local groups = FC.NetworkUI.GetMailboxCraftGroups(data, sourceKey) or {}
        cachedStock, cachedKey, cachedLocation, cachedGroups = data, key, location, groups
        return groups
    end

    local groups, byID = {}, {}
    local searchKey = location ~= "warband" and sourceKey or nil
    local stamp = GetServerTime and GetServerTime() or time and time() or 0
    local items = searchKey and network.Search(data, "", searchKey) or data.items
    for _, item in ipairs(items) do
        local count, quality, texture, link = 0, nil, nil, item.link
        local sources
        for _, stock in ipairs(item.stock) do
            if stockInView(stock, key, data)
                and (stock.location ~= "mail" or network.IsObservedMail(stock, stamp))
                and stock.status ~= "expired" and (not stock.expiresAt or stock.expiresAt > stamp) then
                count = count + stock.quantity
                quality, texture, link = quality or stock.quality, texture or stock.icon, link or stock.link
                if account and stock.characterKey then
                    sources = sources or {}
                    sources[stock.characterKey] = true
                end
            end
        end
        if count > 0 then
            local group = {key = item.itemID, sourceKey = sourceKey, sources = account and (sources or {}) or nil,
                count = count, quality = quality,
                item = {itemID = item.itemID, name = item.name, link = link, texture = texture}}
            groups[#groups + 1], byID[item.itemID] = group, group
        end
    end
    for _, stock in ipairs(data.observedBrowseRows or {}) do
        if stockInView(stock, key, data) then
            local id = stock.itemID
            local group = byID[id]
            if not group then
                local indexed = data.byItem and data.byItem[id]
                local link = stock.link
                local name = indexed and indexed.name or link and link:match("|h%[(.-)%]|h") or L.unknownItem:format(id)
                group = {key = id, sourceKey = sourceKey, viewOnly = true, count = 0, quality = stock.quality,
                    item = {itemID = id, name = name, link = link, texture = stock.icon}}
                groups[#groups + 1], byID[id] = group, group
            end
            group.count = group.count + stock.quantity
        end
    end

    updateRequestCounts(groups, key, data)
    cachedStock, cachedKey, cachedLocation, cachedGroups = data, key, location, groups
    return groups, requestCountsVersion
end

function Browse.Tooltip(group, tile)
    if group.craft and FC.NetworkUI.MailboxCraftTooltip then return FC.NetworkUI.MailboxCraftTooltip(group, tile) end
    GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
    if group.item.link and GameTooltip.SetHyperlink then GameTooltip:SetHyperlink(group.item.link)
    else GameTooltip:SetText(group.item.name) end
    GameTooltip:AddLine(L.characterStockCount:format(group.count))
    if group.requested then GameTooltip:AddLine(FC.L.network.stockRequestQuantity:format(group.requested), 1, 0.82, 0) end
    GameTooltip:AddLine(group.viewOnly and L.observedStockHint or L.characterRequestHint, 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

local function requestResult(result, reason, clear)
    local networkText = FC.L.network
    local message = result and (clear and networkText.stockRequestCleared
        or networkText.stockRequestQuantity:format(result.quantity))
        or reason ~= "request-nothing-to-clear" and (networkText.errors[reason] or networkText.errors["invalid-request"])
    if message and DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(message) end
    return result ~= nil
end

local function loadRequestItem(itemID, mode, retry)
    if not C_Item or not C_Item.IsItemDataCachedByID or C_Item.IsItemDataCachedByID(itemID) ~= false
        or not Item or not Item.CreateFromItemID then
        return false
    end

    local requests = pendingItemLoads[itemID]
    if not requests then
        requests = {}
        pendingItemLoads[itemID] = requests
    end
    if requests[mode] then return true end

    local item = Item:CreateFromItemID(itemID)
    if not item or not item.ContinueOnItemLoad then return false end

    local token = {}
    local function finish()
        if pendingItemLoads[itemID] ~= requests or requests[mode] ~= token then return false end
        requests[mode] = nil
        return not (selector and selector.IsVisible and not selector:IsVisible())
            and not (InCombatLockdown and InCombatLockdown())
    end

    requests[mode] = token
    item:ContinueOnItemLoad(function()
        if finish() then retry() end
    end)
    if requests[mode] == token then
        requestResult(nil, "request-item-data-loading")
        if C_Timer and C_Timer.After then
            C_Timer.After(8, function()
                if finish() then requestResult(nil, "request-stock-unavailable") end
            end)
        end
    end
    return true
end

local personalPickup = {bank = true, mail = true, warband = true}
local pickupOrder = {"bank", "mail", "warband"}

local function playerStockLimit(orders, itemID, actorKey, scope)
    local network = FC.Network
    local stamp = GetServerTime and GetServerTime() or time and time() or 0
    local maximum = network.GetStockRequestLimit(network.Snapshot(), itemID, actorKey, actorKey, scope, stamp)
    return math.max(0, maximum - orders.GetRequestedSourceCount(itemID, actorKey, scope))
end

local function clearRequest(group, sourceLocation, actor)
    local orders = FC.NetworkOrders
    local itemID, sourceKey = group.item.itemID, group.sourceKey
    if not sourceKey then
        local result, reason = orders.AdjustAccountStockRequest(itemID, nil, true, sourceLocation)
        local storage = orders.ClearMailboxStorageRequest(itemID, nil, sourceLocation)
        return result or storage, reason
    end
    if not actor or actor.key ~= sourceKey then
        return orders.AdjustMailboxStockRequest(itemID, sourceKey, nil, true)
    end
    if sourceLocation then
        if personalPickup[sourceLocation] then
            return orders.AdjustStockRequest(itemID, sourceKey, sourceLocation, nil, true)
        end
    else
        local cleared
        for _, scope in ipairs(pickupOrder) do
            cleared = orders.AdjustStockRequest(itemID, sourceKey, scope, nil, true) or cleared
        end
        if cleared then return cleared end
    end
    return nil, "request-nothing-to-clear"
end

local function requestRoute(group, sourceLocation, delivery, actor)
    local orders = FC.NetworkOrders
    local itemID, sourceKey = group.item.itemID, group.sourceKey
    if not sourceKey and not delivery then
        return function() return orders.GetAccountStockRequest(itemID, sourceLocation) end,
            function(count) return orders.AdjustAccountStockRequest(itemID, count, false, sourceLocation) end
    end
    if not sourceKey then
        local maximum = 0
        for donor in pairs(group.sources or {}) do
            if not actor or actor.key ~= donor then
                local amount = orders.GetMailboxStockRequestLimit(itemID, donor, sourceLocation)
                if amount > maximum or amount > 0 and amount == maximum and donor < sourceKey then
                    sourceKey, maximum = donor, amount
                end
            end
        end
        if not sourceKey then return end
    end
    if actor and actor.key == sourceKey then
        if delivery then return end
        if not sourceLocation then
            for _, scope in ipairs(pickupOrder) do
                if playerStockLimit(orders, itemID, sourceKey, scope) > 0 then
                    sourceLocation = scope
                    break
                end
            end
        end
        if not personalPickup[sourceLocation] then return end
        return function() return playerStockLimit(orders, itemID, sourceKey, sourceLocation) end,
            function(count) return orders.AdjustStockRequest(itemID, sourceKey, sourceLocation, count, false) end
    end
    return function() return orders.GetMailboxStockRequestLimit(itemID, sourceKey, sourceLocation) end,
        function(count) return orders.AdjustMailboxStockRequest(itemID, sourceKey, count, false, delivery, sourceLocation) end
end

function Browse.Click(group, mouseButton, tile)
    if InCombatLockdown and InCombatLockdown() then return end
    local delivery = IsShiftKeyDown and IsShiftKeyDown() and "storage" or nil
    if group.craft then return FC.NetworkUI.ClickMailboxCraft(group, mouseButton, tile, delivery) end
    if group.viewOnly then return end
    local itemID = group.item.itemID
    local sourceLocation = location ~= "all" and location or nil
    local actor = FC.NetworkInventory.GetCurrentActor()
    if mouseButton == "RightButton" then
        pendingItemLoads[itemID] = nil
        local result, reason = clearRequest(group, sourceLocation, actor)
        return requestResult(result, reason, true)
    end
    if mouseButton ~= "LeftButton" then return end
    local quantityPicker = IsControlKeyDown and IsControlKeyDown()
    local mode = (delivery or "bag") .. (quantityPicker and ":quantity" or "")
    local pending = pendingItemLoads[itemID]
    if pending and pending[mode] then return end

    local function request(anchor, mayLoad)
        local limit, submit = requestRoute(group, sourceLocation, delivery, actor)
        local result, reason = nil, "request-stock-unavailable"
        if limit and quantityPicker then
            local maximum, _, unavailable = limit()
            if maximum and maximum > 0 then
                return FC.NetworkQuantity.Open(anchor, {
                    title = (delivery == "storage" and L.requestToStorage or L.requestToBags):format(group.item.name),
                    itemID = itemID,
                    getMaximum = limit,
                    submit = function(count) return requestResult(submit(count)) end,
                })
            end
            reason = unavailable or reason
        elseif submit then
            result, reason = submit(1)
        end
        if mayLoad and reason == "request-stock-unavailable" and loadRequestItem(itemID, mode, function()
            cachedStock = nil
            request(selector or tile, false)
        end) then return end
        return requestResult(result, reason)
    end
    return request(tile, true)
end

if FC.On then
    local function visibleUpdate()
        if selected and selector and selector:IsVisible() then FC:Emit("MAIL_STORAGE_BROWSE_CHANGED") end
    end
    FC:On("NETWORK_ORDERS_CHANGED", function()
        requestCountsDirty = true
        if location ~= "crafts" then visibleUpdate() end
    end)
    FC:On("MAIL_STORAGE_STOCK_CHANGED", function()
        cachedStock = nil
        visibleUpdate()
    end)
    FC:On("INVENTORY_CHANGED", visibleUpdate)
    FC:On("CRAFTING_PREFERENCES_CHANGED", function()
        if location == "crafts" then
            cachedStock = nil
            visibleUpdate()
        end
    end)
end
