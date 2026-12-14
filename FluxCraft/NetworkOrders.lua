local _, FC = ...
local Orders = {}
FC.NetworkOrders = Orders

local schema = 1
local locations = {bags = true, bank = true, mail = true, warband = true, ["bags-bank"] = true}
local characterStock = {bags = true, bank = true, ["bags-bank"] = true}
local pickupLocations = {bank = true, mail = true, warband = true}
local queueing = {}
local nextCraftRetry
local stageAccountCraftSupply
local splitSentMaterial
local mailOperations = {}
local attemptedSplits = setmetatable({}, {__mode = "k"})
local pickupObservations = setmetatable({}, {__mode = "k"})
local settledMail = {failed = true, collected = true, ["return-collected"] = true}

local function hasWarband()
    local inventory = FC.NetworkInventory
    return inventory and inventory.HasWarband and inventory.HasWarband() == true
end

local function availableOrder(order)
    -- Older orders assigned to a storage destination are no longer actionable.
    return type(order) == "table" and order.destinationLocation == nil
        and (order.sourceLocation ~= "warband" or hasWarband())
end

local function localRetrieval(order, location)
    return order.kind == "item" and order.sourceKey == order.requesterKey
        and pickupLocations[location or order.sourceLocation] == true
end

local function pickupCounts(order, inventory, mailCounts, mailVariants)
    local count = inventory.GetLocalPickupCount or inventory.GetLiveLocationCount
    if not count then return end
    local source
    if mailCounts ~= nil and order.sourceLocation == "mail" then
        if not mailCounts then return end
        local identity = order.requestedIdentity
        if not identity then
            source = mailCounts[order.itemID] or 0
        elseif mailVariants then
            if mailVariants.unknown[order.itemID] then return end
            source = mailVariants.counts[identity] or 0
        else
            source = count(order.sourceKey, order.sourceLocation, order.itemID, identity)
        end
    else
        source = count(order.sourceKey, order.sourceLocation, order.itemID, order.requestedIdentity)
    end
    local bags = source ~= nil and count(order.sourceKey, "bags", order.itemID, order.requestedIdentity)
    if type(source) == "number" and type(bags) == "number" then return {source = source, bags = bags} end
end

local function token(value)
    return type(value) == "string" and value ~= "" and value or nil
end

function Orders.StockRequestKey(itemID, identity)
    if issecretvalue and issecretvalue(identity) then return end
    if identity == nil then return itemID end
    local inventory = FC.NetworkInventory
    local exact = inventory and inventory.GetItemIdentity and inventory.GetItemIdentity(itemID, identity)
    if exact == identity then return exact end
end

