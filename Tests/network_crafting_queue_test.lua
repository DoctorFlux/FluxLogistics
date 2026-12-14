local function actor(name, active)
    return {key = name .. "-Realm", name = name, mailRecipient = name, realm = "Realm",
        client = "forever", interface = 16001, region = 3, faction = "Alliance",
        scopeVerified = true, currentlyActive = active}
end

local tailor, banker, alchemist = actor("Tailor", true), actor("Banker"), actor("Alchemist")
local actors = {[tailor.key] = tailor, [banker.key] = banker, [alchemist.key] = alchemist}
local fc = {state = {characterKey = "tailor-guid", build = 16001, clientBuild = "test", db = {}, char = {}, ready = true}}
time = function() return 123400 end
GetServerTime = time
Enum = {ItemBind = {None = 0, OnEquip = 2}}
GetItemInfo = function(itemID)
    return "Item " .. itemID, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, Enum.ItemBind.None
end

local bag, bolt, cloth, dye, herb, thread = 1000, 1001, 1002, 1003, 1004, 1005
local function reagent(itemID, quantity) return {itemID = itemID, quantity = quantity} end
local function recipe(id, output, reagents)
    return {id = id, recipeID = id, professionId = 197, outputItemID = output, outputKind = "item",
        yield = 1, learned = true, completeness = "complete", characterKey = fc.state.characterKey, reagents = reagents}
end
local bagRecipe = recipe("bag", bag, {reagent(bolt, 1), reagent(dye, 2), reagent(thread, 1)})
local boltRecipe = recipe("bolt", bolt, {reagent(cloth, 4)})
local catalog = {recipesById = {bag = bagRecipe, bolt = boltRecipe}, byOutput = {[bag] = {"bag"}, [bolt] = {"bolt"}}, revision = 1}
local function stock(quantity)
    return {{characterKey = banker.key, location = "bags", status = "cached", available = true, transferable = true, quantity = quantity}}
end
local inventory = {characters = {tailor, banker, alchemist}, activeCharacter = tailor,
    ready = true, revision = 1, provider = "fixture", byItem = {[cloth] = stock(5), [herb] = stock(6)},
    coverage = {[tailor.key] = {bags = "live"}, [banker.key] = {bags = "cached"}, [alchemist.key] = {bags = "cached"}}}
local recipes = {revision = 1, characters = {}, byItem = {[dye] = {{recipeId = "dye", characterKey = alchemist.key,
    name = "Cerulean Dye", yield = 1, completeness = "complete", reagents = {reagent(herb, 3)}}}}}

fc.On = function() end
fc.Emit = function() end
fc.Catalog = {Snapshot = function() return catalog end, Get = function(id) return catalog.recipesById[id] end}
fc.InventoryAdapter = {Snapshot = function() return {} end, Count = function() return 0 end,
    GetRevision = function() return "bags-test" end, GetStatus = function() return {source = "fixture", reliable = true} end}
fc.NetworkInventory = {Snapshot = function() return inventory end, GetCurrentActor = function() return tailor end,
    GetActor = function(key) return actors[key] end}
fc.NetworkRecipes = {Snapshot = function() return recipes end}
fc.MarketAdapter = {QuoteItems = function() return {[bolt] = 1, [cloth] = 100, [dye] = 500, [bag] = 1000}, {} end}
Flux = {RestockPolicy = {version = 1, GetVendorPriceEstimate = function(itemID)
    if itemID == thread then
        return {itemID = thread, unit = "item", bundleSize = 5, bundlePrice = 25, unitPrice = 5,
            estimate = true, source = "vendor", provenance = "fixture"}
    end
end}}

for _, module in ipairs({"Locale", "Planner", "Graph", "Pricing", "Queue", "Network", "NetworkOrders", "Logistics"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", fc)
end
assert(fc.Queue.Initialize(fc.state.char))
local args = {recipeId = bagRecipe.id, quantity = 1}
local function preview() return fc.Logistics.Preview(args, catalog) end
local plan = assert(preview())
assert(plan.status == "sourcing" and #plan.tasks == 2 and plan.tasks[1].recipeId == boltRecipe.id,
    "owned account cloth makes the local bolt path available even with a cheaper market bolt")
local job = assert(fc.Queue.Accept(plan, preview))

local clothOrder, dyeOrder, herbOrder
for _, order in ipairs(fc.NetworkOrders.GetOpen()) do
    if order.itemID == cloth then clothOrder = order end
    if order.itemID == dye then dyeOrder = order end
    if order.itemID == herb then herbOrder = order end
end
assert(clothOrder and clothOrder.sourceKey == banker.key and clothOrder.requesterKey == tailor.key and clothOrder.quantity == 4)
assert(dyeOrder and dyeOrder.sourceKey == alchemist.key and dyeOrder.requesterKey == tailor.key and dyeOrder.quantity == 2)
assert(herbOrder and herbOrder.sourceKey == banker.key and herbOrder.requesterKey == alchemist.key and herbOrder.quantity == 6)

local sawVendor
for _, entry in ipairs(fc.Queue.GetRequirements(job)) do
    if entry.itemID == cloth or entry.itemID == dye then
        assert(entry.networkSupply and entry.networkSupply.remaining == 0 and not fc.Logistics.IsAuctionShoppingEntry(entry),
            "a routed requirement still waits for physical receipt and stays out of Auction shopping")
    elseif entry.itemID == thread then
        sawVendor = true
        assert(entry.kind == "vendor" and not entry.networkSupply, "the vendor material remains a local acquisition")
    end
end
assert(sawVendor and not fc.Queue.AreJobInputsCarried(job, function() return 0 end))
assert(fc.NetworkOrders.CommitJobSupply(job) and #fc.NetworkOrders.GetOpen() == 3, "retry preserves all exact orders")
local shirt = recipe("shirt", 1006, {reagent(cloth, 2)})
catalog.recipesById.shirt, catalog.byOutput[shirt.outputItemID] = shirt, {shirt.id}
local function extraPreview() return fc.Logistics.Preview({recipeId = shirt.id, quantity = 1}, catalog) end
local extra = assert(fc.Queue.Accept(assert(extraPreview()), extraPreview))
local extraCloth = assert(fc.Queue.GetRequirements(extra)[1])
assert(extraCloth.networkSupply.covered == 1 and extraCloth.networkSupply.remaining == 1
    and fc.Logistics.GetAuctionSearchQuantity(extraCloth) == 1,
    "an existing shipment reserves its cloth and shopping includes only the portion that remains uncovered")

do
    local runeThread = 14341
    local vendorEstimate = Flux.RestockPolicy.GetVendorPriceEstimate
    Flux.RestockPolicy.GetVendorPriceEstimate = function(itemID)
        if itemID ~= runeThread then return vendorEstimate(itemID) end
        return {itemID = runeThread, unit = "item", bundleSize = 1, bundlePrice = 5000,
            unitPrice = 5000, estimate = true, source = "vendor", provenance = "fixture"}
    end
    local bracers = recipe("netherweave-bracers", 21849, {reagent(runeThread, 1)})
    catalog.recipesById[bracers.id], catalog.byOutput[bracers.outputItemID] = bracers, {bracers.id}
    local mailbox = stock(3)
    mailbox[1].location, mailbox[1].expiresAt = "mail", GetServerTime() + 3600
    inventory.byItem[runeThread], inventory.coverage[banker.key].mail = mailbox, "cached"
    inventory.revision = inventory.revision + 1
    local function previewBracers()
        return fc.Logistics.Preview({recipeId = bracers.id, quantity = 2}, catalog)
    end
    local function threadCaption(plan)
        local card = assert(plan.tree.children[1])
        assert(card.itemID == runeThread)
        local presentation = assert(fc.Graph.NetworkPresentation(plan.tree, plan.networkSupply))
        return assert(presentation[card]).caption
    end

    local firstPlan = assert(previewBracers())
    local firstSupply = firstPlan.networkSupply and firstPlan.networkSupply[1]
    assert(firstSupply and firstSupply.covered == 2 and firstSupply.remaining == 0,
        "a normal Flowcraft preview uses the alt mailbox's thread before paying the vendor")
    assert(threadCaption(firstPlan) == fc.L.network.flowSupply,
        "the fully routed thread card shows Alt supply")
    local originalCard, bundledCard, bundledPurchase = firstPlan.tree.children[1], {}, {}
    for key, value in pairs(originalCard) do bundledCard[key] = value end
    for key, value in pairs(originalCard.purchases[1]) do bundledPurchase[key] = value end
    bundledPurchase.purchased = 5
    bundledCard.purchases = {bundledPurchase}
    local bundledPlan = {tree = {children = {bundledCard}}, networkSupply = firstPlan.networkSupply}
    assert(threadCaption(bundledPlan) == fc.L.network.flowSupply,
        "vendor package padding cannot show up as missing thread when alt stock covers the craft")
    local first = assert(fc.Queue.Accept(firstPlan, previewBracers))
    assert(fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "mail") == 2
        and fc.Queue.PurchaseRemaining(first, first.requirements[1], 1) == 0,
        "the accepted plan commits the exact thread pickup with nothing left to buy")

    local second = assert(fc.Queue.Accept(assert(previewBracers()), previewBracers))
    local pending = assert(fc.Queue.GetRequirements(second)[1])
    assert(pending.kind == "vendor" and pending.networkSupply.covered == 1 and pending.networkSupply.remaining == 1
        and fc.Queue.PurchaseRemaining(second, pending.requirement, 1) == 1
        and fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "mail") == 3,
        "a second queue order uses the unreserved thread and only the uncovered unit needs vendor supply")
    assert(threadCaption(second) == fc.L.network.flowSupply .. " + " .. fc.L.sourceFrom:format(fc.L.Vendor, 1),
        "the queued thread card shows Alt supply and the one vendor unit still needed")
    assert(fc.Queue.Cancel(first.id) and fc.Queue.Cancel(second.id))
    inventory.byItem[runeThread], inventory.coverage[banker.key].mail = nil, nil
    inventory.revision = inventory.revision + 1

    local existing = assert(fc.Queue.Accept(assert(previewBracers()), previewBracers))
    local vendor = assert(fc.Queue.GetRequirements(existing)[1])
    assert(vendor.kind == "vendor" and not vendor.networkSupply,
        "without reported alt stock, the current plan calls for a vendor purchase")
    inventory.byItem[runeThread], inventory.coverage[banker.key].mail = mailbox, "cached"
    inventory.revision = inventory.revision + 1
    assert(fc.Logistics.RefreshVendorStock())
    local refreshed = assert(fc.Queue.GetRequirements(existing)[1])
    assert(fc.Queue.GetJob(existing.id) == existing and refreshed.networkSupply.covered == 2
        and refreshed.networkSupply.remaining == 0 and fc.Queue.PurchaseRemaining(existing, refreshed.requirement, 1) == 0
        and fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "mail") == 2,
        "newly reported alt stock supplies an untouched existing vendor line on the original job")
    assert(threadCaption(existing) == fc.L.network.flowSupply,
        "the existing job's thread card shows its newly assigned Alt supply")
    assert(not fc.Logistics.RefreshVendorStock()
        and fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "mail") == 2,
        "rechecking the same job preserves its existing shipment without requesting more")
    assert(fc.Queue.Cancel(existing.id))
    inventory.byItem[runeThread], inventory.coverage[banker.key].mail = nil, nil
    inventory.revision = inventory.revision + 1
    Flux.RestockPolicy.GetVendorPriceEstimate = vendorEstimate
