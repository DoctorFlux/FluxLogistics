local setup = dofile("Tests/ui_fixture.lua")

local function fixture(target, ownerName, professionName)
    local ns, flush, stock, events = setup(target)
    local market = ns.MarketAdapter
    assert(loadfile("FluxCraft/AdaptersAuctionator.lua"))("FluxLogistics", ns)
    ns.MarketAdapter = market
    local ctx = {ns = ns, ui = ns.UI, flush = flush, stock = stock, events = events, mail = {}, prices = {},
        requests = {}, purchases = {}, searches = {}, mailKnown = true}
    stock[300] = 0
    GetMoney = function() return 100000 end
    ns.MarketAdapter.QuoteItems = function(items)
        local quotes = {}
        for _, itemID in ipairs(items) do
            quotes[itemID] = {itemID = itemID, unitPrice = ctx.prices[itemID] or 10, source = "fixture"}
        end
        return quotes
    end
    Flux = {
        Inventory = {
            GetSnapshotGeneration = function() return 1 end,
            Mail = {
                GetCount = function(itemID) return ctx.mail[itemID] or 0 end,
                HasObservedInbox = function() return ctx.mailKnown end,
            },
        },
        RestockPolicy = {
            version = 1,
            IsWorkflowBusy = function() return ctx.busy end,
            GetVendorPriceEstimate = function(itemID)
                if itemID == 159 then
                    return {kind = "vendor", itemID = itemID, unit = "item", bundleSize = 5,
                        bundlePrice = 25, unitPrice = 5, source = "vendor", estimate = true, provenance = "fixture"}
                end
                if itemID == 500 then
                    return {kind = "vendor", itemID = itemID, unit = "item", bundleSize = 1,
                        bundlePrice = 2, unitPrice = 2, source = "vendor", estimate = true, provenance = "fixture"}
                end
                if itemID == 2321 or itemID == 2605 then
                    local price = ctx.vendorPrice or 90
                    return {kind = "vendor", itemID = itemID, unit = "item", bundleSize = 1,
                        bundlePrice = price, unitPrice = price, source = "vendor", estimate = true, provenance = "merchant"}
                end
            end,
        },
    }
    Auctionator = {API = {v1 = {
        MultiSearchAdvanced = function(caller, terms)
            assert(caller == "FluxLogistics")
            ctx.searches[#ctx.searches + 1] = terms
        end,
    }}}

    local function same(quote, request, quantity)
        local previous = quote and quote.request
        return previous and previous.jobId == request.jobId and previous.id == request.id
            and previous.itemID == request.itemID and previous.planRevision == request.planRevision
            and previous.groupRevision == request.groupRevision
            and previous.maxUnitPrice == request.maxUnitPrice and previous.maxTotalPrice == request.maxTotalPrice
            and previous.minQuantity == request.minQuantity
            and quote.quantity == quantity
    end
    local function prepare(request, quantity, authorize, observe, explicit)
        assert(authorize(request, quantity), "a quote must use the still-authorized outstanding quantity")
        if same(ctx.quote, request, quantity) then return true, ctx.quote.phase end
        if ctx.restockActive and not explicit then return false, "otherSearch" end
        local quote = {request = request, quantity = quantity, phase = "searching", observe = observe,
            explicit = explicit, authorize = authorize}
        ctx.quote = quote
        ctx.requests[#ctx.requests + 1] = quote
        return true, "searching"
    end
    FluxAuctionRestock = {
        GetPolicyCoverage = function(_, _, itemID) return ctx.mail[itemID] or 0 end,
        PrepareLogistics = prepare,
        GetLogisticsState = function(request, quantity)
            if same(ctx.quote, request, quantity) then
                local units = ctx.liveOffer and ctx.liveOffer.quantity or request.stackSize or (target == "classic" and 1 or quantity)
                local total = ctx.liveOffer and ctx.liveOffer.totalCopper or request.stackMaxTotalPrice or units
                return ctx.quote.phase, nil,
                    ctx.quote.phase == "ready" and {quantity = units, totalCopper = total} or nil
            end
            if same(ctx.lastQuote, request, quantity) then return nil, ctx.lastQuote.reason end
        end,
        ExecuteLogistics = function(request, quantity, authorize, observe)
            if not same(ctx.quote, request, quantity) or ctx.quote.phase ~= "ready" then
                return prepare(request, quantity, authorize, observe)
            end
            local units = ctx.liveOffer and ctx.liveOffer.quantity or request.stackSize or (target == "classic" and 1 or quantity)
            local total = ctx.liveOffer and ctx.liveOffer.totalCopper or request.stackMaxTotalPrice or units
            assert(not authorize(request, quantity + 1, units), "an owner cannot buy more than the exact accepted amount")
            assert(not authorize(request, units, request.maxUnitPrice * units + 1), "unit price cap must still apply at purchase")
            local listing = ctx.liveListing
            if request.exactItemLink then
                assert(listing and not authorize(request, units, total), "a listing buy requires live identity")
                assert(not authorize(request, units, total, {
                    itemLink = listing.itemLink, auctionID = listing.auctionID, seller = "Different Seller",
                }))
                assert(not authorize(request, units, total - 1, listing), "changed price requires a fresh review")
            end
            assert(authorize(request, units, total, listing))
            local receipt = {jobId = request.jobId, id = request.id, planRevision = request.planRevision,
                groupRevision = request.groupRevision,
                itemID = request.itemID, quantity = units, totalCopper = total, attemptID = #ctx.purchases + 1}
            ctx.purchases[#ctx.purchases + 1] = receipt
            ctx.quote = nil
            observe("submitted", receipt)
            if ctx.deferConfirmation then
                ctx.confirmPurchase = function() observe("confirmed", receipt) end
            else
                observe("confirmed", receipt)
            end
            return true, "buying"
        end,
    }

    function ctx:accept(itemID, quantity, selection)
        local args = {itemID = itemID, quantity = quantity, intent = "supply",
            choices = {[itemID] = {source = selection or "Buy"}}}
        local function preview() return ns.Logistics.Preview(args) end
        return assert(ns.Queue.Accept(preview(), preview))
    end

    function ctx:open(keepProfession)
        if not keepProfession then _G[professionName]:Hide() end
        self.house = CreateFrame("Frame", nil, UIParent)
        _G[ownerName] = self.house
        events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
        flush()
        return self.ui.auctionShopping
    end

    function ctx:settleQuote(phase, reason)
        local quote = assert(self.quote)
        local request = quote.request
        if reason then
            quote.reason, self.lastQuote, self.quote = reason, quote, nil
        else
            quote.phase = phase
        end
        quote.observe("state", {jobId = request.jobId, id = request.id, itemID = request.itemID,
            planRevision = request.planRevision, groupRevision = request.groupRevision, phase = phase, reason = reason})
        flush()
    end

    function ctx:inventoryChanged()
        ns:Emit("INVENTORY_CHANGED")
        flush()
    end

    function ctx:close()
        self.house:Hide()
        events.AUCTION_HOUSE_CLOSED:Fire("OnEvent", "AUCTION_HOUSE_CLOSED")
        flush()
        Flux, FluxAuctionRestock, GetMoney, Auctionator, _G[ownerName] = nil, nil, nil, nil, nil
    end
    return ctx
end

local function findItem(pane, itemID)
    for _, item in ipairs(pane.entries or {}) do if item.itemID == itemID then return item end end
end

local function visibleRow(pane, itemID)
    for _, row in ipairs(pane.rows) do
        if row:IsVisible() and row.entry and row.entry.itemID == itemID then return row end
    end
end

local function rowAction(pane, itemID)
    return assert(visibleRow(pane, itemID or pane.itemID)).action
end

local function selectItem(ctx, pane, itemID)
    for _ = 1, #pane.entries do
        local row = visibleRow(pane, itemID)
        if row then row:Fire("OnClick"); ctx.flush(); return end
        assert(pane.next:IsVisible() and pane.next.enabled, "remaining items must be reachable by paging")
        pane.next:Fire("OnClick")
        ctx.flush()
    end
    error("could not select shopping item " .. itemID)
end

local function openDraftShopping(ctx)
    local ui = ctx.ui
    ui.graphShoppingButton:Fire("OnClick", "RightButton")
    assert(not ui.menu:IsShown(), "draft Shopping opens directly")
    return assert(ui.auctionShopping)
end

local function startQuote(ctx, pane, jobID, quantity)
    if not ctx.quote then rowAction(pane):Fire("OnClick"); ctx.flush() end
    local quote = assert(ctx.quote, "the purchase control must prepare an exact offer")
    assert(quote.request.jobId == jobID and quote.quantity == quantity)
    return quote
end

local function buy(ctx, pane, jobID, quoteQuantity, purchasedQuantity)
    startQuote(ctx, pane, jobID, quoteQuantity)
    local before = #ctx.purchases
    ctx:settleQuote("ready")
    assert(rowAction(pane).enabled and rowAction(pane):GetText() == ctx.ns.L.shoppingBuyQuantity:format(purchasedQuantity),
        "the ready offer must be actionable on its material row")
    rowAction(pane):Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == before + 1 and ctx.purchases[#ctx.purchases].jobId == jobID
        and ctx.purchases[#ctx.purchases].quantity == purchasedQuantity,
        "each native Buy press may make exactly one authorized purchase")
end


local function runStockpilePriceRefresh(target, auctionName, profession, commodity)
    local ctx = fixture(target, auctionName, profession)
    local logistics = ctx.ns.Logistics
    ctx:open(false)
    local browse
    if commodity then
        local house = ctx.house
        browse = CreateFrame("Frame", nil, house)
        browse.ItemList = CreateFrame("Frame", nil, browse)
        browse.ItemList:SetHeight(340)
        house.BrowseResultsFrame = browse
        ctx.events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
        ctx.flush()
    end
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", ctx.ns)
    local stockpile = ctx.ns.Stockpile
    local itemID, link, policyKey = 610, commodity and "item:610" or "item:610:2", "stockpile/610/1"
    local quantity, oldUnit, newUnit = commodity and 2 or 5, commodity and 449 or 600, commodity and 475 or 800
    Flux.AccountInventory = {Snapshot = function() return {items = {}, characters = {}} end}
    Flux.AcquisitionCosts = {GetIdentity = function(itemLink) return itemLink end, GetSummary = function() end}
    ctx.ns.Clients.GetCraftBagCapacity = function() return quantity end
    ctx.ns.InventoryAdapter.CraftVariantKey = function(id, itemLink)
        assert(id == itemID and itemLink == link)
        return link
    end
    ctx.ns.InventoryAdapter.CountVariant = function(id, key)
        assert(id == itemID and key == link)
        return 0
    end
    ctx.ns.Network = ctx.ns.Network or {}
    ctx.ns.Network.CanAuctionItem = function(id, itemLink)
        return id == itemID and (itemLink == nil or itemLink == link)
    end
    assert(stockpile.SetPolicy(itemID, {target = 10, hardCap = commodity and 1000 or 600, link = link}))
    local oldListing = not commodity and {itemLink = link, seller = "Seller-One", quantity = quantity, total = oldUnit * quantity}
    local freshListing = not commodity and {itemLink = link, seller = "Seller-Two", quantity = quantity, total = newUnit * quantity}
    local function book(unit, listing)
        local offer = commodity and {quantity = 12001, unitPrice = unit} or listing
        return {[itemID] = {itemID = itemID, complete = true, commodity = commodity == true, offers = {offer}}}
    end
    local old, respond, scans = nil, nil, 0
    FluxAuctionRestock.ScanLogisticsEquipmentBooks = function(items, callback, replaces)
        assert(#items == 1 and items[1] == itemID)
        scans = scans + 1
        if not old then
            assert(replaces == nil)
            callback(book(oldUnit, oldListing))
        else
            assert(replaces and replaces.jobId == old.id and replaces.stockpilePolicy == policyKey)
            respond = callback
        end
        return true
    end
    assert(logistics.ScanFinishedPurchasePrice(itemID, link, function(found) assert(found) end, true))
    old = assert(logistics.QueueFinishedPurchase(itemID, quantity, link, oldUnit * quantity, policyKey, oldListing or nil))
    local selected = {jobId = old.id, id = 1, itemID = itemID, planRevision = old.planRevision}
    assert(ctx.ui.OpenAuctionShopping(ctx.house, selected, "stockpile"))
    local pane = ctx.ui.auctionShopping
    local row = assert(visibleRow(pane, itemID))
    local labels, format = ctx.ns.L, ctx.ns.Pricing.FormatCopper
    local function limitText(copper) return labels.shoppingBudget:format(format(copper)) end
    local action = row.action
    assert(row.limit:GetText() == limitText((commodity and 1000 or 600) * quantity))
    assert(action:GetText() == labels.shoppingFindOffer and #ctx.requests == 0 and not pane.reviewAll:IsVisible(),
        "selecting a Stockpile row after reload waits for an item-specific Find offer")
    assert(logistics.SelectStockpileCheckout(old), "the editor may explicitly prepare its original approved quote")
    ctx.liveListing = oldListing or nil
    ctx.liveOffer = {quantity = quantity, totalCopper = oldUnit * quantity}
    ctx:settleQuote("ready")
    assert(action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(quantity))
    if commodity then
        ctx:settleQuote(nil, "noOffer")
        assert(action.enabled and action:GetText() == ctx.ns.L.shoppingFindOffer and #ctx.requests == 1,
            "a stale commodity offer with the same cap revision can be refreshed explicitly")
    else
        local currentNeed = logistics.GetAuctionNeed
        logistics.GetAuctionNeed = function(entry, ...)
            local need = currentNeed(entry, ...)
            if need and entry.job == old then need.stockpileCheckoutBlocked = true end
            return need
        end
        ctx.ns:Emit("STOCKPILE_CHANGED", itemID)
        assert(not action.enabled and action:GetText() == ctx.ns.L.shoppingFindOffer
            and pane.status:GetText() == ctx.ns.L.auctionFeedback.invalid,
            "an unavailable Stockpile cap disables a previously prepared offer")
        action:Fire("OnClick")
        assert(scans == 1 and #ctx.purchases == 0)
        logistics.GetAuctionNeed = currentNeed
        ctx.ns:Emit("STOCKPILE_CHANGED", itemID)
        assert(action.enabled and action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(quantity))
        action:Fire("OnMouseDown", "LeftButton")
        local originalBudget = old.requirements[1].maxTotalPrice
        local observedPrice = logistics.GetObservedAuctionPrice
        logistics.GetObservedAuctionPrice = function() end
        assert(stockpile.SetPriceCap(stockpile.GetPolicy(itemID), 1000))
        assert(action:GetText() == labels.shoppingFindOffer and #ctx.requests == 1 and #ctx.purchases == 0
            and row.limit:GetText() == limitText(1000 * quantity)
            and pane.budgetText:GetText() == labels.shoppingBudgetLabel:format(limitText(1000 * quantity))
            and old.requirements[1].maxTotalPrice == originalBudget and not old.acquisition,
            "a live policy edit changes the visible cap and invalidates the quote without rewriting its approval")
        logistics.GetObservedAuctionPrice = observedPrice
        action:Fire("OnClick")
        assert(scans == 1 and #ctx.purchases == 0, "a held Buy click cannot act after the saved price changes")
    end

    local requestsBefore, scansBefore, originalRevision = #ctx.requests, scans, old.planRevision
    local freshScans = commodity and 0 or 1
    action:Fire("OnClick")
    ctx.flush()
    assert(scans == scansBefore + freshScans and action:GetText() == ctx.ns.L.pending and #ctx.purchases == 0)
    action:Fire("OnClick")
    assert(scans == scansBefore + freshScans and #ctx.purchases == 0, "a pending refresh cannot be started a second time")
    if not commodity then respond(book(newUnit, freshListing)); ctx.flush() end
    local replacement = pane.entry.job
    assert((commodity and replacement == old and replacement.planRevision ~= originalRevision
        or not commodity and replacement ~= old) and #ctx.requests == requestsBefore + 1 and #ctx.purchases == 0
        and ctx.quote.request.jobId == replacement.id
        and ctx.quote.request.maxUnitPrice == (commodity and 1000 or newUnit)
        and ctx.quote.request.maxTotalPrice == (commodity and quantity * 1000 or quantity * newUnit)
        and ctx.quote.request.exactSeller == (freshListing and freshListing.seller or nil)
        and replacement.goal.stockpileQuotePriceRevision == stockpile.GetPurchasePriceRevision(policyKey),
        "the native pane follows the new offer qualified against the current cap")
    ctx.liveListing = freshListing or nil
    ctx.liveOffer = {quantity = quantity, totalCopper = newUnit * quantity}
    if browse then
        assert(pane:GetParent() == UIParent and action:GetText() == ctx.ns.L.pending
            and pane.primary.action:GetText() == ctx.ns.L.pending)
        browse:Hide()
        ctx.flush()
        assert(pane:IsVisible())
        browse:Show()
        ctx.flush()
        assert(pane:IsVisible() and pane:GetParent() == UIParent and pane.entry.job == replacement
            and rowAction(pane, itemID):GetText() == ctx.ns.L.pending,
            "native tab changes retain the separate Stockpile checkout while its quote is pending")
    end
    ctx:settleQuote("ready")
    assert(rowAction(pane, itemID):GetText() == ctx.ns.L.shoppingBuyQuantity:format(quantity)
        and pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(quantity)
        and #ctx.purchases == 0, "the delayed ready event repaints both Buy controls without another click")
    if commodity then
        old = replacement
        ctx:settleQuote(nil, "noOffer")
        local beforeRetry = #ctx.requests
        pane.primary.action:Fire("OnClick")
        ctx.flush()
        assert(scans == scansBefore and #ctx.purchases == 0)
        assert(pane.entry.job == replacement and ctx.quote and ctx.quote.request.jobId == replacement.id
            and #ctx.requests == beforeRetry + 1,
            "the same qualified commodity job selects its refreshed native quote")
        ctx:settleQuote("ready")
        assert(action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(quantity) and #ctx.purchases == 0)
    end
    action:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 1 and ctx.purchases[1].jobId == replacement.id
        and ctx.purchases[1].totalCopper == newUnit * quantity,
        "a separate Buy click purchases the replacement offer displayed within the edited cap")
    ctx:close()
end

runStockpilePriceRefresh("forever", "AuctionHouseFrame", "ProfessionsFrame")
runStockpilePriceRefresh("classic", "AuctionFrame", "TradeSkillFrame")
runStockpilePriceRefresh("forever", "AuctionHouseFrame", "ProfessionsFrame", true)

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ns, ui = ctx.ns, ctx.ui
    local logistics = ns.Logistics
    ctx:open(false)
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", ns)
    local stockpile = ns.Stockpile
    local id, link, key = 610, "item:610", "stockpile/610/1"
    local carried, money = 0, 600
    GetMoney = function() return money end
    Flux.AccountInventory = {Snapshot = function()
        return {items = {{itemID = id, identity = link, source = "bags", quantity = carried}}, characters = {}}
    end, GetStorageDestination = function() end}
    Flux.AcquisitionCosts = {GetIdentity = function(itemLink) return itemLink end, GetSummary = function() end}
    ns.Clients.GetCraftBagCapacity = function() return 2 end
    ns.Network = {CanAuctionItem = function(itemID) return itemID == id end}
    local scans = 0
    FluxAuctionRestock.ScanLogisticsEquipmentBooks = function(items, callback)
        assert(#items == 1 and items[1] == id)
        scans = scans + 1
        callback({[id] = {itemID = id, complete = true, commodity = true, offers = {{quantity = 10, unitPrice = 50}}}})
        return true
    end
    assert(stockpile.SetPolicy(id, {target = 2, hardCap = 500, sessionCopper = 600, link = link}))
    assert(logistics.ScanFinishedPurchasePrice(id, link, function(found) assert(found) end, true))
    local job = assert(logistics.QueueFinishedPurchase(id, 2, link, 100, key))
    local requirement = job.requirements[1]
    requirement.remaining, requirement.auctionSpent, requirement.baseline, carried = 1, 50, 1, 1
    ctx.stock[id] = carried
    local confirmed = {kind = "auction", index = 1, status = "confirmed", quantity = 1}
    job.lastAcquisition = confirmed
    stockpile.RecordPurchase(job, 1, 50)

    assert(ui.OpenAuctionShopping(ctx.house, nil, "stockpile"))
    local pane = ui.auctionShopping
    local row = assert(visibleRow(pane, id))
    local plan = job.planRevision
    local initialTerms = requirement.maxTotalPrice
    assert(stockpile.SetPriceCap(stockpile.GetPolicy(id), 0))
    assert(stockpile.GetPolicy(id).hardCap == nil)
    assert(row.limit:GetText() == "No max price" and row.action.enabled and scans == 1
        and #ctx.purchases == 0 and #ctx.requests == 0
        and requirement.maxTotalPrice == initialTerms and job.planRevision == plan,
        "an unlimited edit immediately repaints the existing fill without authorizing or looking up any purchase")
    row.action:Fire("OnClick")
    assert(ctx.quote and ctx.quote.request.jobId == job.id and ctx.quote.quantity == 1
        and ctx.quote.request.maxTotalPrice == 550 and ctx.quote.request.maxUnitPrice == 550
        and requirement.auctionSpent == 50 and requirement.maxTotalPrice == 600
        and job.lastAcquisition == confirmed and #ctx.purchases == 0 and scans == 1,
        "Find quotes the existing unpaid quantity using the remaining configured spending budget and preserving paid receipts")
    ctx.liveOffer = {quantity = 1, totalCopper = 525}
    ctx:settleQuote("ready")
    assert(row.action:GetText() == ns.L.shoppingBuyQuantity:format(1))
    money = 524
    assert(not ctx.quote.authorize(ctx.quote.request, 1, 525),
        "spend is still limited by the actual wallet after finding the offer")
    money = 600
    row.action:Fire("OnMouseDown", "LeftButton")
    ctx.liveOffer.totalCopper = 526
    ctx:settleQuote("ready")
    row.action:Fire("OnClick")
    assert(#ctx.purchases == 0, "an unlimited policy still rejects a changed quote during the Buy gesture")
    ctx.liveOffer.totalCopper = 525
    ctx:settleQuote("ready")
    row.action:Fire("OnClick")
    assert(#ctx.purchases == 1 and ctx.purchases[1].totalCopper == 525 and requirement.auctionSpent == 575,
        "a new explicit Buy approves the exact live total even if it exceeds the removed unit cap")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ns, ui = ctx.ns, ctx.ui
    local logistics = ns.Logistics
    local fillPolicy, sharedLimit = "stockpile/610/1", 60
    local jobs = {ctx:accept(611, 3), ctx:accept(611, 4), ctx:accept(612, 1)}
    local entries, approved = {}, {50, 45, 70}
    for index, job in ipairs(jobs) do
        local entry = assert(ns.Queue.GetRequirements(job)[1])
        entry.procurementKey = tostring(job.id)
        entry.procurementRecipient = "Fixture crafter"
        entry.stockpileFillPolicy = fillPolicy
        entry.craftOrderID = 33
        entry.kind = "vendor"
        entries[index] = entry
    end
    local function need(entry)
        local childApproval
        for index, candidate in ipairs(entries) do
            if candidate == entry then childApproval = approved[index]; break end
        end
        local limit = math.min(sharedLimit, assert(childApproval))
        return {toBuy = entry.quantity, remaining = entry.quantity, mailUsable = true, vendorPreferred = true,
            vendorBundleSize = 1, vendorBundlePrice = 4, vendorExactQuantity = true, craftingOrder = true,
            maxUnitPrice = 4, maxTotalPrice = limit, stockpileSpendingLimit = limit,
            stockpileRemainingBudget = sharedLimit}
    end
    logistics.GetAuctionNeed = need
    logistics.GetAuctionShoppingEntries = function()
        local needs = {}
        for _, entry in ipairs(entries) do needs[entry] = need(entry) end
        return entries, needs
    end
    ctx:open(false)
    assert(ui.OpenAuctionShopping(ctx.house, nil, "stockpile"))
    local pane = ui.auctionShopping
    local function limit(copper) return ns.L.shoppingBudget:format(ns.Pricing.FormatCopper(copper)) end
    local merged, single = assert(visibleRow(pane, 611)), assert(visibleRow(pane, 612))
    assert(merged.entry.vendorMerged and merged.limit:GetText() == limit(60)
        and single.limit:GetText() == limit(60) and pane.budgetText:GetText() == "",
        "shared craft ceilings are limited once for merged merchant rows and not added again in the list budget")
    local scans, purchases = #ctx.requests, #ctx.purchases
    sharedLimit = 31
    ns:Emit("STOCKPILE_CHANGED", 610)
    assert(merged.limit:GetText() == limit(31) and single.limit:GetText() == limit(31)
        and #ctx.requests == scans and #ctx.purchases == purchases,
        "an output cap edit updates both ingredient rows without preparing a quote")
    local originalScope = ui.AuctionShoppingScope
    ui.AuctionShoppingScope = function(entry)
        if entry and entry.stockpileFillPolicy == fillPolicy then return "crafting" end
        return originalScope(entry)
    end
    assert(ui.OpenAuctionShopping(ctx.house, nil, "crafting"))
    sharedLimit = 80
    ns:Emit("STOCKPILE_CHANGED", 610)
    assert(visibleRow(pane, 611).limit:GetText() == limit(80)
        and visibleRow(pane, 612).limit:GetText() == limit(70)
        and #ctx.requests == scans and #ctx.purchases == purchases,
        "the regular Shopping List also refreshes matching output policy rows without increasing accepted child spend")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local logistics = ctx.ns.Logistics
    local direct, material = ctx:accept(610, 3), ctx:accept(611, 2)
    ctx.ns.Stockpile = {
        GetPurchasePolicyKey = function(job) return job == direct and "stockpile/610/1" or nil end,
        ValidatePurchase = function(key) assert(key == nil); return true end,
    }
    local getNeed = logistics.GetAuctionNeed
    logistics.GetAuctionNeed = function(entry, ...)
        local need = getNeed(entry, ...)
        if need and entry.job == direct then need.stockpileCanRefresh = true end
        return need
    end
    local getEntries = logistics.GetAuctionShoppingEntries
    logistics.GetAuctionShoppingEntries = function(...)
        local entries, needs = getEntries(...)
        for _, entry in ipairs(entries) do
            if entry.job == material then entry.stockpileFillPolicy = "stockpile/610/1" end
        end
        return entries, needs
    end
    ctx:open(false)
    assert(ctx.ui.OpenAuctionShopping(ctx.house, nil, "stockpile"))
    local pane = ctx.ui.auctionShopping
    assert(pane.entries[1].entry.job == direct and pane.reviewAll:IsVisible()
        and rowAction(pane, 610):GetText() == ctx.ns.L.shoppingFindOffer)
    pane.reviewAll:Fire("OnClick")
    ctx.flush()
    assert(ctx.quote and ctx.quote.request.jobId == material.id and #ctx.requests == 1 and #ctx.purchases == 0,
        "Review all prepares the other scoped material while the direct Stockpile row waits for its own Find")
    ctx:close()
end


do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local logistics = ctx.ns.Logistics
    local itemID, link, key = 610, "item:610", "stockpile/610/1"
    ctx:open(false)
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", ctx.ns)
    local stockpile = ctx.ns.Stockpile
    Flux.AccountInventory = {Snapshot = function() return {items = {}, characters = {}} end}
    Flux.AcquisitionCosts = {GetIdentity = function(itemLink) return itemLink end, GetSummary = function() end}
    ctx.ns.Clients.GetCraftBagCapacity = function() return 2 end
    ctx.ns.Network = ctx.ns.Network or {}
    ctx.ns.Network.CanAuctionItem = function(id, itemLink)
        return id == itemID and (itemLink == nil or itemLink == link)
    end
    local scans = 0
    FluxAuctionRestock.ScanLogisticsEquipmentBooks = function(ids, callback)
        assert(#ids == 1 and ids[1] == itemID)
        scans = scans + 1
        callback({[itemID] = {itemID = itemID, complete = true, commodity = true,
            offers = {{quantity = 12001, unitPrice = 444}}}})
        return true
    end
    assert(stockpile.SetPolicy(itemID, {target = 10, hardCap = 1000, link = link}))
    assert(logistics.ScanFinishedPurchasePrice(itemID, link, function(found) assert(found) end, true))
    local job = assert(logistics.QueueFinishedPurchase(itemID, 2, link, 888, key))
    local requirement = job.requirements[1]
    requirement.maxUnitPrice = 1000
    local selected = {jobId = job.id, id = 1, itemID = itemID, planRevision = job.planRevision}
    assert(ctx.ui.OpenAuctionShopping(ctx.house, selected, "stockpile"))
    local pane = ctx.ui.auctionShopping
    local action = rowAction(pane, itemID)
    assert(logistics.SelectStockpileCheckout(job))
    ctx.liveOffer = {quantity = 1, totalCopper = 487}
    ctx:settleQuote("ready")
    action:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 1 and requirement.auctionSpent == 487 and requirement.auctionAwaiting == 1)
    local priorRevision = job.planRevision
    assert(#ctx.requests == 1 and not ctx.quote and action:GetText() == ctx.ns.L.shoppingFindOffer,
        "an acknowledged partial purchase holds the remaining Stockpile units for explicit Find")

    local dialogs, showPopup, prompt = StaticPopupDialogs, StaticPopup_Show, nil
    StaticPopupDialogs = {}
    StaticPopup_Show = function(name, description, _, data)
        prompt = {dialog = assert(StaticPopupDialogs[name]), data = data, description = description}
    end
    local uncertain = {status = "uncertain", kind = "auction", index = 1, quantity = 1,
        authorized = {quantity = 1, totalCopper = 401}}
    job.acquisition = uncertain
    local fallbackJob = {goal = {finishedPurchase = key}, status = "paused", characterKey = job.characterKey}
    local catalogue = {job = fallbackJob, itemID = itemID, id = 1, quantity = 1, kind = "auction",
        requirement = {itemID = itemID, kind = "manual", quantity = 1, maxUnitPrice = 467}}
    logistics.GetAuctionShoppingEntries = function()
        return {catalogue}, {[catalogue] = {toBuy = 1, maxUnitPrice = 467, maxTotalPrice = 467}}
    end
    ctx.ns:Emit("QUEUE_CHANGED")
    ctx.flush()
    local selectedRow = assert(visibleRow(pane, itemID))
    assert(#pane.entries == 1 and pane.entry.job == job and action.enabled and action:GetText() == ctx.ns.L.uncertain
        and selectedRow.price:GetText() == ctx.ns.Pricing.FormatCopper(401)
        and pane.primary.action:GetText() == ctx.ns.L.uncertain and #ctx.requests == 1
        and not pane.search:IsEnabled() and not pane.reviewAll:IsVisible(),
        "independent recovery replaces the same item catalogue fallback when the queue projection omits its job")
    action:Fire("OnClick")
    assert(prompt and prompt.data.action == uncertain and prompt.description:find(ctx.ns.Pricing.FormatCopper(401), 1, true))
    if prompt.dialog.OnCancel then prompt.dialog.OnCancel(nil, prompt.data) end
    assert(job.acquisition == uncertain and #ctx.requests == 1 and #ctx.purchases == 1,
        "Cancel retains the uncertain action and its confirmed incoming unit")
    local other = {status = "uncertain", kind = "auction", index = 1, quantity = 1}
    job.acquisition = other
    prompt.dialog.OnAccept(nil, prompt.data)
    assert(job.acquisition == other and #ctx.requests == 1, "an older review cannot retire a different attempt")
    job.acquisition = uncertain
    pane.primary.action:Fire("OnClick")
    prompt.dialog.OnAccept(nil, prompt.data)
    ctx.flush()
    StaticPopupDialogs, StaticPopup_Show = dialogs, showPopup
    assert(not job.acquisition and uncertain.stockpileReviewedNotPurchased and requirement.auctionSpent == 487
        and requirement.auctionAwaiting == 1 and #ctx.requests == 1 and #ctx.purchases == 1
        and #pane.entries == 1 and pane.entry.job == job and action:GetText() == ctx.ns.L.shoppingFindOffer,
        "the accepted direct row survives the catalogue fallback after review and awaits explicit Find")

    action:Fire("OnClick")
    ctx.flush()
    assert(scans == 1 and #ctx.requests == 2 and #ctx.purchases == 1 and pane.entry.job == job and ctx.quote
        and ctx.quote.request.jobId == job.id and ctx.quote.request.planRevision == job.planRevision
        and job.planRevision ~= priorRevision and ctx.quote.quantity == 1
        and ctx.quote.request.maxTotalPrice == 1000 and requirement.auctionSpent == 487
        and requirement.auctionAwaiting == 1 and pane.primary.action:GetText() == ctx.ns.L.pending,
        "the same job prepares its one unpaid unit under the current cap without changing the prior receipt")
    ctx.liveOffer = {quantity = 1, totalCopper = 475}
    ctx:settleQuote("ready")
    assert(action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(1)
        and pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(1) and #ctx.purchases == 1,
        "the delayed readiness observer repaints the retained job at its current plan revision")
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 2 and ctx.purchases[2].jobId == job.id and ctx.purchases[2].totalCopper == 475
        and requirement.auctionSpent == 962 and requirement.auctionAwaiting == 2,
        "the remainder is paid only on its own Buy click and keeps the first receipt")
    ctx:close()
end

local function runDuringCraft(target, ownerName, professionName)
    local ctx = fixture(target, ownerName, professionName)
    local job = ctx:accept(601, 2)
    job.status = "running"
    local exclusive = true
    ctx.ns.Execution.IsBusy = function() return true end
    ctx.ns.Execution.BlocksPurchase = function() return exclusive end
    local pane = assert(ctx:open(false))
    local action = rowAction(pane, 601)
    assert(not action.enabled and #ctx.requests == 0)
    exclusive = false
    ctx.ns:Emit("EXECUTION_CHANGED")
    assert(action.enabled and action:GetText() == ctx.ns.L.shoppingFindOffer)
    action:Fire("OnClick")
    ctx.flush()
    assert(startQuote(ctx, pane, job.id, 2) and #ctx.requests == 1 and #ctx.purchases == 0)
    ctx.liveOffer = {quantity = target == "classic" and 1 or 2, totalCopper = 2}
    ctx:settleQuote("ready")
    action:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 1 and job.requirements[1].auctionAwaiting == ctx.liveOffer.quantity
        and job.status == "running" and ctx.ns.Execution.IsBusy(),
        "an explicit Buy advances mail coverage during a cast without settling the running job")
    ctx:close()
end

runDuringCraft("forever", "AuctionHouseFrame", "ProfessionsFrame")
runDuringCraft("classic", "AuctionFrame", "TradeSkillFrame")

local function runFallback(target, ownerName, professionName)
    local ctx = fixture(target, ownerName, professionName)
    local job
    for index = 1, 9 do job = ctx:accept(600 + index, 8) end
    -- Purchases already acknowledged by the owner remain in transit during a cold inbox.
    job.requirements[1].auctionAwaiting = 3
    ctx.mailKnown = false
    local nativeItems, nativeFailure = {}
    FluxAuctionRestock.PrepareLogisticsSearch = function(itemID)
        nativeItems[#nativeItems + 1] = itemID
        if nativeFailure then return false, "otherSearch" end
        return true, "Fixture item " .. itemID
    end
    local pane = assert(ctx:open(false), "opening the Auction House should show the queue without a profession")
    assert(pane:IsVisible() and pane.parent == UIParent and pane.anchor == ctx.house and not ctx.ui.window:IsVisible()
        and #pane.entries == 9 and not pane.empty:IsShown())
    assert(#ctx.purchases == 0 and #ctx.searches == 0 and #ctx.requests == 0 and not pane.status:IsShown(),
        "opening the detached list should show amounts and Auctionator without launching an offer or buying")
    assert(rowAction(pane, 601):GetText() == ctx.ns.L.shoppingFindItem and pane.search.enabled,
        "an unverified inbox holds purchases while leaving search available")
    selectItem(ctx, pane, 609)
    assert(findItem(pane, 609).quantity == 5, "the list must deduct this job's acknowledged receipt even without a live inbox")
    assert(#ctx.purchases == 0 and #ctx.requests == 0)
    pane.search:Fire("OnClick")
    local sent = assert(ctx.searches[1])
    local counts = {}
    assert(#sent == 9 and #ctx.purchases == 0 and #ctx.ns.Queue.GetJobs() == 9)
    for _, record in ipairs(sent) do
        assert(record.isExact and record.maxPrice == nil)
        counts[record.searchString] = record.quantity
    end
    assert(counts["Fixture item 601"] == 8 and counts["Fixture item 609"] == 5,
        "search list must forward all pages with the queue's quantities and leave spending to Auctionator")
    assert(pane:IsVisible() and ctx.house:IsVisible(), "the shopping quantities should stay beside Auctionator results")
    rowAction(pane, 609):Fire("OnClick")
    assert(#nativeItems == 1 and nativeItems[1] == 609 and #ctx.searches == 1
        and #ctx.purchases == 0 and #ctx.requests == 0,
        "an individual search uses the native Auction House when Auctionator is installed")
    nativeFailure = true
    rowAction(pane, 609):Fire("OnClick")
    assert(#nativeItems == 2 and nativeItems[2] == 609 and #ctx.searches == 1
        and #ctx.purchases == 0 and #ctx.requests == 0 and pane:IsVisible(),
        "a failed native search keeps the list open without invoking Auctionator")
    ctx:close()
    assert(not pane:IsVisible(), "closing the Auction House must close its shopping list")
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local job = ctx:accept(300, 2)
    job.requirements[1].estimate = false
    local nativeSearches = 0
    FluxAuctionRestock.PrepareLogisticsSearch = function()
        nativeSearches = nativeSearches + 1
        return true, "Fixture item 300"
    end
    local pane = assert(ctx:open(false))
    local control = rowAction(pane, 300)
    assert(startQuote(ctx, pane, job.id, 2))
    ctx:settleQuote(nil, "noOffer")
    assert(control.enabled and control:GetText() == ctx.ns.L.shoppingFindOffer)
    control:Fire("OnClick")
    assert(ctx.quote and ctx.quote.explicit and ctx.quote.request.maxUnitPrice == 10
        and #ctx.searches == 0 and nativeSearches == 0 and #ctx.purchases == 0,
        "a strict capped offer failure retries the managed quote without opening either search view")
    ctx:settleQuote("ready")
    control:Fire("OnMouseDown", "LeftButton")
    ctx:settleQuote(nil, "overCap")
    control:Fire("OnClick")
    assert(#ctx.purchases == 0 and #ctx.searches == 0 and nativeSearches == 0,
        "an invalidated Buy press cannot change the auction tab or spend")
    buy(ctx, pane, job.id, 2, 2)
    assert(#ctx.searches == 0 and nativeSearches == 0 and job.requirements[1].auctionAwaiting == 2)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local job = ctx:accept(300, 2)
    ctx.restockActive = true
    local pane = assert(ctx:open(false))
    selectItem(ctx, pane, 300)
    assert(not ctx.quote and #ctx.requests == 0, "selecting a row must not interrupt the Restock tab")
    rowAction(pane, 300):Fire("OnClick")
    assert(startQuote(ctx, pane, job.id, 2).explicit and #ctx.requests == 1 and #ctx.purchases == 0,
        "the row's deliberate quote click can use the Restock service without buying")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first = ctx:accept(300, 2)
    ctx.prices[400] = 14
    local second = ctx:accept(400, 3)
    local pane = assert(ctx:open(false))
    local firstAction, secondAction = rowAction(pane, 300), rowAction(pane, 400)
    firstAction:Fire("OnMouseDown", "LeftButton")
    selectItem(ctx, pane, 300)
    assert(startQuote(ctx, pane, first.id, 2))
    ctx:settleQuote("ready")
    firstAction:Fire("OnClick")
    assert(#ctx.purchases == 0, "a press that began before the quote was ready cannot buy it")
    secondAction:Fire("OnMouseDown", "LeftButton")
    secondAction:Fire("OnClick")
    local quote = startQuote(ctx, pane, second.id, 3)
    assert(quote.request.maxUnitPrice == 14 and quote.request.maxTotalPrice == 42 and #ctx.purchases == 0,
        "a row click prepares its own accepted request even when another row has a ready quote")
    ctx:settleQuote("ready")
    ctx.restockActive = true
    ctx.quote = nil
    secondAction:Fire("OnClick")
    assert(#ctx.purchases == 0 and ctx.quote and ctx.quote.explicit and ctx.quote.request.jobId == second.id,
        "the stale Buy click must explicitly refresh the same offer without submitting in the active Restock tab")
    buy(ctx, pane, second.id, 3, 3)
    assert(not first.lastAcquisition and second.lastAcquisition and #ctx.purchases == 1)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, selected = ctx:accept(300, 2), ctx:accept(400, 4)
    local pane = assert(ctx:open(false))
    selectItem(ctx, pane, 400)
    assert(pane.entry.job == selected)
    pane.dragged, pane.left = true, ctx.house:GetLeft() + 1
    pane.search:Fire("OnClick")
    ctx.flush()
    assert(not pane:IsVisible() and #ctx.searches == 1)
    ctx.quote = nil
    assert(ctx.ui.OpenAuctionShopping(ctx.house))
    assert(pane:IsVisible() and pane.entry.job == selected and pane.detail and not ctx.quote,
        "returning to Shopping in the same AH session restores the exact selected job without requerying")
    assert(startQuote(ctx, pane, selected.id, 4) and not first.lastAcquisition and #ctx.purchases == 0)
    ctx:close()
end

do
    local ctx = fixture("classic", "AuctionFrame", "TradeSkillFrame")
    local first, second = ctx:accept(300, 2), ctx:accept(400, 3)
    ctx.restockActive = true
    local pane = assert(ctx:open(false))
    local oldAfter, oldShopping = C_Timer.After, AuctionatorShoppingFrame
    local waits = {}
    C_Timer.After = function(delay, callback)
        if delay == 0.25 then waits[#waits + 1] = callback else oldAfter(delay, callback) end
    end
    AuctionatorShoppingFrame = CreateFrame("Frame", nil, UIParent)
    AuctionatorShoppingFrame.searchRunning = true
    rowAction(pane, 300):Fire("OnClick")
    assert(#waits == 1 and #ctx.requests == 0 and pane.status:GetText() == ctx.ns.L.shoppingWaitingAuctionator)
    table.remove(waits, 1)()
    assert(#waits == 1 and #ctx.requests == 0)
    selectItem(ctx, pane, 400)
    table.remove(waits, 1)()
    assert(#waits == 0 and #ctx.requests == 0, "another selection cancels the earlier exact quote request")
    rowAction(pane, 400):Fire("OnClick")
    AuctionatorShoppingFrame.searchRunning = false
    table.remove(waits, 1)()
    ctx.flush()
    assert(#ctx.requests == 1 and startQuote(ctx, pane, second.id, 3).explicit
        and #ctx.purchases == 0 and not first.lastAcquisition,
        "after Auctionator settles, the deferred click prepares only the selected exact job")
    C_Timer.After, AuctionatorShoppingFrame = oldAfter, oldShopping
    ctx:close()
end

local function runWhileCrafting(target, ownerName, professionName)
    local ctx = fixture(target, ownerName, professionName)
    local ui = ctx.ui
    local closedInset = ui.graph.frame.points.TOPLEFT[4]
    ui.quantity:SetText("4")
    ui.quantity:Fire("OnEnterPressed")
    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    local job = assert(ui.job)
    assert(#ctx.ns.Queue.GetJobs() == 1 and ui.graph.frame:IsVisible() and ui.queuePane:IsVisible(),
        "queueing should keep both graph and queue in the profession workbench")
    assert(not ui.recipeAuctionator:IsShown(), "recipe search belongs to the Auction House context")
    ui.graphShoppingButton:Fire("OnClick")
    local pane = assert(ui.auctionShopping)
    assert(pane:IsVisible() and (pane.anchor == _G[professionName] or pane.anchor == ui.classicDock))
    ctx.mail[300] = 1
    assert(ctx:open(true) == pane, "the same shopping window follows the Auction House")
    assert(pane:IsVisible() and ui.graph.frame:IsVisible()
        and pane.anchor == ctx.house and pane.parent == UIParent, "shopping opens beside the Auction House with crafting still visible")
    local shoppingAnchor = ui.graph.frame.points.TOPLEFT
    assert(shoppingAnchor[1] == ui.plan and shoppingAnchor[2] == "TOPLEFT" and shoppingAnchor[4] == closedInset)
    assert(findItem(pane, 300).quantity == 3 and #ctx.purchases == 0)
    ui.graphShoppingButton:Fire("OnClick")
    assert(not pane:IsVisible() and ui.graph.frame:IsVisible() and ui.graph.frame.points.TOPLEFT[4] == closedInset)
    ui.graphShoppingButton:Fire("OnClick")
    assert(pane:IsVisible() and ui.graph.frame:IsVisible())
    selectItem(ctx, pane, 300)
    ctx.busy = true
    rowAction(pane):Fire("OnClick")
    pane.search:Fire("OnClick")
    assert(#ctx.purchases == 0 and #ctx.searches == 0 and #ctx.ns.Queue.GetJobs() == 1,
        "a busy workflow cannot dispatch a purchase, replace a search or add another plan")
    ctx.busy = false
    buy(ctx, pane, job.id, 3, target == "classic" and 1 or 3)
    local remaining = target == "classic" and 2 or 0
    local group = findItem(pane, 300)
    assert((group and group.quantity or 0) == remaining and #ctx.ns.Queue.GetJobs() == 1,
        "a confirmed receipt must update the same sealed plan immediately")
    ctx.stock[200] = 8
    assert(ui.recipeAuctionator:IsVisible() and ui.recipeAuctionator:GetText() == ctx.ns.L.auctionatorButton)
    ui.recipeAuctionator:Fire("OnClick")
    local recipeTerms = assert(ctx.searches[1])
    assert(#recipeTerms == 3 and recipeTerms[1].searchString == "Fixture item 100" and recipeTerms[1].quantity == 4
        and recipeTerms[2].searchString == "Fixture item 200" and recipeTerms[2].quantity == 8
        and recipeTerms[3].searchString == "Fixture item 300" and recipeTerms[3].quantity == 4,
        "recipe search lists the selected output and the full accepted ingredient quantities")
    assert(pane:IsVisible() and pane.anchorSide == "below" and ui.graph.frame:IsVisible()
        and #ctx.purchases == 1 and #ctx.ns.Queue.GetJobs() == 1,
        "recipe search leaves the docked list and accepted job visible")
    ctx:close()
    assert(not pane:IsVisible())
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local recipe = assert(ctx.ns.Catalog.Get(11))
    recipe.reagents = {{itemID = 200, quantity = 2}, {itemID = 500, quantity = 1}, {itemID = 601, quantity = 2}}
    ctx.stock[300] = 2
    ctx.ui.Refresh()
    ctx.ui.queuePlan:Fire("OnClick")
    ctx.flush()
    local job = assert(ctx.ui.job)
    local _, prerequisite = ctx.ns.Queue.NextTask(6, job)
    assert(prerequisite and prerequisite.recipeId == 22 and #job.tasks == 2)
    local pane = ctx:open(true)
    assert(findItem(pane, 601).quantity == 2 and not findItem(pane, 500),
        "the queue shows later auction inputs and leaves the cheaper vendor material to the merchant")
    selectItem(ctx, pane, 601)
    buy(ctx, pane, job.id, 2, 2)
    local _, stillReady = ctx.ns.Queue.NextTask(6, job)
    assert(stillReady == prerequisite and prerequisite.status == "pending" and not ctx.ns.processed,
        "buying a consumer's materials must be independent of processing its earlier craft")
    ctx:close()
end

for _, estimated in ipairs({6, 30}) do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[159] = estimated
    local job = ctx:accept(159, 2, "Auto")
    local requirement = job.requirements[1]
    assert(requirement.kind == (estimated == 6 and "auction" or "vendor"))
    local pane = ctx:open(false)
    if estimated == 30 then
        assert(not pane or not findItem(pane, 159))
        assert(ctx.ui.OpenAuctionShopping(ctx.house, {jobId = job.id, id = 1, itemID = 159,
            planRevision = job.planRevision}))
        pane = ctx.ui.auctionShopping
        ctx.flush()
    end
    assert(pane)
    assert(findItem(pane, 159).quantity == 2, "shopping needs two waters, even if the vendor would deliver five")
    ctx.liveOffer = {quantity = 2, totalCopper = 16}
    local quote = startQuote(ctx, pane, job.id, 2)
    assert(quote.request.minQuantity == 2 and quote.request.maxUnitPrice == 24
        and quote.request.maxTotalPrice == 24 and #ctx.purchases == 0,
        "two waters at a higher market unit price can still cost less than the actual merchant pack")
    assert(not quote.authorize(quote.request, 1, 8) and not quote.authorize(quote.request, 2, 25),
        "a partial purchase that still needs the vendor pack and a full purchase at the vendor cost are rejected")
    buy(ctx, pane, job.id, 2, 2)
    assert(requirement.auctionSpent == 16 and requirement.auctionAwaiting == 2
        and findItem(pane, 159).quantity == 0 and findItem(pane, 159).incoming == 2)
    assert(not ctx.ns.Logistics.Acquire({kind = requirement.kind, job = job,
        requirement = requirement, id = 1, itemID = 159}, true), "paid incoming prevents a merchant purchase")
    ctx.stock[159] = 2
    ctx:inventoryChanged()
    assert(job.status == "complete" and requirement.auctionAwaiting == 0,
        "auction receipt clears the same accepted vendor or auction requirement without counting its bundle surplus")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.vendorPrice, ctx.prices[2321], ctx.prices[2605] = 100, 110, 110
    for _ = 1, 3 do
        assert(ctx:accept(2321, 3, "Auto").requirements[1].kind == "vendor")
        assert(ctx:accept(2605, 1, "Auto").requirements[1].kind == "vendor")
    end
    ctx:accept(4234, 9, "Auto")
    ctx:accept(4306, 60, "Auto")
    ctx.vendorPrice, ctx.prices[2321], ctx.prices[2605], ctx.mailKnown = 90, 96, 90, false
    local pane = assert(ctx:open(true))
    assert(#pane.entries == 2 and not findItem(pane, 2321) and not findItem(pane, 2605)
        and findItem(pane, 4234).quantity == 9 and findItem(pane, 4306).quantity == 60,
        "the saved Fine Thread and Green Dye stay with the cheaper or equal merchant despite an unverified inbox")
    local shopping = ctx.ns.Logistics.GetAuctionShoppingRequirements()
    assert(#shopping == 2 and #ctx.requests == 0,
        "the FluxUI Shopping projection also excludes merchant supplies without searching or spending")

    ctx.prices[2321] = 89
    ctx:inventoryChanged()
    assert(findItem(pane, 2321).quantity == 9 and not findItem(pane, 2605),
        "an auction estimate below the newest merchant price can surface the exact queued shortage")

    ctx.mailKnown = true
    local book
    FluxAuctionRestock.ScanLogisticsBooks = function(items, callback)
        assert(#items == 1 and items[1] == 2321)
        callback({[2321] = {itemID = 2321, complete = true, commodity = true, offers = book}})
        return true
    end
    local function updateBook(offers)
        book = offers
        assert(ctx.ns.Logistics.ScanAuctionPrices({itemID = 2321}, function(found) assert(found) end))
        ctx:inventoryChanged()
    end
    updateBook({{quantity = 1, unitPrice = 89}, {quantity = 20, unitPrice = 96}})
    assert(not findItem(pane, 2321), "one cheap listing does not cover a three-thread requirement below the vendor total")
    updateBook({{quantity = 20, unitPrice = 89}})
    assert(findItem(pane, 2321).quantity == 9 and #ctx.purchases == 0,
        "a cheaper read-only book makes the queued thread visible without spending")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[159] = 6
    local job = ctx:accept(159, 2, "Auto")
    local pane = assert(ctx:open(false))
    assert(startQuote(ctx, pane, job.id, 2).request.maxTotalPrice == 24)
    ctx:settleQuote(nil, "noOffer")
    local row = assert(visibleRow(pane, 159))
    assert(row.price:GetText() == ctx.ns.L.shoppingVendorCost:format(ctx.ns.Pricing.FormatCopper(25)))
    assert(row.action:GetText() == ctx.ns.L.shoppingFindItem and #ctx.purchases == 0,
        "when no auction beats the complete vendor pack the row displays its vendor cost and keeps the search")
    ctx:close()
end

local function runQueue(target, ownerName, professionName, blocked)
    local ctx = fixture(target, ownerName, professionName)
    ctx.mail[300], ctx.prices[300] = 3, 10
    local first = ctx:accept(300, 5)
    ctx.prices[300] = 14
    local second = ctx:accept(300, 5)
    local other = ctx:accept(400, 3)
    local vendor = ctx:accept(500, 4, "Vendor")
    assert(vendor.requirements[1].kind == "vendor")
    if blocked == "uncertain" then
        first.acquisition = {kind = "auction", index = 1, quantity = 1, status = "uncertain"}
    elseif blocked == "budget" then
        first.requirements[1].maxTotalPrice = nil
    end

    local pane = assert(ctx:open(true))
    local item = assert(findItem(pane, 300))
    assert(#pane.entries == 2 and item.quantity == 7 and item.incoming == 3 and findItem(pane, 400).quantity == 3,
        "combine duplicated items across the sealed jobs and exclude the vendor requirement")
    local row = visibleRow(pane, 300)
    assert(row.quantity:GetText() == "7" and row.name:GetText() == "Fixture item 300"
        and row.incoming:GetText() == "3 incoming")
    assert(rowAction(pane, 300):GetText() == ctx.ns.L.shoppingFindOffer and rowAction(pane, 400):IsShown()
        and not pane.status:IsShown() and #ctx.requests == 0)
    rowAction(pane, 300):Fire("OnClick")
    ctx.flush()
    assert(pane.status:IsShown(), "each material can prepare its offer directly from the row")
    if blocked == "uncertain" or blocked == "budget" then
        assert(startQuote(ctx, pane, second.id, 5).request.maxUnitPrice == 14 and #ctx.purchases == 0,
            "an unresolved or unpriced first job must not block a later eligible job")
    elseif blocked then
        startQuote(ctx, pane, first.id, 2)
        ctx:settleQuote("idle", blocked)
        assert(startQuote(ctx, pane, second.id, 5).request.maxUnitPrice == 14,
            "a terminal offer failure must pass to the next eligible requirement")
        local requestCount = #ctx.requests
        ctx.ui.Refresh()
        ctx.ui.Refresh()
        assert(#ctx.requests == requestCount, "passive refreshes must not retry the rejected offer")
        buy(ctx, pane, second.id, 5, target == "classic" and 1 or 5)
        selectItem(ctx, pane, 300)
        assert(startQuote(ctx, pane, first.id, 2) and #ctx.purchases == 1,
            "explicitly reselecting the material retries its rejected offer without spending")
    else
        assert(startQuote(ctx, pane, first.id, 2).request.maxUnitPrice == 10)
        if target == "classic" then buy(ctx, pane, first.id, 2, 1) end
        buy(ctx, pane, first.id, target == "classic" and 1 or 2, target == "classic" and 1 or 2)
        item = assert(findItem(pane, 300))
        assert(item.quantity == 5 and item.incoming == 5, "pending inbox and own purchase receipts must each count once")
        assert(startQuote(ctx, pane, second.id, 5).request.maxUnitPrice == 14)
        local presses = target == "classic" and 5 or 1
        for press = 1, presses do
            buy(ctx, pane, second.id, target == "classic" and 6 - press or 5, target == "classic" and 1 or 5)
        end
        item = findItem(pane, 300)
        assert(not item or item.quantity == 0 and item.incoming == 10)
        assert(startQuote(ctx, pane, other.id, 3) and #ctx.purchases == (target == "classic" and 7 or 2),
            "the list advances to the next item without issuing a purchase")
        local previous = #ctx.purchases
        assert(pane.search.enabled)
        pane.search:Fire("OnClick")
        local terms = assert(ctx.searches[1])
        assert(#terms == 2 and terms[1].searchString == "Fixture item 400" and terms[1].quantity == 3
            and terms[2].searchString == "Fixture item 500" and terms[2].quantity == 4
            and terms[1].isExact and terms[2].isExact and terms[1].maxPrice == nil and terms[2].maxPrice == nil
            and #ctx.purchases == previous, "Auctionator compares vendor materials but leaves covered incoming stock out")
        local actionLabel = target == "forever" and ctx.ns.L.prepareShort or ctx.ns.L.processShort
        assert(ctx.ui.graph.frame:IsVisible() and ctx.ui.process:GetText() == actionLabel)
    end
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local vendor = ctx:accept(500, 4, "Vendor")
    assert(vendor.requirements[1].kind == "vendor")
    local pane = ctx:open(false)
    assert(not pane or not pane:IsVisible(), "a vendor-only queue should not open Auction House shopping")
    assert(ctx.ui.OpenAuctionShopping(ctx.house))
    pane = assert(ctx.ui.auctionShopping)
    assert(pane.search:IsShown() and pane.search.enabled)
    pane.search:Fire("OnClick")
    assert(#ctx.searches == 1 and #ctx.searches[1] == 1 and ctx.searches[1][1].quantity == 4
        and ctx.searches[1][1].searchString == "Fixture item 500")
    assert(#ctx.purchases == 0 and #ctx.requests == 0)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui = ctx.ui
    ctx.ns.Catalog.Get(11).reagents = {{itemID = 300, quantity = 2}, {itemID = 500, quantity = 1}}
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    assert(not ctx:open(true), "a preview without accepted work must not auto-open the detached list")
    ctx.house.left = 240
    ctx.house:SetWidth(1120)
    local pane = openDraftShopping(ctx)
    assert(pane:IsVisible() and #pane.entries == 1 and findItem(pane, 300).quantity == 6
        and rowAction(pane, 300):GetText() == ctx.ns.L.queuePlan and not findItem(pane, 500),
        "a manually opened preview lists the requested non-vendor shortage without accepting jobs")
    ctx.mail[300], ctx.mailKnown = 2, false
    ctx:inventoryChanged()
    assert(findItem(pane, 300).quantity == 6, "an unverified inbox cannot cover a draft shortage")
    ctx.mailKnown = true
    ctx:inventoryChanged()
    assert(findItem(pane, 300).quantity == 4 and findItem(pane, 300).incoming == 2,
        "draft shopping must use the same verified incoming materials as the accepted queue")
    selectItem(ctx, pane, 300)
    assert(rowAction(pane).enabled and rowAction(pane):GetText() == ctx.ns.L.queuePlan and #ctx.requests == 0)
    pane.search:Fire("OnClick")
    local sent = assert(ctx.searches[1])
    assert(#sent == 2 and sent[1].searchString == "Fixture item 300" and sent[1].isExact and sent[1].quantity == 4
        and sent[2].searchString == "Fixture item 500" and sent[2].isExact and sent[2].quantity == 3
        and #ctx.purchases == 0 and #ctx.ns.Queue.GetJobs() == 0
        and pane:IsVisible() and pane.anchorSide == "below",
        "the docked draft stays visible while comparing auction and vendor shortages without spending")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.mailKnown, ctx.mail[300] = false, 2
    Flux.Inventory.Mail.GetObservedCount = function(itemID)
        if ctx.mailKnown then return ctx.mail[itemID] or 0 end
        return nil, ctx.mail[itemID]
    end
    local job = ctx:accept(300, 5)
    local pane = assert(ctx:open(false))
    local entry = assert(ctx.ns.Queue.GetRequirements(job)[1])
    local need = ctx.ns.Logistics.GetAuctionNeed(entry)
    assert(not need.mailKnown and need.mailUsable and need.pendingIncoming == 2 and need.pendingMail == 0)
    pane.search:Fire("OnClick")
    assert(ctx.searches[1][1].quantity == 3 and #ctx.purchases == 0)
    buy(ctx, pane, job.id, 3, 3)
    assert(#ctx.purchases == 1 and findItem(pane, 300).quantity == 0 and findItem(pane, 300).incoming == 5,
        "an explicit Buy uses the known incoming count before a mailbox scan and adds the new receipt once")
    ctx.mailKnown, ctx.mail[300] = true, 5
    ctx:inventoryChanged()
    need = ctx.ns.Logistics.GetAuctionNeed(entry)
    assert(need.mailKnown and need.pendingIncoming == 5 and need.pendingMail == 5 and need.toBuy == 0
        and #ctx.purchases == 1, "the first full inbox scan reconciles the cached and purchased quantities")
    ctx:close()
end

local function runDraftPurchase(target, ownerName, professionName)
    local ctx = fixture(target, ownerName, professionName)
    local ui, recipe = ctx.ui, ctx.ns.Catalog.Get(11)
    recipe.reagents = {{itemID = 300, quantity = 2}, {itemID = 500, quantity = 1}}
    ctx.prices[300] = 7
    local older = ctx:accept(300, 4)
    ctx.prices[300] = 10
    ctx.mail[300] = 2
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    local pane = assert(ctx:open(true))
    assert(findItem(pane, 300).quantity == 2 and findItem(pane, 300).entry.job == older)

    assert(openDraftShopping(ctx) == pane)
    assert(pane.previewOnly and findItem(pane, 300).quantity == 6 and #ctx.requests == 0,
        "the current recipe must use incoming stock only after existing queue coverage")
    assert(rowAction(pane, 300).enabled and rowAction(pane, 300):GetText() == ctx.ns.L.queuePlan)
    ui.quantity:SetText("4")
    ui.quantity:Fire("OnTextChanged", true)
    rowAction(pane, 300):Fire("OnClick")
    ctx.flush()
    assert(#ctx.ns.Queue.GetJobs() == 1 and #ctx.requests == 0 and findItem(pane, 300).quantity == 8,
        "an old shopping row must refresh before accepting a changed draft")

    rowAction(pane, 300):Fire("OnClick")
    ctx.flush()
    local queued = assert(ui.job)
    assert(queued ~= older and #ctx.ns.Queue.GetJobs() == 2 and queued.summary.output == 4)
    assert(not pane.previewOnly and pane.entry.job == queued and not rowAction(pane, 300).enabled
        and #ctx.requests == 1 and #ctx.purchases == 0,
        "accepting from Shopping must prepare the exact new order and wait for a purchase click")
    local quote = startQuote(ctx, pane, queued.id, 8)
    assert(quote.request.maxUnitPrice == 10 and quote.request.maxTotalPrice == 80)
    ctx.deferConfirmation = target == "forever"
    buy(ctx, pane, queued.id, 8, target == "classic" and 1 or 8)
    if ctx.deferConfirmation then
        local group = assert(findItem(pane, 300))
        assert(group.pending and group.entry.job == queued and not rowAction(pane, 300).enabled and #ctx.requests == 1,
            "the same grouped row stays pending until the selected job's issued purchase is confirmed")
        ctx.deferConfirmation = false
        ctx.confirmPurchase()
        ctx.flush()
    end
    assert(not older.lastAcquisition and queued.lastAcquisition and #ctx.ns.Queue.GetJobs() == 2)
    if target == "classic" then
        for remaining = 7, 1, -1 do
            assert(pane.entry.job == queued, "the chosen job retains its exact offer through each legacy stack")
            buy(ctx, pane, queued.id, remaining, 1)
        end
    end
    local group = assert(findItem(pane, 300))
    assert(group.quantity == 2 and group.incoming == 10 and group.entry.job == older and not older.lastAcquisition,
        "the preferred job's paid incoming units must not hide another job's remaining shortage")
    local nextQuote = startQuote(ctx, pane, older.id, 2)
    assert(nextQuote.phase == "searching" and nextQuote.request.maxUnitPrice == 7 and nextQuote.request.maxTotalPrice == 28,
        "advancing prepares the older job's own limit without buying it")
    buy(ctx, pane, older.id, 2, target == "classic" and 1 or 2)
    ctx:close()
end

runDraftPurchase("forever", "AuctionHouseFrame", "ProfessionsFrame")
runDraftPurchase("classic", "AuctionFrame", "TradeSkillFrame")

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ns, jobs = ctx.ns, {}
    local previousAH, previousTime = C_AuctionHouse, GetTime
    local books, now = {}, 100
    for _, id in ipairs({300, 301, 302}) do
        jobs[id] = ctx:accept(id, 5)
        books[id] = {complete = true, {itemID = id, quantity = 2, unitPrice = 5},
            {itemID = id, quantity = 3, unitPrice = 7}}
    end
    GetTime = function() return now end
    C_AuctionHouse = {
        GetNumCommoditySearchResults = function(itemID) return #books[itemID] end,
        GetCommoditySearchResultInfo = function(itemID, index) return books[itemID][index] end,
        HasFullCommoditySearchResults = function(itemID) return books[itemID].complete end,
    }
    local pane = assert(ctx:open())
    local counting, reads = false, {}
    local directCost, observedPrice = ns.Planner.DirectCost, ns.Logistics.GetObservedAuctionPrice
    ns.Planner.DirectCost = function(quotes, itemID, ...)
        if counting then reads[itemID] = (reads[itemID] or 0) + 1 end
        return directCost(quotes, itemID, ...)
    end
    ns.Logistics.GetObservedAuctionPrice = function(itemID, quantity)
        counting = true
        local price, seen = observedPrice(itemID, quantity)
        counting = false
        return price, seen
    end
    local function receive(event, itemID)
        ctx.events[event]:Fire("OnEvent", event, itemID)
        ctx.flush()
    end
    for _, id in ipairs({300, 301, 302}) do receive("COMMODITY_SEARCH_RESULTS_UPDATED", id) end
    local function price(id)
        return assert(findItem(pane, id)).marketPrice
    end
    assert(price(300).totalCopper == 31 and price(301).totalCopper == 31 and price(302).totalCopper == 31)
    local cap = jobs[300].requirements[1].maxTotalPrice
    reads = {}
    books[300].complete, books[300][2].unitPrice = false, 9
    receive("COMMODITY_SEARCH_RESULTS_ADDED", 300)
    assert(reads[300] == 1 and not reads[301] and not reads[302]
        and price(300).totalCopper == 37 and not price(300).complete
        and price(301).totalCopper == 31 and price(302).totalCopper == 31,
        "repricing the incomplete changed book leaves unchanged Shopping quotes intact")
    books[300][2].quantity = 1
    receive("COMMODITY_SEARCH_RESULTS_UPDATED", 300)
    local unavailable, seen = ns.Logistics.GetObservedAuctionPrice(300, 5)
    assert(not price(300) and not unavailable and seen and reads[300] == 2,
        "an observed shortage cannot quote unseen units and can reuse the same missing result")
    local smaller = assert(ns.Logistics.GetObservedAuctionPrice(300, 2))
    assert(smaller.totalCopper == 10 and not smaller.complete and reads[300] == 3,
        "a quantity change reads the same book with the newly requested amount")
    smaller.totalCopper = -1
    assert(ns.Logistics.GetObservedAuctionPrice(300, 2).totalCopper == 10,
        "a returned display quote is separate from cached values")
    local beyondCap, observed = ns.Logistics.GetProcurementAuctionPrice(301, 5, 6)
    assert(not beyondCap and observed and price(301).totalCopper == 31 and jobs[300].requirements[1].maxTotalPrice == cap,
        "an uncapped display quote cannot authorize a capped procurement or change the accepted limit")
    receive("COMMODITY_PURCHASED", 301)
    assert(not price(301) and price(302).totalCopper == 31 and #ctx.purchases == 0,
        "a purchase event invalidates only the matching display book")
    local scanned = {itemID = 302, commodity = false, offers = {{quantity = 5, total = 47}}, complete = true}
    FluxAuctionRestock.ScanLogisticsBooks = function(items, complete)
        assert(#items == 1 and items[1] == 302)
        complete({[302] = scanned})
        return true
    end
    assert(ns.Logistics.ScanAuctionPrices({itemID = 302, finishedOnly = true}, function(found)
        assert(found)
    end))
    assert(ns.Logistics.GetObservedAuctionPrice(302, 5).totalCopper == 47)
    scanned.offers[1].total = 49
    assert(ns.Logistics.GetObservedAuctionPrice(302, 5).totalCopper == 49,
        "an external scan owner's book keeps its original live-read semantics")
    now = 221
    assert(not ns.Logistics.GetObservedAuctionPrice(302, 5), "stale books cannot supply cached display quotes")
    ctx:close()
    C_AuctionHouse, GetTime = previousAH, previousTime
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui, ns = ctx.ui, ctx.ns
    local recipe, bolts = ns.Catalog.Get(11), ns.Catalog.Get(22)
    recipe.reagents = {{itemID = 200, quantity = 5}}
    bolts.yield, bolts.reagents = 1, {{itemID = 300, quantity = 5}}
    ctx.prices[100], ctx.prices[200], ctx.prices[300] = 17898, 3000, 300
    ui.saved.choices[tostring(recipe.id)] = {[200] = {source = "Make"}}
    local function setOutput(quantity)
        ui.quantity:SetText(tostring(quantity))
        ui.quantity:Fire("OnEnterPressed")
        ctx.flush()
    end
    setOutput(20)
    ctx:open(true)
    assert(ui.preview.summary.fullValue == 150000, "the fixture starts with the cached scalar price")

    local previousAH, previousTime = C_AuctionHouse, GetTime
    local now, count, completed = 100, 2, false
    local tiers = {
        {itemID = 300, quantity = 6, unitPrice = 1, containsAccountItem = true},
        {itemID = 300, quantity = 3, unitPrice = 456, numOwnerItems = 1},
        {itemID = 300, quantity = 348, unitPrice = 500},
        {itemID = 300, quantity = 14, unitPrice = 501},
        {itemID = 300, quantity = 3, unitPrice = 502},
        {itemID = 300, quantity = 882, unitPrice = 504},
    }
    GetTime = function() return now end
    C_AuctionHouse = {
        GetNumCommoditySearchResults = function(itemID) assert(itemID == 300); return count end,
        GetCommoditySearchResultInfo = function(_, index) return tiers[index] end,
        HasFullCommoditySearchResults = function() return completed end,
    }
    local function receive(event)
        ctx.events[event]:Fire("OnEvent", event, 300)
        ctx.flush()
    end
    receive("COMMODITY_SEARCH_RESULTS_UPDATED")
    assert(not ui.preview.summary.valueKnown and not ns.Logistics.GetObservedAuctionPrice(300, 500),
        "a partial book with only two cheap items cannot price 500 units")
    completed, count = true, #tiers
    receive("COMMODITY_SEARCH_RESULTS_ADDED")
    local cost = 250464
    local material = ui.preview.tree.children[1].children[1]
    local unit, average = ns.Pricing.MaterialUnitPrice(material)
    local expectedProfit = 20 * 17898 * 0.95 - cost
    assert(material.required == 500 and material.fullValue == cost and unit == cost / 500 and average)
    assert(ui.preview.summary.fullValue == cost and ui.planCost:GetText():find(ns.Pricing.FormatCopper(cost), 1, true))
    assert(math.abs(ui.context.projection.estimatedProfit - expectedProfit) < 0.001
        and math.abs(ui.context.projection.profitOnCostPercent - 100 * expectedProfit / cost) < 0.001
        and ui.planProfit:GetText():find(ns.Pricing.FormatProfitPercent(100 * expectedProfit / cost), 1, true),
        "To Craft and after-fee profit percentage use the tiered input total")
    setOutput(1)
    assert(ui.preview.summary.fullValue == 12412, "a smaller batch reuses the same observed tiers at its actual quantity")
    setOutput(20)

    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    local job = assert(ui.job)
    assert(job.requirements[1].quantity == 500 and job.requirements[1].maxTotalPrice == cost
        and job.requirements[1].maxUnitPrice == 504 and #ctx.purchases == 0)
    assert(ui.OpenAuctionShopping(ctx.house))
    local pane = ui.auctionShopping
    local row = assert(visibleRow(pane, 300))
    assert(row.entry.marketPrice.totalCopper == cost and row.entry.marketPrice.average
        and row.price:GetText() == ns.Pricing.FormatCopper(cost))
    assert(pane.budgetText:GetText() == ns.L.shoppingListedTotal:format(ns.Pricing.FormatCopper(cost)))

    receive("COMMODITY_PURCHASED")
    assert(not ns.Logistics.GetObservedAuctionPrice(300, 500) and not row.entry.marketPrice,
        "the shopping list drops the observed book after a purchase")
    tiers[2].quantity = 1
    receive("COMMODITY_SEARCH_RESULTS_UPDATED")
    assert(row.entry.marketPrice.totalCopper == cost + 96 and job.requirements[1].maxTotalPrice == cost,
        "new shopping prices keep the accepted job's existing purchase limit")
    now = 221
    assert(not ns.Logistics.GetObservedAuctionPrice(300, 500), "old market tiers expire per item")
    ctx:close()
    C_AuctionHouse, GetTime = previousAH, previousTime
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui = ctx.ui
    local receiveBooks
    FluxAuctionRestock.ScanLogisticsBooks = function(items, callback)
        local ids = {}
        for _, itemID in ipairs(items) do ids[itemID] = true end
        assert(ids[100] and ids[200] and ids[300],
            "price comparison scans the finished item, the intermediate, and its materials")
        receiveBooks = callback
        return true, "searching"
    end
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    ctx:open(true)
    assert(ui.auctionPriceButton:IsVisible())
    ui.auctionPriceButton:Fire("OnClick")
    assert(receiveBooks and not ui.queuePlan.enabled and #ctx.purchases == 0 and #ctx.ns.Queue.GetJobs() == 0)
    receiveBooks({
        [100] = {itemID = 100, complete = true, commodity = true, offers = {{quantity = 5, unitPrice = 80}}},
        [200] = {itemID = 200, complete = true, commodity = true, offers = {{quantity = 6, unitPrice = 10}}},
        [300] = {itemID = 300, complete = true, commodity = true,
            offers = {{quantity = 1, unitPrice = 2}, {quantity = 20, unitPrice = 40}}},
    })
    ctx.flush()
    local required = {}
    for _, entry in ipairs(ui.preview.requirements) do required[entry.itemID] = entry.quantity end
    assert(required[200] == 4 and required[300] == 1 and ui.preview.summary.fullValue == 42
        and ui.queuePlan.enabled and #ctx.purchases == 0,
        "the fresh plan uses the cheap material for two intermediates and buys the remaining four")
    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    assert(ui.job and ui.job.summary.fullValue == 42 and #ctx.purchases == 0,
        "accepting the quantity quote only reserves the mixed plan")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local recipe = ctx.ns.Catalog.Get(11)
    recipe.reagents = {{itemID = 200, quantity = 2}, {itemID = 500, quantity = 1}}
    for id = 800, 826 do recipe.reagents[#recipe.reagents + 1] = {itemID = id, quantity = 1} end
    ctx:open(false)
    local batches, checked = {}, {}
    FluxAuctionRestock.ScanLogisticsBooks = function(items, callback)
        batches[#batches + 1] = #items
        local books = {}
        for _, itemID in ipairs(items) do
            assert(not checked[itemID])
            checked[itemID] = true
            books[itemID] = {itemID = itemID, complete = true, commodity = true, offers = {}}
        end
        callback(books)
        return true
    end
    local completed
    assert(ctx.ns.Logistics.ScanAuctionPrices({recipeId = 11, quantity = 2, choices = {[200] = {source = "Buy"}}},
        function(found, incomplete) completed = found and not incomplete end))
    ctx.flush()
    assert(completed and #batches == 2 and batches[1] == 24 and batches[2] == 7
        and checked[100] and checked[200] and checked[300] and checked[500] and checked[826] and #ctx.purchases == 0,
        "a wide live scan prices the finished output and all reachable materials")
    ctx:close()
end

do
    local ctx = fixture("classic", "AuctionFrame", "TradeSkillFrame")
    ctx:open(false)
    local logistics = ctx.ns.Logistics
    ctx.ns.Network = ctx.ns.Network or {}
    ctx.ns.Network.CanAuctionItem = function(itemID) return itemID == 610 end
    local checked, scans
    FluxAuctionRestock.ScanLogisticsBooks = function(items, callback)
        assert(#items == 1 and items[1] == 610)
        scans = (scans or 0) + 1
        callback({[610] = {itemID = 610, complete = true, commodity = false,
            offers = {{quantity = 5, total = 20}}}})
        return true
    end
    assert(logistics.ScanFinishedPurchasePrice(610, nil, function(found) checked = found end))
    assert(checked and scans == 1 and logistics.GetObservedAuctionBook(610).offers[1].quantity == 5)
    assert(not logistics.ScanFinishedPurchasePrice(610, nil, function() error("a fresh book should be reused") end))
    local listing = {itemLink = "item:610:2", seller = "Seller-One", quantity = 5, total = 21}
    FluxAuctionRestock.ScanLogisticsEquipmentBooks = function(items, callback)
        assert(#items == 1 and items[1] == 610)
        callback({[610] = {itemID = 610, complete = true, commodity = false, offers = {
            {itemLink = "item:610:3", seller = "Seller-Other", quantity = 5, total = 20}, listing,
        }}})
        return true
    end
    assert(not logistics.QueueFinishedPurchase(610, 5, listing.itemLink, 21, "stockpile/610/1", listing))
    assert(logistics.ScanFinishedPurchasePrice(610, listing.itemLink, function(found) assert(found) end, true))
    local rejected = {itemLink = listing.itemLink, seller = "Seller-Other", quantity = 5, total = 21}
    assert(not logistics.QueueFinishedPurchase(610, 5, listing.itemLink, 21, "stockpile/610/1", rejected))
    local job, reason = logistics.QueueFinishedPurchase(610, 5, listing.itemLink, 21, "stockpile/610/1", listing)
    assert(job, tostring(reason))
    assert(job.goal.stockpileListing.seller == "Seller-One" and job.requirements[1].maxTotalPrice == 21
        and job.requirements[1].maxUnitPrice == 5 and #ctx.purchases == 0)
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", ctx.ns)
    local stockpile, historical = ctx.ns.Stockpile, 0
    Flux.AccountInventory = {Snapshot = function() return {items = {}, characters = {}} end}
    Flux.AcquisitionCosts = {
        GetIdentity = function(link) return link end,
        GetSummary = function() return {remainingCopper = historical} end,
    }
    ctx.ns.Clients.GetCraftBagCapacity = function() return 5 end
    local exactCarried = 2
    ctx.stock[610] = exactCarried
    ctx.ns.InventoryAdapter.CraftVariantKey = function(id, link)
        assert(id == 610 and link == listing.itemLink)
        return link
    end
    ctx.ns.InventoryAdapter.CountVariant = function(id, key)
        assert(id == 610 and key == listing.itemLink)
        return exactCarried
    end
    assert(stockpile.SetPolicy(610, {target = 10, hardCap = 5, link = listing.itemLink, budget = 30,
        sessionQuantity = 10, sessionCopper = 30}))
    local policy = stockpile.GetPolicy(610)
    assert(stockpile.GetFacts(policy).budget == 9)
    ctx.mail[610] = 5
    local unbought = logistics.GetAuctionNeed(ctx.ns.Queue.GetRequirements(job)[1])
    assert(unbought.toBuy == 5 and unbought.pendingIncoming == 0, "ID-only mail cannot fill an exact listing request")
    ctx.mail[610] = 0
    assert(ctx.ui.OpenAuctionShopping(ctx.house, nil, "stockpile"))
    local pane = ctx.ui.auctionShopping
    pane.primary.action:Fire("OnClick")
    local prepared = assert(ctx.quote, "a synchronous Find response starts native preparation in the same click")
    local request = prepared.request
    assert(request.jobId == job.id and prepared.quantity == 5
        and request.exactItemLink == listing.itemLink and request.exactSeller == listing.seller
        and request.stackSize == 5 and request.stackMaxTotalPrice == 21
        and request.stockpilePolicy == "stockpile/610/1", "the native request retains the approved policy revision")
    assert(pane.primary.action:GetText() == ctx.ns.L.pending and #ctx.purchases == 0)
    ctx.liveListing, ctx.deferConfirmation = listing, true
    ctx:settleQuote("ready")
    assert(pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(5)
        and rowAction(pane, 610):GetText() == ctx.ns.L.shoppingBuyQuantity:format(5) and #ctx.purchases == 0,
        "asynchronous native readiness repaints a synchronously started checkout")
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    assert(ctx.purchases[1].totalCopper == 21 and stockpile.GetFacts(policy).budget == 9)
    historical = 21
    ctx.confirmPurchase()
    ctx.confirmPurchase()
    assert(stockpile.GetFacts(policy).budget == 9 and stockpile.GetFacts(policy).need == 5,
        "the live checkout callback books one confirmed receipt without double charging stock or session budgets")
    local receipt = job.requirements[1]
    local observed, unknown = 0, 0
    Flux.Inventory.Mail.GetObservedVariantCount = function(id, link)
        assert(id == 610 and link == listing.itemLink)
        return observed, unknown
    end
    local entry = ctx.ns.Queue.GetRequirements(job)[1]
    ctx.mail[610], unknown = 5, 5
    local wrong = logistics.GetAuctionNeed(entry)
    assert(wrong.pendingMail == 0 and wrong.pendingIncoming == 5 and wrong.toBuy == 0,
        "linkless inbox rows cannot count as observed exact receipts or reopen checkout")
    observed, unknown = 3, 0
    local matching = logistics.GetAuctionNeed(entry)
    assert(matching.pendingMail == 3 and matching.pendingIncoming == 5,
        "only observed matching variant units count as arrived")
    ctx.stock[610] = 7
    ctx:inventoryChanged()
    assert(receipt.auctionAwaiting == 5 and receipt.remaining == 5,
        "an unrelated variant cannot satisfy the acknowledged listing")
    exactCarried, ctx.stock[610] = nil, 8
    ctx:inventoryChanged()
    assert(receipt.auctionAwaiting == 5, "missing variant evidence cannot fall back to the total")
    exactCarried, ctx.stock[610] = 4, 9
    ctx:inventoryChanged()
    assert(receipt.auctionAwaiting == 3 and receipt.remaining == 3,
        "only the increase in the purchased variant settles a partial receipt")
    ctx:inventoryChanged()
    assert(receipt.auctionAwaiting == 3, "an unchanged bag observation cannot settle the same units again")
    exactCarried, ctx.stock[610] = 7, 12
    ctx:inventoryChanged()
    assert(receipt.auctionAwaiting == 0 and receipt.remaining == 0 and job.status == "complete",
        "collecting the rest of the purchased variant closes the listing")
    local result, lateReply
    FluxAuctionRestock.ScanLogisticsEquipmentBooks = function(_, callback)
        lateReply = callback
        return true
    end
    assert(logistics.ScanFinishedPurchasePrice(610, listing.itemLink, function(found, incomplete, why)
        assert(not found and incomplete and why == "openAH" and not result)
        result = true
    end, true))
    ctx:close()
    assert(result, "closing the Auction House clears the Stockpile scan state")
    lateReply({[610] = {itemID = 610, complete = true, commodity = false, offers = {listing}}})
    assert(not logistics.GetObservedAuctionBook(610, true))
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", ctx.ns)
    Flux.AccountInventory = {Snapshot = function() return {items = {}, characters = {}} end}
    Flux.AcquisitionCosts = {GetIdentity = function(link) return link end, GetSummary = function() end}
    assert(ctx.ns.Stockpile.SetPolicy(610, {target = 10, hardCap = 10}))
    assert(ctx.ns.Stockpile.SetPolicy(611, {target = 10, hardCap = 10}))
    local craft, stock = ctx:accept(610, 3), ctx:accept(610, 5)
    stock.goal.finishedPurchase = "stockpile/610/1"
    local nextStock = ctx:accept(611, 2)
    nextStock.goal.finishedPurchase = "stockpile/611/1"
    local pane = assert(ctx:open(false))
    assert(pane.scope == "crafting" and #pane.entries == 1 and findItem(pane, 610).quantity == 3)
    assert(pane.title:GetText() == ctx.ns.L.auctionCraftingShopping and #ctx.requests == 0 and #ctx.purchases == 0)
    assert(ctx.ui.OpenAuctionShopping(ctx.house, nil, "stockpile") and ctx.ui.auctionShopping == pane)
    assert(pane.scope == "stockpile" and #pane.entries == 2 and findItem(pane, 610).quantity == 5
        and pane.title:GetText() == ctx.ns.L.auctionStockpileShopping and #ctx.requests == 0 and #ctx.purchases == 0)
    pane.search:Fire("OnClick")
    local terms = assert(ctx.searches[1])
    assert(#terms == 2 and terms[1].quantity == 5 and terms[2].quantity == 2,
        "the stockpile comparison must not include the crafting order's material")
    assert(pane.reviewAll:IsVisible() and pane.reviewAll.enabled)
    pane.reviewAll:Fire("OnClick")
    assert(ctx.quote and ctx.quote.request.jobId == stock.id and ctx.quote.request.stockpilePolicy == "stockpile/610/1"
        and #ctx.purchases == 0, "Review all asks for a scoped offer without buying")
    local selected = {jobId = stock.id, id = 1, itemID = 610, planRevision = stock.planRevision}
    assert(not ctx.ui.OpenAuctionShopping(ctx.house, selected, "crafting"), "mismatched explicit scope refuses the selection")
    ctx:settleQuote("ready")
    local cancelled
    FluxAuctionRestock.Invalidate = function(reason)
        assert(reason == "changed" and ctx.quote.request.jobId == stock.id)
        cancelled, ctx.quote = true, nil
    end
    pane.primary.action:Fire("OnMouseDown", "LeftButton")
    assert(ctx.ui.OpenAuctionShopping(ctx.house))
    assert(cancelled and not ctx.quote and pane.scope == "crafting" and pane.entry.job == craft and #pane.entries == 1)
    pane.primary.action:Fire("OnClick")
    ctx.ns:Emit("ACQUISITION_CHANGED", "auctionPurchased", ctx.ns.Queue.GetRequirements(stock)[1])
    ctx.ns:Emit("RESTOCK_AUCTION_CHECK", true, nil, stock)
    ctx.flush()
    assert(pane.scope == "crafting" and not pane.continueOffers and #ctx.requests == 1 and #ctx.purchases == 0,
        "a prior scope's press and callbacks cannot act on the newly selected list")
    pane.reviewAll:Fire("OnClick")
    assert(ctx.quote and ctx.quote.request.jobId == craft.id and not ctx.quote.request.stockpilePolicy
        and #ctx.purchases == 0)
    FluxAuctionRestock.transaction = {}
    assert(ctx.ui.OpenAuctionShopping(ctx.house, selected) and pane.scope == "stockpile",
        "an exact Stockpile requirement opens its own shopping list")
    FluxAuctionRestock.transaction = nil
    ctx:close()
end

do
    local ctx = fixture("classic", "AuctionFrame", "TradeSkillFrame")
    ctx:open(false)
    FluxAuctionRestock.ScanLogisticsBooks = function(_, callback)
        callback({[610] = {itemID = 610, complete = true, commodity = false, offers = {
            {quantity = 2, total = 6, count = 1}, {quantity = 3, total = 12, count = 1},
            {quantity = 5, total = 20, count = 1},
        }}})
        return true, "searching"
    end
    assert(ctx.ns.Logistics.ScanAuctionPrices({itemID = 610}, function(found) assert(found) end))
    local job = ctx:accept(610, 5)
    assert(job.summary.fullValue == 18 and #job.requirements[1].auctionLots == 2)
    assert(ctx.ui.OpenAuctionShopping(ctx.house))
    local pane = ctx.ui.auctionShopping
    pane.primary.action:Fire("OnClick")
    local request = startQuote(ctx, pane, job.id, 5).request
    assert(request.stackSize + (request.stackSize == 2 and 3 or 2) == 5)
    local firstSize = request.stackSize
    local firstTotal = request.stackMaxTotalPrice
    buy(ctx, pane, job.id, 5, firstSize)
    local left = startQuote(ctx, pane, job.id, 5 - firstSize).request
    assert(left.stackSize == 5 - firstSize and left.stackMaxTotalPrice == 18 - firstTotal
        and left.maxTotalPrice == 18 - firstTotal and #ctx.purchases == 1)
    buy(ctx, pane, job.id, 5 - firstSize, 5 - firstSize)
    assert(job.requirements[1].auctionSpent == 18 and #ctx.purchases == 2)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, second = ctx:accept(610, 2), ctx:accept(611, 3)
    local previousIcon = GetItemIcon
    GetItemIcon = function(id) return id + 2000 end
    local pane = assert(ctx:open(false))
    local control = pane.primary.action
    ctx.restockActive = true
    local row = assert(visibleRow(pane, 610))
    local format = ctx.ns.Pricing.FormatCopper
    assert(row.icon.texture == 2610 and row.price:GetText() == ctx.ns.L.shoppingBudget:format(format(20))
        and pane.budgetText:GetText():find(format(50), 1, true), "shopping rows label item icons and the remaining coin budget")
    assert(control:GetText() == ctx.ns.L.shoppingFindOffer)
    control:Fire("OnClick")
    assert(startQuote(ctx, pane, first.id, 2) and #ctx.purchases == 0)
    ctx:settleQuote("ready")
    assert(control:GetText() == ctx.ns.L.shoppingBuyQuantity:format(2) and row.price:GetText() == format(2),
        "the ready row displays the exact transaction price beside its Buy quantity")
    control:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 1 and ctx.purchases[1].jobId == first.id and pane.entry.job == second,
        "the same main button advances to the next item without buying it")
    assert(ctx.quote and ctx.quote.request.jobId == second.id and ctx.quote.quantity == 3
        and ctx.quote.explicit and #ctx.purchases == 1,
        "a confirmed purchase prepares the next offer even with the owner Restock tab active")
    ctx:settleQuote("ready")
    control:Fire("OnClick")
    ctx.flush()
    assert(#ctx.purchases == 2 and ctx.purchases[2].jobId == second.id)
    ctx:close()
    GetItemIcon = previousIcon
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[300] = 3
    local selected = ctx:accept(300, 2)
    ctx.prices[300] = 12
    local other = ctx:accept(300, 4)
    local pane = assert(ctx:open(false))
    assert(ctx.ui.OpenAuctionShopping(ctx.house, {jobId = selected.id, id = 1, itemID = 300,
        planRevision = selected.planRevision}))
    assert(startQuote(ctx, pane, selected.id, 2).request.maxUnitPrice == 3)
    ctx:settleQuote(nil, "overCap")
    assert(findItem(pane, 300).quantity == 6 and #ctx.requests == 2 and #ctx.purchases == 0,
        "a failed selected cap must leave both shortages visible and look for the other job's offer")
    local nextQuote = startQuote(ctx, pane, other.id, 4)
    assert(nextQuote.request.maxUnitPrice == 12 and nextQuote.request.maxTotalPrice == 48)
    buy(ctx, pane, other.id, 4, 4)
    assert(not selected.lastAcquisition and other.lastAcquisition,
        "the click can only buy the other job's independently authorized offer")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[300] = 3
    local job = ctx:accept(300, 2)
    local pane = assert(ctx:open(false))
    local control = rowAction(pane, 300)
    control:Fire("OnClick")
    assert(startQuote(ctx, pane, job.id, 2))
    ctx:settleQuote(nil, "noOffer")
    assert(control:GetText() == ctx.ns.L.shoppingFindLiveOffer and control.enabled,
        "an ordinary cached order with no eligible offer offers exact live review")
    pane.search:Fire("OnClick")
    local term = assert(ctx.searches[1] and ctx.searches[1][1])
    assert(#ctx.searches[1] == 1 and term.searchString == "Fixture item 300" and term.isExact and term.quantity == 2)
    assert(term.maxPrice == nil and job.requirements[1].maxUnitPrice == 3 and not job.lastAcquisition
        and #ctx.purchases == 0 and #ctx.requests == 1,
        "viewing current listings does not retry the rejected quote, raise its limit, or buy anything")
    control:Fire("OnClick")
    assert(startQuote(ctx, pane, job.id, 2).explicit and #ctx.purchases == 0 and #ctx.requests == 2)
    assert(visibleRow(pane, 300).price:GetText() == "" and pane.budgetText:GetText() == "",
        "the provisional review limit is not presented as an approved amount")
    ctx.liveOffer = {quantity = 2, totalCopper = 9}
    ctx:settleQuote("ready")
    local price = assert(visibleRow(pane, 300)).price
    assert(control:GetText() == ctx.ns.L.shoppingBuyQuantity:format(2) and price:GetText() == ctx.ns.Pricing.FormatCopper(9))
    assert(not ctx.ns.Logistics.BuyAuction(pane.entry, 2, {quantity = 2, totalCopper = 8}) and #ctx.purchases == 0,
        "the reviewed purchase rejects a different displayed total")
    control:Fire("OnClick")
    assert(#ctx.purchases == 1 and ctx.purchases[1].totalCopper == 9 and job.requirements[1].maxTotalPrice == 6,
        "a second deliberate click buys only the displayed live price, leaving the original estimate intact")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, second = ctx:accept(610, 1200), ctx:accept(611, 3)
    local pane = assert(ctx:open(false))
    local control = pane.primary.action
    control:Fire("OnClick")
    local request = startQuote(ctx, pane, first.id, 1200).request
    assert(request.minQuantity == 1 and request.maxTotalPrice == 12000,
        "the full shortage uses an aggregate budget when the native owner builds a commodity quote")
    ctx.liveOffer, ctx.deferConfirmation = {quantity = 650, totalCopper = 5200}, true
    ctx:settleQuote("ready")
    control:Fire("OnClick")
    assert(#ctx.purchases == 1 and pane.itemID == 610 and not ctx.quote,
        "a submitted partial order cannot prepare a different SKU before confirmation")
    ctx.confirmPurchase()
    ctx.flush()
    assert(startQuote(ctx, pane, first.id, 550) and findItem(pane, 610).incoming == 650)
    ctx:settleQuote(nil, "noOffer")
    assert(pane.itemID == 610 and findItem(pane, 610).quantity == 550 and control.enabled
        and #ctx.purchases == 1 and not ctx.quote,
        "zero available stock leaves the same button ready to retry the unpaid balance")
    control:Fire("OnClick")
    assert(startQuote(ctx, pane, first.id, 550))
    ctx.liveOffer, ctx.deferConfirmation = {quantity = 550, totalCopper = 5500}, false
    ctx:settleQuote("ready")
    control:Fire("OnClick")
    assert(#ctx.purchases == 2 and findItem(pane, 610).incoming == 1200 and pane.itemID == 611
        and startQuote(ctx, pane, second.id, 3),
        "only a confirmed full incoming quantity advances the shared button, with no automatic purchase")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, second = ctx:accept(610, 2), ctx:accept(611, 3)
    local pane = assert(ctx:open(false))
    startQuote(ctx, pane, first.id, 2)
    ctx:settleQuote("ready")
    local misses, retries, oldAfter = 0, {}, C_Timer.After
    C_Timer.After = function(delay, callback)
        if delay > 0 then retries[#retries + 1] = callback else oldAfter(delay, callback) end
    end
    local prepare = FluxAuctionRestock.PrepareLogistics
    FluxAuctionRestock.PrepareLogistics = function(request, ...)
        if request.itemID == 611 and misses < 2 then
            misses = misses + 1
            return false, misses == 1 and "otherSearch" or "loading"
        end
        return prepare(request, ...)
    end
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane.itemID == 611 and #ctx.purchases == 1 and not ctx.quote
        and #retries == 1, "a temporary native auction owner leaves the next lookup pending")
    for _ = 1, 2 do
        assert(#retries == 1, "only one retry per visible selection is scheduled")
        table.remove(retries, 1)()
        ctx.flush()
    end
    assert(pane:IsVisible() and ctx.quote and ctx.quote.request.jobId == second.id and #ctx.purchases == 1,
        "the next exact offer loads after both transient refusals without another click")
    ctx:settleQuote("idle", "otherSearch")
    assert(pane:IsVisible() and not ctx.quote and #retries == 1, "an interrupted lookup also gets a retry")
    table.remove(retries, 1)()
    ctx:settleQuote("ready")
    assert(pane:IsVisible() and pane.primary.action.enabled and #ctx.purchases == 1
        and pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(3),
        "the live offer becomes available after an asynchronous interruption")
    C_Timer.After = oldAfter
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, second = ctx:accept(610, 2), ctx:accept(611, 3)
    local pane = assert(ctx:open(false))
    startQuote(ctx, pane, first.id, 2)
    ctx:settleQuote("ready")
    ctx.deferConfirmation = true
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    ctx.mailKnown = false
    ctx.confirmPurchase()
    ctx.flush()
    assert(pane:IsVisible() and not ctx.quote and #ctx.purchases == 1)
    ctx.mailKnown = true
    ctx:inventoryChanged()
    assert(pane:IsVisible() and pane.itemID == 611 and ctx.quote and ctx.quote.request.jobId == second.id
        and #ctx.purchases == 1, "the next offer resumes when inventory coverage becomes available again")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local first, second = ctx:accept(610, 2), ctx:accept(611, 3)
    second.requirements[1].estimate = true
    second.requirements[1].maxUnitPrice, second.requirements[1].maxTotalPrice = nil, nil
    local pane = assert(ctx:open(false))
    startQuote(ctx, pane, first.id, 2)
    ctx:settleQuote("ready")
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane.itemID == 611 and ctx.quote and ctx.quote.request.jobId == second.id
        and #ctx.purchases == 1, "the next material with no stored price gets a read-only live offer")
    ctx.liveOffer = {quantity = 3, totalCopper = 35}
    ctx:settleQuote("ready")
    assert(pane.primary.action.enabled and pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(3)
        and #ctx.purchases == 1, "the unpriced material still needs its own click at the displayed live price")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local recipe = ctx.ns.Catalog.Get(11)
    recipe.reagents = {{itemID = 4306, quantity = 50}}
    local function preview() return ctx.ns.Logistics.Preview({recipeId = 11, quantity = 1}) end
    local first = assert(ctx.ns.Queue.Accept(preview(), preview))
    local second = assert(ctx.ns.Queue.Accept(preview(), preview))
    first.requirements[1].maxUnitPrice, second.requirements[1].maxUnitPrice = 12, 12
    local pane = assert(ctx:open(false))
    selectItem(ctx, pane, 4306)
    local request = startQuote(ctx, pane, first.id, 100).request
    assert(request.groupRevision and request.maxUnitPrice == 12 and request.maxTotalPrice == 1000,
        "an average budget of 10 can still cover 50 at 8 plus 50 at 12")
    ctx.liveOffer = {quantity = 100, totalCopper = 1000}
    buy(ctx, pane, first.id, 100, 100)
    assert(#ctx.purchases == 1 and first.requirements[1].auctionAwaiting == 50
        and second.requirements[1].auctionAwaiting == 50)
    ctx:close()
end

do
    local ctx = fixture("classic", "AuctionFrame", "TradeSkillFrame")
    ctx.prices[300], ctx.restockActive = 3, true
    local job = ctx:accept(300, 3)
    local pane = assert(ctx:open(false))
    local nextOffer = pane.primary.action
    nextOffer:Fire("OnClick")
    assert(ctx.quote and ctx.quote.quantity == 3)
    ctx:settleQuote(nil, "noOffer")
    nextOffer:Fire("OnClick")
    ctx.liveOffer = {quantity = 2, totalCopper = 10}
    ctx:settleQuote("ready")
    nextOffer:Fire("OnClick")
    assert(#ctx.purchases == 1 and ctx.purchases[1].quantity == 2 and ctx.quote and ctx.quote.quantity == 1,
        "the same button prepares the next live stack after a confirmed purchase")
    ctx.liveOffer = {quantity = 1, totalCopper = 7}
    ctx:settleQuote("ready")
    assert(nextOffer:GetText() == ctx.ns.L.shoppingBuyQuantity:format(1) and #ctx.purchases == 1)
    nextOffer:Fire("OnClick")
    assert(#ctx.purchases == 2 and job.requirements[1].auctionAwaiting == 3)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[300] = 3
    local job = ctx:accept(300, 2)
    job.requirements[1].auctionSpent = 6
    local pane = assert(ctx:open(false))
    local nextOffer = pane.primary.action
    assert(nextOffer:GetText() == ctx.ns.L.shoppingFindLiveOffer and nextOffer.enabled)
    nextOffer:Fire("OnClick")
    assert(ctx.quote and ctx.quote.explicit and #ctx.purchases == 0,
        "after reopening, a used-up cached estimate still permits an explicitly reviewed live price")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    ctx.prices[300] = 3
    local job = ctx:accept(300, 2)
    local pane = assert(ctx:open(false))
    pane.search:Fire("OnClick")
    local row = assert(visibleRow(pane, 300))
    row:Fire("OnClick")
    assert(#ctx.requests == 0 and row.action:GetText() == ctx.ns.L.shoppingFindOffer)
    row.action:Fire("OnClick")
    assert(ctx.quote and ctx.quote.request.maxTotalPrice > 6 and #ctx.requests == 1 and #ctx.purchases == 0,
        "Search then Find offer prepares the live price in a single read-only lookup")
    ctx.liveOffer = {quantity = 2, totalCopper = 9}
    ctx:settleQuote("ready")
    row.action:Fire("OnClick")
    assert(#ctx.purchases == 1 and ctx.purchases[1].totalCopper == 9
        and job.requirements[1].maxTotalPrice == 6)
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local recipe = assert(ctx.ns.Catalog.Get(11))
    recipe.reagents[#recipe.reagents + 1] = {itemID = 500, quantity = 1}
    ctx.stock[200], ctx.stock[500] = 2, 1
    ctx.ui.Refresh()
    assert(not ctx:open(true) and ctx.ui.recipeAuctionator:IsVisible())
    ctx.ui.recipeAuctionator:Fire("OnClick")
    local terms = assert(ctx.searches[1])
    assert(#terms == 4 and terms[1].searchString == "Fixture item 100" and terms[2].searchString == "Fixture item 200"
        and terms[2].quantity == 2 and terms[3].searchString == "Fixture item 500" and terms[3].quantity == 1
        and terms[4].searchString == "Fixture item 300" and terms[4].quantity == nil and #ctx.ns.Queue.GetJobs() == 0,
        "the recipe search includes the vendor reagent and prices the alternative inputs for an on-hand intermediate")
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local demand = {id = "fixture-target", itemID = 300, target = 6, ready = 0, bank = 0, covered = 6, countBank = true}
    Flux.RestockPolicy.GetDemand = function(id) if id == demand.id then return demand end end
    local function preview()
        return ctx.ns.Logistics.Preview({itemID = 300, quantity = 6, intent = "stockUpTo", demand = demand})
    end
    assert(ctx.ns.Queue.Accept(preview(), preview))
    demand.bank = 6
    local pane = ctx:open(true)
    assert((not pane or not pane:IsShown()) and #ctx.requests == 0,
        "a stock target covered by the bank must not open shopping or ask the player to collect nonexistent mail")
    ctx.ui.graphShoppingButton:Fire("OnClick")
    pane = assert(ctx.ui.auctionShopping)
    assert(pane.empty:IsShown() and #pane.entries == 0 and not pane.rows[1].action:IsShown())
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui, recipe = ctx.ui, assert(ctx.ns.Catalog.Get(11))
    local vendor = {itemID = 500, quantity = 1, slotIndex = 2}
    recipe.reagents = {{itemID = 701, quantity = 1, slotIndex = 1}, vendor}
    recipe.reagentChoices = {
        {reagents = recipe.reagents},
        {reagents = {{itemID = 702, quantity = 1, slotIndex = 1}, vendor}},
    }
    ctx.stock[701], ctx.stock[702], ctx.stock[500] = 1, 2, 4
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    local job = assert(ui.job)
    assert(#job.tasks == 2 and job.summary.output == 3 and #job.requirements == 0)
    ctx:open(true)
    ui.recipeAuctionator:Fire("OnClick")
    local function terms(index)
        local count, quantities = 0, {}
        for _, term in ipairs(assert(ctx.searches[index])) do
            count = count + 1
            assert(term.isExact and quantities[term.searchString] == nil)
            quantities[term.searchString] = term.quantity
        end
        return count, quantities
    end
    local count, quantities = terms(1)
    assert(count == 4 and quantities["Fixture item 100"] == 3 and quantities["Fixture item 701"] == 1
        and quantities["Fixture item 702"] == 2 and quantities["Fixture item 500"] == 3,
        "recipe search uses exact quantities across the selected craft batches, including the vendor material")

    assert(ctx.ns.Queue.Cancel(job.id))
    recipe.constraints = {cooldownUntil = 100}
    ui.quantity:SetText("4")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    assert(ui.preview and ui.preview.inspectionOnly and #ui.preview.tasks == 0)
    ui.recipeAuctionator:Fire("OnClick")
    count, quantities = terms(2)
    assert(quantities["Fixture item 100"] == 4
        and (quantities["Fixture item 701"] or 0) + (quantities["Fixture item 702"] or 0) == 4
        and quantities["Fixture item 500"] == 4 and #ctx.purchases == 0,
        "a cooldown recipe must search its displayed target and direct ingredients without accepting or buying")
    ctx:close()
end

local function runGroupedPackShopping(scenario)
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local recipe = ctx.ns.Catalog.Get(11)
    recipe.name, recipe.professionName = "Green Silk Pack", "Tailoring"
    recipe.reagents = {{itemID = 4306, quantity = 20}, {itemID = 4234, quantity = 3}}
    local function preview()
        return ctx.ns.Logistics.Preview({recipeId = 11, quantity = 1})
    end
    local first = assert(ctx.ns.Queue.Accept(preview(), preview))
    local second = assert(ctx.ns.Queue.Accept(preview(), preview))
    assert(ctx.ns.Queue.CanGroup(first, second))
    local pane = assert(ctx:open(false))
    assert(findItem(pane, 4306).quantity == 40 and findItem(pane, 4234).quantity == 6)
    selectItem(ctx, pane, 4306)
    assert(startQuote(ctx, pane, first.id, 40) and #ctx.purchases == 0)
    if scenario == "stale" then
        ctx:settleQuote("ready")
        local action = rowAction(pane, 4306)
        action:Fire("OnMouseDown", "LeftButton")
        assert(ctx.ns.Queue.Cancel(second.id))
        assert(ctx.ns.Queue.Accept(preview(), preview))
        ctx.flush()
        action:Fire("OnClick")
        ctx.flush()
        assert(#ctx.purchases == 0 and findItem(pane, 4306).quantity == 40,
            "replacing a group member with the same quantity invalidates a previous Buy press")
    elseif scenario == "fallback" then
        ctx:settleQuote(nil, "noOffer")
        assert(startQuote(ctx, pane, first.id, 20) and #ctx.purchases == 0,
            "a grouped offer failure falls back to the next approved individual listing")
        buy(ctx, pane, first.id, 20, 20)
        assert(findItem(pane, 4306).quantity == 20 and findItem(pane, 4306).incoming == 20,
            "only the purchased share moves to pending before another press")
    else
        buy(ctx, pane, first.id, 40, 40)
        assert(#ctx.purchases == 1 and findItem(pane, 4306).quantity == 0 and findItem(pane, 4306).incoming == 40,
            "one approved Silk Cloth offer covers both packs")
        selectItem(ctx, pane, 4234)
        buy(ctx, pane, first.id, 6, 6)
        assert(#ctx.purchases == 2 and findItem(pane, 4234).quantity == 0 and findItem(pane, 4234).incoming == 6,
            "one approved Heavy Leather offer covers both packs")
    end
    ctx:close()
end

local function runSharedMaterialShopping(legacy, fallback)
    local target, owner, profession = "forever", "AuctionHouseFrame", "ProfessionsFrame"
    if legacy then target, owner, profession = "classic", "AuctionFrame", "TradeSkillFrame" end
    local ctx = fixture(target, owner, profession)
    local firstRecipe, secondRecipe = ctx.ns.Catalog.Get(11), ctx.ns.Catalog.Get(33)
    firstRecipe.reagents = {{itemID = 4306, quantity = 20}}
    secondRecipe.reagents, secondRecipe.constraints = {{itemID = 4306, quantity = 30}}, nil
    if legacy then
        ctx:open(true)
        FluxAuctionRestock.ScanLogisticsBooks = function(_, callback)
            callback({[4306] = {itemID = 4306, complete = true, commodity = false, offers = {
                {quantity = 20, total = 160, count = 1}, {quantity = 30, total = 270, count = 1},
            }}})
            return true, "searching"
        end
    end
    local function accept(recipe, price)
        ctx.prices[4306] = price
        if legacy then
            assert(ctx.ns.Logistics.ScanAuctionPrices({recipeId = recipe.id}, function(found) assert(found) end))
        end
        local function preview() return ctx.ns.Logistics.Preview({recipeId = recipe.id, quantity = 1}) end
        return assert(ctx.ns.Queue.Accept(preview(), preview))
    end
    local first, second = accept(firstRecipe, 8), accept(secondRecipe, 9)
    assert(first.rootItemID ~= second.rootItemID and not ctx.ns.Queue.CanGroup(first, second))
    if legacy then
        assert(first.requirements[1].auctionLots[1].quantity == 20 and second.requirements[1].auctionLots[1].quantity == 30)
        assert(ctx.ui.OpenAuctionShopping(ctx.house))
    else
        assert(ctx:open(false))
    end
    local pane = ctx.ui.auctionShopping
    assert(#pane.entries == 1 and findItem(pane, 4306).quantity == 50,
        "separate finished products must share one material row")
    selectItem(ctx, pane, 4306)
    local request = startQuote(ctx, pane, first.id, 50).request
    assert(request.groupRevision and request.maxUnitPrice == 8 and request.maxTotalPrice == 400
        and request.stackSize == (legacy and 50 or nil),
        "the combined offer preserves the strictest accepted limit and any whole-lot restriction")
    if fallback then
        ctx:settleQuote("idle", "noOffer")
        local individual = startQuote(ctx, pane, first.id, 20).request
        assert(individual.stackSize == 20 and individual.stackMaxTotalPrice == 160 and not individual.groupRevision
            and findItem(pane, 4306).quantity == 50 and #ctx.purchases == 0,
            "a missing whole combined listing falls back to an approved individual lot and retains the summed row")
    else
        ctx.liveOffer, ctx.deferConfirmation = {quantity = 50, totalCopper = 399}, true
        buy(ctx, pane, first.id, 50, 50)
        assert(first.acquisition.quantity == 20 and second.acquisition.quantity == 30
            and first.acquisition.totalCopper == 159 and second.acquisition.totalCopper == 240
            and first.acquisition.attemptID == second.acquisition.attemptID,
            "one native quote journals the exact quantities and apportions every paid copper across both orders")
        ctx.confirmPurchase()
        ctx.flush()
        assert(first.requirements[1].auctionAwaiting == 20 and second.requirements[1].auctionAwaiting == 30
            and first.requirements[1].auctionSpent == 159 and second.requirements[1].auctionSpent == 240
            and findItem(pane, 4306).quantity == 0 and findItem(pane, 4306).incoming == 50)
        if legacy then
            assert(first.requirements[1].auctionLotsFilled[1] == 1 and second.requirements[1].auctionLotsFilled[1] == 1)
        end
        ctx.stock[4306] = 50
        ctx:inventoryChanged()
        assert(first.requirements[1].remaining == 0 and second.requirements[1].remaining == 0,
            "one carried delivery clears both accepted requirement shares without double counting")
    end
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui = ctx.ui
    ctx.ns.Catalog.Get(11).reagents = {{itemID = 4306, quantity = 20}}
    local second = ctx.ns.Catalog.Get(33)
    second.reagents, second.constraints = {{itemID = 4306, quantity = 30}}, nil
    ui.Refresh()
    ui.graphShoppingButton:Fire("OnClick")
    local pane = assert(ui.auctionShopping)
    assert(pane:IsVisible() and pane.empty:IsVisible() and #pane.entries == 0,
        "the main Shopping List is empty until the displayed recipe is queued")
    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    assert(ui.auctionShopping == pane and pane:IsVisible() and findItem(pane, 4306).quantity == 20)
    local page = ProfessionsFrame.CraftingPage
    page.SchematicForm.selectedID = 33
    ctx.events["Professions.RecipeSelected"](page)
    ctx.flush()
    ui.queuePlan:Fire("OnClick")
    ctx.flush()
    assert(ui.auctionShopping == pane and pane:IsVisible() and #pane.entries == 1
        and findItem(pane, 4306).quantity == 50 and #ctx.requests == 0 and #ctx.purchases == 0,
        "keeping shopping open while Queue accepts a different recipe refreshes the existing row without bidding")
    ctx:open(false)
    ctx:close()
end

runGroupedPackShopping()
runGroupedPackShopping("fallback")
runGroupedPackShopping("stale")
runSharedMaterialShopping(false)
runSharedMaterialShopping(true)
runSharedMaterialShopping(true, true)
runFallback("forever", "AuctionHouseFrame", "ProfessionsFrame")
runFallback("classic", "AuctionFrame", "TradeSkillFrame")
runWhileCrafting("forever", "AuctionHouseFrame", "ProfessionsFrame")
runWhileCrafting("classic", "AuctionFrame", "TradeSkillFrame")
runQueue("forever", "AuctionHouseFrame", "ProfessionsFrame")
runQueue("classic", "AuctionFrame", "TradeSkillFrame")
runQueue("forever", "AuctionHouseFrame", "ProfessionsFrame", "noOffer")
runQueue("classic", "AuctionFrame", "TradeSkillFrame", "overCap")
runQueue("forever", "AuctionHouseFrame", "ProfessionsFrame", "uncertain")
runQueue("classic", "AuctionFrame", "TradeSkillFrame", "budget")
print("Queue shopping opens in one window, forwards exact quantities, and limits native purchases to the active plan")

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui = ctx.ui
    ctx.ns.Catalog.Get(11).reagents = {{itemID = 300, quantity = 2}, {itemID = 500, quantity = 1}}
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    ctx:open(true)
    local requirementIndex
    for index, requirement in ipairs(ui.preview.requirements) do
        if requirement.itemID == 300 then requirementIndex = index; break end
    end
    local assignment = {itemID = 300, quantity = 6, covered = 4, remaining = 2}
    ui.preview.networkSupply = {[assert(requirementIndex)] = assignment}
    local pane = openDraftShopping(ctx)
    assert(#pane.entries == 1 and findItem(pane, 300).quantity == 2,
        "draft shopping offers only the uncovered balance of an alternate-supplied reagent")
    assignment.covered, assignment.remaining = 6, 0
    assert(visibleRow(pane, 300)):Fire("OnClick")
    assert(not findItem(pane, 300),
        "draft shopping omits materials fully assigned to an alternate")
    ctx:close()
end

for _, finish in ipairs({"cancel", "clear", "complete"}) do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local ui = ctx.ui
    ctx.ns.Catalog.Get(11).reagents = {{itemID = 300, quantity = 2}}
    ui.quantity:SetText("3")
    ui.quantity:Fire("OnEnterPressed")
    ctx.flush()
    local job = ctx:accept(610, 4)
    ctx.mail[610] = 1
    local pane = assert(ctx:open(true))
    selectItem(ctx, pane, 610)
    startQuote(ctx, pane, job.id, 3)
    ctx:settleQuote("ready")
    local row = assert(visibleRow(pane, 610))
    assert(row.incoming:GetText() == "1 incoming" and pane.budgetText:GetText() ~= ""
        and pane.primary.action.enabled and not findItem(pane, 300))

    if finish == "complete" then
        ctx.mail[610], ctx.stock[610] = 0, 4
        ctx:inventoryChanged()
        assert(job.status == "complete")
    elseif finish == "clear" then
        assert(ctx.ns.Queue.Clear())
    else
        assert(ctx.ns.Queue.Cancel(job.id))
    end
    ctx.flush()
    assert(#ctx.ns.Queue.GetOpenJobs() == 0 and ui.preview and ui.window:IsVisible(),
        "finishing the last job leaves the recipe preview selected")
    assert(pane:IsVisible() and pane.empty:IsVisible() and #pane.entries == 0
        and not row:IsVisible() and not row.entry
        and pane.budgetText:GetText() == "" and pane.status:GetText() == ""
        and not pane.primary.action:IsShown() and not pane.primary.action.enabled and not pane.search:IsShown(),
        "the empty queue clears materials, incoming, budget, quote feedback, and buying controls")
    assert(openDraftShopping(ctx) == pane and pane.previewOnly and findItem(pane, 300).quantity == 6,
        "the recipe remains available through its explicit shopping action")
    ctx:close()
end

local function runAlternateShopping(target, auctionName, professionName)
    local ctx = fixture(target, auctionName, professionName)
    _G[professionName]:Hide()
    AuctionHouseFrame, AuctionFrame = nil, nil

    local function material(key, recipient, jobID, itemID, quantity, kind)
        return {itemID = itemID, id = 1, quantity = quantity, kind = kind,
            requirement = {itemID = itemID, kind = kind}, job = {status = "queued", id = jobID, planRevision = 1},
            procurementKey = key, procurementRecipient = recipient}
    end
    local first = material("first", "Field Tailor", 800, 300, 7, "auction")
    local second = material("second", "Camp Tailor", 801, 300, 9, "auction")
    local vendor = material("vendor", "Camp Tailor", 801, 500, 2, "vendor")
    local otherVendor = material("other-vendor", "Camp Tailor", 802, 500, 2, "vendor")
    ctx.ns.Logistics.GetAuctionShoppingEntries = function(_, compareVendors)
        local entries = {first, second}
        local needs = {}
        if compareVendors then
            entries[#entries + 1], entries[#entries + 2] = vendor, otherVendor
            for _, entry in ipairs({vendor, otherVendor}) do
                needs[entry] = {toBuy = 2, vendorPreferred = true, vendorCost = 8,
                    vendorBundleSize = 1, vendorBundlePrice = 4, vendorExactQuantity = true}
            end
        end
        return entries, needs
    end
    ctx.ns.Logistics.IsAuctionShoppingEntry = function(entry) return entry.kind == "auction" end
    ctx.ns.Logistics.GetAuctionNeed = function() end
    ctx.ns.Procurement = {GetNeed = function(entry) return {toBuy = entry.quantity} end}

    SlashCmdList.FLUXLOGISTICS("shopping")
    local pane = assert(ctx.ui.auctionShopping)
    assert(pane:IsVisible() and pane.anchor == UIParent and #pane.entries == 3)
    assert(pane.rows[1].entry.quantity == 7 and pane.rows[1].recipient:GetText() == "To Field Tailor")
    assert(pane.rows[2].entry.quantity == 9 and pane.rows[2].recipient:GetText() == "To Camp Tailor")
    local vendorGroup = pane.rows[3].entry
    assert(vendorGroup.quantity == 4 and #vendorGroup.members == 2 and vendorGroup.need.vendorCost == 16
        and pane.rows[3].action:GetText() == "Vendor" and pane.rows[3].recipient:GetText() == "To Camp Tailor",
        "same-crafter vendor shortages share a shopping row and retain the individual requirements")

    pane.rows[2]:Fire("OnClick")
    ctx:inventoryChanged()
    assert(pane.group.key == "second" and pane.entry.job == second.job,
        "selecting and refreshing a material shared across alts keeps the chosen recipient")
    SlashCmdList.FLUXLOGISTICS("shopping")
    assert(not pane:IsVisible())
    assert(ctx:open(false) == pane and pane:IsVisible() and #pane.entries == 2 and pane.anchor == _G[auctionName])
    assert(ctx.ui.OpenAuctionShopping(nil, {jobId = second.job.id, id = second.id,
        itemID = second.itemID, planRevision = second.job.planRevision}))
    assert(pane.group.key == "second", "the auction entry point can focus a specific alt's requirement")
    ctx:close()
end

runAlternateShopping("forever", "AuctionHouseFrame", "ProfessionsFrame")
runAlternateShopping("classic", "AuctionFrame", "TradeSkillFrame")


local function runEmbeddedShopping(target, auctionName, professionName)
    local secure = hooksecurefunc
    hooksecurefunc = function(owner, method, callback)
        if type(owner) == "string" then owner, method, callback = _G, owner, method end
        local original = assert(owner[method])
        owner[method] = function(...)
            original(...)
            callback(...)
        end
    end
    AuctionHouseFrame, AuctionFrame = nil, nil
    local ctx = fixture(target, auctionName, professionName)
    ctx:accept(300, 6)
    local nextMaterial = ctx:accept(301, 2)
    _G[professionName]:Hide()
    local house = CreateFrame("Frame", nil, UIParent)
    local browse = CreateFrame("Frame", nil, house)
    local search = CreateFrame("EditBox", nil, house)
    house.CloseButton = CreateFrame("Button", nil, house)
    local legacy = auctionName == "AuctionFrame"
    local resets, listResets, queries = 0, 0, 0
    if legacy then
        AuctionFrameBrowse, BrowseName = browse, search
        BrowseQualitySort, BrowseScrollFrame = CreateFrame("Button", nil, browse), CreateFrame("Frame", nil, browse)
        BrowseQualitySort:SetHeight(19)
        BrowseScrollFrame:SetHeight(300)
        AuctionFrameTab1, BrowseResetButton = CreateFrame("Button", nil, house), CreateFrame("Button", nil, browse)
        function AuctionFrameTab1:Click() browse:Show() end
        AuctionFrameBrowse_Search = function() queries = queries + 1 end
        AuctionFrameBrowse_Reset = function(control)
            assert(control == BrowseResetButton, "legacy reset needs the native Reset control")
            resets = resets + 1
            search:SetText("")
        end
    else
        house.BrowseResultsFrame = browse
        house.ItemBuyFrame = CreateFrame("Frame", nil, house)
        house.ItemBuyFrame:Hide()
        house.BuyTab = {displayMode = {}}
        function house:SetDisplayMode(mode)
            browse:SetShown(mode == self.BuyTab.displayMode)
            self.ItemBuyFrame:SetShown(mode == "item")
        end
        local filter = CreateFrame("Button", nil, house)
        search.left, filter.left = 240, 578
        search:SetWidth(240)
        house.SearchBar = {SearchBox = search, FilterButton = filter}
        browse.searchStarted, house.isDisplayingFavorites = true, true
        function house:SendBrowseQuery()
            queries = queries + 1
            browse.searchStarted, self.isDisplayingFavorites = true, false
        end
        function browse:Reset()
            resets = resets + 1
            self.searchStarted = false
        end
        browse.ItemList = CreateFrame("Frame", nil, browse)
        browse.ItemList:SetHeight(340)
        function browse.ItemList:Reset() listResets = listResets + 1 end
        function house.SearchBar:StartFavoritesSearch()
            browse.searchStarted, house.isDisplayingFavorites = true, true
        end
    end
    _G[auctionName], ctx.house = house, house
    ctx.events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
    ctx.flush()
    local pane = assert(ctx.ui.auctionShopping)
    local toggle = assert(ctx.ui.GetNativeAuctionShoppingHost(house).toggle)
    local anchor = legacy and house.CloseButton or house.SearchBar.FilterButton
    assert(toggle:GetParent() == house and toggle.points.RIGHT[1] == anchor
        and toggle:GetText() == ctx.ns.L.closeAuctionShopping and toggle.strata == "DIALOG"
        and toggle:GetFrameLevel() > anchor:GetFrameLevel(), "the visible toggle sits above native artwork")
    if not legacy then
        assert(toggle:GetWidth() == 90, "the toggle fits inside Forever's search strip")
        search:SetWidth(270)
        ctx.flush()
        assert(toggle.points.RIGHT[1] == house.CloseButton, "a narrow search strip uses the title fallback")
        search:SetWidth(240)
        ctx.flush()
        assert(toggle.points.RIGHT[1] == anchor)
    end
    assert(pane:IsVisible() and pane:GetParent() == browse and pane.anchor == house
        and pane.points.TOPLEFT[1] == (legacy and BrowseQualitySort or browse.ItemList)
        and pane.points.BOTTOMRIGHT[1] == (legacy and BrowseScrollFrame or browse.ItemList),
        "embedded Shopping List anchors follow the native results columns and list")
    assert(pane.shoppingStyle == (legacy and "legacy" or "modern") and not pane.close:IsShown()
        and not pane.header:IsShown() and pane.auctionColumns:IsShown(),
        "the embedded list uses Auction House styling and the native window toggle")

    local calls, getShoppingEntries = 0, ctx.ns.Logistics.GetAuctionShoppingEntries
    ctx.ns.Logistics.GetAuctionShoppingEntries = function(...)
        calls = calls + 1
        return getShoppingEntries(...)
    end
    local width, height = UIParent:GetSize()
    local previousSelection, previousRowCount = pane.selectionKey, pane.rowCount
    local purchaseRequests = #ctx.requests
    for step = 1, 12 do
        UIParent:SetSize(width - step * 4, height)
        ctx.events.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
        ctx.events.UI_SCALE_CHANGED:Fire("OnEvent", "UI_SCALE_CHANGED")
        ctx.flush()
    end
    assert(calls == 0 and pane.rowCount == previousRowCount and pane.selectionKey == previousSelection
        and #ctx.requests == purchaseRequests, "width-only viewport changes keep Shopping entries, selection and requests")
    UIParent:SetSize(width, height)
    local list = legacy and BrowseScrollFrame or browse.ItemList
    local originalHeight = list:GetHeight()
    list:SetHeight(70)
    ctx.events.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
    ctx.flush()
    assert(calls == 1 and pane.rowCount == 1 and pane.selectionKey == previousSelection,
        "shrinking the viewport to one visible Shopping row updates pagination")
    list:SetHeight(originalHeight)
    ctx.events.UI_SCALE_CHANGED:Fire("OnEvent", "UI_SCALE_CHANGED")
    ctx.flush()
    assert(calls == 2 and pane.rowCount == previousRowCount and pane.selectionKey == previousSelection,
        "restoring the viewport restores Shopping row capacity and keeps the selected item")
    ctx.ns.Logistics.GetAuctionShoppingEntries = getShoppingEntries

    pane.rows[1]:Fire("OnClick")
    ctx.flush()
    ctx.liveOffer = {quantity = 6, totalCopper = 6}
    ctx:settleQuote("ready")
    assert(pane:IsVisible() and pane.selectionKey == 300,
        "managed offer queries must leave the embedded shopping list visible")

    local prepare = FluxAuctionRestock.PrepareLogistics
    FluxAuctionRestock.PrepareLogistics = function(request, ...)
        if request.itemID == 301 then
            -- The native results can update while Shopping prepares the next offer.
            search:SetText("managed lookup")
            if legacy then AuctionFrameBrowse_Search()
            else house:SendBrowseQuery(search:GetText()) end
            if legacy then browse.isSearching = true
            else browse.searchStarted, house.isDisplayingFavorites = true, false end
            browse:Fire("OnSizeChanged")
        end
        return prepare(request, ...)
    end
    pane.primary.action:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane:GetParent() == browse and pane.selectionKey == 301
        and ctx.quote and ctx.quote.request.jobId == nextMaterial.id
        and toggle:GetText() == ctx.ns.L.closeAuctionShopping and #ctx.purchases == 1,
        "native results updates during the next managed offer keep the embedded list open")
    FluxAuctionRestock.PrepareLogistics = prepare
    browse.isSearching, ctx.liveOffer = nil, nil
    ctx:settleQuote("ready")
    assert(pane:IsVisible() and pane.primary.action.enabled and #ctx.purchases == 1
        and pane.primary.action:GetText() == ctx.ns.L.shoppingBuyQuantity:format(legacy and 1 or 2),
        "the next offer remains available for a separate Buy click")

    browse:Hide()
    ctx.flush()
    assert(not pane:IsVisible(), "changing tabs must yield to the native tab")
    browse:Show()
    ctx.flush()
    assert(pane:IsVisible() and pane.selectionKey == 301 and pane.detail,
        "returning to an idle Buy tab must preserve the selected materials")

    ctx.mailKnown = false
    FluxAuctionRestock.PrepareLogisticsSearch = function(itemID)
        assert(itemID == 301)
        search:SetText("cloth")
        return true, "cloth"
    end
    ctx:inventoryChanged()
    rowAction(pane, 301):Fire("OnClick")
    ctx.flush()
    assert(search:GetText() == "cloth" and pane:IsVisible() and pane:GetParent() == browse
        and pane.selectionKey == 301 and pane.status:IsVisible(),
        "preparing a native search from a Shopping row keeps the same material selected in the embedded list")
    search:SetText("cloth bolt")
    ctx.flush()
    assert(pane:IsVisible() and pane:GetParent() == browse, "editing search text keeps the embedded list open")
    if legacy then
        house.left, house.top = 320, 820
        house:SetWidth(960)
    end
    if legacy then AuctionFrameBrowse_Search()
    else house:SendBrowseQuery(search:GetText()) end
    ctx.flush()
    assert(pane:IsVisible() and pane:GetParent() == UIParent and pane.selectionKey == 301
        and pane.anchorSide == (legacy and "below" or "right")
        and toggle:GetText() == ctx.ns.L.closeAuctionShopping and #ctx.purchases == 1,
        "a submitted item search reveals native results while keeping the selected Shopping row visible")
    if not legacy then
        house:SetDisplayMode("item")
        ctx.flush()
        assert(pane:IsVisible(), "opening a result keeps the Shopping List beside the native Buy view")
        house:SetDisplayMode("sell")
        ctx.flush()
        assert(not pane:IsVisible(), "the Sell view yields the Shopping List")
        house:SetDisplayMode(house.BuyTab.displayMode)
        ctx.flush()
        assert(pane:IsVisible() and pane.selectionKey == 301)
    end
    search:SetText("")
    if legacy then AuctionFrameBrowse_Reset(BrowseResetButton)
    else browse:Reset() end
    ctx.flush()
    assert(pane:IsVisible() and pane:GetParent() == browse and pane.selectionKey == 301,
        "resetting the search returns the list to its embedded layout")
    ctx.mailKnown = true
    ctx:inventoryChanged()
    if legacy then AuctionFrameBrowse_Search()
    else house:SendBrowseQuery() end
    ctx.flush()
    assert(not pane:IsVisible(), "a native category or blank search owns the results even without search text")
    if legacy then AuctionFrameBrowse_Reset(BrowseResetButton)
    else browse:Reset() end
    ctx.flush()
    assert(pane:IsVisible(), "resetting the native results should restore the shopping list")

    if not legacy then
        house.SearchBar:StartFavoritesSearch()
        ctx.flush()
        assert(not pane:IsVisible(), "explicit native Favorites should take over the results")
        browse:Reset()
        ctx.flush()
        assert(pane:IsVisible())
    end
    SlashCmdList.FLUXLOGISTICS("shopping")
    search:SetText("cloth")
    search:SetText("")
    ctx.flush()
    assert(not pane:IsVisible() and toggle:GetText() == ctx.ns.L.auctionShopping,
        "a dismissed panel should not reopen on the same visit")
    search:SetText("previous query")
    if legacy then AuctionFrameBrowse_Search() else house:SendBrowseQuery() end
    browse:Hide()
    ctx.flush()
    assert(toggle:IsVisible() and not pane:IsVisible(), "the toggle stays available from other auction tabs")
    local previousResets, previousQueries = resets, queries
    toggle:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and browse:IsVisible() and search:GetText() == ""
        and toggle:GetText() == ctx.ns.L.closeAuctionShopping and resets == previousResets + 1
        and queries == previousQueries and (legacy or listResets == 1),
        "the toggle clears the native search and returns to Buy without submitting another query")
    if not legacy then browse.searchStarted = true; browse:Fire("OnSizeChanged"); ctx.flush() end
    assert(pane:IsVisible(), "a reply to the previous search does not take over the explicitly reopened list")
    pane.purchaseKey = pane.selectionKey
    toggle:Fire("OnClick")
    ctx.flush()
    assert(not pane:IsVisible() and browse:IsVisible() and toggle:GetText() == ctx.ns.L.auctionShopping)
    browse:Hide()
    browse:Show()
    ctx.flush()
    assert(not pane:IsVisible(), "closing the list keeps it closed through tab and layout updates")
    toggle:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane.purchaseKey == pane.selectionKey,
        "opening the list again preserves an unfinished purchase selection")
    if legacy then AuctionFrameBrowse_Search() else house:SendBrowseQuery() end
    ctx.flush()
    assert(not pane:IsVisible() and toggle:GetText() == ctx.ns.L.auctionShopping,
        "a fresh native search can take over after explicitly reopening Shopping")
    ctx:close()
    hooksecurefunc = secure
    AuctionFrameBrowse, BrowseName, AuctionFrameTab1, BrowseResetButton = nil, nil, nil, nil
    BrowseQualitySort, BrowseScrollFrame = nil, nil
    AuctionFrameBrowse_Search, AuctionFrameBrowse_Reset = nil, nil
end

runEmbeddedShopping("forever", "AuctionHouseFrame", "ProfessionsFrame")
runEmbeddedShopping("classic", "AuctionFrame", "TradeSkillFrame")

local function runNativeStockpileNavigation(target, auctionName, profession)
    AuctionHouseFrame, AuctionFrame = nil, nil
    local ctx = fixture(target, auctionName, profession)
    local legacy = auctionName == "AuctionFrame"
    local house = CreateFrame("Frame", nil, UIParent)
    house:SetSize(800, 538)
    house.CloseButton = CreateFrame("Button", nil, house)
    local browse = CreateFrame("Frame", nil, house)
    local search = CreateFrame("EditBox", nil, house)
    local tab = CreateFrame("Button", nil, house)
    local sideWindow = CreateFrame("Frame", nil, UIParent)
    sideWindow:Hide()
    local opens, fallbacks, inventoryOpens = 0, 0, 0
    Flux.AccountInventory = {Open = function()
        inventoryOpens = inventoryOpens + 1
        sideWindow:Show()
        return true
    end, OpenStockpile = function(item, beside)
        assert(item == nil and beside == house, "Account Inventory receives the native Auction House as its location reference")
        opens = opens + 1
        sideWindow:Show()
        return true
    end}
    local dropdown = FluxBlizzardDropdown
    FluxBlizzardDropdown = {Create = function(owner)
        local menu = CreateFrame("Frame", nil, owner)
        menu.FluxSetText = menu.SetText
        function menu:FluxSetMenu(entries) self.menu = entries end
        return menu
    end}
    house.TitleText = house:CreateFontString()
    house.TitleText:SetText("Auction House")
    ctx.ns.Stockpile = {Open = function(item, host, release)
        assert(not item and not host and not release, "fallback opens the existing independent editor")
        fallbacks = fallbacks + 1
        return true
    end}
    if legacy then
        AuctionFrameBrowse, BrowseName, AuctionFrameTab1 = browse, search, tab
        tab:SetScript("OnClick", function() browse:Show() end)
    else
        local filter = CreateFrame("Button", nil, house)
        search.left, filter.left = 240, 578
        search:SetWidth(240)
        house.SearchBar = {SearchBox = search, FilterButton = filter}
        house.BrowseResultsFrame, house.BuyTab = browse, tab
        house.BuyTab.displayMode = {}
        function house:SetDisplayMode(mode)
            browse:SetShown(mode == self.BuyTab.displayMode)
        end
    end
    _G[auctionName], ctx.house = house, house
    _G[profession]:Hide()
    ctx.events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
    ctx.flush()
    local host = assert(ctx.ui.GetNativeAuctionShoppingHost(house))
    local labels = ctx.ns.L
    assert(host.stockpile:GetParent() == house and host.stockpileList:GetParent() == house
        and host.stockpile:IsVisible() and host.stockpileList:IsVisible() and not ctx.ui.auctionShopping
        and host.stockpile:GetText() == labels.auctionStockpile and host.stockpileList:GetText() == labels.auctionStockpileListButton
        and host.stockpile.points.TOPLEFT[1] == house and host.stockpile.points.TOPLEFT[3] == 66
        and host.stockpileList.points.LEFT[1] == host.stockpile
        and host.stockpile.points.TOPLEFT[3] + host.stockpile:GetWidth() + host.stockpileList:GetWidth() + 4
            < house:GetWidth() / 2 - house.TitleText:GetStringWidth() / 2,
        "the native launchers are available before the first purchase and leave the search controls alone")
    if not legacy then
        search:SetWidth(270)
        ctx.flush()
        assert(host.stockpileList.points.LEFT[1] == host.stockpile and host.toggle.points.RIGHT[1] == house.CloseButton,
            "the title fallback for Crafting Shopping leaves the Stockpile pair by the portrait")
        house.TitleText:SetText(("Auctionator "):rep(4))
        ctx.ui.PositionNativeAuctionShoppingToggle(house, host)
        assert(not host.stockpile:IsVisible() and host.stockpileMenu:IsVisible(),
            "a longer Auctionator tab title uses the compact menu without covering the title")
        house.TitleText:SetText("Auction House")
        ctx.ui.PositionNativeAuctionShoppingToggle(house, host)
        assert(host.stockpile:IsVisible() and not host.stockpileMenu:IsVisible())
    end

    search:SetText("Existing search")
    host.stockpileList:Fire("OnClick")
    ctx.flush()
    local pane = assert(ctx.ui.auctionShopping)
    assert(pane:IsVisible() and pane:GetParent() == UIParent and pane.scope == "stockpile"
        and pane.header:IsVisible() and pane.inventory:IsVisible() and search:GetText() == "Existing search"
        and pane.inventory:GetText() == "Flux Account Inventory"
        and pane.empty:IsVisible() and pane.empty:GetText() == labels.auctionStockpileShoppingEmpty
        and host.stockpileList:GetText() == labels.closeAuctionStockpileList
        and host.toggle:GetText() == labels.auctionShopping,
        "Stockpile opens as a movable list without resetting the native results")
    local moves = 0
    pane.StartMoving = function() moves = moves + 1 end
    pane.StopMovingOrSizing = function() moves = moves + 1 end
    pane.header:Fire("OnDragStart")
    pane:ClearAllPoints()
    pane:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -220)
    pane.header:Fire("OnDragStop")
    ctx.ui.OpenAuctionShopping(house, nil, "stockpile")
    ctx.flush()
    assert(moves == 2 and pane.points.TOPLEFT[3] == 120,
        "refresh keeps the position chosen by dragging the header")
    pane.inventory:Fire("OnClick")
    assert(inventoryOpens == 1 and sideWindow:IsVisible() and not pane:IsVisible() and house:IsVisible(),
        "Flux Account Inventory replaces only the shopping pane")
    host.stockpileList:Fire("OnClick")
    host.stockpile:Fire("OnClick")
    ctx.flush()
    assert(opens == 1 and fallbacks == 0 and not host.stockpileEditor
        and sideWindow:GetParent() == UIParent and sideWindow:IsVisible() and pane:IsVisible()
        and host.stockpile:GetText() == labels.auctionStockpile,
        "the separate Stockpile editor leaves the shopping pane open")
    host.stockpile:Fire("OnClick")
    assert(opens == 2 and sideWindow:IsVisible(), "a repeat click reuses the Account Inventory entry")
    tab:Fire("OnClick")
    assert(sideWindow:IsVisible(), "native auction tab navigation leaves the separate viewer open")

    local material = ctx:accept(301, 3)
    local normal = ctx:accept(300, 6)
    local shoppingEntries = ctx.ns.Logistics.GetAuctionShoppingEntries
    ctx.ns.Logistics.GetAuctionShoppingEntries = function(...)
        local entries, needs = shoppingEntries(...)
        for _, entry in ipairs(entries) do
            if entry.job.id == material.id then
                entry.stockpileFillPolicy = "stockpile/610/1"
            end
        end
        return entries, needs
    end
    assert(sideWindow:IsVisible() and ctx.ui.OpenAuctionShopping(house, nil, "stockpile"))
    ctx.flush()
    assert(sideWindow:IsVisible() and ctx.ui.auctionShopping == pane and pane.scope == "stockpile"
        and #pane.entries == 1 and findItem(pane, 301).quantity == 3 and not findItem(pane, 300),
        "the Stockpile editor opens the same pane with only its accepted craft material work")
    host.toggle:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane.scope == "crafting" and not pane.inventory:IsVisible() and #pane.entries == 1
        and findItem(pane, 300).entry.job == normal and not findItem(pane, 301),
        "the existing Crafting toggle switches to its own work without making a second pane")
    host.stockpileList:Fire("OnClick")
    ctx.flush()
    assert(pane:IsVisible() and pane.scope == "stockpile")
    host.stockpileList:Fire("OnClick")
    ctx.flush()
    assert(not pane:IsVisible() and #ctx.requests == 0 and #ctx.purchases == 0,
        "opening or switching lists does not prepare a quote or purchase")

    house.BuyDialog = CreateFrame("Frame", nil, house)
    host.stockpile:Fire("OnClick")
    host.stockpileList:Fire("OnClick")
    assert(opens == 2 and not pane:IsVisible(), "an open native confirmation keeps its current owner")
    house.BuyDialog:Hide()
    house:SetSize(590, 420)
    ctx.flush()
    local previousOpens = opens
    local compact = assert(host.stockpileMenu)
    local menu = compact.menu()
    assert(compact:IsVisible() and not host.stockpile:IsVisible() and not host.stockpileList:IsVisible()
        and menu[1].text == labels.auctionStockpile and menu[2].text == labels.auctionStockpileShopping)
    menu[2].func()
    assert(pane:IsVisible() and pane.scope == "stockpile", "the compact launcher exposes the same Stockpile list")
    menu[1].func()
    assert(opens == previousOpens + 1 and fallbacks == 0 and sideWindow:IsVisible() and pane:IsVisible(),
        "compact navigation uses the same side window and leaves the selected Auction House page active")
    local account = Flux.AccountInventory
    Flux.AccountInventory = nil
    menu[1].func()
    assert(fallbacks == 1 and pane:IsVisible(), "older FluxUI falls back without changing the Auction House page")
    Flux.AccountInventory = account
    house:SetSize(800, 538)
    ctx.flush()
    host.stockpile:Fire("OnClick")
    assert(sideWindow:IsVisible() and opens == previousOpens + 2)
    ctx:close()
    assert(sideWindow:IsVisible() and not pane:IsVisible(),
        "the separate viewer remains open while the Auction House closes its own shopping pane")
    if legacy then AuctionFrameBrowse, BrowseName, AuctionFrameTab1 = nil, nil, nil end
    FluxBlizzardDropdown = dropdown
end

runNativeStockpileNavigation("forever", "AuctionHouseFrame", "ProfessionsFrame")
runNativeStockpileNavigation("retail", "AuctionHouseFrame", "ProfessionsFrame")
runNativeStockpileNavigation("classic", "AuctionFrame", "TradeSkillFrame")
do
    AuctionHouseFrame, AuctionFrame = nil, nil
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    _G.ProfessionsFrame:Hide()
    local house = CreateFrame("Frame", nil, UIParent)
    house:Hide()
    house.BrowseResultsFrame = CreateFrame("Frame", nil, house)
    local search = CreateFrame("EditBox", nil, house)
    local filter = CreateFrame("Button", nil, house)
    search.left, filter.left = 240, 578
    search:SetWidth(240)
    search:SetText("existing search")
    house.SearchBar = {SearchBox = search, FilterButton = filter}
    AuctionHouseFrame, ctx.house = house, house
    ctx.events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
    ctx.flush()
    assert(not ctx.ui.auctionShopping)
    house:Show()
    ctx.flush()
    local toggle = assert(ctx.ui.GetNativeAuctionShoppingHost(house).toggle)
    assert(toggle:IsVisible() and toggle.points.RIGHT[1] == filter and not ctx.ui.auctionShopping,
        "a late native show still exposes the toggle during an active search with an empty queue")
    toggle:Fire("OnClick")
    ctx.flush()
    assert(search:GetText() == "" and ctx.ui.auctionShopping:IsVisible() and ctx.ui.auctionShopping.empty:IsVisible())
    ctx:close()
end

do
    local ctx = fixture("forever", "AuctionHouseFrame", "ProfessionsFrame")
    local itemID, otherID = 45001, 45002
    local first, second = ctx:accept(itemID, 4), ctx:accept(itemID, 4)
    local unrelated, foreign = ctx:accept(otherID, 4), ctx:accept(itemID, 4)
    local queue = ctx.ns.Queue
    local firstEntry, secondEntry = queue.GetRequirements(first)[1], queue.GetRequirements(second)[1]
    local otherEntry, foreignEntry = queue.GetRequirements(unrelated)[1], queue.GetRequirements(foreign)[1]
    foreign.characterKey = "fixture-other-character"
    for _, entry in ipairs({firstEntry, secondEntry, foreignEntry}) do
        entry.requirement.auctionAwaiting = 2
        entry.requirement.auctionMailboxBaseline, entry.requirement.auctionOwnerBaseline = 0, 0
    end
    ctx.mail[itemID] = 3

    local queueRequirements = queue.GetRequirements
    local matchSizes, reads = {}, {}
    queue.GetRequirements = function(...)
        local rows = queueRequirements(...)
        matchSizes[#matchSizes + 1] = #rows
        return rows
    end
    local readMail, readCoverage = Flux.Inventory.Mail.GetCount, FluxAuctionRestock.GetPolicyCoverage
    Flux.Inventory.Mail.GetCount = function(id)
        reads[#reads + 1] = "mail:" .. id
        return readMail(id)
    end
    FluxAuctionRestock.GetPolicyCoverage = function(rule, unit, id)
        reads[#reads + 1] = "coverage:" .. id
        return readCoverage(rule, unit, id)
    end

    local need = ctx.ns.Logistics.GetAuctionNeeds({secondEntry, otherEntry, foreignEntry, firstEntry})
    assert(need[firstEntry].pendingMail == 2 and need[secondEntry].pendingMail == 1
        and need[firstEntry].pendingIncoming == 2 and need[secondEntry].pendingIncoming == 2
        and need[otherEntry].pendingIncoming == 0 and not need[foreignEntry],
        "equal receipt baselines keep earlier job priority and exclude a foreign actor")
    assert(table.concat(reads, ",") == "mail:45001,coverage:45001,mail:45002,coverage:45002",
        "batch display keeps the current actor's first-seen provider read order")
    assert(#matchSizes == 2 and matchSizes[1] == 2 and matchSizes[2] == 1,
        "auction mail matching should project only the requested item and actor")
    queue.GetRequirements = queueRequirements
    ctx:open(false)
    ctx:close()
end

print("Shopping stays visible during item search and restores its embedded layout after reset")
