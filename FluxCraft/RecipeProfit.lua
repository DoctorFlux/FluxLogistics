local _, FC = ...
local L = FC.L
local RecipeProfit = {}
FC.RecipeProfit = RecipeProfit

local active
local unknown = {text = L.recipeProfitUnknown}

local function positiveWidth(value)
    return not (issecretvalue and issecretvalue(value)) and type(value) == "number"
        and value > 0 and value < math.huge
end

local function clear(row, entry, reinitialized)
    if entry.label and entry.label:IsShown() then entry.label:Hide() end
    if entry.favorite then entry.favorite:Hide() end
    if not reinitialized and row.Label and entry.appliedWidth and row.Label:GetWidth() == entry.appliedWidth then
        row.Label:SetWidth(entry.nativeWidth)
    end
    entry.nativeWidth, entry.appliedWidth, entry.favoriteID = nil, nil, nil
end

local function showProfitHelp(row, entry)
    local value = entry.value
    if not value or not entry.label:IsShown() or not GameTooltip then return end
    if GameTooltip:IsShown() then
        if not (GameTooltip:IsOwned(row) or GameTooltip:IsOwned(row.Label)) then return end
    else
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.recipeProfitTooltip)
    end
    if value == unknown then
        GameTooltip:AddLine(L.recipeProfitUnavailable, 0.92, 0.86, 0.7, true)
    else
        if value.cost then GameTooltip:AddLine(L.recipeProfitMaterials:format(FC.Pricing.FormatCopper(value.cost))) end
        if value.cut then GameTooltip:AddLine(L.recipeProfitFee:format(value.cut * 100), 0.92, 0.86, 0.7, true) end
        if value.expected then GameTooltip:AddLine(value.expected, 0.9, 0.85, 0.72, true) end
    end
    GameTooltip:Show()
end

local function fitTitle(row, entry, profitWidth)
    -- Preserve the native count beside the name and the lock at the right edge.
    local width = row:GetWidth()
    if not positiveWidth(width) then return end
    local titleLeft, rowLeft = row.Label:GetLeft(), row:GetLeft()
    local left = titleLeft and rowLeft and math.max(0, titleLeft - rowLeft)
        or (row.SkillUps and row.SkillUps:GetWidth() or 26) + 4
    local count = row.Count and row.Count:IsShown() and row.Count:GetStringWidth() or 0
    local lock = row.LockedIcon and row.LockedIcon:IsShown() and row.LockedIcon:GetWidth() or 0
    local favorite = entry and entry.favorite and entry.favorite:IsShown() and entry.favorite
    local reserve = favorite and favorite:GetWidth() + 2 or 0
    if favorite and entry.favoriteLockWidth ~= lock then
        favorite:SetPoint("RIGHT", row, "RIGHT", -lock - 4, 0)
        entry.favoriteLockWidth = lock
    end
    local available = width - left - count - lock - reserve - 12
    if available < 1 then return end
    local measured = row.Label.GetUnboundedStringWidth and row.Label:GetUnboundedStringWidth()
    if not positiveWidth(measured) then measured = nil end
    local current = row.Label:GetWidth()
    local native = entry and entry.appliedWidth and entry.appliedWidth == current and entry.nativeWidth or current
    -- Some rows are initialized before their anchors settle and acquire a
    -- zero-width title. Measure the text independently of that width.
    if not positiveWidth(native) or measured and native < math.min(measured, 12) then
        native = math.min(available, measured or available)
    end
    local showProfit = positiveWidth(profitWidth) and available - profitWidth >= math.min(56, measured or native)
    local fitted = math.min(math.max(native, measured or 0), showProfit and available - profitWidth or available)
    if current ~= fitted then row.Label:SetWidth(fitted) end
    if entry then
        if fitted ~= native then
            entry.nativeWidth, entry.appliedWidth = native, row.Label:GetWidth()
        else
            entry.nativeWidth, entry.appliedWidth = nil, nil
        end
    end
    return showProfit, lock + reserve
end

local function recipeID(element)
    local data = type(element) == "table" and element.GetData and element:GetData()
    local recipe = data and data.recipeInfo
    if not recipe then return end
    local exact = recipe.learned and type(recipe.recipeID) == "number" and recipe.recipeID or nil
    if issecretvalue and issecretvalue(exact) then exact = nil end
    if Professions and Professions.GetHighestLearnedRecipe then
        recipe = Professions.GetHighestLearnedRecipe(recipe) or recipe
    end
    if recipe.learned and type(recipe.recipeID) == "number" then return recipe.recipeID, true, exact end
    return nil, true, exact
