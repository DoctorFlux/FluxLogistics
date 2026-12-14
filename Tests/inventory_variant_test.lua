local FC = {}
assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", FC)
local adapter = FC.InventoryAdapter
local itemID = 5514
local first = "|cff0070dd|Hitem:5514:0:0:0:0:0:0:0:70:1467:13:1:11501|h[First]|h|r"
local firstOtherViewer = "|Hitem:5514:0:0:0:0:0:0:0:80:62:13:1:11501::::|h[Renamed]|h"
local second = "|Hitem:5514:0:0:0:0:0:0:0:80:62:13:1:11502|h[Second]|h"
local otherContext = second:gsub(":62:13:", ":62:14:")
local firstKey, secondKey = assert(adapter.CraftVariantKey(itemID, first)), assert(adapter.CraftVariantKey(itemID, second))
assert(firstKey == adapter.CraftVariantKey(itemID, firstOtherViewer) and firstKey ~= secondKey)
assert(secondKey ~= adapter.CraftVariantKey(itemID, otherContext) and not adapter.CraftVariantKey(45, first))

local firstStack = {itemID = itemID, stackCount = 2, hyperlink = firstOtherViewer}
local secondStack = {itemID = itemID, stackCount = 5, hyperlink = second}
local count, generation, reliable, unavailableSlot, changes = 7, 42, true, false, false
Flux = {
    Inventory = {
        GetCount = function(id, opts)
            assert(id == itemID and opts.bags and not opts.bank and not opts.equipped and not opts.warband)
            return count
        end,
        IsReady = function() return true end,
        IsReliable = function() return reliable end,
        GetSource = function() return "selected" end,
        GetSnapshotGeneration = function(region) assert(region == "bags"); return generation end,
        Containers = {GetCarriedBagIDs = function() return {0, 5} end},
    },
    Container = {
        GetNumSlots = function(bag) assert(bag == 0 or bag == 5); return 2 end,
        GetItemInfo = function(bag, slot)
            if changes then generation = generation + 1 end
            if slot == 1 then return bag == 0 and firstStack or secondStack end
            return nil, not unavailableSlot
        end,
    },
}
assert(adapter.CountVariant(itemID, firstKey) == 2 and adapter.CountVariant(itemID, secondKey) == 5)
assert(adapter.CountVariant(itemID, adapter.CraftVariantKey(itemID, otherContext)) == 0)
secondStack.hyperlink = nil
assert(adapter.CountVariant(itemID, firstKey) == nil, "Missing variant data cannot produce a carried count")
secondStack.hyperlink, count = second, 6
assert(adapter.CountVariant(itemID, firstKey) == nil, "The physical carried count must match the selected source")
count, unavailableSlot = 7, true
assert(adapter.CountVariant(itemID, firstKey) == nil, "An unresolved bag slot is distinct from an empty slot")
unavailableSlot, changes = false, true
assert(adapter.CountVariant(itemID, firstKey) == nil, "Do not combine bag generations")
changes, reliable = false, false
assert(adapter.CountVariant(itemID, firstKey) == nil and adapter.Count(itemID) == nil)
Flux.AcquisitionCosts = {GetIdentity = function(link) return adapter.CraftVariantKey(itemID, link) end}
reliable = true
local snapshot = assert(adapter.CaptureCraftCostStock({[itemID] = true}))
assert(snapshot[itemID].quantity == 7 and snapshot[itemID].mixed
    and snapshot[itemID].variants[firstKey] == 2 and snapshot[itemID].variants[secondKey] == 5,
    "different carried variants retain their own quantities")
secondStack.hyperlink = first
snapshot = assert(adapter.CaptureCraftCostStock({[itemID] = true}))
assert(snapshot[itemID].quantity == 7 and not snapshot[itemID].mixed and snapshot[itemID].identity == firstKey)
count = 6
assert(not adapter.CaptureCraftCostStock({[itemID] = true}), "a provider mismatch invalidates the crafting cost snapshot")
count, changes = 7, true
assert(not adapter.CaptureCraftCostStock({[itemID] = true}), "a changed bag generation invalidates the full snapshot")
print("Exact recipe variants and source-validated carried crafting cost counts passed.")
