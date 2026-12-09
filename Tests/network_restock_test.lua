local alice = {key = "alice-world", scopeVerified = true, world = "world"}
local bob = {key = "bob-world", scopeVerified = true, world = "world"}
local stranger = {key = "bob-world", scopeVerified = true, world = "foreign"}
local saved = {}
local current = alice
alice.currentlyActive = true
local notifications, targetWrites = 0, {}
local mounts, handlers, lateReagent = {}, {}, {}
local reagentScanComplete
local settings = {
    [alice] = {restockItems = {[10] = {targetQuantity = 5, countBank = true}, ["11"] = {targetQuantity = 3}}},
    [bob] = {restockItems = {[10] = {targetQuantity = 8}, [11] = {targetQuantity = 6}}},
}
local presets = {
    [alice] = {activePreset = "Travel", presets = {
        Travel = {items = {10, 13}, restockTargets = {[10] = 2}},
        Raid = {items = {10, 14}, restockTargets = {[10] = 7, [14] = 12}, restockEnabled = false},
        Empty = {items = {}},
    }},
    [bob] = {activePreset = "Travel", presets = {
        Travel = {items = {10}, restockTargets = {[10] = 4}},
        Raid = {items = {10}, restockTargets = {[10] = 9}},
    }},
}
local tier = {[alice] = 0, [bob] = 2}
CreateFrame = function()
    return {RegisterEvent = function() end, SetScript = function(_, _, handle) mounts[#mounts + 1] = handle end}
end
FluxVendorAuto = {
    GetSettings = function() return settings[current] end,
    GetRestockTargetItems = function(opts)
        assert(opts.policyOnly and opts.forOptionsPanel, "capture editable zero targets without temporary craft targets")
        local rows = {
            {name = "Bandage", isTierRestock = true, tierKind = "bandage", target = tier[current], countBank = true},
            {itemID = 10, name = "Oil", target = 2, restockSource = "consumable", bagCount = 3},
            {itemID = 12, name = "Rune", target = 0, restockSource = "spellReagent"},
        }
        if lateReagent[current] then
            local entry = settings[current].restockItems[15]
            rows[#rows + 1] = {itemID = 15, name = "Late reagent", target = entry.targetQuantity, isSpellReagent = true}
        end
        if current == bob and reagentScanComplete then
            rows[#rows + 1] = {itemID = 16, name = "New reagent", target = 0, restockSource = "spellReagent"}
        end
        return rows
    end,
    SetRestockTarget = function(id, value)
        local items = settings[current].restockItems
        items[id] = items[id] or {}
        items[id].targetQuantity = value
        targetWrites[#targetWrites + 1] = current.key .. "/" .. id
    end,
    RemoveRestockItem = function(id) settings[current].restockItems[id], settings[current].restockItems[tostring(id)] = nil, nil end,
    SetRestockItemFlag = function(id, field, value)
        settings[current].restockItems[id][field] = value
    end,
}
FluxRestockTiers = {SetTarget = function(_, target) tier[current] = target end}
FluxNCConsumables = {
    GetData = function() return presets[current] end,
    SetPresetRestockTarget = function(id, qty, _, name)
        presets[current].presets[name].restockTargets[id] = qty
        return true
    end,
}
Flux = {RestockPolicy = {
    Subscribe = function(_, cb) handlers.policy = cb end,
}}

local function runtime()
    local ns = {state = {db = saved, ready = true},
        NetworkInventory = {GetCurrentActor = function() return current end},
        NetworkOrders = {GetScope = function(actor) return actor.world end}}
    for _, file in ipairs({"Locale", "NetworkRestock"}) do
        assert(loadfile("FluxCraft/" .. file .. ".lua"))("FluxLogistics", ns)
    end
    ns.NetworkRestock.OnChanged = function() notifications = notifications + 1 end
    return ns.NetworkRestock, mounts[#mounts]
end

local function index(profile)
    local rows = {}
    for _, row in ipairs(profile.rows) do
        assert(not rows[row.key])
        rows[row.key] = row
    end
    return rows
end

local api, event = runtime()
event(nil, "PLAYER_LOGIN")
local myProfile = assert(api.GetProfile(alice))
local my = index(myProfile)
assert(my["manual/10"].target == 5 and my["manual/11"].target == 3)
assert(my["reagent/12"].target == 0 and my["tier/bandage"].target == 0)
assert(my["consumable/10/Travel"].target == 2 and my["consumable/10/Raid"].target == 7
    and my["consumable/10/Raid"].enabled == false and my["consumable/13/Travel"].target == 0
    and my["empty/0/Empty"], "capture every preset and keep its own target even for shared items")
assert(#api.Cells(myProfile, "Raid") == 2 and #api.Cells(myProfile, "14") == 1)
assert(table.concat(api.PresetNames(myProfile), ",") == "Empty,Raid,Travel", "list disabled and empty presets once each")
local raid, empty = {}, {}
for _, cell in ipairs(api.Cells(myProfile, "", "Raid")) do raid[cell.row.key] = cell.row end
for _, cell in ipairs(api.Cells(myProfile, "", "Empty")) do empty[cell.row.key] = cell.row end
assert(raid["consumable/10/Raid"].target == 7 and not raid["consumable/10/Travel"]
    and raid["manual/10"] and raid["tier/bandage"] and raid["reagent/12"])
assert(empty["empty/0/Empty"] and not empty["consumable/10/Raid"] and not empty["consumable/10/Travel"])
local presetCells = api.Cells(myProfile, "Preset restock")
assert(#presetCells == 2 and presetCells[1].row.kind == "tier" and presetCells[2].row.kind == "reagent"
    and presetCells[1].source == presetCells[2].source, "built-in targets and spell reagents share Preset restock")
assert(api.Edit(alice, "manual/10", "target", 16) and settings[alice].restockItems[10].targetQuantity == 16)
assert(api.Edit(alice, "manual/10", "bankStash", true) and settings[alice].restockItems[10].bankStash)
assert(api.Edit(alice, "tier/bandage", "target", 23) and tier[alice] == 23)
assert(api.Edit(alice, "consumable/10/Raid", "target", 17)
    and presets[alice].presets.Raid.restockTargets[10] == 17 and presets[alice].presets.Travel.restockTargets[10] == 2)
assert(api.Edit(alice, "manual/11", "target", 0) and not index(api.GetProfile(alice))["manual/11"])
assert(not api.Edit(alice, "manual/10", "target", 1000) and not api.GetProfile(bob))

current, alice.currentlyActive, bob.currentlyActive = bob, false, true
event(nil, "PLAYER_LOGIN")
local bobProfile = assert(api.GetProfile(bob))
local other = index(bobProfile)
assert(other["manual/10"].target == 8 and not api.GetProfile(stranger))
current, alice.currentlyActive, bob.currentlyActive = alice, true, false
assert(api.Edit(bob, "manual/10", "target", 20))
assert(api.Edit(bob, "manual/11", "target", 30))
assert(api.Edit(bob, "consumable/10/Raid", "target", 22))
assert(api.Edit(bob, "consumable/10/Raid", "countBank", true))
local pending, waiting = api.Value(bobProfile, other["manual/10"], "target")
assert(pending == 20 and waiting and settings[bob].restockItems[10].targetQuantity == 8
    and settings[alice].restockItems[10].targetQuantity == 16)
assert(api.Value(bobProfile, other["manual/10"], "countBank") == true,
    "item-wide bank flags are shared across the manual and preset cells")
local before = #targetWrites
local restarted, login = runtime()
login(nil, "PLAYER_LOGIN")
assert(#targetWrites == before, "logging into the requester again cannot apply an alt's edits")
settings[bob].restockItems[11].targetQuantity = 99
current, alice.currentlyActive, bob.currentlyActive = bob, false, true
login(nil, "PLAYER_LOGIN")
local applied = assert(restarted.GetProfile(bob))
assert(settings[bob].restockItems[10].targetQuantity == 20 and settings[bob].restockItems[10].countBank)
assert(presets[bob].presets.Raid.restockTargets[10] == 22 and presets[bob].presets.Travel.restockTargets[10] == 4)
assert(not next(applied.pending) and settings[bob].restockItems[11].targetQuantity == 99 and next(applied.conflicts),
    "edits apply once to the saved character and preserve a conflicting native change")
local pulses = notifications
handlers.policy(nil, "inventory")
assert(notifications == pulses, "bag events do not rebuild the saved settings")
login(nil, "PLAYER_LOGIN")
assert(#targetWrites == before + 1)

settings[bob].restockItems[15] = {targetQuantity = 4}
login(nil, "SPELLS_CHANGED")
assert(index(restarted.GetProfile(bob))["manual/15"].target == 4)
pulses = notifications
login(nil, "GET_ITEM_INFO_RECEIVED", 99999, true)
login(nil, "ITEM_DATA_LOAD_RESULT", 15, false)
assert(notifications == pulses, "unrelated and failed item-data events skip reclassification")
lateReagent[bob] = true
login(nil, "ITEM_DATA_LOAD_RESULT", 15, true)
local classified = restarted.GetProfile(bob)
assert(not index(classified)["manual/15"] and index(classified)["reagent/15"].target == 4)
local resolved = restarted.Cells(classified, "Late reagent")
assert(#resolved == 1 and resolved[1].source == "Preset restock")
assert(restarted.Edit(bob, "reagent/15", "target", 0) and index(classified)["reagent/15"].target == 0)

lateReagent[bob] = nil
login(nil, "SPELLS_CHANGED")
settings[bob].restockItems[15].targetQuantity = 4
login(nil, "SPELLS_CHANGED")
current, alice.currentlyActive, bob.currentlyActive = alice, true, false
assert(restarted.Edit(bob, "manual/15", "target", 6))
lateReagent[bob] = true
current, alice.currentlyActive, bob.currentlyActive = bob, false, true
login(nil, "PLAYER_LOGIN")
assert(index(classified)["reagent/15"].target == 6 and not next(classified.pending),
    "an alt's saved edit follows the same item when the spell book classifies it as a reagent")

local hooks, refreshes = 0, {}
FluxRestockList = {OnActiveReagentsFinalized = function() reagentScanComplete = true end}
hooksecurefunc = function(owner, method, callback)
    hooks = hooks + 1
    local original = owner[method]
    owner[method] = function(...)
        original(...)
        callback(...)
    end
end
login(nil, "ADDON_LOADED", "_FluxUI")
login(nil, "PLAYER_LOGIN")
assert(hooks == 1 and not index(classified)["reagent/16"])
C_Timer = {After = function(_, callback) refreshes[#refreshes + 1] = callback end}
pulses = notifications
FluxRestockList.OnActiveReagentsFinalized({})
FluxRestockList.OnActiveReagentsFinalized({})
assert(#refreshes == 1 and notifications == pulses, "finished reagent scans coalesce to one deferred refresh")
refreshes[1]()
local discovered = restarted.Cells(classified, "New reagent")
assert(#discovered == 1 and discovered[1].row.target == 0 and discovered[1].source == "Preset restock",
    "new zero-target reagents appear as soon as FluxUI finishes scanning")

do
    local previousItem = C_Item
    local reads, names = {}, {[501] = "Travel item", [503] = "Chronoboon", [504] = "Global reagent"}
    C_Item = {GetItemNameByID = function(id)
        reads[id] = (reads[id] or 0) + 1
        return names[id]
    end}
    local profile = {rows = {
        {key = "consumable/501/Travel", kind = "consumable", itemID = 501, preset = "Travel"},
        {key = "consumable/502/Raid", kind = "consumable", itemID = 502, preset = "Raid", enabled = false},
        {key = "consumable/503/Raid", kind = "consumable", itemID = 503, preset = "Raid", chronoboon = true},
        {key = "reagent/504", kind = "reagent", itemID = 504},
    }}
    local travel = restarted.Cells(profile, "   ", "Travel")
    assert(#travel == 3 and reads[501] == 1 and not reads[502] and reads[503] == 1 and reads[504] == 1,
        "preset filtering looks up only visible preset items and shared rows")
    local raid = restarted.Cells(profile, "502", "Raid")
    assert(#raid == 1 and raid[1].row.itemID == 502 and reads[502] == 1)
    names[502] = "Newly loaded item"
    raid = restarted.Cells(profile, "newly loaded item", "Raid")
    assert(#raid == 1 and raid[1].name == names[502] and reads[502] == 2,
        "selecting another preset resolves its current item name, including later item data")
    C_Item = previousItem
end

print("Restock cell observations, active edits, all consumable presets, and safe alt edits passed")
