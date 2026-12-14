local context = { name = "FluxLogistics", state = {}, NetworkFollowup = {}, NetworkOrders = {}, NetworkInventory = {} }
local callbacks, calls, attachFrame = {}, 0
function context:On(event, listener) callbacks[event] = listener end
function context:Emit(event) self.lastEvent = event end
function CreateFrame()
    attachFrame = {
        RegisterEvent = function(self, event) assert(event == "ADDON_LOADED"); self.registered = true end,
        UnregisterEvent = function(self, event) assert(event == "ADDON_LOADED"); self.registered = nil end,
        SetScript = function(self, script, callback) assert(script == "OnEvent"); self.dispatch = callback end,
    }
    return attachFrame
end
local notify
local lastLegacy, lastLayout
local storage = {
    version = 1, Transfer = {},
    NotifyOrders = function() calls = calls + 1 end,
    AttachLogistics = function(legacy, layout, integration)
        lastLegacy, lastLayout = legacy, layout
        assert(integration.version == 1)
        assert(integration.GetCurrentActor == context.NetworkInventory.GetCurrentActor)
        assert(integration.CollectStorageSupply == context.NetworkOrders.CollectStorageSupply)
        notify = integration.notify
        calls = calls + 1
        return true, "imported"
    end,
}
context.NetworkInventory.GetCurrentActor = function() end
context.NetworkOrders.CollectStorageSupply = function() end
local function run(owner)
    Flux = owner
    assert(loadfile("FluxCraft/MailStorageBridge.lua"))("FluxLogistics", context)
end
run(nil)
assert(attachFrame == nil and not context.MailStorage, "a missing or old FluxUI owner leaves logistics startup intact")
run({MailStorage = storage})
assert(attachFrame.registered and context.MailStorage == storage and context.MailStorageTransfer == storage.Transfer)
attachFrame:dispatch("ADDON_LOADED", "_FluxUI")
assert(calls == 0 and attachFrame.registered, "legacy SavedVariables are unavailable until the companion has loaded")
FluxCraftDB = { schema = 1, mailStorage = {
    parcels = {p = {expiresAt = 200}}, transfers = {alt = {sending = true}}, relays = {p = true},
}, mailStorageWindow = {width = 400} }
attachFrame:dispatch("ADDON_LOADED", "FluxLogistics")
assert(calls == 1 and not attachFrame.registered)
assert(lastLegacy.parcels.p.expiresAt == 200 and lastLegacy.transfers.alt.sending and lastLegacy.relays.p
    and lastLayout.width == 400)
notify("MAIL_STORAGE_STOCK_CHANGED")
assert(context.lastEvent == "MAIL_STORAGE_STOCK_CHANGED")
notify("NETWORK_ORDERS_CHANGED")
assert(context.lastEvent == "MAIL_STORAGE_STOCK_CHANGED", "bridge does not loop order notifications")
callbacks.NETWORK_ORDERS_CHANGED()
assert(calls == 2 and FluxCraftDB.mailStorage.transfers.alt.sending)
local oldJournal, oldLayout = FluxCraftDB.mailStorage, FluxCraftDB.mailStorageWindow
local function attach(current, previous)
    FluxLogisticsDB, FluxCraftDB = current, previous
    run({MailStorage = storage})
    attachFrame:dispatch("ADDON_LOADED", "FluxLogistics")
end
local oldRoot = {schema = 1, mailStorage = oldJournal, mailStorageWindow = oldLayout}
local newLayout = {width = 550}
local newRoot = {schema = 2, catalog = {}, mailStorageWindow = newLayout}
attach(newRoot, oldRoot)
assert(calls == 3 and lastLegacy == oldJournal and lastLayout == newLayout,
    "a newer root with no journal imports the legacy copy and uses the newer layout")
assert(newRoot.mailStorage == nil and oldRoot.mailStorage == oldJournal and oldRoot.mailStorageWindow == oldLayout)
attach({schema = 2, catalog = {}}, oldRoot)
assert(calls == 4 and lastLegacy == oldJournal and lastLayout == oldLayout)
local empty = {}
attach({schema = 2, mailStorage = empty}, oldRoot)
assert(calls == 5 and lastLegacy == empty, "an explicitly present journal cannot resurrect older mail")
attach({schema = 3}, oldRoot)
assert(calls == 5 and context.state.mailStorageMigrationError == "legacy-schema")
attach({schema = 2}, {schema = 3, mailStorage = oldJournal})
assert(calls == 5 and context.state.mailStorageMigrationError == "legacy-schema")
attach(newRoot, oldRoot)
assert(calls == 6 and not context.state.mailStorageMigrationError)
print("Mail Storage bridge selects the owning saved journal, retains its legacy copy and forwards notifications.")
