local setup = dofile("Tests/ui_fixture.lua")
local cursorX, cursorY = 0, 0
local down, combat, gamepad = false, false, false
GetCursorPosition = function() return cursorX, cursorY end
IsMouseButtonDown = function(button) return button == "LeftButton" and down end
InCombatLockdown = function() return combat end
InputUtil = {IsGamepadUIEnabled = function() return gamepad end}

local function begin(grip)
    cursorX, cursorY, down = 500, 500, true
    grip:Fire("OnMouseDown", "LeftButton")
end

local function move(grip, dx, dy)
    cursorX, cursorY = 500 + dx, 500 - dy
    grip:Fire("OnUpdate")
end

local function release(grip)
    down = false
    grip:Fire("OnMouseUp", "LeftButton")
end

local function size(frame, width, height)
    local actualWidth, actualHeight = frame:GetSize()
    assert(actualWidth == width and actualHeight == height,
        string.format("expected %d × %d, got %d × %d", width, height, actualWidth, actualHeight))
end

local backdrop, nativeCreateAll, flushedBackdropLayout
local ns, flush, _, events = setup("forever", nil, function()
    local page = ProfessionsFrame.CraftingPage
    backdrop = page:CreateTexture()
    backdrop:SetSize(667, 570)
    backdrop.GetAtlas = function() return "Profession-Background-Template2" end
    local backdropReady, getBackdropSize = false, backdrop.GetSize
    backdrop.GetSize = function(self)
        if backdropReady then return getBackdropSize(self) end
        if not flushedBackdropLayout then
            flushedBackdropLayout = true
            page:Fire("OnSizeChanged", page:GetSize())
        end
        return nil, nil
    end
    C_Timer.After(0, function() backdropReady = true end)
    page.GetRegions = function() return backdrop end
    page.DoesClipChildren = function(self) return self.clips or false end

    nativeCreateAll = CreateFrame("Button", nil, page)
    nativeCreateAll:SetAlpha(0.85)
    nativeCreateAll.click, nativeCreateAll.motion = true, false
    nativeCreateAll.IsMouseClickEnabled = function(self) return self.click end
    nativeCreateAll.IsMouseMotionEnabled = function(self) return self.motion end
    nativeCreateAll.SetMouseClickEnabled = function(self, enabled) self.click = enabled end
    nativeCreateAll.SetMouseMotionEnabled = function(self, enabled) self.motion = enabled end
    page.CreateAllButton = nativeCreateAll
end)
local ui, host = ns.UI, ProfessionsFrame
local page, grip = host.CraftingPage, ui.resizeGrip
assert(flushedBackdropLayout and ui.window:IsVisible() and ui.coveredNativeSurface.art == backdrop,
    "opening the workbench survives nested native layout and captures the backdrop once its size is available")
local nativeWidth, nativeHeight = host:GetSize()
host.left, host.top, host.currentPageWidth = 22, 860, nativeWidth
host:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 22, -40)
local nativeAnchor = host.points.TOPLEFT
local panelUpdates = 0
UpdateUIPanelPositions = function(frame)
    assert(frame == host and frame.points.TOPLEFT == nativeAnchor)
    panelUpdates = panelUpdates + 1
end
-- The fixture has independent frame sizes. Mirror the anchor-driven native and graph viewports.
host:HookScript("OnSizeChanged", function(_, width, height)
    page:SetSize(width, height)
    ui.window:SetSize(width - 319, height - 77)
    ui.plan:SetSize(width - 336, height - 149)
    ui.graph.frame:SetWidth(width - 336)
end)
local selection, graphView = ui.selectedRecipeId, ui.graph.position
ui.graph:Zoom(0.12)
local zoom = graphView.zoom
assert(grip:IsVisible() and not ui.saved.workbenchSize)
begin(grip)
move(grip, 210, 105)
size(host, nativeWidth + 210, nativeHeight + 105)
size(backdrop, nativeWidth + 210 - 3, 570)
assert(not ui.saved.workbenchSize and ui.graph.frame:GetWidth() == nativeWidth + 210 - 336)
release(grip)
assert(ui.saved.workbenchSize.width == nativeWidth + 210 and ui.saved.workbenchSize.height == nativeHeight + 105)
assert(panelUpdates == 1 and ui.selectedRecipeId == selection and ui.graph.position == graphView and graphView.zoom == zoom)
assert(host.currentPageWidth == nativeWidth and host.points.TOPLEFT == nativeAnchor)

host.currentPageWidth = 770
host:SetWidth(770)
flush()
size(host, nativeWidth + 210, nativeHeight + 105)
page:Hide()
host.BookPage:Show()
size(host, 770, nativeHeight)
size(backdrop, 667, 570)
assert(not grip:IsVisible() and host.currentPageWidth == 770)
assert(not page:DoesClipChildren() and nativeCreateAll:GetAlpha() == 0.85 and nativeCreateAll.click
    and not nativeCreateAll.motion, "the native page regains its previous artwork and interaction state")
host.BookPage:Hide()
page:Show()
size(host, nativeWidth + 210, nativeHeight + 105)
size(backdrop, nativeWidth + 210 - 3, 570)
ui.ShowNative()
size(host, 770, nativeHeight)
assert(not grip:IsVisible() and ui.returnButton:IsVisible())
assert(page.SchematicForm:GetAlpha() == 1 and page.CreateButton:GetAlpha() == 1)
ui.ShowWorkbench(true)
size(host, nativeWidth + 210, nativeHeight + 105)

