local setupUI = dofile("Tests/ui_fixture.lua")

local frames = {}
local createFrame = CreateFrame
CreateFrame = function(kind, name, parent, template)
    local frame = createFrame(kind, name, parent, template)
    frame.name = name
    frame.GetName = function(self) return self.name end
    frame.GetNumPoints = function(self)
        local count = 0
        for _ in pairs(self.points) do count = count + 1 end
        return count
    end
    frame.GetPoint = function(self, index)
        for point, args in pairs(self.points) do
            index = index - 1
            if index == 0 then return point, (unpack or table.unpack)(args) end
        end
    end
    if name then _G[name] = frame end
    frames[#frames + 1] = frame
    return frame
end

hooksecurefunc = function(owner, name, callback)
    if type(owner) == "string" then owner, name, callback = _G, owner, name end
    local original = owner[name]
    owner[name] = function(...)
        original(...)
        callback(...)
    end
end

local actor = {key = "tailor", name = "Tailor"}
local ns = {target = "forever", enchantingTarget = "forever", state = {db = {}},
    NetworkInventory = {GetCurrentActor = function() return actor end},
    NetworkOrders = {GetScope = function(record) return record and "world" end}}
for _, module in ipairs({"Locale", "Catalog", "Network", "NetworkCrafting", "NetworkGrid", "NetworkCraftControls"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", ns)
end

local function findInline(parent)
    for _, frame in ipairs(frames) do
        if frame:GetParent() == parent and frame.getSelection then return frame end
    end
end

local function edit(field, value, event)
    field.input:SetText(value)
    field.input:Fire("OnTextChanged", true)
    if event then field.input:Fire(event) end
end

local function assertFooter(panel, host, tabs, leftInset, rightInset, bottomInset)
    local anchor = assert(panel.points.TOPLEFT)
    assert(anchor[1] == (tabs or host) and anchor[2] == "BOTTOMLEFT"
        and anchor[3] == (tabs and 0 or 12 + (leftInset or 0)) and anchor[4] == (bottomInset or 0) - 2,
        "preferences belong below the native window and its buttons")
    assert(panel:GetWidth() <= host:GetWidth() - (leftInset or 0) - (rightInset or 0),
        "the footer must fit within the visible window width")
end

local function assertInlineRows(panel, wrapped)
    local profession, recipe = panel.profession.input.points.TOPLEFT, panel.recipe.input.points.TOPLEFT
    local show, list = panel.visibility.points.TOPLEFT, panel.recipeVisibility.points.TOPLEFT
    assert(profession[2] + 1 == show[2] and recipe[2] + 1 == list[2],
        "each priority field shares a row with its toggle")
    if wrapped then
        assert(recipe[2] < profession[2] and recipe[1] < show[1], "the recipe controls must wrap to the next row")
    else
        local recipeLabel = panel.recipe.heading.points.TOPLEFT
        assert(recipe[2] == profession[2] and recipeLabel[1] > show[1] + 18 + panel.visibility.label:GetStringWidth(),
            "both pairs fit the wide row without putting the recipe label over Show crafting")
    end
    assert(show[1] >= profession[1] + panel.profession.input:GetWidth()
        and list[1] >= recipe[1] + panel.recipe.input:GetWidth(), "toggles must follow the input fields")
    assert(show[1] + 18 + panel.visibility.label:GetStringWidth() <= panel:GetWidth()
        and list[1] + 18 + panel.recipeVisibility.label:GetStringWidth() <= panel:GetWidth(),
        "toggle labels fit within the panel")
end

local crafting, controls = ns.NetworkCrafting, ns.NetworkCraftControls
local panel = CreateFrame("Frame", nil, UIParent)
local selection = {id = 91, name = "Robe"}
local options = controls.CreateInline(panel, function() return 197, selection, "Tailoring" end)
assert(options:IsShown() and options:GetParent() == panel and options.recipeID == 91)
assert(options.visibility:GetChecked() and options.recipeVisibility:IsShown() and not options.recipeVisibility:GetChecked())
options.recipeVisibility:SetChecked(true)
options.recipeVisibility:Fire("OnClick")
assert(crafting.IsRecipeVisible(197, 91) and not crafting.IsRecipeVisible(197, 92))
edit(options.profession, "20", "OnEditFocusLost")
edit(options.recipe, "35")
controls.RefreshInline(options)
assert(options.recipe.input:GetText() == "35", "a normal repopulation preserves active typing")
assert(crafting.GetPriority(actor.key, 197) == 20 and crafting.GetPriority(actor.key, 197, 91) == nil)
selection = {id = 92, name = "Cloak"}
controls.RefreshInline(options)
assert(crafting.GetPriority(actor.key, 197, 91) == 35 and crafting.GetPriority(actor.key, 197, 92) == nil,
    "switching recipes saves to the previous selection")
assert(options.recipe.input:GetText() == "" and not options.recipeVisibility:GetChecked())
edit(options.recipe, "1200", "OnEnterPressed")
assert(crafting.GetPriority(actor.key, 197, 92) == nil)
edit(options.recipe, "0", "OnEnterPressed")
assert(crafting.GetPriority(actor.key, 197, 92) == 0)
edit(options.recipe, "", "OnEnterPressed")
local value, effective = crafting.GetPriority(actor.key, 197, 92)
assert(value == nil and effective == 20)
options.visibility:SetChecked(false)
options.visibility:Fire("OnClick")
assert(not crafting.IsVisible())

ProfessionsFrame = CreateFrame("Frame", nil, UIParent)
local page = CreateFrame("Frame", nil, ProfessionsFrame)
ProfessionsFrame.CraftingPage = page
local list = CreateFrame("Frame", nil, page)
list:SetPoint("TOPLEFT", page, "TOPLEFT", 5, -72)
list:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 5, 5)
page.RecipeList = list
local form = CreateFrame("Frame", nil, page)
local selected = 92
form.GetRecipeInfo = function() return {recipeID = selected, name = "Cloak", learned = true} end
page.SchematicForm = form
local create = CreateFrame("Button", nil, page)
create:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -8, 6)
page.CreateButton = create
local tabs = CreateFrame("Frame", nil, ProfessionsFrame)
tabs:SetPoint("TOPLEFT", ProfessionsFrame, "BOTTOMLEFT", 11, 0)
tabs:Hide()
ProfessionsFrame.TabSystem = tabs
function page:SelectRecipe(id) selected = id end
function page:SetMinimized()
    list:Hide()
    form:ClearAllPoints()
    form:SetPoint("TOPLEFT", page, "TOPLEFT", 4, -72)
end
function page:SetMaximized()
    list:Show()
    form:ClearAllPoints()
    form:SetPoint("TOPLEFT", list, "TOPRIGHT", 2, 0)
end
local foreign
C_TradeSkillUI = {
    IsTradeSkillLinked = function() return foreign == true end,
    GetBaseProfessionInfo = function() return {professionID = 197, professionName = "Tailoring"} end,
    GetProfessionInfoByRecipeID = function() return {parentProfessionID = 197} end,
}
controls.RefreshNative()
local native = assert(findInline(page))
assert(native:IsShown() and native.recipeID == 92 and not native.visibility:GetChecked())
assertFooter(native, ProfessionsFrame)
assert(list.points.BOTTOMLEFT[4] == 5 and create.points.BOTTOMRIGHT[4] == 6,
    "the footer leaves the native recipe list and Create controls in place")
assertInlineRows(native, false)
tabs:Show()
assertFooter(native, ProfessionsFrame, tabs)
tabs:Hide()
assertFooter(native, ProfessionsFrame)
native.recipeVisibility:SetChecked(true)
native.recipeVisibility:Fire("OnClick")
assert(crafting.IsRecipeVisible(197, 92) and not crafting.IsVisible(), "opting in preserves the global visibility switch")
edit(native.recipe, "40")
page:SelectRecipe(93)
assert(native.recipeID == 93 and crafting.GetPriority(actor.key, 197, 92) == 40,
    "native selection changes refresh inline fields and commit to the old recipe")
local baseWidth, baseHeight = ProfessionsFrame:GetSize()
page:SetMinimized()
ProfessionsFrame:SetWidth(384)
assertFooter(native, ProfessionsFrame)
assertInlineRows(native, true)
assert(form.points.TOPLEFT[4] == -72 and ProfessionsFrame:GetHeight() == baseHeight
    and list.points.BOTTOMLEFT[4] == 5, "the minimized schematic keeps its native geometry")
page:SetMaximized()
ProfessionsFrame:SetWidth(baseWidth)
assertFooter(native, ProfessionsFrame)
assertInlineRows(native, false)
assert(list.points.BOTTOMLEFT[4] == 5 and form.points.TOPLEFT[1] == list
    and ProfessionsFrame:GetHeight() == baseHeight)
foreign = true
controls.RefreshNative()
assert(not native.recipe.input:IsShown() and not native.profession.input:IsShown() and not native.recipeVisibility:IsShown(),
    "a linked profession cannot edit the local character's recipe or profession")
foreign = nil
local inCombat = true
InCombatLockdown = function() return inCombat end
controls.RefreshNative()
assert(not native:IsShown() and list.points.BOTTOMLEFT[4] == 5, "a combat refresh leaves native anchors alone")
inCombat = false
controls.RefreshNative()
assert(native:IsShown())
ns.UI = {window = panel}
controls.RefreshNative()
assert(not native:IsShown() and list.points.BOTTOMLEFT[4] == 5, "Flowcraft owns the controls while its workbench is visible")
panel:Hide()
controls.RefreshNative()
assert(native:IsShown() and list.points.BOTTOMLEFT[4] == 5)
list:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 5, 23)
page:Hide()
assert(not native:IsShown() and list.points.BOTTOMLEFT[4] == 23, "stopping leaves another addon's replacement anchor intact")

