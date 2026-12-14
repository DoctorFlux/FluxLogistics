-- This fixture owns the native observations and actions. Both addons' approval,
-- parcel preparation, custody ledger and collection evidence stay in production code.
local setup = dofile("Tests/ui_fixture.lua")
local companion, flush, stock = setup("classic")
local fluxRoot = os.getenv("FLUXUI_ROOT") or "../_FluxUI"
local function loadFluxUI(path, owner)
    assert(loadfile(fluxRoot .. "/" .. path))("_FluxUI", owner)
end

local itemID, quantity, copper = 610, 5, 23
local link = "|Hitem:610:0:2|h[Stockpile listing]|h"
local sibling = "|Hitem:610:0:3|h[Similar listing]|h"
local buyer, banker = "Buyer-Realm", "Banker-Realm"
local guid = {[buyer] = "Player-1-00000001", [banker] = "Player-1-00000002"}
local actor, at, wallet = buyer, 1760000000, 100000
local saved, settings, handlers, hooks = {}, {}, {}, {}
local bags, mail = {[buyer] = {}, [banker] = {}}, {[buyer] = {}, [banker] = {}}
local auctionOpen, mailboxOpen, hardware = false, false, false
AuctionFrame = {IsShown = function() return auctionOpen end, IsVisible = function() return auctionOpen end}
-- Confirmation events arrive before native watchdogs in this scenario.
C_Timer.NewTimer = function(_, callback)
    return {callback = callback, Cancel = function(self) self.callback = nil end}