gamepad = true
events.INPUT_DEVICE_INTERFACE_TRANSITION:Fire("OnEvent", "INPUT_DEVICE_INTERFACE_TRANSITION")
size(host, 770, nativeHeight)
assert(not grip:IsVisible() and not ui.returnButton:IsVisible())
assert(page.SchematicForm:GetAlpha() == 1 and nativeCreateAll.click)
gamepad = false
events.INPUT_DEVICE_INTERFACE_TRANSITION:Fire("OnEvent", "INPUT_DEVICE_INTERFACE_TRANSITION")
size(host, nativeWidth + 210, nativeHeight + 105)

combat = true
begin(grip)
move(grip, 80, 60)
release(grip)
size(host, nativeWidth + 210, nativeHeight + 105)
ui.ShowNative()
combat = false
events.PLAYER_REGEN_ENABLED:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
size(host, 770, nativeHeight)
ui.ShowWorkbench(true)

begin(grip)
move(grip, -2000, -2000)
release(grip)
size(host, 640, 462)
size(backdrop, 637, 441)
assert(not page:DoesClipChildren() and nativeCreateAll:IsShown() and nativeCreateAll:GetAlpha() == 0
    and not nativeCreateAll.click and not nativeCreateAll.motion,
    "the resized page leaves the native recipe list's clipping alone and the hidden Create All cannot intercept its rows")
ui.queuePlan:Fire("OnClick")
local row = assert(ui.queueRows[1])
assert(row.line and row:GetHeight() == 34 and row.progress.points.TOPLEFT[2] == -17
    and ui.graph.frame:GetHeight() + row:GetHeight() + 128 <= ui.plan:GetHeight(),
    "the queue keeps a second line for the current step within the compact viewport")

ns.AuctionatorAdapter = {CanSearchList = function() return true end, IsAvailable = function() return false end}
FluxAuctionRestock = {ScanLogisticsBooks = function() end}
AuctionHouseFrame = CreateFrame("Frame", nil, UIParent)
events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
assert(ui.recipeAuctionator:IsShown() and ui.auctionPriceButton:IsShown()
    and ui.recipeAuctionator.points.TOPLEFT[2] == 0 and ui.plan.points.TOPLEFT[2] == -25,
    "both AH tools fit on the compact toolbar beside Native UI")
ns.AuctionatorAdapter.CanSearchList = function() return false end
events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
assert(not ui.recipeAuctionator:IsShown() and ui.auctionPriceButton.points.TOPLEFT[2] == 0
    and ui.plan.points.TOPLEFT[2] == -25, "Check prices uses the top-left space when it is the only auction tool")
AuctionHouseFrame:Hide()
events.AUCTION_HOUSE_CLOSED:Fire("OnEvent", "AUCTION_HOUSE_CLOSED")
assert(ui.plan.points.TOPLEFT[2] == -25)
AuctionHouseFrame, FluxAuctionRestock = nil, nil

ui.ShowNative()
size(backdrop, 667, 570)
assert(not page:DoesClipChildren() and nativeCreateAll:GetAlpha() == 0.85 and nativeCreateAll.click)
ui.ShowWorkbench(true)
size(host, 640, 462)
size(backdrop, 637, 441)
begin(grip)
move(grip, 3000, 3000)
release(grip)
size(host, 1534, 852)
size(backdrop, 1531, 570)
assert(row:GetHeight() == 20 and row.progress.points.TOPRIGHT[2] == -3)
local savedSize = ui.saved.workbenchSize
host:Hide()
size(host, 770, nativeHeight)
assert(not grip:IsVisible())
host:Show()
size(host, savedSize.width, savedSize.height)

UpdateUIPanelPositions = nil
local restarted = setup("forever", ui.saved)
size(ProfessionsFrame, savedSize.width, savedSize.height)
restarted.UI.ShowNative()
size(ProfessionsFrame, nativeWidth, nativeHeight)

local screenHeight = UIParent:GetHeight()
UIParent:SetHeight(1080)
local classic = setup("classic", nil, function(ns)
    local list = ns.Clients.ListProfessions()
    for index = 3, 8 do
        list[index] = {id = 100 + index, name = "Trade skill " .. index, texture = 200 + index}
    end
    ns.Clients.ListProfessions = function() return list end
end)
local classicUI = classic.UI
local dock, trade = classicUI.classicDock, TradeSkillFrame
local oldWidth, oldHeight = dock:GetSize()
local tradeWidth, tradeHeight = trade:GetSize()
local surface = classic.ClassicProfessions.surfaces[trade]
local stockWidth, stockHeight = surface.layout.stock:GetSize()
assert(dock.layoutSide == "inside" and tradeWidth > stockWidth and tradeHeight >= stockHeight)
-- The mock widgets do not derive geometry from both anchors automatically.
classicUI.window.GetSize = function() return dock:GetWidth() - 11, dock:GetHeight() - 83 end
classicUI.Layout()
local oldListWidth = classicUI.listPane:GetWidth()
assert(classicUI.resizeGrip:IsVisible() and classicUI.graph.compact)
local rail, tabs = surface.tabBar.frame, surface.tabBar.buttons
assert(rail.points.TOPLEFT[1] == dock and rail.points.TOPLEFT[2] == "TOPRIGHT"
    and rail.points.BOTTOMLEFT[1] == dock and rail.points.BOTTOMLEFT[2] == "BOTTOMRIGHT",
    "learned profession tabs attach vertically to the outside edge of the combined window")
assert(#tabs >= 8 and tabs[1].selected and tabs[8]:IsVisible(),
    "every learned profession has a tab beyond the former six-slot limit")