end

do
    local boltID, clothID = 21840, 21877
    local weave = recipe("netherweave-bolt", boltID, {reagent(clothID, 6)})
    local bracers = recipe("netherweave-bracers-bolts", 21849, {reagent(boltID, 3)})
    for _, craft in ipairs({weave, bracers}) do
        catalog.recipesById[craft.id], catalog.byOutput[craft.outputItemID] = craft, {craft.id}
    end
    local mailbox = stock(5)
    mailbox[1].location, mailbox[1].expiresAt = "mail", GetServerTime() + 3600
    inventory.byItem[boltID], inventory.coverage[banker.key].mail = mailbox, "cached"
    inventory.revision = inventory.revision + 1
    local quoteItems = fc.MarketAdapter.QuoteItems
    fc.MarketAdapter.QuoteItems = function(...)
        local quotes, lots = quoteItems(...)
        quotes[boltID], quotes[clothID] = 15000, 1000
        return quotes, lots
    end
    local function previewBracers()
        return fc.Logistics.Preview({recipeId = bracers.id, quantity = 1, intent = "additional"}, catalog)
    end
    local function boltCaption(plan)
        local card = assert(plan.tree.children[1])
        assert(card.itemID == boltID)
        return assert(fc.Graph.NetworkPresentation(plan.tree, plan.networkSupply)[card]).caption
    end

    local full = assert(previewBracers())
    assert(#full.tasks == 1 and full.tasks[1].recipeId == bracers.id,
        "three finished bolts in alt mail cover the bracers without a local bolt craft")
    assert(boltCaption(full) == fc.L.network.flowSupply)
    local first = assert(fc.Queue.Accept(full, previewBracers))
    local requirements = fc.Queue.GetRequirements(first)
    assert(#requirements == 1 and requirements[1].itemID == boltID
        and requirements[1].networkSupply.covered == 3 and requirements[1].networkSupply.remaining == 0
        and fc.NetworkOrders.GetRequestedSourceCount(boltID, banker.key, "mail") == 3,
        "the accepted bracers order requests three finished bolts instead of shopping for raw cloth")

    local mixed = assert(previewBracers())
    assert(#mixed.tasks == 2 and mixed.tasks[1].recipeId == weave.id and mixed.tasks[1].executions == 1,
        "two unreserved finished bolts leave just one bolt to craft")
    assert(boltCaption(mixed) == fc.L.network.flowSupply .. " + " .. fc.L.sourceFrom:format(fc.L.Make, 1))
    local second = assert(fc.Queue.Accept(mixed, previewBracers))
    local fromAlt, clothToBuy = 0, 0
    for _, entry in ipairs(fc.Queue.GetRequirements(second)) do
        if entry.itemID == boltID then fromAlt = entry.networkSupply.covered end
        if entry.itemID == clothID then clothToBuy = fc.Queue.PurchaseRemaining(second, entry.requirement, entry.id) end
    end
    assert(fromAlt == 2 and clothToBuy == 6 and fc.NetworkOrders.GetRequestedSourceCount(boltID, banker.key, "mail") == 5,
        "the next order reserves the two remaining bolts and shops for cloth for one make")
    assert(fc.Queue.Cancel(first.id) and fc.Queue.Cancel(second.id))
    inventory.byItem[boltID], inventory.coverage[banker.key].mail = nil, nil
    inventory.revision = inventory.revision + 1

    local runeThread = 14341
    local vendorEstimate = Flux.RestockPolicy.GetVendorPriceEstimate
    Flux.RestockPolicy.GetVendorPriceEstimate = function(itemID)
        if itemID ~= runeThread then return vendorEstimate(itemID) end
        return {itemID = runeThread, unit = "item", bundleSize = 1, bundlePrice = 5000,
            unitPrice = 5000, estimate = true, source = "vendor", provenance = "fixture"}
    end
    bracers.reagents[#bracers.reagents + 1] = reagent(runeThread, 1)
    catalog.revision = catalog.revision + 1
    inventory.byItem[runeThread] = stock(1)
    local unstarted = assert(fc.Queue.Accept(assert(previewBracers()), previewBracers))
    assert(#unstarted.tasks == 2 and unstarted.tasks[1].recipeId == weave.id
        and fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "bags") == 1,
        "the existing bracers job planned a bolt craft and reserved Rune Thread from an alt")

    inventory.byItem[boltID], inventory.coverage[banker.key].mail = mailbox, "cached"
    inventory.revision = inventory.revision + 1
    assert(fc.Logistics.RefreshIntermediateStock(), "a fresh alt-mail observation can replan the untouched job")
    local replaced = assert(fc.Queue.GetJob(unstarted.id))
    local revised = assert(fc.Queue.GetJob(replaced.replacement))
    assert(revised.replaces == unstarted.id and #revised.tasks == 1
        and revised.tasks[1].recipeId == bracers.id, "the replacement now skips the bolt craft")
    local boltSupply, threadSupply, rawCloth
    for _, entry in ipairs(fc.Queue.GetRequirements(revised)) do
        if entry.itemID == boltID then boltSupply = entry.networkSupply.covered end
        if entry.itemID == runeThread then threadSupply = entry.networkSupply.covered end
        if entry.itemID == clothID then rawCloth = entry end
    end
    assert(boltSupply == 3 and threadSupply == 1 and not rawCloth
        and fc.NetworkOrders.GetRequestedSourceCount(boltID, banker.key, "mail") == 3
        and fc.NetworkOrders.GetRequestedSourceCount(runeThread, banker.key, "bags") == 1,
        "refresh replaces raw shopping with an exact bolt shipment and preserves one Rune Thread reservation")
    assert(not fc.Logistics.RefreshIntermediateStock(), "replaying the observation cannot duplicate supply requests")
    assert(fc.Queue.Cancel(revised.id))
    Flux.RestockPolicy.GetVendorPriceEstimate = vendorEstimate
    inventory.byItem[boltID], inventory.byItem[runeThread], inventory.coverage[banker.key].mail = nil, nil, nil
    inventory.revision = inventory.revision + 1
    fc.MarketAdapter.QuoteItems = quoteItems
end

local wrap = recipe("wrap", 1007, {reagent(thread, 4)})
catalog.recipesById.wrap, catalog.byOutput[wrap.outputItemID] = wrap, {wrap.id}
recipes.byItem[wrap.outputItemID] = {{recipeId = wrap.id, characterKey = tailor.key}}
inventory.byItem[thread] = stock(3)
inventory.revision, recipes.revision = 2, 2
local request = assert(fc.NetworkOrders.RequestCraft(wrap.outputItemID, wrap.id, tailor.key, 1))
local requestJob = assert(fc.Queue.GetJob(request.sourceQueueID))
assert(requestJob.goal.networkOrderID == request.id and requestJob.rootItemID == wrap.outputItemID)
local purchase = assert(fc.Queue.GetRequirements(requestJob)[1])
assert(purchase.kind == "vendor" and purchase.networkSupply.covered == 3 and purchase.networkSupply.remaining == 1
    and purchase.requirement.quantity == 5 and fc.Queue.AcquisitionRemaining(requestJob, purchase.requirement) == 4,
    "an account craft reserves the available alt stock and preserves the vendor bundle for the remaining unit")
