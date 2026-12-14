local function character(key, faction)
    return {key = key, name = key, faction = faction or "Alliance", realm = "PvP", region = 1,
        client = "forever", scopeVerified = true, mailRecipient = key}
end

local active = character("A")
active.currentlyActive = true
local characters = {active, character("B"), character("C"), character("D"), character("E"), character("F", "Horde")}
local byCharacter = {}
for _, actor in ipairs(characters) do byCharacter[actor.key] = actor end

local function stock(key, location, quantity, status, transferable)
    return {characterKey = key, location = location, quantity = quantity, status = status or "cached",
        available = location ~= "mail" and status ~= "unknown", transferable = transferable ~= false}
end

local cloth, leather = 501, 502
local inventory = {characters = characters, revision = 1, byItem = {
    [cloth] = {stock("A", "bags", 40), stock("B", "bags", 10), stock("C", "bags", 3), stock("C", "bank", 6),
        stock("C", "mail", 3), stock("D", "bags", 5), stock("E", "bags", 30), stock("F", "bags", 99),
        stock("B", "mail", 99, "expected"), stock("D", "bank", 99, "cached", false)},
    [leather] = {stock("A", "bags", 100), stock("A", "bank", 4), stock("A", "mail", 3), stock("B", "bags", 10)},
}}
local changes = 0
local ns = {
    L = {item = "Item #%d"},
    state = {ready = true, db = {}},
    NetworkInventory = {
        GetCurrentActor = function() return active end,
        GetActor = function(key) return byCharacter[key] end,
        Snapshot = function() return inventory end,
    },
    NetworkRecipes = {Snapshot = function() return {} end},
    Emit = function(_, event)
        assert(event == "NETWORK_ORDERS_CHANGED")
        changes = changes + 1
    end,
}
GetServerTime = function() return 500 end
for _, module in ipairs({"Network", "NetworkOrders"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", ns)
end
local orders = ns.NetworkOrders

local sort, allocationSorts = table.sort, 0
table.sort = function(rows, ...)
    local first = rows[1]
    if type(first) == "table" and first.sourceKey and first.pools then
        allocationSorts = allocationSorts + 1
    end
    return sort(rows, ...)
end
local available, pending = orders.GetAccountStockRequest(cloth)
assert(available == 57 and pending == 0, "inactive stock, own carried stock, and unproved transfers do not qualify")
assert(allocationSorts == 0, "reading the available and pending totals skips allocation sorting")
local missing, reason = orders.AdjustAccountStockRequest(cloth, 58)
assert(not missing and reason == "request-stock-limit" and #orders.List() == 0 and changes == 0,
    "a shortage does not partially reserve inventory")

local beforeAllocation = allocationSorts
local result = assert(orders.AdjustAccountStockRequest(cloth, 30))
assert(allocationSorts == beforeAllocation + 1, "an actual request sorts its eligible sources")
table.sort = sort
assert(result.quantity == 30 and result.added == 30 and #result.orders == 5 and changes == 1,
    "the complete allocation is committed together")
local expected = {{"D", "bags-bank", 5}, {"B", "bags-bank", 10}, {"C", "bags-bank", 9}, {"C", "mail", 3},
    {"E", "bags-bank", 3}}
for index, order in ipairs(result.orders) do
    local plan = expected[index]
    assert(order.sourceKey == plan[1] and order.sourceLocation == plan[2] and order.quantity == plan[3]
        and order.requesterKey == active.key, "smallest character first, including their split storage")
end
available, pending = orders.GetAccountStockRequest(cloth)
assert(available == 27 and pending == 30 and orders.GetRequestedAccountStock()[cloth] == 30)
local more = assert(orders.AdjustAccountStockRequest(cloth, 2))
assert(more.quantity == 32 and #more.orders == 1 and more.orders[1].id == result.orders[5].id
    and more.orders[1].quantity == 5, "later clicks use remaining stock and extend the same editable scope")

local world = orders.GetScope(active)
local journal = ns.state.db.networkOrders
local partition = journal.worlds[world]
do
    local savedOrders = partition.orders
    savedOrders.legacyNumber, savedOrders.legacyText, savedOrders.legacyFlag = 9, "stale", false
    partition.revision = partition.revision + 1
    local free, reserved = orders.GetAccountStockRequest(cloth)
    assert(free == 25 and reserved == 32, "availability ignores malformed scalar journal entries")

    savedOrders.legacyStorage = setmetatable({destinationLocation = "old-storage"}, {
        __metatable = false,
        __index = function(_, key)
            if key == "itemID" then error("deprecated storage does not read the item") end
        end,
    })
    partition.revision = partition.revision + 1
    free, reserved = orders.GetAccountStockRequest(cloth)
    assert(free == 25 and reserved == 32, "deprecated metatable-backed rows keep legacy field access order")
    savedOrders.legacyStorage = nil

    local originalHasWarband, warbandChecks = ns.NetworkInventory.HasWarband, 0
    ns.NetworkInventory.HasWarband = function()
        warbandChecks = warbandChecks + 1
        return false
    end
    savedOrders.legacyWarband = {sourceLocation = "warband", status = "complete", itemID = cloth + 1}
    partition.revision = partition.revision + 1
    free, reserved = orders.GetAccountStockRequest(cloth)
    assert(free == 25 and reserved == 32 and warbandChecks > 1,
        "an account preview retains the existing Warband provider reads")
    ns.NetworkInventory.HasWarband = originalHasWarband
    savedOrders.legacyNumber, savedOrders.legacyText, savedOrders.legacyFlag, savedOrders.legacyWarband = nil, nil, nil, nil
    partition.revision = partition.revision + 1
end
local sent = partition.orders[result.orders[1].id]
sent.status, sent.mail = "sent", {state = "in-transit", sentAt = 500, quantity = 5}
local cleared = assert(orders.AdjustAccountStockRequest(cloth, nil, true))
assert(cleared.cleared == 27 and cleared.quantity == 5 and orders.Get(sent.id).status == "sent",
    "clearing account stock keeps an issued delivery")

local bulk = assert(orders.AdjustAccountStockRequest(cloth, 11))
assert(bulk.quantity == 16, "incrementing reserves fresh stock alongside the issued mail")
local reduced = assert(orders.AdjustAccountStockRequest(cloth, -10))
assert(reduced.removed == 10 and reduced.quantity == 6 and reduced.cleared == nil)
reduced = assert(orders.AdjustAccountStockRequest(cloth, -10))
assert(reduced.removed == 1 and reduced.quantity == 5 and orders.Get(sent.id).status == "sent",
    "subtracting past zero cancels editable stock while preserving the issued delivery")

local ownBank = assert(orders.AdjustStockRequest(leather, "A", "bank", 2))
available, pending = orders.GetAccountStockRequest(leather)
assert(available == 15 and pending == 0, "an earlier direct request still limits the source quantity")
local localPlan = assert(orders.AdjustAccountStockRequest(leather, 6))
assert(#localPlan.orders == 3 and localPlan.orders[1].id == ownBank.id and localPlan.orders[1].quantity == 4
    and localPlan.orders[1].localRetrieval and localPlan.orders[2].sourceLocation == "mail"
    and localPlan.orders[2].quantity == 3 and localPlan.orders[2].localRetrieval
    and localPlan.orders[3].sourceKey == "B" and localPlan.orders[3].quantity == 1,
    "local bank and mailbox are independent pickups, and no local bag stock is reserved")
local direct = assert(orders.AdjustStockRequest(leather, "A", "bank", -1))
assert(direct.quantity == 3 and direct.removed == 1 and orders.GetRequestedAccountStock()[leather] == 6,
    "a direct decrease releases the direct portion before touching the pooled reservation")
assert(orders.AdjustStockRequest(leather, "A", "bank", 1))
local clearedLocal = assert(orders.AdjustAccountStockRequest(leather, nil, true))
assert(clearedLocal.cleared == 6 and clearedLocal.quantity == 0 and orders.Get(ownBank.id).quantity == 2
    and orders.Get(ownBank.id).status == "requested",
    "clearing the account portion of a shared local request leaves its direct quantity intact")

assert(orders.GetMailboxStockRequestLimit(cloth, "C") == 12)
assert(orders.AdjustMailboxStockRequest(cloth, "C", 2).quantity == 2)
assert(orders.AdjustMailboxStockRequest(cloth, "C", 10, false, "storage").quantity == 10)
local requested = {}
for _, order in ipairs(orders.GetOpen()) do
    if order.sourceKey == "C" then
        assert(order.mailboxRequest and order.requesterKey == active.key)
        requested[(order.delivery or "bags") .. ":" .. order.sourceLocation] = order.quantity
    end
end
assert(requested["bags:bags-bank"] == 2 and requested["storage:bags-bank"] == 7 and requested["storage:mail"] == 3)
assert(orders.GetRequestedMailboxStock("C")[cloth] == 12
    and orders.GetRequestedMailboxStock("C", "mail")[cloth] == 3,
    "mailbox badges combine pending bag and storage deliveries in the selected scope")
assert(orders.GetMailboxStockRequestLimit(cloth, "C") == 0)
local _, reservedReason = orders.AdjustMailboxStockRequest(cloth, "C", 1)
assert(reservedReason == "request-stock-limit")
local _, missingStock = orders.AdjustMailboxStockRequest(599, "C", 1)
local _, otherWorld = orders.AdjustMailboxStockRequest(cloth, "F", 1)
assert(missingStock == "request-stock-unavailable" and otherWorld == "source-unavailable",
    "zero stock on a world-verified alt is not reported as a realm or faction mismatch")
local _, directMissing = orders.AdjustStockRequest(599, "C", "bags", 1)
local _, accountMissing = orders.AdjustAccountStockRequest(599, 1)
assert(directMissing == "request-stock-unavailable" and accountMissing == "request-stock-unavailable",
    "the regular and account stock actions report zero stock separately from an invalid source")
assert(orders.AdjustMailboxStockRequest(cloth, "C", nil, true).quantity == 12)
assert(not orders.GetRequestedMailboxStock("C")[cloth], "cleared requests no longer have a mailbox badge")
assert(orders.GetMailboxStockRequestLimit(cloth, "C") == 12 and orders.Get(sent.id).status == "sent")
assert(orders.GetMailboxStockRequestLimit(cloth, "C", "bags") == 3)
assert(orders.GetMailboxStockRequestLimit(cloth, "C", "bank") == 6)
assert(orders.GetMailboxStockRequestLimit(cloth, "C", "mail") == 3)
assert(orders.AdjustMailboxStockRequest(cloth, "C", 1, false, "storage", "bank").quantity == 1)
assert(orders.GetRequestedMailboxStock("C", "bank")[cloth] == 1
    and not orders.GetRequestedMailboxStock("C", "bags")[cloth]
    and not orders.GetRequestedMailboxStock("C", "mail")[cloth],
    "a request from a specific location appears on that location's mailbox badge")
for _, order in ipairs(orders.GetOpen()) do
    if order.sourceKey == "C" then assert(order.sourceLocation == "bank" and order.delivery == "storage") end
end
assert(orders.AdjustMailboxStockRequest(cloth, "C", nil, true).quantity == 1)

local availableFromSentDonor = math.max(0, 5 - orders.GetRequestedSourceCount(cloth, "D", "bags"))
assert(orders.GetAccountStockRequest(cloth, "bags") == 43 + availableFromSentDonor)
assert(orders.GetAccountStockRequest(cloth, "bank") == 6)
assert(orders.GetAccountStockRequest(cloth, "mail") == 3)
local _, filteredShortage = orders.AdjustAccountStockRequest(cloth, 7, false, "bank")
assert(filteredShortage == "request-stock-limit", "account Bank cannot borrow stock from Bags")
local filteredBags = assert(orders.AdjustAccountStockRequest(cloth, 2, false, "bags")).orders[1]
local filteredBank = assert(orders.AdjustAccountStockRequest(cloth, 2, false, "bank")).orders[1]
assert(filteredBags.sourceKey == "C" and filteredBags.sourceLocation == "bags")
assert(filteredBank.sourceKey == "C" and filteredBank.sourceLocation == "bank")
local ordinary = assert(orders.AdjustStockRequest(cloth, "C", "bags-bank", 1))
assert(ordinary.sourceLocation == "bags-bank" and orders.Get(filteredBags.id).sourceLocation == "bags"
    and orders.Get(filteredBank.id).sourceLocation == "bank", "a later combined order preserves exact account requests")
local clearedBank = assert(orders.AdjustAccountStockRequest(cloth, nil, true, "bank"))
local _, pendingBags = orders.GetAccountStockRequest(cloth, "bags")
assert(clearedBank.quantity == 0 and clearedBank.cleared == 2 and pendingBags == 2
    and orders.Get(filteredBags.id).status == "requested" and orders.Get(ordinary.id).status == "requested",
    "clearing Account Bank leaves Account Bags and ordinary requests intact")

assert(orders.AdjustMailboxStockRequest(cloth, "C", 1, false, "storage", "bank").quantity == 1)
assert(orders.AdjustMailboxStockRequest(cloth, "C", 1, false, "storage", "mail").quantity == 1)
assert(orders.AdjustMailboxStockRequest(cloth, "E", 1, false, "storage", "bags").quantity == 1)
assert(orders.AdjustMailboxStockRequest(cloth, "C", 1, false, "storage").quantity == 1)
local filteredMail = assert(orders.AdjustAccountStockRequest(cloth, 1, false, "mail")).orders[1]
assert(filteredMail.sourceLocation == "mail" and filteredMail.delivery == nil and filteredMail.quantity == 1,
    "account inventory orders cannot extend a storage delivery for the same source and location")
assert(orders.ClearMailboxStorageRequest(cloth, nil, "bank").quantity == 1)
assert(orders.ClearMailboxStorageRequest(cloth, "C").quantity == 2)
assert(orders.ClearMailboxStorageRequest(cloth).quantity == 1)
assert(orders.Get(ordinary.id).status == "requested" and orders.Get(filteredMail.id).status == "requested",
    "clearing editable storage requests leaves ordinary shipments and scoped account requests intact")

assert(orders.GetAccountStockRequest(cloth, "warband") == 0)
local _, invalidLocation = orders.AdjustAccountStockRequest(cloth, nil, true, "equipment")
assert(invalidLocation == "invalid-location" and orders.Get(filteredBags.id).status == "requested",
    "a display-only location cannot clear the whole account request")

local revision = orders.GetRevision()
journal.serial = 0
local blocked, why = orders.AdjustAccountStockRequest(leather, 6)
assert(not blocked and why == "saved-unavailable" and orders.Get(ownBank.id).quantity == 2
    and orders.GetRevision() == revision and not orders.GetRequestedAccountStock()[leather],
    "a failed new-order reservation leaves earlier proposed edits untouched")

do
    ns.state.db = {}
    local clock, timers, refreshes = 1000, {}, 0
    GetServerTime = function() return clock end
    C_Timer = {After = function(delay, callback) timers[#timers + 1] = {clock + delay, callback} end}
    ns.NetworkUI = {RefreshPendingCharacterAction = function() refreshes = refreshes + 1 end}
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", ns)
    local followup = ns.NetworkFollowup
    local first = assert(orders.AdjustStockRequest(cloth, "B", "bags", 2))
    assert(followup.GetAction().expiresAt == 1030 and timers[1][1] == 1030)
    clock = 1025
    assert(orders.AdjustAccountStockRequest(leather, 2, false, "bags"))
    local actions = followup.GetActions()
    assert(#actions == 2 and actions[1].expiresAt == 1055 and actions[2].expiresAt == 1055,
        "adding to any request gives the whole stock list the same new reminder deadline")
    clock = 1030
    timers[1][2]()
    assert(refreshes == 0 and #followup.GetActions() == 2, "the previous timer leaves both reminders active")
    clock = 1055
    timers[2][2]()
    assert(refreshes == 1 and #followup.GetActions() == 0, "expiry hides only the Pending reminders")
    assert(orders.Get(first.id).status == "requested" and orders.GetRequestedStock("B", "bags")[cloth] == 2
        and orders.GetRequestedAccountStock()[leather] == 2, "both requested quantities survive reminder expiry")
    clock = 1057
    assert(orders.AdjustStockRequest(cloth, "B", "bags", 1))
    actions = followup.GetActions()
    assert(#actions == 2 and actions[1].expiresAt == 1087 and actions[2].expiresAt == 1087,
        "increasing an existing request brings the entire list back")
    clock = 1060
    assert(orders.AdjustAccountStockRequest(leather, -1))
    actions = followup.GetActions()
    assert(#actions == 2 and actions[1].expiresAt == 1087 and actions[2].expiresAt == 1087,
        "reducing a request leaves the deadline unchanged")
end

do
    ns.state.db = {}
    local clock, timers, refreshes = 2000, {}, 0
    GetServerTime = function() return clock end
    C_Timer = {After = function(delay, callback) timers[#timers + 1] = {clock + delay, callback} end}
    ns.NetworkUI.RefreshPendingCharacterAction = function() refreshes = refreshes + 1 end
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", ns)
    local followup = ns.NetworkFollowup
    local localBank = assert(orders.AdjustStockRequest(leather, "A", "bank", 2))
    local first = assert(followup.GetAction())
    assert(first.phase == "retrieve-bank" and first.expiresAt == 2030 and timers[1][1] == 2030,
        "an own-bank request has a Pending reminder deadline")
    clock = 2025
    assert(orders.AdjustStockRequest(cloth, "B", "bags", 1))
    first = assert(followup.GetAction())
    assert(first.orderID == localBank.id and first.expiresAt == 2055 and timers[2][1] == 2055,
        "adding a remote item extends the own-bank reminder")
    clock = 2030
    timers[1][2]()
    assert(refreshes == 0 and followup.GetAction().orderID == localBank.id)
    clock = 2055
    timers[2][2]()
    assert(refreshes == 1 and not followup.GetAction() and not followup.Click(first))
    assert(orders.Get(localBank.id).status == "requested" and orders.GetRequestedStock("A", "bank")[leather] == 2,
        "hiding the own-bank reminder preserves the request")
    clock = 2057
    assert(orders.AdjustStockRequest(leather, "A", "bank", 1))
    first = assert(followup.GetAction())
    assert(first.quantity == 3 and first.expiresAt == 2087,
        "adding to an expired local reminder brings it back with the original requested quantity")
end

do
    ns.state.db = {}
    local clock = 3000
    GetServerTime = function() return clock end
    C_Timer = nil
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", ns)
    local followup = ns.NetworkFollowup
    local first = assert(orders.AdjustStockRequest(cloth, "B", "bags", 4))
    local journal = ns.state.db.networkOrders
    local _, partition = next(journal.worlds)
    local partial = partition.orders[first.id]
    partial.status, partial.readyAt, partial.receivedQuantity = "ready", 3001, 2
    partial.mail = {state = "collected", quantity = 2, collectedAt = 3005}
    clock = 3005
    local action = assert(followup.GetAction())
    assert(action.quantity == 2, "the reminder shows only the unfulfilled part")

    clock = 3036
    assert(not followup.GetAction(), "the old reminder expires")
    assert(orders.GetRequestedStock("B", "bags")[cloth] == 2, "expiry preserves the unfulfilled quantity")
    assert(orders.AdjustStockRequest(leather, "B", "bags", 1))
    local actions = followup.GetActions()
    assert(#actions == 2 and actions[1].orderID == first.id and actions[1].quantity == 2
        and actions[1].expiresAt == 3066 and actions[2].expiresAt == 3066,
        "new stock requests also refresh reminders for partially fulfilled orders")

    clock = 3066
    local revision = orders.GetRevision()
    assert(#followup.GetActions() == 0 and orders.GetRevision() == revision)
    assert(orders.GetRequestedStock("B", "bags")[cloth] == 2
        and orders.GetRequestedStock("B", "bags")[leather] == 1
        and orders.Get(first.id).mail.state == "collected",
        "the shared expiry changes neither request quantities nor the retained mail receipt")
end

print("Account stock requests reserve exact quantities and retain them after Pending reminders expire")