rail:SetHeight(180)
assert(tabs[1]:GetHeight() * 8 + 2 * 7 <= rail:GetHeight()
    and tabs[8].points.TOPLEFT[1] == tabs[7] and tabs[8].points.TOPLEFT[2] == "BOTTOMLEFT",
    "the side tabs fit a shorter window and retain individual icons and activation targets")
rail:SetHeight(420)
assert(tabs[1]:GetHeight() == 44 and tabs[8]:GetHeight() == 44,
    "a taller profession window restores the full side tabs")
local firstTabWidth = tabs[1]:GetWidth()
begin(classicUI.resizeGrip)
move(classicUI.resizeGrip, 75, 40)
release(classicUI.resizeGrip)
size(dock, oldWidth + 75, oldHeight + 40)
size(trade, math.ceil(dock:GetWidth() * dock:GetScale()), math.ceil(dock:GetHeight() * dock:GetScale()))
assert(trade:GetWidth() > tradeWidth and trade:GetHeight() >= tradeHeight,
    "resizing the workbench grows the same original profession window")
assert(tabs[1]:GetWidth() == firstTabWidth and rail:IsVisible() and tabs[8]:IsVisible(),
    "resizing the Flowcraft panel leaves the native profession tabs in place")
assert(classicUI.listPane:GetWidth() >= oldListWidth and classicUI.listPane:GetWidth() <= 320,
    "the recipe column retains its width cap while the planner gains room")
local classicSaved = classicUI.saved.workbenchSize
classicUI.ShowStock()
assert(not classicUI.resizeGrip:IsVisible() and trade:GetAlpha() == 1)
size(trade, stockWidth, stockHeight)
classicUI.ShowWorkbench(true)
size(dock, classicSaved.width, classicSaved.height)
assert(rail:IsVisible() and tabs[1].selected and trade:GetWidth() > tradeWidth)

local drag = assert(classicUI.classicDrag)
local previousFlux, previousShift = Flux, IsShiftKeyDown
local shift, applications = false, 0
local moveSettings = {enabled = true, lock = true, requireModifier = true, modifier = "SHIFT", frames = {}}
IsShiftKeyDown = function() return shift end
Flux = {WindowMover = {
    Settings = function() return moveSettings end,
    Apply = function(name, owner)
        assert(name == "TradeSkillFrame" and owner == TradeSkillFrame)
        local position = assert(moveSettings.frames[name])
        owner:ClearAllPoints()
        owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", position.x,
            position.y + owner:GetHeight() - UIParent:GetHeight())
        applications = applications + 1
    end,
}}
local function dragPanel(dx, dy)
    begin(drag)
    move(drag, dx, dy)
    release(drag)
end
dragPanel(150, 70)
assert(applications == 0 and not classicUI.saved.classicPosition, "FluxUI's window lock blocks profession dragging")
moveSettings.lock = false
dragPanel(150, 70)
assert(applications == 0 and not classicUI.saved.classicPosition, "the FluxUI drag modifier is required")
shift, combat = true, true
dragPanel(150, 70)
assert(applications == 0, "combat blocks profession dragging")
combat = false
dragPanel(150, 70)
local classicPosition = assert(classicUI.saved.classicPosition)
assert(applications == 1 and classicPosition.x == 150 and classicPosition.y == 70
    and trade:GetLeft() == 150 and trade:GetTop() == UIParent:GetTop() - 70
    and rail.points.TOPLEFT[1] == dock and rail:IsVisible(),
    "dragging the header through FluxUI moves the original panel and its attached profession tabs")
local classicReload = setup("classic", classicUI.saved)
size(classicReload.UI.classicDock, classicSaved.width, classicSaved.height)
assert(TradeSkillFrame:GetLeft() == 150 and TradeSkillFrame:GetTop() == UIParent:GetTop() - 70,
    "the saved profession position survives reopening the addon")
local movedHandle = assert(classicReload.UI.classicDrag)
begin(movedHandle)
move(movedHandle, 4000, 4000)
local movedDock = classicReload.UI.classicDock
local edgeX, edgeTop, edgeScale = TradeSkillFrame:GetLeft(), TradeSkillFrame:GetTop(), movedDock:GetScale()
for _ = 1, 60 do movedHandle:Fire("OnUpdate") end
release(movedHandle)
local movedRail = classicReload.ClassicProfessions.surfaces[TradeSkillFrame].tabBar.frame
local inset = classicReload.ClassicWindowMove.EdgeInset
assert(TradeSkillFrame:GetLeft() > 150
    and TradeSkillFrame:GetRight() + movedRail:GetWidth() * movedRail:GetScale() <= UIParent:GetWidth() - inset
    and TradeSkillFrame:GetBottom() >= inset,
    "window dragging leaves room for the separate side tabs and bottom edge")
assert(edgeScale == 1 and movedDock:GetScale() == edgeScale
    and TradeSkillFrame:GetLeft() == edgeX and TradeSkillFrame:GetTop() == edgeTop,
    "holding a title drag beyond the viewport keeps the same position and scale through release")
Flux, IsShiftKeyDown = previousFlux, previousShift
UIParent:SetHeight(screenHeight)

