local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local surfaceByOwner = {}
local Classic = {surfaces = surfaceByOwner}
FC.ClassicProfessions = Classic

local callbacks, activeOwner, requestedView, closePending, pendingCraftOpen, tradeSourceChanging

local function inCombat()
    return InCombatLockdown and InCombatLockdown()
end

local function visible(frame)
    return frame and frame.IsVisible and frame:IsVisible()
end

local function currentOwner(preferred)
    if visible(preferred) then return preferred end
    if visible(activeOwner) then return activeOwner end
    if visible(_G.CraftFrame) then return _G.CraftFrame end
    if visible(_G.TradeSkillFrame) then return _G.TradeSkillFrame end
end

function Classic.GetActiveOwner()
    return currentOwner()
end

local function foreign(owner)
    return owner == _G.TradeSkillFrame and FC.Catalog and FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession()
end

function Classic.HandleWindowEvent(event)
    if event == "TRADE_SKILL_CLOSE" then tradeSourceChanging = nil end
    if event == "CRAFT_SHOW" or event == "CRAFT_CLOSE" then
        local surface = surfaceByOwner[_G.CraftFrame]
        if surface then surface.craftCover = nil end
    end
    if event == "TRADE_SKILL_SHOW" then
        pendingCraftOpen = nil
        local owner = _G.TradeSkillFrame
        local surface = surfaceByOwner[owner]
        if surface and surface.view == "linked" and foreign(owner) then
            -- Another link from the same player can have the same visible profession title.
            surface.linkedOpening = (surface.linkedOpening or 0) + 1
        end
        return owner
    elseif event == "CRAFT_CLOSE" then
        pendingCraftOpen = nil
    elseif event == "CRAFT_SHOW" or (event == "CRAFT_UPDATE" and pendingCraftOpen) then
        -- CRAFT_SHOW can precede both the load-on-demand frame and its Enchanting identity.
        local owner = _G.CraftFrame
        if visible(owner) and FC.Clients.CurrentProfessionID(nil, owner) then
            pendingCraftOpen = nil
            return owner
        end
        pendingCraftOpen = true
    end
end

local function read(method, ...)
    if type(method) ~= "function" then return end
    local ok, a, b, c, d, e, f = pcall(method, ...)
    if ok then return a, b, c, d, e, f end
end

local function checked(value)
    if issecretvalue and issecretvalue(value) then return false end
    return value == true or value == 1
end

local function playerCasting(method)
    local name = read(method, "player")
    if issecretvalue and issecretvalue(name) then return true end
    return name ~= nil and name ~= false
end

local function executionBusy()
    local execution = FC.Execution
    return execution and ((execution.IsBusy and execution.IsBusy())
        or (execution.HasNativeCraftPending and execution.HasNativeCraftPending()))
end

local function nativeRecasts()
    local casts = read(C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts)
    if issecretvalue and issecretvalue(casts) then return true end
    return type(casts) == "number" and casts > 0
end

local function busy()
    return executionBusy() or nativeRecasts() or playerCasting(UnitCastingInfo) or playerCasting(UnitChannelInfo)
end

local function canSwitch()
    return not (executionBusy() or nativeRecasts()
        or checked(select(6, read(UnitCastingInfo, "player")))
        or checked(select(6, read(UnitChannelInfo, "player"))))
end

local function nativeLine(owner)
    local name
    if owner == _G.CraftFrame then
        if FC.Catalog and FC.Catalog.ReadClassicCraftEnchanting then
            local _, title = FC.Catalog.ReadClassicCraftEnchanting()
            name = title
        else
            name = read(GetCraftDisplaySkillLine)
            if name == nil then name = read(GetCraftName) end
        end
    else name = read(GetTradeSkillLine) end
    if not (issecretvalue and issecretvalue(name)) and type(name) == "string" then return name end
end

local function knownCraftTitle(name)
    if not (issecretvalue and issecretvalue(name)) and type(name) == "string" and name ~= ""
        and name ~= "UNKNOWN" and name ~= _G.UNKNOWN then return name end
end

