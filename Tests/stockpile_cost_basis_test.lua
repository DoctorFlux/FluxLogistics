local capacity, jobs = 1000, {}
local ns = {
    state = {ready = true, characterKey = "Buyer", db = {}},
    Clients = { GetCraftBagCapacity = function() return capacity end },
    Queue = {
        GetOpenJobs = function() return jobs end,
        GetAcquisitionJobs = function() return jobs end,
        IsClearing = function(job) return job.clearRequested end,
        PurchaseRemaining = function(_, req) return req.remaining or req.quantity end,
    },
    InventoryAdapter = { GetStatus = function() return {reliable = true} end },
}
function ns:Emit() end
local stockpileReady
function ns:On(event, listener)
    if event == "READY" then stockpileReady = listener end
end
local function load(name) return assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns) end
GetMoney = function() return 10000000 end
local book = { itemID = 5, complete = true, commodity = true, offers = { {quantity = 600, unitPrice = 10000} } }
local exactBook, queuedListing
local snapshot = { changes = 0, characters = { {id = "herb", name = "HerbBank"} }, items = {
    {itemID = 5, quantity = 50, source = "bags", owner = "herb", identity = "item:5"},
    {itemID = 5, quantity = 10, source = "mail", identity = "item:5"},
    {itemID = 5, quantity = 8, source = "storage", owner = "herb", identity = "item:5"},
} }
Flux = {
    AccountInventory = { Snapshot = function() return snapshot end, GetStorageDestination = function() end },
    AcquisitionCosts = {
        GetCurrentOwner = function() return "BuyerCostOwner" end,
        GetIdentity = function(link) return link end,
        GetSummary = function(identity) if identity == "item:5" then return {known = 20, unitCopper = 6000, remainingCopper = 120000} end end,
    },
}
function ns.AccountPrice(itemID)
    assert(itemID == 5)
    return {totalCopper = 10000}
