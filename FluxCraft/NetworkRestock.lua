local addonName, FC = ...
local Restock = {}
FC.NetworkRestock = Restock
if FC.disabled and FC.enchantingTarget ~= "retail" then return end

local L = FC.L.network
local groups = {tier = 1, reagent = 2, consumable = 3, empty = 3, manual = 4}
local tierOrder = {food = 1, water = 2, bandage = 3, healPotion = 4, manaPotion = 5}
local flags = {countBank = true, bankRestock = true, bankStash = true}
local observing, scheduled, subscribed, hookedReagentList
local manualCandidates = {}

local function public(value)
    return not issecretvalue or not issecretvalue(value)
end

local function integer(value, minimum, maximum)
    local number = public(value) and tonumber(value)
    if number and number >= minimum and number <= maximum and number % 1 == 0 then return number end
end

local function text(value)
    if public(value) and type(value) == "string" and value ~= "" then return value end
end

local function currentActor()
    local inventory = FC.NetworkInventory
    return inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
end

local function storeFor(actor, create)
    if not actor or not actor.scopeVerified or actor.hidden or actor.stockUnverified then return end
    local world = FC.NetworkOrders and FC.NetworkOrders.GetScope and FC.NetworkOrders.GetScope(actor)
    if not world then return end
    local db = FC.state and FC.state.db or _G.FluxLogisticsDB
    if not db and create and FC.enchantingTarget == "retail" then
        if type(_G.FluxCraftDB) == "table" and not (FC.state and FC.state.ready) then return end
        db = {}
        _G.FluxLogisticsDB = db
    end
    if type(db) ~= "table" or (tonumber(db.schema) or 0) > 2 then return end
    if not db.characterRestock and create then db.characterRestock = {} end
    local store = db.characterRestock
    if type(store) == "table" then return store, world .. "/" .. actor.key end
end

local function rowKey(kind, id, preset)
    return kind .. "/" .. id .. (preset and "/" .. preset or "")
end

local function fieldKey(row, field)
    if row.itemID and flags[field] then return "item/" .. row.itemID .. "/" .. field end
    return row.key .. "/" .. field
end

local function numberFrom(tableValue, id)
    return type(tableValue) == "table" and (tableValue[id] or tableValue[tostring(id)])
end