do
    local originalWidth, originalHeight = UIParent:GetSize()
    local originalScale, previousHook = UIParent:GetScale(), hooksecurefunc
    UIParent:SetSize(1600, 1000)
    UIParent:SetScale(0.75)
    hooksecurefunc = function(frame, method, callback)
        if method == "Apply" then
            local apply = frame.Apply
            frame.Apply = function(...)
                apply(...)
                callback(...)
            end
            return
        end
        if frame ~= TradeSkillFrame or method ~= "SetScale" then return end
        local apply = frame.SetScale
        frame.SetScale = function(self, scale)
            apply(self, scale)
            callback(self, scale)
        end
    end
    local fixture, flush, _, viewportEvents = setup("classic", nil, function()
        local frame = TradeSkillFrame
        local getLeft = frame.GetLeft
        frame:SetScale(0.8)
        frame.GetLeft = function(self)
            local point, parent, relative, x = self:GetPoint()
            if point == "BOTTOMLEFT" and parent == UIParent and relative == "BOTTOMLEFT" then return x end
            return getLeft(self)
        end
        frame.GetTop = function(self)
            local point, parent, relative, _, offset = self:GetPoint()
            local top = UIParent:GetTop() * UIParent:GetEffectiveScale() / self:GetEffectiveScale()
            if point == "BOTTOMLEFT" and parent == UIParent and relative == "BOTTOMLEFT" then
                return self:GetHeight() + offset
            end
            return parent == UIParent and relative == "TOPLEFT" and top + offset or top
        end
    end)
    local window, owner = fixture.UI, TradeSkillFrame
    local function near(actual, expected) return math.abs(actual - expected) < 0.1 end
    local function bounds()
        local scale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local canvas = window.classicDock
        local tabs = fixture.ClassicProfessions.surfaces[owner].tabBar.frame
        local left, top = owner:GetLeft() * scale, owner:GetTop() * scale
        local railRight = left + (canvas:GetWidth() + tabs:GetWidth()) * canvas:GetScale() * scale
        local bottom = top - canvas:GetHeight() * canvas:GetScale() * scale
        local inset = fixture.ClassicWindowMove.EdgeInset * scale
        assert(left >= -0.1 and railRight <= UIParent:GetWidth() - inset + 0.1
            and top <= UIParent:GetHeight() + 0.1 and bottom >= inset - 0.1
            and tabs:GetEffectiveScale() == canvas:GetEffectiveScale(),
            "the border and separate rail stay within the scaled viewport")
        return left, UIParent:GetHeight() - top, canvas:GetScale()
    end
    begin(window.classicDrag)
    move(window.classicDrag, 562.5, 150)
    release(window.classicDrag)
    local stored = assert(window.saved.classicPosition)
    assert(near(stored.x, 750) and near(stored.y, 200))

    local refreshes, refresh = 0, fixture.ClassicProfessions.Refresh
    fixture.ClassicProfessions.Refresh = function(...)
        refreshes = refreshes + 1
        return refresh(...)
    end
    for width = 611, 600, -1 do
        UIParent:SetSize(width, 400)
        viewportEvents.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
        viewportEvents.UI_SCALE_CHANGED:Fire("OnEvent", "UI_SCALE_CHANGED")
        flush()
    end
    assert(refreshes == 0, "a viewport resize refits the existing Classic workbench without refreshing its profession")
    local left, top, scaled = bounds()
    assert(left < stored.x and top < stored.y and scaled > 0.5 and window.saved.classicPosition == stored,
        "display shrink repositions the workbench with its tabs and retains the original drag position")
    viewportEvents.PLAYER_REGEN_ENABLED:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    flush()
    assert(refreshes == 1, "leaving combat still refreshes the Classic profession")
    fixture.ClassicProfessions.Refresh = refresh

    UIParent:SetSize(1600, 1000)
    UIParent:SetScale(0.9)
    viewportEvents.UI_SCALE_CHANGED:Fire("OnEvent", "UI_SCALE_CHANGED")
    flush()
    left, top, scaled = bounds()
    assert(near(left, stored.x) and near(top, stored.y) and scaled == 1,
        "a roomier viewport and new UI scale restore the saved drag position")

    owner:SetScale(1.25)
    flush()
    left, top, scaled = bounds()
    assert(left < stored.x and top < stored.y and scaled > 0.8 and window.saved.classicPosition == stored,
        "an external native-frame scale change reflows the whole canvas without changing its saved anchor")
    owner:SetScale(0.8)
    flush()
    left, top, scaled = bounds()
    assert(near(left, stored.x) and near(top, stored.y) and scaled == 1,
        "returning to the previous native scale restores the authored position")

    local oldFlux = Flux
    local nativePosition = {x = stored.x / owner:GetScale(), y = (UIParent:GetHeight() - stored.y) / owner:GetScale() - owner:GetHeight()}
    local nativeSettings = {enabled = true, savePosition = true, frames = {TradeSkillFrame = nativePosition}}
    local nativeSession
    Flux = {WindowMover = {
        Settings = function() return nativeSettings end,
        Apply = function(name, frame)
            local position = nativeSession or assert(nativeSettings.frames[name])
            local x = position.x
            if nativeSession then
                local frameScale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
                x = math.min(x, UIParent:GetWidth() / frameScale - frame:GetWidth())
            end
            frame:ClearAllPoints()
            frame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, position.y)
        end,
    }}
    Flux.WindowMover.Apply("TradeSkillFrame", owner)
    assert(owner:GetPoint() == "BOTTOMLEFT" and window.classicDock:GetHeight() == 852)
    local originalSelection = window.selectedRecipeId
    local records = window.saved.perProfession[tostring(window.professionID)]
    local originalScroll = records.scroll
    for _, height in ipairs({610, 852, 610, 852}) do
        window.classicViewToggle:Fire("OnClick", "LeftButton")
        flush()
        left, top, scaled = bounds()
        assert(window.classicDock:GetHeight() == height and scaled == 1
            and near(left, stored.x) and near(top, stored.y),
            "Native UI and Flowcraft resize around the same top-left even after a bottom-anchored native move")
        assert(window.saved.classicPosition == stored and nativeSettings.enabled
            and nativeSettings.frames.TradeSkillFrame == nativePosition
            and window.selectedRecipeId == originalSelection and records.scroll == originalScroll,
            "switching views retains the recipe, list position and both saved window settings")
    end

    nativeSettings.lock = true
    nativeSession = {x = nativePosition.x, y = nativePosition.y}
    UIParent:SetSize(1200, 1000)
    viewportEvents.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
    flush()
    left, top, scaled = bounds()
    local limit = window.classicMove:Geometry(owner).maxX
    assert(near(left, limit) and near(top, stored.y) and scaled == 1,
        "a locked WindowMover session still fits the whole Classic window and tabs at full scale")
    begin(window.classicDrag)
    move(window.classicDrag, -100, 25)
    release(window.classicDrag)
    Flux.WindowMover.Apply("TradeSkillFrame", owner)
    flush()
    assert(near(select(1, bounds()), left) and window.saved.classicPosition == stored
        and nativeSettings.frames.TradeSkillFrame == nativePosition and nativeSession.x == nativePosition.x,
        "the automatic fit survives a native reapply while manual dragging and saved coordinates stay locked")
    UIParent:SetSize(1600, 1000)
    viewportEvents.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
    flush()
    left, top, scaled = bounds()
    assert(near(left, stored.x) and near(top, stored.y) and scaled == 1,
        "more room restores the original position even when WindowMover stays locked")

    Flux = oldFlux
    window.classicViewToggle:Fire("OnClick", "LeftButton")
    flush()
    assert(window.classicDock:GetHeight() == 610)
    begin(window.classicDrag)
    move(window.classicDrag, 4000, 4000)
    release(window.classicDrag)
    local compactPosition = assert(window.saved.classicPosition)
    left, top, scaled = bounds()
    assert(near(left, compactPosition.x) and near(top, compactPosition.y) and near(scaled, 1))

    window.classicViewToggle:Fire("OnClick", "LeftButton")
    flush()
    left, top, scaled = bounds()
    assert(window.classicDock:GetHeight() == 852 and near(scaled, 1)
        and left < compactPosition.x and top < compactPosition.y and window.saved.classicPosition == compactPosition,
        "opening Flowcraft from the compact view's edge moves the larger window and rail into view at full scale")

    window.classicViewToggle:Fire("OnClick", "LeftButton")
    flush()
    left, top, scaled = bounds()
    assert(window.classicDock:GetHeight() == 610 and near(scaled, 1)
        and near(left, compactPosition.x) and near(top, compactPosition.y) and window.saved.classicPosition == compactPosition,
        "returning to compact Details restores the authored edge position")

    hooksecurefunc = previousHook
    UIParent:SetSize(originalWidth, originalHeight)
    UIParent:SetScale(originalScale)
