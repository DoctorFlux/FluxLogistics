local _, FC = ...
if FC.disabled or FC.target == "forever" or FC.target == "retail" then return end

local L = FC.L
local Details = {}
FC.ClassicRecipeDetails = Details

local UNKNOWN_ICON, UNKNOWN_ICON_ID = "Interface\\Icons\\INV_Misc_QuestionMark", 134400
local ROW_HEIGHT = 40
local ESTIMATE_LINE_HEIGHT, SCROLL_RANGE_HEIGHT = 15, 20
local OVERVIEW_TOP, DESCRIPTION_LIMIT = 72, 112

local function number(value, min)
    if issecretvalue and issecretvalue(value) then return end
    if type(value) == "number" and value >= min and value < math.huge then return math.floor(value) end
end

local function text(parent, template)
    local label = parent:CreateFontString(nil, "OVERLAY", template)
    label:SetJustifyH("LEFT")
    return label
end

local function itemInfo(itemID)
    local api = C_Item
    local lookup = api and api.GetItemInfo or GetItemInfo
    local getIcon = api and api.GetItemIconByID or GetItemIcon
    if not lookup then return nil, getIcon and getIcon(itemID) end
    local name, link, _, _, _, _, _, _, _, icon = lookup(itemID)
    return name, icon or getIcon and getIcon(itemID), link
end

local function cachedItemMetadata(itemID)
    if not itemID then return end
    local lookup = C_Item and C_Item.GetItemInfo or GetItemInfo
    if lookup then
        local name, link, quality = lookup(itemID)
        return link, quality, name
    end
end

local function paintOutputQuality(output, itemID, link, cachedQuality)
    local api = C_Item
    local quality = itemID and api and api.GetItemQualityByID and api.GetItemQualityByID(link or itemID)
    quality = number(quality, 0) or number(cachedQuality, 0)
    local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    local r, g, b = 1, 0.82, 0.44
    if color and color.r and color.g and color.b then r, g, b = color.r, color.g, color.b
    elseif quality then
        local lookup = api and api.GetItemQualityColor or GetItemQualityColor
        if lookup then
            local red, green, blue = lookup(quality)
            if red and green and blue then r, g, b = red, green, blue end
        end
    end
    output.quality = quality
    output.title:SetTextColor(r, g, b)
    output.rim:SetColorTexture(r, g, b, quality and 0.90 or 0.50)
end

local function bagCount(itemID)
    local lookup = C_Item and C_Item.GetItemCount or GetItemCount
    if lookup then return lookup(itemID, false, false, false) end
end

local function spellIcon(spellID)
    local lookup = C_Spell and C_Spell.GetSpellTexture or GetSpellTexture
    if spellID and lookup then return lookup(spellID) end
end

local function iconFor(parent, size)
    local icon = parent:CreateTexture(nil, "ARTWORK")
    icon:SetSize(size, size)
    icon:SetTexCoord(0.06, 0.94, 0.06, 0.94)
    return icon
end

local function iconRim(parent, icon)
    local rim = parent:CreateTexture(nil, "BACKGROUND")
    rim:SetPoint("TOPLEFT", icon, "TOPLEFT", -1, 1)
    rim:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 1, -1)
    rim:SetColorTexture(0.52, 0.40, 0.28, 0.72)
    return rim
end

local function showItemTooltip(self)
    if not (GameTooltip and self.tooltipName) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.link then GameTooltip:SetHyperlink(self.link)
    elseif self.itemID and GameTooltip.SetItemByID then GameTooltip:SetItemByID(self.itemID)
    elseif self.spellID and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(self.spellID)
    else
        local index = GameTooltip.SetCraftSpell and self.readCraftIndex and self.readCraftIndex()
        if not index or not pcall(GameTooltip.SetCraftSpell, GameTooltip, index) then GameTooltip:SetText(self.tooltipName) end
    end
    if self.outputDetails then GameTooltip:AddLine(self.outputDetails, 1, 1, 1, true) end
    if self.fullDescription then GameTooltip:AddLine(self.fullDescription, 1, 1, 1, true) end
    GameTooltip:Show()
end

