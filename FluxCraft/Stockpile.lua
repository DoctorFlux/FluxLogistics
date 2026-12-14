local _, FC = ...
if FC.disabled then return end

local Stockpile = { version = 1 }
FC.Stockpile = Stockpile
local session = {}
local revision = 0
local REFERENCE_PROVIDERS = {inherit = true, live = true, auctionator = true, tsm = true}
local PRICE_MODES = {fixed = true, market = true, historical = true, manual = true}
local ACQUISITION_SOURCES = {auction = true, vendor = true, either = true}

local function Whole(value, lower)
    return type(value) == "number" and value >= lower and value <= 2147483647 and value % 1 == 0
end

local function ValidPriceCap(value)
    return value == nil or Whole(value, 0)
end

local function DB()
    if not FC.state or not FC.state.db then return end
    local db = FC.state.db
    db.stockpile = db.stockpile or { version = 1, items = {}, categories = {} }
    if db.stockpile.version == 1 then return db.stockpile end
end

local CATEGORY_FIELDS = { "target", "minimum", "maximum", "destination", "overflow", "buyer",
    "sessionCopper", "sessionQuantity", "budget", "priceMode", "referenceProvider", "belowPercent", "manualReference", "acquisitionSource",
    "priority", "minimumReserve", "allowCrafting", "allowRestock", "allowSelling", "allowDisenchant", "manualOnly",
    "countIncoming", "countReserved" }

function Stockpile.SetCategoryDefaults(category, input, includeHardCap)
    local db = DB()
    if not db or type(category) ~= "string" or category == "" or type(input) ~= "table" then return false end
    if input.referenceProvider and not REFERENCE_PROVIDERS[input.referenceProvider]
        or input.priceMode and not PRICE_MODES[input.priceMode]
        or input.acquisitionSource ~= nil and not ACQUISITION_SOURCES[input.acquisitionSource] then return false end
    if includeHardCap and not ValidPriceCap(input.hardCap) then return false end
    if input.target ~= nil and not Whole(input.target, 1) then return false end
    for _, key in ipairs({"minimum", "maximum", "sessionCopper", "sessionQuantity", "budget",
        "minimumReserve", "manualReference", "belowPercent"}) do
        if input[key] ~= nil and not Whole(input[key], 0) then return false end
    end
    local lower, upper = input.minimum, input.maximum
    if lower and upper and lower > upper or input.target and (lower and input.target < lower or upper and input.target > upper)
        or input.belowPercent and input.belowPercent > 100 then return false end
    local defaults = {}
    for _, key in ipairs(CATEGORY_FIELDS) do
        local value = input[key]
        local kind = type(value)
        if kind == "number" and value > -math.huge and value < math.huge
            or kind == "string" or kind == "boolean" then defaults[key] = value end
    end
    if includeHardCap == true and Whole(input.hardCap, 1) then defaults.hardCap = input.hardCap end
    db.categories[category] = defaults
    revision = revision + 1
    FC:Emit("STOCKPILE_CHANGED")
    return true
end

function Stockpile.GetCategoryDefaults(category)
    local db = DB()
    local saved = db and db.categories[category]
    if not saved then return end
    local result = {}
    for key, value in pairs(saved) do result[key] = value end
    return result
end

local function SavePolicy(itemID, input, editExisting)
    local db = DB()
    if not db or not Whole(itemID, 1) or type(input) ~= "table" then return false end
    local category = type(input.category) == "string" and input.category
    if category and not editExisting then
        local defaults = Stockpile.GetCategoryDefaults(category)
        if defaults then
            for key, value in pairs(input) do defaults[key] = value end
            input = defaults
        end
    end
    local amount = input.target
    if not Whole(amount, 1) or not ValidPriceCap(input.hardCap)
        or input.referenceProvider and not REFERENCE_PROVIDERS[input.referenceProvider]
        or input.acquisitionSource ~= nil and not ACQUISITION_SOURCES[input.acquisitionSource] then return false end
    local policy = {
        itemID = itemID, link = input.link, category = category or nil, enabled = input.enabled ~= false,
        target = amount, hardCap = input.hardCap ~= 0 and input.hardCap or nil, priceMode = input.priceMode or "fixed",
        referenceProvider = input.referenceProvider, acquisitionSource = input.acquisitionSource,
        destination = input.destination, overflow = input.overflow, buyer = input.buyer,
        allowCrafting = input.allowCrafting ~= false, allowRestock = input.allowRestock ~= false,
        allowSelling = input.allowSelling == true, allowDisenchant = input.allowDisenchant == true,
        countIncoming = input.countIncoming ~= false,
        countReserved = input.countReserved ~= false, manualOnly = input.manualOnly == true,
        priority = tonumber(input.priority) or 0,
    }
    for _, key in ipairs({ "minimum", "maximum", "sessionQuantity", "sessionCopper", "budget",
        "manualReference", "belowPercent", "minimumReserve" }) do
        if input[key] ~= nil and not Whole(input[key], 0) then return false end
        policy[key] = input[key]
    end
    if policy.maximum and amount > policy.maximum or policy.minimum and amount < policy.minimum
        or policy.belowPercent and policy.belowPercent > 100 then return false end
    if not PRICE_MODES[policy.priceMode] then return false end
    local previous = db.items[itemID]
    policy.revision = (previous and previous.revision or 0) + 1
    policy.priceRevision = previous and previous.priceRevision
    db.items[itemID] = policy
    revision = revision + 1
    local junk = _G.FluxVendorJunk
    if junk and junk.OnCraftMaterialProtectionChanged then junk.OnCraftMaterialProtectionChanged() end
    local restock = Flux and Flux.RestockPolicy
    if restock and restock.NotifyStockpileRestockChanged then restock.NotifyStockpileRestockChanged() end
    FC:Emit("STOCKPILE_CHANGED", itemID)
    return true
end

function Stockpile.SetPolicy(itemID, input)
    return SavePolicy(itemID, input)
end

function Stockpile.GetRevision()
    return revision
end

function Stockpile.SetPriceCap(policy, copper)
    if type(policy) ~= "table" or not ValidPriceCap(copper) then return false end
    if copper == 0 then copper = nil end
    local db = DB()
    if not db or db.items[policy.itemID] ~= policy then return false end
    if policy.hardCap == copper then return true end
    local updated = {}
    for key, value in pairs(policy) do updated[key] = value end
    -- The target revision owns purchases and receipts. A price edit replaces
    -- the review snapshot without changing the saved order's identity.
    updated.hardCap, updated.priceRevision = copper, (policy.priceRevision or 0) + 1
    db.items[policy.itemID] = updated
    revision = revision + 1
    FC:Emit("STOCKPILE_CHANGED", policy.itemID)
    return true
end

function Stockpile.AvailableForCraft(itemID, quantity)
    local policy = Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled then return quantity end
    if policy.allowCrafting == false then return 0 end
    return math.max(0, quantity - (policy.minimumReserve or 0))
end

function Stockpile.GetPolicy(itemID)
    local db = DB()
    return db and db.items[tonumber(itemID)]
end

local function PolicyForPurchaseKey(key)
    if type(key) ~= "string" then return end
    local itemID, targetRevision = key:match("^stockpile/(%d+)/(%d+)$")
    local policy = itemID and Stockpile.GetPolicy(itemID)
    if policy and policy.enabled and policy.revision == tonumber(targetRevision) and ValidPriceCap(policy.hardCap) then
        return policy
    end
end

function Stockpile.GetPurchasePriceRevision(key)
    local policy = PolicyForPurchaseKey(key)
    return policy and (policy.priceRevision or 0)
end

function Stockpile.GetCurrentPriceLimit(key, quantity)
    local policy = PolicyForPurchaseKey(key)
    if policy and Whole(policy.hardCap, 1) and Whole(quantity, 1) then return policy.hardCap * quantity end
end

function Stockpile.IsProtected(itemID)
    local policy = Stockpile.GetPolicy(itemID)
    return policy and policy.enabled and (not policy.allowSelling or (policy.minimumReserve or 0) > 0) or false
end

local carriedPhysical = { bags = true, charges = false }

function Stockpile.GetRestockProtection(itemID)
    local policy = Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled then return end
    local reserve = policy.minimumReserve or 0
    if policy.allowRestock == false or reserve > 0 then return policy.allowRestock ~= false, reserve end
end

function Stockpile.IsTransferProtected(itemID, quantity)
    local policy = Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled or (policy.minimumReserve or 0) <= 0 then return false end
    local inventory = Flux and Flux.Inventory
    local carried = inventory and inventory.IsReliable() and inventory.GetCount(itemID)
    return type(carried) ~= "number" or carried - quantity < policy.minimumReserve
end

local function PolicyLink(policy)
    if policy.link then return policy.link end
    local getItem = Flux.Item and Flux.Item.GetInfo
    if getItem then
        local _, link = getItem(policy.itemID)
        if not (issecretvalue and issecretvalue(link)) and type(link) == "string" then return link end
    end
end

local function PolicyIdentity(policy)
    return Flux.AcquisitionCosts.GetIdentity(PolicyLink(policy)) or "item:" .. policy.itemID
end

function Stockpile.GetPolicyForItem(row)
    local policy = Stockpile.GetPolicy(row.itemID)
    if policy and policy.enabled and Flux and Flux.AcquisitionCosts
        and row.identity and row.identity == PolicyIdentity(policy) then return policy end
end

function Stockpile.GetMaterialPolicy(node)
    local costs = Flux and Flux.AcquisitionCosts
    if not costs or not node.itemID then return end
    local identity = node.itemLink and costs.GetIdentity(node.itemLink) or not node.itemLink and ("item:" .. node.itemID)
    return Stockpile.GetPolicyForItem({itemID = node.itemID, identity = identity})
end

local function ReadVariantAllowance(itemID, identity, reserve)
    local inventory = FC.InventoryAdapter
    local key = inventory and inventory.CraftVariantKey and inventory.CraftVariantKey(itemID, identity)
    local count = key and inventory.CountVariant and inventory.CountVariant(itemID, key)
    if (not issecretvalue or not issecretvalue(count)) and type(count) == "number"
        and count >= 0 and count < math.huge and count % 1 == 0 then return count - reserve end
end

function Stockpile.GetDisenchantProtection(itemID, link)
    local policy = Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled then return end
    local costs = Flux and Flux.AcquisitionCosts
    local base = "item:" .. policy.itemID
    local identity = costs and PolicyIdentity(policy)
    local exact = identity and identity ~= base
    local actual = exact and costs.GetIdentity(link)
    if actual and actual ~= base and actual ~= identity and tonumber(actual:match("^item:(%d+)")) == policy.itemID then return end
    if not policy.allowDisenchant then return "stockpile" end
    local reserve = policy.minimumReserve or 0
    if reserve <= 0 then return end
    if exact then
        local allowance = ReadVariantAllowance(policy.itemID, identity, reserve)
        if not allowance or allowance < 1 then return "stockpile_reserve" end
        return
    end
    local inventory = Flux and Flux.Inventory
    local carried = inventory and inventory.IsReliable and inventory.IsReliable()
        and inventory.GetLiveCount and inventory.GetLiveCount(itemID, carriedPhysical)
    if (issecretvalue and issecretvalue(carried)) or type(carried) ~= "number"
        or not Whole(carried, 1) or carried - 1 < reserve then return "stockpile_reserve" end
end

function Stockpile.GetVariantTransferAllowance(itemID)
    local policy = Stockpile.GetPolicy(itemID)
    local reserve = policy and policy.enabled and policy.minimumReserve
    if not reserve or reserve <= 0 or not Flux or not Flux.AcquisitionCosts then return end
    local identity = PolicyIdentity(policy)
    if identity == "item:" .. itemID then return end
    return identity, function()
        return ReadVariantAllowance(itemID, identity, reserve)
    end
end

local function QualifiedMarketPrice(policy, exactListing)
    local choice = policy.referenceProvider or "inherit"
    if choice == "live" or not REFERENCE_PROVIDERS[choice] then return end
    local market = FC.MarketAdapter
    if market and market.GetQuote then
        local settings = FC.Logistics.GetSettings and FC.Logistics.GetSettings() or {}
        local link = PolicyLink(policy)
        local identity = exactListing and Flux.AcquisitionCosts.GetIdentity(link)
        local requireExact = identity and identity ~= "item:" .. policy.itemID
        local request = requireExact and {itemLink = link, requireExact = true, variantKey = identity} or link
        local provider = choice == "inherit" and (settings.provider or "auto") or choice
        local quote = market.GetQuote(policy.itemID, request, provider, choice == "inherit" and settings.allowFallback == true)
        if type(quote) == "table" and (choice == "inherit" or quote.provider == choice)
            and quote.valid ~= false and (not quote.itemID or quote.itemID == policy.itemID)
            and quote.unit == "item" and quote.variantExact ~= false and not quote.ageUnknown and not quote.stale
            and (not requireExact or quote.variantExact == true
                and (not quote.itemLink or Flux.AcquisitionCosts.GetIdentity(quote.itemLink) == identity))
            and type(quote.unitPrice) == "number" and quote.unitPrice > 0 and quote.unitPrice < math.huge
            and (quote.estimate == false or type(quote.age) == "number" and quote.age >= 0 and quote.age < math.huge) then
            return quote.unitPrice, quote.provider
        end
    end
end

local function MarketReference(policy, observed, exactListing)
    if policy.priceMode ~= "market" then return end
    local reference, provider = QualifiedMarketPrice(policy, exactListing)
    if reference then return reference, provider end
    local choice = policy.referenceProvider or "inherit"
    if (choice == "inherit" or choice == "live") and (policy.belowPercent or 0) == 0 then
        return observed, observed and "live" or nil
    end
end

local function LiveAuctionBook(itemID, exactListings)
    local logistics = FC.Logistics
    local reader = logistics.GetLiveObservedAuctionBook or logistics.GetObservedAuctionBook
    return reader(itemID, exactListings)
end

local function ListingOffers(policy, book)
    local identity = PolicyIdentity(policy)
    local eligible, reference = {}, nil
    if not book or not book.complete then return eligible end
    for _, lot in ipairs(book.offers or {}) do
        if Whole(lot.quantity, 1) and Whole(lot.total, 1)
            and (type(lot.auctionID) == "number" and lot.auctionID >= 1 and lot.auctionID % 1 == 0
                or type(lot.seller) == "string" and lot.seller ~= "")
            and Flux.AcquisitionCosts.GetIdentity(lot.itemLink) == identity then
            eligible[#eligible + 1] = {
                itemLink = lot.itemLink, auctionID = lot.auctionID,
                seller = lot.seller, quantity = lot.quantity, total = lot.total,
            }
            reference = math.min(reference or math.huge, lot.total / lot.quantity)
        end
    end
    return eligible, reference
end

local function PurchaseCapacity(policy, quantity, offer)
    local clients = FC.Clients
    if not clients or not clients.GetCraftBagCapacity then return end
    local itemLink = offer and offer.itemLink or PolicyLink(policy)
    return clients.GetCraftBagCapacity({outputItemID = policy.itemID, yield = 1},
        {outputLink = itemLink, outputVariantKey = offer and offer.itemLink}, quantity, true)
end

local function CanFitPurchase(policy, quantity, offer)
    local fitting = PurchaseCapacity(policy, quantity, offer)
    return fitting ~= nil and fitting >= quantity
end

local function VendorOfferMatchesPolicy(offer, policy)
    local costs = Flux and Flux.AcquisitionCosts
    return costs and costs.GetIdentity and type(offer) == "table" and offer.kind == "vendor" and offer.qualified == true and offer.unit == "item"
        and offer.itemID == policy.itemID and offer.actorKey == FC.state.characterKey and offer.exactQuantity == true
        and type(offer.offerId) == "string" and offer.offerId ~= ""
        and type(offer.locationKey) == "string" and offer.locationKey ~= ""
        and offer.marketContext == offer.locationKey and not offer.estimate and not offer.stale and offer.valid ~= false
        and (not offer.extraCurrency or type(offer.extraCurrency) == "table" and not next(offer.extraCurrency))
        and Whole(offer.bundleSize, 1) and Whole(offer.bundlePrice, 0)
        and (offer.availableUnits == nil or Whole(offer.availableUnits, 1))
        and (offer.maxPurchaseUnits == nil or Whole(offer.maxPurchaseUnits, 1))
        and costs.GetIdentity(offer.itemLink) == PolicyIdentity(policy)
end

local function SameVendorTerms(first, second)
    return type(first) == "table" and type(second) == "table"
        and first.offerId == second.offerId and first.actorKey == second.actorKey
        and first.itemID == second.itemID and first.itemLink == second.itemLink and first.slot == second.slot
        and first.locationKey == second.locationKey and first.marketContext == second.marketContext
        and first.bundleSize == second.bundleSize and first.bundlePrice == second.bundlePrice
        and first.exactQuantity == second.exactQuantity
end

local function VendorCap(policy, facts)
    -- Merchant pricing never serves as the market reference for its own purchase.
    local reference, provider = MarketReference(policy, nil, true)
    return Stockpile.EffectiveCap(policy, facts.historical and facts.historical.unitCopper, reference), reference, provider
end

function Stockpile.ValidatePurchase(key, quantity, total, listing, jobID)
    if type(key) ~= "string" then return true end
    local itemID, revision = key:match("^stockpile/(%d+)/(%d+)$")
    if not itemID then return true end
    local policy = Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled or policy.manualOnly or policy.revision ~= tonumber(revision)
        or not ValidPriceCap(policy.hardCap) or policy.acquisitionSource == "vendor" then return false end
    if policy.buyer and FC.state.characterKey ~= policy.buyer then return false end
    if listing and Flux.AcquisitionCosts.GetIdentity(listing.itemLink) ~= PolicyIdentity(policy) then return false end
    local facts = Stockpile.GetFacts(policy, nil, jobID)
    if not facts or quantity > facts.need then return false end
    if total ~= nil then
        local reference
        if policy.priceMode == "market" then
            if listing then
                local _, price = ListingOffers(policy, LiveAuctionBook(policy.itemID, true))
                reference = price
            else
                local price = FC.Logistics.GetObservedAuctionPrice(policy.itemID, 1)
                reference = price and price.complete and price.totalCopper
            end
        end
        local historical = facts.historical and facts.historical.unitCopper
        local cap = Stockpile.EffectiveCap(policy, historical, MarketReference(policy, reference, listing ~= nil))
        if not cap or total > quantity * cap or facts.budget and total > facts.budget
            or not CanFitPurchase(policy, quantity, listing) then return false end
    end
    return true
end

