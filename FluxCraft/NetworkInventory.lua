local _, FC = ...

local Network = {}
FC.NetworkInventory = Network

local CACHE_SECONDS = 5
local rulesets = {pve = "PvE", pvp = "PvP", rp = "RP", rppvp = "RPPvP", hc = "HC"}
local cachedDirectory, cachedSnapshot, revision

local function publicText(value)
    if issecretvalue and issecretvalue(value) or type(value) ~= "string" then return end
    value = value:match("^%s*(.-)%s*$")
    if value ~= "" and value ~= "?" then return value end
end

local function whole(value, minimum)
    if issecretvalue and issecretvalue(value) then return end
    if type(value) == "number" and value >= minimum and value < math.huge and value % 1 == 0 then return value end
end

local function wallTime()
    return GetServerTime and whole(GetServerTime(), 1) or time and whole(time(), 1)
end

local function clock()
    return GetTime and GetTime() or wallTime() or 0
end

local function provider()
    local flux = _G.Flux
    local inv = flux and flux.Inventory
    if inv then
        local source = inv.GetSource and inv.GetSource()
        local ready = not inv.IsReady or inv.IsReady() == true
        if ready and (source == "builtin" or source == "syndicator") and inv.Store then
            return inv, source, inv.Store
        end
        -- FluxUI owns provider selection, including while a handover is pending.
        return inv, source
    end
    local syndic = _G.Syndicator and _G.Syndicator.API
    if syndic and syndic.IsReady and syndic.IsReady() then return nil, "syndicator", syndic end
end

local function identityScope(inv)
    local state = FC.state or {}
    local flux = _G.Flux
    local names = flux and flux.PlayerName
    local regional = names and names.UsesRegionalUniqueNames or RegionalUniqueNamesEnabled
    local ledger = inv and inv.Ledger
    local region = state.actor and whole(state.actor.region, 1) or GetCurrentRegion and whole(GetCurrentRegion(), 1)
    return {client = FC.enchantingTarget or FC.target,
        interface = state.build or GetBuildInfo and select(4, GetBuildInfo()), region = region,
        regional = regional and regional() == true, getRuleset = ledger and ledger.GetCurrentRuleset}
end

local function currentProviderKey(store)
    if not store then return end
    local current = store.GetCurrentCharacterName or store.GetCurrentCharacter
    return current and publicText(current())
end

local function activeName(scope)
    local name, second
    if UnitName then name, second = UnitName("player") end
    local realm = GetNormalizedRealmName and publicText(GetNormalizedRealmName())
    if scope.regional and publicText(name) and publicText(second) then name = name .. " " .. second end
    return publicText(name), realm
end

local function describe(providerKey, record, current, scope, keyOnly)
    local details = type(record) == "table" and type(record.details) == "table" and record.details or {}
    local observedClient, observedRegion = publicText(details.client), whole(details.region, 1)
    if not current and (details.sameAccount == false or details.scopeVerified == false
        or observedClient and observedClient ~= scope.client
        or observedRegion and scope.region and observedRegion ~= scope.region) then return end
    local keyName, keyRealm
    if providerKey then
        if scope.regional then keyName, keyRealm = providerKey:match("^(.+)%-(.+)$")
        else keyName, keyRealm = providerKey:match("^([^-]+)%-(.+)$") end
    end
    local name = publicText(details.character) or keyName
    local realm = publicText(details.realmNormalized) or keyRealm or publicText(details.realm)
    local rank = current and 10 or 0
    if current then
        local liveName, liveRealm = activeName(scope)
        if scope.regional and liveName and liveName:find(" ", 1, true) then name = liveName end
        name, realm = name or liveName, realm or liveRealm
    end
    if not name or not realm then return end

    local trustedRealm = true
    if scope.client == "forever" then
        local savedRule = publicText(details.goldRuleset)
        local liveRule = current and scope.getRuleset and publicText(scope.getRuleset())
        local keyRule = keyRealm and rulesets[keyRealm:lower()]
        local rule = liveRule and rulesets[liveRule:lower()] or keyRule
            or savedRule and rulesets[savedRule:lower()] or rulesets[realm:lower()]
        if not current and keyRule and keyName then
            -- An official provider key carries the full character name, even
            -- when its copied metadata still predates surnames or a realm move.
            name = keyName
            rank = keyName:find(" ", 1, true) and 3 or 2
        end
        name = name:gsub("%s*%-%s*", " "):gsub("%s+", " ")
        if rule then realm = rule else trustedRealm, realm = false, keyRealm or realm end
    end
    realm = realm:gsub("%s+", "")
    local faction = publicText(details.faction)
    if not faction and current and UnitFactionGroup then faction = publicText(UnitFactionGroup("player")) end
    local class = publicText(details.className) or publicText(details.class)
    if not class and current and UnitClass then class = publicText(select(2, UnitClass("player"))) end
    local race, sex = publicText(details.race), whole(details.sex, 2)
    if not race and current and UnitRace then race = publicText(select(2, UnitRace("player"))) end
    if not sex and current and UnitSex then sex = whole(UnitSex("player"), 2) end
    local isHidden = type(details.show) == "table" and details.show.inventory == false
    local key = name:lower():gsub("%s+", "-") .. "-" .. realm:lower()
    local realmName = publicText(details.realm)
    local mailRecipient = trustedRealm and (scope.regional and name or (name .. "-" .. realm)) or nil
    if keyOnly then return key, trustedRealm end
    return {key = key, providerKey = providerKey, name = name, realm = realm, realmName = realmName,
        faction = faction, class = class,
        race = race, sex = sex, selfFound = details.selfFound == true,
        client = scope.client, interface = scope.interface, region = scope.region or observedRegion, currentlyActive = current,
        scopeVerified = trustedRealm, hidden = isHidden,
        mailRecipient = mailRecipient}, rank
