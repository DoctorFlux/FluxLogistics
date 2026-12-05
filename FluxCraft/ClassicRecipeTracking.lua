local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local L = FC.L
local Tracking = {}
FC.ClassicRecipeTracking = Tracking

local WIDTH, ROW_HEIGHT, MAX_ROWS = 228, 21, 8
local HEADER_HEIGHT, FOOTER_HEIGHT, GAP = 29, 22, 8
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function number(value)
    if issecretvalue and issecretvalue(value) then return end
    if type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0 then return value end
end

local function validID(id)
    if issecretvalue and issecretvalue(id) then return false end
    return type(id) == "string" and id ~= "" or type(id) == "number" and number(id) ~= nil and id > 0
end

local function character()
    local state = FC.state
    if state and state.ready then return state.char end
end

local function saved()
    local char = character()
    if char and type(char.classicTrackedRecipes) == "table" then return char.classicTrackedRecipes end
end

local function catalogRecipe(id)
    return FC.Catalog and FC.Catalog.Get and FC.Catalog.Get(id)
end

local function trackable(recipe)
    local state = FC.state
    if not (character() and type(recipe) == "table" and validID(recipe.id)
        and recipe.learned == true
        and state.characterKey and recipe.characterKey == state.characterKey
        and state.build and recipe.build == state.build
        and type(recipe.name) == "string" and recipe.name ~= ""
        and type(recipe.reagents) == "table" and #recipe.reagents > 0) then return false end
    local output = FC.CraftOutput
    if recipe.completeness ~= "complete" and not (recipe.blocker == L.catalog.nativeOnly
        and output and output.IsVariableRecipe and output.IsVariableRecipe(recipe)) then return false end
    for _, reagent in ipairs(recipe.reagents) do
        if type(reagent) ~= "table" or (number(reagent.itemID) or 0) == 0
            or (number(reagent.quantity) or 0) == 0 then return false end
    end
    return true
end

function Tracking.CanTrack(recipe)
    return trackable(recipe) and trackable(catalogRecipe(recipe.id))
end

function Tracking.IsTracked(id)
    local records = validID(id) and saved()
    return records and records[id] == true or false
end

local function label(parent, template)
    local font = parent:CreateFontString(nil, "OVERLAY", template)
    font:SetWordWrap(false)
    font:SetJustifyH("LEFT")
    return font
end

local function position(pane)
    local candidate = { _G.FluxObjectiveTrackerViewport, _G.ObjectiveTrackerFrame, _G.QuestWatchFrame, _G.WatchFrame }
    local scale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
    pane:ClearAllPoints()
    for index = 1, 4 do
        local anchor = candidate[index]
        if anchor and (not anchor.IsForbidden or not anchor:IsForbidden())
            and anchor.IsVisible and anchor:IsVisible() and anchor.GetLeft and anchor.GetTop then
            local left, top = anchor:GetLeft(), anchor:GetTop()
            local anchorScale = anchor.GetEffectiveScale and anchor:GetEffectiveScale() or scale
            if left and top and anchorScale > 0 and scale > 0 then
                left, top = left * anchorScale / scale, top * anchorScale / scale
                if left >= WIDTH + GAP and top > HEADER_HEIGHT then
                    pane:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", left - GAP, top)
                    return
                end
            end
        end
    end
    pane:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -34, -245)
end

local function itemInfo(id)
    local lookup = C_Item and C_Item.GetItemInfo or GetItemInfo
    local getIcon = C_Item and C_Item.GetItemIconByID or GetItemIcon
    if lookup then
        local name, _, _, _, _, _, _, _, _, icon = lookup(id)
        return name, icon or getIcon and getIcon(id)
    end
    return nil, getIcon and getIcon(id)
end

local function openTooltip(row)
    if not (GameTooltip and row.title) then return end
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    if row.itemID and GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(row.itemID)
    else
        GameTooltip:SetText(row.title)
        if row.kind == "recipe" and GameTooltip.AddLine then GameTooltip:AddLine(L.openRecipeAction) end
    end
    GameTooltip:Show()
end

local function closeTooltip(row)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(row) then GameTooltip:Hide() end
end

local function hideRow(row)
    closeTooltip(row)
    closeTooltip(row.remove)
    row.kind, row.recipeID, row.itemID, row.required, row.have, row.title = nil, nil, nil, nil, nil, nil
    row:Hide()
end

