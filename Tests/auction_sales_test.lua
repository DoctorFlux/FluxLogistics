local saleTemplate = "A buyer has been found for your auction of %s."
local unpackValues = table.unpack or unpack
local packValues = table.pack or function(...) return {n = select("#", ...), ...} end

local function loadInEnvironment(path, env)
    local chunk = assert(loadfile(path, "t", env))
    if setfenv then setfenv(chunk, env) end
    return chunk
end

local function fixture(client, legacy, savedListings, noChat)
    local state = {messages = {}, events = {}, timers = {}, owned = {}, inbox = {}, secrets = {}, payouts = {}, now = 10000}
    local env = setmetatable({}, {__index = _G})
    env._G = env
    env.FluxLogisticsAuctionSalesDB = savedListings
    env.ERR_AUCTION_SOLD_S = saleTemplate
    env.AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s"
    env.ChatTypeInfo = {SYSTEM = {r = 1, g = 1, b = 0, id = 7}}
    env.Enum = {AuctionHouseNotification = {AuctionSold = 4}, AuctionStatus = {Active = 0, Sold = 1}}
    env.issecretvalue = function(value) return state.secrets[value] == true end
    env.canaccessvalue = function(value) return not env.issecretvalue(value) end
    env.GetTime = function() return state.now end
    env.GetServerTime = function() return math.floor(state.now) end
    env.time = env.GetServerTime
    env.GetGameTime = function()
        return math.floor(state.now / 3600) % 24, math.floor(state.now / 60) % 60
    end
    env.C_Timer = {After = function(seconds, callback)
        state.timers[#state.timers + 1] = {due = state.now + seconds, callback = callback}
    end}
    env.C_EventUtils = {IsEventValid = function() return true end}
    env.IsUsingLegacyAuctionClient = function() return legacy end
    env.Flux = {Cap = {HasLegacyAuctionHouse = env.IsUsingLegacyAuctionClient, hasLegacyAuctionHouse = legacy}}
    env.IsLoggedIn = function() return true end
    env.CreateFrame = function()
        local frame = {registered = {}}
        function frame:RegisterEvent(event) self.registered[event] = true end
        function frame:UnregisterEvent(event) self.registered[event] = nil end
        function frame:SetScript(script, callback) self[script] = callback end
        state.events[#state.events + 1] = frame
        return frame
    end

    local function money(copper) return ("amount(%d)"):format(copper) end
    env.GetMoneyString, env.GetCoinTextureString = money, money
    env.C_CurrencyInfo = {GetCoinTextureString = money}
    local function ownedItem(itemID)
        for _, auction in ipairs(state.owned) do
            if auction.itemKey.itemID == itemID then return auction end
        end
    end
    env.GetItemInfo = function(item)
        if type(item) == "string" then return item:match("%[(.-)%]") end
        local auction = ownedItem(item)
        if auction then return auction.name end
    end
    env.C_Item = {GetItemInfo = env.GetItemInfo}
    env.C_AuctionHouse = {
        GetOwnedAuctions = function() return state.owned end,
        GetOwnedAuctionInfo = function(index) return state.owned[index] end,
        GetNumOwnedAuctions = function() return #state.owned end,
        HasFullOwnedAuctionResults = function() return true end,
        QueryOwnedAuctions = function(sorts)
            assert(state.auctionVisible and type(sorts) == "table", "queried owned auctions outside the Auction House")
        end,
        GetItemKeyInfo = function(key)
            local auction = ownedItem(key.itemID)
            if auction then return {itemName = auction.name, isCommodity = auction.commodity == true} end
        end,
    }
    env.AuctionHouseFrame = {IsShown = function() return state.auctionVisible end}
    env.GetNumAuctionItems = function(kind)
        assert(kind == "owner")
        return #state.owned, state.ownedTotal or #state.owned
    end
    env.GetAuctionItemInfo = function(kind, index)
        assert(kind == "owner")
        state.ownedReads = (state.ownedReads or 0) + 1
        local row = state.owned[index]
        return row.name, 0, row.quantity, 1, true, 0, "", 0, 0, row.buyoutAmount,
            row.bidAmount, "Buyer", "Buyer-Realm", "Seller", "Seller-Realm", row.status, row.itemKey.itemID
    end
    env.GetAuctionItemLink = function(_, index) return state.owned[index].itemLink end
    env.GetAuctionItemTimeLeft = function() return 3000 end
    env.GetInboxNumItems = function() return #state.inbox, #state.inbox end
    env.InboxFrame = {}
    env.OpenMailFrame = {IsVisible = function() return state.letterOpen == true end}
    env.GetInboxHeaderInfo = function(index)
        local invoice = state.inbox[index]
        local attachedMoney = invoice.attachedMoney or (invoice.kind == "seller_temp_invoice" and 0
            or invoice.total + (invoice.deposit or 0) - (invoice.cut or 0))
        return 0, 0, "Auction House", env.AUCTION_SOLD_MAIL_SUBJECT:format(invoice.name),
            attachedMoney, 0, invoice.daysLeft or 30, 0, false, false, true, false, false
    end
    env.GetInboxInvoiceInfo = function(index)
        local invoice = state.inbox[index]
        local eta = invoice.eta
        local hour, minute
        if eta then hour, minute = math.floor(eta / 60), eta % 60 end
        return invoice.kind or "seller", invoice.name, "Buyer", invoice.total, invoice.total,
            invoice.deposit or 0, invoice.cut or 0, 0, hour, minute, invoice.quantity, false
    end

    local chat = {}
    function chat:AddMessage(...)
        state.messages[#state.messages + 1] = packValues(...)
    end
    function chat:GetNumMessages() return #state.messages end
    function chat:GetMessageInfo(index)
        local message = state.messages[index]
        if message then return unpackValues(message, 1, message.n) end
    end
    function chat:TransformMessages(predicate, transform)
        for index, message in ipairs(state.messages) do
            if predicate(unpackValues(message, 1, message.n)) then
                state.messages[index] = packValues(transform(unpackValues(message, 1, message.n)))
            end
        end
    end
    function chat:RemoveMessagesByPredicate(predicate)
        local remaining = {}
        for _, message in ipairs(state.messages) do
            if not predicate(unpackValues(message, 1, message.n)) then
                remaining[#remaining + 1] = message
            end
        end
        state.messages = remaining
    end
    if not noChat then env.DEFAULT_CHAT_FRAME = chat end
    env.CHAT_FRAMES = {"ChatFrame1"}
    env.ChatFrame1 = chat
    env.hooksecurefunc = function(owner, method, callback)
        local original = assert(owner[method])
        owner[method] = function(...)
            original(...)
            callback(...)
        end
    end

    function state:emit(event, ...)
        if event == "AUCTION_HOUSE_SHOW" then self.auctionVisible = true end
        if event == "AUCTION_HOUSE_CLOSED" then self.auctionVisible = false end
        if event == "MAIL_CLOSED" then self.letterOpen = false end
        for _, frame in ipairs(self.events) do
            if frame.registered[event] then frame:OnEvent(event, ...) end
        end
    end
    function state:openLetter(index)
        env.InboxFrame.openMailID = index
        self.letterOpen = index ~= nil
    end
    function state:advance(seconds)
        local untilTime, passes = self.now + seconds, 0
        while true do
            local nextIndex, nextTime
            for index, timer in ipairs(self.timers) do
                if timer.due <= untilTime and (not nextTime or timer.due < nextTime) then
                    nextIndex, nextTime = index, timer.due
                end
            end
            if not nextIndex then break end
            passes = passes + 1
            assert(passes < 100, "auction sales did not settle")
            self.now = math.max(self.now, nextTime)
            table.remove(self.timers, nextIndex).callback()
        end
        self.now = untilTime
    end
    function state:flush() self:advance(0) end
    function state:chat(text, chatType)
        chat:AddMessage(text, 1, 1, 0, chatType or 7, nil, "metadata")
    end
    function state:savedListings() return env.FluxLogisticsAuctionSalesDB end
    function state:notice(item, id, chatFirst)
        local text = saleTemplate:format(item)
        if chatFirst then self:chat(text) end
        self:emit("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", env.Enum.AuctionHouseNotification.AuctionSold, item, id)
        if not chatFirst then self:chat(text) end
    end

    local addon = {target = client, state = {ready = true, char = {}}, L = {}, Pricing = {FormatCopper = money}}
    function addon:On(event, callback)
        if event == "READY" then callback(self) end
    end
    function addon:Emit(event, payload)
        local observed = state.payouts[event] or {}
        state.payouts[event] = observed
        observed[#observed + 1] = payload
    end
    loadInEnvironment("FluxCraft/Locale.lua", env)("FluxLogistics", addon)
    loadInEnvironment("FluxCraft/AuctionSales.lua", env)("FluxLogistics", addon)
    state.auctionSales, state.environment = addon.AuctionSales, env
    state:emit("ADDON_LOADED", "FluxLogistics")
    state:emit("PLAYER_LOGIN")
    return state
end

local function row(id, name, quantity, total)
    return {
        auctionID = id, name = name, itemKey = {itemID = id}, itemLink = "|Hitem:" .. id .. "|h[" .. name .. "]|h",
        quantity = quantity, status = 1, bidAmount = total, buyoutAmount = total,
    }
end

do
    local sales = fixture("retail", false)
    local writes = {}
    local function rawIdentity(link) return link:match("|H(item:%d+)|h") end
    sales.environment.Flux.AcquisitionCosts = {
        GetCurrentOwner = function() return "player" end,
        GetIdentity = rawIdentity,
        RecordDisposition = function(receipt) writes[#writes + 1] = receipt end,
    }
    local sold = row(110, "Sold Craft", 2, 150)
    local listed = row(111, "Active Craft", 1, 150)
    listed.status = 0
    local unknown = row(112, "Unknown Craft", 1, 150)
    unknown.itemLink = nil
    sales.owned = {sold, listed, unknown}
    sales:notice(sold.name, 110)
    sales:notice(listed.name, 111)
    sales:notice(unknown.name, 112)
    sales:advance(65)
    assert(#writes == 1 and writes[1].identity == "item:110" and writes[1].quantity == 2
        and writes[1].confirmed and writes[1].id == "auction-sale:player:110")
    sales:emit("OWNED_AUCTIONS_UPDATED")
    sales:advance(65)
    assert(#writes == 1, "an owned-result refresh must not duplicate the sale")
end

local function assertSale(message, name, quantity, total, estimated, unit)
    assert(message, "missing sale summary for " .. name)
    local text = message[1]
    local totalText = "amount(" .. total .. ")"
    assert(text:find(name, 1, true), text)
    assert(text:find(totalText, 1, true), text)
    assert(text:find("×" .. quantity, 1, true) or text:find(quantity .. "×", 1, true), text)
    if unit then assert(text:find("amount(" .. unit .. ")", 1, true), text) end
    assert(not text:find("A buyer has been found", 1, true), text)
    assert((text:find("~" .. totalText, 1, true) ~= nil) == (estimated == true), text)
    assert(message[2] == 1 and message[3] == 1 and message[4] == 0 and message[5] == 7,
        "sale summary did not preserve system chat styling")
end

for _, client in ipairs({"retail", "forever"}) do
    local sales = fixture(client, false)
    local bidSale = row(41, "Red Mageweave Bag", 1, 12999)
    bidSale.buyoutAmount = 20000
    local buyoutSale = row(42, "Red Mageweave Bag", 5, 43002)
    buyoutSale.bidAmount = nil
    sales.owned = {bidSale, buyoutSale}
    sales:notice("Red Mageweave Bag", 41, false)
    sales:advance(20)
    assert(#sales.messages == 0, "individual sale lines remained visible during the batch")
    sales:notice("Red Mageweave Bag", 42, true)

    local unrelated = "Auction created."
    local secret = saleTemplate:format("Protected Chat Text")
    local playerMessage = saleTemplate:format("Player Chat Text")
    sales.secrets[secret] = true
    sales:chat(unrelated)
    sales:chat(secret)
    sales:chat(playerMessage, 16)
    local active = row(43, "Runecloth", 200, 88888)
    active.status = 0
    sales.owned[3] = active
    sales:notice("Runecloth", 43, true)
    sales:flush()
    assert(#sales.messages == 3 and sales.messages[1][1] == unrelated and sales.messages[2][1] == secret
        and sales.messages[3][1] == playerMessage, "batching affected unrelated or restricted chat")
    assert(sales.messages[1][7] == "metadata" and sales.messages[3][5] == 16)

    -- Only 12 of the 200 units sold. The owned list may arrive after the chat event.
    sales.owned[3] = row(43, "Runecloth", 12, 5330)
    sales:emit("OWNED_AUCTIONS_UPDATED")
    sales:emit("OWNED_AUCTIONS_UPDATED")
    sales:flush()
    sales:advance(39)
    assert(#sales.messages == 3, "sale summaries appeared before 60 seconds")
    sales:advance(1)
    assert(#sales.messages == 5, "each distinct item should produce one sale summary")
    assertSale(sales.messages[4], "Red Mageweave Bag", 6, 53202, true, 8867)
    assert(sales.messages[4][1]:find("avg/ea", 1, true), "the weighted average is not labeled")
    assertSale(sales.messages[5], "Runecloth", 12, 5064, true, 422)

    sales:notice("Runecloth", 43, true)
    sales.owned[4] = row(44, "Red Mageweave Bag", 1, 12000)
    sales:notice("Red Mageweave Bag", 44, true)
    sales:advance(59)
    assert(#sales.messages == 5, "the next sale did not start its own 60-second window")
    sales:advance(1)
    assert(#sales.messages == 7, "the next sale summary window added the wrong number of lines")
    assert(sales.messages[6][1]:find("payout pending", 1, true), "a second notice reused a settled sale's amount")
    assertSale(sales.messages[7], "Red Mageweave Bag", 1, 11400, true)
end

for _, client in ipairs({"classic", "anniversary", "era"}) do
    local sales = fixture(client, true)
    sales.owned = {row(50, "Linen Cloth", 20, 25000)}
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:notice("Linen Cloth", nil, true)
    sales:flush()
    assert(#sales.messages == 0, "a legacy sale bypassed batching")

    sales.inbox = {{name = "Linen Cloth", quantity = 20, total = 25000, daysLeft = 29.5}}
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    sales:notice("Wool Cloth", nil, false)
    local payoutMinute = (math.floor(sales.now / 60) + 60) % 1440
    sales.inbox[2] = {kind = "seller_temp_invoice", name = "Wool Cloth", quantity = 16,
        total = 14000, deposit = 500, cut = 680, eta = payoutMinute}
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()

    sales:emit("AUCTION_HOUSE_SHOW")
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:flush()
    sales:notice("Silk Cloth", nil, true)
    sales.owned[2] = row(51, "Silk Cloth", 10, 15000)
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:advance(60)
    assert(#sales.messages == 3, "each legacy sale item should have one summary")
    local fallback = sales.messages[1][1]
    assert(fallback:find("Linen Cloth", 1, true) and fallback:find("payout pending", 1, true),
        "accepted an old same-name invoice or stale listing")
    assertSale(sales.messages[2], "Wool Cloth", 16, 13820, false, 864)
    assert(sales.messages[2][1]:find("~amount(864) avg/ea", 1, true),
        "an exact payout with a fractional unit price should mark only the average as rounded")
    assertSale(sales.messages[3], "Silk Cloth", 10, 14250, true, 1425)
end

do
    local sales = fixture("forever", true)
    local auction = row(55, "Free Action Potion", 5, 12000)
    auction.status = 0
    sales.owned = {auction}
    sales:emit("AUCTION_HOUSE_SHOW")
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:flush()

    auction.status = 1
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:flush()
    sales:advance(1)
    sales:notice("Free Action Potion", nil, true)
    sales:advance(60)
    assertSale(sales.messages[1], "Free Action Potion", 5, 11400, true, 2280)
    assert(sales.messages[1][1]:find("amount(11400) incoming", 1, true), sales.messages[1][1])

    sales:notice("Free Action Potion", nil, true)
    sales:advance(60)
    assert(sales.messages[2][1]:find("payout pending", 1, true), "a later sale reused a claimed owned row")
end

do
    local sales = fixture("forever", true)
    sales:emit("AUCTION_HOUSE_SHOW")
    for id = 1, 250 do
        local listing = row(id, "Material " .. id, 1, 200)
        listing.status = 0
        sales.owned[id] = listing
    end
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    assert(sales.ownedReads == 250 and #sales:savedListings() == 250,
        "legacy owned rows feed the active cache and sale observer in one pass")
    local saved = sales:savedListings()
    sales.owned[250], sales.ownedTotal = nil, 250
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    assert(sales.ownedReads == 499 and sales:savedListings() == saved,
        "legacy partial results still observe visible rows and retain the complete cache")
end

do
    local sales = fixture("forever", false)
    sales:notice("Runecloth", nil, true)
    sales:advance(75 * 60)
    sales.inbox = {{name = "Runecloth", quantity = 12, total = 24750, deposit = 290, cut = 1250,
        attachedMoney = 23780, daysLeft = 30 - 15 * 60 / 86400}}
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(#sales.messages == 1, "delivered sale proceeds should update the original line")
    assertSale(sales.messages[1], "Runecloth", 12, 23780)
end

do
    local sales = fixture("forever", false)
    local id = 101
    local payoutMinute = (math.floor(sales.now / 60) + 60) % 1440
    sales.inbox = {{kind = "seller_temp_invoice", name = "Dream Dust", quantity = 1, total = 24000,
        deposit = 280, cut = 1200, eta = payoutMinute}}
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    sales:advance(1)
    sales:notice("Dream Dust", id, true)
    sales:advance(60)
    assertSale(sales.messages[1], "Dream Dust", 1, 23080)
    for _ = 1, 2 do sales:emit("MAIL_INBOX_UPDATE"); sales:flush() end
    local quotes = sales.payouts.AUCTION_EXPECTED_PAYOUT
    assert(#quotes == 1 and quotes[1].auctionID == id and quotes[1].payoutCopper == 23080,
        "a temporary invoice must emit one auction-linked exact quote")
    assert(not sales.payouts.AUCTION_CONFIRMED_PAYOUT, "a temporary invoice must leave the sale unsettled")
    assertSale(sales.messages[1], "Dream Dust", 1, 23080)
    assert(sales.messages[1][1]:find("amount(23080) incoming", 1, true), sales.messages[1][1])

    sales:advance(59 * 60)
    sales.inbox[1] = {name = "Dream Dust", quantity = 1, total = 24000,
        deposit = 260, cut = 1210, attachedMoney = 23050}
    for _ = 1, 2 do sales:emit("MAIL_INBOX_UPDATE"); sales:flush() end
    local payouts = sales.payouts.AUCTION_CONFIRMED_PAYOUT
    assert(payouts and #payouts == 1 and payouts[1].auctionID == id and payouts[1].payoutCopper == 23050
        and payouts[1].deposit == 260 and payouts[1].cut == 1210,
        "a unique paid invoice must reconcile after the temporary quote and ignore repeated refreshes")
    assertSale(sales.messages[1], "Dream Dust", 1, 23050)
    assert(not sales.messages[1][1]:find("incoming", 1, true), sales.messages[1][1])
end

do
    local sales = fixture("forever", false)
    sales.now = 23 * 3600 + 42 * 60 + 28
    local payoutMinute = (math.floor(sales.now / 60) + 60) % 1440
    sales:notice("Mageweave Cloth", nil, true)
    sales:notice("Runecloth", nil, true)
    sales:advance(3 * 60)
    assert(not sales.messages[1][1]:find("amount(", 1, true))

    sales.inbox = {
        {kind = "seller_temp_invoice", name = "Mageweave Cloth", quantity = 7, total = 40000,
            deposit = 270, cut = 1950, eta = payoutMinute},
        {kind = "seller_temp_invoice", name = "Mageweave Cloth", quantity = 9, total = 35000,
            deposit = 130, cut = 1750, eta = (payoutMinute - 22) % 1440},
        {kind = "seller_temp_invoice", name = "Runecloth", quantity = 12, total = 24750,
            deposit = 290, cut = 1250, eta = (payoutMinute - 15) % 1440},
    }
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(#sales.messages == 2, "the first mailbox visit should update the existing sale line")
    assertSale(sales.messages[1], "Mageweave Cloth", 7, 38320)
    assert(not sales.messages[2][1]:find("amount(", 1, true), "matched an invoice from a different sale time")
end

do
    local sales = fixture("forever", false)
    local single = row(61, "Red Mageweave Bag", 1, 11000)
    single.status, single.bidAmount = 0, nil
    local stack = row(62, "Silk Cloth", 20, 1100)
    stack.status, stack.bidAmount, stack.commodity = 0, nil, true
    sales.owned = {single, stack}
    sales:emit("AUCTION_HOUSE_SHOW")
    sales:emit("OWNED_AUCTIONS_UPDATED")
    sales:flush()
    sales:emit("AUCTION_HOUSE_CLOSED")
    sales = fixture("forever", false, sales:savedListings())

    local payoutMinute = (math.floor(sales.now / 60) + 60) % 1440
    sales:notice("Red Mageweave Bag", nil, true)
    sales:notice("Silk Cloth", nil, true)
    sales:advance(60)
    assertSale(sales.messages[1], "Red Mageweave Bag", 1, 10450, true)
    local partial = sales.messages[2][1]
    assert(partial:find("Silk Cloth", 1, true) and partial:find("amount(20900)", 1, true), partial)
    assert(partial:find("≤", 1, true) or partial:find("up to", 1, true), partial)
    assert(not partial:find("×", 1, true), "a cached listing amount must not become a sold quantity")

    sales:advance(3 * 60)
    sales.inbox = {{kind = "seller_temp_invoice", name = "Red Mageweave Bag", quantity = 1,
        total = 11000, deposit = 125, cut = 530, eta = payoutMinute}}
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(#sales.messages == 2, "an invoice should replace the listing estimate in place")
    assertSale(sales.messages[1], "Red Mageweave Bag", 1, 10595)
end

do
    local sales = fixture("forever", false)
    local first = row(71, "Woolen Bag", 1, 3600)
    local second = row(72, "Woolen Bag", 1, 3600)
    first.status, first.bidAmount = 0, nil
    second.status, second.bidAmount = 0, nil
    sales.owned = {first, second}
    sales:emit("AUCTION_HOUSE_SHOW")
    sales:emit("OWNED_AUCTIONS_UPDATED")
    sales:flush()
    sales:emit("AUCTION_HOUSE_CLOSED")
    sales.owned = {}

    for _ = 1, 2 do sales:notice("Woolen Bag", nil, true) end
    sales:advance(60)
    assert(#sales.messages == 1, "equal-price sales without IDs did not combine")
    assertSale(sales.messages[1], "Woolen Bag", 2, 6840, true, 3420)

    sales:notice("Woolen Bag", nil, true)
    sales:advance(60)
    assert(#sales.messages == 2 and not sales.messages[2][1]:find("amount(", 1, true),
        "reused an exhausted listing estimate")
end

do
    local sales = fixture("forever", false)
    sales.owned = {row(80, "Iron Bar", 2, 7020)}
    sales:notice("Iron Bar", 80, true)
    sales:notice("Iron Bar", 81, false)
    sales:advance(60)
    assert(#sales.messages == 1, "partially known sales should still combine")
    local summary = sales.messages[1][1]
    assert(summary:find("Iron Bar", 1, true) and summary:find("amount(6669) so far", 1, true), summary)
end

do
    local sales = fixture("forever", false)
    sales.owned = {row(91, "Copper Ore", 5, 9000), row(92, "Copper Ore", 3, 6000)}
    sales:notice("Copper Ore", 91, true)
    sales:flush()

    -- The next sale can arrive in the frame that runs the overdue timer.
    sales.now = sales.now + 61
    sales:notice("Copper Ore", 92, true)
    sales:flush()
    assert(#sales.messages == 1, "an overdue timer swallowed the next window")
    assertSale(sales.messages[1], "Copper Ore", 5, 8550, true, 1710)
    sales:advance(60)
    assert(#sales.messages == 2, "the post-deadline sale did not get its own summary")
    assertSale(sales.messages[2], "Copper Ore", 3, 5700, true, 1900)
end

do
    local sales = fixture("forever", false)
    local oldLine = saleTemplate:format("Thorium Ore")
    sales.messages[1] = packValues(oldLine, 1, 1, 0, 7)
    local payoutMinute = (math.floor(sales.now / 60) + 60) % 1440
    sales:notice("Thorium Ore", nil, true)
    sales:notice("Thorium Ore", nil, false)
    sales:advance(60)
    assert(#sales.messages == 2 and sales.messages[1][1] == oldLine,
        "suppressing the new stock messages modified an identical older line")

    sales.inbox = {{kind = "seller_temp_invoice", name = "Thorium Ore", quantity = 2, total = 4000,
        cut = 200, eta = payoutMinute}}
    sales:emit("MAIL_SHOW")
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(sales.messages[2][1]:find("payout pending", 1, true), "one invoice was assigned to two possible sales")
    sales.inbox[2] = {kind = "seller_temp_invoice", name = "Thorium Ore", quantity = 4, total = 10000,
        cut = 500, eta = payoutMinute}
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(#sales.messages == 2, "a complete set of invoices should update the existing summary")
    assertSale(sales.messages[2], "Thorium Ore", 6, 13300, false, nil)
    assert(sales.messages[2][1]:find("~amount(2217) avg/ea", 1, true), sales.messages[2][1])
    assert(sales.messages[2][1]:find("amount(13300) incoming", 1, true), sales.messages[2][1])

    sales:advance(59 * 60)
    sales.inbox[2] = {name = "Thorium Ore", quantity = 4, total = 10000, cut = 500, deposit = 60}
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(sales.messages[2][1]:find("amount(13300) incoming", 1, true),
        "a mixed invoice set should not finalize an ambiguous group")

    sales.inbox = {
        sales.inbox[2],
        {name = "Thorium Ore", quantity = 2, total = 4000, cut = 200, deposit = 30},
    }
    sales:emit("MAIL_INBOX_UPDATE")
    sales:flush()
    assert(#sales.messages == 2, "delivered group payouts should update the original line")
    assertSale(sales.messages[2], "Thorium Ore", 6, 13390)
    assert(not sales.messages[2][1]:find("incoming", 1, true), sales.messages[2][1])
end

do
    local legacy = fixture("forever", true, {{auctionID = 33, itemID = 1002, quantity = 1, expires = 30000}})
    local api = legacy.auctionSales
    assert(api.SupportsLegacyInvoiceReview() and not api.GetOwnedLot(33), "legacy must not reuse a modern cached auction ID")
    local invoice = {name = "Strange Dust", total = 500, quantity = 2, deposit = 10, cut = 25, daysLeft = 29.5}
    legacy.inbox[1] = invoice
    legacy:openLetter(1)
    assert(not api.GetOpenLegacyInvoice(), "the selected native letter must be in an open mailbox")
    legacy:emit("MAIL_SHOW")
    local review = assert(api.GetOpenLegacyInvoice())
    assert(review.name == "Strange Dust" and review.quantity == 2 and review.payoutCopper == 485
        and review.deposit == 10 and review.cut == 25)
    assert(api.RecheckLegacyInvoice(review))
    legacy:openLetter(nil)
    assert(not api.RecheckLegacyInvoice(review), "closing the invoice must invalidate its review")
    legacy:openLetter(1)
    legacy:emit("MAIL_INBOX_UPDATE")
    assert(not api.RecheckLegacyInvoice(review), "an inbox update invalidates the volatile letter selection")
    invoice.kind = "seller_temp_invoice"
    assert(not api.GetOpenLegacyInvoice(), "future payment is not a final receipt")
    invoice.kind, invoice.attachedMoney = "seller", 480
    assert(not api.GetOpenLegacyInvoice(), "inconsistent attached amount is not a verified receipt")
    invoice.attachedMoney, invoice.quantity = nil, nil
    assert(not api.GetOpenLegacyInvoice(), "unknown native quantity stays unknown")
    invoice.quantity = 2
    local indistinguishable = {}
    for key, value in pairs(invoice) do indistinguishable[key] = value end
    legacy.inbox[2] = indistinguishable
    assert(not api.GetOpenLegacyInvoice(), "same-timestamp indistinguishable receipts stay unresolved")
    indistinguishable.daysLeft = 29.49
    assert(api.GetOpenLegacyInvoice(), "different receipt windows are independently reviewable")
    legacy:openLetter(2)
    assert(not api.RecheckLegacyInvoice(review), "another selection cannot consume the previous review")

    local modern = fixture("retail", false, {{auctionID = 33, itemID = 1002, quantity = 1, expires = 30000}})
    modern.inbox[1] = invoice
    modern:openLetter(1)
    modern:emit("MAIL_SHOW")
    assert(not modern.auctionSales.SupportsLegacyInvoiceReview() and not modern.auctionSales.GetOpenLegacyInvoice())
    local lot = assert(modern.auctionSales.GetOwnedLot(33))
    assert(lot.auctionID == 33 and lot.itemID == 1002 and lot.quantity == 1)

    local mailOnly = fixture("era", true, nil, true)
    mailOnly.inbox[1] = invoice
    mailOnly:openLetter(1)
    mailOnly:emit("MAIL_SHOW")
    assert(mailOnly.auctionSales.GetOpenLegacyInvoice(), "legacy invoice review is independent of chat capabilities")
end

do
    local sales = fixture("era", true)
    local keys = 0
    sales.environment.table = setmetatable({concat = function(values, separator, ...)
        if separator == "\031" then keys = keys + 1 end
        return table.concat(values, separator, ...)
    end}, {__index = table})
    sales.owned = {row(71, "Unchanged Linen", 1, 20000), row(72, "Unchanged Linen", 1, 20000)}
    sales:emit("AUCTION_HOUSE_SHOW")
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    assert(keys == 0 and sales.ownedReads == 4,
        "seller multiplicities no longer allocate a temporary key table for each row")
    sales:notice("Unchanged Linen", nil, true)
    local historical = sales.owned
    sales.owned, sales.ownedTotal = {}, #historical
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales.owned = historical
    sales:emit("AUCTION_OWNED_LIST_UPDATE")
    sales:advance(60)
    assert(#sales.messages == 1 and sales.messages[1][1]:find("payout pending", 1, true),
        "reappearing historical multiplicities cannot complete a new pending sale")
end

print("auction sale chat fixtures passed")
