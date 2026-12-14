local ns = {state = {ready = true, db = {}}}
for _, module in ipairs({"Locale", "Pricing", "NetworkOrders", "Network", "NetworkCrafting"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", ns)
end

local function actor(name, faction, active)
    return {key = name, name = name, realm = "PvP", region = 1, client = "forever", faction = faction,
        scopeVerified = true, currentlyActive = active, mailRecipient = name}
end

local main = actor("Tailor", "Alliance", true)
local alt = actor("Alchemist", "Alliance", false)
local foreign = actor("Other faction", "Horde", false)
local function recipe(owner, id, profession, rank, yield, reagents)
    return {characterKey = owner.key, recipeId = id, professionId = profession, skillRank = rank, yield = yield,
        completeness = "complete", reagents = reagents, name = "Recipe " .. id,
        profession = profession == 164 and "Blacksmithing" or "Tailoring"}
end

local cloth = {itemID = 300, quantity = 1}
local bolt = {itemID = 200, quantity = 1}
local mainBag = recipe(main, 11, 164, 100, 2, {cloth, bolt})
local altBag = recipe(alt, 11, 164, 180, 2, {cloth, bolt})
local foreignBag = recipe(foreign, 11, 164, 250, 2, {})
local mainBag2 = recipe(main, 12, 164, 100, 1, {cloth})
local altBag2 = recipe(alt, 12, 164, 180, 1, {cloth})
local mainBolt = recipe(main, 13, 164, 100, 1, {{itemID = 300, quantity = 2}})
local circular = recipe(alt, 14, 164, 180, 1, {{itemID = 100, quantity = 1}})
local inventory = {characters = {main, alt, foreign},
    coverage = {[main.key] = {bags = "live"}, [alt.key] = {bags = "cached", bank = "cached"}},
    byItem = {[300] = {{characterKey = alt.key, location = "bank", status = "cached", quantity = 3,
        link = "|Hitem:300|h[Raw cloth]|h", available = true, transferable = true}}}}
local observations = {byItem = {
    [100] = {mainBag, altBag, foreignBag}, [101] = {mainBag2, altBag2}, [200] = {mainBolt, circular},
}}
local active = main
ns.NetworkInventory = {GetCurrentActor = function() return active end}
local data = ns.Network.BuildIndex(inventory, observations)
ns.Network.Snapshot = function() return data end
GetServerTime = function() return 100 end
Enum = {ItemBind = {None = 0, OnAcquire = 1, OnEquip = 2}}
local bindings = {[100] = 2, [101] = 0, [200] = 0, [300] = 0}
C_Item = {GetItemInfo = function(id)
    return "", nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, bindings[id]
end}
local buyQuantity
ns.Logistics = {GetObservedAuctionPrice = function(id, quantity)
    if id == 300 then
        buyQuantity = quantity
        return {totalCopper = math.min(3, quantity) * 10 + math.max(0, quantity - 3) * 20, quantity = quantity, complete = true}
    end
end}
ns.Pricing.GetVendorPrice = function(id)
    if id == 300 then return {unit = "item", bundlePrice = 120, bundleSize = 8} end
end
ns.NetworkOrders.GetSupplyReservations = function()
    return {[ns.Network.SupplyStockKey(alt.key, "bank", 300)] = 1}
end

do
    local other = actor("Larger source", "Alliance", false)
    local supplies = ns.Network.BuildIndex({characters = {main, alt, other}, coverage = {
        [main.key] = {bags = "live"}, [alt.key] = {bags = "cached", bank = "cached", mail = "cached"},
        [other.key] = {bags = "cached"},
    }, byItem = {[300] = {
        {characterKey = alt.key, location = "bags", quantity = 3, available = true},
        {characterKey = alt.key, location = "bank", quantity = 4, available = true},
        {characterKey = alt.key, location = "mail", quantity = 2, available = true, expiresAt = 200},
        {characterKey = other.key, location = "bags", quantity = 12, available = true},
    }}}, {byItem = {}})
    local function routes(reserved)
        return ns.Network.ResolveSupply(supplies, main.key, {{id = 1, itemID = 300, quantity = 3, stockOnly = true}},
            100, reserved, nil, {localPickups = true}).requirements[1].routes
    end
    local selected = routes()
    assert(#selected == 2 and selected[1].sourceKey == alt.key and selected[1].sourceLocation == "mail"
        and selected[1].quantity == 2 and selected[2].sourceKey == alt.key and selected[2].sourceLocation == "bags"
        and selected[2].quantity == 1, "mail goes first within the lower-stock source character")
    selected = routes({[ns.Network.SupplyStockKey(alt.key, "mail", 300)] = 2})
    assert(#selected == 1 and selected[1].sourceKey == alt.key and selected[1].sourceLocation == "bags"
        and selected[1].quantity == 3, "reserved mail leaves the character's bag stock eligible")
end

do
    local exact, other = "item:300:7", "item:300:8"
    local policy = {enabled = true, allowCrafting = true, minimumReserve = 4}
    ns.Stockpile = {
        GetPolicy = function(id) if id == 300 then return policy end end,
        GetPolicyForItem = function(row) if row.itemID == 300 and row.identity == exact then return policy end end,
    }
    ns.NetworkInventory.GetItemIdentity = function(_, link) return link end
    local supplies = ns.Network.BuildIndex({characters = {main, alt}, coverage = inventory.coverage, byItem = {[300] = {
        {characterKey = main.key, location = "bags", available = true, quantity = 2, variants = {[exact] = 2}},
        {characterKey = alt.key, location = "bank", available = true, quantity = 5, link = exact},
        {characterKey = alt.key, location = "bags", available = true, quantity = 4, link = exact, variants = {[other] = 4}},
        {characterKey = alt.key, location = "mail", status = "cached", quantity = 3, link = other, expiresAt = 200},
        {characterKey = alt.key, location = "mail", status = "cached", quantity = 15, expiresAt = 200},
        {characterKey = alt.key, location = "mail", status = "unknown", quantity = 15, link = exact, expiresAt = 200},
    }}}, observations)
    local held = {[ns.Network.SupplyStockKey(alt.key, "bank", 300)] = 1}
    local function plan(quantity)
        return ns.Network.ResolveCraftSupply(supplies, 101, mainBag2, quantity, 100, held).requirements[300]
    end
    local stocked = plan(12)
    assert(stocked.covered == 9, "craft orders hold one exact reserve across locations after existing order holds")
    local first = stocked.routes[1]
    assert(first.sourceKey == alt.key and first.sourceLocation == "bank" and first.requestedIdentity == exact
        and first.quantity == 2, "exact Stockpile excess precedes the unrelated nearby variant")
    local choice = ns.Network.Crafters(supplies, supplies.byItem[101], 12, main.key, 100, main.key, held)
    local localRoute
    for _, route in ipairs(choice) do if route.actor.key == main.key then localRoute = route end end
    assert(localRoute and localRoute.reagents[1].covered == 9, "craft estimates use the same reserve as routing")
    local split = ns.Network.ResolveSupply(supplies, main.key, {
        {id = 1, itemID = 300, quantity = 7, stockOnly = true}, {id = 2, itemID = 300, quantity = 5, stockOnly = true},
    }, 100, held, nil, {requestRoot = 101})
    assert(split.requirements[1].covered == 7 and split.requirements[2].covered == 2,
        "multiple material requirements share stock while leaving the exact reserve intact")
    policy.allowCrafting = false
    assert(plan(12).covered == 7, "disallowed exact stock does not block other variants or imply a match for unlinked stock")
    assert(ns.Network.GetStockRequestLimit(supplies, 300, main.key, alt.key, "bank", 100) == 5,
        "ordinary stock requests still use the full observed amount")
    policy.enabled = false
    assert(plan(14).covered == 14, "disabled policies leave unqualified mail and existing holds in place")
    policy.enabled, policy.allowCrafting, policy.minimumReserve = true, true, 1
    local mixed = ns.Network.BuildIndex({characters = {main, alt, foreign}, coverage = inventory.coverage, byItem = {[300] = {
        {characterKey = alt.key, location = "bank", available = true, quantity = 6, variants = {[exact] = 4, [other] = 2}},
        {characterKey = alt.key, location = "mail", status = "cached", quantity = 8, link = exact, expiresAt = 90},
        {characterKey = foreign.key, location = "bags", available = true, quantity = 12, link = exact},
    }}}, observations)
    local result = ns.Network.ResolveCraftSupply(mixed, 101, mainBag2, 12, 100, held).requirements[300]
    assert(result.covered == 4 and #result.routes == 2,
        "mixed exact and sibling stock shares the source hold and excludes expired and unreachable stock")
    assert(result.routes[1].quantity == 2 and result.routes[1].requestedIdentity == exact
        and result.routes[2].quantity == 2 and result.routes[2].requestedIdentity == other,
        "each bank route must request its own identity when a Stockpile policy protects a sibling")
    policy.allowCrafting = false
    local sibling = ns.Network.ResolveCraftSupply(mixed, 101, mainBag2, 12, 100, held).requirements[300]
    assert(sibling.covered == 2 and #sibling.routes == 1 and sibling.routes[1].requestedIdentity == other,
        "a denied Stockpile variant is unavailable even when the same bank row holds a usable sibling")
    policy.allowCrafting, policy.minimumReserve = true, 0
    local bankKey = ns.Network.SupplyStockKey(alt.key, "bank", 300)
    held = {}
    ns.Network.AddSupplyReservation(held, bankKey, 5, exact)
    mixed.byItem[300].stock = {
        {characterKey = alt.key, location = "bank", status = "cached", available = true,
            quantity = 10, variants = {[other] = 5}},
    }
    local remaining = ns.Network.ResolveCraftSupply(mixed, 101, mainBag2, 12, 100, held).requirements[300]
    assert(remaining.covered == 5 and #remaining.routes == 1 and remaining.routes[1].requestedIdentity == other,
        "unqualified residual stock cannot be offered again while an exact reservation may own it")
    ns.Stockpile, ns.NetworkInventory.GetItemIdentity = nil, nil
end

do
    local stockpiler = actor("Assigned Stockpiler", "Alliance", false)
    local independent = actor("Another alt", "Alliance", false)
    local alternateProvider = "Stockpiler-PvP"
    local covered, reads
    local prior = _G.Flux
    local policy = {enabled = true, allowCrafting = true, link = "item:300"}
    ns.Stockpile = {
        GetPolicy = function(itemID) if itemID == 300 then return policy end end,
        GetPolicyForItem = function(row) if row.itemID == 300 and row.identity == policy.link then return policy end end,
    }
    _G.Flux = {AccountInventory = {GetAssignedStorageDestination = function(item)
        assert(item.itemID == 300 and item.identity == "item:300")
        reads = (reads or 0) + 1
        return {key = alternateProvider}, "stockpile"
    end}}
    ns.NetworkInventory.GetActorByProviderKey = function(key) if key == alternateProvider then return stockpiler end end
    local qualified = ns.Network.BuildIndex({characters = {main, stockpiler, independent}, coverage = {
        [main.key] = {bags = "live"},
    }, byItem = {[300] = {
        {characterKey = main.key, location = "bags", status = "live", available = true, quantity = 1},
        {characterKey = stockpiler.key, location = "mail", status = "cached", quantity = 2, mailStorage = true},
        {characterKey = stockpiler.key, location = "bank", status = "cached", available = true, quantity = 3},
        {characterKey = independent.key, location = "bags", status = "cached", available = true, quantity = 8},
    }}}, observations)
    covered = ns.Network.ResolveCraftSupply(qualified, 101, mainBag2, 8, 100).requirements[300]
    assert(reads == 1 and covered.covered == 8 and #covered.routes == 4,
        "an account Stockpiler assignment is evaluated once per ingredient in the craft plan")
    assert(covered.routes[1].sourceKey == main.key and covered.routes[1].kind == "owned"
        and covered.routes[2].sourceKey == stockpiler.key and covered.routes[2].sourceLocation == "mail"
        and covered.routes[3].sourceKey == stockpiler.key and covered.routes[3].sourceLocation == "bank"
        and covered.routes[4].sourceKey == independent.key and covered.routes[4].quantity == 2,
        "crafts use owned stock, then the assigned stockpiler's mail and bank, then the ordinary alt")
    ns.Stockpile, ns.NetworkInventory.GetActorByProviderKey, _G.Flux = nil, nil, prior
end

local crafting, pack = ns.NetworkCrafting, data.byItem[100]
assert(not crafting.IsRecipeVisible(164, 11) and #crafting.Candidates(data, pack) == 0
    and #crafting.Professions(data) == 0 and not crafting.Preview(data, pack, 1),
    "known recipes are hidden from inventory views and previews until opted in")
do
    local secondary = ns.Network.BuildIndex(inventory, {byItem = observations.byItem, characters = {
        {key = main.key, professions = {{id = 185, name = "Cooking"}, {id = 356, name = "Fishing"}}},
        {key = alt.key, professions = {{id = 185, name = "Cooking"}, {id = 129, name = "First Aid"}}},
        {key = foreign.key, professions = {{id = 794, name = "Archaeology"}}},
    }})
    local listed = crafting.Professions(secondary)
    assert(#listed == 3 and listed[1].id == 185 and listed[2].id == 129 and listed[3].id == 356
        and #crafting.Candidates(secondary, secondary.byItem[100]) == 0,
        "the dropdown includes known secondary skills once without opting into crafts or showing other rulesets")
end
local visibilitySignals = 0
function ns:Emit(event, reason, actorKey, professionID, recipeID)
    assert(event == "CRAFTING_PREFERENCES_CHANGED" and reason == "recipe-visibility"
        and actorKey == nil and professionID == 164 and recipeID == 11)
    visibilitySignals = visibilitySignals + 1
end
assert(crafting.SetRecipeVisible(164, 11, true) and crafting.SetRecipeVisible(164, 11, true))
assert(visibilitySignals == 1 and crafting.IsRecipeVisible(164, 11) and #crafting.Professions(data) == 1)
assert(crafting.SetRecipeVisible(164, 11, false))
assert(visibilitySignals == 2 and not crafting.IsRecipeVisible(164, 11) and #crafting.Professions(data) == 0,
    "hiding a recipe refreshes the profession list even on the same inventory snapshot")
ns.Emit = nil
assert(crafting.SetRecipeVisible(164, 11, true) and crafting.SetRecipeVisible(164, 12, true))
assert(not crafting.SetRecipeVisible(164, 12, "true") and not crafting.SetRecipeVisible(nil, 12, true))
assert(not crafting.IsRecipeVisible(164, "11") and not crafting.IsRecipeVisible(165, 11),
    "the listing uses the exact profession and recipe identities")
active = alt
assert(crafting.IsRecipeVisible(164, 11), "a single opt-in applies to eligible characters in the same world")
active = main
local professions = crafting.Professions(data)
assert(#professions == 1 and professions[1].id == 164 and professions[1].name == "Blacksmithing"
    and professions == crafting.Professions(data), "one entry per known profession across all eligible characters")
assert(pack.quantity == 0 and #crafting.Candidates(data, pack) == 2,
    "known crafts with zero stock appear and other factions are excluded")
assert(#crafting.Candidates(data, pack, alt.key) == 1 and #crafting.Candidates(data, pack, foreign.key) == 0)
assert(not crafting.Preview(data, pack, crafting.MaxQuantity + 1), "oversized orders are rejected before pricing")
assert(crafting.Preview(data, pack, 1).recipe == altBag, "higher skill breaks ties for the same recipe")
do
    mainBag.yield = 3
    mainBag.outputProfile = {source = "mastery", bonusKnown = true, outputMin = 3}
    local best = assert(crafting.Preview(data, pack, 5))
    assert(best.recipe == mainBag and best.crafts == 2 and best.outputMin == 6,
        "equal priorities favor the verified crafter who needs fewer executions before raw skill")
    assert(crafting.Preview(data, pack, 1).recipe == mainBag,
        "higher guaranteed yield also breaks a one-execution tie")
    mainBag.cooldownUntil = 250
    assert(crafting.Preview(data, pack, 5).recipe == altBag,
        "equal priorities retain readiness before a stronger yield")
    local castItem = {itemID = pack.itemID, name = pack.name, recipes = {mainBag, altBag}}
    local castOptions = {requestedCasts = 2}
    local castOrder = assert(crafting.Preview(data, castItem, 5, nil, nil, castOptions))
    assert(castOrder.recipe == altBag and castOrder.crafts == 2 and castOrder.outputMin == 4,
        "Cast-count orders retain readiness before a stronger yield even when the cooling recipe was listed first")
    mainBag.cooldownUntil = nil
    castOrder = assert(crafting.Preview(data, castItem, 5, nil, nil, castOptions))
    assert(castOrder.recipe == mainBag and castOrder.crafts == 2 and castOrder.outputMin == 6,
        "When both crafters are ready the stronger guarantee wins without changing the requested casts")
    assert(crafting.SetPriority(alt.key, 164, 11, 1))
    altBag.stale = true
    best = assert(crafting.Preview(data, pack, 5))
    assert(best.recipe == mainBag and best.outputMin == 6 and best.crafts == 2,
        "a stale higher-priority actor cannot displace an actionable guaranteed output")
    local stale, staleRoutes, staleIndex = crafting.Preview(data, pack, 5, nil, nil, {selected = altBag})
    assert(stale.recipe == altBag and stale.status == "unverified" and stale.outputMin == nil
        and staleIndex == 2 and staleRoutes[1].recipe == mainBag,
        "the stale alternate remains available for explicit inspection without a production forecast")
    assert(crafting.Preview(data, pack, 5, alt.key).recipe == altBag,
        "a stale-only result remains visible when filtering to that actor")
    local exact = assert(crafting.Preview(data, pack, 2, nil, nil, castOptions))
    local orders = ns.NetworkOrders
    local requestCooldownCraft = orders.RequestCooldownCraft
    orders.RequestCooldownCraft = function(itemID, recipeID, actorKey, quantity, professionID, options)
        assert(itemID == pack.itemID and recipeID == mainBag.recipeId and actorKey == main.key
            and quantity == 6 and professionID == 164 and options.requestedCasts == 2,
            "the exact order uses the selected actor's own two-cast guarantee")
        return true
    end
    assert(crafting.RequestOutput(pack.itemID, exact, 2, castOptions))
    orders.RequestCooldownCraft = requestCooldownCraft
    altBag.stale = nil
    assert(crafting.Preview(data, pack, 5).recipe == altBag,
        "an explicit recipe priority still takes precedence over yield")
    assert(crafting.SetPriority(alt.key, 164, 11, nil))

    mainBag.yield = 2
    mainBag.outputProfile = {source = "mastery", bonusKnown = true, bonusPossible = true}
    altBag.outputProfile = {source = "mastery", bonusKnown = true}
    best = assert(crafting.Preview(data, pack, 5))
    assert(best.recipe == mainBag and best.crafts == 3 and best.outputMin == 6 and best.outputMax == nil,
        "a known proc can break a tie without raising the guarantee or lowering material needs")
    altBag.outputProfile.bonusKnown = false
    assert(crafting.Preview(data, pack, 5).recipe == altBag,
        "an unknown proc state does not become an inferior known chance")
    mainBag.outputProfile = {source = "multicraft", bonusKnown = true, bonusPossible = true, chance = 0.4,
        observedOperation = true}
    altBag.outputProfile = {source = "multicraft", bonusKnown = true, bonusPossible = true, chance = 0.2,
        observedOperation = true}
    assert(crafting.Preview(data, pack, 5).recipe == altBag,
        "allocation-specific Multicraft observations cannot rank otherwise identical plans")
    mainBag.outputProfile.baselineOperation, altBag.outputProfile.baselineOperation = true, true
    best = assert(crafting.Preview(data, pack, 5))
    assert(best.recipe == mainBag and best.outputMin == 6 and best.crafts == 3,
        "comparable default-allocation Multicraft can break a tie at the same guaranteed yield")
    mainBag.outputProfile, altBag.outputProfile = nil, nil
end
do
    local oldID, newID = "legacy:fp:164:100:2:2:300x1", "legacy:spell:31373"
    local previous = ns.NetworkRecipes
    local observed = assert(loadfile("FluxCraft/NetworkRecipes.lua"))("FluxLogistics", ns)
    local aliases, byItem = {}, {}
    observed.Snapshot = function() return {aliasedRecipes = aliases, byItem = byItem} end
    assert(crafting.SetRecipeVisible(164, oldID, true) and crafting.SetPriority(alt.key, 164, oldID, 23))

    local linked = recipe(alt, newID, 164, 180, 3, {cloth})
    linked.recipeAliases = {[oldID] = true}
    aliases[alt.key] = {[164] = {[oldID] = linked, [newID] = linked}}
    local oldSelection = recipe(alt, oldID, 164, 180, 1, {cloth})
    local items = ns.Network.BuildIndex(inventory, {byItem = {[100] = {linked}}})
    local item = assert(items.byItem[100])
    assert(not crafting.IsRecipeVisible(164, newID) and crafting.IsRecipeVisible(164, newID, alt.key),
        "A proved alt alias inherits its listing without attributing that proof to the current character")
    assert(crafting.GetPriority(alt.key, 164, newID) == 23 and not crafting.GetPriority(main.key, 164, newID))
    local route = assert(crafting.Preview(items, item, 5, alt.key, oldID, {selected = oldSelection}))
    assert(route.recipe == linked and route.outputMin == 6 and route.crafts == 2 and route.priority == 23,
        "An old selection picks the canonical recipe's current guaranteed yield and retained priority")

    assert(crafting.SetPriority(alt.key, 164, newID, nil) and not crafting.GetPriority(alt.key, 164, oldID))
    active = alt
    assert(crafting.SetRecipeVisible(164, newID, false))
    assert(not crafting.IsRecipeVisible(164, oldID) and #crafting.Candidates(items, item, alt.key) == 0,
        "Unlisting the linked recipe also clears its proved older listing")
    assert(crafting.SetRecipeVisible(164, oldID, true) and crafting.SetPriority(alt.key, 164, oldID, 11))
    local linkless = recipe(alt, oldID, 164, 180, 3, {cloth})
    linkless.recipeAliases = {[newID] = true}
    aliases[alt.key][164] = {[oldID] = linkless, [newID] = linkless}
    assert(crafting.IsRecipeVisible(164, oldID) and crafting.GetPriority(alt.key, 164, oldID) == 11,
        "Preferences stay attached when a verified link temporarily becomes unavailable")
    assert(crafting.SetPriority(alt.key, 164, oldID, nil))
    local linkedMain = recipe(main, newID, 164, 180, 2, {cloth})
    local routes = {{recipe = linkedMain, crafts = 1, status = "materials"}, {recipe = linkless, crafts = 1, status = "materials"}}
    crafting.Rank(routes, active)
    assert(routes[1].recipe == linkless, "Two owners of the same proved spell can be compared on guaranteed yield")
    assert(crafting.SetRecipeVisible(164, oldID, false))

    active = main
    local unlinkedMain = recipe(main, oldID, 164, 180, 2, {cloth})
    unlinkedMain.recipeAliases = {[newID] = true}
    aliases[main.key] = {[164] = {[oldID] = unlinkedMain, [newID] = unlinkedMain}}
    local otherID = "legacy:spell:919191"
    local other = recipe(alt, otherID, 164, 180, 4, {cloth})
    other.recipeAliases = {[oldID] = true}
    byItem[100] = {other}
    local getActor, requestCraft = ns.NetworkInventory.GetActor, ns.NetworkOrders.RequestCraft
    ns.NetworkInventory.GetActor = function(key) return items.byCharacter[key] end
    ns.NetworkOrders.RequestCraft = function(itemID, id, key, quantity)
        assert(itemID == 100 and id == newID and key == alt.key and quantity == 5)
        return {sourceKey = key, recipeId = id}
    end
    local selected = {id = oldID, professionId = 164, outputKind = "item", outputItemID = 100}
    assert(crafting.SetPriority(alt.key, 164, otherID, 30))
    assert(not crafting.QueueOnPreferredCrafter(selected, 5),
        "Two different linked spells do not match just because they once shared a fingerprint")
    byItem[100][2] = linked
    aliases[alt.key][164] = {[oldID] = linked, [newID] = linked}
    assert(crafting.SetPriority(alt.key, 164, newID, 11))
    local request = assert(crafting.QueueOnPreferredCrafter(selected, 5))
    assert(request.recipeId == newID, "A new request uses the preferred crafter's current recipe identity")
    assert(crafting.SetPriority(alt.key, 164, newID, nil) and crafting.SetPriority(alt.key, 164, otherID, nil))
    ns.NetworkInventory.GetActor, ns.NetworkOrders.RequestCraft = getActor, requestCraft
    active, ns.NetworkRecipes = main, previous
end
assert(crafting.SetCharacterPriority(main.key, 20))
assert(crafting.SetCharacterPriority(alt.key, 10))
assert(crafting.GetCharacterPriority(main.key) == 20 and crafting.GetCharacterPriority(alt.key) == 10
    and ns.state.db.networkCraftCharacterPriority)
assert(not crafting.SetCharacterPriority(foreign.key, 99))
assert(not crafting.SetCharacterPriority(main.key, -1) and not crafting.SetCharacterPriority(main.key, 1000))
assert(crafting.Preview(data, data.byItem[101], 1).recipe == mainBag2, "character priority also applies to other recipes")

local route = assert(crafting.Preview(data, pack, 5))
assert(route.recipe == mainBag and route.crafts == 3 and route.outputMin == 6 and route.orderable)
assert(#crafting.Candidates(data, data.byItem[200]) == 0 and #route.subcrafts == 1
    and route.subcrafts[1].itemID == 200 and route.subcrafts[1].actor == data.byCharacter[main.key],
    "the recursive materials preview can use unlisted intermediate recipes and avoids the circular recipe")
assert(route.reagents[1].itemID == 200 and route.reagents[1].craftQuantity == 3 and route.reagents[1].uncovered == 0)
assert(#route.purchases == 1 and route.purchases[1].name == "Raw cloth" and route.purchases[1].quantity == 7
    and route.purchases[1].purchase.source == "vendor" and buyQuantity == 7 and route.purchaseCopper == 120
    and route.purchases[1].purchase.materialValue == 105,
    "reserves stock once and compares the consumed vendor material to the combined auction tiers")
do
    local reads = 0
    ns.Queue = {Reserved = function()
        reads = reads + 1
        return {["300"] = 2}
    end}
    local stocked = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage, byItem = {
        [300] = {{characterKey = main.key, location = "bags", status = "live", quantity = 10,
            available = true, transferable = true}},
    }}, observations)
    local selected, routes, index = crafting.Preview(stocked, stocked.byItem[100], 5, nil, nil, {selected = altBag})
    assert(#routes == 2 and selected == routes[index] and selected.recipe == altBag and selected.subcrafts
        and not routes[1].subcrafts, "the selected alternate alone receives the expanded material tree")
    assert(reads == 1 and selected.reagents[2].covered == 3 and selected.subcrafts[1].quantity == 3,
        "root routes and recursive subcrafts reuse one live bag reservation snapshot")
    ns.Queue = nil
end
ns.state.db.preferences = {objective = "cash"}
route = assert(crafting.Preview(data, pack, 5))
assert(route.purchases[1].purchase.source == "auction" and route.purchaseCopper == 110,
    "the cash objective keeps the cheaper upfront option when the vendor sells a full bundle")
ns.state.db.preferences = nil

do
    local prior, vendorPrice = data, ns.Pricing.GetVendorPrice
    local root = recipe(alt, 21, 164, 180, 1, {{itemID = 501, quantity = 2}, {itemID = 502, quantity = 1},
        {itemID = 503, quantity = 4}, {itemID = 506, quantity = 1}, {itemID = 507, quantity = 1}})
    local localPart = recipe(alt, 22, 164, 180, 1, {{itemID = 503, quantity = 3}, {itemID = 504, quantity = 1}})
    local remotePart = recipe(main, 23, 164, 100, 1, {{itemID = 300, quantity = 5}, {itemID = 505, quantity = 1}})
    bindings[500], bindings[501], bindings[502], bindings[503], bindings[506], bindings[507] = 0, 0, 0, 0, 0, 1
    data = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage, byItem = {
        [503] = {
            {characterKey = main.key, location = "bags", status = "live", quantity = 2, available = true, transferable = true},
            {characterKey = alt.key, location = "bags", status = "cached", quantity = 1, available = true},
        },
        [504] = {{characterKey = alt.key, location = "bags", status = "cached", quantity = 2, available = true}},
        [505] = {{characterKey = main.key, location = "bags", status = "live", quantity = 1, available = true}},
    }}, {byItem = {[500] = {root}, [501] = {localPart}, [502] = {remotePart}}})
    ns.Pricing.GetVendorPrice = function(id)
        if id == 503 then return {unit = "item", bundleSize = 5, bundlePrice = 18, exactQuantity = true} end
    end
    assert(loadfile("FluxCraft/Planner.lua"))("FluxLogistics", ns)
    ns.Logistics.GetObservedAuctionBook = function(id)
        if id == 300 then return {itemID = id, complete = true, commodity = true,
            offers = {{quantity = 3, unitPrice = 10}, {quantity = 2, unitPrice = 20}}} end
    end
    local routes, _, choices, purchases, held = crafting.PlanRequestSupply(500, 21, alt.key, 1)
    assert(#routes == 2 and routes[1].itemID == 502 and routes[1].sourceKey == main.key
        and #routes[1].purchases == 1 and routes[1].purchases[1].itemID == 300 and routes[1].purchases[1].quantity == 5
        and routes[1].purchases[1].kind == "auction" and routes[1].purchases[1].maxTotalPrice == 70
        and routes[1].purchases[1].maxUnitPrice == 20,
        "buy the prerequisite's missing inputs for its own crafter")
    assert(routes[2].itemID == 503 and routes[2].sourceKey == main.key and routes[2].quantity == 2)
    assert(#routes[1].ownedStock == 1 and routes[1].ownedStock[1].itemID == 505 and routes[1].ownedStock[1].quantity == 1
        and #held == 2 and held[1].itemID == 503 and held[1].quantity == 1 and held[2].itemID == 504 and held[2].quantity == 2,
        "planned bag materials belong to the craft that uses them, including local and alternate subcrafts")
    assert(choices["501"].recipeId == 22 and #purchases == 2 and purchases[1].kind == "vendor"
        and purchases[1].itemID == 503 and purchases[1].quantity == 7 and purchases[1].maxTotalPrice == 26
        and purchases[1].offer.exactQuantity == true and not purchases[1].offer.slot,
        "combine final and local subcraft shortages after using the target and sender's stock")
    assert(purchases[2].itemID == 506 and purchases[2].kind == "auction" and purchases[2].estimate == true
        and not purchases[2].maxTotalPrice and not purchases[2].maxUnitPrice,
        "a missing tradeable item without a price can be searched and reviewed, while a bound one stays with the crafter")
    data, ns.Pricing.GetVendorPrice, ns.Logistics.GetObservedAuctionBook = prior, vendorPrice, nil
