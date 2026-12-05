local _, FC = ...
if not CreateFrame or FC.disabled and not FC.enchantingTarget then return end

local View = {}
FC.NetworkCooldownView = View
local L = FC.L.network
local watchers = setmetatable({}, {__mode = "k"})
local boards = setmetatable({}, {__mode = "k"})
local ticker

local function now()
    return GetServerTime and GetServerTime() or time and time()
end

local function read(recipe, at)
    local catalog = FC.NetworkRecipes
    return catalog and catalog.GetCooldown and catalog.GetCooldown(recipe, at)
end

local function duration(seconds, compact)
    seconds = math.max(0, math.ceil(seconds))
    local days = math.floor(seconds / 86400)
    local hours = math.floor(seconds / 3600) % 24
    local minutes, remainder = math.floor(seconds / 60) % 60, seconds % 60
    if compact and days > 0 then return L.cooldownShortDays:format(days, hours) end
    if compact and hours > 0 then return L.cooldownShortHours:format(hours, minutes) end
    if days > 0 then return L.cooldownDaysClock:format(days, hours, minutes, remainder) end
    if hours > 0 then return ("%d:%02d:%02d"):format(hours, minutes, remainder) end
    return ("%d:%02d"):format(minutes, remainder)
end

function View.Entry(data, recipe, at)
    local actor = data.byCharacter[recipe.characterKey]
    if actor and not actor.hidden and read(recipe, at) then
        return {recipe = recipe, name = actor.name or recipe.characterKey}
    end
end

function View.TileState(candidates, recipe, at)
    if not recipe or not candidates then return end
    at = at or now()
    local matches = FC.NetworkRecipes and FC.NetworkRecipes.SameRecipe
    local seen, unscheduled, charges, maximum = {}, {}, 0, 0
    local known, unknown, oneUse, multipleUses, readyAt, observedAt, fullDuration
    for _, candidate in ipairs(candidates) do
        if matches and matches(recipe, candidate) or not matches and (candidate == recipe
            or recipe.recipeId ~= nil and candidate.recipeId == recipe.recipeId and candidate.professionId == recipe.professionId) then
            local key = candidate.characterKey or candidate
            local state = not seen[key] and read(candidate, at)
            if state then
                seen[key], unscheduled[key] = true, nil
                local capacity = state.maxCharges or 1
                maximum = maximum + capacity
                oneUse = oneUse or state.maxCharges == 1
                multipleUses = multipleUses or capacity > 1
                if state.known then
                    known = true
                    charges = charges + (state.charges or 0)
                else
                    unknown = true
                end
                local finish = state.readyAt or at and state.seconds and at + state.seconds
                if finish and at and finish > at and (not readyAt or finish < readyAt) then
                    readyAt = finish
                    local sample = state.observedAt
                    observedAt = sample and sample <= at and sample > 0 and sample or nil
                    fullDuration = state.duration
                end
            elseif not seen[key] then
                local sampled = candidate.cooldownSampled == true and not candidate.cooldownLimited and not candidate.stale
                unscheduled[key] = unscheduled[key] or sampled
            end
        end
    end
    if maximum == 0 then return end
    -- Legacy one-use recipes may have a successful sample with no timer
    -- while ready. Match that evidence to the same recipe on another alt.
    for _, sampled in pairs(unscheduled) do
        if sampled and oneUse and not multipleUses then
            charges, maximum, known = charges + 1, maximum + 1, true
        else
            unknown = true
        end
    end
    return {charges = charges, maxCharges = maximum, chargeMode = maximum > 1 or next(unscheduled) ~= nil, known = known,
        unknown = unknown, readyAt = readyAt, observedAt = observedAt, duration = fullDuration,
        seconds = readyAt and readyAt - at}
end

