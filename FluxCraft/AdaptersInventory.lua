-- FluxCraft's only inventory source is FluxUI's selected inventory facade.
-- Counts used for crafting are carried-bag counts for the current character.
local _, ns = ...
ns = ns or {}

local Adapter = {}
ns.InventoryAdapter = Adapter

local listenerKey = "FluxCraft.Inventory"
local boundInventory
local onChange
local revision, nonBagRevision = 0, 0
local sourceGeneration = 0
local lastSource

local function Inventory()
    local flux = rawget(_G, "Flux")
    return flux and flux.Inventory or nil
end

local unavailable = "FluxUI inventory unavailable"

local function Readiness(inv)
    if not inv or type(inv.GetCount) ~= "function" then
        return nil, false, unavailable
    end
    local ready = type(inv.IsReady) == "function" and inv.IsReady() == true
    local reliable = ready and (type(inv.IsReliable) ~= "function" or inv.IsReliable() == true)
    local reason = not ready and "FluxUI inventory initializing" or not reliable and "FluxUI inventory settling" or nil
    return ready, reliable, reason
end

local function Status(inv)
    local ready, reliable, reason = Readiness(inv)
    if ready == nil then return {ready = false, reliable = false, source = "none", reason = reason} end
    local source = type(inv.GetSource) == "function" and inv.GetSource() or "none"
    local bagGeneration = type(inv.GetSnapshotGeneration) == "function"
        and (tonumber(inv.GetSnapshotGeneration("bags")) or 0) or 0
    return {
        ready = ready,
        reliable = reliable,
        source = source,
        bagGeneration = bagGeneration,
        sourceGeneration = sourceGeneration,
        revision = revision,
        reason = reason,
    }
end

function Adapter.GetStatus()
    return Status(Inventory())
end

function Adapter.GetRevision()
    local status = Status(Inventory())
    return tostring(status.source) .. ":" .. tostring(status.sourceGeneration)
        .. ":" .. tostring(status.bagGeneration) .. ":" .. tostring(status.revision)
end

-- A repeated bag notification can share the same published snapshot. Mail
-- verification and other inventory regions must still invalidate the plan.
function Adapter.GetPlanningRevision()
    local status = Status(Inventory())
    return tostring(status.source) .. ":" .. status.sourceGeneration .. ":" .. status.bagGeneration
        .. ":" .. tostring(status.reliable) .. ":" .. (status.bagGeneration > 0 and nonBagRevision or revision)
end

local function HandleChange(ctx)
    local status = Status(Inventory())
    if status.source ~= lastSource then
        lastSource = status.source
        sourceGeneration = sourceGeneration + 1
        status.sourceGeneration = sourceGeneration
        status.handover = true
    end
    revision = revision + 1
    local regions = ctx and ctx.regions
    if not regions or not regions.bags or regions.mail or regions.bank or regions.warband or regions.professions then
        nonBagRevision = nonBagRevision + 1
    end
    status.revision = revision
    if type(onChange) == "function" then
        onChange(status, ctx)
    end
end

function Adapter.Start(callback)
    if callback ~= nil then
        onChange = callback
    end
    local inv = Inventory()
    if not inv or type(inv.Register) ~= "function" or type(inv.GetCount) ~= "function" then
        return false, unavailable
    end
    local newInventory = boundInventory and boundInventory ~= inv
    if newInventory and type(boundInventory.Unregister) == "function" then
        boundInventory.Unregister(listenerKey)
    end
    boundInventory = inv
    inv.Register(listenerKey, HandleChange, { tier = "light", regions = { "bags", "bank", "warband", "professions", "mail" } })
    local source = type(inv.GetSource) == "function" and inv.GetSource() or "none"
    if newInventory or source ~= lastSource then
        lastSource = source
        sourceGeneration = sourceGeneration + 1
        revision = revision + 1
    end
    return true, Status(inv)
end

function Adapter.Stop()
    if boundInventory and type(boundInventory.Unregister) == "function" then
        boundInventory.Unregister(listenerKey)
    end
    boundInventory = nil
    onChange = nil
