local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local L = FC.L
local ClassicRecipeView = {}
FC.ClassicRecipeView = ClassicRecipeView

local function liveYield(host)
    if host ~= _G.TradeSkillFrame or type(GetTradeSkillSelectionIndex) ~= "function"
        or type(GetTradeSkillInfo) ~= "function" or type(GetTradeSkillNumMade) ~= "function" then return end
    local index = GetTradeSkillSelectionIndex()
    if type(index) ~= "number" or index < 1 then return end
    local name, kind = GetTradeSkillInfo(index)
    if not name or not kind or kind == "header" or kind == "subheader" then return end
    return GetTradeSkillNumMade(index)
end

local function estimatedProfit(view, recipe)
    local profit, inventory = FC.RecipeProfit, FC.InventoryAdapter
    if not (recipe and recipe.outputKind == "item" and profit and FC.Catalog) then return end
    local status = inventory and inventory.GetStatus and inventory.GetStatus()
    if status and status.reliable ~= true then return end
    local catalog = FC.Catalog.Snapshot()
    local observed = catalog.recipesById[recipe.id]
    if not observed or observed.legacyFingerprint ~= recipe.legacyFingerprint then return end
    local revision = profit.Revision(catalog, status)
    if view.quoteID ~= recipe.id or view.quoteRevision ~= revision then
        local quote = profit.Quote(observed, catalog)
        view.quoteID, view.quoteRevision = recipe.id, revision
        view.quoteText = quote and quote.text ~= L.recipeProfitUnknown and quote.text or nil
    end
    return view.quoteText
end

local function paint(view)
    local host = view.host
    if not host or not host:IsVisible() or not view:GetParent():IsVisible() then
        view:Hide()
        return
    end
    local catalog = FC.Catalog
    if catalog and catalog.IsForeignSession and catalog.IsForeignSession() then
        view:Hide()
        return
    end
    local recipe
    if catalog and catalog.GetNativePrioritySelection then
        local _, selected = catalog.GetNativePrioritySelection(host)
        recipe = selected
    end
    if recipe and recipe.outputKind ~= "item" then
        view:Hide()
        return
    end
    local minimum, maximum
    if recipe then
        minimum, maximum = recipe.yieldMin, recipe.yieldMax
        local output = recipe.outputProfile
        if output then
            minimum, maximum = output.outputMin, output.possibleOutputMax or output.outputMax
        end
    else
        minimum, maximum = liveYield(host)
    end
    if type(minimum) ~= "number" or minimum < 1 then
        view:Hide()
        return
    end
    local quantity = type(maximum) == "number" and maximum > minimum
        and L.recipeYieldRange:format(minimum, maximum) or tostring(minimum)
    local profit = estimatedProfit(view, recipe)
    view.output:SetText(view.outputLabel .. "  " .. quantity)
    view.profit:SetText(profit and (L.recipeProfitTooltip .. "  " .. profit) or "")
    view:Show()
end

function ClassicRecipeView.Attach(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:SetHeight(23)
    view:Hide()
    view.outputLabel = L.classicOutputPerCraft or L.itemCount

    local back = view:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0.06, 0.14, 0.16, 0.87)
    local separator = view:CreateTexture(nil, "ARTWORK")
    separator:SetPoint("TOPLEFT")
    separator:SetPoint("TOPRIGHT")
    separator:SetHeight(1)
    separator:SetColorTexture(0.36, 0.51, 0.54, 0.65)

    view.output = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    view.output:SetPoint("LEFT", 8, 0)
    view.output:SetJustifyH("LEFT")
    view.profit = view:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    view.profit:SetPoint("LEFT", view.output, "RIGHT", 10, 0)
    view.profit:SetPoint("RIGHT", -8, 0)
    view.profit:SetJustifyH("RIGHT")

    function view:SetHost(host)
        if self.host == host then return end
        self.host = host
        self:Hide()
        if host then self:Refresh() end
    end

    function view:Refresh()
        if self.pending or not self.host then return end
        self.pending = true
        local function refresh()
            self.pending = nil
            paint(self)
        end
        if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
    end

    return view
end
