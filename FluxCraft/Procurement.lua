local _, FC = ...
local P = {}
FC.Procurement = P
local Pricing = FC.Pricing

local function whole(value)
    return type(value) == "number" and (not issecretvalue or not issecretvalue(value)) and value >= 0 and value < math.huge and value % 1 == 0
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = copy(child) end
    return result
end

local function context()
    local state, inventory, orders = FC.state, FC.NetworkInventory, FC.NetworkOrders
    local actor = state and state.ready and inventory and inventory.GetCurrentActor()
    local world = actor and orders and orders.GetScope(actor)
    if not world or not actor.currentlyActive then return end
    return state.db, actor, world
end

local function journal(create)
    local db, actor, world = context()
    if not db then return end
    if create and not db.craftProcurement then db.craftProcurement = {nextID = 1000000000, rows = {}} end
    return db.craftProcurement, actor, world
end

local function keyFor(actorKey, job, index)
    return ("%s/%s/%s/%s/%s"):format(actorKey, job.build, job.id, job.planRevision, index)
end

local function keyForPurchase(world, id)
    return ("craft-purchase/%s/%d"):format(world, id)
end

local function linkedSupply(row)
    local orders = FC.NetworkOrders
    if row.purchaseOrderID then return orders.GetLinkedCraftPurchase(row.purchaseOrderID) end
    return orders.GetLinkedSupply(row.jobID, row.requirementID, row.owner)
end

local function otherPurchases(row)
    local active, spent, issued = 0, 0, 0
    for _, receipt in ipairs(row.receipts) do
        if receipt.status ~= "failed" then
            spent = spent + receipt.totalCopper
            if not receipt.orderID then active = active + receipt.quantity end
            if receipt.status == "issued" then issued = issued + receipt.quantity end
        end
    end
    return active, spent, issued
end

local publishedOwner, publishedCharacter
local function ownedRow(job, index)
    local state = FC.state
    local store = state and state.db and state.db.craftProcurement
    if not store or not publishedOwner or publishedCharacter ~= state.characterKey
        or job.characterKey ~= state.characterKey then return end
    return store.rows[keyFor(publishedOwner, job, index)]
end

function P.HasReceipts(job, index)
    local row = ownedRow(job, index)
    return row and #row.receipts > 0 or false
end

function P.Pending(job, index, linked)
    local row = ownedRow(job, index)
    if not row then return 0, 0 end
    local active, spent = otherPurchases(row)
    -- The transfer may emit its update before its ID is written back to the receipt.
    for _, order in ipairs(linked or {}) do
        if order.procurementReceiptID and row.pending[order.procurementReceiptID] then
            active = active - order.quantity
        end
    end
    return math.max(0, active), spent
end

local function syncCraftPurchases(store, world)
    local orders = FC.NetworkOrders
    if not orders.GetCraftPurchases then return end
    local seen, activeStockpiles, build = {}, {}, tostring(FC.state.build)
    local purchases, stockpileDeliveries = orders.GetCraftPurchases()
    for _, purchase in ipairs(purchases) do
        local req = purchase.requirement
        if whole(purchase.id) and purchase.id > 0 and whole(purchase.quantity)
            and req and req.itemID == purchase.itemID
            and (req.kind == "vendor" or req.kind == "auction") then
            local key = keyForPurchase(world, purchase.id)
            local row = store.rows[key]
            if not row then
                store.nextID = store.nextID + 1
                row = {id = store.nextID, owner = purchase.requesterKey, world = world, build = build,
                    purchaseOrderID = purchase.id, itemID = purchase.itemID, receipts = {}, pending = {},
                    kind = req.kind, requirement = copy(req), autoBuyVendor = not req.autoBuyBlocked}
                store.rows[key] = row
            end
            -- The account order and its payment receipts survive interface updates.
            -- Native purchase authorization still uses the current buyer's offer.
            row.build = build
            row.craftOrderID = purchase.chainRootID
            row.stockpileFillPolicy = purchase.stockpileFillPolicy
            row.stockpileFillQuantity = purchase.stockpileFillQuantity
            row.craftingOrder = true
            row.remaining = math.max(0, purchase.quantity - (purchase.receivedQuantity or 0))
            row.active = row.remaining > 0
            if row.active and row.stockpileFillPolicy and row.craftOrderID then
                activeStockpiles[row.craftOrderID] = true
            end
            seen[key] = true
        end
    end

    local incomplete = {}
    for rootID in pairs(activeStockpiles) do
        local deliveries = stockpileDeliveries and stockpileDeliveries[rootID]
        for id, delivered in pairs(deliveries or {}) do
            local paid = store.rows[keyForPurchase(world, id)]
            if paid then paid.craftOrderID = rootID end
            local documented = 0
            for _, receipt in ipairs(paid and paid.receipts or {}) do
                if receipt.status == "carried" and (receipt.orderID or receipt.routing) then
                    documented = documented + receipt.quantity
                end
            end
            -- Earlier versions discarded settled payment rows while other
            -- ingredients were outstanding. Missing historical cost cannot be
            -- treated as an unspent balance.
            if documented < delivered then incomplete[rootID] = true end
        end
    end
    for key, row in pairs(store.rows) do
        if row.purchaseOrderID and row.world == world then
            row.stockpileReceiptsIncomplete = incomplete[row.craftOrderID]
            if not seen[key] then
                row.active = false
                local pending, spent = otherPurchases(row)
                if pending == 0 and not (spent > 0 and activeStockpiles[row.craftOrderID]) then store.rows[key] = nil end
            end
        end
    end
end

