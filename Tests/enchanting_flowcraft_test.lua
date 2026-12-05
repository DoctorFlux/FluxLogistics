local chest = {scope = "equipment", equipLoc = "INVTYPE_CHEST", name = "Linen Vest", key = "vest"}
local gloves = {scope = "trade", equipLoc = "INVTYPE_HAND", name = "Linen Gloves", key = "gloves"}
local effectDescription = "Permanently enchant chest armor to increase the Health of the wearer by 5."
local trade
local applied
local fixture, flush, stock = dofile("Tests/ui_fixture.lua")("forever", nil, function(ns)
    assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", ns)
    local recipes = ns.Catalog.Snapshot().recipesById
    local function effect(id, name, slot, quantity)
        return {
            id = id, recipeID = id, name = name, professionId = 5, characterKey = ns.state.characterKey,
            learned = true, completeness = "complete", outputKind = "enchant", yield = 1, yieldMax = 1,
            enchantSlots = {[slot] = true}, reagents = {{itemID = 300, quantity = quantity}},
        }
    end
    recipes[44] = effect(44, "Enchant Chest - Health", "INVTYPE_CHEST", 4)
    recipes[44].description = effectDescription
    recipes[55] = effect(55, "Enchant Gloves - Strength", "INVTYPE_HAND", 2)
    ns.Catalog.GetOpenEnchantRecipes = function() return {recipes[44], recipes[55]} end
    ns.Clients.IsEnchantingOpen = function() return true end
    ns.Clients.GetTradeEnchantTarget = function() return trade end
    ns.Clients.GetEnchantTargets = function() return {chest} end
    ns.Clients.SameEnchantTarget = function(a, b) return a and b and a.key == b.key end
    ns.Clients.Enchant = function(recipe, target, _, job)
        applied = {recipe, target, job}
        return true, nil, target and "submitted" or "native_target"
    end
    assert(loadfile("FluxCraft/Enchanting.lua"))("FluxLogistics", ns)
end)

local ui = fixture.UI
local page = ProfessionsFrame.CraftingPage
local tooltip = {}
function tooltip:SetOwner(owner)
    self.owner, self.lines = owner, {}
