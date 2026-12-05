local handlers, merchant, timers = {}, {}, {}
local carried, amountSpent, dispatches = 0, 0, 0
local active, completed, workflowBusy, craftItem
local offer = {kind = "vendor", itemID = 42, unit = "item", actorKey = "city", slot = 1,
    offerId = "merchant:1", bundleSize = 1, bundlePrice = 5, availableUnits = 50, qualified = true}
local need = {toBuy = 3, maxUnitPrice = 5, maxTotalPrice = 15}
local entry = {kind = "vendor", itemID = 42, procurementKey = "crafter:job:1", requirement = {},
    job = {characterKey = "city", goal = {autoBuyVendor = true}}}
local vendorWins, expectManual

local FC = {
    On = function(_, event, handler) handlers[event] = handler end,
    Logistics = {IsPurchaseBlocked = function(_, _, remoteVendor)
        assert(remoteVendor, "remote procurement must ignore its own receipt lease")
        return workflowBusy
    end},
    Execution = {BlocksPurchase = function(itemID) return itemID == craftItem end},
    Procurement = {
        CountCarried = function() return carried end,
        GetEntries = function() return {entry} end,
        GetNeed = function() return not active and not completed and need or nil end,
        GetVendorNeed = function(row, live)
            assert(row == entry and live == offer and live.qualified)
            if row.kind == "auction" and not vendorWins then return end
            return not active and not completed and need or nil
        end,
        Begin = function(row, kind, quantity, copper, before, _, live, manual)
            assert(row == entry and kind == "vendor")
            assert(not active and not completed and before == carried)
            assert((manual == true) == (expectManual == true), "only a deliberate merchant action approves a manual price")
            if row.kind == "auction" then assert(live == offer, "a source change is authorized by the live merchant offer") end
            active = {quantity = quantity, copper = copper, before = before}
            return active
        end,
        Confirm = function(row, receipt)
            assert(row == entry and receipt == active)
            if carried - receipt.before < receipt.quantity then return false end
            active, completed = nil, receipt.quantity
            return true
        end,
    },
}