end
ns.Logistics = {
    GetObservedAuctionBook = function(_, exact) if not exact then return book end; return exactBook end,
    IsSameAuctionListing = function(first, second)
        return second and first.itemLink == second.itemLink and first.auctionID == second.auctionID
            and first.seller == second.seller and first.quantity == second.quantity and first.total == second.total
    end,
    GetObservedAuctionPrice = ns.AccountPrice,
    QueueFinishedPurchase = function(itemID, quantity, _, copper, key, listing)
        if listing then
            assert(itemID == 7 and quantity == 4 and copper == 23 and key == "stockpile/7/1")
            queuedListing = listing
        else
            assert(itemID == 5 and quantity == 600 and copper == 6000000 and key == "stockpile/5/1")
        end
        local job = {id = itemID, goal = {finishedPurchase = key, stockpileListing = listing}, requirements = {
            {kind = "auction", quantity = quantity, maxTotalPrice = copper},
        }}
        jobs[#jobs + 1] = job
        return job, nil, true
    end,
}
load("Locale")
load("Planner")
load("Pricing")
load("Stockpile")
local stockpile, pricing = ns.Stockpile, ns.Pricing
local registeredDrop
SlashCmdList = {}
Flux.AccountInventory.RegisterStockpileEditor = function(open, receive, layout)
    assert(open == stockpile.Open and type(receive) == "function")
    assert(layout.width == 600 and layout.height == 370, "the paired host reserves the compact editor dimensions")
    registeredDrop = receive
end
stockpileReady()
assert(registeredDrop and SlashCmdList.FLUXSTOCKPILE, "Stockpile owns its standalone and Account Inventory registration")
assert(stockpile.SetPolicy(5, {target = 1000, hardCap = 15000, destination = "herb", link = "item:5", sessionQuantity = 800}))
assert(stockpile.SetCategoryDefaults("herbs", {target = 85, hardCap = 10, minimumReserve = 9}))
assert(stockpile.SetPolicy(606, {category = "herbs"}) and stockpile.GetPolicy(606).hardCap == nil,
    "a category can set the target without giving it a price limit")
assert(stockpile.SetCategoryDefaults("priced-herbs", {target = 85, hardCap = 10}, true))
assert(stockpile.SetPolicy(606, {category = "priced-herbs", hardCap = 0}) and stockpile.GetPolicy(606).hardCap == nil,
    "explicit zero also clears a category's positive price default")
ns.state.db.stockpile.items[606], ns.state.db.stockpile.categories["priced-herbs"] = nil, nil
assert(stockpile.SetPolicy(6, {category = "herbs", hardCap = 20}))
assert(stockpile.GetPolicy(6).target == 85 and stockpile.GetPolicy(6).minimumReserve == 9
    and stockpile.GetPolicy(6).hardCap == 20)
do
    local carried, reliable = 2, true
    Flux.Inventory = {IsReliable = function() return reliable end, GetLiveCount = function(id, opts)
        assert(id == 8 and opts.bags == true and opts.charges == false)
        return carried
    end}
    assert(stockpile.GetDisenchantProtection(5) == "stockpile", "legacy saved policy defaults to protection")
    assert(stockpile.GetDisenchantProtection(8) == nil, "unmanaged equipment follows its normal rules")
    assert(stockpile.SetCategoryDefaults("disenchant", {target = 10, minimumReserve = 2, allowDisenchant = true}))
    assert(stockpile.SetPolicy(8, {category = "disenchant", hardCap = 10}))
    assert(stockpile.GetPolicy(8).allowDisenchant == true)
    assert(stockpile.GetDisenchantProtection(8) == "stockpile_reserve" and stockpile.IsProtected(8))
    carried = 3
    assert(stockpile.GetDisenchantProtection(8) == nil, "a single cast can use one unit above the reserve")
    reliable = false
    assert(stockpile.GetDisenchantProtection(8) == "stockpile_reserve", "unreliable inventory cannot spend the reserve")
    assert(stockpile.SetPolicy(8, {category = "disenchant", hardCap = 10, allowDisenchant = false, allowSelling = true}))
    assert(stockpile.GetDisenchantProtection(8) == "stockpile" and stockpile.IsProtected(8),
        "selling permission cannot release a reserved item into the automatic junk worklist")
    assert(stockpile.SetPolicy(8, {target = 10, hardCap = 10, allowSelling = true}))
    assert(stockpile.GetDisenchantProtection(8) == "stockpile" and not stockpile.IsProtected(8),
        "a no-reserve selling exception restores normal junk rules independently of disenchanting")
    assert(stockpile.SetPolicy(8, {target = 10, hardCap = 10, enabled = false}))
    assert(stockpile.GetDisenchantProtection(8) == nil and not stockpile.IsProtected(8))
    assert(stockpile.SetPolicy(8, {target = 10, hardCap = 10, link = "item:8:5",
        allowDisenchant = true, minimumReserve = 2}))
    carried, reliable = 9, true
    local exact
    ns.InventoryAdapter.CraftVariantKey = function(id, link) assert(id == 8); return link end
    ns.InventoryAdapter.CountVariant = function(_, identity) assert(identity == "item:8:5"); return exact end
    assert(stockpile.GetDisenchantProtection(8, "item:8:5") == "stockpile_reserve")
    exact = 2
    assert(stockpile.GetDisenchantProtection(8, "item:8:5") == "stockpile_reserve",
        "matching-item siblings do not satisfy the exact disenchant reserve")
    assert(stockpile.GetDisenchantProtection(8, "item:8:6") == nil, "a verified sibling has its own policy")
    assert(stockpile.GetDisenchantProtection(8, "item:8") == "stockpile_reserve", "an ambiguous link cannot bypass protection")
    exact = 3
    assert(stockpile.GetDisenchantProtection(8, "item:8:5") == nil, "one exact copy above the reserve can be used")
    ns.InventoryAdapter.CraftVariantKey, ns.InventoryAdapter.CountVariant = nil, nil
    Flux.Inventory = nil
end
do
    assert(stockpile.GetRestockProtection(5) == nil, "old policies allow ordinary restock without a reserve")
    local allowed, reserve = stockpile.GetRestockProtection(6)
    assert(allowed == true and reserve == 9, "category minimum reserve applies to ordinary bank restock")
    assert(stockpile.SetPolicy(9, {category = "herbs", hardCap = 10, allowRestock = false}))
    allowed, reserve = stockpile.GetRestockProtection(9)
    assert(allowed == false and reserve == 9, "permit and reserve remain distinct policy facts")
    assert(stockpile.SetPolicy(9, {target = 10, hardCap = 10, allowRestock = false, enabled = false}))
    assert(stockpile.GetRestockProtection(9) == nil, "disabling the policy restores existing bank behavior")
end
do
    assert(not stockpile.SetCategoryDefaults("bad-source", {acquisitionSource = "estimate"}))
    assert(stockpile.SetCategoryDefaults("vendor-consumables", {target = 12, acquisitionSource = "vendor"}))
    assert(stockpile.SetPolicy(617, {category = "vendor-consumables", hardCap = 0, link = "item:617:2",
        sessionCopper = 20, sessionQuantity = 10}))
    local vendorPolicy = stockpile.GetPolicy(617)
    assert(vendorPolicy.acquisitionSource == "vendor" and vendorPolicy.hardCap == nil,
        "merchant policy inherits the source and treats zero as no maximum")
    assert(stockpile.GetPolicy(5).acquisitionSource == nil, "older policies retain the default Auction House path")
    local offer = {actorKey = "Buyer", offerId = "vendor:shop:617", locationKey = "vendor:shop",
        marketContext = "vendor:shop", kind = "vendor", itemID = 617, itemLink = "item:617:2", slot = 4,
        qualified = true, unit = "item", bundleSize = 2, bundlePrice = 7, availableUnits = 9,
        exactQuantity = true, maxPurchaseUnits = 5}
    Flux.RestockPolicy = {GetAcquisitions = function(id, actor)
        assert(id == 617 and actor == "Buyer")
        return {offer}
    end}
    local queued = 0
    ns.Logistics.QueueFinishedVendorPurchase = function(id, quantity, link, copper, key, approval)
        assert(id == 617 and quantity == 5 and link == "item:617:2" and copper == 18
            and key == "stockpile/617/1" and approval == offer)
        queued = queued + 1
        local job = {id = 617, rootItemID = 617, characterKey = "Buyer", goal = {finishedPurchase = key,
            stockpileVendorOffer = approval}, requirements = {{kind = "vendor", quantity = quantity, maxTotalPrice = copper}}}
        jobs[#jobs + 1] = job
        return job, nil, true
    end
    assert(not stockpile.GetOpportunity(vendorPolicy, {need = 12, budget = 1}), "no budget permits no purchase")
    local affordable = assert(stockpile.GetOpportunity(vendorPolicy, {need = 12, budget = 7}))
    assert(affordable.quantity == 2 and affordable.total == 7 and affordable.cap == nil,
        "an uncapped merchant offer stays within the budget and buys an exact quantity")
    capacity = 2
    assert(stockpile.GetOpportunity(vendorPolicy).quantity == 2, "vendor quote fits carried output space")
    capacity = 1000
    offer.exactQuantity = nil
    assert(not stockpile.GetOpportunity(vendorPolicy), "clients without exact merchant quantities lack a managed offer")
    offer.exactQuantity = true
    local opportunity = assert(stockpile.GetOpportunity(vendorPolicy))
    assert(opportunity.vendorOffer == offer and opportunity.quantity == 5 and opportunity.total == 18,
        "merchant action is bounded by the native stack limit and whole copper")
    offer.offerId = "vendor:other-shop:617"
    -- Compare to an independent quote as FluxUI returns a fresh live offer per read.
    local stale = {}
    for key, value in pairs(offer) do stale[key] = value end
    offer.offerId = "vendor:shop:617"
    opportunity.vendorOffer = stale
    assert(not stockpile.QueuePurchase(vendorPolicy, opportunity), "a changed merchant cannot reuse approval")
    offer.itemLink = "item:617:3"
    assert(not stockpile.GetOpportunity(vendorPolicy), "other item variant does not satisfy this stockpile")
    offer.itemLink = "item:617:2"
    assert(stockpile.QueuePurchase(vendorPolicy, assert(stockpile.GetOpportunity(vendorPolicy))))
    assert(queued == 1 and not stockpile.QueuePurchase(vendorPolicy, opportunity))
    local job = jobs[#jobs]
    local requirement = job.requirements[1]
    local vendorFacts = stockpile.GetFacts(vendorPolicy)
    assert(vendorFacts.pendingAcquisition == 5 and vendorFacts.budget == 2, "approved merchant order reserves stock and copper")
    assert(stockpile.ValidateVendorPurchase(job, 5, 18, offer))
    local costs = Flux.AcquisitionCosts
    Flux.AcquisitionCosts = nil
    assert(not stockpile.ValidateVendorPurchase(job, 5, 18, offer), "the checkout declines when the cost owner is unavailable")
    Flux.AcquisitionCosts = costs
    assert(not stockpile.ValidateVendorPurchase(job, 5, 17, offer))
    assert(not stockpile.ValidateVendorPurchase(job, 6, 21, offer))
    assert(not stockpile.ValidatePurchase(job.goal.finishedPurchase, 1, 1), "vendor-only policy refuses auction checkout")
    requirement.remaining, requirement.vendorIssuedUnits, requirement.vendorIssuedCopper = 4, 3, 11
    job.acquisition = {kind = "vendor", index = 1, quantity = 3, credited = 1, totalCopper = 11, status = "uncertain"}
    vendorFacts = stockpile.GetFacts(vendorPolicy)
    assert(vendorFacts.pendingAcquisition == 4 and vendorFacts.budget == 2, "issued and unsubmitted stock do not overlap")
    job.status = "invalidated"
    vendorFacts = stockpile.GetFacts(vendorPolicy)
    assert(vendorFacts.pendingAcquisition == 2 and vendorFacts.budget == 9, "uncertain receipt survives invalidation")
    job.acquisition = nil
    stockpile.RecordPurchase(job, 3, 11)
    vendorFacts = stockpile.GetFacts(vendorPolicy)
    assert(vendorFacts.pendingAcquisition == 0 and vendorFacts.budget == 9, "confirmed spend replaces the pending hold")
    jobs[#jobs] = nil
    assert(stockpile.SetPolicy(617, {target = 12, hardCap = 6, link = "item:617:2", acquisitionSource = "vendor",
        priceMode = "market", belowPercent = 20}))
    assert(not stockpile.ValidateVendorPurchase(job, 5, 18, offer), "a policy revision invalidates accepted purchases")
    assert(not stockpile.GetOpportunity(stockpile.GetPolicy(617)), "merchant terms cannot serve as their own market reference")
    Flux.RestockPolicy, ns.Logistics.QueueFinishedVendorPurchase = nil, nil
end
local policy = stockpile.GetPolicy(5)
assert(stockpile.EffectiveCap(policy) == 15000)
assert(stockpile.EffectiveCap({priceMode = "market", hardCap = 15000, belowPercent = 20}, nil, 10000) == 8000)
assert(stockpile.EffectiveCap({priceMode = "historical", hardCap = 15000}, 6000) == 6000)
assert(stockpile.EffectiveCap({priceMode = "manual", hardCap = 15000, manualReference = 12000}) == 12000)
assert(stockpile.EffectiveCap({}) == math.huge and stockpile.EffectiveCap({hardCap = 0}) == math.huge)
assert(stockpile.EffectiveCap({priceMode = "market", belowPercent = 20}, nil, 10000) == 8000)
assert(stockpile.EffectiveCap({priceMode = "market"}) == nil, "clearing the price does not remove a configured reference")
do
    local oldMoney, oldOffers = GetMoney, book.offers
    GetMoney = function() return 57 end
    book.offers = {{quantity = 2, unitPrice = 10}, {quantity = 5, unitPrice = 15}}
    local uncapped = {itemID = 5, enabled = true, hardCap = 0}
    local quote = assert(stockpile.GetOpportunity(uncapped, {need = 7}))
    assert(quote.quantity == 4 and quote.total == 50 and quote.cap == nil,
        "uncapped commodity depth can quote an affordable partial fill from the wallet")
    quote = assert(stockpile.GetOpportunity(uncapped, {need = 7, budget = 36}))
    assert(quote.quantity == 3 and quote.total == 35, "an independently set budget still limits a fill")
    GetMoney, book.offers = oldMoney, oldOffers
end
local facts = stockpile.GetFacts(policy, snapshot)
assert(facts.physical == 50 and facts.mailStorage == 8 and facts.incoming == 10
    and facts.stored == 58 and facts.destination.name == "HerbBank" and facts.available == 50)
assert(facts.need == 800)
do
    local owner = Flux.AccountInventory
    local itemPolicy = {itemID = 5, link = "item:5", target = 100, countIncoming = true}
    local herb = {id = "herb", name = "HerbBank"}
    local other = {id = "other", name = "Other"}
    local assigned = herb
    owner.GetAssignedStorageDestination = function(item, policy)
        assert(item.itemID == 5 and item.identity == "item:5" and item.link == itemPolicy.link
            and item.owner == nil and policy == itemPolicy)
        return assigned, assigned == herb and "herbs" or "item"
    end
    local stored = {itemID = 5, identity = "item:5", quantity = 50, source = "bank", owner = herb.id}
    local mailStorage = {itemID = 5, identity = "item:5", quantity = 8, source = "storage", owner = herb.id}
    local carried = {itemID = 5, identity = "item:5", quantity = 22, source = "bags", owner = other.id}
    local chars = {herb, other}
    local result = stockpile.GetFacts(itemPolicy, {characters = chars, items = {stored, mailStorage, carried}})
    assert(result.destination == herb and result.reason == "herbs" and result.stored == 58,
        "an item already held by its category banker contributes to assigned stock")
    result = stockpile.GetFacts(itemPolicy, {characters = chars, items = {carried, mailStorage, stored}})
    assert(result.destination == herb and result.stored == 58,
        "changing observation order preserves the destination and assigned units")
    result = stockpile.GetFacts(itemPolicy, {characters = chars, items = {}})
    assert(result.destination == herb and result.stored == 0,
        "an empty policy shows its configured destination")
    itemPolicy.destination, assigned = herb.id, other
    result = stockpile.GetFacts(itemPolicy, {characters = chars, items = {stored, carried}})
    assert(result.destination == other and result.reason == "item" and result.stored == 22,
        "the shared exact-item route overrides the policy's configured character")
    owner.GetAssignedStorageDestination = nil
end
do
    local owner = Flux.AccountInventory
    local expectedSnapshot = snapshot
    local available = 31
    owner.GetItemDetails = function(selectedSnapshot, group, read, gear)
        assert(selectedSnapshot == expectedSnapshot and group.item.itemID == 5 and group.item.identity == "item:5")
        assert(read == nil and gear == false)
        if group.stacks[1] == snapshot.items[1] then
            assert(#group.stacks == 1, "carried availability uses only matching physical stock")
            return {reservedMin = 12, reservedMax = available and 19, availableMin = available}
        elseif #group.stacks == 1 then
            assert(group.stacks[1] == snapshot.items[3])
            return {reservedMin = 4, reservedMax = 8}
        else
            assert(#group.stacks == 2 and group.stacks[1] == snapshot.items[2] and group.stacks[2] == snapshot.items[3],
                "ordinary mail and storage are read as one pool when both count")
            return {reservedMin = 9, reservedMax = 12}
        end
    end
    local held = {itemID = 5, target = 100, link = "item:5", minimumReserve = 3}
    local committed = stockpile.GetFacts(held, snapshot)
    assert(committed.reserved == 16 and committed.available == 28 and committed.need == 58,
        "confirmed storage holds count against the target alongside physical holds")
    held.countIncoming = true
    local withMail = stockpile.GetFacts(held, snapshot)
    assert(withMail.reserved == 21 and withMail.need == 53 and withMail.available == 28,
        "counted ordinary mail shares the storage hold without changing carried availability")
    held.countIncoming, held.countReserved = false, true
    assert(stockpile.GetFacts(held, snapshot).need == 42, "a policy can count reserved stock toward its target")
    available = nil
    local incomplete = stockpile.GetFacts(held, snapshot)
    assert(incomplete.available == 0 and incomplete.reserved == 16 and incomplete.need == 42,
        "unqualified sources do not claim free supply or add speculative replacement demand")
    owner.GetItemDetails = nil
end
do
    local parcel = snapshot.items[3]
    parcel.quantity = 940
    local stocked = stockpile.GetFacts(policy, snapshot)
    assert(stocked.need == 0 and not stockpile.GetOpportunity(policy, stocked),
        "observed Mail Storage covers the target before a purchase is offered")
    assert(not stockpile.ValidatePurchase("stockpile/5/1", 1, 10000),
        "a previously shown purchase is refused when Mail Storage now covers the target")
    local noIncoming = {itemID = 5, target = 990, hardCap = 15000, countIncoming = false, link = "item:5", destination = "herb"}
    assert(stockpile.GetFacts(noIncoming, snapshot).need == 0,
        "an observed storage parcel stays in the stockpile when pending deliveries are excluded")
    parcel.source = "bags"
    local collected = stockpile.GetFacts(policy, snapshot)
    assert(collected.need == 0 and collected.mailStorage == 0 and collected.physical == 990
        and collected.stored == stocked.stored and collected.incoming == 10,
        "collection moves units from Mail Storage to bags once")
    parcel.source, parcel.quantity = "storage", 8
end
local offer = assert(stockpile.GetOpportunity(policy, facts))
assert(offer.quantity == 600 and offer.total == 6000000)
do
    local observe = ns.Logistics.GetObservedAuctionPrice
    ns.Logistics.GetObservedAuctionPrice = function(_, quantity)
        return {complete = quantity <= 600, quantity = math.min(quantity, 600), totalCopper = math.min(quantity, 600) * 10000}
    end
    local price, replacement = stockpile.GetReplacementEstimate(policy, 50)
    assert(price == 10000 and replacement == 500000)
    assert(select(2, stockpile.GetReplacementEstimate(policy, 601)) == nil)
    ns.Logistics.GetObservedAuctionPrice = observe
end
assert(stockpile.QueuePurchase(policy, offer))
assert(stockpile.GetFacts(policy, snapshot).need == 200)
do
    local checkout = jobs[1]
    local target = {itemID = 5, target = 1000, hardCap = 15000, link = "item:5", countIncoming = true}
    local approved = stockpile.GetFacts(target, snapshot)
    assert(approved.pendingAcquisition == 600 and approved.incoming == 10 and approved.need == 332,
        "the target counts approved acquisition separately from observed mail")
    local authorizing = stockpile.GetFacts(target, snapshot, checkout.id)
    assert(authorizing.pendingAcquisition == 0 and authorizing.need == 932,
        "checkout can use its own reserved capacity")
    target.countIncoming = false
    local excluded = stockpile.GetFacts(target, snapshot)
    assert(excluded.need == 942 and excluded.pendingAcquisition == 600,
        "excluding pending deliveries keeps the separate quantity visible")
    target.countIncoming = true
    checkout.goal.stockpileListing = {itemLink = "item:5:9"}
    assert(stockpile.GetFacts(target, snapshot).need == 932,
        "pending acquisition for a sibling variant cannot cover the target")
    target.link = "item:5:9"
    local exact = stockpile.GetFacts(target, snapshot)
    assert(exact.pendingAcquisition == 600 and exact.need == 400)
    target.link, checkout.goal.stockpileListing = "item:5", nil
    checkout.requirements[1].auctionAwaiting = 200
    snapshot.items[2].quantity = 210
    local partial = stockpile.GetFacts(target, snapshot)
    assert(partial.pendingAcquisition == 400 and partial.incoming == 210 and partial.need == 332,
        "confirmed receipts move from acquisition into mail without double counting")
    checkout.requirements[1].auctionAwaiting, snapshot.items[2].quantity = nil, 10
end
assert(not stockpile.QueuePurchase(policy, offer))
assert(not stockpile.ValidatePurchase("stockpile/5/1", 941, 10000))
assert(not stockpile.ValidatePurchase("stockpile/5/1", 50, 750001))
book.offers[1].unitPrice = 16000
assert(not stockpile.GetOpportunity(policy))
book.offers[1].unitPrice = 10000
assert(stockpile.SetPolicy(5, {target = 1000, hardCap = 15000, destination = "herb", link = "item:5", sessionCopper = 6200000}))
policy = stockpile.GetPolicy(5)
assert(stockpile.GetOpportunity(policy).quantity == 20)
assert(not stockpile.ValidatePurchase("stockpile/5/1", 1, 10000))

assert(stockpile.SetPolicy(7, {target = 5, hardCap = 6, link = "item:7:2", sessionQuantity = 4, sessionCopper = 23}))
local item = stockpile.GetPolicy(7)
do
    local variants = {characters = {}, items = {
        {itemID = 7, identity = "item:7:2", quantity = 2, source = "bags"},
        {itemID = 7, identity = "item:7:2", quantity = 1, source = "storage"},
        {itemID = 7, identity = "item:7:2", quantity = 1, source = "transit"},
        {itemID = 7, identity = "item:7", quantity = 5, source = "bags"},
        {itemID = 7, quantity = 6, source = "mail"},
        {itemID = 7, identity = "item:7", quantity = 3, source = "storage"},
        {itemID = 7, identity = "item:7:3", quantity = 18, source = "bank"},
        {itemID = 7, identity = "item:7", quantity = 20, source = "auctions"},
    }}
    local observed = stockpile.GetFacts(item, variants)
    assert(observed.physical == 2 and observed.mailStorage == 1 and observed.incoming == 1
        and observed.uncertain == 14 and observed.need == 1,
        "an exact policy separates unknown variants from matching supply and ignores auctions")
    local noLink = {itemID = 7, target = 20, countIncoming = true}
    assert(stockpile.GetFacts(noLink, variants).physical == 5,
        "an unresolved ID-only policy leaves detailed variants unattributed")
    local oldItem = Flux.Item
    Flux.Item = {GetInfo = function() return "Item", "item:7:2" end}
    local resolved = stockpile.GetFacts(noLink, variants)
    assert(resolved.physical == 2 and resolved.uncertain == 14,
        "an ID-only policy uses the same resolved variant for stock and auction listing comparison")
    Flux.Item = oldItem
end
book = {itemID = 7, complete = true, commodity = false, offers = {
    {itemLink = "item:7:2", seller = "Seller-One", quantity = 4, total = 23},
    {itemLink = "item:7:3", auctionID = 4000000007, quantity = 1, total = 1},
    {itemLink = "item:7:2", seller = "Seller-Two", quantity = 5, total = 10},
    {itemLink = "item:7:2", quantity = 1, total = 1},
}}
assert(not stockpile.GetOpportunity(item), "ordinary depth cannot authorize an individual listing")
exactBook = book
assert(select(2, stockpile.GetReplacementEstimate(item, 4)) == 23, "priced replacement uses an exact whole listing")
assert(select(2, stockpile.GetReplacementEstimate(item, 3)) == nil, "indivisible listing depth cannot fill a partial stack")
local shown = assert(stockpile.GetOpportunity(item))
assert(shown.listing.seller == "Seller-One" and shown.quantity == 4 and shown.total == 23)
book.offers[1].seller = "Seller-Changed"
assert(not stockpile.QueuePurchase(item, shown) and not queuedListing)
book.offers[1].seller = "Seller-One"
capacity = 3
assert(not stockpile.QueuePurchase(item, shown))
capacity = 4
assert(stockpile.QueuePurchase(item, shown) and queuedListing.seller == "Seller-One")
assert(stockpile.ValidatePurchase("stockpile/7/1", 4, 23, queuedListing, 7, 4, 23))
assert(not stockpile.ValidatePurchase("stockpile/7/1", 4, 23,
    {itemLink = "item:7:3", quantity = 4, total = 23, seller = "Seller-One"}, 7),
    "checkout requires the policy variant even when quantity, seller and total agree")
assert(not stockpile.ValidatePurchase("stockpile/7/1", 4, 24, queuedListing, 7, 4, 23))
capacity = 3
assert(not stockpile.ValidatePurchase("stockpile/7/1", 4, 23, queuedListing, 7, 4, 23))

capacity = 1000
local paidJob = jobs[#jobs]
local acceptedKey = paidJob.goal.finishedPurchase
assert(stockpile.SetPriceCap(item, 5))
local lowered = stockpile.GetPolicy(7)
assert(lowered.revision == item.revision and stockpile.GetPurchasePriceRevision(acceptedKey) == 1
    and stockpile.GetCurrentPriceLimit(acceptedKey, 4) == 20
    and not stockpile.ValidatePurchase(acceptedKey, 4, 23, queuedListing, paidJob.id),
    "a lower cap takes effect without changing the saved order key")
assert(paidJob.requirements[1].maxTotalPrice == 23 and paidJob.goal.stockpileListing == queuedListing,
    "updating the cap leaves the approved listing and its receipt terms intact")
paidJob.status = "cancelled"
assert(stockpile.SetPriceCap(lowered, 6))
assert(not stockpile.QueuePurchase(stockpile.GetPolicy(7), shown),
    "restoring the amount cannot revive an earlier review")
assert(stockpile.SetPolicy(7, {target = 5, hardCap = 10, priceMode = "market", belowPercent = 20}))
Flux.Item = {GetInfo = function() return "Ordinary item", "item:7:2" end}
book.offers[3].total = 31
item = stockpile.GetPolicy(7)
assert(not stockpile.GetOpportunity(item), "a discount needs a market reference independent of the live offer")
local marketQuote = {unit = "item", unitPrice = 8, estimate = true, age = 1, variantExact = true}
local requestedMarketIdentity
ns.MarketAdapter = {GetQuote = function(id, identity)
    assert(id == 7)
    requestedMarketIdentity = identity
    return marketQuote
end}
assert(stockpile.GetOpportunity(item).cap == 6 and stockpile.GetOpportunity(item).quantity == 4)
assert(stockpile.ValidatePurchase("stockpile/7/2", 4, 23, queuedListing, 7))
marketQuote.variantExact = nil
assert(not stockpile.GetOpportunity(item) and not stockpile.ValidatePurchase("stockpile/7/2", 4, 23, queuedListing, 7),
    "a provider quote without exact-variant evidence cannot establish an exact listing discount")
assert(requestedMarketIdentity.requireExact and requestedMarketIdentity.itemLink == "item:7:2"
    and requestedMarketIdentity.variantKey == "item:7:2", "the provider must qualify the selected variant")
marketQuote.variantExact, marketQuote.valid = true, false
assert(not stockpile.GetOpportunity(item) and not stockpile.ValidatePurchase("stockpile/7/2", 4, 23, queuedListing, 7))
marketQuote.valid, marketQuote.itemID = true, 8
assert(not stockpile.GetOpportunity(item), "a different item's reference cannot establish a discount")
marketQuote.itemID, marketQuote.itemLink = 7, "item:7:3"
assert(not stockpile.GetOpportunity(item), "a sibling variant's reference cannot establish a discount")
marketQuote.itemLink = "item:7:2"
assert(stockpile.GetOpportunity(item).cap == 6)
marketQuote.ageUnknown = true
assert(not stockpile.GetOpportunity(item) and not stockpile.ValidatePurchase("stockpile/7/2", 4, 23, queuedListing))
marketQuote.ageUnknown, marketQuote.variantExact = false, false
assert(not stockpile.GetOpportunity(item))

do
    local originalBook, originalExact, originalGetJob = book, exactBook, ns.Queue.GetJob
    local itemID, identity = 8067, "item:8067:2"
    assert(stockpile.SetPolicy(itemID, {target = 4, hardCap = 6, link = identity}))
    local policy = stockpile.GetPolicy(itemID)
    local key = ("stockpile/%d/%d"):format(itemID, policy.revision)
    local previousListing = {itemLink = identity, seller = "Prior-Seller", quantity = 4, total = 24}
    local requirement = {itemID = itemID, kind = "auction", quantity = 4, maxTotalPrice = 24}
    local job = {id = 8067, rootItemID = itemID, characterKey = "Buyer", status = "queued", requirements = {requirement},
        goal = {finishedPurchase = key, stockpileListing = previousListing}}
    jobs[#jobs + 1] = job
    ns.Queue.GetJob = function(id) if id == job.id then return job end end
    local listing = {itemLink = identity, seller = "New-Seller", quantity = 4, total = 28}
    book = {itemID = itemID, complete = true, commodity = false, offers = {
        {itemLink = "item:8067:3", seller = "Wrong-Variant", quantity = 4, total = 4},
        {itemLink = identity, seller = "Too-Large", quantity = 5, total = 5},
        listing,
    }}
    exactBook = book
    assert(stockpile.CanRefreshPurchase(job) == policy and not stockpile.GetReplacementPurchaseOffer(job),
        "an untouched quote can be searched under its current cap but cannot admit a more expensive listing")
    assert(not stockpile.GetCommodityPurchaseTerms(job), "an exact listing always needs its own live search")
    assert(stockpile.SetPriceCap(policy, 10))
    local updated = stockpile.GetPolicy(itemID)
    local offer = assert(stockpile.GetReplacementPurchaseOffer(job))
    assert(offer.listing.seller == listing.seller and offer.quantity == 4 and offer.total == 28 and offer.priceRevision == 1
        and not stockpile.GetOpportunity(updated) and job.goal.stockpileListing == previousListing
        and requirement.maxTotalPrice == 24 and not offer.maxUnitPrice and not offer.maxTotalPrice,
        "a fresh quote excludes only its target job and leaves the original approval intact until replacement")
    jobs[#jobs + 1] = {requirements = {{itemID = itemID, kind = "auction", quantity = 1}}}
    assert(not stockpile.CanRefreshPurchase(job), "another open order still competes for the same target")
    jobs[#jobs] = nil
    requirement.auctionAwaiting = 1
    assert(not stockpile.CanRefreshPurchase(job) and not stockpile.GetReplacementPurchaseOffer(job),
        "a confirmed uncollected receipt prevents re-quoting")
    requirement.auctionAwaiting = nil
    requirement.auctionSpent = 1
    assert(not stockpile.CanRefreshPurchase(job), "partial spending also preserves the original quote")
    requirement.auctionSpent = nil
    job.acquisition = {kind = "auction", status = "issued", authorized = {quantity = 1, totalCopper = 7}}
    assert(not stockpile.CanRefreshPurchase(job), "an issued purchase cannot be replaced")
    job.acquisition = nil
    assert(stockpile.SetPolicy(itemID, {target = 4, hardCap = 10, link = "item:8067:3"}))
    assert(not stockpile.CanRefreshPurchase(job), "changing the exact target invalidates the order identity")
    jobs[#jobs] = nil
    book, exactBook, ns.Queue.GetJob = originalBook, originalExact, originalGetJob
end

do
    local originalBook, originalGetJob, originalGetMoney = book, ns.Queue.GetJob, GetMoney
    local originalObservedPrice = ns.Logistics.GetObservedAuctionPrice
    local itemID, identity = 4338, "item:4338"
    ns.Logistics.GetObservedAuctionPrice = function(id)
        if id == itemID then return {totalCopper = book.offers[1].unitPrice, complete = book.complete} end
        return originalObservedPrice(id)
    end
    assert(stockpile.SetPolicy(itemID, {target = 2, hardCap = 600, link = identity, budget = 1600}))
    local policy = stockpile.GetPolicy(itemID)
    local key = ("stockpile/%d/%d"):format(itemID, policy.revision)
    local requirement = {itemID = itemID, kind = "auction", quantity = 2, maxTotalPrice = 898}
    local job = {id = itemID, rootItemID = itemID, characterKey = "Buyer", status = "queued", requirements = {requirement},
        goal = {finishedPurchase = key}}
    jobs[#jobs + 1] = job
    ns.Queue.GetJob = function(id) if id == job.id then return job end end
    book = nil
    assert(stockpile.SetPriceCap(policy, 1000))
    local terms = assert(stockpile.GetCommodityPurchaseTerms(job))
    assert(terms.quantity == 2 and terms.maxUnitPrice == 1000 and terms.maxTotalPrice == 1600
        and requirement.maxTotalPrice == 898, "fixed commodity terms need no observed auction price")
    GetMoney = function() return 1100 end
    assert(stockpile.GetCommodityPurchaseTerms(job).maxTotalPrice == 1100, "wallet limits native review")
    GetMoney = function() return 0 end
    assert(not stockpile.GetCommodityPurchaseTerms(job), "an empty wallet blocks native review")
    GetMoney = originalGetMoney
    capacity = 1
    terms = assert(stockpile.GetCommodityPurchaseTerms(job))
    assert(terms.quantity == 1 and terms.maxTotalPrice == 1000, "quote only the quantity that can fit")
    capacity = 0
    assert(not stockpile.GetCommodityPurchaseTerms(job), "no free capacity blocks native review")
    capacity = 1000
    local carried = {itemID = itemID, identity = identity, quantity = 1, source = "bags"}
    snapshot.items[#snapshot.items + 1] = carried
    assert(stockpile.GetCommodityPurchaseTerms(job).quantity == 1, "observed stock reduces the remaining quote")
    carried.quantity = 2
    assert(not stockpile.GetCommodityPurchaseTerms(job), "a filled target needs no new quote")
    snapshot.items[#snapshot.items] = nil
    requirement.auctionAwaiting, requirement.auctionSpent = 1, 487
    assert(not stockpile.GetCommodityPurchaseTerms(job), "unconfirmed incoming units prevent a new quote")
    job.lastAcquisition = {kind = "auction", index = 1, status = "confirmed"}
    terms = assert(stockpile.GetCommodityPurchaseTerms(job))
    assert(terms.quantity == 1 and terms.maxTotalPrice == 1000 and not stockpile.CanRefreshPurchase(job)
        and requirement.auctionSpent == 487 and requirement.auctionAwaiting == 1,
        "an inbox receipt retains its paid units and the remaining unit can be quoted independently")
    requirement.auctionAwaiting, requirement.remaining = 0, 1
    terms = assert(stockpile.GetCommodityPurchaseTerms(job))
    assert(terms.quantity == 1 and terms.maxUnitPrice == 1000 and terms.maxTotalPrice == 1000,
        "a collected unit still leaves exactly one unspent unit to quote")
    job.lastAcquisition.status = "uncertain"
    assert(not stockpile.GetCommodityPurchaseTerms(job), "an unresolved checkout blocks reprice")
    job.lastAcquisition.stockpileReviewedNotPurchased = true
    local receipt = job.lastAcquisition
    assert(stockpile.GetCommodityPurchaseTerms(job).quantity == 1 and job.lastAcquisition == receipt,
        "the user's uncertainty ruling unblocks a quote without removing its audit record")
    requirement.auctionAwaiting, requirement.remaining = 1, 2
    assert(stockpile.GetCommodityPurchaseTerms(job).quantity == 1 and requirement.auctionAwaiting == 1,
        "an earlier paid mail still reserves its unit after reviewing a later uncertainty")
    receipt.status, receipt.stockpileReviewedNotPurchased = "failed", nil
    assert(stockpile.GetCommodityPurchaseTerms(job).quantity == 1 and requirement.auctionSpent == 487
        and requirement.auctionAwaiting == 1 and job.lastAcquisition == receipt,
        "a definitive native failure leaves earlier payments and mail intact")
    job.acquisition = {kind = "auction", index = 1, status = "issued"}
    assert(not stockpile.CanRefreshCommodityPurchase(job), "an active native request blocks reprice")
    job.acquisition, job.lastAcquisition = nil, nil
    requirement.auctionAwaiting, requirement.auctionSpent, requirement.remaining = nil, nil, nil

    book = {itemID = itemID, complete = true, commodity = true, offers = {{quantity = 20, unitPrice = 449}}}
    local offer = assert(stockpile.GetReplacementPurchaseOffer(job))
    assert(offer.commodity and offer.quantity == 2 and offer.total == 898 and offer.priceRevision == 1
        and offer.maxUnitPrice == 1000 and offer.maxTotalPrice == 1600 and requirement.maxTotalPrice == 898,
        "an updated commodity policy preserves the observed price and separately limits its native review")
    GetMoney = function() return 1100 end
    assert(stockpile.GetReplacementPurchaseOffer(job).maxTotalPrice == 1100,
        "the live wallet can lower the replacement review maximum")
    GetMoney = originalGetMoney
    book.offers[1].unitPrice = 1001
    assert(not stockpile.GetReplacementPurchaseOffer(job),
        "a complete commodity book above the current cap provides no replacement")
    assert(stockpile.SetPolicy(itemID, {target = 2, hardCap = 1000, link = identity, priceMode = "market"}))
    job.goal.finishedPurchase = ("stockpile/%d/%d"):format(itemID, stockpile.GetPolicy(itemID).revision)
    assert(stockpile.CanRefreshPurchase(job) and not stockpile.GetCommodityPurchaseTerms(job),
        "a market-relative cap needs the observed-price path")

    local actualCosts = {}
    local fluxRoot = os.getenv("FLUXUI_ROOT") or "../_FluxUI"
    assert(loadfile(fluxRoot .. "/Inventory/AcquisitionCosts.lua"))("_FluxUI", {Flux = actualCosts})
    local originalIdentity, originalItem = Flux.AcquisitionCosts.GetIdentity, Flux.Item
    local savedLink = "|cnIQ1:|Hitem:4338::::::::1:1484:::::::::|h[Mageweave Cloth]|h|r"
    local catalogLink = "|cnIQ1:|Hitem:4338::::::::60:1484|h[Mageweave Cloth]|h|r"
    Flux.AcquisitionCosts.GetIdentity = actualCosts.AcquisitionCosts.GetIdentity
    Flux.Item = {GetInfo = function() return "Mageweave Cloth", catalogLink end}
    assert(Flux.AcquisitionCosts.GetIdentity(savedLink) ~= identity
        and Flux.AcquisitionCosts.GetIdentity(savedLink) ~= Flux.AcquisitionCosts.GetIdentity(catalogLink))
    assert(stockpile.SetPolicy(itemID, {target = 2, hardCap = 1000, link = savedLink}))
    policy = stockpile.GetPolicy(itemID)
    job.goal.finishedPurchase = ("stockpile/%d/%d"):format(itemID, policy.revision)
    requirement.remaining, requirement.auctionSpent = 1, 487
    job.lastAcquisition = {kind = "auction", index = 1, status = "uncertain", stockpileReviewedNotPurchased = true}
    local qualified, qualifiedLink = stockpile.CanRefreshCommodityPurchase(job)
    terms = assert(stockpile.GetCommodityPurchaseTerms(job))
    assert(qualified == policy and qualifiedLink == savedLink and terms.quantity == 1 and terms.maxTotalPrice == 1000
        and job.goal.stockpileCommodityReview == nil and requirement.auctionSpent == 487,
        "decorated saved Mageweave Cloth is eligible under the same item policy without an old commodity stamp")
    job.goal.stockpileListing = {itemLink = catalogLink, seller = "Seller", quantity = 1, total = 487}
    assert(not stockpile.CanRefreshCommodityPurchase(job),
        "an exact listing cannot use item ID to bypass the decorated variant match")
    job.goal.stockpileListing = nil
    Flux.AcquisitionCosts.GetIdentity, Flux.Item = originalIdentity, originalItem
    jobs[#jobs] = nil
    book, ns.Queue.GetJob = originalBook, originalGetJob
    ns.Logistics.GetObservedAuctionPrice = originalObservedPrice
end

do
    local acquisition = Flux.AcquisitionCosts
    local read = acquisition.GetSummary
    local historical = 120000
    acquisition.GetSummary = function() return {remainingCopper = historical} end
    local job = jobs[1]
    local req = job.requirements[1]
    local totalOnly = {itemID = 5, link = "item:5", target = 1000, budget = 7000000}
    assert(stockpile.GetFacts(totalOnly, snapshot).budget == 880000, "a queued quote reserves its full approved budget")
    assert(stockpile.GetFacts(totalOnly, snapshot, job.id).budget == 6880000,
        "checkout releases its own unspent reservation")

    req.auctionAwaiting, req.auctionSpent, historical = 200, 1900000, 2020000
    stockpile.RecordPurchase(job, 200, 1900000)
    assert(stockpile.GetFacts(totalOnly, snapshot).budget == 880000,
        "a partial receipt replaces the original commitment with stock cost and unspent approval")

    job.acquisition = {index = 1, authorized = {quantity = 50, totalCopper = 450000}}
    job.clearRequested = true
    assert(stockpile.GetFacts(totalOnly, snapshot).budget == 4530000,
        "cancelling while awaiting a result retains only the submitted purchase")
    job.status, job.acquisition = "cancelled", nil
    assert(stockpile.GetFacts(totalOnly, snapshot).budget == 4980000,
        "a failed or cancelled remainder releases its commitment")
    local sessionOnly = {itemID = 5, target = 1000, sessionCopper = 3000000, sessionQuantity = 260}
    local facts = stockpile.GetFacts(sessionOnly, snapshot)
    assert(facts.need == 60 and facts.budget == 1100000, "session limits use confirmed units and actual paid copper")

    historical = 120000
    assert(stockpile.GetFacts(totalOnly, snapshot).budget == 6880000, "using the stock frees its attributed budget")
    assert(stockpile.GetFacts(sessionOnly, snapshot).budget == 1100000, "using stock does not refund session spend")
    acquisition.GetSummary = read
end

local owned = {itemID = 5, ownedUsed = 15, ownedValue = 150000, fullValue = 150000, additionalCash = 0}
local second = {itemID = 5, ownedUsed = 15, ownedValue = 150000, fullValue = 150000, additionalCash = 0}
local root = {itemID = 20, children = {owned, second}, recipeCashCost = 25, fullValue = 300025, additionalCash = 25}
local summary = {fullValue = 300025, additionalCash = 25, valueKnown = true, output = 1}
local r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "market"}, "Buyer")
assert(r == root and s == summary)
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "historical"}, "Buyer")
assert(not s.fullValue and r.children[1].displayHistoricalKnown == 15 and r.children[2].displayHistoricalKnown == 5)
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "mixed", historicalFallback = "market"}, "Buyer")
assert(s.fullValue == 220025 and root.fullValue == 300025)
do
    local first = {tree = owned, summary = {output = 15, fullValue = 150000, additionalCash = 0},
        characterKey = "Buyer", rootItemID = 5, projection = {estimatedGrossSaleProceeds = 300000}}
    local nextJob = {tree = second, summary = {output = 15, fullValue = 150000, additionalCash = 25},
        characterKey = "Buyer", rootItemID = 5, projection = {estimatedGrossSaleProceeds = 300000}}
    local group = {first, nextJob}
    local settings = {displayCostBasis = "mixed", historicalFallback = "market"}
    local total, unitPrice, profit, units, mode, displayed = pricing.QueueTotals(group, settings, nextJob)
    assert(total == 220000 and units == 30 and unitPrice == total / units and profit == 350000
        and mode == "mixed" and displayed.displayHistoricalKnown == 5,
        "grouped crafts share 20 units of history across 30 total planned units")
    assert(pricing.QueueTotals(group) == 300000, "account publication retains accepted costs")
    settings.displayCostBasis = "cash"
    total, unitPrice, profit = pricing.QueueTotals(group, settings, nextJob)
    assert(total == 25 and unitPrice == nil and profit == nil)
    nextJob.summary.additionalCash = nil
    assert(pricing.QueueTotals(group, settings) == nil, "missing spending is unknown in a cash group")
    nextJob.characterKey = "Other"
    assert(pricing.QueueTotals(group, settings) == 300000, "never borrow the local ledger for another actor")
    assert(first.summary.fullValue == 150000 and nextJob.summary.fullValue == 150000)
end
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "cash"}, "Buyer")
assert(s.fullValue == 25 and r.children[1].fullValue == 0)
assert(pricing.ProjectDisplaySale({estimatedNetSaleProceeds = 9999, estimatedProfit = 20}, 25, "cash").estimatedProfit == nil)
assert(pricing.ProjectDisplaySale({estimatedNetSaleProceeds = 500000}, 220025, "mixed").estimatedProfit == 279975)
do
    local profile = {outputMin = 1, outputMax = 1, bonusKnown = true, bonusPossible = true,
        chance = 0.5, extraMin = 1, extraMax = 1}
    local plan = {rootItemID = 5, summary = {output = 4, executions = 4, fullValue = 120, additionalCash = 35}}
    local projection = pricing.Project(plan, {outputProfile = profile, saleQuote = {unitPrice = 100}})
    assert(projection.expected.output == 6 and projection.expected.netSaleProceeds == 570)
    assert(projection.expected.costPerOutput == 20 and projection.expected.profit == 450)
    local projected = pricing.ProjectDisplaySale(projection, 60, "mixed")
    assert(projected.expected.costPerOutput == 10 and projected.expected.profit == 510)
    assert(projected.estimatedProfit == 320 and projected.profitOnCostPercent > 500)
    local job = {projection = projection, summary = plan.summary}
    assert(pricing.AcceptedExpectedOutputText(job, true, 60, "mixed"):find(ns.L.planExpectedQueuedBasis, 1, true))
    assert(pricing.AcceptedExpectedOutputText(job, true, 60, "mixed"):find(
        ns.L.planExpectedCost:format(pricing.FormatCopper(10)), 1, true))
    assert(projection.expected.costPerOutput == 20 and projection.expected.profit == 450
        and job.summary.additionalCash == 35, "a displayed basis cannot change an accepted projection or budget")
    projection.expected.netSaleProceeds = nil
    projected = pricing.ProjectDisplaySale(projection, 60, "historical")
    assert(projected.expected.profit == 510, "older accepted forecasts can recover proceeds from their saved basis")
    projected = pricing.ProjectDisplaySale(projection, nil, "historical")
    assert(projected.expected.output == 6 and projected.expected.costPerOutput == nil and projected.expected.profit == nil)
    projected = pricing.ProjectDisplaySale(projection, 35, "cash")
    assert(projected.expected.output == 6 and projected.expected.costPerOutput == nil and projected.expected.profit == nil)
    assert(projected.estimatedProfit == nil)
    local withoutSale = pricing.Project(plan, {outputProfile = profile})
    projected = pricing.ProjectDisplaySale(withoutSale, 60, "historical")
    assert(projected.expected.costPerOutput == 10 and projected.expected.profit == nil)
end
do
    ns.Queue.VendorIncrement = function(_, offer) return pricing.VendorIncrement(offer) end
    ns.Queue.PurchaseRemaining = function(_, req) return req.remaining - (req.networkWaiting or 0) end
    local shop = {requirementId = "vendor", kind = "vendor", quantity = 10, remaining = 7,
        offer = {bundleSize = 5, bundlePrice = 19}}
    local auction = {requirementId = "auction", kind = "auction", quantity = 10, remaining = 10,
        auctionAwaiting = 3, networkWaiting = 4, unitPrice = 7}
    local unknown = {requirementId = "unknown", kind = "manual", quantity = 1, remaining = 0}
    local function part(requirement, purchased)
        return {kind = requirement.kind, requirementId = requirement.requirementId, purchased = purchased}
    end
    local job = {characterKey = "Buyer", summary = {additionalCash = 121, fullValue = 175, output = 4},
        requirements = {shop, auction, unknown}, tasks = {{taskId = "t1", completedExecutions = 1}},
        tree = {recipeId = 3, recipeCashCost = 8, craftCount = 2,
            crafts = {{taskId = "t1", recipeId = 3, executions = 2}},
            children = {{purchases = {part(shop, 5)}}, {purchases = {part(shop, 5)}},
                {purchases = {part(auction, 10)}}, {purchases = {part(unknown, 1)}}}}}
    local settings = {displayCostBasis = "cash"}
    local tree, estimate = pricing.ProjectAcceptedBasis(job, settings)
    assert(estimate.additionalCash == 63 and tree.fullValue == 63)
    assert(tree.children[1].fullValue + tree.children[2].fullValue == 38
        and tree.children[3].fullValue == 21 and tree.children[4].fullValue == 0,
        "allocate remaining full vendor bundles, paid mail and waiting transfer only once")
    assert(pricing.QueueTotals({job}, settings) == 63)
    shop.remaining, auction.remaining, auction.networkWaiting, auction.auctionAwaiting = 5, 3, 0, 3
    assert(pricing.QueueTotals({job}, settings) == 23, "credited stock and paid mail reduce the remaining cash")
    unknown.remaining = 1
    assert(pricing.QueueTotals({job}, settings) == nil, "an outstanding unpriced purchase stays unknown")
    shop.remaining, unknown.remaining, job.tasks[1].completedExecutions = 0, 0, 2
    assert(pricing.QueueTotals({job}, settings) == 0)
    assert(job.summary.additionalCash == 121 and job.summary.fullValue == 175 and shop.unitPrice == nil)
end
local mixedLots = {known = 5, remainingCopper = 17, unitCopper = 3}
Flux.AcquisitionCosts.GetSummary = function() return mixedLots end
owned.ownedUsed, second.ownedUsed = 3, 2
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "historical"}, "Buyer")
assert(r.children[1].fullValue == 10 and r.children[2].fullValue == 7 and s.fullValue == 42)
assert(mixedLots.remainingCopper == 17 and root.fullValue == 300025)
local summaryCalls = 0
Flux.AcquisitionCosts.GetStockSummary = function(identity)
    summaryCalls = summaryCalls + 1
    if identity == "item:5:0:0" or identity == "item:5" then return mixedLots, "item:5" end
    return nil, identity
end
owned.itemLink, second.itemLink = "item:5:0:0", "item:5"
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "historical"}, "Buyer")
assert(s.fullValue == 42 and summaryCalls == 2, "canonical aliases use one quantity allowance")
second.itemLink = "item:5:0:0"
summaryCalls = 0
assert(select(2, pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "historical"}, "Buyer")).fullValue == 42)
assert(summaryCalls == 1, "an unchanged variant shares its historical lookup")
second.itemLink = "item:5:0:7"
r, s = pricing.ProjectDisplayBasis(root, summary, {displayCostBasis = "historical"}, "Buyer")
assert(not s.fullValue and r.children[2].displayHistoricalKnown == 0, "a different variant cannot borrow the normal lot")
do
    assert(stockpile.SetPolicy(77, {target = 10, hardCap = 100, link = "item:77:0:1",
        allowCrafting = true, manualReference = 60}))
    local material = {itemID = 77, itemLink = "item:77:0:2", ownedUsed = 2, ownedValue = 200, additionalCash = 0}
    local choice = {displayCostBasis = "historical", historicalFallback = "manual"}
    local _, shown = pricing.ProjectDisplayBasis(material, summary, choice, "Buyer")
    assert(shown.fullValue == nil, "a sibling variant cannot borrow the configured manual stockpile cost")
    choice.displayCostBasis = "mixed"
    _, shown = pricing.ProjectDisplayBasis(material, summary, choice, "Buyer")
    assert(shown.fullValue == 200, "mixed basis uses market value for a sibling outside the stockpile policy")
    material.itemLink = "item:77:0:1"
    choice.displayCostBasis = "historical"
    _, shown = pricing.ProjectDisplayBasis(material, summary, choice, "Buyer")
    assert(shown.fullValue == 120, "the exact configured variant retains its manual fallback")
    local savedPolicy = stockpile.GetPolicy(77)
    savedPolicy.allowCrafting = nil
    _, shown = pricing.ProjectDisplayBasis(material, summary, choice, "Buyer")
    assert(shown.fullValue == 120, "old saved Stockpile policies keep their historical cost allowance")
    savedPolicy.allowCrafting = false
    _, shown = pricing.ProjectDisplayBasis(material, summary, choice, "Buyer")
    assert(shown.fullValue == nil, "an explicit crafting opt-out still excludes historical stock")
    savedPolicy.allowCrafting = true
