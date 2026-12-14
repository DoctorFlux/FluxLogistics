local FC = {enchantingTarget = "retail"}
local recipients = assert(loadfile("../_FluxUI/Mail/MailStorageRecipients.lua"))("_FluxUI", { MailStorageContext = FC, Flux = {} })

GetCurrentRegion = function() return 3 end
UnitFactionGroup = function(unit) assert(unit == "player"); return "Alliance" end
C_AutoComplete = {GetAutoCompleteRealms = function() return {"Connected Realm"} end}
Enum = {
    ItemBind = {None = 0, ToWoWAccount = 7, ToBnetAccount = 8, ToBnetAccountUntilEquipped = 9},
    GameRule = {PvPRuleset = 1, RPRuleset = 2, HardcoreRuleset = 3},
}
local binding = {["item:account"] = Enum.ItemBind.ToBnetAccount, ["item:unbound"] = Enum.ItemBind.None}
C_Item = {
    GetItemInfo = function(link) return unpack({[14] = binding[link]}, 1, 14) end,
    IsItemBindToAccountUntilEquip = function(link) return link == "item:warbound" end,
}

local function alt(name, realm, faction, client, region, ruleset)
    return {name = name, address = name .. "-" .. realm:gsub("%s", ""), realm = realm,
        faction = faction, client = client, region = region, ruleset = ruleset}
end

