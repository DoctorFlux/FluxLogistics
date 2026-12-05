local ns = {}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", ns)
assert(loadfile("FluxCraft/Pricing.lua"))("FluxLogistics", ns)
assert(loadfile("FluxCraft/Network.lua"))("FluxLogistics", ns)
local current, alt, slower = "Smith-Realm", "Alchemist-Realm", "Bank-Realm"
local inventory = {
    revision = 1, ready = true, provider = "syndicator", warbandSupported = true,
    characters = {{key = current}, {key = alt}, {key = slower}},
    coverage = {[current] = {bags = "live"}, [alt] = {bags = "cached"}, [slower] = {bags = "cached"}},
    byItem = {
        [66] = {
            {characterKey = alt, location = "bags", available = true, quantity = 8, link = "|Hitem:66|h[Cloth]|h"},
            {characterKey = current, location = "mail", available = false, quantity = 12, expiresAt = 99},
            {location = "warband", available = true, quantity = 100},
        },
    },
}
local one = {recipeId = 122, characterKey = alt, name = "Woven Pack", completeness = "complete", yield = 2,
    reagents = {{itemID = 66, quantity = 3}, {itemID = 66, quantity = 1}}}
local two = {recipeId = 123, characterKey = slower, name = "Woven Pack", completeness = "complete", yield = 1,
    cooldownUntil = 150, reagents = {{itemID = 66, quantity = 1}}}
