local actors = {
    crafter = {key = "crafter", name = "Field Tailor", world = "same"},
    shopper = {key = "shopper", name = "City Buyer", world = "same"},
    second = {key = "second", name = "Other City Buyer", world = "same"},
    foreign = {key = "foreign", world = "different"},
}
local active, carried, parcels, callbacks = "crafter", {}, {}, {}
local FC = {state = {ready = true, characterKey = active, build = 16001, db = {}}}
function FC:On(event, callback)
    callbacks[event] = callbacks[event] or {}
    table.insert(callbacks[event], callback)
end
function FC:Emit(event, ...)
    for _, callback in ipairs(callbacks[event] or {}) do callback(self, ...) end
end

FC.NetworkInventory = {
    GetActor = function(key) return actors[key] end,
    GetCurrentActor = function()
        local actor = actors[active]
        actor.currentlyActive = true
        return actor
    end,
    GetLiveLocationCount = function(key, location, itemID)
        assert(key == active and location == "bags")
        return carried[active] and carried[active][itemID] or 0
    end,
}
local job = {id = 5, characterKey = "crafter", build = "16001", rootRecipeId = 30, planRevision = 44,
    status = "queued", goal = {autoBuyVendor = true}, requirements = {
        {kind = "auction", itemID = 100, quantity = 10, maxUnitPrice = 110, maxTotalPrice = 1000,
            auctionLots = {{quantity = 4, total = 400, count = 1}, {quantity = 6, total = 600, count = 1}}},
        {kind = "vendor", itemID = 200, quantity = 5, remaining = 3, maxUnitPrice = 2,
            offer = {bundleSize = 5, bundlePrice = 10}},
        {kind = "bank", itemID = 300, quantity = 1},
    }}
