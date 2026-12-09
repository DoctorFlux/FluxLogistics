local ns = dofile("Tests/ui_fixture.lua")("forever")
assert(loadfile("FluxCraft/NetworkCraftTooltip.lua"))("FluxLogistics", ns)
local L, graph = ns.L, ns.UI.graph

do
    local tasks = {home = {actorKey = "home"}, remote = {actorKey = "remote"}}
    local inherited, recovered, suppressed = {}, {taskId = "remote"}, {}
    local remote = {taskId = "remote", children = {inherited}}
    local mixed = {taskId = "home", crafts = {{taskId = "remote"}, {taskId = "home"}},
        children = {suppressed, recovered}}
    local anchor = {stockActorKey = "explicit", crafts = {{taskId = "remote"}}}
    local unresolved = {taskId = "unloaded", crafts = {{}}}
    local root = {children = {remote, mixed, anchor, unresolved}}
    local actors = ns.Graph.StockActors(root, tasks, "home")
    assert(actors[root] == "home" and actors[remote] == "remote" and actors[inherited] == "remote"
        and actors[mixed] == false and actors[suppressed] == false and actors[recovered] == "remote"
        and actors[anchor] == false and actors[unresolved] == "home",
        "stock actors inherit, preserve conflicts, and resolve explicit child tasks")
    tasks.remote.actorKey = "home"
    actors = ns.Graph.StockActors(root, tasks, "home")
    assert(actors[mixed] == "home" and actors[inherited] == "home" and actors[recovered] == "home"
        and actors[anchor] == false, "an in-place task edit is reflected on the next projection")
end
local tip = CreateFrame("Frame", nil, UIParent)
GameTooltip = tip
function tip:SetOwner(owner)
    self:Fire("OnTooltipCleared")
    self.owner, self.lines, self.embedded = owner, {}, nil