Flux = {
    Events = {Register = function(event, handler) merchant[event] = handler end},
    RestockPolicy = {
        version = 1,
        AllowsAutomaticVendorPurchase = function() return true end,
        GetAcquisitions = function(itemID, actorKey)
            assert(itemID == entry.itemID and actorKey == "city")
            return {offer}
        end,
        ExecuteAcquisition = function(live, units, authorize)
            local copper = live.bundlePrice * units / live.bundleSize
            if live.exactQuantity then copper = math.ceil(copper) end
            if not authorize(live, units) then return false end
            assert(not active, "the price-less policy preflight must not issue a receipt")
            if not authorize(live, units, copper) then return false end
            dispatches, amountSpent = dispatches + 1, amountSpent + copper
            return true, nil, units
        end,
    },
}
C_Timer = {After = function(delay, handler)
    if delay == 0 then timers[#timers + 1] = handler end
end}
GetMoney = function() return 100 - amountSpent end
GetMerchantItemMaxStack = function() return 20 end

local function tick()
    local pending = timers
    timers = {}
    for _, handler in ipairs(pending) do handler() end
end

local base = arg and arg[1] or "."
assert(loadfile(base .. "/FluxCraft/Pricing.lua"))("FluxLogistics", FC)
assert(loadfile(base .. "/FluxCraft/ProcurementVendor.lua"))("FluxLogistics", FC)
handlers.READY()

local passive = assert(FC.ProcurementVendor.GetStage())
assert(passive.items[entry.itemID] == 3 and not passive.canBuy and not FC.ProcurementVendor.BuyStage(passive.key),
    "a pending vendor row remains visible without an action until the merchant is ready")

offer.bundlePrice = 6
merchant.MERCHANT_SHOW()
tick()
assert(dispatches == 0, "a vendor quote above the accepted cap must not dispatch")

offer.bundlePrice = 5
workflowBusy = true
merchant.MERCHANT_UPDATE()
tick()
assert(dispatches == 0, "the alt must wait for its current local acquisition workflow")

workflowBusy = false
craftItem = entry.itemID
handlers.EXECUTION_CHANGED()
tick()
assert(dispatches == 0 and not FC.ProcurementVendor.GetStage().canBuy,
    "remote procurement leaves a material alone while crafting changes its bag count")
craftItem = 9000
handlers.EXECUTION_CHANGED()
tick()
assert(dispatches == 1 and active.quantity == 3 and amountSpent == 15 and FC.ProcurementVendor.HasPendingPurchase(),
    "remote procurement buys and journals other items during the active craft")
craftItem = nil

merchant.MERCHANT_UPDATE()
tick()
assert(dispatches == 1 and not completed, "an issued purchase needs a full bag receipt before it can ship")

merchant.MERCHANT_CLOSED()
carried = 2
handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
assert(not completed, "a partial inventory update is insufficient proof")
carried = 3
handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
assert(completed == 3 and not active and not FC.ProcurementVendor.HasPendingPurchase(),
    "a late bag receipt settles and releases the workflow after the merchant closes")

completed, carried = nil, 0
entry.job.goal.autoBuyVendor = false
merchant.MERCHANT_SHOW()
tick()
assert(dispatches == 1, "visiting a merchant must honor the original auto-buy setting")
local stage = assert(FC.ProcurementVendor.GetStage())
assert(stage.canBuy and stage.items[entry.itemID] == 3)
assert(not FC.ProcurementVendor.BuyStage("old-quote") and dispatches == 1)
expectManual = true
assert(FC.ProcurementVendor.BuyStage(stage.key) and dispatches == 2, "a deliberate purchase can use the same receipt path")
expectManual = nil

merchant.MERCHANT_CLOSED()
carried = 3
handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
assert(completed == 3)
completed, carried = nil, 0
entry.kind, entry.job.goal.autoBuyVendor = "auction", true
offer.bundleSize, offer.bundlePrice = 5, 20
need = {toBuy = 2, vendorAlternative = true, vendorOrderQuantity = 5, maxUnitPrice = 4, maxTotalPrice = 20}
vendorWins = false
merchant.MERCHANT_SHOW()
tick()
assert(dispatches == 2 and not FC.ProcurementVendor.GetStage(),
    "an accepted auction row does not buy from a merchant at a worse unit price")
vendorWins = true
merchant.MERCHANT_UPDATE()
tick()
assert(dispatches == 3 and active.quantity == 5 and active.copper == 20 and amountSpent == 50,
    "a cheaper merchant can buy a full pack to meet the two-item request on the auction row")
carried = 5
handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
assert(completed == 5 and not active)

merchant.MERCHANT_CLOSED()
completed, carried = nil, 0
entry.kind = "vendor"
offer.exactQuantity, offer.bundlePrice = true, 18
need = {toBuy = 1, vendorOrderQuantity = 1, maxUnitPrice = 4, maxTotalPrice = 4}
local oldFunds, copperLeft = GetMoney, 3
GetMoney = function() return copperLeft end
merchant.MERCHANT_SHOW()
tick()
assert(dispatches == 3, "three copper cannot authorize the rounded four-copper vial")
copperLeft = 4
merchant.MERCHANT_UPDATE()
tick()
assert(dispatches == 4 and active.quantity == 1 and active.copper == 4 and amountSpent == 54,
    "an exact offer buys only the one requested vial and rounds the debit")
carried = 1
handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
assert(completed == 1 and not active)
GetMoney = oldFunds

do
    merchant.MERCHANT_CLOSED()
    tick()
    local rows, offers, needed, issuedByItem, latest, stock, delivered = {}, {}, {}, {}, {}, {}, {}
    for _, itemID in ipairs({42, 43}) do
        rows[#rows + 1] = {kind = "vendor", itemID = itemID, procurementKey = "crafter:burst:" .. itemID,
            requirement = {}, job = {characterKey = "city", goal = {autoBuyVendor = false}}}
        offers[itemID] = {kind = "vendor", itemID = itemID, unit = "item", actorKey = "city", slot = itemID - 41,
            offerId = "merchant:burst:" .. itemID, bundleSize = 5, bundlePrice = 20, availableUnits = 100, qualified = true}
    end
    needed[42], needed[43] = 100, 15
    local receipts, nativeCalls = {}, {}
    local partialFirst, ambiguousAt = true, nil
    local wallet = 440
    GetMoney = function() return wallet end
    GetMerchantItemMaxStack = function() return 60 end
    FC.Procurement.GetEntries = function() return rows end
    FC.Procurement.CountCarried = function(itemID) return stock[itemID] or 0 end
    FC.Procurement.GetNeed = function(row, prior)
        local itemID = row.itemID
        local units = needed[itemID] - (issuedByItem[itemID] or 0)
        if units > 0 and (not latest[itemID] or latest[itemID].confirmed or prior == latest[itemID]) then
            return {toBuy = units, vendorOrderQuantity = units, maxUnitPrice = 4, maxTotalPrice = units * 4}
        end
    end
    FC.Procurement.GetVendorNeed = function(row, live, _, prior)
        assert(live == offers[row.itemID])
        return FC.Procurement.GetNeed(row, prior)
    end
    FC.Procurement.Begin = function(row, source, units, copper, before, _, live, manual, prior)
        local itemID = row.itemID
        assert(source == "vendor" and live == offers[itemID] and manual)
        local previous = latest[itemID]
        if previous and not previous.confirmed then
            assert(prior == previous and before == previous.before + previous.purchasedQuantity,
                "another chunk extends only its own pending batch and reserves its next bag watermark")
        else
            assert(not prior and before == (stock[itemID] or 0))
        end
        local receipt = {id = #receipts + 1, quantity = units, purchasedQuantity = units, totalCopper = copper,
            itemID = itemID, before = before, kind = source, status = "issued"}
        receipts[#receipts + 1], latest[itemID] = receipt, receipt
        issuedByItem[itemID] = (issuedByItem[itemID] or 0) + units
        return receipt
    end
    FC.Procurement.Confirm = function(row, receipt)
        if receipt.confirmed or (stock[row.itemID] or 0) < receipt.before + receipt.purchasedQuantity then return false end
        receipt.confirmed, receipt.status = true, "carried"
        delivered[row.itemID] = (delivered[row.itemID] or 0) + receipt.quantity
        return true
    end
    Flux.RestockPolicy.GetAcquisitions = function(itemID, buyer)
        assert(buyer == "city")
        return {assert(offers[itemID])}
    end
    Flux.RestockPolicy.ExecuteAcquisition = function(live, requested, authorize)
        assert(authorize(live, requested))
        local units = partialFirst and #nativeCalls == 0 and 40 or requested
        assert(authorize(live, units, units * 4))
        nativeCalls[#nativeCalls + 1] = {itemID = live.itemID, requested = requested, units = units}
        if #nativeCalls == ambiguousAt then error("native outcome unknown after authorization") end
        return true, nil, units
    end
    local function flush()
        local iterations = 0
        while #timers > 0 do
            iterations = iterations + 1
            assert(iterations <= 12, "the worker stops scheduling when no further purchase is affordable")
            tick()
        end
    end

    merchant.MERCHANT_SHOW()
    flush()
    assert(#nativeCalls == 0 and FC.ProcurementVendor.BuyRequirements())
    flush()
    assert(#nativeCalls == 3 and nativeCalls[1].requested == 60 and nativeCalls[1].units == 40
        and nativeCalls[2].itemID == 42 and nativeCalls[2].units == 60
        and nativeCalls[3].itemID == 43 and nativeCalls[3].units == 10 and not next(delivered),
        "the worker uses the native final quantity, then shares the reserved wallet across immediate SKUs")
    assert(receipts[1].totalCopper == 160 and receipts[2].totalCopper == 240 and receipts[3].totalCopper == 40)

    wallet, stock[42] = 0, 39
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(not delivered[42] and #nativeCalls == 3)
    stock[42], stock[43] = 40, 10
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(delivered[42] == 40 and delivered[43] == 10 and #nativeCalls == 3)
    stock[42] = 100
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(delivered[42] == 100 and delivered[43] == 10 and #nativeCalls == 3,
        "overlapping native receipts consume only their observed bag gains and never issue twice")

    local function newOrder(quantity, availableCopper)
        merchant.MERCHANT_CLOSED()
        flush()
        needed[42], needed[43], offers[42].availableUnits = quantity, 0, quantity
        issuedByItem, latest, stock, delivered, receipts, nativeCalls = {}, {}, {}, {}, {}, {}
        wallet, partialFirst = availableCopper, false
        merchant.MERCHANT_SHOW()
        flush()
    end

    newOrder(850, 3500)
    assert(FC.ProcurementVendor.BuyRequirements())
    flush()
    assert(#nativeCalls == 12 and issuedByItem[42] == 720 and not delivered[42],
        "a large order issues up to the native-call limit before waiting for bag evidence")
    stock[42] = 719
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(#nativeCalls == 12 and delivered[42] == 660,
        "partial confirmation leaves the last slice pending and does not start the remainder")
    stock[42], wallet = 720, 620
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(#nativeCalls == 15 and nativeCalls[13].units == 60 and nativeCalls[14].units == 60
        and nativeCalls[15].units == 10 and issuedByItem[42] == 850 and delivered[42] == 720,
        "the remainder issues on verified bags without another click")
    stock[42], wallet = 850, 100
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(#nativeCalls == 15 and delivered[42] == 850)

    newOrder(180, 1000)
    ambiguousAt = 2
    assert(FC.ProcurementVendor.BuyRequirements())
    flush()
    merchant.MERCHANT_UPDATE()
    flush()
    assert(#nativeCalls == 2 and #receipts == 2 and not delivered[42],
        "an error after native authorization retains the receipt and stops the same-SKU burst")
    stock[42], wallet = 120, 520
    handlers.INVENTORY_CHANGED(FC, {}, {regions = {bags = true}})
    flush()
    assert(delivered[42] == 120 and #nativeCalls == 2,
        "late proof settles an ambiguous receipt without automatically repeating or extending it")
end

do
    merchant.MERCHANT_CLOSED()
    tick()
    local reagent = 3371
    local rows = {
        {kind = "vendor", itemID = reagent, procurementKey = "crafter:1:vials", requirement = {},
            job = {characterKey = "city", goal = {autoBuyVendor = true}}},
        {kind = "vendor", itemID = reagent, procurementKey = "crafter:2:vials", requirement = {},
            job = {characterKey = "city", goal = {autoBuyVendor = true}}},
    }
    local sharedOffer = {kind = "vendor", itemID = reagent, unit = "item", actorKey = "city", slot = 1,
        offerId = "merchant:vials", revision = 1, bundleSize = 5, bundlePrice = 18, exactQuantity = true,
        availableUnits = 20, qualified = true}
    local stock, calls, receipts, credited
    local function prepare(manual)
        merchant.MERCHANT_CLOSED()
        tick()
        stock, calls, receipts, credited = 0, {}, {}, {}
        for _, row in ipairs(rows) do row.job.goal.autoBuyVendor = not manual end
    end
    local function record(row, quantity, debit, before, groupAfter)
        assert(not receipts[row] and quantity <= 2 and debit <= 8)
        local receipt = {quantity = quantity, totalCopper = debit, before = before,
            purchasedQuantity = quantity, vendorGroupAfter = groupAfter, kind = "vendor", status = "issued"}
        receipts[row] = receipt
        return receipt
    end
    FC.Procurement.GetEntries = function() return rows end
    FC.Procurement.CountCarried = function(itemID) assert(itemID == reagent); return stock end
    FC.Procurement.GetNeed = function(row)
        if not receipts[row] then return {toBuy = 2, vendorOrderQuantity = 2, maxUnitPrice = 4, maxTotalPrice = 8} end
    end
    FC.Procurement.GetVendorNeed = function(row, live)
        assert(live == sharedOffer)
        return FC.Procurement.GetNeed(row)
    end
    FC.Procurement.Begin = function(row, source, quantity, copper, before)
        assert(source == "vendor")
        return record(row, quantity, copper, before)
    end
    FC.Procurement.BeginVendorGroup = function(shares, units, copper, before, live)
        assert(live == sharedOffer and units == 4 and copper == 15 and before == 0)
        assert(#shares == 2 and shares[1].entry == rows[1] and shares[2].entry == rows[2])
        assert(shares[1].quantity == 2 and shares[2].quantity == 2
            and shares[1].totalCopper + shares[2].totalCopper == copper,
            "one merchant debit is apportioned to the two exact order requirements")
        local issued, offset = {}, 0
        for index, share in ipairs(shares) do
            issued[index] = record(share.entry, share.quantity, share.totalCopper, before + offset, before + units)
            offset = offset + share.quantity
        end
        return issued
    end
    FC.Procurement.Confirm = function(row, receipt)
        assert(receipts[row] == receipt and receipt.status == "issued")
        if stock < (receipt.vendorGroupAfter or receipt.before + receipt.purchasedQuantity) then return false end
        assert(not credited[row])
        credited[row], receipt.status = receipt.quantity, "carried"
        return true
    end
    GetMoney = function() return 100 end
    GetMerchantItemMaxStack = function() return 20 end
    Flux.RestockPolicy.GetAcquisitions = function(itemID, buyer)
        assert(itemID == reagent and buyer == "city")
        return {sharedOffer}
    end
    Flux.RestockPolicy.ExecuteAcquisition = function(live, units, authorize)
        assert(live == sharedOffer and authorize(live, units))
        for _, receipt in pairs(receipts) do
            assert(receipt.status == "carried", "the dry-run quote must not claim any requirement")
        end
        local total = FC.Pricing.VendorCost(live, units)
        assert(authorize(live, units, total))
        calls[#calls + 1] = {quantity = units, totalCopper = total}
        return true, nil, units
    end

    for _, manual in ipairs({false, true}) do
        prepare(manual)
        merchant.MERCHANT_SHOW()
        tick()
        if manual then
            local stage = assert(FC.ProcurementVendor.GetStage())
            assert(#calls == 0 and stage.items[reagent] == 4 and stage.canBuy)
            assert(FC.ProcurementVendor.BuyStage(stage.key))
        end
        assert(#calls == 1 and calls[1].quantity == 4 and calls[1].totalCopper == 15,
            "two two-vial shortages dispatch one four-vial purchase with one copper rounding")
        assert(not next(credited) and FC.ProcurementVendor.HasPendingPurchase())
        stock = 3
        merchant.BAG_UPDATE_DELAYED()
        tick()
        assert(#calls == 1 and not next(credited), "partial bag proof leaves the grouped debit pending")
        stock = 4
        merchant.BAG_UPDATE_DELAYED()
        merchant.BAG_UPDATE_DELAYED()
        tick()
        assert(#calls == 1 and credited[rows[1]] == 2 and credited[rows[2]] == 2
            and not FC.ProcurementVendor.HasPendingPurchase(),
            "full bag proof apportions the purchase once even when events repeat")
    end

    prepare(false)
    GetMerchantItemMaxStack = function() return 2 end
    merchant.MERCHANT_SHOW()
    tick()
    assert(#calls == 1 and calls[1].quantity == 2,
        "an aggregate larger than the native command limit uses the permitted quantity")
    stock = 2
    merchant.BAG_UPDATE_DELAYED()
    tick()
    assert(#calls == 2 and calls[2].quantity == 2 and credited[rows[1]] == 2 and not credited[rows[2]])
    stock = 4
    merchant.BAG_UPDATE_DELAYED()
    tick()
    assert(#calls == 2 and credited[rows[2]] == 2 and not FC.ProcurementVendor.HasPendingPurchase())
end

print("procurement vendor tests passed")