local reserved = {}
FC.Queue = {
    GetOpenJobs = function() return active == "crafter" and {job} or {} end,
    IsClearing = function(candidate) return candidate.clearRequested end,
    AcquisitionRemaining = function(_, request) return request.remaining or request.quantity end,
    AvailableCount = function(itemID, count) return math.max(0, count - (reserved[itemID] or 0)) end,
}
FC.NetworkOrders = {
    GetScope = function(actor) return actor.world end,
    SameWorld = function(a, b) return b and a.world == b.world end,
    GetLinkedSupply = function(id, req, key)
        assert(id == job.id)
        local result = {}
        for _, parcel in ipairs(parcels) do
            if parcel.requirementID == req and parcel.pendingSupplyQuantity > 0 then
                assert((key or active) == parcel.recipientKey)
                result[#result + 1] = parcel
            end
        end
        return result
    end,
    CreateProcurementTransfer = function(data)
        assert(FC.Procurement.ValidateTransfer(data))
        assert(data.recipientKey == "crafter" and data.jobID == job.id)
        local row = {id = #parcels + 1, itemID = data.itemID, quantity = data.quantity, recipientKey = data.recipientKey,
            requirementID = data.requirementID, procurementReceiptID = data.receiptID,
            pendingSupplyQuantity = data.quantity}
        parcels[#parcels + 1] = row
        return row
    end,
}
local sends = 0
FC.NetworkFollowup = {AutoStageAtMailbox = function() sends = sends + 1 end}
local mailHandler
CreateFrame = function()
    return {
        RegisterEvent = function() end,
        SetScript = function(_, _, callback) mailHandler = callback end,
    }
end
local mailHooks, inboxCount = {}
TakeInboxItem = function() end
AutoLootMailItem = function() end
hooksecurefunc = function(target, method, callback)
    if type(target) == "table" then
        local original = assert(target[method])
        target[method] = function(...)
            original(...)
            callback(...)
        end
    else
        assert(target == "TakeInboxItem" or target == "AutoLootMailItem")
        mailHooks[target] = method
    end
end
local clock = 1730000000
GetServerTime = function() return clock end
GetInboxNumItems = function() return inboxCount or 0, inboxCount or 0 end
GetInboxItem = function(index, slot)
    if inboxCount and index <= inboxCount and slot == 1 then return "Cloth", 100, nil, 4 end
end
GetInboxInvoiceInfo = function() return "buyer", nil, nil, 25, 400 end
GetInboxHeaderInfo = function() return nil, nil, nil, nil, 0, 0, 30, 1 end
assert(loadfile("FluxCraft/Pricing.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Procurement.lua"))("FluxLogistics", FC)
FC.Queue.GetRequirements = function() return {} end
FC.Queue.GetReleasedAuctionJobs = FC.Queue.GetRequirements
FC.Queue.GetJobs = FC.Queue.GetOpenJobs
FC.Queue.GetAcquisitionJobs = FC.Queue.GetOpenJobs
FC.InventoryAdapter = {GetStatus = function() return {reliable = true, source = "fixture"} end}
FC.Execution = {IsBusy = function() return false end}
GetMoney = function() return 10000 end
local pickupCalls = 0
local simulateActiveWorker, pickupInFlight, restockInboxReady
Flux = {
    Inventory = {GetSnapshotGeneration = function() return 1 end, Mail = {
        HasObservedInbox = function() return true end,
        GetObservedCount = function() return 0 end,
        GetCount = function() return 0 end,
    }},
    Mail = {
        GetJobGroup = function() return pickupInFlight and "Restock" end,
        OnJobStateChanged = function(running) pickupInFlight = running end,
        TakeRestockItems = function(companion)
            assert(companion and not pickupInFlight, "a pickup request must leave active mail work alone")
            if simulateActiveWorker and not restockInboxReady then return false end
            pickupCalls = pickupCalls + 1
            if simulateActiveWorker then Flux.Mail.OnJobStateChanged(true, "Restock") end
            return true
        end,
    },
}
local prepared
local logisticsProvider, pendingMail
local function execute(request, units, authorize, observe)
    assert(prepared == request.planRevision and request.actorKey == FC.state.characterKey)
    assert(request.jobId ~= job.id and units == 4)
    assert(not authorize(request, units, 401), "the approved whole-lot price must hold at dispatch")
    assert(authorize(request, units, 400))
    local receipt = {jobId = request.jobId, id = request.id, planRevision = request.planRevision,
        itemID = request.itemID, attemptID = 9, quantity = units, totalCopper = 400}
    observe("submitted", receipt)
    observe("confirmed", receipt)
    return true
end
FluxAuctionRestock = {
    GetPolicyCoverage = function() return 0 end,
    Followup = {
        RegisterLogisticsCraft = function(provider) logisticsProvider = provider; return true end,
        Refresh = function() end,
        RefreshLogistics = function() pendingMail = logisticsProvider.GetIncoming() end,
    },
    PrepareLogistics = function(request, units, authorize, observe, explicit)
        assert(explicit and request.stackSize == 4 and units == 4 and authorize(request, units))
        prepared = request.planRevision
        observe("state", request)
        return true
    end,
    ExecuteLogistics = execute,
}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Logistics.lua"))("FluxLogistics", FC)

FC:Emit("READY")
local P = FC.Procurement
local function login(key)
    active, FC.state.characterKey = key, key
    P.Publish()
end
assert(#P.GetEntries() == 0, "the original character keeps its usual queue")
login("foreign")
assert(#P.GetEntries() == 0, "a different world must not see or buy these materials")
login("shopper")
local entries = P.GetEntries()
assert(#entries == 2 and entries[1].procurementRecipient == "Field Tailor")
local auction, vendor = entries[1], entries[2]
assert(P.GetNeed(auction).toBuy == 10 and P.GetNeed(vendor).vendorOrderQuantity == 5)
assert(not P.Begin(auction, "auction", 4, 401, 0, 1), "an accepted lot's budget is binding")
local purchased = assert(P.Begin(auction, "auction", 4, 400, 0, 1))
assert(not P.GetNeed(auction), "an unresolved attempt must block the same row")
local unpaid = P.GetEntries()[1]
assert(unpaid.procurementIssued == 4 and unpaid.procurementIncoming == 0,
    "an in-progress remote purchase is visible without being called incoming")
assert(not P.Confirm(auction, purchased, {attemptID = 7, quantity = 5, totalCopper = 400}))
P.Fail(auction, purchased)
local logistics = FC.Logistics
local shopping = logistics.GetAuctionShoppingEntries()
assert(#shopping == 2 and shopping[1].procurementRecipient == "Field Tailor" and shopping[1].itemID == 100
    and shopping[2].itemID == 200 and logistics.GetAuctionNeed(shopping[2]).vendorPreferred,
    "the buying alt can see both the auction shortage and the separate merchant requirement")
local strictNeed = assert(logistics.GetAuctionNeed(shopping[1]))
assert(not logistics.CanReviewAuctionPrice(shopping[1], strictNeed)
    and not logistics.PrepareAuction(shopping[1], 4, true, true),
    "a previously priced whole lot must keep its accepted limit")
assert(logistics.PrepareAuction(shopping[1], 4, true))
assert(logistics.BuyAuction(shopping[1], 4, {quantity = 4, totalCopper = 400}))

assert(P.GetIncoming({})[100] == 4 and #parcels == 0)
local updatedAuction = P.GetEntries()[1]
assert(updatedAuction.procurementIssued == 0 and updatedAuction.procurementIncoming == 4
    and P.GetNeed(updatedAuction).toBuy == 6, "only the verified receipt reduces the remote balance")
login("second")
assert(P.GetNeed(P.GetEntries()[1]).toBuy == 6, "a second alt should see only the balance")
login("shopper")
assert(P.GetEntries()[1].requirement.auctionLotsFilled[1] == 1)
local vendorReceipt = assert(P.Begin(vendor, "vendor", 5, 10, 0))
assert(not P.Confirm(vendor, vendorReceipt), "vendor authorization cannot substitute for carried stock")
carried.shopper = {[200] = 5}
assert(P.Confirm(vendor, vendorReceipt))
assert(#parcels == 1 and parcels[1].quantity == 3 and sends == 1,
    "buy one native bundle but route only the unmet quantity")
carried.shopper[100] = 4
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 1, "a generic bag change cannot verify an auction purchase's delivery")
inboxCount = 2
MailFrame = {IsShown = function() return true end}
mailHooks.TakeInboxItem(1, 1)
carried.shopper[100] = 8
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 1 and pickupCalls == 1, "pickup starts once and cannot credit a still-present attachment")
inboxCount = 1
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 2 and parcels[2].quantity == 4 and sends == 2 and P.GetIncoming({})[100] == nil)
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 2, "a second mailbox update cannot resend a confirmed purchase")
mailHandler(nil, "MAIL_CLOSED")
MailFrame = nil
login("crafter")
local pending, paid = P.Pending(job, 1, parcels)
assert(pending == 0 and paid == 400, "linked parcels and the acquisition must not reserve twice")
parcels[2].pendingSupplyQuantity = 0
job.requirements[1].remaining = 6
P.Publish()
login("second")
local updated = P.GetEntries()[1]
assert(updated.quantity == 6 and P.GetNeed(updated).maxTotalPrice == 600)
local failed = assert(P.Begin(updated, "auction", 6, 600, 0, 2))
P.Fail(updated, failed)
assert(P.GetNeed(updated).toBuy == 6 and P.GetNeed(updated).maxTotalPrice == 600)
login("crafter")
job.status = "cancelled"
P.Publish()
login("shopper")
assert(#P.GetEntries() == 0, "a cancelled job must stop exporting purchases")
-- The crafter queued this recipe using an older estimate, before the buyer
-- could see fresh listings. The buyer can review a live price separately.
login("crafter")
job.status, job.planRevision = "queued", 45
job.requirements = {
    {kind = "auction", itemID = 400, quantity = 3, estimate = true, maxUnitPrice = 100, maxTotalPrice = 300},
    {kind = "auction", itemID = 401, quantity = 2, estimate = false, maxUnitPrice = 100, maxTotalPrice = 200},
    {kind = "auction", itemID = 402, quantity = 2, estimate = false, source = "auction",
        availability = "actual", maxUnitPrice = 100, maxTotalPrice = 200},
}
P.Publish()
login("shopper")
local reviewEntries = P.GetEntries()
local estimated, firm, cachedMarket = reviewEntries[1], reviewEntries[2], reviewEntries[3]
assert(estimated and firm and cachedMarket)
assert(not logistics.CanReviewAuctionPrice(firm, logistics.GetAuctionNeed(firm)),
    "a firm requirement remains capped for an auction owner without crafting order support")
assert(logistics.CanReviewAuctionPrice(cachedMarket, logistics.GetAuctionNeed(cachedMarket)),
    "a complete commodity snapshot can also age on a logged-out crafter")
local staleNeed = assert(logistics.GetAuctionNeed(estimated))
assert(staleNeed.toBuy == 3 and staleNeed.maxUnitPrice == 100 and not staleNeed.ready)
assert(logistics.CanReviewAuctionPrice(estimated, staleNeed), "the buyer can review a stale estimate")
assert(not logistics.PrepareAuction(estimated, 3, false, true),
    "a live price review must be an explicit action")

local preparedReview, displayed, started
local executions = 0
FluxAuctionRestock.GetLogisticsState = function(request, units)
    if preparedReview and units == 3 and request.jobId == preparedReview.jobId
        and request.id == preparedReview.id and request.itemID == preparedReview.itemID
        and request.planRevision == preparedReview.planRevision
        and request.actorKey == preparedReview.actorKey
        and request.maxUnitPrice == preparedReview.maxUnitPrice
        and request.maxTotalPrice == preparedReview.maxTotalPrice then
        return "ready", nil, displayed
    end
end
FluxAuctionRestock.PrepareLogistics = function(request, units, authorize, observe, explicit)
    assert(explicit and request.itemID == 400 and request.actorKey == "shopper" and units == 3)
    assert(authorize(request, units), "the buyer may look up a live price")
    preparedReview, displayed = request, {quantity = 2, totalCopper = 900}
    observe("state", {jobId = request.jobId, id = request.id, itemID = request.itemID,
        planRevision = request.planRevision, phase = "ready"})
    assert(not authorize(request, 3, 900) and not authorize(request, 2, 901),
        "the native pending action must honor the displayed quantity and price")
    assert(authorize(request, 2, 900), "the displayed live offer can exceed the cached limit")
    return true
end
FluxAuctionRestock.ExecuteLogistics = function(request, units, authorize, observe)
    executions = executions + 1
    assert(units == 3 and request.jobId == preparedReview.jobId)
    assert(not authorize(request, 3, 900), "a changed quantity needs another review")
    assert(not authorize(request, 2, 901), "a higher checkout price needs another review")
    assert(authorize(request, 2, 900))
    started = {jobId = request.jobId, id = request.id, itemID = request.itemID,
        planRevision = request.planRevision, attemptID = 10, quantity = 2, totalCopper = 900}
    observe("submitted", started)
    observe("confirmed", started)
    return true
end

assert(logistics.PrepareAuction(estimated, 3, true, true))
local reviewed = assert(P.GetEntries()[1])
local liveNeed = assert(logistics.GetAuctionNeed(reviewed))
assert(reviewed ~= estimated and liveNeed.livePrice and liveNeed.ready and liveNeed.quote == displayed,
    "a shopping row refresh must retain the buyer's displayed quote")
assert(not logistics.BuyAuction(reviewed, 3), "a reviewed buy needs a displayed quote")
assert(not logistics.BuyAuction(reviewed, 3, {quantity = 1, totalCopper = 900}))
assert(not logistics.BuyAuction(reviewed, 3, {quantity = 2, totalCopper = 899}))
assert(executions == 0 and #parcels == 2, "reviewing prices alone does not buy or send")
assert(logistics.BuyAuction(reviewed, 3, displayed))
assert(executions == 1 and started and P.GetIncoming({})[400] == 2, "record the confirmed reviewed purchase")
assert(P.GetNeed(P.GetEntries()[1]).toBuy == 1, "one unit remains after a partial live purchase")
assert(job.requirements[1].maxTotalPrice == 300 and job.requirements[1].maxUnitPrice == 100,
    "the reviewed purchase cannot rewrite the crafter's saved estimates")

mailHandler(nil, "MAIL_CLOSED")
inboxCount = 1
GetInboxItem = function(index, slot)
    if inboxCount > 0 and index == 1 and slot == 1 then return "Liferoot", 400, nil, 2 end
end
GetInboxInvoiceInfo = function() return "buyer", nil, nil, nil, 900 end
mailHooks.TakeInboxItem(1, 1)
inboxCount = 0
carried.shopper[400] = 2
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 3 and parcels[3].quantity == 2 and parcels[3].itemID == 400 and sends == 3,
    "the verified live purchase is routed to the original crafter")
login("crafter")
local _, reviewedCost = P.Pending(job, 1, parcels)
assert(reviewedCost == 900, "the crafter sees the actual copper paid by the buyer")
job.goal.maxUnitPrice = 100
P.Publish()
login("shopper")
local cappedMarket = P.GetEntries()[3]
assert(cappedMarket and cappedMarket.itemID == 402)
assert(not logistics.CanReviewAuctionPrice(cappedMarket, logistics.GetAuctionNeed(cappedMarket))
    and not logistics.PrepareAuction(cappedMarket, 2, true, true),
    "a player-set limit remains firm for an auction owner without crafting order support")

-- Native Open All and the FluxMail worker can remove an entire envelope.
mailHandler(nil, "MAIL_CLOSED")
login("crafter")
job.planRevision = 46
job.requirements = {
    {kind = "auction", itemID = 500, quantity = 2, maxUnitPrice = 100, maxTotalPrice = 200},
    {kind = "auction", itemID = 501, quantity = 1, maxUnitPrice = 100, maxTotalPrice = 100},
    {kind = "auction", itemID = 502, quantity = 4, maxUnitPrice = 100, maxTotalPrice = 400},
    {kind = "auction", itemID = 503, quantity = 3, maxUnitPrice = 100, maxTotalPrice = 300},
    {kind = "auction", itemID = 504, quantity = 10, maxUnitPrice = 100, maxTotalPrice = 1000},
    {kind = "auction", itemID = 505, quantity = 2, maxUnitPrice = 100, maxTotalPrice = 200},
    {kind = "auction", itemID = 506, quantity = 2, maxUnitPrice = 100, maxTotalPrice = 200},
    {kind = "auction", itemID = 507, quantity = 2, maxUnitPrice = 100, maxTotalPrice = 200},
    {kind = "auction", itemID = 508, quantity = 4, maxUnitPrice = 100, maxTotalPrice = 400},
}
P.Publish()
login("shopper")
local function recordPurchase(itemID, quantity, copper, attemptID)
    for _, entry in ipairs(P.GetEntries()) do
        if entry.itemID == itemID then
            local receipt = assert(P.Begin(entry, "auction", quantity, copper, carried.shopper[itemID] or 0))
            assert(P.Confirm(entry, receipt, {attemptID = attemptID, quantity = quantity, totalCopper = copper}))
            return
        end
    end
    error("A queued procurement item is missing")
end

local inbox, inboxTotal = {}
local mailShown = true
MailFrame = {IsShown = function() return mailShown end}
GetInboxNumItems = function() return #inbox, inboxTotal or #inbox end
GetInboxHeaderInfo = function(index)
    local envelope = inbox[index]
    if envelope then return nil, nil, "Auction House", "Auction won", 0, envelope.cod, 30, #envelope.items end
end
GetInboxInvoiceInfo = function(index)
    local envelope = inbox[index]
    if envelope then
        return "buyer", nil, nil, envelope.bid, envelope.copper, nil, nil, nil, nil, nil, envelope.invoiceCount
    end
end
GetInboxItem = function(index, slot)
    local item = inbox[index] and inbox[index].items[slot]
    if item then return "Material", item.id, nil, item.quantity end
end

recordPurchase(500, 2, 160, 11)
inbox[1] = {copper = 160, items = {{id = 500, quantity = 2}, {id = 599, quantity = 1}}}
simulateActiveWorker = true
local beforePickup = pickupCalls
mailHandler(nil, "MAIL_SHOW")
restockInboxReady = true
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(pickupCalls == beforePickup + 1 and pickupInFlight, "the first visible paid attachment starts its pickup")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(pickupCalls == beforePickup + 1, "unchanged inbox updates leave the active pickup alone")
assert(mailHooks.AutoLootMailItem, "whole-envelope pickup must be observed")
mailHooks.AutoLootMailItem(1)
inbox[1] = nil
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 3 and P.GetIncoming({})[500] == 2, "mail disappearance alone cannot confirm collection")
assert(pendingMail[500] == 2)
mailShown = false
mailHandler(nil, "MAIL_CLOSED")
local journal, unrelatedReads = FC.state.db.craftProcurement.rows, 0
local unrelated = setmetatable({itemID = 99509, world = "same", build = "16001", active = true}, {
    __index = function(_, key)
        if key == "receipts" then unrelatedReads = unrelatedReads + 1; return {} end
    end,
})
journal["unrelated-awaiting"] = unrelated
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(unrelatedReads == 0 and #parcels == 3 and pendingMail[500] == 2,
    "carried confirmation only reads receipts for observed removals")
journal["unrelated-awaiting"] = nil
carried.shopper[500], carried.shopper[599] = 2, 1
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 4 and parcels[4].itemID == 500 and parcels[4].quantity == 2 and sends == 4
    and P.GetIncoming({})[500] == nil and pendingMail[500] == nil,
    "late carried confirmation still routes the purchased attachment after the mailbox closes")
mailShown = true
mailHandler(nil, "MAIL_SHOW")

recordPurchase(501, 1, 70, 12)
inbox[1] = {copper = 70, items = {{id = 501, quantity = 1}}}
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(pickupCalls == beforePickup + 1, "a late arrival cannot start a second worker before the first releases")
local pickupWakes = {}
C_Timer = {After = function(_, callback) pickupWakes[#pickupWakes + 1] = callback end}
local nativeBusy = true
C_Mail = {IsCommandPending = function() return nativeBusy end}
Flux.Mail.OnJobStateChanged(false, "Restock")
assert(#pickupWakes > 0, "releasing the worker schedules another pass for the changed inbox")
pickupWakes[1]()
assert(#pickupWakes == 2 and pickupCalls == beforePickup + 1,
    "a native command still completing prevents the next take")
nativeBusy = false
pickupWakes[2]()
C_Timer, C_Mail = nil, nil
assert(pickupCalls == beforePickup + 2 and pickupInFlight, "the late paid attachment starts without closing the mailbox")
Flux.Mail.OnJobStateChanged(false, "Restock")
assert(pickupCalls == beforePickup + 2, "worker completion alone cannot replay an unchanged pickup")
inbox[1] = nil
carried.shopper[501] = 1
mailHooks.TakeInboxItem(1, 1)
mailHandler(nil, "BAG_UPDATE_DELAYED")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 5 and parcels[5].itemID == 501 and P.GetIncoming({})[501] == nil,
    "a native secure post-hook can run after the issued slot already disappeared")
simulateActiveWorker = nil
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(pickupCalls == beforePickup + 2, "settled receipts cannot restart the worker")

recordPurchase(502, 2, 150, 13)
recordPurchase(502, 2, 150, 14)
inbox[1] = {bid = 300, invoiceCount = 4, items = {{id = 502, quantity = 2}, {id = 502, quantity = 2}}}
mailHandler(nil, "MAIL_INBOX_UPDATE")
mailHooks.TakeInboxItem(1, 2)
table.remove(inbox[1].items, 2)
mailHooks.TakeInboxItem(1, 1)
inbox[1] = nil
carried.shopper[502] = 4
mailHandler(nil, "BAG_UPDATE_DELAYED")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 7 and sends == 7 and P.GetIncoming({})[502] == nil,
    "split a grouped buyer invoice across its two verified attachment receipts before a shared bag update")
for index = 6, 7 do
    assert(parcels[index].itemID == 502 and parcels[index].quantity == 2 and parcels[index].recipientKey == "crafter")
end
mailHandler(nil, "MAIL_INBOX_UPDATE")
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 7 and sends == 7, "duplicate updates cannot send a second parcel for the same purchase")

recordPurchase(503, 3, 222, 15)
inbox[1] = {copper = 222, items = {{id = 503, quantity = 3}}}
mailHandler(nil, "MAIL_INBOX_UPDATE")
inbox[1], carried.shopper[503] = nil, 3
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 8 and parcels[8].itemID == 503 and parcels[8].quantity == 3 and pendingMail[503] == nil,
    "a separate collector can remove a previously observed buyer attachment without calling either hook")

