local vendorItem, auctionItem, carriedItem, bankItem, inboxItem, unrelatedItem, outputItem = 3371, 13465, 3356, 3821, 3818, 2450, 13512
local recipeID = "remote-flask"
local stockpileIdentities = {
    [carriedItem] = "item:" .. carriedItem .. ":42",
    [bankItem] = "item:" .. bankItem .. ":42",
    [inboxItem] = "item:" .. inboxItem .. ":42",
}
local now = 1730000000
GetServerTime = function() return now end
Enum = {ItemBind = {None = 0, OnEquip = 2}}
GetItemInfo = function(itemID)
    return "Item " .. itemID, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, Enum.ItemBind.None
end

local function exercise(client, interface)
    local directory, databases, bags = {}, {}, {}
    local function actor(name, faction)
        local key = name .. "-Realm"
        local row = {key = key, name = name, mailRecipient = name, realm = "Realm", client = client,
            interface = interface, region = 3, faction = faction or "Alliance", scopeVerified = true}
        directory[key], databases[key], bags[key] = row, {}, {}
        return row
    end
    local requester, crafter, shopper, foreign = actor("City"), actor("Crafter"), actor("Shopper"), actor("Foreign", "Horde")
    local active, generation = requester, 1
    local open, invoice, bankOpen, mailEvents
    local bankStock, inboxStock = {[bankItem] = 4}, {[inboxItem] = 2}
    bags[crafter.key][vendorItem], bags[crafter.key][auctionItem] = 1, 2
    bags[requester.key][carriedItem], bags[requester.key][unrelatedItem] = 2, 1
    local function count(itemID) return bags[active.key][itemID] or 0 end
    local function set(itemID, quantity)
        bags[active.key][itemID], generation = quantity, generation + 1
    end
    local fc = {state = {build = interface, clientBuild = "fixture", db = {}, ready = true}}
    local handlers = {}
    function fc:On(event, listener)
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], listener)
    end
    function fc:Emit(event, ...)
        for _, handler in ipairs(handlers[event] or {}) do handler(self, ...) end
    end

    local recipe = {id = recipeID, recipeId = recipeID, recipeID = recipeID, professionId = 171, yield = 1,
        outputItemID = outputItem, outputKind = "item", learned = true, completeness = "complete", characterKey = crafter.key,
        reagents = {{itemID = vendorItem, quantity = 3}, {itemID = auctionItem, quantity = 5},
            {itemID = carriedItem, quantity = 2}, {itemID = bankItem, quantity = 4}, {itemID = inboxItem, quantity = 2}}}
    local catalog = {recipesById = {[recipeID] = recipe}, byOutput = {[outputItem] = {recipeID}}, revision = 1}
    fc.Catalog = {Get = function(id) if active == crafter then return catalog.recipesById[id] end end,
        Snapshot = function() return active == crafter and catalog or {recipesById = {}, byOutput = {}, revision = 1} end}
    fc.NetworkRecipes = {Snapshot = function() return {revision = 1, byItem = {[outputItem] = {recipe}}} end}
    fc.InventoryAdapter = {Snapshot = function() return bags[active.key] end,
        Count = count, GetRevision = function() return "bags:" .. generation end,
        GetStatus = function() return {source = "fixture", reliable = true} end}
    local function carried(key, location, itemID)
        if key == active.key and location == "bags" then return count(itemID) end
    end
    fc.NetworkInventory = {GetCurrentActor = function() return active end,
        GetActor = function(key) return directory[key] end,
        GetItemIdentity = function(itemID, link)
            if link == stockpileIdentities[itemID] then return link end
        end,
        GetLocalPickupCount = carried, GetLiveLocationCount = carried,
        GetRequestCarriedCount = function(order)
            return carried(order.sourceKey, "bags", order.itemID)
        end,
        GetRequestSupplyLocation = function(order, remaining)
            return count(order.itemID) >= remaining and "bags" or order.sourceLocation
        end,
        ValidateLocalMailAttachment = function(selected)
            return open and active == requester and selected.index == 2 and selected.slot == 1
                and selected.count == inboxStock[inboxItem]
        end,
        FindLocalMailAttachment = function(key, itemID, needed, _, _, identity)
            if open and active.key == key and itemID == inboxItem and inboxStock[itemID] == needed then
                assert(identity == stockpileIdentities[inboxItem], "the existing pickup requests the exact profile variant")
                return {index = 2, slot = 1, count = needed, link = identity}
            end
        end,
        Snapshot = function()
            local coverage, byItem = {}, {}
            for key, items in pairs(bags) do
                local status = key == active.key and "live" or "cached"
                coverage[key] = {bags = status}
                for itemID, quantity in pairs(items) do
                    if quantity > 0 then
                        byItem[itemID] = byItem[itemID] or {}
                        local variants
                        if key == requester.key and stockpileIdentities[itemID] then
                            variants = {[stockpileIdentities[itemID]] = quantity}
                        end
                        table.insert(byItem[itemID], {characterKey = key, location = "bags", status = status,
                            available = true, transferable = true, quantity = quantity, variants = variants})
                    end
                end
            end
            local requesterStock = {bank = bankStock, mail = inboxStock}
            for location, items in pairs(requesterStock) do
                coverage[requester.key][location] = "cached"
                for itemID, quantity in pairs(items) do
                    if quantity > 0 then
                        byItem[itemID] = byItem[itemID] or {}
                        table.insert(byItem[itemID], {characterKey = requester.key, location = location,
                            status = "cached", available = true, transferable = true, quantity = quantity,
                            link = stockpileIdentities[itemID]})
                    end
                end
            end
            return {characters = {requester, crafter, shopper, foreign}, activeCharacter = active,
                coverage = coverage, byItem = byItem, ready = true, provider = "fixture", revision = generation}
        end}
    local stockpilePolicy = {enabled = true, allowCrafting = true, minimumReserve = 0}
    fc.Stockpile = {
        GetPolicy = function(itemID) if stockpileIdentities[itemID] then return stockpilePolicy end end,
        GetPolicyForItem = function(row)
            if row.identity and row.identity == stockpileIdentities[row.itemID] then return stockpilePolicy end
        end,
        AvailableForCraft = function(_, quantity) return quantity end,
    }
    local auctionQuote = {itemID = auctionItem, source = "auctionator", unit = "item", unitPrice = 30, estimate = true, age = 0}
    fc.MarketAdapter = {GetQuote = function(id) if id == auctionItem then return auctionQuote end end,
        QuoteItems = function() return {[auctionItem] = auctionQuote}, {} end}

    local draft, report, envelopes, sourceMailPickups = nil, nil, {}, 0
    MailFrame = {IsShown = function() return open end}
    SendMailFrame = MailFrame
    CreateFrame = function() return {RegisterEvent = function() end,
        SetScript = function(_, _, handler) mailEvents = handler end} end
    GetInboxNumItems = function() if active == requester and invoice then return 1, 1 end return 0, 0 end
    GetInboxHeaderInfo = function() return nil, nil, "Auction House", "Auction won", 0, 0, 30, 1 end
    GetInboxItem = function(_, slot) if invoice and slot == 1 then return "Herb", auctionItem, nil, 3 end end
    GetInboxInvoiceInfo = function() return "buyer", nil, nil, 90, 90 end
    TakeInboxItem = function(index, slot)
        assert(open and active == requester and index == 2 and slot == 1 and inboxStock[inboxItem] == 2)
        set(inboxItem, count(inboxItem) + inboxStock[inboxItem])
        inboxStock[inboxItem] = 0
        sourceMailPickups = sourceMailPickups + 1
    end
    local slots = {[vendorItem] = 1, [auctionItem] = 2, [carriedItem] = 3, [unrelatedItem] = 4,
        [bankItem] = 5, [inboxItem] = 6, [outputItem] = 7}
    local function live(itemID)
        local identity = stockpileIdentities[itemID] or "item:" .. itemID
        return {itemID = itemID, variantKey = identity, guid = active.key .. ":" .. itemID,
            bag = 0, slot = slots[itemID], count = count(itemID), locked = false,
            protected = false, transfer = "mailable"}
    end
    local function attachments(shipment)
        return shipment.attachments or {shipment}
    end
    local vendorQuote = {kind = "vendor", itemID = vendorItem, unit = "item", bundleSize = 1,
        bundlePrice = 4, unitPrice = 4, estimate = true, source = "vendor", provenance = "fixture"}
    local merchant, timers, purchaseCalls = {}, {}, 0
    local liveVendor = {kind = "vendor", itemID = vendorItem, unit = "item", bundleSize = 1,
        bundlePrice = 4, unitPrice = 4, actorKey = requester.key, qualified = true, slot = 1, offerId = "vials"}
    local bankOffer = {kind = "bank", itemID = bankItem, unit = "item", bundleSize = 1, bundlePrice = 0,
        actorKey = requester.key, qualified = true, availableUnits = 4, offerId = "bank", locationKey = "bank:1"}
    C_Timer = {After = function(delay, callback) if delay == 0 then timers[#timers + 1] = callback end end}
    GetMoney = function() return 1000 end
    Flux = {Events = {Register = function(event, listener) merchant[event] = listener end},
        Inventory = {IsBankLive = function() return bankOpen end}, RestockPolicy = {version = 1,
        GetVendorPriceEstimate = function(id) if id == vendorItem then return vendorQuote end end,
        GetActor = function() return active.key end,
        GetAcquisitions = function(id, _, requestedIdentity)
            if id == bankItem and bankOpen then
                bankOffer.requestedIdentity = requestedIdentity
                return {bankOffer}
            end
            liveVendor.actorKey = active.key
            return id == vendorItem and {liveVendor} or {}
        end,
        ExecuteAcquisition = function(offer, units, authorize)
            if offer == bankOffer then
                assert(active == requester and bankOpen and units == 4 and authorize(offer, units)
                    and offer.requestedIdentity == stockpileIdentities[bankItem])
                set(bankItem, count(bankItem) + units)
                bankStock[bankItem] = bankStock[bankItem] - units
                return true
            end
            assert((active == requester or active == shopper) and not open and offer == liveVendor and units == 2)
            assert(authorize(offer, units, 8))
            purchaseCalls = purchaseCalls + 1
            return true, nil, units
        end},
        AcquisitionCosts = {GetIdentity = function(link) return link end},
        Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = true,
        Snapshot = function()
            local items = {}
            for itemID, quantity in pairs(bags[active.key]) do
                if quantity > 0 then items[#items + 1] = live(itemID) end
            end
            return {reliable = true, source = "fixture", sourceGeneration = 1, generation = generation, items = items}
        end,
        PrepareShipment = function(shipment, items, confirm, authorize)
            local manifest = attachments(shipment)
            local finishedFill = shipment.itemID == outputItem and active == crafter and shipment.recipient == shopper.key
            assert((finishedFill or (active == requester or active == shopper) and shipment.recipient == crafter.key)
                and shipment.sender == active.key and #items == #manifest)
            local attached = {}
            for index, item in ipairs(items) do
                local member = manifest[index]
                local stack = live(member.itemID)
                assert(item.identity == stack.guid and stack.count == member.quantity
                    and authorize(stack, item, attached), "each attachment has exact live stock and authorization")
                attached[stack.guid] = true
                set(member.itemID, stack.count - member.quantity)
            end
            draft, report = shipment, confirm
            return true
        end,
        SendPreparedShipment = function(shipment)
            assert(draft.reference == shipment.reference and not envelopes[shipment.reference])
            local manifest = attachments(shipment)
            local envelope = {count = #manifest, byID = {}, sender = active.key}
            for _, member in ipairs(manifest) do envelope.byID[member.id] = member end
            envelopes[shipment.reference] = envelope
            return report(shipment.id, {kind = "sent", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity, attachmentCount = #manifest,
                exactDraft = true, recipient = shipment.recipient})
        end,
        ObserveMaterialShipment = function(shipment)
            local envelope = envelopes[shipment.reference]
            if (active ~= crafter and not (active == shopper and shipment.itemID == outputItem)) or not envelope then return end
            assert(envelope.count == #attachments(shipment) and envelope.byID[shipment.id])
            return {kind = "inbox", confirmed = true, reference = shipment.reference, itemID = shipment.itemID,
                quantity = shipment.quantity, attachmentCount = envelope.count, exactEnvelope = true,
                sender = envelope.sender, daysRemaining = 30, variant = shipment.variant}
        end,
        CollectShipment = function(shipment, _, attachment, capture, confirm)
            local envelope = assert(envelopes[shipment.reference])
            assert(envelope.count == #attachments(shipment) and envelope.byID[attachment.id])
            local before = assert(capture(shipment.id, attachment.id))
            set(shipment.itemID, count(shipment.itemID) + shipment.quantity)
            envelope.byID[attachment.id], envelope.count = nil, envelope.count - 1
            if envelope.count == 0 then envelopes[shipment.reference] = nil end
            return confirm(shipment.id, {kind = "collected", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity, sender = envelope.sender,
                markID = attachment.id, before = before})
        end,
        CollectMaterialBatch = function(shipment, _, capture, confirm)
            local envelope = assert(envelopes[shipment.reference])
            assert(envelope.count == #attachments(shipment) and shipment.itemID == vendorItem)
            local before = assert(capture(shipment.id))
            local collecting = fc.NetworkOrders.IsCollectingProcurement
            assert(collecting(vendorItem) and collecting(auctionItem)
                and not collecting(carriedItem) and not collecting(bankItem) and not collecting(inboxItem),
                "the mixed bulk pickup identifies only the paid attachments as procurement")
            set(vendorItem, count(vendorItem) + shipment.quantity)
            envelope.byID[shipment.id], envelope.count = nil, envelope.count - 1
            return confirm(shipment.id, {kind = "batch-collected", confirmed = true, reference = shipment.reference,
                sender = envelope.sender, before = before, collectedIDs = {shipment.id}})
        end,
    }}
    for _, module in ipairs({"Locale", "CraftOutput", "Planner", "Pricing", "Queue", "Network", "NetworkOrders",
        "NetworkFollowup", "Logistics", "NetworkCrafting", "Procurement", "ProcurementVendor"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", fc)
    end
    local orders, queue, procurement = fc.NetworkOrders, fc.Queue, fc.Procurement
    local function login(character)
        active.currentlyActive = false
        active, generation = character, generation + 1
        active.currentlyActive = true
        fc.state.characterKey, fc.state.char = active.key, databases[active.key]
        assert(queue.Initialize(fc.state.char))
        orders.ReconcileSupply()
        procurement.Publish()
    end
    local function byItem(entries)
        local result = {}
        for _, entry in ipairs(entries) do
            assert(not result[entry.itemID], "each item appears once in the shopping list")
            result[entry.itemID] = entry
        end
        return result
    end
    login(requester)
    fc:Emit("READY")
    local craft = assert(orders.RequestCraft(outputItem, recipeID, crafter.key, 1))
    assert(not craft.sourceQueueID and #queue.GetOpenJobs() == 0)
    local stockpileSources = {[carriedItem] = "bags", [bankItem] = "bank", [inboxItem] = "mail"}
    local stockpileOrders = {}
    for _, id in ipairs(craft.dependencyIDs or {}) do
        local supply = orders.Get(id)
        if stockpileIdentities[supply.itemID] then stockpileOrders[supply.itemID] = supply end
    end
    for itemID, location in pairs(stockpileSources) do
        local supply = assert(stockpileOrders[itemID])
        assert(supply.requestedIdentity == stockpileIdentities[itemID]
            and supply.sourceKey == requester.key and supply.sourceLocation == location,
            "an accepted crafting order requests the exact Stockpile variant from its observed location")
    end
    local reservations = orders.GetSupplyReservations()
    local bankKey = fc.Network.SupplyStockKey(requester.key, "bank", bankItem)
    local mailKey = fc.Network.SupplyStockKey(requester.key, "mail", inboxItem)
    assert(reservations[bankKey] == 4 and reservations[bankKey .. "/variant/" .. stockpileIdentities[bankItem]] == 4
        and reservations[mailKey] == 2 and reservations[mailKey .. "/variant/" .. stockpileIdentities[inboxItem]] == 2,
        "an accepted source reserves both total capacity and the exact observed variants")
    assert(orders.RequestCraft(outputItem, recipeID, crafter.key, 1).id == craft.id)
    local shopping = byItem(fc.Logistics.GetAuctionShoppingEntries())
    assert(shopping[vendorItem] and shopping[vendorItem].kind == "vendor" and shopping[vendorItem].quantity == 2
        and shopping[vendorItem].procurementRecipient == crafter.name and shopping[auctionItem]
        and shopping[auctionItem].kind == "auction" and shopping[auctionItem].quantity == 3
        and shopping[auctionItem].procurementRecipient == crafter.name,
        "the requester sees just the crafter's vendor and AH shortages before the crafter logs in")
    local entries = byItem(procurement.GetEntries())
    local auctionReceipt = assert(procurement.Begin(entries[auctionItem], "auction", 3, 90, 0))
    assert(procurement.Confirm(entries[auctionItem], auctionReceipt, {attemptID = 8, quantity = 3, totalCopper = 90}))
    assert(procurement.GetIncoming({})[auctionItem] == 3 and not procurement.GetIncoming({}, true)[auctionItem],
        "a paid auction receipt is tracked while its mailbox prompt waits for the craft's vendor shortage")
    local followup = fc.NetworkFollowup
    local vendorStage = assert(fc.ProcurementVendor.GetStage())
    local bankAction = assert(followup.GetAction())
    assert(vendorStage.beforeNetworkMail and vendorStage.items[vendorItem] == 2
        and not vendorStage.canBuy and bankAction.phase == "retrieve-bank" and bankAction.itemID == bankItem,
        "the requester is guided to buy the missing vendor reagent before mailing ready supplies")
    open = true
    assert(not followup.AutoStageAtMailbox() and not draft and not next(envelopes) and count(carriedItem) == 2,
        "opening a mailbox early must not send the other reagent for the same craft")
    open = false

    login(foreign)
    assert(#procurement.GetEntries() == 0 and not fc.ProcurementVendor.GetStage(),
        "vendor priority and purchase requirements cannot cross a faction scope")
    login(shopper)
    local shopperStage = assert(fc.ProcurementVendor.GetStage())
    assert(shopperStage.beforeNetworkMail and shopperStage.items[vendorItem] == 2
        and byItem(procurement.GetEntries())[vendorItem].procurementRecipient == crafter.name,
        "an eligible noncrafter sees the original request's vendor priority and recipient")
    login(crafter)
    assert(not orders.QueueCraft(craft.id) and not orders.Get(craft.id).sourceQueueID and #queue.GetOpenJobs() == 0,
        "unbought materials must block local queue acceptance")
    assert(byItem(procurement.GetEntries())[vendorItem], "the assigned crafter can also shop for the same requirement")
    local crafterStage = assert(fc.ProcurementVendor.GetStage())
    assert(crafterStage.beforeNetworkMail and crafterStage.items[vendorItem] == 2,
        "the assigned crafter also sees vendor priority when logging in after the requester")
    local unrelated = assert(orders.Create({kind = "item", itemID = unrelatedItem, quantity = 1,
        requesterKey = crafter.key, sourceKey = requester.key}))
    login(requester)
    open = true
    assert(followup.AutoStageAtMailbox() and orders.Get(unrelated.id).status == "sent"
        and count(carriedItem) == 2 and draft.itemID == unrelatedItem,
        "buying requirements for one craft must leave an independent request free to send")
    login(crafter)
    assert(assert(followup.GetAction()).orderID == unrelated.id,
        "vendor priority does not hide an unrelated tracked delivery from the crafter")
    local ledger = fc.state.db.networkOrders.worlds[orders.GetScope(crafter)].orders
    -- Simulate an already-sent parcel that belongs to a craft still waiting for its vendor reagent.
    ledger[unrelated.id].chainRootID = craft.id
    local pending = followup.GetAction()
    assert((not pending or pending.orderID ~= unrelated.id) and not followup.AutoCollectAtMailbox()
        and orders.Get(unrelated.id).status == "sent" and count(unrelatedItem) == 0,
        "the crafter waits to auto-collect an existing shipment for the craft until after vendor purchasing")
    ledger[unrelated.id].chainRootID = nil
    open = false
    login(requester)
    merchant.MERCHANT_SHOW()
    local queued = timers
    timers = {}
    for _, run in ipairs(queued) do run() end
    local nextAction = followup.GetAction()
    assert(purchaseCalls == 1 and count(vendorItem) == 0
        and (not nextAction or nextAction.orderID == unrelated.id or nextAction.phase == "retrieve-bank"),
        "the matching merchant auto-buys only the missing quantity and waits for carried proof")
    set(vendorItem, 2)
    merchant.BAG_UPDATE_DELAYED()
    merchant.MERCHANT_CLOSED()
    bankAction = assert(followup.GetAction())
    assert(not fc.ProcurementVendor.GetStage() and bankAction.phase == "retrieve-bank" and bankAction.itemID == bankItem,
        "after the vendor purchase, the sender is guided to bring the same recipient's bank stock")
    bankOpen = true
    assert(bankAction.phase == "retrieve-bank" and followup.Click(bankAction) and count(bankItem) == 4,
        "bank materials are withdrawn into the sender's bags before the shipment")
    bankOpen = false
    assert(assert(followup.GetAction()).phase == "open-mailbox", "the mailbox follows the bank withdrawal")
    assert(procurement.GetIncoming({}, true)[auctionItem] == 3 and not procurement.GetNeed(entries[auctionItem]),
        "the vendor confirmation releases the paid auction pickup without another purchase")
    open, invoice = true, true
    mailEvents(nil, "MAIL_INBOX_UPDATE")
    followup.AutoStageAtMailbox()
    assert(count(vendorItem) == 2 and count(carriedItem) == 2 and count(bankItem) == 4,
        "the visible purchased attachment joins the ready supplies before sending")
    set(auctionItem, 3)
    mailEvents(nil, "BAG_UPDATE_DELAYED")
    assert(procurement.GetIncoming({})[auctionItem] == 3,
        "only exact invoice removal together with carried proof completes a purchase")
    invoice = false
    mailEvents(nil, "MAIL_INBOX_UPDATE")
    assert(not procurement.GetIncoming({})[auctionItem])
    for _ = 1, 4 do followup.AutoStageAtMailbox() end
    assert(sourceMailPickups == 1, "the sender collects the exact stored mailbox attachment before shipping")

    local shipments, references = {}, {}
    for reference, envelope in pairs(envelopes) do
        for _, attachment in pairs(envelope.byID) do
            shipments[attachment.itemID], references[attachment.itemID] = attachment, reference
        end
    end
    for itemID, identity in pairs(stockpileIdentities) do
        assert(shipments[itemID] and shipments[itemID].variant == identity,
            "the tracked native shipment retains each accepted Stockpile material identity")
    end
    assert(shipments[vendorItem] and shipments[vendorItem].quantity == 2 and shipments[auctionItem]
        and shipments[auctionItem].quantity == 3 and shipments[carriedItem] and shipments[carriedItem].quantity == 2
        and shipments[bankItem] and shipments[bankItem].quantity == 4
        and shipments[inboxItem] and shipments[inboxItem].quantity == 2,
        "purchased, carried, bank and mailbox materials route to the crafter in exact amounts")
    assert(references[vendorItem] == references[auctionItem] and references[vendorItem] == references[carriedItem]
        and references[vendorItem] == references[bankItem] and references[vendorItem] == references[inboxItem]
        and references[vendorItem] ~= references[unrelatedItem],
        "all five origins use one envelope for the craft")
    login(crafter)
    assert(not orders.Get(craft.id).sourceQueueID and not orders.GetReceivedCraftStock(craft.id),
        "shipping does not count as a carried Stockpile receipt")
    pending = assert(fc.NetworkFollowup.GetAction())
    assert(pending.workflowStage == "prerequisite" and pending.actorKey == crafter.key
        and (pending.phase == "collect-mail" or pending.phase == "check-mail"),
        "purchased deliveries are a required next step for the crafter")
    assert(orders.CollectMailBatch(shipments[vendorItem].id))
    assert(not orders.Get(craft.id).sourceQueueID, "one collected shipment cannot unlock two requirements")
    assert(orders.CollectMail(shipments[auctionItem].id))
    assert(not orders.Get(craft.id).sourceQueueID, "paid receipts cannot unlock a missing carried reagent")
    assert(orders.CollectMail(shipments[carriedItem].id))
    assert(orders.CollectMail(shipments[bankItem].id))
    local receipts = assert(orders.GetReceivedCraftStock(craft.id))
    assert(receipts[carriedItem][stockpileIdentities[carriedItem]] == 2
        and receipts[bankItem][stockpileIdentities[bankItem]] == 4 and not receipts[inboxItem]
        and not receipts[vendorItem], "only carried exact dependencies can release their original Stockpile holds")
    assert(not orders.Get(craft.id).sourceQueueID, "picking up part of the shared envelope leaves the craft blocked")
    assert(orders.CollectMail(shipments[inboxItem].id))
    assert(orders.CollectMail(unrelated.id))
    orders.ReconcileSupply()
    local job = assert(queue.GetJob(assert(orders.Get(craft.id).sourceQueueID)))
    assert(job.goal.networkOrderID == craft.id and #queue.GetRequirements(job) == 0
        and count(vendorItem) == 3 and count(auctionItem) == 5 and count(carriedItem) == 2
        and count(bankItem) == 4 and count(inboxItem) == 2,
        "verified receipts release the crafter's original request and leave no duplicate purchase")
    login(requester)
    assert(#procurement.GetEntries() == 0)
    local canceled = assert(orders.RequestCraft(outputItem, recipeID, crafter.key, 2))
    assert(canceled.id ~= craft.id and next(byItem(procurement.GetEntries())))
    assert(orders.Cancel(canceled.id) and #procurement.GetEntries() == 0,
        "canceling a pending remote craft clears its related Shopping entries")

    login(crafter)
    assert(queue.Cancel(job.id))
    set(vendorItem, 1)
    open = false
    followup.AutoStageAtMailbox(true)
    login(requester)
    local boughtOnAlt = assert(orders.RequestCraft(outputItem, recipeID, crafter.key, 1))
    login(shopper)
    assert(assert(fc.ProcurementVendor.GetStage()).beforeNetworkMail,
        "the noncrafter can take over a vendor-only requirement after another character orders the craft")
    merchant.MERCHANT_SHOW()
    queued, timers = timers, {}
    for _, run in ipairs(queued) do run() end
    assert(purchaseCalls == 2 and count(vendorItem) == 0)
    local issuedStage = assert(fc.ProcurementVendor.GetStage())
    assert(issuedStage.beforeNetworkMail and issuedStage.items[vendorItem] == 2 and not issuedStage.canBuy,
        "the purchasing character still waits for bag proof before mailing")
    merchant.MERCHANT_CLOSED()
    login(requester)
    local vendorPending = byItem(procurement.GetEntries())[vendorItem]
    assert(not fc.ProcurementVendor.GetStage() and (not vendorPending or vendorPending.quantity == 0),
        "an issued vendor purchase prevents a second character from buying that requirement")
    login(shopper)
    set(vendorItem, 2)
    merchant.BAG_UPDATE_DELAYED()
    assert(not fc.ProcurementVendor.GetStage() and assert(followup.GetAction()).phase == "open-mailbox",
        "verified stock releases the noncrafter's outgoing mail step")
    login(requester)
    vendorPending = byItem(procurement.GetEntries())[vendorItem]
    assert(not fc.ProcurementVendor.GetStage() and (not vendorPending or vendorPending.quantity == 0),
        "the requester cannot buy a requirement that the noncrafter already purchased")
    login(shopper)
    open = true
    assert(followup.AutoStageAtMailbox() and draft.sender == shopper.key and draft.itemID == vendorItem
        and draft.quantity == 2, "the noncrafter mails the exact vendor supply to the assigned crafter")
    login(crafter)
    assert(not orders.Get(boughtOnAlt.id).sourceQueueID and orders.CollectMail(draft.id))
    orders.ReconcileSupply()
    local altJob = assert(queue.GetJob(assert(orders.Get(boughtOnAlt.id).sourceQueueID)))
    assert(#queue.GetRequirements(altJob) == 0 and count(vendorItem) == 3)
    assert(queue.Cancel(altJob.id))
    set(vendorItem, 1)
    open = false
    followup.AutoStageAtMailbox(true)
    login(requester)
    local localPurchase = assert(orders.RequestCraft(outputItem, recipeID, crafter.key, 1))
    assert(localPurchase.id ~= craft.id)
    login(crafter)
    entries = byItem(procurement.GetEntries())
    assert(entries[vendorItem] and not entries[auctionItem])
    local vendorReceipt = assert(procurement.Begin(entries[vendorItem], "vendor", 2, 8, 1))
    set(vendorItem, 3)
    assert(procurement.Confirm(entries[vendorItem], vendorReceipt))
    local nextJob = assert(queue.GetJob(assert(orders.Get(localPurchase.id).sourceQueueID)))
    assert(nextJob.goal.networkOrderID == localPurchase.id and #queue.GetRequirements(nextJob) == 0
        and not next(envelopes), "the crafter's own purchase fulfills the request directly without any mail")

    if client ~= "forever" then return end
    assert(queue.Cancel(nextJob.id))
    set(vendorItem, 1)
    local output = "item:" .. outputItem
    recipe.outputLink = output
    recipe.reagents = {{itemID = vendorItem, quantity = 1}}
    fc.Network.Invalidate()
    local name = {id = "stockpiler", key = shopper.key, name = shopper.name}
    Flux.AccountInventory = {
        Snapshot = function()
            local items = {}
            for owner, inventory in pairs(bags) do
                local quantity = inventory[outputItem] or 0
                if quantity > 0 then
                    items[#items + 1] = {itemID = outputItem, identity = output, link = output,
                        owner = owner == shopper.key and name.id or owner, source = "bags", quantity = quantity}
                end
            end
            return {characters = {name}, items = items}
        end,
        GetAssignedStorageDestination = function() return name, "stockpile" end,
    }
    Flux.AcquisitionCosts.GetSummary = function() end
    fc.NetworkInventory.GetItemIdentity = function(itemID, link)
        if link == "item:" .. itemID or link == stockpileIdentities[itemID] then return link end
    end
    SlashCmdList = {}
    assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", fc)
    local stockpile = fc.Stockpile
    login(requester)
    assert(stockpile.SetPolicy(outputItem, {target = 4, link = "item:" .. outputItem .. ":42", hardCap = 4}))
    local preview, reason = stockpile.GetCraftFill(stockpile.GetPolicy(outputItem))
    assert(not preview and reason == "no-recipe", "a sibling output cannot become a craftable Stockpile fill")
    assert(stockpile.SetPolicy(outputItem, {target = 4, link = output, hardCap = 2, countIncoming = false}))
    preview, reason = stockpile.GetCraftFill(stockpile.GetPolicy(outputItem))
    assert(not preview and reason == "budget" and not orders.GetStockpileCraftFill(outputItem))
    assert(stockpile.SetPolicy(outputItem, {target = 4, link = output, hardCap = 4, countIncoming = false}))
    local policy = stockpile.GetPolicy(outputItem)
    recipe.cooldownLimited = true
    preview, reason = stockpile.GetCraftFill(policy)
    assert(not preview and reason == "unavailable", "a known but unavailable recipe cannot fall back to buying")
    recipe.cooldownLimited = nil
    preview = assert(stockpile.GetCraftFill(policy))
    assert(preview.quantity == 4 and preview.crafterKey == crafter.key and preview.destinationKey == shopper.key
        and preview.copper == 12 and #preview.materials == 1 and preview.materials[1].quantity == 3)
    assert(not orders.GetStockpileCraftFill(outputItem), "reviewing does not create an order")
    login(crafter)
    set(vendorItem, 2)
    login(requester)
    assert(not stockpile.QueueCraftFill(policy, preview) and not orders.GetStockpileCraftFill(outputItem),
        "a changed ingredient allocation invalidates an old approval without writing any orders")
    login(crafter)
    set(vendorItem, 1)
    login(requester)
    local filled = assert(stockpile.QueueCraftFill(policy, assert(stockpile.GetCraftFill(policy))))
    assert(filled.sourceKey == crafter.key and filled.requesterKey == shopper.key and filled.requestedIdentity == output
        and filled.stockpileFillPolicy == preview.policyKey and filled.stockpileApprover == requester.key)
    assert(not stockpile.QueueCraftFill(policy, preview) and stockpile.GetFacts(policy).need == 0,
        "an outstanding exact fill covers the target even when incoming stock is ignored")
    local reloaded = {state = fc.state, NetworkInventory = fc.NetworkInventory}
    assert(loadfile("FluxCraft/NetworkOrders.lua"))("FluxLogistics", reloaded)
    assert(reloaded.NetworkOrders.GetStockpileCraftFill(outputItem, output).id == filled.id,
        "the canonical saved order retains the fill identity and exclusion across addon reload")
    local child = assert(orders.GetCraftPurchases()[1])
    assert(child.stockpileFillPolicy == preview.policyKey and child.chainRootID == filled.id
        and child.stockpileFillQuantity == filled.quantity and child.requesterKey == crafter.key
        and child.quantity == 3 and child.requirement.maxTotalPrice == 12)
    login(requester)
    entries = byItem(procurement.GetEntries())
    local offer = assert(entries[vendorItem])
    local need = assert(procurement.GetNeed(offer))
    assert(need.stockpileSpendingLimit == 12 and need.stockpilePriceRevision == preview.priceRevision)
    assert(stockpile.SetPriceCap(policy, 2))
    need = assert(procurement.GetNeed(offer))
    assert(need.stockpileSpendingLimit == 8 and need.stockpilePriceRevision ~= preview.priceRevision
        and not procurement.Begin(offer, "vendor", 3, 12, 0)
        and orders.GetStockpileCraftFill(outputItem, output).id == filled.id,
        "lowering the price affects the already approved fill without replacing it")
    policy = stockpile.GetPolicy(outputItem)
    assert(stockpile.SetPriceCap(policy, 10))
    policy = stockpile.GetPolicy(outputItem)
    assert(procurement.GetNeed(offer).stockpileSpendingLimit == 12,
        "raising the price does not raise an already approved ingredient ceiling")
    local accepted = assert(procurement.Begin(offer, "vendor", 3, 12, 0))
    set(vendorItem, 3)
    assert(procurement.Confirm(offer, accepted))
    open = true
    assert(followup.AutoStageAtMailbox() and draft.itemID == vendorItem and draft.quantity == 3
        and draft.sender == requester.key and draft.recipient == crafter.key,
        "the buyer uses the tracked mailbox owner to send approved ingredients to the assigned crafter")
    login(crafter)
    assert(orders.CollectMail(draft.id))
    local actual = assert(queue.GetJob(assert(orders.Get(filled.id).sourceQueueID)))
    assert(actual.goal.networkOrderID == filled.id and #queue.GetRequirements(actual) == 0)
    local task = assert(actual.tasks[1])
    task.completedExecutions, task.remainingExecutions, actual.status = task.executions, 0, "complete"
    set(vendorItem, 0)
    set(outputItem, 4)
    orders.ReconcileSupply()
    assert(orders.Get(filled.id).status == "ready" and orders.GetStockpileCraftFill(outputItem).outstanding == 0)
    assert(not stockpile.QueueCraftFill(policy, preview), "a ready fill remains exclusive before native mailing")
    open = true
    local readyDraft = assert(orders.PrepareTrackedMail(filled.id))
    assert(draft.recipient == shopper.key and draft.variant == output)
    assert(orders.SendPreparedMail(filled.id, readyDraft.mail.reference))
    login(shopper)
    assert(orders.CollectMail(filled.id))
    assert(orders.Get(filled.id).status == "complete" and not orders.GetStockpileCraftFill(outputItem)
        and count(outputItem) == 4 and stockpile.GetFacts(policy).need == 0,
        "the preferred Stockpiler receives the four verified finished items directly")
    local purchaseDelivery = orders.HasActiveStockpilePurchaseDelivery
    orders.HasActiveStockpilePurchaseDelivery = function(itemID, identity) return itemID == outputItem and identity == output end
    set(outputItem, 0)
    local after, why = stockpile.GetCraftFill(policy)
    assert(not after and why == "pending" and stockpile.GetFacts(policy).need == 4,
        "the direct paid route blocks a duplicate without counting its item twice")
    orders.HasActiveStockpilePurchaseDelivery = purchaseDelivery
end

for client, interface in pairs({retail = 120107, forever = 16001, classic = 50504, anniversary = 20506, era = 11509}) do
    exercise(client, interface)
end
print("Account craft requests buy vendor shortages before mailing and route vendor and AH materials to the crafter")