local function capture()
    local vendor = _G.FluxVendorAuto
    if not (vendor and vendor.GetSettings and vendor.GetRestockTargetItems) then return end
    local settings = vendor.GetSettings()
    if type(settings) ~= "table" or type(settings.restockItems) ~= "table" then return end
    local entries = vendor.GetRestockTargetItems({forOptionsPanel = true, policyOnly = true})
    if type(entries) ~= "table" then return end
    local items, rows, byKey, observedReagents = {}, {}, {}, {}
    local consumables = _G.FluxNCConsumables
    local config = consumables and consumables.GetData and consumables.GetData()
    local function add(kind, source, id, preset, target, enabled, presetIndex)
        local key = rowKey(kind, id, preset)
        if byKey[key] then return end
        local itemID = kind ~= "tier" and kind ~= "empty" and id or nil
        local record = {key = key, kind = kind, itemID = itemID, preset = preset,
            name = text(source.name), tier = kind == "tier" and id or nil, target = target, enabled = enabled,
            presetIndex = presetIndex,
            bagCount = integer(source.bagCount, 0, 2147483647), bankCount = integer(source.bankCount, 0, 2147483647)}
        if public(source.texture) and (type(source.texture) == "number" or type(source.texture) == "string") then
            record.icon = source.texture
        end
        local item = itemID and numberFrom(settings.restockItems, itemID)
        local countBank = source.countBank == true
        if type(item) == "table" then countBank = item.countBank == true end
        if kind ~= "empty" then record.countBank = countBank end
        if itemID then
            record.bankRestock = type(item) == "table" and item.bankRestock == true or false
            record.bankStash = type(item) == "table" and item.bankStash == true or false
        end
        record.charges = source.isCharge == true
        rows[#rows + 1], byKey[key] = record, record
        return record
    end
    for _, entry in ipairs(entries) do
        local tier = entry.isTierRestock and text(entry.tierKind)
        local id = integer(entry.itemID, 1, 2147483647)
        if tier then add("tier", entry, tier, nil, integer(entry.target, 0, 9999) or 0)
        elseif id then
            items[id] = entry
            if entry.restockSource == "spellReagent" or entry.isSpellReagent == true then
                observedReagents[id] = true
                add("reagent", entry, id, nil, integer(entry.target, 0, 999) or 0)
            end
        end
    end
    for key, item in pairs(settings.restockItems) do
        local id = integer(key, 1, 2147483647)
        local target = type(item) == "table" and not item.dismissed and integer(item.targetQuantity, 1, 999)
        if id and target and not observedReagents[id]
            and (type(key) == "number" or settings.restockItems[id] == nil) then
            local reagent = items[id] and items[id].restockSource == "spellReagent"
                or vendor.IsKnownSpellReagentItem and vendor.IsKnownSpellReagentItem(id)
            add(reagent and "reagent" or "manual", items[id] or {}, id, nil, target)
        end
    end
    if type(config) == "table" and type(config.presets) == "table" then
        for name, preset in pairs(config.presets) do
            if text(name) and type(preset) == "table" then
                local enabled = preset.enabled ~= false and preset.restockEnabled ~= false
                local hadItem
                for index, key in ipairs(type(preset.items) == "table" and preset.items or {}) do
                    local id = integer(key, 1, 2147483647)
                    if id and not (consumables.IsChronoboonItem and consumables.IsChronoboonItem(id)) then
                        add("consumable", items[id] or {}, id, name,
                            integer(numberFrom(preset.restockTargets, id), 0, 999) or 0, enabled, index)
                        hadItem = true
                    end
                end
                if name == config.activePreset and consumables.GetRestockUIItemIDs
                    and consumables.GetChronoboonRestockTarget and consumables.IsChronoboonItem then
                    for _, id in ipairs(consumables.GetRestockUIItemIDs() or {}) do
                        if integer(id, 1, 2147483647) and consumables.IsChronoboonItem(id) then
                            local cell = add("consumable", items[id] or {}, id, name,
                                integer(consumables.GetChronoboonRestockTarget(), 0, 999) or 0, enabled)
                            if cell then cell.chronoboon = true end
                        end
                    end
                end
                if not hadItem then add("empty", {name = name}, 0, name, nil, enabled) end
            end
        end
    end
    return rows, byKey
end

local function read()
    local ok, rows, keys = pcall(capture)
    if ok then return rows, keys end
end

local function setOwnerValue(row, field, value)
    local vendor, tiers, consumables = _G.FluxVendorAuto, _G.FluxRestockTiers, _G.FluxNCConsumables
    local setter, subject, preset
    if row.tier then
        setter = tiers and (field == "target" and tiers.SetTarget or field == "countBank" and tiers.SetCountBankFlag)
        subject = row.tier
    elseif field == "target" and row.preset then
        setter = consumables and consumables.SetPresetRestockTarget
        subject, preset = row.itemID, row.preset
    elseif field == "target" then
        setter, subject = vendor.SetRestockTarget, row.itemID
        if row.kind == "manual" and value == 0 and vendor.RemoveRestockItem then
            local ok, result = pcall(vendor.RemoveRestockItem, subject)
            return ok and result ~= false
        end
    elseif flags[field] then
        setter, subject = vendor.SetRestockItemFlag, row.itemID
    end
    if not setter or not subject then return false end
    local ok, result
    if flags[field] and not row.tier then ok, result = pcall(setter, subject, field, value)
    else ok, result = pcall(setter, subject, value, false, preset) end
    return ok and result ~= false
end

local function emit(key)
    if Restock.OnChanged then Restock.OnChanged(key) end
end

local function findEditRow(keys, key)
    local row = keys[key]
    if row then return row end
    local itemID = key:match("^manual/(%d+)$")
    if itemID then return keys["reagent/" .. itemID] end
end

function Restock.Observe()
    if observing then return end
    local actor = currentActor()
    if not actor or not actor.currentlyActive then return end
    local store, key = storeFor(actor, true)
    if not store then return end
    observing = true
    local rows, byKey = read()
    local profile = store[key]
    if rows then
        profile = profile or {pending = {}, conflicts = {}}
        local applied = {}
        -- Targets can remove a manual cell. Apply its flags first.
        for _, fieldIsTarget in ipairs({false, true}) do
            for id, edit in pairs(profile.pending) do
                if (edit.field == "target") == fieldIsTarget then
                    local row = findEditRow(byKey, edit.key)
                    if row and row[edit.field] == edit.value
                        or not row and edit.field == "target" and edit.value == 0 and edit.key:match("^manual/") then
                        profile.pending[id] = nil
                    elseif not row or row[edit.field] ~= edit.before then
                        profile.pending[id], profile.conflicts[id] = nil, true
                    elseif setOwnerValue(row, edit.field, edit.value) then
                        applied[id] = row
                    end
                end
            end
        end
        if next(applied) then
            local updatedRows, updatedKeys = read()
            if updatedRows then
                rows = updatedRows
                for id, before in pairs(applied) do
                    local edit = profile.pending[id]
                    local row = findEditRow(updatedKeys, edit.key)
                    if row and row[edit.field] == edit.value
                        or not row and before.kind == "manual" and edit.field == "target" and edit.value == 0 then
                        profile.pending[id] = nil
                    end
                end
            end
        end
        profile.rows = rows
        store[key] = profile
        manualCandidates = {}
        for _, row in ipairs(rows) do
            if row.kind == "manual" then manualCandidates[row.itemID] = true end
        end
    end
    observing = nil
    if rows then emit(actor.key); return profile end
end

function Restock.GetProfile(actor)
    local store, key = storeFor(actor)
    return store and store[key]
end

function Restock.Value(profile, row, field)
    local pending = profile.pending
    local key = fieldKey(row, field)
    local edit = pending[key]
    if edit then return edit.value, true end
    return row[field], false, profile.conflicts[key]
end

function Restock.Edit(actor, rowKeyValue, field, value)
    local profile = Restock.GetProfile(actor)
    if not profile then return false end
    for _, row in ipairs(profile.rows) do
        if row.key == rowKeyValue and row.target ~= nil and row[field] ~= nil
            and (field == "target" and type(value) == "number" and integer(value, 0, row.tier and 9999 or 999)
                or flags[field] and type(value) == "boolean") then
            local id = fieldKey(row, field)
            profile.conflicts[id] = nil
            profile.pending[id] = value ~= row[field]
                and {key = row.key, field = field, before = row[field], value = value} or nil
            local active = currentActor()
            if active and active.key == actor.key and active.currentlyActive then Restock.Observe()
            else emit(actor.key) end
            return true
        end
    end
    return false
end

function Restock.PresetNames(profile)
    local names, seen = {}, {}
    for _, row in ipairs(profile and profile.rows or {}) do
        if row.preset and not seen[row.preset] then
            names[#names + 1], seen[row.preset] = row.preset, true
        end
    end
    table.sort(names)
    return names
end

function Restock.Cells(profile, filter, preset)
    local cells = {}
    if not profile then return cells end
    local getName = C_Item and C_Item.GetItemNameByID or GetItemInfo
    filter = (filter or ""):lower():match("^%s*(.-)%s*$")
    for _, row in ipairs(profile.rows) do
        if not preset or not row.preset or row.chronoboon or row.preset == preset then
            local name = row.name or row.itemID and (getName and text(getName(row.itemID)) or FC.L.item:format(row.itemID))
                or row.tier or row.preset
            local source = row.chronoboon and L.restockKinds.reagent
                or row.preset and L.restockConsumablePreset:format(row.preset) or L.restockKinds[row.kind]
            if row.enabled == false and not row.chronoboon then source = source .. " · " .. L.restockDisabled end
            if filter == "" or name:lower():find(filter, 1, true) or source:lower():find(filter, 1, true)
                or row.itemID and filter == tostring(row.itemID) then
                local group = row.chronoboon and groups.reagent or groups[row.kind] or 4
                cells[#cells + 1] = {row = row, name = name, source = source, group = group}
            end
        end
    end
    table.sort(cells, function(a, b)
        if a.group ~= b.group then return a.group < b.group end
        local rowA, rowB = a.row, b.row
        if rowA.preset ~= rowB.preset then return (rowA.preset or "") < (rowB.preset or "") end
        local orderA = tierOrder[rowA.tier] or rowA.presetIndex or math.huge
        local orderB = tierOrder[rowB.tier] or rowB.presetIndex or math.huge
        if orderA ~= orderB then return orderA < orderB end
        if a.name ~= b.name then return a.name < b.name end
        return rowA.key < rowB.key
    end)
    return cells
end

local function schedule()
    if scheduled or observing then return end
    scheduled = true
    local function update()
        scheduled = nil
        Restock.Observe()
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, update) else update() end
end

local function subscribe()
    local policy = _G.Flux and _G.Flux.RestockPolicy
    if policy and policy.Subscribe and policy ~= subscribed then
        subscribed = policy
        policy.Subscribe("FluxLogistics.RestockCells", function(_, reason)
            if reason ~= "inventory" and reason ~= "coverage" then schedule() end
        end)
    end
    -- The spellbook scan can finish after login without changing any saved targets.
    local list = _G.FluxRestockList
    if list and hookedReagentList ~= list and type(list.OnActiveReagentsFinalized) == "function"
        and type(hooksecurefunc) == "function" then
        hooksecurefunc(list, "OnActiveReagentsFinalized", schedule)
        hookedReagentList = list
    end
end

if FC.On and not FC.disabled then FC:On("READY", schedule) end
if CreateFrame then
    local events = CreateFrame("Frame")
    for _, event in ipairs({"PLAYER_LOGIN", "PLAYER_LOGOUT", "SPELLS_CHANGED", "ADDON_LOADED"}) do
        events:RegisterEvent(event)
    end
    for _, event in ipairs({"GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT"}) do
        pcall(events.RegisterEvent, events, event)
    end
    events:SetScript("OnEvent", function(_, event, name, success)
        if event == "PLAYER_LOGOUT" then Restock.Observe()
        elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
            local itemID = integer(name, 1, 2147483647)
            if itemID and manualCandidates[itemID] and success ~= false then schedule() end
        elseif event ~= "ADDON_LOADED" or name == addonName or name == "_FluxUI" then
            subscribe()
            schedule()
        end
    end)
end
