local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local WindowMove = {EdgeInset = 14}
FC.ClassicWindowMove = WindowMove
local unpack = table.unpack or unpack

local function number(value)
    if issecretvalue and issecretvalue(value) then return end
    if type(value) == "number" and value == value and math.abs(value) < math.huge then return value end
end

local function combat()
    return InCombatLockdown and InCombatLockdown()
end

local function geometry(owner, extraWidth, footprint)
    if not (owner and owner.GetEffectiveScale and owner.GetLeft and owner.GetTop and owner.GetWidth and owner.GetHeight
        and UIParent and UIParent.GetEffectiveScale and UIParent.GetWidth and UIParent.GetHeight) then return end
    local ownerScale, rootScale = number(owner:GetEffectiveScale()), number(UIParent:GetEffectiveScale())
    if not ownerScale or ownerScale <= 0 or not rootScale or rootScale <= 0 then return end
    local width, height = number(UIParent:GetWidth()), number(UIParent:GetHeight())
    local ownerWidth, ownerHeight = number(owner:GetWidth()), number(owner:GetHeight())
    if not width or width <= 0 or not height or height <= 0 or not ownerWidth or not ownerHeight then return end
    local scale = ownerScale / rootScale
    local left, top = number(owner:GetLeft()), number(owner:GetTop())
    local rootLeft = UIParent.GetLeft and number(UIParent:GetLeft()) or 0
    local rootTop = UIParent.GetTop and number(UIParent:GetTop()) or height
    local inset = WindowMove.EdgeInset
    local footprintWidth = footprint and footprint.width or ownerWidth + extraWidth
    local footprintHeight = footprint and footprint.height or ownerHeight
    local visibleX, visibleY = width - footprintWidth * scale, height - footprintHeight * scale
    return {
        rootScale = rootScale, scale = scale, width = width, height = height, panelHeight = ownerHeight,
        -- Use the same inset as the dock layout so holding the pointer at an edge keeps its scale stable.
        maxX = math.max(0, visibleX - inset * scale), maxY = math.max(0, visibleY - inset * scale),
        visibleX = visibleX, visibleY = visibleY,
        x = left and left * scale - rootLeft, y = top and rootTop - top * scale,
    }
end

local function moverSettings()
    local mover = Flux and Flux.WindowMover
    if not (mover and mover.Settings and mover.Apply) then return end
    local settings = mover.Settings()
    if type(settings) == "table" and settings.enabled ~= false and type(settings.frames) == "table" then
        return mover, settings
    end
end

local function canDrag(settings)
    if not settings then return true end
    if settings.lock then return false end
    if not settings.requireModifier then return true end
    if settings.modifier == "CTRL" then return IsControlKeyDown and IsControlKeyDown() end
    if settings.modifier == "ALT" then return IsAltKeyDown and IsAltKeyDown() end
    return IsShiftKeyDown and IsShiftKeyDown()
end

local function cursor(scale)
    if not GetCursorPosition then return end
    local x, y = GetCursorPosition()
    x, y = number(x), number(y)
    if x and y then return x / scale, y / scale end
end

local function clamp(value, maximum)
    return math.max(0, math.min(value, maximum))
end

local function near(a, b)
    return a and b and math.abs(a - b) < 0.1
end

local function snappedPoint(settings, g, x, y)
    local step = number(settings.snap)
    if step and step > 0 then
        x = math.floor(x / g.scale / step + 0.5) * step * g.scale
        local bottom = (g.height - y) / g.scale - g.panelHeight
        bottom = math.floor(bottom / step + 0.5) * step
        y = g.height - (bottom + g.panelHeight) * g.scale
    end
    return clamp(x, g.maxX), clamp(y, g.maxY)
end

