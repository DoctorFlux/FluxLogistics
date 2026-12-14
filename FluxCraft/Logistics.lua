local _, FC = ...
local Logistics = {}
FC.Logistics = Logistics
local priceScan, lastPriceScan, liveAuctionReview
local marketDepth, depthRevision, lastDepthSweep = {}, 0, 0
local previousAuctionDepth, procurementAuctionSamples
local DEPTH_LIFETIME = 120
local draftCatalog, recentDrafts, draftOrder
local DRAFT_LIMIT = 12
local inputCatalog, inputRevision, inputActor, recentInputs, inputOrder

local function policy()
    local owner = Flux and Flux.RestockPolicy
    if owner and owner.version == 1 then return owner end
end

function Logistics.GetSettings()
    local db = FC.state.db
    db.preferences = db.preferences or {}
    return db.preferences
end

function Logistics.GetDemand(id)
    local owner = policy()
    return id and owner and owner.GetDemand and owner.GetDemand(id)
end

local function inputsFor(catalog, recipe, output, actor, choices, rootReagentChoice)
    local cacheable = recipe and recipe.outputItemID == output and not (choices or rootReagentChoice)
    if cacheable then
        if inputCatalog ~= catalog or inputRevision ~= catalog.revision or inputActor ~= actor then
            inputCatalog, inputRevision, inputActor = catalog, catalog.revision, actor
            recentInputs, inputOrder = {}, {}
        end
        local cached = recentInputs[recipe]
        if cached and cached.reagents == recipe.reagents and cached.choices == recipe.reagentChoices
            and cached.outputLink == recipe.outputLink then
            return cached.items, cached.links, cached.timedRecipe
        end
    end
    local items, seenItems, scheduled, pending = {}, {}, {}, {}
    local links, expanded = {}, {}
    local timedRecipe
    local essences = FC.Essences
    local function schedule(producer)
        if producer and not scheduled[producer.id] then
            scheduled[producer.id] = true
            pending[#pending + 1] = producer
        end
    end
    local function add(itemID)
        if itemID and not seenItems[itemID] then
            seenItems[itemID] = true
            items[#items + 1] = itemID
            -- A related item can reveal a new conversion after item data loads.
            if cacheable and essences and essences.IsRelatedItem(itemID) then cacheable = false end
        end
    end
    local function input(itemID)
        if not itemID or expanded[itemID] then return end
        expanded[itemID] = true
        add(itemID)
        local source, choice = FC.Planner.GetSourceChoice(choices, itemID)
        if source == "auto" or source == "make" then
            for _, producer in ipairs(FC.Planner.GetProducingRecipes(catalog, itemID, actor, choice.recipeId)) do
                schedule(producer)
            end
        end
    end
    if recipe then
        if output then links[output] = recipe.outputLink end
        schedule(recipe)
        add(output)
    else
        input(output)
    end
    local index = 1
    while index <= #pending do
        local current = pending[index]
        timedRecipe = timedRecipe or current.constraints and current.constraints.cooldownUntil ~= nil
        add(current.outputItemID)
        local selected = current == recipe and rootReagentChoice
        if selected then
            for _, reagent in ipairs(selected.reagents or {}) do input(reagent.itemID) end
        else
            for _, reagent in ipairs(current.reagents or {}) do input(reagent.itemID) end
            for _, choice in ipairs(current.reagentChoices or {}) do
                for _, reagent in ipairs(choice.reagents or {}) do input(reagent.itemID) end
            end
        end
        if #items > 700 or index > 1600 then return nil end
        index = index + 1
    end
    if cacheable then
        if not recentInputs[recipe] then
            if #inputOrder >= DRAFT_LIMIT then recentInputs[table.remove(inputOrder, 1)] = nil end
            inputOrder[#inputOrder + 1] = recipe
        end
        recentInputs[recipe] = {items = items, links = links, timedRecipe = timedRecipe,
            reagents = recipe.reagents, choices = recipe.reagentChoices, outputLink = recipe.outputLink}
    end
    return items, links, timedRecipe
end

function Logistics.HasAuctionPriceScan()
    local auction = _G.FluxAuctionRestock
    return auction and type(auction.ScanLogisticsBooks) == "function"
end

function Logistics.ClearAuctionPrices()
    local cancelled = priceScan
    priceScan, lastPriceScan, liveAuctionReview = nil, nil, nil
    if next(marketDepth) then previousAuctionDepth = marketDepth end
    marketDepth, depthRevision, lastDepthSweep = {}, depthRevision + 1, 0
    if cancelled and cancelled.onClose then cancelled.onClose(false, true, "openAH") end
end

function Logistics.GetAuctionDepthRevision()
    return depthRevision
end

local function marketTime()
    return GetTime and GetTime() or 0
end

local function depthIsFresh(entry, now)
    return entry and entry.at <= now and now - entry.at < DEPTH_LIFETIME
end

local function storeAuctionDepth(itemID, book, nativeCommodity, exactListings)
    local now = marketTime()
    local at = type(book.at) == "number" and book.at or now
    if at > now or now - at >= DEPTH_LIFETIME then return false end
    if now - lastDepthSweep >= DEPTH_LIFETIME then
        for id, entry in pairs(marketDepth) do
            if not depthIsFresh(entry, now) then marketDepth[id] = nil end
        end
        lastDepthSweep = now
    end
    local previous = marketDepth[itemID]
    if previous and (previous.at > at or previous.at == at and previous.exactListings and not exactListings) then return false end
    marketDepth[itemID] = {book = book, at = at, nativeCommodity = nativeCommodity, exactListings = exactListings}
    depthRevision = depthRevision + 1
    return true
end

function Logistics.InvalidateAuctionDepth(itemID)
    if type(itemID) ~= "number" or (issecretvalue and issecretvalue(itemID)) then return false end
    if procurementAuctionSamples then procurementAuctionSamples[itemID] = nil end
    if previousAuctionDepth then previousAuctionDepth[itemID] = nil end
    if not marketDepth[itemID] then return false end
    marketDepth[itemID] = nil
    depthRevision = depthRevision + 1
    return true
end

local function observedAuctionBook(itemID, now)
    local entry = marketDepth[itemID]
    if depthIsFresh(entry, now) then return entry.book end
end

function Logistics.GetLiveObservedAuctionBook(itemID, exactListings)
    local entry = marketDepth[itemID]
    if depthIsFresh(entry, marketTime()) and (not exactListings or entry.exactListings) then return entry.book end
end

function Logistics.GetObservedAuctionBook(itemID, exactListings)
    local now = marketTime()
    if exactListings then
        local entry = marketDepth[itemID]
        if depthIsFresh(entry, now) and entry.exactListings then return entry.book end
        return nil
    end
    local cached = previousAuctionDepth and previousAuctionDepth[itemID]
    return observedAuctionBook(itemID, now) or depthIsFresh(cached, now) and cached.book or nil
end

function Logistics.GetObservedAuctionPrice(itemID, quantity)
    local depth = marketDepth[itemID]
    if not depthIsFresh(depth, marketTime()) or quantity <= 0 then return end
    local previous = depth.displayQuote
    local cost, units, complete, average
    if previous and previous.requested == quantity then
        cost, units, complete, average = previous.cost, previous.units, previous.complete, previous.average
    else
        local evidence
        cost, units, evidence = FC.Planner.DirectCost({}, itemID, quantity, {[itemID] = depth.book})
        if cost and units > 0 then
            complete, average = evidence.complete, evidence.average
        else
            cost = nil
        end
        -- A native callback replaces this snapshot. Only its last uncapped display quote is reused.
        if depth.nativeCommodity then
            depth.displayQuote = {requested = quantity, cost = cost, units = units, complete = complete, average = average}
        end
    end
    if cost then return {totalCopper = cost, quantity = units, complete = complete, average = average}, true end
    return nil, true
end

-- Retain a short-lived buyer-side price while the player walks to a merchant.
-- A cached Auctionator unit estimate cannot stand in for current stock.
function Logistics.GetProcurementAuctionPrice(itemID, quantity, maxUnitPrice)
    local stamp = marketTime()
    local sample = procurementAuctionSamples and procurementAuctionSamples[itemID]
    local cached = previousAuctionDepth and previousAuctionDepth[itemID]
    local depth = marketDepth[itemID]
    if not depthIsFresh(depth, stamp) and depthIsFresh(cached, stamp) then depth = cached end
    if depthIsFresh(depth, stamp) and (not depthIsFresh(sample, stamp) or depth.at >= sample.at) then
        local cost, units = FC.Planner.DirectCost({}, itemID, quantity, {[itemID] = depth.book},
            {maxUnitPrice = maxUnitPrice})
        if cost and units == quantity then return {totalCopper = cost, quantity = units}, true end
        return nil, true
    end
    if depthIsFresh(sample, stamp) and sample.quantity == quantity then return sample, true end
end

function Logistics.GetRecipePriceItems(recipeID, itemID)
    local catalog = FC.Catalog.Snapshot()
    local recipe = recipeID and catalog.recipesById[recipeID]
    local enchanting = recipe and recipe.outputKind == "enchant"
    local output = not enchanting and (itemID or recipe and recipe.outputItemID) or nil
    if not output and not enchanting then return end
    local items = inputsFor(catalog, recipe, output, FC.state.characterKey)
    return items, output, recipe
end

function Logistics.ScanAuctionPrices(args, callback)
    local auction = _G.FluxAuctionRestock
    local exactListings = args.exactListings and auction and type(auction.ScanLogisticsEquipmentBooks) == "function"
    local scanBooks = auction and (exactListings and auction.ScanLogisticsEquipmentBooks or auction.ScanLogisticsBooks)
    if type(scanBooks) ~= "function" then return false, "unavailable" end
    if priceScan or Logistics.IsWorkflowBusy() then return false, "busy" end
    local items, output, recipe
    if args.finishedOnly then items, output = {args.itemID}, args.itemID
    else items, output, recipe = Logistics.GetRecipePriceItems(args.recipeId, args.itemID) end
    if not items then return false, FC.L.observationLimit end
    local scan = {recipeId = args.recipeId, output = output, items = {}, books = {},
        onClose = args.exactListings and callback or nil}
    for _, id in ipairs(items) do
        if id ~= output or not recipe or FC.Pricing.CanAuctionOutput(id, recipe.outputLink) then
            scan.items[#scan.items + 1] = id
        end
    end
    if #scan.items == 0 then return false, FC.L.auctionNoMaterials end
    local function finish(failure)
        priceScan = nil
        local found = next(scan.books) ~= nil
        local incomplete = failure ~= nil
        if found then
            for _, id in ipairs(scan.items) do
                local book = scan.books[id]
                if book then storeAuctionDepth(id, book, nil, exactListings) end
                if not book or not book.complete then incomplete = true end
            end
            if not args.finishedOnly then
                lastPriceScan = {recipeId = scan.recipeId, output = scan.output, at = marketTime()}
            end
        end
        callback(found, incomplete, failure)
    end
    local function scanBatch(first)
        if priceScan ~= scan then return end
        local batch, last = {}, math.min(first + 23, #scan.items)
        for index = first, last do batch[#batch + 1] = scan.items[index] end
        return scanBooks(batch, function(books, failure)
            if priceScan ~= scan then return end
            for _, id in ipairs(batch) do
                if type(books) == "table" and books[id] then scan.books[id] = books[id] end
            end
            scan.failure = scan.failure or failure
            if last == #scan.items or failure == "openAH" or failure == "otherSearch" then
                finish(scan.failure)
                return
            end
            local function scanNext()
                if priceScan ~= scan then return end
                local ok, reason = scanBatch(last + 1)
                if not ok then finish(reason or scan.failure or "loading") end
            end
            if C_Timer and C_Timer.After then C_Timer.After(0, scanNext) else scanNext() end
        end, exactListings and args.replaces or nil)
    end
    priceScan = scan
    local ok, reason = scanBatch(1)
    if not ok then priceScan = nil end
    return ok, reason
end

function Logistics.ScanFinishedPurchasePrice(itemID, itemLink, callback, exactListings, replaces)
    local modern, legacy = _G.AuctionHouseFrame, _G.AuctionFrame
    if not (modern and modern:IsShown() or legacy and legacy:IsShown())
        or FC.Network.CanAuctionItem(itemID, itemLink) ~= true then return false end
    local book = Logistics.GetObservedAuctionBook(itemID)
    if book and book.complete and not exactListings then return false end
    return Logistics.ScanAuctionPrices({itemID = itemID, finishedOnly = true, exactListings = exactListings,
        replaces = replaces}, callback)
end

local function auctionDepthFor(args, itemID, items)
    if args.bagsOnly or args.directMaximum then return end
    local now = marketTime()
    local checked = depthIsFresh(lastPriceScan, now) and lastPriceScan.output == itemID and lastPriceScan.recipeId == args.recipeId
    local depth, incomplete = {}, false
    for _, id in ipairs(items) do
        if id ~= itemID or not args.recipeId then
            local book = observedAuctionBook(id, now)
            if book then depth[id] = book else incomplete = incomplete or checked == true end
        end
    end
    return next(depth) and depth or nil, incomplete
end

local function reservesObservedOffer(_, requirement)
    return requirement.offerId
end

local function stockpileAllowsBankUse(itemID, restock, crafting)
    local stockpile = FC.Stockpile
    local saved = stockpile and stockpile.GetPolicy and stockpile.GetPolicy(itemID)
    if not saved or not saved.enabled then return true end
    return (not restock or saved.allowRestock ~= false) and (not crafting or saved.allowCrafting ~= false)
end

local function observationsFor(items, actor, demand, replaces, bankDestinationItem, rootItemID)
    local owner = policy()
    local acquisitions = {}
    if not owner or not owner.GetAcquisitions then return acquisitions end
    local reserved, liveOffers = {}, false
    for _, entry in ipairs(FC.Queue.GetRequirements(nil, reservesObservedOffer)) do
        if entry.job ~= replaces and entry.offerId then
            reserved[entry.offerId] = (reserved[entry.offerId] or 0) + entry.quantity
        end
    end
    for _, itemID in ipairs(items) do
        local offers = {}
        for _, offer in ipairs(owner.GetAcquisitions(itemID, actor) or {}) do
            if offer.availableUnits and reserved[offer.offerId] then
                offer.availableUnits = math.max(0, offer.availableUnits - reserved[offer.offerId])
            end
            local bankAllowed = itemID ~= bankDestinationItem and (not demand or itemID ~= demand.itemID
                or not demand.countBank and demand.bankRestock)
            if offer.kind ~= "bank" or bankAllowed
                and stockpileAllowsBankUse(itemID, demand ~= nil and itemID == rootItemID, itemID ~= rootItemID) then
                offers[#offers + 1] = offer
                liveOffers = true
            end
        end
        acquisitions[itemID] = offers
    end
    return acquisitions, liveOffers
end

local function browsePlan(request, catalog, recipe, pause)
    if draftCatalog ~= catalog then draftCatalog, recentDrafts, draftOrder = catalog, {}, {} end
    local id = recipe.id
    local previous = recentDrafts[id]
    local plan = FC.Planner.Preview(request, previous, pause)
    -- A newer catalog may have completed its own search while this one slept.
    if draftCatalog ~= catalog then return plan end
    if previous == plan then return plan end
    if not previous then
        if #draftOrder >= DRAFT_LIMIT then recentDrafts[table.remove(draftOrder, 1)] = nil end
        draftOrder[#draftOrder + 1] = id
    end
    recentDrafts[id] = plan
    return plan
end

local function maximumBagsPlan(request, recipe, maximum)
    local limit = math.min(maximum, 999)
    local selected = request.rootReagentChoice
    local reagents = selected and selected.reagents or recipe.reagents
    if type(reagents) == "table" and #reagents == 0 and (selected or #(recipe.reagentChoices or {}) <= 1) then
        limit = 1
    end
    local capacityBounded
    local function probe(crafts)
        request.quantity = crafts * recipe.yield
        local plan = FC.Planner.Preview(request)
        if plan.status == "ready" and #plan.requirements == 0 and plan.summary.executions == crafts
            and plan.summary.additionalCash == 0 then return plan end
        if plan.diagnostics and plan.diagnostics.bounded then capacityBounded = true end
        return nil, plan.blocker or FC.L.planner.bags
    end

    local best, reason = probe(1)
    if not best then return nil, reason end
    local low, high = 1, math.min(2, limit)
    while low < high do
        local plan = probe(high)
        if not plan then break end
        best, low = plan, high
        high = math.min(high * 2, limit)
    end
    while high - low > 1 do
        local middle = math.floor((low + high) / 2)
        local plan = probe(middle)
        if plan then best, low = plan, middle else high = middle end
    end
    if capacityBounded then best.summary.capacityBounded = true end
    return best
end

local function supplyLines(plan, choices, preferAccountStock, requiredStock)
    local stock, result, allocated = {}, {}, {}
    for _, allocation in ipairs(plan.allocations or {}) do
        local id = allocation.requirementId
        if id then allocated[id] = (allocated[id] or 0) + allocation.quantity end
    end
    for id, requirement in ipairs(plan.requirements or {}) do
        local source, choice = FC.Planner.GetSourceChoice(choices, requirement.itemID)
        local stockOnly = requirement.accountStock or requiredStock and requiredStock[id]
        if (requirement.kind == "auction" or requirement.kind == "manual"
            or (preferAccountStock or stockOnly) and requirement.kind == "vendor") and source == "auto"
            and not choice.ignoreOwned and choice.useOwned ~= false then
            local quantity = allocated[requirement.requirementId] or requirement.quantity
            local lines = stockOnly and stock or result
            lines[#lines + 1] = {id = id, itemID = requirement.itemID, quantity = quantity,
                stockOnly = stockOnly}
        end
    end
    for _, line in ipairs(result) do stock[#stock + 1] = line end
    return stock
end

local function resolvePlanStock(plan, request, data, active, reservations, lines)
    local network = FC.Network
    local held = {}
    for key, quantity in pairs(reservations) do held[key] = quantity end
    for _, allocation in ipairs(plan.allocations or {}) do
        if allocation.kind == "owned" then
            local key = network.SupplyStockKey(active.key, "bags", allocation.itemID)
            held[key] = (held[key] or 0) + allocation.quantity
        end
    end
    return network.ResolveSupply(data, active.key, lines, request.now, held, nil, {localPickups = true})
end

local function verifyPreferredCrafts(plan, request, chosenRecipes, data, active, reservations)
    local byID, craftTasks, requiredStock = {}, {}, {}
    for _, task in ipairs(plan.tasks or {}) do byID[task.taskId] = task end
    local function include(task)
        if craftTasks[task.taskId] then return end
        craftTasks[task.taskId] = true
        for _, dependencyID in ipairs(task.dependencies or {}) do
            local dependency = byID[dependencyID]
            if dependency then include(dependency) end
        end
    end
    local found = {}
    for _, task in ipairs(plan.tasks or {}) do
        local itemID = task.outputItemID and tostring(task.outputItemID)
        if itemID and chosenRecipes[itemID] == task.recipeId then
            found[itemID] = true
            include(task)
        end
    end
    for itemID in pairs(chosenRecipes) do if not found[itemID] then return end end
    for id, requirement in ipairs(plan.requirements or {}) do
        if requirement.kind ~= "bank" then
            for consumerID in pairs(requirement.consumers or {}) do
                if craftTasks[consumerID] then requiredStock[id] = true; break end
            end
        end
    end
    local lines = supplyLines(plan, request.choices, false, requiredStock)
    local resolved = resolvePlanStock(plan, request, data, active, reservations, lines).requirements
    for id in pairs(requiredStock) do
        if not resolved[id] or resolved[id].remaining > 0 then return end
    end
    return requiredStock
end

local function preferSuppliedLocalCrafts(plan, request, data, active, reservations, preferAccountStock, pause)
    local choices, chosenRecipes, requiredStock = {}, {}, nil
    for key, choice in pairs(request.choices) do choices[key] = choice end
    for _, line in ipairs(supplyLines(plan, request.choices, preferAccountStock)) do
        local itemKey = tostring(line.itemID)
        if not (FC.Essences and FC.Essences.IsRelatedItem(line.itemID))
            and not plan.requirements[line.id].accountStock
            and not (request.accountIntermediateStock and request.accountIntermediateStock[line.itemID])
            and not chosenRecipes[itemKey] then
            local _, choice = FC.Planner.GetSourceChoice(request.choices, line.itemID)
            local recipes = FC.Planner.GetProducingRecipes(request.catalog, line.itemID, request.characterKey, choice.recipeId)
            for _, recipe in ipairs(recipes) do
                local quantity = recipe.yield and recipe.yield > 0 and math.ceil(line.quantity / recipe.yield)
                local needs, valid = {}, quantity and type(recipe.reagents) == "table"
                for _, reagent in ipairs(valid and recipe.reagents or {}) do
                    if not reagent.itemID or not reagent.quantity or reagent.itemID == line.itemID then
                        valid = false; break
                    end
                    needs[reagent.itemID] = (needs[reagent.itemID] or 0) + quantity * reagent.quantity
                end
                local inputs = {}
                for itemID, count in pairs(needs) do
                    local bags = request.inventory
                    local missing = count - (bags[itemID] or bags[tostring(itemID)] or 0)
                    if missing > 0 then
                        inputs[#inputs + 1] = {id = itemID, itemID = itemID, quantity = missing, stockOnly = true}
                    end
                end
                if valid and #inputs > 0 then
                    table.sort(inputs, function(a, b) return a.itemID < b.itemID end)
                    local supply = FC.Network.ResolveSupply(data, active.key, inputs, request.now, reservations, nil, {localPickups = true})
                    for _, input in ipairs(inputs) do
                        if not supply.requirements[input.id] or supply.requirements[input.id].remaining > 0 then
                            valid = false; break
                        end
                    end
                    if valid then
                        local oldChoice, oldNumericChoice = choices[itemKey], choices[line.itemID]
                        choices[line.itemID] = nil
                        choices[itemKey], chosenRecipes[itemKey] = {source = "make", recipeId = recipe.id}, recipe.id
                        local revisedRequest = {}
                        for key, value in pairs(request) do revisedRequest[key] = value end
                        revisedRequest.choices = choices
                        local revised = FC.Planner.Preview(revisedRequest, nil, pause)
                        local verified = revised and revised.status ~= "blocked"
                            and verifyPreferredCrafts(revised, request, chosenRecipes, data, active, reservations)
                        if verified then
                            plan, requiredStock = revised, verified
                            break
                        end
                        choices[itemKey], chosenRecipes[itemKey] = oldChoice, nil
                        if line.itemID ~= itemKey then choices[line.itemID] = oldNumericChoice end
                    end
                end
            end
        end
    end
    return plan, requiredStock
end

local function networkSupplyContext(args, recipe)
    local network, orders = FC.Network, FC.NetworkOrders
    if not network or not network.ResolveSupply or not orders or not orders.GetSupplyReservations
        or not recipe or args.bagsOnly or args.demand or args.disableNetworkSupply then return end
    local data = network.Snapshot()
    local active = data.activeCharacter
    if active and active.scopeVerified then
        return data, orders.GetSupplyReservations(args.refreshStock and args.replaces or nil)
    end
end

local function observeAccountEssences(request, args, recipe, items)
    local essences, network = FC.Essences, FC.Network
    if not (essences and network and network.TransferSources) then return end
    local data, reservations, availability
    for _, itemID in ipairs(items) do
        if essences.IsRelatedItem(itemID) then
            if not data then
                data, reservations = networkSupplyContext(args, recipe)
                if not data then return end
            end
            local quantity = 0
            for _, source in ipairs(network.TransferSources(data, itemID, data.activeCharacter.key,
                request.now, reservations)) do
                quantity = quantity + source.quantity
            end
            if quantity > 0 then
                availability = availability or {}
                availability[itemID] = quantity
            end
        end
    end
    request.accountEssences = availability
    return data, reservations
end

local function accountIntermediateStock(plan, request, data, active, reservations)
    local lines, quantities = {}, {}
    local function add(itemID, quantity)
        if itemID and itemID ~= plan.rootItemID and quantity > 0
            and not (FC.Essences and FC.Essences.IsRelatedItem(itemID)) then
            quantities[itemID] = (quantities[itemID] or 0) + quantity
        end
    end
    for _, allocation in ipairs(plan.allocations or {}) do
        if allocation.kind == "production" and allocation.consumerTaskId then
            add(allocation.itemID, allocation.quantity)
        end
    end
    for _, line in ipairs(supplyLines(plan, request.choices, true)) do
        if not plan.requirements[line.id].accountStock
            and #FC.Planner.GetProducingRecipes(request.catalog, line.itemID, request.characterKey) > 0 then
            add(line.itemID, line.quantity)
        end
    end
    for itemID, quantity in pairs(quantities) do
        lines[#lines + 1] = {id = itemID, itemID = itemID, quantity = quantity, stockOnly = true}
    end
    if #lines == 0 then return end
    table.sort(lines, function(left, right) return left.itemID < right.itemID end)
    local found = resolvePlanStock(plan, request, data, active, reservations, lines).requirements
    local availability = {}
    for itemID, supply in pairs(found) do
        if supply.covered > 0 then availability[itemID] = supply.covered end
    end
    if next(availability) then return availability end
end

local function planNetworkSupply(plan, request, args, recipe, data, reservations, retryWithoutAccountStock)
    if plan.status ~= "sourcing" and plan.status ~= "ready" then return plan end
    if not data then data, reservations = networkSupplyContext(args, recipe) end
    if not data then return plan end
    local active = data.activeCharacter
    if not retryWithoutAccountStock then
        request.accountIntermediateStock = accountIntermediateStock(plan, request, data, active, reservations)
        if request.accountIntermediateStock then
            local revised = FC.Planner.Preview(request, nil, args.pauseSearch)
            if revised.status ~= "blocked" then plan = revised else request.accountIntermediateStock = nil end
        end
    end
    if plan.status ~= "sourcing" then return plan end
    local requiredStock
    plan, requiredStock = preferSuppliedLocalCrafts(plan, request, data, active, reservations, args.preferAccountStock, args.pauseSearch)
    local lines = supplyLines(plan, request.choices, true, requiredStock)
    if #lines == 0 then return plan end
    local resolved = resolvePlanStock(plan, request, data, active, reservations, lines)
    local routes, resized = {}, {}
    for _, line in ipairs(lines) do
        local supply = resolved.requirements[line.id]
        if plan.requirements[line.id].accountStock and (not supply or supply.covered < line.quantity) then
            request.accountEssences, request.accountIntermediateStock = nil, nil
            return planNetworkSupply(FC.Planner.Preview(request, nil, args.pauseSearch), request, args, recipe,
                data, reservations, true)
        end
        if supply and supply.covered > 0 then
            local requirement = plan.requirements[line.id]
            supply.requirementId = requirement.requirementId
            routes[line.id] = supply
            -- A transfer can deliver the exact inputs even when the preview priced a full auction stack.
            if requirement.kind ~= "vendor" and line.quantity < requirement.quantity then
                local exact = {}
                for key, value in pairs(requirement) do exact[key] = value end
                exact.quantity = line.quantity
                resized[line.id] = exact
            end
        end
    end
    if not next(routes) then return plan end
    local routed = {networkSupply = routes}
    for key, value in pairs(plan) do routed[key] = value end
    if next(resized) then
        routed.requirements = {}
        for index, requirement in ipairs(plan.requirements) do
            routed.requirements[index] = resized[index] or requirement
        end
    end
    return routed
end

do
    local refreshing, scheduled

    local function untouchedVendorLines(queue, orders, procurement, job)
        local lines = {}
        for _, line in ipairs(supplyLines(job, job.goal.sourceChoices, true)) do
            local id = line.id
            local requirement = job.requirements[id]
            if requirement.kind == "vendor" and not (job.networkSupply and job.networkSupply[id])
                and not (job.networkSupplyCommitted and job.networkSupplyCommitted[id])
                and not queue.GetAcquisition(job, id)
                and (requirement.vendorIssuedUnits or 0) == 0 and (requirement.vendorIssuedCopper or 0) == 0
                and (requirement.auctionAwaiting or 0) == 0 and (requirement.auctionSpent or 0) == 0
                and line.quantity > 0 and queue.AcquisitionRemaining(job, requirement) == line.quantity
                and not (procurement and procurement.HasReceipts and procurement.HasReceipts(job, id))
                and #orders.GetLinkedSupply(job.id, id) == 0 then
                lines[#lines + 1] = line
            end
        end
        return lines
    end

    function Logistics.RefreshVendorStock()
        local state, queue, network, orders = FC.state, FC.Queue, FC.Network, FC.NetworkOrders
        if refreshing or not (state and state.ready and queue and queue.GetOpenJobs and queue.GetAcquisition
            and network and network.Snapshot and network.ResolveSupply and orders and orders.CreateSupplyChain
            and orders.GetLinkedSupply and orders.GetSupplyReservations) then return false end

        local data, reservations, routed
        local request = {now = GetServerTime and GetServerTime() or type(time) == "function" and time() or nil}
        refreshing = true
        for _, job in ipairs(queue.GetOpenJobs()) do
            if job.status == "queued" and job.characterKey == state.characterKey and job.build == tostring(state.build)
                and job.goal and not (job.goal.networkOrderID or job.goal.demandId or job.acquisition
                    or job.goal.stockpileVendorOffer or job.invalidatedAfterAction
                    or job.invalidatedActiveTask or queue.IsClearing(job)) then
                local lines = untouchedVendorLines(queue, orders, FC.Procurement, job)
                if #lines > 0 then
                    data = data or network.Snapshot()
                    local active = data and data.activeCharacter
                    if not active or not active.scopeVerified then break end
                    reservations = reservations or orders.GetSupplyReservations()
                    local resolved = resolvePlanStock(job, request, data, active, reservations, lines)
                    for _, line in ipairs(lines) do
                        local id = line.id
                        local proposal = resolved.requirements[id]
                        if proposal and proposal.covered > 0 then
                            proposal.requirementId = job.requirements[id].requirementId
                            local previous = job.networkSupply
                            job.networkSupply = previous or {}
                            job.networkSupply[id] = proposal
                            if orders.CreateSupplyChain(job.id, id, proposal.routes) then
                                routed, reservations = true, nil
                            else
                                job.networkSupply[id] = nil
                                job.networkSupply = previous
                            end
                        end
                    end
                end
            end
        end
        refreshing = nil
        return routed == true
    end

    function Logistics.ScheduleVendorStockRefresh()
        if scheduled or not (FC.NetworkOrders and FC.NetworkOrders.CreateSupplyChain) then return end
        local function refresh()
            scheduled = nil
            Logistics.RefreshIntermediateStock()
            Logistics.RefreshVendorStock()
        end
        if C_Timer and C_Timer.After then scheduled = true; C_Timer.After(0, refresh)
        else refresh() end
    end
end

local function pendingStockRecipe(task, job, catalog, actor)
    local read = FC.Catalog.GetRecipeForQueue
    local recipe = read and read(task.recipeId, catalog) or catalog.recipesById[task.recipeId]
    if recipe and recipe.id == task.recipeId and recipe.learned == true and recipe.completeness == "complete"
        and recipe.characterKey == actor and tostring(recipe.build) == job.build and recipe.outputKind == "item"
        and recipe.professionId == task.professionId and recipe.outputItemID == task.outputItemID then
        return recipe
    end
end

local function untouchedStockTask(task, actor)
    return task and task.status == "pending" and not task.kind and task.outputKind == "item"
        and (not task.actorKey or task.actorKey == actor) and not task.inFlight
        and type(task.remainingExecutions) == "number" and task.remainingExecutions > 0
        and task.remainingExecutions == task.executions and (task.completedExecutions or 0) == 0
        and type(task.yield) == "number" and task.yield > 0
end

local function pendingProductionClaims(job, actor)
    local indexes, claims = {}, {}
    for index, task in ipairs(job.tasks) do
        if task.taskId then indexes[task.taskId] = index end
    end
    for _, allocation in ipairs(job.allocations) do
        local producer, consumer = allocation.producerTaskId, allocation.consumerTaskId
        if producer and claims[producer] ~= false then
            local earlier, later = indexes[producer], indexes[consumer]
            local source = earlier and job.tasks[earlier]
            local quantity = allocation.quantity
            if allocation.kind == "production" and not allocation.goal and later and earlier and earlier < later
                and untouchedStockTask(job.tasks[later], actor) and source.outputItemID == allocation.itemID
                and (not allocation.actorKey or allocation.actorKey == actor)
                and type(quantity) == "number" and quantity > 0 and quantity % 1 == 0 then
                local demand = claims[producer] or {total = 0, consumers = {}}
                demand.total = demand.total + quantity
                demand.consumers[consumer] = (demand.consumers[consumer] or 0) + quantity
                claims[producer] = demand
            else
                claims[producer] = false
            end
        end
    end
    return claims
end

local function stockCastsAfterShortages(task, shortages)
    local remaining = task.remainingExecutions
    if not shortages then return remaining end
    local items = {}
    for _, input in ipairs(task.inputs or {}) do
        if shortages[input.itemID] and type(input.quantity) == "number" then
            items[input.itemID] = (items[input.itemID] or 0) + input.quantity
        end
    end
    local casts = remaining
    for itemID, quantity in pairs(items) do
        local perCast = quantity / remaining
        if perCast > 0 and perCast % 1 == 0 then
            casts = math.min(casts, math.max(0, remaining - math.ceil(shortages[itemID] / perCast)))
        end
    end
    return casts
end

local function pendingStockCasts(job, root, catalog, actor, output)
    local claims, shortages = pendingProductionClaims(job, actor), {}
    for _, task in ipairs(job.tasks) do
        local remaining, yield = task.remainingExecutions, task.yield
        local casts = remaining
        if untouchedStockTask(task, actor) then
            casts = stockCastsAfterShortages(task, shortages[task.taskId])
            local demand = claims[task.taskId]
            if demand and demand.total <= remaining * yield then
                local recipe = pendingStockRecipe(task, job, catalog, actor)
                if recipe then
                    local mastery = output.GetGuaranteedMasteryOutput(recipe)
                    local currentYield = mastery and math.min(yield, mastery.outputMin) or yield
                    local missing = demand.total - casts * currentYield
                    if missing > 0 then
                        local itemID = task.outputItemID
                        -- Each consumer's craft limit protects the other consumers' full remaining holds.
                        for consumer, quantity in pairs(demand.consumers) do
                            local inputs = shortages[consumer] or {}
                            inputs[itemID] = (inputs[itemID] or 0) + math.min(quantity, missing)
                            shortages[consumer] = inputs
                        end
                    end
                end
            end
        end
        if task == root then return casts end
    end
    return root.remainingExecutions
end

local function pendingStockCoverage(job, catalog, actor)
    local queue = FC.Queue
    local covered = queue.OutstandingOutput(job) + queue.PendingCarriedSurplus(job)
    local output = FC.CraftOutput
    local destination = job.goal.destination
    if covered <= 0 or not (output and output.GetGuaranteedMasteryOutput)
        or job.characterKey ~= actor or job.build ~= tostring(FC.state.build)
        or destination.actorKey ~= actor or destination.locationKey ~= "bags"
        or (job.status ~= "queued" and job.status ~= "paused")
        or job.invalidatedAfterAction or job.invalidatedActiveTask or job.acquisition
        or type(job.allocations) ~= "table" then return covered end

    local root
    for _, task in ipairs(job.tasks or {}) do
        if task.outputItemID == job.rootItemID then
            if root or task.recipeId ~= job.rootRecipeId or task.kind or task.status ~= "pending"
                or task.outputKind ~= "item" or task.actorKey and task.actorKey ~= actor then return covered end
            root = task
        end
    end
    if not root or type(root.yield) ~= "number" or type(root.remainingExecutions) ~= "number" then return covered end
    local allocatedToGoal
    for _, allocation in ipairs(job.allocations) do
        if allocation.producerTaskId == root.taskId then
            if not allocation.goal then return covered end
            allocatedToGoal = true
        end
    end
    if not allocatedToGoal then return covered end

    local recipe = pendingStockRecipe(root, job, catalog, actor)
    if not recipe then return covered end
    local mastery = output.GetGuaranteedMasteryOutput(recipe)
    local currentYield = mastery and math.min(root.yield, mastery.outputMin) or root.yield
    local currentCasts = pendingStockCasts(job, root, catalog, actor, output)
    -- Only future production changes. Keep settled output and other sources in the forecast.
    local lostOutput = root.remainingExecutions * root.yield - currentCasts * currentYield
    return math.max(0, covered - lostOutput)
end

function Logistics.GetCarriedCraftAllowance(stockpile, itemID, quantity, receipts)
    local available = stockpile.AvailableForCraft(itemID, quantity)
    if available >= quantity or not receipts or not stockpile.GetPolicy then return available end
    local rule = stockpile.GetPolicy(itemID)
    local costs = Flux and Flux.AcquisitionCosts
    local adapter = FC.InventoryAdapter
    local identity = rule and costs and costs.GetIdentity(rule.link)
    local variant = identity and adapter.CraftVariantKey and adapter.CraftVariantKey(itemID, rule.link)
    local matching = variant and adapter.CountVariant and adapter.CountVariant(itemID, variant)
    if type(matching) ~= "number" or matching < 0 then return available end
    -- The native craft can choose any carried stack of this item. Only relax
    -- the local reserve when no protected copies can be selected.
    if matching == 0 or rule.allowCrafting ~= false and (receipts[identity] or 0) >= matching then
        return quantity
    end
    return available
end

function Logistics.Preview(args, catalog)
    catalog = catalog or FC.Catalog.Snapshot()
    local recipe = args.recipeId and catalog.recipesById[args.recipeId]
    local actor, intent = FC.state.characterKey, args.intent or "additional"
    local destination = args.destination or {actorKey = actor, locationKey = "bags"}
    local quality = recipe and recipe.qualityID
    local exactVariant = quality or (recipe and recipe.recipeLevel)
    local exactStock = exactVariant and intent == "stockUpTo"
    local exactDestinationReason = quality and FC.L.catalog.qualityAdditional or FC.L.catalog.levelAdditional
    if exactVariant and (intent ~= "additional" and not exactStock or args.demand
        or args.networkOrderID or args.outputDisposition == "deliver") then return nil, exactDestinationReason end
    if quality and (type(destination) ~= "table" or destination.actorKey ~= actor or destination.locationKey ~= "bags"
        or args.itemID and args.itemID ~= recipe.outputItemID or args.auctionRestock) then return nil, exactDestinationReason end
    if exactStock and (type(destination) ~= "table" or destination.actorKey ~= actor or destination.locationKey ~= "bags"
        or args.directMaximum or args.availableMaximum or args.auctionRestock
        or args.outputDisposition and args.outputDisposition ~= "keep") then
        return nil, exactDestinationReason
    end
    local enchanting = recipe and recipe.outputKind == "enchant"
    local requestedCasts, requestedQuantity = args.requestedCasts, args.quantity
    if requestedCasts ~= nil then
        if type(requestedCasts) ~= "number" or requestedCasts < 1 or requestedCasts > 9999 or requestedCasts % 1 ~= 0
            or not recipe or recipe.outputKind ~= "item" or args.intent and args.intent ~= "additional"
            or args.availableMaximum or args.directMaximum or args.demand then return nil, FC.L.quantityError end
        if type(recipe.yield) ~= "number" or recipe.yield < 1 or recipe.yield >= math.huge or recipe.yield % 1 ~= 0 then
            return nil, FC.L.yieldUnknown
        end
        requestedQuantity = requestedCasts * recipe.yield
    end
    local itemID = not enchanting and (args.itemID or recipe and recipe.outputItemID) or nil
    if enchanting then
        if args.itemID or args.directMaximum or args.availableMaximum or args.demand
            or args.intent and args.intent ~= "additional"
            or args.destination and (destination.locationKey ~= "bags" or destination.actorKey ~= actor) then
            return nil, FC.L.enchanting.unavailable
        end
    elseif not itemID then return nil, recipe and recipe.blocker or FC.L.pickRecipe end
    local items, links, timedRecipe
    local rootReagentChoice = (args.availableMaximum or enchanting) and args.reagentChoice
    if args.directMaximum and recipe then
        items = FC.Planner.DirectReagentItems(recipe)
        items[#items + 1] = itemID
        links = {[itemID] = recipe.outputLink}
    else
        items, links, timedRecipe = inputsFor(catalog, recipe, itemID, actor, nil, rootReagentChoice)
    end
    local comparisonLimited
    if not items and type(args.choices) == "table" and next(args.choices) then
        -- Keep the wider material snapshot when it fits, since the graph
        -- compares against routes that the player chose not to use.
        items, links, timedRecipe = inputsFor(catalog, recipe, itemID, actor, args.choices, rootReagentChoice)
        comparisonLimited = true
    end
    if not items then return nil, FC.L.observationLimit end
    local counts, reason = FC.InventoryAdapter.Snapshot(items)
    if not counts then return nil, reason end
    local settings = Logistics.GetSettings()
    local inventory = FC.Queue.AvailableInventory(counts, args.replaces, args.batchOrders, args.networkOrderID)
    local stockpile = FC.Stockpile
    if recipe and stockpile then
        local orders = FC.NetworkOrders
        local receipts = args.networkOrderID and orders and orders.GetReceivedCraftStock
            and orders.GetReceivedCraftStock(args.networkOrderID)
        for id, quantity in pairs(inventory) do
            local reagentID = tonumber(id)
            if reagentID ~= itemID then
                inventory[id] = Logistics.GetCarriedCraftAllowance(stockpile, reagentID, quantity, receipts and receipts[reagentID])
            end
        end
    end
    local adapter = FC.InventoryAdapter
    local outputVariant = exactVariant and adapter.CraftVariantKey and adapter.CraftVariantKey(itemID, recipe.outputLink)
    if quality and (not outputVariant or outputVariant ~= recipe.outputVariantKey) then return nil, FC.L.catalog.qualityVariant end
    local variantStock
    if exactStock then
        local carried = outputVariant and adapter.CountVariant and adapter.CountVariant(itemID, outputVariant)
        if carried == nil then
            return nil, quality and FC.L.catalog.qualityStockUnverified or FC.L.catalog.levelStockUnverified
        end
        -- Item-ID-only holds may reserve copies of this exact variant.
        local reserved = FC.Queue.Reserved(args.replaces, args.batchOrders, args.networkOrderID)
        variantStock = {carried = math.max(0, carried - (reserved[tostring(itemID)] or 0)),
            committed = FC.Queue.OutstandingVariantOutput(recipe.id, itemID, outputVariant, args.replaces)}
    end
    local provider = FC.MarketAdapter or FC.AuctionatorAdapter
    local quotes, missing = {}, {}
    if exactVariant and provider then
        local scoped = {}
        for id, link in pairs(links or {}) do scoped[id] = link end
        scoped[itemID] = {itemLink = recipe.outputLink, requireExact = true}
        links = scoped
    end
    if provider then quotes, missing = provider.QuoteItems(items, links, settings.provider, settings.allowFallback) end
    if type(quotes) ~= "table" then quotes = {} end
    if exactVariant and (type(quotes[itemID]) ~= "table" or quotes[itemID].variantExact ~= true) then
        quotes[itemID] = nil
    end
    local auctionDepth, auctionDepthIncomplete = auctionDepthFor(args, itemID, items)
    local acquisitions, liveOffers
    if args.bagsOnly then acquisitions = {}
    else
        local bankDestinationItem = args.destination and args.destination.locationKey == "bank" and itemID or nil
        acquisitions, liveOffers = observationsFor(items, actor, args.demand, args.replaces, bankDestinationItem, itemID)
    end
    local vendorEstimates = {}
    local owner = policy()
    if owner and owner.GetVendorPriceEstimate then
        for _, id in ipairs(items) do vendorEstimates[id] = owner.GetVendorPriceEstimate(id) end
    end
    local autoBuyVendor = settings.autoBuyVendor ~= false and args.autoBuyVendor ~= false
    local covered = {}
    if intent == "stockUpTo" and not exactStock then
        -- Pending production stays distinct from physical bags. The accepted
        -- goal and any unallocated guaranteed batch units can cover this target.
        for _, job in ipairs(FC.Queue.GetOpenJobs()) do
            local goal = job.goal
            if job ~= args.replaces and goal and job.rootItemID == itemID
                and goal.destination and goal.destination.actorKey == destination.actorKey
                and goal.destination.locationKey == destination.locationKey then
                covered[itemID] = (covered[itemID] or 0) + pendingStockCoverage(job, catalog, actor)
            end
        end
    end
    local now = GetServerTime and GetServerTime() or type(time) == "function" and time() or nil
    local request = {
        catalog = catalog, rootRecipeId = args.recipeId, rootItemID = itemID, quantity = requestedQuantity,
        characterKey = actor, intent = intent, destination = destination,
        inventory = inventory, quotes = quotes, acquisitions = acquisitions,
        auctionDepth = auctionDepth, auctionDepthIncomplete = auctionDepthIncomplete,
        vendorEstimates = vendorEstimates,
        unitCaps = args.demand and {[itemID] = tonumber(args.demand.maxPrice)},
        committedCoverage = covered, outputVariant = outputVariant, variantStock = variantStock,
        choices = args.choices or {}, rootReagentChoice = args.reagentChoice,
        bagsOnly = args.bagsOnly,
        inspectUnavailable = args.inspectUnavailable == true,
        deferRecipeRequirements = args.deferRecipeRequirements == true,
        objective = args.availableMaximum and "cash" or settings.objective or "value",
        limits = args.limits, now = now,
        revisions = {
            catalog = catalog.revision,
            inventory = FC.InventoryAdapter.GetRevision() .. "/" .. FC.Queue.GetRevision(),
            policy = {autoBuyVendor = autoBuyVendor, demandRevision = args.demand and args.demand.revision},
        },
    }
    local plan, quantity = nil, requestedQuantity
    local account, reserved = observeAccountEssences(request, args, recipe, items)
    if args.directMaximum then
        local blocker
        plan, blocker = FC.Planner.PreviewDirect(request, args.directMaximum, args.reagentChoice)
        if not plan then return nil, blocker end
        plan.goal.directCraft = nil
        quantity = plan.summary.requested
    elseif args.availableMaximum then
        if not recipe or type(recipe.yield) ~= "number" or recipe.yield < 1 or recipe.yield % 1 ~= 0 then
            return nil, FC.L.yieldUnknown
        end
        local blocker
        plan, blocker = maximumBagsPlan(request, recipe, args.availableMaximum)
        if not plan then return nil, blocker end
        quantity = plan.summary.requested
    elseif args.browse and recipe and not timedRecipe and not liveOffers then
        plan = browsePlan(request, catalog, recipe, args.pauseSearch)
    else
        plan = FC.Planner.Preview(request, nil, args.pauseSearch)
    end
    plan = planNetworkSupply(plan, request, args, recipe, account, reserved)
    local bonusPolicy = recipe and not enchanting and args.bonusPolicy == "minimum" and "minimum" or nil
    if requestedCasts or bonusPolicy then
        local scoped, goal = {}, {}
        for key, value in pairs(plan) do scoped[key] = value end
        for key, value in pairs(plan.goal or {}) do goal[key] = value end
        scoped.goal, plan = goal, scoped
    end
    plan.goal = plan.goal or {}
    plan.goal.intent, plan.goal.quantity, plan.goal.destination = intent, quantity, destination
    plan.goal.requestedCasts = requestedCasts
    plan.goal.bonusPolicy = bonusPolicy
    plan.goal.actor = FC.state.actor
    plan.goal.inventorySource = FC.InventoryAdapter.GetStatus().source
    plan.goal.autoBuyVendor = autoBuyVendor
    plan.goal.auctionRestock = args.auctionRestock == true or nil
    local choices = args.choices or {}
    for chosenItem in pairs(choices) do
        local source, choice = FC.Planner.GetSourceChoice(choices, chosenItem)
        if source ~= "auto" or choice.recipeId or choice.ignoreOwned == true or choice.useOwned == false then
            plan.goal.sourceChoices = plan.goal.sourceChoices or {}
            local useOwned = choice.useOwned
            if type(useOwned) ~= "boolean" then useOwned = nil end
            plan.goal.sourceChoices[tostring(chosenItem)] = {source = source,
                recipeId = choice.recipeId and tostring(choice.recipeId), ignoreOwned = choice.ignoreOwned == true,
                useOwned = useOwned}
        end
    end
    for _, requirement in ipairs(plan.requirements or {}) do
        local choice = choices[requirement.itemID] or choices[tostring(requirement.itemID)]
        if requirement.kind == "auction" and type(choice) == "table"
            and type(choice.source) == "string" and choice.source:lower() == "buy" then
            plan.goal.auctionOnly = plan.goal.auctionOnly or {}
            plan.goal.auctionOnly[requirement.itemID] = true
        end
    end
    plan.goal.demandId = args.demand and args.demand.id
    plan.goal.ownerRevision = args.demand and args.demand.revision
    plan.goal.maxUnitPrice = args.demand and tonumber(args.demand.maxPrice)
    local profile = recipe and plan.rootRecipeId == recipe.id and recipe.outputProfile
    local projection = FC.Pricing.Project(plan,
        {saleQuote = itemID and quotes[itemID], outputLink = recipe and recipe.outputLink, outputProfile = profile})
    return plan, {
        catalog = catalog, counts = counts, inventory = inventory, quotes = quotes,
        acquisitions = acquisitions, projection = projection, now = now, missingQuotes = missing,
        vendorEstimates = vendorEstimates, comparisonLimited = comparisonLimited,
        auctionDepth = auctionDepth, auctionDepthIncomplete = auctionDepthIncomplete,
    }
end

do
    local refreshingStock

    function Logistics.RefreshIntermediateStock()
        local state, queue, orders = FC.state, FC.Queue, FC.NetworkOrders
        if refreshingStock or not (state and state.ready and queue and queue.CanRefreshStock
            and orders and orders.CanReplaceUntouchedJobSupply) then return false end
        refreshingStock = true
        local refreshed = false
        for _, job in ipairs(queue.GetOpenJobs()) do
            local intermediates = {}
            for _, allocation in ipairs(job.allocations or {}) do
                if allocation.kind == "production" and allocation.consumerTaskId and allocation.itemID ~= job.rootItemID then
                    intermediates[allocation.itemID] = true
                end
            end
            if next(intermediates) and queue.CanRefreshStock(job) then
                local goal = job.goal
                local args = {recipeId = job.rootRecipeId, quantity = goal.quantity, intent = goal.intent,
                    destination = goal.destination, choices = goal.sourceChoices, bonusPolicy = goal.bonusPolicy,
                    autoBuyVendor = goal.autoBuyVendor, requestedCasts = goal.requestedCasts, replaces = job, refreshStock = true}
                local function preview()
                    local plan, details = Logistics.Preview(args)
                    for index, supply in pairs(plan and plan.networkSupply or {}) do
                        local requirement = plan.requirements[index]
                        if requirement.accountStock and intermediates[requirement.itemID] and supply.covered > 0 then
                            return plan, details
                        end
                    end
                end
                local replacement = queue.AcceptCurrent(preview, job, true)
                if replacement then refreshed = true end
            end
        end
        refreshingStock = nil
        return refreshed
    end
end

function Logistics.PreviewEnchant(recipeID, quantity, choice, catalog)
    catalog = catalog or FC.Catalog.Snapshot()
    local recipe = recipeID and catalog.recipesById[recipeID]
    if not recipe or recipe.learned ~= true or recipe.outputKind ~= "enchant" then return nil, FC.L.pickRecipe end
    return Logistics.Preview({recipeId = recipeID, quantity = quantity, reagentChoice = choice,
        inspectUnavailable = true, deferRecipeRequirements = true}, catalog)
end

function Logistics.AcceptEnchant(recipeID, quantity, choice, reviewedPlan)
    local function matches(plan)
        return plan.outputKind == "enchant" and plan.rootRecipeId == recipeID and plan.summary
            and plan.summary.requested == quantity
    end
    local function currentPlan()
        local plan, details = Logistics.PreviewEnchant(recipeID, quantity, choice)
        if plan and plan.status ~= "blocked" and not matches(plan) then return nil, FC.L.enchanting.unavailable end
        return plan, details
    end
    if not reviewedPlan then return FC.Queue.AcceptCurrent(currentPlan) end
    if reviewedPlan.status == "blocked" then return nil, reviewedPlan.blocker end
    if not matches(reviewedPlan) then return nil, FC.L.enchanting.unavailable end
    return FC.Queue.Accept(reviewedPlan, currentPlan)
end

function Logistics.IsSameAuctionListing(first, second)
    return first ~= nil and second ~= nil and first.itemLink == second.itemLink
        and first.auctionID == second.auctionID and first.seller == second.seller
        and first.quantity == second.quantity and first.total == second.total
end

function Logistics.PlanStockpilePurchaseDelivery(itemID, link, key)
    local stockpile, inventory, orders = FC.Stockpile, FC.NetworkInventory, FC.NetworkOrders
    local account, costs = Flux and Flux.AccountInventory, Flux and Flux.AcquisitionCosts
    if type(key) ~= "string" or not key:match("^stockpile/[1-9]%d*/[1-9]%d*$")
        or not (inventory and inventory.GetCurrentActor and inventory.GetActor and orders and orders.SameWorld and account
            and account.GetAssignedStorageDestination and costs and stockpile and stockpile.GetPolicyForItem) then return end
    local identity = costs.GetIdentity(link)
    if not identity then return end
    local item = {itemID = itemID, link = link, identity = identity}
    local policy = stockpile.GetPolicyForItem(item)
    if not policy or key ~= ("stockpile/%d/%d"):format(itemID, policy.revision) then return end
    local owner = account.GetAssignedStorageDestination(item, policy)
    local active = inventory.GetCurrentActor()
    if not owner or not active or not owner.key or owner.current then return end
    local recipient = inventory.GetActorByProviderKey and inventory.GetActorByProviderKey(owner.key)
        or inventory.GetActor(owner.key)
    if not (recipient and recipient.key ~= active.key and orders.SameWorld(active, recipient)
        and not recipient.hidden and not recipient.stockUnverified
        and type(recipient.mailRecipient) == "string" and recipient.mailRecipient ~= "") then return end
    return {identity = identity, recipientKey = recipient.key, buyerKey = active.key}
end

function Logistics.QueueFinishedPurchase(itemID, quantity, itemLink, total, requestKey, listing, replaces, reviewed)
    local queue, stockpile = FC.Queue, FC.Stockpile
    local commodityReview = replaces and not listing and reviewed and reviewed.commodity == true
    local unitLimit, totalLimit
    if commodityReview then
        unitLimit, totalLimit = reviewed.maxUnitPrice, reviewed.maxTotalPrice
        if not (type(unitLimit) == "number" and unitLimit > 0 and unitLimit % 1 == 0
            and type(totalLimit) == "number" and totalLimit % 1 == 0 and totalLimit >= total) then
            return nil, FC.L.offerChanged
        end
    end
    local priceRevision = stockpile and stockpile.GetPurchasePriceRevision and stockpile.GetPurchasePriceRevision(requestKey)
    if replaces and (not stockpile or not stockpile.CanRefreshPurchase(replaces)
        or stockpile.GetPurchasePolicyKey(replaces, itemID) ~= requestKey) then return nil, FC.L.offerChanged end
    for _, job in ipairs(queue.GetOpenJobs()) do
        if not queue.IsClearing(job) and job.goal and job.goal.finishedPurchase == requestKey and job ~= replaces then
            if not replaces and job.goal.quantity == quantity and not job.goal.stockpileVendorOffer
                and (listing == nil and job.goal.stockpileListing == nil
                    or Logistics.IsSameAuctionListing(listing, job.goal.stockpileListing)) then return job, nil, false end
            return nil, FC.L.offerChanged
        end
    end
    local actor, version = FC.state.characterKey, queue.GetRevision()
    local function preview()
        if FC.state.characterKey ~= actor or FC.Network.CanAuctionItem(itemID, itemLink) ~= true then return end
        if replaces and (not stockpile.CanRefreshPurchase(replaces)
            or stockpile.GetPurchasePriceRevision(requestKey) ~= priceRevision
            or not stockpile.ValidatePurchase(requestKey, quantity, total, listing, replaces.id)) then return end
        local quote, book
        if listing then
            local observed = Logistics.GetObservedAuctionBook(itemID, true)
            if not observed or not observed.complete or observed.commodity
                or listing.quantity ~= quantity or listing.total ~= total
                or FC.Network.CanAuctionItem(itemID, listing.itemLink) ~= true then return end
            for _, lot in ipairs(observed.offers or {}) do
                if Logistics.IsSameAuctionListing(lot, listing) then
                    book = {itemID = itemID, complete = true, commodity = false, offers = {lot}}
                    break
                end
            end
            if not book then return end
        else
            local priceAt = FC.Pricing.PrepareAuctionPurchase(itemID, itemLink, Logistics.GetSettings(), true)
            if not priceAt then return end
            local cost, _, pricedQuote, observedBook = priceAt(quantity)
            if cost ~= total then return end
            quote, book = pricedQuote, observedBook
        end
        local plan = FC.Planner.Preview({rootItemID = itemID, characterKey = actor, quantity = quantity,
            destination = {actorKey = actor, locationKey = "bags"}, intent = "supply",
            choices = {[itemID] = {source = "Buy"}}, quotes = {[itemID] = quote},
            auctionDepth = book and {[itemID] = book}, limits = {states = 8000, craftChoices = 96},
            revisions = {policy = {finishedPurchase = requestKey, queue = version, listing = listing,
                stockpilePrice = priceRevision, stockpileUnitLimit = unitLimit, stockpileTotalLimit = totalLimit}}})
        local requirement = plan.requirements and plan.requirements[1]
        if plan.status ~= "sourcing" or #plan.requirements ~= 1 or requirement.kind ~= "auction"
            or requirement.quantity ~= quantity or requirement.maxTotalPrice ~= total then return end
        if listing then requirement.maxUnitPrice = math.ceil(total / quantity) end
        if commodityReview then
            -- A sampled commodity tier can disappear before the native offer is ready.
            -- Search within the reviewed policy bounds, then approve the live price.
            requirement.maxUnitPrice, requirement.maxTotalPrice = unitLimit, totalLimit
            plan.goal.stockpileCommodityReview = true
        end
        plan.goal.finishedPurchase, plan.goal.stockpileListing = requestKey, listing
        plan.goal.stockpileQuotePriceRevision = priceRevision
        if replaces and not replaces.goal.stockpileAwaitingQuote then
            plan.goal.stockpileRoute = replaces.goal.stockpileRoute
        else
            plan.goal.stockpileRoute = Logistics.PlanStockpilePurchaseDelivery(
                itemID, listing and listing.itemLink or itemLink, requestKey)
        end
        plan.goal.auctionOnly = {[itemID] = true}
        return plan
    end
    local plan = preview()
    if not plan then return nil, FC.L.offerChanged end
    local job, reason = queue.Accept(plan, preview, replaces)
    return job, reason, job ~= nil
end

function Logistics.PreviewAvailableCrafts(recipeID, maximum, choice, catalog)
    if type(maximum) ~= "number" or maximum < 1 or maximum >= math.huge or maximum % 1 ~= 0 then
        return nil, FC.L.quantityError
    end
    if choice and (type(choice) ~= "table" or type(choice.reagents) ~= "table") then
        return nil, FC.L.clients.staleReagents
    end
    return Logistics.Preview({recipeId = recipeID, availableMaximum = maximum, reagentChoice = choice,
        bagsOnly = true, autoBuyVendor = false}, catalog)
end

local function blocksWorkflow(action, allowPendingVendor)
    return action.status == "issued"
        and (not allowPendingVendor or action.kind ~= "vendor" or action.dispatching)
end

local function acquiring(allowPendingVendor)
    for _, job in ipairs(FC.Queue.GetAcquisitionJobs()) do
        local primary = job.acquisition
        if primary then
            if blocksWorkflow(primary, allowPendingVendor) then return true end
            if job.vendorAcquisitions then
                for _, action in pairs(job.vendorAcquisitions) do
                    if blocksWorkflow(action, allowPendingVendor) then return true end
                end
            end
        end
    end
    return false
end

local function hasRemoteVendorPurchase()
    local remote = FC.ProcurementVendor
    return remote and remote.HasPendingPurchase and remote.HasPendingPurchase()
end

function Logistics.IsWorkflowBusy(allowPendingVendor, fromRemoteVendor)
    local owner = policy()
    return priceScan ~= nil or acquiring(allowPendingVendor == true)
        or not fromRemoteVendor and hasRemoteVendorPurchase()
        or owner and owner.IsWorkflowBusy and owner.IsWorkflowBusy("planner") or false
end

local function craftBlocksPurchase(itemID)
    local execution = FC.Execution
    return execution and execution.BlocksPurchase and execution.BlocksPurchase(itemID)
end

function Logistics.IsPurchaseBlocked(itemID, allowPendingVendor, fromRemoteVendor)
    return craftBlocksPurchase(itemID) or Logistics.IsWorkflowBusy(allowPendingVendor, fromRemoteVendor)
end

local function readClock()
    return type(time) == "function" and time() or 0
end

local function currentEntry(entry, forDisplay)
    if entry and entry.procurementKey then return FC.Procurement.GetNeed(entry) ~= nil end
    local job, requirement = entry and entry.job, entry and entry.requirement
    local status = job and job.status
    return job and requirement and (status == "queued"
        or status == "running" and entry.kind ~= "bank" and not FC.Queue.IsClearing(job) and not job.invalidatedAfterAction
        or forDisplay and (status == "paused" or status == "running" or status == "uncertain"))
        and job.characterKey == FC.state.characterKey
        and job.build == tostring(FC.state.build) and FC.Queue.GetJob(job.id) == job
        and job.requirements[entry.id] == requirement and requirement.itemID == entry.itemID
        and (entry.kind == requirement.kind or requirement.kind == "manual" and entry.kind == "auction")
end

local function directRestockGoal(entry)
    local job, requirement = entry.job, entry.requirement
    if job.goal and job.goal.demandId and entry.itemID == job.rootItemID
        and (requirement.goalQuantity or 0) > 0 and not next(requirement.consumers or {}) then
        return job.goal.demandId
    end
end

local function bankStockpilePermits(entry)
    local goal = entry.job.goal
    local crafting = next(entry.requirement.consumers or {}) ~= nil
    local restock = goal and goal.demandId and entry.job.rootItemID == entry.itemID and not crafting
    return stockpileAllowsBankUse(entry.itemID, restock, crafting)
end

local function eligibleForRestock(demand, itemID)
    return (demand.units == "item" or demand.units == "items")
        and (demand.itemID == itemID or demand.tierKind and demand.eligible
            and demand.eligible(demand.tierKind, itemID))
end

local function destinationStock(demand, itemID, observed)
    -- Use the newest exact carried stock if no other location is counted.
    -- Keep the owner's combined observation for bags-plus-bank targets so a
    -- newer bag report does not count units that also remain in its bank cache.
    if not demand.tierKind and not demand.countBank and demand.itemID == itemID and observed then return observed end
    return demand.ready + demand.bank
end

local restockSourceOrder = {bank = 1, vendor = 2, auction = 3, manual = 4}

local function restockAllowance(entry, wanted, surface)
    local destination = entry.job.goal and entry.job.goal.destination
    if surface == "bank" and (not bankStockpilePermits(entry)
        or destination and destination.locationKey == "bank" and entry.itemID == entry.job.rootItemID) then return 0 end
    local id = directRestockGoal(entry)
    if not id or wanted == 0 then return wanted end
    local demand = Logistics.GetDemand(id)
    if not demand or not eligibleForRestock(demand, entry.itemID)
        or surface == "bank" and (demand.countBank or not demand.bankRestock) then return 0 end
    local room = demand.target - destinationStock(demand, entry.itemID, FC.InventoryAdapter.Count(entry.itemID))
    if room <= 0 then return 0 end
    local free = room - demand.covered
    if free >= 0 then return math.min(wanted, room) end
    local earlier, foundJob = 0, false
    local entryOrder = restockSourceOrder[entry.requirement.kind] or math.huge
    -- The owner's coverage includes all accepted jobs. Reallocate only
    -- unpaid direct requirements. Preserve paid receipts and planned crafts.
    -- Earlier jobs keep priority, with bank and vendor stock used first
    -- when the same accepted job has multiple direct sources.
    for _, queued in ipairs(FC.Queue.GetRequirements()) do
        local requirement = queued.requirement
        local sameJob = queued.job == entry.job
        if sameJob then foundJob = true end
        local same = sameJob and queued.id == entry.id
        if directRestockGoal(queued) == id and (same or not queued.job.acquisition)
            and (requirement.kind ~= "bank" or not demand.countBank)
            and eligibleForRestock(demand, queued.itemID) then
            local needed = FC.Queue.AcquisitionRemaining(queued.job, requirement)
            local unpaid = math.max(0, needed - (requirement.auctionAwaiting or 0))
            free = free + unpaid
            local queuedOrder = restockSourceOrder[requirement.kind] or math.huge
            if not foundJob or sameJob and (queuedOrder < entryOrder
                or queuedOrder == entryOrder and queued.id < entry.id) then earlier = earlier + unpaid end
        end
    end
    return math.max(0, math.min(wanted, room, free - earlier))
end

local function restockOrderSize(entry, needed, kind, bundle)
    local allowed = restockAllowance(entry, needed, kind)
    return math.ceil(allowed / bundle) * bundle
end

local function acquisitionUpdate(status, job, action, quantity, message)
    local requirement = job.requirements[action.index]
    local entry = {job = job, requirement = requirement, id = action.index,
        itemID = requirement.itemID, kind = requirement.kind}
    FC:Emit("ACQUISITION_CHANGED", status, entry, quantity, message)
end

local function markUncertain(job, action)
    if FC.Queue.GetAcquisition(job, action.index) ~= action or action.status ~= "issued" then return end
    action.status = "uncertain"
    if action.kind == "vendor" then
        local requirement = job.requirements[action.index]
        action.blocksAutomaticPurchase = not requirement.autoBuyBlocked
        requirement.autoBuyBlocked = true
    end
    acquisitionUpdate("uncertain", job, action, action.credited or 0, FC.L.acquisitionUncertain)
end

local function inspectAcquisition(job, action)
    action = action or job.acquisition
    if not action or action.dispatching or action.kind == "auction" then return 0 end
    if FC.Queue.GetAcquisition(job, action.index) ~= action then return 0 end
    local requirement = job.requirements[action.index]
    if not requirement then return 0 end
    local taken = 0
    local status = FC.InventoryAdapter.GetStatus()
    if action.source and status.source ~= action.source then action.baselineInvalid = true end
    if not action.baselineInvalid then
        local count = FC.InventoryAdapter.Count(requirement.itemID)
        if count ~= nil then
            if action.vendorCost then
                FC.InventoryAdapter.ConfirmVendorCost(action.vendorCost, requirement.itemID, count, status)
            end
            local vendorStockpile = job.goal and job.goal.stockpileVendorOffer
            if vendorStockpile and not (action.vendorCost and action.vendorCost.recorded) then count = action.before end
            if vendorStockpile and action.vendorCost and action.vendorCost.recorded and not action.stockpileRecorded
                and FC.Stockpile and FC.Stockpile.RecordPurchase then
                action.stockpileRecorded = true
                FC.Stockpile.RecordPurchase(job, action.quantity, action.totalCopper)
            end
            local increment = math.max(0, count - action.before - (action.credited or 0))
            -- An exact bag increase can settle the vendor journal even when
            -- some of the units only restore a prior reservation.
            local exactVendorReceipt = action.kind == "vendor" and status.reliable
                and action.source and action.source ~= "none" and count == action.before + action.quantity
                and not craftBlocksPurchase(requirement.itemID) and action or nil
            taken = FC.Queue.CreditAcquisition(job, action.index, math.min(increment,
                action.quantity - (action.credited or 0)), count, nil, exactVendorReceipt)
        end
    end
    if action.stockpileRecorded and taken > 0 then Logistics.RecordStockpilePurchasePickup(job, taken) end
    if action.status == "confirmed" and action.blocksAutomaticPurchase then
        requirement.autoBuyBlocked = nil
    end
    if action.status == "confirmed" or taken > 0 and action.auto then
        acquisitionUpdate("confirmed", job, action, taken, FC.L.acquisitionConfirmed)
    end
    if FC.Queue.GetAcquisition(job, action.index) == action and readClock() - action.startedAt >= 15 then
        markUncertain(job, action)
    end
    return taken
end

local function configuredAutomaticVendor(job, requirement)
    local goal = job.goal
    return goal and goal.autoBuyVendor == true and not requirement.autoBuyBlocked
        and type(goal.inventorySource) == "string" and goal.inventorySource ~= "none"
end

local function acceptedVendor(job, requirement)
    local owner = policy()
    return configuredAutomaticVendor(job, requirement) and Logistics.GetSettings().autoBuyVendor ~= false
        and (not (owner and owner.AllowsAutomaticVendorPurchase) or owner.AllowsAutomaticVendorPurchase() == true)
end

local function validAmount(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
        and value >= 0 and value < math.huge
end

local function validCount(value)
    return validAmount(value) and value % 1 == 0
end

-- Read the same native search results used by the open auction pane. This
-- consumes no search or purchase throttle and does not use Auctionator frames.
function Logistics.ObserveCommodityDepth(itemID)
    local auction = C_AuctionHouse
    if not validCount(itemID) or itemID == 0 or not auction or not auction.GetNumCommoditySearchResults
        or not auction.GetCommoditySearchResultInfo or not auction.HasFullCommoditySearchResults then return false end
    local count = auction.GetNumCommoditySearchResults(itemID)
    -- An empty update can precede the results for a new search.
    if not validCount(count) or count == 0 then return false end
    local maximum = math.min(count, 600)
    local full = auction.HasFullCommoditySearchResults(itemID)
    local complete = not (issecretvalue and issecretvalue(full)) and full == true and count == maximum
    local offers, seen = {}, false
    for index = 1, maximum do
        local row = auction.GetCommoditySearchResultInfo(itemID, index)
        if type(row) == "table" and validCount(row.itemID) and row.itemID == itemID and validCount(row.quantity)
            and validCount(row.unitPrice) and row.unitPrice > 0
            and not (issecretvalue and (issecretvalue(row.containsAccountItem) or issecretvalue(row.numOwnerItems))) then
            local owned = row.numOwnerItems or 0
            if validCount(owned) and owned <= row.quantity then
                seen = true
                if not row.containsAccountItem and row.quantity > owned then
                    offers[#offers + 1] = {quantity = row.quantity - owned, unitPrice = row.unitPrice}
                end
            else complete = false end
        else complete = false end
    end
    if not seen then return false end
    return storeAuctionDepth(itemID, {itemID = itemID, commodity = true, offers = offers, complete = complete}, true)
end

local function validVendorComparison(offer, itemID)
    return type(offer) == "table" and offer.itemID == itemID and (offer.unit == "item" or offer.unit == "items")
        and (not offer.kind or offer.kind == "vendor")
        and validCount(offer.bundleSize) and offer.bundleSize > 0
        and validCount(offer.bundlePrice) and offer.bundlePrice > 0
        and (not offer.extraCurrency or type(offer.extraCurrency) == "table" and not next(offer.extraCurrency))
end

function Logistics.IsAuctionCheaperForVendor(offer, quantity, maxUnitPrice)
    if not validCount(quantity) or quantity < 1 or type(offer) ~= "table"
        or not validVendorComparison(offer, offer.itemID) then return end
    maxUnitPrice = validAmount(maxUnitPrice) and maxUnitPrice > 0 and maxUnitPrice or nil
    local pricing = FC.Pricing
    local cost = pricing.VendorCost(offer, pricing.VendorOrderQuantity(offer, quantity))
    local auction, observed = Logistics.GetProcurementAuctionPrice(offer.itemID, quantity, maxUnitPrice)
    if auction and auction.quantity == quantity and validAmount(auction.totalCopper)
        and (not maxUnitPrice or auction.totalCopper <= maxUnitPrice * quantity) then
        return auction.totalCopper < cost, auction
    end
    if observed then return false, auction end
    local owner = _G.FluxAuctionRestock
    if owner and owner.GetVendorAuctionCost then
        local nativeCost, nativeObserved = owner.GetVendorAuctionCost(offer.itemID, quantity, maxUnitPrice)
        if validAmount(nativeCost) then return nativeCost < cost, {totalCopper = nativeCost, quantity = quantity} end
        if nativeObserved then return false end
    end
    local estimate = pricing.GetAuctionPurchaseEstimate(offer.itemID, quantity, offer.itemLink, Logistics.GetSettings())
    if validAmount(estimate) and (not maxUnitPrice or estimate <= quantity * maxUnitPrice) then
        return estimate < cost
    end
end

local function vendorComparison(entry, quantity)
    local job, requirement = entry.job, entry.requirement
    local goal = job.goal or {}
    local selected = goal.sourceChoices and goal.sourceChoices[tostring(entry.itemID)]
    if selected and selected.source ~= "auto" and selected.source ~= "vendor"
        or goal.auctionOnly and goal.auctionOnly[entry.itemID] then return end
    if requirement.kind ~= "vendor" and requirement.kind ~= "auction" then return end
    local owner = policy()
    local accepted = requirement.kind == "vendor" and requirement.offer
    local observed = owner and owner.GetVendorPriceEstimate and owner.GetVendorPriceEstimate(entry.itemID)
    if not validVendorComparison(observed, entry.itemID) then observed = nil end
    if observed and entry.procurementKey and requirement.kind == "vendor" then return observed end
    if not validVendorComparison(accepted, entry.itemID) then return observed end
    if not observed then return accepted end
    quantity = quantity or FC.Queue.AcquisitionRemaining(job, requirement)
    local pricing = FC.Pricing
    local acceptedCost = pricing.VendorCost(accepted, pricing.VendorOrderQuantity(accepted, quantity))
    local observedCost = pricing.VendorCost(observed, pricing.VendorOrderQuantity(observed, quantity))
    return observedCost <= acceptedCost and observed or accepted
end

local function purchaseRemainder(entry, quantity)
    local queue = FC.Queue
    if entry.procurementKey and FC.Procurement then
        local need = FC.Procurement.GetNeed(entry)
        return need and math.min(quantity, need.toBuy) or 0
    end
    if not entry.job or not entry.requirement or not queue.PurchaseRemaining then return quantity end
    local available = queue.PurchaseRemaining(entry.job, entry.requirement, entry.id)
    return math.min(quantity, available)
end

function Logistics.IsAuctionShoppingEntry(entry)
    if entry.procurementKey and ((entry.procurementIncoming or 0) > 0 or (entry.procurementIssued or 0) > 0) then
        return true
    end
    if entry.job and entry.job.goal and entry.job.goal.stockpileVendorOffer then return false end
    if purchaseRemainder(entry, 1) == 0 then return false end
    return entry.kind == "auction" or entry.kind == "buy" or entry.kind == "manual"
        or entry.kind == "vendor" and ((entry.requirement.auctionAwaiting or 0) > 0 or vendorComparison(entry) ~= nil)
end

local function canUseVendorForAuction(entry)
    local job, requirement = entry.job, entry.requirement
    local cap = requirement.maxUnitPrice
    return job.goal and requirement.kind == "auction" and not requirement.auctionNeedsReplan
        and (requirement.auctionAwaiting or 0) == 0
        and not (job.goal.auctionOnly and job.goal.auctionOnly[entry.itemID])
        and type(cap) == "number" and not (issecretvalue and issecretvalue(cap)) and cap > 0 and cap < math.huge
end

local function vendorAlternative(entry)
    if not canUseVendorForAuction(entry) then return end
    local need = Logistics.GetAuctionNeed(entry, nil, {})
    if need and need.mailKnown and need.pendingIncoming == 0 and need.toBuy > 0 then
        -- A live auction click can review a new price. A vendor substitution
        -- still has to fit the saved unit price and remaining approved cost.
        local budget = need.acceptedCashRemaining
        if not validAmount(budget) or budget <= 0 then return end
        local cap = entry.requirement.maxUnitPrice
        if need.vendorCost then
            need.maxUnitPrice = math.min(cap, need.vendorUnitPrice)
            local step = need.vendorIncrement
            if validCount(step) and step > 1 and budget == entry.requirement.maxTotalPrice then
                -- An untouched shortage can use the known whole-pack fallback
                -- when the merchant cannot sell the exact remainder.
                local surplus = (step - need.toBuy % step) % step
                budget = budget + math.floor(surplus * need.maxUnitPrice)
            end
            need.maxTotalPrice = math.min(budget, need.vendorCost)
            need.vendorBundle = true
        else
            need.maxUnitPrice, need.maxTotalPrice = cap, budget
        end
        return need
    end
end

local function vendorReceiptBlocks(allowPendingVendor)
    local items, demands, waiting = {}, {}, false
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if job.acquisition and job.status ~= "cancelled" and job.status ~= "replaced" and job.status ~= "complete" then
            for _, action in ipairs(FC.Queue.Acquisitions(job)) do
                if action.status ~= "uncertain"
                    and not (allowPendingVendor and action.kind == "vendor"
                        and action.status == "issued" and not action.dispatching) then return end
                if action.status == "issued" then waiting = true end
                local requirement = job.requirements and job.requirements[action.index]
                if not requirement or not requirement.itemID then return end
                items[requirement.itemID] = true
                local demandID = job.goal and job.goal.demandId
                if demandID then demands[demandID] = true end
            end
        end
    end
    return items, demands, waiting
end

local function canIssueVendor(entry, allowPendingVendor)
    local job = entry.job
    if not job.acquisition then return true end
    if not allowPendingVendor then return false end
    for _, action in ipairs(FC.Queue.Acquisitions(job)) do
        local requirement = job.requirements[action.index]
        if action.kind ~= "vendor" or action.status ~= "issued" or action.dispatching
            or not requirement or requirement.itemID == entry.itemID then return false end
    end
    return true
end

local function validAcquisitionOffer(live, entry, kind, cap)
    return live.qualified == true and live.offerId and live.kind == kind
        and live.itemID == entry.itemID and live.actorKey == entry.job.characterKey
        and live.unit == "item" and live.marketContext and live.locationKey
        and validCount(live.bundlePrice) and validCount(live.bundleSize) and live.bundleSize > 0
        and (not live.extraCurrency or type(live.extraCurrency) == "table" and not next(live.extraCurrency))
        and (not cap or cap <= 0 or live.bundlePrice / live.bundleSize <= cap)
        and (live.availableUnits == nil or validCount(live.availableUnits))
end

local function matchesVendorAlternative(offer, entry, need)
    return type(offer) == "table" and validAcquisitionOffer(offer, entry, "vendor", need.maxUnitPrice)
        and (need.vendorBundle or offer.bundlePrice < need.maxUnitPrice * offer.bundleSize)
end

local function vendorStackSize(itemID)
    local getStack = C_Item and C_Item.GetItemMaxStackSizeByID
    local stack = getStack and getStack(itemID)
    if not validCount(stack) or stack < 1 then
        local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        stack = getInfo and select(8, getInfo(itemID))
    end
    return validCount(stack) and stack > 0 and stack or 1
end

local function matchesApprovedOffer(live, entry, kind, cap, quoted, offerId, estimatedVendor)
    if type(live) ~= "table" or not validAcquisitionOffer(live, entry, kind, cap)
        or quoted.kind ~= live.kind or quoted.itemID ~= live.itemID or quoted.unit ~= live.unit
        or quoted.itemLink and live.itemLink ~= quoted.itemLink
        or kind == "vendor" and quoted.exactQuantity == true and FC.Pricing.VendorIncrement(live) ~= 1 then return false end
    if estimatedVendor then
        return validAmount(quoted.bundlePrice) and validCount(quoted.bundleSize) and quoted.bundleSize > 0
            and live.bundlePrice / live.bundleSize <= quoted.bundlePrice / quoted.bundleSize
    end
    return live.offerId == offerId and quoted.actorKey == live.actorKey
        and live.bundleSize == quoted.bundleSize and live.bundlePrice == quoted.bundlePrice
        and live.marketContext == quoted.marketContext and live.locationKey == quoted.locationKey
end

function Logistics.QueueFinishedVendorPurchase(itemID, quantity, itemLink, total, requestKey, offer)
    local queue, actor, owner = FC.Queue, FC.state.characterKey, policy()
    local stockpile, pricing = FC.Stockpile, FC.Pricing
    local costs = Flux and Flux.AcquisitionCosts
    if not validCount(itemID) or itemID < 1 or not validCount(quantity) or quantity < 1 or not validCount(total)
        or type(offer) ~= "table" or offer.exactQuantity ~= true or type(offer.itemLink) ~= "string"
        or not (costs and costs.GetIdentity and costs.GetIdentity(offer.itemLink))
        or itemLink and costs.GetIdentity(itemLink) ~= costs.GetIdentity(offer.itemLink)
        or not (actor and owner and owner.GetAcquisitions and owner.ExecuteAcquisition
            and stockpile and stockpile.GetPurchasePolicyKey and stockpile.ValidateVendorPurchase) then
        return nil, FC.L.offerUnavailable
    end
    local goal = {finishedPurchase = requestKey, stockpileVendorOffer = offer, stockpileVendorTotal = total}
    local jobEvidence = {goal = goal, rootItemID = itemID, characterKey = actor}
    local entry = {job = jobEvidence, itemID = itemID}
    if not stockpile.GetPurchasePolicyKey(jobEvidence, itemID) then return nil, FC.L.offerUnavailable end
    for _, job in ipairs(queue.GetOpenJobs()) do
        if not queue.IsClearing(job) and job.goal and job.goal.finishedPurchase == requestKey then
            return nil, FC.L.offerChanged
        end
    end
    local version = queue.GetRevision()
    local function preview()
        local status = FC.InventoryAdapter.GetStatus()
        if FC.state.characterKey ~= actor or not status.reliable or status.source == "none" then return end
        local live
        for _, candidate in ipairs(owner.GetAcquisitions(itemID, actor) or {}) do
            if matchesApprovedOffer(candidate, entry, "vendor", nil, offer, offer.offerId)
                and (candidate.availableUnits == nil or candidate.availableUnits >= quantity)
                and (candidate.maxPurchaseUnits == nil or validCount(candidate.maxPurchaseUnits)
                    and candidate.maxPurchaseUnits >= quantity) then
                live = candidate
                break
            end
        end
        if not live or pricing.VendorCost(live, quantity) ~= total
            or not stockpile.ValidateVendorPurchase(jobEvidence, quantity, total, live) then return end
        local plan = FC.Planner.Preview({rootItemID = itemID, characterKey = actor, quantity = quantity,
            destination = {actorKey = actor, locationKey = "bags"}, intent = "supply",
            choices = {[itemID] = {source = "Vendor"}}, acquisitions = {[itemID] = {offer}},
            limits = {states = 8000, craftChoices = 96},
            revisions = {policy = {finishedPurchase = requestKey, queue = version, vendorOffer = offer, copper = total}}})
        local requirement = plan.requirements and plan.requirements[1]
        if plan.status ~= "sourcing" or #plan.requirements ~= 1 or requirement.kind ~= "vendor"
            or requirement.quantity ~= quantity then return end
        requirement.maxTotalPrice = total
        plan.goal.finishedPurchase, plan.goal.stockpileVendorOffer = requestKey, offer
        plan.goal.stockpileVendorTotal = total
        plan.goal.stockpileRoute = Logistics.PlanStockpilePurchaseDelivery(itemID, offer.itemLink, requestKey)
        return plan
    end
    local plan = preview()
    if not plan then return nil, FC.L.offerChanged end
    local job, reason = queue.Accept(plan, preview)
    return job, reason, job ~= nil
end

local function vendorUnitsForNextCraft(job, itemID)
    local minimum, nextTask
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "pending" and validCount(task.executions) and task.executions > 0 then
            local units = 0
            for _, input in ipairs(task.inputs or {}) do
                if input.itemID == itemID then units = units + input.quantity end
            end
            local perCraft = units / task.executions
            if validCount(perCraft) and perCraft > 0 and (not minimum or perCraft < minimum) then
                minimum, nextTask = perCraft, task
            end
        end
    end
    return minimum, nextTask
end

local function merchantStageOffer(entry, selectedOffer, knownOffer, owner)
    if entry.itemID == selectedOffer.itemID then return selectedOffer end
    local requirement = entry.requirement
    local quoted = requirement.offer or requirement.quote or requirement
    local estimated = entry.offerId == nil and requirement.estimate == true
    local cap = requirement.maxUnitPrice
    local function usable(offer)
        return matchesApprovedOffer(offer, entry, "vendor", cap, quoted, entry.offerId, estimated)
            and (offer.availableUnits == nil or offer.availableUnits > 0)
    end
    if knownOffer then
        if usable(knownOffer) then return knownOffer end
        return
    end
    if not owner or not owner.GetAcquisitions then return end
    for _, offer in ipairs(owner.GetAcquisitions(entry.itemID, entry.job.characterKey) or {}) do
        if usable(offer) then return offer end
    end
end

local function allocateVendorSlots(stages, available)
    -- Bring the least supplied reagent toward the same share of its
    -- remaining work. A first purchase can cover more than one stack when
    -- a recipe needs that much for a single cast.
    while available > 0 do
        local selected, selectedSlots, lowest
        for _, stage in ipairs(stages) do
            local remaining = stage.demand - stage.units
            if remaining > 0 and not stage.pending then
                local firstCraft = stage.slots == 0 and stage.minimum - stage.carried or 0
                local useful = math.min(remaining, math.max(stage.increment, firstCraft))
                local rounded = math.ceil(useful / stage.increment) * stage.increment
                local slots = math.max(1, math.ceil((stage.units + rounded) / stage.stack) - stage.slots)
                local covered = (stage.carried + stage.units) / (stage.carried + stage.demand)
                if slots <= available and (not lowest or covered < lowest) then
                    selected, selectedSlots, lowest = stage, slots, covered
                end
            end
        end
        if not selected then break end
        selected.slots = selected.slots + selectedSlots
        local units = math.floor(selected.slots * selected.stack / selected.increment) * selected.increment
        selected.units = math.min(selected.demand, units)
        available = available - selectedSlots
    end
end

local function stagedVendorRoot(job)
    local clients = FC.Clients
    if not job or not clients or not clients.GetCraftAcquisitionSnapshot or not clients.HasCraftAcquisitionSnapshot
        or not clients.HasCraftAcquisitionSnapshot()
        or job.characterKey ~= FC.state.characterKey or job.goal and job.goal.networkOrderID then return end
    for _, task in ipairs(job.tasks or {}) do
        if task.status == "pending" and task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
            and not task.kind and (not task.outputKind or task.outputKind == "item")
            and not task.unboundedBonus and (not task.yieldMax or task.yieldMax == task.yield) then return task end
    end
end

local function vendorBagQuantity(offer, quantity)
    local clients = FC.Clients
    if not clients or not clients.GetGenericFreeSlots or not clients.GetCraftBagCapacity or quantity <= 0 then
        return quantity
    end
    local byItem, stages, owner = {}, {}, policy()
    local function stageFor(live)
        local itemID = live.itemID
        local stage = byItem[itemID]
        if not stage then
            local carried = FC.InventoryAdapter.Count(itemID)
            stage = {live = live, stack = vendorStackSize(itemID), increment = FC.Pricing.VendorIncrement(live),
                carried = validCount(carried) and carried or 0, demand = 0, slots = 0, units = 0}
            stages[#stages + 1], byItem[itemID] = stage, stage
        end
        return stage
    end
    local starter, scoped
    local entries = FC.Queue.GetRequirements()
    for _, entry in ipairs(entries) do
        if entry.itemID == offer.itemID and currentEntry(entry) and stagedVendorRoot(entry.job) then
            scoped = scoped or entry.job
        end
        if (entry.kind == "vendor" or entry.itemID == offer.itemID and canUseVendorForAuction(entry))
            and currentEntry(entry) and #(entry.job.tasks or {}) > 0
            and (entry.requirement.auctionAwaiting or 0) == 0 then
            local needed = purchaseRemainder(entry, entry.quantity)
            local stage = byItem[entry.itemID]
            local live = needed > 0 and merchantStageOffer(entry, offer, stage and stage.live, owner)
            if live then
                stage = stage or stageFor(live)
                stage.demand = stage.demand + needed
                local minimum, task = vendorUnitsForNextCraft(entry.job, entry.itemID)
                if minimum then
                    stage.minimum = math.min(stage.minimum or minimum, minimum)
                    if task.outputKind == "item" then starter = starter or task end
                end
            end
        end
    end
    if #stages == 0 then return scoped and 0 or quantity end
    local free = clients.GetGenericFreeSlots()
    if not validCount(free) then return 0 end
    local selected = stageFor(offer)
    selected.demand = math.max(selected.demand, quantity)
    for _, stage in ipairs(stages) do
        stage.minimum = stage.minimum or stage.increment
        stage.demand = math.min(stage.demand, stage.live.availableUnits or stage.demand)
    end
    local restockReserve, mailReserve = Logistics.GetCraftRestockBagReserve()
    local protectedSlots = math.max(math.min(2, #stages), restockReserve)
    local reserve = protectedSlots
    if starter and free > reserve then
        -- Check room before spending any reagents. If the first output needs
        -- a general slot, keep one in addition to the incoming-material hold.
        local output = {maxYield = starter.yieldMax, outputLink = starter.outputLink}
        if not clients.GetCraftBagCapacity(starter, output, 1, false, free) then reserve = reserve + 1 end
    end

    local pendingSlots = 0
    for _, job in ipairs(FC.Queue.GetAcquisitionJobs()) do
        for _, action in ipairs(FC.Queue.Acquisitions(job)) do
            local requirement = job.requirements[action.index]
            if requirement and action.kind == "vendor" and action.status == "issued" and not action.dispatching
                and validCount(action.quantity) then
                local carried = FC.InventoryAdapter.Count(requirement.itemID)
                local seen = validCount(carried) and validCount(action.before) and carried - action.before or 0
                local pending = action.quantity - math.max(action.credited or 0, seen)
                local stage = byItem[requirement.itemID]
                if stage then stage.pending = true end
                pendingSlots = pendingSlots + math.ceil(math.max(0, pending) / vendorStackSize(requirement.itemID))
            end
        end
    end

    if pendingSlots == 0 then
        local plan, evaluated = Logistics.PlanCraftAcquisition(entries, nil, {
            surface = "vendor", vendorByItem = byItem, reserveSlots = protectedSlots, job = scoped,
            finalVendorReserve = math.max(1, mailReserve or 0),
        })
        if evaluated then return math.min(quantity, plan and plan.quantities[offer.itemID] or 0) end
    end
    if scoped then return 0 end

    allocateVendorSlots(stages, math.max(0, free - reserve - pendingSlots))
    if pendingSlots > 0 then
        -- Native bags may still show the same spare specialty slots until
        -- the earlier purchase arrives. Size the next buy from its general slots.
        quantity = math.min(quantity, selected.slots * selected.stack)
    end
    if quantity <= 0 then return 0 end
    local fitting = clients.GetCraftBagCapacity({outputItemID = offer.itemID, yield = 1},
        {maxYield = 1, outputLink = offer.itemLink}, quantity, true, free - selected.slots)
    return fitting or 0
end

do
    local function addUnits(counts, itemID, quantity)
        if validCount(itemID) and itemID > 0 and validCount(quantity) and quantity > 0 then
            counts[itemID] = (counts[itemID] or 0) + quantity
        end
    end

    local craftWaveExtensions = setmetatable({}, {__mode = "k"})

    function Logistics.ExtendReadyCraftWave(job, wave, nativeMax)
        local extend = wave and wave.job == job and craftWaveExtensions[wave]
        if extend and validCount(nativeMax) then return extend(nativeMax) end
        return wave and wave.stageExecutions
    end

    local function cloneCraftBags(snapshot, reserve, positionedItems)
        local bags = {free = snapshot.freeSlots, reserve = reserve, items = {}, specialty = {}}
        for bag, slots in pairs(snapshot.specialtySlots) do bags.specialty[bag] = slots end
        for itemID, current in pairs(snapshot.items) do
            local item = {stackSize = current.stackSize, verified = current.verified, stacks = {},
                specialty = current.specialty, mergeIndex = current.mergeIndex or 1,
                positioned = positionedItems and positionedItems[itemID] and current.verified and current.positioned ~= false,
                changed = current.changed}
            for _, stack in ipairs(current.stacks) do
                item.stacks[#item.stacks + 1] = {
                    quantity = stack.quantity, bag = stack.bag, slot = item.positioned and stack.slot or nil,
                    generic = stack.generic == true, merge = stack.merge,
                }
                if item.positioned and (not stack.bag or not stack.slot) then item.positioned = false end
            end
            bags.items[itemID] = item
        end
        return bags
    end

    local function placeCraftMaterial(bags, itemID, quantity, crafting)
        local item = bags.items[itemID]
        if not item or not validCount(quantity) then return false end
        local stacks, size = item.stacks, item.stackSize
        if quantity > 0 then item.changed = true end
        local index, merged, stoppedOnPartial = item.mergeIndex, 0, false
        while quantity > 0 and index <= #stacks do
            local stack = stacks[index]
            if stack.merge and stack.quantity > 0 and stack.quantity < size then
                local added = math.min(quantity, size - stack.quantity)
                stack.quantity, quantity = stack.quantity + added, quantity - added
                if item.positioned then merged = merged + 1 end
                if stack.quantity < size then
                    stoppedOnPartial = true
                    break
                end
            end
            index = index + 1
        end
        item.mergeIndex = index
        if quantity > 0 or stoppedOnPartial and merged > 1 then
            item.positioned = false
        elseif item.positioned and merged > 0 then
            -- A top-up has a known destination when it has just one open
            -- stack or fills all of them. The placement order is otherwise unknown.
            for pending = index + (stoppedOnPartial and 1 or 0), #stacks do
                local stack = stacks[pending]
                if stack.merge and stack.quantity > 0 and stack.quantity < size then
                    item.positioned = false
                    break
                end
            end
        end
        while quantity > 0 do
            local bag
            for _, compatible in ipairs(item.specialty) do
                if bags.specialty[compatible] > 0 then bag = compatible; break end
            end
            if bag then
                bags.specialty[bag] = bags.specialty[bag] - 1
            elseif bags.free > (crafting and 0 or bags.reserve) then
                bags.free = bags.free - 1
            else
                return false
            end
            local amount = math.min(quantity, size)
            stacks[#stacks + 1] = {quantity = amount, generic = not bag, merge = true, bag = bag}
            item.mergeIndex = #stacks + (amount == size and 1 or 0)
            quantity = quantity - amount
        end
        return true
    end

    local function placeCraftMaterials(bags, amounts)
        local items = {}
        for itemID in pairs(amounts) do items[#items + 1] = itemID end
        table.sort(items, function(left, right)
            local leftBags, rightBags = #bags.items[left].specialty, #bags.items[right].specialty
            if leftBags == rightBags then return left < right end
            return leftBags < rightBags
        end)
        for _, itemID in ipairs(items) do
            if not placeCraftMaterial(bags, itemID, amounts[itemID]) then return false end
        end
        return true
    end

    local function addCraftOutput(task, refs, outputs)
        local itemID, quantity = task.outputItemID, task.yieldMax or task.yield
        if task.kind ~= "enchant" and (not task.outputKind or task.outputKind == "item")
            and validCount(itemID) and itemID > 0 and validCount(quantity) and quantity > 0 then
            local variant = task.outputVariantKey or task.qualityID or task.craftingQuality or task.recipeLevel
            local previous = refs[itemID]
            if outputs[itemID] and previous and previous.exactVariant ~= variant then return false end
            refs[itemID] = {link = task.outputLink or previous and previous.link,
                recipePreview = FC.target == "forever", exactVariant = variant}
            outputs[itemID] = math.max(outputs[itemID] or 0, quantity)
        end
        return true
    end

    local function addCraftOutputs(job, refs, outputs, plan)
        if plan then
            if plan.job ~= job or not plan.stages or #plan.stages == 0 then return false end
            for _, stage in ipairs(plan.stages) do
                if not addCraftOutput(stage.task, refs, outputs) then return false end
            end
        else
            for _, task in ipairs(job and job.tasks or {}) do
                if (task.status == "pending" or task.status == "in_flight")
                    and not addCraftOutput(task, refs, outputs) then return false end
            end
        end
        return true
    end

    local function hasCraftOutputRoom(bags, outputs)
        local worst = 0
        for itemID, quantity in pairs(outputs) do
            local item = bags.items[itemID]
            if not item then return false end
            worst = worst + math.ceil(quantity / item.stackSize)
        end
        if worst <= bags.free then return true end

        local occupants, generic = {}, 0
        -- Assign each needed stack to a distinct compatible specialty slot
        -- where possible. Move an earlier assignment if it can use another bag.
        local function assign(item, visited)
            for _, bag in ipairs(item.specialty) do
                local capacity = bags.specialty[bag] or 0
                if capacity > 0 and not visited[bag] then
                    visited[bag] = true
                    local assigned = occupants[bag]
                    if not assigned then assigned = {}; occupants[bag] = assigned end
                    if #assigned < capacity then
                        assigned[#assigned + 1] = item
                        return true
                    end
                    for index, previous in ipairs(assigned) do
                        if assign(previous, visited) then
                            assigned[index] = item
                            return true
                        end
                    end
                end
            end
            return false
        end
        for itemID, quantity in pairs(outputs) do
            local item = bags.items[itemID]
            for index = item.mergeIndex, #item.stacks do
                local stack = item.stacks[index]
                if stack.merge and stack.quantity > 0 then quantity = quantity - (item.stackSize - stack.quantity) end
                if quantity <= 0 then break end
            end
            for _ = 1, math.ceil(math.max(0, quantity) / item.stackSize) do
                if not assign(item, {}) then
                    generic = generic + 1
                    if generic > bags.free then return false end
                end
            end
        end
        return true
    end

    local function activeIntakeCraft()
        local execution = FC.Execution
        local read = execution and execution.GetActiveIntakeCraft
        if read then return read() end
    end

    local function addActiveIntakeOutput(refs, task, remaining, yield, unbounded)
        if not task or not validCount(remaining) or remaining == 0 then return end
        local itemID = task.outputItemID
        local outputRefs, outputs = {}, {}
        if not addCraftOutput(task, outputRefs, outputs) or not outputs[itemID] then return end
        local prior, active = refs[itemID], outputRefs[itemID]
        local sameVariant = not prior or prior.recipePreview == nil or prior.exactVariant == active.exactVariant
        if sameVariant then refs[itemID] = active end
        return {itemID = itemID, quantity = sameVariant and not unbounded and validCount(yield)
            and remaining * yield or nil}
    end

    local function preservesActiveOutput(bags, snapshot, activeOutput)
        if not activeOutput then return true end
        local output = bags.items[activeOutput.itemID]
        if not output then return false end
        -- Merging other materials or using incompatible specialty slots does
        -- not take room away from the batch already running.
        if not output.changed and bags.free == snapshot.freeSlots then
            local usesOutputBag = false
            for _, bag in ipairs(output.specialty) do
                if bags.specialty[bag] ~= snapshot.specialtySlots[bag] then usesOutputBag = true; break end
            end
            if not usesOutputBag then return true end
        end
        return activeOutput.quantity ~= nil and hasCraftOutputRoom(bags, {[activeOutput.itemID] = activeOutput.quantity})
    end

    local function unresolvedVendorAmounts(amounts, refs)
        for _, job in ipairs(FC.Queue.GetAcquisitionJobs()) do
            for _, pending in ipairs(FC.Queue.Acquisitions(job)) do
                local material = job.requirements and job.requirements[pending.index]
                if material and pending.kind == "vendor" and pending.status == "issued" and not pending.dispatching
                    and validCount(pending.quantity) then
                    local unresolved = math.max(0, pending.quantity - (pending.credited or 0))
                    addUnits(amounts, material.itemID, unresolved)
                    if unresolved > 0 then refs[material.itemID] = refs[material.itemID] or {} end
                end
            end
        end
    end

    function Logistics.LimitActiveCraftVendorIntake(offer, maximum)
        local task, remaining, yield, unbounded = activeIntakeCraft()
        if not task or remaining == 0 then return maximum end
        local itemID = offer.itemID
        local refs, pending = {[itemID] = {link = offer.itemLink}}, {}
        local activeOutput = addActiveIntakeOutput(refs, task, remaining, yield, unbounded)
        if not activeOutput then return maximum end
        local read = FC.Clients and FC.Clients.GetCraftAcquisitionSnapshot
        if not read then return 0 end
        unresolvedVendorAmounts(pending, refs)
        local snapshot = read(refs)
        if not snapshot then return 0 end
        local increment = FC.Pricing.VendorIncrement(offer)
        local alreadyPending = pending[itemID] or 0
        local function fits(bundles)
            pending[itemID] = alreadyPending + bundles * increment
            local bags = cloneCraftBags(snapshot, 0)
            return placeCraftMaterials(bags, pending) and preservesActiveOutput(bags, snapshot, activeOutput)
        end
        local low, high = 0, math.floor(maximum / increment)
        if high == 0 or fits(high) then return high * increment end
        high = high - 1
        while low < high do
            local test = math.floor((low + high + 1) / 2)
            if fits(test) then low = test else high = test - 1 end
        end
        return low * increment
    end

    local function largestSpecialtyStacksFirst(left, right)
        if left.generic ~= right.generic then return not left.generic end
        return left.quantity > right.quantity
    end

    local function physicalStackOrder(left, right)
        if left.bag == right.bag then return left.slot < right.slot end
        return left.bag < right.bag
    end

    local function sortCraftInputs(item, order, confirmedGenericCount)
        confirmedGenericCount = validCount(confirmedGenericCount) and confirmedGenericCount > 0 and confirmedGenericCount
        if item.positioned and not item.changed and confirmedGenericCount then
            local generic = {}
            for _, stack in ipairs(item.stacks) do
                if stack.generic then generic[#generic + 1] = stack end
            end
            table.sort(generic, function(left, right) return left.quantity > right.quantity end)
            local selected = {}
            for index = 1, math.min(confirmedGenericCount, #generic) do selected[generic[index]] = true end
            table.sort(item.stacks, function(left, right)
                if selected[left] ~= selected[right] then return selected[left] == true end
                return largestSpecialtyStacksFirst(left, right)
            end)
            item.positioned = false
            return
        end
        if confirmedGenericCount then order = nil end
        if item.positioned and order == true then
            table.sort(item.stacks, physicalStackOrder)
            return
        end
        if item.positioned and type(order) == "table" then
            for _, stack in ipairs(item.stacks) do
                if stack.bag == order.bag and stack.slot == order.slot and stack.quantity == order.quantity then
                    table.sort(item.stacks, function(left, right)
                        if left == stack then return right ~= stack end
                        if right == stack then return false end
                        return largestSpecialtyStacksFirst(left, right)
                    end)
                    return
                end
            end
        end
        table.sort(item.stacks, largestSpecialtyStacksFirst)
        item.positioned = false
    end

    local function recordCraftOrder(task, craftOrders, positionedItems)
        if craftOrders[task] ~= nil then return end
        local readOrder = FC.Clients.GetObservedCraftStackOrder
        local order = readOrder and readOrder(task)
        local readPrefix = FC.Clients.GetConfirmedCraftStackPrefix
        local prefix = readPrefix and readPrefix(task)
        craftOrders[task] = (order or prefix) and {observed = order, confirmed = prefix} or false
        if order then
            for itemID, evidence in pairs(order) do
                if evidence then positionedItems[itemID] = true end
            end
        end
        for itemID in pairs(prefix or {}) do positionedItems[itemID] = true end
    end

    local function fitCraftStage(bags, stage, craftOrders)
        local task, consumption = stage.task, {}
        local order = craftOrders[task]
        for itemID, quantity in pairs(stage.inputs) do
            local item = bags.items[itemID]
            if not item or itemID == task.outputItemID then return false end
            item.mergeIndex = 1
            sortCraftInputs(item, order and order.observed and order.observed[itemID],
                order and order.confirmed and order.confirmed[itemID])
            -- The evidence describes the original arrangement only.
            item.changed = true
            consumption[itemID] = {units = quantity / stage.executions, index = 1,
                release = FC.target == "forever" and item.verified}
        end
        local output = bags.items[task.outputItemID]
        if not output then return false end
        local remaining = stage.executions
        while remaining > 0 do
            -- Casts that fit in the same partial stack need no new slot.
            -- Check each new stack before assuming a cast will release any inputs.
            local stack = output.stacks[output.mergeIndex]
            local fitting = stack and stack.merge and stack.quantity > 0
                and math.floor((output.stackSize - stack.quantity) / task.yield) or 0
            local casts = math.max(1, math.min(remaining, fitting))
            -- Hold open slots for intake. Once the inputs are carried, the
            -- craft may use any compatible room the cast can physically reach.
            if not placeCraftMaterial(bags, task.outputItemID, casts * task.yield, true) then return false end
            for itemID, input in pairs(consumption) do
                local item, wanted = bags.items[itemID], casts * input.units
                while wanted > 0 do
                    local stack = item.stacks[input.index]
                    if not stack then return false end
                    local used = math.min(wanted, stack.quantity)
                    stack.quantity, wanted = stack.quantity - used, wanted - used
                    if stack.quantity == 0 then
                        if used > 0 and input.release then
                            if stack.generic then
                                bags.free = bags.free + 1
                            elseif stack.bag and bags.specialty[stack.bag] then
                                bags.specialty[stack.bag] = bags.specialty[stack.bag] + 1
                            end
                        end
                        input.index = input.index + 1
                    end
                end
            end
            remaining = remaining - casts
        end
        return true
    end

    local function packingStage(task, casts, refs)
        if not validCount(casts) or casts == 0 or task.kind or task.skillScaled or task.variableYield
            or task.unboundedBonus or task.outputRangeUnknown or (task.yieldMax or task.yield) ~= task.yield
            or not addCraftOutput(task, refs, {}) then return end
        local stage = {task = task, executions = casts, inputs = {}}
        for _, line in ipairs(task.inputs or {}) do
            local quantity = line.quantity / task.executions * casts
            if not validCount(quantity) or quantity == 0 then return end
            addUnits(stage.inputs, line.itemID, quantity)
            refs[line.itemID] = refs[line.itemID] or {link = line.itemLink}
        end
        return stage
    end

    function Logistics.FitsLargerCraftAfterPacking(job, prep, prepCasts, final, finalCasts)
        local clients, refs = FC.Clients, {}
        if FC.target ~= "forever" or not clients or not clients.GetCraftAcquisitionSnapshot
            or not clients.MoveCraftReagentStack or not clients.ConfirmCraftReagentMove then return false end
        local first = packingStage(prep, prepCasts, refs)
        local last = packingStage(final, finalCasts, refs)
        if not first or not last then return false end
        local snapshot = clients.GetCraftAcquisitionSnapshot(refs)
        local output = snapshot and snapshot.items[final.outputItemID]
        if not output or #output.specialty > 0 then return false end
        local physical = {}
        for itemID, item in pairs(snapshot.items) do physical[itemID] = item.carried end
        local available = FC.Queue.AvailableInventory(physical, job)
        for itemID, quantity in pairs(last.inputs) do
            local incoming = itemID == prep.outputItemID and prepCasts * prep.yield or 0
            if (available[itemID] or 0) + incoming - (first.inputs[itemID] or 0) < quantity then return false end
        end
        local bags = cloneCraftBags(snapshot, 0)
        if not fitCraftStage(bags, first, {}) then return false end

        -- Use only confirmed-compatible empty reagent slots here. A merge can
        -- help the actual packing, but the forecast does not require one.
        local moves, seen = 0, {}
        for _, input in ipairs(final.inputs) do
            local item = bags.items[input.itemID]
            if not seen[item] and item.verified then
                seen[item] = true
                for _, stack in ipairs(item.stacks) do
                    if stack.generic and stack.quantity > 0 and stack.quantity <= item.stackSize and moves < 4 then
                        for _, bag in ipairs(item.specialty) do
                            if bags.specialty[bag] > 0 then
                                bags.specialty[bag], bags.free = bags.specialty[bag] - 1, bags.free + 1
                                stack.generic, stack.bag, moves = false, bag, moves + 1
                                break
                            end
                        end
                    end
                end
            end
        end
        return moves > 0 and bags.free > snapshot.freeSlots and fitCraftStage(bags, last, {}) == true
    end

    local function restockRoot(entries, options, offered)
        local function rootTask(job)
            if not job or job.status ~= "queued" or job.characterKey ~= FC.state.characterKey
                or job.goal and job.goal.networkOrderID
                or FC.Queue.IsClearing(job) or job.invalidatedAfterAction
                or job.acquisition and ((options.surface ~= "mail" and options.surface ~= "craft")
                    or not FC.Queue.CanCraftWithAcquisition(job)) then return end
            for _, task in ipairs(job.tasks or {}) do
                if task.status == "pending" and task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
                    and not task.kind and (not task.outputKind or task.outputKind == "item")
                    and not task.unboundedBonus and not task.outputRangeUnknown and not task.skillScaled
                    and (not task.yieldMax or task.yieldMax == task.yield) then return job, task end
            end
        end
        if options.job then return rootTask(options.job) end
        for _, entry in ipairs(entries) do
            if (offered[entry.itemID] or 0) > 0 or (options.vendorByItem or {})[entry.itemID] then
                local job, root = rootTask(entry.job)
                if root then return job, root end
            end
        end
    end

    function Logistics.CanFitCraftAcquisitions(amounts, options)
        local clients, refs, outputs = FC.Clients, {}, {}
        if not clients or not clients.GetCraftAcquisitionSnapshot then return false end
        for itemID in pairs(amounts) do refs[itemID] = {link = (options.linksByItem or {})[itemID]} end
        if options.job and not addCraftOutputs(options.job, refs, outputs, options.plan) then return false end
        for job, plan in pairs(options.jobs or {}) do
            if job ~= options.job and not addCraftOutputs(job, refs, outputs, plan ~= true and plan or nil) then return false end
        end
        local activeOutput = addActiveIntakeOutput(refs, activeIntakeCraft())
        local snapshot = clients.GetCraftAcquisitionSnapshot(refs)
        local reserve = options.reserveSlots or 0
        if not snapshot or not validCount(reserve) then return false end
        local bags = cloneCraftBags(snapshot, reserve)
        return placeCraftMaterials(bags, amounts) and hasCraftOutputRoom(bags, outputs)
            and preservesActiveOutput(bags, snapshot, activeOutput)
    end

    function Logistics.FittingAuctionMail(attachments, reserve)
        local clients, refs = FC.Clients, {}
        if not clients or not clients.GetCraftAcquisitionSnapshot or not validCount(reserve) then return {} end
        if not attachments[1] then return {} end
        for _, attachment in ipairs(attachments) do
            refs[attachment.itemID] = {link = attachment.link}
        end
        local activeOutput = addActiveIntakeOutput(refs, activeIntakeCraft())
        local snapshot = clients.GetCraftAcquisitionSnapshot(refs)
        if not snapshot then return {} end
        local bags, selected = cloneCraftBags(snapshot, reserve), {}
        for _, attachment in ipairs(attachments) do
            local itemID, quantity = attachment.itemID, attachment.quantity
            local item = bags.items[itemID]
            if item and not craftBlocksPurchase(itemID) then
                local room = math.max(0, bags.free - bags.reserve) * item.stackSize
                for _, bag in ipairs(item.specialty) do room = room + bags.specialty[bag] * item.stackSize end
                for _, stack in ipairs(item.stacks) do
                    if stack.merge and stack.quantity > 0 then room = room + item.stackSize - stack.quantity end
                end
                if quantity <= room then
                    local state = bags
                    if activeOutput then
                        -- Only this item's stacks change; copy them and the slot counts for the trial.
                        state = cloneCraftBags({freeSlots = bags.free, specialtySlots = bags.specialty,
                            items = {[itemID] = item}}, reserve)
                        if activeOutput.itemID ~= itemID then state.items[activeOutput.itemID] = bags.items[activeOutput.itemID] end
                    end
                    if placeCraftMaterial(state, itemID, quantity) and preservesActiveOutput(state, snapshot, activeOutput) then
                        bags.free, bags.specialty, bags.items[itemID] = state.free, state.specialty, state.items[itemID]
                        selected[#selected + 1] = attachment
                    end
                end
            end
        end
        return selected
    end

    function Logistics.CanFitQueuedCraftIntake(plans, reserve, linksByItem)
        if not FC.Clients or not FC.Clients.GetCraftAcquisitionSnapshot or not validCount(reserve) then return false end
        local refs, intake, included, outputs = {}, {}, {}, {}
        local craftOrders, positionedItems = {}, {}
        linksByItem = linksByItem or {}
        for _, plan in ipairs(plans) do
            if not plan.fullIntake or not plan.job or included[plan.job] then return false end
            included[plan.job] = true
            for _, stage in ipairs(plan.stages) do
                local task = stage.task
                recordCraftOrder(task, craftOrders, positionedItems)
                local variant = task.outputVariantKey or task.qualityID or task.craftingQuality or task.recipeLevel
                local previous = refs[task.outputItemID]
                if previous and previous.recipePreview ~= nil and previous.exactVariant ~= variant then return false end
                refs[task.outputItemID] = {link = task.outputLink or linksByItem[task.outputItemID],
                    recipePreview = FC.target == "forever", exactVariant = variant}
                for _, ingredient in ipairs(task.inputs or {}) do
                    local itemID = ingredient.itemID
                    refs[itemID] = refs[itemID] or {link = linksByItem[itemID] or ingredient.itemLink}
                end
            end
            if not addCraftOutputs(plan.job, refs, outputs, plan) then return false end
            for itemID, quantity in pairs(plan.intakeQuantities or {}) do
                refs[itemID] = refs[itemID] or {link = linksByItem[itemID]}
                addUnits(intake, itemID, quantity)
            end
        end

        local activeOutput = addActiveIntakeOutput(refs, activeIntakeCraft())
        local snapshot = FC.Clients.GetCraftAcquisitionSnapshot(refs)
        if not snapshot then return false end
        local bags = cloneCraftBags(snapshot, reserve, positionedItems)
        if not placeCraftMaterials(bags, intake) or not hasCraftOutputRoom(bags, outputs)
            or not preservesActiveOutput(bags, snapshot, activeOutput) then return false end

        local physical = {}
        for itemID, item in pairs(snapshot.items) do physical[itemID] = item.carried end
        local remaining = FC.Queue.AvailableInventory(physical, nil, included)
        for itemID, quantity in pairs(intake) do addUnits(remaining, itemID, quantity) end
        for _, plan in ipairs(plans) do
            -- Crafted outputs can supply later stages in their own order.
            local produced = {}
            for _, stage in ipairs(plan.stages) do
                for itemID, quantity in pairs(stage.inputs) do
                    local used = math.min(produced[itemID] or 0, quantity)
                    produced[itemID] = (produced[itemID] or 0) - used
                    local carried = (remaining[itemID] or 0) - (quantity - used)
                    if carried < 0 then return false end
                    remaining[itemID] = carried
                end
                if not fitCraftStage(bags, stage, craftOrders) then return false end
                addUnits(produced, stage.task.outputItemID, stage.executions * stage.task.yield)
            end
        end
        return true
    end

    local function craftWaveLimit(snapshot, job, task)
        local output = snapshot.items[task.outputItemID]
        if not output or not validCount(task.yield) or task.yield == 0 then return 0 end
        local slots, room, compatible = snapshot.freeSlots, 0, {}
        for _, bag in ipairs(output.specialty) do
            slots = slots + (snapshot.specialtySlots[bag] or 0)
            compatible[bag] = true
        end
        for _, stack in ipairs(output.stacks) do
            if stack.merge then room = room + math.max(0, output.stackSize - stack.quantity) end
        end
        if FC.target == "forever" then
            local counted = {}
            for _, step in ipairs(job.tasks) do
                if step.status == "pending" then
                    for _, line in ipairs(step.inputs or {}) do
                        local itemID = line.itemID
                        local item = snapshot.items[itemID]
                        if item and item.verified and not counted[itemID] then
                            counted[itemID] = true
                            for _, stack in ipairs(item.stacks) do
                                if stack.generic or compatible[stack.bag] then slots = slots + 1 end
                            end
                        end
                    end
                end
            end
        end
        -- Even if all compatible reagent stacks were consumed, no other
        -- physical slots could hold this output. Intake cannot create slots.
        return math.min(999, math.floor((room + slots * output.stackSize) / task.yield))
    end

    function Logistics.PlanCraftAcquisition(entries, availableByItem, options)
        options, availableByItem = options or {}, availableByItem or {}
        local clients, planner = FC.Clients, FC.Planner
        local job, root = restockRoot(entries, options, availableByItem)
        if not root or not clients or not clients.GetCraftAcquisitionSnapshot
            or not planner or not planner.PlanCraftRestock then return nil, false end

        local refs, approved, increments, offered, paid, requirements = {}, {}, {}, {}, {}, {}
        local later, future, auction, mail = {}, {}, {}, options.surface == "mail"
        local craftOrders, positionedItems = {}, {}
        local pending = (options.pendingByJob or {})[job.id] or {}
        local observed = options.observedByItem or not mail and Logistics.GetObservedCraftMail and Logistics.GetObservedCraftMail(job) or {}
        for _, entry in ipairs(FC.Queue.GetRequirements(job)) do
            local itemID, requirement = entry.itemID, entry.requirement
            local inMail = requirement.auctionAwaiting or 0
            addUnits(requirements, itemID, entry.quantity)
            addUnits(paid, itemID, inMail)
            if entry.kind == "auction" then addUnits(auction, itemID, entry.quantity) end
            if entry.kind == "vendor" and not options.vendorByItem then
                local quoted = requirement.offer or requirement.quote or requirement
                addUnits(approved, itemID, math.max(0, entry.quantity - inMail))
                increments[itemID] = FC.Queue.VendorIncrement(job, quoted)
            end
            if mail then addUnits(offered, itemID, entry.quantity) end
        end
        for itemID, stage in pairs(options.vendorByItem or {}) do
            local live = type(stage.live) == "table" and stage.live
            addUnits(approved, itemID, math.min(stage.demand, live and live.availableUnits or stage.demand))
            increments[itemID] = stage.increment
        end
        for itemID, quantity in pairs(offered) do
            offered[itemID] = math.min(quantity, availableByItem[itemID] or 0)
        end
        for _, task in ipairs(job.tasks) do
            if not validCount(task.outputItemID) then return nil, false end
            if task.status == "pending" then recordCraftOrder(task, craftOrders, positionedItems) end
            refs[task.outputItemID] = {link = task.outputLink, recipePreview = FC.target == "forever",
                exactVariant = task.outputVariantKey or task.qualityID or task.craftingQuality or task.recipeLevel}
            for _, input in ipairs(task.inputs or {}) do
                local itemID = input.itemID
                if not validCount(itemID) then return nil, false end
                refs[itemID] = refs[itemID] or {link = (options.linksByItem or {})[itemID] or input.itemLink}
            end
        end
        local availability, preferredSupply = {}, {}
        for itemID in pairs(refs) do
            local knownMail = offered[itemID] or 0
            local outstanding = requirements[itemID] or 0
            local unofferedPaid = math.max(0, (paid[itemID] or 0) - knownMail)
            later[itemID] = math.min(math.max(unofferedPaid, pending[itemID] or 0, observed[itemID] or 0),
                math.max(0, outstanding - knownMail))
            approved[itemID] = math.min(approved[itemID] or 0, math.max(0, outstanding - knownMail - later[itemID]))
            local known = knownMail + later[itemID] + approved[itemID]
            -- An accepted route may require a later mailbox, auction, bank or
            -- merchant visit. Budget its stock before the consuming craft
            -- without representing it as an action available at this visit.
            future[itemID] = math.max(0, outstanding - known)
            availability[itemID] = known + future[itemID]
            if knownMail + later[itemID] > 0 then preferredSupply[itemID] = knownMail + later[itemID] end
        end
        if not addCraftOutputs(job, refs, {}) then return nil, true end
        local activeOutput = mail and addActiveIntakeOutput(refs, activeIntakeCraft())
        local snapshot, evaluated = clients.GetCraftAcquisitionSnapshot(refs)
        if not snapshot then return nil, evaluated end
        local physical = {}
        for itemID, item in pairs(snapshot.items) do physical[itemID] = item.carried end
        local carried = FC.Queue.AvailableInventory(physical, job)
        local reserve = options.reserveSlots or 0
        if not validCount(reserve) then return nil, true end

        local initialRoom, prefixes, outputByTask = {}, {}, {}
        local function hasWaveOutputRoom(bags, stages, first)
            local task = stages[first].task
            if first == #stages then
                local output = outputByTask[task]
                if not output then
                    output = {[task.outputItemID] = task.yieldMax or task.yield}
                    outputByTask[task] = output
                end
                return hasCraftOutputRoom(bags, output)
            end
            local outputs = {}
            for index = first, #stages do
                local step = stages[index].task
                local itemID = step.outputItemID
                outputs[itemID] = math.max(outputs[itemID] or 0, step.yieldMax or step.yield)
            end
            return hasCraftOutputRoom(bags, outputs)
        end

        local function intakeRoom(item, specialty)
            local room = 0
            for _, bag in ipairs(item.specialty) do
                room = room + (specialty[bag] or 0) * item.stackSize
            end
            for index = item.mergeIndex or 1, #item.stacks do
                local stack = item.stacks[index]
                if stack.merge and stack.quantity > 0 then
                    room = room + math.max(0, item.stackSize - stack.quantity)
                end
            end
            return room
        end

        local function cachedIntakeRoom(itemID, state, rooms)
            local room = rooms[itemID]
            if room == nil then
                room = intakeRoom(state.items[itemID], state.specialtySlots)
                rooms[itemID] = room
            end
            return room
        end

        local function fitsInitialIntake(amounts, state, rooms, hold)
            local generic = math.max(0, state.freeSlots - hold)
            for itemID, quantity in pairs(amounts) do
                local item = state.items[itemID]
                if not item then return false end
                -- Specialty room shared by multiple items can make a wave
                -- fail later. This check grants each item the full room.
                local room = cachedIntakeRoom(itemID, state, rooms)
                generic = generic - math.max(0, math.ceil((quantity - room) / item.stackSize))
                if generic < 0 then return false end
            end
            return true
        end

        local function opensIntakeRoom(bags)
            if bags.free > snapshot.freeSlots then return true end
            -- A craft can spend general slots while opening a reagent slot
            -- or a matching stack for its next delivery.
            for itemID in pairs(requirements) do
                local item = bags.items[itemID]
                if item and intakeRoom(item, bags.specialty) > cachedIntakeRoom(itemID, snapshot, initialRoom) then
                    return true
                end
            end
            return false
        end

        local function fitCarriedPrefix(stage)
            local counts = prefixes[stage.task]
            if not counts then counts = {}; prefixes[stage.task] = counts end
            if counts[stage.executions] == false then return end
            if counts.executions ~= stage.executions then
                local trial = cloneCraftBags(snapshot, reserve, positionedItems)
                if not FC.Queue.CanProcess(job, stage.task, stage.executions)
                    or not fitCraftStage(trial, stage, craftOrders) or not opensIntakeRoom(trial) then
                    counts[stage.executions] = false
                    return
                end
                counts.executions = stage.executions
                counts.snapshot = {freeSlots = trial.free, specialtySlots = trial.specialty, items = trial.items, rooms = {}}
            end
            return counts.snapshot
        end

        local function fitIntake(stages, needed, executions, fullIntake, hold, topUp, extra)
            local bags
            local initial, rooms = snapshot, initialRoom
            local order, selection, delivered = {}, nil, {}
            local upfront = fullIntake and {}
            local firstIndex = 1
            if stages[1].carriedPrefix then
                if upfront then return end
                local prefix = fitCarriedPrefix(stages[1])
                if not prefix then return end
                initial, rooms = prefix, prefix.rooms
                firstIndex = 2
            end
            if mail then
                local wanted = {}
                for itemID, quantity in pairs(needed) do addUnits(wanted, itemID, math.min(quantity, offered[itemID] or 0)) end
                if not next(needed) and #stages == 1 and stages[1].task == root
                    and executions == (root.remainingExecutions or root.executions) then
                    -- A carried final batch can still have paid deliveries to collect.
                    -- Check the mail and the final output against the same bag space.
                    for itemID, quantity in pairs(paid) do
                        addUnits(wanted, itemID, math.min(quantity, offered[itemID] or 0))
                    end
                end
                for itemID, quantity in pairs(extra or {}) do wanted[itemID] = math.max(wanted[itemID] or 0, quantity) end
                if not next(wanted) and (upfront or next(needed)) then return end
                if options.select and next(wanted) then
                    order, selection = options.select(wanted)
                    if not order then return end
                    for itemID, quantity in pairs(wanted) do
                        if not validCount(order[itemID]) or order[itemID] < quantity then return end
                    end
                else
                    order = wanted
                end
                if not upfront then
                    if not bags and not fitsInitialIntake(order, initial, rooms, hold) then return end
                    bags = bags or cloneCraftBags(initial, hold, positionedItems)
                    if not placeCraftMaterials(bags, order) or not hasWaveOutputRoom(bags, stages, firstIndex)
                        or firstIndex == 1 and not preservesActiveOutput(bags, snapshot, activeOutput) then return end
                end
                for itemID, quantity in pairs(order) do
                    delivered[itemID] = quantity
                    if upfront then addUnits(upfront, itemID, quantity) end
                end
            end

            local purchased, incoming, anticipated, firstFuture, firstPending = {}, {}, {}, {}, {}
            local pendingWave, auctionWave
            if not mail then
                pendingWave, auctionWave = {}, {}
                for itemID, quantity in pairs(needed) do
                    local incomingUnits = math.min(quantity, later[itemID])
                    addUnits(pendingWave, itemID, incomingUnits)
                    local unpaid = math.max(0, quantity - incomingUnits - approved[itemID])
                    addUnits(auctionWave, itemID, math.min(unpaid, future[itemID], auction[itemID] or 0))
                end
            end
            for index = firstIndex, #stages do
                local stage = stages[index]
                local before = {}
                if pendingWave then
                    for itemID, quantity in pairs(stage.needed) do
                        if (pendingWave[itemID] or auctionWave[itemID]) and quantity > (delivered[itemID] or 0) then
                            -- Keep the next mailbox trip balanced even when an
                            -- accepted auction source has not arrived yet.
                            for incomingItemID, units in pairs(pendingWave) do
                                addUnits(before, incomingItemID, units)
                                addUnits(delivered, incomingItemID, units)
                                addUnits(incoming, incomingItemID, units)
                                if upfront or index == 1 then addUnits(firstPending, incomingItemID, units) end
                            end
                            for incomingItemID, units in pairs(auctionWave) do
                                addUnits(before, incomingItemID, units)
                                addUnits(delivered, incomingItemID, units)
                                addUnits(anticipated, incomingItemID, units)
                                if upfront or index == 1 then addUnits(firstFuture, incomingItemID, units) end
                            end
                            pendingWave = nil
                            break
                        end
                    end
                end
                for itemID, quantity in pairs(stage.needed) do
                    local deliveredUnits = math.min(quantity, delivered[itemID] or 0)
                    delivered[itemID], quantity = (delivered[itemID] or 0) - deliveredUnits, quantity - deliveredUnits
                    local deferred = math.min(quantity, (later[itemID] or 0) - (incoming[itemID] or 0))
                    addUnits(incoming, itemID, deferred)
                    quantity = quantity - deferred
                    local increment = increments[itemID] or 1
                    local vendorRoom = (approved[itemID] or 0) - (purchased[itemID] or 0)
                    local amount = math.min(math.ceil(quantity / increment), math.floor(vendorRoom / increment)) * increment
                    if topUp and topUp[itemID] and amount > 0 and index == 1 then
                        local stocked = math.floor(math.min(topUp[itemID], vendorRoom) / increment) * increment
                        amount = math.max(amount, stocked)
                    end
                    local shortage = math.max(0, quantity - amount)
                    if shortage > future[itemID] - (anticipated[itemID] or 0) then return end
                    addUnits(purchased, itemID, amount)
                    addUnits(delivered, itemID, amount - quantity)
                    addUnits(anticipated, itemID, shortage)
                    if upfront or index == 1 then
                        if not mail then addUnits(order, itemID, amount) end
                        addUnits(firstFuture, itemID, shortage)
                        addUnits(firstPending, itemID, deferred)
                    end
                    addUnits(before, itemID, amount + deferred + shortage)
                end
                if extra and not mail and index == 1 then
                    for itemID, maximum in pairs(extra) do
                        local amount = maximum - (purchased[itemID] or 0)
                        if amount > 0 then
                            addUnits(purchased, itemID, amount)
                            addUnits(delivered, itemID, amount)
                            addUnits(order, itemID, amount)
                            addUnits(before, itemID, amount)
                        end
                    end
                end
                if upfront then
                    for itemID, quantity in pairs(before) do addUnits(upfront, itemID, quantity) end
                else
                    local hasIntake = next(before) ~= nil
                    if not bags and hasIntake and not fitsInitialIntake(before, initial, rooms, hold) then return end
                    bags = bags or cloneCraftBags(initial, hold, positionedItems)
                    if hasIntake and (not placeCraftMaterials(bags, before) or not hasWaveOutputRoom(bags, stages, index))
                        or not fitCraftStage(bags, stage, craftOrders) then return end
                end
            end
            if upfront then
                if not fitsInitialIntake(upfront, initial, rooms, hold) then return end
                bags = cloneCraftBags(initial, hold, positionedItems)
                if not placeCraftMaterials(bags, upfront) or not hasWaveOutputRoom(bags, stages, 1)
                    or not preservesActiveOutput(bags, snapshot, activeOutput) then return end
                for _, stage in ipairs(stages) do
                    if not fitCraftStage(bags, stage, craftOrders) then return end
                end
            end
            if firstIndex > 1 then
                -- A carried craft creates the space these supplies need.
                -- Publish the supplies only when the craft has settled.
                order, selection, firstFuture, firstPending = {}, nil, {}, {}
            end
            local first = stages[1]
            local readyCraft = not next(first.needed) and not (upfront and next(upfront))
                and FC.Queue.CanProcess(job, first.task, first.executions)
            return {quantities = order, selection = selection, futureQuantities = firstFuture,
                pendingQuantities = firstPending, fullIntake = fullIntake, intakeQuantities = upfront,
                readyCraft = readyCraft, reserveSlots = hold}
        end

        local function fitWave(stages, needed, executions, fullIntake)
            local finalHold = options.surface == "vendor" and options.finalVendorReserve
            if finalHold then
                for _, stage in ipairs(stages) do
                    if stage.task ~= root then finalHold = nil; break end
                end
            end
            local hold = finalHold and math.min(reserve, finalHold) or reserve
            local fit = fitIntake(stages, needed, executions, fullIntake, hold)
            if finalHold and fit and not next(fit.pendingQuantities) and not next(fit.futureQuantities) then
                local topUp = {}
                local noSpecialtySlots = {}
                for itemID, quantity in pairs(fit.quantities) do
                    if quantity < (approved[itemID] or 0) then
                        local item = snapshot.items[itemID]
                        local merge = intakeRoom(item, noSpecialtySlots)
                        local stacks = math.ceil(math.max(0, quantity - merge) / item.stackSize)
                        local room = merge + stacks * item.stackSize
                        if room > quantity then topUp[itemID] = room end
                    end
                end
                if next(topUp) then
                    -- Extra units can delay an input stack emptying. Replay
                    -- the wave so topping up keeps its proven craft count.
                    return fitIntake(stages, needed, executions, fullIntake, hold, topUp) or fit
                end
            end
            return fit
        end

        local function fillSpareReagentSpace(plan)
            local fit, first = plan.fit, plan.stages[1]
            local vendor = options.surface == "vendor"
            if fit.intakeQuantities or first.carriedPrefix or not (vendor or mail)
                or mail and options.select and not options.selectAtMost then return fit end

            local reserve = fit.reserveSlots
            -- Keep an initial multi-stage pickup in its planned proportions.
            -- A running order can refill the current stage and replay the rest.
            local useNormalForInputs = #plan.stages == 1 or (root.completedExecutions or 0) > 0
            local mandatory, candidates, limits = {}, {}, {}
            for itemID, quantity in pairs(fit.quantities) do addUnits(mandatory, itemID, quantity) end
            for itemID, quantity in pairs(fit.pendingQuantities) do addUnits(mandatory, itemID, quantity) end
            for itemID, quantity in pairs(fit.futureQuantities) do addUnits(mandatory, itemID, quantity) end
            for itemID, maximum in pairs(vendor and approved or offered) do
                local item = snapshot.items[itemID]
                local previous = fit.quantities[itemID] or 0
                -- Outside the next craft, collect only paid supply or more
                -- of an item already selected by the wave.
                if mail and not first.inputs[itemID] and previous == 0 then
                    maximum = math.min(maximum, paid[itemID] or 0)
                end
                if item and (#item.specialty > 0 or useNormalForInputs and first.inputs[itemID]) and maximum > previous then
                    candidates[#candidates + 1] = itemID
                    limits[itemID] = maximum
                end
            end
            if #candidates == 0 then return fit end

            local function spareBags()
                local bags = cloneCraftBags(snapshot, reserve, positionedItems)
                if not placeCraftMaterials(bags, mandatory) then return end
                if not useNormalForInputs then bags.reserve = math.max(bags.reserve, bags.free) end
                return bags
            end
            local bags = spareBags()
            if not bags then return fit end
            table.sort(candidates, function(left, right)
                local leftRequired, rightRequired = first.inputs[left] ~= nil, first.inputs[right] ~= nil
                if leftRequired ~= rightRequired then return leftRequired end
                local leftBags, rightBags = #bags.items[left].specialty, #bags.items[right].specialty
                if leftBags ~= rightBags then return leftBags < rightBags end
                return left < right
            end)

            local function fittingExtra(itemID, maximum)
                if vendor then
                    local increment = increments[itemID] or 1
                    return math.floor(maximum / increment) * increment
                elseif options.selectAtMost then
                    return options.selectAtMost(itemID, maximum) or 0
                end
                return maximum
            end

            local function maximumExtra(itemID, bagState)
                local previous = fit.quantities[itemID] or 0
                local item = bagState.items[itemID]
                local room = intakeRoom(item, bagState.specialty)
                if useNormalForInputs and first.inputs[itemID] then
                    room = room + math.max(0, bagState.free - bagState.reserve) * item.stackSize
                end
                local maximum = math.min(limits[itemID], previous + room)
                maximum = fittingExtra(itemID, maximum)
                return maximum, maximum - previous
            end

            local extra = {}
            for _, itemID in ipairs(candidates) do
                local maximum, added = maximumExtra(itemID, bags)
                if added > 0 and placeCraftMaterial(bags, itemID, added) then extra[itemID] = maximum end
            end
            if not next(extra) then return fit end

            -- Stocking more can change the first stack emptied during the
            -- craft. Recheck the staged output before authorizing a pickup.
            local function replay()
                return fitIntake(plan.stages, plan.needed, plan.executions, false, reserve, fit.quantities, extra)
            end
            local combined = replay()
            if combined or not useNormalForInputs and #candidates == 1 then return combined or fit end

            -- One refill can delay a slot release. Retain independently
            -- fitting additions while keeping this fallback bounded.
            bags, extra = spareBags(), {}
            local best = fit
            for index = 1, math.min(4, #candidates) do
                local itemID = candidates[index]
                local previous = fit.quantities[itemID] or 0
                local maximum, added = maximumExtra(itemID, bags)
                if added > 0 then
                    extra[itemID] = maximum
                    local partial = replay()
                    if not partial and useNormalForInputs and first.inputs[itemID] then
                        -- Filling every open slot can crowd out a starter
                        -- stack. Try smaller lots against the same cast wave.
                        local low, high = previous, maximum - 1
                        while low < high do
                            local middle = math.floor((low + high + 1) / 2)
                            local amount = fittingExtra(itemID, middle)
                            extra[itemID] = amount > previous and amount or nil
                            local trial = amount > previous and replay()
                            if trial then
                                low, partial, maximum = middle, trial, amount
                            elseif amount <= previous then
                                low = middle
                            else
                                high = amount - 1
                            end
                        end
                    end
                    if partial then
                        best = partial
                        extra[itemID] = maximum
                        placeCraftMaterial(bags, itemID, maximum - previous)
                    else
                        extra[itemID] = nil
                    end
                end
            end
            return best
        end

        local deferredPlan
        local remaining = root.remainingExecutions or root.executions
        local function quote(stages, needed, executions)
            if stages[#stages].task == root and executions == remaining then
                local fit = fitWave(stages, needed, executions, true)
                if fit then return fit end
            end
            if options.fullIntakeOnly then return end
            if deferredPlan and options.surface == "vendor" then
                local canPurchase
                for itemID, quantity in pairs(stages[1].needed) do
                    if quantity > later[itemID] and approved[itemID] >= (increments[itemID] or 1) then
                        canPurchase = true
                        break
                    end
                end
                if not canPurchase then return end
            end
            local fit = fitWave(stages, needed, executions, false)
            if fit and (options.surface == "vendor" and not next(fit.quantities)
                or mail and fit.readyCraft and not next(fit.quantities)) then
                -- Keep the best deferred wave, but a smaller wave may already
                -- have its intermediates and offer a purchase we can make now.
                deferredPlan = deferredPlan or {executions = executions, stages = stages, needed = needed, fit = fit}
                return
            end
            return fit
        end

        local minimum = options.fullIntakeOnly and remaining or nil
        local routing = {allowCarriedPrefix = not options.fullIntakeOnly, preferAvailable = preferredSupply,
            canUseCarriedPrefix = fitCarriedPrefix}
        local maximum = craftWaveLimit(snapshot, job, root)
        local plan = maximum > 0 and planner.PlanCraftRestock(job, root, carried, availability, quote, maximum, minimum, routing)
        -- Completed final casts may leave only reagent space. Stock the
        -- remaining intermediate there while the next final batch is blocked.
        local intermediateOnly = options.surface == "vendor" and snapshot.freeSlots == 0
            and (root.completedExecutions or 0) > 0
        if not plan and (mail or intermediateOnly) and not options.fullIntakeOnly then
            for _, task in ipairs(job.tasks) do
                if task ~= root and task.status == "pending" then
                    maximum = craftWaveLimit(snapshot, job, task)
                    plan = maximum > 0 and planner.PlanCraftRestock(job, task, carried, availability, quote, maximum, nil, routing)
                    if plan then break end
                end
            end
        end
        local function stockWaveUpfront(candidate)
            if not candidate or candidate.fit.fullIntake or #candidate.stages < 2
                or candidate.stages[1].carriedPrefix then return end
            local fit = fitWave(candidate.stages, candidate.needed, candidate.executions, true)
            if fit and next(fit.quantities) and not next(fit.futureQuantities) and not next(fit.pendingQuantities) then
                -- This entire wave can be stocked during the current merchant visit.
                -- Keep partial orders separate from complete orders when pooling.
                fit.fullIntake = false
                candidate.fit = fit
                return candidate
            end
        end
        if options.surface == "vendor" and not options.fullIntakeOnly then
            local stocked = (not plan or deferredPlan and deferredPlan.executions >= plan.executions)
                and stockWaveUpfront(deferredPlan)
            plan = stocked or stockWaveUpfront(plan) or plan
        end
        if plan and deferredPlan and deferredPlan.fit.readyCraft and deferredPlan.stages[1].task == root
            and (plan.stages[1].task ~= root or plan.stages[1].executions < deferredPlan.stages[1].executions) then
            local stocked = fillSpareReagentSpace(deferredPlan)
            if next(stocked.quantities) then
                deferredPlan.fit = stocked
                plan = deferredPlan
            else
                plan.fit = fillSpareReagentSpace(plan)
            end
        else
            plan = plan or deferredPlan
            if not plan then return nil, true end
            plan.fit = fillSpareReagentSpace(plan)
        end
        local first = plan.stages[1]
        local wave = {job = job, rootTask = root, executions = plan.executions, task = first.task,
            stageExecutions = first.executions, quantities = plan.fit.quantities,
            selection = options.materialize and options.materialize(plan.fit.quantities) or plan.fit.selection,
            futureQuantities = plan.fit.futureQuantities, pendingQuantities = plan.fit.pendingQuantities,
            fullIntake = plan.fit.fullIntake, intakeQuantities = plan.fit.intakeQuantities,
            reserveSlots = plan.fit.reserveSlots, readyCraft = plan.fit.readyCraft,
            stages = plan.stages}
        if options.surface == "craft" and plan.fit.readyCraft and first.task ~= root and not first.carriedPrefix
            and #plan.stages > 1 then
            local limit = first.task.remainingExecutions or first.task.executions
            for index = 2, #plan.stages do
                local stage = plan.stages[index]
                if stage.task == first.task then limit = limit - stage.executions end
            end
            for itemID, quantity in pairs(first.inputs) do
                limit = math.min(limit, math.floor((carried[itemID] or 0) * first.executions / quantity))
            end
            if limit > first.executions then
                local checkedLimit, checkedResult
                craftWaveExtensions[wave] = function(nativeMax)
                    local maximum = math.min(limit, nativeMax, FC.Queue.CraftExecutionLimit(job, first.task))
                    if maximum <= first.executions then return first.executions end
                    if maximum == checkedLimit then return checkedResult end
                    local stages = {}
                    for index, stage in ipairs(plan.stages) do stages[index] = stage end
                    local expanded = {task = first.task, inputs = {}, needed = first.needed}
                    stages[1] = expanded
                    local function fits(executions)
                        expanded.executions = executions
                        for itemID, quantity in pairs(first.inputs) do
                            expanded.inputs[itemID] = quantity / first.executions * executions
                        end
                        local fit = fitWave(stages, plan.needed, plan.executions, plan.fit.fullIntake)
                        return fit and fit.readyCraft
                    end
                    local best = maximum
                    if not fits(maximum) then
                        -- Budget a few more proofs when extra output would crowd later stages.
                        local low, high = first.executions, maximum - 1
                        while low < high do
                            local middle = math.floor((low + high + 1) / 2)
                            if fits(middle) then low = middle else high = middle - 1 end
                        end
                        best = low
                    end
                    checkedLimit, checkedResult = maximum, best
                    return best
                end
            end
        end
        return wave, true
    end
end

local function vendorStageForJob(stage, job)
    if not stage then return end
    if stage.byJob then return stage.byJob[job] end
    if stage.job == job then return stage end
end

local function vendorOrderQuantity(offer, quantity, budget, skipBagLimit)
    if offer.bundlePrice > 0 then
        local money = GetMoney and GetMoney()
        if type(money) ~= "number" or issecretvalue and issecretvalue(money) then return end
        budget = math.min(money, budget)
    end
    local fitting = skipBagLimit and quantity or vendorBagQuantity(offer, quantity)
    local affordable = FC.Pricing.VendorAffordableQuantity(offer, fitting, budget)
    return affordable and affordable > 0 and Logistics.LimitActiveCraftVendorIntake(offer, affordable) or affordable
end

local function substitutedVendorQuantity(requirement, offer, need)
    if need.vendorBundle then return FC.Pricing.VendorOrderQuantity(offer, need.toBuy) end
    return math.min(need.toBuy, requirement.quantity - (requirement.vendorIssuedUnits or 0))
end

local creditCarriedRequirements

local function vendorBudget(requirement, quoted, entry)
    local pricing = FC.Pricing
    local credited = requirement.quantity - (requirement.remaining or requirement.quantity)
    local units = requirement.vendorIssuedUnits or pricing.VendorOrderQuantity(quoted, credited)
    local copper = requirement.vendorIssuedCopper or pricing.VendorCost(quoted, units)
    local budget = (requirement.maxTotalPrice or pricing.VendorCost(quoted, requirement.quantity))
        - copper - (requirement.auctionSpent or 0)
    if entry and FC.Queue.PurchaseRemaining then
        local _, _, remoteSpend = FC.Queue.PurchaseRemaining(entry.job, requirement, entry.id)
        budget = budget - (remoteSpend or 0)
    end
    return units, copper, budget
end

local function clearUnsentBankAcquisition(job, action)
    if job.acquisition ~= action or action.dispatching or action.status ~= "issued"
        or (action.credited or 0) > 0 then return end
    job.acquisition = nil
    FC.Queue.FinishDeferredInvalidation(job)
    return true
end

local function executeAcquisition(owner, offer, quantity, validate, onDeclined)
    local maximum = offer.kind == "vendor" and offer.availableUnits == nil
        and validCount(offer.slot) and offer.slot > 0 and GetMerchantItemMaxStack
        and GetMerchantItemMaxStack(offer.slot)
    if not validCount(maximum) or quantity <= maximum then
        return pcall(owner.ExecuteAcquisition, offer, quantity, validate, onDeclined)
    end
    local step = offer.bundlePrice % offer.bundleSize == 0 and FC.Pricing.VendorIncrement(offer) or offer.bundleSize
    local stack = math.floor(maximum / step) * step
    if stack == 0 then
        return pcall(owner.ExecuteAcquisition, offer, quantity, validate)
    end
    -- Unlimited stock can be sent in native-sized chunks before the bags
    -- update. Full price denominations on intermediate chunks preserve the
    -- quoted copper total even for a fractional unit price.
    local total = 0
    for _ = 1, 12 do
        local requested = math.min(stack, quantity - total)
        local approved
        local called, ok, reason, issued = pcall(owner.ExecuteAcquisition, offer, requested, function(live, units, copper)
            if not validCount(units) or units < 1 or units > requested or not validate(live, units, copper) then return false end
            approved = units
            return true
        end)
        if not called or ok and (not approved or issued ~= nil and issued ~= approved) then
            return false, false, reason, total + (approved or requested), true
        end
        if not ok then return true, total > 0, reason, total > 0 and total or nil, true end
        total = total + approved
        if total == quantity or approved < requested then break end
    end
    return true, true, nil, total, true
end

local function vendorRejectedAsBusy(owner, accepted, reason, issued)
    local busy = owner.Text and owner.Text.busy
    return accepted == false and issued == nil and busy ~= nil and reason == busy
end

local function acquire(entry, automatic, selection, batch)
    if not currentEntry(entry) then return false, FC.L.alreadyCovered end
    local job, requirement = entry.job, entry.requirement
    local vendorStockpile = job.goal and job.goal.stockpileVendorOffer
    if vendorStockpile and (automatic or selection and selection.kind ~= "vendor") then return false, FC.L.offerChanged end
    if automatic and not acceptedVendor(job, requirement) then return false, FC.L.offerChanged end
    local bankSelection = selection and selection.kind == "bank" and selection
    local vendorSelected = selection ~= nil and selection.kind == "vendor"
    local substituted = entry.kind == "auction" and (automatic == true or vendorSelected)
    local kind = bankSelection and "bank" or substituted and "vendor" or entry.kind
    if kind == "bank" and not bankStockpilePermits(entry) then return false, FC.L.bankStockpileProtected end
    if kind == "vendor" and craftBlocksPurchase(entry.itemID) then return false, FC.L.workflowBusy end
    local parallelVendor = kind == "vendor" and batch ~= nil and canIssueVendor(entry, true)
    local owner = policy()
    local liveOffers
    if substituted then
        if not canUseVendorForAuction(entry) or not (owner and owner.GetAcquisitions and owner.ExecuteAcquisition) then
            return false, FC.L.offerUnavailable
        end
        if vendorSelected then
            liveOffers = {selection.offer}
        else
            for _, offer in ipairs(owner.GetAcquisitions(entry.itemID, job.characterKey) or {}) do
                if offer.kind == "vendor" then
                    liveOffers = {offer}
                    break
                end
            end
        end
        if not liveOffers then return false, FC.L.offerUnavailable end
    end
    if (not job.acquisition or parallelVendor) and (kind == "bank" or kind == "vendor") then
        creditCarriedRequirements(entry.itemID)
    end
    local needed, orderQuantity = FC.Queue.AcquisitionRemaining(job, requirement)
    if kind == "vendor" then
        local allowed = purchaseRemainder(entry, needed)
        if allowed < needed then
            local accepted = requirement.offer or requirement.quote or requirement
            local step = FC.Queue.VendorIncrement(job, accepted)
            needed, orderQuantity = allowed, math.ceil(allowed / step) * step
        end
    end
    if needed <= 0 then
        return false, FC.L.alreadyCovered
    end
    local authorized
    if substituted then
        authorized = vendorAlternative(entry)
        if not authorized then return false, FC.L.offerUnavailable end
    elseif kind == "vendor" and (not job.acquisition or parallelVendor) then
        local auctionNeed = Logistics.GetAuctionNeed(entry, nil, {})
        if (requirement.auctionAwaiting or 0) > 0 or auctionNeed and (auctionNeed.pendingIncoming or 0) > 0 then
            return false, FC.L.shoppingCollectMail
        end
    elseif automatic and entry.kind ~= "vendor" then
        return false, FC.L.offerUnavailable
    end
    entry.quantity = orderQuantity
    local observation = FC.InventoryAdapter.GetStatus()
    local function sameObservation()
        local live = FC.InventoryAdapter.GetStatus()
        return live.reliable and live.source == observation.source
            and live.sourceGeneration == observation.sourceGeneration
    end
    if (automatic or substituted or batch or vendorStockpile)
        and (not observation.reliable or observation.source == "none") then
        return false, observation.reason or FC.L.loading
    end
    local count, reason = FC.InventoryAdapter.Count(entry.itemID)
    if count == nil then return false, reason end
    if job.acquisition and not parallelVendor then
        local credited = inspectAcquisition(job, FC.Queue.GetAcquisition(job, entry.id))
        if job.acquisition and job.acquisition.status == "uncertain" then
            return false, FC.L.acquisitionUncertain
        end
        return credited > 0, credited > 0 and FC.L.acquisitionConfirmed or FC.L.acquisitionPending
    end
    if Logistics.IsWorkflowBusy(batch ~= nil) or kind == "vendor" and craftBlocksPurchase(entry.itemID)
        or kind ~= "vendor" and FC.Execution.IsBusy and FC.Execution.IsBusy() then
        return false, FC.L.workflowBusy
    end
    if (automatic or substituted or batch) and not sameObservation() then return false, FC.L.offerChanged end
    if automatic and not directRestockGoal(entry) then
        -- Both reliable providers report absolute carried units for this actor.
        -- Compare that stock only when no purchase for this job is in flight.
        local baseline = requirement.baseline or count
        requirement.baseline = math.min(baseline, count)
        local gained = count - baseline
        if gained > 0 then
            local credited = FC.Queue.CreditAcquisition(job, entry.id, gained, count)
            if credited > 0 then
                FC:Emit("ACQUISITION_CHANGED", "confirmed", entry, credited, FC.L.acquisitionConfirmed)
                return true, FC.L.acquisitionConfirmed
            end
        end
    end
    if kind ~= "bank" and kind ~= "vendor" then
        local additional = count - (requirement.baseline or count)
        if additional > 0 and FC.Queue.CreditAcquisition(job, entry.id, additional, count) > 0 then
            return true, FC.L.acquisitionConfirmed
        end
        if owner and owner.OpenAuctionRequirement then
            local selection = entry
            if owner.GetShoppingRequirements then
                selection = nil
                for _, candidate in ipairs(owner.GetShoppingRequirements("auction")) do
                    if candidate.jobId == job.id and candidate.id == entry.id
                        and candidate.itemID == entry.itemID and candidate.planRevision == job.planRevision then
                        selection = candidate
                        break
                    end
                end
                if not selection then return false, FC.L.alreadyCovered end
            end
            local opened, why = owner.OpenAuctionRequirement(selection)
            if opened then return true, why end
        end
        return false, FC.L.acquireManually
    end
    if not (owner and owner.ExecuteAcquisition and owner.GetAcquisitions) then
        return false, FC.L.ownerUnavailable
    end
    local quoted = bankSelection and bankSelection.offer or requirement.offer or requirement.quote or requirement
    local offerId = bankSelection and quoted.offerId or entry.offerId
    local estimatedVendor = kind == "vendor" and offerId == nil and requirement.estimate == true
    local cap = authorized and authorized.maxUnitPrice or requirement.maxUnitPrice
        or entry.itemID == job.rootItemID and job.goal and job.goal.maxUnitPrice
    local function matches(live)
        if substituted then return matchesVendorAlternative(live, entry, authorized) end
        return matchesApprovedOffer(live, entry, kind, cap, quoted, offerId, estimatedVendor)
    end
    local offer, changed
    for _, candidate in ipairs(liveOffers or owner.GetAcquisitions(entry.itemID, job.characterKey) or {}) do
        if candidate.offerId == offerId or (estimatedVendor or substituted) and candidate.kind == "vendor" then
            if matches(candidate) then offer = candidate; break end
            changed = true
        end
    end
    if not offer then return false, changed and not substituted and FC.L.offerChanged or FC.L.offerUnavailable end
    local pricing = FC.Pricing
    local quantity = bankSelection and math.min(needed, bankSelection.quantity) or orderQuantity
    if estimatedVendor then quantity = pricing.VendorOrderQuantity(offer, needed) end
    local vendor = offer.kind == "vendor"
    if vendor and not vendorStockpile and Logistics.IsAuctionCheaperForVendor(offer, authorized and authorized.toBuy or needed) then
        return false, FC.L.vendorAuctionCheaper
    end
    if substituted then quantity = substitutedVendorQuantity(requirement, offer, authorized)
    elseif directRestockGoal(entry) then
        quantity = math.min(quantity, restockOrderSize(entry, needed, kind, pricing.VendorIncrement(offer)))
    end
    if quantity <= 0 then return false, FC.L.alreadyCovered end
    local issuedUnits, issuedCopper, budget
    if vendor then
        -- Older saved plans did not distinguish already credited units from
        -- purchased ones. Count those units conservatively towards the cap.
        if substituted then
            issuedUnits, issuedCopper = requirement.vendorIssuedUnits or 0, requirement.vendorIssuedCopper or 0
            budget = authorized.maxTotalPrice
        else
            issuedUnits, issuedCopper, budget = vendorBudget(requirement, quoted, entry)
        end
        local available = substituted and authorized.vendorBundle and quantity or math.min(quantity, requirement.quantity - issuedUnits)
        local staged = batch and vendorStageForJob(batch.stage, job)
        if batch and batch.stage then
            if not staged or staged.revision ~= job.planRevision then return false, FC.L.offerChanged end
            available = math.min(available, staged.remaining[entry.itemID] or 0)
        end
        quantity = vendorOrderQuantity(offer, available, batch and math.min(batch.funds, budget) or budget, staged ~= nil)
        if not quantity or vendorSelected and (quantity > selection.quantity
            or not batch and quantity ~= selection.quantity) then
            return false, FC.L.offerChanged
        end
        if quantity <= 0 then return false, FC.L.offerUnavailable end
        if vendorStockpile and (quantity ~= needed or offer.maxPurchaseUnits and quantity > offer.maxPurchaseUnits) then
            return false, FC.L.offerChanged
        end
    else
        quantity = math.min(quantity, offer.availableUnits or quantity)
        if quantity <= 0 then return false, FC.L.offerUnavailable end
    end
    local staged = vendor and batch and vendorStageForJob(batch.stage, job)
    if staged then
        local amounts, links = {[entry.itemID] = quantity}, {[entry.itemID] = offer.itemLink}
        -- A previous command may have been accepted while its carried stock
        -- is still pending. Its additions share this action's live bag space.
        for _, pendingJob in ipairs(FC.Queue.GetAcquisitionJobs()) do
            for _, pending in ipairs(FC.Queue.Acquisitions(pendingJob)) do
                local material = pendingJob.requirements and pendingJob.requirements[pending.index]
                if material and pending.kind == "vendor" and pending.status == "issued" and validCount(pending.quantity) then
                    local itemID = material.itemID
                    local unresolved = math.max(0, pending.quantity - (pending.credited or 0))
                    if unresolved > 0 then amounts[itemID] = (amounts[itemID] or 0) + unresolved end
                end
            end
        end
        local waves
        if batch.stage.byJob then
            waves = {}
            for member, component in pairs(batch.stage.byJob) do
                waves[member] = component.plan or true
            end
        end
        if not Logistics.CanFitCraftAcquisitions(amounts, {reserveSlots = staged.reserve, linksByItem = links,
            job = job, plan = staged.plan, jobs = waves}) then
            return false, FC.L.clients.noCapacity
        end
    end
    local action = {kind = kind, index = entry.id, quantity = quantity, before = count, startedAt = readClock(),
        credited = 0, status = "issued", dispatching = true, auto = automatic == true,
        addonVersion = FC.version, clientBuild = FC.state.clientBuild,
        source = observation.source, substitutedAuction = substituted or nil}
    local revision = job.planRevision
    if vendor then
        if not FC.Queue.AddVendorAcquisition(job, action) then return false, FC.L.acquisitionPending end
    else job.acquisition = action end
    local function recordIssue(units)
        if not vendor then return end
        local copper = pricing.VendorCost(offer, units)
        action.totalCopper = copper
        requirement.vendorIssuedUnits = issuedUnits + units
        requirement.vendorIssuedCopper = issuedCopper + copper
        if batch then batch.funds = math.max(0, batch.funds - copper) end
        if staged then staged.remaining[entry.itemID] = staged.remaining[entry.itemID] - units end
    end
    local vendorCost
    local function validate(live, units, totalCopper)
        if not live or not matches(live) or not validCount(units)
            or units <= 0 or units % pricing.VendorIncrement(live) ~= 0 then return false end
        if vendor and craftBlocksPurchase(entry.itemID) or kind == "bank" and not bankStockpilePermits(entry) then
            return false
        end
        if staged and (staged.job ~= job or staged.revision ~= job.planRevision or job.status ~= "queued"
            or staged.task and staged.task.status ~= "pending" or units > (staged.remaining[entry.itemID] or 0)) then return false end
        local total = pricing.VendorCost(live, units)
        local outstanding = FC.Queue.AcquisitionRemaining(job, requirement)
        if kind == "vendor" then outstanding = purchaseRemainder(entry, outstanding) end
        if vendor and not vendorStockpile and (Logistics.IsAuctionCheaperForVendor(live, outstanding)
            or units < outstanding and Logistics.IsAuctionCheaperForVendor(live, units)) then return false end
        if substituted then
            local current = vendorAlternative(entry)
            if not current or current.maxUnitPrice ~= cap or current.maxTotalPrice ~= budget
                or substitutedVendorQuantity(requirement, live, current) < units then return false end
        elseif directRestockGoal(entry) and units > restockOrderSize(entry, outstanding, kind, pricing.VendorIncrement(live)) then
            return false
        end
        local accepted = FC.Queue.GetAcquisition(job, entry.id) == action and action.status == "issued"
            and currentEntry(entry) and job.planRevision == revision
            and live.offerId == offer.offerId and live.bundleSize == offer.bundleSize and live.bundlePrice == offer.bundlePrice
            and pricing.VendorIncrement(live) == pricing.VendorIncrement(offer)
            and live.marketContext == offer.marketContext and live.locationKey == offer.locationKey
            and (not automatic or acceptedVendor(job, requirement))
            and (not (automatic or substituted or batch or vendorStockpile) or sameObservation())
            and units <= quantity
            and (vendor and outstanding == needed or not vendor and sameObservation()
                and units <= outstanding and units <= action.quantity - action.credited)
            and (totalCopper == nil or totalCopper == total)
            and (not batch or total <= batch.funds)
            and (not vendor or total <= budget)
        local stockpile = vendorStockpile and FC.Stockpile
        if vendorStockpile then
            if not (accepted and units == quantity and stockpile and stockpile.ValidateVendorPurchase
                and stockpile.ValidateVendorPurchase(job, units, total, live)) then return false end
            if totalCopper ~= nil then
                local policyKey = stockpile.GetPurchasePolicyKey(job, entry.itemID)
                local capture = FC.InventoryAdapter.CaptureVendorCost
                vendorCost = policyKey and capture
                    and capture(vendorCost, live, units, totalCopper, count, observation, job.id, policyKey)
                if not vendorCost then return false end
            end
        elseif accepted and vendor and totalCopper ~= nil and FC.InventoryAdapter.CaptureVendorCost then
            vendorCost = FC.InventoryAdapter.CaptureVendorCost(vendorCost, live, units, totalCopper, count, observation, job.id)
        end
        return accepted
    end
    local onDeclined
    if kind == "bank" then
        onDeclined = function(reason)
            if clearUnsentBankAcquisition(job, action) then
                local protected = reason == "stockpile_supply_changed" or not bankStockpilePermits(entry)
                acquisitionUpdate("blocked", job, action, 0, protected and FC.L.bankStockpileProtected or FC.L.offerChanged)
            end
        end
    end
    local called, ok, why, issued
    if vendorStockpile then
        called, ok, why, issued = pcall(owner.ExecuteAcquisition, offer, quantity, validate)
    else
        called, ok, why, issued = executeAcquisition(owner, offer, quantity, validate, onDeclined)
    end
    action.dispatching = nil
    if not called then
        -- The owner may have issued the native action before throwing.
        action.quantity = issued or quantity
        recordIssue(action.quantity)
        markUncertain(job, action)
        return false, FC.L.acquisitionUncertain, true
    end
    if not ok then
        FC.Queue.RemoveAcquisition(job, action)
        FC.Queue.FinishDeferredInvalidation(job)
        return false, why, true, vendor and vendorRejectedAsBusy(owner, ok, why, issued)
    end
    if vendorStockpile and (not vendorCost or issued and issued ~= quantity)
        or issued ~= nil and (not validCount(issued) or issued <= 0 or issued > quantity
        or issued % pricing.VendorIncrement(offer) ~= 0) then
        recordIssue(quantity)
        markUncertain(job, action)
        return false, FC.L.acquisitionUncertain, true
    end
    action.quantity = issued or quantity
    recordIssue(action.quantity)
    if vendorCost and vendorCost.quantity == action.quantity and vendorCost.copper == action.totalCopper then
        action.vendorCost = vendorCost
    end
    if automatic then acquisitionUpdate("issued", job, action, action.quantity, FC.L.acquisitionPending) end
    inspectAcquisition(job, action)
    if C_Timer and C_Timer.After then
        C_Timer.After(16, function()
            if FC.Queue.GetAcquisition(job, entry.id) == action then
                inspectAcquisition(job, action)
                FC:Emit("ACQUISITION_CHANGED")
            end
        end)
    end
    local feedback = action.status == "confirmed" and FC.L.acquisitionConfirmed or FC.L.acquisitionPending
    return true, feedback, true
end

local function vendorShare(entry, offers, automatic, action, allowAlternative, allowPendingVendor, skipBagLimit)
    local substituted = allowAlternative and entry.kind == "auction"
    if not currentEntry(entry) or FC.Queue.IsClearing(entry.job) or entry.kind ~= "vendor" and not substituted
        or action and FC.Queue.GetAcquisition(entry.job, entry.id) ~= action
        or not action and not canIssueVendor(entry, allowPendingVendor) then return end
    local job, req = entry.job, entry.requirement
    local vendorStockpile = job.goal and job.goal.stockpileVendorOffer
    if automatic and not acceptedVendor(job, req) then return end
    if substituted then
        local need = vendorAlternative(entry)
        if not need then return end
        for _, offer in ipairs(offers) do
            if matchesVendorAlternative(offer, entry, need) and not Logistics.IsAuctionCheaperForVendor(offer, need.toBuy) then
                local requested = substitutedVendorQuantity(req, offer, need)
                local quantity = vendorOrderQuantity(offer, requested, need.maxTotalPrice, skipBagLimit)
                -- Shares stay on bundle boundaries so each charge and receipt
                -- can be credited without rounding across accepted caps.
                if quantity and quantity > 0 and (skipBagLimit or quantity == requested) and quantity <= need.toBuy then
                    return {entry = entry, offer = offer, needed = need.toBuy, requested = requested, quantity = quantity,
                        issuedUnits = req.vendorIssuedUnits or 0, issuedCopper = req.vendorIssuedCopper or 0,
                        budget = need.maxTotalPrice, revision = job.planRevision, substitutedAuction = true}
                end
            end
        end
        return
    end
    local incoming = Logistics.GetAuctionNeed(entry, nil, {})
    if (req.auctionAwaiting or 0) > 0 or incoming and incoming.pendingIncoming > 0 then return end
    local needed, requested = FC.Queue.AcquisitionRemaining(job, req)
    local allowed = purchaseRemainder(entry, needed)
    if allowed <= 0 then return end
    local quoted = req.offer or req.quote or req
    if not validCount(quoted.bundleSize) or quoted.bundleSize < 1 or not validAmount(quoted.bundlePrice) then return end
    if allowed < needed then
        local increment = FC.Queue.VendorIncrement(job, quoted)
        needed, requested = allowed, math.ceil(allowed / increment) * increment
    end
    local estimated = entry.offerId == nil and req.estimate == true
    local cap = req.maxUnitPrice or entry.itemID == job.rootItemID and job.goal and job.goal.maxUnitPrice
    for _, offer in ipairs(offers) do
        if matchesApprovedOffer(offer, entry, "vendor", cap, quoted, entry.offerId, estimated)
            and (vendorStockpile or not Logistics.IsAuctionCheaperForVendor(offer, needed)) then
            local issuedUnits, issuedCopper, budget = vendorBudget(req, quoted, entry)
            local quantity = estimated and FC.Pricing.VendorOrderQuantity(offer, needed) or requested
            if directRestockGoal(entry) then
                quantity = math.min(quantity, restockOrderSize(entry, needed, "vendor", FC.Pricing.VendorIncrement(offer)))
            end
            quantity = math.min(quantity, req.quantity - issuedUnits)
            local purchasable = vendorOrderQuantity(offer, quantity, budget, skipBagLimit)
            if purchasable and purchasable > 0
                and (purchasable >= needed or not vendorStockpile and not Logistics.IsAuctionCheaperForVendor(offer, purchasable)) then
                return {entry = entry, offer = offer, needed = needed, requested = quantity, quantity = purchasable,
                    issuedUnits = issuedUnits, issuedCopper = issuedCopper, budget = budget, revision = job.planRevision}
            end
        end
    end
end

local function sameVendorTerms(left, right)
    return left.offerId == right.offerId and left.itemID == right.itemID and left.bundleSize == right.bundleSize
        and left.bundlePrice == right.bundlePrice and left.locationKey == right.locationKey
        and FC.Pricing.VendorIncrement(left) == FC.Pricing.VendorIncrement(right)
        and left.marketContext == right.marketContext and left.revision == right.revision
        and left.availableUnits == right.availableUnits and left.itemLink == right.itemLink
end

local function quoteVendorGroup(entry, candidates, owner, automatic, batch, allowAlternative)
    if batch and batch.stage or directRestockGoal(entry) or craftBlocksPurchase(entry.itemID)
        or entry.job.goal and entry.job.goal.stockpileVendorOffer then return end
    local blockedItems = vendorReceiptBlocks(batch ~= nil)
    if not blockedItems or blockedItems[entry.itemID] then return end
    local offers = owner.GetAcquisitions(entry.itemID, entry.job.characterKey) or {}
    local first = vendorShare(entry, offers, automatic, nil, allowAlternative, batch ~= nil)
    if not first or first.quantity ~= first.requested then return end
    local shares, jobs, quantity = {}, {}, 0
    local selected
    for _, candidate in ipairs(candidates or FC.Queue.GetRequirements()) do
        local other = candidate.entry or candidate
        local alternative = candidate.entry ~= nil or automatic == true and other.kind == "auction"
        if not candidate.pending and other.itemID == entry.itemID and (other.kind == "vendor" or alternative)
            and not jobs[other.job] and not directRestockGoal(other)
            and not (other.job.goal and other.job.goal.stockpileVendorOffer) then
            local isSelected = other.job == entry.job and other.id == entry.id
            local share = isSelected and first
                or other.job ~= entry.job and vendorShare(other, offers, automatic, nil, alternative, batch ~= nil)
            if share and share.quantity == share.requested and sameVendorTerms(first.offer, share.offer) then
                shares[#shares + 1], jobs[other.job], quantity = share, true, quantity + share.quantity
                if isSelected then selected = true end
            end
        end
    end
    if not selected or #shares < 2 then return end
    local offer = first.offer
    local total = FC.Pricing.VendorCost(offer, quantity)
    if batch and total > batch.funds or vendorOrderQuantity(offer, quantity, total) ~= quantity then return end
    local positions = {}
    for index, job in ipairs(FC.Queue.GetJobs()) do positions[job] = index end
    table.sort(shares, function(left, right) return positions[left.entry.job] < positions[right.entry.job] end)
    return shares, quantity
end

local function buyVendorGroup(shares, quantity, owner, automatic, batch)
    local offer = shares[1].offer
    local pricing = FC.Pricing
    local before, reason = FC.InventoryAdapter.Count(offer.itemID)
    if not validCount(before) then return false, reason or FC.L.loading end
    local stock = FC.InventoryAdapter.GetStatus()
    if not stock.reliable or stock.source == "none" then return false, stock.reason or FC.L.loading end
    for index, share in ipairs(shares) do
        local entry = share.entry
        share.action = {kind = "vendor", index = entry.id, quantity = share.quantity, before = before,
            startedAt = readClock(), credited = 0, status = "issued", dispatching = true, auto = automatic == true,
            addonVersion = FC.version, clientBuild = FC.state.clientBuild, source = stock.source,
            substitutedAuction = share.substitutedAuction}
        if not FC.Queue.AddVendorAcquisition(entry.job, share.action) then
            for previous = 1, index - 1 do
                local prior = shares[previous]
                FC.Queue.RemoveAcquisition(prior.entry.job, prior.action)
            end
            return false, FC.L.acquisitionPending
        end
    end

    local authorized, vendorCost
    local function validate(live, units, totalCopper)
        local now = FC.InventoryAdapter.GetStatus()
        if craftBlocksPurchase(offer.itemID) or type(live) ~= "table" or not sameVendorTerms(offer, live) or not now.reliable
            or now.source ~= stock.source or now.sourceGeneration ~= stock.sourceGeneration
            or FC.InventoryAdapter.Count(offer.itemID) ~= before or not validCount(units)
            or units <= 0 or units > quantity or units % pricing.VendorIncrement(offer) ~= 0 then return false end
        local total = pricing.VendorCost(offer, units)
        local money = GetMoney and GetMoney()
        if totalCopper ~= nil and totalCopper ~= total
            or batch and total > batch.funds
            or total > 0 and (not validCount(money) or money < total) then return false end
        if units < quantity and Logistics.IsAuctionCheaperForVendor(live, units) then return false end
        for _, share in ipairs(shares) do
            local current = vendorShare(share.entry, {live}, automatic, share.action, share.substitutedAuction)
            if not current or current.revision ~= share.revision or current.needed ~= share.needed
                or current.quantity ~= share.quantity or current.budget ~= share.budget
                or current.issuedUnits ~= share.issuedUnits or current.issuedCopper ~= share.issuedCopper then
                return false
            end
        end
        authorized = units
        if totalCopper ~= nil and FC.InventoryAdapter.CaptureVendorCost then
            vendorCost = FC.InventoryAdapter.CaptureVendorCost(vendorCost, live, units, totalCopper, before, stock)
        end
        return true
    end

    local called, ok, why, issued, chunked = executeAcquisition(owner, offer, quantity, validate)
    local uncertain = not called or ok and not chunked and (not authorized or issued ~= nil and issued ~= authorized)
    local remaining = (ok or uncertain) and (chunked and issued or authorized or quantity) or 0
    if uncertain or not vendorCost or vendorCost.quantity ~= remaining
        or vendorCost.copper ~= pricing.VendorCost(offer, remaining) then vendorCost = nil end
    local receivedBefore, started, issuedUnits = before, {}, 0
    for _, share in ipairs(shares) do
        local entry, action = share.entry, share.action
        local units = math.min(remaining, share.quantity)
        remaining, action.dispatching = remaining - units, nil
        if units > 0 then
            action.before, action.quantity = receivedBefore, units
            receivedBefore = receivedBefore + units
            local copper = pricing.VendorCost(offer, issuedUnits + units) - pricing.VendorCost(offer, issuedUnits)
            issuedUnits = issuedUnits + units
            action.totalCopper, action.vendorCost = copper, vendorCost
            entry.requirement.vendorIssuedUnits = share.issuedUnits + units
            entry.requirement.vendorIssuedCopper = share.issuedCopper + copper
            if batch then batch.funds = math.max(0, batch.funds - copper) end
            started[#started + 1] = share
        else FC.Queue.RemoveAcquisition(entry.job, action) end
    end
    for _, share in ipairs(shares) do FC.Queue.FinishDeferredInvalidation(share.entry.job) end
    if uncertain then
        for _, share in ipairs(started) do markUncertain(share.entry.job, share.action) end
        return false, FC.L.acquisitionUncertain, true
    end
    if not ok then return false, why, true, vendorRejectedAsBusy(owner, ok, why, issued) end
    local confirmed = true
    for _, share in ipairs(started) do
        local job, action = share.entry.job, share.action
        acquisitionUpdate("issued", job, action, action.quantity, FC.L.acquisitionPending)
        inspectAcquisition(job, action)
        confirmed = confirmed and action.status == "confirmed"
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(16, function()
            for _, share in ipairs(started) do
                inspectAcquisition(share.entry.job, share.action)
            end
        end)
    end
    return true, confirmed and FC.L.acquisitionConfirmed or FC.L.acquisitionPending, true
end

function Logistics.Acquire(entry, automatic, candidates, batch, selection)
    if entry and purchaseRemainder(entry, 1) == 0 then return false, FC.L.alreadyCovered end
    local owner = policy()
    local allowAlternative = selection ~= nil or automatic == true and entry and entry.kind == "auction"
    if currentEntry(entry) and (entry.kind == "vendor" or allowAlternative) and canIssueVendor(entry, batch ~= nil)
        and owner and owner.GetAcquisitions and owner.ExecuteAcquisition
        and not Logistics.IsPurchaseBlocked(entry.itemID, batch ~= nil) then
        local shares, quantity = quoteVendorGroup(entry, candidates, owner, automatic, batch, allowAlternative)
        if shares then
            creditCarriedRequirements(entry.itemID)
            shares, quantity = quoteVendorGroup(entry, candidates, owner, automatic, batch, allowAlternative)
            if shares then return buyVendorGroup(shares, quantity, owner, automatic, batch) end
        end
    end
    return acquire(entry, automatic, selection, batch)
end

function Logistics.ResolveAcquisition(job)
    if not job or not job.acquisition then return false, FC.L.noAcquisition end
    for _, pending in ipairs(FC.Queue.Acquisitions(job)) do inspectAcquisition(job, pending) end
    if not job.acquisition then return true, FC.L.acquisitionConfirmed end
    local action = job.acquisition
    if action.status ~= "uncertain" then return false, FC.L.acquisitionPending end
    local requirement = job.requirements[action.index]
    if action.baselineInvalid then requirement.baseline = FC.InventoryAdapter.Count(requirement.itemID) end
    if action.kind == "auction" then
        requirement.auctionNeedsReplan = true
    elseif action.kind == "vendor" then
        requirement.autoBuyBlocked = true
        if action.substitutedAuction then requirement.auctionNeedsReplan = true end
    end
    FC.Queue.CloseAcquisition(job)
    return true, FC.L.acquisitionReviewed
end

local function verifiedMailboxInventory()
    local inventory = Flux and Flux.Inventory
    local mail = inventory and inventory.Mail
    if not (mail and type(mail.HasObservedInbox) == "function") then return nil, FC.L.auctionMailboxOwner end
    local generation = inventory.GetSnapshotGeneration and inventory.GetSnapshotGeneration("mail")
    if not (validCount(generation) and generation > 0 and type(mail.GetCount) == "function"
        and FC.InventoryAdapter.GetStatus().reliable) then return end
    local observed, complete = pcall(mail.HasObservedInbox)
    if not observed or complete ~= true then return end
    return inventory
end

function Logistics.ResolveStockpileAcquisition(job, expectedAction)
    local stockpile, queue = FC.Stockpile, FC.Queue
    if not (job and expectedAction and job.acquisition == expectedAction and expectedAction.status == "uncertain"
        and expectedAction.kind == "auction" and job.characterKey == FC.state.characterKey
        and queue.GetJob(job.id) == job and stockpile and stockpile.GetPurchasePolicyKey(job, job.rootItemID)) then
        return false, FC.L.offerChanged
    end
    local requirement = job.requirements[expectedAction.index]
    if not requirement then return false, FC.L.offerChanged end
    expectedAction.stockpileReviewedNotPurchased = true
    local replan = requirement.auctionNeedsReplan
    requirement.auctionNeedsReplan = true
    if queue.CloseAcquisition(job, expectedAction) then return true, FC.L.acquisitionReviewed end
    requirement.auctionNeedsReplan, expectedAction.stockpileReviewedNotPurchased = replan, nil
    return false, FC.L.offerChanged
end

function Logistics.MailboxStatus()
    local inventory, blocker = verifiedMailboxInventory()
    if inventory then return FC.L.diagnosticInboxVerified end
    return blocker and FC.L.diagnosticInboxUpdate or FC.L.diagnosticInboxUnverified
end

local function auctionMailbox(itemID)
    local inventory = Flux and Flux.Inventory
    local mail = inventory and inventory.Mail
    local observed = mail and mail.GetObservedCount
    local mailbox, cached
    if type(observed) == "function" then
        local ok, count, pending = pcall(observed, itemID)
        if ok and validCount(count) then
            mailbox = count
        elseif ok and validCount(pending) then
            cached = pending
        end
    end

    local verifiedInventory, blocker = verifiedMailboxInventory()
    local auction = _G.FluxAuctionRestock
    local function displayOnly()
        return mailbox or (cached and 0), math.max(mailbox or 0, cached or 0), blocker
    end
    if not (auction and auction.GetPolicyCoverage and mail and type(mail.GetCount) == "function"
        and (verifiedInventory or not blocker and type(observed) == "function" and FC.InventoryAdapter.GetStatus().reliable)) then
        return displayOnly()
    end
    local ok, providerCount = pcall(mail.GetCount, itemID)
    if not ok or not validCount(providerCount) then return displayOnly() end
    if type(observed) ~= "function" then
        -- Older FluxUI publishes predicted built-in deliveries in the same count.
        local predicted = 0
        local builtin = inventory.Builtin and inventory.Builtin.Mail
        if builtin and builtin.GetPredictedCount then
            local known, quantity = pcall(builtin.GetPredictedCount, itemID)
            if not known or not validCount(quantity) then return end
            predicted = quantity
        end
        mailbox = math.max(0, providerCount - predicted)
    end
    local known, ownerPending = pcall(auction.GetPolicyCoverage, {}, "item", itemID)
    if not known or not validCount(ownerPending) then return displayOnly() end
    local collector = Flux and Flux.Mail
    local native = collector and collector.GetLogisticsObservedMail and collector.GetLogisticsObservedMail()
    local nativeCount = native and native[itemID]
    if validCount(nativeCount) and nativeCount > 0 then mailbox = math.max(mailbox or 0, nativeCount) end
    -- An explicit purchase can subtract available coverage while the inbox
    -- is unverified. Only an observed count labels a delivery as collectable.
    return mailbox or 0, math.max(mailbox or 0, cached or 0, providerCount, ownerPending), nil, true,
        mailbox ~= nil and verifiedInventory ~= nil
end

local function matchedReceipt(requirement, observed, baselineKey)
    -- Both selected providers report this character's inbox in item units.
    -- A confirmed purchase can overlap the settled snapshot after a handover.
    local awaiting = math.min(requirement.auctionAwaiting or 0, requirement.remaining or requirement.quantity)
    local delta = math.max(0, observed - (requirement[baselineKey] or observed))
    return math.min(awaiting, delta)
end

local function detachedAuctionReceipts(itemID, actorKey)
    local entries = {}
    for _, job in ipairs(FC.Queue.GetReleasedAuctionJobs()) do
        -- Older closed jobs never reconciled their saved awaiting quantity. A
        -- fresh release records that the receipt is still being tracked.
        if job.characterKey == actorKey and job.auctionReceiptsReleased then
            for index, requirement in ipairs(job.requirements or {}) do
                if (requirement.auctionAwaiting or 0) > 0
                    and (not itemID or itemID == requirement.itemID) then
                    entries[#entries + 1] = {job = job, id = index, itemID = requirement.itemID, requirement = requirement}
                end
            end
        end
    end
    return entries
end

local mailScopeCache, observedCraftMailCache
local function mailPlanRevision()
    local queue, inventory = FC.Queue, FC.InventoryAdapter
    local getRevision = inventory.GetPlanningRevision or inventory.GetRevision
    if not queue.GetRevision or not getRevision then return end
    local revision = getRevision()
    if type(revision) ~= "string" and type(revision) ~= "number" then return end
    local readOrderRevision = FC.Clients and FC.Clients.GetCraftStackOrderRevision
    local orderRevision = readOrderRevision and readOrderRevision() or 0
    return tostring(FC.state.characterKey) .. ":" .. tostring(queue.GetRevision()) .. ":" .. tostring(revision)
        .. ":" .. tostring(orderRevision)
end

local function mailCollectionRevision()
    local revision = mailPlanRevision()
    local execution = FC.Execution
    local read = execution and execution.GetActiveIntakeCraft
    if not revision or not read then return revision end
    local task, remaining = read()
    if task then return revision .. ":" .. tostring(task.recipeId) .. ":" .. tostring(remaining) end
    return revision
end

local function craftMailScope()
    local revision = mailPlanRevision()
    local actorKey = FC.state.characterKey
    if revision and mailScopeCache and mailScopeCache.revision == revision and mailScopeCache.actorKey == actorKey then
        return mailScopeCache
    end
    local scope = {revision = revision, actorKey = actorKey, wanted = {}, byJob = {}, jobsByItem = {},
        entries = FC.Queue.GetRequirements()}
    local orders, inventory = FC.NetworkOrders, FC.NetworkInventory
    local actor, checkedActor
    for _, entry in ipairs(scope.entries) do
        local job = entry.job
        if job.rootRecipeId and job.status == "queued" and FC.Queue.CanCraftWithAcquisition(job)
            and not FC.Queue.GetAcquisition(job, entry.id) and currentEntry(entry) then
            local remaining = FC.Queue.AcquisitionRemaining(job, entry.requirement)
            local needed, pending = FC.Queue.PurchaseRemaining(job, entry.requirement, entry.id)
            if pending and pending > 0 and orders and orders.GetLinkedSupply then
                if not checkedActor then
                    checkedActor = true
                    actor = inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
                end
                if actor then
                    -- A linked pickup in the crafter's own inbox is still local demand.
                    for _, order in ipairs(orders.GetLinkedSupply(job.id, entry.id, actor.key)) do
                        if order.localRetrieval and order.sourceKey == actor.key and order.requesterKey == actor.key
                            and order.sourceLocation == "mail" then
                            local untouched = math.max(0, order.quantity - (order.receivedQuantity or 0))
                            needed = needed + (order.pendingSupplyQuantity or untouched)
                        end
                    end
                end
            end
            needed = math.min(needed, remaining)
            if needed > 0 then
                local itemID = entry.itemID
                local byItem = scope.byJob[job] or {}
                byItem[itemID] = (byItem[itemID] or 0) + needed
                scope.byJob[job] = byItem
                local jobs = scope.jobsByItem[itemID] or {}
                jobs[job], scope.jobsByItem[itemID] = true, jobs
                scope.wanted[itemID] = (scope.wanted[itemID] or 0) + needed
            end
        end
    end
    mailScopeCache = scope
    return scope
end

function Logistics.GetObservedCraftMail(job, confirmedOnly)
    local scope = craftMailScope()
    local mail = Flux and Flux.Mail
    local native, nativeRevision
    if mail and mail.GetLogisticsObservedMail then native, nativeRevision = mail.GetLogisticsObservedMail() end
    nativeRevision = nativeRevision or native
    local revision = mailPlanRevision()
    local view = observedCraftMailCache
    if not revision or not view or view.scope ~= scope or view.revision ~= revision
        or view.nativeRevision ~= nativeRevision then
        view = {scope = scope, revision = revision, nativeRevision = nativeRevision, observed = {}, forecast = {}}
        local countInMail = FC.InventoryAdapter.InformationalMailCount
        for itemID, needed in pairs(scope.wanted) do
            local count, cached
            if countInMail then count, cached = countInMail(itemID) end
            local observed = native and native[itemID]
            observed = validCount(observed) and observed or 0
            if validCount(count) and not cached then
                observed = math.max(observed, count)
            end
            if observed > 0 then view.observed[itemID] = math.min(needed, observed) end
            local forecast = math.max(observed, validCount(count) and count or 0)
            if forecast > 0 then view.forecast[itemID] = math.min(needed, forecast) end
        end
        observedCraftMailCache = view
    end
    local items = confirmedOnly and view.observed or view.forecast
    if not job then return items end
    local result = {}
    for itemID, needed in pairs(scope.byJob[job] or {}) do
        if items[itemID] then result[itemID] = math.min(items[itemID], needed) end
    end
    return result
end

local function getWantedCraftMail()
    return craftMailScope().wanted
end

local observeAuctionIncoming
local function listingVariant(itemID, listing)
    local inventory = FC.InventoryAdapter
    return inventory.CraftVariantKey and inventory.CraftVariantKey(itemID, listing.itemLink)
end

local function restockIncoming(exact)
    local items, observations = {}, {}
    local actorKey, build = FC.state.characterKey, tostring(FC.state.build)
    local function addReceipt(entry)
        local itemID, quantity = entry.itemID, entry.requirement.auctionAwaiting or 0
        if entry.job.characterKey ~= actorKey or entry.job.build ~= build or not validCount(itemID) or itemID < 1 then return end
        if not validCount(quantity) then return end
        if quantity < entry.quantity and entry.job.status == "queued" and entry.job.rootRecipeId
            and Logistics.IsAuctionShoppingEntry(entry) then
            local observation = observeAuctionIncoming(itemID, actorKey, observations)
            local matched = observation.matched and observation.matched[entry.requirement]
            if observation.usable and matched then quantity = quantity + (matched.releasedMail or 0) end
        end
        if not validCount(quantity) or quantity <= 0 then return end
        local listing = entry.job.goal and entry.job.goal.stockpileListing
        if exact and listing then
            local key = listingVariant(itemID, listing)
            if not key then return end
            local variants = exact[itemID]
            if not variants then variants = {}; exact[itemID] = variants end
            variants[key] = (variants[key] or 0) + quantity
        else
            items[itemID] = (items[itemID] or 0) + quantity
        end
    end
    -- Released receipts still count for reconciliation and coverage. Only
    -- receipts on active orders create a mail follow-up.
    for _, entry in ipairs(FC.Queue.GetRequirements()) do addReceipt(entry) end
    return FC.Procurement and FC.Procurement.GetIncoming(items, true) or items
end

function Logistics.GetCraftRestockBagReserve()
    local incoming = restockIncoming()
    local items, slots = {}, 0
    local function add(itemID)
        if not items[itemID] then
            items[itemID] = true
            slots = slots + 1
        end
    end
    for itemID, quantity in pairs(incoming) do
        if validCount(itemID) and itemID > 0 and validCount(quantity) and quantity > 0 then add(itemID) end
        if slots == 2 then break end
    end
    if slots < 2 then
        for itemID in pairs(Logistics.GetObservedCraftMail(nil, true)) do
            add(itemID)
            if slots == 2 then break end
        end
    end
    local mailSlots = 0
    local mail = Flux and Flux.Mail
    if slots > 0 and mail and type(mail.GetSetting) == "function" then
        -- FluxUI needs an intake slot above the slots its mail opener keeps free.
        local keepFree = tonumber(mail.GetSetting("OpenAll", "KeepFreeSpace")) or 2
        if validCount(keepFree) then mailSlots = keepFree + 1 end
    end
    local mailReserve = math.max(slots, mailSlots)
    local vendorPending = false
    for _, entry in ipairs(FC.Queue.GetRequirements()) do
        if slots == 2 then break end
        if entry.kind == "vendor" and currentEntry(entry) then
            vendorPending = true
            local carried = FC.InventoryAdapter.Count(entry.itemID)
            if not validCount(carried) or FC.Queue.AvailableCount(entry.itemID, carried, entry.job) == 0 then
                add(entry.itemID)
            end
        end
    end
    return math.max(slots, mailSlots, vendorPending and 1 or 0), mailReserve
end

local upfrontCraftRestock = setmetatable({}, {__mode = "k"})

function Logistics.ShouldAcquireBeforeCraft(job, task)
    if not task or task.status ~= "pending" or not job or job.status ~= "queued"
        or not job.rootRecipeId or not job.rootItemID or job.acquisition or job.vendorAcquisitions
        or job.characterKey ~= FC.state.characterKey or job.goal and job.goal.networkOrderID
        or task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then return false end

    local revision = mailPlanRevision()
    local mail = Flux and Flux.Mail
    local reserveSetting = mail and mail.GetSetting and mail.GetSetting("OpenAll", "KeepFreeSpace")
    local cached = upfrontCraftRestock[job]
    if revision and cached and cached.revision == revision and cached.reserveSetting == reserveSetting then
        return cached.wait
    end

    local entries, available = FC.Queue.GetRequirements(job), {}
    for _, entry in ipairs(entries) do
        if currentEntry(entry) then
            local itemID = entry.itemID
            available[itemID] = (available[itemID] or 0) + entry.quantity
        end
    end
    local plan = next(available) and Logistics.PlanCraftAcquisition(entries, available, {
        surface = "review", fullIntakeOnly = true, reserveSlots = Logistics.GetCraftRestockBagReserve(),
    })
    local wait = plan and plan.fullIntake == true and next(plan.intakeQuantities or {}) ~= nil or false
    if revision then
        upfrontCraftRestock[job] = {revision = revision, reserveSetting = reserveSetting, wait = wait}
    end
    return wait
end

local craftWaveCache = setmetatable({}, {__mode = "k"})

function Logistics.GetCraftRestockWave(job)
    if not stagedVendorRoot(job) or not FC.Queue.CanCraftWithAcquisition(job) then return end
    local reserve = Logistics.GetCraftRestockBagReserve()
    local revision = mailPlanRevision()
    local cached = craftWaveCache[job]
    if revision and cached and cached.revision == revision and cached.reserve == reserve then return cached.plan end
    local plan = Logistics.PlanCraftAcquisition({}, nil, {surface = "craft", job = job, reserveSlots = reserve})
    if revision then craftWaveCache[job] = {revision = revision, reserve = reserve, plan = plan} end
    return plan
end

local craftPackingCache = setmetatable({}, {__mode = "k"})

function Logistics.CanPrepareLargerCraft(job, prep, prepCasts, final, finalCasts)
    local revision = mailPlanRevision()
    local cached = revision and craftPackingCache[job]
    if cached and cached.revision == revision and cached.prep == prep and cached.prepCasts == prepCasts
        and cached.final == final and cached.finalCasts == finalCasts then return cached.fits end
    local fits = Logistics.FitsLargerCraftAfterPacking(job, prep, prepCasts, final, finalCasts)
    if revision then
        craftPackingCache[job] = {revision = revision, prep = prep, prepCasts = prepCasts,
            final = final, finalCasts = finalCasts, fits = fits}
    end
    return fits
end

local function mailAttachmentOptions(attachments, incoming)
    local byItem, available, links = {}, {}, {}
    for _, attachment in ipairs(attachments) do
        local id, quantity = attachment.itemID, attachment.quantity
        if validCount(id) and validCount(quantity) and quantity > 0 and quantity <= (incoming[id] or 0) then
            local item = byItem[id]
            if not item then
                item = {groups = {}, bySize = {}, totals = {0}, byQuantity = {[0] = {}}}
                byItem[id] = item
            end
            links[id] = links[id] or attachment.link
            local group = item.bySize[quantity]
            if not group then
                group = {}
                item.bySize[quantity] = group
                item.groups[#item.groups + 1] = group
            end
            group[#group + 1] = attachment
        end
    end
    for id, item in pairs(byItem) do
        local limit, totals, known = incoming[id], item.totals, item.byQuantity
        for _, group in ipairs(item.groups) do
            local size = group[1].quantity
            local remaining, chunk = math.min(#group, math.floor(limit / size)), 1
            -- Binary groups retain every possible stack count while visiting the
            -- reachable totals only logarithmically many times per stack size.
            while remaining > 0 do
                local copies = math.min(chunk, remaining)
                local units = copies * size
                for index = #totals, 1, -1 do
                    local previous = totals[index]
                    local total = previous + units
                    if total <= limit and not known[total] then
                        known[total] = {group = group, copies = copies, previous = known[previous]}
                        totals[#totals + 1] = total
                    end
                end
                remaining, chunk = remaining - copies, chunk * 2
            end
        end
        item.groups, item.bySize = nil, nil
        table.sort(totals)
        available[id] = totals[#totals]
    end
    return byItem, available, links
end

local function selectMailAttachments(byItem, needed, quantitiesOnly)
    local quantities, selected = {}, not quantitiesOnly and {}
    for id, quantity in pairs(needed) do
        local item = byItem[id]
        if not item then return end
        local first, last = 1, #item.totals
        while first < last do
            local middle = math.floor((first + last) / 2)
            if item.totals[middle] >= quantity then last = middle else first = middle + 1 end
        end
        local picked = item.totals[first]
        if not picked or picked < quantity then return end
        quantities[id] = picked
        if selected then
            local node, used = item.byQuantity[picked], {}
            while node.group do
                local first = (used[node.group] or 0) + 1
                local last = first + node.copies - 1
                for index = first, last do selected[#selected + 1] = node.group[index] end
                used[node.group] = last
                node = node.previous
            end
        end
    end
    return quantities, selected
end

local function largestMailBundle(byItem, itemID, maximum)
    local item = byItem[itemID]
    if not item then return end
    local totals = item.totals
    local first, last = 1, #totals
    while first <= last do
        local middle = math.floor((first + last) / 2)
        if totals[middle] <= maximum then first = middle + 1
        else last = middle - 1 end
    end
    return totals[last]
end

local mailAttachmentJobs = setmetatable({}, {__mode = "k"})
local cachedAuctionMailPlan

local function bindMailOutputs(selected, plans)
    local jobs = {}
    for _, plan in ipairs(plans) do jobs[plan.job] = plan end
    for _, attachment in ipairs(selected) do mailAttachmentJobs[attachment] = jobs end
    return selected
end

local exactMailSelections = setmetatable({}, {__mode = "k"})

local function chooseExactMail(attachments, limits, reserve)
    if not next(limits) then return {} end
    local candidates, bounds, keys = {}, {}, {}
    local keyFor = FC.InventoryAdapter.CraftVariantKey
    if not keyFor then return {} end
    for _, attachment in ipairs(attachments) do
        local id, quantity = attachment.itemID, attachment.quantity
        local variants = limits[id]
        if variants and validCount(quantity) and quantity > 0 then
            local key = keyFor(id, attachment.link)
            local limit = variants[key]
            -- The bag planner models a single merge identity per item ID.
            -- One scan can collect several stacks of the selected variant.
            if limit and quantity <= limit and (not keys[id] or keys[id] == key) then
                keys[id], bounds[id] = key, limit
                candidates[#candidates + 1] = attachment
            end
        end
    end
    local options, counts = mailAttachmentOptions(candidates, bounds)
    local _, selected = selectMailAttachments(options, counts)
    local fitting = Logistics.FittingAuctionMail(selected or {}, reserve)
    for _, attachment in ipairs(fitting) do exactMailSelections[attachment] = keys[attachment.itemID] end
    return fitting
end

local function buildAuctionMailPlan(attachments, reserve)
    local exact = {}
    local paid = restockIncoming(exact)
    local exactMail = chooseExactMail(attachments, exact, reserve)
    if #exactMail > 0 then return exactMail end
    local scope = craftMailScope()
    local limits = {}
    for itemID, quantity in pairs(paid) do limits[itemID] = quantity end
    for itemID, quantity in pairs(scope.wanted) do limits[itemID] = math.max(limits[itemID] or 0, quantity) end
    for itemID in pairs(limits) do
        if craftBlocksPurchase(itemID) then limits[itemID] = nil end
    end
    local byItem, available, links = mailAttachmentOptions(attachments, limits)
    if not next(available) then return {} end

    local function quote(entries, bounds, counts, itemLinks, fullOnly)
        return Logistics.PlanCraftAcquisition(entries, counts, {
            surface = "mail", reserveSlots = reserve, linksByItem = itemLinks, fullIntakeOnly = fullOnly,
            select = function(needed) return selectMailAttachments(bounds, needed, true) end,
            selectAtMost = function(itemID, maximum) return largestMailBundle(bounds, itemID, maximum) end,
            materialize = function(amounts)
                local _, selected = selectMailAttachments(bounds, amounts)
                return selected
            end,
        })
    end
    local plan, evaluated = quote(scope.entries, byItem, available, links)
    if not evaluated then
        local paidItems, paidAvailable = mailAttachmentOptions(attachments, paid)
        local _, selected = selectMailAttachments(paidItems, paidAvailable)
        return Logistics.FittingAuctionMail(selected or {}, reserve)
    end
    if plan and not plan.fullIntake then return bindMailOutputs(plan.selection or {}, {plan}) end

    local groups, sequence = {}, {}
    for _, entry in ipairs(scope.entries) do
        local job = entry.job
        if scope.byJob[job] and (not plan or plan.job ~= job) then
            if not groups[job] then
                groups[job] = {}
                sequence[#sequence + 1] = groups[job]
            end
            groups[job][#groups[job] + 1] = entry
        end
    end
    if #sequence == 0 then return plan and bindMailOutputs(plan.selection or {}, {plan}) or {} end

    local selected, claimed, plans = {}, {}, {}
    local remainingByItem, remainingCounts, remainingLinks = byItem, available, links
    local function include(candidate)
        plans[#plans + 1] = candidate
        if #plans > 1 and not Logistics.CanFitQueuedCraftIntake(plans, reserve, links) then
            plans[#plans] = nil
            return
        end
        for _, attachment in ipairs(candidate.selection or {}) do
            claimed[attachment] = true
            limits[attachment.itemID] = limits[attachment.itemID] - attachment.quantity
            selected[#selected + 1] = attachment
        end
        remainingCounts = nil
    end
    if plan then include(plan) end
    for _, entries in ipairs(sequence) do
        if not remainingCounts then
            local remaining = {}
            for _, attachment in ipairs(attachments) do
                if not claimed[attachment] then remaining[#remaining + 1] = attachment end
            end
            remainingByItem, remainingCounts, remainingLinks = mailAttachmentOptions(remaining, limits)
        end
        if not next(remainingCounts) then break end
        local candidate = quote(entries, remainingByItem, remainingCounts, remainingLinks, true)
        if candidate and candidate.fullIntake then include(candidate) end
    end
    return bindMailOutputs(selected, plans)
end

local function planAuctionMail(attachments, reserve)
    local revision = mailCollectionRevision()
    local cached = cachedAuctionMailPlan
    if revision and cached and cached.revision == revision and cached.reserve == reserve
        and #attachments == #cached.attachments then
        local unchanged = true
        for index, attachment in ipairs(attachments) do
            if attachment ~= cached.attachments[index] then unchanged = false; break end
        end
        if unchanged then return cached.selected end
    end
    local selected = buildAuctionMailPlan(attachments, reserve)
    if revision then
        cachedAuctionMailPlan = {revision = revision, reserve = reserve, attachments = attachments, selected = selected}
    end
    return selected
end

local function canTakeAuctionMail(itemID, quantity, link, reserve, attachment)
    if not validCount(quantity) or quantity < 1 or craftBlocksPurchase(itemID) then return false end
    local exact = {}
    local limit = restockIncoming(exact)[itemID] or 0
    local expected = attachment and exactMailSelections[attachment]
    if expected then
        local variants = exact[itemID]
        local keyFor = FC.InventoryAdapter.CraftVariantKey
        if not variants or not keyFor or keyFor(itemID, link) ~= expected then return false end
        limit = variants[expected] or 0
    elseif attachment and attachment.itemID == itemID and attachment.quantity == quantity then
        limit = math.max(limit, getWantedCraftMail()[itemID] or 0)
    end
    if quantity > limit then return false end
    return Logistics.CanFitCraftAcquisitions({[itemID] = quantity}, {
        reserveSlots = reserve,
        linksByItem = {[itemID] = link},
        jobs = attachment and mailAttachmentJobs[attachment] or craftMailScope().jobsByItem[itemID],
    }) == true
end

function Logistics.BeginExactMailReceipt(itemID, quantity, attachment)
    local key = exactMailSelections[attachment]
    if not key then return end
    local read = FC.InventoryAdapter.CountVariant
    local before = read and read(itemID, key)
    if not validCount(before) then return false end
    return function()
        local count = read(itemID, key)
        return validCount(count) and count - before >= quantity
    end
end

function Logistics.CanTakeLinkedCraftMail(job, itemID, quantity, link)
    if not validCount(quantity) or quantity < 1 or job.status == "uncertain" then return false end
    local mail = Flux and Flux.Mail
    local keepFree = mail and mail.GetSetting and tonumber(mail.GetSetting("OpenAll", "KeepFreeSpace"))
    local reserve = math.max(0, math.floor(keepFree or 2))
    local amounts, links = {[itemID] = quantity}, {[itemID] = link}
    local plan, evaluated = Logistics.PlanCraftAcquisition({}, amounts, {
        surface = "mail", job = job, reserveSlots = reserve, linksByItem = links,
        select = function(wanted)
            if (wanted[itemID] or 0) <= quantity then return amounts end
        end,
        selectAtMost = function(_, maximum)
            return quantity <= maximum and quantity or 0
        end,
    })
    if evaluated then return plan ~= nil and plan.quantities[itemID] == quantity end
    return Logistics.CanFitCraftAcquisitions(amounts, {reserveSlots = reserve, linksByItem = links, job = job})
end

local function observedListingMail(itemID, listing)
    local mail = Flux and Flux.Inventory and Flux.Inventory.Mail
    if mail and mail.GetObservedVariantCount then return mail.GetObservedVariantCount(itemID, listing.itemLink) end
end

local function matchIncoming(itemID, actorKey, mailbox, pending)
    local candidates, receipts, detached = {}, {}, {}
    local function matchingRequirement(job, requirement)
        return requirement.itemID == itemID and job.characterKey == actorKey
    end
    for _, candidate in ipairs(FC.Queue.GetRequirements(nil, matchingRequirement)) do
        if candidate.itemID == itemID and candidate.job.characterKey == actorKey and Logistics.IsAuctionShoppingEntry(candidate) then
            local quantity = FC.Queue.AcquisitionRemaining(candidate.job, candidate.requirement)
            local known = math.min(quantity, candidate.requirement.auctionAwaiting or 0)
            local item = {entry = candidate, incoming = known, mailed = 0, observed = 0}
            item.quantity = quantity
            candidates[#candidates + 1] = item
            if known > 0 then receipts[#receipts + 1] = item end
        end
    end
    for _, entry in ipairs(detachedAuctionReceipts(itemID, actorKey)) do
        local item = {entry = entry, incoming = entry.requirement.auctionAwaiting}
        receipts[#receipts + 1] = item
        detached[#detached + 1] = item
    end
    -- Keep matching independent of the order in which jobs are displayed. Match
    -- the lowest external-inbound baseline first, then spend each observation once.
    table.sort(receipts, function(a, b)
        local left, right = a.entry, b.entry
        local first = left.requirement.auctionOwnerBaseline or math.huge
        local second = right.requirement.auctionOwnerBaseline or math.huge
        if first ~= second then return first < second end
        if left.job.id ~= right.job.id then return left.job.id < right.job.id end
        return left.id < right.id
    end)
    local exact = {}
    local function matchListing(item, listing)
        local costs = Flux and Flux.AcquisitionCosts
        local identity = costs and costs.GetIdentity(listing.itemLink) or listing.itemLink
        local available = exact[identity]
        if available == nil then available = observedListingMail(itemID, listing) or 0 end
        local requirement = item.entry.requirement
        local baseline = requirement.auctionVariantMailBaseline or requirement.auctionMailboxBaseline or available
        local mailed = math.min(mailbox, item.incoming, math.max(0, available - baseline))
        exact[identity] = available - mailed
        return mailed
    end
    -- Exact receipts spend their verified observations before ID-only receipts.
    for _, item in ipairs(receipts) do
        local goal = item.entry.job.goal
        local listing = goal and goal.stockpileListing
        if listing then
            item.mailed = matchListing(item, listing)
            item.observed = item.mailed
            mailbox, pending = mailbox - item.mailed, pending - item.mailed
        end
    end
    for _, item in ipairs(receipts) do
        local requirement = item.entry.requirement
        local goal = item.entry.job.goal
        if not (goal and goal.stockpileListing) then
            item.mailed = matchedReceipt(requirement, mailbox, "auctionMailboxBaseline")
            item.observed = math.max(item.mailed, matchedReceipt(requirement, pending, "auctionOwnerBaseline"))
            mailbox = mailbox - item.mailed
            pending = math.max(mailbox, pending - item.observed)
        end
    end
    return candidates, mailbox, pending, detached, receipts
end

-- Use the same paid-receipt matching as auction acquisition. Stockpile needs
-- the part not yet represented by its inventory snapshot, even after release.
function Logistics.GetStockpilePaidReceipts(itemID, identity)
    local stockpile, queue, actor = FC.Stockpile, FC.Queue, FC.state.characterKey
    if not stockpile or not stockpile.MatchesPurchase then return 0, 0, 0 end
    local hasReceipt
    for _, jobs in ipairs({queue.GetAcquisitionJobs(), queue.GetReleasedAuctionJobs()}) do
        for _, job in ipairs(jobs) do
            if job.characterKey == actor and stockpile.MatchesPurchase(job, itemID, identity) then
                for _, requirement in ipairs(job.requirements or {}) do
                    if requirement.itemID == itemID and (requirement.auctionAwaiting or 0) > 0 then
                        hasReceipt = true
                        break
                    end
                end
            end
            if hasReceipt then break end
        end
        if hasReceipt then break end
    end
    if not hasReceipt then return 0, 0, 0 end
    local mailbox, pending = auctionMailbox(itemID)
    local _, _, _, _, receipts = matchIncoming(itemID, actor, mailbox or 0, pending or 0)
    local paid, mailed, observed, unseenExact = 0, 0, 0, 0
    for _, receipt in ipairs(receipts) do
        if stockpile.MatchesPurchase(receipt.entry.job, itemID, identity) then
            paid = paid + receipt.incoming
            mailed = mailed + (receipt.mailed or 0)
            observed = observed + (receipt.observed or 0)
            local goal = receipt.entry.job.goal
            if goal.stockpileListing then unseenExact = unseenExact + receipt.incoming - (receipt.mailed or 0) end
        end
    end
    return paid, mailed, observed, unseenExact
end

local function incomingByRequirement(itemID, actorKey, mailbox, pending)
    local result = {}
    local candidates, observedPool, overallPool, detached = matchIncoming(itemID, actorKey, mailbox, pending)
    -- A cancelled job does not reserve its confirmed purchase. Return these
    -- units to the shared pool after removing the provider's copy of the receipt.
    local releasedMail = 0
    for _, receipt in ipairs(detached) do
        observedPool, overallPool = observedPool + receipt.mailed, overallPool + receipt.incoming
        releasedMail = releasedMail + receipt.mailed
    end
    for _, candidate in ipairs(candidates) do
        local queued = candidate.entry
        -- A restock shortage already excludes all pre-existing owner inbound
        -- to its final target. Other queue inputs may use that inbound once.
        local goal = queued.job.goal
        if not (goal and (goal.stockpileListing or goal.demandId and queued.job.rootItemID == queued.itemID)) then
            local incoming = math.min(overallPool, candidate.quantity - candidate.incoming)
            local mailed = math.min(observedPool, incoming)
            candidate.incoming, candidate.mailed = candidate.incoming + incoming, candidate.mailed + mailed
            candidate.releasedMail = math.min(releasedMail, mailed)
            releasedMail = releasedMail - candidate.releasedMail
            overallPool, observedPool = overallPool - incoming, observedPool - mailed
        end
        result[queued.requirement] = candidate
    end
    return result, overallPool, observedPool
end

observeAuctionIncoming = function(itemID, characterKey, observations)
    local observation = observations and observations[itemID]
    if observation then return observation end
    local mailbox, pending, blocker, usable, verified = auctionMailbox(itemID)
    local matched, available, availableMail
    if mailbox ~= nil then matched, available, availableMail = incomingByRequirement(itemID, characterKey, mailbox, pending) end
    observation = {blocker = blocker, matched = matched, available = available, availableMail = availableMail,
        usable = usable, verified = verified}
    if observations then observations[itemID] = observation end
    return observation
end

-- The approved plan can contain several indivisible listings. After an outside
-- purchase or a bag gain choose only a lot from a feasible remaining subset.
local function nextAuctionLot(requirement, wanted, waveLimit)
    local candidates, total = {}, 0
    local filled = requirement.auctionLotsFilled or {}
    for index, lot in ipairs(requirement.auctionLots) do
        if validCount(lot.quantity) and lot.quantity > 0 and validCount(lot.total) and lot.total > 0
            and validCount(lot.count) and validCount(filled[index] or 0) then
            local count = math.max(0, lot.count - (filled[index] or 0))
            total = total + count * lot.quantity
            if count > 0 and lot.quantity <= wanted then
                candidates[#candidates + 1] = {index = index, count = count, quantity = lot.quantity}
            end
        end
    end
    if total == wanted then
        for _, lot in ipairs(candidates) do
            if not waveLimit or lot.quantity <= waveLimit then return lot.index end
        end
        return
    end
    if total < wanted or wanted * #candidates > 200000 then return end
    if waveLimit then
        table.sort(candidates, function(left, right)
            local leftFits, rightFits = left.quantity <= waveLimit, right.quantity <= waveLimit
            if leftFits ~= rightFits then return leftFits end
            return left.index < right.index
        end)
    end
    local firstLot = {[0] = 0}
    for _, lot in ipairs(candidates) do
        local unused = {}
        for amount = 0, wanted do
            if firstLot[amount] ~= nil then
                unused[amount] = lot.count
            else
                local previous = amount - lot.quantity
                if (unused[previous] or 0) > 0 then
                    unused[amount] = unused[previous] - 1
                    firstLot[amount] = firstLot[previous] == 0 and lot.index or firstLot[previous]
                end
            end
        end
        if firstLot[wanted] then return firstLot[wanted] end
    end
end

local function auctionIntent(entry, need)
    local listing = entry.job.goal and entry.job.goal.stockpileListing
    local stockpile = FC.Stockpile
    local policy = stockpile and stockpile.GetPurchasePolicyKey
        and stockpile.GetPurchasePolicyKey(entry.job, entry.itemID)
    return {jobId = entry.job.id, id = entry.id, itemID = entry.itemID, kind = "auction", quantity = need.remaining,
        planRevision = entry.job.planRevision, actorKey = entry.job.characterKey, unit = "item",
        -- A minimum of one lets the auction owner apply the total budget while
        -- assembling a commodity offer across price tiers.
        minQuantity = need.minQuantity or 1,
        stackSize = need.stackSize, stackMaxTotalPrice = need.stackMaxTotalPrice,
        exactItemLink = listing and listing.itemLink, exactAuctionID = listing and listing.auctionID,
        exactSeller = listing and listing.seller, stockpilePolicy = policy,
        stockpileCommodity = need.stockpileCommodityReview or nil,
        craftingOrder = need.craftingOrder or nil, allowSurplus = need.allowSurplus,
        maxUnitPrice = need.maxUnitPrice, maxTotalPrice = need.maxTotalPrice,
        vendorBundleSize = need.vendorBounded and not need.vendorPack and need.vendorBundleSize or nil,
        vendorBundlePrice = need.vendorBounded and not need.vendorPack and need.vendorBundlePrice or nil}
end

function Logistics.CanReviewAuctionPrice(entry, need)
    if entry.searchOnly or entry.job.acquisition or not need or not need.mailUsable
        or not need.toBuy or need.toBuy <= 0 or not currentEntry(entry) then return false end
    if need.craftingOrder then return not need.vendorPreferred end
    if entry.procurementKey then return need.reviewable == true and not need.vendorPreferred end
    if need.vendorCost then return false end
    local requirement, goal = entry.requirement, entry.job.goal or {}
    return requirement.kind == "auction" and requirement.estimate == true and not requirement.auctionLots
        and not requirement.auctionNeedsReplan and not goal.demandId and not goal.finishedPurchase
end

local function applyLiveAuctionReview(need)
    local available = GetMoney and GetMoney()
    if validCount(available) and available > 0 then
        need.livePrice = true
        need.maxUnitPrice, need.maxTotalPrice = available, available
    end
end

local function useCraftAuctionPrices(need)
    need.livePrice, need.allowSurplus = true, true
    need.maxUnitPrice, need.maxTotalPrice = nil, nil
end

local function vendorCosts(entry, quantity)
    if quantity <= 0 then return end
    local comparison = vendorComparison(entry, quantity)
    if not comparison then return end
    local goalCap = entry.itemID == entry.job.rootItemID and entry.job.goal and entry.job.goal.maxUnitPrice
    local unit = comparison.bundlePrice / comparison.bundleSize
    if not validAmount(goalCap) or unit <= goalCap then
        local pricing = FC.Pricing
        local cost = pricing.VendorCost(comparison, pricing.VendorOrderQuantity(comparison, quantity))
        return cost, unit, pricing.VendorIncrement(comparison), goalCap, comparison
    end
end

local function procurementAuctionNeed(entry, quantity, observations)
    local need = FC.Procurement.GetNeed(entry)
    local vendorOnly
    if not need then
        local incoming, issued = entry.procurementIncoming or 0, entry.procurementIssued or 0
        local shortage = entry.quantity + issued
        if incoming <= 0 and issued <= 0 and (entry.kind ~= "vendor" or shortage <= 0) then return end
        need = {remaining = shortage + incoming, toBuy = shortage,
            pendingIncoming = incoming, phase = issued > 0 and "buying" or nil}
        if entry.kind ~= "vendor" or issued > 0 or shortage <= 0 then return need end
        vendorOnly = true
    end
    local req = entry.requirement
    local offer
    if vendorOnly then
        -- The explicit route still has a merchant price to display, even
        -- though it must never enable an Auction House purchase.
        local owner = policy()
        local observed = owner and owner.GetVendorPriceEstimate and owner.GetVendorPriceEstimate(entry.itemID)
        local accepted = req.offer or req.quote
        if validVendorComparison(observed, entry.itemID) then offer = observed
        elseif validVendorComparison(accepted, entry.itemID) then offer = accepted end
    elseif need.vendorAlternative or entry.kind == "vendor" then
        offer = vendorComparison(entry, need.toBuy)
        if entry.kind == "vendor" and not offer then vendorOnly = true end
    end
    if offer then
        local price, size = offer.bundlePrice, offer.bundleSize
        need.vendorBundleSize, need.vendorBundlePrice = size, price
        need.vendorUnitPrice = price / size
        need.vendorExactQuantity = offer.exactQuantity == true or nil
        need.vendorCost = FC.Pricing.VendorCost(offer, FC.Pricing.VendorOrderQuantity(offer, need.toBuy))
    end
    if vendorOnly then
        need.vendorPreferred, need.maxUnitPrice, need.maxTotalPrice = true, nil, nil
        return need
    end
    local observation = observeAuctionIncoming(entry.itemID, FC.state.characterKey, observations)
    need.mailKnown, need.mailUsable, need.mailBlocker = observation.verified == true, observation.usable == true, observation.blocker
    if need.craftingOrder then
        useCraftAuctionPrices(need)
    elseif req.auctionLots then
        need.stackIndex = nextAuctionLot(req, need.toBuy)
        local lot = need.stackIndex and req.auctionLots[need.stackIndex]
        if not lot then need.lotBlocked, need.reason = true, "lotsChanged"; return need end
        need.stackSize, need.stackMaxTotalPrice = lot.quantity, lot.total
    end
    if offer and not need.craftingOrder then
        local price, size = offer.bundlePrice, offer.bundleSize
        local fullPack = FC.Pricing.VendorIncrement(offer) > 1
        local totalLimit = need.vendorCost - 1
        local unitLimit = fullPack and totalLimit or math.ceil(price / size)
        need.vendorPack = fullPack or nil
        if need.reviewable then
            need.maxUnitPrice, need.maxTotalPrice = unitLimit, totalLimit
            need.vendorBounded = true
        elseif need.maxTotalPrice and need.maxUnitPrice and need.vendorCost <= need.maxTotalPrice
            and need.vendorUnitPrice <= need.maxUnitPrice then
            need.maxUnitPrice = math.min(need.maxUnitPrice, unitLimit)
            need.maxTotalPrice = math.min(need.maxTotalPrice, totalLimit)
            need.vendorBounded = true
        end
        if need.vendorBounded or entry.kind == "vendor" then
            if need.vendorBounded and fullPack then need.minQuantity = need.toBuy end
            need.vendorLimit = need.vendorBounded and need.maxTotalPrice == totalLimit and need.maxUnitPrice == unitLimit
            local cheaper, market = Logistics.IsAuctionCheaperForVendor(offer, need.toBuy)
            if cheaper then
                need.vendorPreferred = false
            elseif market then
                need.vendorPreferred = market.totalCopper ~= nil
                    or market.vendorCost and need.vendorCost <= market.vendorCost or false
            elseif entry.kind == "vendor" or need.vendorLimit and totalLimit <= 0 then
                need.vendorPreferred = true
            end
        end
    end
    local review = liveAuctionReview
    if not need.craftingOrder and review and review.procurementKey == entry.procurementKey and review.actorKey == entry.job.characterKey
        and Logistics.CanReviewAuctionPrice(entry, need) then
        if need.vendorCost then need.livePrice = true else applyLiveAuctionReview(need) end
        if need.livePrice then need.allowSurplus = true end
    end
    local auction = _G.FluxAuctionRestock
    if not observations and need.mailUsable and auction and auction.GetLogisticsState
        and (need.craftingOrder or (need.maxUnitPrice or 0) > 0 and (need.maxTotalPrice or 0) > 0) then
        local desired = validCount(quantity) and math.min(quantity, need.toBuy) or need.toBuy
        need.phase, need.reason, need.quote = auction.GetLogisticsState(auctionIntent(entry, need), desired)
        need.ready = need.phase == "ready"
        if need.stockpileCheckoutBlocked
            or need.ready and need.stockpileSpendingLimit and need.quote and need.quote.totalCopper > need.stockpileSpendingLimit then
            need.ready, need.reason = false, "overCap"
        end
    end
    return need
end

function Logistics.GetAuctionNeed(entry, quantity, observations)
    if entry.procurementKey then return procurementAuctionNeed(entry, quantity, observations) end
    if not currentEntry(entry, observations ~= nil) or not Logistics.IsAuctionShoppingEntry(entry) then return end
    local requirement = entry.requirement
    local remaining = FC.Queue.AcquisitionRemaining(entry.job, requirement)
    if remaining <= 0 then return end
    local purchase = purchaseRemainder(entry, remaining)
    local cap = requirement.maxUnitPrice
    if validAmount(cap) and cap > 0 then cap = math.floor(cap) else cap = nil end
    local budget = requirement.maxTotalPrice
    local remoteSpend
    if FC.Queue.PurchaseRemaining then
        local _, _, spent = FC.Queue.PurchaseRemaining(entry.job, requirement, entry.id)
        remoteSpend = spent
    end
    local auctionSpent, vendorSpent = (requirement.auctionSpent or 0) + (remoteSpend or 0), requirement.vendorIssuedCopper or 0
    if validAmount(budget) and validCount(auctionSpent) and validCount(vendorSpent) then
        -- Provider estimates retain fractional copper. Authorize only whole
        -- copper at or below the accepted estimate and deduct actual receipts.
        budget = math.max(0, math.floor(budget) - auctionSpent - vendorSpent)
    else budget = nil end
    local result = {remaining = remaining, purchaseRemaining = purchase, maxUnitPrice = cap, maxTotalPrice = budget, ready = false,
        acceptedCashRemaining = budget}
    local goal = entry.job.goal or {}
    local stockpile = FC.Stockpile
    local stockpileKey = stockpile and stockpile.GetPurchasePolicyKey and stockpile.GetPurchasePolicyKey(entry.job, entry.itemID)
    local stockpileUnitCap
    if stockpileKey and stockpile.GetPurchasePriceRevision then
        local revision = stockpile.GetPurchasePriceRevision(stockpileKey)
        result.stockpilePriceRevision = revision
        result.stockpileCheckoutBlocked = revision == nil
        if revision ~= nil and stockpile.GetCurrentPriceLimit then
            stockpileUnitCap = stockpile.GetCurrentPriceLimit(stockpileKey, 1)
            result.stockpileHasNoMaxPrice = stockpileUnitCap == nil
        end
        result.stockpileCanRefresh = not result.stockpileCheckoutBlocked
            and (stockpile.CanRefreshCommodityPurchase and stockpile.CanRefreshCommodityPurchase(entry.job)
                or stockpile.CanRefreshPurchase and stockpile.CanRefreshPurchase(entry.job)) and true or nil
        result.stockpileNeedsNewQuote = goal.stockpileAwaitingQuote or result.stockpileCanRefresh
            and revision ~= (goal.stockpileQuotePriceRevision or 0)
    end
    local auction = _G.FluxAuctionRestock
    result.craftingOrder = auction and auction.SupportsLogisticsCraftingOrder == true
        and (entry.job.rootRecipeId ~= nil or entry.job.outputKind == "enchant")
        and not goal.demandId and not goal.finishedPurchase and requirement.source ~= "manual"
    if result.craftingOrder then useCraftAuctionPrices(result) end
    local observation = observeAuctionIncoming(entry.itemID, entry.job.characterKey, observations)
    result.mailKnown = observation.verified == true
    result.mailUsable = observation.usable == true
    result.mailBlocker = observation.blocker
    local incoming = observation.matched and observation.matched[requirement]
    result.pendingMail = incoming and incoming.mailed or 0
    result.pendingIncoming = incoming and incoming.incoming or math.min(remaining, requirement.auctionAwaiting or 0)
    local wanted = math.min(purchase, math.max(0, remaining - result.pendingIncoming))
    if stockpileUnitCap and wanted > 0 then
        -- The current policy ceiling is informational until the unpaid
        -- remainder is reviewed. It is not the booked budget or a live quote.
        result.stockpileDisplayLimit = stockpileUnitCap * wanted
    end
    if not result.mailUsable then
        local cost, unit, _, _, quote = vendorCosts(entry, purchase)
        result.vendorCost, result.vendorUnitPrice = cost, unit
        result.vendorExactQuantity = quote and quote.exactQuantity == true or nil
        result.auctionCheaper = quote and Logistics.IsAuctionCheaperForVendor(quote, purchase) or nil
        return result
    end
    result.toBuy = restockAllowance(entry, wanted, "auction")
    result.targetLimited = result.toBuy < wanted
    local batch, fullToBuy = entry.shoppingBatch, result.toBuy
    if batch then
        local received = math.max(0, batch.before - fullToBuy)
        result.toBuy = math.min(result.toBuy, math.max(0, batch.quantity - received))
        if result.toBuy == 0 then return result end
    end
    local vendorCost, vendorUnit, increment, goalCap, vendor = vendorCosts(entry, result.toBuy)
    result.vendorCost, result.vendorUnitPrice = vendorCost, vendorUnit
    result.vendorIncrement = increment
    result.auctionCheaper = vendor and Logistics.IsAuctionCheaperForVendor(vendor, result.toBuy) or nil
    if vendor and vendor.exactQuantity == true then
        result.vendorExactQuantity = true
        result.vendorBundleSize, result.vendorBundlePrice = vendor.bundleSize, vendor.bundlePrice
    end
    if not result.craftingOrder and vendorCost and type(requirement.auctionLots) ~= "table" then
        local cheaper = vendorCost - 1
        if requirement.kind == "vendor" and budget then cheaper = math.min(cheaper, budget) end
        result.minQuantity = increment == 1 and 1 or result.toBuy
        result.maxTotalPrice = cheaper
        -- With a whole replacement the aggregate cap is decisive,
        -- including when an auction stack has a fractional unit price.
        result.maxUnitPrice = increment == 1 and math.floor(cheaper / result.toBuy) or cheaper
        if validAmount(goalCap) then result.maxUnitPrice = math.min(result.maxUnitPrice, math.floor(goalCap)) end
    end
    if not result.craftingOrder and type(requirement.auctionLots) == "table" and not result.minQuantity and result.toBuy > 0 then
        result.stackIndex = nextAuctionLot(requirement, fullToBuy, batch and result.toBuy)
        local lot = result.stackIndex and requirement.auctionLots[result.stackIndex]
        if not lot or batch and lot.quantity > result.toBuy then
            result.lotBlocked = true
            result.reason = "lotsChanged"
            return result
        end
        result.stackSize, result.stackMaxTotalPrice = lot.quantity, lot.total
    end
    local review = liveAuctionReview
    if not result.craftingOrder and review and review.job == entry.job and review.requirement == requirement
        and review.revision == entry.job.planRevision and Logistics.CanReviewAuctionPrice(entry, result) then
        applyLiveAuctionReview(result)
    end
    if batch then result.allowSurplus = nil end
    if goal.stockpileCommodityReview then
        result.stockpileCommodityReview = true
        result.toBuy = math.min(result.toBuy, goal.stockpileCommodityQuoteQuantity or result.toBuy)
        result.minQuantity = math.max(1, result.toBuy)
    end
    if result.stockpileCheckoutBlocked or result.stockpileNeedsNewQuote then
        result.reason = result.stockpileCheckoutBlocked and "overCap" or "changed"
        return result
    end
    if not observations and auction and auction.GetLogisticsState
        and (result.craftingOrder or (result.maxUnitPrice or 0) > 0 and (result.maxTotalPrice or 0) > 0) then
        local wanted = validCount(quantity) and math.min(quantity, result.toBuy) or result.toBuy
        if wanted > 0 then
            local phase, reason, quote = auction.GetLogisticsState(auctionIntent(entry, result), wanted)
            result.phase, result.reason, result.quote = phase, reason, quote
        end
        result.ready = result.phase == "ready"
    end
    return result
end

function Logistics.GetAuctionNeeds(entries)
    local result, observations = {}, {}
    for _, entry in ipairs(entries) do
        if entry.job then
            result[entry] = Logistics.GetAuctionNeed(entry, nil, observations)
        elseif entry.searchOnly and validCount(entry.quantity) and entry.quantity > 0 then
            local observation = observeAuctionIncoming(entry.itemID, FC.state.characterKey, observations)
            if observation.available ~= nil then
                local incoming = math.min(observation.available, entry.quantity)
                local mailed = math.min(observation.availableMail, incoming)
                observation.available, observation.availableMail = observation.available - incoming, observation.availableMail - mailed
                result[entry] = {pendingIncoming = incoming, pendingMail = mailed, toBuy = entry.quantity - incoming}
            end
        end
    end
    return result
end

function Logistics.GetAuctionSearchQuantity(entry, need)
    if entry.procurementKey and FC.Procurement then
        return need and need.toBuy or entry.quantity
    end
    local incoming = need and need.pendingIncoming or entry.requirement.auctionAwaiting or 0
    local quantity = need and (need.toBuy or math.max(0, need.remaining - incoming)) or math.max(0, entry.quantity - incoming)
    return purchaseRemainder(entry, quantity)
end

-- Price observations decide which shortages belong in Shopping. An estimate
-- can surface a row, but only the live owner quote can authorize a purchase.
function Logistics.GetAuctionShoppingEntries(preferred, compareVendors)
    local entries = FC.Queue.GetRequirements()
    if FC.Procurement then
        local combined = {}
        for _, entry in ipairs(entries) do combined[#combined + 1] = entry end
        for _, entry in ipairs(FC.Procurement.GetEntries()) do combined[#combined + 1] = entry end
        entries = combined
    end
    local needs = Logistics.GetAuctionNeeds(entries)
    local candidates, items, seen = {}, {}, {}
    for _, entry in ipairs(entries) do
        if entry.kind == "vendor" and (entry.procurementKey or compareVendors) or Logistics.IsAuctionShoppingEntry(entry) then
            local requirement, need = entry.requirement, needs[entry]
            local action = entry.job.acquisition
            local pending = (requirement.auctionAwaiting or 0) > 0 or need and (need.pendingIncoming or 0) > 0
                or action and action.kind == "auction" and action.index == entry.id
            local selected = preferred and (entry.job == preferred.job and entry.id == preferred.id
                or entry.procurementKey and entry.procurementKey == preferred.procurementKey)
            local vendorCost = not (entry.procurementKey or compareVendors or selected or pending) and need and need.vendorCost
            candidates[#candidates + 1] = {entry = entry, vendorCost = vendorCost}
            if vendorCost and not seen[entry.itemID] then
                seen[entry.itemID] = true
                items[#items + 1] = entry.itemID
            end
        end
    end
    local quotes, depth = {}, {}
    if #items > 0 then
        local provider, settings = FC.MarketAdapter or FC.AuctionatorAdapter, Logistics.GetSettings()
        if provider then quotes = provider.QuoteItems(items, nil, settings.provider, settings.allowFallback) or {} end
        local now = marketTime()
        for _, id in ipairs(items) do depth[id] = observedAuctionBook(id, now) end
    end
    local shopping = {}
    for _, candidate in ipairs(candidates) do
        local entry, vendorCost = candidate.entry, candidate.vendorCost
        local keep = not vendorCost
        local quantity = Logistics.GetAuctionSearchQuantity(entry, needs[entry])
        if vendorCost and quantity > 0 then
            local auctionCost, _, evidence = FC.Planner.DirectCost(quotes, entry.itemID, quantity, depth)
            keep = auctionCost and auctionCost < vendorCost
                or not auctionCost and not (evidence and evidence.complete) and entry.kind ~= "vendor"
        end
        if keep then shopping[#shopping + 1] = entry end
    end
    return shopping, needs
end

function Logistics.GetAuctionShoppingRequirements()
    local entries, needs = Logistics.GetAuctionShoppingEntries()
    local shopping = {}
    for _, entry in ipairs(entries) do
        local quantity = Logistics.GetAuctionSearchQuantity(entry, needs[entry])
        if quantity > 0 then
            entry.quantity = quantity
            shopping[#shopping + 1] = entry
        end
    end
    return shopping
end

local function groupedAuction(entries, needs)
    needs = needs or Logistics.GetAuctionNeeds(entries)
    local candidates = {}
    for _, entry in ipairs(entries) do
        local need, req = needs[entry], entry.requirement
        if not entry.procurementKey and currentEntry(entry) and entry.job.rootRecipeId and not FC.Queue.IsClearing(entry.job) and not entry.searchOnly
            and req.kind == "auction" and not entry.job.acquisition
            and not directRestockGoal(entry) and need and need.mailUsable and not need.lotBlocked
            and not need.vendorCost and not need.minQuantity
            and validCount(need.toBuy) and need.toBuy > 0 then
            local quantity = need.stackSize or need.toBuy
            local cap
            if not need.craftingOrder and not need.livePrice and not req.auctionNeedsReplan
                and validCount(need.maxUnitPrice) and validCount(need.maxTotalPrice) then
                local total = math.min(need.maxTotalPrice, need.stackMaxTotalPrice or math.huge)
                cap = math.min(need.maxUnitPrice, math.floor(total / quantity))
            end
            if need.craftingOrder or cap and cap > 0 then
                candidates[#candidates + 1] = {entry = entry, need = need, cap = cap, quantity = quantity}
            end
        end
    end
    table.sort(candidates, function(a, b)
        if a.entry.job.id ~= b.entry.job.id then return a.entry.job.id < b.entry.job.id end
        return a.entry.id < b.entry.id
    end)

    local groups, crafting, capped = {}, {}, {}
    for _, candidate in ipairs(candidates) do
        local entry = candidate.entry
        local byItem = candidate.need.craftingOrder and crafting or capped
        local group = byItem[entry.itemID]
        if not group then
            group = {shares = {}, jobs = {}}
            groups[#groups + 1], byItem[entry.itemID] = group, group
        end
        -- Each accepted job can hold one live acquisition. Recipes and final
        -- outputs can differ as long as the shared material is the same SKU.
        if not group.jobs[entry.job] then
            group.jobs[entry.job] = true
            group.shares[#group.shares + 1] = candidate
        end
    end
    for _, group in ipairs(groups) do
        local shares = group.shares
        if #shares > 1 then
            local leader = shares[1].entry
            local quantity, remaining, incoming, averageLimit, unitLimit = 0, 0, 0, math.huge, math.huge
            local revisions = {}
            local wholeStack, verified = nil, true
            local craftingOrder = shares[1].need.craftingOrder
            for _, share in ipairs(shares) do
                local entry, need = share.entry, share.need
                quantity, remaining = quantity + share.quantity, remaining + need.toBuy
                incoming = incoming + need.pendingIncoming
                if not craftingOrder then
                    averageLimit = math.min(averageLimit, share.cap)
                    unitLimit = math.min(unitLimit, need.maxUnitPrice)
                end
                verified = verified and need.mailKnown
                if need.stackSize then wholeStack = true end
                revisions[#revisions + 1] = ("%d/%d/%q/%d/%d/%d/%d/%d/%d"):format(entry.job.id, entry.id,
                    tostring(entry.job.planRevision), need.toBuy, need.maxUnitPrice or 0, need.maxTotalPrice or 0,
                    need.stackIndex or 0, need.stackSize or 0, need.stackMaxTotalPrice or 0)
            end
            local budget = quantity * averageLimit
            if not craftingOrder and not validCount(budget) then return end
            local need = {entry = leader, remaining = remaining, toBuy = quantity, pendingIncoming = incoming,
                mailKnown = verified, mailUsable = true, maxUnitPrice = wholeStack and averageLimit or unitLimit,
                maxTotalPrice = budget, ready = false,
                craftingOrder = craftingOrder, groupRevision = table.concat(revisions, "|")}
            if craftingOrder then useCraftAuctionPrices(need) end
            if wholeStack then
                -- Each split must still fund one compatible accepted whole
                -- lot. A smaller combined listing would break that approval.
                need.stackSize, need.stackMaxTotalPrice = quantity, need.maxTotalPrice
            end
            local request = auctionIntent(leader, need)
            request.groupRevision = need.groupRevision
            return need, request, shares
        end
    end
end

local function groupedAuctionState(need, request)
    local auction = _G.FluxAuctionRestock
    if auction and auction.GetLogisticsState then
        need.phase, need.reason, need.quote = auction.GetLogisticsState(request, need.toBuy)
        need.ready = need.phase == "ready" and need.quote ~= nil
    end
    return need
end

function Logistics.GetGroupedAuctionNeed(entries, needs)
    local need, request = groupedAuction(entries or {}, needs)
    return need and groupedAuctionState(need, request)
end

local function restockAuctionRows()
    local candidates, needs = Logistics.GetAuctionShoppingEntries()
    local stockpile, entries = FC.Stockpile, {}
    local rows, byItem, displayed = {}, {}, {}
    for _, entry in ipairs(candidates) do
        if not (stockpile and stockpile.GetPurchasePolicyKey and stockpile.GetPurchasePolicyKey(entry.job)) then
            entries[#entries + 1] = entry
            local members = byItem[entry.itemID] or {}
            byItem[entry.itemID], members[#members + 1] = members, entry
        end
    end
    for _, members in pairs(byItem) do
        if #members > 1 then
            local group, request, shares = groupedAuction(members, needs)
            if group then
                groupedAuctionState(group, request)
                if group.reason ~= "noOffer" and group.reason ~= "overCap" then
                    for _, share in ipairs(shares) do displayed[share.entry] = group end
                end
            end
        end
    end
    for _, entry in ipairs(entries) do
        local group = displayed[entry]
        if not group or entry == group.entry then
            local need = needs[entry]
            local quantity = group and group.remaining or Logistics.GetAuctionSearchQuantity(entry, need)
            local incoming = group and group.pendingIncoming or need and need.pendingIncoming or entry.requirement.auctionAwaiting or 0
            if quantity > 0 or incoming > 0 then
                rows[#rows + 1] = {itemID = entry.itemID, quantity = quantity, incoming = incoming,
                    jobId = entry.job.id, id = entry.id, planRevision = entry.job.planRevision,
                    groupRevision = group and group.groupRevision,
                    price = group and group.maxUnitPrice or entry.requirement.unitPrice or entry.requirement.maxUnitPrice}
            end
        end
    end
    return rows
end

creditCarriedRequirements = function(itemID)
    local entries, counts, creditedReceipts = {}, {}, {}
    local exact, variants = {}, {}
    local orders = FC.NetworkOrders
    local function isProcurementCollecting(id)
        return orders and orders.IsCollectingProcurement and orders.IsCollectingProcurement(id)
    end
    local function observe(entry)
        local id, requirement = entry.itemID, entry.requirement
        if counts[id] == nil then counts[id] = FC.InventoryAdapter.Count(id) or false end
        local count = counts[id]
        if count and (not requirement.baseline or count < requirement.baseline) then requirement.baseline = count end
        local listing = entry.job.goal and entry.job.goal.stockpileListing
        if not listing then return end
        exact[entry] = false
        if not count or (requirement.auctionAwaiting or 0) <= 0 then return end
        local key = listingVariant(id, listing)
        if not key then return end
        local receipt = variants[key]
        if not receipt then
            local read = FC.InventoryAdapter.CountVariant
            receipt = {count = read and read(id, key), credited = 0}
            variants[key] = receipt
        end
        if not validCount(receipt.count) then return end
        exact[entry] = receipt
        -- Older saves have no pre-purchase variant count. Establish one from
        -- the first reliable observation instead of claiming pre-existing bags.
        requirement.auctionVariantBaseline = math.min(requirement.auctionVariantBaseline or receipt.count, receipt.count)
    end
    for _, entry in ipairs(FC.Queue.GetRequirements()) do
        if (not itemID or entry.itemID == itemID)
            and not isProcurementCollecting(entry.itemID) then
            observe(entry)
            entries[#entries + 1] = entry
        end
    end
    local detached = detachedAuctionReceipts(itemID, FC.state.characterKey)
    for _, entry in ipairs(detached) do
        if not isProcurementCollecting(entry.itemID) then observe(entry) end
    end
    local function credit(entry, limit)
        local count, requirement = counts[entry.itemID], entry.requirement
        if count and requirement.baseline and count > requirement.baseline then
            return FC.Queue.CreditAcquisition(entry.job, entry.id, math.min(limit, count - requirement.baseline), count)
        end
        return 0
    end
    local function exactGain(entry, receipt)
        return math.max(0, receipt.count - entry.requirement.auctionVariantBaseline - receipt.credited)
    end
    local exactSettled
    -- A bag gain goes to an order's acknowledged purchase before other jobs
    -- can use it as newly available stock. Settle exact claims before ID-only claims.
    for _, entry in ipairs(entries) do
        local receipt = exact[entry]
        if receipt then
            local gain = math.min(entry.requirement.auctionAwaiting, exactGain(entry, receipt))
            if gain > 0 then
                local id = entry.itemID
                local credited = FC.Queue.CreditAcquisition(entry.job, entry.id, gain, counts[id])
                receipt.credited = receipt.credited + credited
                if credited > 0 then
                    exactSettled = true
                    Logistics.RecordStockpilePurchasePickup(entry.job, credited)
                end
                creditedReceipts[id] = (creditedReceipts[id] or 0) + credited
            end
        end
    end
    for _, entry in ipairs(entries) do
        local awaiting = entry.requirement.auctionAwaiting or 0
        if exact[entry] == nil and awaiting > 0 then
            local id = entry.itemID
            local amount = credit(entry, awaiting)
            creditedReceipts[id] = (creditedReceipts[id] or 0) + amount
            Logistics.RecordStockpilePurchasePickup(entry.job, amount)
        end
    end
    local detachedSettled = false
    for _, entry in ipairs(detached) do
        local id, requirement = entry.itemID, entry.requirement
        local count, credited = counts[id], creditedReceipts[id] or 0
        local receipt = exact[entry]
        if count and receipt ~= false then
            local gain = receipt and exactGain(entry, receipt)
                or math.max(0, count - (requirement.baseline or count) - credited)
            local arrived = math.min(requirement.auctionAwaiting, gain)
            requirement.auctionAwaiting = requirement.auctionAwaiting - arrived
            if receipt then receipt.credited = receipt.credited + arrived end
            creditedReceipts[id] = credited + arrived
            if arrived > 0 then detachedSettled = true end
        end
    end
    for _, entry in ipairs(detached) do
        local count, requirement = counts[entry.itemID], entry.requirement
        if count then
            requirement.baseline = math.min(count, (requirement.baseline or count) + (creditedReceipts[entry.itemID] or 0))
        end
    end
    for entry, receipt in pairs(exact) do
        if receipt and receipt.credited > 0 then
            local requirement = entry.requirement
            requirement.auctionVariantBaseline = math.min(receipt.count, requirement.auctionVariantBaseline + receipt.credited)
        end
    end
    for _, entry in ipairs(entries) do
        local job, action = entry.job, entry.job.acquisition
        local restock = job.goal and job.goal.demandId and job.rootItemID == entry.itemID
        local demand = restock and not action and directRestockGoal(entry) and Logistics.GetDemand(job.goal.demandId)
        -- Existing inbox and bank coverage could become carried stock after
        -- acceptance. Such a transfer alone cannot satisfy another commitment.
        -- Once the destination meets the whole target, observed unclaimed bag
        -- gains can close its remaining direct order without another purchase.
        if exact[entry] == nil and not (job.goal and job.goal.stockpileVendorOffer)
            and (not action or action.kind == "auction" or canIssueVendor(entry, true)) and (not restock or demand
            and eligibleForRestock(demand, entry.itemID)
            and destinationStock(demand, entry.itemID, counts[entry.itemID]) >= demand.target) then
            local needed = FC.Queue.AcquisitionRemaining(job, entry.requirement)
            if needed > 0 then credit(entry, needed) end
        end
    end
    if detachedSettled then FC:Emit("QUEUE_CHANGED") end
    local mail = Flux and Flux.Mail
    if exactSettled and mail and mail.NotifyRestockSnapshotReady then mail.NotifyRestockSnapshotReady() end
end

local function creditAuctionReceipt(entry, action, quantity, totalCopper)
    local job, req = entry.job, entry.requirement
    if not req.auctionAwaiting or req.auctionAwaiting == 0 then
        req.auctionOwnerBaseline, req.auctionMailboxBaseline = action.ownerPendingBefore, action.mailboxBefore
        req.auctionVariantBaseline = action.carriedVariantBefore
        req.auctionVariantMailBaseline = action.variantMailBefore
    else
        req.auctionOwnerBaseline = math.min(req.auctionOwnerBaseline or action.ownerPendingBefore, action.ownerPendingBefore)
        req.auctionMailboxBaseline = math.min(req.auctionMailboxBaseline or action.mailboxBefore, action.mailboxBefore)
    end
    req.auctionAwaiting = (req.auctionAwaiting or 0) + quantity
    req.auctionSpent = (req.auctionSpent or 0) + totalCopper
    local stockpile = FC.Stockpile
    if stockpile then stockpile.RecordPurchase(job, quantity, totalCopper) end
    Logistics.InvalidateAuctionDepth(entry.itemID)
    if action.stackIndex then
        req.auctionLotsFilled = req.auctionLotsFilled or {}
        req.auctionLotsFilled[action.stackIndex] = (req.auctionLotsFilled[action.stackIndex] or 0) + 1
    end
    action.status, job.lastAcquisition, job.acquisition = "confirmed", action, nil
end

local function buyForCrafter(entry, quantity, prepareOnly, explicit, reviewPrice, shownOffer)
    local procurement = FC.Procurement
    if Logistics.IsPurchaseBlocked() then return false, FC.L.workflowBusy end
    local auction = _G.FluxAuctionRestock
    local native = auction and (prepareOnly and auction.PrepareLogistics or not prepareOnly and auction.ExecuteLogistics)
    if not native then return false, FC.L.acquireManually end
    if not validCount(quantity) or quantity <= 0 then return false, FC.L.quantityError end
    local need = Logistics.GetAuctionNeed(entry)
    if not need then return false, FC.L.alreadyCovered end
    if not need.mailUsable then return false, need.mailBlocker or FC.L.auctionMailboxUnknown end
    if need.stockpileCheckoutBlocked then return false, "overCap" end
    if reviewPrice and not need.craftingOrder then
        if not prepareOnly or not explicit or not Logistics.CanReviewAuctionPrice(entry, need) then
            return false, FC.L.offerChanged
        end
        liveAuctionReview = {procurementKey = entry.procurementKey, actorKey = entry.job.characterKey}
        need = Logistics.GetAuctionNeed(entry)
        if not need or not need.livePrice then return false, "money" end
    end
    if need.lotBlocked then return false, "lotsChanged" end
    if not need.craftingOrder and ((need.maxUnitPrice or 0) <= 0 or (need.maxTotalPrice or 0) <= 0) then
        return false, FC.L.auctionCapUnknown
    end
    quantity = math.min(quantity, need.toBuy)
    if need.stackSize and quantity < need.stackSize then return false, FC.L.quantityError end
    local function approval(quote)
        if quote and validCount(quote.quantity) and quote.quantity > 0
            and validCount(quote.totalCopper) and quote.totalCopper > 0 then
            local surplus = need.allowSurplus and quote.allowSurplus == true
            if quote.quantity > need.toBuy and not surplus then return end
            return {quantity = quote.quantity, totalCopper = quote.totalCopper,
                procurementKey = entry.procurementKey, actorKey = entry.job.characterKey, allowSurplus = surplus}
        end
    end
    local requiresApproval = need.livePrice or need.reviewable and need.vendorCost ~= nil
    local approvedOffer = requiresApproval and need.ready and approval(need.quote)
    if requiresApproval and not prepareOnly and (not approvedOffer or not shownOffer
        or shownOffer.quantity ~= approvedOffer.quantity or shownOffer.totalCopper ~= approvedOffer.totalCopper) then
        return false, "changed"
    end
    local request = auctionIntent(entry, need)
    local paid, attempt
    local function sameReference(receipt)
        return receipt and receipt.jobId == request.jobId and receipt.id == request.id
            and receipt.itemID == request.itemID and receipt.planRevision == request.planRevision
    end
    local function authorize(receipt, units, copper)
        if craftBlocksPurchase() or not sameReference(receipt) or not validCount(units)
            or units <= 0 then return false end
        local surplus = request.allowSurplus and (prepareOnly or approvedOffer and approvedOffer.allowSurplus
            and approvedOffer.quantity == units)
        if units > quantity and not surplus then return false end
        local current = Logistics.GetAuctionNeed(entry, nil, {})
        if not current or not current.mailUsable or current.lotBlocked or current.stockpileCheckoutBlocked
            or current.stockpilePriceRevision ~= need.stockpilePriceRevision
            or units > current.toBuy and (not surplus or current.toBuy ~= need.toBuy)
            or current.maxUnitPrice ~= request.maxUnitPrice or current.maxTotalPrice ~= request.maxTotalPrice
            or current.stackIndex ~= need.stackIndex or current.livePrice ~= need.livePrice
            or current.craftingOrder ~= need.craftingOrder
            or current.allowSurplus ~= need.allowSurplus
            or current.vendorBounded ~= need.vendorBounded
            or current.vendorPack ~= need.vendorPack
            or current.vendorBundlePrice ~= need.vendorBundlePrice or current.vendorBundleSize ~= need.vendorBundleSize
            or current.vendorExactQuantity ~= need.vendorExactQuantity then return false end
        if copper == nil then return true end
        local money, before = GetMoney and GetMoney(), procurement.CountCarried(entry.itemID)
        local displayed = approvedOffer or shownOffer
        if not validCount(copper) or not validCount(money) or copper > money or not validCount(before)
            or current.stockpileSpendingLimit and copper > current.stockpileSpendingLimit
            or not current.craftingOrder and (copper > current.maxTotalPrice or copper > units * current.maxUnitPrice)
            or current.stackSize and (units ~= current.stackSize or copper > current.stackMaxTotalPrice)
            or current.vendorBounded and not current.vendorPack and copper * current.vendorBundleSize >= units * current.vendorBundlePrice
            or not current.craftingOrder and units > current.toBuy and current.vendorCost and copper >= current.vendorCost
            or displayed and (units ~= displayed.quantity or copper > displayed.totalCopper
                or current.craftingOrder and copper ~= displayed.totalCopper) then return false end
        paid = {quantity = units, copper = copper, before = before}
        return true
    end
    local function observe(event, receipt)
        if not sameReference(receipt) then return end
        if event == "state" then
            if prepareOnly and receipt.phase == "ready" and (requiresApproval or need.vendorCost) then
                local latest = Logistics.GetAuctionNeed(entry)
                local quote = latest and latest.ready and approval(latest.quote)
                if requiresApproval then approvedOffer = quote end
                if need.vendorCost and quote and quote.quantity == need.toBuy then
                    procurementAuctionSamples = procurementAuctionSamples or {}
                    procurementAuctionSamples[entry.itemID] = {at = marketTime(),
                        quantity = quote.quantity, totalCopper = quote.totalCopper}
                end
            elseif need.vendorLimit and quantity == need.toBuy and receipt.reason == "noOffer" then
                procurementAuctionSamples = procurementAuctionSamples or {}
                procurementAuctionSamples[entry.itemID] = {at = marketTime(), quantity = quantity, vendorCost = need.vendorCost}
            end
            FC:Emit("ACQUISITION_CHANGED", "auctionState", entry, nil, FC.L.auctionFeedback[receipt.reason or receipt.phase])
        elseif event == "submitted" and paid and validCount(receipt.attemptID) and receipt.attemptID > 0
            and receipt.quantity == paid.quantity and receipt.totalCopper == paid.copper then
            attempt = procurement.Begin(entry, "auction", paid.quantity, paid.copper, paid.before, need.stackIndex, approvedOffer)
            if attempt then attempt.attemptID = receipt.attemptID end
        elseif attempt and receipt.attemptID == attempt.attemptID then
            if event == "confirmed" and procurement.Confirm(entry, attempt, receipt) then
                Logistics.InvalidateAuctionDepth(entry.itemID)
                FC:Emit("ACQUISITION_CHANGED", "auctionPurchased", entry, attempt.quantity, FC.L.auctionPurchased)
            elseif event == "failed" then
                procurement.Fail(entry, attempt)
            end
        end
    end
    if prepareOnly then return native(request, quantity, authorize, observe, explicit == true) end
    return native(request, quantity, authorize, observe)
end

local function auctionAction(entry, quantity, prepareOnly, explicit, reviewPrice, shownOffer)
    if entry.procurementKey then return buyForCrafter(entry, quantity, prepareOnly, explicit, reviewPrice, shownOffer) end
    if not currentEntry(entry) or not Logistics.IsAuctionShoppingEntry(entry) then return false, FC.L.alreadyCovered end
    if entry.job.acquisition then return false, FC.L.acquisitionPending end
    if Logistics.IsPurchaseBlocked() then
        return false, FC.L.workflowBusy
    end
    local auction = _G.FluxAuctionRestock
    local execute = auction and (prepareOnly and auction.PrepareLogistics or not prepareOnly and auction.ExecuteLogistics)
    if not execute then return false, FC.L.acquireManually end
    if not prepareOnly then creditCarriedRequirements(entry.itemID) end
    local need = Logistics.GetAuctionNeed(entry)
    if not need then return false, FC.L.alreadyCovered end
    if not need.mailUsable then return false, need.mailBlocker or FC.L.auctionMailboxUnknown end
    if need.stockpileCheckoutBlocked then return false, "overCap" end
    if need.stockpileNeedsNewQuote then return false, FC.L.offerChanged end
    if reviewPrice and not need.craftingOrder then
        if not explicit or not Logistics.CanReviewAuctionPrice(entry, need) then return false, FC.L.offerChanged end
        local money = GetMoney and GetMoney()
        if not validCount(money) or money <= 0 then return false, "money" end
        liveAuctionReview = {job = entry.job, requirement = entry.requirement, revision = entry.job.planRevision}
        need = Logistics.GetAuctionNeed(entry)
    end
    if need.lotBlocked then return false, "lotsChanged" end
    if entry.requirement.kind ~= "auction" and entry.requirement.kind ~= "vendor" then return false, FC.L.offerChanged end
    if not need.craftingOrder and ((need.maxUnitPrice or 0) <= 0 or (need.maxTotalPrice or 0) <= 0
        or entry.requirement.auctionNeedsReplan) then return false, FC.L.auctionCapUnknown or FC.L.offerChanged end
    if not validCount(quantity) or quantity <= 0 then return false, FC.L.quantityError end
    quantity = math.min(quantity, need.toBuy)
    if quantity <= 0 then return false, FC.L.alreadyCovered end
    if quantity < (need.stackSize or need.minQuantity or 1) then return false, FC.L.quantityError end
    local approvedOffer
    if prepareOnly and need.livePrice then
        approvedOffer = need.quote
    elseif not prepareOnly and (need.livePrice or need.stockpileCommodityReview) then
        local latest = need.quote
        if not latest or not shownOffer or shownOffer.quantity ~= latest.quantity
            or shownOffer.totalCopper ~= latest.totalCopper
            or latest.quantity > quantity and (not need.allowSurplus or latest.allowSurplus ~= true) then return false, "changed" end
        approvedOffer = {quantity = latest.quantity, totalCopper = latest.totalCopper, allowSurplus = latest.allowSurplus}
    end
    local job = entry.job
    local request = auctionIntent(entry, need)
    local action = {kind = "auction", index = entry.id, quantity = quantity, startedAt = readClock(),
        addonVersion = FC.version, clientBuild = FC.state.clientBuild,
        status = "issued", credited = 0, stackIndex = need.stackIndex, source = FC.InventoryAdapter.GetStatus().source}
    local function sameReference(other)
        return other and other.jobId == request.jobId and other.id == request.id and other.itemID == request.itemID
            and other.planRevision == request.planRevision
    end
    local function authorize(live, units, totalCopper, exact)
        if not (currentEntry(entry) and sameReference(live) and not job.acquisition and not acquiring()
            and not craftBlocksPurchase()
            and job.planRevision == request.planRevision
            and FC.InventoryAdapter.GetStatus().source == action.source
            and validCount(units) and units > 0) then return false end
        local stockpile = FC.Stockpile
        local listing = job.goal and job.goal.stockpileListing
        if listing and (units ~= listing.quantity or totalCopper and (totalCopper ~= listing.total
            or not exact or exact.ownAuction or exact.itemLink ~= listing.itemLink
            or listing.auctionID and exact.auctionID ~= listing.auctionID
            or listing.seller and exact.seller ~= listing.seller)) then return false end
        if stockpile and job.goal and not stockpile.ValidatePurchase(job.goal.finishedPurchase, units, totalCopper,
            listing, job.id) then return false end
        local surplus = request.allowSurplus and (prepareOnly or approvedOffer and approvedOffer.allowSurplus
            and approvedOffer.quantity == units)
        if units > quantity and not surplus then return false end
        if entry.shoppingBatch and not Logistics.IsAuctionBatchCurrent(entry, units) then return false end
        local current = Logistics.GetAuctionNeed(entry)
        if not current or not current.mailUsable or current.lotBlocked or current.stockpileCheckoutBlocked
            or current.stockpileNeedsNewQuote or current.stockpilePriceRevision ~= need.stockpilePriceRevision
            or units > current.toBuy and (not surplus or current.toBuy ~= need.toBuy)
            or current.craftingOrder ~= need.craftingOrder
            or current.maxUnitPrice ~= request.maxUnitPrice or current.maxTotalPrice ~= request.maxTotalPrice
            or (current.minQuantity or 1) ~= request.minQuantity or units < request.minQuantity
            or current.stackIndex ~= action.stackIndex or current.stackSize ~= request.stackSize
            or current.stackMaxTotalPrice ~= request.stackMaxTotalPrice then return false end
        if totalCopper == nil then return true end
        if current.stackSize and (units ~= current.stackSize or totalCopper > current.stackMaxTotalPrice) then return false end
        if approvedOffer and (units ~= approvedOffer.quantity or totalCopper > approvedOffer.totalCopper
            or (current.craftingOrder or current.stockpileCommodityReview) and totalCopper ~= approvedOffer.totalCopper) then return false end
        local money = GetMoney and GetMoney()
        if not validCount(totalCopper) or not validCount(money) or totalCopper > money
            or not current.craftingOrder and (totalCopper > current.maxTotalPrice
                or totalCopper > units * current.maxUnitPrice) then return false end
        local mailbox, pending, _, usable = auctionMailbox(entry.itemID)
        if not usable then return false end
        -- A later purchase's baseline must exclude matching stock from earlier
        -- purchases. Collecting an earlier delivery leaves that baseline intact.
        local _, externalMail, externalPending = matchIncoming(entry.itemID, job.characterKey, mailbox, pending)
        action.mailboxBefore, action.ownerPendingBefore = externalMail, externalPending
        if listing then
            local key, read = listingVariant(entry.itemID, listing), FC.InventoryAdapter.CountVariant
            action.carriedVariantBefore = key and read and read(entry.itemID, key)
            if not validCount(action.carriedVariantBefore) then return false end
            local known, unknown = observedListingMail(entry.itemID, listing)
            action.variantMailBefore = validCount(known) and validCount(unknown)
                and math.min(externalMail, known + unknown) or externalMail
        end
        action.authorized = {quantity = units, totalCopper = totalCopper}
        return true
    end
    local function observe(event, receipt)
        if not receipt or not sameReference(receipt) then return end
        if event == "state" then
            if prepareOnly and need.livePrice and receipt.phase == "ready" then
                local latest = Logistics.GetAuctionNeed(entry)
                approvedOffer = latest and latest.quote
            end
            local message = receipt.reason or receipt.phase
            FC:Emit("ACQUISITION_CHANGED", "auctionState", entry, nil, FC.L.auctionFeedback[message])
            return
        end
        if event == "submitted" then
            if not currentEntry(entry) or job.acquisition then return end
            local approved = action.authorized
            job.acquisition = action
            if not approved or not validCount(receipt.attemptID) or receipt.attemptID <= 0
                or receipt.quantity ~= approved.quantity or receipt.totalCopper ~= approved.totalCopper then
                markUncertain(job, action)
                return
            end
            action.attemptID, action.quantity = receipt.attemptID, receipt.quantity
            acquisitionUpdate("issued", job, action, action.quantity, FC.L.acquisitionPending)
            return
        end
        if job.acquisition ~= action or action.status ~= "issued" or receipt.attemptID ~= action.attemptID then return end
        if event == "confirmed" and action.authorized and receipt.quantity == action.authorized.quantity
            and receipt.totalCopper == action.authorized.totalCopper then
            creditAuctionReceipt(entry, action, receipt.quantity, receipt.totalCopper)
            if not FC.Queue.FinishDeferredInvalidation(job) then FC:Emit("QUEUE_CHANGED") end
            acquisitionUpdate("auctionPurchased", job, action, receipt.quantity, FC.L.auctionPurchased or FC.L.acquisitionConfirmed)
        elseif event == "failed" then
            action.status, job.lastAcquisition, job.acquisition = "failed", action, nil
            FC.Queue.FinishDeferredInvalidation(job)
            acquisitionUpdate("blocked", job, action, 0, receipt.reason or FC.L.offerChanged)
        else
            markUncertain(job, action)
        end
    end
    if prepareOnly then return execute(request, quantity, authorize, observe, explicit == true) end
    return execute(request, quantity, authorize, observe)
end

function Logistics.PrepareAuction(entry, quantity, explicit, reviewPrice)
    return auctionAction(entry, quantity, true, explicit, reviewPrice)
end

function Logistics.BuyAuction(entry, quantity, shownOffer)
    return auctionAction(entry, quantity, false, nil, nil, shownOffer)
end

-- A Stockpile cell resumes only the auction requirement it approved.
do
    local scheduled
    local function purchaseDelivery(job)
        local goal = job and job.goal
        local route = goal and goal.stockpileRoute
        if not (route and not route.orderID and route.received == goal.quantity and job.status == "complete"
            and job.characterKey == FC.state.characterKey and validCount(route.received) and route.received > 0) then return end
        local inventory = FC.NetworkInventory
        local actor = inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
        if not actor or actor.key ~= route.buyerKey then return end
        return {stockpilePurchase = true, recipientKey = route.recipientKey, itemID = job.rootItemID,
            requestedIdentity = route.identity, jobID = job.id, requirementID = 1, quantity = route.received,
            receiptID = ("stockpile-pickup/%s/%s"):format(job.build, job.id)}
    end

    function Logistics.ValidateStockpilePurchaseDelivery(data)
        if type(data) ~= "table" or data.stockpilePurchase ~= true or data.purchaseOrderID ~= nil then return false end
        local job = FC.Queue.GetJob(data.jobID)
        local proof = purchaseDelivery(job)
        return proof ~= nil and data.recipientKey == proof.recipientKey and data.itemID == proof.itemID
            and data.requestedIdentity == proof.requestedIdentity and data.jobID == proof.jobID
            and data.quantity == proof.quantity and data.receiptID == proof.receiptID
            and data.requirementID == proof.requirementID
    end

    local function routeStockpilePurchases()
        scheduled = nil
        local orders, queue = FC.NetworkOrders, FC.Queue
        if not (FC.state.ready and orders and orders.CreateProcurementTransfer and queue and queue.GetJobs) then return end
        local routed
        for _, job in ipairs(queue.GetJobs()) do
            local data = purchaseDelivery(job)
            if data then
                local order = orders.CreateProcurementTransfer(data)
                if order then job.goal.stockpileRoute.orderID, routed = order.id, true end
            end
        end
        local followup = routed and FC.NetworkFollowup
        if followup and followup.AutoStageAtMailbox then followup.AutoStageAtMailbox() end
    end

    local function scheduleStockpilePurchases()
        if scheduled then return end
        if C_Timer and C_Timer.After then
            scheduled = true
            C_Timer.After(0, routeStockpilePurchases)
        else
            routeStockpilePurchases()
        end
    end

    function Logistics.RecordStockpilePurchasePickup(job, quantity)
        local goal = job.goal
        local route = goal and goal.stockpileRoute
        if not (route and not route.orderID and validCount(quantity) and quantity > 0) then return end
        route.received = math.min(goal.quantity, (route.received or 0) + quantity)
        if route.received == goal.quantity then scheduleStockpilePurchases() end
    end

    function Logistics.InitializeStockpilePurchaseDelivery()
        local inbox = Flux and Flux.Mail and Flux.Mail.Inbox
        if inbox and inbox.RegisterMailboxEvents then
            inbox.RegisterMailboxEvents(scheduleStockpilePurchases, function() end)
        elseif Flux and Flux.Events then
            Flux.Events.Register("MAIL_SHOW", scheduleStockpilePurchases)
        end
        scheduleStockpilePurchases()
    end
end

function Logistics.GetStockpileCheckout(policyKey)
    local stockpile, queue = FC.Stockpile, FC.Queue
    if type(policyKey) ~= "string" or not stockpile or not stockpile.GetPurchasePolicyKey or not queue then return end
    for _, job in ipairs(queue.GetOpenJobs()) do
        if stockpile.GetPurchasePolicyKey(job) == policyKey then
            for _, entry in ipairs(queue.GetRequirements(job)) do
                if Logistics.IsAuctionShoppingEntry(entry) then return entry, Logistics.GetAuctionNeed(entry) end
            end
        end
    end
end

function Logistics.SelectStockpileCheckout(job)
    local stockpile = FC.Stockpile
    local policyKey = job and stockpile and stockpile.GetPurchasePolicyKey(job)
    local entry, need = Logistics.GetStockpileCheckout(policyKey)
    if not entry or entry.job ~= job or not need or need.toBuy <= 0 then return false, FC.L.offerChanged end
    return Logistics.PrepareAuction(entry, need.toBuy, true)
end

function Logistics.RefreshStockpilePurchase(job, done)
    local stockpile = FC.Stockpile
    if not stockpile or not stockpile.CanRefreshPurchase then return false, FC.L.offerChanged end
    local fixedPolicy = stockpile.CanRefreshCommodityPurchase and stockpile.CanRefreshCommodityPurchase(job)
    if fixedPolicy then
        if job.status ~= "queued" then return false, FC.L.offerChanged end
        if Logistics.IsPurchaseBlocked(fixedPolicy.itemID) then return false, FC.L.workflowBusy end
        local terms = FC.Queue.ReviewStockpileCommodityRemainder(job)
        if not terms then return false, "noOffer" end
        local prepared, reason = Logistics.SelectStockpileCheckout(job)
        done(prepared and job or nil, not prepared and (reason or "changed") or nil)
        return true
    end
    local policy, link = stockpile.CanRefreshPurchase(job)
    if not policy or not link then return false, FC.L.offerChanged end
    if Logistics.IsPurchaseBlocked(policy.itemID) then return false, FC.L.workflowBusy end
    local policyKey = stockpile.GetPurchasePolicyKey(job, policy.itemID)
    local priceRevision = stockpile.GetPurchasePriceRevision(policyKey)
    return Logistics.ScanFinishedPurchasePrice(policy.itemID, link, function(found, incomplete, failure)
        if not found or incomplete or stockpile.GetPurchasePriceRevision(policyKey) ~= priceRevision then
            done(nil, failure or "changed")
            return
        end
        local offer = stockpile.GetReplacementPurchaseOffer(job)
        if not offer then done(nil, "noOffer"); return end
        local requirement = job.requirements[1]
        local sameListing = not offer.listing and not job.goal.stockpileListing
            or Logistics.IsSameAuctionListing(offer.listing, job.goal.stockpileListing)
        local sameLimit = offer.commodity and job.goal.stockpileCommodityReview
            and offer.maxUnitPrice == requirement.maxUnitPrice and offer.maxTotalPrice == requirement.maxTotalPrice
            or not offer.commodity and offer.total == requirement.maxTotalPrice
        if job.goal.stockpileAwaitingQuote or not sameListing or offer.quantity ~= job.goal.quantity or not sameLimit
            or priceRevision ~= (job.goal.stockpileQuotePriceRevision or 0) then
            local replacement, reason = Logistics.QueueFinishedPurchase(policy.itemID, offer.quantity, link,
                offer.total, policyKey, offer.listing, job, offer)
            if not replacement then done(nil, reason or "changed"); return end
            job = replacement
        end
        local prepared, reason = Logistics.SelectStockpileCheckout(job)
        done(job, not prepared and (reason or "changed") or nil)
    end, true, {stockpilePolicy = policyKey, jobId = job.id, planRevision = job.planRevision})
end

function Logistics.BuyStockpileCheckout(policyKey, shownQuote)
    local entry, need = Logistics.GetStockpileCheckout(policyKey)
    local quote = need and need.ready and need.mailUsable and need.quote
    local stockpile = FC.Stockpile
    local priceRevision = stockpile and stockpile.GetPurchasePriceRevision and stockpile.GetPurchasePriceRevision(policyKey)
    if not quote or type(shownQuote) ~= "table" or shownQuote.jobID ~= entry.job.id
        or shownQuote.requirementID ~= entry.id or shownQuote.planRevision ~= entry.job.planRevision
        or shownQuote.stockpilePriceRevision ~= priceRevision
        or shownQuote.quantity ~= quote.quantity or shownQuote.totalCopper ~= quote.totalCopper then
        return false, FC.L.offerChanged
    end
    return Logistics.BuyAuction(entry, need.toBuy, quote)
end

local function splitGroupedPurchase(shares, quantity, totalCopper, mailbox, pending, source)
    local actions, units, paid = {}, 0, 0
    for _, share in ipairs(shares) do
        local entry, need = share.entry, share.need
        local take = math.min(quantity - units, share.quantity)
        if take <= 0 then break end
        units = units + take
        -- Apportion the one real price across the approved shares. The final
        -- share receives any rounding remainder, so no copper is created or lost.
        local cumulative = units == quantity and totalCopper or math.floor(totalCopper * units / quantity)
        local copper = cumulative - paid
        if not validCount(copper)
            or not need.craftingOrder and (copper > take * need.maxUnitPrice or copper > need.maxTotalPrice)
            or need.stackSize and (take ~= need.stackSize or copper > need.stackMaxTotalPrice) then return end
        paid = cumulative
        actions[#actions + 1] = {entry = entry, action = {kind = "auction", index = entry.id,
            quantity = take, totalCopper = copper, startedAt = readClock(), status = "issued", credited = 0,
            addonVersion = FC.version, clientBuild = FC.state.clientBuild, source = source,
            mailboxBefore = mailbox, ownerPendingBefore = pending, stackIndex = need.stackIndex}}
    end
    if units == quantity and paid == totalCopper then return actions end
end

local function runGroupedAuction(entries, prepareOnly, explicit, shownOffer)
    if Logistics.IsPurchaseBlocked() then return false, FC.L.workflowBusy end
    local auction = _G.FluxAuctionRestock
    local run = auction and (prepareOnly and auction.PrepareLogistics or not prepareOnly and auction.ExecuteLogistics)
    if not run then return false, FC.L.acquireManually end
    local need, request, shares = groupedAuction(entries or {})
    if not need then return false, FC.L.offerChanged end
    if not prepareOnly then
        local revision = need.groupRevision
        creditCarriedRequirements(request.itemID)
        need, request, shares = groupedAuction(entries)
        if not need or need.groupRevision ~= revision then return false, FC.L.offerChanged end
        groupedAuctionState(need, request)
        if not need.ready or not shownOffer or shownOffer.quantity ~= need.quote.quantity
            or shownOffer.totalCopper ~= need.quote.totalCopper then return false, "changed" end
    end
    local status = FC.InventoryAdapter.GetStatus()
    local approved, published
    local function sameReference(other)
        return other and other.jobId == request.jobId and other.id == request.id and other.itemID == request.itemID
            and other.planRevision == request.planRevision
            and (other.groupRevision == nil or other.groupRevision == request.groupRevision)
    end
    local function authorize(other, quantity, totalCopper)
        local currentStatus = FC.InventoryAdapter.GetStatus()
        local surplus = need.allowSurplus and (prepareOnly or need.quote and need.quote.allowSurplus == true
            and need.quote.quantity == quantity)
        if not sameReference(other) or acquiring() or craftBlocksPurchase()
            or not currentStatus.reliable or currentStatus.source ~= status.source
            or currentStatus.sourceGeneration ~= status.sourceGeneration
            or not validCount(quantity) or quantity <= 0 or quantity > need.toBuy and not surplus
            or need.stackSize and quantity ~= need.stackSize then return false end
        local current = groupedAuction(entries)
        if not current or current.groupRevision ~= need.groupRevision then return false end
        if totalCopper == nil then return true end
        local money = GetMoney and GetMoney()
        if not validCount(totalCopper) or totalCopper <= 0 or not validCount(money) or totalCopper > money
            or not need.craftingOrder and (totalCopper > need.maxTotalPrice or totalCopper > quantity * need.maxUnitPrice)
            or shownOffer and (quantity ~= shownOffer.quantity or totalCopper > shownOffer.totalCopper
                or need.craftingOrder and totalCopper ~= shownOffer.totalCopper) then
            return false
        end
        local mailbox, pending, _, usable = auctionMailbox(request.itemID)
        if not usable then return false end
        local _, externalMail, externalPending = matchIncoming(request.itemID, request.actorKey, mailbox, pending)
        local actions = splitGroupedPurchase(shares, math.min(quantity, need.toBuy), totalCopper, externalMail, externalPending, status.source)
        if not actions then return false end
        approved = {quantity = quantity, totalCopper = totalCopper, actions = actions}
        return true
    end
    local function notifyMembers(actions, state, reason)
        for _, member in ipairs(actions) do
            acquisitionUpdate(state, member.entry.job, member.action, member.action.quantity, reason)
        end
    end
    local function uncertain(actions)
        for _, member in ipairs(actions) do
            if member.entry.job.acquisition == member.action then member.action.status = "uncertain" end
        end
        notifyMembers(actions, "uncertain", FC.L.acquisitionUncertain)
    end
    local function observe(event, receipt)
        if not sameReference(receipt) then return end
        if event == "state" then
            FC:Emit("ACQUISITION_CHANGED", "auctionState", need.entry, nil,
                FC.L.auctionFeedback[receipt.reason or receipt.phase], need.groupRevision)
            return
        end
        if event == "submitted" then
            if published or not approved then return end
            published = approved
            local attached = true
            for _, member in ipairs(published.actions) do
                local job = member.entry.job
                if currentEntry(member.entry) and not job.acquisition then
                    job.acquisition = member.action
                    member.action.attemptID = receipt.attemptID
                else
                    attached = false
                end
            end
            if not attached or not validCount(receipt.attemptID) or receipt.attemptID <= 0
                or receipt.quantity ~= published.quantity or receipt.totalCopper ~= published.totalCopper then
                published.invalid = true
                uncertain(published.actions)
            else
                published.attemptID = receipt.attemptID
                notifyMembers(published.actions, "issued", FC.L.acquisitionPending)
            end
            return
        end
        local purchase = published
        if not purchase or purchase.invalid or receipt.attemptID ~= purchase.attemptID then return end
        published = nil
        for _, member in ipairs(purchase.actions) do
            if member.entry.job.acquisition ~= member.action or member.action.status ~= "issued" then
                uncertain(purchase.actions)
                return
            end
        end
        if event == "confirmed" and receipt.quantity == purchase.quantity and receipt.totalCopper == purchase.totalCopper then
            for _, member in ipairs(purchase.actions) do
                local action = member.action
                creditAuctionReceipt(member.entry, action, action.quantity, action.totalCopper)
            end
            for _, member in ipairs(purchase.actions) do FC.Queue.FinishDeferredInvalidation(member.entry.job) end
            FC:Emit("QUEUE_CHANGED")
            notifyMembers(purchase.actions, "auctionPurchased", FC.L.auctionPurchased or FC.L.acquisitionConfirmed)
        elseif event == "failed" then
            for _, member in ipairs(purchase.actions) do
                local job, action = member.entry.job, member.action
                action.status, job.lastAcquisition, job.acquisition = "failed", action, nil
            end
            for _, member in ipairs(purchase.actions) do FC.Queue.FinishDeferredInvalidation(member.entry.job) end
            notifyMembers(purchase.actions, "blocked", receipt.reason or FC.L.offerChanged)
        else
            uncertain(purchase.actions)
        end
    end
    if prepareOnly then return run(request, need.toBuy, authorize, observe, explicit == true) end
    return run(request, need.toBuy, authorize, observe)
end

function Logistics.PrepareGroupedAuction(entries, explicit)
    return runGroupedAuction(entries, true, explicit)
end

function Logistics.BuyGroupedAuction(entries, shownOffer)
    return runGroupedAuction(entries, false, nil, shownOffer)
end

local function coverageWithOwner(demand, ownerQuantity, ownerItemID)
    local rows = FC.Queue.Coverage(demand)
    local observedItem = ownerItemID or demand.itemID
    if not validCount(ownerQuantity) or not validCount(observedItem) or observedItem == 0
        or not eligibleForRestock(demand, observedItem) then return rows end
    local matches, _, _, detached = matchIncoming(observedItem, demand.actorKey or FC.state.characterKey, 0, ownerQuantity)
    local overlaps = {}
    for _, match in ipairs(matches) do
        local entry = match.entry
        local job = entry.job
        if job.goal and job.goal.demandId == demand.id and job.rootItemID == observedItem then
            local rowID = "FluxLogistics/" .. job.id
            overlaps[rowID] = (overlaps[rowID] or 0) + math.min(entry.requirement.goalQuantity or 0, match.observed)
        end
    end
    for _, row in ipairs(rows) do row.quantity = math.max(0, row.quantity - (overlaps[row.id] or 0)) end
    for _, receipt in ipairs(detached) do
        local entry = receipt.entry
        local job = entry.job
        local outstanding = math.max(0, math.min(entry.requirement.goalQuantity or 0, receipt.incoming) - receipt.observed)
        if outstanding > 0 and job.goal and job.goal.demandId == demand.id and job.rootItemID == observedItem then
            rows[#rows + 1] = {id = "FluxLogistics/auction/" .. job.id .. "/" .. entry.id, quantity = outstanding}
        end
    end
    return rows
end

local refreshAuctionRestock, refreshAuctionCraftProgress

local function merchantOpen()
    local inventory = Flux and Flux.Inventory
    if inventory and inventory.IsMerchantOpen then return inventory.IsMerchantOpen() == true end
    return MerchantFrame and MerchantFrame.IsShown and MerchantFrame:IsShown() == true or false
end

local vendorScheduled, merchantVisitOpen, vendorPass, vendorBags
local declinedVendor = {}
local reportedVendor = {}
local scheduleVendor, runVendorPass, startVendorPass, stageVendorEntries
local VENDOR_RETRIES = 20
local VENDOR_FRAME_RETRIES = 3

local function sameVendorInventory(left, right)
    return left and right and left.source == right.source and left.sourceGeneration == right.sourceGeneration
end

local function observeVendorBags()
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable or not validCount(status.bagGeneration) or status.bagGeneration == 0 then return end
    if not sameVendorInventory(vendorBags, status) or status.bagGeneration ~= vendorBags.bagGeneration then
        vendorBags = {source = status.source, sourceGeneration = status.sourceGeneration,
            bagGeneration = status.bagGeneration}
    end
end

local function vendorDeclined(marker)
    return marker == true or marker and (marker == vendorBags or not sameVendorInventory(marker, vendorBags))
end

local function rememberVendorDecline(declines, requirement, retryOnBagChange)
    -- Only a confirmed no-dispatch refusal can become eligible again.
    declines[requirement] = retryOnBagChange and not declines[requirement] and vendorBags or true
end

local function retryVendor(retries, workflowBusy)
    if retries <= 0 then return end
    -- The owner's merchant startup can hold the workflow for a few frames.
    local delay = workflowBusy and retries > VENDOR_RETRIES - VENDOR_FRAME_RETRIES and 0 or 0.15
    scheduleVendor(delay, retries - 1)
end

local function vendorWorkflowBlocked(retries, allowPendingVendor)
    if craftBlocksPurchase() then return true end
    if InCombatLockdown and InCombatLockdown() or GetCursorInfo and GetCursorInfo() then
        retryVendor(retries, false)
        return true
    end
    if Logistics.IsWorkflowBusy(allowPendingVendor) then
        retryVendor(retries, true)
        return true
    end
end

local function hasAutomaticVendorNeed()
    for _, entry in ipairs(FC.Queue.GetRequirements(nil, configuredAutomaticVendor)) do
        if not craftBlocksPurchase(entry.itemID)
            and currentEntry(entry) and canIssueVendor(entry, true) and not vendorDeclined(declinedVendor[entry.requirement])
            and (entry.kind == "vendor" or canUseVendorForAuction(entry))
            and acceptedVendor(entry.job, entry.requirement) then return true end
    end
    return false
end

local function runVendorPurchases(retries)
    if not merchantOpen() or Logistics.GetSettings().autoBuyVendor == false then return end
    Logistics.RefreshVendorStock()
    local blockedItems, blockedDemands = vendorReceiptBlocks()
    if not blockedItems then return end
    local queued, alternatives = {}, {}
    for _, entry in ipairs(FC.Queue.GetRequirements()) do
        local job = entry.job
        local demandID = job.goal and job.goal.demandId
        -- Unresolved receipts can affect other jobs covering the same stock.
        if not job.acquisition and not blockedItems[entry.itemID] and not blockedDemands[demandID]
            and not craftBlocksPurchase(entry.itemID) and currentEntry(entry)
            and acceptedVendor(job, entry.requirement) and not vendorDeclined(declinedVendor[entry.requirement]) then
            if entry.kind == "vendor" then
                queued[#queued + 1] = entry
            elseif canUseVendorForAuction(entry) then
                alternatives[#alternatives + 1] = entry
            end
        end
    end
    for _, entry in ipairs(alternatives) do queued[#queued + 1] = entry end
    if #queued == 0 then return end
    if vendorWorkflowBlocked(retries) then return end
    for _, entry in ipairs(queued) do
        local ok, message, attempted, ownerBusy = Logistics.Acquire(entry, true, queued)
        if ok or entry.job.acquisition then return end
        if attempted then rememberVendorDecline(declinedVendor, entry.requirement, ownerBusy) end
        if (attempted or message == FC.L.offerChanged) and not reportedVendor[entry.requirement] then
            reportedVendor[entry.requirement] = true
            FC:Emit("ACQUISITION_CHANGED", "blocked", entry, 0, message)
        end
    end
end

scheduleVendor = function(delay, retries, prepareIndex)
    if not C_Timer or not C_Timer.After or not (prepareIndex or merchantOpen()) then return end
    delay = delay or 0
    if vendorScheduled and (vendorScheduled.delay == 0 or delay > 0) then
        if prepareIndex then vendorScheduled.prepareIndex = true end
        return
    end
    local scheduled = {delay = delay, prepareIndex = prepareIndex}
    vendorScheduled = scheduled
    C_Timer.After(delay, function()
        if vendorScheduled ~= scheduled then return end
        vendorScheduled = nil
        if not merchantOpen() then return end
        merchantVisitOpen = true
        observeVendorBags()
        local remaining = retries or VENDOR_RETRIES
        local automaticNeed = (scheduled.prepareIndex or not vendorPass) and hasAutomaticVendorNeed()
        if scheduled.prepareIndex and automaticNeed then
            local vendor = _G.FluxVendorAuto
            local ensureIndex = vendor and (vendor.EnsureMerchantIndex or vendor.GetMerchantItemIndex)
            local slots = ensureIndex and GetMerchantNumItems and GetMerchantNumItems()
            -- Leave a merchant whose slots have not loaded to FluxUI's update pipeline.
            if validCount(slots) and slots > 0 then ensureIndex(false) end
        end
        if vendorPass then
            runVendorPass(vendorPass, remaining)
        elseif automaticNeed then
            local owner = policy()
            if owner and owner.BuyVendorRequirements then startVendorPass(true, remaining)
            else runVendorPurchases(remaining) end
        end
    end)
end

local function closeVendorVisit()
    merchantVisitOpen, vendorScheduled, vendorPass = false, nil, nil
    declinedVendor, reportedVendor = {}, {}
    for _, job in ipairs(FC.Queue.GetAcquisitionJobs()) do
        for _, action in ipairs(FC.Queue.Acquisitions(job)) do
            if action.status == "issued" and action.kind == "vendor" then
                inspectAcquisition(job, action)
                markUncertain(job, action)
            end
        end
    end
end

local function merchantChanged()
    if refreshAuctionRestock then refreshAuctionRestock() end
    if merchantOpen() then
        scheduleVendor()
    elseif merchantVisitOpen then
        closeVendorVisit()
    end
end

local function groupBankRequirements(rows)
    local result, groups = {}, {}
    for _, row in ipairs(rows) do
        local offer, entry = row.offer, row.entry
        local groupKey = row.pending and ("pending:" .. row.itemID)
            or offer and not directRestockGoal(entry) and offer.offerId
        local group = groupKey and groups[groupKey]
        if group and not group.jobs[row.job] then
            group.members[#group.members + 1] = row
            group.jobs[row.job] = true
            group.quantity = group.quantity + row.quantity
        elseif not group and groupKey then
            -- Preserve the queue position of the first qualified share.
            group = {kind = "bank", job = row.job, id = row.id, itemID = row.itemID, quantity = row.quantity,
                pending = row.pending, offer = offer, entry = entry, members = {row}, jobs = {[row.job] = true}}
            result[#result + 1], groups[groupKey] = group, group
        else
            result[#result + 1] = row
        end
    end
    for _, row in ipairs(result) do
        if row.members and #row.members > 1 then
            local stamp = {tostring(row.offer and row.offer.offerId), tostring(row.offer and row.offer.revision)}
            for _, member in ipairs(row.members) do
                stamp[#stamp + 1] = ("%d/%d/%q/%d"):format(member.job.id, member.id,
                    tostring(member.job.planRevision), member.quantity)
            end
            row.groupKey, row.groupCount = table.concat(stamp, "|"), #row.members
        else
            row.members = nil
        end
        row.jobs = nil
    end
    return result
end

local function bankRequirements()
    local owner = policy()
    if not owner or not owner.GetAcquisitions then return {} end
    local entries = FC.Queue.GetRequirements()
    local reserved, matching, alternatives, offers, result = {}, {}, {}, {}, {}
    local matched, blocked = {}, {}
    for _, entry in ipairs(entries) do
        local list = entry.kind == "bank" and matching or alternatives
        list[#list + 1] = entry
        local bankReserved = entry.kind == "bank" and restockAllowance(entry, entry.quantity, "bank") or 0
        local action = entry.job.acquisition
        if action and action.index == entry.id and currentEntry(entry) then
            if action.status == "uncertain" then blocked[entry.itemID] = true end
            if action.kind == "bank" then
                local quantity = math.min(entry.quantity, action.quantity - (action.credited or 0))
                if quantity > 0 then
                    local itemID = entry.itemID
                    result[#result + 1] = {kind = "bank", job = entry.job, itemID = itemID, id = entry.id,
                        quantity = quantity, pending = true}
                    matched[itemID] = (matched[itemID] or 0) + quantity
                    bankReserved = math.max(bankReserved, quantity)
                end
            end
        end
        if bankReserved ~= 0 then reserved[entry.itemID] = (reserved[entry.itemID] or 0) + bankReserved end
    end

    local function add(entry, taken)
        if entry.job.status ~= "queued" or not currentEntry(entry) or entry.job.acquisition
            or blocked[entry.itemID] then return end
        local itemID, job, requirement = entry.itemID, entry.job, entry.requirement
        local needed = FC.Queue.AcquisitionRemaining(job, requirement)
        needed = restockAllowance(entry, needed, "bank")
        if needed <= 0 or offers[itemID] == false then return end
        if entry.kind ~= "bank" then
            if (requirement.auctionAwaiting or 0) > 0 then return end
            if job.rootItemID == itemID and job.goal and job.goal.demandId then
                local demand = Logistics.GetDemand(job.goal.demandId)
                if not demand or demand.countBank or not demand.bankRestock then return end
            end
            if Logistics.IsAuctionShoppingEntry(entry) then
                local quote = Logistics.GetAuctionNeed(entry)
                if quote and quote.mailKnown then needed = math.min(needed, quote.toBuy) end
            end
        end
        if offers[itemID] == nil then
            offers[itemID] = false
            for _, offer in ipairs(owner.GetAcquisitions(itemID, job.characterKey) or {}) do
                if offer.kind == "bank" and offer.qualified == true and offer.offerId
                    and offer.actorKey == job.characterKey and offer.itemID == itemID and offer.unit == "item"
                    and offer.bundlePrice == 0 and offer.bundleSize == 1 and validCount(offer.availableUnits) then
                    offers[itemID] = offer
                    break
                end
            end
        end
        local offer = offers[itemID]
        if not offer or entry.kind == "bank" and entry.offerId ~= offer.offerId then return end
        local available = offer.availableUnits - (taken[itemID] or 0)
        local quantity = math.min(needed, available)
        if quantity <= 0 then return end
        result[#result + 1] = {kind = "bank", job = job, itemID = itemID, id = entry.id,
            quantity = quantity, offer = offer, entry = entry}
        taken[itemID] = (taken[itemID] or 0) + quantity
    end
    for _, entry in ipairs(matching) do add(entry, matched) end
    for _, entry in ipairs(alternatives) do add(entry, reserved) end
    return groupBankRequirements(result)
end

local function moveBankGroup(row)
    local owner = policy()
    if not owner or not owner.ExecuteAcquisition or Logistics.IsWorkflowBusy()
        or FC.Execution.IsBusy and FC.Execution.IsBusy() then return false, FC.L.workflowBusy end
    local offer, quantity = row.offer, row.quantity
    local observation = FC.InventoryAdapter.GetStatus()
    local before = FC.InventoryAdapter.Count(row.itemID)
    if not observation.reliable or observation.source == "none" or not validCount(before) then
        return false, observation.reason or FC.L.loading
    end
    for _, member in ipairs(row.members) do
        if not currentEntry(member.entry) or member.job.acquisition then
            return false, FC.L.offerChanged
        end
    end
    local offset = 0
    for _, member in ipairs(row.members) do
        local action = {kind = "bank", index = member.id, quantity = member.quantity,
            before = before + offset, credited = 0, startedAt = readClock(), status = "issued",
            dispatching = true, addonVersion = FC.version, clientBuild = FC.state.clientBuild,
            source = observation.source}
        member.action, member.revision, member.job.acquisition = action, member.job.planRevision, action
        offset = offset + member.quantity
    end
    local function validate(live, units, copper)
        local inventory = FC.InventoryAdapter.GetStatus()
        if not live or not validAcquisitionOffer(live, row.entry, "bank") or live.offerId ~= offer.offerId
            or live.marketContext ~= offer.marketContext or live.locationKey ~= offer.locationKey
            or live.bundleSize ~= 1 or live.bundlePrice ~= 0 or copper ~= nil and copper ~= 0
            or not validCount(units) or units < 1 or not inventory.reliable
            or inventory.source ~= observation.source or inventory.sourceGeneration ~= observation.sourceGeneration then
            return false
        end
        local available = 0
        for _, member in ipairs(row.members) do
            local job, action = member.job, member.action
            if action.status ~= "confirmed" then
                local requirement = member.entry.requirement
                if job.acquisition ~= action or action.status ~= "issued" or not currentEntry(member.entry)
                    or not bankStockpilePermits(member.entry) or job.planRevision ~= member.revision
                    or (requirement.auctionAwaiting or 0) > 0 then return false end
                local needed = FC.Queue.AcquisitionRemaining(job, requirement)
                available = available + math.min(needed, action.quantity - action.credited)
            end
        end
        return units <= available
    end
    local function onDeclined(reason)
        local protected = reason == "stockpile_supply_changed"
        local cleared
        for _, member in ipairs(row.members) do
            if not bankStockpilePermits(member.entry) then protected = true end
            if clearUnsentBankAcquisition(member.job, member.action) then cleared = cleared or member end
        end
        if cleared then
            acquisitionUpdate("blocked", cleared.job, cleared.action, 0,
                protected and FC.L.bankStockpileProtected or FC.L.offerChanged)
        end
    end
    local called, ok, reason, issued = pcall(owner.ExecuteAcquisition, offer, quantity, validate, onDeclined)
    local uncertain = not called or ok and issued ~= nil and (not validCount(issued) or issued < 1 or issued > quantity)
    local remaining = uncertain and quantity or ok and (issued or quantity) or 0
    for _, member in ipairs(row.members) do
        local job, action = member.job, member.action
        action.dispatching = nil
        local units = math.min(remaining, member.quantity)
        remaining = remaining - units
        if units > 0 then
            action.quantity = units
            if uncertain then markUncertain(job, action)
            else inspectAcquisition(job) end
        elseif job.acquisition == action then
            job.acquisition = nil
            FC.Queue.FinishDeferredInvalidation(job)
        end
    end
    if uncertain then return false, FC.L.acquisitionUncertain end
    if not ok then return false, reason end
    if C_Timer and C_Timer.After then
        C_Timer.After(16, function()
            for _, member in ipairs(row.members) do
                if member.job.acquisition == member.action then inspectAcquisition(member.job) end
            end
        end)
    end
    return true, FC.L.acquisitionPending
end

local function vendorAlternativeRow(entry, owner, blockedItems, blockedDemands, allowPendingVendor, staged, offerCache)
    local job, requirement = entry.job, entry.requirement
    local action = FC.Queue.GetAcquisition(job, entry.id)
    if action and action.kind == "vendor" and action.substitutedAuction then
        local quantity = math.min(entry.quantity, action.quantity - (action.credited or 0))
        if quantity > 0 then
            return {kind = "vendor", job = job, itemID = entry.itemID, id = entry.id, quantity = quantity, pending = true}
        end
    end
    if action or not canIssueVendor(entry, allowPendingVendor) or not blockedItems or blockedItems[entry.itemID]
        or blockedDemands[job.goal and job.goal.demandId] or not canUseVendorForAuction(entry) then return end
    local need = vendorAlternative(entry)
    if not need then return end
    local itemID = entry.itemID
    local offers = offerCache[itemID]
    if not offers then
        offers = owner.GetAcquisitions(itemID, job.characterKey) or {}
        offerCache[itemID] = offers
    end
    for _, offer in ipairs(offers) do
        if matchesVendorAlternative(offer, entry, need) and not Logistics.IsAuctionCheaperForVendor(offer, need.toBuy) then
            -- Stage the accepted offers together. Quoting each alternative
            -- separately would simulate the same bag inventory again.
            local quantity = vendorOrderQuantity(offer, substitutedVendorQuantity(requirement, offer, need),
                need.maxTotalPrice, staged and stagedVendorRoot(job) ~= nil)
            if quantity and quantity > 0 then
                return {kind = "vendor", job = job, itemID = entry.itemID, id = entry.id,
                    quantity = quantity, entry = entry, offer = offer}
            end
        end
    end
end

local function vendorRequirements(allowPendingVendor, staged)
    local rows, offerCache = {}, {}
    local owner = merchantOpen() and policy()
    if owner then Logistics.RefreshVendorStock() end
    local blockedItems, blockedDemands
    if owner and owner.GetAcquisitions and owner.ExecuteAcquisition then
        blockedItems, blockedDemands = vendorReceiptBlocks(allowPendingVendor)
    else
        owner = nil
    end
    local alternatives = {}
    for _, entry in ipairs(FC.Queue.GetRequirements()) do
        if entry.kind == "vendor" then
            local job, requirement = entry.job, entry.requirement
            local action = FC.Queue.GetAcquisition(job, entry.id)
            entry.pending = action and action.kind == "vendor" or nil
            if entry.pending and validCount(action.quantity) then
                entry.quantity = math.min(entry.quantity, action.quantity - (action.credited or 0))
            end
            local need = not action and Logistics.GetAuctionNeed(entry, nil, {})
            if not action and ((requirement.auctionAwaiting or 0) > 0
                or need and ((need.pendingIncoming or 0) > 0 or need.auctionCheaper and not owner)) then
                entry.quantity = 0
            end
            if not job.acquisition and directRestockGoal(entry) then
                local quoted = requirement.offer or requirement.quote or requirement
                local bundle = FC.Queue.VendorIncrement(job, quoted)
                local needed = FC.Queue.AcquisitionRemaining(job, requirement)
                entry.quantity = math.min(entry.quantity,
                    restockOrderSize(entry, needed, "vendor", bundle))
            end
            if entry.quantity > 0 then rows[#rows + 1] = entry end
        elseif entry.kind == "auction" and owner and currentEntry(entry) then
            local alternative = vendorAlternativeRow(entry, owner, blockedItems, blockedDemands, allowPendingVendor,
                staged, offerCache)
            if alternative then alternatives[#alternatives + 1] = alternative end
        end
    end
    for _, row in ipairs(alternatives) do rows[#rows + 1] = row end
    return rows
end

local function vendorPassEntries(pass)
    local rows = {}
    for _, row in ipairs(vendorRequirements(true, true)) do
        local entry = row.entry or row
        local permission = pass.requirements and pass.requirements[entry.requirement]
        if currentEntry(entry) and not entry.requirement.autoBuyBlocked
            and (not pass.requirements or permission and permission.job == entry.job
                and permission.revision == entry.job.planRevision)
            and not vendorDeclined(pass.declined[entry.requirement])
            and (not pass.automatic or acceptedVendor(entry.job, entry.requirement)) then
            rows[#rows + 1] = row
        end
    end
    return rows
end

function runVendorPass(pass, retries)
    if vendorPass ~= pass or not merchantOpen() then return false, FC.L.offerUnavailable end
    if pass.running then return true, FC.L.acquisitionPending end
    local owner = policy()
    if pass.automatic and (Logistics.GetSettings().autoBuyVendor == false
        or owner.AllowsAutomaticVendorPurchase and not owner.AllowsAutomaticVendorPurchase()) then
        vendorPass = nil
        return false, FC.L.offerUnavailable
    end
    if vendorWorkflowBlocked(retries, true) then return true, FC.L.workflowBusy end
    pass.running = true
    local rows = vendorPassEntries(pass)
    if not pass.phaseChecked then
        local planned, evaluated = stageVendorEntries(rows, owner, pass.automatic, true)
        if evaluated then pass.stage = planned end
        pass.phaseChecked = true
    end
    local started, reason, deferredByCraft
    for _, row in ipairs(rows) do
        local entry = row.entry or row
        local items, demands = vendorReceiptBlocks(true)
        if not items or vendorPass ~= pass then break end
        local staged = vendorStageForJob(pass.stage, entry.job)
        local approved = not pass.stage or staged and (staged.remaining[entry.itemID] or 0) > 0
        if approved and canIssueVendor(entry, true) and not row.pending and not items[entry.itemID]
            and not demands[entry.job.goal and entry.job.goal.demandId] then
            if craftBlocksPurchase(entry.itemID) then
                deferredByCraft = true
            else
                local ok, feedback, attempted, ownerBusy = Logistics.Acquire(entry, pass.automatic, rows, pass, row.entry and row)
                if ok then started = true
                elseif feedback then reason = feedback end
                if attempted and not ok then
                    rememberVendorDecline(pass.declined, entry.requirement, pass.automatic and ownerBusy)
                end
                if pass.automatic and not ok and (attempted or feedback == FC.L.offerChanged)
                    and not reportedVendor[entry.requirement] then
                    reportedVendor[entry.requirement] = true
                    FC:Emit("ACQUISITION_CHANGED", "blocked", entry, 0, feedback)
                end
            end
        end
    end
    pass.running = nil
    local _, _, waiting = vendorReceiptBlocks(true)
    if started or waiting then
        if not waiting then scheduleVendor() end
        return true, waiting and FC.L.acquisitionPending or FC.L.acquisitionConfirmed
    end
    if deferredByCraft then return true, FC.L.workflowBusy end
    if vendorPass == pass then
        vendorPass = nil
        -- A settled wave may have used its last authorized purchase before
        -- the craft opened more room. Quote once from the newer bag snapshot.
        if pass.automatic and pass.bags ~= vendorBags and sameVendorInventory(pass.bags, vendorBags) then
            scheduleVendor()
        end
    end
    return false, reason or FC.L.offerUnavailable
end

startVendorPass = function(automatic, retries, intent)
    if not merchantOpen() then return false, FC.L.offerUnavailable end
    local owner = policy()
    if not owner or not owner.ExecuteAcquisition or not owner.GetAcquisitions then return false, FC.L.ownerUnavailable end
    if vendorPass and (automatic == true or not vendorPass.automatic) then
        local activeStage = vendorPass.stage
        if intent and (not activeStage or intent.job ~= activeStage.job or intent.task ~= activeStage.task
            or intent.revision ~= activeStage.revision or intent.key ~= activeStage.key) then return false, FC.L.offerChanged end
        return runVendorPass(vendorPass, retries)
    end
    if automatic then
        if Logistics.GetSettings().autoBuyVendor == false
            or owner.AllowsAutomaticVendorPurchase and not owner.AllowsAutomaticVendorPurchase() then
            return false, FC.L.offerUnavailable
        end
        if vendorWorkflowBlocked(retries, true) then return true, FC.L.workflowBusy end
    end
    local money = GetMoney and GetMoney()
    if not validCount(money) then return false, FC.L.loading end
    -- The wallet can still show its previous value while merchant receipts land.
    for _, job in ipairs(FC.Queue.GetAcquisitionJobs()) do
        for _, action in ipairs(FC.Queue.Acquisitions(job)) do
            if action.kind == "vendor" and action.status == "issued" then
                if not validCount(action.totalCopper) then return false, FC.L.acquisitionPending end
                money = math.max(0, money - action.totalCopper)
            end
        end
    end
    if vendorPass then money = math.min(money, vendorPass.funds) end
    observeVendorBags()
    local pass = {automatic = automatic == true, funds = money, bags = vendorBags,
        declined = automatic == true and declinedVendor or {}, stage = intent, phaseChecked = intent ~= nil}
    if not pass.automatic then
        pass.requirements = {}
        for _, row in ipairs(vendorRequirements(true, true)) do
            local entry = row.entry or row
            if currentEntry(entry) then
                pass.requirements[entry.requirement] = {job = entry.job, revision = entry.job.planRevision}
            end
        end
        if not next(pass.requirements) then return false, FC.L.offerUnavailable end
    end
    merchantVisitOpen, vendorPass = true, pass
    return runVendorPass(pass, retries)
end

function Logistics.BuyVendorRequirements(automatic)
    local started, reason = startVendorPass(automatic, VENDOR_RETRIES)
    local remote = FC.ProcurementVendor
    if not automatic and remote and remote.BuyRequirements then
        local buying, message = remote.BuyRequirements()
        if buying then return buying, message end
    end
    return started, reason
end

local vendorPhaseCache, vendorPoolProof = setmetatable({}, {__mode = "k"}), {}

function Logistics.GetPlannedVendorMaterial(job)
    local cached = vendorPhaseCache[job]
    if not cached or not cached.plan or cached.revision ~= mailPlanRevision() then return end
    local amounts = cached.plan.quantities
    if not next(amounts) then return end
    for _, entry in ipairs(FC.Queue.GetRequirements(job)) do
        if amounts[entry.itemID] then return entry.itemID, amounts[entry.itemID] end
    end
end

local function vendorStageKey(group, reserve, finalReserve, observed, revision)
    if not revision then return end
    local key = {tostring(group.job.id), tostring(group.job.planRevision), revision,
        tostring(reserve), tostring(finalReserve)}
    local itemIDs = {}
    for itemID in pairs(group.vendors) do itemIDs[#itemIDs + 1] = itemID end
    for itemID in pairs(observed) do
        if not group.vendors[itemID] then itemIDs[#itemIDs + 1] = itemID end
    end
    table.sort(itemIDs)
    for _, itemID in ipairs(itemIDs) do
        local stage = group.vendors[itemID]
        local live = stage and stage.live or {}
        key[#key + 1] = ("%d/%s/%s/%q/%q/%q/%s/%s/%s"):format(itemID, tostring(stage and stage.demand),
            tostring(stage and stage.increment), tostring(live.offerId), tostring(live.revision),
            tostring(live.marketContext), tostring(live.bundlePrice), tostring(live.availableUnits), tostring(observed[itemID]))
    end
    return table.concat(key, "|")
end

stageVendorEntries = function(rows, owner, automatic, fresh)
    local groups, sequence = {}, {}
    for _, row in ipairs(rows) do
        local entry = row.entry or row
        local job = entry.job
        local quoted = row.offer or entry.requirement.offer or entry.requirement.quote or entry.requirement
        local offer, amount
        if owner then
            local offers = row.offer and {row.offer} or owner.GetAcquisitions(entry.itemID, job.characterKey) or {}
            local share = vendorShare(entry, offers, automatic, nil, row.entry ~= nil, true, true)
            if share then offer, amount = share.offer, share.quantity end
        else
            amount = row.quantity
        end
        if amount and amount > 0 or stagedVendorRoot(job) then
            local group = groups[job]
            if not group then
                group = {job = job, entries = {}, vendors = {}, offers = {}, count = 0}
                sequence[#sequence + 1], groups[job] = group, group
            end
            if amount and amount > 0 then
                local stage = group.vendors[entry.itemID]
                if not stage then
                    local increment = offer and FC.Pricing.VendorIncrement(offer) or FC.Queue.VendorIncrement(job, quoted)
                    stage = {demand = 0, increment = increment, live = offer}
                    group.vendors[entry.itemID], group.count = stage, group.count + 1
                end
                stage.demand = stage.demand + amount
                group.entries[#group.entries + 1] = entry
                group.offers[entry.requirement] = offer
            end
        end
    end

    local previousCache, previousProof = vendorPhaseCache, vendorPoolProof
    vendorPhaseCache, vendorPoolProof = {}, {}
    local order, plans, keys = {}, {}, {}
    local reserveForPool, reused = 0, not fresh
    local passive
    local bagReserve, mailReserve = Logistics.GetCraftRestockBagReserve()
    local finalReserve = math.max(1, mailReserve or 0)
    local revision = mailPlanRevision()
    for _, group in ipairs(sequence) do
        local reserve = math.max(math.min(2, group.count), bagReserve)
        local observed = Logistics.GetObservedCraftMail and Logistics.GetObservedCraftMail(group.job) or {}
        if type(observed) ~= "table" then observed = {} end
        local key = vendorStageKey(group, reserve, finalReserve, observed, revision)
        local plan, evaluated
        local cached = previousCache[group.job]
        if not fresh and key and cached and key == cached.key then
            plan, evaluated = cached.plan, cached.evaluated
        else
            plan, evaluated = Logistics.PlanCraftAcquisition(group.entries, nil, {
                surface = "vendor", vendorByItem = group.vendors, reserveSlots = reserve,
                finalVendorReserve = finalReserve, job = group.job, observedByItem = observed,
            })
            reused = false
        end
        if key and evaluated then
            vendorPhaseCache[group.job] = {key = key, plan = plan, evaluated = evaluated, revision = revision}
        end
        if evaluated or stagedVendorRoot(group.job) then
            reserve = plan and plan.reserveSlots or reserve
            local remaining = {}
            for itemID, quantity in pairs(plan and plan.quantities or {}) do remaining[itemID] = quantity end
            local stage = {job = group.job, task = plan and plan.task, revision = group.job.planRevision,
                reserve = reserve, remaining = remaining, offers = group.offers, plan = plan, key = key}
            if not next(remaining) then
                passive = passive or stage
            else
                local trialReserve = math.max(reserveForPool, reserve)
                if #order > 0 and not (plan and plan.fullIntake) then break end
                keys[#keys + 1] = ("%q"):format(key or (tostring(group.job.id) .. "/" .. tostring(group.job.planRevision)))
                if #order > 0 then
                    plans[#plans + 1] = plan
                    local proofKey = table.concat(keys, "|")
                    local fits
                    if reused then fits = previousProof[proofKey] end
                    if fits == nil then fits = Logistics.CanFitQueuedCraftIntake(plans, trialReserve) end
                    vendorPoolProof[proofKey] = fits
                    if not fits then
                        keys[#keys] = nil
                        break
                    end
                elseif plan then
                    plans[1] = plan
                end
                reserveForPool = trialReserve
                order[#order + 1] = stage
                if not plan or not plan.fullIntake then break end
            end
        end
    end
    local first = order[1] or passive
    if not first then return end
    if #order < 2 then return first, true end

    local pooled = {job = first.job, task = first.task, revision = first.revision, plan = first.plan,
        reserve = reserveForPool, key = table.concat(keys, "|"), byJob = {}, remaining = {}}
    for _, stage in ipairs(order) do
        stage.reserve = reserveForPool
        pooled.byJob[stage.job] = stage
        for itemID, quantity in pairs(stage.remaining) do
            pooled.remaining[itemID] = (pooled.remaining[itemID] or 0) + quantity
        end
    end
    return pooled, true
end

local function vendorStage(fresh)
    local items, revisions, candidates = {}, {}, {}
    local blockedItems, blockedDemands = vendorReceiptBlocks()
    local owner = merchantOpen() and policy()
    local reliable = FC.InventoryAdapter.GetStatus().reliable
    local craftBusy = craftBlocksPurchase()
    local canQuote = reliable and blockedItems and owner and owner.GetAcquisitions and owner.ExecuteAcquisition
    local canBuy = canQuote and not craftBusy and not Logistics.IsWorkflowBusy()
        and not (InCombatLockdown and InCombatLockdown()) and not (GetCursorInfo and GetCursorInfo())
    local planWithMerchant = canBuy or canQuote and craftBusy
    for _, row in ipairs(vendorRequirements(nil, true)) do
        local entry = row.entry or row
        local demandID = entry.job.goal and entry.job.goal.demandId
        if not entry.job.acquisition and not row.pending and currentEntry(entry)
            and (not blockedItems or not blockedItems[row.itemID] and not blockedDemands[demandID]) then
            items[row.itemID] = (items[row.itemID] or 0) + row.quantity
            revisions[#revisions + 1] = ("%d/%d/%q/%d"):format(entry.job.id, entry.id, tostring(entry.job.planRevision), row.quantity)
            candidates[#candidates + 1] = row
        end
    end
    if not next(items) then return end

    local stage, evaluated = stageVendorEntries(candidates, planWithMerchant and owner, false, fresh)
    local selected, selectedOffer, ordered
    local waiting = {}
    if stage then
        items = stage.remaining
        local identifiers = {}
        for itemID in pairs(items) do identifiers[#identifiers + 1] = itemID end
        table.sort(identifiers)
        for _, itemID in ipairs(identifiers) do
            revisions[#revisions + 1] = ("%d=%d"):format(itemID, items[itemID])
        end
        if stage.key then revisions[#revisions + 1] = stage.key end
        if planWithMerchant then
            for _, row in ipairs(candidates) do
                local entry = row.entry or row
                local component = vendorStageForJob(stage, entry.job)
                local offer = component and component.offers[entry.requirement]
                local quantity = component and component.remaining[row.itemID]
                if offer then
                    if craftBusy or craftBlocksPurchase(row.itemID) then
                        -- The planner admits a new craft wave only after this job settles.
                        if quantity then
                            waiting[row.itemID] = items[row.itemID]
                        elseif entry.job.status == "running" then
                            waiting[row.itemID] = (waiting[row.itemID] or 0) + row.quantity
                        end
                    elseif quantity and quantity > 0 then
                        selected, selectedOffer, ordered = row, offer, quantity
                        break
                    end
                end
            end
        end
    elseif planWithMerchant and not evaluated then
        for _, row in ipairs(candidates) do
            local entry = row.entry or row
            local share = vendorShare(entry, owner.GetAcquisitions(row.itemID, row.job.characterKey) or {},
                false, nil, row.entry ~= nil)
            local offer = share and share.offer or row.entry and row.offer
            if offer then
                if craftBusy or craftBlocksPurchase(row.itemID) then
                    waiting[row.itemID] = (waiting[row.itemID] or 0) + (share and share.quantity or row.quantity)
                else
                    selected, selectedOffer, ordered = row, offer, share and share.quantity or row.quantity
                    break
                end
            end
        end
        if selected then
            local shares, quantity = quoteVendorGroup(selected.entry or selected, candidates, owner, nil, nil, selected.entry ~= nil)
            if shares then
                ordered = quantity
                for _, share in ipairs(shares) do
                    revisions[#revisions + 1] = ("%d/%d/%d/%q"):format(share.entry.job.id, share.entry.id, share.quantity, tostring(share.budget))
                end
            end
        end
    end
    local waitingForCraft = not selected and next(waiting) ~= nil
    if selected then
        revisions[#revisions + 1] = ("%d/%q/%q/%d/%d"):format(selected.itemID, tostring(selectedOffer.offerId),
            tostring(selectedOffer.revision), selectedOffer.bundlePrice, ordered)
    elseif waitingForCraft then
        items = waiting
    end
    local beforeMail = stage ~= nil and next(items) ~= nil
    if beforeMail and not selected then
        local modern, legacy = _G.AuctionHouseFrame, _G.AuctionFrame
        if modern and modern.IsShown and modern:IsShown() or legacy and legacy.IsShown and legacy:IsShown() then
            beforeMail = false
        end
    end
    return {items = items, key = table.concat(revisions, "|"), canBuy = selected ~= nil,
        waitingForCraft = waitingForCraft,
        beforeMail = beforeMail, pendingQuantities = stage and stage.plan and stage.plan.pendingQuantities,
        futureQuantities = stage and stage.plan and stage.plan.futureQuantities}, selected, candidates, stage
end

function Logistics.GetVendorStage()
    local stage = vendorStage()
    local procurementVendor = FC.ProcurementVendor
    if stage and (stage.canBuy or stage.waitingForCraft) then return stage end
    local remote = procurementVendor and procurementVendor.GetStage and procurementVendor.GetStage()
    if not stage or remote and (remote.canBuy or remote.beforeNetworkMail) then return remote end
    if remote then
        for itemID, quantity in pairs(remote.items) do
            stage.items[itemID] = (stage.items[itemID] or 0) + quantity
        end
        stage.key = stage.key .. "|" .. remote.key
    end
    return stage
end

function Logistics.BuyVendorStage(key)
    local stage, row, candidates, intent = vendorStage(true)
    if not stage or not stage.canBuy or stage.key ~= key then
        local procurementVendor = FC.ProcurementVendor
        if procurementVendor and procurementVendor.BuyStage then return procurementVendor.BuyStage(key) end
        return false, FC.L.offerChanged
    end
    if intent then return startVendorPass(false, VENDOR_RETRIES, intent) end
    local owner, vendor = policy(), _G.FluxVendorAuto
    if FC.Execution.IsBusy and FC.Execution.IsBusy() then return Logistics.BuyVendorRequirements(false) end
    if owner and type(owner.BuyVendorRequirements) == "function"
        and vendor and type(vendor.DoRestockManual) == "function" then
        return vendor.DoRestockManual()
    end
    return Logistics.Acquire(row.entry or row, false, candidates, nil, row.entry and row)
end

local function acquireRequirement(surface, selection)
    if surface == "bank" then creditCarriedRequirements(selection.itemID) end
    local rows = surface == "bank" and bankRequirements() or vendorRequirements()
    for _, row in ipairs(rows) do
        if not row.pending and row.kind == surface and row.job.id == selection.jobId and row.id == selection.id
            and row.itemID == selection.itemID and row.quantity == selection.quantity
            and row.job.planRevision == selection.planRevision and row.groupKey == selection.groupKey then
            if surface == "bank" and row.members then return moveBankGroup(row) end
            if surface == "vendor" then
                return Logistics.Acquire(row.entry or row, false, rows, nil, row.entry and row)
            end
            if row.entry then return acquire(row.entry, false, row) end
        end
    end
    return false, FC.L.offerChanged
end

local function matchingDemand(demand, context, refresh)
    local owner = policy()
    local manual = not context or context.manual ~= false
    for _, row in ipairs(owner and owner.GetDemands({manual = manual, context = context}) or {}) do
        if row.id == demand.id and row.itemID == demand.itemID and row.uncovered == demand.uncovered then
            if row.revision == demand.revision then return row end
            if not refresh then return end
            -- The owner publishes a coverage revision when the scan starts.
            -- Reuse the demand only if its actual purchasing policy stayed the same.
            for _, key in ipairs({"actorKey", "destination", "target", "trigger", "mode", "units", "maxPrice",
                "countBank", "bankRestock", "bankStash", "tierKind", "owner"}) do
                if row[key] ~= demand[key] then return end
            end
            return row
        end
    end
end

local function acceptRestockPlan(args, demand, context)
    local plan, details = Logistics.Preview(args)
    if not plan then return false, details end
    if plan.status ~= "ready" and plan.status ~= "sourcing" then
        return false, plan.blocker or FC.L.noKnownCraft
    end
    local job, why = FC.Queue.Accept(plan, function()
        local current = matchingDemand(demand, context)
        if current then
            args.demand = current
            return Logistics.Preview(args)
        end
    end)
    if not job then return false, why end
    job.projection = details.projection
    if not context or context.manual ~= false then FC:Emit("RESTOCK_VIEW", demand, job) end
    return true, FC.L.queueAccepted:format(job.id), job
end

local function restockJob(demand)
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if job.goal and job.goal.demandId == demand.id and (not demand.actorKey or job.characterKey == demand.actorKey)
            and FC.Queue.OutstandingOutput(job) > 0 then return job end
    end
end

local function request(demand, action, context)
    local existing = restockJob(demand)
    if action == "view" then
        FC:Emit("RESTOCK_VIEW", demand, existing)
        return true, FC.L.openProfession
    end
    if demand.units and demand.units ~= "item" and demand.units ~= "items" then
        return false, FC.L.unsupportedRestockUnits
    end
    if (tonumber(demand.uncovered) or 0) <= 0 then return false, FC.L.alreadyCovered end
    if not demand.itemID then return false, FC.L.noKnownCraft end
    if action ~= "craft" and action ~= "restock" then return false, FC.L.noKnownCraft end
    local args = {quantity = demand.uncovered, itemID = demand.itemID, intent = "supply", demand = demand}
    if action == "craft" then
        args.choices = {[demand.itemID] = {source = "Make"}}
        args.deferRecipeRequirements = not context or context.manual ~= false
    end
    if context and context.manual == false then
        args.limits, args.autoBuyVendor = {states = 600}, false
    end
    if context and context.manual ~= false and context.source == "auction" and Logistics.HasAuctionPriceScan() then
        args.auctionRestock = true
        local ok, reason = Logistics.ScanAuctionPrices(args, function(found, _, failure)
            local current = found and matchingDemand(demand, context, true)
            if current then
                args.demand = current
                local accepted, message, job = acceptRestockPlan(args, current, context)
                FC:Emit("RESTOCK_AUCTION_CHECK", accepted, message, job)
            else
                local message = found and FC.L.offerChanged or FC.L.auctionFeedback[failure] or failure
                    or FC.L.auctionFeedback.noOffer
                FC:Emit("RESTOCK_AUCTION_CHECK", false, message)
            end
        end)
        return ok, ok and FC.L.auctionCheckingPrices or FC.L.auctionFeedback[reason] or reason
    end
    return acceptRestockPlan(args, demand, context)
end

local function shoppingAuctionHouse()
    local modern, legacy = _G.AuctionHouseFrame, _G.AuctionFrame
    if modern and modern.IsVisible and modern:IsVisible() then return modern end
    if legacy and legacy.IsVisible and legacy:IsVisible() then return legacy end
end

local auctionWaveCache = setmetatable({}, {__mode = "k"})

local function shoppingRestockAction(fresh)
    local ui = FC.UI
    if not ui or not ui.OpenAuctionShopping then return end
    local house = shoppingAuctionHouse()
    local entries, needs = Logistics.GetAuctionShoppingEntries()
    local groups, sequence = {}, {}
    for _, entry in ipairs(entries) do
        local job, need, itemID = entry.job, needs[entry], entry.itemID
        if not entry.procurementKey and job.rootRecipeId and not job.acquisition and currentEntry(entry)
            and need and need.mailUsable and not need.lotBlocked and (need.toBuy or 0) > 0 then
            local group = groups[job]
            if not group then
                group = {job = job, entries = {}, offered = {}, pending = {}, keys = {},
                    observed = Logistics.GetObservedCraftMail(job, true)}
                groups[job], sequence[#sequence + 1] = group, group
            end
            local pending = math.max(need.pendingIncoming or 0, group.observed[itemID] or 0)
            local shortage = math.min(need.toBuy, math.max(0, need.remaining - pending))
            if shortage > 0 then
                group.entries[#group.entries + 1] = entry
                group.offered[itemID] = (group.offered[itemID] or 0) + shortage
            end
            if pending > 0 then group.pending[itemID] = math.max(group.pending[itemID] or 0, pending) end
            group.keys[#group.keys + 1] = ("%d/%d/%d/%d"):format(entry.id, itemID, shortage, pending)
        end
    end
    local reserve = Logistics.GetCraftRestockBagReserve()
    local mail = Flux and Flux.Mail
    if mail and mail.GetSetting then
        local keepFree = tonumber(mail.GetSetting("OpenAll", "KeepFreeSpace"))
        if validCount(keepFree) then reserve = math.max(reserve, keepFree) end
    end
    local revision = mailPlanRevision()
    for _, group in ipairs(sequence) do
        local job = group.job
        if next(group.offered) then
            local key = revision and table.concat(group.keys, ":") .. "/" .. revision .. "/" .. reserve
            local cached = auctionWaveCache[job]
            local plan, evaluated
            if not fresh and key and cached and cached.key == key then
                plan, evaluated = cached.plan, cached.evaluated
            else
                local vendors = {}
                for _, requirement in ipairs(FC.Queue.GetRequirements(job)) do
                    local itemID = requirement.itemID
                    if requirement.kind == "vendor" and not group.offered[itemID] then
                        local vendor = vendors[itemID] or {demand = 0,
                            increment = FC.Queue.VendorIncrement(job, requirement.requirement.offer
                                or requirement.requirement.quote or requirement.requirement)}
                        vendor.demand = vendor.demand + requirement.quantity
                        vendors[itemID] = vendor
                    end
                end
                plan, evaluated = Logistics.PlanCraftAcquisition(group.entries, group.offered, {
                    surface = "review", job = job, vendorByItem = vendors, pendingByJob = {[job.id] = group.pending},
                    reserveSlots = reserve,
                })
                if key then auctionWaveCache[job] = {key = key, plan = plan, evaluated = evaluated} end
            end
            if plan and (house or not next(plan.pendingQuantities)) or house and not evaluated then
                local fallback, fallbackID
                for _, entry in ipairs(group.entries) do
                    local need, itemID = needs[entry], entry.itemID
                    local quantity = plan and plan.futureQuantities[itemID] or not evaluated and group.offered[itemID]
                    local task = plan and plan.task
                    if not task and not evaluated then
                        for _, candidate in ipairs(job.tasks) do
                            if candidate.status == "pending" then task = candidate; break end
                        end
                    end
                    if task and quantity and quantity > 0 then
                        quantity = math.min(quantity, need.toBuy)
                        if quantity >= (need.stackSize or need.minQuantity or 1) then
                            local action = {jobId = job.id, taskId = task.taskId, planRevision = job.planRevision,
                                itemID = itemID, quantity = quantity, review = "shopping:" .. entry.id,
                                batch = evaluated and true or nil}
                            if entry.kind ~= "vendor" then return action, entry.id end
                            if not fallback then fallback, fallbackID = action, entry.id end
                        end
                    end
                end
                if fallback then return fallback, fallbackID end
            end
        end
    end
end

function Logistics.IsAuctionBatchCurrent(entry, quantity)
    local action, requirementID = shoppingRestockAction(true)
    return action and action.batch and entry.job.id == action.jobId and entry.job.planRevision == action.planRevision
        and entry.itemID == action.itemID and entry.id == requirementID and quantity <= action.quantity
end

local function openShoppingRestock(selection)
    local current, id = shoppingRestockAction(true)
    if not current or not selection then return false end
    for key, value in pairs(current) do
        if key ~= "batch" and selection[key] ~= value then return false end
    end
    local selection = {jobId = current.jobId, id = id, itemID = current.itemID,
        planRevision = current.planRevision, quantity = current.quantity, batch = current.batch}
    local house = shoppingAuctionHouse()
    if house then return FC.UI.OpenAuctionShopping(house, selection) end
    local auction = _G.FluxAuctionRestock
    if auction and auction.PrepareLogisticsSearch then
        local ok, message = auction.PrepareLogisticsSearch(current.itemID)
        if not ok and message then (Flux and Flux.Print or print)(message) end
        return ok, message
    end
    return FC.UI.OpenAuctionShopping(UIParent, selection)
end

local function hasCollectibleCraftMail()
    local mail = Flux and Flux.Mail
    if not (mail and mail.IsRestockContextOpen and mail.IsRestockContextOpen()
        and mail.GetLogisticsRestockStage) then return false end
    local stage = mail.GetLogisticsRestockStage()
    return type(stage) == "table" and next(stage) ~= nil
end

local function readyRestockCraft(makeSpace)
    local execution = FC.Execution
    if not execution or not execution.GetReadyRestockCraft then return end
    if makeSpace and hasCollectibleCraftMail() then return end
    if not makeSpace and shoppingAuctionHouse() and shoppingRestockAction() then return end
    local ui = FC.UI
    local retryNative = execution.HasNativeCraftPending and execution.HasNativeCraftPending()
        and ui and ui.GetPreparedNativeCraft and not ui.GetPreparedNativeCraft()
    local task, batch, job, direct, reprepareNative, freeSlots = execution.GetReadyRestockCraft(nil, retryNative, makeSpace)
    if task then
        if not makeSpace and not reprepareNative and merchantOpen() then
            -- Restock before crafting when the purchase preserves or enlarges this batch.
            local vendor, _, _, stage = vendorStage()
            local component = vendorStageForJob(stage, job)
            local plan = component and component.plan
            if vendor and vendor.canBuy and plan and next(component.remaining) then
                if plan.task == task and plan.stageExecutions >= batch then return end
                if plan.intakeQuantities and not next(plan.pendingQuantities) and not next(plan.futureQuantities) then
                    for _, pending in ipairs(plan.stages) do
                        if pending.task == task and pending.executions > batch then return end
                    end
                end
            end
        end
        local essence = task.kind == "essence-conversion" and FC.Essences.FromOutput(task.outputItemID)
        return {jobId = job.id, planRevision = job.planRevision, taskId = task.taskId,
            itemID = task.outputItemID, quantity = batch, outputQuantity = batch * task.yield,
            prerequisite = execution.IsPrerequisiteCraft and execution.IsPrerequisiteCraft(job, task) or nil,
            essenceAction = essence and essence.action or nil, essenceInputItemID = essence and essence.input or nil,
            essenceInputQuantity = essence and essence.count or nil,
            essenceBlocked = essence and not FC.Essences.CanUse() or nil,
            direct = direct == true or nil, makeSpace = makeSpace and true or nil,
            freeSlots = freeSlots}, job, task, nil, reprepareNative
    end
    if makeSpace then return end
    if not execution.GetCarriedOutputRecovery or not execution.ResumeWithCarriedOutput then return end
    for _, candidate in ipairs(FC.Queue.GetOpenJobs()) do
        if candidate.status == "uncertain" then
            local recovery = execution.GetCarriedOutputRecovery(candidate)
            if recovery then
                job, task = FC.Queue.NextTask(nil, candidate)
                if task and task.status == "uncertain" and recovery.taskId == task.taskId then
                    local remaining = recovery.remainingExecutions * task.yield
                    return {
                        jobId = job.id, planRevision = job.planRevision, taskId = task.taskId, itemID = task.outputItemID,
                        quantity = math.max(1, recovery.remainingExecutions),
                        outputQuantity = remaining > 0 and remaining or recovery.quantity,
                        prerequisite = execution.IsPrerequisiteCraft and execution.IsPrerequisiteCraft(job, task) or nil,
                        resume = tostring(recovery.evidence) .. ":" .. tostring(recovery.outputCount),
                        carriedOutput = recovery.quantity, remainingOutput = remaining,
                    }, job, task, recovery
                end
            end
        end
    end
end

local function processRestockCraft(selection, prepareEssence)
    local current, job, task, recovery, reprepareNative = readyRestockCraft(selection and selection.makeSpace == true)
    if not current or not selection or current.jobId ~= selection.jobId
        or current.planRevision ~= selection.planRevision or current.taskId ~= selection.taskId
        or current.quantity ~= selection.quantity or current.itemID ~= selection.itemID
        or current.outputQuantity ~= selection.outputQuantity or current.resume ~= selection.resume
        or current.carriedOutput ~= selection.carriedOutput or current.remainingOutput ~= selection.remainingOutput
        or current.freeSlots ~= selection.freeSlots or current.makeSpace ~= selection.makeSpace
        or selection.essenceAction and (current.essenceAction ~= selection.essenceAction
            or current.essenceInputItemID ~= selection.essenceInputItemID
            or current.essenceInputQuantity ~= selection.essenceInputQuantity)
        or selection.direct == true and current.direct ~= true then
        return false, FC.L.offerChanged
    end
    if current.essenceBlocked then return false, FC.L.essenceCloseInteraction end
    local execution = FC.Execution
    if prepareEssence then
        local step = current.essenceAction and execution.GetQueuedEssence(job, task, true)
        if step then return execution.PrepareEssenceClick(step) end
        return false, FC.L.offerChanged
    end
    if recovery then
        local ok, message, resumed = execution.ResumeWithCarriedOutput(job, recovery)
        if not ok or current.remainingOutput == 0 then return ok, message, job end
        local nextTask, _, readyJob = execution.GetReadyRestockCraft(job)
        if readyJob ~= job or nextTask ~= (resumed or task) then return true, message, job end
        current.direct = nil
        task = nextTask
    end
    -- Older FluxUI builds advertise the native handoff and omit the direct mode.
    local dispatch = not current.makeSpace and (reprepareNative or current.direct and selection.direct ~= true)
        and execution.ProcessNext or execution.ProcessClick
    local exactBatch = current.direct and selection.direct == true and current.quantity or nil
    local ok, message, acceptedJob, phase = dispatch(job, task, true, current.makeSpace, exactBatch)
    if phase == "native_click" and FC.UI and FC.UI.ShowNativeCraft then
        message = FC.UI.ShowNativeCraft(message, acceptedJob or job) or message
    end
    return ok, message, acceptedJob, phase
end

local function revealNativeCraft(recipeID, batch)
    if FC.UI and FC.UI.RevealNativeCraft then return FC.UI.RevealNativeCraft(recipeID, batch) end
    return false
end

local function getPreparedNativeCraft()
    if FC.UI and FC.UI.GetPreparedNativeCraft then return FC.UI.GetPreparedNativeCraft() end
end

local function getRestockProfession(makeSpace)
    if makeSpace and hasCollectibleCraftMail() then return end
    local selection = FC.Execution.GetRestockProfession(makeSpace)
    local clients = FC.Clients
    if selection and clients and clients.UsesNativeCraftHandoff and clients.UsesNativeCraftHandoff()
        and C_TradeSkillUI and type(C_TradeSkillUI.OpenTradeSkill) == "function" then
        selection.queueSwitch = true
    end
    return selection
end

local function openRestockProfession(selection)
    local process = type(selection) == "table" and selection.processOnOpen
    local ok, message, job, phase, task = FC.Execution.OpenRestockProfession(selection,
        not (issecretvalue and issecretvalue(process)) and process == true)
    if phase == "native_click" and FC.UI and FC.UI.ShowNativeCraft then
        message = FC.UI.ShowNativeCraft(message, job) or message
    end
    return ok, message, job, phase, task
end

local function restockEnchant()
    local ui, mode, execution = FC.UI, FC.Enchanting, FC.Execution
    if not (ui and ui.ProcessEnchantOrder and mode and FC.InventoryAdapter)
        or mode.IsApplying and mode.IsApplying()
        or execution and execution.IsBusy and execution.IsBusy()
        or InCombatLockdown and InCombatLockdown() then return end
    local recipes
    local counts = {}
    local function count(itemID)
        if counts[itemID] == nil then counts[itemID] = FC.InventoryAdapter.Count(itemID) or false end
        return counts[itemID] or nil
    end
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if job.outputKind == "enchant" then
            local task = FC.Queue.GetReadyEnchant(job, count)
            if task then
                recipes = recipes or FC.Catalog.Snapshot().recipesById
                local recipe = recipes[task.recipeId]
                if recipe and recipe.learned and recipe.outputKind == "enchant" then
                    local selection = {jobId = job.id, taskId = task.taskId, planRevision = job.planRevision,
                        recipeId = tostring(recipe.id), recipeName = recipe.name, icon = recipe.icon,
                        quantity = task.remainingExecutions}
                    local target = ui.GetEnchantOrderTarget and ui.GetEnchantOrderTarget(job)
                    if target and mode.MatchesTarget(recipe, target) then
                        selection.targetKey = target.key
                        selection.targetName = mode.TargetLabel(target)
                        selection.targetItemID = target.itemID
                    end
                    return selection, job
                end
            end
        end
    end
end

local function sameRestockSelection(current, selection)
    if not current or type(selection) ~= "table" then return false end
    for key, value in pairs(current) do
        if selection[key] ~= value then return false end
    end
    for key in pairs(selection) do
        if current[key] == nil then return false end
    end
    return true
end

local function processRestockEnchant(selection)
    local exact, job = restockEnchant()
    if not sameRestockSelection(exact, selection) then return false, FC.L.offerChanged end
    return FC.UI.ProcessEnchantOrder(job, exact)
end

local function restockCharacter()
    local ui = FC.NetworkUI
    if ui and ui.GetCharacterAction and ui.OpenCharacterAction then return ui.GetCharacterAction() end
end

local function restockCharacterActions()
    local ui = FC.NetworkUI
    if ui and ui.GetCharacterActions then return ui.GetCharacterActions() end
    local action = restockCharacter()
    return action and {action} or {}
end

local function openRestockCharacter(selection)
    local ui = FC.NetworkUI
    if ui and ui.GetCharacterActions and ui.OpenCharacterAction then
        return ui.OpenCharacterAction(selection)
    end
    if not sameRestockSelection(restockCharacter(), selection) then return false, FC.L.offerChanged end
    return ui.OpenCharacterAction(selection)
end

local function isNativeCraftBusy()
    local clients = FC.Clients
    local execution = clients and clients.UsesNativeCraftHandoff and clients.UsesNativeCraftHandoff() and FC.Execution
    return execution and ((execution.IsBusy and execution.IsBusy())
        or (execution.HasNativeCraftPending and execution.HasNativeCraftPending())) or false
end

if FC.disabled then return end
FC:On("READY", function()
    Logistics.InitializeStockpilePurchaseDelivery()
    Logistics.ScheduleVendorStockRefresh()
    local events = Flux and Flux.Events
    if events and events.Register then
        events.Register("MERCHANT_SHOW", function() scheduleVendor(0, nil, true) end)
        events.Register("MERCHANT_CLOSED", function()
            closeVendorVisit()
            if refreshAuctionRestock then refreshAuctionRestock() end
        end)
    end
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    local execution = FC.Execution
    local activeCraft = execution and execution.GetActiveRestockCraft
    local mail = Flux and Flux.Mail
    if mail and mail.RegisterLogisticsCollector then
        mail.RegisterLogisticsCollector({GetWanted = getWantedCraftMail, GetPlanRevision = mailCollectionRevision,
            PlanMail = planAuctionMail, CanTakeMail = canTakeAuctionMail, BeginMailReceipt = Logistics.BeginExactMailReceipt})
    end
    local registeredCraft = followup and followup.RegisterLogisticsCraft and followup.Refresh
        and followup.RegisterLogisticsCraft({
            GetReady = readyRestockCraft, GetActiveCraft = activeCraft, GetIncoming = restockIncoming,
            GetObservedMail = function() return Logistics.GetObservedCraftMail(nil, true) end,
            GetMailPlanRevision = mailCollectionRevision,
            Process = function(selection) return processRestockCraft(selection) end,
            PrepareEssence = function(selection) return processRestockCraft(selection, true) end,
            GetNetworkIncoming = FC.NetworkFollowup and FC.NetworkFollowup.GetIncoming,
            GetProfession = execution and execution.GetRestockProfession and getRestockProfession,
            OpenProfession = execution and execution.OpenRestockProfession and openRestockProfession,
            GetEnchant = restockEnchant, ProcessEnchant = processRestockEnchant,
            GetCharacter = restockCharacter, OpenCharacter = openRestockCharacter,
            GetCharacterActions = restockCharacterActions,
            RevealNativeCraft = revealNativeCraft, IsNativeCraftBusy = isNativeCraftBusy,
            GetPreparedNativeCraft = getPreparedNativeCraft,
            GetVendorStage = function()
                if not (activeCraft and activeCraft()) then return Logistics.GetVendorStage() end
            end,
            BuyVendorStage = Logistics.BuyVendorStage,
            GetReview = shoppingRestockAction, OpenReview = openShoppingRestock,
        })
    local registeredRows = auction and auction.RegisterLogisticsRows and auction.RefreshLogisticsRows
        and auction.RegisterLogisticsRows({GetRows = restockAuctionRows, Select = function(row)
            if FC.UI and FC.UI.OpenAuctionShopping then return FC.UI.OpenAuctionShopping(nil, row) end
        end})
    if registeredCraft or registeredRows then
        local pending, incomingChanged, progressPending
        local function refresh()
            local refreshIncoming = incomingChanged
            pending, incomingChanged = nil, nil
            if registeredCraft then
                if refreshIncoming and followup.RefreshLogistics then followup.RefreshLogistics()
                else followup.Refresh() end
            end
            if registeredRows then auction.RefreshLogisticsRows() end
        end
        refreshAuctionRestock = function(receiptsChanged)
            if receiptsChanged then incomingChanged = true end
            if pending then return end
            pending = true
            if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
        end
        if registeredCraft then
            function Logistics.MergePendingFollowupRefresh(owner)
                if not pending or owner ~= followup or not followup.IsContextOpen then return false end
                -- Native actions can run during Refresh while one of their panels is open.
                if followup.IsContextOpen("mail") or followup.IsContextOpen("bank") or followup.IsContextOpen("vendor") then
                    return false
                end
                return true
            end
            local function updateProgress()
                progressPending = nil
                if pending then return end
                if followup.RefreshCraftProgress then followup.RefreshCraftProgress()
                else followup.Refresh() end
            end
            refreshAuctionCraftProgress = function()
                if pending or progressPending then return end
                progressPending = true
                if C_Timer and C_Timer.After then C_Timer.After(0, updateProgress) else updateProgress() end
            end
        end
        refreshAuctionRestock(true)
    end
    local owner = policy()
    if owner and owner.RegisterPlanner then
        owner.RegisterPlanner({
            IsAuctionCheaperForVendor = Logistics.IsAuctionCheaperForVendor,
            GetCoverage = coverageWithOwner,
            Request = request,
            GetRequirements = FC.Queue.GetRequirements,
            GetCraftMaterialIDs = FC.Queue.GetCraftMaterialIDs,
            IsStockpileProtected = function(itemID)
                return FC.Stockpile and FC.Stockpile.IsProtected(itemID) or false
            end,
            GetStockpileDisenchantProtection = function(itemID, link)
                local stockpile = FC.Stockpile
                if stockpile and stockpile.GetDisenchantProtection then return stockpile.GetDisenchantProtection(itemID, link) end
            end,
            GetStockpileRestockProtection = function(itemID)
                local stockpile = FC.Stockpile
                if stockpile and stockpile.GetRestockProtection then return stockpile.GetRestockProtection(itemID) end
            end,
            IsStockpileTransferProtected = function(itemID, quantity)
                return FC.Stockpile and FC.Stockpile.IsTransferProtected(itemID, quantity) or false
            end,
            GetStockpileVariantTransferAllowance = function(itemID)
                local stockpile = FC.Stockpile
                if stockpile then return stockpile.GetVariantTransferAllowance(itemID) end
            end,
            GetShoppingRequirements = Logistics.GetAuctionShoppingRequirements,
            GetVendorStage = Logistics.GetVendorStage,
            BuyVendorRequirements = Logistics.BuyVendorRequirements,
            GetAcquisitionRequirements = function(surface)
                if surface == "bank" then return bankRequirements() end
                if surface == "vendor" then return vendorRequirements() end
            end,
            AcquireRequirement = acquireRequirement,
            OpenAuctionShopping = function(parent, entry)
                if FC.UI and FC.UI.OpenAuctionShopping then return FC.UI.OpenAuctionShopping(parent, entry) end
            end,
            GetPlanStatus = function(demand)
                local coverage = FC.Queue.Coverage(demand)
                if coverage[1] then return FC.L.restockProgress:format(demand.covered, demand.uncovered) end
            end,
            IsWorkflowBusy = function()
                return priceScan ~= nil or acquiring() or hasRemoteVendorPurchase()
                    or FC.Execution.IsBusy and FC.Execution.IsBusy()
            end,
        })
        if owner.Subscribe then
            owner.Subscribe("FluxLogistics.Workbench", function(_, reason)
                FC:Emit("RESTOCK_POLICY_CHANGED", reason)
                merchantChanged()
            end)
        end
        local vendor = _G.FluxVendorAuto
        if vendor and vendor.RegisterMerchantIndexListener then
            vendor.RegisterMerchantIndexListener(function()
                -- Run after the owner has queued its native vendor work.
                scheduleVendor()
                if refreshAuctionRestock then refreshAuctionRestock() end
            end)
        end
    end
end)
FC:On("QUEUE_CHANGED", function()
    mailScopeCache, observedCraftMailCache = nil, nil
    local owner = policy()
    if owner and owner.NotifyCoverageChanged then owner.NotifyCoverageChanged() end
    scheduleVendor()
    if refreshAuctionRestock then refreshAuctionRestock(true) end
end)
FC:On("ACQUISITION_CHANGED", function(_, state, entry, quantity, message, groupRevision)
    if entry or groupRevision then
        mailScopeCache, observedCraftMailCache = nil, nil
        if refreshAuctionRestock then refreshAuctionRestock() end
    end
end)
FC:On("PROFESSION_CHANGED", function()
    Logistics.ScheduleVendorStockRefresh()
    if refreshAuctionRestock then refreshAuctionRestock() end
end)
FC:On("CRAFT_REQUIREMENT_CHANGED", function() if refreshAuctionRestock then refreshAuctionRestock() end end)
FC:On("CRAFT_PROGRESS", function() if refreshAuctionCraftProgress then refreshAuctionCraftProgress() end end)
FC:On("EXECUTION_CHANGED", function()
    scheduleVendor()
    if refreshAuctionRestock then refreshAuctionRestock() end
end)
FC:On("NATIVE_CRAFT_PREPARED_CHANGED", function() if refreshAuctionRestock then refreshAuctionRestock() end end)
FC:On("ENCHANT_TARGET_CHANGED", function() if refreshAuctionRestock then refreshAuctionRestock() end end)
FC:On("ENCHANT_ORDER_TARGET_CHANGED", function() if refreshAuctionRestock then refreshAuctionRestock() end end)
FC:On("ENCHANT_APPLICATION_CHANGED", function() if refreshAuctionRestock then refreshAuctionRestock() end end)
FC:On("NETWORK_ORDERS_CHANGED", function()
    mailScopeCache, observedCraftMailCache = nil, nil
    if refreshAuctionRestock then refreshAuctionRestock(true) end
end)
FC:On("PROCUREMENT_CHANGED", function()
    mailScopeCache, observedCraftMailCache = nil, nil
    if refreshAuctionRestock then refreshAuctionRestock(true) end
    FC:Emit("ACQUISITION_CHANGED")
end)
do
    local lastBagSync
    FC:On("INVENTORY_CHANGED", function(_, status, context)
        local regions = context and context.regions
        local bagsChanged, handover = not regions or regions.bags, status and status.handover
        local queue = FC.Queue
        local bagGeneration = status and status.reliable and status.bagGeneration
        local tracked = regions and bagsChanged and not handover and validCount(bagGeneration)
            and bagGeneration > 0 and queue.GetRevision
        local sameBags = tracked and lastBagSync and lastBagSync.generation == bagGeneration
            and lastBagSync.source == status.source and lastBagSync.sourceGeneration == status.sourceGeneration
            and lastBagSync.revision == queue.GetRevision()
        if sameBags and not regions.mail and not regions.bank and not regions.warband and not regions.professions then
            return
        end
        Logistics.ScheduleVendorStockRefresh()
        if regions and regions.mail then
            local owner = policy()
            if owner and owner.NotifyCoverageChanged then owner.NotifyCoverageChanged() end
        end
        if handover or bagsChanged and not sameBags then
            for _, job in ipairs(queue.GetAcquisitionJobs()) do
                if job.acquisition or job.vendorAcquisitions then
                    for _, action in ipairs(queue.Acquisitions(job)) do
                        if action.kind ~= "auction" and (action.status == "issued" or action.status == "uncertain") then
                            if handover then
                                action.baselineInvalid = true
                                markUncertain(job, action)
                            else
                                inspectAcquisition(job, action)
                            end
                        end
                    end
                end
            end
        end
        if bagsChanged and not handover and not sameBags then creditCarriedRequirements() end
        if tracked then
            lastBagSync = {generation = bagGeneration, source = status.source, sourceGeneration = status.sourceGeneration,
                revision = queue.GetRevision()}
        elseif bagsChanged or handover or not (status and status.reliable) then
            lastBagSync = nil
        end
        scheduleVendor()
        local carriedChanged = bagsChanged and not sameBags
        if refreshAuctionRestock and (not regions or carriedChanged or regions.mail or regions.bank or regions.warband) then
            refreshAuctionRestock(not regions or carriedChanged)
        end
    end)
end