end

do
    local prior = data
    local finished, left, right, third, shared, raw = 5510, 5511, 5512, 5513, 5514, 5515
    for itemID = finished, raw do bindings[itemID] = 0 end
    local final = recipe(alt, 5510, 164, 180, 1, {{itemID = left, quantity = 1}, {itemID = right, quantity = 1}})
    local leftCraft = recipe(alt, 5511, 164, 180, 1, {{itemID = shared, quantity = 1}})
    local rightCraft = recipe(alt, 5512, 164, 180, 1, {{itemID = shared, quantity = 1}})
    local thirdCraft = recipe(alt, 5513, 164, 180, 1, {{itemID = shared, quantity = 1}})
    local sharedCraft = recipe(main, 5514, 164, 100, 2, {{itemID = raw, quantity = 1}})
    sharedCraft.yieldMax = 5
    local records = {
        [finished] = {final}, [left] = {leftCraft}, [right] = {rightCraft}, [third] = {thirdCraft}, [shared] = {sharedCraft},
    }
    data = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage,
        byItem = {[raw] = {{characterKey = main.key, location = "bags", status = "live", quantity = 2,
            available = true, transferable = true}}}}, {byItem = records})
    local function plan()
        return ns.Network.ResolveCraftSupply(data, finished, final, 1, 100)
    end
    local supply = assert(plan())
    local first = supply.requirements[left].routes[1].dependencies[1]
    local second = supply.requirements[right].routes[1].dependencies[1]
    assert(first.kind == "craft" and first.itemID == shared and first.quantity == 2 and first.required == 1
        and first.crafts == 1 and first.outputMin == 2 and first.outputMax == 5
        and second.kind == "craft-output" and second.itemID == shared and second.quantity == 1,
        "two branches in the same craft order use one guaranteed batch and retain their individual quantities")
    local work, _, choices, purchases = crafting.PlanRequestSupply(finished, final.recipeId, alt.key, 1)
    assert(#work == 1 and work[1].itemID == shared and work[1].quantity == 2 and work[1].sourceKey == main.key
        and work[1].ownedStock[1].quantity == 1 and choices[tostring(left)].recipeId == leftCraft.recipeId
        and choices[tostring(right)].recipeId == rightCraft.recipeId and not purchases,
        "the account order requests a single delivery covering both branches and keeps both recipe choices")
    local orders = ns.NetworkOrders
    local oldActor, oldRecipes, oldEmit, oldStore = ns.NetworkInventory.GetActor, ns.NetworkRecipes,
        ns.Emit, ns.state.db.networkOrders
    local oldInterface = main.interface
    main.interface = 16001
    ns.NetworkInventory.GetActor = function(key) return data.byCharacter[key] end
    ns.NetworkRecipes = {Snapshot = function() return {byItem = records} end}
    ns.Emit = function() end
    ns.state.db.networkOrders = nil
    local staged = assert(orders.RequestCraft(finished, final.recipeId, alt.key, 1))
    local delivery = assert(orders.Get(staged.dependencyIDs[1]))
    assert(#staged.dependencyIDs == 1 and delivery.kind == "craft" and delivery.itemID == shared
        and delivery.quantity == 2 and delivery.requesterKey == alt.key and delivery.parentOrderID == staged.id
        and delivery.ownedStock[1].itemID == raw and delivery.ownedStock[1].quantity == 1
        and staged.supplyChoices[tostring(left)].useOwned == true and staged.supplyChoices[tostring(right)].useOwned == true,
        "accepting the order stages one child delivery with one cast's materials")
    main.interface = oldInterface
    ns.NetworkInventory.GetActor, ns.NetworkRecipes, ns.Emit, ns.state.db.networkOrders =
        oldActor, oldRecipes, oldEmit, oldStore

    final.reagents[3] = {itemID = third, quantity = 1}
    supply = assert(plan())
    local extra = supply.requirements[third].routes[1].dependencies[1]
    assert(extra.kind == "craft" and extra.crafts == 1 and extra.outputMin == 2,
        "a third required item schedules another cast even though the first cast can produce up to five")

    local remoteData = data
    sharedCraft.characterKey = alt.key
    data = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage, byItem = {
        [shared] = {{characterKey = alt.key, location = "bags", status = "cached", quantity = 1, available = true}},
        [raw] = {{characterKey = main.key, location = "bags", status = "live", quantity = 1,
            available = true, transferable = true}},
    }}, {byItem = records})
    local inputs, _, localChoices, localPurchases, owned = crafting.PlanRequestSupply(finished, final.recipeId, alt.key, 1)
    assert(#inputs == 1 and inputs[1].itemID == raw and inputs[1].quantity == 1 and not localPurchases
        and #owned == 1 and owned[1].itemID == shared and localChoices[tostring(shared)].useOwned,
        "the account choice reserves the carried unit and requests only one local cast's materials")
    local function runRecipientPlan(supplyChoices, carried)
        local localCatalog = {recipesById = {}, byOutput = {}, revision = 1}
        for itemID, candidates in pairs(records) do
            local keys = {}
            for _, known in ipairs(candidates) do
                localCatalog.recipesById[known.recipeId] = {id = known.recipeId, characterKey = alt.key,
                    outputKind = "item", outputItemID = itemID, learned = true, completeness = "complete",
                    yield = known.yield, yieldMax = known.yieldMax, reagents = known.reagents}
                keys[#keys + 1] = known.recipeId
            end
            localCatalog.byOutput[itemID] = keys
        end
        return ns.Planner.Preview({rootRecipeId = final.recipeId, catalog = localCatalog, characterKey = alt.key,
            quantity = 1, inventory = carried, choices = supplyChoices, bagsOnly = true})
    end
    local queued = runRecipientPlan(localChoices, {[shared] = 1, [raw] = 1})
    local sharedCasts = 0
    for _, task in ipairs(queued.tasks or {}) do
        if task.outputItemID == shared then sharedCasts = sharedCasts + task.executions end
    end
    assert(queued.status == "ready" and sharedCasts == 1,
        "the recipient queue consumes the carried intermediate and executes one shared cast after receiving its material")
    sharedCraft.characterKey, data = main.key, remoteData

    final.reagents[3] = nil
    leftCraft.characterKey, rightCraft.characterKey = main.key, main.key
    supply = assert(plan())
    first, second = supply.requirements[left].routes[1].dependencies[1], supply.requirements[right].routes[1].dependencies[1]
    assert(first.kind == "craft" and first.quantity == 1 and second.kind == "craft" and second.quantity == 1,
        "independent remote craft orders retain independent input assignments")

    local cyclePart = 5516
    bindings[cyclePart] = 0
    leftCraft.characterKey, rightCraft.characterKey = alt.key, alt.key
    rightCraft.reagents[2] = {itemID = cyclePart, quantity = 1}
    data.byItem[cyclePart] = {itemID = cyclePart, stock = {}, recipes = {
        recipe(alt, 5516, 164, 180, 1, {{itemID = right, quantity = 1}}),
    }}
    final.reagents[3] = {itemID = third, quantity = 1}
    supply = assert(plan())
    assert(supply.requirements[right].cycle and supply.requirements[right].remaining == 1
        and supply.requirements[left].routes[1].dependencies[1].quantity == 2
        and supply.requirements[third].routes[1].dependencies[1].kind == "craft-output",
        "a rejected branch releases its tentative use of guaranteed output to the next branch")

    local fourth, otherRaw = 5517, 5518
    bindings[fourth], bindings[otherRaw] = 0, 0
    sharedCraft.characterKey = alt.key
    rightCraft.reagents[2] = nil
    final.reagents[4] = {itemID = fourth, quantity = 1}
    records[fourth] = {recipe(alt, 5517, 164, 180, 1, {{itemID = shared, quantity = 1}})}
    local otherRecipe = recipe(alt, 5519, 164, 180, 2, {{itemID = otherRaw, quantity = 1}})
    records[shared] = {sharedCraft, otherRecipe}
    local function carriedRaw()
        return {{characterKey = alt.key, location = "bags", status = "cached", quantity = 1, available = true}}
    end
    data = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage,
        byItem = {[raw] = carriedRaw(), [otherRaw] = carriedRaw()}}, {byItem = records})
    local localRoutes, _, combinedChoices, combinedPurchases, combinedOwned =
        crafting.PlanRequestSupply(finished, final.recipeId, alt.key, 1)
    local combined = combinedChoices[tostring(shared)]
    assert(#localRoutes == 0 and not combinedPurchases and #combinedOwned == 2
        and combined.source == "make" and combined.recipeId == nil and combined.useOwned,
        "multiple viable recipes for one output keep Make without forcing the last recipe onto the whole queue")
    local combinedPlan = runRecipientPlan(combinedChoices, {[raw] = 1, [otherRaw] = 1})
    local usedRecipes = {}
    for _, task in ipairs(combinedPlan.tasks or {}) do
        if task.outputItemID == shared then usedRecipes[task.recipeId] = task.executions end
    end
    assert(combinedPlan.status == "ready" and usedRecipes[sharedCraft.recipeId] == 1 and usedRecipes[otherRecipe.recipeId] == 1,
        "the recipient queue can make one batch from each of the planned material types")
    data = prior
