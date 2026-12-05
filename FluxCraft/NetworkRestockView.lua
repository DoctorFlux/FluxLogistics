local _, FC = ...
local View = {}
FC.NetworkRestockView = View
if FC.disabled and FC.enchantingTarget ~= "retail" then return end

local L, Restock = FC.L.network, FC.NetworkRestock
local fallbackIcon = "Interface\\Icons\\INV_Misc_QuestionMark"
local headingHeight = 16

local function label(parent, font)
    local field = parent:CreateFontString(nil, "OVERLAY", font)
    field:SetWordWrap(false)
    return field
end

local function hideTooltip(control)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(control) then GameTooltip:Hide() end
end

local function showHint(control, text)
    if not GameTooltip then return end
    GameTooltip:SetOwner(control, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

function View.IsAvailable()
    local grid = _G.FluxConsumablesGridUI
    return grid and grid.SetupCellChrome and grid.ApplyCellCountDisplay and grid.SetCellCountLabelsVisible
end

local function closeEditor(grid, cell)
    local target = cell.target
    if not target:IsShown() then return end
    target:Hide()
    target:ClearFocus()
    grid.SetCellCountLabelsVisible(cell, true)
end

local function createTile(panel, grid, scroll)
    local cell = CreateFrame("Button", nil, panel, grid.backdropTemplate)
    grid.SetupCellChrome(cell, {itemId = 1})
    local bank = cell._bankBtn
    bank:RegisterForClicks("LeftButtonUp")
    bank:SetScript("OnClick", function()
        if not cell.row or not cell.actor then return end
        local value = Restock.Value(cell.profile, cell.row, "countBank")
        if value ~= nil then Restock.Edit(cell.actor, cell.row.key, "countBank", not value) end
    end)
    bank:SetScript("OnEnter", function(self) showHint(self, L.restockCountBankHint) end)
    bank:SetScript("OnLeave", hideTooltip)
    bank:SetScript("OnHide", hideTooltip)
    local status = label(cell, "GameFontHighlightSmall")
    status:SetPoint("TOPRIGHT", -3, -25)
    cell.status = status

    local target = cell.editBox
    cell.target = target
    target:ClearAllPoints()
    target:SetPoint("BOTTOM", cell, "BOTTOM", 0, 2)
    target:SetScript("OnEscapePressed", function() closeEditor(grid, cell) end)
    target:SetScript("OnEditFocusLost", function() closeEditor(grid, cell) end)
    target:SetScript("OnEnterPressed", function(self)
        local row, actor, value = cell.row, cell.actor, tonumber(self:GetText())
        closeEditor(grid, cell)
        if row and actor and value then Restock.Edit(actor, row.key, "target", value) end
    end)

    cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    cell:SetScript("OnClick", function(self)
        if not self.row or self.row.target == nil then return end
        if target:IsShown() then closeEditor(grid, self); return end
        hideTooltip(self)
        target:SetText(tostring(Restock.Value(self.profile, self.row, "target")))
        target:Show()
        target:SetFocus()
        target:HighlightText()
        grid.SetCellCountLabelsVisible(self, false)
    end)
    cell:SetScript("OnEnter", function(self)
        if not self.row or not GameTooltip or target:IsShown() then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.row.itemID and GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.row.itemID)
        elseif self.row.itemID then GameTooltip:SetHyperlink("item:" .. self.row.itemID)
        else GameTooltip:SetText(self.name) end
        GameTooltip:AddLine(self.source, 0.9, 0.8, 0.58, true)
        if self.row.charges then GameTooltip:AddLine(L.restockCharges) end
        if self.pending then GameTooltip:AddLine(L.restockPending, 1, 0.8, 0.3) end
        if self.conflict then GameTooltip:AddLine(L.restockEditConflict, 1, 0.75, 0.4, true) end
        GameTooltip:AddLine(L.restockEditTarget, 0.82, 0.82, 0.82, true)
        GameTooltip:Show()
    end)
    cell:SetScript("OnLeave", hideTooltip)
    cell:SetScript("OnHide", function(self)
        closeEditor(grid, self)
        hideTooltip(self)
    end)
    cell:EnableMouseWheel(true)
    cell:SetScript("OnMouseWheel", scroll)
    return cell
end

function View.New(parent, width, scroll)
    local grid = _G.FluxConsumablesGridUI
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints()
    local measure = CreateFrame("Frame", nil, panel)
    grid.SetupCellChrome(measure, {withBackdrop = false, showBank = false})
    measure:Hide()
    return {frame = panel, lines = {}, grid = grid, measure = measure, sizes = {}, scroll = scroll,
        width = width - grid.GRID_INSET * 2, height = parent:GetHeight() - grid.GRID_INSET * 2}
end

local function measureTile(view, entry, profile)
    local row = entry.row
    local target = Restock.Value(profile, row, "target")
    local countBank = row.bankCount ~= nil and Restock.Value(profile, row, "countBank") or false
    local cached = view.sizes[row.key]
    if cached and cached.bags == row.bagCount and cached.bank == row.bankCount
        and cached.target == target and cached.countBank == countBank then return cached end
    local grid, measure = view.grid, view.measure
    grid.ApplyCellCountDisplay(measure, row.bagCount or "?", row.bankCount or 0, target, countBank)
    local size = {width = measure._layoutWidth, height = measure._layoutHeight,
        bags = row.bagCount, bank = row.bankCount, target = target, countBank = countBank}
    view.sizes[row.key] = size
    return size
