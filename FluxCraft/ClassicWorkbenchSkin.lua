local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local Skin = {}
FC.ClassicWorkbenchSkin = Skin

local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local EDGE_ART = "Interface\\AddOns\\_FluxUI\\Texture\\borders\\VoxelTint.tga"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local graphSkinned = setmetatable({}, {__mode = "k"})

local function fill(region, r, g, b, a)
    if region.SetColorTexture then region:SetColorTexture(r, g, b, a)
    else region:SetTexture(r, g, b, a) end
end

local function paint(parent, layer, sublevel, r, g, b, a)
    local region = parent:CreateTexture(nil, layer, nil, sublevel)
    fill(region, r, g, b, a)
    return region
end

local function gradient(parent, layer, sublevel, low, high)
    local texture = parent:CreateTexture(nil, layer, nil, sublevel)
    if texture.SetGradient and CreateColor then
        -- Gradient stops tint the source texture. A dark source multiplies the colors again.
        texture:SetTexture(WHITE)
        local from = CreateColor(low[1], low[2], low[3], 1)
        local to = CreateColor(high[1], high[2], high[3], 1)
        if pcall(texture.SetGradient, texture, "VERTICAL", from, to) then return texture end
    end
    fill(texture, (low[1] + high[1]) / 2, (low[2] + high[2]) / 2, (low[3] + high[3]) / 2, 1)
    return texture
end

local function band(parent, texture, x, y, height, right)
    texture:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    texture:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -right, y)
    texture:SetHeight(height)
end

local function frameEdge(parent, layer, sublevel, inset, r, g, b, a)
    local top = paint(parent, layer, sublevel, r, g, b, a)
    band(parent, top, inset, -inset, 1, inset)
    local bottom = paint(parent, layer, sublevel, r * 0.62, g * 0.62, b * 0.62, a)
    bottom:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", inset, inset)
    bottom:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
    bottom:SetHeight(1)
    local left = paint(parent, layer, sublevel, r * 0.80, g * 0.80, b * 0.80, a)
    left:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
    left:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", inset, inset)
    left:SetWidth(1)
    local right = paint(parent, layer, sublevel, r * 0.68, g * 0.68, b * 0.68, a)
    right:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -inset, -inset)
    right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
    right:SetWidth(1)
end

local function circle(parent, texture, size)
    texture:SetSize(size, size)
    texture:SetPoint("CENTER", parent, "CENTER")
    if parent.CreateMaskTexture and texture.AddMaskTexture then
        local mask = parent:CreateMaskTexture()
        mask:SetAllPoints(texture)
        mask:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        texture:AddMaskTexture(mask)
    end
end

function Skin.Attach(dock)
    local backdrop = gradient(dock, "BACKGROUND", -7, {0.046, 0.040, 0.035}, {0.090, 0.077, 0.063})
    backdrop:SetAllPoints()
    frameEdge(dock, "BORDER", 1, 0, 0.54, 0.38, 0.23, 1)
    frameEdge(dock, "BORDER", 2, 2, 0.27, 0.21, 0.15, 1)

    local header = gradient(dock, "BACKGROUND", 2, {0.095, 0.075, 0.056}, {0.195, 0.132, 0.081})
    band(dock, header, 4, -4, 55, 4)
    local plate = dock:CreateTexture(nil, "BACKGROUND", nil, 3)
    plate:SetTexture(EDGE_ART)
    plate:SetTexCoord(1 / 256, 209 / 256, 1 / 256, 18 / 256)
    plate:SetVertexColor(0.69, 0.44, 0.23, 0.30)
    band(dock, plate, 4, -4, 17, 4)
    local seam = paint(dock, "BORDER", 0, 0.43, 0.29, 0.17, 0.95)
    band(dock, seam, 5, -58, 1, 5)

    local portraitFrame = CreateFrame("Frame", nil, dock)
    portraitFrame:SetSize(54, 54)
    portraitFrame:SetPoint("TOPLEFT", dock, "TOPLEFT", 13, -5)
    local rim = paint(portraitFrame, "ARTWORK", 0, 0.73, 0.52, 0.30, 1)
    circle(portraitFrame, rim, 54)
    local well = paint(portraitFrame, "ARTWORK", 1, 0.12, 0.086, 0.059, 1)
    circle(portraitFrame, well, 50)
    local portrait = portraitFrame:CreateTexture(nil, "ARTWORK", nil, 2)
    circle(portraitFrame, portrait, 46)
    portrait:SetTexCoord(0.035, 0.965, 0.035, 0.965)

    local title = dock:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", dock, "TOPLEFT", 74, -9)
    title:SetPoint("TOPRIGHT", dock, "TOPRIGHT", -74, -9)
    title:SetHeight(21)
    title:SetJustifyH("CENTER")
    title:SetWordWrap(false)
    title:SetTextColor(0.96, 0.82, 0.56)

    local rank = CreateFrame("StatusBar", nil, dock)
    rank:SetHeight(17)
    rank:SetMinMaxValues(0, 1)
    rank:SetValue(0)
    rank:SetStatusBarTexture(WHITE)
    rank:SetStatusBarColor(0.22, 0.38, 0.44)
    local track = paint(rank, "BACKGROUND", -1, 0.085, 0.11, 0.13, 1)
    track:SetAllPoints()
    frameEdge(rank, "OVERLAY", 1, 0, 0.47, 0.48, 0.43, 0.9)
    local rankText = rank:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rankText:SetPoint("LEFT", rank, "LEFT", 6, 0)
    rankText:SetPoint("RIGHT", rank, "RIGHT", -6, 0)
    rankText:SetJustifyH("CENTER")
    rankText:SetWordWrap(false)

    local function fitRank(_, width)
        width = type(width) == "number" and width or dock:GetWidth()
        local left = math.min(125, math.max(68, math.floor(width / 3)))
        rank:ClearAllPoints()
        rank:SetPoint("TOPLEFT", dock, "TOPLEFT", left, -37)
        rank:SetWidth(math.max(1, math.min(425, width - left - 36)))
    end
    if dock.HookScript then dock:HookScript("OnSizeChanged", fitRank) end
    fitRank(dock)

    local close = CreateFrame("Button", nil, dock, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", dock, "TOPRIGHT", -6, -5)
    return {portrait = portrait, title = title, rank = rank, rankText = rankText, close = close}
end

function Skin.StyleRecipeList(frame)
    local well = gradient(frame, "BACKGROUND", 0, {0.047, 0.040, 0.034}, {0.080, 0.067, 0.054})
    well:SetPoint("TOPLEFT", 2, -2)
    well:SetPoint("BOTTOMRIGHT", -2, 2)
    frameEdge(frame, "BACKGROUND", 1, 2, 0.21, 0.17, 0.13, 0.7)
end

function Skin.StyleGraph(frame)
    if not frame or graphSkinned[frame] then return end
    graphSkinned[frame] = true
    local matte = gradient(frame, "BACKGROUND", 3, {0.049, 0.045, 0.042}, {0.083, 0.072, 0.059})
    matte:SetAllPoints()
    local shadow = paint(frame, "BACKGROUND", 4, 0.034, 0.030, 0.029, 0.65)
    band(frame, shadow, 1, -1, 12, 1)
    frameEdge(frame, "BACKGROUND", 5, 0, 0.25, 0.20, 0.15, 0.6)
end