end

do
    local originalData, originalReservations = data, ns.NetworkOrders.GetSupplyReservations
    local root = recipe(alt, 24, 164, 180, 1, {{itemID = 601, quantity = 2}})
    bindings[600], bindings[601] = 0, 0
    data = ns.Network.BuildIndex({characters = inventory.characters, coverage = inventory.coverage, byItem = {
        [601] = {
            {characterKey = main.key, location = "bags", status = "live", quantity = 2, available = true, transferable = true},
            {characterKey = alt.key, location = "bags", status = "cached", quantity = 2, available = true},
        },
    }}, {byItem = {[600] = {root}}})
    local routes, _, _, purchases, held = crafting.PlanRequestSupply(600, 24, alt.key, 1)
    assert(#routes == 0 and not purchases and #held == 1 and held[1].itemID == 601 and held[1].quantity == 2,
        "a fully stocked offline crafter still reports the exact material claim")
    ns.NetworkOrders.GetSupplyReservations = function()
        return {[ns.Network.SupplyStockKey(alt.key, "bags", held[1].itemID)] = held[1].quantity}
    end
    local secondRoutes, _, _, secondPurchases, secondHeld = crafting.PlanRequestSupply(600, 24, alt.key, 1)
    assert(#secondRoutes == 1 and secondRoutes[1].sourceKey == main.key and secondRoutes[1].quantity == 2
        and not secondHeld and not secondPurchases,
        "the next request uses other account stock after the first claims the crafter's bags")
    local priorQueue = ns.Queue
    ns.Queue = {Reserved = function() return {["601"] = 2} end}
    data.activeCharacter = alt
    ns.NetworkOrders.GetSupplyReservations = function() return {} end
    local afterSwitch, _, _, afterPurchases, afterHeld = crafting.PlanRequestSupply(600, 24, alt.key, 1)
    assert(#afterSwitch == 1 and afterSwitch[1].sourceKey == main.key and afterSwitch[1].quantity == 2
        and not afterPurchases and not afterHeld,
        "while the crafter's bags are still cached after switching, the active queue protects the same claim")
    ns.Queue = priorQueue
    data, ns.NetworkOrders.GetSupplyReservations = originalData, originalReservations
