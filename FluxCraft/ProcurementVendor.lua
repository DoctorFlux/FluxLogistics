local _, FC = ...

local Vendor = {}
FC.ProcurementVendor = Vendor
local Pricing = FC.Pricing

local merchantOpen, scheduled, manualPass, dispatching, reconciling, fundsLeft
local schedule
local active = {}
local declined = {}
local maxCallsPerPass = 12
local observationTime = 16
local mailPhases = {
    ["open-mailbox"] = true, ["prepare-mail"] = true, ["send-mail"] = true,
    ["check-mail"] = true, ["collect-mail"] = true, ["retrieve-mail"] = true,
}

local function amount(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
        and value >= 0 and value < math.huge
end

local function count(value)
    return amount(value) and value % 1 == 0
end

local function policy()
    local owner = Flux and Flux.RestockPolicy
    if owner and owner.version == 1 and owner.GetAcquisitions and owner.ExecuteAcquisition then return owner end
end

local function allowed(entry, owner, automatic)
    if (entry.kind ~= "vendor" and entry.kind ~= "auction") or entry.requirement.autoBuyBlocked then return false end
    if not automatic then return true end
    local settings = FC.Logistics and FC.Logistics.GetSettings and FC.Logistics.GetSettings()
    return entry.job.goal and entry.job.goal.autoBuyVendor == true and (not settings or settings.autoBuyVendor ~= false)
        and (not owner.AllowsAutomaticVendorPurchase or owner.AllowsAutomaticVendorPurchase() == true)
end

local function terms(offer, entry)
    return type(offer) == "table" and offer.kind == "vendor" and offer.qualified == true and offer.itemID == entry.itemID
        and offer.actorKey == entry.job.characterKey and (offer.unit == "item" or offer.unit == "items")
        and count(offer.bundlePrice) and count(offer.bundleSize) and offer.bundleSize > 0
        and (offer.availableUnits == nil or count(offer.availableUnits))
end

local function quote(offer, need, funds, stock)
    if not need or not count(need.toBuy) or need.toBuy == 0
        or not amount(need.maxUnitPrice) or not amount(need.maxTotalPrice) then return end
    local bundle, price = offer.bundleSize, offer.bundlePrice
    if price / bundle > need.maxUnitPrice then return end
    local requested = need.vendorOrderQuantity or need.toBuy
    if not count(requested) or requested < need.toBuy then return end
    local units = math.min(requested, offer.availableUnits or requested)
    if stock then units = math.min(units, stock) end
    local maximum = count(offer.slot) and offer.slot > 0 and GetMerchantItemMaxStack
        and GetMerchantItemMaxStack(offer.slot)
    if count(maximum) and maximum > 0 then units = math.min(units, maximum) end
    local budget = need.maxTotalPrice
    if price > 0 then
        local money = GetMoney and GetMoney()
        if not count(money) then return end
        if funds then money = math.min(money, funds) end
        budget = math.min(budget, money)
    end
    local affordable = Pricing.VendorAffordableQuantity(offer, units, budget)
    if offer.exactQuantity == true and price % bundle ~= 0 and affordable and affordable >= bundle and affordable < requested then
        -- Align non-final commands with the price denomination so only the
        -- last command needs copper rounding.
        affordable = math.floor(affordable / bundle) * bundle
    end
    if affordable and affordable > 0 then return affordable end
end

local function sameOffer(offer, live)
    return offer.offerId == live.offerId and offer.slot == live.slot and offer.unit == live.unit
        and offer.bundleSize == live.bundleSize and offer.bundlePrice == live.bundlePrice
        and (offer.exactQuantity == true) == (live.exactQuantity == true)
        and offer.locationKey == live.locationKey and offer.marketContext == live.marketContext
end

local function findOffer(owner, entry, review, approval)
    local getNeed = FC.Procurement.GetVendorNeed
    if not getNeed then return end
    for _, offer in ipairs(owner.GetAcquisitions(entry.itemID, entry.job.characterKey) or {}) do
        if terms(offer, entry) and (not approval or sameOffer(approval.offer, offer)) then
            local need = getNeed(entry, offer, review)
            if approval and need and need.toBuy > approval.remaining then return end
            local quantity = quote(offer, need, fundsLeft)
            if quantity then return offer, quantity, need end
        end
    end
end

local function canBuy()
    if not merchantOpen or (InCombatLockdown and InCombatLockdown())
        or (GetCursorInfo and GetCursorInfo()) then return false end
    return not FC.Logistics.IsPurchaseBlocked(nil, false, true)
end

function Vendor.HasPendingPurchase()
    return dispatching == true or next(active) ~= nil
end

local function usedByCraft(itemID)
    local execution = FC.Execution
    return execution and execution.BlocksPurchase and execution.BlocksPurchase(itemID)
end

local function reconcile()
    if dispatching or reconciling or not next(active) then return end
    reconciling = true
    local settled
    for itemID, purchases in pairs(active) do
        -- Each baseline includes the earlier requests in its burst. Only
        -- credit the prefix that a bag count has actually verified.
        while purchases[1] do
            local purchase = purchases[1]
            if not FC.Procurement.Confirm(purchase.entry, purchase.receipt) then break end
            table.remove(purchases, 1)
            settled = true
        end
        if #purchases == 0 then active[itemID] = nil end
    end
    if not next(active) then fundsLeft = nil end
    reconciling = nil
    return settled
end

local function watch(itemID, purchases, delay)
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(delay, function()
        if active[itemID] ~= purchases then return end
        reconcile()
        -- An unresolved claim still prevents buying it twice. Stop observing
        -- unrelated future bag changes as proof of this native command.
        if active[itemID] == purchases then active[itemID] = nil end
        if not next(active) then fundsLeft = nil end
        schedule()
    end)
end

local function buy(owner, entry, automatic, approval, batch)
    if active[entry.itemID] or not canBuy() or not allowed(entry, owner, automatic)
        or usedByCraft(entry.itemID) then return false end
    local procurement = FC.Procurement
    local visit, review = merchantOpen, not automatic
    local offer, quantity, need = findOffer(owner, entry, review, approval)
    if not offer then return false end
    local before = procurement.CountCarried(entry.itemID)
    if not count(before) then return false end
    local stock, tail = offer.availableUnits, nil
    local purchases = {}
    while quantity and batch.calls > 0 do
        local receipt, issuedUnits
        local function authorize(live, units, totalCopper)
            if receipt or merchantOpen ~= visit or not allowed(entry, owner, automatic) or usedByCraft(entry.itemID)
                or not terms(live, entry) or not sameOffer(offer, live) or not count(units) or units == 0
                or units > quantity or units % Pricing.VendorIncrement(live) ~= 0
                or live.availableUnits and units > live.availableUnits then return false end
            local copper = Pricing.VendorCost(live, units)
            if not copper then return false end
            -- FluxUI preflights without a price. Journal its exact native command.
            if totalCopper == nil then return true end
            if totalCopper ~= copper or copper > batch.funds then return false end
            receipt = procurement.Begin(entry, "vendor", units, copper, before, nil, live, review, tail)
            if not receipt then return false end
            issuedUnits = units
            batch.funds = batch.funds - copper
            fundsLeft = batch.funds
            if approval then approval.remaining = approval.remaining - math.min(units, need.toBuy) end
            purchases[#purchases + 1] = {entry = entry, receipt = receipt}
            active[entry.itemID] = purchases
            if #purchases == 1 then watch(entry.itemID, purchases, observationTime) end
            return true
        end

        batch.calls = batch.calls - 1
        local called, accepted, _, issued = pcall(owner.ExecuteAcquisition, offer, quantity, authorize)
        if not receipt then return tail ~= nil, not called or accepted end
        -- An error can follow a native buy. Keep the claim until the bag update.
        if not called or not accepted or (issued ~= nil and issued ~= issuedUnits) then return true, true end
        tail, before = receipt, before + issuedUnits
        if stock then stock = stock - issuedUnits end
        if batch.calls == 0 or merchantOpen ~= visit or not canBuy() or (approval and approval.remaining == 0) then break end
        need = procurement.GetVendorNeed(entry, offer, review, tail)
        if approval and need and need.toBuy > approval.remaining then break end
        quantity = quote(offer, need, batch.funds, stock)
    end
    return tail ~= nil
end

local function buyGroup(owner, entry, entries, automatic, eligible, batch)
    local procurement = FC.Procurement
    if #entries < 2 or not procurement.BeginVendorGroup or active[entry.itemID] or not canBuy()
        or usedByCraft(entry.itemID) then return end
    local visit, review = merchantOpen, not automatic
    local _, approval = eligible(entry)
    local offer, firstQuantity, firstNeed = findOffer(owner, entry, review, approval)
    if not offer or firstQuantity ~= firstNeed.toBuy then return end
    local shares, approvals, quantity, total = {}, {}, 0, 0
    for _, candidate in ipairs(entries) do
        local enabled, approved
        if candidate.itemID == entry.itemID then enabled, approved = eligible(candidate) end
        if enabled then
            local live, units, need = findOffer(owner, candidate, review, approved)
            if live and sameOffer(offer, live) and units == need.toBuy then
                local combined = quantity + units
                local cost = Pricing.VendorCost(offer, combined)
                if cost and quote(offer, {toBuy = combined, maxUnitPrice = offer.bundlePrice / offer.bundleSize,
                    maxTotalPrice = cost}, batch.funds) == combined then
                    shares[#shares + 1] = {entry = candidate, quantity = units, totalCopper = cost - total}
                    approvals[#shares] = approved
                    quantity, total = combined, cost
                end
            end
        end
    end
    if #shares < 2 or shares[1].entry ~= entry then return end
    local before = procurement.CountCarried(entry.itemID)
    if not count(before) then return end
    local receipts
    local function authorize(live, units, totalCopper)
        if receipts or merchantOpen ~= visit or not terms(live, entry) or not sameOffer(offer, live)
            or units ~= quantity or usedByCraft(entry.itemID) or live.availableUnits and units > live.availableUnits
            or procurement.CountCarried(entry.itemID) ~= before then return false end
        for _, share in ipairs(shares) do
            if not eligible(share.entry) then return false end
        end
        if totalCopper == nil then return true end
        if totalCopper ~= total or totalCopper > batch.funds then return false end
        receipts = procurement.BeginVendorGroup(shares, units, totalCopper, before, live, review)
        if not receipts then return false end
        local purchases = {}
        for index, share in ipairs(shares) do
            local approved = approvals[index]
            if approved then approved.remaining = approved.remaining - share.quantity end
            purchases[index] = {entry = share.entry, receipt = receipts[index]}
        end
        active[entry.itemID] = purchases
        batch.funds = batch.funds - totalCopper
        fundsLeft = batch.funds
        watch(entry.itemID, purchases, observationTime)
        return true
    end
    batch.calls = batch.calls - 1
    local called, accepted, _, issued = pcall(owner.ExecuteAcquisition, offer, quantity, authorize)
    if not receipts then return false, not called or accepted end
    return true, not called or not accepted or issued ~= nil and issued ~= quantity
end

local function currentStage(priorityRoots)
    local owner, procurement = policy(), FC.Procurement
    if not merchantOpen or not owner or not procurement then return end
    local items, approved, stamp, firstItem = {}, {}, {}, nil
    for _, entry in ipairs(procurement.GetEntries()) do
        if (not priorityRoots or priorityRoots[entry.craftOrderID]) and allowed(entry, owner, false)
            and not usedByCraft(entry.itemID) then
            local offer, quantity, need = findOffer(owner, entry, true)
            if offer then
                items[entry.itemID] = (items[entry.itemID] or 0) + need.toBuy
                approved[#approved + 1] = {entry = entry, offer = offer, remaining = need.toBuy}
                firstItem = firstItem or entry.itemID
                if entry.itemID == firstItem then
                    stamp[#stamp + 1] = ("procurement/%q/%q/%q/%d/%d/%d/%d/%d"):format(entry.procurementKey,
                        tostring(offer.offerId), tostring(offer.revision), quantity, offer.bundlePrice,
                        offer.bundleSize, offer.exactQuantity == true and 1 or 0, need.toBuy)
                end
            end
        end
    end
    if firstItem then return {items = items, key = table.concat(stamp, "|"), canBuy = not dispatching and canBuy(),
        beforeNetworkMail = priorityRoots ~= nil}, approved, owner end
end

local function passiveStage()
    local procurement = FC.Procurement
    if not procurement then return end
    local items = {}
    for _, entry in ipairs(procurement.GetEntries()) do
        if entry.kind == "vendor" then
            local need = procurement.GetNeed(entry)
            if need and count(need.toBuy) and need.toBuy > 0 then
                items[entry.itemID] = (items[entry.itemID] or 0) + need.toBuy
            end
        end
    end
    if not next(items) then return end
    local followup = FC.NetworkFollowup
    local action = followup and followup.GetAction and followup.GetAction()
    if not action or not mailPhases[action.phase] then
        return {items = items, key = "procurement/vendor", canBuy = false}
    end
end

local function pendingStage()
    local procurement = FC.Procurement
    if procurement and procurement.GetCraftVendorNeeds then
        local items, roots = procurement.GetCraftVendorNeeds()
        if next(items) then
            local stage, approved, owner = currentStage(roots)
            if stage then return stage, approved, owner end
            return {items = items, key = "procurement/craft-vendor", canBuy = false, beforeNetworkMail = true}
        end
    end
    return currentStage()
end

function Vendor.GetStage()
    return pendingStage() or passiveStage()
end

local function runPass(owner, entries, manualOnly)
    if dispatching or reconciling or not canBuy() then return false end
    local money = GetMoney and GetMoney()
    if not count(money) then return false end
    local batch = {calls = maxCallsPerPass, funds = math.min(money, fundsLeft or money)}
    local pass, bought = manualPass, false
    dispatching = true
    local function attempt(automatic)
        local function eligible(entry)
            local key = entry.procurementKey
            local approval = pass and pass.orders[key]
            if declined[key] or not allowed(entry, owner, automatic) then return end
            if automatic then return not approval end
            return approval and approval.remaining > 0, approval
        end
        for _, entry in ipairs(entries) do
            if batch.calls == 0 then break end
            local key = entry.procurementKey
            local enabled, approval = eligible(entry)
            if enabled then
                local began, inconsistent = buyGroup(owner, entry, entries, automatic, eligible, batch)
                if not began and not inconsistent and batch.calls > 0 then
                    began, inconsistent = buy(owner, entry, automatic, approval, batch)
                end
                bought = bought or began
                if inconsistent then declined[key] = true end
            end
        end
    end
    if pass and pass.visit == merchantOpen then attempt(false) end
    if not manualOnly then attempt(true) end
    dispatching = nil
    local settled = reconcile()
    if settled or bought and batch.calls == 0 then schedule() end
    return bought
end

local function startManualPass(owner, approved)
    local pass = manualPass or {visit = merchantOpen, orders = {}}
    for _, approval in ipairs(approved) do
        local terms = {}
        for name, value in pairs(approval.offer) do terms[name] = value end
        approval.offer = terms
        local key = approval.entry.procurementKey
        pass.orders[key], declined[key] = approval, nil
    end
    manualPass = pass
    if dispatching or reconciling or not canBuy() then
        schedule()
        return true
    end
    if runPass(owner, FC.Procurement.GetEntries(), true) then return true end
    return false, FC.L and FC.L.offerChanged
end

function Vendor.BuyStage(key)
    local stage, approved, owner = pendingStage()
    if not stage or not stage.canBuy or stage.key ~= key then return false, FC.L and FC.L.offerChanged end
    local matching = {}
    for _, row in ipairs(approved) do
        if row.entry.itemID == approved[1].entry.itemID then matching[#matching + 1] = row end
    end
    return startManualPass(owner, matching)
end

function Vendor.BuyRequirements()
    local stage, approved, owner = currentStage()
    if not stage then return false, FC.L and FC.L.offerChanged end
    return startManualPass(owner, approved)
end

local function warmMerchantIndex(entries, owner)
    local native = _G.FluxVendorAuto
    local ensureIndex = native and (native.EnsureMerchantIndex or native.GetMerchantItemIndex)
    if not ensureIndex or not GetMerchantNumItems then return end
    for _, entry in ipairs(entries) do
        if entry.quantity and entry.quantity > 0 and allowed(entry, owner, false) then
            local slots = GetMerchantNumItems()
            if count(slots) and slots > 0 then ensureIndex(false) end
            return
        end
    end
end

schedule = function()
    if not merchantOpen or scheduled or not (C_Timer and C_Timer.After) then return end
    local visit = merchantOpen
    scheduled = visit
    C_Timer.After(0, function()
        if scheduled ~= visit then return end
        scheduled = nil
        if merchantOpen ~= visit then return end
        reconcile()
        local owner, procurement = policy(), FC.Procurement
        if not owner or not procurement then return end
        local entries = procurement.GetEntries()
        warmMerchantIndex(entries, owner)
        runPass(owner, entries, false)
    end)
end

if FC.disabled then return end
FC:On("READY", function()
    local procurement = FC.Procurement
    if procurement and procurement.GetIssuedVendorReceipts then
        for _, purchase in ipairs(procurement.GetIssuedVendorReceipts(observationTime)) do
            local itemID = purchase.entry.itemID
            active[itemID] = active[itemID] or {}
            table.insert(active[itemID], purchase)
        end
        for itemID, purchases in pairs(active) do
            table.sort(purchases, function(a, b) return a.receipt.before < b.receipt.before end)
            watch(itemID, purchases, observationTime - purchases[1].age)
        end
        reconcile()
    end
    local events = Flux and Flux.Events
    if not events or not events.Register then return end
    events.Register("MERCHANT_SHOW", function()
        merchantOpen, declined, manualPass, fundsLeft = {}, {}, nil, nil
        schedule()
    end)
    events.Register("MERCHANT_UPDATE", schedule)
    events.Register("MERCHANT_CLOSED", function()
        merchantOpen, scheduled, manualPass = nil, nil, nil
        reconcile()
    end)
    events.Register("PLAYER_REGEN_ENABLED", schedule)
    events.Register("BAG_UPDATE_DELAYED", function()
        if reconcile() then schedule() end
    end)
    local native = _G.FluxVendorAuto
    if native and native.RegisterMerchantIndexListener then native.RegisterMerchantIndexListener(schedule) end
end)

FC:On("QUEUE_CHANGED", schedule)
FC:On("NETWORK_ORDERS_CHANGED", schedule)
FC:On("EXECUTION_CHANGED", schedule)
FC:On("ACQUISITION_CHANGED", schedule)
FC:On("RESTOCK_POLICY_CHANGED", schedule)
FC:On("INVENTORY_CHANGED", function(_, _, context)
    local regions = context and context.regions
    if not regions or regions.bags then
        reconcile()
        schedule()
    end
end)
