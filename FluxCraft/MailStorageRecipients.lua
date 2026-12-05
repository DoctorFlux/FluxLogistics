local _, FC = ...
if FC.disabled then return end

local Recipients = {}
FC.MailStorageRecipients = Recipients

local clients = {retail = true, forever = true, classic = true, anniversary = true, era = true}
local rulesets = {pve = "PvE", pvp = "PvP", rp = "RP", rppvp = "RPPvP", hc = "HC"}
local fixedRaces = {
    human = 1, orc = 2, dwarf = 3, nightelf = 4, scourge = 5, undead = 5, tauren = 6, gnome = 7,
    troll = 8, goblin = 9, bloodelf = 10, draenei = 11, worgen = 22,
}

local function text(value)
    if issecretvalue and issecretvalue(value) or type(value) ~= "string" then return end
    local trimmed = value:match("^%s*(.-)%s*$")
    if trimmed ~= "" then return trimmed end
end

local function realmKey(value)
    local name = text(value)
    if name then
        local normalized = name:gsub("[%s%-]", ""):lower()
        if normalized ~= "" then return normalized end
    end
end

local function factionKey(value)
    local faction = text(value)
    faction = faction and faction:lower()
    if faction == "alliance" or faction == "horde" then return faction end
end

local function positiveID(value)
    if issecretvalue and issecretvalue(value) then return end
    if type(value) == "number" and value > 0 and value % 1 == 0 then return value end
end

local function profileFaction(profile, client)
    local explicit = text(profile.faction)
    local faction = factionKey(explicit)
    if faction or explicit and explicit:lower() == "neutral" then return faction end
    if client ~= "anniversary" and client ~= "era" and client ~= "classic" then return end
    local race = positiveID(profile.raceID) or fixedRaces[realmKey(profile.raceFile)] or fixedRaces[realmKey(profile.race)]
    local getFaction = C_CreatureInfo and C_CreatureInfo.GetFactionInfo
    local record = race and getFaction and getFaction(race)
    if type(record) == "table" then return factionKey(record.groupTag) end
end

local function currentRuleset()
    local inventory = _G.Flux and _G.Flux.Inventory
    local ledger = inventory and inventory.Ledger
    local current = ledger and ledger.GetCurrentRuleset and realmKey(ledger.GetCurrentRuleset())
    if rulesets[current] then return rulesets[current] end
    local rule = Enum and Enum.GameRule
    local active = C_GameRules and C_GameRules.IsGameRuleActive
    if not (active and rule and rule.PvPRuleset and rule.RPRuleset and rule.HardcoreRuleset) then return end
    local pvp, rp, hardcore = active(rule.PvPRuleset), active(rule.RPRuleset), active(rule.HardcoreRuleset)
    if type(pvp) ~= "boolean" or type(rp) ~= "boolean" or type(hardcore) ~= "boolean" then return end
    if pvp then return rp and "RPPvP" or "PvP" end
    if rp then return "RP" end
    if hardcore then return "HC" end
    return "PvE"
end

local function currentRegion()
    local stateActor = FC.state and FC.state.actor
    return GetCurrentRegion and positiveID(GetCurrentRegion()) or stateActor and positiveID(stateActor.region)
end

function Recipients.Capture(character)
    local client = FC.enchantingTarget or FC.target
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    character.client = clients[client] and client or nil
    character.faction = factionKey(faction) and faction or nil
    character.region = currentRegion()
    character.ruleset = client == "forever" and currentRuleset() or nil
    if client == "forever" then character.networkRealm = character.ruleset end
end