local function canHoldCraftCover(cover)
    if not cover then return false end
    local mode = read(CraftIsEnchanting)
    if not (issecretvalue and issecretvalue(mode)) and (mode == false or mode == 0) then return false end
    local title = knownCraftTitle(read(GetCraftDisplaySkillLine)) or knownCraftTitle(read(GetCraftName))
    if not title or title == cover.title then return true end
    local skill = FC.Clients.ProfessionSkillLineID
    return skill and skill(nil, title) == 333
end

local function sourceFlag(name)
    local active = false
    for _, api in ipairs({_G, C_TradeSkillUI}) do
        local getter = api[name]
        if type(getter) == "function" then
            local ok, value = pcall(getter)
            if not ok or (issecretvalue and issecretvalue(value)) then return end
            if checked(value) then active = true
            elseif value ~= nil and value ~= false and value ~= 0 then return end
        end
    end
    return active
end

function Classic.IsTradeSourceChanging()
    return tradeSourceChanging == true or sourceFlag("IsDataSourceChanging") ~= false
end

local function linkedLine(owner)
    if owner ~= _G.TradeSkillFrame or not visible(owner) or sourceFlag("IsNPCCrafting") ~= false
        or Classic.IsTradeSourceChanging() then return end
    local linked, guild, member = sourceFlag("IsTradeSkillLinked"), sourceFlag("IsTradeSkillGuild"),
        sourceFlag("IsTradeSkillGuildMember")
    if linked == nil or guild == nil or member == nil then return end
    if linked or guild or member then return nativeLine(owner) end
end

local function professionNameMatches(profession, name)
    return name == profession.name or name == profession.spellName or name == profession.skillName
end

local function skillLine(profession)
    return profession.skillLineID or FC.Clients.ProfessionSkillLineID(profession.id, profession.name) or profession.id
end

local function linkedPivot(owner, professions)
    local name = linkedLine(owner)
    if not name or name == "" then return end
    local skill = FC.Clients.ProfessionSkillLineID(nil, name)
    for _, profession in ipairs(professions) do
        if professionNameMatches(profession, name) then
            local known = skillLine(profession)
            if skill and skill ~= known then return end
            skill = known
        end
    end
    if skill then return {name = name, skill = skill} end
end

local function sameHost(surface, session)
    local owner = session.owner
    return surface.session == session and Classic.GetActiveOwner() == owner and not foreign(owner)
        and (not session.name or nativeLine(owner) == session.name)
end

local function sameSource(surface, session)
    return sameHost(surface, session) and sourceFlag("IsDataSourceChanging") == false
        and FC.Clients.CurrentProfessionID(nil, session.owner) == session.id
end

local function ownedSession(surface, owner, id)
    local name = nativeLine(owner)
    local collapsed, filters = {}, {}
    if name and name ~= "" then
        -- Native dismissal can make the book unreadable before OnHide runs.
        -- Keep only the header identities opened on this exact owned source.
        surface.openedHeaders = surface.openedHeaders or {}
        local key = tostring(id) .. "\031" .. name
        collapsed = surface.openedHeaders[key] or collapsed
        surface.openedHeaders[key] = collapsed
        surface.stockFilters = surface.stockFilters or {}
        filters = surface.stockFilters[key] or filters
        surface.stockFilters[key] = filters
    end
    return {owner = owner, id = id, name = name, collapsed = collapsed, filters = filters, attemptedFilters = {}}
end

local function headers(owner, visit)
    local craft = owner == _G.CraftFrame
    local count, info = GetNumTradeSkills, GetTradeSkillInfo
    if craft then count, info = GetNumCrafts, GetCraftInfo end
    local total = read(count)
    if type(total) ~= "number" or total <= 0 or type(info) ~= "function" then return false end
    local seen, parent, index = {}, nil, 1
    while index <= total do
        local name, second, third, fourth, fifth = read(info, index)
        local kind, expanded = second, fourth
        if craft then kind, expanded = third, fifth end
        if type(name) == "string" and (kind == "header" or kind == "subheader") then
            local key = kind .. "\031" .. (kind == "subheader" and parent or "") .. "\031" .. name
            local occurrence = (seen[key] or 0) + 1
            seen[key] = occurrence
            key = key .. "\031" .. occurrence
            if kind == "header" then parent = key end
            local state
            if not (issecretvalue and issecretvalue(expanded)) then
                if checked(expanded) then state = true
                elseif expanded == false or expanded == 0 then state = false end
            end
            if visit(index, key, state) then total = read(count) or total end
        end
        index = index + 1
    end
    return true