local function setTooltipItem(button, name, itemID, link, spellID, outputDetails, craftIndex)
    local changed = button.tooltipName ~= name or button.itemID ~= itemID
        or button.link ~= link or button.spellID ~= spellID or button.outputDetails ~= outputDetails
        or button.craftIndex ~= craftIndex
    button.tooltipName, button.itemID, button.link, button.spellID = name, itemID, link, spellID
    button.outputDetails, button.craftIndex = outputDetails, craftIndex
    local tip = GameTooltip
    if changed and tip and tip.IsOwned and tip:IsOwned(button) and (not tip.IsShown or tip:IsShown()) then
        showItemTooltip(button)
    end
end

local function knownText(value)
    if not (issecretvalue and issecretvalue(value)) and type(value) == "string" and value:find("%S") then return value end
end

local function nativeValue(method, ...)
    local ok, a, b, c, d = pcall(method, ...)
    if ok then return a, b, c, d end
end

local function whole(value, minimum)
    local rounded = number(value, minimum)
    if rounded and rounded == value then return rounded end
end

local function nativeSelectionMatches(owner, recipe, index, selection)
    local catalog = FC.Catalog
    if not (owner and owner:IsVisible() and recipe and recipe.legacy and whole(index, 1)
        and catalog and catalog.GetNativePrioritySelection and whole(nativeValue(selection), 1) == index) then return end
    local profession, active = nativeValue(catalog.GetNativePrioritySelection, owner, true)
    return active and active.id == recipe.id and active.legacyFingerprint == recipe.legacyFingerprint
        and tonumber(profession) == tonumber(recipe.professionId)
end

local function mergeNativeItemField(item, key, value)
    if not value then return end
    if item[key] == nil then item[key] = value
    elseif item[key] ~= value then item[key] = false end
end

