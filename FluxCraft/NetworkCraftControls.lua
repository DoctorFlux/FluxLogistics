local addonName, FC = ...
if not CreateFrame or FC.disabled and not FC.enchantingTarget then return end

local Controls = {}
FC.NetworkCraftControls = Controls
local L, Crafting = FC.L.network, FC.NetworkCrafting
local inlineWidth, rowHeight, groupGap = 244, 22, 8
local footerInset = 12
local nativePanels = setmetatable({}, {__mode = "k"})
local selectionHooks = {}

local function refreshInventory()
    if not (FC.On and FC.Emit) and FC.NetworkUI and FC.NetworkUI.RefreshCraftPreferences then
        FC.NetworkUI.RefreshCraftPreferences()
    end
end

local function visible(frame)
    return frame and frame.IsVisible and frame:IsVisible()
end

local function hint(widget, title, detail, problem)
    if not GameTooltip then return end
    GameTooltip:SetOwner(widget, "ANCHOR_RIGHT")
    GameTooltip:SetText(title)
    if detail then GameTooltip:AddLine(detail, 0.9, 0.9, 0.9, true) end
    if problem then GameTooltip:AddLine(problem, 1, 0.3, 0.3, true) end
    GameTooltip:Show()
end

local function hideHint(widget)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(widget) then GameTooltip:Hide() end
end

local function preferenceError(reason)
    return L.errors[reason] or L.errors["saved-unavailable"]
end