end

local function refreshFavorites(state, id)
    if not state.favorite or not state.isActive() then return end
    for _, entry in pairs(state.rows) do
        if entry.favoriteID == id and entry.favorite and entry.favorite:IsShown() then
            FC.RecipeList.PaintFavorite(entry.favorite, state.favorite.read(id) == true)
        end
    end
end

local function fittedProfit(state, row, id, value, initialized, favoriteID)
    local entry = state.rows[row]
    if entry and entry.id ~= id then
        clear(row, entry, initialized)
        entry.id, entry.value = id, nil
    elseif entry and initialized then
        -- Blizzard remeasures the title even when a pooled row keeps the same recipe.
        entry.nativeWidth, entry.appliedWidth = nil, nil
    end
    local enabled = favoriteID and state.favorite and state.favorite.allowed()
    if enabled then
        if not entry then entry = {id = id}; state.rows[row] = entry end
        if not entry.favorite then
            entry.favorite = FC.RecipeList.CreateFavoriteButton(row, function()
                local id = entry.favoriteID
                if not id or not state.isActive() or not state.favorite.allowed() then return end
                if row.GetElementData then
                    local _, _, currentID = recipeID(row:GetElementData())
                    if currentID ~= id then return end
                end
                state.favorite.toggle(id)
                refreshFavorites(state, id)
            end)
        end
        entry.favoriteID = favoriteID
        FC.RecipeList.PaintFavorite(entry.favorite, state.favorite.read(favoriteID) == true)
        entry.favorite:Show()
    elseif entry and entry.favorite then
        entry.favoriteID = nil
        entry.favorite:Hide()
    end
    if not value then
        if enabled or not positiveWidth(row.Label:GetWidth()) then fitTitle(row, entry) end
        return
    end
    if not entry then
        entry = {}
        state.rows[row] = entry
    end
    if not entry.label then
        entry.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        entry.label:SetJustifyH("RIGHT")
        if row.HookScript then row:HookScript("OnEnter", function() showProfitHelp(row, entry) end) end
    end
    local label = entry.label
    if not entry.value or entry.value.text ~= value.text then
        label:SetText(value.text)
        if value == unknown then label:SetTextColor(0.60, 0.60, 0.60)
        else label:SetTextColor(1, 1, 1) end
    end
    entry.value, entry.id = value, id

    local showProfit, lock = fitTitle(row, entry, label:GetStringWidth())
    if not showProfit then
        if label:IsShown() then label:Hide() end
        return
    end
    if entry.lockWidth ~= lock then
        label:ClearAllPoints()
        label:SetPoint("RIGHT", row, "RIGHT", -lock - 4, 0)
        entry.lockWidth = lock
    end
    if not label:IsShown() then label:Show() end
end

function RecipeProfit.Quote(recipe, catalog)
    if not recipe or recipe.learned ~= true or recipe.completeness ~= "complete"
        or type(recipe.yield) ~= "number" or recipe.yield < 1 then return unknown end
    local _, context = FC.Logistics.Preview({
        recipeId = recipe.id, quantity = recipe.yield, intent = "additional",
        previewOnly = true, inspectUnavailable = true,
        limits = {states = 600, craftChoices = 20, depth = 16},
    }, catalog)
    local projection = type(context) == "table" and context.projection
    if not projection then return unknown end
    local value = projection.estimatedProfit
    local cost = projection.manufacturingEstimate
    if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return unknown, cost end
    local coins = FC.Pricing.FormatProfit(value)
    local percent = FC.Pricing.FormatProfitPercent(projection.profitOnCostPercent)
    return {
        text = percent and L.recipeProfitWithPercent:format(coins, percent) or coins,
        cut = projection.saleAssumptions and projection.saleAssumptions.cutRate,
        cost = cost,
        expected = FC.Pricing.ExpectedOutputText(projection),
    }, cost
end

local function visible(state)
    return active == state and state.isActive() and state.recipeList:IsVisible()
end

local function read(source, method)
    local getter = source and source[method]
    return type(getter) == "function" and getter() or false
