local _, FC = ...
local Network = {}
FC.Network = Network

local cached
local personalStorage = {"bags", "bank"}

local function number(value, minimum)
    return not (issecretvalue and issecretvalue(value)) and type(value) == "number"
        and value >= minimum and value < math.huge and value or nil
end

local function units(value)
    return number(value, 1) and value % 1 == 0 and value or nil
end

local function observed(status)
    return status == "live" or status == "cached"
end

local function wallTime(now)
    return number(now, 1) or GetServerTime and number(GetServerTime(), 1) or time and number(time(), 1)
end

function Network.IsObservedMail(row, now)
    if not row or row.location ~= "mail" or not observed(row.status) or not units(row.quantity) then return false end
    if row.expiresAt == nil then return true end
    local expiresAt = number(row.expiresAt, 1)
    now = wallTime(now)
    return expiresAt ~= nil and now ~= nil and expiresAt > now
end

local function itemName(itemID, stock, recipes)
    for _, row in ipairs(stock) do
        local name = row.link and row.link:match("|h%[(.-)%]|h")
        if name then return name end
    end
    local itemAPI = C_Item and C_Item.GetItemNameByID
    if itemAPI and (not C_Item.IsItemDataCachedByID or C_Item.IsItemDataCachedByID(itemID)) then
        local name = itemAPI(itemID)
        if not (issecretvalue and issecretvalue(name)) and type(name) == "string" then return name end
    end
    local recipe = recipes[1]
    return recipe and (recipe.itemName or recipe.name) or FC.L.item:format(itemID)
end

