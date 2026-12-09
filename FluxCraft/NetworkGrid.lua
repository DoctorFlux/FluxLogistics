local _, FC = ...
local Grid = {}
Grid.__index = Grid
FC.NetworkGrid = Grid

local SLOT, GAP = 36, 5
local UNKNOWN = "Interface\\Icons\\INV_Misc_QuestionMark"
local BACKPACK_TEXTURE = "Interface\\Buttons\\Button-Backpack-Up"
local COUNT_FONT = "NumberFontNormal"
local BORDER_TEXTURE = "Interface\\Common\\WhiteIconFrame"
local SELECTED_TEXTURE = "Interface\\Buttons\\UI-ActionButton-Border"

local classicBorders = {
    "BotLeftCorner", "BotRightCorner", "BottomBorder", "LeftBorder",
    "RightBorder", "TopRightCorner", "TopLeftCorner", "TopBorder",
}
local skinnedWindows = setmetatable({}, {__mode = "k"})

function Grid.ApplyBaganatorSkin(window)
    if skinnedWindows[window] then return true end
    local skins = Baganator and Baganator.Skins
    if not skins or type(skins.AddFrame) ~= "function" then return false end
    if not (window.Bg and window.TopTileStreaks and window.CloseButton) then return false end
    local border = window.NineSlice
    if border and not border.GetRegions then return false end
    if not (border and border:GetRegions()) then
        if not (border or window.TitleBg) then return false end
        for _, key in ipairs(classicBorders) do
            if not window[key] then return false end
        end
    end
    -- The default Baganator skin reads the native ButtonFrame regions directly.
    -- The small frame fallback has a different structure and keeps its own art.
    skins.AddFrame("ButtonFrame", window)
    skinnedWindows[window] = true
    return true
end

function Grid.SetWindowTitle(window, title)
    if window.SetTitle then window:SetTitle(title)
    else window.stockTitle:SetText(title) end
end

function Grid.Window(name, title, parent)
    local buttonFrame = ButtonFrameTemplate_HidePortrait and ButtonFrameTemplate_HideButtonBar
    local template = buttonFrame and "ButtonFrameTemplate" or "BasicFrameTemplateWithInset"
    local window = CreateFrame("Frame", name, parent or UIParent, template)
    if buttonFrame then
        ButtonFrameTemplate_HidePortrait(window)
        ButtonFrameTemplate_HideButtonBar(window)
        if window.Inset then window.Inset:Hide() end
    end
    if not window.SetTitle then
        window.stockTitle = window.TitleText or window.TitleContainer and window.TitleContainer.TitleText
        if not window.stockTitle then
            window.stockTitle = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            window.stockTitle:SetPoint("TOPLEFT", 10, -7)
        end
    end
    if not window.CloseButton then
        local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", 0, 0)
        close:SetScript("OnClick", function() window:Hide() end)
        window.CloseButton = close
    end
    Grid.SetWindowTitle(window, title or "")
    if window.HookScript then window:HookScript("OnShow", Grid.ApplyBaganatorSkin) end
    window:Hide()
    return window
end

local function public(value)
    return not (issecretvalue and issecretvalue(value))
end

local PORTRAIT_SIZE = 13
local raceAtlasTokens = {
    earthendwarf = "earthen",
    harronir = "haranir",
    highmountaintauren = "highmountain",
    lightforgeddraenei = "lightforged",
    scourge = "undead",
    zandalaritroll = "zandalari",
}

local function portraitMarkup(atlas)
    return ("|A:%s:%d:%d|a"):format(atlas, PORTRAIT_SIZE, PORTRAIT_SIZE)
end

local function racePortrait(race, sex, getAtlasInfo)
    if not public(race) or not public(sex) or type(race) ~= "string" or race == ""
        or (sex ~= 2 and sex ~= 3) then return end

    local utilities = Syndicator and Syndicator.Utilities
    local getCharacterIcon = utilities and utilities.GetCharacterIcon
    if type(getCharacterIcon) == "function" then
        local portrait = getCharacterIcon(race, sex)
        if public(portrait) and type(portrait) == "string" and portrait ~= "" then
            local atlas = portrait:match("^|A:([^:]+):")
            if not atlas or not getAtlasInfo or getAtlasInfo(atlas) then return portrait end
        end
    end

    if not getAtlasInfo then return end
    local key = race:lower()
    local suffix = "-" .. (raceAtlasTokens[key] or key) .. (sex == 2 and "-male" or "-female")
    local retail = FC.target == "retail" or FC.enchantingTarget == "retail"
    local first = (retail and "raceicon128" or "raceicon") .. suffix
    if getAtlasInfo(first) then return portraitMarkup(first) end
    local second = (retail and "raceicon" or "raceicon128") .. suffix
    if getAtlasInfo(second) then return portraitMarkup(second) end