end

do
    local originalWidth, originalHeight = UIParent:GetSize()
    local originalScale = UIParent:GetScale()
    UIParent:SetSize(1600, 1000)
    UIParent:SetScale(0.75)
    local savedSize = {width = 900, height = 852}
    local fixture, flush, _, viewportEvents = setup("classic", {workbenchSize = savedSize}, function()
        local owner = TradeSkillFrame
        owner:SetScale(0.8)
        owner.GetTop = function(self)
            local point, parent, relative, _, offset = self:GetPoint()
            local top = UIParent:GetTop() * UIParent:GetEffectiveScale() / self:GetEffectiveScale()
            return point == "TOPLEFT" and parent == UIParent and relative == "TOPLEFT" and top + offset or top
        end
    end)
    local window, owner = fixture.UI, TradeSkillFrame
    local dock, grip = window.classicDock, window.resizeGrip
    local rail = fixture.ClassicProfessions.surfaces[owner].tabBar.frame
    -- Model the dock's position in its own scaled coordinate space.
    dock.GetLeft = function(self) return owner:GetLeft() / self:GetScale() end
    dock.GetTop = function(self) return owner:GetTop() / self:GetScale() end
    begin(window.classicDrag)
    move(window.classicDrag, 4000, 4000)
    release(window.classicDrag)
    local edge = assert(window.saved.classicPosition)
    local viewport = window.classicMove:Geometry(owner)
    assert(dock:GetScale() == 1 and math.abs(edge.x - viewport.maxX) < 0.1 and math.abs(edge.y - viewport.maxY) < 0.1)

    for _, delta in ipairs({{80, 0}, {0, 80}, {80, 80}}) do
        begin(grip)
        move(grip, delta[1], delta[2])
        for _ = 1, 5 do grip:Fire("OnUpdate") end
        release(grip)
        size(dock, 900, 852)
        assert(dock:GetScale() == 1 and rail:IsVisible() and rail:GetEffectiveScale() == dock:GetEffectiveScale()
            and window.saved.workbenchSize == savedSize and window.saved.classicPosition == edge,
            "holding or releasing the grip beyond either edge cannot shrink the Classic canvas or its tabs")
    end

    begin(grip)
    move(grip, -60, -48)
    release(grip)
    size(dock, 800, 772)
    assert(dock:GetScale() == 1 and window.saved.workbenchSize.width == 800 and window.saved.classicPosition == edge,
        "the right and bottom bounds still let the user resize inward")
    local resizedSize = window.saved.workbenchSize
    UIParent:SetSize(500, 300)
    viewportEvents.DISPLAY_SIZE_CHANGED:Fire("OnEvent", "DISPLAY_SIZE_CHANGED")
    flush()
    window.ShowStock()
    window.ShowWorkbench(true)
    flush()
    size(dock, resizedSize.width, resizedSize.height)
    assert(dock:GetScale() < 1 and window.saved.workbenchSize == resizedSize,
        "reopening in a smaller viewport fits the saved Classic dimensions without rewriting them")
    UIParent:SetSize(originalWidth, originalHeight)
    UIParent:SetScale(originalScale)