local function legacyAlts(characters)
    local flux = _G.Flux
    local mail = flux and flux.Mail
    if not (mail and type(mail.GetRecipients) == "function") then return end
    local ok, pickerRows = pcall(mail.GetRecipients, true)
    local rows = {}
    if not ok or type(pickerRows) ~= "table" then return rows end

    local inventory = flux.Inventory
    local store = inventory and inventory.Store
    local native, imported
    if store and type(store.GetDB) == "function" then
        local gotDB, db = pcall(store.GetDB)
        -- GetDB returns nil while delegated. Preserve the provenance of any restored provider rows.
        if gotDB and type(db) == "table" and type(db.Characters) == "table" then
            native = db.Characters
            local sync = type(db.SyndicatorSync) == "table" and db.SyndicatorSync.data
            if type(sync) == "table" and type(sync.Characters) == "table" then imported = sync.Characters end
        end
    end
    local client, region = FC.enchantingTarget or FC.target, currentRegion()
    local logged = {}
    for key, character in pairs(type(characters) == "table" and characters or {}) do
        if type(key) == "string" and type(character) == "table" and character.client == client
            and positiveID(character.region) and not character.provisional and character.sameAccount ~= false then
            local address = text(character.address)
            if address then logged[address:lower()] = {key = key, character = character} end
        end
    end

    for _, row in ipairs(pickerRows) do
        if type(row) == "table" and row.source == "Alt" then
            local name, address = text(row.name), text(row.address)
            if name and address then
                local saved = logged[address:lower()] or logged[name:lower()]
                local profile = native and native[name]
                local details = type(profile) == "table" and profile.details
                local fromNative = type(details) == "table" and not (imported and imported[name] ~= nil)
                if not fromNative then details = saved and saved.character or row.details end
                if type(details) ~= "table" then details = {} end
                local physicalRealm = client ~= "forever" and address:match("^[^-]+%-(.+)$")
                rows[#rows + 1] = {
                    name = name, address = address, source = "Alt", sameAccount = fromNative or saved ~= nil,
                    guid = saved and saved.key:match("^Player%-") and saved.key or details.guid,
                    profileKey = fromNative and name or nil,
                    client = client, region = details.region or region, realm = physicalRealm or details.realmNormalized or details.realm,
                    faction = details.faction, ruleset = row.ruleset or details.goldRuleset or details.ruleset,
                    race = details.race, raceFile = details.raceFile, raceID = details.raceID,
                    class = details.className or details.class, label = row.label, routeHint = row.routeHint,
                }
            end
        end
    end
    return rows
end

function Recipients.FluxUIAlts(characters)
    local read = _G.FluxUI_GetMailAlts
    local rows
    if type(read) == "function" then
        local ok, result = pcall(read)
        if ok then rows = result end
    else
        rows = legacyAlts(characters)
        if rows == nil then return end
    end
    local alts = {}
    if type(rows) ~= "table" then return alts end
    local inventoryDB = _G.FluxUIInventoryDB
    local native = type(inventoryDB) == "table" and inventoryDB.Characters
    if type(native) ~= "table" then native = {} end
    for _, row in ipairs(rows) do
        if type(row) == "table" and type(row.sameAccount) == "boolean" and row.source == "Alt" then
            local name, address = text(row.name), text(row.address)
            if name and address then
                -- An exact native record can supply routing details, even when provider ownership is unverified.
                local profileKey = text(row.profileKey)
                local profile = native[address] or native[name] or (row.sameAccount and profileKey and native[profileKey])
                local details = type(profile) == "table" and profile.details
                if type(details) ~= "table" then details = {} end
                alts[#alts + 1] = {
                    key = text(row.key), profileKey = profileKey, guid = text(row.guid), name = name, address = address,
                    realm = text(row.realm) or text(details.realmNormalized) or text(details.realm),
                    faction = text(row.faction) or text(details.faction), region = positiveID(row.region),
                    client = text(row.client), ruleset = text(row.ruleset) or text(details.goldRuleset),
                    networkRealm = text(row.networkRealm), race = text(row.race) or text(details.race),
                    raceFile = text(row.raceFile) or text(details.raceFile),
                    raceID = positiveID(row.raceID) or positiveID(details.raceID),
                    label = text(row.label), routeHint = text(row.routeHint), source = "Alt",
                    class = row.class or details.className or details.class, sameAccount = row.sameAccount,
                }
            end
        end
    end
    return alts
end

local function connectedRealms()
    local connected = {}
    local inventory = _G.Flux and _G.Flux.Inventory
    local store = inventory and inventory.Store
    local getRealms = store and store.GetConnectedRealms
        or C_AutoComplete and C_AutoComplete.GetAutoCompleteRealms or GetAutoCompleteRealms
    if not getRealms then return connected end
    local ok, realms = pcall(getRealms)
    if ok and type(realms) == "table" then
        for _, name in ipairs(realms) do
            local key = realmKey(name)
            if key then connected[key] = true end
        end
    end
    return connected
end