function P.Publish()
    local store, actor, world = journal(true)
    if not store then return end
    publishedOwner, publishedCharacter = actor.key, FC.state.characterKey
    syncCraftPurchases(store, world)
    local seen, queue = {}, FC.Queue
    for _, job in ipairs(queue.GetOpenJobs()) do
        local shopping = (job.status == "queued" or job.status == "running" and not job.invalidatedAfterAction)
            and not queue.IsClearing(job)
            and (job.rootRecipeId or job.outputKind == "enchant" or job.goal and job.goal.finishedPurchase)
            and not (job.goal and job.goal.demandId)
        local acquisition = job.acquisition
        local primary = acquisition and job.requirements and job.requirements[acquisition.index]
        local acquiringItems = {}
        if primary and primary.itemID then acquiringItems[primary.itemID] = true end
        for index in pairs(job.vendorAcquisitions or {}) do
            local requirement = job.requirements and job.requirements[index]
            if requirement and requirement.itemID then acquiringItems[requirement.itemID] = true end
        end
        for index, req in ipairs(shopping and job.requirements or {}) do
            if req.kind == "auction" or req.kind == "vendor" then
                local key = keyFor(actor.key, job, index)
                local row = store.rows[key]
                if not row then
                    store.nextID = store.nextID + 1
                    row = {id = store.nextID, owner = actor.key, world = world, build = job.build,
                        jobID = job.id, requirementID = index, itemID = req.itemID, receipts = {}, pending = {}}
                    store.rows[key] = row
                end
                local supply = 0
                if job.networkSupply and job.networkSupply[index] then
                    for _, order in ipairs(FC.NetworkOrders.GetLinkedSupply(job.id, index)) do
                        if not order.procurementReceiptID then
                            supply = supply + (order.pendingSupplyQuantity or math.max(0, order.quantity - (order.receivedQuantity or 0)))
                        end
                    end
                end
                row.remaining = math.max(0, queue.AcquisitionRemaining(job, req) - supply - (req.auctionAwaiting or 0))
                row.kind, row.requirement = req.kind, copy(req)
                local goal = job.goal or {}
                local choice = goal.sourceChoices and (goal.sourceChoices[tostring(req.itemID)] or goal.sourceChoices[req.itemID])
                row.sourceChoice = type(choice) == "table" and choice.source or nil
                row.auctionOnly = goal.auctionOnly and goal.auctionOnly[req.itemID] == true or nil
                row.fixedAuctionPrice = (goal.maxUnitPrice ~= nil or goal.finishedPurchase ~= nil) or nil
                row.craftingOrder = not goal.finishedPurchase and req.source ~= "manual"
                row.autoBuyVendor = goal.autoBuyVendor == true and not req.autoBuyBlocked
                row.active = (not acquisition or primary ~= nil) and not acquiringItems[req.itemID]
                    and (row.craftingOrder or not req.auctionNeedsReplan) and row.remaining > 0
                seen[key] = true
            end
        end
    end
    for key, row in pairs(store.rows) do
        if not row.purchaseOrderID and row.owner == actor.key and row.build == tostring(FC.state.build) and not seen[key] then
            row.active = false
            local active = otherPurchases(row)
            if active == 0 then store.rows[key] = nil end
        end
    end
end

function P.StopQueuedCraft(ownerKey, build, jobID)
    local store, _, world = journal()
    for _, row in pairs(store and store.rows or {}) do
        if row.world == world and row.owner == ownerKey and row.build == build and row.jobID == jobID then
            row.active = false
        end
    end
end

local function resolve(entry)
    local store, actor, world = journal()
    local row = store and entry and entry.job and store.rows[entry.procurementKey]
    if not row or (not row.purchaseOrderID and row.owner == actor.key) or row.world ~= world or row.id ~= entry.job.id
        or row.build ~= tostring(FC.state.build) or row.itemID ~= entry.itemID or row.kind ~= entry.kind
        or entry.job.characterKey ~= FC.state.characterKey then return end
    return row, actor, store
end

local function outstanding(row, buyer)
    local pending, _, issued = otherPurchases(row)
    local vendorReceipts, vendorPending, vendorSent
    if buyer then
        for _, receipt in ipairs(row.receipts) do
            if receipt.buyer == buyer and receipt.kind == "vendor" and receipt.status == "carried" then
                vendorReceipts = vendorReceipts or {}
                vendorReceipts[receipt.id] = true
                if not receipt.orderID then vendorPending = true end
            end
        end
    end
    if #row.receipts > 0 then
        for _, order in ipairs(linkedSupply(row)) do
            if order.procurementReceiptID and not row.pending[order.procurementReceiptID] then
                pending = pending + order.pendingSupplyQuantity
                if vendorReceipts and vendorReceipts[order.procurementReceiptID] then
                    if order.status == "sent" then vendorSent = true
                    else vendorPending = true end
                end
            end
        end
    end
    return math.max(0, row.remaining - pending), pending, issued, vendorPending, vendorSent
end

function P.GetCraftVendorNeeds()
    local store, actor, world = journal()
    local items, roots = {}, {}
    local inventory, orders, network = FC.NetworkInventory, FC.NetworkOrders, FC.Network
    for _, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world and row.build == tostring(FC.state.build) and row.kind == "vendor"
            and row.craftOrderID and not row.requirement.autoBuyBlocked then
            local owner = row.owner == actor.key and actor or inventory.GetActor(row.owner)
            if owner and orders.SameWorld(actor, owner) and (not network or not network.CanRequestItem
                or network.CanRequestItem(row.itemID, false, true) ~= false) then
                local quantity, issued = outstanding(row), 0
                for _, receipt in ipairs(row.receipts) do
                    if receipt.kind == "vendor" and receipt.buyer == actor.key and receipt.status == "issued" then
                        issued = issued + receipt.quantity
                    end
                end
                if quantity > 0 or issued > 0 then
                    roots[row.craftOrderID] = true
                    items[row.itemID] = (items[row.itemID] or 0) + quantity + issued
                end
            end
        end
    end
    return items, roots
end

local function terms(row)
    local req = row.requirement
    local offer = req.offer or req.quote
    local unit, total = req.maxUnitPrice, req.maxTotalPrice
    if row.kind == "vendor" and offer and whole(offer.bundlePrice) and whole(offer.bundleSize) and offer.bundleSize > 0 then
        unit = math.ceil(offer.bundlePrice / offer.bundleSize)
        total = total or Pricing.VendorCost(offer, Pricing.VendorOrderQuantity(offer, req.quantity))
    end
    local _, spent = otherPurchases(row)
    return type(unit) == "number" and unit > 0 and unit < math.huge and math.floor(unit) or nil,
        type(total) == "number" and total >= 0 and total < math.huge
            and math.max(0, math.floor(total) - (req.auctionSpent or 0) - (req.vendorIssuedCopper or 0) - spent) or nil
end