end
local queries, bids, generation = 0, 0, 1
local initialPrice = 19
local offers = {{link = sibling, total = initialPrice - 1}, {link = link, total = initialPrice}}
local function emit(event, ...)
    local callbacks = {}
    for _, callback in ipairs(handlers[event] or {}) do callbacks[#callbacks + 1] = callback end
    for _, callback in ipairs(callbacks) do callback(event, ...) end
end
local function carried(identity)
    local count = 0
    for _, stack in pairs(bags[actor]) do
        if not identity or Flux.AcquisitionCosts.GetIdentity(stack.hyperlink) == identity then
            count = count + stack.stackCount
        end
    end
    return count
end
local function publishBags()
    generation = generation + 1
    stock[itemID] = carried()
    companion:Emit("INVENTORY_CHANGED")
    flush()
end
local function attachStack(itemLink, count)
    return {itemID = itemID, hyperlink = itemLink, stackCount = count, isBound = false, isLocked = false}
end
local function envelope(sender, subject, ...)
    return {sender = sender, subject = subject, items = {...}}
end
local function inboxCount(identity)
    local count = 0
    for _, letter in ipairs(mail[actor]) do
        for _, item in ipairs(letter.items) do
            if not identity or Flux.AcquisitionCosts.GetIdentity(item.hyperlink) == identity then
                count = count + item.stackCount
            end
        end
    end
    return count
end

function GetItemInfo() return "Stockpile listing", link end
function GetServerTime() return at end
function GetTime() return 100 end
function GetCurrentRegion() return 1 end
function GetMoney() return wallet end
function UnitGUID() return guid[actor] end
function UnitFullName() return actor:match("^(.-)%-(.*)$") end
function InCombatLockdown() return false end
function CanSendAuctionQuery() return auctionOpen end
function QueryAuctionItems(name, _, _, page, _, _, all, exact)
    assert(auctionOpen and name == "Stockpile listing" and page == 0 and not all and exact)
    queries = queries + 1
    if hooks.QueryAuctionItems then hooks.QueryAuctionItems() end
end
function GetNumAuctionItems() return #offers, #offers end
function GetAuctionItemInfo(kind, slot)
    assert(kind == "list")
    local offer = offers[slot]
    return "Stockpile listing", 1, quantity, 1, true, 1, nil, 1, 1, offer.total, 0, false,
        nil, "Seller", "Seller-Realm", 0, itemID, true
end
function GetAuctionItemLink(kind, slot)
    assert(kind == "list")
    return offers[slot].link
end
function PlaceAuctionBid(kind, slot, payment)
    assert(hardware and auctionOpen and kind == "list" and offers[slot].link == link and payment == copper)
    wallet, bids = wallet - payment, bids + 1
end
ERR_AUCTION_BID_PLACED = "Fixture auction acknowledgment"
function hooksecurefunc(name, callback)
    assert(name ~= "PlaceAuctionBid", "the native bid must remain unhooked")
    hooks[name] = callback
end
function GetInboxNumItems() return #mail[actor], #mail[actor] end
function GetInboxHeaderInfo(index)
    local box = mail[actor][index]
    if box then return nil, nil, box.sender, box.subject, 0, 0, 29, #box.items end
end
function GetInboxItem(index, slot)
    local item = mail[actor][index] and mail[actor][index].items[slot]
    if item then return "Stockpile listing", item.itemID, 1, item.stackCount end
end
function GetInboxItemLink(index, slot)
    local item = mail[actor][index] and mail[actor][index].items[slot]
    return item and item.hyperlink
end
local takeCalled
function TakeInboxItem(index, slot)
    assert(mailboxOpen and mail[actor][index].items[slot])
    takeCalled = {index, slot}
    if hooks.TakeInboxItem then hooks.TakeInboxItem(index, slot) end
end

local function snapshot()
    local result = {currentOwner = actor, characters = Flux.AccountInventory.GetCharacters(), items = {}}
    for owner, stacks in pairs(bags) do
        for slot, item in pairs(stacks) do
            result.items[#result.items + 1] = {itemID = itemID, owner = owner, source = "bags", container = 0, slot = slot,
                identity = Flux.AcquisitionCosts.GetIdentity(item.hyperlink), link = item.hyperlink, quantity = item.stackCount}
        end
        for _, box in ipairs(mail[owner]) do
            for _, item in ipairs(box.items) do
                result.items[#result.items + 1] = {itemID = itemID, owner = owner, source = "mail",
                    identity = Flux.AcquisitionCosts.GetIdentity(item.hyperlink), link = item.hyperlink, quantity = item.stackCount}
            end
        end
    end
    return result
end
local draft = {}
Flux = {
    Client = {branch = "classic", expansion = "era"}, Cap = {HasLegacyAuctionHouse = function() return true end},
    Inventory = {
        IsReliable = function() return true end, IsMailboxOpen = function() return mailboxOpen end,
        GetLiveCount = function(id) return id == itemID and carried() or 0 end,
        GetSnapshotGeneration = function() return generation end, Containers = {IsCarriedBag = function(bag) return bag == 0 end},
        Store = {GetSyncDB = function() return saved end, GetCurrentCharacterName = function() return actor end,
            GetCharacter = function(key) return {mail = mail[key]} end},
        Mail = {
            -- The empty inbox was observed before opening the Auction House.
            HasObservedInbox = function() return true end, GetCount = function() return inboxCount() end,
            GetObservedVariantCount = function(_, itemLink) return inboxCount(Flux.AcquisitionCosts.GetIdentity(itemLink)), 0 end,
        },
    },
    Item = {GetInfo = function() return "Stockpile listing", link, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, 0 end},
    Container = {GetItemInfo = function(_, slot) return bags[actor][slot] end},
    Events = {
        Register = function(event, callback)
            handlers[event] = handlers[event] or {}
            handlers[event][#handlers[event] + 1] = callback
        end,
        Unregister = function(event, callback)
            local callbacks = handlers[event]
            for index, handler in ipairs(callbacks or {}) do
                if handler == callback then table.remove(callbacks, index); break end
            end
        end,
    },
    Mail = {
        FillDraft = function(recipient, subject) draft.recipient, draft.subject = recipient, subject; return true end,
        AttachBagItem = function(_, slot)
            local item = assert(bags[actor][slot])
            draft[#draft + 1] = {identity = Flux.AcquisitionCosts.GetIdentity(item.hyperlink), count = item.stackCount, stack = item}
            return true
        end,
    },
    MailStorage = {
        IsOpen = function() return mailboxOpen end, IsBusy = function() return false end,
        Recipients = function() return {{profileKey = banker, address = banker, eligible = true}} end,
        Transfer = {
            DraftReady = function() return not draft.subject end,
            Draft = function() return {draft[1], draft[2]} end,
            HasMoney = function() return false end,
            Identity = function(itemLink) return Flux.AcquisitionCosts.GetIdentity(itemLink) end,
            BagStock = function(wanted)
                local counts = {}
                for identity in pairs(wanted) do counts[identity] = carried(identity) end
                return counts
            end,
        },
    },
}
MailFrame = {IsShown = function() return mailboxOpen end}
SendMailFrame = MailFrame
FluxRestock = {Inv = Flux.Inventory}
FluxRestockSettings = {Get = function() return settings end}
FluxItemClass = {GetName = GetItemInfo}
FluxVendorAuto = {GetRestockTargetItems = function() return {} end}
FluxAuctionRestock = nil
local owner = {Flux = Flux}
loadFluxUI("Inventory/AcquisitionCosts.lua", owner)
loadFluxUI("Inventory/AccountInventory.lua", owner)
loadFluxUI("Inventory/Restock/Auction/FluxAuctionRestockLocale.lua", owner)
loadFluxUI("Inventory/Restock/Auction/FluxAuctionRestockData.lua", owner)
loadFluxUI("Inventory/Restock/Auction/FluxAuctionRestockPrices.lua", owner)
loadFluxUI("Inventory/Restock/Auction/FluxAuctionRestockCraft.lua", owner)
loadFluxUI("Inventory/Restock/Auction/FluxAuctionRestock.lua", owner)
loadFluxUI("Mail/AccountTransfer.lua", owner)
loadFluxUI("Mail/AccountTransferReceipts.lua", owner)
local ledger, account = Flux.AcquisitionCosts, Flux.AccountInventory
local identity, otherIdentity = ledger.GetIdentity(link), ledger.GetIdentity(sibling)
local buyerOwner, bankerOwner = ledger.OwnerForGUID(guid[buyer]), ledger.OwnerForGUID(guid[banker])
account.GetCurrentCharacterID = function() return actor end
account.GetCharacters = function()
    return {{id = buyer, key = buyer, guid = guid[buyer], costOwner = buyerOwner, current = actor == buyer, roles = {}},
        {id = banker, key = banker, guid = guid[banker], costOwner = bankerOwner, current = actor == banker,
            roles = {banker = true, stockpile = true}}}
end
account.GetReachableCharacters = account.GetCharacters
account.GetCharacterSpace = function() return 12 end
account.Snapshot = snapshot
companion.state.characterKey = buyer
companion.Network = {CanAuctionItem = function(id) return id == itemID end}
local routeActors = {[buyer] = {key = buyer, mailRecipient = "Buyer"}, [banker] = {key = banker, mailRecipient = "Banker"}}
local routed, routeCalls = nil, 0
companion.NetworkInventory = {
    GetCurrentActor = function() return routeActors[actor] end,
    GetActor = function(key) return routeActors[key] end,
}
companion.NetworkOrders = {
    SameWorld = function(a, b) return a and b end,
    CreateProcurementTransfer = function(data)
        routeCalls = routeCalls + 1
        assert(Flux.AcquisitionCosts.GetIdentity(link) == data.requestedIdentity and data.recipientKey == banker
            and data.quantity == quantity and companion.Logistics.ValidateStockpilePurchaseDelivery(data),
            "only the picked-up Stockpile purchase routes to its assigned character")
        routed = data
        return {id = 331}
    end,
}
companion.Clients.GetCraftBagCapacity = function(_, _, count) return count end
companion.InventoryAdapter.CraftVariantKey = function(_, itemLink) return ledger.GetIdentity(itemLink) end
companion.InventoryAdapter.CountVariant = function(_, key) return carried(key) end
companion.InventoryAdapter.GetStatus = function()
    return {ready = true, reliable = true, source = "builtin", sourceGeneration = 1, bagGeneration = generation}
end
assert(loadfile("FluxCraft/Stockpile.lua"))("FluxLogistics", companion)
local stockpile, logistics, queue = companion.Stockpile, companion.Logistics, companion.Queue
assert(account.RegisterActions({version = 1, GetStockpilePolicy = stockpile.GetPolicyForItem,
    GetStockHolds = function() return function() return 0, 0 end end}))
assert(stockpile.SetPolicy(itemID, {target = quantity, hardCap = 4, link = link, budget = 30}))
local policy = stockpile.GetPolicy(itemID)

local charQueue = {}
assert(queue.Initialize(charQueue))
local deferred = assert(stockpile.QueueDeferredPurchase(policy))
local deferredKey = stockpile.GetPurchasePolicyKey(deferred)
assert(deferred.goal.stockpileAwaitingQuote and deferred.requirements[1].quantity == quantity
    and not deferred.requirements[1].maxTotalPrice and queries == 0 and bids == 0,
    "ordering with the Auction House closed records only the shortage")
assert(not stockpile.QueueDeferredPurchase(policy) and #queue.GetOpenJobs() == 1, "an existing fill prevents duplicates")
assert(queue.Initialize(charQueue))

auctionOpen = true
emit("AUCTION_HOUSE_SHOW")
local entries = logistics.GetAuctionShoppingEntries()
assert(#entries == 1 and entries[1].job == deferred and entries[1].quantity == quantity)
local entryBefore, needBefore = logistics.GetStockpileCheckout(deferredKey)
assert(entryBefore.job == deferred and needBefore.stockpileCanRefresh and needBefore.stockpileNeedsNewQuote
    and not needBefore.ready and not logistics.SelectStockpileCheckout(deferred),
    "the saved row becomes available to Find without pre-authorizing a price")
local job
assert(logistics.RefreshStockpilePurchase(deferred, function(replacement) job = replacement end))
emit("AUCTION_ITEM_LIST_UPDATE")
assert(job and job.replaces == deferred.id and not job.goal.stockpileAwaitingQuote and bids == 0
    and job.goal.stockpileListing.itemLink == link and job.goal.stockpileListing.total == initialPrice,
    "review replaces the request with an exact offer and spends nothing")
local policyKey = stockpile.GetPurchasePolicyKey(job)
assert(policyKey and not logistics.GetStockpileCheckout("stockpile/610/999"))
local entry = assert(logistics.GetStockpileCheckout(policyKey))
assert(entry.job == job and bids == 0)
emit("AUCTION_ITEM_LIST_UPDATE")
local readyEntry, ready = logistics.GetStockpileCheckout(policyKey)
assert(readyEntry.job == job and ready.ready and ready.quote.totalCopper == initialPrice and ready.quote.quantity == quantity)
local shown = {jobID = job.id, requirementID = readyEntry.id, planRevision = job.planRevision,
    stockpilePriceRevision = stockpile.GetPurchasePriceRevision(policyKey),
    quantity = ready.quote.quantity, totalCopper = ready.quote.totalCopper}
hardware = true
shown.totalCopper = initialPrice + 1
assert(not logistics.BuyStockpileCheckout(policyKey, shown) and bids == 0,
    "the cell cannot buy after its shown quote changes")
shown.totalCopper, shown.jobID = initialPrice, job.id + 1
assert(not logistics.BuyStockpileCheckout(policyKey, shown) and bids == 0,
    "a matching quote cannot authorize a different job")
shown.jobID = job.id
assert(stockpile.SetPriceCap(policy, 3))
assert(stockpile.GetPurchasePolicyKey(job) == policyKey, "repricing keeps the original order")
assert(not logistics.BuyStockpileCheckout(policyKey, shown) and bids == 0,
    "a cap edit expires the displayed quote")
local replacement, refreshReason
local function reviewed(newJob, reason) replacement, refreshReason = newJob, reason end
assert(logistics.RefreshStockpilePurchase(job, reviewed))
emit("AUCTION_ITEM_LIST_UPDATE")
assert(not replacement and refreshReason == "noOffer" and queue.GetOpenJobs()[1] == job and bids == 0,
    "a lower cap keeps the pending order when no new offer qualifies")
assert(stockpile.SetPriceCap(stockpile.GetPolicy(itemID), nil))
local _, withoutCap = logistics.GetStockpileCheckout(policyKey)
assert(withoutCap.stockpileHasNoMaxPrice and not withoutCap.stockpileCheckoutBlocked
    and withoutCap.stockpileNeedsNewQuote and not withoutCap.ready and queue.GetOpenJobs()[1] == job,
    "clearing the cap expires the old offer but leaves the original fill available for a new quote")
assert(not logistics.BuyStockpileCheckout(policyKey, shown) and bids == 0,
    "removing the max price never approves an old Buy click")
policy = stockpile.GetPolicy(itemID)
offers[2].total = copper
assert(logistics.RefreshStockpilePurchase(job, reviewed))
emit("AUCTION_ITEM_LIST_UPDATE")
assert(replacement and replacement ~= job and job.status == "replaced" and queue.GetOpenJobs()[1] == replacement
    and #queue.GetOpenJobs() == 1 and bids == 0, "a fill with no max price prepares the exact whole listing without buying")
job = replacement
emit("AUCTION_ITEM_LIST_UPDATE")
local refreshedEntry, refreshed = logistics.GetStockpileCheckout(policyKey)
assert(refreshedEntry.job == job and refreshed.ready and refreshed.quote.totalCopper == copper)
assert(not logistics.BuyStockpileCheckout(policyKey, shown) and bids == 0, "the previous Buy cannot authorize the replacement")
shown.jobID, shown.planRevision = job.id, job.planRevision
shown.stockpilePriceRevision, shown.totalCopper = stockpile.GetPurchasePriceRevision(policyKey), refreshed.quote.totalCopper
assert(logistics.BuyStockpileCheckout(policyKey, shown))
hardware = false
assert(bids == 1 and wallet == 100000 - copper and not ledger.GetSummary(identity, buyerOwner))
emit("CHAT_MSG_SYSTEM", ERR_AUCTION_BID_PLACED)
emit("CHAT_MSG_SYSTEM", ERR_AUCTION_BID_PLACED)
assert(job.requirements[1].auctionAwaiting == quantity and ledger.GetSummary(identity, buyerOwner).remainingCopper == copper)
assert(not logistics.RefreshStockpilePurchase(job, reviewed) and bids == 1,
    "a submitted and confirmed purchase keeps its original receipt and cannot be re-quoted")
assert(stockpile.GetFacts(policy).need == 0 and stockpile.GetFacts(policy).budget == 7,
    "confirmed checkout covers the target once while the auction mail is outstanding")
auctionOpen = false
emit("AUCTION_HOUSE_CLOSED")

mailboxOpen = true
mail[buyer] = {envelope("Auction House", "Auction won: Stockpile listing", attachStack(link, quantity))}
assert(logistics.GetAuctionNeed(assert(queue.GetRequirements(job)[1])).pendingMail == quantity)
bags[buyer][3] = attachStack(sibling, 5)
publishBags()
assert(job.requirements[1].auctionAwaiting == quantity and routeCalls == 0,
    "a sibling bag gain neither credits nor routes the auction parcel")
TakeInboxItem(1, 1)
assert(takeCalled[1] == 1 and takeCalled[2] == 1)
mail[buyer] = {}
bags[buyer][1], bags[buyer][2] = attachStack(link, 3), attachStack(link, 2)
publishBags()
assert(job.status == "complete" and stockpile.GetFacts(policy).physical == quantity)
assert(routeCalls == 1 and routed and job.goal.stockpileRoute.orderID == 331
    and not logistics.ValidateStockpilePurchaseDelivery(routed), "a confirmed pickup queues exactly one tracked handoff")
publishBags()
assert(routeCalls == 1, "an inventory refresh cannot route the same purchase again")

local plan = assert(account.PreviewStockpileTransfer(snapshot(), {itemID = itemID, identity = identity, link = link}))
assert(plan.quantity == quantity and plan.copper == copper and #plan.parcels == 1)
assert(plan.parcels[1].recipient == banker and #plan.parcels[1].stacks == 2,
    "the account's Stockpiler assignment resolves replenishment without an item destination")
assert(account.BeginStorageTransfer(plan) and account.StageNextStorageParcel(plan, 1) == 2)
local subject = assert(draft.subject)
assert(not ledger.GetMailTransfer(subject) and ledger.GetSummary(identity, buyerOwner).remainingCopper == copper)
local scheduled, nativeSends = 0, 0
Flux.Timer = {After = function(delay, callback)
    scheduled = scheduled + 1
    C_Timer.After(delay, callback)
end}
Flux.Mail.IsExpandedSendActive = function() return mailboxOpen and actor == buyer end
SendMailMailButton = {
    IsEnabled = function() return true end,
    Click = function() nativeSends = nativeSends + 1 end,
}
account.ObserveStorageTransferSend(banker, subject)
local firstBatch = saved.AccountMailBatches.active[buyer].id
local waitingPlan = assert(account.PreviewStorageTransfer({
    itemID = itemID, owner = buyer, source = "bags", container = 0, slot = 3,
    identity = otherIdentity, link = sibling, quantity = 5,
}, nil, banker))
local approved, status = account.BeginStorageTransfer(waitingPlan, "ordinary")
local waiting = assert(account.ListQueuedStorageTransfers()[1])
assert(approved and status == "queued" and waiting.id ~= firstBatch and waiting.delivery == "ordinary"
    and waiting.quantity == 5 and waiting.recipient == banker and account.GetStorageTransferPlan() == plan,
    "a disjoint ordinary plan waits under its own ID while the Stockpile send is in flight")
flush()
assert(#draft == 2 and scheduled == 0 and nativeSends == 0,
    "approving a waiting plan does not touch the Stockpile draft or schedule a send")

bags[buyer][1], bags[buyer][2] = nil, nil
mail[banker] = {envelope(buyer, subject, draft[1].stack, draft[2].stack)}
draft = {}
account.ConfirmStorageTransferSend(true)
assert(ledger.GetMailTransfer(subject).remaining == quantity and ledger.GetSummary(identity, buyerOwner).known == 0)
local promoted, index, blocked, unresolved, delivery = account.GetStorageTransferPlan()
flush()
assert(promoted and promoted ~= plan and index == 1 and not blocked and not unresolved and delivery == "ordinary"
    and saved.AccountMailBatches.active[buyer].id == waiting.id and account.GetQueuedStorageTransferCount() == 0,
    "the first waiting approval becomes current without reusing the completed Stockpile batch ID")
assert(not next(draft) and scheduled == 0 and nativeSends == 0 and #mail[banker] == 1,
    "promotion does not attach or send the waiting parcel")
assert(account.StageNextStorageParcel(promoted, index) == 1 and #draft == 1
    and draft[1].identity == otherIdentity and nativeSends == 0 and scheduled == 0,
    "only explicit preparation attaches the waiting exact variant")
draft = {}
Flux.Timer, Flux.Mail.IsExpandedSendActive, SendMailMailButton = nil, nil, nil
actor, companion.state.characterKey = banker, banker
loadFluxUI("Inventory/AcquisitionCosts.lua", owner)
loadFluxUI("Mail/AccountTransferReceipts.lua", owner)
ledger = Flux.AcquisitionCosts
local receipts = Flux.Mail.AccountTransferReceipts
assert(ledger.GetMailTransfer(subject).items[identity].stockpile, "banker opens the same saved Stockpile parcel")
local first = assert(receipts.Take(1, 1))
table.remove(mail[banker][1].items, 1)
emit("MAIL_SUCCESS", itemID)
assert(not first.settled and ledger.GetMailTransfer(subject).remaining == quantity)
bags[banker][3] = attachStack(sibling, 3)
emit("BAG_UPDATE_DELAYED")
assert(not first.settled, "a sibling gain cannot account for the exact mail receipt")
bags[banker][1] = attachStack(link, 3)
emit("BAG_UPDATE_DELAYED")
assert(first.settled and ledger.GetMailTransfer(subject).remaining == 2)
local second = assert(receipts.Take(1, 1))
mail[banker] = {}
bags[banker][2] = attachStack(link, 2)
emit("MAIL_SUCCESS", itemID)
emit("BAG_UPDATE_DELAYED")
assert(second.settled and not ledger.GetMailTransfer(subject))
local basis = ledger.GetSummary(identity, bankerOwner)
assert(basis.known == quantity and basis.remainingCopper == copper and not ledger.GetSummary(otherIdentity, bankerOwner))
local history = account.GetStorageTransferHistory()
assert(#history == 3 and history[1].costCopper + history[2].costCopper == copper
    and history[1].stockpile[identity] and history[2].stockpile[identity], "both partial receipts retain the Stockpile route and full copper")
emit("MAIL_SUCCESS", itemID)
assert(#account.GetStorageTransferHistory() == 3 and ledger.GetSummary(identity, bankerOwner).remainingCopper == copper)
local finalFacts = stockpile.GetFacts(policy)
assert(finalFacts.stored == quantity and finalFacts.destination.id == banker and finalFacts.need == 0,
    "the banker holds the source policy's exact target after collection")
local acquisitions, received = 0, 0
for _, row in ipairs(account.GetStockpileHistory(identity)) do
    if row.kind == "purchase" then
        assert(row.policy == "stockpile/610/1" and row.owner == buyer and row.copper == copper and row.quantity == quantity)
        acquisitions = acquisitions + 1
    elseif row.kind == "received" and row.destination == banker then
        received = received + row.quantity
    end
end
assert(acquisitions == 1 and received == quantity, "Stockpile history links one exact purchase to the banker receipts")
print("Stockpile auction, exact account parcel and banker collection preserve 23 copper")
