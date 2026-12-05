local FC = {}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
assert(loadfile("FluxCraft/Enchanting.lua"))("FluxLogistics", FC)
local Enchanting = FC.Enchanting

local function enchant(id, name, slot, reagents)
    return {id = id, name = name, outputKind = "enchant", learned = true,
        enchantSlots = {[slot] = true}, reagents = reagents}
end

local hands = enchant(1, "Gloves - Minor Haste", "INVTYPE_HAND", {{itemID = 10, quantity = 4}})
local chest = enchant(2, "Chest - Health", "INVTYPE_ROBE", {{itemID = 10, quantity = 3}})
local cheaper = enchant(3, "Gloves - Strength", "INVTYPE_HAND", {{itemID = 10, quantity = 2}})
local unknown = enchant(4, "Gloves - Spell Power", "INVTYPE_HAND")
local alternatives = enchant(5, "Gloves - Agility", "INVTYPE_HAND")
alternatives.reagentChoices = {{reagents = {{itemID = 20, quantity = 2}}}, {reagents = {{itemID = 10, quantity = 1}}}}
local unlearned = enchant(6, "Gloves - Mastery", "INVTYPE_HAND", {})
unlearned.learned = false
local scroll = enchant(7, "Vellum", "INVTYPE_HAND", {})
scroll.outputKind = "item"

local reads = {}
local function count(itemID)
    reads[itemID] = (reads[itemID] or 0) + 1
    return itemID == 10 and 2 or nil
end
local recipes = {hands, chest, cheaper, unknown, alternatives, unlearned, scroll}
local tradeGloves = {scope = "trade", equipLoc = "INVTYPE_HAND"}
local rows = Enchanting.BuildRows(recipes, tradeGloves, true, nil, count)
assert(#rows == 2 and rows[1].recipe == alternatives and rows[2].recipe == cheaper,
    "a glove in trade shows learned glove enchants covered by carried materials")
assert(rows[1].choice == alternatives.reagentChoices[2] and reads[10] == 1 and reads[20] == 1,
    "choose a covered tier and query each material once")