end

local changed = {}
function ns:Emit(event, ...)
    assert(event == "CRAFTING_PREFERENCES_CHANGED")
    changed[#changed + 1] = {...}
end
local override, effective = crafting.GetPriority(alt.key, 164, 11)
assert(override == nil and effective == 10, "blank recipe and profession values inherit the character priority")
assert(crafting.SetPriority(alt.key, 164, nil, 30))
override, effective = crafting.GetPriority(alt.key, 164, 11)
assert(override == nil and effective == 30 and crafting.Preview(data, pack, 1).recipe == altBag)
assert(crafting.Preview(data, data.byItem[101], 1).recipe == altBag2)
assert(not crafting.SetPriority(foreign.key, 164, 11, 500))
assert(not crafting.SetPriority(alt.key, 164, 11, 1000))
assert(crafting.SetPriority(alt.key, 164, 11, 0))
override, effective = crafting.GetPriority(alt.key, 164, 11)
assert(override == 0 and effective == 0, "an explicit zero does not inherit the profession priority")
assert(crafting.Preview(data, pack, 1).recipe == mainBag and crafting.Preview(data, data.byItem[101], 1).recipe == altBag2,
    "a recipe override only changes the selected recipe")
assert(crafting.SetPriority(alt.key, 164, 11, 0) and #changed == 2, "repeating the saved value skips refreshes")
assert(crafting.SetPriority(alt.key, 164, 11, nil))
assert(crafting.Preview(data, pack, 1).recipe == altBag and changed[3][3] == 164 and changed[3][4] == 11)
assert(crafting.SetPriority(alt.key, 164, nil, nil))
assert(crafting.Preview(data, pack, 1).recipe == mainBag, "resetting both overrides restores character priority")
assert(crafting.IsVisible() and crafting.SetVisible(false) and not crafting.IsVisible())
assert(crafting.SetVisible(false) and #changed == 5 and changed[5][1] == "visibility")
assert(#crafting.Candidates(data, pack) == 2, "hiding craft listings does not interrupt planning")

mainBag.cooldownUntil = 250
assert(crafting.Preview(data, pack, 1).recipe == mainBag, "a direct request defaults to the highest eligible priority")
local forced = assert(crafting.Preview(data, pack, 1, main.key, mainBag.recipeId))
assert(forced.recipe == mainBag and forced.status == "cooldown")
assert(not crafting.Preview(data, pack, 1, main.key, 999))
mainBag.cooldownUntil = nil
assert(crafting.SetCharacterPriority(main.key, 0))
assert(crafting.GetCharacterPriority(main.key) == 0 and crafting.GetCharacterPriority(alt.key) == 10)

bindings[100] = nil
assert(#crafting.Candidates(data, pack) == 2)
assert(not crafting.Preview(data, pack, 1, alt.key).orderable, "unknown delivery remains viewable while metadata loads")
bindings[100] = 1
assert(#crafting.Candidates(data, pack) == 1 and crafting.Preview(data, pack, 1).recipe == mainBag,
    "soulbound outputs remain craftable on the current character")
assert(not crafting.Preview(data, pack, 1, alt.key))
active = foreign
assert(crafting.GetCharacterPriority(alt.key) == 0, "priorities cannot leak into another faction")
assert(not crafting.IsRecipeVisible(164, 11), "recipe opt-ins do not leak into another faction")
assert(not crafting.IsVisible(), "the visibility toggle is saved at the account level")

active = main
local bench = actor("Second Bench", "Alliance", false)
inventory.characters[#inventory.characters + 1] = bench
inventory.coverage[bench.key] = {bags = "cached"}
local craftAtAlt = recipe(alt, 16, 220, 100, 1, {})
local craftAtBench = recipe(bench, 16, 220, 200, 1, {})
observations.byItem[400] = {craftAtAlt, craftAtBench}
bindings[400] = 0
data = ns.Network.BuildIndex(inventory, observations)
local requirements = {{id = "ingredient", itemID = 400, quantity = 1}}
assert(crafting.SetCharacterPriority(alt.key, 0))
assert(ns.Network.ResolveSupply(data, main.key, requirements, 100).routes[1].sourceKey == bench.key)
assert(crafting.SetCharacterPriority(alt.key, 40))
assert(ns.Network.ResolveSupply(data, main.key, requirements, 100).routes[1].sourceKey == alt.key,
    "the saved priority also selects the intermediate for an accepted Flowcraft supply chain")
assert(crafting.SetPriority(bench.key, 220, 16, 41))
assert(ns.Network.ResolveSupply(data, main.key, requirements, 100).routes[1].sourceKey == bench.key,
    "scoped priority also applies to intermediate crafts")

do
    local component, intermediate, raw = 410, 411, 412
    bindings[component], bindings[intermediate], bindings[raw] = 0, 0, 0
    local primary = recipe(alt, 17, 220, 100, 1, {{itemID = intermediate, quantity = 1}})
    local specialist = recipe(bench, 17, 220, 200, 2, {{itemID = intermediate, quantity = 1}})
    specialist.yieldMax = 5
    local stock = {characters = inventory.characters, coverage = inventory.coverage,
        byItem = {[raw] = {{characterKey = main.key, location = "bags", status = "live", quantity = 2,
            available = true, transferable = true}}}}
    local chain = ns.Network.BuildIndex(stock, {byItem = {
        [component] = {primary, specialist},
        [intermediate] = {recipe(bench, 18, 220, 200, 1, {{itemID = raw, quantity = 1}})},
    }})
    local wanted = {{id = "component", itemID = component, quantity = 3}}
    local function plan(reserved)
        return ns.Network.ResolveSupply(chain, main.key, wanted, 100, reserved, 414).routes[1]
    end
    local made = assert(plan())
    local intermediateCraft = assert(made.dependencies[1])
    assert(made.sourceKey == bench.key and made.quantity == 3 and made.crafts == 2
        and made.outputMin == 4 and made.outputMax == 10 and intermediateCraft.crafts == 2
        and #intermediateCraft.purchaseRemainder == 0 and intermediateCraft.dependencies[1].quantity == 2,
        "the specialist can complete the chain from shared stock when the preferred route needs an unpriced purchase")
    local final = recipe(main, 19, 220, 100, 1, {{itemID = component, quantity = 3}})
    local accepted = assert(ns.Network.ResolveCraftSupply(chain, 414, final, 1, 100))
    local order = assert(accepted.requirements[component].routes[1])
    assert(order.sourceKey == bench.key and order.crafts == 2 and order.outputMin == 4
        and order.requesterKey == main.key and #order.dependencies[1].purchaseRemainder == 0,
        "the account order resolves the same fully stocked intermediate chain as the preview")
    local stockKey = ns.Network.SupplyStockKey(main.key, "bags", raw)
    local fallback = assert(plan({[stockKey] = 1}))
    local fallbackCraft = assert(fallback.dependencies[1])
    assert(fallback.sourceKey == alt.key and fallbackCraft.crafts == 3
        and fallbackCraft.dependencies[1].quantity == 1 and fallbackCraft.purchaseRemainder[1].quantity == 2,
        "rejected alternatives do not leak reservations into the selected fallback")
    local previousPrice = ns.Logistics.GetObservedAuctionPrice
    ns.Logistics.GetObservedAuctionPrice = function(id, quantity)
        if id == raw then return {totalCopper = quantity * 10, quantity = quantity, complete = true} end
        return previousPrice(id, quantity)
    end
    assert(plan().sourceKey == alt.key, "a priced route retains the chosen crafter priority")
    ns.Logistics.GetObservedAuctionPrice = previousPrice

    local pricedPart, pricedRaw = 415, 416
    bindings[pricedPart], bindings[pricedRaw] = 0, 0
    specialist.reagents = {{itemID = pricedPart, quantity = 1}}
    ns.Logistics.GetObservedAuctionPrice = function(id, quantity)
        if id == pricedRaw then return {totalCopper = quantity * 10, quantity = quantity, complete = true} end
        return previousPrice(id, quantity)
    end
    chain = ns.Network.BuildIndex(stock, {byItem = {
        [component] = {primary, specialist},
        [intermediate] = {recipe(bench, 18, 220, 200, 1, {{itemID = raw, quantity = 1}})},
        [pricedPart] = {recipe(alt, 20, 220, 100, 1, {{itemID = pricedRaw, quantity = 1}}),
            recipe(bench, 20, 220, 200, 1, {{itemID = raw, quantity = 1}})},
    }})
    local nested = assert(plan())
    assert(nested.sourceKey == bench.key and nested.dependencies[1].sourceKey == bench.key
        and #nested.dependencies[1].purchaseRemainder == 0,
        "a stocked alternative can use a stocked subroute even when its preferred subroute has a quote")
    ns.Logistics.GetObservedAuctionPrice = previousPrice

    local otherPart = 430
    bindings[otherPart] = 0
    local wide = {[component] = {primary, specialist},
        [intermediate] = {recipe(bench, 18, 220, 200, 1, {{itemID = raw, quantity = 1}})},
        [otherPart] = {recipe(bench, 21, 220, 200, 1, {})}}
    specialist.reagents = {}
    for itemID = 440, 540 do
        bindings[itemID] = 0
        specialist.reagents[#specialist.reagents + 1] = {itemID = itemID, quantity = 1}
        wide[itemID] = {recipe(bench, itemID + 100, 220, 200, 1, {})}
    end
    chain = ns.Network.BuildIndex(stock, {byItem = wide})
    final.reagents[#final.reagents + 1] = {itemID = otherPart, quantity = 1}
    local boundedAlternative = assert(ns.Network.ResolveCraftSupply(chain, 414, final, 1, 100))
    assert(not boundedAlternative.bounded and boundedAlternative.requirements[component].routes[1].sourceKey == alt.key
        and boundedAlternative.requirements[otherPart].covered == 1,
        "a rejected alternative cannot mark the selected fallback incomplete or consume the next requirement's budget")
end

do
    local part, left, right, sharedRaw, stockedRaw, final, lateRaw = 20110, 20111, 20120, 20113, 20114, 20115, 20121
    for _, itemID in ipairs({part, left, right, sharedRaw, stockedRaw, final, lateRaw}) do bindings[itemID] = 0 end
    local function reagent(itemID) return {itemID = itemID, quantity = 1} end
    local earlierRecipe = recipe(alt, 1711, 220, 100, 1, {reagent(sharedRaw)})
    local laterRecipe = recipe(alt, 1712, 220, 100, 1, {reagent(sharedRaw)})
    local stockedPart = recipe(bench, 1710, 220, 100, 2, {reagent(stockedRaw)})
    stockedPart.yieldMax = 5
    local preferredPart = recipe(alt, 1710, 220, 100, 2, {reagent(left), reagent(right)})
    local stock = {characters = inventory.characters, coverage = inventory.coverage,
        byItem = {[stockedRaw] = {{characterKey = bench.key, location = "bags", quantity = 1, available = true}}}}
    local byItem = {[part] = {preferredPart, stockedPart}, [left] = {earlierRecipe}, [right] = {laterRecipe}}
    local chain = ns.Network.BuildIndex(stock, {byItem = byItem})
    local atDepth, quotedTwo = 1, false
    local previousPrice = ns.Logistics.GetObservedAuctionPrice
    ns.Logistics.GetObservedAuctionPrice = function(itemID, quantity)
        if itemID ~= sharedRaw and itemID ~= lateRaw then return previousPrice(itemID, quantity) end
        if quantity == 2 then quotedTwo = true end
        if quantity > atDepth then return nil, true end
        return {totalCopper = quantity * 10, quantity = quantity, complete = true}, true
    end
    local finishPart = recipe(main, 1715, 220, 100, 1, {reagent(part)})
    local function planPart(reserved)
        return ns.Network.ResolveCraftSupply(chain, final, finishPart, 1, 100, reserved).requirements[part].routes[1]
    end
    local fromStock = assert(planPart())
    assert(quotedTwo and fromStock.sourceKey == bench.key and fromStock.crafts == 1 and fromStock.outputMin == 2,
        "two branches cannot both use the same one-unit auction quote when a stocked specialist can supply the craft")
    local hold = ns.Network.SupplyStockKey(bench.key, "bags", stockedRaw)
    local fallback = assert(planPart({[hold] = 1}))
    assert(fallback.sourceKey == alt.key and #fallback.dependencies == 2
        and fallback.dependencies[1].purchaseRemainder[1].quantity == 1
        and fallback.dependencies[2].purchaseRemainder[1].quantity == 1,
        "when the alternatives are reserved, the preferred route retains both shortages for procurement")
    atDepth = 2
    assert(planPart().sourceKey == alt.key, "the preferred route keeps priority when the combined reagent amount is priced")

    local stockedRight = recipe(bench, 1712, 220, 100, 2, {reagent(stockedRaw)})
    byItem[right][2] = stockedRight
    chain = ns.Network.BuildIndex(stock, {byItem = byItem})
    local finishBoth = recipe(main, 1716, 220, 100, 1, {reagent(left), reagent(right)})
    local function sources(plan)
        assert(plan.requirements[left].routes[1].sourceKey == alt.key)
        return plan.requirements[right].routes[1].sourceKey
    end
    local function peerSource()
        return sources(ns.Network.ResolveCraftSupply(chain, final, finishBoth, 1, 100))
    end
    atDepth = 1
    local preview = ns.Network.ResolveSupply(chain, main.key, {
        {id = left, itemID = left, quantity = 1}, {id = right, itemID = right, quantity = 1},
    }, 100, nil, final)
    assert(peerSource() == bench.key and sources(preview) == bench.key,
        "the second top-level ingredient accounts for the first one's committed demand in preview and queue")
    atDepth = 2
    assert(peerSource() == alt.key, "the second ingredient keeps its preferred crafter with enough market depth")

    local stockedLeft = recipe(bench, 1711, 220, 100, 2, {reagent(stockedRaw)})
    byItem[left], byItem[right] = {earlierRecipe, stockedLeft}, {laterRecipe}
    chain = ns.Network.BuildIndex(stock, {byItem = byItem})
    atDepth = 1
    local reconsidered = ns.Network.ResolveCraftSupply(chain, final, finishBoth, 1, 100)
    assert(reconsidered.requirements[left].routes[1].sourceKey == bench.key
        and reconsidered.requirements[right].routes[1].sourceKey == alt.key
        and reconsidered.requirements[right].routes[1].purchaseRemainder[1].quantity == 1,
        "an earlier branch can use its stocked alternative and leave the market unit for a branch with no alternative")
    local stillShort = ns.Network.ResolveCraftSupply(chain, final, finishBoth, 1, 100, {[hold] = 1})
    assert(stillShort.requirements[left].routes[1].sourceKey == alt.key
        and stillShort.requirements[right].routes[1].sourceKey == alt.key,
        "reconsidering a shortage cannot assume that reserved stock is available")
    atDepth = 2
    assert(peerSource() == alt.key)

    atDepth = 1
    byItem[left], byItem[right] = {earlierRecipe}, {laterRecipe, stockedRight}
    preferredPart.reagents = {reagent(sharedRaw), reagent(right)}
    byItem[part] = {preferredPart}
    chain = ns.Network.BuildIndex(stock, {byItem = byItem})
    local withDirect = assert(planPart())
    assert(withDirect.sourceKey == alt.key and withDirect.dependencies[1].sourceKey == bench.key
        and withDirect.purchaseRemainder[1].itemID == sharedRaw and withDirect.purchaseRemainder[1].quantity == 1,
        "a direct shortage also uses market depth before choosing an intermediate for the same reagent")

    preferredPart.reagents = {reagent(right), reagent(lateRaw)}
    laterRecipe.reagents = {reagent(lateRaw)}
    chain = ns.Network.BuildIndex(stock, {byItem = byItem})
    local withLaterDirect = assert(planPart())
    assert(withLaterDirect.dependencies[1].sourceKey == bench.key and withLaterDirect.purchaseRemainder[1].itemID == lateRaw,
        "the direct input budget does not depend on the reagent's position in a nested craft")
    local finishDirect = recipe(main, 1717, 220, 100, 1, {reagent(right), reagent(lateRaw)})
    local queueDirect = ns.Network.ResolveCraftSupply(chain, final, finishDirect, 1, 100)
    local previewDirect = ns.Network.ResolveSupply(chain, main.key, {
        {id = right, itemID = right, quantity = 1}, {id = lateRaw, itemID = lateRaw, quantity = 1},
    }, 100, nil, final)
    local workbenchDirect = ns.Network.ResolveSupply(chain, main.key, {
        {id = right, itemID = right, quantity = 1}, {id = lateRaw, itemID = lateRaw, quantity = 1},
    }, 100, nil, nil, {localPickups = true})
    for _, result in ipairs({queueDirect, previewDirect, workbenchDirect}) do
        assert(result.requirements[right].routes[1].sourceKey == bench.key and result.requirements[lateRaw].remaining == 1,
            "Account previews, queues and workbench supply budget the direct input even when it follows the intermediate")
    end
    ns.Logistics.GetObservedAuctionPrice = previousPrice
end

assert(loadfile("FluxCraft/NetworkCrafting.lua"))("FluxLogistics", ns)
assert(ns.NetworkCrafting.GetCharacterPriority(alt.key) == 40, "the preference survives reopening the addon with the same save")
assert(ns.NetworkCrafting.GetPriority(bench.key, 220, 16) == 41 and not ns.NetworkCrafting.IsVisible())
assert(ns.NetworkCrafting.IsRecipeVisible(164, 11) and not ns.NetworkCrafting.IsRecipeVisible(164, 13))
assert(ns.NetworkCrafting.SetVisible(true) and ns.NetworkCrafting.IsVisible(), "crafting can be shown again")

data = {byCharacter = {}}
assert(ns.NetworkCrafting.SetPriority(main.key, 333, 5500, 65),
    "a verified current character can save a freshly selected native recipe priority before catalog observation")
assert(ns.NetworkCrafting.GetPriority(main.key, 333, 5500) == 65)

do
    local output, component, raw = 502, 503, 504
    bindings[output], bindings[component], bindings[raw] = 0, 0, 0
    local finished = recipe(main, 60, 164, 100, 1, {{itemID = component, quantity = 2}})
    local intermediate = recipe(alt, 61, 164, 100, 1, {{itemID = raw, quantity = 1}})
    local stocks = {characters = {main, alt}, coverage = {[main.key] = {bags = "live"}}, byItem = {
        [component] = {{characterKey = main.key, location = "bags", status = "live", quantity = 8,
            available = true, transferable = true}},
    }}
    local recipes = {[output] = {finished}}
    data = ns.Network.BuildIndex(stocks, {byItem = recipes})
    crafting = ns.NetworkCrafting
    assert(crafting.SetRecipeVisible(164, 60, true))
    assert(loadfile("FluxCraft/Pricing.lua"))("FluxLogistics", ns)
    local depthRevision, calls, depth, outputAge = 1, 0, "full", 2
    ns.Logistics = {GetAuctionDepthRevision = function() return depthRevision end,
        GetObservedAuctionPrice = function(id, quantity)
            if id == output and depth == "short" then return nil, true end
            if id == component then
                return {totalCopper = 20 + (quantity - 1) * 40, quantity = quantity, complete = true}, true
            end
        end}
    ns.state.db.preferences = {provider = "auctionator", allowFallback = false}
    ns.MarketAdapter = {GetQuote = function(id, _, provider, fallback)
        assert(provider == "auctionator" and fallback == false, "inventory pricing respects market settings")
        calls = calls + 1
        local amount = id == output and 45 or id == raw and 10 or nil
        if amount then return {itemID = id, unit = "item", unitPrice = amount, age = outputAge} end
    end}

    local priced = assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164))
    assert(priced.cheaper == "buy" and priced.buy == 45 and priced.make == 60 and priced.estimated,
        "replacement value charges owned materials and counts actual price tiers")
    assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164) == priced and calls == 1,
        "repaint reuses the same qualified result without another market lookup")
    local route = assert(crafting.Preview(data, data.byItem[output], 1, main.key))
    local projection = assert(crafting.Project(data, data.byItem[output], route, priced))
    assert(route.purchaseCopper == 0 and projection.manufacturingEstimate == 60
        and projection.estimatedProfit == -17.25 and projection.saleAssumptions.cutRate == 0.05 and calls == 1,
        "tooltip counts owned materials and standard auction fees, reusing the matching tile quote")
    local larger = assert(crafting.ComparePurchase(data, data.byItem[output], 3, main.key, 164))
    assert(larger.buy == 135 and larger.make == 220, "quantity changes use deeper prices for all required materials")
    depth, depthRevision = "short", 2
    assert(not crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164),
        "an observed auction shortage does not fall back to a cheaper cached unit price")
    depth, depthRevision, outputAge = "full", 3, nil
    assert(not crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164), "unknown quote age stays neutral")
    outputAge = 2
    local refreshed = assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164, true))
    assert(refreshed.cheaper == "buy", "fresh tooltip pricing sees prices added since the previous paint")

    recipes[component] = {intermediate}
    data = ns.Network.BuildIndex(stocks, {byItem = recipes})
    local subcrafted = assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164))
    assert(subcrafted.cheaper == "make" and subcrafted.make == 20,
        "an unlisted intermediate made on an eligible alt can remove the warning")
    intermediate.reagents = {{itemID = raw + 1, quantity = 1}}
    data = ns.Network.BuildIndex(stocks, {byItem = recipes})
    assert(not crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164),
        "an unpriced eligible ingredient recipe cannot become a buy warning")

    assert(loadfile("FluxCraft/Planner.lua"))("FluxLogistics", ns)
    local quotes = {[output] = {itemID = output, unit = "item", unitPrice = 45, age = 2}}
    local selection = assert(ns.Pricing.CompareAuctionPurchase(60, output, 1, quotes))
    assert(selection.cheaper == "buy" and selection.buy == 45 and selection.make == 60)
    local liveBook = {[output] = {itemID = output, complete = true, commodity = true,
        offers = {{quantity = 1, unitPrice = 10}, {quantity = 1, unitPrice = 70}}}}
    selection = assert(ns.Pricing.CompareAuctionPurchase(100, output, 2, quotes, liveBook))
    assert(selection.cheaper == "buy" and selection.buy == 80 and not selection.estimated)
    assert(not ns.Pricing.CompareAuctionPurchase(180, output, 3, quotes, liveBook), "observed quantity cannot be guessed")
    liveBook[output].complete = false
    assert(not ns.Pricing.CompareAuctionPurchase(120, output, 2, quotes, liveBook), "partial depth stays neutral")
    assert(not ns.Pricing.CompareAuctionPurchase(60, output, 1, quotes, nil, true))
    quotes[output].stale = true
    assert(not ns.Pricing.CompareAuctionPurchase(60, output, 1, quotes))
