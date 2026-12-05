local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local Tabs = {Width = 46}
FC.ClassicProfessionTabs = Tabs

local HEIGHT = 44
local GAP = 2
local ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local ENCHANTING_SKILL, ENCHANTING_OPENER = 333, 7411

local function positiveID(value)
    if issecretvalue and issecretvalue(value) then return end
    local id = tonumber(value)
    if id and id > 0 and id < math.huge and id % 1 == 0 then return id end
end

local function skillRank(value)
    if issecretvalue and issecretvalue(value) then return end
    local rank = tonumber(value)
    if rank and rank >= 0 and rank < math.huge then return math.floor(rank) end
end

local function validIcon(texture)
    if issecretvalue and issecretvalue(texture) then return end
    if (type(texture) == "string" and texture ~= "") or (type(texture) == "number" and positiveID(texture)) then
        return texture
    end
end

local function professionIcon(texture, spellID)
    local icon = validIcon(texture)
    if icon then return icon end
    local lookup = C_Spell and C_Spell.GetSpellTexture or GetSpellTexture
    if spellID and lookup then
        local ok, native = pcall(lookup, spellID)
        if ok then icon = validIcon(native) end
    end
    return icon or ICON
end

local function canPivot(button, rail)
    return button.spellID and rail.canPivot and rail.canPivot(button.profession)
end

local function activeRail(rail)
    if not rail.frame:IsVisible() or (InCombatLockdown and InCombatLockdown()) then return false end
    local classic = FC.ClassicProfessions
    return not (classic and classic.GetActiveOwner and classic.GetActiveOwner() ~= rail.owner)
end

local function canUse(button, rail)
    if not button.profession or not button:IsVisible() or not activeRail(rail) then return false end
    if not button.selected and rail.canSwitch and not rail.canSwitch() then return false end
    if button.readOnly then return canPivot(button, rail) end
    local catalog = FC.Catalog
    return not (catalog and catalog.IsForeignSession and catalog.IsForeignSession())
        or (catalog.IsActiveCraftEnchanting and catalog.IsActiveCraftEnchanting(rail.owner)) == true
end

local function hideTooltip(button)
    if GameTooltip and GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function showTooltip(button)
    if not (GameTooltip and button.tooltipName) then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(button.tooltipName)
    if button.tooltipRank and button.tooltipMaxRank then
        GameTooltip:AddLine(("%d / %d"):format(button.tooltipRank, button.tooltipMaxRank), 1, 1, 1)
    end
    GameTooltip:Show()
end

local function newTab(rail)
    local button = CreateFrame("Button", nil, rail.frame)
    button:Hide()
    button:SetSize(Tabs.Width, HEIGHT)
    button:RegisterForClicks("LeftButtonUp")
    button.rim = button:CreateTexture(nil, "BACKGROUND")
    button.rim:SetPoint("CENTER", -1, 0)
    local well = button:CreateTexture(nil, "BORDER")
    well:SetPoint("TOPLEFT", button.rim, "TOPLEFT", 1, -1)
    well:SetPoint("BOTTOMRIGHT", button.rim, "BOTTOMRIGHT", -1, 1)
    well:SetColorTexture(0.08, 0.065, 0.043)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("CENTER", button.rim, "CENTER")
    local hover = button:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints(button.icon)
    hover:SetColorTexture(0.91, 0.75, 0.45, 0.18)
    hover:SetBlendMode("ADD")
    button:SetScript("OnEnter", showTooltip)
    button:SetScript("OnLeave", hideTooltip)
    button:SetScript("OnHide", hideTooltip)
    button:SetScript("OnClick", function(self)
        if not canUse(self, rail) then return end
        if self.selected then
            if rail.onActiveClick then rail.onActiveClick(self.professionID) end
            return
        end
        local ok, message = FC.Clients.SwitchProfession(self.professionID)
        if not ok and rail.notify and message then rail.notify(message) end
    end)
    return button
end

local function refreshProxy(button, rail)
    local flux = _G.Flux
    local proxy = flux and flux.SecureClickProxy
    if not button.proxy and button.spellID and proxy and proxy.Attach and proxy.Refresh then
        button.proxy = proxy
        proxy.Attach(button, {
            spell = function() return button.spellID end,
            enabled = function() return not button.selected and canUse(button, rail) end,
            clicks = "LeftButtonUp",
        })
    end
    if button.proxy then button.proxy.Refresh(button) end
end

local function queueProxyPlacement(rail)
    if rail.positionQueued or rail.count == 0 or not activeRail(rail) then return end
    local function place()
        rail.positionQueued = nil
        if not activeRail(rail) then return end
        for index = 1, rail.count do refreshProxy(rail.buttons[index], rail) end
    end
    -- The rail follows the panel anchor. A shown secure overlay is screen-anchored.
    if C_Timer and C_Timer.After then
        rail.positionQueued = true
        C_Timer.After(0, place)
    else place() end
end

local function setActionAlpha(button, rail, canSwitch)
    local disabled = (not button.selected and not canSwitch) or (button.readOnly and not canPivot(button, rail))
    button:SetAlpha(disabled and 0.50 or 1)
end

local function refreshActions(rail)
    local canSwitch = not rail.canSwitch or rail.canSwitch()
    for index = 1, rail.count do
        local button = rail.buttons[index]
        setActionAlpha(button, rail, canSwitch)
        refreshProxy(button, rail)
    end
end