end

local function classPortrait(class, getAtlasInfo)
    if not public(class) or type(class) ~= "string" then return end
    local atlas = "classicon-" .. class:lower()
    if getAtlasInfo and getAtlasInfo(atlas) then return portraitMarkup(atlas) end
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class:upper()]
    if coords and CreateTextureMarkup then
        return CreateTextureMarkup("Interface\\TargetingFrame\\UI-Classes-Circles", 256, 256,
            PORTRAIT_SIZE, PORTRAIT_SIZE, coords[1], coords[2], coords[3], coords[4])
    end
end

function Grid.CreateCharacterIcon(parent)
    local icon = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    icon:SetSize(16, 16)
    icon:SetJustifyH("CENTER")
    icon:SetJustifyV("MIDDLE")
    icon:Hide()
    return icon
end

function Grid.SetCharacterIcon(icon, actor)
    local getAtlasInfo = C_Texture and C_Texture.GetAtlasInfo or GetAtlasInfo
    local portrait = actor and (racePortrait(actor.race, actor.sex, getAtlasInfo) or classPortrait(actor.class, getAtlasInfo))
    icon:SetText(portrait or "")
    icon:SetShown(portrait ~= nil)
end

local function itemLink(item)
    for _, stock in ipairs(item.stock or {}) do
        if public(stock.link) and type(stock.link) == "string" then return stock.link end
    end
end

local function validIcon(icon)
    if not public(icon) then return false end
    if type(icon) == "number" then return icon > 0 and icon ~= 134400 end
    return type(icon) == "string" and icon ~= "" and icon ~= "0" and icon ~= "134400"
        and not icon:lower():find("inv_misc_questionmark", 1, true)
end

local itemTextures = {}

local function resolveItemTexture(itemID, savedTexture)
    if validIcon(savedTexture) then return savedTexture end
    if not public(itemID) or type(itemID) ~= "number"
        or itemID < 1 or itemID % 1 ~= 0 then return end
    if itemTextures[itemID] then return itemTextures[itemID] end

    local getIcon = C_Item and C_Item.GetItemIconByID or GetItemIcon
    local texture = getIcon and getIcon(itemID)
    if not validIcon(texture) then
        local getInfo = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
        if getInfo then texture = select(5, getInfo(itemID)) end
    end
    if validIcon(texture) then
        itemTextures[itemID] = texture
        return texture
    end
end

Grid.ResolveItemTexture = resolveItemTexture

local function itemIcon(record)
    local itemID = record.item and record.item.itemID
    local texture = resolveItemTexture(itemID, record.icon)
    return texture or validIcon(record.fallbackIcon) and record.fallbackIcon or UNKNOWN
end

function Grid.GetItemQuality(record)
    local quality = record.quality
    if not public(quality) or type(quality) ~= "number" then
        local itemID = record.item and record.item.itemID
        if not itemID then return end
        local itemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        local getQuality = C_Item and C_Item.GetItemQualityByID
        quality = getQuality and getQuality(itemID)
        if itemInfo and (not public(quality) or type(quality) ~= "number") then
            quality = select(3, itemInfo(itemID))
        end
    end
    if public(quality) and type(quality) == "number" and quality >= 0 then return quality end
end

local function colorBorder(border, record, buyCheaper)
    if buyCheaper then border:SetVertexColor(1, 0.25, 0.22, 1); return end
    local quality = Grid.GetItemQuality(record)
    local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    local r, g, b
    if color then
        r, g, b = color.r, color.g, color.b
    elseif quality then
        local getColor = C_Item and C_Item.GetItemQualityColor or GetItemQualityColor
        if getColor then r, g, b = getColor(quality) end
    end
    border:SetVertexColor(r or 0.57, g or 0.57, b or 0.57, quality == 1 and 0.65 or 1)
end

local function paintCraftPrice(button)
    local record = button.record
    local buyCheaper = record.craft and button.buyCheaper
    colorBorder(button.border, record, buyCheaper)
    if record.craft and button.craftLabel then
        if buyCheaper then button.craftLabel:SetTextColor(1, 0.25, 0.22)
        else button.craftLabel:SetTextColor(1, 0.82, 0) end
    end
end