end
function tip:GetOwner() return self.owner end
function tip:IsOwned(owner) return self.owner == owner end
function tip:SetItemByID(id) self.itemID = id end
function tip:SetText(text) self.lines = {text} end
function tip:AddLine(text) self.lines[#self.lines + 1] = text end
function tip:NumLines() return #self.lines end
function tip:GetLeftLine() return {GetLineHeight = function() return 14 end} end
function tip:GetHeight() return 80 end
function tip:GetMinimumWidth() return self.minimumWidth or 180 end
function tip:SetMinimumWidth(width) self.minimumWidth = width end
local function hasText(text)
    for _, line in ipairs(tip.lines) do
        if line:find(text, 1, true) then return true end
    end
end
local function itemInfo(id) return GetItemInfo(id), 134400 end

local material = {itemID = 200, required = 1, source = "Make", recipeId = 22, fullValue = 120,
    crafts = {{taskId = "t2", recipeId = 22, executions = 1, yield = 2, yieldMax = 5, outputQuantity = 2}}}
local bought = {itemID = 300, required = 3, source = "Buy"}
local root = {itemID = 100, required = 1, source = "Make", children = {material, bought}}
local rootRange = ns.Graph.PossibleAmount(4, 10)
local live = {showOutputRanges = true, rootOutputCount = rootRange,
    rootCastAmount = ns.Graph.CraftAmount(2, 5, false, false, true)}
local prices = {cost = "Crafting cost 123c", compactCost = "123c", auction = "Auction estimate 52g", compactAuction = "AH 52g"}
graph:SetViewportSize(165, 240)
graph:Render(root, {x = 0, y = 0, zoom = 1}, {}, nil, nil, nil, "4", prices, nil, live)
local output, make, buy = graph.cards[1], graph.cards[2], graph.cards[3]
local function countOnIcon(card)
    local point = card.count.points.BOTTOMLEFT or card.count.points.BOTTOMRIGHT
    return point[1] == card.icon
end
assert(output.count:GetText() == "4–10" and countOnIcon(output)
    and output.craftOutput:GetText() == L.graphRangePerCast:format("2–5"),
    "the live root shows the full output range on its icon and the per-cast range beside it")
assert(output.auction.points.BOTTOMRIGHT[1] < output.craftOutput.points.BOTTOMRIGHT[1]
    and output.cost.points.BOTTOMRIGHT[1] == output.craftOutput.points.BOTTOMRIGHT[1],
    "the root badge shares the auction row without overlapping either price")
assert(make.count:GetText() == "2–5" and countOnIcon(make) and make.craftOutput:IsShown()
    and make.craftOutput:GetText() == L.graphNeedAmount:format(1),
    "the live intermediate shows produced inventory on the icon and the demand below")
assert(make.cost.points.BOTTOMRIGHT[1] < make.craftOutput.points.BOTTOMRIGHT[1]
    and make.cost:IsShown(), "the quoted material cost has space to the left of the yield in a compact card")
assert(buy.count:GetText() == "3" and not buy.craftOutput, "sourced materials retain a required count only")
make:Fire("OnEnter")
local casts = L.graphOnePlannedCast .. " • " .. L.craftOutputGuaranteed:format(2)
assert(tip.itemID == material.itemID and hasText(L.graphRequired:format(1)) and hasText(casts) and hasText("2–5"))

material.source, material.required = "Mixed", 3
graph:Render(root, graph.position, {}, nil, nil, nil, "7", prices, nil, live)
assert(hasText(L.graphRequired:format(3)) and hasText(casts),
    "the hovered card refreshes and shows the scoped craft for a mixed route")

material.crafts[1].executions = 2
graph:Render(root, graph.position, {}, nil, nil, nil, "7", prices, nil, live)
assert(make.count:GetText() == "4–10" and countOnIcon(make) and make.craftOutput:GetText() == L.graphNeedAmount:format(3)
    and make.cost.points.BOTTOMLEFT[1] > make.count:GetStringWidth(),
    "the intermediate icon scales the outcome by planned casts and wider amounts clear the cost text")
material.crafts[2] = {recipeId = 24, executions = 1, yield = 2, yieldMax = 2}
graph:Render(root, graph.position, {}, nil, nil, nil, "7", prices, nil, live)
assert(make.count:GetText() == "6–12", "fixed and variable producers combine their verified output bounds")
material.crafts[2].yieldMax = nil
graph:Render(root, graph.position, {}, nil, nil, nil, "7", prices, nil, live)
assert(make.count:GetText() == "6+", "an unverified producer suppresses the aggregate maximum")
material.required, material.crafts[1].executions, material.crafts[2] = 12345, 10000, nil
graph:Render(root, graph.position, {}, nil, nil, nil, "7", prices, nil, live)
assert(make.count:GetText() == "20000–50000" and make.source:IsShown()
    and make.source:GetText() == L.graphNeedAmount:format(12345),
    "very wide output and demand quantities keep the demand readable on a narrow card")
material.required, material.crafts[1].executions = 3, 1

material.crafts[1].unboundedBonus = true
graph:Render(root, graph.position, {}, nil, nil, nil, "7", nil, nil, live)
assert(make.count:GetText() == "2+" and make.craftOutput:GetText() == L.graphNeedAmount:format(3)
    and hasText(L.craftOutputBonusPossible)
    and not hasText("2–5"), "a verified proc without a maximum has no invented cap")
material.crafts[1].skillScaled = true
material.required = 2
graph:Render(root, graph.position, {}, nil, nil, nil, "7", nil, nil, live)
assert(make.craftOutput:GetText() == L.graphEstimatedPerCast:format(2) and hasText(L.queueEstimatedPerCraft:format(2)),
    "skill-scaled servings stay identified as estimates even when the estimate matches the required amount")

material.source, material.required, material.crafts[1].yield = "Make", 1, 1
material.crafts[1].unboundedBonus, material.crafts[1].skillScaled = nil, nil
local job = {tasks = {{taskId = "t2", recipeId = 22, outputItemID = 200, outputKind = "item",
    executions = 1, yield = 2, yieldMax = 2}}}
live.craftTasks = {t2 = {recipeId = 22, outputItemID = 200, outputKind = "item", executions = 1, yield = 2, yieldMax = 5}}
graph:Render(root, graph.position, {}, nil, nil, job, "7", prices, nil, live)
assert(hasText(casts) and hasText("2–5") and output.craftOutput:IsShown()
    and output.count:GetText() == "4–10" and make.count:GetText() == "2–5"
    and countOnIcon(make) and make.craftOutput:GetText() == L.graphNeedAmount:format(1)
    and job.tasks[1].yieldMax == 2,
    "the live queue graph uses the explicit range and task forecasts while preserving the accepted task")
live.craftTasks, job.tasks[1].yieldMax = nil, 5
job.tasks[1].outputItemID = 201
graph:Render(root, graph.position, {}, nil, nil, job, "7")
assert(not hasText(casts) and not make.craftOutput:IsShown(), "a task for another item does not qualify")
job.tasks[1].outputItemID = 200
make:Fire("OnLeave")

local snapshot = ns.NetworkCraftTooltip.SnapshotGraph(root, nil, job)
assert(snapshot.children[1].craftOutputs[1].minimum == 2 and snapshot.children[1].craftOutputs[1].maximum == 5
    and not snapshot.craftOutputs)
local owner = CreateFrame("Frame", nil, UIParent)
tip:SetOwner(owner)
local function embed(frame, panel)
    frame.embedded = panel
    panel:Show()
end

GameTooltip_InsertFrame = embed
do
    local branch = {itemID = 200, required = 4, source = "Make", crafts = {
        {taskId = "known-child", recipeId = 22}, {taskId = "partial-child", recipeId = 22},
    }}
    local composite = {itemID = root.itemID, source = "Make", children = {branch}}
    local accepted = {tasks = {
        {taskId = "known-child", recipeId = 22, outputItemID = 200, executions = 1, yield = 2, yieldMax = 5},
        {taskId = "partial-child", recipeId = 22, outputItemID = 200, executions = 1},
    }}
    local workbench = ns.Graph.New(UIParent, itemInfo)
    workbench:SetViewportSize(480, 380)
    workbench:Render(composite, {x = 0, y = 0, zoom = 1}, {}, nil, nil, accepted, "7", nil, nil,
        {showOutputRanges = true})
    assert(workbench.cards[2].count:GetText() == "?"
        and workbench.cards[2].craftOutput:GetText() == L.graphNeedAmount:format(4),
        "An intermediate card keeps its material demand when part of its output is unknown")
    local stored = ns.NetworkCraftTooltip.SnapshotGraph(composite, nil, accepted)
    assert(stored.children[1].incompleteCraftOutput and #stored.children[1].craftOutputs == 1)
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, stored, itemInfo, "7", nil, true, {tooltipRanges = true})
    assert(tip.embedded.graph.cards[2].count:GetText() == "?")
    GameTooltip_InsertFrame = nil
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, stored, itemInfo, "7", nil, true, {tooltipRanges = true})
    assert(hasText(L.graphCraftOutputIncomplete) and hasText(L.recipeOutputRange:format("2–5")),
        "Saved intermediate forecasts retain their known cast range and disclose the incomplete total")
    GameTooltip_InsertFrame = embed