assert(fc.NetworkOrders.RequestCraft(wrap.outputItemID, wrap.id, tailor.key, 1).sourceQueueID == requestJob.id)
assert(fc.NetworkOrders.GetRequestedSourceCount(wrap.outputItemID, tailor.key, "bags") == 0,
    "a local craft does not reserve already carried output for shipment")

do
    local lesser, greater = 10938, 10939
    local itemSpell = {[lesser] = 13361, [greater] = 13362}
    C_Item = {GetItemSpell = function(itemID) return "Essence conversion", itemSpell[itemID] end}
    assert(loadfile("FluxCraft/Essences.lua"))("FluxLogistics", fc)
    local produce = recipe("wand", 1008, {reagent(lesser, 4)})
    local reverse = recipe("enchant", 1009, {reagent(greater, 2)})
    for _, craft in ipairs({produce, reverse}) do
        catalog.recipesById[craft.id], catalog.byOutput[craft.outputItemID] = craft, {craft.id}
    end
    inventory.byItem[lesser], inventory.byItem[greater] = stock(1), stock(1)
    inventory.revision = inventory.revision + 1
    local quoteItems = fc.MarketAdapter.QuoteItems
    fc.MarketAdapter.QuoteItems = function()
        return {[lesser] = 195, [greater] = 519}, {}
    end
    local network = fc.Network
    local route = network.Crafters(network.Snapshot(), {itemID = produce.outputItemID, recipes = {
        {recipeId = produce.id, characterKey = tailor.key, yield = 1, completeness = "complete", reagents = produce.reagents},
    }}, 1, nil, time(), tailor.key, {}, true)[1]
    assert(route.status == "retrieve" and route.missing == 0 and route.reagents[1].stockConversion.inputCount == 1,
        "account preview counts the three lesser equivalents with the exact source's item and quantity")
    local function splitPreview() return fc.Logistics.Preview({recipeId = produce.id, quantity = 1}) end
    local split = assert(fc.Queue.Accept(assert(splitPreview()), splitPreview))
    assert(split.tasks[1].kind == "essence-conversion" and split.tasks[1].outputItemID == lesser)
    assert(split.summary.additionalCash == 0 and split.summary.fullValue == 714,
        "alt stock avoids auction spend and retains replacement value for the profit estimate")
    for _, entry in ipairs(fc.Queue.GetRequirements(split)) do
        assert(entry.networkSupply and entry.networkSupply.remaining == 0
            and not fc.Logistics.IsAuctionShoppingEntry(entry), "mail routes cover both forms without creating auction lines")
    end
    assert(fc.NetworkOrders.GetRequestedSourceCount(lesser, banker.key, "bags") == 1
        and fc.NetworkOrders.GetRequestedSourceCount(greater, banker.key, "bags") == 1,
        "the queued shipment reserves physical lesser and greater essences separately")
    inventory.byItem[lesser] = stock(4)
    inventory.revision = inventory.revision + 1
    local function combinePreview() return fc.Logistics.Preview({recipeId = reverse.id, quantity = 1}) end
    local combined = assert(fc.Queue.Accept(assert(combinePreview()), combinePreview))
    local routed, bought = 0, 0
    for _, entry in ipairs(fc.Queue.GetRequirements(combined)) do
        if entry.itemID == lesser then routed = routed + assert(entry.networkSupply).covered end
        if entry.itemID == greater then bought = bought + fc.Logistics.GetAuctionSearchQuantity(entry) end
    end
    assert(combined.tasks[1].kind == "essence-conversion" and routed == 3 and bought == 1
        and fc.NetworkOrders.GetRequestedSourceCount(lesser, banker.key, "bags") == 4,
        "three unreserved lesser essences can replace one greater while the uncovered greater goes to shopping")
    local astral, greaterAstral, altProduct = 10998, 11082, 1010
    itemSpell[greaterAstral] = 13498
    recipes.byItem[altProduct] = {{recipeId = "alt-essence", characterKey = alchemist.key, yield = 1,
        completeness = "complete", reagents = {reagent(astral, 2)}}}
    inventory.byItem[greaterAstral] = stock(1)
    inventory.revision, recipes.revision = inventory.revision + 1, recipes.revision + 1
    local supply = network.ResolveSupply(network.Snapshot(), tailor.key, {{id = 1, itemID = altProduct, quantity = 1}},
        time(), fc.NetworkOrders.GetSupplyReservations())
    local altWork = assert(supply.routes[1])
    local shipment = assert(altWork.dependencies[1])
    assert(altWork.kind == "craft" and shipment.itemID == greaterAstral and shipment.quantity == 1
        and shipment.requesterKey == alchemist.key and #altWork.purchaseRemainder == 0,
        "a subcraft on a different character receives the convertible form from a third character")
    fc.MarketAdapter.QuoteItems = quoteItems
    C_Item = nil
end

