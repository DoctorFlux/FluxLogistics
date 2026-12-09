local readProfessionSurface, layeredSurface, layeredDock, actionChanged, action, clickedAction
local restockLayer = {
    SetProfessionSurfaceReader = function(reader) readProfessionSurface = reader end,
    RefreshProfessionLayer = function()
        if not readProfessionSurface then return end
        local surface, _, dock = readProfessionSurface()
        layeredSurface, layeredDock = surface, dock
    end,
    RegisterProfessionWindowListener = function(listener) actionChanged = listener end,
    GetProfessionWindowAction = function() return action end,
    ClickProfessionWindowAction = function(shown) clickedAction = shown end,
}
FluxAuctionRestock = {Followup = restockLayer}
local ns, flush = dofile("Tests/ui_fixture.lua")("classic")
local ui = ns.UI
assert(ui.classicDock:IsVisible() and ui.classicDock:GetParent() == TradeSkillFrame
    and TradeSkillFrame:IsShown() and TradeSkillFrame:GetAlpha() == 1)
assert(readProfessionSurface() == ui.window, "the HUD must layer above the workbench content")
assert(ui.graph.frame:IsVisible() and ui.window.parent == ui.classicDock)
assert(ui.craftOne:IsVisible() and ui.craftOne.enabled and ui.craftAll:IsVisible() and ui.craftAll.enabled)
assert(ui.queuePane:IsVisible() and ui.queueRows[1].caption:GetText() == ns.L.queueEmpty)
assert(ui.process:GetText() == ns.L.processShort, "Classic keeps its existing process action")
assert(ui.queueAll.points.BOTTOMLEFT[1] == ui.plan and ui.queuePlan.points.BOTTOMRIGHT[1] == ui.plan
    and ui.craftAll.points.BOTTOMLEFT[1] == ui.plan and ui.graphShoppingButton.points.BOTTOMRIGHT
    and ui.process.points.BOTTOMLEFT and ui.queueClear.points.LEFT[1] == ui.process
    and ui.recipeAuctionator.parent == ui.plan.parent,
    "craft controls, queue and shopping actions must share the compact footer")
assert(not ui.craftNext:IsShown())
action = {kind = "craft", name = "A queued item", canAct = true}
actionChanged()
assert(ui.craftNext:IsVisible() and ui.craftNext.points.BOTTOM[1] == ui.plan
    and ui.craftNext:GetText() == ns.L.craftNext and ui.craftNext.enabled)
ui.craftNext:Fire("OnClick")
assert(clickedAction == action and not ns.processed, "the bottom shared action uses the exact painted owner token")
action = {kind = "craft", name = "A queued item", nativeCraft = true, nativeCraftPrepared = 9, canAct = false}
actionChanged()
assert(ui.craftNext:GetText() == ns.L.useNativeCreate and not ui.craftNext.enabled)
clickedAction = nil
ui.craftNext:Fire("OnClick")
assert(not clickedAction, "prepared guidance cannot initiate native Create")
action = nil
actionChanged()
assert(not ui.craftNext:IsShown())
local previousFlux, attachedProxy, refreshedProxy = Flux
Flux = {SecureClickProxy = {
    Attach = function(button, options) assert(button == ui.craftNext); attachedProxy = options end,
    Refresh = function(button) assert(button == ui.craftNext); refreshedProxy = button end,
}}
action = {kind = "profession", name = "A tracked switch", canAct = true,
    profession = {}, logistics = {queueSwitch = true}}
actionChanged()
ui.craftNext:Fire("OnClick")
assert(not attachedProxy and clickedAction == action, "tracked switches keep the shared ordinary dispatch")
action = {kind = "profession", name = "A profession", canAct = true, profession = {spellID = 3949}}
actionChanged()
assert(attachedProxy and attachedProxy.spell() == 3949 and attachedProxy.enabled()
    and attachedProxy.clicks == "LeftButtonUp" and refreshedProxy == ui.craftNext)
action = nil
actionChanged()
assert(not attachedProxy.enabled() and attachedProxy.spell() == nil and not ui.craftNext:IsShown())
Flux = previousFlux
ui.ShowStock()
local overviewSurface, hasWorkbenchFooter = readProfessionSurface()
assert(overviewSurface == TradeSkillFrame and hasWorkbenchFooter == false,
    "the original profession window supplies a surface without claiming the hidden workbench's action")
ui.ShowWorkbench(true)

restockLayer.HasProfessionReminderDock = true
local _, _, emptyDock = readProfessionSurface()
local originalQueueBottom = ui.queuePane.points.BOTTOMLEFT[2]
assert(not emptyDock and not ui.professionReminderDock, "an empty reminder reserves no Flowcraft space")
action = {kind = "craft", name = "A queued item", canAct = true}
actionChanged()
local dockedSurface, _, reminderDock = readProfessionSurface()
assert(dockedSurface == ui.window and reminderDock and reminderDock == ui.professionReminderDock and reminderDock:IsVisible()
    and reminderDock.parent == ui.plan and reminderDock.points.BOTTOM[4] == originalQueueBottom
    and ui.queuePane.points.BOTTOMLEFT[2] == originalQueueBottom + reminderDock:GetHeight(),
    "the craft reminder sits wholly in the row between Flowcraft's queue and controls")
clickedAction = nil
ui.craftNext:Fire("OnClick")
assert(not ui.craftNext:IsVisible() and not clickedAction,
    "an owner with the reminder dock retires the older Flowcraft action")
action = {kind = "crafting", name = "A queued item", quantity = 2, canAct = false}
actionChanged()
local _, _, progressDock = readProfessionSurface()
assert(progressDock == reminderDock, "readonly crafting progress reuses the same dock row")
ui.ShowStock()
local dockOverview, _, hiddenDock = readProfessionSurface()
assert(dockOverview == TradeSkillFrame and not hiddenDock and not reminderDock:IsShown(),
    "leaving the workbench releases its reminder to the visible profession window")
ui.ShowWorkbench(true)
assert(layeredDock == reminderDock and layeredDock:IsVisible(), "the workbench restores the anchor before requesting a layer refresh")
action = nil
actionChanged()
assert(not reminderDock:IsShown() and ui.queuePane.points.BOTTOMLEFT[2] == originalQueueBottom,
    "retiring the reminder gives its row back to the queue")
restockLayer.HasProfessionReminderDock = nil

ui.craftOne:Fire("OnClick")
assert(ns.directCraft[1] == ui.selectedRecipeId and ns.directCraft[2] == false and ns.directCraft[3] == 1)
ui.quantityUp:Fire("OnClick", "LeftButton")
ui.craftOne:Fire("OnClick")
assert(ui.quantity:GetText() == "2" and ns.directCraft[3] == 2, "Craft must use the entered quantity")
ui.craftAll:Fire("OnClick")
assert(ns.directCraft[1] == ui.selectedRecipeId and ns.directCraft[2] == true and ns.directCraft[3] == nil)
ui.quantityDown:Fire("OnClick", "RightButton")
assert(ui.quantity:GetText() == "1", "quantity adjustment must clamp at one")
ui.quantityLast:Fire("OnClick", "LeftButton")
assert(ui.quantity:GetText() == "11")
ui.quantityFirst:Fire("OnClick", "LeftButton")
assert(ui.quantity:GetText() == "1")
for _, width in ipairs({270, 340}) do
    ui.plan:Fire("OnSizeChanged", width, 400)
    assert(ui.quantityUp:IsShown() and ui.quantity.points.LEFT[1] == ui.quantityType)
    assert(ui.craftOne:GetWidth() * 2 + ui.quantityUp.parent:GetWidth() < width)