end
do
    local itemID, requirementId = 13512, "supreme-power"
    local function material()
        return {itemID = itemID, required = 1, source = "Buy",
            purchases = {{kind = "manual", requirementId = requirementId, required = 1, purchased = 1}}}
    end
    local routed, shared, uncovered = material(), material(), material()
    local finished = {itemID = 233964, required = 2, source = "Make", children = {routed, shared, uncovered}}
    local supply = {kind = "craft", itemID = itemID, quantity = 2, crafts = 1, outputMin = 2, outputMax = 5,
        sourceKey = "fixture-alt", recipeId = 17637}
    local assignments = {{requirementId = requirementId, itemID = itemID, quantity = 3, covered = 2, routes = {supply}}}
    local accepted = {rootItemID = finished.itemID, rootRecipeId = 1213546, tree = finished, tasks = {},
        networkSupply = assignments}
    local function check(view)
        local craft, reused, buy = view.cards[2], view.cards[3], view.cards[4]
        assert(craft.count:GetText() == "2–5" and craft.craftOutput:GetText() == L.graphNeedAmount:format(1)
            and countOnIcon(craft) and craft.source:GetText() == L.network.flowCraft)
        assert(reused.count:GetText() == "1" and reused.source:GetText() == L.network.flowSharedCraftOutput
            and not reused.entry.craftOutputs)
        assert(buy.count:GetText() == "1" and buy.source:GetText() == L.Buy and not buy.entry.craftOutputs)
    end
    local workbench = ns.Graph.New(UIParent, itemInfo)
    workbench:SetViewportSize(480, 380)
    workbench:Render(finished, {x = 0, y = 0, zoom = 1}, {}, nil, nil, nil, "2", nil, assignments, {showOutputRanges = true})
    check(workbench)
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, finished, itemInfo, "2", accepted, true, {tooltipRanges = true})
    check(assert(tip.embedded).graph)
    local saved = ns.NetworkCraftTooltip.SnapshotGraph(finished, assignments, accepted)
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, saved, itemInfo, "2", nil, true, {tooltipRanges = true})
    check(assert(tip.embedded).graph)

    GameTooltip_InsertFrame = nil
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, finished, itemInfo, "2", accepted, true, {tooltipRanges = true})
    assert(hasText(L.recipeOutputRange:format("2–5")) and hasText(L.network.flowSharedCraftOutput),
        "the text fallback mirrors the selected supplier forecast and distinguishes the shared units")

    local partial = material()
    partial.required, partial.purchases[1].required, partial.purchases[1].purchased = 4, 4, 4
    local partialRoot = {itemID = finished.itemID, required = 2, source = "Make", children = {partial}}
    local shortage = L.sourceFrom:format(L.Buy, 2)
    local partialSaved = ns.NetworkCraftTooltip.SnapshotGraph(partialRoot, assignments, accepted)
    assert(partialSaved.children[1].sourceLabel == L.network.flowCraft .. " + " .. shortage
        and partialSaved.children[1].required == 4 and partialSaved.children[1].craftOutputs[1].maximum == 5,
        "partial supply preserves the range, the full requirement, and the remaining purchase")
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, partialSaved, itemInfo, "2", nil, true, {tooltipRanges = true})
    assert(hasText(shortage) and hasText(L.recipeOutputRange:format("2–5")))
    GameTooltip_InsertFrame = embed

    local previousRecipes = ns.NetworkRecipes
    ns.NetworkRecipes = {Snapshot = function() return {byItem = {[itemID] = {
        {characterKey = "fixture-alt", recipeId = 17637, yield = 2, yieldMax = 5},
    }}} end}
    supply.outputMax = nil
    assert(ns.NetworkCraftTooltip.SnapshotGraph(finished, assignments, accepted) == saved,
        "the exact supplier record fills in the same range on a legacy assignment")
    supply.sourceKey = "different-alt"
    local unverified = ns.NetworkCraftTooltip.SnapshotGraph(finished, assignments, accepted)
    assert(unverified ~= saved and not unverified.children[1].craftOutputs[1].maximum,
        "changed supply evidence refreshes the tooltip without borrowing another crafter's range")
    supply.outputMax, supply.itemID = 5, itemID + 1
    local mismatched = ns.NetworkCraftTooltip.SnapshotGraph(finished, assignments, accepted)
    assert(not mismatched.children[1].craftOutputs, "an output for a different item cannot supply the forecast")
    ns.NetworkRecipes = previousRecipes
    tip:SetOwner(owner)
end

ns.NetworkCraftTooltip.AddGraph(tip, snapshot, itemInfo, "7", nil, true)
assert(tip.embedded and tip.embedded.graph.cards[2].craftOutput:GetText() == L.graphOutputPerCast:format(2),
    "the passive tooltip uses the accepted minimum even without the original actor's catalog")
tip:SetOwner(owner)
ns.NetworkCraftTooltip.AddGraph(tip, snapshot, itemInfo, "7", nil, true,
    {tooltipRanges = true, rootOutputCount = "7–10"})
assert(tip.embedded.graph.cards[1].count:GetText() == "7–10"
    and tip.embedded.graph.cards[2].count:GetText() == "2–5"
    and tip.embedded.graph.cards[2].craftOutput:GetText() == L.graphNeedAmount:format(1),
    "a tooltip can mirror both crafted ranges from the saved plan and show the required input separately")

do
    local recipe = {reagents = {{itemID = 200}, {itemID = 200}, {itemID = 300}}}
    local supply = {requirements = {
        [200] = {itemID = 200, quantity = 5, remaining = 0, routes = {{kind = "craft", itemID = 200, quantity = 5,
            crafts = 3, outputMin = 6, outputMax = 15, sourceKey = "crafter",
            dependencies = {{kind = "owned", itemID = 400, quantity = 30, sourceLocation = "bags"}}}}},
        [300] = {itemID = 300, quantity = 5, remaining = 2,
            routes = {{kind = "item", itemID = 300, quantity = 3, sourceLocation = "bags"}}},
    }}
    local data = {byCharacter = {crafter = {name = "Crafter"}}, byItem = {}}
    local tree = assert(ns.NetworkCraftTooltip.RequestSupplyGraph(data, recipe, 100, 10, supply))
    assert(#tree.children == 2 and tree.children[1].required == 5 and tree.children[2].source == "Mixed"
        and tree.children[2].children[2].source == "Buy" and tree.children[2].children[2].required == 2,
        "the stored graph keeps the full reagent demand and the routed or purchased portions only once")
    tip:SetOwner(owner)
    ns.NetworkCraftTooltip.AddGraph(tip, tree, itemInfo, "10", nil, true,
        {tooltipRanges = true, rootOutputCount = "10–25"})
    assert(tip.embedded.graph.cards[1].count:GetText() == "10–25"
        and tip.embedded.graph.cards[2].count:GetText() == "6–15"
        and tip.embedded.graph.cards[2].craftOutput:GetText() == L.graphNeedAmount:format(5),
        "the pending order tooltip mirrors the final and intermediate ranges while requiring five ingredients")
    supply.bounded = true
    assert(not ns.NetworkCraftTooltip.RequestSupplyGraph(data, recipe, 100, 10, supply),
        "an incomplete supply search cannot become the saved graph")
end

GameTooltip_InsertFrame = nil
tip:SetOwner(owner)
ns.NetworkCraftTooltip.AddGraph(tip, root, itemInfo, "7", job, true)
assert(hasText(casts) and not hasText("2–5"), "a tooltip with restricted framing lists the guaranteed output")
tip:SetOwner(owner)
ns.NetworkCraftTooltip.AddGraph(tip, root, itemInfo, "7", job, true, {tooltipRanges = true})
assert(hasText(casts) and hasText("2–5"), "restricted tooltip text also mirrors the prerequisite's cast range")
job.tasks[1].executions = 2
local changed = ns.NetworkCraftTooltip.SnapshotGraph(root, nil, job)
assert(changed.children[1].craftOutputs[1].casts == 2,
    "publishing uses adjusted task casts even when a queued tree remains in place")