local function layout(rail)
    if rail.count == 0 then return end
    local available = rail.frame:GetHeight()
    if available <= 0 then return end
    local height = math.min(HEIGHT, math.max(1, math.floor((available - GAP * (rail.count - 1)) / rail.count)))
    local icon = math.max(1, height - 6)
    local rim = math.min(height, icon + 4)
    for index = 1, rail.count do
        local button = rail.buttons[index]
        button:SetHeight(height)
        button.icon:SetSize(icon, icon)
        button.rim:SetSize(rim, rim)
        refreshProxy(button, rail)
    end
end

local function refresh(rail, active, readOnly, professions)
    local seen, count = {}, 0
    local activeID = not readOnly and positiveID(active) or nil
    local canSwitch = not rail.canSwitch or rail.canSwitch()
    professions = professions or FC.Clients.ListProfessions()
    local craftRank, craftMaximum
    local catalog = FC.Catalog
    if rail.owner == _G.CraftFrame and activeID == ENCHANTING_SKILL and catalog and catalog.ReadClassicCraftEnchanting then
        local enchanting, _, rank, maximum = catalog.ReadClassicCraftEnchanting(professions)
        rank, maximum = skillRank(rank), positiveID(maximum)
        if enchanting == true and rank and maximum then craftRank, craftMaximum = rank, maximum end
    end
    for _, profession in ipairs(professions) do
        local id = positiveID(profession.id)
        if id and not seen[id] and profession.opensTradeSkill ~= false
            and type(profession.name) == "string" and profession.name ~= "" then
            count = count + 1
            seen[id] = true
            local button = rail.buttons[count]
            if not button then
                button = newTab(rail)
                if count == 1 then button:SetPoint("TOPLEFT")
                else button:SetPoint("TOPLEFT", rail.buttons[count - 1], "BOTTOMLEFT", 0, -GAP) end
                rail.buttons[count] = button
            end
            local spellID = positiveID(profession.spellID)
            -- CraftFrame reports the Enchanting skill line even with a ranked spellbook identity.
            local selected = id == activeID or (activeID == ENCHANTING_SKILL
                and (positiveID(profession.skillLineID) == ENCHANTING_SKILL
                    or id == ENCHANTING_OPENER or spellID == ENCHANTING_OPENER))
            local rank = selected and craftRank or skillRank(profession.rank)
            local maxRank = selected and craftMaximum or positiveID(profession.maxRank)
            local tooltipChanged = button.professionID ~= id or button.tooltipName ~= profession.name
                or button.tooltipRank ~= rank or button.tooltipMaxRank ~= maxRank
            button.tooltipName, button.tooltipRank, button.tooltipMaxRank = profession.name, rank, maxRank
            button.profession, button.professionID = profession, id
            button.spellID, button.selected = spellID, selected
            button.readOnly = readOnly
            button.icon:SetTexture(professionIcon(profession.texture, button.spellID))
            setActionAlpha(button, rail, canSwitch)
            if button.selected then
                button.rim:SetColorTexture(0.96, 0.72, 0.32)
                button.icon:SetVertexColor(1, 1, 1)
            else
                button.rim:SetColorTexture(0.36, 0.28, 0.16)
                button.icon:SetVertexColor(0.92, 0.92, 0.92)
            end
            button:Show()
            if tooltipChanged and GameTooltip and GameTooltip:IsOwned(button) and GameTooltip:IsShown() then
                showTooltip(button)
            end
        end
    end
    for index = count + 1, #rail.buttons do
        local button = rail.buttons[index]
        if button.profession then
            button.profession, button.professionID, button.spellID = nil, nil, nil
            button.tooltipName, button.tooltipRank, button.tooltipMaxRank = nil, nil, nil
            button.selected, button.readOnly = nil, nil
            button.icon:SetTexture(nil)
            button:Hide()
            if button.proxy then button.proxy.Refresh(button) end
        end
    end
    rail.count, rail.active = count, activeID
    rail.frame:SetShown(count > 0)
    layout(rail)
end

function Tabs.Attach(owner, options)
    options = options or {}
    local left, top, bottom = options.left or 0, options.top or 60, options.bottom or 12
    local frame = CreateFrame("Frame", nil, owner)
    frame:SetWidth(Tabs.Width)
    frame:Hide()
    local rail = {frame = frame, owner = owner, buttons = {}, count = 0, notify = options.notify,
        onActiveClick = options.onActiveClick, canSwitch = options.canSwitch, canPivot = options.canPivot,
        Refresh = refresh, RefreshActions = refreshActions}
    frame:SetScript("OnSizeChanged", function() layout(rail) end)
    function rail:SetAnchor(anchor, scale)
        anchor, scale = anchor or owner, scale or 1
        if anchor ~= self.anchor or scale ~= self.scale then
            self.anchor, self.scale = anchor, scale
            frame:ClearAllPoints()
            frame:SetScale(scale)
            frame:SetPoint("TOPLEFT", anchor, "TOPRIGHT", left, -top)
            frame:SetPoint("BOTTOMLEFT", anchor, "BOTTOMRIGHT", left, bottom)
            layout(self)
        end
        queueProxyPlacement(self)
    end
    rail:SetAnchor(options.anchor)
    if type(hooksecurefunc) == "function" and type(owner.SetPoint) == "function" then
        pcall(hooksecurefunc, owner, "SetPoint", function() queueProxyPlacement(rail) end)
    end
    return rail
end
