local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local L = FC.L
local Browser = {}
FC.ClassicLinkedRecipes = Browser
local unpack = table.unpack or unpack

local ROW_HEIGHT = 23
local BORDER = {0.37, 0.30, 0.21, 0.9}
local PANEL = {0.09, 0.075, 0.057, 1}
local ACTIVE = {0.16, 0.29, 0.27, 1}
local EMPTY = {0, 0, 0, 0}
local FOREIGN_MODES = {
    {"IsTradeSkillLinked", "linked"},
    {"IsTradeSkillGuildMember", "guild-member"},
    {"IsTradeSkillGuild", "guild"},
}

local function read(method, ...)
    if type(method) ~= "function" then return end
    local ok, a, b, c, d = pcall(method, ...)
    if ok then return a, b, c, d end
end

local function public(value)
    return not (issecretvalue and issecretvalue(value))
end

local function text(value)
    if public(value) and type(value) == "string" and value ~= "" then return value end
end

local function whole(value)
    if public(value) and type(value) == "number" and value >= 0 and value < math.huge
        and value % 1 == 0 then return value end
end

local function enabled(value)
    return public(value) and (value == true or value == 1)
end

local function session(owner)
    if not owner or owner ~= _G.TradeSkillFrame or owner.IsVisible and not owner:IsVisible() then return end
    local classic = FC.ClassicProfessions
    if classic and classic.IsTradeSourceChanging and classic.IsTradeSourceChanging() then return nil, true end
    local api = C_TradeSkillUI
    for _, mode in ipairs(FOREIGN_MODES) do
        local method, kind = mode[1], mode[2]
        local active, sourceName = read(_G[method])
        if not enabled(active) then active, sourceName = read(api and api[method]) end
        if enabled(active) then
            local skill = text(read(GetTradeSkillLine)) or ""
            local surfaces = classic and classic.surfaces
            local surface = surfaces and surfaces[owner]
            local opening = surface and surface.linkedOpening or 0
            return kind .. "\031" .. skill .. "\031" .. (text(sourceName) or "") .. "\031" .. opening
        end
    end
end

local function texture(frame, layer, rgba)
    local region = frame:CreateTexture(nil, layer)
    region:SetColorTexture(unpack(rgba))
    return region
end

local function label(frame, font)
    local line = frame:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    line:SetJustifyH("LEFT")
    return line
end

local function makePane(parent)
    local pane = CreateFrame("Frame", nil, parent)
    local back = texture(pane, "BACKGROUND", PANEL)
    back:SetAllPoints()
    local border = texture(pane, "BORDER", BORDER)
    border:SetPoint("TOPLEFT")
    border:SetPoint("TOPRIGHT")
    border:SetHeight(1)
    return pane
end

local function hideTooltip(button)
    if GameTooltip and GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function setTooltipContent(button, link, caption)
    if button.itemLink ~= link or button.caption ~= caption then hideTooltip(button) end
    button.itemLink, button.caption = link, caption
end