ns.target, ns.enchantingTarget = "era", "era"
TradeSkillFrame = CreateFrame("Frame", nil, UIParent)
TradeSkillFrame:SetWidth(384)
TradeSkillFrame.GetHitRectInsets = function() return 0, 34, 0, 75 end
TradeSkillDetailScrollFrame = CreateFrame("Frame", nil, TradeSkillFrame)
TradeSkillDetailScrollFrame:SetHeight(176)
ns.Clients = {
    CurrentProfessionID = function() return 197 end,
    ListProfessions = function() return {{id = 197, name = "Tailoring"}} end,
}
GetTradeSkillLine = function() return "Tailoring" end
GetTradeSkillSelectionIndex = function() return 7 end
GetTradeSkillInfo = function(index) assert(index == 7); return "Linen Bag", "easy" end
GetTradeSkillRecipeLink = function() return "|Hspell:3755|h[Linen Bag]|h" end
GetTradeSkillItemLink = function() return "|Hitem:4238|h[Linen Bag]|h" end
GetTradeSkillNumMade = function() return 1, 1 end
GetTradeSkillNumReagents = function() return 1 end
GetTradeSkillReagentInfo = function() return "Linen", nil, 3 end
GetTradeSkillReagentItemLink = function() return "|Hitem:2589|h[Linen]|h" end
local legacyRequirementReads, legacyCooldownReads = 0, 0
GetTradeSkillTools = function()
    legacyRequirementReads = legacyRequirementReads + 1
    return "Fixture Loom", false