GameTooltip_InsertFrame = embed
tip:SetOwner(owner)
local tile = {itemID = 200, name = "Fixture recipe output"}
ns.NetworkCraftTooltip.AddLines(tip, {byItem = {[200] = tile, [300] = {name = "Fixture material"}}, byCharacter = {}},
    tile, {recipe = {yield = 2, yieldMax = 5}, outputMin = 2, outputMax = 5, crafts = 1,
        reagents = {{itemID = 300, quantity = 1, craftQuantity = 1}},
        materialSupply = {[300] = {routes = {{kind = "craft", itemID = 300, quantity = 1, crafts = 1,
            outputMin = 2, outputMax = 5}}}}})
assert(hasText(L.recipeOutputRange:format("2–5")) and tip.embedded.graph.cards[1].count:GetText() == "2–5"
    and tip.embedded.graph.cards[2].count:GetText() == "2–5"
    and tip.embedded.graph.cards[2].craftOutput:GetText() == L.graphNeedAmount:format(1),
    "the Account recipe tooltip mirrors ranges in both its requested output and crafted intermediate icons")

root.itemID, root.recipeId = 110, 33
job.tree, job.rootItemID, job.rootRecipeId = root, root.itemID, root.recipeId
job.tasks[2] = {recipeId = root.recipeId, outputItemID = root.itemID, executions = 1, yield = 1, yieldMax = 1}
owner.caption = owner:CreateFontString()
owner.caption:SetText("Queued root")
owner.line = {job = job}
ns.UI.ShowQueueTooltip(owner)
assert(tip.embedded.graph.cards[2].entry.craftOutputs[1].casts == 2)
job.tasks[1].executions = 1
ns.UI.RefreshQueueTooltip()
assert(tip.embedded.graph.cards[2].entry.craftOutputs[1].casts == 1,
    "a branch-only task count change refreshes the open local queue tooltip graph")

local rootRecipe, child = ns.Catalog.Get(11), ns.Catalog.Get(22)
rootRecipe.reagents[1].quantity, child.yieldMax = 1, 5
local function previewChild()
    local plan = ns.Planner.Preview({rootRecipeId = rootRecipe.id, quantity = 1, characterKey = ns.state.characterKey,
        catalog = ns.Catalog.Snapshot(), inventory = {[300] = 3}})
    local outputs = ns.Graph.CraftOutputs(plan.tree.children[1], nil, true)
    assert(plan.tasks[1].executions == 1 and plan.tasks[1].outputQuantity == 2,
        "presentation keeps the guaranteed amount and cast count in the plan")
    return outputs[1]
end
assert(previewChild().maximum == 5, "a native random range needs no bonus profile")
child.outputProfile = {outputMin = 2, outputMax = 5, bonusPossible = true, bonusKnown = false}
local uncertain = previewChild()
local beforeBonus = L.recipeOutputBeforeBonus:format("2–5")
assert(not uncertain.maximum and not uncertain.unboundedBonus and uncertain.maximumBeforeBonus == 5,
    "unverified effects preserve the recipe's pre-bonus range without assigning a total cap")
assert(ns.CraftOutput.RecipeRangeText(child) == beforeBonus
    and ns.Graph.CraftOutputText({required = 1}, {uncertain}, true):find(beforeBonus, 1, true),
    "the recipe tooltip and FlowCraft hover qualify the same verified pre-bonus range")
local remote = {ownerKey = "offline-crafter", recipeId = child.id, itemID = child.outputItemID,
    remainingRootCasts = 2, rootOutputForecast = {recipeId = child.id, outputItemID = child.outputItemID,
        yield = 2, yieldMaxBeforeBonus = 5}}
local _, _, amount, _, savedRange, savedBadge = ns.UI.QueueTooltipOutput({remote = remote})
assert(amount == "4" and savedRange == beforeBonus and not savedBadge,
    "an archived alt's tooltip retains the known baseline and plans by its minimum when the total cap is unknown")
do
    local oldID, newID = "legacy:fp:197:200:2:5:300x3", "legacy:spell:31373"
    local owner, other = "own-crafter", "other-crafter"
    local recipe = {recipeId = newID, characterKey = owner, recipeAliases = {[oldID] = true},
        yield = 2, yieldMax = 5, outputObservation = {quantity = 4, itemID = child.outputItemID}}
    local networkRecipes = ns.NetworkRecipes
    assert(loadfile("FluxCraft/NetworkRecipes.lua"))("FluxLogistics", ns)
    ns.NetworkRecipes.Snapshot = function()
        return {byItem = {[child.outputItemID] = {recipe}}}
    end
    local queue = {recipeId = oldID, ownerKey = owner, itemID = child.outputItemID, remainingRootCasts = 2}
    local _, _, guaranteed, observed, forecast, badge = ns.UI.QueueTooltipOutput({remote = queue})
    assert(ns.UI.GetQueueRemoteRecipe(queue) == recipe and guaranteed == "4"
        and forecast == L.recipeOutputRange:format("2–5") and badge == "4–10"
        and not observed and queue.recipeId == oldID,
        "the old queue row can show the same actor and item's current range without attaching a different receipt")
    queue.ownerKey = other
    assert(not ns.UI.GetQueueRemoteRecipe(queue), "a different actor cannot borrow the published alias")
    queue.ownerKey, queue.itemID = owner, child.outputItemID + 1
    assert(not ns.UI.GetQueueRemoteRecipe(queue), "the alias does not identify a different product")
    queue.itemID, queue.recipeId = child.outputItemID, newID
    local _, _, _, exactObservation = ns.UI.QueueTooltipOutput({remote = queue})
    assert(exactObservation, "a canonical observation remains visible on its own recipe ID")
    local work = {kind = "craft", recipeId = oldID, sourceKey = owner, itemID = child.outputItemID,
        crafts = 2, outputMin = 4}
    local function matchingRecipes(itemID) return ns.NetworkRecipes.Snapshot().byItem[itemID] end
    local supply = ns.Graph.SupplyCraftForecast(work, matchingRecipes)
    assert(supply.minimum == 2 and supply.maximum == 5 and not work.outputMax and work.recipeId == oldID,
        "an accepted branch with the same minimum can display the linked producer's range")
    work.outputMin = 6
    supply = ns.Graph.SupplyCraftForecast(work, matchingRecipes)
    assert(supply.minimum == 3 and not supply.maximum, "a display alias cannot replace the accepted minimum")
    work.outputMin, work.sourceKey = 4, other
    assert(not ns.Graph.SupplyCraftForecast(work, matchingRecipes).maximum, "the range cannot cross the accepted crafter")
    ns.NetworkRecipes = networkRecipes