function P.GetEntries()
    local store, actor, world = journal()
    local entries = {}
    for key, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world and (row.purchaseOrderID or row.owner ~= actor.key)
            and row.build == tostring(FC.state.build) then
            local owner = FC.NetworkInventory.GetActor(row.owner)
            local quantity, pending, issued, vendorPending, vendorSent = outstanding(row, actor.key)
            if owner and FC.NetworkOrders.SameWorld(actor, owner) and (quantity > 0 or pending > 0) then
                local req = copy(row.requirement)
                if req.auctionLots then
                    req.auctionLotsFilled = req.auctionLotsFilled or {}
                    for _, receipt in ipairs(row.receipts) do
                        local lot = receipt.stackIndex
                        if lot and receipt.status ~= "failed" then
                            req.auctionLotsFilled[lot] = (req.auctionLotsFilled[lot] or 0) + 1
                        end
                    end
                end
                local network = FC.Network
                if not network or not network.CanRequestItem or network.CanRequestItem(row.itemID, false, true) ~= false then
                    local name = owner.name or owner.displayName or owner.key
                    local goal = {autoBuyVendor = row.autoBuyVendor}
                    if row.sourceChoice then goal.sourceChoices = {[tostring(row.itemID)] = {source = row.sourceChoice}} end
                    if row.auctionOnly then goal.auctionOnly = {[row.itemID] = true} end
                    entries[#entries + 1] = {job = {id = row.id, build = row.build, status = "queued",
                        characterKey = FC.state.characterKey, planRevision = key,
                        goal = goal, requirements = {req}},
                        id = 1, itemID = row.itemID, kind = row.kind, quantity = quantity, requirement = req,
                        procurementKey = key, procurementRecipient = name, procurementIssued = issued,
                        purchaseOrderID = row.purchaseOrderID, craftOrderID = row.craftOrderID,
                        stockpileFillPolicy = row.stockpileFillPolicy,
                        procurementIncoming = pending - issued, procurementVendorPending = vendorPending,
                        procurementVendorSent = vendorSent}
                end
            end
        end
    end
    table.sort(entries, function(a, b) return a.job.id < b.job.id end)
    return entries
end