mailShown = false
mailHandler(nil, "MAIL_CLOSED")
carried.shopper[504] = 3
recordPurchase(504, 10, 390, 16)
clock = clock + 3600
carried.shopper[504] = 14
assert(#P.GetRecovery() == 0, "recovery requires an open mailbox")
mailShown = true
mailHandler(nil, "MAIL_SHOW")
inbox[1] = {copper = 390, items = {{id = 504, quantity = 10}}}
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#P.GetRecovery() == 0, "an uncollected buyer invoice prevents recovery")

mailShown = false
mailHandler(nil, "MAIL_CLOSED")
inbox[1], carried.shopper[504] = nil, 12
mailShown = true
mailHandler(nil, "MAIL_SHOW")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#P.GetRecovery() == 0, "insufficient carried stock prevents recovery")
carried.shopper[504] = 14
mailHandler(nil, "BAG_UPDATE_DELAYED")
local recovery = P.GetRecovery()
assert(#recovery == 1 and recovery[1].itemID == 504 and recovery[1].quantity == 10
    and recovery[1].recipient == "Field Tailor",
    "offer explicit recovery when the carried increase exceeds the confirmed purchase")
assert(#parcels == 8 and pendingMail[504] == 10, "reading a recovery proposal cannot advance the order")
carried.shopper[504] = 12
assert(not P.RecoverCollected(recovery) and #parcels == 8,
    "an inventory change invalidates the previously displayed recovery")
carried.shopper[504] = 14
assert(P.RecoverCollected(recovery))
assert(#parcels == 9 and sends == 9 and parcels[9].itemID == 504 and parcels[9].quantity == 10
    and parcels[9].recipientKey == "crafter" and pendingMail[504] == nil,
    "recover the paid quantity once and refresh the pending action")
assert(not P.RecoverCollected(recovery) and #P.GetRecovery() == 0 and #parcels == 9)

-- These four completed auction purchases were collected earlier, before FluxLogistics
-- could observe an attachment disappearing. The exact carried gain is already saved.
mailShown = false
mailHandler(nil, "MAIL_CLOSED")
recordPurchase(505, 2, 162, 17)
recordPurchase(506, 2, 178, 18)
recordPurchase(507, 2, 164, 19)
recordPurchase(508, 4, 328, 20)
clock = clock + 3600
carried.shopper[505], carried.shopper[506], carried.shopper[507], carried.shopper[508] = 2, 2, 2, 3
reserved[506] = 1
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 9 and pendingMail[505] == 2, "already-carried stock cannot settle the receipts outside a mailbox")

mailShown, inboxTotal = true, 1
mailHandler(nil, "MAIL_SHOW")
assert(#parcels == 9, "showing the mailbox alone cannot settle old purchases")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 9, "the visible page of a partially loaded inbox cannot confirm absence")

inboxTotal = nil
inbox[1] = {copper = 162, items = {{id = 505, quantity = 2}}}
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 10 and parcels[10].itemID == 507 and pendingMail[507] == nil,
    "an exact paid pickup can recover automatically after a complete observation")
assert(pendingMail[505] == 2 and pendingMail[506] == 2 and pendingMail[508] == 4,
    "a visible attachment, an existing queue reservation, and a short carried count still block their own receipts")
reserved[506] = nil
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 11 and parcels[11].itemID == 506 and pendingMail[506] == nil,
    "recovery retries when the requested stock becomes available")

mailShown = false
mailHandler(nil, "MAIL_CLOSED")
inbox[1] = nil
mailShown = true
mailHandler(nil, "MAIL_SHOW")
mailHandler(nil, "MAIL_INBOX_UPDATE")
assert(#parcels == 12 and parcels[12].itemID == 505 and pendingMail[505] == nil,
    "another mailbox visit can verify that the old purchase is no longer in mail")
carried.shopper[508] = 4
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 13 and sends == 13 and parcels[13].itemID == 508 and next(pendingMail) == nil,
    "a late bag update settles the final paid item and clears FluxUI's pending mail count")
