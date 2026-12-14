local now, tick, generation = 100, 1, 1
local reliable, ready, mailboxLive = true, true, false
local source, providerKey = "builtin", "Mario-Super-Realm"
local currentRecord, observed = nil, {}

GetServerTime = function() return now end
GetTime = function() return tick end
GetCurrentRegion = function() return 3 end
GetBuildInfo = function() return "fixture", "1", "date", 16001 end
GetNormalizedRealmName = function() return "Realm" end
UnitName = function(unit) assert(unit == "player"); return "Mario", "Super" end
UnitFactionGroup = function() return "Alliance" end
UnitClass = function() return "Mage", "MAGE", 8 end

local function stock(id, quantity, expires)
    return {itemID = id, itemCount = quantity, expirationTime = expires, itemLink = "item:" .. id}
end

local current = {details = {character = "Mario-Super", realmNormalized = "Realm", goldRuleset = "PvE"},
    bags = {[0] = {stock(101, 3), stock(101, 2)}},
    bank = {legacy = {stock(101, 100)}},
    bankTabs = {{slots = {stock(101, 4)}}},
    mail = {stock(101, 2, 125), stock(101, 4, 99), stock(102, 9, 180), stock(103, 5, 160)}}
current.mail[3].auctionDelivery = true
local alt = {details = {character = "Trisha-Super", realmNormalized = "Realm", goldRuleset = "PvP",
    faction = "Horde", className = "WARLOCK", race = "Orc", sex = 3},
    bags = {[0] = {[3] = stock(101, 6)}}, bank = {}, mail = {stock(101, 8, 130)}}
local olderAltAlias = {details = alt.details, bags = {[0] = {stock(101, 80)}}}
local oldUnknownAlt = {details = {character = "Trisha-Other", realmNormalized = "Realm"},
    bags = {}, bank = {}, mail = {}}
local hidden = {details = {character = "Suni-Super", realmNormalized = "Realm", goldRuleset = "PvP",
    show = {inventory = false}}, bags = {[0] = {stock(101, 1000)}}}
local keys = {"Trisha Super-PvP", "Trisha-Other-Realm", "Trisha-Super-Realm", "Suni-Super-Realm"}
local records = {['Trisha-Super-Realm'] = olderAltAlias, ['Trisha Super-PvP'] = alt,
    ['Trisha-Other-Realm'] = oldUnknownAlt, ['Suni-Super-Realm'] = hidden}
currentRecord = current
local guildKey = "Browse Fixtures-Realm"
current.details.guild, alt.details.guild = guildKey, guildKey
current.equipped = {[1] = stock(201, 1)}
current.auctions = {stock(202, 3)}
alt.void = {{stock(203, 4)}}
current.bags[0][1].quality, current.bags[0][1].iconTexture = 3, 12345
current.bankTabs[1].size = 12
FluxUIInventoryDB = {SyndicatorSync = {Version = 1, capacities = {
    [providerKey] = {[0] = 16},
    ["Trisha Super-PvP"] = {[0] = 20},
    ["Trisha-Super-Realm"] = {[0] = 99},
}}}
local warbandSupported, warbandReads = true, 0
Flux = {PlayerName = {UsesRegionalUniqueNames = function() return true end}, Inventory = {
    GetSource = function() return source end,
    IsReady = function() return ready end,
    IsReliable = function() return reliable end,
    HasWarband = function() return warbandSupported end,
    GetSnapshotGeneration = function() return generation end,
    Store = {
        GetCurrentCharacterName = function() return providerKey end,
        GetAllCharacters = function() return keys end,
        GetCharacter = function(key) if key == providerKey then return currentRecord end; return records[key] end,
        GetGuild = function(key)
            assert(key == guildKey)
            return {bank = {{slots = {stock(204, 8)}}, {isViewable = false, slots = {stock(205, 9)}}}}
        end,
        GetWarband = function()
            warbandReads = warbandReads + 1
            return {bank = {{size = 50, slots = {stock(101, 7)}}}}
        end,
    },
    Bank = {IsLive = function() return false end},
    Mail = {HasObservedInbox = function() return mailboxLive end,
        GetObservedCount = function(id) return observed[id], id == 103 and 5 or nil end},
    Ledger = {GetCurrentRuleset = function() return "PvE" end},
}}