local function keys(characters, draft)
    local result = {}
    for _, character in ipairs(recipients.List(characters, "current", draft)) do
        result[#result + 1] = character.key
    end
    return table.concat(result, ",")
end

local current = alt("Current", "Home Realm")
recipients.Capture(current)
assert(current.client == "retail" and current.region == 3 and current.faction == "Alliance")

local retail = {
    current = current,
    localSame = alt("Zed", "HomeRealm", "Alliance", "retail", 3),
    localOpposite = alt("Alice", "HomeRealm", "Horde", "retail", 3),
    connected = alt("Bob", "Connected-Realm", "Alliance", "retail", 3),
    connectedOpposite = alt("Cade", "Connected Realm", "Horde", "retail", 3),
    distant = alt("Carl", "DistantRealm", "Horde", "retail", 3),
    otherRegion = alt("Dana", "HomeRealm", "Alliance", "retail", 1),
    otherClient = alt("Elle", "HomeRealm", "Alliance", "classic", 3),
    legacy = alt("Fin", "HomeRealm", "Alliance"),
}
assert(keys(retail) == "localSame,localOpposite,connected,connectedOpposite",
    "ordinary Retail mail uses confirmed local alts and compatible connected realms, with local same-faction first")
assert(keys(retail, {{link = "item:account"}, {link = "item:warbound"}}) == "localSame,localOpposite,connected,connectedOpposite,distant",
    "all account-bound attachments allow eligible disconnected Retail alts")
assert(keys(retail, {{link = "item:account"}, {link = "item:unbound"}}) == "localSame,localOpposite,connected,connectedOpposite")
assert(keys(retail, {{link = "item:account"}, {link = "item:unknown"}}) == "localSame,localOpposite,connected,connectedOpposite")

GameLimitedMode_IsActive = function() return true end
assert(keys(retail) == "", "the native limited mode hides sendable recipients")
GameLimitedMode_IsActive = nil

assert(recipients.FluxUIAlts() == nil, "only an absent FluxUI provider permits the standalone roster fallback")
FluxUI_GetMailAlts = function() error("unavailable roster") end
assert(#recipients.FluxUIAlts() == 0, "a present provider that cannot be read is treated as an empty roster")
FluxUI_GetMailAlts = function()
    return {
        {sameAccount = true, key = "connected", name = "Bob", address = "Bob-ConnectedRealm",
            realm = "Connected Realm", client = "retail", region = 3, class = "MAGE", source = "Alt", label = "Bob (Alt)",
            profileKey = "Bob-ConnectedRealm", routeHint = "Connected Realm"},
        {sameAccount = false, key = "contact", name = "Contact", address = "Contact-HomeRealm", source = "Contact"},
        {key = "unconfirmed", name = "Recent", address = "Recent-HomeRealm", source = "Recent"},
        {sameAccount = true, key = "guild", name = "Guild", address = "Guild-HomeRealm", source = "Guild"},
        {sameAccount = true, key = "unknown", name = "Missing realm", address = "Missing realm", source = "Alt"},
        {sameAccount = true, key = "same", guid = "Player-3-1234", name = "Zed", address = "Zed-HomeRealm",
            realm = "Home Realm", faction = "Alliance", client = "retail", region = 3, source = "Alt"},
    }
end
local profiles = {current = current}
for index, profile in ipairs(recipients.FluxUIAlts()) do
    profile.order = index
    profiles[profile.key] = profile
end
assert(profiles.contact == nil and profiles.unconfirmed == nil and profiles.guild == nil
    and profiles.same.guid == "Player-3-1234" and profiles.same.sameAccount == true,
    "the adapter accepts only affirmative same-account rows from the Alts submenu")
local display = recipients.List(profiles, "current", nil, true)
assert(#display == 3 and display[1].key == "connected" and display[1].eligible == true
    and display[1].source == "Alt" and display[1].class == "MAGE" and display[1].label == "Bob (Alt)"
    and display[1].profileKey == "Bob-ConnectedRealm" and display[1].routeHint == "Connected Realm"
    and display[2].key == "unknown" and display[2].eligible == false
    and display[3].key == "same" and display[3].eligible == true,
    "roster display retains provider order and shows missing routing details as disabled")
assert(keys(profiles) == "same,connected", "actionable recipients exclude disabled rows and prefer the same realm and faction")
FluxUI_GetMailAlts = nil

FC.enchantingTarget = "anniversary"
current.realm = "Spineshatter"
recipients.Capture(current)
local imported = {
    healer = {name = "Healer", address = "Healer-Spineshatter", realm = "Spineshatter"},
    mage = {name = "Mage", address = "Mage-Spineshatter", realm = "Spineshatter"},
    ["Player-1234-555"] = alt("Known", "Spineshatter", "Alliance", "anniversary", 3),
}
local nativeDB = {Characters = {
    ["Healer-Spineshatter"] = {details = {faction = "Alliance", race = "Draenei", className = "PRIEST"}},
    ["Mage-Spineshatter"] = {details = {race = "Gnome", className = "MAGE"}},
    ["Opposing-Spineshatter"] = {details = {faction = "Horde", race = "Gnome"}},
}}
local function pickerRow(name, source)
    local address = name .. "-Spineshatter"
    return {name = address, address = address, source = source or "Alt",
        details = {faction = "Alliance", race = "Draenei"}}
end
Flux = {Mail = {GetRecipients = function(byCategory)
    assert(byCategory)
    return {pickerRow("Healer"), pickerRow("Mage"), pickerRow("Opposing"), pickerRow("Delegated"),
        pickerRow("Known"), pickerRow("Friend", "Contact")}
end}, Inventory = {Store = {GetDB = function() return nativeDB end}}}
C_CreatureInfo = {GetFactionInfo = function(race)
    assert(race == 7)
    return {groupTag = "Alliance"}
end}
local function legacyProfiles()
    local result = {current = current}
    local rows = recipients.FluxUIAlts(imported)
    for index, row in ipairs(rows) do
        row.order = index
        result[row.name] = row
    end
    return result
end
local migrated = legacyProfiles()
local migratedDisplay = recipients.List(migrated, "current", nil, true)
assert(#migratedDisplay == 5 and migratedDisplay[1].eligible == true and migratedDisplay[2].eligible == true
    and migratedDisplay[2].faction == "Alliance" and migratedDisplay[3].eligible == false
    and migratedDisplay[4].eligible == false and migratedDisplay[5].eligible == true,
    "Anniversary restores local Alliance records through native account metadata and excludes opposite-faction mail")
assert(migrated["Known-Spineshatter"].guid == "Player-1234-555" and migrated["Friend-Spineshatter"] == nil)
assert(keys(migrated) == "Healer-Spineshatter,Known-Spineshatter,Mage-Spineshatter")
migrated["Mage-Spineshatter"].region, migrated["Healer-Spineshatter"].region = nil, 1
assert(keys(migrated) == "Known-Spineshatter,Mage-Spineshatter",
    "only a confirmed, exact-realm recipient can use missing regional metadata and a known mismatch stays excluded")
nativeDB.SyndicatorSync = {data = {Characters = {["Healer-Spineshatter"] = {}}}}
local restored = legacyProfiles()
assert(restored["Healer-Spineshatter"].sameAccount == false and keys(restored) == "Known-Spineshatter,Mage-Spineshatter",
    "restored overlay keys require separate account ownership proof even in the native ledger")
nativeDB = nil
assert(keys(legacyProfiles()) == "Known-Spineshatter",
    "delegated profiles without native or actual-login evidence remain display-only")
FluxUI_GetMailAlts = function() return {} end
assert(#recipients.FluxUIAlts(imported) == 0, "an empty direct provider takes precedence over the legacy data")
FluxUIInventoryDB = {Characters = {
    ["Native-Spineshatter"] = {details = {faction = "Alliance", race = "Draenei"}},
}}
FluxUI_GetMailAlts = function()
    return {{name = "Native", address = "Native-Spineshatter", realm = "Spineshatter",
        source = "Alt", sameAccount = false, client = "anniversary", region = 3}}
end
local nativeProfile = assert(recipients.FluxUIAlts(imported)[1])
assert(nativeProfile.faction == "Alliance" and nativeProfile.race == "Draenei" and nativeProfile.sameAccount == false,
    "direct rows can inherit exact native metadata without acquiring ownership")
assert(keys({current = current, native = nativeProfile}) == "")
local nativeDisplay = recipients.List({current = current, native = nativeProfile}, "current", nil, true)
assert(nativeDisplay[1].eligible == false, "an otherwise valid unverified Alt remains visible and disabled")
nativeProfile.sameAccount = nil
assert(keys({current = current, native = nativeProfile}) == "", "a routed menu row must preserve its positive ownership marker")

FluxUIInventoryDB = nil
FluxUI_GetMailAlts, Flux, C_CreatureInfo = nil, nil, nil
current.realm = "Home Realm"

FC.enchantingTarget = "classic"
recipients.Capture(current)
local classic = {
    current = current,
    localSame = alt("Zed", "Home Realm", "Alliance", "classic", 3),
    localOpposite = alt("Alice", "HomeRealm", "Horde", "classic", 3),
    connected = alt("Bob", "ConnectedRealm", "Alliance", "classic", 3),
    distant = alt("Carl", "DistantRealm", "Horde", "classic", 3),
    unknownFaction = alt("Unknown", "HomeRealm", nil, "classic", 3),
}
assert(keys(classic) == "localSame", "ordinary Classic mail requires the same realm and faction")
assert(keys(classic, {{link = "item:account"}}) == "localSame")
current.selfFound = true
assert(keys(classic) == "")
current.selfFound = false
classic.localSame.selfFound = true
assert(keys(classic) == "", "a known Self-Found alt cannot receive mail")
classic.localSame.selfFound = nil

FC.enchantingTarget = "forever"
C_GameRules = {IsGameRuleActive = function(rule) return rule == Enum.GameRule.PvPRuleset end}
current.realm = "Forever"
recipients.Capture(current)
assert(current.ruleset == "PvP" and current.networkRealm == "PvP")
local forever = {
    current = current,
    same = alt("Bert Bright", "Forever", "Alliance", "forever", 3, "PvP"),
    opposite = alt("Cal Red", "Forever", "Horde", "forever", 3, "PvP"),
    otherRuleset = alt("Don Diver", "Forever", "Alliance", "forever", 3, "PvE"),
    unknownRuleset = alt("Ed Echo", "Forever", "Alliance", "forever", 3),
    unknownFaction = alt("Flo Fog", "Forever", nil, "forever", 3, "PvP"),
}
assert(keys(forever, {{link = "item:account"}}) == "same",
    "Forever requires verified faction and ruleset even for an account-bound draft")
current.realm, forever.same.realm = nil, nil
assert(keys(forever) == "same", "the native Forever ruleset is sufficient without a traditional realm")
print("Mailbox storage recipient ownership, realm, faction, ruleset, and draft checks passed")