end
do
    local read = Flux.AcquisitionCosts.GetStockSummary
    Flux.AcquisitionCosts.GetStockSummary = function(identity)
        if identity == "item:77:0:1" then return {known = 1, remainingCopper = 43, unitCopper = 43}, identity end
        return nil, identity
    end
    local covered = {itemID = 77, itemLink = "item:77:0:1", ownedUsed = 2, ownedValue = 200,
        purchases = {{quote = {}, materialValue = 91}}}
    local ordinary = {itemID = 78999, ownedUsed = 2, ownedValue = 50}
    local choice = {displayCostBasis = "mixed", historicalFallback = "stockpileCap"}
    local shown, total = pricing.ProjectDisplayBasis({children = {covered, ordinary}}, summary, choice, "Buyer")
    assert(shown.children[1].displayHistoricalKnown == 1 and shown.children[1].fullValue == 234
        and shown.children[2].fullValue == 50 and total.fullValue == 284,
        "the stockpile cap estimates only the missing paid cost of local owned stock")
    shown = pricing.ProjectDisplayBasis(covered, summary, choice, "Other")
    assert(shown.fullValue == nil, "another actor cannot use the local stockpile cap")
    covered.itemLink = "item:77:0:2"
    shown = pricing.ProjectDisplayBasis(covered, summary, choice, "Buyer")
    assert(shown.fullValue == 291, "a sibling variant retains market value")
    Flux.AcquisitionCosts.GetStockSummary = read