end

function RecipeProfit.Revision(catalog, status)
    local settings = FC.Logistics.GetSettings()
    local inventory = FC.InventoryAdapter
    local market = FC.MarketAdapter or FC.AuctionatorAdapter
    local policy = Flux and Flux.RestockPolicy
    local restock = FluxRestock and FluxRestock.Inv
    local bank = restock and restock.Bank
    local vendor = FluxVendorAuto
    local auctionator = Auctionator and Auctionator.API and Auctionator.API.v1
    local parts = {
        catalog.revision or 0, catalog.characterKey or false, catalog.build or false,
        read(inventory, "GetRevision"), status and status.reliable == true or false,
        read(FC.Queue, "GetRevision"), read(market, "GetRevision"), read(FC.Logistics, "GetAuctionDepthRevision"),
        read(FC.Essences, "GetRevision"),
        auctionator and type(auctionator.GetAuctionPriceByItemID) == "function" or false,
        TSM_API and type(TSM_API.GetCustomPriceValue) == "function" or false,
        read(policy, "GetRevision"), read(bank, "GetGeneration"), read(bank, "IsLive"),
        read(restock, "IsMerchantOpen"), read(vendor, "GetMerchantIndexGeneration"),
        read(vendor, "IsMerchantIndexBuildPending"),
        settings.provider or "auto", settings.allowFallback == true, settings.objective or "value",
    }
    for index, value in ipairs(parts) do parts[index] = tostring(value) end
    return table.concat(parts, "\031")
end