local onStorageChange
local FC = {target = "forever", On = function(_, event, handler)
    if event == "MAIL_STORAGE_STOCK_CHANGED" then onStorageChange = handler end
end}
assert(loadfile("FluxCraft/NetworkInventory.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Network.lua"))("FluxLogistics", FC)
local network = FC.NetworkInventory
local function accountSlots(snapshot)
    return FC.Network.GetAccountFreeSlots(FC.Network.BuildIndex(snapshot, {}))
end
local actor = assert(network.GetCurrentActor())
assert(actor.key == "mario-super-pve" and actor.providerKey == providerKey and actor.name == "Mario Super"
    and actor.realm == "PvE" and actor.region == 3 and actor.interface == 16001 and actor.faction == "Alliance"
    and actor.class == "MAGE" and actor.scopeVerified and actor.mailRecipient == "Mario Super")
local trisha = assert(network.GetActor("trisha-super-pvp"))
assert(trisha.providerKey == "Trisha Super-PvP" and trisha.name == "Trisha Super" and trisha.faction == "Horde"
    and trisha.race == "Orc" and trisha.sex == 3)
assert(not network.GetActor("trisha-other-realm").scopeVerified and network.GetActor("trisha") == nil)

local function row(snapshot, itemID, characterKey, location, status)
    for _, entry in ipairs(snapshot.byItem[itemID] or {}) do
        if entry.characterKey == characterKey and entry.location == location and entry.status == status then return entry end
    end
end

local snapshot = network.Snapshot()
assert(snapshot == network.Snapshot() and snapshot.provider == "builtin" and snapshot.ready)
local browseRows, guildRows = {}, 0
for _, entry in ipairs(snapshot.observedBrowseRows) do
    browseRows[entry.itemID] = entry
    if entry.location == "guild" then guildRows = guildRows + 1 end
    assert(not snapshot.byItem[entry.itemID], "view-only sources must stay out of requestable stock")
end
assert(browseRows[201].location == "equipped" and browseRows[202].location == "auctions"
    and browseRows[203].location == "void")
assert(guildRows == 1 and browseRows[204].quantity == 8 and browseRows[204].members[actor.key]
    and browseRows[204].members["trisha-super-pvp"] and not browseRows[205],
    "observed shared guild tabs are counted once and respect guild membership and tab visibility")
assert(keys[1] == "Trisha Super-PvP" and keys[2] == "Trisha-Other-Realm", "provider roster must stay unmodified")
assert(snapshot.availableTotals[101] == 22 and snapshot.availableTotals[102] == nil and snapshot.byItem[999] == nil)
assert(row(snapshot, 101, actor.key, "bags", "live").quantity == 5)
assert(row(snapshot, 101, actor.key, "bags", "live").quality == 3 and row(snapshot, 101, actor.key, "bags", "live").icon == 12345,
    "provider quality and icons must survive slot aggregation")
assert(row(snapshot, 101, actor.key, "bank", "cached").quantity == 4, "migrated bank tabs must replace legacy slots")
assert(row(snapshot, 101, trisha.key, "bags", "cached").quantity == 6, "aliases must not duplicate alternate stock")
assert(row(snapshot, 101, nil, "warband", "cached").quantity == 7, "shared bank must only be counted once")
assert(row(snapshot, 101, actor.key, "mail", "cached").quantity == 2,
    "the built-in store keeps unexpired cached attachments visible before the first inbox observation")
assert(row(snapshot, 101, actor.key, "mail", "expired").quantity == 4)
assert(row(snapshot, 101, trisha.key, "mail", "cached").available == false)
assert(row(snapshot, 102, actor.key, "mail", "expected").available == false)
assert(row(snapshot, 103, actor.key, "mail", "unknown").available == false,
    "an explicitly pending count is never promoted to cached mail")