do
    local capture = fc.NetworkRecipes.Snapshot
    assert(loadfile("FluxCraft/NetworkRecipes.lua"))("FluxLogistics", fc)
    fc.NetworkRecipes.Snapshot = capture
    local current = 123400
    GetServerTime = function() return current end
    local scheduled = {}
    C_Timer = {After = function(delay, fn) scheduled[#scheduled + 1] = {delay, fn} end}
    local output, spell = 12000, 17101
    local first = {recipeId = spell, characterKey = banker.key, yield = 2, completeness = "complete",
        professionId = 171, cooldownLimited = true, cooldownSampled = true,
        cooldownCharges = 2, maxCooldownCharges = 3, cooldownObservedAt = current, cooldownReadyAt = current + 10}
    local second = {recipeId = spell, characterKey = alchemist.key, yield = 2, completeness = "complete",
        professionId = 171, cooldownLimited = true, cooldownSampled = true,
        cooldownCharges = 1, maxCooldownCharges = 1, cooldownObservedAt = current}
    recipes.byItem[output] = {first, second}
    local orders = fc.NetworkOrders
    local function group()
        local rows = {}
        for _, order in ipairs(orders.List()) do if order.itemID == output then rows[#rows + 1] = order end end
        return rows
    end
    local request = assert(orders.RequestCooldownCraft(output, spell, banker.key, 9, 171))
    local rows = group()
    assert(#rows == 3 and rows[1].sourceKey == banker.key and rows[1].quantity == 4
        and rows[2].sourceKey == alchemist.key and rows[2].quantity == 2
        and rows[3].waitingForCooldown and rows[3].quantity == 3 and rows[3].cooldownReadyAt == current + 10
        and not rows[3].nextActorKey and scheduled[1][1] == 10,
        "budget outputs separately from recipe executions and retain unavailable units durably")
    assert(orders.RequestCooldownCraft(output, spell, banker.key, 9, 171).cooldownGroup == request.cooldownGroup
        and #group() == 3, "a repeated submission cannot book the same batch twice")
    fc.state.db.networkOrders.worlds[orders.GetScope(tailor)].orders[rows[1].id].status = "ready"
    local spent = fc.state.db.networkOrders.worlds[orders.GetScope(tailor)].orders[rows[1].id]
    spent.observedOutputQuantity, spent.readyAt = spent.quantity, current + 1
    current = current + 10
    scheduled[1][2]()
    rows = group()
    assert(#rows == 4 and rows[3].waitingForCooldown and rows[3].quantity == 1
        and rows[4].sourceKey == banker.key and rows[4].quantity == 2,
        "the recorded recharge projects one additional execution while old output still debits the sample")
    orders.ReconcileCooldowns()
    assert(#group() == 4, "repeated reconciliation cannot allocate the recharge again")
    current = current + 20
    second.cooldownCharges, second.cooldownObservedAt = 2, current
    second.maxCooldownCharges = 2
    orders.ReconcileCooldowns()
    rows = group()
    assert(#rows == 4 and rows[3].quantity == 1 and rows[3].sourceKey == alchemist.key
        and not rows[3].waitingForCooldown and rows[3].nextActorKey == alchemist.key,
        "a later alt observation keeps the exact residual quantity and releases a normal craft handoff")

    local phasedOutput = 12002
    local oldID, newID = "legacy:fp:171:12002:2:2:1004x1", "legacy:spell:17102"
    local phasedRecipe = {recipeId = oldID, characterKey = banker.key, yield = 2, completeness = "complete",
        professionId = 171, cooldownLimited = true, cooldownSampled = true, cooldownCharges = 1,
        maxCooldownCharges = 1, cooldownObservedAt = current, cooldownReadyAt = current + 30}
    recipes.byItem[phasedOutput] = {phasedRecipe}
    local reserved = assert(orders.RequestCooldownCraft(phasedOutput, oldID, banker.key, 2, 171))
    assert(reserved.recipeId == oldID and not reserved.waitingForCooldown)
    phasedRecipe.recipeId, phasedRecipe.recipeAliases = newID, {[oldID] = true}
    local aliasRetry = assert(orders.RequestCooldownCraft(phasedOutput, newID, banker.key, 2, 171))
    assert(aliasRetry.id == reserved.id and aliasRetry.recipeId == oldID,
        "a repeat through the linked recipe reuses the same cooldown request and group")
    local afterLink = assert(orders.RequestCooldownCraft(phasedOutput, newID, banker.key, 1, 171))
    assert(afterLink.recipeId == newID and afterLink.waitingForCooldown and orders.Get(reserved.id).recipeId == oldID,
        "the linked recipe cannot book a cooldown charge already reserved under the old ID")
    current = current + 30
    phasedRecipe.cooldownObservedAt, phasedRecipe.cooldownCharges = current, 1
    orders.ReconcileCooldowns()
    assert(orders.Get(afterLink.id).waitingForCooldown and not orders.Get(reserved.id).waitingForCooldown,
        "reconciliation still applies the existing request to the exact crafter's linked cooldown")

    local localRecipe = recipe("cooldown-wrap", 12001, {reagent(thread, 1)})
    localRecipe.constraints = {maxExecutions = 1, cooldownLimited = true, cooldownCharges = 1, maxCooldownCharges = 1}
    catalog.recipesById[localRecipe.id], catalog.byOutput[12001] = localRecipe, {localRecipe.id}
    recipes.byItem[12001] = {{recipeId = localRecipe.id, characterKey = tailor.key, yield = 1,
        completeness = "complete", professionId = 197, cooldownLimited = true, cooldownCharges = 1,
        maxCooldownCharges = 1, cooldownObservedAt = current}}
    local localOrder = assert(orders.RequestCooldownCraft(12001, localRecipe.id, tailor.key, 3, 197))
    orders.ReconcileSupply()
    local sourceQueue = assert(orders.Get(localOrder.id).sourceQueueID)
    local queued = assert(fc.Queue.GetJob(sourceQueue))
    assert(queued.goal.networkOrderID == localOrder.id and queued.summary.requested == 1
        and queued.tasks[#queued.tasks].executions == 1,
        "the local queue accepts only the available number of cooldown executions")
end
do
    assert(loadfile("FluxCraft/NetworkCrafting.lua"))("FluxLogistics", fc)
    assert(loadfile("FluxCraft/Graph.lua"))("FluxLogistics", fc)
    assert(loadfile("FluxCraft/NetworkCraftTooltip.lua"))("FluxLogistics", fc)
    local crafting, queue, orders = fc.NetworkCrafting, fc.Queue, fc.NetworkOrders
    local active, charDB, charKey = tailor, fc.state.char, fc.state.characterKey
    assert(queue.Initialize(charDB))
    fc.NetworkInventory.GetCurrentActor = function() return active end
    do
        local tied = recipe("tied-priority", 12004, {})
        local veteran = {recipeId = tied.id, professionId = 197, completeness = "complete",
            characterKey = banker.key, yield = 1, skillRank = 200, reagents = {}}
        local specialist = {recipeId = tied.id, professionId = 197, completeness = "complete",
            characterKey = alchemist.key, yield = 2, skillRank = 100, reagents = {}}
        recipes.byItem[tied.outputItemID] = {veteran, specialist}
        local requestCraft = orders.RequestCraft
        orders.RequestCraft = function(_, _, source, quantity) return {sourceKey = source, quantity = quantity} end
        assert(not crafting.QueueOnPreferredCrafter(tied, 3), "an equal local default stays local")
        assert(crafting.SetPriority(banker.key, 197, tied.id, 4))
        assert(crafting.SetPriority(alchemist.key, 197, tied.id, 4))
        local selected = assert(crafting.QueueOnPreferredCrafter(tied, 3))
        assert(selected.sourceKey == alchemist.key and selected.quantity == 3,
            "equal winning manual priorities account for the better remote guarantee")
        specialist.cooldownUntil = GetServerTime() + 100
        assert(crafting.QueueOnPreferredCrafter(tied, 3).sourceKey == banker.key,
            "a cooled-down remote route stays behind a ready route on a tie")
        specialist.cooldownUntil, specialist.stale = nil, true
        assert(crafting.SetPriority(alchemist.key, 197, tied.id, 5))
        assert(crafting.QueueOnPreferredCrafter(tied, 3).sourceKey == banker.key,
            "an unverified specialty yield cannot override a verified recipe at a lower priority")
        veteran.nativePreview = true
        assert(not crafting.QueueOnPreferredCrafter(tied, 3),
            "when the only remote records are unverified, the automatic request stays local")
        orders.RequestCraft = requestCraft
        recipes.byItem[tied.outputItemID] = nil
    end
    local priorityRecipe = recipe("priority-craft", 12003, {reagent(thread, 1)})
    recipes.byItem[12003] = {{recipeId = priorityRecipe.id, professionId = 197, completeness = "complete",
        characterKey = alchemist.key, yield = 1}}
    assert(crafting.SetPriority(alchemist.key, 197, nil, 4))
    assert(crafting.SetPriority(banker.key, 197, nil, 9))
    assert(crafting.SetPriority(tailor.key, 197, priorityRecipe.id, 5))
    assert(not crafting.QueueOnPreferredCrafter(priorityRecipe, 2),
        "a recipe override outranks lower profession priority, and unlearned recipes are skipped")
    assert(crafting.SetPriority(tailor.key, 197, priorityRecipe.id, nil))
    local order = assert(crafting.QueueOnPreferredCrafter(priorityRecipe, 2))
    assert(order.sourceKey == alchemist.key and order.requesterKey == tailor.key and order.quantity == 2)

    local function matchingRows(itemID)
        local matches = {}
        for _, row in ipairs(queue.GetAccountCraftQueue()) do
            if row.itemID == itemID then matches[#matches + 1] = row end
        end
        return matches
    end

    local pending = matchingRows(12003)
    assert(#pending == 1 and pending[1].owner == alchemist.name and pending[1].quantity == 2,
        "an account request appears on the requester before the crafter logs in")
    local second = assert(crafting.QueueOnPreferredCrafter(priorityRecipe, 3))
    local secondRow = matchingRows(12003)[2]
    assert(secondRow.orderID == second.id and not secondRow.jobID and queue.CancelAccountCraft(secondRow))
    assert(#matchingRows(12003) == 1 and orders.Get(second.id).status == "cancelled",
        "a request can be cancelled before it ever creates a craft job")
    local cancelWhileOnCrafter = assert(crafting.QueueOnPreferredCrafter(priorityRecipe, 4))

    local exactRecipe = recipe("exact-casts", 12009, {})
    local observedExact = {recipeId = exactRecipe.id, professionId = 197, completeness = "complete",
        characterKey = alchemist.key, yield = 3, yieldMax = 5, reagents = {}}
    recipes.byItem[exactRecipe.outputItemID] = {observedExact}
    recipes.revision = recipes.revision + 1
    local terms = {requestedCasts = 2, bonusPolicy = "adaptive"}
    local exactRequest = assert(crafting.QueueOnPreferredCrafter(exactRecipe, 2, terms))
    assert(exactRequest.sourceKey == alchemist.key and exactRequest.quantity == 6 and exactRequest.requestedCasts == 2
        and exactRequest.bonusPolicy == "adaptive")
    local pendingExact = assert(matchingRows(exactRecipe.outputItemID)[1])
    assert(pendingExact.orderID == exactRequest.id and not pendingExact.jobID
        and pendingExact.requestedCasts == 2 and pendingExact.bonusPolicy == "adaptive",
        "The pending Account queue carries exact cast settings from the saved request")
    local forecast = assert(pendingExact.rootOutputForecast)
    assert(forecast.yield == 3 and forecast.yieldMax == 5,
        "The pending forecast uses the requested crafter's range")
    local requestTree = assert(pendingExact.tree)
    assert(requestTree.itemID == exactRecipe.outputItemID and requestTree.required == 6 and #requestTree.children == 0,
        "A pending exact cast order carries its saved FlowCraft graph")
    observedExact.yieldMax = 9
    assert(matchingRows(exactRecipe.outputItemID)[1].rootOutputForecast.yieldMax == 5,
        "A later alt scan does not replace the request's forecast")
    observedExact.yieldMax = 5
    local savedExact = fc.state.db.networkOrders.worlds[orders.GetScope(tailor)].orders[exactRequest.id]
    savedExact.rootOutputForecast.outputItemID = exactRecipe.outputItemID + 1
    assert(not matchingRows(exactRecipe.outputItemID)[1].rootOutputForecast,
        "A mismatched output item cannot supply a pending forecast")
    savedExact.rootOutputForecast.outputItemID = exactRecipe.outputItemID
    savedExact.quantity = 5
    assert(not matchingRows(exactRecipe.outputItemID)[1].rootOutputForecast,
        "A range whose minimum disagrees with the saved cast order cannot supply a forecast")
    savedExact.quantity = 6
    savedExact.interface = exactRequest.interface - 1
    assert(not matchingRows(exactRecipe.outputItemID)[1].rootOutputForecast and not matchingRows(exactRecipe.outputItemID)[1].tree,
        "A forecast recorded on another client interface is not published")
    savedExact.interface = exactRequest.interface
    assert(crafting.QueueOnPreferredCrafter(exactRecipe, 2, terms).id == exactRequest.id,
        "Repeated exact-cast requests deduplicate")
    local aboutToLink = assert(orders.RequestCraft(exactRecipe.outputItemID, exactRecipe.id, alchemist.key, 5))
    local displayedBeforeLink = assert(matchingRows(exactRecipe.outputItemID)[2])
    assert(displayedBeforeLink.orderID == aboutToLink.id and not displayedBeforeLink.jobID
        and not displayedBeforeLink.rootOutputForecast,
        "A pending item order does not acquire a request-time cast forecast")
    assert(orders.CastsToItems({yield = 3, completeness = "complete", stale = true}, 2) == nil)
    assert(orders.CastsToItems({yield = 3, completeness = "complete", nativePreview = {}}, 2) == nil)
    assert(orders.CastsToItems({yield = 3, completeness = "complete",
        outputProfile = {skillOutput = {skillLineID = 2908}}}, 2) == nil)
    assert(orders.CastsToItems(observedExact, 10000) == nil)

    local finalItem, intermediate, raw = 12011, 12012, 12013
    recipes.byItem[finalItem] = {{recipeId = "chain-final", professionId = 171, completeness = "complete",
        characterKey = alchemist.key, yield = 2, yieldMax = 5, reagents = {reagent(intermediate, 1)}}}
    recipes.byItem[intermediate] = {{recipeId = "chain-intermediate", professionId = 171, completeness = "complete",
        characterKey = alchemist.key, yield = 2, yieldMax = 5, reagents = {reagent(raw, 1)}}}
    inventory.byItem[raw] = {{characterKey = alchemist.key, location = "bags", status = "cached",
        available = true, transferable = true, quantity = 3}}
    recipes.revision, inventory.revision = recipes.revision + 1, inventory.revision + 1
    local chain = assert(orders.RequestCraft(finalItem, "chain-final", alchemist.key, 10, {requestedCasts = 5}))
    local chainRow = matchingRows(finalItem)[1]
    local child = assert(chainRow.tree and chainRow.tree.children[1])
    assert(child.itemID == intermediate and child.source == "Make" and child.required == 5
        and child.craftOutputs[1].casts == 3 and child.craftOutputs[1].minimum == 2 and child.craftOutputs[1].maximum == 5
        and child.children[1].itemID == raw and child.children[1].required == 3,
        "A pending order saves the planned intermediate range, the parent's demand, and the crafter's covered raw inputs")
    assert(orders.RequestCraft(finalItem, "chain-final", alchemist.key, 10, {requestedCasts = 5}).id == chain.id
        and matchingRows(finalItem)[1].tree == chainRow.tree,
        "An exact retry retains the captured FlowCraft graph after reserving the supplies")
    assert(orders.Cancel(chain.id))

    local otherDB = {}
    active, fc.state.char, fc.state.characterKey = alchemist, otherDB, "alchemist-guid"
    tailor.currentlyActive, alchemist.currentlyActive = false, true
    assert(queue.Initialize(otherDB))
    local onCrafter = assert(matchingRows(12003)[2])
    assert(onCrafter.current and onCrafter.orderID == cancelWhileOnCrafter.id and not onCrafter.jobID
        and queue.CancelAccountCraft(onCrafter) and #matchingRows(12003) == 1
        and orders.Get(cancelWhileOnCrafter.id).status == "cancelled",
        "the assigned crafter can cancel a pending request before it creates a local job")
    priorityRecipe.characterKey = fc.state.characterKey
    catalog.recipesById[priorityRecipe.id], catalog.byOutput[12003] = priorityRecipe, {priorityRecipe.id}
    exactRecipe.characterKey, exactRecipe.yield, exactRecipe.yieldMax = fc.state.characterKey, 4, 6
    catalog.recipesById[exactRecipe.id], catalog.byOutput[exactRecipe.outputItemID] = exactRecipe, {exactRecipe.id}
    orders.ReconcileSupply()
    local owned = assert(queue.GetJob(orders.Get(order.id).sourceQueueID))
    assert(owned.characterKey == fc.state.characterKey and owned.id == job.id and #matchingRows(12003) == 0,
        "matching local IDs across characters stay independent and the local order appears only once")
    local exactPending = orders.Get(exactRequest.id)
    local exactJob = assert(queue.GetJob(exactPending.sourceQueueID))
    assert(exactPending.quantity == 8 and exactJob.summary.output == 8 and exactJob.tasks[1].executions == 2
        and exactJob.goal.requestedCasts == 2 and exactJob.goal.bonusPolicy == "adaptive",
        "Refresh promised units against the source character's live yield while keeping exact casts")
    local justLinked = assert(queue.GetJob(orders.Get(aboutToLink.id).sourceQueueID))
    local linkedTask = justLinked.tasks[1]
    assert(queue.Begin(justLinked, linkedTask, {beforeOutput = 0, batch = 1}))
    assert(not queue.GetYieldReplacementRequest(justLinked),
        "An in-flight Account order cannot revise its accepted yield")
    assert(queue.CancelAccountCraft(displayedBeforeLink) and queue.IsClearing(justLinked)
        and linkedTask.status == "in_flight" and orders.Get(aboutToLink.id).status == "cancelled",
        "a pending row can cancel its just-linked job while preserving the issued craft")
    queue.CraftEvent(justLinked, linkedTask, 1, linkedTask.yield)
    assert(queue.Reconcile(justLinked, linkedTask, linkedTask.yield) and justLinked.status == "cancelled"
        and linkedTask.completedExecutions == 1, "the native receipt settles before any remaining work is dropped")
    local remoteRecipe = matchingRows(job.rootItemID)
    assert(#remoteRecipe == 1 and remoteRecipe[1].owner == tailor.name and remoteRecipe[1].recipeId == job.rootRecipeId
        and remoteRecipe[1].tree.itemID == job.rootItemID and #remoteRecipe[1].tree.children > 0
        and not remoteRecipe[1].tree.crafts,
        "existing crafting queues publish compact recipe cards for other characters to view")
    assert(loadfile("FluxCraft/Procurement.lua"))("FluxLogistics", fc)
    fc.Procurement.Publish()

    do
        savedExact.dependencyIDs = {aboutToLink.id}
        assert(not queue.GetYieldReplacementRequest(exactJob),
            "An Account order with outside material commitments cannot replace its carried plan")
        savedExact.dependencyIDs = nil
        local original = exactJob
        local request = assert(queue.GetYieldReplacementRequest(original))
        assert(request.networkOrderID == exactRequest.id and request.requestedCasts == 2)
        exactRecipe.yield, exactRecipe.yieldMax = 2, 5
        local function previewYield(job, reviewed)
            return fc.Logistics.Preview({recipeId = exactRecipe.id, requestedCasts = reviewed.requestedCasts,
                quantity = reviewed.quantity, bonusPolicy = reviewed.bonusPolicy, outputDisposition = reviewed.outputDisposition,
                intent = "additional", destination = reviewed.destination, replaces = job,
                bagsOnly = true, autoBuyVendor = false}, catalog)
        end
        local function previewCasts() return previewYield(original, request) end
        local plan = assert(previewCasts())
        local recheck = {request = request, rootYield = 2}
        exactJob = assert(queue.AcceptYieldReplacement(plan, previewCasts, original, recheck))
        local revised = assert(orders.Get(exactRequest.id))
        assert(original.status == "replaced" and revised.sourceQueueID == exactJob.id and revised.quantity == 4
            and exactJob.goal.networkOrderID == exactRequest.id and exactJob.tasks[1].executions == 2,
            "Reviewing an accepted exact-cast request relinks the same order and refreshes the guaranteed delivery amount")
        assert(not queue.AcceptYieldReplacement(plan, previewCasts, original, recheck),
            "The same reviewed Account job cannot be submitted twice")

        local itemOrder = assert(orders.RequestCraft(exactRecipe.outputItemID, exactRecipe.id, alchemist.key, 5))
        local itemJob = assert(queue.GetJob(itemOrder.sourceQueueID))
        local itemRequest = assert(queue.GetYieldReplacementRequest(itemJob))
        assert(itemRequest.quantity == 5 and not itemRequest.requestedCasts and itemJob.tasks[1].executions == 3)
        exactRecipe.yield, exactRecipe.yieldMax = 4, 6
        local function previewItems() return previewYield(itemJob, itemRequest) end
        local itemReplacement = assert(queue.AcceptYieldReplacement(assert(previewItems()), previewItems, itemJob,
            {request = itemRequest, rootYield = 4}))
        local updatedItemOrder = assert(orders.Get(itemOrder.id))
        assert(itemReplacement.tasks[1].executions == 2 and updatedItemOrder.quantity == 5
            and updatedItemOrder.sourceQueueID == itemReplacement.id,
            "An item-count request keeps its original quantity and adjusts the number of casts")
        assert(orders.Cancel(itemOrder.id))
        exactRecipe.yield, exactRecipe.yieldMax = 2, 5
    end

    active, fc.state.char, fc.state.characterKey = tailor, charDB, charKey
    tailor.currentlyActive, alchemist.currentlyActive = true, false
    assert(queue.Initialize(charDB))
    local publishedExact = assert(matchingRows(exactRecipe.outputItemID)[1])
    assert(publishedExact.jobID == exactJob.id and publishedExact.requestedCasts == 2
        and publishedExact.remainingRootCasts == 2 and publishedExact.bonusPolicy == "adaptive"
        and publishedExact.requestedQuantity == 4 and publishedExact.rootOutputForecast.yield == 2
        and publishedExact.rootOutputForecast.yieldMax == 5,
        "The published Account job retains the exact cast request and current outstanding casts")
    local repeated = assert(crafting.QueueOnPreferredCrafter(exactRecipe, 8, terms))
    assert(repeated.id == exactRequest.id and repeated.quantity == 4,
        "Cached remote units cannot duplicate an already-queued exact cast request")
    local distinct = assert(orders.RequestCraft(exactRecipe.outputItemID, exactRecipe.id, alchemist.key, 4))
    assert(distinct.id ~= exactRequest.id and distinct.quantity == 4 and distinct.requestedCasts == nil and distinct.bonusPolicy == nil)
    assert(orders.Cancel(distinct.id) and orders.Cancel(exactRequest.id))
    local assigned = matchingRows(12003)
    assert(#assigned == 1 and assigned[1].owner == alchemist.name and queue.GetJob(owned.id) == job,
        "an observed remote job replaces its pending request row without entering the local execution queue")
    local selected = queue.NextTask(197)
    assert(not selected or selected.characterKey == charKey)
    local otherFaction = actor("Other", true)
    otherFaction.faction = "Horde"
    active = otherFaction
    assert(#matchingRows(12003) == 0 and not queue.CancelAccountCraft(assigned[1]),
        "a different realm or faction cannot clear the published job")
    active = tailor
    local previousPlan = assigned[1].planRevision
    assigned[1].planRevision = "stale-preview"
    assert(not queue.CancelAccountCraft(assigned[1]) and orders.Get(order.id).status == "requested",
        "a stale account row cannot cancel a different published plan")
    assigned[1].planRevision = previousPlan
    assert(#fc.Procurement.GetEntries() > 0 and queue.CancelAccountCraft(assigned[1]))
    assert(#matchingRows(12003) == 0 and orders.Get(order.id).status == "cancelled" and #fc.Procurement.GetEntries() == 0,
        "cancelling the alt craft hides it and removes its outstanding shopping work")
    assert(queue.GetJob(owned.id) == job and job.status == "queued" and not queue.CancelAccountCraft(assigned[1]),
        "a repeated cancellation cannot touch a local job with the same ID")

    active, fc.state.char, fc.state.characterKey = alchemist, otherDB, "alchemist-guid"
    tailor.currentlyActive, alchemist.currentlyActive = false, true
    assert(queue.Initialize(otherDB))
    assert(owned.status == "cancelled", "the cancellation is applied before the owner can resume crafting")
    assert(queue.CancelAccountCraft(assert(matchingRows(job.rootItemID)[1])))
    assert(#matchingRows(job.rootItemID) == 0 and orders.Get(clothOrder.id).status == "cancelled"
        and orders.Get(dyeOrder.id).status == "cancelled" and orders.Get(herbOrder.id).status == "cancelled",
        "clearing a plain alt queue job also stops its linked material requests")

    active, fc.state.char, fc.state.characterKey = tailor, charDB, charKey
    tailor.currentlyActive, alchemist.currentlyActive = true, false
    assert(queue.Initialize(charDB))
    assert(job.status == "cancelled" and extra.status == "queued",
        "only the selected job is cleared when that character logs in")
end

local function accountStockCraftSendsMaterialsFirst(client, interface, mode)
    local requester, crafter = actor("Requester", true), actor("Crafter")
    local smaller, larger = actor("ZSmallAlt"), actor("ALargeAlt")
    local characters = {requester, crafter, smaller, larger}
    local directory, databases = {}, {}
    for _, character in ipairs(characters) do
        character.client, character.interface = client, interface
        directory[character.key], databases[character.key] = character, {}
    end
    local subcraft = mode == "nested"
    local useBank = mode == "bank"
    local autoMail = mode == "auto-mail"
    local useMail = mode == "mail" or autoMail
    local crafterStorage = mode == "own-bank" and "bank" or mode == "warband" and "warband"
    local overflow = mode == "overflow"
    local splitPack = mode == "split-pack"
    local packed = mode == "packed" or overflow or splitPack
    local storage = useBank and "bank" or useMail and "mail"
    local needed = subcraft and 10 or 6
    local ingredient, intermediate, output, profession = 13465, 13512, subcraft and 233964 or 13512, 171
    local active, generation = requester, 1
    local carried = {[requester.key] = (subcraft or splitPack) and 6 or packed and 5 or 3,
        [crafter.key] = subcraft and 4 or 1,
        [smaller.key] = 7, [larger.key] = 3}
    local bags = {[requester.key] = {carried[requester.key]}, [crafter.key] = {carried[crafter.key]},
        [smaller.key] = {2, 5}, [larger.key] = {carried[larger.key]}}
    if packed then bags[requester.key] = overflow and {2, 2, 1} or {3, splitPack and 3 or 2} end
    local bank = {[requester.key] = useBank and 2 or nil, [crafter.key] = crafterStorage == "bank" and 2 or nil,
        [larger.key] = 10}
    local sharedStock, storageOpen = crafterStorage == "warband" and 2 or 0, false
    local mailStock = useMail and 2 or 0
    local namespace = {state = {build = interface, clientBuild = "test", db = {}, ready = true}}
    namespace.On, namespace.Emit = function() end, function() end
    local known, byOutput, observed = {}, {}, {}
    local function addRecipe(id, itemID, input, quantity)
        local reagents = {reagent(input, quantity)}
        known[id] = {id = id, recipeID = id, professionId = profession,
            outputKind = "item", outputItemID = itemID, yield = 1, learned = true, completeness = "complete",
            characterKey = crafter.key, reagents = reagents}
        byOutput[itemID] = {id}
        observed[itemID] = {{recipeId = id, characterKey = crafter.key, professionId = profession,
            completeness = "complete", yield = 1, reagents = reagents}}
        return id
    end
    local subcraftID = subcraft and addRecipe("supreme-power", intermediate, ingredient, needed)
    local recipeID = addRecipe("account-flask", output, subcraft and intermediate or ingredient, subcraft and 1 or needed)
    if subcraft then
        known[subcraftID].yieldMax, observed[intermediate][1].yieldMax = 2, 2
    end
    namespace.Catalog = {
        Get = function(id)
            if active == crafter then return known[id] end
        end,
        Snapshot = function()
            return {recipesById = active == crafter and known or {},
                byOutput = active == crafter and byOutput or {}, revision = generation}
        end,
    }
    namespace.NetworkInventory = {
        GetActor = function(key) return directory[key] end,
        GetCurrentActor = function() return active end,
        HasWarband = function() return crafterStorage == "warband" end,
        GetLocalPickupCount = function(key, location, itemID)
            if active.key ~= key or itemID ~= ingredient then return end
            if location == "bags" then return carried[key] end
            if storageOpen then
                if location == "bank" then return bank[key] or 0 end
                if location == "warband" then return sharedStock end
            end
        end,
        GetRequestSupplyLocation = function(order, remaining)
            if carried[active.key] >= remaining then return "bags" end
            return order.sourceLocation
        end,
        GetRequestCarriedCount = function() return carried[active.key] end,
        ValidateLocalMailAttachment = function(selected)
            return active == requester and mailStock > 0 and selected.index == 1 and selected.slot == 2
                and selected.count == mailStock
        end,
        FindLocalMailAttachment = function(key, itemID, needed)
            if active == requester and key == requester.key and itemID == ingredient and needed == mailStock
                and mailStock > 0 then return {index = 1, slot = 2, count = mailStock} end
        end,
        Snapshot = function()
            local rows, coverage = {}, {}
            for _, character in ipairs(characters) do
                local status = character == active and "live" or "cached"
                coverage[character.key] = {bags = status}
                if carried[character.key] > 0 then
                    rows[#rows + 1] = {characterKey = character.key, location = "bags", status = status,
                        available = true, transferable = true, quantity = carried[character.key]}
                end
                if bank[character.key] and bank[character.key] > 0 then
                    coverage[character.key].bank = "cached"
                    rows[#rows + 1] = {characterKey = character.key, location = "bank", status = "cached",
                        available = true, transferable = true, quantity = bank[character.key]}
                end
            end
            if mailStock > 0 then
                coverage[requester.key].mail = "cached"
                rows[#rows + 1] = {characterKey = requester.key, location = "mail", status = "cached",
                    available = true, transferable = true, quantity = mailStock, expiresAt = GetServerTime() + 3600}
            end
            if sharedStock > 0 then
                rows[#rows + 1] = {location = "warband", status = "cached", available = true, quantity = sharedStock}
            end
            return {characters = characters, activeCharacter = active, byItem = {[ingredient] = rows},
                coverage = coverage, ready = true, revision = generation, provider = "fixture",
                warbandSupported = crafterStorage == "warband"}
        end,
    }
    namespace.InventoryAdapter = {
        Snapshot = function() return {[ingredient] = carried[active.key]} end,
        Count = function(id) return id == ingredient and carried[active.key] or 0 end,
        GetRevision = function() return "bags:" .. generation end,
        GetStatus = function() return {source = "fixture", reliable = true} end,
    }
    namespace.NetworkRecipes = {Snapshot = function()
        return {revision = 1, byItem = observed}
    end}
    for _, module in ipairs({"Locale", "CraftOutput", "Planner", "Pricing", "Queue", "Network", "NetworkOrders",
        "NetworkFollowup", "Logistics", "NetworkCrafting"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", namespace)
    end
    local orders, queue = namespace.NetworkOrders, namespace.Queue
    local followup, crafting = namespace.NetworkFollowup, namespace.NetworkCrafting
    local function login(character)
        active.currentlyActive = false
        character.currentlyActive = true
        active, generation = character, generation + 1
        namespace.state.characterKey, namespace.state.char = character.key, databases[character.key]
        assert(queue.Initialize(databases[character.key]))
    end
    login(requester)
    assert(crafting.SetRecipeVisible(profession, recipeID, true))
    local network = namespace.Network.Snapshot()
    local route = assert(crafting.Preview(network, assert(network.byItem[output]), 1, crafter.key))
    assert(crafting.HasVariableYield(route) == (subcraft == true),
        "Only the actual variable-output intermediate enables settings on this fixed-output root")
    local craftOrder = assert(crafting.RequestOutput(output, route, 1))
    assert(craftOrder.sourceKey == crafter.key and not craftOrder.sourceQueueID)
    local supply = {}
    for _, order in ipairs(orders.GetOpen()) do
        if order.kind == "item" and order.itemID == ingredient and order.requesterKey == crafter.key then
            local key = order.sourceKey .. ":" .. order.sourceLocation
            assert(not supply[key])
            supply[key] = order
        end
    end
    local carriedSupply = assert(supply[requester.key .. ":bags"],
        "Account Stock commits the requester's missing reagent supply before crafter login")
    assert(carriedSupply.quantity == (splitPack and 5 or carried[requester.key]))
    local nextSupply, localPickup
    if not subcraft and not packed then
        local key = crafterStorage and crafter.key .. ":" .. crafterStorage
            or storage and requester.key .. ":" .. storage or smaller.key .. ":bags"
        nextSupply = assert(supply[key],
            "The remaining quantity comes from current-character storage or the alt with the lowest total stock")
        assert(nextSupply.quantity == 2)
        if crafterStorage then
            localPickup = nextSupply
            assert(localPickup.localRetrieval and localPickup.sourceKey == crafter.key,
                "crafter storage creates a self-pickup dependency for the exact local shortage")
        end
    end
    assert(crafting.RequestOutput(output, route, 1).id == craftOrder.id
        and #orders.GetOpen() == ((subcraft or packed) and 2 or 3),
        "retrying the same craft request cannot duplicate its material orders")

    local previousFlux, previousMail, previousSend, previousCap = Flux, MailFrame, SendMailFrame, ATTACHMENTS_MAX_SEND
    if overflow then ATTACHMENTS_MAX_SEND = 2 end
    local opened, draft, report = false
    local posted, prepared, splitTail = {}, 0
    MailFrame = {IsShown = function() return opened end}
    SendMailFrame = MailFrame
    local function liveStack(slot)
        return {itemID = ingredient, variantKey = "item:13465", guid = active.key .. ":bags:" .. slot, bag = 0, slot = slot,
            count = bags[active.key][slot], locked = false, protected = false, transfer = "mailable"}
    end
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = packed or nil,
        Snapshot = function()
            local items = {}
            for slot in pairs(bags[active.key]) do items[#items + 1] = liveStack(slot) end
            return {reliable = true, source = "fixture", sourceGeneration = 1, generation = generation,
                items = items}
        end,
        SplitNetworkMaterial = splitPack and function(item, quantity, authorize)
            assert(active == requester and not splitTail and item.count == 3 and quantity == 2 and authorize(item),
                "a five-unit request from two three-stacks splits only the two-unit tail")
            splitTail = quantity
            bags[active.key][item.slot] = item.count - quantity
            carried[active.key], generation = carried[active.key] - quantity, generation + 1
            return true, nil, {bag = 0, slot = 3, itemID = ingredient, quantity = quantity,
                variantKey = item.variantKey, sourceBag = 0, sourceSlot = item.slot, sourceIdentity = item.guid,
                sourceCount = item.count}
        end or nil,
        PrepareShipment = function(shipment, items, confirm, authorize)
            assert(shipment.recipient == crafter.key and active ~= crafter)
            assert(#items == (packed and prepared == 0 and 2 or 1))
            local attached = {}
            for _, item in ipairs(items) do
                local live = liveStack(item.slot)
                assert(live.count == item.quantity and live.guid == item.identity
                    and authorize(live, item, attached),
                    "each physical stack is revalidated against remaining reservations as the envelope fills")
                carried[active.key] = carried[active.key] - item.quantity
                bags[active.key][item.slot], attached[live.guid] = nil, true
            end
            prepared = prepared + 1
            draft, report, generation = shipment, confirm, generation + 1
            return true
        end,
        SendPreparedShipment = function(shipment)
            assert(shipment.reference == draft.reference and not posted[shipment.reference])
            posted[shipment.reference] = shipment
            return report(shipment.id, {kind = "sent", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity,
                attachmentCount = shipment.attachments and #shipment.attachments or 1,
                exactDraft = true, recipient = crafter.key})
        end,
        ObserveMaterialShipment = function(shipment)
            return {kind = "inbox", confirmed = true, reference = shipment.reference, itemID = shipment.itemID,
                quantity = shipment.quantity, attachmentCount = shipment.attachments and #shipment.attachments or 1,
                exactEnvelope = true, sender = shipment.sender,
                daysRemaining = 30, variant = shipment.variant}
        end,
        CollectShipment = function(shipment, sender, attachment, capture, confirm)
            local before = assert(capture(shipment.id, attachment.id))
            carried[active.key], generation = carried[active.key] + shipment.quantity, generation + 1
            bags[active.key][1] = carried[active.key]
            return confirm(shipment.id, {kind = "collected", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity, sender = shipment.sender,
                markID = attachment.id, before = before})
        end,
        CollectMaterialBatch = function(shipment, _, capture, confirm)
            local before = assert(capture(shipment.id))
            local collected, quantity = {}, 0
            for _, attachment in ipairs(shipment.attachments) do
                collected[#collected + 1] = attachment.id
                quantity = quantity + attachment.quantity
            end
            local evidence = {kind = "batch-collected", confirmed = true, reference = shipment.reference,
                sender = shipment.sender, before = before, collectedIDs = collected}
            local first = shipment.attachments[1].quantity
            carried[active.key], generation = carried[active.key] + first, generation + 1
            bags[active.key][1] = carried[active.key]
            assert(not confirm(shipment.id, evidence) and not orders.Get(craftOrder.id).sourceQueueID,
                "one of two matching attachments cannot credit a whole batch")
            carried[active.key], generation = carried[active.key] + quantity - first, generation + 1
            bags[active.key][1] = carried[active.key]
            return confirm(shipment.id, evidence)
        end,
    }}
    local function pending(character, phase, workflow)
        local actions, stage = followup.GetActions()
        assert(stage == workflow and actions[1] and actions[1].actorKey == character.key and actions[1].phase == phase)
    end
    pending(requester, "open-mailbox", "supply")
    opened = true
    if splitPack then
        followup.AutoStageAtMailbox()
        assert(splitTail == 2 and prepared == 0 and not next(posted))
        assert(not followup.AutoStageAtMailbox() and prepared == 0,
            "a mailbox update before the split settles cannot mail an incomplete unverified pack")
        bags[requester.key][3] = splitTail
        carried[requester.key], generation = carried[requester.key] + splitTail, generation + 1
    end
    assert(followup.AutoStageAtMailbox() and orders.Get(carriedSupply.id).status == "sent")
    if packed then
        if overflow then
            pending(requester, "prepare-mail", "supply")
            assert(followup.AutoStageAtMailbox(), "the sender posts the overflow without visiting the recipient")
        end
        local envelopes, shipped = 0, 0
        for _, shipment in pairs(posted) do
            envelopes = envelopes + 1
            for _, attachment in ipairs(shipment.attachments or {shipment}) do
                assert(attachment.itemID == ingredient)
                shipped = shipped + attachment.quantity
            end
        end
        assert(envelopes == (overflow and 2 or 1) and shipped == 5 and carried[requester.key] == (splitPack and 1 or 0),
            "a fragmented request posts every needed unit before switching from the sender")
        assert(not followup.AutoStageAtMailbox(), "an acknowledged envelope is never sent twice")
    elseif storage then
        pending(requester, "retrieve-" .. storage, "supply")
        if useMail then
            local previousTake, previousTimer = TakeInboxItem, C_Timer
            local collected = 0
            TakeInboxItem = function(index, slot)
                assert(active == requester and index == 1 and slot == 2 and mailStock == 2)
                collected = collected + 1
                if not autoMail then
                    carried[requester.key], bags[requester.key][1], mailStock = 2, 2, 0
                    generation = generation + 1
                end
            end
            if autoMail then
                local timers = {}
                C_Timer = {After = function(_, callback) timers[#timers + 1] = callback end}
                assert(followup.AutoStageAtMailbox() and collected == 1,
                    "the open mailbox automatically collects a needed source attachment")
                assert(not followup.AutoStageAtMailbox() and collected == 1 and orders.Get(nextSupply.id).status == "requested",
                    "the initial pickup waits for carried stock before drafting a shipment or issuing another pickup")
                carried[requester.key], bags[requester.key][1], mailStock = 2, 2, 0
                generation = generation + 1
                for _, callback in ipairs(timers) do callback() end
                assert(orders.Get(nextSupply.id).status == "sent",
                    "the verified source pickup resumes shipping without another click")
            else
                C_Timer = {After = function(_, callback) callback() end}
                assert(followup.Click(assert(followup.GetAction())) and collected == 1,
                    "Pending collects the verified source mailbox attachment for the crafter")
            end
            TakeInboxItem, C_Timer = previousTake, previousTimer
        else
            carried[requester.key], bags[requester.key][1], bank[requester.key] = 2, 2, 0
            generation = generation + 1
        end
        if orders.Get(nextSupply.id).status ~= "sent" then assert(followup.AutoStageAtMailbox()) end
        assert(orders.Get(nextSupply.id).status == "sent")
    elseif not subcraft and not localPickup then
        pending(smaller, "log-out", "supply")
        login(smaller)
        assert(followup.AutoStageAtMailbox() and orders.Get(nextSupply.id).status == "sent" and carried[smaller.key] == 5)
    end
    local recipientAction = assert(followup.GetAction())
    assert(recipientAction.actorKey == crafter.key and recipientAction.phase == "log-out",
        "the crafter is the next character only after both senders have mailed their materials")

    login(crafter)
    if packed then
        for _, shipment in pairs(posted) do
            if shipment.attachments then assert(orders.CollectMailBatch(shipment.id, shipment.reference))
            else assert(orders.CollectMail(shipment.id, shipment.reference)) end
        end
    else
        for _, shipment in pairs(supply) do
            if not shipment.localRetrieval then assert(orders.CollectMail(shipment.id)) end
        end
    end
    if localPickup then
        pending(crafter, "retrieve-" .. crafterStorage, "prerequisite")
        storageOpen = true
        orders.ReconcileStorageRequests(crafterStorage)
        if crafterStorage == "bank" then bank[crafter.key] = 0 else sharedStock = 0 end
        generation = generation + 1
        orders.ReconcileStorageRequests(crafterStorage)
        assert(orders.Get(localPickup.id).status == "requested" and not orders.Get(craftOrder.id).sourceQueueID,
            "a storage decrease alone cannot unlock the craft")
        carried[crafter.key], generation = carried[crafter.key] + 2, generation + 1
        bags[crafter.key][1] = carried[crafter.key]
        orders.ReconcileStorageRequests(crafterStorage)
        local receipt = assert(orders.Get(localPickup.id))
        assert(receipt.status == "complete" and receipt.receivedQuantity == 2)
    end
    orders.ReconcileSupply()
    local sourceJobID = assert(orders.Get(craftOrder.id).sourceQueueID)
    local sourceJob = assert(queue.GetJob(sourceJobID))
    assert(sourceJob.goal.networkOrderID == craftOrder.id and sourceJob.rootItemID == output
        and #queue.GetRequirements(sourceJob) == 0 and carried[crafter.key] == needed)
    if subcraft then
        assert(#sourceJob.tasks == 2 and sourceJob.tasks[1].recipeId == subcraftID,
            "the crafter queues the same-character Supreme Power prerequisite before the final flask")
    end
    login(requester)
    login(crafter)
    orders.ReconcileSupply()
    assert(orders.Get(craftOrder.id).sourceQueueID == sourceJobID and #orders.GetOpen() == 1,
        "resuming the craft consumes the collected supply plan without requesting the same materials again")
    Flux, MailFrame, SendMailFrame, ATTACHMENTS_MAX_SEND = previousFlux, previousMail, previousSend, previousCap
end

for client, interface in pairs({retail = 120107, forever = 16001, classic = 50504, anniversary = 20506, era = 11509}) do
    accountStockCraftSendsMaterialsFirst(client, interface)
    accountStockCraftSendsMaterialsFirst(client, interface, "nested")
    accountStockCraftSendsMaterialsFirst(client, interface, "packed")
end
accountStockCraftSendsMaterialsFirst("era", 11509, "bank")
accountStockCraftSendsMaterialsFirst("era", 11509, "mail")
accountStockCraftSendsMaterialsFirst("era", 11509, "auto-mail")
accountStockCraftSendsMaterialsFirst("era", 11509, "overflow")
accountStockCraftSendsMaterialsFirst("era", 11509, "split-pack")
accountStockCraftSendsMaterialsFirst("era", 11509, "own-bank")
accountStockCraftSendsMaterialsFirst("retail", 120107, "warband")

do
    local ancient, supreme, vial, dreamfoil, silversage, lotus, essence, venom =
        233964, 13512, 8925, 13463, 13465, 13468, 16203, 234011
    local ancientRecipe = recipe("ancient-fixture", ancient,
        {reagent(vial, 1), reagent(supreme, 1), reagent(essence, 1), reagent(venom, 1)})
    local supremeRecipe = recipe("supreme-fixture", supreme,
        {reagent(vial, 1), reagent(dreamfoil, 30), reagent(silversage, 10), reagent(lotus, 1)})
    for _, flask in ipairs({ancientRecipe, supremeRecipe}) do
        flask.yield, flask.yieldMax = 2, 5
        catalog.recipesById[flask.id], catalog.byOutput[flask.outputItemID] = flask, {flask.id}
    end
    local carried = {[vial] = 2, [essence] = 2, [venom] = 2}
    fc.InventoryAdapter.Snapshot = function() return carried end
    fc.InventoryAdapter.Count = function(itemID) return carried[itemID] or 0 end
    fc.MarketAdapter.QuoteItems = function() return {[supreme] = 1}, {} end
    local donor = stock(20)[1]
    donor.characterKey = alchemist.key
    inventory.byItem[dreamfoil] = {stock(10)[1], donor}
    inventory.byItem[silversage], inventory.byItem[lotus] = stock(10), stock(1)
    inventory.revision = inventory.revision + 1
    local options = {recipeId = ancientRecipe.id, quantity = 4}
    local function previewFlasks() return fc.Logistics.Preview(options, catalog) end

    local missingSharedVial = assert(previewFlasks())
    assert(#missingSharedVial.tasks == 1, "two carried vials cover the final casts and cannot also cover the prerequisite")
    inventory.byItem[vial] = stock(1)
    inventory.revision = inventory.revision + 1
    local shared = assert(previewFlasks())
    assert(shared.summary.valueKnown == false and #shared.tasks == 2 and shared.tasks[1].recipeId == supremeRecipe.id
        and shared.tasks[1].executions == 1 and shared.tasks[2].executions == 2 and shared.summary.output == 4,
        "stock across two alts covers a single guaranteed Supreme Power cast for two final casts")
    local routed = {}
    for index, supply in pairs(shared.networkSupply) do
        local requirement = shared.requirements[index]
        routed[requirement.itemID] = supply
        assert(supply.remaining == 0)
    end
    assert(routed[vial].covered == 1 and routed[dreamfoil].covered == 30
        and #routed[dreamfoil].routes == 2 and routed[silversage].covered == 10 and routed[lotus].covered == 1
        and not routed[supreme])
    local partialQuotes = fc.MarketAdapter.QuoteItems
    fc.MarketAdapter.QuoteItems = function() return {}, {} end
    local unpriced = assert(previewFlasks())
    assert(#unpriced.tasks == 2 and unpriced.tasks[1].executions == 1
        and #unpriced.requirements == 4, "account stock also covers the prerequisite with no prices at all")
    for _, supply in pairs(unpriced.networkSupply) do assert(supply.remaining == 0) end
    fc.MarketAdapter.QuoteItems = partialQuotes
    options.choices = {[supreme] = {source = "buy"}}
    assert(#assert(previewFlasks()).tasks == 1, "explicit Buy survives the account stock preference")
    options.choices = nil
    local flaskJob = assert(fc.Queue.Accept(shared, previewFlasks))
    assert(#flaskJob.tasks == 2 and not fc.Queue.AreJobInputsCarried(flaskJob, fc.InventoryAdapter.Count),
        "the accepted job waits for exact alt transfers before casting")
    assert(#assert(previewFlasks()).tasks == 1, "reserved alt materials cannot cover another craft of the same flasks")
end

print("Flowcraft accepted local bolt, alternate dye supply chain, and account queue ownership passed")