end
do
    local ready, actions
    function ns:On(event, listener)
        if event == "READY" then ready = listener end
    end
    Flux.AccountInventory.RegisterActions = function(registered) actions = registered end
    CreateFrame = function() return {RegisterEvent = function() end, SetScript = function() end} end
    C_Timer = {After = function() end}
    load("NetworkUI")
    ready()

    local cached
    Flux.Item.GetInfo = function(id)
        if id == 7 then return "Variant item", cached end
    end
    assert(stockpile.SetPolicy(7, {target = 10, hardCap = 10, destination = "stock", overflow = "banker"}))
    assert(actions.GetStockpileDestinations(7) == "stock",
        "the unresolved item-ID policy remains available for an explicit base identity")
    assert(not actions.GetStockpilePolicy({itemID = 7, identity = "item:7:2"})
        and not actions.GetStockpilePolicy({itemID = 7}),
        "unresolved variant observations cannot inherit an item-ID policy")
    cached = "item:7:2"
    assert(actions.GetStockpilePolicy({itemID = 7, identity = cached}).destination == "stock"
        and not actions.GetStockpilePolicy({itemID = 7, identity = "item:7:3"})
        and not actions.GetStockpilePolicy({itemID = 7, identity = "item:7"})
        and not actions.GetStockpileDestinations(7),
        "a resolved variant has its configured route without offering it through the numeric fallback")
    assert(actions.GetStockpileDestinations(5) == "herb", "a base-item policy still exposes its existing route")
    assert(stockpile.SetPolicy(7, {target = 10, hardCap = 10, link = cached,
        minimumReserve = 4, destination = "stock"}))
    local protected, read = stockpile.GetVariantTransferAllowance(7)
    assert(protected == cached and read() == nil, "missing native variant counts cannot authorize a transfer")
    ns.InventoryAdapter.CraftVariantKey = function(id, value)
        assert(id == 7 and value == cached)
        return value
    end
    ns.InventoryAdapter.CountVariant = function(id, value)
        assert(id == 7 and value == cached)
        return 6
    end
    assert(read() == 2, "reserves subtract from the selected variant's carried units")
    assert(stockpile.SetPolicy(7, {target = 10, hardCap = 10, link = cached,
        enabled = false, destination = "stock"}))
    assert(not actions.GetStockpilePolicy({itemID = 7, identity = cached}), "disabled policies do not route")