end

local function checkboxState(button)
    if button then return read(button.GetChecked, button) end
end

local function knownFlag(value)
    if issecretvalue and issecretvalue(value) then return end
    if value == true or value == 1 then return true end
    if value == false or value == 0 then return false end
end

local function selectorState(getter, index)
    if type(getter) ~= "function" then return end
    local ok, value = pcall(getter, index)
    if not ok or (issecretvalue and issecretvalue(value)) then return end
    if value == nil then return false end
    return knownFlag(value)
end

local function filterChoices(getChoices)
    local function collect(ok, ...)
        if not ok then return end
        local choices = {}
        for index = 1, select("#", ...) do
            local name = select(index, ...)
            if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" then return end
            choices[index] = name
        end
        return choices
    end
    if type(getChoices) == "function" then return collect(pcall(getChoices)) end
end

local function reversibleFilters(owner, attempted)
    local actions = {}
    local function add(key, clear, isDefault, restore)
        if not attempted[key] then actions[#actions + 1] = {clear, key = key, isDefault = isDefault, restore = restore} end
    end
    local function choice(key, getter, setter, list)
        if type(setter) ~= "function" or selectorState(getter, 0) ~= false then return end
        local selected, title
        for index, name in ipairs(filterChoices(list) or {}) do
            local value = selectorState(getter, index)
            if value == nil or (value and selected) then return end
            if value then selected, title = index, name end
        end
        if not selected or title == "" then return end
        local function set(index)
            if owner == _G.CraftFrame then return setter(index) end
            return setter(index, 1, 1)
        end
        add(key, function() return set(0) end,
            function() return selectorState(getter, 0) end,
            function(current)
                local choices = filterChoices(list)
                if not choices or choices[selected] ~= title or not current() then return false end
                return set(selected)
            end)
    end
    local function toggle(key, getter, setter, button)
        if type(setter) ~= "function" then return end
        local function value()
            local flag = knownFlag(read(getter))
            if flag == nil then return knownFlag(checkboxState(button)) end
            return flag
        end
        if value() ~= true then return end
        local function set(on)
            local accepted = setter(on)
            if accepted ~= false and button and button.SetChecked then button:SetChecked(on) end
            return accepted
        end
        add(key, function() return set(false) end, function()
            local current = value()
            if current ~= nil then return not current end
        end, function() return set(true) end)
    end
    if owner == _G.CraftFrame then
        if FC.target ~= "era" then
            choice("craftSlot", GetCraftFilter, SetCraftFilter, GetCraftSlots)
            toggle("craftMakeable", nil, CraftOnlyShowMakeable, _G.CraftFrameAvailableFilterCheckButton)
        end
        return actions
    end
    choice("subclass", GetTradeSkillSubClassFilter, SetTradeSkillSubClassFilter, GetTradeSkillSubClasses)
    choice("slot", GetTradeSkillInvSlotFilter, SetTradeSkillInvSlotFilter, GetTradeSkillInvSlots)
    if FC.target ~= "era" then
        toggle("makeable", GetOnlyShowMakeable, TradeSkillOnlyShowMakeable, _G.TradeSkillFrameAvailableFilterCheckButton)
    end
    if FC.target == "classic" then toggle("skillUps", GetOnlyShowSkillUps, TradeSkillOnlyShowSkillUps) end
    local function levelRange()
        local low, high = read(GetTradeSkillItemLevelFilter)
        if issecretvalue and (issecretvalue(low) or issecretvalue(high)) then return end
        if type(low) == "number" and type(high) == "number" and low >= 0 and high >= low and high < math.huge then
            return low, high
        end
    end
    local low, high = levelRange()
    if low and high > 0 and type(SetTradeSkillItemLevelFilter) == "function" then
        add("level", function() return SetTradeSkillItemLevelFilter(0, 0) end, function()
            local currentLow, currentHigh = levelRange()
            if currentLow then return currentLow == 0 and currentHigh == 0 end
        end, function() return SetTradeSkillItemLevelFilter(low, high) end)
    end
    local function itemName()
        if type(GetTradeSkillItemNameFilter) ~= "function" then return end
        local ok, name = pcall(GetTradeSkillItemNameFilter)
        if not ok or (issecretvalue and issecretvalue(name)) then return end
        if name == nil then return "" end
        if type(name) == "string" then return name end
    end
    local name = itemName()
    if name and name ~= "" and type(SetTradeSkillItemNameFilter) == "function" then
        add("name", function() return SetTradeSkillItemNameFilter("") end, function()
            local current = itemName()
            if current ~= nil then return current == "" end
        end, function() return SetTradeSkillItemNameFilter(name) end)
    end
    return actions
end

local function filterActions(owner)
    local actions = {}
    local function add(method, ...)
        if type(method) == "function" then actions[#actions + 1] = {method, ...} end
    end
    local function toggleOff(value, method)
        if value == nil or checked(value) then add(method, false) end
    end
    if owner == _G.CraftFrame then
        if FC.target ~= "era" then
            if not checked(read(GetCraftFilter, 0)) then add(SetCraftFilter, 0) end
            toggleOff(checkboxState(_G.CraftFrameAvailableFilterCheckButton), CraftOnlyShowMakeable)
        end
    else
        if not checked(read(GetTradeSkillSubClassFilter, 0)) then add(SetTradeSkillSubClassFilter, 0, 1, 1) end
        if not checked(read(GetTradeSkillInvSlotFilter, 0)) then add(SetTradeSkillInvSlotFilter, 0, 1, 1) end
        if FC.target ~= "era" then
            local makeable = read(GetOnlyShowMakeable)
            if makeable == nil then makeable = checkboxState(_G.TradeSkillFrameAvailableFilterCheckButton) end
            toggleOff(makeable, TradeSkillOnlyShowMakeable)
            if FC.target == "classic" then toggleOff(read(GetOnlyShowSkillUps), TradeSkillOnlyShowSkillUps) end
            add(SetTradeSkillItemLevelFilter, 0, 0)
            add(SetTradeSkillItemNameFilter, "")
        end
    end
    return actions
end

function Classic.IsPreparing(owner)
    local surface = surfaceByOwner[owner or activeOwner]
    return surface and surface.session and surface.session.preparing == true or false
end

local function prepareSoon(surface)
    local session = surface.session
    if not surface.ownsList or not session or session.scheduled or session.preparing or (session.checked and not session.reveal)
        or not (C_Timer and C_Timer.After) then return end
    session.scheduled = true
    C_Timer.After(0, function()
        session.scheduled = nil
        if not surface.ownsList or inCombat() or busy() or not sameSource(surface, session) then return end
        local owner = session.owner
        local expand = ExpandTradeSkillSubClass
        if owner == _G.CraftFrame then expand = ExpandCraftSkillLine end
        local reveal = session.reveal
        local actions = reveal and filterActions(owner)
            or (not session.filtersChecked and reversibleFilters(owner, session.attemptedFilters)) or {}
        local collapsed = false
        local ready = headers(owner, function(_, _, expanded) collapsed = collapsed or expanded == false end)
        if not ready and #actions == 0 and not reveal then return end
        if not surface.ownsList or inCombat() or busy() or not sameSource(surface, session) then return end
        session.checked, session.filtersChecked, session.reveal = ready, true, nil
        if reveal then
            for key in pairs(session.filters) do session.filters[key] = nil end
        end
        if #actions == 0 and not (collapsed and type(expand) == "function") then return end

        session.preparing = true
        local restore = callbacks.preserveSelection and callbacks.preserveSelection(owner, reveal)
        local changed = false
        local unpack = table.unpack or unpack
        for _, action in ipairs(actions) do
            if not surface.ownsList or inCombat() or busy() or not sameSource(surface, session) then
                session.checked, session.filtersChecked, session.reveal = nil, nil, reveal
                break
            end
            if action.key then session.attemptedFilters[action.key] = true end
            local ok, accepted = pcall(action[1], unpack(action, 2))
            if ok and accepted ~= false then
                if action.key then session.filters[action.key] = action end
                changed = true
            end
        end
        if type(expand) == "function" and surface.ownsList and sameSource(surface, session) then
            headers(owner, function(index, key, expanded)
                if expanded ~= false or not surface.ownsList or inCombat() or busy() or not sameSource(surface, session) then return end
                local ok, accepted = pcall(expand, index)
                if ok and accepted ~= false then
                    session.collapsed[key], changed = true, true
                    return true
                end
            end)
        end
        if not changed then session.preparing = nil; return end
        C_Timer.After(0, function()
            local current = surface.ownsList and sameSource(surface, session)
            if current and type(restore) == "function" and not inCombat() and not busy() then read(restore) end
            session.preparing = nil
            if current and callbacks.recipesChanged then callbacks.recipesChanged(owner) end
            if not current and surface.view == "recipes" and sameHost(surface, session) then Classic.Refresh() end
        end)
    end)
end

local function restoreHeaders(surface)
    local session = surface.session
    if not session or session.preparing or not next(session.collapsed) or inCombat() or busy()
        or not sameSource(surface, session) then return end
    local owner = session.owner
    local collapse = CollapseTradeSkillSubClass
    if owner == _G.CraftFrame then collapse = CollapseCraftSkillLine end
    if type(collapse) ~= "function" then return end
    local candidates = {}
    headers(owner, function(index, key, expanded)
        if not session.collapsed[key] then return end
        if expanded == false then session.collapsed[key] = nil
        elseif expanded then candidates[#candidates + 1] = {index, key} end
    end)
    session.preparing = true
    for index = #candidates, 1, -1 do
        if inCombat() or not sameSource(surface, session) then break end
        local candidate = candidates[index]
        local ok, accepted = pcall(collapse, candidate[1])
        if ok and accepted ~= false then session.collapsed[candidate[2]] = nil end
    end
    session.preparing = nil
end

local function restoreNativeList(surface)
    restoreHeaders(surface)
    local session = surface.session
    local function current()
        return not inCombat() and not busy() and sameSource(surface, session)
    end
    if not session or session.preparing or not next(session.filters) or not current() then return end
    session.preparing = true
    for key, action in pairs(session.filters) do
        if not current() then break end
        local default = action.isDefault()
        if not current() then break end
        if default == true then
            local ok, accepted = pcall(action.restore, current)
            if ok and accepted ~= false then session.filters[key] = nil end
        elseif default == false then
            session.filters[key] = nil
        end
    end
    session.preparing = nil
end

function Classic.RevealNativeList()
    local owner = Classic.GetActiveOwner()
    local surface = owner and surfaceByOwner[owner]
    local session = surface and surface.session
    if not session or not surface.ownsList or not sameSource(surface, session) then return false end
    session.reveal = true
    prepareSoon(surface)
    return true
end

function Classic.ResumeNativeList()
    local owner = Classic.GetActiveOwner()
    local surface = owner and surfaceByOwner[owner]
    if not surface then return end
    if surface.ownsList then prepareSoon(surface)
    elseif surface.view == "recipes" then restoreNativeList(surface) end
end

local function chatLink(link)
    if not (issecretvalue and issecretvalue(link)) and type(link) == "string"
        and link:find("|H", 1, true) and link:find("|h", 1, true) then return link end
end

local function chatLinkActions()
    local chat = ChatFrameUtil
    if chat and type(chat.InsertLink) == "function" then
        return chat.InsertLink, chat.ChooseBoxForSend, chat.ActivateChat
    end
    if type(ChatEdit_InsertLink) == "function" then
        return ChatEdit_InsertLink, ChatEdit_ChooseBoxForSend, ChatEdit_ActivateChat
    end
end

function Classic.GetBookLink(owner)
    local surface = owner and surfaceByOwner[owner]
    if not chatLinkActions() or owner ~= _G.TradeSkillFrame
        or not (surface and surface.view == "workbench" and surface.session
        and sameSource(surface, surface.session)) then return end
    local link = chatLink(read(GetTradeSkillListLink))
    if link and link:find("|Htrade:", 1, true) then return link end
end

function Classic.ChatLinkRequested()
    if IsModifiedClick then return IsModifiedClick("CHATLINK") end
    return IsShiftKeyDown and IsShiftKeyDown()
end

function Classic.InsertChatLink(link, openEditor)
    local insert, choose, activate = chatLinkActions()
    if not chatLink(link) or not insert then return false end
    if insert(link) then return true end
    if openEditor and type(choose) == "function" and type(activate) == "function" then
        local editor = choose()
        if editor then
            activate(editor)
            return not not insert(link)
        end
    end
    return false
end

function Classic.InsertRecipeLink(recipe)
    local owner = Classic.GetActiveOwner()
    if not recipe or not visible(owner) or foreign(owner) then return false end
    local catalog = FC.Catalog
    local index = catalog.ResolveLive and catalog.ResolveLive(recipe)
    if not index then return false end
    local getter
    if recipe.legacyCraft and owner == _G.CraftFrame then getter = GetCraftRecipeLink
    elseif recipe.legacy and not recipe.legacyCraft and owner == _G.TradeSkillFrame then getter = GetTradeSkillRecipeLink end
    local link = chatLink(read(getter, index)) or chatLink(recipe.outputLink)
    return Classic.InsertChatLink(link)
end

local function createRail(surface, owner)
    local rail = FC.ClassicProfessionTabs.Attach(owner, {anchor = surface.layout.stock, top = 60,
        notify = function(message) if callbacks.notify then callbacks.notify(message) end end,
        onActiveClick = function()
            if callbacks.showWorkbench then callbacks.showWorkbench()
            else Classic.SetView("workbench") end
        end, canSwitch = function()
            return canSwitch() and (owner ~= _G.TradeSkillFrame or not Classic.IsTradeSourceChanging())
        end,
        canPivot = function(profession)
            local pivot = surface.linkedPivot
            return pivot and linkedLine(owner) == pivot.name and not professionNameMatches(profession, pivot.name)
                and skillLine(profession) ~= pivot.skill
        end})
    rail.frame:SetFrameStrata("DIALOG")
    rail.frame:SetFrameLevel(owner:GetFrameLevel() + 80)
    surface.tabBar = rail

    if owner == _G.TradeSkillFrame and FC.ClassicRecipeView then
        local insight = FC.ClassicRecipeView.Attach(owner)
        insight:SetPoint("TOPLEFT", surface.layout.stock, "BOTTOMLEFT", 2, 72)
        insight:SetPoint("TOPRIGHT", surface.layout.stock, "BOTTOMRIGHT", -36, 72)
        surface.insight = insight
    end
end

local function refreshSelection(owner)
    if activeOwner ~= owner then return end
    local surface = surfaceByOwner[owner]
    if surface and surface.insight then surface.insight:Refresh() end
    if callbacks.selection then callbacks.selection(owner) end
end

local function observe(owner)
    if not owner or surfaceByOwner[owner] or not owner.HookScript then return end
    local surface = {}
    surfaceByOwner[owner] = surface
    owner:HookScript("OnShow", function()
        if owner == _G.CraftFrame and activeOwner == _G.TradeSkillFrame and visible(activeOwner)
            and not FC.Clients.CurrentProfessionID(nil, owner) then
            Classic.Refresh()
        else Classic.Refresh(owner) end
    end)
    owner:HookScript("OnHide", function()
        if owner == _G.CraftFrame then pendingCraftOpen, surface.craftCover = nil, nil end
        if owner == _G.TradeSkillFrame then tradeSourceChanging = nil end
        Classic.Refresh()
    end)
    owner:HookScript("OnSizeChanged", function()
        if visible(owner) and (not surface.layout or not surface.layout.changing) then Classic.Refresh() end
    end)
end

local function observeSelections()
    if type(hooksecurefunc) ~= "function" then return end
    if not Classic.tradeHook and type(_G.TradeSkillFrame_SetSelection) == "function" then
        hooksecurefunc("TradeSkillFrame_SetSelection", function()
            refreshSelection(_G.TradeSkillFrame)
        end)
        Classic.tradeHook = true
    end
    if not Classic.craftHook and type(_G.CraftFrame_SetSelection) == "function" then
        hooksecurefunc("CraftFrame_SetSelection", function()
            refreshSelection(_G.CraftFrame)
        end)
        Classic.craftHook = true
    end
end

local function restoreStock(surface)
    surface.layout:SetExtension(0, 0)
    surface.layout:SetPresentationHidden(false)
    surface.layout:SetInputSuppressed(false)
end

local function updateInactiveSurfaces(owner, combined)
    for native, surface in pairs(surfaceByOwner) do
        if native ~= owner then
            local replace = combined and visible(native) and (native == _G.TradeSkillFrame
                or native == _G.CraftFrame and FC.Clients.CurrentProfessionID(nil, native))
            if replace then
                if not surface.layout then surface.layout = FC.ClassicNativeLayout.Attach(native) end
                surface.layout:SetExtension(0, 0)
                surface.layout:SetInputSuppressed(true)
                surface.layout:SetPresentationHidden(true)
            elseif surface.layout then restoreStock(surface) end
        end
    end
end

function Classic.Refresh(preferred)
    if not callbacks then return end
    observe(_G.TradeSkillFrame)
    observe(_G.CraftFrame)
    observeSelections()

    if preferred == _G.TradeSkillFrame and visible(preferred) then pendingCraftOpen = nil end
    local owner = currentOwner(preferred)
    local old = surfaceByOwner[activeOwner]
    if owner ~= activeOwner and old and old.tabBar then
        old.craftCover = nil
        old.session = nil
        old.ownsList = nil
        old.linkedPivot = nil
        old.tabBar.frame:Hide()
        old.tabBar:RefreshActions()
        if old.insight then old.insight:SetHost(nil) end
        old.layout:SetExtension(0, 0)
    end
    activeOwner = owner
    if not owner then
        updateInactiveSurfaces(nil, false)
        callbacks.display(nil, "recipes")
        if not closePending then
            local function finishClose()
                closePending = nil
                if not currentOwner() then requestedView = nil end
            end
            closePending = true
            if C_Timer and C_Timer.After then C_Timer.After(0, finishClose) else finishClose() end
        end
        return
    end

    local surface = surfaceByOwner[owner]
    if not surface then return end
    local available = FC.ClassicNativeLayout and FC.ClassicProfessionTabs and FC.ClassicWorkbenchSkin
        and (not callbacks.available or callbacks.available())
    local foreignSource = available and foreign(owner)
    local known = available and FC.Clients.ListProfessions()
    local id = available and not foreignSource and FC.Clients.CurrentProfessionID(known, owner) or nil
    -- CraftFrame also serves non-profession actions such as Hunter pet training.
    local craft = owner == _G.CraftFrame
    local craftCover = craft and surface.craftCover
    local loadingCraft = craft and available and not id and canHoldCraftCover(craftCover)
    local unownedCraft = craft and not id and not loadingCraft
    if not available or unownedCraft then
        surface.craftCover = nil
        surface.ownsList, surface.view = nil, "recipes"
        surface.linkedPivot = nil
        restoreNativeList(surface)
        if unownedCraft then surface.session = nil end
        if surface.tabBar then
            surface.tabBar.frame:Hide()
            surface.tabBar:RefreshActions()
        end
        if surface.insight then surface.insight:SetHost(nil) end
        if surface.layout then restoreStock(surface) end
        updateInactiveSurfaces(owner, false)
        callbacks.display(owner, "recipes", nil, known)
        return
    end
    if not surface.layout then surface.layout = FC.ClassicNativeLayout.Attach(owner) end
    if not surface.tabBar then createRail(surface, owner) end

    local owned = id ~= nil and not foreignSource
    if not owned then surface.session = nil
    elseif not surface.session or surface.session.id ~= id then
        surface.session = ownedSession(surface, owner, id)
    end
    local view = not foreignSource and (requestedView or "workbench") or "recipes"
    if foreignSource then
        requestedView = nil
        if FC.ClassicLinkedRecipes then view = "linked" end
    end
    if not foreignSource and inCombat() and surface.view then view = surface.view end
    surface.view = view
    surface.linkedPivot = view == "linked" and linkedPivot(owner, known) or nil
    if view ~= "workbench" or not owned then surface.ownsList = nil end
    if view == "recipes" then
        if surface.session then
            surface.session.checked, surface.session.filtersChecked, surface.session.reveal = nil, nil, nil
            surface.session.attemptedFilters = {}
        end
        restoreNativeList(surface)
    end
    if surface.insight then
        surface.insight:SetHost(view == "recipes" and owned and owner or nil)
        surface.insight:Refresh()
    end
    local canvas = callbacks.display(owner, view, id, known, surface.layout)
    surface.ownsList = canvas ~= nil and view == "workbench" and owned
    if canvas then
        surface.layout:SetInputSuppressed(true)
        if surface.layout.SetPresentationHidden then surface.layout:SetPresentationHidden(true) end
        if surface.ownsList then prepareSoon(surface) end
    else restoreStock(surface) end
    local railID = id
    if craft then
        if not canvas then
            surface.craftCover = nil
        elseif id then
            local cover = surface.craftCover or {}
            cover.title = knownCraftTitle(nativeLine(owner)) or cover.title
            cover.id = id
            cover.loading = false
            surface.craftCover = cover
        elseif loadingCraft and surface.craftCover == craftCover then
            craftCover.loading = true
            -- Keep the current tab selected while recipe and crafting reads remain unavailable.
            railID = craftCover.id
        end
    end
    updateInactiveSurfaces(owner, canvas ~= nil)
    Classic.PositionTabs(owner, canvas)
    surface.tabBar:Refresh(railID, foreignSource, known)
end

function Classic.PositionTabs(owner, canvas)
    local surface = surfaceByOwner[owner]
    if not (surface and surface.tabBar) then return end
    local anchor = canvas or surface.layout.stock
    surface.tabBar:SetAnchor(anchor, canvas and canvas:GetScale() or 1)
end

function Classic.RefreshSelection()
    if activeOwner then refreshSelection(activeOwner) end
end

function Classic.Close(owner)
    if not owner or owner ~= currentOwner() or inCombat() then return false end
    local surface = surfaceByOwner[owner]
    if owner == _G.CraftFrame and not FC.Clients.CurrentProfessionID(nil, owner) then
        local cover = surface and surface.craftCover
        if not (cover and cover.loading and canHoldCraftCover(cover)) then return false end
    end
    local other = _G.TradeSkillFrame
    if owner == other then other = _G.CraftFrame end
    local function hide(frame)
        if not visible(frame) then return end
        if HideUIPanel then HideUIPanel(frame) else frame:Hide() end
    end
    -- Dismiss a second profession before the active one so it cannot reappear underneath.
    if other ~= _G.CraftFrame or (visible(other) and FC.Clients.CurrentProfessionID(nil, other)) then hide(other) end
    if surface then restoreNativeList(surface) end
    hide(owner)
    if not visible(owner) then return true end
    if surface and surface.session and surface.ownsList then
        surface.session.checked = nil
        prepareSoon(surface)
    end
    return false
end

function Classic.SetView(view)
    requestedView = view
    if not inCombat() then Classic.Refresh() end
end

local function refreshRailActions()
    local surface = surfaceByOwner[currentOwner()]
    local rail = surface and surface.tabBar
    if rail and visible(rail.frame) and not inCombat() then
        rail:RefreshActions()
        return true
    end
end

local function watchRailActions()
    FC:On("EXECUTION_CHANGED", refreshRailActions)
    local events, queued = CreateFrame("Frame"), nil
    for _, event in ipairs({"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_INTERRUPTED",
        "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
        "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP",
        "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED",
        "UPDATE_TRADESKILL_RECAST", "UPDATE_TRADESKILL_CAST_STOPPED"}) do
        local registered
        if events.RegisterUnitEvent and event:find("^UNIT_SPELLCAST_") then
            local ok, accepted = pcall(events.RegisterUnitEvent, events, event, "player")
            registered = ok and accepted == true
        end
        if not registered then pcall(events.RegisterEvent, events, event) end
    end
    events:SetScript("OnEvent", function(_, event, unit)
        if event:find("^UNIT_SPELLCAST_") and ((issecretvalue and issecretvalue(unit)) or unit ~= "player") then return end
        if event == "TRADE_SKILL_DATA_SOURCE_CHANGING" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
            tradeSourceChanging = event == "TRADE_SKILL_DATA_SOURCE_CHANGING" or nil
            Classic.Refresh()
            if not tradeSourceChanging and Classic.IsTradeSourceChanging() and C_Timer and C_Timer.After then
                C_Timer.After(0, Classic.Refresh)
            end
            return
        end
        if not refreshRailActions() or queued or not (C_Timer and C_Timer.After) then return end
        -- Native cast and recast state can change after the event handler returns.
        queued = true
        C_Timer.After(0, function()
            queued = nil
            refreshRailActions()
        end)
    end)
end

function Classic.Initialize(options)
    if not callbacks then watchRailActions() end
    callbacks = options
    Classic.Refresh()
end