end

do
    local vial, output = 3371, 1500
    local previousFlux, previousVendor = Flux, FluxVendorAuto
    local terms = {itemID = vial, unit = "item", kind = "vendor", qualified = true, bundleSize = 5, bundlePrice = 18}
    local catalog = {itemID = vial, unit = "item", source = "vendor", estimate = true, bundleSize = 5,
        bundlePrice = 20, unitPrice = 4}
    Flux = {RestockPolicy = {version = 1, GetVendorPriceEstimate = function(id) return id == vial and catalog or nil end}}
    FluxVendorAuto = {GetLogisticsOffer = function(id) return id == vial and terms or nil end}
    ns.MarketAdapter = {GetQuote = function(id)
        return {itemID = id, unit = "item", unitPrice = id == vial and 7 or 12, age = 1}
    end}
    ns.Logistics = nil
    ns.state.db.preferences = {}
    local needed = assert(ns.Network.PurchaseEstimate(vial, 2))
    assert(needed.source == "vendor" and needed.quantity == 5 and needed.copper == 18
        and needed.materialValue == 7.2, "the discounted vendor quote charges five vials and values two")
    terms.exactQuantity = true
    needed = assert(ns.Network.PurchaseEstimate(vial, 1))
    assert(needed.source == "vendor" and needed.quantity == 1 and needed.copper == 4,
        "an exact merchant offer budgets one vial for a one-vial shortage")
    local vialRecipe = recipe(main, 1500, 164, 100, 2, {{itemID = vial, quantity = 2}})
    data = ns.Network.BuildIndex(inventory, {byItem = {[output] = {vialRecipe}}})
    assert(crafting.SetRecipeVisible(164, 1500, true))
    local comparison = assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164))
    assert(comparison.cheaper == "make" and comparison.make == 7.2 and comparison.buy == 12,
        "the red tile comparison uses the discounted replacement value")
    local vialRoute = assert(crafting.Preview(data, data.byItem[output], 1, main.key))
    local vialProjection = assert(crafting.Project(data, data.byItem[output], vialRoute, comparison))
    assert(vialProjection.manufacturingEstimate == 7.2 and vialProjection.saleAssumptions.quantity == 2
        and math.abs(vialProjection.estimatedProfit - 15.6) < 0.001,
        "profit values the guaranteed batch output and avoids charging unused reagents")
    local quote = ns.MarketAdapter.GetQuote
    ns.MarketAdapter.GetQuote = function(id) if id ~= output then return quote(id) end end
    local unpriced = assert(crafting.Project(data, data.byItem[output], vialRoute))
    assert(unpriced.manufacturingEstimate == 7.2 and unpriced.estimatedProfit == nil,
        "a missing sale price does not hide a known crafting cost")
    ns.MarketAdapter.GetQuote = quote

    terms.availableUnits = 5
    needed = assert(ns.Network.PurchaseEstimate(vial, 6))
    assert(needed.source == "auction" and needed.copper == 42,
        "a finite offer cannot cover a larger purchase using remembered terms")
    comparison = assert(crafting.ComparePurchase(data, data.byItem[output], 1, main.key, 164, true))
    assert(comparison.cheaper == "buy" and comparison.make == 14,
        "recursive replacement pricing does not treat the finite merchant stock as unlimited")
    FluxVendorAuto = nil
    needed = assert(ns.Network.PurchaseEstimate(vial, 2))
    assert(needed.source == "vendor" and needed.copper == 20 and needed.materialValue == 8,
        "remembered vendor terms still price offline account previews")
    Flux, FluxVendorAuto = previousFlux, previousVendor