local function createRow(pane, index)
    local row = CreateFrame("Button", nil, pane)
    row:SetPoint("TOPLEFT", 8, -HEADER_HEIGHT - (index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", -8, -HEADER_HEIGHT - (index - 1) * ROW_HEIGHT)
    row:SetHeight(ROW_HEIGHT)
    row:EnableMouseWheel(true)
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnClick", function(self, mouse)
        if mouse ~= "LeftButton" or self.kind ~= "recipe" or not self:IsVisible()
            or not Tracking.IsTracked(self.recipeID) or (IsModifiedClick and IsModifiedClick()) then return end
        local ui = FC.UI
        if ui and ui.OpenTrackedClassicRecipe then ui.OpenTrackedClassicRecipe(self.recipeID) end
    end)
    row:SetScript("OnMouseWheel", pane.scroll)
    row:SetScript("OnEnter", openTooltip)
    row:SetScript("OnLeave", closeTooltip)
    row.shade = row:CreateTexture(nil, "BACKGROUND")
    row.shade:SetAllPoints()
    row.shade:SetColorTexture(0.42, 0.30, 0.17, 0.27)

    row.heading = label(row, "GameFontNormalSmall")
    row.heading:SetPoint("LEFT", 5, 0)
    row.heading:SetPoint("RIGHT", -23, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetPoint("LEFT", 9, 0)
    row.icon:SetSize(14, 14)
    row.icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    row.count = label(row, "GameFontHighlightSmall")
    row.count:SetJustifyH("RIGHT")
    row.count:SetPoint("RIGHT", -5, 0)
    row.count:SetWidth(58)
    row.reagent = label(row, "GameFontHighlightSmall")
    row.reagent:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
    row.reagent:SetPoint("RIGHT", row.count, "LEFT", -7, 0)

    local remove = CreateFrame("Button", nil, row)
    remove:SetPoint("RIGHT", -2, 0)
    remove:SetSize(20, 20)
    remove:SetNormalFontObject("GameFontNormalSmall")
    remove:SetText("×")
    remove:SetScript("OnClick", function()
        if row.kind == "recipe" and remove:IsVisible() then Tracking.SetTracked(row.recipeID, false) end
    end)
    remove:SetScript("OnEnter", function(button)
        if not (GameTooltip and row.title) then return end
        GameTooltip:SetOwner(button, "ANCHOR_LEFT")
        GameTooltip:SetText((L.recipeTrackedRemove or "Stop tracking %s"):format(row.title))
        GameTooltip:Show()
    end)
    remove:SetScript("OnLeave", closeTooltip)
    row.remove = remove
    return row
end

local function carriedCountReader()
    local inventory = FC.InventoryAdapter
    local status = inventory and inventory.GetStatus and inventory.GetStatus()
    return status and status.ready and status.reliable and inventory.Count
end

local function paintReagent(row, entry, read, counts, newLayout)
    local id = entry.itemID
    local itemName, icon = itemInfo(id)
    row.title = entry.name or itemName or (L.recipeTrackedItem or "Item %s"):format(id)
    row.icon:SetTexture(entry.icon or icon or UNKNOWN_ICON)
    row.reagent:SetText(row.title)
    if read and counts[id] == nil then counts[id] = number(read(id)) or false end
    local have = counts[id] or nil
    if not newLayout and have == row.have then return end
    row.have = have
    row.count:SetText((L.recipeTrackedBagCount or "%s / %d"):format(have == nil and "?" or tostring(have), row.required))
    if have == nil then row.count:SetTextColor(0.65, 0.64, 0.60)
    elseif have < row.required then row.count:SetTextColor(1, 0.46, 0.42)
    else row.count:SetTextColor(0.63, 0.87, 0.59) end
end

local function paintInventory(pane)
    local read, counts = carriedCountReader(), {}
    for index, row in ipairs(pane.rows) do
        if row.kind == "reagent" then
            paintReagent(row, pane.entries[index + pane.offset], read, counts)
        end
    end
end

local function paint(pane)
    local entries = pane.entries
    local displayed = math.min(#entries, MAX_ROWS)
    local lastOffset = #entries - displayed
    pane.offset = math.max(0, math.min(pane.offset, lastOffset))
    pane:SetHeight(HEADER_HEIGHT + displayed * ROW_HEIGHT + (lastOffset > 0 and FOOTER_HEIGHT or GAP))
    pane.footer:SetShown(lastOffset > 0)
    pane.previous:SetEnabled(pane.offset > 0)
    pane.next:SetEnabled(pane.offset < lastOffset)
    pane.range:SetText(("%d–%d / %d"):format(pane.offset + 1, pane.offset + displayed, #entries))

    local read, counts = carriedCountReader(), {}
    pane.itemIDs = {}
    for index = 1, displayed do
        local row = pane.rows[index] or createRow(pane, index)
        pane.rows[index] = row
        local entry = entries[index + pane.offset]
        local reagent = entry.kind == "reagent"
        if row.kind ~= entry.kind or row.recipeID ~= entry.recipeID or row.itemID ~= entry.itemID then
            closeTooltip(row)
            closeTooltip(row.remove)
        end
        row.kind, row.recipeID, row.itemID = entry.kind, entry.recipeID, entry.itemID
        row.required, row.have = entry.required, nil
        row.shade:SetShown(not reagent)
        row.heading:SetShown(not reagent)
        row.remove:SetShown(not reagent)
        row.icon:SetShown(reagent)
        row.reagent:SetShown(reagent)
        row.count:SetShown(reagent)
        if reagent then
            pane.itemIDs[entry.itemID] = true
            paintReagent(row, entry, read, counts, true)
        else
            row.title = entry.name
            row.heading:SetText(row.title)
        end
        row:Show()
    end
    for index = displayed + 1, #pane.rows do hideRow(pane.rows[index]) end
end

local function createPane()
    local pane = CreateFrame("Frame", nil, UIParent)
    pane:SetWidth(WIDTH)
    pane:SetFrameStrata("LOW")
    pane:SetClampedToScreen(true)
    pane.rows, pane.offset = {}, 0
    pane.scroll = function(_, delta)
        if delta == 0 then return end
        pane.offset = pane.offset + (delta < 0 and 1 or -1)
        paint(pane)
    end
    pane:EnableMouseWheel(true)
    pane:SetScript("OnMouseWheel", pane.scroll)
    local background = pane:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.073, 0.063, 0.053, 0.94)
    local edge = pane:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPLEFT")
    edge:SetPoint("TOPRIGHT")
    edge:SetHeight(1)
    edge:SetColorTexture(0.63, 0.46, 0.25, 0.75)
    local title = label(pane, "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -9)
    title:SetPoint("TOPRIGHT", -12, -9)
    title:SetText(L.recipeTrackedHeading or "Tracked recipes")

    pane.footer = CreateFrame("Frame", nil, pane)
    pane.footer:SetPoint("BOTTOMLEFT", 8, 3)
    pane.footer:SetPoint("BOTTOMRIGHT", -8, 3)
    pane.footer:SetHeight(FOOTER_HEIGHT - 3)
    pane.range = label(pane.footer, "GameFontDisableSmall")
    pane.range:SetPoint("LEFT", 4, 0)
    pane.previous = CreateFrame("Button", nil, pane.footer, "UIPanelButtonTemplate")
    pane.previous:SetPoint("RIGHT", -26, 0)
    pane.previous:SetSize(24, 17)
    pane.previous:SetText("▲")
    pane.previous:SetScript("OnClick", function() pane.scroll(nil, 1) end)
    pane.next = CreateFrame("Button", nil, pane.footer, "UIPanelButtonTemplate")
    pane.next:SetPoint("RIGHT")
    pane.next:SetSize(24, 17)
    pane.next:SetText("▼")
    pane.next:SetScript("OnClick", function() pane.scroll(nil, -1) end)

    pane:RegisterEvent("DISPLAY_SIZE_CHANGED")
    pane:RegisterEvent("UI_SCALE_CHANGED")
    pane:RegisterEvent("PLAYER_ENTERING_WORLD")
    pane:RegisterEvent("QUEST_LOG_UPDATE")
    pane:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    pcall(pane.RegisterEvent, pane, "ITEM_DATA_LOAD_RESULT")
    pane:SetScript("OnEvent", function(self, event, itemID, success)
        if not self:IsShown() then return end
        if event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
            if success and self.itemIDs[itemID] then paint(self) end
        else
            position(self)
        end
    end)
    Tracking.pane = pane
    return pane
end

local function refresh()
    local recipes, records = {}, saved() or {}
    local catalog = FC.Catalog
    local snapshot = next(records) and catalog and catalog.Snapshot and catalog.Snapshot()
    local promoted = {}
    for id, tracked in pairs(records) do
        local current = snapshot and snapshot.classicRecipeAliases and snapshot.classicRecipeAliases[id]
        if tracked == true and current and current ~= id and trackable(catalogRecipe(current)) then
            promoted[id] = current
        end
    end
    for previous, current in pairs(promoted) do
        records[previous], records[current] = nil, true
    end
    for id, tracked in pairs(records) do
        local recipe = tracked == true and validID(id) and catalogRecipe(id)
        if trackable(recipe) then recipes[#recipes + 1] = recipe end
    end

    local pane = Tracking.pane
    if #recipes == 0 then
        if pane then
            pane.offset, pane.entries, pane.itemIDs = 0, {}, {}
            for _, row in ipairs(pane.rows) do hideRow(row) end
            pane:Hide()
        end
        return
    end
    table.sort(recipes, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.id) < tostring(b.id)
    end)
    local entries = {}
    for _, recipe in ipairs(recipes) do
        entries[#entries + 1] = {kind = "recipe", recipeID = recipe.id, name = recipe.name}
        for _, reagent in ipairs(recipe.reagents) do
            entries[#entries + 1] = {kind = "reagent", recipeID = recipe.id, itemID = reagent.itemID,
                required = reagent.quantity, name = reagent.name, icon = reagent.icon}
        end
    end
    pane = pane or createPane()
    pane.entries = entries
    paint(pane)
    position(pane)
    pane:Show()
end

function Tracking.SetTracked(id, tracked)
    local char = character()
    if not (char and validID(id) and type(tracked) == "boolean") then return false end
    if tracked and not trackable(catalogRecipe(id)) then return false end
    if Tracking.IsTracked(id) == tracked then return true end
    local records = saved()
    if not records then
        records = {}
        char.classicTrackedRecipes = records
    end
    records[id] = tracked or nil
    refresh()
    FC:Emit("CLASSIC_RECIPE_TRACKING_CHANGED", id, tracked)
    return true
end

FC:On("READY", refresh)
FC:On("CATALOG_CHANGED", refresh)
FC:On("INVENTORY_CHANGED", function()
    local pane = Tracking.pane
    if pane and pane:IsShown() then paintInventory(pane) end
end)