local function rebuildViewport(state)
    local ids, rows, indices = {}, {}, {}
    state.viewportDirty = false
    state.scrollBox:ForEachFrame(function(row, element)
        local id, isRecipe, favoriteID = recipeID(element)
        if not isRecipe or not row.Label then return end
        if id then
            local group = rows[id]
            if not group then
                group = {}
                rows[id], ids[#ids + 1] = group, id
                indices[id] = #ids
            end
            group[#group + 1] = row
        end
        local cached = id and state.cached[id]
        fittedProfit(state, row, id, cached and cached.value, nil, favoriteID)
    end)
    state.viewportIds, state.viewportRows, state.viewportIndices = ids, rows, indices
    state.cursor = 1
end

local function nextRecipe(state)
    local ids = state.viewportIds
    while state.cursor <= #ids do
        local id = ids[state.cursor]
        local cached = state.cached[id]
        if not cached or cached.epoch ~= state.epoch then return id end
        state.cursor = state.cursor + 1
    end
end

local function cacheProfit(state, id, catalog)
    if not state.cached[id] then
        if state.cacheSize >= 80 then
            -- Drop older scroll results without resolving native row identities again.
            local visibleCache, outputs, count = {}, {}, 0
            for _, current in ipairs(state.viewportIds) do
                local cached = state.cached[current]
                if cached then
                    visibleCache[current] = cached
                    if cached.itemID then outputs[cached.itemID] = true end
                    count = count + 1
                end
            end
            state.cached, state.outputs, state.cacheSize = visibleCache, outputs, count
        end
        state.cacheSize = state.cacheSize + 1
    end
    local recipe = catalog.recipesById[id]
    local itemID = recipe and recipe.outputItemID
    local value = RecipeProfit.Quote(recipe, catalog)
    if itemID then state.outputs[itemID] = true end
    state.cached[id] = {value = value, epoch = state.epoch, itemID = itemID}
    if not state.viewportDirty then
        local rows = state.viewportRows[id]
        if rows then
            for _, row in ipairs(rows) do
                local entry = state.rows[row]
                fittedProfit(state, row, id, value, nil, entry and entry.favoriteID)
            end
        end
    end
end

local function schedule(state)
    if state.scheduled or not visible(state) then return end
    state.scheduled = true
    C_Timer.After(0, function()
        state.scheduled = false
        if not visible(state) then return end
        local status = read(FC.InventoryAdapter, "GetStatus")
        local canPrice = not status or status.reliable
        local catalog = canPrice and FC.Catalog.Snapshot()
        -- Only skip the revision read when a stable viewport has another quote
        -- after this one. The final quote still samples before pricing.
        local laterID = state.refreshing and not state.viewportDirty and state.viewportIds[state.cursor + 1]
        local later = laterID and state.cached[laterID]
        local intermediate = laterID and (not later or later.epoch ~= state.epoch)
        local current = canPrice and not intermediate and RecipeProfit.Revision(catalog, status)
        local newEpoch = canPrice and not state.refreshing and state.revision ~= current
        -- Finish the current viewport's pending quotes before consuming repeated revisions.
        if newEpoch then
            state.epoch, state.revision = state.epoch + 1, current
        end
        if newEpoch or state.viewportDirty then rebuildViewport(state) end
        if not canPrice then return end
        local id = nextRecipe(state)
        if id then
            state.cursor = state.cursor + 1
            cacheProfit(state, id, catalog)
        end
        state.refreshing = nextRecipe(state) ~= nil
        if state.refreshing or state.revision ~= current then schedule(state) end
    end)
end

local function refreshViewport(state)
    state.viewportDirty = true
    schedule(state)
end

function RecipeProfit.Hide()
    if active then
        active.viewportDirty = true
        for row, entry in pairs(active.rows) do clear(row, entry) end
    end
end

function RecipeProfit.Refresh(force)
    if not active then return end
    if force then active.revision = nil end
    schedule(active)
end

function RecipeProfit.ItemDataLoaded(itemID)
    if not active or type(itemID) ~= "number" or (issecretvalue and issecretvalue(itemID)) then return end
    if not active.outputs[itemID] then return end
    local catalog = FC.Catalog.Snapshot()
    local affected = false
    local ids = catalog.byOutput and catalog.byOutput[itemID]
    for _, id in ipairs(ids or {}) do
        local cached = active.cached[id]
        if cached then
            cached.epoch, affected = nil, true
            local index = active.viewportIndices[id]
            if index then active.cursor = math.min(active.cursor, index) end
        end
    end
    if affected then schedule(active) end
    return affected
end

function RecipeProfit.Attach(recipeList, isActive, favorite)
    local scrollBox = recipeList and recipeList.ScrollBox
    if not scrollBox or not scrollBox.ForEachFrame or not C_Timer or not C_Timer.After
        or not ScrollUtil or not ScrollUtil.AddInitializedFrameCallback
        or not ScrollUtil.AddReleasedFrameCallback then return end
    if active and active.recipeList == recipeList then return end
    RecipeProfit.Hide()
    local state = {
        recipeList = recipeList, scrollBox = scrollBox, isActive = isActive,
        rows = {}, cached = {}, outputs = {}, cacheSize = 0, epoch = 0,
        viewportDirty = true, viewportIndices = {}, favorite = favorite,
    }
    active = state
    ScrollUtil.AddInitializedFrameCallback(scrollBox, function(_, row, element)
        if not visible(state) then return end
        local id, isRecipe, favoriteID = recipeID(element)
        if not isRecipe and row.GetElementData then id, isRecipe, favoriteID = recipeID(row:GetElementData()) end
        if not isRecipe or not row.Label then
            local entry = state.rows[row]
            if entry then
                clear(row, entry, true)
                refreshViewport(state)
            end
            return
        end
        local cached = id and state.cached[id]
        fittedProfit(state, row, id, cached and cached.value, true, favoriteID)
        refreshViewport(state)
    end, state)
    ScrollUtil.AddReleasedFrameCallback(scrollBox, function(_, row)
        local entry = state.rows[row]
        if entry then clear(row, entry) end
        refreshViewport(state)
    end, state)
    recipeList:HookScript("OnHide", function()
        if active == state then RecipeProfit.Hide() end
    end)
    recipeList:HookScript("OnShow", function() refreshViewport(state) end)
    recipeList:HookScript("OnSizeChanged", function() refreshViewport(state) end)
    if scrollBox.HookScript then scrollBox:HookScript("OnSizeChanged", function() refreshViewport(state) end) end
    if favorite then
        local events = CreateFrame("Frame")
        if pcall(events.RegisterEvent, events, "TRADE_SKILL_FAVORITES_CHANGED") then
            events:SetScript("OnEvent", function(_, _, id) if visible(state) then refreshFavorites(state, id) end end)
        end
    end
    local vendor = FluxVendorAuto
    if vendor and vendor.RegisterMerchantIndexListener then
        vendor.RegisterMerchantIndexListener(function()
            if active == state then RecipeProfit.Refresh(true) end
        end)
    end
    schedule(state)
end
