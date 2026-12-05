local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local Layout = {}
FC.ClassicNativeLayout = Layout

local tradeControls = {"TradeSkillFrameTitleText", "TradeSkillFrameBottomLeftTexture", "TradeSkillFrameBottomRightTexture",
    "TradeSkillListScrollFrame", "TradeSkillFrameCloseButton", "TradeSkillInvSlotDropdown", "TradeSearchInputBox"}
local craftControls = {"CraftFrameTitleText", "CraftListScrollFrame", "CraftFrameCloseButton", "CraftFramePointsText", "CraftMoneyFrame"}
local cornerWidths = {TOPLEFT = 256, TOPRIGHT = 128, BOTTOMLEFT = 256, BOTTOMRIGHT = 128}
local cornerArt = {["ui-classtrainer-topleft"] = true, ["ui-classtrainer-topright"] = true,
    ["ui-classtrainer-botleft"] = true, ["ui-classtrainer-botright"] = true, ["ui-tradeskill-botleft"] = true}
local tradePresentation = {"TradeSkillFramePortrait", "TradeSkillSkillBorderLeft", "TradeSkillHorizontalBarLeft",
    "TradeSkillFrameAvailableFilterCheckButton", "TradeSkillLinkButton", "TradeSkillRankFrame", "TradeSkillFrameSearchBox",
    "TradeSkillExpandButtonFrame", "TradeSkillHighlightFrame", "TradeSkillSubClassDropdown", "TradeSkillDetailScrollFrame",
    "TradeSkillCreateButton", "TradeSkillCreateAllButton", "TradeSkillCancelButton", "TradeSkillInputBox",
    "TradeSkillIncrementButton", "TradeSkillDecrementButton"}
local craftPresentation = {"CraftFramePortrait", "CraftSkillBorderLeft", "CraftSkillBorderRight", "CraftHorizontalBarLeft",
    "CraftFramePointsLabel", "CraftFrameAvailableFilterCheckButton", "CraftRankFrame", "CraftExpandButtonFrame",
    "CraftHighlightFrame", "CraftDetailScrollFrame", "CraftCreateButton", "CraftCancelButton"}

local function belongsToRoot(relative, owner)
    return relative == nil or relative == owner or (type(relative) == "string" and owner.GetName and relative == owner:GetName())
end

local function addonCanMove(object)
    return object and object.GetNumPoints and object.GetPoint and object.ClearAllPoints and object.SetPoint
        and not (object.IsForbidden and object:IsForbidden())
end

local function readPoints(object)
    local points = {}
    for index = 1, object:GetNumPoints() do
        local anchor, relative, target, x, y = object:GetPoint(index)
        points[index] = {anchor = anchor, relative = relative, target = target or anchor, x = x or 0, y = y or 0}
    end
    return points
end

local function applyPoints(object, points)
    object:ClearAllPoints()
    for _, point in ipairs(points) do
        object:SetPoint(point.anchor, point.relative, point.target, point.x, point.y)
    end
end

local function assetName(value)
    if (issecretvalue and issecretvalue(value)) or type(value) ~= "string" or value == "" then return end
    local file = value:lower():match("[^/\\]+$")
    return file and file:match("^[^.]+")
end

local function hasKnownCornerArt(region)
    local filePath = region.GetTextureFilePath and assetName(region:GetTextureFilePath())
    if filePath and cornerArt[filePath] then return true, filePath end
    local texture = region.GetTexture and assetName(region:GetTexture())
    if texture and cornerArt[texture] then return true, texture end
    return false, filePath or texture
end

local function isCornerTexture(region, owner)
    local known, asset = hasKnownCornerArt(region)
    if known or asset then return known end
    if not (region.GetObjectType and region:GetObjectType() == "Texture" and region.GetDrawLayer
        and region:GetDrawLayer() == "BORDER" and region.GetWidth and region.GetHeight
        and region:GetHeight() == 256 and addonCanMove(region) and region:GetNumPoints() == 1) then return false end
    if region.GetName and region:GetName() then return false end
    local anchor, relative, target, x, y = region:GetPoint(1)
    return belongsToRoot(relative, owner) and (target or anchor) == anchor and (x or 0) == 0 and (y or 0) == 0
        and cornerWidths[anchor] == region:GetWidth()
end

local function stockObjects(owner)
    local isCraft = owner == _G.CraftFrame
    local candidates = {}
    local function add(object)
        if addonCanMove(object) and (not object.GetParent or object:GetParent() == owner) then
            candidates[object] = true
        end
    end
    for _, name in ipairs(isCraft and craftControls or tradeControls) do add(_G[name]) end
    add(owner.FilterDropdown)
    add(owner.InvSlotDropdown)
    add(owner.Dropdown)
    if owner.GetRegions then
        for _, region in ipairs({owner:GetRegions()}) do
            if isCornerTexture(region, owner) then add(region) end
        end
    end
    return candidates