end
GetTradeSkillCooldown = function()
    legacyCooldownReads = legacyCooldownReads + 1
    return 40
end
controls.RefreshNative()
local legacy = assert(findInline(TradeSkillFrame))
assert(legacyRequirementReads == 0 and legacyCooldownReads == 0,
    "the native priority footer skips station and cooldown reads")
local _, planningRecipe = ns.Catalog.GetNativePrioritySelection(TradeSkillFrame)
assert(planningRecipe and planningRecipe.constraints and legacyRequirementReads > 0 and legacyCooldownReads > 0,
    "the full recipe owner can still read live constraints")
assertFooter(legacy, TradeSkillFrame, nil, 0, 34, 75)
assert(legacy.professionID == 197 and legacy.recipeID == "legacy:spell:3755" and TradeSkillDetailScrollFrame:GetHeight() == 176)
edit(legacy.recipe, "50", "OnEnterPressed")
assert(crafting.GetPriority(actor.key, 197, "legacy:spell:3755") == 50)
legacy.recipeVisibility:SetChecked(true)
legacy.recipeVisibility:Fire("OnClick")
assert(crafting.IsRecipeVisible(197, "legacy:spell:3755"))
TradeSkillFrame:Hide()
assert(not legacy:IsShown() and TradeSkillDetailScrollFrame:GetHeight() == 176 and not FluxLogisticsCraftOptions)