function Stockpile.ValidateVendorPurchase(job, quantity, total, offer)
    local goal = job and job.goal
    local key = goal and goal.finishedPurchase
    local itemID, revision
    if type(key) == "string" then itemID, revision = key:match("^stockpile/(%d+)/(%d+)$") end
    local policy = itemID and Stockpile.GetPolicy(itemID)
    if not policy or not policy.enabled or policy.manualOnly or policy.revision ~= tonumber(revision)
        or policy.acquisitionSource ~= "vendor" and policy.acquisitionSource ~= "either"
        or job.rootItemID ~= policy.itemID or job.characterKey ~= FC.state.characterKey
        or policy.buyer and policy.buyer ~= job.characterKey or not SameVendorTerms(offer, goal.stockpileVendorOffer)
        or not VendorOfferMatchesPolicy(offer, policy) or not Whole(quantity, 1) or not Whole(total, 0) then return false end
    local pricing = FC.Pricing
    if quantity > (offer.availableUnits or quantity) or quantity > (offer.maxPurchaseUnits or quantity)
        or quantity % pricing.VendorIncrement(offer) ~= 0 or total ~= pricing.VendorCost(offer, quantity) then return false end
    local facts = Stockpile.GetFacts(policy, nil, job.id)
    if not facts or quantity > facts.need or facts.budget and total > facts.budget then return false end
    local cap = VendorCap(policy, facts)
    return cap ~= nil and offer.bundlePrice / offer.bundleSize <= cap and total <= quantity * cap
        and CanFitPurchase(policy, quantity, offer)
end

function Stockpile.GetPolicies()
    local db = DB()
    return db and db.items or {}
end

function Stockpile.EffectiveCap(policy, historical, market)
    local mode, cap = policy.priceMode or "fixed", policy.hardCap
    if not ValidPriceCap(cap) then return end
    if not cap or cap == 0 then cap = math.huge end
    if mode == "fixed" then return cap end
    local reference = mode == "market" and market or mode == "historical" and historical
        or mode == "manual" and policy.manualReference
    if type(reference) ~= "number" or reference < 0 or reference >= math.huge then return end
    local desired = math.floor(reference * (100 - (policy.belowPercent or 0)) / 100)
    return math.min(cap, desired)
end

local function ActiveCraftFill(itemID, identity)
    local orders = FC.NetworkOrders
    return orders and orders.GetStockpileCraftFill and orders.GetStockpileCraftFill(itemID, identity)
end

local function HasActiveFill(policy)
    if not policy then return false end
    local identity = PolicyIdentity(policy)
    if ActiveCraftFill(policy.itemID, identity) then return true end
    local orders = FC.NetworkOrders
    return orders and orders.HasActiveStockpilePurchaseDelivery
        and orders.HasActiveStockpilePurchaseDelivery(policy.itemID, identity) or false
end

local function OpenDemand(itemID, excluded)
    if HasActiveFill(Stockpile.GetPolicy(itemID)) then return true end
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if job ~= excluded then
            for _, requirement in ipairs(job.requirements or {}) do
                if requirement.itemID == itemID and requirement.kind == "auction" then return true end
            end
            if job.rootItemID == itemID and job.goal and job.goal.finishedPurchase then return true end
        end
    end
    return false
end

function Stockpile.GetPurchasePolicyKey(job, itemID)
    local key = job.goal and job.goal.finishedPurchase
    if type(key) ~= "string" then return end
    local policyItemID = tonumber(key:match("^stockpile/([1-9]%d*)/[1-9]%d*$"))
    if policyItemID and (itemID == nil or policyItemID == itemID) then return key, policyItemID end
end

function Stockpile.GetUnconfirmedAuctionPurchase(job)
    local action = job and job.acquisition
    if not action or action.kind ~= "auction" or action.status ~= "uncertain"
        or not FC.state or job.characterKey ~= FC.state.characterKey then return end
    local requirement = job.requirements and job.requirements[action.index]
    if requirement and Whole(requirement.itemID, 1)
        and Stockpile.GetPurchasePolicyKey(job, requirement.itemID) then return action, requirement end
end

function Stockpile.GetActiveAuctionPurchaseRequirement(job)
    if not job or not FC.state or job.characterKey ~= FC.state.characterKey
        or job.status ~= "queued" and job.status ~= "running" or FC.Queue.IsClearing(job)
        or not job.goal or job.goal.stockpileVendorOffer then return end
    local requirement = job.requirements and #job.requirements == 1 and job.requirements[1]
    if requirement and requirement.kind == "auction" and Whole(requirement.itemID, 1)
        and Stockpile.GetPurchasePolicyKey(job, requirement.itemID)
        and FC.Queue.AcquisitionRemaining(job, requirement) > 0 then return requirement end
end