end
function tooltip:IsOwned(owner) return self.owner == owner end
function tooltip:SetText(text) self.title = text end
function tooltip:AddLine(text, _, _, _, wrap)
    self.lines[#self.lines + 1] = {text = text, wrap = wrap}
end
function tooltip:SetItemByID(itemID) self.itemID = itemID end
function tooltip:Show() self.shown = true end
function tooltip:Hide() self.shown, self.owner = false, nil end
GameTooltip = tooltip

page.SchematicForm.selectedID = 44
ui.Refresh()
assert(ui.graph.root.recipeID == 44 and ui.graph.root.itemID == nil and #ui.graph.root.children == 1
    and ui.graph.root.children[1].materialCount == "3/4" and not ui.emptyPlan:IsShown(),
    "selecting a known enchant on the normal recipe list shows its graph even with missing materials")
local rootCard = ui.graph.cards[1]
assert(ui.graph.root.description == effectDescription and rootCard.description:IsShown()
    and rootCard.description:GetText() == effectDescription,
    "the real graph carries the recipe effect through the enchant preview and shows it on the card")
rootCard:Fire("OnEnter")
assert(tooltip.shown and tooltip.title == "Enchant Chest - Health")
local sawEffect
for _, line in ipairs(tooltip.lines) do
    if line.text == effectDescription then sawEffect = line.wrap == true end
end
assert(sawEffect, "hovering the enchant card shows the same effect text in a wrapped tooltip line")
rootCard:Fire("OnLeave")
assert(not tooltip.shown)
local reagentCard = ui.graph.cards[2]
reagentCard:Fire("OnEnter")
assert(tooltip.shown and tooltip.itemID == 300, "reagent cards still show an item tooltip")
for _, line in ipairs(tooltip.lines) do assert(line.text ~= effectDescription) end
reagentCard:Fire("OnLeave")
assert(ui.craftOne:GetText() == fixture.L.enchanting.apply and not ui.craftOne.enabled
    and ui.enchantTargetButton:IsShown() and ui.queuePlan:IsShown() and ui.queuePlan.enabled
    and not ui.craftAll:IsShown())
assert(ui.planCost:GetText():find("To Enchant", 1, true) and ui.preview.summary.fullValue == 4)
ui.enchantTargetButton:Fire("OnClick")
ui.menu.actions[1]:Fire("OnClick")
assert(ui.graph.root.targetLabel == "Equipped: Linen Vest" and not ui.craftOne.enabled)
stock[300] = 4
fixture:Emit("INVENTORY_CHANGED")
flush()
assert(ui.graph.root.children[1].materialCount == "4/4" and ui.craftOne.enabled)
ui.craftOne:Fire("OnClick")
assert(applied and applied[1].id == 44 and applied[2] == chest and #fixture.Queue.GetJobs() == 0,
    "the existing Create button applies the exact selected target without creating a fake item order")
flush()

local pick, closes = nil, 0
fixture.Enchanting.OpenNativeTargetPicker = function(owner, preview, onPick)
    assert(owner == ui.enchantTargetButton and preview.recipe.id == 44)
    pick = onPick
    return true
end
fixture.Enchanting.CloseNativeTargetPicker = function() closes = closes + 1 end
ui.enchantTargetButton:Fire("OnClick", "RightButton")
assert(closes == 1 and not ui.enchantTarget and ui.craftOne.enabled,
    "right click clears the preselected gear without disabling the native cursor action")
ui.craftOne:Fire("OnClick")
assert(applied and applied[1].id == 44 and not applied[2] and ui.enchantFeedback == fixture.L.enchanting.nativeChooseTarget)
flush()
ui.enchantTargetButton:Fire("OnClick", "LeftButton")
assert(pick and not ui.menu:IsShown(), "the target button delegates to the native item flyout")
pick(chest)
assert(ui.enchantTarget == chest and ui.craftOne.enabled and not ui.menu:IsShown(),
    "an item chosen in the native flyout updates the original Flowcraft controls without casting")
ui.enchantTargetButton:Fire("OnClick", "LeftButton")
page.SchematicForm.selectedID = 11
ui.Refresh()
assert(closes == 2 and not ui.enchantTargetButton:IsShown(), "changing recipes dismisses the owned native flyout")
pick(chest)
assert(not ui.enchantTarget and ui.graph.root.itemID == 100,
    "an obsolete native picker callback cannot write into another recipe")
page.SchematicForm.selectedID = 44
ui.Refresh()

trade = gloves
fixture:Emit("ENCHANT_TARGET_CHANGED", trade)
flush()
assert(ui.enchantTradeButton:IsShown())
ui.enchantTradeButton:Fire("OnClick")
assert(ui.menu.actions[1]:GetText():find("Enchant Gloves - Strength", 1, true)
    and not (ui.menu.actions[2] and ui.menu.actions[2]:IsShown()),
    "the trade shortcut uses a matching-recipe menu in the existing workbench")
ui.menu:Hide()
page.SchematicForm.selectedID = 55
ui.Refresh()
assert(ui.enchantTarget == gloves)
assert(not ui.graph.cards[1].description:IsShown(), "a recipe with no effect text hides the previous description")
ui.graph.cards[1]:Fire("OnEnter")
assert(tooltip.shown and tooltip.title == "Enchant Gloves - Strength")
for _, line in ipairs(tooltip.lines) do
    assert(line.text ~= effectDescription, "the reused tooltip does not retain another recipe's effect text")
end
ui.graph.cards[1]:Fire("OnLeave")
ui.enchantTargetButton:Fire("OnClick", "RightButton")
assert(not ui.enchantTarget and ui.craftOne.enabled and ui.enchantTradeButton:IsShown(),
    "clearing a trade target leaves it cleared and keeps the explicit trade shortcut")
trade = nil
page.SchematicForm.selectedID = 11
ui.Refresh()
assert(ui.graph.root.itemID == 100 and ui.craftOne:GetText() == fixture.L.craft and ui.queuePlan:IsShown()
    and not ui.enchantTargetButton:IsShown() and not ui.enchantTradeButton:IsShown(),
    "returning to an ordinary recipe restores crafting and leaves the same graph in place")
page.SchematicForm.selectedID = 44
ui.Refresh()
ui.quantity:SetText("2")
ui.OnQuantityChanged()
assert(ui.graph.root.applicationCount == 2 and ui.preview.summary.fullValue == 8
    and fixture.Pricing.OutputUnitCost(ui.preview.summary) == 4 and ui.planCost:GetText():find("To Enchant", 1, true))
ui.queuePlan:Fire("OnClick")
assert(ui.job and ui.job.outputKind == "enchant" and not ui.job.rootItemID
    and fixture.Queue.OutstandingOutput(ui.job) == 2 and ui.enchantTargetButton:IsShown())
assert(ui.job.tree.description == effectDescription, "the queued enchant retains the effect text in its saved plan")
local requirements = fixture.Queue.GetRequirements(ui.job)
assert(#requirements == 1 and requirements[1].itemID == 300 and requirements[1].quantity == 4,
    "the normal queue reserves carried materials and lists the shortage for repeated applications")
local first = ui.job
ui.queuePlan:Fire("OnClick")
assert(ui.job ~= first and not ui.enchant.ready, "the new copy does not hold any of the already reserved materials")
ui.selectedEnchantTarget = chest
ui.Refresh()
ui.process:Fire("OnClick")
assert(applied[3] == first and applied[2] == chest,
    "Process uses the ready order within the same grouped enchant even when the newest copy is short on materials")
flush()
applied = nil
assert(ui.ProcessEnchantOrder(first, {}) and applied and applied[2] == nil and applied[3] == first
    and ui.enchantTarget == chest and ui.enchantFeedback == fixture.L.enchanting.nativeChooseTarget,
    "a targetless pending reminder starts the cursor without applying to a retained target")
GameTooltip = nil
print("Enchant effects use the existing Flowcraft graph, target menu, trade suggestions, and Create action")