local function addIndexedItems(data, stockByItem, recipesByItem, keys)
    for key in pairs(keys) do
        local itemID = tonumber(key)
        if itemID and not data.byItem[itemID] then
            local stock = stockByItem[itemID] or stockByItem[tostring(itemID)] or {}
            local recipes = recipesByItem[itemID] or recipesByItem[tostring(itemID)] or {}
            local name = itemName(itemID, stock, recipes)
            local item = {itemID = itemID, stock = stock, recipes = recipes, name = name, searchName = name:lower(),
                quantity = 0, byActor = {}, carried = {}, crafter = {}}
            for _, row in ipairs(stock) do
                if row.characterKey then item.byActor[row.characterKey] = true end
                if row.characterKey and row.location == "mail" and observed(row.status) and units(row.quantity) then
                    local expiration = row.expiresAt == nil and math.huge or number(row.expiresAt, 1)
                    if expiration then
                        data.observedMail[row.characterKey] = math.max(data.observedMail[row.characterKey] or 0, expiration)
                    end
                end
                if row.available == true then
                    item.quantity = item.quantity + row.quantity
                    if row.location == "bags" and row.characterKey then
                        item.carried[row.characterKey] = (item.carried[row.characterKey] or 0) + row.quantity
                    end
                end
            end
            for _, recipe in ipairs(recipes) do
                if recipe.characterKey then item.crafter[recipe.characterKey] = true end
            end
            data.items[#data.items + 1] = item
            data.byItem[itemID] = item
        end
    end
end

function Network.BuildIndex(inventory, catalog)
    local warbandSupported = inventory.warbandSupported == true
    local data = {characters = {}, byCharacter = {}, items = {}, byItem = {}, itemsByCharacter = {}, observedMail = {},
        provider = inventory.provider, inventoryReady = inventory.ready, coverage = inventory.coverage or {},
        freeSlots = inventory.freeSlots or {}, warbandFreeSlots = warbandSupported and inventory.warbandFreeSlots or nil,
        warbandFreeSlotsPartial = warbandSupported and inventory.warbandFreeSlotsPartial or nil,
        warbandCoverage = warbandSupported and inventory.warbandCoverage or nil,
        warbandSupported = warbandSupported}
    local function addCharacter(character)
        if type(character.key) ~= "string" then return end
        local row = data.byCharacter[character.key]
        if not row then
            row = {key = character.key}
            data.byCharacter[character.key] = row
            data.characters[#data.characters + 1] = row
        end
        for field, value in pairs(character) do
            if row[field] == nil then row[field] = value end
        end
        row.name = row.name or row.key
        if row.currentlyActive == true then data.activeCharacter = row end
    end
    for _, character in ipairs(inventory.characters or {}) do addCharacter(character) end
    local exchangeOwners = inventory.exchangeOwners
    for _, character in ipairs(catalog.characters or {}) do
        if not exchangeOwners or exchangeOwners[character.key] == "ordinary" then
            addCharacter(character)
            local row = data.byCharacter[character.key]
            if row and type(character.professions) == "table" then row.professions = character.professions end
        end
    end
    table.sort(data.characters, function(a, b) return a.key < b.key end)

    local stockByItem, recipesByItem = inventory.byItem or {}, catalog.byItem or {}
    if exchangeOwners then
        recipesByItem = {}
        for itemID, recipes in pairs(catalog.byItem or {}) do
            for _, recipe in ipairs(recipes) do
                if exchangeOwners[recipe.characterKey] == "ordinary" then
                    local rows = recipesByItem[itemID] or {}
                    rows[#rows + 1], recipesByItem[itemID] = recipe, rows
                end
            end
        end
    end
    addIndexedItems(data, stockByItem, recipesByItem, stockByItem)
    addIndexedItems(data, stockByItem, recipesByItem, recipesByItem)
    table.sort(data.items, function(a, b)
        if a.searchName ~= b.searchName then return a.searchName < b.searchName end
        return a.itemID < b.itemID
    end)
    local function addCharacterItem(key, item)
        local items = data.itemsByCharacter[key]
        if not items then
            items = {}
            data.itemsByCharacter[key] = items
        end
        items[#items + 1] = item
    end
    for _, item in ipairs(data.items) do
        for key in pairs(item.byActor) do addCharacterItem(key, item) end
        for key in pairs(item.crafter) do
            if not item.byActor[key] then addCharacterItem(key, item) end
        end
    end
    return data
end

function Network.Invalidate()
    cached = nil
end

function Network.InvalidateItem(itemID)
    if units(itemID) and cached and cached.data.byItem[itemID] then
        Network.Invalidate()
        return true
    end
end

function Network.Snapshot()
    local inventory = FC.NetworkInventory.Snapshot() or {}
    local catalog = FC.NetworkRecipes.Snapshot() or {}
    local invKey = inventory.revision or inventory
    local recipeKey = catalog.revision or catalog
    if cached and cached.inventory == invKey and cached.catalog == recipeKey then return cached.data end
    local data = Network.BuildIndex(inventory, catalog)
    data.observedBrowseRows = inventory.observedBrowseRows
    cached = {inventory = invKey, catalog = recipeKey, data = data}
    return data
end

function Network.Search(data, search, characterKey, recipesOnly)
    search = (search or ""):lower():match("^%s*(.-)%s*$")
    local itemID, results = tonumber(search:match("item:(%d+)") or search), {}
    if itemID and not characterKey then
        local item = data.byItem[itemID]
        if item then return {item} end
    end
    local items = data.items
    if characterKey and data.itemsByCharacter then
        items = data.itemsByCharacter[characterKey]
        if not items then return results end
    end
    for _, item in ipairs(items) do
        if (not characterKey or item.crafter[characterKey] or not recipesOnly and item.byActor[characterKey])
            and (search == "" or item.itemID == itemID or item.searchName:find(search, 1, true)) then
            results[#results + 1] = item
        end
    end
    return results
end

function Network.HasObservedMail(data, actorKey, now)
    local expiresAt = data.observedMail[actorKey]
    if expiresAt == math.huge then return true end
    now = wallTime(now)
    return expiresAt ~= nil and now ~= nil and expiresAt > now
end

function Network.GetFreeSlots(data, actorKey, location)
    if location == "warband" then
        if data.warbandSupported then return data.warbandFreeSlots, data.warbandFreeSlotsPartial == true end
        return
    end
    local slots = data.freeSlots and data.freeSlots[actorKey]
    if not slots then return end
    if location == "all" then
        if slots.bags == nil and slots.bank == nil then return end
        return (slots.bags or 0) + (slots.bank or 0),
            slots.bags == nil or slots.bank == nil or slots.bagsPartial == true or slots.bankPartial == true
    end
    if slots[location] ~= nil then return slots[location], slots[location .. "Partial"] == true end
end

-- Account capacity is physical storage, independent of item transfer rules.
-- Nil means unobserved, while a partial count is a known lower bound.
function Network.GetAccountFreeSlots(data)
    data = data or Network.Snapshot()
    if data.accountFreeSlots then return data.accountFreeSlots end

    local totals = {}
    for _, actor in ipairs(data.characters) do
        if not actor.hidden and not actor.stockUnverified then
            for _, location in ipairs(personalStorage) do
                local free, partial = Network.GetFreeSlots(data, actor.key, location)
                if free ~= nil then totals[location] = (totals[location] or 0) + free end
                if partial or free == nil then totals[location .. "Partial"] = true end
            end
        end
    end
    totals.bagsPartial = totals.bagsPartial == true or totals.bags == nil
    totals.bankPartial = totals.bankPartial == true or totals.bank == nil
    if totals.bags ~= nil or totals.bank ~= nil then totals.total = (totals.bags or 0) + (totals.bank or 0) end
    totals.partial = totals.bagsPartial or totals.bankPartial
    data.accountFreeSlots = totals
    return totals
end

local function sameWorld(first, second)
    local orders = FC.NetworkOrders
    return first and second and orders and orders.SameWorld and orders.SameWorld(first, second) == true
end

local function canMail(source, recipient)
    return sameWorld(source, recipient) and source.hidden ~= true
        and type(recipient.mailRecipient) == "string" and recipient.mailRecipient ~= ""
end

local function itemBinding(itemID, bindings)
    if bindings[itemID] == nil then
        local items = C_Item
        local lookup = items and items.GetItemInfo or GetItemInfo
        local cachedItem = not (items and items.IsItemDataCachedByID) or items.IsItemDataCachedByID(itemID)
        local binding = lookup and cachedItem and select(14, lookup(itemID))
        bindings[itemID] = number(binding, 0) or false
    end
    return bindings[itemID]
end

local function mailable(itemID, bindings, newOutput, bound)
    local binding = itemBinding(itemID, bindings)
    local types = Enum and Enum.ItemBind
    if binding == false or not types then return nil end
    if binding == types.ToWoWAccount or binding == types.ToBnetAccount then return true end
    if bound == true then return false end
    if binding == types.None then return true end
    if binding == types.OnEquip or binding == types.ToBnetAccountUntilEquipped then
        return newOutput == true or bound == false
    end
    return false
end

function Network.CanRequestItem(itemID, bound, definitionOnly)
    return mailable(itemID, {}, definitionOnly, bound)
end

function Network.CanAuctionItem(itemID, itemLink)
    if not units(itemID) then return end
    local binding = itemBinding(itemID, {})
    if binding == false then return end
    local types = Enum and Enum.ItemBind or {}
    if binding ~= (types.None or 0) and binding ~= (types.OnEquip or 2) and binding ~= (types.OnUse or 3) then
        return false
    end
    local accountBound = C_Item and C_Item.IsItemBindToAccountUntilEquip
    return not (accountBound and accountBound(itemLink or itemID) == true)
end

function Network.IsBoundStock(itemID, stock, bindings)
    local binding = itemBinding(itemID, bindings or {})
    local types = Enum and Enum.ItemBind
    if types and binding ~= false then
        if binding == types.ToWoWAccount or binding == types.ToBnetAccount then return false end
        if binding == types.OnAcquire or binding == types.Quest then return true end
    end
    return stock.isBound == true or stock.transferable == false
end

local function mailableStock(itemID, bindings, stock)
    if stock.transferable == false then return false end
    local bound = stock.isBound
    if bound == nil and stock.transferable == true then bound = false end
    local eligible = mailable(itemID, bindings, false, bound)
    return eligible == true or eligible == nil and bound ~= true and stock.transferable == true
end

function Network.GetTransferableTotals(data, actorKey, now)
    local totals, bindings, expiresAt = {}, {}
    local actor = data.byCharacter[actorKey]
    if not actor then return totals end
    now = wallTime(now)
    local eligibleActors = {[actorKey] = true}
    for _, owner in ipairs(data.characters) do
        if not owner.stockUnverified and canMail(owner, actor) then eligibleActors[owner.key] = true end
    end
    for _, item in ipairs(data.items) do
        local quantity = 0
        for _, stock in ipairs(item.stock) do
            local location = stock.location
            if eligibleActors[stock.characterKey] and units(stock.quantity) then
                local coverage = data.coverage[stock.characterKey] or {}
                local carried = (location == "bags" or location == "bank") and stock.available == true
                    and observed(stock.status or coverage[location])
                if (carried or Network.IsObservedMail(stock, now)) and mailableStock(item.itemID, bindings, stock) then
                    quantity = quantity + stock.quantity
                    if location == "mail" and stock.expiresAt then
                        expiresAt = math.min(expiresAt or stock.expiresAt, stock.expiresAt)
                    end
                end
            end
        end
        if quantity > 0 then totals[item.itemID] = quantity end
    end
    return totals, expiresAt
end

function Network.SupplyStockKey(sourceKey, location, itemID)
    if location == "warband" then sourceKey = nil end
    return (sourceKey or "") .. "/" .. location .. "/" .. itemID
end

local function variantStockKey(key, identity)
    return key .. "/variant" .. (identity and "/" .. identity or "")
end

function Network.GetSupplyReservation(reserved, key, identity)
    return reserved[identity and variantStockKey(key, identity) or key] or 0
end

function Network.AddSupplyReservation(reserved, key, quantity, identity)
    reserved[key] = (reserved[key] or 0) + quantity
    if not identity then return end
    local exactKey = variantStockKey(key, identity)
    local totalKey = variantStockKey(key)
    reserved[exactKey] = (reserved[exactKey] or 0) + quantity
    reserved[totalKey] = (reserved[totalKey] or 0) + quantity
end

local function stockpileVariants(stockpile, itemID, row, identityQuery)
    local matching, exactIdentity, siblings = 0, nil, nil
    local probe = {itemID = itemID}
    local function add(identity, quantity)
        if not (identity and units(quantity)) then return end
        probe.identity = identity
        if stockpile.GetPolicyForItem(probe) then
            matching, exactIdentity = math.min(row.quantity, quantity), identity
        else
            siblings = siblings or {}
            siblings[#siblings + 1] = {identity = identity, quantity = quantity}
        end
    end
    if row.variants then
        for identity, quantity in pairs(row.variants) do add(identity, quantity) end
    elseif identityQuery then
        add(identityQuery(itemID, row.link), row.quantity)
    end
    if siblings then table.sort(siblings, function(a, b) return a.identity < b.identity end) end
    return matching, exactIdentity, siblings
end

local function stockpileOwner(data, itemID, policy, context)
    local account = _G.Flux and _G.Flux.AccountInventory
    if not (policy and account and account.GetAssignedStorageDestination) then return end
    local owners = context.stockpileOwners
    local key = owners[itemID]
    if key ~= nil then return key end
    local inventory = FC.NetworkInventory
    local link = policy.link
    local identity = link and inventory and inventory.GetItemIdentity and inventory.GetItemIdentity(itemID, link)
    local owner = account.GetAssignedStorageDestination({
        itemID = itemID, link = link, identity = identity or "item:" .. itemID,
    }, policy)
    local actor
    if owner and not owner.manual then
        local find = inventory and inventory.GetActorByProviderKey
        actor = find and find(owner.key) or data.byCharacter[owner.key]
    end
    key = actor and actor.scopeVerified == true and not actor.stockUnverified and actor.key or false
    owners[itemID] = key
    return key
end

local function stockCandidates(data, itemID, actor, key, context)
    local item = data.byItem[itemID]
    local candidates = {}
    if not item or #item.stock == 0 then return candidates end
    local active, hasMail = data.activeCharacter, false
    local stockpile = context.crafting and FC.Stockpile
    local policy = stockpile and stockpile.GetPolicyForItem and stockpile.GetPolicy and stockpile.GetPolicy(itemID)
    if policy and not policy.enabled then policy = nil end
    local floor = policy and (policy.allowCrafting == false and math.huge or policy.minimumReserve)
    local restricted = floor and floor > 0
    local identityQuery = FC.NetworkInventory and FC.NetworkInventory.GetItemIdentity
    local storageOwner = stockpileOwner(data, itemID, policy, context)
    for _, row in ipairs(item.stock) do
        local owner = row.characterKey and data.byCharacter[row.characterKey]
        local coverage = data.coverage[row.characterKey] or {}
        local status = row.status or coverage[row.location]
        local location = row.location
        local quantity = context.requestedIdentity
            and FC.NetworkInventory.GetStockIdentityQuantity(itemID, row, context.requestedIdentity) or row.quantity
        local available = units(quantity)
        local cachedMail = location == "mail" and status == "cached"
            and (row.characterKey ~= key or context.localPickups)
        if (row.available == true or cachedMail) and available and observed(status)
            and (not row.expiresAt or (context.now and row.expiresAt > context.now)) then
            local priority, transfer
            if row.characterKey == key then
                if location == "bags" and coverage.bags ~= "unknown" then priority = status == "live" and 1 or 2
                elseif location == "bank" then priority = 3
                elseif location == "mail" and (status == "live" or context.localPickups) then priority = 4 end
            elseif location == "warband" and data.warbandSupported and actor and actor.scopeVerified == true and active
                and (active.key == key or sameWorld(active, actor)) then
                priority = 5
            elseif (location == "bags" or location == "bank" or location == "mail") and canMail(owner, actor)
                and (not context.preferredSourceKey or not owner.stockUnverified
                    and type(owner.mailRecipient) == "string" and owner.mailRecipient ~= "")
                and mailableStock(itemID, context.bindings, row) then
                priority, transfer = location == "bags" and 6 or location == "bank" and 7 or 8, true
            end
            local queue = FC.Queue
            if priority and active and row.characterKey == active.key and location == "bags" and queue then
                if queue.Reserved then
                    local holds = context.carriedHolds
                    if not holds.values then holds.values = queue.Reserved() end
                    available = math.max(0, available - (holds.values[tostring(itemID)] or 0))
                elseif queue.AvailableCount then
                    available = queue.AvailableCount(itemID, available)
                end
            end
            if priority and units(available) then
                local source = {characterKey = row.characterKey, location = location, status = status,
                    quantity = available, priority = priority, transfer = transfer,
                    storagePriority = transfer and row.characterKey == storageOwner and 2 or nil}
                if policy then
                    local matching, identity, siblings = stockpileVariants(stockpile, itemID, row, identityQuery)
                    source.stockpile = math.max(0, matching - (row.quantity - available))
                    source.stockpileIdentity, source.stockpileSiblings = identity, siblings
                end
                candidates[#candidates + 1] = source
                hasMail = hasMail or location == "mail"
            end
        end
    end
    local function prefersStockpile(a, b)
        local left, right = a.storagePriority or 0, b.storagePriority or 0
        if a.transfer and b.transfer and left ~= right then return left > right end
    end
    local function byLocation(a, b)
        local preference = prefersStockpile(a, b)
        if preference ~= nil then return preference end
        if a.priority ~= b.priority then return a.priority < b.priority end
        if a.characterKey ~= b.characterKey then return (a.characterKey or "") < (b.characterKey or "") end
        if (a.stockpile or 0) ~= (b.stockpile or 0) then return (a.stockpile or 0) > (b.stockpile or 0) end
        return a.requestedIdentity ~= nil and b.requestedIdentity == nil
    end
    table.sort(candidates, byLocation)
    local reserved = context.reserved
    if reserved and (next(reserved) or getmetatable(reserved) ~= nil) then
        local withheld, kept = nil, 0
        local function take(key, quantity, held)
            withheld = withheld or {}
            local prior = withheld[key] or 0
            local amount = math.min(quantity, math.max(0, held - prior))
            withheld[key] = prior + amount
            return amount
        end
        local function withhold(source, key)
            local held = reserved[key] or 0
            if held == 0 then return end
            local totalExact = policy and reserved[variantStockKey(key)] or 0
            if totalExact > 0 then
                local matched, totalKey = 0, variantStockKey(key)
                local function exact(identity, quantity)
                    if quantity <= 0 or not identity then return quantity end
                    local exactKey = variantStockKey(key, identity)
                    local amount = take(exactKey, math.min(quantity, source.quantity), reserved[exactKey] or 0)
                    matched = matched + amount
                    source.quantity = source.quantity - amount
                    return quantity - amount
                end
                source.stockpile = exact(source.stockpileIdentity, source.stockpile)
                for _, variant in ipairs(source.stockpileSiblings or {}) do
                    variant.quantity = exact(variant.identity, variant.quantity)
                end
                withheld = withheld or {}
                withheld[totalKey] = (withheld[totalKey] or 0) + matched
                -- Unknown observations can contain any held variant absent
                -- from the part of this stock row we can identify.
                if not restricted then
                    local known = source.stockpile
                    for _, sibling in ipairs(source.stockpileSiblings or {}) do known = known + sibling.quantity end
                    local unknown = math.max(0, source.quantity - known)
                    source.quantity = source.quantity - take(totalKey, unknown, totalExact)
                end
            end
            local amount = take(key, source.quantity, held - totalExact)
            source.quantity = source.quantity - amount
            -- Deduct unqualified holds conservatively from matching stock.
            if source.stockpile then source.stockpile = math.max(0, source.stockpile - amount) end
        end
        for _, source in ipairs(candidates) do
            withhold(source, Network.SupplyStockKey(source.characterKey, source.location, itemID))
            if source.location == "bags" or source.location == "bank" then
                withhold(source, Network.SupplyStockKey(source.characterKey, "bags-bank", itemID))
            end
            if source.quantity > 0 then
                kept = kept + 1
                candidates[kept] = source
            end
        end
        for index = #candidates, kept + 1, -1 do candidates[index] = nil end
    end
    if policy then
        local eligible = {}
        local function add(source, amount, identity, preferred)
            if amount <= 0 then return end
            eligible[#eligible + 1] = {characterKey = source.characterKey, location = source.location,
                status = source.status, quantity = amount, priority = source.priority, transfer = source.transfer,
                requestedIdentity = identity, storagePriority = source.storagePriority or preferred and 1 or nil}
        end
        for _, source in ipairs(candidates) do
            -- Keep one policy reserve across the available locations.
            local matching = math.min(source.quantity, source.stockpile or 0)
            local withheld = math.min(floor or 0, matching)
            floor = (floor or 0) - withheld
            add(source, matching - withheld, source.stockpileIdentity, true)
            local remaining = source.quantity - matching
            for _, variant in ipairs(source.stockpileSiblings or {}) do
                local amount = math.min(remaining, variant.quantity)
                add(source, amount, variant.identity)
                remaining = remaining - amount
            end
            -- An unqualified order could withdraw a policy-protected variant
            -- instead of a sibling. Offer the remainder only without a reserve.
            if not restricted then add(source, remaining) end
        end
        candidates = eligible
        if not context.preferredSourceKey then table.sort(candidates, byLocation) end
    end
    if context.preferredSourceKey then
        local totals, live = {}, {}
        for _, source in ipairs(candidates) do
            if source.transfer then
                local key = source.characterKey
                totals[key] = (totals[key] or 0) + source.quantity
                if source.status == "live" then live[key] = true end
            end
        end
        table.sort(candidates, function(a, b)
            local left, right = a.characterKey, b.characterKey
            local preference = prefersStockpile(a, b)
            if preference ~= nil then return preference end
            if a.transfer and b.transfer and left ~= right then
                if left == context.preferredSourceKey then return true end
                if right == context.preferredSourceKey then return false end
                if totals[left] ~= totals[right] then return totals[left] < totals[right] end
                if live[left] ~= live[right] then return live[left] == true end
                return left < right
            end
            return byLocation(a, b)
        end)
    end
    if not hasMail then return candidates end
    -- Keep each character's place in the source order, then use that
    -- character's mailbox before their bags or bank.
    local byCharacter = {}
    local function mailboxGroup(source)
        if source.transfer and source.storagePriority and source.requestedIdentity then
            return source.characterKey .. "/" .. source.requestedIdentity
        end
        return source.characterKey
    end
    for _, source in ipairs(candidates) do
        if source.location == "mail" then
            local key = mailboxGroup(source)
            byCharacter[key] = byCharacter[key] or {indices = {}, mail = {}, other = {}}
        end
    end
    for index, source in ipairs(candidates) do
        local group = source.location ~= "warband" and byCharacter[mailboxGroup(source)]
        if group then
            group.indices[#group.indices + 1] = index
            local list = source.location == "mail" and group.mail or group.other
            list[#list + 1] = source
        end
    end
    for _, group in pairs(byCharacter) do
        for offset, index in ipairs(group.indices) do
            candidates[index] = group.mail[offset] or group.other[offset - #group.mail]
        end
    end
    return candidates
end

function Network.GetStockRequestLimit(data, itemID, recipientKey, sourceKey, location, now, identity)
    local maximum = 0
    local function quantity(stock)
        if identity then return FC.NetworkInventory.GetStockIdentityQuantity(itemID, stock, identity) end
        return stock.quantity
    end
    if location == "warband" then
        if not data.warbandSupported or not data.activeCharacter or recipientKey ~= data.activeCharacter.key
            or sourceKey ~= recipientKey then return 0 end
        local item, bindings = data.byItem[itemID], {}
        for _, stock in ipairs(item and item.stock or {}) do
            if stock.location == "warband" and stock.available and observed(stock.status)
                and mailable(itemID, bindings, false, stock.isBound) == true then
                maximum = maximum + quantity(stock)
            end
        end
        return maximum
    end
    if sourceKey == recipientKey then
        if (location ~= "bank" and location ~= "mail") or not data.activeCharacter
            or data.activeCharacter.key ~= recipientKey then return 0 end
        local item = data.byItem[itemID]
        now = wallTime(now)
        for _, stock in ipairs(item and item.stock or {}) do
            if stock.characterKey == sourceKey and stock.location == location and units(stock.quantity)
                and (location == "bank" and stock.available == true and observed(stock.status)
                    or Network.IsObservedMail(stock, now)) then
                maximum = maximum + quantity(stock)
            end
        end
        return maximum
    end
    local combined = location == "bags-bank" and {bags = 0, bank = 0}
    for _, source in ipairs(Network.TransferSources(data, itemID, recipientKey, now, nil, identity)) do
        local slot = source.location
        if source.characterKey == sourceKey and (slot == location or combined and combined[slot]) then
            maximum = maximum + source.quantity
            if combined then combined[slot] = combined[slot] + source.quantity end
        end
    end
    return maximum, combined or nil
end

function Network.TransferSources(data, itemID, recipientKey, now, reserved, identity)
    local recipient = data.byCharacter[recipientKey]
    local transfers = {}
    if not recipient or not units(itemID) then return transfers end
    local context = {now = now, bindings = {}, reserved = reserved, carriedHolds = {}, requestedIdentity = identity}
    for _, source in ipairs(stockCandidates(data, itemID, recipient, recipientKey, context)) do
        if source.transfer then
            source.actor = data.byCharacter[source.characterKey]
            transfers[#transfers + 1] = source
        end
    end
    return transfers
end

local function purchaseUsesCash()
    local db = FC.state and FC.state.db
    return db and type(db.preferences) == "table" and db.preferences.objective == "cash"
end

local function bestPurchase(itemID, quantity, context)
    local key = itemID .. ":" .. quantity
    if context.prices[key] ~= nil then return context.prices[key] end
    local best
    local function consider(copper, source, confidence, bought, materialValue)
        materialValue = materialValue or copper
        local cost = context.priceCash and copper or materialValue
        local bestCost = best and (context.priceCash and best.copper or best.materialValue)
        if number(copper, 1) and (not bestCost or cost < bestCost or cost == bestCost and copper < best.copper) then
            best = {copper = copper, materialValue = materialValue, source = source,
                confidence = confidence, quantity = bought}
        end
    end
    local logistics = FC.Logistics
    local auction, observed
    if logistics and logistics.GetObservedAuctionPrice then
        auction, observed = logistics.GetObservedAuctionPrice(itemID, quantity)
    end
    if auction and auction.complete == true and units(auction.quantity) and auction.quantity >= quantity then
        consider(auction.totalCopper, "auction", "observed", auction.quantity)
    end
    local pricing = FC.Pricing
    local vendor = pricing and pricing.GetVendorPrice and pricing.GetVendorPrice(itemID, nil, quantity)
    if vendor and vendor.unit == "item" and units(vendor.bundleSize) and number(vendor.bundlePrice, 1) then
        local ordered = pricing.VendorOrderQuantity(vendor, quantity)
        consider(pricing.VendorCost(vendor, ordered), "vendor", "estimate", ordered,
            quantity * vendor.bundlePrice / vendor.bundleSize)
    end
    if not observed and (not auction or auction.complete ~= true) then
        local db = FC.state and FC.state.db
        local settings = db and type(db.preferences) == "table" and db.preferences or {}
        local market, adapter = FC.MarketAdapter, FC.AuctionatorAdapter
        local quote
        if market and market.GetQuote then
            quote = market.GetQuote(itemID, nil, settings.provider, settings.allowFallback)
        elseif adapter and adapter.GetQuote and (settings.provider ~= "tsm" or settings.allowFallback) then
            quote = adapter.GetQuote(itemID)
        end
        if quote and quote.unit == "item" and quote.stale ~= true and quote.ageUnknown ~= true
            and number(quote.age, 0) and number(quote.unitPrice, 1) then
            consider(math.ceil(quantity * quote.unitPrice), "auction", "estimate", quantity)
        end
    end
    context.prices[key] = best or false
    return best
end

local function reagentPurchase(itemID, quantity, context)
    if FC.Essences and FC.Essences.IsRelatedItem(itemID) then
        return FC.Essences.BestPurchase(itemID, quantity, function(id, count)
            return bestPurchase(id, count, context)
        end, context.priceCash)
    end
    return bestPurchase(itemID, quantity, context)
end

function Network.PurchaseEstimate(itemID, quantity, reagent)
    if units(itemID) and units(quantity) then
        local context = {prices = {}, priceCash = purchaseUsesCash()}
        return (reagent and reagentPurchase or bestPurchase)(itemID, quantity, context)
    end
end

local function materialRequirements(recipe)
    if type(recipe.reagents) ~= "table" then return end
    local byItem, lines = {}, {}
    for _, reagent in ipairs(recipe.reagents) do
        if type(reagent) ~= "table" or not units(reagent.itemID) or not units(reagent.quantity) then return end
        local line = byItem[reagent.itemID]
        if not line then
            line = {itemID = reagent.itemID, perCraft = 0}
            byItem[reagent.itemID] = line
            lines[#lines + 1] = line
        end
        line.perCraft = line.perCraft + reagent.quantity
    end
    table.sort(lines, function(a, b) return a.itemID < b.itemID end)
    return lines
end

local function reserveStock(context, itemID, source)
    local key = Network.SupplyStockKey(source.characterKey, source.location, itemID)
    Network.AddSupplyReservation(context.reserved, key, source.quantity, source.requestedIdentity)
end

local function conversionStock(data, actor, line, route, context)
    local candidates = stockCandidates(data, route.input, actor, actor.key, context)
    local available = 0
    for _, source in ipairs(candidates) do available = available + source.quantity end
    local executions = math.min(math.floor(available / route.count), math.ceil(line.missing / route.yield))
    if executions == 0 then return 0 end
    local needed, transfers = executions * route.count, 0
    local output = math.min(line.missing, executions * route.yield)
    local conversion = {action = route.action, input = route.input, inputCount = needed, output = output, sources = {}}
    for _, source in ipairs(candidates) do
        if needed == 0 then break end
        source.quantity = math.min(needed, source.quantity)
        needed = needed - source.quantity
        reserveStock(context, route.input, source)
        conversion.sources[#conversion.sources + 1] = source
        if source.transfer then transfers = transfers + source.quantity end
    end
    line.stockConversion = conversion
    line.covered, line.missing = line.covered + output, line.missing - output
    return transfers
end

local function evaluateCraft(data, route, context)
    local recipe, actor, active = route.recipe, route.actor, data.activeCharacter
    local key, yield = recipe.characterKey, units(recipe.yield)
    local reagents = materialRequirements(recipe)
    if not (key and yield and reagents) then return false end
    local crafts = math.ceil(route.requested / yield)
    route.crafts, route.reagents = crafts, reagents
    route.outputMin = crafts * yield
    local profile = recipe.outputProfile
    local graph = FC.Graph
    local possible, unbounded, maximumBeforeBonus
    if graph then
        local _, maximum, unknownCap, before = graph.YieldForecast(recipe)
        possible, unbounded, maximumBeforeBonus = maximum, unknownCap, before
    elseif type(profile) == "table" then
        possible = units(profile.possibleOutputMax)
        unbounded = profile.bonusPossible == true and profile.bonusKnown == true and not possible or nil
    else
        possible = units(recipe.yieldMax) or yield
    end
    route.outputMax = possible and crafts * math.max(yield, possible) or nil
    route.yieldMaxBeforeBonus = maximumBeforeBonus
    route.skillScaled = profile and profile.skillOutput ~= nil or recipe.skillScaled
    route.unboundedBonus = unbounded
    local coverage = data.coverage[key] or {}
    local bagsKnown = #reagents == 0 or observed(coverage.bags)
    local mayPrice = active and actor and (active.key == key or sameWorld(active, actor))
    local carriedCrafts, liveCrafts, coveredCrafts = crafts, crafts, crafts
    local missing, missingKinds, transferred = 0, 0, 0
    local purchaseCopper, priceConfidence = 0, "observed"
    local essences, conversions, stockContext = FC.Essences, {}, context
    if essences and actor and not context.omitPrices then
        for _, line in ipairs(reagents) do conversions[line.itemID] = essences.FromOutput(line.itemID) end
        if next(conversions) then
            stockContext = {now = context.now, bindings = context.bindings, reserved = {}, carriedHolds = context.carriedHolds,
                preferredSourceKey = context.preferredSourceKey, localPickups = context.localPickups,
                stockpileOwners = context.stockpileOwners, crafting = true}
            for id, quantity in pairs(context.reserved or {}) do stockContext.reserved[id] = quantity end
        end
    end
    for _, line in ipairs(reagents) do
        if context.checkpoint then context.checkpoint() end
        local need = line.perCraft * crafts
        local remaining, ownBags, liveBags = need, 0, 0
        line.quantity, line.sources = need, {}
        for _, source in ipairs(stockCandidates(data, line.itemID, actor, key, stockContext)) do
            if remaining == 0 then break end
            source.quantity = math.min(remaining, source.quantity)
            if stockContext ~= context and essences.IsRelatedItem(line.itemID) then
                reserveStock(stockContext, line.itemID, source)
            end
            line.sources[#line.sources + 1] = source
            remaining = remaining - source.quantity
            if source.characterKey == key and source.location == "bags" then
                ownBags = ownBags + source.quantity
                if source.status == "live" then liveBags = liveBags + source.quantity end
            end
            if source.transfer then transferred = transferred + source.quantity end
        end
        line.fromBags, line.covered, line.missing = ownBags, need - remaining, remaining
        carriedCrafts = math.min(carriedCrafts, math.floor(ownBags / line.perCraft))
        liveCrafts = math.min(liveCrafts, math.floor(liveBags / line.perCraft))
    end
    for _, line in ipairs(reagents) do
        if context.checkpoint then context.checkpoint() end
        local conversion = conversions[line.itemID]
        if conversion and line.missing > 0 then
            transferred = transferred + conversionStock(data, actor, line, conversion, stockContext)
        end
        local remaining = line.missing
        if remaining > 0 then
            missing, missingKinds = missing + remaining, missingKinds + 1
            local price = mayPrice and bagsKnown and not context.omitPrices and reagentPurchase(line.itemID, remaining, context)
            line.purchase = price or nil
            if price then
                purchaseCopper = purchaseCopper + price.copper
                if priceConfidence == "observed" then priceConfidence = price.confidence end
            else priceConfidence = "unknown" end
        end
        coveredCrafts = math.min(coveredCrafts, math.floor(line.covered / line.perCraft))
    end
    route.craftsFromBags, route.craftsFromKnownStock = carriedCrafts, coveredCrafts
    route.craftsFromLiveBags = liveCrafts
    route.missing, route.missingKinds = missing, missingKinds
    route.bagCoverage, route.transferUnits = coverage.bags, transferred
    route.shortfallUnverified = missing > 0 and not bagsKnown
    route.priceConfidence = priceConfidence
    if priceConfidence ~= "unknown" then route.purchaseCopper = purchaseCopper end
    return bagsKnown
end

local statusRank = {ready = 1, cachedReady = 2, retrieve = 3, materials = 4, unknownStock = 5, cooldown = 6, unverified = 7}
local priceRank = {observed = 1, estimate = 2, unknown = 3}

function Network.Crafters(data, item, quantity, preferred, now, requesterKey, reserved, priceWithReservations, options)
    local crafters = {}
    if not units(quantity) then return crafters end
    local checkpoint = options and options.checkpoint
    local context = {now = now, bindings = {}, prices = {}, reserved = reserved, priceCash = purchaseUsesCash(),
        omitPrices = reserved ~= nil and not priceWithReservations, checkpoint = checkpoint,
        carriedHolds = options and options.carriedHolds or {},
        preferredSourceKey = options and options.preferredSourceKey, localPickups = options and options.localPickups,
        stockpileOwners = options and options.stockpileOwners or {}, crafting = true}
    local requester = requesterKey and data.byCharacter[requesterKey] or data.activeCharacter
    for _, recipe in ipairs(item.recipes) do
        if checkpoint then checkpoint() end
        local cooling = recipe.cooldownUntil and now and recipe.cooldownUntil > now
        local incomplete = recipe.completeness ~= "complete" or recipe.stale == true
        local actor = data.byCharacter[recipe.characterKey]
        local route = {recipe = recipe, actor = actor, requested = quantity, cooldownUntil = cooling and recipe.cooldownUntil or nil,
            priceConfidence = "unknown", preferred = preferred ~= nil and preferred == recipe.characterKey}
        local stockKnown = not incomplete and evaluateCraft(data, route, context)
        local bagged = route.crafts and route.craftsFromBags == route.crafts
        local ready = actor and actor.currentlyActive == true and route.crafts ~= nil
            and route.craftsFromLiveBags == route.crafts
        route.status = (incomplete or not route.crafts) and "unverified" or cooling and "cooldown"
            or ready and "ready" or bagged and "cachedReady" or route.missing == 0 and "retrieve"
            or stockKnown and "materials" or "unknownStock"
        if requester and recipe.characterKey ~= requester.key then
            route.delivery = {kind = "mail", from = recipe.characterKey, to = requester.key,
                eligible = not not (canMail(actor, requester) and mailable(item.itemID, context.bindings, true))}
        end
        crafters[#crafters + 1] = route
    end
    return Network.SortCrafters(crafters)
end

function Network.SortCrafters(crafters)
    table.sort(crafters, function(a, b)
        local aDeliverable, bDeliverable = not a.delivery or a.delivery.eligible, not b.delivery or b.delivery.eligible
        if aDeliverable ~= bDeliverable then return aDeliverable end
        if a.status ~= b.status then return statusRank[a.status] < statusRank[b.status] end
        if a.preferred ~= b.preferred then return a.preferred end
        if a.status == "cooldown" and a.cooldownUntil ~= b.cooldownUntil then return a.cooldownUntil < b.cooldownUntil end
        if a.priceConfidence ~= b.priceConfidence then return priceRank[a.priceConfidence] < priceRank[b.priceConfidence] end
        if a.purchaseCopper ~= b.purchaseCopper then return a.purchaseCopper < b.purchaseCopper end
        local aKinds, bKinds = a.missingKinds or math.huge, b.missingKinds or math.huge
        if aKinds ~= bKinds then return aKinds < bKinds end
        local aTransfers, bTransfers = a.transferUnits or 0, b.transferUnits or 0
        if aTransfers ~= bTransfers then return aTransfers < bTransfers end
        if a.crafts and b.crafts then
            if a.crafts ~= b.crafts then return a.crafts < b.crafts end
            if a.recipe.yield ~= b.recipe.yield then return a.recipe.yield > b.recipe.yield end
        end
        local left, right = a.recipe.characterKey or "", b.recipe.characterKey or ""
        if left ~= right then return left < right end
        return tostring(a.recipe.recipeId) < tostring(b.recipe.recipeId)
    end)
    return crafters
end

-- The returned routes assign delivery work. Reported stock never becomes carried stock here.
local function resolveSupply(data, actorKey, requirements, now, reserved, previewRoot, options, stockAlternatives)
    local result = {requirements = {}, routes = {}}
    local actor = data.byCharacter[actorKey]
    if not actor or actor.scopeVerified ~= true then return result end
    local function stockCopy(stock)
        local result = {}
        for key, amount in pairs(stock or {}) do result[key] = amount end
        return result
    end
    local allocated = stockCopy(reserved)
    local checkpoint = options and options.checkpoint
    local requestRoot = options and options.requestRoot
    local rootScope = (previewRoot or requestRoot) and {} or nil
    local assignedOutput = {}
    local maximumOrder = FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000
    local localPickups = requestRoot ~= nil or options and options.localPickups
    local preferredSourceKey = localPickups and data.activeCharacter and data.activeCharacter.key
    local context = {now = now, bindings = {}, carriedHolds = options and options.carriedHolds or {},
        preferredSourceKey = preferredSourceKey, localPickups = localPickups, stockpileOwners = {}, crafting = true}
    local craftOptions = {checkpoint = checkpoint, carriedHolds = context.carriedHolds,
        preferredSourceKey = preferredSourceKey, localPickups = localPickups, stockpileOwners = context.stockpileOwners}
    local visits, alternativeVisits = 0, 0
    local depthLimit, visitLimit = 32, 3200
    if previewRoot or requestRoot then depthLimit, visitLimit = 10, 96 end

    local function addMarketDemand(amounts, itemID, quantity, buyerKey)
        local active, buyer = data.activeCharacter, data.byCharacter[buyerKey]
        if not (active and buyer and (active.key == buyer.key or sameWorld(active, buyer))) then return false end
        amounts[itemID] = (amounts[itemID] or 0) + quantity
        return true
    end

    local function collectMarketDemand(amounts, route)
        local verified = true
        for _, line in ipairs(route.purchaseRemainder or {}) do
            if not addMarketDemand(amounts, line.itemID, line.quantity, line.requesterKey) then verified = false end
        end
        for _, dependency in ipairs(route.dependencies or {}) do
            if not collectMarketDemand(amounts, dependency) then verified = false end
        end
        return verified
    end

    local priceContext, pricedRoutes = nil, {}
    local function quoteReagent(itemID, quantity)
        if checkpoint then checkpoint() end
        priceContext = priceContext or {prices = {}, priceCash = purchaseUsesCash()}
        return reagentPurchase(itemID, quantity, priceContext)
    end

    local function hasUnpricedPurchase(route, earlier)
        local amounts = {}
        if not collectMarketDemand(amounts, route) then return true end
        for itemID, quantity in pairs(amounts) do
            if stockAlternatives and stockAlternatives[itemID]
                or not quoteReagent(itemID, quantity + (earlier and earlier[itemID] or 0)) then return true end
        end
        if not stockAlternatives and next(amounts) then
            pricedRoutes[route] = amounts
        end
        return false
    end

    local essences = FC.Essences
    local function directMaterial(itemID, stack)
        local item = data.byItem[itemID]
        return not stack[itemID] and (not item or #item.recipes == 0)
            and not (essences and essences.FromOutput(itemID))
    end

    local function stockRoute(source, recipient, itemID)
        local location = source.location
        if source.transfer or localPickups and (location == "bank" or location == "mail" or location == "warband") then
            return {kind = "item", itemID = itemID, sourceLocation = location, requesterKey = recipient.key,
                sourceKey = source.transfer and source.characterKey or recipient.key,
                requestedIdentity = source.requestedIdentity}
        end
        if previewRoot or requestRoot then
            return {kind = "owned", itemID = itemID, sourceLocation = location, requesterKey = recipient.key,
                sourceKey = source.characterKey}
        end
    end

    local function rememberOutput(scope, route)
        if not scope or route.skillScaled or math.min(route.outputMin, maximumOrder) <= route.quantity then return end
        local producers = scope[route.itemID]
        if not producers then producers = {}; scope[route.itemID] = producers end
        producers[#producers + 1] = route
        assignedOutput[route] = 0
    end

    local function reuseOutput(scope, itemID, quantity, recipient, routes)
        for _, producer in ipairs(scope and scope[itemID] or {}) do
            if quantity == 0 then break end
            local assigned = assignedOutput[producer]
            if assigned and producer.requesterKey == recipient.key then
                local remaining = math.min(producer.outputMin, maximumOrder) - producer.quantity - assigned
                local taken = math.min(quantity, remaining)
                if taken > 0 then
                    assignedOutput[producer] = assigned + taken
                    routes[#routes + 1] = {kind = "craft-output", itemID = itemID, quantity = taken,
                        requesterKey = recipient.key, sourceKey = producer.sourceKey}
                    quantity = quantity - taken
                end
            end
        end
        return quantity
    end

    local function convert(itemID, quantity, recipient, stack, routes, excluding)
        local essences = FC.Essences
        local conversion = essences and essences.FromOutput(itemID)
        if not conversion or stack[conversion.input] or conversion.input == excluding then return quantity end
        local line = {itemID = itemID, missing = quantity, covered = 0}
        context.reserved = allocated
        conversionStock(data, recipient, line, conversion, context)
        for _, source in ipairs(line.stockConversion and line.stockConversion.sources or {}) do
            local route = stockRoute(source, recipient, conversion.input)
            if route then
                route.quantity = source.quantity
                routes[#routes + 1] = route
            end
        end
        return line.missing
    end

    local function resolve(itemID, quantity, recipient, stack, depth, stockOnly, preferStock, scope, earlier)
        if checkpoint then checkpoint() end
        local routes, routesBySource = {}, {}
        local remaining = quantity
        context.reserved = allocated
        for _, source in ipairs(stockCandidates(data, itemID, recipient, recipient.key, context)) do
            if remaining == 0 then break end
            -- The root's local resources are already represented by the accepted plan.
            if source.transfer or depth > 0 or requestRoot or localPickups and source.location ~= "bags" then
                local stockKey = Network.SupplyStockKey(source.characterKey, source.location, itemID)
                local amount = math.min(source.quantity, remaining)
                Network.AddSupplyReservation(allocated, stockKey, amount, source.requestedIdentity)
                remaining = remaining - amount
                -- Preview trees also show locally stocked subcraft inputs.
                -- The order routes remain limited to work that must be done.
                local routeKey = source.requestedIdentity and stockKey .. "/" .. source.requestedIdentity or stockKey
                local route = routesBySource[routeKey]
                if route then
                    route.quantity = route.quantity + amount
                else
                    route = stockRoute(source, recipient, itemID)
                    if route then
                        route.quantity = amount
                        routesBySource[routeKey] = route
                        routes[#routes + 1] = route
                    end
                end
            end
        end
        if remaining == 0 then return routes, 0 end
        if stockOnly then return routes, remaining end
        remaining = reuseOutput(scope, itemID, remaining, recipient, routes)
        if remaining == 0 then return routes, 0 end
        if stack[itemID] then return routes, remaining, true end
        if requestRoot and depth == 0 then
            remaining = convert(itemID, remaining, recipient, stack, routes)
            if remaining == 0 then return routes, 0 end
        end
        local used = preferStock and alternativeVisits or visits
        if depth >= depthLimit or used >= visitLimit then
            result.bounded = true
            return routes, remaining
        end

        local item = data.byItem[itemID]
        if not item or #item.recipes == 0 then return routes, remaining end
        if preferStock then alternativeVisits = alternativeVisits + 1
        else visits = visits + 1 end
        local cyclic, fallback, fallbackStock, fallbackBounded, fallbackOutput, fallbackScope
        local candidates = Network.Crafters(data, item, remaining, nil, now, recipient.key, allocated, nil, craftOptions)
        local crafting = FC.NetworkCrafting
        if crafting then crafting.Rank(candidates, actor) end
        for index, candidate in ipairs(candidates) do
            if fallback and alternativeVisits >= visitLimit then break end
            local recipe = candidate.recipe
            local canCraft = candidate.actor and (candidate.delivery and candidate.delivery.eligible
                or (previewRoot or requestRoot) and candidate.actor.key == recipient.key)
            if canCraft and requestRoot then
                local coverage = data.coverage[candidate.actor.key]
                canCraft = not recipe.nativePreview and candidate.reagents
                    and (#candidate.reagents == 0 or coverage and observed(coverage.bags))
            end
            if canCraft and candidate.reagents and candidate.status ~= "cooldown"
                and (not recipe.cooldownUntil or now and recipe.cooldownUntil <= now) then
                local before, boundedBefore = stockCopy(allocated), result.bounded
                local outputBefore = scope and stockCopy(assignedOutput)
                local stockFirst = preferStock or fallback ~= nil
                -- Local intermediates flatten into one queue. A remote craft has its own delivered inputs.
                local childScope = scope and (candidate.actor.key == recipient.key and scope or {})
                local producerScope = not recipe.nativePreview and scope or nil
                local route = {kind = "craft", itemID = itemID, quantity = remaining, recipeId = recipe.recipeId,
                    sourceKey = candidate.actor.key, requesterKey = recipient.key, sourceLocation = "bags",
                    crafts = candidate.crafts, outputMin = candidate.outputMin, outputMax = candidate.outputMax,
                    skillScaled = candidate.skillScaled, unboundedBonus = candidate.unboundedBonus,
                    yieldMaxBeforeBonus = candidate.yieldMaxBeforeBonus,
                    dependencies = {}, purchaseRemainder = {}}
                local candidateCycle, needsPurchase
                local shortages = {}
                local siblingPurchases = earlier
                stack[itemID] = true
                -- Reserve direct raw inputs before pricing subcrafts that consume the same materials.
                local directInputs
                if #candidate.reagents > 1 then
                    for _, ingredient in ipairs(candidate.reagents) do
                        if directMaterial(ingredient.itemID, stack) then
                            local stock, outstanding = resolve(ingredient.itemID, ingredient.quantity,
                                candidate.actor, stack, depth + 1, true)
                            directInputs = directInputs or {}
                            directInputs[ingredient.itemID] = {stock = stock, outstanding = outstanding}
                            if outstanding > 0 then
                                if siblingPurchases == earlier then siblingPurchases = stockCopy(earlier) end
                                addMarketDemand(siblingPurchases, ingredient.itemID, outstanding, candidate.actor.key)
                            end
                        end
                    end
                end
                for ingredientIndex, ingredient in ipairs(candidate.reagents) do
                    local known = directInputs and directInputs[ingredient.itemID]
                    local inputs, outstanding, cycle, inputPurchase
                    if known then
                        inputs, outstanding = known.stock, known.outstanding
                    else
                        inputs, outstanding, cycle, inputPurchase = resolve(ingredient.itemID, ingredient.quantity,
                            candidate.actor, stack, depth + 1, nil, stockFirst, childScope, siblingPurchases)
                    end
                    if cycle then candidateCycle = true; break end
                    needsPurchase = needsPurchase or inputPurchase
                    for _, input in ipairs(inputs) do route.dependencies[#route.dependencies + 1] = input end
                    if outstanding > 0 then
                        shortages[#shortages + 1] = {itemID = ingredient.itemID, missing = outstanding, covered = 0}
                    end
                    local directShortage = not known and outstanding > 0 and not (essences and essences.FromOutput(ingredient.itemID))
                    if ingredientIndex < #candidate.reagents and (inputPurchase or directShortage) then
                        if siblingPurchases == earlier then siblingPurchases = stockCopy(earlier) end
                        if inputPurchase then
                            for _, input in ipairs(inputs) do collectMarketDemand(siblingPurchases, input) end
                        end
                        if directShortage then
                            addMarketDemand(siblingPurchases, ingredient.itemID, outstanding, candidate.actor.key)
                        end
                    end
                end
                stack[itemID] = nil
                if not candidateCycle then
                    for _, line in ipairs(shortages) do
                        local outstanding = convert(line.itemID, line.missing, candidate.actor, stack, route.dependencies, itemID)
                        if outstanding > 0 then
                            needsPurchase = true
                            route.purchaseRemainder[#route.purchaseRemainder + 1] = {itemID = line.itemID,
                                quantity = outstanding, requesterKey = candidate.actor.key}
                        end
                    end
                    if not needsPurchase or not fallback and (index == #candidates
                        or not stockFirst and not hasUnpricedPurchase(route, earlier)) then
                        routes[#routes + 1] = route
                        rememberOutput(producerScope, route)
                        return routes, 0, nil, needsPurchase
                    end
                    -- Keep the preferred route in case no alternative covers the chain from stock.
                    if not fallback then
                        fallback, fallbackStock, fallbackBounded = route, allocated, result.bounded
                        fallbackOutput, fallbackScope = assignedOutput, producerScope
                    end
                else
                    cyclic = true
                end
                allocated, result.bounded = before, boundedBefore
                if outputBefore then assignedOutput = outputBefore end
            end
        end
        if fallback then
            allocated, result.bounded = fallbackStock, fallbackBounded
            assignedOutput = fallbackOutput
            routes[#routes + 1] = fallback
            rememberOutput(fallbackScope, fallback)
            return routes, 0, nil, true
        end
        return routes, remaining, cyclic
    end

    local direct, earlier
    if rootScope or localPickups then
        -- Allocate direct stock before conversions or intermediates can use the
        -- same item as another ingredient of the final recipe.
        direct, earlier = {}, {}
        local rootStack, rootItemID = {}, previewRoot or requestRoot
        if rootItemID then rootStack[rootItemID] = true end
        for _, requirement in ipairs(requirements or {}) do
            if requirement.id ~= nil and units(requirement.itemID) and units(requirement.quantity) then
                local raw = directMaterial(requirement.itemID, rootStack)
                if requestRoot or raw then
                    local routes, remaining = resolve(requirement.itemID, requirement.quantity, actor, {}, 0, true)
                    local counted = raw and not requirement.stockOnly and remaining > 0
                        and addMarketDemand(earlier, requirement.itemID, remaining, actor.key)
                    direct[requirement.id] = {routes = routes, remaining = remaining, demandRecorded = counted}
                end
            end
        end
    end
    for _, requirement in ipairs(requirements or {}) do
        if requirement.id ~= nil and units(requirement.itemID) and units(requirement.quantity) then
            local rootItemID = previewRoot or requestRoot
            local stack = rootItemID and {[rootItemID] = true} or {}
            local initial = direct and direct[requirement.id]
            local routes, remaining, cycle, needsPurchase = resolve(requirement.itemID,
                initial and initial.remaining or requirement.quantity, actor, stack, 0, requirement.stockOnly, nil, rootScope, earlier)
            if initial then
                for _, route in ipairs(routes) do initial.routes[#initial.routes + 1] = route end
                routes = initial.routes
            end
            result.requirements[requirement.id] = {itemID = requirement.itemID, quantity = requirement.quantity,
                covered = requirement.quantity - remaining, remaining = remaining, routes = routes, cycle = cycle}
            for _, route in ipairs(routes) do result.routes[#result.routes + 1] = route end
            if earlier and not requirement.stockOnly then
                if needsPurchase then
                    for _, route in ipairs(routes) do collectMarketDemand(earlier, route) end
                end
                if remaining > 0 and not cycle and not (initial and initial.demandRecorded) then
                    addMarketDemand(earlier, requirement.itemID, remaining, actor.key)
                end
            end
        end
    end
    for route, quantity in pairs(assignedOutput) do
        if quantity > 0 then
            route.required = route.quantity
            route.quantity = route.quantity + quantity
        end
    end
    if earlier and not result.bounded and (stockAlternatives or next(pricedRoutes)) then
        local unpriced = {}
        for itemID, quantity in pairs(earlier) do
            if not quoteReagent(itemID, quantity) then unpriced[itemID] = quantity end
        end
        if stockAlternatives then return result, unpriced end
        if next(unpriced) then
            local reconsider = {}
            local function collectAlternatives(route)
                for itemID in pairs(pricedRoutes[route] or {}) do
                    if unpriced[itemID] then reconsider[itemID] = true end
                end
                for _, child in ipairs(route.dependencies or {}) do collectAlternatives(child) end
            end
            for _, route in ipairs(result.routes) do collectAlternatives(route) end
            if next(reconsider) then return result, unpriced, reconsider end
        end
    end
    return result
end

function Network.ResolveSupply(data, actorKey, requirements, now, reserved, previewRoot, options)
    local plan, unpriced, reconsider = resolveSupply(data, actorKey, requirements, now, reserved, previewRoot, options)
    if not reconsider then return plan end
    -- An earlier branch can switch to stock so a branch with no alternative can use the limited quote.
    local alternate, remainingUnpriced = resolveSupply(data, actorKey, requirements, now, reserved, previewRoot, options, reconsider)
    if not remainingUnpriced then return plan end
    for id, requirement in pairs(plan.requirements) do
        if alternate.requirements[id].remaining > requirement.remaining then return plan end
    end
    for itemID, quantity in pairs(remainingUnpriced) do
        if quantity > (unpriced[itemID] or 0) then return plan end
    end
    for itemID, quantity in pairs(unpriced) do
        if (remainingUnpriced[itemID] or 0) < quantity then return alternate end
    end
    return plan
end

function Network.ResolveCraftSupply(data, itemID, recipe, quantity, now, reserved)
    local requirements = materialRequirements(recipe)
    if not (requirements and units(recipe.yield) and units(quantity)) then return end
    local crafts = math.ceil(quantity / recipe.yield)
    for _, line in ipairs(requirements) do
        line.id = line.itemID
        line.quantity = line.perCraft * crafts
        if not units(line.quantity) then return end
    end
    return Network.ResolveSupply(data, recipe.characterKey, requirements, now, reserved, nil, {requestRoot = itemID})
end