end

function View.Rows(view, entries, profile)
    if profile ~= view.profile then
        view.profile, view.sizes = profile, {}
    end
    local rows, line = {}
    for _, entry in ipairs(entries) do
        local size = entry.row.target ~= nil and measureTile(view, entry, profile)
        if not line or line.title ~= entry.source or size and line.width + size.width > view.width then
            line = {title = entry.source, entries = {}, width = 0, height = size and 0 or 18}
            rows[#rows + 1] = line
        end
        if size then
            line.entries[#line.entries + 1] = {entry = entry, x = line.width}
            line.width = line.width + size.width + view.grid.GAP
            line.height = math.max(line.height, size.height)
        end
    end
    return rows
end

local function headingSpace(view, row, previous)
    if not previous then return headingHeight end
    if row.title ~= previous.title then return view.grid.SECTION_GAP + headingHeight end
    return 0
end

function View.Page(view, rows, offset)
    local start, height = #rows, headingHeight
    for index = #rows, 1, -1 do
        local row, following = rows[index], rows[index + 1]
        local added = row.height + (following and headingSpace(view, following, row) or 0)
        if height + added > view.height then break end
        start, height = index, height + added
    end
    local maxOffset = math.max(0, start - 1)
    offset = math.max(0, math.min(offset, maxOffset))
    local count, previous = 0, nil
    height = 0
    for index = offset + 1, #rows do
        local row = rows[index]
        height = height + headingSpace(view, row, previous) + row.height
        if count > 0 and height > view.height then break end
        count, previous = count + 1, row
    end
    return offset, count, maxOffset
end

local function paintTile(grid, cell, actor, profile, entry)
    local row = entry and entry.row
    if not (actor and cell.actor and actor.key == cell.actor.key and row and cell.row and row.key == cell.row.key) then
        closeEditor(grid, cell)
        hideTooltip(cell)
    end
    cell.actor, cell.row, cell.profile = actor, row, profile
    cell:SetShown(row ~= nil)
    if not row then return end
    cell.source, cell.name = entry.source, entry.name
    local target, pending, conflict = Restock.Value(profile, row, "target")
    local countBank, bankPending, bankConflict = Restock.Value(profile, row, "countBank")
    cell._bankBtn:SetShown(countBank ~= nil)
    cell._bankTex:SetDesaturated(not countBank)
    cell._bankTex:SetAlpha(countBank and 1 or 0.3)
    pending, conflict = pending or bankPending, conflict or bankConflict
    local displayCountBank = countBank and row.bankCount ~= nil
    cell.pending, cell.conflict, cell._countBank = pending, conflict, displayCountBank
    cell.status:SetText(pending and "|cffffcc55…|r" or conflict and "|cffffae66!|r" or "")
    local getIcon = C_Item and C_Item.GetItemIconByID or GetItemIcon
    cell._icon:SetTexture(row.icon or row.itemID and getIcon and getIcon(row.itemID) or fallbackIcon)
    cell._icon:SetDesaturated(row.enabled == false)
    if cell.have ~= row.bagCount or cell.bank ~= row.bankCount or cell.displayTarget ~= target
        or cell.displayCountBank ~= displayCountBank then
        cell.have, cell.bank, cell.displayTarget, cell.displayCountBank = row.bagCount, row.bankCount, target, displayCountBank
        grid.ApplyCellCountDisplay(cell, row.bagCount or "?", row.bankCount or 0, target, displayCountBank)
        if cell.target:IsShown() then grid.SetCellCountLabelsVisible(cell, false) end
    end
end

function View.Paint(view, actor, profile, data, offset, count)
    if not view then return end
    view.frame:SetShown(data ~= nil)
    local panel, grid = view.frame, view.grid
    local inset = grid.GRID_INSET
    for index = #view.lines + 1, count do
        local line = {cells = {}, header = label(panel, "GameFontNormalSmall"), empty = label(panel, "GameFontDisableSmall")}
        line.header:SetWidth(view.width)
        line.header:SetJustifyH("LEFT")
        line.empty:SetText(L.restockEmptyPreset)
        view.lines[index] = line
    end
    local y, previous = -inset, nil
    for index, line in ipairs(view.lines) do
        local row = data and index <= count and data[index + offset] or nil
        local heading = row and headingSpace(view, row, previous) or 0
        line.header:SetShown(heading > 0)
        line.empty:SetShown(row ~= nil and #row.entries == 0)
        if row then
            if heading > 0 then
                y = y - (heading - headingHeight)
                line.header:SetPoint("TOPLEFT", inset, y)
                line.header:SetText(row.title)
                y = y - headingHeight
            end
            if #row.entries == 0 then line.empty:SetPoint("TOPLEFT", inset, y) end
            for column = #line.cells + 1, #row.entries do
                line.cells[column] = createTile(panel, grid, view.scroll)
            end
        end
        for column, cell in ipairs(line.cells) do
            local slot = row and row.entries[column]
            paintTile(grid, cell, actor, profile, slot and slot.entry)
            if slot then cell:SetPoint("TOPLEFT", inset + slot.x, y) end
        end
        if row then y, previous = y - row.height, row end
    end
end