local recovered = {[505] = 2, [506] = 2, [507] = 2, [508] = 4}
for index = 10, 13 do
    local parcel = parcels[index]
    assert(parcel.quantity == recovered[parcel.itemID] and parcel.recipientKey == "crafter")
    recovered[parcel.itemID] = nil
end
mailHandler(nil, "MAIL_INBOX_UPDATE")
mailHandler(nil, "BAG_UPDATE_DELAYED")
assert(#parcels == 13 and sends == 13, "reopening the mailbox and bag updates cannot duplicate routed purchases")

do
    login("crafter")
    job.planRevision = 47
    job.goal = {autoBuyVendor = true, auctionOnly = {[509] = true}, sourceChoices = {["510"] = {source = "auction"}}}
    job.requirements = {
        {kind = "auction", itemID = 3371, quantity = 2, estimate = true, maxUnitPrice = 7, maxTotalPrice = 14},
        {kind = "auction", itemID = 3372, quantity = 2, estimate = true, maxUnitPrice = 39, maxTotalPrice = 78},
        {kind = "auction", itemID = 509, quantity = 2, estimate = true, maxUnitPrice = 50, maxTotalPrice = 100},
        {kind = "auction", itemID = 510, quantity = 2, estimate = true, maxUnitPrice = 50, maxTotalPrice = 100},
        {kind = "auction", itemID = 511, quantity = 2, estimate = true, maxUnitPrice = 39, maxTotalPrice = 78},
        {kind = "auction", itemID = 512, quantity = 2, estimate = true, maxUnitPrice = 3, maxTotalPrice = 6},
    }
    P.Publish()
    login("shopper")
    local vialRows = {}
    for _, row in ipairs(P.GetEntries()) do vialRows[row.itemID] = row end

    local bundlePrices = {[3371] = 20, [3372] = 200, [509] = 20, [510] = 20, [511] = 200, [512] = 20}
    local auctionPrices = {[3371] = 18, [3372] = 120, [509] = 40, [510] = 40}
    Flux.RestockPolicy = {version = 1, GetVendorPriceEstimate = function(itemID)
        local bundlePrice = bundlePrices[itemID]
        if bundlePrice then
            return {kind = "vendor", source = "vendor", itemID = itemID, unit = "item", bundleSize = 5,
                bundlePrice = bundlePrice, unitPrice = bundlePrice / 5, estimate = true}
        end
    end}
    local observedAuctionPrice = logistics.GetProcurementAuctionPrice
    logistics.GetProcurementAuctionPrice = function(itemID, quantity)
        local price = auctionPrices[itemID]
        if price then
            assert(quantity == 2)
            return {totalCopper = price, quantity = quantity}
        end
    end
    local function merchantOffer(itemID)
        return {kind = "vendor", qualified = true, actorKey = "shopper", itemID = itemID, unit = "item",
            slot = 1, offerId = "vendor:" .. itemID, bundleSize = 5, bundlePrice = bundlePrices[itemID]}
    end

    local emptyVial, leadedVial = vialRows[3371], vialRows[3372]
    assert(P.GetNeed(emptyVial).vendorAlternative and P.GetNeed(leadedVial).vendorAlternative)
    assert(not P.GetNeed(vialRows[509]).vendorAlternative and not P.GetVendorNeed(vialRows[509], merchantOffer(509))
        and not P.GetNeed(vialRows[510]).vendorAlternative and not P.GetVendorNeed(vialRows[510], merchantOffer(510)),
        "the remote shopper inherits the crafter's explicit auction choices")
    login("crafter")
    job.goal.maxUnitPrice = 50
    P.Publish()
    login("shopper")
    assert(not P.GetNeed(emptyVial).reviewable and not P.GetVendorNeed(emptyVial, merchantOffer(3371)),
        "an explicit player price stays binding for a remote auction row")
    login("crafter")
    job.goal.maxUnitPrice = nil
    P.Publish()
    login("shopper")

    auctionPrices[3371] = 6
    assert(not P.GetVendorNeed(emptyVial, merchantOffer(3371))
        and not P.Begin(emptyVial, "vendor", 5, 20, 0, nil, merchantOffer(3371)),
        "a current cheaper auction unit rate rules out a vendor buy")
    auctionPrices[3371] = 18
    assert(not P.GetVendorNeed(emptyVial, merchantOffer(3371)) and not logistics.GetAuctionNeed(emptyVial).vendorPreferred,
        "buying two vials for 18 beats paying 20 for a mandatory five-pack")
    auctionPrices[3371], auctionPrices[3372] = 20, 220
    for _, entry in ipairs({emptyVial, leadedVial}) do
        local offer = merchantOffer(entry.itemID)
        local auctionNeed = assert(logistics.GetAuctionNeed(entry))
        assert(auctionNeed.vendorCost == offer.bundlePrice and auctionNeed.vendorBundlePrice == offer.bundlePrice
            and auctionNeed.vendorUnitPrice == offer.bundlePrice / 5,
            "shopping displays the merchant's real pack charge and unit rate")
        local vendorNeed = assert(P.GetVendorNeed(entry, offer))
        assert(vendorNeed.toBuy == 2 and vendorNeed.vendorOrderQuantity == 5
            and vendorNeed.maxTotalPrice == offer.bundlePrice,
            "a vendor pack can be used when its invoice matches or beats the full auction price")
        assert(not P.Begin(entry, "vendor", 5, offer.bundlePrice, 0)
            and not P.Begin(entry, "vendor", 4, offer.bundlePrice, 0, nil, offer),
            "a source change needs the qualified live offer and its whole pack")
        local receipt = assert(P.Begin(entry, "vendor", 5, offer.bundlePrice, 0, nil, offer))
        assert(receipt.purchasedQuantity == 5 and receipt.quantity == 2 and receipt.totalCopper == offer.bundlePrice)
        carried.shopper[entry.itemID] = 2
        assert(not P.Confirm(entry, receipt), "a full merchant pack must arrive before it can route")
        carried.shopper[entry.itemID] = 5
        assert(P.Confirm(entry, receipt))
        local parcel = parcels[#parcels]
        assert(parcel.itemID == entry.itemID and parcel.quantity == 2 and parcel.recipientKey == "crafter",
            "the shopper pays for the pack and routes only the recipe's two vials")
    end
    assert(#parcels == 15, "each vial requirement produces one transfer")

    logistics.GetProcurementAuctionPrice = observedAuctionPrice
    local previousTime, marketClock = GetTime, 200
    GetTime = function() return marketClock end
    logistics.ClearAuctionPrices()
    local unpriced = vialRows[511]
    local liveMerchant = merchantOffer(511)
    local queried = {}
    FluxAuctionRestock.PrepareLogistics = function(request, units, authorize, observe, explicit)
        assert(explicit and request.itemID == 511 and request.maxTotalPrice == 199 and request.minQuantity == 2)
        assert(authorize(request, units) and not authorize(request, units, 200))
        queried[#queried + 1] = units
        observe("state", {jobId = request.jobId, id = request.id, itemID = request.itemID,
            planRevision = request.planRevision, phase = "idle", reason = "noOffer"})
        return true
    end
    local initially = assert(logistics.GetAuctionNeed(unpriced))
    assert(not initially.vendorPreferred and logistics.CanReviewAuctionPrice(unpriced, initially)
        and not P.GetVendorNeed(unpriced, liveMerchant),
        "allow an explicit vendor-bounded search before preferring a more expensive pack over a saved estimate")
    assert(logistics.PrepareAuction(unpriced, 1, true, true))
    assert(not logistics.GetProcurementAuctionPrice(511, 2) and not P.GetVendorNeed(unpriced, liveMerchant),
        "a native no-offer result for a partial request does not establish a comparison for the full order")
    assert(logistics.PrepareAuction(unpriced, 2, true, true) and queried[1] == 1 and queried[2] == 2)
    local observed = assert(logistics.GetProcurementAuctionPrice(511, 2))
    local preferred = assert(logistics.GetAuctionNeed(unpriced))
    assert(observed.quantity == 2 and observed.vendorCost == 200 and preferred.vendorPreferred
        and not logistics.CanReviewAuctionPrice(unpriced, preferred)
        and not logistics.PrepareAuction(unpriced, 2, true, true) and #queried == 2,
        "a native search that finds no cheaper full offer settles the source decision")
    logistics.ClearAuctionPrices()
    marketClock = marketClock + 119
    assert(P.GetVendorNeed(unpriced, liveMerchant), "the recent comparison remains usable after leaving the auction house")
    liveMerchant.bundlePrice = 201
    assert(not P.GetVendorNeed(unpriced, liveMerchant), "the recorded comparison cannot authorize a higher merchant rate")
    liveMerchant.bundlePrice = 200
    marketClock = marketClock + 2
    assert(not logistics.GetProcurementAuctionPrice(511, 2) and not P.GetVendorNeed(unpriced, liveMerchant),
        "expired auction evidence cannot authorize a change above the accepted estimate")

    local cheaper, displayedQuote = vialRows[512], {quantity = 2, totalCopper = 18}
    local preparedCheap
    FluxAuctionRestock.GetLogisticsState = function(request, units)
        if preparedCheap and request.itemID == 512 and units == 2 then return "ready", nil, displayedQuote end
    end
    FluxAuctionRestock.PrepareLogistics = function(request, units, authorize, observe)
        assert(request.vendorBundlePrice == nil and request.vendorBundleSize == nil
            and request.minQuantity == 2 and request.maxTotalPrice == 19 and authorize(request, units))
        preparedCheap = true
        observe("state", {phase = "ready", jobId = request.jobId, id = request.id,
            planRevision = request.planRevision, itemID = request.itemID})
        return true
    end
    FluxAuctionRestock.ExecuteLogistics = function(request, units, authorize, observe)
        assert(not authorize(request, units, 19) and authorize(request, units, 18))
        local proof = {jobId = request.jobId, id = request.id, planRevision = request.planRevision,
            itemID = request.itemID, attemptID = 21, quantity = units, totalCopper = 18}
        observe("submitted", proof)
        observe("confirmed", proof)
        return true
    end
    assert(logistics.PrepareAuction(cheaper, 2, true) and logistics.GetAuctionNeed(cheaper).ready
        and not P.GetVendorNeed(cheaper, merchantOffer(512)),
        "an exact auction lot for 18 beats the merchant's 20-copper invoice")
    assert(not logistics.BuyAuction(cheaper, 2, {quantity = 2, totalCopper = 17})
        and logistics.BuyAuction(cheaper, 2, displayedQuote) and P.GetIncoming({})[512] == 2,
        "an above-estimate auction lot still needs its exact shown quote and a confirmed purchase")
    GetTime = previousTime
end
do
    login("crafter")
    job.id, job.planRevision = 61, 52
    job.goal = {autoBuyVendor = true}
    job.requirements = {{kind = "vendor", itemID = 601, quantity = 2, maxUnitPrice = 4, maxTotalPrice = 20,
        offer = {kind = "vendor", itemID = 601, unit = "item", bundleSize = 5, bundlePrice = 20}}}
    P.Publish()
    login("shopper")
    local vendorRow
    for _, entry in ipairs(P.GetEntries()) do if entry.itemID == 601 then vendorRow = entry; break end end
    assert(vendorRow and vendorRow.kind == "vendor")
    assert(not P.Begin(vendorRow, "auction", 1, 9, 0) and not P.Begin(vendorRow, "auction", 2, 20, 0))
    local auctionReceipt = assert(P.Begin(vendorRow, "auction", 2, 18, 0))
    P.Fail(vendorRow, auctionReceipt)
end
do
    -- A large vendor-only order was queued while the crafter saw an older price.
    login("crafter")
    job.id, job.planRevision = 57, 48
    local itemID = 3371
    local estimatedOffer = {kind = "vendor", itemID = itemID, unit = "item", bundleSize = 5,
        bundlePrice = 18, unitPrice = 3.6, source = "vendor", estimate = true}
    job.goal = {autoBuyVendor = true, sourceChoices = {[tostring(itemID)] = {source = "vendor"}}}
    job.requirements = {{kind = "vendor", itemID = itemID, quantity = 200, maxUnitPrice = 3.6,
        maxTotalPrice = 720, estimate = true, offer = estimatedOffer}}
    parcels, carried.shopper = {}, {}
    P.Publish()

    local merchantEvents, pendingTimers, bought = {}, {}, {}
    local open, correctMerchant, totalCopper = false, false, 0
    local offer = {kind = "vendor", qualified = true, itemID = itemID, actorKey = "shopper", unit = "item",
        bundleSize = 5, bundlePrice = 20, availableUnits = 200, slot = 1, offerId = "vendor:vial", revision = 1}
    local settings = logistics.GetSettings()
    settings.autoBuyVendor = false
    Flux.Events = {Register = function(name, handler) merchantEvents[name] = handler end}
    Flux.Inventory.IsMerchantOpen = function() return open end
    Flux.RestockPolicy = {
        version = 1,
        AllowsAutomaticVendorPurchase = function() return false end,
        GetVendorPriceEstimate = function(id) if id == itemID then return estimatedOffer end end,
        GetAcquisitions = function(id, actor)
            if open and correctMerchant and id == itemID and actor == "shopper" then return {offer} end
            return {}
        end,
        ExecuteAcquisition = function(live, units, authorize)
            assert(open and correctMerchant and live == offer and active == "shopper" and units <= 60)
            local cost = units * offer.bundlePrice / offer.bundleSize
            if offer.exactQuantity then cost = math.ceil(cost) end
            assert(authorize(live, units) and not authorize(live, units, cost + 1) and authorize(live, units, cost))
            bought[#bought + 1] = {units = units, cost = cost}
            totalCopper = totalCopper + cost
            return true, nil, units
        end,
    }
    C_Timer = {After = function(delay, callback)
        if delay == 0 then pendingTimers[#pendingTimers + 1] = callback end
    end}
    local function drain()
        local passes = 0
        while #pendingTimers > 0 do
            passes = passes + 1
            assert(passes <= 20, "merchant wakes must settle when the paid receipt is pending")
            local scheduled = pendingTimers
            pendingTimers = {}
            for _, callback in ipairs(scheduled) do callback() end
        end
    end
    GetMerchantItemMaxStack = function(slot) assert(slot == 1); return 60 end
    GetMoney = function() return 10000 - totalCopper end
    local serverTime = 1000
    GetServerTime = function() return serverTime end
    GetItemCount = function(id, bank, uses)
        assert(active == "shopper" and id == itemID and bank == false and uses == false)
        return carried.shopper[id] or 0
    end
    actors.shopper.scopeVerified = true
    FC.Queue.GetAcquisitionJobs = function() return {} end
    local readyBefore = #callbacks.READY
    assert(loadfile("FluxCraft/ProcurementVendor.lua"))("FluxLogistics", FC)
    callbacks.READY[readyBefore + 1]()

    login("foreign")
    assert(#P.GetEntries() == 0 and not logisticsProvider.GetVendorStage(), "the vendor order remains inside its realm ruleset")
    login("shopper")
    local entry = assert(P.GetEntries()[1])
    assert(entry.kind == "vendor" and entry.quantity == 200 and entry.procurementRecipient == "Field Tailor")
    local passive = assert(logisticsProvider.GetVendorStage())
    assert(passive.items[itemID] == 200 and not passive.canBuy and not logisticsProvider.BuyVendorStage(passive.key),
        "the buying alt sees the remote materials even with the merchant closed")
    local guidance = assert(logistics.GetAuctionShoppingEntries()[1])
    local auctionNeed = assert(logistics.GetAuctionNeed(guidance))
    assert(guidance.itemID == itemID and auctionNeed.vendorPreferred and auctionNeed.vendorCost == 720
        and not logistics.PrepareAuction(guidance, 200, true, true),
        "the shopping list can show the vendor-only shortage without authorizing an auction purchase")
    Flux.RestockPolicy.GetVendorPriceEstimate = function(id)
        if id == itemID then
            return {itemID = itemID, unit = "item", bundleSize = 5, bundlePrice = 20, estimate = true}
        end
    end
    assert(logistics.GetAuctionNeed(guidance).vendorCost == 800,
        "once a buyer-side vendor estimate exists, the shopping list shows the buyer's cost")
    assert(not P.GetVendorNeed(entry, offer) and not P.Begin(entry, "vendor", 60, 240, 0, nil, offer),
        "automatic procurement cannot exceed the original estimate")
    local reviewed = assert(P.GetVendorNeed(entry, offer, true))
    assert(reviewed.toBuy == 200 and reviewed.vendorOrderQuantity == 200 and reviewed.maxTotalPrice == 800,
        "manual review can approve the current exact pack before applying native batch caps")

    login("crafter")
    job.goal.maxUnitPrice = 3.6
    P.Publish()
    login("shopper")
    assert(not P.GetVendorNeed(entry, offer, true) and not P.Begin(entry, "vendor", 60, 240, 0, nil, offer, true),
        "explicit limits still block the higher live merchant price")
    login("crafter")
    job.goal.maxUnitPrice = nil
    P.Publish()
    login("shopper")

    open = true
    merchantEvents.MERCHANT_SHOW()
    drain()
    local unavailable = assert(logisticsProvider.GetVendorStage())
    assert(unavailable.items[itemID] == 200 and not unavailable.canBuy and #bought == 0,
        "the pending order keeps its full quantity at a merchant that lacks the vials")
    correctMerchant = true
    merchantEvents.MERCHANT_UPDATE()
    drain()
    local stage = assert(logisticsProvider.GetVendorStage())
    assert(stage.canBuy and stage.items[itemID] == 200 and #bought == 0,
        "the merchant makes manual purchase available without changing either auto-buy preference")
    assert(not logisticsProvider.BuyVendorStage(passive.key) and #bought == 0)
    assert(logisticsProvider.BuyVendorStage(stage.key))

    drain()
    assert(#bought == 4 and totalCopper == 800 and #parcels == 0 and not carried.shopper[itemID],
        "one approved click issues every capped native chunk before any bag event or shipment")
    assert(#P.GetIssuedVendorReceipts(16) == 4, "a fresh buyer can resume observing the journaled batch")
    serverTime = serverTime + 16
    assert(#P.GetIssuedVendorReceipts(16) == 0 and not P.GetNeed(entry),
        "an expired observation window stops automatic recovery without allowing an uncertain purchase twice")
    serverTime = serverTime - 16
    logisticsProvider.BuyVendorStage(stage.key)
    carried.shopper[itemID] = 55
    FC:Emit("INVENTORY_CHANGED", nil, {regions = {bags = true}})
    drain()
    assert(#bought == 4 and #parcels == 0, "an incomplete first receipt cannot route or replay any purchase")

    local received = 0
    for index, units in ipairs({60, 60, 60, 20}) do
        assert(bought[index].units == units and bought[index].cost == units * 4)
        received = received + units
        carried.shopper[itemID] = received
        merchantEvents.BAG_UPDATE_DELAYED()
        FC:Emit("INVENTORY_CHANGED", nil, {regions = {bags = true}})
        drain()
        assert(#parcels == index and parcels[index].itemID == itemID and parcels[index].quantity == units
            and parcels[index].recipientKey == "crafter" and #bought == 4,
            "a bag observation credits only the exact confirmed prefix of the already-issued purchase")
    end
    drain()
    assert(#bought == 4 and totalCopper == 800 and not logisticsProvider.GetVendorStage()
        and settings.autoBuyVendor == false and Flux.RestockPolicy.AllowsAutomaticVendorPurchase() == false)
    assert(not logisticsProvider.BuyVendorStage(stage.key) and #bought == 4, "replaying the pending button cannot buy twice")
    login("crafter")
    local pending, spent = P.Pending(job, 1, parcels)
    assert(pending == 0 and spent == 800 and job.requirements[1].maxTotalPrice == 720,
        "the crafter sees the actual purchase and the original estimate stays intact")

    job.id, job.planRevision = 58, 49
    job.requirements[1].quantity, job.requirements[1].maxTotalPrice = 5, 18
    parcels = {}
    P.Publish()
    login("shopper")
    assert(logistics.BuyVendorRequirements(false) and #bought == 5 and bought[5].units == 5,
        "the normal manual merchant Restock path can also purchase a remote vendor order")
    carried.shopper[itemID] = received + 5
    FC:Emit("INVENTORY_CHANGED", nil, {regions = {bags = true}})
    drain()
    assert(#parcels == 1 and parcels[1].quantity == 5 and parcels[1].recipientKey == "crafter" and totalCopper == 820)

    login("crafter")
    job.id, job.planRevision = 59, 50
    job.requirements[1].quantity, job.requirements[1].maxTotalPrice = 1, 4
    estimatedOffer.exactQuantity = true
    offer.exactQuantity, offer.bundlePrice = true, 18
    parcels = {}
    P.Publish()
    login("shopper")
    local exact = assert(P.GetEntries()[1])
    local exactNeed = assert(P.GetVendorNeed(exact, offer))
    assert(exact.quantity == 1 and exactNeed.vendorOrderQuantity == 1 and exactNeed.maxTotalPrice == 4,
        "the buyer sees one vial and a four-copper cap for a one-vial order")
    assert(not P.Begin(exact, "vendor", 5, 18, received + 5, nil, offer)
        and not P.Begin(exact, "vendor", 1, 3, received + 5, nil, offer),
        "the exact receipt rejects both a full pack and an incorrect rounded price")
    assert(logistics.BuyVendorRequirements(false) and #bought == 6 and bought[6].units == 1
        and bought[6].cost == 4 and #parcels == 0,
        "one vendor vial is purchased, then waits for the bag receipt")
    carried.shopper[itemID] = received + 6
    FC:Emit("INVENTORY_CHANGED", nil, {regions = {bags = true}})
    drain()
    assert(#parcels == 1 and parcels[1].quantity == 1 and parcels[1].recipientKey == "crafter" and totalCopper == 824,
        "the one confirmed vial is sent to the crafter")

    login("crafter")
    job.id, job.planRevision = 60, 51
    job.requirements[1].quantity, job.requirements[1].maxTotalPrice = 13, 47
    GetMerchantItemMaxStack = function(slot) assert(slot == 1); return 7 end
    parcels = {}
    P.Publish()
    login("shopper")
    assert(logistics.BuyVendorRequirements(false) and #bought == 9
        and bought[7].units == 5 and bought[8].units == 5 and bought[9].units == 3 and totalCopper == 871
        and #parcels == 0,
        "non-final commands align with the denomination and the last buys the remainder within the exact budget")
    carried.shopper[itemID] = received + 19
    FC:Emit("INVENTORY_CHANGED", nil, {regions = {bags = true}})
    drain()
    assert(#parcels == 3 and parcels[1].quantity + parcels[2].quantity + parcels[3].quantity == 13,
        "only the proven physical quantity is routed after the exact purchase burst")
end

do
    local purchases = {}
    local orders = FC.NetworkOrders
    orders.GetCraftPurchases = function() return purchases end
    orders.GetLinkedCraftPurchase = function() return {} end

    local itemID, id = 991234, 151
    local purchase = {id = id, requesterKey = "crafter", itemID = itemID, quantity = 1, interface = 16001,
        requirement = {itemID = itemID, quantity = 1, kind = "vendor", source = "vendor",
            maxUnitPrice = 4, maxTotalPrice = 4, offer = {bundleSize = 1, bundlePrice = 4}}}
    purchases[1] = purchase
    local function entryFor(wanted)
        for _, entry in ipairs(P.GetEntries()) do
            if entry.purchaseOrderID == wanted then return entry end
        end
    end

    local completed = 0
    orders.CompleteCraftPurchase = function(data)
        assert(data.recipientKey == "crafter" and data.purchaseOrderID == id and data.quantity == 1)
        assert(not data.jobID and not data.requirementID and P.ValidateTransfer(data))
        completed = completed + 1
        purchases[1] = nil
        FC:Emit("NETWORK_ORDERS_CHANGED")
        return true
    end

    login("crafter")
    local entry = assert(entryFor(id), "the assigned crafter can satisfy an offline shopping requirement locally")
    local offer = {qualified = true, kind = "vendor", itemID = itemID, actorKey = "crafter", unit = "items",
        bundlePrice = 4, bundleSize = 1, exactQuantity = true}
    local receipt = assert(P.Begin(entry, "vendor", 1, 4, 0, nil, offer))
    carried.crafter = carried.crafter or {}
    assert(not P.Confirm(entry, receipt) and completed == 0, "the own-crafter purchase must be proved in bags")
    carried.crafter[itemID] = 1
    local parcelCount = #parcels
    assert(P.Confirm(entry, receipt) and receipt.orderID == id and completed == 1 and #parcels == parcelCount
        and not entryFor(id) and not P.Confirm(entry, receipt), "the own-crafter purchase settles once without mailing")

    itemID, id = 991235, 152
    purchases[1] = {id = id, requesterKey = "crafter", itemID = itemID, quantity = 2, interface = 16001,
        requirement = {itemID = itemID, quantity = 2, kind = "auction", source = "auction",
            maxUnitPrice = 5, maxTotalPrice = 10}}
    login("shopper")
    entry = assert(entryFor(id))
    receipt = assert(P.Begin(entry, "auction", 2, 10, 0))
    local originalKey = entry.procurementKey
    FC.state.build = 16002
    P.Publish()
    entry = assert(entryFor(id))
    assert(entry.procurementKey == originalKey and entry.job.build == "16002" and entry.procurementIssued == 2
        and not P.GetNeed(entry), "a client update preserves the unpaid balance and existing receipt on the same account order")
    purchases[1] = nil
    FC:Emit("NETWORK_ORDERS_CHANGED")
    assert(not entryFor(id) and not P.GetNeed(entry) and not P.Begin(entry, "auction", 2, 10, 0))
    assert(P.Confirm(entry, receipt, {attemptID = 84, quantity = 2, totalCopper = 10})
        and receipt.status == "awaiting" and not receipt.orderID and not P.GetIncoming({})[itemID]
        and #parcels == parcelCount, "a late paid receipt is retained without reactivating canceled work")
end

do
    local P, orders = FC.Procurement, FC.NetworkOrders
    local itemID, firstID, secondID = 991236, 153, 154
    local function purchase(id, recipient)
        return {id = id, requesterKey = recipient, itemID = itemID, quantity = 2, interface = FC.state.build,
            requirement = {itemID = itemID, quantity = 2, kind = "vendor", source = "vendor",
                maxUnitPrice = 4, maxTotalPrice = 8, offer = {bundleSize = 5, bundlePrice = 18, exactQuantity = true}}}
    end
    orders.GetCraftPurchases = function() return {purchase(firstID, "crafter"), purchase(secondID, "second")} end
    local routed = {}
    orders.GetLinkedCraftPurchase = function(id)
        return routed[id] and {routed[id]} or {}
    end
    orders.CreateProcurementTransfer = function(data)
        assert(P.ValidateTransfer(data) and data.itemID == itemID and data.quantity == 2)
        local expected = data.purchaseOrderID == firstID and "crafter" or "second"
        assert(data.recipientKey == expected and not routed[data.purchaseOrderID])
        local order = {id = data.purchaseOrderID, pendingSupplyQuantity = data.quantity,
            procurementReceiptID = data.receiptID}
        routed[data.purchaseOrderID] = order
        return order
    end
    local observed, readCarried = 7, P.CountCarried
    P.CountCarried = function(id) assert(id == itemID); return observed end
    login("shopper")
    local byID = {}
    for _, entry in ipairs(P.GetEntries()) do byID[entry.purchaseOrderID] = entry end
    local first, second = assert(byID[firstID]), assert(byID[secondID])
    local offer = {qualified = true, kind = "vendor", itemID = itemID, actorKey = "shopper", unit = "items",
        bundlePrice = 18, bundleSize = 5, exactQuantity = true, availableUnits = 10}
    local shares = {{entry = first, quantity = 2, totalCopper = 8}, {entry = second, quantity = 2, totalCopper = 8}}
    assert(not P.BeginVendorGroup(shares, 4, 15, observed, offer)
        and P.GetNeed(first).toBuy == 2 and P.GetNeed(second).toBuy == 2,
        "an incorrect allocation leaves every requirement unchanged")
    shares[2].totalCopper = 7
    assert(not P.BeginVendorGroup(shares, 4, 15, observed - 1, offer), "the grouped buy verifies its carried baseline")
    local receipts = assert(P.BeginVendorGroup(shares, 4, 15, observed, offer))
    assert(#receipts == 2 and receipts[1].totalCopper == 8 and receipts[2].totalCopper == 7
        and not P.GetNeed(first) and not P.GetNeed(second), "one rounded merchant charge claims both exact order shares")
    observed = 9
    assert(not P.Confirm(first, receipts[1]) and not P.Confirm(second, receipts[2]) and not next(routed),
        "a partial increase cannot satisfy either receipt from the same native command")
    observed = 11
    assert(P.Confirm(first, receipts[1]) and P.Confirm(second, receipts[2])
        and routed[firstID] and routed[secondID] and not P.Confirm(first, receipts[1]),
        "the full four-vial purchase routes two each to the original recipients exactly once")
    P.CountCarried = readCarried
end

local stockpilePolicy = "stockpile/4242/1"
local stockpileCap, priceRevision
FC.Stockpile = {
    GetPurchasePriceRevision = function(key) if key == stockpilePolicy then return priceRevision end end,
    GetCurrentPriceLimit = function(key, quantity)
        assert(key == stockpilePolicy and quantity == 3)
        return stockpileCap and stockpileCap * quantity
    end,
}

for _, target in ipairs({"anniversary", "retail"}) do
    stockpileCap, priceRevision = nil, 0
    local orders = FC.NetworkOrders
    local classic = target == "anniversary"
    local itemID, purchaseID = classic and 991237 or 991238, classic and 155 or 156
    local selectedQuantity, selectedCopper = classic and 20 or 7, classic and 2400 or 840
    local stockpileFillPolicy = classic and "stockpile/4242/1" or nil
    orders.GetCraftPurchases = function()
        return {{id = purchaseID, chainRootID = purchaseID + 100, requesterKey = "crafter", itemID = itemID,
            quantity = 15, interface = FC.state.build, craftingOrder = true, stockpileFillPolicy = stockpileFillPolicy,
             stockpileFillQuantity = stockpileFillPolicy and 3,
            requirement = {itemID = itemID, quantity = 15, kind = "auction", source = "auction",
                estimate = false, maxUnitPrice = 100,
                maxTotalPrice = stockpileFillPolicy and (800 + selectedCopper) or 1500}}}
    end
    local parcel
    orders.GetLinkedCraftPurchase = function(id) return id == purchaseID and parcel and {parcel} or {} end
    orders.CreateProcurementTransfer = function(data)
        assert(not parcel and P.ValidateTransfer(data) and data.purchaseOrderID == purchaseID
            and data.recipientKey == "crafter" and data.itemID == itemID and data.quantity == 7,
            "the exact purchase forwards seven needed units")
        parcel = {id = purchaseID, pendingSupplyQuantity = data.quantity, procurementReceiptID = data.receiptID}
        return parcel
    end
    local function entryFor(wanted)
        for _, entry in ipairs(P.GetEntries()) do
            if entry.purchaseOrderID == wanted then return entry end
        end
    end
    FC.target = target
    local previousItems, nativeItems = C_Item, C_Item or {}
    local countCarried = nativeItems.GetItemCount
    nativeItems.GetItemCount = function(id) return carried[active] and carried[active][id] or 0 end
    C_Item = nativeItems
    login("shopper")
    local previousCraftSupport = FluxAuctionRestock.SupportsLogisticsCraftingOrder
    FluxAuctionRestock.SupportsLogisticsCraftingOrder = true
    local entry = assert(entryFor(purchaseID))
    assert(entry.stockpileFillPolicy == stockpileFillPolicy and entry.craftOrderID == purchaseID + 100,
        "an accepted fill's ingredients retain their shopping scope and the original crafter order")
    local earlier = assert(P.Begin(entry, "auction", 8, 800, 0, nil, {
        procurementKey = entry.procurementKey, actorKey = entry.job.characterKey, quantity = 8, totalCopper = 800,
    }))
    assert(P.Confirm(entry, earlier, {attemptID = 91, quantity = 8, totalCopper = 800}))
    assert(P.GetNeed(entry).toBuy == 7 and P.GetIncoming({})[itemID] == 8)
    if stockpileFillPolicy then
        assert(P.GetNeed(entry).stockpileSpendingLimit == selectedCopper)
        assert(not P.Begin(entry, "auction", selectedQuantity, selectedCopper + 1, 0, nil,
            {procurementKey = entry.procurementKey, actorKey = entry.job.characterKey,
                quantity = selectedQuantity, totalCopper = selectedCopper + 1, allowSurplus = true}),
            "a newly reviewed listing cannot exceed the remaining Stockpile ingredient budget")
    end

    local offered = {quantity = selectedQuantity, totalCopper = selectedCopper, allowSurplus = classic or nil}
    local prepared, dispatched = nil, 0
    FluxAuctionRestock.GetLogisticsState = function(request)
        if prepared and request.jobId == prepared.jobId and request.id == prepared.id
            and request.planRevision == prepared.planRevision and request.actorKey == prepared.actorKey then
            return "ready", nil, offered
        end
    end
    FluxAuctionRestock.PrepareLogistics = function(request, units, authorize, observe, explicit)
        assert(explicit and request.itemID == itemID and request.actorKey == "shopper"
            and request.craftingOrder == true and request.stockpilePolicy == nil
            and (not classic or request.allowSurplus == true) and units == 7 and authorize(request, units),
            "an explicit craft search offers current prices for the exact seven-unit shortage")
        prepared = request
        observe("state", {jobId = request.jobId, id = request.id, itemID = request.itemID,
            planRevision = request.planRevision, phase = "ready"})
        return true
    end
    FluxAuctionRestock.ExecuteLogistics = function(request, _, authorize, observe)
        dispatched = dispatched + 1
        assert(not authorize(request, selectedQuantity + 1, selectedCopper)
            and not authorize(request, selectedQuantity, selectedCopper + 1)
            and authorize(request, selectedQuantity, selectedCopper),
            "authorization binds the full displayed Classic stack or exact modern quantity at the current price")
        local native = {jobId = request.jobId, id = request.id, itemID = request.itemID,
            planRevision = request.planRevision, attemptID = 92, quantity = selectedQuantity, totalCopper = selectedCopper}
        observe("submitted", native)
        observe("confirmed", native)
        return true
    end
    assert(logistics.PrepareAuction(entry, 7, true), "a saved budget never obstructs finding an actual craft offer")
    if stockpileFillPolicy then
        offered.totalCopper = selectedCopper + 1
        local over = assert(logistics.GetAuctionNeed(entry))
        assert(not over.ready and over.reason == "overCap" and not logistics.BuyAuction(entry, 7, offered) and dispatched == 0,
            "over-budget Stockpile ingredient quotes stay visible but cannot start native checkout")
        offered.totalCopper = selectedCopper
    end
    assert(not logistics.BuyAuction(entry, 7, {quantity = selectedQuantity + 1, totalCopper = selectedCopper,
            allowSurplus = offered.allowSurplus})
        and not logistics.BuyAuction(entry, 7, {quantity = selectedQuantity, totalCopper = selectedCopper + 1,
            allowSurplus = offered.allowSurplus}) and dispatched == 0)
    assert(logistics.BuyAuction(entry, 7, offered) and dispatched == 1)
    assert(P.GetIncoming({})[itemID] == 8 + selectedQuantity and not P.GetNeed(entry),
        "receipt coverage adds seven to the existing eight while the buyer awaits both physical stacks")

    mailHandler(nil, "MAIL_CLOSED")
    mailShown, inboxTotal = true, nil
    inbox = {{copper = selectedCopper, items = {{id = itemID, quantity = selectedQuantity}}}}
    mailHandler(nil, "MAIL_SHOW")
    mailHandler(nil, "MAIL_INBOX_UPDATE")
    mailHooks.TakeInboxItem(1, 1)
    inbox[1], carried.shopper[itemID] = nil, selectedQuantity
    mailHandler(nil, "MAIL_INBOX_UPDATE")
    assert(parcel and parcel.pendingSupplyQuantity == 7 and P.GetIncoming({})[itemID] == 8,
        "collecting the full stack ships its assigned seven and preserves the earlier receipt")
    nativeItems.GetItemCount, C_Item = countCarried, previousItems
    FluxAuctionRestock.SupportsLogisticsCraftingOrder = previousCraftSupport
end

do
    local itemID, purchaseID = 991239, 157
    local oldCompare = logistics.IsAuctionCheaperForVendor
    logistics.IsAuctionCheaperForVendor = function() return false end
    FC.NetworkOrders.GetCraftPurchases = function()
        return {{id = purchaseID, chainRootID = 257, requesterKey = "crafter", itemID = itemID,
            quantity = 5, stockpileFillPolicy = stockpilePolicy, stockpileFillQuantity = 3,
            requirement = {itemID = itemID, quantity = 5, kind = "vendor", source = "vendor", estimate = true,
                maxUnitPrice = 10, maxTotalPrice = 50}}}
    end
    login("shopper")
    local entry
    for _, row in ipairs(P.GetEntries()) do if row.purchaseOrderID == purchaseID then entry = row end end
    assert(entry and entry.stockpileFillPolicy)
    local offer = {qualified = true, kind = "vendor", itemID = itemID, actorKey = FC.state.characterKey,
        unit = "item", bundleSize = 5, bundlePrice = 51}
    assert(not P.GetVendorNeed(entry, offer, true) and not P.Begin(entry, "vendor", 5, 51, 0, nil, offer, true),
        "reviewing current merchant terms cannot increase an accepted Stockpile ingredient budget")
    offer.bundlePrice = 50
    assert(P.GetVendorNeed(entry, offer, true) and P.Begin(entry, "vendor", 5, 50, 0, nil, offer, true),
        "a matching merchant bundle uses the ordinary tracked receipt")
    logistics.IsAuctionCheaperForVendor = oldCompare
end

do
    local orders = FC.NetworkOrders
    local first, second, unrelated = 158, 159, 160
    local rootID = 258
    local function purchase(id, itemID, root)
        return {id = id, chainRootID = root, requesterKey = "crafter", itemID = itemID, quantity = 2,
            stockpileFillPolicy = stockpilePolicy, stockpileFillQuantity = 3,
            requirement = {itemID = itemID, quantity = 2, kind = "vendor", source = "vendor",
                maxUnitPrice = 6, maxTotalPrice = 12, offer = {bundleSize = 1, bundlePrice = 6}}}
    end
    local bought, nextNeed, other = purchase(first, 991240, rootID), purchase(second, 991241, rootID),
        purchase(unrelated, 991242, 260)
    local purchases, deliveries = {bought, nextNeed, other}, {}
    orders.GetCraftPurchases = function() return purchases, deliveries end
    orders.GetLinkedCraftPurchase = function() return {} end
    orders.CompleteCraftPurchase = function(data)
        assert(P.ValidateTransfer(data) and data.purchaseOrderID == first)
        deliveries[rootID] = {[first] = data.quantity}
        purchases = {nextNeed, other}
        FC:Emit("NETWORK_ORDERS_CHANGED")
        return true
    end
    local function entriesForPurchase()
        local entries = {}
        for _, entry in ipairs(P.GetEntries()) do entries[entry.purchaseOrderID] = entry end
        return entries
    end

    stockpileCap, priceRevision = 6, 1
    login("crafter")
    local entries = entriesForPurchase()
    local receipt = assert(P.Begin(entries[first], "vendor", 2, 12, 0))
    assert(P.GetNeed(entries[second]).stockpileSpendingLimit == 6
        and P.GetNeed(entries[unrelated]).stockpileSpendingLimit == 12,
        "an issued sibling claim reserves the shared money but leaves separate fills unaffected")
    P.Fail(entries[first], receipt)
    assert(P.GetNeed(entries[second]).stockpileSpendingLimit == 12, "a failed purchase releases its reservation")
    receipt = assert(P.Begin(entries[first], "vendor", 2, 12, 0))
    carried.crafter[bought.itemID] = 2
    assert(P.Confirm(entries[first], receipt) and receipt.orderID == first)
    P.Publish()
    assert(not entriesForPurchase()[first] and P.GetNeed(entries[second]).stockpileSpendingLimit == 6
        and not P.Begin(entries[second], "vendor", 2, 12, 0),
        "a settled sibling purchase remains in the spending cap when its shopping row closes")
    stockpileCap, priceRevision = 3, 2
    local need = assert(P.GetNeed(entries[second]))
    assert(need.stockpileSpendingLimit == 0 and need.stockpilePriceRevision == 2,
        "revising a cap cannot undo previously paid costs")
    stockpileCap, priceRevision = 10, 3
    assert(P.GetNeed(entries[second]).stockpileSpendingLimit == 12, "raising a cap never raises a child's approval")
    FC.state.db.craftProcurement.rows[entries[first].procurementKey] = nil
    P.Publish()
    assert(P.GetNeed(entries[second]).stockpileCheckoutBlocked and not P.Begin(entries[second], "vendor", 1, 0, 0),
        "an old delivered purchase with missing cost fails closed under a finite cap")
    stockpileCap, priceRevision = nil, 4
    assert(P.GetNeed(entries[second]).stockpileSpendingLimit == 12
        and not P.GetNeed(entries[second]).stockpileCheckoutBlocked,
        "a valid uncapped fill keeps its original child ceiling")
    priceRevision = nil
    assert(P.GetNeed(entries[second]).stockpileCheckoutBlocked, "a stale policy disables its checkout")

    local itemID, groupFirst, groupSecond = 991243, 161, 162
    local groupA, groupB = purchase(groupFirst, itemID, 261), purchase(groupSecond, itemID, 261)
    purchases, deliveries = {groupA, groupB}, {}
    stockpileCap, priceRevision = 5, 5
    P.Publish()
    entries = entriesForPurchase()
    local shares = {{entry = entries[groupFirst], quantity = 2, totalCopper = 12},
        {entry = entries[groupSecond], quantity = 2, totalCopper = 12}}
    local offer = {qualified = true, kind = "vendor", itemID = itemID, actorKey = "crafter", unit = "items",
        bundlePrice = 6, bundleSize = 1, exactQuantity = true}
    assert(P.GetVendorNeed(shares[1].entry, offer) and P.GetVendorNeed(shares[2].entry, offer)
        and not P.BeginVendorGroup(shares, 4, 24, 0, offer),
        "together the provisional shares of a vendor purchase must fit the shared cap")
    stockpileCap, priceRevision = 8, 6
    assert(P.BeginVendorGroup(shares, 4, 24, 0, offer), "an edited cap admits a group at its exact total")
end

print("Cross-character procurement receipts, balances, and collection passed")