local function quoteCraft(button, fresh)
    local record = button.record
    if not (record and record.getCraftComparison) then return end
    local comparison = record.getCraftComparison(record, fresh)
    button.buyCheaper = comparison and comparison.cheaper == "buy" or nil
    paintCraftPrice(button)
    return comparison
end

local function hideTooltip(tile)
    tile.craftTooltipRecipe = nil
    if GameTooltip and (not GameTooltip.IsOwned or GameTooltip:IsOwned(tile)) then GameTooltip:Hide() end
end

local function showTooltip(tile, previousRecipe)
    local record, tip = tile.record, GameTooltip
    if not record then return end
    if tip then
        local preview = record.craftTooltipPreview and record.craftTooltipPreview(record)
        local recipe = preview and preview.route.recipe
        if previousRecipe and (not recipe or recipe.characterKey ~= previousRecipe.characterKey
            or recipe.recipeId ~= previousRecipe.recipeId or recipe.professionId ~= previousRecipe.professionId) then
            hideTooltip(tile)
            return
        end
        if FC.NetworkCraftTooltip then FC.NetworkCraftTooltip.Clear(tip) end
        local comparison = quoteCraft(tile, true)
        tip:SetOwner(tile, "ANCHOR_RIGHT")
        local link = record.item and (record.craftOutputLink or itemLink(record.item))
        if link then tip:SetHyperlink(link)
        elseif record.item and tip.SetItemByID then tip:SetItemByID(record.item.itemID)
        else tip:SetText(record.text or record.item and record.item.name or "") end
        if preview then record.addCraftTooltip(tip, preview, comparison) end
        tile.craftTooltipRecipe = nil
        if recipe and recipe.characterKey and recipe.recipeId and recipe.professionId then
            tile.craftTooltipRecipe = {characterKey = recipe.characterKey, recipeId = recipe.recipeId,
                professionId = recipe.professionId}
        end
        if not record.tooltip and record.getTooltip then record.tooltip = record.getTooltip(record) end
        if record.tooltip then tip:AddLine(record.tooltip, 0.9, 0.82, 0.64, true) end
        local advice = comparison and FC.Pricing and FC.Pricing.BuyInsteadText(comparison)
        if advice then tip:AddLine(advice, 1, 0.25, 0.22, true) end
        if record.cooldowns and FC.NetworkCooldownView then FC.NetworkCooldownView.AddTooltip(tip, record.cooldowns) end
        tip:Show()
    end
end

local function paintCraftBadge(button, visible)
    if visible and not button.craftLabel then
        local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        label:SetPoint("TOP", 0, -2)
        label:SetText(FC.L.network.craftTile)
        local background = button:CreateTexture(nil, "OVERLAY", nil, -1)
        background:SetPoint("TOPLEFT", 2, -1)
        background:SetPoint("BOTTOMRIGHT", button, "TOPRIGHT", -2, -13)
        background:SetColorTexture(0.1, 0.07, 0.02, 0.9)
        button.craftLabel, button.craftBackground = label, background
    end
    if not button.craftLabel or button.craftShown == visible then return end
    button.craftShown = visible
    button.craftLabel:SetShown(visible)
    button.craftBackground:SetShown(visible)
    if button.requested then
        button.requested:SetPoint("TOPRIGHT", -2, visible and -14 or -2)
    end
end

local function tile(parent, x, y, choose, scroll, rightClick)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(SLOT, SLOT)
    button:SetPoint("TOPLEFT", x, y)
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.06, 0.06, 0.06, 1)
    button.empty = button:CreateTexture(nil, "ARTWORK")
    button.empty:SetSize(22, 22)
    button.empty:SetPoint("TOPLEFT", 4, -4)
    button.empty:SetTexture(BACKPACK_TEXTURE)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("TOPLEFT", 1, -1)
    button.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button.border = button:CreateTexture(nil, "OVERLAY")
    button.border:SetAllPoints()
    button.border:SetTexture(BORDER_TEXTURE)
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button.selected = button:CreateTexture(nil, "OVERLAY")
    button.selected:SetTexture(SELECTED_TEXTURE)
    button.selected:SetBlendMode("ADD")
    button.selected:SetSize(SLOT * 1.5, SLOT * 1.5)
    button.selected:SetPoint("CENTER")
    button.count = button:CreateFontString(nil, "OVERLAY", COUNT_FONT)
    button.count:SetPoint("BOTTOMRIGHT", -3, 3)
    button.count:SetJustifyH("RIGHT")
    if rightClick then
        button.requested = button:CreateFontString(nil, "OVERLAY", COUNT_FONT)
        button.requested:SetPoint("TOPRIGHT", -2, -2)
        button.requested:SetJustifyH("RIGHT")
        button.requested:SetTextColor(1, 0.82, 0)
    end
    button:SetScript("OnClick", function(self, mouseButton)
        if self.record and self.record.freeSlots == nil then choose(self, mouseButton) end
    end)
    if rightClick then button:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    button:SetScript("OnEnter", function(self) showTooltip(self) end)
    button:SetScript("OnLeave", hideTooltip)
    button:SetScript("OnHide", hideTooltip)
    button:EnableMouseWheel(true)
    button:SetScript("OnMouseWheel", function(self, delta)
        local tooltip = FC.NetworkCraftTooltip
        if tooltip and IsShiftKeyDown and IsShiftKeyDown() and tooltip.Scroll(GameTooltip, self, delta) then return end
        scroll(self, delta)
    end)
    return button