end

do
    local originalWidth, originalHeight = UIParent:GetSize()
    local hook, flux = hooksecurefunc, Flux
    UIParent:SetSize(1600, 1000)
    Flux = nil
    hooksecurefunc = function(frame, method, callback)
        if type(frame) ~= "table" then return end
        local apply = frame[method]
        frame[method] = function(self, ...)
            apply(self, ...)
            callback(self, ...)
        end
    end
    local fixture, flush, _, viewportEvents = setup("classic")
    local window, owner = fixture.UI, TradeSkillFrame
    local rail = fixture.ClassicProfessions.surfaces[owner].tabBar.frame
    local function externalMove(x, y)
        owner:ClearAllPoints()
        owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, -y)
    end
    local function bounds()
        local placement = assert(window.classicMove:Geometry(owner))
        assert(math.abs(placement.maxX - (UIParent:GetWidth() - owner:GetWidth() - rail:GetWidth()
            - fixture.ClassicWindowMove.EdgeInset)) < 0.1)
        return placement
    end

    externalMove(160, 20)
    flush()
    assert(bounds().x == 160 and not window.saved.classicPosition,
        "the replacement keeps an in-bounds native relocation")
    externalMove(660, 20)
    externalMove(700, 20)
    owner:SetScale(owner:GetScale())
    assert(bounds().x == 700)
    flush()
    local placement = bounds()
    assert(math.abs(placement.x - placement.maxX) < 0.1 and rail:IsVisible()
        and window.classicDock:GetScale() == 1 and not window.saved.classicPosition,
        "a native relocation fitting only the host is clamped once for the full exterior rail")

    begin(window.classicDrag)
    move(window.classicDrag, -250, 50)
    release(window.classicDrag)
    local saved = assert(window.saved.classicPosition)
    combat = true
    externalMove(700, 20)
    flush()
    assert(bounds().x == 700 and window.saved.classicPosition == saved,
        "an external move during combat is left for the next safe reflow")
    combat = false
    viewportEvents.PLAYER_REGEN_ENABLED:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    flush()
    placement = bounds()
    assert(math.abs(placement.x - saved.x) < 0.1 and math.abs(placement.y - saved.y) < 0.1
        and window.saved.classicPosition == saved,
        "leaving combat restores the authored visible position without a new saved drag")
    hooksecurefunc, Flux = hook, flux
    UIParent:SetSize(originalWidth, originalHeight)
end

do
    local originalWidth, originalHeight = UIParent:GetSize()
    local oldClose, oldCreate = TradeSkillFrameCloseButton, TradeSkillCreateButton
    UIParent:SetSize(600, 335)
    local nativeClose, nativeCreate
    local closed, created = 0, 0
    local fixture, flush = setup("classic", nil, function()
        local function nativeButton()
            local button = CreateFrame("Button", nil, TradeSkillFrame)
            button.clickable = true
            button.IsMouseClickEnabled = function(self) return self.clickable end
            button.SetMouseClickEnabled = function(self, enabled) self.clickable = enabled end
            return button
        end
        nativeClose, nativeCreate = nativeButton(), nativeButton()
        TradeSkillFrameCloseButton, TradeSkillCreateButton = nativeClose, nativeCreate
        nativeClose:SetSize(32, 32)
        nativeClose:SetPoint("TOPRIGHT", TradeSkillFrame, "TOPRIGHT", -29, -8)
        nativeClose:SetScript("OnClick", function() closed = closed + 1; TradeSkillFrame:Hide() end)
        nativeCreate:SetScript("OnClick", function() created = created + 1 end)
    end)
    local ui = fixture.UI
    local surface = fixture.ClassicProfessions.surfaces[TradeSkillFrame]
    local dock, cover = ui.classicDock, ui.classicCover
    local top, topOwner, topTarget, topX, topY = cover:GetPoint(1)
    local bottom, bottomOwner, bottomTarget, bottomX, bottomY = cover:GetPoint(2)
    assert(top == "TOPLEFT" and topOwner == dock and topTarget == "TOPLEFT" and topX == 0 and topY == 0
        and bottom == "BOTTOMRIGHT" and bottomOwner == dock and bottomTarget == "BOTTOMRIGHT"
        and bottomX == 0 and bottomY == 0 and dock:GetScale() < 1 and cover:IsVisible(),
        "the dark cover and its input bounds follow the fitted canvas instead of the wider stock footprint")
    local _, _, _, closeInset = nativeClose:GetPoint()
    local stockWidth = surface.layout.stock:GetWidth()
    local scale = dock:GetScale()
    local exposedX = dock:GetWidth() * scale
    local _, _, _, _, railInset = surface.tabBar.frame:GetPoint()
    assert(exposedX < 353 and stockWidth + closeInset > 353 and -railInset * scale > 12,
        "the compact canvas and rail do not cover the old close-button hit rectangle at 353 by 12")
    assert(nativeClose:IsShown() and nativeClose:GetAlpha() == 0 and not nativeClose:IsMouseClickEnabled()
        and not nativeCreate:IsMouseClickEnabled() and nativeCreate:IsEnabled(),
        "the active replacement suppresses native mouse targets without disabling the backend button")
    if nativeClose:IsMouseClickEnabled() then nativeClose:Fire("OnClick", "LeftButton") end
    nativeCreate:Fire("OnClick", "LeftButton")
    assert(closed == 0 and created == 1 and ui.classicDock:IsVisible(),
        "stock click input cannot dismiss the active replacement while its existing native button script remains usable")

    ui.ShowStock()
    flush()
    assert(not ui.classicDock:IsVisible() and nativeClose:GetAlpha() == 1 and nativeClose:IsMouseClickEnabled()
        and nativeCreate:IsMouseClickEnabled(), "stock mode restores the exact active native controls")
    nativeClose:Fire("OnClick", "LeftButton")
    assert(closed == 1 and not TradeSkillFrame:IsShown())
    TradeSkillFrameCloseButton, TradeSkillCreateButton = oldClose, oldCreate
    UIParent:SetSize(originalWidth, originalHeight)
