local _, FC = ...
if FC.disabled then return end

local Storage = {}
FC.MailStorage = Storage
local Transfer = FC.MailStorageTransfer
local Roster = FC.MailStorageRecipients
local Packing = FC.MailStoragePacking
local RelayChoice = FC.MailStorageRelayChoice
local Envelope = FC.MailStorageEnvelope
local Wire = FC.MailStorageWire

local SUBJECT = "Flux Storage "
local DAY = 86400
local RENEW_BEFORE = DAY
local SEND_LIMIT = 12
local RECEIVE_LIMIT = 16
local HEADERS_PER_SLICE = 40
local ATTACHMENT_PARCELS_PER_SLICE = 4
local CONTACT_KEY = "FluxUI-mail-alt:"
local store, actor, open, ready, pending, status, nextAction, unreadOrdinary
local entries, bankEntries, byID, positions = {}, {}, {}, {}
local collectible, collectibleUntil = {}, 0
local loaded, total = 0, 0
local scanState, hasReturned, hasRelay, hasIncomplete, renewalCount
local mailboxWork, mailboxLanes, mailboxPlanEntries, completedWork, advanceMailboxWork
local EMPTY = {}

local function includesSource(transfer, id)
    return transfer and (transfer.source == id or transfer.sources and transfer.sources[id] ~= nil
        or transfer.pickupSources and transfer.pickupSources[id] ~= nil)
end

local function setRenewing(parcel, value)
    if parcel.renewing ~= value then
        parcel.renewing = value
        renewalCount = nil
    end
end

function Storage.Now()
    return GetServerTime and GetServerTime() or (time and time()) or (os and os.time and os.time()) or 0
end

local function recordFreeSlots(character)
    if not Transfer.FreeBagSlots then return end
    local slots = Transfer.FreeBagSlots()
    if type(slots) == "number" then character.relayFreeSlots = slots end
end

local function address(name, realm)
    if type(name) ~= "string" or name == "" then return end
    local player, suffix = name:match("^([^-]+)%-(.+)$")
    player, suffix = player or name, suffix or realm
    if not suffix or suffix == "" then return end
    return player .. "-" .. suffix:gsub("%s", "")
end

local function sameAddress(first, second)
    return type(first) == "string" and type(second) == "string" and first:lower() == second:lower()
end

local function mailboxAddress(name, realm)
    if FC.target == "forever" then
        if type(name) == "string" and name ~= "" then return name end
        return
    end
    return address(name, realm)
end

local function mailboxName(first, second)
    if FC.target ~= "forever" then return first end
    local names = _G.Flux and _G.Flux.PlayerName
    if names and names.GetFullName then
        local full = names.GetFullName("player")
        if full and full ~= "" then return full end
    end
    if RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled() and type(second) == "string" and second ~= "" then
        local separator = Constants and Constants.CharacterNameSeparatorConsts
        separator = separator and separator.CHARACTERNAME_SURNAME_SEPARATOR or "-"
        if first and not first:find(separator, 1, true) then return first .. separator .. second end
    end
    return first
end

function Storage.Characters(includeSelf)
    local list = {}
    if not store then return list end
    for key, character in pairs(store.characters) do
        if character.sameAccount ~= false and (includeSelf or key ~= actor) then
            list[#list + 1] = {
                key = key, name = character.name, address = character.address,
                realm = character.realm, networkRealm = character.networkRealm, faction = character.faction,
            }
        end
    end
    table.sort(list, function(a, b) return a.address < b.address end)
    return list
end

local function knownProfiles()
    local contacts = Roster.FluxUIAlts and Roster.FluxUIAlts(store.characters)
    if not contacts then return store.characters end
    local current = store.characters[actor]
    local profiles, byAddress = { [actor] = current }, {}
    for key, character in pairs(store.characters) do
        if type(character.address) == "string" and (not character.client or character.client == current.client)
            and (not character.region or character.region == current.region) then
            local spelling = character.address:lower()
            local existing = byAddress[spelling]
            if not existing or (store.characters[existing].provisional and not character.provisional) then
                byAddress[spelling] = key
            end
        end
    end
    for index, row in ipairs(contacts) do
        local providedRealm = row.realm
        if not providedRealm and current.client ~= "forever" then
            providedRealm = row.address:match("^[^-]+%-(.+)$")
        end
        local fullAddress = mailboxAddress(row.address, providedRealm or (row.sameRealm and current.realm))
        if fullAddress and not sameAddress(fullAddress, current.address) then
            local known = byAddress[fullAddress:lower()]
            local captured = known and store.characters[known]
            local previouslyConfirmed = captured and not captured.provisional and (not row.guid or row.guid == known)
            local prior = store.characters[row.guid or known] or EMPTY
            local realm, client = providedRealm or prior.realm or (row.sameRealm and current.realm), row.client or current.client
            local region, ruleset = row.region or prior.region or current.region, row.ruleset or prior.ruleset
            local key = row.guid or known or table.concat({
                CONTACT_KEY, client or "", tostring(region or ""), ruleset or "", fullAddress:lower(),
            }, "|")
            if key ~= actor then
                profiles[key] = {
                    name = row.name, address = fullAddress, realm = realm, faction = row.faction or prior.faction,
                    client = client, region = region, ruleset = ruleset,
                    networkRealm = ruleset or prior.networkRealm, order = index,
                    class = row.class, label = row.label, source = row.source,
                    profileKey = row.profileKey, routeHint = row.routeHint,
                    sameAccount = row.sameAccount == true or previouslyConfirmed == true,
                    race = row.race or prior.race, raceID = row.raceID or prior.raceID,
                }
            end
        end
    end
    return profiles
end

function Storage.Recipients(draft, includeDisabled)
    if not store or not Roster or not store.characters[actor] then return {} end
    if not draft and open and GetSendMailItem and GetSendMailItemLink then draft = Transfer.Draft() end
    return Roster.List(knownProfiles(), actor, draft, includeDisabled)
end

local function notify()
    FC:Emit("MAIL_STORAGE_CHANGED")
end

local function notifyRelay()
    FC:Emit("MAIL_STORAGE_RELAY_CHANGED")
end

local function relayOrigins(parcel)
    if not parcel.relaySources and parcel.relaySource then
        parcel.relaySources, parcel.relaySource = { parcel.relaySource }, nil
    end
    return parcel.relaySources or EMPTY
end

local function recordSend(parcel, id, stamp, transfer)
    parcel.sentAt = stamp
    parcel.expiresAt, parcel.expectedReturnAt, parcel.returnedAt, parcel.returnExpiresAt = nil, nil, nil, nil
    setRenewing(parcel, nil)
    if transfer and transfer.followOn then transfer.followOn.verifiedBaseline = transfer.verifiedBaseline end
    for sourceID, exhausted in pairs(transfer and transfer.sources or EMPTY) do
        local source = exhausted and sourceID ~= id and store.parcels[sourceID]
        if source and not source.relay then
            setRenewing(source, nil)
            source.renewedTo = id
        end
    end
    local changed = parcel.relay and store.relays[id]
    for _, relayID in ipairs(relayOrigins(parcel)) do
        local relay = store.parcels[relayID]
        if relay and store.relays[relayID] then
            relay.forwardedAt = stamp
            changed = true
        end
    end
    return changed
end

function Storage.GetParcelTiming(id)
    local parcel = store and store.parcels[id]
    if not parcel then return end
    return {
        expiresAt = parcel.expiresAt, expectedReturnAt = parcel.expectedReturnAt,
        returnedAt = parcel.returnedAt, returnExpiresAt = parcel.returnExpiresAt,
        renewedTo = parcel.renewedTo,
        awaitingReturn = not parcel.returnedAt and parcel.expectedReturnAt ~= nil
            and parcel.expectedReturnAt <= Storage.Now(),
    }
end

local function transferWaitReason(transfer)
    if transfer.sending then return FC.L.mailStorageDeliveryPending end
    if transfer.envelopeWithdrawal or transfer.withdrawal then return FC.L.mailStorageReceiptPending end
    local reason = transfer.pauseReason
    if reason == "mailStorageResumeFailed" or reason == "mailStorageNoMoney" or reason == "mailStorageBagLocked"
        or reason == "mailStorageDraftBusy" or reason == "mailStorageNoBagRoom" then return FC.L[reason] end
    return FC.L.mailStorageContinueAutomatically
end

function Storage.GetRelayActions()
    local actions = {}
    if not store or not store.relays or not next(store.relays) then return actions end
    local now = Storage.Now()
    local transfer = store.transfers[actor]
    for id in pairs(store.relays) do
        local parcel = store.parcels[id]
        if parcel and not parcel.forwardedAt and (parcel.sender == actor or parcel.recipient == actor) then
            local home, alt = store.characters[parcel.sender], store.characters[parcel.recipient]
            local viewerIsHome = parcel.sender == actor
            local phase, waitReason
            if parcel.portableUnverified then
                local other = viewerIsHome and alt or home
                local hint = FC.L.mailStorageConfirmAlt
                phase, waitReason = "waiting", other and hint and hint:format(other.address)
            elseif includesSource(transfer, id) and transfer.paused then
                phase, waitReason = "waiting", transferWaitReason(transfer)
            elseif includesSource(transfer, id) and transfer.attaching and status == FC.L.mailStorageDraftVerifying then
                phase, waitReason = "waiting", status
            elseif pending and pending.transfer == transfer and includesSource(transfer, id)
                and status == FC.L.mailStorageNativeBusy then
                phase, waitReason = "waiting", status
            elseif open and hasRelay and status == FC.L.mailStorageNoBagRoom and status then
                phase, waitReason = "waiting", status
            elseif parcel.returnedAt then
                phase = viewerIsHome and "resend" or "return-expected"
            elseif parcel.expectedReturnAt and parcel.expectedReturnAt <= now then
                phase = "return-expected"
            else
                phase = viewerIsHome and "visit-alt" or "relay"
            end
            if home and alt then
                actions[#actions + 1] = {
                    id = id, phase = phase, home = home.address, alt = alt.address,
                    viewerIsHome = viewerIsHome, expiresAt = parcel.expectedReturnAt,
                    active = open == true, startedAt = parcel.createdAt, confirmedSent = parcel.sentAt ~= nil,
                    waitReason = waitReason,
                }
            end
        end
    end
    table.sort(actions, function(a, b)
        if a.startedAt == b.startedAt then return a.id < b.id end
        return (a.startedAt or 0) < (b.startedAt or 0)
    end)
    return actions
end

local function reagentRank(link)
    local api = C_TradeSkillUI and C_TradeSkillUI.GetItemReagentQualityByItemInfo
    return api and link and api(link) or nil
end

