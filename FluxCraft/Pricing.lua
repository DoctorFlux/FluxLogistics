local addonName, FluxCraft = ...
if type(FluxCraft) ~= "table" then
    FluxCraft = _G.FluxCraft or {}
    _G.FluxCraft = FluxCraft
end

local Pricing = {}
FluxCraft.Pricing = Pricing
local standardAuctionMarket = {cutRate = 0.05, depositRefundable = true}

local function validAmount(value)
    return type(value) == "number" and value >= 0 and value < math.huge
end

function Pricing.CanAuctionOutput(itemID, itemLink)
    local network = FluxCraft.Network
    return itemID ~= nil and (not network or not network.CanAuctionItem or network.CanAuctionItem(itemID, itemLink) ~= false)
end

local function canUsePurchaseQuote(quote, itemID)
    return type(quote) == "table" and quote.valid ~= false and not quote.stale and not quote.ageUnknown
        and (quote.estimate == false or validAmount(quote.age))
        and (not quote.itemID or quote.itemID == itemID) and quote.unit == "item" and quote.variantExact ~= false
        and validAmount(quote.unitPrice) and quote.unitPrice > 0
end

function Pricing.CompareCraftPurchase(make, buy, quantity, estimated)
    if not (validAmount(make) and validAmount(buy) and buy > 0 and validAmount(quantity) and quantity > 0) then return end
    return {make = make, buy = buy, quantity = quantity, estimated = estimated == true,
        cheaper = buy < make and "buy" or make < buy and "make" or "equal"}
end

function Pricing.CompareAuctionPurchase(make, itemID, quantity, quotes, depth, incomplete)
    local planner = FluxCraft.Planner
    if incomplete or not (planner and planner.DirectCost and validAmount(quantity) and quantity > 0) then return end
    local key = tostring(itemID)
    local observed = depth and (depth[itemID] or depth[key])
    local quote = quotes and (quotes[itemID] or quotes[key])
    if not observed and not canUsePurchaseQuote(quote, itemID) then return end
    local buy, covered, evidence = planner.DirectCost(quotes, itemID, quantity, depth)
    if not covered or covered < quantity or observed and (not evidence or not evidence.observed or not evidence.complete) then return end
    return Pricing.CompareCraftPurchase(make, buy, quantity, not observed and quote.estimate ~= false)
end

-- Observed shortage or incomplete depth takes precedence over a cached auction price.
function Pricing.PrepareAuctionPurchase(itemID, itemLink, settings, exact)
    if not Pricing.CanAuctionOutput(itemID, itemLink) then return end
    local logistics, planner = FluxCraft.Logistics, FluxCraft.Planner
    local book = logistics and logistics.GetObservedAuctionBook and logistics.GetObservedAuctionBook(itemID)
    if book then
        if not book.complete then return end
        local costAt = planner and planner.PrepareDirectCost({}, itemID, {[itemID] = book})
        if not costAt then return end
        return function(quantity)
            local buy, covered, evidence = costAt(quantity)
            if buy and covered == quantity and evidence.complete then return buy, false, nil, book end
        end
    end
    local fallback
    local checkedMarket
    local function cachedPrice(quantity)
        if not checkedMarket then
            checkedMarket = true
            local market = FluxCraft.MarketAdapter or FluxCraft.AuctionatorAdapter
            local quote = market and market.GetQuote and market.GetQuote(itemID, itemLink,
                settings and settings.provider, settings and settings.allowFallback)
            if canUsePurchaseQuote(quote, itemID) then
                local costAt = planner and planner.PrepareDirectCost and planner.PrepareDirectCost({[itemID] = quote}, itemID)
                fallback = function(units)
                    local buy, covered, evidence
                    if costAt then
                        buy, covered, evidence = costAt(units)
                    else
                        local bundle = validAmount(quote.bundleSize) and quote.bundleSize > 0 and quote.bundleSize or 1
                        covered = math.ceil(units / bundle) * bundle
                        if validAmount(quote.availableUnits) and quote.availableUnits < covered then return end
                        buy = validAmount(quote.bundlePrice) and covered / bundle * quote.bundlePrice
                            or covered * quote.unitPrice
                    end
                    if covered and covered >= units and (not exact or covered == units)
                        and validAmount(buy) and buy > 0 and (not evidence or not evidence.observed or evidence.complete) then
                        return buy, quote.estimate ~= false, quote
                    end
                end
            end
        end
        if fallback then return fallback(quantity) end
    end
    if logistics and not logistics.GetObservedAuctionBook and logistics.GetObservedAuctionPrice then
        return function(quantity)
            local price, observed = logistics.GetObservedAuctionPrice(itemID, quantity)
            if price or observed then
                if price and price.complete == true and validAmount(price.quantity) and price.quantity >= quantity
                    and (not exact or price.quantity == quantity) and validAmount(price.totalCopper)
                    and price.totalCopper > 0 then return price.totalCopper, false end
                return
            end
            return cachedPrice(quantity)
        end
    end
    return cachedPrice