end

local function canMask(owner, object)
    local kind = type(object)
    return (kind == "table" or kind == "userdata") and object.GetAlpha and object.SetAlpha
        and (not object.GetParent or object:GetParent() == owner) and not (object.IsForbidden and object:IsForbidden())
end

local function stockPresentation(owner, anchored)
    local stock = {}
    local function add(object)
        if canMask(owner, object) then stock[object] = true end
    end

    local craft = owner == _G.CraftFrame
    local prefix = craft and "Craft" or "TradeSkill"
    for object in pairs(anchored) do add(object) end
    for _, name in ipairs(craft and craftPresentation or tradePresentation) do add(_G[name]) end
    for index = 1, 8 do add(_G[(craft and "Craft" or "TradeSkillSkill") .. index]) end
    add(owner.SubClassDropdown)

    -- The right halves of the native horizontal dividers are unnamed textures.
    local dividerName, progressName = prefix .. "HorizontalBarLeft", prefix .. "SkillBorderLeft"
    local divider, progress = _G[dividerName], _G[progressName]
    if owner.GetRegions then
        for _, region in ipairs({owner:GetRegions()}) do
            if hasKnownCornerArt(region) then
                add(region)
            elseif region.GetObjectType and region:GetObjectType() == "Texture" and region.GetPoint
                and region.GetWidth and region.GetHeight then
                local point, relative, target = region:GetPoint(1)
                local width, height = region:GetWidth(), region:GetHeight()
                local rightDivider = width == 75 and height == 16 and (relative == dividerName or divider and relative == divider)
                local rightProgress = width == 28 and height == 8 and (relative == progressName or progress and relative == progress)
                if point == "LEFT" and target == "RIGHT" and (rightDivider or rightProgress) then
                    add(region)
                end
            end
        end
    end
    return stock
end

local function mask(owner, originals, object)
    if not canMask(owner, object) then return end
    local alpha = object:GetAlpha()
    if type(alpha) ~= "number" or alpha == 0 then return end
    originals[object] = alpha
    object:SetAlpha(0)
end

local mouseInput = {
    {"IsMouseClickEnabled", "SetMouseClickEnabled"},
    {"IsMouseMotionEnabled", "SetMouseMotionEnabled"},
    {"IsMouseWheelEnabled", "EnableMouseWheel"},
}

local function suspendInput(frame, originals, children)
    if frame.IsForbidden and frame:IsForbidden() then return end
    for index, methods in ipairs(mouseInput) do
        local enabled, set = frame[methods[1]], frame[methods[2]]
        if enabled and set and enabled(frame) == true then
            local flags = originals[frame] or {}
            flags[index], originals[frame] = true, flags
            set(frame, false)
        end
    end
    if frame.HasFocus and frame.ClearFocus and frame:HasFocus() then frame:ClearFocus() end
    if children and frame.GetChildren then
        for _, child in ipairs({frame:GetChildren()}) do suspendInput(child, originals, true) end
    end
end

local function restoreInput(originals)
    for frame, flags in pairs(originals) do
        if not (frame.IsForbidden and frame:IsForbidden()) then
            for index in pairs(flags) do
                local methods = mouseInput[index]
                local enabled, set = frame[methods[1]], frame[methods[2]]
                if enabled and set and enabled(frame) == false then set(frame, true) end
            end
        end
    end
end

local function anchorStock(layout)
    local owner, stock = layout.owner, layout.stock
    layout.originalAnchors = {}
    for object in pairs(layout.stockObjects) do
        local points, original = readPoints(object), {}
        for _, point in ipairs(points) do
            -- The stock root and the extension share their upper-left corner.
            if belongsToRoot(point.relative, owner) and point.target ~= "TOPLEFT" then
                original[point.anchor] = {relative = point.relative}
                point.relative = stock
            end
        end
        if next(original) then
            layout.originalAnchors[object] = original
            applyPoints(object, points)
        end
    end
end

local function unanchorStock(layout)
    for object, original in pairs(layout.originalAnchors) do
        local points, changed = readPoints(object), false
        for _, point in ipairs(points) do
            local stockPoint = original[point.anchor]
            if stockPoint and point.relative == layout.stock then
                point.relative = stockPoint.relative
                changed = true
            end
        end
        if changed then applyPoints(object, points) end
    end
    layout.originalAnchors = nil
end

local function readPanelAttribute(owner, key)
    local assigned = owner:GetAttribute("UIPanelLayout-" .. key)
    if assigned ~= nil or owner:GetAttribute("UIPanelLayout-defined") then return assigned end
    local definition = UIPanelWindows and owner.GetName and UIPanelWindows[owner:GetName()]
    return definition and definition[key]
end