end

do
    local fixture = setup("classic")
    local graph = fixture.UI.graph
    local longName = "Greater Eternal Essence"
    local names = {[100] = "Flask of Ancient Knowledge", [101] = longName, [102] = "Dreamfoil", [103] = "Crystal Vial"}
    local function itemInfo(id) return names[id], 123 end
    local branch = {itemID = 101, required = 2, source = "Buy", sourceLabel = "Alt supply", fullValue = 15,
        children = {{itemID = 102, source = "Buy", fullValue = 20}}}
    local tree = {itemID = 100, source = "Make", children = {branch, {itemID = 103, source = "Buy", fullValue = 10}}}
    local position, collapsed = {x = 0, y = 0, zoom = 1}, {}
    local prices = {cost = "Cost 4s", auction = "AH sell 9s"}
    local hovered
    graph.itemInfo = itemInfo
    graph.onTooltip = function(_, node) hovered = node end
    graph.onExtentChanged = nil
    graph:SetViewportSize(500, 240)
    graph:Render(tree, position, collapsed, nil, nil, nil, "2", prices)

    local output, long, short = graph.cards[1], graph.cards[2], graph.cards[4]
    local _, _, _, titleRight, titleTop = long.name:GetPoint(2)
    local _, _, _, sourceRight, sourceTop = long.source:GetPoint()
    local _, _, _, _, costBottom = long.cost:GetPoint()
    assert(long.name:GetText() == longName and not long.name.wordWrap
        and long:GetHeight() == short:GetHeight() + 15 and long.source:IsShown()
        and long.source:GetText() == "Alt supply" and titleRight == sourceRight and sourceTop < titleTop
        and long:GetHeight() + sourceTop > costBottom + 8,
        "a long Classic name uses the full title line and has a separate source line above the cost")
    assert(long.cost:GetText() == fixture.Pricing.FormatCopper(15) and long.count:GetText() == "2"
        and output.cost:GetText() == prices.cost and output.auction:GetText() == prices.auction,
        "expanding a material title retains its quantity, cost, and the root price captions")
    long:Fire("OnEnter")
    assert(hovered == branch, "the taller card still opens its exact recipe material tooltip")

    local longEntry, descendant, shortEntry = graph.layout[2], graph.layout[3], graph.layout[4]
    assert(descendant.parent == longEntry and descendant.y >= longEntry.y + longEntry.height
        and longEntry.x + longEntry.width < shortEntry.x and shortEntry.y == longEntry.y,
        "the responsive columns reserve the taller card's height for its child and leave the other branch aligned")
    graph:SetViewportSize(500, 95)
    graph:Reveal(descendant.path)
    assert(graph.y < 0 and graph.position == position and graph.layout[3].path == descendant.path,
        "the taller Classic branch remains reachable through graph panning")
    graph:SetViewportSize(480, 240)
    assert(graph.layout[2].height == shortEntry.height and graph.y == 0,
        "the source moves back beside the title when a single wide column fits both")

    local modern = setup("forever")
    local compact = modern.Graph.New(UIParent, itemInfo, nil, nil, true)
    compact.compact = true
    compact:SetViewportSize(260, 240)
    compact:Render(tree, {x = 0, y = 0, zoom = 1}, {}, nil, nil, nil, "2", prices)
    assert(compact.layout[2].height == compact.layout[4].height and not compact.cards[2].name.wordWrap
        and compact.cards[2].cost:GetText() == modern.Pricing.FormatCopper(15),
        "the passive compact graph retains its original single-line card height and cost")
end