end

local bagsOnly = {
    bags = true, bank = false, warband = false, equipped = false,
    mail = false, void = false, auctions = false, guild = false,
}

local function readable(value)
    return not issecretvalue or not issecretvalue(value)
end

local function wholeCount(value)
    return readable(value) and type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0
end

local function CarriedCount(inv, itemID)
    itemID = tonumber(itemID)
    if not itemID or itemID <= 0 then
        return nil, "invalid item ID"
    end
    local ok, count = pcall(inv.GetCount, itemID, bagsOnly)
    if not ok or not readable(count) or type(count) ~= "number" or count < 0 or count >= math.huge then
        return nil, "FluxUI count unavailable"
    end
    return math.floor(count), nil
end

function Adapter.Count(itemID)
    local inv = Inventory()
    local _, reliable, reason = Readiness(inv)
    if not reliable then return nil, reason end
    return CarriedCount(inv, itemID)
end

function Adapter.CraftVariantKey(itemID, link)
    if not wholeCount(itemID) or itemID == 0 or not readable(link) or type(link) ~= "string" then return end
    local payload = link:match("|H(item:[%d:%-]+)|h") or link:match("^(item:[%d:%-]+)$")
    if not payload or tonumber(payload:match("^item:(%d+):") or payload:match("^item:(%d+)$")) ~= itemID then return end
    -- Strip viewer level and specialization. Keep the item's context, bonuses and modifiers.
    payload = payload:gsub("^(item:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*):[^:]*:[^:]*", "%1::")
    return (payload:gsub(":+$", ""))
end

local function scanVariant(bags, container, itemID, variantKey)
    local exact, total, seen = 0, 0, {}
    if type(bags) ~= "table" or #bags == 0 then return end
    for _, bag in ipairs(bags) do
        if not readable(bag) or type(bag) ~= "number" or bag % 1 ~= 0 or seen[bag] then return end
        seen[bag] = true
        local slots = container.GetNumSlots(bag)
        if not wholeCount(slots) then return end
        for slot = 1, slots do
            local info, empty = container.GetItemInfo(bag, slot)
            if not readable(info) then return end
            if info ~= nil then
                if type(info) ~= "table" or not wholeCount(info.itemID) or info.itemID == 0 then return end
                if info.itemID == itemID then
                    local key = Adapter.CraftVariantKey(itemID, info.hyperlink)
                    local count = info.stackCount
                    if not key or not wholeCount(count) or count == 0 then return end
                    if key == variantKey then exact = exact + count end
                    total = total + count
                end
            elseif empty == false then
                return
            end
        end
    end
    return exact, total
end

-- Confirm native slot detail against the selected inventory source before reporting carried variant units.
function Adapter.CountVariant(itemID, variantKey)
    if not variantKey or Adapter.CraftVariantKey(itemID, variantKey) ~= variantKey then return end
    local flux = rawget(_G, "Flux")
    local inv, container = flux and flux.Inventory, flux and flux.Container
    local containers = inv and inv.Containers
    local status = Status(inv)
    if not (status.reliable and containers and type(containers.GetCarriedBagIDs) == "function"
        and container and type(container.GetNumSlots) == "function" and type(container.GetItemInfo) == "function") then return end
    local ok, bags = pcall(containers.GetCarriedBagIDs)
    if not ok or not readable(bags) then return end
    local scanned, exact, total = pcall(scanVariant, bags, container, itemID, variantKey)
    if not scanned or exact == nil or total ~= CarriedCount(inv, itemID) then return end
    local current = Status(Inventory())
    if Inventory() ~= inv or not current.reliable or current.source ~= status.source
        or current.sourceGeneration ~= status.sourceGeneration or current.bagGeneration ~= status.bagGeneration then return end
    return exact
end