local function directPoint(owner, g, x, y, settings)
    if not (owner.ClearAllPoints and owner.SetPoint) then return end
    if owner.CanChangeProtectedState then
        local ok, allowed = pcall(owner.CanChangeProtectedState, owner)
        if not ok or allowed == false then return end
    end
    local restrictions = C_RestrictedActions
    if restrictions and restrictions.CheckAllowProtectedFunctions then
        local ok, allowed = pcall(restrictions.CheckAllowProtectedFunctions, owner, true)
        if not ok or allowed == false then return end
    end
    local points = {}
    if owner.GetNumPoints and owner.GetPoint then
        for index = 1, owner:GetNumPoints() do points[index] = {owner:GetPoint(index)} end
    end
    -- Older WindowMover versions synchronously reapply native session points
    -- from their SetPoint hook. Suppress that hook only for this anchor write.
    local enabled = settings and settings.enabled
    if settings then settings.enabled = false end
    local ok = pcall(function()
        owner:ClearAllPoints()
        owner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / g.scale, -y / g.scale)
    end)
    if not ok and #points > 0 then
        pcall(function()
            owner:ClearAllPoints()
            for _, point in ipairs(points) do owner:SetPoint(unpack(point, 1, 5)) end
        end)
    end
    if settings then settings.enabled = enabled end
    return ok
end

local function applyMover(mover, settings, owner, g, x, y, persist)
    local name = owner.GetName and owner:GetName()
    if not name then return false end
    local old, record = settings.frames[name], {}
    if type(old) == "table" then
        for key, value in pairs(old) do record[key] = value end
    end
    -- WindowMover stores bottom-left offsets in the positioned frame's scale.
    record.x, record.y = x / g.scale, (g.height - y) / g.scale - g.panelHeight
    settings.frames[name] = record
    local ok = pcall(mover.Apply, name, owner)
    if not persist or not ok then settings.frames[name] = old end
    return ok, name, old
end

local function place(controller, owner, g, x, y, persist, footprint)
    if controller.placing or combat() or (owner.IsForbidden and owner:IsForbidden()) then return end
    x, y = clamp(x, g.maxX), clamp(y, g.maxY)
    if near(g.x, x) and near(g.y, y) then return end
    controller.placing = true
    local mover, settings = moverSettings()
    local ok, name, old
    local override = controller.override
    if override and override.owner == owner and override.mover == mover then
        x, y = snappedPoint(settings, g, x, y)
        ok = directPoint(owner, g, x, y, settings)
        if ok then override.x, override.y = x, y end
    elseif mover and owner.GetName and owner:GetName() then
        ok, name, old = applyMover(mover, settings, owner, g, x, y, persist and settings.savePosition ~= false)
    else
        ok = directPoint(owner, g, x, y)
    end

    local actual = ok and controller:Geometry(owner, footprint)
    if name and actual and actual.x and actual.y then
        local expectedX, expectedY = snappedPoint(settings, actual, x, y)
        if not (near(actual.x, expectedX) and near(actual.y, expectedY)) then
            settings.frames[name] = old
            -- WindowMover's lock governs manual dragging. The viewport still needs room for the tabs.
            local placed = directPoint(owner, actual, expectedX, expectedY, settings)
            actual = placed and controller:Geometry(owner, footprint) or nil
            if actual and near(actual.x, expectedX) and near(actual.y, expectedY) then
                controller.override = {owner = owner, mover = mover, name = name, x = expectedX, y = expectedY}
                controller:FollowMover(mover)
            else
                actual = nil
            end
        end
    end
    controller.placing = nil
    if not actual or not actual.x or not actual.y or (near(g.x, actual.x) and near(g.y, actual.y)) then
        if name then settings.frames[name] = old end
        return
    end
    return {x = actual.x, y = actual.y}
end