do
    local fixture = setup("forever")
    local workbench = fixture.UI
    workbench.queuePlan:Fire("OnClick")
    local graph = workbench.graph
    local recipe = {itemID = 14046, source = "Make", children = {
        {itemID = 14048, source = "Buy"},
        {itemID = 8170, source = "Buy"},
        {itemID = 14341, source = "Buy"},
        {itemID = 2605, source = "Make", children = {{itemID = 2453}, {itemID = 3372}}},
        {itemID = 6260, source = "Make", children = {{itemID = 2452}, {itemID = 3371}}},
    }}
    local position, collapsed = {zoom = 0.82, x = 0, y = 0}, {}
    local function resize(width, height)
        workbench.plan:SetSize(width, height)
        graph.frame:SetWidth(width)
    end
    resize(730, 390)
    graph:Render(recipe, position, collapsed, nil, nil, nil, "2", {cost = "Cost", auction = "Auction"})
    local firstDye, secondDye = graph.layout[5], graph.layout[8]
    assert(firstDye.y == secondDye.y and firstDye.x + firstDye.width < secondDye.x and firstDye.width >= 220
        and graph.layout[6].parent == firstDye and graph.layout[9].parent == secondDye,
        "wide Flowcraft panes arrange nested recipe branches side by side with their own reagents")
    for index, card in ipairs(graph.layout) do
        assert(card.x >= 0 and card.x + card.width <= 730 and card.y + card.height <= graph.height)
        for earlier = 1, index - 1 do
            local other = graph.layout[earlier]
            assert(card.x >= other.x + other.width or card.x + card.width <= other.x
                or card.y >= other.y + other.height or card.y + card.height <= other.y, "recipe cards overlap")
        end
    end
    local graphHeight = graph.frame:GetHeight()
    assert(graph.zoom == 1 and graphHeight >= graph.height and graphHeight + 20 + 128 == 390,
        "a single queued order leaves the rest of the pane for full-sized cards")

    local dyePath = secondDye.path
    resize(530, 390)
    local thread, magenta, cerulean = graph.layout[4], graph.layout[5], graph.layout[8]
    assert(cerulean.x == thread.x and cerulean.y == thread.y + thread.height + 3
        and magenta.x > cerulean.x and cerulean.y < graph.layout[7].y,
        "the second dye fills the space in the shorter column while the first dye's reagents extend farther down")
    resize(330, 390)
    assert(graph.layout[8].y > graph.layout[7].y and graph.layout[8].path == dyePath
        and graph.zoom == 1 and graph.height > graph.frame:GetHeight(), "a narrow pane stacks branches without shrinking them")
    graph:Reveal(dyePath)
    assert(graph.y < 0 and graph.position == position, "the lower branches remain reachable")
    graph:Toggle(dyePath)
    assert(#graph.layout == 8 and collapsed[dyePath])
    resize(730, 390)
    assert(graph.layout[8].y == graph.layout[5].y and collapsed[dyePath] and graph.y == 0,
        "resizing preserves independent branch folds and clamps the old scroll position")
    graph:Toggle(dyePath)

    for _ = 1, 8 do
        local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = 1}) end
        local job = assert(fixture.Queue.Accept(preview(), preview))
        assert(fixture.Queue.SetPaused(job.id, true))
    end
    workbench.RenderQueue()
    local firstOrder = workbench.queueRows[1].line
    assert(workbench.queueLater:IsShown() and workbench.queueLater.enabled
        and graph.frame:GetHeight() >= graph.height and graph.frame:GetHeight() < graphHeight,
        "queue overflow keeps the entire recipe visible and exposes scrolling")
    workbench.queueLater:Fire("OnClick")
    assert(workbench.queueRows[1].line.job ~= firstOrder.job and workbench.queueEarlier.enabled)
    local heightWithQueue = graph.frame:GetHeight()
    workbench.queueToggle:Fire("OnClick")
    assert(not workbench.queuePane:IsShown() and graph.frame:GetHeight() > heightWithQueue,
        "closing the queue frees its space for the graph")
end

do
    local oldHook, oldFlux = hooksecurefunc, Flux
    hooksecurefunc = function(frame, method, callback)
        local original = assert(frame[method])
        frame[method] = function(self, ...)
            original(self, ...)
            callback(self, ...)
        end
    end
    local actions = {}
    local proxy = {
        Attach = function(tab, options) actions[tab] = {options = options, refreshes = 0} end,
        Refresh = function(tab)
            local action = assert(actions[tab])
            if combat or not (tab.hovered or action.left) then return end
            action.refreshes = action.refreshes + 1
            local enabled = action.options.enabled()
            action.left = enabled and TradeSkillFrame:GetRight() or nil
            action.spell = enabled and action.options.spell() or nil
        end,
    }
    Flux = {SecureClickProxy = proxy}
    local fixture, flushPosition, _, positionEvents = setup("classic", nil, function(classic)
        classic.Clients.ListProfessions = function()
            return {{id = 5, name = "Tailoring", spellID = 3908}, {id = 6, name = "Alchemy", spellID = 2259}}
        end
    end)
    local owner, classic = TradeSkillFrame, fixture.ClassicProfessions
    local rail = assert(classic.surfaces[owner].tabBar)
    local tab = assert(rail.buttons[2])
    tab.hovered = true
    proxy.Refresh(tab)
    tab.hovered = false
    local action = actions[tab]
    local initialLeft, initialRefreshes = action.left, action.refreshes
    assert(action.spell == 2259 and initialLeft == owner:GetRight())
    owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -40)
    owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 180, -40)
    assert(action.left == initialLeft and action.refreshes == initialRefreshes)
    flushPosition()
    assert(action.left == owner:GetRight() and action.left ~= initialLeft and action.refreshes == initialRefreshes + 1
        and action.spell == 2259, "moving the owner syncs the same armed secure action at the final position once")

    owner.points.TOPLEFT[3] = 220
    local current = action.left
    classic.PositionTabs(owner, fixture.UI.classicDock)
    flushPosition()
    assert(action.left ~= current and action.left == owner:GetRight(),
        "an unchanged rail anchor and scale can still move on screen")

    current = action.left
    local refreshes = action.refreshes
    owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 260, -40)
    combat = true
    flushPosition()
    assert(action.left == current and action.refreshes == refreshes,
        "a queued position refresh skips the secure action during combat")
    combat = false
    positionEvents.PLAYER_REGEN_ENABLED:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    flushPosition()
    assert(action.left == owner:GetRight() and action.left ~= current,
        "leaving combat refreshes the active secure position")

    owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 300, -40)
    owner:Hide()
    local afterHide = action.refreshes
    flushPosition()
    assert(not rail.frame:IsVisible() and not action.spell and not action.left and action.refreshes == afterHide,
        "hiding the owner disarms the old secure action and cancels its pending move")
    hooksecurefunc, Flux = oldHook, oldFlux
end

print("Forever native panel and Classic workbench resize fixtures passed")