local recipes = {revision = 1, characters = {{key = alt, professions = {"Tailoring"}}}, byItem = {[33] = {one, two}}}
ns.NetworkInventory = {Snapshot = function() return inventory end}
ns.NetworkRecipes = {Snapshot = function() return recipes end}
local network = ns.Network
local data = network.Snapshot()
assert(network.Snapshot() == data, "unchanged provider revisions reuse the search index")
local item = network.Search(data, "woven")[1]
assert(item.itemID == 33 and item.quantity == 0 and #item.recipes == 2)
assert(network.Search(data, "woven", alt, true)[1] == item and network.Search(data, "", alt, true)[2] == nil)
local cloth = data.byItem[66]
assert(cloth.quantity == 108 and #cloth.stock == 3, "shared storage is counted once and unverified mail stays visible")
local crafters = network.Crafters(data, item, 3, slower, 100)
assert(crafters[1].recipe == one and crafters[1].status == "cachedReady" and crafters[1].missing == 0)
assert(crafters[2].recipe == two and crafters[2].status == "cooldown" and crafters[2].preferred)
assert(network.Crafters(data, item, 5, nil, 100)[1].missing == 4,
    "quantities round up by output yield and add duplicate inputs without using other locations")
assert(network.Crafters(data, item, 3, nil, 151)[2].status == "materials")
assert(not network.InvalidateItem(999) and network.Snapshot() == data, "unrelated item metadata keeps the current index")
assert(network.InvalidateItem(33) and network.Snapshot() ~= data, "tracked item metadata invalidates the search index")
data = network.Snapshot()
inventory.revision = 2
inventory.coverage[alt].bags = "unknown"
local changed = network.Snapshot()
assert(changed ~= data and network.Crafters(changed, changed.byItem[33], 1, nil, 100)[1].status == "unknownStock")

assert(loadfile("FluxCraft/NetworkOrders.lua"))("FluxLogistics", ns)
local function actor(key, realm, active)
    return {key = key, realm = realm, region = 1, client = "forever", faction = "Alliance",
        scopeVerified = true, currentlyActive = active, mailRecipient = key}
end

local liveActor, otherActor = actor(current, "PvE", true), actor(alt, "PvE", false)
local foreignActor = actor(slower, "PvP", false)
local account = {
    warbandSupported = true,
    characters = {liveActor, otherActor, foreignActor},
    coverage = {[current] = {bags = "live"}, [alt] = {bags = "cached", bank = "cached"},
        [slower] = {bags = "cached"}},
    byItem = {[201] = {
        {characterKey = alt, location = "bags", status = "cached", available = true, quantity = 2},
        {characterKey = alt, location = "bank", status = "cached", available = true, quantity = 2},
        {characterKey = alt, location = "mail", status = "expected", available = false, quantity = 100},
        {characterKey = current, location = "bags", status = "live", available = true, quantity = 10},
        {characterKey = slower, location = "bags", status = "cached", available = true, quantity = 900},
        {location = "warband", status = "cached", available = true, quantity = 1},
    }},
}
local activeRecipe = {recipeId = 200, characterKey = current, name = "Pack", completeness = "complete", yield = 3,
    reagents = {{itemID = 202, quantity = 2}}}
local altRecipe = {recipeId = 201, characterKey = alt, name = "Pack", completeness = "complete", yield = 2, yieldMax = 3,
    reagents = {{itemID = 201, quantity = 3}, {itemID = 201, quantity = 1}}}
local foreignRecipe = {recipeId = 202, characterKey = slower, name = "Pack", completeness = "complete", yield = 1,
    reagents = {{itemID = 201, quantity = 1}}}
local accountRecipes = {byItem = {[500] = {activeRecipe, altRecipe, foreignRecipe}}}
local bindingFor = {[201] = 0, [500] = 2}
Enum = {ItemBind = {None = 0, OnEquip = 2}}
C_Item = {GetItemInfo = function(id)
    return "Item", nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, bindingFor[id]
end}
ns.Queue = {AvailableCount = function(id, count)
    assert(id == 201 and count == 10)
    return 2
end}
local costLookups = {}
ns.Logistics = {GetObservedAuctionPrice = function(id, quantity)
    costLookups[id] = quantity
    if id == 201 and quantity == 1 then return {totalCopper = 50, quantity = quantity, complete = true} end
    if id == 202 and quantity == 4 then return {totalCopper = 400, quantity = quantity, complete = true} end
end}
ns.Pricing.GetVendorPrice = function(id)
    if id == 202 then return {unit = "item", bundlePrice = 110, bundleSize = 3} end
end
local detailed = network.BuildIndex(account, accountRecipes)
local ranked = network.Crafters(detailed, detailed.byItem[500], 4, nil, 100)
local fromAlt, fromLive, fromForeign = ranked[1], ranked[2], ranked[3]
assert(fromAlt.recipe == altRecipe and fromAlt.delivery.eligible and fromAlt.status == "materials")
assert(fromAlt.crafts == 2 and fromAlt.outputMin == 4 and fromAlt.outputMax == 6
    and fromAlt.craftsFromBags == 0 and fromAlt.craftsFromKnownStock == 1)
local clothNeed = fromAlt.reagents[1]
assert(#fromAlt.reagents == 1 and clothNeed.quantity == 8 and clothNeed.fromBags == 2
    and clothNeed.covered == 7 and clothNeed.missing == 1 and fromAlt.transferUnits == 2 and #clothNeed.sources == 4,
    "count only observed bag, bank and shared stock plus the same-world actor's unreserved tradeable units")
assert(costLookups[201] == 1 and fromAlt.priceConfidence == "observed" and fromAlt.purchaseCopper == 50)
assert(fromLive.recipe == activeRecipe and not fromLive.delivery and costLookups[202] == 4
    and fromLive.priceConfidence == "estimate" and fromLive.purchaseCopper == 220
    and fromLive.reagents[1].purchase.source == "vendor" and fromLive.reagents[1].purchase.quantity == 6)
assert(fromForeign.recipe == foreignRecipe and not fromForeign.delivery.eligible,
    "a different ruleset cannot outrank a verified delivery despite having carried materials")
local retrieval = network.Crafters(detailed, detailed.byItem[500], 2, nil, 100)[1]
assert(retrieval.recipe == altRecipe and retrieval.status == "retrieve" and retrieval.craftsFromKnownStock == 1
    and retrieval.craftsFromLiveBags == 0 and retrieval.purchaseCopper == 0,
    "cached bank stock is enough for the smaller batch after retrieval")
local transfers = network.TransferSources(detailed, 201, alt, 100)
assert(#transfers == 1 and transfers[1].actor.key == current and transfers[1].location == "bags"
    and transfers[1].quantity == 2, "the public transfer hint uses the same stock and reservation qualification")

bindingFor[201] = 1
ranked = network.Crafters(detailed, detailed.byItem[500], 4, nil, 100)
assert(ranked[2].recipe == altRecipe and ranked[2].missing == 3 and ranked[2].transferUnits == 0
    and ranked[2].purchaseCopper == nil and ranked[2].priceConfidence == "unknown",
    "unproved transfer and price contribute no units or cash estimate")
assert(#network.TransferSources(detailed, 201, alt, 100) == 0)
ns.Queue = nil

local otherFaction = actor("Horde-Realm", "PvE", false)
otherFaction.faction = "Horde"
local otherClient = actor("Retail-Realm", "PvE", false)
otherClient.client = "retail"
local otherRegion = actor("Region-Realm", "PvE", false)
otherRegion.region = 2
local unresolved = actor("Unresolved-Realm", "PvE", false)
unresolved.scopeVerified = false
unresolved.stockUnverified = true
local totalInventory = {
    characters = {liveActor, otherActor, foreignActor, otherFaction, otherClient, otherRegion, unresolved},
    coverage = {[current] = {bags = "live"}, [alt] = {bank = "cached"}},
    byItem = {
        [66] = {
            {characterKey = current, location = "bags", available = true, quantity = 10},
            {characterKey = alt, location = "bank", available = true, quantity = 30},
            {characterKey = alt, location = "mail", status = "cached", quantity = 5, expiresAt = 120},
            {characterKey = alt, location = "mail", status = "expected", quantity = 7, expiresAt = 200},
            {characterKey = alt, location = "mail", status = "unknown", quantity = 2, expiresAt = 300},
            {characterKey = current, location = "mail", status = "live", quantity = 2, expiresAt = 130},
            {characterKey = unresolved.key, location = "bags", status = "cached", available = true, quantity = 90},
            {characterKey = slower, location = "bags", status = "cached", available = true, quantity = 90},
            {characterKey = otherFaction.key, location = "bags", status = "cached", available = true, quantity = 90},
            {characterKey = otherClient.key, location = "bags", status = "cached", available = true, quantity = 90},
            {characterKey = otherRegion.key, location = "bags", status = "cached", available = true, quantity = 90},
            {location = "warband", status = "cached", available = true, quantity = 100},
        },
        [201] = {{characterKey = current, location = "bags", available = true, quantity = 5}},
        [500] = {
            {characterKey = current, location = "bags", available = true, quantity = 9, isBound = true},
            {characterKey = current, location = "bags", available = true, quantity = 3, isBound = false},
        },
        [501] = {{characterKey = current, location = "bags", available = true, quantity = 2, isBound = true}},
    },
}
Enum.ItemBind.ToBnetAccount = 8
bindingFor[66], bindingFor[501] = 0, 8
local totalData = network.BuildIndex(totalInventory, {})
local totalStock, firstExpiry = network.GetTransferableTotals(totalData, current, 100)
assert(totalStock[66] == 47 and totalStock[201] == nil and totalStock[500] == 3 and totalStock[501] == 2,
    "holdings combine compatible bags, banks and observed mail, including unbound BoEs and account-bound items")
assert(network.HasObservedMail(totalData, current, 100) and network.HasObservedMail(totalData, alt, 100))
assert(not network.HasObservedMail(totalData, alt, 120) and network.HasObservedMail(totalData, current, 120))
assert(not network.HasObservedMail(totalData, slower, 100) and not network.HasObservedMail(totalData, current, 130))
assert(firstExpiry == 120, "account stock totals can be reused up to the earliest counted mail expiry")
assert(network.GetTransferableTotals(totalData, current, 120)[66] == 42
    and network.GetTransferableTotals(totalData, current, 130)[66] == 40,
    "an already open inventory drops expired cached mail without relying on a new provider revision")

local retailOwner = actor("RetailOwner-Realm", "Realm", false)
local retailRecipient = actor("RetailPlayer-Realm", "Realm", true)
local retailOpposite = actor("RetailAlt-Realm", "Realm", false)
local retailOtherRealm = actor("RetailAlt-OtherRealm", "OtherRealm", false)
local retailStock = {characters = {retailOwner, retailRecipient, retailOpposite, retailOtherRealm}, byItem = {[501] = {}}}
retailOpposite.faction = "Horde"
for _, character in ipairs(retailStock.characters) do
    character.client = "retail"
    retailStock.byItem[501][#retailStock.byItem[501] + 1] = {characterKey = character.key,
        location = "bags", status = "cached", available = true, isBound = true, quantity = 2}
end
local retailData = network.BuildIndex(retailStock, {})
local retailSources = network.TransferSources(retailData, 501, retailRecipient.key, 100)
assert(#retailSources == 1 and retailSources[1].actor.key == retailOwner.key
    and network.GetTransferableTotals(retailData, retailRecipient.key, 100)[501] == 4,
    "Retail totals use the account-bound transfer sources supported by the existing routing scope")

local stockOwner = actor("Materials-Realm", "PvE", false)
local secondCrafter = actor("Dyer-Realm", "PvE", false)
local function stock(character, location, quantity)
    return {characterKey = character.key, location = location, quantity = quantity, status = "cached", available = true}
end
local function knownRecipe(id, owner, yield, reagents)
    return {recipeId = id, characterKey = owner.key, completeness = "complete", yield = yield, reagents = reagents}
end
for id = 700, 709 do bindingFor[id] = 0 end
local cooling = knownRecipe(103, otherActor, 1, {{itemID = 701, quantity = 1}})
cooling.cooldownUntil = 150
local chain = network.BuildIndex({
    characters = {liveActor, stockOwner, otherActor, secondCrafter, foreignActor},
    coverage = {[current] = {bags = "live"}, [stockOwner.key] = {bags = "cached", bank = "cached"},
        [alt] = {bags = "cached"}, [secondCrafter.key] = {bags = "cached"}, [slower] = {bags = "cached"}},
    byItem = {
        [700] = {stock(stockOwner, "bags", 10), stock(stockOwner, "bank", 4), stock(foreignActor, "bags", 100)},
        [701] = {stock(stockOwner, "bank", 3), stock(stockOwner, "bank", 1)},
        [702] = {stock(otherActor, "bags", 1)},
        [709] = {stock(otherActor, "bags", 1), stock(otherActor, "bags", 2), stock(otherActor, "bank", 3)},
    },
}, {byItem = {
    [703] = {knownRecipe(101, otherActor, 2,
        {{itemID = 701, quantity = 2}, {itemID = 702, quantity = 1}, {itemID = 709, quantity = 3}})},
    [704] = {knownRecipe(102, liveActor, 1, {{itemID = 700, quantity = 4}})},
    [705] = {cooling},
    [706] = {knownRecipe(104, otherActor, 1, {{itemID = 707, quantity = 1}})},
    [707] = {knownRecipe(105, secondCrafter, 1, {{itemID = 706, quantity = 1}})},
}})
local reserved = {[network.SupplyStockKey(stockOwner.key, "bags", 700)] = 2}
local total, split = network.GetStockRequestLimit(chain, 700, current, stockOwner.key, "bags-bank", 100)
assert(total == 14 and split.bags == 10 and split.bank == 4, "manual requests pool only the selected character's stock")
local pooledHeld = {
    [network.SupplyStockKey(stockOwner.key, "bank", 700)] = 2,
    [network.SupplyStockKey(stockOwner.key, "bags-bank", 700)] = 11,
}
local pooledPlan = network.ResolveSupply(chain, current, {{id = "cloth", itemID = 700, quantity = 2}}, 100, pooledHeld)
assert(pooledPlan.requirements.cloth.covered == 1 and pooledPlan.requirements.cloth.routes[1].sourceLocation == "bank",
    "an existing combined request is reserved once across both physical locations")
assert(network.SupplyStockKey(stockOwner.key, "warband", 700) == network.SupplyStockKey(nil, "warband", 700),
    "a character's Warband request and the shared stock use the same reservation key")
local routePlan = network.ResolveSupply(chain, current, {
    {id = "raw-cloth", itemID = 700, quantity = 11},
    {id = "dye", itemID = 703, quantity = 3},
    {id = "other-cloth", itemID = 700, quantity = 3},
    {id = "vendor", itemID = 708, quantity = 2},
    {id = "local-bolts", itemID = 704, quantity = 1},
    {id = "cooldown", itemID = 705, quantity = 1},
    {id = "cycle", itemID = 706, quantity = 1},
}, 100, reserved)
local clothRoutes = routePlan.requirements["raw-cloth"].routes
assert(#clothRoutes == 2 and routePlan.requirements["raw-cloth"].remaining == 0
    and clothRoutes[1].sourceKey == stockOwner.key and clothRoutes[1].requesterKey == current
    and clothRoutes[1].kind == "item" and clothRoutes[1].sourceLocation == "bags" and clothRoutes[1].quantity == 8
    and clothRoutes[2].sourceLocation == "bank" and clothRoutes[2].quantity == 3,
    "send raw cloth from B's unreserved bags and bank to tailor A for local bolts")
local dye = routePlan.requirements.dye.routes[1]
assert(routePlan.requirements.dye.covered == 3 and dye.kind == "craft" and dye.sourceKey == alt and dye.requesterKey == current
    and dye.recipeId == 101 and dye.quantity == 3 and dye.crafts == 2 and dye.outputMin == 4,
    "queue alchemist C for the exact dye delivery to A with executions based on guaranteed yield")
local herbs = dye.dependencies[1]
assert(#dye.dependencies == 1 and herbs.kind == "item" and herbs.itemID == 701 and herbs.sourceKey == stockOwner.key
    and herbs.requesterKey == alt and herbs.sourceLocation == "bank" and herbs.quantity == 4,
    "send B's same-location stacks of raw dye ingredients to alchemist C as one dependency")
assert(#dye.purchaseRemainder == 1 and dye.purchaseRemainder[1].itemID == 702 and dye.purchaseRemainder[1].quantity == 1
    and dye.purchaseRemainder[1].requesterKey == alt,
    "C uses its own cached supply and only the genuinely missing vial is left for local procurement")
local previewDye = network.ResolveSupply(chain, current, {{id = "dye", itemID = 703, quantity = 3}}, 100, reserved, 708)
local previewCraft = previewDye.requirements.dye.routes[1]
local owned, ownedCount = {}, 0
for _, ingredient in ipairs(previewCraft.dependencies) do
    if ingredient.kind == "owned" then
        assert(ingredient.sourceKey == alt and ingredient.requesterKey == alt)
        local key = ingredient.itemID .. ":" .. ingredient.sourceLocation
        assert(not owned[key], "owned preview stacks are combined by item and source location")
        owned[key], ownedCount = ingredient.quantity, ownedCount + 1
    end
end
assert(ownedCount == 3 and owned["702:bags"] == 1 and owned["709:bags"] == 3 and owned["709:bank"] == 3
    and #previewCraft.dependencies == 4 and #previewCraft.purchaseRemainder == 1
    and previewCraft.purchaseRemainder[1].quantity == 1,
    "the reagent preview shows every stocked input alongside transfers and outstanding purchases")
local otherCloth = routePlan.requirements["other-cloth"]
assert(otherCloth.covered == 1 and otherCloth.remaining == 2 and otherCloth.routes[1].sourceLocation == "bank"
    and otherCloth.routes[1].quantity == 1 and reserved[network.SupplyStockKey(stockOwner.key, "bags", 700)] == 2,
    "separate routes share one allocation ledger without mutating the caller's existing reservations")
assert(routePlan.requirements.vendor.remaining == 2 and routePlan.requirements["local-bolts"].remaining == 1
    and routePlan.requirements.cooldown.remaining == 1 and #routePlan.requirements.cooldown.routes == 0
    and routePlan.requirements.cycle.cycle and routePlan.requirements.cycle.remaining == 1,
    "uncovered purchases and local producers stay local, while cooling and cyclic remote routes are skipped")
C_Item, Enum, ns.Queue = nil, nil, nil

CreateFrame = function() return {RegisterEvent = function() end, SetScript = function() end} end
assert(loadfile("FluxCraft/NetworkUI.lua"))("FluxLogistics", ns)
local job, material = {status = "queued"}, {auctionAwaiting = 2}
local remaining, issued = 5, false
ns.Queue = {GetJob = function(id) if id == 1 then return job end end,
    HasIssuedAcquisition = function() return issued end,
    GetRequirements = function() return {{id = 2, itemID = 33, requirement = material}} end,
    AcquisitionRemaining = function() return remaining end}
local link = {jobID = 1, requirementID = 2}
assert(ns.NetworkUI.ValidateRequestLink(link, 33, 3) and not ns.NetworkUI.ValidateRequestLink(link, 33, 4),
    "linked requests are capped by current shortage minus paid auction materials")
assert(not ns.NetworkUI.ValidateRequestLink(link, 44, 1))
issued = true
assert(not ns.NetworkUI.ValidateRequestLink(link, 33, 1))
do
    C_Item = nil
    Enum = {ItemBind = {None = 0, OnAcquire = 1, OnEquip = 2, ToWoWAccount = 7, ToBnetAccount = 8,
        ToBnetAccountUntilEquipped = 9}}
    GetItemInfo = function(id)
        return nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, id
    end
    assert(network.CanRequestItem(0, false) and network.CanRequestItem(2, false)
        and not network.CanRequestItem(1, false) and not network.CanRequestItem(2, true))
    assert(network.CanRequestItem(7, true) and network.CanRequestItem(8, true)
        and network.CanRequestItem(9, false) and not network.CanRequestItem(9, true))
    assert(network.IsBoundStock(1, {isBound = false}) and network.IsBoundStock(2, {isBound = true})
        and not network.IsBoundStock(2, {isBound = false}) and not network.IsBoundStock(2, {}),
        "bind-on-pickup and confirmed soulbound stacks are hidden, and unknown instance binding stays visible")
    assert(not network.IsBoundStock(7, {isBound = true}) and not network.IsBoundStock(8, {isBound = true})
        and not network.IsBoundStock(9, {isBound = false}) and network.IsBoundStock(9, {isBound = true}),
        "account-bound stock stays visible while equipped-until-account-bound stock follows its instance")
    local locations = network.BuildIndex({freeSlots = {[current] = {bags = 13, bank = 0},
        [otherActor.key] = {bags = 9}}, warbandSupported = true, warbandFreeSlots = 4}, {})
    local combined, partial = network.GetFreeSlots(locations, current, "all")
    local knownAlt, partialAlt = network.GetFreeSlots(locations, otherActor.key, "all")
    assert(combined == 13 and not partial and network.GetFreeSlots(locations, current, "bank") == 0
        and knownAlt == 9 and partialAlt and network.GetFreeSlots(locations, current, "mail") == nil
        and network.GetFreeSlots(locations, current, "warband") == 4,
        "All preserves known personal capacities without counting Mail or shared Warband capacity")
    local mixedStock = {{characterKey = otherActor.key, location = "bags", available = true, quantity = 2, isBound = false},
        {characterKey = otherActor.key, location = "bags", available = true, quantity = 8, isBound = true}}
    local scoped = network.BuildIndex({characters = {liveActor, otherActor},
        coverage = {[otherActor.key] = {bags = "cached"}}, byItem = {[1] = mixedStock, [2] = mixedStock, [8] = mixedStock}}, {})
    assert(network.GetStockRequestLimit(scoped, 1, liveActor.key, otherActor.key, "bags", 100) == 0)
    assert(network.GetStockRequestLimit(scoped, 2, liveActor.key, otherActor.key, "bags", 100) == 2)
    assert(network.GetStockRequestLimit(scoped, 8, liveActor.key, otherActor.key, "bags", 100) == 10)

    local own = network.BuildIndex({characters = {liveActor, otherActor}, byItem = {[1] = {
        {characterKey = liveActor.key, location = "bags", status = "live", available = true, quantity = 20},
        {characterKey = liveActor.key, location = "bank", status = "cached", available = true, quantity = 3, isBound = true},
        {characterKey = liveActor.key, location = "mail", status = "cached", quantity = 6, expiresAt = 120},
        {characterKey = liveActor.key, location = "mail", status = "expected", quantity = 99, expiresAt = 300},
        {characterKey = liveActor.key, location = "mail", status = "cached", quantity = 4, expiresAt = 90},
        {characterKey = otherActor.key, location = "bank", status = "cached", available = true, quantity = 7},
    }}}, {})
    assert(network.GetStockRequestLimit(own, 1, liveActor.key, liveActor.key, "bank", 100) == 3
        and network.GetStockRequestLimit(own, 1, liveActor.key, liveActor.key, "mail", 100) == 6
        and network.GetStockRequestLimit(own, 1, liveActor.key, liveActor.key, "bags-bank", 100) == 0
        and network.GetStockRequestLimit(own, 1, otherActor.key, otherActor.key, "bank", 100) == 0,
        "local pickup only includes the active character's exact bank or unexpired physical mail")
end

print("Network Terminal search, shared inventory, zero-stock recipes and crafter ranking passed")