local function getNeed(entry, vendorTail)
    local row, actor, store = resolve(entry)
    if not row or not row.active then return end
    if vendorTail and (vendorTail.kind ~= "vendor" or vendorTail.status ~= "issued"
        or vendorTail.buyer ~= actor.key or row.receipts[#row.receipts] ~= vendorTail) then return end
    local owner = FC.NetworkInventory.GetActor(row.owner)
    if not FC.NetworkOrders.SameWorld(actor, owner) then return end
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if not FC.Queue.IsClearing(job) and job.status ~= "invalidated" then
            for _, requirement in ipairs(job.requirements or {}) do
                if requirement.itemID == row.itemID and FC.Queue.AcquisitionRemaining(job, requirement) > 0 then return end
            end
        end
    end
    local vendorBatchID = vendorTail and (vendorTail.vendorBatchID or vendorTail.id)
    local stockpileRoot = row.stockpileFillPolicy and row.craftOrderID
    local stockpileSpent = 0
    for _, candidate in pairs(store.rows) do
        if candidate.world == row.world then
            if candidate.itemID == row.itemID then
                for _, receipt in ipairs(candidate.receipts) do
                    if receipt.status == "issued" and (candidate == row or receipt.buyer == actor.key) then
                        local sameBatch = vendorBatchID and candidate == row and receipt.kind == "vendor"
                            and receipt.buyer == actor.key and (receipt.vendorBatchID or receipt.id) == vendorBatchID
                        if not sameBatch then return end
                    end
                end
            end
            if stockpileRoot and candidate.purchaseOrderID and candidate.craftOrderID == stockpileRoot then
                local _, spent = otherPurchases(candidate)
                stockpileSpent = stockpileSpent + spent
            end
        end
    end
    local quantity, pending = outstanding(row)
    if quantity <= 0 then return end
    local cap, budget = terms(row)
    local req = row.requirement
    -- An estimate or a saved commodity book can age while the crafter is offline.
    local reviewable = row.kind == "auction" and not row.fixedAuctionPrice and not req.offer
        and not req.auctionLots and not req.auctionNeedsReplan and req.source ~= "manual"
        and (req.estimate == true or req.source == "auction" and req.availability == "actual")
    local vendorAlternative = row.kind == "auction" and not row.auctionOnly
        and (not row.sourceChoice or row.sourceChoice == "auto")
        and not req.offer and not req.auctionLots and req.source ~= "manual"
    local offer = req.offer or req.quote
    local vendorReviewable = row.kind == "vendor" and not row.fixedAuctionPrice
        and not req.auctionLots and (req.estimate == true or offer and offer.estimate == true
            or not offer and not req.maxUnitPrice and not req.maxTotalPrice)
    if row.purchaseOrderID and vendorAlternative and req.estimate == true and not (req.maxUnitPrice or req.maxTotalPrice) then
        vendorReviewable = true
    end
    local auction = _G.FluxAuctionRestock
    local craftingOrder = row.craftingOrder == true and auction and auction.SupportsLogisticsCraftingOrder == true
    local stockpileSpendingLimit, stockpilePriceRevision, stockpileCheckoutBlocked, stockpileRemainingBudget
    if row.stockpileFillPolicy then
        local stockpile = FC.Stockpile
        stockpilePriceRevision = stockpile and stockpile.GetPurchasePriceRevision
            and stockpile.GetPurchasePriceRevision(row.stockpileFillPolicy)
        local outputQuantity = row.stockpileFillQuantity
        local valid = stockpileRoot and whole(stockpilePriceRevision) and budget
            and whole(outputQuantity) and outputQuantity > 0 and stockpile.GetCurrentPriceLimit
        local limit = valid and stockpile.GetCurrentPriceLimit(row.stockpileFillPolicy, outputQuantity)
        stockpileCheckoutBlocked = not valid or (limit ~= nil and (not whole(limit) or row.stockpileReceiptsIncomplete))
        stockpileRemainingBudget = not stockpileCheckoutBlocked and limit and math.max(0, limit - stockpileSpent)
        stockpileSpendingLimit = stockpileCheckoutBlocked and 0
            or stockpileRemainingBudget and math.min(budget, stockpileRemainingBudget) or budget
        budget = stockpileSpendingLimit
    end
    local result = {remaining = quantity, toBuy = quantity, purchaseRemaining = quantity, maxUnitPrice = cap,
        maxTotalPrice = budget, stockpileSpendingLimit = stockpileSpendingLimit,
        stockpilePriceRevision = stockpilePriceRevision, stockpileCheckoutBlocked = stockpileCheckoutBlocked,
        stockpileRemainingBudget = stockpileRemainingBudget,
        pendingIncoming = pending, pendingMail = 0, routedQuantity = pending,
        craftingOrder = craftingOrder, reviewable = craftingOrder or reviewable,
        vendorAlternative = vendorAlternative, vendorReviewable = vendorReviewable}
    if row.kind == "vendor" and offer and whole(offer.bundleSize) and offer.bundleSize > 0 then
        result.vendorOrderQuantity = Pricing.VendorOrderQuantity(offer, quantity)
    end
    return result
end

function P.GetNeed(entry)
    return getNeed(entry)
end

function P.GetVendorNeed(entry, offer, review, vendorTail)
    local need = getNeed(entry, vendorTail)
    if not need or need.stockpileCheckoutBlocked or entry.requirement.autoBuyBlocked
        or not (need.vendorAlternative or entry.kind == "vendor")
        or type(offer) ~= "table" or offer.qualified ~= true or offer.kind ~= "vendor"
        or offer.itemID ~= entry.itemID or offer.actorKey ~= entry.job.characterKey
        or offer.unit ~= "item" and offer.unit ~= "items"
        or not whole(offer.bundlePrice) or not whole(offer.bundleSize) or offer.bundleSize <= 0 then return end
    local bundle, price = offer.bundleSize, offer.bundlePrice
    local unit = price / bundle
    local quantity = Pricing.VendorOrderQuantity(offer, need.toBuy)
    local cost = Pricing.VendorCost(offer, quantity)
    if not cost or need.stockpileSpendingLimit and cost > need.stockpileSpendingLimit then return end
    local logistics = FC.Logistics
    local goal = entry.job.goal or {}
    local choices = goal.sourceChoices
    local choice = choices and choices[tostring(entry.itemID)]
    if goal.auctionOnly and goal.auctionOnly[entry.itemID]
        or choice and choice.source ~= "auto" and choice.source ~= "vendor" then return end
    local cheaper, auction
    if logistics and logistics.IsAuctionCheaperForVendor then
        cheaper, auction = logistics.IsAuctionCheaperForVendor(offer, need.toBuy)
        if cheaper then return end
    end
    local compared
    if auction and auction.quantity == need.toBuy then
        if whole(auction.totalCopper) then
            compared = true
        elseif whole(auction.vendorCost) then
            if cost > auction.vendorCost then return end
            compared = true
        end
    end
    if need.vendorAlternative and need.reviewable
        and (compared or need.maxUnitPrice and unit <= need.maxUnitPrice or need.toBuy * price <= bundle) then
        -- Reprice the accepted auction estimate using the live merchant terms.
        need.maxUnitPrice, need.maxTotalPrice = unit, cost
    elseif not need.maxUnitPrice or unit > need.maxUnitPrice or not need.maxTotalPrice or cost > need.maxTotalPrice then
        if review ~= true or not need.vendorReviewable then return end
        -- Merchant discounts belong to the buyer. An explicit purchase may
        -- use the buyer's current quote in place of the crafter's estimate.
        need.maxUnitPrice, need.maxTotalPrice, need.vendorPriceReviewed = unit, cost, true
    end
    need.vendorOrderQuantity = quantity
    return need
end

function P.CountCarried(itemID)
    local _, actor = context()
    if not actor then return end
    local getCount = C_Item and C_Item.GetItemCount or GetItemCount
    local count = actor.scopeVerified and getCount and getCount(itemID, false, false)
    if whole(count) then return count end
    return FC.NetworkInventory.GetLiveLocationCount(actor.key, "bags", itemID)
end

local function refresh()
    FC:Emit("PROCUREMENT_CHANGED")
end

local function transferable(row, actor)
    local network = FC.Network
    if not (network and network.CanRequestItem) then return true end
    local allowed = network.CanRequestItem(row.itemID, false, true)
    if row.purchaseOrderID then return row.owner == actor.key or allowed == true end
    return allowed ~= false
end

local function captureVendorCost(receipt, offer)
    local costs = Flux and Flux.AcquisitionCosts
    if not costs or not offer then return end
    local identity = costs.GetIdentity(offer.itemLink or offer.link)
    local owner = identity and costs.GetCurrentOwner()
    local id = owner and costs.NewTransactionID()
    if id then receipt.acquisitionCost = { id = id, owner = owner, identity = identity } end
end

local function issueReceipt(row, receipt)
    receipt.id = ("%d/%d"):format(row.id, #row.receipts + 1)
    row.receipts[#row.receipts + 1] = receipt
    row.pending[receipt.id] = true
    return receipt
end

function P.Begin(entry, source, quantity, totalCopper, before, stackIndex, approvedOffer, reviewVendor, vendorTail)
    local row, actor = resolve(entry)
    if vendorTail and (source ~= "vendor" or not approvedOffer
        or before ~= vendorTail.before + vendorTail.purchasedQuantity) then return end
    local need = row and (source == "vendor" and approvedOffer and P.GetVendorNeed(entry, approvedOffer, reviewVendor, vendorTail)
        or source == "vendor" and approvedOffer == nil and row.kind == "vendor" and P.GetNeed(entry)
        or source == "auction" and P.GetNeed(entry))
    local limit = need and (source == "vendor" and need.vendorOrderQuantity or need.toBuy)
    if not need or need.stockpileCheckoutBlocked or not whole(quantity) or quantity == 0
        or not whole(totalCopper) or not whole(before)
        or need.stockpileSpendingLimit and totalCopper > need.stockpileSpendingLimit then return end
    if source == "vendor" and approvedOffer and (quantity % Pricing.VendorIncrement(approvedOffer) ~= 0
        or totalCopper ~= Pricing.VendorCost(approvedOffer, quantity)) then return end
    if source == "vendor" and approvedOffer and quantity < need.toBuy and FC.Logistics
        and FC.Logistics.IsAuctionCheaperForVendor and FC.Logistics.IsAuctionCheaperForVendor(approvedOffer, quantity) then return end
    local reviewed = source == "auction" and need.reviewable and type(approvedOffer) == "table"
        and approvedOffer.procurementKey == entry.procurementKey and approvedOffer.actorKey == entry.job.characterKey
        and approvedOffer.quantity == quantity and whole(approvedOffer.totalCopper) and totalCopper <= approvedOffer.totalCopper
    local liveCraft = source == "auction" and need.craftingOrder
    if liveCraft and (not reviewed or totalCopper <= 0 or totalCopper ~= approvedOffer.totalCopper) then return end
    local allowedSurplus = reviewed and approvedOffer.allowSurplus == true and totalCopper > 0
        and totalCopper == approvedOffer.totalCopper
    if quantity > limit and not allowedSurplus then return end
    local offer = source == "auction" and row.kind == "vendor" and (row.requirement.offer or row.requirement.quote)
    local replacesPack = offer and whole(offer.bundleSize) and offer.bundleSize > 1 and not offer.exactQuantity
        and whole(offer.bundlePrice) and quantity == need.toBuy
        and totalCopper < Pricing.VendorCost(offer, Pricing.VendorOrderQuantity(offer, quantity))
    local overUnit = not replacesPack and (source ~= "vendor" or not approvedOffer)
        and need.maxUnitPrice and totalCopper > quantity * need.maxUnitPrice
    if not reviewed and (not need.maxUnitPrice or not need.maxTotalPrice or totalCopper > need.maxTotalPrice or overUnit) then return end
    if not transferable(row, actor) then return end
    if stackIndex then
        local lot = row.requirement.auctionLots and row.requirement.auctionLots[stackIndex]
        local used = row.requirement.auctionLotsFilled and row.requirement.auctionLotsFilled[stackIndex] or 0
        for _, purchase in ipairs(row.receipts) do
            if purchase.status ~= "failed" and purchase.stackIndex == stackIndex then used = used + 1 end
        end
        if not lot or quantity ~= lot.quantity or totalCopper > lot.total or used >= (lot.count or 1) then return end
    elseif not liveCraft and row.requirement.auctionLots then
        return
    end
    local receipt = {buyer = actor.key, status = "issued",
        quantity = math.min(quantity, need.toBuy), purchasedQuantity = quantity,
        totalCopper = totalCopper, before = before, kind = source, stackIndex = stackIndex,
        vendorBatchID = vendorTail and (vendorTail.vendorBatchID or vendorTail.id)}
    if source == "vendor" and approvedOffer then
        receipt.issuedAt = GetServerTime and GetServerTime() or time and time()
        captureVendorCost(receipt, approvedOffer)
    end
    issueReceipt(row, receipt)
    refresh()
    return receipt
end

function P.BeginVendorGroup(shares, quantity, totalCopper, before, offer, review)
    if type(shares) ~= "table" or #shares < 2 or not whole(quantity) or quantity == 0
        or not whole(totalCopper) or not whole(before) or not whole(before + quantity)
        or type(offer) ~= "table" or offer.qualified ~= true or offer.kind ~= "vendor"
        or not whole(offer.bundlePrice) or not whole(offer.bundleSize) or offer.bundleSize == 0
        or quantity % Pricing.VendorIncrement(offer) ~= 0 or Pricing.VendorCost(offer, quantity) ~= totalCopper
        or offer.availableUnits ~= nil and (not whole(offer.availableUnits) or offer.availableUnits < quantity) then return end

    local claims, seen, stockpileClaims, issued, spent = {}, {}, {}, 0, 0
    local stamp = GetServerTime and GetServerTime() or time and time()
    for _, share in ipairs(shares) do
        if type(share) ~= "table" then return end
        local entry = share.entry
        local row, actor = resolve(entry)
        if not row or seen[row] or row.itemID ~= offer.itemID or not whole(share.quantity) or share.quantity == 0
            or share.quantity % Pricing.VendorIncrement(offer) ~= 0 or not transferable(row, actor)
            or row.requirement.auctionLots then return end
        local need = P.GetVendorNeed(entry, offer, review)
        local nextIssued = issued + share.quantity
        local nextSpent = Pricing.VendorCost(offer, nextIssued)
        local copper = nextSpent - spent
        local logistics = FC.Logistics
        local stockpileRoot = row.stockpileFillPolicy and row.craftOrderID
        local prior = stockpileRoot and (stockpileClaims[stockpileRoot] or 0)
        if not need or share.quantity > need.toBuy or nextIssued > quantity
            or not whole(copper) or copper ~= share.totalCopper or copper > need.maxTotalPrice
            or prior and need.stockpileRemainingBudget and copper + prior > need.stockpileRemainingBudget
            or share.quantity < need.toBuy and logistics and logistics.IsAuctionCheaperForVendor
                and logistics.IsAuctionCheaperForVendor(offer, share.quantity) then return end
        claims[#claims + 1] = {row = row, receipt = {buyer = actor.key, kind = "vendor", status = "issued",
            before = before + issued, purchasedQuantity = share.quantity, quantity = share.quantity,
            totalCopper = copper, issuedAt = stamp, vendorGroupAfter = before + quantity}}
        if stockpileRoot then stockpileClaims[stockpileRoot] = prior + copper end
        seen[row], issued, spent = true, nextIssued, nextSpent
    end
    if issued ~= quantity or spent ~= totalCopper or P.CountCarried(offer.itemID) ~= before then return end

    local receipts = {}
    for index, claim in ipairs(claims) do
        captureVendorCost(claim.receipt, offer)
        receipts[index] = issueReceipt(claim.row, claim.receipt)
    end
    refresh()
    return receipts
end

local function ownedReceipt(entry, receipt)
    local row, actor = resolve(entry)
    if row and receipt and receipt.buyer == actor.key and row.pending[receipt.id] then
        for _, purchase in ipairs(row.receipts) do
            if purchase == receipt then return row end
        end
    end
end

function P.Fail(entry, receipt)
    local row = ownedReceipt(entry, receipt)
    if not row or receipt.status ~= "issued" then return end
    receipt.status, row.pending[receipt.id] = "failed", nil
    refresh()
end

function P.ValidateTransfer(data)
    local store, actor, world = journal()
    local build = tostring(FC.state.build)
    for _, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world and row.build == build and row.owner == data.recipientKey and row.itemID == data.itemID
            and row.purchaseOrderID == data.purchaseOrderID and row.jobID == data.jobID
            and row.requirementID == data.requirementID then
            for _, receipt in ipairs(row.receipts) do
                if receipt.id == data.receiptID and receipt.buyer == actor.key and not receipt.orderID
                    and receipt.status == "carried" and receipt.quantity == data.quantity then return true end
            end
        end
    end
    return false
end

local mailWakeQueued
local function wakeSender()
    local followup = FC.NetworkFollowup
    if mailWakeQueued or not (followup and followup.AutoStageAtMailbox) then return end
    if C_Timer and C_Timer.After then
        mailWakeQueued = true
        C_Timer.After(0, function()
            mailWakeQueued = nil
            followup.AutoStageAtMailbox()
        end)
    else
        followup.AutoStageAtMailbox()
    end
end

local function sendReady(row, receipt)
    if not row.active or receipt.orderID or receipt.status ~= "carried" or receipt.routing then return end
    local orders = FC.NetworkOrders
    local _, actor = context()
    if not actor or actor.key ~= receipt.buyer then return end
    local collectLocally = row.purchaseOrderID and actor.key == row.owner
    local route = collectLocally and orders.CompleteCraftPurchase or not collectLocally and orders.CreateProcurementTransfer
    if not route then return end
    receipt.routing = true
    local order = route({recipientKey = row.owner, jobID = row.jobID, requirementID = row.requirementID,
        purchaseOrderID = row.purchaseOrderID, itemID = row.itemID, quantity = receipt.quantity, receiptID = receipt.id})
    receipt.routing = nil
    if not order then return end
    receipt.orderID = collectLocally and row.purchaseOrderID or order.id
    row.pending[receipt.id] = nil
    if not collectLocally then wakeSender() end
end

local function purchasedUnits(receipt)
    return receipt.purchasedQuantity or receipt.quantity
end

function P.Confirm(entry, receipt, native)
    local row = ownedReceipt(entry, receipt)
    if not row or receipt.status ~= "issued" then return false end
    if receipt.kind == "vendor" then
        local count = P.CountCarried(row.itemID)
        local after = receipt.vendorGroupAfter or receipt.before + receipt.purchasedQuantity
        if not whole(count) or count < after then return false end
        receipt.status = "carried"
        local costs, claim = Flux and Flux.AcquisitionCosts, receipt.acquisitionCost
        if costs and claim and GetServerTime and costs.GetCurrentOwner() == claim.owner then
            costs.RecordAcquisition({ id = claim.id, owner = claim.owner, identity = claim.identity,
                quantity = receipt.purchasedQuantity, copper = receipt.totalCopper, source = "vendor",
                at = GetServerTime(), evidence = receipt.id, confirmed = true })
        end
        sendReady(row, receipt)
    else
        if not native or not whole(native.attemptID) or native.attemptID == 0
            or native.quantity ~= purchasedUnits(receipt) or native.totalCopper ~= receipt.totalCopper then return false end
        receipt.status = "awaiting"
        receipt.attemptID = native.attemptID
        receipt.confirmedAt = GetServerTime and GetServerTime() or time and time()
    end
    refresh()
    return true
end

function P.GetIssuedVendorReceipts(maxAge)
    local store, actor, world = journal()
    local items = {}
    local now = GetServerTime and GetServerTime() or time and time()
    if not whole(now) then return items end
    for key, row in pairs(store and store.rows or {}) do
        if (row.purchaseOrderID or row.owner ~= actor.key) and row.world == world and row.build == tostring(FC.state.build) then
            local entry
            for _, receipt in ipairs(row.receipts) do
                local age = whole(receipt.issuedAt) and now - receipt.issuedAt
                if receipt.buyer == actor.key and receipt.kind == "vendor" and receipt.status == "issued"
                    and age and age >= 0 and age < maxAge then
                    entry = entry or {job = {id = row.id, characterKey = FC.state.characterKey}, kind = row.kind,
                        itemID = row.itemID, procurementKey = key}
                    items[#items + 1] = {entry = entry, receipt = receipt, age = age}
                end
            end
        end
    end
    return items
end

function P.GetIncoming(items, readyOnly)
    local store, actor, world = journal()
    local holds
    if readyOnly then
        local _, roots = P.GetCraftVendorNeeds()
        holds = roots
    end
    for _, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world and not (holds and holds[row.craftOrderID]) then
            for _, receipt in ipairs(row.receipts) do
                if receipt.buyer == actor.key and receipt.status == "awaiting" then
                    items[row.itemID] = (items[row.itemID] or 0) + purchasedUnits(receipt) - (receipt.collected or 0)
                end
            end
        end
    end
    return items
end

local function public(value, kind)
    if (not issecretvalue or not issecretvalue(value)) and type(value) == kind then return value end
end

local function now()
    return GetServerTime and GetServerTime() or time and time() or 0
end

local function awaitingPurchases(items)
    local store, actor, world = journal()
    local watched = {}
    for _, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world and row.build == tostring(FC.state.build)
            and (not items or items[row.itemID]) then
            for _, receipt in ipairs(row.receipts) do
                if receipt.buyer == actor.key and receipt.status == "awaiting" and whole(receipt.confirmedAt) then
                    local list = watched[row.itemID] or {}
                    watched[row.itemID] = list
                    list[#list + 1] = {row = row, receipt = receipt}
                end
            end
        end
    end
    for _, list in pairs(watched) do
        table.sort(list, function(a, b)
            local left, right = a.receipt, b.receipt
            if left.confirmedAt ~= right.confirmedAt then return left.confirmedAt < right.confirmedAt end
            return left.id < right.id
        end)
    end
    return watched
end

local function countMailCarried(itemID)
    local _, actor = context()
    local inventory = FC.NetworkInventory
    local count = inventory.GetLocalPickupCount or inventory.GetLiveLocationCount
    return actor and count(actor.key, "bags", itemID)
end

local function readInbox(watched, captureBags)
    if not next(watched) or not (GetInboxNumItems and GetInboxHeaderInfo and GetInboxItem and GetInboxInvoiceInfo) then return end
    local count, total = GetInboxNumItems()
    if not whole(count) or not whole(total) or count ~= total or count > 100 then return end
    local view = {stacks = {}, present = {}, actorKey = FC.state.characterKey}
    local stamp = now()
    for index = 1, count do
        local _, _, sender, subject, _, cod, days, attachments = GetInboxHeaderInfo(index)
        if not (public(sender, "string") or public(subject, "string") or whole(attachments)) then return end
        if whole(attachments) and attachments > 0 then
            local kind, _, _, bid, buyout, _, _, _, _, _, invoiceCount = GetInboxInvoiceInfo(index)
            bid, buyout = public(bid, "number"), public(buyout, "number")
            local noCOD = public(cod, "number") == 0 or (not issecretvalue or not issecretvalue(cod)) and cod == nil
            local buyer = public(kind, "string") == "buyer" and noCOD
            local age = public(days, "number") and days > 0 and days <= 31 and math.max(0, 30 - days) * 86400
            local known = 0
            for slot = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
                local _, id, _, quantity, _, _, currency = GetInboxItem(index, slot)
                if public(currency, "boolean") == true or whole(id) and id > 0 and whole(quantity) and quantity > 0 then
                    known = known + 1
                    if whole(id) and watched[id] then
                        view.present[id] = true
                        if buyer and age then
                            -- The buyer invoice can cover several individual attachments.
                            local invoiceQuantity = whole(invoiceCount) and math.max(quantity, invoiceCount) or quantity
                            local key = ("%d/%d/%d/%s/%s"):format(id, quantity, invoiceQuantity, tostring(bid), tostring(buyout))
                            local stack = view.stacks[key]
                            if not stack then
                                stack = {itemID = id, quantity = quantity, invoiceQuantity = invoiceQuantity, bid = bid, buyout = buyout,
                                    receivedAt = stamp - age, count = 0}
                                view.stacks[key] = stack
                            end
                            stack.count = stack.count + 1
                            stack.receivedAt = math.min(stack.receivedAt, stamp - age)
                        end
                    end
                    if known == attachments then break end
                end
            end
            if known ~= attachments then return end
        end
    end
    if captureBags then
        view.bags = {}
        for id in pairs(view.present) do
            view.bags[id] = countMailCarried(id)
        end
    end
    return view
end

local function invoiceMatches(stack, receipt)
    local quantity = purchasedUnits(receipt)
    local function paid(price)
        return price and price > 0 and (price == receipt.totalCopper
            or price * quantity == receipt.totalCopper * stack.invoiceQuantity)
    end
    return receipt.confirmedAt <= stack.receivedAt + 120 and now() - receipt.confirmedAt <= 30 * 86400
        and stack.quantity <= quantity - (receipt.collected or 0) and (paid(stack.bid) or paid(stack.buyout))
end

local mailbox, observedInbox, collecting = nil, nil, {}

-- Some clients update the native slot before a secure post-hook runs. Keep the
-- original complete inbox observation across either single or whole-mail takes.
function P.NoteInboxTake()
    if not mailbox or mailbox.actorKey ~= FC.state.characterKey then mailbox = readInbox(awaitingPurchases(), true) end
end

local function observeRemoval(current)
    local previous = mailbox
    mailbox = current
    if not previous or previous.actorKey ~= current.actorKey then return end
    local removedItems = {}
    local stamp = now()
    for key, stack in pairs(previous.stacks) do
        local removed = stack.count - (current.stacks[key] and current.stacks[key].count or 0)
        local before = previous.bags[stack.itemID]
        if removed > 0 then removedItems[stack.itemID] = true end
        if removed > 0 and whole(before) then
            local item = collecting[stack.itemID]
            if not item or item.actorKey ~= current.actorKey or stamp > item.expires then
                item = {before = before, actorKey = current.actorKey, stacks = {}}
                collecting[stack.itemID] = item
            end
            item.expires = stamp + 8
            item.stacks[#item.stacks + 1] = {stack = stack, count = removed}
        end
    end
    -- A bag update may arrive before the inbox actually removes its slot.
    for key, stack in pairs(current.stacks) do
        local id = stack.itemID
        if previous.stacks[key] and not removedItems[id] and whole(previous.bags[id]) then
            current.bags[id] = previous.bags[id]
        end
    end
end

function P.GetMailboxSupplyRecipients()
    local watched = awaitingPurchases()
    local recipients = {}
    if not next(watched) then return recipients end
    local _, holds = P.GetCraftVendorNeeds()

    local function match(stack)
        for _, purchase in ipairs(watched[stack.itemID] or {}) do
            if not holds[purchase.row.craftOrderID] and invoiceMatches(stack, purchase.receipt) then
                recipients[purchase.row.owner] = true
            end
        end
    end

    local current = readInbox(watched)
    for _, stack in pairs(current and current.stacks or {}) do match(stack) end
    local stamp = now()
    for _, pickup in pairs(collecting) do
        if pickup.actorKey == FC.state.characterKey and stamp <= pickup.expires then
            for _, removal in ipairs(pickup.stacks) do
                if removal.count > 0 then match(removal.stack) end
            end
        end
    end
    return recipients
end

local function recordCarried(receipt, quantity)
    receipt.collected = (receipt.collected or 0) + quantity
    if receipt.collected == purchasedUnits(receipt) then
        receipt.status = "carried"
        return true
    end
end

function P.ReconcileInbox()
    if not next(collecting) then return end
    local watched, ready, changed = awaitingPurchases(collecting), {}, false
    for id, item in pairs(collecting) do
        local purchases = watched[id]
        if not purchases or item.actorKey ~= FC.state.characterKey or now() > item.expires then
            collecting[id] = nil
        else
            local carried = countMailCarried(id)
            if whole(carried) then
                for _, removal in ipairs(item.stacks) do
                    local stack = removal.stack
                    while removal.count > 0 and carried - item.before >= stack.quantity do
                        local found
                        for _, purchase in ipairs(purchases) do
                            if purchase.receipt.status == "awaiting" and invoiceMatches(stack, purchase.receipt) then
                                found = purchase
                                break
                            end
                        end
                        if not found then removal.count = 0; break end
                        removal.count, item.before = removal.count - 1, item.before + stack.quantity
                        if recordCarried(found.receipt, stack.quantity) then ready[#ready + 1] = found end
                        changed = true
                    end
                end
                local retained = {}
                for _, removal in ipairs(item.stacks) do
                    if removal.count > 0 then retained[#retained + 1] = removal end
                end
                item.stacks = retained
                if #retained == 0 then collecting[id] = nil end
            end
        end
    end
    for _, purchase in ipairs(ready) do sendReady(purchase.row, purchase.receipt) end
    if changed then refresh() end
end

local function mailboxVisible()
    local frame = _G.MailFrame
    local visible = frame and (frame.IsVisible or frame.IsShown)
    return visible and visible(frame) and not (InCombatLockdown and InCombatLockdown())
end

local function recoverable(automatic)
    local ready = {}
    if observedInbox ~= FC.state.characterKey or not mailboxVisible() then return ready end
    local watched = awaitingPurchases()
    local current = automatic and mailbox or readInbox(watched)
    if not current then return ready end
    local verified = not automatic and current or nil
    local _, actor = context()
    local orders, inventory, queue = FC.NetworkOrders, FC.NetworkInventory, FC.Queue
    local stamp = now()
    for id, list in pairs(watched) do
        local carried = not current.present[id] and not collecting[id] and countMailCarried(id)
        if whole(carried) then
            local baseline, quantity, valid = 0, 0, true
            for _, purchase in ipairs(list) do
                local receipt = purchase.receipt
                local owner = inventory.GetActor(purchase.row.owner)
                if not whole(receipt.before) or not orders.SameWorld(actor, owner) then
                    valid = false
                    break
                end
                if automatic and (not whole(receipt.attemptID) or receipt.attemptID == 0
                    or receipt.confirmedAt > stamp or stamp - receipt.confirmedAt >= 30 * 86400) then
                    valid = false
                    break
                end
                baseline = math.max(baseline, receipt.before)
                quantity = quantity + purchasedUnits(receipt)
            end
            local gain = carried - baseline
            local available = queue.AvailableCount and queue.AvailableCount(id, carried)
            -- An exact gain against acknowledged purchases can resume on its
            -- own. Keep excess gains eligible only for the explicit review.
            if valid and gain >= quantity and (not automatic or gain == quantity)
                and (not available or available >= quantity) then
                if verified == nil then verified = readInbox(watched) or false end
                if verified and not verified.present[id] then
                    for _, purchase in ipairs(list) do ready[#ready + 1] = purchase end
                end
            end
        end
    end
    table.sort(ready, function(a, b) return a.receipt.id < b.receipt.id end)
    return ready
end

local function recoveryLine(purchase)
    local owner = FC.NetworkInventory.GetActor(purchase.row.owner)
    return {receiptID = purchase.receipt.id, itemID = purchase.row.itemID, quantity = purchase.receipt.quantity,
        recipient = owner and (owner.name or owner.displayName) or purchase.row.owner}
end

function P.GetRecovery()
    local proposed = {}
    for _, purchase in ipairs(recoverable()) do proposed[#proposed + 1] = recoveryLine(purchase) end
    return proposed
end

local function routeCollected(ready)
    for _, purchase in ipairs(ready) do
        local receipt = purchase.receipt
        receipt.collected, receipt.status = purchasedUnits(receipt), "carried"
    end
    for _, purchase in ipairs(ready) do sendReady(purchase.row, purchase.receipt) end
    refresh()
end

function P.RecoverCollected(proposed)
    local ready = recoverable()
    if #ready == 0 or type(proposed) ~= "table" or #ready ~= #proposed then return false end
    for index, purchase in ipairs(ready) do
        local current, shown = recoveryLine(purchase), proposed[index]
        if type(shown) ~= "table" or shown.receiptID ~= current.receiptID or shown.itemID ~= current.itemID
            or shown.quantity ~= current.quantity or shown.recipient ~= current.recipient then return false end
    end
    routeCollected(ready)
    return true
end

local function retryCarried()
    local store, actor, world = journal()
    for _, row in pairs(store and store.rows or {}) do
        if row.active and row.world == world then
            for _, receipt in ipairs(row.receipts) do
                if receipt.buyer == actor.key and receipt.status == "carried" then sendReady(row, receipt) end
            end
        end
    end
end

local pickupRequest, hookedMailWorker, resumeQueued, resumeMailbox

local function collectPurchases()
    local mail = Flux and Flux.Mail
    if not mail or not mail.TakeRestockItems then return end
    if hookedMailWorker ~= mail and hooksecurefunc and type(mail.OnJobStateChanged) == "function" then
        local hooked = pcall(hooksecurefunc, mail, "OnJobStateChanged", function(running)
            if not running then resumeMailbox() end
        end)
        if hooked then hookedMailWorker = mail end
    end
    if mail.GetJobGroup and mail.GetJobGroup() then return end

    local incoming = P.GetIncoming({}, true)
    if not next(incoming) then pickupRequest = nil; return end
    local actor = FC.state.characterKey
    local current = observedInbox == actor and mailbox
    local signature = {}
    if current then
        for key, stack in pairs(current.stacks) do
            if incoming[stack.itemID] then signature[#signature + 1] = key .. "=" .. stack.count end
        end
        if #signature == 0 then return end
    elseif GetInboxNumItems then
        -- The owner can scan loaded pages while the complete inbox is unavailable.
        local loaded, total = GetInboxNumItems()
        if not whole(loaded) or loaded == 0 then return end
        signature[1] = "loaded=" .. loaded .. "/" .. (whole(total) and total or "?")
    else return end
    for id, quantity in pairs(incoming) do signature[#signature + 1] = id .. "=" .. quantity end
    table.sort(signature)
    local key = table.concat(signature, ";")
    if pickupRequest and pickupRequest.actor == actor and pickupRequest.key == key then return end
    local request = {actor = actor, key = key}
    pickupRequest = request
    if mail.TakeRestockItems(true) ~= true and pickupRequest == request then pickupRequest = nil end
end

resumeMailbox = function()
    if resumeQueued or not mailboxVisible() then return end
    local pass = {retries = 0}
    resumeQueued = pass
    local function settle()
        if resumeQueued ~= pass then return end
        if not mailboxVisible() then resumeQueued = nil; return end
        if C_Mail and C_Mail.IsCommandPending and C_Mail.IsCommandPending() then
            if pass.retries < 5 and C_Timer and C_Timer.After then
                pass.retries = pass.retries + 1
                C_Timer.After(0.025 * 2 ^ pass.retries, settle)
            else resumeQueued = nil end
            return
        end
        retryCarried()
        local ready = recoverable(true)
        if #ready > 0 then routeCollected(ready) end
        collectPurchases()
        resumeQueued = nil
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, settle) else settle() end
end

if FC.disabled then return end
FC:On("READY", function()
    P.Publish()
    -- The inbox event handles both forms of native pickup. A post-hook also
    -- seeds a baseline when the first command precedes the inbox event.
    if hooksecurefunc and TakeInboxItem then hooksecurefunc("TakeInboxItem", P.NoteInboxTake) end
    if hooksecurefunc and AutoLootMailItem then hooksecurefunc("AutoLootMailItem", P.NoteInboxTake) end
    if not CreateFrame then return end
    local frame = CreateFrame("Frame")
    for _, event in ipairs({"MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "MAIL_FAILED", "MAIL_SUCCESS",
        "MAIL_SEND_SUCCESS", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED"}) do
        pcall(frame.RegisterEvent, frame, event)
    end
    frame:SetScript("OnEvent", function(_, event)
        if event == "MAIL_CLOSED" then
            mailbox, observedInbox, pickupRequest, resumeQueued = nil, nil, nil, nil
            return
        end
        if event == "MAIL_INBOX_UPDATE" then
            local current = readInbox(awaitingPurchases(), true)
            observedInbox = current and current.actorKey
            if current then observeRemoval(current) end
            P.ReconcileInbox()
        else
            P.ReconcileInbox()
        end
        resumeMailbox()
    end)
end)
FC:On("QUEUE_CHANGED", P.Publish)
FC:On("NETWORK_ORDERS_CHANGED", P.Publish)
FC:On("ACQUISITION_CHANGED", function(_, status, entry)
    if entry and entry.job and not entry.procurementKey and (status == "issued" or status == "uncertain"
        or status == "confirmed" or status == "auctionPurchased" or status == "blocked") then P.Publish() end
end)
FC:On("INVENTORY_CHANGED", function(_, _, changed)
    if not changed or not changed.regions or changed.regions.bags then
        P.ReconcileInbox()
        resumeMailbox()
    end
end)