local function accountBoundDraft(client, draft)
    if (client ~= "retail" and client ~= "classic") or type(draft) ~= "table" or not next(draft) then return false end
    local itemAPI = C_Item
    local itemInfo = itemAPI and itemAPI.GetItemInfo or GetItemInfo
    local untilEquipped = client == "retail" and itemAPI and itemAPI.IsItemBindToAccountUntilEquip
    local bind = Enum and Enum.ItemBind
    for _, item in pairs(draft) do
        local link = type(item) == "table" and text(item.link)
        if not link then return false end
        if not (untilEquipped and untilEquipped(link) == true) then
            local itemBind = itemInfo and select(14, itemInfo(link))
            if not (type(itemBind) == "number" and bind and (itemBind == bind.ToWoWAccount
                or itemBind == bind.ToBnetAccount or itemBind == bind.ToBnetAccountUntilEquipped)) then return false end
        end
    end
    return true
end

function Recipients.List(characters, actorKey, draftItems, includeDisabled)
    local recipients = {}
    if type(characters) ~= "table" then return recipients end
    local active = characters[actorKey]
    if type(active) ~= "table" then active = {} end
    local client, region = active.client, positiveID(active.region)
    local faction = profileFaction(active, client)
    local realm = realmKey(active.realm)
    local ruleset = client == "forever" and rulesets[realmKey(active.ruleset)]
    local world = client == "forever" and ruleset or client ~= "forever" and realm
    local canSend = clients[client] and world and (client == "retail" or faction)
        and not (GameLimitedMode_IsActive and GameLimitedMode_IsActive())
    if not canSend and not includeDisabled then return recipients end

    local connected, boundDraft
    for key, alt in pairs(characters) do
        if type(key) == "string" and key ~= actorKey and type(alt) == "table" then
            local address, name, altRealm = text(alt.address), text(alt.name), realmKey(alt.realm)
            local owned = alt.sameAccount == true or (alt.sameAccount == nil and alt.source ~= "Alt")
            local altFaction = owned and profileFaction(alt, client) or factionKey(alt.faction)
            local altRegion = positiveID(alt.region)
            local sameRealm = realm ~= nil and realm == altRealm
            local sameRegion = region and altRegion and region == altRegion
            local localAccountAlt = client ~= "forever" and sameRealm and alt.sameAccount == true and alt.source == "Alt"
                and (not region or not altRegion)
            if address and name then
                local eligible, preferred = false, false
                local known = canSend and owned and alt.client == client and (sameRegion or localAccountAlt)
                    and (client == "forever" or altRealm) and (client == "retail" or altFaction)
                local normalEligible = false
                if known then
                    local sameFaction = faction ~= nil and faction == altFaction
                    if client == "forever" then
                        sameRealm = ruleset == rulesets[realmKey(alt.ruleset)]
                        eligible = sameRealm and sameFaction
                    elseif client == "retail" or sameFaction then
                        if sameRealm then
                            eligible = true
                        else
                            connected = connected or connectedRealms()
                            eligible = connected[altRealm] == true
                        end
                    end
                    normalEligible = client ~= "forever" or sameRealm and sameFaction
                    if not eligible and client ~= "forever" then
                        if boundDraft == nil then boundDraft = accountBoundDraft(client, draftItems) end
                        eligible = boundDraft
                    end
                    preferred = sameRealm and sameFaction
                end
                if eligible or includeDisabled then
                    recipients[#recipients + 1] = {
                        key = key, name = name, address = address, realm = alt.realm,
                        faction = altFaction and (altFaction == "alliance" and "Alliance" or "Horde"),
                        client = alt.client, region = alt.region, ruleset = alt.ruleset, networkRealm = alt.networkRealm,
                        race = alt.race, raceFile = alt.raceFile, raceID = alt.raceID,
                        label = alt.label, routeHint = alt.routeHint, source = alt.source, class = alt.class,
                        profileKey = alt.profileKey, sameAccount = alt.sameAccount,
                        order = type(alt.order) == "number" and alt.order or nil,
                        eligible = eligible, normalEligible = normalEligible, preferred = preferred,
                    }
                end
            end
        end
    end
    table.sort(recipients, function(first, second)
        if includeDisabled and first.order ~= second.order then
            return (first.order or math.huge) < (second.order or math.huge)
        end
        if first.preferred ~= second.preferred then return first.preferred end
        if first.address ~= second.address then return first.address < second.address end
        return first.key < second.key
    end)
    return recipients
end

return Recipients