end

function Pricing.GetAuctionPurchaseEstimate(itemID, quantity, itemLink, settings)
    local costAt = Pricing.PrepareAuctionPurchase(itemID, itemLink, settings)
    if costAt then return costAt(quantity) end
end

local function validSaleQuote(quote, itemID)
    if type(quote) ~= "table" or quote.stale or quote.valid == false then return false end
    if quote.itemID and tostring(quote.itemID) ~= tostring(itemID) then return false end
    if quote.unit and quote.unit ~= "item" then return false end
    if quote.itemLink and quote.variantExact == false then return false end
    return validAmount(quote.unitPrice)
end

local function projectProfit(projection, cost)
    if not validAmount(cost) then return end
    local proceeds = projection.estimatedNetSaleProceeds
    projection.estimatedProfit = proceeds - cost
    if cost > 0 then projection.profitOnCostPercent = 100 * projection.estimatedProfit / cost end
    if proceeds > 0 then projection.salesMarginPercent = 100 * projection.estimatedProfit / proceeds end
end

function Pricing.OutputUnitCost(summary)
    local output = summary and summary.output
    if validAmount(output) and output > 0 and summary.valueKnown ~= false and validAmount(summary.fullValue) then
        return summary.fullValue / output
    end
end

local function expectedOutput(summary, profile)
    if type(profile) ~= "table" or profile.bonusKnown ~= true or profile.bonusPossible ~= true
        or profile.skillOutput or profile.bonusUnitsModifiers then return end
    local casts, minimum, chance, bonus = summary.executions, profile.outputMin, profile.chance, profile.extraMin
    if not (validAmount(casts) and casts > 0 and casts % 1 == 0
        and validAmount(minimum) and minimum > 0 and minimum % 1 == 0 and profile.outputMax == minimum
        and summary.output == casts * minimum and validAmount(chance) and chance > 0 and chance <= 1
        and validAmount(bonus) and bonus > 0 and bonus % 1 == 0 and bonus == profile.extraMax
        and (profile.possibleOutputMax == nil or profile.possibleOutputMax == minimum + bonus)) then return end
    return summary.output + casts * chance * bonus
end