assert(snapshot.coverage[trisha.key].bank == "unknown")
assert(snapshot.freeSlots[actor.key].bags == 14 and snapshot.freeSlots[actor.key].bank == 11
    and snapshot.freeSlots[trisha.key].bags == 19 and snapshot.freeSlots[trisha.key].bank == nil
    and snapshot.warbandFreeSlots == 49, "capacities follow the slot map and the chosen character record, including cached banks")
assert(snapshot.freeSlots["suni-super-pvp"] == nil, "provider-hidden storage must stay hidden")
local builtinSlots = accountSlots(snapshot)
assert(builtinSlots.bags == 33 and builtinSlots.bank == 11 and builtinSlots.total == 44
    and builtinSlots.bagsPartial and builtinSlots.bankPartial and builtinSlots.partial,
    "native totals include distinct alts across rulesets and mark unread storage without counting shared or hidden slots")

do
    FC.MailStorage = {
        Characters = function()
            return {{key = "player-1", name = "Mario Super", networkRealm = "PvE"},
                {key = "player-2", name = "Mina Super", networkRealm = "PvE"}}
        end,
        Inventory = function()
            return {{owner = "player-1", itemID = 101, count = 2, link = "item:101", expiresAt = 125},
                {owner = "player-2", itemID = 109, count = 4, link = "item:109", expiresAt = 180},
                {owner = "player-2", itemID = 110, count = 1, link = "item:110", expiresAt = 99}}
        end,
    }
    onStorageChange()
    local tracked = network.Snapshot()
    local trackedCount = 0
    for _, entry in ipairs(tracked.byItem[101]) do
        if entry.characterKey == actor.key and entry.location == "mail" and entry.status == "cached" then
            trackedCount = trackedCount + entry.quantity
        end
    end
    assert(trackedCount == 2 and row(tracked, 101, actor.key, "mail", "cached").mailStorage,
        "a provider cache and the storage manifest count each physical attachment once")
    assert(network.GetActor("mina-super-pve").scopeVerified
        and row(tracked, 109, "mina-super-pve", "mail", "cached").quantity == 4 and tracked.byItem[110] == nil,
        "storage adds verified offline characters and omits expired stock even with no provider cache")
    assert(network.GetActorByStorageOwner("player-2") == network.GetActor("mina-super-pve")
        and not network.GetActorByStorageOwner("unknown"), "a verified storage-only owner maps to the existing order actor")
    FC.NetworkOrders = {SameWorld = function(first, second)
        return first.client == second.client and first.realm == second.realm and first.region == second.region
    end}
    local data = FC.Network.BuildIndex(tracked, {})
    local planned = FC.Network.ResolveSupply(data, actor.key, {{id = 1, itemID = 109, quantity = 4, stockOnly = true}}, now)
    assert(planned.requirements[1].covered == 4 and planned.requirements[1].routes[1].sourceLocation == "mail",
        "the crafting planner can reserve materials from a verified offline storage owner")
    FC.MailStorage, FC.NetworkOrders = nil, nil
    onStorageChange()
end