end

function Grid.New(parent, columns, rows, choose, scroll, rightClick)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints()
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", scroll)
    return setmetatable({frame = frame, capacity = columns * rows, columns = columns, tiles = {},
        choose = choose, scroll = scroll, rightClick = rightClick}, Grid)
end

local function nextCraftPrice(grid)
    while grid.priceCursor <= #grid.tiles do
        local button = grid.tiles[grid.priceCursor]
        grid.priceCursor = grid.priceCursor + 1
        if button.record and button.record.getCraftComparison and button:IsVisible() then
            quoteCraft(button)
            return true
        end
    end
end

function Grid:ScheduleCraftPrice()
    if self.pricePending or not self.frame:IsVisible() then return end
    if not (C_Timer and C_Timer.After) then
        while nextCraftPrice(self) do end
        return
    end
    self.pricePending = true
    C_Timer.After(0, function()
        self.pricePending = nil
        if self.frame:IsVisible() and nextCraftPrice(self) and self.priceCursor <= #self.tiles then
            self:ScheduleCraftPrice()
        end
    end)
end

function Grid:RefreshCraftPrices()
    self.priceCursor = 1
    self:ScheduleCraftPrice()
end

function Grid:Render(entries, offset, selected, visible, refreshCraftTooltip)
    self.frame:SetShown(visible)
    if not visible then return end
    local slots = math.min(self.capacity, math.max(#self.tiles, #entries - offset))
    local priceVisible
    for index = 1, slots do
        local record = entries[offset + index]
        local button = self.tiles[index]
        if not button then
            local column, row = (index - 1) % self.columns, math.floor((index - 1) / self.columns)
            button = tile(self.frame, column * (SLOT + GAP), -row * (SLOT + GAP), self.choose, self.scroll, self.rightClick)
            self.tiles[index] = button
        end
        local previous = button.record
        if previous and (not record or previous.key ~= record.key or previous.craft ~= record.craft
            or previous.crafterKey ~= record.crafterKey or previous.professionID ~= record.professionID) then
            hideTooltip(button)
            button.buyCheaper = nil
        end
        button.record = record
        button:SetShown(record ~= nil)
        local item, free = record and record.item, record and record.freeSlots
        button.icon:SetShown(item ~= nil)
        button.border:SetShown(item ~= nil or free ~= nil)
        button.empty:SetShown(free ~= nil)
        paintCraftBadge(button, not not (record and record.craft))
        if FC.NetworkCooldownView then FC.NetworkCooldownView.PaintTile(button) end
        if item then
            button.icon:SetTexture(itemIcon(record))
            paintCraftPrice(button)
        end
        if record and record.getCraftComparison then priceVisible = true end
        local count = free or record and record.count
        button.count:SetText(count ~= nil and (tostring(count) .. (record.freeSlotsPartial and "+" or "")) or "")
        if button.requested then
            local requested = record and record.requested
            button.requested:SetText(requested and requested > 0 and tostring(requested) or "")
        end
        button.selected:SetShown(record ~= nil and selected ~= nil and record.key == selected)
        button:EnableMouse(record ~= nil)
        if refreshCraftTooltip == true and record and record ~= previous and button.craftTooltipRecipe
            and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsShown() and GameTooltip:IsOwned(button)
            and button:IsVisible() then
            FC.NetworkCraftTooltip.PreserveScroll(GameTooltip, button, function()
                showTooltip(button, button.craftTooltipRecipe)
            end)
        end
    end
    if priceVisible then self:RefreshCraftPrices() end
end