end
child.outputProfile.bonusKnown = true
local uncapped = previewChild()
assert(uncapped.unboundedBonus and uncapped.maximumBeforeBonus == 5,
    "a verified proc can have an unknown cap and a known pre-bonus range")
child.outputProfile.possibleOutputMax = 5
local capped = previewChild()
assert(capped.maximum == 5 and not capped.unboundedBonus and not capped.maximumBeforeBonus,
    "a verified bonus cap uses the same visual range as a native random recipe")

do
    local chosen = {{itemID = 200, quantity = 1, slotIndex = 1}}
    local minimum = rootRecipe.yield
    local calls = 0
    rootRecipe.outputProfile = {source = "multicraft", bonusKnown = false}
    ns.CraftOutputModern = {ResolveChoice = function(recipe, _, _, reagents)
        assert(recipe == rootRecipe and reagents == chosen)
        calls = calls + 1
        return {source = "multicraft", bonusKnown = true, bonusPossible = true, chance = 0.25,
            outputMin = minimum, outputMax = minimum}
    end}
    local task = {recipeId = rootRecipe.id, outputItemID = rootRecipe.outputItemID, yield = minimum, executions = 2,
        reagentChoice = {reagents = chosen}}
    local plan = {rootRecipeId = rootRecipe.id, rootItemID = rootRecipe.outputItemID, tasks = {task}}
    local forecast = assert(ns.UI.PlanCraftOutput(rootRecipe, plan))
    local options = ns.UI.GraphCraftPreview(rootRecipe, forecast, {output = minimum * 2, executions = 2})
    assert(options.rootOutputCount == L.graphBonusAmount:format(minimum * 2)
        and forecast.profile.chance == 0.25 and task.yield == minimum,
        "the selected FlowCraft allocation displays its own bonus while the task keeps the guaranteed amount")
    local _, _, _, _, _, queueRange = ns.UI.QueueTooltipOutput({job = plan})
    assert(queueRange == options.rootOutputCount, "the local queue tooltip uses the same verified craft allocation")
    plan.tasks[2] = task
    assert(not ns.UI.PlanCraftOutput(rootRecipe, plan) and calls == 2,
        "an ambiguous multi-choice root does not promote one sample to the whole plan")
end

do
    local queue = ns.Queue
    assert(queue.Initialize({}))
    local function plan(casts, yield, revision)
        return {revision = revision, status = "ready", rootRecipeId = rootRecipe.id, rootItemID = rootRecipe.outputItemID,
            summary = {requested = 2, output = casts * yield, executions = casts},
            tree = {itemID = rootRecipe.outputItemID, recipeId = rootRecipe.id, required = 2, source = "Make"},
            tasks = {{taskId = "root", recipeId = rootRecipe.id, outputItemID = rootRecipe.outputItemID,
                professionId = rootRecipe.professionId, outputKind = "item", yield = yield, executions = casts,
                outputQuantity = casts * yield, dependencies = {}, inputs = {}}},
            requirements = {}, goal = {intent = "additional", quantity = 2}}
    end
    local first, revised = plan(2, 1, "review-original"), plan(1, 2, "review-new")
    local job = assert(queue.Accept(first, function() return first end))
    local review = {request = {quantity = 2}, changes = {
        {task = job.tasks[1], previousYield = 1, currentYield = 2},
    }}
    local popup, shownText, payload, accepts
    StaticPopupDialogs = {}
    StaticPopup_Show = function(key, text, _, data)
        popup, shownText, payload = StaticPopupDialogs[key], text, data
    end
    ns.Execution.GetYieldReview = function(candidate)
        if candidate == job and job.status == "queued" then return review end
    end
    ns.Execution.PreviewYieldReview = function(candidate, expected)
        assert(candidate == job and expected == review)
        return revised
    end
    ns.Execution.AcceptYieldReview = function(candidate, expected, displayed)
        assert(candidate == job and expected == review and displayed == revised)
        accepts = (accepts or 0) + 1
        return queue.Accept(revised, function() return revised end, candidate)
    end
    ns.Execution.ProcessClick = function() error("review must not process a craft") end
    ns.UI.job = job
    ns.UI.RenderQueue()
    assert(ns.UI.process:GetText() == L.reviewYield)
    ns.UI.process:Fire("OnClick")
    assert(popup and not accepts and job.status == "queued" and #queue.GetOpenJobs() == 1
        and shownText:find(L.reviewYieldItems:format(2), 1, true)
        and shownText:find(L.reviewYieldResult:format(1, 2), 1, true),
        "review shows the new final count and preserves the original item request before approval")
    popup.OnAccept(nil, payload)
    assert(accepts == 1 and job.status == "replaced" and ns.UI.job.replaces == job.id,
        "accepting from the workbench focuses the replacement without casting it")
end