local function adjustPanelSize(layout, key, extension)
    local owner = layout.owner
    if not (SetUIPanelAttribute and owner.GetAttribute) then return end
    local current = readPanelAttribute(owner, key)
    local previous = layout.panel[key]
    if previous == false then
        if extension == 0 then layout.panel[key] = nil end
        return
    end
    if previous and current ~= previous.applied then
        if extension ~= 0 then layout.panel[key] = false else layout.panel[key] = nil end
        return
    end
    if not previous and type(current) ~= "number" then return end
    local original = previous and previous.original or current
    local wanted = extension == 0 and original or math.max(1, original + extension)
    if wanted ~= current then SetUIPanelAttribute(owner, key, wanted) end
    layout.panel[key] = extension ~= 0 and {original = original, applied = wanted} or nil
end

local function extensionSize(value, minimum)
    if (issecretvalue and issecretvalue(value)) or type(value) ~= "number" or value ~= value
        or math.abs(value) == math.huge then return 0 end
    return math.max(minimum, math.floor(value))
end

function Layout.Attach(owner)
    local width = owner.GetWidth and owner:GetWidth() or 384
    local height = owner.GetHeight and owner:GetHeight() or 512
    local candidates = stockObjects(owner)
    local presentation = stockPresentation(owner, candidates)
    local stock = CreateFrame("Frame", nil, owner)
    stock:SetSize(width, height)
    stock:SetPoint("TOPLEFT", owner, "TOPLEFT")
    local layout = {owner = owner, stock = stock, stockObjects = candidates, panel = {},
        width = width, height = height, extraWidth = 0, extraHeight = 0, reservedRailWidth = 0, reservedBottomHeight = 0}

    function layout:SetInputSuppressed(suppressed)
        if not suppressed and not self.originalMouse then return end
        if InCombatLockdown and InCombatLockdown() then return end
        if suppressed then
            local originals = self.originalMouse or {}
            self.originalMouse = originals
            -- The root consumes clicks in its empty margins. Only visit stock children below it.
            suspendInput(owner, originals)
            for object in pairs(presentation) do
                if canMask(owner, object) then suspendInput(object, originals, true) end
            end
        else
            restoreInput(self.originalMouse)
            self.originalMouse = nil
        end
    end

    function layout:SetPresentationHidden(hidden)
        if not hidden and not self.originalAlpha then return true end
        if self.masking or (InCombatLockdown and InCombatLockdown()) then return false end
        self.masking = true
        if hidden then
            local originals = self.originalAlpha or {}
            self.originalAlpha = originals
            for object in pairs(presentation) do mask(owner, originals, object) end

            -- FluxBorder may be installed after the Blizzard panel loads. It
            -- owns two separate children that follow this root's full bounds.
            local border = owner.FluxBorderFrame
            if canMask(owner, border) and border._fluxBorderInsets then
                mask(owner, originals, border)
                mask(owner, originals, border.BackgroundFrame)
            end
        else
            for object, alpha in pairs(self.originalAlpha) do
                if canMask(owner, object) and object:GetAlpha() == 0 then object:SetAlpha(alpha) end
            end
            self.originalAlpha = nil
        end
        self.masking = nil
        return true
    end

    function layout:SetExtension(extraWidth, extraHeight, reservedRailWidth, reservedBottomHeight)
        extraWidth = extensionSize(extraWidth, 1 - width)
        extraHeight = extensionSize(extraHeight, 1 - height)
        reservedRailWidth = extensionSize(reservedRailWidth, 0)
        reservedBottomHeight = extensionSize(reservedBottomHeight, 0)
        local sizeChanged = self.extraWidth ~= extraWidth or self.extraHeight ~= extraHeight
        if not sizeChanged and self.reservedRailWidth == reservedRailWidth
            and self.reservedBottomHeight == reservedBottomHeight then return true end
        if self.changing or (sizeChanged and not owner.SetSize) or (InCombatLockdown and InCombatLockdown()) then return false end
        self.changing = true
        self.extraWidth, self.extraHeight = extraWidth, extraHeight
        self.reservedRailWidth, self.reservedBottomHeight = reservedRailWidth, reservedBottomHeight
        if extraWidth ~= 0 or extraHeight ~= 0 or reservedRailWidth ~= 0 or reservedBottomHeight ~= 0 then
            if not self.originalAnchors then anchorStock(self) end
        elseif self.originalAnchors then
            unanchorStock(self)
        end
        adjustPanelSize(self, "width", extraWidth + reservedRailWidth)
        adjustPanelSize(self, "height", extraHeight + reservedBottomHeight)
        if sizeChanged then owner:SetSize(width + extraWidth, height + extraHeight) end
        if UpdateUIPanelPositions and owner.IsShown and owner:IsShown() then UpdateUIPanelPositions() end
        self.changing = nil
        return true
    end

    return layout
end