end

do
    local output, material = 1501, 1502
    bindings[output], bindings[material] = 2, 0
    local finished = recipe(alt, 1501, 164, 100, 1, {{itemID = material, quantity = 1}})
    data = ns.Network.BuildIndex(inventory, {byItem = {[output] = {finished}}})
    local item = data.byItem[output]
    assert(crafting.SetRecipeVisible(164, finished.recipeId, true))
    ns.Emit = nil
    ns.state.characterKey, ns.state.build = main.key, 16001
    ns.InventoryAdapter = {Count = function() return 0 end}
    ns.On = function() end
    for _, name in ipairs({"Queue", "Logistics", "Procurement"}) do
        assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns)
    end
    assert(ns.Queue.Initialize({}))
    ns.MarketAdapter = {GetQuote = function(id)
        return {itemID = id, unit = "item", unitPrice = id == output and 2 or 10, age = 1}
    end}
    local book = {itemID = output, complete = true, commodity = true,
        offers = {{quantity = 5, unitPrice = 4}, {quantity = 10, unitPrice = 12}}}
    ns.Logistics.GetObservedAuctionBook = function(id) if id == output then return book end end
    local craftRequests, reject = 0, false
    ns.NetworkOrders.RequestCooldownCraft = function(id, recipeId, from, amount, profession)
        craftRequests = craftRequests + 1
        assert(id == output and recipeId == finished.recipeId and from == alt.key and amount == 5 and profession == 164)
        if reject then return nil, "source-recipe-unavailable" end
        return {id = 123, quantity = amount}
    end
    local function preview(amount)
        return assert(crafting.Preview(data, item, amount, alt.key, nil, {orderPricing = true}))
    end
    local route = preview(10)
    local split = assert(route.purchaseSplit)
    assert(split.buy == 5 and split.make == 5 and split.copper == 20 and split.total == 70,
        "compare complete quantities, including the expensive second tier")
    reject = true
    assert(not crafting.RequestOutput(output, route, 10) and #ns.Queue.GetRequirements() == 0,
        "a rejected craft leg rolls back the new shopping requirement")
    reject = false
    assert(crafting.RequestOutput(output, route, 10).quantity == 5)
    assert(crafting.RequestOutput(output, route, 10).quantity == 5)
    local entries = ns.Queue.GetRequirements()
    local entry = assert(entries[1])
    assert(#entries == 1 and entry.itemID == output and entry.quantity == 5 and entry.job.characterKey == main.key
        and #entry.job.tasks == 0 and entry.requirement.maxUnitPrice == 4 and entry.requirement.maxTotalPrice == 20,
        "the shopping list contains the exact finished amount, for the requesting character")
    ns.Procurement.Publish()
    local alternate = ns.state.db.craftProcurement.rows
    assert(next(alternate) and select(2, next(alternate)).fixedAuctionPrice,
        "the finished item is visible to an alternate buyer under the same cap")
    assert(ns.Queue.Cancel(entry.job.id))

    route = preview(4)
    assert(route.purchaseSplit.buy == 4 and route.purchaseSplit.make == 0)
    local previousRequests = craftRequests
    book.offers[1].unitPrice = 6
    assert(not crafting.RequestOutput(output, route, 4) and #ns.Queue.GetRequirements() == 0,
        "changed prices invalidate the displayed buy route")
    route = preview(4)
    assert(crafting.RequestOutput(output, route, 4) and craftRequests == previousRequests,
        "the buy-only route does not create a craft order")
    assert(ns.Queue.Cancel(ns.Queue.GetRequirements()[1].job.id))

    local mailboxOptions = {mailboxRequest = true, delivery = "storage"}
    local previousSupport = ns.NetworkOrders.SupportsMailboxCraftRequests
    ns.NetworkOrders.SupportsMailboxCraftRequests = nil
    local result, reason = crafting.RequestOutput(output, route, 4, mailboxOptions)
    assert(not result and reason == "source-queue-unavailable" and #ns.Queue.GetRequirements() == 0,
        "mailbox craft requests require a destination-aware order ledger")
    local previousCooldown = ns.NetworkOrders.RequestCooldownCraft
    ns.NetworkOrders.SupportsMailboxCraftRequests = true
    ns.NetworkOrders.RequestCooldownCraft = function(id, recipeId, from, amount, profession, options)
        assert(id == output and recipeId == finished.recipeId and from == alt.key and profession == 164)
        assert(amount == 4 and options == mailboxOptions, "the selected alt receives the full request and storage destination")
        return {id = 124, quantity = amount}
    end
    local mailboxPreview = assert(crafting.Preview(data, item, 4, alt.key, nil, {orderPricing = false}))
    assert(mailboxPreview.orderable and not mailboxPreview.purchaseSplit, "recipe-only mailbox routes remain orderable")
    assert(crafting.RequestOutput(output, route, 4, mailboxOptions).quantity == 4)
    assert(#ns.Queue.GetRequirements() == 0, "a mailbox craft never turns into a finished-item auction purchase")
    ns.NetworkOrders.RequestCooldownCraft = previousCooldown
    ns.NetworkOrders.SupportsMailboxCraftRequests = previousSupport

    book.commodity = false
    book.offers = {{quantity = 3, total = 3}, {quantity = 2, total = 5}, {quantity = 11, total = 9}}
    route = preview(10)
    assert(route.purchaseSplit.buy == 5 and route.purchaseSplit.make == 5 and route.purchaseSplit.copper == 8,
        "legacy optimization uses exact whole-stack baskets and ignores oversized lots")
    assert(crafting.RequestOutput(output, route, 10))
    assert(#ns.Queue.GetRequirements()[1].requirement.auctionLots == 2, "legacy checkout retains the basket")
    book.complete = false
    assert(not preview(10).purchaseSplit, "incomplete depth cannot fall back to an optimistic cached price")
    book.complete, book.commodity = true, true
    book.offers = {{quantity = 5, unitPrice = 4}}
    finished.yield = 2
    local splitBatch = assert(preview(10).purchaseSplit)
    assert(splitBatch.buy == 4 and splitBatch.make == 6 and splitBatch.total == 46,
        "the fifth cheap unit does not replace a whole craft cast")
    book = nil
    local estimate = assert(preview(10).purchaseSplit)
    assert(estimate.estimated and estimate.buy == 10 and estimate.make == 0 and estimate.copper == 20,
        "cached unit prices can choose a buy-only route without implying observed lots")
    bindings[output] = 1
    assert(not crafting.PreviewPurchaseSplit(data, item, finished, 10), "bind-on-pickup outputs cannot route to auction")

    assert(#crafting.Candidates(data, item, alt.key) == 0, "bound outputs keep the normal mail-route restriction")
    local mailboxRecipes, transferable = crafting.MailboxCandidates(data, item, alt.key)
    assert(mailboxRecipes[1] and mailboxRecipes[1].recipeId == finished.recipeId
        and mailboxRecipes[1].characterKey == alt.key and transferable == false,
        "mailbox lists the exact verified alt's bound recipe for native recrafting")

    local previousSnapshot, previousTarget = ns.Network.Snapshot, ns.enchantingTarget
    local previousTrade, previousOrders, previousItems = C_TradeSkillUI, C_CraftingOrders, C_Item
    local previousEvents, previousTimer, previousEnum = EventRegistry, C_Timer, Enum
    local previousFrame, previousLoader = ProfessionsCustomerOrdersFrame, ProfessionsCustomerOrders_LoadUI
    ns.Network.Snapshot = function() return data end
    ns.enchantingTarget = "retail"
    local owned, different = {guid = "Item-owned"}, {guid = "Item-other"}
    local locations = {[owned.guid] = owned, [different.guid] = different}
    local callback, timer, changedCount, picked, recipient = nil, nil, 0
    EventRegistry = {RegisterCallback = function(_, event, handler)
        assert(event == "ProfessionsCustomerOrders.RecraftCategorySelected")
        callback = handler
    end}
    C_Timer = {After = function(delay, handler) assert(delay == 0); timer = handler end}
    Enum = {CraftingOrderType = {Personal = 2}}
    ProfessionsCustomerOrders_LoadUI = function() error("must leave native UI loading to station interaction") end
    C_CraftingOrders = {OpenCustomerCraftingOrders = function() error("must leave native station interaction to the player") end,
        PlaceNewOrder = function() error("must leave native submission to the player") end}
    C_Item = {
        GetItemInfo = previousItems.GetItemInfo,
        GetItemLocation = function(guid) return locations[guid] end,
        DoesItemExist = function(location) return locations[location.guid] == location end,
        GetItemGUID = function(location) return location.guid end,
        GetItemID = function() return output end,
    }
    C_TradeSkillUI = {
        GetOriginalCraftRecipeID = function(guid)
            return guid == owned.guid and finished.recipeId or -1, 123
        end,
        GetRecraftItems = function(recipeID)
            assert(recipeID == nil or recipeID == finished.recipeId)
            return {owned.guid, different.guid}
        end,
    }
    local form = {
        order = {isRecraft = true, orderType = 1},
        IsVisible = function() return true end,
        Init = function(self, order) assert(order.orderType == Enum.CraftingOrderType.Personal); self.order = order end,
        SetRecraftItemGUID = function(self, guid) self.recraftGUID, picked = guid, guid end,
        OrderRecipientTarget = {SetText = function(_, value) recipient = value end},
    }
    ProfessionsCustomerOrdersFrame = {Form = form}
    local recraftTargets = crafting.GetMailboxRecraftTargets(data, output, alt.key)
    assert(#recraftTargets == 1 and recraftTargets[1].guid == owned.guid)
    assert(crafting.StageMailboxRecraft(data, output, alt.key, owned.guid) == alt.mailRecipient)
    assert(not picked and not recipient, "staging alone cannot change or submit a native order")
    form.recraftGUID = different.guid
    callback(); timer()
    assert(not picked, "an existing native draft keeps its item")
    form.recraftGUID = nil
    callback(); timer()
    assert(picked == owned.guid and recipient == alt.mailRecipient and form.order.orderType == Enum.CraftingOrderType.Personal)
    form.recraftGUID, picked = nil, nil
    assert(crafting.StageMailboxRecraft(data, output, alt.key, owned.guid,
        function() changedCount = changedCount + 1 end))
    locations[owned.guid] = nil
    callback(); timer()
    assert(not picked and changedCount == 1, "the native order cannot use an item that left the live owner")
    ns.enchantingTarget = "forever"
    assert(crafting.SupportsMailboxRecraft(), "the coherent native capabilities gate recrafting")
    ns.enchantingTarget, ProfessionsCustomerOrders_LoadUI = "classic", nil
    assert(not crafting.SupportsMailboxRecraft() and #crafting.GetMailboxRecraftTargets(data, output, alt.key) == 0)
    C_TradeSkillUI, C_CraftingOrders, C_Item = previousTrade, previousOrders, previousItems
    EventRegistry, C_Timer, Enum, ProfessionsCustomerOrdersFrame = previousEvents, previousTimer, previousEnum, previousFrame
    ProfessionsCustomerOrders_LoadUI = previousLoader
    ns.Network.Snapshot, ns.enchantingTarget = previousSnapshot, previousTarget
end

do
    local supplies = ns.Network.BuildIndex({characters = {main, alt}, coverage = inventory.coverage, byItem = {
        [300] = {
            {characterKey = alt.key, location = "bank", status = "cached", quantity = 5,
                available = true, transferable = true},
            {characterKey = alt.key, location = "bags", status = "cached", quantity = 4,
                available = true, transferable = true},
            {characterKey = alt.key, location = "mail", status = "cached", quantity = 2, expiresAt = 120,
                transferable = true},
        },
    }}, {byItem = {}})
    local originalKey, visits = ns.Network.SupplyStockKey, 0
    ns.Network.SupplyStockKey = function(...)
        visits = visits + 1
        return originalKey(...)
    end
    local unheld = ns.Network.TransferSources(supplies, 300, main.key, 100, {})
    ns.Network.SupplyStockKey = originalKey
    assert(#unheld == 3 and unheld[1].location == "mail" and unheld[2].quantity == 4 and unheld[3].quantity == 5)
    assert(visits == 0, "an empty supply ledger skips per-source reservation keys")
    local combined = originalKey(alt.key, "bags-bank", 300)
    local bank = originalKey(alt.key, "bank", 300)
    local ownMail = originalKey(alt.key, "mail", 300)
    local held = {[combined] = 4, [bank] = 2}
    local remaining = ns.Network.TransferSources(supplies, 300, main.key, 100, held)
    assert(#remaining == 2 and remaining[1].location == "mail" and remaining[1].quantity == 2
        and remaining[2].location == "bank" and remaining[2].quantity == 3,
        "combined holdings deplete bags before bank and keep mailbox-first source order")
    held[ownMail] = 2
    remaining = ns.Network.TransferSources(supplies, 300, main.key, 100, held)
    assert(#remaining == 1 and remaining[1].location == "bank" and remaining[1].quantity == 3,
        "fully held mail leaves no hole in the transfer list")
    held = setmetatable({}, {__index = function(_, key) if key == bank then return 5 end end})
    remaining = ns.Network.TransferSources(supplies, 300, main.key, 120, held)
    assert(#remaining == 1 and remaining[1].location == "bags" and remaining[1].quantity == 4,
        "provider-backed holds and exact mailbox expiry still apply")
end

print("Network craft priorities, quantity-based shopping splits, and exact delivery passed")