do
    local sync = FluxUIInventoryDB.SyndicatorSync
    local sameBank, sameTabs, altBank = current.bank, current.bankTabs, alt.bank
    local function emptySlots(count)
        local slots = {}
        for index = 1, count do slots[index] = {} end
        return slots
    end
    current.bankTabs = nil
    current.bank = {[-1] = {stock(105, 2)}, [6] = {}, [-3] = {}, [7] = {stock(106, 1)}}
    alt.bank = {[-1] = {}, [6] = {}}
    sync.active, sync.constants = false, {AllBagIndexes = {0}, AllBankIndexes = {-1, 6, -3, 7}}
    sync.data = {Version = 2, Characters = {
        [providerKey] = {bank = {[3] = emptySlots(8)}},
        [trisha.providerKey] = {bank = {[2] = emptySlots(16)}},
    }}
    sync.capacities[providerKey][6] = 12
    NUM_BANKGENERIC_SLOTS = 28
    Flux.Inventory.Containers = {
        GetBankMainContainerID = function() return -1 end,
        GetOpenBankScanNumSlots = function() error("a fallback scan range is not slot evidence") end,
    }
    generation = generation + 1
    local capacities = network.Snapshot().freeSlots
    assert(capacities[actor.key].bank == 47 and capacities[actor.key].bankPartial,
        "a sparse unknown bag must not erase measured, imported reagent and fixed legacy bank capacities")
    assert(capacities[trisha.key].bank == 44 and not capacities[trisha.key].bankPartial,
        "an empty cached alt bank counts the archived bag capacity using its exact owner and container ID")

    local bankLive = Flux.Inventory.Bank.IsLive
    Flux.Inventory.Bank.IsLive = function() return true end
    Flux.Inventory.Containers.IsBankReadable = function() return true end
    Flux.Inventory.Containers.GetCharacterBankIDs = function() return {-1, 6, -3, 7} end
    Flux.Container = {GetNumSlots = function(bag) return ({[-1] = 0, [6] = 0, [-3] = 8, [7] = 4})[bag] end}
    generation = generation + 1
    capacities = network.Snapshot().freeSlots
    assert(capacities[actor.key].bank == 38 and not capacities[actor.key].bankPartial,
        "live bank numbers override an outdated size for a removed bag and resolve an unknown one")

    Flux.Inventory.Bank.IsLive = bankLive
    NUM_BANKGENERIC_SLOTS, Flux.Inventory.Containers, Flux.Container = nil, nil, nil
    sync.active, sync.constants, sync.data, sync.capacities[providerKey][6] = nil, nil, nil, nil
    current.bank, current.bankTabs, alt.bank = sameBank, sameTabs, altBank
end

mailboxLive, observed[101], observed[103] = true, 2, 0
generation = generation + 1
snapshot = network.Snapshot()
assert(snapshot.availableTotals[101] == 24 and row(snapshot, 101, actor.key, "mail", "live").expiresAt == 125)
assert(snapshot.coverage[actor.key].mail == "live" and not row(snapshot, 103, actor.key, "mail", "live"),
    "known zero and unqualified positive mail cannot become available")
assert(not row(snapshot, 103, actor.key, "mail", "cached"), "a verified empty result overrides saved attachments")
now = 125
assert(network.Snapshot().availableTotals[101] == 22, "the cache stops counting mail at its expiry")

local newCurrent = {details = {character = "Mario Super", realmNormalized = "PvE"},
    bags = {[0] = {{}, stock(101, 1), {}}, [1] = {stock(101, 5), {}}}, bank = {}, mail = {}}
source, providerKey, currentRecord = "syndicator", "Mario Super-PvE", newCurrent
assert(network.GetCurrentActor().key == actor.key, "provider changes must not orphan exact-character orders")
snapshot = network.Snapshot()
assert(snapshot.provider == "syndicator" and row(snapshot, 101, actor.key, "bags", "live").quantity == 6
    and snapshot.freeSlots[actor.key].bags == 3, "dense Syndicator slots retain their vacancy count without a capacity cache")
do
    local bags, bank, ownBank = alt.bags, alt.bank, newCurrent.bank
    alt.bags = {{{}, stock(101, 6), {}}}
    alt.bank = {{{}, {}}}
    newCurrent.bank = {{stock(111, 1)}}
    generation = generation + 1
    local slots = accountSlots(network.Snapshot())
    assert(slots.bags == 5 and slots.bank == 2 and slots.total == 7 and slots.partial,
        "Syndicator counts vacant positions in all known containers and preserves a fully occupied bank")
    alt.bags, alt.bank, newCurrent.bank = bags, bank, ownBank
    generation = generation + 1
end
reliable = false
assert(row(network.Snapshot(), 101, actor.key, "bags", "cached").quantity == 6)
currentRecord = {details = newCurrent.details, bags = {[0] = {stock(101, 10)}}}
generation = generation + 1
assert(row(network.Snapshot(), 101, actor.key, "bags", "cached").quantity == 10, "generation can replace provider records")