do
    local ancientItemID, supremeItemID = 233964, 13512
    local forecast = {outputMin = 2, outputMax = 2, possibleOutputMax = 5, bonusPossible = true, bonusKnown = true}
    rootRecipe.outputItemID, rootRecipe.name, rootRecipe.legacySpellID = ancientItemID, "Flask of Ancient Knowledge", 1213546
    child.outputItemID, child.name, child.legacySpellID = supremeItemID, "Flask of Supreme Power", 17637
    rootRecipe.yield, rootRecipe.yieldMax, rootRecipe.outputProfile = 2, 5, forecast
    child.yield, child.yieldMax, child.outputProfile = 2, 5, forecast
    rootRecipe.reagents = {{itemID = supremeItemID, quantity = 1}, {itemID = 8925, quantity = 1},
        {itemID = 16203, quantity = 1}, {itemID = 234011, quantity = 1}}
    child.reagents = {{itemID = 8925, quantity = 1}, {itemID = 13463, quantity = 30},
        {itemID = 13465, quantity = 10}, {itemID = 13468, quantity = 1}}
    local catalog = ns.Catalog.Snapshot()
    catalog.byOutput = {[ancientItemID] = {rootRecipe.id}, [supremeItemID] = {child.id}}
    local inventory = {[8925] = 2, [13463] = 30, [13465] = 10, [13468] = 1, [16203] = 1, [234011] = 1}
    ns.InventoryAdapter.Snapshot = function() return inventory end
    ns.InventoryAdapter.Count = function(itemID) return inventory[itemID] or 0 end
    local requested = 1
    local function plan()
        return ns.Planner.Preview({rootRecipeId = rootRecipe.id, quantity = requested, characterKey = ns.state.characterKey,
            catalog = catalog, inventory = inventory, destination = {actorKey = ns.state.characterKey, locationKey = "bags"}})
    end
    local preview = plan()
    assert(preview.summary.requested == 1 and preview.summary.output == 2 and #preview.tasks == 2)
    local queued = assert(ns.Queue.Accept(preview, plan))
    for _, task in ipairs(queued.tasks) do assert(task.executions == 1 and task.yield == 2 and task.yieldMax == 5) end
    ns.UI.job, ns.UI.selectedRecipeId = queued, rootRecipe.id
    ns.UI.Refresh()
    owner.line = {job = queued}
    owner.caption:SetText(queued.tree.name or rootRecipe.name)
    ns.UI.ShowQueueTooltip(owner)

    local function cardByItem(view, id)
        for _, card in ipairs(view.cards) do
            if card:IsShown() and card.entry and card.entry.node.itemID == id then return card end
        end
    end
    for _, view in ipairs({ns.UI.graph, assert(tip.embedded).graph}) do
        local ancient = assert(cardByItem(view, ancientItemID))
        local supreme = assert(cardByItem(view, supremeItemID))
        assert(ancient.count:GetText() == "2–5" and countOnIcon(ancient))
        assert(supreme.count:GetText() == "2–5" and countOnIcon(supreme)
            and supreme.craftOutput:GetText() == L.graphNeedAmount:format(1),
            "the two surfaces distinguish Supreme Power production from the amount the final cast needs")
    end
    assert(hasText(L.queueOutputPerCraft:format("2")) and hasText(L.recipeOutputRange:format("2–5")))
    assert(queued.summary.requested == 1 and queued.summary.output == 2 and #queued.tasks == 2)

    assert(ns.Queue.Cancel(queued.id))
    requested = 6
    inventory = {[8925] = 5, [13463] = 60, [13465] = 20, [13468] = 2, [16203] = 3, [234011] = 3}
    child.yieldMax, child.outputProfile = 2, nil
    local branch = assert(ns.Queue.Accept(plan(), plan))
    local supplier
    for _, task in ipairs(branch.tasks) do
        if task.outputItemID == supremeItemID then supplier = task end
    end
    assert(supplier and supplier.executions == 2 and supplier.yieldMax == 2)
    ns.target, ns.state.clientBuild = "era", 70576
    child.yieldMax, child.outputProfile = 5, forecast
    assert(ns.Queue.Begin(branch, supplier, {recipeId = supplier.recipeId, professionId = supplier.professionId,
        sessionGeneration = 1, batch = 1, maxYield = 5, beforeOutput = 0}))
    ns.UI.job, ns.UI.selectedRecipeId = branch, rootRecipe.id
    ns.UI.Refresh()
    owner.line = {job = branch}
    ns.UI.ShowQueueTooltip(owner)
    for _, view in ipairs({ns.UI.graph, assert(tip.embedded).graph}) do
        local card = assert(cardByItem(view, supremeItemID))
        assert(card.count:GetText() == "4–7" and card.craftOutput:GetText() == L.graphNeedAmount:format(3),
            "The prerequisite applies the submitted range to one cast and keeps the accepted other cast")
    end
    local function published()
        local saved = ns.NetworkCraftTooltip.SnapshotGraph(branch.tree, nil, branch, ns.Graph.QueueCraftTasks(branch))
        for _, row in ipairs(saved.children) do
            if row.itemID == supremeItemID then return saved, ns.Graph.CraftOutputTotals(row.craftOutputs), row end
        end
    end
    local saved, issued = published()
    assert(issued.casts == 2 and issued.minimum == 4 and issued.maximum == 7 and supplier.yieldMax == 2)
    supplier.evidence.clientBuild = 99999
    local _, unsupported = published()
    assert(unsupported.maximum == 4, "An unqualified running batch keeps its accepted range even with a newer catalog forecast")
    supplier.evidence.clientBuild = ns.state.clientBuild
    supplier.evidence.maxYield = 4
    ns.UI.RefreshQueueTooltip()
    local updated, lowered = published()
    assert(updated ~= saved and lowered.maximum == 6
        and cardByItem(assert(tip.embedded).graph, supremeItemID).count:GetText() == "4–6",
        "A held tooltip and the Account snapshot both refresh when the submission cap changes")
    ns.Queue.CraftEvent(branch, supplier, 1, 4, 4)
    local progressed, planned, progressedRow = published()
    assert(progressed ~= updated and planned.casts == 2 and planned.maximum == 4 and not progressedRow.confirmedCraftOutput,
        "A visible result retires the submission cap while the material card keeps its planned cast count")
    inventory[supremeItemID] = 4
    inventory[8925], inventory[13463], inventory[13465], inventory[13468] = 4, 30, 10, 1
    assert(ns.Queue.Reconcile(branch, supplier, 4) and supplier.status == "complete" and supplier.executions == 1,
        "The exact four-flask receipt satisfies three needed flasks and cancels the extra supplier cast")
    ns.UI.Refresh()
    ns.UI.ShowQueueTooltip(owner)
    for _, view in ipairs({ns.UI.graph, assert(tip.embedded).graph}) do
        local card = assert(cardByItem(view, supremeItemID))
        assert(card.count:GetText() == "4" and card.craftOutput:GetText() == L.graphNeedAmount:format(3),
            "A settled prerequisite shows the confirmed result and preserves the parent's demand")
    end
    local settled, _, settledRow = published()
    assert(settled ~= progressed and settledRow.confirmedCraftOutput.quantity == 4
        and settledRow.confirmedCraftOutput.casts == 1 and settledRow.confirmedCraftOutput.complete,
        "The Account snapshot records the exact result independently of the forecast")
    local partialNode = {itemID = supremeItemID, name = child.name, source = "Make", required = 3, crafts = {
        {taskId = supplier.taskId, recipeId = supplier.recipeId}, {taskId = "missing-producer", recipeId = supplier.recipeId},
    }}
    local _, incomplete, partial = ns.Graph.CraftOutputs(partialNode, ns.Graph.QueueCraftTasks(branch), true)
    assert(incomplete and partial.quantity == 4 and not partial.complete,
        "A missing producer cannot turn a partial result into the entire output")
    local originalTree = branch.tree
    branch.tree = {itemID = ancientItemID, name = rootRecipe.name, required = originalTree.required, source = "Make",
        children = {partialNode, {itemID = 16203, name = "Greater Eternal Essence", required = 3, source = "Bags"}}}
    ns.UI.Refresh()
    ns.UI.ShowQueueTooltip(owner)
    for _, view in ipairs({ns.UI.graph, assert(tip.embedded).graph}) do
        local card = assert(cardByItem(view, supremeItemID))
        local stock = assert(cardByItem(view, 16203))
        assert(card.count:GetText() == "?" and card.craftOutput:GetText() == L.graphNeedAmount:format(3)
            and card.entry.confirmedCraftOutput.quantity == 4 and not card.entry.confirmedCraftOutput.complete,
            "The incomplete branch keeps the exact partial receipt and required amount separate from the unknown total")
        assert(stock.count:GetText() == "3" and not stock.entry.incompleteCraftOutput,
            "A pure sourcing card still shows its required quantity")
    end
    local _, _, incompleteRow = published()
    assert(incompleteRow.incompleteCraftOutput and incompleteRow.confirmedCraftOutput.quantity == 4,
        "The Account snapshot also preserves the partial evidence")
    local insertFrame = GameTooltip_InsertFrame
    GameTooltip_InsertFrame = nil
    ns.UI.ShowQueueTooltip(owner)
    assert(hasText(L.graphConfirmedOneCast:format(4)) and hasText(L.graphCraftOutputIncomplete),
        "The text fallback explains the incomplete branch and carries the confirmed part")
    GameTooltip_InsertFrame = insertFrame
    branch.tree = originalTree

    local final = branch.tasks[#branch.tasks]
    assert(final.outputItemID == ancientItemID and final.remainingExecutions == 3)
    assert(ns.Queue.Begin(branch, final, {recipeId = final.recipeId, professionId = final.professionId,
        sessionGeneration = 1, batch = 1, maxYield = 5, beforeOutput = 0}))
    ns.Queue.CraftEvent(branch, final, 1, 5, 5)
    inventory[ancientItemID], inventory[supremeItemID] = 5, 3
    inventory[8925], inventory[16203], inventory[234011] = 3, 2, 2
    assert(ns.Queue.Reconcile(branch, final, 5) and final.remainingExecutions == 2)
    ns.UI.Refresh()
    ns.UI.ShowQueueTooltip(owner)
    assert(hasText(L.graphConfirmedOneCast:format(5)),
        "The held queue tooltip reports the exact final-item receipt")
    for _, view in ipairs({ns.UI.graph, assert(tip.embedded).graph}) do
        local card = assert(cardByItem(view, ancientItemID))
        assert(card.count:GetText() == "4–10" and card.entry.confirmedCraftOutput.quantity == 5,
            "The final-item card keeps its remaining range and settled count")
    end
end

do
    local inventory, labels = ns.InventoryAdapter, L.locations
    local countPattern, cachedLabel = L.stockLocationCount, L.graphStockMailCached
    local tooltip = graph.onTooltip
    local mailCount, cached, bankCount, materialStock = 800, false, 0, nil
    L.locations = {bags = "Bags", bank = "Bank", mail = "Mailbox"}
    L.stockLocationCount, L.graphStockMailCached = "%s %d", "Mailbox (cached)"
    ns.InventoryAdapter = setmetatable({
        Count = function(itemID) return itemID == bought.itemID and 1 or 0 end,
        InformationalBankCount = function(itemID) return itemID == bought.itemID and bankCount or 0 end,
        InformationalMailCount = function(itemID)
            if itemID == bought.itemID then return mailCount, cached end
        end,
    }, {__index = inventory})
    graph.onTooltip = function(card, node, previous, craftOutput, sources)
        materialStock = sources
        return tooltip(card, node, previous, craftOutput, sources)
    end
    graph:SetViewportSize(165, 240)
    graph:Render(root, {x = 0, y = 0, zoom = 1}, {}, nil, nil, nil, "4", prices, nil, live)
    local stockCard = graph.cards[3]
    assert(stockCard.source:GetText() == "Mailbox" and bought.source == "Buy",
        "the recipe draft identifies observed mailbox stock without changing its acquisition proposal")
    graph:ShowTooltip(stockCard)
    assert(materialStock and materialStock:find("Mailbox 800", 1, true) and materialStock:find("Bags 1", 1, true),
        "the material tooltip includes both mailbox and carried counts")
    cached = true
    graph:RefreshMaterialStock()
    assert(stockCard.source:GetText() == "Mailbox (cached)", "cached mailbox stock is identified separately")
    mailCount, cached = 2, false
    graph:RefreshMaterialStock()
    local partial = L.graphStockMailCaption and L.graphStockMailCaption:format(L.Buy, L.locations.mail, 2) or L.Buy
    assert(stockCard.source:GetText() == partial, "the card keeps the purchase route when only some of the material is in mail")
    bought.source, bought.ownedUsed, bought.buy = "Mixed", 1, 2
    graph:Render(root, graph.position, {}, nil, nil, nil, "4", prices, nil, live)
    assert(stockCard.source:GetText() == "Bags + Mailbox",
        "the mailbox can cover just the remainder after carried stock is allocated")
    bought.source, bought.ownedUsed, bought.buy = "Buy", nil, nil
    mailCount, bankCount = 0, 3
    graph:RefreshMaterialStock()
    assert(stockCard.source:GetText() == "Bank" and bought.source == "Buy",
        "the draft reports enough bank stock for a material without turning it into carried stock")
    graph.onTooltip, ns.InventoryAdapter = tooltip, inventory
    L.locations, L.stockLocationCount, L.graphStockMailCached = labels, countPattern, cachedLabel
end

do
    local priorInventory, priorNetwork, priorState = ns.InventoryAdapter, ns.NetworkInventory, ns.state
    local priorLabels, priorCount, priorCached, priorCaption = L.locations, L.stockLocationCount,
        L.graphStockMailCached, L.graphStockMailCaption
    local priorTooltip, priorPaint = graph.onTooltip, graph.Paint
    graph:SetViewportSize(420, 400)
    local materialStock, mailbox, carried, made, revision = nil, 400, 302, 0, 1
    local snapshots, paints = 0, 0
    local isolated = {}
    assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", isolated)
    L.locations = {bags = "Bags", bank = "Bank", mail = "Mailbox"}
    L.stockLocationCount, L.graphStockMailCached = "%s %d", "Mailbox (cached)"
    L.graphStockMailCaption = "%s + %s %d"
    ns.state = setmetatable({characterKey = "Local Saved"}, {__index = priorState})
    ns.NetworkInventory = {
        GetCurrentActor = function() return {key = "Local Network"} end,
        Snapshot = function()
            snapshots = snapshots + 1
            return {byItem = {[bought.itemID] = {
                {characterKey = "Remote", location = "mail", status = "cached", quantity = 50},
                {characterKey = "Remote", location = "mail", status = "expected", quantity = 100},
                {characterKey = "Another", location = "mail", status = "cached", quantity = 200},
            }}}
        end,
    }
    ns.InventoryAdapter = setmetatable({
        GetRevision = function() return revision end,
        Count = function(itemID) return itemID == bought.itemID and carried or itemID == root.itemID and made or 0 end,
        InformationalBankCount = function() return 0 end,
        InformationalMailCount = function(itemID) return itemID == bought.itemID and mailbox or 0 end,
        InformationalRecordedStock = isolated.InventoryAdapter.InformationalRecordedStock,
    }, {__index = priorInventory})
    graph.onTooltip = function(_, _, _, _, sources) materialStock = sources end
    graph.Paint = function(view)
        paints = paints + 1
        return priorPaint(view)
    end

    local acceptedInput = {itemID = bought.itemID, required = 702, source = "Buy", purchases = {
        {requirementId = "fish", kind = "auction", purchased = 702},
    }}
    local alternateInput = {itemID = bought.itemID, required = 50, source = "Buy", taskId = 78}
    local layout = {itemID = root.itemID, source = "Make", required = 200, children = {acceptedInput, alternateInput}}
    local accepted = {characterKey = "Local Network", tasks = {{taskId = 78, actorKey = "Remote"}}}
    local routes = {{requirementId = "fish", itemID = bought.itemID, covered = 400, routes = {
        {kind = "item", itemID = bought.itemID, sourceLocation = "mail", quantity = 380,
            sourceKey = "Local Network", requesterKey = "Local Network"},
        {kind = "item", itemID = bought.itemID, sourceLocation = "mail", quantity = 20,
            sourceKey = "Remote", requesterKey = "Local Network"},
    }}}
    graph:Render(layout, {x = 0, y = 0, zoom = 1}, {}, nil, nil, accepted, nil, nil, routes)
    local rootCard, ownCard, alternateCard = graph.cards[1], graph.cards[2], graph.cards[3]
    local ownCaption = graph:NetworkCaption(acceptedInput)
    assert(ownCaption:find(L.sourceFrom:format(L.graphStockMailPickup or "Mailbox", 380), 1, true)
        and ownCaption:find(L.network.flowSupply, 1, true) and ownCaption:find(L.sourceFrom:format(L.Buy, 302), 1, true),
        "own mailbox routes show separately from alt stock and retain the actual purchase remainder")
    local ownOnly = routes[1].routes[1]
    ownOnly.quantity = 400
    routes[1].routes[2] = nil
    local localCaption = ns.Graph.NetworkPresentation(layout, routes)[acceptedInput].caption
    assert(not localCaption:find(L.network.flowSupply, 1, true), "mail on the active crafter has no Alt supply label")
    ownOnly.quantity = 380
    assert(acceptedInput.source == "Buy" and alternateCard.source:GetText():find(L.Buy, 1, true),
        "recorded mailbox stock preserves an accepted acquisition plan")
    graph:ShowTooltip(ownCard)
    assert(materialStock:find("Mailbox 400", 1, true) and materialStock:find("Bags 302", 1, true))
    graph:ShowTooltip(alternateCard)
    assert(materialStock == "Mailbox (cached) 50" and snapshots == 1,
        "another crafter never inherits current mailbox, predicted, or different-character stock")

    local previousPaints = paints
    revision = revision + 1
    graph:RefreshMaterialStock(true)
    assert(paints == previousPaints, "an inventory event with unchanged visible stock skips repainting")
    revision, mailbox, carried, made = revision + 1, 0, 702, 50
    graph:RefreshMaterialStock(true)
    graph:RefreshMaterialStock(true)
    assert(paints == previousPaints + 1 and snapshots == 3, "a grouped inventory revision refreshes both crafters once")
    graph:ShowTooltip(ownCard)
    assert(materialStock == "Bags 702", "collection shifts the observed mailbox amount to carried stock")
    graph:ShowTooltip(rootCard)
    assert(materialStock == "Bags 50", "the output card reports newly crafted carried stock")

    graph.onTooltip, graph.Paint = priorTooltip, priorPaint
    ns.InventoryAdapter, ns.NetworkInventory, ns.state = priorInventory, priorNetwork, priorState
    L.locations, L.stockLocationCount, L.graphStockMailCached, L.graphStockMailCaption =
        priorLabels, priorCount, priorCached, priorCaption
end

do
    local outputs, incomplete, confirmed = ns.Graph.CraftOutputs({itemID = 10940}, {}, true)
    assert(outputs == nil and incomplete == nil and confirmed == nil)
    local observed = {quantity = 4, casts = 1, complete = true}
    local observedLeaf = {itemID = 10940, confirmedCraftOutput = observed}
    outputs, incomplete, confirmed = ns.Graph.CraftOutputs(observedLeaf, nil, true, {}, true)
    assert(outputs == nil and incomplete == true and confirmed == observed)
    observedLeaf.confirmedCraftOutput = {quantity = 0, casts = 1}
    outputs, incomplete, confirmed = ns.Graph.CraftOutputs(observedLeaf, {}, true)
    assert(outputs == nil and incomplete == nil and confirmed == nil)
    local forecasts = {{casts = 2, minimum = 1, maximum = 3}}
    outputs, incomplete, confirmed = ns.Graph.CraftOutputs(observedLeaf, {}, true, forecasts)
    assert(#outputs == 1 and outputs[1].casts == 2 and outputs[1].maximum == 3
        and incomplete == nil and confirmed == nil)
end

print("Intermediate craft output chart, hover and queue graph passed")