function View.Text(recipe, at, showFullDuration)
    local state = read(recipe, at)
    if not state then return "" end
    local text = state.known and L.cooldownReadyCharges:format(state.charges or 0) or L.cooldownRefresh
    if state.maxCharges and state.known then
        text = L.cooldownChargeCount:format(state.charges or 0, state.maxCharges)
    end
    if state.seconds and state.seconds > 0 then text = L.cooldownNext:format(text, duration(state.seconds)) end
    if showFullDuration and state.duration then text = L.cooldownFull:format(text, duration(state.duration, true)) end
    if state.estimated and state.known then text = L.cooldownRecorded:format(text) end
    return text
end

function View.AddTooltip(tooltip, rows)
    if not rows then return end
    local at = now()
    for _, row in ipairs(rows) do
        tooltip:AddLine(L.cooldownCharacterLine:format(row.name, View.Text(row.recipe, at, true)), 1, 0.82, 0.35, true)
    end
end

local function stopIfIdle()
    if ticker and not next(watchers) then ticker:Cancel(); ticker = nil end
end

function View.Unwatch(owner)
    watchers[owner] = nil
    stopIfIdle()
end

function View.Watch(owner, paint)
    if not (C_Timer and C_Timer.NewTicker) then return end
    watchers[owner] = paint
    if ticker then return end
    ticker = C_Timer.NewTicker(1, function()
        local at = now()
        for frame, update in pairs(watchers) do
            if frame:IsVisible() then update(frame, at) else watchers[frame] = nil end
        end
        stopIfIdle()
    end)
end

local function clearSwipe(tile)
    if tile.cooldownEnd then
        local swipe = tile.cooldownSwipe
        if swipe.Clear then swipe:Clear() end
        swipe:Hide()
    end
    tile.cooldownEnd, tile.cooldownStart, tile.cooldownRecharge = nil, nil, nil
end

local function stopTile(tile)
    if tile.cooldownText then
        clearSwipe(tile)
        tile.cooldownText:Hide()
        tile.cooldownCharges:Hide()
        View.Unwatch(tile)
    end
end

local function createTileCooldown(tile)
    local level = tile:GetFrameLevel()
    local swipe = CreateFrame("Cooldown", nil, tile, "CooldownFrameTemplate")
    swipe:SetAllPoints(tile.icon)
    swipe:SetFrameLevel(level + 1)
    swipe:EnableMouse(false)
    if swipe.SetReverse then swipe:SetReverse(false) end
    if swipe.SetDrawBling then swipe:SetDrawBling(false) end
    if swipe.SetHideCountdownNumbers then swipe:SetHideCountdownNumbers(true) end
    swipe:Hide()
    tile.cooldownSwipe = swipe

    local overlay = CreateFrame("Frame", nil, tile)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(level + 2)
    overlay:EnableMouse(false)
    -- Keep the Craft badge legible over the dark swipe.
    for _, region in ipairs({tile.craftLabel, tile.craftBackground}) do
        if region.SetParent then region:SetParent(overlay) end
    end
    local clock = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    clock:SetPoint("CENTER", 0, -3)
    clock:SetTextColor(1, 0.84, 0.42)
    tile.cooldownText = clock
    local charges = overlay:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    charges:SetPoint("BOTTOMRIGHT", -3, 3)
    charges:SetTextColor(1, 1, 1)
    tile.cooldownCharges = charges
    tile:HookScript("OnHide", stopTile)
end

local function labelText(label, text)
    if text and label:GetText() ~= text then label:SetText(text) end
    label:SetShown(text ~= nil)
end

local function paintSwipe(tile, state, at)
    local ending = state.readyAt
    if not ending or ending <= at then clearSwipe(tile); return end
    local recharge = state.charges > 0
    local begin = state.duration and ending - state.duration or state.observedAt
    if tile.cooldownEnd == ending and tile.cooldownStart == begin and tile.cooldownRecharge == recharge then return end
    local swipe = tile.cooldownSwipe
    local uptime = GetTime and GetTime()
    local serverStart = math.min(begin or at, at)
    local elapsed = at - serverStart
    local unix = swipe.SetCooldownUNIX and (not uptime or uptime <= elapsed)
    if not (unix or uptime and swipe.SetCooldown) then return end
    if swipe.SetDrawSwipe then swipe:SetDrawSwipe(not recharge) end
    if swipe.SetDrawEdge then swipe:SetDrawEdge(recharge) end
    if unix then
        -- A recorded recharge can predate this client session.
        swipe:SetCooldownUNIX(serverStart, ending - serverStart)
    else
        local start = math.max(0, uptime - elapsed)
        swipe:SetCooldown(start, ending - at + uptime - start)
    end
    swipe:Show()
    tile.cooldownEnd, tile.cooldownStart, tile.cooldownRecharge = ending, begin, recharge