end
do
    dofile("Tests/ui_fixture.lua")
    local previousItem, previousColors = Flux.Item, ITEM_QUALITY_COLORS
    local vialName = "Leaded Vial"
    Flux.Item = {GetInfo = function(item)
        if item == 805 or item == "item:805" then
            return vialName, "item:805", 2, nil, nil, nil, nil, nil, nil, 134020
        end
    end}
    ITEM_QUALITY_COLORS = {[2] = {r = 0.1, g = 0.8, b = 0.3}}
    local nativeFrame = CreateFrame
    local buttons, menus, menuFrames, rootFrames = {}, {}, {}, {}
    local activePriceField, deferredPrice = nil, {}
    local previousTimer = C_Timer
    C_Timer = {After = function(_, callback) deferredPrice[#deferredPrice + 1] = callback end}
    local function flushPriceFocus()
        local callbacks = deferredPrice
        deferredPrice = {}
        for _, callback in ipairs(callbacks) do callback() end
    end
    CreateFrame = function(kind, name, parent)
        local frame = nativeFrame(kind, name, parent)
        frame.Disable = function(self) self:SetEnabled(false) end
        function frame:SetJustifyH() end
        function frame:SetFontObject() end
        function frame:UnregisterEvent() end
        function frame:IsMouseOver() return self.mockMouseOver == true end
        local texture = frame.CreateTexture
        function frame:CreateTexture(...)
            local region = texture(self, ...)
            function region:SetDesaturated() end
            function region:GetTexture() return self.texture end
            return region
        end
        if kind == "Button" then buttons[#buttons + 1] = frame end
        if parent == UIParent then rootFrames[#rootFrames + 1] = frame end
        if kind == "EditBox" then
            assert(parent.priceFields, "inline edit boxes belong to a card")
            function frame:SetMaxLetters(count) self.maxLetters = count end
            function frame:SetTextInsets(left, right) self.textInsets = {left, right} end
            function frame:HighlightText() end
            function frame:EnterText(text)
                self.text = text
                self:Fire("OnTextChanged", true)
            end
            function frame:HasFocus() return activePriceField == self end
            function frame:ClearFocus()
                if activePriceField ~= self then return end
                activePriceField = nil
                self:Fire("OnEditFocusLost")
            end
            function frame:SetFocus()
                if activePriceField == self then return end
                if activePriceField then activePriceField:ClearFocus() end
                activePriceField = self
                self:Fire("OnEditFocusGained")
            end
        end
        return frame
    end
    local stockpileWindow
    UISpecialFrames = {}
    Flux.ItemWindow = {Window = function(name)
        stockpileWindow = CreateFrame("Frame", name)
        stockpileWindow:Hide()
        return stockpileWindow
    end}
    FluxBlizzardDropdown = {Create = function(parent, name)
        local menu = CreateFrame("Frame", name, parent)
        menuFrames[name] = menu
        menu.FluxSetText = menu.SetText
        menu.FluxSetMenu = function(_, generator) menus[name] = generator end
        return menu
    end}
    local account = Flux.AccountInventory
    local previousOpen, canOpenInventory, inventoryOpens = account.Open, false, 0
    account.Open = function() inventoryOpens = inventoryOpens + 1; return canOpenInventory end
    account.GetCharacters = function() return {} end
    account.CreateExchangePolicy = function() return function() return true end end
    account.GetReachableCharacters = function(includeAccountBound)
        assert(includeAccountBound == false)
        return {
            {key = "Buyer-Realm", current = true, id = "buyer"},
            {key = "Buyer-OtherRealm", guid = "other-guid", id = "alternate-buyer"},
            {key = "Hidden-Realm", guid = "hidden-guid", roles = {hidden = true}},
            {key = "Pending-Realm", guid = "pending-guid", manual = true},
            {key = "Bound-Realm", guid = "bound-guid", accountBoundOnly = true},
            {key = "MissingGuid-Realm"},
        }
    end
    account.ListCategories = function()
        return {{id = "fixture", name = "Test materials"}, {id = "herbs", name = "Herbs"},
            {id = "new-category", name = "New category"}}
    end
    local priorSnapshot = account.Snapshot
    local readsBefore, quoteReads = 0, 0
    account.Snapshot = function()
        readsBefore = readsBefore + 1
        return {items = {
            {source = "bags", itemID = 805, quantity = 3, identity = "item:805"},
            {source = "bank", itemID = 805, quantity = 4, identity = "item:805"},
            {source = "storage", itemID = 805, quantity = 2, identity = "item:805"},
            {source = "mail", itemID = 805, quantity = 99, identity = "item:805"},
            {source = "warband", itemID = 805, quantity = 88, identity = "item:805:1"},
        }, characters = {}}
    end
    account.ClassifyItem = function(id) if id == 805 then return "fixture" end end
    ns.Logistics.GetObservedAuctionBook = function() quoteReads = quoteReads + 1 end
    assert(stockpile.SetCategoryDefaults("fixture", {target = 10, hardCap = 22, destination = "herb", buyer = "Buyer"}))

    local function namedButton(text)
        for _, button in ipairs(buttons) do if button:GetText() == text then return button end end
    end
    local function tile(id)
        for _, button in ipairs(buttons) do
            local policy = button.entry and button.entry.policy
            if policy and policy.itemID == id and button:IsVisible() then return button end
        end
    end
    local cellLabels = {
        stockpilePurchases = "Purchases", stockpiledestination = "Storage destination",
        stockpilePurchasingCharacter = "Buyer ·", stockpilePriceMode = "Price mode",
        stockpileMarketReference = "Market reference ·", stockpileAcquisitionSource = "Purchase source",
        stockpilePolicyCategory = "Policy category", stockpileSettings = "Settings", stockpileStorage = "Storage and transfers",
    }
    local focusItem, itemEntries, actions = 805
    local popup, shownCount = nil, 0
    local function cellMenu()
        assert(tile(focusItem), "Missing tile " .. focusItem):Fire("OnClick", "RightButton")
        return itemEntries
    end
    local function findSubmenu(entries, prefix)
        for _, entry in ipairs(entries) do
            if #entry.submenu > 0 then
                if entry.text:sub(1, #prefix) == prefix then return entry end
                local child = findSubmenu(entry.submenu, prefix)
                if child then return child end
            end
        end
    end
    local function setPrice(card, gold, silver, copper)
        local fields = card.priceFields
        fields[1]:SetFocus()
        fields[1]:SetText(gold)
        fields[2]:SetText(silver)
        fields[3]:SetText(copper)
        fields[1]:Fire("OnTextChanged", true)
        fields[1]:Fire("OnEnterPressed")
    end
    local function editTarget(card, text)
        card.amountButton:Fire("OnClick")
        assert(not popup and card.targetEdit:IsVisible() and card.targetEdit:HasFocus(), "the amount opens its inline editor")
        card.targetEdit:SetText(text)
        card.targetEdit:Fire("OnEnterPressed")
    end
    local function option(label, id, entries)
        if id and cellLabels[id] then return findSubmenu(cellMenu(), cellLabels[id]) end
        for _, entry in ipairs(entries or menus.FluxLogisticsStockpilePolicy()) do
            if (label and entry.text == label) or (id and entry.submenuId == id) then return entry end
        end
    end
    local function submenu(id)
        if id == "item" then return cellMenu() end
        if id == "stockpileCategoryFilter" then return menus.FluxLogisticsStockpileCategory() end
        return assert(option(nil, id), "Missing submenu " .. id).submenu
    end
    local function choose(label, id)
        local entry = assert(option(label, nil, id and submenu(id)), "Missing option " .. label)
        assert(not entry.disabled, "Disabled option " .. label)
        entry.func()
    end
    local priorDialogs, priorPopup = StaticPopupDialogs, StaticPopup_Show
    StaticPopupDialogs = {}
    StaticPopup_Show = function(key, caption, _, data)
        shownCount = shownCount + 1
        popup = {dialog = assert(StaticPopupDialogs[key]), data = data, caption = caption, key = key}
        return popup
    end
    local function confirm(value)
        local current = assert(popup)
        popup = nil
        local input = {GetText = function() return value end}
        current.dialog.OnAccept({editBox = input}, current.data)
    end
    local function number(label, value, menu)
        choose(label, menu)
        confirm(value)
    end
    local host, editor = CreateFrame("Frame")
    local releases = 0
    assert(stockpile.Open(nil, host, function()
        assert(editor:GetParent() == stockpileWindow and not editor:IsVisible(), "release follows detachment")
        releases = releases + 1
    end))
    local advanced = assert(menuFrames.FluxLogisticsStockpilePolicy)
    editor = advanced:GetParent():GetParent()
    assert(not stockpileWindow and editor:GetParent() == host and editor:IsVisible() and not popup and readsBefore == 1
        and not namedButton("Back to inventory"), "embedded uses one snapshot and leaves the Back button to its host")
    host:Hide()
    assert(not editor:IsVisible(), "embedded editor follows host visibility")
    host:Show()
    assert(stockpile.Open())
    assert(releases == 1 and editor:IsVisible() and not popup and advanced:GetText() == "Advanced"
        and not namedButton("Save policy"), "standalone reuses the compact editor and releases host")
    assert(UISpecialFrames[1] == "FluxLogisticsStockpile", "standalone retains Escape handling")
    local back = assert(namedButton("Back to inventory"))
    assert(back:GetParent() == stockpileWindow and back:IsVisible())
    back:Fire("OnClick")
    assert(inventoryOpens == 1 and stockpileWindow:IsVisible(), "the standalone stays open when Account Inventory cannot open")
    canOpenInventory = true
    back:Fire("OnClick")
    assert(inventoryOpens == 2 and not stockpileWindow:IsVisible() and stockpile.Open())
    assert(stockpile.Open({itemID = 805, link = "item:805"}, host, function() releases = releases + 1 end))
    assert(not stockpileWindow:IsShown() and editor:GetParent() == host and editor:IsVisible())
    assert(popup.data.value == 10, "the inventory item context opens the quantity prompt with the category target")
    assert(not stockpile.GetPolicy(805), "opening the target prompt does not save before confirmation")
    confirm("10")
    assert(stockpile.Open({itemID = 805, link = "item:805"}))
    assert(releases == 2 and #UISpecialFrames == 1 and not popup,
        "the standalone graph shortcut inspects the policy and leaves editing explicit")
    local targetOnly = stockpile.GetPolicy(805)
    assert(targetOnly.destination == "herb" and targetOnly.buyer == "Buyer" and not targetOnly.hardCap
        and targetOnly.allowCrafting and targetOnly.allowRestock,
        "saving a target preserves the inherited route and enables use without a purchase cap")
    targetOnly.allowCrafting = nil
    assert(stockpile.AvailableForCraft(805, 3) == 3
        and stockpile.GetFacts(targetOnly, account.Snapshot(), nil, true).available > 0,
        "legacy policies with no crafting flag still provide stock")
    targetOnly.allowCrafting = false
    assert(stockpile.AvailableForCraft(805, 3) == 0
        and stockpile.GetFacts(targetOnly, account.Snapshot(), nil, true).available == 0)
    targetOnly.allowCrafting = true
    local exactTile = assert(tile(805))
    assert(exactTile.amount:GetText() == "9 / 10" and not exactTile.account and not exactTile.target,
        "a card shows one current and target count without counting ordinary mail or sibling variants")
    assert(exactTile.name:GetText() == "Leaded Vial" and exactTile.icon.texture == 134020
        and exactTile.quality.vertexColor[2] == 0.8 and exactTile.actions:GetText() == "Actions"
        and exactTile.fill:GetText() == "Order fill")
    local _, amountAnchor, _, amountGap = exactTile.amount:GetPoint(2)
    local _, _, _, _, actionY = exactTile.actions:GetPoint()
    local _, _, _, _, fillY = exactTile.fill:GetPoint()
    local _, _, _, _, priceBottom = exactTile.priceFields[1]:GetPoint()
    local priceY = priceBottom + exactTile.priceFields[1]:GetHeight() - exactTile:GetHeight()
    assert(amountAnchor == exactTile.fill and amountGap < 0 and actionY - exactTile.actions:GetHeight() > fillY
        and fillY - exactTile.fill:GetHeight() - priceY >= 6,
        "name and Actions, count and Order fill, and coin inputs have independent rows")
    local viewport = exactTile:GetParent()
    viewport:SetSize(568, 259)
    local _, _, cardLeftAnchor = exactTile:GetPoint(1)
    local _, _, cardRightAnchor, cardRight, cardTop = exactTile:GetPoint(2)
    assert((cardLeftAnchor == "TOPLEFT" and cardRightAnchor == "TOP" and cardRight == -4
        or cardLeftAnchor == "TOP" and cardRightAnchor == "TOPRIGHT" and cardRight == 0)
        and cardTop <= 0 and cardTop >= -187 and ((-cardTop - 27) % 80 == 0 or -cardTop % 80 == 0),
        "the regular Stockpile has two card columns below the toolbar")
    local _, priceLabelAnchor, _, priceLabelGap = exactTile.priceLabel:GetPoint(2)
    assert(priceLabelAnchor == exactTile.priceFields[1] and priceLabelGap <= -8)
    for index, field in ipairs(exactTile.priceFields) do
        local anchor, _, _, right, bottom = field:GetPoint()
        assert(anchor == "BOTTOMRIGHT" and right <= -10 and bottom >= 7)
        if index > 1 then
            local _, _, _, previousRight = exactTile.priceFields[index - 1]:GetPoint()
            assert(right - field:GetWidth() - previousRight >= 6, "coin fields leave clearance between native borders")
        else
            assert(280 + right - field:GetWidth() + priceLabelGap - 10 >= 60,
                "Max per item fits beside its three price fields at regular card width")
        end
    end
    viewport:SetSize(503, 157)
    local compact
    for _, button in ipairs(buttons) do
        if button:GetParent() == viewport and button.entry and button:IsVisible() then
            assert(not compact, "the short viewport fits one card")
            compact = button
        end
    end
    local _, _, compactRightAnchor, compactRight = assert(compact):GetPoint(2)
    assert(compactRightAnchor == "TOPRIGHT" and compactRight == 0, "a narrow editor reflows cards into one column")
    viewport:SetSize(568, 259)
    exactTile = assert(tile(805), "resizing back shows the previously visible policy")
    do
        local originalBulkFill, originalUI, originalAuction = stockpile.QueueBulkFill, ns.UI, AuctionHouseFrame
        local accepted, opened = {}, 0
        ns.UI = {OpenAuctionShopping = function(_, _, scope)
            assert(scope == "stockpile")
            opened = opened + 1
        end}
        stockpile.QueueBulkFill = function(category, done)
            accepted[#accepted + 1] = {category = category}
            done({queued = 2, skipped = 1, crafts = 1, auctionPurchases = 1})
            return true
        end
        local category = assert(menuFrames.FluxLogisticsStockpileCategory)
        local fillAll = assert(namedButton("Order fill all"))
        assert(category:GetText() == "All categories" and fillAll:IsEnabled())
        choose("Test materials", "stockpileCategoryFilter")
        assert(category:GetText() == "Test materials" and fillAll:GetText() == "Order fill category")
        fillAll:Fire("OnClick")
        assert(popup.key == "FLUX_LOGISTICS_STOCKPILE_BULK_FILL"
            and popup.caption:find("Test materials", 1, true) and #accepted == 0)
        choose("All categories", "stockpileCategoryFilter")
        confirm()
        assert(accepted[1].category == "fixture" and opened == 0,
            "confirmation keeps its reviewed category and opens no list away from the Auction House")
        AuctionHouseFrame = {IsShown = function() return true end}
        fillAll:Fire("OnClick")
        confirm()
        assert(#accepted == 2 and accepted[2].category == nil and opened == 1,
            "All categories queues the account-wide fill in the same Shopping List")
        stockpile.QueueBulkFill, ns.UI, AuctionHouseFrame = originalBulkFill, originalUI, originalAuction
    end
    do
        local oldPreview, oldDeferred = stockpile.GetCraftFill, stockpile.QueueDeferredPurchase
        local requested
        stockpile.GetCraftFill = function() return nil, "no-recipe" end
        stockpile.QueueDeferredPurchase = function(policy) requested = policy; return {} end
        exactTile.fill:Fire("OnClick")
        assert(requested == targetOnly and editor.status:GetText():find("Stockpile List", 1, true),
            "Order fill saves an auction request and points to Stockpile List when the Auction House is closed")
        stockpile.GetCraftFill, stockpile.QueueDeferredPurchase = oldPreview, oldDeferred
    end
    local oldPreview, oldQueue, approvals = stockpile.GetCraftFill, stockpile.QueueCraftFill, 0
    local reviewedFill = {itemID = 805, quantity = 1, crafter = "Crafter", destination = "Banker", materials = {}, copper = 0}
    stockpile.GetCraftFill = function(selected) assert(selected == targetOnly); return reviewedFill end
    stockpile.QueueCraftFill = function(selected, approval)
        assert(selected == targetOnly and approval == reviewedFill)
        approvals = approvals + 1
        return {}
    end
    exactTile.fill:Fire("OnClick")
    assert(popup and popup.key == "FLUX_LOGISTICS_STOCKPILE_FILL" and approvals == 0)
    StaticPopupDialogs[popup.key].OnAccept(nil, popup.data)
    assert(approvals == 1, "the card button prepares a confirmation and only its approval queues the fill")
    stockpile.GetCraftFill, stockpile.QueueCraftFill, popup = oldPreview, oldQueue, nil
    vialName = "Verified Leaded Vial"
    exactTile:GetParent():GetParent():Fire("OnEvent", "GET_ITEM_INFO_RECEIVED", 805, true)
    assert(exactTile.name:GetText() == "Verified Leaded Vial", "visible cards repaint when item metadata loads")
    local previousReads, priorContext, anchoredMenu = readsBefore, MenuUtil
    local function menuDescription(entries)
        local function Add(text, action, checked)
            local entry = {text = text, func = action, checked = checked, submenu = {}}
            entries[#entries + 1] = entry
            if entries == itemEntries then actions[text] = action end
            local child = menuDescription(entry.submenu)
            child.SetEnabled = function(_, enabled) entry.disabled = not enabled end
            return child
        end
        return {CreateButton = function(_, text, action) return Add(text, action) end,
            CreateRadio = function(_, text, checked, action) return Add(text, action, checked) end}
    end
    MenuUtil = {CreateContextMenu = function(anchor, populate)
        anchoredMenu = anchor
        itemEntries, actions = {}, {}
        populate(nil, menuDescription(itemEntries))
    end}
    exactTile.actions:Fire("OnClick")
    assert(not popup and anchoredMenu == exactTile.actions and actions["Edit target"] and actions["Remove from Stockpile"]
        and readsBefore == previousReads, "Actions opens the exact card menu using the observed snapshot")
    exactTile:Fire("OnClick", "RightButton")
    assert(anchoredMenu == exactTile and actions["Edit target"], "right-click reaches the same card menu")
    assert(#itemEntries == 6 and not actions["Order fill"] and not option("Edit target") and not option("Stock details")
        and not option("Remove from Stockpile") and not option("Purchases") and not option(nil, "stockpileCategoryFilter"),
        "the category selector is visible in the toolbar and the tile has short grouped actions")
    do
        local reviewCount, oldUI = 0, ns.UI
        local uncertain = {status = "uncertain", kind = "auction", index = 1, quantity = 1}
        local recovery = {id = 8053, characterKey = ns.state.characterKey, acquisition = uncertain,
            goal = {finishedPurchase = "stockpile/805/" .. targetOnly.revision},
            requirements = {{itemID = 805, kind = "auction", quantity = 1}}}
        ns.UI = {ReviewStockpileAuctionResult = function(job, action)
            assert(job == recovery and action == uncertain)
            reviewCount = reviewCount + 1
            return true
        end}
        jobs[#jobs + 1] = recovery
        assert(stockpile.Open())
        assert(tile(805).fill:GetText() == ns.L.uncertain, "the card shows Check result even without a prepared shopping quote")
        tile(805).fill:Fire("OnClick")
        choose(ns.L.uncertain, "stockpilePurchases")
        assert(reviewCount == 2 and recovery.acquisition == uncertain
            and not option("Find live offer", nil, submenu("stockpilePurchases")),
            "the inline and Purchases actions share review and withhold a competing search")
        jobs[#jobs] = nil
        ns.UI = oldUI
        assert(stockpile.Open())
        exactTile = assert(tile(805))
        assert(exactTile.fill:GetText() == "Order fill")
    end
    exactTile.amountButton:Fire("OnClick")
    assert(not popup and exactTile.targetEdit:IsVisible() and exactTile.targetEdit:GetText() == "10"
        and not exactTile.amount:IsVisible(), "clicking current / target replaces the number with the inline field")
    exactTile.targetEdit:SetText("20")
    exactTile.targetEdit:Fire("OnEscapePressed")
    assert(exactTile.amount:GetText() == "9 / 10" and exactTile.amount:IsVisible() and not exactTile.targetEdit:IsVisible(),
        "Escape returns to the saved current and target counts")
    assert(not stockpile.GetOpportunity(targetOnly) and not stockpile.QueuePurchase(targetOnly, {quantity = 1, total = 0}),
        "checkout still needs an exact offer when the maximum is blank")
    assert(not option("Find live offer", nil, submenu("stockpilePurchases")).disabled
        and option("Prepare purchase", nil, submenu("stockpilePurchases")).disabled
        and not namedButton("Prepare purchase") and not namedButton("Prepare transfer"),
        "purchases stay off the default surface")
    local fields = exactTile.priceFields
    assert(#fields == 3 and fields[1]:GetText() == "" and fields[2]:GetText() == "" and fields[3]:GetText() == "")
    assert(not option("Maximum copper per item", nil, submenu("stockpilePurchases")), "the cap is edited on the card")
    local priorQuoteReads = quoteReads
    setPrice(exactTile, "2", "34", "56")
    assert(stockpile.GetPolicy(805).hardCap == 23456 and quoteReads == priorQuoteReads,
        "valid user input stores the combined field values without looking up offers")
    fields[1]:SetFocus()
    fields[1]:EnterText("8")
    assert(fields[1]:HasFocus() and stockpile.GetPolicy(805).hardCap == 83456,
        "typing stores the cap while the edit box still holds focus")
    fields[1]:Fire("OnEscapePressed")
    assert(not fields[1]:HasFocus() and fields[1]:GetText() == "8" and stockpile.GetPolicy(805).hardCap == 83456)
    setPrice(exactTile, "2", "34", "56")
    setPrice(exactTile, "2", "100", "56")
    assert(stockpile.GetPolicy(805).hardCap == 23456 and fields[2]:GetText() == "34"
        and editor.status:GetText():find("between 0 and 99", 1, true))
    fields[1]:SetFocus()
    fields[1]:SetText("1")
    assert(stockpile.GetPolicy(805).hardCap == 23456, "a scripted repaint cannot save a price")
    fields[1]:EnterText("1")
    assert(stockpile.GetPolicy(805).hardCap == 13456 and fields[1]:HasFocus())
    fields[2]:SetFocus()
    fields[2]:EnterText("02")
    assert(stockpile.GetPolicy(805).hardCap == 10256 and fields[2]:GetText() == "02",
        "immediate updates preserve the active field text")
    fields[3]:SetFocus()
    fields[3]:EnterText("46")
    assert(stockpile.GetPolicy(805).hardCap == 10246)
    fields[3]:ClearFocus()
    assert(stockpile.GetPolicy(805).hardCap == 10246 and fields[2]:GetText() == "2",
        "leaving the field normalizes the last saved amount")
    assert(fields[1].maxLetters >= 7, "the gold field does not truncate saved seven-digit values")
    local capped = stockpile.GetPolicy(805)
    capped.hardCap = 10000000054
    exactTile:GetParent():GetParent():Fire("OnEvent", "GET_ITEM_INFO_RECEIVED", 805, true)
    assert(fields[1]:GetText() == "1000000" and fields[3]:GetText() == "54")
    setPrice(exactTile, "1000000", "0", "55")
    assert(stockpile.GetPolicy(805) == capped and capped.hardCap == 10000000054
        and fields[3]:GetText() == "54", "the existing purchase range cannot silently reduce a larger saved value")
    setPrice(exactTile, "1", "2", "46")
    capped = stockpile.GetPolicy(805)
    local requestKey = "stockpile/805/" .. capped.revision
    local purchase = {id = 805, rootItemID = 805, characterKey = "Buyer", status = "queued",
        goal = {finishedPurchase = requestKey}, requirements = {{kind = "auction", quantity = 1, maxTotalPrice = 10}}}
    jobs[#jobs + 1] = purchase
    local oldCancel, cancellations = ns.Queue.Cancel, 0
    ns.Queue.Cancel = function(id)
        assert(id == purchase.id)
        cancellations = cancellations + 1
        jobs[#jobs] = nil
        return true
    end
    purchase.acquisition = {kind = "auction", status = "issued", authorized = {quantity = 1, totalCopper = 10}}
    local submitted = purchase.acquisition
    setPrice(exactTile, "3", "4", "5")
    local updated = stockpile.GetPolicy(805)
    assert(updated.hardCap == 30405 and updated.revision == capped.revision
        and updated.priceRevision == (capped.priceRevision or 0) + 1 and fields[1]:GetText() == "3"
        and purchase.acquisition == submitted and purchase.requirements[1].maxTotalPrice == 10,
        "an active purchase accepts a price edit without rewriting its submitted terms")
    assert(not option("Cancel prepared purchase", nil, submenu("stockpilePurchases")) and cancellations == 0,
        "a submitted purchase cannot be cancelled by the prepared quote action")
    purchase.acquisition = nil
    choose("Cancel prepared purchase", "stockpilePurchases")
    assert(cancellations == 1 and stockpile.GetPolicy(805) == updated,
        "an untouched quote can be discarded to release the target under its new cap")
    ns.Queue.Cancel = oldCancel
    local priorOrders = ns.NetworkOrders
    ns.NetworkOrders = {GetStockpileCraftFill = function(id)
        if id == 805 then return {id = 2, outstanding = 1} end
    end}
    setPrice(exactTile, "0", "0", "0")
    assert(stockpile.GetPolicy(805).hardCap == nil
        and stockpile.GetPurchasePriceRevision(requestKey) == updated.priceRevision + 1
        and stockpile.GetFacts(stockpile.GetPolicy(805)).pendingCraft.id == 2,
        "clearing an optional price cap leaves a pending craft fill and its target intact")
    ns.NetworkOrders = priorOrders
    setPrice(exactTile, "", "0", "33")
    assert(stockpile.GetPolicy(805).hardCap == 33 and quoteReads == priorQuoteReads,
        "an optional cap is saved without changing the route, quantity, or issuing a purchase")
    do
        local logistics = ns.Logistics
        local previousOpportunity, previousQueue = stockpile.GetOpportunity, stockpile.QueuePurchase
        local previousScan = logistics.ScanFinishedPurchasePrice
        local previousGet, previousSelect, previousBuy = logistics.GetStockpileCheckout,
            logistics.SelectStockpileCheckout, logistics.BuyStockpileCheckout
        local policy = stockpile.GetPolicy(805)
        local key = "stockpile/805/" .. policy.revision
        local preparedOffer = {quantity = 3, total = 15, unitPrice = 5, cap = 33}
        local job = {id = 87, planRevision = 4}
        local entry, need, prepared, buys
        prepared, buys = 0, 0
        logistics.ScanFinishedPurchasePrice = function(id, _, done)
            assert(id == 805)
            done()
            return true
        end
        stockpile.GetOpportunity = function(value) assert(value.itemID == policy.itemID); return preparedOffer end
        stockpile.QueuePurchase = function(value, offer)
            assert(value == policy and offer == preparedOffer)
            entry, need = {job = job, id = 6}, {toBuy = 3, ready = false, mailUsable = true}
            return true, job
        end
        logistics.GetStockpileCheckout = function(reference)
            assert(reference == key)
            return entry, need
        end
        logistics.SelectStockpileCheckout = function(value)
            assert(value == job)
            prepared = prepared + 1
            return true
        end
        logistics.BuyStockpileCheckout = function(reference, quote)
            assert(reference == key and quote.quantity == 3 and quote.totalCopper == 15
                and quote.jobID == 87 and quote.requirementID == 6 and quote.planRevision == 4)
            buys = buys + 1
            return true, "confirming"
        end
        choose("Find live offer", "stockpilePurchases")
        assert(tile(805) and editor.status:GetText():find("3 available", 1, true), "finding a price keeps the cell visible")
        choose("Prepare purchase ×3 · " .. pricing.FormatCopper(15), "stockpilePurchases")
        assert(prepared == 1 and buys == 0)
        choose("Prepare purchase", "stockpilePurchases")
        assert(prepared == 2 and buys == 0, "an existing unready job is prepared in the same context")
        need = {ready = true, toBuy = 3, quote = {quantity = 3, totalCopper = 15}}
        assert(not option("Buy ×3 · " .. pricing.FormatCopper(15), nil, submenu("stockpilePurchases")))
        need.mailUsable = true
        local buy = assert(option("Buy ×3 · " .. pricing.FormatCopper(15), nil, submenu("stockpilePurchases")))
        need.quote.totalCopper, job.planRevision = 16, 5
        buy.func()
        assert(buys == 1 and editor.status:GetText() == "Purchase action started.",
            "checkout sends a copied review and the captured job and plan identity")
        local previousGetJob, previousRefresh = ns.Queue.GetJob, logistics.RefreshStockpilePurchase
        job.rootItemID, job.characterKey, job.status = 805, "Buyer", "queued"
        job.goal = {finishedPurchase = key, stockpileListing = {itemLink = "item:805"}}
        job.requirements = {{itemID = 805, kind = "auction", quantity = 3, remaining = 3}}
        jobs[#jobs + 1] = job
        ns.Queue.GetJob = function(id) if id == job.id then return job end end
        local refreshes = 0
        logistics.RefreshStockpilePurchase = function(value, done)
            assert(value == job)
            refreshes = refreshes + 1
            done(job)
            return true
        end
        choose("Find live offer", "stockpilePurchases")
        assert(refreshes == 1 and buys == 1 and prepared == 2 and tile(805),
            "Find live offer refreshes the prepared job and leaves Buy a separate action")
        setPrice(assert(tile(805)), "0", "0", "34")
        assert(stockpile.GetPolicy(805).hardCap == 34)
        assert(tile(805)).fill:Fire("OnClick")
        assert(refreshes == 2 and buys == 1 and prepared == 2,
            "Order fill also refreshes the existing untouched purchase after a price edit")
        setPrice(assert(tile(805)), "0", "0", "33")
        jobs[#jobs] = nil
        ns.Queue.GetJob, logistics.RefreshStockpilePurchase = previousGetJob, previousRefresh
        stockpile.GetOpportunity, stockpile.QueuePurchase = previousOpportunity, previousQueue
        logistics.ScanFinishedPurchasePrice = previousScan
        logistics.GetStockpileCheckout, logistics.SelectStockpileCheckout, logistics.BuyStockpileCheckout = previousGet, previousSelect, previousBuy
    end
    choose("Use FluxUI storage rules", "stockpiledestination")
    assert(stockpile.GetPolicy(805).destination == nil, "clearing an item route restores FluxUI routing")
    assert(#submenu("stockpilePurchasingCharacter") == 3, "only valid compatible buyers appear")
    choose("Buyer-OtherRealm", "stockpilePurchasingCharacter")
    local onAlt = stockpile.GetPolicy(805)
    assert(onAlt.buyer == "other-guid" and not stockpile.ValidatePurchase("stockpile/805/" .. onAlt.revision, 1))
    choose("Any purchasing character", "stockpilePurchasingCharacter")
    editTarget(assert(tile(805)), "11")
    assert(stockpile.GetPolicy(805).destination == nil and stockpile.GetPolicy(805).buyer == nil
        and stockpile.GetPolicy(805).hardCap == 33, "target changes preserve existing routes and advanced values")
    choose("Below market", "stockpilePriceMode")
    choose("Auctionator", "stockpileMarketReference")
    assert(stockpile.GetPolicy(805).referenceProvider == "auctionator")

    local saved = stockpile.GetPolicy(805)
    jobs[#jobs + 1] = {rootItemID = 805, goal = {finishedPurchase = "stockpile/805/" .. saved.revision}}
    editTarget(assert(tile(805)), "25")
    assert(stockpile.GetPolicy(805) == saved and tile(805).amount:GetText() == "9 / 11"
        and editor.status:GetText():find("pending Stockpile purchase", 1, true),
        "inline quantity edits honor the pending purchase protection")
    tile(805):Fire("OnClick", "RightButton")
    assert(option("Purchase pending or awaiting collection", nil, submenu("stockpilePurchases")).disabled)
    actions["Remove from Stockpile"]()
    assert(stockpile.GetPolicy(805) == saved and editor.status:GetText():find("pending Stockpile purchase", 1, true))
    jobs[#jobs] = nil
    tile(805):Fire("OnClick", "RightButton")
    actions["Remove from Stockpile"]()
    assert(not tile(805) and not stockpile.GetPolicy(805).enabled and stockpile.GetPolicy(805).hardCap == 33,
        "zero hides the cleared target while retaining its advanced terms")
    choose("Show disabled targets")
    assert(tile(805).amount:GetText() == "9 / 0")
    tile(805):Fire("OnClick", "RightButton")
    actions["Restore target"]()
    assert(tile(805) and stockpile.GetPolicy(805).enabled and stockpile.GetPolicy(805).target == 11)
    editTarget(assert(tile(805)), "0")
    assert(not stockpile.GetPolicy(805).enabled)
    tile(805):Fire("OnClick", "RightButton")
    actions["Restore target"]()

    choose("New category", "stockpileCategoryFilter")
    assert(not stockpile.GetCategoryDefaults("new-category"), "empty categories expose default settings")
    number("Default target quantity", "40", "stockpileCategoryDefaults")
    number("Default maximum copper per item", "17", "stockpileCategoryDefaults")
    number("Minimum quantity", "50", "stockpileCategoryDefaults")
    assert(not stockpile.GetCategoryDefaults("new-category").minimum)
    number("Total budget in copper", "5000", "stockpileCategoryDefaults")
    number("Minimum reserve", "8", "stockpileCategoryDefaults")
    choose("Buyer-OtherRealm", "stockpileDefaultBuyer")
    choose("Buyer-OtherRealm", "stockpileDefaultdestination")
    assert(stockpile.SetPolicy(818, {category = "new-category"}))
    assert(stockpile.SetPolicy(819, {category = "new-category", hardCap = 22, minimumReserve = 3}))
    local inherited, override = stockpile.GetPolicy(818), stockpile.GetPolicy(819)
    assert(inherited.target == 40 and inherited.hardCap == 17 and inherited.buyer == "other-guid"
        and inherited.destination == "alternate-buyer" and inherited.budget == 5000 and inherited.minimumReserve == 8)
    assert(override.hardCap == 22 and override.minimumReserve == 3)
    stockpile.Open({itemID = 819}); popup = nil
    focusItem = 819
    choose("Copy policy to category defaults", "stockpileSettings")
    assert(stockpile.GetCategoryDefaults("new-category").hardCap == 17)
    assert(option(nil, "stockpileAcquisitionSource").text == "Purchase source (Auction House)")
    choose("Merchant", "stockpileAcquisitionSource")
    local priorInventory, priorVendor = Flux.Inventory, FluxVendorAuto
    local prepared = false
    Flux.Inventory = {IsMerchantOpen = function() return true end}
    FluxVendorAuto = {EnsureMerchantIndex = function(rebuild) assert(rebuild == false); prepared = true end}
    choose("Check merchant", "stockpilePurchases")
    assert(prepared, "merchant search can warm a cold vendor index on demand")
    choose("Below market", "stockpilePriceMode")
    choose("Live auction", "stockpileMarketReference")
    choose("Stock details", "item")
    assert(editor.status:GetText():find("For merchant purchases, select Auctionator", 1, true))
    assert(namedButton("Overview")):Fire("OnClick")
    Flux.Inventory, FluxVendorAuto = priorInventory, priorVendor
    choose("Auction House or merchant", "stockpileDefaultAcquisitionSource")
    assert(stockpile.GetCategoryDefaults("new-category").acquisitionSource == "either")
    number("Default maximum copper per item (17)", "", "stockpileCategoryDefaults")
    assert(not stockpile.GetCategoryDefaults("new-category").hardCap and inherited.hardCap == 17
        and stockpile.SetPolicy(820, {category = "new-category"}) and not stockpile.GetPolicy(820).hardCap)
    ns.state.db.stockpile.items[820] = nil

    choose("Test materials", "stockpileCategoryFilter")
    assert(tile(805) and not tile(6))
    focusItem = 805
    choose("Test materials", "stockpilePolicyCategory")
    assert(stockpile.GetPolicy(805).category == "fixture")
    choose("Herbs", "stockpilePolicyCategory")
    assert(stockpile.GetPolicy(805).category == "herbs" and tile(805) and tile(6))
    for index = 1, 55 do
        assert(stockpile.SetPolicy(900 + index, {category = "herbs", target = 10, hardCap = 10}))
    end
    stockpile.Open({itemID = 805}); popup = nil
    do
        local source = assert(tile(6))
        local viewport = source:GetParent()
        local policies = {}
        for _, policy in pairs(stockpile.GetPolicies()) do policies[#policies + 1] = policy end
        table.sort(policies, function(a, b)
            if a.priority ~= b.priority then return a.priority > b.priority end
            return a.itemID < b.itemID
        end)
        local db = ns.state.db.stockpile
        local original = stockpile.GetPolicy(6)
        local priorCursor, priorScaledCursor = GetCursorPosition, GetScaledCursorPosition
        local cursorX, cursorY = 500, 300
        local uiScale = UIParent:GetScale()
        UIParent:SetScale(2)
        GetScaledCursorPosition = nil
        GetCursorPosition = function() return cursorX, cursorY end
        local previousFrames = #rootFrames
        source:Fire("OnMouseDown", "LeftButton")
        source:Fire("OnDragStart", "LeftButton")
        assert(source:GetAlpha() < 1)
        local preview = assert(rootFrames[previousFrames + 1])
        local _, _, _, x, y = preview:GetPoint()
        assert(preview:IsVisible() and preview.mouseEnabled == false and preview.icon:GetTexture() == source.icon:GetTexture()
            and preview:GetWidth() == source:GetWidth() and preview:GetHeight() == source:GetHeight()
            and preview.name:GetText() == source.name:GetText() and preview.amount:GetText() == source.amount:GetText()
            and preview.priceFields[3]:GetText() == source.priceFields[3]:GetText()
            and preview.actions.mouseEnabled == false and preview.fill.mouseEnabled == false
            and preview.priceFields[3].mouseEnabled == false and x == 262 and y == 138,
            "the mouse-transparent full card is next to the scaled cursor")
        cursorX, cursorY = 700, 500
        preview:Fire("OnUpdate")
        _, _, _, x, y = preview:GetPoint()
        assert(x == 362 and y == 238, "the preview follows the cursor")
        source:Fire("OnDragStop")
        assert(not db.cardOrder and source:GetAlpha() == 1 and not preview:IsVisible() and not preview.scripts.OnUpdate,
            "dropping over empty space clears the cursor preview and leaves the order alone")

        source:Fire("OnMouseDown", "LeftButton")
        source:Fire("OnDragStart", "LeftButton")
        local originalIcon = preview.icon:GetTexture()
        viewport:Fire("OnMouseWheel", -60)
        assert(#rootFrames == previousFrames + 1 and preview:IsVisible() and preview.icon:GetTexture() == originalIcon,
            "paging reuses the same preview for the original item")
        local target = assert(tile(955))
        target.mockMouseOver = true
        source:Fire("OnDragStop")
        assert(not preview:IsVisible() and not preview.scripts.OnUpdate, "a completed drop immediately clears the preview")
        target.mockMouseOver = nil
        target:Fire("OnClick", "LeftButton")
        assert(not popup and not target.targetEdit:IsVisible(), "releasing a card cannot edit a target")
        flushPriceFocus()
        local savedRanks = {}
        for index, itemID in ipairs(db.cardOrder) do
            savedRanks[itemID] = index
            if policies[index].category ~= "herbs" then
                assert(itemID == policies[index].itemID, "a filtered drag leaves unrelated slots in place")
            end
        end
        assert(savedRanks[6] > savedRanks[955] and stockpile.GetPolicy(6) == original,
            "cross-page drag saves one display order without changing the saved target or purchase priority")
        assert(stockpile.Open())
        viewport:Fire("OnMouseWheel", -60)
        assert(tile(6) and tile(955) and tile(6) ~= source, "reopening the browser preserves the custom order")
        stockpile.Open({itemID = 805}); popup = nil
        local active = assert(tile(805))
        active:Fire("OnMouseDown", "LeftButton")
        active:Fire("OnDragStart", "LeftButton")
        viewport:SetSize(503, 157)
        assert(not preview:IsVisible() and not preview.scripts.OnUpdate, "reflow ends the preview")
        viewport:SetSize(568, 259)
        stockpile.Open({itemID = 805}); popup = nil
        UIParent:SetScale(uiScale)
        GetCursorPosition, GetScaledCursorPosition = priorCursor, priorScaledCursor
    end
    local recycled = assert(tile(805))
    local previousCap = stockpile.GetPolicy(805).hardCap
    local staleBox = recycled.priceFields[1]
    staleBox:SetFocus()
    staleBox:SetText("4")
    local grid = recycled:GetParent()
    grid:Fire("OnMouseWheel", -60)
    staleBox:Fire("OnEnterPressed")
    flushPriceFocus()
    assert(not staleBox:HasFocus() and stockpile.GetPolicy(805).hardCap == previousCap,
        "recycling a card discards the edit without applying it to either item")
    local lastCell = assert(tile(955), "scrolling reaches the last saved target")
    assert(lastCell.amount:GetText() == "0 / 10")
    local visible, firstRow = 0, {}
    for _, button in ipairs(buttons) do
        if button:IsVisible() and button.entry and button.entry.policy then
            visible = visible + 1
            local _, _, side, _, y = button:GetPoint(1)
            if y == -27 then firstRow[side] = true end
            assert(button:GetHeight() == 72 and button.priceFields[3]:GetHeight() == 16
                and -y + button:GetHeight() <= grid:GetHeight(), "every visible card fits the reserved height")
        end
    end
    assert(visible == 6 and firstRow.TOP and firstRow.TOPLEFT,
        "the regular editor shows three rows of two cards and pages the rest")
    lastCell:Fire("OnClick", "RightButton")
    assert(not popup)
    assert(stockpile.Open({itemID = 805})); popup = nil
    local transferRequests = 0
    account.GetTransferableCarriedQuantity = function(_, group) return group.item.itemID == 805 and 2 or 0 end
    account.ReviewStockpileTransfer = function(item)
        assert(item.itemID == 805 and item.identity == "item:805")
        transferRequests = transferRequests + 1
        return true
    end
    local transfer = assert(option("Prepare transfer", nil, submenu("stockpileStorage")))
    local otherTile
    for _, button in ipairs(buttons) do
        if button:IsVisible() and button.entry and button.entry.policy and button.entry.policy.itemID ~= 805 then
            otherTile = button
            break
        end
    end
    assert(otherTile):Fire("OnClick", "RightButton")
    transfer.func()
    assert(transferRequests == 1, "a cell action uses its captured item even after another tile is selected")
    account.GetTransferableCarriedQuantity, account.ReviewStockpileTransfer = nil, nil
    local historyReads = 0
    account.GetStockpileHistory = function(identity)
        assert(identity == "item:805")
        historyReads = historyReads + 1
        local rows = {}
        for unit = 1, 6 do
            rows[unit] = {at = 1760000000, kind = unit == 6 and "received" or "purchase",
                source = unit < 6 and "auction" or nil, quantity = unit, copper = unit == 1 and 0 or nil,
                policy = unit == 1 and "stockpile/805/1" or nil,
                owner = "Buyer-Realm", destination = "Banker-Realm"}
        end
        return rows
    end
    local oldDate = date
    date = function() return "Recorded date" end
    local nextButton = assert(namedButton(NEXT or "Next"))
    assert(historyReads == 0, "the grid does not read history")
    choose("History", "item")
    assert(historyReads == 1 and editor.status:GetText():find("Auction purchase", 1, true)
        and editor.status:GetText():find("Stockpile purchase", 1, true))
    nextButton:Fire("OnClick")
    assert(historyReads == 1 and editor.status:GetText():find("Banker-Realm", 1, true))
    assert(namedButton("Overview")):Fire("OnClick")
    assert(historyReads == 1 and not nextButton:IsShown() and tile(805))
    date = oldDate
    account.GetStockpileHistory = nil

    assert(not namedButton("Add item") and grid.mouseEnabled, "the grid itself accepts new item drops")
    local cleared, kind, itemID, link = 0
    local priorCursorAPI, priorItemAPI = C_Cursor, C_Item
    local identity = Flux.AcquisitionCosts.GetIdentity
    Flux.AcquisitionCosts.GetIdentity = function(value)
        return value and (value:match("|H(item:[^|]+)|h") or identity(value))
    end
    GetCursorInfo = function() return kind, itemID, link end
    ClearCursor = function() cleared = cleared + 1; kind, itemID, link = nil, nil, nil end
    kind, itemID, link = "item", 806, "item:806"
    local previousPrompts = shownCount
    grid:Fire("OnReceiveDrag")
    grid:Fire("OnMouseUp", "LeftButton")
    assert(popup and popup.data.value == 1 and cleared == 1 and shownCount == previousPrompts + 1
        and not stockpile.GetPolicy(806), "one physical drop opens one native target request")
    popup = nil
    assert(not stockpile.GetPolicy(806), "canceling leaves no new stock target")
    kind, itemID, link = "item", 807, "item:807:3"
    grid:Fire("OnMouseUp", "RightButton")
    assert(cleared == 1 and not popup, "right mouse release never consumes a cursor item")
    grid:Fire("OnMouseUp", "LeftButton")
    assert(cleared == 2 and popup and popup.caption:find("item:807:3", 1, true))
    popup = nil
    kind, itemID, link = "item", 805, "item:805:2"
    grid:Fire("OnReceiveDrag")
    assert(not registeredDrop() and cleared == 2 and not popup
        and editor.status:GetText():find("different variant", 1, true))
    kind, itemID, link = "item", 806, "item:807:3"
    assert(not registeredDrop() and cleared == 2 and not popup)
    kind, itemID, link = "spell", 806, nil
    grid:Fire("OnMouseUp", "LeftButton")
    assert(cleared == 2 and not popup)
    kind, itemID, link = "item", 806, nil
    C_Cursor = nil
    assert(not registeredDrop() and cleared == 2 and not popup, "a linkless cursor without native location remains held")
    local exact = "|cff1eff00|Hitem:806:2|h[Stockpile material]|h|r"
    local location = {IsValid = function() return true end}
    C_Cursor = {GetCursorItem = function() return location end}
    C_Item = {GetItemLink = function(item) assert(item == location); return exact end}
    assert(registeredDrop() and cleared == 3 and popup.caption:find(exact, 1, true))
    confirm("10")
    assert(stockpile.GetPolicy(806).link == exact and not stockpile.GetPolicy(806).hardCap
        and stockpile.GetPolicy(806).target == 10, "the exact item is saved from the quantity prompt alone")
    focusItem = 806
    local materialCard = assert(tile(806))
    setPrice(materialCard, "", "", "20")
    assert(stockpile.GetPolicy(806).hardCap == 20 and stockpile.GetPolicy(806).link == exact)
    setPrice(materialCard, "0", "", "00")
    assert(not stockpile.GetPolicy(806).hardCap and stockpile.GetPolicy(806).target == 10
        and materialCard.priceFields[3]:GetText() == "", "blank and zero clear the optional cap")
    stockpile.GetPolicy(806).target = 0
    stockpile.Open()
    assert(not tile(806), "a legacy zero is inactive on the main grid")
    choose("Show disabled targets")
    assert(tile(806).amount:GetText() == "0 / 0")
    tile(806):Fire("OnClick", "RightButton")
    actions["Restore target"]()
    assert(popup.data.value == 1, "restoring a legacy zero prompts for a positive target")
    popup = nil
    local init, nativeMenu, layers = nil, nil, {}
    local previousInitialize, previousCreateInfo, previousAddButton, previousToggle = UIDropDownMenu_Initialize,
        UIDropDownMenu_CreateInfo, UIDropDownMenu_AddButton, ToggleDropDownMenu
    FluxBlizzardDropdown.UseClassicMenu = function() return true end
    UIDropDownMenu_Initialize = function(frame, callback) nativeMenu, init = frame, callback end
    UIDropDownMenu_CreateInfo = function() return {} end
    UIDropDownMenu_AddButton = function(row, level)
        layers[level] = layers[level] or {}
        layers[level][#layers[level] + 1] = row
    end
    ToggleDropDownMenu = function(level) init(nativeMenu, level) end
    tile(806):Fire("OnClick", "RightButton")
    local legacyPurchases = assert(option("Purchases", nil, layers[1]))
    init(nativeMenu, 2, legacyPurchases.menuList)
    local legacySource = assert(option("Purchase source (Auction House)", nil, layers[2]))
    init(nativeMenu, 3, legacySource.menuList)
    assert(option("Auction House", nil, layers[3]).checked and option("Merchant", nil, layers[3]).func,
        "the native Classic menu builds both nested action levels from the clicked item")
    FluxBlizzardDropdown.UseClassicMenu = nil
    UIDropDownMenu_Initialize, UIDropDownMenu_CreateInfo, UIDropDownMenu_AddButton, ToggleDropDownMenu = previousInitialize,
        previousCreateInfo, previousAddButton, previousToggle
    Flux.AcquisitionCosts.GetIdentity = identity
    C_Cursor, C_Item = priorCursorAPI, priorItemAPI
    StaticPopupDialogs, StaticPopup_Show = priorDialogs, priorPopup
    account.Snapshot, account.Open, MenuUtil = priorSnapshot, previousOpen, priorContext
    C_Timer = previousTimer
    Flux.Item, ITEM_QUALITY_COLORS = previousItem, previousColors
end
do
    local link = "item:5:2"
    assert(stockpile.SetPolicy(5, {target = 100, hardCap = 200, link = link,
        destination = "herb", minimumReserve = 5, allowCrafting = true}))
    local policy = assert(stockpile.GetMaterialPolicy({itemID = 5, itemLink = link}))
    assert(stockpile.GetMaterialPolicy({itemID = 5, itemLink = "item:5:3"}) == nil)
    assert(stockpile.GetMaterialPolicy({itemID = 5}) == nil)
    Flux.AccountInventory.GetItemDetails = function(_, group)
        local fromBank = group.stacks[1].source == "bank"
        return fromBank and {reservedMin = 10, availableMin = 90} or {reservedMin = 2}
    end
    Flux.AcquisitionCosts.GetStockSummary = function(identity)
        assert(identity == link)
        return {unitCopper = 70, known = 31, unknown = 9}
    end
    ns.MarketAdapter = {GetQuote = function(id, query)
        assert(id == 5 and query.requireExact and query.itemLink == link)
        return {itemID = id, unitPrice = 80, unit = "item", variantExact = true, estimate = false}
    end}
    local getJobs, getBook = ns.Queue.GetAcquisitionJobs, ns.Logistics.GetObservedAuctionBook
    ns.Logistics.GetObservedAuctionBook = function() end
    ns.Queue.GetAcquisitionJobs = function() error("hover must not inspect purchase commitments") end
    local facts = {items = {
        {itemID = 5, identity = link, source = "bank", owner = "herb", character = "HerbBank",
            quantity = 100, observedAt = 1760000000},
        {itemID = 5, identity = link, source = "storage", owner = "herb", quantity = 9},
        {itemID = 5, identity = link, source = "transit", owner = "herb", quantity = 70},
        {itemID = 5, identity = "item:5:3", source = "bank", owner = "herb", quantity = 500},
    }, characters = {}}
    local oldDate = date
    date = function(_, timestamp) assert(timestamp == 1760000000); return "Verified snapshot" end
    local tooltip = stockpile.GetMaterialTooltip({itemID = 5, itemLink = link, required = 20}, policy, facts)
    local labels = ns.L.materialStockpile
    assert(tooltip:find(labels.stock:format(109), 1, true) and tooltip:find(labels.reserved:format(12), 1, true)
        and tooltip:find(labels.available:format(85), 1, true)
        and tooltip:find(labels.market:format(pricing.FormatCopper(80)), 1, true)
        and tooltip:find(labels.coverage:format(31, 40), 1, true)
        and tooltip:find(labels.location:format("HerbBank", ns.L.network.locations.bank), 1, true)
        and tooltip:find(labels.observed:format("Verified snapshot"), 1, true))
    ns.Queue.GetAcquisitionJobs, ns.Logistics.GetObservedAuctionBook, date = getJobs, getBook, oldDate
end
do
    local previousObserved, previousReachable = Flux.AccountInventory.GetObservedCostSummary, Flux.AccountInventory.GetReachableCostSummary
    local link = "item:5:2"
    local buyer = {id = "herb", name = "HerbBank", costOwner = "buyer"}
    local row = {itemID = 5, identity = link, source = "bank", owner = buyer.id, quantity = 14}
    local facts = {items = {row}, characters = {buyer}}
    Flux.AccountInventory.GetItemDetails = function() return {reservedMin = 0, availableMin = 14} end
    Flux.AcquisitionCosts.GetStockSummary = function() return {unitCopper = 600, remainingCopper = 800, acquired = 30} end
    Flux.AccountInventory.GetObservedCostSummary = function(group, owners)
        assert(group.item.identity == link and #group.stacks == 1 and group.stacks[1] == row and owners.herb == buyer)
        return {unitCopper = 70, known = 10, unknown = 4, remainingCopper = 700}
    end
    local budgetReads = 0
    Flux.AccountInventory.GetReachableCostSummary = function(observed, group)
        assert(observed == facts and group.stacks[1] == row)
        budgetReads = budgetReads + 1
        return {remainingCopper = 840}
    end
    local policy = {itemID = 5, link = link, enabled = true, allowCrafting = true, destination = "herb",
        target = 20, budget = 1000, hardCap = 110, priceMode = "historical"}
    local value = stockpile.GetFacts(policy, facts)
    assert(value.historical.unitCopper == 70 and value.lifetime.unitCopper == 600 and value.budget == 160)
    assert(stockpile.EffectiveCap(policy, value.historical.unitCopper) == 70 and budgetReads == 1)
    local hover = stockpile.GetFacts(policy, facts, nil, true)
    assert(hover.historical.unitCopper == 70 and budgetReads == 1 and not hover.lifetime)
    Flux.AccountInventory.GetObservedCostSummary, Flux.AccountInventory.GetReachableCostSummary = previousObserved, previousReachable
end
do
    local id = 709999
    local observed = {itemID = id, commodity = true, complete = true, offers = {{quantity = 20, unitPrice = 10}}}
    local live = true
    local oldBook, oldPrice = ns.Logistics.GetObservedAuctionBook, ns.Logistics.GetObservedAuctionPrice
    ns.Logistics.GetObservedAuctionBook = function(itemID) if itemID == id then return observed end end
    ns.Logistics.GetLiveObservedAuctionBook = function(itemID) if itemID == id and live then return observed end end
    ns.Logistics.GetObservedAuctionPrice = function(itemID, quantity)
        if itemID == id and live then return {complete = true, totalCopper = 10 * quantity} end
    end
    local qualified = {unit = "item", unitPrice = 20, estimate = true, age = 5, provider = "auctionator"}
    local reads = 0
    ns.MarketAdapter = {GetQuote = function(itemID, _, provider, allowFallback)
        assert(itemID == id and provider == "auctionator" and allowFallback == false)
        reads = reads + 1
        return qualified
    end}
    assert(not stockpile.SetCategoryDefaults("invalid-source", {referenceProvider = "bad"}))
    assert(stockpile.SetCategoryDefaults("source-fixture", {referenceProvider = "auctionator", belowPercent = 20}))
    assert(stockpile.SetPolicy(id, {target = 10, hardCap = 14, category = "source-fixture", priceMode = "market"}))
    local policy = stockpile.GetPolicy(id)
    assert(policy.referenceProvider == "auctionator")
    local offer = assert(stockpile.GetOpportunity(policy))
    assert(offer.cap == 14 and offer.reference == 20 and offer.referenceSource == "auctionator" and reads == 1)
    qualified.provider = "tsm"
    assert(not stockpile.GetOpportunity(policy) and not stockpile.ValidatePurchase("stockpile/" .. id .. "/1", 1, 10),
        "a provider reply from an excluded fallback cannot qualify the purchase")
    qualified.provider = "auctionator"
    qualified.ageUnknown = true
    assert(not stockpile.GetOpportunity(policy))
    qualified.ageUnknown = nil
    assert(stockpile.SetPolicy(id, {target = 10, hardCap = 14, priceMode = "market", referenceProvider = "live"}))
    policy = stockpile.GetPolicy(id)
    local nativeOffer = assert(stockpile.GetOpportunity(policy))
    assert(nativeOffer.cap == 10 and nativeOffer.referenceSource == "live")
    assert(not stockpile.ValidatePurchase("stockpile/" .. id .. "/1", 1, 10),
        "editing the allowed reference source revokes the prior policy revision")
    live = false
    assert(not stockpile.GetOpportunity(policy), "the previous auction session cache cannot stage a stockpile purchase")
    live = true
    assert(stockpile.SetPolicy(id, {target = 10, hardCap = 14, priceMode = "market", referenceProvider = "live", belowPercent = 20}))
    assert(not stockpile.GetOpportunity(stockpile.GetPolicy(id)), "a live offer is not an independent below-market reference")
    ns.Logistics.GetObservedAuctionBook, ns.Logistics.GetObservedAuctionPrice = oldBook, oldPrice
    ns.Logistics.GetLiveObservedAuctionBook = nil
end
do
    local id = 709991
    local identity = "item:" .. id
    local buyer = {id = "Buyer", name = "Buyer"}
    local policy = {itemID = id, target = 35, countIncoming = true}
    local data = {currentOwner = buyer.id, characters = {buyer}, items = {}}
    local function add(source, units)
        return {source = source, itemID = id, identity = identity, owner = buyer.id, quantity = units}
    end
    data.items = {add("bags", 5), add("mail", 3), add("storage", 4), add("transit", 2)}
    Flux.AccountInventory.GetItemDetails = function() return {reservedMin = 0, availableMin = 5} end
    Flux.AcquisitionCosts.GetStockSummary = function() end
    local paid, mailed, matched, unseen = 20, 0, 0, 0
    ns.Logistics.GetStockpilePaidReceipts = function(itemID, exact)
        assert(itemID == id and exact == identity)
        return paid, mailed, matched, unseen
    end
    local facts = stockpile.GetFacts(policy, data)
    assert(facts.need == 1 and facts.purchased == 20 and facts.ordinaryMail == 3 and facts.transit == 2,
        "confirmed receipts fill the target before the provider reports the mail")
    data.items[5] = add("incoming", 20)
    matched = 20
    facts = stockpile.GetFacts(policy, data)
    assert(facts.need == 1 and facts.purchased == 20 and facts.ordinaryMail == 3,
        "a provider prediction overlaps the tracked paid receipt")
    matched, unseen = 0, 20
    facts = stockpile.GetFacts(policy, data)
    assert(facts.need == 1 and facts.purchased == 20,
        "an exact predicted listing also overlaps before native observation")
    data.items[5] = add("mail", 20)
    mailed, matched, unseen = 20, 20, 0
    facts = stockpile.GetFacts(policy, data)
    assert(facts.need == 1 and facts.purchased == 20 and facts.ordinaryMail == 3,
        "observed auction mail is classified once, alongside unrelated ordinary mail")
    data.items[5] = add("bags", 20)
    paid, mailed, matched = 0, 0, 0
    facts = stockpile.GetFacts(policy, data)
    assert(facts.need == 1 and facts.purchased == 0 and facts.physical == 25,
        "crediting the observed bags moves quantity from purchased to physical")
    policy.countIncoming = false
    assert(stockpile.GetFacts(policy, data).need == 6, "a policy can exclude ordinary and tracked mail")
    ns.Logistics.GetStockpilePaidReceipts = nil
end
do
    local id = 709992
    local identity = "item:" .. id
    local hero = {id = "Buyer", name = "Buyer"}
    local policy = {itemID = id, target = 20}
    local data = {currentOwner = hero.id, characters = {hero}, items = {
        {source = "bags", itemID = id, identity = identity, owner = hero.id, quantity = 5},
        {source = "bank", itemID = id, identity = identity, owner = hero.id, quantity = 98},
    }}
    local reads, units = 0, 3
    Flux.AccountInventory.GetTransferableCarriedQuantity = function(snapshot, group)
        assert(snapshot == data and group.item.identity == identity and #group.stacks == 2)
        reads = reads + 1
        return units
    end
    assert(not stockpile.GetFacts(policy, data).transferShown and reads == 0,
        "queue and quote checks do not read carried transfer eligibility")
    local craftReads = 0
    Flux.AccountInventory.GetCraftCommitment = function(snapshot, group)
        assert(snapshot == data and group.item.itemID == id and #group.stacks == 2)
        craftReads = craftReads + 1
        return 2, 4
    end
    local base = stockpile.GetFacts(policy, data)
    assert(craftReads == 0)
    local view = stockpile.GetFacts(policy, data, nil, false, true)
    assert(view.transferShown and view.transferable == 3 and view.physical == 103 and reads == 1)
    assert(view.craftMin == 2 and view.craftMax == 4 and craftReads == 1)
    assert(view.need == base.need and view.reserved == base.reserved and view.available == base.available,
        "displaying craft commitments does not change planning totals")
    units = nil
    view = stockpile.GetFacts(policy, data, nil, false, true)
    assert(view.transferShown and view.transferable == nil, "missing proof is an unknown count")
    assert(not stockpile.GetFacts(policy, data, nil, true).transferShown and reads == 2,
        "the material hover does not read live bag eligibility")
end
do
    local oldModern, oldLegacy, oldTimer, oldNetwork = AuctionHouseFrame, AuctionFrame, C_Timer, ns.Network
    local oldPolicies, oldPolicy, oldFacts = stockpile.GetPolicies, stockpile.GetPolicy, stockpile.GetFacts
    local oldScan, oldOpportunity, oldQueue = ns.Logistics.ScanFinishedPurchasePrice,
        stockpile.GetOpportunity, stockpile.QueuePurchase
    local available, nextScan, nextStep = true
    local scanned, queued = {}, {}
    AuctionHouseFrame = {IsShown = function() return false end}
    AuctionFrame = {IsShown = function() return available end}
    C_Timer = {After = function(_, callback) nextStep = callback end}
    ns.Network = {CanAuctionItem = function(id) return id ~= 7 end}
    local policies = {}
    for id = 1, 8 do
        policies[id] = {itemID = id, enabled = true, hardCap = id < 8 and 10 or nil, priority = id == 2 and 5 or 0}
    end
    policies[3].acquisitionSource = "vendor"
    policies[4].buyer = "Someone else"
    policies[5].manualOnly = true
    stockpile.GetPolicies = function() return policies end
    stockpile.GetPolicy = function(id) return policies[id] end
    stockpile.GetFacts = function(policy, observed)
        assert(observed == snapshot)
        return {need = policy.itemID == 6 and 0 or 10}
    end
    ns.Logistics.ScanFinishedPurchasePrice = function(id, _, callback, exact)
        assert(exact)
        scanned[#scanned + 1], nextScan = id, callback
        return true
    end
    stockpile.GetOpportunity = function(policy) return {quantity = 10, itemID = policy.itemID} end
    stockpile.QueuePurchase = function(policy, offer)
        assert(offer.itemID == policy.itemID)
        queued[#queued + 1] = policy.itemID
        return true
    end
    local completion
    local function finished(count, skipped, stopped) completion = {count, skipped, stopped} end
    assert(stockpile.QueueAuctionReplenishment(finished) and #scanned == 1 and scanned[1] == 2 and not completion)
    nextScan(true, false)
    assert(#queued == 1 and queued[1] == 2 and #scanned == 1, "one qualified offer is queued per completed scan")
    nextStep()
    assert(#scanned == 2 and scanned[2] == 1, "the next manual fill candidate starts when the prior scan releases")
    nextScan(true, true)
    nextStep()
    assert(#scanned == 3 and scanned[3] == 8, "bulk fill also scans uncapped policies")
    nextScan(true, false)
    nextStep()
    assert(completion[1] == 2 and completion[2] == 1 and not completion[3] and #queued == 2 and queued[2] == 8,
        "partial observations and ineligible policies do not queue purchases")
    completion = nil
    assert(stockpile.QueueAuctionReplenishment(finished))
    available = false
    nextScan(false, true, "openAH")
    assert(completion[1] == 0 and completion[3] and #queued == 2)
    assert(not stockpile.QueueAuctionReplenishment(finished), "no fill can start without the Auction House")
    AuctionHouseFrame, AuctionFrame, C_Timer, ns.Network = oldModern, oldLegacy, oldTimer, oldNetwork
    stockpile.GetPolicies, stockpile.GetPolicy, stockpile.GetFacts = oldPolicies, oldPolicy, oldFacts
    ns.Logistics.ScanFinishedPurchasePrice, stockpile.GetOpportunity, stockpile.QueuePurchase = oldScan, oldOpportunity, oldQueue
end
do
    local oldModern, oldLegacy, oldTimer, oldNetwork = AuctionHouseFrame, AuctionFrame, C_Timer, ns.Network
    local oldPolicies, oldPolicy, oldCraft = stockpile.GetPolicies, stockpile.GetPolicy, stockpile.GetCraftFill
    local oldScan, oldCraftQueue, oldOpportunity, oldPurchase = ns.Logistics.ScanFinishedPurchasePrice,
        stockpile.QueueCraftFill, stockpile.GetOpportunity, stockpile.QueuePurchase
    local oldDeferred = stockpile.QueueDeferredPurchase
    local oldJobs, actor = jobs, ns.state.characterKey
    jobs = {}
    local scanned, queued, scannedOffers, steps, deferred = {}, {}, {}, {}, {}
    AuctionHouseFrame = {IsShown = function() return true end}
    AuctionFrame = nil
    C_Timer = {After = function(_, callback) steps[#steps + 1] = callback end}
    ns.Network = {CanAuctionItem = function() return true end}
    local policies, crafts, offers = {}, {}, {}
    for id = 1, 10 do policies[id] = {itemID = id, enabled = true, hardCap = id * 10, category = "alpha"} end
    policies[1].priority, policies[2].priority = 8, 4
    policies[3].acquisitionSource, policies[4].category = "vendor", "beta"
    policies[6].category, policies[8].manualOnly, policies[10].enabled = nil, true, false
    for _, id in ipairs({1, 4, 6}) do
        crafts[id] = {recipeId = id + 100, maxSpend = policies[id].hardCap, quantity = 1}
    end
    offers[2] = {quantity = 1, total = 16}
    offers[3] = {quantity = 1, total = 23, vendorOffer = {}}
    offers[7] = {quantity = 1, total = 12}
    offers[9] = {quantity = 1, total = 29}
    stockpile.GetPolicies = function() return policies end
    stockpile.GetPolicy = function(id) return policies[id] end
    stockpile.GetCraftFill = function(policy)
        local id = policy.itemID
        if id == 5 then return nil, "pending" end
        if id == 7 then return nil, "budget" end
        return crafts[id], "no-recipe"
    end
    stockpile.GetOpportunity = function(policy)
        local id = policy.itemID
        return (scannedOffers[id] or id == 3 or id == 7) and offers[id] or nil
    end
    stockpile.QueueCraftFill = function(policy, review)
        assert(review == crafts[policy.itemID] and review.maxSpend == policy.hardCap)
        local order = {itemID = policy.itemID, kind = "craft"}
        queued[#queued + 1] = order
        return order
    end
    stockpile.QueuePurchase = function(policy, offer)
        assert(offer == offers[policy.itemID] and offer.total <= policy.hardCap * offer.quantity)
        local job = {itemID = policy.itemID, kind = "purchase"}
        queued[#queued + 1] = job
        return true, job
    end
    stockpile.QueueDeferredPurchase = function(policy)
        if policy.acquisitionSource == "vendor" then return end
        deferred[#deferred + 1] = policy.itemID
        return true
    end
    ns.Logistics.ScanFinishedPurchasePrice = function(id, _, callback, exact)
        assert(exact)
        scanned[#scanned + 1] = {id = id, callback = callback}
        return true
    end
    local function flush()
        while steps[1] do table.remove(steps, 1)() end
    end
    local result
    local function done(summary) assert(not result); result = summary end
    local ok, reason = stockpile.QueueBulkFill({}, done)
    assert(not ok and reason == "invalid-request")
    assert(stockpile.QueueBulkFill("alpha", done))
    assert(#queued == 1 and queued[1].itemID == 1 and scanned[1].id == 2 and not result,
        "an explicit category queues its craft first and waits on one direct price scan")
    ok, reason = stockpile.QueueBulkFill(nil, done)
    assert(not ok and reason == "busy" and not stockpile.QueueAuctionReplenishment(function() end))
    scannedOffers[2] = true
    scanned[1].callback(true, false)
    scanned[1].callback(true, false)
    flush()
    assert(#queued == 3 and queued[2].itemID == 2 and queued[3].itemID == 3
        and #scanned == 2 and scanned[2].id == 9 and not result,
        "the exact offer and qualified merchant queue once, while an unaffordable craft never falls back")
    policies[9] = {itemID = 9, enabled = true, category = "beta", hardCap = 90}
    scannedOffers[9] = true
    scanned[2].callback(true, false)
    flush()
    assert(result.queued == 3 and result.skipped == 4 and result.crafts == 1 and result.purchases == 2
        and result.auctionPurchases == 1 and result.vendorPurchases == 1 and not result.stopped and #queued == 3,
        "an edited policy cannot use a prior category's approval")
    result = nil
    assert(stockpile.QueueBulkFill(false, done))
    assert(result.queued == 1 and result.skipped == 0 and result.crafts == 1 and queued[4].itemID == 6,
        "uncategorized is a real scope")
    result = nil
    crafts[4] = nil
    scannedOffers[9] = nil
    assert(stockpile.QueueBulkFill("beta", done) and scanned[3].id == 4 and not result)
    ns.state.characterKey = "Different actor"
    scanned[3].callback(true, false)
    flush()
    assert(result.stopped and result.reason == "actor-unavailable" and result.queued == 0 and result.skipped == 2,
        "an interrupted scan is released without queuing a different actor's order")
    ns.state.characterKey = actor
    crafts[4] = {recipeId = 104, maxSpend = policies[4].hardCap, quantity = 1}
    AuctionHouseFrame, result = nil, nil
    assert(stockpile.QueueBulkFill(nil, done))
    flush()
    assert(result.queued == 6 and result.skipped == 3 and result.crafts == 3 and result.vendorPurchases == 1
        and result.auctionPurchases == 2 and not result.stopped and #scanned == 3
        and deferred[1] == 2 and deferred[2] == 9,
        "bulk fills save auction requests alongside craft and merchant work without starting a scan")
    stockpile.QueueDeferredPurchase = oldDeferred
    AuctionHouseFrame, AuctionFrame, C_Timer, ns.Network, jobs = oldModern, oldLegacy, oldTimer, oldNetwork, oldJobs
    stockpile.GetPolicies, stockpile.GetPolicy, stockpile.GetCraftFill = oldPolicies, oldPolicy, oldCraft
    ns.Logistics.ScanFinishedPurchasePrice, stockpile.QueueCraftFill, stockpile.GetOpportunity, stockpile.QueuePurchase =
        oldScan, oldCraftQueue, oldOpportunity, oldPurchase
end
print("Stockpile caps, manual bulk preparation, incoming mail, budgets, cost modes and exact routing passed.")