end

local function sameIdentityDetails(first, second)
    local firstClass, secondClass = first.class, second.class
    local firstFaction, secondFaction = first.faction, second.faction
    return (not firstFaction or not secondFaction or firstFaction == secondFaction)
        and (not firstClass or not secondClass or firstClass:lower() == secondClass:lower())
end

local function describeCurrentActor(keyOnly)
    local inv, _, store = provider()
    local current = currentProviderKey(store)
    local record = current and store.GetCharacter and store.GetCharacter(current)
    return describe(current, record, true, identityScope(inv), keyOnly)
end

local function getCurrentActor()
    return describeCurrentActor()
end
Network.GetCurrentActor = getCurrentActor

local function directory(inv, source, store, tick)
    local old = cachedDirectory
    local current = currentProviderKey(store)
    if old and old.store == store and old.source == source and old.current == current and tick < old.untilTime then return old end
    local scope = identityScope(inv)
    local actors, ranks, keys, unresolved, providerKeys = {}, {}, {}, {}, {}
    local names = store and store.GetAllCharacters and store.GetAllCharacters() or {}
    for _, name in ipairs(names) do
        local key = publicText(name)
        if key and key ~= current then keys[#keys + 1] = key end
    end
    local function add(providerKey, active)
        local record = providerKey and store.GetCharacter and store.GetCharacter(providerKey)
        local actor, rank = describe(providerKey, record, active, scope)
        if not actor then return end
        if not actor.scopeVerified and scope.regional then
            unresolved[#unresolved + 1] = actor
        else
            if ranks[actor.key] == nil or rank > ranks[actor.key] then
                actors[actor.key], ranks[actor.key] = actor, rank
            end
            if providerKey then providerKeys[providerKey] = actor.key end
        end
    end
    add(current, true)
    table.sort(keys)
    for _, key in ipairs(keys) do add(key, false) end

    if #unresolved > 0 then
        local verifiedNames = {}
        for _, actor in pairs(actors) do
            local name = actor.name:lower()
            if verifiedNames[name] == nil then verifiedNames[name] = actor else verifiedNames[name] = false end
        end
        for _, actor in ipairs(unresolved) do
            local verified = verifiedNames[actor.name:lower()]
            -- Forever was the old storage namespace, before Syndicator and
            -- FluxUI separated regional snapshots by ruleset. Only collapse
            -- its exact full-name alias when there is one confirmed scope.
            local legacy = not actor.currentlyActive and scope.client == "forever" and actor.realm:lower() == "forever"
                and actor.name:find(" ", 1, true)
            if legacy and verified and sameIdentityDetails(actor, verified) then
                providerKeys[actor.providerKey] = verified.key
            else
                if legacy and verified ~= nil then actor.stockUnverified = true end
                if not actors[actor.key] then actors[actor.key] = actor end
                if actor.providerKey then providerKeys[actor.providerKey] = actor.key end
            end
        end
    end
    local storageOwners = {}
    local storage = FC.MailStorage
    for _, entry in ipairs(storage and storage.Characters and storage.Characters(true) or {}) do
        local key, name, realm = publicText(entry.key), publicText(entry.name), publicText(entry.networkRealm or entry.realm)
        if key and name and realm then
            local details = {faction = entry.faction, selfFound = entry.selfFound, client = entry.client,
                region = entry.region, sameAccount = entry.sameAccount, scopeVerified = entry.scopeVerified}
            local actor = describe(name .. "-" .. realm, {details = details}, entry.current == true, scope)
            if actor and actor.scopeVerified then
                actor.providerKey = nil
                if not actors[actor.key] then actors[actor.key] = actor end
                storageOwners[key] = actor.key
            end
        end
    end
    local characters = {}
    for _, actor in pairs(actors) do characters[#characters + 1] = actor end
    table.sort(characters, function(left, right) return left.key < right.key end)
    local result = {characters = characters, actors = actors, providerKeys = providerKeys, storageOwners = storageOwners, current = current,
        store = store, source = source, untilTime = tick + CACHE_SECONDS}
    cachedDirectory = result
    return result
end

function Network.GetActor(key)
    if not publicText(key) then return end
    local inv, source, store = provider()
    return directory(inv, source, store, clock()).actors[key]
end

function Network.GetActorByStorageOwner(key)
    if not publicText(key) then return end
    local inv, source, store = provider()
    local roster = directory(inv, source, store, clock())
    return roster.actors[roster.storageOwners[key]]
end

function Network.GetActorByProviderKey(fullName)
    if not publicText(fullName) then return end
    local inv, source, store = provider()
    local roster = directory(inv, source, store, clock())
    return roster.actors[roster.providerKeys[fullName]]
end

local function itemData(record)
    if type(record) ~= "table" then return end
    local link = publicText(record.link) or publicText(record.itemLink)
    local id = whole(record.itemID, 1) or (link and tonumber(link:match("item:(%d+)")))
    local count = whole(record.count or record.itemCount, 1)
    if id and count then return id, count, link end
end

-- Use the same identity as Account Inventory and the acquisition ledger.
function Network.GetItemIdentity(itemID, link)
    local flux = _G.Flux
    local costs = flux and flux.AcquisitionCosts
    local identity = costs and costs.GetIdentity and publicText(link) and costs.GetIdentity(link)
    if type(identity) == "string" and tonumber(identity:match("^item:(%d+)")) == itemID then return identity end
end

function Network.GetStockIdentityQuantity(itemID, stock, identity)
    if identity == nil then return stock.quantity end
    if stock.variants then return stock.variants[identity] or 0 end
    return Network.GetItemIdentity(itemID, stock.link) == identity and stock.quantity or 0
end

local function itemIcon(record)
    local value = record.iconTexture or record.iconFileID or record.icon
    return whole(value, 1) or publicText(value)
end

local function addStock(snapshot, id, stock)
    local rows = snapshot.byItem[id]
    if not rows then rows = {}; snapshot.byItem[id] = rows end
    rows[#rows + 1] = stock
    if stock.available then snapshot.availableTotals[id] = (snapshot.availableTotals[id] or 0) + stock.quantity end
end

local function addContainers(snapshot, actorKey, location, status, containers, getCapacity, allowItem)
    if type(containers) ~= "table" then return end
    local amounts, free = {}, 0
    local checkCapacity = status == "live" or status == "cached"
    local known, missing
    local function addItem(record)
        if allowItem and not allowItem(record) then return end
        local id, count, link = itemData(record)
        if not id then return end
        local bound = record.isBound
        if issecretvalue and issecretvalue(bound) or type(bound) ~= "boolean" then bound = nil end
        local key = tostring(id) .. "/" .. tostring(bound)
        local stock = amounts[key]
        if not stock then
            stock = {itemID = id, isBound = bound, characterKey = actorKey, location = location, status = status,
                available = status == "live" or status == "cached", quantity = 0, variants = {}}
            amounts[key] = stock
        end
        stock.quantity, stock.link = stock.quantity + count, stock.link or link
        local identity = link and Network.GetItemIdentity(id, link)
        if identity then stock.variants[identity] = (stock.variants[identity] or 0) + count end
        stock.quality = stock.quality or whole(record.quality, 0)
        stock.icon = stock.icon or itemIcon(record)
    end
    for bag, container in pairs(containers) do
        local slots = type(container) == "table" and (container.slots or container)
        if type(slots) == "table" then
            local observed, occupied, last, dense = 0, 0, 0, true
            for index, record in pairs(slots) do
                addItem(record)
                if checkCapacity then
                    if whole(index, 1) then
                        observed, last = observed + 1, math.max(last, index)
                        if type(record) ~= "table" or next(record) ~= nil then occupied = occupied + 1 end
                    else
                        dense = false
                    end
                end
            end
            if checkCapacity then
                local capacity = whole(container.size, 0) or getCapacity and getCapacity(bag)
                -- Syndicator stores a contiguous position for each slot,
                -- including an empty table for a vacant slot.
                if not capacity and snapshot.provider == "syndicator" and dense and observed == last then capacity = last end
                if capacity and capacity >= last then
                    free, known = free + capacity - occupied, true
                else
                    missing = true
                end
            end
        else
            missing = true
        end
    end
    for _, stock in pairs(amounts) do addStock(snapshot, stock.itemID, stock) end
    if known then return free, missing end
end

local function builtinCapacityState()
    local db = _G.FluxUIInventoryDB
    local sync = type(db) == "table" and db.SyndicatorSync
    if type(sync) == "table" and sync.Version == 1 then return sync end
end

local function archivedContainers(sync, key, location)
    -- Switching to FluxUI's native provider keeps a dense Syndicator ancestor
    -- while converting the current character records to sparse slot maps.
    local data, indexes = sync.data, sync.constants
    if sync.active ~= false or type(data) ~= "table" or data.Version ~= 2 or type(indexes) ~= "table" then return end
    local records = location == "warband" and data.Warband or data.Characters
    local record = type(records) == "table" and records[location == "warband" and 1 or key]
    if type(record) ~= "table" then return end
    if location == "bags" then return record.bags, indexes.AllBagIndexes end
    if location == "warband" then return record.bank, indexes.AllWarbandIndexes, true end
    if indexes.CharacterBankTabsActive then return record.bankTabs, indexes.AllBankIndexes, true end
    return record.bank, indexes.AllBankIndexes
end

local function builtinCapacityLookup(sync, key, location, measure)
    local map = sync and sync.capacities
    local sizes = type(map) == "table" and map[key]
    local archived, indexes, tabs
    if sync then archived, indexes, tabs = archivedContainers(sync, key, location) end
    local hasArchive = type(archived) == "table" and type(indexes) == "table"
    if type(sizes) ~= "table" and not hasArchive and not measure then return end
    return function(bag)
        local physical, geometry
        if measure then physical, geometry = measure(bag) end
        if physical then return physical end
        local measured = type(sizes) == "table" and whole(sizes[bag], 0)
        if measured then return measured end
        if geometry then return geometry end
        if hasArchive then
            for index, id in ipairs(indexes) do
                if id == bag then
                    local record = archived[index]
                    if tabs and type(record) == "table" then record = record.slots end
                    if type(record) == "table" then return #record end
                    break
                end
            end
        end
    end
end

local function builtinBankGeometry(inv, live)
    local containers = inv.Containers
    local main = containers and containers.GetBankMainContainerID and containers.GetBankMainContainerID()
    local mainSize = main and whole(_G.NUM_BANKGENERIC_SLOTS, 1)
    local api = _G.Flux.Container
    local measure = live and api and api.GetNumSlots
    if not (mainSize or measure) then return end
    return function(bag)
        local size = measure and whole(measure(bag), 0)
        if size and size > 0 then return size end
        -- Only the legacy main bank has fixed slots. An unreadable bank bag
        -- does not have the scan range used by FluxUI's item lookup fallback.
        if mainSize and bag == main then return nil, mainSize end
        return size or nil
    end
end

local function addMail(snapshot, actor, mail, mailbox, mailLive, now, storage, allowItem)
    if type(mail) ~= "table" then return end
    local observed = {}
    local function add(id, count, link, expires, status, record)
        addStock(snapshot, id, {characterKey = actor.key, location = "mail", status = status,
            available = status == "live", quantity = count, link = link, expiresAt = expires, isBound = false,
            quality = whole(record.quality, 0), icon = itemIcon(record)})
    end
    for _, record in ipairs(mail) do
        local id, count, link
        if not allowItem or allowItem(record) then id, count, link = itemData(record) end
        local expires = id and whole(record.expirationTime, 1)
        local pool = id and storage and storage[id]
        if pool and (not expires or not now or expires > now) and not (record.auctionDelivery or record.networkReference) then
            -- Flux Inventory can already include the same physical attachment.
            -- Reconcile the matched stock before adding the storage manifest.
            local first = pool.first or 1
            for index = first, #pool do
                local item = pool[index]
                if (not expires or math.abs(expires - item.expiresAt) <= 120)
                    and (not link or not item.link or link == item.link) then
                    local overlap = math.min(count, item.unmatched)
                    count, item.unmatched = count - overlap, item.unmatched - overlap
                    if count == 0 then break end
                end
            end
            while pool[first] and pool[first].unmatched == 0 do first = first + 1 end
            pool.first = first
        end
        if id and count > 0 then
            if expires and now and expires <= now then
                add(id, count, link, expires, "expired", record)
            elseif record.auctionDelivery or record.networkReference then
                add(id, count, link, expires, "expected", record)
            elseif not now or actor.stockUnverified then
                add(id, count, link, expires, "unknown", record)
            elseif actor.currentlyActive and mailbox and mailbox.GetObservedCount then
                local observation = observed[id]
                if not observation then
                    local count, pending = mailbox.GetObservedCount(id)
                    count = whole(count, 0)
                    if count then
                        for _, item in ipairs(storage and storage[id] or {}) do
                            if item.live then count = math.max(0, count - item.quantity) end
                        end
                    end
                    observation = {count = count, pending = whole(pending, 1)}
                    observed[id] = observation
                end
                local quantity = math.min(count, observation.count or 0)
                if quantity > 0 then
                    add(id, quantity, link, expires, "live", record)
                    observation.count = observation.count - quantity
                end
                if quantity < count then
                    local cached = snapshot.provider == "builtin" and not mailLive and observation.count == nil
                        and not observation.pending
                    add(id, count - quantity, link, expires, cached and "cached" or "unknown", record)
                end
            else
                add(id, count, link, expires, "cached", record)
            end
            if expires and now and expires > now then
                snapshot.nextExpiry = math.min(snapshot.nextExpiry or expires, expires)
            end
        end
    end
end

local function addStorageMail(snapshot, roster, now, allowItem)
    local storage = FC.MailStorage
    local seen = {}
    for _, item in ipairs(storage and storage.Inventory and storage.Inventory() or {}) do
        local owner = roster.storageOwners[item.owner]
        local actor = roster.actors[owner]
        local id, count, expires = whole(item.itemID, 1), whole(item.count, 1), whole(item.expiresAt, 1)
        local mode = not snapshot.exchangeOwners and "ordinary" or snapshot.exchangeOwners and snapshot.exchangeOwners[owner]
        if mode and actor and actor.scopeVerified and (actor.currentlyActive or not actor.hidden)
            and id and count and expires and now and expires > now
            and (mode ~= "account" or allowItem and allowItem(item)) then
            local link = publicText(item.link or item.itemLink)
            local byItem = seen[owner]
            if not byItem then byItem = {}; seen[owner] = byItem end
            local rows = byItem[id]
            if not rows then rows = {}; byItem[id] = rows end
            rows[#rows + 1] = {quantity = count, unmatched = count, link = link, expiresAt = expires, live = item.live == true}
            local status = item.live == true and "live" or "cached"
            addStock(snapshot, id, {characterKey = owner, location = "mail", status = status,
                available = item.live == true, quantity = count, link = link, expiresAt = expires, isBound = false,
                transferable = true,
                quality = whole(item.rank, 0), icon = itemIcon(item) or whole(item.texture, 1), mailStorage = true})
            local ownerCoverage = snapshot.coverage[owner]
            if not ownerCoverage then ownerCoverage = {}; snapshot.coverage[owner] = ownerCoverage end
            if not ownerCoverage.mail or status == "live" then ownerCoverage.mail = status end
            snapshot.nextExpiry = math.min(snapshot.nextExpiry or expires, expires)
        end
    end
    return seen
end

local sourceStorage = {"bank", "mail", "warband"}
local storageLocation = {bank = true, mail = true, warband = true}

function Network.HasWarband()
    local inv = _G.Flux and _G.Flux.Inventory
    return inv and inv.HasWarband and inv.HasWarband() == true or false
end

-- The request keeps the chosen source. The pending step follows the stock
-- after the source character withdraws or collects it.
function Network.GetRequestCarriedCount(order)
    local carried = Network.GetLiveLocationCount(order.sourceKey, "bags", order.itemID)
    local exact
    if order.requestedIdentity then
        exact = Network.GetLiveLocationCount(order.sourceKey, "bags", order.itemID, order.requestedIdentity)
        if exact == nil then return end
    end
    local queue = FC.Queue
    if carried ~= nil and queue and queue.AvailableCount then
        carried = queue.AvailableCount(order.itemID, carried, nil, order.id)
    end
    if carried ~= nil and exact ~= nil then return math.min(carried, exact) end
    return carried
end

function Network.GetRequestSupplyLocation(order, remaining)
    local source = storageLocation[order.sourceLocation] and order.sourceLocation
    local combined = order.sourceLocation == "bags-bank"
    if source == "warband" and not Network.HasWarband() then source = nil end
    local carried = Network.GetRequestCarriedCount(order)
    if carried == nil then return combined and "bank" or source or "bags" end
    if carried >= remaining then return "bags" end

    local counts = {}
    local stockRows = Network.Snapshot().byItem[order.itemID]
    for _, stock in ipairs(stockRows or {}) do
        local location = stock.location
        if storageLocation[location] and (stock.characterKey == order.sourceKey or location == "warband")
            and (stock.status == "live" or stock.status == "cached") then
            local quantity = Network.GetStockIdentityQuantity(order.itemID, stock, order.requestedIdentity)
            if quantity > 0 then counts[location] = (counts[location] or 0) + quantity end
        end
    end
    if combined then
        if counts.bank then return "bank" end
        if order.accountQuantity and counts.mail then return "mail" end
        if carried == 0 then return "bank" end
        return "bags"
    end
    if source and counts[source] then return source end
    for _, location in ipairs(sourceStorage) do
        if (counts[location] or 0) >= remaining - carried then return location end
    end
    if carried > 0 then return "bags" end
    for _, location in ipairs(sourceStorage) do
        if counts[location] then return location end
    end
    return source or "bags"
end

local regions = {"bags", "bank", "warband", "mail", "equip", "void", "auctions", "guild"}

local function generation(inv, warbandSupported)
    if not inv or not inv.GetSnapshotGeneration then return end
    local values = {}
    for index, region in ipairs(regions) do
        values[index] = (region ~= "warband" or warbandSupported) and tostring(inv.GetSnapshotGeneration(region) or "") or ""
    end
    return table.concat(values, "/")
end

local function coverage(data, live)
    if live then return "live" end
    if type(data) == "table" and next(data) then return "cached" end
    return "unknown"
end

local function openBank(inv)
    local bank = inv and inv.Bank
    local isLive = inv and inv.IsBankLive or bank and bank.IsLive
    return isLive and isLive() == true or false
end

local function liveBankRegion(inv, location, bankOpen)
    if not bankOpen or not whole(inv.GetSnapshotGeneration and inv.GetSnapshotGeneration(location), 1) then return false end
    local containers = inv.Containers
    if not containers or not containers.IsBankReadable or containers.IsBankReadable() ~= true then return false end
    local getter = containers.GetCharacterBankIDs
    if location == "warband" then getter = containers.GetWarbandBankIDs end
    local ids = getter and getter()
    return type(ids) == "table" and #ids > 0
end

local countOptions = {
    bags = {bags = true, bank = false, warband = false, equipped = false, mail = false, void = false, auctions = false, guild = false},
    bank = {bags = false, bank = true, warband = false, equipped = false, mail = false, void = false, auctions = false, guild = false},
    warband = {bags = false, bank = false, warband = true, equipped = false, mail = false, void = false, auctions = false, guild = false},
}

local function eligibleLocalMail(subject, price, days, gm)
    return price == 0 and days > 0 and not gm and not subject:match("^FL%-NET%-%d+%-%d+$")
        and not subject:match("^FL%-DE%-%d+$")
end

local function pickupLink(index, slot)
    local link = GetInboxItemLink and GetInboxItemLink(index, slot)
    if not (issecretvalue and issecretvalue(link)) and type(link) == "string" then return link end
end

local function mailboxStock(itemID, needed, storageOnly, accepts, identity, includeIdentities)
    local frame = _G.MailFrame
    local visible = frame and (frame.IsVisible or frame.IsShown)
    if not (visible and visible(frame) and GetInboxNumItems and GetInboxHeaderInfo and GetInboxItem) then return end
    local rows, total = GetInboxNumItems()
    if not whole(rows, 0) or not whole(total, 0) or rows > total or rows == 0 and total > 0 then return end
    local storage = FC.MailStorage
    local canCollect = storage and storage.CanCollect
    if storageOnly and not canCollect then return end
    local held, chosen, known = itemID and 0 or {}, nil, true
    local variants = includeIdentities and {counts = {}, unknown = {}}
    for index = 1, rows do
        if not storageOnly or canCollect(index) then
            local _, _, sender, subject, _, cod, days, attachments, _, returned, _, _, gm = GetInboxHeaderInfo(index)
            local name = not (issecretvalue and issecretvalue(subject)) and type(subject) == "string" and subject
            local price, slots = whole(cod, 0), whole(attachments, 0)
            -- Tracked envelopes belong to the original Network order even when
            -- their contents match a local pickup.
            if not name or price == nil or (issecretvalue and (issecretvalue(days) or issecretvalue(gm)))
                or type(days) ~= "number" then
                known = false
            elseif slots ~= 0 and eligibleLocalMail(name, price, days, gm) then
                local verified = 0
                for slot = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
                    local _, item, _, count = GetInboxItem(index, slot)
                    item, count = whole(item, 1), whole(count, 1)
                    if item and count then
                        verified = verified + 1
                        if not itemID then
                            held[item] = (held[item] or 0) + count
                            if variants then
                                local exact = Network.GetItemIdentity(item, pickupLink(index, slot))
                                if exact then
                                    variants.counts[exact] = (variants.counts[exact] or 0) + count
                                else
                                    variants.unknown[item] = true
                                end
                            end
                        elseif item == itemID then
                            local link = identity and pickupLink(index, slot)
                            local exact = identity and Network.GetItemIdentity(item, link)
                            if identity and not exact then known = false end
                            if not identity or exact == identity then
                                held = held + count
                                if needed and (not chosen or (count <= needed and (chosen.count > needed or count > chosen.count))
                                    or (count > needed and chosen.count > needed and count < chosen.count))
                                    and not (issecretvalue and (issecretvalue(sender) or issecretvalue(returned)))
                                    and type(sender) == "string" then
                                    link = link or accepts and pickupLink(index, slot)
                                    if not accepts or (link or not GetInboxItemLink) and accepts(count, link or nil) then
                                        chosen = {index = index, slot = slot, count = count, itemID = item, sender = sender,
                                            subject = name, returned = returned == true, link = link or nil}
                                    end
                                end
                            end
                        end
                        if slots and verified == slots then break end
                    end
                end
                if slots and slots > verified then known = false end
            end
        end
    end
    if known then return held, chosen, variants end
end

local function ownsActor(actorKey)
    if Network.GetCurrentActor == getCurrentActor then
        local key, verified = describeCurrentActor(true)
        return verified and key == actorKey
    end
    local actor = Network.GetCurrentActor()
    return actor and actor.scopeVerified and actor.key == actorKey
end

function Network.GetLocalMailCounts(actorKey, includeIdentities)
    if not ownsActor(actorKey) then return end
    local counts, _, variants = mailboxStock(nil, nil, nil, nil, nil, includeIdentities)
    return counts, variants
end

function Network.FindLocalMailAttachment(actorKey, itemID, needed, storageOnly, accepts, identity)
    if not whole(itemID, 1) or not whole(needed, 1) or not ownsActor(actorKey) then return end
    local storage = storageOnly and FC.MailStorage
    if storage and storage.FindCollectibleAttachment then
        local admit = accepts
        if identity then
            admit = function(quantity, link)
                return Network.GetItemIdentity(itemID, link) == identity and (not accepts or accepts(quantity, link))
            end
        end
        return storage.FindCollectibleAttachment(itemID, needed, admit)
    end
    local _, attachment = mailboxStock(itemID, needed, storageOnly, accepts, identity)
    if attachment and not attachment.link and GetInboxItemLink then
        attachment.link = pickupLink(attachment.index, attachment.slot)
        if not attachment.link then return end
    end
    return attachment
end

function Network.ValidateLocalMailAttachment(attachment)
    local _, _, sender, subject, _, cod, days, _, _, returned, _, _, gm = GetInboxHeaderInfo(attachment.index)
    if issecretvalue and (issecretvalue(sender) or issecretvalue(subject) or issecretvalue(days)
        or issecretvalue(returned) or issecretvalue(gm)) then return false end
    if sender ~= attachment.sender or subject ~= attachment.subject or (returned == true) ~= attachment.returned
        or type(days) ~= "number" or not eligibleLocalMail(subject, whole(cod, 0), days, gm) then return false end
    local _, itemID, _, count = GetInboxItem(attachment.index, attachment.slot)
    if whole(itemID, 1) ~= attachment.itemID or whole(count, 1) ~= attachment.count then return false end
    if not GetInboxItemLink then return attachment.link == nil end
    local link = GetInboxItemLink(attachment.index, attachment.slot)
    return not (issecretvalue and issecretvalue(link)) and type(link) == "string" and link == attachment.link
end

-- Check that the selected provider and its region stay coherent around the
-- count. Local mailbox pickups inspect native attachments, while Network
-- shipments use their own envelope-specific proof.
function Network.GetLiveLocationCount(actorKey, location, itemID, identity)
    if location == "mail" and whole(itemID, 1) then
        if ownsActor(actorKey) then return (mailboxStock(itemID, nil, nil, nil, identity)) end
        return
    end
    local opts = countOptions[location]
    if not opts or not whole(itemID, 1) or location == "warband" and not Network.HasWarband() then return end
    local inv, source, store = provider()
    if not (inv and store and inv.GetCount and inv.GetSnapshotGeneration and inv.IsReliable and inv.IsReliable()) then return end
    if not ownsActor(actorKey) then return end
    if location ~= "bags" and not liveBankRegion(inv, location, openBank(inv)) then return end
    local started = whole(inv.GetSnapshotGeneration(location), 1)
    if not started then return end
    local count = whole(inv.GetCount(itemID, opts), 0)
    if identity and count and count > 0 then
        local total, matching, qualified = 0, 0, 0
        for _, stock in ipairs(Network.Snapshot().byItem[itemID] or {}) do
            if stock.location == location and stock.status == "live"
                and (location == "warband" or stock.characterKey == actorKey) then
                total = total + stock.quantity
                matching = matching + Network.GetStockIdentityQuantity(itemID, stock, identity)
                for _, quantity in pairs(stock.variants or {}) do qualified = qualified + quantity end
            end
        end
        -- A missing item link can hide any variant of the same item ID.
        if total ~= count or qualified ~= total then return end
        count = matching
    end
    local currentInv, currentSource, currentStore = provider()
    if currentInv == inv and currentSource == source and currentStore == store
        and inv.GetSnapshotGeneration(location) == started and inv.IsReliable() then return count end
end

function Network.GetLocalPickupCount(actorKey, location, itemID, identity)
    local count = Network.GetLiveLocationCount(actorKey, location, itemID, identity)
    if count ~= nil or location ~= "bags" or identity ~= nil then return count end
    local owned = ownsActor(actorKey)
    local getCount = C_Item and C_Item.GetItemCount or GetItemCount
    if owned and getCount and whole(itemID, 1) then
        return whole(getCount(itemID), 0)
    end
end

local function addObservedBrowseRows(rows, actorKey, location, slots, members)
    if type(slots) ~= "table" then return end
    for _, record in pairs(slots) do
        local itemID, quantity, link = itemData(record)
        if itemID then
            rows[#rows + 1] = {itemID = itemID, quantity = quantity, link = link, members = members,
                icon = itemIcon(record), quality = whole(record.quality, 0), characterKey = actorKey, location = location}
        end
    end
end

local function addObservedGuildRows(rows, store, observedGuilds, actorKey, guildKey)
    if not guildKey or not store.GetGuild then return end
    local members = observedGuilds[guildKey]
    if members == nil then
        local guild = store.GetGuild(guildKey)
        local details = type(guild) == "table" and guild.details
        local hidden = type(details) == "table" and type(details.show) == "table" and details.show.inventory == false
        members = false
        if type(guild) == "table" and type(guild.bank) == "table" and not hidden then
            members = {}
            for _, tab in pairs(guild.bank) do
                if type(tab) == "table" and tab.isViewable ~= false then
                    addObservedBrowseRows(rows, nil, "guild", tab.slots or tab, members)
                end
            end
        end
        observedGuilds[guildKey] = members
    end
    if members then members[actorKey] = true end
end

-- Cached rows are inventory hints. Only a live bags observation should drive
-- an action that consumes, withdraws or sends a stack.
function Network.Snapshot()
    local inv, source, store = provider()
    local tick, now = clock(), wallTime()
    local roster = directory(inv, source, store, tick)
    local reliable = inv and inv.IsReliable and inv.IsReliable() == true or false
    local warbandSupported = Network.HasWarband()
    local gen = generation(inv, warbandSupported)
    local bankOpen = inv and reliable and openBank(inv)
    local bankLive = liveBankRegion(inv, "bank", bankOpen)
    local warbandLive = warbandSupported and liveBankRegion(inv, "warband", bankOpen)
    local mailbox = inv and inv.Mail
    local mailLive = mailbox and mailbox.HasObservedInbox and mailbox.HasObservedInbox() == true or false
    local old = cachedSnapshot
    if old and old.roster == roster and old.generation == gen and old.reliable == reliable
        and old.bankLive == bankLive and old.warbandLive == warbandLive and old.mailLive == mailLive
        and old.snapshot.warbandSupported == warbandSupported
        and (not old.snapshot.nextExpiry or now and now < old.snapshot.nextExpiry) then return old.snapshot end

    revision = (revision or 0) + 1
    local account = _G.Flux and _G.Flux.AccountInventory
    local exchange = account and account.CreateExchangePolicy and account.CreateExchangePolicy()
    local exchangeOwners, characters = exchange and {}, roster.characters
    if exchange then
        characters = {}
        for _, actor in ipairs(roster.characters) do
            local ordinary, accountBound = exchange(actor)
            if ordinary or accountBound then
                exchangeOwners[actor.key] = ordinary and "ordinary" or "account"
                characters[#characters + 1] = actor
            end
        end
    end
    local snapshot = {characters = characters, exchangeOwners = exchangeOwners,
        byItem = {}, availableTotals = {}, coverage = {}, freeSlots = {},
        observedBrowseRows = {},
        provider = source, ready = store ~= nil, revision = revision, warbandSupported = warbandSupported}
    local allowItem = account and account.IsAccountMailableItem
    local storageMail = addStorageMail(snapshot, roster, now, allowItem)
    local sync = source == "builtin" and builtinCapacityState()
    local currentProvider
    local observedGuilds = {}
    for _, actor in ipairs(characters) do
        local record = actor.providerKey and store.GetCharacter and store.GetCharacter(actor.providerKey)
        local accountOnly = exchangeOwners and exchangeOwners[actor.key] == "account"
        local qualifies = accountOnly and allowItem
        if record and (actor.currentlyActive or not actor.hidden) and (not accountOnly or qualifies) then
            local bankData = type(record.bankTabs) == "table" and next(record.bankTabs) and record.bankTabs or record.bank
            local bagsStatus = actor.stockUnverified and "unknown" or coverage(record.bags, actor.currentlyActive and reliable)
            local bankStatus = actor.stockUnverified and "unknown" or coverage(bankData, actor.currentlyActive and bankLive)
            local mailStatus = actor.stockUnverified and "unknown" or coverage(record.mail, actor.currentlyActive and mailLive)
            local trackedMail = snapshot.coverage[actor.key] and snapshot.coverage[actor.key].mail
            if trackedMail and (mailStatus == "unknown" or trackedMail == "live") then mailStatus = trackedMail end
            snapshot.coverage[actor.key] = {bags = bagsStatus, bank = bankStatus, mail = mailStatus}
            local bagsCapacity, bankCapacity
            if source == "builtin" then
                bagsCapacity = builtinCapacityLookup(sync, actor.providerKey, "bags")
                if bankData == record.bank then
                    local measure = builtinBankGeometry(inv, bankStatus == "live")
                    bankCapacity = builtinCapacityLookup(sync, actor.providerKey, "bank", measure)
                end
            end
            local slots = {}
            slots.bags, slots.bagsPartial = addContainers(snapshot, actor.key, "bags", bagsStatus, record.bags, bagsCapacity, qualifies)
            slots.bank, slots.bankPartial = addContainers(snapshot, actor.key, "bank", bankStatus, bankData, bankCapacity, qualifies)
            if not accountOnly then snapshot.freeSlots[actor.key] = slots end
            if actor.currentlyActive then currentProvider = actor.providerKey end
            addMail(snapshot, actor, record.mail, mailbox, mailLive, now, storageMail[actor.key], qualifies)
            local browse = snapshot.observedBrowseRows
            if not accountOnly then
                addObservedBrowseRows(browse, actor.key, "equipped", record.equipped)
                addObservedBrowseRows(browse, actor.key, "auctions", record.auctions)
            end
            local details = record.details
            if not accountOnly and type(details) == "table" then
                addObservedGuildRows(browse, store, observedGuilds, actor.key, publicText(details.guild))
            end
            if not accountOnly and type(record.void) == "table" then
                for _, page in pairs(record.void) do
                    if type(page) == "table" then
                        addObservedBrowseRows(browse, actor.key, "void", page.slots or page)
                    end
                end
            end
        end
    end
    if warbandSupported then
        local warband = store and store.GetWarband and store.GetWarband()
        local sharedBank = warband and warband.bank
        snapshot.warbandCoverage = coverage(sharedBank, warbandLive)
        local capacity = source == "builtin" and builtinCapacityLookup(sync, currentProvider, "warband")
        snapshot.warbandFreeSlots, snapshot.warbandFreeSlotsPartial =
            addContainers(snapshot, nil, "warband", snapshot.warbandCoverage, sharedBank, capacity)
    end
    cachedSnapshot = {roster = roster, generation = gen, reliable = reliable, bankLive = bankLive,
        warbandLive = warbandLive, mailLive = mailLive, snapshot = snapshot}
    return snapshot
end

if FC.On and not FC.disabled then
    FC:On("MAIL_STORAGE_STOCK_CHANGED", function()
        cachedDirectory, cachedSnapshot = nil, nil
    end)
end