rows = Enchanting.BuildRows(recipes, tradeGloves, false, "haste", count)
assert(#rows == 1 and rows[1].recipe == hands and rows[1].stock[1].have == 2 and not rows[1].ready)
rows = Enchanting.BuildRows(recipes, {scope = "equipment", equipLoc = "INVTYPE_ROBE"}, false, nil, count)
assert(#rows == 1 and rows[1].recipe == chest, "a robe uses the chest category")
assert(#Enchanting.BuildRows(recipes, {scope = "trade"}, false, nil, count) == 0,
    "an unclassified target never guesses at slot matches")
assert(#Enchanting.BuildRows(recipes, nil, false, nil, count) == 5,
    "a missing target still lets players browse learned effects")

local frames = {}
local methods = {}
function methods:Show() self.visible = true end
function methods:Hide() self.visible = false end
function methods:IsVisible() return self.visible end
function methods:SetScript(event, callback) self.scripts[event] = callback end
function methods:SetText(value) self.text = value end
function methods:RegisterEvent() end
function methods:SetPoint() end
function methods:SetSize() end
CreateFrame = function(kind, _, parent)
    local frame = setmetatable({kind = kind, parent = parent, scripts = {}, visible = true}, {__index = methods})
    frames[#frames + 1] = frame
    return frame
end
TradeFrame = CreateFrame("Frame")
FC.enchantingTarget, FC.state = "forever", {ready = true}
FC.InventoryAdapter = {Count = count, GetStatus = function() return {reliable = true} end}
FC.Catalog = {GetOpenEnchantRecipes = function() return recipes end, ResolveLive = function(recipe) return recipe.id end}
local ownedRobe = {scope = "equipment", equipLoc = "INVTYPE_ROBE", name = "A robe"}
local carriedGloves = {scope = "bag", equipLoc = "INVTYPE_HAND", name = "Carried gloves"}
local liveTrade, applied, known
FC.Clients = {
    IsEnchantingOpen = function() return true end,
    CanOpenEnchanting = function() return true end,
    GetTradeEnchantTarget = function() return liveTrade end,
    GetEnchantTargets = function() return {ownedRobe, carriedGloves} end,
    Enchant = function(recipe, target, choice)
        assert(recipe == alternatives and choice == alternatives.reagentChoices[2])
        applied = target
        return true, nil, "native_target"
    end,
}
FC.Emit = function(_, event, value)
    assert(event == "ENCHANT_TARGET_CHANGED")
    known = value
end
assert(loadfile("FluxCraft/Enchanting.lua"))("FluxLogistics", FC)
Enchanting = FC.Enchanting
local events = frames[#frames]
local function event(name) events.scripts.OnEvent(events, name) end

local chooser = Enchanting.Targets(chest)
assert(#chooser == 1 and chooser[1] == ownedRobe, "the existing target chooser receives only compatible own gear")
local preview = assert(Enchanting.Preview(chest, ownedRobe))
assert(preview.tree.outputKind == "enchant" and preview.tree.recipeID == chest.id
    and preview.tree.name == chest.name and not preview.tree.itemID)
local material = assert(preview.tree.children[1])
assert(not preview.ready and material.itemID == 10 and material.source == "Missing"
    and material.allocated == 2 and material.required == 3 and material.materialCount == "2/3",
    "the normal graph receives usable material data even while stock is missing")
assert(not Enchanting.Preview(scroll, ownedRobe), "ordinary item plans remain in the shared crafting path")

liveTrade = tradeGloves
event("TRADE_TARGET_ITEM_CHANGED")
assert(known == tradeGloves and #frames == 2 and not applied,
    "Flowcraft gets a trade target update without creating a second window or casting")
local matches, target = Enchanting.TradeMatches()
assert(target == liveTrade and #matches == 4 and matches[1].recipe == alternatives
    and matches[1].ready and not matches[4].ready)
preview = assert(Enchanting.Preview(alternatives, liveTrade))
material = assert(preview.tree.children[1])
assert(preview.ready and material.source == "Owned" and material.materialCount == "2/1")
assert(not Enchanting.Apply(preview, ownedRobe) and not applied, "an unrelated slot cannot be enchanted")
local ok, message, phase = Enchanting.Apply(preview, liveTrade)
assert(ok and phase == "native_target" and applied == liveTrade
    and message == FC.L.enchanting.nativeTradeTarget)
liveTrade = nil
event("TRADE_CLOSED")
assert(not known and #Enchanting.TradeMatches() == 0, "closing trade withdraws its matches")

-- The native-only shortcut selects a built-in recipe. No auxiliary panel is created.
FC.enchantingTarget = "retail"
liveTrade = tradeGloves
local selected
ProfessionsFrame = {
    CraftingPage = {
        IsVisible = function() return true end,
        SelectRecipe = function(_, info) selected = info.recipeID end,
    },
}
C_TradeSkillUI = {GetRecipeInfo = function(id) return {recipeID = id, learned = true} end}
event("TRADE_TARGET_ITEM_CHANGED")
local shortcut = frames[#frames]
assert(#frames == 3 and shortcut.kind == "Button" and shortcut.parent == TradeFrame and shortcut.visible)
shortcut.scripts.OnClick(shortcut)
assert(selected == alternatives.id and applied == tradeGloves,
    "the native trade shortcut finds the first ready recipe and delegates to the native window")
liveTrade = nil
event("TRADE_CLOSED")
assert(not shortcut.visible and #frames == 3)

FC.enchantingTarget = "era"
alternatives.legacy, alternatives.legacyCraft = true, true
local chosen, selectedLegacy
CraftFrame_SetSelection = function(index) selectedLegacy = index end
MenuUtil = {CreateContextMenu = function(button, build)
    build(button, {CreateTitle = function() end, CreateButton = function(_, _, click)
        chosen = chosen or click
    end})
end}
liveTrade = tradeGloves
event("TRADE_TARGET_ITEM_CHANGED")
shortcut.scripts.OnClick(shortcut)
assert(chosen and not selectedLegacy)
liveTrade = {scope = "trade", equipLoc = "INVTYPE_HAND", key = "replacement-gloves"}
chosen()
assert(not selectedLegacy, "a trade changed while the native recipe menu was open")
chosen = nil
event("TRADE_TARGET_ITEM_CHANGED")
shortcut.scripts.OnClick(shortcut)
chosen()
assert(selectedLegacy == alternatives.id and #frames == 3,
    "Era uses its existing Craft selection through the same compact shortcut")

FC.enchantingTarget = "forever"
chest.recipeID, ownedRobe.guid, ownedRobe.key = chest.id, "robe-guid", "robe-slot"
local currentOwned = ownedRobe
FC.Clients.GetEnchantTargets = function() return {currentOwned, carriedGloves} end
FC.Clients.SameEnchantTarget = function(a, b) return a.key == b.key end
local transaction = {GetRecipeID = function() return chest.recipeID end, CreateCraftingReagentInfoTbl = function() return {} end}
local currentRecipeID, currentTransaction = chest.recipeID, transaction
local page = ProfessionsFrame.CraftingPage
page.SchematicForm = {
    GetRecipeInfo = function() return {recipeID = currentRecipeID, learned = true} end,
    GetTransaction = function() return currentTransaction end,
}
local owner = CreateFrame("Button")
local robeItem = {GetItemGUID = function() return "robe-guid" end}
local otherItem = {GetItemGUID = function() return "uncarried-or-unsupported" end}
local flyout, picked, isOpen = {}
ProfessionsFlyoutMixin = {Event = {ItemSelected = "ItemSelected"}}
function CreateProfessionsEnchantFlyout(activeTransaction)
    assert(activeTransaction == transaction, "use the matching native transaction")
    return {GetElements = function() return {items = {robeItem, otherItem}} end}
end
function flyout:GetBehavior() return self.behavior end
function flyout:RegisterCallback(name, callback, callbackOwner)
    assert(name == "ItemSelected" and callbackOwner == owner)
    self.select = callback
end
function IsProfessionsItemFlyoutOpen() return isOpen end
function CloseProfessionsItemFlyout() isOpen, flyout.behavior = false, nil end
function OpenProfessionsItemFlyout(anchor, parent, behavior)
    assert(anchor == owner and parent == page, "anchor the stock flyout without clipping it to the plan")
    local items = behavior:GetElements(true).items
    assert(#items == 1 and items[1] == robeItem, "list only recipe-compatible owned targets the addon can apply")
    flyout.behavior, isOpen = behavior, true
    return flyout
end
local function onPicked(value) picked = value end
local enchantPreview = assert(Enchanting.Preview(chest))
assert(Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked) and isOpen)
flyout.select(owner, flyout, {item = otherItem})
assert(not picked, "an unlisted native item cannot become the active target")
currentRecipeID = hands.id
flyout.select(owner, flyout, {item = robeItem})
assert(not picked, "an obsolete recipe selection cannot change the active target")
assert(not Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked), "do not open a mismatched transaction")
currentRecipeID = chest.id
currentOwned = {scope = "equipment", equipLoc = "INVTYPE_ROBE", guid = "replacement", key = "changed-slot"}
flyout.select(owner, flyout, {item = robeItem})
assert(not picked, "a moved or replaced target must be picked again")
currentOwned = ownedRobe
local select = flyout.select
flyout.select(owner, flyout, {item = robeItem})
assert(picked == ownedRobe and applied == tradeGloves, "the stock picker selects the exact target without applying")
CloseProfessionsItemFlyout()
picked = nil
assert(Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked) and isOpen)
select(owner, flyout, {item = robeItem})
assert(not picked, "a callback captured by an older flyout must stay inert")
assert(Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked) and not isOpen, "a second click closes the picker")
assert(Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked) and isOpen)
flyout.behavior = {}
Enchanting.CloseNativeTargetPicker()
assert(isOpen, "Flowcraft cleanup leaves another Blizzard picker open")
CloseProfessionsItemFlyout()
assert(Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked))
Enchanting.CloseNativeTargetPicker()
assert(not isOpen)
OpenProfessionsItemFlyout = function() isOpen = true end
assert(not Enchanting.OpenNativeTargetPicker(owner, enchantPreview, onPicked) and not isOpen,
    "a missing stock frame leaves the caller free to show the compatibility picker")
print("Enchanting inline plan, target filtering, trade matching and native shortcut fixtures passed")