local function portableContacts(context)
    if context.owned then return context.owned end
    local owned, current = {}, store.characters[actor]
    local function add(key, profile)
        if key ~= actor and type(profile.address) == "string"
            and (not profile.client or profile.client == current.client)
            and (not profile.region or profile.region == current.region)
            and (FC.target ~= "forever" or not profile.ruleset or sameAddress(profile.ruleset, current.ruleset)) then
            local spelling = profile.address:lower()
            if not owned[spelling] then owned[spelling] = { key = key, profile = profile } end
        end
    end
    for key, profile in pairs(store.characters) do
        if profile.sameAccount == true or not profile.provisional and profile.sameAccount ~= false then add(key, profile) end
    end
    if Roster then
        for key, profile in pairs(knownProfiles()) do
            if profile.sameAccount == true then add(key, profile) end
        end
    end
    context.owned = owned
    return owned
end

local function importPortable(wire, actual, returned, context, parcel)
    local addressKey = actual:lower()
    local known = portableContacts(context)[addressKey]
    if parcel and not known then return parcel end
    local current = store.characters[actor]
    local name, realm = actual, current.realm
    if FC.target ~= "forever" then name, realm = actual:match("^([^-]+)%-(.+)$") end
    local key = known and known.key or table.concat({
        CONTACT_KEY, current.client or "", tostring(current.region or ""), current.ruleset or "", addressKey,
    }, "|")
    if not store.characters[key] then
        local profile = known and known.profile or EMPTY
        store.characters[key] = {
            address = actual, name = name, realm = realm, faction = profile.faction,
            client = current.client, region = current.region, ruleset = profile.ruleset or current.ruleset,
            networkRealm = profile.networkRealm, sameAccount = known ~= nil,
            provisional = not known or key:find(CONTACT_KEY, 1, true) == 1 or nil,
        }
    elseif known then
        store.characters[key].sameAccount = true
    end
    local sender, recipient = actor, key
    if not returned then sender, recipient = key, actor end
    if not parcel then
        local created = tonumber(wire.id:match("^(%d+)"))
        parcel = { createdAt = created, sentAt = created, relay = wire.kind == "R" or nil, portableImported = true }
        store.parcels[wire.id] = parcel
    elseif parcel.portableUnverified and known then
        context.importedRelay = context.importedRelay or parcel.relay == true
    end
    parcel.sender, parcel.recipient = sender, recipient
    parcel.portableUnverified = not known or nil
    return parcel
end

local function classify(sender, subject, money, cod, returned, gm, recovery)
    if not store or not actor or not store.characters[actor] then return end
    if not sender or type(subject) ~= "string" or gm or (money or 0) ~= 0 or (cod or 0) ~= 0 then return end
    local start = subject:find(SUBJECT, 1, true)
    if not start and not (Wire and Wire.MaybeSubject and Wire.MaybeSubject(subject)) then return end
    local wire = Wire and Wire.Decode(subject, returned == true)
    if not wire and (not start or (start ~= 1 and not returned)) then return end
    local current = store.characters[actor]
    local actual = mailboxAddress(sender, current.realm)
    if wire then
        if not actual or sameAddress(actual, current.address) then return end
        local originalSender = returned and current.address or actual
        local originalRecipient = returned and actual or current.address
        if not Wire.Matches(wire, originalSender, originalRecipient) then return end
    end
    local id = wire and wire.id or subject:match(SUBJECT .. "([%w%-]+)$", start)
    local parcel = id and store.parcels[id]
    if not parcel then
        if not wire then return end
        if recovery then parcel = importPortable(wire, actual, returned, recovery) end
        return id, parcel, wire
    end
    if wire then
        if (wire.kind == "R") ~= (parcel.relay == true) then return end
    elseif parcel.portableImported or (not returned and subject ~= SUBJECT .. id) then
        return
    end
    local recipient, origin = parcel.recipient, parcel.sender
    if returned then recipient, origin = origin, recipient end
    if recipient ~= actor or not store.characters[origin] then return end
    local expected, realm = store.characters[origin], current.realm
    if not sameAddress(actual, expected.address) then
        if FC.target ~= "forever" or not sameAddress(address(sender, realm), expected.legacyAddress or expected.address) then
            return
        end
    end
    if wire and recovery and parcel.portableUnverified then
        parcel = importPortable(wire, actual, returned, recovery, parcel)
    end
    return id, parcel, wire
end

local function header(index)
    if not GetInboxHeaderInfo then return end
    local _, _, sender, subject, money, cod, _, attachments, _, returned, _, _, gm = GetInboxHeaderInfo(index)
    local id, parcel = classify(sender, subject, money, cod, returned, gm)
    return id, parcel, returned == true, attachments
end

function _G.FluxLogistics_IsStorageMail(index, knownSubject, knownSender, money, cod, returned, gm)
    if knownSender then return classify(knownSender, knownSubject, money, cod, returned, gm) ~= nil end
    if type(knownSubject) == "string" and not knownSubject:find(SUBJECT, 1, true)
        and not (Wire and Wire.MaybeSubject and Wire.MaybeSubject(knownSubject)) then return false end
    return type(index) == "number" and header(index) ~= nil or false
end
Storage.IsStorageMail = _G.FluxLogistics_IsStorageMail

function _G.FluxLogistics_HasUnreadOrdinaryMail()
    return unreadOrdinary
end

local function setUnreadOrdinary(value)
    if unreadOrdinary == value then return end
    unreadOrdinary = value
    if type(FluxUI_RefreshMailIndicator) == "function" then FluxUI_RefreshMailIndicator() end
end

function Storage.CanCollect(index)
    if not open or not ready or pending then return false end
    local id, parcel, returned = header(index)
    local entry = id and byID[id]
    return entry ~= nil and parcel and not parcel.portableUnverified and not entry.relay and not returned and not parcel.renewing
        and entry.expiresAt ~= nil and entry.expiresAt > Storage.Now()
end

local function collect(index, id, parcel, days, count, returned, now, prior, sender, ranks)
    local expiresAt = type(days) == "number" and now + math.floor(days * DAY + 0.5) or nil
    count = count or 0
    if prior and prior.returned == returned then
        if expiresAt and prior.expiresAt and math.abs(expiresAt - prior.expiresAt) <= 2 then
            expiresAt = prior.expiresAt
        end
        -- Delivered attachments only change when an item is withdrawn or the parcel is resent.
        if prior.complete and prior.relay ~= nil and prior.count == count
            and prior.portableUnverified == parcel.portableUnverified
            and prior.expiresAt == expiresAt and prior.senderName == sender then
            return prior
        end
    end
    local entry = {
        id = id, owner = actor, sender = returned and parcel.recipient or parcel.sender,
        senderName = sender, expiresAt = expiresAt, returned = returned,
        relay = parcel.relay == true, items = {}, complete = true, count = count,
        portableUnverified = parcel.portableUnverified,
    }
    if not returned and count > 0 and InboxItemCanDelete and not InboxItemCanDelete(index) then
        entry.expectedReturnAt = expiresAt
    end
    for slot = 1, count > 0 and RECEIVE_LIMIT or 0 do
        local name, itemID, texture, quantity, quality = GetInboxItem(index, slot)
        if name or itemID or texture then
            local link = GetInboxItemLink(index, slot)
            itemID = tonumber(itemID) or (link and tonumber(link:match("item:(%d+)")))
            local identity = Transfer.Identity(link)
            if not (itemID and identity and quantity and quantity > 0) then entry.complete = false end
            if identity and ranks[identity] == nil then ranks[identity] = reagentRank(link) or false end
            local rarity = (not issecretvalue or not issecretvalue(quality))
                and type(quality) == "number" and quality >= 0 and quality or nil
            entry.items[#entry.items + 1] = {
                slot = slot, itemID = itemID, name = name, texture = texture, count = quantity,
                link = link, identity = identity, rank = ranks[identity] or nil, quality = rarity,
            }
            if #entry.items == count then break end
        end
    end
    if #entry.items < entry.count then entry.complete = false end
    return entry
end

local function stocked(entry)
    return entry and not entry.relay and not entry.returned and entry.expiresAt and #entry.items > 0
end