function Pricing.ExpectedOutputText(projection, canSell)
    local expected = projection and projection.expected
    if type(expected) ~= "table" or not validAmount(expected.output) then return end
    local L = FluxCraft.L
    local lines = {L.planExpectedOutput:format(expected.output)}
    if validAmount(expected.costPerOutput) then
        lines[#lines + 1] = L.planExpectedCost:format(Pricing.FormatCopper(expected.costPerOutput))
    end
    if canSell ~= false and type(expected.profit) == "number" and validAmount(math.abs(expected.profit)) then
        lines[#lines + 1] = L.planExpectedProfit:format(Pricing.FormatProfit(expected.profit))
    end
    return table.concat(lines, "\n")
end

function Pricing.AcceptedExpectedOutputText(job, canSell, cost, mode)
    local projection = job and job.projection
    local expected = Pricing.ExpectedOutputText(Pricing.ProjectDisplaySale(projection, cost, mode), canSell)
    local label = mode and FluxCraft.L.planExpectedQueuedBasis or FluxCraft.L.planExpectedQueued
    return expected and (label .. "\n" .. expected)
end

local function plannedSaleQuantity(summary)
    local output = summary and summary.output
    local requested = summary and summary.requested or output
    if validAmount(output) and validAmount(requested) then return math.min(output, requested) end
    return 0
end

function Pricing.GetMarketSaleProjection(itemID, itemLink, summary, requireExact)
    local market = FluxCraft.MarketAdapter or FluxCraft.AuctionatorAdapter
    if not (market and market.GetQuote and plannedSaleQuantity(summary) > 0
        and Pricing.CanAuctionOutput(itemID, itemLink)) then return end
    local logistics = FluxCraft.Logistics
    local settings = logistics and logistics.GetSettings and logistics.GetSettings() or {}
    local identity = requireExact and {itemLink = itemLink, requireExact = true} or itemLink
    local quote = market.GetQuote(itemID, identity, settings.provider, settings.allowFallback)
    if validSaleQuote(quote, itemID) and (not requireExact or quote.variantExact == true) then
        return Pricing.Project({rootItemID = itemID, summary = summary}, {saleQuote = quote, outputLink = itemLink})
    end
end

function Pricing.GetSelectedCraftProjection(output)
    if type(output) ~= "table" or not validAmount(output.outputMin) or output.outputMin < 1 then return end
    local market = FluxCraft.MarketAdapter or FluxCraft.AuctionatorAdapter
    local logistics = FluxCraft.Logistics
    local settings = logistics and logistics.GetSettings and logistics.GetSettings() or {}
    local summary = {executions = 1, output = output.outputMin, requested = output.outputMin,
        fullValue = 0, valueKnown = type(output.reagents) == "table"}
    local materials = {}
    local function quote(itemID, identity)
        if market and market.GetQuote then return market.GetQuote(itemID, identity, settings.provider, settings.allowFallback) end
    end
    for _, reagent in ipairs(output.reagents or {}) do
        local price = quote(reagent.itemID)
        local unit = validSaleQuote(price, reagent.itemID) and price.variantExact ~= false and price.unitPrice or nil
        local cost = unit and unit * reagent.quantity
        summary.fullValue = summary.fullValue + (cost or 0)
        if not cost then summary.valueKnown = false end
        materials[#materials + 1] = {itemID = reagent.itemID, required = reagent.quantity, nativePreview = true,
            fullValue = cost, displayUnitPrice = unit}
    end
    if not summary.valueKnown then summary.fullValue = nil end

    local saleQuote
    local link = output.hyperlink
    if output.qualityGuaranteed and type(link) == "string" and Pricing.CanAuctionOutput(output.itemID, link) then
        local exact = not output.distinctQualityItemID
        local variant = exact and {itemLink = link, requireExact = true, variantKey = link:match("|H(item:[^|]+)|h")} or link
        local price = quote(output.itemID, variant)
        if validSaleQuote(price, output.itemID) and price.variantExact ~= false and (not exact or price.variantExact == true) then
            saleQuote = price
        end
    end
    local projection = Pricing.Project({rootItemID = output.itemID, summary = summary},
        {saleQuote = saleQuote, outputLink = link, outputProfile = output.profile})
    return summary, (saleQuote or projection.expected) and projection or nil, materials
end

function Pricing.AcceptedJobProjection(job)
    if not job or job.outputKind == "enchant" then return end
    local gross = job.projection and job.projection.estimatedGrossSaleProceeds
    local summary = job.summary
    local sale = job.projection and job.projection.saleAssumptions or {}
    local link = sale.itemLink
    if job.rootItemID and not link and job.rootRecipeId then
        local catalog = FluxCraft.Catalog
        local recipe = catalog and catalog.Get and catalog.Get(job.rootRecipeId)
        if recipe and recipe.outputItemID == job.rootItemID
            and (not recipe.qualityID or job.goal and job.goal.outputVariant == recipe.outputVariantKey) then link = recipe.outputLink end
    end
    if job.rootItemID and not Pricing.CanAuctionOutput(job.rootItemID, link) then return end
    if not validAmount(gross) then
        local exactVariant = type(job.rootRecipeId) == "string"
            and (job.rootRecipeId:match("^level:%d+:%d+$") or job.rootRecipeId:match("^quality:%d+:%d+$"))
        if exactVariant and not link then return end
        return Pricing.GetMarketSaleProjection(job.rootItemID, link, summary, exactVariant ~= nil and exactVariant ~= false)
    end
    local cost = summary and summary.valueKnown ~= false and summary.fullValue or nil
    local quantity = sale.quantity
    if not validAmount(quantity) or quantity == 0 then quantity = plannedSaleQuantity(summary) end
    local projection = {
        manufacturingEstimate = cost,
        estimatedGrossSaleProceeds = gross,
        estimatedGrossSaleUnitPrice = quantity > 0 and gross / quantity or nil,
        estimatedNetSaleProceeds = gross * (1 - standardAuctionMarket.cutRate),
        saleAssumptions = {
            cutRate = standardAuctionMarket.cutRate, quantity = quantity > 0 and quantity or nil,
            source = sale.source, age = sale.age, ageUnit = sale.ageUnit,
        },
    }
    projectProfit(projection, cost)
    return projection
end

function Pricing.QueueTotals(jobs, settings, representative)
    local mode = settings and settings.displayCostBasis
    if mode ~= "cash" and mode ~= "historical" and mode ~= "mixed" then mode = nil end
    if mode then
        local actor = FluxCraft.state and FluxCraft.state.characterKey
        for _, job in ipairs(jobs) do
            if not actor or actor ~= job.characterKey then mode = nil; break end
        end
    end
    local cost, output, profit = 0, 0, 0
    local basis = mode and {coverage = {}, history = {}}
    local displayTree
    for _, job in ipairs(jobs) do
        local summary = job.summary
        local value = summary and summary.valueKnown ~= false and summary.fullValue
        if mode and summary then
            local tree, priced
            tree, priced = Pricing.ProjectAcceptedBasis(job, settings, basis)
            value = mode == "cash" and priced.additionalCash or nil
            if tree and mode ~= "cash" then value = priced.fullValue end
            if job == representative then displayTree = tree end
        end
        cost = cost and validAmount(value) and cost + value or nil
        output = output and summary and validAmount(summary.output) and output + summary.output or nil
        local projection = mode ~= "cash" and profit and Pricing.AcceptedJobProjection(job)
        if mode then projection = Pricing.ProjectDisplaySale(projection, value, mode) end
        local result = projection and projection.estimatedProfit
        profit = type(result) == "number" and profit + result or nil
    end
    local unit = mode ~= "cash" and cost and output and output > 0 and cost / output or nil
    return cost, unit, profit, output, mode, displayTree
end

-- This is an estimate over the exact planner revision supplied by the caller.
-- A cached market quote does not establish sale availability or realized gain.
function Pricing.Project(plan, options)
    options = options or {}
    local summary = plan and plan.summary or {}
    local projection = {
        revision = plan and plan.revision,
        basis = summary.valuationBasis,
        manufacturingEstimate = summary.fullValue,
        costPerOutput = Pricing.OutputUnitCost(summary),
        additionalCash = summary.additionalCash,
        ownedInputValue = summary.ownedValue,
        estimateStatus = summary.valueKnown == false and "unknown" or "estimated",
        comparisonStatus = summary.optimality or "incomplete",
        realizedCost = nil,
        realizedProfit = nil,
    }
    if summary.fullValue and summary.executions and summary.executions > 0 then
        projection.costPerExecution = summary.fullValue / summary.executions
    end

    local quote = options.saleQuote
    local market = options.market or standardAuctionMarket
    local saleUnits = plannedSaleQuantity(summary)
    local itemID = plan and plan.rootItemID
    local gross = saleUnits > 0 and validSaleQuote(quote, itemID)
        and Pricing.CanAuctionOutput(itemID or quote.itemID, options.outputLink or quote.itemLink or quote.requestedItemLink)
        and quote.unitPrice * saleUnits
    if gross then
        projection.estimatedGrossSaleProceeds = gross
        projection.estimatedGrossSaleUnitPrice = quote.unitPrice
        if summary.fullValue then projection.estimatedGrossProfit = gross - summary.fullValue end
    end
    if gross and type(market) == "table"
        and validAmount(market.cutRate) and market.cutRate <= 1
        and validAmount(market.flatFee or 0)
        and (market.depositRefundable ~= false or validAmount(market.deposit)) then
        local lostDeposit = market.depositRefundable == false and market.deposit or 0
        if validAmount(lostDeposit) then
            projection.estimatedNetSaleProceeds = gross * (1 - market.cutRate)
                - (market.flatFee or 0) - lostDeposit
            projection.saleAssumptions = {
                source = quote.source, estimate = quote.estimate ~= false,
                provider = quote.provider, itemLink = quote.itemLink or quote.requestedItemLink,
                variantKey = quote.variantKey, variantExact = quote.variantExact,
                age = quote.age, ageUnit = quote.ageUnit, ageUnknown = quote.ageUnknown, marketContext = quote.marketContext,
                userMarketContext = market.context,
                userFeeEstimate = market.userEstimate == true,
                cutRate = market.cutRate, flatFee = market.flatFee or 0,
                refundableDeposit = market.depositRefundable ~= false and market.deposit or nil,
                depositKnown = validAmount(market.deposit),
                lostDeposit = lostDeposit,
                quantity = saleUnits,
            }
            projectProfit(projection, summary.fullValue)
            if summary.ownedAuctionValue and summary.additionalCash then
                -- Matching starting stock. The sell route values only physical
                -- inputs allocated to this plan and never purchases new ones.
                local liquidation = summary.ownedAuctionValue * (1 - market.cutRate)
                if (summary.ownedUnits or 0) > 0 then
                    liquidation = liquidation - (market.flatFee or 0) - lostDeposit
                end
                projection.liquidationEstimate = liquidation
                projection.sellOrCraftDifference = projection.estimatedNetSaleProceeds
                    - summary.additionalCash - liquidation
            end
        end
    end

    local average = expectedOutput(summary, options.outputProfile)
    if average and validAmount(average) then
        local expected = {output = average}
        projection.expected = expected
        if projection.estimatedNetSaleProceeds then
            -- Value all produced units at the same quote and after-fee rate as the minimum.
            local extraSales = (average - saleUnits) * quote.unitPrice * (1 - market.cutRate)
            expected.netSaleProceeds = projection.estimatedNetSaleProceeds + extraSales
        end
        if summary.valueKnown ~= false and validAmount(summary.fullValue) then
            expected.costPerOutput = summary.fullValue / average
            if expected.netSaleProceeds then expected.profit = expected.netSaleProceeds - summary.fullValue end
        end
    end

    local actual = options.actual
    if type(actual) == "table" and actual.complete == true
        and validAmount(actual.inputCost) and validAmount(actual.netProceeds) then
        projection.realizedCost = actual.inputCost
        projection.realizedProfit = actual.netProceeds - actual.inputCost
    end
    return projection
end

-- Cost-basis choices are a presentation of the accepted allocations. The
-- caller keeps the original plan, purchase limits and sourcing decisions.
function Pricing.ProjectDisplayBasis(root, summary, settings, characterKey, basis)
    local mode = settings and settings.displayCostBasis
    if not root or not summary or not mode or mode == "market" then return root, summary end
    if mode ~= "cash" and mode ~= "historical" and mode ~= "mixed" then return root, summary end
    local flux = _G.Flux
    local ledger = flux and flux.AcquisitionCosts
    local localActor = FluxCraft.state and FluxCraft.state.characterKey
    local owner = ledger and characterKey == localActor and ledger.GetCurrentOwner()
    local coverage, history = basis and basis.coverage or {}, basis and basis.history or {}
    local function historicalCost(identity, commodity)
        if not owner or not identity then return nil, identity end
        local cached = history[identity]
        if cached then return cached.summary, cached.key end
        local historical, key
        if ledger.GetStockSummary then
            historical, key = ledger.GetStockSummary(identity, owner)
        else
            historical = ledger.GetSummary(identity, owner)
            if commodity and identity ~= commodity and (not historical or historical.known == 0) then
                local getInfo = flux.Item and flux.Item.GetInfo
                local itemID = tonumber(commodity:match("^item:(%d+)$"))
                local canonical = getInfo and itemID and ledger.GetIdentity(select(2, getInfo(itemID)))
                if canonical == identity then
                    local fungible = ledger.GetSummary(commodity, owner)
                    if fungible and fungible.known > 0 then historical, key = fungible, commodity end
                end
            end
        end
        key = key or identity
        history[identity] = {summary = historical, key = key}
        return historical, key
    end
    local function shown(node)
        local result = {}
        for key, value in pairs(node) do result[key] = value end
        result.children = {}
        local value = (node.recipeCashCost or 0) + (node.vendorSurplusValue or 0)
            + (node.essenceSurplusValue or 0) - (node.essenceSpareValue or 0)
        local known = true
        local used = node.ownedUsed or 0
        local stockpile = FluxCraft.Stockpile
        local policy = stockpile and stockpile.GetPolicy(node.itemID)
        local historical, stockKey
        if used > 0 and policy and policy.enabled and policy.allowCrafting ~= false then
            local commodity = "item:" .. node.itemID
            local identity = ledger and ledger.GetIdentity(node.itemLink) or commodity
            historical, stockKey = historicalCost(identity, commodity)
            local item = {itemID = node.itemID, identity = identity}
            local qualified = stockpile.GetPolicyForItem(item)
            if not qualified and stockKey ~= identity then
                item.identity = stockKey
                qualified = stockpile.GetPolicyForItem(item)
            end
            if not qualified then
                policy = nil
                result.displayHistoricalKnown = 0
                result.displayHistoricalRequired = used
            end
        end
        if used > 0 and policy and policy.enabled and policy.allowCrafting ~= false then
            local remaining = coverage[stockKey] or (historical and historical.known) or 0
            local allocated = math.min(used, math.max(0, remaining - (policy.minimumReserve or 0)))
            if stockKey then coverage[stockKey] = remaining - allocated end
            result.displayHistoricalKnown = allocated
            result.displayHistoricalRequired = used
            result.displayHistoricalUnit = historical and historical.unitCopper
            if allocated > 0 then
                -- Apportion rounding over the shared lot coverage. Splitting
                -- one owned input between graph nodes preserves its total.
                local usedBefore = historical.known - remaining
                local whole = math.floor(historical.remainingCopper / historical.known)
                local remainder = historical.remainingCopper % historical.known
                local before = math.floor(remainder * usedBefore / historical.known)
                local after = math.floor(remainder * (usedBefore + allocated) / historical.known)
                value = value + whole * allocated + after - before
            end
            local missing = used - allocated
            if missing > 0 then
                local fallback = settings.historicalFallback
                if fallback == "manual" and validAmount(policy.manualReference) then
                    value = value + missing * policy.manualReference
                elseif fallback == "stockpileCap" and owner and validAmount(policy.hardCap) and policy.hardCap > 0 then
                    value = value + missing * policy.hardCap
                elseif fallback == "market" and validAmount(node.ownedValue) then
                    value = value + node.ownedValue / used * missing
                else
                    known = false
                end
            end
        elseif used > 0 then
            if mode == "mixed" and validAmount(node.ownedValue) then value = value + node.ownedValue
            else known = false end
        end
        for _, purchase in ipairs(node.purchases or {}) do
            local material = purchase.materialValue or purchase.fullPrice
            if purchase.quote and validAmount(material) then value = value + material else known = false end
        end
        for index, child in ipairs(node.children or {}) do
            local projection = shown(child)
            result.children[index] = projection
            if projection.fullValue ~= nil then value = value + projection.fullValue else known = false end
        end
        if mode == "cash" then result.fullValue = node.additionalCash
        else result.fullValue = known and value or nil end
        result.displayUnitPrice, result.displayAverage = nil, nil
        return result
    end
    local projectedRoot = shown(root)
    local projectedSummary = {}
    for key, value in pairs(summary) do projectedSummary[key] = value end
    if mode == "cash" then projectedRoot.fullValue = summary.additionalCash end
    projectedSummary.fullValue = projectedRoot.fullValue
    projectedSummary.valueKnown = projectedSummary.fullValue ~= nil
    projectedSummary.valuationBasis = mode
    return projectedRoot, projectedSummary, mode
end

local function remainingPurchase(job, requirement, index, queue)
    if requirement.kind == "bank" or requirement.accountStock then return 0, 0 end
    local units = queue.PurchaseRemaining(job, requirement, index)
    if not validAmount(units) then return end
    local paidInMail = requirement.auctionAwaiting
    if validAmount(paidInMail) then units = math.max(0, units - paidInMail) end
    if units == 0 then return 0, 0 end
    local offer = requirement.offer
    if requirement.kind == "vendor" and type(offer) == "table" and validAmount(offer.bundlePrice)
        and validAmount(offer.bundleSize) and offer.bundleSize > 0 then
        local step = queue.VendorIncrement(job, offer)
        return units, math.ceil(Pricing.VendorCost(offer, math.ceil(units / step) * step))
    end
    local unit = requirement.unitPrice
    return units, validAmount(unit) and math.ceil(unit * units) or nil
end

-- Accepted estimates use the original quote and the acquisition ledger's
-- current remainder. This is separate from the authorization cap or total paid.
function Pricing.ProjectAcceptedBasis(job, settings, basis)
    local mode, queue = settings and settings.displayCostBasis, FluxCraft.Queue
    if mode ~= "cash" or type(job.requirements) ~= "table" or not queue or not queue.PurchaseRemaining
        or not job.summary or not job.tree then
        return Pricing.ProjectDisplayBasis(job.tree, job.summary, settings, job.characterKey, basis)
    end
    local shares, tasks = {}, {}
    local total, known = 0, true
    for index, requirement in ipairs(job.requirements) do
        local units, copper = remainingPurchase(job, requirement, index, queue)
        if not copper then known = false else total = total + copper end
        local key = requirement.requirementId
        if key and validAmount(requirement.quantity) and validAmount(units) then
            shares[key] = {skip = math.max(0, requirement.quantity - units), units = units, copper = copper, used = 0}
        end
    end
    for _, task in ipairs(job.tasks or {}) do
        if task.taskId then tasks[task.taskId] = task end
    end

    local function present(node)
        local result = {}
        for key, value in pairs(node) do result[key] = value end
        local fees = node.recipeCashCost or 0
        if fees > 0 then
            local casts, completed, sameRecipe = 0, 0, true
            for _, craft in ipairs(node.crafts or {}) do
                local task = tasks[craft.taskId]
                sameRecipe = sameRecipe and craft.recipeId == node.recipeId
                if task then
                    casts = casts + craft.executions
                    completed = completed + math.min(craft.executions, task.completedExecutions or 0)
                end
            end
            if casts > 0 and casts == node.craftCount and (sameRecipe or completed == casts) then
                fees = math.ceil(fees * (casts - completed) / casts)
            end
        end
        total = total + fees
        local value, allKnown = fees, true
        for _, purchase in ipairs(node.purchases or {}) do
            if purchase.kind ~= "bank" and not purchase.accountStock then
                local share = shares[purchase.requirementId]
                if not share or not validAmount(purchase.purchased) then allKnown = false
                else
                    local skipped = math.min(share.skip, purchase.purchased)
                    share.skip = share.skip - skipped
                    local units = math.min(purchase.purchased - skipped, share.units - share.used)
                    if units > 0 then
                        if share.copper then
                            value = value + math.floor(share.copper * (share.used + units) / share.units)
                                - math.floor(share.copper * share.used / share.units)
                        else allKnown = false end
                        share.used = share.used + units
                    end
                end
            end
        end
        result.children = {}
        for index, child in ipairs(node.children or {}) do
            local projected = present(child)
            result.children[index] = projected
            if projected.fullValue ~= nil then value = value + projected.fullValue else allKnown = false end
        end
        result.fullValue = allKnown and value or nil
        result.displayUnitPrice, result.displayAverage = nil, nil
        return result
    end
    local projectedRoot = present(job.tree)
    local summary = {}
    for key, value in pairs(job.summary) do summary[key] = value end
    summary.fullValue = known and total or nil
    summary.additionalCash, summary.valueKnown, summary.valuationBasis = summary.fullValue, known, mode
    projectedRoot.fullValue = summary.fullValue
    return projectedRoot, summary, mode
end

function Pricing.ProjectDisplaySale(sale, cost, mode)
    if not sale or not mode then return sale end
    local result = {}
    for key, value in pairs(sale) do result[key] = value end
    result.estimatedProfit, result.profitOnCostPercent, result.salesMarginPercent, result.estimatedGrossProfit = nil, nil, nil, nil
    local expected = sale.expected
    if type(expected) == "table" and validAmount(expected.output) and expected.output > 0 then
        result.expected = {output = expected.output}
    end
    if mode ~= "cash" and validAmount(cost) then
        if validAmount(result.estimatedNetSaleProceeds) then projectProfit(result, cost) end
        if validAmount(result.estimatedGrossSaleProceeds) then result.estimatedGrossProfit = result.estimatedGrossSaleProceeds - cost end
        if result.expected then
            result.expected.costPerOutput = cost / result.expected.output
            local proceeds = expected.netSaleProceeds
            -- Older accepted jobs saved profit and its original estimated cost.
            if proceeds == nil and validAmount(sale.manufacturingEstimate)
                and type(expected.profit) == "number" and validAmount(math.abs(expected.profit)) then
                proceeds = expected.profit + sale.manufacturingEstimate
            end
            if type(proceeds) == "number" and validAmount(math.abs(proceeds)) then
                result.expected.profit = proceeds - cost
            end
        end
    end
    return result
end

function Pricing.MaterialUnitPrice(node)
    if not node or not validAmount(node.fullValue) or node.fullValue == 0 then return nil end
    local units, components = 0, 0
    local isUnitPriceAverage = false
    local function add(quantity)
        if not validAmount(quantity) or quantity < 1 or quantity % 1 ~= 0 then return false end
        units, components = units + quantity, components + 1
        return true
    end
    if node.ownedUsed and node.ownedUsed > 0 and not add(node.ownedUsed) then return nil end
    if node.vendorSurplusUnits and not add(node.vendorSurplusUnits) then return nil end
    if node.essenceSurplusUsed and not add(node.essenceSurplusUsed) then return nil end
    local purchases = node.purchases or {}
    for _, purchase in ipairs(purchases) do
        local unitsUsed = purchase.materialValue ~= nil and purchase.required or purchase.purchased
        if not add(unitsUsed) then return nil end
        if type(purchase.quote) == "table" and purchase.quote.isUnitPriceAverage then isUnitPriceAverage = true end
    end
    if #purchases == 0 and (node.buy or 0) > 0 and not add(node.purchased) then return nil end
    local crafts = node.crafts or {}
    for _, craft in ipairs(crafts) do
        if not add(craft.outputQuantity) then return nil end
    end
    if #crafts == 0 and (node.craftCount or 0) > 0 then return nil end
    units = units - (node.essenceSpare or 0)
    if units > 0 then return node.fullValue / units, isUnitPriceAverage or components > 1 end
end

-- Offer terms here are for pricing. The owner still requalifies every purchase.
function Pricing.VendorIncrement(offer)
    return offer.exactQuantity == true and 1 or offer.bundleSize
end

function Pricing.VendorOrderQuantity(offer, units)
    local step = Pricing.VendorIncrement(offer)
    return math.ceil(units / step) * step
end

function Pricing.VendorCost(offer, units)
    local cost = units * offer.bundlePrice / offer.bundleSize
    return offer.exactQuantity == true and math.ceil(cost) or cost
end

function Pricing.VendorAffordableQuantity(offer, units, budget)
    local step = Pricing.VendorIncrement(offer)
    units = math.min(units, offer.availableUnits or units)
    if offer.bundlePrice > 0 then
        units = math.min(units, math.floor(math.floor(budget) * offer.bundleSize / offer.bundlePrice))
    end
    return math.max(0, math.floor(units / step) * step)
end

function Pricing.GetVendorPrice(itemID, acquisitions, quantity)
    local best, hasLive
    local function consider(offer)
        if type(offer) ~= "table" or offer.kind ~= "vendor" or offer.qualified ~= true
            or offer.itemID ~= itemID or offer.unit ~= "item" or offer.valid == false or offer.stale or offer.estimate
            or offer.extraCurrency and (type(offer.extraCurrency) ~= "table" or next(offer.extraCurrency))
            or not validAmount(offer.bundlePrice) or offer.bundlePrice <= 0 or offer.bundlePrice % 1 ~= 0
            or not validAmount(offer.bundleSize) or offer.bundleSize < 1 or offer.bundleSize % 1 ~= 0 then return end
        hasLive = true
        local units = Pricing.VendorOrderQuantity(offer, quantity or 1)
        if offer.availableUnits ~= nil and (not validAmount(offer.availableUnits)
            or offer.availableUnits % 1 ~= 0 or offer.availableUnits < units) then return end
        local unitPrice = offer.bundlePrice / offer.bundleSize
        if not best or unitPrice < best.unitPrice then
            best = {itemID = itemID, unit = "item", source = "vendor", estimate = false, unitPrice = unitPrice,
                bundlePrice = offer.bundlePrice, bundleSize = offer.bundleSize, availableUnits = offer.availableUnits,
                exactQuantity = offer.exactQuantity == true or nil}
        end
    end
    if acquisitions then
        for _, offer in ipairs(acquisitions[itemID] or {}) do consider(offer) end
    elseif FluxVendorAuto and FluxVendorAuto.GetLogisticsOffer then
        consider(FluxVendorAuto.GetLogisticsOffer(itemID))
    end
    if hasLive then return best end
    local owner = Flux and Flux.RestockPolicy
    if owner and owner.version == 1 and owner.GetVendorPriceEstimate then
        return owner.GetVendorPriceEstimate(itemID)
    end
end

function Pricing.FormatVendor(quote)
    if not quote then return nil end
    local L = FluxCraft.L
    if quote.bundleSize and quote.bundleSize > 1 and quote.bundlePrice then
        local format = quote.estimate and L.vendorEstimateBundle or L.vendorLiveBundle
        return format:format(quote.bundleSize, Pricing.FormatCopper(quote.bundlePrice))
    end
    local format = quote.estimate and L.vendorEstimateUnit or L.vendorLiveUnit
    return format:format(Pricing.FormatCopper(quote.unitPrice))
end

-- Currency formatting belongs at the display boundary; never round a node's
-- unit value before summing a manufacturing route.
function Pricing.FormatCopper(amount)
    if type(amount) ~= "number" or not validAmount(math.abs(amount)) then return "?" end
    local rounded = math.floor(math.abs(amount) + 0.5)
    local sign = amount < 0 and rounded > 0 and "-" or ""
    local formatCoins = C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString or GetCoinTextureString
    if type(formatCoins) == "function" then
        local icons = formatCoins(rounded, 10)
        if type(icons) == "string" and icons ~= "" then return sign .. icons end
    end
    local gold = math.floor(rounded / 10000)
    local silver = math.floor((rounded % 10000) / 100)
    local copper = rounded % 100
    return string.format("%s%dg %ds %dc", sign, gold, silver, copper)
end

function Pricing.BuyInsteadText(comparison)
    if not comparison or comparison.cheaper ~= "buy" then return end
    local L = FluxCraft.L
    local format = comparison.estimated and L.craftBuyInsteadEstimate or L.craftBuyInstead
    return format:format(Pricing.FormatCopper(comparison.buy), Pricing.FormatCopper(comparison.make))
end

local profitCoins = {
    {10000, "Gold"}, {100, "Silver"}, {1, "Copper"},
}

local function profitColor(amount)
    return amount == 0 and "c6c6c6" or amount < 0 and "ff5555" or "55ff70"
end

function Pricing.FormatProfitPercent(percent)
    if type(percent) ~= "number" or not validAmount(math.abs(percent)) then return nil end
    local rounded = math.floor(math.abs(percent) + 0.5)
    if rounded == 0 then return "|cffc6c6c60%|r" end
    local sign = percent < 0 and "-" or "+"
    return ("|cff%s%s%.0f%%|r"):format(profitColor(percent), sign, rounded)
end

function Pricing.FormatProfit(amount)
    if type(amount) ~= "number" or not validAmount(math.abs(amount)) then return "?" end
    local remaining = math.floor(math.abs(amount) + 0.5)
    local color = profitColor(remaining > 0 and amount or 0)
    local sign = remaining == 0 and "" or amount < 0 and "-" or "+"
    local parts = {}
    for _, coin in ipairs(profitCoins) do
        local units = math.floor(remaining / coin[1])
        if units > 0 or coin[1] == 1 and #parts == 0 then
            parts[#parts + 1] = ("|cff%s%s%d|r|TInterface\\MoneyFrame\\UI-%sIcon:9:9|t")
                :format(color, sign, units, coin[2])
            remaining, sign = remaining % coin[1], ""
        end
    end
    return table.concat(parts, " ")
end

return Pricing