function Details.ReadReagentCounts(owner, recipe, index)
    local catalog = FC.Catalog
    if not (recipe and recipe.reagents and #recipe.reagents > 0) then return end

    local selection, count, reagentInfo, reagentLink
    if recipe.legacyCraft and owner == _G.CraftFrame then
        selection, count, reagentInfo, reagentLink = GetCraftSelectionIndex, GetCraftNumReagents,
            GetCraftReagentInfo, GetCraftReagentItemLink
    elseif not recipe.legacyCraft and owner == _G.TradeSkillFrame then
        selection, count, reagentInfo, reagentLink = GetTradeSkillSelectionIndex, GetTradeSkillNumReagents,
            GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    end
    if not (selection and count and reagentInfo and reagentLink
        and nativeSelectionMatches(owner, recipe, index, selection)) then return end

    local remaining, counts, links, order, items = {}, {}, {}, {}, {}
    for _, reagent in ipairs(recipe.reagents) do
        local id, required = whole(reagent.itemID, 1), whole(reagent.quantity, 1)
        if not (id and required) then return end
        remaining[id] = (remaining[id] or 0) + required
    end
    local slots = whole(nativeValue(count, index), 0)
    if not slots then return end
    for slot = 1, slots do
        local link = knownText(nativeValue(reagentLink, index, slot))
        local id = link and tonumber(link:match("item:(%d+)"))
        local name, icon, quantity, playerCount = nativeValue(reagentInfo, index, slot)
        local required = whole(quantity, 1)
        if not id or not remaining[id] or not required or required > remaining[id] then return end
        remaining[id] = remaining[id] - required
        local have = whole(playerCount, 0)
        if have then
            if counts[id] == nil then counts[id] = have
            elseif counts[id] ~= have then counts[id] = false end
        end
        local fullLink = link:match("|Hitem:%d+[:|]") and link or false
        if links[id] == nil then
            order[#order + 1] = id
            links[id] = fullLink
        elseif links[id] ~= fullLink then links[id] = false end
        local item = items[id]
        if not item then item = {}; items[id] = item end
        name, icon = knownText(name), whole(icon, 1) or knownText(icon)
        if name ~= UNKNOWN then mergeNativeItemField(item, "name", name) end
        if icon ~= UNKNOWN_ICON and icon ~= UNKNOWN_ICON_ID then mergeNativeItemField(item, "icon", icon) end
    end
    for id, required in pairs(remaining) do
        if required ~= 0 then return end
        if counts[id] == false then counts[id] = nil end
        if links[id] == false then links[id] = nil end
        local item = items[id]
        if item.name == false then item.name = nil end
        if item.icon == false then item.icon = nil end
        if not (item.name or item.icon) then items[id] = nil end
    end
    if not nativeSelectionMatches(owner, recipe, index, selection) then return end
    if recipe.legacyCraft then
        if catalog.IsActiveCraftEnchanting and not catalog.IsActiveCraftEnchanting(owner) then return end
    elseif catalog.IsForeignSession and catalog.IsForeignSession() then return end
    return counts, links, order, items
end

local function attachItemInteraction(button, searchReagent)
    button:RegisterForClicks("LeftButtonUp")
    button:SetScript("OnClick", function(self, mouseButton)
        if mouseButton ~= "LeftButton" or not self:IsVisible() then return end
        local link = knownText(self.link)
        local classic = FC.ClassicProfessions
        local chatLink = classic and classic.ChatLinkRequested()
        if chatLink and link and classic.InsertChatLink(link) then return end
        local dressUp = IsModifiedClick and IsModifiedClick("DRESSUP")
        local itemLink = link and link:match("|Hitem:%d+[:|]") and link
        if dressUp and itemLink and type(DressUpItemLink) == "function" then
            DressUpItemLink(link)
            return
        end
        if not searchReagent or chatLink or dressUp or (IsModifiedClick and IsModifiedClick()) then return end
        local name = self.searchName or itemLink and itemLink:match("|h%[([^|]+)%]|h")
        if knownText(name) then searchReagent(name) end
    end)
    button:SetScript("OnEnter", showItemTooltip)
    local function hide(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end
    button:SetScript("OnLeave", hide)
    button:SetScript("OnHide", hide)
end

local function duration(seconds)
    seconds = math.ceil(seconds)
    if seconds >= 86400 then return L.planCooldownDays:format(math.floor(seconds / 86400), math.floor(seconds / 3600) % 24) end
    if seconds >= 3600 then return L.planCooldownHours:format(math.floor(seconds / 3600), math.floor(seconds / 60) % 60) end
    return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function recipeStatus(recipe, state)
    if state.status then return state.status end
    if state.pending then return type(state.pending) == "string" and state.pending or L.catalog.stillLoading end
    local constraints = recipe.constraints or {}
    local now = state.now or (GetServerTime and GetServerTime()) or (time and time())
    local expires = number(constraints.cooldownUntil, 0)
    if expires and now and expires > now then return L.planCooldownTime:format(duration(expires - now)) end
    if (expires and not now) or constraints.cooldownCharges == 0 or constraints.maxExecutions == 0 then
        return L.planCooldownPending
    end
    if state.nativeSpecialAction and recipe.blocker == L.catalog.nativeOnly then return end
    return recipe.blocker
end

local function makeRow(pane, index)
    local row = CreateFrame("Button", nil, pane.materials)
    local y = -(index - 1) * ROW_HEIGHT
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    row:SetHeight(ROW_HEIGHT)
    row.icon = iconFor(row, 31)
    row.icon:SetPoint("LEFT", 3, 0)
    iconRim(row, row.icon)
    row.count = text(row, "GameFontHighlightSmall")
    row.count:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.count:SetWidth(55)
    row.name = text(row, "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.count, "RIGHT", 4, 0)
    row.name:SetPoint("RIGHT", -5, 0)
    row.name:SetWordWrap(true)
    if row.name.SetMaxLines then row.name:SetMaxLines(2) end
    local line = row:CreateTexture(nil, "BACKGROUND")
    line:SetPoint("BOTTOMLEFT", 2, 0)
    line:SetPoint("BOTTOMRIGHT", -3, 0)
    line:SetHeight(1)
    line:SetColorTexture(0.48, 0.40, 0.27, 0.27)
    attachItemInteraction(row, pane.searchReagent)
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", pane.scrollMaterials)
    return row
end

local function displayReagents(recipe, nativeOrder)
    local reagents = recipe and recipe.reagents or {}
    if not nativeOrder or #nativeOrder ~= #reagents then return reagents end
    local byID, ordered = {}, {}
    for _, reagent in ipairs(reagents) do byID[reagent.itemID] = reagent end
    for slot, id in ipairs(nativeOrder) do
        local reagent = byID[id]
        if not reagent then return reagents end
        ordered[slot], byID[id] = reagent, nil
    end
    return ordered
end

local function paintMaterials(pane, layoutOnly)
    local height = pane.materials:GetHeight() or 0
    local capacity = math.max(0, math.floor(height / ROW_HEIGHT))
    if layoutOnly and pane.paintedMaterialCapacity == capacity then return end
    local reagents = pane.displayReagents or {}
    local lastOffset = capacity > 0 and math.max(0, #reagents - capacity) or 0
    pane.materialOffset = math.max(0, math.min(pane.materialOffset, lastOffset))
    local count = math.min(capacity, #reagents)
    for index = 1, count do
        local row = pane.reagentRows[index]
        if not row then
            row = makeRow(pane, index)
            pane.reagentRows[index] = row
        end
        local reagent = reagents[pane.materialOffset + index]
        local id = number(reagent.itemID, 1)
        local native = id and pane.nativeReagentItems and pane.nativeReagentItems[id]
        local nativeName, nativeIcon = native and native.name, native and native.icon
        local itemName, icon, link
        if id then itemName, icon, link = pane.itemInfo(id) end
        link = id and pane.nativeReagentLinks and pane.nativeReagentLinks[id] or reagent.link or link
        local cachedName
        if not link then
            local _
            link, _, cachedName = cachedItemMetadata(id)
        end
        row.searchName = nativeName or knownText(reagent.name) or knownText(cachedName)
        local name = nativeName or reagent.name or itemName or UNKNOWN or L.unknown or "?"
        setTooltipItem(row, name, id, link)
        if row.displayedName ~= row.tooltipName then
            row.name:SetText(row.tooltipName)
            row.displayedName = row.tooltipName
        end
        local texture = nativeIcon or reagent.icon or icon or UNKNOWN_ICON
        local secretTexture = issecretvalue and issecretvalue(texture)
        if secretTexture or row.displayedTexture ~= texture then
            row.icon:SetTexture(texture)
            row.displayedTexture = not secretTexture and texture or nil
        end
        local have = id and pane.nativeReagentCounts and pane.nativeReagentCounts[id]
        if id and have == nil then have = number(pane.bagCount(id), 0) end
        local required = number(reagent.quantity, 1) or false
        if row.displayedRequired ~= required or required and row.displayedHave ~= have then
            if required then
                row.count:SetText(("%s / %d"):format(have == nil and "—" or have, required))
                if have == nil then row.count:SetTextColor(0.62, 0.60, 0.56)
                elseif have < required then row.count:SetTextColor(1, 0.43, 0.38)
                else row.count:SetTextColor(0.90, 0.87, 0.79) end
            else
                row.count:SetText("—")
                row.count:SetTextColor(0.62, 0.60, 0.56)
            end
            row.displayedRequired, row.displayedHave = required, have
        end
        row:Show()
    end
    for index = count + 1, #pane.reagentRows do pane.reagentRows[index]:Hide() end
    pane.scrollRange:SetShown(lastOffset > 0)
    pane.reagentPrevious:SetShown(lastOffset > 0)
    pane.reagentNext:SetShown(lastOffset > 0)
    pane.reagentPrevious:SetEnabled(pane.materialOffset > 0)
    pane.reagentNext:SetEnabled(pane.materialOffset < lastOffset)
    if lastOffset > 0 then
        pane.scrollRange:SetText(("%d–%d / %d"):format(pane.materialOffset + 1, pane.materialOffset + count, #reagents))
    end
    if pane.estimate:IsShown() then
        local fromBottom = lastOffset > 0
        local inset = fromBottom and -SCROLL_RANGE_HEIGHT or -(count * ROW_HEIGHT + 5)
        if pane.estimateFromBottom ~= fromBottom or pane.estimateInset ~= inset then
            pane.estimateFromBottom, pane.estimateInset = fromBottom, inset
            pane.estimate:SetPoint("TOPLEFT", pane.materials, fromBottom and "BOTTOMLEFT" or "TOPLEFT", 1, inset)
            pane.estimate:SetPoint("TOPRIGHT", pane.materials, fromBottom and "BOTTOMRIGHT" or "TOPRIGHT", -1, inset)
        end
    end
    pane.paintedMaterialCapacity = capacity
end

local function paintEstimate(pane, estimate)
    local cost, profit
    if type(estimate) == "table" then
        if type(estimate.cost) == "string" and estimate.cost ~= "" then cost = estimate.cost end
        if type(estimate.profit) == "string" and estimate.profit ~= "" then profit = estimate.profit end
    end
    local count = (cost and 1 or 0) + (profit and 1 or 0)
    local height = count > 0 and (5 + count * ESTIMATE_LINE_HEIGHT) or 0
    pane.estimateCost:SetText(cost and (L.recipeNativeCraftCost or L.planToCraft):format(cost) or "")
    pane.estimateCost:SetShown(cost ~= nil)
    pane.estimateProfit:SetText(profit and (L.recipeNativeProfit or L.planProfitCompact):format(profit, "") or "")
    pane.estimateProfit:SetShown(profit ~= nil)
    if pane.estimateHeight ~= height then
        pane.estimateHeight = height
        pane.estimate:SetHeight(math.max(1, height))
    end
    pane.estimate:SetShown(count > 0)
end

local function paintTrackRecipe(pane)
    local control, tracking = pane.trackRecipe, FC.ClassicRecipeTracking
    if not control then return 0 end
    local recipe = pane.recipe
    local visible = tracking.CanTrack(recipe)
    control:SetShown(not not visible)
    if not visible then return 0 end
    control:SetChecked(tracking.IsTracked(recipe.id))
    if control.bottomInset ~= pane.bottomInset then
        control.bottomInset = pane.bottomInset
        control:SetPoint("BOTTOMRIGHT", -control.rightInset, pane.bottomInset)
    end
    return 23
end

local function textHeight(field)
    local height = field.GetStringHeight and field:GetStringHeight()
    return type(height) == "number" and height > 0 and math.ceil(height) or 0
end

local function layoutRequirements(pane)
    local measure = pane.requirementMeasure
    local requirementsHeight = 0
    if pane.requirements:IsShown() then
        measure:SetWidth(math.max(1, pane:GetWidth() - 26))
        requirementsHeight = math.max(22, textHeight(measure) + 4)
    end
    local reagentBottom = pane.requirementBottom + requirementsHeight + pane.estimateHeight + SCROLL_RANGE_HEIGHT
    if pane.reagentBottom ~= reagentBottom then
        pane.reagentBottom = reagentBottom
        pane.materials:SetPoint("BOTTOMLEFT", 12, reagentBottom)
        pane.materials:SetPoint("BOTTOMRIGHT", -12, reagentBottom)
    end
end

local function layoutOverview(pane)
    local top = OVERVIEW_TOP
    if pane.yield:IsShown() then top = math.max(top, 32 + textHeight(pane.output.title) + textHeight(pane.yield)) end
    local bodyHeight = pane:GetHeight() or 0
    local limit = DESCRIPTION_LIMIT
    if bodyHeight > 0 then
        local reagents = pane.recipe and pane.recipe.reagents or {}
        local reserved = pane.reagentBottom + top + 24 + math.min(2, #reagents) * ROW_HEIGHT
        limit = math.max(0, math.min(limit, bodyHeight - reserved))
    end
    local measured = pane.descriptionText and math.max(14, textHeight(pane.descriptionMeasure)) or 0
    local shown = math.min(measured, limit)
    if pane.descriptionTop ~= top then
        pane.descriptionTop = top
        pane.description:SetPoint("TOPLEFT", 13, -top)
        pane.description:SetPoint("TOPRIGHT", -13, -top)
    end
    pane.description:SetHeight(math.max(1, shown))
    pane.description:SetShown(shown > 0)
    local reagentTop = top + (shown > 0 and shown + 8 or 0)
    if pane.reagentTop ~= reagentTop then
        pane.reagentTop = reagentTop
        pane.reagentTitle:SetPoint("TOPLEFT", 13, -reagentTop)
        pane.reagentTitle:SetPoint("TOPRIGHT", -13, -reagentTop)
    end
    local full = measured > shown and pane.descriptionText or nil
    local output = pane.output
    if output.fullDescription ~= full then
        output.fullDescription = full
        local tip = GameTooltip
        if tip and tip.IsOwned and tip:IsOwned(output) and (not tip.IsShown or tip:IsShown()) then
            showItemTooltip(output)
        end
    end
end

local function render(pane, recipe, state)
    state = state or {}
    if not (pane.recipe and recipe and recipe.id == pane.recipe.id) then pane.materialOffset = 0 end
    pane.recipe = recipe
    pane.nativeOwner = state.nativeOwner
    pane.nativeReagentCounts = state.nativeReagentCounts
    pane.nativeReagentLinks = state.nativeReagentLinks
    pane.nativeReagentItems = state.nativeReagentItems
    pane.displayReagents = displayReagents(recipe, state.nativeReagentOrder)
    pane.output:SetShown(recipe ~= nil)
    pane.prompt:SetShown(recipe == nil)
    pane.prompt:SetText(state.pending and (type(state.pending) == "string" and state.pending or L.catalog.stillLoading)
        or L.pickRecipe)

    local description = recipe and (state.description or recipe.description)
    if type(description) ~= "string" or (issecretvalue and issecretvalue(description))
        or not description:find("%S") then description = nil end
    if pane.descriptionText ~= description then
        pane.descriptionText = description
        pane.description:SetText(description or "")
        pane.descriptionMeasure:SetText(description or "")
    end
    pane.reagentTitle:SetShown(recipe ~= nil and #(recipe.reagents or {}) > 0)
    if pane.favoriteRecipe then
        pane.favoriteRecipe:SetShown(recipe ~= nil)
        if recipe then FC.RecipeList.PaintFavorite(pane.favoriteRecipe, pane.favorite.read(recipe.id)) end
    end
    local quantity, status, requirements
    if recipe then
        local itemID, spellID = number(recipe.outputItemID, 1), number(recipe.legacySpellID or recipe.recipeID, 1)
        local name, icon, link
        if itemID then name, icon, link = pane.itemInfo(itemID) end
        local cachedLink, cachedQuality, actualName = cachedItemMetadata(itemID)
        link = recipe.outputLink or link or cachedLink
        local output = pane.output
        setTooltipItem(output, actualName or name or recipe.name or UNKNOWN or L.unknown or "?",
            itemID, link, not itemID and spellID or nil, state.outputDetails, recipe.legacyCraft and state.nativeIndex or nil)
        output.title:SetText(output.tooltipName)
        output.icon:SetTexture(state.icon or recipe.icon or icon or spellIcon(spellID) or UNKNOWN_ICON)
        paintOutputQuality(output, itemID, link, cachedQuality)

        local minimum = number(recipe.yieldMin or recipe.yield, 1)
        local maximum = number(recipe.yieldMax, 1) or minimum
        if minimum and maximum > minimum then quantity = L.recipeYieldRange:format(minimum, maximum)
        elseif minimum and minimum > 1 then quantity = tostring(minimum) end
        status = recipeStatus(recipe, state)
        local current, unverified = state.requirements, false
        if current == nil and recipe.constraints then
            current, unverified = recipe.constraints.requirements, true
        end
        requirements = FC.CraftRequirementText and FC.CraftRequirementText(current, unverified, state.requirementAttempt)
    else
        paintOutputQuality(pane.output)
    end
    pane.yield:SetText(state.outputSummary or quantity and (L.classicOutputPerCraft .. "  " .. quantity) or "")
    pane.yield:SetShown(state.outputSummary ~= nil or quantity ~= nil)
    pane.status:SetText(status or "")
    pane.status:SetShown(status ~= nil)
    local bottomInset = pane.bottomInset + paintTrackRecipe(pane)
    if pane.statusBottom ~= bottomInset then
        pane.statusBottom = bottomInset
        pane.status:SetPoint("BOTTOMLEFT", 13, bottomInset)
        pane.status:SetPoint("BOTTOMRIGHT", -13, bottomInset)
    end
    local bottom = bottomInset + (status and 16 or 0)
    if pane.requirementBottom ~= bottom then
        pane.requirementBottom = bottom
        pane.requirements:SetPoint("BOTTOMLEFT", 13, bottom)
        pane.requirements:SetPoint("BOTTOMRIGHT", -13, bottom)
    end
    local hasRequirements = type(requirements) == "string" and requirements ~= ""
    pane.requirements:SetText(hasRequirements and requirements or "")
    pane.requirements:SetShown(hasRequirements)
    pane.requirementMeasure:SetText(hasRequirements and requirements or "")
    paintEstimate(pane, recipe and state.estimate)
    layoutRequirements(pane)
    layoutOverview(pane)
    paintMaterials(pane)
end

function Details.Attach(parent, options)
    options = options or {}
    local pane = CreateFrame("Frame", nil, parent)
    pane.bottomInset = options.bottomInset or 33
    pane.materialOffset, pane.reagentRows = 0, {}
    pane.itemInfo, pane.bagCount = options.itemInfo or itemInfo, options.bagCount or bagCount
    pane.favorite, pane.searchReagent = options.favorite, options.searchReagent
    pane.Render = render

    local output = CreateFrame("Button", nil, pane)
    output:SetPoint("TOPLEFT", 12, -13)
    output:SetPoint("TOPRIGHT", -12, -13)
    output:SetHeight(50)
    output.icon = iconFor(output, 44)
    output.icon:SetPoint("LEFT")
    output.rim = iconRim(output, output.icon)
    output.title = text(output, "GameFontNormalLarge")
    output.title:SetPoint("TOPLEFT", output, "TOPLEFT", 55, -4)
    output.title:SetPoint("TOPRIGHT", output, "TOPRIGHT", options.favorite and -23 or 0, -4)
    output.title:SetWordWrap(true)
    if output.title.SetMaxLines then output.title:SetMaxLines(2) end
    output.readCraftIndex = function()
        local owner, index = pane.nativeOwner, output.craftIndex
        if owner == _G.CraftFrame and pane:IsVisible() and nativeSelectionMatches(owner, pane.recipe, index, GetCraftSelectionIndex)
            and whole(nativeValue(GetCraftSelectionIndex), 1) == index then return index end
    end
    attachItemInteraction(output)
    pane.output = output
    if options.favorite and FC.RecipeList then
        pane.favoriteRecipe = FC.RecipeList.CreateFavoriteButton(output, function()
            if pane:IsVisible() and pane.recipe then options.favorite.toggle(pane.recipe.id) end
        end)
        pane.favoriteRecipe:SetPoint("TOPRIGHT", -2, -2)
    end
    pane.yield = text(pane, "GameFontHighlightSmall")
    pane.yield:SetPoint("TOPLEFT", output.title, "BOTTOMLEFT", 0, -2)
    pane.yield:SetPoint("TOPRIGHT", output.title, "BOTTOMRIGHT", 0, -2)
    pane.yield:SetWordWrap(true)
    if pane.yield.SetMaxLines then pane.yield:SetMaxLines(2) end
    pane.prompt = text(pane, "GameFontHighlight")
    pane.prompt:SetPoint("TOPLEFT", 13, -20)
    pane.prompt:SetPoint("TOPRIGHT", -13, -20)
    pane.prompt:SetWordWrap(true)

    pane.description = text(pane, "GameFontHighlightSmall")
    pane.description:SetJustifyV("TOP")
    pane.description:SetWordWrap(true)
    pane.descriptionMeasure = text(pane, "GameFontHighlightSmall")
    pane.descriptionMeasure:SetPoint("TOPLEFT", 13, 0)
    pane.descriptionMeasure:SetPoint("TOPRIGHT", -13, 0)
    pane.descriptionMeasure:SetWordWrap(true)
    pane.descriptionMeasure:Hide()
    pane.reagentTitle = text(pane, "GameFontNormal")
    pane.reagentTitle:SetText(SPELL_REAGENTS or L.recipeProfitMaterials:format(""):gsub("%s+$", ""))

    local tracking = FC.ClassicRecipeTracking
    if tracking then
        local control = CreateFrame("CheckButton", nil, pane, "UICheckButtonTemplate")
        control:SetSize(22, 22)
        local caption = control.Text or text(control, "GameFontHighlightSmall")
        caption:ClearAllPoints()
        caption:SetPoint("LEFT", control, "RIGHT", 2, 0)
        caption:SetText(L.classicTrackRecipe)
        local width = math.ceil(caption:GetStringWidth() or 0)
        control.rightInset = width + 15
        if control.SetHitRectInsets then control:SetHitRectInsets(0, -width - 3, 0, 0) end
        control:SetScript("OnClick", function(self)
            local recipe = pane.recipe
            if self:IsVisible() and tracking.CanTrack(recipe) then
                tracking.SetTracked(recipe.id, not tracking.IsTracked(recipe.id))
                self:SetChecked(tracking.IsTracked(recipe.id))
            end
        end)
        pane.trackRecipe = control
        FC:On("CLASSIC_RECIPE_TRACKING_CHANGED", function(_, id)
            if pane.recipe and pane.recipe.id == id then control:SetChecked(tracking.IsTracked(id)) end
        end)
    end

    pane.requirements = text(pane, "GameFontHighlightSmall")
    pane.requirements:SetWordWrap(true)
    pane.requirementMeasure = text(pane, "GameFontHighlightSmall")
    pane.requirementMeasure:SetWordWrap(true)
    pane.requirementMeasure:Hide()
    pane.status = text(pane, "GameFontNormalSmall")
    pane.status:SetWordWrap(false)

    pane.materials = CreateFrame("Frame", nil, pane)
    pane.materials:SetPoint("TOPLEFT", pane.reagentTitle, "BOTTOMLEFT", -1, -6)
    pane.materials:SetPoint("TOPRIGHT", pane.reagentTitle, "BOTTOMRIGHT", 1, -6)
    pane.reagentNext = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    pane.reagentNext:SetSize(22, 16)
    pane.reagentNext:SetText("▼")
    pane.reagentNext:SetPoint("TOPRIGHT", pane.materials, "BOTTOMRIGHT", 0, -2)
    pane.reagentNext:SetScript("OnClick", function() pane.scrollMaterials(nil, -1) end)
    pane.reagentPrevious = CreateFrame("Button", nil, pane, "UIPanelButtonTemplate")
    pane.reagentPrevious:SetSize(22, 16)
    pane.reagentPrevious:SetText("▲")
    pane.reagentPrevious:SetPoint("RIGHT", pane.reagentNext, "LEFT", -3, 0)
    pane.reagentPrevious:SetScript("OnClick", function() pane.scrollMaterials(nil, 1) end)
    pane.scrollRange = text(pane, "GameFontDisableSmall")
    pane.scrollRange:SetPoint("RIGHT", pane.reagentPrevious, "LEFT", -6, 0)
    pane.estimate = CreateFrame("Frame", nil, pane)
    local divider = pane.estimate:CreateTexture(nil, "BACKGROUND")
    divider:SetPoint("TOPLEFT")
    divider:SetPoint("TOPRIGHT")
    divider:SetHeight(1)
    divider:SetColorTexture(0.64, 0.49, 0.28, 0.36)
    pane.estimateCost = text(pane.estimate, "GameFontHighlightSmall")
    pane.estimateCost:SetPoint("TOPLEFT", 0, -4)
    pane.estimateCost:SetPoint("TOPRIGHT", 0, -4)
    pane.estimateCost:SetWordWrap(false)
    pane.estimateProfit = text(pane.estimate, "GameFontHighlightSmall")
    pane.estimateProfit:SetPoint("BOTTOMLEFT", 0, 1)
    pane.estimateProfit:SetPoint("BOTTOMRIGHT", 0, 1)
    pane.estimateProfit:SetWordWrap(false)
    pane.scrollMaterials = function(_, delta)
        if delta == 0 then return end
        pane.materialOffset = pane.materialOffset + (delta < 0 and 1 or -1)
        paintMaterials(pane)
    end
    pane.materials:EnableMouseWheel(true)
    pane.materials:SetScript("OnMouseWheel", pane.scrollMaterials)
    pane.materials:SetScript("OnSizeChanged", function() paintMaterials(pane, true) end)
    pane:SetScript("OnSizeChanged", function()
        if not pane.reagentBottom then return end
        layoutRequirements(pane)
        layoutOverview(pane)
        paintMaterials(pane, true)
    end)
    pane:Render()
    return pane
end
