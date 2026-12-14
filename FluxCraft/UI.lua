local _, FC = ...
local L = FC.L
local UI = {recipeRows = {}, queueRows = {}, queueOffset = 0}
local QUEUE_ACTION_HEIGHT = 120
local PROFESSION_REMINDER_HEIGHT = 46
local QUEUE_ROW_HEIGHT = 20
local COMPACT_QUEUE_ROW_HEIGHT = 34
local QUEUE_PADDING, GRAPH_GAP = 4, 4
local MAX_CRAFT_QUANTITY = 9999
local RECIPE_SKILL_COLORS = {{1, 0, 0}, {1, 0.50, 0.25}, {1, 1, 0}, {0.25, 0.75, 0.25}, {0.50, 0.50, 0.50}}
FC.UI = UI
if FC.disabled then return end

local modernProfessions = FC.target == "forever" or FC.target == "retail"

local function refreshRestockProfessionLayer()
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    if followup and followup.RefreshProfessionLayer then followup.RefreshProfessionLayer() end
end

local function professionFollowup()
    local auction = _G.FluxAuctionRestock
    return auction and auction.Followup
end

local function nativeReminderAnchor()
    if not (UI.nativeCraftingFrame and UI.nativeCraftingFrame:IsVisible()) then return end
    if UI.nativeCraftProgress and UI.nativeCraftProgress:IsVisible() then return UI.nativeCraftProgress end
    if UI.nativeCraftHint and UI.nativeCraftHint:IsVisible() then return UI.nativeCraftHint end
end

local function professionSpell()
    local action = UI.shownProfessionAction
    local profession = action and action.kind == "profession" and action.profession
    local spellID = profession and profession.spellID
    if not (issecretvalue and issecretvalue(spellID)) and type(spellID) == "number"
        and spellID > 0 and spellID < math.huge and spellID % 1 == 0 then return spellID end
end

local function refreshProfessionClick()
    local button = UI.craftNext
    local proxy = button.professionClickProxy
    if not proxy then
        local owner = _G.Flux
        proxy = owner and owner.SecureClickProxy
        if not button:IsVisible() or not professionSpell() or not proxy or not proxy.Attach or not proxy.Refresh then return end
        proxy.Attach(button, {
            spell = professionSpell,
            enabled = function()
                return button:IsVisible() and UI.shownProfessionAction and UI.shownProfessionAction.canAct == true
                    and professionSpell() ~= nil
            end,
            clicks = "LeftButtonUp",
        })
        button.professionClickProxy = proxy
    end
    proxy.Refresh(button)
end

local function setProfessionReminderDock(shown)
    local dock = UI.professionReminderDock
    if not dock then
        if not shown then return end
        dock = CreateFrame("Frame", nil, UI.plan)
        dock:SetSize(196, PROFESSION_REMINDER_HEIGHT)
        dock:SetPoint("BOTTOM", UI.plan, "BOTTOM", 0, QUEUE_ACTION_HEIGHT)
        dock:EnableMouse(false)
        dock:Hide()
        UI.professionReminderDock = dock
    end
    if dock:IsShown() == shown then return end
    dock:SetShown(shown)
    UI.queuePane:SetPoint("BOTTOMLEFT", 0, QUEUE_ACTION_HEIGHT + (shown and PROFESSION_REMINDER_HEIGHT or 0))
    UI.RenderQueue()
    return true
end

local function refreshProfessionAction()
    if not UI.craftNext then return end
    local followup = professionFollowup()
    local action = UI.window:IsVisible() and followup and followup.GetProfessionWindowAction
        and followup.GetProfessionWindowAction()
    if action and action.kind == "review" then action = nil end
    local ownsDock = followup and followup.HasProfessionReminderDock == true
    local vendorItem = ownsDock and action and action.kind == "vendor" and action.itemID or nil
    local vendorQuantity = vendorItem and action.items and action.items[vendorItem]
    local changed = vendorItem ~= UI.vendorReminderItem or vendorQuantity ~= UI.vendorReminderQuantity
    UI.vendorReminderItem, UI.vendorReminderQuantity = vendorItem, vendorQuantity
    local nextCraft = action and (action.kind == "craft" or action.kind == "profession") and action.logistics
    if not (nextCraft and nextCraft.jobId and type(nextCraft.quantity) == "number" and nextCraft.quantity > 0) then
        nextCraft = nil
    end
    local previous = UI.pendingQueueCraft
    changed = changed or (nextCraft or previous) and (not nextCraft or not previous
        or nextCraft.jobId ~= previous.jobId or nextCraft.planRevision ~= previous.planRevision
        or nextCraft.taskId ~= previous.taskId or nextCraft.quantity ~= previous.quantity)
    UI.pendingQueueCraft = nextCraft
    if not setProfessionReminderDock(not not (action and ownsDock)) and changed and UI.window:IsVisible() then
        UI.RenderQueue()
    end
    if ownsDock then action = nil end
    UI.shownProfessionAction = action
    if action then
        local caption = L.craftNext
        if action.kind == "profession" then
            caption = action.logistics and action.logistics.processOnOpen and L.openAndCraftAction or L.openProfessionAction
        elseif action.kind == "enchant" then caption = L.enchanting.apply
        elseif action.logistics and action.logistics.resume then caption = L.processShort
        elseif action.nativeCraftPrepared then caption = L.useNativeCreate
        elseif action.nativeCraft then caption = L.openRecipeAction end
        UI.craftNext:SetText(caption)
        UI.craftNext:SetEnabled(action.canAct == true and not action.nativeCraftPrepared)
    end
    UI.craftNext:SetShown(not not action)
    refreshProfessionClick()
end

local function label(parent, value, font)
    local field = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    field:SetText(value or "")
    field:SetJustifyH("LEFT")
    field:SetJustifyV("TOP")
    return field
end

local function button(parent, value, width, onClick)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(width, 21)
    control:SetText(value)
    control:SetScript("OnClick", onClick)
    return control
end

local function edit(parent, width, hint, onEnter)
    local control = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    control:SetSize(width, 20)
    control:SetAutoFocus(false)
    control:SetScript("OnEnterPressed", function(self)
        onEnter(self:GetText())
        self:ClearFocus()
    end)
    control:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if hint then
        local placeholder = label(control, hint)
        placeholder:SetPoint("LEFT", 6, 0)
        control:HookScript("OnTextChanged", function(self) placeholder:SetShown(self:GetText() == "") end)
        control:HookScript("OnEditFocusGained", function() placeholder:Hide() end)
        control:HookScript("OnEditFocusLost", function(self) placeholder:SetShown(self:GetText() == "") end)
    end
    return control
end

local function place(control, left, gap)
    control:SetPoint("LEFT", left, "RIGHT", gap or 3, 0)
end

local function tint(parent, r, g, b)
    local texture = parent:CreateTexture(nil, "BACKGROUND")
    texture:SetAllPoints()
    if texture.SetColorTexture then texture:SetColorTexture(r, g, b, 1)
    else texture:SetTexture(r, g, b, 1) end
end

local function professionArt(parent)
    local name = "Professions-background-summarylist"
    if FC.target ~= "forever" or not C_Texture or not C_Texture.GetAtlasInfo or not C_Texture.GetAtlasInfo(name) then return end
    local texture = parent:CreateTexture(nil, "BACKGROUND", nil, 1)
    texture:SetAllPoints()
    texture:SetAtlas(name)
    texture:SetAlpha(0.5)
end

local function itemInfo(id)
    if not id then return L.unknown, "Interface\\Icons\\INV_Misc_QuestionMark" end
    local lookup = GetItemInfo or C_Item and C_Item.GetItemInfo
    local name = lookup and lookup(id)
    local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id))
        or (GetItemIcon and GetItemIcon(id))
    if type(id) == "number" and lookup and not name then
        UI.waitingItemData = UI.waitingItemData or {}
        UI.waitingItemData[id] = true
    end
    return name or L.item:format(id), icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function recipeName(recipe)
    return recipe.name or itemInfo(recipe.outputItemID)
end

local function amount(value)
    return value and FC.Pricing.FormatCopper(value) or L.unknown
end

local function totalAndUnit(total, unit)
    local text = total ~= nil and amount(total) or L.unknown
    if unit ~= nil then return L.materialCostPair:format(text, L.materialUnit:format(amount(unit))) end
    return text
end

local function fitWorkbenchStatus()
    local status, measure, plan = UI.status, UI.statusMeasure, UI.plan
    if not (status and measure and plan) then return end
    local height = 26
    if UI.craftRequirementText and not (UI.classicDetails and UI.classicDetails:IsShown()) then
        local width = measure:GetParent():GetWidth()
        if (not issecretvalue or not issecretvalue(width)) and type(width) == "number"
            and width > 2 and measure.GetStringHeight then
            measure:SetWidth(width - 2)
            measure:SetText(status:GetText())
            local measured = measure:GetStringHeight()
            if (not issecretvalue or not issecretvalue(measured)) and type(measured) == "number" and measured > 24 then
                height = math.ceil(measured) + 2
            end
        end
    end
    if status:GetHeight() == height then return end
    status:SetHeight(height)
    plan:SetPoint("BOTTOMRIGHT", 0, height + 6)
end

local function paintStatus()
    local draft = UI.pendingDraft
    local calculating = not UI.job and (UI.pendingQuantity or draft and (draft.quantityEdit or not UI.preview))
    local text = calculating and L.calculatingPlan or UI.message or ""
    if text == UI.craftRequirement then text = "" end
    local facilities = not (UI.classicDetails and UI.classicDetails:IsShown()) and UI.craftRequirementText
    if facilities and UI.craftRequirementSubject then
        facilities = L.classicQueuedRequirement:format(UI.craftRequirementSubject, facilities)
    end
    if facilities then text = text == "" and facilities or facilities .. "\n" .. text end
    if UI.status and UI.status:GetText() ~= text then
        UI.status:SetText(text)
        fitWorkbenchStatus()
    end
end

local function notify(message)
    local attempt = UI.classicRequirementAttempt
    local stations = UI.classicStationOutcomes
    if message and (attempt or stations) then
        for _, requirement in ipairs(UI.requirementEvidence or {}) do
            local name, focus = requirement.name, requirement.stationID
            local missing = attempt and attempt.missing[name] or stations and stations[focus] == false
            if requirement.met == nil and missing and message == L.clients.requires:format(name) then
                message = nil
                break
            end
        end
    end
    UI.message = message
    paintStatus()
end

local function addPriceEvidence(quote, missing)
    if type(quote) == "table" and quote.source then
        GameTooltip:AddLine(L.marketEstimateSource:format(quote.source), 0.85, 0.80, 0.67, true)
        if quote.ageUnit == "days" and type(quote.age) == "number" then
            GameTooltip:AddLine(L.marketEstimateAge:format(quote.age), 0.85, 0.80, 0.67)
        end
    elseif type(missing) == "string" then
        GameTooltip:AddLine(missing, 0.85, 0.80, 0.67, true)
    end
end

local function itemPriceEvidence(context, itemID)
    if not context or not itemID then return end
    return context.quotes and context.quotes[itemID], context.missingQuotes and context.missingQuotes[itemID]
end

local function tooltip(owner, itemID, link, advice, outputObservation)
    if not itemID or not GameTooltip then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if link then GameTooltip:SetHyperlink(link)
    elseif GameTooltip.SetItemByID then GameTooltip:SetItemByID(itemID)
    else GameTooltip:SetHyperlink("item:" .. itemID) end
    if advice then GameTooltip:AddLine(advice, 1, 0.25, 0.22, true) end
    if outputObservation then GameTooltip:AddLine(outputObservation, 0.85, 0.80, 0.67, true) end
    GameTooltip:Show()
end

local function preferences()
    local key = tostring(UI.professionID or "")
    UI.saved.perProfession[key] = UI.saved.perProfession[key] or {}
    local settings = UI.saved.perProfession[key]
    if settings.filter and settings.filter ~= "all" and settings.filter ~= "favorites" then
        settings.filter, settings.scroll = "all", 0
    end
    return settings
end

local function selectedRecipe()
    return UI.catalog and UI.catalog.recipesById[UI.selectedRecipeId]
end

local function isSelectedOutputRecipe(recipe)
    return recipe and (recipe.recipeLevel or recipe.qualityID)
end

local function planningRecipe(recipe)
    local catalog = FC.Catalog
    if not recipe or recipe.outputKind ~= "item" or recipe.legacy then return recipe end
    local exact = not recipe.qualityID and catalog.ObserveSelectedRecipeLevel
        and catalog.ObserveSelectedRecipeLevel(recipe.recipeID, recipe.recipeLevel)
    if not exact and not recipe.recipeLevel and catalog.ObserveSelectedRecipeQuality then
        exact = catalog.ObserveSelectedRecipeQuality(recipe.recipeID, recipe.qualityID)
    end
    if exact then
        UI.catalog = catalog.Snapshot()
        return exact
    end
    if not isSelectedOutputRecipe(recipe) then return recipe end
end

local function recipeMetadata(recipeID)
    return FC.RecipeList.Metadata(UI.catalog, UI.saved and UI.saved.recipeMeta, recipeID)
end

function UI.GetOutputDisposition(recipe, job)
    if job then return job.goal and job.goal.outputDisposition end
    local row = recipe and recipeMetadata(recipe.id)
    local disposition = row and row.outputDisposition
    if disposition == "keep" or disposition == "sell" or disposition == "deliver" then return disposition end
end

function UI.OrderHasVariableYield(recipe, plan)
    local output = FC.CraftOutput
    return output and output.HasVariableYield and output.HasVariableYield(recipe, plan) or false
end

function UI.OrderBonusPolicy(recipe, job)
    if job then return job.goal and job.goal.bonusPolicy end
    if UI.replaces then return UI.replacementBonusPolicy end
    local saved = recipe and recipeMetadata(recipe.id)
    return saved and saved.bonusPolicy == "minimum" and "minimum" or nil
end

function UI.ReadyCraftChain()
    local ready = UI.chainReady
    if ready and ready.job == UI.job and UI.selectedRecipeId == ready.job.rootRecipeId
        and FC.Queue.CanProcess(ready.job, ready.task) then return ready end
end

local function isOpenProfession(recipe)
    local profession = recipe and FC.Clients.CurrentProfessionID(nil, UI.classicNative)
    return profession ~= nil and tostring(recipe.professionId) == tostring(profession)
end

local function paintRecipeSkillRanges(bar)
    local width = bar:GetWidth()
    local minimum, maximum = bar.minimum, bar.maximum
    local scale = width and width > 0 and maximum and width / (maximum - minimum)
    local limits = bar.yellow and {bar.orange or minimum, bar.yellow, bar.green, bar.gray, maximum}
    local from = minimum
    for index, region in ipairs(bar.ranges) do
        local limit = scale and limits and math.max(minimum, math.min(limits[index], maximum))
        region:SetShown(not not (limit and limit > from))
        if limit and limit > from then
            region:SetPoint("TOPLEFT", bar, "TOPLEFT", (from - minimum) * scale, 0)
            region:SetWidth((limit - from) * scale)
        end
        from = limit or from
    end
    local progress = scale and (bar.rank - minimum) * scale
    bar.progress:SetShown(not not (progress and progress > 0 and not limits))
    bar.marker:SetShown(not not scale)
    if scale then
        local offset = math.min(math.max(0, width - 2), math.max(0, progress - 1))
        bar.marker:SetPoint("TOPLEFT", bar, "TOPLEFT", offset, 0)
        if not limits then
            local color = RECIPE_SKILL_COLORS[bar.tier + 1]
            bar.progress:SetColorTexture(color[1], color[2], color[3])
            bar.progress:SetWidth(progress)
        end
    end
end

local function createRecipeSkillStrip(parent, rankBar, height)
    if not rankBar then return end
    local bar = CreateFrame("Frame", nil, parent)
    -- The Forever border atlas has padding below the visible fill.
    local edge = rankBar.Fill or rankBar
    bar:SetHeight(height)
    bar:SetPoint("TOPLEFT", edge, "BOTTOMLEFT", 0, -1)
    bar:SetPoint("TOPRIGHT", edge, "BOTTOMRIGHT", 0, -1)
    bar:SetFrameLevel(math.max(parent:GetFrameLevel() + 3, rankBar:GetFrameLevel() + 1))
    tint(bar, 0.27, 0.25, 0.22)
    bar.rankBar, bar.ranges = rankBar, {}
    for index, color in ipairs(RECIPE_SKILL_COLORS) do
        local region = bar:CreateTexture(nil, "ARTWORK")
        region:SetHeight(height)
        region:SetColorTexture(color[1], color[2], color[3])
        bar.ranges[index] = region
    end
    bar.progress = bar:CreateTexture(nil, "ARTWORK")
    bar.progress:SetPoint("TOPLEFT")
    bar.progress:SetHeight(height)
    bar.marker = bar:CreateTexture(nil, "OVERLAY")
    bar.marker:SetSize(2, height)
    bar.marker:SetColorTexture(1, 1, 1)
    bar:HookScript("OnSizeChanged", paintRecipeSkillRanges)
    if bar.EnableMouseMotion then bar:EnableMouseMotion(true) else bar:EnableMouse(true) end
    bar:SetScript("OnEnter", function(self)
        if not GameTooltip or not self.recipe then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText((recipeName(self.recipe)))
        local color = RECIPE_SKILL_COLORS[self.tier + 1]
        GameTooltip:AddLine(self.rankText, color[1], color[2], color[3])
        if self.thresholdText then GameTooltip:AddLine(self.thresholdText) end
        GameTooltip:Show()
    end)
    local function hideTooltip(self)
        if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end
    bar:SetScript("OnLeave", hideTooltip)
    bar:SetScript("OnHide", hideTooltip)
    bar:Hide()
    UI.recipeSkill = bar
    return bar
end

local function updateRecipeSkill(recipe)
    local bar = UI.recipeSkill
    if not bar then return end
    if UI.nativeCraftMessage or not (UI.window and UI.window:IsVisible() and bar.rankBar:IsVisible()) then
        bar:Hide()
        return
    end
    if UI.job then
        local id = UI.job.rootRecipeId or UI.job.tree and UI.job.tree.recipeId
        recipe = id and FC.Catalog.Get(id)
    end
    local tier = recipe and recipe.learned and FC.RecipeList.SkillUpRank(recipe)
    local rank, maximum
    if tier and tostring(recipe.professionId) == tostring(UI.professionID) and FC.Clients.GetRecipeSkillProgress then
        rank, maximum = FC.Clients.GetRecipeSkillProgress(recipe)
    end
    local shown = not (issecretvalue and (issecretvalue(rank) or issecretvalue(maximum)))
        and type(rank) == "number" and type(maximum) == "number" and rank >= 0 and rank < maximum
    if shown then
        local minimum = 0
        if bar.rankBar.GetMinMaxValues then
            local nativeMin, nativeMax = bar.rankBar:GetMinMaxValues()
            if not (issecretvalue and (issecretvalue(nativeMin) or issecretvalue(nativeMax)))
                and nativeMax == maximum and type(nativeMin) == "number" and nativeMin <= rank then
                minimum = nativeMin
            end
        end
        local yellow, green, gray, orange
        local spellID = recipe.recipeID
        if recipe.legacy then spellID = recipe.legacySpellID end
        if spellID and FC.SkillRanges then yellow, green, gray, orange = FC.SkillRanges.Get(spellID, recipe.professionId) end
        if yellow then
            local observed = rank < yellow and 1 or rank < green and 2 or rank < gray and 3 or 4
            if tier ~= observed or recipe.maxTrivialLevel and gray ~= recipe.maxTrivialLevel then
                yellow, green, gray, orange = nil, nil, nil, nil
            elseif orange and (orange > rank or orange <= minimum) then
                orange = nil
            end
        end
        local changed = bar.minimum ~= minimum or bar.maximum ~= maximum or bar.rank ~= rank or bar.tier ~= tier
            or bar.orange ~= orange or bar.yellow ~= yellow or bar.green ~= green or bar.gray ~= gray
        bar.minimum, bar.maximum, bar.rank, bar.tier = minimum, maximum, rank, tier
        bar.orange, bar.yellow, bar.green, bar.gray = orange, yellow, green, gray
        bar.recipe = recipe
        bar.thresholdText = orange and L.recipeSkillFullThresholds:format(orange, orange, yellow, green, gray)
            or yellow and L.recipeSkillThresholds:format(yellow, yellow, green, gray)
        local gain = recipe.numSkillUps and math.min(recipe.numSkillUps, maximum - rank)
        bar.rankText = gain and gain > 0 and L.recipeSkillGain:format(rank, maximum, gain) or L.recipeSkillRank:format(rank, maximum)
        if changed then paintRecipeSkillRanges(bar) end
    end
    bar:SetShown(shown)
end

local function clearClassicRequirementAttempt(keepStationOutcomes)
    UI.classicRequirementAttempt, UI.classicRequirementContext = nil, nil
    if not keepStationOutcomes then UI.classicStationOutcomes, UI.classicRequirementPosition = nil, nil end
end

local function classicPlayerStationary()
    if not IsPlayerMoving then return true end
    local ok, moving = pcall(IsPlayerMoving)
    return ok and not (issecretvalue and issecretvalue(moving)) and moving == false
end

function UI.CheckClassicRequirementPosition()
    if not UI.classicNative then return end
    local old = UI.classicRequirementPosition
    local map, x, y
    local stationary = classicPlayerStationary()
    if stationary and C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition then
        local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
        if ok and not (issecretvalue and issecretvalue(mapID)) and type(mapID) == "number"
            and mapID > 0 and mapID < math.huge and mapID % 1 == 0 then
            local read, position = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
            if read and not (issecretvalue and issecretvalue(position)) and type(position) == "table"
                and (not canaccesstable or canaccesstable(position)) and position.GetXY then
                local coordinates, px, py = pcall(position.GetXY, position)
                if coordinates and not (issecretvalue and (issecretvalue(px) or issecretvalue(py)))
                    and type(px) == "number" and type(py) == "number" and px >= 0 and px <= 1 and py >= 0 and py <= 1
                    and (px ~= 0 or py ~= 0) then
                    map, x, y = mapID, px, py
                end
            end
        end
    end
    local worldX, worldY, height, worldMap
    if stationary and type(UnitPosition) == "function" then
        local function coordinate(value)
            return not (issecretvalue and issecretvalue(value)) and type(value) == "number"
                and value > -math.huge and value < math.huge
        end
        local ok, px, py, z, worldMapID = pcall(UnitPosition, "player")
        if ok and coordinate(px) and coordinate(py) and coordinate(worldMapID)
            and worldMapID >= 0 and worldMapID % 1 == 0 then
            worldX, worldY, height, worldMap = px, py, coordinate(z) and z or nil, worldMapID
        end
    end
    if old and (old.map ~= map or old.x ~= x or old.y ~= y or old.worldX ~= worldX or old.worldY ~= worldY
        or old.height ~= height or old.worldMap ~= worldMap) then
        clearClassicRequirementAttempt()
    end
    if not (map or worldMap) then return end
    UI.classicRequirementPosition = UI.classicRequirementPosition
        or {map = map, x = x, y = y, worldX = worldX, worldY = worldY, height = height, worldMap = worldMap}
    return UI.classicRequirementPosition
end

function UI.KeepClassicStationOutcomes()
    local attempt = UI.classicRequirementAttempt
    if not attempt then return end
    for _, outcomes in ipairs({attempt.missing, attempt.confirmed}) do
        for name in pairs(outcomes) do
            if not attempt.stationIDs[name] then outcomes[name] = nil end
        end
    end
    if not (next(attempt.missing) or next(attempt.confirmed)) then UI.classicRequirementAttempt = nil end
end

local function confirmsCraftWarning(requirements, message)
    local confirmed
    for _, requirement in ipairs(requirements or {}) do
        if type(requirement.name) == "string" and L.clients.requires:format(requirement.name) == message then
            if requirement.met ~= true then return end
            confirmed = true
        end
    end
    return confirmed
end

local function checkCraftRequirement(refreshRestock)
    local recipe = UI.requirementRecipe
    local requirements, unverified
    if UI.classicRequirementPosition then
        UI.CheckClassicRequirementPosition()
    elseif UI.classicRequirementContext and not classicPlayerStationary() then
        clearClassicRequirementAttempt()
    end
    if recipe and UI.window:IsVisible() and isOpenProfession(recipe) then
        if FC.Catalog.ReadLiveRequirements then
            requirements, UI.requirementLegacyIndex = FC.Catalog.ReadLiveRequirements(recipe, UI.requirementLegacyIndex)
        end
        local known = recipe.constraints and recipe.constraints.requirements
        if FC.Catalog.ReadLiveRequirements then
            requirements = FC.Catalog.ReconcileRequirements(requirements, known)
            requirements, unverified = FC.Catalog.ReconcileRequirements(requirements, UI.requirementEvidence)
            UI.requirementEvidence = requirements
        elseif not requirements then
            requirements = known
        end
    end
    local observed, stations = UI.classicRequirementAttempt, UI.classicStationOutcomes
    local attempt
    if observed or stations then
        for _, requirement in ipairs(requirements or {}) do
            local name, focus, live = requirement.name, requirement.stationID, requirement.met
            local missing, confirmed
            if observed then
                if observed.stationIDs[name] ~= focus then
                    observed.missing[name], observed.confirmed[name], observed.stationIDs[name] = nil, nil, nil
                elseif live == true then observed.missing[name] = nil
                elseif live == false then observed.confirmed[name] = nil end
                missing, confirmed = observed.missing[name], observed.confirmed[name]
            end
            local last = stations and stations[focus]
            if last ~= nil then
                -- A live contradiction retires this station's history for the whole session.
                if live ~= nil then
                    if live ~= last then stations[focus] = nil end
                elseif not (missing or confirmed) then
                    missing, confirmed = not last, last
                end
            end
            if missing or confirmed then
                attempt = attempt or {missing = {}, confirmed = {}}
                attempt.missing[name], attempt.confirmed[name] = missing, confirmed
            end
        end
    end
    local text, warning = FC.CraftRequirementText(requirements, nil, attempt)
    local previous, previouslyUnverified = UI.craftRequirement, UI.craftRequirementUnverified
    local readinessChanged = warning ~= previous or unverified ~= previouslyUnverified
    local statusChanged = readinessChanged or text ~= UI.craftRequirementText
    local clearMessage = UI.message and (statusChanged and UI.message == previous
        or confirmsCraftWarning(requirements, UI.message))
    if statusChanged or clearMessage then
        UI.craftRequirement, UI.craftRequirementText, UI.craftRequirementUnverified = warning, text, unverified
        if clearMessage then UI.message = nil end
        paintStatus()
        if refreshRestock then
            if UI.classicDetails and UI.classicDetails:IsVisible() then
                UI.RenderClassicDetails()
            elseif readinessChanged and UI.classicView == "workbench" and not UI.job and UI.GetClassicNativeAction(recipe) then
                UI.Schedule(nil, true)
            end
            if warning ~= previous then FC:Emit("CRAFT_REQUIREMENT_CHANGED") end
        end
    end
    return requirements, unverified, attempt
end

local function trackCraftRequirement(recipe, nameQueueRecipe)
    if not (recipe and UI.window:IsVisible() and isOpenProfession(recipe)) then recipe = nil end
    local subject = recipe and nameQueueRecipe and recipeName(recipe) or nil
    local subjectChanged = UI.craftRequirementSubject ~= subject
    UI.craftRequirementSubject = subject
    local previous = UI.requirementRecipe
    if previous ~= recipe then
        UI.requirementRecipe, UI.requirementLegacyIndex = recipe, nil
        if not (previous and recipe and previous.id == recipe.id
            and previous.legacyFingerprint == recipe.legacyFingerprint) then
            UI.requirementEvidence = nil
            UI.classicRequirementAttempt, UI.classicRequirementContext = nil, nil
        end
    end
    local requirements, unverified, attempt = checkCraftRequirement(false)
    if subjectChanged then paintStatus() end
    local watch = requirements and #requirements > 0
    -- A Classic provider can start returning requirements after the recipe is already selected.
    if not watch and recipe and recipe.legacy and UI.classicView == "workbench" then
        watch = type(recipe.legacyCraft and GetCraftSpellFocus or not recipe.legacyCraft and GetTradeSkillTools) == "function"
            or C_TradeSkillUI and type(C_TradeSkillUI.GetRecipeRequirements) == "function"
    end
    if not watch and UI.requirementTicker then
        UI.requirementTicker:Cancel()
        UI.requirementTicker = nil
    elseif watch and not UI.requirementTicker and FC.Catalog.ReadLiveRequirements and C_Timer and C_Timer.NewTicker then
        UI.requirementTicker = C_Timer.NewTicker(0.75, function() checkCraftRequirement(true) end)
    end
    return requirements, unverified, attempt
end

function UI.GetClassicRequirementContext(recipeID)
    local recipe = UI.requirementRecipe
    if not (recipe and recipe.legacy and recipe.id == recipeID and UI.window and UI.window:IsVisible()
        and isOpenProfession(recipe) and classicPlayerStationary()) then return end
    local position = UI.CheckClassicRequirementPosition()
    if not UI.classicRequirementContext or UI.classicRequirementContext.position ~= position then
        UI.classicRequirementContext = {position = position}
    end
    return UI.classicRequirementContext
end

FC:On("CLASSIC_REQUIREMENT_ATTEMPT", function(_, recipeID, missing, context, rejectedFocus)
    if not context or context ~= UI.classicRequirementContext or context ~= UI.GetClassicRequirementContext(recipeID) then return end
    local requirements = UI.requirementEvidence
    if not requirements or #requirements == 0 then return end
    local attempt = missing and UI.classicRequirementAttempt
        or {missing = {}, confirmed = {}, stationIDs = {}}
    for _, requirement in ipairs(requirements) do
        local name, focus = requirement.name, requirement.stationID
        if context.position and focus and (not missing or (missing == name and rejectedFocus == focus)) then
            UI.classicStationOutcomes = UI.classicStationOutcomes or {}
            UI.classicStationOutcomes[focus] = not missing
            attempt.missing[name], attempt.confirmed[name], attempt.stationIDs[name] = nil, nil, nil
        elseif missing and missing == name then
            attempt.missing[name], attempt.confirmed[name] = true, nil
            attempt.stationIDs[name] = focus
        elseif not missing and requirement.met == nil then
            attempt.confirmed[name] = true
            attempt.stationIDs[name] = focus
        end
    end
    UI.classicRequirementAttempt = attempt
    checkCraftRequirement(true)
end)

local function nativeSelectedRecipeID()
    local form = UI.nativeCraftingFrame.CraftingPage.SchematicForm
    local info = form and form.GetRecipeInfo and form:GetRecipeInfo()
    local id = info and info.recipeID
    if type(id) == "number" and not (issecretvalue and issecretvalue(id)) then return id end
end

local function isNativeRecipeSelected(recipe)
    if not UI.nativeCraftingFrame then return true end
    local id = nativeSelectedRecipeID()
    return id ~= nil and id == recipe.recipeID and isOpenProfession(recipe)
end

local function nativeRecipeInfo(node)
    local data = node and node:GetData()
    local info = data and data.recipeInfo
    if not info or not info.learned or info.isRecraft then return end
    local resolved = Professions and Professions.GetHighestLearnedRecipe and Professions.GetHighestLearnedRecipe(info)
    return info, (resolved or info).recipeID
end

local function selectNativeRecipe(recipe)
    if not UI.nativeCraftingFrame then
        if UI.SelectClassicNativeRecipe then UI.SelectClassicNativeRecipe(recipe) end
        return
    end
    if not isOpenProfession(recipe) or nativeSelectedRecipeID() == recipe.recipeID then return end
    if FC.Execution.IsBusy and FC.Execution.IsBusy() then
        UI.pendingNativeRecipeID = recipe.recipeID
        return
    end
    local page = UI.nativeCraftingFrame.CraftingPage
    local scrollBox = page.RecipeList.ScrollBox
    if not scrollBox or not scrollBox.FindElementDataByPredicate or not page.SelectRecipe then return end
    local node = scrollBox:FindElementDataByPredicate(function(entry)
        local _, id = nativeRecipeInfo(entry)
        return id == recipe.recipeID
    end)
    if node then page:SelectRecipe(node:GetData().recipeInfo) end
end

local selectRecipe

function UI.RevealNativeRecipeRow(page, recipe)
    local list = page.RecipeList
    local scrollBox = list and list.ScrollBox
    if not scrollBox or not scrollBox.GetDataProvider or not scrollBox.ScrollToElementData
        or not TreeDataProviderConstants then return end
    local tree = scrollBox:GetDataProvider()
    if not tree or not tree.FindElementDataByPredicate then return end
    local node = tree:FindElementDataByPredicate(function(entry)
        local _, id = nativeRecipeInfo(entry)
        return id == recipe.recipeID
    end, TreeDataProviderConstants.IncludeCollapsed)
    if not node then return end
    -- The tree view expands this row's ancestors before scrolling to it.
    scrollBox:ScrollToElementData(node)
    return node:GetData().recipeInfo
end

local function cancelCooldownWake()
    local wake = UI.cooldownWake
    if not wake then return end
    UI.cooldownWake = nil
    wake.timer:Cancel()
end

local function serverTime()
    return GetServerTime and GetServerTime() or type(time) == "function" and time() or nil
end

local function recipeCooling(recipe)
    local constraints = recipe and recipe.constraints or {}
    local blockedUntil, now = constraints.cooldownUntil, serverTime()
    local expires = blockedUntil or constraints.cooldownRechargeAt
    local cooling = type(blockedUntil) == "number" and (not now or blockedUntil > now)
    if type(expires) == "number" and now and expires > now and C_Timer and C_Timer.NewTimer then
        local wake = UI.cooldownWake
        if not wake or wake.recipeID ~= recipe.id or wake.expires ~= expires then
            cancelCooldownWake()
            local window = UI.window
            wake = {recipeID = recipe.id, expires = expires}
            UI.cooldownWake = wake
            wake.timer = C_Timer.NewTimer(expires - now + 0.5, function()
                if UI.cooldownWake ~= wake then return end
                UI.cooldownWake = nil
                if UI.window ~= window or not window:IsVisible() or UI.selectedRecipeId ~= wake.recipeID then return end
                local current = serverTime()
                if current and current >= wake.expires then
                    FC.Catalog.Refresh()
                    FC.Queue.InvalidateRecipes(FC.Catalog.Snapshot())
                end
                UI.Refresh()
            end)
        end
    else
        cancelCooldownWake()
    end
    return cooling or constraints.cooldownCharges == 0 or constraints.maxExecutions == 0
end

local function stopCooldownTicker()
    if not UI.cooldownTicker then return end
    UI.cooldownTicker:Cancel()
    UI.cooldownTicker = nil
end

local function updatePlanCooldown(recipe)
    local constraints = recipe and recipe.constraints or {}
    local now = serverTime()
    local expires = constraints.cooldownUntil or constraints.cooldownRechargeAt
    local remaining = expires and now and math.max(0, math.ceil(expires - now)) or 0
    local duration
    if remaining >= 86400 then
        duration = L.planCooldownDays:format(math.floor(remaining / 86400), math.floor(remaining / 3600) % 24)
    elseif remaining >= 3600 then
        duration = L.planCooldownHours:format(math.floor(remaining / 3600))
    elseif remaining > 0 then
        duration = ("%d:%02d"):format(math.floor(remaining / 60), remaining % 60)
    end
    local text, blocked = "", constraints.cooldownCharges == 0 or constraints.maxExecutions == 0
        or constraints.cooldownUntil and (not now or remaining > 0)
    if constraints.cooldownUntil and duration then
        text = L.planCooldownTime:format(duration)
    elseif blocked then
        text = L.planCooldownPending
    elseif constraints.maxCooldownCharges and constraints.cooldownCharges then
        text = L.planCharges:format(constraints.cooldownCharges, constraints.maxCooldownCharges)
        if duration then text = L.planRecharge:format(text, duration) end
    end
    if UI.planCooldown:GetText() ~= text then
        UI.planCooldown:SetText(text)
        UI.planCooldown:SetTextColor(1, blocked and 0.35 or 0.82, blocked and 0.28 or 0.15)
    end
    UI.planCooldown:SetShown(text ~= "")
    UI.planCost:SetPoint("TOPRIGHT", text ~= "" and -139 or 0, 0)
    if remaining > 0 and UI.plan:IsVisible() and C_Timer and C_Timer.NewTicker then
        if not UI.cooldownTicker then
            UI.cooldownTicker = C_Timer.NewTicker(1, function()
                if UI.plan:IsVisible() then updatePlanCooldown(selectedRecipe()) else stopCooldownTicker() end
            end)
        end
    else
        stopCooldownTicker()
    end
end

local function viewFor(id)
    local views = UI.saved.graphs
    local key = tostring(id)
    views[key] = views[key] or {position = {}, collapsed = {}}
    return views[key]
end

local function activeQueueJob(job)
    return job and job.status ~= "complete" and job.status ~= "cancelled" and job.status ~= "replaced"
        and not FC.Queue.IsClearing(job)
end

function UI.GetNetworkSupply(entry)
    local supply = entry and (entry.networkSupply or entry.job and entry.job.networkSupply and entry.job.networkSupply[entry.id])
    return supply and supply.routes and #supply.routes > 0 and supply or nil
end

function UI.WaitingForNetworkSupply(entry)
    local supply = UI.GetNetworkSupply(entry)
    return supply and supply.remaining == 0
end

function UI.OpenNetworkSupply(entry)
    local network = FC.NetworkUI
    if not network or not entry then return false end
    local supply = UI.GetNetworkSupply(entry)
    if network.OpenQueueSupply and network.OpenQueueSupply(entry, supply ~= nil) then
        return true
    end
    return supply and network.OpenItem and network.OpenItem(entry.itemID) or false
end

local function currentTree()
    if UI.job and UI.job.outputKind == "enchant" and UI.enchant and UI.enchant.job == UI.job then
        return UI.enchant.tree
    end
    if UI.job then return UI.job.tree end
    if UI.enchant and UI.enchant.recipe.id == UI.selectedRecipeId then return UI.enchant.tree end
    return UI.preview and UI.preview.tree
end

local function taskFits(node, task)
    if node.taskId == task.taskId then return true end
    for _, craft in ipairs(node.crafts or {}) do
        if craft.taskId == task.taskId then return true end
    end
end

local function graphOutputRecipe(recipe, job)
    if not job then return recipe end
    if not job.rootRecipeId then return end
    for _, task in ipairs(job.tasks or {}) do
        if task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then return task end
    end
end

function UI.GraphCraftPreview(recipe, selected, summary)
    local options = {showOutputRanges = true}
    if not summary or not summary.executions or summary.executions < 1 then return options end
    local graph = FC.Graph
    local forecast = recipe and recipe.outputKind == "item" and recipe or nil
    if selected then
        forecast = {yield = selected.outputMin, yieldMax = selected.possibleOutputMax or selected.outputMax,
            outputProfile = selected.profile}
    end
    local minimum, maximum, unbounded = graph.YieldForecast(forecast)
    local skillScaled = forecast and (forecast.skillScaled or forecast.outputProfile and forecast.outputProfile.skillOutput)
    options.rootOutputCount, options.rootCastAmount = graph.OutputDisplay(minimum, maximum, unbounded,
        skillScaled, summary.executions, summary.output)
    return options
end

function UI.PlanCraftOutput(recipe, plan)
    local modern = FC.CraftOutputModern
    local profile = recipe and recipe.outputProfile
    if not (modern and modern.ResolveChoice and plan and profile and profile.source == "multicraft"
        and recipe.characterKey == FC.state.characterKey and recipe.id == plan.rootRecipeId
        and recipe.outputItemID == plan.rootItemID and isOpenProfession(recipe)) then return end
    if plan.characterKey and plan.characterKey ~= recipe.characterKey
        or plan.build and tostring(plan.build) ~= tostring(FC.state.build) then return end
    local selected
    for _, task in ipairs(plan.tasks or {}) do
        if task.recipeId == recipe.id and task.outputItemID == recipe.outputItemID then
            if selected or task.yield ~= recipe.yield or not task.reagentChoice
                or task.actorKey and task.actorKey ~= recipe.characterKey then return end
            selected = task.reagentChoice.reagents
            if not selected then return end
        end
    end
    if not selected then return end
    profile = modern.ResolveChoice(recipe, nil, nil, selected)
    if profile and profile.outputMin == recipe.yield then
        return {outputMin = profile.outputMin, outputMax = profile.outputMax, profile = profile}
    end
end

local updateRecipeAuctionator

function UI.CraftPurchaseAdvice(node)
    if not node or not node.itemID or not (node.source == "Make" or (node.craftCount or 0) > 0) then return end
    local plan, pricing = UI.job or UI.preview, FC.Pricing
    local summary = plan and plan.summary
    if not (summary and summary.valueKnown ~= false and (summary.optimality == "exact"
        or summary.vendorEstimatedComparison) and pricing.CompareAuctionPurchase) then return end
    local recipe = node == plan.tree and FC.Catalog.Get(plan.rootRecipeId)
    if isSelectedOutputRecipe(recipe) then return end
    local link = recipe and recipe.outputLink
    if not pricing.CanAuctionOutput(node.itemID, link) then return end
    local craftCost = node == plan.tree and summary.fullValue or node.fullValue
    local quantity = node.required
    local context = not UI.job and UI.context
    if context then
        local comparison = pricing.CompareAuctionPurchase(craftCost, node.itemID, quantity, context.quotes,
            context.auctionDepth, context.comparisonLimited or context.auctionDepthIncomplete)
        if comparison and summary.vendorEstimatedComparison then comparison.estimated = true end
        return pricing.BuyInsteadText(comparison)
    end
    local logistics, market = FC.Logistics, FC.MarketAdapter or FC.AuctionatorAdapter
    if not (market and market.QuoteItems and quantity and quantity > 0 and craftCost and UI.job) then return end
    local observed, hasDepth
    if logistics.GetObservedAuctionPrice then observed, hasDepth = logistics.GetObservedAuctionPrice(node.itemID, quantity) end
    if observed or hasDepth then
        return observed and observed.complete and pricing.BuyInsteadText(
            pricing.CompareCraftPurchase(craftCost, observed.totalCopper, quantity, summary.vendorEstimatedComparison))
    end
    local settings = logistics.GetSettings()
    local links = link and {[node.itemID] = link}
    local quotes = market.QuoteItems({node.itemID}, links, settings.provider, settings.allowFallback)
    local comparison = pricing.CompareAuctionPurchase(craftCost, node.itemID, quantity, quotes)
    if comparison and summary.vendorEstimatedComparison then comparison.estimated = true end
    return pricing.BuyInsteadText(comparison)
end

local function quantityFrom(field)
    local count = tonumber(field:GetText())
    return count and count == math.floor(count) and count >= 1 and count <= MAX_CRAFT_QUANTITY and count or nil
end

local function enteredQuantity()
    return quantityFrom(UI.quantity)
end

local function canAcceptPreview()
    if UI.auctionPriceScan or UI.pendingQuantity or UI.pendingDraft then return false end
    local plan = not UI.job and UI.preview
    return plan and (#(plan.tasks or {}) + #(plan.requirements or {}) + #(plan.allocations or {})) > 0
        and (plan.status == "ready" or plan.status == "sourcing") or false
end

local function canQueueSelection(recipe)
    if UI.job or UI.auctionPriceScan then return false end
    if UI.pendingQuantity or UI.pendingDraft or UI.recipeSelectionPending then
        return recipe and recipe.learned == true and not recipe.blocker and enteredQuantity() ~= nil
    end
    return canAcceptPreview()
end

function UI.CloseEnchantTargetPicker()
    if FC.Enchanting and FC.Enchanting.CloseNativeTargetPicker then FC.Enchanting.CloseNativeTargetPicker() end
    UI.enchantPickerRecipe = nil
end

function UI.HasFixedGemOutput(recipe)
    local output = FC.CraftOutput
    local profile = recipe and recipe.outputProfile
    return profile and profile.source == "gem-perfection" and output and output.GetGuaranteedVariableRecipeOutput
        and output.GetGuaranteedVariableRecipeOutput(recipe) ~= nil
end

function UI.GetVariableOutputText(recipe)
    local output, catalog = FC.CraftOutput, FC.Catalog
    if not recipe or recipe.learned ~= true or not output or not output.GetVariableOutput then return end
    if catalog.IsForeignSession and catalog.IsForeignSession() then return end
    if UI.HasFixedGemOutput(recipe) then return end
    local native = FC.CraftOutputNative
    local profile = native and native.GetSelectedVariableOutput and native.GetSelectedVariableOutput(recipe.recipeID)
    profile = profile or output.GetVariableOutput(recipe)
    if not profile then return end
    local details, primary = output.VariableOutputText(profile)
    local observed = output.VariableObservationsText and output.VariableObservationsText(profile.recipeID)
    return details and observed and details .. "\n\n" .. observed or details or observed,
        profile.kind == "location" and not profile.itemID and L.craftOutputLocationCompact or primary
end

function UI.GetClassicFixedOutputText(recipe)
    local graph, output, catalog = FC.Graph, FC.CraftOutput, FC.Catalog
    if not (recipe and recipe.learned == true and recipe.outputKind == "item" and recipe.outputItemID)
        or catalog.IsForeignSession and catalog.IsForeignSession()
        or recipe.characterKey and recipe.characterKey ~= FC.state.characterKey
        or recipe.build and tostring(recipe.build) ~= tostring(FC.state.build) then return end
    local minimum, maximum, unbounded, maximumBeforeBonus = graph.YieldForecast(recipe)
    if not minimum then return end
    local range = graph.PossibleAmount(minimum, maximum, unbounded)
    local summary = L.classicOutputPerCraft .. "  " .. (range or minimum)
    local details = {summary}
    local function append(text)
        if text then details[#details + 1] = text end
    end
    append(graph.YieldRangeText(minimum, nil, nil, maximumBeforeBonus))
    if output then
        local profile = recipe.outputProfile
        append(output.SpecializationText and output.SpecializationText(profile))
        append(output.BonusText and output.BonusText(profile, true))
        if output.ObservationText and recipe.id then
            local receipt = catalog.GetLastCraftOutput and catalog.GetLastCraftOutput(recipe.id, recipe.outputItemID)
            local readBatch = catalog.GetLastClassicNativeCraftBatch or catalog.GetLastNativeCraftBatch
            local batch = readBatch and readBatch(recipe.id, recipe.outputItemID)
            append(output.ObservationText(receipt, batch))
        end
    end
    local visibleSummary = (range or minimum > 1 or maximumBeforeBonus) and summary or nil
    return table.concat(details, "\n"), visibleSummary
end

function UI.GetSalvageOutputText(recipe)
    local output, native = FC.CraftOutput, FC.CraftOutputNative
    if not recipe or recipe.learned ~= true or recipe.outputKind ~= "special" or not recipe.recipeID or not output then return end
    local profile = native and native.GetSelectedSalvageOutput and native.GetSelectedSalvageOutput(recipe.recipeID)
    local text = profile and profile.recipeID == recipe.recipeID and output.SalvagePreviewText(profile)
    if not text then return recipe.targetedSalvage and L.craftOutputSelectSalvage or nil end
    local lookup = FC.Catalog.GetLastSalvageOutput
    local observed = lookup and output.SalvageText(lookup(profile.recipeID, profile.inputItemID))
    return observed and text .. "\n\n" .. observed or text
end

function UI.GetClassicNativeAction(recipe)
    if not (UI.classicNative and UI.classicNative == _G.TradeSkillFrame and recipe and recipe.legacy
        and not recipe.legacyCraft) then return end
    if recipe.nativeRuneforge then return FC.Clients.RuneforgeClassic, FC.Clients.ClassicRuneforgeReady end
    local output = FC.CraftOutput
    if output and output.IsVariableRecipe and output.IsVariableRecipe(recipe) and not UI.HasFixedGemOutput(recipe) then
        return FC.Clients.CraftClassicVariable, FC.Clients.ClassicVariableCraftReady
    end
end

local function inspect(quantityOnly)
    UI.saved.queueJobId = activeQueueJob(UI.job) and UI.job.id or false
    if UI.classicDetails and UI.classicDetails:IsVisible() then
        UI.RenderClassicDetails()
        return
    end
    local root = currentTree()
    local view = viewFor(UI.job and ("job-" .. UI.job.id) or UI.selectedRecipeId or "")
    local nextID, requirementRecipe
    if UI.job then
        local job, task = FC.Queue.NextTask(UI.professionID, UI.job)
        if job == UI.job then
            nextID = task.taskId
            requirementRecipe = FC.Catalog.Get(task.recipeId)
        end
        if UI.step and UI.step.status == "pending" then requirementRecipe = FC.Catalog.Get(UI.step.recipeId) end
    elseif UI.preview and UI.preview.status ~= "blocked" then
        for _, task in ipairs(UI.preview.tasks or {}) do
            if #(task.dependencies or {}) == 0 and not next(task.sourcingRequirements or {}) then
                nextID = task.taskId
                break
            end
        end
    end
    local context = not UI.job and UI.context
    if not quantityOnly then updateRecipeAuctionator() end
    local recipe = selectedRecipe()
    local selectedOutput = not UI.job and UI.preview and FC.Catalog.Get(UI.preview.rootRecipeId)
    if recipe and isSelectedOutputRecipe(selectedOutput) and selectedOutput.recipeID == recipe.recipeID then
        recipe = selectedOutput
    end
    local variableOutputText = not UI.job and (UI.GetVariableOutputText(recipe) or UI.GetSalvageOutputText(recipe))
    local nativeAction, nativeReady
    if not UI.job then nativeAction, nativeReady = UI.GetClassicNativeAction(recipe) end
    local nativeHint = nativeAction and (recipe.nativeRuneforge and L.classicRuneforgeActionHint or L.classicNativeActionHint)
    local enchanting = UI.enchant and UI.enchant.recipe == recipe and UI.enchant.job == UI.job
    if UI.enchantPickerRecipe and (not enchanting or UI.enchantPickerRecipe ~= recipe.id) then
        UI.CloseEnchantTargetPicker()
    end
    if not UI.job then requirementRecipe = recipe end
    local graphRecipeID = root and (root.recipeId or root.recipeID) or UI.job and UI.job.rootRecipeId or recipe and recipe.id
    local nameQueueRecipe = UI.classicDock and UI.job and requirementRecipe and requirementRecipe.id ~= graphRecipeID
    trackCraftRequirement(requirementRecipe, nameQueueRecipe)
    local outputRecipe = graphOutputRecipe(recipe, UI.job)
    if not quantityOnly then updateRecipeSkill(recipe) end
    local summary = UI.job and UI.job.summary or UI.preview and UI.preview.summary
    local exactOutput, nativeSale
    local native = FC.CraftOutputNative
    if not root and not UI.job and not UI.pendingDraft and recipe and recipe.outputKind == "item"
        and recipe.completeness ~= "complete" and native and native.GetSelectedOutput then
        local snapshot = native.GetSelectedOutput(recipe.recipeID)
        if snapshot and snapshot.recipeID == recipe.recipeID then
            local projected, sale, materials = FC.Pricing.GetSelectedCraftProjection(snapshot)
            if projected then
                exactOutput, summary, nativeSale = snapshot, projected, sale
                root = {itemID = snapshot.itemID, itemLink = snapshot.hyperlink, recipeId = recipe.id, nativePreview = true,
                    craftingQuality = snapshot.craftingQuality, recipeLevel = snapshot.recipeLevel, outputProfile = snapshot.profile,
                    leveledQuality = snapshot.hasLeveledQualities and snapshot or nil,
                    concentrationCost = snapshot.concentrationCost, children = materials}
            end
        end
    end
    local covered = root and root.source == "Covered"
    local outputAmount = not enchanting and FC.Graph.OutputAmount(nil, summary)
    if outputAmount and UI.job and UI.job.status == "complete" then
        outputAmount = "0"
    elseif outputAmount and activeQueueJob(UI.job) then
        local recovery = UI.carriedRecoveryJob == UI.job and UI.carriedRecovery
        local produced = outputRecipe and FC.Queue.VisibleCompletedExecutions(outputRecipe) > 0
        if recovery or produced then
            local remaining = FC.Queue.VisibleOutstandingOutput(UI.job) - (recovery and recovery.quantity or 0)
            outputAmount = tostring(math.max(0, remaining))
        end
    end
    local displayBasis
    if FC.Pricing.ProjectDisplayBasis and FC.Logistics and FC.Logistics.GetSettings then
        local actor = UI.job and UI.job.characterKey or UI.preview and UI.preview.goal and
            (UI.preview.goal.actorKey or UI.preview.goal.characterKey) or FC.state.characterKey
        local settings = FC.Logistics.GetSettings()
        if UI.job and settings.displayCostBasis == "cash" then
            root, summary, displayBasis = FC.Pricing.ProjectAcceptedBasis(UI.job, settings)
        else
            root, summary, displayBasis = FC.Pricing.ProjectDisplayBasis(root, summary, settings, actor)
        end
    end
    local craftTotal = summary and summary.valueKnown ~= false and summary.fullValue or nil
    local cost = summary and totalAndUnit(craftTotal, displayBasis ~= "cash" and FC.Pricing.OutputUnitCost(summary) or nil)
    local outputDefinition = UI.job and FC.Catalog.Get(UI.job.rootRecipeId) or recipe
    local acceptedSale = UI.job and UI.job.projection and UI.job.projection.saleAssumptions
    local saleLink = acceptedSale and acceptedSale.itemLink
        or root and (root.itemLink or outputDefinition and outputDefinition.outputItemID == root.itemID and outputDefinition.outputLink)
    local canSell = not enchanting and root and (not exactOutput or exactOutput.qualityGuaranteed)
        and FC.Pricing.CanAuctionOutput(root.itemID, saleLink or nil)
    local sale
    if canSell then
        if exactOutput then sale = nativeSale
        else sale = context and context.projection or UI.job and FC.Pricing.AcceptedJobProjection(UI.job) end
    end
    if displayBasis then sale = FC.Pricing.ProjectDisplaySale(sale, craftTotal, displayBasis) end
    local saleQuantity = sale and sale.saleAssumptions and sale.saleAssumptions.quantity
    local prices
    if outputAmount then
        local costLabel = displayBasis == "cash" and L.displayCostBasis.cashCaption or L.outputCost
        prices = {
            cost = costLabel:format(cost),
            compactCost = costLabel:format(amount(craftTotal)),
        }
        if canSell then
            local saleTotal = sale and sale.estimatedGrossSaleProceeds
            local price = totalAndUnit(saleTotal, sale and sale.estimatedGrossSaleUnitPrice)
            local compactPrice = amount(saleTotal)
            local differentQuantity = saleQuantity and saleQuantity ~= summary.output
            prices.auction = differentQuantity and L.outputAuctionQuantity:format(saleQuantity, price) or L.outputAuction:format(price)
            prices.compactAuction = differentQuantity and L.outputAuctionQuantity:format(saleQuantity, compactPrice)
                or L.outputAuction:format(compactPrice)
        end
    end
    local path = UI.nodePath or FC.Graph.RootPath(root)
    local networkSupply = not UI.job and UI.preview and UI.preview.networkSupply
    local plannedOutput = not UI.job and root and not exactOutput and UI.PlanCraftOutput(recipe, UI.preview) or nil
    UI.previewOutputProfile = plannedOutput and plannedOutput.profile
    local graphPreview
    if UI.job and root and not enchanting then
        local _, _, remainingCraftAmount, _, _, range, perCast = UI.QueueTooltipOutput({job = UI.job})
        graphPreview = {showOutputRanges = true, rootOutputCount = range or remainingCraftAmount, rootCastAmount = perCast,
            craftTasks = FC.Graph.QueueCraftTasks(UI.job)}
    elseif not UI.job then
        graphPreview = UI.GraphCraftPreview(outputRecipe, exactOutput or plannedOutput, summary)
    end
    local previewActor = not UI.job and (UI.preview and UI.preview.goal and UI.preview.goal.actorKey
        or outputRecipe and outputRecipe.characterKey)
    if previewActor then
        graphPreview = graphPreview or {}
        graphPreview.stockActorKey = previewActor
    end
    local node = UI.graph:Render(root, view.position, view.collapsed, path, nextID, UI.job, outputAmount, prices,
        networkSupply, graphPreview)
    UI.nodePath = node and node.path
    UI.RefreshQueueTooltip()
    UI.emptyPlan:SetShown(root == nil)
    local emptyText = not UI.job and UI.pendingDraft and L.calculatingPlan or UI.message or L.pickRecipe
    if nativeHint then
        emptyText = variableOutputText and variableOutputText .. "\n\n" .. nativeHint or nativeHint
    elseif variableOutputText then
        emptyText = variableOutputText .. "\n\n" .. L.catalog.nativeOnly
    elseif not root and not UI.job and not UI.pendingDraft and UI.nativeCraftingFrame and recipe
        and recipe.learned == true and recipe.outputKind == "item" and recipe.completeness ~= "complete"
        and (not recipe.characterKey or recipe.characterKey == FC.state.characterKey)
        and (not recipe.build or tostring(recipe.build) == tostring(FC.state.build)) and isNativeRecipeSelected(recipe) then
        local graph, output = FC.Graph, FC.CraftOutput
        local minimum, maximum, unbounded, maximumBeforeBonus = graph.YieldForecast(recipe)
        local count = graph.PossibleAmount(minimum, maximum, unbounded) or minimum
        if count then
            emptyText = L.classicOutputPerCraft .. " " .. count .. "\n" .. (recipe.blocker or L.catalog.nativeOnly)
            local beforeBonus = graph.YieldRangeText(minimum, nil, nil, maximumBeforeBonus)
            if beforeBonus then emptyText = emptyText .. "\n" .. beforeBonus end
            local bonus = output and output.BonusText and output.BonusText(recipe.outputProfile, true)
            if bonus then emptyText = emptyText .. "\n" .. bonus end
        end
    end
    UI.emptyPlan:SetText(emptyText)
    local cooling = recipeCooling(recipe)
    local canCraft = not nativeAction and recipe and recipe.learned == true and recipe.completeness == "complete"
        and recipe.outputKind ~= "enchant"
        and isNativeRecipeSelected(recipe) and not cooling
        and not (FC.Execution.IsBusy and FC.Execution.IsBusy())
    local canUseNative, nativeLabel
    if nativeAction and UI.nativeRecipeId == recipe.id and GetTradeSkillSelectionIndex then
        local index = GetTradeSkillSelectionIndex()
        if FC.Catalog.MatchLegacyLive(recipe, index) then
            local _, verb = FC.Clients.ReadClassicTradeSkillAvailability(index)
            if not (issecretvalue and issecretvalue(verb)) and type(verb) == "string" and verb ~= "" then nativeLabel = verb end
            canUseNative = not UI.craftRequirement and not UI.craftRequirementUnverified and nativeReady(recipe, index)
        end
    end
    UI.quantity:SetShown(not nativeAction and not variableOutputText)
    UI.quantityType:SetShown(not nativeAction and not variableOutputText)
    UI.amountSteps:SetShown(not nativeAction and not enchanting and not variableOutputText)
    UI.queuePlan:SetShown(not nativeAction)
    local continuation = UI.ReadyCraftChain()
    local variableYield = UI.OrderHasVariableYield(recipe, UI.job or UI.preview)
    local quantityLabel = enchanting and L.enchanting.applications
        or UI.saved.quantityMode == "Crafts" and (variableYield and L.orderCasts or L.craftCount)
        or (variableYield and L.orderItems or L.itemCount)
    UI.quantityType:SetEnabled(not enchanting)
    if UI.quantityType:GetText() ~= quantityLabel then UI.quantityType:SetText(quantityLabel) end
    local action = continuation and L.orderContinueCraft or nativeLabel or enchanting and L.enchanting.apply or L.craft
    if UI.craftOne:GetText() ~= action then UI.craftOne:SetText(action) end
    if UI.enchantTargetButton then
        local LEnchant = L.enchanting
        local trade = UI.enchantTrade
        local findTrade = not UI.job and trade
        UI.enchantTargetButton:SetShown(not not enchanting)
        if enchanting then
            UI.enchantTargetButton:SetEnabled(not FC.Enchanting.IsApplying())
            local target = UI.enchantTarget
            local caption = target and FC.Enchanting.TargetLabel(target) or LEnchant.chooseTarget
            local icon = target and target.icon
            if type(icon) == "number" or type(icon) == "string" then
                caption = ("|T%s:14:14|t %s"):format(icon, caption)
            end
            if UI.enchantTargetButton:GetText() ~= caption then UI.enchantTargetButton:SetText(caption) end
        end
        UI.enchantTradeButton:SetShown(not not findTrade)
    end
    UI.craftAll:SetShown(not nativeAction and not enchanting)
    UI.queueAll:SetShown(not nativeAction and not enchanting and not (not UI.job and UI.enchantTrade))
    local canEnchant = enchanting and UI.enchant.ready and not cooling
        and not FC.Enchanting.IsApplying()
        and not (InCombatLockdown and InCombatLockdown()) and not (FC.Execution.IsBusy and FC.Execution.IsBusy())
    UI.craftOne:SetEnabled(not not (continuation or canUseNative or canEnchant or canCraft and FC.Execution.CreateSelected))
    UI.craftAll:SetEnabled(not not (continuation or canCraft and FC.Execution.CraftSelected))
    UI.queueAll:SetEnabled(not not (canCraft and FC.Execution.QueueAllSelected))
    UI.queuePlan:SetEnabled(not not (not nativeAction and (enchanting and recipe.learned and not recipe.blocker
        and FC.Logistics.AcceptEnchant or not enchanting and canQueueSelection(recipe))))
    local demandId = UI.job and UI.job.goal and UI.job.goal.demandId or UI.demandId
    local demand = FC.Logistics.GetDemand(demandId)
    UI.planSummary = exactOutput and L.craftOutputNativeSetup
        or summary and L.plannedActions:format(summary.requested or 0, summary.executions or 0,
        summary.output or 0, summary.surplus or 0) or (recipe and recipe.blocker or "")
    if demand then UI.planSummary = L.restockSummary:format(demand.ready, demand.target, demand.covered, demand.uncovered) end
    if summary and UI.OrderHasVariableYield(recipe, UI.job or UI.preview) then
        local minimum = UI.OrderBonusPolicy(recipe, UI.job) == "minimum"
        UI.planSummary = UI.planSummary .. "\n" .. L.variableYieldPlan .. "\n"
            .. (minimum and L.orderKeepMinimumHint or L.orderUseBonusHint)
    end
    local profit = sale and sale.estimatedProfit
    local profitText = profit and FC.Pricing.FormatProfit(profit)
    local percent = sale and FC.Pricing.FormatProfitPercent(sale.profitOnCostPercent)
    local percentText = percent and L.planProfitRate:format(percent) or ""
    local netSale = sale and sale.estimatedNetSaleProceeds
    UI.planCostDetail = summary and (displayBasis == "cash"
        and L.displayCostBasis.cashCaption:format(amount(summary.additionalCash))
        or L.planCost:format(cost, amount(summary.additionalCash)))
    UI.planObjective = summary and summary.objective
    UI.planPrice, UI.planPriceUnknown = itemPriceEvidence(context, root and root.itemID)
    if UI.job then UI.planPrice = sale and sale.saleAssumptions end
    UI.planProfitDetail = profitText and L.planProfitNet:format(profitText, percentText)
    if UI.job then
        UI.planExpectedDetail = FC.Pricing.AcceptedExpectedOutputText(UI.job, not not canSell, craftTotal, displayBasis)
    else
        local forecast = nativeSale or context and context.projection
        forecast = FC.Pricing.ProjectDisplaySale(forecast, craftTotal, displayBasis)
        UI.planExpectedDetail = FC.Pricing.ExpectedOutputText(forecast, not not canSell)
    end
    UI.planSaleDetail = netSale and (saleQuantity and L.planSaleQuantity:format(saleQuantity, amount(netSale))
        or L.planSale:format(amount(netSale)))
    UI.planSurplusDetail = saleQuantity and summary and summary.output > saleQuantity
        and L.planSurplusValue:format(summary.output - saleQuantity)
    local costLabel = displayBasis == "cash" and L.displayCostBasis.cashCaption
        or enchanting and L.enchanting.cost or L.planToCraft
    UI.planCost:SetText(covered and L.alreadyCovered or cost and costLabel:format(cost) or "")
    UI.planProfit:SetText(canSell and displayBasis ~= "cash" and not covered and summary
        and L.planProfitCompact:format(profitText or L.unknown, percentText) or "")
    updatePlanCooldown(recipe)
end

local function buildArgs()
    local count = enteredQuantity()
    if not count then return nil, L.quantityError end
    local selected = selectedRecipe()
    if not selected then return nil, L.pickRecipe end
    local recipe = planningRecipe(selected)
    if not recipe then return nil, selected.qualityID and L.catalog.qualityVariant or L.catalog.levelVariant end
    if recipe.outputKind == "enchant" then
        return {recipeId = recipe.id, quantity = count, intent = "additional",
            reagentChoice = UI.enchant and UI.enchant.recipe == recipe and UI.enchant.choice or nil,
            inspectUnavailable = true, deferRecipeRequirements = true}
    end
    local intent = UI.saved.intent
    local disposition = UI.GetOutputDisposition(selected, UI.replaces)
    if isSelectedOutputRecipe(recipe) and (intent and intent ~= "additional" and intent ~= "stockUpTo"
        or disposition == "deliver") then
        return nil, recipe.qualityID and L.catalog.qualityAdditional or L.catalog.levelAdditional
    end
    UI.saved.quantity = count
    local requestedCasts
    if UI.saved.quantityMode == "Crafts" and disposition ~= "deliver" then
        if not recipe.yield or recipe.yield < 1 then return nil, L.yieldUnknown end
        requestedCasts = count
        count, intent = count * recipe.yield, "additional"
    end
    if disposition == "deliver" then intent = "delivery" end
    return {recipeId = intent ~= "delivery" and recipe.id or nil, itemID = recipe.outputItemID,
        quantity = count, requestedCasts = requestedCasts, bonusPolicy = UI.OrderBonusPolicy(selected),
        intent = intent, outputDisposition = disposition, replaces = UI.replaces, inspectUnavailable = true,
        deferRecipeRequirements = true,
        choices = UI.saved.choices[tostring(selected.id)]}
end

function UI.PreviewOutput(args, catalog)
    local plan, context = FC.Logistics.Preview(args, catalog)
    local intent = args.outputDisposition
    if plan and (intent == "keep" or intent == "sell" or intent == "deliver") then
        -- Browse previews can be returned from the ordinary recipe cache.
        -- Keep the cached plan free of any per-recipe output selection.
        local tagged, goal = {}, {}
        for key, value in pairs(plan) do tagged[key] = value end
        for key, value in pairs(plan.goal) do goal[key] = value end
        goal.outputDisposition = intent
        tagged.goal = goal
        tagged.revision = tostring(plan.revision) .. "/output:" .. intent
        return tagged, context
    end
    return plan, context
end

function UI.ShowEnchantPlan(plan)
    if not (UI.enchant and plan and plan.summary and plan.tree and plan.outputKind == "enchant") then return end
    local tree = {}
    for key, value in pairs(plan.tree) do tree[key] = value end
    tree.recipeID = UI.enchant.recipe.id
    tree.targetLabel = UI.enchantTarget and FC.Enchanting.TargetLabel(UI.enchantTarget)
    tree.applicationCount = UI.job and FC.Queue.VisibleOutstandingOutput(UI.job) or plan.summary.requested
    if not UI.job then
        local stock = {}
        for _, material in ipairs(UI.enchant.stock) do stock[material.itemID] = material end
        tree.children = {}
        for index, reagent in ipairs(plan.tree.children or {}) do
            local material = stock[reagent.itemID]
            if material then
                local row = {}
                for key, value in pairs(reagent) do row[key] = value end
                row.materialCount = (material.have or "?") .. "/" .. (material.quantity * plan.summary.requested)
                reagent = row
            end
            tree.children[index] = reagent
        end
    end
    UI.enchant.tree = tree
end

function UI.UpdateEnchantPreview()
    local recipe = selectedRecipe()
    local enchanting = FC.Enchanting
    local trade = enchanting and enchanting.CurrentTradeTarget()
    UI.enchantTrade = trade and FC.Clients.IsEnchantingOpen and FC.Clients.IsEnchantingOpen() and trade or nil
    if UI.ignoredEnchantTrade and not FC.Clients.SameEnchantTarget(UI.ignoredEnchantTrade, UI.enchantTrade) then
        UI.ignoredEnchantTrade = nil
    end
    if recipe and recipe.outputKind == "enchant" and enchanting and enchanting.Preview
        and (not UI.job or UI.job.outputKind == "enchant") then
        local target = UI.selectedEnchantTarget
        if target and FC.Clients.ReadEnchantTarget
            and not FC.Clients.SameEnchantTarget(target, FC.Clients.ReadEnchantTarget(target)) then
            target, UI.selectedEnchantTarget = nil, nil
        end
        if not target or not enchanting.MatchesTarget(recipe, target) then
            target = not UI.ignoredEnchantTrade and enchanting.MatchesTarget(recipe, UI.enchantTrade)
                and UI.enchantTrade or nil
        end
        if not UI.enchant or UI.enchant.recipe.id ~= recipe.id or target ~= UI.enchantTarget
            and not FC.Clients.SameEnchantTarget(target, UI.enchantTarget) then
            UI.enchantFeedback = nil
        end
        UI.enchantTarget = target
        UI.enchant = enchanting.Preview(recipe, target, UI.job, enteredQuantity())
        if UI.enchant then
            UI.enchant.job = UI.job
            local previous = UI.previewRecipeId == recipe.id and UI.preview
            UI.ShowEnchantPlan(UI.job or previous and previous.summary and previous.summary.requested == enteredQuantity()
                and previous)
            local message = UI.enchantFeedback or (not UI.enchant.ready and L.enchanting.missingReagents)
                or (not target and L.enchanting.pickAfterClick)
            notify(message)
            return true
        end
    end
    UI.enchant, UI.enchantTarget, UI.enchantFeedback = nil, nil, nil
end

local function preview(sliced, onComplete, quantityEdit)
    local id = UI.selectedRecipeId
    local enchanting = UI.UpdateEnchantPreview()
    local function showPreview(plan, context)
        UI.preview, UI.context, UI.previewRecipeId = plan, plan and context or nil, plan and id or nil
        if enchanting then
            UI.ShowEnchantPlan(plan)
            if not plan and not UI.enchantFeedback and not UI.message then notify(context) end
            return
        end
        if not plan then notify(context); return end
        local summary = plan.summary or {}
        if plan.blocker then notify(plan.blocker)
        elseif #(plan.tasks or {}) + #(plan.requirements or {}) + #(plan.allocations or {}) == 0 then notify(L.covered)
        elseif plan.craftRequirement then notify()
        elseif plan.status == "sourcing" then notify(L.sourcing)
        elseif summary.searchBounded or (plan.diagnostics and plan.diagnostics.bounded) then notify(L.bounded)
        elseif summary.optimality and summary.optimality ~= "exact" then notify(L.incompletePrices)
        else notify(L.ready) end
    end
    local args, reason = buildArgs()
    if not args then showPreview(nil, reason); return end
    local displayed = UI.preview and UI.preview.goal
    if not (sliced and id == UI.previewRecipeId and displayed and UI.preview.rootRecipeId == args.recipeId
        and (quantityEdit or displayed.quantity == args.quantity)
        and displayed.intent == args.intent and displayed.outputDisposition == args.outputDisposition
        and displayed.requestedCasts == args.requestedCasts and displayed.bonusPolicy == args.bonusPolicy) then
        UI.preview, UI.context, UI.previewRecipeId = nil, nil, nil
    end
    args.browse = true
    if not (sliced and C_Timer and C_Timer.After and coroutine) then
        showPreview(UI.PreviewOutput(args, UI.catalog))
        return
    end
    args.pauseSearch = coroutine.yield
    local catalog = UI.catalog
    local draft = {id = id, quantityEdit = quantityEdit,
        worker = coroutine.create(function() return UI.PreviewOutput(args, catalog) end)}
    UI.pendingDraft = draft
    local deferred
    local function advance()
        if UI.pendingDraft ~= draft then return end
        if UI.job or UI.selectedRecipeId ~= id or not UI.window:IsVisible() then
            UI.pendingDraft, UI.recipeSelectionPending = nil, nil
            paintStatus()
            return
        end
        local ok, plan, context = coroutine.resume(draft.worker)
        local failure
        if not ok then
            args.pauseSearch = nil
            ok, plan, context = pcall(UI.PreviewOutput, args, FC.Catalog.Snapshot())
            if not ok then failure, plan, context = plan, nil, L.previewFailed end
        end
        -- Catalog or inventory callbacks can have scheduled work during a native observation.
        if UI.pendingDraft ~= draft then return end
        if coroutine.status(draft.worker) == "dead" then
            UI.pendingDraft, UI.recipeSelectionPending = nil, nil
            showPreview(plan, context)
            if deferred then onComplete() end
            if draft.refresh and UI.selectedRecipeId == id and not UI.job then UI.Schedule() end
            if failure and geterrorhandler then geterrorhandler()(failure) end
        else
            if not deferred then paintStatus() end
            deferred, UI.recipeSelectionPending = true, true
            C_Timer.After(0, advance)
        end
    end
    advance()
end

local function clearDraft(keepPreview)
    UI.job, UI.requirement, UI.step = nil, nil, nil
    UI.demandId = nil
    UI.pendingDraft = nil
    if not keepPreview then UI.preview, UI.context, UI.previewRecipeId = nil, nil, nil end
end

local function scheduleRecipePreview()
    UI.saved.queueJobId = false
    UI.recipeSelectionPending = true
    UI.Schedule(nil, true)
end

local function changePreview()
    clearDraft()
    UI.Refresh()
end

local function refreshQuantity(deferred)
    local request = UI.pendingRefresh
    if request or UI.recipeSelectionPending and not UI.pendingDraft then
        UI.Refresh(false, request and request.selectionOnly, deferred)
    else
        UI.Refresh(false, true, deferred, true)
    end
end

function UI.IsQuantityPreviewPending()
    return UI.pendingQuantity or UI.pendingDraft and UI.pendingDraft.quantityEdit
end

function UI.OnQuantityChanged(defer)
    local count = enteredQuantity()
    if not UI.IsQuantityPreviewPending() and not UI.job and UI.previewRecipeId == UI.selectedRecipeId
        and UI.preview and count and count == UI.saved.quantity then return end
    local refreshPending = UI.pendingDraft and UI.pendingDraft.refresh
    if UI.pendingDraft then UI.recipeSelectionPending = nil end
    UI.pendingDraft = nil
    if UI.enchant and UI.enchant.recipe.id == UI.selectedRecipeId then
        UI.saved.quantity = count or UI.saved.quantity
    else
        clearDraft(not UI.job and UI.previewRecipeId == UI.selectedRecipeId)
    end
    if refreshPending then UI.Schedule() end
    if not (defer == true and C_Timer and C_Timer.After) then refreshQuantity(); return end
    if UI.pendingQuantity then return end
    local request = {}
    UI.pendingQuantity = request
    paintStatus()
    UI.queuePlan:SetEnabled(not not canQueueSelection(selectedRecipe()))
    C_Timer.After(0.10, function()
        if UI.pendingQuantity == request then refreshQuantity(true) end
    end)
end

local function draftRemaining(job)
    local editable, reason = FC.Queue.CanReplace(job)
    if not editable then notify(reason and L[reason] or L.offerChanged); return false end
    UI.replaces, UI.selectedRecipeId = job, job.rootRecipeId
    UI.replacementBonusPolicy = job.goal and job.goal.bonusPolicy
    local casts
    if job.goal and job.goal.requestedCasts then
        casts = 0
        for _, task in ipairs(job.tasks or {}) do
            if task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then
                casts = casts + math.max(0, task.executions - (task.completedExecutions or 0))
            end
        end
    end
    UI.saved.intent, UI.saved.quantityMode = "additional", casts and "Crafts" or "Items"
    UI.quantityType:SetText(casts and L.orderCasts or L.itemCount)
    UI.quantity:SetText(tostring(math.max(1, casts or FC.Queue.OutstandingOutput(job, true))))
    changePreview()
    notify(L.reviseHint)
    return true
end

selectRecipe = function(id, nativeAlreadySelected)
    if not id then return end
    UI.trackedClassicRequest, UI.classicSelectionRestore = nil, nil
    if UI.menu then UI.menu:Hide() end
    if UI.classicNative and UI.selectedRecipeId ~= id then UI.classicRequirementContext = nil end
    UI.selectedRecipeId, UI.nodePath, UI.pendingNativeRecipeID = id, nil, nil
    UI.replaces = nil
    local recipe = selectedRecipe()
    if UI.craftPreferences then FC.NetworkCraftControls.RefreshInline(UI.craftPreferences) end
    if recipe and tostring(recipe.professionId) == tostring(UI.professionID) then preferences().recipeId = id end
    -- Native SelectRecipe can synchronously echo this selection.
    clearDraft()
    if not nativeAlreadySelected then selectNativeRecipe(recipe) end
    scheduleRecipePreview()
end

local function listScroll(amount, absolute)
    local current = UI.classicScrollOffset or 0
    local offset = absolute and amount or current + amount
    offset = math.max(0, math.min(offset, UI.classicScrollLimit or 0))
    if offset == current then return end
    preferences().scroll = offset
    UI.RenderRecipes()
end

local showRecipeMenu
local CLASSIC_DETAILS_ROW_HEIGHT, CLASSIC_RECIPE_TOP = 20, 34
local CLASSIC_RECIPE_GUTTER, CLASSIC_RECIPE_VALUE_RIGHT = 21, 25
local CLASSIC_SKILL_UP_COLORS = {{1, 0.53, 0.25}, {0.96, 0.79, 0.29}, {0.43, 0.84, 0.46}}

local function classicRecipeHeight(record, recipeHeight)
    if not record.header then return recipeHeight end
    return record.depth > 0 and 20 or 21
end

local function classicRecipeGap(record)
    return record.header and record.depth == 0 and 7 or 0
end

local function classicRecipeOffset(rows, last, capacity, recipeHeight)
    if last < 1 then return 0 end
    local height = classicRecipeHeight(rows[last], recipeHeight)
    for index = last - 1, 1, -1 do
        height = height + classicRecipeGap(rows[index + 1]) + classicRecipeHeight(rows[index], recipeHeight)
        if height > capacity then return index end
    end
    return 0
end

local function paintClassicRecipeValue(row, record)
    local value
    if record.money then value = amount(record.money)
    elseif record.badge then value = record.badge
    elseif UI.classicProfit then
        local prices, id = UI.classicProfit, record.recipe.id
        local quote = prices.entries[id] or prices.previous and prices.previous[id]
        value = quote and quote.text
    end
    local field = row.value
    if field:GetText() ~= (value or "") then field:SetText(value or "") end
    local limit = math.min(132, math.max(36, math.floor(UI.listPane:GetWidth() * 0.43)))
    if row.valueLimit ~= limit then
        row.valueLimit = limit
        field:SetWidth(limit)
    end
    local measured = 0
    if value then
        local width = field.GetUnboundedStringWidth and field:GetUnboundedStringWidth() or field:GetStringWidth()
        measured = math.min(limit, math.ceil(width or 0)) + 6
    end
    local inset = -CLASSIC_RECIPE_VALUE_RIGHT - measured
    local count = record.available and record.available > 0 and ("[%d]"):format(record.available)
    local available = row.available
    available:SetShown(not not count)
    if count then
        if available:GetText() ~= count then available:SetText(count) end
        if row.availableInset ~= inset then
            row.availableInset = inset
            available:SetPoint("RIGHT", inset, 0)
        end
        inset = inset - math.ceil(available:GetStringWidth() or 0) - 6
    end
    if row.valueInset ~= inset then
        row.valueInset = inset
        row.caption:SetPoint("RIGHT", inset, 0)
    end
end

local function priceClassicRows()
    local profit, catalog = FC.RecipeProfit, UI.catalog
    if not (profit and catalog and UI.window:IsVisible() and C_Timer and C_Timer.After) then return end
    if preferences().sort == "cost" then return end
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable then return end
    local key = profit.Revision(catalog, status)
    local prices = UI.classicProfit
    if not prices or prices.key ~= key then
        prices = {key = key, entries = {}, previous = prices and prices.entries}
        UI.classicProfit = prices
    end
    if prices.pending then return end
    for _, row in ipairs(UI.recipeRows) do
        local recipe = row:IsShown() and row.record and row.record.recipe
        if recipe and not prices.entries[recipe.id] then
            prices.pending = true
            C_Timer.After(0, function()
                prices.pending = nil
                if UI.classicProfit ~= prices or not UI.window:IsVisible() then return end
                if row:IsShown() and row.record and row.record.recipe == recipe and UI.catalog == catalog then
                    local quote, cost = profit.Quote(recipe, catalog)
                    prices.entries[recipe.id] = cost and not quote.cost and {text = quote.text, cost = cost} or quote
                    paintClassicRecipeValue(row, row.record)
                end
                priceClassicRows()
            end)
            return
        end
    end
end

local function visibleClassicRows(records, pref, expandGroups)
    if pref.sort == "cost" then return records end
    local unsearched = not pref.search or pref.search == ""
    local collapsed = not expandGroups and unsearched and pref.collapsedCategories
    local reveal = pref.subgroupReveal
    if collapsed and reveal and reveal.category == pref.category then
        local filtered = {}
        for key, value in pairs(collapsed) do
            if not reveal.groups[key] then filtered[key] = value end
        end
        collapsed = filtered
    end
    return FC.RecipeList.VisibleRows(records, collapsed or nil,
        unsearched and pref.filter ~= "favorites" and not pref.category and not pref.group)
end

function UI.ClassicRecipeViewKey(pref)
    return table.concat({tostring(UI.professionID), pref.search or "", pref.filter or "", pref.group or "",
        pref.category or "", pref.sort or "", tostring(pref.onlyMakeable == true),
        tostring(pref.onlySkillUp == true), tostring(pref.equipmentSlot or "")}, "\030")
end

function UI.ClassicSelectedRecipeID()
    local root = selectedRecipe()
    local id = UI.step and UI.job and (not root or not isOpenProfession(root)) and UI.step.recipeId or UI.selectedRecipeId
    local aliases = UI.catalog and UI.catalog.classicRecipeAliases
    return aliases and aliases[id] or id
end

function UI.RevealClassicRecipe(id)
    local aliases = UI.catalog and UI.catalog.classicRecipeAliases
    id = aliases and aliases[id] or id
    UI.revealQueuedRecipe = id
    UI.classicRevealRecipe = {id = id, owner = UI.classicNative, viewKey = UI.ClassicRecipeViewKey(preferences())}
    UI.classicVisible = nil
end

function UI.ClassicRevealIsCurrent(pref)
    local reveal = UI.classicRevealRecipe
    return reveal and reveal.owner == UI.classicNative and reveal.id == UI.ClassicSelectedRecipeID()
        and reveal.viewKey == UI.ClassicRecipeViewKey(pref)
end

function UI.ClassicRowsWithSelection(records, pref)
    local rows = visibleClassicRows(records, pref)
    if not UI.ClassicRevealIsCurrent(pref) then return rows end
    local id = UI.classicRevealRecipe.id
    for _, record in ipairs(records) do if record.recipe.id == id then return rows end end
    local recipe = UI.catalog and UI.catalog.recipesById[id]
    if not (recipe and recipe.learned and tostring(recipe.professionId) == tostring(UI.professionID)) then return rows end
    local meta = recipeMetadata(id)
    local counts = FC.Catalog.GetClassicAvailability and FC.Catalog.GetClassicAvailability(UI.classicNative, UI.professionID)
    local visible = {
        {header = true, depth = 0, fixed = true, key = "selectedRecipe", name = L.classicSelectedRecipe},
        {recipe = recipe, name = recipeName(recipe), favorite = meta and meta.favorite, available = counts and counts[id]},
    }
    for _, row in ipairs(rows) do visible[#visible + 1] = row end
    return visible
end

function UI.RenderRecipes(keyboardRecipe, keyboardIndex)
    local pref = preferences()
    local records = UI.list or {}
    local collapsed = pref.search == nil or pref.search == ""
    if UI.classicRevealRecipe and not UI.ClassicRevealIsCurrent(pref) then
        if UI.revealQueuedRecipe == UI.classicRevealRecipe.id then UI.revealQueuedRecipe = nil end
        UI.classicRevealRecipe, UI.classicVisible = nil, nil
    end
    if not keyboardRecipe and UI.revealQueuedRecipe and pref.collapsedCategories then
        for _, record in ipairs(records) do
            if record.recipe.id == UI.revealQueuedRecipe then
                local group, subgroup = FC.RecipeList.CategoryKeys(record.recipe)
                if group then pref.collapsedCategories[group] = nil end
                if subgroup then pref.collapsedCategories[subgroup] = nil end
                UI.classicVisible = nil
                break
            end
        end
    end
    if not UI.classicVisible then
        UI.classicVisible = UI.ClassicRowsWithSelection(records, pref)
    end
    local rows = UI.classicVisible
    local recipeHeight = UI.classicDetailMode and CLASSIC_DETAILS_ROW_HEIGHT or FC.RecipeDensity.WorkbenchRowHeight
    local capacity = math.max(recipeHeight, UI.listPane:GetHeight() - CLASSIC_RECIPE_TOP - 17)
    local limit = classicRecipeOffset(rows, #rows, capacity, recipeHeight)
    pref.scroll = math.max(0, pref.scroll or 0)
    -- A larger viewport may display an earlier row without changing the saved browsing position.
    local offset = math.min(pref.scroll, limit)
    local function findOccurrence(id, preferredIndex)
        if not id then return end
        local occurrence = preferredIndex and rows[preferredIndex]
        if occurrence and occurrence.recipe and occurrence.recipe.id == id then return preferredIndex end
        -- Favorites appear before the regular recipe rows.
        for index = #rows, 1, -1 do
            local recipe = rows[index].recipe
            if recipe and recipe.id == id then return index end
        end
    end
    local selectedID = UI.ClassicSelectedRecipeID()
    local selectedIndex = findOccurrence(selectedID, UI.classicKeyboardIndex)
    local revealRecipe = keyboardRecipe or UI.revealQueuedRecipe
    if revealRecipe then
        local targetIndex = revealRecipe == selectedID and selectedIndex or findOccurrence(revealRecipe, keyboardIndex)
        if targetIndex then
            local revealOffset = targetIndex <= offset and targetIndex - 1
                or math.max(offset, classicRecipeOffset(rows, targetIndex, capacity, recipeHeight))
            if revealOffset ~= offset then pref.scroll, offset = revealOffset, revealOffset end
        end
        UI.revealQueuedRecipe = nil
    end
    UI.classicScrollOffset, UI.classicScrollLimit = offset, limit
    local visible, used = 0, 0
    for index = offset + 1, #rows do
        local record = rows[index]
        local gap = visible > 0 and classicRecipeGap(record) or 0
        local height = classicRecipeHeight(record, recipeHeight)
        if visible > 0 and used + gap + height > capacity then break end
        local y = -CLASSIC_RECIPE_TOP - used - gap
        visible, used = visible + 1, used + gap + height
        local row = UI.recipeRows[visible]
        if not row then
            row = CreateFrame("Button", nil, UI.listPane)
            row:SetScript("OnClick", function(self, mouse)
                if not (self.record and self:IsVisible()
                    and UI.IsClassicBrowserCurrent(UI.classicNative, UI.professionID)) then return end
                if self.record.header then
                    if mouse == "LeftButton" and not self.record.fixed then
                        local settings = preferences()
                        if settings.search and settings.search ~= "" then return end
                        settings.collapsedCategories = settings.collapsedCategories or {}
                        local reveal = settings.subgroupReveal
                        if reveal and reveal.category == settings.category then
                            reveal.groups[self.record.key] = nil
                        end
                        settings.collapsedCategories[self.record.key] = not self.record.collapsed or nil
                        UI.classicVisible = nil
                        UI.RenderRecipes()
                    end
                    return
                end
                local recipe = self.record.recipe
                local classic = FC.ClassicProfessions
                if classic then
                    local chatLink = classic.ChatLinkRequested()
                    local dressUp = IsModifiedClick and IsModifiedClick("DRESSUP")
                    if chatLink or dressUp or (IsModifiedClick and IsModifiedClick()) then
                        if chatLink and classic.InsertRecipeLink(recipe) then return end
                        if dressUp and type(DressUpItemLink) == "function" then
                            local owner = classic.GetActiveOwner()
                            local getter
                            if owner and recipe.legacyCraft and owner == _G.CraftFrame then getter = GetCraftItemLink
                            elseif owner and recipe.legacy and not recipe.legacyCraft and owner == _G.TradeSkillFrame then
                                getter = GetTradeSkillItemLink
                            end
                            local index = type(getter) == "function" and FC.Catalog.ResolveLive(recipe)
                            if index then
                                local ok, link = pcall(getter, index)
                                local itemID = ok and not (issecretvalue and issecretvalue(link))
                                    and type(link) == "string" and tonumber(link:match("|Hitem:(%d+)[:|]"))
                                if itemID and (not recipe.outputItemID or itemID == recipe.outputItemID)
                                    and FC.Catalog.ResolveLive(recipe) == index and classic.GetActiveOwner() == owner then
                                    DressUpItemLink(link)
                                end
                            end
                        end
                        return
                    end
                end
                if mouse == "RightButton" then
                    showRecipeMenu(self, recipe.id)
                else
                    UI.classicKeyboardIndex = self.listIndex
                    selectRecipe(recipe.id)
                end
            end)
            row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            row:EnableMouseWheel(true)
            row:SetScript("OnMouseWheel", function(_, delta) listScroll(-delta) end)
            function row:HideRecipeTooltip()
                if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
            end
            function row:ShowRecipeTooltip()
                if not GameTooltip then return end
                local recipe = self.record and self.record.recipe
                local skillColor = self.skillUp:IsShown() and self.skillUp.color
                if not (recipe and (recipe.outputItemID or skillColor)) then
                    self:HideRecipeTooltip()
                    return
                end
                local output = FC.CraftOutput and FC.CraftOutput.RecipeRangeText
                tooltip(self, recipe.outputItemID, recipe.outputLink, nil, output and output(recipe))
                if skillColor and GameTooltip.AddLine then
                    if not recipe.outputItemID then
                        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                        GameTooltip:SetText(self.record.name)
                    end
                    GameTooltip:AddLine(L.classicSkillUpsOnly, skillColor[1], skillColor[2], skillColor[3])
                    GameTooltip:Show()
                end
            end
            row:SetScript("OnEnter", row.ShowRecipeTooltip)
            row:SetScript("OnLeave", row.HideRecipeTooltip)
            row:SetScript("OnHide", row.HideRecipeTooltip)
            row.selection = row:CreateTexture(nil, "BACKGROUND")
            row.selection:SetPoint("TOPLEFT", 0, -1)
            row.selection:SetPoint("BOTTOMRIGHT", 0, 1)
            row.selection:SetColorTexture(0.43, 0.30, 0.12, 0.68)
            row.selectionEdge = row:CreateTexture(nil, "BORDER")
            row.selectionEdge:SetPoint("TOPLEFT", row.selection, "TOPLEFT")
            row.selectionEdge:SetPoint("BOTTOMLEFT", row.selection, "BOTTOMLEFT")
            row.selectionEdge:SetWidth(2)
            row.selectionEdge:SetColorTexture(0.88, 0.65, 0.31, 0.85)
            row.heading = row:CreateTexture(nil, "BACKGROUND")
            row.heading:SetPoint("TOPLEFT", 0, -1)
            row.heading:SetPoint("BOTTOMRIGHT", 0, 1)
            row.headingEdge = row:CreateTexture(nil, "BORDER")
            row.headingEdge:SetPoint("BOTTOMLEFT", row.heading, "BOTTOMLEFT", 1, 0)
            row.headingEdge:SetPoint("BOTTOMRIGHT", row.heading, "BOTTOMRIGHT", -1, 0)
            row.headingEdge:SetHeight(1)
            row.headingEdge:SetColorTexture(0.77, 0.55, 0.26, 0.30)
            local highlight = row:CreateTexture(nil, "HIGHLIGHT")
            highlight:SetPoint("TOPLEFT", 0, -1)
            highlight:SetPoint("BOTTOMRIGHT", 0, 1)
            highlight:SetColorTexture(0.64, 0.47, 0.24, 0.17)
            row.favorite = FC.RecipeList.CreateFavoriteButton(row, function()
                if row:IsVisible() and row.record and row.record.recipe
                    and UI.IsClassicBrowserCurrent(UI.classicNative, UI.professionID) then
                    UI.ToggleRecipeFavorite(row.record.recipe.id)
                end
            end)
            row.favorite:SetPoint("RIGHT", -4, 0)
            row.favorite:EnableMouseWheel(true)
            row.favorite:SetScript("OnMouseWheel", function(_, delta) listScroll(-delta) end)
            row.caption = label(row, nil, "GameFontHighlight")
            row.caption:SetJustifyV("MIDDLE")
            row.caption:SetWordWrap(false)
            row.caption:SetTextColor(0.96, 0.93, 0.86)
            row.skillUp = CreateFrame("Frame", nil, row)
            row.skillUp:SetSize(8, 6)
            row.skillUp:SetPoint("RIGHT", row.caption, "LEFT", -3, 0)
            row.skillUp.bands = {}
            for index = 1, 3 do
                local band = row.skillUp:CreateTexture(nil, "OVERLAY")
                band:SetSize(index * 2, 2)
                band:SetPoint("TOP", row.skillUp, "TOP", 0, -(index - 1) * 2)
                row.skillUp.bands[index] = band
            end
            row.value = label(row, nil, "GameFontHighlightSmall")
            row.value:SetPoint("RIGHT", -CLASSIC_RECIPE_VALUE_RIGHT, 0)
            row.value:SetJustifyH("RIGHT")
            row.value:SetJustifyV("MIDDLE")
            row.value:SetWordWrap(false)
            row.value:SetTextColor(0.78, 0.73, 0.64)
            row.available = label(row, nil, "GameFontNormalSmall")
            row.available:SetTextColor(0.66, 0.83, 0.60)
            row.headingLabel = label(row, nil, "GameFontNormalLarge")
            row.headingLabel:SetPoint("LEFT", 7, 0)
            row.headingLabel:SetPoint("RIGHT", -CLASSIC_RECIPE_VALUE_RIGHT, 0)
            row.headingLabel:SetJustifyV("MIDDLE")
            row.headingLabel:SetWordWrap(false)
            row.headingLabel:SetTextColor(1, 0.80, 0.43)
            row.subheadingLabel = label(row, nil, "GameFontNormal")
            row.subheadingLabel:SetPoint("LEFT", 18, 0)
            row.subheadingLabel:SetPoint("RIGHT", -CLASSIC_RECIPE_VALUE_RIGHT, 0)
            row.subheadingLabel:SetJustifyV("MIDDLE")
            row.subheadingLabel:SetWordWrap(false)
            row.subheadingLabel:SetTextColor(0.90, 0.73, 0.48)
            row.disclosure = row:CreateTexture(nil, "OVERLAY")
            row.disclosure:SetSize(9, 2)
            row.disclosure:SetPoint("RIGHT", -7, 0)
            row.disclosure:SetColorTexture(0.95, 0.73, 0.34)
            row.disclosureClosed = row:CreateTexture(nil, "OVERLAY")
            row.disclosureClosed:SetSize(2, 9)
            row.disclosureClosed:SetPoint("CENTER", row.disclosure, "CENTER")
            row.disclosureClosed:SetColorTexture(0.95, 0.73, 0.34)
            UI.recipeRows[visible] = row
        end
        if row:GetHeight() ~= height then row:SetHeight(height) end
        if row.layoutY ~= y then
            row.layoutY = y
            row:SetPoint("TOPLEFT", 5, y)
            row:SetPoint("TOPRIGHT", UI.listPane, "TOPRIGHT", -CLASSIC_RECIPE_GUTTER, y)
        end
        local previous = row.record
        local previousSkill = row.skillUp:IsShown() and row.skillUp.color
        row.record, row.listIndex = record, index
        if record.header then
            row.selection:Hide()
            row.selectionEdge:Hide()
            row.heading:Show()
            row.headingEdge:Show()
            row.favorite:Hide()
            row.value:Hide()
            row.available:Hide()
            row.caption:Hide()
            row.skillUp:Hide()
            local nested = record.depth > 0
            row.headingLabel:SetShown(not nested)
            row.subheadingLabel:SetShown(nested)
            local title = nested and row.subheadingLabel or row.headingLabel
            if title:GetText() ~= record.name then title:SetText(record.name) end
            if nested then row.heading:SetColorTexture(0.24, 0.17, 0.095, 0.39)
            else row.heading:SetColorTexture(0.31, 0.21, 0.10, 0.57) end
            row.disclosure:SetShown(not record.fixed and collapsed)
            row.disclosureClosed:SetShown(not record.fixed and collapsed and record.collapsed == true)
            row:Show()
        else
            local selected = index == selectedIndex
            row.selection:SetShown(selected)
            row.selectionEdge:SetShown(selected)
            row.heading:Hide()
            row.headingEdge:Hide()
            row.headingLabel:Hide()
            row.subheadingLabel:Hide()
            row.disclosure:Hide()
            row.disclosureClosed:Hide()
            row.favorite:Show()
            row.value:Show()
            row.caption:Show()
            FC.RecipeList.PaintFavorite(row.favorite, record.favorite == true)
            local group, subgroup = FC.RecipeList.CategoryKeys(record.recipe)
            local skillColor = UI.classicSkillAvailable ~= false
                and CLASSIC_SKILL_UP_COLORS[FC.RecipeList.SkillUpRank(record.recipe)] or nil
            row.caption:SetPoint("LEFT", subgroup and 31 or (group or skillColor) and 19 or 9, 0)
            row.skillUp:SetShown(skillColor ~= nil)
            if skillColor and row.skillUp.color ~= skillColor then
                row.skillUp.color = skillColor
                for _, band in ipairs(row.skillUp.bands) do
                    band:SetColorTexture(skillColor[1], skillColor[2], skillColor[3])
                end
            end
            if row.caption:GetText() ~= record.name then row.caption:SetText(record.name) end
            paintClassicRecipeValue(row, record)
            row:Show()
        end
        -- Scrolling can replace a row's record without changing its mouse focus.
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(row)
            and (not GameTooltip.IsShown or GameTooltip:IsShown()) then
            local oldRecipe, recipe = previous and previous.recipe, record.recipe
            local skill = row.skillUp:IsShown() and row.skillUp.color
            if not oldRecipe or not recipe or oldRecipe.id ~= recipe.id or oldRecipe.outputItemID ~= recipe.outputItemID
                or oldRecipe.outputLink ~= recipe.outputLink or previous.name ~= record.name or previousSkill ~= skill then
                row:ShowRecipeTooltip()
            end
        end
    end
    for i = visible + 1, #UI.recipeRows do
        local row = UI.recipeRows[i]
        row.record, row.listIndex = nil, nil
        row:Hide()
    end
    UI.recipeEarlier:SetShown(limit > 0)
    UI.recipeLater:SetShown(limit > 0)
    UI.recipeEarlier:SetEnabled(offset > 0)
    UI.recipeLater:SetEnabled(offset < limit)
    if UI.recipeSlider then
        UI.paintingRecipeScroll = true
        UI.recipeSlider:SetMinMaxValues(0, math.max(1, limit))
        UI.recipeSlider:SetValue(offset)
        UI.recipeSlider:SetShown(limit > 0)
        UI.paintingRecipeScroll = nil
    end
    local menu = UI.menu
    if menu:IsShown() and menu.recipeId then
        local row = menu.owner
        if not row:IsShown() or not row.record or not row.record.recipe or row.record.recipe.id ~= menu.recipeId then menu:Hide() end
    end
    if UI.recipeFilter then
        local active = pref.filter == "favorites" or pref.onlyMakeable or pref.onlySkillUp or pref.group or pref.category
            or FC.RecipeList.EquipmentSlotName(pref.equipmentSlot) or pref.search and pref.search ~= ""
        UI.recipeFilterClear:SetShown(not not active)
    end
    if not UI.search:HasFocus() and UI.search:GetText() ~= (pref.search or "") then UI.search:SetText(pref.search or "") end
    priceClassicRows()
end

local function showRecipeRows(rows, pref, preserveScroll)
    local previous = UI.classicVisible
    local top = (pref.scroll or 0) + 1
    local anchor = preserveScroll and previous and previous[top]
    UI.list, UI.classicVisible = rows, UI.ClassicRowsWithSelection(rows, pref)
    if not anchor then return end
    local home, anchorID
    if not anchor.header then
        local aliases = UI.catalog and UI.catalog.classicRecipeAliases
        anchorID = aliases and aliases[anchor.recipe.id] or anchor.recipe.id
        for index = top - 1, 1, -1 do
            if previous[index].header then home = previous[index].key; break end
        end
    end
    local heading, fallback
    for index, row in ipairs(UI.classicVisible) do
        if row.header then
            heading = row.key
            if anchor.header and row.key == anchor.key then pref.scroll = index - 1; return end
        elseif row.recipe.id == anchorID then
            if heading == home then pref.scroll = index - 1; return end
            fallback = fallback or index - 1
        end
    end
    if fallback then pref.scroll = fallback end
end

function UI.WatchClassicAvailability(owner)
    if UI.classicAvailabilityOwner == owner then return end
    if UI.classicAvailabilityTicker then UI.classicAvailabilityTicker:Cancel() end
    UI.classicAvailabilityTicker, UI.classicAvailabilityOwner = nil, nil
    if owner and C_Timer and C_Timer.NewTicker then
        UI.classicAvailabilityOwner = owner
        UI.classicAvailabilityTicker = C_Timer.NewTicker(0.75, function()
            if UI.classicNative == owner and UI.window:IsVisible() then FC.Catalog.PollClassicAvailability(owner) end
        end)
    end
end

local function refreshList(filterScrollPreferences)
    local pref = preferences()
    local settings = FC.Logistics.GetSettings()
    local market = settings.market or {}
    local sort, catalog = pref.sort, UI.catalog
    local needsPlans = sort == "cost"
    local availability, availabilityRevision, dynamic
    if FC.Catalog.GetClassicAvailability then
        availability, availabilityRevision, dynamic = FC.Catalog.GetClassicAvailability(UI.classicNative, UI.professionID)
    end
    UI.WatchClassicAvailability(dynamic and UI.classicNative or nil)
    local viewKey = UI.ClassicRecipeViewKey(pref)
    local key = table.concat({viewKey, tostring(catalog.revision), UI.metaRevision or 0,
        availabilityRevision or "", tostring(availability ~= nil), tostring(UI.classicSkillAvailable),
        needsPlans and FC.InventoryAdapter.GetRevision() or "",
        needsPlans and FC.Queue.GetRevision() or "", UI.marketRevision or 0,
        settings.provider or "", tostring(settings.allowFallback == true), settings.objective or "", market.rate or ""}, "\030")
    if key == UI.listRevision then return end
    local sameView = UI.listViewKey == viewKey
    local preserveScroll = sameView or filterScrollPreferences == pref
    if not sameView then UI.classicKeyboardIndex = nil end
    UI.listRevision, UI.listViewKey = key, viewKey
    local list, groups, categories, slots, pendingItemData = FC.RecipeList.Select(catalog, UI.professionID, pref,
        UI.saved.recipeMeta, recipeName, availability, UI.classicSkillAvailable)
    UI.groupNames, UI.classicCategories, UI.selectedClassicCategory = groups, categories, nil
    UI.classicEquipmentSlots = slots
    UI.classicPendingItemData = pendingItemData
    local requestItem = C_Item and C_Item.RequestLoadItemDataByID or GetItemInfo
    if pendingItemData and type(requestItem) == "function" then
        UI.classicRequestedItemData = UI.classicRequestedItemData or {}
        for id in pairs(pendingItemData) do
            if not UI.classicRequestedItemData[id] then
                UI.classicRequestedItemData[id] = true
                pcall(requestItem, id)
            end
        end
    end
    for _, category in ipairs(categories) do
        if pref.category == category.key then UI.selectedClassicCategory = category.name; break end
    end
    if needsPlans and sameView and UI.list then
        -- Keep the settled order and badges visible until the new ranking is ready.
        local byID, retained = {}, {}
        local aliases = catalog.classicRecipeAliases
        for _, row in ipairs(list) do byID[row.recipe.id] = row end
        for _, old in ipairs(UI.list) do
            local oldID = old.recipe.id
            local id = aliases and aliases[oldID] or oldID
            local fresh = byID[id]
            if fresh then
                retained[#retained + 1] = {recipe = fresh.recipe, name = fresh.name, favorite = fresh.favorite,
                    available = fresh.available, badge = old.badge, money = old.money}
                byID[id] = nil
            end
        end
        for _, row in ipairs(list) do
            if byID[row.recipe.id] then
                retained[#retained + 1] = {recipe = row.recipe, name = row.name, favorite = row.favorite,
                    available = row.available}
            end
        end
        showRecipeRows(retained, pref, true)
    else
        showRecipeRows(list, pref, preserveScroll)
    end
    UI.listProgress:SetText("")
    if needsPlans then
        local index = 1
        local function batch()
            if UI.listRevision ~= key or not UI.window:IsVisible() then
                if UI.listRevision == key then UI.listRevision = nil end
                return
            end
            if list[index] then FC.RecipeList.EvaluateCost(list[index], catalog) end
            index = index + 1
            if index <= #list then
                UI.listProgress:SetText(L.measuring:format(index - 1, #list))
                if C_Timer and C_Timer.After then C_Timer.After(0.02, batch) end
            else
                UI.listProgress:SetText("")
                FC.RecipeList.Rank(list)
                showRecipeRows(list, pref, preserveScroll)
                UI.RenderRecipes()
            end
        end
        batch()
    end
end

function UI.NavigateClassicSearch(search, key)
    if (key ~= "UP" and key ~= "DOWN") or not (search:IsVisible() and search:HasFocus()) then return end
    local classic, owner = FC.ClassicProfessions, UI.classicNative
    if UI.classicView ~= "workbench" or not owner or classic.GetActiveOwner() ~= owner then return end
    local profession = FC.Clients.CurrentProfessionID(nil, owner)
    if not profession or tostring(profession) ~= tostring(UI.professionID) or not UI.catalog then return end

    local pref = preferences()
    if not UI.listRevision or UI.listViewKey ~= UI.ClassicRecipeViewKey(pref) then refreshList() end
    local rows = UI.classicVisible or UI.ClassicRowsWithSelection(UI.list or {}, pref)
    local first = rows[1] and rows[1].key == "selectedRecipe" and 3 or 1
    local selected, current = UI.ClassicSelectedRecipeID(), UI.classicKeyboardIndex
    local occurrence = current and current >= first and rows[current]
    if not (occurrence and occurrence.recipe and occurrence.recipe.id == selected) then current = nil end
    local favorites = rows[first]
    local inFavorites = current and favorites and favorites.key == "favorites" and not favorites.collapsed
        and current <= first + #favorites.rows
    local positions, professionKey = {}, tostring(profession)
    for index = first, #rows do
        local recipe = rows[index].recipe
        if recipe and tostring(recipe.professionId) == professionKey and (not inFavorites or not positions[recipe.id]) then
            positions[recipe.id] = index
        end
    end
    local direction = key == "DOWN" and 1 or -1
    current = current or positions[selected]
    local start = current and current + direction or (direction == 1 and first or #rows)
    for index = start, direction == 1 and #rows or first, direction do
        local recipe = rows[index].recipe
        if recipe and positions[recipe.id] == index then
            UI.classicKeyboardIndex = index
            selectRecipe(recipe.id)
            UI.RenderRecipes(recipe.id, index)
            return
        end
    end
end

local function queueScroll(delta)
    UI.queueOffset = math.max(0, UI.queueOffset + delta)
    UI.RenderQueue()
end

local function activeAuctionHouse()
    local modern, legacy = _G.AuctionHouseFrame, _G.AuctionFrame
    if modern and modern:IsVisible() then return modern end
    if legacy and legacy:IsVisible() then return legacy end
end

do
    local auctionShoppingHosts = setmetatable({}, {__mode = "k"})

    function UI.GetNativeAuctionShoppingHost(auction)
        if not auction then return end
        local host = auctionShoppingHosts[auction]
        if host then return host end
        local browse = auction.BrowseResultsFrame
        local legacy = not browse and auction == _G.AuctionFrame
        if legacy then browse = _G.AuctionFrameBrowse end
        if not browse or not browse.HookScript or not browse.IsVisible then return end
        local bar = auction.SearchBar
        host = {browse = browse, search = legacy and _G.BrowseName or bar and bar.SearchBox, legacy = legacy}
        auctionShoppingHosts[auction] = host
        return host
    end

    function UI.HasNativeAuctionSearchText(text)
        return type(text) == "string" and not (issecretvalue and issecretvalue(text)) and text:find("%S") ~= nil
    end

    function UI.IsNativeAuctionShoppingIdle(auction, host)
        if host.shoppingBesideResults or not host.browse:IsVisible() then return false end
        if host.shoppingOwnsBrowse then return true end
        local search = host.search
        local text = search and search.GetText and search:GetText()
        if issecretvalue and issecretvalue(text) or UI.HasNativeAuctionSearchText(text) then return false end
        if host.legacy then return not host.searchStarted and not host.browse.isSearching end
        -- The client opens its default Favorites view on some visits. A
        -- Favorites search the player starts should keep the native list.
        return not host.browse.searchStarted or auction.isDisplayingFavorites and not host.favoritesSelected
    end

    function UI.ClearNativeAuctionShoppingSearch(auction, host)
        local search, browse = host.search, host.browse
        if host.legacy then
            local tab = _G.AuctionFrameTab1
            if not browse:IsVisible() and tab and tab.Click then tab:Click() end
            local reset = _G.BrowseResetButton
            if reset and type(_G.AuctionFrameBrowse_Reset) == "function" then AuctionFrameBrowse_Reset(reset) end
            if SetSelectedAuctionItem then
                SetSelectedAuctionItem("list", 0)
                if AuctionFrameBrowse_Update then AuctionFrameBrowse_Update() end
            end
        else
            local categories = auction.GetCategoriesList and auction:GetCategoriesList()
            if categories and categories.SetSelectedCategory then categories:SetSelectedCategory(nil) end
            local tab = auction.BuyTab
            if tab and tab.displayMode and auction.SetDisplayMode then auction:SetDisplayMode(tab.displayMode) end
            if browse.Reset then browse:Reset() end
            local items = browse.ItemList
            if items and items.SetRefreshCallback then items:SetRefreshCallback(nil) end
            if items and items.Reset then items:Reset() end
        end
        if search and search.SetText then search:SetText("") end
        if search and search.ClearFocus then search:ClearFocus() end
        host.searchStarted, host.favoritesSelected = nil, nil
        host.shoppingBesideResults = nil
        host.shoppingOwnsBrowse = browse:IsVisible()
        return host.shoppingOwnsBrowse
    end

    function UI.UpdateNativeAuctionShoppingToggle(auction)
        local host = auction and auctionShoppingHosts[auction]
        if not host or not host.toggle then return end
        local pane = UI.auctionShopping
        local visible = pane and pane.anchor == auction and pane:IsVisible()
        host.toggle:SetText(visible and pane.scope == "crafting" and L.closeAuctionShopping or L.auctionShopping)
        if host.stockpileList then
            host.stockpileList:SetText(visible and pane.scope == "stockpile"
                and L.closeAuctionStockpileList or L.auctionStockpileListButton)
        end
    end
end

local function auctionEntry(entry, checkVendor)
    return entry and not UI.WaitingForNetworkSupply(entry) and (entry.kind == "auction" or entry.kind == "buy"
        or checkVendor and entry.kind == "vendor" and activeAuctionHouse() and FC.Logistics.IsAuctionShoppingEntry(entry))
end

function UI.ShoppingPrefersVendor(need)
    if not need or need.vendorPreferred ~= true then return false end
    local quote = need.ready and need.quote
    if not quote or type(quote.quantity) ~= "number" or quote.quantity <= 0
        or type(quote.totalCopper) ~= "number" then return true end
    if type(need.vendorBundleSize) == "number" and type(need.vendorBundlePrice) == "number" then
        local pricing = FC.Pricing
        local offer = {bundleSize = need.vendorBundleSize, bundlePrice = need.vendorBundlePrice,
            exactQuantity = need.vendorExactQuantity}
        return quote.totalCopper >= pricing.VendorCost(offer, pricing.VendorOrderQuantity(offer, quote.quantity))
    end
    return type(need.vendorUnitPrice) ~= "number" or quote.totalCopper >= need.vendorUnitPrice * quote.quantity
end

function UI.ShoppingVendorDetail(need)
    local total = need and need.vendorCost
    if type(total) ~= "number" or total <= 0 then return end
    if need.vendorExactQuantity then return L.shoppingVendorCost:format(amount(total)) end
    local size, price = need.vendorBundleSize, need.vendorBundlePrice
    if type(size) ~= "number" or size < 1 or type(price) ~= "number" or price <= 0 or total % price ~= 0 then
        return L.shoppingVendorCost:format(amount(total))
    end
    local packs = total / price
    if size == 1 then
        if packs == 1 then return L.vendorLiveUnit:format(amount(price)) end
        return L.shoppingVendorUnitTotal:format(amount(price), amount(total))
    end
    if packs == 1 then return L.vendorLiveBundle:format(size, amount(price)) end
    return L.shoppingVendorPacks:format(packs, size, amount(price), amount(total))
end

local function canBuyAuction(entry, need)
    return entry and entry.job and not entry.searchOnly and not entry.job.acquisition
        and need and need.mailUsable and not need.stockpileNeedsNewQuote and not need.stockpileCheckoutBlocked
        and (need.craftingOrder == true or not entry.requirement.auctionNeedsReplan)
        and type(need.toBuy) == "number" and need.toBuy > 0
        and not UI.ShoppingPrefersVendor(need) and not need.lotBlocked
        and (need.craftingOrder == true or type(need.maxUnitPrice) == "number" and need.maxUnitPrice > 0
            and type(need.maxTotalPrice) == "number" and need.maxTotalPrice > 0)
end

local function auctionOfferRevision(entry, need)
    if need.groupRevision then return need.groupRevision end
    local revision = table.concat({entry.job.id, entry.id, entry.job.planRevision, need.toBuy,
        need.craftingOrder and "craft" or need.maxUnitPrice or 0,
        need.craftingOrder and 0 or need.maxTotalPrice or 0, need.minQuantity or 0, need.stackSize or 0,
        need.stackMaxTotalPrice or 0, need.livePrice and 1 or 0,
        need.vendorBounded and need.vendorBundlePrice or 0, need.vendorBounded and need.vendorBundleSize or 0,
        need.vendorBounded and need.vendorExactQuantity and 1 or 0}, ":")
    if need.stockpilePriceRevision ~= nil then
        revision = revision .. ":stockpile:" .. need.stockpilePriceRevision
    end
    return revision
end

function UI.ShoppingRequirementKey(entry)
    return entry.procurementKey or entry.requirement
end

local function recordAuctionFailure(selection, entry, need, reason)
    if not selection or not canBuyAuction(entry, need) or need.stockpileCanRefresh
        or reason ~= "noOffer" and reason ~= "overCap" then return end
    if need.groupRevision then
        if selection.failedGroups[entry.itemID] == need.groupRevision then return end
        selection.failedGroups[entry.itemID] = need.groupRevision
        return true
    end
    selection.failedOffers = selection.failedOffers or {}
    local revision = auctionOfferRevision(entry, need)
    local key = UI.ShoppingRequirementKey(entry)
    if selection.failedOffers[key] == revision then return end
    selection.failedOffers[key] = revision
    return true
end

function UI.AuctionShoppingScope(entry)
    if entry and entry.stockpileFillPolicy then return "stockpile" end
    local stockpile = FC.Stockpile
    if entry and entry.job and stockpile and stockpile.GetPurchasePolicyKey
        and stockpile.GetPurchasePolicyKey(entry.job) then return "stockpile" end
    return "crafting"
end

function UI.GetUnconfirmedStockpileAuction(entry)
    local stockpile = FC.Stockpile
    if not entry or entry.procurementKey or not stockpile or not stockpile.GetUnconfirmedAuctionPurchase then return end
    local action = stockpile.GetUnconfirmedAuctionPurchase(entry.job)
    if action and action.index == entry.id then return action end
end

local function queueAuctionEntries(preferred, compareVendors, scope)
    local candidates, needs = FC.Logistics.GetAuctionShoppingEntries(preferred, compareVendors)
    local entries = {}
    local stockpile = FC.Stockpile
    local directJobs, byJob, byItem, included
    local function AddDirect(job, requirement, index, uncertain)
        if not byJob[job] then
            local direct = {job = job, requirement = requirement, id = index,
                itemID = requirement.itemID, kind = "auction", stockpileDirect = true, searchOnly = uncertain}
            directJobs[#directJobs + 1] = direct
            byJob[job], byItem[requirement.itemID] = direct, true
        end
    end
    if scope == "stockpile" and stockpile and stockpile.ListUnconfirmedAuctionPurchases then
        directJobs, byJob, byItem, included = {}, {}, {}, {}
        for _, recovery in ipairs(stockpile.ListUnconfirmedAuctionPurchases()) do
            AddDirect(recovery.job, recovery.requirement, recovery.action.index, true)
        end
        for _, job in ipairs(FC.Queue.GetOpenJobs()) do
            local requirement = stockpile.GetActiveAuctionPurchaseRequirement(job)
            if requirement then AddDirect(job, requirement, 1) end
        end
    end
    for _, entry in ipairs(candidates) do
        if UI.AuctionShoppingScope(entry) == (scope or "crafting") then
            local kind, status = entry.requirement.kind, entry.job.status
            local searchOnly = entry.searchOnly or kind ~= "auction" and kind ~= "vendor"
                or status ~= "queued" and status ~= "running"
            local direct = byJob and byJob[entry.job]
            local isDirect = direct and direct.requirement == entry.requirement
            local duplicate = not isDirect and byItem and byItem[entry.itemID] and searchOnly and not entry.procurementKey
                and entry.job.characterKey == FC.state.characterKey
            if not duplicate then
                entries[#entries + 1] = entry
                entry.searchOnly, entry.stockpileDirect = searchOnly, isDirect or nil
                if isDirect then included[direct] = true end
            end
        end
    end
    if directJobs then
        for _, direct in ipairs(directJobs) do
            if not included[direct] then
                direct.quantity = FC.Queue.AcquisitionRemaining(direct.job, direct.requirement)
                if not direct.searchOnly then needs[direct] = FC.Logistics.GetAuctionNeed(direct, nil, {}) end
                entries[#entries + 1] = direct
            end
        end
    end
    if preferred and preferred.shoppingBatch then
        local selected = {}
        for _, entry in ipairs(entries) do
            if entry.job == preferred.job and entry.id == preferred.id and entry.requirement == preferred.requirement then
                entry.shoppingBatch = preferred.shoppingBatch
                selected[1] = entry
                break
            end
        end
        entries, needs = selected, FC.Logistics.GetAuctionNeeds(selected)
    end
    return entries, needs
end

local function draftAuctionEntries(compareVendors)
    local entries = {}
    local plan = not UI.job and UI.preview
    if not plan or UI.IsQuantityPreviewPending() or not UI.window or not UI.window:IsVisible() then return entries end
    for index, requirement in ipairs(plan.requirements or {}) do
        local supply = plan.networkSupply and plan.networkSupply[index]
        local quantity = supply and supply.remaining or requirement.quantity
        if quantity > 0 and (requirement.kind == "auction" or requirement.kind == "buy" or requirement.kind == "manual"
            or compareVendors and requirement.kind == "vendor") then
            entries[#entries + 1] = {itemID = requirement.itemID, quantity = quantity,
                requirement = requirement, searchOnly = true, preview = plan, id = index}
        end
    end
    return entries
end

local function shoppingEntries(previewOnly, preferred, compareVendors, scope)
    if previewOnly then return draftAuctionEntries(compareVendors) end
    return queueAuctionEntries(preferred, compareVendors, scope)
end

local function draftHasPurchaseLimit(entry)
    if not entry or not entry.preview or entry.requirement.kind ~= "auction" then return false end
    local unit, total = entry.requirement.maxUnitPrice, entry.requirement.maxTotalPrice
    return type(unit) == "number" and unit >= 1 and unit < math.huge
        and type(total) == "number" and total >= 1 and total < math.huge
end

function UI.ShoppingVendorGroupKey(entry, need)
    if not entry.procurementKey or not entry.procurementRecipient or entry.kind ~= "vendor" then return end
    if UI.ShoppingPrefersVendor(need) or not need or (entry.procurementIssued or 0) > 0
        or entry.procurementVendorPending or entry.procurementVendorSent then
        return ("vendor/%d/%q"):format(entry.itemID, entry.procurementRecipient)
    end
end

function UI.ShoppingVendorGroupNeed(group, needs)
    local combined = {vendorPreferred = true, toBuy = group.quantity, pendingIncoming = group.incoming}
    local offer, compatible = nil, true
    for _, entry in ipairs(group.members) do
        local need = needs[entry]
        local quantity = FC.Logistics.GetAuctionSearchQuantity(entry, need)
        if quantity > 0 then
            local size, price = need and need.vendorBundleSize, need and need.vendorBundlePrice
            local exact = need and need.vendorExactQuantity == true
            if type(size) ~= "number" or size < 1 or type(price) ~= "number" or price < 0
                or not exact and quantity % size ~= 0
                or offer and (offer.bundleSize ~= size or offer.bundlePrice ~= price or offer.exactQuantity ~= exact) then
                compatible = false
                break
            end
            offer = {bundleSize = size, bundlePrice = price, exactQuantity = exact}
        end
    end
    if compatible and offer then
        combined.vendorBundleSize, combined.vendorBundlePrice = offer.bundleSize, offer.bundlePrice
        combined.vendorExactQuantity = offer.exactQuantity
        local pricing = FC.Pricing
        combined.vendorCost = pricing.VendorCost(offer, pricing.VendorOrderQuantity(offer, group.quantity))
    end
    return combined
end

local function stockpileVendorGroupLimit(group, needs)
    local roots = {}
    local total
    for _, entry in ipairs(group.members) do
        local need = needs[entry]
        if need and type(need.stockpileSpendingLimit) == "number"
            and FC.Logistics.GetAuctionSearchQuantity(entry, need) > 0 then
            local key = entry.craftOrderID or entry
            local root = roots[key]
            if not root then
                root = {limit = need.stockpileRemainingBudget, total = 0}
                roots[key] = root
            end
            root.total = root.total + need.stockpileSpendingLimit
        end
    end
    for _, root in pairs(roots) do
        total = (total or 0) + math.min(root.total, root.limit or root.total)
    end
    return total
end

local function groupAuctionEntries(entries, failures, preferred, needs, failedGroups)
    local groups, byItem = {}, {}
    needs = needs or FC.Logistics.GetAuctionNeeds(entries)
    for _, entry in ipairs(entries) do
        local itemID = entry.itemID
        local need = needs[entry]
        local vendorKey = UI.ShoppingVendorGroupKey(entry, need)
        local key = vendorKey or entry.procurementKey or itemID
        local group = byItem[key]
        if not group then
            group = {key = key, itemID = itemID, recipient = entry.procurementRecipient, entry = entry,
                quantity = 0, incoming = 0, budget = 0, members = {}, vendorKey = vendorKey}
            groups[#groups + 1], byItem[key] = group, group
        end
        group.members[#group.members + 1] = entry
        if UI.GetUnconfirmedStockpileAuction(entry) then group.uncertain = entry end
        if entry.stockpileDirect then group.direct = entry end
        local quantity = FC.Logistics.GetAuctionSearchQuantity(entry, need)
        local eligible = canBuyAuction(entry, need)
        local failedRevision = eligible and failures[UI.ShoppingRequirementKey(entry)]
        local failed = failedRevision and failedRevision == auctionOfferRevision(entry, need)
        local acquisition = entry.job and entry.job.acquisition
        if (entry.procurementIssued or 0) > 0 or acquisition and acquisition.kind == "auction"
            and acquisition.status == "issued" and acquisition.index == entry.id then group.pending = entry end
        -- A paid requirement can stay in the list while its delivery is pending.
        -- Keep failed selections as a fallback so another job can quote the same item.
        if preferred and quantity > 0 and (preferred.procurementKey and entry.procurementKey == preferred.procurementKey
            or entry.job == preferred.job and entry.id == preferred.id) then
            if failed then group.failedPreferred = entry else group.preferred = entry end
        end
        if draftHasPurchaseLimit(entry) and quantity > 0 then
            group.draft = group.draft or entry
        end
        if eligible then
            group.eligible = group.eligible or entry
            if not failed then group.actionable = group.actionable or entry end
        elseif not entry.searchOnly and group.entry.searchOnly then
            group.entry = entry
        end
        local incoming = need and need.pendingIncoming or entry.requirement.auctionAwaiting or 0
        group.incoming = group.incoming + incoming
        group.quantity = group.quantity + quantity
        if quantity > 0 and group.budget then
            local total = need and need.maxTotalPrice or entry.requirement.maxTotalPrice
            local unit = need and need.maxUnitPrice or entry.requirement.maxUnitPrice
            if need and (need.craftingOrder or need.livePrice or need.stockpileSpendingLimit ~= nil) then
                group.budget = nil
            elseif type(total) == "number" and total >= 0 and type(unit) == "number" and unit > 0 then
                group.budget = group.budget + math.min(math.floor(total), math.floor(unit) * quantity)
            else group.budget = nil end
        end
    end
    local visible = {}
    for _, group in ipairs(groups) do
        if group.quantity > 0 or group.incoming > 0 or group.pending or group.uncertain then
            if group.uncertain then
                local action = UI.GetUnconfirmedStockpileAuction(group.uncertain)
                group.quantity = action and type(action.quantity) == "number" and action.quantity or 0
            end
            group.entry = group.uncertain or group.pending or group.direct or group.preferred or group.actionable
                or group.failedPreferred or group.eligible or group.draft or group.entry
            group.need = needs[group.entry]
            group.offerFailed = group.eligible ~= nil and group.actionable == nil
            if group.vendorKey and #group.members > 1 then
                group.vendorMerged = true
                group.need = UI.ShoppingVendorGroupNeed(group, needs)
                group.need.stockpileSpendingLimit = stockpileVendorGroupLimit(group, needs)
                group.actionable, group.eligible, group.offerFailed, group.budget = nil, nil, nil, nil
                if group.quantity == 0 then
                    for _, member in ipairs(group.members) do
                        if member.procurementVendorPending then group.entry = member; break end
                    end
                end
            elseif failedGroups and not group.recipient and not group.pending and not group.uncertain and #group.members > 1
                and FC.Logistics.GetGroupedAuctionNeed then
                local need = FC.Logistics.GetGroupedAuctionNeed(group.members, needs)
                if need and need.groupRevision ~= failedGroups[group.itemID] then
                    group.entry, group.need, group.actionable = need.entry, need, need.entry
                    group.grouped, group.offerFailed = true, false
                end
            end
            visible[#visible + 1] = group
        end
    end
    return visible
end

local function currentShoppingNeed(group)
    local entry = group and group.entry
    if not entry or entry.searchOnly then return end
    if group.vendorMerged then return group.need end
    if group.grouped then return FC.Logistics.GetGroupedAuctionNeed(group.members) end
    return FC.Logistics.GetAuctionNeed(entry)
end

local function shoppingPriceItems(pane)
    local entries, needs = shoppingEntries(pane.previewOnly, pane.preferred, true, pane.scope)
    local items, byItem = {}, {}
    needs = needs or FC.Logistics.GetAuctionNeeds(entries)
    for _, entry in ipairs(entries) do
        local quantity = not UI.GetUnconfirmedStockpileAuction(entry)
            and FC.Logistics.GetAuctionSearchQuantity(entry, needs[entry]) or 0
        if quantity > 0 then
            local item = byItem[entry.itemID]
            if item then item.quantity = item.quantity + quantity
            else
                item = {itemID = entry.itemID, quantity = quantity}
                byItem[entry.itemID] = item
                items[#items + 1] = item
            end
        end
    end
    return items
end

local function auctionWaiting(need)
    local phase = need and need.phase
    return phase == "searching" or phase == "classifying" or phase == "quoting" or phase == "buying"
end

local function auctionatorListAvailable()
    local adapter = FC.AuctionatorAdapter
    return adapter and adapter.CanSearchList and adapter.CanSearchList()
end

local function auctionatorSearchRunning()
    local shopping = _G.AuctionatorShoppingFrame
    return shopping and shopping.IsVisible and shopping:IsVisible() and shopping.searchRunning == true
end

function UI.ShoppingAuctionFeedback(need, reason)
    if need and need.craftingOrder and reason == "noOffer" then return L.auctionFeedback.noCraftOffer end
    return L.auctionFeedback[reason]
end

local function shoppingStatus(group, entry, need, auctionOpen)
    if not group then return "" end
    if group.uncertain then return L.acquisitionUncertain end
    if group.pending then return L.auctionFeedback.buying end
    if group.quantity == 0 then
        local recipient = entry.procurementRecipient
        if recipient and entry.procurementVendorPending then return L.shoppingSendToCrafter:format(recipient) end
        if recipient and entry.procurementVendorSent then return L.shoppingSentToCrafter:format(recipient) end
        return L.shoppingCollectMail
    end
    if UI.ShoppingPrefersVendor(need) then return UI.ShoppingVendorDetail(need) or L.shoppingOpenVendor end
    if not auctionOpen then
        return entry.requirement.kind == "vendor" and L.shoppingOpenVendor or L.shoppingOpenAuction
    end
    if entry.searchOnly then return L.shoppingManual end
    if entry.job.acquisition and entry.job.acquisition.status == "uncertain" then return L.acquisitionUncertain end
    if entry.requirement.auctionNeedsReplan and not (need and need.craftingOrder) then return L.offerChanged end
    if not need or not need.mailUsable then return need and need.mailBlocker or L.auctionMailboxUnknown end
    if need.stockpileCheckoutBlocked then return L.auctionFeedback.invalid end
    if need.stockpileNeedsNewQuote then return L.offerChanged end
    if need.toBuy == 0 and (need.pendingIncoming or 0) > 0 then return L.shoppingCollectMail end
    if need.quote then return L.auctionLiveOffer:format(need.quote.quantity, amount(need.quote.totalCopper)) end
    local phase = UI.ShoppingAuctionFeedback(need, need.phase)
    if phase then return phase end
    if not entry.procurementKey and need.vendorCost
        and (need.reason == "noOffer" or need.reason == "overCap" or need.maxTotalPrice and need.maxTotalPrice <= 0) then
        return L.shoppingVendorPrice:format(amount(need.vendorCost))
    end
    local reason = UI.ShoppingAuctionFeedback(need, need.reason)
    if reason then return reason end
    if not need.craftingOrder then
        if not need.maxUnitPrice or not need.maxTotalPrice then return L.auctionCapUnknown end
        if need.maxTotalPrice <= 0 then return L.auctionFeedback.overLimit end
    end
    if not need.mailKnown then return L.auctionMailboxCached end
    return ""
end

local SHOPPING_ROW_HEIGHT = 24
local SHOPPING_ACTION_WIDTH = 79
local SHOPPING_HEADER_HEIGHT = 44
local SHOPPING_FOOTER_HEIGHT = 29
local SHOPPING_TAB_GAP = 34
local acceptPlan

function UI.StyleAuctionShopping(pane, host)
    local style = not host and "dialog" or host.legacy and "legacy" or "modern"
    if pane.shoppingStyle == style then return end
    pane.shoppingStyle = style
    local dialog = style == "dialog"
    if pane.SetBackdrop then
        if dialog then
            pane:SetBackdrop({bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 16,
                insets = {left = 4, right = 4, top = 4, bottom = 4}})
            pane.list:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 10,
                insets = {left = 2, right = 2, top = 2, bottom = 2}})
            pane.list:SetBackdropColor(0.035, 0.024, 0.015, 1)
            pane.list:SetBackdropBorderColor(0.45, 0.33, 0.19, 1)
        else
            pane:SetBackdrop(nil)
            pane.list:SetBackdrop(nil)
        end
    else
        pane.dialogBackground:SetShown(dialog)
        pane.list.dialogBackground:SetShown(dialog)
    end
    pane.header:SetShown(dialog)
    pane.close:SetShown(dialog)
    pane.auctionBackground:SetShown(not dialog)
    pane.auctionColumns:SetShown(not dialog)
    pane.auctionArt:Hide()
    if style == "modern" then
        local list = host.browse.ItemList
        local background = list and list.Background
        local art = pane.auctionArt
        local atlas = background and background.GetAtlas and background:GetAtlas()
        local texture = background and background.GetTexture and background:GetTexture()
        if atlas and art.SetAtlas then
            art:SetAtlas(atlas)
            art:Show()
        elseif texture then
            art:SetTexture(texture)
            if art.SetTexCoord and background.GetTexCoord then art:SetTexCoord(background:GetTexCoord()) end
            art:Show()
        end
    elseif style == "legacy" and pane.auctionArt.SetTexCoord then
        -- Use the center of the legacy auction background inside the native inset.
        pane.auctionArt:SetTexture("Interface\\AuctionFrame\\UI-AuctionFrame-Browse-Top")
        pane.auctionArt:SetTexCoord(0, 1, 0.5, 0.94)
        pane.auctionArt:Show()
    end
    local headingY = dialog and -30 or -5
    pane.qtyHeading:SetPoint("TOPLEFT", 30, headingY)
    pane.materialHeading:SetPoint("TOPLEFT", 63, headingY)
    pane.costHeading:SetPoint("TOPRIGHT", -(SHOPPING_ACTION_WIDTH + 23), headingY)
    pane.list:SetPoint("TOPLEFT", 7, dialog and -SHOPPING_HEADER_HEIGHT or -23)
    for _, row in ipairs(pane.rows) do
        local nativeHighlight = style == "modern" and row.selection.SetAtlas and C_Texture and C_Texture.GetAtlasInfo
            and C_Texture.GetAtlasInfo("auctionhouse-ui-row-select") and C_Texture.GetAtlasInfo("auctionhouse-ui-row-highlight")
        row.divider:SetShown(style ~= "modern")
        if nativeHighlight then
            row.selection:SetAtlas("auctionhouse-ui-row-select")
            row.highlight:SetAtlas("auctionhouse-ui-row-highlight")
        else
            row.selection:SetColorTexture(0.58, 0.41, 0.17, dialog and 0.32 or 0.27)
            row.highlight:SetColorTexture(0.84, 0.67, 0.4, 0.15)
        end
        if row.selection.SetBlendMode then
            row.selection:SetBlendMode(nativeHighlight and "ADD" or "BLEND")
            row.highlight:SetBlendMode(nativeHighlight and "ADD" or "BLEND")
        end
    end
end

local function positionShopping(pane, anchor)
    if not anchor or pane.dragged then return end
    local host = pane.auctionShoppingHost
    UI.StyleAuctionShopping(pane, host)
    if host then
        local browse = host.browse
        local topAnchor, bottomAnchor = browse, browse
        local left, top, right, bottom = 3, -1, -3, 3
        local height = browse:GetHeight()
        if host.legacy then
            left, top, bottom = 186, -82, 36
            if _G.BrowseQualitySort and _G.BrowseScrollFrame then
                topAnchor, bottomAnchor = _G.BrowseQualitySort, _G.BrowseScrollFrame
                left, top, right, bottom = 0, 0, 0, 0
                height = topAnchor:GetHeight() + bottomAnchor:GetHeight() + 4
            end
        elseif browse.ItemList then
            topAnchor, bottomAnchor = browse.ItemList, browse.ItemList
            height = browse.ItemList:GetHeight()
        end
        local rows = math.floor(((height or 0) + top - bottom - 23
            - SHOPPING_FOOTER_HEIGHT - 22) / SHOPPING_ROW_HEIGHT)
        pane.maxRows = math.max(1, math.min(#pane.rows, rows))
        if pane.layoutAnchor ~= topAnchor then
            pane.layoutAnchor, pane.anchorSide = topAnchor, nil
            pane:ClearAllPoints()
            pane:SetPoint("TOPLEFT", topAnchor, "TOPLEFT", left, top)
            pane:SetPoint("BOTTOMRIGHT", bottomAnchor, "BOTTOMRIGHT", right, bottom)
        end
        return
    end
    if anchor == UIParent then
        if pane.layoutAnchor ~= anchor then
            pane.layoutAnchor, pane.anchorSide, pane.maxRows = anchor, nil, 6
            pane:SetWidth(385)
            pane:ClearAllPoints()
            pane:SetPoint("CENTER", UIParent, "CENTER")
        end
        return
    end
    local scale = anchor:GetEffectiveScale() / pane:GetEffectiveScale()
    local bottom = anchor.GetBottom and anchor:GetBottom() or anchor:GetTop() and anchor:GetTop() - anchor:GetHeight()
    local profession = UI.window and UI.window:IsVisible()
        or UI.nativeCraftingFrame and UI.nativeCraftingFrame:IsVisible() or UI.classicNative and UI.classicNative:IsVisible()
    local dockRows = bottom and math.floor((bottom * scale - SHOPPING_TAB_GAP - SHOPPING_HEADER_HEIGHT
        - SHOPPING_FOOTER_HEIGHT - 24) / SHOPPING_ROW_HEIGHT)
    local screenScale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local right, left = anchor:GetRight(), anchor:GetLeft()
    local sideWidth = 385
    local roomOnRight = not right or right * screenScale + sideWidth + 7 <= UIParent:GetWidth()
    local roomOnLeft = left and left * screenScale >= sideWidth + 7
    local dock = (profession or pane.besideAuctionResults and not (roomOnRight or roomOnLeft))
        and anchor == activeAuctionHouse() and dockRows and dockRows >= 2
    local width = dock and math.max(sideWidth, math.min(540, anchor:GetWidth() * scale)) or sideWidth
    local side = dock and "below" or "right"
    if not dock and not roomOnRight and roomOnLeft then side = "left" end
    pane.maxRows = dock and math.min(6, dockRows) or 6
    if pane.layoutAnchor == anchor and pane.anchorSide == side and pane:GetWidth() == width then return end
    pane.layoutAnchor, pane.anchorSide = anchor, side
    pane:SetWidth(width)
    pane:ClearAllPoints()
    if side == "below" then
        pane:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -SHOPPING_TAB_GAP)
    elseif side == "left" then
        pane:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -7, -82)
    else
        pane:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 7, -82)
    end
end

local function displayShoppingStatus(pane, text)
    local show = text and text ~= ""
    pane.status:SetText(text or "")
    pane.status:SetShown(not not show)
    local footer = SHOPPING_FOOTER_HEIGHT + (show and 16 or 0)
    pane.list:SetPoint("BOTTOMRIGHT", -7, footer)
    if not pane.auctionShoppingHost then
        pane:SetHeight(SHOPPING_HEADER_HEIGHT + math.max(2, pane.rowCount or 0) * SHOPPING_ROW_HEIGHT + 6 + footer)
    end
end

local function canQueueShopping(entry)
    return draftHasPurchaseLimit(entry) and entry.preview == UI.preview and canAcceptPreview()
end

local function shoppingBusy()
    return FC.Logistics.IsPurchaseBlocked()
end

function UI.IsShoppingOfferDelayed(reason)
    return reason == "busy" or reason == "otherSearch" or reason == "loading"
        or reason == "auctionNotReady" or reason == L.workflowBusy
end

local function prepareShoppingOffer(pane, group, need, key, explicit, review)
    pane.prepareKey, pane.preparing = key, true
    local ok, reason
    if need.groupRevision then ok, reason = FC.Logistics.PrepareGroupedAuction(group.members, explicit)
    else ok, reason = FC.Logistics.PrepareAuction(group.entry, need.toBuy, explicit, review) end
    pane.preparing = nil
    if not ok and (reason == "openAH" or reason == "combat" or UI.IsShoppingOfferDelayed(reason)) then
        pane.prepareKey = nil
    end
    return ok, reason
end

function UI.CanRefreshStockpileShopping(need)
    return need and need.stockpileCanRefresh == true and not need.stockpileCheckoutBlocked
        and type(FC.Logistics.RefreshStockpilePurchase) == "function"
end

local function canReviewAuctionPrice(entry, need)
    return need and not need.craftingOrder and not UI.CanRefreshStockpileShopping(need)
        and not need.stockpileNeedsNewQuote and not need.stockpileCheckoutBlocked
        and FC.Logistics.CanReviewAuctionPrice and FC.Logistics.CanReviewAuctionPrice(entry, need)
end

local function setShoppingAction(row, need, auctionOpen, busy, deferred, purchaseKey, stockpileRefresh)
    local auction = _G.FluxAuctionRestock
    local canSearch = auction and auction.PrepareLogisticsSearch
    local group = row.entry
    local label, action, offer, revision = L.shoppingFindItem
    local vendorPreferred = UI.ShoppingPrefersVendor(need)
    if group then
        local entry = group.entry
        local eligible = canBuyAuction(entry, need)
        local reviewable = not group.grouped and not group.vendorMerged and canReviewAuctionPrice(entry, need)
        if group.uncertain then
            label = L.uncertain
            if type(FC.Logistics.ResolveStockpileAcquisition) == "function" then action = "reviewStockpileAcquisition" end
        elseif group.pending or stockpileRefresh and stockpileRefresh.job == entry.job
            or deferred and deferred.requirement == UI.ShoppingRequirementKey(entry) then
            label = L.pending
        elseif group.quantity <= 0 then
            label = entry.procurementVendorPending and L.network.sendShipment
                or entry.procurementVendorSent and L.network.orderStatus.sent or L.reviseCollect
        elseif need and need.stockpileCheckoutBlocked then
            label = L.shoppingFindOffer
        elseif UI.CanRefreshStockpileShopping(need) then
            if auctionWaiting(need) then
                label = L.pending
            elseif eligible and need.ready and need.quote then
                label, action = L.shoppingBuyQuantity:format(need.quote.quantity), "buy"
                offer, revision = need.quote, auctionOfferRevision(entry, need)
            else
                label, action = L.shoppingFindOffer, "refreshStockpile"
            end
        elseif vendorPreferred or not auctionOpen and entry.requirement.kind == "vendor" then
            label = L.Vendor
        elseif auction and auction.ExecuteLogistics and canQueueShopping(entry) then
            label, action = L.queuePlan, "queue"
        elseif auction and auction.ExecuteLogistics and auction.PrepareLogistics and (eligible or reviewable)
            and (need.ready or need.craftingOrder or need.livePrice or group.key == purchaseKey or not group.offerFailed
                or not need.vendorCost or reviewable) then
            if auctionWaiting(need) then
                label = L.pending
            elseif need.ready and need.quote then
                label, action = L.shoppingBuyQuantity:format(need.quote.quantity), "buy"
                offer, revision = need.quote, auctionOfferRevision(entry, need)
            elseif (not eligible or group.offerFailed or need.livePrice) and reviewable then
                label, action = L.shoppingFindLiveOffer, "reviewQuote"
            else
                label, action = L.shoppingFindOffer, "quote"
            end
        elseif entry.stockpileDirect then
            label = L.shoppingFindOffer
        elseif canSearch then
            action = "search"
        end
    end
    row.actionKind = auctionOpen and not busy and action or nil
    row.quotedOffer, row.quoteRevision = offer, revision
    row.livePrice = need and not need.craftingOrder and need.livePrice == true
    row.action:SetText(label)
    row.action:SetEnabled(row.actionKind ~= nil)
    row.action:SetShown(group ~= nil)
    if row.price then
        local maximum = group and group.quantity > 0 and not group.entry.stockpileDirect and group.budget
        local vendor = group and need and need.vendorCost
            and (vendorPreferred or not group.entry.procurementKey
                and (group.offerFailed or not canBuyAuction(group.entry, need))) and need.vendorCost
        local live = group and group.marketPrice and group.marketPrice.totalCopper
        local showVendor = vendor and (vendorPreferred or not live or vendor <= live)
        local limit = need and (need.stockpileDisplayLimit or need.stockpileSpendingLimit)
        local noMaxPrice = need and need.stockpileHasNoMaxPrice == true
        local priceText
        if group and group.uncertain then
            local action = UI.GetUnconfirmedStockpileAuction(group.uncertain)
            local copper = action and (action.authorized and action.authorized.totalCopper or action.totalCopper)
            priceText = type(copper) == "number" and amount(copper) or ""
        else
            priceText = offer and amount(offer.totalCopper) or showVendor and L.shoppingVendorCost:format(amount(vendor))
                or live and amount(live)
                or not limit and maximum and L.shoppingBudget:format(amount(maximum)) or ""
        end
        local limitText = group and group.quantity > 0
            and (noMaxPrice and "No max price" or type(limit) == "number" and L.shoppingBudget:format(amount(limit))) or ""
        local separateLines = limitText ~= "" and priceText ~= ""
        row.price:SetText(priceText)
        row.price:SetPoint("RIGHT", -(SHOPPING_ACTION_WIDTH + 7), separateLines and 5 or 0)
        row.limit:SetText(limitText)
        row.limit:SetPoint("RIGHT", -(SHOPPING_ACTION_WIDTH + 7), separateLines and -5 or 0)
    end
end

local function updateShoppingRowActions(pane, selected, selectedNeed, auctionOpen)
    local busy = shoppingBusy()
    for _, row in ipairs(pane.rows) do
        local group = row.entry
        setShoppingAction(row, group == selected and selectedNeed or group and group.need,
            auctionOpen, busy, pane.deferredQuote, pane.purchaseKey, pane.stockpileRefresh)
    end
    if pane.primary then
        pane.primary.entry = selected
        setShoppingAction(pane.primary, selectedNeed or selected and selected.need,
            auctionOpen, busy, pane.deferredQuote, pane.purchaseKey, pane.stockpileRefresh)
    end
end

function UI.RetryShoppingOffer(pane, auction, refresh)
    if not pane.continueOffers or not C_Timer or not C_Timer.After then return end
    local wait = pane.offerRetry
    if not wait then
        wait = {selection = pane.selectionKey, attempts = 0}
        pane.offerRetry = wait
    end
    if wait.pending or wait.attempts >= 60 then return end
    wait.pending = true
    C_Timer.After(0.25, function()
        if pane.offerRetry ~= wait then return end
        wait.pending = nil
        if pane.selectionKey ~= wait.selection or not pane:IsVisible() or activeAuctionHouse() ~= auction then
            pane.offerRetry = nil
            return
        end
        wait.attempts = wait.attempts + 1
        refresh(pane)
    end)
end

local function refreshShoppingPane(pane, layoutOnly, displayOnly)
    if not pane or not pane:IsVisible() or pane.refreshing then return end
    pane.refreshing = true
    local maxRows = pane.maxRows
    positionShopping(pane, pane.anchor)
    -- Only a capacity change requires repainting the rows after a viewport event.
    if layoutOnly and pane.maxRows == maxRows then
        pane.refreshing = nil
        return
    end
    local previous = pane.entry
    if not displayOnly and previous and pane.prepareKey then
        local need = currentShoppingNeed(pane.group)
        if canBuyAuction(previous, need) and (not need.livePrice or pane.continueOffers)
            and pane.prepareKey == auctionOfferRevision(previous, need) then
            if recordAuctionFailure(pane, previous, need, need.reason) then pane.advance = true end
        end
    end
    local auctionOpen = activeAuctionHouse()
    local candidates, needs = shoppingEntries(pane.previewOnly, pane.preferred, pane.anchor == UIParent, pane.scope)
    local entries = groupAuctionEntries(candidates, pane.failedOffers, pane.preferred, needs, pane.failedGroups)
    if #entries == 0 then
        pane.notice, pane.prepareKey, pane.deferredQuote = nil, nil, nil
    end
    local index, nextIndex, automaticIndex, recoveryIndex, waitingIndex, purchaseIndex, canReviewAll
    for i, group in ipairs(entries) do
        if group.key == pane.selectionKey then index = i end
        local reviewable = not group.grouped and not group.vendorMerged and canReviewAuctionPrice(group.entry, group.need)
        group.autoReview = pane.continueOffers and not group.offerFailed and reviewable
        local automatic = not group.uncertain and not UI.CanRefreshStockpileShopping(group.need)
        if group.uncertain then recoveryIndex = recoveryIndex or i end
        canReviewAll = canReviewAll or automatic and (group.eligible or group.actionable or reviewable)
        if group.actionable or group.autoReview then
            nextIndex = nextIndex or i
            if automatic then automaticIndex = automaticIndex or i end
        end
        if pane.continueOffers and not waitingIndex and group.quantity > 0 and not group.entry.searchOnly
            and group.need and group.need.mailUsable == false then waitingIndex = i end
        if group.key == pane.purchaseKey and (group.quantity > 0 or group.pending) then purchaseIndex = i end
    end
    if purchaseIndex then
        index = purchaseIndex
    elseif pane.purchaseKey then
        -- Only a settled, fully covered item hands the shared button to the next material.
        pane.purchaseKey, pane.advance = nil, true
    end
    if not index and not pane.advance then pane.detail = nil end
    if not purchaseIndex then
        local current = entries[index]
        local vendorSelected = current and current.quantity > 0 and UI.ShoppingPrefersVendor(current.need)
        if not index or pane.advance and not (current.actionable or current.autoReview or current.pending or vendorSelected) then
            index = pane.continueOffers and automaticIndex or recoveryIndex or nextIndex
                or (pane.advance and waitingIndex) or index or 1
        end
    end
    local group, previousKey = entries[index], pane.selectionKey
    local entry = group and group.entry
    if not (group and group.pending) then pane.advance = nil end
    pane.itemID, pane.entries, pane.index, pane.entry = group and group.itemID, entries, index, entry
    pane.group, pane.selectionKey = group, group and group.key
    if pane.offerRetry and pane.offerRetry.selection ~= pane.selectionKey then pane.offerRetry = nil end
    local rowCount = math.min(pane.maxRows or #pane.rows, #entries)
    pane.rowCount = rowCount
    local lastOffset = math.max(0, #entries - rowCount)
    if not pane.scrolling and pane.detail and previousKey ~= pane.selectionKey
        and (index <= pane.offset or index > pane.offset + rowCount) then
        pane.offset = index - 1
    end
    pane.offset = math.max(0, math.min(pane.offset, lastOffset))
    pane.prev:SetShown(lastOffset > 0)
    pane.next:SetShown(lastOffset > 0)
    pane.prev:SetEnabled(pane.offset > 0)
    pane.next:SetEnabled(pane.offset < lastOffset)
    local hasShortage, budget, listedTotal = false, 0, 0
    for _, item in ipairs(entries) do
        if item.quantity > 0 and not item.uncertain then
            hasShortage = true
            local limit = item.budget
            if item.entry.stockpileDirect then limit = item.need and item.need.stockpileDisplayLimit end
            budget = budget and limit and budget + limit
            item.marketPrice = FC.Logistics.GetObservedAuctionPrice(item.itemID, item.quantity)
            local price = item.marketPrice
            listedTotal = listedTotal and price and price.complete and listedTotal + price.totalCopper or nil
        end
    end
    for i, row in ipairs(pane.rows) do
        local item = i <= rowCount and entries[i + pane.offset] or nil
        row.entry = item
        row:SetShown(item ~= nil)
        if item then
            row:SetPoint("TOPRIGHT", lastOffset > 0 and -21 or -4, -3 - (i - 1) * SHOPPING_ROW_HEIGHT)
            row.quantity:SetText(item.quantity > 0 and tostring(item.quantity) or "")
            local name, icon = itemInfo(item.itemID)
            row.icon:SetTexture(icon)
            row.name:SetText(name)
            local nameRight = -(SHOPPING_ACTION_WIDTH + (item.incoming > 0 and 154 or 86))
            local nameOffset = item.recipient and 5 or 0
            row.name:SetPoint("LEFT", 53, nameOffset)
            row.name:SetPoint("RIGHT", nameRight, nameOffset)
            row.recipient:SetShown(item.recipient ~= nil)
            row.recipient:SetText(item.recipient and L.shoppingMailTo:format(item.recipient) or "")
            row.recipient:SetPoint("RIGHT", nameRight, -6)
            local vendorDelivery = item.quantity == 0 and (item.entry.procurementVendorPending or item.entry.procurementVendorSent)
            row.incoming:SetText(not vendorDelivery and item.incoming > 0 and L.shoppingIncoming:format(item.incoming) or "")
            row.selection:SetShown(not not (pane.detail and item == group))
        end
    end
    pane.empty:SetShown(group == nil)
    local need = pane.detail and currentShoppingNeed(group)
    local eligible = canBuyAuction(entry, need)
    local review = not eligible and group and group.autoReview and need and canReviewAuctionPrice(entry, need)
    local mayPrepare = eligible or review
    local statusNeed = need or group and group.need
    local vendorSelected = group and group.quantity > 0 and UI.ShoppingPrefersVendor(statusNeed)
    local vendorDelivery = group and group.quantity == 0 and (entry.procurementVendorPending or entry.procurementVendorSent)
    local auction = _G.FluxAuctionRestock
    local canQueue = auctionOpen and auction and auction.ExecuteLogistics and pane.detail and group and group.quantity > 0
        and canQueueShopping(entry)
    local uncertain = group and group.uncertain
    local status = (pane.detail or vendorSelected or vendorDelivery or uncertain) and (canQueue and L.shoppingQueueBeforeBuy
        or shoppingStatus(group, entry, statusNeed, auctionOpen))
    displayShoppingStatus(pane, (vendorSelected or vendorDelivery or uncertain) and status or pane.notice or status)
    local canSearchList = auctionOpen and auctionatorListAvailable()
    updateShoppingRowActions(pane, group, need, auctionOpen)
    pane.budgetText:SetText(hasShortage and (listedTotal and L.shoppingListedTotal:format(amount(listedTotal))
        or budget and L.shoppingBudgetLabel:format(L.shoppingBudget:format(amount(budget)))) or "")
    pane.search:SetText(canSearchList and L.auctionatorButton or L.searchAuction)
    local compare = canSearchList and (hasShortage or #shoppingPriceItems(pane) > 0)
    pane.search:SetShown(not not (compare or auctionOpen and group and auction and auction.PrepareLogisticsSearch))
    pane.search:SetEnabled(not not (compare or not canSearchList and group and not group.uncertain and group.quantity > 0))
    pane.reviewAll:SetShown(not not (auctionOpen and not pane.previewOnly and auction and auction.PrepareLogistics and canReviewAll))
    pane.reviewAll:SetEnabled(not shoppingBusy())
    pane.refreshing = nil

    if displayOnly or not (auctionOpen and auction and auction.PrepareLogistics and mayPrepare) or pane.externalSearch
        or pane.besideAuctionResults or pane.preparing
        or pane.purchasing or pane.deferredQuote or need.livePrice and not pane.continueOffers then return end
    local key = auctionOfferRevision(entry, need)
    if need.ready then pane.offerRetry, pane.prepareKey = nil, key; return end
    if auctionWaiting(need) then pane.prepareKey = key; return end
    if UI.CanRefreshStockpileShopping(need) then return end
    if pane.continueOffers and pane.prepareKey == key and UI.IsShoppingOfferDelayed(need.reason) then
        pane.prepareKey = nil
        UI.RetryShoppingOffer(pane, auctionOpen, refreshShoppingPane)
        return
    end
    if pane.prepareKey == key or pane.failedOffers[UI.ShoppingRequirementKey(entry)] == key then return end
    if pane.offerRetry and pane.offerRetry.pending then return end
    if auctionatorSearchRunning() or shoppingBusy() then
        UI.RetryShoppingOffer(pane, auctionOpen, refreshShoppingPane)
        return
    end
    local ok, reason = prepareShoppingOffer(pane, group, need, key, pane.ownerSession or pane.continueOffers, review)
    if not ok and UI.IsShoppingOfferDelayed(reason) then UI.RetryShoppingOffer(pane, auctionOpen, refreshShoppingPane) end
    if not ok and recordAuctionFailure(pane, entry, need, reason) then
        pane.advance = true
        C_Timer.After(0, function() refreshShoppingPane(pane) end)
    elseif pane.entry == entry then
        local current = currentShoppingNeed(group)
        local statusText = (UI.ShoppingPrefersVendor(current) or ok or not reason)
            and shoppingStatus(group, entry, current, auctionOpen) or UI.ShoppingAuctionFeedback(need, reason) or reason
        displayShoppingStatus(pane, statusText)
        updateShoppingRowActions(pane, group, current, auctionOpen)
    else
        C_Timer.After(0, function() refreshShoppingPane(pane) end)
    end
end

local function resetShopping(pane)
    pane.prepareKey, pane.externalSearch, pane.advance = nil, nil, nil
    pane.purchaseKey = nil
    pane.deferredQuote, pane.offerRetry, pane.stockpileRefresh = nil, nil, nil
    pane.detail, pane.notice, pane.itemID, pane.selectionKey = nil, nil, nil, nil
    pane.preferred, pane.previewOnly, pane.ownerSession, pane.continueOffers = nil, nil, nil, nil
    pane.group, pane.offset, pane.failedOffers, pane.failedGroups = nil, 0, {}, {}
end

local shoppingAnchorHooks = {}

local function showShopping(pane, anchor, itemID, previewOnly, preferred, scope)
    scope = scope or UI.AuctionShoppingScope(preferred)
    local changed = pane.previewOnly ~= previewOnly or pane.scope ~= scope
    local returning = not pane:IsShown() and pane.returnFromSearch == anchor and not changed
    local auction = _G.FluxAuctionRestock
    local previousOffer = pane.scope and pane.scope ~= scope and pane.prepareKey
        and auction and auction.Invalidate and not auction.ownsQuote and not auction.transaction
        and currentShoppingNeed(pane.group)
    pane.returnFromSearch = nil
    if not returning and (not pane:IsShown() or changed) then resetShopping(pane) end
    if returning then pane.prepareKey, pane.notice = nil, nil end
    pane.previewOnly, pane.scope = previewOnly, scope
    if previousOffer and (previousOffer.ready or previousOffer.phase == "searching" or previousOffer.phase == "classifying") then
        auction.Invalidate("changed")
    end
    local title = previewOnly and L.auctionRecipeShopping
        or scope == "stockpile" and L.auctionStockpileShopping or L.auctionCraftingShopping
    pane.title:SetText(title)
    local account = Flux and Flux.AccountInventory
    local inventoryAvailable = scope == "stockpile" and account and type(account.Open) == "function"
    pane.inventory:SetShown(not not inventoryAvailable)
    pane.title:ClearAllPoints()
    if inventoryAvailable then
        pane.title:SetPoint("LEFT", pane.header, "LEFT", 8, 0)
    else
        pane.title:SetPoint("CENTER")
    end
    pane.empty:SetText(scope == "stockpile" and L.auctionStockpileShoppingEmpty or L.auctionShoppingEmpty)
    if itemID then
        pane.itemID, pane.detail, pane.notice, pane.preferred = itemID, true, nil, preferred
        pane.selectionKey = preferred and preferred.procurementKey or itemID
        pane.prepareKey, pane.externalSearch, pane.advance = nil, nil, nil
        pane.deferredQuote, pane.offerRetry = nil, nil
    end
    local host = UI.GetNativeAuctionShoppingHost(anchor)
    pane.besideAuctionResults = host and (scope == "stockpile" or host.shoppingBesideResults)
    if scope == "stockpile" or host and not UI.IsNativeAuctionShoppingIdle(anchor, host) then host = nil end
    pane.materialHeading:SetText(host and title or L.shoppingMaterial)
    -- Native results can refresh during a managed offer lookup or purchase.
    -- Keep the embedded list until a native search explicitly takes over.
    if host then host.shoppingOwnsBrowse = true end
    if pane.auctionShoppingHost ~= host then
        pane.auctionShoppingHost, pane.layoutAnchor, pane.dragged = host, nil, nil
        local parent = host and host.browse or UIParent
        pane:SetParent(parent)
        pane:SetFrameStrata(host and (parent.GetFrameStrata and parent:GetFrameStrata() or "MEDIUM") or "DIALOG")
        pane:SetFrameLevel(parent:GetFrameLevel() + (host and 12 or 1))
        pane:SetMovable(not host)
    end
    if pane.anchor ~= anchor then
        pane.anchor = anchor
        pane.dragged = nil
        if anchor ~= UIParent and not shoppingAnchorHooks[anchor] then
            shoppingAnchorHooks[anchor] = true
            anchor:HookScript("OnHide", function(self)
                if pane.anchor == self then pane:Hide() end
            end)
        end
    end
    pane:Show()
    UI.UpdateNativeAuctionShoppingToggle(anchor)
    refreshShoppingPane(pane)
end

local function hideShopping(pane, auctionSearch, dismissed)
    if pane then
        if dismissed then
            pane.dismissedAuction = (pane.auctionShoppingHost or pane.besideAuctionResults) and pane.anchor or nil
        end
        pane.returnFromSearch = auctionSearch
        pane.deferredQuote = nil
        pane:Hide()
    end
end

local function coversAuction(pane, auction)
    if pane.auctionShoppingHost and pane.anchor == auction then return true end
    local referenceScale = UIParent:GetEffectiveScale()
    local auctionScale = auction:GetEffectiveScale() / referenceScale
    if pane.dragged then
        local paneScale = pane:GetEffectiveScale() / referenceScale
        local left, right = pane:GetLeft(), pane:GetRight()
        local auctionLeft, auctionRight = auction:GetLeft(), auction:GetRight()
        if not left or not right or not auctionLeft or not auctionRight
            or left * paneScale >= auctionRight * auctionScale or right * paneScale <= auctionLeft * auctionScale then return false end
        local bottom, auctionBottom = pane.GetBottom and pane:GetBottom(), auction.GetBottom and auction:GetBottom()
        local top, auctionTop = pane:GetTop(), auction:GetTop()
        return not (bottom and auctionTop and bottom * paneScale >= auctionTop * auctionScale
            or top and auctionBottom and top * paneScale <= auctionBottom * auctionScale)
    end
    if pane.anchor == auction and pane.anchorSide == "below" then return false end
    local width = pane:GetWidth() * pane:GetEffectiveScale() / referenceScale
    if pane.anchorSide == "left" then
        local left = auction:GetLeft()
        return left and left * auctionScale < width
    end
    local right = auction:GetRight()
    return right and right * auctionScale + width > UIParent:GetWidth()
end

function UI.ReviewStockpileAuctionResult(job, expectedAction)
    local stockpile, logistics = FC.Stockpile, FC.Logistics
    local action, requirement
    if stockpile and stockpile.GetUnconfirmedAuctionPurchase then
        action, requirement = stockpile.GetUnconfirmedAuctionPurchase(job)
    end
    if not (action and action == expectedAction and StaticPopupDialogs and StaticPopup_Show
        and logistics and logistics.ResolveStockpileAcquisition) then return false end
    local popup = "FLUXLOGISTICS_STOCKPILE_AUCTION_RESULT"
    StaticPopupDialogs[popup] = StaticPopupDialogs[popup] or {
        text = L.shoppingStockpileUncertain, button1 = RETRY or "Retry", button2 = CANCEL or "Cancel",
        timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function(_, data)
            if FC.Stockpile.GetUnconfirmedAuctionPurchase(data.job) ~= data.action then
                notify(L.offerChanged)
                return
            end
            local ok, reason = FC.Logistics.ResolveStockpileAcquisition(data.job, data.action)
            local pane = UI.auctionShopping
            if ok and pane and pane.scope == "stockpile" then
                pane.continueOffers, pane.prepareKey, pane.notice = nil, nil, nil
                refreshShoppingPane(pane)
            elseif not ok then notify(reason or L.offerChanged) end
        end,
    }
    local purchase = itemInfo(requirement.itemID)
    if type(action.quantity) == "number" and action.quantity > 0 then
        purchase = L.shoppingStockpileAttemptQuantity:format(action.quantity, purchase)
    end
    local copper = action.authorized and action.authorized.totalCopper or action.totalCopper
    if type(copper) == "number" and copper > 0 then purchase = purchase .. " · " .. amount(copper) end
    StaticPopup_Show(popup, purchase, nil, {job = job, action = action})
    return true
end

local function createShoppingPane()
    local name = "FluxLogisticsShoppingList"
    local pane = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    pane.rows = {}
    resetShopping(pane)
    pane:Hide()
    pane:HookScript("OnHide", function()
        pane.deferredQuote, pane.offerRetry, pane.stockpileRefresh = nil, nil, nil
        UI.UpdateNativeAuctionShoppingToggle(pane.anchor)
    end)
    pane:EnableMouse(true)
    pane:SetSize(385, 128)
    pane:SetClampedToScreen(true)
    pane:SetMovable(true)
    pane:SetFrameStrata("DIALOG")
    if not pane.SetBackdrop then
        pane.dialogBackground = pane:CreateTexture(nil, "BACKGROUND")
        pane.dialogBackground:SetAllPoints()
        pane.dialogBackground:SetColorTexture(0.09, 0.07, 0.05, 1)
    end
    pane.auctionBackground = pane:CreateTexture(nil, "BACKGROUND", nil, -2)
    pane.auctionBackground:SetAllPoints()
    pane.auctionBackground:SetColorTexture(0.055, 0.055, 0.055, 1)
    pane.auctionArt = pane:CreateTexture(nil, "BACKGROUND", nil, -1)
    pane.auctionArt:SetAllPoints()
    pane.auctionColumns = pane:CreateTexture(nil, "BORDER")
    pane.auctionColumns:SetPoint("TOPLEFT", 3, -1)
    pane.auctionColumns:SetPoint("TOPRIGHT", -3, -1)
    pane.auctionColumns:SetHeight(19)
    if pane.auctionColumns.SetTexCoord then
        pane.auctionColumns:SetTexture("Interface\\FriendsFrame\\WhoFrame-ColumnTabs")
        pane.auctionColumns:SetTexCoord(0.078125, 0.90625, 0, 0.59375)
    else
        pane.auctionColumns:SetColorTexture(0.25, 0.23, 0.2, 1)
    end
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, name) end
    local header = CreateFrame("Frame", nil, pane)
    pane.header = header
    header:SetPoint("TOPLEFT", 5, -4)
    header:SetPoint("TOPRIGHT", -5, -4)
    header:SetHeight(24)
    tint(header, 0.21, 0.15, 0.08)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        if not pane.auctionShoppingHost then
            pane.dragged = true
            pane:StartMoving()
        end
    end)
    header:SetScript("OnDragStop", function()
        if not pane.auctionShoppingHost then pane:StopMovingOrSizing(); pane.dragged = true end
    end)
    pane.title = label(header, L.auctionShopping, "GameFontNormal")
    pane.title:SetPoint("CENTER")
    pane.qtyHeading = label(pane, L.shoppingQty, "GameFontHighlightSmall")
    pane.materialHeading = label(pane, L.shoppingMaterial, "GameFontHighlightSmall")
    pane.costHeading = label(pane, L.shoppingCost, "GameFontHighlightSmall")
    local close = CreateFrame("Button", nil, pane, "UIPanelCloseButton")
    pane.close = close
    close:SetSize(20, 20)
    close:SetPoint("TOPRIGHT", -1, -1)
    close:SetScript("OnClick", function() hideShopping(pane, nil, true) end)
    pane.inventory = button(header, L.network.accountInventory, 146, function()
        local account = Flux and Flux.AccountInventory
        if account and type(account.Open) == "function" and account.Open() then hideShopping(pane, nil, true) end
    end)
    pane.inventory:SetPoint("RIGHT", header, "RIGHT", -22, 0)
    pane.inventory:Hide()

    local function scroll(delta)
        pane.scrolling = true
        pane.offset = pane.offset + delta
        refreshShoppingPane(pane)
        pane.scrolling = nil
    end
    pane:EnableMouseWheel(true)
    pane:SetScript("OnMouseWheel", function(_, delta) scroll(delta > 0 and -1 or 1) end)

    local list = CreateFrame("Frame", nil, pane, BackdropTemplateMixin and "BackdropTemplate" or nil)
    pane.list = list
    list:SetPoint("TOPLEFT", 7, -SHOPPING_HEADER_HEIGHT)
    list:SetPoint("BOTTOMRIGHT", -7, SHOPPING_FOOTER_HEIGHT)
    if not list.SetBackdrop then
        list.dialogBackground = list:CreateTexture(nil, "BACKGROUND")
        list.dialogBackground:SetAllPoints()
        list.dialogBackground:SetColorTexture(0.035, 0.024, 0.015, 1)
    end
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta) scroll(delta > 0 and -1 or 1) end)
    pane.prev = button(list, "^", 17, function() scroll(-(pane.rowCount or #pane.rows)) end)
    pane.prev:SetSize(17, 17)
    pane.prev:SetPoint("TOPRIGHT", -2, -3)
    pane.next = button(list, "v", 17, function() scroll(pane.rowCount or #pane.rows) end)
    pane.next:SetSize(17, 17)
    pane.next:SetPoint("BOTTOMRIGHT", -2, 3)
    local function selectRow(group, keepFailedOffer)
        if pane.stockpileRefresh and pane.stockpileRefresh.job ~= group.entry.job then pane.stockpileRefresh = nil end
        if pane.purchaseKey ~= group.key then pane.purchaseKey = nil end
        pane.itemID, pane.selectionKey, pane.detail, pane.notice = group.itemID, group.key, true, nil
        pane.prepareKey, pane.externalSearch, pane.advance = nil, nil, nil
        pane.deferredQuote, pane.offerRetry = nil, nil
        local entry = group.entry
        pane.preferred = entry.shoppingBatch and entry or keepFailedOffer and entry.job and entry or nil
        if not keepFailedOffer then
            for _, member in ipairs(group.members) do pane.failedOffers[UI.ShoppingRequirementKey(member)] = nil end
        end
    end
    local function sameOffer(left, right)
        return left and right and left.quantity == right.quantity and left.totalCopper == right.totalCopper
    end
    local function prepareRowOffer(group, review)
        local entry = group and group.entry
        local need = currentShoppingNeed(group)
        if not need or UI.CanRefreshStockpileShopping(need) or need.ready or auctionWaiting(need) then return end
        if review then
            if not canReviewAuctionPrice(entry, need) then return end
        elseif not canBuyAuction(entry, need) then return end
        if auctionatorSearchRunning() then
            local wait = {anchor = activeAuctionHouse(), requirement = UI.ShoppingRequirementKey(entry)}
            pane.deferredQuote, pane.notice = wait, L.shoppingWaitingAuctionator
            local ticks = 0
            local function resume()
                if pane.deferredQuote ~= wait then return end
                if not pane:IsVisible() or activeAuctionHouse() ~= wait.anchor or not pane.entry
                    or UI.ShoppingRequirementKey(pane.entry) ~= wait.requirement then
                    pane.deferredQuote, pane.notice = nil, nil
                    if pane:IsVisible() then refreshShoppingPane(pane) end
                    return
                end
                if auctionatorSearchRunning() and ticks < 59 then
                    ticks = ticks + 1
                    C_Timer.After(0.25, resume)
                    return
                end
                pane.deferredQuote, pane.notice = nil, nil
                if auctionatorSearchRunning() then pane.notice = L.auctionFeedback.otherSearch
                elseif not shoppingBusy() then prepareRowOffer(pane.group, review) end
                refreshShoppingPane(pane)
            end
            C_Timer.After(0.25, resume)
            return
        end
        local ok, reason = prepareShoppingOffer(pane, group, need, auctionOfferRevision(entry, need), true, review)
        if not ok and reason then
            if not review and recordAuctionFailure(pane, entry, need, reason) then pane.advance = true end
            pane.notice = UI.ShoppingAuctionFeedback(need, reason) or reason
        end
    end
    local function refreshStockpileRow(group, auction)
        local entry = group.entry
        local need = currentShoppingNeed(group)
        if not UI.CanRefreshStockpileShopping(need) or pane.stockpileRefresh then return end
        local refresh = {job = entry.job}
        pane.stockpileRefresh = refresh
        local function complete(replacement, reason)
            if pane.stockpileRefresh ~= refresh then return end
            pane.stockpileRefresh = nil
            if not pane:IsVisible() or pane.scope ~= "stockpile" or activeAuctionHouse() ~= auction
                or pane.anchor ~= auction then return end
            if replacement then
                pane.failedOffers[UI.ShoppingRequirementKey(entry)] = nil
                pane.failedGroups[group.itemID] = nil
                local opened, openReason = UI.OpenAuctionShopping(auction, {
                    jobId = replacement.id, id = entry.id, itemID = entry.itemID, planRevision = replacement.planRevision,
                }, "stockpile")
                if opened and not reason then return end
                reason = reason or openReason
            end
            pane.notice = UI.ShoppingAuctionFeedback(need, reason) or reason
            refreshShoppingPane(pane)
        end
        local started, reason = FC.Logistics.RefreshStockpilePurchase(entry.job, complete)
        if not started then complete(nil, reason) end
    end
    local function prepareNativeSearch(entry)
        if UI.GetUnconfirmedStockpileAuction(entry) then return end
        local auction = _G.FluxAuctionRestock
        local search = auction and auction.PrepareLogisticsSearch
        pane.externalSearch = true
        local opened, result
        if search and entry then opened, result = search(entry.itemID) end
        if not opened then pane.externalSearch = nil end
        pane.notice = opened and L.shoppingNativeReady:format(result) or result or L.auctionatorSearchUnavailable
    end
    local function runRowAction(row, pressed)
        local group, action = row.entry, row.actionKind
        local auctionHouse = activeAuctionHouse()
        if not (group and action and auctionHouse) or shoppingBusy() then return end
        local entry = group.entry
        if not pane.previewOnly and UI.AuctionShoppingScope(entry) ~= pane.scope then return end
        if pressed then
            if pressed.requirement ~= UI.ShoppingRequirementKey(entry) then return end
            local refreshOnly = pressed.action == "buy" and (action == "quote" or action == "reviewQuote")
            if not refreshOnly and (pressed.action ~= action or pressed.revision ~= row.quoteRevision
                or pressed.offer and not sameOffer(pressed.offer, row.quotedOffer)) then return end
        end
        if action == "buy" then
            local need = currentShoppingNeed(group)
            if not (canBuyAuction(entry, need) and need.ready and sameOffer(need.quote, row.quotedOffer)
                and auctionOfferRevision(entry, need) == row.quoteRevision) then
                local review = row.livePrice
                selectRow(group, review)
                prepareRowOffer(group, review)
                refreshShoppingPane(pane)
                return
            end
            pane.notice, pane.externalSearch = nil, nil
            if auctionHouse == _G.AuctionHouseFrame then
                pane.purchaseKey, pane.selectionKey, pane.detail = group.key, group.key, true
            end
            pane.advance = true
            pane.prepareKey = row.quoteRevision
            local continued = pane.continueOffers
            pane.continueOffers, pane.purchasing = true, true
            local ok, reason
            if need.groupRevision then ok, reason = FC.Logistics.BuyGroupedAuction(group.members, need.quote)
            else ok, reason = FC.Logistics.BuyAuction(entry, need.toBuy, need.quote) end
            pane.purchasing = nil
            if not ok then
                pane.continueOffers = continued
                recordAuctionFailure(pane, entry, need, reason)
            end
            if reason and not ok then pane.notice = UI.ShoppingAuctionFeedback(need, reason) or reason end
            refreshShoppingPane(pane)
            return
        end
        local reviewPrice = not group.grouped and (action == "reviewQuote" or action == "quote" and pane.externalSearch
            and canReviewAuctionPrice(entry, FC.Logistics.GetAuctionNeed(entry)))
        selectRow(group, reviewPrice or action == "search")
        if row == pane.primary and auctionHouse == _G.AuctionHouseFrame
            and (action == "quote" or action == "reviewQuote") then
            pane.purchaseKey = group.key
        end
        if action == "refreshStockpile" then
            refreshStockpileRow(group, auctionHouse)
            refreshShoppingPane(pane)
        elseif action == "reviewStockpileAcquisition" then
            UI.ReviewStockpileAuctionResult(entry.job, UI.GetUnconfirmedStockpileAuction(entry))
        elseif action == "queue" then
            local job, reason = acceptPlan(entry)
            if job and pane.entry and pane.entry.job == job and pane.entry.id == entry.id then
                prepareRowOffer(pane.group)
            elseif not job and reason then
                pane.notice = reason
            end
            refreshShoppingPane(pane)
        elseif action == "search" then
            prepareNativeSearch(entry)
            refreshShoppingPane(pane)
        else
            prepareRowOffer(group, reviewPrice)
            refreshShoppingPane(pane)
        end
    end
    local function shoppingButton(parent, row, width)
        local control = button(parent, L.shoppingFindItem, width, function(self)
            local pressed = self.pressed
            self.pressed = nil
            runRowAction(row, pressed)
        end)
        control:RegisterForClicks("LeftButtonUp")
        control:SetScript("OnMouseDown", function(self, mouse)
            if mouse == "LeftButton" and row.entry then
                self.pressed = {requirement = UI.ShoppingRequirementKey(row.entry.entry), action = row.actionKind,
                    revision = row.quoteRevision, offer = row.quotedOffer}
            end
        end)
        return control
    end
    for i = 1, 16 do
        local row = CreateFrame("Button", nil, list)
        row:SetHeight(SHOPPING_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", 4, -3 - (i - 1) * SHOPPING_ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", -4, -3 - (i - 1) * SHOPPING_ROW_HEIGHT)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetPoint("LEFT", 3, 0)
        row.icon:SetSize(19, 19)
        row.quantity = label(row)
        row.quantity:SetPoint("LEFT", 23, 0)
        row.quantity:SetWidth(27)
        row.quantity:SetJustifyH("RIGHT")
        row.name = label(row)
        row.name:SetPoint("LEFT", 53, 0)
        row.name:SetPoint("RIGHT", -4, 0)
        row.name:SetWordWrap(false)
        row.recipient = label(row, nil, "GameFontHighlightSmall")
        row.recipient:SetPoint("LEFT", 53, -6)
        row.recipient:SetWordWrap(false)
        row.recipient:SetTextColor(0.8, 0.73, 0.59)
        row.price = label(row)
        row.price:SetPoint("RIGHT", -(SHOPPING_ACTION_WIDTH + 7), 0)
        row.price:SetJustifyH("RIGHT")
        row.limit = label(row, nil, "GameFontHighlightSmall")
        row.limit:SetWidth(76)
        row.limit:SetWordWrap(false)
        row.limit:SetJustifyH("RIGHT")
        row.limit:SetTextColor(0.8, 0.73, 0.59)
        row.incoming = label(row)
        row.incoming:SetPoint("RIGHT", -(SHOPPING_ACTION_WIDTH + 86), 0)
        row.incoming:SetTextColor(0.8, 0.73, 0.59)
        row.action = shoppingButton(row, row, SHOPPING_ACTION_WIDTH)
        row.action:SetHeight(20)
        row.action:SetPoint("RIGHT", -3, 0)
        row.selection = row:CreateTexture(nil, "BACKGROUND")
        row.selection:SetAllPoints()
        row.selection:SetColorTexture(0.58, 0.41, 0.17, 0.32)
        local divider = row:CreateTexture(nil, "BORDER")
        row.divider = divider
        divider:SetPoint("BOTTOMLEFT", 1, 0)
        divider:SetPoint("BOTTOMRIGHT", -1, 0)
        divider:SetHeight(1)
        divider:SetColorTexture(0.43, 0.31, 0.15, 0.35)
        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        row.highlight = highlight
        highlight:SetAllPoints()
        highlight:SetColorTexture(0.84, 0.67, 0.4, 0.15)
        row:SetScript("OnClick", function(self)
            if not self.entry then return end
            local externalSearch = pane.externalSearch
            pane.failedGroups[self.entry.key] = nil
            selectRow(self.entry)
            pane.externalSearch = externalSearch
            refreshShoppingPane(pane)
        end)
        row:EnableMouseWheel(true)
        row:SetScript("OnMouseWheel", function(_, delta) scroll(delta > 0 and -1 or 1) end)
        row:SetScript("OnEnter", function(self)
            local group = self.entry
            if not group then return end
            tooltip(self, group.itemID)
        end)
        row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        pane.rows[i] = row
    end
    pane.empty = label(pane, L.auctionShoppingEmpty)
    pane.empty:SetPoint("TOPLEFT", list, "TOPLEFT", 7, -8)
    pane.empty:SetPoint("TOPRIGHT", list, "TOPRIGHT", -7, -8)
    pane.status = label(pane)
    pane.status:SetPoint("BOTTOMLEFT", 9, 29)
    pane.status:SetPoint("BOTTOMRIGHT", -8, 29)
    pane.status:SetWordWrap(false)
    pane.search = button(pane, L.auctionatorButton, 87, function()
        local auctionHouse = activeAuctionHouse()
        if not auctionHouse then return end
        if shoppingBusy() then displayShoppingStatus(pane, L.workflowBusy); return end
        pane.externalSearch = true
        pane.deferredQuote = nil
        pane.notice = nil
        refreshShoppingPane(pane)
        if not auctionatorListAvailable() then
            prepareNativeSearch(pane.entry)
            displayShoppingStatus(pane, pane.notice)
            return
        end
        local materials = shoppingPriceItems(pane)
        local opened, forwarded, skipped
        if #materials > 0 then opened, forwarded, skipped = FC.AuctionatorAdapter.SearchList(materials) end
        if opened then
            pane.notice = skipped and skipped > 0 and L.shoppingListPartial:format(skipped)
                or not forwarded and L.shoppingListExactOnly
            if pane.notice then displayShoppingStatus(pane, pane.notice) end
            if coversAuction(pane, auctionHouse) then hideShopping(pane, auctionHouse)
            elseif C_Timer and C_Timer.After then
                C_Timer.After(0, function()
                    if pane:IsVisible() and pane.externalSearch and activeAuctionHouse() == auctionHouse
                        and coversAuction(pane, auctionHouse) then hideShopping(pane, auctionHouse) end
                end)
            end
        else
            pane.externalSearch = nil
            pane.notice = #materials > 0 and L.auctionatorSearchUnavailable or L.alreadyCovered
            displayShoppingStatus(pane, pane.notice)
        end
    end)
    pane.search:SetPoint("BOTTOMLEFT", 7, 4)
    pane.reviewAll = button(pane, L.shoppingReviewAll, 72, function()
        if not activeAuctionHouse() or shoppingBusy() then return end
        pane.purchaseKey, pane.selectionKey, pane.prepareKey, pane.preferred = nil, nil, nil, nil
        pane.externalSearch, pane.deferredQuote, pane.offerRetry, pane.notice = nil, nil, nil, nil
        pane.failedOffers, pane.failedGroups = {}, {}
        pane.continueOffers, pane.advance, pane.detail = true, true, true
        refreshShoppingPane(pane)
    end)
    pane.reviewAll:SetPoint("LEFT", pane.search, "RIGHT", 4, 0)
    pane.reviewAll:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.shoppingReviewAllHint)
        GameTooltip:Show()
    end)
    pane.reviewAll:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    pane.primary = {}
    pane.primary.action = shoppingButton(pane, pane.primary, 96)
    pane.primary.action:SetPoint("BOTTOMRIGHT", -7, 4)
    pane.budgetText = label(pane)
    pane.budgetText:SetPoint("LEFT", pane.reviewAll, "RIGHT", 4, 0)
    pane.budgetText:SetPoint("RIGHT", pane.primary.action, "LEFT", -4, 0)
    pane.budgetText:SetWordWrap(false)
    return pane
end

local function refreshShopping(layoutOnly)
    refreshShoppingPane(UI.auctionShopping, layoutOnly)
end

local function openShoppingAt(anchor, itemID, previewOnly, preferred, scope)
    if not UI.auctionShopping then UI.auctionShopping = createShoppingPane() end
    UI.auctionShopping.dismissedAuction = nil
    showShopping(UI.auctionShopping, anchor, itemID, previewOnly, preferred, scope)
end

function UI.OpenAuctionShopping(parent, selected, scope)
    parent = activeAuctionHouse() or parent
    if not parent or not parent:IsVisible() then return false, L.auctionFeedback.openAH end
    local preferred
    if selected then
        local function matches(entry)
            return entry.job.id == selected.jobId and entry.id == selected.id and entry.itemID == selected.itemID
                and entry.job.planRevision == selected.planRevision
                and (entry.procurementKey and entry.kind == "vendor" or FC.Logistics.IsAuctionShoppingEntry(entry))
        end
        for _, entry in ipairs(FC.Queue.GetRequirements()) do
            if matches(entry) then preferred = entry; break end
        end
        if not preferred then
            for _, entry in ipairs(FC.Logistics.GetAuctionShoppingEntries(nil, true)) do
                if entry.procurementKey and matches(entry) then preferred = entry; break end
            end
        end
        if not preferred then return false, L.alreadyCovered end
        if scope and scope ~= UI.AuctionShoppingScope(preferred) then return false, L.alreadyCovered end
        if preferred.job.status == "paused" then return false, L.paused end
        if selected.batch then
            local need = FC.Logistics.GetAuctionNeed(preferred, nil, {})
            local quantity = selected.quantity
            if not need or type(quantity) ~= "number" or quantity < 1 or quantity % 1 ~= 0
                or quantity > (need.toBuy or 0) then return false, L.offerChanged end
            preferred.shoppingBatch = {quantity = quantity, before = need.toBuy}
        end
    end
    openShoppingAt(parent, preferred and preferred.itemID, nil, preferred, scope)
    local auction = _G.FluxAuctionRestock
    if preferred and auction and auction.active and UI.auctionShopping then
        UI.auctionShopping.ownerSession = true
        refreshShoppingPane(UI.auctionShopping)
    end
    return true
end

local function shoppingAnchor()
    return activeAuctionHouse() or UI.window and UI.window:IsVisible() and (UI.nativeCraftingFrame or UI.classicDock or UI.window)
end

local function toggleShoppingList()
    local pane = UI.auctionShopping
    if pane and pane:IsVisible() and pane.scope == "crafting" then hideShopping(pane, nil, true)
    else
        if UI.IsQuantityPreviewPending() then refreshQuantity()
        elseif UI.recipeSelectionPending then UI.Refresh() end
        UI.OpenAuctionShopping(shoppingAnchor() or UIParent)
    end
end

updateRecipeAuctionator = function()
    local house, recipe = activeAuctionHouse(), selectedRecipe()
    if UI.recipeAuctionator then
        UI.recipeAuctionator:SetShown(not not (not UI.classicDetailMode and house and auctionatorListAvailable()))
        UI.recipeAuctionator:SetEnabled(not not recipe)
    end
    if UI.auctionPriceButton then
        UI.auctionPriceButton:SetShown(not not (not UI.classicDetailMode and house and FC.Logistics.HasAuctionPriceScan()))
        UI.auctionPriceButton:SetEnabled(not not (house and recipe and not UI.auctionPriceScan))
    end
    if UI.layoutToolbar then UI.layoutToolbar(UI.plan:GetWidth()) end
end

local function checkAuctionPrices()
    if UI.IsQuantityPreviewPending() then refreshQuantity() end
    if not activeAuctionHouse() or UI.auctionPriceScan or not FC.Logistics.HasAuctionPriceScan() then return end
    if UI.job then
        if not UI.job.rootRecipeId or UI.job.goal and UI.job.goal.demandId then return end
        if not draftRemaining(UI.job) then return end
    end
    local args, reason = buildArgs()
    if not args then notify(reason); return end
    local scan = {recipe = UI.selectedRecipeId, replaces = UI.replaces}
    UI.auctionPriceScan = scan
    local ok, status = FC.Logistics.ScanAuctionPrices(args, function(found, incomplete, failure)
        if UI.auctionPriceScan ~= scan then return end
        UI.auctionPriceScan = nil
        if not UI.job and UI.selectedRecipeId == scan.recipe and UI.replaces == scan.replaces then
            if found then
                UI.Refresh()
                notify(incomplete and L.auctionPricesPartial or L.auctionPricesReady)
            else notify(L.auctionFeedback[failure] or failure or L.auctionFeedback.noOffer) end
        end
        inspect()
    end)
    if not ok then
        UI.auctionPriceScan = nil
        notify(L.auctionFeedback[status] or status)
    elseif UI.auctionPriceScan == scan then notify(L.auctionCheckingPrices) end
    inspect()
end

local function searchCurrentRecipe()
    if UI.IsQuantityPreviewPending() then refreshQuantity() end
    local recipe, auction = selectedRecipe(), activeAuctionHouse()
    if not recipe or not auction or not auctionatorListAvailable() then return end
    if shoppingBusy() then notify(L.workflowBusy); return end
    local plan = UI.job or UI.preview
    local inputs, output = {}, 0
    for _, candidate in ipairs(plan and plan.tasks or {}) do
        if candidate.recipeId == recipe.id and candidate.outputItemID == recipe.outputItemID then
            output = output + (candidate.outputQuantity or candidate.executions * candidate.yield)
            for _, input in ipairs(candidate.inputs or {}) do inputs[#inputs + 1] = input end
        end
    end
    if output == 0 then
        if plan and plan.inspectionOnly and plan.rootRecipeId == recipe.id and plan.tree and plan.summary then
            -- A blocked recipe can still have a priced graph with exact inputs.
            output = plan.summary.output
            for _, reagent in ipairs(plan.tree.children or {}) do
                inputs[#inputs + 1] = {itemID = reagent.itemID, quantity = reagent.required}
            end
        else
            output = recipe.yield or 1
            local choice = recipe.reagentChoices and recipe.reagentChoices[1]
            inputs = choice and choice.reagents or recipe.reagents or {}
        end
    end
    local materials, byItem = {}, {}
    local function add(itemID, quantity)
        if not itemID or not quantity or quantity < 1 then return end
        local term = byItem[itemID]
        if term then term.quantity = term.quantity + quantity
        else
            term = {itemID = itemID, quantity = quantity}
            byItem[itemID] = term
            materials[#materials + 1] = term
        end
    end
    add(recipe.outputItemID, output)
    local tree = plan and plan.rootRecipeId == recipe.id and plan.tree
    if tree and tree.children and #tree.children > 0 then
        local function addChildren(node)
            for _, child in ipairs(node.children or {}) do
                add(child.itemID, child.required)
                addChildren(child)
            end
        end
        addChildren(tree)
    else
        for _, input in ipairs(inputs) do add(input.itemID, input.quantity) end
    end
    -- Unselected production routes supply comparison prices without a buy quantity.
    for _, itemID in ipairs(FC.Logistics.GetRecipePriceItems(recipe.id, recipe.outputItemID) or {}) do
        if not byItem[itemID] then materials[#materials + 1] = {itemID = itemID} end
    end
    local pane = UI.auctionShopping
    if pane then pane.externalSearch = true end
    local opened, forwarded, skipped = FC.AuctionatorAdapter.SearchList(materials)
    if opened then
        if pane and coversAuction(pane, auction) then hideShopping(pane, auction) end
        if skipped and skipped > 0 then notify(L.shoppingListPartial:format(skipped))
        elseif not forwarded then notify(L.shoppingListExactOnly) end
    else
        if pane then pane.externalSearch = nil end
        notify(L.auctionatorSearchUnavailable)
    end
end

function UI.PositionNativeAuctionShoppingToggle(auction, host)
    local toggle = host.toggle
    if not toggle then return end
    local search = host.search
    local filter = not host.legacy and auction.SearchBar and auction.SearchBar.FilterButton
    local left = filter and filter:IsVisible() and filter:GetLeft()
    local right = search and search:IsVisible() and search:GetRight()
    local gap = left and right and math.floor(left - right - 8)
    local searchRow = gap and gap >= 86
    local close = auction.CloseButton or host.legacy and _G.AuctionFrameCloseButton
    local anchor = searchRow and filter or close or auction
    local width = searchRow and math.min(104, gap) or 110
    if host.toggleAnchor ~= anchor or host.toggleWidth ~= width then
        host.toggleAnchor, host.toggleWidth = anchor, width
        toggle:ClearAllPoints()
        toggle:SetSize(width, searchRow and 20 or 18)
        if searchRow or close then toggle:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
        else toggle:SetPoint("TOPRIGHT", auction, "TOPRIGHT", -28, -3) end
    end
    toggle:Show()
    if host.stockpileList then UI.PositionAuctionStockpileButtons(auction, host) end
end

function UI.PositionAuctionStockpileButtons(auction, host)
    local title = auction.TitleText or auction.TitleContainer and auction.TitleContainer.TitleText
    local titleWidth = title and title.GetStringWidth and title:GetStringWidth() or 0
    local auctionLeft = auction:GetLeft()
    local titleCenter = title and title.GetCenter and title:GetCenter()
    local center = titleCenter and auctionLeft and titleCenter - auctionLeft or auction:GetWidth() / 2
    -- Reserve the portrait and keep these launchers away from the native title,
    -- search strip, close button and Auctionator's bottom tabs.
    local left, menuWidth = 66, 146
    local portrait = auction.PortraitContainer or host.legacy and _G.AuctionFramePortrait
    local portraitRight = portrait and portrait.GetRight and portrait:GetRight()
    if portraitRight and auctionLeft then left = math.max(left, portraitRight - auctionLeft + 6) end
    local available = center - math.max(60, titleWidth / 2) - left - 12
    local showPair = available >= host.stockpile:GetWidth() + host.stockpileList:GetWidth() + 4
    local dropdown = _G.FluxBlizzardDropdown
    if not showPair and available >= menuWidth + 4 and dropdown and dropdown.Create and not host.stockpileMenu then
        local name = auction:GetName()
        local menu = dropdown.Create(auction, name and name .. "FluxLogisticsStockpileMenu", menuWidth, {stretch = true})
        menu:SetSize(menuWidth, 18)
        menu:SetPoint("TOPLEFT", auction, "TOPLEFT", left, -3)
        menu:SetFrameStrata("DIALOG")
        menu:SetFrameLevel(auction:GetFrameLevel() + 20)
        menu:FluxSetText(L.auctionStockpile)
        menu:FluxSetMenu(function()
            local pane = UI.auctionShopping
            return {
                {text = L.auctionStockpile, func = function() UI.OpenNativeAuctionStockpile(auction) end},
                {text = pane and pane.anchor == auction and pane:IsVisible() and pane.scope == "stockpile"
                    and L.closeAuctionStockpileList or L.auctionStockpileShopping,
                    func = function() UI.ToggleNativeAuctionList(auction, host, "stockpile") end},
            }
        end)
        host.stockpileMenu = menu
    end
    if host.stockpileLeft ~= left then
        host.stockpileLeft = left
        host.stockpile:ClearAllPoints()
        host.stockpile:SetPoint("TOPLEFT", auction, "TOPLEFT", left, -3)
        if host.stockpileMenu then
            host.stockpileMenu:ClearAllPoints()
            host.stockpileMenu:SetPoint("TOPLEFT", auction, "TOPLEFT", left, -3)
        end
    end
    host.stockpile:SetShown(showPair)
    host.stockpileList:SetShown(showPair)
    if host.stockpileMenu then host.stockpileMenu:SetShown(not showPair and available >= menuWidth + 4) end
end

function UI.IsAuctionNavigationBlocked(auction)
    return InCombatLockdown and InCombatLockdown() or shoppingBusy()
        or auction.BuyDialog and auction.BuyDialog:IsVisible()
        or auction.DialogOverlay and auction.DialogOverlay:IsVisible()
        or StaticPopup_Visible and (StaticPopup_Visible("BUYOUT_AUCTION") or StaticPopup_Visible("BID_AUCTION")
            or StaticPopup_Visible("PURCHASE_AUCTION_UNIQUE"))
end

function UI.ToggleNativeAuctionList(auction, host, scope)
    if activeAuctionHouse() ~= auction then return end
    local shopping = UI.auctionShopping
    if shopping and shopping.anchor == auction and shopping:IsVisible() and shopping.scope == scope then
        hideShopping(shopping, auction)
        shopping.dismissedAuction = auction
    elseif not UI.IsAuctionNavigationBlocked(auction) then
        if scope == "stockpile" or UI.ClearNativeAuctionShoppingSearch(auction, host) then
            if shopping then shopping.externalSearch = nil end
            UI.OpenAuctionShopping(auction, nil, scope)
        end
    end
end

function UI.OpenNativeAuctionStockpile(auction)
    if activeAuctionHouse() ~= auction or UI.IsAuctionNavigationBlocked(auction) then return end
    local account = Flux and Flux.AccountInventory
    if account and type(account.OpenStockpile) == "function" and account.OpenStockpile(nil, auction) then return end
    local stockpile = FC.Stockpile
    if stockpile and stockpile.Open then stockpile.Open() end
end

function UI.AttachNativeAuctionStockpile(auction, host)
    if host.stockpile or not (FC.Stockpile and FC.Stockpile.Open) then return end
    host.stockpileList = button(auction, L.auctionStockpileListButton, 114, function()
        UI.ToggleNativeAuctionList(auction, host, "stockpile")
    end)
    host.stockpile = button(auction, L.auctionStockpile, 99, function()
        UI.OpenNativeAuctionStockpile(auction)
    end)
    for _, control in ipairs({host.stockpileList, host.stockpile}) do
        control:SetHeight(18)
        control:SetFrameStrata("DIALOG")
        control:SetFrameLevel(auction:GetFrameLevel() + 20)
    end
    host.stockpileList:SetPoint("LEFT", host.stockpile, "RIGHT", 4, 0)
end

local function openQueuedShopping()
    local auction = activeAuctionHouse()
    local pane = UI.auctionShopping
    local host = UI.GetNativeAuctionShoppingHost(auction)
    if host then
        if not host.toggle then
            host.toggle = button(auction, L.auctionShopping, 110, function()
                UI.ToggleNativeAuctionList(auction, host, "crafting")
            end)
            -- The native window artwork can sit above an ordinary child at
            -- the auction frame's default level, especially on Forever.
            host.toggle:SetFrameStrata("DIALOG")
            host.toggle:SetFrameLevel(auction:GetFrameLevel() + 20)
        end
        UI.AttachNativeAuctionStockpile(auction, host)
        UI.PositionNativeAuctionShoppingToggle(auction, host)
        if not host.watching then
            host.watching = true
            local function sync()
                if host.syncPending then return end
                host.syncPending = true
                C_Timer.After(0, function()
                    host.syncPending = nil
                    if activeAuctionHouse() == auction then openQueuedShopping() end
                end)
            end
            host.browse:HookScript("OnShow", sync)
            host.browse:HookScript("OnHide", sync)
            host.browse:HookScript("OnSizeChanged", sync)
            auction:HookScript("OnSizeChanged", sync)
            local filter = auction.SearchBar and auction.SearchBar.FilterButton
            if filter and filter.HookScript then
                filter:HookScript("OnShow", sync)
                filter:HookScript("OnHide", sync)
                filter:HookScript("OnSizeChanged", sync)
            end
            if host.search and host.search.HookScript then
                host.search:HookScript("OnTextChanged", sync)
                host.search:HookScript("OnSizeChanged", sync)
            end
            auction:HookScript("OnHide", function()
                host.searchStarted, host.favoritesSelected, host.shoppingOwnsBrowse = nil, nil, nil
                host.shoppingBesideResults = nil
                local shopping = UI.auctionShopping
                if shopping then
                    if shopping.dismissedAuction == auction then shopping.dismissedAuction = nil end
                    if shopping.anchor == auction then shopping.returnFromSearch = nil end
                end
            end)
            if hooksecurefunc then
                local function onBrowseSearch(text)
                    local shopping = UI.auctionShopping
                    if shopping and shopping.anchor == auction and shopping:IsShown() then
                        -- An offer lookup can call into the native browse UI.
                        if shopping.preparing or shopping.purchasing then return end
                        host.shoppingBesideResults = UI.HasNativeAuctionSearchText(text)
                        shopping.notice = nil
                    else
                        host.shoppingBesideResults = nil
                    end
                    host.searchStarted, host.shoppingOwnsBrowse = true, nil
                    sync()
                end
                if host.legacy then
                    if type(_G.AuctionFrameBrowse_Search) == "function" then
                        hooksecurefunc("AuctionFrameBrowse_Search", function()
                            onBrowseSearch(host.search and host.search:GetText())
                        end)
                    end
                    if type(_G.AuctionFrameBrowse_Reset) == "function" then
                        hooksecurefunc("AuctionFrameBrowse_Reset", function()
                            host.searchStarted, host.shoppingBesideResults = nil, nil
                            sync()
                        end)
                    end
                else
                    if type(auction.SendBrowseQuery) == "function" then
                        hooksecurefunc(auction, "SendBrowseQuery", function(_, text) onBrowseSearch(text) end)
                    end
                    if type(auction.SetDisplayMode) == "function" then hooksecurefunc(auction, "SetDisplayMode", sync) end
                    if type(auction.SetTitle) == "function" then hooksecurefunc(auction, "SetTitle", sync) end
                    if type(host.browse.Reset) == "function" then
                        hooksecurefunc(host.browse, "Reset", function()
                            host.favoritesSelected, host.shoppingBesideResults = nil, nil
                            sync()
                        end)
                    end
                    local bar = auction.SearchBar
                    if bar and type(bar.StartFavoritesSearch) == "function" then
                        hooksecurefunc(bar, "StartFavoritesSearch", function()
                            host.favoritesSelected, host.shoppingOwnsBrowse = true, nil
                            host.shoppingBesideResults = nil
                            sync()
                        end)
                    end
                end
            end
        end
        UI.UpdateNativeAuctionShoppingToggle(auction)
        if pane and pane.dismissedAuction == auction then return end
        if pane and pane.anchor == auction and pane.scope == "stockpile" and pane:IsShown() then
            refreshShoppingPane(pane, true)
            return
        end
        local besideResults = host.shoppingBesideResults and (host.browse:IsVisible()
            or auction.ItemBuyFrame and auction.ItemBuyFrame:IsVisible()
            or auction.CommoditiesBuyFrame and auction.CommoditiesBuyFrame:IsVisible())
        if not (besideResults or UI.IsNativeAuctionShoppingIdle(auction, host)) then
            if pane and pane.anchor == auction and (pane.auctionShoppingHost or pane.besideAuctionResults)
                and pane:IsShown() then hideShopping(pane, auction) end
            return
        end
        if pane and pane.anchor == auction and (pane:IsShown() or pane.returnFromSearch == auction) then
            showShopping(pane, auction, nil, pane.previewOnly, nil, pane.scope)
            return
        end
    end
    if auction and (pane and pane:IsVisible() or #groupAuctionEntries(queueAuctionEntries(), {}) > 0) then
        UI.OpenAuctionShopping(auction, nil, pane and pane:IsVisible() and pane.scope or nil)
    elseif pane and pane:IsVisible() and pane.previewOnly then
        UI.OpenAuctionShopping(pane.anchor)
    end
end

do
    local watchedAuctions = setmetatable({}, {__mode = "k"})
    function UI.WatchNativeAuctionShopping()
        for _, frameName in ipairs({"AuctionHouseFrame", "AuctionFrame"}) do
            local auction = _G[frameName]
            if auction and auction.HookScript and not watchedAuctions[auction] then
                watchedAuctions[auction] = true
                auction:HookScript("OnShow", function()
                    C_Timer.After(0, function()
                        if activeAuctionHouse() == auction then openQueuedShopping() end
                    end)
                end)
            end
        end
    end
end

local function selectedAcquisition()
    local entry = UI.requirement
    if entry and (entry.job ~= UI.job or entry.job.status ~= "queued"
        or FC.Queue.AcquisitionRemaining(entry.job, entry.requirement) <= 0) then
        UI.requirement = nil
    elseif UI.GetNetworkSupply(entry) then
        for _, current in ipairs(FC.Queue.GetRequirements(entry.job)) do
            if current.id == entry.id then UI.requirement = current; break end
        end
    end
    return UI.requirement
end

local function queueJobLabel(job, status)
    local recipe = job.rootRecipeId and FC.Catalog.Get(job.rootRecipeId)
    local profession = recipe and recipe.professionName
    if not profession then
        for _, task in ipairs(job.tasks or {}) do
            if task.recipeId == job.rootRecipeId then profession = task.professionName; break end
        end
    end
    local text = recipe and recipeName(recipe) or itemInfo(job.rootItemID)
    if profession and profession ~= "" then text = text .. L.queueProfession:format(profession) end
    if status and status ~= "queued" then text = text .. L.queueJobState:format(L[status] or status) end
    return text
end

local function hasUnconfirmedResult(job)
    return job and (job.status == "uncertain" or job.acquisition and job.acquisition.status == "uncertain")
end

local function blockedByUnconfirmedResult(job)
    if hasUnconfirmedResult(job) and (job.status == "uncertain" or not FC.Queue.CanCraftWithAcquisition(job)) then
        return true
    end
    local blocker = job and FC.Queue.GetBlockingCraft(job)
    return blocker and blocker.status == "uncertain"
end

local function canRetryBlockedCraft(job)
    return job and FC.Execution.CanRetryBlockedCraft and FC.Execution.CanRetryBlockedCraft(job)
end

local function canReplanFromBags(job)
    return job and FC.Execution.CanReplanFromBags and FC.Execution.CanReplanFromBags(job)
end

local function queueRecoveryJob()
    local stopped
    if activeQueueJob(UI.job) then
        if hasUnconfirmedResult(UI.job) then stopped = UI.job end
    else
        local job, task = FC.Queue.GetFirstInterruptedTask()
        if task and task.status == "uncertain" then stopped = job end
    end
    if stopped and not FC.Queue.NextReadyTask(UI.professionID) then return stopped end
end

local function renderQueueAction(hasJobs)
    local job = queueRecoveryJob()
    local recovery = job and FC.Execution.GetCarriedOutputRecovery and FC.Execution.GetCarriedOutputRecovery(job)
    UI.carriedRecovery, UI.carriedRecoveryJob = recovery, recovery and job or nil
    local canResume = canReplanFromBags(job)
    local recoveryID, recoveryName
    if not recovery and not canResume and job and FC.Execution.GetRecoveryProfession then
        recoveryID, recoveryName = FC.Execution.GetRecoveryProfession(job)
    end
    UI.recoveryProfession, UI.recoveryProfessionJob = recoveryName, recoveryID and job or nil
    local review = activeQueueJob(UI.job) and FC.Execution.GetYieldReview and FC.Execution.GetYieldReview(UI.job)
    UI.yieldReviewJob = review and UI.job
    local width = (UI.recoveryProfession or UI.yieldReviewJob) and 103 or 67
    if UI.process:GetWidth() ~= width then UI.process:SetWidth(width) end
    local caption = L.processShort
    if UI.recoveryProfession then caption = L.openRecoveryProfession
    elseif UI.yieldReviewJob then caption = L.reviewYield
    end
    UI.process:SetText(caption)
    if hasJobs ~= nil then UI.process:SetEnabled(hasJobs) end
    local proxy = UI.process.essenceClickProxy
    if proxy and proxy.Refresh then proxy.Refresh(UI.process, UI.process:IsEnabled()) end
end

local function queueJobState(job)
    if hasUnconfirmedResult(job) then return "uncertain" end
    if job.status == "running" then return "queued" end
    return job.status
end

local function fitsQueueGroup(group, job)
    if group.state ~= "queued" then return false end
    for _, member in ipairs(group.jobs) do
        if not FC.Queue.CanGroup(member, job) then return false end
    end
    return true
end

function UI.QueueRequestKey(crafter, itemID, requester, recipeId)
    if crafter and type(itemID) == "number" and requester then
        return ("%q/%d/%s:%s"):format(crafter, itemID, type(recipeId), tostring(recipeId))
    end
end

do
    local function readQueueJobRequest(job, forGrouping)
        local orders = FC.NetworkOrders
        local id = job.goal and job.goal.networkOrderID
        local read = id and orders and orders.Get
            and (forGrouping and type(orders) == "table" and rawget(orders, "GetQueueGroupOrder") or orders.Get)
        local order = read and read(id)
        if order and order.kind == "craft" and order.itemID == job.rootItemID then
            return order, UI.QueueRequestKey(order.sourceKey, order.itemID, order.requesterKey,
                order.recipeId or job.rootRecipeId)
        end
    end

    local function publicQueueJobRequest(job)
        return readQueueJobRequest(job)
    end

    UI.QueueJobRequest = publicQueueJobRequest

    function UI.GetQueueGroupOrder(job)
        if UI.QueueJobRequest ~= publicQueueJobRequest then return UI.QueueJobRequest(job) end
        return readQueueJobRequest(job, true)
    end
end

function UI.RecordQueueRecipient(group, key, name, quantity)
    if not key or type(quantity) ~= "number" or quantity <= 0 then return end
    group.recipients, group.recipientsByKey = group.recipients or {}, group.recipientsByKey or {}
    local recipient = group.recipientsByKey[key]
    if not recipient then
        recipient = {key = key, name = name or key, quantity = 0}
        group.recipientsByKey[key] = recipient
        group.recipients[#group.recipients + 1] = recipient
    end
    recipient.quantity = recipient.quantity + quantity
end

local function queueGroups()
    local groups, byItem, networkGroups = {}, {}, {}
    local displayAssignments
    local execution = FC.Execution
    local activeBatch = execution and execution.GetActiveBatch and execution.GetActiveBatch(true)
    for _, job in ipairs(FC.Queue.GetOpenJobs()) do
        if activeQueueJob(job) then
            local state = queueJobState(job)
            local item = tostring(job.rootItemID)
            local candidates = byItem[item] or {}
            local order, key = UI.GetQueueGroupOrder(job)
            local group = state == "queued" and key and networkGroups[key]
            if state == "queued" then
                if not key then
                    for _, candidate in ipairs(candidates) do
                        local compatible, merged = FC.Queue.MergeDisplayAssignments(
                            candidate.jobs[1], job, displayAssignments and displayAssignments[candidate])
                        if compatible then
                            group = candidate
                            if merged then
                                displayAssignments = displayAssignments or {}
                                displayAssignments[group] = merged
                            end
                            break
                        end
                    end
                end
            end
            if not group then
                group = {job = job, jobs = {}, count = 0, state = state, networkKey = key}
                groups[#groups + 1] = group
                if state == "queued" then
                    if key then networkGroups[key] = group
                    else
                        byItem[item] = candidates
                        candidates[#candidates + 1] = group
                    end
                end
            end
            group.jobs[#group.jobs + 1] = job
            group.count = group.count + (order and order.quantity or FC.Queue.VisibleOutstandingOutput(job))
            if order then
                local inventory = FC.NetworkInventory
                local actor = inventory and inventory.GetActor and inventory.GetActor(order.requesterKey)
                UI.RecordQueueRecipient(group, order.requesterKey, actor and actor.name, order.quantity)
            end
            if job == UI.job then group.job = job end
            if job.status == "running" and (not group.running or activeBatch and activeBatch.job == job) then group.running = job end
            if activeBatch and activeBatch.deliveryBatch and activeBatch.job == job then group.activeBatch = activeBatch end
        end
    end
    return groups, networkGroups
end

function UI.AppendAccountQueueRows(groups, networkGroups)
    for _, entry in ipairs(FC.Queue.GetAccountCraftQueue()) do
        local key = UI.QueueRequestKey(entry.ownerKey, entry.itemID, entry.requesterKey, entry.recipeId)
        local group = key and (entry.status == "queued" or entry.status == "running") and networkGroups[key]
        if not group then
            group = {remote = entry, count = 0, networkKey = key}
            groups[#groups + 1] = group
            if key and (entry.status == "queued" or entry.status == "running") then networkGroups[key] = group end
        end
        group.remoteMembers = group.remoteMembers or {}
        group.remoteMembers[#group.remoteMembers + 1] = entry
        group.count = group.count + (key and entry.requestedQuantity or entry.quantity)
        UI.RecordQueueRecipient(group, entry.requesterKey, entry.requesterName, entry.requestedQuantity or entry.quantity)
    end
end

function UI.QueueRecipientText(line)
    local text = {}
    for _, recipient in ipairs(line.recipients or {}) do
        text[#text + 1] = L.queueRecipientQuantity:format(recipient.quantity, recipient.name)
    end
    return #text > 0 and table.concat(text, "\n") or nil
end

function UI.KnownQueueCasts(casts)
    if type(casts) == "number" and casts >= 0 and casts < math.huge and casts % 1 == 0 then return casts end
end

local function requestedQueueCasts(entry)
    local casts = entry and UI.KnownQueueCasts(entry.requestedCasts)
    if casts and casts > 0 then return casts end
end

function UI.QueueGroupMaterials(line)
    local jobs, pending = line.jobs or {}, line.remoteMembers or {}
    if not line.networkKey or #jobs == 0 or #jobs + #pending < 2 then return end

    local totals, items = {}, {}
    local function addInputs(inputs, multiplier)
        for _, input in ipairs(inputs or {}) do
            local id, quantity = input.itemID, input.quantity
            if type(id) ~= "number" or type(quantity) ~= "number" or quantity <= 0 then return false end
            if not totals[id] then items[#items + 1] = id end
            totals[id] = (totals[id] or 0) + quantity * multiplier
        end
        return true
    end

    for _, job in ipairs(jobs) do
        for _, task in ipairs(job.tasks or {}) do
            -- Until all requests have accepted plans, only the final recipe's
            -- ingredients can be added without guessing at alternate sources.
            if #pending == 0 or task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then
                if not addInputs(task.inputs, 1) then return end
            end
        end
    end
    for _, member in ipairs(pending) do
        local recipe = member.current and FC.Catalog.Get(member.recipeId)
        if not recipe or recipe.learned ~= true or recipe.outputItemID ~= member.itemID
            or recipe.completeness ~= "complete" and recipe.completeness ~= true
            or type(recipe.yield) ~= "number" or recipe.yield < 1
            or type(recipe.reagents) ~= "table" or #(recipe.reagentChoices or {}) > 1 then return end
        local casts = requestedQueueCasts(member) or math.ceil((member.requestedQuantity or member.quantity) / recipe.yield)
        local choice = recipe.reagentChoices and recipe.reagentChoices[1]
        if not addInputs(choice and choice.reagents or recipe.reagents, casts) then return end
    end

    table.sort(items)
    local lines = {}
    for _, id in ipairs(items) do lines[#lines + 1] = L.queueRowTitle:format(totals[id], itemInfo(id)) end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

function UI.QueueRemoteCastSummary(group)
    if not group.remote then return end
    if #group.remoteMembers == 1 then return group.remote.castSummary end
    local summary = {total = 0, completed = 0, seconds = 0, untimed = 0}
    for _, member in ipairs(group.remoteMembers) do
        local counts = member.castSummary
        if not counts then return end
        summary.total, summary.completed = summary.total + counts.total, summary.completed + counts.completed
        summary.seconds, summary.untimed = summary.seconds + counts.seconds, summary.untimed + counts.untimed
    end
    return summary
end

local function queueCurrentStep(job, showCastDuration, group)
    if job.status == "invalidated" then return end
    local tasks = job.tasks or {}
    local function describe(owner, task, index, caption, planned)
        local recipe = FC.Catalog.Get(task.recipeId)
        local name = recipe and recipeName(recipe) or itemInfo(task.outputItemID)
        local remaining = planned or task.executions - FC.Queue.VisibleCompletedExecutions(task)
        local recovery = UI.carriedRecoveryJob == owner and UI.carriedRecovery
        if recovery and recovery.taskId == task.taskId then
            remaining, caption = recovery.remainingExecutions, L.queueResumeStep
        end
        local cast, waiting
        if task.status == "in_flight" and FC.Execution.GetActiveCast then
            cast, waiting = FC.Execution.GetActiveCast(owner, task)
        end
        local text = (waiting or remaining == 0) and L.queueVerifyingCraft:format(name) or caption:format(remaining, name)
        if cast and showCastDuration then text = L.queueCastDuration:format(text, (cast.endTimeMs - cast.startTimeMs) / 1000) end
        return L.queueStepPosition:format(index, #(owner.tasks or {}), text)
    end
    local nextCraft = UI.pendingQueueCraft
    local nextOwner = nextCraft and nextCraft.jobId == job.id and job
    if nextCraft and not nextOwner and group and group.jobs and not group.running then
        for _, member in ipairs(group.jobs) do
            if member.id == nextCraft.jobId then
                nextOwner = member
                break
            end
        end
    end
    local pending, ready
    for index, task in ipairs(tasks) do
        if task.status == "in_flight" or task.status == "uncertain" then
            local caption = task.status == "in_flight" and L.queueCraftingStep or L.queueStoppedStep
            local activeBatch = group and group.activeBatch
            local planned = activeBatch and activeBatch.task == task and activeBatch.total - activeBatch.completed or nil
            return describe(job, task, index, caption, planned)
        elseif task.status == "pending" then
            pending = pending or index
            if not ready and FC.Queue.CanProcess(job, task) then
                local logistics = FC.Logistics
                if not (logistics and logistics.ShouldAcquireBeforeCraft
                    and logistics.ShouldAcquireBeforeCraft(job, task)) then ready = index end
            end
        end
    end
    if nextOwner and nextOwner.status == "queued" and nextCraft.planRevision == nextOwner.planRevision then
        for index, task in ipairs(nextOwner.tasks or {}) do
            if task.status == "pending" and task.taskId == nextCraft.taskId then
                return describe(nextOwner, task, index, L.queueNextStep, nextCraft.quantity)
            end
        end
    end
    local queue = FC.Queue
    if group and group.networkKey and #(group.jobs or {}) + #(group.remoteMembers or {}) > 1
        and queue.NextReadyDeliveryTask and queue.CanStartDeliveryStage then
        local nextJob, nextTask = queue.NextReadyDeliveryTask(UI.professionID, job)
        if nextTask then
            local batch = queue.GetDeliveryCraftBatch(nextJob, nextTask)
            local casts
            if batch then
                casts = 0
                for _, member in ipairs(batch) do casts = casts + member.casts end
            end
            for index, task in ipairs(nextJob.tasks) do
                if task == nextTask then return describe(nextJob, task, index, L.queueNextStep, casts) end
            end
        elseif ready and not queue.CanStartDeliveryStage(job, tasks[ready]) then
            return L.network.flowWaiting
        end
    end
    local logistics = FC.Logistics
    if not ready and not job.acquisition and not job.vendorAcquisitions
        and logistics and logistics.GetPlannedVendorMaterial then
        local itemID, quantity = logistics.GetPlannedVendorMaterial(job)
        if itemID then return L.queueMaterialStep:format(L.Vendor, quantity, itemInfo(itemID)) end
    end
    local requirement = not ready and FC.Queue.GetFirstRequirement(job)
    if requirement then
        local supply = UI.GetNetworkSupply(requirement)
        local waiting = supply and supply.remaining == 0
        local source = waiting and L.network.flowWaiting or requirement.kind == "bank" and L.Bank
            or requirement.kind == "vendor" and L.Vendor or L.Buy
        if supply and not waiting and requirement.kind == "vendor" then
            source = L.network.flowSupply .. " + " .. source
        end
        local caption = job.acquisition and job.acquisition.status == "uncertain" and L.queueVerifyMaterial
            or L.queueMaterialStep
        local quantity = supply and not waiting and supply.remaining or requirement.quantity
        if requirement.kind == "auction" and not waiting and not job.acquisition then
            local logistics = FC.Logistics
            local observed = logistics and logistics.GetObservedCraftMail
                and logistics.GetObservedCraftMail(job, true)
            local inMail = observed and observed[requirement.itemID]
            if inMail and inMail > 0 then
                source, quantity = L.reviseCollect, math.min(quantity, inMail)
            end
        end
        return caption:format(source, quantity, itemInfo(requirement.itemID))
    end
    local index = ready or pending
    if index then return describe(job, tasks[index], index, L.queueNextStep) end
end

local function refreshNativeQueueProgress()
    if not UI.nativeCraftProgress then return end
    local job = UI.nativeCraftJob
    local step = UI.nativeCraftMessage and activeQueueJob(job) and queueCurrentStep(job, true)
    UI.nativeCraftProgress:SetText(step or "")
    UI.nativeCraftProgress:SetShown(not not step)
    local followup = professionFollowup()
    if not (followup and followup.HasProfessionReminderDock == true) then return end
    local anchor = nativeReminderAnchor()
    if UI.nativeReminderAnchor == anchor then return end
    UI.nativeReminderAnchor = anchor
    if not (UI.window and UI.window:IsVisible()) then refreshRestockProfessionLayer() end
end

local function queueViewport(rowCount, rowHeight, expanded)
    local dock = UI.professionReminderDock
    local footerHeight = QUEUE_ACTION_HEIGHT + (dock and dock:IsShown() and PROFESSION_REMINDER_HEIGHT or 0)
    local available = math.max(1, UI.plan:GetHeight() - footerHeight)
    local graphHeight = available
    local visible = 0
    if expanded then
        local room = available - GRAPH_GAP - QUEUE_PADDING
        local desired = UI.graph.root and math.max(96, UI.graph.height * UI.graph.zoom) or 54
        visible = math.min(rowCount, math.max(1, math.floor((room - desired) / rowHeight)))
        graphHeight = math.max(1, room - visible * rowHeight)
    end
    if UI.graph.frame:GetHeight() ~= graphHeight then UI.graph.frame:SetHeight(graphHeight) end
    return visible
end

function UI.QueueTooltipTree(line)
    local job, remote = line.job, line.remote
    local recipeId = job and job.rootRecipeId or remote and remote.recipeId
    local tree = recipeId and (job and job.tree or remote and remote.tree) or nil
    local cards = FC.NetworkCraftTooltip
    local snapshot = tree and job and cards and cards.SnapshotGraph
    local tasks = FC.Graph.QueueCraftTasks(job)
    return tree, snapshot and snapshot(tree, job.networkSupply, job, tasks) or nil, tasks
end

function UI.GetQueueRemoteRecipe(remote)
    local catalog = FC.NetworkRecipes
    local recipes = catalog and catalog.Snapshot and catalog.Snapshot()
    for _, recipe in ipairs(recipes and recipes.byItem and recipes.byItem[remote.itemID] or {}) do
        if recipe.characterKey == remote.ownerKey and (recipe.recipeId == remote.recipeId
            or catalog.MatchesRecipe and catalog.MatchesRecipe(recipe, remote.recipeId)) then return recipe end
    end
end

function UI.RecordedQueueForecast(remote)
    local saved = remote and remote.rootOutputForecast
    if type(saved) == "table" and remote.recipeId and remote.itemID and saved.recipeId == remote.recipeId
        and saved.outputItemID == remote.itemID then return saved end
end

function UI.QueueOutputTotalsRange(totals, template)
    if not totals then return end
    local graph = FC.Graph
    local possible = graph.PossibleAmount(totals.minimum, totals.maximum, totals.unboundedBonus)
    local range = possible and (totals.casts == 1 and L.recipeOutputRange:format(possible)
        or template:format(totals.casts, possible))
    local before = totals.maximumBeforeBonus and graph.PossibleAmount(totals.minimum, totals.maximumBeforeBonus)
    if not before then return range end
    local baseline = totals.casts == 1 and L.recipeOutputBeforeBonus:format(before)
        or L.queueRemainingBatchBeforeBonus:format(totals.casts, before)
    return range and (range .. "\n" .. baseline) or baseline
end

function UI.ObservedQueueOutput(line)
    local quantity, casts = 0, 0
    if line.job and FC.Queue.GetRootObservedOutput then
        for _, job in ipairs(line.jobs or {line.job}) do
            local made, count = FC.Queue.GetRootObservedOutput(job)
            if made then quantity, casts = quantity + made, casts + count end
        end
    end
    for _, member in ipairs(line.remoteMembers or (line.remote and {line.remote}) or {}) do
        local observed = member.rootObservedOutput
        if observed then quantity, casts = quantity + observed.quantity, casts + observed.casts end
    end
    if casts > 0 then return quantity, casts end
end

function UI.QueueTooltipOutputDetails(line, includeLocalTotals)
    local job, remote = line.job, line.remote
    local graph = FC.Graph
    if job and (job.outputKind == "enchant" or not job.rootRecipeId) then return end
    local getRecipe = FC.Catalog.GetRecipeForQueue or FC.Catalog.Get
    local recipe = job and getRecipe(job.rootRecipeId) or remote and UI.GetQueueRemoteRecipe(remote)
    if job and recipe and (recipe.learned == false or recipe.outputKind ~= "item"
        or recipe.outputItemID ~= job.rootItemID
        or recipe.qualityID and (not job.goal or recipe.outputVariantKey ~= job.goal.outputVariant)
        or (recipe.characterKey and job.characterKey and recipe.characterKey ~= job.characterKey)) then
        recipe = nil
    end
    local savedForecast = UI.RecordedQueueForecast(remote)
    local forecast = recipe or savedForecast
    if job and (not line.jobs or #line.jobs == 1) then
        local planned = UI.PlanCraftOutput(recipe, job)
        if planned then
            forecast = {yield = planned.outputMin, yieldMax = planned.outputMax, outputProfile = planned.profile}
        end
    end
    local minimum, maximum, unbounded, maximumBeforeBonus = graph.YieldForecast(forecast)
    local baseline = graph.IsBaselineForecast(forecast, minimum, maximum, unbounded)
    local changed
    if savedForecast then
        local savedMin, savedMax, savedUnbounded, savedBefore = graph.YieldForecast(savedForecast)
        changed = minimum and savedMin and minimum ~= savedMin
        if not minimum or changed or not job and not remote.jobID or baseline and savedMin == minimum
            and (savedBefore or graph.PossibleAmount(savedMin, savedMax, savedUnbounded)) then
            forecast, minimum, maximum, unbounded = savedForecast, savedMin, savedMax, savedUnbounded
            maximumBeforeBonus = savedBefore
        end
    end
    local useAcceptedForecast = job and not minimum
    local missingMaximum = job and baseline
    local acceptedMin, acceptedMaximum, acceptedUnbounded, acceptedBefore, mixed, mixedRange
    local hasAcceptedRange, acceptedSkill, acceptedGroups, acceptedMastery, submittedForecast
    local outputs, representativeOutputs = {}, {}
    local casts, representativeCasts, hasRepresentativeRoot = 0, 0, false
    if job then
        for _, member in ipairs(line.jobs or {job}) do
            local taskViews = graph.QueueCraftTasks(member, true)
            for _, task in ipairs(member.tasks or {}) do
                if task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID then
                    local remaining = math.max(0, task.executions - FC.Queue.VisibleCompletedExecutions(task))
                    local recovery = UI.carriedRecoveryJob == member and UI.carriedRecovery
                    if recovery and recovery.taskId == task.taskId then remaining = recovery.remainingExecutions end
                    if member == job then
                        hasRepresentativeRoot = true
                        representativeCasts = representativeCasts + remaining
                    end
                    if remaining > 0 then
                        casts = casts + remaining
                        local view = taskViews and taskViews[task.taskId] or task
                        local rows, submitted = graph.QueueTaskOutputRows(member, task, view, remaining)
                        local exactOutput = (not task.actorKey or task.actorKey == member.characterKey)
                            and (not task.outputKind or task.outputKind == "item") and task.kind ~= "essence-conversion"
                        for _, row in ipairs(rows) do
                            acceptedGroups = (acceptedGroups or 0) + 1
                            if exactOutput then
                                submittedForecast = submittedForecast or submitted
                                acceptedMastery = row.outputMastery
                                outputs[#outputs + 1] = row
                                if member == job then representativeOutputs[#representativeOutputs + 1] = row end
                            end
                            if not row.minimum or acceptedMin and acceptedMin ~= row.minimum then mixed = true end
                            acceptedMin = acceptedMin or row.minimum
                            if minimum and row.minimum and minimum ~= row.minimum then changed = true end
                            local uncapped, skill = row.unboundedBonus == true, row.skillScaled == true
                            if hasAcceptedRange and (row.maximum ~= acceptedMaximum or uncapped ~= acceptedUnbounded
                                or row.maximumBeforeBonus ~= acceptedBefore or skill ~= acceptedSkill) then
                                mixedRange = true
                            end
                            acceptedMaximum, acceptedUnbounded, acceptedBefore = row.maximum, uncapped, row.maximumBeforeBonus
                            hasAcceptedRange, acceptedSkill = true, skill
                        end
                    end
                end
            end
        end
    elseif remote then
        local recordedCasts = remote.remainingRootCasts
        if recordedCasts == nil and not remote.jobID then recordedCasts = requestedQueueCasts(remote) end
        if UI.KnownQueueCasts(recordedCasts) then
            casts, representativeCasts, hasRepresentativeRoot = recordedCasts, recordedCasts, true
        end
    end
    local profile = forecast and forecast.outputProfile
    local skillScaled = profile and profile.skillOutput or forecast and forecast.skillScaled
    local label
    if job then label = skillScaled and L.queueEstimatedPerCraft or L.queueOutputPerCraft
    else label = skillScaled and L.queueRecordedServingEstimate or L.queueRecordedPerCraft end
    if not minimum and job and not mixed then
        minimum, label = acceptedMin, L.queuePlannedPerCraft
    end
    local receipt, nativeBatch
    local rootTask = job and graphOutputRecipe(nil, job)
    local rank = rootTask and rootTask.craftingQuality
    if job and (recipe or rank) and FC.Catalog.GetLastCraftOutput then
        local variant = rank and rootTask.outputVariantKey or job.goal and job.goal.outputVariant
        if rank or not recipe.recipeLevel or variant then
            local id = rank and rootTask.nativeRecipeID or job.rootRecipeId
            receipt = FC.Catalog.GetLastCraftOutput(id, job.rootItemID, nil, variant, rank)
            local readBatch = FC.Catalog.GetLastNativeCraftBatch
            nativeBatch = readBatch and readBatch(id, job.rootItemID, nil, variant, rank)
        end
    elseif remote and recipe and recipe.recipeId == remote.recipeId then
        receipt = recipe.outputObservation
        nativeBatch = recipe.batchOutputObservation
    end
    local output = FC.CraftOutput
    local observed = output and output.ObservationText and output.ObservationText(receipt, nativeBatch)
    local active = FC.state
    local personal = job and active and job.characterKey == active.characterKey and job.build == tostring(active.build)
    local daily = output and output.DailySideOutputText and output.DailySideOutputText(profile, personal)
    if daily then observed = observed and (daily .. "\n" .. observed) or daily end
    local specialization = output and output.SpecializationText and output.SpecializationText(profile, not personal)
    if not specialization and output and output.SpecializationText then
        local recorded = savedForecast and savedForecast.outputMastery or acceptedGroups == 1 and acceptedMastery
        local readMastery = output.ReadSpecialization
        specialization = output.SpecializationText(readMastery and readMastery(recorded), true)
    end
    if specialization then observed = observed and (specialization .. "\n" .. observed) or specialization end
    local recordedBatch, batchQuantity, batchCasts
    if job then
        batchQuantity, batchCasts = FC.Queue.GetLastCraftBatch(job)
        if batchQuantity then recordedBatch = L.queueLastCraftBatch:format(batchQuantity, batchCasts) end
    elseif remote and remote.rootCraftBatch then
        batchQuantity, batchCasts = remote.rootCraftBatch.quantity, remote.rootCraftBatch.casts
        recordedBatch = L.queueLastRecordedCraftBatch:format(batchQuantity, batchCasts)
    end
    local confirmed, confirmedCasts = UI.ObservedQueueOutput(line)
    if confirmed then
        local text = (confirmedCasts == 1 and L.graphConfirmedOneCast or L.graphConfirmedCasts)
            :format(confirmed, confirmedCasts)
        observed = observed and (observed .. "\n" .. text) or text
    end
    if recordedBatch and (batchQuantity ~= confirmed or batchCasts ~= confirmedCasts) then
        observed = observed and (observed .. "\n" .. recordedBatch) or recordedBatch
    end
    local batch, representativeBatch, localTotals
    local useBatchForecast = job and (submittedForecast or acceptedGroups and acceptedGroups > 1 and (mixed or mixedRange))
    if job and (includeLocalTotals or useBatchForecast) then
        localTotals = graph.ValidateCraftOutputTotals(graph.CraftOutputTotals(outputs), casts)
    end
    if job and useBatchForecast then
        batch = localTotals
        representativeBatch = graph.ValidateCraftOutputTotals(graph.CraftOutputTotals(representativeOutputs), representativeCasts)
    elseif savedForecast then
        batch = graph.ValidateCraftOutputTotals(savedForecast.batch, casts)
        representativeBatch = batch
        useBatchForecast = savedForecast.mixed == true and casts > 0
        if batch and minimum and batch.minimum ~= minimum * casts then changed = true end
    end
    if batch or useBatchForecast then
        local perCast
        if batch and job and not mixed and acceptedMin then perCast = L.queuePlannedPerCraft:format(tostring(acceptedMin))
        elseif not batch and minimum and not useAcceptedForecast then perCast = label:format(tostring(minimum)) end
        local savedPerCast = batch and not job and graph.YieldForecast(savedForecast)
        if savedPerCast and savedPerCast * casts == batch.minimum then
            perCast = L.queueRecordedPerCraft:format(tostring(savedPerCast))
        end
        local minimumText = batch and tostring(batch.minimum) or L.unknown
        local remaining = casts == 1 and L.queueRemainingOneCraftOutput:format(minimumText)
            or L.queueRemainingCraftOutput:format(casts, minimumText)
        if changed then remaining = remaining .. "\n" .. L.queueYieldChanged end
        local range = UI.QueueOutputTotalsRange(batch, L.queueRemainingBatchRange)
        local graphAmount = representativeBatch and tostring(representativeBatch.minimum)
            or hasRepresentativeRoot and (representativeCasts == 0 and "0" or "?") or nil
        local graphRange = representativeBatch and graph.PossibleAmount(representativeBatch.minimum,
            representativeBatch.maximum, representativeBatch.unboundedBonus) or graphAmount
        return perCast, remaining, graphAmount, observed, range, graphRange, nil, localTotals, casts, changed
    end
    if not minimum then return nil, nil, nil, observed, nil, nil, nil, localTotals, casts, changed end
    local single = skillScaled and L.queueRemainingOneServingEstimate or L.queueRemainingOneCraftOutput
    local multiple = skillScaled and L.queueRemainingServingEstimate or L.queueRemainingCraftOutput
    local remaining = casts == 1 and single:format(tostring(minimum))
        or casts > 1 and multiple:format(casts, tostring(minimum * casts)) or nil
    if changed then remaining = remaining and (remaining .. "\n" .. L.queueYieldChanged) or L.queueYieldChanged end
    local graphAmount = hasRepresentativeRoot and tostring(minimum * representativeCasts) or nil
    if (useAcceptedForecast or missingMaximum and acceptedMin == minimum) and not mixed and not mixedRange then
        maximum, unbounded, maximumBeforeBonus = acceptedMaximum, acceptedUnbounded, acceptedBefore
    end
    local range = graph.YieldRangeText(minimum, maximum, unbounded, maximumBeforeBonus)
    local graphRange, rootCast = graph.OutputDisplay(minimum, maximum, unbounded, skillScaled, representativeCasts)
    return label:format(tostring(minimum)), remaining, graphAmount, observed, range, graphRange, rootCast, localTotals, casts, changed
end

function UI.RecordedQueueOutputTotals(member, casts)
    local graph, saved = FC.Graph, UI.RecordedQueueForecast(member)
    if not saved then return end
    if saved.batch or saved.mixed then return graph.ValidateCraftOutputTotals(saved.batch, casts) end
    local minimum, maximum, unboundedBonus, maximumBeforeBonus = graph.YieldForecast(saved)
    return graph.CraftOutputTotals({{casts = casts, minimum = minimum, maximum = maximum,
        unboundedBonus = unboundedBonus, skillScaled = saved.skillScaled, maximumBeforeBonus = maximumBeforeBonus}})
end

function UI.AccountQueueOutputTotals(line, localTotals, localCasts)
    local graph = FC.Graph
    local representative = line.remote or line.remoteMembers[1]
    if line.job and (localCasts == nil or line.job.rootRecipeId ~= representative.recipeId
        or line.job.rootItemID ~= representative.itemID) then return end
    local casts = line.job and localCasts or 0
    local total, incomplete = localTotals, casts > 0 and not localTotals
    for _, member in ipairs(line.remoteMembers) do
        if member.ownerKey ~= representative.ownerKey or member.recipeId ~= representative.recipeId
            or member.itemID ~= representative.itemID or member.scope ~= representative.scope
            or member.build ~= representative.build then return end
        local remaining = member.jobID and UI.KnownQueueCasts(member.remainingRootCasts)
            or not member.jobID and requestedQueueCasts(member)
        if not remaining then return end
        casts = casts + remaining
        if remaining > 0 and not incomplete then
            local output = UI.RecordedQueueOutputTotals(member, remaining)
            if output then total = graph.CombineCraftOutputTotals(total, output)
            else incomplete = true end
        end
    end
    return not incomplete and graph.ValidateCraftOutputTotals(total, casts) or nil, casts
end

function UI.QueueTooltipOutput(line)
    local members = line.remoteMembers
    if not members or #members == 0 or not line.job and #members == 1 then
        return UI.QueueTooltipOutputDetails(line)
    end
    local _, _, graphAmount, observed, _, graphRange, rootCast, localTotals, localCasts, changed =
        UI.QueueTooltipOutputDetails(line, true)
    local remote, graph = line.remote, FC.Graph
    if not line.job and remote and remote.jobID then
        local representativeCasts = UI.KnownQueueCasts(remote.remainingRootCasts)
        local representative = representativeCasts and representativeCasts > 0
            and UI.RecordedQueueOutputTotals(remote, representativeCasts)
        graphAmount = representative and tostring(representative.minimum) or representativeCasts == 0 and "0" or "?"
        graphRange = representative and graph.PossibleAmount(representative.minimum,
            representative.maximum, representative.unboundedBonus) or graphAmount
        rootCast = nil
    end
    local totals, casts = UI.AccountQueueOutputTotals(line, localTotals, localCasts)
    if casts == 0 then return nil, nil, graphAmount, observed, nil, graphRange, rootCast end
    local minimumText = totals and tostring(totals.minimum) or L.unknown
    local remaining = not casts and L.queueGroupOutputUnknown
        or casts == 1 and L.queueRemainingOneCraftOutput:format(minimumText)
        or L.queueRemainingCraftOutput:format(casts, minimumText)
    if changed then remaining = remaining .. "\n" .. L.queueYieldChanged end
    local range = UI.QueueOutputTotalsRange(totals, L.queueGroupRecordedRange)
    return nil, remaining, graphAmount, observed, range, graphRange, rootCast
end

function UI.QueueTooltipEconomics(line)
    local pricing, job = FC.Pricing, line.job
    if job then
        local recipe = FC.Catalog.Get(job.rootRecipeId)
        local acceptedSale = job.projection and job.projection.saleAssumptions
        local link = acceptedSale and acceptedSale.itemLink or recipe and recipe.outputLink
        local canSell = job.outputKind ~= "enchant" and pricing.CanAuctionOutput(job.rootItemID, link)
        local remoteMembers = line.remoteMembers or (line.remote and {line.remote})
        local hasRemote = remoteMembers and #remoteMembers > 0
        local settings = not hasRemote and FC.Logistics and FC.Logistics.GetSettings and FC.Logistics.GetSettings()
        local cost, unit, profit, quantity, mode, displayTree = pricing.QueueTotals(line.jobs or {job}, settings, job)
        local expected
        if hasRemote then
            for _, member in ipairs(remoteMembers) do
                local memberCost, _, memberProfit, memberSale = UI.QueueTooltipEconomics({remote = member})
                cost = cost and memberCost and cost + memberCost or nil
                profit = profit and memberProfit and profit + memberProfit or nil
                canSell = canSell and memberSale
                local output = member.requestedQuantity or member.quantity
                quantity = quantity and output and quantity + output or nil
            end
            unit = cost and quantity and quantity > 0 and cost / quantity or nil
        elseif not line.jobs or #line.jobs == 1 and line.jobs[1] == job then
            expected = pricing.AcceptedExpectedOutputText(job, not not canSell, cost, mode)
        end
        return cost, unit, canSell and profit or nil, canSell, expected, mode, displayTree
    end
    local remote = line.remote
    if not remote then return end
    if line.remoteMembers and #line.remoteMembers > 1 then
        local total, profit, quantity = 0, 0, 0
        local canSell = true
        for _, member in ipairs(line.remoteMembers) do
            local memberCost, _, memberProfit, memberSale = UI.QueueTooltipEconomics({remote = member})
            total = total and memberCost and total + memberCost
            profit = profit and memberProfit and profit + memberProfit
            canSell = canSell and memberSale
            quantity = quantity + (member.requestedQuantity or member.quantity)
        end
        return total, total and quantity > 0 and total / quantity or nil, profit, canSell
    end
    local economics, tree = remote.economics or {}, remote.tree
    local cost = economics.cost or tree and tree.fullValue
    if not pricing.CanAuctionOutput(remote.itemID) then return cost, economics.unit, nil, false end
    local profit = economics.profit
    if profit == nil and cost ~= nil and remote.itemID and tree and tree.required then
        local recipe = UI.GetQueueRemoteRecipe(remote)
        local link = recipe and recipe.outputLink
        -- The tree's root keeps the original request, even after some outputs are finished.
        local sale = pricing.GetMarketSaleProjection(remote.itemID, link, {fullValue = cost, output = tree.required})
        profit = sale and sale.estimatedProfit
    end
    return cost, economics.unit, profit, true
end

function UI.QueueYieldSettingsText(line)
    local job = line.job
    if not job then
        local remote = line.remote
        if not remote or line.remoteMembers and #line.remoteMembers > 1 then return end
        local casts, policy = requestedQueueCasts(remote), remote.bonusPolicy
        if not casts and policy ~= "minimum" and policy ~= "adaptive" then return end
        local caption = policy == "minimum" and L.orderKeepMinimum or L.orderUseBonus
        return casts and (L.orderCastsRequested:format(casts) .. "\n" .. caption) or caption
    end
    if line.jobs and #line.jobs > 1 then return end
    local recipe = job.rootRecipeId and FC.Catalog.Get(job.rootRecipeId)
    if not UI.OrderHasVariableYield(recipe, job) then return end
    local goal = job.goal or {}
    local policy = goal.bonusPolicy == "minimum" and L.orderKeepMinimum or L.orderUseBonus
    local text = goal.requestedCasts and L.orderCastsRequested:format(goal.requestedCasts) .. "\n" .. policy or policy
    if FC.Queue.CanSetBonusPolicy and FC.Queue.CanSetBonusPolicy(job) then
        text = text .. "\n" .. L.orderYieldSettingsHint
    end
    return text
end

local function showQueueTooltip(row, onlyIfChanged)
    local tip, line = GameTooltip, row.line
    if not tip or not line then return end
    local cards = FC.NetworkCraftTooltip
    local caption, count = row.caption:GetText(), row.castProgress and row.castProgress.caption
    local tree, snapshot, craftTasks = UI.QueueTooltipTree(line)
    local cost, unit, profit, canSell, expected, mode, displayTree = UI.QueueTooltipEconomics(line)
    local ledger = _G.Flux and _G.Flux.AcquisitionCosts
    local stockpile = FC.Stockpile
    local costRevision = mode and ledger and ledger.GetRevision and ledger.GetRevision()
    local policyRevision = mode and stockpile and stockpile.GetRevision and stockpile.GetRevision()
    local fallback = mode and FC.Logistics.GetSettings().historicalFallback
    local output, remaining, graphAmount, details, range, rangeAmount, rootCast = UI.QueueTooltipOutput(line)
    local yieldSettings, recipients, materials = UI.QueueYieldSettingsText(line), UI.QueueRecipientText(line), UI.QueueGroupMaterials(line)
    if onlyIfChanged then
        if row.line ~= line then return end
        local changed = row.tooltipTree ~= tree or row.tooltipTreeSnapshot ~= snapshot or row.tooltipTitle ~= caption
            or row.tooltipStep ~= row.message or row.tooltipCastCount ~= count or row.tooltipCost ~= cost
            or row.tooltipUnitCost ~= unit or row.tooltipProfit ~= profit or row.tooltipSale ~= canSell
            or row.tooltipExpectedDetail ~= expected or row.tooltipOutput ~= output or row.tooltipRemaining ~= remaining
            or row.tooltipGraphAmount ~= graphAmount or row.tooltipOutputDetails ~= details
            or row.tooltipRange ~= range or row.tooltipRangeAmount ~= rangeAmount or row.tooltipRootCast ~= rootCast
            or row.tooltipRecipients ~= recipients or row.tooltipGroupMaterials ~= materials
            or row.tooltipYieldSettings ~= yieldSettings or row.tooltipCostMode ~= mode
            or row.tooltipCostRevision ~= costRevision or row.tooltipPolicyRevision ~= policyRevision
            or row.tooltipCostFallback ~= fallback
        if not changed then return end
    end
    row.tooltipTreeSnapshot = snapshot
    row.tooltipTree, row.tooltipTitle, row.tooltipStep, row.tooltipCastCount = tree, caption, row.message, count
    row.tooltipCost, row.tooltipUnitCost, row.tooltipProfit, row.tooltipSale = cost, unit, profit, canSell
    row.tooltipExpectedDetail, row.tooltipCostMode = expected, mode
    row.tooltipCostRevision, row.tooltipPolicyRevision, row.tooltipCostFallback = costRevision, policyRevision, fallback
    row.tooltipOutput, row.tooltipRemaining, row.tooltipGraphAmount, row.tooltipOutputDetails =
        output, remaining, graphAmount, details
    row.tooltipRange, row.tooltipRangeAmount, row.tooltipRootCast = range, rangeAmount, rootCast
    row.tooltipYieldSettings, row.tooltipRecipients, row.tooltipGroupMaterials = yieldSettings, recipients, materials
    UI.queueTooltipRow = row
    tip:SetOwner(row, "ANCHOR_TOP")
    tip:SetText(caption)
    if row.message then tip:AddLine(row.message, 1, 1, 1, true) end
    if expected then tip:AddLine(expected, 0.9, 0.85, 0.72, true) end
    if row.tooltipRecipients then tip:AddLine(row.tooltipRecipients, 1, 0.88, 0.59, true) end
    if count then tip:AddLine(count, 1, 0.88, 0.59) end
    if range then tip:AddLine(range, 1, 1, 1, true) end
    if not tree and rangeAmount and rootCast then tip:AddLine(L.graphBatchOutput:format(rangeAmount), 1, 1, 1, true) end
    if output then tip:AddLine(output, 1, 1, 1, true) end
    if remaining then tip:AddLine(remaining, 1, 1, 1, true) end
    if row.tooltipYieldSettings then tip:AddLine(row.tooltipYieldSettings, 0.95, 0.82, 0.58, true) end
    if details then tip:AddLine(details, 0.85, 0.8, 0.67, true) end
    if line.job or line.remote then
        local costText = mode == "cash" and L.displayCostBasis.cashCaption:format(amount(cost))
            or L.planToCraft:format(totalAndUnit(cost, unit))
        tip:AddLine(costText, 1, 1, 1, true)
        if canSell and mode ~= "cash" then
            local pricing = FC.Pricing
            local percent = profit and cost and cost > 0 and pricing.FormatProfitPercent(100 * profit / cost)
            tip:AddLine(L.planProfitCompact:format(profit and pricing.FormatProfit(profit) or L.unknown,
                percent and L.planProfitRate:format(percent) or ""), 1, 1, 1, true)
        end
    end
    if row.tooltipGroupMaterials then
        tip:AddLine(L.network.craftMaterials, 1, 0.88, 0.59)
        tip:AddLine(row.tooltipGroupMaterials, 1, 1, 1, true)
    end
    if cards and tree then
        local job = line.job
        graphAmount = graphAmount or line.remote and line.remote.quantity > 0 and tostring(line.remote.quantity)
        cards.AddGraph(tip, displayTree or tree, itemInfo, graphAmount, job, true,
            {tooltipRanges = true, rootOutputCount = rangeAmount, rootCastAmount = rootCast, craftTasks = craftTasks})
    end
    if line.job then tip:AddLine(L.queueSelectHint, 0.95, 0.82, 0.58, true) end
    tip:Show()
end

function UI.ShowQueueTooltip(row)
    showQueueTooltip(row)
end

function UI.HideQueueTooltip(row)
    if UI.queueTooltipRow == row then UI.queueTooltipRow = nil end
    local tip = GameTooltip
    if tip and (not tip.IsOwned or tip:IsOwned(row)) then tip:Hide() end
end

function UI.RefreshQueueTooltip()
    local row, tip = UI.queueTooltipRow, GameTooltip
    if not row or not tip or not tip.IsOwned or not tip:IsOwned(row) then return end
    if not row.line or not row:IsVisible() then UI.HideQueueTooltip(row); return end
    showQueueTooltip(row, true)
end

function UI.RenderQueue()
    if not UI.queuePane or not UI.ensureQueueRow then return end
    local groups, networkGroups = queueGroups()
    local hasLocalJobs = #groups > 0
    local selected = UI.job
    if selected and selected.status == "complete" then
        local _, selectedKey = UI.GetQueueGroupOrder(selected)
        for _, group in ipairs(groups) do
            if selectedKey and group.networkKey == selectedKey or fitsQueueGroup(group, selected) then
                local job = group.job
                UI.job, UI.step, UI.requirement, UI.nodePath = job, nil, nil, nil
                break
            end
        end
    end
    if UI.step and UI.step.status == "complete" then UI.step = nil end
    UI.AppendAccountQueueRows(groups, networkGroups)
    UI.queuePaintedJob = UI.job
    selectedAcquisition()
    local expanded = UI.queueExpanded ~= false
    UI.queueToggle:SetText((expanded and L.collapse or L.expand) .. " " .. tostring(#groups))
    renderQueueAction(hasLocalJobs)
    UI.queueClear:SetEnabled(hasLocalJobs)
    local rowCount = math.max(1, #groups)
    local compact = #groups > 0 and UI.plan:GetWidth() < 360
    local rowHeight = compact and COMPACT_QUEUE_ROW_HEIGHT or QUEUE_ROW_HEIGHT
    local craftBatch = FC.CraftBatch
    local visible = queueViewport(rowCount, rowHeight, expanded)
    if not expanded then
        UI.queuePane:Hide()
        UI.queueEarlier:Hide()
        UI.queueLater:Hide()
        UI.RefreshQueueTooltip()
        return
    end
    local overflow = rowCount > visible
    local stepWidth = math.max(88, math.min(240, math.floor(UI.queuePane:GetWidth() * 0.44)))
    UI.queueOffset = math.min(UI.queueOffset, math.max(0, rowCount - visible))
    UI.queueEarlier:SetShown(overflow)
    UI.queueLater:SetShown(overflow)
    UI.queueEarlier:SetEnabled(UI.queueOffset > 0)
    UI.queueLater:SetEnabled(UI.queueOffset + visible < rowCount)
    for index = #UI.queueRows + 1, visible do UI.ensureQueueRow(index) end
    local live = craftBatch and craftBatch.GetQueueCast()
    UI.queueCastRow = nil
    for index, row in ipairs(UI.queueRows) do
        local group = index <= visible and groups[index + UI.queueOffset]
        local job, remote = group and group.job, group and group.remote
        row.line = group or nil
        if index <= visible then
            local offset = 2 + (index - 1) * rowHeight
            row:SetHeight(rowHeight)
            row:SetPoint("TOPLEFT", 3, -offset)
            row:SetPoint("TOPRIGHT", overflow and -22 or -4, -offset)
            local state = group and (group.running and "running" or group.state)
            local step = job and queueCurrentStep(group.running or job, not craftBatch, group)
            local count = group and group.count
            if job and job == UI.carriedRecoveryJob then
                state = "resumeReady"
                count = math.max(0, count - UI.carriedRecovery.quantity)
            end
            local title = job and L.queueRowTitle:format(count, queueJobLabel(job, state))
            if remote then
                local name = remote.name or itemInfo(remote.itemID)
                if remote.profession then name = name .. L.queueProfession:format(remote.profession) end
                if remote.status ~= "queued" then name = name .. L.queueJobState:format(L[remote.status] or remote.status) end
                title = L.queueRowTitle:format(count, name)
                local caption = remote.current and L.queueVerifyOnCharacter or L.queueOnCharacter
                step = caption:format(remote.owner)
            end
            row.caption:SetText(title or L.queueEmpty)
            row.caption:SetPoint("TOPLEFT", group and 22 or 4, -3)
            local showRemove = group ~= nil
            local labelRight = showRemove and -23 or -6
            if row.castTimer then
                row.castSummary = job and craftBatch.GetQueueSummary(group.jobs) or group and UI.QueueRemoteCastSummary(group)
                local active = live and row.castSummary and row.castSummary.tasks and row.castSummary.tasks[live.task]
                if active and active.job == live.job then UI.queueCastRow = row end
                craftBatch.PaintQueueRow(row, group and craftBatch.GetQueueProgress(row.castSummary, live) or nil)
                if row.castTimer:IsShown() then
                    row.castTimer:SetPoint("TOPRIGHT", labelRight, -3)
                    labelRight = labelRight - row.castTimer:GetWidth() - 6
                end
            end
            row.progress:ClearAllPoints()
            if compact then
                row.caption:SetPoint("TOPRIGHT", labelRight, -3)
                row.progress:SetPoint("TOPLEFT", 22, -17)
                row.progress:SetPoint("TOPRIGHT", -6, -17)
            elseif step then
                row.progress:SetPoint("TOPRIGHT", labelRight, -3)
                row.caption:SetPoint("TOPRIGHT", row.progress, "TOPLEFT", -7, 0)
                row.progress:SetWidth(stepWidth)
            else row.caption:SetPoint("TOPRIGHT", labelRight, -3) end
            row.caption:SetTextColor(group and 1 or 0.65, group and 0.82 or 0.62, group and 0.42 or 0.56)
            if group then
                local _, icon = itemInfo(remote and remote.itemID or job and job.rootItemID)
                row.icon:SetTexture(icon)
            end
            row.icon:SetShown(not not group)
            row.message = step
            row.progress:SetText(step or "")
            row.progress:SetShown(step ~= nil)
            row.remove:SetShown(showRemove)
            row.remove:SetEnabled(showRemove)
            row.selected:SetShown(job ~= nil and job == UI.job)
            row:Show()
        else row:Hide() end
    end
    if UI.queueCastTicker then UI.queueCastTicker:SetShown(UI.queueCastRow ~= nil) end
    UI.queuePane:Show()
    UI.RefreshQueueTooltip()
end

local function showAuctionRequirement(entry)
    local anchor = shoppingAnchor()
    if anchor then openShoppingAt(anchor, entry.itemID, nil, entry.job and entry or nil) end
end

local function queueSelection(line)
    local job = line.job
    if not activeQueueJob(job) or FC.Queue.GetJob(job.id) ~= job then return end
    UI.job = job
    UI.replaces, UI.demandId, UI.pendingNativeRecipeID = nil, nil, nil
    UI.step, UI.requirement, UI.nodePath = line.task, line.entry, nil
    UI.selectedRecipeId = job.rootRecipeId
    local execution = FC.Execution
    if UI.nativeCraftJob and UI.nativeCraftJob ~= job and execution.CancelNativeCraft
        and execution.HasNativeCraftPending and execution.HasNativeCraftPending()
        and not (execution.IsBusy and execution.IsBusy()) then
        UI.nativeCraftSequence = nil
        execution.CancelNativeCraft()
    end
    if line.task then
        for _, entry in ipairs(FC.Graph.Layout(currentTree(), {})) do
            if taskFits(entry.node, line.task) then UI.nodePath = entry.path; break end
        end
    end
    UI.Refresh()
    if UI.WaitingForNetworkSupply(line.entry) then UI.OpenNetworkSupply(line.entry)
    elseif auctionEntry(line.entry, true) then showAuctionRequirement(line.entry) end
end

local function focusCraftJob(job)
    if not job or job == UI.job then return end
    UI.job, UI.step, UI.requirement, UI.replaces, UI.demandId = job, nil, nil, nil, nil
    UI.nodePath, UI.pendingNativeRecipeID = nil, nil
    UI.selectedRecipeId = job.rootRecipeId or UI.selectedRecipeId
    UI.queueOffset, UI.queueExpanded = 0, true
end

function UI.ReviewQueuedYield(job)
    local execution = FC.Execution
    local review, reason = execution.GetYieldReview(job)
    if not review then notify(reason or L.execRecipeChanged); return end
    local plan, details = execution.PreviewYieldReview(job, review)
    if not plan then notify(type(details) == "string" and details or L.reviewYieldUnavailable); return end
    if not (StaticPopupDialogs and StaticPopup_Show) then notify(L.execUnavailable); return end
    local request = review.request
    local lines = {}
    for _, change in ipairs(review.changes) do
        local recipe = FC.Catalog.Get(change.task.recipeId)
        local name = recipe and recipeName(recipe) or itemInfo(change.task.outputItemID)
        lines[#lines + 1] = L.reviewYieldChange:format(name, change.currentYield, change.previousYield)
    end
    lines[#lines + 1] = request.requestedCasts and L.reviewYieldCasts:format(request.requestedCasts)
        or L.reviewYieldItems:format(request.quantity)
    lines[#lines + 1] = L.reviewYieldResult:format(plan.summary.executions, plan.summary.output)
    lines[#lines + 1] = L.reviewYieldConfirm
    local popup = "FLUXLOGISTICS_REVIEW_YIELD"
    StaticPopupDialogs[popup] = StaticPopupDialogs[popup] or {
        text = "%s", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
        timeout = 0, whileDead = true, hideOnEscape = true,
        OnAccept = function(_, data)
            local replacement, failure = execution.AcceptYieldReview(data.job, data.review, data.plan)
            if not replacement then notify(failure or L.execRecipeChanged); return end
            focusCraftJob(replacement)
            UI.RenderQueue()
            inspect()
            notify(L.reviewYieldAccepted)
        end,
    }
    StaticPopup_Show(popup, table.concat(lines, "\n"), nil, {job = job, review = review, plan = plan})
    return true
end

local function dispatchCraft(job, task)
    UI.dispatching = true
    local ok, message, acceptedJob, phase = FC.Execution.ProcessClick(job, task)
    UI.dispatching = nil
    if ok and UI.chainReady and (job or acceptedJob) == UI.chainReady.job then UI.chainReady = nil end
    if phase == "native_click" then message = UI.ShowNativeCraft(message, acceptedJob or job) or message
    else focusCraftJob(acceptedJob) end
    return ok, message
end

local function acceptedReagentChoice(recipe)
    local plan = UI.job
    if not plan or not plan.tree or (plan.status ~= "queued" and plan.status ~= "paused") then return end
    for _, task in ipairs(plan.tasks or {}) do
        if task.recipeId == recipe.id and taskFits(plan.tree, task) then return task.reagentChoice end
    end
end

local function craftSelected(all, startCursor, executions, fromNativeDetails)
    local continuation = not fromNativeDetails and UI.ReadyCraftChain()
    if continuation then
        local ok, message = dispatchCraft(continuation.job, continuation.task)
        notify(message)
        UI.Layout()
        return ok
    end
    local recipe = selectedRecipe()
    local nativeAction = not fromNativeDetails and not UI.job and UI.GetClassicNativeAction(recipe)
    if nativeAction then
        if all or not UI.plan:IsVisible() or UI.nativeRecipeId ~= recipe.id then return end
        local ok, message = nativeAction(recipe.id, 1)
        notify(message)
        UI.Schedule()
        return ok, message
    end
    local queuedOutput = UI.job and FC.Catalog.Get(UI.job.rootRecipeId)
    if recipe and isSelectedOutputRecipe(queuedOutput) and queuedOutput.recipeID == recipe.recipeID then
        recipe = queuedOutput
    end
    if not all and recipe and UI.enchant and UI.enchant.recipe == recipe and UI.enchant.job == UI.job then
        if not isOpenProfession(recipe) then
            local _, message = FC.Clients.OpenEnchanting()
            notify(message)
            return
        end
        local target = not startCursor and UI.enchantTarget or nil
        local ok, message = FC.Enchanting.Apply(UI.enchant, target, UI.job)
        UI.enchantFeedback = message
        notify(message)
        UI.Schedule()
        return ok, message
    end
    if not recipe or not isNativeRecipeSelected(recipe) then return end
    local recipePreferenceID = recipe.id
    recipe = planningRecipe(recipe)
    if not recipe then notify(queuedOutput and queuedOutput.qualityID and L.catalog.qualityVariant or L.catalog.levelVariant); return end
    local exactClassic = fromNativeDetails and recipe.legacy and not recipe.legacyCraft and recipe.outputKind == "item"
    local quantity, requestedCasts
    if all or exactClassic then
        if not FC.Execution.CraftSelected then return end
    else
        if not FC.Execution.CreateSelected then return end
        quantity = executions or enteredQuantity()
        if not quantity then notify(L.quantityError); return end
        if executions or UI.saved.quantityMode == "Crafts" then
            if not recipe.yield or recipe.yield < 1 then notify(L.yieldUnknown); return end
            requestedCasts = quantity
            quantity = quantity * recipe.yield
        end
    end
    local choice = acceptedReagentChoice(recipe)
    local orderOptions = {requestedCasts = requestedCasts, bonusPolicy = UI.OrderBonusPolicy(recipe),
        classicNativeDetails = exactClassic or nil}
    local _, message, job, phase
    UI.dispatching = true
    if all or exactClassic then
        _, message, job, phase = FC.Execution.CraftSelected(recipe.id, all, choice, exactClassic and executions or nil,
            true, orderOptions)
    else
        _, message, job, phase = FC.Execution.CreateSelected(recipe.id, quantity, choice,
            UI.saved.choices[tostring(recipePreferenceID)], true, orderOptions)
    end
    UI.dispatching = nil
    if job then
        UI.job, UI.step, UI.requirement, UI.replaces = job, nil, nil, nil
        UI.queueOffset, UI.queueExpanded = 0, true
        UI.Layout()
        if not all and not exactClassic then openQueuedShopping() end
    end
    if phase == "native_click" then message = UI.ShowNativeCraft(message, job) or message end
    notify(message)
    UI.Schedule()
end

function UI.GetEnchantOrderTarget(job)
    if not job or UI.selectedRecipeId ~= job.rootRecipeId or not UI.enchantTarget then return end
    local selected = UI.enchantTarget
    local target = FC.Clients.ReadEnchantTarget and FC.Clients.ReadEnchantTarget(selected)
    if target and FC.Clients.SameEnchantTarget(selected, target) then return target end
end

function UI.ProcessEnchantOrder(job, displayed)
    local mode = FC.Enchanting
    if not mode or mode.IsApplying() then return false, L.enchanting.working end
    if not job or FC.Queue.GetJob(job.id) ~= job or mode.ReadyOrder(job) ~= job then
        return false, L.enchanting.missingReagents
    end
    local catalog = FC.Catalog.Snapshot()
    local recipe = catalog.recipesById[job.rootRecipeId]
    if not recipe or recipe.outputKind ~= "enchant" then return false, L.enchanting.unavailable end
    focusCraftJob(job)
    if not isOpenProfession(recipe) then return FC.Clients.OpenEnchanting() end
    if not (UI.window and UI.window:IsVisible()) and UI.ShowWorkbench then UI.ShowWorkbench(true) end
    if not UI.window or not UI.window:IsVisible() then return false, L.enchanting.unavailable end
    UI.catalog = catalog
    UI.UpdateEnchantPreview()
    if not UI.enchant or not UI.enchant.ready then return false, L.enchanting.missingReagents end
    UI.RenderQueue()
    inspect()
    if displayed and displayed.targetKey then
        local target = UI.GetEnchantOrderTarget(job)
        if not target or target.key ~= displayed.targetKey then
            UI.ShowEnchantMenu(UI.enchantTargetButton)
            return true, L.enchanting.targetChanged
        end
    end
    return craftSelected(false, displayed and not displayed.targetKey)
end

local function queuedRequirement(job)
    if activeAuctionHouse() then
        for _, entry in ipairs(FC.Logistics.GetAuctionShoppingRequirements()) do
            if entry.job.status == "queued" and (not job or entry.job == job) and not UI.WaitingForNetworkSupply(entry) then
                return entry, true
            end
        end
    end
    local waiting
    for _, entry in ipairs(FC.Queue.GetRequirements(job)) do
        if entry.job.status == "queued" then
            if not UI.WaitingForNetworkSupply(entry) then return entry end
            waiting = waiting or entry
        end
    end
    return waiting
end

local function processNext()
    if FC.Enchanting and FC.Enchanting.IsApplying() then notify(L.enchanting.working); return end
    if UI.yieldReviewJob then return UI.ReviewQueuedYield(UI.yieldReviewJob) end
    local stopped = queueRecoveryJob()
    local recovery = UI.carriedRecovery
    if recovery then
        if stopped ~= UI.carriedRecoveryJob then
            UI.RenderQueue()
            notify(L.execCarriedOutputChanged)
            return
        end
        local ok, feedback, task = FC.Execution.ResumeWithCarriedOutput(stopped, recovery)
        if ok then
            focusCraftJob(stopped)
            UI.step, UI.requirement = nil, nil
            if task and FC.Queue.CanProcess(stopped, task) then
                local _, craftMessage = dispatchCraft(stopped, task)
                feedback = craftMessage or feedback
            end
        end
        UI.RenderQueue()
        inspect()
        notify(feedback)
        return
    end
    if UI.recoveryProfessionJob then
        local result = L.execReplanUnavailable
        if stopped == UI.recoveryProfessionJob then
            focusCraftJob(stopped)
            local _, feedback = FC.Execution.OpenRecoveryProfession(stopped)
            result = feedback or result
        end
        UI.RenderQueue()
        notify(result)
        return
    end
    local stoppedMessage
    if stopped then
        if stopped.acquisition then
            stoppedMessage = L.acquisitionUncertain
        elseif canReplanFromBags(stopped) then
            focusCraftJob(stopped)
            local _, feedback = dispatchCraft(stopped)
            notify(feedback)
            UI.RenderQueue()
            inspect()
            return
        else
            local recover = canRetryBlockedCraft(stopped) and FC.Execution.RetryBlockedCraft or FC.Execution.ReconcileUncertain
            if recover then
                local ok, feedback = recover(stopped)
                stoppedMessage = feedback
                if ok and stopped.status == "queued" then focusCraftJob(stopped) end
            end
        end
    end
    local job, requirement = UI.job, selectedAcquisition()
    if blockedByUnconfirmedResult(job) then
        stoppedMessage = stoppedMessage or L.execReview
        job, requirement = nil, nil
    end
    if job and job.status ~= "queued" and job.status ~= "running"
        and job.status ~= "paused" then
        job = nil
    end
    if requirement and job and job.acquisition and FC.Queue.CanCraftWithAcquisition(job)
        and FC.Queue.NextReadyTask(UI.professionID, job) then
        requirement = nil
    end
    local message
    if requirement then
        if UI.WaitingForNetworkSupply(requirement) then
            if not UI.OpenNetworkSupply(requirement) then message = L.network.flowWaiting end
        elseif auctionEntry(requirement) then
            showAuctionRequirement(requirement)
        else
            local _, result = FC.Logistics.Acquire(requirement)
            message = result
        end
    elseif job and job.status == "running" then
        local _, result = dispatchCraft(job)
        message = result
    elseif job and UI.step and FC.Queue.CanProcess(job, UI.step) then
        local _, result = dispatchCraft(job, UI.step)
        if result == L.execMissingMaterials or result == L.noReadyCraft
            or result == L.clients.noCapacity or result == L.clients.unknownCapacity then
            _, result = dispatchCraft(job)
        end
        if result == L.execNotLearned then _, result = dispatchCraft() end
        message = result
    else
        local nextReady = FC.Queue.NextReadyDeliveryTask or FC.Queue.NextReadyTask
        local nextJob, task = nextReady(UI.professionID, job)
        if task then
            local _, result = dispatchCraft(job and nextJob or nil)
            if job and result == L.execNotLearned then _, result = dispatchCraft() end
            message = result
        else
            local enchantJob = FC.Enchanting and FC.Enchanting.ReadyOrder(job)
            if enchantJob and enchantJob.status == "queued" then
                local ok, reason = UI.ProcessEnchantOrder(enchantJob)
                notify(reason or ok and L.enchanting.chooseTarget)
                return
            end
            message = job and job.outputKind == "enchant" and L.enchanting.missingReagents or stoppedMessage or L.noReadyCraft
            local entry, atAuction = queuedRequirement(job)
            if entry then
                local waiting = UI.WaitingForNetworkSupply(entry)
                if (waiting or not UI.GetNetworkSupply(entry)) and UI.OpenNetworkSupply(entry) then
                    UI.job, UI.requirement, UI.step = entry.job, nil, nil
                    UI.selectedRecipeId = entry.job.rootRecipeId or UI.selectedRecipeId
                    UI.RenderQueue()
                    inspect()
                    return
                end
                UI.job, UI.requirement, UI.step = entry.job, entry, nil
                UI.selectedRecipeId = entry.job.rootRecipeId or UI.selectedRecipeId
                if waiting then
                    message = L.network.flowWaiting
                elseif atAuction then
                    showAuctionRequirement(entry)
                    message = nil
                else
                    local _, result = FC.Logistics.Acquire(entry)
                    message = result
                end
            end
        end
    end
    notify(message)
    UI.RenderQueue()
    inspect()
end

function UI.GetProcessEssenceStep()
    local execute = FC.Execution
    if not execute.GetQueuedEssence or queueRecoveryJob() then return end
    local job = activeQueueJob(UI.job) and not blockedByUnconfirmedResult(UI.job) and UI.job or nil
    if job and selectedAcquisition() then return end
    local task = job and UI.step
    if task and not FC.Queue.CanProcess(job, task) then task = nil end
    return execute.GetQueuedEssence(job, task)
end

function UI.AttachEssenceProcess(button)
    local proxy = Flux and Flux.SecureClickProxy
    if not proxy or not proxy.SupportsItemUse then return end
    proxy.Attach(button, {
        item = function() return UI.GetProcessEssenceStep() ~= nil end,
        prepareItem = function()
            local step = UI.GetProcessEssenceStep()
            if step then return FC.Execution.PrepareEssenceClick(step) end
        end,
        enabled = function() return button:IsEnabled() end,
        clicks = "LeftButtonUp",
    })
    button.essenceClickProxy = proxy
end

local function layoutClassicRecipeColumn()
    if not UI.classicDock or not UI.listPane or not UI.listPane:IsShown() then return end
    local width = UI.classicDock:GetWidth() - 11
    local sidebar = math.max(236, math.min(302, math.floor(width * 0.45)))
    if UI.listPane:GetWidth() ~= sidebar then UI.listPane:SetWidth(sidebar) end
end

function UI.Layout()
    if not UI.window then return end
    local width, height = UI.window:GetSize()
    if width < 1 or height < 1 then return end
    if UI.listPane and UI.listPane:IsShown() then
        layoutClassicRecipeColumn()
        UI.RenderRecipes()
    end
    UI.RenderQueue()
    inspect()
end

local function toggleQueue()
    if UI.menu then UI.menu:Hide() end
    UI.queueExpanded = not (UI.queuePane and UI.queuePane:IsShown())
    UI.RenderQueue()
end

local function showAcceptedJob(job, context, draft)
    job.projection = context and context.projection
    UI.job, UI.queueOffset, UI.replaces, UI.queueExpanded = job, 0, nil, true
    UI.Layout()
    local auction = draft and activeAuctionHouse()
    if auction then openShoppingAt(auction, draft.itemID, nil, {job = job, id = draft.id})
    else openQueuedShopping() end
    notify(L.queueAccepted:format(job.id))
    return job
end

function UI.ShowAssignedCraft(order, reason)
    if not order then
        notify(L.network.errors[reason] or reason)
        return
    end
    local actor = FC.NetworkInventory.GetActor(order.sourceKey)
    UI.queueExpanded = true
    UI.RenderQueue()
    notify(L.queueAssignedCrafter:format(actor and actor.name or order.sourceKey))
end

acceptPlan = function(draft)
    if draft and (UI.pendingQuantity or UI.pendingDraft or UI.job or draft.preview ~= UI.preview or enteredQuantity() ~= UI.saved.quantity
        or draft.requirement ~= UI.preview.requirements[draft.id]) then
        if UI.IsQuantityPreviewPending() then refreshQuantity() else UI.Refresh() end
        return nil, L.shoppingPreviewChanged
    end
    if UI.auctionPriceScan then return nil, L.auctionCheckingPrices end
    if UI.IsQuantityPreviewPending() then refreshQuantity() end
    local recipe = selectedRecipe()
    if recipe and recipe.outputKind == "enchant" and FC.Logistics.AcceptEnchant then
        local count = enteredQuantity()
        if not count then notify(L.quantityError); return nil, L.quantityError end
        local choice = UI.enchant and UI.enchant.recipe == recipe and UI.enchant.choice
        local job, why, context = FC.Logistics.AcceptEnchant(recipe.id, count, choice, draft and UI.preview or nil)
        if not job then notify(why); return nil, why end
        local accepted = showAcceptedJob(job, draft and UI.context or context, draft)
        UI.Refresh()
        notify(L.enchanting.queued:format(count, recipeName(recipe)))
        return accepted
    end
    if UI.job and enteredQuantity() == UI.saved.quantity then return end
    if enteredQuantity() ~= UI.saved.quantity then changePreview()
    elseif UI.recipeSelectionPending then UI.Refresh() end
    local args, reason = buildArgs()
    if not args then notify(reason); return nil, reason end
    local exact = args.recipeId and FC.Catalog.Get(args.recipeId)
    if isSelectedOutputRecipe(exact) and (not UI.preview or UI.preview.rootRecipeId ~= exact.id
        or exact.qualityID and (not UI.preview.goal or UI.preview.goal.outputVariant ~= exact.outputVariantKey)) then
        changePreview()
        notify(L.shoppingPreviewChanged)
        return nil, L.shoppingPreviewChanged
    end
    local crafting = FC.NetworkCrafting
    if not draft and not UI.replaces and not UI.demandId and args.intent == "additional"
        and args.recipeId == (recipe and recipe.id)
        and (not args.outputDisposition or args.outputDisposition == "keep") and not next(args.choices or {})
        and canAcceptPreview() and UI.preview.rootRecipeId == args.recipeId and crafting and crafting.QueueOnPreferredCrafter then
        local order, problem, attempted = crafting.QueueOnPreferredCrafter(selectedRecipe(), args.quantity, {
            requestedCasts = args.requestedCasts,
            bonusPolicy = args.bonusPolicy or UI.OrderHasVariableYield(recipe, UI.preview) and "adaptive" or nil,
        })
        if attempted then UI.ShowAssignedCraft(order, problem); return end
    end
    local function currentPlan() return UI.PreviewOutput(args) end
    local job, why, context
    if draft then
        job, why = FC.Queue.Accept(UI.preview, currentPlan, args.replaces)
        context = UI.context
    else
        job, why, context = FC.Queue.AcceptCurrent(currentPlan, args.replaces)
    end
    if not job then UI.Refresh(); notify(why); return nil, why end
    return showAcceptedJob(job, context, draft)
end

local function queueAllSelected()
    local recipe = planningRecipe(selectedRecipe())
    if not recipe or not FC.Execution.QueueAllSelected or not isNativeRecipeSelected(recipe) then return end
    local bonusPolicy = UI.OrderBonusPolicy(recipe)
    if not bonusPolicy and UI.OrderHasVariableYield(recipe, UI.preview) then bonusPolicy = "adaptive" end
    local job, reason, context, order = FC.Execution.QueueAllSelected(recipe.id, nil, nil, not isSelectedOutputRecipe(recipe),
        {bonusPolicy = bonusPolicy})
    if order then UI.ShowAssignedCraft(order); return order end
    if not job then notify(L.network.errors[reason] or reason); return end
    return showAcceptedJob(job, context)
end


local function placeMenu(owner, recipeId)
    local menu = UI.menu
    menu:Hide()
    menu:SetFrameLevel(UI.window:GetFrameLevel() + 60)
    menu:ClearAllPoints()
    if owner == UI.estimate then menu:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 4)
    elseif owner == UI.recipeFilter then menu:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -3)
    elseif recipeId then menu:SetPoint("TOPLEFT", UI.plan, "TOPLEFT", 4, -4)
    else menu:SetPoint("TOPRIGHT", UI.plan, "TOPRIGHT", -4, -4) end
    menu.owner, menu.recipeId = owner, recipeId
    return menu
end

local function openMenu(owner, actions, recipeId)
    if #actions == 0 then return end
    local menu = placeMenu(owner, recipeId)
    menu:SetHeight(8 + #actions * 23)
    for index, action in ipairs(actions) do
        local control = menu.actions[index]
        if not control then
            control = button(menu, "", 155, function(self)
                menu:Hide()
                if self.activate then self.activate() end
            end)
            control:SetPoint("TOPLEFT", 4, -4 - (index - 1) * 23)
            menu.actions[index] = control
        end
        control:SetText(action.checked and action.checked() and ("✓  " .. action[1]) or action[1])
        control:SetEnabled(not action.disabled)
        control.activate = not action.disabled and action[2] or nil
        control:Show()
    end
    for index = #actions + 1, #menu.actions do menu.actions[index]:Hide() end
    if GameTooltip then GameTooltip:Hide() end
    menu:Show()
end

function UI.ShowQueueYieldSettings(row)
    local line, queue = row.line, FC.Queue
    if not (line and line.job and UI.QueueYieldSettingsText(line) and queue.CanSetBonusPolicy
        and queue.CanSetBonusPolicy(line.job)) then return end
    if UI.menu:IsShown() and UI.menu.owner == row then UI.menu:Hide(); return end
    local job = line.job
    local function policy(value)
        return function()
            if queue.SetBonusPolicy(job, value) then UI.Refresh() end
        end
    end
    local minimum = job.goal and job.goal.bonusPolicy == "minimum"
    openMenu(row, {
        {L.orderUseBonus, policy("adaptive"), checked = function() return not minimum end},
        {L.orderKeepMinimum, policy("minimum"), checked = function() return minimum end},
    })
end

function UI.IsClassicBrowserCurrent(owner, profession)
    local classic = FC.ClassicProfessions
    return classic and owner and profession and UI.classicView == "workbench"
        and UI.classicNative == owner and UI.professionID == profession and classic.GetActiveOwner() == owner
        and FC.Clients.CurrentProfessionID(nil, owner) == profession
end

function UI.CloseClassicFilterMenu()
    local context = UI.classicFilterContext
    UI.classicFilterContext = nil
    if context and context.menu and context.menu.Close then context.menu:Close() end
    if UI.menu and UI.menu.owner == UI.recipeFilter then UI.menu:Hide() end
end

function UI.ClearClassicFilters()
    if not UI.IsClassicBrowserCurrent(UI.classicNative, UI.professionID) then return end
    local pref = preferences()
    pref.subgroupReveal = nil
    pref.filter, pref.group, pref.category, pref.search, pref.scroll = "all", nil, nil, "", 0
    pref.onlyMakeable, pref.onlySkillUp, pref.equipmentSlot = nil, nil, nil
    UI.search:SetText("")
    UI.CloseClassicFilterMenu()
    UI.menu:Hide()
    if FC.ClassicProfessions and FC.ClassicProfessions.RevealNativeList then
        FC.ClassicProfessions.RevealNativeList()
    end
    UI.Refresh(true)
end

function UI.ShowClassicFilters(owner)
    local nativeOwner, profession = UI.classicNative, UI.professionID
    if not (owner and owner:IsVisible() and UI.IsClassicBrowserCurrent(nativeOwner, profession)) then return end
    local hasNativeMenu = MenuUtil and MenuUtil.CreateContextMenu
    local toggled = not hasNativeMenu and UI.menu:IsShown() and UI.menu.owner == owner
    UI.CloseClassicFilterMenu()
    if toggled then return end
    local pref = preferences()
    local context = {}
    UI.classicFilterContext = context
    local function isCurrent()
        return UI.classicFilterContext == context and UI.IsClassicBrowserCurrent(nativeOwner, profession)
    end
    local function filterScroll(reset)
        if not reset and (not pref.search or pref.search == "")
            and UI.listViewKey == UI.ClassicRecipeViewKey(pref) then
            pref.scroll = UI.classicScrollOffset or pref.scroll
            return pref
        end
        pref.scroll = 0
    end
    local function filter(key, value)
        if not isCurrent() then return end
        local scroll = filterScroll(key == "sort")
        pref[key] = value
        UI.Refresh(nil, nil, nil, nil, scroll)
    end
    local function choose(category, group)
        if not isCurrent() then return end
        local scroll = filterScroll()
        pref.subgroupReveal = nil
        if category and pref.collapsedCategories then
            local parent
            for _, node in ipairs(UI.classicCategories or {}) do
                if node.depth == 0 then parent = node.key
                elseif node.key == category and parent then
                    pref.subgroupReveal = {category = category, groups = {[parent] = true, [category] = true}}
                    break
                end
            end
        end
        if pref.category == category and pref.group == group then UI.classicVisible = nil end
        pref.category, pref.group = category, group
        UI.Refresh(nil, nil, nil, nil, scroll)
    end
    local groups = {}
    local canExpand, canCollapse = false, false
    if not pref.search or pref.search == "" then
        for _, row in ipairs(visibleClassicRows(UI.list or {}, pref, true)) do
            if row.header then
                groups[#groups + 1] = row.key
                if pref.collapsedCategories and pref.collapsedCategories[row.key] then canExpand = true
                else canCollapse = true end
            end
        end
    end
    local function setCollapsed(collapsed)
        if not isCurrent() or (pref.search and pref.search ~= "") or pref.sort == "cost" then return end
        pref.subgroupReveal = nil
        pref.collapsedCategories = pref.collapsedCategories or {}
        for _, key in ipairs(groups) do pref.collapsedCategories[key] = collapsed or nil end
        pref.scroll, UI.classicVisible = 0, nil
        UI.RenderRecipes()
    end
    local actions = {
        {L.all, function() filter("filter", "all") end},
        {L.favorites, function() filter("filter", "favorites") end},
        {L.sortName, function() filter("sort", "name") end},
        {L.sortDifficulty, function() filter("sort", "difficulty") end},
        {L.sortCost, function() filter("sort", "cost") end},
        {L.allGroups, function() choose(nil, nil) end},
        {L.classicExpandGroups, function() setCollapsed(false) end, disabled = not canExpand},
        {L.classicCollapseGroups, function() setCollapsed(true) end, disabled = not canCollapse},
    }
    if UI.classicEquipmentSlots and #UI.classicEquipmentSlots > 0 then
        local function slotAction(label, slot)
            return {label, function() filter("equipmentSlot", slot) end,
                checked = function() return pref.equipmentSlot == slot end}
        end
        local slotActions = {slotAction(L.classicAllEquipmentSlots)}
        for _, slot in ipairs(UI.classicEquipmentSlots) do
            slotActions[#slotActions + 1] = slotAction(slot.name, slot.key)
        end
        actions[#actions + 1] = {L.classicEquipmentSlotFilter, function()
            if isCurrent() then openMenu(owner, slotActions) end
        end, options = slotActions}
    end
    for _, node in ipairs(UI.classicCategories or {}) do
        local key = node.key
        actions[#actions + 1] = {node.depth == 0 and node.name or "   " .. node.name,
            function() choose(key, nil) end}
    end
    for _, group in ipairs(UI.groupNames or {}) do
        local name = group
        actions[#actions + 1] = {name, function() choose(nil, name) end}
    end
    actions[#actions + 1] = {L.classicMakeableOnly, function() filter("onlyMakeable", not pref.onlyMakeable) end,
        checked = function() return pref.onlyMakeable == true end}
    actions[#actions + 1] = {L.classicSkillUpsOnly, function() filter("onlySkillUp", not pref.onlySkillUp) end,
        checked = function() return pref.onlySkillUp == true end}
    actions[#actions + 1] = {L.classicClearFilters, function()
        if isCurrent() then UI.ClearClassicFilters() end
    end}
    if hasNativeMenu then
        local native = MenuUtil.CreateContextMenu(owner, function(_, root)
            if #actions > 12 and root.SetScrollMode then root:SetScrollMode(260) end
            for _, action in ipairs(actions) do
                if action.options then
                    local submenu = root:CreateButton(action[1])
                    if #action.options > 12 and submenu.SetScrollMode then submenu:SetScrollMode(260) end
                    for _, option in ipairs(action.options) do
                        if submenu.CreateRadio then submenu:CreateRadio(option[1], option.checked, option[2])
                        else submenu:CreateButton(option[1], option[2]) end
                    end
                elseif action.checked and root.CreateCheckbox then root:CreateCheckbox(action[1], action.checked, action[2])
                else
                    local choice = root:CreateButton(action[1], not action.disabled and action[2] or function() end)
                    if action.disabled and choice and choice.SetEnabled then choice:SetEnabled(false) end
                end
            end
        end)
        context.menu = native
        if native and native.SetClosedCallback then
            native:SetClosedCallback(function()
                if UI.classicFilterContext == context then UI.classicFilterContext = nil end
            end)
        end
    else
        openMenu(owner, actions)
    end
end

function UI.ShowEnchantMenu(owner, tradeOnly, page)
    local mode = FC.Enchanting
    if not mode or UI.job and (tradeOnly or UI.job.outputKind ~= "enchant") then return end
    if not page and UI.menu:IsShown() and UI.menu.owner == owner then UI.menu:Hide(); return end
    local actions, records, trade = {}, nil, nil
    local chosen = not tradeOnly and UI.enchant
    local recipeID = chosen and chosen.recipe.id
    local job = UI.job
    local function pickTarget(target)
        if UI.job ~= job or UI.selectedRecipeId ~= recipeID or not UI.enchant then return end
        UI.enchantPickerRecipe = nil
        UI.selectedEnchantTarget, UI.enchantFeedback = target, nil
        UI.Refresh()
        FC:Emit("ENCHANT_ORDER_TARGET_CHANGED")
    end
    if tradeOnly then
        UI.CloseEnchantTargetPicker()
        records, trade = mode.TradeMatches()
    elseif chosen then
        if UI.nativeCraftingFrame and not isNativeRecipeSelected(chosen.recipe) and isOpenProfession(chosen.recipe) then
            UI.dispatching = true
            selectNativeRecipe(chosen.recipe)
            UI.dispatching = nil
        end
        if not page and mode.OpenNativeTargetPicker and mode.OpenNativeTargetPicker(owner, chosen, pickTarget) then
            UI.menu:Hide()
            UI.enchantPickerRecipe = recipeID
            return
        end
        records = mode.Targets(chosen.recipe)
    end
    if not records or #records == 0 then
        notify(tradeOnly and L.enchanting.noRecipes or L.enchanting.noTargets)
        return
    end
    page = math.min(page or 1, math.ceil(#records / 9))
    local first = (page - 1) * 9 + 1
    for index = first, math.min(first + 8, #records) do
        local entry = records[index]
        if tradeOnly then
            local name = entry.ready and "|cff69e084" .. entry.recipe.name .. "|r" or entry.recipe.name
            actions[#actions + 1] = {name, function()
                if not FC.Clients.SameEnchantTarget(trade, mode.CurrentTradeTarget()) then
                    notify(L.enchanting.targetChanged)
                    return
                end
                UI.selectedEnchantTarget = trade
                UI.ignoredEnchantTrade = nil
                selectRecipe(entry.recipe.id)
            end}
        else
            actions[#actions + 1] = {mode.TargetLabel(entry), function() pickTarget(entry) end}
        end
    end
    if page > 1 then
        actions[#actions + 1] = {L.enchanting.previousPage, function() UI.ShowEnchantMenu(owner, tradeOnly, page - 1) end}
    end
    if first + 8 < #records then
        actions[#actions + 1] = {L.enchanting.nextPage, function() UI.ShowEnchantMenu(owner, tradeOnly, page + 1) end}
    end
    openMenu(owner, actions)
end

local function clearQueue()
    if UI.menu then UI.menu:Hide() end
    local ok, reason = FC.Queue.Clear()
    if not ok then notify(reason); return end
    UI.replaces = nil
    changePreview()
    notify(L.queueCleared)
end

local function showPricingMenu(owner)
    if UI.menu:IsShown() and UI.menu.owner == owner then UI.menu:Hide(); return end
    local settings = FC.Logistics.GetSettings()
    local actions = {}
    local function choice(text, field, value, selected)
        actions[#actions + 1] = {(selected and "> " or "") .. text, function()
            settings[field] = value
            UI.Refresh()
            if UI.job then notify(L.pricingPreviewOnly) end
        end}
    end
    local objective, provider = settings.objective or "value", settings.provider or "auto"
    choice(L.planner.minValue, "objective", "value", objective == "value")
    choice(L.planner.minCash, "objective", "cash", objective == "cash")
    choice(L.pricesAuto, "provider", "auto", provider == "auto")
    choice(L.pricesAuctionator, "provider", "auctionator", provider == "auctionator")
    choice(L.pricesTSM, "provider", "tsm", provider == "tsm")
    if provider ~= "auto" then
        choice(L.pricesFallback, "allowFallback", settings.allowFallback ~= true, settings.allowFallback == true)
    end
    local basis = L.displayCostBasis
    if basis then
        for _, mode in ipairs({ "market", "historical", "mixed", "cash" }) do
            choice(basis[mode], "displayCostBasis", mode, (settings.displayCostBasis or "market") == mode)
        end
        choice(basis.unknown, "historicalFallback", "unknown", (settings.historicalFallback or "unknown") == "unknown")
        choice(basis.marketFallback, "historicalFallback", "market", settings.historicalFallback == "market")
        choice(basis.manualFallback, "historicalFallback", "manual", settings.historicalFallback == "manual")
        choice(basis.capFallback, "historicalFallback", "stockpileCap", settings.historicalFallback == "stockpileCap")
    end
    if FC.ClassicProfessions and MenuUtil and MenuUtil.CreateContextMenu then
        local native, profession = UI.classicNative, UI.professionID
        UI.menu:Hide()
        if GameTooltip then GameTooltip:Hide() end
        MenuUtil.CreateContextMenu(owner, function(_, root)
            for _, action in ipairs(actions) do
                local apply = action[2]
                root:CreateButton(action[1], function()
                    if owner:IsVisible() and UI.IsClassicBrowserCurrent(native, profession) then apply() end
                end)
            end
        end)
        return
    end
    openMenu(owner, actions)
end

local function saveRecipeMeta(recipeId, key, value)
    local records = UI.saved.recipeMeta
    local _, canonical, sources = recipeMetadata(recipeId)
    local function write(id)
        id = tostring(id)
        local meta = records[id] or {}
        meta[key] = value
        records[id] = next(meta) and meta or nil
    end
    write(canonical)
    if sources then
        for _, source in ipairs(sources) do
            if records[tostring(source)] then write(source) end
        end
    end
    UI.metaRevision = (UI.metaRevision or 0) + 1
    UI.Refresh(true)
end

function UI.ToggleRecipeFavorite(recipeId)
    local meta = recipeMetadata(recipeId)
    saveRecipeMeta(recipeId, "favorite", not (meta and meta.favorite) and true or nil)
end

local function editRecipeMeta(recipeId, key, prompt, limit)
    local menu = UI.menu
    if not menu.editor then
        local field = edit(menu, 149, nil, function(value)
            local trimmed = value:match("^%s*(.-)%s*$")
            saveRecipeMeta(menu.recipeId, menu.metaKey, trimmed ~= "" and trimmed or nil)
            menu:Hide()
        end)
        field:SetPoint("TOPLEFT", 7, -22)
        field:SetAutoFocus(true)
        field:SetScript("OnEscapePressed", function() menu:Hide() end)
        menu.editor = field
        menu.editorPrompt = label(menu, "", "GameFontNormalSmall")
        menu.editorPrompt:SetPoint("TOPLEFT", 7, -5)
        menu:HookScript("OnHide", function()
            field:ClearFocus()
            field:Hide()
            menu.editorPrompt:Hide()
        end)
    end
    for _, control in ipairs(menu.actions) do control:Hide() end
    menu.metaKey = key
    menu:SetHeight(48)
    menu.editorPrompt:SetText(prompt)
    local meta = recipeMetadata(recipeId)
    menu.editor:SetMaxLetters(limit)
    menu.editor:SetText(meta and meta[key] or "")
    menu.editor:Show()
    menu.editorPrompt:Show()
    menu:Show()
end

local function registerNativeRecipeMetadata(page)
    if not Menu or not Menu.ModifyMenu then return end
    local list = page.RecipeList
    local function rowRecipeID(owner)
        local scrollBox = list.ScrollBox
        if not UI.window:IsVisible() or not scrollBox or not scrollBox.FindFrame
            or not owner or not owner.GetElementData then return end
        local node = owner:GetElementData()
        if not node or scrollBox:FindFrame(node) ~= owner then return end
        local _, id = nativeRecipeInfo(node)
        return id
    end
    Menu.ModifyMenu("MENU_PROFESSIONS_RECIPE_LIST_FAVORITE", function(owner, root)
        local id = rowRecipeID(owner)
        if not id or not FC.Catalog.Get(id) then return end
        local meta = UI.saved.recipeMeta[tostring(id)]
        local function editField(key, labelText, prompt, limit)
            root:CreateButton(labelText, function()
                if rowRecipeID(owner) ~= id then return end
                placeMenu(owner, id)
                editRecipeMeta(id, key, prompt, limit)
            end)
        end
        root:CreateDivider()
        editField("group", meta and meta.group and L.recipeGroup:format(meta.group) or L.group, L.groupHint, 48)
        editField("note", L.editNote, L.note, 160)
    end)
end

showRecipeMenu = function(row, recipeId)
    local menu = UI.menu
    if menu:IsShown() and menu.owner == row and menu.recipeId == recipeId then menu:Hide(); return end
    local meta = recipeMetadata(recipeId) or {}
    local function editMetadata(key, prompt, limit)
        placeMenu(row, recipeId)
        editRecipeMeta(recipeId, key, prompt, limit)
    end
    local actions = {
        {meta.favorite and L.unfavorite or L.favorite, function()
            UI.ToggleRecipeFavorite(recipeId)
        end},
        {L.group, function() editMetadata("group", L.groupHint, 48) end},
        {L.editNote, function() editMetadata("note", L.note, 160) end},
    }
    local tracking = FC.ClassicRecipeTracking
    local recipe = tracking and FC.Catalog.Get(recipeId)
    if recipe and isOpenProfession(recipe) and tracking.CanTrack(recipe) then
        actions[#actions + 1] = {L.classicTrackRecipe, function()
            tracking.SetTracked(recipeId, not tracking.IsTracked(recipeId))
        end, checked = function() return tracking.IsTracked(recipeId) end}
    end
    local owner, profession = UI.classicNative, UI.professionID
    for _, action in ipairs(actions) do
        local callback = action[2]
        action[2] = function()
            local record = row.record
            if row:IsVisible() and record and record.recipe and record.recipe.id == recipeId
                and UI.IsClassicBrowserCurrent(owner, profession) then callback() end
        end
    end
    if MenuUtil and MenuUtil.CreateContextMenu then
        menu:Hide()
        if GameTooltip then GameTooltip:Hide() end
        MenuUtil.CreateContextMenu(row, function(_, root)
            for _, action in ipairs(actions) do
                if action.checked and root.CreateCheckbox then root:CreateCheckbox(action[1], action.checked, action[2])
                else root:CreateButton(action[1], action[2]) end
            end
        end)
        return
    end
    openMenu(row, actions, recipeId)
end

local function selectGraphNode(node, path)
    if node.nativePreview or UI.pendingQuantity or UI.recipeSelectionPending then return end
    if node ~= currentTree() and node.itemID then
        local recipes = UI.catalog.byOutput[node.itemID]
        local recipeID = UI.catalog.recipesById[node.recipeId] and node.recipeId or recipes and recipes[1]
        if recipeID then
            selectRecipe(recipeID)
            return
        end
    end
    UI.nodePath = path
    inspect()
end

local function nativeCraftingLevel(page)
    local base = page:GetFrameLevel() + 30
    local prices = _G.AuctionatorCraftingInfoProfessionsFrame
    if prices and prices.GetParent and prices:GetParent() == page.SchematicForm and prices.GetFrameLevel then
        return math.max(base, prices:GetFrameLevel() + 30)
    end
    return base
end

local function createWorkspace(parent, top, nativeList)
    local function hint(control, text)
        control:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            local value = type(text) == "function" and text() or text
            if type(value) ~= "string" then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(value)
            GameTooltip:Show()
        end)
        control:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    end
    local content = CreateFrame("Frame", nil, parent)
    if nativeList then content:SetPoint("TOPLEFT", nativeList, "TOPRIGHT", 4, 0)
    else content:SetPoint("TOPLEFT", 5, top) end
    content:SetPoint("BOTTOMRIGHT", -6, 5)
    content:SetFrameLevel(nativeList and nativeCraftingLevel(parent) or parent:GetFrameLevel() + 30)
    if content.SetClipsChildren then content:SetClipsChildren(true) end
    if nativeList then tint(content, 0.112, 0.089, 0.069)
    else tint(content, 0.080, 0.065, 0.051) end
    if nativeList then professionArt(content) end
    content:EnableMouse(true)
    UI.window = content

    local work = CreateFrame("Frame", nil, content)
    work:SetPoint("TOPLEFT", nativeList and 9 or 194, -8)
    work:SetPoint("BOTTOMRIGHT", -8, 7)
    local native = button(work, L.native, 76, function()
        if nativeList then
            UI.ShowNative(FC.target == "retail" and selectedRecipe() or nil)
        else UI.SetClassicDetails(not UI.classicDetailMode) end
    end)
    native:SetPoint("TOPRIGHT", 0, 0)
    if not nativeList then
        UI.classicViewToggle = native
        if not FC.ClassicRecipeDetails then native:Hide() end
    end
    if FC.NetworkCraftControls and FC.NetworkCraftControls.CreateInline then
        UI.craftPreferences = FC.NetworkCraftControls.CreateInline(work, function()
            local recipe = selectedRecipe()
            return recipe and recipe.professionId or UI.professionID, recipe, recipe and recipe.professionName
        end)
        content:HookScript("OnShow", FC.NetworkCraftControls.RefreshNative)
        content:HookScript("OnHide", FC.NetworkCraftControls.RefreshNative)
    end
    UI.status = label(work)
    UI.status:SetPoint("BOTTOMLEFT", 1, 2)
    UI.status:SetPoint("BOTTOMRIGHT", -1, 2)
    UI.status:SetHeight(26)
    UI.status:SetWordWrap(true)
    UI.statusMeasure = label(work)
    UI.statusMeasure:SetWordWrap(true)
    UI.statusMeasure:Hide()

    local plan = CreateFrame("Frame", nil, work)
    UI.plan = plan
    plan:SetPoint("TOPLEFT", 0, -25)
    plan:SetPoint("BOTTOMRIGHT", 0, 32)
    work:HookScript("OnSizeChanged", fitWorkbenchStatus)
    if plan.SetClipsChildren then plan:SetClipsChildren(true) end
    UI.graph = FC.Graph.New(plan, itemInfo, selectGraphNode,
        function(owner, node, previous, craftOutput, materialStock)
            if node.outputKind == "enchant" then
                if not GameTooltip then return end
                local description = owner.entry.description
                if previous and previous.outputKind == "enchant" and previous.name == node.name
                    and owner.tooltipEnchantDescription == description then return end
                owner.tooltipEnchantDescription = description
                GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
                GameTooltip:SetText(node.name)
                if description then GameTooltip:AddLine(description, 1, 1, 1, true) end
                GameTooltip:Show()
            else
                local advice = UI.CraftPurchaseAdvice(node)
                local catalog = FC.Catalog
                local getReceipt = catalog and catalog.GetLastCraftOutput
                local getBatch = catalog and catalog.GetLastNativeCraftBatch
                local job = not owner.entry.parent and UI.job
                local task = job and graphOutputRecipe(nil, job)
                local rank = task and task.craftingQuality or (not node.recipeLevel and node.craftingQuality) or nil
                local id = task and task.craftingQuality and task.nativeRecipeID or node.recipeId
                local variant = task and task.craftingQuality and task.outputVariantKey
                    or job and job.goal and job.goal.outputVariant or (rank or node.recipeLevel) and node.itemLink
                local readHistory = not node.leveledQuality and id and (not job or variant
                    or type(id) ~= "string" or not id:match("^level:"))
                local receipt = readHistory and getReceipt and getReceipt(id, node.itemID, node.recipeLevel, variant, rank)
                if receipt and node.nativePreview and receipt.itemID ~= node.itemID then receipt = nil end
                local output = FC.CraftOutput
                local recipe
                if not UI.job then
                    if not owner.entry.parent then recipe = FC.Catalog.Get(node.recipeId) or selectedRecipe()
                    elseif node.crafts and #node.crafts == 1 then recipe = FC.Catalog.Get(node.recipeId) end
                end
                if recipe and (recipe.id ~= node.recipeId or not node.nativePreview and recipe.outputItemID ~= node.itemID) then
                    recipe = nil
                end
                if recipe and recipe.legacy and not owner.entry.parent and catalog.GetLastClassicNativeCraftBatch then
                    getBatch = catalog.GetLastClassicNativeCraftBatch
                end
                local batch = readHistory and getBatch and getBatch(id, node.itemID, node.recipeLevel, variant, rank)
                local native = FC.CraftOutputNative
                local observed = node.leveledQuality and native and native.LeveledQualityText
                    and native.LeveledQualityText(node.leveledQuality)
                    or output and output.ObservationText(receipt, batch)
                local profile = node.outputProfile or recipe and
                    (not owner.entry.parent and UI.previewOutputProfile or recipe.outputProfile)
                if output and profile then
                    local specialization = output.SpecializationText and output.SpecializationText(profile, UI.job ~= nil)
                    if specialization then observed = observed and specialization .. "\n" .. observed or specialization end
                    local bonus = output.BonusText(profile, not UI.job)
                    if bonus then observed = observed and observed .. "\n" .. bonus or bonus end
                end
                if node.concentrationCost and node.concentrationCost > 0 then
                    local cost = L.craftOutputSelectedConcentration:format(node.concentrationCost)
                    observed = observed and observed .. "\n" .. cost or cost
                end
                local recipeLevel = node.recipeLevel or recipe and recipe.recipeLevel
                if recipeLevel then
                    local level = L.craftOutputSelectedRecipeLevel:format(recipeLevel)
                    observed = observed and level .. "\n" .. observed or level
                end
                if UI.job and not owner.entry.parent then
                    local _, _, _, _, range = UI.QueueTooltipOutput({job = UI.job})
                    if range then observed = observed and range .. "\n" .. observed or range end
                elseif recipe and not owner.entry.parent then
                    local range = output and output.RecipeRangeText
                    local text = range and range(recipe, profile)
                    if text then observed = observed and text .. "\n" .. observed or text end
                end
                if craftOutput then observed = observed and craftOutput .. "\n" .. observed or craftOutput end
                if materialStock then observed = observed and observed .. "\n" .. materialStock or materialStock end
                if previous and previous.outputKind ~= "enchant" and previous.itemID == node.itemID
                    and previous.itemLink == node.itemLink
                    and owner.tooltipAdvice == advice and owner.tooltipOutputObservation == observed then return end
                owner.tooltipAdvice, owner.tooltipOutputObservation = advice, observed
                tooltip(owner, node.itemID, node.itemLink, advice, observed)
            end
        end)
    UI.graph.compact = nativeList ~= nil or UI.classicDock ~= nil
    UI.graph.responsive = true
    if not nativeList and FC.ClassicWorkbenchSkin then FC.ClassicWorkbenchSkin.StyleGraph(UI.graph.frame) end
    UI.graph.frame:SetPoint("TOPLEFT", plan, "TOPLEFT", 0, 0)
    UI.graph.frame:SetPoint("TOPRIGHT", plan, "TOPRIGHT", 0, 0)
    UI.graph.onExtentChanged = UI.RenderQueue
    UI.emptyPlan = label(plan, L.pickRecipe)
    UI.emptyPlan:SetPoint("TOPLEFT", UI.graph.frame, "TOPLEFT", 13, -14)
    UI.emptyPlan:SetPoint("TOPRIGHT", UI.graph.frame, "TOPRIGHT", -13, -14)
    UI.recipeAuctionator = button(work, L.auctionatorButton, 88, searchCurrentRecipe)
    UI.recipeAuctionator:SetPoint("TOPLEFT")
    UI.auctionPriceButton = button(work, L.auctionCheckPrices, 94, checkAuctionPrices)
    place(UI.auctionPriceButton, UI.recipeAuctionator, 2)
    updateRecipeAuctionator()
    UI.menu = CreateFrame("Frame", nil, nativeList and plan or work)
    UI.menu:SetSize(163, 30)
    UI.menu:EnableMouse(true)
    UI.menu.actions = {}
    tint(UI.menu, 0.172, 0.127, 0.082)
    UI.menu:Hide()

    local estimate = CreateFrame("Button", nil, plan)
    UI.estimate = estimate
    estimate:SetHeight(28)
    estimate:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    estimate:SetScript("OnClick", showPricingMenu)
    UI.planCost = label(estimate)
    UI.planProfit = label(estimate)
    UI.planCooldown = label(estimate)
    UI.planCost:SetPoint("TOPLEFT")
    UI.planProfit:SetPoint("TOPLEFT", 0, -13)
    UI.planProfit:SetPoint("TOPRIGHT", 0, -13)
    UI.planCooldown:SetPoint("TOPRIGHT")
    UI.planCooldown:SetWidth(136)
    UI.planCooldown:SetJustifyH("RIGHT")
    for _, field in ipairs({UI.planCost, UI.planProfit, UI.planCooldown}) do
        field:SetWordWrap(false)
    end
    estimate:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.planEconomicsHint)
        local settings, basis = FC.Logistics.GetSettings(), L.displayCostBasis
        local mode = settings.displayCostBasis
        GameTooltip:AddLine(basis[mode] or basis.market)
        if (mode == "historical" or mode == "mixed") and settings.historicalFallback == "stockpileCap" then
            GameTooltip:AddLine(basis.capFallback)
        end
        if UI.planSummary and UI.planSummary ~= "" then GameTooltip:AddLine(UI.planSummary) end
        if UI.planCostDetail then GameTooltip:AddLine(UI.planCostDetail) end
        local advice = UI.CraftPurchaseAdvice(currentTree())
        if advice then GameTooltip:AddLine(advice, 1, 0.25, 0.22, true) end
        if UI.planObjective then GameTooltip:AddLine(UI.planObjective) end
        if UI.planSaleDetail then GameTooltip:AddLine(UI.planSaleDetail) end
        if UI.planSurplusDetail then GameTooltip:AddLine(UI.planSurplusDetail) end
        if UI.planProfitDetail then GameTooltip:AddLine(UI.planProfitDetail) end
        if UI.planExpectedDetail then GameTooltip:AddLine(UI.planExpectedDetail, 0.9, 0.85, 0.72, true) end
        addPriceEvidence(UI.planPrice, UI.planPriceUnknown)
        if UI.planCooldown:IsShown() then GameTooltip:AddLine(UI.planCooldown:GetText()) end
        GameTooltip:AddLine(L.pricingMenuHint, 0.85, 0.78, 0.62)
        GameTooltip:Show()
    end)
    estimate:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    local toolbarWrapped, auctionatorShown, toolbarWidth
    UI.layoutToolbar = function(width)
        local auctionator = UI.recipeAuctionator:IsShown()
        local checkPrices = UI.auctionPriceButton:IsShown()
        local marketWidth = (auctionator and UI.recipeAuctionator:GetWidth() or 0)
            + (checkPrices and UI.auctionPriceButton:GetWidth() or 0) + (auctionator and checkPrices and 2 or 0)
        local rightWidth = native and native:GetWidth() or 0
        local wrap = marketWidth > 0 and width < marketWidth + rightWidth + 4
        local marketLayoutChanged = toolbarWrapped ~= wrap or auctionatorShown ~= auctionator
        if not marketLayoutChanged and toolbarWidth == width then return end
        toolbarWidth = width
        if marketLayoutChanged then
            toolbarWrapped, auctionatorShown = wrap, auctionator
            local offset = wrap and -22 or 0
            UI.recipeAuctionator:SetPoint("TOPLEFT", 0, offset)
            UI.auctionPriceButton:ClearAllPoints()
            if auctionator then place(UI.auctionPriceButton, UI.recipeAuctionator, 2)
            else UI.auctionPriceButton:SetPoint("TOPLEFT", 0, offset) end
        end
        local top = wrap and -47 or -25
        if UI.craftPreferences then
            UI.craftPreferences:SetPoint("TOPLEFT", 0, top)
            top = top - FC.NetworkCraftControls.LayoutInline(UI.craftPreferences, width) - 3
        end
        plan:SetPoint("TOPLEFT", 0, top)
    end
    UI.quantity = edit(plan, 33, nil, function()
        if not UI.pendingQuantity and not UI.pendingDraft then UI.OnQuantityChanged() end
    end)
    UI.quantity:SetMaxLetters(4)
    UI.quantity:SetNumeric(true)
    UI.quantity:SetText(tostring(UI.saved.quantity or 1))
    UI.quantity:HookScript("OnTextChanged", function(_, byUser) if byUser then UI.OnQuantityChanged(true) end end)
    UI.craftOne = button(plan, L.craft, 82, function() craftSelected(false) end)
    UI.craftAll = button(plan, L.craftAll, 82, function() craftSelected(true) end)
    UI.queuePlan = button(plan, L.queue, 82, function() acceptPlan() end)
    for _, control in ipairs({UI.craftOne, UI.craftAll}) do
        control:SetScript("OnEnter", function(self)
            if not GameTooltip then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local ready = UI.ReadyCraftChain()
            local text = self == UI.craftOne and L.craftHint or L.craftAllHint
            local recipe = not UI.job and selectedRecipe()
            if self == UI.craftOne and UI.GetClassicNativeAction(recipe) then
                text = recipe.nativeRuneforge and L.classicRuneforgeActionHint or L.classicNativeActionHint
            end
            if ready then
                local recipe = FC.Catalog.Get(ready.task.recipeId)
                local name = recipe and recipeName(recipe) or itemInfo(ready.task.outputItemID)
                text = L.orderContinueCraftHint:format(ready.task.remainingExecutions, name)
            end
            GameTooltip:SetText(text, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        control:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    end
    UI.quantityType = button(plan, UI.saved.quantityMode == "Crafts" and L.craftCount or L.itemCount, 55, function(self)
        if UI.menu:IsShown() and UI.menu.owner == self then UI.menu:Hide(); return end
        local recipe = selectedRecipe()
        local variableYield = UI.OrderHasVariableYield(recipe, UI.job or UI.preview)
        local items, casts = variableYield and L.orderItems or L.itemCount, variableYield and L.orderCasts or L.craftCount
        local function mode(units, intent)
            UI.saved.quantityMode, UI.saved.intent = units, intent
            self:SetText(units == "Crafts" and casts or items)
            changePreview()
        end
        local function demand(intent)
            if recipe and UI.GetOutputDisposition(recipe) then saveRecipeMeta(recipe.id, "outputDisposition", nil) end
            mode("Items", intent)
        end
        local function setCasts()
            if recipe and UI.GetOutputDisposition(recipe) == "deliver" then saveRecipeMeta(recipe.id, "outputDisposition", nil) end
            mode("Crafts", "additional")
        end
        local actions = {
            {items, function() mode("Items", UI.saved.intent) end,
                checked = variableYield and function() return UI.saved.quantityMode ~= "Crafts" end or nil},
            {casts, setCasts, checked = variableYield and function() return UI.saved.quantityMode == "Crafts" end or nil},
            {L.additional, function() demand("additional") end},
            {L.stockUpTo, function() demand("stockUpTo") end},
            {L.delivery, function() demand("delivery") end},
        }
        if recipe and variableYield and not UI.job and UI.GetOutputDisposition(recipe) ~= "deliver" then
            local function policy(value)
                if UI.replaces then UI.replacementBonusPolicy = value
                else saveRecipeMeta(recipe.id, "bonusPolicy", value) end
                changePreview()
            end
            local minimum = UI.OrderBonusPolicy(recipe) == "minimum"
            actions[#actions + 1] = {L.orderUseBonus, function() policy(nil) end,
                checked = function() return not minimum end}
            actions[#actions + 1] = {L.orderKeepMinimum, function() policy("minimum") end,
                checked = function() return minimum end}
        end
        openMenu(self, actions)
    end)
    UI.quantityType:SetScript("OnEnter", function(self)
        if not GameTooltip or not UI.planSummary or UI.planSummary == "" then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(UI.planSummary, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    UI.quantityType:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    local function stepQuantity(delta)
        local current = enteredQuantity() or 1
        local nextCount = math.min(MAX_CRAFT_QUANTITY, math.max(1, current + delta))
        if enteredQuantity() == nextCount then return end
        UI.quantity:SetText(tostring(nextCount))
        UI.OnQuantityChanged(true)
    end
    local steps = CreateFrame("Frame", nil, plan)
    UI.amountSteps = steps
    steps:SetSize(94, 18)
    UI.quantityFirst = button(steps, L.zoomOut .. "10", 25, function() stepQuantity(-10) end)
    UI.quantityDown = button(steps, L.zoomOut, 18, function(_, mouse) stepQuantity(mouse == "RightButton" and -10 or -1) end)
    UI.quantityUp = button(steps, L.zoomIn, 18, function(_, mouse) stepQuantity(mouse == "RightButton" and 10 or 1) end)
    UI.quantityLast = button(steps, L.zoomIn .. "10", 25, function() stepQuantity(10) end)
    UI.quantityDown:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    UI.quantityUp:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    UI.quantityFirst:SetPoint("LEFT")
    place(UI.quantityDown, UI.quantityFirst, 2)
    place(UI.quantityUp, UI.quantityDown, 2)
    UI.quantityLast:SetPoint("RIGHT")
    for _, control in ipairs({UI.quantityFirst, UI.quantityDown, UI.quantityUp, UI.quantityLast}) do
        control:SetHeight(18)
    end
    plan:HookScript("OnHide", stopCooldownTicker)

    if not nativeList then
        UI.listPane = CreateFrame("Frame", nil, content, BackdropTemplateMixin and "BackdropTemplate" or nil)
        if FC.ClassicWorkbenchSkin then
            FC.ClassicWorkbenchSkin.StyleRecipeList(UI.listPane)
        else
            local background = UI.listPane:CreateTexture(nil, "BACKGROUND")
            background:SetPoint("TOPLEFT", 2, -2)
            background:SetPoint("BOTTOMRIGHT", -2, 2)
            background:SetColorTexture(0.028, 0.022, 0.016, 0.79)
        end
        if UI.listPane.SetBackdrop then
            UI.listPane:SetBackdrop({edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 8})
            UI.listPane:SetBackdropBorderColor(0.64, 0.48, 0.28, 0.68)
        end
        UI.listPane:SetPoint("TOPLEFT", 7, -8)
        UI.listPane:SetPoint("BOTTOMLEFT", 7, 8)
        UI.listPane:SetWidth(248)
        work:SetPoint("TOPLEFT", UI.listPane, "TOPRIGHT", 9, 0)
        UI.listPane:EnableMouseWheel(true)
        UI.listPane:SetScript("OnMouseWheel", function(_, delta) listScroll(-delta) end)
        UI.search = edit(UI.listPane, 135, SEARCH or L.search, function() end)
        UI.search:SetPoint("TOPLEFT", 9, -7)
        UI.search:SetPoint("TOPRIGHT", -91, -7)
        UI.search:HookScript("OnArrowPressed", UI.NavigateClassicSearch)
        UI.search:HookScript("OnTextChanged", function(self, user)
            if not user or not UI.IsClassicBrowserCurrent(UI.classicNative, UI.professionID) then return end
            local pref = preferences()
            pref.search, pref.scroll = self:GetText(), 0
            UI.Schedule(true)
        end)
        UI.recipeFilter = button(UI.listPane, L.classicFilter, 80, UI.ShowClassicFilters)
        UI.recipeFilter:SetPoint("TOPRIGHT", -5, -6)
        hint(UI.recipeFilter, function()
            local pref = preferences()
            local applied = {}
            if pref.filter == "favorites" then applied[#applied + 1] = L.favorites end
            if pref.onlyMakeable then applied[#applied + 1] = L.classicMakeableOnly end
            if pref.onlySkillUp then applied[#applied + 1] = L.classicSkillUpsOnly end
            local slot = FC.RecipeList.EquipmentSlotName(pref.equipmentSlot)
            if slot then applied[#applied + 1] = slot end
            if UI.selectedClassicCategory then applied[#applied + 1] = UI.selectedClassicCategory end
            if pref.group then applied[#applied + 1] = pref.group end
            return #applied > 0 and table.concat(applied, " · ") or L.classicFilter
        end)
        UI.recipeFilterClear = CreateFrame("Button", nil, UI.listPane, "UIPanelCloseButton")
        UI.recipeFilterClear:SetSize(19, 19)
        UI.recipeFilterClear:SetPoint("TOPRIGHT", UI.recipeFilter, "TOPRIGHT", 4, 8)
        UI.recipeFilterClear:SetScript("OnClick", UI.ClearClassicFilters)
        hint(UI.recipeFilterClear, function() return L.classicClearFilters end)
        UI.recipeFilterClear:Hide()
        local divider = UI.listPane:CreateTexture(nil, "BORDER")
        divider:SetPoint("TOPLEFT", 5, -(CLASSIC_RECIPE_TOP - 3))
        divider:SetPoint("TOPRIGHT", -5, -(CLASSIC_RECIPE_TOP - 3))
        divider:SetHeight(1)
        divider:SetColorTexture(0.48, 0.36, 0.23, 0.40)
        UI.listProgress = label(UI.listPane)
        UI.listProgress:SetPoint("BOTTOMLEFT", 6, 2)
        UI.listProgress:SetPoint("BOTTOMRIGHT", -48, 2)
        UI.listProgress:SetWordWrap(false)
        UI.recipeLater = button(UI.listPane, "▼", 18, function() listScroll(1) end)
        UI.recipeLater:SetSize(15, 15)
        UI.recipeLater:SetPoint("BOTTOMRIGHT", -3, 5)
        UI.recipeEarlier = button(UI.listPane, "▲", 18, function() listScroll(-1) end)
        UI.recipeEarlier:SetSize(15, 15)
        UI.recipeEarlier:SetPoint("TOPRIGHT", -3, -CLASSIC_RECIPE_TOP)
        local scrollbar = CreateFrame("Slider", nil, UI.listPane)
        if scrollbar.SetOrientation and scrollbar.SetThumbTexture and scrollbar.SetValueStep then
            scrollbar:SetPoint("TOP", UI.recipeEarlier, "BOTTOM", 0, -3)
            scrollbar:SetPoint("BOTTOM", UI.recipeLater, "TOP", 0, 3)
            scrollbar:SetWidth(13)
            scrollbar:SetOrientation("VERTICAL")
            scrollbar:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
            scrollbar:SetValueStep(1)
            if scrollbar.SetObeyStepOnDrag then scrollbar:SetObeyStepOnDrag(true) end
            local track = scrollbar:CreateTexture(nil, "BACKGROUND")
            track:SetPoint("TOP", 0, 0)
            track:SetPoint("BOTTOM", 0, 0)
            track:SetWidth(3)
            track:SetColorTexture(0.36, 0.27, 0.16, 0.52)
            local thumb = scrollbar.GetThumbTexture and scrollbar:GetThumbTexture()
            if thumb then thumb:SetVertexColor(0.89, 0.72, 0.46) end
            scrollbar:SetScript("OnValueChanged", function(_, value)
                if UI.paintingRecipeScroll then return end
                listScroll(math.floor(value + 0.5), true)
            end)
            UI.recipeSlider = scrollbar
        else scrollbar:Hide() end
    end

    local queue = CreateFrame("Frame", nil, plan, "BackdropTemplate")
    queue:SetPoint("BOTTOMLEFT", 0, QUEUE_ACTION_HEIGHT)
    queue:SetPoint("TOPRIGHT", UI.graph.frame, "BOTTOMRIGHT", 0, -GRAPH_GAP)
    UI.queuePane = queue
    tint(queue, 0.055, 0.045, 0.034)
    if queue.SetBackdrop then
        queue:SetBackdrop({edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 9})
        queue:SetBackdropBorderColor(0.60, 0.44, 0.26, 0.9)
    end
    queue:EnableMouseWheel(true)
    queue:SetScript("OnMouseWheel", function(_, delta) queueScroll(-delta) end)
    if FC.CraftBatch then
        local ticker = CreateFrame("Frame", nil, queue)
        local elapsed = 0
        ticker:Hide()
        ticker:SetScript("OnUpdate", function(_, delta)
            elapsed = elapsed + delta
            if elapsed < 0.08 then return end
            elapsed = 0
            local row, batch = UI.queueCastRow, FC.CraftBatch
            if row then batch.PaintQueueRow(row, batch.GetQueueProgress(row.castSummary, batch.GetQueueCast())) end
        end)
        UI.queueCastTicker = ticker
    end
    queue:Hide()
    local function cancelQueueOrder(group)
        local selected
        for _, member in ipairs(group.jobs) do
            if UI.job == member then selected = true; break end
        end
        local ok, reason = FC.Queue.Clear(group.jobs)
        if not ok then notify(reason); return false end
        if selected then changePreview() end
        return true
    end
    UI.queueLater = button(queue, "v", 18, function() queueScroll(1) end)
    UI.queueLater:SetSize(18, 17)
    UI.queueLater:SetPoint("BOTTOMRIGHT", -2, 1)
    UI.queueEarlier = button(queue, "^", 18, function() queueScroll(-1) end)
    UI.queueEarlier:SetSize(18, 17)
    UI.queueEarlier:SetPoint("TOPRIGHT", -2, -1)

    UI.process = button(plan, L.processShort, 67, processNext)
    UI.process:SetPoint("BOTTOMLEFT")
    UI.AttachEssenceProcess(UI.process)
    UI.queueClear = button(plan, L.queueClear, 45, clearQueue)
    place(UI.queueClear, UI.process, 4)
    UI.graphShoppingButton = button(plan, L.auctionShopping, 97, function(_, mouse)
        if mouse == "RightButton" then
            local auction = activeAuctionHouse()
            if auction and #draftAuctionEntries() > 0 then openShoppingAt(auction, nil, true) end
        else
            toggleShoppingList()
        end
    end)
    UI.graphShoppingButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    UI.graphShoppingButton:SetPoint("BOTTOMRIGHT")
    UI.queueToggle = button(plan, L.queued, 37, toggleQueue)
    UI.queueToggle:SetPoint("RIGHT", UI.graphShoppingButton, "LEFT", -4, 0)

    UI.craftAll:SetPoint("BOTTOMLEFT", plan, "BOTTOMLEFT", 0, 23)
    UI.craftOne:SetPoint("BOTTOMRIGHT", plan, "BOTTOMRIGHT", 0, 23)
    if FC.Enchanting and FC.Enchanting.Preview then
        UI.enchantTargetButton = button(plan, L.enchanting.chooseTarget, 148, function(owner, mouse)
            if mouse == "RightButton" then
                UI.CloseEnchantTargetPicker()
                UI.menu:Hide()
                UI.selectedEnchantTarget, UI.enchantFeedback = nil, nil
                UI.ignoredEnchantTrade = UI.enchantTrade
                UI.Refresh()
                FC:Emit("ENCHANT_ORDER_TARGET_CHANGED")
            else
                UI.ShowEnchantMenu(owner)
            end
        end)
        UI.enchantTargetButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        UI.enchantTargetButton:SetScript("OnEnter", function(owner)
            if not GameTooltip then return end
            local target = UI.enchantTarget
            GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
            if target then
                if target.link then GameTooltip:SetHyperlink(target.link)
                else GameTooltip:SetText(FC.Enchanting.TargetLabel(target)) end
                GameTooltip:AddLine(ENCHANT_TARGET_TOOLTIP_CLICK_TO_REPLACE or L.enchanting.changeTarget, 1, 1, 1, true)
            else
                GameTooltip:SetText(ENCHANT_TARGET_TOOLTIP_CLICK_TO_ADD or L.enchanting.chooseTarget)
            end
            GameTooltip:Show()
        end)
        UI.enchantTargetButton:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        UI.enchantTargetButton:SetPoint("BOTTOMLEFT", plan, "BOTTOMLEFT", 0, 23)
        UI.enchantTargetButton:SetHeight(18)
        UI.enchantTargetButton:Hide()
        UI.enchantTradeButton = button(plan, L.enchanting.tradeRecipes, 104, function(owner) UI.ShowEnchantMenu(owner, true) end)
        UI.enchantTradeButton:SetPoint("BOTTOMLEFT", plan, "BOTTOMLEFT", 0, 44)
        UI.enchantTradeButton:SetHeight(18)
        UI.enchantTradeButton:Hide()
    end
    UI.queuePlan:SetPoint("BOTTOMRIGHT", plan, "BOTTOMRIGHT", 0, 44)
    UI.queueAll = button(plan, L.queueAll, 82, queueAllSelected)
    UI.queueAll:SetPoint("BOTTOMLEFT", plan, "BOTTOMLEFT", 0, 44)
    UI.craftNext = button(plan, L.craftNext, 94, function()
        local followup, shown = professionFollowup(), UI.shownProfessionAction
        if shown and shown.canAct == true and not shown.nativeCraftPrepared
            and followup and followup.ClickProfessionWindowAction then
            followup.ClickProfessionWindowAction(shown)
        end
    end)
    UI.craftNext:SetHeight(18)
    UI.craftNext:SetPoint("BOTTOM", plan, "BOTTOM", 0, 44)
    UI.craftNext:Hide()
    steps:SetPoint("BOTTOM", plan, "BOTTOM", 0, 23)
    UI.quantityType:SetPoint("BOTTOMRIGHT", plan, "BOTTOM", 8, 65)
    place(UI.quantity, UI.quantityType, 6)
    local craftControls = {UI.queueAll, UI.queuePlan, UI.craftAll, UI.craftOne, UI.quantityType}
    for _, control in ipairs(craftControls) do control:SetHeight(18) end
    local function layoutCraftControls(_, width)
        local actionWidth = math.max(62, math.min(104, math.floor((width - 106) / 2)))
        for i = 1, 4 do craftControls[i]:SetWidth(actionWidth) end
        if UI.enchantTargetButton then
            UI.enchantTargetButton:SetWidth(math.max(80, width - actionWidth - 6))
            UI.enchantTradeButton:SetWidth(actionWidth)
        end
        UI.layoutToolbar(width)
        UI.RenderQueue()
    end
    plan:HookScript("OnSizeChanged", layoutCraftControls)
    layoutCraftControls(plan, plan:GetWidth())
    estimate:SetPoint("BOTTOMLEFT", plan, "BOTTOMLEFT", 2, 89)
    estimate:SetPoint("BOTTOMRIGHT", plan, "BOTTOMRIGHT", -2, 89)

    hint(UI.queueAll, L.queueAllHint)
    hint(UI.queueToggle, L.queueToggleHint)
    hint(UI.graphShoppingButton, function()
        if activeAuctionHouse() and #draftAuctionEntries() > 0 then return L.shoppingThisCraftHint end
    end)
    hint(UI.process, function()
        if UI.yieldReviewJob then return L.reviewYieldHint end
        local recovery = UI.carriedRecovery
        if recovery then
            if recovery.remainingExecutions == 0 then return L.queueResumeFinishHint:format(recovery.quantity) end
            return L.queueResumeHint:format(recovery.quantity)
        end
        if UI.recoveryProfession then return L.openRecoveryProfessionHint:format(UI.recoveryProfession) end
        local stopped = queueRecoveryJob()
        if stopped and not canReplanFromBags(stopped) then return L.processStoppedHint end
        if modernProfessions then return L.processQueueHint end
    end)
    hint(UI.craftNext, function()
        local action = UI.shownProfessionAction
        if not action then return end
        local selection = action.logistics
        if selection and selection.resume then
            if selection.remainingOutput == 0 then return L.queueResumeFinishHint:format(selection.carriedOutput) end
            return L.queueResumeHint:format(selection.carriedOutput)
        end
        if action.nativeCraftPrepared then return L.craftNextPreparedHint:format(action.nativeCraftPrepared) end
        return L.craftNextHint:format(action.name or "")
    end)
    UI.ensureQueueRow = function(index)
        local row = CreateFrame("Button", nil, queue)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, mouse)
            if mouse == "RightButton" then UI.ShowQueueYieldSettings(self); return end
            local line = self.line
            if line and line.remote then notify(self.message); return end
            if not line or not line.job then return end
            queueSelection(line)
        end)
        row:SetHeight(QUEUE_ROW_HEIGHT)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(16, 16)
        row.icon:SetPoint("LEFT", 2, 0)
        row.caption = label(row)
        row.caption:SetWordWrap(false)
        row.progress = label(row, nil, "GameFontHighlightSmall")
        row.progress:SetWordWrap(false)
        if FC.CraftBatch then
            row.castTimer = label(row, nil, "GameFontHighlightSmall")
            row.castTimer:SetWidth(54)
            row.castTimer:SetJustifyH("RIGHT")
            row.castTimer:SetWordWrap(false)
            row.castTimer:Hide()
            FC.CraftBatch.SetTextOutlined(row.caption, true)
            FC.CraftBatch.SetTextOutlined(row.progress, true)
            FC.CraftBatch.SetTextOutlined(row.castTimer, true)
        end
        row:SetScript("OnEnter", UI.ShowQueueTooltip)
        row:SetScript("OnLeave", UI.HideQueueTooltip)
        row:SetScript("OnHide", function(self)
            if UI.queueTooltipRow == self then UI.HideQueueTooltip(self) end
        end)
        row.selected = row:CreateTexture(nil, "BACKGROUND")
        row.selected:SetAllPoints()
        if row.selected.SetColorTexture then row.selected:SetColorTexture(0.58, 0.41, 0.17, 0.32)
        else row.selected:SetTexture(0.58, 0.41, 0.17, 0.32) end
        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        row.highlight = highlight
        highlight:SetAllPoints()
        if highlight.SetColorTexture then highlight:SetColorTexture(0.84, 0.67, 0.4, 0.15)
        else highlight:SetTexture(0.84, 0.67, 0.4, 0.15) end
        row.remove = button(row, "X", 18, function()
            local group = row.line
            if not group then return end
            if group.job and not cancelQueueOrder(group) then return end
            local remote = group.remoteMembers
            if not remote then return end
            local problem
            for _, member in ipairs(remote) do
                local ok, reason = FC.Queue.CancelAccountCraft(member)
                if not ok then problem = reason or L.queueMissingJob end
            end
            notify(problem or (#remote > 1 or group.job) and L.queueCleared or L.queueCancelledOn:format(remote[1].owner))
        end)
        row.remove:SetSize(18, 17)
        row.remove:SetPoint("TOPRIGHT", 0, -1)
        hint(row.remove, function()
            local group = row.line
            local count = group and (#(group.jobs or {}) + #(group.remoteMembers or {})) or 0
            return count > 1 and L.queueCancelRow or L.cancel
        end)
        row:EnableMouseWheel(true)
        row:SetScript("OnMouseWheel", function(self, delta)
            local cards = FC.NetworkCraftTooltip
            if cards and GameTooltip and IsShiftKeyDown and IsShiftKeyDown() and cards.Scroll(GameTooltip, self, delta) then return end
            queueScroll(-delta)
        end)
        UI.queueRows[index] = row
    end
    content:HookScript("OnShow", function()
        refreshProfessionAction()
        refreshRestockProfessionLayer()
        UI.Schedule()
    end)
    content:HookScript("OnHide", function()
        UI.CloseEnchantTargetPicker()
        UI.pendingDraft, UI.recipeSelectionPending, UI.pendingQuantity = nil, nil, nil
        paintStatus()
        if UI.recipeSkill then UI.recipeSkill:Hide() end
        refreshProfessionAction()
        refreshRestockProfessionLayer()
        cancelCooldownWake()
        stopCooldownTicker()
        clearClassicRequirementAttempt()
        trackCraftRequirement(nil)
        UI.WatchClassicAvailability(nil)
    end)
    if not nativeList and FC.ClassicRecipeDetails then UI.BuildClassicDetails(work) end
end

local function attachResize(frame, minWidth, minHeight, native)
    local grip = CreateFrame("Button", nil, UI.window)
    grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetSize(16, 16)
    grip:SetFrameLevel(UI.window:GetFrameLevel() + 3)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    UI.resizeGrip = grip

    local active, changing, pending
    local nativeWidth, nativeHeight, appliedWidth, appliedHeight
    local drag
    local function canResize()
        return not (InCombatLockdown and InCombatLockdown())
    end
    local function near(a, b)
        return a and b and math.abs(a - b) < 0.75
    end
    local function updatePanelPosition()
        if native and frame:IsVisible() and UpdateUIPanelPositions then UpdateUIPanelPositions(frame) end
    end
    local function setSize(width, height)
        local oldWidth, oldHeight = frame:GetSize()
        if near(oldWidth, width) and near(oldHeight, height) then return false end
        changing = true
        frame:SetSize(width, height)
        changing = false
        return not near(oldWidth, width)
    end
    local function apply(width, height)
        local maxWidth, maxHeight = 1600, 1100
        if native then
            local ratio = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
            local right = UIParent:GetWidth() * ratio - (frame:GetLeft() or 0)
            local top = frame:GetTop() or UIParent:GetHeight() * ratio
            maxWidth, maxHeight = math.min(maxWidth, right - 44), math.min(maxHeight, top - 8)
        elseif drag and UI.classicMove then
            local viewport = UI.classicMove:Geometry(UI.classicNative)
            if viewport and viewport.x and viewport.y then
                local inset, rail = FC.ClassicWindowMove.EdgeInset, FC.ClassicProfessionTabs.Width
                local right = (viewport.width - viewport.x) / viewport.scale - inset - rail
                local bottom = (viewport.height - viewport.y) / viewport.scale - inset
                -- A window fitted to a smaller viewport can still be resized inward.
                maxWidth = math.min(maxWidth, math.max(drag.width, math.floor(right)))
                maxHeight = math.min(maxHeight, math.max(drag.height, math.floor(bottom)))
            end
        end
        appliedWidth = math.floor(math.max(minWidth, math.min(maxWidth, width)) + 0.5)
        appliedHeight = math.floor(math.max(minHeight, math.min(maxHeight, height)) + 0.5)
        return setSize(appliedWidth, appliedHeight)
    end
    local function finish(save)
        if not drag then return end
        local start = drag
        drag = nil
        grip:SetScript("OnUpdate", nil)
        local width, height = frame:GetSize()
        if save and not (near(width, start.width) and near(height, start.height)) then
            UI.saved.workbenchSize = {width = width, height = height}
            if not near(width, start.width) then updatePanelPosition() end
        end
    end
    local function updateDrag()
        if not canResize() then finish(false); return end
        local x, y = GetCursorPosition()
        if x == drag.x and y == drag.y and not drag.moved then return end
        drag.moved = true
        apply(drag.width + (x - drag.x) / drag.scale, drag.height + (drag.y - y) / drag.scale)
    end
    grip:SetScript("OnMouseDown", function(_, mouse)
        if mouse ~= "LeftButton" or not active or not canResize() or not GetCursorPosition then return end
        local x, y = GetCursorPosition()
        local width, height = frame:GetSize()
        drag = {x = x, y = y, width = width, height = height, scale = frame:GetEffectiveScale()}
        grip:SetScript("OnUpdate", function()
            updateDrag()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then finish(true) end
        end)
    end)
    grip:SetScript("OnMouseUp", function(_, mouse)
        if mouse ~= "LeftButton" or not drag then return end
        updateDrag()
        finish(true)
    end)
    grip:SetScript("OnHide", function() finish(false) end)
    grip:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.resizeWorkbench)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    local function sync(show)
        active = show
        if not show then finish(false) end
        if not canResize() then return end
        local width, height = frame:GetSize()
        if not show then
            if nativeWidth then
                local restoreWidth = near(width, appliedWidth) and nativeWidth or width
                local restoreHeight = near(height, appliedHeight) and nativeHeight or height
                nativeWidth, nativeHeight, appliedWidth, appliedHeight = nil, nil, nil, nil
                if setSize(restoreWidth, restoreHeight) then updatePanelPosition() end
            end
        elseif not drag then
            if native and not nativeWidth then nativeWidth, nativeHeight = width, height end
            local saved = UI.saved.workbenchSize
            if type(saved) == "table" and type(saved.width) == "number" and saved.width > 0
                and type(saved.height) == "number" and saved.height > 0 then
                if apply(saved.width, saved.height) then updatePanelPosition() end
            end
        end
    end
    frame:HookScript("OnSizeChanged", function(_, width, height)
        if not native or not active or changing or drag or not nativeWidth then return end
        if near(width, appliedWidth) and near(height, appliedHeight) then return end
        if not near(width, appliedWidth) then nativeWidth = width end
        if not near(height, appliedHeight) then nativeHeight = height end
        if pending or not appliedWidth then return end
        pending = true
        local function reapply()
            pending = nil
            if active then sync(true) end
        end
        if C_Timer and C_Timer.After then C_Timer.After(0, reapply) else reapply() end
    end)
    return sync
end

local function refreshNativeCraftingLayer()
    if not UI.nativeCraftingFrame then return end
    local base = nativeCraftingLevel(UI.nativeCraftingFrame.CraftingPage)
    if UI.window:GetFrameLevel() ~= base then
        UI.window:SetFrameLevel(base)
        if UI.resizeGrip then UI.resizeGrip:SetFrameLevel(base + 3) end
        refreshRestockProfessionLayer()
    end
end

local function readNativeRecipe(explicitSelection)
    if not UI.nativeCraftingFrame then return end
    local id = nativeSelectedRecipeID()
    if not id then return end
    if UI.dispatching then
        UI.nativeRecipeId = id
        return
    end
    local busy = FC.Execution.IsBusy and FC.Execution.IsBusy()
    if busy and not explicitSelection then return end
    local changed = id ~= UI.nativeRecipeId
    UI.nativeRecipeId = id
    if busy and not changed then return end
    if not changed and UI.selectedRecipeId and not explicitSelection then return end
    if UI.job and not explicitSelection then return end
    if explicitSelection and UI.selectedRecipeId == id and (UI.preview and UI.preview.tree or UI.recipeSelectionPending)
        and not (UI.job or UI.replaces or UI.demandId or UI.pendingNativeRecipeID
            or UI.nodePath and UI.nodePath:find("/", 1, true)) then return end
    UI.selectedRecipeId, UI.nodePath, UI.replaces = id, nil, nil
    if explicitSelection then
        UI.pendingNativeRecipeID = nil
        clearDraft()
        return true
    end
end

local function applyPendingNativeRecipe()
    if not UI.pendingNativeRecipeID or UI.dispatching or (FC.Execution.IsBusy and FC.Execution.IsBusy()) then return end
    local pending = UI.pendingNativeRecipeID
    UI.pendingNativeRecipeID = nil
    local recipe = not UI.job and selectedRecipe()
    if recipe and recipe.recipeID == pending then selectNativeRecipe(recipe) end
end

function UI.Refresh(listOnly, selectionOnly, deferred, quantityOnly, filterScrollPreferences)
    if not UI.window or not UI.window:IsVisible() then return end
    local quantityEdit = UI.IsQuantityPreviewPending() or quantityOnly
    if not listOnly then
        UI.pendingRefresh, UI.recipeSelectionPending, UI.pendingDraft, UI.pendingQuantity = nil, nil, nil, nil
        paintStatus()
    end
    if not quantityOnly then
        refreshNativeCraftingLayer()
        UI.catalog = FC.Catalog.Snapshot()
        if UI.nativeCraftingFrame then
            applyPendingNativeRecipe()
            readNativeRecipe(false)
        end
        if UI.classicDock then
            local restoredRecipe = UI.ReadClassicSelection(UI.classicNative, true)
            local aliases = UI.catalog.classicRecipeAliases
            local current = not UI.job and aliases and aliases[UI.selectedRecipeId]
            if current then
                UI.selectedRecipeId, UI.nodePath = current, nil
                preferences().recipeId = current
            end
            if UI.listPane:IsShown() or not UI.selectedRecipeId then refreshList(filterScrollPreferences) end
            if not UI.job and not UI.selectedRecipeId and UI.list and UI.list[1] then
                UI.selectedRecipeId = UI.list[1].recipe.id
                preferences().recipeId = UI.selectedRecipeId
            end
            if UI.listPane:IsShown() then UI.RenderRecipes(restoredRecipe) end
        end
        if UI.craftPreferences then FC.NetworkCraftControls.RefreshInline(UI.craftPreferences) end
        if UI.nativeCraftingFrame and FC.RecipeProfit and not selectionOnly then FC.RecipeProfit.Refresh() end
    end
    if UI.classicDetails and UI.classicDetails:IsVisible() then
        UI.RenderClassicDetails()
        return
    end
    if not listOnly then
        local function render()
            if not selectionOnly then UI.RenderQueue() end
            if UI.job and UI.job.outputKind == "enchant" then UI.UpdateEnchantPreview() end
            inspect(quantityOnly)
            if selectionOnly and UI.queuePaintedJob ~= UI.job then UI.RenderQueue() end
            refreshShopping()
        end
        if not UI.job then preview(deferred, render, quantityEdit) end
        if quantityEdit and UI.pendingDraft then UI.queuePlan:SetEnabled(not not canQueueSelection(selectedRecipe()))
        else render() end
    end
end

function UI.Schedule(listOnly, nextFrame)
    if not UI.window or not UI.window:IsVisible() then return end
    local draft = UI.pendingDraft
    if not listOnly and not nextFrame and draft and not UI.job and UI.selectedRecipeId == draft.id then
        -- Publish the current search before reading any observations that arrived while it ran.
        draft.refresh = true
        return
    end
    if not listOnly then UI.pendingDraft = nil end
    local pending = UI.pendingRefresh
    if pending and (not nextFrame or pending.nextFrame) then
        pending.full = pending.full or not listOnly
        pending.selectionOnly = pending.selectionOnly and nextFrame == true
        return
    end
    local request = {full = not listOnly or pending and pending.full, nextFrame = nextFrame,
        selectionOnly = nextFrame == true and (not pending or pending.selectionOnly)}
    UI.pendingRefresh = request
    local function execute()
        if UI.pendingRefresh ~= request then return end
        UI.pendingRefresh = nil
        UI.Refresh(not request.full, request.selectionOnly, true)
    end
    if C_Timer and C_Timer.After then C_Timer.After(nextFrame and 0 or 0.12, execute) else execute() end
end

local function updateProfession(professions)
    local current, sourceCounter = FC.Clients.CurrentProfessionID(professions, UI.classicNative)
    local changed = tostring(current) ~= tostring(UI.professionID)
    local sameSession = current ~= nil and not changed and sourceCounter == UI.professionSourceCounter
    if UI.classicNative and not sameSession then
        local position = UI.classicRequirementPosition
        -- Owned books can share an exact workstation focus at the same player position.
        local keepStationOutcomes = current and UI.professionID and UI.classicView == "workbench"
            and UI.window and UI.window:IsVisible() and UI.classicStationOutcomes
            and position and UI.CheckClassicRequirementPosition() == position
        clearClassicRequirementAttempt(keepStationOutcomes)
    end
    UI.professionSourceCounter = sourceCounter
    local clearClassicContents = UI.classicNative and UI.classicView == "workbench" and (changed or not current)
        and ((UI.list and #UI.list > 0) or not UI.job and (UI.preview or UI.graph and UI.graph.root))
    if clearClassicContents or not current and UI.classicNative and UI.professionID then
        UI.professionID, UI.listRevision = nil, nil
        if not UI.job then
            UI.selectedRecipeId, UI.nodePath = nil, nil
            if UI.classicDetails and UI.classicDetails:IsVisible() then
                UI.preview, UI.context, UI.previewRecipeId, UI.previewOutputProfile = nil, nil, nil, nil
                if UI.graph and UI.graph.root then UI.graph:Render(nil, UI.graph.position, UI.graph.collapsed) end
            end
        end
        if clearClassicContents then UI.Refresh() end
    end
    if current and changed then
        UI.professionID, UI.listRevision, UI.nativeRecipeId = current, nil, nil
        UI.pendingNativeRecipeID = nil
        if not UI.job then
            UI.selectedRecipeId = not UI.nativeCraftingFrame and preferences().recipeId or nil
            UI.nodePath = nil
        end
    end
    if UI.classicNative and changed then
        UI.classicRevealRecipe, UI.revealQueuedRecipe = nil, nil
        UI.CloseClassicFilterMenu()
        if UI.search then
            UI.search:ClearFocus()
            UI.search:SetText(current and preferences().search or "")
        end
        trackCraftRequirement(nil)
        UI.WatchClassicAvailability(nil)
        if UI.classicDetails and UI.classicDetails:IsVisible() then UI.RenderClassicDetails() end
    end
    if not sameSession then
        UI.classicSelectionRestore = nil
        if current and UI.classicNative and UI.classicView == "workbench" and not UI.job then
            local id = preferences().recipeId
            local owner = UI.classicNative
            local surface = FC.ClassicProfessions.surfaces[owner]
            if id and surface and surface.session then
                UI.classicSelectionRestore = {id = id, owner = owner, profession = current, session = surface.session}
            end
        end
    end
    if not current then notify(L.loading); return end
    if not sameSession or UI.catalog ~= FC.Catalog.Snapshot()
        or UI.nativeCraftingFrame and nativeSelectedRecipeID() ~= UI.nativeRecipeId then
        UI.Schedule()
    elseif UI.window and UI.window:IsVisible() then
        updateRecipeSkill(selectedRecipe())
    end
end

local function setNativeCraftDock(page, allowed)
    local work = UI.window
    local minimum = 330
    local width
    if allowed and page.GetRight and UIParent.GetRight then
        local pageRight, screenRight = page:GetRight(), UIParent:GetRight()
        local scale = page:GetEffectiveScale()
        UI.nativeCraftDockWanted = UI.nativeCraftDockWanted or math.max(minimum, work:GetWidth())
        if pageRight and screenRight and scale > 0 then
            local available = screenRight * UIParent:GetEffectiveScale() / scale - pageRight - 12
            local fit = math.min(UI.nativeCraftDockWanted, available)
            if fit >= minimum then width = fit end
        end
    end
    if width ~= UI.nativeCraftDockWidth then
        UI.nativeCraftDockWidth = width
        work:ClearAllPoints()
        if width then
            work:SetPoint("TOPLEFT", page, "TOPRIGHT", 8, 0)
            work:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", width + 8, 5)
        else
            work:SetPoint("TOPLEFT", page.RecipeList, "TOPRIGHT", 4, 0)
            work:SetPoint("BOTTOMRIGHT", -6, 5)
        end
    end
    return width ~= nil
end

local nativeCraftControls = {"SchematicForm", "CreateAllButton", "CreateButton", "CreateMultipleInputBox",
    "ViewGuildCraftersButton"}

local function layoutNativeBackdrop(page, surface)
    if surface.layingOut or not page.GetRegions then return end
    -- Reading a region's size can force layout and fire OnSizeChanged immediately.
    surface.layingOut = true
    if not surface.art then
        for _, region in ipairs({page:GetRegions()}) do
            if region.GetAtlas and region:GetAtlas() == "Profession-Background-Template2" then
                local width, height = region:GetSize()
                if type(width) == "number" and width > 0 and type(height) == "number" and height > 0 then
                    surface.art, surface.width, surface.height = region, width, height
                end
                break
            end
        end
    end
    local pageWidth, pageHeight = page:GetSize()
    local ready = surface.art and type(pageWidth) == "number" and pageWidth > 0
        and type(pageHeight) == "number" and pageHeight > 0
    if ready and UI.coveredNativeSurface == surface then
        -- Extend the backdrop across the resized page from its native 3-pixel inset.
        local width = math.max(1, pageWidth - 3)
        local height = math.max(1, math.min(surface.height, pageHeight - 21))
        local currentWidth, currentHeight = surface.art:GetSize()
        if UI.coveredNativeSurface == surface and (width ~= currentWidth or height ~= currentHeight) then
            surface.art:SetSize(width, height)
        end
    elseif not ready and not surface.retriedLayout and C_Timer and C_Timer.After then
        surface.retriedLayout = true
        C_Timer.After(0, function()
            if UI.coveredNativeSurface == surface then layoutNativeBackdrop(page, surface) end
        end)
    end
    surface.layingOut = nil
end

local function syncNativeCraftSurface(page, covered)
    local surface = UI.coveredNativeSurface
    if not covered then
        if not surface then return end
        UI.coveredNativeSurface = nil
        for _, entry in ipairs(surface.controls) do
            entry.control:SetAlpha(entry.alpha)
            if entry.click ~= nil then entry.control:SetMouseClickEnabled(entry.click) end
            if entry.motion ~= nil then entry.control:SetMouseMotionEnabled(entry.motion) end
        end
        if surface.art then surface.art:SetSize(surface.width, surface.height) end
        return
    end
    if not surface then
        surface = {controls = {}}
        UI.coveredNativeSurface = surface
        for _, key in ipairs(nativeCraftControls) do
            local control = page[key]
            if control and control.SetAlpha then
                local entry = {control = control, alpha = control:GetAlpha()}
                surface.controls[#surface.controls + 1] = entry
                control:SetAlpha(0)
                if not control.IsProtected or not control:IsProtected() then
                    if control.IsMouseClickEnabled and control.SetMouseClickEnabled then
                        entry.click = control:IsMouseClickEnabled()
                        control:SetMouseClickEnabled(false)
                    end
                    if control.IsMouseMotionEnabled and control.SetMouseMotionEnabled then
                        entry.motion = control:IsMouseMotionEnabled()
                        control:SetMouseMotionEnabled(false)
                    end
                end
            end
        end
    end
    layoutNativeBackdrop(page, surface)
end

local function syncNativeCraftingPage()
    local frame = UI.nativeCraftingFrame
    local page = frame.CraftingPage
    local gamepad = InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()
    local hasList = frame:IsVisible() and page:IsShown() and page.RecipeList and page.RecipeList:IsShown()
    if FC.target == "retail" and hasList then
        local api = C_TradeSkillUI
        hasList = not UI.nativeSourceChanging and not (api and api.IsDataSourceChanging and api.IsDataSourceChanging())
            and not (api and api.IsRuneforging and api.IsRuneforging())
            and not (FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession())
            and (not Professions or not Professions.InLocalCraftingMode or Professions.InLocalCraftingMode())
    end
    local allowed = hasList and not UI.saved.nativeMode and not UI.conflict and not gamepad
    local nativeCraft = UI.nativeCraftMessage ~= nil
    if not nativeCraft then UI.nativeCraftHideWorkbench, UI.nativeCraftDockWanted = nil, nil end
    local embedded = allowed and not nativeCraft
    if UI.resize then UI.resize(embedded) end
    if FC.target == "forever" then syncNativeCraftSurface(page, embedded) end
    local docked = setNativeCraftDock(page, allowed and nativeCraft and not UI.nativeCraftHideWorkbench)
    local show = allowed and (not nativeCraft or docked)
    UI.window:SetShown(show)
    UI.returnButton:SetShown(hasList and (not show or docked) and not gamepad)
    if UI.nativeCraftHint then
        UI.nativeCraftHint:SetText(UI.nativeCraftMessage or "")
        UI.nativeCraftHint:SetShown(not not (hasList and UI.nativeCraftMessage))
        refreshNativeQueueProgress()
    end
    if UI.setRecipeDensity then UI.setRecipeDensity(not not (show and not nativeCraft)) end
    if show then
        refreshNativeCraftingLayer()
        updateProfession()
        readNativeRecipe(false)
        UI.Layout()
        if FC.RecipeProfit then FC.RecipeProfit.Refresh() end
    else
        UI.menu:Hide()
        if FC.RecipeProfit then FC.RecipeProfit.Hide() end
    end
end

local function conflictLoaded()
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return isLoaded and (isLoaded("Skillet") or isLoaded("Skillet-Classic") or isLoaded("ATSW"))
end

local function attachNativeCraftingPage(frame)
    local page = frame and frame.CraftingPage
    if not page or not page.RecipeList or UI.window then return end
    UI.nativeCraftingFrame = frame
    if FC.target == "forever" then createRecipeSkillStrip(page, page.RankBar, 5) end
    createWorkspace(page, nil, page.RecipeList)
    if FC.target == "forever" then UI.resize = attachResize(frame, 640, 462, true) end
    UI.returnButton = button(page, L.workbench, 91, function() UI.ShowWorkbench(true) end)
    if FC.target == "retail" then
        -- Gear and the profession link occupy the row below Retail's title bar.
        if frame.MaximizeMinimize then UI.returnButton:SetPoint("RIGHT", frame.MaximizeMinimize, "LEFT", -8, 0)
        else UI.returnButton:SetPoint("TOPRIGHT", -68, -4) end
    else
        UI.returnButton:SetPoint("TOPRIGHT", -13, -73)
    end
    UI.returnButton:SetFrameLevel(page:GetFrameLevel() + 32)
    UI.nativeCraftHint = label(UI.returnButton, "", "GameFontNormalSmall")
    if page.CreateButton then UI.nativeCraftHint:SetPoint("BOTTOMRIGHT", page.CreateButton, "TOPRIGHT", 0, 4)
    else UI.nativeCraftHint:SetPoint("TOPRIGHT", UI.returnButton, "BOTTOMRIGHT", 0, -4) end
    UI.nativeCraftHint:SetWidth(310)
    UI.nativeCraftHint:SetJustifyH("RIGHT")
    UI.nativeCraftHint:SetWordWrap(true)
    UI.nativeCraftProgress = label(UI.returnButton, nil, "GameFontHighlightSmall")
    UI.nativeCraftProgress:SetPoint("BOTTOMRIGHT", UI.nativeCraftHint, "TOPRIGHT", 0, 3)
    UI.nativeCraftProgress:SetWidth(310)
    UI.nativeCraftProgress:SetJustifyH("RIGHT")
    UI.nativeCraftProgress:SetWordWrap(false)
    if hooksecurefunc and type(page.SetupMultipleInputBox) == "function" and C_Timer and C_Timer.After then
        local pending
        hooksecurefunc(page, "SetupMultipleInputBox", function()
            local recipe = UI.nativeCraftSequence
            local getRecipe = FC.Execution.GetNativeCraftRecipe
            if not recipe or not getRecipe or getRecipe() ~= recipe or pending == recipe then return end
            pending = recipe
            C_Timer.After(0, function()
                if pending ~= recipe then return end
                pending = nil
                UI.RefreshNativeCraftBatch(recipe)
            end)
        end)
    end
    local input = page.CreateMultipleInputBox
    if hooksecurefunc and input and type(input.SetValue) == "function" then
        hooksecurefunc(input, "SetValue", function()
            if UI.nativeCraftPrepared then FC:Emit("NATIVE_CRAFT_PREPARED_CHANGED") end
        end)
    end
    frame:HookScript("OnShow", syncNativeCraftingPage)
    frame:HookScript("OnHide", syncNativeCraftingPage)
    page:HookScript("OnShow", syncNativeCraftingPage)
    page:HookScript("OnHide", syncNativeCraftingPage)
    page.RecipeList:HookScript("OnShow", syncNativeCraftingPage)
    page.RecipeList:HookScript("OnHide", syncNativeCraftingPage)
    if FC.target == "forever" and FC.RecipeDensity then
        UI.setRecipeDensity = FC.RecipeDensity.Attach(page.RecipeList)
    end
    if FC.RecipeProfit then
        local api = C_TradeSkillUI
        local favorite
        if api and api.IsRecipeFavorite and api.SetRecipeFavorite then
            favorite = {
                allowed = function() return not Professions or not Professions.InLocalCraftingMode or Professions.InLocalCraftingMode() end,
                read = api.IsRecipeFavorite,
                toggle = function(id) api.SetRecipeFavorite(id, not api.IsRecipeFavorite(id)) end,
            }
        end
        FC.RecipeProfit.Attach(page.RecipeList, function() return UI.window:IsVisible() end, favorite)
    end
    registerNativeRecipeMetadata(page)
    page:HookScript("OnSizeChanged", function()
        local surface = UI.coveredNativeSurface
        if surface then layoutNativeBackdrop(page, surface) end
        if UI.window:IsVisible() then UI.Layout() end
    end)
    if EventRegistry and EventRegistry.RegisterCallback then
        EventRegistry:RegisterCallback("Professions.CraftingDisplayRefresh", function()
            updateRecipeSkill(selectedRecipe())
        end, UI)
        EventRegistry:RegisterCallback("Professions.RecipeSelected", function(_, selectedPage)
            if selectedPage ~= page then return end
            local sequence = UI.nativeCraftSequence
            if sequence and not UI.dispatching and nativeSelectedRecipeID() ~= sequence.recipeID then
                UI.nativeCraftSequence = nil
                if FC.Execution.HasNativeCraftPending and FC.Execution.HasNativeCraftPending() then
                    FC.Execution.CancelNativeCraft()
                    UI.nativeCraftMessage, UI.nativeCraftJob = nil, nil
                    syncNativeCraftingPage()
                end
            end
            if not UI.window:IsVisible() then return end
            if UI.menu then UI.menu:Hide() end
            if readNativeRecipe(true) then scheduleRecipePreview() end
        end, UI)
    end
    syncNativeCraftingPage()
end

local function updateClassicCraftCount(pane)
    local count = pane.singleCraft and 1 or quantityFrom(pane.quantity)
    pane.create:SetEnabled(not not (pane.craftReady and count))
    local adjustable = pane.quantity:IsShown()
    pane.decrement:SetEnabled(not not (adjustable and count and count > 1))
    pane.increment:SetEnabled(not not (adjustable and (not count or count < MAX_CRAFT_QUANTITY)))
    return count
end

function UI.CraftClassicDetails(count, all)
    local pane = UI.classicDetails
    if not pane.nativeAction then return craftSelected(all, nil, count, true) end
    local _, message = pane.nativeAction(pane.quantityRecipeId, count)
    notify(message)
    UI.Schedule()
end

function UI.BuildClassicDetails(parent)
    local pane = FC.ClassicRecipeDetails.Attach(parent, {itemInfo = itemInfo, bagCount = FC.InventoryAdapter.Count,
        searchReagent = function(name)
            local pref = preferences()
            if pref.search == name then return end
            pref.search, pref.scroll = name, 0
            UI.search:SetText(name)
            UI.Schedule(true)
        end,
        favorite = {
            read = function(id)
                local meta = recipeMetadata(id)
                return meta and meta.favorite == true
            end,
            toggle = UI.ToggleRecipeFavorite,
        },
    })
    pane:SetPoint("TOPLEFT", 0, -27)
    pane:SetPoint("BOTTOMRIGHT", 0, 29)
    pane:Hide()
    UI.classicDetails = pane
    pane.create = button(pane, L.craft, 92, function()
        local displayedRecipe, displayedLimit = pane.quantityRecipeId, pane.nativeBatchLimit
        local count = UI.RenderClassicDetails()
        if not count or pane.quantityRecipeId ~= displayedRecipe or not pane.create:IsEnabled() then return end
        if pane.nativeBatchLimit then
            if not displayedLimit or displayedLimit < 1 then return end
            count = math.min(count, displayedLimit, pane.nativeBatchLimit)
        end
        UI.CraftClassicDetails(count, false)
        pane.quantity:ClearFocus()
    end)
    pane.create:SetPoint("BOTTOMRIGHT", -3, 5)
    pane.createAll = button(pane, L.craftAll, 114, function()
        local displayedRecipe, displayedLimit = pane.quantityRecipeId, pane.nativeBatchLimit
        UI.RenderClassicDetails()
        if pane:IsVisible() and pane.quantityRecipeId == displayedRecipe and pane.createAll:IsEnabled()
            and displayedLimit and displayedLimit > 0 and pane.nativeBatchLimit then
            UI.CraftClassicDetails(math.min(displayedLimit, pane.nativeBatchLimit), true)
            pane.quantity:ClearFocus()
        end
    end)
    pane.createAll:SetPoint("BOTTOMLEFT", 3, 5)
    pane.quantity = edit(pane, 44, nil, function()
        if not quantityFrom(pane.quantity) then pane.quantity:SetText("1") end
        updateClassicCraftCount(pane)
    end)
    pane.quantity:SetPoint("BOTTOM", 0, 6)
    pane.quantity:SetMaxLetters(4)
    pane.quantity:SetNumeric(true)
    local function step(delta)
        if not pane.quantity:IsVisible() then return end
        local count = quantityFrom(pane.quantity) or 1
        pane.quantity:SetText(tostring(math.max(1, math.min(MAX_CRAFT_QUANTITY, count + delta))))
        updateClassicCraftCount(pane)
        pane.quantity:ClearFocus()
    end
    pane.decrement = button(pane, "‹", 18, function() step(-1) end)
    pane.decrement:SetPoint("RIGHT", pane.quantity, "LEFT", -4, 0)
    pane.increment = button(pane, "›", 18, function() step(1) end)
    pane.increment:SetPoint("LEFT", pane.quantity, "RIGHT", 4, 0)
    pane.quantity:SetText("1")
    pane.quantity:HookScript("OnTextChanged", function() updateClassicCraftCount(pane) end)
    if FC.CraftBatch and FC.CraftBatch.CreateBar then
        pane.batchProgress = FC.CraftBatch.CreateBar(pane)
        pane.batchProgress:SetPoint("BOTTOMLEFT", 5, 28)
        pane.batchProgress:SetPoint("BOTTOMRIGHT", -5, 28)
        pane.batchProgress:SetHeight(20)
    end
end

function UI.ClassicDetailEstimate(pane, recipe)
    local profit, catalog = FC.RecipeProfit, UI.catalog
    if not (recipe and recipe.outputKind == "item" and recipe.completeness == "complete" and profit and catalog) then
        pane.estimateRequest = nil
        return
    end
    local status = FC.InventoryAdapter.GetStatus()
    if not status.reliable then
        pane.estimateRequest = nil
        return
    end
    local key = profit.Revision(catalog, status)
    local request = pane.estimateRequest
    if request and request.recipe == recipe and request.key == key then return request.value end
    request = {recipe = recipe, key = key}
    pane.estimateRequest = request
    local function prepare()
        local prices = UI.classicProfit
        local quote = prices and prices.key == key and prices.entries[recipe.id]
        local cost = quote and quote.cost
        if not quote then quote, cost = profit.Quote(recipe, catalog) end
        local saleProfit = quote and quote.text ~= L.recipeProfitUnknown and quote.text or nil
        local costText = type(cost) == "number" and FC.Pricing.FormatCopper(cost) or nil
        if saleProfit or costText then request.value = {cost = costText, profit = saleProfit} end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
            if pane.estimateRequest ~= request then return end
            if not pane:IsVisible() or selectedRecipe() ~= recipe then
                pane.estimateRequest = nil
                return
            end
            prepare()
            if request.value then UI.RenderClassicDetails() end
        end)
    else prepare() end
    return request.value
end

function UI.RenderClassicDetails()
    local pane, recipe = UI.classicDetails, selectedRecipe()
    if not pane or not pane:IsVisible() then return end
    local owned = recipe and isOpenProfession(recipe)
    local requirements, unverified, requirementAttempt = trackCraftRequirement(owned and recipe or nil)
    local ready = owned and recipe.learned and (not FC.Execution.IsBusy or not FC.Execution.IsBusy())
        and not UI.craftRequirement and not unverified
        and not (InCombatLockdown and InCombatLockdown())
    local recipeID = owned and recipe.id or nil
    if recipeID and pane.quantityRecipeId ~= recipeID then
        pane.quantityRecipeId = recipeID
        pane.quantity:ClearFocus()
        pane.quantity:SetText("1")
    end
    local enchant = owned and recipe.outputKind == "enchant"
    if enchant then UI.UpdateEnchantPreview() end
    pane.bottomInset = pane.batchProgress and pane.batchProgress:IsShown() and 53 or 33
    local nativeIndex, description, icon, alternate, nativeCreate, available
    if owned and UI.nativeRecipeId == recipe.id then
        if recipe.legacyCraft then
            nativeIndex = GetCraftSelectionIndex and GetCraftSelectionIndex()
            if nativeIndex and nativeIndex > 0 then
                local _, active = FC.Catalog.GetNativePrioritySelection(UI.classicNative, true)
                if active and active.id == recipe.id and active.legacyFingerprint == recipe.legacyFingerprint then
                    if GetCraftDescription then description = GetCraftDescription(nativeIndex) end
                    if GetCraftIcon then icon = GetCraftIcon(nativeIndex) end
                    nativeCreate = _G.CraftCreateButton
                    local token = GetCraftButtonToken and GetCraftButtonToken()
                    if not (issecretvalue and issecretvalue(token)) and type(token) == "string" then alternate = _G[token] end
                else nativeIndex = nil end
                if nativeIndex and GetCraftSelectionIndex() ~= nativeIndex then
                    nativeIndex, description, icon, nativeCreate, alternate = nil, nil, nil, nil, nil
                end
            end
        else
            nativeIndex = GetTradeSkillSelectionIndex and GetTradeSkillSelectionIndex()
            if nativeIndex and nativeIndex > 0 then
                if GetTradeSkillDescription then description = GetTradeSkillDescription(nativeIndex) end
                if GetTradeSkillIcon then icon = GetTradeSkillIcon(nativeIndex) end
                nativeCreate = _G.TradeSkillCreateButton
                available, alternate = FC.Clients.ReadClassicTradeSkillAvailability(nativeIndex)
                if GetTradeSkillSelectionIndex() ~= nativeIndex or not FC.Catalog.MatchLegacyLive(recipe, nativeIndex) then
                    nativeIndex, description, icon, nativeCreate, available, alternate = nil, nil, nil, nil, nil, nil
                end
            end
        end
    end
    ready = ready and nativeIndex and nativeIndex > 0
    if nativeCreate and nativeCreate.IsEnabled then ready = ready and nativeCreate:IsEnabled() end
    alternate = not (issecretvalue and issecretvalue(alternate)) and type(alternate) == "string"
        and alternate ~= "" and alternate or nil
    local nativeAction, nativeReady = UI.GetClassicNativeAction(owned and recipe)
    local runeforge = nativeAction and recipe.nativeRuneforge == true
    local variable = nativeAction and not runeforge
    local output = FC.CraftOutput
    local location = variable and output.IsLocationRecipe and output.IsLocationRecipe(recipe)
    local batch = owned and (recipe.outputKind == "item" or variable) and not alternate and not location
    pane.nativeBatchLimit = batch and available or nil
    pane.nativeAction = nativeAction
    pane.singleCraft = enchant or alternate ~= nil or location == true or runeforge
    if nativeReady then
        pane.craftReady = ready and nativeReady(recipe, nativeIndex)
    else pane.craftReady = ready and (enchant or recipe.yield and recipe.yield > 0)
        and (not batch or available and available > 0) end
    pane.create:SetText(alternate or L.craft)
    pane.createAll:SetText(available and ("%s [%d]"):format(L.craftAll, available) or L.craftAll)
    pane.createAll:SetShown(not not batch)
    pane.createAll:SetEnabled(not not (pane.craftReady and batch))
    pane.quantity:SetShown(not not batch)
    pane.decrement:SetShown(not not batch)
    pane.increment:SetShown(not not batch)
    local count = updateClassicCraftCount(pane)
    local outputDetails, outputSummary = UI.GetVariableOutputText(owned and recipe or nil)
    if not outputDetails and not outputSummary and nativeIndex and nativeIndex > 0 then
        outputDetails, outputSummary = UI.GetClassicFixedOutputText(recipe)
    end
    local nativeReagentCounts, nativeReagentLinks, nativeReagentOrder, nativeReagentItems = FC.ClassicRecipeDetails.ReadReagentCounts(
        UI.classicNative, owned and recipe or nil, nativeIndex)
    pane:Render(owned and recipe or nil, {pending = UI.professionID == nil, requirements = requirements,
        requirementAttempt = requirementAttempt,
        description = description, icon = icon, estimate = UI.ClassicDetailEstimate(pane, owned and recipe or nil),
        outputDetails = outputDetails, outputSummary = outputSummary, nativeSpecialAction = variable or runeforge,
        nativeReagentCounts = nativeReagentCounts, nativeReagentLinks = nativeReagentLinks,
        nativeReagentOrder = nativeReagentOrder, nativeReagentItems = nativeReagentItems,
        nativeOwner = UI.classicNative, nativeIndex = nativeIndex})
    updateRecipeSkill(owned and recipe or nil)
    return count
end

function UI.SetClassicDetails(shown, force)
    local pane = UI.classicDetails
    if not (pane and UI.classicDock) then return end
    UI.classicDetailMode = not not shown
    if not force and UI.saved then UI.saved.classicDetailMode = UI.classicDetailMode end
    if not UI.window:IsVisible() and not force then return end
    pane:SetShown(shown)
    UI.plan:SetShown(not shown)
    if UI.classicAppliedDetail ~= shown then
        UI.classicAppliedDetail = shown
        if shown then
            local width, height = UI.classicDock:GetSize()
            UI.classicWorkbenchSize = {width = width, height = height}
            if UI.menu:IsShown() then UI.menu:Hide() end
            if UI.CloseEnchantTargetPicker then UI.CloseEnchantTargetPicker() end
            UI.pendingDraft = nil
            cancelCooldownWake()
            stopCooldownTicker()
            UI.resize(false)
            UI.classicDock:SetSize(690, 610)
        elseif UI.classicWorkbenchSize then
            local size = UI.classicWorkbenchSize
            UI.classicDock:SetSize(size.width, size.height)
        end
    end
    UI.classicViewToggle:SetText(shown and L.workbench or L.native)
    paintStatus()
    UI.resizeGrip:SetShown(not shown)
    if UI.craftPreferences then UI.craftPreferences:SetShown(not shown) end
    UI.resize(not shown)
    updateRecipeAuctionator()
    if force then UI.Schedule() else UI.Refresh() end
end

function UI.PositionClassicDock(owner)
    local dock = UI.classicDock
    local layout = UI.classicLayout
    if not layout then return end
    local width, height = dock:GetSize()
    local tabs = FC.ClassicProfessionTabs.Width
    local mover = UI.classicMove
    if mover then
        mover:WatchScale(owner)
        mover:ReflowViewport(owner, width, height, tabs)
    end
    local ownerScale = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local widthWithTabs = width + tabs
    local screenWidth, screenHeight = UIParent:GetSize()
    local left = (owner:GetLeft() or 0) - (UIParent:GetLeft() or 0) / ownerScale
    local bottom = (UIParent:GetBottom() or 0) / ownerScale
    local inset = FC.ClassicWindowMove and FC.ClassicWindowMove.EdgeInset or 14
    local room = screenWidth / ownerScale - left - inset
    local heightLimit = (owner:GetTop() or bottom + screenHeight / ownerScale) - bottom - inset
    local relativeScale = math.max(0.1, math.min(1, room / widthWithTabs, heightLimit / height))
    -- Reserve room for the floating tabs without painting native art beneath them.
    local railWidth = math.ceil(tabs * relativeScale)
    local nativeWidth, nativeHeight = math.ceil(width * relativeScale), math.ceil(height * relativeScale)
    local anchor = mover and (owner:GetWidth() ~= nativeWidth or owner:GetHeight() ~= nativeHeight) and mover:Geometry(owner)
    local resized = layout:SetExtension(nativeWidth - layout.width, nativeHeight - layout.height, railWidth + 34, 75)
    if dock:GetScale() ~= relativeScale then dock:SetScale(relativeScale) end
    if resized and anchor then mover:PreserveResizeAnchor(owner, anchor) end
    FC.ClassicProfessions.PositionTabs(owner, dock)
    if dock.layoutOwner == owner then return end
    dock.layoutOwner, dock.layoutSide = owner, "inside"
    dock:ClearAllPoints()
    dock:SetPoint("TOPLEFT", layout.stock, "TOPLEFT", 0, 0)
    UI.classicCover:ClearAllPoints()
    UI.classicCover:SetPoint("TOPLEFT", dock, "TOPLEFT")
    UI.classicCover:SetPoint("BOTTOMRIGHT", dock, "BOTTOMRIGHT")
end

function UI.IsTrackedClassicOpenBlocked(owner)
    if UI.conflict or (InCombatLockdown and InCombatLockdown())
        or (FC.Execution.IsBusy and FC.Execution.IsBusy())
        or (FC.Execution.HasNativeCraftPending and FC.Execution.HasNativeCraftPending())
        or (FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession(owner)) then return true end
    local casting = UnitCastingInfo and UnitCastingInfo("player")
    local channeling = UnitChannelInfo and UnitChannelInfo("player")
    if issecretvalue and (issecretvalue(casting) or issecretvalue(channeling)) then return true end
    return casting or channeling
end

function UI.GetTrackedClassicRecipe(id)
    local tracking, catalog = FC.ClassicRecipeTracking, FC.Catalog
    local snapshot = catalog.Snapshot()
    local current = snapshot.classicRecipeAliases and snapshot.classicRecipeAliases[id] or id
    if not (tracking.IsTracked(id) or tracking.IsTracked(current)) then return end
    local recipe = snapshot.recipesById[current]
    if tracking.CanTrack(recipe) then return recipe, snapshot end
end

function UI.ApplyTrackedClassicRecipe(owner)
    local request = UI.trackedClassicRequest
    if not request or not owner or not owner:IsVisible() or owner ~= UI.classicNative then return end
    local recipe, snapshot = UI.GetTrackedClassicRecipe(request.id)
    if UI.IsTrackedClassicOpenBlocked(owner) or not recipe or tonumber(recipe.professionId) ~= request.profession then
        UI.trackedClassicRequest = nil
        return
    end
    local current = FC.Clients.CurrentProfessionID(nil, owner)
    if current and current ~= request.profession then
        if owner ~= request.fromOwner or current ~= request.fromProfession then UI.trackedClassicRequest = nil end
        return
    end
    if current ~= request.profession or tonumber(UI.professionID) ~= request.profession
        or not (UI.window and UI.window:IsVisible()) or UI.classicSelecting then return end
    local row = FC.Catalog.ResolveLive(recipe)
    local readSelection = recipe.legacyCraft and GetCraftSelectionIndex or not recipe.legacyCraft and GetTradeSkillSelectionIndex
    if not row or type(readSelection) ~= "function" then return end
    UI.SelectClassicNativeRecipe(recipe, row)
    local selected = readSelection()
    if (issecretvalue and issecretvalue(selected)) or selected ~= row or UI.nativeRecipeId ~= recipe.id
        or UI.trackedClassicRequest ~= request or FC.ClassicProfessions.GetActiveOwner() ~= owner
        or FC.Clients.CurrentProfessionID(nil, owner) ~= request.profession or UI.IsTrackedClassicOpenBlocked(owner) then return end
    UI.catalog = snapshot
    UI.RevealClassicRecipe(recipe.id)
    selectRecipe(recipe.id, true)
    return true
end

function UI.OpenTrackedClassicRecipe(id)
    local classic, tracking = FC.ClassicProfessions, FC.ClassicRecipeTracking
    if not (UI.saved and classic and tracking) then return false end
    local pending = UI.trackedClassicRequest
    if pending then return pending.id == id end
    local owner = classic.GetActiveOwner()
    local recipe = UI.GetTrackedClassicRecipe(id)
    if UI.IsTrackedClassicOpenBlocked(owner) or not recipe then return false end
    local profession = tonumber(recipe.professionId)
    if not profession or not (FC.Catalog.ResolveLive and FC.Clients.SwitchProfession) then return false end
    local current = owner and FC.Clients.CurrentProfessionID(nil, owner)
    local request = {id = id, profession = profession, fromOwner = owner, fromProfession = current}
    UI.trackedClassicRequest = request
    classic.SetView("workbench")
    if UI.trackedClassicRequest ~= request then return UI.selectedRecipeId == recipe.id end
    if current ~= profession then
        local opened, reason = FC.Clients.SwitchProfession(profession)
        if not opened then
            UI.trackedClassicRequest = nil
            notify(reason)
            return false
        end
    end
    if UI.trackedClassicRequest == request then
        if not (C_Timer and C_Timer.After) then UI.trackedClassicRequest = nil; return false end
        C_Timer.After(8, function()
            if UI.trackedClassicRequest ~= request then return end
            UI.trackedClassicRequest = nil
            notify(current == profession and L.catalog.notVisible or L.execSwitchTimedOut)
        end)
    end
    return true
end

function UI.RestoreClassicSelection(owner, nativeID, refreshing)
    local restore = UI.classicSelectionRestore
    if not restore or restore.owner ~= owner or restore.profession ~= UI.professionID then return end
    local tracked = UI.trackedClassicRequest
    if not refreshing or restore.waiting or UI.IsTrackedClassicOpenBlocked(owner)
        or tracked and tracked.profession == tonumber(restore.profession) then return true end

    local classic = FC.ClassicProfessions
    local surface = classic.surfaces[owner]
    local function stillCurrent()
        return UI.classicSelectionRestore == restore and UI.classicNative == owner and classic.GetActiveOwner() == owner
            and surface and surface.session == restore.session and FC.Clients.CurrentProfessionID(nil, owner) == restore.profession
    end
    if not stillCurrent() then
        if UI.classicSelectionRestore == restore then UI.classicSelectionRestore = nil end
        return true
    end
    local aliases = UI.catalog.classicRecipeAliases
    local id = aliases and aliases[restore.id] or restore.id
    local fallback = aliases and aliases[restore.fallback] or restore.fallback
    if fallback and nativeID ~= fallback and nativeID ~= id then
        UI.classicSelectionRestore = nil
        return
    end
    local recipe = FC.Catalog.Get(id)
    if id ~= nativeID and recipe and recipe.legacy and recipe.learned == true and isOpenProfession(recipe) then
        local index, reason = FC.Catalog.ResolveLive(recipe)
        if not stillCurrent() or UI.IsTrackedClassicOpenBlocked(owner) then return true end
        if index then
            UI.SelectClassicNativeRecipe(recipe, index)
            if not stillCurrent() then return true end
            local profession, selected = FC.Catalog.GetNativePrioritySelection(owner, true)
            if not stillCurrent() or profession ~= restore.profession or not selected or not FC.Catalog.Get(selected.id) then
                return true
            end
            nativeID = selected.id
        elseif reason == L.catalog.notVisible then
            -- Keep the readable native fallback while the remembered row is unavailable.
            restore.waiting, restore.fallback = true, nativeID
        end
    end

    UI.classicSelectionRestore = restore.waiting and restore or nil
    UI.nativeRecipeId = nativeID
    UI.selectedRecipeId, UI.nodePath, UI.replaces = nativeID, nil, nil
    if nativeID == id then
        preferences().recipeId = id
        return true, restore.fallback and id
    end
    return true
end

function UI.ReadClassicSelection(owner, refreshing)
    if FC.ClassicProfessions and FC.ClassicProfessions.IsPreparing
        and FC.ClassicProfessions.IsPreparing(owner) then return end
    if UI.ApplyTrackedClassicRecipe(owner) then return end
    if owner == UI.classicNative and UI.classicView == "linked" and UI.classicReadOnly then
        UI.classicReadOnly:Refresh(owner)
        return
    end
    if not owner or not owner:IsVisible() or owner ~= UI.classicNative or UI.classicSelecting
        or not (UI.window and UI.window:IsVisible()) or UI.job or (FC.Execution.IsBusy and FC.Execution.IsBusy())
        or not FC.Catalog.GetNativePrioritySelection then return end
    local profession, recipe = FC.Catalog.GetNativePrioritySelection(owner)
    local id = recipe and recipe.id
    if not id or not profession or tostring(profession) ~= tostring(UI.professionID)
        or not FC.Catalog.Get(id) then return end
    local restored, reveal = UI.RestoreClassicSelection(owner, id, refreshing)
    if restored then return reveal end
    if id == UI.nativeRecipeId then return end
    UI.nativeRecipeId = id
    if UI.selectedRecipeId == id then return end
    UI.classicRequirementContext = nil
    UI.selectedRecipeId, UI.nodePath, UI.replaces = id, nil, nil
    UI.revealQueuedRecipe = id
    preferences().recipeId = id
    if not refreshing then
        clearDraft()
        scheduleRecipePreview()
    end
end

function UI.PreserveClassicSelection(owner, explicitReveal)
    if owner ~= UI.classicNative then return end
    local selection = UI.selectedRecipeId
    local recipe
    if not explicitReveal and FC.Catalog.GetNativePrioritySelection then
        local profession, selected = FC.Catalog.GetNativePrioritySelection(owner)
        if profession and selected then
            selected.professionId = profession
            recipe = selected
        end
    end
    recipe = recipe or selectedRecipe()
    if not isOpenProfession(recipe) then return end
    return function()
        if owner == UI.classicNative and selection == UI.selectedRecipeId then
            UI.SelectClassicNativeRecipe(recipe)
            if not explicitReveal then UI.nativeRecipeId = nil end
        end
    end
end

function UI.SelectClassicNativeRecipe(recipe, index)
    local owner = UI.classicNative
    if not (recipe and recipe.legacy and owner and owner:IsVisible() and isOpenProfession(recipe))
        or (InCombatLockdown and InCombatLockdown()) or (FC.Execution.IsBusy and FC.Execution.IsBusy()) then return end
    local select = recipe.legacyCraft and owner == _G.CraftFrame and _G.CraftFrame_SetSelection
        or not recipe.legacyCraft and owner == _G.TradeSkillFrame and _G.TradeSkillFrame_SetSelection
    if type(select) ~= "function" then return end
    if not index and FC.Catalog.ResolveLive then index = FC.Catalog.ResolveLive(recipe) end
    if not index then return end
    UI.classicSelecting = true
    local ok = pcall(select, index)
    UI.classicSelecting = nil
    if ok then UI.nativeRecipeId = recipe.id end
end

function UI.UpdateClassicCloseControl()
    local close = UI.classicClose
    if not close then return end
    local enabled = not (InCombatLockdown and InCombatLockdown())
    close:SetEnabled(enabled)
    close:SetAlpha(enabled and 1 or 0.50)
end

function UI.DisplayClassicView(owner, view, id, professions, layout)
    local previousOwner = UI.classicNative
    local changed = owner ~= previousOwner or view ~= UI.classicView
    if changed then
        UI.classicRevealRecipe, UI.classicVisible, UI.revealQueuedRecipe = nil, nil, nil
        UI.classicSelectionRestore = nil
        UI.CloseClassicFilterMenu()
        if UI.search then UI.search:ClearFocus() end
    end
    UI.classicNative = owner
    UI.classicView = view
    UI.classicLayout = layout
    if owner ~= previousOwner then
        clearClassicRequirementAttempt()
        if UI.recipeSkill then UI.recipeSkill:Hide() end
        UI.nativeRecipeId = nil
    end

    if not owner or view == "recipes" then
        if layout then layout:SetExtension(0, 0) end
        if UI.classicDock then
            if UI.classicMove then UI.classicMove:Stop() end
            UI.resize(false)
            UI.classicDock:Hide()
            UI.classicCover:Hide()
            UI.window:Hide()
            if UI.classicReadOnly then
                UI.classicReadOnly:Hide()
                UI.classicReadOnly:Refresh(nil, true)
            end
            UI.menu:Hide()
        end
        if owner then updateProfession(professions)
        else UI.professionID, UI.listRevision, UI.nativeRecipeId = nil, nil, nil end
        if changed then
            refreshProfessionAction()
            refreshRestockProfessionLayer()
        end
        return
    end

    local dock = UI.classicDock
    if not dock then
        local cover = CreateFrame("Frame", nil, owner)
        cover:SetFrameStrata("DIALOG")
        cover:EnableMouse(true)
        cover:EnableMouseWheel(true)
        cover:SetScript("OnMouseWheel", function() end)
        tint(cover, 0.075, 0.06, 0.047)
        UI.classicCover = cover
        dock = CreateFrame("Frame", nil, owner, BackdropTemplateMixin and "BackdropTemplate" or nil)
        dock:Hide()
        dock:SetSize(900, 852)
        dock:SetClampedToScreen(true)
        dock:SetFrameStrata("DIALOG")
        dock:EnableMouse(true)
        UI.classicDock = dock
        local chrome = FC.ClassicWorkbenchSkin.Attach(dock)
        UI.classicPortrait, UI.classicTitle = chrome.portrait, chrome.title
        UI.classicRank, UI.classicRankText = chrome.rank, chrome.rankText
        UI.classicClose = chrome.close
        UI.classicLinkProfession = button(dock, L.classicLinkProfession, 108, function()
            FC.ClassicProfessions.InsertChatLink(FC.ClassicProfessions.GetBookLink(UI.classicNative), true)
        end)
        UI.classicLinkProfession:SetPoint("LEFT", UI.classicRank, "RIGHT", 8, 0)
        UI.classicLinkProfession:Hide()
        createRecipeSkillStrip(dock, UI.classicRank, 3)
        UI.classicClose:SetScript("OnClick", function(control)
            if control:IsVisible() then FC.ClassicProfessions.Close(UI.classicNative) end
        end)
        UI.UpdateClassicCloseControl()
        UI.classicDrag = CreateFrame("Frame", nil, dock)
        UI.classicDrag:SetPoint("TOPLEFT", 8, -4)
        UI.classicDrag:SetPoint("TOPRIGHT", -42, -4)
        UI.classicDrag:SetHeight(31)
        if FC.ClassicWindowMove then
            UI.classicMove = FC.ClassicWindowMove.Attach(UI.classicDrag, function() return UI.classicNative end,
                UI.saved, UI.PositionClassicDock, function() return FC.ClassicProfessionTabs.Width * dock:GetScale() end)
        end
        createWorkspace(dock, -62)
        UI.resize = attachResize(dock, 740, 448, false)
        dock:HookScript("OnSizeChanged", function()
            if UI.classicNative then UI.PositionClassicDock(UI.classicNative) end
            if UI.window:IsVisible() then UI.Layout() end
        end)
    end
    local cover = UI.classicCover
    if dock:GetParent() ~= owner then
        if UI.classicMove then UI.classicMove:Stop() end
        dock:SetParent(owner)
        cover:SetParent(owner)
    end
    cover:SetFrameLevel(owner:GetFrameLevel() + 15)
    dock:SetFrameLevel(cover:GetFrameLevel() + 2)
    UI.classicDrag:SetFrameLevel(dock:GetFrameLevel() + 2)
    local name, rank, maximum
    if owner == _G.CraftFrame then
        if FC.Catalog.ReadClassicCraftEnchanting then
            local _, title, earned, cap = FC.Catalog.ReadClassicCraftEnchanting()
            name, rank, maximum = title, earned, cap
        elseif GetCraftDisplaySkillLine then name, rank, maximum = GetCraftDisplaySkillLine() end
    elseif GetTradeSkillLine and not FC.ClassicProfessions.IsTradeSourceChanging() then
        name, rank, maximum = GetTradeSkillLine()
    end
    local texture
    for _, profession in ipairs(professions) do
        if profession.id == id or id == 333 and (profession.skillLineID == 333 or profession.spellID == 7411) then
            texture = profession.texture
            rank, maximum = rank or profession.rank, maximum or profession.maxRank
            name = name or profession.name
            break
        end
    end
    UI.classicPortrait:SetTexture(texture or "Interface\\Icons\\INV_Misc_Book_09")
    UI.classicTitle:SetText(name and name ~= "" and name or L.workbench)
    local validProgress = type(rank) == "number" and type(maximum) == "number" and maximum > 0
    local skillAvailable = not validProgress or rank < maximum
    if UI.classicSkillAvailable ~= skillAvailable then
        UI.classicSkillAvailable = skillAvailable
        UI.Schedule(true)
    end
    UI.classicRank:SetShown(validProgress)
    UI.classicLinkProfession:SetShown(not not (id and FC.ClassicProfessions.GetBookLink(owner)))
    if validProgress then
        UI.classicRank:SetMinMaxValues(0, maximum)
        UI.classicRank:SetValue(rank)
        UI.classicRankText:SetText((name and name ~= "" and name .. "  " or "") .. rank .. "/" .. maximum)
    end

    if changed and UI.classicMove then UI.classicMove:Restore(owner) end
    UI.PositionClassicDock(owner)
    if changed and UI.classicMove then UI.classicMove:Restore(owner) end
    local planning = view == "workbench"
    UI.window:SetShown(planning)
    if planning then layoutClassicRecipeColumn() end
    if not planning and not UI.classicReadOnly and FC.ClassicLinkedRecipes then
        UI.classicReadOnly = FC.ClassicLinkedRecipes.Attach(dock)
        UI.classicReadOnly:SetPoint("TOPLEFT", 5, -62)
        UI.classicReadOnly:SetPoint("BOTTOMRIGHT", -6, 5)
    end
    if UI.classicReadOnly then
        UI.classicReadOnly:SetShown(not planning)
        UI.classicReadOnly:Refresh(not planning and owner or nil, changed)
    end
    cover:Show()
    dock:Show()
    if changed then
        for _, name in ipairs({"TradeSkillInputBox", "TradeSearchInputBox", "TradeSkillFrameSearchBox"}) do
            local editBox = _G[name]
            if editBox and editBox.ClearFocus then editBox:ClearFocus() end
        end
    end
    updateProfession(professions)
    if planning and UI.classicDetails then
        local showingDetails = UI.saved.classicDetailMode == true
        if UI.classicAppliedDetail ~= showingDetails then UI.SetClassicDetails(showingDetails, true)
        else UI.resize(not showingDetails) end
    else
        UI.resize(planning)
    end
    UI.ReadClassicSelection(owner)
    if changed and planning then UI.Schedule() end
    if changed then
        refreshProfessionAction()
        refreshRestockProfessionLayer()
    end
    return dock
end

function UI.ShowNative(recipe)
    if not UI.saved then return end
    if UI.nativeCraftingFrame and UI.nativeCraftMessage and UI.nativeCraftSequence then
        UI.nativeCraftHideWorkbench = true
        syncNativeCraftingPage()
        return
    end
    if UI.nativeCraftMessage and FC.Execution.CancelNativeCraft then FC.Execution.CancelNativeCraft() end
    UI.nativeCraftSequence, UI.nativeCraftMessage, UI.nativeCraftJob = nil, nil, nil
    if FC.ClassicProfessions then
        UI.saved.classicDetailMode = true
        FC.ClassicProfessions.SetView("workbench")
    else
        UI.saved.nativeMode = true
        if UI.nativeCraftingFrame then syncNativeCraftingPage() end
        if FC.target == "retail" and recipe and FC.Clients.OpenNativeCraftRecipe then
            return FC.Clients.OpenNativeCraftRecipe(recipe)
        end
    end
end

function UI.ShowStock()
    if UI.saved and FC.ClassicProfessions then FC.ClassicProfessions.SetView("recipes") end
end

local function revealNativeCraft(message)
    if not UI.nativeCraftingFrame then return false end
    UI.nativeCraftMessage = message
    syncNativeCraftingPage()
    return true
end

local function selectNativeCraftRecipe(recipe, revealRow)
    if not recipe then return false end
    local dispatching = UI.dispatching
    UI.dispatching = true
    local ok, failure = pcall(function()
        local page = UI.nativeCraftingFrame.CraftingPage
        if revealRow and isOpenProfession(recipe) and not isNativeRecipeSelected(recipe) and page.SelectRecipe then
            local info = UI.RevealNativeRecipeRow(page, recipe)
            if info then page:SelectRecipe(info); return end
        end
        selectNativeRecipe(recipe)
        if isNativeRecipeSelected(recipe) or not isOpenProfession(recipe) then return end
        local tradeskill = C_TradeSkillUI
        local info = tradeskill and tradeskill.GetRecipeInfo and tradeskill.GetRecipeInfo(recipe.recipeID)
        if not page.SelectRecipe or type(info) ~= "table" or (issecretvalue and issecretvalue(info.recipeID))
            or info.recipeID ~= recipe.recipeID or info.learned ~= true or info.isRecraft then return end
        local highest = Professions and Professions.GetHighestLearnedRecipe and Professions.GetHighestLearnedRecipe(info)
        if highest and ((issecretvalue and issecretvalue(highest.recipeID)) or highest.recipeID ~= recipe.recipeID) then return end
        -- Initialize the native form even when the current filters hide this recipe.
        page:SelectRecipe(info, true)
    end)
    UI.dispatching = dispatching
    if not ok then
        if geterrorhandler then geterrorhandler()(failure) end
        return false
    end
    return isNativeRecipeSelected(recipe)
end

local function prepareNativeCraftBatch(recipeID, quantity, recipeLevel)
    local prepare = FC.Clients.PrepareNativeCraftBatch
    if prepare and quantity then return prepare(recipeID, quantity, recipeLevel) end
end

local function announceNativeCraft(text)
    UI.nativeCraftMessage = text
    if UI.nativeCraftHint then UI.nativeCraftHint:SetText(text) end
    notify(text)
    return text
end

local function setPreparedNativeCraft(recipe, quantity)
    if UI.nativeCraftPrepared == recipe and UI.nativeCraftPreparedQuantity == quantity then return end
    UI.nativeCraftPrepared, UI.nativeCraftPreparedQuantity = recipe, quantity
    FC:Emit("NATIVE_CRAFT_PREPARED_CHANGED")
end

local function positiveCraftCount(value)
    return not (issecretvalue and issecretvalue(value)) and type(value) == "number"
        and value > 0 and value < math.huge and value % 1 == 0
end

function UI.GetPreparedNativeCraft()
    local execution = FC.Execution
    local recipe, quantity = UI.nativeCraftPrepared, UI.nativeCraftPreparedQuantity
    if not recipe or UI.nativeCraftSequence ~= recipe or not UI.nativeCraftMessage
        or not execution.GetNativeCraftRecipe or execution.GetNativeCraftRecipe() ~= recipe
        or (execution.IsBusy and execution.IsBusy()) then return end
    local page = UI.nativeCraftingFrame and UI.nativeCraftingFrame.CraftingPage
    local create = page and page.CreateButton
    if not page or not page:IsVisible() or not create or not create:IsVisible() or not create.IsEnabled
        or not create:IsEnabled() or not positiveCraftCount(recipe.itemID)
        or not positiveCraftCount(recipe.yield) or not positiveCraftCount(quantity) then return end
    local form = page.SchematicForm
    local info = form and form.GetRecipeInfo and form:GetRecipeInfo()
    if not info or not positiveCraftCount(info.recipeID) or info.recipeID ~= recipe.recipeID then return end
    if recipe.recipeLevel then
        local level = form.GetCurrentRecipeLevel and form:GetCurrentRecipeLevel()
        if not positiveCraftCount(level) or level ~= recipe.recipeLevel then return end
    end
    local trade = C_TradeSkillUI
    if info.canCreateMultiple == false or (trade and trade.HasNoReagentCost
        and trade.HasNoReagentCost(recipe.recipeID) == true) then
        if quantity ~= 1 then return end
    else
        local input = page.CreateMultipleInputBox
        local value = input and input.IsEnabled and input:IsEnabled() and input.GetValue and input:GetValue()
        if not positiveCraftCount(value) or value ~= quantity then return end
    end
    return {itemID = recipe.itemID, quantity = quantity, outputQuantity = quantity * recipe.yield}
end

function UI.RefreshNativeCraftBatch(recipe)
    local getRecipe = FC.Execution.GetNativeCraftRecipe
    if not UI.nativeCraftMessage or UI.nativeCraftSequence ~= recipe or getRecipe() ~= recipe
        or nativeSelectedRecipeID() ~= recipe.recipeID then return end
    local accepted, reason = prepareNativeCraftBatch(recipe.recipeID, recipe.batch, recipe.recipeLevel)
    if accepted and UI.nativeCraftSequence == recipe and getRecipe() == recipe then
        setPreparedNativeCraft(recipe, accepted)
        return announceNativeCraft(L.execNativeBatchReady:format(accepted))
    end
    if UI.nativeCraftPrepared == recipe then setPreparedNativeCraft(nil) end
    return nil, reason
end

function UI.ShowNativeCraft(message, job)
    focusCraftJob(job)
    UI.nativeCraftJob = job
    setPreparedNativeCraft(nil)
    if not revealNativeCraft(message) then return end
    local getRecipe = FC.Execution.GetNativeCraftRecipe
    local recipe = getRecipe and getRecipe()
    UI.nativeCraftSequence = recipe
    if not recipe then return message end
    local function prepareRecipe()
        if not selectNativeCraftRecipe(recipe) then return nil, L.execNativeSelect:format(recipe.name or recipe.recipeID) end
        if UI.nativeCraftSequence ~= recipe or getRecipe() ~= recipe then return message end
        if not recipe.batch then return message end
        local prepared, reason = UI.RefreshNativeCraftBatch(recipe)
        if UI.nativeCraftSequence ~= recipe or getRecipe() ~= recipe then return message end
        return prepared, reason or L.execNativeAmountUnavailable:format(recipe.batch)
    end
    local ready, failure = prepareRecipe()
    if ready then return ready end
    -- Native recipe data and controls can refresh after selection. Stop when
    -- the player selects something else or the queued handoff changes.
    if C_Timer and type(C_Timer.After) == "function" then
        local function retry(delay, last)
            local selected = nativeSelectedRecipeID()
            C_Timer.After(delay, function()
                if UI.nativeCraftMessage ~= message or UI.nativeCraftSequence ~= recipe or getRecipe() ~= recipe
                    or nativeSelectedRecipeID() ~= selected then return end
                local prepared, reason = prepareRecipe()
                if prepared then return end
                if last then announceNativeCraft(reason) else retry(0.25, true) end
            end)
        end
        retry(0, false)
    else return announceNativeCraft(failure)
    end
    return message
end

function UI.RevealNativeCraft(recipeID, batch)
    if not UI.nativeCraftingFrame or (issecretvalue and issecretvalue(recipeID))
        or type(recipeID) ~= "number" or recipeID <= 0 or recipeID % 1 ~= 0 then return false end
    local execution = FC.Execution
    if (execution.IsBusy and execution.IsBusy())
        or (execution.HasNativeCraftPending and execution.HasNativeCraftPending()) then return false, "busy" end
    UI.nativeCraftSequence, UI.nativeCraftJob = nil, nil
    if not revealNativeCraft(L.execNativeCreate) then return false end
    if nativeSelectedRecipeID() ~= recipeID
        and not selectNativeCraftRecipe(FC.Catalog.Snapshot().recipesById[recipeID]) then return false end
    if not batch then return true end
    local accepted = prepareNativeCraftBatch(recipeID, batch)
    return accepted ~= nil, accepted
end

function UI.ShowWorkbench(explicit)
    if not UI.saved then return end
    if explicit then
        UI.nativeCraftSequence = nil
        UI.saved.nativeMode, UI.conflict, UI.nativeCraftMessage, UI.nativeCraftJob = false, false, nil, nil
        if FC.Execution.CancelNativeCraft then FC.Execution.CancelNativeCraft() end
    end
    if FC.ClassicProfessions then
        UI.saved.classicDetailMode = false
        FC.ClassicProfessions.SetView("workbench")
    elseif UI.nativeCraftingFrame then syncNativeCraftingPage() end
end

local function attach(preferredOwner)
    if not UI.saved then return end
    if modernProfessions then attachNativeCraftingPage(_G.ProfessionsFrame)
    elseif FC.ClassicProfessions then FC.ClassicProfessions.Refresh(preferredOwner) end
end

function UI.FocusQueuedCraft(job, task, taskRecipe, live)
    if not UI.saved or not job or not task or FC.Queue.GetJob(job.id) ~= job
        or not FC.Queue.CanPrepareCraft(job, task) then return end
    attach()
    focusCraftJob(job)
    updateProfession()
    UI.step, UI.requirement, UI.nodePath = task, nil, nil
    local folded = viewFor("job-" .. job.id).collapsed
    for _, entry in ipairs(FC.Graph.Layout(currentTree(), {})) do
        if taskFits(entry.node, task) then
            UI.nodePath = entry.path
            local parent = entry.parent
            while parent do
                folded[parent.path] = nil
                parent = parent.parent
            end
            break
        end
    end

    local recipes = FC.Catalog.Snapshot().recipesById
    local root = recipes[job.rootRecipeId]
    local recipe = isOpenProfession(root) and root or taskRecipe or recipes[task.recipeId]
    if recipe and isOpenProfession(recipe) then
        if UI.nativeCraftingFrame and UI.nativeCraftingFrame:IsVisible() then
            selectNativeCraftRecipe(recipe, true)
        elseif UI.classicNative and UI.classicNative:IsVisible() then
            local index = recipe.id == task.recipeId and live and live.index
            UI.SelectClassicNativeRecipe(recipe, index)
            if UI.window and UI.window:IsVisible() then UI.RevealClassicRecipe(recipe.id) end
        end
    end
    UI.Refresh()
    if UI.graph then UI.graph:Reveal(UI.nodePath) end
end

function UI.ShowCollectedPurchaseRecovery()
    local procurement = FC.Procurement
    local proposal = procurement and procurement.GetRecovery and procurement.GetRecovery()
    if not (proposal and #proposal > 0 and StaticPopupDialogs and StaticPopup_Show) then
        print(L.auctionRecoveryUnavailable)
        return
    end

    local lines = {}
    for index, purchase in ipairs(proposal) do
        lines[index] = L.auctionRecoveryLine:format(purchase.quantity, itemInfo(purchase.itemID), purchase.recipient)
    end
    local popup = "FLUXLOGISTICS_SEND_COLLECTED"
    StaticPopupDialogs[popup] = StaticPopupDialogs[popup] or {
        text = L.auctionRecoveryConfirm,
        button1 = L.auctionRecoverySend,
        button2 = CANCEL,
        timeout = 0,
        hideOnEscape = true,
        OnAccept = function(_, confirmed)
            local queued = FC.Procurement.RecoverCollected(confirmed)
            print(queued and L.auctionRecoveryQueued or L.auctionRecoveryChanged)
        end,
    }
    StaticPopup_Show(popup, table.concat(lines, "\n"), nil, proposal)
end

local function slash(message)
    message = (message or ""):lower()
    if message == "native" or (message == "stock" and FC.ClassicProfessions) then UI.ShowNative()
    elseif message == "show" then
        attach()
        UI.ShowWorkbench(true)
        if not UI.window or not UI.window:IsVisible() then print(L.openProfession) end
    elseif message == "queue" then
        toggleQueue()
    elseif message == "shopping" then
        toggleShoppingList()
    elseif message == "sendcollected" then
        UI.ShowCollectedPurchaseRecovery()
    elseif message == "stockpile" and FC.Stockpile then
        FC.Stockpile.Open()
    elseif message == "inventory" and Flux and Flux.AccountInventory then
        Flux.AccountInventory.Open()
    elseif message == "status" then
        if FC.Diagnostics then FC.Diagnostics.Print() end
    elseif message == "station" then
        if FC.Diagnostics then FC.Diagnostics.PrintClassicRequirements() end
    elseif message == "network" and FC.NetworkUI then
        FC.NetworkUI.OpenAccountStock()
    else print(L.help) end
end

local function refreshMarket(force)
    UI.marketRevision = (UI.marketRevision or 0) + 1
    if force == true and FC.RecipeProfit then FC.RecipeProfit.Refresh(true) end
    if FC.ClassicProfessions then FC.ClassicProfessions.RefreshSelection() end
    if FC.NetworkUI and FC.NetworkUI.RefreshCraftPrices then FC.NetworkUI.RefreshCraftPrices() end
    UI.Schedule()
    if UI.auctionShopping and UI.auctionShopping:IsVisible() and not (UI.window and UI.window:IsVisible())
        and C_Timer and C_Timer.After then C_Timer.After(0, refreshShopping) end
end

local function startMarket()
    local adapter = FC.MarketAdapter or FC.AuctionatorAdapter
    if adapter and adapter.Start then adapter.Start(refreshMarket) end
end

FC:On("READY", function()
    local char = FC.state.char
    char.ui = char.ui or {}
    local saved = char.ui
    if FC.target == "retail" and saved.nativeMode == nil then saved.nativeMode = true end
    saved.perProfession, saved.choices = saved.perProfession or {}, saved.choices or {}
    saved.graphs, saved.recipeMeta = saved.graphs or {}, saved.recipeMeta or {}
    if saved.graphLayout ~= 2 then
        for _, view in pairs(saved.graphs) do
            if type(view) == "table" then view.position = {} end
        end
        saved.graphLayout = 2
    end
    saved.quantityMode = saved.quantityMode or "Items"
    if not L[saved.intent] then saved.intent = "additional" end
    UI.saved = saved
    UI.inventoryReliable = FC.InventoryAdapter.GetStatus().reliable
    local selected
    if type(saved.queueJobId) == "number" then selected = FC.Queue.GetJob(saved.queueJobId)
    elseif saved.queueJobId == nil then
        local job, task = FC.Queue.NextTask()
        if task and task.status == "uncertain" then selected = job end
    end
    if activeQueueJob(selected) and selected.characterKey == FC.state.characterKey
        and selected.build == tostring(FC.state.build) then
        UI.job, UI.selectedRecipeId = selected, selected.rootRecipeId
    end
    local settings = FC.Logistics.GetSettings()
    if not settings.objective then settings.objective = saved.objective == "cash" and "cash" or "value" end
    UI.conflict = conflictLoaded()
    if FC.ClassicProfessions then
        FC.ClassicProfessions.Initialize({
            display = UI.DisplayClassicView,
            showWorkbench = UI.ShowWorkbench,
            selection = UI.ReadClassicSelection,
            preserveSelection = UI.PreserveClassicSelection,
            recipesChanged = FC.Execution.RefreshClassicCatalog,
            available = function() return not UI.conflict end,
            notify = function(message)
                notify(message)
                if message and UIErrorsFrame then UIErrorsFrame:AddMessage(message, 1, 0.3, 0.2) end
            end,
        })
    end
    SLASH_FLUXLOGISTICS1, SLASH_FLUXLOGISTICS2 = "/fluxlogistics", "/fluxcraft"
    SlashCmdList.FLUXLOGISTICS = slash
    attach()
    UI.WatchNativeAuctionShopping()
    openQueuedShopping()
    startMarket()
    if UI.conflict then print(L.nativeConflict) end
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    refreshProfessionAction()
    if followup and followup.SetProfessionSurfaceReader then
        followup.SetProfessionSurfaceReader(function()
            if UI.window and UI.window:IsVisible() then
                local dock = UI.professionReminderDock
                return UI.window, true, dock and dock:IsVisible() and dock or nil
            end
            if UI.classicDock and UI.classicDock:IsVisible() then return UI.classicDock, true end
            if UI.classicNative and UI.classicNative:IsVisible() then return UI.classicNative, false end
            if followup.HasProfessionReminderDock == true then
                local anchor = nativeReminderAnchor()
                if anchor then return UI.nativeCraftingFrame, false, anchor, "above" end
            end
        end)
    end
    if followup and followup.RegisterProfessionWindowListener then
        followup.RegisterProfessionWindowListener(refreshProfessionAction)
    end
end)

FC:On("PROFESSION_CHANGED", function()
    if not UI.saved then return end
    attach()
    if UI.nativeCraftingFrame then updateProfession() end
end)
FC:On("NATIVE_OUTPUT_CHANGED", function()
    if not UI.window or not UI.window:IsVisible() or UI.job or not UI.graph then return end
    local recipe = selectedRecipe()
    if recipe and recipe.outputKind == "item" and FC.Catalog.ObserveSelectedRecipeLevel and FC.CraftOutputNative
        and FC.CraftOutputNative.GetSelectedOutput then
        local selection = FC.CraftOutputNative.GetSelectedOutput(recipe.recipeID)
        local plannedID = UI.preview and UI.preview.rootRecipeId
        if selection and (selection.recipeLevel or selection.reagentChoice)
            or type(plannedID) == "string" and (plannedID:match("^level:%d+:%d+$") or plannedID:match("^quality:%d+:%d+$")) then
            changePreview()
            return
        end
    end
    if recipe and (recipe.completeness ~= "complete"
        or recipe.outputProfile and recipe.outputProfile.source == "multicraft")
        or UI.graph.root and UI.graph.root.nativePreview then
        inspect(true)
    end
end)
FC:On("CATALOG_CHANGED", function()
    if UI.queueTooltipRow then UI.RefreshQueueTooltip() end
    local recipe = UI.classicDetails and UI.classicDetails:IsVisible() and selectedRecipe()
    if recipe and recipe.outputKind == "item" then UI.Schedule(true, true) end
end)
function UI.RefreshLocationOutput()
    if not UI.window or not UI.window:IsVisible() or UI.job or not UI.graph then return end
    local output, recipe = FC.CraftOutput, selectedRecipe()
    if output and output.IsLocationRecipe and output.IsLocationRecipe(recipe) then inspect(true) end
end
FC:On("VARIABLE_CRAFT_OUTPUT_CHANGED", function(_, id)
    if not UI.window or not UI.window:IsVisible() or UI.job or not UI.graph then return end
    local recipe = selectedRecipe()
    if recipe and (recipe.recipeID == id or recipe.legacySpellID == id or recipe.variableOutputRecipeID == id) then inspect(true) end
end)
FC:On("ENCHANT_TARGET_CHANGED", function()
    if not UI.job or UI.job.outputKind == "enchant" then UI.Schedule(nil, true) end
end)
FC:On("ENCHANT_APPLICATION_CHANGED", function(_, message, job)
    if (job and UI.job == job) or not job and not UI.job then
        if message == L.enchanting.confirmed then
            UI.selectedEnchantTarget = nil
            UI.ignoredEnchantTrade = FC.Enchanting.CurrentTradeTarget()
        end
        UI.enchantFeedback = message
        notify(message)
    end
    UI.Schedule()
end)
FC:On("QUEUED_CRAFT_SELECTED", function(_, job, task, recipe, live)
    UI.FocusQueuedCraft(job, task, recipe, live)
end)
FC:On("PROFESSION_SWITCH_READY", function(_, job, task)
    UI.FocusQueuedCraft(job, task)
end)
FC:On("CRAFT_RECOVERY_REPLANNED", function(_, previous, replacement)
    if UI.job ~= previous then return end
    focusCraftJob(replacement)
    UI.Refresh()
end)
function UI.ScheduleGraphStockRefresh(force)
    if not (UI.graph and UI.window and UI.window:IsVisible()) then return end
    UI.graphStockForceRefresh = UI.graphStockForceRefresh or force
    if UI.graphStockRefreshQueued then return end
    UI.graphStockRefreshQueued = true
    local function refresh()
        local forceRefresh = UI.graphStockForceRefresh
        UI.graphStockRefreshQueued, UI.graphStockForceRefresh = nil, nil
        if UI.graph and UI.window and UI.window:IsVisible() then
            UI.graph:RefreshMaterialStock(not forceRefresh)
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
end

FC:On("MAIL_STORAGE_STOCK_CHANGED", function() UI.ScheduleGraphStockRefresh(true) end)
FC:On("INVENTORY_CHANGED", function(_, status, context)
    local regions = context and context.regions
    local readinessChanged = status and UI.inventoryReliable ~= nil and status.reliable ~= UI.inventoryReliable
    if status then UI.inventoryReliable = status.reliable end
    if not regions or regions.bags or regions.bank or regions.warband or readinessChanged or status and status.handover then
        UI.Schedule()
        refreshShopping()
    elseif regions.mail then
        UI.ScheduleGraphStockRefresh()
        refreshShopping()
    end
end)
FC:On("CLASSIC_AVAILABILITY_CHANGED", function() UI.Schedule(true) end)
FC:On("CRAFT_CAST_CHANGED", function()
    refreshNativeQueueProgress()
    if UI.window and UI.window:IsVisible() then UI.RenderQueue() end
end)
FC:On("QUEUE_CHANGED", function()
    refreshNativeQueueProgress()
    if UI.window and UI.window:IsVisible() then
        UI.RenderQueue()
        if UI.job then
            if UI.nativeCraftingFrame and FC.RecipeProfit then FC.RecipeProfit.Refresh() end
            inspect()
        else UI.Schedule() end
    end
    refreshShopping()
end)
FC:On("NETWORK_ORDERS_CHANGED", function()
    UI.Schedule()
    refreshShopping()
end)
FC:On("EXECUTION_CHANGED", function(_, message)
    local execution = FC.Execution
    if FC.ClassicProfessions and FC.ClassicProfessions.ResumeNativeList then
        FC.ClassicProfessions.ResumeNativeList()
    end
    if UI.nativeCraftPrepared and (not execution.GetNativeCraftRecipe
        or UI.nativeCraftPrepared ~= execution.GetNativeCraftRecipe()
        or (execution.IsBusy and execution.IsBusy())) then setPreparedNativeCraft(nil) end
    if UI.nativeCraftMessage and FC.Execution.HasNativeCraftPending and not FC.Execution.HasNativeCraftPending()
        and not (FC.Execution.IsBusy and FC.Execution.IsBusy()) then
        UI.nativeCraftMessage, UI.nativeCraftJob = nil, nil
        syncNativeCraftingPage()
    end
    notify(message)
    if UI.pendingNativeRecipeID then UI.Schedule() end
    if UI.window and UI.window:IsVisible() then UI.RenderQueue(); inspect() end
    refreshShopping()
end)
FC:On("CRAFT_CHAIN_READY", function(_, job, task)
    if UI.job ~= job or UI.selectedRecipeId ~= job.rootRecipeId or not FC.Queue.CanProcess(job, task) then return end
    UI.chainReady, UI.step, UI.requirement = {job = job, task = task}, task, nil
    local recipe = FC.Catalog.Get(task.recipeId)
    local name = recipe and recipeName(recipe) or itemInfo(task.outputItemID)
    notify(L.orderContinueCraftHint:format(task.remainingExecutions, name))
    UI.Layout()
end)
FC:On("NATIVE_CRAFT_SETTLED", function(_, job, recipe)
    if UI.nativeCraftSequence ~= recipe or not C_Timer or not C_Timer.After then return end
    C_Timer.After(0, function()
        if UI.nativeCraftSequence ~= recipe then return end
        UI.nativeCraftSequence = nil
        if not UI.nativeCraftingFrame or not UI.nativeCraftingFrame:IsVisible() or UI.saved.nativeMode or UI.conflict
            or nativeSelectedRecipeID() ~= recipe.recipeID
            or (UI.auctionShopping and UI.auctionShopping:IsVisible())
            or (activeQueueJob(UI.job) and UI.job ~= job)
            or FC.Queue.GetJob(job.id) ~= job or job.status ~= "queued"
            or #FC.Queue.GetRequirements(job) > 0 or FC.Execution.IsBusy()
            or FC.Execution.HasNativeCraftPending()
            or not FC.Clients.UsesNativeCraftHandoff or not FC.Clients.UsesNativeCraftHandoff() then return end
        local task = FC.Execution.GetReadyRestockCraft(job)
        local profession = FC.Clients.CurrentProfessionID()
        if not task or tonumber(task.professionId) ~= tonumber(profession) then return end
        local _, feedback, acceptedJob, phase = FC.Execution.ProcessNext(job, task)
        if phase == "native_click" then UI.ShowNativeCraft(feedback, acceptedJob or job) end
    end)
end)
FC:On("ACQUISITION_CHANGED", function(_, status, entry, _, message)
    local pane = UI.auctionShopping
    if pane and entry and pane.scope == UI.AuctionShoppingScope(entry)
        and pane.selectionKey == (entry.procurementKey or entry.itemID) then
        if status == "auctionPurchased" then
            pane.advance, pane.continueOffers = true, true
        elseif status == "issued" and entry.job.acquisition and entry.job.acquisition.kind == "auction" then
            pane.continueOffers = true
            if activeAuctionHouse() == _G.AuctionHouseFrame and _G.AuctionHouseFrame then
                pane.purchaseKey = pane.selectionKey
            end
        end
    end
    if type(message) == "string" then
        message = L.auctionFeedback[message] or message
        notify(message)
    end
    if UI.window and UI.window:IsVisible() then UI.RenderQueue() end
    refreshShopping()
end)
FC:On("STOCKPILE_CHANGED", function(_, itemID)
    local pane = UI.auctionShopping
    if not (pane and pane:IsVisible()) then return end
    if pane.scope == "stockpile" then
        refreshShoppingPane(pane, nil, true)
        return
    end
    for _, group in ipairs(pane.entries or {}) do
        for _, entry in ipairs(group.members) do
            local fill = entry.stockpileFillPolicy
            local output = type(fill) == "string" and tonumber(fill:match("^stockpile/(%d+)/"))
            if (not itemID or itemID == entry.itemID)
                and (entry.stockpileDirect or UI.AuctionShoppingScope(entry) == "stockpile")
                or output and (not itemID or itemID == output) then
                refreshShoppingPane(pane, nil, true)
                return
            end
        end
    end
end)
FC:On("RESTOCK_POLICY_CHANGED", function(_, reason)
    refreshShopping()
    if reason == "coverage" then return end
    if UI.window and UI.window:IsVisible() then
        if UI.job then
            if UI.nativeCraftingFrame and FC.RecipeProfit then FC.RecipeProfit.Refresh() end
            UI.RenderQueue()
            inspect()
        else UI.Schedule() end
    end
end)
FC:On("RESTOCK_AUCTION_CHECK", function(_, accepted, message, job)
    if accepted and job and activeAuctionHouse() then
        local pane = UI.auctionShopping
        local entries = FC.Logistics.GetAuctionShoppingRequirements()
        for _, entry in ipairs(entries) do
            if entry.job == job and (not pane or not pane:IsVisible() or pane.scope == UI.AuctionShoppingScope(entry)) then
                UI.OpenAuctionShopping(nil, {jobId = job.id, id = entry.id, itemID = entry.itemID,
                    planRevision = job.planRevision})
                break
            end
        end
    end
    notify(message)
end)
FC:On("RESTOCK_VIEW", function(_, demand, job)
    UI.demandId = demand.id
    UI.job, UI.step, UI.requirement = job, nil, nil
    if job then UI.selectedRecipeId = job.rootRecipeId end
    UI.queueExpanded = true
    UI.Layout()
    if not UI.window or not UI.window:IsVisible() then print(L.openProfession) end
end)

function UI.CreateEventFrame()
    local events = CreateFrame("Frame")
    for _, name in ipairs({"ADDON_LOADED", "TRADE_SKILL_SHOW", "GET_ITEM_INFO_RECEIVED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
        "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "PLAYER_REGEN_ENABLED", "INPUT_DEVICE_INTERFACE_TRANSITION",
        "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED",
        "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "TRADE_SKILL_DETAILS_UPDATE",
        "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA",
        "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED", "COMMODITY_PURCHASED"}) do
        pcall(events.RegisterEvent, events, name)
    end
    if modernProfessions or FC.target == "anniversary" or FC.target == "classic" then
        pcall(events.RegisterEvent, events, "ITEM_DATA_LOAD_RESULT")
    end
    if modernProfessions then
        pcall(events.RegisterEvent, events, "TRADE_SKILL_DATA_SOURCE_CHANGING")
        pcall(events.RegisterEvent, events, "TRADE_SKILL_DATA_SOURCE_CHANGED")
    else
        for _, name in ipairs({"SPELLS_CHANGED", "SKILL_LINES_CHANGED", "TRADE_SKILL_UPDATE", "TRADE_SKILL_FILTER_UPDATE",
            "TRADE_SKILL_CLOSE", "CRAFT_SHOW", "CRAFT_UPDATE", "CRAFT_CLOSE", "CURRENT_SPELL_CAST_CHANGED",
            "PLAYER_REGEN_DISABLED"}) do
            pcall(events.RegisterEvent, events, name)
        end
    end
    return events
end
UI.CreateEventFrame():SetScript("OnEvent", function(_, event, itemID, loaded)
    if not UI.saved then return end
    if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" or event == "ZONE_CHANGED_NEW_AREA"
        or event == "PLAYER_ENTERING_WORLD" then
        clearClassicRequirementAttempt()
        if UI.requirementRecipe then checkCraftRequirement(true) end
        UI.RefreshLocationOutput()
    elseif event == "PLAYER_STARTED_MOVING" or event == "PLAYER_STOPPED_MOVING" then
        clearClassicRequirementAttempt()
        if UI.requirementRecipe then checkCraftRequirement(true) end
    elseif event == "TRADE_SKILL_DETAILS_UPDATE" then
        if UI.requirementRecipe then checkCraftRequirement(true) end
    elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
        if loaded == false or type(itemID) ~= "number" or (issecretvalue and issecretvalue(itemID)) then return end
        if UI.classicReadOnly then UI.classicReadOnly:ItemLevelLoaded(itemID) end
        if UI.classicPendingItemData and UI.classicPendingItemData[itemID] then
            UI.classicPendingItemData[itemID] = nil
            UI.listRevision = nil
            UI.Schedule(true)
        end
        local essenceLoaded = FC.Essences and FC.Essences.IsRelatedItem(itemID)
        if essenceLoaded and FC.RecipeProfit then FC.RecipeProfit.Refresh(true) end
        local reprice = loaded == true and UI.nativeCraftingFrame and FC.RecipeProfit and FC.RecipeProfit.ItemDataLoaded(itemID)
        local requested = UI.waitingItemData and UI.waitingItemData[itemID]
        if requested then UI.waitingItemData[itemID] = nil end
        local details = UI.classicDetails
        if details and details:IsVisible() and details.output.itemID == itemID and details.output.quality == nil then
            UI.RenderClassicDetails()
        end
        local outputLoaded = UI.graph and UI.graph.root and UI.graph.root.itemID == itemID
        if reprice or requested or essenceLoaded or outputLoaded then
            UI.Schedule()
            refreshShopping()
        end
    elseif event == "INPUT_DEVICE_INTERFACE_TRANSITION" then
        if UI.nativeCraftingFrame then syncNativeCraftingPage() end
        if FC.ClassicProfessions then FC.ClassicProfessions.Refresh() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        UI.UpdateClassicCloseControl()
    elseif event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" or event == "PLAYER_REGEN_ENABLED" then
        local leavingCombat = event == "PLAYER_REGEN_ENABLED"
        if leavingCombat then UI.UpdateClassicCloseControl() end
        if UI.nativeCraftingFrame and UI.nativeCraftMessage then syncNativeCraftingPage()
        elseif UI.nativeCraftingFrame and UI.resize then UI.resize(UI.window:IsVisible())
        elseif FC.ClassicProfessions then
            if leavingCombat then
                FC.ClassicProfessions.Refresh()
            elseif UI.classicNative and UI.classicNative:IsVisible() then
                if UI.classicDock and UI.classicDock:IsVisible() then UI.PositionClassicDock(UI.classicNative)
                else FC.ClassicProfessions.PositionTabs(UI.classicNative) end
            end
        end
        local auction = activeAuctionHouse()
        local host = UI.GetNativeAuctionShoppingHost(auction)
        if host then UI.PositionNativeAuctionShoppingToggle(auction, host) end
        refreshShopping(not leavingCombat)
    elseif event == "TRADE_SKILL_SHOW" or event == "CRAFT_SHOW" then
        UI.nativeSourceChanging = nil
        local classic = FC.ClassicProfessions
        local restore = UI.classicSelectionRestore
        local eventOwner = event == "TRADE_SKILL_SHOW" and _G.TradeSkillFrame or event == "CRAFT_SHOW" and _G.CraftFrame
        if restore and restore.fallback and restore.owner == eventOwner then UI.classicSelectionRestore = nil end
        attach(classic and classic.HandleWindowEvent(event))
        if UI.nativeCraftingFrame then
            syncNativeCraftingPage()
            updateProfession()
        end
        refreshShopping()
    elseif event == "TRADE_SKILL_DATA_SOURCE_CHANGING" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" then
        clearClassicRequirementAttempt()
        UI.nativeSourceChanging = event == "TRADE_SKILL_DATA_SOURCE_CHANGING"
        if UI.requirementRecipe then checkCraftRequirement(true) end
        if UI.nativeCraftingFrame then syncNativeCraftingPage() end
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        UI.KeepClassicStationOutcomes()
        if UI.requirementRecipe then checkCraftRequirement(true) end
    elseif event == "CURRENT_SPELL_CAST_CHANGED" then
        if UI.classicView == "workbench" and UI.GetClassicNativeAction(selectedRecipe()) then UI.Schedule(nil, true) end
    elseif event == "BAG_UPDATE_DELAYED" then
        UI.KeepClassicStationOutcomes()
        if UI.requirementRecipe then checkCraftRequirement(true) end
        if UI.classicView == "workbench" and UI.window:IsVisible() then
            if FC.Execution.RefreshClassicCatalog then FC.Execution.RefreshClassicCatalog() end
            if UI.classicDetails and UI.classicDetails:IsVisible() then UI.Schedule(true) end
        end
    elseif event == "SPELLS_CHANGED" or event == "SKILL_LINES_CHANGED" or event == "TRADE_SKILL_UPDATE"
        or event == "TRADE_SKILL_FILTER_UPDATE"
        or event == "CRAFT_UPDATE" or event == "TRADE_SKILL_CLOSE" or event == "CRAFT_CLOSE" then
        if (event == "TRADE_SKILL_CLOSE" and UI.classicNative == _G.TradeSkillFrame)
            or (event == "CRAFT_CLOSE" and UI.classicNative == _G.CraftFrame) then clearClassicRequirementAttempt() end
        local classic = FC.ClassicProfessions
        if classic then classic.Refresh(classic.HandleWindowEvent(event)) end
        local restore = UI.classicSelectionRestore
        if classic and restore and classic.GetActiveOwner() == restore.owner
            and ((event == "TRADE_SKILL_UPDATE" and restore.owner == _G.TradeSkillFrame)
                or (event == "CRAFT_UPDATE" and restore.owner == _G.CraftFrame)) then
            restore.waiting = nil
            UI.Schedule()
        end
        if UI.requirementRecipe then checkCraftRequirement(true) end
        if (event == "TRADE_SKILL_UPDATE" or event == "CRAFT_UPDATE")
            and UI.classicDetails and UI.classicDetails:IsVisible() then UI.Schedule(true) end
    elseif event == "AUCTION_HOUSE_SHOW" then
        UI.WatchNativeAuctionShopping()
        updateRecipeAuctionator()
        if activeAuctionHouse() then openQueuedShopping()
        else
            C_Timer.After(0, function()
                UI.WatchNativeAuctionShopping()
                updateRecipeAuctionator()
                openQueuedShopping()
            end)
        end
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_ADDED"
        or event == "COMMODITY_PURCHASED" then
        if not activeAuctionHouse() then return end
        local changed
        if event == "COMMODITY_PURCHASED" then changed = FC.Logistics.InvalidateAuctionDepth(itemID)
        else changed = FC.Logistics.ObserveCommodityDepth(itemID) end
        if changed and not UI.pendingAuctionDepthRefresh then
            UI.pendingAuctionDepthRefresh = true
            C_Timer.After(0, function()
                UI.pendingAuctionDepthRefresh = nil
                refreshMarket()
            end)
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        hideShopping(UI.auctionShopping)
        FC.Logistics.ClearAuctionPrices()
        UI.auctionPriceScan = nil
        if UI.recipeAuctionator then UI.recipeAuctionator:Hide() end
        if UI.auctionPriceButton then UI.auctionPriceButton:Hide() end
        if UI.layoutToolbar then UI.layoutToolbar(UI.plan:GetWidth()) end
        -- Some selling lookups update prices outside Auctionator's scan callback.
        if FC.AuctionatorAdapter and FC.AuctionatorAdapter.IsAvailable() then refreshMarket(true) end
        UI.Schedule()
    else
        attach()
        updateRecipeAuctionator()
        if itemID == "Blizzard_AuctionHouseUI" or itemID == "Blizzard_AuctionUI" then
            UI.WatchNativeAuctionShopping()
            if activeAuctionHouse() then openQueuedShopping() end
        end
        if itemID == "Auctionator" then
            startMarket()
            refreshMarket(true)
        else UI.Schedule() end
    end
end)