end
flush()
local graph = ui.graph
assert(graph.frame.clips == true)
assert(#graph.layout == 3 and graph.layout[3].parent == graph.layout[2])
local oldSelection, oldView = ui.selectedRecipeId, graph.position
graph:Zoom(0.12)
local oldZoom = graph.position.zoom
graph:Toggle(graph.layout[2].path)
assert(#graph.layout == 2)
ns:Emit("INVENTORY_CHANGED")
flush()
assert(ui.selectedRecipeId == oldSelection and graph.position == oldView and graph.position.zoom == oldZoom)
assert(#graph.layout == 2, "fold state lost in bag refresh")

local mooncloth = ui.recipeRows[2]
assert(mooncloth.record.recipe.id == 33)
assert(mooncloth.favorite and mooncloth.favorite.favorite == false)
mooncloth.favorite:Fire("OnClick", "LeftButton")
assert(ui.saved.recipeMeta["33"].favorite and mooncloth.favorite.favorite and ui.selectedRecipeId == oldSelection)
mooncloth:Fire("OnClick", "RightButton")
ui.menu.actions[2]:Fire("OnClick")
ui.menu.editor:SetText("  Cooldowns  ")
ui.menu.editor:Fire("OnEnterPressed")
assert(ui.saved.recipeMeta["33"].group == "Cooldowns")
mooncloth:Fire("OnClick", "RightButton")
ui.menu.actions[3]:Fire("OnClick")
ui.menu.editor:SetText("Weekly material")
ui.menu.editor:Fire("OnEnterPressed")
assert(ui.saved.recipeMeta["33"].note == "Weekly material" and ui.saved.recipeMeta[tostring(oldSelection)] == nil)
local recipeFilters = ui.saved.perProfession[tostring(ui.professionID)]
local function chooseRecipeFilter(caption)
    ui.recipeFilter:Fire("OnClick")
    for _, action in ipairs(ui.menu.actions) do
        if action:IsShown() and action:GetText() == caption then action:Fire("OnClick"); return end
    end
    error("Missing recipe filter " .. caption)
end
chooseRecipeFilter("Cooldowns")
assert(recipeFilters.group == "Cooldowns" and ui.recipeRows[1].record.recipe.id == 33)
chooseRecipeFilter(ns.L.allGroups)
ui.search:SetText("weekly material")
ui.search:Fire("OnTextChanged", true)
flush()
assert(ui.recipeRows[1].record.recipe.id == 33 and not ui.recipeRows[2]:IsShown())
ui.search:SetText("")
ui.search:Fire("OnTextChanged", true)
flush()
chooseRecipeFilter(ns.L.favorites)
assert(recipeFilters.filter == "favorites" and ui.recipeRows[1].record.recipe.id == 33)
ui.recipeRows[1].favorite:Fire("OnClick", "LeftButton")
assert(not ui.saved.recipeMeta["33"].favorite and not ui.recipeRows[1]:IsShown())
for _, oldFilter in ipairs({"fromBags", "best", "sell"}) do
    recipeFilters.filter, recipeFilters.scroll = oldFilter, 4
    ui.Refresh()
    assert(recipeFilters.filter == "all" and recipeFilters.scroll == 0,
        "retired Classic filters reset to All recipes")
end

ui.queuePlan:Fire("OnClick")
flush()
local job = ui.job
assert(job and #job.tasks == 2 and ui.graph.frame:IsVisible() and ui.queuePane:IsVisible(),
    "queueing should show the accepted graph and queue together")
assert(#ns.Queue.GetJobs() == 1)
do
    local progress = ui.queueRows[1].progress
    local logicalStep = progress:GetText()
    local final = job.tasks[2]
    local expected = function(quantity)
        return ns.L.queueStepPosition:format(2, 2,
            ns.L.queueNextStep:format(quantity, ns.Catalog.Get(final.recipeId).name))
    end
    local function publish(quantity, revision)
        action = {kind = "craft", canAct = true, logistics = {jobId = job.id,
            planRevision = revision, taskId = final.taskId, quantity = quantity}}
        actionChanged()
    end
    restockLayer.HasProfessionReminderDock = true
    publish(4, job.planRevision)
    assert(progress:GetText() == expected(4), "the queue line shows the recipe and casts Pending will start")
    publish(7, job.planRevision)
    assert(progress:GetText() == expected(7), "a changed batch updates the row while the same dock stays visible")
    publish(8, "stale revision")
    assert(progress:GetText() == logicalStep, "an action from an older plan cannot replace this queue step")
    restockLayer.HasProfessionReminderDock, action = nil, nil
    actionChanged()
end
local acceptedObjective, acceptedRevision = job.summary.objectiveKey, job.planRevision
ui.estimate:Fire("OnClick", "RightButton")
ui.menu.actions[2]:Fire("OnClick")
assert(ns.Logistics.GetSettings().objective == "cash" and ui.job == job
    and job.summary.objectiveKey == acceptedObjective and job.planRevision == acceptedRevision,
    "changing the pricing objective must preserve the accepted job and its estimates")
ui.estimate:Fire("OnClick", "RightButton")
ui.menu.actions[1]:Fire("OnClick")
ui.queuePlan:Fire("OnClick")
assert(#ns.Queue.GetJobs() == 1, "double-click queued duplicate")
assert(ui.queuePane.parent == ui.plan and ui.plan.parent.parent == ui.window)
ui.process:Fire("OnClick")
assert(ns.processed and ns.processed[1] == job and ns.processed[2] == job.tasks[1],
    "processing the selected job must start its prerequisite")
do
    local original, previousStep = ns.Execution.ProcessClick, ui.step
    for _, blocker in ipairs({ns.L.clients.noCapacity, ns.L.clients.unknownCapacity, ns.L.noReadyCraft}) do
        local attempts = 0
        ui.step = job.tasks[1]
        ns.Execution.ProcessClick = function(owner, task)
            attempts = attempts + 1
            assert(owner == job, "bag-space fallback must stay on the selected order")
            if attempts == 1 then
                assert(task == job.tasks[1], "Process first tries the selected step")
                return false, blocker
            end
            assert(not task, "the queue can choose another step that fits")
            return true, ns.L.execRequested
        end
        ui.process:Fire("OnClick")
        assert(attempts == 2 and ui.message == ns.L.execRequested)
    end
    ns.Execution.ProcessClick, ui.step = original, previousStep
end
ui.queueToggle:Fire("OnClick")
assert(not ui.queuePane:IsVisible() and ui.graph.frame:IsVisible() and ui.process:IsVisible() and ui.process.enabled)
ui.process:Fire("OnClick")
assert(not ui.queuePane:IsVisible() and ns.processed[1] == job,
    "Process runs the queue without opening or replacing any part of the main view")

local supplyArgs = {itemID = 100, quantity = 9, intent = "supply", choices = {[100] = {source = "Buy"}}}
local supply = assert(ns.Queue.Accept(ns.Logistics.Preview(supplyArgs), function()
    return ns.Logistics.Preview(supplyArgs)
end))
ui.job, ui.requirement = supply, ns.Queue.GetRequirements(supply)[1]
local mail, purchases, ready, mailVerified = 4, {}, false, true
ns.Logistics.GetAuctionNeed = function(entry)
    assert(entry.job == supply)
    return {remaining = entry.quantity, pendingMail = mail, pendingIncoming = mail,
        toBuy = mailVerified and entry.quantity - mail or nil,
        mailKnown = mailVerified, mailUsable = mailVerified, ready = ready, maxUnitPrice = 100, maxTotalPrice = 900,
        quote = ready and {quantity = 3, totalCopper = 240} or nil}
end
ns.Logistics.BuyAuction = function(entry, quantity)
    purchases[#purchases + 1] = {entry = entry, quantity = quantity}
    return true, "Fixture purchase"
end
ns.Logistics.PrepareAuction = function() return true, "searching" end
FluxAuctionRestock = {PrepareLogistics = function() end, ExecuteLogistics = function() end, Followup = restockLayer}
AuctionFrame = CreateFrame("Frame", nil, UIParent)
ui.RenderQueue()
ui.process:Fire("OnClick")
local pane = ui.auctionShopping
assert(pane:IsVisible() and pane.entries[1].quantity == 5 and pane.entries[1].incoming == 4 and ui.graph.frame:IsVisible())
assert(pane.anchorSide == "below" and pane.points.TOPLEFT[1] == AuctionFrame
    and pane.points.TOPLEFT[2] == "BOTTOMLEFT" and pane.points.TOPLEFT[4] <= -30,
    "the combined layout leaves room for the native auction tabs")
AuctionFrame.top = 695
ns:Emit("INVENTORY_CHANGED")
assert(pane.anchorSide == "right" and pane.points.TOPLEFT[2] == "TOPRIGHT",
    "a low auction window repositions the panel beside it without losing the selection")
AuctionFrame.top = nil
ns:Emit("INVENTORY_CHANGED")
assert(pane.anchorSide == "below" and pane.entry.job == supply)
assert(pane.rows[1].action:GetText() == ns.L.shoppingFindOffer)
ready = true
ns:Emit("ACQUISITION_CHANGED", "auctionState", ui.requirement)
pane.rows[1].action:Fire("OnClick")
assert(#purchases == 1 and purchases[1].quantity == 5 and purchases[1].entry.job == supply)

AuctionFrame:Hide()
ui.ShowStock()
assert(not ui.classicDock:IsShown() and TradeSkillFrame:IsShown() and TradeSkillFrame:GetAlpha() == 1)
ui.ShowWorkbench(true)
assert(ui.classicDock:IsVisible() and layeredSurface == ui.window)
TradeSkillFrame:Hide()
assert(not ui.classicDock:IsVisible())
assert(not readProfessionSurface() and not layeredSurface, "the closed workbench must release the higher HUD layer")
local auctionOwner = CreateFrame("Frame", nil, UIParent)
AuctionFrame = auctionOwner
ready = false
local selected = {itemID = 100, jobId = supply.id, id = 1, planRevision = supply.planRevision}
assert(not ui.OpenAuctionShopping(auctionOwner, {itemID = 100, jobId = supply.id, id = 1, planRevision = -1}))
assert(ui.OpenAuctionShopping(auctionOwner, selected))
local shopping = ui.auctionShopping
assert(shopping:IsVisible() and shopping.parent == UIParent and shopping.anchor == auctionOwner
    and not ui.classicDock:IsVisible())
assert(shopping.entries[1].quantity == 5 and shopping.rows[1].action:GetText() == ns.L.shoppingFindOffer)
ready = true
ns:Emit("ACQUISITION_CHANGED", "auctionState", ui.requirement)
assert(shopping.status:GetText():find("3 for", 1, true))
assert(shopping.rows[1].action:GetText() == ns.L.shoppingBuyQuantity:format(3))
shopping.rows[1].action:Fire("OnClick")
assert(#purchases == 2 and purchases[2].quantity == 5)
mail = 7
ns:Emit("INVENTORY_CHANGED")
assert(shopping.entries[1].quantity == 2, "mail updates must reduce the remainder")
mail, mailVerified = 9, false
ns:Emit("INVENTORY_CHANGED", {mail = true})
assert(shopping.entries[1].incoming == 9 and shopping.entries[1].quantity == 0
    and not shopping.rows[1].action.enabled and shopping.status:GetText() == ns.L.shoppingCollectMail,
    "a qualified complete delivery is visible and blocks redundant buying while full mailbox verification is pending")
auctionOwner:Hide()
assert(not shopping:IsShown())
FluxAuctionRestock = nil

local skillRecipe = {difficulty = "optimal", canSkillUp = false}
assert(not ns.RecipeList.SkillUpRank(skillRecipe), "skill-up displays require observed eligibility")
skillRecipe.canSkillUp = true
assert(ns.RecipeList.SkillUpRank(skillRecipe) == 1, "skill-up displays use the observed Classic difficulty")
print("Classic workbench, graph state and persistent queue fixtures passed")

do
    local skin = ns.ClassicWorkbenchSkin
    local white = {1, 1, 1, 1}
    local function sameColor(actual, expected)
        return actual and expected and actual[1] == expected[1] and actual[2] == expected[2]
            and actual[3] == expected[3] and actual[4] == expected[4]
    end
    local function watchShade(parent, sublevel, mode)
        local createTexture = parent.CreateTexture
        local shade = {}
        function parent:CreateTexture(name, layer, template, level)
            local texture = createTexture(self, name, layer, template, level)
            if layer ~= "BACKGROUND" or level ~= sublevel then return texture end
            function texture:SetColorTexture(...)
                shade.source, shade.color = nil, {...}
            end
            function texture:SetTexture(source, ...)
                if type(source) == "string" then shade.source, shade.color = source:lower(), nil
                else self:SetColorTexture(source, ...) end
            end
            if mode ~= "unavailable" then
                function texture:SetGradient(direction, low, high)
                    shade.gradient = {direction = direction, low = low, high = high,
                        neutral = shade.source == "interface\\buttons\\white8x8" or sameColor(shade.color, white)}
                    if mode == "throws" then error("fixture cannot apply a gradient") end
                end
            end
            return texture
        end
        return shade
    end
    local function sample(mode)
        local dock, graph = CreateFrame("Frame", nil, UIParent), CreateFrame("Frame", nil, UIParent)
        local headerShade, graphShade = watchShade(dock, 2, mode), watchShade(graph, 3, mode)
        skin.Attach(dock)
        skin.StyleGraph(graph)
        return {headerShade, graphShade}
    end
    local previousCreateColor = CreateColor
    CreateColor = function(...) return {...} end
    local shading, unavailable, rejected = sample("supported"), sample("unavailable"), sample("throws")
    CreateColor = previousCreateColor
    for index, name in ipairs({"header", "graph"}) do
        local gradient, fallback = shading[index].gradient, unavailable[index].color
        assert(gradient and gradient.direction == "VERTICAL" and gradient.neutral
            and gradient.low[4] == 1 and gradient.high[4] == 1 and not sameColor(gradient.low, gradient.high),
            "Classic " .. name .. " shades a neutral white source with two opaque colors")
        assert(fallback and fallback[4] == 1 and not sameColor(fallback, white) and not unavailable[index].gradient
            and rejected[index].gradient and sameColor(rejected[index].color, fallback),
            "Classic " .. name .. " keeps the same solid shading when the gradient API is absent or rejects the call")
    end
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue = fixture.UI, fixture.Queue
    stock[200] = 10
    local function carriedPlan()
        return fixture.Logistics.Preview({recipeId = 11, directMaximum = 5, bagsOnly = true})
    end
    fixture.Execution.CraftSelected = function()
        local job = assert(queue.Accept(carriedPlan(), carriedPlan))
        return true, "Created first batch", job
    end
    workbench.queueToggle:Fire("OnClick")
    assert(not workbench.queuePane:IsShown())
    workbench.craftAll:Fire("OnClick")
    assert(workbench.job == queue.GetJobs()[1] and workbench.queuePane:IsShown()
        and workbench.queueRows[1].line.job == workbench.job,
        "Create All selects its saved job and opens the compact queue in place")
    local job, task = workbench.job, workbench.job.tasks[1]
    local header = workbench.queueRows[1]
    assert(header.caption:GetText():match("^5× "))
    assert(queue.Begin(job, task, {beforeOutput = 0, batch = 5}))
    fixture.Execution.GetActiveCast = function(selectedJob, selectedTask)
        assert(selectedJob == job and selectedTask == task)
        return {startTimeMs = 1000, endTimeMs = 46000}
    end
    fixture:Emit("CRAFT_CAST_CHANGED")
    assert(header.progress:GetText():find("(45.0s)", 1, true), "the order shows its measured cast duration")
    fixture.Execution.GetActiveCast = function() return nil, true end
    fixture:Emit("CRAFT_CAST_CHANGED")
    assert(header.caption:GetText():match("^5× ") and header.progress:GetText():find("Verifying", 1, true),
        "a cast without a receipt keeps its remaining count visible")
    fixture.Execution.GetActiveCast = nil
    queue.CraftEvent(job, task, 1, 1)
    assert(not queue.Reconcile(job, task, 1))
    assert(task.completedExecutions == 0 and queue.OutstandingOutput(job) == 5 and header.caption:GetText():match("^4× ")
        and header.progress:IsVisible() and header.progress:GetText():find("1/1  Crafting 4", 1, true)
        and header.icon:IsShown(),
        "a verified carried result updates the visible count while the batch is still active")
    header:Fire("OnClick", "LeftButton")
    assert(not header.detail and header.remove:IsShown() and not workbench.menu:IsShown()
        and not (workbench.queueRows[2] and workbench.queueRows[2]:IsShown())
        and header:GetHeight() == 20)
    queue.MarkUncertain(job, task)
    assert(header.caption:GetText():match("^4× ") and header.message:find("Stopped at 4", 1, true)
        and header.caption:GetText():find(fixture.L.uncertain, 1, true),
        "the one-line interrupted order keeps its observed output and exposes the stopped step")
    assert(queue.ReconcilePartial(job, task) and header.caption:GetText():match("^4× ")
        and header.message:find("Next 4", 1, true),
        "settling the partial batch keeps the remaining count and shows the next step")
    assert(queue.Begin(job, task, {beforeOutput = 1, batch = 4}))
    queue.CraftEvent(job, task, 4, 4)
    assert(queue.Reconcile(job, task, 5) and header.caption:GetText() == fixture.L.queueEmpty
        and not header.progress:IsShown() and not header.icon:IsShown() and workbench.graph.outputAmount == "0",
        "the final verified result removes the order and leaves no outstanding graph output")
end

do
    local fixture, settle, stock = dofile("Tests/ui_fixture.lua")("anniversary")
    local work, queue = fixture.UI, fixture.Queue
    local recipe = fixture.Catalog.Get(11)
    recipe.yield, recipe.yieldMax, recipe.reagents = 2, 2, {{itemID = 300, quantity = 1}}
    recipe.name = "Spellcloth"
    local function preview()
        return fixture.Logistics.Preview({recipeId = recipe.id, quantity = 3, bagsOnly = true})
    end
    fixture.Execution.CraftSelected = function()
        local job = assert(queue.Accept(preview(), preview))
        return true, "Accepted the fixture order", job
    end
    work.craftAll:Fire("OnClick")
    settle()
    local job = assert(work.job)
    local task = assert(job.tasks[1])
    assert(job.summary.requested == 3 and job.summary.output == 4 and task.executions == 2 and task.yield == 2)
    assert(queue.Begin(job, task, {beforeOutput = 0, batch = 1}))
    queue.CraftEvent(job, task, 1, 2)
    stock[recipe.outputItemID], stock[300] = 2, 2
    assert(queue.Reconcile(job, task, 2) and task.completedExecutions == 1)
    settle()
    local _, remaining, iconAmount = work.QueueTooltipOutput({job = job})
    assert(queue.VisibleOutstandingOutput(job) == 1 and iconAmount == "2"
        and remaining == fixture.L.queueRemainingOneCraftOutput:format("2"))
    assert(work.graph.cards[1].count:GetText() == iconAmount,
        "The Workbench and queue tooltip both show the two items from the remaining craft when the order only needs one")
end

do
    local fixture, settle = dofile("Tests/ui_fixture.lua")("anniversary")
    local work, catalog = fixture.UI, fixture.Catalog
    assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", fixture)
    local recipe = catalog.Get(11)
    recipe.legacy, recipe.legacySpellID, recipe.name = true, 17556, "Major Healing Potion"
    recipe.outputItemID, recipe.yield, recipe.yieldMin, recipe.yieldMax = 13446, 1, 1, 1
    recipe.outputProfile = {source = "mastery", masterySpellID = 28675, masteryActive = true, bonusKnown = true,
        bonusPossible = true, outputMin = 1, outputMax = 1}
    local active, foreign, reads, observed = true, false, 0, 3
    local oldSelection, oldTooltip = GetTradeSkillSelectionIndex, GameTooltip
    GetTradeSkillSelectionIndex = function() return 1 end
    catalog.MatchLegacyLive = function(candidate, index) return active and candidate == recipe and index == 1 end
    catalog.IsForeignSession = function() return foreign end
    fixture.Clients.ReadClassicTradeSkillAvailability = function() return 1 end
    catalog.GetLastCraftOutput = function(id, itemID)
        assert(id == recipe.id and itemID == recipe.outputItemID)
        reads = reads + 1
        return {quantity = observed}
    end
    local tip = {SetOwner = function(self, owner) self.owner, self.lines = owner, {} end, SetItemByID = function() end,
        IsOwned = function(self, owner) return self.owner == owner end, Hide = function(self) self.owner = nil end,
        SetHyperlink = function() end, AddLine = function(self, line) self.lines[#self.lines + 1] = line end,
        Show = function() end}
    GameTooltip = tip
    work.ShowNative()
    work.selectedRecipeId, work.nativeRecipeId = recipe.id, recipe.id
    settle()
    work.RenderClassicDetails()
    local pane = work.classicDetails
    pane.output:Fire("OnEnter")
    local text = table.concat(tip.lines, "\n")
    local quantity = fixture.L.classicOutputPerCraft .. "  1+"
    assert(pane:IsVisible() and pane.yield:GetText() == quantity and text:find(quantity, 1, true)
        and text:find(fixture.CraftOutput.SpecializationText(recipe.outputProfile), 1, true)
        and text:find(fixture.L.craftOutputLastCraft:format(3), 1, true),
        "The themed Native Details shows the exact potion's known extra output, mastery and observed yield")
    observed = 4
    fixture:Emit("CATALOG_CHANGED")
    settle()
    text = table.concat(tip.lines, "\n")
    assert(text:find(fixture.L.craftOutputLastCraft:format(4), 1, true)
        and not text:find(fixture.L.craftOutputLastCraft:format(3), 1, true),
        "A newly corroborated result refreshes the held native item tooltip")
    local prior = reads
    active = false
    work.RenderClassicDetails()
    pane.output:Fire("OnEnter")
    assert(#tip.lines == 0 and reads == prior, "A stale row cannot read the previous recipe's mastery or receipt")
    active, foreign = true, true
    work.RenderClassicDetails()
    pane.output:Fire("OnEnter")
    assert(#tip.lines == 0 and reads == prior, "The themed item hover does not read personal yield for a foreign source")
    GetTradeSkillSelectionIndex, GameTooltip = oldSelection, oldTooltip
end

do
    local setup = dofile("Tests/ui_fixture.lua")
    local function directChoiceWithStock(ownedNominal, createAll, acceptNominal)
        local fixture, _, stock = setup("forever", {}, function(ns)
            local recipe = ns.Catalog.Get(11)
            local nominal = {{itemID = 8100, quantity = 1, slotIndex = 1}}
            local alternate = {{itemID = 8101, quantity = 1, slotIndex = 1}}
            recipe.reagents = nominal
            recipe.reagentChoices = {{reagents = nominal}, {reagents = alternate}}
            ns.MarketAdapter.QuoteItems = function()
                return {[8100] = 1, [8101] = 20, [100] = 100}
            end
        end)
        local workbench, queue = fixture.UI, fixture.Queue
        stock[8100], stock[8101] = ownedNominal, 3
        if not createAll then workbench.quantity:SetText("2") end
        workbench.Refresh()
        assert(workbench.preview.tasks[1].reagentChoice.reagents[1].itemID == 8100,
            "the economic preview prefers the cheap auction reagent even if it must be bought")
        local prior
        if acceptNominal then
            workbench.queuePlan:Fire("OnClick")
            prior = assert(workbench.job)
            assert(prior.reservations["8100"] == 1)
        end

        assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", fixture)
        fixture.Clients.Resolve = function(task)
            return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
        end
        local submitted
        fixture.Clients.Craft = function(task, _, count, beforeClick)
            assert(beforeClick(count))
            submitted = {count = count, itemID = task.reagentChoice.reagents[1].itemID}
            return true, nil, count
        end
        local button = createAll and workbench.craftAll or workbench.craftOne
        button:Fire("OnClick")
        local job = assert(workbench.job)
        local itemID = prior and 8100 or 8101
        local count = prior and 1 or createAll and 3 or 2
        assert(submitted and submitted.itemID == itemID and submitted.count == count
            and job.tasks[1].executions == count and job.reservations[tostring(itemID)] == count
            and #job.requirements == 0, "Create uses eligible carried materials for the requested count")
        assert(not prior or prior ~= job and prior.reservations["8100"] == 1
            and queue.Reserved()["8100"] == 2 and not queue.Reserved()["8101"],
            "an accepted plan pins its exact reagent and does not spend that job's reservation")
    end
    directChoiceWithStock(0, true)
    directChoiceWithStock(1, true)
    directChoiceWithStock(1, false)
    directChoiceWithStock(2, true, true)
end

do
    local fixture, _, stock, events = dofile("Tests/ui_fixture.lua")("forever", {}, function(ns)
        ns.Catalog.Get(11).reagents = {{itemID = 6100, quantity = 2}}
        ns.MarketAdapter.QuoteItems = function() return {[6100] = 50, [100] = 200} end
    end)
    local workbench, queue = fixture.UI, fixture.Queue
    stock[6100] = 6
    local function reserve()
        return fixture.Logistics.Preview({recipeId = 11, directMaximum = 1, bagsOnly = true})
    end
    local other = assert(queue.Accept(reserve(), reserve))
    assert(other.reservations["6100"] == 2)

    assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", fixture)
    fixture.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
    end
    local casts = {}
    fixture.Clients.Craft = function(task, _, count, beforeClick)
        local job = queue.GetJobs()[2]
        assert(task == job.tasks[1] and queue.CanProcess(job, task, count)
            and not queue.CanProcess(job, task, count + 1) and beforeClick(count))
        casts[#casts + 1] = count
        stock[6100], stock[100] = stock[6100] - 2 * count, (stock[100] or 0) + count
        events.TRADE_SKILL_CRAFT_BEGIN:Fire("OnEvent", "TRADE_SKILL_CRAFT_BEGIN", task.recipeId)
        events.TRADE_SKILL_ITEM_CRAFTED_RESULT:Fire("OnEvent", "TRADE_SKILL_ITEM_CRAFTED_RESULT",
            {itemID = 100, quantity = count, operationID = #casts})
        return true, nil, count
    end

    workbench.quantity:SetText("5")
    workbench.craftOne:Fire("OnClick")
    local first = assert(workbench.job)
    assert(first == queue.GetJobs()[2] and first.summary.requested == 5 and first.tasks[1].executions == 5
        and first.tasks[1].completedExecutions == 2 and first.tasks[1].remainingExecutions == 3 and casts[1] == 2
        and first.requirements[1].remaining == 6 and other.reservations["6100"] == 2 and stock[6100] == 2,
        "Create starts its own carried prefix and keeps the whole entered order with exact sourcing quantities")

    workbench.craftOne:Fire("OnClick")
    local second = assert(workbench.job)
    assert(second == queue.GetJobs()[3] and second.tasks[1].remainingExecutions == 5 and #casts == 1
        and second.requirements[1].remaining == 10 and queue.CanGroup(first, second),
        "Create accepts a compatible full order with zero free materials and does not craft someone else's stock")

    fixture.Execution.InventoryChanged({reliable = true}, {regions = {bags = true}})
    stock[6100] = stock[6100] + 6
    fixture.Execution.InventoryChanged({reliable = true}, {regions = {bags = true}})
    assert(first.requirements[1].remaining == 0 and second.requirements[1].remaining == 10 and #casts == 1,
        "arrival credits the oldest order once and never starts a craft in the background")
    assert(fixture.Execution.ProcessNext(first) and first.status == "complete"
        and first.tasks[1].completedExecutions == 5 and casts[2] == 3
        and second.tasks[1].remainingExecutions == 5 and stock[6100] == 2 and other.reservations["6100"] == 2,
        "Process creates the exact remaining batch from the newly acquired stock")
end

do
    local nextFixture = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue = nextFixture.UI, nextFixture.Queue
    workbench.queuePlan:Fire("OnClick")
    local finished = assert(workbench.job)
    local function nextPreview() return nextFixture.Logistics.Preview({recipeId = 22, quantity = 2}) end
    local nextJob = assert(queue.Accept(nextPreview(), nextPreview))
    while finished.status ~= "complete" do
        local job, task = queue.NextTask(nil, finished)
        assert(job == finished and task)
        local batch = task.remainingExecutions
        assert(queue.Begin(finished, task, {beforeOutput = 0, batch = batch}))
        queue.CraftEvent(finished, task, batch, batch * task.yield)
        assert(queue.Reconcile(finished, task, batch * task.yield))
    end
    assert(workbench.job == finished and workbench.process.enabled)
    workbench.process:Fire("OnClick")
    assert(nextFixture.processed and nextFixture.processed[1] == nextJob and workbench.job == finished,
        "Process should advance another job while leaving the completed one selected for inspection")
    local function buyPreview()
        return nextFixture.Logistics.Preview({itemID = 100, quantity = 2, intent = "supply", choices = {[100] = {source = "Buy"}}})
    end
    local cancelled = assert(queue.Accept(buyPreview(), buyPreview))
    workbench.job, workbench.requirement = cancelled, assert(queue.GetRequirements(cancelled)[1])
    assert(queue.Cancel(cancelled.id))
    nextFixture.processed = nil
    workbench.process:Fire("OnClick")
    assert(not workbench.requirement and nextFixture.processed and nextFixture.processed[1] == nextJob,
        "a cancelled acquisition must release the selected Process action")

    local reordered = assert(queue.Accept(buyPreview(), buyPreview))
    workbench.job = reordered
    assert(queue.Move(reordered.id, -1))
    assert(queue.GetJobs()[2] == reordered and reordered.status == "queued")
    assert(queue.Move(reordered.id, 1))
    assert(queue.GetJobs()[2] == nextJob and reordered.status == "queued")
    workbench.RenderQueue()
    for _, row in ipairs(workbench.queueRows) do
        if row.line and row.line.job == reordered then row.remove:Fire("OnClick"); break end
    end
    assert(reordered.status == "cancelled" and queue.GetJob(reordered.id) == reordered,
        "removing a row releases its pending work and keeps its journal")

    local pending = assert(queue.Accept(buyPreview(), buyPreview))
    local task = nextJob.tasks[1]
    assert(queue.Begin(nextJob, task, {beforeOutput = 0, batch = 1}))
    for _, row in ipairs(workbench.queueRows) do
        if row.line and row.line.job == nextJob then
            assert(row.remove:IsShown() and row.remove.enabled)
            row.remove:Fire("OnClick")
            break
        end
    end
    assert(queue.IsClearing(nextJob) and task.status == "in_flight" and pending.status == "queued",
        "the running row's X keeps the issued craft tracked and leaves unrelated jobs available")
    workbench.queueClear:Fire("OnClick")
    assert(queue.IsClearing(nextJob) and pending.status == "cancelled"
        and workbench.queueRows[1].caption:GetText() == nextFixture.L.queueEmpty,
        "Clear hides pending work immediately while preserving the submitted native result")
    queue.CraftEvent(nextJob, task, 1, task.yield)
    assert(queue.Reconcile(nextJob, task, task.yield))
    assert(task.completedExecutions == 1 and not queue.IsClearing(nextJob))
    local latest = assert(queue.Accept(buyPreview(), buyPreview))
    workbench.queueClear:Fire("OnClick")
    assert(finished.status == "complete" and nextJob.status == "complete" and pending.status == "cancelled"
        and latest.status == "cancelled" and #queue.GetJobs() == 6 and not workbench.menu:IsShown(),
        "one click clears pending work and preserves the queue history")
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue = fixture.UI, fixture.Queue
    local recipe = fixture.Catalog.Get(11)
    recipe.name, recipe.professionName = "Green Silk Pack", "Tailoring"
    stock[300] = 20
    workbench.Refresh()
    workbench.queuePlan:Fire("OnClick")
    local first = assert(workbench.job)
    workbench.quantityUp:Fire("OnClick", "LeftButton")
    workbench.quantityDown:Fire("OnClick", "LeftButton")
    workbench.queuePlan:Fire("OnClick")
    local second = assert(workbench.job)
    local firstRow = workbench.queueRows[1]
    assert(first ~= second and #queue.GetJobs() == 2 and firstRow.caption:GetText() == "2× Green Silk Pack (Tailoring)"
        and not (workbench.queueRows[2] and workbench.queueRows[2]:IsShown()) and firstRow.icon:IsShown(),
        "compatible Green Silk Pack orders share one icon row with the summed output")
    assert(firstRow.message:find(fixture.Catalog.Get(second.tasks[1].recipeId).name, 1, true),
        "the row tooltip includes its actual next producer recipe")
    workbench.job = nil
    workbench.RenderQueue()
    firstRow:Fire("OnClick", "LeftButton")
    assert(not workbench.menu:IsShown())
    workbench.process:Fire("OnClick")
    assert(fixture.processed[1] == first and fixture.processed[2] == first.tasks[1],
        "a selected row processes its exact job")

    local function complete(job, task)
        local count = task.remainingExecutions
        assert(queue.Begin(job, task, {beforeOutput = 0, batch = count}))
        queue.CraftEvent(job, task, count, count * task.yield)
        assert(queue.Reconcile(job, task, count * task.yield))
    end
    complete(first, first.tasks[1])
    assert(first.tasks[1].status == "complete" and firstRow.caption:GetText():match("^2× ")
        and not firstRow.message:find(fixture.Catalog.Get(first.tasks[1].recipeId).name, 1, true),
        "completion updates the next-step text on the same single job row")

    for _, task in ipairs(second.tasks) do complete(second, task) end
    assert(second.status == "complete" and workbench.job == first and firstRow.caption:GetText():match("^1× "),
        "settlement removes one lot from the visible total and retains the active group selection")
    local function differentPlan()
        return fixture.Logistics.Preview({recipeId = 11, quantity = 2, choices = {[200] = {source = "Buy"}}})
    end
    local different = assert(queue.Accept(differentPlan(), differentPlan))
    local headers = {}
    for _, row in ipairs(workbench.queueRows) do
        if row.line then headers[#headers + 1] = row.line end
    end
    assert(#headers == 2 and headers[2].job == different and workbench.queueRows[2].caption:GetText():match("^2× "),
        "a different source choice stays in a separate row for the same recipe")
    complete(first, first.tasks[2])
    assert(first.status == "complete" and firstRow.line.job == different and not workbench.queueRows[2]:IsShown()
        and queue.GetJob(first.id) == first and queue.GetJob(second.id) == second,
        "completed lots disappear from the active rows while their journals remain available")
end

do
    local fixture, flush, stock = dofile("Tests/ui_fixture.lua")("forever")
    local workbench, queue = fixture.UI, fixture.Queue
    local alternate = fixture.Catalog.Get(33)
    alternate.constraints = nil
    stock[200], stock[300] = 20, 20
    local function accept(recipeID)
        local function preview() return fixture.Logistics.Preview({recipeId = recipeID, quantity = 2}) end
        return assert(queue.Accept(preview(), preview))
    end
    local first, second = accept(11), accept(33)
    local stopped = first.tasks[1]
    assert(queue.Begin(first, stopped, {batch = 1, beforeOutput = 0}))
    queue.MarkUncertain(first, stopped)
    assert(stopped.status == "uncertain")
    flush()
    local row = workbench.queueRows[2]
    row:Fire("OnClick", "LeftButton")
    row:Fire("OnClick", "LeftButton")
    assert(workbench.job == second and row.selected:IsShown() and row.progress:IsVisible()
        and row.progress:GetText():find("1/1  Next", 1, true), "the selected queue row keeps its exact job selected")
    fixture.Execution.ReconcileUncertain = function() error("another order must not take the selected action") end
    workbench.process:Fire("OnClick")
    assert(fixture.processed[1] == second and fixture.processed[2] == second.tasks[1] and stopped.status == "uncertain",
        "an unrelated interrupted row must not redirect Process")
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue, catalog = fixture.UI, fixture.Queue, fixture.Catalog.Snapshot()
    stock[300], stock[301] = 20, 20
    fixture.MarketAdapter.QuoteItems = function() return {[200] = 90, [300] = 1, [301] = 1} end
    local function accept(quantity)
        local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = quantity}) end
        return assert(queue.Accept(preview(), preview))
    end
    local first = accept(1)
    stock[200] = 4
    local carried = accept(2)
    assert(queue.Move(carried.id, -1) and queue.GetOpenJobs()[1] == carried)
    workbench.job = carried
    catalog.recipesById[22].constraints = {cooldownUntil = 1000}
    catalog.recipesById[23] = {id = 23, outputItemID = 200, professionId = 6, yield = 2,
        completeness = "complete", learned = true, characterKey = fixture.state.characterKey,
        reagents = {{itemID = 301, quantity = 1}}}
    catalog.byOutput[200][2] = 23
    local alternate = accept(3)
    assert(first.tasks[1].recipeId == 22 and #carried.tasks == 1 and alternate.tasks[1].recipeId == 23)
    assert(queue.CanGroup(carried, first) and queue.CanGroup(carried, alternate) and not queue.CanGroup(first, alternate))
    assert(workbench.queueRows[1].caption:GetText():match("^3× ") and workbench.queueRows[1].line.job == carried
        and workbench.queueRows[2].line.job == alternate,
        "a carried representative cannot join two orders with conflicting producer assignments")
    stock[200] = 20
    local eitherGroup = accept(1)
    local firstGroup, secondGroup = workbench.queueRows[1].line, workbench.queueRows[2].line
    assert(queue.CanGroup(eitherGroup, first) and queue.CanGroup(eitherGroup, alternate)
        and firstGroup.jobs[1] == carried and firstGroup.jobs[2] == first and firstGroup.jobs[3] == eitherGroup
        and #secondGroup.jobs == 1 and secondGroup.job == alternate,
        "an order compatible with both groups joins the first one in queue order")
    assert(queue.Cancel(eitherGroup.id) and queue.Cancel(first.id))
    assert(first.status == "cancelled" and carried.status == "queued" and alternate.status == "queued"
        and workbench.queueRows[1].line.job == carried,
        "the selected order can be cancelled without cancelling another accepted lot")
    assert(queue.SetPaused(alternate.id, true))
    local compatible = accept(4)
    assert(queue.CanGroup(carried, compatible) and workbench.queueRows[1].caption:GetText():match("^6× "))
    workbench.queueRows[1].remove:Fire("OnClick")
    assert(carried.status == "cancelled" and compatible.status == "cancelled" and alternate.status == "paused",
        "the grouped row X cancels exactly the compatible orders in that row")
end

do
    local fixture, flush, stock = dofile("Tests/ui_fixture.lua")("forever")
    local workbench, queue = fixture.UI, fixture.Queue
    ProfessionsFrame:Hide()
    flush()
    stock[200] = 500
    local jobs = {}
    local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = 1}) end
    for index = 1, 64 do
        jobs[index] = assert(queue.Accept(preview(), preview))
    end
    ProfessionsFrame:Show()
    flush()
    assert(workbench.window:IsVisible())
    workbench.job = jobs[32]

    local separatePlan, calls = queue.RequiresSeparateCraftPlan, 0
    queue.RequiresSeparateCraftPlan = function(job)
        calls = calls + 1
        return separatePlan(job)
    end
    workbench.RenderQueue()
    queue.RequiresSeparateCraftPlan = separatePlan
    local line = workbench.queueRows[1].line
    assert(calls <= 2 * (#jobs - 1), "painting a compatible queue compares each added order once")
    assert(line.job == jobs[32] and #line.jobs == #jobs and line.count == #jobs,
        "one display group keeps the selected job and every independent order")
    for index, job in ipairs(line.jobs) do
        assert(job == jobs[index] and queue.GetJob(job.id) == job and job.status == "queued")
    end
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue = fixture.UI, fixture.Queue
    stock[200], stock[300] = 500, 500
    local catalog = fixture.Catalog.Snapshot()
    local jobs = {}
    for quantity = 1, 10 do
        local recipeID, itemID = 400 + quantity, 500 + quantity
        local recipe = {}
        for key, value in pairs(fixture.Catalog.Get(11)) do recipe[key] = value end
        recipe.id, recipe.recipeID, recipe.outputItemID = recipeID, recipeID, itemID
        catalog.recipesById[recipeID], catalog.byOutput[itemID] = recipe, {recipeID}
        local function preview() return fixture.Logistics.Preview({recipeId = recipeID, quantity = quantity}) end
        jobs[quantity] = assert(queue.Accept(preview(), preview))
    end
    workbench.queueRows[1]:Fire("OnClick", "LeftButton")
    workbench.plan:SetHeight(255)
    assert(workbench.queueLater:IsShown() and workbench.queueRows[1].line.job == jobs[1])
    workbench.queueLater:Fire("OnClick")
    assert(workbench.queueOffset == 1 and workbench.queueRows[1].line.job == jobs[2], "overflow scrolls fixed single rows")
    workbench.plan:SetHeight(620)
    assert(not workbench.queueLater:IsShown() and workbench.queueOffset == 0
        and workbench.queueRows[10].line.job == jobs[10] and workbench.queueRows[10].icon:IsShown(),
        "a tall workbench shows more than six jobs and clamps the previous scroll offset")
    local expandedGraph = workbench.graph.frame:GetHeight()
    local expandedCards = #workbench.graph.layout
    workbench.graph:Toggle(workbench.graph.layout[1].path)
    assert(expandedCards > 1 and #workbench.graph.layout == expandedCards
        and workbench.graph.frame:GetHeight() == expandedGraph and workbench.queueRows[10]:IsVisible(),
        "toggling the output does not hide materials or resize the queue")
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("forever")
    local workbench = fixture.UI
    local recipe = fixture.Catalog.Get(11)
    local inexpensive = {reagents = {{itemID = 300, quantity = 1, slotIndex = 1}}}
    local stocked = {reagents = {{itemID = 301, quantity = 1, slotIndex = 1}}}
    recipe.reagents, recipe.reagentChoices = inexpensive.reagents, {inexpensive, stocked}
    stock[300], stock[301] = 1, 8
    fixture.MarketAdapter.QuoteItems = function()
        return {[100] = {unitPrice = 100, unit = "item", provider = "Auctionator"}, [300] = 1, [301] = 10}
    end
    fixture.Clients.Resolve = function(task)
        assert(task.recipeId == 11)
        return {maxExecutions = 10}
    end
    assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", fixture)
    workbench.Refresh()
    local entered = workbench.quantity:GetText()
    assert(workbench.queueAll.enabled and workbench.preview.tasks[1].reagentChoice.reagents[1].itemID == 300,
        "the ordinary preview should keep the cheapest eligible material choice")
    workbench.queueAll:Fire("OnClick")
    assert(workbench.job.tasks[1].executions == 8 and workbench.job.tasks[1].reagentChoice.reagents[1].itemID == 301
        and workbench.quantity:GetText() == entered and workbench.job.status == "queued" and workbench.queuePane:IsVisible(),
        "Queue All must seal the largest eligible batch without changing the entered amount or crafting")
end

local function menuEntry(label, invoke)
    local entry = {label = label, invoke = invoke, children = {}}
    function entry:CreateButton(text, callback)
        local child = menuEntry(text, callback)
        self.children[#self.children + 1] = child
        return child
    end
    function entry:CreateDivider() self:CreateButton("divider") end
    function entry:SetEnabled(value) self.enabled = value end
    return entry
end

local function treeNode(info, collapsed)
    return {collapsed = collapsed, GetData = function() return {recipeInfo = info} end}
end

local base = {recipeID = 440, learned = true}
local highest = {recipeID = 44, learned = true}
local first = treeNode({recipeID = 11, learned = true})
local upgrade = treeNode(base, true)
local provider, generate, selected, scrolled
local function tree(nodes)
    local result = {EnumerateEntireRange = function() return ipairs(nodes) end}
    function result:FindElementDataByPredicate(predicate, excludeCollapsed)
        assert(excludeCollapsed == false)
        for _, node in ipairs(nodes) do if predicate(node) then return node end end
    end
    return result
end
local onMenuOpen, usesNativeFilters = nil, 0
local function withNativeFilter(fixture)
    local callbacks = {}
    generate = function(owner, root)
        for _, callback in ipairs(callbacks.MENU_PROFESSIONS_FILTER or {}) do callback(owner, root) end
    end
    Menu = {ModifyMenu = function(tag, callback)
        callbacks[tag] = callbacks[tag] or {}
        callbacks[tag][#callbacks[tag] + 1] = callback
    end}
    TreeDataProviderConstants = {IncludeCollapsed = false}
    Enum = {TradeskillRelativeDifficulty = {Optimal = 7, Medium = 4, Easy = 1}}
    Professions = {GetHighestLearnedRecipe = function(info) return info == base and highest or info end}
    local snapshot = fixture.Catalog.Snapshot()
    snapshot.recipesById[11].difficulty, snapshot.recipesById[11].canSkillUp = Enum.TradeskillRelativeDifficulty.Easy, true
    snapshot.recipesById[44] = {id = 44, recipeID = 44, professionId = 5, outputItemID = 444, outputKind = "item",
        characterKey = fixture.state.characterKey, learned = true, completeness = "complete", yield = 2,
        difficulty = Enum.TradeskillRelativeDifficulty.Optimal, canSkillUp = true,
        name = "Silk bolts", reagents = {{itemID = 300, quantity = 2}}}
    snapshot.byOutput[444] = {44}
    fixture.MarketAdapter.QuoteItems = function()
        return {[444] = {unitPrice = 100, unit = "item", provider = "Auctionator"}, [300] = 20}
    end
    local page = ProfessionsFrame.CraftingPage
    provider = tree({first, upgrade, treeNode({recipeID = 11, learned = true, favoritesInstance = true}),
        treeNode({recipeID = 33, learned = false}), treeNode({recipeID = 33, learned = true, isRecraft = true})})
    local list = page.RecipeList
    list.ScrollBox = {GetDataProvider = function() return provider end,
        ScrollToElementData = function(_, node) scrolled, node.collapsed = node, false end}
    page.OnRecipeSelected = function(self, info, source)
        assert(source == list)
        selected = info
        self.SchematicForm.selectedID = Professions.GetHighestLearnedRecipe(info).recipeID
    end
    local dropdown = CreateFrame("Frame", nil, list)
    list.FilterDropdown = dropdown
    function dropdown:RegisterCallback(event, callback)
        assert(event == "OnMenuOpen")
        onMenuOpen = callback
    end
    function dropdown:IsMenuOpen() return false end
    function dropdown:GenerateMenu()
        local root = menuEntry()
        root:CreateButton("Native filter", function() usesNativeFilters = usesNativeFilters + 1 end)
        generate(self, root)
        self.root = root
    end
end

local forever, _, _, foreverEvents = dofile("Tests/ui_fixture.lua")("forever", nil, withNativeFilter)
local craftingPage = ProfessionsFrame.CraftingPage
local recipeList = craftingPage.RecipeList
local dropdown = recipeList.FilterDropdown
local foreign = menuEntry()
generate({}, foreign)
assert(#foreign.children == 0, "another page's Filter menu must remain native")
assert(not forever.UI.listPane and not forever.UI.filter and not onMenuOpen, "Flowcraft uses the native filters directly")
dropdown:GenerateMenu()
local children = dropdown.root.children
assert(#children == 1 and children[1].label == "Native filter", "only built-in filters appear with Flowcraft open")
children[1].invoke()
assert(usesNativeFilters == 1)
local recipe = forever.Catalog.Get(44)
local info = assert(forever.UI.RevealNativeRecipeRow(craftingPage, recipe))
craftingPage:OnRecipeSelected(info, recipeList)
assert(selected == base and scrolled == upgrade and not upgrade.collapsed,
    "queued craft navigation can reach the native base row for a learned upgrade outside the visible list")
foreverEvents["Professions.RecipeSelected"](craftingPage, upgrade)
assert(forever.UI.selectedRecipeId == 44, "the flowchart must follow the highest learned selection")

provider = tree({first})
assert(not forever.UI.RevealNativeRecipeRow(craftingPage, recipe), "navigation honors the native filtered tree")
forever.UI.ShowNative()
dropdown:GenerateMenu()
assert(#dropdown.root.children == 1, "Native UI mode also uses the built-in filters")
print("Forever native filters and recipe navigation fixtures passed")

do
    local fixture, settle, _, nativeEvents = dofile("Tests/ui_fixture.lua")("forever")
    local work = fixture.UI
    local page = ProfessionsFrame.CraftingPage
    local fallback = fixture.Catalog.Get(33)
    fallback.completeness, fallback.constraints = "partial", nil
    fallback.yield, fallback.yieldMax = 2, 5
    fallback.blocker = fixture.L.catalog.nativeOnly
    work.ShowWorkbench(true)
    page.SchematicForm.selectedID = fallback.recipeID
    nativeEvents["Professions.RecipeSelected"](page)
    settle()
    local label = fixture.L.classicOutputPerCraft .. " " .. fixture.L.recipeYieldRange:format(2, 5)
    assert(work.window:IsVisible() and work.selectedRecipeId == fallback.id and not work.graph.root
        and work.emptyPlan:GetText():find(label, 1, true) and not work.queuePlan.enabled and not work.craftOne.enabled,
        "Forever shows the verified output of an exact native-only recipe without enabling queue or crafting")
    fallback.characterKey = "another-crafter"
    work.Refresh()
    assert(not work.emptyPlan:GetText():find(label, 1, true), "A missing plan cannot display another crafter's yield")
    fallback.characterKey = fixture.state.characterKey
    fixture.Clients.CurrentProfessionID = function() return 6 end
    work.Refresh()
    assert(not work.emptyPlan:GetText():find(label, 1, true), "A ready exact stock result still requires the owning native profession")
end

do
    local fixture, settle, stock, events = dofile("Tests/ui_fixture.lua")("forever")
    local work = fixture.UI
    local root, producer = fixture.Catalog.Get(11), fixture.Catalog.Get(22)
    producer.professionId = root.professionId
    stock[300] = 10
    local function preview() return fixture.Logistics.Preview({recipeId = root.id, quantity = 2}) end
    local order = assert(fixture.Queue.Accept(preview(), preview))
    local step = assert(order.tasks[1])
    assert(#order.tasks == 2 and step.recipeId == producer.id)

    local page = ProfessionsFrame.CraftingPage
    page.SchematicForm.selectedID = 33
    events["Professions.RecipeSelected"](page)
    settle()
    assert(work.selectedRecipeId == 33 and not work.job, "start with an unrelated recipe open")
    work.plan:SetHeight(200)

    local previousTradeSkill = C_TradeSkillUI
    local rootInfo = {recipeID = root.id, learned = true}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) if id == root.id then return rootInfo end end,
        GetRemainingRecasts = function() return 0 end,
    }
    local selections = 0
    page.SelectRecipe = function(_, info)
        assert(info == rootInfo, "keep the final recipe selected in this profession")
        selections = selections + 1
        page.SchematicForm.selectedID = info.recipeID
        events["Professions.RecipeSelected"](page)
    end
    fixture.Clients.SwitchProfession = function() error("a same-profession prerequisite needs no switch") end
    fixture.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
    end
    fixture.Clients.CanDispatchQueuedCraft = function() return true end
    local dispatches, taskPath = 0, "100/1-200"
    fixture.Clients.DispatchQueuedCraft = function(task, live, count, beforeClick)
        dispatches = dispatches + 1
        assert(task == step and live.recipeID == producer.id and count == step.executions)
        assert(work.job == order and work.step == step and work.nodePath == taskPath and work.graph.selected == taskPath
            and work.selectedRecipeId == root.id and page.SchematicForm.selectedID == root.id,
            "the pending craft opens its job and focuses the prerequisite card before dispatch")
        local graph, entry = work.graph, work.graph.layout[2]
        local top = graph.y + entry.y * graph.zoom
        assert(graph.y < 0 and top >= 0 and top + entry.height * graph.zoom <= graph.frame:GetHeight() + 0.001,
            "focus scrolls the active craft card into the shortened graph viewport")
        assert(beforeClick(count))
        return true
    end
    assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", fixture)
    local ok, feedback, accepted, phase = fixture.Execution.ProcessClick(order, step, true)
    assert(ok and accepted == order and phase == "dispatched", feedback)
    settle()
    assert(dispatches == 1 and selections == 1 and work.job == order and work.step == step and work.nodePath == taskPath
        and work.graph.selected == taskPath and work.selectedRecipeId == root.id
        and page.SchematicForm.selectedID == root.id and step.status == "in_flight",
        "the running prerequisite stays focused while the list shows the order's final recipe")
    C_TradeSkillUI = previousTradeSkill
end

do
    local fixture, _, stock = dofile("Tests/ui_fixture.lua")("forever")
    local work = fixture.UI
    stock[300] = 10
    local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = 2}) end
    local order = assert(fixture.Queue.Accept(preview(), preview))
    local step = assert(order.tasks[1])
    assert(order.rootRecipeId == 11 and step.recipeId == 22 and step.professionId == 6)
    local page = ProfessionsFrame.CraftingPage
    local current, presses = 5, 0
    fixture.Clients.CurrentProfessionID = function() return current end
    fixture.Execution.ProcessClick = function(job, task)
        assert(job == nil and task == nil, "browsing a recipe must leave Process free to find another profession")
        presses = presses + 1
        return false, fixture.L.execSwitch:format("Other"), order, "profession_switch", step
    end
    work.job = nil
    work.process:Fire("OnClick")
    assert(presses == 1 and work.job == order and page.SchematicForm.selectedID == 11)

    current = 6
    local previousTradeSkill = C_TradeSkillUI
    local otherRecipe = {recipeID = step.recipeId, learned = true}
    local finalRecipe = {recipeID = order.rootRecipeId, learned = true}
    C_TradeSkillUI = {GetRecipeInfo = function(id)
        if id == otherRecipe.recipeID then return otherRecipe end
        if id == finalRecipe.recipeID then return finalRecipe end
    end}
    page.SelectRecipe = function(_, info, skipList)
        assert(info == (current == 6 and otherRecipe or finalRecipe) and skipList == true,
            "open the exact native recipe without changing its list filter")
        page.SchematicForm.selectedID = info.recipeID
    end
    fixture:Emit("PROFESSION_CHANGED")
    fixture:Emit("PROFESSION_SWITCH_READY", order, step)
    assert(work.job == order and work.step == step and work.selectedRecipeId == order.rootRecipeId and presses == 1
        and work.nodePath == "100/1-200" and work.graph.selected == "100/1-200"
        and page.SchematicForm.selectedID == step.recipeId,
        "a ready switch focuses the prerequisite in the original job and selects its native recipe")

    local count = step.remainingExecutions
    assert(fixture.Queue.Begin(order, step, {batch = count, beforeOutput = 0}))
    fixture.Queue.CraftEvent(order, step, count, count * step.yield)
    stock[200] = count * step.yield
    assert(fixture.Queue.Reconcile(order, step, stock[200]))
    local finalTask = assert(order.tasks[2])
    assert(step.status == "complete" and finalTask.recipeId == order.rootRecipeId)
    current = 5
    fixture:Emit("PROFESSION_CHANGED")
    fixture:Emit("PROFESSION_SWITCH_READY", order, finalTask)
    assert(work.job == order and work.step == finalTask and work.selectedRecipeId == order.rootRecipeId and presses == 1
        and work.nodePath == "100" and work.graph.selected == "100"
        and page.SchematicForm.selectedID == finalTask.recipeId,
        "returning to the final profession after the prerequisite restores the final native recipe and graph card")
    C_TradeSkillUI = previousTradeSkill

    assert(fixture.Queue.Cancel(order.id))
    stock[200] = 0
    order = assert(fixture.Queue.Accept(preview(), preview))
    step = assert(order.tasks[1])
    assert(fixture.Queue.Begin(order, step, {batch = 1, beforeOutput = 0}))
    fixture.Queue.MarkUncertain(order, step)
    current, work.job = 5, nil
    local opened = 0
    fixture.Execution.GetRecoveryProfession = function(job)
        if job == order and current ~= 6 then return 6, "Other" end
    end
    fixture.Execution.OpenRecoveryProfession = function(job)
        assert(job == order)
        opened = opened + 1
        return true, fixture.L.execSwitch:format("Other")
    end
    fixture.Execution.CanReplanFromBags = function(job) return job == order and current == 6 end
    fixture.Execution.ReplanFromBags = function() error("switching professions cannot replan yet") end
    work.RenderQueue()
    assert(work.process:GetText() == fixture.L.openRecoveryProfession)
    work.process:Fire("OnClick")
    assert(opened == 1 and presses == 1 and work.job == order and order.status == "uncertain")
    current = 6
    fixture:Emit("PROFESSION_CHANGED")
    work.RenderQueue()
    assert(work.process:GetText() == fixture.L.processShort and opened == 1,
        "opening the required profession returns the older stopped order to the normal Process action")
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("forever")
    local work, queue = fixture.UI, fixture.Queue
    local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = 1}) end
    local job = assert(queue.Accept(preview(), preview))
    job.status = "uncertain"
    work.job = job
    local retried
    fixture.Execution.CanRetryBlockedCraft = function(selected) return selected == job and selected.status == "uncertain" end
    fixture.Execution.RetryBlockedCraft = function(selected)
        retried = selected
        selected.status = "queued"
        return true, fixture.L.execBlockedRetryReady
    end
    work.RenderQueue()
    assert(work.process:GetText() == fixture.L.processShort)
    work.process:Fire("OnClick")
    assert(retried == job and work.process:GetText() == fixture.L.processShort and fixture.processed[1] == job,
        "a single Process click continues a proved blocked attempt")
end

do
    local previousAuction = FluxAuctionRestock
    FluxAuctionRestock = {Followup = restockLayer}
    restockLayer.HasProfessionReminderDock = true
    action = {kind = "craft", name = "Fixturesmithing", canAct = true}
    local fixture, settleUI = dofile("Tests/ui_fixture.lua")("forever")
    local work, pending, busy = fixture.UI, false, false
    local mountedSurface, _, initialDock = readProfessionSurface()
    assert(mountedSurface == work.window and initialDock and initialDock:IsVisible(),
        "an existing craft reserves the workbench reminder row before reader registration returns")
    local instruction = fixture.L.execNativeClick:format(2, "Fixturesmithing")
    fixture.Execution.HasNativeCraftPending = function() return pending end
    fixture.Execution.IsBusy = function() return busy end
    fixture.Execution.CancelNativeCraft = function() pending = false end
    fixture.Execution.CreateSelected = function()
        pending = true
        return true, instruction, nil, "native_click"
    end
    work.craftOne:Fire("OnClick")
    settleUI()
    local page = ProfessionsFrame.CraftingPage
    assert(work.window:IsShown() and work.window.points.TOPLEFT[1] == page and work.nativeCraftHint:IsVisible()
        and work.nativeCraftHint:GetText() == instruction and work.saved.nativeMode ~= true,
        "on a wide screen Flowcraft docks beside the native Create area")
    page.GetRight = function() return 1220 end
    work.ShowNativeCraft(instruction)
    assert(work.window:IsShown() and work.window.points.TOPLEFT[1] == page
        and work.window.points.BOTTOMRIGHT[3] == 376,
        "the workbench uses a compact dock when its full width cannot fit")
    page.GetRight = function() return 780 end
    work.ShowNativeCraft(instruction)
    assert(work.window:IsShown() and work.window.points.BOTTOMRIGHT[3] == 788,
        "dock width recovers its preferred size when the screen has room")
    pending, busy = false, true
    fixture:Emit("EXECUTION_CHANGED", fixture.L.execRequested)
    assert(work.window:IsShown())
    busy = false
    fixture:Emit("EXECUTION_CHANGED", fixture.L.execReconciled)
    assert(work.window:IsShown() and work.window.points.TOPLEFT[1] == page.RecipeList
        and not work.nativeCraftHint:IsShown(), "Flowcraft returns to its normal anchor when the batch settles")
    work.window:SetWidth(320)
    work.ShowNativeCraft(instruction)
    assert(work.window:IsShown() and work.window.points.BOTTOMRIGHT[3] == 338,
        "a previously narrow workbench can use the minimum dock width")
    page.GetRight = function() return 1550 end
    work.ShowNativeCraft(instruction)
    assert(not work.window:IsShown() and work.nativeCraftHint:IsVisible(),
        "an unavailable dock yields the full native Create area without changing the saved view")
    local nativeSurface, nativeFooter, nativeAnchor, placement = readProfessionSurface()
    assert(nativeSurface == ProfessionsFrame and nativeFooter == false and nativeAnchor == work.nativeCraftHint
        and placement == "above" and layeredDock == nativeAnchor and not initialDock:IsVisible(),
        "the native instructions stay below the moved reminder when there is no room for the workbench")
    action = nil
    restockLayer.HasProfessionReminderDock = nil
    FluxAuctionRestock = previousAuction
end

do
    local previousAuction = FluxAuctionRestock
    FluxAuctionRestock = {Followup = restockLayer}
    restockLayer.HasProfessionReminderDock = true
    local onNativeCountReset, originalHook = nil, hooksecurefunc
    local function withNativeCountReset()
        local page = ProfessionsFrame.CraftingPage
        page.SetupMultipleInputBox = function() end
        hooksecurefunc = function(owner, method, callback)
            if owner == page and method == "SetupMultipleInputBox" then onNativeCountReset = callback end
        end
    end
    local fixture, flushCraft, stock = dofile("Tests/ui_fixture.lua")("forever", nil, withNativeCountReset)
    hooksecurefunc = originalHook
    local after = C_Timer.After
    C_Timer.After = function(delay, callback)
        if delay == 0 then after(delay, callback) end
    end
    local root, bolts = fixture.Catalog.Get(11), fixture.Catalog.Get(22)
    root.name = "Red Mageweave Bag"
    root.reagents = {{itemID = 200, quantity = 5}, {itemID = 501, quantity = 2}, {itemID = 502, quantity = 2}}
    bolts.name, bolts.professionId, bolts.yield = "Bolt of Mageweave", root.professionId, 1
    bolts.reagents = {{itemID = 300, quantity = 5}}
    stock[300], stock[501], stock[502] = 125, 10, 10
    fixture.Clients.UsesNativeCraftHandoff = function() return true end
    fixture.Clients.Resolve = function(task)
        return {kind = "forever", recipeID = task.recipeId, maxYield = task.yield}
    end
    local prepared, nativeBatch
    fixture.Clients.Craft = function(task, _, batch, physicalPress)
        prepared = {task = task, batch = batch, physicalPress = physicalPress}
        return true, nil, "native_click", batch
    end
    local page = ProfessionsFrame.CraftingPage
    local nativeSelections = 0
    local boltInfo = {recipeID = bolts.recipeID, learned = true}
    local rootInfo = {recipeID = root.recipeID, learned = true}
    local boltNode = {GetData = function() return {recipeInfo = boltInfo} end}
    local rootNode = {GetData = function() return {recipeInfo = rootInfo} end}
    page.RecipeList.ScrollBox = {FindElementDataByPredicate = function(_, matches)
        if matches(boltNode) then return boltNode end
        if matches(rootNode) then return rootNode end
    end}
    page.SelectRecipe = function(_, info)
        assert(info == boltInfo or info == rootInfo)
        nativeSelections = nativeSelections + 1
        page.SchematicForm.selectedID = info.recipeID
    end
    fixture.Clients.PrepareNativeCraftBatch = function(recipeID, batch)
        assert(recipeID == page.SchematicForm.selectedID)
        nativeBatch = batch
        return batch
    end
    page.CreateButton:SetScript("OnClick", function() error("the addon must not click native Create") end)
    assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", fixture)
    fixture.UI.Refresh()
    fixture.UI.queueAll:Fire("OnClick")
    local job = assert(fixture.UI.job, "Queue All must accept a whole bags-backed chain")
    assert(not prepared, "Queue All must leave the native craft for Process")
    fixture.UI.process:Fire("OnClick")
    assert(job.rootRecipeId == root.id and job.summary.executions == 5 and #job.requirements == 0 and #job.tasks == 2)
    assert(prepared and prepared.task.recipeId == bolts.id and prepared.batch == 25
        and fixture.UI.nativeCraftHint:IsVisible(), "the first native handoff must prepare the 25 bolts")
    assert(fixture.UI.nativeCraftProgress:IsVisible() and fixture.UI.nativeCraftProgress:GetText():find("1/2  Next 25", 1, true),
        "the selected queued step remains visible beside Blizzard Create")
    assert(fixture.UI.status:GetText() == fixture.L.execNativeBatchReady:format(25)
        and fixture.UI.nativeCraftHint.points.BOTTOMRIGHT[1] == page.CreateButton,
        "Process reports readiness in the workbench and beside the real Create control")
    assert(nativeSelections == 1 and page.SchematicForm.selectedID == bolts.recipeID and fixture.UI.job == job
        and nativeBatch == 25, "the native form prepares all 25 prerequisite operations")
    local anotherJob = {id = -1, rootRecipeId = 33, tree = {}, status = "queued"}
    fixture.UI.job, fixture.UI.selectedRecipeId = anotherJob, 33
    fixture.UI.ShowNativeCraft(fixture.Execution.message, job)
    assert(fixture.UI.job == job and fixture.UI.selectedRecipeId == root.id
        and page.SchematicForm.selectedID == bolts.recipeID,
        "the HUD handoff replaces the unrelated Flowcraft inspection with its exact approved job")
    fixture.UI.ShowNative()
    assert(not fixture.UI.window:IsVisible() and fixture.UI.nativeCraftHint:IsVisible()
        and fixture.Execution.HasNativeCraftPending() and fixture.Execution.GetNativeCraftRecipe().batch == 25,
        "switching to full native view must keep the queued amount armed for Create")
    local nativeSurface, _, nativeAnchor, placement = readProfessionSurface()
    assert(nativeSurface == ProfessionsFrame and nativeAnchor == fixture.UI.nativeCraftProgress
        and placement == "above" and layeredDock == nativeAnchor,
        "while the next queue step is visible, the reminder clears both native progress and instructions")
    nativeBatch = 1
    onNativeCountReset()
    flushCraft()
    assert(nativeBatch == 25, "Blizzard refreshing its default quantity must keep the verified queued batch")
    assert(prepared.physicalPress(25), "the user starts the first verified native batch")
    fixture.Queue.CraftEvent(job, prepared.task, 25, 25)
    stock[200], stock[300] = 25, 0
    assert(fixture.Execution.ReconcileActive(), "the carried bolts confirm the prerequisite")
    flushCraft()
    assert(job.status == "queued" and job.tasks[1].status == "complete" and job.tasks[2].status == "pending"
        and nativeSelections == 2 and page.SchematicForm.selectedID == root.recipeID
        and prepared.task == job.tasks[2] and prepared.batch == 5 and nativeBatch == 5,
        "verified output prepares the next five operations in the same job without clicking Create")
    assert(prepared.physicalPress(5), "the user starts the final verified batch")
    fixture.Queue.CraftEvent(job, prepared.task, 5, 5)
    stock[100], stock[200] = 5, 0
    assert(fixture.Execution.ReconcileActive(), "the carried bags confirm the final craft")
    flushCraft()
    assert(job.status == "complete" and not fixture.Execution.HasNativeCraftPending()
        and fixture.UI.window:IsVisible() and not fixture.UI.nativeCraftHint:IsVisible())
    nativeBatch = 1
    onNativeCountReset()
    flushCraft()
    assert(nativeBatch == 1, "native quantity belongs to the player after the queued craft settles")
    C_Timer.After = after
    restockLayer.HasProfessionReminderDock = nil
    FluxAuctionRestock = previousAuction
end

do
    local provider
    local previousAuction = FluxAuctionRestock
    FluxAuctionRestock = {Followup = {
        RegisterLogisticsCraft = function(callbacks) provider = callbacks; return true end,
        Refresh = function() end,
    }}
    local fixture, flushNative = dofile("Tests/ui_fixture.lua")("forever")
    FluxAuctionRestock = previousAuction
    local page, work = ProfessionsFrame.CraftingPage, fixture.UI
    local selection = {recipeID = 33, professionId = 5}
    local info = {recipeID = 33, learned = true}
    local node = {GetData = function() return {recipeInfo = info} end}
    local ready, picks = false, 0
    fixture.Execution.GetNativeCraftRecipe = function() return selection end
    page.RecipeList.ScrollBox = {FindElementDataByPredicate = function(_, matches)
        if ready and matches(node) then return node end
    end}
    page.SelectRecipe = function(_, recipeInfo)
        assert(recipeInfo == info)
        picks = picks + 1
        page.SchematicForm.selectedID = recipeInfo.recipeID
    end

    work.ShowNativeCraft("Native prerequisite")
    assert(picks == 0)
    ready = true
    flushNative()
    assert(picks == 1 and page.SchematicForm.selectedID == 33, "one late native list publication selects the armed recipe")
    page.SchematicForm.selectedID, ready = 11, false
    work.ShowNativeCraft("Native prerequisite")
    ready, selection = true, nil
    flushNative()
    assert(picks == 1 and page.SchematicForm.selectedID == 11, "a cancelled handoff cannot change the native selection later")
    ready = false
    assert(not work.RevealNativeCraft(33) and work.nativeCraftHint:IsVisible(),
        "an unavailable exact row still reveals native controls and lets the owner try its native fallback")
    ready = true
    fixture.Execution.HasNativeCraftPending = function() return true end
    local prepared, reason = work.RevealNativeCraft(33, 5)
    assert(not prepared and reason == "busy" and picks == 1, "an ordinary owner cannot replace the companion handoff")
    fixture.Execution.HasNativeCraftPending = nil
    fixture.Clients.PrepareNativeCraftBatch = function(recipeID, batch)
        assert(recipeID == 33 and batch == 5)
        return 4
    end
    local revealed, accepted = work.RevealNativeCraft(33, 5)
    assert(revealed and accepted == 4 and picks == 2 and page.SchematicForm.selectedID == 33
        and not fixture.Execution.GetNativeCraftRecipe(), "an ordinary owner receives its accepted batch without arming companion work")
    selection = {recipeID = 33, professionId = 5, batch = 5, name = "Mooncloth", itemID = 110, yield = 3}
    local liveAmount = 4
    page.CreateButton.IsEnabled = function(self) return self.enabled ~= false end
    page.CreateMultipleInputBox = {
        IsEnabled = function() return true end,
        GetValue = function() return liveAmount end,
    }
    local resizes, resize = 0, work.resize
    work.resize = function(...)
        resizes = resizes + 1
        return resize(...)
    end
    work.ShowNativeCraft("Native prerequisite")
    assert(resizes == 1 and work.nativeCraftHint:GetText() == fixture.L.execNativeBatchReady:format(4),
        "updating the native count hint does not resync the profession controls")
    local preparedBatch = assert(provider.GetPreparedNativeCraft())
    assert(preparedBatch.itemID == 110 and preparedBatch.quantity == 4 and preparedBatch.outputQuantity == 12,
        "the passive provider distinguishes live operations from expected output")
    liveAmount = 1
    assert(not provider.GetPreparedNativeCraft(), "an edit that changes Blizzard's amount retires the prepared guidance")
    liveAmount = 4
    page.CreateButton:SetEnabled(false)
    assert(not provider.GetPreparedNativeCraft(), "a disabled native Create cannot confirm readiness")
    page.CreateButton:SetEnabled(true)
    page:Hide()
    assert(not provider.GetPreparedNativeCraft(), "a hidden native page cannot confirm readiness")
    page:Show()
    local oldSelection = selection
    selection = {recipeID = 33, professionId = 5, batch = 5, itemID = 110, yield = 3}
    assert(not provider.GetPreparedNativeCraft(), "a new handoff cannot inherit the previous handoff's prepared count")
    selection = oldSelection
    local running = false
    fixture.Execution.IsBusy = function() return running end
    running = true
    assert(not provider.GetPreparedNativeCraft(), "a running native craft drops passive Create guidance")
    running = false

    local countReady, prepares = false, 0
    fixture.Clients.PrepareNativeCraftBatch = function(recipeID, batch)
        assert(recipeID == 33 and batch == 5)
        prepares = prepares + 1
        if countReady then liveAmount = batch; return batch end
    end
    work.ShowNativeCraft("Enter the native amount")
    assert(prepares == 1 and work.nativeCraftHint:GetText() == "Enter the native amount")
    countReady = true
    flushNative()
    assert(prepares == 2 and work.nativeCraftHint:GetText() == fixture.L.execNativeBatchReady:format(5),
        "the same armed recipe can prefill the count once its native controls settle")
    assert(provider.GetPreparedNativeCraft().quantity == 5)

    countReady = false
    work.ShowNativeCraft("Enter the native amount")
    page.SchematicForm.selectedID, countReady = 11, true
    flushNative()
    assert(prepares == 3 and work.nativeCraftHint:GetText() == "Enter the native amount",
        "a deferred fill cannot alter the amount on another selected recipe")
end

do
    local fixture, flushNative = dofile("Tests/ui_fixture.lua")("forever")
    local work, page = fixture.UI, ProfessionsFrame.CraftingPage
    local producer = fixture.Catalog.Get(22)
    producer.professionId = fixture.Clients.CurrentProfessionID()
    local armed = {recipeID = producer.recipeID, professionId = producer.professionId, batch = 25}
    fixture.Execution.GetNativeCraftRecipe = function() return armed end
    local known = {recipeID = armed.recipeID, learned = true}
    local lookup, selected, amount = 0, 0, nil
    local previousAPI = C_TradeSkillUI
    C_TradeSkillUI = {GetRecipeInfo = function(recipeID)
        assert(recipeID == armed.recipeID)
        lookup = lookup + 1
        return known
    end}
    page.RecipeList.SearchBox = CreateFrame("EditBox", nil, page.RecipeList)
    page.RecipeList.SearchBox:SetText("Red Mageweave Bag")
    page.RecipeList.ScrollBox = {FindElementDataByPredicate = function() return nil end}
    page.SelectRecipe = function(_, recipe, skipSelectInList)
        assert(recipe == known and recipe.recipeID == armed.recipeID and skipSelectInList == true)
        page.SchematicForm.selectedID = recipe.recipeID
        selected = selected + 1
    end
    page.CreateButton:SetScript("OnClick", function() error("handoff must leave native Create to the player") end)
    fixture.Clients.PrepareNativeCraftBatch = function(recipeID, batch)
        assert(recipeID == armed.recipeID and batch == armed.batch and page.SchematicForm.selectedID == recipeID)
        amount = batch
        return batch
    end

    work.ShowNativeCraft("Native prerequisite hidden by a recipe filter")
    flushNative()
    assert(lookup > 0 and selected == 1 and amount == 25 and page.SchematicForm.selectedID == producer.recipeID
        and page.RecipeList.SearchBox:GetText() == "Red Mageweave Bag" and work.window.points.TOPLEFT[1] == page,
        "a filtered-out prerequisite can prepare the exact native form without clearing the list filter")

    known, amount, page.SchematicForm.selectedID = {recipeID = 33, learned = true}, nil, 11
    work.ShowNativeCraft("Native prerequisite unavailable")
    flushNative()
    assert(selected == 1 and amount == nil and page.SchematicForm.selectedID == 11,
        "native lookup cannot substitute a different recipe for the armed craft")
    assert(work.status:GetText() == fixture.L.execNativeSelect:format(producer.recipeID))
    C_TradeSkillUI = previousAPI
end

do
    local fixture, flushReview, stock, events = dofile("Tests/ui_fixture.lua")("forever")
    local workbench = fixture.UI
    stock[300] = 20
    workbench.Refresh()
    workbench.queuePlan:Fire("OnClick")
    local job = assert(workbench.job)
    assert(workbench.process:GetText() == fixture.L.processShort and workbench.process.enabled,
        "Forever labels the normal queue action Process")
    local task = assert(job.tasks[1])
    assert(fixture.Queue.Begin(job, task, {batch = 1, beforeOutput = 0}))
    fixture.Queue.MarkUncertain(job, task)
    flushReview()
    local check
    fixture.Execution.ReconcileUncertain = function(preferredJob)
        check = preferredJob
        return false, fixture.L.execUnproved
    end
    assert(workbench.process:GetText() == fixture.L.processShort and workbench.process.enabled)
    workbench.process:Fire("OnClick")
    assert(check == job and not fixture.processed and workbench.message == fixture.L.execUnproved,
        "Process checks an unproved outcome without replaying the craft")

    local eligible, processCalls = false, 0
    fixture.Execution.CanReplanFromBags = function(candidate) return eligible and candidate == job end

    local page = ProfessionsFrame.CraftingPage
    local function browseMooncloth()
        page.SchematicForm.selectedID = 33
        events["Professions.RecipeSelected"](page)
        assert(workbench.selectedRecipeId == 33 and not workbench.job,
            "selecting an unqueued native recipe clears the inspected job")
    end
    eligible, check = false, nil
    browseMooncloth()
    assert(workbench.process:GetText() == fixture.L.processShort and workbench.process.enabled)
    workbench.process:Fire("OnClick")
    assert(check == job and not workbench.job and not fixture.processed and page.SchematicForm.selectedID == 33,
        "an unconfirmed craft does not take over the recipe the player is browsing")

    fixture.Catalog.Get(33).constraints = nil
    local function independentPreview() return fixture.Logistics.Preview({recipeId = 33, quantity = 1}) end
    local independent = assert(fixture.Queue.Accept(independentPreview(), independentPreview))
    local previousProcessClick = fixture.Execution.ProcessClick
    fixture.Execution.ProcessClick = function(preferred)
        local nextJob, nextTask = fixture.Queue.NextReadyTask(workbench.professionID, preferred)
        assert(nextJob == independent and nextTask == independent.tasks[1])
        return true, fixture.L.execRequested, nextJob
    end
    workbench.job, check = job, nil
    workbench.RenderQueue()
    workbench.process:Fire("OnClick")
    assert(workbench.job == independent and job.status == "uncertain" and not check,
        "Process advances an independent queued recipe without opening or reconciling the old order")
    assert(fixture.Queue.Cancel(independent.id))
    fixture.Execution.ProcessClick = previousProcessClick

    local function nextPreview()
        return fixture.Logistics.Preview({recipeId = job.rootRecipeId, quantity = 2})
    end
    local replacement = assert(fixture.Queue.Accept(nextPreview(), nextPreview))
    fixture.Execution.ProcessClick = function(candidate)
        assert(candidate == job)
        processCalls = processCalls + 1
        job.status, job.replacement = "replaced", replacement.id
        fixture:Emit("CRAFT_RECOVERY_REPLANNED", job, replacement)
        return true, fixture.L.execRequested, replacement
    end
    eligible = true
    browseMooncloth()
    assert(workbench.process:GetText() == fixture.L.processShort and workbench.process.enabled,
        "the globally blocked craft can recover through Process while browsing an unqueued recipe")
    workbench.process:Fire("OnClick")
    assert(processCalls == 1 and workbench.job == replacement and workbench.process:GetText() == fixture.L.processShort
        and workbench.message == fixture.L.execRequested and not fixture.processed and not fixture.directCraft
        and page.SchematicForm.selectedID == 33,
        "the one-click Process starts after recovery without changing the native recipe")
    browseMooncloth()
    fixture:Emit("CRAFT_RECOVERY_REPLANNED", job, replacement)
    assert(not workbench.job and workbench.selectedRecipeId == 33 and processCalls == 1,
        "background recovery preserves the recipe the player is browsing and dispatches no craft")
end

do
    local setup = dofile("Tests/ui_fixture.lua")
    local first, _, inventory = setup("forever")
    inventory[200] = 8
    first.UI.quantity:SetText("4")
    first.UI.quantity:Fire("OnEnterPressed")
    first.UI.queuePlan:Fire("OnClick")
    local job = assert(first.UI.job)
    local task = assert(job.tasks[1])
    assert(first.Queue.Begin(job, task, {batch = 4, beforeOutput = 0}))
    first.Queue.MarkUncertain(job, task)
    assert(first.UI.saved.queueJobId == job.id)

    local function restore(fixture)
        fixture.state.char.queueByBuild = first.state.char.queueByBuild
        fixture.Execution.GetCarriedOutputRecovery = function(candidate)
            if candidate == job and task.status == "uncertain" then
                return {quantity = 2, remainingExecutions = 2, evidence = task.evidence}
            end
        end
        fixture.Execution.ResumeWithCarriedOutput = function(candidate, selection)
            assert(candidate == job and selection.quantity == 2 and selection.evidence == task.evidence)
            candidate.status, task.status, task.completedExecutions, task.remainingExecutions = "queued", "pending", 2, 2
            return true, "Two already carried", task
        end
        fixture.Execution.ProcessClick = function(candidate, nextTask)
            assert(candidate == job and nextTask == task and task.remainingExecutions == 2)
            fixture.processed = {candidate, nextTask}
            return true, "Ready for the remaining two", candidate
        end
    end
    local reloaded = setup("forever", first.state.char.ui, restore)
    local workbench = reloaded.UI
    assert(workbench.job == job and workbench.process:GetText() == reloaded.L.processShort
        and workbench.graph.outputAmount == "2"
        and workbench.queueRows[1].caption:GetText():find("^2× ") and not reloaded.processed,
        "reload restores the exact accepted job and shows the anchored two-pack remainder before any Process click")
    workbench.process:Fire("OnClick")
    assert(reloaded.processed[1] == job and job.status == "queued" and workbench.graph.outputAmount == "2"
        and workbench.process:GetText() == reloaded.L.processShort,
        "one Process click counts the two carried packs and dispatches only the exact remainder")
end

do
    local previousAuctionator, previousAuctionFrame, previousLegacyAuctionFrame = Auctionator, AuctionHouseFrame, AuctionFrame
    Auctionator, AuctionHouseFrame, AuctionFrame = nil, nil, nil
    local function withMarket(fixture)
        assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", fixture)
        assert(loadfile("FluxCraft/AdaptersAuctionator.lua"))("FluxLogistics", fixture)
    end
    local fixture, flushMarket, _, events = dofile("Tests/ui_fixture.lua")("forever", nil, withMarket)
    local workbench = fixture.UI
    assert(not workbench.context.projection.estimatedProfit)

    local prices, callback, subscriptions = {[200] = 90, [300] = 1}, nil, 0
    Auctionator = {API = {v1 = {
        GetAuctionPriceByItemID = function(_, id) return prices[id] end,
        RegisterForDBUpdate = function(_, listener)
            callback, subscriptions = listener, subscriptions + 1
        end,
    }}}
    events.ADDON_LOADED:Fire("OnEvent", "ADDON_LOADED", "Auctionator")
    flushMarket()
    assert(subscriptions == 1 and type(callback) == "function", "price refresh must subscribe after Auctionator loads")
    prices[100] = 100
    callback()
    flushMarket()
    local scanProfit = assert(workbench.context.projection.estimatedProfit)

    local forcedRefreshes = 0
    local refresh = fixture.RecipeProfit.Refresh
    fixture.RecipeProfit.Refresh = function(force)
        if force then forcedRefreshes = forcedRefreshes + 1 end
        return refresh(force)
    end
    prices[100] = 120
    events.AUCTION_HOUSE_CLOSED:Fire("OnEvent", "AUCTION_HOUSE_CLOSED")
    flushMarket()
    assert(workbench.context.projection.estimatedProfit == scanProfit + 19 and forcedRefreshes == 1,
        "quotes learned during an auction session must reach the preview and invalidate the recipe profit cache")
    workbench.queuePlan:Fire("OnClick")
    local job = assert(workbench.job)
    local accepted = assert(job.projection.estimatedProfit)
    prices[100] = 500
    callback()
    flushMarket()
    assert(workbench.job == job and job.projection.estimatedProfit == accepted,
        "market refresh must preserve the accepted estimate")
    Auctionator, AuctionHouseFrame, AuctionFrame = previousAuctionator, previousAuctionFrame, previousLegacyAuctionFrame
end

do
    local fixture, flushList = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, catalog = fixture.UI, fixture.Catalog.Snapshot()
    local bagRevision, prices = 1, {}
    fixture.InventoryAdapter.GetRevision = function() return "bags:" .. bagRevision end
    fixture.MarketAdapter.QuoteItems = function(items)
        local quotes = {}
        for _, itemID in ipairs(items) do quotes[itemID] = prices[itemID] or 1 end
        return quotes
    end
    for index = 1, 34 do
        local id, output, reagent = 1000 + index, 2000 + index, 3000 + index
        catalog.recipesById[id] = {id = id, recipeID = id, professionId = workbench.professionID,
            characterKey = fixture.state.characterKey, learned = true, completeness = "complete",
            outputKind = "item", outputItemID = output, name = ("Test recipe %02d"):format(index), yield = 1,
            reagents = {{itemID = reagent, quantity = 1}}}
        catalog.byOutput[output], prices[reagent] = {id}, 50 - index
    end
    local pref = workbench.saved.perProfession[tostring(workbench.professionID)]
    workbench.listPane:SetHeight(375)
    pref.filter, pref.sort, pref.scroll = "all", "cost", 5
    catalog.revision = catalog.revision + 1
    workbench.Refresh()
    flushList()
    local top = workbench.recipeRows[1]
    local anchor, caption = top.record.recipe.id, top:GetText()
    local selected, graphPosition = workbench.selectedRecipeId, workbench.graph.position
    assert(pref.scroll == 5 and anchor == 1030)

    bagRevision = bagRevision + 1
    workbench.Refresh()
    assert(top.record.recipe.id == anchor and top:GetText() == caption,
        "a bag refresh keeps the visible ranked recipes and their settled costs during evaluation")
    flushList()
    assert(top.record.recipe.id == anchor and pref.scroll == 5)

    prices[3001] = 0
    workbench.marketRevision = (workbench.marketRevision or 0) + 1
    workbench.Refresh()
    assert(top.record.recipe.id == anchor)
    flushList()
    assert(top.record.recipe.id == anchor and pref.scroll == 6
        and workbench.selectedRecipeId == selected and workbench.graph.position == graphPosition,
        "a changed ranking keeps the same visible anchor and graph selection")

    local oldCost = assert(top.record.money)
    local cached, removed = top.record.recipe, workbench.list[pref.scroll + 2].recipe
    local canonical = "legacy:fp:5:native-ranked-recipe"
    local native = {}
    for key, value in pairs(cached) do native[key] = value end
    native.id = canonical
    catalog.recipesById[canonical], catalog.recipesById[removed.id] = native, nil
    catalog.byOutput[cached.outputItemID], catalog.byOutput[removed.outputItemID] = {canonical}, nil
    catalog.classicRecipeAliases = {[anchor] = canonical}
    catalog.classicRecipeAliasSourcesById = {[canonical] = {anchor}}
    catalog.revision = catalog.revision + 1
    prices[3002] = 0
    local function expectCanonicalRows()
        local matches = 0
        for _, record in ipairs(workbench.list) do
            local id = record.recipe.id
            assert(id ~= removed.id and id ~= anchor, "removed and superseded rows must leave the ranking")
            if id == canonical then matches = matches + 1 end
        end
        assert(matches == 1, "the ranked list must contain a single canonical row")
    end

    workbench.Refresh()
    assert(top.record.recipe == native and top.record.money == oldCost and pref.scroll == 6
        and workbench.listProgress:GetText() ~= "",
        "pending cost evaluation keeps the canonical recipe in its settled slot with its previous price")
    expectCanonicalRows()
    flushList()
    assert(top.record.recipe == native and pref.scroll == 7 and workbench.listProgress:GetText() == "",
        "the finished ranking applies new costs without moving the canonical recipe out of the viewport anchor")
    expectCanonicalRows()

    workbench.recipeFilter:Fire("OnClick")
    workbench.menu.actions[3]:Fire("OnClick")
    flushList()
    assert(pref.sort == "name" and pref.scroll == 0 and top.record.recipe.id ~= canonical,
        "changing the chosen sort explicitly opens that order from the top")
end

for _, target in ipairs({"era", "anniversary", "classic"}) do
    local fixture, flushList = dofile("Tests/ui_fixture.lua")(target)
    local workbench, catalog = fixture.UI, fixture.Catalog.Snapshot()
    local pref = workbench.saved.perProfession[tostring(workbench.professionID)]
    local function addRecipe(id, name, category, favorite, output)
        output = output or id + 1000
        catalog.recipesById[id] = {id = id, recipeID = id, professionId = workbench.professionID,
            characterKey = fixture.state.characterKey, learned = true, completeness = "complete",
            outputKind = "item", outputItemID = output, name = name, yield = 1,
            reagents = {{itemID = 300, quantity = 1}}, classicGroup = category}
        catalog.byOutput[output] = {id}
        if favorite then workbench.saved.recipeMeta[tostring(id)] = {favorite = true} end
    end
    local function refreshCatalog()
        catalog.revision = catalog.revision + 1
        workbench.Refresh()
        flushList()
    end

    addRecipe(1001, "Favorite thread", "Materials", true)
    for index = 1, 24 do
        addRecipe(1010 + index, ("Thread %02d"):format(index), "Materials")
    end
    workbench.listPane:SetHeight(250)
    pref.filter, pref.sort, pref.scroll = "all", "name", 0
    refreshCatalog()
    workbench.listPane:Fire("OnMouseWheel", -2)
    local top = workbench.recipeRows[1]
    assert(top.record.header and top.record.name == "Materials")

    addRecipe(1002, "Thread 99", "Materials", true)
    refreshCatalog()
    assert(top.record.header and top.record.name == "Materials",
        "adding a favorite above a visible section keeps that section at the top")

    workbench.listPane:Fire("OnMouseWheel", -1)
    local nextRow = workbench.recipeRows[2]
    assert(top.record.recipe and top.record.recipe.id == 1001
        and nextRow.record.recipe and nextRow.record.recipe.id == 1011,
        "the top recipe is the Materials occurrence also listed in Favorites")
    addRecipe(1003, "Basic thread", "Basics", true)
    refreshCatalog()
    assert(top.record.recipe and top.record.recipe.id == 1001
        and nextRow.record.recipe and nextRow.record.recipe.id == 1011,
        "new entries above the viewport keep the Materials occurrence at the top")

    local previous = top.record.recipe
    local canonical = "legacy:fp:5:native-thread"
    addRecipe(canonical, previous.name, previous.classicGroup, nil, previous.outputItemID)
    catalog.classicRecipeAliases = {[previous.id] = canonical}
    catalog.classicRecipeAliasSourcesById = {[canonical] = {previous.id}}
    addRecipe(1004, "Earlier thread", "Materials")
    refreshCatalog()
    assert(top.record.recipe and top.record.recipe.id == canonical
        and nextRow.record.recipe and nextRow.record.recipe.id == 1011,
        "hydrating a recipe alias keeps its Materials occurrence at the top instead of jumping to Favorites")

    workbench.recipeFilter:Fire("OnClick", "LeftButton")
    local basics
    for _, action in ipairs(workbench.menu.actions) do
        if action:IsShown() and action:GetText() == "Basics" then basics = action; break end
    end
    assert(basics):Fire("OnClick", "LeftButton")
    flushList()
    local category = assert(pref.category)
    assert(#workbench.list == 1 and workbench.list[1].recipe.id == 1003 and workbench.recipeFilterClear:IsVisible())
    catalog.recipesById[1003].classicGroup = nil
    refreshCatalog()
    assert(pref.category == category and not workbench.selectedClassicCategory and #workbench.list > 1
        and workbench.recipeFilterClear:IsVisible(),
        "a temporarily missing native group can still be cleared from the Classic recipe list")
    workbench.recipeFilterClear:Fire("OnClick", "LeftButton")
    flushList()
    assert(not pref.category and not workbench.recipeFilterClear:IsVisible())
    catalog.recipesById[1003].classicGroup = "Basics"
    refreshCatalog()
    assert(not pref.category and #workbench.list > 1,
        "a returning group does not reapply a preference the player cleared while it was absent")
end

do
    local current, requested = 5
    local function prepare(classic)
        local catalog = classic.Catalog.Snapshot()
        classic.Clients.CurrentProfessionID = function() return current end
        classic.Clients.SwitchProfession = function(id) requested = id; return true end
        catalog.recipesById[22].classicGroup = "Other Materials"
        local groups = {{"Armor", "Shared", 1, 1}, {"Armor", "Independent", 1, 2}, {"Weapons", "Shared", 2, 1}}
        for index, group in ipairs(groups) do
            local id, output = 7200 + index, 8200 + index
            catalog.recipesById[id] = {id = id, recipeID = id, professionId = 5, yield = 1,
                characterKey = classic.state.characterKey, learned = true, completeness = "complete",
                name = ("Fixture Group %d"):format(index), outputKind = "item", outputItemID = output,
                reagents = {{itemID = 300, quantity = 1}}, classicGroup = group[1], classicSubgroup = group[2],
                classicGroupOrder = group[3], classicSubgroupOrder = group[4]}
            catalog.byOutput[output] = {id}
        end
    end
    local function open(saved)
        return dofile("Tests/ui_fixture.lua")("classic", saved, prepare)
    end
    local fixture, settle, _, events = open()
    local workbench, list = fixture.UI, fixture.RecipeList
    local pref = workbench.saved.perProfession["5"]
    local armor, armorChild = list.CategoryKeys(fixture.Catalog.Get(7201))
    local weapons, weaponsChild = list.CategoryKeys(fixture.Catalog.Get(7203))
    local function visible(idOrKey)
        for _, row in ipairs(workbench.recipeRows) do
            local record = row.record
            if row:IsVisible() and record and (record.key == idOrKey
                or record.recipe and record.recipe.id == idOrKey) then return row end
        end
    end
    local function choose(name, occurrence)
        occurrence = occurrence or 1
        workbench.recipeFilter:Fire("OnClick")
        for _, action in ipairs(workbench.menu.actions) do
            if action:IsShown() and action:GetText() == name then
                occurrence = occurrence - 1
                if occurrence == 0 then action:Fire("OnClick"); settle(); return end
            end
        end
        error("Missing fixture category " .. name)
    end
    local function clear()
        workbench.recipeFilterClear:Fire("OnClick", "LeftButton")
        settle()
    end
    local function switch(id)
        local rail = fixture.ClassicProfessions.surfaces[TradeSkillFrame].tabBar
        for _, button in ipairs(rail.buttons) do
            if button.professionID == id then button:Fire("OnClick", "LeftButton"); break end
        end
        assert(requested == id)
        current = id
        events.TRADE_SKILL_UPDATE:Fire("OnEvent", "TRADE_SKILL_UPDATE")
        settle()
        assert(workbench.professionID == id)
    end
    local function cloneSaved(value, visiting)
        local kind = type(value)
        if kind ~= "table" then
            assert(kind == "number" or kind == "string" or kind == "boolean")
            return value
        end
        assert(not visiting[value], "saved subgroup preferences cannot contain references back to their owner")
        visiting[value] = true
        local copy = {}
        for key, entry in pairs(value) do
            assert(type(key) == "string" or type(key) == "number")
            copy[key] = cloneSaved(entry, visiting)
        end
        visiting[value] = nil
        return copy
    end
    local function reload()
        local saved = {perProfession = {["5"] = cloneSaved(pref, {})}}
        fixture, settle, _, events = open(saved)
        workbench, pref = fixture.UI, fixture.UI.saved.perProfession["5"]
    end

    assert(armor ~= weapons and armorChild ~= weaponsChild)
    choose("   Shared", 2)
    assert(pref.category == weaponsChild and visible(7203) and not visible(7201),
        "same-named subgroups select their own exact parent and recipes")
    clear()
    assert(visible(armorChild)):Fire("OnClick", "LeftButton")
    assert(visible(armor)):Fire("OnClick", "LeftButton")
    assert(pref.collapsedCategories[armor] and pref.collapsedCategories[armorChild] and not visible(7201))

    choose("   Shared")
    assert(pref.category == armorChild and visible(armor) and visible(armorChild) and visible(7201)
        and not visible(7202) and not visible(7203),
        "choosing a subgroup reveals its exact path even when both group headings were folded")
    switch(6)
    choose("Other Materials")
    assert(visible(22))
    switch(5)
    assert(pref.category == armorChild and pref.collapsedCategories[armor] and pref.collapsedCategories[armorChild]
        and visible(7201), "filtering another profession cannot lose the first profession's revealed subgroup")
    reload()
    assert(pref.category == armorChild and pref.collapsedCategories[armor] and pref.collapsedCategories[armorChild]
        and visible(7201), "a saved subgroup keeps its exact reveal after a fresh load")
    clear()
    assert(not pref.category and pref.collapsedCategories[armor] and pref.collapsedCategories[armorChild]
        and visible(armor).record.collapsed and not visible(armorChild) and not visible(7201) and visible(7203),
        "clearing the subgroup filter brings back the previous folds")

    choose("   Shared")
    assert(visible(7201))
    assert(visible(armorChild)):Fire("OnClick", "LeftButton")
    assert(pref.category == armorChild and visible(armorChild).record.collapsed and not visible(7201),
        "a deliberate collapse after choosing a subgroup is respected inside the filtered view")
    reload()
    assert(pref.category == armorChild and visible(armorChild).record.collapsed and not visible(7201),
        "a deliberately re-folded subgroup remains folded after a fresh load")
end

do
    local anchor = 4224
    local fixture, settle = dofile("Tests/ui_fixture.lua")("classic", nil, function(classic)
        local catalog, availability = classic.Catalog.Snapshot(), {}
        for index = 1, 48 do
            local id, output = 4200 + index, 5200 + index
            catalog.recipesById[id] = {id = id, recipeID = id, professionId = 5, yield = 1,
                characterKey = classic.state.characterKey, learned = true, completeness = "complete",
                name = ("Filter Thread %02d"):format(index), outputKind = "item", outputItemID = output,
                reagents = {{itemID = 300, quantity = 1}}, classicGroup = "Fixture Threads",
                difficulty = "optimal", canSkillUp = index % 3 ~= 0}
            catalog.byOutput[output] = {id}
            availability[id] = index % 2 == 0 and 4 or 0
        end
        classic.Catalog.GetClassicAvailability = function() return availability, 1 end
    end)
    local workbench, L = fixture.UI, fixture.L
    local pref = workbench.saved.perProfession[tostring(workbench.professionID)]
    local function chooseFilter(label)
        workbench.recipeFilter:Fire("OnClick")
        for _, action in ipairs(workbench.menu.actions) do
            if action:IsShown() and action:GetText():gsub("^✓  ", "") == label then
                action:Fire("OnClick")
                settle()
                return
            end
        end
        error("Missing recipe filter " .. label)
    end
    local function topRecipe()
        local row = workbench.recipeRows[1]
        return row:IsShown() and row.record and row.record.recipe and row.record.recipe.id
    end

    workbench.listPane:SetHeight(155)
    workbench.Refresh(true)
    for index, row in ipairs(workbench.classicVisible) do
        if row.recipe and row.recipe.id == anchor then
            workbench.listPane:Fire("OnMouseWheel", 1 - index)
            break
        end
    end
    assert(topRecipe() == anchor and pref.scroll > 0)
    local fullOffset = pref.scroll
    chooseFilter(L.classicMakeableOnly)
    assert(pref.onlyMakeable and topRecipe() == anchor and pref.scroll > 0 and pref.scroll < fullOffset,
        "restricting the list preserves the top recipe at its new position")
    chooseFilter(L.classicMakeableOnly)
    assert(not pref.onlyMakeable and topRecipe() == anchor and pref.scroll == fullOffset,
        "repeated filter changes preserve the recipe rather than reusing the old numeric offset")

    chooseFilter(L.classicSkillUpsOnly)
    assert(pref.onlySkillUp and pref.scroll == fullOffset and topRecipe() and topRecipe() ~= anchor,
        "removing the old top recipe keeps the previous offset when it still fits")
    workbench.listPane:Fire("OnMouseWheel", -5)
    assert(pref.scroll > 0 and topRecipe() and topRecipe() ~= 4201)
    workbench.search:SetText("Filter Thread")
    workbench.search:Fire("OnTextChanged", true)
    settle()
    local first = workbench.recipeRows[1].record.header and workbench.recipeRows[2] or workbench.recipeRows[1]
    assert(pref.search == "Filter Thread" and pref.onlySkillUp and pref.scroll == 0
        and first:IsShown() and first.record.recipe.id == 4201,
        "a new search starts at its first match while retaining the active filter")
end

do
    local fixture, flushKeys = dofile("Tests/ui_fixture.lua")("classic", nil, function(classic)
        local catalog = classic.Catalog.Snapshot()
        for index = 1, 3 do
            local id = 4100 + index
            catalog.recipesById[id] = {id = id, recipeID = id, professionId = 5, yield = 1,
                characterKey = classic.state.characterKey, learned = true, completeness = "complete",
                name = ("Fixture Arrow %02d"):format(index), outputKind = "item", outputItemID = id + 1000,
                reagents = {{itemID = 300, quantity = 1}}, classicGroup = "Arrow Recipes"}
            catalog.byOutput[id + 1000] = {id}
        end
    end)
    local workbench, search = fixture.UI, fixture.UI.search
    local pref = workbench.saved.perProfession[tostring(workbench.professionID)]
    workbench.saved.recipeMeta["4101"] = {favorite = true}
    pref.filter, pref.sort, pref.scroll = "all", "name", 0
    workbench.listRevision = nil
    workbench.Refresh(true)
    assert(workbench.recipeRows[1].record.key == "favorites" and workbench.recipeRows[2].record.recipe.id == 4101)
    local favoriteOccurrence, regularOccurrence = workbench.recipeRows[2]
    for index = 3, #workbench.recipeRows do
        local row = workbench.recipeRows[index]
        if row:IsVisible() and row.record.recipe and row.record.recipe.id == 4101 then regularOccurrence = row; break end
    end
    assert(regularOccurrence, "the favorite and original category both contain the same recipe")

    favoriteOccurrence:Fire("OnClick", "LeftButton")
    flushKeys()
    assert(favoriteOccurrence.selection:IsShown() and not regularOccurrence.selection:IsShown(),
        "clicking the favorite highlights only that occurrence")

    workbench.classicKeyboardIndex = nil
    workbench.RenderRecipes()
    assert(regularOccurrence.selection:IsShown() and not favoriteOccurrence.selection:IsShown(),
        "without an exact occurrence the regular recipe row highlights")

    regularOccurrence:Fire("OnClick", "LeftButton")
    flushKeys()
    assert(regularOccurrence.selection:IsShown() and not favoriteOccurrence.selection:IsShown(),
        "clicking the regular row does not highlight its favorite copy")

    favoriteOccurrence:Fire("OnClick", "LeftButton")
    flushKeys()

    local focused = true
    search.HasFocus = function() return focused end
    search.ClearFocus = function() focused = false end
    workbench.listPane:SetHeight(76)
    local function showsRecipe(id)
        for _, row in ipairs(workbench.recipeRows) do
            if row:IsVisible() and row.record.recipe and row.record.recipe.id == id then return true end
        end
    end

    search:Fire("OnArrowPressed", "LEFT")
    search:Fire("OnArrowPressed", "RIGHT")
    assert(workbench.selectedRecipeId == 4101 and pref.scroll == 0)
    search:Fire("OnArrowPressed", "DOWN")
    flushKeys()
    assert(workbench.selectedRecipeId == 4102 and showsRecipe(4102) and pref.scroll > 0 and search:HasFocus(),
        "Down selects and reveals the next distinct recipe while search stays focused")
    search:Fire("OnArrowPressed", "UP")
    search:Fire("OnArrowPressed", "UP")
    assert(workbench.selectedRecipeId == 4101 and showsRecipe(4101),
        "Up skips the duplicate Favorites occurrence and stops at the first result")

    search:SetText("Fixture Arrow 03")
    search:Fire("OnTextChanged", true)
    search:Fire("OnArrowPressed", "DOWN")
    search:Fire("OnArrowPressed", "DOWN")
    flushKeys()
    assert(workbench.selectedRecipeId == 4103 and showsRecipe(4103) and pref.search == "Fixture Arrow 03"
        and search:GetText() == pref.search and search:HasFocus(),
        "navigation uses the new query before a queued redraw and clamps to the only filtered row")

    search:Fire("OnEscapePressed")
    search:SetText("Fixture Arrow 02")
    search:Fire("OnTextChanged", true)
    search:Fire("OnArrowPressed", "DOWN")
    assert(workbench.selectedRecipeId == 4103 and not search:HasFocus(),
        "losing the search field's focus ends keyboard navigation")
    flushKeys()
end

do
    local fixture, flushKeys = dofile("Tests/ui_fixture.lua")("classic", nil, function(classic)
        local catalog = classic.Catalog.Snapshot()
        for index = 1, 15 do
            local id = 4100 + index
            catalog.recipesById[id] = {id = id, recipeID = id, professionId = 5, yield = 1,
                characterKey = classic.state.characterKey, learned = true, completeness = "complete",
                name = ("Favorite Position %02d"):format(index), outputKind = "item", outputItemID = id + 1000,
                reagents = {{itemID = 300, quantity = 1}}, classicGroup = "Arrow Recipes"}
            catalog.byOutput[id + 1000] = {id}
        end
    end)
    local workbench, search = fixture.UI, fixture.UI.search
    local pref = workbench.saved.perProfession[tostring(workbench.professionID)]
    workbench.saved.recipeMeta["4104"] = {favorite = true}
    workbench.saved.recipeMeta["4112"] = {favorite = true}
    pref.filter, pref.sort, pref.scroll = "all", "name", 0
    workbench.listRevision = nil
    workbench.listPane:SetHeight(150)
    workbench.Refresh(true)
    assert(workbench.recipeRows[1].record.key == "favorites"
        and workbench.recipeRows[2].record.recipe.id == 4104 and workbench.recipeRows[3].record.recipe.id == 4112)
    workbench.recipeRows[2]:Fire("OnClick", "LeftButton")
    flushKeys()
    search.HasFocus = function() return true end
    search:Fire("OnArrowPressed", "DOWN")
    assert(workbench.selectedRecipeId == 4112 and pref.scroll == 0,
        "Down from a Favorite selects the next visible Favorite without jumping to its regular category")
    search:Fire("OnArrowPressed", "UP")
    assert(workbench.selectedRecipeId == 4104 and pref.scroll == 0,
        "Up returns to the preceding occurrence in Favorites")

    for index = 4, #workbench.classicVisible do
        local recipe = workbench.classicVisible[index].recipe
        if recipe and recipe.id == 4104 then pref.scroll = index - 1; break end
    end
    workbench.RenderRecipes()
    assert(pref.scroll > 3 and workbench.recipeRows[1].record.recipe.id == 4104)
    workbench.recipeRows[1]:Fire("OnClick", "LeftButton")
    flushKeys()
    search:Fire("OnArrowPressed", "DOWN")
    assert(workbench.selectedRecipeId == 4105 and pref.scroll > 3,
        "Down from the regular copy of the same recipe stays in the regular category")
    flushKeys()
end

do
    local oldLine, oldSelect, oldSelected = GetTradeSkillLine, TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex
    local current, nativeIndex, unavailable, requested = 5, 30
    local unavailableReason
    local titles = {[5] = "Tailoring", [6] = "Other"}
    local writes = {}
    local fixture, settle, _, events = dofile("Tests/ui_fixture.lua")("era", nil, function(classic)
        GetTradeSkillLine = function() return titles[current], 50, 100 end
        GetTradeSkillSelectionIndex = function() return nativeIndex end
        TradeSkillFrame_SetSelection = function(index)
            nativeIndex = index
            writes[#writes + 1] = {profession = current, index = index}
        end
        classic.Clients.CurrentProfessionID = function() return current end
        classic.Clients.SwitchProfession = function(id) requested = id; return true end
        classic.Catalog.GetNativePrioritySelection = function()
            if current then return current, classic.Catalog.Get(current * 1000 + nativeIndex) end
        end
        classic.Catalog.ResolveLive = function(recipe)
            if recipe.professionId ~= current then return nil, classic.L.catalog.ownProfession end
            if recipe.id == unavailable then return nil, unavailableReason or classic.L.catalog.notVisible end
            return recipe.id % 1000
        end
        classic.Catalog.MatchLegacyLive = function(recipe, index)
            return classic.Catalog.ResolveLive(recipe) == index
        end
        classic.Clients.ReadClassicTradeSkillAvailability = function() return 5 end
        local catalog = classic.Catalog.Snapshot()
        for _, profession in ipairs({5, 6}) do
            for index = 1, 72 do
                local id, output = profession * 1000 + index, profession * 1000 + index + 10000
                catalog.recipesById[id] = {id = id, recipeID = id, professionId = profession,
                    characterKey = classic.state.characterKey, build = classic.state.build, learned = true,
                    completeness = "complete", legacy = true, outputKind = "item", outputItemID = output, yield = 1,
                    name = (profession == 5 and "Thread %02d" or "Meal %02d"):format(index),
                    reagents = {{itemID = 300, quantity = 1}}}
                catalog.byOutput[output] = {id}
            end
        end
    end)
    local workbench, owner = fixture.UI, TradeSkillFrame
    local function fire(event) events[event]:Fire("OnEvent", event) end
    local function switch(profession, pending, beforeRefresh)
        if pending then
            current = nil
            fire("TRADE_SKILL_SHOW")
            if beforeRefresh then beforeRefresh() end
            settle()
            assert(not workbench.professionID)
        end
        current, nativeIndex = profession, 1
        fire("TRADE_SKILL_UPDATE")
        if not pending and beforeRefresh then beforeRefresh() end
        settle()
        assert(workbench.classicNative == owner and workbench.professionID == profession)
    end
    local function recipeRow(id)
        for _, row in ipairs(workbench.recipeRows) do
            local recipe = row:IsShown() and row.record and row.record.recipe
            if recipe and recipe.id == id then return row end
        end
    end
    local function choose(id)
        assert(recipeRow(id), "Fixture recipe is not visible: " .. id):Fire("OnClick", "LeftButton")
        settle()
    end
    local function setSearch(query)
        workbench.search:SetText(query)
        workbench.search:Fire("OnTextChanged", true)
        settle()
    end
    local function topRecipe()
        return workbench.recipeRows[1].record.recipe.id
    end

    assert(workbench.selectedRecipeId == 5030 and nativeIndex == 30 and #writes == 0,
        "first open honors Blizzard's current row without submitting a selection")
    local prefA = workbench.saved.perProfession["5"]
    workbench.listPane:SetHeight(250)
    setSearch("Thread")
    workbench.ToggleRecipeFavorite(5042)
    settle()
    workbench.listPane:Fire("OnMouseWheel", -36)
    choose(5042)
    local topA = topRecipe()
    assert(prefA.recipeId == 5042 and nativeIndex == 42 and prefA.scroll == 36)
    workbench.ShowNative()
    settle()
    assert(workbench.classicDetails.recipe.id == 5042 and prefA.scroll == 36 and topRecipe() == topA)
    workbench.ShowWorkbench(true)
    settle()
    assert(workbench.selectedRecipeId == 5042 and prefA.scroll == 36 and topRecipe() == topA,
        "changing the details view keeps the owned recipe and its page")

    switch(6)
    local prefB = workbench.saved.perProfession["6"]
    assert(workbench.selectedRecipeId == 6001 and nativeIndex == 1 and not prefB.search)
    workbench.listPane:SetHeight(250)
    setSearch("Meal")
    workbench.ToggleRecipeFavorite(6022)
    settle()
    workbench.listPane:Fire("OnMouseWheel", -18)
    choose(6022)
    local topB = topRecipe()
    local previousWrites = #writes
    local outgoing = assert(recipeRow(6022))
    local favorite = assert(outgoing.favorite)
    local oldMenuAPI = MenuUtil
    MenuUtil = nil
    outgoing:Fire("OnClick", "RightButton")
    assert(workbench.menu:IsVisible() and workbench.menu.recipeId == 6022)
    local oldMenuAction = assert(workbench.menu.actions[1].activate)
    workbench.quantity:SetText("4")
    workbench.OnQuantityChanged(true)
    assert(workbench.preview and workbench.graph.root and workbench.graph.root.recipeId == 6022
        and workbench.pendingQuantity, "the outgoing book has a visible graph and deferred quantity edit")
    switch(5, true, function()
        assert(workbench.classicDock:IsVisible() and workbench.window:IsVisible() and not workbench.professionID
            and not outgoing:IsVisible() and not outgoing.record and not workbench.preview and not workbench.graph.root
            and not workbench.pendingDraft and not workbench.pendingQuantity and not workbench.menu:IsVisible(),
            "a loading native book immediately removes the old recipe list, graph, draft and menu")
        outgoing:Fire("OnClick", "RightButton")
        favorite:Fire("OnClick", "LeftButton")
        oldMenuAction()
        assert(workbench.saved.recipeMeta["6022"].favorite and not workbench.menu:IsVisible() and #writes == previousWrites,
            "unbound rows and old recipe menu callbacks cannot change the outgoing recipe while loading")
    end)
    MenuUtil = oldMenuAPI
    assert(workbench.selectedRecipeId == 5042 and nativeIndex == 42 and prefA.recipeId == 5042
        and prefA.scroll == 36 and topRecipe() == topA and workbench.search:GetText() == "Thread"
        and #writes == previousWrites + 1 and writes[#writes].profession == 5,
        "the pending to owned return restores the exact recipe and the saved list page")
    previousWrites = #writes
    outgoing = assert(recipeRow(5042))
    assert(workbench.graph.root and workbench.graph.root.recipeId == 5042)
    switch(6, false, function()
        local recipe = outgoing.record and outgoing.record.recipe
        local root = workbench.graph.root
        local graphRecipe = root and fixture.Catalog.Get(root.recipeId)
        assert(workbench.classicDock:IsVisible() and workbench.professionID == 6
            and (not recipe or recipe.professionId == 6) and (not root or graphRecipe and graphRecipe.professionId == 6),
            "a direct confirmed switch cannot display the outgoing recipe row or graph before its deferred refresh")
    end)
    assert(workbench.selectedRecipeId == 6022 and nativeIndex == 22 and prefB.recipeId == 6022
        and prefB.scroll == 18 and topRecipe() == topB and workbench.search:GetText() == "Meal"
        and #writes == previousWrites + 1 and writes[#writes].profession == 6,
        "an immediate return restores the other profession independently")
    assert(workbench.saved.recipeMeta["5042"].favorite and workbench.saved.recipeMeta["6022"].favorite
        and prefA.search == "Thread" and prefB.search == "Meal")

    unavailable, previousWrites = 5042, #writes
    switch(5)
    assert(workbench.selectedRecipeId == 5001 and nativeIndex == 1 and #writes == previousWrites
        and prefA.recipeId == 5042 and prefA.scroll == 36 and topRecipe() == topA,
        "an unavailable remembered row falls back without rewriting the saved recipe or revealing the default row")
    unavailable = nil
    fire("TRADE_SKILL_UPDATE")
    settle()
    assert(workbench.selectedRecipeId == 5042 and nativeIndex == 42 and #writes == previousWrites + 1
        and prefA.recipeId == 5042 and prefA.scroll == 36 and topRecipe() == topA,
        "the first exact follow-up observation restores the saved selection without disrupting its visible page")

    switch(6)
    unavailable, prefA.scroll, previousWrites = 5042, 0, #writes
    switch(5)
    assert(workbench.selectedRecipeId == 5001 and not recipeRow(5042))
    unavailable = nil
    fire("TRADE_SKILL_UPDATE")
    settle()
    assert(workbench.selectedRecipeId == 5042 and #writes == previousWrites + 1 and recipeRow(5042)
        and prefA.search == "Thread" and prefA.scroll > 0,
        "a delayed saved recipe outside the viewport is revealed without discarding the local search")

    switch(6)
    unavailable = 5042
    switch(5)
    assert(workbench.selectedRecipeId == 5001 and workbench.classicSelectionRestore)
    choose(5041)
    unavailable = nil
    fire("TRADE_SKILL_UPDATE")
    settle()
    assert(workbench.selectedRecipeId == 5041 and nativeIndex == 41 and prefA.recipeId == 5041,
        "an explicit recipe click supersedes passive restoration")

    switch(6)
    prefA.recipeId = 5042
    unavailable, unavailableReason, previousWrites = 5042, fixture.L.catalog.ambiguous, #writes
    switch(5)
    assert(workbench.selectedRecipeId == 5001 and not workbench.classicSelectionRestore)
    unavailable, unavailableReason = nil, nil
    fire("TRADE_SKILL_UPDATE")
    settle()
    assert(workbench.selectedRecipeId == 5001 and #writes == previousWrites and prefA.recipeId == 5042,
        "an ambiguous native row is never retried automatically")

    switch(6)
    local track = fixture.ClassicRecipeTracking
    assert(track.SetTracked(5043, true) and workbench.OpenTrackedClassicRecipe(5043) and requested == 5)
    previousWrites = #writes
    switch(5)
    assert(workbench.selectedRecipeId == 5043 and nativeIndex == 43 and prefA.recipeId == 5043
        and #writes == previousWrites + 1 and writes[#writes].index == 43,
        "an explicit tracked recipe wins over the saved selection without a preliminary native write")
    GetTradeSkillLine, TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex = oldLine, oldSelect, oldSelected
end

do
    local originalProgress, originalTooltip = GetTradeSkillLine, GameTooltip
    local rank, maximum = 199, 200
    local fixture, flushSkill = dofile("Tests/ui_fixture.lua")("classic", nil, function(classic)
        GetTradeSkillLine = function() return "Tailoring", rank, maximum end
        local recipe = classic.Catalog.Get(11)
        recipe.difficulty, recipe.canSkillUp = "optimal", true
    end)
    local row = fixture.UI.recipeRows[1]
    assert(row.record.recipe.id == 11 and row.skillUp:IsVisible() and #row.skillUp.bands == 3,
        "an eligible recipe uses a graphical skill indicator below the profession cap")

    local hint
    GameTooltip = {SetOwner = function() end, SetItemByID = function() end,
        AddLine = function(_, value) hint = value end, Show = function() end}
    row:Fire("OnEnter")
    assert(hint == fixture.L.classicSkillUpsOnly, "hovering an eligible recipe explains the skill indicator")

    rank = maximum
    fixture.ClassicProfessions.Refresh(TradeSkillFrame)
    flushSkill()
    hint = nil
    row:Fire("OnEnter")
    assert(fixture.UI.classicSkillAvailable == false and not row.skillUp:IsShown() and not hint,
        "a confirmed profession cap removes both the marker and skill-up help")

    rank, maximum = nil, nil
    fixture.ClassicProfessions.Refresh(TradeSkillFrame)
    flushSkill()
    assert(not fixture.UI.classicRank:IsShown() and row.skillUp:IsVisible(),
        "unknown profession progress still permits the recipe's native difficulty indicator")
    GetTradeSkillLine, GameTooltip = originalProgress, originalTooltip
end

do
    local originalMap = C_Map
    local oldSelect, oldSelected = TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex
    local oldWorldPosition, oldLinked = UnitPosition, IsTradeSkillLinked
    local labStatus, stoneStatus, positionX = nil, true, 0.25
    local otherLabStatus, otherStoneStatus
    local mapID = 1435
    local selected, linked
    local fixture, flush, _, events = dofile("Tests/ui_fixture.lua")("era", nil, function(classic)
        UnitPosition = nil
        C_Timer.NewTicker = function(_, callback) return {run = callback, Cancel = function() end} end
        IsTradeSkillLinked = function() return linked, "Station fixture peer" end
        classic.Catalog.IsForeignSession = function() return not not linked end
        C_Map = {GetBestMapForUnit = function(unit) assert(unit == "player"); return mapID end,
            GetPlayerMapPosition = function(map, unit)
                assert(map == mapID and unit == "player")
                if positionX then return {GetXY = function() return positionX, 0.5 end} end
            end}
        classic.Catalog.Get(11).legacy = true
        classic.Catalog.Get(33).legacy = true
        TradeSkillFrame_SetSelection = function(index) selected = index end
        GetTradeSkillSelectionIndex = function() return selected end
        classic.Catalog.ResolveLive = function(recipe) return recipe.id end
        classic.Catalog.MatchLegacyLive = function(recipe, index) return recipe.id == index end
        classic.Clients.ReadClassicTradeSkillAvailability = function() return 5 end
        classic.Catalog.ReadLiveRequirements = function(recipe)
            if recipe.id == 33 then
                return {{name = "Alchemy Annex", met = otherLabStatus, proximityUnchecked = otherLabStatus == nil,
                        stationID = 33, stationSpellID = 330033},
                    {name = "Philosopher's Stone", met = otherStoneStatus, proximityUnchecked = otherStoneStatus == nil},
                    {name = "Another Station", proximityUnchecked = true, stationID = 35, stationSpellID = 330033}}
            end
            return {{name = "Alchemy Lab", met = labStatus, proximityUnchecked = labStatus == nil,
                    stationID = 33, stationSpellID = 110011},
                {name = "Philosopher's Stone", met = stoneStatus, proximityUnchecked = stoneStatus == nil},
                {name = "Another Station", proximityUnchecked = true, stationID = 34, stationSpellID = 110011}}
        end
        classic.Catalog.ReconcileRequirements = function(live) return live, false end
    end)
    local workbench, L = fixture.UI, fixture.L.clients
    local function selectRecipe(id, beforeRefresh)
        for _, row in ipairs(workbench.recipeRows) do
            if row.record and row.record.recipe.id == id then
                row:Fire("OnClick", "LeftButton")
                break
            end
        end
        if beforeRefresh then beforeRefresh() end
        flush()
        assert(workbench.requirementRecipe and workbench.requirementRecipe.id == id)
    end
    local function fire(event) events[event]:Fire("OnEvent", event) end
    local id = 11
    selectRecipe(id)
    local context = assert(workbench.GetClassicRequirementContext(id))
    local stone = L.requirementMet:format("Philosopher's Stone")
    local unknown = L.requirementUnknown:format("Alchemy Lab, Another Station")
    local initial = stone .. "  " .. unknown
    local rejected = stone .. "  " .. L.requirementLastMissing:format("Alchemy Lab")
        .. "  " .. L.requirementUnknown:format("Another Station")
    local confirmed = stone .. "  " .. L.requirementLastMet:format("Alchemy Lab, Another Station")

    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", "another recipe", "Alchemy Lab", context, 33)
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab")
    assert(workbench.craftRequirementText == initial, "a result needs both the exact recipe and its captured context")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    assert(workbench.craftRequirementText == rejected and not workbench.craftRequirement,
        "red applies to only the rejected name and does not become a live craft blocker")

    workbench.ShowNative()
    flush()
    assert(workbench.GetClassicRequirementContext(id) == context and workbench.classicDetails.requirements:GetText() == rejected,
        "Native Details retains a rejection from the same owned Flowcraft window")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, context)
    assert(workbench.classicDetails.requirements:GetText() == confirmed,
        "a success in the same context confirms only previously unverified requirements")
    workbench.ShowWorkbench(true)
    flush()
    assert(workbench.GetClassicRequirementContext(id) == context and workbench.craftRequirementText == confirmed,
        "returning to Flowcraft retains the same owned recipe and attempt evidence")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    assert(workbench.craftRequirementText == stone .. "  " .. L.requirementLastMissing:format("Alchemy Lab")
        .. "  " .. L.requirementLastMet:format("Another Station"),
        "a named rejection changes just that requirement while another verified result stays visible")
    labStatus = true
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == L.requirementMet:format("Alchemy Lab, Philosopher's Stone")
        .. "  " .. L.requirementLastMet:format("Another Station"),
        "the client details event refreshes each current requirement before the next poll")
    labStatus = nil
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == stone .. "  " .. L.requirementLastMet:format("Another Station")
        .. "  " .. L.requirementUnknown:format("Alchemy Lab"),
        "an old rejection cannot return after the game supplies a contradictory positive flag")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Another Station", context, 34)
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    assert(workbench.craftRequirementText == stone .. "  " .. L.requirementLastMissing:format("Alchemy Lab, Another Station"),
        "separately named rejections remain visible in native order for the same selected recipe")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, context)
    assert(workbench.craftRequirementText == confirmed, "a verified success replaces both earlier rejections")
    labStatus = false
    fire("TRADE_SKILL_DETAILS_UPDATE")
    labStatus = nil
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == stone .. "  " .. L.requirementLastMet:format("Another Station")
        .. "  " .. L.requirementUnknown:format("Alchemy Lab"),
        "an old confirmation cannot return after the game supplies a contradictory negative flag")

    local function checkStale(previous, transition, expected)
        local current = assert(workbench.GetClassicRequirementContext(id))
        assert(current ~= previous, transition .. " replaces the captured context")
        fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", previous, 33)
        assert(workbench.craftRequirementText == (expected or initial), transition .. " rejects a delayed failure")
        fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, previous)
        assert(workbench.craftRequirementText == (expected or initial), transition .. " rejects a delayed success")
        return current
    end

    fire("PLAYER_STARTED_MOVING")
    assert(workbench.craftRequirementText == initial, "movement removes the last attempt and resumes live indicators")
    fire("PLAYER_STOPPED_MOVING")
    context = checkStale(context, "moving and stopping")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context)
    assert(workbench.craftRequirementText == rejected, "a named result can still show on the exact current recipe")
    local otherUnknown = L.requirementUnknown:format("Alchemy Annex, Philosopher's Stone, Another Station")
    selectRecipe(33)
    assert(workbench.craftRequirementText == otherUnknown,
        "a named rejection without a verified focus does not update another recipe")
    selectRecipe(id)
    context = checkStale(context, "returning from a recipe after a local rejection")

    stoneStatus = nil
    fire("BAG_UPDATE_DELAYED")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, context)
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    local sourceRejected = L.requirementLastMissing:format("Alchemy Lab")
        .. "  " .. L.requirementLastMet:format("Philosopher's Stone, Another Station")
    assert(workbench.craftRequirementText == sourceRejected)
    selectRecipe(33, function()
        fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, context)
        assert(workbench.craftRequirementText == sourceRejected, "a row click retires the outgoing cast context before redraw")
    end)
    local otherRejected = L.requirementLastMissing:format("Alchemy Annex")
        .. "  " .. L.requirementUnknown:format("Philosopher's Stone, Another Station")
    workbench.ShowNative()
    flush()
    assert(workbench.craftRequirementText == otherRejected
        and workbench.classicDetails.requirements:GetText() == otherRejected and not workbench.craftRequirement
        and workbench.classicDetails.create:IsEnabled(),
        "only the shared focus carries its history under the destination label, and Create stays enabled")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", 33, nil, context)
    assert(workbench.craftRequirementText == otherRejected, "the archived cast context cannot report for the destination")
    local secondContext = assert(workbench.GetClassicRequirementContext(33))
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", 33, nil, secondContext)
    assert(workbench.craftRequirementText == L.requirementLastMet:format("Alchemy Annex, Philosopher's Stone, Another Station"))
    selectRecipe(id)
    local sourceConfirmed = L.requirementLastMet:format("Alchemy Lab, Another Station")
        .. "  " .. L.requirementUnknown:format("Philosopher's Stone")
    assert(workbench.craftRequirementText == sourceConfirmed,
        "the other recipe's verified success replaces the archived rejection for the shared focus only")
    context = checkStale(context, "selecting another recipe and returning", sourceConfirmed)
    selectRecipe(33)
    assert(workbench.craftRequirementText == L.requirementLastMet:format("Alchemy Annex, Another Station")
        .. "  " .. L.requirementUnknown:format("Philosopher's Stone"),
        "returning to the destination restores exact stations without replaying the tool result")
    otherStoneStatus = false
    fire("PLAYER_EQUIPMENT_CHANGED")
    assert(workbench.craftRequirement == L.requires:format("Philosopher's Stone")
        and workbench.craftRequirementText:find(L.requirementLastMet:format("Alchemy Annex, Another Station"), 1, true),
        "equipment changes refresh the tool independently of both retained stations")
    otherStoneStatus = true
    fire("BAG_UPDATE_DELAYED")
    assert(not workbench.craftRequirement and workbench.craftRequirementText
        == stone .. "  " .. L.requirementLastMet:format("Alchemy Annex, Another Station")
        and workbench.classicDetails.create:IsEnabled(),
        "bag changes update carried tools while retaining stationary proof for the other requirements")
    otherLabStatus = false
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirement == L.requires:format("Alchemy Annex")
        and not workbench.classicDetails.create:IsEnabled(),
        "a current negative station flag supersedes shared history and blocks creation")
    otherLabStatus = nil
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == stone .. "  " .. L.requirementLastMet:format("Another Station")
        .. "  " .. L.requirementUnknown:format("Alchemy Annex"),
        "the contradictory native flag removes the outdated shared outcome")
    selectRecipe(id)
    assert(workbench.craftRequirementText == L.requirementLastMet:format("Another Station")
        .. "  " .. L.requirementUnknown:format("Alchemy Lab, Philosopher's Stone"),
        "returning to the source cannot revive superseded shared evidence or the other recipe's tool status")
    stoneStatus, otherStoneStatus = true, nil
    fire("BAG_UPDATE_DELAYED")
    local beforeRelocation = assert(workbench.GetClassicRequirementContext(id))
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", beforeRelocation, 33)
    positionX = 0.26
    fire("TRADE_SKILL_DETAILS_UPDATE")
    context = checkStale(beforeRelocation, "a same-map relocation without movement events")
    selectRecipe(33)
    assert(workbench.craftRequirementText == otherUnknown, "relocation also expires proof from recipes outside the active view")
    selectRecipe(id)
    context = assert(workbench.GetClassicRequirementContext(id))
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    assert(workbench.craftRequirementText == rejected)
    positionX = nil
    fire("TRADE_SKILL_DETAILS_UPDATE")
    context = checkStale(context, "losing access to the matching location")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    assert(workbench.craftRequirementText == rejected, "the current cast still reports its own outcome if location is unavailable")
    local oldMoving = IsPlayerMoving
    IsPlayerMoving = function() return true end
    assert(workbench.requirementTicker).run()
    assert(workbench.craftRequirementText == initial and workbench.classicDetails.requirements:GetText() == initial,
        "a sampled motion flag clears last cast evidence in both views without position data or a movement event")
    IsPlayerMoving = oldMoving
    selectRecipe(33)
    selectRecipe(id)
    context = checkStale(context, "returning without reliable location data")

    local fallbackX, fallbackY, fallbackMap, moving = -40, 50, 0, false
    IsPlayerMoving = function() return moving end
    UnitPosition = function(unit)
        assert(unit == "player")
        return fallbackX, fallbackY, nil, fallbackMap
    end
    local function proveAtWorldPosition()
        local exact = assert(workbench.GetClassicRequirementContext(id))
        fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", exact, 33)
        assert(workbench.craftRequirementText == rejected)
        selectRecipe(33)
        assert(workbench.craftRequirementText == otherRejected
            and workbench.classicDetails.requirements:GetText() == otherRejected
            and not workbench.craftRequirement and workbench.classicDetails.create:IsEnabled(),
            "world X/Y and map alone share the exact focus history when C_Map and height are unavailable")
        return exact
    end
    local worldContext = proveAtWorldPosition()
    fallbackY = 51
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == otherUnknown, "a world-only position change invalidates shared history")
    selectRecipe(id)
    checkStale(worldContext, "world-only position change")
    worldContext = proveAtWorldPosition()
    fallbackMap = 1440
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == otherUnknown, "a world-only map change invalidates shared history")
    selectRecipe(id)
    checkStale(worldContext, "world-only map change")
    worldContext = proveAtWorldPosition()
    moving = true
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == otherUnknown and not workbench.GetClassicRequirementContext(33),
        "a positive movement reading expires world-only evidence without a separate motion event")
    moving = false
    selectRecipe(id)
    checkStale(worldContext, "world-only movement")
    worldContext = proveAtWorldPosition()
    fallbackX, fallbackY = nil, nil
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == otherUnknown, "a map ID without coordinates cannot retain station history")
    selectRecipe(id)
    checkStale(worldContext, "unavailable world coordinates")
    IsPlayerMoving = oldMoving
    positionX = 0.26

    local worldX, height, worldMap = 40, 13, 1440
    UnitPosition = function(unit) assert(unit == "player"); return worldX, 50, height, worldMap end
    local beforeHeight = assert(workbench.GetClassicRequirementContext(id))
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", beforeHeight, 33)
    selectRecipe(33)
    assert(workbench.craftRequirementText == otherRejected)
    height = 14
    fire("TRADE_SKILL_DETAILS_UPDATE")
    assert(workbench.craftRequirementText == otherUnknown,
        "known height changes invalidate shared history even when the map and horizontal coordinates match")
    selectRecipe(id)
    context = checkStale(beforeHeight, "same-map height changes")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    worldMap = 1441
    fire("TRADE_SKILL_DETAILS_UPDATE")
    context = checkStale(context, "changing the world map with unchanged local map coordinates")
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    worldX = 46
    fire("TRADE_SKILL_DETAILS_UPDATE")
    context = checkStale(context, "a world-coordinate change within the same local map position")

    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    linked = true
    fire("TRADE_SKILL_SHOW")
    flush()
    local linkedView = assert(workbench.classicReadOnly)
    local linkedTools = linkedView.detail.tools:GetText()
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, nil, context)
    assert(linkedView:IsVisible() and not workbench.GetClassicRequirementContext(id)
        and linkedView.detail.tools:GetText() == linkedTools,
        "a linked read-only source cannot use historical proof or an outgoing cast result")
    linked = false
    fire("TRADE_SKILL_SHOW")
    flush()
    selectRecipe(id)
    context = checkStale(context, "returning from a linked source")

    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, "Alchemy Lab", context, 33)
    local owner = TradeSkillFrame
    owner:Hide()
    fire("TRADE_SKILL_CLOSE")
    assert(not workbench.GetClassicRequirementContext(id))
    owner:Show()
    fire("TRADE_SKILL_SHOW")
    selectRecipe(id)
    context = checkStale(context, "reopening the same profession and recipe")

    fire("ZONE_CHANGED_NEW_AREA")
    checkStale(context, "changing zones")
    labStatus = false
    fire("PLAYER_STOPPED_MOVING")
    assert(workbench.craftRequirement == L.requires:format("Alchemy Lab"),
        "an explicit current native failure is red and remains a live blocker")
    C_Map = originalMap
    TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex = oldSelect, oldSelected
    UnitPosition, IsTradeSkillLinked = oldWorldPosition, oldLinked
end

do
    local names = {
        present = "Portable Reconfiguration and Precision Assembly Toolkit",
        missing = "Arcane Stabilization Workstation of the Northern Reaches",
        attempted = "Artisan Moonwell of the Far Eastern Sanctuary",
        unknown = "Grand Alchemical Transmutation Lab and Reagent Workbench",
        other = "Temperamental Companion Calibration Terminal",
    }
    local requirements = {{name = names.present, met = true}, {name = names.missing, met = false},
        {name = names.attempted, proximityUnchecked = true}, {name = names.unknown, proximityUnchecked = true},
        {name = names.other, proximityUnchecked = true}}
    local fixture, flush = dofile("Tests/ui_fixture.lua")("era", nil, function(classic)
        classic.Catalog.Get(11).legacy = true
        classic.Catalog.ReadLiveRequirements = function() return requirements end
        classic.Catalog.ReconcileRequirements = function(live) return live, false end
    end)
    local workbench, L = fixture.UI, fixture.L.clients
    local function measuredHeight(text)
        local width, lines = math.max(1, math.floor(text:GetWidth() / 6)), 0
        local plain = text:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        for paragraph in plain:gmatch("[^\n]+") do
            local used = 0
            lines = lines + 1
            for word in paragraph:gmatch("%S+") do
                if used > 0 and used + 1 + #word > width then lines, used = lines + 1, 0 end
                used = used == 0 and #word or used + 1 + #word
            end
        end
        return lines * 13
    end
    for _, row in ipairs(workbench.recipeRows) do
        if row.record and row.record.recipe and row.record.recipe.id == 11 then row:Fire("OnClick", "LeftButton"); break end
    end
    flush()
    local id = assert(workbench.requirementRecipe).id
    local status, measure, plan = workbench.status, workbench.statusMeasure, workbench.plan
    local body = measure:GetParent()
    measure.GetStringHeight = measuredHeight
    body:SetWidth(500)
    local operation = "Materials needed"
    workbench.message = operation
    fixture:Emit("CLASSIC_REQUIREMENT_ATTEMPT", id, names.attempted, assert(workbench.GetClassicRequirementContext(id)))
    local expected = table.concat({L.requires:format(names.missing), L.requirementMet:format(names.present),
        L.requirementLastMissing:format(names.attempted), L.requirementUnknown:format(names.unknown .. ", " .. names.other)}, "  ")
    local function checkFooter()
        local _, _, _, _, planBottom = plan:GetPoint(2)
        assert(not measure:IsShown() and measure:GetWidth() == body:GetWidth() - 2
            and status:GetHeight() == math.max(26, measuredHeight(measure) + 2)
            and planBottom == status:GetHeight() + 6
            and status:GetText() == expected .. "\n" .. operation,
            "the workbench reserves its wrapped requirement and operation lines below the plan")
    end
    local narrowHeight = status:GetHeight()
    assert(narrowHeight > 52, "the long requirements need more than two footer lines")
    checkFooter()
    body:SetWidth(800)
    assert(status:GetHeight() < narrowHeight, "a wider workbench reclaims its footer space without a text change")
    checkFooter()
    body:SetWidth(500)
    assert(status:GetHeight() == narrowHeight)
    checkFooter()

    workbench.ShowNative()
    flush()
    local details = workbench.classicDetails
    local nativeMeasure = details.requirementMeasure
    nativeMeasure.GetStringHeight = measuredHeight
    details:SetWidth(410)
    assert(details.requirements:GetText() == expected and not nativeMeasure:IsShown()
        and status:GetHeight() == 26 and status:GetText() == operation,
        "Native Details keeps the evidence and returns the shared footer to its ordinary height")
    local narrowBottom, narrowMeasure = details.reagentBottom, measuredHeight(nativeMeasure)
    assert(details.materials.points.BOTTOMLEFT[2] == narrowBottom and nativeMeasure:GetWidth() == 384)
    details:SetWidth(595)
    local wideMeasure = measuredHeight(nativeMeasure)
    assert(wideMeasure < narrowMeasure and details.reagentBottom == narrowBottom - narrowMeasure + wideMeasure
        and details.materials.points.BOTTOMLEFT[2] == details.reagentBottom
        and details.requirements:GetText() == expected,
        "widening Native Details repositions reagents below the same separately colored evidence")
    details:SetWidth(410)
    assert(details.reagentBottom == narrowBottom and details.materials.points.BOTTOMLEFT[2] == narrowBottom,
        "resizing Native Details narrower restores its original wrapped requirement space")
end

for _, target in ipairs({"forever", "classic"}) do
    local stationMet, ticker, stationReads = false, nil, 0
    local precursorNeedsStation = false
    local station = "Test Loom"
    local function configure(fixture)
        local gloves, bolt = fixture.Catalog.Get(11), fixture.Catalog.Get(22)
        gloves.name, bolt.name = "Dreamweave Gloves", "Bolt of Cloth"
        bolt.professionId = gloves.professionId
        gloves.reagents = {{itemID = bolt.outputItemID, quantity = 2}, {itemID = 400, quantity = 1}}
        gloves.constraints = {
            requirementsMet = false,
            requirements = {{name = station, met = false}},
            cooldownUntil = 100,
        }
        fixture.Catalog.ReadLiveRequirements = function(recipe)
            if recipe ~= gloves and not (recipe == bolt and precursorNeedsStation) then return {} end
            stationReads = stationReads + 1
            return {{name = station, met = stationMet}}
        end
        fixture.Catalog.ReconcileRequirements = function(live) return live, false end
        fixture.Catalog.ReconcileRequirements = function(live) return live, false end
        C_Timer.NewTicker = function(delay, callback)
            if delay == 1 then return {Cancel = function() end} end -- cooldown display
            assert(delay == 0.75, "the visible station refresh should match the native cadence")
            assert(not ticker or ticker.cancelled, "station refresh must use only one active ticker")
            ticker = {run = callback, Cancel = function(self) self.cancelled = true end}
            return ticker
        end
    end

    local fixture, flushQueue, stock = dofile("Tests/ui_fixture.lua")(target, nil, configure)
    local workbench, queue = fixture.UI, fixture.Queue
    local gloves, bolt = fixture.Catalog.Get(11), fixture.Catalog.Get(22)
    if target == "classic" then
        for _, row in ipairs(workbench.recipeRows) do
            if row.record and row.record.recipe == gloves then
                row:Fire("OnClick", "LeftButton")
                break
            end
        end
        flushQueue()
    end
    assert(workbench.preview.inspectionOnly and workbench.preview.blocker == fixture.L.clients.cooldown
        and not workbench.queuePlan.enabled, target .. " Queue must still respect the cooldown")

    gloves.constraints.cooldownUntil = nil
    workbench.Refresh()
    flushQueue()
    local draft = workbench.preview
    local requirement = fixture.L.clients.requires:format(station)
    assert(requirement:match("^|cffff5959"), "the required station warning must use red text")
    assert(not draft.inspectionOnly and draft.status == "sourcing" and draft.craftRequirement == requirement
        and workbench.status:GetText() == requirement
        and workbench.queuePlan.enabled, target .. " Queue should stay available away from the required station")
    workbench.queuePlan:Fire("OnClick")
    flushQueue()

    local job = assert(workbench.job, target .. " Queue should accept the station-dependent order")
    local precursor, final = job.tasks[1], job.tasks[2]
    assert(#queue.GetJobs() == 1 and #job.tasks == 2 and precursor.recipeId == bolt.id
        and final.recipeId == gloves.id and final.dependencies[1] == precursor.taskId,
        target .. " Queue must preserve the producer and final craft dependency")
    local shopping = queue.GetRequirements(job)
    assert(#shopping == 1 and shopping[1].itemID == 400 and shopping[1].quantity == 1,
        target .. " Queue must retain the material shortage in Shopping List")
    assert(not fixture.directCraft and not fixture.processed, target .. " Queue must not dispatch a craft")
    assert(workbench.status:GetText() ~= requirement, "a later station must not obscure the current prerequisite")

    if target == "classic" then
        precursorNeedsStation = true
        workbench.Refresh()
        flushQueue()
        local expected = fixture.L.classicQueuedRequirement:format(bolt.name, requirement)
        assert(workbench.graph.root == job.tree and job.rootRecipeId == gloves.id
            and workbench.requirementRecipe == bolt and workbench.craftRequirement == requirement
            and workbench.status:GetText():find(expected, 1, true) == 1,
            "Classic labels the required station with the exact prerequisite rather than the graph's final item")

        local process, attempts = fixture.Execution.ProcessClick, 0
        fixture.Execution.ProcessClick = function(requestedJob, task)
            if not task then requestedJob, task = queue.NextTask(workbench.professionID, requestedJob) end
            assert(requestedJob == job and task == precursor)
            attempts = attempts + 1
            return false, requirement
        end
        workbench.process:Fire("OnClick")
        fixture.Execution.ProcessClick = process
        assert(attempts == 1 and workbench.message == requirement and workbench.craftRequirement == requirement
            and workbench.status:GetText() == expected,
            "the displayed prerequisite label preserves Process and shows its raw blocked reason only once")

        workbench.ShowNative()
        flushQueue()
        assert(workbench.classicDetails.recipe == gloves and workbench.classicDetails.requirements:GetText() == requirement
            and workbench.job == job,
            "Classic Native Details keeps its own selected recipe's plain requirement while a prerequisite is queued")
        workbench.ShowWorkbench(true)
        flushQueue()
        assert(workbench.requirementRecipe == bolt and workbench.status:GetText() == expected,
            "returning to Flowcraft names the pending prerequisite again")
    end

    stock[400] = 1
    assert(queue.CreditAcquisition(job, shopping[1].id, 1, 1) == 1)
    assert(queue.Begin(job, precursor, {beforeOutput = 0, batch = 1}))
    queue.CraftEvent(job, precursor, 1, 2)
    stock[300], stock[bolt.outputItemID] = stock[300] - 1, 2
    assert(queue.Reconcile(job, precursor, 2))
    workbench.Refresh()
    flushQueue()

    assert(workbench.job == job and final.status == "pending" and workbench.status:GetText():find(requirement, 1, true) == 1
        and ticker and not ticker.cancelled, "the live warning belongs to the now-current final craft")
    if target == "classic" then
        assert(workbench.requirementRecipe == gloves and workbench.craftRequirement == requirement,
            "the same station warning loses the queue-step label once its recipe matches the graph root")
    end
    local changes = 0
    fixture:On("CRAFT_REQUIREMENT_CHANGED", function() changes = changes + 1 end)
    ticker.run()
    flushQueue()
    assert(changes == 0, "unchanged station availability should not refresh the HUD")

    local processAttempts = 0
    fixture.Execution.ProcessClick = function(selectedJob, selectedTask)
        if not selectedTask then selectedJob, selectedTask = queue.NextTask(workbench.professionID, selectedJob) end
        assert(selectedJob == job and selectedTask == final, "Process should target the station-dependent craft")
        processAttempts = processAttempts + 1
        return false, requirement
    end
    workbench.process:Fire("OnClick")
    assert(processAttempts == 1 and workbench.status:GetText() == requirement and workbench.message == requirement,
        "Process should surface the failed live requirement for the same queued task")

    stationMet = true
    ticker.run()
    flushQueue()
    local available = fixture.L.clients.requirementMet:format(station)
    assert(not workbench.status:GetText():find(requirement, 1, true) and workbench.message ~= requirement
        and workbench.status:GetText():find(available, 1, true) and workbench.job == job and changes == 1,
        "moving into station range should turn the requirement green without replanning the accepted job")
    stationMet = false
    ticker.run()
    flushQueue()
    assert(workbench.status:GetText() == requirement and changes == 2 and not fixture.processed,
        "moving away should restore the red warning without dispatching a craft")

    local visibleTicker = ticker
    workbench.ShowNative()
    flushQueue()
    if target == "classic" then
        assert(workbench.classicDetails:IsVisible() and not workbench.plan:IsVisible() and not ticker.cancelled,
            "Classic Native UI continues monitoring its selected recipe's facilities")
        visibleTicker = ticker
        TradeSkillFrame:Hide()
        flushQueue()
    else
        assert(not workbench.window:IsVisible())
    end
    local readsAfterHide = stationReads
    visibleTicker.run()
    assert(visibleTicker.cancelled and stationReads == readsAfterHide,
        target .. " must retire the station refresh when its addon surface closes")
end
do
    local fixture = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, queue = fixture.UI, fixture.Queue
    local function preview()
        return fixture.Logistics.Preview({itemID = 100, quantity = 2, intent = "supply",
            choices = {[100] = {source = "Buy"}}})
    end
    local job = assert(queue.Accept(preview(), preview))
    local requirement = assert(job.requirements[1])
    local supply = {requirementId = requirement.requirementId, itemID = 100, quantity = 2, covered = 2, remaining = 0,
        routes = {{kind = "craft", itemID = 100, quantity = 2, sourceKey = "c", requesterKey = "a",
            dependencies = {{kind = "item", itemID = 200, quantity = 4, sourceKey = "b", requesterKey = "c",
                sourceLocation = "bank"}},
            purchaseRemainder = {{itemID = 300, quantity = 1, requesterKey = "c"}}}}}
    job.networkSupply = {supply}

    local names = {a = "CharacterA", b = "CharacterB", c = "CharacterC"}
    fixture.NetworkInventory = {GetActor = function(key) return {name = names[key]} end}
    local opened, accountItem
    local handleLinkedRequest = true
    fixture.NetworkUI = {
        OpenQueueSupply = function(entry, existingOnly)
            assert(existingOnly, "assigned supply can only follow an existing request")
            opened = entry
            return handleLinkedRequest
        end,
        OpenItem = function(itemID)
            accountItem = itemID
            return true
        end,
    }
    fixture.Logistics.Acquire = function() error("waiting on an alt must not initiate a purchase") end
    workbench.job = job
    workbench.Refresh()
    local graph = workbench.graph
    assert(graph:NetworkCaption(job.tree) == fixture.L.network.flowCraft,
        "the selected queue graph shows the source as an alternate craft")
    workbench.process:Fire("OnClick")
    assert(opened and opened.job == job and opened.id == 1 and not accountItem and not fixture.processed,
        "Process follows the exact existing network requirement when no local purchase remains")
    handleLinkedRequest = false
    assert(workbench.OpenNetworkSupply(opened) and accountItem == 100,
        "assigned supply falls back to the matching item in Account stock")
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("forever")
    local workbench, assigned, current = fixture.UI
    fixture.NetworkInventory = {GetActor = function() return {name = "Alt Crafter"} end}
    fixture.NetworkCrafting = {QueueOnPreferredCrafter = function(recipe, quantity)
        assert(recipe.id == 11 and quantity == 1)
        assigned = true
        return {sourceKey = "alt"}, nil, true
    end}
    fixture.Queue.GetAccountCraftQueue = function()
        return assigned and {{owner = "Alt Crafter", itemID = 100, status = "queued", quantity = 1, current = current}} or {}
    end
    fixture.Queue.CancelAccountCraft = function(row)
        assert(row == workbench.queueRows[2].line.remote and row.owner == "Alt Crafter")
        assigned = false
        fixture:Emit("QUEUE_CHANGED")
        return true
    end
    workbench.queuePlan:Fire("OnClick")
    local row = workbench.queueRows[1]
    assert(assigned and row.line.remote and row.message == fixture.L.queueOnCharacter:format("Alt Crafter")
        and row.remove:IsShown() and row.remove.enabled and not workbench.process.enabled and not workbench.queueClear.enabled
        and #fixture.Queue.GetOpenJobs() == 0, "Queue shows the higher-priority assignment without creating local work")

    fixture.NetworkCrafting = nil
    workbench.queuePlan:Fire("OnClick")
    local own = assert(fixture.Queue.GetOpenJobs()[1])
    assert(workbench.process.enabled and workbench.queueRows[2].line.remote)
    workbench.queueRows[2]:Fire("OnClick", "LeftButton")
    assert(workbench.job == own, "clicking the remote row keeps the local job selected")
    workbench.process:Fire("OnClick")
    assert(fixture.processed and fixture.processed[1] == own, "Process runs only the local order")
    workbench.queueRows[2].remove:Fire("OnClick")
    assert(not assigned and not workbench.queueRows[2]:IsShown() and workbench.job == own,
        "the alt row's X clears that row while preserving the local queue")
    assigned, current = true, true
    workbench.Refresh()
    row = workbench.queueRows[2]
    assert(row.message == fixture.L.queueVerifyOnCharacter:format("Alt Crafter")
        and row.remove:IsShown() and row.remove.enabled)
    row.remove:Fire("OnClick")
    assert(not assigned and not row:IsShown() and workbench.job == own,
        "a pending request on its crafter can be cleared before it becomes a local job")
end

do
    local setup = dofile("Tests/ui_fixture.lua")
    local originalTooltip = GameTooltip
    for _, mode in ipairs({"remote", "waiting", "ready"}) do
        local localCrafter = mode ~= "remote"
        local fixture, _, stock = setup("classic")
        local workbench, queue = fixture.UI, fixture.Queue
        local crafterKey = localCrafter and fixture.state.characterKey or "mario"
        local requests = {
            [71] = {id = 71, kind = "craft", itemID = 100, recipeId = 11, sourceKey = crafterKey,
                requesterKey = "drflux", quantity = 3, status = "requested"},
            [72] = {id = 72, kind = "craft", itemID = 100, recipeId = 11, sourceKey = crafterKey,
                requesterKey = "furrynelf", quantity = 2, status = "requested"},
        }
        local actors = {
            [crafterKey] = {key = crafterKey, name = "Mariosuper", currentlyActive = localCrafter},
            drflux = {key = "drflux", name = "Drflux"},
            furrynelf = {key = "furrynelf", name = "Furrynelf"},
        }
        if not localCrafter then
            actors[fixture.state.characterKey] = {key = fixture.state.characterKey, name = "Observer", currentlyActive = true}
        end
        fixture.NetworkInventory = {
            GetActor = function(key) return actors[key] end,
            GetCurrentActor = function() return actors[fixture.state.characterKey] end,
        }
        local jobs = {}
        fixture.NetworkOrders = {
            Get = function(id) return requests[id] end,
            GetScope = function() return "fixture-world" end,
            GetQueuedCrafts = function()
                local active = {}
                for _, id in ipairs({71, 72}) do
                    if requests[id].status == "requested" then active[#active + 1] = requests[id] end
                end
                return active
            end,
            GetPendingCraftGroup = function() return {requests[71], requests[72]} end,
            CancelQueuedCraft = function(id, source)
                local order = requests[id]
                assert(order.sourceKey == source and order.status == "requested")
                order.status = "cancelled"
                return order
            end,
        }
        if localCrafter then
            stock[200] = 10
            local accepted = mode == "waiting" and {71} or {71, 72}
            for _, id in ipairs(accepted) do
                local function preview()
                    local plan, context = fixture.Logistics.Preview({recipeId = 11, quantity = requests[id].quantity})
                    plan.goal.networkOrderID = id
                    return plan, context
                end
                jobs[#jobs + 1] = assert(queue.Accept(preview(), preview))
                requests[id].sourceQueueID = jobs[#jobs].id
            end
        end

        workbench.RenderQueue()
        local row = assert(workbench.queueRows[1])
        assert(row.caption:GetText():match("^5× ") and row.line.count == 5
            and not (workbench.queueRows[2] and workbench.queueRows[2]:IsShown()),
            "one same-crafter row presents the combined output quantity")
        local recipients = {}
        for _, recipient in ipairs(row.line.recipients or {}) do recipients[recipient.name] = recipient.quantity end
        assert(recipients.Drflux == 3 and recipients.Furrynelf == 2,
            "the displayed total retains each requester's own quantity")
        if mode == "ready" then
            assert(#row.line.jobs == 2 and row.line.jobs[1] == jobs[1] and row.line.jobs[2] == jobs[2])
            assert(row.message:find(fixture.L.queueNextStep:format(5, "Bolt of cloth"), 1, true),
                "the crafter sees the combined next cast quantity")
        elseif mode == "waiting" then
            assert(#row.line.jobs == 1 and row.line.jobs[1] == jobs[1] and #row.line.remoteMembers == 1
                and row.line.remoteMembers[1].orderID == 72 and row.message == fixture.L.network.flowWaiting,
                "the crafter sees one five-unit row while the other share is acquiring materials")
        else
            assert(#row.line.remoteMembers == 2 and row.line.remoteMembers[1].orderID == 71
                and row.line.remoteMembers[2].orderID == 72)
        end

        local lines = {}
        GameTooltip = {SetOwner = function() end, SetText = function() end, Show = function() end, Hide = function() end,
            AddLine = function(_, line)
                for text in line:gmatch("[^\n]+") do lines[text] = true end
            end}
        row:Fire("OnEnter")
        assert(lines[fixture.L.queueRecipientQuantity:format(3, "Drflux")]
            and lines[fixture.L.queueRecipientQuantity:format(2, "Furrynelf")],
            "hovering the combined queue row shows both delivery allocations")
        if localCrafter then
            assert(lines[fixture.L.queueRowTitle:format(10, "Fixture item 200")],
                "hovering the combined row shows materials for all five units")
        end
        row:Fire("OnLeave")
        GameTooltip = originalTooltip
        if mode == "waiting" then
            row.remove:Fire("OnClick")
            assert(#queue.GetOpenJobs() == 0 and requests[72].status == "cancelled",
                "clearing the combined row clears both the accepted job and the pending share")
        end
    end
end

do
    local setupTracking = dofile("Tests/ui_fixture.lua")
    local first, second = "legacy:spell:11", "legacy:spell:33"
    local function prepareCatalog(fixture)
        local recipes = fixture.Catalog.Snapshot().recipesById
        for id, recipeID in pairs({[first] = 11, [second] = 33}) do
            local learned = {}
            for key, value in pairs(recipes[recipeID]) do learned[key] = value end
            learned.id, learned.legacy, learned.legacySpellID, learned.build = id, true, recipeID, fixture.state.build
            recipes[id] = learned
        end
    end
    local fixture, flushTracking = setupTracking("classic", nil, prepareCatalog)
    local tracking = fixture.ClassicRecipeTracking
    tracking.SetTracked(first, true)
    tracking.SetTracked(second, true)
    flushTracking()
    local saved = {}
    for id, tracked in pairs(fixture.state.char.classicTrackedRecipes) do saved[id] = tracked end
    assert(saved[first] == true and saved[second] == true)

    local oldObjectiveTracker = ObjectiveTrackerFrame
    local restored = setupTracking("classic", nil, function(reloaded)
        prepareCatalog(reloaded)
        TradeSkillFrame:Hide()
        TradeSkillFrame = nil
        reloaded.state.char.classicTrackedRecipes = saved
        ObjectiveTrackerFrame = CreateFrame("Frame", nil, UIParent)
        ObjectiveTrackerFrame.left, ObjectiveTrackerFrame.top = 1340, 792
    end)
    local reloadedTracking = restored.ClassicRecipeTracking
    local pane = reloadedTracking.pane
    local anchor = pane.points.TOPRIGHT
    assert(not TradeSkillFrame and not restored.UI.window and reloadedTracking ~= tracking
        and pane:GetParent() == UIParent and pane:IsVisible(),
        "loading tracked recipes presents the tracker before Blizzard's profession window opens")
    assert(anchor[1] == UIParent and anchor[2] == "BOTTOMLEFT" and anchor[3] < ObjectiveTrackerFrame.left
        and anchor[4] == ObjectiveTrackerFrame.top,
        "the independent pane takes its position from the visible native objective tracker")
    local visible = {}
    for _, row in ipairs(pane.rows) do
        if row:IsVisible() and row.kind == "recipe" then visible[row.recipeID] = true end
    end
    assert(visible[first] and visible[second] and reloadedTracking.IsTracked(first) and reloadedTracking.IsTracked(second),
        "reloading independent character state restores both tracked recipes by canonical ID")

    local reagent
    for _, row in ipairs(pane.rows) do
        if row.kind == "reagent" then reagent = row; break end
    end
    assert(reagent)
    local inventory, reliable, have = restored.InventoryAdapter, true, 3
    inventory.GetStatus = function() return {ready = true, reliable = reliable} end
    inventory.Count = function() return have end
    local oldHeight, layoutWrites = pane.SetHeight, 0
    pane.SetHeight = function(self, height)
        layoutWrites = layoutWrites + 1
        return oldHeight(self, height)
    end
    local layout = pane.entries
    restored:Emit("INVENTORY_CHANGED", inventory.GetStatus(), {regions = {bags = true}})
    assert(reagent.have == 3 and reagent.count:GetText():find("3 /", 1, true))
    restored:Emit("INVENTORY_CHANGED", inventory.GetStatus(), {regions = {bags = true}})
    assert(layoutWrites == 0 and pane.entries == layout, "inventory publications keep the visible tracker layout")
    reliable = false
    restored:Emit("INVENTORY_CHANGED", inventory.GetStatus(), {regions = {bags = true}})
    assert(reagent.have == nil and reagent.count:GetText():find("? /", 1, true))
    reliable, have = true, 0
    restored:Emit("INVENTORY_CHANGED", inventory.GetStatus(), {regions = {bags = true}})
    assert(reagent.have == 0 and reagent.count:GetText():find("0 /", 1, true),
        "the closed-workbench tracker observes provider fallback and recovery")
    ObjectiveTrackerFrame = oldObjectiveTracker
end

do
    local oldLine, oldSelect, oldSelected = GetTradeSkillLine, TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex
    local oldNativeFilter, oldSetNativeFilter = GetTradeSkillSubClassFilter, SetTradeSkillSubClassFilter
    local tail, other, alias = "legacy:spell:33", "legacy:spell:22", "legacy:fp:5:110:1:300x1"
    local profession, selected, castCount, busy, foreign = 5, 1, 0, false, false
    local nativeFilterWrites = 0
    GetTradeSkillSubClassFilter = function() return false end
    SetTradeSkillSubClassFilter = function() nativeFilterWrites = nativeFilterWrites + 1 end
    local fixture, flushTracked = dofile("Tests/ui_fixture.lua")("classic", nil, function(classic)
        GetTradeSkillLine = function() return profession == 5 and "Tailoring" or "Other", 50, 100 end
        GetTradeSkillSelectionIndex = function() return selected end
        TradeSkillFrame_SetSelection = function(index) selected = index end
        local snapshot = classic.Catalog.Snapshot()
        for id, base in pairs({[tail] = 33, [other] = 22}) do
            local recipe = {}
            for key, value in pairs(snapshot.recipesById[base]) do recipe[key] = value end
            recipe.id, recipe.legacy, recipe.legacySpellID, recipe.build = id, true, base, classic.state.build
            snapshot.recipesById[id] = recipe
        end
        snapshot.classicRecipeAliases = {[alias] = tail}
        snapshot.recipesById[11].classicGroup = "Bolt Materials"
        snapshot.recipesById[tail].classicGroup = "Mooncloth Materials"
        classic.state.char.classicTrackedRecipes = {[alias] = true, [other] = true}
        classic.Catalog.IsForeignSession = function() return foreign end
        classic.Catalog.GetClassicAvailability = function() return {[11] = 4, [tail] = 0}, 1 end
        classic.Catalog.ResolveLive = function(recipe)
            if recipe.professionId == profession then return recipe.id == tail and 2 or 3 end
        end
        classic.Clients.CurrentProfessionID = function() return profession end
        classic.Clients.SwitchProfession = function(id)
            assert(id == 6)
            castCount = castCount + 1
            return true
        end
        classic.Execution.IsBusy = function() return busy end
    end)
    local workbench, tracking, queue = fixture.UI, fixture.ClassicRecipeTracking, fixture.Queue
    local function header(id)
        for _, row in ipairs(tracking.pane.rows) do
            if row:IsVisible() and row.kind == "recipe" and row.recipeID == id then return row end
        end
    end
    local function painted(id)
        local recipeRow, selectedHeading, count = nil, nil, 0
        for _, row in ipairs(workbench.recipeRows) do
            local record = row.record
            if row:IsVisible() and record then
                if record.header and record.name == fixture.L.classicSelectedRecipe then selectedHeading = row end
                if record.recipe and record.recipe.id == id then recipeRow, count = row, count + 1 end
            end
        end
        return recipeRow, count, selectedHeading
    end
    assert(tracking.IsTracked(tail) and not tracking.IsTracked(alias), "a proved alias promotes the older tracked ID")
    local function preview() return fixture.Logistics.Preview({recipeId = 11, quantity = 1, intent = "additional"}) end
    local job = assert(queue.Accept(preview(), preview))
    local queueRevision = queue.GetRevision()
    workbench.job = job
    assert(header(tail)):Fire("OnClick", "LeftButton")
    flushTracked()
    assert(castCount == 0 and selected == 2 and workbench.selectedRecipeId == tail and workbench.job == nil
        and queue.GetJob(job.id) == job and queue.GetRevision() == queueRevision,
        "opening an owned tracked recipe changes idle display focus and keeps the accepted queue entry intact")
    local visibleRecipe, copies, selectedHeading = painted(tail)
    assert(visibleRecipe and visibleRecipe.selection:IsShown() and copies == 1 and not selectedHeading,
        "opening a normally visible tracked recipe selects the existing row without adding a separate section")

    local pref = workbench.saved.perProfession[tostring(profession)]
    local category = assert(fixture.RecipeList.CategoryKeys(fixture.Catalog.Get(11)))
    pref.category, pref.onlyMakeable = category, true
    local function search(text)
        workbench.search:SetText(text)
        workbench.search:Fire("OnTextChanged", true)
        flushTracked()
    end
    search("Bolt")
    assert(not painted(tail) and painted(11), "app filters initially exclude the tracked recipe")
    assert(header(tail)):Fire("OnClick", "LeftButton")
    flushTracked()
    visibleRecipe, copies, selectedHeading = painted(tail)
    assert(visibleRecipe and visibleRecipe.selection:IsShown() and copies == 1 and selectedHeading and painted(11)
        and not selectedHeading.disclosure:IsShown(),
        "opening a filtered tracked recipe adds one selected row under a non-collapsible heading near the matches")
    assert(pref.search == "Bolt" and workbench.search:GetText() == "Bolt" and pref.category == category
        and pref.onlyMakeable and nativeFilterWrites == 0 and selected == 2 and castCount == 0
        and queue.GetJob(job.id) == job and queue.GetRevision() == queueRevision,
        "revealing a tracked recipe preserves app and stock filters and leaves the accepted job untouched")
    search("Bolt of cloth")
    visibleRecipe, copies, selectedHeading = painted(tail)
    assert(not visibleRecipe and not selectedHeading and painted(11) and workbench.selectedRecipeId == tail,
        "changing search ends the temporary reveal while retaining the selected recipe")

    busy = true
    assert(header(other)):Fire("OnClick", "LeftButton")
    busy, foreign = false, true
    assert(header(other)):Fire("OnClick", "LeftButton")
    assert(castCount == 0 and workbench.selectedRecipeId == tail, "busy and foreign scopes cannot open another profession")
    foreign = false

    TradeSkillFrame:Hide()
    fixture.ClassicProfessions.Refresh()
    local timeout, after = nil, C_Timer.After
    C_Timer.After = function(delay, callback)
        if delay == 8 then timeout = callback else after(delay, callback) end
    end
    assert(header(other)):Fire("OnClick", "LeftButton")
    assert(header(other)):Fire("OnClick", "LeftButton")
    assert(castCount == 1 and selected == 2 and timeout, "repeated clicks request one switch while the native owner is closed")
    profession = 6
    TradeSkillFrame:Show()
    fixture:Emit("PROFESSION_CHANGED")
    flushTracked()
    timeout()
    assert(workbench.window:IsVisible() and selected == 3 and workbench.selectedRecipeId == other
        and not workbench.trackedClassicRequest and queue.GetJob(job.id) == job and queue.GetRevision() == queueRevision,
        "a settled owned profession opens the exact tracked row without affecting queued crafting")
    C_Timer.After = after
    GetTradeSkillLine, TradeSkillFrame_SetSelection, GetTradeSkillSelectionIndex = oldLine, oldSelect, oldSelected
    GetTradeSkillSubClassFilter, SetTradeSkillSubClassFilter = oldNativeFilter, oldSetNativeFilter
end

do
    local fixture, flush = dofile("Tests/ui_fixture.lua")("era", {workbenchSize = {width = 900, height = 852}}, function(context)
        local recipes = context.Catalog.Snapshot().recipesById
        for index = 1, 40 do
            local id = 900 + index
            recipes[id] = {id = id, recipeID = id, outputItemID = 1200 + index, outputKind = "item", yield = 1,
                professionId = 5, name = ("Fixture Recipe %02d"):format(index), learned = true, completeness = "complete",
                characterKey = context.state.characterKey, reagents = {{itemID = 300, quantity = 1}}, classicGroup = "Cloth"}
        end
    end)
    local work = fixture.UI
    local pref = work.saved.perProfession["5"]
    -- This fixture doesn't resolve anchors. Use the actual window and list insets.
    work.listPane.GetHeight = function() return work.classicDock:GetHeight() - 62 - 5 - 8 - 8 end
    local function toggle()
        work.classicViewToggle:Fire("OnClick", "LeftButton")
        flush()
    end
    local function rowFor(id)
        for _, row in ipairs(work.recipeRows) do
            if row:IsVisible() and row.record.recipe and row.record.recipe.id == id then return row end
        end
    end
    toggle()
    assert(work.classicDetailMode and work.classicDock:GetHeight() == 610)
    for _ = 1, 43 do work.listPane:Fire("OnMouseWheel", -1) end
    assert(rowFor(940)):Fire("OnClick", "LeftButton")
    flush()
    local authored, first = pref.scroll, work.recipeRows[1].record
    assert(authored > 0 and work.selectedRecipeId == 940 and rowFor(940))

    toggle()
    assert(not work.classicDetailMode and work.classicDock:GetHeight() == 852 and work.recipeRows[1].listIndex == 1
        and pref.scroll == authored and not work.recipeLater:IsShown(),
        "showing all recipes in expanded Flowcraft preserves the compact scroll preference")
    work.listPane:Fire("OnMouseWheel", -1)
    assert(pref.scroll == authored, "a scroll attempt in a list that already fits preserves the saved position")
    toggle()
    assert(work.classicDetailMode and pref.scroll == authored and work.recipeRows[1].record == first
        and work.selectedRecipeId == 940 and rowFor(940).selection:IsShown(),
        "returning to Native Details restores the original viewport and shows the same selected recipe")

    toggle()
    work.classicDock:SetHeight(680)
    local displayed = work.recipeRows[1].listIndex - 1
    assert(displayed > 2 and displayed < authored and pref.scroll == authored)
    work.listPane:Fire("OnMouseWheel", 1)
    assert(work.recipeRows[1].listIndex == displayed and pref.scroll == displayed - 1,
        "wheel scrolling starts from the rendered position when the saved preference is clamped")
    work.recipeSlider:Fire("OnValueChanged", 2)
    assert(work.recipeRows[1].listIndex == 3 and pref.scroll == 2)
    toggle()
    assert(work.classicDetailMode and work.recipeRows[1].listIndex == 3 and pref.scroll == 2,
        "a deliberate scrollbar move becomes the shared saved viewport")
end

do
    local priorCombat, priorDismiss = InCombatLockdown, HideUIPanel
    local combat, dismissals = false, 0
    local function open()
        return dofile("Tests/ui_fixture.lua")("era", nil, function()
            InCombatLockdown = function() return combat end
            HideUIPanel = function(owner)
                assert(owner == TradeSkillFrame and not combat)
                dismissals = dismissals + 1
                owner:Hide()
            end
        end)
    end
    local fixture, settle, _, events = open()
    local work = fixture.UI
    local close = work.classicClose
    assert(close:IsVisible() and close:IsEnabled() and close:GetAlpha() == 1)
    close:Fire("OnClick", "LeftButton")
    settle()
    assert(dismissals == 1 and not TradeSkillFrame:IsVisible() and not work.classicCover:IsVisible())

    TradeSkillFrame:Show()
    settle()
    assert(close:IsVisible() and close:IsEnabled())
    combat = true
    events.PLAYER_REGEN_DISABLED:Fire("OnEvent", "PLAYER_REGEN_DISABLED")
    assert(close:IsVisible() and not close:IsEnabled() and close:GetAlpha() < 1)
    close:Fire("OnClick", "LeftButton")
    settle()
    assert(dismissals == 1 and TradeSkillFrame:IsVisible() and work.classicCover:IsVisible(),
        "the replacement close control never attempts a protected dismissal during combat")

    combat = false
    events.PLAYER_REGEN_ENABLED:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    assert(close:IsEnabled() and close:GetAlpha() == 1)
    close:Fire("OnClick", "LeftButton")
    settle()
    assert(dismissals == 2 and not TradeSkillFrame:IsVisible() and not work.classicCover:IsVisible(),
        "the ordinary close click returns once combat ends")

    combat = true
    local during = open().UI.classicClose
    assert(during:IsVisible() and not during:IsEnabled() and during:GetAlpha() < 1,
        "the replacement X is already disabled when first created during combat")
    InCombatLockdown, HideUIPanel = priorCombat, priorDismiss
end

do
    local priorFlux, priorMode = Flux, CraftIsEnchanting
    local priorDisplay, priorName = GetCraftDisplaySkillLine, GetCraftName
    local ready, beastTraining, actions, opened = true, false, {}, {}
    local fixture = dofile("Tests/ui_fixture.lua")("era", nil, function(context)
        Flux = {SecureClickProxy = {
            Attach = function(tab, options) actions[tab] = options end,
            Refresh = function(tab)
                local action = actions[tab]
                action.armed = action.enabled() and action.spell() or nil
            end,
        }}
        TradeSkillFrame:Hide()
        CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
        CraftFrame:SetSize(384, 512)
        CraftIsEnchanting = function()
            if beastTraining then return false end
            if ready then return true end
        end
        GetCraftDisplaySkillLine = function()
            if beastTraining then return "Fixture Beast Training" end
            if ready then return "Verzauberkunst", 69, 150 end
        end
        GetCraftName = function() end
        context.Clients.ListProfessions = function()
            return {{id = 7412, spellID = 7412, skillLineID = 333, name = "Verzauberkunst"},
                {id = 2259, spellID = 2259, skillLineID = 171, name = "Alchimie"}}
        end
        context.Clients.CurrentProfessionID = function(_, owner)
            if ready and (not owner or owner == CraftFrame) then return 333 end
        end
        context.Clients.SwitchProfession = function(id) opened[#opened + 1] = id; return true end
    end)
    local classic, workbench = fixture.ClassicProfessions, fixture.UI
    classic.Refresh(CraftFrame)
    local surface = assert(classic.surfaces[CraftFrame])
    local rail = surface.tabBar
    local enchant, other = rail.buttons[1], rail.buttons[2]
    assert(enchant.selected and surface.craftCover and not actions[enchant].armed and actions[other].armed == 2259)

    ready = false
    classic.Refresh(CraftFrame)
    assert(surface.craftCover.loading and workbench.classicDock:IsVisible() and workbench.classicDock:GetParent() == CraftFrame
        and not workbench.professionID and not fixture.Clients.CurrentProfessionID(nil, CraftFrame))
    enchant:Fire("OnClick", "LeftButton")
    assert(enchant.selected and not actions[enchant].armed and not actions[enchant].enabled() and #opened == 0,
        "the current Enchanting tab stays selected without arming or recasting during the held loading cover")
    other:Fire("OnClick", "LeftButton")
    assert(actions[other].armed == 2259 and #opened == 1 and opened[1] == 2259,
        "another verified profession remains available while Enchanting loads")

    classic.HandleWindowEvent("CRAFT_SHOW")
    classic.Refresh(CraftFrame)
    assert(not surface.craftCover and not rail.frame:IsVisible() and not actions[enchant].armed,
        "an unqualified new native source cannot inherit the prior tab selection")
    ready = true
    classic.Refresh(CraftFrame)
    assert(rail.frame:IsVisible() and enchant.selected and surface.craftCover)
    ready, beastTraining = false, true
    classic.Refresh(CraftFrame)
    assert(not surface.craftCover and not rail.frame:IsVisible() and not actions[enchant].armed,
        "Beast Training releases the Enchanting selection and retains its own native window")
    Flux, CraftIsEnchanting = priorFlux, priorMode
    GetCraftDisplaySkillLine, GetCraftName = priorDisplay, priorName
end

do
    local fixture, flush = dofile("Tests/ui_fixture.lua")("classic")
    local workbench = fixture.UI
    workbench.listPane:SetHeight(76)
    workbench.RenderRecipes()
    local row = assert(workbench.recipeRows[1])
    local oldTooltip = GameTooltip
    local tip = {
        SetOwner = function(self, owner) self.owner = owner end,
        IsOwned = function(self, owner) return self.owner == owner end,
        SetItemByID = function(self, id) self.itemID = id end,
        Show = function(self) self.shown, self.shows = true, (self.shows or 0) + 1 end,
        Hide = function(self) self.shown = false end,
        IsShown = function(self) return self.shown end,
    }
    GameTooltip = tip
    row:Fire("OnEnter")
    assert(row.record.recipe.outputItemID == 100 and tip.shown and tip:IsOwned(row) and tip.itemID == 100)
    row:Fire("OnMouseWheel", -1)
    assert(row:IsVisible() and row.record.recipe.outputItemID == 110 and tip.shown and tip:IsOwned(row)
        and tip.itemID == 110, "a hovered pooled recipe row updates its tooltip when the list scrolls")
    local shows = tip.shows
    workbench.RenderRecipes()
    assert(tip.shown and tip.shows == shows, "repainting the same recipe keeps its tooltip open without resetting it")

    workbench.classicVisible = {{header = true, key = "fixture:category", name = "Fixture Category", depth = 0}}
    workbench.RenderRecipes()
    assert(row:IsVisible() and row.record.header and not tip.shown,
        "rebinding a hovered recipe row to a heading closes its item tooltip")

    workbench.classicVisible = nil
    workbench.RenderRecipes()
    row:Fire("OnEnter")
    assert(tip.shown and tip:IsOwned(row))
    tip:SetOwner(UIParent)
    row:Fire("OnLeave")
    assert(tip.shown and tip:IsOwned(UIParent), "leaving a row leaves an unrelated tooltip owner alone")
    row:Fire("OnEnter")
    workbench.search:SetText("No matching recipe")
    workbench.search:Fire("OnTextChanged", true)
    flush()
    assert(not row:IsVisible() and not tip.shown, "filtering out the hovered row closes its tooltip")
    GameTooltip = oldTooltip
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("classic")
    local pane = fixture.ClassicRecipeDetails.Attach(UIParent, {bagCount = function() return 2 end})
    local recipe = {id = "fixture:overflow", name = "Fixture Reagent Layout", outputItemID = 101,
        reagents = {{itemID = 201, quantity = 1}, {itemID = 202, quantity = 2},
            {itemID = 203, quantity = 3}, {itemID = 204, quantity = 4}}}
    pane.materials:SetHeight(80)
    pane:Render(recipe)
    assert(pane.reagentRows[1].itemID == 201 and pane.reagentRows[2].itemID == 202
        and pane.reagentRows[1]:GetHeight() == 40 and pane.reagentRows[2]:GetHeight() == 40
        and pane.scrollRange:IsShown() and pane.reagentNext:IsShown() and pane.reagentNext:IsEnabled()
        and not pane.reagentPrevious:IsEnabled(), "two full material rows fit above the overflow controls")
    local lookup = pane.itemInfo
    local reads = 0
    pane.itemInfo = function(id)
        reads = reads + 1
        return lookup(id)
    end
    pane:SetWidth(pane:GetWidth() + 8)
    pane.materials:SetSize(pane.materials:GetWidth() + 5, 95)
    assert(reads == 0 and pane.reagentRows[1].itemID == 201 and pane.reagentRows[2].itemID == 202,
        "details viewport resize reuses material rows at the same capacity")
    pane.materials:SetHeight(130)
    assert(reads == 3 and pane.reagentRows[3]:IsVisible() and pane.reagentRows[3].itemID == 203,
        "crossing the material capacity boundary paints the newly visible reagent")
    pane.materials:SetHeight(80)
    assert(reads == 5 and not pane.reagentRows[3]:IsShown(),
        "shrinking the viewport repaints its smaller capacity")
    pane.itemInfo = lookup
    pane.materials:Fire("OnMouseWheel", -1)
    assert(pane.materialOffset == 1 and pane.reagentRows[1].itemID == 202 and pane.reagentPrevious:IsEnabled(),
        "wheel scrolling advances the visible recipe materials")
    pane.reagentNext:Fire("OnClick", "LeftButton")
    assert(pane.reagentRows[2].itemID == 204 and not pane.reagentNext:IsEnabled(),
        "the next control can reveal the last reagent and stops at the end")
    pane.reagentPrevious:Fire("OnClick", "LeftButton")
    assert(pane.materialOffset < 2 and pane.reagentNext:IsEnabled(), "the previous control makes earlier rows reachable")
    pane.reagentNext:Fire("OnClick", "LeftButton")
    pane:Render({id = "fixture:short", name = "Fixture Single Reagent", outputItemID = 102,
        reagents = {{itemID = 205, quantity = 1}}})
    assert(pane.materialOffset == 0 and pane.reagentRows[1].itemID == 205 and not pane.reagentRows[2]:IsShown()
        and not pane.scrollRange:IsShown() and not pane.reagentNext:IsShown() and not pane.reagentPrevious:IsShown(),
        "selecting another recipe resets material scrolling and hides unused rows and controls")
end

do
    local fixture, flushSearch = dofile("Tests/ui_fixture.lua")("classic")
    local workbench = fixture.UI
    workbench.ShowNative()
    local pane = workbench.classicDetails
    assert(pane:IsVisible())
    local selected = assert(workbench.selectedRecipeId)
    local prefs = workbench.saved.perProfession[tostring(workbench.professionID)]
    local link = "|cffffffff|Hitem:110::::::::|h[Mooncloth]|h|r"
    local oldGetItemInfo, oldItemAPI = GetItemInfo, C_Item
    local oldModifiedClick, oldInsertLink, oldDressUp = IsModifiedClick, ChatEdit_InsertLink, DressUpItemLink
    C_Item = nil
    GetItemInfo = function(id)
        if id ~= 110 and id ~= 207 then return oldGetItemInfo(id) end
    end
    pane.materials:SetHeight(130)
    pane:Render({id = "fixture:reagent-search", name = "Fixture Recipe", reagents = {
        {itemID = 110, quantity = 1, link = link}, {itemID = 300, quantity = 1, name = "Thread"},
        {itemID = 207, quantity = 1},
    }})
    local linked, named, unavailable = pane.reagentRows[1], pane.reagentRows[2], pane.reagentRows[3]
    local modifier, linkedInChat, dressedUp
    IsModifiedClick = function(action) return modifier and (not action or action == modifier) end
    ChatEdit_InsertLink = function(itemLink) linkedInChat = itemLink; return true end
    DressUpItemLink = function(itemLink) dressedUp = itemLink end

    linked:Fire("OnClick", "RightButton")
    linked:Fire("OnClick")
    unavailable:Fire("OnClick", "LeftButton")
    assert(workbench.search:GetText() == "", "only an explicit left-click with known reagent text starts a search")
    modifier = "CHATLINK"
    linked:Fire("OnClick", "LeftButton")
    named:Fire("OnClick", "LeftButton")
    modifier = "DRESSUP"
    linked:Fire("OnClick", "LeftButton")
    assert(linkedInChat == link and dressedUp == link and workbench.search:GetText() == "",
        "item modifiers keep their own actions even when a reagent has no link")

    modifier = nil
    named:Fire("OnClick", "LeftButton")
    assert(workbench.search:GetText() == "Thread", "a verified reagent name works without an item link")
    prefs.scroll = 3
    linked:Fire("OnClick", "LeftButton")
    flushSearch()
    assert(workbench.search:GetText() == "Mooncloth" and prefs.search == "Mooncloth" and prefs.scroll == 0
        and workbench.list[1].recipe.id == 33 and workbench.selectedRecipeId == selected,
        "a known link searches the owned list without replacing the selected recipe")

    GetItemInfo, C_Item = oldGetItemInfo, oldItemAPI
    IsModifiedClick, ChatEdit_InsertLink, DressUpItemLink = oldModifiedClick, oldInsertLink, oldDressUp
end

do
    local fixture, flushDetails, _, events = dofile("Tests/ui_fixture.lua")("classic")
    local workbench, catalog = fixture.UI, fixture.Catalog
    local recipe = catalog.Get(11)
    recipe.legacy = true
    recipe.reagents = {{itemID = 200, quantity = 2}, {itemID = 300, quantity = 3}}
    local oldSelection, oldCount = GetTradeSkillSelectionIndex, GetTradeSkillNumReagents
    local oldInfo, oldLink = GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    local slots = {{itemID = 300, quantity = 3, have = 9, name = "Native item 300", icon = 132810},
        {itemID = 200, quantity = 2, have = 0, name = "Native item 200", icon = 132811}}
    local active = recipe
    GetTradeSkillSelectionIndex = function() return 1 end
    GetTradeSkillNumReagents = function(index) assert(index == 1); return #slots end
    GetTradeSkillReagentInfo = function(index, slot)
        assert(index == 1)
        local reagent = slots[slot]
        return reagent.name, reagent.icon, reagent.quantity, reagent.have
    end
    GetTradeSkillReagentItemLink = function(index, slot)
        assert(index == 1)
        return "|Hitem:" .. slots[slot].itemID .. ":0:7|h[Native reagent]|h"
    end
    catalog.GetNativePrioritySelection = function(owner)
        assert(owner == TradeSkillFrame)
        return recipe.professionId, active
    end
    catalog.MatchLegacyLive = function(candidate, index) return index == 1 and candidate == active end
    fixture.Clients.ReadClassicTradeSkillAvailability = function(index)
        assert(index == 1)
        return 0
    end
    workbench.ShowNative()
    workbench.selectedRecipeId, workbench.nativeRecipeId = recipe.id, recipe.id
    local pane = workbench.classicDetails
    assert(pane:IsVisible())
    pane.materials:SetHeight(130)
    pane.bagCount = function() return 5 end
    local cacheReady = false
    pane.itemInfo = function(id)
        if cacheReady then return "Cached item " .. id, 132815 end
    end
    flushDetails()
    workbench.RenderClassicDetails()
    local exactLink = GetTradeSkillReagentItemLink(1, 2)
    assert(pane.reagentRows[1].itemID == 300 and pane.reagentRows[2].itemID == 200
        and pane.reagentRows[1].count:GetText() == "9 / 3" and pane.reagentRows[2].count:GetText() == "0 / 2"
        and pane.reagentRows[1].link == GetTradeSkillReagentItemLink(1, 1) and pane.reagentRows[2].link == exactLink
        and recipe.reagents[1].itemID == 200 and recipe.reagents[2].itemID == 300,
        "live native reagent order, counts, and links leave the canonical catalog order intact")
    assert(pane.reagentRows[1].name:GetText() == "Native item 300" and pane.reagentRows[1].icon.texture == 132810
        and pane.reagentRows[1].searchName == "Native item 300"
        and pane.reagentRows[2].name:GetText() == "Native item 200" and pane.reagentRows[2].icon.texture == 132811,
        "verified native reagent names and icons paint before generic item data is ready")

    local paints = {name = 0, icon = 0, count = 0, color = 0}
    local function countPaint(widget, method, field)
        local paint = widget[method]
        widget[method] = function(self, ...)
            paints[field] = paints[field] + 1
            if field == "color" then self.paintRed = (...) end
            return paint(self, ...)
        end
    end
    for _, row in ipairs(pane.reagentRows) do
        countPaint(row.name, "SetText", "name")
        countPaint(row.icon, "SetTexture", "icon")
        countPaint(row.count, "SetText", "count")
        countPaint(row.count, "SetTextColor", "color")
    end

    local catalogRevision = catalog.Snapshot().revision
    slots[2].have = 1
    events.BAG_UPDATE_DELAYED:Fire("OnEvent", "BAG_UPDATE_DELAYED")
    flushDetails()
    assert(pane.reagentRows[1].count:GetText() == "9 / 3" and pane.reagentRows[2].count:GetText() == "1 / 2"
        and pane.recipe == recipe and catalog.Snapshot().revision == catalogRevision,
        "a native bag event repaints owned reagent counts even when the recipe still cannot be crafted")
    assert(paints.name == 0 and paints.icon == 0 and paints.count == 1 and paints.color == 1
        and pane.reagentRows[2].count.paintRed == 1,
        "bag updates write only the changed visible reagent count and color")
    slots[2].have = 2
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[2].count:GetText() == "2 / 2" and pane.reagentRows[2].count.paintRed == 0.90,
        "reagent count paint updates when the carried quantity meets the requirement")

    slots[2].have = 0
    events.TRADE_SKILL_UPDATE:Fire("OnEvent", "TRADE_SKILL_UPDATE")
    flushDetails()
    assert(pane.reagentRows[2].count:GetText() == "0 / 2" and pane.recipe == recipe
        and catalog.Snapshot().revision == catalogRevision,
        "a native TradeSkill update repaints the selected recipe without a catalog revision change")

    slots[1].have = nil
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].count:GetText() == "5 / 3" and pane.reagentRows[2].count:GetText() == "0 / 2",
        "a missing native count uses the existing inventory fallback for that item")

    cacheReady = true
    local namePaints, iconPaints = paints.name, paints.icon
    local nameLabel = pane.reagentRows[1].name
    local setName = nameLabel.SetText
    nameLabel.SetText = function() error("fixture interrupted reagent name paint") end
    slots[1].name, slots[1].icon = nil, 134400
    local painted, failure = pcall(workbench.RenderClassicDetails)
    nameLabel.SetText = setName
    assert(not painted and failure:find("fixture interrupted reagent name paint", 1, true)
        and pane.reagentRows[1].tooltipName == "Cached item 300" and nameLabel:GetText() == "Native item 300",
        "tooltip data can advance before the visible reagent name is written")
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].name:GetText() == "Cached item 300" and pane.reagentRows[1].icon.texture == 132815
        and pane.reagentRows[2].name:GetText() == "Native item 200",
        "one missing or placeholder native field retains the available generic fallback for that item")
    assert(paints.name == namePaints + 1 and paints.icon == iconPaints + 1,
        "the affected row still repaints when native metadata gives way to generic data")

    slots[1].itemID = 301
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].itemID == 200 and pane.reagentRows[2].itemID == 300
        and pane.reagentRows[1].count:GetText() == "5 / 2" and pane.reagentRows[2].count:GetText() == "5 / 3"
        and pane.reagentRows[1].link ~= exactLink and pane.reagentRows[1].name:GetText() == "Cached item 200"
        and pane.reagentRows[2].icon.texture == 132815,
        "an unexpected native item rejects the live order, counts, links, and metadata for the whole sample")

    slots[1].itemID, slots[1].have, slots[1].quantity = 300, 9, 1
    slots[1].name, slots[1].icon = "Native item 300", 132810
    slots[3] = {itemID = 300, quantity = 2, have = 9, name = "Conflicting name", icon = 132816}
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].itemID == 300 and pane.reagentRows[1].count:GetText() == "9 / 3"
        and pane.reagentRows[2].itemID == 200 and #pane.reagentRows == 2
        and pane.reagentRows[1].name:GetText() == "Cached item 300" and pane.reagentRows[1].icon.texture == 132815,
        "repeated slots keep the aggregate quantity and use generic data for conflicting native metadata")

    slots[1], slots[2] = slots[2], slots[1]
    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].itemID == 200 and pane.reagentRows[2].itemID == 300,
        "a newly verified order replaces the previous native layout for the same recipe")

    slots[1], slots[2] = slots[2], slots[1]
    slots[1].quantity, slots[3] = 3, nil
    local otherRecipe = catalog.Get(33)
    local readReagentInfo = GetTradeSkillReagentInfo
    GetTradeSkillReagentInfo = function(index, slot)
        if slot == #slots then active = otherRecipe end
        return readReagentInfo(index, slot)
    end
    workbench.RenderClassicDetails()
    GetTradeSkillReagentInfo = readReagentInfo
    assert(active == otherRecipe and GetTradeSkillSelectionIndex() == 1
        and pane.reagentRows[1].itemID == 200 and pane.reagentRows[2].itemID == 300
        and pane.reagentRows[1].count:GetText() == "5 / 2" and pane.reagentRows[2].count:GetText() == "5 / 3"
        and pane.reagentRows[1].link ~= exactLink and pane.reagentRows[1].name:GetText() == "Cached item 200",
        "rebinding the same native index during reagent reads discards the entire live sample")

    workbench.RenderClassicDetails()
    assert(pane.reagentRows[1].count:GetText() == "5 / 2" and pane.reagentRows[2].count:GetText() == "5 / 3",
        "stale native index hints cannot supply another recipe's reagent counts")

    local oldCraftFrame, oldCraftSelection, oldCraftCount = CraftFrame, GetCraftSelectionIndex, GetCraftNumReagents
    local oldCraftInfo, oldCraftLink = GetCraftReagentInfo, GetCraftReagentItemLink
    local oldForeign, oldTooltip = catalog.IsForeignSession, GameTooltip
    CraftFrame = CreateFrame("Frame", nil, UIParent)
    GetCraftSelectionIndex, GetCraftNumReagents = GetTradeSkillSelectionIndex, GetTradeSkillNumReagents
    GetCraftReagentInfo, GetCraftReagentItemLink = GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    recipe.legacyCraft = true
    local craftActive = recipe
    catalog.IsForeignSession = function() return true end
    catalog.GetNativePrioritySelection = function(owner)
        assert(owner == CraftFrame)
        return craftActive.professionId, craftActive
    end
    local craftCounts, craftLinks, craftOrder, craftItems = fixture.ClassicRecipeDetails.ReadReagentCounts(CraftFrame, recipe, 1)
    assert(craftCounts[200] == 0 and craftCounts[300] == 9 and craftLinks[200] == exactLink
        and craftOrder[1] == 300 and craftOrder[2] == 200 and craftItems[200].name == "Native item 200"
        and craftItems[300].icon == 132810
        and not fixture.ClassicRecipeDetails.ReadReagentCounts(TradeSkillFrame, recipe, 1),
        "owned Enchanting retains its exact reagent order, counts, links and metadata with a background linked book")
    local enchant = {id = "fixture:linkless-enchant", name = "Fixture Enchant", professionId = 333,
        legacy = true, legacyCraft = true, legacyFingerprint = "enchant:200x2"}
    local shownRow, title
    GameTooltip = {
        SetOwner = function(_, owner) assert(owner == pane.output) end,
        SetCraftSpell = function(_, row) shownRow = row end,
        SetText = function(_, value) title = value end,
        Show = function() end,
    }
    craftActive = enchant
    pane:Render(enchant, {nativeOwner = CraftFrame, nativeIndex = 1})
    pane.output:Fire("OnEnter")
    assert(shownRow == 1 and not title, "an exact selected enchant without a link uses the native spell tooltip")
    shownRow = nil
    craftActive = {id = enchant.id, professionId = enchant.professionId, legacyFingerprint = "enchant:200x1"}
    pane.output:Fire("OnEnter")
    assert(not shownRow and title == enchant.name, "the linkless tooltip refuses a different live recipe fingerprint")
    catalog.IsForeignSession, GameTooltip = oldForeign, oldTooltip
    CraftFrame, GetCraftSelectionIndex, GetCraftNumReagents = oldCraftFrame, oldCraftSelection, oldCraftCount
    GetCraftReagentInfo, GetCraftReagentItemLink = oldCraftInfo, oldCraftLink
    GetTradeSkillSelectionIndex, GetTradeSkillNumReagents = oldSelection, oldCount
    GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink = oldInfo, oldLink
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("era")
    local view = fixture.ClassicLinkedRecipes.Attach(CreateFrame("Frame", nil, UIParent))
    local expanded, expansions = false, 0
    local original = {}
    local function mock(name, method)
        original[#original + 1] = {name, _G[name]}
        _G[name] = method
    end
    mock("IsTradeSkillLinked", function() return true, "Fixture Tailor" end)
    mock("GetTradeSkillLine", function() return "Tailoring", 175, 225 end)
    mock("GetNumTradeSkills", function() return expanded and 4 or 3 end)
    mock("GetTradeSkillInfo", function(index)
        if index == 1 then return "Cloth", "header", 0, expanded end
        if expanded and index == 2 then return "Azure Silk Hood", "optimal" end
        if index == (expanded and 3 or 2) then return "Bags", "header", 0, true end
        return "Linen Bag", "trivial"
    end)
    mock("GetTradeSkillItemLink", function(index)
        if expanded and index == 2 then return "|Hitem:7048:0|h[Azure Silk Hood]|h" end
        if index == (expanded and 4 or 3) then return "|Hitem:4238:0|h[Linen Bag]|h" end
    end)
    mock("ExpandTradeSkillSubClass", function(index)
        assert(index == 1)
        expanded, expansions = true, expansions + 1
    end)
    mock("SetTradeSkillItemNameFilter", function() error("the linked query stays inside the addon") end)
    view:Refresh(TradeSkillFrame)
    local closed = view.filtered[1]
    assert(closed.name == "Cloth" and closed.nativeCollapsed)
    local viewport = view.viewport
    local oldWidth, oldHeight = viewport:GetSize()
    local row = view.buttons[1]
    local rowHeight = row:GetHeight()
    viewport:SetSize(250, rowHeight * 2)
    assert(view.visibleRows == 2 and view.buttons[2]:IsShown() and view.maxOffset == 1)
    local originalText, paints = row.title.SetText, 0
    row.title.SetText = function(self, value)
        paints = paints + 1
        return originalText(self, value)
    end
    view:SetWidth(view:GetWidth() - 13)
    viewport:SetSize(237, rowHeight * 2 + 1)
    assert(paints == 0 and view.buttons[1].row == closed and view.visibleRows == 2,
        "linked list geometry can change inside the same row capacity")
    viewport:SetHeight(rowHeight * 3)
    assert(paints == 1 and view.buttons[3]:IsShown() and view.maxOffset == 0,
        "crossing the next row threshold updates the list and scroll range")
    viewport:SetSize(oldWidth, oldHeight)
    row.title.SetText = originalText
    view.search:SetText("Cloth")
    assert(#view.filtered == 1 and view.filtered[1] == closed
        and not (view.unsearchedSections and view.unsearchedSections[closed]))

    view.search:SetText("Azure Silk Hood")
    local disclosure = view.buttons[1]
    assert(#view.filtered == 1 and view.filtered[1] == closed and view.unsearchedSections[closed]
        and disclosure:IsVisible() and disclosure.disclosure:GetText() == "+" and disclosure.disclosure:IsShown()
        and expansions == 0 and not view.empty:IsShown(),
        "an unrelated collapsed native heading remains available during a linked recipe-name search")
    disclosure:Fire("OnClick", "LeftButton")
    assert(expansions == 1 and view.search:GetText() == "Azure Silk Hood" and #view.filtered == 2
        and view.filtered[2].name == "Azure Silk Hood" and view.filtered[2].itemID == 7048
        and not next(view.unsearchedSections),
        "only explicit disclosure expands the exact linked group while retaining the query")
    view.search:SetText("Unlearned pattern")
    assert(#view.filtered == 0 and view.empty:IsShown() and expansions == 1,
        "a fully inspected linked list can still report no matches")
    for _, entry in ipairs(original) do _G[entry[1]] = entry[2] end
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("classic")
    local view = fixture.ClassicLinkedRecipes.Attach(CreateFrame("Frame", nil, UIParent))
    local detail, owner = view.detail, TradeSkillFrame
    local description = string.rep("Long linked recipe description. ", 18)
    local requirementName = string.rep("Linked workstation. ", 14)
    local toolName = "Linked tool"
    local requirements = fixture.L.clients
    local requirement = requirements.requirementMet:format(requirementName)
    local original = {}
    local function mock(name, method)
        original[#original + 1] = {name, _G[name]}
        _G[name] = method
    end
    local linkOwner, forceStaleLink, modified, openedLink = "Fixture crafter"
    mock("IsTradeSkillLinked", function() return true, linkOwner end)
    mock("GetTradeSkillLine", function() return "Tailoring", 70, 75 end)
    mock("GetNumTradeSkills", function() return 2 end)
    mock("GetTradeSkillInfo", function(index) return "Linked recipe " .. index, "optimal" end)
    mock("GetTradeSkillItemLink", function(index) return "|Hitem:" .. (71110 + index) .. "|h[Output]|h" end)
    mock("GetTradeSkillRecipeLink", function() end)
    mock("GetTradeSkillDescription", function(index) return index == 1 and description end)
    mock("GetTradeSkillNumReagents", function(index) return index == 1 and 8 or 1 end)
    mock("GetTradeSkillReagentInfo", function(_, slot) return "Linked reagent " .. slot, 134400, slot end)
    local function reagentLink(index, slot)
        return "|Hitem:" .. (71110 + index * 10 + slot) .. "|h[Linked reagent " .. slot .. "]|h"
    end
    mock("GetTradeSkillReagentItemLink", function(index, slot)
        return reagentLink(index + (forceStaleLink and 1 or 0), slot)
    end)
    mock("IsModifiedClick", function(action) return modified and action == "CHATLINK" end)
    mock("HandleModifiedItemClick", function(link) openedLink = link end)
    mock("SelectTradeSkill", function() error("linked preview must stay read-only") end)
    local tooltip = {
        SetOwner = function(self, button) self.owner = button end,
        IsOwned = function(self, button) return self.owner == button end,
        SetHyperlink = function(self, link) self.link = link end,
        Show = function(self) self.shown = true end,
        Hide = function(self) self.shown = false end,
    }
    mock("GameTooltip", tooltip)
    local stationMet, toolMet, changingSource = true, nil, nil
    mock("GetTradeSkillTools", function(index)
        if index ~= 1 then return end
        if changingSource then linkOwner = changingSource end
        if stationMet ~= nil and toolMet ~= nil then return requirementName, stationMet, toolName, toolMet end
        if stationMet ~= nil then return requirementName, stationMet end
        if toolMet ~= nil then return toolName, toolMet end
    end)
    local oldNewTicker = C_Timer.NewTicker
    C_Timer.NewTicker = function(interval, callback)
        assert(interval == 0.75)
        return {Tick = callback, Cancel = function(self) self.cancelled = true end}
    end
    local catalog = assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", {L = fixture.L, target = "classic"})
    fixture.Catalog.ReadLinkedRequirements = catalog.ReadLinkedRequirements
    fixture.Catalog.ReconcileRequirements = catalog.ReconcileRequirements
    detail.measure.GetStringHeight = function(self)
        if self:GetText() == description then return 104 end
        if self:GetText() == requirement then return 80 end
        return 14
    end

    view:SetSize(729, 381)
    detail.bodyScroll:SetSize(384, 289)
    view:Refresh(owner)
    assert(view:IsVisible() and detail.bodyScroll.scrollChild == detail.body and detail.bodyScroll.clips
        and detail.description:GetHeight() == 104 and detail.tools:GetHeight() == 80
        and detail.output:GetParent() == detail and detail.bodySlider:IsShown() and detail.bodyMaximum == 119,
        "linked details keep the header fixed while the full description, requirements and reagents can scroll")
    detail.bodyScroll:Fire("OnMouseWheel", -1)
    assert(detail.bodyOffset == 46 and detail.bodyScroll.verticalScroll == 46,
        "the linked details body scrolls by wheel")
    detail.materials[1]:Fire("OnMouseWheel", -1)
    assert(detail.bodyOffset == 92, "linked reagents keep wheel scrolling available")
    detail.bodySlider:Fire("OnValueChanged", 0)
    local last = detail.materials[8]
    assert(detail.bodyOffset == detail.bodyMaximum and detail.bodyScroll.verticalScroll == 119
        and detail.bodyOffset + detail.bodyScroll:GetHeight() == detail.body:GetHeight()
        and last:GetParent() == detail.body and last.quantity:GetText() == "×8",
        "the scrollbar exposes the last reagent within the clipped details pane")

    modified = true
    last:Fire("OnClick", "LeftButton")
    assert(openedLink == reagentLink(1, 8), "a scrolled linked reagent keeps its exact native action metadata")
    last:Fire("OnEnter")
    assert(tooltip.shown and tooltip.link == reagentLink(1, 8))
    view:Refresh(owner)
    assert(tooltip.shown and tooltip.link == reagentLink(1, 8),
        "refreshing an unchanged reagent leaves its hover tooltip open")
    forceStaleLink, openedLink = true, nil
    last:Fire("OnClick", "LeftButton")
    assert(not openedLink, "scrolling cannot link a stale native reagent")
    last:Fire("OnEnter")
    assert(not tooltip.shown, "hovering cannot expose a cached reagent link after its exact native link changed")
    forceStaleLink, modified = nil, nil

    view:Refresh(owner)
    assert(detail.bodyOffset == 119, "refreshing the same linked recipe preserves detail scroll")
    local requirementTicker = assert(view.requirementTicker)
    stationMet = false
    requirementTicker:Tick()
    assert(detail.tools:GetHeight() == 14 and detail.bodyMaximum == 53 and detail.bodyOffset == 53,
        "live requirements reflow the body and clamp scroll to its new extent")
    stationMet = true
    requirementTicker:Tick()
    assert(detail.bodyMaximum == 119 and detail.bodyOffset == 53,
        "a longer live requirement keeps the current scroll position")
    detail.bodyScroll:SetHeight(500)
    assert(detail.bodyOffset == 0 and not detail.bodySlider:IsShown(),
        "enlarging the window clamps linked details and hides the unnecessary scrollbar")
    detail.bodyScroll:SetHeight(289)
    detail.bodyScroll:Fire("OnMouseWheel", -1)
    stationMet, toolMet = false, true
    requirementTicker:Tick()
    assert(detail.tools:GetText() == requirements.requires:format(requirementName)
        .. "  " .. requirements.requirementMet:format(toolName), "linked requirements can report opposite live states")
    stationMet = nil
    requirementTicker:Tick()
    assert(detail.tools:GetText() == requirements.requirementMet:format(toolName)
        .. "  " .. requirements.requirementUnknown:format(requirementName),
        "an omitted linked workstation is unconfirmed while the current tool result stays green")
    toolMet = nil
    requirementTicker:Tick()
    assert(detail.tools:GetText():find(requirements.requirementUnknown:format(toolName .. ", " .. requirementName), 1, true)
        and view.requirementTicker == requirementTicker and not requirementTicker.cancelled,
        "an empty linked sample keeps remembered names neutral and retries without a native refresh")
    stationMet, toolMet = true, false
    requirementTicker:Tick()
    assert(detail.tools:GetText() == requirements.requires:format(toolName) .. "  " .. requirement,
        "a later live sample can update both colors independently")

    changingSource = "Another fixture crafter"
    requirementTicker:Tick()
    assert(detail.tools:GetText() == "" and requirementTicker.cancelled and not view.requirementTicker,
        "a source switch during the native read clears the old tuple without painting it against the new book")
    changingSource, stationMet, toolMet = nil, nil, nil
    view:Refresh(owner)
    local newRequirementTicker = assert(view.requirementTicker)
    assert(detail.bodyOffset == 0 and detail.tools:GetText() == "" and newRequirementTicker ~= requirementTicker,
        "switching the linked source resets detail scroll and starts a fresh watch without remembered requirements")
    stationMet = true
    newRequirementTicker:Tick()
    assert(detail.tools:GetText() == requirement)
    detail.bodyScroll:Fire("OnMouseWheel", -1)
    local first = detail.materials[1]
    first:Fire("OnEnter")
    assert(tooltip.shown and tooltip.link == reagentLink(1, 1))
    view.buttons[2]:Fire("OnClick", "LeftButton")
    assert(detail.bodyOffset == 0 and not detail.bodySlider:IsShown() and not last:IsShown() and not last.itemLink,
        "selecting another linked recipe clears old scroll and recycled reagent metadata")
    assert(first:IsShown() and not tooltip.shown, "reusing the visible reagent button closes the previous tooltip")
    first:Fire("OnEnter")
    assert(tooltip.shown and tooltip.link == reagentLink(2, 1), "the recycled reagent opens its new exact tooltip")
    assert(view.requirementTicker == newRequirementTicker and detail.tools:GetText() == "",
        "a fresh linked recipe starts with no remembered requirements while its row remains readable")
    view:Hide()
    assert(newRequirementTicker.cancelled and not view.requirementTicker,
        "hiding linked details stops the requirement watch")
    C_Timer.NewTicker = oldNewTicker
    for _, entry in ipairs(original) do _G[entry[1]] = entry[2] end
end

do
    local fixture, flush, _, events = dofile("Tests/ui_fixture.lua")("classic")
    local original = {}
    local function mock(name, method)
        original[#original + 1] = {name, _G[name]}
        _G[name] = method
    end
    local source, names = "Fixture crafter", {"Linked recipe A", "Linked recipe B"}
    local items, spells, modified, opened = {}, {}
    local function itemLink(id) return "|Hitem:" .. id .. "|h[Output]|h" end
    fixture.Catalog.IsForeignSession = function() return true end
    fixture.Clients.ProfessionSkillLineID = function(id, name) return name == "Tailoring" and 197 or id end
    mock("IsTradeSkillLinked", function() return true, source end)
    mock("GetTradeSkillLine", function() return "Tailoring", 70, 75 end)
    mock("GetNumTradeSkills", function() return 3 end)
    mock("GetTradeSkillInfo", function(index)
        if index == 1 then return "Cloth", "header", 0, true end
        return names[index - 1], "optimal"
    end)
    mock("GetTradeSkillItemLink", function(index) return items[index] and itemLink(items[index]) end)
    mock("GetTradeSkillRecipeLink", function(index)
        return spells[index] and "|Henchant:" .. spells[index] .. "|h[Formula]|h"
    end)
    mock("GetTradeSkillNumReagents", function() return 8 end)
    mock("GetTradeSkillReagentInfo", function(_, slot) return "Material " .. slot, 134400, slot end)
    mock("IsModifiedClick", function(action) return modified and action == "CHATLINK" end)
    mock("HandleModifiedItemClick", function(link) opened = link end)
    mock("SelectTradeSkill", function() error("linked preview must stay read-only") end)
    local function signal(event)
        events[event]:Fire("OnEvent", event)
        flush()
    end

    signal("TRADE_SKILL_SHOW")
    local view = assert(fixture.UI.classicReadOnly)
    local detail = view.detail
    view.buttons[3]:Fire("OnClick", "LeftButton")
    assert(view.selected and view.selected.index == 3 and not view.selected.identity)
    detail.bodyScroll:SetSize(304, 110)
    detail.bodyScroll:Fire("OnMouseWheel", -1)
    local offset = detail.bodyOffset
    assert(offset > 0)
    items[2], items[3] = 71112, 71113
    signal("TRADE_SKILL_UPDATE")
    assert(view.selected and view.selected.identity == "item:71113" and detail.output.itemLink == itemLink(71113)
        and detail.output.title:GetText() == names[2] and detail.bodyOffset == offset,
        "item links hydrate the selected linked recipe without losing its selection or details scroll")
    spells[2], spells[3] = 97712, 97713
    signal("TRADE_SKILL_UPDATE")
    assert(view.selected and view.selected.identity == "spell:97713" and detail.output.title:GetText() == names[2]
        and detail.bodyOffset == offset, "a matching formula link upgrades the selected item identity")
    modified = true
    detail.output:Fire("OnClick", "LeftButton")
    assert(opened == itemLink(71113), "the hydrated recipe retains the exact link action")
    items[3], opened = 72113, nil
    detail.output:Fire("OnClick", "LeftButton")
    assert(not opened, "a staged output button still rejects a changed live link")

    source, items, spells, modified = "Another crafter", {[2] = 71112, [3] = 71113}, {}, nil
    signal("TRADE_SKILL_SHOW")
    assert(view.selected and view.selected.index == 2 and detail.bodyOffset == 0,
        "a new linked source resets the previous selection and scroll")
    view.buttons[3]:Fire("OnClick", "LeftButton")
    items[3], spells[3] = 72113, 97713
    signal("TRADE_SKILL_UPDATE")
    assert(not view.selected and detail.output.title:GetText() == fixture.L.pickRecipe,
        "a formula with a different output link cannot inherit the old item selection")

    source, names, items, spells = "Duplicate recipes", {"Same linked name", "Same linked name"}, {}, {}
    signal("TRADE_SKILL_SHOW")
    assert(view.selected and view.selected.index == 2 and not view.selected.identity)
    items[2] = 71112
    signal("TRADE_SKILL_UPDATE")
    signal("TRADE_SKILL_UPDATE")
    assert(not view.selected and #view.filtered == 3 and not detail.output.itemLink,
        "ambiguous hydration does not transfer selection to the recipe with the recycled old key")
    view.buttons[2]:Fire("OnClick", "LeftButton")
    assert(view.selected and view.selected.identity == "item:71112", "an explicit click can select the hydrated duplicate")
    for _, entry in ipairs(original) do _G[entry[1]] = entry[2] end
end

do
    local fixture, flush = dofile("Tests/ui_fixture.lua")("classic")
    local previousFrame, previousSkillLine = CraftFrame, GetCraftDisplaySkillLine
    TradeSkillFrame:Hide()
    CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
    CraftFrame:SetSize(384, 512)
    GetCraftDisplaySkillLine = function() end
    fixture.Clients.CurrentProfessionID = function(_, owner) if owner == CraftFrame then return 333 end end
    fixture.Clients.ListProfessions = function()
        return {
            {id = 7412, skillLineID = 333, spellID = 7412, name = "Verzauberkunst", texture = 90123, rank = 69, maxRank = 150},
            {id = 2259, skillLineID = 171, spellID = 2259, name = "Alchimie", texture = 90124},
        }
    end
    fixture.ClassicProfessions.Refresh(CraftFrame)
    flush()
    local workbench = fixture.UI
    assert(workbench.classicDock:IsVisible() and workbench.classicPortrait.texture == 90123
        and workbench.classicTitle:GetText() == "Verzauberkunst" and workbench.classicRankText:GetText():find("69/150", 1, true),
        "canonical CraftFrame Enchanting uses the ranked opener's portrait and saved profession display while the native line is unavailable")
    CraftFrame, GetCraftDisplaySkillLine = previousFrame, previousSkillLine
end

do
    local fixture, flush, stock = dofile("Tests/ui_fixture.lua")("forever")
    local workbench, queue = fixture.UI, fixture.Queue
    ProfessionsFrame:Hide()
    flush()
    stock[200], stock[300] = 0, 0
    local catalog = fixture.Catalog.Snapshot()
    local function accept(index, reagentID)
        local recipe = {}
        for key, value in pairs(catalog.recipesById[11]) do recipe[key] = value end
        local id, output = 47000 + index, 47100 + index
        recipe.id, recipe.recipeID, recipe.outputItemID = id, id, output
        recipe.reagents = {{itemID = reagentID, quantity = 1}}
        catalog.recipesById[id], catalog.byOutput[output] = recipe, {id}
        local function preview() return fixture.Logistics.Preview({recipeId = id, quantity = 1}) end
        local job = assert(queue.Accept(preview(), preview))
        return job
    end
    local first, stopped = accept(1, 200), accept(2, 200)
    stock[300] = 2
    local independent = accept(3, 300)
    flush()
    ProfessionsFrame:Show()
    flush()
    assert(workbench.window:IsVisible() and #queue.GetOpenJobs() == 3)
    workbench.job, workbench.step = nil, nil
    fixture.Execution.GetRecoveryProfession = function(job)
        assert(job == stopped)
        return 5, "Tailoring"
    end
    local fullScans, nextTask = 0, queue.NextTask
    queue.NextTask = function(...)
        fullScans = fullScans + 1
        return nextTask(...)
    end
    workbench.RenderQueue()
    assert(not workbench.recoveryProfessionJob and not workbench.carriedRecoveryJob)
    local withoutInterruption = fullScans

    first.tasks[1].status, stopped.tasks[1].status, stopped.status = "in_flight", "uncertain", "uncertain"
    independent.status = "paused"
    workbench.RenderQueue()
    assert(not workbench.recoveryProfessionJob, "the first in-flight task still takes precedence over a later uncertain task")

    first.tasks[1].status, independent.status = "pending", "queued"
    assert(queue.NextReadyTask(5) == independent)
    workbench.RenderQueue()
    assert(not workbench.recoveryProfessionJob, "a ready independent craft still takes precedence over recovery")

    independent.status = "paused"
    assert(not queue.NextReadyTask(5))
    workbench.RenderQueue()
    assert(workbench.recoveryProfessionJob == stopped and workbench.recoveryProfession == "Tailoring",
        "the first uncertain job remains available to recover when nothing else can run")

    queue.NextTask = nextTask
    assert(withoutInterruption == 0, "queue recovery should not scan ready work when no craft is interrupted")
end