local function priorityField(panel, label, exact)
    local heading = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    local input = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    input:SetSize(36, 19)
    input:SetAutoFocus(false)
    input:SetNumeric(true)
    input:SetMaxLetters(3)
    heading:SetText(label)

    local function paint()
        local enabled = panel.actorKey ~= nil and panel.professionID ~= nil and (not exact or panel.recipeID ~= nil)
        heading:SetShown(enabled)
        input:SetShown(enabled)
        if not enabled or input.edited then return end
        local value = Crafting.GetPriority(panel.actorKey, panel.professionID, exact and panel.recipeID or nil)
        local text = value ~= nil and tostring(value) or ""
        if input:GetText() ~= text then input:SetText(text) end
    end

    local function commit()
        local context = input.edited
        if not context then return end
        input.edited = nil
        local text = input:GetText()
        local value = tonumber(text)
        if text ~= "" and (not value or value < 0 or value > Crafting.MaxPriority or value % 1 ~= 0) then
            input.problem = L.craftPriorityInvalid
        else
            local ok, reason = Crafting.SetPriority(context.actorKey, context.professionID, context.recipeID, value)
            input.problem = not ok and preferenceError(reason) or nil
            if ok then refreshInventory() end
        end
        paint()
    end

    input:HookScript("OnTextChanged", function(self, byUser)
        if byUser and not self.edited and panel.actorKey and panel.professionID then
            local recipeID = exact and panel.recipeID or nil
            if not exact or recipeID then
                self.edited = {actorKey = panel.actorKey, professionID = panel.professionID, recipeID = recipeID}
                self.problem = nil
            end
        end
    end)
    input:SetScript("OnEditFocusLost", commit)
    input:SetScript("OnEnterPressed", function(self) commit(); self:ClearFocus() end)
    input:SetScript("OnEscapePressed", function(self)
        self.edited, self.problem = nil, nil
        paint()
        self:ClearFocus()
    end)
    input:SetScript("OnEnter", function(self)
        if not (panel.actorKey and panel.professionID) then return end
        local _, effective = Crafting.GetPriority(panel.actorKey, panel.professionID, exact and panel.recipeID or nil)
        local detail = {L.craftPriorityInherit, L.craftPriorityCurrent:format(effective or 0)}
        if exact and FC.CraftOutput then
            local _, recipe = panel.getSelection()
            local observed = FC.Catalog and FC.Catalog.Get and panel.recipeID and FC.Catalog.Get(panel.recipeID)
            local profile = recipe and recipe.outputProfile or observed and observed.outputProfile
            if profile then
                detail[#detail + 1] = FC.L.craftOutputGuaranteed:format(profile.outputMin)
                detail[#detail + 1] = FC.CraftOutput.SpecializationText(profile)
                detail[#detail + 1] = FC.CraftOutput.BonusText(profile)
            end
            local itemID = recipe and recipe.outputItemID or observed and observed.outputItemID
            local lastResult = FC.Catalog and FC.Catalog.GetLastCraftOutput
            if itemID and lastResult then
                detail[#detail + 1] = FC.CraftOutput.ObservationText(lastResult(panel.recipeID, itemID))
            end
        end
        hint(self, label, table.concat(detail, "\n"), self.problem)
    end)
    input:SetScript("OnLeave", hideHint)
    return {input = input, heading = heading, paint = paint, commit = commit}
end

local function placeGroup(widget, x, y)
    widget:ClearAllPoints()
    widget:SetPoint("TOPLEFT", x, y)
end

function Controls.LayoutInline(panel, width)
    width = math.floor(width > 0 and width or inlineWidth)
    if panel.layoutWidth == width then return panel:GetHeight() end
    panel.layoutWidth = width

    local x, y = 4, 0
    local function wrap(groupWidth)
        if x > 4 and x + groupWidth > width - 4 then x, y = 4, y - rowHeight end
    end
    for _, pair in ipairs(panel.groups) do
        local field, toggle = pair.field, pair.toggle
        local labelWidth = math.ceil(field.heading:GetStringWidth())
        local inputOffset = labelWidth + 9
        local fieldWidth = inputOffset + field.input:GetWidth()
        local toggleWidth = 19 + math.ceil(toggle.label:GetStringWidth())
        wrap(fieldWidth + groupGap + toggleWidth)
        placeGroup(field.heading, x, y - 5)
        placeGroup(field.input, x + inputOffset, y - 1)
        x = x + fieldWidth + groupGap
        wrap(toggleWidth)
        placeGroup(toggle, x, y)
        toggle:SetHitRectInsets(0, math.min(0, toggle:GetWidth() - toggleWidth), 0, 0)
        x = x + toggleWidth + groupGap
    end
    local height = rowHeight - y
    panel:SetSize(width, height)
    return height
end

function Controls.CreateInline(parent, getSelection)
    local panel = CreateFrame("Frame", nil, parent)
    panel.getSelection = getSelection
    panel.profession = priorityField(panel, L.craftPriorityProfession)
    panel.recipe = priorityField(panel, L.craftPriorityRecipe, true)
    local function checkbox(text, fullText, change, read)
        local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        check:SetSize(20, 20)
        check.label = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        check.label:SetPoint("LEFT", 18, 0)
        check.label:SetText(text)
        check:SetScript("OnClick", function(self)
            local ok, reason = change(self:GetChecked() and true or false)
            self:SetChecked(read())
            self.problem = not ok and preferenceError(reason) or nil
            if ok then refreshInventory() end
        end)
        check:SetScript("OnEnter", function(self) hint(self, fullText, nil, self.problem) end)
        check:SetScript("OnLeave", hideHint)
        return check
    end
    panel.visibility = checkbox(L.craftShowToggle, L.craftShowToggle, Crafting.SetVisible, Crafting.IsVisible)
    panel.recipeVisibility = checkbox(L.craftShowRecipeInline or L.craftShowRecipe, L.craftShowRecipe, function(shown)
        return Crafting.SetRecipeVisible(panel.professionID, panel.recipeID, shown)
    end, function()
        return Crafting.IsRecipeVisible(panel.professionID, panel.recipeID)
    end)
    panel.groups = {
        {field = panel.profession, toggle = panel.visibility},
        {field = panel.recipe, toggle = panel.recipeVisibility},
    }
    Controls.LayoutInline(panel, inlineWidth)
    panel:HookScript("OnShow", Controls.RefreshInline)
    panel:HookScript("OnHide", function()
        for _, field in ipairs({panel.recipe, panel.profession}) do
            field.commit()
            field.input:ClearFocus()
            hideHint(field.input)
        end
        hideHint(panel.recipeVisibility)
        hideHint(panel.visibility)
    end)
    Controls.RefreshInline(panel)
    return panel
end

function Controls.RefreshInline(panel)
    if not panel or panel.refreshing then return end
    panel.refreshing = true
    local actor = FC.NetworkInventory.GetCurrentActor()
    local professionID, recipe = panel.getSelection()
    local actorKey = actor and actor.key
    local recipeID = recipe and (recipe.id or recipe.recipeId)
    local professionChanged = panel.actorKey ~= actorKey or panel.professionID ~= professionID
    if professionChanged or panel.recipeID ~= recipeID then
        panel.recipe.commit()
        panel.recipe.input:ClearFocus()
        panel.recipe.input.problem, panel.recipeVisibility.problem = nil, nil
    end
    if professionChanged then
        panel.profession.commit()
        panel.profession.input:ClearFocus()
        panel.profession.input.problem = nil
    end
    panel.actorKey, panel.professionID, panel.recipeID = actorKey, professionID, recipeID
    panel.profession.paint()
    panel.recipe.paint()
    local canList = actorKey ~= nil and professionID ~= nil and recipeID ~= nil
        and (recipe.outputKind == nil or recipe.outputKind == "item")
    panel.recipeVisibility:SetShown(canList)
    panel.recipeVisibility:SetChecked(canList and Crafting.IsRecipeVisible(professionID, recipeID))
    panel.visibility:SetChecked(Crafting.IsVisible())
    panel.refreshing = nil
end

local function hideNative(panel)
    if panel.batchHost then panel.batchHost:Hide() end
    panel:Hide()
end

local function layoutNativeBatch(panel, page)
    if not FC.CraftBatch then return end
    local form = page.SchematicForm
    local reagents = form and form.Reagents
    local parent, anchor, point, x, y, width
    if visible(reagents) and reagents.Label then
        parent, anchor, point, y = form, reagents, "TOPLEFT", 0
        x = math.ceil(reagents.Label:GetStringWidth()) + 10
        local left, right = reagents:GetLeft(), form:GetRight()
        width = left and right and right - left - x - 18 or form:GetWidth() - x - 46
        local details = form.Details
        if left and visible(details) and details.GetBottom then
            local top, detailLeft = reagents:GetTop(), details:GetLeft()
            local detailTop, detailBottom = details:GetTop(), details:GetBottom()
            if top and detailLeft and detailTop and detailBottom and detailBottom < top and detailTop > top - 20 then
                width = math.min(width, detailLeft - left - x - 6)
            end
        end
    elseif page == _G.TradeSkillFrame then
        local child, label = _G.TradeSkillDetailScrollChildFrame, _G.TradeSkillReagentLabel
        if visible(child) and visible(label) then
            parent, anchor, point, x, y = child, label, "LEFT", 8, 3
            local right, labelRight = child:GetRight(), label:GetRight()
            width = right and labelRight and right - labelRight - 14 or child:GetWidth() - label:GetStringWidth() - 22
        end
    end
    if not parent or width < 104 then
        if panel.batchHost then panel.batchHost:Hide() end
        return
    end
    local mount = panel.batchHost
    if not mount then
        mount = CreateFrame("Frame", nil, parent)
        mount:SetHeight(20)
        panel.batchHost = mount
        panel.batchProgress = FC.CraftBatch.CreateBar(mount)
        panel.batchProgress:SetAllPoints(mount)
        panel.batchProgress:SetHeight(20)
    elseif mount:GetParent() ~= parent then
        mount:SetParent(parent)
    end
    local level = parent:GetFrameLevel() + 8
    if mount:GetFrameLevel() ~= level then mount:SetFrameLevel(level) end
    if panel.batchAnchor ~= anchor or panel.batchPoint ~= point or panel.batchX ~= x or panel.batchY ~= y then
        panel.batchAnchor, panel.batchPoint, panel.batchX, panel.batchY = anchor, point, x, y
        mount:ClearAllPoints()
        mount:SetPoint(point, anchor, point == "LEFT" and "RIGHT" or point, x, y)
    end
    width = math.min(260, width)
    if mount:GetWidth() ~= width then mount:SetWidth(width) end
    mount:Show()
end

local function layoutNative(panel, page, host)
    local tabs = page ~= host and host.TabSystem
    local anchor, left, bottom, width = host, footerInset, 0, host:GetWidth() - 2 * footerInset
    if visible(tabs) then
        -- Retail's native tabs hang off the bottom of the window.
        anchor, left, width = tabs, 0, width - 24
    elseif page == host and host.GetHitRectInsets then
        -- Legacy windows have transparent padding around the bottom and right of their artwork.
        local _, rightInset, _, bottomInset = host:GetHitRectInsets()
        bottom, width = math.max(0, bottomInset), width - math.max(0, rightInset)
    end
    if panel.footerAnchor ~= anchor or panel.footerBottom ~= bottom then
        panel.footerAnchor, panel.footerBottom = anchor, bottom
        panel:ClearAllPoints()
        panel:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", left, bottom - 2)
    end
    Controls.LayoutInline(panel, width)
    layoutNativeBatch(panel, page)
end

local function attachNative(page, host, legacySelection)
    if not page then return end
    local show = visible(page) and not (FC.UI and visible(FC.UI.window))
    local panel = nativePanels[page]
    if InCombatLockdown and InCombatLockdown() then
        if panel then hideNative(panel) end
        return
    end
    if not panel then
        if not show then return end
        panel = Controls.CreateInline(page, function() return FC.Catalog.GetNativePrioritySelection(page, true) end)
        panel:SetFrameLevel(page:GetFrameLevel() + 4)
        local background = panel:CreateTexture(nil, "BACKGROUND")
        background:SetAllPoints()
        background:SetColorTexture(0.06, 0.045, 0.03, 0.92)
        nativePanels[page] = panel
        page:HookScript("OnShow", Controls.RefreshNative)
        page:HookScript("OnHide", Controls.RefreshNative)
        local function reflow()
            if visible(panel) then layoutNative(panel, page, host) end
        end
        host:HookScript("OnSizeChanged", reflow)
        if page ~= host and host.TabSystem then
            host.TabSystem:HookScript("OnShow", reflow)
            host.TabSystem:HookScript("OnHide", reflow)
        end
        if hooksecurefunc then
            if legacySelection and not selectionHooks[legacySelection] and type(_G[legacySelection]) == "function" then
                hooksecurefunc(legacySelection, Controls.RefreshNative)
                selectionHooks[legacySelection] = true
            elseif page ~= host then
                for _, method in ipairs({"SelectRecipe", "SetMinimized", "SetMaximized"}) do
                    if type(page[method]) == "function" then hooksecurefunc(page, method, Controls.RefreshNative) end
                end
            end
        end
    end
    if show then
        layoutNative(panel, page, host)
        if panel:IsShown() then Controls.RefreshInline(panel) else panel:Show() end
    else
        hideNative(panel)
    end
end

function Controls.RefreshNative()
    local frame = _G.ProfessionsFrame
    local page = frame and frame.CraftingPage
    for attachedPage, panel in pairs(nativePanels) do
        if attachedPage ~= page and attachedPage ~= _G.TradeSkillFrame and attachedPage ~= _G.CraftFrame then
            hideNative(panel)
        end
    end
    attachNative(page, frame)
    attachNative(_G.TradeSkillFrame, _G.TradeSkillFrame, "TradeSkillFrame_SetSelection")
    attachNative(_G.CraftFrame, _G.CraftFrame, "CraftFrame_SetSelection")
end

local events = CreateFrame("Frame")
for _, event in ipairs({"PLAYER_LOGIN", "ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE",
    "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "CRAFT_SHOW", "CRAFT_UPDATE",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"}) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, name)
    if event ~= "ADDON_LOADED" or name == addonName or name == "Blizzard_Professions" or name == "Blizzard_TradeSkillUI"
        or name == "Blizzard_CraftUI" then Controls.RefreshNative() end
end)

if FC.On then FC:On("CRAFTING_PREFERENCES_CHANGED", Controls.RefreshNative) end