local function rebuildCollectible()
    collectible, collectibleUntil = {}, 0
    for _, entry in ipairs(entries) do
        if stocked(entry) and not entry.portableUnverified then
            for _, item in ipairs(entry.items) do
                if item.itemID and item.identity and item.count and item.count > 0 then
                    local rows = collectible[item.itemID]
                    if not rows then
                        rows = { untilTime = 0 }
                        collectible[item.itemID] = rows
                    end
                    rows[#rows + 1] = { entry = entry, item = item }
                    rows.untilTime = math.max(rows.untilTime, entry.expiresAt)
                    collectibleUntil = math.max(collectibleUntil, entry.expiresAt)
                end
            end
        end
    end
end

function Storage.HasCollectibleStock(itemID)
    if not open or not ready then return false end
    if itemID then
        local rows = collectible[itemID]
        return rows ~= nil and rows.untilTime > Storage.Now()
    end
    return collectibleUntil > 0 and collectibleUntil > Storage.Now()
end

local function confirmPortableReceipt(wire, parcel, entry)
    if not wire or not Wire.MatchReceipt or parcel.receiptApplied or parcel.portableUnverified or not next(store.relays) then return end
    local sender = store.characters[entry.sender]
    if not sender then return end
    local function sameRoute(original)
        local destination = original and original.recipient and store.characters[original.recipient]
        return original and original.relay and original.sender == actor
            and destination and sameAddress(destination.address, sender.address)
    end
    local candidates = {}
    for id, original in pairs(store.parcels) do
        if sameRoute(original) then candidates[#candidates + 1] = id end
    end
    local matched = Wire.MatchReceipt(wire, candidates)
    if not matched then return end
    parcel.receiptApplied = true
    local changed
    for _, id in ipairs(matched) do
        local original = store.parcels[id]
        if store.relays[id] and sameRoute(original) then
            original.forwardedAt = original.forwardedAt or Storage.Now()
            store.relays[id] = nil
            changed = true
        end
    end
    return changed
end

local function scan()
    local state = scanState
    if not state then
        local count, all = GetInboxNumItems()
        count, all = count or 0, all or count or 0
        state = {
            loaded = count, total = all, now = Storage.Now(), index = 1,
            previous = store.mailboxes[actor] or {}, remembered = {},
            live = {}, found = {}, positions = {}, ranks = {}, known = count == all,
        }
        scanState = state
        if all > count then
            for id, entry in pairs(state.previous) do
                if entry.expiresAt and entry.expiresAt > state.now then state.remembered[id] = entry end
            end
        end
    end
    local now, previous, remembered = state.now, state.previous, state.remembered
    local live, found, visiblePositions, ranks = state.live, state.found, state.positions, state.ranks
    local attachmentParcels = 0
    for index = state.index, math.min(state.loaded, state.index + HEADERS_PER_SLICE - 1) do
        state.index = index + 1
        local _, _, sender, subject, money, cod, days, count, read, returned, _, _, gm = GetInboxHeaderInfo(index)
        local recover = type(count) == "number" and count > 0 and count <= SEND_LIMIT and state or nil
        local id, parcel, wire = classify(sender, subject, money, cod, returned, gm, recover)
        if not sender then
            state.known = false
        elseif not read then
            if id then state.storageUnread = true else state.regularUnread = true end
        end
        if id and parcel and not found[id] then
            if parcel.portableImported and parcel.relay and not parcel.forwardedAt
                and not store.relays[id] and type(count) == "number" and count > 0 then
                store.relays[id], state.importedRelay = true, true
            end
            local entry = collect(index, id, parcel, days, count, returned == true, now, previous[id], sender, ranks)
            remembered[id] = entry
            live[#live + 1], found[id], visiblePositions[id] = entry, entry, index
            if wire and wire.kind == "H" and wire.receipt and not returned then
                state.possibleReceipts = state.possibleReceipts or {}
                state.possibleReceipts[id] = wire
            end
            state.returned = state.returned or entry.returned and entry.count > 0
            state.relay = state.relay or entry.relay and entry.count > 0
            state.incomplete = state.incomplete or not entry.complete
            if entry ~= previous[id] and count and count > 0 then
                attachmentParcels = attachmentParcels + 1
                if attachmentParcels >= ATTACHMENT_PARCELS_PER_SLICE then break end
            end
        end
    end
    if state.index <= state.loaded then return false end
    scanState = nil
    local oldLoaded, oldTotal = loaded, total
    loaded, total, hasReturned, hasRelay, hasIncomplete =
        state.loaded, state.total, state.returned, state.relay, state.incomplete
    local changedStock, changedRenewals, changedRelays = false, false, state.importedRelay == true
    for _, entry in ipairs(live) do
        local parcel = store.parcels[entry.id]
        if entry.returned then
            if not parcel.returnedAt then
                parcel.returnedAt = now
                changedRelays = changedRelays or parcel.relay == true
            end
            parcel.returnExpiresAt = entry.expiresAt
        else
            if state.possibleReceipts then
                changedRelays = confirmPortableReceipt(state.possibleReceipts[entry.id], parcel, entry) or changedRelays
            end
            local shipment = store.transfers[entry.sender]
            if shipment and (shipment.outgoing or shipment.source) == entry.id and shipment.sending then
                store.transfers[entry.sender] = shipment.followOn
                changedRelays = recordSend(parcel, entry.id, now, shipment) or changedRelays
                changedRenewals = true
            end
            if parcel.relay and parcel.expectedReturnAt ~= entry.expectedReturnAt then changedRelays = true end
            parcel.expiresAt, parcel.expectedReturnAt = entry.expiresAt, entry.expectedReturnAt
            for _, relayID in ipairs(relayOrigins(parcel)) do
                if store.relays[relayID] then
                    store.relays[relayID] = nil
                    changedRelays = true
                end
            end
            if parcel.relay and not parcel.sentAt then
                parcel.sentAt = now
                changedRelays = true
            end
        end
        local other = store.mailboxes[entry.sender]
        if other and other[entry.id] then
            changedStock = changedStock or stocked(other[entry.id])
            other[entry.id] = nil
        end
    end
    local character = store.characters[actor]
    if not character.networkRealm and #live > 0 then
        local inventory = FC.NetworkInventory
        local current = inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
        if current and current.scopeVerified and current.realm then
            character.networkRealm = current.realm
            changedStock = true
        end
    end
    for id, entry in pairs(previous) do
        if stocked(entry) and remembered[id] ~= entry then changedStock = true; break end
    end
    for id, entry in pairs(remembered) do
        if stocked(entry) and (previous[id] ~= entry or (byID[id] ~= nil) ~= (found[id] ~= nil)) then
            changedStock = true
            break
        end
    end
    local changedEntries = #entries ~= #live
    if not changedEntries then
        for _, entry in ipairs(entries) do
            if found[entry.id] ~= entry then changedEntries = true; break end
        end
    end
    if changedEntries then
        table.sort(live, function(a, b)
            if a.expiresAt == b.expiresAt then return a.id < b.id end
            return (a.expiresAt or math.huge) < (b.expiresAt or math.huge)
        end)
        entries = live
        local visible = {}
        for _, entry in ipairs(entries) do
            if not entry.relay and entry.count > 0 then visible[#visible + 1] = entry end
        end
        local changed = #visible ~= #bankEntries
        if not changed then
            for index, entry in ipairs(visible) do
                if bankEntries[index] ~= entry then changed = true; break end
            end
        end
        if changed then bankEntries = visible end
        rebuildCollectible()
    end
    byID, positions, store.mailboxes[actor] = found, visiblePositions, remembered
    if state.regularUnread then
        setUnreadOrdinary(true)
    elseif state.storageUnread and state.known then
        setUnreadOrdinary(false)
    else
        setUnreadOrdinary(nil)
    end
    if changedStock then FC:Emit("MAIL_STORAGE_STOCK_CHANGED") end
    if changedRelays then notifyRelay() end
    if changedEntries or changedRenewals or oldLoaded ~= loaded or oldTotal ~= total then notify() end
    return true, state.itemInfoUpdated and state.incomplete
end

local function find(id)
    local saved = positions[id]
    if saved then
        local known, _, _, attachments = header(saved)
        if known == id then return saved, attachments end
    end
    local count = GetInboxNumItems()
    for index = 1, count or 0 do
        if index ~= saved then
            local known, _, _, attachments = header(index)
            if known == id then
                positions[id] = index
                return index, attachments
            end
        end
    end
    positions[id] = nil
end

function Storage.IsOpen()
    return open == true
end

local function displayStatus()
    if status or not store or not store.relays or not next(store.relays) then return status end
    local followup = _G.FluxAuctionRestock and _G.FluxAuctionRestock.Followup
    if followup and followup.SetStorageRelayActions then return end
    local instruction = FC.L.mailStorageRelayVisitAlt
    if not instruction then return end
    for _, action in ipairs(Storage.GetRelayActions()) do
        if action.phase == "visit-alt" and action.confirmedSent then return instruction:format(action.alt) end
    end
end

function Storage.View()
    if renewalCount == nil then
        renewalCount = 0
        for _, parcel in pairs(store and store.parcels or {}) do
            if parcel.renewing and (parcel.sender == actor or parcel.recipient == actor) then
                renewalCount = renewalCount + 1
            end
        end
    end
    local transfer = store and store.transfers[actor]
    local waiting = status == FC.L.mailStorageNoBagRoom or status == FC.L.mailStorageNativeBusy
        or status == FC.L.mailStorageDraftVerifying
        or transfer and (transfer.paused or status == FC.L.mailStorageDraftBusy or status == FC.L.mailStorageBagLocked)
    local viewStatus = displayStatus()
    if transfer and transfer.paused and (not status or status == FC.L.mailStorageResumeFailed
        or status == FC.L.mailStoragePickupFailed or status == FC.L.mailStorageSendFailed) then
        viewStatus = transferWaitReason(transfer)
    end
    return {
        entries = bankEntries, loaded = loaded, total = total, renewals = renewalCount,
        autoRenew = store and store.autoRenew ~= false, status = viewStatus, busy = pending ~= nil,
        waiting = waiting == true,
    }
end

local function sameItem(item, itemID, rank)
    return item.itemID == itemID and item.count and item.count > 0
        and (not rank or tonumber(rank) == item.rank)
end

function Storage.Inventory()
    local list = {}
    if not store then return list end
    local now = Storage.Now()
    for owner, mailbox in pairs(store.mailboxes) do
        for _, entry in pairs(mailbox) do
            if stocked(entry) and not entry.portableUnverified and entry.expiresAt > now then
                for _, item in ipairs(entry.items) do
                    if item.itemID and item.count and item.identity then
                        list[#list + 1] = {
                            owner = owner, itemID = item.itemID, rank = item.rank, count = item.count,
                            expiresAt = entry.expiresAt, link = item.link, itemLink = item.link,
                            parcelID = entry.id, slot = item.slot,
                            live = owner == actor and open and ready and byID[entry.id] ~= nil or false,
                        }
                    end
                end
            end
        end
    end
    return list
end

function Storage.Count(itemID, rank)
    local count = 0
    for _, item in ipairs(Storage.Inventory()) do
        if sameItem(item, itemID, rank) then count = count + item.count end
    end
    return count
end

local function nextID()
    store.serial = store.serial + 1
    return ("%d-%d-%d"):format(Storage.Now(), store.serial, math.random(100000, 999999))
end

local process
local scanNeeded, ordersDirty, retryRequested
local unlockDeadline, retryNotBefore
local retryDelays = { 0.20, 0.50, 1, 2 }
local wakeTimer, wakeAt, wakeGeneration = nil, nil, 0

local function cancelWake()
    wakeGeneration = wakeGeneration + 1
    if wakeTimer then wakeTimer:Cancel() end
    wakeTimer, wakeAt = nil, nil
end

local function enqueue(delay)
    if not open or not C_Timer then return end
    delay = math.max(0, delay or 0.15)
    local due = (GetTime and GetTime() or Storage.Now()) + delay
    if wakeAt and wakeAt <= due then return end
    cancelWake()
    wakeAt = due
    local generation = wakeGeneration
    local function run()
        if not open or generation ~= wakeGeneration then return end
        wakeTimer, wakeAt = nil, nil
        process()
    end
    if C_Timer.NewTimer then
        wakeTimer = C_Timer.NewTimer(delay, run)
    elseif C_Timer.After then
        C_Timer.After(delay, run)
    end
end

function Storage.SetAutoRenew(enabled)
    if not store then return end
    store.autoRenew = enabled == true
    notify()
    enqueue()
end

local function report(key)
    status = key and FC.L[key] or nil
    notify()
    return false, status
end

local function commandPending()
    return C_Mail and C_Mail.IsCommandPending and C_Mail.IsCommandPending()
end

local function batchActive()
    local native = OpenAllMail or (InboxFrame and (InboxFrame.OpenAllMail or InboxFrame.OpenAllMailButton))
    if native and native.timeUntilNextRetrieval then return true end
    if C_Mail and C_Mail.IsOpeningAll and C_Mail.IsOpeningAll() then return true end
    return type(FluxUI_IsInboxBatchActive) == "function" and FluxUI_IsInboxBatchActive()
end

local function canAct()
    return open and ready and store and not pending and not commandPending() and not batchActive()
        and (not InCombatLockdown or not InCombatLockdown())
end

local function networkBusy()
    local followup = FC.NetworkFollowup
    return followup and ((followup.HasPendingMailPreparation and followup.HasPendingMailPreparation())
        or (followup.IsLocalMailPickupPending and followup.IsLocalMailPickupPending()))
end

local function begin(command, action, ...)
    command.deadline = Storage.Now() + 8
    pending = command
    local ok, result = pcall(action, ...)
    if not ok or result == false then pending = nil else notify() end
    enqueue(0.06)
    return pending ~= nil
end

local function send(id, transfer)
    local parcel = store.parcels[id]
    local sender, recipient = store.characters[parcel.sender], store.characters[parcel.recipient]
    local origins = relayOrigins(parcel)
    local kind = parcel.relay and "R" or #origins > 0 and "H" or "S"
    local subject = Wire and sender and Wire.Encode(id, kind, sender.address, recipient.address, origins)
    return begin({ kind = "send", id = id, transfer = transfer }, SendMail,
        FC.target == "forever" and not recipient.client and recipient.name or recipient.address, subject or SUBJECT .. id, "")
end

local function deposit(recipient, relay)
    if not canAct() or networkBusy() or not SendMail then return report("mailStorageUnavailable") end
    if Transfer.HasMoney() then return report("mailStorageBankOnly") end
    if not Transfer.CanAfford() then return report("mailStorageNoMoney") end
    local items = Transfer.Draft()
    if not next(items) then return report("mailStorageMissingAttachments") end
    local stackCount = 0
    for _, item in pairs(items) do
        if not item.identity or not item.count or item.count < 1 then
            return report("mailStorageAwaitingRefresh")
        end
        stackCount = stackCount + 1
    end
    local selected
    local recipients = Storage.Recipients(items)
    if relay then
        selected = RelayChoice and RelayChoice.Choose(recipients, store.characters, store.mailboxLocations, stackCount)
            or recipients[1]
    else
        local actual = mailboxAddress(recipient, store.characters[actor].realm)
        for _, character in ipairs(recipients) do
            if sameAddress(actual, character.address) then selected = character; break end
        end
    end
    if not selected then
        return report(#recipients == 0 and "mailStorageNoEligibleAlt" or "mailStorageUnknownCharacter")
    end
    local target = selected.key
    local endpoint = store.characters[target] or {}
    endpoint.name, endpoint.address, endpoint.realm = selected.name, selected.address, selected.realm
    endpoint.client, endpoint.region, endpoint.faction = selected.client, selected.region, selected.faction
    endpoint.ruleset, endpoint.networkRealm = selected.ruleset, selected.networkRealm
    endpoint.sameAccount = true
    endpoint.provisional = target:find(CONTACT_KEY, 1, true) == 1 or nil
    store.characters[target] = endpoint
    local id = nextID()
    store.parcels[id] = { sender = actor, recipient = target, createdAt = Storage.Now(), relay = relay or nil }
    if relay then store.relays[id] = true end
    if not send(id) then
        store.parcels[id] = nil
        store.relays[id] = nil
        return report("mailStorageSendFailed")
    end
    report("mailStorageSending")
    return true
end

function Storage.Deposit(recipient) return deposit(recipient, false) end
function Storage.DepositSelf() return deposit(nil, true) end

function Storage.SendNormal(recipient)
    if not (open and store and SendMailFrame and SendMailFrame:IsShown() and SendMailNameEditBox
        and type(recipient) == "string") or pending or commandPending() or networkBusy()
        or InCombatLockdown and InCombatLockdown() then return false end
    local sender = store.characters[actor]
    if not sender then return false end
    local address = mailboxAddress(recipient, sender.realm)
    for _, character in ipairs(Storage.Recipients({}, true)) do
        if character.normalEligible and sameAddress(address, character.address) then
            SendMailNameEditBox:SetText(character.address)
            local button = SendMailMailButton
            if button and button:IsEnabled() then
                local subject = SendMailSubjectEditBox and SendMailSubjectEditBox:GetText()
                local body = SendMailBodyEditBox and SendMailBodyEditBox:GetText()
                if subject and subject ~= "" or body and body ~= "" or Transfer.HasMoney() or next(Transfer.Draft()) then
                    button:Click()
                end
            end
            return true
        end
    end
    return report("mailStorageUnknownCharacter")
end

function Storage.CreateRequestSubject(recipient)
    if not (open and store and Wire and type(recipient) == "string") then return end
    local sender = store.characters[actor]
    if not sender then return end
    local address = mailboxAddress(recipient, sender.realm)
    if not address then return end
    for _, character in ipairs(Storage.Recipients({})) do
        if sameAddress(address, character.address) then
            return Wire.Encode(nextID(), "S", sender.address, character.address)
        end
    end
end

local function liveAttachment(id, slot)
    local index, attachments = find(id)
    if not index then return end
    local _, _, _, count = GetInboxItem(index, slot)
    return index, Transfer.Identity(GetInboxItemLink(index, slot)), count, attachments
end

local function attachmentChanged(item, identity, count, before, after)
    return identity ~= item.identity or count ~= item.count
        or type(before) == "number" and type(after) == "number" and after < before
end

local function completeInbox()
    local visible, totalCount = GetInboxNumItems()
    return visible ~= nil and (totalCount == nil or visible == totalCount)
end

local function readEnvelope(id, witnessed, requireEmpty)
    local index, attachments = find(id)
    if not index then
        if witnessed or completeInbox() then return EMPTY end
        return
    end
    if attachments ~= nil and (type(attachments) ~= "number" or attachments < 0 or attachments > RECEIVE_LIMIT) then return end
    if attachments == 0 then return EMPTY, index end
    if requireEmpty and attachments ~= nil then return end
    local items = {}
    for slot = 1, RECEIVE_LIMIT do
        local name, itemID, texture, count = GetInboxItem(index, slot)
        if name or itemID or texture then
            -- Classic may keep the letter and report a nil count after its last attachment.
            -- A visible attachment still wins over an empty header while data is updating.
            if attachments == nil then return end
            local link = GetInboxItemLink(index, slot)
            local identity = Transfer.Identity(link)
            if not identity or type(count) ~= "number" or count < 1 then return end
            items[#items + 1] = {
                parcelID = id, slot = slot, itemID = itemID, identity = identity, link = link, count = count,
            }
            if #items == attachments then return items, index end
        end
    end
    if attachments == nil then return EMPTY, index end
end

function Storage.FindCollectibleAttachment(itemID, needed)
    if not open or not ready or pending then return end
    local now, rows = Storage.Now(), collectible[itemID]
    if not rows or rows.untilTime <= now then return end
    needed = tonumber(needed) or 0
    local best, score, position
    for _, row in ipairs(rows) do
        local entry, item = row.entry, row.item
        local index = positions[entry.id]
        local parcel = store.parcels[entry.id]
        if index and entry.expiresAt > now and parcel and not parcel.portableUnverified and not parcel.renewing then
            local value = item.count <= needed and item.count or -item.count
            if not best or value > score or (value == score and (index < position
                or (index == position and item.slot < best.item.slot))) then
                best, score, position = row, value, index
            end
        end
    end
    if not best then return end
    local item = best.item
    local index, identity, count = liveAttachment(best.entry.id, item.slot)
    if index and identity == item.identity and count == item.count then
        return { index = index, slot = item.slot, count = count }
    end
    scanNeeded = true
    enqueue()
end

local function take(id, item, transfer)
    local index, identity, count, attachments = liveAttachment(id, item.slot)
    if not index or identity ~= item.identity or count ~= item.count then return end
    local command = {
        kind = "take", id = id, slot = item.slot, item = item, attachments = attachments, transfer = transfer,
    }
    if transfer then
        transfer.withdrawal = {
            parcelID = id, item = item, attachments = attachments, before = Transfer.BagCount(item.identity),
        }
    end
    if begin(command, TakeInboxItem, index, item.slot) then return true end
    if transfer then transfer.withdrawal = nil end
end

local function remainingSourceItems(transfer, id)
    local planned, wanted = {}, {}
    local first = #transfer.taken + 1
    for index = first, #transfer.items do
        local candidate = transfer.items[index]
        if candidate.parcelID ~= id then break end
        planned[#planned + 1], wanted[candidate.identity] = candidate, true
    end
    return planned, first, wanted
end

local function lootEnvelope(transfer, item)
    local id = item.parcelID
    local sources = transfer.pickupSources or transfer.sources
    if not (Envelope and AutoLootMailItem and Transfer.FreeBagSlots and id
        and sources and (sources[id] or transfer.pickupAll and sources[id] ~= nil)
        and not (transfer.singleOnly and transfer.singleOnly[id])) then return end
    local planned, first, wanted = remainingSourceItems(transfer, id)
    if #planned < 2 then return end
    if (Transfer.FreeBagSlots() or 0) < #planned
        and (not Transfer.FitStacks or Transfer.FitStacks(planned) ~= #planned) then return end
    local remaining, index = readEnvelope(id)
    local removed = remaining and Envelope.Compare(planned, remaining)
    if not index or not removed or #removed > 0 then return end
    transfer.envelopeWithdrawal = {
        id = id, first = first, items = planned, before = Transfer.BagStock(wanted),
    }
    if begin({ kind = "take-envelope", id = id, transfer = transfer }, AutoLootMailItem, index) then return true end
    transfer.envelopeWithdrawal = nil
end

function Storage.Take(id, slot)
    if not canAct() or networkBusy() then return report("mailStorageUnavailable") end
    local entry = byID[id]
    local active = store.transfers[actor]
    if not entry or entry.relay or includesSource(active, id) then return false end
    for _, item in ipairs(entry.items) do
        if item.slot == slot and item.identity and item.count then
            if take(id, item) then return true end
            return report("mailStoragePickupFailed")
        end
    end
    return false
end

local function returnable(index)
    return ReturnInboxItem and InboxItemCanDelete and not InboxItemCanDelete(index)
end

local function startReturn(entry, requested)
    if store.parcels[entry.id].portableUnverified then return false end
    local index = find(entry.id)
    if not index or not returnable(index) then return end
    if begin({ kind = "return", id = entry.id }, ReturnInboxItem, index) then
        setRenewing(store.parcels[entry.id], requested and "manual" or true)
        return true
    end
end

local bagWaitItems
local function waitForBagMetadata(item)
    local id = item.itemID
    if not id and type(item.identity) == "string" then id = tonumber(item.identity:match("^item:(%d+)")) end
    if type(id) ~= "number" or id <= 0 then return end
    bagWaitItems = bagWaitItems or {}
    bagWaitItems[id] = true
end

local function stackCounts(items)
    local quantities = {}
    for _, item in ipairs(items) do quantities[item.identity] = (quantities[item.identity] or 0) + item.count end
    return quantities
end

local function newShipment(recipient, sources, forward)
    local id = nextID()
    local relaySources
    if forward then
        relaySources = {}
        for sourceID, exhausted in pairs(sources) do
            if exhausted then relaySources[#relaySources + 1] = sourceID end
        end
    end
    store.parcels[id] = { sender = actor, recipient = recipient, createdAt = Storage.Now(), relaySources = relaySources }
    return id
end

local function nativePickupRows(drafts, last)
    local byParcel, order, items, sources = {}, {}, {}, {}
    for index = 1, last do
        for _, row in ipairs(drafts[index]) do
            local id = row.parcelID
            if not byParcel[id] then
                byParcel[id] = {}
                order[#order + 1] = id
            end
            local group = byParcel[id]
            group[#group + 1] = row
        end
    end
    for _, id in ipairs(order) do
        local group, entry = byParcel[id], byID[id]
        if not entry then return end
        table.sort(group, function(a, b) return a.slot > b.slot end)
        sources[id] = #group == #entry.items
        for _, row in ipairs(group) do items[#items + 1] = row end
    end
    return items, sources
end

local function bulkDraftPrefix(drafts)
    local left, closed, incomplete = {}, {}, 0
    for index, draft in ipairs(drafts) do
        for _, row in ipairs(draft) do
            local id = row.parcelID
            if left[id] == nil then
                local entry = byID[id]
                if not entry then return end
                left[id] = #entry.items
                incomplete = incomplete + 1
            end
            left[id] = left[id] - 1
            if left[id] == 0 then incomplete = incomplete - 1 end
            if left[id] < 0 then return end
        end
        if index > 1 and incomplete == 0 then closed[#closed + 1] = index end
    end
    -- A closed prefix contains every row of each touched source, so every pickup can be native bulk.
    local low, high, best, pickup, sources = 1, #closed
    while low <= high do
        local middle = math.floor((low + high) / 2)
        local rows, manifest = nativePickupRows(drafts, closed[middle])
        if rows and Transfer.FitStacks(rows) == #rows then
            best, pickup, sources, low = closed[middle], rows, manifest, middle + 1
        else
            high = middle - 1
        end
    end
    return pickup, sources, best
end

local function copyAmounts(amounts)
    local copy = {}
    for identity, quantity in pairs(amounts) do copy[identity] = quantity end
    return copy
end

local function describeDrafts(drafts, last, pickup)
    local held, left, result = stackCounts(pickup), {}, {}
    for _, row in ipairs(pickup) do left[row.parcelID] = (left[row.parcelID] or 0) + 1 end
    for index = 1, last do
        local rows, sources = drafts[index], {}
        result[index] = { rows = rows, sources = sources, carried = index > 1 and copyAmounts(held) or nil }
        for _, row in ipairs(rows) do
            local id, identity = row.parcelID, row.identity
            left[id] = left[id] - 1
            sources[id] = left[id] == 0
            local quantity = held[identity] - row.count
            held[identity] = quantity > 0 and quantity or nil
        end
    end
    return result
end

local function queueCarriedDrafts(transfer, drafts, recipient, forward)
    for index = 2, #drafts do
        local draft = drafts[index]
        local shipment = {
            source = draft.rows[1].parcelID, sources = draft.sources, items = draft.rows, taken = draft.rows,
            carried = draft.carried, baseline = transfer.baseline,
            outgoing = newShipment(recipient, draft.sources, forward),
        }
        transfer.followOn = shipment
        transfer = shipment
    end
end

local function sameDraftAmounts(first, second)
    local wanted, offered = stackCounts(first), stackCounts(second)
    for identity, count in pairs(wanted) do
        if offered[identity] ~= count then return false end
        offered[identity] = nil
    end
    return not next(offered)
end

local function startTransfer(entry, forward, reusePlan, fixedSource, routePlanning)
    local candidates = mailboxLanes and mailboxLanes[entry.id] or entries
    local now = Storage.Now()
    local function eligible(candidate)
        local relay = store.parcels[candidate.id]
        if not relay or relay.portableUnverified or completedWork and completedWork[candidate.id] then return false end
        if not forward then return true end
        return store.relays[candidate.id] and not relay.forwardedAt
    end
    local sortBatch = not fixedSource and (forward or entry.returned and not entry.relay)
    local plan = sortBatch and Packing.PlanRoute and Packing.PlanRoute(entry, candidates, SEND_LIMIT, now, eligible, routePlanning)
    local items, sources
    if plan and #plan > 0 then
        items, sources = nativePickupRows(plan, 1)
    else
        items, sources = Packing.Plan(entry, candidates, SEND_LIMIT, now, eligible, sortBatch)
    end
    if not items or #items == 0 then return false end
    local originalWidth = #items
    local fit = Transfer.FitStacks and Transfer.FitStacks(items)
    if fit == 0 or entry.relay and entry.returned and fit and fit < #items then
        local affected = fit == 0 and 1 or #items
        for index = 1, affected do waitForBagMetadata(items[index]) end
        if status ~= FC.L.mailStorageNoBagRoom then
            report("mailStorageNoBagRoom")
            if entry.relay then notifyRelay() end
        end
        return false
    elseif fit and fit < #items then
        local remainingSources = {}
        for index = 1, fit do
            local id = items[index].parcelID
            remainingSources[id] = sources[id]
        end
        for index = #items, fit + 1, -1 do
            local id = items[index].parcelID
            if remainingSources[id] ~= nil then remainingSources[id] = false end
            items[index] = nil
        end
        sources = remainingSources
    end
    local bulk, planned, pickupSources
    if sortBatch and AutoLootMailItem and Envelope and Transfer.FitStacks then
        if plan and #items == originalWidth then
            local last
            bulk, pickupSources, last = bulkDraftPrefix(plan)
            if bulk then
                planned = describeDrafts(plan, last, bulk)
                items, sources = planned[1].rows, planned[1].sources
            end
        end
        if not bulk and Packing.FastWholePlan and Packing.GroupingScore then
            local score = Packing.GroupingScore(items)
            local commands, bulkSources = 0, {}
            for _, item in ipairs(items) do
                local id = item.parcelID
                if not sources[id] or not bulkSources[id] then commands = commands + 1 end
                if sources[id] then bulkSources[id] = true end
            end
            if commands > 1 then
                local head = byID[items[1].parcelID] or entry
                local fast, fastSources, fastCommands = Packing.FastWholePlan(head, candidates, #items, now, eligible, score)
                if fast and #fast == #items and fastCommands < commands
                    and Packing.GroupingScore(fast) >= score and (not plan or sameDraftAmounts(items, fast))
                    and Transfer.FitStacks(fast) == #fast then
                    items, sources = fast, fastSources
                end
            end
        end
    end
    if reusePlan then
        for id in pairs(pickupSources or sources) do
            local index, attachments = find(id)
            if not index or not byID[id] or attachments ~= byID[id].count then return false, true end
        end
    end
    local transfer = { source = items[1].parcelID or entry.id, sources = sources, items = items, taken = {} }
    if forward or #items ~= #entry.items or sources[entry.id] ~= true then
        transfer.outgoing = newShipment(entry.sender, sources, forward)
    end
    if bulk then
        -- Collect complete source parcels, then stage the verified stacks in sorted drafts.
        transfer.items, transfer.pickupAll, transfer.draftTarget = bulk, true, stackCounts(items)
        transfer.pickupSources = pickupSources
    end
    transfer.baseline = Transfer.BagStock(stackCounts(transfer.items))
    if planned then queueCarriedDrafts(transfer, planned, entry.sender, forward) end
    if not entry.relay then
        for id in pairs(pickupSources or sources) do setRenewing(store.parcels[id], true) end
    end
    store.transfers[actor], bagWaitItems = transfer, nil
    report(nil)
    enqueue(0)
    return true
end

function Storage.Renew(id)
    if not canAct() or networkBusy() then return report("mailStorageUnavailable") end
    if store.parcels[id] and store.parcels[id].portableUnverified then return report("mailStorageVerifyAlt") end
    local entry = byID[id]
    if not entry or entry.relay or not entry.complete or #entry.items == 0 or #entry.items > SEND_LIMIT then
        return report("mailStorageAwaitingRefresh")
    end
    if entry.returned then
        if store.transfers[actor] or not Transfer.DraftReady({}) then return report("mailStorageDraftBusy") end
        if startTransfer(entry, nil, nil, true) then return true end
        return report("mailStorageParcelExpired")
    end
    if startReturn(entry, true) then return true end
    return report("mailStorageUnavailable")
end

local staged = {}
local stagedOwner, reopeningDraft, attachmentDeadline
local postSendStock, postSendDeadline
function _G.FluxLogistics_IsStorageMailBusy()
    local transfer = store and store.transfers[actor]
    return open == true and (pending ~= nil or (#staged > 0 and transfer and not transfer.paused)) or false
end
Storage.IsBusy = _G.FluxLogistics_IsStorageMailBusy

local function pauseTransfer(transfer, reason, keepDraft)
    if not keepDraft then
        Transfer.Unstage(staged)
        staged = {}
        transfer.staged, transfer.attaching = nil, nil
        transfer.postSendStock = nil
        stagedOwner, reopeningDraft, attachmentDeadline = nil, nil, nil
    end
    transfer.paused, transfer.pauseReason = true, reason
    retryRequested, unlockDeadline, retryNotBefore = nil, nil, nil
    local transient = reason == "mailStoragePickupFailed" and not transfer.withdrawal or reason == "mailStorageSendFailed"
    if transient and not transfer.sending then
        local attempt = (tonumber(transfer.retriedNoChange) or 0) + 1
        local delay = retryDelays[attempt]
        if delay then
            transfer.retriedNoChange = attempt
            retryRequested = true
            retryNotBefore = (GetTime and GetTime() or Storage.Now()) + delay
            enqueue(delay)
        end
    end
    report(reason)
    if store.relays[transfer.source] then notifyRelay() end
end

local function recordReceipts(transfer, items, before)
    local alreadyTaken = stackCounts(transfer.taken)
    local verified = transfer.verifiedBaseline or {}
    transfer.verifiedBaseline = verified
    for _, item in ipairs(items) do
        local identity = item.identity
        if not alreadyTaken[identity] and verified[identity] == nil then
            verified[identity] = before[identity] or 0
        end
        transfer.taken[#transfer.taken + 1] = { identity = identity, count = item.count }
    end
end

local function reconcileWithdrawal(transfer, witnessed, removed)
    local withdrawal = transfer.withdrawal
    if not withdrawal then return true end
    local item = withdrawal.item
    if not removed then
        local index, identity, count, attachments = liveAttachment(withdrawal.parcelID or transfer.source, item.slot)
        if index and not attachmentChanged(item, identity, count, withdrawal.attachments, attachments) then return false end
        if not index and not witnessed and not completeInbox() then return false end
    end
    if Transfer.BagCount(item.identity) - withdrawal.before < item.count then return false end
    recordReceipts(transfer, {item}, {[item.identity] = withdrawal.before})
    transfer.withdrawal = nil
    return true
end

local function reconcileEnvelope(transfer, witnessed, allowPartial, requireProgress)
    local proof = transfer.envelopeWithdrawal
    if not proof then return true end
    local live = proof.empty and EMPTY or readEnvelope(proof.id, witnessed, not allowPartial)
    if not (live and Envelope) then return false end
    if #live == 0 then proof.empty = true end
    local removed, remaining = Envelope.Compare(proof.items, live)
    if not removed or (#remaining > 0 and (not allowPartial or requireProgress and #removed == 0)) then return false end
    local expected = stackCounts(removed)
    if next(expected) then
        local carried = Transfer.BagStock(expected)
        for identity, count in pairs(expected) do
            if (carried[identity] or 0) - (proof.before[identity] or 0) < count then return false end
        end
    end
    local items = {}
    for index = 1, proof.first - 1 do items[index] = transfer.items[index] end
    for _, item in ipairs(removed) do
        items[#items + 1] = item
    end
    if #removed > 0 then recordReceipts(transfer, removed, proof.before) end
    for _, item in ipairs(remaining) do items[#items + 1] = item end
    for index = proof.first + #proof.items, #transfer.items do items[#items + 1] = transfer.items[index] end
    if #remaining > 0 and #removed == 0 then
        -- Fall back to individual attachments only when a bulk attempt made no progress.
        transfer.singleOnly = transfer.singleOnly or {}
        transfer.singleOnly[proof.id] = true
    end
    transfer.items, transfer.envelopeWithdrawal = items, nil
    return true
end

local function recoverInterruptedEnvelope(transfer, item)
    local id = item.parcelID
    -- Older versions could discard a bulk receipt before the client exposed the pickup.
    -- Only recover an attempted, unexpired source when its exact missing stacks are in the bags.
    if not (id and Envelope and transfer.baseline and transfer.singleOnly and transfer.singleOnly[id]) then return end
    local parcel = store.parcels[id]
    local expiresAt = parcel and (parcel.returnedAt and parcel.returnExpiresAt or parcel.expectedReturnAt)
    if not expiresAt or expiresAt <= Storage.Now() then return end
    local planned, first, wanted = remainingSourceItems(transfer, id)
    local before, collected = {}, stackCounts(transfer.taken)
    for identity in pairs(wanted) do
        before[identity] = (transfer.baseline[identity] or 0) + (collected[identity] or 0)
    end
    transfer.envelopeWithdrawal = { id = id, first = first, items = planned, before = before }
    if reconcileEnvelope(transfer, false, true, true) then
        transfer.singleOnly[id] = nil
        return true
    end
    transfer.envelopeWithdrawal = nil
end

local function repairLegacyBaseline(transfer)
    -- Older relays could plan their next batch while the bag API still included a just-sent draft.
    -- Only rebase an intact, fully verified batch created immediately after a confirmed shipment.
    if transfer.verifiedBaseline or transfer.pauseReason ~= "mailStorageResumeFailed"
        or transfer.sending or transfer.attaching or transfer.withdrawal or transfer.envelopeWithdrawal
        or #transfer.taken == 0 or #transfer.taken ~= #transfer.items
        or not store.relays[transfer.source] or not Transfer.DraftReady(EMPTY) then return end
    local outgoing = transfer.outgoing
    local shipment = outgoing and store.parcels[outgoing]
    if not shipment or shipment.sender ~= actor or type(shipment.createdAt) ~= "number" then return end
    local taken, planned = stackCounts(transfer.taken), stackCounts(transfer.items)
    local carried = Transfer.BagStock(taken)
    local corrected, neededRepair = {}, false
    for identity, quantity in pairs(taken) do
        local extra = (carried[identity] or 0) - quantity
        if planned[identity] ~= quantity or extra < 0 then return end
        local baseline = transfer.baseline and transfer.baseline[identity] or 0
        corrected[identity] = math.min(baseline, extra)
        neededRepair = neededRepair or corrected[identity] < baseline
    end
    for identity in pairs(planned) do if not taken[identity] then return end end
    if not neededRepair then return end
    for id, parcel in pairs(store.parcels) do
        if id ~= outgoing and parcel.sender == actor and parcel.recipient == shipment.recipient
            and type(parcel.relaySources) == "table" and type(parcel.sentAt) == "number"
            and parcel.sentAt <= shipment.createdAt and shipment.createdAt - parcel.sentAt <= 5 then
            transfer.verifiedBaseline = corrected
            return
        end
    end
end

local function verifyBags(transfer, draft)
    local needed = stackCounts(transfer.taken)
    local draftTarget = transfer.draftTarget
    if transfer.carried then
        -- Later drafts keep quantity totals for the reserved stock without duplicating source rows.
        draftTarget = needed
        needed = copyAmounts(transfer.carried)
    end
    local outgoing = draftTarget and {}
    if outgoing then
        for identity, count in pairs(draftTarget) do outgoing[identity] = count end
    end
    for _, item in ipairs(draft or staged) do
        if not needed[item.identity] then return end
        needed[item.identity] = needed[item.identity] - item.count
        if outgoing then
            local quantity = outgoing[item.identity]
            if not quantity or quantity < item.count then return end
            outgoing[item.identity] = quantity - item.count
        end
    end
    local carried, slots = Transfer.BagStock(needed, true)
    for identity, count in pairs(needed) do
        local baseline = transfer.verifiedBaseline and transfer.verifiedBaseline[identity]
        if baseline == nil then baseline = transfer.baseline and transfer.baseline[identity] or 0 end
        if count < 0 or (carried[identity] or 0) < count + baseline then return end
    end
    return outgoing or needed, slots, carried
end

local function settleDraft(transfer)
    if stagedOwner ~= transfer then
        staged = transfer.staged or {}
        stagedOwner, transfer.staged = transfer, staged
        reopeningDraft, attachmentDeadline = #staged > 0 or transfer.attaching ~= nil, nil
    end
    if reopeningDraft and Transfer.DraftReady(EMPTY) and verifyBags(transfer, EMPTY) then
        -- Closing the mailbox may return an owned draft to the bags.
        staged, reopeningDraft, attachmentDeadline = {}, nil, nil
        transfer.staged, transfer.attaching = staged, nil
    end
    local intent = transfer.attaching
    if not intent then
        if reopeningDraft and Transfer.DraftReady(staged) then reopeningDraft = nil end
        return true
    end
    local confirmed = Transfer.ConfirmAttachment(staged, intent)
    if confirmed then
        transfer.attaching, reopeningDraft, attachmentDeadline = nil, nil, nil
        if status == FC.L.mailStorageDraftVerifying then
            report(nil)
            if store.relays[transfer.source] then notifyRelay() end
        end
        return true
    end
    if confirmed == false then
        pauseTransfer(transfer, "mailStorageDraftBusy", true)
        return false
    end
    local now = GetTime and GetTime() or Storage.Now()
    attachmentDeadline = attachmentDeadline or now + 1
    if now >= attachmentDeadline and Transfer.DraftReady(staged) and verifyBags(transfer) then
        transfer.attaching, reopeningDraft, attachmentDeadline = nil, nil, nil
        return true
    end
    if status ~= FC.L.mailStorageDraftVerifying then
        report("mailStorageDraftVerifying")
        if store.relays[transfer.source] then notifyRelay() end
    end
    if transfer.paused then retryRequested = true end
    enqueue(now < attachmentDeadline and 0.06 or 0.5)
    return false
end

local function readyToAttach(needed, slots)
    for identity, count in pairs(needed) do
        local unlocked = 0
        for _, slot in ipairs(slots[identity] or EMPTY) do unlocked = unlocked + slot.count end
        if unlocked < count then return false end
    end
    return true
end

local function continueTransfer(transfer)
    if not settleDraft(transfer) then return end
    if not Transfer.DraftReady(staged) then
        if status ~= FC.L.mailStorageDraftBusy then report("mailStorageDraftBusy") end
        return
    end
    if transfer.withdrawal and not reconcileWithdrawal(transfer) then
        pauseTransfer(transfer, "mailStorageResumeFailed")
        return
    end
    if transfer.envelopeWithdrawal and not reconcileEnvelope(transfer, false, true) then
        pauseTransfer(transfer, "mailStoragePickupFailed")
        return
    end
    local item = transfer.items[#transfer.taken + 1]
    if item then
        if lootEnvelope(transfer, item) then return end
        if not take(item.parcelID or transfer.source, item, transfer) then
            if recoverInterruptedEnvelope(transfer, item) then
                enqueue(0)
            else
                pauseTransfer(transfer, "mailStoragePickupFailed")
            end
        end
        return
    end
    local needed, slots, carried = verifyBags(transfer)
    if not needed then pauseTransfer(transfer, "mailStorageResumeFailed"); return end
    if not readyToAttach(needed, slots) then
        local clock = GetTime and GetTime() or Storage.Now()
        unlockDeadline = unlockDeadline or clock + 2
        if clock < unlockDeadline then
            if status ~= FC.L.mailStorageBagLocked then report("mailStorageBagLocked") end
            enqueue(0.06)
        else
            pauseTransfer(transfer, "mailStorageBagLocked")
        end
        return
    end
    unlockDeadline = nil
    if not transfer.postSendStock then
        transfer.postSendStock = {}
        for identity, quantity in pairs(needed) do
            transfer.postSendStock[identity] = (carried[identity] or 0) - quantity
        end
    end
    local identities = {}
    for identity in pairs(needed) do identities[#identities + 1] = identity end
    table.sort(identities)
    for _, identity in ipairs(identities) do
        local count = needed[identity]
        while count > 0 do
            local attached, awaiting = Transfer.Attach(staged, { identity = identity, count = count }, slots[identity], transfer)
            if awaiting then enqueue(0); return end
            if not attached then pauseTransfer(transfer, "mailStorageResumeFailed"); return end
            count = count - attached
        end
    end
    if not Transfer.DraftReady(staged) then pauseTransfer(transfer, "mailStorageDraftBusy"); return end
    if not Transfer.CanAfford() then
        transfer.postage = GetSendMailPrice and GetSendMailPrice()
        pauseTransfer(transfer, "mailStorageNoMoney")
        return
    end
    if send(transfer.outgoing or transfer.source, transfer) then
        transfer.sending = true
        report(store.relays[transfer.source] and transfer.outgoing and "mailStorageRelayForwarding" or "mailStorageSending")
    else
        pauseTransfer(transfer, "mailStorageSendFailed")
    end
end

local function resumeTransfer(transfer)
    if not settleDraft(transfer) then return false end
    if not Transfer.DraftReady(staged) then return report("mailStorageDraftBusy") end
    if transfer.pauseReason == "mailStorageNoMoney" and transfer.postage and GetMoney and GetMoney() < transfer.postage then
        return false
    end
    if transfer.withdrawal then
        local item = transfer.withdrawal.item
        local _, identity, count, attachments = liveAttachment(transfer.withdrawal.parcelID or transfer.source, item.slot)
        if not attachmentChanged(item, identity, count, transfer.withdrawal.attachments, attachments) then
            transfer.withdrawal = nil
        elseif not reconcileWithdrawal(transfer) then
            return false
        end
    end
    if transfer.envelopeWithdrawal and not reconcileEnvelope(transfer, false, true) then return false end
    repairLegacyBaseline(transfer)
    local item = transfer.items[#transfer.taken + 1]
    if item and recoverInterruptedEnvelope(transfer, item) then item = transfer.items[#transfer.taken + 1] end
    if item and Transfer.FitStacks and Transfer.FitStacks({item}) == 0 then
        waitForBagMetadata(item)
        return report("mailStorageNoBagRoom")
    end
    bagWaitItems = nil
    transfer.paused, transfer.pauseReason, transfer.postage, nextAction = nil, nil, nil, nil
    report(nil)
    if store.relays[transfer.source] then notifyRelay() end
    continueTransfer(transfer)
    return true
end

function Storage.Resume()
    if not canAct() or networkBusy() then return report("mailStorageUnavailable") end
    local transfer = store.transfers[actor]
    if not transfer or not transfer.paused or transfer.sending then return report("mailStorageResumeFailed") end
    return resumeTransfer(transfer)
end

function Storage.ResumeRelay(id)
    local transfer = store and store.transfers[actor]
    if not includesSource(transfer, id) or not store.relays[id] then return false end
    return Storage.Resume()
end

local function resolve()
    if not pending or commandPending() and not (not open and pending.kind == "send" and pending.success) then return end
    local command = pending
    local now = Storage.Now()
    local failed = now >= command.deadline or command.failed
        and (not command.failedAt or (GetTime and GetTime() or now) - command.failedAt >= 0.25)
    if command.kind == "take-envelope" then
        if reconcileEnvelope(command.transfer, command.succeeded, command.succeeded or command.failed or failed, not failed) then
            pending, command.transfer.retriedNoChange = nil, nil
            report(nil)
        elseif failed then
            pending = nil
            pauseTransfer(command.transfer, "mailStoragePickupFailed")
        end
    elseif command.kind == "take" then
        local index, identity, count, attachments = liveAttachment(command.id, command.slot)
        local removed = (index or command.succeeded or completeInbox())
            and attachmentChanged(command.item, identity, count, command.attachments, attachments)
        if removed and (not command.transfer or reconcileWithdrawal(command.transfer, command.succeeded, true)) then
            pending = nil
            if command.transfer then command.transfer.retriedNoChange = nil end
            report(nil)
        elseif failed then
            pending = nil
            if command.transfer then
                if not removed then command.transfer.withdrawal = nil end
                pauseTransfer(command.transfer, "mailStoragePickupFailed")
            else
                report("mailStoragePickupFailed")
                nextAction = Storage.Now() + 15
            end
        end
    elseif command.kind == "return" then
        if (total == loaded or command.succeeded) and not find(command.id) then
            if store.mailboxes[actor] then store.mailboxes[actor][command.id] = nil end
            if completedWork then completedWork[command.id], advanceMailboxWork = true, true end
            pending = nil
            scanNeeded = true
            enqueue(0)
            report("mailStorageReturned")
        elseif failed then
            setRenewing(store.parcels[command.id], nil)
            pending = nil
            nextAction = Storage.Now() + 15
            report("mailStorageUnavailable")
        end
    else
        local sent = command.success or open and command.succeeded and not command.failed and not next(Transfer.Draft())
        if not sent and not failed then return end
        local transfer = command.transfer
        pending = nil
        if sent then
            local parcel = store.parcels[command.id]
            local relayChanged = recordSend(parcel, command.id, Storage.Now(), transfer)
            recordFreeSlots(store.characters[actor])
            if transfer then
                store.transfers[actor], staged = transfer.followOn, {}
                stagedOwner, reopeningDraft, attachmentDeadline = nil, nil, nil
                postSendStock = transfer.postSendStock
                postSendDeadline = (GetTime and GetTime() or Storage.Now()) + 0.75
                if completedWork then
                    advanceMailboxWork = not transfer.followOn
                    for sourceID, exhausted in pairs(transfer.sources or {[transfer.source] = true}) do
                        if exhausted then
                            completedWork[sourceID] = true
                        else
                            advanceMailboxWork = false
                        end
                    end
                end
                scanNeeded = true
                enqueue(0)
                if open and SetSendMailShowing and (not SendMailFrame or not SendMailFrame:IsShown()) then
                    SetSendMailShowing(false)
                end
            end
            report(nil)
            if relayChanged then notifyRelay() end
        elseif transfer then
            -- An intact outgoing draft or an explicit failure confirms it is safe to retry.
            -- Otherwise the recipient's next scan confirms delivery.
            if command.failed or (#staged > 0 and Transfer.DraftReady(staged)) then transfer.sending = nil end
            pauseTransfer(transfer, "mailStorageSendFailed", transfer.sending)
        else
            local relayChanged = store.relays[command.id]
            if command.failed then
                store.parcels[command.id], store.relays[command.id] = nil, nil
            end
            report("mailStorageSendFailed")
            if relayChanged then notifyRelay() end
        end
    end
end

local function awaitMail()
    if not pending then return false end
    local remaining = pending.deadline + 2 - Storage.Now()
    if remaining <= 0 and status ~= FC.L.mailStorageNativeBusy then
        local transfer = pending.transfer
        report("mailStorageNativeBusy")
        if transfer and store.relays[transfer.source] then notifyRelay() end
    end
    enqueue(remaining > 8 and 0.06 or remaining > 0 and 0.15 or 0.5)
    return true
end

local function awaitPostSendBags()
    if not postSendStock then return false end
    local clock = GetTime and GetTime() or Storage.Now()
    if clock < postSendDeadline then
        local observed = Transfer.BagStock(postSendStock)
        for identity, expected in pairs(postSendStock) do
            if (observed[identity] or 0) > expected then enqueue(0.06); return true end
        end
    end
    postSendStock, postSendDeadline = nil, nil
    return false
end

process = function()
    if not open or not ready then return end
    local transfer = store.transfers[actor]
    -- In-flight work verifies its live envelope and bag delta. Rebuild the
    -- rest of the inbox after this batch yields or finishes.
    if transfer and not transfer.paused and (not transfer.sending or pending and pending.transfer == transfer) then
        resolve()
        if awaitMail() or awaitPostSendBags() then return end
        transfer = store.transfers[actor]
        if transfer and not transfer.paused and not transfer.sending then
            if canAct() and not networkBusy() then
                continueTransfer(transfer)
            elseif not InCombatLockdown or not InCombatLockdown() then
                enqueue(0.15)
            end
            return
        end
    end
    if transfer and transfer.paused and not transfer.sending and retryRequested then
        local remaining = retryNotBefore and retryNotBefore - (GetTime and GetTime() or Storage.Now())
        if remaining and remaining > 0 then
            enqueue(remaining)
        elseif canAct() and not networkBusy() then
            retryRequested, retryNotBefore = nil, nil
            if resumeTransfer(transfer) then return end
        elseif not InCombatLockdown or not InCombatLockdown() then
            enqueue(0.15)
        end
    end
    if awaitPostSendBags() then return end
    local reusePlan = advanceMailboxWork and scanNeeded and not transfer and not pending and not ordersDirty
        and canAct() and not networkBusy()
    advanceMailboxWork = nil
    local restartScan = scanNeeded and not reusePlan
    if restartScan then scanNeeded, scanState = nil, nil end
    if restartScan or scanState then
        local finished, refreshItems = scan()
        if not finished then enqueue(0); return end
        if Packing.BuildMailboxPlan then
            if mailboxPlanEntries ~= entries then
                mailboxWork, mailboxLanes = Packing.BuildMailboxPlan(entries)
                mailboxPlanEntries = entries
            end
            completedWork = {}
        end
        if refreshItems then scanNeeded = true; enqueue() end
        local followup = FC.NetworkFollowup
        ordersDirty = Storage.HasCollectibleStock()
            or followup and followup.IsLocalMailPickupPending and followup.IsLocalMailPickupPending()
    end
    resolve()
    if awaitMail() or awaitPostSendBags() then return end
    local now = Storage.Now()
    transfer = store.transfers[actor]
    if not transfer and #entries == 0 and not ordersDirty then return end
    if nextAction and nextAction > now then enqueue(nextAction - now); return end
    if not canAct() then
        if not InCombatLockdown or not InCombatLockdown() then enqueue(0.75) end
        return
    end
    local orders = FC.NetworkOrders
    if ordersDirty then
        ordersDirty = nil
        if orders and orders.CollectStorageSupply and orders.CollectStorageSupply() then
            ordersDirty = true
            enqueue(0.5)
            return
        end
    end
    if networkBusy() then
        if transfer or #entries > 0 then enqueue(1) end
        return
    end
    if transfer and not transfer.paused and not transfer.sending then
        continueTransfer(transfer)
        return
    end
    local autoRenew = store.autoRenew ~= false
    local nextRenewal, routePlanning
    if not transfer then bagWaitItems = nil end
    for _, entry in ipairs(mailboxWork or entries) do
        if (not completedWork or not completedWork[entry.id]) and entry.complete and #entry.items > 0 and #entry.items <= SEND_LIMIT
            and entry.expiresAt and entry.expiresAt > now then
            if entry.returned then
                local requested = store.parcels[entry.id].renewing == "manual"
                if (autoRenew or requested or store.relays[entry.id]) and not transfer and Transfer.DraftReady({}) then
                    if not requested and not entry.relay and not routePlanning then routePlanning = {} end
                    local started, stale = startTransfer(entry, nil, reusePlan, requested, routePlanning)
                    if started then return end
                    if stale then enqueue(0); return end
                end
            elseif entry.relay then
                if store.relays[entry.id] and not transfer and Transfer.DraftReady({}) then
                    if not routePlanning then routePlanning = {} end
                    local started, stale = startTransfer(entry, true, reusePlan, nil, routePlanning)
                    if started then return end
                    if stale then enqueue(0); return end
                end
            elseif autoRenew then
                local waiting = entry.expiresAt - RENEW_BEFORE - now
                if waiting <= 0 then
                    if reusePlan then
                        local index, attachments = find(entry.id)
                        if not index or attachments ~= entry.count then enqueue(0); return end
                    end
                    if startReturn(entry) then return end
                elseif not nextRenewal or waiting < nextRenewal then
                    nextRenewal = waiting
                end
            end
        end
    end
    if reusePlan then enqueue(0)
    elseif nextRenewal then enqueue(math.min(nextRenewal, DAY)) end
end

local openOnlyEvents = {
    "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "CURSOR_UPDATE", "GET_ITEM_INFO_RECEIVED",
    "PLAYER_REGEN_ENABLED", "PLAYER_MONEY",
}

local function relayIsExpected()
    for id in pairs(store.relays) do
        local parcel = store.parcels[id]
        if parcel and not parcel.forwardedAt and (parcel.sender == actor or parcel.recipient == actor) then return true end
    end
end

local function wakeTransfer(trigger)
    if not open or not ready then return end
    local transfer = store.transfers[actor]
    if transfer and transfer.paused and not transfer.sending then
        local reason = transfer.pauseReason
        if not reason or reason == "mailStoragePickupFailed" and (trigger == "BAG_UPDATE_DELAYED"
                or trigger == "ITEM_LOCK_CHANGED" or trigger == "PLAYER_REGEN_ENABLED")
            or reason == "mailStorageNoMoney" and trigger == "PLAYER_MONEY"
            or reason == "mailStorageBagLocked" and (trigger == "ITEM_LOCK_CHANGED" or trigger == "BAG_UPDATE_DELAYED")
            or reason == "mailStorageResumeFailed" and (trigger == "draft" or trigger == "CURSOR_UPDATE"
                or trigger == "BAG_UPDATE_DELAYED" or trigger == "ITEM_LOCK_CHANGED" or trigger == "MAIL_SEND_INFO_UPDATE")
            or reason == "mailStorageSendFailed" and (trigger == "draft" or trigger == "PLAYER_MONEY"
                or trigger == "PLAYER_REGEN_ENABLED" or trigger == "BAG_UPDATE_DELAYED")
            or reason == "mailStorageDraftBusy" then
            retryRequested = true
        end
    end
    if transfer or hasReturned or hasRelay then enqueue(0) end
end

local hookedDraftFields = false
local function watchDraftFields()
    if hookedDraftFields or not SendMailNameEditBox or not SendMailNameEditBox.HookScript then return end
    hookedDraftFields = true
    for _, box in pairs({ SendMailNameEditBox, SendMailSubjectEditBox, SendMailBodyEditBox }) do
        if box.HookScript then box:HookScript("OnTextChanged", function() wakeTransfer("draft") end) end
    end
end

local function registerEvent(frame, eventName)
    if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(eventName) then
        frame:RegisterEvent(eventName)
    end
end

local function event(frame, eventName, itemID, itemSuccess)
    if not store or not store.characters[actor] then return end
    if pending and pending.kind == "send" then
        if eventName == "MAIL_SEND_SUCCESS" then
            pending.success = true
            if not open then resolve(); return end
        elseif eventName == "MAIL_FAILED" and not open and itemID == nil then
            pending.failed = true
            resolve()
            return
        end
    end
    if eventName == "PLAYER_LOGOUT" then
        recordFreeSlots(store.characters[actor])
        if RelayChoice then RelayChoice.RecordLogout(store.characters[actor], open == true, Storage.Now()) end
    elseif eventName == "UPDATE_PENDING_MAIL" then
        if scanState then scanState.known = false end
        setUnreadOrdinary(nil)
    elseif eventName == "MAIL_SHOW" then
        cancelWake()
        open, ready, status = true, false, nil
        scanNeeded, scanState, ordersDirty, bagWaitItems = nil, nil, nil, nil
        local transfer = store.transfers[actor]
        retryRequested = transfer ~= nil
        if transfer then transfer.retriedNoChange = nil end
        if pending and pending.kind == "send"
            or transfer and not transfer.sending and #transfer.taken == #transfer.items
                and not transfer.withdrawal and not transfer.envelopeWithdrawal then
            -- A verified draft already in bags can send even when an empty inbox has no update to deliver.
            ready = true
            enqueue(0)
        end
        watchDraftFields()
        recordFreeSlots(store.characters[actor])
        if RelayChoice then RelayChoice.RecordMailbox(store.characters[actor], store.mailboxLocations, Storage.Now()) end
        for _, name in ipairs(openOnlyEvents) do registerEvent(frame, name) end
        notify()
        if next(store.relays) then notifyRelay() end
    elseif eventName == "MAIL_CLOSED" then
        open, ready = false, false
        recordFreeSlots(store.characters[actor])
        cancelWake()
        if frame.UnregisterEvent then
            for _, name in ipairs(openOnlyEvents) do frame:UnregisterEvent(name) end
        end
        if pending and pending.kind == "send" and pending.success then resolve() end
        if pending and pending.kind ~= "send" then pending = nil end
        staged, nextAction = {}, nil
        stagedOwner, reopeningDraft, attachmentDeadline = nil, nil, nil
        postSendStock, postSendDeadline = nil, nil
        scanNeeded, scanState, ordersDirty, retryRequested, unlockDeadline, bagWaitItems = nil, nil, nil, nil, nil, nil
        retryNotBefore = nil
        hasReturned, hasRelay, hasIncomplete = nil, nil, nil
        entries, bankEntries, byID, positions, loaded, total = {}, {}, {}, {}, 0, 0
        mailboxWork, mailboxLanes, mailboxPlanEntries, completedWork, advanceMailboxWork = nil, nil, nil, nil, nil
        local wasCollectible = collectibleUntil > 0
        rebuildCollectible()
        if wasCollectible then FC:Emit("MAIL_STORAGE_STOCK_CHANGED") end
        notify()
        if next(store.relays) then notifyRelay() end
    elseif open and eventName == "MAIL_INBOX_UPDATE" then
        ready, scanNeeded = true, true
        local transfer = store.transfers[actor]
        if transfer and transfer.paused and not transfer.sending
            and (transfer.withdrawal or transfer.envelopeWithdrawal or transfer.pauseReason == "mailStoragePickupFailed") then
            retryRequested = true
        end
        if pending or transfer or relayIsExpected() then enqueue(0) else enqueue() end
    elseif open and ready and eventName == "GET_ITEM_INFO_RECEIVED" then
        if scanState then
            scanState.itemInfoUpdated = true
        elseif hasIncomplete then
            scanNeeded = true
            enqueue()
        end
        if itemSuccess ~= false and type(itemID) == "number" and bagWaitItems and bagWaitItems[itemID] then
            bagWaitItems[itemID] = nil
            if not next(bagWaitItems) then bagWaitItems = nil end
            local transfer = store.transfers[actor]
            if transfer and transfer.paused and not transfer.sending then retryRequested = true end
            wakeTransfer(eventName)
        end
    elseif open and ready then
        if eventName == "MAIL_FAILED" and pending then
            pending.failed = true
            if pending.kind == "take" or pending.kind == "take-envelope" then
                -- A per-item refusal can arrive before a bulk pickup's other bag and inbox updates.
                pending.failedAt = pending.failedAt or (GetTime and GetTime() or Storage.Now())
            end
        end
        if eventName == "MAIL_SUCCESS" and pending then
            pending.succeeded = true
            if pending.kind ~= "send" then scanNeeded = true end
        end
        if eventName == "BAG_UPDATE_DELAYED" and Storage.HasCollectibleStock() then
            ordersDirty = true
        end
        if eventName == "BAG_UPDATE_DELAYED" or eventName == "MAIL_SEND_INFO_UPDATE" or eventName == "MAIL_SEND_SUCCESS"
            or eventName == "CURSOR_UPDATE" or eventName == "PLAYER_MONEY" or eventName == "PLAYER_REGEN_ENABLED"
            or eventName == "ITEM_LOCK_CHANGED" then
            wakeTransfer(eventName)
        end
        if pending or ordersDirty or eventName == "PLAYER_REGEN_ENABLED" then enqueue(0) end
    end
end

local function identifyConfirmedAlt(character)
    for key, contact in pairs(store.characters) do
        if key ~= actor and contact.provisional and sameAddress(contact.address, character.address)
            and contact.client == character.client and contact.region == character.region
            and (character.client ~= "forever" or sameAddress(contact.ruleset, character.ruleset)
                or not contact.ruleset and not character.ruleset) then
            -- The named contact was usable before login. Give its existing parcels the verified player key.
            for _, parcel in pairs(store.parcels) do
                if parcel.sender == key then parcel.sender = actor end
                if parcel.recipient == key then parcel.recipient = actor end
            end
            store.characters[key] = nil
        end
    end
end

FC:On("READY", function()
    local db = FC.state.db
    db.mailStorage = type(db.mailStorage) == "table" and db.mailStorage or {}
    store, actor = db.mailStorage, FC.state.characterKey
    renewalCount = nil
    for _, key in ipairs({ "characters", "parcels", "mailboxes", "transfers", "relays", "mailboxLocations" }) do
        store[key] = type(store[key]) == "table" and store[key] or {}
    end
    store.serial = tonumber(store.serial) or 0
    local first, second
    if UnitName then first, second = UnitName("player") end
    local name = mailboxName(first, second)
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not realm or realm == "" then realm = GetRealmName and GetRealmName() end
    local fullName = mailboxAddress(name, realm)
    if not fullName then return end
    local character = store.characters[actor]
    if not character then
        character = {}
    elseif not sameAddress(fullName, character.address) then
        if FC.target == "forever" and sameAddress(address(first, realm), character.address) then
            character.legacyAddress = character.address
        else
            character = {}
        end
    end
    character.address, character.name, character.realm = fullName, name, realm
    character.sameAccount, character.provisional = true, nil
    if Roster then Roster.Capture(character) end
    if RelayChoice then RelayChoice.RecordLogin(character, Storage.Now()) end
    recordFreeSlots(character)
    store.characters[actor] = character
    identifyConfirmedAlt(character)
    if not (GetInboxNumItems and GetInboxHeaderInfo and GetInboxItem and GetInboxItemLink and TakeInboxItem
        and GetSendMailItem and GetSendMailItemLink and ClickSendMailItemButton) then return end
    local frame = CreateFrame("Frame")
    for _, eventName in ipairs({
        "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_SUCCESS", "MAIL_FAILED",
        "MAIL_SEND_INFO_UPDATE", "MAIL_SEND_SUCCESS", "UPDATE_PENDING_MAIL",
    }) do
        registerEvent(frame, eventName)
    end
    if RelayChoice then registerEvent(frame, "PLAYER_LOGOUT") end
    frame:SetScript("OnEvent", event)
    if next(store.mailboxes) then FC:Emit("MAIL_STORAGE_STOCK_CHANGED") end
    if next(store.relays) then notifyRelay() end
end)

FC:On("NETWORK_ORDERS_CHANGED", function()
    if Storage.HasCollectibleStock() then
        ordersDirty = true
        enqueue()
    end
end)