end

local function updateTile(tile, at)
    local record = tile.record
    local state = record and View.TileState(record.cooldownCandidates, record.cooldownRecipe, at)
    if not state or not at then stopTile(tile); return end
    local charges = state.chargeMode and state.known and tostring(state.charges) or nil
    local text = state.seconds and duration(state.seconds, true)
        or state.charges == 0 and (state.unknown and "?" or L.cooldownBlockedShort) or nil
    if not (charges or text or state.readyAt) then stopTile(tile); return end
    if not tile.cooldownText then createTileCooldown(tile) end
    labelText(tile.cooldownText, text)
    labelText(tile.cooldownCharges, charges)
    paintSwipe(tile, state, at)
    if state.readyAt then View.Watch(tile, updateTile) else View.Unwatch(tile) end
end

function View.PaintTile(tile)
    if tile.record and tile.record.cooldownCandidates then
        updateTile(tile, now())
    else
        stopTile(tile)
    end
end

local function boardRows(stockScope)
    local data = FC.Network.Snapshot()
    local rows, at = {}, now()
    local actorKey = stockScope and stockScope()
    for _, item in ipairs(data.items) do
        local candidates = item.recipes
        if stockScope and #candidates > 0 then
            candidates = FC.NetworkCrafting.Candidates(data, item, actorKey)
        end
        for _, recipe in ipairs(candidates) do
            local entry = View.Entry(data, recipe, at)
            if entry then rows[#rows + 1] = entry end
        end
    end
    table.sort(rows, function(a, b)
        if a.recipe.name ~= b.recipe.name then return a.recipe.name < b.recipe.name end
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.recipe.recipeId) < tostring(b.recipe.recipeId)
    end)
    return rows
end

local function tickBoard(board, at)
    for index, line in ipairs(board.lines) do
        local row = board.rows[board.offset + index]
        local text = row and View.Text(row.recipe, at) or ""
        if line.status:GetText() ~= text then line.status:SetText(text) end
    end
end