-- Forever saves can retain old -Forever exports alongside both modern
-- spellings and genuine resolved characters in distinct rulesets.
local legacyMario = "Mario-Super-Forever"
local legacyTrisha = "Trisha-Super-Forever"
local provedPvE = "Trisha Super-PvE"
local stalePvE = "Trisha-Super-PvE"
for _, key in ipairs({legacyMario, legacyTrisha, provedPvE, stalePvE}) do keys[#keys + 1] = key end
records[legacyMario] = {details = {character = "Mario-Super", realmNormalized = "Forever", faction = "Alliance", className = "MAGE"},
    bags = {[0] = {stock(104, 99)}}}
records[legacyTrisha] = {details = {character = "Trisha-Super", realmNormalized = "Forever", faction = "Horde"},
    bags = {[0] = {stock(105, 11)}}}
records[provedPvE] = {details = {character = "Trisha", realmNormalized = "PvP", faction = "Horde"},
    bags = {[0] = {stock(106, 5)}}}
records[stalePvE] = {details = records[provedPvE].details, bags = {[0] = {stock(106, 50)}}}
tick = tick + 10
snapshot = network.Snapshot()
assert(network.GetActorByProviderKey(legacyMario).key == actor.key and network.GetActor("mario-super-forever") == nil
    and not snapshot.byItem[104], "confirmed legacy alias must not copy its stale stock")
assert(network.GetActorByProviderKey(provedPvE).key == "trisha-super-pve"
    and network.GetActorByProviderKey(stalePvE).key == "trisha-super-pve"
    and network.GetActor("trisha-super-pvp").key ~= network.GetActorByProviderKey(provedPvE).key
    and snapshot.availableTotals[106] == 5, "exact source keys retain separate rulesets and prefer the modern spellings")
assert(not network.GetActorByProviderKey(legacyTrisha).scopeVerified
    and row(snapshot, 105, "trisha-super-forever", "bags", "unknown").quantity == 11
    and not snapshot.availableTotals[105] and network.GetActorByProviderKey("Trisha") == nil,
    "an ambiguous exact full name is visible as a hint and cannot duplicate verified stock")

local inv = Flux.Inventory
local bankOpen, changeGeneration = false, false
reliable = true
inv.IsBankLive = function() return bankOpen end
inv.Containers = {IsBankReadable = function() return bankOpen end, GetCharacterBankIDs = function() return {6} end}
inv.GetCount = function(id, opts)
    assert(id == 101 and not opts.mail and not opts.equipped)
    if changeGeneration then generation = generation + 1 end
    if opts.bags then assert(not opts.bank and not opts.warband); return 6 end
    if opts.bank then assert(not opts.warband); return 0 end
    assert(opts.warband)
    return 7
end
assert(network.GetLiveLocationCount(actor.key, "bags", 101) == 6)
assert(not network.GetLiveLocationCount(actor.key, "bank", 101) and not network.GetLiveLocationCount(trisha.key, "bags", 101))
bankOpen = true
assert(network.GetLiveLocationCount(actor.key, "bank", 101) == 0 and not network.GetLiveLocationCount(actor.key, "warband", 101))
inv.Containers.GetWarbandBankIDs = function() return {13} end
assert(network.GetLiveLocationCount(actor.key, "warband", 101) == 7 and network.Snapshot().warbandCoverage == "live")
local pending = {sourceKey = actor.key, itemID = 101, sourceLocation = "bank"}
assert(network.GetRequestSupplyLocation(pending, 6) == "bags")
currentRecord.bank = {[6] = {stock(101, 12)}}
generation = generation + 1
assert(network.GetRequestSupplyLocation(pending, 9) == "bank")
pending.sourceLocation = "bags-bank"
assert(network.GetRequestSupplyLocation(pending, 6) == "bags" and network.GetRequestSupplyLocation(pending, 9) == "bank",
    "a pooled request uses carried stock before asking the sender to go to the bank")
currentRecord.bank = nil
generation = generation + 1
assert(network.GetRequestSupplyLocation(pending, 12) == "bags", "an alt's pooled order cannot pull from shared Warband stock")
pending.sourceLocation = "bags"
assert(network.GetRequestSupplyLocation(pending, 12) == "warband", "shared stock is separate from the source character's bank")
local supported, reads = network.Snapshot(), warbandReads
warbandSupported = false
local unsupported = network.Snapshot()
assert(not network.HasWarband() and not unsupported.warbandSupported and unsupported.warbandCoverage == nil
    and unsupported.availableTotals[101] == supported.availableTotals[101] - 7 and unsupported.warbandFreeSlots == nil
    and warbandReads == reads,
    "stale shared data is neither read nor counted on a client without Warband Bank")
pending.sourceLocation = "warband"
assert(network.GetLiveLocationCount(actor.key, "warband", 101) == nil
    and network.GetRequestSupplyLocation(pending, 12) == "bags" and warbandReads == reads)
warbandSupported = true
assert(network.Snapshot().warbandSupported and network.Snapshot().warbandCoverage == "live")
pending.sourceLocation = "mail"
reliable = false
assert(network.GetRequestSupplyLocation(pending, 9) == "mail", "reported mailbox origin remains a gathering step")
reliable = true
changeGeneration = true
assert(network.GetLiveLocationCount(actor.key, "bank", 101) == nil, "an observation changing during the query cannot confirm a deposit")

local directReads = 0
Syndicator = {API = {IsReady = function() return true end,
    GetCurrentCharacter = function() return providerKey end,
    GetAllCharacters = function() directReads = directReads + 1; return {} end,
    GetCharacter = function() return {details = newCurrent.details, bags = {[0] = {stock(101, 2)}}} end}}
ready = false
assert(not network.Snapshot().ready and directReads == 0, "FluxUI remains the authority during a source handoff")
Flux = nil
RegionalUniqueNamesEnabled = function() return true end
snapshot = network.Snapshot()
assert(snapshot.ready and snapshot.provider == "syndicator" and directReads == 1
    and row(snapshot, 101, actor.key, "bags", "cached").quantity == 2)

RegionalUniqueNamesEnabled = nil
providerKey = "Mario-Stormrage"
Syndicator.API.GetCharacter = function() return {details = {character = "Mario", realmNormalized = "Stormrage"}} end
FC.enchantingTarget, FC.target = "retail", "unsupported"
GetBuildInfo = function() return "fixture", "2", "date", 120105 end
actor = assert(network.GetCurrentActor())
assert(actor.key == "mario-stormrage" and actor.client == "retail" and actor.interface == 120105
    and actor.mailRecipient == "Mario-Stormrage")

local inbox, shown = {
    {subject = "Cloth", cod = 0, attachments = {{101, 6}, {102, 7}}},
    {subject = "More cloth", cod = 0, attachments = {{101, 3}}},
    {subject = "Auction", cod = 0, attachments = {{102, 14}, {101, 2}}},
    {subject = "COD", cod = 10, attachments = {{101, 1}}},
    {subject = "FL-NET-4-2", cod = 0, attachments = {{101, 1}}},
    {subject = "FL-DE-4", cod = 0, attachments = {{101, 1}}},
    {subject = "Expired", cod = 0, days = 0, attachments = {{101, 1}}},
}, true
MailFrame = {IsShown = function() return shown end}
GetInboxNumItems = function() return #inbox, #inbox end
GetInboxHeaderInfo = function(index)
    local row = inbox[index]
    return nil, nil, "Sender", row.subject, 0, row.cod, row.days or 20, #row.attachments
end
local attachmentReads = 0
GetInboxItem = function(index, slot)
    attachmentReads = attachmentReads + 1
    local entry = inbox[index].attachments[slot]
    if entry then return "Item", entry[1], nil, entry[2] end
end
local ordinaryLink = "item:101:0:1"
GetInboxItemLink = function() return ordinaryLink end
local picked = assert(network.FindLocalMailAttachment(actor.key, 101, 3))
assert(network.ValidateLocalMailAttachment(picked), "a matching envelope and stack qualify")
local smaller = assert(network.FindLocalMailAttachment(actor.key, 101, 3, false,
    function(count, link) return count <= 2 and link == ordinaryLink end))
assert(smaller.count == 2 and smaller.index == 3 and network.ValidateLocalMailAttachment(smaller),
    "filtering by craft capacity ranks only eligible native attachments")
ordinaryLink = "item:101:0:9"
assert(not network.ValidateLocalMailAttachment(picked), "a same-ID variant change invalidates the pickup")
ordinaryLink = "item:101:0:1"
table.insert(inbox, 1, {subject = "Unrelated mail", cod = 0, attachments = {{101, 3}}})
assert(not network.ValidateLocalMailAttachment(picked), "a shifted ordinary mail must be selected again")
table.remove(inbox, 1)
inbox[picked.index].cod = 100
assert(not network.ValidateLocalMailAttachment(picked), "an altered COD envelope is rejected")
inbox[picked.index].cod = 0
GetInboxItemLink = nil
assert(picked.index == 2 and picked.slot == 1 and picked.count == 3, "prefer the largest matching attachment that fits")
picked = assert(network.FindLocalMailAttachment(actor.key, 101, 1))
assert(picked.index == 3 and picked.slot == 2 and picked.count == 2, "choose the smallest eligible whole stack for small requests")
FC.MailStorage = {CanCollect = function(index) return index == 1 end}
picked = assert(network.FindLocalMailAttachment(actor.key, 101, 1, true))
assert(picked.index == 1 and picked.slot == 1 and picked.count == 6,
    "an automatic storage request only chooses an eligible storage parcel even when ordinary mail fits better")
FC.MailStorage = nil
assert(network.GetLiveLocationCount(actor.key, "mail", 101) == 11
    and network.FindLocalMailAttachment(trisha.key, 101, 1) == nil,
    "ignore COD, expired and tracked envelopes, and never scan another character's mailbox for pickup")
local beforeBulk = attachmentReads
local bulkCounts = assert(network.GetLocalMailCounts(actor.key))
assert(bulkCounts[101] == 11 and bulkCounts[102] == 21 and attachmentReads - beforeBulk == 5,
    "count every requested item in one inbox traversal and stop reading each envelope after its declared attachments")
local indexed = {index = 1, slot = 1, count = 6}
FC.MailStorage = {FindCollectibleAttachment = function(itemID, needed)
    assert(itemID == 101 and needed == 1)
    return indexed
end}
local beforeIndexed = attachmentReads
assert(network.FindLocalMailAttachment(actor.key, 101, 1, true) == indexed and attachmentReads == beforeIndexed,
    "verified mailbox pickup uses the storage index without rescanning the inbox")
do
    local first, second = "item:101:0:1", "item:101:0:9"
    local priorFlux = Flux
    Flux = {AcquisitionCosts = {GetIdentity = function(link) return link end}}
    GetInboxItemLink = function(index, slot)
        local record = inbox[index].attachments[slot]
        if record then return record[1] == 101 and (index == 1 and first or second) or "item:102" end
    end
    local exact = assert(network.FindLocalMailAttachment(actor.key, 101, 3, false, nil, first))
    assert(exact.count == 6 and exact.index == 1 and exact.link == first)
    local beforeExact = attachmentReads
    local total, variants = network.GetLocalMailCounts(actor.key, true)
    assert(total[101] == 11 and variants.counts[first] == 6 and variants.counts[second] == 5
        and attachmentReads - beforeExact == 5, "a mixed variant mailbox uses one native attachment read per slot")
    local getLink = GetInboxItemLink
    GetInboxItemLink = function(index, slot)
        if index ~= 1 then return getLink(index, slot) end
    end
    local _, partial = network.GetLocalMailCounts(actor.key, true)
    assert(partial.unknown[101] and network.GetLiveLocationCount(actor.key, "mail", 101, first) == nil
        and not network.FindLocalMailAttachment(actor.key, 101, 3, false, nil, first),
        "linkless stock cannot validate an exact variant")
    GetInboxItemLink = nil
    Flux = priorFlux
end
FC.MailStorage = nil
shown = false
assert(network.GetLiveLocationCount(actor.key, "mail", 101) == nil)
print("Network inventory provider, exact actor, shared bank and mail fixtures passed")