-- Keep one claim per native purchase, even when several jobs share its units.
function Adapter.CaptureVendorCost(claim, live, units, copper, before, observation, job, stockpilePolicy)
    if claim == false then return false end
    local flux = rawget(_G, "Flux")
    local costs = flux and flux.AcquisitionCosts
    if not (costs and costs.RecordAcquisition and costs.NewTransactionID and costs.GetIdentity and costs.GetCurrentOwner and GetServerTime
        and Adapter.CraftVariantKey and Adapter.CountVariant and wholeCount(copper)) then return false end
    local identity = costs.GetIdentity(live.itemLink)
    if claim then
        if identity ~= claim.identity or live.marketContext ~= claim.market then return false end
    else
        local current = Adapter.GetStatus()
        if not (identity and observation.reliable and observation.source ~= "none" and current.reliable
            and current.source == observation.source and current.sourceGeneration == observation.sourceGeneration
            and Adapter.Count(live.itemID) == before) then return false end
        local variant = Adapter.CraftVariantKey(live.itemID, live.itemLink)
        local variantBefore = variant and Adapter.CountVariant(live.itemID, variant)
        local at, owner = GetServerTime(), costs.GetCurrentOwner()
        if not (wholeCount(variantBefore) and wholeCount(at) and at > 0 and owner) then return false end
        local id = costs.NewTransactionID()
        if not id then return false end
        claim = {id = id, owner = owner, identity = identity, variant = variant, market = live.marketContext,
            before = before, variantBefore = variantBefore, sourceGeneration = current.sourceGeneration,
            at = at, job = job, policy = stockpilePolicy, quantity = 0, copper = 0}
    end
    claim.quantity, claim.copper = claim.quantity + units, claim.copper + copper
    return claim
end

function Adapter.ConfirmVendorCost(claim, itemID, count, status)
    if claim.recorded or not status.reliable or status.sourceGeneration ~= claim.sourceGeneration
        or count ~= claim.before + claim.quantity then return end
    local flux = rawget(_G, "Flux")
    local costs = flux and flux.AcquisitionCosts
    local at = GetServerTime and GetServerTime()
    if not (wholeCount(at) and at >= claim.at and at - claim.at <= 15 and costs and costs.RecordAcquisition
        and costs.GetCurrentOwner and costs.GetCurrentOwner() == claim.owner
        and Adapter.CountVariant(itemID, claim.variant) == claim.variantBefore + claim.quantity) then return end
    claim.recorded = costs.RecordAcquisition({id = claim.id, owner = claim.owner, identity = claim.identity,
        quantity = claim.quantity, copper = claim.copper, at = claim.at, source = "vendor",
        market = claim.market, policy = claim.policy, job = claim.job,
        evidence = "carried-vendor-receipt", confirmed = true}) or nil
end

-- Verify just the recipe's carried item IDs in one native slot pass.
function Adapter.CaptureCraftCostStock(itemIDs)
    local flux = rawget(_G, "Flux")
    local inv, container, ledger = flux and flux.Inventory, flux and flux.Container, flux and flux.AcquisitionCosts
    local containers = inv and inv.Containers
    local status = Status(inv)
    if not (status.reliable and containers and containers.GetCarriedBagIDs and ledger and ledger.GetIdentity
        and container and container.GetNumSlots and container.GetItemInfo) then return end
    local bags = containers.GetCarriedBagIDs()
    if type(bags) ~= "table" or #bags == 0 then return end
    local counts, seen = {}, {}
    for itemID in pairs(itemIDs) do counts[itemID] = {quantity = 0} end
    for _, bag in ipairs(bags) do
        if not readable(bag) or type(bag) ~= "number" or bag % 1 ~= 0 or seen[bag] then return end
        seen[bag] = true
        local slots = container.GetNumSlots(bag)
        if not wholeCount(slots) then return end
        for slot = 1, slots do
            local info, empty = container.GetItemInfo(bag, slot)
            if not readable(info) then return end
            if info then
                if type(info) ~= "table" or not wholeCount(info.itemID) or info.itemID == 0 then return end
                local entry = counts[info.itemID]
                if entry then
                    local identity, quantity = ledger.GetIdentity(info.hyperlink), info.stackCount
                    if not identity or tonumber(identity:match("^item:(%d+)")) ~= info.itemID
                        or not wholeCount(quantity) or quantity == 0 then return end
                    if not entry.variants and entry.identity and entry.identity ~= identity then
                        entry.mixed = true
                        entry.variants = {[entry.identity] = entry.quantity}
                    end
                    if entry.variants then
                        entry.variants[identity] = (entry.variants[identity] or 0) + quantity
                    end
                    entry.identity = identity
                    entry.quantity = entry.quantity + quantity
                end
            elseif empty == false then
                return
            end
        end
    end
    for itemID, entry in pairs(counts) do
        if entry.quantity ~= CarriedCount(inv, itemID) then return end
    end
    local current = Status(Inventory())
    if Inventory() ~= inv or not current.reliable or current.source ~= status.source
        or current.sourceGeneration ~= status.sourceGeneration or current.bagGeneration ~= status.bagGeneration then return end
    return counts, current
