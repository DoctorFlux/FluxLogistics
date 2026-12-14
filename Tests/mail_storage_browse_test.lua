-- Both products load the FluxUI storage projection, whose view contains
-- parcel attachments only. Account bag/bank data has a separate owner.
local now = 1760000000
function GetServerTime() return now end
function UnitName() return "Buyer" end
function GetNormalizedRealmName() return "Realm" end
local function item(count)
    return { itemID = 5, count = count, identity = "item:5", slot = 1 }
end
local expires = now + 86400
local storageDB = { characters = { actor = { name = "Buyer" }, alt = { name = "Alt" }, empty = { name = "Empty" } },
    mailboxes = { actor = { a = { id = "a", expiresAt = expires, items = { item(3) } },
        relay = { id = "relay", relay = true, expiresAt = expires, items = { item(6) } } },
        alt = { b = { id = "b", expiresAt = expires, items = { item(4) } },
            expired = { id = "expired", expiresAt = now - 1, items = { item(2) } } }, empty = {} } }
local callbacks = {}
local context = { L = {}, target = "retail", state = { characterKey = "actor", db = { mailStorage = storageDB } } }
function context:On(event, listener) callbacks[event] = listener end
function context:Emit() end
local flux = { Inventory = { Store = { GetCharacter = function()
    return { bags = { { item(40) } }, bank = { { item(30) } } }
end } } }
assert(loadfile("../_FluxUI/Mail/MailStorageTransfer.lua"))("_FluxUI", { MailStorageContext = context })
assert(loadfile("../_FluxUI/Mail/MailStorage.lua"))("_FluxUI", { MailStorageContext = context, Flux = flux })
callbacks.READY()
local storage = flux.MailStorage
local rows = storage.Inventory()
assert(#rows == 2 and storage.Count(5) == 7)
local owners = storage.GetStoredOwners()
assert(#owners == 2 and owners[1].key == "alt" and owners[2].key == "actor")
local history = storage.GetRememberedView("alt")
assert(history.offline and #history.entries == 1 and history.totalItems == 4 and history.earliest == expires,
    "the remembered view exposes only visible copies and their next expiry")
now = expires
assert(#storage.GetStoredOwners() == 0 and storage.GetRememberedView("alt").totalItems == 0,
    "expired and relay-only parcels leave no selectable owners")
assert(storageDB.mailboxes.alt.expired and storageDB.mailboxes.alt.b and storageDB.mailboxes.actor.relay,
    "expiry hides the parcels without removing saved observations")
assert(storage.GetRememberedView("empty").totalItems == 0)
print("FluxUI Mail Storage contains only recorded parcels, with a separate offline view and hidden empty owners.")