function Stockpile.ListUnconfirmedAuctionPurchases()
    local jobs = FC.Queue.GetAcquisitionJobs and FC.Queue.GetAcquisitionJobs() or {}
    local recoveries = {}
    for _, job in ipairs(jobs) do
        local action, requirement = Stockpile.GetUnconfirmedAuctionPurchase(job)
        if action then recoveries[#recoveries + 1] = {job = job, action = action, requirement = requirement} end
    end
    return recoveries
end

function Stockpile.RecordPurchase(job, quantity, copper)
    local _, itemID = Stockpile.GetPurchasePolicyKey(job, job.rootItemID)
    if not itemID then return end
    local spent = session[itemID]
    if not spent then
        spent = { quantity = 0, copper = 0 }
        session[itemID] = spent
    end
    spent.quantity = spent.quantity + quantity
    spent.copper = spent.copper + copper
end

function Stockpile.MatchesPurchase(job, itemID, identity)
    if not Stockpile.GetPurchasePolicyKey(job, itemID) then return false end
    if job.goal.stockpileAwaitingQuote then
        local requirement = job.requirements[1]
        return requirement and Flux.AcquisitionCosts.GetIdentity(requirement.itemLink) == identity
    end
    local offer = job.goal.stockpileListing or job.goal.stockpileVendorOffer
    if offer then return Flux.AcquisitionCosts.GetIdentity(offer.itemLink) == identity end
    -- A Stockpile purchase without a listing was approved through the commodity path.
    if identity == "item:" .. itemID then return true end
    local info = Flux.Item and Flux.Item.GetInfo
    return info and Flux.AcquisitionCosts.GetIdentity(select(2, info(itemID))) == identity
end

local function VendorCommitment(queue, job, req, action)
    local pending = action and action.kind == "vendor" and (action.status == "issued" or action.status == "uncertain")
    local units = pending and math.max(0, action.quantity - (action.credited or 0)) or 0
    local copper = pending and (action.totalCopper or 0) or 0
    if not queue.IsClearing(job) and job.status ~= "invalidated" and job.status ~= "complete"
        and job.status ~= "cancelled" and job.status ~= "replaced" then
        local awaitingDispatch = math.min(req.quantity - (req.vendorIssuedUnits or 0), (req.remaining or req.quantity) - units)
        if awaitingDispatch > 0 then
            units = units + awaitingDispatch
            copper = copper + math.max(0, (req.maxTotalPrice or 0) - (req.vendorIssuedCopper or 0))
        end
    end
    return units, copper
end

local function OutstandingPurchases(itemID, checkoutJobID, identity)
    local queue = FC.Queue
    local quantity, copper, matchingQuantity = 0, 0, 0
    local key = "^stockpile/" .. itemID .. "/%d+$"
    for _, job in ipairs(queue.GetAcquisitionJobs()) do
        local request = job.goal and job.goal.finishedPurchase
        if job.id ~= checkoutJobID and type(request) == "string" and request:match(key) then
            local action = job.acquisition
            local req = job.requirements[action and action.index or 1]
            if req and req.kind == "auction" then
                local approved = action and action.authorized
                local approvedQuantity = approved and approved.quantity or 0
                local outstanding = approvedQuantity
                if approved then copper = copper + approved.totalCopper end
                if not queue.IsClearing(job) and job.status ~= "invalidated"
                    and job.status ~= "complete" and job.status ~= "cancelled" and job.status ~= "replaced"
                    and not req.auctionNeedsReplan then
                    local units = math.max(0, queue.PurchaseRemaining(job, req, 1) - (req.auctionAwaiting or 0))
                    local budget = math.max(0, (req.maxTotalPrice or 0) - (req.auctionSpent or 0))
                    outstanding = math.max(outstanding, units)
                    if units > 0 then copper = copper + math.max(0, budget - (approved and approved.totalCopper or 0)) end
                end
                quantity = quantity + outstanding
                if Stockpile.MatchesPurchase(job, itemID, identity) then matchingQuantity = matchingQuantity + outstanding end
            elseif req and req.kind == "vendor" and job.goal.stockpileVendorOffer then
                local units, budget = VendorCommitment(queue, job, req, action)
                quantity, copper = quantity + units, copper + budget
                if Stockpile.MatchesPurchase(job, itemID, identity) then matchingQuantity = matchingQuantity + units end
            end
        end
    end
    return quantity, copper, matchingQuantity
end

function Stockpile.GetFacts(policy, snapshot, checkoutJobID, stockOnly, panelDetails)
    local owner = Flux and Flux.AccountInventory
    local costs = Flux and Flux.AcquisitionCosts
    if not owner or not costs then return end
    snapshot = snapshot or owner.Snapshot()
    local itemKey = "item:" .. policy.itemID
    local exact = PolicyIdentity(policy)
    local known, mailStorage, ordinary, purchased, transit, uncertain = 0, 0, 0, 0, 0, 0
    local storedByOwner, currentMail, currentPending = {}, 0, 0
    local sample, location, locationRank, physical, mailbox = nil, nil, nil, {}, {}
    local costRows = owner.GetObservedCostSummary and {}
    local rows = stockOnly and snapshot.stockRows and snapshot.stockRows[policy.itemID] or snapshot.items
    local function rememberLocation(row)
        if not stockOnly then return end
        local rank = policy.destination and row.owner == policy.destination and 2 or 1
        if not location or rank > locationRank or rank == locationRank and row.quantity > location.quantity then
            location, locationRank = row, rank
        end
    end
    for _, row in ipairs(rows) do
        if row.itemID == policy.itemID then
            local isPhysical = row.source == "bags" or row.source == "bank" or row.source == "warband"
            local isIncoming = row.source == "mail" or row.source == "incoming" or row.source == "transit"
            if costRows and row.identity == exact and (isPhysical or row.source == "storage" or isIncoming and not stockOnly) then
                costRows[#costRows + 1] = row
            end
            if (isPhysical or isIncoming or row.source == "storage") and row.identity ~= exact then
                if exact == itemKey or row.identity == itemKey or not row.identity then
                    uncertain = uncertain + row.quantity
                end
            elseif isPhysical then
                known = known + row.quantity
                physical[#physical + 1] = row
                rememberLocation(row)
                if not stockOnly and row.owner then
                    storedByOwner[row.owner] = (storedByOwner[row.owner] or 0) + row.quantity
                end
                sample = sample or row
            elseif row.source == "storage" then
                -- The shared inventory already separates storage parcels
                -- from ordinary mail and gives each stack to one source.
                mailStorage = mailStorage + row.quantity
                mailbox[#mailbox + 1] = row
                rememberLocation(row)
                if not stockOnly and row.owner then
                    storedByOwner[row.owner] = (storedByOwner[row.owner] or 0) + row.quantity
                end
                sample = sample or row
            elseif row.source == "mail" then
                ordinary = ordinary + row.quantity
                if snapshot.currentOwner and row.owner == snapshot.currentOwner then currentMail = currentMail + row.quantity end
                if policy.countIncoming then mailbox[#mailbox + 1] = row end
            elseif row.source == "incoming" then
                purchased = purchased + row.quantity
                if snapshot.currentOwner and row.owner == snapshot.currentOwner then currentPending = currentPending + row.quantity end
            elseif row.source == "transit" then
                transit = transit + row.quantity
            end
        end
    end
    local item = {itemID = policy.itemID, identity = exact, link = policy.link}
    local costGroup = costRows and {item = item, stacks = costRows}
    local lifetime
    if not stockOnly or not costRows then
        local read = costs.GetStockSummary or costs.GetSummary
        lifetime = read(exact)
    end
    local summary
    if costGroup then
        local owners = {}
        for _, character in ipairs(snapshot.characters) do owners[character.id] = character end
        summary = owner.GetObservedCostSummary(costGroup, owners)
    else
        summary = lifetime
    end
    local stats = session[policy.itemID] or {}
    local reserved, available, availabilityKnown = 0, known, true
    if known > 0 then
        if owner.GetItemDetails then
            local details = owner.GetItemDetails(snapshot, {item = item, stacks = physical}, nil, false)
            -- Replenish confirmed holds only. A hold on another variant may
            -- reduce free supply, but does not prove that more stock is needed.
            reserved = details.reservedMin or 0
            available = details.availableMin or 0
            availabilityKnown = details.availableMin ~= nil
        else
            local holds = FC.NetworkOrders and FC.NetworkOrders.GetCarriedSupplyHolds
                and FC.NetworkOrders.GetCarriedSupplyHolds()
            reserved = math.min(known, holds and holds[tostring(policy.itemID)] or 0)
            available = known - reserved
        end
    end
    available = math.max(0, available - (policy.minimumReserve or 0))
    if #mailbox > 0 and owner.GetItemDetails then
        local details = owner.GetItemDetails(snapshot, {item = item, stacks = mailbox}, nil, false)
        reserved = reserved + (details.reservedMin or 0)
    end
    if stockOnly then
        return {physical = known, mailStorage = mailStorage, reserved = reserved,
            available = policy.allowCrafting ~= false and available or 0,
            availabilityKnown = availabilityKnown or policy.allowCrafting == false, historical = summary, location = location}
    end
    local getPaid = FC.Logistics.GetStockpilePaidReceipts
    if getPaid then
        local paid, mailed, observed, unseenExact = getPaid(policy.itemID, exact)
        local inOrdinary = math.min(currentMail, mailed, paid)
        -- Exact listings can have a matching predicted link before the native
        -- inbox exposes that attachment to the exact receipt matcher.
        local pendingCoverage = math.max(0, observed - mailed) + (unseenExact or 0)
        local inPending = math.min(currentPending, pendingCoverage, paid - inOrdinary)
        ordinary = ordinary - inOrdinary
        purchased = purchased + paid - inPending
    end
    local incoming = ordinary + purchased + transit
    local reservedQuantity, reservedCopper, pendingAcquisition = OutstandingPurchases(policy.itemID, checkoutJobID, exact)
    -- Unfulfilled approvals have not reached any of the inventory sources yet.
    local units = known + mailStorage + (policy.countIncoming and (incoming + pendingAcquisition) or 0)
        - (policy.countReserved and 0 or reserved)
    local pendingCraft = ActiveCraftFill(policy.itemID, exact)
    local craftUnits = pendingCraft and pendingCraft.outstanding or 0
    local need = math.max(0, policy.target - units - craftUnits)
    local sessionQuantity = (stats.quantity or 0) + reservedQuantity + craftUnits
    local sessionCopper = (stats.copper or 0) + reservedCopper
    if policy.sessionQuantity then need = math.min(need, math.max(0, policy.sessionQuantity - sessionQuantity)) end
    local budget = policy.sessionCopper and math.max(0, policy.sessionCopper - sessionCopper)
    if policy.budget then
        -- Keep a paid shipment in the budget while waiting for its inventory observation.
        local attributed
        if costGroup and owner.GetReachableCostSummary then
            attributed = owner.GetReachableCostSummary(snapshot, costGroup)
        else
            attributed = lifetime
        end
        local remaining = math.max(0, policy.budget - (attributed and attributed.remainingCopper or 0) - reservedCopper)
        budget = math.min(budget or remaining, remaining)
    end
    local destination, reason
    if owner.GetAssignedStorageDestination then
        destination, reason = owner.GetAssignedStorageDestination(item, policy)
    elseif policy.destination then
        for _, character in ipairs(snapshot.characters) do
            if character.id == policy.destination then destination = character; reason = "item"; break end
        end
    elseif sample then
        destination, reason = owner.GetStorageDestination(sample)
    end
    local craftMin, craftMax
    if panelDetails and owner.GetCraftCommitment then
        local observed = {}
        for _, row in ipairs(physical) do observed[#observed + 1] = row end
        for _, row in ipairs(mailbox) do observed[#observed + 1] = row end
        craftMin, craftMax = owner.GetCraftCommitment(snapshot, {item = item, stacks = observed})
    end
    local readTransfer = panelDetails and owner.GetTransferableCarriedQuantity
    local canCheckTransfer = type(readTransfer) == "function"
    local transferable
    if canCheckTransfer then transferable = readTransfer(snapshot, {item = item, stacks = physical}) end
    return { physical = known, mailStorage = mailStorage, incoming = incoming, pendingAcquisition = pendingAcquisition,
        transferShown = canCheckTransfer, transferable = transferable, craftMin = craftMin, craftMax = craftMax,
        ordinaryMail = ordinary, purchased = purchased, transit = transit,
        stored = destination and (storedByOwner[destination.id] or 0) or 0, reserved = reserved,
        available = available, availabilityKnown = availabilityKnown, uncertain = uncertain,
        need = need, budget = budget, historical = summary, pendingCraft = pendingCraft,
        lifetime = lifetime, destination = destination, reason = reason }
end

function Stockpile.GetMaterialTooltip(node, policy, snapshot)
    local facts = Stockpile.GetFacts(policy, snapshot, nil, true)
    local labels = FC.L.materialStockpile
    if not facts or not labels then return end
    local lines = {}
    if Whole(node.required, 1) then lines[#lines + 1] = labels.required:format(node.required) end
    lines[#lines + 1] = labels.stock:format(facts.physical + facts.mailStorage)
    lines[#lines + 1] = labels.reserved:format(facts.reserved)
    if (policy.minimumReserve or 0) > 0 then lines[#lines + 1] = labels.reserve:format(policy.minimumReserve) end
    lines[#lines + 1] = labels.available:format(facts.availabilityKnown and tostring(facts.available) or FC.L.unknown)
    local logistics = FC.Logistics
    local market
    if logistics and logistics.GetObservedAuctionBook then
        local book = logistics.GetObservedAuctionBook(policy.itemID)
        if book and book.complete and book.commodity and logistics.GetObservedAuctionPrice then
            local quote = logistics.GetObservedAuctionPrice(policy.itemID, 1)
            market = quote and quote.complete and quote.totalCopper
        elseif book and book.complete and not book.commodity then
            local _, price = ListingOffers(policy, logistics.GetObservedAuctionBook(policy.itemID, true))
            market = price
        end
    end
    market = market or QualifiedMarketPrice(policy, true)
    local copper = FC.Pricing.FormatCopper
    lines[#lines + 1] = labels.market:format(market and copper(market) or FC.L.unknown)
    local history = facts.historical
    local historical = history and history.unitCopper
    lines[#lines + 1] = FC.L.displayCostBasis.historicalUnit:format(historical and copper(historical) or FC.L.unknown)
    if history then
        local known = history.known or 0
        lines[#lines + 1] = labels.coverage:format(known, known + (history.unknown or 0))
    end
    local location = facts.location
    if location then
        local source = location.source == "storage" and labels.mailStorage or FC.L.network.locations[location.source]
        if source then
            local owner = location.character
            if not owner then
                for _, character in ipairs(snapshot and snapshot.characters or {}) do
                    if character.id == location.owner then owner = character.name; break end
                end
            end
            lines[#lines + 1] = owner and labels.location:format(owner, source) or labels.shared:format(source)
        end
        local at = location.observedAt
        if date and type(at) == "number" and at >= 1000000000 and at < 3000000000 then
            lines[#lines + 1] = labels.observed:format(date("%x %H:%M", at))
        end
    end
    return table.concat(lines, "\n")
end

local function AuctionOpportunity(policy, facts)
    local logistics = FC.Logistics
    local book = LiveAuctionBook(policy.itemID)
    if not book or not book.complete then return end
    local money = GetMoney and GetMoney()
    if issecretvalue and issecretvalue(money) or type(money) ~= "number" or money < 1 or money % 1 ~= 0 then return end
    local budget = math.min(money, facts.budget or money)
    local history = facts.historical and facts.historical.unitCopper
    if not book.commodity then
        local listings, observed = ListingOffers(policy, LiveAuctionBook(policy.itemID, true))
        local reference, referenceSource = MarketReference(policy, observed, true)
        local cap = Stockpile.EffectiveCap(policy, history, reference)
        if not cap or cap < 1 then return end
        local best
        for _, lot in ipairs(listings) do
            if lot.quantity <= facts.need and lot.total <= lot.quantity * cap and lot.total <= budget
                and (not best or lot.total * best.quantity < best.total * lot.quantity) then best = lot end
        end
        if best then
            return { quantity = best.quantity, total = best.total, unitPrice = best.total / best.quantity,
                cap = cap < math.huge and cap or nil, revision = policy.revision, commodity = false, listing = best,
                reference = reference, referenceSource = referenceSource }
        end
        return
    end
    local first = logistics.GetObservedAuctionPrice(policy.itemID, 1)
    local reference, referenceSource = MarketReference(policy, first and first.complete and first.totalCopper)
    local cap = Stockpile.EffectiveCap(policy, history, reference)
    if not cap or cap < 1 then return end
    local unitLimit = cap < math.huge and cap or nil
    local costAt = FC.Planner.PrepareDirectCost({}, policy.itemID, { [policy.itemID] = book }, { maxUnitPrice = unitLimit })
    if not costAt then return end
    local total, units, evidence = costAt(facts.need)
    if not total and evidence and evidence.available and evidence.available > 0 then
        total, units, evidence = costAt(math.min(facts.need, evidence.available))
    end
    if not total or not units or units < 1 or units > facts.need or total > units * cap
        or not evidence or not evidence.complete then return end
    if total > budget then
        local low, high = 1, units - 1
        total, units = nil, nil
        while low <= high do
            local middle = math.floor((low + high) / 2)
            local quote, quantity, completion = costAt(middle)
            if quote and quote <= budget and quantity == middle and completion and completion.complete then
                total, units, low = quote, middle, middle + 1
            else
                high = middle - 1
            end
        end
        if not total then return end
    end
    return { quantity = units, total = total, unitPrice = total / units, cap = unitLimit,
        revision = policy.revision, commodity = true, reference = reference, referenceSource = referenceSource }
end

local function VendorOpportunity(policy, facts)
    local owner = Flux and Flux.RestockPolicy
    if not owner or not owner.GetAcquisitions or not FC.Logistics.QueueFinishedVendorPurchase then return end
    local cap, reference, referenceSource = VendorCap(policy, facts)
    if cap == nil then return end
    local money = GetMoney and GetMoney()
    if issecretvalue and issecretvalue(money) or type(money) ~= "number" or money < 0 or money % 1 ~= 0 then return end
    local budget = math.min(money, facts.budget or money)
    local best
    for _, offer in ipairs(owner.GetAcquisitions(policy.itemID, FC.state.characterKey) or {}) do
        if VendorOfferMatchesPolicy(offer, policy) and offer.bundlePrice / offer.bundleSize <= cap then
            local maximum = math.min(facts.need, offer.maxPurchaseUnits or facts.need)
            local fitting = PurchaseCapacity(policy, maximum, offer)
            local quantity = fitting and FC.Pricing.VendorAffordableQuantity(offer, math.min(maximum, fitting), budget)
            if quantity and quantity > 0 then
                local total = FC.Pricing.VendorCost(offer, quantity)
                if Whole(total, 0) and total <= quantity * cap and (not best or total * best.quantity < best.total * quantity
                    or total * best.quantity == best.total * quantity and quantity > best.quantity) then
                    best = {vendorOffer = offer, quantity = quantity, total = total, unitPrice = total / quantity,
                        cap = cap < math.huge and cap or nil,
                        revision = policy.revision, reference = reference, referenceSource = referenceSource}
                end
            end
        end
    end
    return best
end

function Stockpile.GetOpportunity(policy, facts)
    if not policy or not policy.enabled or not ValidPriceCap(policy.hardCap) then return end
    facts = facts or Stockpile.GetFacts(policy)
    if not facts or facts.need < 1 then return end
    local source = policy.acquisitionSource or "auction"
    local vendor = source ~= "auction" and VendorOpportunity(policy, facts)
    local auction = source ~= "vendor" and AuctionOpportunity(policy, facts)
    local offer = auction
    if vendor and (not auction or vendor.total * auction.quantity <= auction.total * vendor.quantity) then offer = vendor end
    if offer then
        offer.priceRevision = policy.priceRevision or 0
        return offer
    end
end

local function PurchaseRequirement(job)
    if not job or job.characterKey ~= FC.state.characterKey
        or job.status ~= "queued" and job.status ~= "paused" or FC.Queue.IsClearing(job)
        or job.acquisition then return end
    return job.requirements and #job.requirements == 1 and job.requirements[1]
end

local function UnsubmittedPurchase(job)
    local requirement = PurchaseRequirement(job)
    if not requirement or job.lastAcquisition then return end
    local route = job.goal and job.goal.stockpileRoute
    if not (route and (route.orderID or (route.received or 0) > 0))
        and (requirement.auctionAwaiting or 0) == 0 and (requirement.auctionSpent or 0) == 0
        and (requirement.vendorIssuedUnits or 0) == 0 and (requirement.vendorIssuedCopper or 0) == 0
        and (requirement.credited or 0) == 0 then return requirement end
end

local function RefreshPurchasePolicy(job, requirement, reviewCommodity)
    local queue = FC.Queue
    if not (requirement and queue and queue.GetJob and queue.GetJob(job.id) == job and FC.state.ready) then return end
    local key = Stockpile.GetPurchasePolicyKey(job, job.rootItemID)
    local policy = PolicyForPurchaseKey(key)
    if not (requirement and requirement.kind == "auction" and Whole(requirement.quantity, 1)
        and policy and requirement.itemID == policy.itemID and not policy.manualOnly
        and policy.acquisitionSource ~= "vendor"
        and (not policy.buyer or policy.buyer == job.characterKey)) then return end
    local identity = PolicyIdentity(policy)
    local commodity = reviewCommodity and policy.priceMode == "fixed"
        and not job.goal.stockpileAwaitingQuote
        and not job.goal.stockpileListing and not job.goal.stockpileVendorOffer
    if commodity then
        -- Saved commodity orders have no exact listing. Use their approved item
        -- ID even when client links are decorated. Native review requires a
        -- commodity result and refuses legacy or individual listings.
        if tonumber(identity:match("^item:(%d+)")) ~= policy.itemID then return end
    elseif not Stockpile.MatchesPurchase(job, policy.itemID, identity) then return end
    if OpenDemand(policy.itemID, job) then return end
    return policy, PolicyLink(policy) or ("item:" .. policy.itemID), commodity
end

function Stockpile.CanRefreshPurchase(job)
    local policy, link = RefreshPurchasePolicy(job, UnsubmittedPurchase(job))
    return policy, link
end

function Stockpile.CanRefreshCommodityPurchase(job)
    local requirement = PurchaseRequirement(job)
    local policy, link, commodity = RefreshPurchasePolicy(job, requirement, true)
    if not commodity or job.auctionReceiptsReleased or (requirement.vendorIssuedUnits or 0) ~= 0
        or (requirement.vendorIssuedCopper or 0) ~= 0 then return end
    local route = job.goal.stockpileRoute
    if route and route.orderID then return end

    local remaining = FC.Queue.PurchaseRemaining(job, requirement, 1)
    local awaiting, spent = requirement.auctionAwaiting or 0, requirement.auctionSpent or 0
    if not Whole(remaining, 1) or remaining > requirement.quantity
        or not Whole(awaiting, 0) or awaiting >= remaining
        or type(spent) ~= "number" or spent < 0 or spent % 1 ~= 0 then return end
    local receipt = job.lastAcquisition
    if receipt and (receipt.kind ~= "auction" or receipt.index ~= 1
        or receipt.status ~= "confirmed" and receipt.status ~= "failed"
            and receipt.stockpileReviewedNotPurchased ~= true) then return end
    if awaiting > 0 and spent == 0 or spent > 0 and not receipt then return end
    -- Confirmed counters retain earlier paid units even when the most recent
    -- attempt failed or was explicitly reviewed as not purchased.
    return policy, link, remaining - awaiting
end

function Stockpile.GetCommodityPurchaseTerms(job)
    local policy, _, remaining = Stockpile.CanRefreshCommodityPurchase(job)
    if not policy then return end
    local status = FC.InventoryAdapter.GetStatus()
    if not status or not status.reliable then return end

    local money = GetMoney and GetMoney()
    if issecretvalue and issecretvalue(money) or type(money) ~= "number" or money < 1 or money % 1 ~= 0 then return end
    local facts = Stockpile.GetFacts(policy, nil, job.id)
    if not facts then return end
    local budget = math.min(money, facts.budget or money)
    local quantity = math.min(facts.need, remaining, budget)
    if not Whole(quantity, 1) then return end
    local fitting = PurchaseCapacity(policy, quantity)
    if not fitting then return end
    quantity = math.min(quantity, fitting)
    if not Whole(quantity, 1) then return end
    local cap = Whole(policy.hardCap, 1) and policy.hardCap
    return {quantity = quantity, maxUnitPrice = cap or budget, maxTotalPrice = cap and math.min(budget, quantity * cap) or budget}
end

function Stockpile.GetReplacementPurchaseOffer(job)
    local policy = Stockpile.CanRefreshPurchase(job)
    if not policy then return end
    local status = FC.InventoryAdapter.GetStatus()
    if not status or not status.reliable then return end
    local facts = Stockpile.GetFacts(policy, nil, job.id)
    if not facts then return end
    facts.need = math.min(facts.need, job.requirements[1].quantity)
    if facts.need < 1 then return end
    local offer = AuctionOpportunity(policy, facts)
    local money = GetMoney and GetMoney()
    if not offer or issecretvalue and issecretvalue(money) or type(money) ~= "number"
        or offer.total > money or not CanFitPurchase(policy, offer.quantity, offer.listing) then return end
    if offer.commodity then
        local budget = math.min(facts.budget or money, money)
        offer.maxUnitPrice = offer.cap or budget
        offer.maxTotalPrice = offer.cap and math.min(offer.quantity * offer.cap, budget) or budget
    end
    offer.priceRevision = policy.priceRevision or 0
    return offer
end

function Stockpile.QueuePurchase(policy, shown)
    if not policy or not shown or not FC.state.ready or policy.manualOnly
        or Stockpile.GetPolicy(policy.itemID) ~= policy or OpenDemand(policy.itemID) then return false end
    if policy.buyer and FC.state.characterKey ~= policy.buyer then return false end
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable then return false end
    local current = Stockpile.GetOpportunity(policy)
    if not current or current.revision ~= shown.revision or current.priceRevision ~= (shown.priceRevision or 0)
        or current.quantity ~= shown.quantity
        or current.total ~= shown.total or current.cap ~= shown.cap or current.commodity ~= shown.commodity
        or current.reference ~= shown.reference or current.referenceSource ~= shown.referenceSource
        or (current.vendorOffer ~= nil) ~= (shown.vendorOffer ~= nil)
        or current.vendorOffer and not SameVendorTerms(current.vendorOffer, shown.vendorOffer)
        or current.listing and not FC.Logistics.IsSameAuctionListing(current.listing, shown.listing) then return false end
    local offer = current.vendorOffer or current.listing
    if not GetMoney or current.total > GetMoney() or not CanFitPurchase(policy, current.quantity, offer) then return false end
    local key = ("stockpile/%d/%d"):format(policy.itemID, policy.revision)
    local queuePurchase = current.vendorOffer and FC.Logistics.QueueFinishedVendorPurchase or FC.Logistics.QueueFinishedPurchase
    local job, _, created = queuePurchase(policy.itemID, current.quantity, PolicyLink(policy), current.total, key, offer)
    return job ~= nil and created == true, job
end

local function FillMaterialCosts(supply)
    local purchases, total, known = {}, 0, true
    local function collect(requirements)
        for _, requirement in ipairs(requirements or {}) do
            purchases[#purchases + 1] = requirement
            if Whole(requirement.maxTotalPrice, 0) then total = total + requirement.maxTotalPrice
            else known = false end
        end
    end
    local function visit(routes)
        for _, route in ipairs(routes) do
            collect(route.purchases)
            visit(route.dependencies or {})
        end
    end
    collect(supply.purchases)
    visit(supply.routes)
    return purchases, known and total or nil
end

function Stockpile.GetCraftFill(policy)
    local orders, network, crafting = FC.NetworkOrders, FC.Network, FC.NetworkCrafting
    local inventory, costs = FC.NetworkInventory, Flux and Flux.AcquisitionCosts
    if not (policy and policy.enabled and FC.state.ready and orders and orders.RequestCraft and network and network.Snapshot
        and network.Crafters and crafting and crafting.PlanRequestSupply and inventory and costs and costs.GetIdentity) then
        return nil, "no-recipe"
    end
    if HasActiveFill(policy) then return nil, "pending" end
    local identity = PolicyIdentity(policy)
    local data = network.Snapshot()
    local item = data and data.byItem[policy.itemID]
    local exact = {}
    for _, recipe in ipairs(item and item.recipes or {}) do
        if costs.GetIdentity(recipe.outputLink) == identity then exact[#exact + 1] = recipe end
    end
    if #exact == 0 then return nil, "no-recipe" end
    local facts = Stockpile.GetFacts(policy)
    if not facts or not Whole(facts.need, 1) then return nil, "target-met" end
    if OpenDemand(policy.itemID) then return nil, "pending" end
    local destination = facts.destination
    local active = data.activeCharacter
    local find = inventory.GetActorByProviderKey
    local owner = destination and (find and find(destination.key) or data.byCharacter[destination.key])
    if not (owner and active and orders.SameWorld(active, owner) and not owner.stockUnverified and not owner.hidden) then
        return nil, "destination"
    end

    local recipes = {}
    local at = GetServerTime and GetServerTime() or type(time) == "function" and time()
    local craftOutput = FC.CraftOutput
    for _, recipe in ipairs(exact) do
        local crafter = data.byCharacter[recipe.characterKey]
        local remote = crafter and crafter.key ~= owner.key
        if crafter and orders.SameWorld(crafter, owner) and not crafter.hidden and not crafter.stockUnverified
            and (not remote or type(crafter.mailRecipient) == "string" and crafter.mailRecipient ~= ""
                and type(owner.mailRecipient) == "string" and owner.mailRecipient ~= ""
                and network.CanRequestItem(policy.itemID, nil, true) == true)
            and recipe.completeness == "complete" and not recipe.stale and not recipe.nativePreview
            and (not recipe.cooldownUntil or at and recipe.cooldownUntil <= at) and not recipe.cooldownLimited
            and Whole(recipe.yield, 1)
            and not (craftOutput and craftOutput.HasVariableYield and craftOutput.HasVariableYield(recipe)) then
            recipes[#recipes + 1] = recipe
        end
    end
    if #recipes == 0 then return nil, "unavailable" end

    local quantity = math.min(facts.need, crafting.MaxQuantity or 10000)
    local candidates = network.Crafters(data, {itemID = policy.itemID, recipes = recipes}, quantity, owner.key,
        at, owner.key, orders.GetSupplyReservations(), false, {localPickups = true})
    if crafting.Rank then crafting.Rank(candidates, active) end
    local maxSpend = Whole(policy.hardCap, 1) and policy.hardCap * quantity or nil
    if facts.budget then maxSpend = math.min(maxSpend or facts.budget, facts.budget) end
    local reason = "unavailable"
    for _, route in ipairs(candidates) do
        local recipe, crafter = route.recipe, route.actor
        local routes, _, choices, purchases, owned = crafting.PlanRequestSupply(
            policy.itemID, recipe.recipeId, crafter.key, quantity, nil, true)
        if routes then
            local supply = {routes = routes, choices = choices, purchases = purchases, owned = owned}
            local materials, copper = FillMaterialCosts(supply)
            if not maxSpend or copper and copper <= maxSpend then
                return {itemID = policy.itemID, policyKey = ("stockpile/%d/%d"):format(policy.itemID, policy.revision),
                    priceRevision = policy.priceRevision or 0, identity = identity, link = PolicyLink(policy),
                    quantity = quantity, recipeId = recipe.recipeId,
                    crafterKey = crafter.key, crafter = crafter.name, destinationKey = owner.key, destination = owner.name,
                    materials = materials, copper = copper, maxSpend = maxSpend, supply = supply}
            end
            reason = "budget"
        end
    end
    return nil, reason
end

local function SameFillValue(first, second)
    if type(first) ~= "table" or type(second) ~= "table" then return first == second end
    for key, value in pairs(first) do
        if not SameFillValue(value, second[key]) then return false end
    end
    for key in pairs(second) do if first[key] == nil then return false end end
    return true
end

local authorizedCraftFill
function Stockpile.ValidateCraftFill(fill, itemID, recipeId, crafterKey, quantity)
    return type(fill) == "table" and fill == authorizedCraftFill and fill.itemID == itemID and fill.recipeId == recipeId
        and fill.crafterKey == crafterKey and fill.quantity == quantity
end

function Stockpile.QueueCraftFill(policy, reviewed)
    if authorizedCraftFill or not policy or not reviewed or Stockpile.GetPolicy(policy.itemID) ~= policy then return end
    local fill = Stockpile.GetCraftFill(policy)
    if not fill or not SameFillValue(fill, reviewed) then return nil, "changed" end
    authorizedCraftFill = fill
    local ok, order, reason = pcall(FC.NetworkOrders.RequestCraft,
        fill.itemID, fill.recipeId, fill.crafterKey, fill.quantity, {bonusPolicy = "minimum", stockpileFill = fill})
    authorizedCraftFill = nil
    if not ok then error(order, 0) end
    return order, reason
end

function Stockpile.QueueFill(policy, kind, reviewed)
    if not policy or not reviewed or Stockpile.GetPolicy(policy.itemID) ~= policy then return nil, "changed" end
    if kind == "craft" then return Stockpile.QueueCraftFill(policy, reviewed) end
    if kind == "purchase" then
        local accepted, job = Stockpile.QueuePurchase(policy, reviewed)
        if accepted then return job end
        return nil, "changed"
    end
    return nil, "invalid-request"
end

function Stockpile.QueueDeferredPurchase(policy)
    if not policy or not policy.enabled or policy.manualOnly or policy.acquisitionSource == "vendor"
        or not ValidPriceCap(policy.hardCap) or not FC.state.ready or not FC.state.characterKey
        or policy.buyer and policy.buyer ~= FC.state.characterKey then return nil, "unavailable" end
    local queue = FC.Queue
    local actor, itemID = FC.state.characterKey, policy.itemID
    local function preview()
        if FC.state.characterKey ~= actor or Stockpile.GetPolicy(itemID) ~= policy then return nil, "unavailable" end
        if OpenDemand(itemID) then return nil, "pending" end
        local link = PolicyLink(policy) or ("item:" .. itemID)
        if not FC.Network or FC.Network.CanAuctionItem(itemID, link) ~= true then return nil, "unavailable" end
        local facts = Stockpile.GetFacts(policy)
        if not facts or not Whole(facts.need, 1) then return nil, "target-met" end
        local key = ("stockpile/%d/%d"):format(itemID, policy.revision)
        return {
            status = "sourcing", rootItemID = itemID,
            revision = ("%s/awaiting-quote/%d"):format(key, queue.GetRevision()),
            goal = {finishedPurchase = key, stockpileAwaitingQuote = true, quantity = facts.need, intent = "supply",
                destination = {actorKey = actor, locationKey = "bags"}, auctionOnly = {[itemID] = true}},
            summary = {requested = facts.need},
            requirements = {{kind = "auction", itemID = itemID, itemLink = link, quantity = facts.need}},
        }
    end
    return queue.AcceptCurrent(preview)
end

local bulkPlanning

local function OpenAuctionHouse()
    local auction = _G.AuctionHouseFrame
    if not auction or not auction:IsShown() then auction = _G.AuctionFrame end
    return auction and auction:IsShown() and auction or nil
end

local function FillPolicyOrder(first, second)
    local firstPriority, secondPriority = first.priority or 0, second.priority or 0
    if firstPriority ~= secondPriority then return firstPriority > secondPriority end
    return first.itemID < second.itemID
end

function Stockpile.QueueBulkFill(category, done)
    if bulkPlanning then return false, "busy" end
    if type(done) ~= "function" or category ~= nil and category ~= false
        and (type(category) ~= "string" or category == "") then return false, "invalid-request" end
    local actor = FC.state.ready and FC.state.characterKey
    if not actor then return false, "actor-unavailable" end
    local account = Flux and Flux.AccountInventory
    if not (account and account.Snapshot and Flux.AcquisitionCosts) then return false, "inventory-unavailable" end
    local candidates = {}
    for _, policy in pairs(Stockpile.GetPolicies()) do
        if policy.enabled and (category == nil or policy.category == category or category == false and not policy.category) then
            candidates[#candidates + 1] = policy
        end
    end
    table.sort(candidates, FillPolicyOrder)

    local owner = {}
    bulkPlanning = owner
    local result = {queued = 0, skipped = 0, crafts = 0, purchases = 0, auctionPurchases = 0, vendorPurchases = 0}
    local index, waiting, running = 0
    local logistics = FC.Logistics
    local after = C_Timer and C_Timer.After
    local function finish(reason)
        if bulkPlanning ~= owner then return end
        bulkPlanning = nil
        result.skipped = #candidates - result.queued
        result.stopped, result.reason = reason ~= nil, reason
        done(result)
    end
    local function current(policy)
        return FC.state.ready and FC.state.characterKey == actor
            and Stockpile.GetPolicy(policy.itemID) == policy and not policy.manualOnly and not OpenDemand(policy.itemID)
    end
    local function queue(policy, kind, reviewed)
        if not current(policy) or not Stockpile.QueueFill(policy, kind, reviewed) then return end
        result.queued = result.queued + 1
        if kind == "craft" then
            result.crafts = result.crafts + 1
        else
            result.purchases = result.purchases + 1
            if reviewed.vendorOffer then result.vendorPurchases = result.vendorPurchases + 1
            else result.auctionPurchases = result.auctionPurchases + 1 end
        end
    end
    local function advance()
        if running or bulkPlanning ~= owner then return end
        if not FC.state.ready or FC.state.characterKey ~= actor then finish("actor-unavailable"); return end
        running = true
        local stopAt = after and math.min(index + 8, #candidates) or #candidates
        while bulkPlanning == owner and not waiting and index < stopAt do
            if not FC.state.ready or FC.state.characterKey ~= actor then finish("actor-unavailable"); break end
            index = index + 1
            local policy = candidates[index]
            if current(policy) then
                local fill, reason = Stockpile.GetCraftFill(policy)
                if fill then
                    queue(policy, "craft", fill)
                elseif reason == "no-recipe" and ValidPriceCap(policy.hardCap)
                    and (not policy.buyer or policy.buyer == actor) then
                    local auction = OpenAuctionHouse()
                    local offer = Stockpile.GetOpportunity(policy)
                    if offer and (offer.vendorOffer or auction) then
                        queue(policy, "purchase", offer)
                    elseif not auction and Stockpile.QueueDeferredPurchase(policy) then
                        result.queued = result.queued + 1
                        result.purchases = result.purchases + 1
                        result.auctionPurchases = result.auctionPurchases + 1
                    elseif auction and policy.acquisitionSource ~= "vendor" and logistics.ScanFinishedPurchasePrice
                        and FC.Network and FC.Network.CanAuctionItem
                        and FC.Network.CanAuctionItem(policy.itemID, PolicyLink(policy)) == true then
                        local query = {}
                        waiting = query
                        local received, failure = logistics.ScanFinishedPurchasePrice(policy.itemID, PolicyLink(policy),
                            function(found, incomplete, why)
                                if bulkPlanning ~= owner or waiting ~= query then return end
                                waiting = nil
                                if why == "openAH" or why == "otherSearch" then finish(why); return end
                                if found and not incomplete and auction:IsShown() and current(policy) then
                                    local reviewed = Stockpile.GetOpportunity(policy)
                                    if reviewed then queue(policy, "purchase", reviewed) end
                                end
                                if not running then
                                    if after then after(0, advance) else advance() end
                                end
                            end, true)
                        if not received and waiting == query then
                            waiting = nil
                            if failure == "openAH" or failure == "otherSearch" or failure == "busy" then finish(failure) end
                        end
                    end
                end
            end
        end
        running = nil
        if bulkPlanning ~= owner or waiting then return end
        if index == #candidates then finish()
        elseif after then after(0, advance)
        else advance() end
    end
    advance()
    return true
end

function Stockpile.QueueAuctionReplenishment(done)
    if bulkPlanning then return false end
    local auction = OpenAuctionHouse()
    local logistics = FC.Logistics
    local account = Flux and Flux.AccountInventory
    if not auction or not auction:IsShown() or not account or not FC.state.ready then return false end
    local snapshot, candidates = account.Snapshot(), {}
    for _, policy in pairs(Stockpile.GetPolicies()) do
        if policy.enabled and not policy.manualOnly and ValidPriceCap(policy.hardCap) and policy.acquisitionSource ~= "vendor"
            and (not policy.buyer or policy.buyer == FC.state.characterKey) and not OpenDemand(policy.itemID)
            and FC.Network.CanAuctionItem(policy.itemID, PolicyLink(policy)) == true then
            local facts = Stockpile.GetFacts(policy, snapshot)
            if facts and facts.need > 0 then candidates[#candidates + 1] = policy end
        end
    end
    table.sort(candidates, FillPolicyOrder)

    local owner, index, queued = {}, 0, 0
    bulkPlanning = owner
    local function finish(stopped)
        if bulkPlanning ~= owner then return end
        bulkPlanning = nil
        done(queued, #candidates - queued, stopped)
    end
    local function advance()
        if bulkPlanning ~= owner then return end
        if not auction:IsShown() then finish(true); return end
        repeat
            index = index + 1
            local policy = candidates[index]
            if not policy then finish(); return end
            if Stockpile.GetPolicy(policy.itemID) == policy and not OpenDemand(policy.itemID) then
                local function observed(found, incomplete, failure)
                    if bulkPlanning ~= owner then return end
                    if failure == "openAH" or failure == "otherSearch" then
                        finish(true)
                        return
                    end
                    if found and not incomplete and auction:IsShown() and Stockpile.GetPolicy(policy.itemID) == policy then
                        local offer = Stockpile.GetOpportunity(policy)
                        if offer and not offer.vendorOffer and Stockpile.QueuePurchase(policy, offer) then queued = queued + 1 end
                    end
                    if C_Timer and C_Timer.After then C_Timer.After(0, advance) else advance() end
                end
                local started, reason = logistics.ScanFinishedPurchasePrice(policy.itemID, PolicyLink(policy), observed, true)
                if started then return end
                if reason then finish(true); return end
            end
        until false
    end
    advance()
    return true
end

function Stockpile.GetReplacementEstimate(policy, quantity)
    local logistics = FC.Logistics
    local book = logistics.GetObservedAuctionBook(policy.itemID)
    if not book or not book.complete then return end
    if book.commodity then
        local first = logistics.GetObservedAuctionPrice(policy.itemID, 1)
        local replacement = quantity > 0 and logistics.GetObservedAuctionPrice(policy.itemID, quantity)
        return first and first.complete and first.totalCopper or nil,
            replacement and replacement.complete and replacement.quantity == quantity and replacement.totalCopper or nil
    end
    local listings, unit = ListingOffers(policy, logistics.GetObservedAuctionBook(policy.itemID, true))
    if not unit then return end
    if quantity <= 0 then return unit end
    local market = {[policy.itemID] = {itemID = policy.itemID, commodity = false, complete = true, offers = listings}}
    local total, units, evidence = FC.Planner.DirectCost({}, policy.itemID, quantity, market)
    return unit, units == quantity and evidence and evidence.complete and total or nil
end

local L = {
    title = "Stockpile", target = "Account target", cap = "Maximum price per item",
    cardPrice = "Max per item",
    cardPriceHelp = "Valid amounts save as you type. Blank or zero means no maximum price.",
    noMaximum = "No maximum price",
    invalidPrice = "Enter a valid price. Silver and copper must be between 0 and 99.",
    priceUpdated = "Price saved.", priceUpdatedPrepared = "Price saved. Find a live offer to refresh the prepared purchase.",
    cancelPreparedPurchase = "Cancel prepared purchase", cancelPreparedPurchaseDone = "Purchase cancelled. Find a new offer to continue.",
    backToInventory = "Back to inventory",
    options = "Advanced", purchases = "Purchases", storage = "Storage and transfers", settings = "Settings",
    stockDetails = "Stock details", showDisabled = "Show disabled targets",
    preparePurchase = "Prepare purchase", buyPurchase = "Buy ×%d · %s",
    purchasePrepared = "Purchase prepared. Reopen this item's Purchases menu for the live quote.",
    purchaseStarted = "Purchase action started.", purchasePending = "Purchase pending or awaiting collection",
    itemActions = "Actions", itemNumber = "Item #%d", stockAmount = "%d / %d",
    accountStock = "%d in account bags, bank and Mail Storage",
    targetHelp = "Enter 0 to clear the target.", choosePolicy = "Click to edit the target. Drag to reorder the card.",
    editTarget = "Edit target", removeTarget = "Remove from Stockpile", restoreTarget = "Restore target",
    targetBusy = "Finish or cancel the pending Stockpile purchase before changing this target.",
    find = "Find live offer", findVendor = "Check merchant",
    dropUnverified = "Could not verify the item on the cursor.",
    idle = "Drop a bag item here to set an account target.",
    invalid = "Check the item and target quantity.",
    stock = "%d in bags or bank · %d reserved · %d to target",
    craftCommitment = "%s committed to crafting (included in reserved)",
    mail = "%d in ordinary mail", storedMail = "%d in Mail Storage",
    purchased = "%d purchased, awaiting collection", transit = "%d in tracked shipments",
    availability = "%s available in bags or bank", reserve = "%d minimum reserve", assigned = "%d at destination",
    transferable = "%s eligible to transfer from current bags", prepareTransfer = "Prepare transfer",
    cost = "Historical %s per item · Destination %s",
    pending = "%d pending acquisition",
    uncertain = "%d observed with unconfirmed variant",
    coverage = "Observed cost · %d priced · %d unpriced",
    lifetime = "Lifetime purchases · %d acquired · %s spent",
    history = "History", overview = "Overview",
    historyEmpty = "No recorded purchases or transfers for this item.",
    historyLine = "%s  ·  %s  ·  %d",
    historyRoute = "%s → %s",
    historyPrice = "%s paid", historyPriceUnknown = "Cost unknown",
    historyEvent = {auction = "Auction purchase", ["manual-auction"] = "Manual auction purchase",
        stockpile = "Stockpile purchase", vendor = "Vendor purchase", moved = "Bank transfer",
        sent = "Mail sent", received = "Mail received", returned = "Mail returned"},
    replacement = "Observed %s per item · Replacement %s · Last recorded %s per item",
    offer = "%d available at %s per item · %s total",
    unitLimit = "%s unit limit",
    listing = "One whole listing · %s", vendorOffer = "Live merchant offer · %s",
    noOffer = "No qualified offer. Open the Auction House and select Find live offer.",
    noVendor = "No qualified offer from the current merchant.",
    noEither = "Open a merchant or check live Auction House offers.",
    searching = "Checking auction listings…",
    vendorQueued = "Purchase queued. Use Process at the merchant to buy it.",
    orderFill = "Order fill", fillPending = "Crafting fill pending", prepareAuctions = "Prepare auction purchases",
    orderFillAll = "Order fill all", orderFillCategory = "Order fill category",
    bulkFillReview = "Prepare fills for %s?\n\nEligible targets use their own price limits and stock assignments. Review purchases in Flux Shopping List.",
    bulkFillProgress = "Preparing Stockpile fills…",
    bulkFillQueued = "%d fills queued · %d skipped",
    bulkFillStopped = "Stopped · %d fills queued · %d skipped",
    bulkFillUnavailable = "Stockpile fills are unavailable right now.",
    fillReview = "Craft %d × %s\nCrafter %s\nDestination %s\n%s\n%s",
    fillMaterial = "%d × %s", fillOtherMaterials = "and %d more entries in Shopping List",
    fillOwned = "The plan uses available materials.",
    fillSpend = "Approved material cost up to %s. Mail postage is separate.",
    fillPriceReview = "Review unpriced materials in Shopping List before buying. Mail postage is separate.",
    fillQueued = "Crafting fill ordered.", fillChanged = "The crafting plan changed. Review it again.",
    purchaseQueued = "Ordered. Find a live offer in Stockpile List at the Auction House.",
    fillReasons = {destination = "Assign a reachable Stockpiler or banker.", budget = "Material costs exceed the limit or cannot be verified.",
        unavailable = "The known recipe or its materials could not be verified.", ["target-met"] = "The account target is already covered."},
    acquisitionSource = "Purchase source",
    acquisitionSources = {auction = "Auction House", vendor = "Merchant", either = "Auction House or merchant"},
    blocked = "The purchase could not be queued. Check the live offer, budget and outstanding work.",
    saveDefaults = "Copy policy to category defaults", defaultsSaved = "Category defaults saved for new entries.",
    categoryDefaults = "Category defaults", priceMode = "Price mode", defaultInvalid = "Check the category’s quantity limits or price.",
    defaultValue = "%s (%s)",
    limits = "Limits and reserves", usage = "Stock use", destination = "Storage destination",
    overflow = "Overflow destination",
    reference = "Market reference · %s", referenceValue = "Market reference · %s · %s",
    referenceUnavailable = "A discount needs an independent price from a market provider.",
    merchantMarketReference = "For merchant purchases, select Auctionator or TradeSkillMaster, or change the price mode.",
    referenceSource = {inherit = "Flowcraft settings", live = "Live auction", auctionator = "Auctionator", tsm = "TradeSkillMaster"},
    assignment = "Use FluxUI storage rules",
    price = { fixed = "Fixed price cap", market = "Below market", historical = "Historical price cap", manual = "Manual reference" },
    numeric = {target = "Default target quantity", hardCap = "Maximum copper per item",
        minimum = "Minimum quantity", maximum = "Maximum quantity", sessionQuantity = "Session quantity limit",
        sessionCopper = "Session budget in copper", budget = "Total budget in copper", minimumReserve = "Minimum reserve",
        manualReference = "Reference price in copper", belowPercent = "Percent below reference", priority = "Purchase priority" },
    switches = { manualOnly = "Keep off the shopping list", allowCrafting = "Allow crafting", allowRestock = "Allow restocking",
        allowSelling = "Allow selling", allowDisenchant = "Allow disenchanting",
        countIncoming = "Count incoming stock", countReserved = "Count reserved stock" },
    numberHelp = "Enter a whole number or leave the field empty to clear this setting.",
    budget = "Remaining budget %s", buyer = "Purchasing character", clearBuyer = "Any purchasing character",
    buyerLabel = "Buyer · %s", buyerUnknown = "Previously assigned character",
    categories = "Categories", allCategories = "All categories", uncategorized = "Uncategorized",
    noPolicies = "No targets in this category.", pageRange = "%d–%d of %d",
    policyCategory = "Policy category", automaticCategory = "Use current storage category",

}
local Picker = FC.L and FC.L.stockpilePicker
local panel, standaloneWindow, embeddedRelease, refreshWhenShown
local controls, selected, shown, searching
local reviewedPolicy, reviewedOffer, buildTileMenu, openFill
local history, historyPage, historyRows, historyIdentity, historyCostRevision, showDetails
local HISTORY_PAGE_SIZE = 4
local EDITOR_WIDTH, EDITOR_HEIGHT = 600, 370
local browserFilter, updateBrowser, categoryMenu, showDisabled
local browserSnapshot, stockDirty, recoveryDirty
local PromptTarget

local function PurchasingCharacters()
    local current = FC.state.characterKey
    local actors, seen = {}, {}
    local account = Flux and Flux.AccountInventory
    local exchange = account and account.CreateExchangePolicy and account.CreateExchangePolicy()
    if exchange and account.GetReachableCharacters then
        for _, row in ipairs(account.GetReachableCharacters(false, exchange)) do
            local key = row.current and current or row.guid
            if key and not seen[key] and not row.manual and not row.accountBoundOnly
                and not (row.roles and row.roles.hidden and not row.current) then
                actors[#actors + 1] = {key = key, label = row.key}
                seen[key] = true
            end
        end
    end
    if current and not seen[current] then
        actors[#actors + 1] = {key = current, label = UnitName and UnitName("player") or CURRENT_CHARACTER or "Current character"}
    end
    table.sort(actors, function(a, b) return a.label < b.label end)
    return actors
end

local function BuyerLabel(policy)
    if not policy.buyer then return L.clearBuyer end
    for _, actor in ipairs(PurchasingCharacters()) do
        if actor.key == policy.buyer then return actor.label end
    end
    return L.buyerUnknown
end

local function Copper(amount)
    return amount ~= nil and FC.Pricing.FormatCopper(amount) or "?"
end

local function OfferText(offer)
    local limit = offer.cap and L.unitLimit:format(Copper(offer.cap)) or L.noMaximum
    return L.offer:format(offer.quantity, Copper(offer.unitPrice), Copper(offer.total)) .. " · " .. limit
end

local function RenderHistory()
    local count = #historyRows
    local pages = math.max(1, math.ceil(count / HISTORY_PAGE_SIZE))
    historyPage = math.min(historyPage, pages)
    controls.historyPrev:SetEnabled(historyPage > 1)
    controls.historyNext:SetEnabled(historyPage < pages)
    controls.historyPage:SetText(("%d / %d"):format(historyPage, pages))
    local lines = {}
    local first = (historyPage - 1) * HISTORY_PAGE_SIZE + 1
    for index = first, math.min(count, first + HISTORY_PAGE_SIZE - 1) do
        local row = historyRows[index]
        local event = row.policy and "stockpile" or row.source or row.kind
        local line = L.historyLine:format(date("%Y-%m-%d", row.at),
            L.historyEvent[event] or L.historyEvent[row.kind], row.quantity)
        if row.kind == "purchase" then
            local price = row.copper ~= nil and L.historyPrice:format(Copper(row.copper)) or L.historyPriceUnknown
            line = line .. "  ·  " .. price
        end
        lines[#lines + 1] = line
        lines[#lines + 1] = row.destination and L.historyRoute:format(row.owner, row.destination) or row.owner
    end
    panel.status:SetText(count > 0 and table.concat(lines, "\n") or L.historyEmpty)
end

local function Refresh()
    local policy = Stockpile.GetPolicy(selected)
    shown = nil
    updateBrowser()
    local account = Flux and Flux.AccountInventory
    if not (policy and account and type(account.GetStockpileHistory) == "function") then history = nil end
    local details = policy and (history or showDetails)
    controls.grid:SetShown(not details)
    controls.overview:SetShown(not not details)
    controls.category:SetShown(not details)
    controls.orderFills:SetShown(not details)
    controls.orderFills:SetText(browserFilter == nil and L.orderFillAll or L.orderFillCategory)
    controls.orderFills:SetEnabled(not searching and controls.hasFillTargets == true)
    panel.status:ClearAllPoints()
    if details then
        panel.status:SetPoint("TOPLEFT", 16, -65)
        panel.status:SetPoint("BOTTOMRIGHT", -18, history and 44 or 15)
    else
        panel.status:SetPoint("TOPLEFT", controls.grid, "BOTTOMLEFT", 9, -8)
        panel.status:SetPoint("TOPRIGHT", controls.grid, "BOTTOMRIGHT", -11, -8)
    end
    if panel.status.SetMaxLines then panel.status:SetMaxLines(details and 0 or 2) end
    controls.historyPrev:SetShown(history == true)
    controls.historyNext:SetShown(history == true)
    controls.historyPage:SetShown(history == true)
    if not policy or not details then
        local status = controls.bulkStatus or L.idle
        if policy and reviewedPolicy == policy then
            if searching then status = L.searching
            else
                local facts = Stockpile.GetFacts(policy, browserSnapshot)
                reviewedOffer = facts and Stockpile.GetOpportunity(policy, facts)
                local source = policy.acquisitionSource
                status = reviewedOffer and OfferText(reviewedOffer) or source == "vendor" and L.noVendor
                    or source == "either" and L.noEither or L.noOffer
            end
        end
        panel.status:SetText(status)
        return
    end
    if history then
        local identity = PolicyIdentity(policy)
        local costs = Flux.AcquisitionCosts
        local revision = costs and costs.GetRevision and costs.GetRevision()
        if not historyRows or historyIdentity ~= identity or historyCostRevision ~= revision then
            historyRows = account.GetStockpileHistory(identity)
            historyIdentity, historyCostRevision = identity, revision
        end
        RenderHistory()
        return
    end
    historyRows = nil
    local facts = Stockpile.GetFacts(policy, browserSnapshot, nil, false, true)
    if not facts then panel.status:SetText(FC.L.unknown); return end
    if not searching then shown = Stockpile.GetOpportunity(policy, facts) end
    local historical = facts.historical
    local text = L.stock:format(facts.physical, facts.reserved, facts.need)
    if (facts.craftMax or facts.craftMin or 0) > 0 then
        local count = tostring(facts.craftMin)
        if not facts.craftMax then count = "≥" .. count
        elseif facts.craftMin ~= facts.craftMax then count = count .. "–" .. facts.craftMax end
        text = text .. "\n" .. L.craftCommitment:format(count)
    end
    local available = {L.availability:format(facts.availabilityKnown and tostring(facts.available) or FC.L.unknown)}
    if (policy.minimumReserve or 0) > 0 then available[#available + 1] = L.reserve:format(policy.minimumReserve) end
    if facts.destination and facts.stored > 0 then available[#available + 1] = L.assigned:format(facts.stored) end
    text = text .. "\n" .. table.concat(available, " · ")
    if facts.transferShown then
        local count = facts.transferable
        text = text .. "\n" .. L.transferable:format(count ~= nil and tostring(count) or FC.L.unknown)
    end
    local incoming = {}
    if facts.mailStorage > 0 then incoming[#incoming + 1] = L.storedMail:format(facts.mailStorage) end
    if facts.ordinaryMail > 0 then incoming[#incoming + 1] = L.mail:format(facts.ordinaryMail) end
    if facts.purchased > 0 then incoming[#incoming + 1] = L.purchased:format(facts.purchased) end
    if facts.transit > 0 then incoming[#incoming + 1] = L.transit:format(facts.transit) end
    if facts.pendingAcquisition > 0 then incoming[#incoming + 1] = L.pending:format(facts.pendingAcquisition) end
    if #incoming > 0 then text = text .. "\n" .. table.concat(incoming, " · ") end
    text = text .. "\n" .. L.cost:format(Copper(historical and historical.unitCopper), facts.destination and facts.destination.name or "?")
    if facts.uncertain > 0 then text = text .. "\n" .. L.uncertain:format(facts.uncertain) end
    if historical then
        text = text .. "\n" .. L.coverage:format(historical.known or 0, historical.unknown or 0)
    end
    local lifetime = facts.lifetime
    if lifetime then
        text = text .. "\n" .. L.lifetime:format(lifetime.acquired or 0, Copper(lifetime.expenditure))
    end
    local market, replacement = Stockpile.GetReplacementEstimate(policy, facts.physical)
    if market or lifetime and lifetime.lastUnitCopper then
        text = text .. "\n" .. L.replacement:format(Copper(market), Copper(replacement),
            Copper(lifetime and lifetime.lastUnitCopper))
    end
    if policy.priceMode == "market" then
        local source = L.referenceSource[policy.referenceProvider or "inherit"] or "?"
        if shown and shown.reference then
            text = text .. "\n" .. L.referenceValue:format(L.referenceSource[shown.referenceSource] or source, Copper(shown.reference))
        else
            text = text .. "\n" .. L.reference:format(source)
            if policy.referenceProvider == "live" then
                local acquisition = policy.acquisitionSource or "auction"
                if acquisition ~= "auction" then
                    text = text .. "\n" .. L.merchantMarketReference
                elseif (policy.belowPercent or 0) > 0 then
                    text = text .. "\n" .. L.referenceUnavailable
                end
            end
        end
    end
    if shown then
        text = text .. "\n" .. OfferText(shown)
        if shown.listing then text = text .. "\n" .. L.listing:format(shown.listing.itemLink) end
        if shown.vendorOffer then text = text .. "\n" .. L.vendorOffer:format(shown.vendorOffer.itemLink) end
    else
        local source = policy.acquisitionSource
        text = text .. "\n" .. (searching and L.searching or source == "vendor" and L.noVendor
            or source == "either" and L.noEither or L.noOffer)
    end
    if facts.budget then text = text .. "\n" .. L.budget:format(Copper(facts.budget)) end
    panel.status:SetText(text)
end

local function ItemCategory(itemID, link)
    local account = Flux and Flux.AccountInventory
    if itemID and account and account.ClassifyItem then return account.ClassifyItem(itemID, link) end
end

local function ActiveTarget(policy)
    return policy.enabled and Whole(policy.target, 1) and policy.target or 0
end

local function Select(policy, keepHidden)
    history, showDetails, historyPage = nil, nil, 1
    selected = policy and policy.itemID
    if policy and browserFilter ~= nil and policy.category ~= (browserFilter or nil) then
        browserFilter = policy.category or false
    end
    if policy and not keepHidden and ActiveTarget(policy) == 0 then showDisabled = true end
    Refresh()
end

local function CursorHasContents()
    local kind = GetCursorInfo and GetCursorInfo()
    return (issecretvalue and issecretvalue(kind)) or kind ~= nil
end

local function GetCursorLocationLink()
    if not (C_Cursor and C_Cursor.GetCursorItem and C_Item and C_Item.GetItemLink) then return end
    local location = C_Cursor.GetCursorItem()
    if (issecretvalue and issecretvalue(location)) or not location
        or location.IsValid and not location:IsValid() then return end
    return C_Item.GetItemLink(location)
end

local function ReceiveItem()
    if not (panel and panel:IsVisible() and GetCursorInfo and ClearCursor) then return end
    local kind, id, link = GetCursorInfo()
    if issecretvalue and (issecretvalue(kind) or issecretvalue(id) or issecretvalue(link)) then return end
    if kind ~= "item" or not Whole(id, 1) then return end
    if not link or link == "" then link = GetCursorLocationLink() end
    if not link then panel.status:SetText(L.dropUnverified); return end
    if not PromptTarget(Stockpile.GetPolicy(id), id, link) then return end
    ClearCursor()
    return true
end

local function EnableItemDrop(frame)
    frame:EnableMouse(true)
    frame:SetScript("OnReceiveDrag", ReceiveItem)
    frame:HookScript("OnMouseUp", function(_, button)
        if button == "LeftButton" then ReceiveItem() end
    end)
end

local function Edit(policy, key, value)
    if Stockpile.GetPolicy(policy.itemID) ~= policy then return end
    local updated = {}
    for field, stored in pairs(policy) do updated[field] = stored end
    updated[key] = value
    if SavePolicy(policy.itemID, updated, true) then
        if key == "category" and browserFilter ~= nil then browserFilter = value or false end
        Refresh()
    else
        panel.status:SetText(L.invalid)
    end
end

local function PromptValue(id, caption, value, accept)
    if not (StaticPopupDialogs and StaticPopup_Show) then return end
    StaticPopupDialogs[id] = StaticPopupDialogs[id] or {
        text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
        timeout = 0, whileDead = true, hideOnEscape = true, hasEditBox = true,
        OnShow = function(self, data)
            local edit = self.editBox or self.EditBox
            if edit then edit:SetText(tostring(data.value or "")); edit:HighlightText(); edit:SetFocus() end
        end,
        OnAccept = function(self, data)
            local edit = self.editBox or self.EditBox
            if edit then data.accept(edit:GetText()) end
        end,
        EditBoxOnEnterPressed = function(self)
            local popup = self:GetParent()
            local button = popup.button1 or popup.Button1
            if button then button:Click() end
        end,
    }
    return StaticPopup_Show(id, caption, nil, {value = value, accept = accept})
end

local function PendingPurchase(itemID)
    if HasActiveFill(Stockpile.GetPolicy(itemID)) then return true end
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if Stockpile.GetPurchasePolicyKey(job, itemID) then return true end
    end
    return OutstandingPurchases(itemID) > 0
end

local function PreparedPurchase(policy, accepts)
    local queue = FC.Queue
    accepts = accepts or UnsubmittedPurchase
    local key = ("stockpile/%d/%d"):format(policy.itemID, policy.revision)
    for _, job in ipairs(queue.GetOpenJobs()) do
        if Stockpile.GetPurchasePolicyKey(job, policy.itemID) == key and accepts(job) then return job end
    end
end

local function FindUnconfirmedPurchase(itemID)
    for _, recovery in ipairs(Stockpile.ListUnconfirmedAuctionPurchases()) do
        if recovery.requirement.itemID == itemID then return recovery end
    end
end

local function ReviewUnconfirmedPurchase(recovery)
    local ui = FC.UI
    if ui and ui.ReviewStockpileAuctionResult then
        return ui.ReviewStockpileAuctionResult(recovery.job, recovery.action)
    end
    return false
end

local function RefreshablePurchase(policy)
    return PreparedPurchase(policy, function(job)
        return Stockpile.CanRefreshCommodityPurchase(job) or Stockpile.CanRefreshPurchase(job)
    end)
end

local function ChangePriceCap(policy, copper)
    if Stockpile.SetPriceCap(policy, copper) then
        reviewedPolicy, reviewedOffer = nil, nil
        local current = Stockpile.GetPolicy(policy.itemID)
        Refresh()
        local prepared = RefreshablePurchase(current)
        panel.status:SetText(prepared and L.priceUpdatedPrepared or L.priceUpdated)
        return true
    end
    panel.status:SetText(L.invalidPrice)
end

local function SaveTarget(policy, itemID, link, target)
    if not panel:IsVisible() then return end
    if not Whole(target, 0) or Stockpile.GetPolicy(itemID) ~= policy then panel.status:SetText(L.invalid); return end
    if not policy and target == 0 then return end
    if policy and policy.enabled and policy.target == target then Select(policy); return end
    if policy and PendingPurchase(itemID) then panel.status:SetText(L.targetBusy); return end
    local input = {}
    for key, stored in pairs(policy or {}) do input[key] = stored end
    input.link = policy and policy.link or link
    if not policy then input.category = ItemCategory(itemID, input.link) end
    input.enabled = target > 0
    input.target = target > 0 and target or policy.target
    if SavePolicy(itemID, input, policy ~= nil) then
        Select(Stockpile.GetPolicy(itemID), target == 0)
    else
        panel.status:SetText(L.invalid)
    end
end

PromptTarget = function(policy, itemID, link)
    if not Whole(itemID, 1) or issecretvalue and issecretvalue(link) then return end
    if link then
        local costs = Flux and Flux.AcquisitionCosts
        local identity = costs and costs.GetIdentity and costs.GetIdentity(link)
        if not identity or tonumber(identity:match("^item:(%d+)")) ~= itemID then
            panel.status:SetText(L.dropUnverified)
            return
        end
        if policy and identity ~= PolicyIdentity(policy) then
            panel.status:SetText(Picker.variantConflict)
            return
        end
    end
    local defaults = policy or Stockpile.GetCategoryDefaults(ItemCategory(itemID, link))
    local caption = L.target .. "\n" .. (link or PolicyLink(policy or {itemID = itemID}) or ("item:" .. itemID)) .. "\n" .. L.targetHelp
    local suggested = defaults and Whole(defaults.target, 1) and defaults.target or 1
    return PromptValue("FLUXLOGISTICS_STOCKPILE_TARGET", caption, suggested, function(value)
        SaveTarget(policy, itemID, link, tonumber(value))
    end)
end

local function ToggleTarget(policy)
    if ActiveTarget(policy) > 0 then
        SaveTarget(policy, policy.itemID, policy.link, 0)
    elseif Whole(policy.target, 1) then
        SaveTarget(policy, policy.itemID, policy.link, policy.target)
    else
        PromptTarget(policy, policy.itemID, PolicyLink(policy))
    end
end

local function FillTileContext(menu, entries)
    if #entries > 14 and menu.SetScrollMode then menu:SetScrollMode(280) end
    for _, entry in ipairs(entries) do
        local description
        if entry.checked ~= nil and menu.CreateRadio then
            local function Checked()
                return type(entry.checked) == "function" and entry.checked() or entry.checked == true
            end
            description = menu:CreateRadio(entry.text, Checked, entry.func)
        else
            description = menu:CreateButton(entry.text, entry.func)
        end
        if entry.disabled and description.SetEnabled then description:SetEnabled(false) end
        if entry.submenu then FillTileContext(description, entry.submenu) end
    end
end

local function ShowTileActions(tile, policy)
    local card = tile.entry and tile or tile:GetParent()
    local entries = buildTileMenu(policy, card)
    local dropdown = _G.FluxBlizzardDropdown
    if MenuUtil and MenuUtil.CreateContextMenu and not (dropdown.UseClassicMenu and dropdown.UseClassicMenu()) then
        MenuUtil.CreateContextMenu(tile, function(_, menu) FillTileContext(menu, entries) end)
    elseif UIDropDownMenu_Initialize and UIDropDownMenu_CreateInfo and UIDropDownMenu_AddButton and ToggleDropDownMenu then
        controls.itemMenu = controls.itemMenu or CreateFrame("Frame", "FluxLogisticsStockpileItemMenu", panel, "UIDropDownMenuTemplate")
        local submenus = {}
        UIDropDownMenu_Initialize(controls.itemMenu, function(_, level, list)
            level = level or 1
            local rows = level == 1 and entries or list or submenus[_G.UIDROPDOWNMENU_MENU_VALUE] or {}
            for _, entry in ipairs(rows) do
                local info = UIDropDownMenu_CreateInfo()
                info.notCheckable = entry.checked == nil
                info.checked, info.disabled = entry.checked, entry.disabled
                info.text, info.func = entry.text, entry.func
                if entry.submenu then
                    info.hasArrow, info.menuList, info.value = true, entry.submenu, entry.submenuId
                    submenus[entry.submenuId] = entry.submenu
                end
                UIDropDownMenu_AddButton(info, level)
            end
        end, "MENU")
        ToggleDropDownMenu(1, nil, controls.itemMenu, "cursor", 0, 0)
    end
end

local function EditNumber(values, key, apply)
    return PromptValue("FLUXLOGISTICS_STOCKPILE_NUMBER", L.numeric[key] .. "\n" .. L.numberHelp, values[key], function(value)
        local amount = tonumber(value)
        if value == "" or amount then (apply or Edit)(values, key, amount) end
    end)
end

local function BuyerMenu(values, apply)
    local entries = {{text = L.clearBuyer, func = function() apply("buyer", nil) end,
        checked = function() return values.buyer == nil end}}
    for _, actor in ipairs(PurchasingCharacters()) do
        local key = actor.key
        entries[#entries + 1] = {text = actor.label, func = function() apply("buyer", key) end,
            checked = function() return values.buyer == key end}
    end
    return entries
end

local function DestinationMenu(values, key, apply)
    local entries = {{text = L.assignment, func = function() apply(key, nil) end,
        checked = function() return values[key] == nil end}}
    local account = Flux and Flux.AccountInventory
    local roster = account and (account.GetReachableCharacters or account.GetCharacters)
    local current = values[key] and L.buyerUnknown or L.assignment
    for _, character in ipairs(roster and roster(false) or {}) do
        if character.id and not character.manual and not (character.roles and character.roles.hidden) then
            local id, label = character.id, character.key or character.name
            if values[key] == id then current = label end
            entries[#entries + 1] = {text = label, func = function() apply(key, id) end,
                checked = function() return values[key] == id end}
        end
    end
    return entries, current
end

local function CategoryDefaultsMenu(category)
    if type(category) ~= "string" then return {} end
    local values = Stockpile.GetCategoryDefaults(category) or {}
    local function Apply(key, value)
        local updated = Stockpile.GetCategoryDefaults(category) or {}
        updated[key] = value
        if Stockpile.SetCategoryDefaults(category, updated, true) then
            panel.status:SetText(L.defaultsSaved)
        else
            panel.status:SetText(L.defaultInvalid)
        end
    end
    local entries = {}
    local function Submenu(label, id, children)
        entries[#entries + 1] = {text = label, submenuId = id, submenu = children}
    end
    local function Choices(key, labels, list)
        local children = {}
        for _, name in ipairs(list) do
            local choice = name
            children[#children + 1] = {text = labels[choice], func = function() Apply(key, choice) end,
                checked = function()
                    return (values[key] or key == "acquisitionSource" and "auction") == choice
                end}
        end
        return children
    end
    for _, name in ipairs({"target", "minimum", "maximum", "hardCap", "sessionQuantity", "sessionCopper", "budget",
        "minimumReserve", "priority", "belowPercent", "manualReference"}) do
        local key = name
        local caption = key == "hardCap" and "Default maximum copper per item" or L.numeric[key]
        if values[key] ~= nil then caption = L.defaultValue:format(caption, values[key]) end
        entries[#entries + 1] = {text = caption, func = function()
            EditNumber(values, key, function(_, field, value) Apply(field, value) end)
        end}
    end
    local price = values.priceMode or "fixed"
    local reference = values.referenceProvider or "inherit"
    Submenu(L.defaultValue:format(L.priceMode, L.price[price] or price), "stockpileDefaultPrice",
        Choices("priceMode", L.price, {"fixed", "market", "historical", "manual"}))
    Submenu(L.reference:format(L.referenceSource[reference] or reference), "stockpileDefaultMarket",
        Choices("referenceProvider", L.referenceSource, {"inherit", "live", "auctionator", "tsm"}))
    local source = values.acquisitionSource or "auction"
    Submenu(L.defaultValue:format(L.acquisitionSource, L.acquisitionSources[source]), "stockpileDefaultAcquisitionSource",
        Choices("acquisitionSource", L.acquisitionSources, {"auction", "vendor", "either"}))
    Submenu(L.defaultValue:format(L.buyer, BuyerLabel(values)), "stockpileDefaultBuyer", BuyerMenu(values, Apply))
    for _, field in ipairs({"destination", "overflow"}) do
        local children, current = DestinationMenu(values, field, Apply)
        Submenu(L.defaultValue:format(L[field], current), "stockpileDefault" .. field, children)
    end
    return entries
end

local function InCategory(policy)
    return browserFilter == nil or policy.category == browserFilter or browserFilter == false and not policy.category
end

local function ShowPolicyCardTooltip(card)
    local entry = card.entry
    if not GameTooltip or not entry then return end
    local policy = entry.policy
    GameTooltip:SetOwner(card, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(PolicyLink(policy) or ("item:" .. policy.itemID))
    GameTooltip:AddLine(L.accountStock:format(entry.stock))
    GameTooltip:AddLine(L.target .. " " .. ActiveTarget(policy))
    GameTooltip:AddLine(L.choosePolicy)
    local cap = Whole(policy.hardCap, 1) and L.cap .. " " .. Copper(policy.hardCap) or L.noMaximum
    GameTooltip:AddLine(cap)
    GameTooltip:Show()
end

local function HidePolicyCardTooltip(card)
    if GameTooltip and GameTooltip:IsOwned(card) then GameTooltip:Hide() end
end

local PRICE_DENOMINATIONS = {
    {coin = "Gold", copper = 10000, width = 88, letters = 12},
    {coin = "Silver", copper = 100, width = 37, letters = 2},
    {coin = "Copper", copper = 1, width = 37, letters = 2},
}

local function PaintCardPrice(card, cap)
    if type(cap) ~= "number" or cap < 1 or cap > 9007199254740991 or cap % 1 ~= 0 then cap = nil end
    for index, field in ipairs(card.priceFields) do
        local value = cap and math.floor(cap / PRICE_DENOMINATIONS[index].copper)
        if value and index > 1 then value = value % 100 end
        local text = value and ("%.0f"):format(value) or ""
        if field:GetText() ~= text then field:SetText(text) end
    end
end

local function ClearCardPriceEdit(card)
    if not card.priceEdit then return end
    card.priceEdit = nil
    for _, field in ipairs(card.priceFields) do
        if field:HasFocus() then field:ClearFocus() end
    end
end

local function ReadCardPrice(card)
    local copper = 0
    for index, field in ipairs(card.priceFields) do
        local text = field:GetText()
        local value = text == "" and 0 or tonumber(text)
        if not Whole(value, 0) or (index > 1 and value > 99) then return nil, false end
        copper = copper + value * PRICE_DENOMINATIONS[index].copper
    end
    if not Whole(copper, 0) then return nil, false end
    return copper > 0 and copper or nil, true
end

local function SameCardPriceEdit(edit, policy)
    return policy and policy.itemID == edit.itemID and policy.revision == edit.revision
        and (policy.priceRevision or 0) == edit.priceRevision
end

local function FinishCardPriceEdit(card)
    if not card.priceEdit then return end
    ClearCardPriceEdit(card)
    local current = card.entry and card.entry.policy
    PaintCardPrice(card, current and current.hardCap)
end

local function SaveCardPriceEdit(card)
    local edit = card.priceEdit
    local policy = card.entry and card.entry.policy
    if not edit or not SameCardPriceEdit(edit, policy) or not card:IsVisible() then return end
    local copper, complete = ReadCardPrice(card)
    if not complete then
        panel.status:SetText(L.invalidPrice)
    elseif copper ~= policy.hardCap then
        -- The synchronous policy notification repaints the card using this revision.
        edit.priceRevision = edit.priceRevision + 1
        if not ChangePriceCap(policy, copper) then edit.priceRevision = edit.priceRevision - 1 end
    end
end

local function BuildCardPriceFields(card)
    card.priceFields = {}
    local offset = -10
    for index = #PRICE_DENOMINATIONS, 1, -1 do
        local denomination = PRICE_DENOMINATIONS[index]
        local field = CreateFrame("EditBox", nil, card, "InputBoxTemplate")
        field:SetSize(denomination.width, 16)
        field:SetPoint("BOTTOMRIGHT", offset, 7)
        offset = offset - denomination.width - 6
        card.priceFields[index] = field
    end
    card.priceLabel = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    card.priceLabel:SetPoint("LEFT", card, "BOTTOMLEFT", 10, 15)
    card.priceLabel:SetPoint("RIGHT", card.priceFields[1], "LEFT", -8, 0)
    card.priceLabel:SetJustifyH("LEFT")
    card.priceLabel:SetWordWrap(false)
    card.priceLabel:SetText(L.cardPrice)
    for index, denomination in ipairs(PRICE_DENOMINATIONS) do
        local position = index
        local field = card.priceFields[index]
        field:SetFontObject(NumberFontNormalSmall or GameFontHighlightSmall)
        field:SetAutoFocus(false)
        field:SetNumeric(true)
        field:SetMaxLetters(denomination.letters)
        field:SetTextInsets(0, 14, 0, 0)
        field:SetJustifyH("RIGHT")
        local coin = field:CreateTexture(nil, "OVERLAY")
        coin:SetSize(10, 10)
        coin:SetPoint("RIGHT", -2, 0)
        coin:SetTexture(("Interface\\MoneyFrame\\UI-%sIcon"):format(denomination.coin))
        field:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(_G[denomination.coin:upper()] or denomination.coin)
            GameTooltip:AddLine(L.cardPriceHelp, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        field:SetScript("OnLeave", HidePolicyCardTooltip)
        field:SetScript("OnEditFocusGained", function(self)
            local policy = card.entry and card.entry.policy
            if policy and not card.priceEdit then
                card.priceEdit = {itemID = policy.itemID, revision = policy.revision, priceRevision = policy.priceRevision or 0}
            end
            self:HighlightText()
        end)
        field:SetScript("OnTextChanged", function(_, userInput)
            if userInput then SaveCardPriceEdit(card) end
        end)
        field:SetScript("OnEditFocusLost", function()
            for _, other in ipairs(card.priceFields) do if other:HasFocus() then return end end
            FinishCardPriceEdit(card)
        end)
        field:SetScript("OnEnterPressed", function() FinishCardPriceEdit(card) end)
        field:SetScript("OnEscapePressed", function() FinishCardPriceEdit(card) end)
        field:SetScript("OnTabPressed", function()
            local step = IsShiftKeyDown and IsShiftKeyDown() and -1 or 1
            local nextField = card.priceFields[position + step]
            if nextField then nextField:SetFocus() else FinishCardPriceEdit(card) end
        end)
    end
end

local function FinishInlineTarget(card, save)
    local policy = card.targetPolicy
    if not policy then return end
    card.targetPolicy = nil
    local amount = tonumber(card.targetEdit:GetText())
    card.targetEdit:Hide()
    card.targetEdit:ClearFocus()
    card.amount:Show()
    card.amountButton:Show()
    if save and card:IsVisible() and card.entry and card.entry.policy == policy then
        SaveTarget(policy, policy.itemID, policy.link, amount)
    end
end

local function EditInlineTarget(card, policy)
    if not card:IsVisible() or not card.entry or card.entry.policy ~= policy or CursorHasContents() then return end
    HidePolicyCardTooltip(card)
    card.targetPolicy = policy
    card.amount:Hide()
    card.amountButton:Hide()
    card.targetEdit:SetText(tostring(policy.target))
    card.targetEdit:Show()
    card.targetEdit:SetFocus()
    card.targetEdit:HighlightText()
end

local function PaintPolicyCard(card, entry)
    local policy = entry.policy
    local link = PolicyLink(policy)
    if (issecretvalue and issecretvalue(link)) or type(link) ~= "string" then link = nil end
    local getItem = Flux.Item and Flux.Item.GetInfo or C_Item and C_Item.GetItemInfo or GetItemInfo
    local name, quality, texture
    if getItem then
        local itemName, _, itemQuality, _, _, _, _, _, _, itemIcon = getItem(link or policy.itemID)
        name, quality, texture = itemName, itemQuality, itemIcon
    end
    if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then
        name = link and link:match("|h%[(.-)%]|h") or L.itemNumber:format(policy.itemID)
    end
    local resolveTexture = FC.NetworkGrid and FC.NetworkGrid.ResolveItemTexture
    if resolveTexture then texture = resolveTexture(policy.itemID, texture) end
    if (issecretvalue and issecretvalue(texture)) or type(texture) ~= "number" and type(texture) ~= "string" then
        texture = "Interface\\Icons\\INV_Misc_QuestionMark"
    end
    local color = not (issecretvalue and issecretvalue(quality)) and Whole(quality, 0)
        and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    local r, g, b = 0.94, 0.88, 0.77
    if color then r, g, b = color.r, color.g, color.b end
    local target = ActiveTarget(policy)
    card.icon:SetTexture(texture)
    card.icon:SetAlpha(target > 0 and 1 or 0.5)
    card.quality:SetVertexColor(r, g, b)
    card.name:SetText(name)
    card.name:SetTextColor(r, g, b, target > 0 and 1 or 0.65)
    card.amount:SetText(L.stockAmount:format(entry.stock, target))
    card.fill:SetText(entry.recovery and FC.L.uncertain or L.orderFill)
    card.fill:SetEnabled(entry.recovery ~= nil or policy.enabled)
    if not card.priceEdit then PaintCardPrice(card, policy.hardCap) end
    card.selection:SetShown(entry.active == true)
end

local CARD_HEIGHT, CARD_GAP, CARD_TOP = 72, 8, 27

local function PolicyCard(parent)
    local card = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    card:SetHeight(CARD_HEIGHT)
    if card.SetBackdrop then
        card:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 9, insets = {left = 2, right = 2, top = 2, bottom = 2}})
        card:SetBackdropColor(0.13, 0.10, 0.08, 0.8)
        card:SetBackdropBorderColor(0.46, 0.36, 0.23, 0.8)
    else
        local backdrop = card:CreateTexture(nil, "BACKGROUND")
        backdrop:SetAllPoints()
        backdrop:SetColorTexture(0.13, 0.10, 0.08, 0.8)
    end
    card:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    local highlight = card.GetHighlightTexture and card:GetHighlightTexture()
    if highlight then highlight:SetAlpha(0.28) end
    card.selection = card:CreateTexture(nil, "BACKGROUND", nil, 1)
    card.selection:SetPoint("TOPLEFT", 2, -2)
    card.selection:SetPoint("BOTTOMRIGHT", -2, 2)
    card.selection:SetColorTexture(0.90, 0.66, 0.25, 0.18)
    card.icon = card:CreateTexture(nil, "ARTWORK")
    card.icon:SetPoint("TOPLEFT", 10, -6)
    card.icon:SetSize(34, 34)
    card.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    card.quality = card:CreateTexture(nil, "OVERLAY")
    card.quality:SetAllPoints(card.icon)
    card.quality:SetTexture("Interface\\Common\\WhiteIconFrame")
    card.actions = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
    card.actions:SetSize(70, 18)
    card.actions:SetPoint("TOPRIGHT", -9, -4)
    card.actions:SetText(L.itemActions)
    card.name = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    card.name:SetPoint("TOPLEFT", 52, -7)
    card.name:SetPoint("TOPRIGHT", card.actions, "TOPLEFT", -8, -3)
    card.name:SetJustifyH("LEFT")
    card.name:SetWordWrap(false)
    card.fill = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
    card.fill:SetSize(102, 18)
    card.fill:SetPoint("TOPRIGHT", -9, -24)
    card.fill:SetText(L.orderFill)
    card.fill:SetScript("OnClick", function()
        if card.entry and not CursorHasContents() then openFill(card.entry.policy) end
    end)
    card.amount = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.amount:SetPoint("TOPLEFT", 52, -27)
    card.amount:SetPoint("TOPRIGHT", card.fill, "TOPLEFT", -8, -3)
    card.amount:SetJustifyH("LEFT")
    card.amount:SetWordWrap(false)
    BuildCardPriceFields(card)
    card.amountButton = CreateFrame("Button", nil, card)
    card.amountButton:SetHeight(18)
    card.amountButton:SetPoint("TOPLEFT", 52, -24)
    card.amountButton:SetPoint("TOPRIGHT", card.fill, "TOPLEFT", -8, 0)
    card.amountButton:SetScript("OnEnter", function() ShowPolicyCardTooltip(card) end)
    card.amountButton:SetScript("OnLeave", function() HidePolicyCardTooltip(card) end)
    card.amountButton:SetScript("OnReceiveDrag", ReceiveItem)
    card.targetEdit = CreateFrame("EditBox", nil, card, "InputBoxTemplate")
    card.targetEdit:SetAllPoints(card.amountButton)
    card.targetEdit:SetAutoFocus(false)
    card.targetEdit:SetNumeric(true)
    card.targetEdit:SetMaxLetters(10)
    card.targetEdit:SetFontObject(GameFontHighlightSmall)
    card.targetEdit:SetScript("OnEnterPressed", function() FinishInlineTarget(card, true) end)
    card.targetEdit:SetScript("OnEditFocusLost", function() FinishInlineTarget(card, true) end)
    card.targetEdit:SetScript("OnEscapePressed", function() FinishInlineTarget(card, false) end)
    card.targetEdit:Hide()
    card:SetScript("OnEnter", ShowPolicyCardTooltip)
    card:SetScript("OnLeave", HidePolicyCardTooltip)
    card:SetScript("OnHide", function(self)
        HidePolicyCardTooltip(self)
        FinishCardPriceEdit(self)
        FinishInlineTarget(self, false)
    end)
    card:EnableMouse(true)
    card:SetScript("OnReceiveDrag", ReceiveItem)
    return card
end

local function PolicyCards(parent, moveOrder)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetPoint("TOPLEFT", 9, -8)
    frame:SetPoint("BOTTOMRIGHT", -9, 4)
    frame:EnableMouseWheel(true)
    local count, columns, cardTop
    local cards, entries, activate, offset = {}, {}, nil, 0
    local draggedItem, skipClick, cursorPreview
    local previous, following
    local page = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page:SetPoint("TOPRIGHT", -52, -5)
    local function Draw()
        local paging = #entries > count
        local topInset = paging and CARD_TOP or 0
        local reanchor = cardTop ~= topInset
        cardTop = topInset
        offset = math.max(0, math.min(offset, #entries - count))
        for index, card in ipairs(cards) do
            if reanchor and index <= count then
                local first = (index - 1) % columns == 0
                local top = -topInset - math.floor((index - 1) / columns) * (CARD_HEIGHT + CARD_GAP)
                card:ClearAllPoints()
                card:SetPoint("TOPLEFT", frame, first and "TOPLEFT" or "TOP", first and 0 or CARD_GAP / 2, top)
                card:SetPoint("TOPRIGHT", frame, columns == 2 and first and "TOP" or "TOPRIGHT",
                    columns == 2 and first and -CARD_GAP / 2 or 0, top)
            end
            local entry = index <= count and entries[index + offset] or nil
            if card.entry ~= entry then HidePolicyCardTooltip(card) end
            if card.priceEdit and not SameCardPriceEdit(card.priceEdit, entry and entry.policy) then ClearCardPriceEdit(card) end
            if card.targetPolicy and (not entry or card.targetPolicy ~= entry.policy) then FinishInlineTarget(card, false) end
            card.entry = entry
            card:SetShown(entry ~= nil)
            if entry then
                card:SetAlpha(entry.policy.itemID == draggedItem and 0.55 or 1)
                PaintPolicyCard(card, entry)
            end
        end
        page:SetText(paging and L.pageRange:format(offset + 1, math.min(offset + count, #entries), #entries) or "")
        previous:SetShown(paging)
        following:SetShown(paging)
        previous:SetEnabled(offset > 0)
        following:SetEnabled(offset + count < #entries)
    end
    local function Arrow(text, x, direction)
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(20, 19)
        button:SetPoint("TOPRIGHT", x, 0)
        button:SetText(text)
        button:SetScript("OnClick", function()
            offset = offset + direction * count
            Draw()
        end)
        return button
    end
    previous = Arrow("<", -23, -1)
    following = Arrow(">", -1, 1)
    local function Wheel(_, delta)
        offset = offset - delta * columns
        Draw()
    end
    frame:SetScript("OnMouseWheel", Wheel)
    EnableItemDrop(frame)
    local function PositionPreview(preview)
        local x, y
        if GetScaledCursorPosition then
            x, y = GetScaledCursorPosition()
        else
            x, y = GetCursorPosition()
            local scale = UIParent:GetEffectiveScale()
            if not x or not y or scale <= 0 or issecretvalue and (issecretvalue(x) or issecretvalue(y)) then return end
            x, y = x / scale, y / scale
        end
        if not x or not y or issecretvalue and (issecretvalue(x) or issecretvalue(y)) then return end
        preview:ClearAllPoints()
        preview:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x + 12, y - 12)
    end
    local function ShowDragPreview(card)
        if not (UIParent and (GetScaledCursorPosition or GetCursorPosition)) then return end
        if not cursorPreview then
            cursorPreview = PolicyCard(UIParent)
            cursorPreview:SetFrameStrata("TOOLTIP")
            cursorPreview:EnableMouse(false)
            cursorPreview:SetClampedToScreen(true)
            for _, control in ipairs({cursorPreview.actions, cursorPreview.fill, cursorPreview.amountButton, cursorPreview.targetEdit}) do
                control:EnableMouse(false)
            end
            for _, field in ipairs(cursorPreview.priceFields) do field:EnableMouse(false) end
        end
        cursorPreview:SetSize(card:GetWidth(), card:GetHeight())
        PaintPolicyCard(cursorPreview, card.entry)
        PositionPreview(cursorPreview)
        cursorPreview:SetScript("OnUpdate", PositionPreview)
        cursorPreview:Show()
    end
    local function EndDrag()
        local itemID = draggedItem
        draggedItem = nil
        if itemID and cursorPreview then
            cursorPreview:Hide()
            cursorPreview:SetScript("OnUpdate", nil)
        end
        return itemID
    end
    frame:SetScript("OnHide", function()
        if not draggedItem then return end
        EndDrag()
        skipClick = nil
        for _, card in ipairs(cards) do card:SetAlpha(1) end
    end)
    local function StopDrag()
        local itemID = EndDrag()
        local click = skipClick
        if click and C_Timer and C_Timer.After then
            C_Timer.After(0, function() if skipClick == click then skipClick = nil end end)
        end
        if not itemID then return end
        if frame:IsVisible() and not CursorHasContents() then
            for _, card in ipairs(cards) do
                if card.entry and card:IsVisible() and card:IsMouseOver() then
                    if moveOrder(entries, itemID, card.entry.policy.itemID) then return end
                    break
                end
            end
        end
        Draw()
    end
    for index = 1, 8 do
        local card = PolicyCard(frame)
        card:EnableMouseWheel(true)
        card:SetScript("OnMouseWheel", Wheel)
        card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        card:RegisterForDrag("LeftButton")
        card:SetScript("OnMouseDown", function(_, button)
            if button == "LeftButton" then skipClick = nil end
        end)
        card:SetScript("OnDragStart", function(self)
            if draggedItem or not self.entry or CursorHasContents() then return end
            draggedItem, skipClick = self.entry.policy.itemID, {}
            HidePolicyCardTooltip(self)
            self:SetAlpha(0.55)
            ShowDragPreview(self)
        end)
        card:SetScript("OnDragStop", StopDrag)
        card:SetScript("OnClick", function(self, button)
            if skipClick and button == "LeftButton" then skipClick = nil; return end
            if (button ~= "RightButton" and ReceiveItem()) or CursorHasContents() then return end
            if self.entry then activate(self.entry, button, self) end
        end)
        card.amountButton:EnableMouseWheel(true)
        card.amountButton:SetScript("OnMouseWheel", Wheel)
        card.amountButton:SetScript("OnClick", function()
            if not ReceiveItem() and not CursorHasContents() and card.entry then
                activate(card.entry, "LeftButton", card)
            end
        end)
        for _, field in ipairs(card.priceFields) do
            field:EnableMouseWheel(true)
            field:SetScript("OnMouseWheel", Wheel)
        end
        card.actions:EnableMouseWheel(true)
        card.actions:SetScript("OnMouseWheel", Wheel)
        card.fill:EnableMouseWheel(true)
        card.fill:SetScript("OnMouseWheel", Wheel)
        card.actions:SetScript("OnReceiveDrag", ReceiveItem)
        card.actions:SetScript("OnClick", function(button)
            if ReceiveItem() or CursorHasContents() then return end
            if card.entry then activate(card.entry, "RightButton", button) end
        end)
        cards[index] = card
    end
    local function Layout(_, width, height)
        width = width > 0 and width or EDITOR_WIDTH - 32
        height = height > 0 and height or EDITOR_HEIGHT - 111
        local nextColumns = width >= 552 and 2 or 1
        local rows = math.max(1, math.floor((height - CARD_TOP + CARD_GAP) / (CARD_HEIGHT + CARD_GAP)))
        local nextCount = math.min(#cards, nextColumns * rows)
        if columns == nextColumns and count == nextCount then return end
        EndDrag()
        columns, count, cardTop = nextColumns, nextCount, nil
        Draw()
    end
    frame:SetScript("OnSizeChanged", Layout)
    Layout(frame, frame:GetWidth(), frame:GetHeight())
    local function SetEntries(data, click, reset, reveal)
        EndDrag()
        if reset then offset = 0 end
        if reveal then
            for index, entry in ipairs(data) do
                if entry.active then
                    if index <= offset then offset = index - 1
                    elseif index > offset + count then offset = index - count end
                    break
                end
            end
        end
        entries, activate = data, click
        Draw()
    end
    local function UpdateItem(itemID)
        for _, card in ipairs(cards) do
            if card.entry and card.entry.policy.itemID == itemID then PaintPolicyCard(card, card.entry) end
        end
    end
    return SetEntries, UpdateItem
end

local function BuildBrowser(parent)
    local sidebar = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
    sidebar:SetPoint("TOPLEFT", 7, -56)
    sidebar:SetPoint("BOTTOMRIGHT", -7, 43)
    local cacheRevision, labels, lists, lastSelected, lastFilter, categories, lastDisabled, totals, recoveries
    local function MoveCards(entries, sourceID, targetID)
        if sourceID == targetID then return false end
        local ids, slots = {}, {}
        for index, entry in ipairs(entries) do
            local itemID = entry.policy.itemID
            ids[index], slots[itemID] = itemID, index
        end
        local db = DB()
        local source, target = slots[sourceID], slots[targetID]
        if not db or not source or not target then return false end
        table.insert(ids, target, table.remove(ids, source))
        local order = {}
        for index, policy in ipairs(lists) do
            local slot = slots[policy.itemID]
            order[index] = slot and ids[slot] or policy.itemID
        end
        db.cardOrder = order
        updateBrowser(true)
        return true
    end
    local setPolicies, updateItem = PolicyCards(sidebar, MoveCards)
    local empty = sidebar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    empty:SetPoint("TOP", 0, -85)
    empty:SetPoint("LEFT", 12, 0)
    empty:SetPoint("RIGHT", -12, 0)
    empty:SetJustifyH("CENTER")
    empty:SetText(L.noPolicies)
    local function Rebuild()
        labels, lists = {}, {}
        local account = Flux and Flux.AccountInventory
        for _, category in ipairs(account and account.ListCategories and account.ListCategories() or {}) do
            labels[category.id] = category.name
        end
        for _, policy in pairs(Stockpile.GetPolicies()) do lists[#lists + 1] = policy end
        local db = DB()
        local ranks = {}
        for index, itemID in ipairs(db and type(db.cardOrder) == "table" and db.cardOrder or {}) do
            if Whole(itemID, 1) then ranks[itemID] = index end
        end
        table.sort(lists, function(a, b)
            local left, right = ranks[a.itemID] or math.huge, ranks[b.itemID] or math.huge
            if left ~= right then return left < right end
            return FillPolicyOrder(a, b)
        end)
    end
    local function SelectCategory(entry)
        browserFilter = entry.category
        controls.bulkStatus = nil
        local policy = Stockpile.GetPolicy(selected)
        if not policy or not InCategory(policy) then
            local first
            for _, item in ipairs(lists) do
                if InCategory(item) and (ActiveTarget(item) > 0 or showDisabled) then first = item; break end
            end
            Select(first)
        else
            Refresh()
        end
    end
    local function ChoosePolicy(entry, button, tile)
        local policy = Stockpile.GetPolicy(entry.policy.itemID)
        if not policy then return end
        if selected ~= policy.itemID then Select(policy) end
        if button == "RightButton" then ShowTileActions(tile, policy)
        else EditInlineTarget(tile, policy) end
    end
    updateBrowser = function(force, revealSelection)
        local current = Stockpile.GetRevision()
        local policiesChanged = force or cacheRevision ~= current
        local readStock = stockDirty or not browserSnapshot
        if not (policiesChanged or readStock or recoveryDirty or lastSelected ~= selected or lastFilter ~= browserFilter
            or lastDisabled ~= showDisabled) then return end
        if force or recoveryDirty or not recoveries then
            recoveries, recoveryDirty = {}, nil
            for _, recovery in ipairs(Stockpile.ListUnconfirmedAuctionPurchases()) do
                local itemID = recovery.requirement.itemID
                recoveries[itemID] = recoveries[itemID] or recovery
            end
        end
        if policiesChanged then Rebuild() end
        if readStock then
            local account = Flux and Flux.AccountInventory
            browserSnapshot = account and account.Snapshot and account.Snapshot()
            stockDirty = nil
        end
        if policiesChanged or readStock then
            totals = {}
            for _, policy in ipairs(lists) do totals[PolicyIdentity(policy)] = 0 end
            for _, row in ipairs(browserSnapshot and browserSnapshot.items or {}) do
                if totals[row.identity] and (row.source == "bags" or row.source == "bank" or row.source == "warband"
                    or row.source == "storage") then
                    totals[row.identity] = totals[row.identity] + row.quantity
                end
            end
        end
        cacheRevision = current
        local seen, items = {}, {}
        controls.hasFillTargets = false
        categories = {{label = L.allCategories}}
        for id, label in pairs(labels) do
            seen[id] = true
            categories[#categories + 1] = {category = id, label = label, active = browserFilter == id}
        end
        for _, policy in ipairs(lists) do
            local key = policy.category or false
            if not seen[key] then
                seen[key] = true
                categories[#categories + 1] = {category = key, label = key and (labels[key] or key) or L.uncategorized,
                    active = browserFilter == key}
            end
            local recovery = recoveries[policy.itemID]
            if InCategory(policy) and (ActiveTarget(policy) > 0 or showDisabled or recovery) then
                items[#items + 1] = {policy = policy, active = policy.itemID == selected,
                    stock = totals[PolicyIdentity(policy)] or 0, recovery = recovery}
                if ActiveTarget(policy) > 0 and not policy.manualOnly and not recovery then
                    controls.hasFillTargets = true
                end
            end
        end
        if browserFilter ~= nil and not seen[browserFilter] then
            categories[#categories + 1] = {category = browserFilter,
                label = browserFilter and (labels[browserFilter] or browserFilter) or L.uncategorized, active = true}
        end
        table.sort(categories, function(a, b)
            if a.category == nil or b.category == nil then return a.category == nil and b.category ~= nil end
            if a.label ~= b.label then return a.label < b.label end
            return tostring(a.category) < tostring(b.category)
        end)
        controls.categoryLabel = L.allCategories
        for _, row in ipairs(categories) do
            if row.category == browserFilter then
                controls.categoryLabel = row.label
                break
            end
        end
        controls.category:FluxSetText(controls.categoryLabel)
        controls.orderFills:SetEnabled(not searching and controls.hasFillTargets)
        setPolicies(items, ChoosePolicy, lastFilter ~= browserFilter,
            revealSelection or lastSelected ~= selected or lastFilter ~= browserFilter or lastDisabled ~= showDisabled)
        empty:SetShown(#items == 0)
        lastSelected, lastFilter, lastDisabled = selected, browserFilter, showDisabled
    end
    categoryMenu = function()
        local entries = {}
        for _, row in ipairs(categories or {}) do
            local category = row
            entries[#entries + 1] = {text = category.label, checked = category.category == browserFilter,
                func = function() SelectCategory(category) end}
        end
        return entries
    end
    sidebar:SetScript("OnEvent", function(_, _, itemID, success)
        if success then updateItem(itemID) end
    end)
    sidebar:SetScript("OnShow", function(self) self:RegisterEvent("GET_ITEM_INFO_RECEIVED") end)
    sidebar:SetScript("OnHide", function(self) self:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end)
    return sidebar
end

local function BuildWindow()
    standaloneWindow = Flux.ItemWindow.Window("FluxLogisticsStockpile", L.title)
    standaloneWindow:SetSize(EDITOR_WIDTH, EDITOR_HEIGHT)
    standaloneWindow:SetPoint("CENTER")
    standaloneWindow:SetClampedToScreen(true)
    local account = Flux.AccountInventory
    if account and type(account.Open) == "function" then
        local back = CreateFrame("Button", nil, standaloneWindow, "UIPanelButtonTemplate")
        back:SetSize(126, 20)
        if standaloneWindow.CloseButton then back:SetPoint("RIGHT", standaloneWindow.CloseButton, "LEFT", -6, 0)
        else back:SetPoint("TOPRIGHT", -28, -3) end
        back:SetText(L.backToInventory)
        back:SetScript("OnClick", function()
            local owner = Flux.AccountInventory
            if owner and type(owner.Open) == "function" and owner.Open() then standaloneWindow:Hide() end
        end)
    end
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames + 1] = standaloneWindow:GetName() end
end

local function Build(parent)
    panel = CreateFrame("Frame", nil, parent)
    panel:Hide()
    panel:SetAllPoints(parent)
    panel:SetScript("OnShow", function()
        if refreshWhenShown then
            refreshWhenShown = nil
            Refresh()
        end
    end)
    controls = {}
    local content = CreateFrame("Frame", nil, panel)
    content:SetAllPoints(panel)
    controls.grid = BuildBrowser(content)
    local function Button(caption, width, x, y, click, point)
        local button = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
        button:SetSize(width, 22)
        button:SetPoint(point or "TOPLEFT", x, y)
        button:SetText(caption)
        button:SetScript("OnClick", click)
        return button
    end
    local function FindOffer(policy)
        if Stockpile.GetPolicy(policy.itemID) ~= policy or not policy.enabled or searching
            or not ValidPriceCap(policy.hardCap) then return end
        if selected ~= policy.itemID then Select(policy) end
        history, showDetails, reviewedPolicy, reviewedOffer = nil, nil, policy, nil
        local logistics = FC.Logistics
        local job = RefreshablePurchase(policy)
        if job and logistics.RefreshStockpilePurchase then
            searching = true
            local function finished(replacement, reason)
                searching = nil
                if not panel:IsVisible() then refreshWhenShown = true; return end
                Refresh()
                panel.status:SetText(replacement and L.purchasePrepared or reason or L.blocked)
            end
            local started, reason = logistics.RefreshStockpilePurchase(job, finished)
            if not started then finished(nil, reason)
            elseif searching then Refresh() end
            return
        end
        local source = policy.acquisitionSource or "auction"
        local inventory = Flux and Flux.Inventory
        local isMerchantOpen = inventory and inventory.IsMerchantOpen
        local merchantOpen = isMerchantOpen and isMerchantOpen() or not isMerchantOpen
            and _G.MerchantFrame and _G.MerchantFrame:IsShown()
        if source ~= "auction" and merchantOpen then
            local vendor = _G.FluxVendorAuto
            if vendor and vendor.EnsureMerchantIndex then vendor.EnsureMerchantIndex(false) end
            Refresh()
            return
        end
        if source == "vendor" then Refresh(); return end
        searching = true
        local function finished()
            searching = nil
            if panel:IsVisible() then Refresh() else refreshWhenShown = true end
        end
        if not FC.Logistics.ScanFinishedPurchasePrice(policy.itemID, PolicyLink(policy), finished, true) then
            finished()
        else
            Refresh()
        end
    end
    local function PreparePurchase(policy, offer, job)
        if Stockpile.GetPolicy(policy.itemID) ~= policy then return end
        local vendor = offer and offer.vendorOffer ~= nil
        local logistics = FC.Logistics
        if not vendor and not logistics.SelectStockpileCheckout then return end
        if not job then
            job = Stockpile.QueueFill(policy, "purchase", offer)
            if not job then panel.status:SetText(L.blocked); return end
        end
        reviewedPolicy, reviewedOffer = nil, nil
        local ready = vendor or logistics.SelectStockpileCheckout(job)
        Refresh()
        panel.status:SetText(vendor and L.vendorQueued or ready and L.purchasePrepared or L.blocked)
    end
    local function BuyPurchase(policy, key, quote)
        local logistics = FC.Logistics
        if Stockpile.GetPolicy(policy.itemID) ~= policy or not logistics.BuyStockpileCheckout then return end
        local started = logistics.BuyStockpileCheckout(key, quote)
        Refresh()
        panel.status:SetText(started and L.purchaseStarted or L.blocked)
    end
    local function PrepareAuctions()
        if searching then return end
        history, showDetails, searching = nil, true, true
        Refresh()
        panel.status:SetText(L.searching)
        local function finished(queued, skipped, stopped)
            searching = nil
            if not panel:IsVisible() then refreshWhenShown = true; return end
            Refresh()
            panel.status:SetText((stopped and Picker.bulkStopped or Picker.bulkQueued):format(queued, skipped))
            if queued > 0 and not stopped and FC.UI and FC.UI.OpenAuctionShopping then
                FC.UI.OpenAuctionShopping(nil, nil, "stockpile")
            end
        end
        if not Stockpile.QueueAuctionReplenishment(finished) then
            searching = nil
            Refresh()
            panel.status:SetText(Picker.bulkNoAuction)
        end
    end
    local function OpenShopping()
        if FC.UI and FC.UI.OpenAuctionShopping then
            FC.UI.OpenAuctionShopping(UIParent, nil, "stockpile")
        end
    end
    local function OrderFills()
        if searching or CursorHasContents() or not controls.hasFillTargets
            or not StaticPopupDialogs or not StaticPopup_Show then return end
        local category = browserFilter
        local key = "FLUX_LOGISTICS_STOCKPILE_BULK_FILL"
        StaticPopupDialogs[key] = StaticPopupDialogs[key] or {
            text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
            timeout = 0, whileDead = true, hideOnEscape = true,
            OnAccept = function(_, data) data.accept() end,
        }
        StaticPopup_Show(key, L.bulkFillReview:format(controls.categoryLabel or L.allCategories), nil, {accept = function()
            if searching or not panel:IsVisible() then return end
            searching, controls.bulkStatus = true, L.bulkFillProgress
            reviewedPolicy, reviewedOffer = nil, nil
            Refresh()
            local function Finished(result)
                searching = nil
                controls.bulkStatus = (result.stopped and L.bulkFillStopped or L.bulkFillQueued):format(result.queued, result.skipped)
                if not panel:IsVisible() then refreshWhenShown = true; return end
                Refresh()
                if OpenAuctionHouse() and not result.stopped and (result.auctionPurchases > 0 or result.crafts > 0) then
                    OpenShopping()
                end
            end
            if not Stockpile.QueueBulkFill(category, Finished) then
                searching, controls.bulkStatus = nil, L.bulkFillUnavailable
                Refresh()
            end
        end})
    end
    local function PrepareTransfer(policy)
        local account = Flux and Flux.AccountInventory
        if Stockpile.GetPolicy(policy.itemID) == policy and policy.enabled and account and account.ReviewStockpileTransfer then
            account.ReviewStockpileTransfer({itemID = policy.itemID, identity = PolicyIdentity(policy)})
        end
    end
    controls.overview = Button(L.overview, 94, 16, -29, function()
        history, showDetails = nil, nil
        Refresh()
    end)
    controls.category = _G.FluxBlizzardDropdown.Create(content, "FluxLogisticsStockpileCategory", 170, {stretch = true})
    controls.category:SetWidth(170)
    controls.category:SetPoint("TOPLEFT", 16, -29)
    controls.category:FluxSetMenu(categoryMenu)
    controls.orderFills = Button(L.orderFillAll, 148, 195, -29, OrderFills)
    controls.historyPrev = Button(PREVIOUS or "Previous", 82, 16, 13, function()
        historyPage = historyPage - 1
        RenderHistory()
    end, "BOTTOMLEFT")
    controls.historyNext = Button(NEXT or "Next", 70, 141, 13, function()
        historyPage = historyPage + 1
        RenderHistory()
    end, "BOTTOMLEFT")
    controls.historyPage = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    controls.historyPage:SetPoint("BOTTOMLEFT", 104, 19)
    panel.status = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.status:SetPoint("TOPLEFT", 16, -337)
    panel.status:SetPoint("RIGHT", -18, 0)
    panel.status:SetJustifyH("LEFT")
    panel.status:SetJustifyV("TOP")
    local function Submenu(label, id, children)
        return {text = label, submenuId = id, submenu = children}
    end
    local function PurchaseActions(policy, apply)
        local recovery = FindUnconfirmedPurchase(policy.itemID)
        if recovery then
            return {{text = FC.L.uncertain, func = function() ReviewUnconfirmedPurchase(recovery) end}}
        end
        local logistics = FC.Logistics
        local key = ("stockpile/%d/%d"):format(policy.itemID, policy.revision)
        local entry, need
        if logistics.GetStockpileCheckout then entry, need = logistics.GetStockpileCheckout(key) end
        local canFind = policy.enabled and ValidPriceCap(policy.hardCap) and not searching
        local canBuy = canFind and not policy.manualOnly and (not policy.buyer or policy.buyer == FC.state.characterKey)
        local quote = need and need.quote
        local cap = quote and Stockpile.GetCurrentPriceLimit(key, quote.quantity)
        local ready = canBuy and entry and need and need.ready and need.mailUsable and Whole(need.toBuy, 1) and quote
            and Whole(quote.quantity, 1) and Whole(quote.totalCopper, 0) and (not cap or quote.totalCopper <= cap)
        local prepared = PreparedPurchase(policy)
        local offer = reviewedPolicy == policy and reviewedOffer
        local pending = entry and (not need or not Whole(need.toBuy, 1)) or not entry and OpenDemand(policy.itemID)
        local canPrepare = canBuy and not pending and not (need and need.stockpileNeedsNewQuote)
            and (entry and logistics.SelectStockpileCheckout or offer and (offer.vendorOffer or logistics.SelectStockpileCheckout))
        local actions = {}
        if ready and logistics.BuyStockpileCheckout then
            local quote = {}
            for field, value in pairs(need.quote) do quote[field] = value end
            quote.jobID, quote.requirementID, quote.planRevision = entry.job.id, entry.id, entry.job.planRevision
            quote.stockpilePriceRevision = Stockpile.GetPurchasePriceRevision(key)
            actions[#actions + 1] = {text = L.buyPurchase:format(quote.quantity, Copper(quote.totalCopper)), func = function()
                BuyPurchase(policy, key, quote)
            end}
        else
            local label = pending and L.purchasePending
                or offer and not entry and (L.preparePurchase .. " ×" .. offer.quantity .. " · " .. Copper(offer.total))
                or L.preparePurchase
            actions[#actions + 1] = {text = label, disabled = not canPrepare, func = function()
                PreparePurchase(policy, not entry and offer or nil, entry and entry.job)
            end}
        end
        if prepared and FC.Queue.Cancel then
            actions[#actions + 1] = {text = L.cancelPreparedPurchase, func = function()
                if Stockpile.GetPolicy(policy.itemID) ~= policy or PreparedPurchase(policy) ~= prepared then return end
                local cancelled = FC.Queue.Cancel(prepared.id)
                Refresh()
                panel.status:SetText(cancelled and L.cancelPreparedPurchaseDone or L.blocked)
            end}
        end
        actions[#actions + 1] = {text = policy.acquisitionSource == "vendor" and L.findVendor or L.find,
            disabled = not canFind, func = function() FindOffer(policy) end}
        local sources = {}
        local source = policy.acquisitionSource or "auction"
        for _, name in ipairs({"auction", "vendor", "either"}) do
            local choice = name
            sources[#sources + 1] = {text = L.acquisitionSources[choice], checked = choice == source,
                func = function() apply("acquisitionSource", choice) end}
        end
        actions[#actions + 1] = Submenu(L.defaultValue:format(L.acquisitionSource, L.acquisitionSources[source]),
            "stockpileAcquisitionSource", sources)
        actions[#actions + 1] = Submenu(L.buyerLabel:format(BuyerLabel(policy)), "stockpilePurchasingCharacter", BuyerMenu(policy, apply))
        return actions
    end
    local function StorageActions(policy, account, apply)
        local actions = {}
        if policy.enabled and account and type(account.ReviewStockpileTransfer) == "function" then
            local facts = Stockpile.GetFacts(policy, browserSnapshot, nil, false, true)
            actions[#actions + 1] = {text = L.prepareTransfer, disabled = not facts or (facts.transferable or 0) == 0,
                func = function() PrepareTransfer(policy) end}
        end
        for _, field in ipairs({"destination", "overflow"}) do
            local children, label = DestinationMenu(policy, field, apply)
            actions[#actions + 1] = Submenu(L.defaultValue:format(L[field], label), "stockpile" .. field, children)
        end
        return actions
    end
    local function PolicyActions(policy, account, apply)
        local actions = {}
        local function Choices(key, labels, list, selectedValue)
            local children = {}
            for _, value in ipairs(list) do
                local choice = value
                children[#children + 1] = {text = labels[choice], checked = choice == selectedValue,
                    func = function() apply(key, choice) end}
            end
            return children, labels[selectedValue]
        end
        local price, priceLabel = Choices("priceMode", L.price, {"fixed", "market", "historical", "manual"}, policy.priceMode)
        actions[#actions + 1] = Submenu(L.defaultValue:format(L.priceMode, priceLabel or L.price.fixed), "stockpilePriceMode", price)
        if policy.priceMode == "market" then
            local reference, label = Choices("referenceProvider", L.referenceSource, {"inherit", "live", "auctionator", "tsm"},
                policy.referenceProvider or "inherit")
            actions[#actions + 1] = Submenu(L.reference:format(label), "stockpileMarketReference", reference)
        end
        local limits = {}
        for _, name in ipairs({"minimum", "maximum", "sessionQuantity", "sessionCopper", "budget", "minimumReserve",
            "manualReference", "belowPercent", "priority"}) do
            local key, label = name, L.numeric[name]
            if policy[key] ~= nil then label = L.defaultValue:format(label, policy[key]) end
            limits[#limits + 1] = {text = label, func = function() EditNumber(policy, key) end}
        end
        actions[#actions + 1] = Submenu(L.limits, "stockpileLimits", limits)
        local uses = {}
        for _, name in ipairs({"manualOnly", "allowCrafting", "allowRestock", "allowSelling", "allowDisenchant",
            "countIncoming", "countReserved"}) do
            local key = name
            local enabled = policy[key] == true or key == "allowCrafting" and policy[key] ~= false
            uses[#uses + 1] = {text = L.switches[key], checked = enabled, func = function() apply(key, not enabled) end}
        end
        actions[#actions + 1] = Submenu(L.usage, "stockpileUse", uses)
        local choices = account and account.ListCategories and account.ListCategories() or {}
        if #choices > 0 then
            local policyCategories = {{text = L.automaticCategory, func = function()
                apply("category", ItemCategory(policy.itemID, policy.link))
            end}}
            for _, category in ipairs(choices) do
                local id = category.id
                policyCategories[#policyCategories + 1] = {text = category.name, checked = policy.category == id,
                    func = function() apply("category", id) end}
            end
            actions[#actions + 1] = Submenu(L.policyCategory, "stockpilePolicyCategory", policyCategories)
        end
        if policy.category then
            actions[#actions + 1] = {text = L.saveDefaults, func = function()
                if Stockpile.GetPolicy(policy.itemID) ~= policy then return end
                local saved = Stockpile.GetCategoryDefaults(policy.category)
                local defaults = {hardCap = saved and saved.hardCap}
                for _, key in ipairs(CATEGORY_FIELDS) do defaults[key] = policy[key] end
                if Stockpile.SetCategoryDefaults(policy.category, defaults, true) then panel.status:SetText(L.defaultsSaved) end
            end}
        end
        return actions
    end
    openFill = function(policy)
        if Stockpile.GetPolicy(policy.itemID) ~= policy then return end
        local recovery = FindUnconfirmedPurchase(policy.itemID)
        if recovery then ReviewUnconfirmedPurchase(recovery); return end
        if not policy.enabled then return end
        local existing = FC.Logistics.RefreshStockpilePurchase and RefreshablePurchase(policy)
        if existing then
            if existing.goal.stockpileAwaitingQuote and not OpenAuctionHouse() then
                panel.status:SetText(L.purchaseQueued)
            else
                FindOffer(policy)
            end
            return
        end
        local fill, fillReason = Stockpile.GetCraftFill(policy)
        if not fill then
            if fillReason == "no-recipe" then
                if not OpenAuctionHouse() then
                    local source = policy.acquisitionSource
                    local offer = source ~= "auction" and source ~= nil and Stockpile.GetOpportunity(policy)
                    if offer and offer.vendorOffer then
                        PreparePurchase(policy, offer)
                    elseif source == "vendor" then
                        FindOffer(policy)
                    else
                        local job, reason = Stockpile.QueueDeferredPurchase(policy)
                        Refresh()
                        panel.status:SetText(job and L.purchaseQueued or reason == "pending" and L.purchasePending
                            or L.fillReasons[reason] or L.blocked)
                    end
                    return
                end
                local offer = reviewedPolicy == policy and reviewedOffer
                if offer then PreparePurchase(policy, offer) else FindOffer(policy) end
            else
                panel.status:SetText(fillReason == "pending" and L.fillPending or L.fillReasons[fillReason] or L.fillChanged)
            end
            return
        end
        local names = {}
        local getName = C_Item and C_Item.GetItemNameByID or GetItemInfo
        for index, material in ipairs(fill.materials) do
            if index > 5 then
                names[#names + 1] = L.fillOtherMaterials:format(#fill.materials - 5)
                break
            end
            local name = getName and getName(material.itemID)
            names[#names + 1] = L.fillMaterial:format(material.quantity, name or tostring(material.itemID))
        end
        local spend = fill.copper and L.fillSpend:format(Copper(fill.copper)) or L.fillPriceReview
        local title = getName and getName(fill.itemID) or fill.link or tostring(fill.itemID)
        local text = L.fillReview:format(fill.quantity, title, fill.crafter, fill.destination,
            #names > 0 and table.concat(names, "\n") or L.fillOwned, spend)
        if StaticPopupDialogs and StaticPopup_Show then
            local key = "FLUX_LOGISTICS_STOCKPILE_FILL"
            StaticPopupDialogs[key] = StaticPopupDialogs[key] or {
                text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
                timeout = 0, whileDead = true, hideOnEscape = true,
                OnAccept = function(_, data) data.accept() end,
            }
            StaticPopup_Show(key, text, nil, {accept = function()
                local order = Stockpile.QueueFill(policy, "craft", fill)
                Refresh()
                panel.status:SetText(order and L.fillQueued or L.fillChanged)
            end})
        end
    end
    buildTileMenu = function(policy, card)
        local account = Flux and Flux.AccountInventory
        local function Apply(key, value) Edit(policy, key, value) end
        local function OpenDetails(asHistory)
            if Stockpile.GetPolicy(policy.itemID) ~= policy then return end
            if selected ~= policy.itemID then Select(policy) end
            history, showDetails, historyPage, historyIdentity = asHistory, not asHistory, 1, nil
            Refresh()
        end
        local entries = {
            {text = L.editTarget, func = function() EditInlineTarget(card, policy) end},
            Submenu(L.purchases, "stockpilePurchases", PurchaseActions(policy, Apply)),
            Submenu(L.storage, "stockpileStorage", StorageActions(policy, account, Apply)),
            Submenu(L.settings, "stockpileSettings", PolicyActions(policy, account, Apply)),
            {text = L.stockDetails, func = function() OpenDetails(false) end},
        }
        if account and type(account.GetStockpileHistory) == "function" then
            entries[#entries + 1] = {text = L.history, func = function() OpenDetails(true) end}
        end
        entries[#entries + 1] = {text = ActiveTarget(policy) > 0 and L.removeTarget or L.restoreTarget,
            func = function() ToggleTarget(policy) end}
        return entries
    end
    local options = _G.FluxBlizzardDropdown.Create(content, "FluxLogisticsStockpilePolicy", 112, {stretch = true})
    options:SetWidth(112)
    options:SetPoint("TOPRIGHT", -14, -29)
    options:FluxSetText(L.options)
    options:FluxSetMenu(function()
        local entries = {{text = L.showDisabled, checked = showDisabled == true,
            func = function() showDisabled = not showDisabled; Refresh() end},
            {text = Picker.shopping, func = OpenShopping},
            {text = L.prepareAuctions, func = PrepareAuctions, disabled = searching == true},
        }
        local defaults = CategoryDefaultsMenu(browserFilter)
        if #defaults > 0 then
            entries[#entries + 1] = {divider = true}
            local numbers = {}
            entries[#entries + 1] = Submenu(L.categoryDefaults, "stockpileCategoryDefaults", numbers)
            for _, entry in ipairs(defaults) do
                if entry.submenu then
                    entry.text = L.categoryDefaults .. " · " .. entry.text
                    entries[#entries + 1] = entry
                else
                    numbers[#numbers + 1] = entry
                end
            end
        end
        return entries
    end)
end

function Stockpile.Open(item, host, onRelease)
    if not (CreateFrame and Flux and Flux.ItemWindow and _G.FluxBlizzardDropdown) then return false end
    if type(onRelease) ~= "function" then host = nil end
    if host then
        if standaloneWindow then standaloneWindow:Hide() end
    elseif not standaloneWindow then
        BuildWindow()
    end
    local parent = host or standaloneWindow
    if not panel then Build(parent) end
    local release
    if panel:GetParent() ~= parent then
        panel:Hide()
        panel:ClearAllPoints()
        panel:SetParent(parent)
        panel:SetAllPoints(parent)
        release = embeddedRelease
    end
    embeddedRelease = host and onRelease or nil
    if release then release() end

    history, showDetails, historyIdentity, refreshWhenShown, showDisabled = nil, nil, nil, nil, nil
    if not searching then controls.bulkStatus = nil end
    reviewedPolicy, reviewedOffer, stockDirty = nil, nil, true
    updateBrowser(true, true)
    local hasItem = type(item) == "table" and Whole(item.itemID, 1)
    local policy = hasItem and Stockpile.GetPolicy(item.itemID)
    if hasItem then Select(policy) else Refresh() end
    panel:Show()
    if not host then standaloneWindow:Show() end
    if hasItem and host then PromptTarget(policy, item.itemID, item.link) end
    return true
end

if FC.On then
    local updatePending
    local function RefreshOpenPanel()
        if updatePending or not panel then return end
        if not panel:IsVisible() then
            refreshWhenShown = true
            return
        end
        local timer = Flux and Flux.Timer and Flux.Timer.After or C_Timer and C_Timer.After
        if not timer then Refresh(); return end
        updatePending = true
        timer(0, function()
            updatePending = nil
            if panel:IsVisible() then Refresh() else refreshWhenShown = true end
        end)
    end
    FC:On("INVENTORY_CHANGED", function(_, status, context)
        if status and status.handover then
            historyIdentity = nil
        end
        local regions = context and context.regions
        if not regions or regions.bags or regions.bank or regions.warband or regions.mail or status and status.handover then
            stockDirty = true
            RefreshOpenPanel()
        end
    end)
    FC:On("MAIL_STORAGE_STOCK_CHANGED", function()
        stockDirty = true
        RefreshOpenPanel()
    end)
    FC:On("ACCOUNT_STORAGE_TRANSFER_CHANGED", function()
        historyIdentity, stockDirty = nil, true
        RefreshOpenPanel()
    end)
    FC:On("QUEUE_CHANGED", function()
        recoveryDirty = true
        RefreshOpenPanel()
    end)
    FC:On("ACQUISITION_CHANGED", function(_, _, entry)
        if entry and entry.job and Stockpile.GetPurchasePolicyKey(entry.job, entry.itemID) then
            recoveryDirty = true
            RefreshOpenPanel()
        end
    end)
    FC:On("NETWORK_ORDERS_CHANGED", RefreshOpenPanel)
    FC:On("RESTOCK_POLICY_CHANGED", function(_, reason)
        local policy = reason == "merchant" and Stockpile.GetPolicy(selected)
        if policy and policy.acquisitionSource and policy.acquisitionSource ~= "auction" then RefreshOpenPanel() end
    end)
    FC:On("STOCKPILE_CHANGED", function()
        if not panel then return end
        if panel:IsVisible() then updateBrowser() else refreshWhenShown = true end
    end)
    FC:On("READY", function()
        SLASH_FLUXSTOCKPILE1 = "/fluxstockpile"
        SlashCmdList.FLUXSTOCKPILE = function() Stockpile.Open() end
        local account = Flux and Flux.AccountInventory
        if account and account.RegisterStockpileEditor then
            account.RegisterStockpileEditor(Stockpile.Open, ReceiveItem, {width = EDITOR_WIDTH, height = EDITOR_HEIGHT})
        end
    end)
end