end

-- Returns a detached map. No direct Syndicator or FluxUI snapshot handles escape.
function Adapter.Snapshot(itemIDs)
    local inv = Inventory()
    local status = Status(inv)
    if not status.reliable then
        return nil, status.reason, status
    end
    local counts = {}
    if type(itemIDs) == "table" then
        for _, itemID in ipairs(itemIDs) do
            local count, reason = CarriedCount(inv, itemID)
            if count == nil then
                return nil, reason, status
            end
            counts[tonumber(itemID)] = count
        end
    elseif type(inv.GetUniqueItems) == "function" then
        local ok, items = pcall(inv.GetUniqueItems, bagsOnly)
        if not ok or type(items) ~= "table" then
            return nil, "FluxUI item snapshot unavailable", status
        end
        for itemID, record in pairs(items) do
            local id = tonumber(itemID)
            local count = record and tonumber(record.count)
            if id and count and count > 0 then
                counts[id] = math.floor(count)
            end
        end
    else
        return nil, "FluxUI item snapshot unavailable", status
    end
    local currentInventory = Inventory()
    local current = Status(currentInventory)
    if not current.reliable or current.source ~= status.source or current.sourceGeneration ~= status.sourceGeneration
        or current.bagGeneration ~= status.bagGeneration or currentInventory ~= inv then
        return nil, current.reason or "FluxUI inventory changed during capture", current
    end
    return counts, nil, status
end

-- Inbox observations describe this character's mail, separate from predicted deliveries.
function Adapter.InformationalMailCount(itemID)
    local inv = Inventory()
    local mail = inv and inv.Mail
    if not mail or type(mail.GetObservedCount) ~= "function" then return end
    local ok, observed, cached = pcall(mail.GetObservedCount, itemID)
    if not ok then return end
    if wholeCount(observed) then return observed, false end
    if wholeCount(cached) and cached > 0 then return cached, true end
end

-- Network inventory rows from another crafter are display-only observations.
function Adapter.InformationalRecordedStock(itemID, actorKey, snapshot)
    local bags, bank, mail = 0, 0, 0
    local rows = snapshot and snapshot.byItem and snapshot.byItem[itemID]
    for _, row in ipairs(rows or {}) do
        if row.characterKey == actorKey and (row.status == "live" or row.status == "cached")
            and wholeCount(row.quantity) then
            if row.location == "bags" then bags = bags + row.quantity
            elseif row.location == "bank" then bank = bank + row.quantity
            elseif row.location == "mail" then mail = mail + row.quantity end
        end
    end
    return bags, bank, mail
end

-- Cached bank stock is informational. The planner never calls this method.
function Adapter.InformationalBankCount(itemID)
    local inv = Inventory()
    if not inv or type(inv.GetCount) ~= "function" then
        return nil
    end
    local ok, count = pcall(inv.GetCount, itemID, {
        bags = false, bank = true, warband = false, equipped = false,
        mail = false, void = false, auctions = false, guild = false,
    })
    return ok and tonumber(count) or nil
end

return Adapter