CraftFrame = CreateFrame("Frame", nil, UIParent)
CraftFrame:SetWidth(384)
CraftFrame.GetHitRectInsets = TradeSkillFrame.GetHitRectInsets
CraftDetailScrollFrame = CreateFrame("Frame", nil, CraftFrame)
CraftDetailScrollFrame:SetHeight(130)
GetCraftDisplaySkillLine = function() return "Enchanting" end
GetCraftSelectionIndex = function() return 1 end
GetCraftInfo = function() return "Enchant Chest - Minor Health", nil, "easy" end
GetCraftRecipeLink = function() return "|Hspell:7420|h[Enchant Chest - Minor Health]|h" end
GetCraftNumReagents = function() return 0 end
local focusReads = 0
GetCraftSpellFocus = function()
    focusReads = focusReads + 1
    return "Fixture Rod", true
end
controls.RefreshNative()
local enchant = assert(findInline(CraftFrame))
assert(focusReads == 0, "the native enchant priority footer skips the spell focus read")
local _, planningEnchant = ns.Catalog.GetNativePrioritySelection(CraftFrame)
assert(planningEnchant and planningEnchant.constraints and focusReads > 0,
    "the full enchant owner can still read the live focus")
assertFooter(enchant, CraftFrame, nil, 0, 34, 75)
assert(enchant.recipeID == "legacy:spell:7420" and enchant.recipe.input:IsShown())
assert(not enchant.recipeVisibility:IsShown() and CraftDetailScrollFrame:GetHeight() == 130,
    "legacy enchants retain priority without a list-recipe option or a shorter detail viewport")
CraftFrame:Hide()
assert(not enchant:IsShown())

local workbench, _, _, events = setupUI("forever", nil, function(fixture)
    fixture.NetworkInventory = ns.NetworkInventory
    fixture.NetworkOrders = ns.NetworkOrders
    fixture.Catalog.GetNativePrioritySelection = function() return 5, fixture.Catalog.Get(11) end
    for _, module in ipairs({"Locale", "NetworkCrafting", "NetworkCraftControls"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", fixture)
    end
end)
local ui = workbench.UI
local preferences = assert(ui.craftPreferences)
assert(preferences:IsVisible() and preferences.recipeID == 11)
local function assertWorkbenchSpacing()
    local preferencesTop = preferences.points.TOPLEFT[2]
    local planTop = ui.plan.points.TOPLEFT[2]
    assert(preferencesTop - preferences:GetHeight() > planTop, "the plan must start below the preference controls")
end
ui.plan:SetWidth(650)
local singleRowHeight = preferences:GetHeight()
assertInlineRows(preferences, false)
assertWorkbenchSpacing()
edit(preferences.recipe, "78")
ui.plan:SetWidth(304)
assert(preferences:GetHeight() > singleRowHeight, "a compact workbench wraps the controls")
assertInlineRows(preferences, true)
assertWorkbenchSpacing()
ui.plan:SetWidth(650)
assert(preferences:GetHeight() == singleRowHeight and preferences.recipe.input:GetText() == "78"
    and preferences.recipe.input.edited, "widening reuses the compact row and preserves the pending edit")
assertInlineRows(preferences, false)
assertWorkbenchSpacing()
preferences.recipe.input:Fire("OnEnterPressed")
assert(workbench.NetworkCrafting.GetPriority(actor.key, 5, 11) == 78)
local normalTop = preferences.points.TOPLEFT[2]
workbench.AuctionatorAdapter = {CanSearchList = function() return true end, IsAvailable = function() return false end}
FluxAuctionRestock = {ScanLogisticsBooks = function() end}
AuctionHouseFrame = CreateFrame("Frame", nil, UIParent)
events.AUCTION_HOUSE_SHOW:Fire("OnEvent", "AUCTION_HOUSE_SHOW")
ui.plan:SetWidth(250)
assert(preferences.points.TOPLEFT[2] < normalTop and preferences:GetHeight() > singleRowHeight,
    "preferences leave space for the auction controls when they wrap")
assertWorkbenchSpacing()
AuctionHouseFrame:Hide()
events.AUCTION_HOUSE_CLOSED:Fire("OnEvent", "AUCTION_HOUSE_CLOSED")
assert(preferences.points.TOPLEFT[2] == normalTop, "closing the auction restores preferences to the first free row")
assertWorkbenchSpacing()

print("Craft controls keep native viewports intact and respond to Flowcraft width while preserving edits")