local function addTooltip(button, validate)
    button:SetScript("OnEnter", function(self)
        if not (GameTooltip and (self.itemLink or self.caption)) then return end
        if validate and not validate(self) then hideTooltip(self); return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.itemLink and GameTooltip.SetHyperlink then GameTooltip:SetHyperlink(self.itemLink)
        else GameTooltip:SetText(self.caption) end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", hideTooltip)
    button:SetScript("OnHide", hideTooltip)
end

local function setBodyOffset(detail, offset)
    local maximum = detail.bodyMaximum or 0
    offset = math.max(0, math.min(offset, maximum))
    detail.bodyOffset = offset
    detail.bodyScroll:SetVerticalScroll(offset)
    detail.settingBodyScroll = true
    detail.bodySlider:SetValue(maximum - offset)
    detail.settingBodyScroll = nil
end

local function scrollBody(detail, delta)
    setBodyOffset(detail, (detail.bodyOffset or 0) - delta * ROW_HEIGHT * 2)
end

local function layoutBody(detail)
    local width, height = detail.bodyScroll:GetSize()
    if not width or width <= 0 or not height or height <= 0 then return end
    local body, measure = detail.body, detail.measure
    body:SetWidth(width)
    local top = 0
    for _, field in ipairs({detail.description, detail.tools}) do
        local caption = field:GetText() or ""
        local measured = 0
        if caption ~= "" then
            measure:SetText(caption)
            local textHeight = measure.GetStringHeight and measure:GetStringHeight()
            measured = type(textHeight) == "number" and textHeight > 0 and textHeight < math.huge
                and math.max(14, math.ceil(textHeight)) or 14
        end
        field:SetPoint("TOPLEFT", 0, -top)
        field:SetPoint("TOPRIGHT", 0, -top)
        field:SetHeight(math.max(1, measured))
        field:SetShown(measured > 0)
        if measured > 0 then top = top + measured + 8 end
    end
    local count = detail.materialCount or 0
    detail.reagents:SetPoint("TOPLEFT", 0, -top)
    detail.reagents:SetShown(count > 0)
    if count > 0 then top = top + detail.reagents:GetHeight() + 4 + count * ROW_HEIGHT end
    local extent = math.max(1, top + 4)
    body:SetHeight(extent)
    if detail.bodyScroll.UpdateScrollChildRect then detail.bodyScroll:UpdateScrollChildRect() end
    local maximum = math.max(0, extent - height)
    detail.bodyMaximum = maximum
    detail.settingBodyScroll = true
    detail.bodySlider:SetMinMaxValues(0, math.max(1, maximum))
    detail.bodySlider:SetShown(maximum > 0)
    setBodyOffset(detail, detail.bodyOffset or 0)
end

local attachItemAction
local function itemRows(view, count)
    local detail = view.detail
    for index = #detail.materials + 1, count do
        local line = CreateFrame("Button", nil, detail.body)
        line:SetPoint("TOPLEFT", detail.reagents, "BOTTOMLEFT", 0, -(index - 1) * ROW_HEIGHT - 4)
        line:SetPoint("RIGHT", detail.body, "RIGHT", 0, 0)
        line:SetHeight(ROW_HEIGHT)
        line:EnableMouseWheel(true)
        line:SetScript("OnMouseWheel", function(_, delta) scrollBody(detail, delta) end)
        line.icon = line:CreateTexture(nil, "ARTWORK")
        line.icon:SetSize(18, 18)
        line.icon:SetPoint("LEFT")
        line.name = label(line)
        line.name:SetPoint("LEFT", line.icon, "RIGHT", 6, 0)
        line.name:SetPoint("RIGHT", -45, 0)
        line.name:SetWordWrap(false)
        line.quantity = label(line)
        line.quantity:SetPoint("RIGHT")
        attachItemAction(line, view, "GetTradeSkillReagentItemLink", index)
        detail.materials[index] = line
    end
end

local function itemReference(index)
    local link = text(read(GetTradeSkillItemLink, index))
    return link and (link:match("|H(item:%d+[%d:%-]*)|h") or link:match("^(item:%d+[%d:%-]*)$"))
end

local function recipeIdentity(index, item)
    local recipeLink = text(read(GetTradeSkillRecipeLink, index))
    local spell = recipeLink and (recipeLink:match("|Henchant:(%d+)[:|]") or recipeLink:match("|Hspell:(%d+)[:|]"))
    local spellID = spell and whole(tonumber(spell))
    if spellID and spellID > 0 then return "spell:" .. spellID, recipeLink end
    if item == nil then item = itemReference(index) end
    local itemID = item and whole(tonumber(item:match("^item:(%d+)")))
    if itemID and itemID > 0 then return item, recipeLink end
end

local function rowIndex(view, row)
    local owner, source = view.owner, view.source
    if not (row and row.index and source and source == session(owner)) then return end
    local name, kind = read(GetTradeSkillInfo, row.index)
    if text(name) == row.name and text(kind) == row.kind and recipeIdentity(row.index) == row.identity
        and view.owner == owner and view.source == source and source == session(owner) then
        return row.index
    end
end

local function selectedIndex(view)
    return rowIndex(view, view.selected)
end

local function modifiedClick()
    return FC.ClassicProfessions.ChatLinkRequested() or read(IsModifiedClick, "DRESSUP") or read(IsModifiedClick)
end

local function useModifiedLink(link)
    if not link or not link:find("|H", 1, true) or not link:find("|h", 1, true) then return end
    if type(HandleModifiedItemClick) == "function" then HandleModifiedItemClick(link)
    elseif FC.ClassicProfessions.ChatLinkRequested() then FC.ClassicProfessions.InsertChatLink(link)
    elseif read(IsModifiedClick, "DRESSUP") and type(DressUpItemLink) == "function" and link:find("|Hitem:", 1, true) then
        DressUpItemLink(link)
    end
end

attachItemAction = function(button, view, getter, slot)
    local function validate(self)
        local row = view.selected
        local index = rowIndex(view, row)
        if not index then return end
        local link
        if slot then link = text(read(_G[getter], index, slot))
        else link = text(read(_G[getter], index)) end
        if link == self.itemLink and view.selected == row and rowIndex(view, row) == index then
            return true, link, row.identity
        end
    end
    addTooltip(button, validate)
    button:RegisterForClicks("LeftButtonUp")
    button:SetScript("OnClick", function(self, mouseButton)
        if mouseButton ~= "LeftButton" or not self:IsVisible() or not modifiedClick() then return end
        local exact, link, identity = validate(self)
        if exact and link and identity then useModifiedLink(link) end
    end)
end

local function stopRequirementTicker(view)
    local ticker = view.requirementTicker
    if ticker then
        view.requirementTicker = nil
        ticker:Cancel()
    end
end

local function paintRequirements(view, index)
    local catalog = FC.Catalog
    local owner, source, row = view.owner, view.source, view.selected
    local entries = index and read(catalog and catalog.ReadLinkedRequirements, index)
    local exact = index and index == rowIndex(view, row)
    if view.owner ~= owner or view.source ~= source or view.selected ~= row then return false end

    local previous = view.requirementSample
    if exact then
        -- Keep the names from partial samples without carrying forward their availability.
        if previous and previous.owner == owner and previous.source == source and previous.key == row.key then
            entries = catalog.ReconcileRequirements(entries, previous.entries)
        end
    else
        entries = nil
    end
    view.requirementSample = entries and #entries > 0
        and {owner = owner, source = source, key = row.key, entries = entries} or nil

    local requirement = FC.CraftRequirementText and text(FC.CraftRequirementText(entries))
    local details = view.detail
    local changed = details.tools:GetText() ~= (requirement or "")
    if changed then details.tools:SetText(requirement or "") end
    local canWatch = exact and catalog and type(catalog.ReadLinkedRequirements) == "function"
        and type(GetTradeSkillTools) == "function"

    if not (canWatch and view:IsVisible() and C_Timer and C_Timer.NewTicker) then
        stopRequirementTicker(view)
    elseif not view.requirementTicker then
        local ticker
        ticker = C_Timer.NewTicker(0.75, function()
            if view.requirementTicker ~= ticker then return end
            if view:IsVisible() then
                if paintRequirements(view, selectedIndex(view)) then layoutBody(details) end
            else stopRequirementTicker(view) end
        end)
        view.requirementTicker = ticker
    end
    return changed
end

local function paintDetails(view)
    local details = view.detail
    local index = selectedIndex(view)
    local name = index and view.selected.name
    local count = index and whole(read(GetTradeSkillNumReagents, index)) or 0
    local key = index and view.selected.key
    if details.bodyKey ~= key or details.bodySource ~= view.source then
        details.bodyKey, details.bodySource, details.bodyOffset = key, view.source, 0
    end
    details.materialCount = count
    itemRows(view, count)

    setTooltipContent(details.output, index and text(read(GetTradeSkillItemLink, index)), name)
    details.output.title:SetText(index and name or L.pickRecipe)
    local icon = index and read(GetTradeSkillIcon, index)
    local validIcon = public(icon) and (type(icon) == "number" or type(icon) == "string")
    details.output.icon:SetTexture(validIcon and icon or nil)
    local min, max
    if index then min, max = read(GetTradeSkillNumMade, index) end
    min, max = whole(min), whole(max)
    local yield = min and min > 0 and (max and max > min and L.recipeYieldRange:format(min, max) or tostring(min))
    details.output.amount:SetText(yield and ((L.classicOutputPerCraft or L.itemCount) .. "  " .. yield) or "")
    details.description:SetText(index and text(read(GetTradeSkillDescription, index)) or "")
    paintRequirements(view, index)

    for reagent, row in ipairs(details.materials) do
        if reagent <= count then
            local ingredient, image, amount = read(GetTradeSkillReagentInfo, index, reagent)
            local link = text(read(GetTradeSkillReagentItemLink, index, reagent))
            local caption = text(ingredient) or (link and link:match("%[([^%]]+)%]")) or L.unknown
            setTooltipContent(row, link, caption)
            row.name:SetText(row.caption)
            row.amount = whole(amount)
            row.quantity:SetText(row.amount and ("×" .. row.amount) or "")
            local validImage = public(image) and (type(image) == "number" or type(image) == "string")
            row.icon:SetTexture(validImage and image or nil)
            row:Show()
        else
            setTooltipContent(row)
            row:Hide()
        end
    end
    layoutBody(details)
end

local function nativeCollapsed(kind, expanded)
    local supported = kind == "header" or kind == "subheader" and FC.target == "classic"
    return supported and public(expanded) and (expanded == false or expanded == nil or expanded == 0)
end

local function readRows()
    local rows, group, subgroup, occurrences = {}, nil, nil, {}
    local function key(parent, kind, name)
        local identity = (parent and parent.key or "") .. "\031" .. kind .. "\031" .. name
        local occurrence = (occurrences[identity] or 0) + 1
        occurrences[identity] = occurrence
        return identity .. "\031" .. occurrence
    end
    for index = 1, whole(read(GetNumTradeSkills)) or 0 do
        local name, kind, _, expanded = read(GetTradeSkillInfo, index)
        name, kind = text(name), text(kind)
        if name and kind then
            if kind == "header" or kind == "subheader" then
                local parent = kind == "subheader" and group or nil
                local section = {name = name, kind = kind, key = key(parent, kind, name), group = parent,
                    nativeIndex = index, nativeCollapsed = nativeCollapsed(kind, expanded), subsection = kind == "subheader"}
                if parent then parent.nativeCollapsed = false end
                if section.subsection then subgroup = section
                else group, subgroup = section, nil end
                rows[#rows + 1] = section
            else
                if group then group.nativeCollapsed = false end
                if subgroup then subgroup.nativeCollapsed = false end
                local item = itemReference(index)
                local identity, recipeLink = recipeIdentity(index, item or false)
                local parent = not identity and (subgroup or group) or nil
                rows[#rows + 1] = {index = index, name = name, kind = kind, group = group, subgroup = subgroup,
                    itemID = item and tonumber(item:match("^item:(%d+)")), itemReference = item,
                    identity = identity, recipeLink = recipeLink, key = key(parent, "recipe", identity or name)}
            end
        end
    end
    return rows
end

local function sectionKey(row)
    local section = row.subgroup or row.group
    return section and section.key
end

local function hydratedSelection(previous, oldRows, rows)
    if not previous or (previous.identity and previous.identity ~= previous.itemReference) then return end
    local category = sectionKey(previous)
    local function matchingName(row)
        return row.index and row.name == previous.name and sectionKey(row) == category
    end
    local candidate, matchingKey, matches = nil, false, 0
    for _, row in ipairs(rows) do
        if row.key == previous.key then matchingKey = true end
        if matchingName(row) then
            matches = matches + 1
            if row.index == previous.index and row.kind == previous.kind then candidate = row end
        end
    end
    local identity = candidate and candidate.identity
    if not identity or identity == previous.identity then return end
    if previous.identity and identity:sub(1, 6) ~= "spell:" then return end
    if matches ~= 1 or matchingKey or (previous.itemReference and candidate.itemReference ~= previous.itemReference) then
        return false
    end
    for _, row in ipairs(oldRows) do
        if row ~= previous and matchingName(row) then return false end
    end
    return candidate
end

local function expandNativeSection(view, section)
    local owner, source = view.owner, view.source
    if not (owner and source and type(ExpandTradeSkillSubClass) == "function")
        or (InCombatLockdown and InCombatLockdown()) then return end
    local name, kind, _, expanded = read(GetTradeSkillInfo, section.nativeIndex)
    kind = text(kind)
    if text(name) ~= section.name or kind ~= section.kind or not nativeCollapsed(kind, expanded) then return end
    local childName, childKind = read(GetTradeSkillInfo, section.nativeIndex + 1)
    childKind = text(childKind)
    if text(childName) and childKind and childKind ~= "header"
        and (kind == "header" or childKind ~= "subheader") then return end
    if view.owner ~= owner or view.source ~= source or session(owner) ~= source then return end
    local ok, accepted = pcall(ExpandTradeSkillSubClass, section.nativeIndex)
    if ok and accepted ~= false and view.owner == owner and view.source == source and session(owner) == source then
        view:Refresh(owner)
    end
end

local applySearch

local function listCapacity(view)
    local height = view.viewport:GetHeight() or 0
    return math.max(1, math.floor(height / ROW_HEIGHT))
end

local function paintList(view, visible)
    visible = visible or listCapacity(view)
    view.visibleRows = visible
    local maximum = math.max(0, #view.filtered - visible)
    view.offset = math.floor(math.max(0, math.min(view.offset, maximum)) + 0.5)
    local scroll = view.scroll
    view.settingScroll = true
    view.maxOffset = maximum
    scroll:SetMinMaxValues(0, math.max(1, maximum))
    scroll:SetValue(maximum - view.offset)
    scroll:SetShown(maximum > 0)
    view.settingScroll = nil

    for index = #view.buttons + 1, math.min(visible, #view.filtered) do
        local button = CreateFrame("Button", nil, view.viewport)
        button:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
        button:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
        button:SetHeight(ROW_HEIGHT)
        button:RegisterForClicks("LeftButtonUp")
        button:EnableMouseWheel(true)
        button:SetScript("OnMouseWheel", function(_, delta)
            view.offset = view.offset - delta * 3
            paintList(view)
        end)
        button.back = texture(button, "BACKGROUND", EMPTY)
        button.back:SetAllPoints()
        button.title = label(button)
        button.title:SetPoint("LEFT", 7, 0)
        button.title:SetPoint("RIGHT", -6, 0)
        button.title:SetWordWrap(false)
        button.disclosure = label(button, "GameFontNormalSmall")
        button.disclosure:SetPoint("RIGHT", -6, 0)
        addTooltip(button)
        button:SetScript("OnClick", function(self, mouseButton)
            local chosen = self.row
            if mouseButton ~= "LeftButton" or not self:IsVisible() or not chosen or not view.source
                or session(view.owner) ~= view.source then return end
            if chosen.index then
                if modifiedClick() then
                    local index = chosen.identity and rowIndex(view, chosen)
                    local link = index and text(read(GetTradeSkillRecipeLink, index))
                    if link and self.row == chosen and link == chosen.recipeLink and rowIndex(view, chosen) == index then
                        useModifiedLink(link)
                    end
                    return
                end
                if not rowIndex(view, chosen) then return end
                view.selected, view.selectedKey = chosen, chosen.key
                paintList(view)
                paintDetails(view)
            elseif chosen.nativeCollapsed then
                expandNativeSection(view, chosen)
            elseif not view.searching then
                view.collapsed[chosen.key] = not view.collapsed[chosen.key] or nil
                applySearch(view)
            end
        end)
        view.buttons[index] = button
    end

    for index, button in ipairs(view.buttons) do
        local row = index <= visible and view.filtered[index + view.offset]
        if button.row ~= row then hideTooltip(button) end
        button.row = row
        button.caption = row and row.index and row.name or nil
        if row then
            local canToggle = not row.index and (row.nativeCollapsed and type(ExpandTradeSkillSubClass) == "function"
                or not row.nativeCollapsed and not view.searching)
            button.back:SetColorTexture(unpack(row == view.selected and ACTIVE or EMPTY))
            button.title:SetText((row.subsection and "  " or "") .. row.name)
            button.title:SetPoint("RIGHT", canToggle and -24 or -6, 0)
            if canToggle then button.disclosure:SetText((row.nativeCollapsed or view.collapsed[row.key]) and "+" or "−") end
            button.disclosure:SetShown(canToggle)
            if row.index then
                local colors = TradeSkillTypeColor and TradeSkillTypeColor[row.kind]
                if colors then button.title:SetTextColor(colors.r, colors.g, colors.b)
                else button.title:SetTextColor(0.94, 0.91, 0.84) end
            elseif view.unsearchedSections and view.unsearchedSections[row] then
                button.title:SetTextColor(0.70, 0.64, 0.55)
            else
                button.title:SetTextColor(0.90, 0.69, 0.33)
            end
            button:Show()
        else button:Hide() end
    end
    view.empty:SetShown(#view.filtered == 0)
end

local function resizeList(view)
    if not view.scroll then return end
    local visible = listCapacity(view)
    if visible ~= view.visibleRows then paintList(view, visible) end
end

local function moveSelection(view, key)
    if key ~= "UP" and key ~= "DOWN" then return end
    local step = key == "DOWN" and 1 or -1
    local start = step == 1 and 1 or #view.filtered
    for position, row in ipairs(view.filtered) do
        if row == view.selected then start = position + step; break end
    end
    for position = start, step == 1 and #view.filtered or 1, step do
        local row = view.filtered[position]
        if rowIndex(view, row) then
            view.selected, view.selectedKey = row, row.key
            if position <= view.offset then view.offset = position - 1
            elseif position > view.offset + view.visibleRows then view.offset = position - view.visibleRows end
            paintList(view)
            paintDetails(view)
            return
        end
    end
end

applySearch = function(view, retainMissing)
    local query = (view.search:GetText() or ""):lower()
    local minimumLevel, maximumLevel = FC.RecipeList.ItemLevelBounds(query)
    local pending = minimumLevel and {} or nil
    local chosenKey = view.selectedKey
    local filtered, addedSections, chosen, first = {}, {}, nil, nil
    local unsearchedSections = {}
    local canExpandNative = type(ExpandTradeSkillSubClass) == "function"
    view.searching = query ~= ""
    local function matches(value)
        return value and value:lower():find(query, 1, true)
    end
    local group, subgroup, groupMatches, subgroupMatches
    local function expanded(section)
        return view.searching or not section or not view.collapsed[section.key]
    end
    local function addSection(section)
        if not section or addedSections[section] then return end
        addSection(section.group)
        addedSections[section] = true
        filtered[#filtered + 1] = section
    end
    for _, row in ipairs(view.rows) do
        if not row.index then
            local show = not view.searching
            if view.searching and row.nativeCollapsed then
                local headingMatches = not minimumLevel and (matches(row.name) or matches(row.group and row.group.name))
                -- A collapsed native section's recipes cannot be inspected until the player expands it.
                show = headingMatches or minimumLevel or canExpandNative
                if show and not headingMatches then unsearchedSections[row] = true end
            end
            if show and expanded(row.group) then addSection(row) end
        else
            local matched = true
            if view.searching then
                if minimumLevel then
                    matched = FC.RecipeList.MatchesItemLevel(row.itemID, minimumLevel, maximumLevel, pending)
                else
                    matched = matches(row.name)
                    -- Linked recipes share section records. Keep each label result within this search.
                    if not matched then
                        if group ~= row.group then
                            group = row.group
                            groupMatches = matches(group and group.name)
                        end
                        matched = groupMatches
                    end
                    if not matched then
                        if subgroup ~= row.subgroup then
                            subgroup = row.subgroup
                            subgroupMatches = matches(subgroup and subgroup.name)
                        end
                        matched = subgroupMatches
                    end
                end
            end
            if matched then
                if expanded(row.group) and expanded(row.subgroup) then
                    addSection(row.subgroup or row.group)
                    filtered[#filtered + 1] = row
                    first = first or row
                end
                if row.key == chosenKey then chosen = row end
            end
        end
    end
    view.filtered, view.selected = filtered, chosen
    view.unsearchedSections = unsearchedSections
    if not chosen and (not retainMissing or chosenKey == nil) then
        view.selected = first
        view.selectedKey = first and first.key
    end
    view.empty:SetText(query == "" and L.classicLinkedEmpty or L.classicLinkedNoMatches)
    view.placeholder:SetShown(query == "" and not (view.search.HasFocus and view.search:HasFocus()))
    view.pendingItemLevels = pending
    local requestItem = C_Item and C_Item.RequestLoadItemDataByID
    if pending and type(requestItem) == "function" then
        for id in pairs(pending) do
            if not view.requestedItemLevels[id] then
                view.requestedItemLevels[id] = true
                pcall(requestItem, id)
            end
        end
    end
    paintList(view)
    paintDetails(view)
end

function Browser.Attach(parent)
    local view = CreateFrame("Frame", nil, parent)
    view:Hide()
    view.buttons, view.rows, view.filtered, view.collapsed = {}, {}, {}, {}
    view.requestedItemLevels = {}
    view.offset, view.maxOffset = 0, 0
    local list, detail = makePane(view), makePane(view)
    list:SetPoint("TOPLEFT", 0, 0)
    list:SetPoint("BOTTOMLEFT", 0, 0)
    list:SetWidth(308)
    detail:SetPoint("TOPLEFT", list, "TOPRIGHT", 8, 0)
    detail:SetPoint("BOTTOMRIGHT", 0, 0)
    view.detail, detail.materials = detail, {}

    local search = CreateFrame("EditBox", nil, list, "InputBoxTemplate")
    search:SetPoint("TOPLEFT", 9, -9)
    search:SetPoint("TOPRIGHT", -9, -9)
    search:SetHeight(25)
    search:SetAutoFocus(false)
    search:SetMaxLetters(80)
    view.search = search
    view.placeholder = label(search, "GameFontDisableSmall")
    view.placeholder:SetPoint("LEFT", 5, 0)
    view.placeholder:SetText(L.search)
    search:SetScript("OnEditFocusGained", function() view.placeholder:Hide() end)
    search:SetScript("OnEditFocusLost", function()
        view.placeholder:SetShown((search:GetText() or "") == "")
    end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    search:SetScript("OnArrowPressed", function(self, key)
        if self:IsVisible() and self:HasFocus() then moveSelection(view, key) end
    end)
    search:SetScript("OnTextChanged", function()
        if view.resetting then return end
        view.offset = 0
        applySearch(view)
    end)

    local viewport = CreateFrame("Frame", nil, list)
    viewport:SetPoint("TOPLEFT", 4, -40)
    viewport:SetPoint("BOTTOMRIGHT", -17, 5)
    viewport:EnableMouseWheel(true)
    viewport:SetScript("OnMouseWheel", function(_, delta)
        view.offset = view.offset - delta * 3
        paintList(view)
    end)
    viewport:SetScript("OnSizeChanged", function() resizeList(view) end)
    view.viewport = viewport
    view.empty = label(viewport, "GameFontDisableSmall")
    view.empty:SetPoint("TOPLEFT", 5, -4)
    view.empty:SetPoint("RIGHT", -3, 0)
    local scroll = CreateFrame("Slider", nil, list)
    scroll:SetPoint("TOPRIGHT", -3, -41)
    scroll:SetPoint("BOTTOMRIGHT", -3, 6)
    scroll:SetWidth(12)
    if scroll.SetOrientation then scroll:SetOrientation("VERTICAL") end
    if scroll.SetValueStep then scroll:SetValueStep(1) end
    if scroll.SetObeyStepOnDrag then scroll:SetObeyStepOnDrag(true) end
    local track = texture(scroll, "BACKGROUND", BORDER)
    track:SetPoint("TOP", 0, 0)
    track:SetPoint("BOTTOM", 0, 0)
    track:SetWidth(2)
    if scroll.SetThumbTexture then
        local thumb = texture(scroll, "ARTWORK", ACTIVE)
        thumb:SetSize(10, 23)
        scroll:SetThumbTexture(thumb)
    end
    scroll:SetScript("OnValueChanged", function(_, value)
        if view.settingScroll then return end
        view.offset = view.maxOffset - math.floor(value + 0.5)
        paintList(view)
    end)
    view.scroll = scroll

    local readOnly = label(detail, "GameFontNormalSmall")
    readOnly:SetPoint("TOPLEFT", 12, -10)
    readOnly:SetText(L.classicLinkedReadOnly)
    local output = CreateFrame("Button", nil, detail)
    output:SetPoint("TOPLEFT", 12, -33)
    output:SetPoint("TOPRIGHT", -12, -33)
    output:SetHeight(44)
    output.icon = output:CreateTexture(nil, "ARTWORK")
    output.icon:SetSize(38, 38)
    output.icon:SetPoint("LEFT")
    output.title = label(output, "GameFontNormalLarge")
    output.title:SetPoint("TOPLEFT", output.icon, "TOPRIGHT", 8, 0)
    output.title:SetPoint("RIGHT", 0, 0)
    output.title:SetWordWrap(false)
    output.amount = label(output)
    output.amount:SetPoint("BOTTOMLEFT", output.icon, "BOTTOMRIGHT", 8, 3)
    attachItemAction(output, view, "GetTradeSkillItemLink")
    detail.output = output

    local bodyScroll = CreateFrame("ScrollFrame", nil, detail)
    bodyScroll:SetPoint("TOPLEFT", 12, -84)
    bodyScroll:SetPoint("BOTTOMRIGHT", -24, 8)
    if bodyScroll.SetClipsChildren then bodyScroll:SetClipsChildren(true) end
    bodyScroll:EnableMouseWheel(true)
    bodyScroll:SetScript("OnMouseWheel", function(_, delta) scrollBody(detail, delta) end)
    local body = CreateFrame("Frame", nil, bodyScroll)
    body:SetSize(1, 1)
    bodyScroll:SetScrollChild(body)
    detail.bodyScroll, detail.body = bodyScroll, body

    detail.description = label(body)
    detail.description:SetJustifyV("TOP")
    detail.description:SetWordWrap(true)
    detail.tools = label(body)
    detail.tools:SetJustifyV("TOP")
    detail.tools:SetWordWrap(true)
    detail.measure = label(body)
    detail.measure:SetPoint("TOPLEFT")
    detail.measure:SetPoint("TOPRIGHT")
    detail.measure:SetWordWrap(true)
    detail.measure:Hide()
    detail.reagents = label(body, "GameFontNormal")
    detail.reagents:SetHeight(16)
    detail.reagents:SetText(SPELL_REAGENTS or L.classicLinkedReagents)

    local bodySlider = CreateFrame("Slider", nil, detail)
    bodySlider:SetPoint("TOPRIGHT", -5, -84)
    bodySlider:SetPoint("BOTTOMRIGHT", -5, 8)
    bodySlider:SetWidth(12)
    bodySlider:SetOrientation("VERTICAL")
    bodySlider:SetValueStep(1)
    local bodyTrack = texture(bodySlider, "BACKGROUND", BORDER)
    bodyTrack:SetPoint("TOP", 0, 0)
    bodyTrack:SetPoint("BOTTOM", 0, 0)
    bodyTrack:SetWidth(2)
    local bodyThumb = texture(bodySlider, "ARTWORK", ACTIVE)
    bodyThumb:SetSize(10, 23)
    bodySlider:SetThumbTexture(bodyThumb)
    bodySlider:SetScript("OnValueChanged", function(_, value)
        if not detail.settingBodyScroll then setBodyOffset(detail, (detail.bodyMaximum or 0) - value) end
    end)
    bodySlider:Hide()
    detail.bodySlider = bodySlider
    bodyScroll:SetScript("OnSizeChanged", function() layoutBody(detail) end)

    function view:Refresh(owner, reset)
        local source, loading = session(owner)
        local sameSession = not reset and self.source == source and self.owner == owner
        if not sameSession then
            stopRequirementTicker(self)
            self.resetting = true
            self.selected, self.selectedKey, self.offset, self.collapsed = nil, nil, 0, {}
            self.requirementSample = nil
            self.detail.bodyOffset = 0
            self.search:ClearFocus()
            self.search:SetText("")
            self.resetting = nil
        end
        self.owner, self.source = owner, source
        local rows = source and readRows() or {}
        if source and sameSession and session(owner) == source then
            local previous = self.selected
            local hydrated = hydratedSelection(previous, self.rows, rows)
            if hydrated then
                self.selectedKey = hydrated.key
                if self.detail.bodyKey == previous.key and self.detail.bodySource == source then
                    self.detail.bodyKey = hydrated.key
                end
            elseif hydrated == false then
                -- A different row may have inherited the old fallback key.
                -- Wait for an explicit selection when the upgrade is ambiguous.
                self.selectedKey = false
            end
        end
        self.rows = rows
        applySearch(self, true)
        if loading then self.empty:SetText(L.loading) end
        self:SetShown(source ~= nil or loading)
    end

    function view:ItemLevelLoaded(id)
        if not (self.pendingItemLevels and self.pendingItemLevels[id] and self:IsVisible()) then return end
        self.pendingItemLevels[id] = nil
        local owner, source = self.owner, self.source
        local function apply()
            if self:IsVisible() and self.owner == owner and self.source == source and session(owner) == source then
                applySearch(self, true)
            end
        end
        if C_Timer and C_Timer.After then C_Timer.After(0, apply) else apply() end
    end

    view:SetScript("OnShow", function(self)
        if paintRequirements(self, selectedIndex(self)) then layoutBody(self.detail) end
    end)
    view:SetScript("OnHide", function(self)
        stopRequirementTicker(self)
        self.requirementSample = nil
        self.search:ClearFocus()
    end)
    view:SetScript("OnSizeChanged", function(self)
        local width = self:GetWidth() or 0
        if width > 0 then list:SetWidth(math.floor(math.min(310, width * 0.39))) end
        resizeList(self)
    end)
    return view
end