local function paintBoard(board)
    board.offset = math.max(0, math.min(board.offset, #board.rows - #board.lines))
    for index, line in ipairs(board.lines) do
        local row = board.rows[board.offset + index]
        line.name:SetText(row and L.cooldownRecipeLine:format(row.recipe.name, row.name) or "")
    end
    tickBoard(board, now())
    board.empty:SetShown(#board.rows == 0)
    board.previous:SetEnabled(board.offset > 0)
    board.next:SetEnabled(board.offset + #board.lines < #board.rows)
end

local function makeBoard(parent)
    local board = CreateFrame("Frame", nil, parent)
    board:SetPoint("TOPLEFT", 12, -33)
    board:SetPoint("BOTTOMRIGHT", -12, 12)
    board:SetFrameLevel(parent:GetFrameLevel() + 12)
    board:EnableMouse(true)
    local fill = board:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    fill:SetColorTexture(0.09, 0.07, 0.05, 1)
    board.rows, board.lines, board.offset = {}, {}, 0
    local function label(host, text, point, x, y, font)
        local line = host:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
        line:SetPoint(point, x, y)
        line:SetText(text)
        return line
    end
    label(board, L.cooldownOverview, "TOPLEFT", 12, -11, "GameFontNormal")
    board.empty = label(board, L.cooldownNoRecipes, "TOPLEFT", 12, -44)
    for index = 1, 9 do
        local y = -17 - index * 24
        local name = label(board, "", "TOPLEFT", 12, y, "GameFontNormalSmall")
        name:SetPoint("TOPRIGHT", -12, y)
        name:SetJustifyH("LEFT")
        name:SetWordWrap(false)
        local status = label(board, "", "TOPLEFT", 12, y - 11)
        status:SetPoint("TOPRIGHT", -12, y - 11)
        status:SetJustifyH("LEFT")
        status:SetWordWrap(false)
        board.lines[index] = {name = name, status = status}
    end
    local function shift(step)
        board.offset = board.offset + step
        paintBoard(board)
    end
    for index, entry in ipairs({{"<", -1}, {">", 1}}) do
        local button = CreateFrame("Button", nil, board, "UIPanelButtonTemplate")
        button:SetSize(27, 20)
        button:SetPoint("TOPRIGHT", -12 - (2 - index) * 31, -264)
        button:SetText(entry[1])
        local step = entry[2]
        button:SetScript("OnClick", function() shift(step * #board.lines) end)
        if index == 1 then board.previous = button else board.next = button end
    end
    board:EnableMouseWheel(true)
    board:SetScript("OnMouseWheel", function(_, delta) shift(delta > 0 and -1 or 1) end)
    board:HookScript("OnHide", View.Unwatch)
    board:Hide()
    return board
end

function View.AttachOverview(parent, native, stockScope)
    if not parent or boards[parent] or not parent.HookScript or parent.IsForbidden and parent:IsForbidden()
        or InCombatLockdown and InCombatLockdown() then return end
    local toggle = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    toggle:SetFrameLevel(parent:GetFrameLevel() + 13)
    toggle:SetSize(112, 20)
    toggle:SetPoint("TOPRIGHT", native and -34 or -11, native and -5 or -7)
    toggle:SetText(L.cooldownOverview)
    local host = {button = toggle, stockScope = stockScope}
    boards[parent] = host
    local function close()
        if host.board then host.board:Hide() end
        toggle:SetText(L.cooldownOverview)
    end
    host.close = close
    toggle:SetScript("OnClick", function()
        if InCombatLockdown and InCombatLockdown() then return end
        if host.board and host.board:IsShown() then close(); return end
        local board = host.board or makeBoard(parent)
        host.board = board
        board.rows, board.offset = boardRows(stockScope), 0
        paintBoard(board)
        board:Show()
        toggle:SetText(stockScope and L.cooldownBackStock or L.cooldownBack)
        View.Watch(board, tickBoard)
    end)
    parent:HookScript("OnHide", close)
end

function View.RefreshStock(parent, enabled, scope)
    if enabled and not boards[parent] then View.AttachOverview(parent, true, scope) end
    local host = boards[parent]
    if not host then return end
    host.button:SetShown(enabled)
    if not enabled then host.close(); return end
    local key = scope()
    if host.actorKey ~= key then
        host.actorKey = key
        if host.board and host.board:IsVisible() then
            host.board.rows, host.board.offset = boardRows(scope), 0
            paintBoard(host.board)
        end
    end
end

local function refreshBoards()
    for _, host in pairs(boards) do
        local board = host.board
        if board and board:IsVisible() then board.rows = boardRows(host.stockScope); paintBoard(board) end
    end
end

if FC.On then
    FC:On("CATALOG_CHANGED", refreshBoards)
    FC:On("CRAFTING_PREFERENCES_CHANGED", refreshBoards)
end

local function attachNative()
    local book = _G.ProfessionsFrame and _G.ProfessionsFrame.BookPage or _G.ProfessionsBookFrame
    View.AttachOverview(book, true)
end

if FC.enchantingTarget == "retail" or FC.target == "forever" then
    local events = CreateFrame("Frame")
    events:RegisterEvent("ADDON_LOADED")
    events:RegisterEvent("PLAYER_LOGIN")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:SetScript("OnEvent", function(_, event, name)
        if event ~= "ADDON_LOADED" or name == "Blizzard_Professions" or name == "Blizzard_ProfessionsBook" then attachNative() end
    end)
    attachNative()
end