function WindowMove.Attach(handle, readOwner, saved, onMoved, readExtraWidth)
    local controller = {}
    local geometryHooks = setmetatable({}, {__mode = "k"})

    function controller:FollowMover(mover)
        if self.hookedMover == mover or type(hooksecurefunc) ~= "function" then return end
        local ok = pcall(hooksecurefunc, mover, "Apply", function(name, frame)
            local override = self.override
            if self.placing or combat() or not override or override.mover ~= mover or override.name ~= name
                or frame and frame ~= override.owner or readOwner() ~= override.owner
                or not (handle.IsVisible and handle:IsVisible()) then return end
            local owner = override.owner
            if owner.IsForbidden and owner:IsForbidden() then return end
            local manager, settings = moverSettings()
            if manager ~= mover then return end
            local g = self:Geometry(owner)
            if not g then return end
            local x, y = clamp(override.x, g.maxX), clamp(override.y, g.maxY)
            if near(g.x, x) and near(g.y, y) then return end
            self.placing = true
            directPoint(owner, g, x, y, settings)
            self.placing = nil
        end)
        if ok then self.hookedMover = mover end
    end

    function controller:ReleaseOverride()
        local override = self.override
        if not override then return end
        self.override = nil
        local owner = override.owner
        local function restore()
            if self.override and self.override.owner == owner then return end
            if not combat() and (not owner.IsVisible or owner:IsVisible()) then
                pcall(override.mover.Apply, override.name, owner)
            end
        end
        if combat() then
            local defer = Flux and Flux.Combat and Flux.Combat.Defer
            if defer then defer("fluxlogistics.classic.position." .. override.name, restore) end
        else restore() end
    end

    function controller:Geometry(owner, footprint)
        local extraWidth = readExtraWidth and number(readExtraWidth(owner)) or 0
        return geometry(owner, math.max(0, extraWidth), footprint)
    end

    function controller:PreserveResizeAnchor(owner, before)
        if self.placing or combat() or readOwner() ~= owner or (owner.IsForbidden and owner:IsForbidden()) then return end
        local g = self:Geometry(owner)
        if not (g and g.x and g.y and before.x and before.y) then return end
        local x, y = clamp(before.x, g.maxX), clamp(before.y, g.maxY)
        if near(g.x, x) and near(g.y, y) then return end
        -- A native bottom anchor moves the top during resize. Keep the visual anchor without a new saved drag.
        local _, settings = moverSettings()
        self.placing = true
        directPoint(owner, g, x, y, settings)
        self.placing = nil
    end

    function controller:Stop()
        if not self.drag then return end
        self.drag = nil
        handle:SetScript("OnUpdate", nil)
    end

    function controller:Restore(owner)
        if self.drag or not owner then return end
        if self.override and self.override.owner ~= owner then self:ReleaseOverride() end
        local position = self.sessionPosition or saved.classicPosition
        if type(position) ~= "table" then return end
        local x, y = number(position.x), number(position.y)
        local g = x and y and self:Geometry(owner)
        if g then
            local exact = x == clamp(x, g.maxX) and y == clamp(y, g.maxY)
            place(self, owner, g, x, y, exact and not self.sessionPosition)
        end
    end

    function controller:ReflowViewport(owner, dockWidth, dockHeight, railWidth)
        if self.placing or combat() or readOwner() ~= owner then return end
        local g = self:Geometry(owner)
        if not (g and g.x and g.y) then return end
        local viewport = self.viewport
        if viewport and viewport.owner == owner and viewport.width == g.width and viewport.height == g.height
            and viewport.scale == g.scale and viewport.rootScale == g.rootScale
            and viewport.dockWidth == dockWidth and viewport.dockHeight == dockHeight
            and viewport.railWidth == railWidth then return end
        if self.drag then self:Stop() end

        local inset = WindowMove.EdgeInset
        local fit = math.max(0.1, math.min(1, (g.width / g.scale - inset) / (dockWidth + railWidth),
            (g.height / g.scale - inset) / dockHeight))
        local footprint = {width = math.ceil(dockWidth * fit) + railWidth * fit, height = math.ceil(dockHeight * fit)}
        local limits = self:Geometry(owner, footprint)
        local savedPosition = self.sessionPosition or saved.classicPosition
        local x = type(savedPosition) == "table" and number(savedPosition.x) or g.x
        local y = type(savedPosition) == "table" and number(savedPosition.y) or g.y
        x, y = clamp(x, limits.maxX), clamp(y, limits.maxY)
        if not (near(g.x, x) and near(g.y, y)) and not place(self, owner, limits, x, y, false, footprint) then return end
        self.viewport = {owner = owner, width = g.width, height = g.height, scale = g.scale, rootScale = g.rootScale,
            dockWidth = dockWidth, dockHeight = dockHeight, railWidth = railWidth}
    end

    function controller:WatchScale(owner)
        if geometryHooks[owner] or type(hooksecurefunc) ~= "function" or not onMoved then return end
        local pending, scaleChanged
        local function queue(changedScale)
            if self.placing or readOwner() ~= owner or not handle:IsVisible() then return end
            scaleChanged = scaleChanged or changedScale
            if pending then return end
            local function refresh()
                local rescale = scaleChanged
                pending, scaleChanged = nil, nil
                if readOwner() ~= owner or not handle:IsVisible() then return end
                local g = self:Geometry(owner)
                local clipped = g and g.x and g.y
                    and (g.x < -0.1 or g.y < -0.1 or g.x > g.visibleX + 0.1 or g.y > g.visibleY + 0.1)
                if not (rescale or clipped) then return end
                if clipped then
                    -- Native docking and WindowMover place the host without its exterior profession tabs.
                    self.viewport = nil
                    if combat() then return end
                end
                onMoved(owner)
            end
            pending = true
            if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
        end
        local scale = type(owner.SetScale) == "function"
            and pcall(hooksecurefunc, owner, "SetScale", function() queue(true) end)
        local position = type(owner.SetPoint) == "function"
            and pcall(hooksecurefunc, owner, "SetPoint", function() queue(false) end)
        if scale or position then geometryHooks[owner] = true end
    end

    local function move()
        local drag = controller.drag
        local owner = drag and drag.owner
        if not owner then return end
        if combat() or owner ~= readOwner() or owner.IsVisible and not owner:IsVisible() then
            controller:Stop()
            return
        end
        local _, settings = moverSettings()
        if settings and settings.lock then
            controller:Stop()
            return
        end
        local g = controller:Geometry(owner)
        if not g then return end
        local mouseX, mouseY = cursor(g.rootScale)
        if not mouseX then return end
        local persist = not settings or settings.savePosition ~= false
        local x = drag.x + mouseX - drag.mouseX
        local y = drag.y + drag.mouseY - mouseY
        local position = place(controller, owner, g, x, y, persist)
        if not position then return end
        if persist then
            saved.classicPosition, controller.sessionPosition = position, nil
        else
            controller.sessionPosition = position
        end
        if onMoved then onMoved(owner) end
    end

    handle:EnableMouse(true)
    handle:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" or combat() then return end
        local _, settings = moverSettings()
        if not canDrag(settings) then return end
        local owner = readOwner()
        if not owner or owner.IsVisible and not owner:IsVisible() then return end
        local g = controller:Geometry(owner)
        if not g or not g.x or not g.y then return end
        local mouseX, mouseY = cursor(g.rootScale)
        if not mouseX then return end
        controller.drag = {owner = owner, x = g.x, y = g.y, mouseX = mouseX, mouseY = mouseY}
        handle:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                controller:Stop()
                return
            end
            move()
        end)
    end)
    handle:SetScript("OnMouseUp", function(_, button)
        if button ~= "LeftButton" then return end
        move()
        controller:Stop()
    end)
    if handle.HookScript then
        handle:HookScript("OnHide", function()
            controller:Stop()
            controller:ReleaseOverride()
        end)
    end

    return controller
end