local function positiveInteger(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function reference(value)
    return positiveInteger(value) or token(value) ~= nil
end

local function clone(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, entry in pairs(value) do result[key] = clone(entry) end
    return result
end

local function now()
    return GetServerTime and GetServerTime() or time and time() or 0
end

local function wakeCraftOrders(at, clock)
    if not positiveInteger(at) or at <= clock or nextCraftRetry and at >= nextCraftRetry
        or not (C_Timer and C_Timer.After) then return end
    nextCraftRetry = at
    C_Timer.After(at - clock, function()
        if nextCraftRetry ~= at then return end
        nextCraftRetry = nil
        Orders.ReconcileSupply()
    end)
end

local function scope(actor)
    if type(actor) ~= "table" or actor.scopeVerified ~= true or not token(actor.key) or not token(actor.client)
        or actor.client == "unsupported"
        or not token(actor.realm) or not token(actor.faction) or not positiveInteger(tonumber(actor.region)) then return end
    local realm = actor.realm:lower():gsub("[%s%-]", "")
    local faction = actor.faction:lower()
    if realm == "" or (faction ~= "alliance" and faction ~= "horde") then return end
    -- Orders survive interface updates within the same world. A later action
    -- that executes a recipe will still need to qualify today's native ID.
    return table.concat({actor.client, tonumber(actor.region), realm, faction}, ":")
end

Orders.GetScope = scope

function Orders.SameWorld(first, second)
    local world = scope(first)
    return world ~= nil and world == scope(second)
end

local function context()
    local inventory = FC.NetworkInventory
    if not (inventory and inventory.GetCurrentActor and inventory.GetActor) then return end
    local actor = inventory.GetCurrentActor()
    local world = scope(actor)
    if not world or actor.currentlyActive ~= true then return end
    return actor, world, inventory
end

local function orderStoreAbsent()
    local state = FC.state
    local db = state and state.db or rawget(_G, "FluxLogisticsDB")
    return db == nil or type(db) == "table" and getmetatable(db) == nil and rawget(db, "networkOrders") == nil
end

local function saved(world, create)
    if not world then return end
    local state = FC.state
    if state and not state.ready and not FC.disabled then return end
    local db = state and state.db or rawget(_G, "FluxLogisticsDB")
    if db == nil and create then
        local previous = rawget(_G, "FluxCraftDB")
        db = type(previous) == "table" and clone(previous) or {}
        if (tonumber(db.schema) or 0) <= 2 then _G.FluxLogisticsDB = db end
    end
    if type(db) ~= "table" or (tonumber(db.schema) or 0) > 2 then return end
    local store = db.networkOrders
    if store == nil and create then
        store = {schema = schema, serial = 0, worlds = {}}
        db.networkOrders = store
    end
    if store == nil then return nil, nil, true end
    if type(store) ~= "table" or store.schema ~= schema or type(store.worlds) ~= "table" then return end
    local partition = store.worlds[world]
    if partition == nil and create then
        partition = {orders = {}, revision = 0}
        store.worlds[world] = partition
    end
    if partition == nil then return nil, nil, true end
    if type(partition) ~= "table" or type(partition.orders) ~= "table" then return end
    return partition, store, true
end

local function changed(partition, id)
    partition.revision = (tonumber(partition.revision) or 0) + 1
    if FC.Emit then FC:Emit("NETWORK_ORDERS_CHANGED", id) end
end

local function touchStockHandoff(partition, requesterKey)
    partition.stockHandoffAt = partition.stockHandoffAt or {}
    partition.stockHandoffAt[requesterKey] = now()
end

function Orders.GetStockHandoffAt()
    local actor, world = context()
    local partition = saved(world)
    local timestamps = partition and partition.stockHandoffAt
    if type(timestamps) == "table" then return timestamps[actor.key] end
end

local function isOpen(order)
    return availableOrder(order) and (order.status == "requested" or order.status == "ready" or order.status == "sent")
end

local function dependenciesComplete(order, partition)
    for _, id in ipairs(order.dependencyIDs or {}) do
        local dependency = partition.orders[id]
        if not dependency or dependency.status ~= "complete"
            or (dependency.receivedQuantity or 0) < dependency.quantity then return false end
    end
    return true
end

local function hasUnsettledShipment(order)
    return order.mail and (not settledMail[order.mail.state] or mailOperations[order.mail])
end

local function pendingGroupedCraftsByItem(orders)
    local byItem = {}
    for _, sibling in pairs(orders) do
        if sibling.accountCraft and sibling.kind == "craft" and sibling.status == "requested" and not sibling.chainStopped
            and not sibling.cooldownDeferred and reference(sibling.itemID) then
            local itemID = sibling.itemID
            local candidates = byItem[itemID]
            if not candidates then
                candidates = {}
                byItem[itemID] = candidates
            end
            candidates[#candidates + 1] = sibling
        end
    end
    return byItem
end

local function waitingForGroupedCraft(order, partition, grouping)
    local request = order.deliveryFor and partition.orders[order.deliveryFor] or order
    if not request or not request.accountCraft or request.status ~= "ready" or not request.readyAt
        or request.sourceKey == request.requesterKey then return false end
    local siblings = partition.orders
    if grouping and reference(request.itemID) then
        -- A single projection can stop at its first match. Index siblings
        -- when this listing needs a second check, then discard the index.
        if grouping.checked then
            grouping.byItem = grouping.byItem or pendingGroupedCraftsByItem(siblings)
            siblings = grouping.byItem[request.itemID]
            if not siblings then return false end
        else
            grouping.checked = true
        end
    end
    for _, sibling in pairs(siblings) do
        if sibling.accountCraft and sibling.kind == "craft" and sibling.status == "requested" and not sibling.chainStopped
            and not sibling.cooldownDeferred and sibling.sourceKey == request.sourceKey and sibling.itemID == request.itemID
            and sibling.recipeId == request.recipeId and (sibling.createdAt or 0) <= request.readyAt then return true end
    end
    return false
end

local function view(order, key, partition, grouping)
    local row = clone(order)
    row.localRetrieval = localRetrieval(order) or nil
    if order.status == "requested" then
        row.nextActorKey = order.sourceKey
        row.nextAction = key == order.sourceKey and (order.kind == "craft" and "craft" or "gather")
            or key == order.requesterKey and "await-source" or nil
        if order.accountCraft and order.sourceQueueID and key == order.sourceKey then
            row.nextActorKey, row.nextAction = nil, nil
        end
    elseif order.status == "ready" then
        row.nextActorKey = order.sourceKey
        row.nextAction = key == order.sourceKey and "deliver" or key == order.requesterKey and "await-delivery" or nil
    elseif order.status == "sent" then
        row.nextActorKey = order.requesterKey
        row.nextAction = key == order.requesterKey and "confirm-receipt"
            or key == order.sourceKey and "await-receipt" or nil
    end
    local mail = order.mail
    if mail and key == order.sourceKey then
        row.mail.liveDraft = mail.state == "staged" and mailOperations[mail] == "send" and not mail.sendRequestedAt
        row.mail.sendPending = mailOperations[mail] == "sending" and mail.state == "staged"
    end
    if isOpen(order) and mail and not settledMail[mail.state] then
        if mail.returnedAt then
            row.nextActorKey = order.sourceKey
            row.nextAction = key == order.sourceKey and (mail.state == "returned" and not mail.collectingAt
                and "collect-return" or "check-mail") or nil
        elseif mail.state == "uncertain" or mail.collectingAt then
            row.nextAction = (key == order.sourceKey or key == order.requesterKey) and "check-mail" or nil
        elseif mail.state == "staged" then
            row.nextAction = key == order.sourceKey and (row.mail.sendPending and "wait-send"
                or row.mail.liveDraft and "send" or "check-mail") or key == order.requesterKey and "await-delivery" or nil
        else
            row.nextAction = key == order.requesterKey and (mail.state == "inbox" and "collect-mail" or "check-mail")
                or key == order.sourceKey and "await-receipt" or nil
        end
    end
    local sentLegFinished = order.status == "sent" or order.status == "complete"
    local returnPending = mail and (mail.returnedAt or mail.state == "returned") and not settledMail[mail.state]
    row.senderComplete = not row.localRetrieval and key == order.sourceKey and sentLegFinished and not returnPending
    if (order.chainRootID or order.accountCraft) and order.status == "requested" and order.kind == "craft"
        and not dependenciesComplete(order, partition) then
        row.nextActorKey, row.nextAction, row.waitingForMaterials = nil, nil, true
    end
    if order.cooldownDeferred and order.status == "requested" then
        row.nextActorKey, row.nextAction, row.waitingForCooldown = nil, nil, true
    end
    if (order.status == "ready" or order.deliveryFor and order.status == "requested")
        and waitingForGroupedCraft(order, partition, grouping) then
        row.waitingForGroupedCraft = true
        row.nextActorKey, row.nextAction = nil, nil
    end
    if order.chainStopped or order.kind == "purchase" or order.deliveryIDs then
        row.nextActorKey, row.nextAction = nil, nil
    end
    return row
end

local function matchesObservedRecipe(recipe, recipeId)
    if recipe.recipeId == recipeId then return true end
    local recipes = FC.NetworkRecipes
    return recipes and recipes.MatchesRecipe and recipes.MatchesRecipe(recipe, recipeId) == true
end

local function match(order, args, actor, source, location, accountCraft, observed)
    return order.requesterKey == actor.key and order.sourceKey == source.key and order.kind == args.kind
        and order.itemID == args.itemID and order.requestedIdentity == args.requestedIdentity
        and order.requestedCasts == args.requestedCasts and (args.requestedCasts ~= nil or order.quantity == args.quantity)
        and order.bonusPolicy == args.bonusPolicy
        and order.sourceLocation == location and order.linkedJobID == args.linkedJobID
        and order.linkedRequirementID == args.linkedRequirementID
        and order.accountCraft == accountCraft and order.stockpileFillPolicy == args.stockpileFillPolicy
        and (order.recipeId == args.recipeId or observed and not order.cooldownGroup and not order.cooldownDeferred
            and not order.chainRootID and not order.parentOrderID and not order.chainStopped
            and matchesObservedRecipe(observed, order.recipeId))
end

local function newOrder(id, args, actor, sourceKey, location)
    return {id = id, status = "requested", kind = args.kind, itemID = args.itemID, quantity = args.quantity,
        requestedIdentity = args.requestedIdentity, requestedCasts = args.requestedCasts, bonusPolicy = args.bonusPolicy,
        rootOutputForecast = args.rootOutputForecast,
        stockpileFillPolicy = args.stockpileFillPolicy, stockpileApprover = args.stockpileApprover,
        requesterKey = actor.key, sourceKey = sourceKey, recipeId = args.recipeId, sourceLocation = location,
        linkedJobID = args.linkedJobID, linkedRequirementID = args.linkedRequirementID,
        createdAt = now(), interface = tonumber(actor.interface)}
end

local function create(args, accountCraft, observed, preparedSupply)
    if type(args) ~= "table" or (args.kind ~= "craft" and args.kind ~= "item")
        or not positiveInteger(args.itemID) or not positiveInteger(args.quantity)
        or (args.kind == "craft" and not reference(args.recipeId))
        or (args.kind == "item" and args.recipeId ~= nil)
        or args.stockpileFillPolicy and not (accountCraft and args.kind == "craft" and preparedSupply)
        or args.requestedIdentity ~= nil and (not (args.kind == "item" or args.stockpileFillPolicy)
            or not Orders.StockRequestKey(args.itemID, args.requestedIdentity))
        or (args.linkedJobID ~= nil and not reference(args.linkedJobID))
        or (args.linkedRequirementID ~= nil and (not reference(args.linkedRequirementID) or args.linkedJobID == nil)) then
        return nil, "invalid-request"
    end
    local location = args.sourceLocation == nil and "bags" or args.sourceLocation
    local pickup = localRetrieval(args, location)
    local mailbox = args.mailboxRequest == true
    if args.delivery ~= nil and (not mailbox or args.delivery ~= "storage")
        or mailbox and (args.sourceKey == args.requesterKey or args.kind == "item"
            and location ~= "bags-bank" and location ~= "bags" and location ~= "bank" and location ~= "mail") then
        return nil, "invalid-request"
    end
    if not locations[location] or args.kind == "craft" and location ~= "bags"
        or location == "warband" and (not hasWarband() or args.sourceKey ~= args.requesterKey
            or not pickup)
        or pickup and args.linkedJobID or args.destinationLocation ~= nil then return nil, "invalid-location" end
    local network = FC.Network
    local retainedOutput = accountCraft and args.sourceKey == args.requesterKey
    if not retainedOutput and (not pickup or location == "warband") and network and network.CanRequestItem
        and network.CanRequestItem(args.itemID, args.isBound, true) == false then
        return nil, "item-not-transferable"
    end

    local actor, world, inventory = context()
    if not actor or not token(args.sourceKey) then return nil, "actor-unavailable" end
    local requester = actor
    if actor.key ~= args.requesterKey then
        requester = args.stockpileFillPolicy and args.stockpileApprover == actor.key and inventory.GetActor(args.requesterKey)
        if not requester or requester.key ~= args.requesterKey or scope(requester) ~= world then return nil, "actor-unavailable" end
    end
    local source = args.sourceKey == actor.key and actor or inventory.GetActor(args.sourceKey)
    if not source or source.key ~= args.sourceKey or world ~= scope(source) then return nil, "source-unavailable" end
    local partition, store = saved(world, true)
    if not partition then return nil, "saved-unavailable" end
    local matchingOrder
    for _, order in pairs(partition.orders) do
        if isOpen(order) then
            if (order.mailboxRequest == true) == mailbox and order.delivery == args.delivery
                and match(order, args, requester, source, location, accountCraft, observed) then
                if order.recipeId == args.recipeId then matchingOrder = order; break end
                matchingOrder = matchingOrder or order
            elseif pickup and localRetrieval(order) and order.sourceLocation == location and order.itemID == args.itemID
                and order.requestedIdentity == args.requestedIdentity and order.requesterKey == actor.key then
                return nil, "linked-request-exists"
            end
            -- One linked requirement has one source until its request closes.
            if args.linkedJobID ~= nil and order.requesterKey == actor.key and order.linkedJobID == args.linkedJobID
                and order.linkedRequirementID == args.linkedRequirementID then return nil, "linked-request-exists" end
        end
    end
    if matchingOrder and not args.inventoryIncrement then
        if accountCraft and stageAccountCraftSupply(matchingOrder, actor, inventory, world, partition, store) then
            changed(partition, matchingOrder.id)
        end
        return view(matchingOrder, actor.key, partition)
    end

    local id = (tonumber(store.serial) or 0) + 1
    if not positiveInteger(id) or partition.orders[id] then return nil, "saved-unavailable" end
    local order = newOrder(id, args, requester, source.key, location)
    order.accountCraft = accountCraft
    order.mailboxRequest, order.delivery = mailbox or nil, args.delivery
    local serial = store.serial
    store.serial, partition.orders[id] = id, order
    if accountCraft then
        local staged = stageAccountCraftSupply(order, actor, inventory, world, partition, store, preparedSupply)
        if preparedSupply and not staged then
            store.serial, partition.orders[id] = serial, nil
            return nil, "source-queue-unavailable"
        end
    end
    if pickup then pickupObservations[order] = pickupCounts(order, inventory) end
    if order.kind == "item" and not order.linkedJobID then touchStockHandoff(partition, actor.key) end
    changed(partition, id)
    return view(order, actor.key, partition)
end

function Orders.Create(args) return create(args) end

Orders.Request = Orders.Create

local function craftSourceChoices(choices)
    if type(choices) ~= "table" then return end
    local result = {}
    for itemID, choice in pairs(choices) do
        if positiveInteger(tonumber(itemID)) and type(choice) == "table" and choice.source == "make"
            and (choice.recipeId == nil or reference(choice.recipeId)) then
            result[tostring(itemID)] = {source = "make", recipeId = choice.recipeId, useOwned = choice.useOwned ~= false}
        end
    end
    return next(result) and result or nil
end

local function normalizeOwnedStock(items)
    local owned = {}
    for _, item in ipairs(type(items) == "table" and items or {}) do
        if type(item) == "table" and positiveInteger(item.itemID) and positiveInteger(item.quantity) then
            owned[#owned + 1] = {itemID = item.itemID, quantity = item.quantity}
        end
    end
    return #owned > 0 and owned or nil
end

local function normalizeRoutes(routes, recipient, itemID, inventory, world, ancestors, budget)
    if type(routes) ~= "table" or ancestors[routes] then return end
    ancestors[routes] = true
    local result, total = {}, 0
    for _, route in ipairs(routes) do
        budget.remaining = budget.remaining - 1
        if budget.remaining < 0 or type(route) ~= "table" or not positiveInteger(route.itemID)
            or itemID and route.itemID ~= itemID or not positiveInteger(route.quantity)
            or (route.kind ~= "craft" and route.kind ~= "item") or not token(route.sourceKey) then return end
        local identity = route.requestedIdentity
        if identity ~= nil and (route.kind ~= "item" or not Orders.StockRequestKey(route.itemID, identity)) then return end
        local location = route.sourceLocation or "bags"
        local own = route.sourceKey == recipient.key
        local pickup = own and route.kind == "item" and pickupLocations[location]
        local source = own and recipient or inventory.GetActor(route.sourceKey)
        if not source or source.key ~= route.sourceKey or scope(source) ~= world
            or own and not pickup or not own and (not token(source.mailRecipient) or not token(recipient.mailRecipient)) then return end
        local network = FC.Network
        if not locations[location] or location == "warband" and (not pickup or not hasWarband()) or location == "bags-bank"
            or not pickup and network and network.CanRequestItem and network.CanRequestItem(route.itemID, nil, true) == false
            or (route.kind == "craft" and (location ~= "bags" or not reference(route.recipeId)))
            or (route.kind == "item" and (route.recipeId ~= nil or route.dependencies ~= nil
                and (type(route.dependencies) ~= "table" or next(route.dependencies)))) then
            return
        end
        local dependencies = route.dependencies
        if dependencies then
            dependencies = normalizeRoutes(dependencies, source, nil, inventory, world, ancestors, budget)
            if not dependencies then return end
        end
        result[#result + 1] = {kind = route.kind, itemID = route.itemID, quantity = route.quantity,
            sourceKey = source.key, requesterKey = recipient.key, sourceLocation = location,
            recipeId = route.recipeId, dependencies = dependencies, requestedIdentity = identity,
            purchases = route.kind == "craft" and route.purchases or nil,
            ownedStock = route.kind == "craft" and normalizeOwnedStock(route.ownedStock) or nil,
            supplyChoices = route.kind == "craft" and craftSourceChoices(route.sourceChoices) or nil}
        total = total + route.quantity
    end
    ancestors[routes] = nil
    return result, total
end

local function stagePurchases(purchases, crafterKey, rootID, parentID, interface, partition, staged, dependencies)
    if purchases == nil then return true end
    if type(purchases) ~= "table" or #purchases > 128 then return false end
    for _, requirement in ipairs(purchases) do
        local id = staged.serial + 1
        if type(requirement) ~= "table" or not positiveInteger(requirement.itemID)
            or not positiveInteger(requirement.quantity) or requirement.quantity > 10000
            or requirement.kind ~= "vendor" and requirement.kind ~= "auction"
            or not positiveInteger(id) or partition.orders[id] or staged.orders[id] then return false end
        staged.serial = id
        staged.orders[id] = {id = id, kind = "purchase", status = "requested", itemID = requirement.itemID,
            quantity = requirement.quantity, sourceKey = crafterKey, requesterKey = crafterKey,
            chainRootID = rootID, parentOrderID = parentID,
            interface = interface, createdAt = staged.createdAt, requirement = clone(requirement)}
        dependencies[#dependencies + 1] = id
    end
    return true
end

local function stageSupplyRoute(route, rootID, parentID, interface, partition, staged, bonusPolicy)
    local id = staged.serial + 1
    if not positiveInteger(id) or partition.orders[id] or staged.orders[id] then return end
    staged.serial = id
    local order = {id = id, status = "requested", kind = route.kind, itemID = route.itemID, quantity = route.quantity,
        requesterKey = route.requesterKey, sourceKey = route.sourceKey, recipeId = route.recipeId,
        bonusPolicy = route.kind == "craft" and bonusPolicy or nil,
        sourceLocation = route.sourceLocation, supplyChoices = route.supplyChoices, ownedStock = route.ownedStock,
        requestedIdentity = route.requestedIdentity,
        chainRootID = rootID or id, parentOrderID = parentID,
        createdAt = staged.createdAt, interface = interface}
    staged.orders[id] = order
    for _, dependency in ipairs(route.dependencies or {}) do
        local child = stageSupplyRoute(dependency, order.chainRootID, id, interface, partition, staged, bonusPolicy)
        if not child then return end
        order.dependencyIDs = order.dependencyIDs or {}
        order.dependencyIDs[#order.dependencyIDs + 1] = child.id
    end
    if route.purchases then
        local dependencies = order.dependencyIDs or {}
        if not stagePurchases(route.purchases, order.sourceKey, order.chainRootID, id, interface, partition, staged,
            dependencies) then return end
        if #dependencies > 0 then order.dependencyIDs = dependencies end
    end
    return order
end

function stageAccountCraftSupply(order, actor, inventory, world, partition, store, prepared)
    local crafting = FC.NetworkCrafting
    if not crafting or not crafting.PlanRequestSupply or order.status ~= "requested" or not order.accountCraft
        or order.sourceQueueID or order.cooldownDeferred or order.stockpileFillPolicy and not prepared
        or order.dependencyIDs or order.ownedStock or order.chainStopped then return end
    local crafter = inventory.GetActor(order.sourceKey)
    if not crafter or crafter.key ~= order.sourceKey or scope(crafter) ~= world then return end
    local routes, choices, purchases, ownedStock, tree
    if prepared then
        routes, choices, purchases, ownedStock = prepared.routes, prepared.choices, prepared.purchases, prepared.owned
    else
        local ignored
        routes, ignored, choices, purchases, ownedStock, tree = crafting.PlanRequestSupply(order.itemID, order.recipeId,
            order.sourceKey, order.quantity, order.requestedCasts)
    end
    if not routes then return end
    routes = normalizeRoutes(routes, crafter, nil, inventory, world, {}, {remaining = 128})
    if not routes then return end

    local staged = {serial = tonumber(store.serial) or 0, createdAt = now(), orders = {}}
    local dependencies = {}
    for _, route in ipairs(routes) do
        local child = stageSupplyRoute(route, order.id, order.id, tonumber(actor.interface), partition, staged, order.bonusPolicy)
        if not child then return end
        dependencies[#dependencies + 1] = child.id
    end
    if (order.sourceKey ~= order.requesterKey or order.stockpileFillPolicy)
        and not stagePurchases(purchases, crafter.key, order.id, order.id,
        tonumber(actor.interface), partition, staged, dependencies) then return end
    ownedStock = normalizeOwnedStock(ownedStock)
    local committed = #dependencies > 0 or ownedStock ~= nil
    local saveTree = tree and (committed or not order.pendingCraftTree)
    if saveTree then
        tree.recipeId = order.recipeId
        order.pendingCraftTree = tree
    end
    if not committed then return saveTree or prepared ~= nil end
    for id, child in pairs(staged.orders) do partition.orders[id] = child end
    store.serial = staged.serial
    order.dependencyIDs = #dependencies > 0 and dependencies or nil
    order.ownedStock = ownedStock
    order.supplyChoices = craftSourceChoices(choices)
    return true
end

local function appendSupplySignature(routes, parts)
    parts[#parts + 1] = "["
    for _, route in ipairs(routes) do
        for _, field in ipairs({"kind", "itemID", "quantity", "sourceKey", "sourceLocation", "recipeId"}) do
            local value = tostring(route[field] or "")
            parts[#parts + 1] = #value .. ":" .. value
        end
        if route.requestedIdentity then
            local identity = route.requestedIdentity
            parts[#parts + 1] = "variant:" .. #identity .. ":" .. identity
        end
        appendSupplySignature(route.dependencies or {}, parts)
    end
    parts[#parts + 1] = "]"
end

local function workbenchSupplyRoot(order)
    return order and order.chainRootID == order.id and not order.parentOrderID and not order.procurementReceiptID
        and reference(order.linkedJobID) and positiveInteger(order.linkedRequirementID) and token(order.supplySignature)
end

local function workbenchBonusPolicy(job)
    return job.goal and job.goal.bonusPolicy == "minimum" and "minimum" or "adaptive"
end

local function stopSupplyOrder(order)
    if not isOpen(order) or order.chainStopped then return end
    order.chainStopped = true
    if not hasUnsettledShipment(order) then
        order.status, order.cancelledAt = "cancelled", now()
    end
    return true
end

local function sameSupplyRoute(order, route)
    return order.kind == route.kind and order.itemID == route.itemID and order.quantity == route.quantity
        and order.sourceKey == route.sourceKey and order.requesterKey == route.requesterKey
        and order.sourceLocation == route.sourceLocation and order.recipeId == route.recipeId
        and order.requestedIdentity == route.requestedIdentity
end

local function replacementMembers(job, actor, world, inventory, partition)
    local queue = FC.Queue
    if type(job) ~= "table" or not actor or not queue or not queue.GetJob or queue.GetJob(job.id) ~= job
        or not FC.state or job.characterKey ~= FC.state.characterKey or tostring(job.build) ~= tostring(actor.interface)
        or job.acquisition or job.lastAcquisition or job.goal and job.goal.networkOrderID then return end
    local proposals, committed = job.networkSupply or {}, job.networkSupplyCommitted or {}
    if type(proposals) ~= "table" or type(committed) ~= "table" then return end
    local expected = {}
    for requirementID, proposal in pairs(proposals) do
        if not positiveInteger(requirementID) or type(proposal) ~= "table" or type(proposal.routes) ~= "table" then return end
        if #proposal.routes > 0 or proposal.covered ~= 0 then
            local routes, total = normalizeRoutes(proposal.routes, actor, proposal.itemID, inventory, world, {}, {remaining = 128})
            if not routes or total <= 0 or total ~= proposal.covered then return end
            local parts = {}
            appendSupplySignature(routes, parts)
            local signature = table.concat(parts)
            if committed[requirementID] ~= signature then return end
            expected[requirementID] = {routes = routes, signature = signature}
        end
    end
    for requirementID in pairs(committed) do
        if not expected[requirementID] then return end
    end

    local orders = partition and partition.orders or {}
    local roots, members = {}, {}
    local function collect(id, rootID, parent)
        local order = orders[id]
        if type(order) ~= "table" or members[order] or order.id ~= id or order.chainRootID ~= rootID
            or order.parentOrderID ~= (parent and parent.id) or parent and order.requesterKey ~= parent.sourceKey
            or tostring(order.interface) ~= tostring(actor.interface) or not availableOrder(order)
            or order.kind ~= "item" and order.kind ~= "craft"
            or order.status ~= "requested" or order.chainStopped or order.mail or order.sentAt or order.completedAt
            or order.sourceQueueID or order.deliveryIDs or order.parcelGroupID or order.queueReservations
            or order.purchaseOrderID or order.procurementReceiptID or order.craftReceipt or order.readyAt
            or order.parentOrderID and order.linkedJobID
            or (order.receivedQuantity or 0) ~= 0 or (order.observedCraftCasts or 0) ~= 0
            or (order.observedOutputQuantity or 0) ~= 0 or queueing[id] or attemptedSplits[order]
            or order.sourceMailWork or pickupObservations[order]
            or order.dependencyIDs ~= nil and type(order.dependencyIDs) ~= "table" then return false end
        local source = order.sourceKey == actor.key and actor or inventory.GetActor(order.sourceKey)
        if not source or source.key ~= order.sourceKey or scope(source) ~= world or not positiveInteger(order.quantity)
            or not positiveInteger(order.itemID) then return false end
        local followup = FC.NetworkFollowup
        if followup and followup.HasSourceMailWork and followup.HasSourceMailWork(id) then return false end
        members[order] = true
        for _, dependencyID in ipairs(order.dependencyIDs or {}) do
            if not collect(dependencyID, rootID, order) then return false end
        end
        return true
    end
    for id, order in pairs(orders) do
        if type(order) ~= "table" then return end
        if order.linkedJobID == job.id and order.requesterKey == actor.key then
            local requirement = expected[order.linkedRequirementID]
            if not workbenchSupplyRoot(order) or not requirement or order.supplySignature ~= requirement.signature then return end
            local found
            for index, route in ipairs(requirement.routes) do
                if route and sameSupplyRoute(order, route) then found = index; break end
            end
            if not found or not collect(id, id) then return end
            requirement.routes[found], roots[id] = false, true
        end
    end
    for _, requirement in pairs(expected) do
        for _, route in ipairs(requirement.routes) do if route then return end end
    end
    for _, order in pairs(orders) do
        if (roots[order.chainRootID] or roots[order.parcelGroupID]
            or order.purchaseOrderID and members[orders[order.purchaseOrderID]]) and not members[order] then return end
    end
    if next(members) and queue.GetJobs then
        for _, sourceJob in ipairs(queue.GetJobs()) do
            if sourceJob.goal and members[orders[sourceJob.goal.networkOrderID]] then return end
        end
    end
    return members
end

function Orders.CanReplaceUntouchedJobSupply(job)
    local actor, world, inventory = context()
    return replacementMembers(job, actor, world, inventory, saved(world)) ~= nil
end

function Orders.MarkSourceMailWork(id)
    local actor, world = context()
    local partition = actor and saved(world)
    local order = partition and partition.orders[id]
    if isOpen(order) and not order.chainStopped and order.kind == "item" and order.sourceKey == actor.key
        and order.sourceLocation == "mail" and order.sourceKey ~= order.requesterKey then
        order.sourceMailWork = true
    end
end

local function replacementStockAvailable(staged, oldJob)
    if not next(staged.orders) then return true end
    local network = FC.Network
    if not (network and network.SupplyStockKey and network.Snapshot and network.GetStockRequestLimit) then return false end
    local stockKey, data = network.SupplyStockKey, network.Snapshot()
    local held = Orders.GetSupplyReservations(oldJob)
    for _, order in pairs(staged.orders) do
        for _, item in ipairs(order.ownedStock or {}) do
            local key = stockKey(order.sourceKey, "bags", item.itemID)
            held[key] = (held[key] or 0) + item.quantity
        end
    end
    for _, order in pairs(staged.orders) do
        if order.kind == "item" then
            local itemID, source, location = order.itemID, order.sourceKey, order.sourceLocation
            local key = stockKey(source, location, itemID)
            if network.AddSupplyReservation then network.AddSupplyReservation(held, key, order.quantity, order.requestedIdentity)
            else held[key] = (held[key] or 0) + order.quantity end
            local available = network.GetStockRequestLimit(data, itemID, order.requesterKey, source, location, staged.createdAt)
            if not positiveInteger(available) or available < held[key] then return false end
            if order.requestedIdentity then
                if not network.GetSupplyReservation then return false end
                local exact = network.GetStockRequestLimit(data, itemID, order.requesterKey, source, location,
                    staged.createdAt, order.requestedIdentity)
                if not positiveInteger(exact) or exact < network.GetSupplyReservation(held, key, order.requestedIdentity) then
                    return false
                end
            end
            local combined = held[stockKey(source, "bags-bank", itemID)]
            if combined and characterStock[location] and source ~= order.requesterKey then
                local capacity = network.GetStockRequestLimit(data, itemID, order.requesterKey, source, "bags-bank", staged.createdAt)
                local bags = held[stockKey(source, "bags", itemID)] or 0
                local bank = held[stockKey(source, "bank", itemID)] or 0
                if not positiveInteger(capacity) or capacity < combined + bags + bank then return false end
                local identity = order.requestedIdentity
                if identity then
                    local function exactHeld(slot)
                        return network.GetSupplyReservation(held, stockKey(source, slot, itemID), identity)
                    end
                    local exact = network.GetStockRequestLimit(data, itemID, order.requesterKey, source, "bags-bank",
                        staged.createdAt, identity)
                    if not positiveInteger(exact) or exact < exactHeld("bags-bank") + exactHeld("bags") + exactHeld("bank") then
                        return false
                    end
                end
            end
        end
    end
    return true
end

local function stageSupply(job, requirementID, proposal, actor, world, inventory, partition, staged)
    local requirement = job.requirements and job.requirements[requirementID]
    if not requirement or requirement.itemID ~= proposal.itemID or type(proposal.routes) ~= "table" then
        return nil, "invalid-request"
    end
    local routes, total = normalizeRoutes(proposal.routes, actor, proposal.itemID, inventory, world, {}, {remaining = 128})
    if not routes or total == 0 or total ~= proposal.covered then return nil, "invalid-request" end
    local parts = {}
    appendSupplySignature(routes, parts)
    local signature = table.concat(parts)
    local committed = job.networkSupplyCommitted and job.networkSupplyCommitted[requirementID]
    if committed and committed ~= signature then return nil, "linked-request-exists" end
    local roots, routeCount, seenRoutes = {}, 0, {}
    for _, order in pairs(partition.orders) do
        if order.requesterKey == actor.key and order.linkedJobID == job.id and order.linkedRequirementID == requirementID
            and not order.procurementReceiptID then
            if order.supplySignature == signature and not order.chainStopped and order.status ~= "cancelled" then
                roots[#roots + 1] = order
                local routeID = order.parcelGroupID or order.id
                if not seenRoutes[routeID] then
                    routeCount, seenRoutes[routeID] = routeCount + 1, true
                end
            elseif isOpen(order) and not order.chainStopped then
                return nil, "linked-request-exists"
            end
        end
    end
    if committed or #roots > 0 then
        if not committed and routeCount ~= #routes then return nil, "linked-request-exists" end
        table.sort(roots, function(left, right) return left.id < right.id end)
        return roots
    end
    if total > (requirement.remaining or requirement.quantity or 0) then return nil, "invalid-request" end
    local policy = workbenchBonusPolicy(job)
    for _, route in ipairs(routes) do
        local root = stageSupplyRoute(route, nil, nil, tonumber(actor.interface), partition, staged, policy)
        if not root then return nil, "saved-unavailable" end
        root.linkedJobID, root.linkedRequirementID, root.supplySignature = job.id, requirementID, signature
        root.workbenchBonusPolicy = policy
        roots[#roots + 1] = root
    end
    staged.commits[requirementID] = signature
    return roots
end

local function acceptSupply(job, requirementIDs, oldJob)
    local actor, world, inventory = context()
    local queue = FC.Queue
    if not actor or not job or not queue or not queue.GetJob or queue.GetJob(job.id) ~= job
        or not FC.state or job.characterKey ~= FC.state.characterKey or job.status ~= "queued" then
        return nil, "invalid-transition"
    end
    local retiring
    if oldJob ~= nil then
        if oldJob == job then return nil, "invalid-transition" end
        retiring = replacementMembers(oldJob, actor, world, inventory, saved(world))
        if not retiring then return nil, "invalid-transition" end
    end
    local partition, store = saved(world, true)
    if not partition then return nil, "saved-unavailable" end
    local staged = {serial = tonumber(store.serial) or 0, createdAt = now(), orders = {}, commits = {}}
    local result = {}
    for _, requirementID in ipairs(requirementIDs) do
        local roots, reason = stageSupply(job, requirementID, job.networkSupply[requirementID],
            actor, world, inventory, partition, staged)
        if not roots then return nil, reason end
        result[requirementID] = roots
    end
    if retiring and not replacementStockAvailable(staged, oldJob) then return nil, "request-stock-unavailable" end
    local publish = next(staged.orders) ~= nil
    if publish then
        for id, order in pairs(staged.orders) do partition.orders[id] = order end
        store.serial = staged.serial
        job.networkSupplyCommitted = job.networkSupplyCommitted or {}
        for requirementID, signature in pairs(staged.commits) do job.networkSupplyCommitted[requirementID] = signature end
    end
    for order in pairs(retiring or {}) do publish = stopSupplyOrder(order) or publish end
    if publish then changed(partition) end
    for _, roots in pairs(result) do
        for index, order in ipairs(roots) do roots[index] = view(order, actor.key, partition) end
    end
    return result
end

function Orders.CreateSupplyChain(jobID, requirementID, routes)
    local queue = FC.Queue
    local job = queue and queue.GetJob and queue.GetJob(jobID)
    local proposal = job and job.networkSupply and job.networkSupply[requirementID]
    if not proposal or proposal.routes ~= routes then return nil, "invalid-request" end
    local accepted, reason = acceptSupply(job, {requirementID})
    return accepted and accepted[requirementID], reason
end

function Orders.CommitJobSupply(job, oldJob)
    if oldJob == nil and (not job or job.networkSupply == nil) then return true end
    if not job or job.networkSupply ~= nil and type(job.networkSupply) ~= "table" then return nil, "invalid-request" end
    local requirementIDs = {}
    for id, proposal in pairs(job.networkSupply or {}) do
        if not positiveInteger(id) or type(proposal) ~= "table" or type(proposal.routes) ~= "table" then
            return nil, "invalid-request"
        end
        if #proposal.routes > 0 or proposal.covered ~= 0 then requirementIDs[#requirementIDs + 1] = id end
    end
    if #requirementIDs == 0 and oldJob == nil then return true end
    table.sort(requirementIDs)
    local accepted, reason = acceptSupply(job, requirementIDs, oldJob)
    if not accepted then return nil, reason end
    return true
end

local function plainQueuePayload(value)
    if getmetatable(value) ~= nil then return false end
    for _, field in next, value do
        if type(field) == "table" and not plainQueuePayload(field) then return false end
    end
    return true
end

local function getOrder(id, queueGroup)
    local actor, world = context()
    local partition = saved(world)
    local order = partition and partition.orders[id]
    if not availableOrder(order) then return end
    if queueGroup and getmetatable(order) == nil and order.accountCraft == true and order.kind == "craft"
        and order.status == "requested" and order.sourceLocation == "bags" and not order.dependencyIDs
        and order.mail == nil and not order.deliveryFor and type(order.itemID) == "number"
        and type(order.quantity) == "number" and type(order.sourceKey) == "string" and type(order.requesterKey) == "string"
        and (type(order.recipeId) == "number" or type(order.recipeId) == "string")
        and type(order.pendingCraftTree) == "table" and plainQueuePayload(order) then
        -- Grouping uses these scalar fields. Full order consumers still use the detached order view.
        return {kind = order.kind, itemID = order.itemID, quantity = order.quantity,
            recipeId = order.recipeId, sourceKey = order.sourceKey, requesterKey = order.requesterKey}
    end
    return view(order, actor.key, partition)
end

local function publicOrder(id)
    return getOrder(id)
end

Orders.Get = publicOrder

function Orders.GetHistoryOrder(world, id, createdAt)
    local _, current = context()
    if not current or current ~= world or not positiveInteger(id) or not positiveInteger(createdAt) then return end
    local order = publicOrder(id)
    if order and order.createdAt == createdAt then return order end
end

function Orders.GetQueueGroupOrder(id)
    if Orders.Get ~= publicOrder then return Orders.Get(id) end
    return getOrder(id, true)
end

local function list(actor, partition, includeClosed, accept, groupAll)
    local rows, grouping = {}, (not accept or groupAll) and {} or nil
    for _, order in pairs(partition and partition.orders or {}) do
        if ((includeClosed and availableOrder(order)) or isOpen(order)) and order.kind ~= "purchase"
            and (not accept or accept(order, actor.key)) then
            rows[#rows + 1] = view(order, actor.key, partition, grouping)
        end
    end
    table.sort(rows, function(left, right) return left.id < right.id end)
    return rows, partition and partition.revision or 0
end

local function canScopeOrderList(partition)
    if not partition or getmetatable(partition) ~= nil or getmetatable(partition.orders) ~= nil then return end
    for id, order in pairs(partition.orders) do
        if type(order) == "table" then
            -- Keep the original projection for dynamic rows, native Warband probes, and noncanonical sort keys.
            if getmetatable(order) ~= nil or type(id) ~= "number" or order.id ~= id
                or order.destinationLocation == nil and order.sourceLocation == "warband"
                or order.mail and (type(order.mail) ~= "table" or getmetatable(order.mail) ~= nil) then return end
        end
    end
    return true
end

function Orders.GetOpen(sentToRecipient, matchesRequirement)
    local actor, world = context()
    local partition = saved(world)
    local accept = sentToRecipient and function(order)
        return order.status == "sent" and order.requesterKey == sentToRecipient
    end
    if not accept and matchesRequirement and canScopeOrderList(partition) then accept = matchesRequirement end
    return (list(actor, partition, false, accept, not sentToRecipient))
end

function Orders.HasCharacterDependencies(actor)
    local partition = saved(scope(actor))
    if not partition then return false end
    for _, order in pairs(partition.orders) do
        if type(order) == "table" and (order.sourceKey == actor.key or order.requesterKey == actor.key)
            and (order.status == "requested" or order.status == "ready" or order.status == "sent"
                or type(order.mail) == "table" and hasUnsettledShipment(order)) then return true end
    end
    return false
end

function Orders.GetOpenMailboxOrders(actorKey)
    local actor, world = context()
    local partition = saved(world)
    local accept = canScopeOrderList(partition) and function(order)
        return order.mail and (order.sourceKey == actorKey or order.requesterKey == actorKey)
    end
    return (list(actor, partition, false, accept, true))
end

function Orders.List()
    local actor, world = context()
    return (list(actor, saved(world), true))
end

function Orders.GetStorageSupplyCandidates(actor, world)
    local storage = FC.MailStorage
    local hasStock = storage and storage.HasCollectibleStock
    return list(actor, saved(world), false, function(order, key)
        return order.kind == "item" and order.sourceKey == key and order.status ~= "sent" and not order.chainStopped
            and (not localRetrieval(order) or order.sourceLocation == "mail")
            and (not hasStock or hasStock(order.itemID))
    end)
end

function Orders.CollectStorageSupply()
    local followup = FC.NetworkFollowup
    return followup and followup.CollectStorageSupply and followup.CollectStorageSupply()
end

function Orders.GetQueuedCrafts()
    local _, world = context()
    local partition = saved(world)
    local rows = {}
    for _, order in pairs(partition and partition.orders or {}) do
        if order.kind == "craft" and order.status == "requested" and not order.chainStopped then
            rows[#rows + 1] = {id = order.id, sourceKey = order.sourceKey, requesterKey = order.requesterKey,
                itemID = order.itemID, recipeId = order.recipeId, quantity = order.quantity,
                requestedCasts = order.requestedCasts, bonusPolicy = order.bonusPolicy,
                interface = order.interface, rootOutputForecast = clone(order.rootOutputForecast),
                pendingCraftTree = order.pendingCraftTree}
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
end

function Orders.GetRevision()
    local _, world = context()
    local partition = saved(world)
    return partition and partition.revision or 0
end

local function sourceRemaining(order)
    local fulfilled = order.receivedQuantity or 0
    local mail = order.mail
    if mail and not settledMail[mail.state] and not mail.returnedAt and (mail.sentAt or mail.envelopeObservedAt) then
        fulfilled = fulfilled + mail.quantity
    end
    return math.max(0, order.quantity - fulfilled)
end

local function heldSourceQuantity(order)
    local remaining = sourceRemaining(order)
    if order.deliveryIDs or order.accountCraft and order.sourceKey == order.requesterKey then return 0 end
    return order.kind == "item" and remaining
        or math.min(remaining, order.craftReceipt and order.craftReceipt.quantity or order.observedOutputQuantity or 0)
end

local function editableStockRequest(order, actorKey, sourceKey)
    return order.kind == "item" and order.requesterKey == actorKey and order.sourceKey == sourceKey
        and (order.status == "requested" or order.status == "ready") and not order.linkedJobID
        and not order.chainRootID and not order.mail
end

local function sameStockScope(left, right)
    return left == right or (left == "bags-bank" or right == "bags-bank") and characterStock[left] and characterStock[right]
end

local function requestedSourceQuantity(partition, itemID, sourceKey, location, sourceOrders, identity)
    local total = 0
    local iterate = sourceOrders and ipairs or pairs
    for _, order in iterate(sourceOrders or partition and partition.orders or {}) do
        if isOpen(order) and not order.chainStopped and not order.deliveryIDs and order.itemID == itemID
            and sameStockScope(order.sourceLocation, location)
            and (not identity or not order.requestedIdentity or order.requestedIdentity == identity)
            and not (order.accountCraft and order.sourceKey == order.requesterKey)
            and (location == "warband" or order.sourceKey == sourceKey) then
            total = total + sourceRemaining(order)
        end
    end
    return total
end

function Orders.GetRequestedSourceCount(itemID, sourceKey, location, identity)
    if not Orders.StockRequestKey(itemID, identity) then return 0 end
    local _, world = context()
    return requestedSourceQuantity(saved(world), itemID, sourceKey, location, nil, identity)
end

local function receiptRemaining(order)
    return math.max(0, order.quantity - (order.receivedQuantity or 0))
end

local function accountRemaining(order)
    if positiveInteger(order.accountQuantity) then return math.min(order.accountQuantity, receiptRemaining(order)) end
    return 0
end

-- Exact-character requests for ordinary stock also appear in the unified
-- inventory view. Keep linked jobs and specialized deliveries out of that view.
local function visibleStockRemaining(order)
    if not (order.linkedJobID or order.chainRootID or order.parentOrderID or order.deliveryFor
        or order.procurementReceiptID or order.delivery or order.accountCraft) then
        return receiptRemaining(order)
    end
    return accountRemaining(order)
end

-- Release the newest editable reservations first. Issued deliveries and
-- previously collected quantities remain intact.
local function reduceStockRequests(orders, actor, units, scopeQuantity)
    if #orders > 1 then table.sort(orders, function(a, b) return a.id > b.id end) end
    local removed, stamp = 0, now()
    for _, order in ipairs(orders) do
        local remaining, account = receiptRemaining(order), accountRemaining(order)
        local amount = math.min(units - removed, scopeQuantity and scopeQuantity(order) or remaining)
        if amount > 0 then
            local accountLeft = scopeQuantity == accountRemaining and account - amount or math.min(account, remaining - amount)
            order.accountQuantity = accountLeft > 0 and accountLeft or nil
            if amount == order.quantity then
                order.status, order.cancelledBy, order.cancelledAt = "cancelled", actor.key, stamp
            else
                order.quantity = order.quantity - amount
                if receiptRemaining(order) == 0 then order.status, order.completedAt = "complete", stamp end
            end
            removed = removed + amount
            if removed == units then break end
        end
    end
    return removed
end

local requestedStockCache
local function requestedStock(partition, actorKey)
    local cached = requestedStockCache
    if cached and cached.partition == partition and cached.revision == partition.revision and cached.actorKey == actorKey then
        return cached
    end
    local function projection()
        return {stock = {}, account = {}, accountByLocation = {}, visible = {}, visibleByLocation = {}, visibleByOwner = {}}
    end
    local function addTo(map, key, itemKey, quantity)
        local counts = map[key]
        if not counts then counts = {}; map[key] = counts end
        counts[itemKey] = (counts[itemKey] or 0) + quantity
    end
    local function addStock(pane, order, key, location, remaining, account, visible)
        local bySource = pane.stock[order.sourceKey]
        if not bySource then bySource = {}; pane.stock[order.sourceKey] = bySource end
        addTo(bySource, location, key, remaining)
        if location ~= "bags-bank" and characterStock[location] then addTo(bySource, "bags-bank", key, remaining) end
        if account > 0 then
            pane.account[key] = (pane.account[key] or 0) + account
            addTo(pane.accountByLocation, location, key, account)
        end
        if visible > 0 then
            pane.visible[key] = (pane.visible[key] or 0) + visible
            addTo(pane.visibleByLocation, location, key, visible)
            addTo(pane.visibleByOwner, order.sourceKey, key, visible)
        end
    end
    cached = projection()
    cached.partition, cached.revision, cached.actorKey = partition, partition.revision, actorKey
    cached.identities = projection()
    for _, order in pairs(partition.orders) do
        if isOpen(order) and not order.chainStopped and order.kind == "item" and order.requesterKey == actorKey then
            local location = order.sourceLocation or "bags"
            local remaining, account, visible = receiptRemaining(order), accountRemaining(order), visibleStockRemaining(order)
            addStock(cached, order, order.itemID, location, remaining, account, visible)
            addStock(cached.identities, order, order.requestedIdentity or order.itemID, location, remaining, account, visible)
        end
    end
    requestedStockCache = cached
    return cached
end

function Orders.GetRequestedStock(sourceKey, location, byIdentity)
    local actor, world = context()
    local partition = saved(world)
    if not partition then return end
    if location == "warband" then
        if not hasWarband() then return end
        sourceKey = actor.key
    end
    if not sourceKey then return end
    local cached = requestedStock(partition, actor.key)
    local request = (byIdentity and cached.identities or cached).stock[sourceKey]
    return request and request[location]
end

function Orders.GetVisibleCharacterStock(sourceKey, byIdentity)
    local actor, world = context()
    local partition = saved(world)
    if not partition or not sourceKey then return end
    local cached = requestedStock(partition, actor.key)
    return (byIdentity and cached.identities or cached).visibleByOwner[sourceKey]
end

function Orders.GetRequestedAccountStock(location, includeDirect, byIdentity)
    local actor, world = context()
    local partition = saved(world)
    if not partition then return end
    local cached = requestedStock(partition, actor.key)
    local counts = byIdentity and cached.identities or cached
    if includeDirect then
        if location then return counts.visibleByLocation[location] end
        return counts.visible
    end
    if location then return counts.accountByLocation[location] end
    return counts.account
end

function Orders.AdjustStockRequest(itemID, sourceKey, location, units, clear, bound, mailboxOptions, clampToAvailable, identity)
    local actor, world, inventory = context()
    if not actor or not positiveInteger(itemID) or not locations[location] then return nil, "source-unavailable" end
    local itemKey = Orders.StockRequestKey(itemID, identity)
    if not itemKey then return nil, "invalid-request" end
    if location == "warband" then
        if not hasWarband() then return nil, "invalid-location" end
        sourceKey = actor.key
    elseif sourceKey == actor.key then
        if not pickupLocations[location] then return nil, "source-unavailable" end
    elseif not Orders.SameWorld(actor, inventory.GetActor(sourceKey)) then
        return nil, "source-unavailable"
    end

    local partition = saved(world)
    local current, requested, editable = nil, 0, {}
    local reducing = type(units) == "number" and positiveInteger(-units)
    local mailbox = type(mailboxOptions) == "table"
    local delivery = mailbox and mailboxOptions.delivery or nil
    for _, order in pairs(partition and partition.orders or {}) do
        if isOpen(order) and not order.chainStopped and order.itemID == itemID and sameStockScope(order.sourceLocation, location)
            and (location == "warband" or order.sourceKey == sourceKey) then
            local sameLocation = order.sourceLocation == location
            local mergeCarried = location == "bags-bank"
                and (clear or reducing or accountRemaining(order) == 0 and order.delivery ~= "storage")
            if (sameLocation or mergeCarried) and order.requestedIdentity == identity
                and editableStockRequest(order, actor.key, sourceKey)
                and (clear or reducing or (order.mailboxRequest == true) == mailbox and order.delivery == delivery) then
                if not current or order.id < current.id then current = order end
                editable[#editable + 1] = order
            end
            if not identity or not order.requestedIdentity or order.requestedIdentity == identity then
                requested = requested + sourceRemaining(order)
            end
        end
    end
    if clear then
        if not current then return nil, "request-nothing-to-clear" end
        local cleared = 0
        for _, order in ipairs(editable) do
            cleared = cleared + order.quantity
            order.status, order.cancelledBy, order.cancelledAt = "cancelled", actor.key, now()
        end
        changed(partition, current.id)
        return {quantity = cleared}
    end

    if reducing then
        local removed = reduceStockRequests(editable, actor, -units)
        if removed == 0 then return nil, "request-nothing-to-clear" end
        changed(partition, current.id)
        local stock = Orders.GetRequestedStock(sourceKey, location, true)
        return {quantity = stock and stock[itemKey] or 0, removed = removed}
    end

    local network = FC.Network
    if not positiveInteger(units) or not network or not network.GetStockRequestLimit then return nil, "invalid-request" end
    if (sourceKey ~= actor.key or location == "warband") and network.CanRequestItem(itemID, bound, true) == false then
        return nil, "item-not-transferable"
    end
    local maximum = network.GetStockRequestLimit(network.Snapshot(), itemID, actor.key, sourceKey, location, now(), identity)
    if maximum < 1 then return nil, "request-stock-unavailable" end
    local available = maximum - requested
    if units > available then
        if not clampToAvailable or available <= 0 then return nil, "request-stock-limit" end
        units = available
    end
    if not current then
        return Orders.Create({kind = "item", itemID = itemID, quantity = units, isBound = bound,
            sourceKey = sourceKey, requesterKey = actor.key, sourceLocation = location, requestedIdentity = identity,
            mailboxRequest = mailbox or nil, delivery = delivery})
    end
    current.quantity = current.quantity + units
    if location == "bags-bank" then
        current.sourceLocation = location
        for _, order in ipairs(editable) do
            if order ~= current then
                current.quantity = current.quantity + order.quantity
                if positiveInteger(order.accountQuantity) then
                    current.accountQuantity = (current.accountQuantity or 0) + order.accountQuantity
                end
                order.status, order.cancelledBy, order.cancelledAt = "cancelled", actor.key, now()
            end
        end
    end
    touchStockHandoff(partition, actor.key)
    changed(partition, current.id)
    return view(current, actor.key, partition)
end

function Orders.GetRequestedMailboxStock(sourceKey, location)
    if location then return Orders.GetRequestedStock(sourceKey, location) or {} end
    local actor, world = context()
    local partition = saved(world)
    local stock = actor and partition and sourceKey and requestedStock(partition, actor.key).stock[sourceKey]
    if not stock then return {} end
    if not stock.all then
        local totals = {}
        for itemID, count in pairs(stock["bags-bank"] or {}) do totals[itemID] = count end
        for itemID, count in pairs(stock.mail or {}) do
            totals[itemID] = (totals[itemID] or 0) + count
        end
        stock.all = totals
    end
    return stock.all
end

function Orders.GetMailboxStockRequestLimit(itemID, sourceKey, location)
    local actor, world, inventory = context()
    local network = FC.Network
    if not actor then return 0, 0, "actor-unavailable" end
    if not positiveInteger(itemID) or not network then return 0, 0, "invalid-request" end
    local data = network.Snapshot()
    local source = inventory.GetActor(sourceKey)
    if sourceKey == actor.key or not Orders.SameWorld(actor, source) then
        return 0, 0, "source-unavailable"
    end
    if network.CanRequestItem(itemID, nil, true) == false then return 0, 0, "item-not-transferable" end
    local partition, stamp = saved(world), now()
    if location then
        if location ~= "bags" and location ~= "bank" and location ~= "mail" then return 0, 0, "invalid-location" end
        local recorded = network.GetStockRequestLimit(data, itemID, actor.key, sourceKey, location, stamp)
        local available = math.max(0, recorded - requestedSourceQuantity(partition, itemID, sourceKey, location))
        return available, nil, recorded < 1 and "request-stock-unavailable" or "request-stock-limit"
    end
    local recordedCarried = network.GetStockRequestLimit(data, itemID, actor.key, sourceKey, "bags-bank", stamp)
    local recordedMail = network.GetStockRequestLimit(data, itemID, actor.key, sourceKey, "mail", stamp)
    local carried = math.max(0, recordedCarried - requestedSourceQuantity(partition, itemID, sourceKey, "bags-bank"))
    local mail = math.max(0, recordedMail - requestedSourceQuantity(partition, itemID, sourceKey, "mail"))
    return carried + mail, carried, recordedCarried + recordedMail < 1 and "request-stock-unavailable" or "request-stock-limit"
end

function Orders.AdjustMailboxStockRequest(itemID, sourceKey, units, clear, delivery, location)
    if clear then
        local carried = Orders.AdjustStockRequest(itemID, sourceKey, "bags-bank", nil, true)
        local mail = Orders.AdjustStockRequest(itemID, sourceKey, "mail", nil, true)
        if not carried and not mail then return nil, "request-nothing-to-clear" end
        return {quantity = (carried and carried.quantity or 0) + (mail and mail.quantity or 0)}
    end
    if not positiveInteger(units) or delivery ~= nil and delivery ~= "storage" then return nil, "invalid-request" end
    local maximum, carried, unavailable = Orders.GetMailboxStockRequestLimit(itemID, sourceKey, location)
    if maximum < 1 then return nil, unavailable end
    if units > maximum then return nil, "request-stock-limit" end
    local options = {delivery = delivery}
    if location then
        local result, reason = Orders.AdjustStockRequest(itemID, sourceKey, location, units, false, nil, options)
        if not result then return nil, reason end
        return {quantity = units}
    end
    local fromCarried = math.min(units, carried)
    if fromCarried > 0 then
        local result, reason = Orders.AdjustStockRequest(itemID, sourceKey, "bags-bank", fromCarried, false, nil, options)
        if not result then return nil, reason end
    end
    if units > fromCarried then
        local result, reason = Orders.AdjustStockRequest(itemID, sourceKey, "mail", units - fromCarried, false, nil, options)
        if not result then
            if fromCarried > 0 then return {quantity = fromCarried} end
            return nil, reason
        end
    end
    return {quantity = units}
end

function Orders.ClearMailboxStorageRequest(itemID, sourceKey, location)
    local actor, world = context()
    if not actor then return nil, "actor-unavailable" end
    if not positiveInteger(itemID) or sourceKey ~= nil and not token(sourceKey) then return nil, "invalid-request" end
    if location == "all" then location = nil end
    if location ~= nil and (not locations[location] or location == "warband") then return nil, "invalid-location" end

    local partition, cleared = saved(world), 0
    for _, order in pairs(partition and partition.orders or {}) do
        if order.delivery == "storage" and order.itemID == itemID and isOpen(order) and not order.chainStopped
            and (not sourceKey or order.sourceKey == sourceKey) and (not location or order.sourceLocation == location)
            and editableStockRequest(order, actor.key, order.sourceKey) then
            cleared = cleared + receiptRemaining(order)
            order.status, order.cancelledBy, order.cancelledAt = "cancelled", actor.key, now()
        end
    end
    if cleared == 0 then return nil, "request-nothing-to-clear" end
    changed(partition)
    return {quantity = cleared}
end

local accountLocations = {bags = true, bank = true, mail = true, warband = true}
local accountAllocationLocations = {"bags-bank", "bank", "mail"}

local noSourceOrders = {}

local function accountOrdersBySource(orders, itemID, sources)
    if type(orders) ~= "table" or getmetatable(orders) ~= nil then return end
    local bySource = {}
    for _, order in pairs(orders) do
        if type(order) == "table" then
            -- Keep the original iteration for dynamic rows and native Warband availability reads.
            if getmetatable(order) ~= nil
                or order.destinationLocation == nil and order.sourceLocation == "warband" then return end
            local sourceKey = order.sourceKey
            if order.itemID == itemID and sources[sourceKey] then
                local rows = bySource[sourceKey]
                if not rows then
                    rows = {}
                    bySource[sourceKey] = rows
                end
                rows[#rows + 1] = order
            end
        end
    end
    return bySource
end

local function accountSources(partition, actor, inventory, itemID, sourceFilter, allocate, identity)
    local network = FC.Network
    local data = network and network.Snapshot and network.Snapshot()
    if not (data and network.TransferSources and network.GetStockRequestLimit) then return {}, 0 end
    local sources, bySource = {}, {}
    local function add(sourceKey, location, amount)
        if not positiveInteger(amount) then return end
        local pools = bySource[sourceKey]
        if not pools then
            pools = {}
            bySource[sourceKey] = pools
            sources[#sources + 1] = sourceKey
        end
        pools[location] = (pools[location] or 0) + amount
    end
    local stamped = now()
    local verified = {}
    local transfers = sourceFilter ~= "warband" and network.TransferSources(data, itemID, actor.key, stamped, nil, identity) or {}
    for _, source in ipairs(transfers) do
        local sourceKey, location = source.characterKey, source.location
        if (not sourceFilter or sourceFilter == location) and token(sourceKey) and sourceKey ~= actor.key then
            if verified[sourceKey] == nil then
                local owner = inventory.GetActor(sourceKey)
                verified[sourceKey] = owner and owner.key == sourceKey and not owner.stockUnverified
                    and not owner.hidden and Orders.SameWorld(actor, owner) or false
            end
            if verified[sourceKey] then
                if characterStock[location] then add(sourceKey, sourceFilter or "bags-bank", source.quantity)
                elseif location == "mail" then add(sourceKey, "mail", source.quantity) end
            end
        end
    end
    for _, location in ipairs({"bank", "mail", "warband"}) do
        if sourceFilter == location or not sourceFilter and location ~= "warband" then
            add(actor.key, location, network.GetStockRequestLimit(data, itemID, actor.key, actor.key, location, stamped, identity))
        end
    end

    local ordersBySource
    if not allocate and sourceFilter ~= "warband" and #sources > 1 and partition then
        ordersBySource = accountOrdersBySource(partition.orders, itemID, bySource)
    end

    local available, groups = 0, allocate and {}
    for _, sourceKey in ipairs(sources) do
        local quantity, pools = 0, bySource[sourceKey]
        local sourceOrders = ordersBySource and (ordersBySource[sourceKey] or noSourceOrders)
        for location, amount in pairs(pools) do
            local free = math.max(0, amount - requestedSourceQuantity(partition, itemID, sourceKey, location, sourceOrders, identity))
            pools[location] = free
            quantity = quantity + free
        end
        available = available + quantity
        if groups then groups[#groups + 1] = {sourceKey = sourceKey, pools = pools, quantity = quantity} end
    end
    if groups then
        table.sort(groups, function(left, right)
            if left.quantity ~= right.quantity then return left.quantity < right.quantity end
            if (left.sourceKey == actor.key) ~= (right.sourceKey == actor.key) then return left.sourceKey == actor.key end
            return left.sourceKey < right.sourceKey
        end)
    end
    return groups, available
end

local function requestedAccountQuantity(partition, actorKey, itemKey, location, includeDirect)
    if not partition then return 0 end
    local requested = requestedStock(partition, actorKey).identities
    local counts = includeDirect and requested.visible or requested.account
    if location then
        local locations = includeDirect and requested.visibleByLocation or requested.accountByLocation
        counts = locations[location]
    end
    return counts and counts[itemKey] or 0
end

function Orders.GetAccountStockRequest(itemID, location, identity)
    local actor, world, inventory = context()
    if not actor or not positiveInteger(itemID) then return 0, 0 end
    local itemKey = Orders.StockRequestKey(itemID, identity)
    if not itemKey then return 0, 0, "invalid-request" end
    if location == "all" then location = nil end
    if location ~= nil and not accountLocations[location] then return 0, 0, "invalid-location" end
    local partition = saved(world)
    local _, available = accountSources(partition, actor, inventory, itemID, location, false, identity)
    return available, requestedAccountQuantity(partition, actor.key, itemKey, location)
end

local function reduceStockInScope(partition, actor, itemID, location, units, includeDirect, sourceKey, identity)
    local scopeQuantity = includeDirect and visibleStockRemaining or accountRemaining
    local candidates = {}
    for _, order in pairs(partition and partition.orders or {}) do
        if type(order) == "table" and not order.chainStopped and order.itemID == itemID and order.requestedIdentity == identity
            and (not location or order.sourceLocation == location) and (not sourceKey or order.sourceKey == sourceKey)
            and editableStockRequest(order, actor.key, order.sourceKey) and scopeQuantity(order) > 0 then
            candidates[#candidates + 1] = order
        end
    end
    local removed = reduceStockRequests(candidates, actor, units, scopeQuantity)
    if removed == 0 then return nil, "request-nothing-to-clear" end
    changed(partition)
    local quantity
    local itemKey = identity or itemID
    if sourceKey then
        local counts = requestedStock(partition, actor.key).identities.visibleByOwner[sourceKey]
        quantity = counts and counts[itemKey] or 0
    else
        quantity = requestedAccountQuantity(partition, actor.key, itemKey, location, includeDirect)
    end
    return {quantity = quantity, removed = removed, cleared = units == math.huge and removed or nil}
end

function Orders.ReduceVisibleCharacterStock(itemID, sourceKey, units, identity)
    local actor, world = context()
    if not actor or not positiveInteger(itemID) or not token(sourceKey) or not Orders.StockRequestKey(itemID, identity)
        or units ~= math.huge and not positiveInteger(units) then return nil, "invalid-request" end
    return reduceStockInScope(saved(world), actor, itemID, nil, units, true, sourceKey, identity)
end

local function accountOrder(partition, actorKey, sourceKey, itemID, location, identity)
    local current
    for _, order in pairs(partition.orders) do
        if isOpen(order) and not order.delivery and order.itemID == itemID and order.sourceLocation == location
            and order.requestedIdentity == identity and order.requesterKey == actorKey and order.sourceKey == sourceKey then
            if editableStockRequest(order, actorKey, sourceKey) then
                if not current or order.id < current.id then current = order end
            elseif actorKey == sourceKey then
                return nil, "linked-request-exists"
            end
        end
    end
    return current
end

function Orders.AdjustAccountStockRequest(itemID, quantity, clear, sourceFilter, clampToAvailable, includeDirect, identity)
    local actor, world, inventory = context()
    if not actor then return nil, "actor-unavailable" end
    local reducing = type(quantity) == "number" and positiveInteger(-quantity)
    local itemKey = Orders.StockRequestKey(itemID, identity)
    if not positiveInteger(itemID) or not itemKey or not (clear or reducing or positiveInteger(quantity)) then return nil, "invalid-request" end
    if sourceFilter == "all" then sourceFilter = nil end
    if sourceFilter ~= nil and not accountLocations[sourceFilter] then return nil, "invalid-location" end
    local partition = saved(world)
    if clear or reducing then
        return reduceStockInScope(partition, actor, itemID, sourceFilter, clear and math.huge or -quantity, includeDirect, nil, identity)
    end
    local groups, available = accountSources(partition, actor, inventory, itemID, sourceFilter, true, identity)
    if available == 0 then return nil, "request-stock-unavailable" end
    if quantity > available then
        if not clampToAvailable then return nil, "request-stock-limit" end
        quantity = available
    end
    local store
    partition, store = saved(world, true)
    if not partition then return nil, "saved-unavailable" end

    local remaining, serial, staged = quantity, tonumber(store.serial) or 0, {}
    local allocationLocations = sourceFilter and {sourceFilter} or accountAllocationLocations
    for _, group in ipairs(groups) do
        for _, location in ipairs(allocationLocations) do
            local amount = math.min(remaining, group.pools[location] or 0)
            if amount > 0 then
                local current, reason = accountOrder(partition, actor.key, group.sourceKey, itemID, location, identity)
                if reason then return nil, reason end
                if current then
                    staged[#staged + 1] = {order = current, amount = amount}
                else
                    serial = serial + 1
                    if not positiveInteger(serial) or partition.orders[serial] then return nil, "saved-unavailable" end
                    local args = {kind = "item", itemID = itemID, quantity = amount, requestedIdentity = identity}
                    local order = newOrder(serial, args, actor, group.sourceKey, location)
                    staged[#staged + 1] = {order = order, amount = amount, isNew = true,
                        observation = localRetrieval(order) and pickupCounts(order, inventory) or nil}
                end
                remaining = remaining - amount
            end
        end
        if remaining == 0 then break end
    end
    if remaining ~= 0 then return nil, "request-stock-limit" end
    for _, change in ipairs(staged) do
        local order = change.order
        if change.isNew then
            partition.orders[order.id] = order
            pickupObservations[order] = change.observation
        else
            order.quantity = order.quantity + change.amount
        end
        order.accountQuantity = (order.accountQuantity or 0) + change.amount
    end
    store.serial = serial
    touchStockHandoff(partition, actor.key)
    changed(partition)
    local orders = {}
    for _, change in ipairs(staged) do orders[#orders + 1] = view(change.order, actor.key, partition) end
    return {quantity = requestedAccountQuantity(partition, actor.key, itemKey, sourceFilter, includeDirect), added = quantity, orders = orders}
end

local function pendingCraftHolds(partition, activeKey, exceptOrderID, add, excluded)
    for _, order in pairs(partition.orders) do
        if order.kind == "craft" and order.status == "requested" and not order.chainStopped
            and (not order.sourceQueueID or order.sourceKey ~= activeKey)
            and order.id ~= exceptOrderID and (order.chainRootID or order.accountCraft)
            and not (excluded and excluded[order]) then
            if order.sourceQueueID and order.queueReservations then
                for itemID, quantity in pairs(order.queueReservations) do add(order.sourceKey, itemID, quantity) end
            else
                for _, item in ipairs(order.ownedStock or {}) do add(order.sourceKey, item.itemID, item.quantity) end
                for _, id in ipairs(order.dependencyIDs or {}) do
                    local dependency = partition.orders[id]
                    if dependency and dependency.requesterKey == order.sourceKey and positiveInteger(dependency.receivedQuantity) then
                        add(order.sourceKey, dependency.itemID, dependency.receivedQuantity)
                    end
                end
            end
        end
    end
end

local function suppliesCraft(partition, order, actor)
    if order.kind ~= "item" and order.kind ~= "craft" then return false end
    local parent = order.parentOrderID and partition.orders[order.parentOrderID]
    if parent and parent.kind == "craft" then return true end
    local queue = FC.Queue
    local job = order.linkedJobID and order.requesterKey == actor.key and queue and queue.GetJob
        and queue.GetJob(order.linkedJobID)
    local requirement = job and job.requirements and job.requirements[order.linkedRequirementID]
    return job and (job.rootRecipeId or job.outputKind == "enchant") and requirement
        and requirement.itemID == order.itemID and next(requirement.consumers or {}) ~= nil
end

function Orders.GetSupplyReservations(oldJob, craftOnly)
    local actor, world, inventory = context()
    local partition, _, qualified = saved(world)
    local reserved = {}
    local stockKey = FC.Network and FC.Network.SupplyStockKey
    if not (partition and stockKey) then return reserved, qualified == true and stockKey ~= nil end
    local excluded = oldJob and replacementMembers(oldJob, actor, world, inventory, partition)
    for _, order in pairs(partition.orders) do
        local heldByQueue = (order.chainRootID or order.accountCraft or order.parcelGroupID) and order.sourceKey == actor.key
            and order.sourceLocation == "bags"
        if isOpen(order) and not order.chainStopped and not heldByQueue and not (excluded and excluded[order])
            and (not craftOnly or suppliesCraft(partition, order, actor)) then
            local remaining = heldSourceQuantity(order)
            if remaining > 0 then
                local key = stockKey(order.sourceKey, order.sourceLocation, order.itemID)
                local addReservation = FC.Network.AddSupplyReservation
                if addReservation then addReservation(reserved, key, remaining, order.requestedIdentity)
                else reserved[key] = (reserved[key] or 0) + remaining end
            end
        end
    end
    pendingCraftHolds(partition, actor.key, nil, function(key, itemID, quantity)
        if key ~= actor.key then
            local slot = stockKey(key, "bags", itemID)
            reserved[slot] = (reserved[slot] or 0) + quantity
        end
    end, excluded)
    return reserved, true
end

local function carriedSupplyHold(order, actorKey)
    if (order.chainRootID or order.accountCraft or order.parcelGroupID) and isOpen(order) and not order.chainStopped
        and order.sourceKey == actorKey and order.sourceLocation == "bags" then return heldSourceQuantity(order) end
    return 0
end

function Orders.GetCarriedSupplyHolds(exceptOrderID, craftOnly)
    local actor, world = context()
    local partition = saved(world)
    local held = {}
    for _, order in pairs(partition and partition.orders or {}) do
        if order.id ~= exceptOrderID and (not craftOnly or suppliesCraft(partition, order, actor)) then
            local quantity = carriedSupplyHold(order, actor.key)
            if quantity > 0 then
                local key = tostring(order.itemID)
                held[key] = (held[key] or 0) + quantity
            end
        end
    end
    if partition then
        pendingCraftHolds(partition, actor.key, exceptOrderID, function(key, itemID, quantity)
            if key == actor.key then
                local item = tostring(itemID)
                held[item] = (held[item] or 0) + quantity
            end
        end)
    end
    return held
end

function Orders.GetLinkedSupply(jobID, requirementID, recipientKey)
    local actor, world, inventory = context()
    local partition = saved(world)
    local rows = {}
    if not partition then return rows end
    recipientKey = recipientKey or actor.key
    if recipientKey ~= actor.key then
        local recipient = inventory.GetActor(recipientKey)
        if not recipient or recipient.key ~= recipientKey or world ~= scope(recipient) then return rows end
    end
    for _, order in pairs(partition.orders) do
        -- Warband availability can call the current inventory provider. Keep
        -- that check ahead of the identity test for those rows.
        local warband = order.sourceLocation == "warband"
        if warband or order.requesterKey == recipientKey and order.linkedJobID == jobID
            and order.linkedRequirementID == requirementID then
            local mail = order.mail
            local inTransit = hasUnsettledShipment(order) and not mail.returnedAt and (mail.sentAt or mail.envelopeObservedAt)
            if isOpen(order) and (not order.chainStopped or inTransit)
                and (not warband or order.requesterKey == recipientKey and order.linkedJobID == jobID
                    and order.linkedRequirementID == requirementID) then
                local row = view(order, actor.key, partition)
                row.pendingSupplyQuantity = order.chainStopped and mail.quantity or math.max(0, order.quantity - (order.receivedQuantity or 0))
                rows[#rows + 1] = row
            end
        end
    end
    table.sort(rows, function(left, right) return left.id < right.id end)
    return rows
end

local function activeCraftPurchase(partition, id)
    local order = partition and partition.orders[id]
    local parent = order and partition.orders[order.parentOrderID]
    local root = order and partition.orders[order.chainRootID]
    if order and order.kind == "purchase" and order.status == "requested" and not order.chainStopped
        and parent and parent.status == "requested" and not parent.chainStopped
        and root and root.status == "requested" and not root.chainStopped then return order end
end

function Orders.HasActiveStockpilePurchaseDelivery(itemID, identity)
    if not identity then return false end
    local actor, world = context()
    local partition = actor and saved(world)
    for _, order in pairs(partition and partition.orders or {}) do
        if order.stockpilePurchase and order.itemID == itemID and order.requestedIdentity == identity
            and isOpen(order) and not order.chainStopped then return true end
    end
    return false
end

function Orders.GetStockpileCraftFill(itemID, identity)
    local actor, world = context()
    local partition = actor and saved(world)
    local active
    for _, order in pairs(partition and partition.orders or {}) do
        if order.stockpileFillPolicy and order.itemID == itemID and isOpen(order) and not order.chainStopped
            and (not identity or order.requestedIdentity == identity) and (not active or order.id < active.id) then
            active = order
        end
    end
    if not active then return end
    local produced = active.status ~= "requested" and active.quantity or active.observedOutputQuantity or 0
    return {id = active.id, quantity = active.quantity, outstanding = math.max(0, active.quantity - produced),
        status = active.status, sourceKey = active.sourceKey, destinationKey = active.requesterKey}
end

function Orders.GetCraftPurchases()
    local actor, world = context()
    local partition = saved(world)
    local rows, stockpileDeliveries = {}, {}
    for id, order in pairs(partition and partition.orders or {}) do
        if order.kind == "purchase" then
            local rootID = order.chainRootID
            local root = partition.orders[rootID]
            local policy = root and root.stockpileFillPolicy
            if policy and root.status == "requested" and not root.chainStopped
                and positiveInteger(order.receivedQuantity) then
                local delivered = stockpileDeliveries[rootID]
                if not delivered then
                    delivered = {}
                    stockpileDeliveries[rootID] = delivered
                end
                delivered[id] = order.receivedQuantity
            end
            if activeCraftPurchase(partition, id) then
                local row = view(order, actor.key, partition)
                row.stockpileFillPolicy = policy
                row.stockpileFillQuantity = policy and root.quantity
                rows[#rows + 1] = row
            end
        end
    end
    table.sort(rows, function(left, right) return left.id < right.id end)
    return rows, stockpileDeliveries
end

function Orders.GetLinkedCraftPurchase(id)
    local rows = {}
    if not positiveInteger(id) then return rows end
    local actor, world = context()
    local partition = saved(world)
    for _, order in pairs(partition and partition.orders or {}) do
        if isOpen(order) and not order.chainStopped and order.purchaseOrderID == id then
            local row = view(order, actor.key, partition)
            row.pendingSupplyQuantity = receiptRemaining(order)
            rows[#rows + 1] = row
        end
    end
    return rows
end

local function unpaidCraftPurchase(order, partition)
    local remaining = receiptRemaining(order)
    for _, transfer in pairs(partition.orders) do
        if transfer.purchaseOrderID == order.id and isOpen(transfer) and not transfer.chainStopped then
            remaining = remaining - receiptRemaining(transfer)
        end
    end
    return remaining
end

function Orders.IsCollectingProcurement(itemID)
    if not next(mailOperations) then return false end
    local actor = context()
    if not actor then return false end
    for mail, operation in pairs(mailOperations) do
        if type(operation) == "table" and mail.itemID == itemID and operation.actorKey == actor.key then
            local member = operation.byID and operation.byID[mail.id]
            if not operation.returned and (operation.procurement or member and member.procurementReceiptID) then return true end
        end
    end
    return false
end

local function sourceJob(order)
    local queue = FC.Queue
    if not queue then return end
    if order.sourceQueueID and queue.GetJob then
        local job = queue.GetJob(order.sourceQueueID)
        if job and job.goal and job.goal.networkOrderID == order.id then
            if (order.chainRootID or order.accountCraft) and job.status == "replaced" and job.replacement then
                local replacement = queue.GetJob(job.replacement)
                if replacement and replacement.goal and replacement.goal.networkOrderID == order.id then return replacement end
            end
            return job
        end
        if not order.chainRootID and not order.accountCraft then return end
    end
    if queue.GetJobs then
        for _, job in ipairs(queue.GetJobs()) do
            if job.goal and job.goal.networkOrderID == order.id then return job end
        end
    end
end

function Orders.CanReviewCraftYield(job)
    local goal = job and job.goal
    if not (goal and goal.networkOrderID) then return false end
    local actor, world = context()
    local partition = actor and saved(world)
    local order = partition and partition.orders[goal.networkOrderID]
    return order and order.accountCraft == true and order.kind == "craft" and order.status == "requested"
        and order.sourceKey == actor.key and order.sourceQueueID == job.id and sourceJob(order) == job
        and order.itemID == job.rootItemID and order.recipeId == job.rootRecipeId
        and order.requestedCasts == goal.requestedCasts and job.summary and order.quantity == job.summary.requested
        and not (order.chainStopped or order.chainRootID or order.parentOrderID or order.linkedJobID
            or order.dependencyIDs or order.deliveryIDs or order.mail or order.cooldownGroup or order.cooldownDeferred)
        and (order.observedCraftCasts or 0) == 0 and (order.observedOutputQuantity or 0) == 0
end

local function linkedSupplyCraft(job)
    local goal = job and job.goal
    if not (goal and goal.networkOrderID and not goal.requestedCasts
        and FC.state and job.characterKey == FC.state.characterKey and job.build == tostring(FC.state.build)) then return end
    local actor, world = context()
    local partition = actor and saved(world)
    local order = partition and partition.orders[goal.networkOrderID]
    if not (isOpen(order) and order.kind == "craft" and order.status == "requested" and not order.chainStopped
        and order.sourceKey == actor.key and not order.requestedCasts
        and order.sourceQueueID and (order.sourceQueueID == job.id or sourceJob(order) == job)
        and job.rootRecipeId == order.recipeId and job.rootItemID == order.itemID
        and positiveInteger(order.quantity) and order.quantity == goal.quantity) then return end
    if workbenchSupplyRoot(order) then return order end
    local parent = order.parentOrderID and partition.orders[order.parentOrderID]
    if not (isOpen(parent) and parent.kind == "craft" and not parent.chainStopped
        and parent.sourceKey == order.requesterKey and (parent.chainRootID or parent.id) == order.chainRootID) then return end
    for _, id in ipairs(parent.dependencyIDs or {}) do
        if id == order.id then return order end
    end
end

function Orders.GetLinkedSupplyCraftPolicy(job)
    local order = linkedSupplyCraft(job)
    return order and order.bonusPolicy
end

function Orders.GetAdaptiveSupplyTarget(job)
    local order = linkedSupplyCraft(job)
    if order and order.bonusPolicy == "adaptive" and job.goal.bonusPolicy == "adaptive" then return order.quantity end
end

local function applyPendingSupplyPolicy(order, job, queue)
    local pending = order.pendingBonusPolicy
    if not pending or not queue.ApplyLinkedSupplyBonusPolicy then return false end
    local previous = order.bonusPolicy
    order.bonusPolicy = pending
    if queue.ApplyLinkedSupplyBonusPolicy(job, pending) then
        order.pendingBonusPolicy = nil
        return true
    end
    order.bonusPolicy = previous
    return false
end

local function sourceRecipe(order)
    local catalog = FC.Catalog
    local recipe = catalog and catalog.Get and catalog.Get(order.recipeId)
    if recipe and recipe.learned == true and recipe.outputKind == "item" and recipe.outputItemID == order.itemID
        and FC.state and recipe.characterKey == FC.state.characterKey then return recipe end
end

function Orders.CastsToItems(recipe, casts)
    local maximum = FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000
    if not positiveInteger(casts) or casts > math.min(maximum, 9999) or type(recipe) ~= "table"
        or recipe.completeness ~= "complete" or recipe.stale or recipe.nativePreview
        or type(recipe.outputProfile) == "table" and recipe.outputProfile.skillOutput
        or not positiveInteger(recipe.yield) then return end
    local quantity = recipe.yield * casts
    if quantity <= maximum then return quantity end
end

local function retailAccountCraft(order)
    return order.kind == "craft" and order.accountCraft and not order.sourceQueueID and FC.enchantingTarget == "retail"
end

local function manualAccountCraft(order, recipe)
    if not retailAccountCraft(order) then return false end
    if not FC.Queue then return true end
    recipe = recipe or sourceRecipe(order)
    local locale = FC.L and FC.L.catalog
    return recipe and recipe.completeness == "partial" and recipe.nativePreview
        and locale and recipe.blocker == locale.qualityVariant
end

local function pendingLocalCraft(order, actor)
    return availableOrder(order) and order.kind == "craft" and order.accountCraft
        and order.status == "requested" and order.sourceKey == actor.key
        and not order.chainStopped and not order.cooldownDeferred and not manualAccountCraft(order)
end

function Orders.GetPendingCraftGroup(id)
    local actor, world = context()
    local partition = saved(world)
    local rows = {}
    local lead = partition and id and partition.orders[id]
    if not pendingLocalCraft(lead, actor) then return rows end
    for _, order in pairs(partition.orders) do
        if order.itemID == lead.itemID and order.recipeId == lead.recipeId and pendingLocalCraft(order, actor) then
            local job = sourceJob(order)
            rows[#rows + 1] = {id = order.id, sourceQueueID = job and job.id or order.sourceQueueID}
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
end

local function syncCraftReservations(order, job)
    local reserved = {}
    for _, counts in ipairs({job.reservations or {}, job.producedReservations or {}}) do
        for key, quantity in pairs(counts) do
            local itemID = tonumber(key)
            if positiveInteger(itemID) and positiveInteger(quantity) then
                reserved[itemID] = (reserved[itemID] or 0) + quantity
            end
        end
    end
    local previous = order.queueReservations
    local changed = not previous
    for key, quantity in pairs(previous or {}) do
        if reserved[key] ~= quantity then changed = true; break end
    end
    if not changed then
        for key, quantity in pairs(reserved) do
            if previous[key] ~= quantity then changed = true; break end
        end
    end
    if changed then order.queueReservations = reserved end
    return changed
end

local function attachCraftJob(order, job)
    if order.requestedCasts and job.goal.requestedCasts == order.requestedCasts
        and job.summary and positiveInteger(job.summary.requested) then
        order.quantity = job.summary.requested
    end
    order.sourceQueueID = job.id
    syncCraftReservations(order, job)
end

function Orders.GetReceivedCraftStock(id)
    local actor, world = context()
    local partition = actor and saved(world)
    local order = partition and partition.orders[id]
    if not isOpen(order) or order.kind ~= "craft" or order.status ~= "requested"
        or order.sourceKey ~= actor.key or order.chainStopped or not order.dependencyIDs then return end
    local items, seen = {}, {}
    for _, dependencyID in ipairs(order.dependencyIDs) do
        local dependency = partition.orders[dependencyID]
        if dependency and not seen[dependencyID] and dependency.kind == "item" and dependency.status == "complete"
            and dependency.parentOrderID == order.id and dependency.chainRootID == (order.chainRootID or order.id)
            and dependency.requesterKey == actor.key and not dependency.chainStopped
            and positiveInteger(dependency.itemID) and positiveInteger(dependency.verifiedCarriedReceipt)
            and dependency.verifiedCarriedReceipt == dependency.receivedQuantity
            and dependency.receivedQuantity == dependency.quantity
            and Orders.StockRequestKey(dependency.itemID, dependency.requestedIdentity) == dependency.requestedIdentity
            and dependency.requestedIdentity then
            local byIdentity = items[dependency.itemID] or {}
            local identity = dependency.requestedIdentity
            byIdentity[identity] = (byIdentity[identity] or 0) + dependency.verifiedCarriedReceipt
            items[dependency.itemID], seen[dependencyID] = byIdentity, true
        end
    end
    return next(items) and items or nil
end

function Orders.QueueCraft(id)
    local actor, world = context()
    local partition = saved(world)
    local order = partition and partition.orders[id]
    if not isOpen(order) or order.kind ~= "craft" or order.status ~= "requested" or actor.key ~= order.sourceKey
        or order.chainStopped then
        return nil, "invalid-transition"
    end
    if order.cooldownDeferred then return nil, "source-queue-pending" end
    if not dependenciesComplete(order, partition) then return nil, "source-queue-pending" end
    if queueing[id] then return nil, "source-queue-busy" end
    local queue, logistics, catalog = FC.Queue, FC.Logistics, FC.Catalog
    local existing = sourceJob(order)
    if existing and existing.id == order.sourceQueueID then return view(order, actor.key, partition) end
    if order.sourceQueueID and not existing then return nil, "source-queue-unavailable" end
    if not existing then
        if not queue then return nil, "manual-craft" end
        if not (FC.state and FC.state.ready and queue.Accept and logistics and logistics.Preview
            and catalog and catalog.Get) then return nil, "source-queue-unavailable" end
        local function preview()
            local recipe = sourceRecipe(order)
            if not recipe then return nil, "source-recipe-unavailable" end
            local casts = order.requestedCasts
            local quantity = order.quantity
            if casts then
                quantity = Orders.CastsToItems(recipe, casts)
                if not quantity then return nil, "source-recipe-unavailable" end
            end
            local cooldown = order.accountCraft and recipe.constraints and recipe.constraints.cooldownUntil
            local clock = cooldown and now()
            if positiveInteger(cooldown) and cooldown > clock then
                wakeCraftOrders(cooldown, clock)
                return nil, FC.L and FC.L.clients and FC.L.clients.cooldown or "source-queue-pending"
            end
            if manualAccountCraft(order, recipe) then return nil, "manual-craft" end
            local plan, context = logistics.Preview({recipeId = order.recipeId, quantity = quantity,
                requestedCasts = casts, bonusPolicy = order.bonusPolicy,
                networkOrderID = order.id,
                intent = "additional", inspectUnavailable = true, deferRecipeRequirements = true,
                disableNetworkSupply = order.chainRootID ~= nil, preferAccountStock = order.accountCraft,
                choices = craftSourceChoices(order.supplyChoices)})
            if not plan or plan.status == "blocked" then return nil, plan and plan.blocker or context end
            if plan.rootRecipeId ~= order.recipeId or plan.rootItemID ~= order.itemID or not plan.summary
                or plan.summary.requested ~= quantity or casts and plan.summary.executions ~= casts
                or not plan.goal or plan.goal.intent ~= "additional" then
                return nil, "source-recipe-unavailable"
            end
            local linked = {}
            for key, value in pairs(plan) do linked[key] = value end
            linked.goal = clone(plan.goal)
            linked.goal.networkOrderID = order.id
            linked.goal.bonusPolicy = order.bonusPolicy
            return linked, context
        end

        local plan, reason = preview()
        if not plan then return nil, reason or "source-queue-unavailable" end
        queueing[id] = true
        local ok, job, problem = pcall(queue.Accept, plan, preview)
        queueing[id] = nil
        if not ok then
            if geterrorhandler then geterrorhandler()(job) end
            return nil, "source-queue-unavailable"
        end
        if not job then return nil, problem or "source-queue-unavailable" end
        existing = job
    end
    attachCraftJob(order, existing)
    changed(partition, id)
    return view(order, actor.key, partition)
end

local function stopSupplyRoot(partition, rootID)
    local dirty
    local root = partition.orders[rootID]
    if root and root.accountCraft then dirty = stopSupplyOrder(root) end
    for _, order in pairs(partition.orders) do
        if order.chainRootID == rootID or order.parcelGroupID == rootID then dirty = stopSupplyOrder(order) or dirty end
    end
    return dirty
end

function Orders.StopQueuedCraftSupply(ownerKey, build, jobID, sourceOrderID)
    local _, world = context()
    local partition = saved(world)
    if not partition then return end
    local roots, dirty = {}, nil
    local function stop(order)
        local rootID = order.chainRootID or order.parcelGroupID or order.dependencyIDs and order.id
        if rootID then roots[rootID] = true
        else dirty = stopSupplyOrder(order) or dirty end
    end
    for _, order in pairs(partition.orders) do
        if order.requesterKey == ownerKey and order.linkedJobID == jobID
            and tostring(order.procurementBuild or order.interface) == build then
            stop(order)
        end
    end
    local source = sourceOrderID and partition.orders[sourceOrderID]
    if source and source.kind == "craft" and source.sourceKey == ownerKey and tostring(source.interface) == build
        and (source.sourceQueueID == jobID or not source.sourceQueueID) then
        stop(source)
    end
    for root in pairs(roots) do dirty = stopSupplyRoot(partition, root) or dirty end
    if dirty then changed(partition) end
end

local function observedCraftOutput(order, job)
    if not (job and job.goal and job.goal.networkOrderID == order.id
        and job.rootRecipeId == order.recipeId and job.rootItemID == order.itemID
        and FC.state and job.characterKey == FC.state.characterKey) then return 0 end
    local produced, completed, remaining = 0, 0, 0
    local foundRoot, incompleteCasts
    for _, task in ipairs(job.tasks or {}) do
        if task.recipeId == order.recipeId and task.outputItemID == order.itemID then
            foundRoot = true
            local done, left = task.completedExecutions, task.remainingExecutions
            if (not task.actorKey or task.actorKey == job.characterKey)
                and (done == 0 or positiveInteger(done)) and (left == 0 or positiveInteger(left))
                and done + left == task.executions then
                completed, remaining = completed + done, remaining + left
            else
                incompleteCasts = true
            end
            if positiveInteger(done) and positiveInteger(task.yield) then
                local quantity = done * task.yield
                local receipt = task.adaptiveSupplyReceipt
                if (order.parentOrderID or workbenchSupplyRoot(order)) and order.bonusPolicy == "adaptive" and not order.requestedCasts
                    and type(receipt) == "table" and receipt.orderID == order.id
                    and receipt.casts == done and positiveInteger(receipt.quantity) and receipt.quantity <= order.quantity then
                    quantity = math.max(quantity, receipt.quantity)
                end
                produced = produced + math.max(0, quantity - (task.fulfilledFromCarried or 0))
            end
        end
    end
    if not foundRoot or incompleteCasts then return math.min(order.quantity, produced) end
    return math.min(order.quantity, produced), completed, remaining
end

local function noteCooldownCraftProgress(order, completed, remaining)
    local previous = order.observedCraftCasts
    if completed == nil or previous and completed < previous
        or completed == previous and remaining == order.remainingCraftCasts then return false end
    order.observedCraftCasts, order.remainingCraftCasts = completed, remaining
    if completed > 0 and (previous and completed > previous or not (order.cooldownConsumedAt or order.readyAt)) then
        order.cooldownConsumedAt = now()
    end
    return true
end

local function craftReceipt(order, job)
    if not job or job.status ~= "complete" then return end
    local produced, completed, remaining = observedCraftOutput(order, job)
    if produced < order.quantity then return end
    noteCooldownCraftProgress(order, completed, remaining)
    return {sourceQueueID = job.id, itemID = order.itemID, recipeId = order.recipeId, quantity = order.quantity}
end

local function observedRecipe(itemID, recipeId, sourceKey)
    local recipes = FC.NetworkRecipes
    local catalog = recipes and recipes.Snapshot and recipes.Snapshot()
    for _, recipe in ipairs(catalog and catalog.byItem and catalog.byItem[itemID] or {}) do
        if recipe.characterKey == sourceKey and matchesObservedRecipe(recipe, recipeId) then return recipe end
    end
end

local function update(id, status, queuedSource)
    local actor, world, inventory = context()
    local partition = saved(world)
    local order = partition and partition.orders[id]
    if not isOpen(order) then return nil, "order-unavailable" end
    if queuedSource and (order.sourceKey ~= queuedSource or order.kind ~= "craft"
        or order.status ~= "requested" or order.chainStopped) then return nil, "order-unavailable" end
    if localRetrieval(order) and status ~= "cancelled" then return nil, "invalid-transition" end
    if queueing[id] then return nil, "source-queue-busy" end
    if (order.chainRootID or order.accountCraft or order.parcelGroupID or order.requestedIdentity)
        and (status == "sent" or status == "complete") then
        return nil, "mail-tracked"
    end
    if order.mail and (status == "sent" or status == "complete" or status == "cancelled"
        and not settledMail[order.mail.state]) then return nil, "mail-tracked" end
    if status == "ready" and order.status == "requested" and actor.key == order.sourceKey then
        if order.cooldownDeferred then return nil, "source-queue-pending" end
        local job = order.kind == "craft" and (order.sourceQueueID or order.accountCraft) and sourceJob(order)
        if (order.sourceQueueID or job) and (not job or job.status ~= "complete") then return nil, "source-queue-pending" end
        if (order.chainRootID or order.accountCraft) and order.kind == "craft"
            and (order.chainStopped or not dependenciesComplete(order, partition)) then return nil, "source-queue-pending" end
        if not job and manualAccountCraft(order) then
            if not observedRecipe(order.itemID, order.recipeId, order.sourceKey) then
                return nil, "source-recipe-unavailable"
            end
            local count = inventory.GetRequestCarriedCount
            local carried = count and count(order)
            local held = Orders.GetCarriedSupplyHolds(order.id)[tostring(order.itemID)] or 0
            if not positiveInteger(carried) or carried < order.quantity + held then return nil, "inventory-unavailable" end
            order.observedOutputQuantity = order.quantity
            order.cooldownConsumedAt = order.cooldownGroup and now() or nil
        elseif (order.chainRootID or order.accountCraft) and order.kind == "craft" then
            local receipt = craftReceipt(order, job)
            if not receipt then return nil, "source-queue-pending" end
            order.craftReceipt = receipt
            order.sourceQueueID = receipt.sourceQueueID
        end
        order.readyAt = now()
        if order.accountCraft and order.sourceKey == order.requesterKey then
            order.receivedQuantity, order.completedAt, status = order.quantity, order.readyAt, "complete"
        end
    elseif status == "sent" and order.status == "ready" and actor.key == order.sourceKey then
        order.sentAt = now()
    elseif status == "complete" and order.status == "sent" and actor.key == order.requesterKey then
        -- Explicit acknowledgement only. This does not reconcile mail or
        -- credit a linked queue requirement, which needs its own bag receipt.
        order.completedAt = now()
    elseif status == "cancelled" and (queuedSource or actor.key == order.requesterKey or actor.key == order.sourceKey) then
        order.cancelledAt, order.cancelledBy = now(), actor.key
    else
        return nil, "invalid-transition"
    end
    order.status = status
    if status == "cancelled" and (order.chainRootID or order.parcelGroupID or order.accountCraft and order.dependencyIDs) then
        stopSupplyRoot(partition, order.chainRootID or order.parcelGroupID or order.id)
    end
    changed(partition, id)
    return view(order, actor.key, partition)
end

function Orders.MarkReady(id) return update(id, "ready") end
function Orders.MarkSent(id) return update(id, "sent") end
function Orders.Complete(id) return update(id, "complete") end
function Orders.Cancel(id) return update(id, "cancelled") end

function Orders.CancelQueuedCraft(id, sourceKey)
    if not token(sourceKey) then return nil, "source-unavailable" end
    return update(id, "cancelled", sourceKey)
end

local storageRequestsCache
local function localStorageRequests(partition, actorKey)
    local cached = storageRequestsCache
    if cached and cached.partition == partition and cached.orders == partition.orders
        and cached.revision == partition.revision and cached.actorKey == actorKey then return cached.requests end
    local requests = {}
    for _, order in pairs(partition.orders) do
        if type(order) == "table" and order.sourceKey == actorKey and localRetrieval(order) then
            requests[#requests + 1] = order
        end
    end
    storageRequestsCache = {partition = partition, orders = partition.orders, revision = partition.revision,
        actorKey = actorKey, requests = requests}
    return requests
end

function Orders.ReconcileStorageRequests(location)
    if orderStoreAbsent() then return end
    local actor, world, inventory = context()
    local partition = saved(world)
    if not actor or not partition or not (inventory.GetLocalPickupCount or inventory.GetLiveLocationCount) then return end
    local requests = localStorageRequests(partition, actor.key)
    if #requests == 0 then return end
    -- Storage availability can change between inventory publications without an order edit.
    local selected, mailOrders, exactMail = {}, 0, false
    local function requestKey(order)
        return order.sourceLocation .. "/" .. tostring(order.requestedIdentity or order.itemID)
    end
    for _, order in ipairs(requests) do
        if isOpen(order) and (not location or order.sourceLocation == location) then
            local key = requestKey(order)
            local earlier = selected[key]
            if not earlier or earlier.id > order.id then
                if not earlier and order.sourceLocation == "mail" then
                    mailOrders = mailOrders + 1
                    exactMail = exactMail or order.requestedIdentity ~= nil
                end
                selected[key] = order
            end
        end
    end
    local mailCounts, mailVariants, credited
    if mailOrders > 1 and inventory.GetLocalMailCounts then
        mailCounts, mailVariants = inventory.GetLocalMailCounts(actor.key, exactMail)
        mailCounts = mailCounts or false
    end
    local exactMoved, observed, winners = {}, {}, {}
    local function reconcile(order)
        local before, current = pickupObservations[order], pickupCounts(order, inventory, mailCounts, mailVariants)
        if not before or not current then
            pickupObservations[order] = current
            return
        end
        local pool = order.sourceLocation .. "/" .. order.itemID
        local sourceGain, carriedGain = before.source - current.source, current.bags - before.bags
        local already = order.requestedIdentity == nil and (exactMoved[pool] or 0) or 0
        local received = order.receivedQuantity or 0
        local moved = math.min(sourceGain - already, carriedGain - already, order.quantity - received)
        if already > 0 or moved > 0 then
            local accounted = math.max(0, moved) + already
            before.source = before.source - math.min(math.max(0, sourceGain), accounted)
            before.bags = before.bags + math.min(math.max(0, carriedGain), accounted)
        elseif current.source > before.source or current.bags < before.bags then
            pickupObservations[order] = current
        end
        if moved <= 0 then return end
        order.receivedQuantity = received + moved
        if order.parentOrderID and order.requestedIdentity then
            order.verifiedCarriedReceipt = (order.verifiedCarriedReceipt or 0) + moved
        end
        if order.receivedQuantity >= order.quantity then order.status, order.completedAt = "complete", now() end
        if order.requestedIdentity then exactMoved[pool] = (exactMoved[pool] or 0) + moved end
        observed[requestKey(order)], winners[order] = current, true
        local queue = FC.Queue
        local job = order.linkedJobID and queue and queue.GetJob and queue.GetJob(order.linkedJobID)
        local requirement = job and job.requirements and job.requirements[order.linkedRequirementID]
        if requirement and requirement.itemID == order.itemID and FC.state
            and job.characterKey == FC.state.characterKey and queue.CreditAcquisition then
            local bags = order.requestedIdentity
                and (inventory.GetLocalPickupCount or inventory.GetLiveLocationCount)(actor.key, "bags", order.itemID)
                or current.bags
            if bags then queue.CreditAcquisition(job, order.linkedRequirementID, moved, bags, true) end
        end
        credited = true
    end
    -- Exact requests own their observed movement first. Legacy requests see only
    -- the remaining item-ID movement, even when both were saved before pickup.
    for _, order in pairs(selected) do if order.requestedIdentity then reconcile(order) end end
    for _, order in pairs(selected) do if not order.requestedIdentity then reconcile(order) end end
    if credited then
        for _, order in ipairs(requests) do
            local current = not winners[order] and observed[requestKey(order)]
            if current then pickupObservations[order] = {source = current.source, bags = current.bags} end
        end
    end
    if credited then changed(partition) end
end

function Orders.ReconcileWarbandRequests() Orders.ReconcileStorageRequests("warband") end

local reconcilingSupply
local function reconcileSupplyPass()
    if Orders.ReconcileCooldowns then Orders.ReconcileCooldowns() end
    if orderStoreAbsent() then return end
    local actor, world, inventory = context()
    local partition, store = saved(world)
    local queue = FC.Queue
    if not (partition and queue and queue.GetJob) then return end
    local roots, crafts, stoppedCrafts, unplanned, sent = {}, {}, {}, {}, {}
    for _, order in pairs(partition.orders) do
        if isOpen(order) and order.sourceKey == actor.key and order.status == "sent" then sent[#sent + 1] = order end
        if order.chainRootID then
            if isOpen(order) and not order.chainStopped then
                if order.chainRootID == order.id and order.requesterKey == actor.key and not order.stockpilePurchase then
                    roots[#roots + 1] = order
                end
                if order.kind == "craft" and order.status == "requested" and order.sourceKey == actor.key then
                    crafts[#crafts + 1] = order
                end
            elseif order.sourceKey == actor.key and order.kind == "craft" and order.sourceQueueID
                and (order.chainStopped or order.status == "cancelled") then
                stoppedCrafts[#stoppedCrafts + 1] = order
            end
        elseif order.accountCraft then
            if order.status == "requested" and not order.cooldownDeferred then
                if order.sourceKey == actor.key then crafts[#crafts + 1] = order end
                if not order.dependencyIDs and not order.ownedStock and not order.sourceQueueID then
                    unplanned[#unplanned + 1] = order
                end
            elseif order.sourceKey == actor.key and order.status == "cancelled" and order.sourceQueueID then
                stoppedCrafts[#stoppedCrafts + 1] = order
            end
        end
    end
    table.sort(unplanned, function(a, b) return a.id < b.id end)
    local planned
    table.sort(sent, function(a, b) return a.id < b.id end)
    for _, order in ipairs(sent) do
        if splitSentMaterial(order, partition, store, inventory, world) then planned = true end
    end
    for _, order in ipairs(unplanned) do
        if (order.sourceKey ~= actor.key or not sourceJob(order))
            and stageAccountCraftSupply(order, actor, inventory, world, partition, store) then planned = true end
    end
    if planned then changed(partition) end
    local stopped, revisedPolicies = nil, {}
    for _, order in ipairs(roots) do
        local job = queue.GetJob(order.linkedJobID)
        local requirement = job and job.requirements and job.requirements[order.linkedRequirementID]
        local remaining = requirement and (queue.AcquisitionRemaining and queue.AcquisitionRemaining(job, requirement)
            or requirement.remaining or requirement.quantity or 0)
        if not job or job.status == "cancelled" or job.status == "replaced" or job.status == "invalidated"
            or job.status == "complete" or queue.IsClearing and queue.IsClearing(job)
            or not remaining or remaining <= 0
            or order.procurementReceiptID and (requirement.itemID ~= order.itemID
                or order.procurementBuild and tostring(job.build) ~= order.procurementBuild) then
            stopped = stopSupplyRoot(partition, order.id) or stopped
        elseif workbenchSupplyRoot(order) and job.networkSupplyCommitted
            and job.networkSupplyCommitted[order.linkedRequirementID] == order.supplySignature then
            local policy = workbenchBonusPolicy(job)
            if order.workbenchBonusPolicy ~= policy then
                order.workbenchBonusPolicy = policy
                revisedPolicies[order.id] = policy
            end
        end
    end
    if next(revisedPolicies) then
        for _, order in pairs(partition.orders) do
            local policy = revisedPolicies[order.chainRootID]
            if policy and order.kind == "craft" and order.status == "requested" and not order.chainStopped then
                if order.sourceQueueID then
                    order.pendingBonusPolicy = order.bonusPolicy ~= policy and policy or nil
                else
                    order.bonusPolicy, order.pendingBonusPolicy = policy, nil
                end
            end
        end
    end
    if stopped or next(revisedPolicies) then changed(partition) end
    if queue.Clear or queue.Cancel then
        for _, order in ipairs(stoppedCrafts) do
            local job = sourceJob(order)
            if job and job.status ~= "complete" and job.status ~= "cancelled" and job.status ~= "replaced" then
                if queue.Clear then queue.Clear({job}) else queue.Cancel(job.id) end
            end
        end
    end
    table.sort(crafts, function(left, right) return left.id < right.id end)
    for _, order in ipairs(crafts) do
        if not order.chainStopped and dependenciesComplete(order, partition) then
            if order.sourceQueueID then
                local job = sourceJob(order)
                if job and job.id ~= order.sourceQueueID then
                    attachCraftJob(order, job)
                    changed(partition, order.id)
                end
                if job then
                    if job.status == "cancelled" or job.status == "replaced" or order.accountCraft and job.status == "invalidated"
                        or queue.IsClearing and queue.IsClearing(job) then
                        if stopSupplyRoot(partition, order.chainRootID or order.id) then changed(partition, order.id) end
                    else
                        local policyChanged = applyPendingSupplyPolicy(order, job, queue)
                        local reservationsChanged = syncCraftReservations(order, job)
                        local produced, completed, remaining = observedCraftOutput(order, job)
                        local castsChanged = noteCooldownCraftProgress(order, completed, remaining)
                        if produced > (order.observedOutputQuantity or 0) then
                            order.observedOutputQuantity = produced
                            if order.kind == "craft" then order.cooldownConsumedAt = now() end
                            reservationsChanged = true
                        end
                        if reservationsChanged or policyChanged or castsChanged then changed(partition, order.id) end
                        if job.status == "complete" then Orders.MarkReady(order.id) end
                    end
                end
            else
                Orders.QueueCraft(order.id)
            end
        end
    end
end

function Orders.ReconcileSupply()
    if reconcilingSupply then return end
    reconcilingSupply = true
    local ok, reason = pcall(reconcileSupplyPass)
    reconcilingSupply = nil
    if not ok then error(reason, 0) end
end

local function clearableOrder(id)
    local actor, world = context()
    local partition = saved(world)
    local order = partition and partition.orders[id]
    if not availableOrder(order) or actor.key ~= order.sourceKey and actor.key ~= order.requesterKey then
        return nil, "invalid-transition"
    end
    local closed = order.status == "complete" or order.status == "cancelled"
    local mail = order.mail
    if mail and mail.batchID and not settledMail[mail.state] then return nil, "mail-tracked" end
    local unresolvedDelivery = isOpen(order) and order.kind == "item" and mail and not settledMail[mail.state]
    if not closed and not unresolvedDelivery then return nil, "invalid-transition" end
    local parent = order.parentOrderID and partition.orders[order.parentOrderID]
    if parent and isOpen(parent) and parent.status == "requested" and not parent.chainStopped then
        return nil, "source-queue-pending"
    end
    if queueing[id] then return nil, "source-queue-busy" end
    -- A session-local operation can still report a native result. On reload,
    -- a saved draft or pickup timestamp alone does not represent a live action.
    if mail and (mailOperations[mail] or closed and (not settledMail[mail.state] or mail.collectingAt)) then
        return nil, "mail-tracked"
    end
    -- MarkReady records that the exact source queue finished. A requester
    -- cannot check a cancelled source craft that never reached that step.
    if order.sourceQueueID and not order.readyAt then
        local job = actor.key == order.sourceKey and sourceJob(order)
        if not job or job.status ~= "complete" and job.status ~= "cancelled" then return nil, "source-queue-pending" end
    end
    return partition
end

function Orders.CanClear(id)
    local partition, reason = clearableOrder(id)
    return partition ~= nil, reason
end

function Orders.Clear(id)
    local partition, reason = clearableOrder(id)
    if not partition then return false, reason end
    partition.orders[id] = nil
    changed(partition, id)
    return true
end

local function visible(frame)
    local check = frame and (frame.IsVisible or frame.IsShown)
    return type(check) == "function" and check(frame) == true
end

local function public(value)
    return not (issecretvalue and issecretvalue(value))
end

local function fieldText(edit)
    local read = edit and (edit.GetInputText or edit.GetText)
    local value = type(read) == "function" and read(edit)
    if public(value) and type(value) == "string" then return value end
end

local function emptyDraft()
    if fieldText(_G.SendMailSubjectEditBox) ~= "" or fieldText(_G.SendMailBodyEditBox or _G.MailEditBox) ~= ""
        or type(GetSendMailMoney) ~= "function" or type(GetSendMailCOD) ~= "function"
        or type(GetSendMailItem) ~= "function" then return false end
    local money, cod = GetSendMailMoney(), GetSendMailCOD()
    if not public(money) or not public(cod) or money ~= 0 or cod ~= 0 then return false end
    for slot = 1, ATTACHMENTS_MAX_SEND or 12 do
        local name, itemID = GetSendMailItem(slot)
        if not public(name) or not public(itemID) or token(name) or positiveInteger(itemID) then return false end
    end
    return true
end

local function shipmentContext(id)
    local actor, world, inventory = context()
    local partition, store = saved(world)
    local order = partition and partition.orders[id]
    if not isOpen(order) or order.sourceKey == order.requesterKey
        or actor.key ~= order.sourceKey and actor.key ~= order.requesterKey then return end
    local otherKey = actor.key == order.sourceKey and order.requesterKey or order.sourceKey
    local other = inventory.GetActor(otherKey)
    if not other or other.key ~= otherKey or world ~= scope(other) then return end
    return order, actor, other, partition, store
end

local function mailName(actor)
    local name = public(actor.mailRecipient) and token(actor.mailRecipient)
    if name and not name:find("%c") then return name end
end

local function craftTerms(options)
    if options == nil then return true end
    if type(options) ~= "table" then return end
    local casts, policy = options.requestedCasts, options.bonusPolicy
    if casts ~= nil and not positiveInteger(casts) then return end
    if policy ~= nil and policy ~= "adaptive" and policy ~= "minimum" then return end
    return true, casts, policy
end

local function requestOutputForecast(recipe, recipeId, itemID, casts, quantity)
    if not (casts and FC.Graph) then return end
    local minimum, maximum, unbounded, maximumBeforeBonus = FC.Graph.YieldForecast(recipe)
    if not minimum or minimum * casts ~= quantity then return end
    local output = FC.CraftOutput
    local mastery = output and output.ReadSpecialization and output.ReadSpecialization(recipe.outputProfile)
    return {recipeId = recipeId, outputItemID = itemID, yield = minimum, yieldMax = maximum,
        unboundedBonus = unbounded == true, yieldMaxBeforeBonus = maximumBeforeBonus, outputMastery = mastery}
end

Orders.SupportsMailboxCraftRequests = true

function Orders.RequestCraft(itemID, recipeId, sourceKey, quantity, options)
    local maximum = FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000
    local valid, casts, policy = craftTerms(options)
    if not valid or not positiveInteger(itemID) or not reference(recipeId) or not token(sourceKey)
        or not positiveInteger(quantity) or quantity > maximum then return nil, "invalid-request" end
    local actor, world, inventory = context()
    if not actor then return nil, "actor-unavailable" end
    local source = sourceKey == actor.key and actor or inventory.GetActor(sourceKey)
    if not source or source.key ~= sourceKey or source.hidden or source.stockUnverified or scope(source) ~= world then
        return nil, "source-unavailable"
    end
    local fill = options and options.stockpileFill
    local recipient = actor
    if fill then
        local stockpile = FC.Stockpile
        if not (stockpile and stockpile.ValidateCraftFill and stockpile.ValidateCraftFill(fill, itemID, recipeId, sourceKey, quantity))
            or casts then return nil, "source-queue-unavailable" end
        recipient = inventory.GetActor(fill.destinationKey)
        if not recipient or recipient.key ~= fill.destinationKey or scope(recipient) ~= world
            or recipient.hidden or recipient.stockUnverified then return nil, "recipient-unavailable" end
    end
    if sourceKey ~= recipient.key then
        if not mailName(recipient) or not mailName(source) then return nil, "recipient-unavailable" end
        local network = FC.Network
        if not (network and network.CanRequestItem and network.CanRequestItem(itemID, nil, true) == true) then
            return nil, "item-not-transferable"
        end
    end
    local recipe = observedRecipe(itemID, recipeId, sourceKey)
    if not recipe then return nil, "source-recipe-unavailable" end
    if casts then
        quantity = Orders.CastsToItems(recipe, casts)
        if not quantity then return nil, "source-recipe-unavailable" end
        local service = FC.NetworkRecipes
        local cooldown = service.GetCooldown and service.GetCooldown(recipe, now())
        if cooldown and positiveInteger(cooldown.maxCharges) and casts > cooldown.maxCharges then
            return nil, "invalid-request"
        end
    end
    local mailbox = type(options) == "table" and options.mailboxRequest == true
    local order, reason = create({kind = "craft", requesterKey = recipient.key, sourceKey = sourceKey,
        itemID = itemID, recipeId = recipeId, quantity = quantity, requestedCasts = casts, bonusPolicy = policy,
        requestedIdentity = fill and fill.identity, stockpileFillPolicy = fill and fill.policyKey,
        stockpileApprover = fill and actor.key,
        mailboxRequest = mailbox or nil, delivery = mailbox and options.delivery or nil,
        inventoryIncrement = options and options.inventoryIncrement == true,
        rootOutputForecast = requestOutputForecast(recipe, recipeId, itemID, casts, quantity)}, true, recipe, fill and fill.supply)
    if not order then return nil, reason end
    if sourceKey == actor.key and order.status == "requested" and not order.sourceQueueID then
        local queued = Orders.QueueCraft(order.id)
        if queued then return queued end
    end
    return order
end

local function reservedCooldownExecutions(partition, route, itemID, actor)
    local recipe, cooldown = route.recipe, route.cooldown
    local held = 0
    for _, order in pairs(partition.orders) do
        if order.kind == "craft" and order.sourceKey == recipe.characterKey and order.itemID == itemID
            and not order.cooldownDeferred and matchesObservedRecipe(recipe, order.recipeId) then
            local produced = order.observedCraftCasts
            if produced ~= 0 and not positiveInteger(produced) then
                produced = math.ceil((order.observedOutputQuantity or 0) / recipe.yield)
            end
            if order.status == "requested" and not order.chainStopped then
                local remaining = order.remainingCraftCasts
                if remaining ~= 0 and not positiveInteger(remaining) then
                    remaining = math.max(0, (order.requestedCasts or math.ceil(order.quantity / recipe.yield)) - produced)
                end
                held = held + remaining
            end
            local consumed = order.cooldownConsumedAt or order.readyAt
            if consumed and (not cooldown.observedAt or cooldown.observedAt <= consumed) then held = held + produced end
        end
    end
    local queue = recipe.characterKey == actor.key and FC.Queue
    for _, job in ipairs(queue and queue.GetOpenJobs and queue.GetOpenJobs() or {}) do
        if not (job.goal and job.goal.networkOrderID) then
            for _, task in ipairs(job.tasks or {}) do
                if task.outputItemID == itemID and matchesObservedRecipe(recipe, task.recipeId) then
                    held = held + (task.remainingExecutions or 0)
                end
            end
        end
    end
    return held
end

local function cooldownRoutes(partition, request, actor, requester, inventory, world, at)
    local service, crafting = FC.NetworkRecipes, FC.NetworkCrafting
    if not (service and service.GetCooldown and service.Snapshot) then return end
    local recipes = service.Snapshot()
    local routes, selected, limited, oneCharge = {}, nil, false, false
    local transferable = FC.Network and FC.Network.CanRequestItem and FC.Network.CanRequestItem(request.itemID, nil, true) == true
    for _, recipe in ipairs(recipes and recipes.byItem and recipes.byItem[request.itemID] or {}) do
        if matchesObservedRecipe(recipe, request.recipeId) and recipe.completeness == "complete" and not recipe.stale
            and positiveInteger(recipe.yield) and (not request.cooldownProfessionID or request.cooldownProfessionID == recipe.professionId)
            and (not request.mailboxRequest or recipe.characterKey == request.cooldownPreferredSourceKey)
            and (request.cooldownGroup or not crafting or not crafting.IsRecipeVisible
                or crafting.IsRecipeVisible(recipe.professionId, recipe.recipeId, recipe.characterKey)) then
            local key = recipe.characterKey
            local source = key == actor.key and actor or inventory.GetActor(key)
            if source and source.key == key and scope(source) == world and not source.hidden and not source.stockUnverified
                and (key == requester.key or transferable and mailName(requester) and mailName(source)) then
                local cooldown = service.GetCooldown(recipe, at)
                limited = limited or cooldown ~= nil
                oneCharge = oneCharge or cooldown ~= nil and cooldown.maxCharges == 1
                local route = {recipe = recipe, actor = source, cooldown = cooldown}
                routes[#routes + 1] = route
                if key == request.cooldownPreferredSourceKey then selected = route end
            end
        end
    end
    if not limited then return end
    if not selected and not request.cooldownDeferred then return {} end
    for _, route in ipairs(routes) do
        local recipe = route.recipe
        local cooldown = route.cooldown or {}
        route.cooldown = cooldown
        local charges = cooldown.charges
        if charges == nil and oneCharge and recipe.cooldownSampled == true and not recipe.cooldownLimited then
            charges, cooldown.observedAt = 1, recipe.cooldownObservedAt or recipe.observedAt
        end
        route.available = math.max(0, (charges or 0) - reservedCooldownExecutions(partition, route, request.itemID, actor))
        route.status = route.available > 0 and "ready" or "cooldown"
    end
    if crafting and crafting.Rank then crafting.Rank(routes, requester) end
    if selected then
        for i, route in ipairs(routes) do
            if route == selected then table.remove(routes, i); break end
        end
        table.insert(routes, 1, selected)
    end
    return routes
end

local function splitCooldownCraft(routes, quantity, at)
    local assignments, earliest, seen = {}, nil, {}
    for _, route in ipairs(routes) do
        local key = route.actor.key
        if not seen[key] then
            seen[key] = true
            local units = math.min(quantity, route.available * route.recipe.yield)
            if units > 0 then
                assignments[#assignments + 1] = {source = key, quantity = units}
                quantity = quantity - units
                if quantity == 0 then return assignments end
            end
            local readyAt = route.cooldown.readyAt
            if readyAt and readyAt > at and (not earliest or readyAt < earliest.cooldown.readyAt) then earliest = route end
        end
    end
    local nextSource = earliest or routes[1]
    if nextSource then
        assignments[#assignments + 1] = {source = nextSource.actor.key, quantity = quantity,
            deferred = true, readyAt = earliest and earliest.cooldown.readyAt}
    end
    return assignments
end

local function writeCooldownCraft(partition, store, request, requester, assignments, previous)
    local serial = tonumber(store.serial) or 0
    local group = request.cooldownGroup or serial + 1
    local created = {}
    for index, step in ipairs(assignments) do
        local replace = previous and index == #assignments
        local id = replace and previous.id or serial + 1
        if not positiveInteger(id) or not replace and partition.orders[id] then return end
        if not replace then serial = id end
        local order = newOrder(id, {kind = "craft", itemID = request.itemID,
            recipeId = request.recipeId, quantity = step.quantity, bonusPolicy = request.bonusPolicy}, requester, step.source, "bags")
        order.accountCraft, order.cooldownGroup = true, group
        order.mailboxRequest, order.delivery = request.mailboxRequest, request.delivery
        order.cooldownInputQuantity = request.cooldownInputQuantity or request.quantity
        order.cooldownPreferredSourceKey, order.cooldownProfessionID = request.cooldownPreferredSourceKey, request.cooldownProfessionID
        order.cooldownDeferred, order.cooldownReadyAt = step.deferred, step.readyAt
        if replace then order.createdAt = previous.createdAt end
        created[#created + 1] = order
    end
    for _, order in ipairs(created) do partition.orders[order.id] = order end
    store.serial = serial
    local actor, world, inventory = context()
    if actor then
        for _, order in ipairs(created) do stageAccountCraftSupply(order, actor, inventory, world, partition, store) end
    end
    return created[1]
end

function Orders.RequestCooldownCraft(itemID, recipeId, sourceKey, quantity, professionID, options)
    local maximum = FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000
    local valid, casts, policy = craftTerms(options)
    if not valid or not positiveInteger(itemID) or not reference(recipeId) or not token(sourceKey)
        or not positiveInteger(quantity) or quantity > maximum then return nil, "invalid-request" end
    if casts then return Orders.RequestCraft(itemID, recipeId, sourceKey, quantity, options) end
    local actor, world, inventory = context()
    if not actor then return nil, "actor-unavailable" end
    local mailbox = type(options) == "table" and options.mailboxRequest == true
    local delivery = mailbox and options.delivery or nil
    if mailbox and (sourceKey == actor.key or delivery ~= nil and delivery ~= "storage") then
        return nil, "invalid-request"
    end
    local partition, store = saved(world, true)
    if not partition then return nil, "saved-unavailable" end
    local matchingOrder
    for _, order in pairs(partition.orders) do
        if isOpen(order) and order.cooldownGroup and order.itemID == itemID
            and order.requesterKey == actor.key and order.cooldownInputQuantity == quantity
            and (order.mailboxRequest == true) == mailbox and order.delivery == delivery
            and order.cooldownPreferredSourceKey == sourceKey and order.bonusPolicy == policy then
            if order.recipeId == recipeId then matchingOrder = order; break end
            if not matchingOrder and not order.chainStopped and order.cooldownProfessionID == professionID then
                local recipe = observedRecipe(itemID, recipeId, order.sourceKey)
                if recipe and matchesObservedRecipe(recipe, order.recipeId) then matchingOrder = order end
            end
        end
    end
    if matchingOrder and not (options and options.inventoryIncrement) then
        if stageAccountCraftSupply(matchingOrder, actor, inventory, world, partition, store) then
            changed(partition, matchingOrder.id)
        end
        return view(matchingOrder, actor.key, partition)
    end
    local request = {itemID = itemID, recipeId = recipeId, quantity = quantity,
        mailboxRequest = mailbox or nil, delivery = delivery,
        cooldownPreferredSourceKey = sourceKey, cooldownProfessionID = professionID, bonusPolicy = policy}
    local at = now()
    local routes = cooldownRoutes(partition, request, actor, actor, inventory, world, at)
    if not routes then return Orders.RequestCraft(itemID, recipeId, sourceKey, quantity, options) end
    if #routes == 0 then return nil, "source-recipe-unavailable" end
    local assignments = splitCooldownCraft(routes, quantity, at)
    local first = writeCooldownCraft(partition, store, request, actor, assignments)
    if not first then return nil, "saved-unavailable" end
    wakeCraftOrders(assignments[#assignments].readyAt, at)
    changed(partition, first.id)
    return Orders.Get(first.id)
end

function Orders.ResizeInventoryCraft(id, sourceKey, expected, quantity)
    local actor, world, inventory = context()
    local partition, store = saved(world)
    local order = partition and partition.orders[id]
    local maximum = FC.NetworkCrafting and FC.NetworkCrafting.MaxQuantity or 10000
    if not order or order.kind ~= "craft" or order.status ~= "requested" or order.requesterKey ~= actor.key
        or order.sourceKey ~= sourceKey or order.quantity ~= expected or queueing[id] or order.chainStopped
        or not positiveInteger(quantity) or quantity > maximum or order.requestedCasts or order.cooldownGroup
        or order.chainRootID or order.parentOrderID or order.dependencyIDs or order.mail
        or (order.observedOutputQuantity or 0) > 0 then return nil, "invalid-transition" end
    local previousJob = sourceJob(order)
    if order.sourceQueueID and not previousJob then return nil, "source-queue-unavailable" end
    if previousJob then
        local queue, logistics = FC.Queue, FC.Logistics
        if not (actor.key == sourceKey and not order.ownedStock and queue and queue.AcceptCurrent
            and queue.CanReplace(previousJob) and logistics and logistics.Preview) then
            return nil, "source-queue-busy"
        end
        for _, task in ipairs(previousJob.tasks or {}) do
            if (task.completedExecutions or 0) > 0 or task.inFlight then return nil, "source-queue-busy" end
        end
        local function preview()
            return logistics.Preview({recipeId = order.recipeId, quantity = quantity, intent = "additional",
                networkOrderID = id, disableNetworkSupply = true, bonusPolicy = order.bonusPolicy,
                replaces = previousJob})
        end
        queueing[id], order.quantity = true, quantity
        local ok, job, reason = pcall(queue.AcceptCurrent, preview, previousJob)
        queueing[id] = nil
        if not ok or not job then
            order.quantity = expected
            if not ok and geterrorhandler then geterrorhandler()(job) end
            return nil, reason or "source-queue-unavailable"
        end
        attachCraftJob(order, job)
    end
    order.quantity = quantity
    order.pendingCraftTree, order.rootOutputForecast = nil, nil
    if not previousJob then
        order.ownedStock, order.supplyChoices = nil, nil
        stageAccountCraftSupply(order, actor, inventory, world, partition, store)
    end
    changed(partition, id)
    return view(order, actor.key, partition)
end

function Orders.ReconcileCooldowns()
    if orderStoreAbsent() then return end
    local actor, world, inventory = context()
    local partition, store = saved(world)
    if not partition then return end
    local deferred, at, dirty = {}, now(), nil
    local service = FC.NetworkRecipes
    for _, order in pairs(partition.orders) do
        if order.status == "requested" and order.cooldownGroup and not order.sourceQueueID and not queueing[order.id] then
            if order.cooldownDeferred then
                deferred[#deferred + 1] = order
            elseif not order.dependencyIDs and order.sourceKey == actor.key and service and service.GetCooldown
                and not sourceJob(order) then
                local recipe = observedRecipe(order.itemID, order.recipeId, actor.key)
                local cooldown = recipe and service.GetCooldown(recipe, at)
                if cooldown and cooldown.known and positiveInteger(recipe.yield) and cooldown.charges * recipe.yield < order.quantity then
                    -- A fresh observation can change an alt's reported charges before any craft was issued.
                    order.cooldownDeferred, order.cooldownReadyAt = true, cooldown.readyAt
                    deferred[#deferred + 1], dirty = order, order
                end
            end
        end
    end
    table.sort(deferred, function(a, b) return a.id < b.id end)
    for _, order in ipairs(deferred) do
        local requester = order.requesterKey == actor.key and actor or inventory.GetActor(order.requesterKey)
        if requester and scope(requester) == world then
            local routes = cooldownRoutes(partition, order, actor, requester, inventory, world, at)
            if routes and #routes > 0 then
                local assignments = splitCooldownCraft(routes, order.quantity, at)
                local remainder = assignments[#assignments]
                if #assignments > 1 or not remainder.deferred or remainder.source ~= order.sourceKey
                    or remainder.readyAt ~= order.cooldownReadyAt then
                    dirty = writeCooldownCraft(partition, store, order, requester, assignments, order) or dirty
                end
                wakeCraftOrders(remainder.readyAt, at)
            end
        end
    end
    if dirty then
        changed(partition, dirty.id)
        local ui = FC.NetworkUI
        if not FC.Emit and ui and ui.RefreshPendingCharacterAction then ui.RefreshPendingCharacterAction() end
    end
end

local function openSendFrame()
    if InCombatLockdown and InCombatLockdown() or not visible(_G.MailFrame) then return false end
    if not visible(_G.SendMailFrame) and type(MailFrameTab_OnClick) == "function" and _G.MailFrameTab2 then
        MailFrameTab_OnClick(_G.MailFrameTab2, 2)
    end
    return visible(_G.SendMailFrame)
end

function Orders.PrepareMail(id)
    local order, actor, requester = shipmentContext(id)
    if not order or order.status ~= "ready" or actor.key ~= order.sourceKey then return false, "invalid-transition" end
    if order.chainRootID or order.accountCraft or order.mail or order.requestedIdentity then return false, "mail-tracked" end
    local recipient = mailName(requester)
    if not recipient then return false, "recipient-unavailable" end
    if not openSendFrame() then return false, "mail-unavailable" end
    local edit = _G.SendMailNameEditBox
    if not edit or type(edit.SetText) ~= "function" then return false, "mail-unavailable" end
    local previous = fieldText(edit)
    if previous == recipient then return true end
    if previous ~= "" or not emptyDraft() then return false, "mail-draft-in-use" end
    edit:SetText(recipient)
    if fieldText(edit) == recipient then return true end
    edit:SetText("")
    return false, "recipient-unavailable"
end

-- FluxUI's existing mail owner also transports account stock requests.
local function mailOwner()
    local flux = _G.Flux
    local owner, mail = flux and flux.Disenchant, flux and flux.Mail
    if owner and owner.Snapshot and owner.PrepareShipment and owner.ObserveMaterialShipment and owner.CollectShipment
        and mail and mail.IsDisenchantShipment and mail.IsDisenchantShipment("FL-NET-1-1") == true then return owner end
end

function Orders.HasMailTransport() return mailOwner() ~= nil end

local function carriedSnapshot(owner)
    local snapshot = owner.Snapshot()
    if snapshot and snapshot.reliable == true and type(snapshot.items) == "table" and token(snapshot.source)
        and type(snapshot.sourceGeneration) == "number" and type(snapshot.generation) == "number" then return snapshot end
end

local function carriedAmounts(snapshot, material, variant)
    local all, matching = 0, 0
    for _, item in ipairs(snapshot.items) do
        if item.itemID == material then
            if not positiveInteger(item.count) or not token(item.variantKey) then return end
            all = all + item.count
            if item.variantKey == variant then matching = matching + item.count end
        end
    end
    return all, matching
end

local function nativeReceiptAmounts(owner, mail)
    if type(owner.GetMaterialReceiptCounts) ~= "function" then return end
    local all, matching = owner.GetMaterialReceiptCounts(mail.itemID, mail.variant)
    if public(all) and public(matching) and (all == 0 or positiveInteger(all))
        and (matching == 0 or positiveInteger(matching)) and matching <= all then return all, matching end
end

local function materialStacks(owner, itemID)
    local items = owner.GetNetworkMaterialStacks and owner.GetNetworkMaterialStacks(itemID)
    if items then return items end
    local snapshot = carriedSnapshot(owner)
    return snapshot and snapshot.items
end

local function materialCapacity(order, items, unreservedSelected)
    if not items then return end
    local carried = carriedAmounts({items = items}, order.itemID)
    if not carried then return end
    local exact = carried
    if order.requestedIdentity then
        local _, matching = carriedAmounts({items = items}, order.itemID, order.requestedIdentity)
        exact = matching
    end
    carried = math.max(0, carried - (unreservedSelected or 0))
    local queue = FC.Queue
    local unreserved = queue and queue.AvailableCount and queue.AvailableCount(order.itemID, carried, nil, order.id)
    return math.min(sourceRemaining(order), unreserved or carried, exact, 10000), unreserved ~= nil
end

local function mailEligible(item, canUseUnreserved, includeLocked)
    local locked = includeLocked and item.locked == true
    return item.transfer == "mailable" and (item.locked == false or locked) and token(item.guid)
        and token(item.variantKey) and type(item.bag) == "number" and positiveInteger(item.slot)
        and (item.protected == false
            or item.gearProtected == false and (canUseUnreserved and item.craftProtected == true
                or locked and item.craftProtected == false))
end

local function competingMaterialVariants(order, partition)
    local stockpile = FC.Stockpile
    local policy = stockpile and stockpile.GetPolicy and stockpile.GetPolicy(order.itemID)
    if order.requestedIdentity or not (policy and policy.enabled) then return end
    if not partition then
        local _, _, _, current = shipmentContext(order.id)
        partition = current
    end
    if not partition then return end
    local held
    for _, other in pairs(partition.orders) do
        if other.id ~= order.id and other.sourceKey == order.sourceKey and other.itemID == order.itemID
            and other.requestedIdentity and isOpen(other) and not other.chainStopped and heldSourceQuantity(other) > 0 then
            held = held or {}
            held[other.requestedIdentity] = true
        end
    end
    return held
end

local function materialAuthorization(owner, order, selected, quantity)
    return function(live)
        if live.guid ~= selected.identity or live.itemID ~= order.itemID or live.variantKey ~= selected.variantKey
            or order.requestedIdentity and live.variantKey ~= order.requestedIdentity or live.bag ~= selected.bag or live.slot ~= selected.slot or live.count ~= selected.quantity then return false end
        local current, _, _, partition = shipmentContext(order.id)
        if current ~= order or order.chainStopped then return false end
        local held = competingMaterialVariants(order, partition)
        if held and held[live.variantKey] then return false end
        local remaining, verified = materialCapacity(order, materialStacks(owner, order.itemID))
        return verified and remaining >= quantity
    end
end

local function splitClock()
    return GetTime and GetTime() or now()
end

local function stackParcels(rows, target, lead, allowSplit, oversized)
    if not lead or lead.quantity >= target then return end
    local parcels, remaining, donor = {lead.quantity}, target - lead.quantity
    for _, row in ipairs(rows) do
        if row.identity ~= lead.identity then
            if row.quantity <= remaining then
                parcels[#parcels + 1] = row.quantity
                remaining = remaining - row.quantity
                if remaining == 0 then return parcels end
            else
                donor = donor or row
            end
        end
    end
    if allowSplit and (donor or oversized) then
        parcels[#parcels + 1] = remaining
        return parcels, remaining, donor or oversized
    end
end

local function eligibleStacks(order, owner, excluded, unreservedSelected)
    local items = materialStacks(owner, order.itemID)
    local remaining, verified = materialCapacity(order, items, unreservedSelected)
    if not remaining then return nil, "inventory-unavailable" end
    local rows, oversized, locked, lockedFull = {}, nil, false, false
    local held = competingMaterialVariants(order)
    for _, item in ipairs(items) do
        if item.itemID == order.itemID and (not order.requestedIdentity or item.variantKey == order.requestedIdentity)
            and not (excluded and excluded[item.guid]) and not (held and held[item.variantKey]) then
            if mailEligible(item, verified) then
                if item.count <= remaining then
                    rows[#rows + 1] = {identity = item.guid, itemID = item.itemID, quantity = item.count,
                        variantKey = item.variantKey, bag = item.bag, slot = item.slot, link = item.link}
                elseif remaining > 0 and not oversized then
                    oversized = item
                end
            elseif item.locked == true and mailEligible(item, verified, true) then
                locked = true
                lockedFull = lockedFull or remaining > 0 and item.count >= remaining
            end
        end
    end
    table.sort(rows, function(left, right)
        if left.quantity ~= right.quantity then return left.quantity > right.quantity end
        if left.bag ~= right.bag then return left.bag < right.bag end
        return left.slot < right.slot
    end)
    local attempt = attemptedSplits[order]
    if attempt and attempt.prepareInBags and not locked and attempt.settlesBy <= splitClock() then
        -- A prepared stack may be merged or moved before the mailbox opens.
        -- Replan only when the live scan still covers the full split target.
        local expected = math.min(attempt.total or attempt.quantity, sourceRemaining(order))
        if remaining < expected then return {}, "mail-no-exact-stack" end
        attemptedSplits[order], attempt = nil, nil
    end
    if attempt and (attempt.issued or attempt.settlesBy > splitClock()) then
        -- The original stack can already show its smaller remainder even
        -- while the new split stack is invisible or locked. Keep the amount
        -- sent to the client, since incomplete bag counts can shrink remaining.
        local expected = math.min(attempt.total or attempt.quantity, sourceRemaining(order))
        if attempt.total then
            if remaining < expected or not rows[1]
                or rows[1].quantity ~= expected and not stackParcels(rows, expected, rows[1], false) then
                return {}, "mail-split-waiting"
            end
        else
            for index = #rows, 1, -1 do
                if rows[index].quantity < expected then rows[index] = nil end
            end
            if #rows == 0 then return rows, "mail-split-waiting" end
        end
    end
    if lockedFull and not oversized and (not rows[1] or rows[1].quantity < remaining) then
        return {}, "mail-split-waiting"
    end
    return rows, nil, oversized, remaining
end

local function isVerifiedCraftMaterial(order)
    local receipt = order.craftReceipt
    return order.kind == "craft" and type(receipt) == "table"
        and receipt.itemID == order.itemID and receipt.recipeId == order.recipeId
        and receipt.sourceQueueID == order.sourceQueueID
        and positiveInteger(receipt.quantity) and receipt.quantity >= order.quantity
end

local function mayPackStacks(order, owner)
    return owner.SupportsNetworkMaterialBatches == true and (order.kind == "item" or isVerifiedCraftMaterial(order))
        and (order.procurementReceiptID or order.linkedJobID ~= nil or order.parentOrderID ~= nil or order.accountCraft
            or order.sourceLocation == "mail" and order.sourceKey ~= order.requesterKey)
end

function Orders.GetMailAttachmentLimit(order)
    local limit = _G.ATTACHMENTS_MAX_SEND
    if not public(limit) or not positiveInteger(limit) then limit = 12 end
    return math.min(limit, order.delivery == "storage" and 12 or 32)
end

-- Keep only one native envelope's worth of physical stacks in this wave.
-- The remainder stays on a separate request and can be collected after sending.
local function mailSupplyWave(order, rows, selected, capacity)
    local parcels, included = {selected.quantity}, selected.quantity
    local limit = Orders.GetMailAttachmentLimit(order)
    for _, row in ipairs(rows) do
        if #parcels == limit then break end
        if row.identity ~= selected.identity and included + row.quantity <= capacity then
            parcels[#parcels + 1] = row.quantity
            included = included + row.quantity
        end
    end
    local missing = sourceRemaining(order) - included
    if missing > 0 then parcels[#parcels + 1] = missing end
    if #parcels > 1 then return parcels end
end

local function registerStackParcels(order, parcels, partition, store, requester)
    local parent = order.parentOrderID and partition.orders[order.parentOrderID]
    if order.parentOrderID then
        local found
        for _, dependencyID in ipairs(parent and parent.dependencyIDs or {}) do
            if dependencyID == order.id then found = true; break end
        end
        if not found then return end
    end
    local serial = tonumber(store.serial) or 0
    local group = order.parcelGroupID or order.id
    local receiptQuantity = order.procurementReceiptID and (order.procurementReceiptQuantity or order.quantity)
    local siblings = {}
    local pooled = accountRemaining(order)
    local leadPooled = math.min(pooled, parcels[1])
    pooled = pooled - leadPooled
    for index = 2, #parcels do
        local id = serial + index - 1
        if not positiveInteger(id) or partition.orders[id] then return end
        local sibling = newOrder(id, order, requester, order.sourceKey, order.sourceLocation)
        sibling.kind, sibling.recipeId = "item", nil
        sibling.quantity, sibling.createdAt, sibling.interface = parcels[index], order.createdAt, order.interface
        sibling.parcelGroupID, sibling.chainRootID, sibling.parentOrderID = group, order.chainRootID, order.parentOrderID
        sibling.supplySignature, sibling.procurementReceiptID = order.supplySignature, order.procurementReceiptID
        sibling.stockpilePurchase = order.stockpilePurchase
        sibling.procurementReceiptQuantity, sibling.procurementBuild = receiptQuantity, order.procurementBuild
        sibling.purchaseOrderID = order.purchaseOrderID
        sibling.mailboxRequest, sibling.delivery = order.mailboxRequest, order.delivery
        local allocated = math.min(pooled, sibling.quantity)
        sibling.accountQuantity = allocated > 0 and allocated or nil
        pooled = pooled - allocated
        siblings[#siblings + 1] = sibling
    end
    -- Preserve existing receipts and their reference on the original entry.
    -- Each new parcel owns only its unsent units and is independently collectable.
    order.quantity = (order.receivedQuantity or 0) + parcels[1]
    order.accountQuantity = leadPooled > 0 and leadPooled or nil
    order.parcelGroupID = group
    order.procurementReceiptQuantity = receiptQuantity
    for _, sibling in ipairs(siblings) do
        partition.orders[sibling.id] = sibling
        if parent then parent.dependencyIDs[#parent.dependencyIDs + 1] = sibling.id end
    end
    store.serial = serial + #siblings
    return siblings
end

local function packMaterialOrder(order, parcels, partition, store, requester)
    if not order.accountCraft then
        local siblings = registerStackParcels(order, parcels, partition, store, requester)
        return siblings and order, siblings
    end
    -- Keep the original request and its exact craft receipt intact. Each
    -- physical stack gets its own delivery ledger entry under that request.
    local serial = tonumber(store.serial) or 0
    local children, ids = {}, {}
    for index, quantity in ipairs(parcels) do
        local id = serial + index
        if not positiveInteger(id) or partition.orders[id] then return end
        local parcel = newOrder(id, {kind = "item", itemID = order.itemID, quantity = quantity,
            requestedIdentity = order.requestedIdentity}, requester, order.sourceKey, "bags")
        parcel.mailboxRequest, parcel.delivery = order.mailboxRequest, order.delivery
        parcel.chainRootID, parcel.parcelGroupID, parcel.deliveryFor = order.id, order.id, order.id
        ids[index], children[index] = id, parcel
    end
    order.deliveryIDs = ids
    store.serial = serial + #children
    for _, parcel in ipairs(children) do partition.orders[parcel.id] = parcel end
    return table.remove(children, 1), children
end

function splitSentMaterial(order, partition, store, inventory, world)
    local mail = order.mail
    if order.accountCraft or order.chainStopped or not mail or (mail.state ~= "in-transit" and mail.state ~= "inbox")
        or mail.returnedAt or mail.collectingAt or mailOperations[mail]
        or (not mail.sentAt and not mail.envelopeObservedAt) or not positiveInteger(mail.quantity)
        or mail.itemID ~= order.itemID or mail.sender ~= order.sourceKey or mail.recipient ~= order.requesterKey then return end
    local remaining = sourceRemaining(order)
    if remaining <= 0 then return end
    local owner = mailOwner()
    if not owner or not mayPackStacks(order, owner) then return end
    local requester = inventory.GetActor(order.requesterKey)
    if not requester or requester.key ~= order.requesterKey or scope(requester) ~= world then return end
    -- Older orders used one ledger record even for a partial shipment. Keep
    -- that verified envelope on its original record and reopen only the unsent units.
    return registerStackParcels(order, {mail.quantity, remaining}, partition, store, requester)
end

local function procurementParcels(data, identity)
    local owner = mailOwner()
    if not owner then return {data.quantity} end
    local items = materialStacks(owner, data.itemID)
    local stacks = {}
    for _, item in ipairs(items or {}) do
        if item.itemID == data.itemID and (not identity or item.variantKey == identity)
            and positiveInteger(item.count) and mailEligible(item, true) then
            stacks[#stacks + 1] = item.count
        end
    end
    table.sort(stacks, function(left, right) return left > right end)
    local parcels, remaining = {}, data.quantity
    for _, size in ipairs(stacks) do
        local quantity = math.min(remaining, size)
        parcels[#parcels + 1], remaining = quantity, remaining - quantity
        if remaining == 0 then return parcels end
    end
end

local function validProcurementReceipt(data)
    return type(data) == "table" and token(data.recipientKey) and token(data.receiptID)
        and positiveInteger(data.itemID) and positiveInteger(data.quantity)
        and (data.purchaseOrderID == nil and reference(data.jobID) and positiveInteger(data.requirementID)
            or positiveInteger(data.purchaseOrderID) and data.jobID == nil and data.requirementID == nil)
end

local function recordDelivery(order, quantity)
    if quantity > receiptRemaining(order) then return false end
    order.receivedQuantity = (order.receivedQuantity or 0) + quantity
    if order.receivedQuantity == order.quantity then order.status, order.completedAt = "complete", now() end
    return true
end

function Orders.CompleteCraftPurchase(data)
    if not validProcurementReceipt(data) or not data.purchaseOrderID then return nil, "invalid-request" end
    local actor, world = context()
    local partition = saved(world)
    local purchase = partition and partition.orders[data.purchaseOrderID]
    if not purchase or purchase.kind ~= "purchase" or purchase.requesterKey ~= actor.key
        or data.recipientKey ~= actor.key or purchase.itemID ~= data.itemID then return nil, "recipient-unavailable" end
    if purchase.purchaseReceipts and purchase.purchaseReceipts[data.receiptID] == data.quantity then return true end
    local procurement = FC.Procurement
    if not activeCraftPurchase(partition, purchase.id) or unpaidCraftPurchase(purchase, partition) < data.quantity
        or not procurement or not procurement.ValidateTransfer or procurement.ValidateTransfer(data) ~= true then
        return nil, "invalid-request"
    end
    if not recordDelivery(purchase, data.quantity) then return nil, "invalid-request" end
    purchase.purchaseReceipts = purchase.purchaseReceipts or {}
    purchase.purchaseReceipts[data.receiptID] = data.quantity
    changed(partition, purchase.id)
    return true
end

function Orders.CreateProcurementTransfer(data)
    if not validProcurementReceipt(data) then return nil, "invalid-request" end
    local stockpilePurchase = data.stockpilePurchase == true or nil
    local identity = stockpilePurchase and data.requestedIdentity or nil
    if stockpilePurchase and (data.purchaseOrderID or not identity or not Orders.StockRequestKey(data.itemID, identity)) then
        return nil, "invalid-request"
    end
    local actor, world, inventory = context()
    local recipient = actor and inventory.GetActor(data.recipientKey)
    if not recipient or recipient.key ~= data.recipientKey or recipient.key == actor.key
        or world ~= scope(recipient) or stockpilePurchase and (recipient.hidden or recipient.stockUnverified) then
        return nil, "recipient-unavailable"
    end

    local existing = saved(world)
    local first
    for _, order in pairs(existing and existing.orders or {}) do
        if order.procurementReceiptID == data.receiptID and order.sourceKey == actor.key then
            if order.requesterKey ~= recipient.key or order.linkedJobID ~= data.jobID
                or order.linkedRequirementID ~= data.requirementID or order.purchaseOrderID ~= data.purchaseOrderID
                or order.itemID ~= data.itemID or order.stockpilePurchase ~= stockpilePurchase
                or order.requestedIdentity ~= identity
                or (order.procurementReceiptQuantity or order.quantity) ~= data.quantity then return nil, "invalid-request" end
            if not first or order.id < first.id then first = order end
        end
    end
    if first then return view(first, actor.key, existing) end

    local purchase = data.purchaseOrderID and activeCraftPurchase(existing, data.purchaseOrderID)
    if data.purchaseOrderID and (not purchase or purchase.requesterKey ~= recipient.key or purchase.itemID ~= data.itemID
        or unpaidCraftPurchase(purchase, existing) < data.quantity) then return nil, "invalid-request" end

    local provider = stockpilePurchase and FC.Logistics or FC.Procurement
    local validate
    if provider then
        if stockpilePurchase then validate = provider.ValidateStockpilePurchaseDelivery else validate = provider.ValidateTransfer end
    end
    if not validate or validate(data) ~= true then return nil, "invalid-request" end
    local network = FC.Network
    if network and network.CanRequestItem and network.CanRequestItem(data.itemID, nil, true) == false then
        return nil, "item-not-transferable"
    end
    local count = inventory.GetLocalPickupCount or inventory.GetLiveLocationCount
    local carried = count and count(actor.key, "bags", data.itemID)
    local exact = identity and count and count(actor.key, "bags", data.itemID, identity)
    local queue = FC.Queue
    if not positiveInteger(carried) or not queue or not queue.AvailableCount
        or identity and (not positiveInteger(exact) or exact < data.quantity)
        or queue.AvailableCount(data.itemID, carried) < data.quantity then return nil, "inventory-unavailable" end
    local parcels = procurementParcels(data, identity)
    if not parcels then return nil, "inventory-unavailable" end

    local partition, store = saved(world, true)
    if not partition then return nil, "saved-unavailable" end
    local serial = tonumber(store.serial) or 0
    local staged = {}
    for index, quantity in ipairs(parcels) do
        local id = serial + index
        if not positiveInteger(id) or partition.orders[id] then return nil, "saved-unavailable" end
        local order = newOrder(id, {kind = "item", itemID = data.itemID, quantity = quantity,
            requestedIdentity = identity, linkedJobID = data.jobID, linkedRequirementID = data.requirementID},
            recipient, actor.key, "bags")
        order.stockpilePurchase = stockpilePurchase
        order.chainRootID, order.procurementReceiptID, order.procurementReceiptQuantity = purchase and purchase.chainRootID or id,
            data.receiptID, data.quantity
        order.purchaseOrderID = data.purchaseOrderID
        order.procurementBuild = FC.state and FC.state.build and tostring(FC.state.build)
        staged[index] = order
    end
    for _, order in ipairs(staged) do partition.orders[order.id] = order end
    store.serial = serial + #staged
    local firstParcel = staged[1]
    changed(partition, firstParcel.id)
    return view(firstParcel, actor.key, partition)
end

local function nativeCraftConfirmed(order)
    return retailAccountCraft(order) and order.readyAt
        and positiveInteger(order.observedOutputQuantity) and order.observedOutputQuantity >= order.quantity
end

local function vendorMailHolds()
    local procurement = FC.Procurement
    if procurement and procurement.GetCraftVendorNeeds then
        local _, roots = procurement.GetCraftVendorNeeds()
        return roots
    end
    return {}
end

local function vendorHoldsOrder(order, holds)
    return order.chainRootID and (holds or vendorMailHolds())[order.chainRootID]
end

local function matchesStage(order, actor)
    return availableOrder(order) and (order.status == "ready" or order.status == "requested" and order.kind == "item")
        and actor.key == order.sourceKey and order.sourceKey ~= order.requesterKey
        and order.sourceLocation ~= "warband" and not order.chainStopped and not order.deliveryIDs
        and (not order.chainRootID and not order.accountCraft or order.kind ~= "craft"
            or order.craftReceipt ~= nil or nativeCraftConfirmed(order))
        and (not order.mail or settledMail[order.mail.state])
end

local function canStage(order, actor, partition, holds)
    return matchesStage(order, actor) and not vendorHoldsOrder(order, holds) and not waitingForGroupedCraft(order, partition)
end

function Orders.GetMailOptions(id)
    local order, actor, recipient, partition = shipmentContext(id)
    local owner = mailOwner()
    if not owner or not visible(_G.MailFrame) then return nil, "mail-unavailable" end
    if not canStage(order, actor, partition) then return nil, "invalid-transition" end
    if order.delivery == "storage" and owner.SupportsStorageMail ~= true then return nil, "mail-unavailable" end
    if not mailName(actor) or not mailName(recipient) then return nil, "recipient-unavailable" end
    local rows, reason, oversized, quantity = eligibleStacks(order, owner)
    if oversized and mayPackStacks(order, owner) and quantity == sourceRemaining(order)
        and stackParcels(rows, quantity, rows[1], false) then oversized = nil end
    return rows, reason, oversized and (not rows[1] or rows[1].quantity < quantity) or false
end

local function splitMaterial(order, owner, donor, quantity, total, prepareInBags)
    local guid, count = donor.guid or donor.identity, donor.count or donor.quantity
    local previous = attemptedSplits[order]
    if previous and previous.guid == guid and previous.quantity == quantity then return false, "mail-split-waiting" end
    local attempt = {guid = guid, quantity = quantity, total = total, prepareInBags = prepareInBags,
        settlesBy = splitClock() + 2}
    attemptedSplits[order] = attempt
    local selected = {identity = guid, variantKey = donor.variantKey, bag = donor.bag, slot = donor.slot, quantity = count}
    local authorize = materialAuthorization(owner, order, selected, total or quantity)
    if not donor.guid then
        donor = {guid = guid, count = count, itemID = donor.itemID, variantKey = donor.variantKey,
            bag = donor.bag, slot = donor.slot, link = donor.link}
    end
    local issued, problem
    if prepareInBags then
        issued, problem = owner.SplitNetworkMaterial(donor, quantity, authorize, true)
    else
        issued, problem = owner.SplitNetworkMaterial(donor, quantity, authorize)
    end
    attempt.issued = issued == true
    if not issued and problem ~= "mail-split-unverified" then attemptedSplits[order] = previous end
    return issued == true, problem
end

function Orders.SplitForTrackedMail(id, preferExact, excluded, allowTail)
    local order, actor, recipient, partition = shipmentContext(id)
    local owner = mailOwner()
    if not owner or not owner.SplitNetworkMaterial or not visible(_G.MailFrame) then return false end
    if not canStage(order, actor, partition) or not mailName(actor) or not mailName(recipient) then return false end
    local rows, reason, oversized, quantity = eligibleStacks(order, owner, excluded)
    if not rows or rows[1] and (not preferExact or rows[1].quantity >= quantity) then
        return false, reason
    end
    local tail, donor, total = quantity, oversized
    if not donor and allowTail and quantity == sourceRemaining(order) and mayPackStacks(order, owner) then
        local _, split, stack = stackParcels(rows, quantity, rows[1], true)
        tail, donor, total = split, stack, quantity
    end
    if not donor then return false, reason end
    if not openSendFrame() then return false, "mail-send-waiting" end
    return splitMaterial(order, owner, donor, tail, total)
end

local bagPreparationIndex
local function bagPreparationOrders(partition, actorKey)
    local cached = bagPreparationIndex
    if cached and cached.partition == partition and cached.revision == partition.revision
        and cached.actorKey == actorKey and cached.orders == partition.orders then return cached.candidates end

    local candidates = {}
    for _, order in pairs(partition.orders) do
        if type(order) == "table" and order.sourceKey == actorKey and positiveInteger(order.id)
            and (order.kind == "item" and (order.status == "requested" or order.status == "ready")
                or order.kind == "craft" and order.status == "ready") then
            candidates[#candidates + 1] = order
        end
    end
    table.sort(candidates, function(left, right) return left.id < right.id end)
    bagPreparationIndex = {partition = partition, revision = partition.revision, actorKey = actorKey,
        orders = partition.orders, candidates = candidates}
    return candidates
end

-- Split only the excess carried stock. The exact stacks are selected again
-- when the native mail draft is prepared, after any intervening bag changes.
function Orders.PrepareMaterialInBags()
    if visible(_G.MailFrame) or InCombatLockdown and InCombatLockdown() then return false end
    local owner = mailOwner()
    local queue = FC.Queue
    if not owner or owner.SupportsNetworkMaterialBagPreparation ~= true or not owner.SplitNetworkMaterial
        or not (queue and queue.AvailableCount) then return false end
    local actor, world, inventory = context()
    local partition = saved(world)
    if not partition or not mailName(actor) then return false end
    local orders = bagPreparationOrders(partition, actor.key)
    if #orders == 0 then return false end

    -- Keep an exact prepared stack available for the first order that can use it.
    -- Recipient evidence and vendor holds can change independently of the order journal.
    local candidates, byItem, holds = {}, {}, nil
    for _, order in ipairs(orders) do
        if positiveInteger(order.itemID) and not byItem[order.itemID] and matchesStage(order, actor)
            and (order.kind == "item" or isVerifiedCraftMaterial(order)) then
            local recipient = inventory.GetActor(order.requesterKey)
            if recipient and recipient.key == order.requesterKey and world == scope(recipient) and mailName(recipient) then
                if order.chainRootID then holds = holds or vendorMailHolds() end
                if not vendorHoldsOrder(order, holds) and not waitingForGroupedCraft(order, partition) then
                    byItem[order.itemID] = true
                    candidates[#candidates + 1] = order
                end
            end
        end
    end
    local waiting, waitingID
    for _, order in ipairs(candidates) do
        local rows, reason, oversized, capacity = eligibleStacks(order, owner)
        local target = sourceRemaining(order)
        if rows and capacity == target then
            local lead = rows[1]
            local canPack = mayPackStacks(order, owner)
            if not lead or lead.quantity < target and not (canPack and stackParcels(rows, target, lead, false)) then
                local tail, donor, total = target, oversized
                if not donor and canPack then
                    local _
                    _, tail, donor = stackParcels(rows, target, lead, true)
                    total = target
                end
                if donor then
                    if owner.CanPrepareNetworkMaterialInBags then
                        local ready, problem = owner.CanPrepareNetworkMaterialInBags()
                        if not ready then return false, problem, order.id end
                    end
                    local issued, problem = splitMaterial(order, owner, donor, tail, total, true)
                    if issued or problem ~= "mail-no-exact-stack" then return issued, problem, order.id end
                    reason = problem
                end
            end
        end
        if reason then
            local attempt = attemptedSplits[order]
            if reason == "mail-split-waiting" and attempt and attempt.settlesBy > splitClock() then
                return false, reason, order.id
            end
            if not waiting then waiting, waitingID = reason, order.id end
        end
    end
    return false, waiting, waitingID
end

local function evidenceMatches(mail, evidence)
    return type(evidence) == "table" and evidence.confirmed == true and evidence.reference == mail.reference
        and mail.itemID == evidence.itemID and mail.quantity == evidence.quantity
end

local function batchFor(partition, mail)
    local batch = mail.batchID and partition.mailBatches and partition.mailBatches[mail.reference]
    if batch and batch.id == mail.batchID then return batch end
end

-- Trace each remaining attachment back to its original ledger order. This
-- also rebuilds the exact native envelope after a reload or partial pickup.
local function batchMembers(partition, mail)
    local batch = batchFor(partition, mail)
    if not batch then return end
    local members = {}
    for _, attachment in ipairs(batch.attachments) do
        if not attachment.settled then
            local order = partition.orders[attachment.id]
            local member = order and order.mail
            if not member or member.reference ~= mail.reference or member.batchID ~= batch.id
                or member.sender ~= mail.sender or member.recipient ~= mail.recipient
                or member.storageSubject ~= mail.storageSubject
                or member.itemID ~= attachment.itemID or member.quantity ~= attachment.quantity
                or member.variant ~= attachment.variant or member.identity ~= attachment.identity then return end
            members[#members + 1] = order
        end
    end
    return members
end

local function transportMail(partition, mail, owner, members)
    if mail.storageSubject and owner.SupportsStorageMail ~= true then return end
    if not mail.batchID then return clone(mail) end
    if owner.SupportsNetworkMaterialBatches ~= true then return end
    members = members or batchMembers(partition, mail)
    if not members then return end
    local shipment = clone(mail)
    shipment.attachments = {}
    local found
    for _, order in ipairs(members) do
        local child = order.mail
        if child == mail then found = true end
        shipment.attachments[#shipment.attachments + 1] = {
            id = order.id, itemID = child.itemID, quantity = child.quantity,
            variant = child.variant, identity = child.identity,
        }
    end
    if found then return shipment end
end

local function finishBatchMember(partition, mail)
    local batch = batchFor(partition, mail)
    if not batch then return end
    local outstanding
    for _, attachment in ipairs(batch.attachments) do
        if attachment.id == mail.id then attachment.settled = true end
        if not attachment.settled then outstanding = true end
    end
    if not outstanding then partition.mailBatches[mail.reference] = nil end
end

local function envelopeMatches(mail, evidence, returned, count)
    return evidenceMatches(mail, evidence) and evidence.exactEnvelope == true and evidence.attachmentCount == count
        and evidence.variant == mail.variant and evidence.kind == (returned and "returned" or "inbox")
        and evidence.sender == (returned and mail.recipient or mail.sender)
end

-- Never reconcile from a queue reservation, a cached inbox count, or a bare
-- BAG_UPDATE. The owner calls back after the exact native attachment changes.
local function creditLinkedDelivery(partition, order, quantity, carried)
    local queue, state = FC.Queue, FC.state
    if order.stockpilePurchase or not order.linkedJobID or not order.linkedRequirementID or order.chainStopped
        or not state or not state.ready
        or order.procurementBuild and order.procurementBuild ~= tostring(state.build)
        or not (queue and queue.GetJob and queue.CreditAcquisition) then return end
    local job = queue.GetJob(order.linkedJobID)
    local requirement = job and job.requirements and job.requirements[order.linkedRequirementID]
    if not requirement or job.characterKey ~= state.characterKey
        or (job.status ~= "queued" and job.status ~= "paused" and job.status ~= "running" and job.status ~= "uncertain")
        or queue.IsClearing and queue.IsClearing(job)
        or requirement.itemID ~= order.itemID then return end
    if not order.procurementReceiptID then
        if tostring(job.build) ~= tostring(state.build) then return end
        local manual = order.kind == "item" and not order.chainRootID
        local root = partition.orders[order.chainRootID]
        if not manual and not (workbenchSupplyRoot(root) and not root.chainStopped
            and root.requesterKey == order.requesterKey and root.itemID == order.itemID
            and root.linkedJobID == order.linkedJobID and root.linkedRequirementID == order.linkedRequirementID
            and job.networkSupplyCommitted
            and job.networkSupplyCommitted[order.linkedRequirementID] == root.supplySignature) then return end
    end
    queue.CreditAcquisition(job, order.linkedRequirementID, quantity, carried, true)
end

local function trackedCostShipment(mail, members)
    local flux = _G.Flux
    local ledger, account = flux and flux.AcquisitionCosts, flux and flux.AccountInventory
    local provider = FC.NetworkInventory
    if mail.storageSubject or not (ledger and ledger.GetIdentity and account and account.GetCharacters
        and provider and provider.GetActor and members) then return end
    local sender, recipient = provider.GetActor(mail.sender), provider.GetActor(mail.recipient)
    if not sender or not sender.scopeVerified or not sender.providerKey
        or not recipient or not recipient.scopeVerified or not recipient.providerKey then return end
    local from, to
    for _, character in ipairs(account.GetCharacters()) do
        if character.key == sender.providerKey then from = character.costOwner end
        if character.key == recipient.providerKey then to = character.costOwner end
        if from and to then break end
    end
    if not from or not to or from == to then return end
    local items = {}
    for _, member in ipairs(members) do
        local child = member.mail
        if not child or child.storageSubject or child.reference ~= mail.reference or child.sender ~= mail.sender
            or child.recipient ~= mail.recipient or not child.variant or ledger.GetIdentity(child.variant) ~= child.variant
            or not positiveInteger(child.quantity) then return end
        items[child.variant] = (items[child.variant] or 0) + child.quantity
    end
    return ledger, {sender = from, recipient = to, senderAddress = mail.senderName,
        recipientAddress = mail.recipientName, items = items}
end

local function trackMailCosts(partition, mail, members, phase)
    local journal = batchFor(partition, mail) or mail
    local ledger, shipment = trackedCostShipment(mail, members)
    if not ledger then return end
    if phase == "prepare" then
        if ledger.GetMailCostProof and ledger.GetCurrentOwner() == shipment.sender then
            journal.costProof = ledger.GetMailCostProof(mail.reference, shipment.items)
        end
    elseif phase == "sent" and ledger.SendMailTransfer then
        local ok, known, copper = ledger.SendMailTransfer(mail.reference, shipment)
        if ok then journal.costProof = nil; return true, known, copper end
    elseif phase == "inbox" and journal.costProof and ledger.ConfirmObservedMailTransfer
        and ledger.ConfirmObservedMailTransfer(mail.reference, shipment, journal.costProof) then
        journal.costProof = nil
    end
end

local function settleDeliveryCost(mail, returned)
    local ledger = _G.Flux and _G.Flux.AcquisitionCosts
    if mail.storageSubject or not (ledger and ledger.GetMailTransfer and ledger.ReceiveMailTransfer) then return end
    local transfer = ledger.GetMailTransfer(mail.reference)
    local item = transfer and transfer.items[mail.variant]
    if item then
        return ledger.ReceiveMailTransfer(mail.reference, ledger.GetCurrentOwner(), returned,
            {[mail.variant] = {quantity = mail.quantity, before = item.remaining}})
    end
end

local function recordConfirmedMail(order, mail, phase, stamp, known, copper)
    local inventory = _G.Flux and _G.Flux.AccountInventory
    if not inventory or not inventory.RecordConfirmedLogisticsMail then return end
    local _, world = context()
    if not world then return end
    local returned = phase == "returned"
    inventory.RecordConfirmedLogisticsMail({
        confirmed = true, world = world, reference = mail.reference, phase = phase,
        delivery = mail.storageSubject and "storage" or "logistics",
        sender = returned and mail.recipientName or mail.senderName,
        recipient = returned and mail.senderName or mail.recipientName,
        orderID = order.id, createdAt = order.createdAt, at = stamp,
        identity = mail.variant, quantity = mail.quantity, costKnown = known, costCopper = copper,
    })
end

local function settleMailReceipt(partition, order, mail, kind, carried, stamp, verifiedPickup)
    mail.state, mail.collectedAt = kind, stamp
    finishBatchMember(partition, mail)
    local returned = kind == "return-collected"
    local costSettled, known, copper
    if verifiedPickup then costSettled, known, copper = settleDeliveryCost(mail, returned) end
    if returned then
        order.status = "ready"
    else
        order.receivedQuantity = (order.receivedQuantity or 0) + mail.quantity
        if verifiedPickup and order.parentOrderID and order.requestedIdentity and order.requestedIdentity == mail.variant then
            order.verifiedCarriedReceipt = (order.verifiedCarriedReceipt or 0) + mail.quantity
        end
        if order.receivedQuantity < order.quantity then order.status = "ready"
        else order.status, order.completedAt = "complete", stamp end
        if order.deliveryFor then
            local request = partition.orders[order.deliveryFor]
            if request and request.deliveryIDs and request.status == "ready" and not request.chainStopped
                and request.sourceKey == order.sourceKey and request.requesterKey == order.requesterKey
                and request.itemID == order.itemID then recordDelivery(request, mail.quantity) end
        elseif order.purchaseOrderID then
            local purchase = activeCraftPurchase(partition, order.purchaseOrderID)
            if purchase then recordDelivery(purchase, mail.quantity) end
        elseif not mail.storageSubject then creditLinkedDelivery(partition, order, mail.quantity, carried) end
    end
    if verifiedPickup then
        local phase = returned and "returned" or "received"
        recordConfirmedMail(order, mail, phase, stamp, costSettled and known, costSettled and copper)
    end
end

local function reportCallback(order, mail, owner, partition)
    return function(id, evidence)
        local active, actor, _, current = shipmentContext(id)
        if active ~= order or current ~= partition or order.mail ~= mail or type(evidence) ~= "table"
            or evidence.reference ~= mail.reference or evidence.confirmed ~= true then return end
        local operation = mailOperations[mail]
        local sending = (operation == "send" or operation == "sending") and mail.state == "staged"
            or operation == "sending" and mail.state == "uncertain"
        local rejected = evidence.kind == "send-rejected"
        if (evidence.kind == "sent" or rejected) and sending then
            local members = mail.batchID and batchMembers(partition, mail) or not mail.batchID and {order}
            if not members then return end
            if actor.key ~= mail.sender or not evidenceMatches(mail, evidence)
                or evidence.attachmentCount ~= #members or evidence.exactDraft ~= true
                or not rejected and mail.storageSubject and evidence.storageSubject ~= mail.storageSubject
                or evidence.recipient ~= mail.recipient then return end
            if rejected then
                if mail.kind ~= "material" then return end
                for _, sibling in ipairs(members) do
                    local child = sibling.mail
                    local attempt = mailOperations[child]
                    if sibling.status ~= "ready" or child.sentAt or child.envelopeObservedAt or child.returnedAt
                        or not (attempt == "send" and child.state == "staged"
                            or attempt == "sending" and (child.state == "staged" or child.state == "uncertain")) then
                        return
                    end
                end
                for _, sibling in ipairs(members) do
                    local child = sibling.mail
                    child.state, child.sendRequestedAt, child.reason = "staged", nil, "mail-send-rejected"
                    mailOperations[child] = "send"
                end
                changed(partition, id)
                return true
            end
            local stamp = now()
            local _, known, copper = trackMailCosts(partition, mail, members, "sent")
            for _, sibling in ipairs(members) do
                local child = sibling.mail
                child.state, child.sentAt, child.reason, mailOperations[child] = "in-transit", stamp, nil, nil
                sibling.status, sibling.sentAt = "sent", stamp
                attemptedSplits[sibling] = nil
                if #members == 1 then recordConfirmedMail(sibling, child, "sent", stamp, known, copper)
                else recordConfirmedMail(sibling, child, "sent", stamp) end
                if child.storageSubject then
                    settleMailReceipt(partition, sibling, child, "collected", nil, stamp)
                end
            end
        elseif (evidence.kind == "collected" or evidence.kind == "return-collected") and type(operation) == "table" then
            local returned = evidence.kind == "return-collected"
            local sender = returned and mail.recipient or mail.sender
            if actor.key ~= operation.actorKey or not evidenceMatches(mail, evidence)
                or evidence.before ~= operation or operation.returned ~= returned
                or evidence.sender ~= sender or evidence.markID ~= id then return end
            local all, matching
            if operation.nativeCounts then
                all, matching = nativeReceiptAmounts(owner, mail)
            else
                local after = carriedSnapshot(owner)
                if not after or after.source ~= operation.source or after.sourceGeneration ~= operation.sourceGeneration
                    or after.generation == operation.generation then return end
                all, matching = carriedAmounts(after, mail.itemID, mail.variant)
            end
            if not all or all - operation.all ~= mail.quantity or matching - operation.matching ~= mail.quantity then return end
            settleMailReceipt(partition, order, mail, evidence.kind, all, now(), true)
        elseif evidence.kind == "uncertain" and (sending and actor.key == mail.sender
            or type(operation) == "table" and actor.key == operation.actorKey) then
            mail.state, mail.reason = "uncertain", token(evidence.reason) or "mail-unverified"
            if sending and mail.batchID then
                for _, sibling in ipairs(batchMembers(partition, mail) or {}) do
                    sibling.mail.state, sibling.mail.reason, mailOperations[sibling.mail] = mail.state, mail.reason, nil
                end
            end
        else return end
        mailOperations[mail], mail.collectingAt = nil, nil
        if order.chainStopped and not hasUnsettledShipment(order)
            and order.status ~= "complete" then order.status, order.cancelledAt = "cancelled", now() end
        changed(partition, id)
        return true
    end
end

local function batchableBagDelivery(order)
    return order.kind == "item" or (order.parcelGroupID ~= nil or order.accountCraft) and isVerifiedCraftMaterial(order)
end

local function materialBatch(order, selected, actor, partition, store, requester, owner)
    if owner.SupportsNetworkMaterialBatches ~= true
        or not batchableBagDelivery(order)
        or selected.quantity ~= sourceRemaining(order) then return end
    local limit = Orders.GetMailAttachmentLimit(order)
    if limit < 2 then return end
    local candidates, holds = {}, vendorMailHolds()
    for _, sibling in pairs(partition.orders) do
        if sibling ~= order and sibling.requesterKey == order.requesterKey and sibling.delivery == order.delivery
            and batchableBagDelivery(sibling)
            and canStage(sibling, actor, partition, holds) then
            candidates[#candidates + 1] = sibling
        end
    end
    table.sort(candidates, function(a, b) return a.id < b.id end)
    local picks, used, unreservedSelected = {}, {}, {}
    local function addPick(candidate, stack)
        picks[#picks + 1] = {order = candidate, stack = stack}
        used[stack.identity] = true
        local unreserved = math.max(0, stack.quantity - carriedSupplyHold(candidate, actor.key))
        unreservedSelected[candidate.itemID] = (unreservedSelected[candidate.itemID] or 0) + unreserved
    end
    local function pickExact(candidate, rows)
        local quantity = sourceRemaining(candidate)
        for _, stack in ipairs(rows or {}) do
            if stack.quantity == quantity and not used[stack.identity] then
                addPick(candidate, stack)
                return true
            end
        end
    end
    addPick(order, selected)
    local split, settling, packed
    for _, sibling in ipairs(candidates) do
        local quantity = sourceRemaining(sibling)
        local rows, reason, oversized, capacity = eligibleStacks(sibling, owner, used, unreservedSelected[sibling.itemID])
        local picked = pickExact(sibling, rows)
        local tailDonor
        if not picked and rows and capacity == quantity and mayPackStacks(sibling, owner) then
            local parcels, _, donor = stackParcels(rows, quantity, rows[1], owner.SplitNetworkMaterial ~= nil)
            tailDonor = donor
            local first, others
            if parcels and not donor then first, others = packMaterialOrder(sibling, parcels, partition, store, requester) end
            if first then
                packed = true
                picked = pickExact(first, rows)
                for _, other in ipairs(others) do
                    if #picks == limit then break end
                    pickExact(other, rows)
                end
            end
        end
        if #picks == limit then return picks, nil, nil, nil, packed end
        if not picked then
            local attempt = attemptedSplits[sibling]
            if reason == "mail-split-waiting" or attempt and attempt.settlesBy > splitClock() then
                -- The source or new stack can still be locked while bags update.
                -- Give this attachment time to settle before sending the rest.
                settling = true
            elseif not attempt and not split and capacity == quantity and owner.SplitNetworkMaterial
                and (tailDonor or oversized) then
                split = sibling
            end
        end
    end
    return #picks > 1 and picks or nil, split, settling, used, packed
end

local function authorizeBatch(partition, owner, picks)
    local byIdentity = {}
    for _, pick in ipairs(picks) do byIdentity[pick.stack.identity] = pick end
    return function(live, item, attached)
        local pick = item and byIdentity[item.identity]
        if not pick or not live then return false end
        local order, stack = pick.order, pick.stack
        local current, _, _, currentPartition = shipmentContext(order.id)
        if current ~= order or currentPartition ~= partition or order.chainStopped
            or order.mail ~= pick.mail or live.guid ~= stack.identity or live.itemID ~= order.itemID
            or live.variantKey ~= stack.variantKey or order.requestedIdentity and live.variantKey ~= order.requestedIdentity
            or live.bag ~= stack.bag
            or live.slot ~= stack.slot or live.count ~= stack.quantity then return false end
        local held = competingMaterialVariants(order, partition)
        if held and held[live.variantKey] then return false end

        local items = materialStacks(owner, order.itemID)
        local carried = items and carriedAmounts({items = items}, order.itemID)
        local queue = FC.Queue
        if not carried or not (queue and queue.AvailableCount) then return false end
        if attached and next(attached) then
            local present = {}
            for _, material in ipairs(items) do
                if material.guid then present[material.guid] = true end
            end
            -- Other batch orders keep their reservations until the native
            -- send is acknowledged. Their attached stacks have left bags.
            for identity in pairs(attached) do
                local prior = byIdentity[identity]
                if prior and prior.order.itemID == order.itemID and not present[identity] then
                    carried = carried + math.min(prior.stack.quantity, carriedSupplyHold(prior.order, order.sourceKey))
                end
            end
        end
        local available = queue.AvailableCount(order.itemID, carried, nil, order.id)
        return available ~= nil and available >= stack.quantity
    end
end

local function stageMaterialBatch(picks, owner, actor, requester, sender, recipient, partition, storageSubject)
    local lead = picks[1].order
    lead.mailSequence = (lead.mailSequence or 0) + 1
    local reference = "FL-NET-" .. lead.id .. "-" .. lead.mailSequence
    local batch = {id = lead.id, attachments = {}}
    partition.mailBatches = partition.mailBatches or {}
    partition.mailBatches[reference] = batch
    local items, stamp = {}, now()
    for _, pick in ipairs(picks) do
        local order, stack = pick.order, pick.stack
        local attachment = {id = order.id, itemID = order.itemID, quantity = stack.quantity,
            variant = stack.variantKey, identity = stack.identity}
        batch.attachments[#batch.attachments + 1] = attachment
        local mail = clone(attachment)
        mail.kind, mail.reference, mail.batchID = "material", reference, lead.id
        mail.sender, mail.senderName, mail.recipient, mail.recipientName = actor.key, sender, requester.key, recipient
        mail.storageSubject = storageSubject
        mail.state, mail.preparedAt = "staged", stamp
        pick.previous, pick.mail, order.mail, mailOperations[mail] = order.mail, mail, mail, "send"
        local item = clone(stack)
        item.id = order.id
        items[#items + 1] = item
    end

    local report = reportCallback(lead, lead.mail, owner, partition)
    local authorize = authorizeBatch(partition, owner, picks)
    local shipment = transportMail(partition, lead.mail, owner)
    local ok, staged, problem = pcall(owner.PrepareShipment, shipment, items, report, authorize)
    if ok and staged == false then
        for _, pick in ipairs(picks) do pick.order.mail, mailOperations[pick.mail] = pick.previous, nil end
        partition.mailBatches[reference] = nil
        return nil, problem or "mail-unavailable"
    end
    for _, pick in ipairs(picks) do
        local order, mail = pick.order, pick.mail
        if order.status == "requested" then order.status, order.readyAt = "ready", stamp end
        if not ok or staged ~= true then
            mail.state, mail.reason, mailOperations[mail] = "uncertain", "mail-draft-unresolved", nil
        end
    end
    changed(partition, lead.id)
    if staged == true then return view(lead, actor.key, partition) end
    return nil, "mail-draft-unresolved"
end

function Orders.PrepareTrackedMail(id, identity)
    local order, actor, requester, partition, store = shipmentContext(id)
    local owner = mailOwner()
    if not owner then return nil, "mail-unavailable" end
    if not canStage(order, actor, partition) then return nil, "invalid-transition" end
    local storage = order.delivery == "storage" and FC.MailStorage
    if order.delivery == "storage" and not (storage and storage.CreateRequestSubject
        and owner.SupportsStorageMail == true) then return nil, "mail-unavailable" end
    local sender, recipient = mailName(actor), mailName(requester)
    if not sender or not recipient then return nil, "recipient-unavailable" end
    local rows, reason, oversized, capacity = eligibleStacks(order, owner)
    if not rows then return nil, reason end
    local selected
    for _, row in ipairs(rows) do
        if not identity or identity == row.identity then selected = row; break end
    end
    if not selected then return nil, reason or "mail-no-exact-stack" end
    if not visible(_G.MailFrame) then return nil, "mail-unavailable" end
    if not openSendFrame() then return nil, "mail-send-waiting" end
    local packed
    if mayPackStacks(order, owner) then
        local parcels
        if order.kind == "item" and order.sourceLocation == "mail" and not order.chainRootID
            and not order.linkedJobID and not order.procurementReceiptID then
            parcels = mailSupplyWave(order, rows, selected, capacity)
        elseif capacity == sourceRemaining(order) then
            parcels = stackParcels(rows, capacity, selected, owner.SplitNetworkMaterial ~= nil, oversized)
        end
        if parcels then
            local first
            first, packed = packMaterialOrder(order, parcels, partition, store, requester)
            if not first then return nil, "saved-unavailable" end
            order, id = first, first.id
        end
    end
    local revision = partition.revision
    local function prepareResult(result, problem)
        if packed and not result and revision == partition.revision then changed(partition, id) end
        return result, problem
    end
    local batch, split, settling, excluded, packedSiblings = materialBatch(order, selected, actor, partition, store, requester, owner)
    packed = packed or packedSiblings
    if settling then return prepareResult(nil, "mail-split-waiting") end
    if split then
        local issued, problem = Orders.SplitForTrackedMail(split.id, true, excluded, true)
        if issued or problem == "mail-split-unverified" then
            return prepareResult(nil, problem or "mail-split-waiting")
        end
    end
    local storageSubject
    if storage then
        storageSubject = storage.CreateRequestSubject(recipient)
        if not storageSubject then return prepareResult(nil, "recipient-unavailable") end
    end
    if batch then return prepareResult(stageMaterialBatch(batch, owner, actor, requester, sender, recipient,
        partition, storageSubject)) end
    local previous = order.mail
    order.mailSequence = (order.mailSequence or 0) + 1
    local mail = {kind = "material", id = id, reference = "FL-NET-" .. id .. "-" .. order.mailSequence,
        sender = actor.key, senderName = sender, recipient = requester.key, recipientName = recipient,
        itemID = order.itemID, quantity = selected.quantity, variant = selected.variantKey, identity = selected.identity,
        state = "staged", preparedAt = now(), storageSubject = storageSubject}
    order.mail, mailOperations[mail] = mail, "send"
    local report = reportCallback(order, mail, owner, partition)
    local authorize = materialAuthorization(owner, order, selected, selected.quantity)
    local ok, staged, problem = pcall(owner.PrepareShipment, clone(mail), {selected}, report, authorize)
    if ok and staged == false then
        order.mail, mailOperations[mail] = previous, nil
        return prepareResult(nil, problem or "mail-unavailable")
    end
    if order.status == "requested" then order.status, order.readyAt = "ready", now() end
    if not ok or staged ~= true then
        mail.state, mail.reason, mailOperations[mail] = "uncertain", "mail-draft-unresolved", nil
        changed(partition, id)
        return nil, mail.reason
    end
    changed(partition, id)
    return view(order, actor.key, partition)
end

local function preparedMail(id, reference)
    local order, actor, recipient, partition = shipmentContext(id)
    local mail = order and order.mail
    if not mail or actor.key ~= mail.sender or reference ~= nil and reference ~= mail.reference then
        return nil, "mail-draft-unresolved"
    end
    if mail.batchID and mail.batchID ~= id then return nil, "mail-draft-unresolved" end
    if order.chainStopped then return nil, "invalid-transition" end
    if mailOperations[mail] == "sending" then return nil, "mail-send-pending" end
    if order.status ~= "ready" or mail.state ~= "staged" or mailOperations[mail] ~= "send" or mail.sendRequestedAt then
        return nil, "mail-draft-unresolved"
    end
    if mailName(actor) ~= mail.senderName or mailName(recipient) ~= mail.recipientName then
        return nil, "recipient-unavailable"
    end
    local members = mail.batchID and batchMembers(partition, mail) or not mail.batchID and {order}
    if not members then return nil, "mail-draft-unresolved" end
    local holds = vendorMailHolds()
    for _, sibling in ipairs(members) do
        if not availableOrder(sibling) or sibling.chainStopped or sibling.status ~= "ready" or sibling.mail.state ~= "staged"
            or mailOperations[sibling.mail] ~= "send" or vendorHoldsOrder(sibling, holds)
            or waitingForGroupedCraft(sibling, partition) then return nil, "invalid-transition" end
    end
    return mail, nil, partition, members
end

function Orders.HasLiveDraft(id, reference)
    local mail = preparedMail(id, reference)
    return mail ~= nil
end

function Orders.CanSendPreparedMail(id, reference)
    local mail, _, partition = preparedMail(id, reference)
    local owner = mailOwner()
    if not mail or not owner or type(owner.SendPreparedShipment) ~= "function"
        or not visible(_G.SendMailFrame) or InCombatLockdown and InCombatLockdown() then return false end
    if type(owner.CanSendPreparedShipment) == "function" then
        local shipment = transportMail(partition, mail, owner)
        if not shipment then return false end
        local ok, ready = pcall(owner.CanSendPreparedShipment, shipment)
        return ok and ready == true
    end
    return true
end

function Orders.SendPreparedMail(id, reference)
    local mail, reason, partition, members = preparedMail(id, reference)
    if not mail then return false, reason end
    local owner = mailOwner()
    if not owner or type(owner.SendPreparedShipment) ~= "function" then return false, "mail-send-native" end
    if not visible(_G.SendMailFrame) or InCombatLockdown and InCombatLockdown() then return false, "mail-unavailable" end
    local shipment = transportMail(partition, mail, owner)
    if not shipment then return false, "mail-draft-unresolved" end
    trackMailCosts(partition, mail, members, "prepare")

    -- Lock before dispatch, including re-entrant Lua callbacks. The timestamp
    -- records a request, and only the owner acknowledgement can record a send.
    local stamp = now()
    for _, sibling in ipairs(members) do sibling.mail.sendRequestedAt, mailOperations[sibling.mail] = stamp, "sending" end
    shipment.sendRequestedAt = stamp
    local ok, submitted, problem = pcall(owner.SendPreparedShipment, shipment)
    if mailOperations[mail] ~= "sending" then
        return mail.state == "in-transit" or mail.storageSubject ~= nil and mail.state == "collected", mail.reason
    end
    if ok and submitted == false then
        for _, sibling in ipairs(members) do sibling.mail.sendRequestedAt, mailOperations[sibling.mail] = nil, "send" end
        return false, problem or "mail-send-native"
    end
    if ok and submitted == true then
        changed(partition, id)
        return true
    end
    for _, sibling in ipairs(members) do sibling.mail.state, sibling.mail.reason = "uncertain", "mail-send-unverified" end
    changed(partition, id)
    return false, mail.reason
end

local function inspect(owner, actor, mail, partition)
    local returned = actor.key == mail.sender
    local name = returned and mail.recipientName or mail.senderName
    local shipment = transportMail(partition, mail, owner)
    if not shipment then return nil, "mail-allocation-unverified" end
    local evidence, reason = owner.ObserveMaterialShipment(shipment, name, returned)
    local count = shipment.attachments and #shipment.attachments or 1
    if not envelopeMatches(mail, evidence, returned, count) then return nil, reason or "mail-allocation-unverified" end
    return evidence
end

function Orders.GetVerifiedInboxQuantity(id)
    local order, actor, _, partition = shipmentContext(id)
    local owner = mailOwner()
    if not owner or not order or actor.key ~= order.requesterKey or not visible(_G.MailFrame) then return end
    local mail = order.mail
    if not mail or mail.storageSubject or settledMail[mail.state] or mail.returnedAt or mailOperations[mail] then return end
    local evidence = inspect(owner, actor, mail, partition)
    if evidence and public(evidence.daysRemaining) and type(evidence.daysRemaining) == "number"
        and evidence.daysRemaining > 0 and evidence.daysRemaining < math.huge then return mail.quantity end
end

local function recordEnvelopeEvidence(mail, evidence)
    local days = public(evidence.daysRemaining) and evidence.daysRemaining
    local seconds = type(days) == "number" and days * 86400
    local expiry = seconds and seconds >= 0 and seconds < math.huge and now() + math.ceil(seconds) or nil
    local modified = mail.state ~= evidence.kind or mail.collectingAt or not mail.envelopeObservedAt or mail.expiresAt ~= expiry
    mail.state, mail.reason, mail.collectingAt, mail.expiresAt = evidence.kind, nil, nil, expiry
    mail.envelopeObservedAt = mail.envelopeObservedAt or now()
    if mail.state == "returned" then mail.returnedAt = mail.returnedAt or now() end
    return modified
end

local function confirmUnsent(owner, order, mail, partition)
    if not owner.ObserveUnsentMaterialShipment then return false end
    local candidate = transportMail(partition, mail, owner)
    if not candidate then return false end
    candidate.state = "uncertain"
    local evidence = owner.ObserveUnsentMaterialShipment(candidate)
    if not evidenceMatches(mail, evidence) or evidence.kind ~= "failed" or evidence.identity ~= mail.identity
        or evidence.variant ~= mail.variant or evidence.originalStackCarried ~= true then return false end
    local members = mail.batchID and batchMembers(partition, mail) or not mail.batchID and {order}
    if not members then return false end
    for _, sibling in ipairs(members) do
        if availableOrder(sibling) then
            local child = sibling.mail
            child.state, child.reason, sibling.status, mailOperations[child] = "failed", nil, "ready", nil
            finishBatchMember(partition, child)
            if sibling.chainStopped then sibling.status, sibling.cancelledAt = "cancelled", now() end
        end
    end
    return true
end

local function recoverableDraft(order, actor, reference)
    local mail = order and order.mail
    if mail and order.sourceKey == actor.key and mail.sender == actor.key and token(reference)
        and mail.reference == reference and (mail.state == "staged" or mail.state == "uncertain")
        and not (mail.sendRequestedAt or mail.sentAt or mail.envelopeObservedAt or mail.returnedAt
            or mail.collectingAt or mailOperations[mail]) then return mail end
end

function Orders.RecoverUnsentMail(id, reference)
    local order, actor, _, partition = shipmentContext(id)
    local mail = recoverableDraft(order, actor, reference)
    if not mail then return nil, "invalid-transition" end
    local owner = mailOwner()
    if not owner or not owner.ObserveUnsentMaterialShipment or not openSendFrame() then
        return nil, "mail-unavailable"
    end
    local current, sender, _, currentPartition = shipmentContext(id)
    if current ~= order or currentPartition ~= partition or recoverableDraft(current, sender, reference) ~= mail then
        return nil, "invalid-transition"
    end
    local evidence, reason = inspect(owner, sender, mail, partition)
    if evidence then return nil, "invalid-transition" end
    if reason ~= "mail-not-found" then return nil, reason end
    if not confirmUnsent(owner, order, mail, partition) then return nil, "mail-draft-unresolved" end
    changed(partition, id)
    return view(order, sender.key, partition)
end

function Orders.InspectMail(id, reference)
    local order, actor, _, partition = shipmentContext(id)
    local owner, mail = mailOwner(), order and order.mail
    if not owner or not order or not visible(_G.MailFrame) then return nil, "mail-unavailable" end
    if not mail or settledMail[mail.state] or reference and mail.reference ~= reference then
        return nil, "mail-unavailable"
    end
    if mailOperations[mail] and not (mailOperations[mail] == "sending" and mail.state == "uncertain") then
        return nil, "mail-busy"
    end
    if mail.returnedAt and actor.key ~= mail.sender then return nil, "invalid-transition" end
    local evidence, reason = inspect(owner, actor, mail, partition)
    if not evidence and reason == "mail-not-found" and actor.key == mail.sender
        and not mail.sentAt and not mail.envelopeObservedAt
        and not mail.collectingAt and confirmUnsent(owner, order, mail, partition) then
        changed(partition, id)
        return view(order, actor.key, partition)
    end
    if not evidence then return nil, reason end
    if mail.storageSubject then
        if actor.key ~= mail.recipient or evidence.kind ~= "inbox" or evidence.storageSubject ~= mail.storageSubject then
            return nil, "mail-allocation-unverified"
        end
        local members = mail.batchID and batchMembers(partition, mail) or not mail.batchID and {order}
        if not members then return nil, "mail-allocation-unverified" end
        local stamp = now()
        for _, sibling in ipairs(members) do
            local child = sibling.mail
            recordEnvelopeEvidence(child, evidence)
            child.sentAt, mailOperations[child] = child.sentAt or stamp, nil
            sibling.sentAt = sibling.sentAt or stamp
            settleMailReceipt(partition, sibling, child, "collected", nil, stamp)
        end
        changed(partition, id)
        return view(order, actor.key, partition)
    end
    if evidence.kind == "inbox" and (batchFor(partition, mail) or mail).costProof then
        local members = mail.batchID and batchMembers(partition, mail) or not mail.batchID and {order}
        trackMailCosts(partition, mail, members, "inbox")
    end
    local modified = recordEnvelopeEvidence(mail, evidence)
    mailOperations[mail] = nil
    order.status = "sent"
    if modified then changed(partition, id) end
    return view(order, actor.key, partition)
end

local function collectionCapture(order, mail, owner, actor, partition)
    local returned = mail.state == "returned"
    return function(mailID, markID)
        local current, live, _, scopePartition = shipmentContext(mailID)
        if mailID ~= order.id or markID ~= order.id or current ~= order or live.key ~= actor.key
            or scopePartition ~= partition or order.mail ~= mail or mailOperations[mail] then return end
        local all, matching = nativeReceiptAmounts(owner, mail)
        local receipt
        if all then
            receipt = {nativeCounts = true, all = all, matching = matching}
        else
            local snapshot = carriedSnapshot(owner)
            if not snapshot then return end
            all, matching = carriedAmounts(snapshot, mail.itemID, mail.variant)
            if not all then return end
            receipt = {source = snapshot.source, sourceGeneration = snapshot.sourceGeneration,
                generation = snapshot.generation, all = all, matching = matching}
        end
        receipt.returned, receipt.actorKey = returned, actor.key
        receipt.procurement = order.procurementReceiptID ~= nil and not returned
        mail.collectingAt, mailOperations[mail] = now(), receipt
        changed(partition, order.id)
        return receipt
    end
end

function Orders.CollectMail(id, reference)
    local order, actor, _, partition = shipmentContext(id)
    if order and (order.chainStopped or order.mail and order.mail.storageSubject) then return false, "invalid-transition" end
    local live = order and actor.key == order.requesterKey and order.mail
    -- The transport still checks the live sender, reference and attachments
    -- before taking one. A verified inbox entry need not be read twice.
    if not (live and live.envelopeObservedAt and live.state == "inbox"
        and live.expiresAt and live.expiresAt > now()
        and (not reference or reference == live.reference) and not mailOperations[live]) then
        local observed, reason = Orders.InspectMail(id, reference)
        if not observed then return false, reason end
    end
    local owner = mailOwner()
    if order and order.chainStopped then return false, "invalid-transition" end
    local mail = order.mail
    if not owner or not mail or reference and mail.reference ~= reference
        or mail.state ~= "inbox" and mail.state ~= "returned" then return false, "mail-unavailable" end
    if mail.expiresAt and mail.expiresAt <= now() then return false, "mail-expired" end
    local sender = mail.state == "returned" and mail.recipientName or mail.senderName
    local attachment = {id = id, itemID = mail.itemID, variant = mail.variant}
    local shipment = transportMail(partition, mail, owner)
    if not shipment then return false, "mail-allocation-unverified" end
    return owner.CollectShipment(shipment, sender, attachment, collectionCapture(order, mail, owner, actor, partition),
        reportCallback(order, mail, owner, partition))
end

local function emptyBatchCounts(attachments)
    local groups = {}
    for _, attachment in ipairs(attachments) do
        local group = groups[attachment.itemID] or {all = 0, variants = {}}
        groups[attachment.itemID] = group
        group.variants[attachment.variant] = 0
    end
    return groups
end

local function batchSnapshotCounts(snapshot, attachments)
    local counts = emptyBatchCounts(attachments)
    for _, item in ipairs(snapshot.items) do
        local group = counts[item.itemID]
        if group then
            if not positiveInteger(item.count) or not token(item.variantKey) then return end
            group.all = group.all + item.count
            if group.variants[item.variantKey] ~= nil then
                group.variants[item.variantKey] = group.variants[item.variantKey] + item.count
            end
        end
    end
    return counts
end

local function batchBagCounts(owner, attachments, before)
    if (not before or before.native) and owner.GetMaterialBatchReceiptCounts then
        local native = owner.GetMaterialBatchReceiptCounts(attachments)
        if type(native) == "table" then return native end
    end
    if before and before.native then return end
    local snapshot = carriedSnapshot(owner)
    if not snapshot then return end
    if before and (snapshot.source ~= before.source or snapshot.sourceGeneration ~= before.sourceGeneration
        or snapshot.generation == before.generation) then return end
    return batchSnapshotCounts(snapshot, attachments), snapshot
end

local function bagGain(before, after, expected)
    if not (public(before) and public(after)) or not (before == 0 or positiveInteger(before))
        or not (after == 0 or positiveInteger(after)) then return false end
    return after - before == expected
end

local function verifiedBatchGain(before, after, expected)
    for id, group in pairs(expected) do
        local old, new = before[id], after[id]
        if type(old) ~= "table" or type(new) ~= "table" or type(old.variants) ~= "table"
            or type(new.variants) ~= "table" or not bagGain(old.all, new.all, group.all) then return false end
        for variant, quantity in pairs(group.variants) do
            if not bagGain(old.variants[variant], new.variants[variant], quantity) then return false end
        end
    end
    return true
end

local function batchCollectionRoute(id, reference, minimumAttachments, returned)
    local order, actor, _, partition = shipmentContext(id)
    local owner, mail = mailOwner(), order and order.mail
    if not owner or type(owner.CollectMaterialBatch) ~= "function" or not mail or not mail.batchID
        or actor.key ~= (returned and mail.sender or mail.recipient) then return nil, "mail-batch-unavailable" end
    local state = returned and "returned" or "inbox"
    local correspondent = returned and mail.recipientName or mail.senderName
    local correspondentKey = returned and mail.recipient or mail.sender
    reference = reference or mail.reference
    if mail.reference ~= reference or mailOperations[mail] then return nil, "mail-busy" end
    local initial = batchMembers(partition, mail)
    if not initial or #initial < minimumAttachments then return nil, "mail-batch-unavailable" end
    local holds = vendorMailHolds()
    for _, sibling in ipairs(initial) do
        if not availableOrder(sibling) or sibling.chainStopped or vendorHoldsOrder(sibling, holds) then
            return nil, "mail-batch-unavailable"
        end
    end
    if mail.state ~= state or not mail.expiresAt or mail.expiresAt <= now() then
        local observed, reason = Orders.InspectMail(id, reference)
        if not observed then return nil, reason end
    end
    local members = batchMembers(partition, mail)
    local shipment = transportMail(partition, mail, owner, members)
    if not shipment or mail.state ~= state or mail.expiresAt and mail.expiresAt <= now() then
        return nil, "mail-unavailable"
    end

    local operation
    local function capture(lead)
        local active, recipient, _, scopePartition = shipmentContext(lead)
        if operation or lead ~= id or active ~= order or recipient.key ~= actor.key or scopePartition ~= partition
            or not visible(_G.MailFrame) then return end
        local byID, currentHolds = {}, vendorMailHolds()
        for _, sibling in ipairs(members) do
            local child = sibling.mail
            if not availableOrder(sibling) or sibling.chainStopped or vendorHoldsOrder(sibling, currentHolds) or not child
                or child.reference ~= reference or (returned and child.sender or child.recipient) ~= actor.key
                or mailOperations[child] or not returned and child.returnedAt or settledMail[child.state] then return end
            byID[sibling.id] = sibling
        end
        local counts, snapshot = batchBagCounts(owner, shipment.attachments)
        if not counts or not verifiedBatchGain(counts, counts, emptyBatchCounts(shipment.attachments)) then return end
        operation = {actorKey = actor.key, counts = counts, byID = byID, native = snapshot == nil, returned = returned,
            source = snapshot and snapshot.source, sourceGeneration = snapshot and snapshot.sourceGeneration,
            generation = snapshot and snapshot.generation}
        local stamp = now()
        for _, sibling in ipairs(members) do
            local child = sibling.mail
            child.state, child.reason, child.collectingAt, child.envelopeObservedAt, child.expiresAt = state, nil, stamp,
                mail.envelopeObservedAt or stamp, mail.expiresAt
            if returned then child.returnedAt = child.returnedAt or stamp end
            sibling.status, mailOperations[child] = "sent", operation
        end
        changed(partition, id)
        return operation
    end

    local function release(uncertain)
        for _, sibling in ipairs(members) do
            local child = sibling.mail
            if mailOperations[child] == operation then
                child.collectingAt, mailOperations[child] = nil, nil
                if uncertain then child.state, child.reason = "uncertain", "mail-receipt-unverified" end
            end
        end
        operation = nil
        changed(partition)
    end

    local function report(lead, evidence)
        local active, recipient, _, scopePartition = shipmentContext(lead)
        if not operation or lead ~= id or active ~= order or recipient.key ~= actor.key or scopePartition ~= partition
            or mailOperations[mail] ~= operation or type(evidence) ~= "table" or evidence.before ~= operation
            or evidence.confirmed ~= true or evidence.reference ~= reference then return end
        if evidence.kind == "batch-uncertain" then release(true); return true end
        local kind = returned and "batch-return-collected" or "batch-collected"
        if evidence.kind ~= kind or evidence.sender ~= correspondentKey
            or type(evidence.collectedIDs) ~= "table" then return end
        local expected, collected, count = emptyBatchCounts(shipment.attachments), {}, 0
        for _, key in ipairs(evidence.collectedIDs) do
            if not public(key) or not positiveInteger(key) or collected[key] or not operation.byID[key] then return end
            local sibling = operation.byID[key]
            local child = sibling.mail
            if mailOperations[child] ~= operation then return end
            local group = expected[child.itemID]
            group.all = group.all + child.quantity
            group.variants[child.variant] = group.variants[child.variant] + child.quantity
            collected[key], count = true, count + 1
        end
        if count == 0 then return end
        local after = batchBagCounts(owner, shipment.attachments, operation)
        if not after or not verifiedBatchGain(operation.counts, after, expected) then return end
        local stamp = now()
        for _, sibling in ipairs(members) do
            if collected[sibling.id] then
                local child = sibling.mail
                settleMailReceipt(partition, sibling, child, returned and "return-collected" or "collected",
                    after[child.itemID].all, stamp, true)
            end
        end
        release(false)
        return true
    end

    local function finishDispatch(ok, issued, reason)
        if not ok then
            if not operation then return false, "mail-batch-unavailable" end
            release(true)
            return nil, "mail-receipt-unverified"
        end
        if issued == false and operation then release(false) end
        return issued, reason
    end

    return {shipment = shipment, correspondent = correspondent, batch = true, capture = capture, report = report},
        nil, owner.CollectMaterialBatch, finishDispatch
end

function Orders.CollectMailBatch(id, reference)
    local route, reason, collect, finishDispatch = batchCollectionRoute(id, reference, 2)
    if not route then return false, reason end
    return finishDispatch(pcall(collect, route.shipment, route.correspondent, route.capture, route.report))
end

-- The FluxUI owner asks for the exact journal entry before a Blizzard inbox
-- attachment button is allowed to bind an observation. It owns row and slot checks.
function Orders.ResolveNativeMail(reference, returned, itemID, variant, quantity)
    if type(reference) ~= "string" or type(returned) ~= "boolean" then return end
    local id = tonumber(reference:match("^FL%-NET%-(%d+)%-%d+$"))
    if not positiveInteger(id) then return end
    local _, world = context()
    local savedPartition = saved(world)
    local batch = savedPartition and savedPartition.mailBatches and savedPartition.mailBatches[reference]
    if batch then
        local whole = itemID == nil and variant == nil and quantity == nil
        id = nil
        for _, attachment in ipairs(batch.attachments) do
            if not attachment.settled and isOpen(savedPartition.orders[attachment.id])
                and (whole or attachment.itemID == itemID and attachment.variant == variant and attachment.quantity == quantity) then
                id = attachment.id
                break
            end
        end
        if not id then return end
        if whole then
            local route = batchCollectionRoute(id, reference, 1, returned)
            return route
        end
    end
    local order, actor, _, partition = shipmentContext(id)
    local owner = mailOwner()
    if not owner or not order or actor.key ~= (returned and order.sourceKey or order.requesterKey) then return end
    if not Orders.InspectMail(id, reference) then return end
    local mail = order.mail
    if not mail or mail.reference ~= reference or mail.state ~= (returned and "returned" or "inbox") or mailOperations[mail]
        or mail.expiresAt and mail.expiresAt <= now() then return end
    local shipment = transportMail(partition, mail, owner)
    if not shipment then return end
    return {shipment = shipment, correspondent = returned and mail.recipientName or mail.senderName,
        capture = collectionCapture(order, mail, owner, actor, partition), report = reportCallback(order, mail, owner, partition)}
end

local registeredOwner
local function registerNativeMail()
    local owner = mailOwner()
    if owner and owner ~= registeredOwner and type(owner.RegisterNativeNetworkMail) == "function" then
        owner.RegisterNativeNetworkMail(Orders.ResolveNativeMail)
        registeredOwner = owner
    end
end

if FC.On and not FC.disabled then
    FC:On("READY", registerNativeMail)
elseif FC.enchantingTarget and CreateFrame then
    if IsLoggedIn and IsLoggedIn() then registerNativeMail()
    else
        local frame = CreateFrame("Frame")
        frame:RegisterEvent("PLAYER_LOGIN")
        frame:SetScript("OnEvent", registerNativeMail)
    end
end

if FC.On and not FC.disabled then
    FC:On("READY", Orders.ReconcileSupply)
    FC:On("QUEUE_CHANGED", Orders.ReconcileSupply)
    FC:On("CATALOG_CHANGED", Orders.ReconcileSupply)
    FC:On("NETWORK_ORDERS_CHANGED", Orders.ReconcileSupply)
end
if FC.On and (not FC.disabled or FC.enchantingTarget == "retail") then
    FC:On("INVENTORY_CHANGED", function() Orders.ReconcileStorageRequests() end)
end

return Orders
