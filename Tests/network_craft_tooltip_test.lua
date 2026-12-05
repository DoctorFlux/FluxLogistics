local FC = dofile("Tests/ui_fixture.lua")("era")
for _, module in ipairs({"CraftOutput", "NetworkOrders", "Network", "NetworkCrafting", "NetworkCraftTooltip"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end

local actor = {key = FC.state.characterKey, name = "Fixture crafter", realm = "PvP", region = 1,
    client = "era", faction = "Alliance", mailRecipient = "Fixture", scopeVerified = true, currentlyActive = true}
FC.NetworkInventory = {GetCurrentActor = function() return actor end}
GetServerTime = function() return 100 end
Enum = {ItemBind = {None = 0, OnAcquire = 1}}
C_Item = {GetItemInfo = function(id)
    return GetItemInfo(id), nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, Enum.ItemBind.None
end}

local ancient, supreme, essence, dreamfoil = 233964, 13512, 16203, 13463
local function reagent(itemID, quantity) return {itemID = itemID, quantity = quantity} end
local function recipe(recipeId, name, reagents, outputProfile)
    return {recipeId = recipeId, characterKey = actor.key, profession = "Alchemy", professionId = 171,
        name = name, completeness = "complete", yield = 2, yieldMax = 5, reagents = reagents,
        outputProfile = outputProfile}
end
local finish = recipe(1213546, "Flask of Ancient Knowledge", {reagent(supreme, 1), reagent(essence, 1)},
    {outputMin = 2, outputMax = 2, possibleOutputMax = 5, bonusKnown = true, bonusPossible = true})
local base = recipe(17637, "Flask of Supreme Power", {reagent(dreamfoil, 30)},
    {outputMin = 2, outputMax = 5, bonusKnown = true})
local inventory = {characters = {actor}, coverage = {[actor.key] = {bags = "live"}}, byItem = {}}
local catalog = {byItem = {[ancient] = {finish}, [supreme] = {base}}}
local data = FC.Network.BuildIndex(inventory, catalog)
local crafting = FC.NetworkCrafting
assert(crafting.SetRecipeVisible(171, finish.recipeId, true) and crafting.SetRecipeVisible(171, base.recipeId, true))

local tip = CreateFrame("Frame", nil, UIParent)
function tip:AddLine(text) self.lines[#self.lines + 1] = text end
function tip:NumLines() return #self.lines end
function tip:GetLeftLine() return {GetLineHeight = function() return 14 end} end
function tip:GetMinimumWidth() return 190 end
function tip:GetHeight() return 80 end
local function resetTip()
    tip:Fire("OnTooltipCleared")
    tip.lines, tip.embedded = {}, nil
end
local function embed(frame, panel)
    frame.embedded = panel
    panel:Show()
end
local function card(itemID, source)
    for _, frame in ipairs(tip.embedded.graph.cards) do
        local node = frame.entry and frame.entry.node
        if frame:IsShown() and node and node.itemID == itemID and (not source or node.source == source) then return frame end
    end
end
local function hasText(text)
    for _, line in ipairs(tip.lines) do if line:find(text, 1, true) then return true end end
end
local item = data.byItem[ancient]
local function draw()
    resetTip()
    local route = assert(crafting.Preview(data, item, 4, actor.key))
    assert(route.crafts == 2 and route.outputMin == 4 and route.outputMax == 10)
    local supply = route.materialSupply[supreme].routes[1]
    assert(supply.crafts == 1 and supply.quantity == 2 and supply.outputMin == 2)
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    return supply
end

GameTooltip_InsertFrame = embed
finish.batchOutputObservation = {quantity = 7, casts = 2}
assert(draw().outputMax == 5, "An attached profile does not erase the prerequisite's known native range")
assert(hasText(FC.L.craftOutputLastNativeBatch:format(7, 2)),
    "Account shows the actual batch in addition to the possible output for the new request")
local root, prerequisite = assert(card(ancient)), assert(card(supreme))
assert(root.count:GetText() == "4–10" and root.craftOutput:GetText() == FC.L.graphRangePerCast:format("2–5"))
assert(prerequisite.count:GetText() == "2–5" and prerequisite.craftOutput:GetText() == FC.L.graphNeedAmount:format(2))
assert(card(dreamfoil).count:GetText() == "30" and card(essence).count:GetText() == "2",
    "The two root casts and one prerequisite cast leave the exact leaf reagent needs unchanged")

GameTooltip_InsertFrame = nil
draw()
local prerequisiteForecast = FC.L.graphOnePlannedCast .. " • " .. FC.L.craftOutputGuaranteed:format(2)
    .. "\n" .. FC.L.recipeOutputRange:format("2–5")
assert(not tip.embedded and hasText(FC.L.recipeOutputRange:format("2–5"))
    and hasText(FC.L.network.craftMaterial:format(2, base.name))
    and hasText(prerequisiteForecast)
    and hasText(FC.L.network.craftMaterial:format(30, GetItemInfo(dreamfoil))),
    "The plain tooltip shows the prerequisite forecast and the actual requirements")

do
    local savedProfile, savedMaximum = base.outputProfile, base.yieldMax
    base.outputProfile = {outputMin = 2, outputMax = 2, possibleOutputMax = 5, bonusKnown = true, bonusPossible = true}
    base.yieldMax = 2
    draw()
    assert(hasText(prerequisiteForecast), "The exact prerequisite profile supplies the upper bound in the plain tooltip")
    GameTooltip_InsertFrame = embed
    assert(draw().outputMax == 5 and card(supreme).count:GetText() == "2–5",
        "The exact prerequisite profile supplies the upper bound in the embedded tooltip")

    local route = assert(crafting.Preview(data, item, 4, actor.key))
    local supply = route.materialSupply[supreme].routes[1]
    supply.outputMax = nil
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    assert(card(supreme).count:GetText() == "2–5", "The matching crafter's recipe fills in a missing nested maximum")
    assert(not supply.outputMax and supply.quantity == 2, "The preview preserves the original supply")

    supply.outputMax = supply.outputMin
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    assert(card(supreme).count:GetText() == "2–5" and supply.outputMax == 2,
        "A baseline-only nested maximum can display the exact recipe range without changing the route")
    supply.outputMax = nil

    GameTooltip_InsertFrame = nil
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    assert(hasText(prerequisiteForecast), "The matching crafter's recipe also supplies the nested text range")

    GameTooltip_InsertFrame = embed
    supply.sourceKey = "unmatched crafter"
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    assert(card(supreme).count:GetText() == "2" and not card(supreme).entry.craftOutputs[1].maximum,
        "An unmatched crafter cannot borrow the range from a different character")
    supply.sourceKey, supply.outputMin = actor.key, 3
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    local mismatched = card(supreme).entry.craftOutputs[1]
    assert(mismatched.minimum == 3 and not mismatched.maximum,
        "An incompatible per-cast minimum keeps the supply's original forecast")
    base.outputProfile, base.yieldMax = savedProfile, savedMaximum
end

GameTooltip_InsertFrame = embed
base.outputProfile.bonusKnown = false
local unknownSupply = draw()
assert(unknownSupply.outputMax == nil and unknownSupply.yieldMaxBeforeBonus == 5 and card(supreme).count:GetText() == "2"
    and card(supreme).entry.craftOutputs[1].maximumBeforeBonus == 5,
    "The account chain carries the verified baseline through nested supply without claiming a total maximum")
base.outputProfile.bonusKnown, base.outputProfile.bonusPossible = true, true
assert(draw().unboundedBonus and card(supreme).count:GetText() == FC.L.graphBonusAmount:format(2),
    "A known proc with unknown size does not invent an upper bound")

do
    local original = finish.outputProfile
    finish.outputProfile = {outputMin = 2, outputMax = 5, bonusKnown = false}
    GameTooltip_InsertFrame = nil
    resetTip()
    local route = assert(crafting.Preview(data, item, 4, actor.key))
    assert(route.crafts == 2 and route.outputMin == 4 and not route.outputMax and route.yieldMaxBeforeBonus == 5)
    FC.NetworkCraftTooltip.AddLines(tip, data, item, route, nil)
    assert(hasText(FC.L.recipeOutputBeforeBonus:format("2–5")) and not hasText(FC.L.recipeOutputRange:format("2–5")),
        "Account text shows the known pre-bonus range without presenting it as the total range")
    finish.outputProfile = original
    GameTooltip_InsertFrame = embed
end

do
    base.outputProfile = {outputMin = 2, outputMax = 5, bonusKnown = true}
    inventory.coverage[actor.key].bank = "cached"
    local function stock(location)
        return {characterKey = actor.key, location = location, quantity = 1, available = true}
    end
    inventory.byItem[supreme] = {stock("bags"), stock("bank")}
    inventory.byItem[essence] = {stock("bags")}
    local mixedData = FC.Network.BuildIndex(inventory, catalog)
    local mixedItem = mixedData.byItem[ancient]
    local mixed = assert(crafting.Preview(mixedData, mixedItem, 6, actor.key))
    local supply = mixed.materialSupply[supreme].routes[1]
    assert(mixed.crafts == 3 and supply.sourceKey == actor.key and supply.quantity == 1
        and supply.crafts == 1 and supply.outputMin == 2 and supply.outputMax == 5,
        "The current crafter needs one craft to cover the one Supreme left after bags and bank")

    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, mixedData, mixedItem, mixed, nil)
    local requirement = assert(card(supreme, "Mixed"))
    assert(requirement.count:GetText() == "3" and card(supreme, "Owned").count:GetText() == "1"
        and card(supreme, "Bank").count:GetText() == "1")
    local made = assert(card(supreme, "Make"))
    assert(made.count:GetText() == "2–5" and made.craftOutput:GetText() == FC.L.graphNeedAmount:format(1))
    assert(card(dreamfoil).count:GetText() == "30", "The crafted slice consumes one cast of ingredients")
    assert(card(essence, "Mixed").count:GetText() == "3" and card(essence, "Owned").count:GetText() == "1"
        and card(essence, "Buy").count:GetText() == "2", "Only the unsupplied portion is displayed for Buy")

    GameTooltip_InsertFrame = nil
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, mixedData, mixedItem, mixed, nil)
    assert(hasText(FC.L.network.craftMaterial:format(3, base.name))
        and hasText(FC.L.network.craftMaterial:format(1, base.name))
        and hasText(FC.L.graphBatchOutput:format("6–15"))
        and hasText(FC.L.recipeOutputRange:format("2–5"))
        and hasText(prerequisiteForecast)
        and hasText(FC.L.network.craftMaterial:format(2, GetItemInfo(essence))),
        "The plain tooltip retains the split amounts and the per-cast range")
    GameTooltip_InsertFrame = embed
end

do
    inventory.byItem[supreme] = nil
    inventory.byItem[dreamfoil] = {{characterKey = actor.key, location = "bank", quantity = 29, available = true}}
    local bankData = FC.Network.BuildIndex(inventory, catalog)
    local bankItem = bankData.byItem[ancient]
    local route = assert(crafting.Preview(bankData, bankItem, 1, actor.key))
    local supply = route.materialSupply[supreme].routes[1]
    assert(route.crafts == 1 and route.outputMin == 2 and supply.quantity == 1 and supply.crafts == 1)

    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, bankData, bankItem, route, nil)
    assert(card(ancient).count:GetText() == "2–5" and card(supreme, "Make").count:GetText() == "2–5"
        and card(supreme, "Make").craftOutput:GetText() == FC.L.graphNeedAmount:format(1),
        "The Bank craft tooltip badges both recipes with their ranges and shows the one-flask demand separately")
    assert(card(dreamfoil, "Bank").count:GetText() == "29" and card(dreamfoil, "Buy").count:GetText() == "1",
        "The nested cast keeps the full 30 Dreamfoil demand split between Bank and Buy")

    route.outputMax = route.outputMin
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, bankData, bankItem, route, nil)
    assert(card(ancient).count:GetText() == "2–5" and hasText(FC.L.recipeOutputRange:format("2–5")),
        "A minimum-only route keeps the exact recipe's bounded output on the root card")

    local recorded = route.recipe
    route.recipe = {yield = 1, yieldMax = 4}
    route.outputMax = 5
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, bankData, bankItem, route, nil)
    assert(card(ancient).count:GetText() == "2–5" and hasText(FC.L.recipeOutputRange:format("2–5")),
        "A known planned range survives a different catalog minimum")

    route.outputMax = route.outputMin
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, bankData, bankItem, route, nil)
    assert(card(ancient).count:GetText() == "2" and not hasText(FC.L.recipeOutputRange:format("1–4")),
        "A changed catalog minimum cannot provide a missing maximum")
    route.recipe = recorded
end

do
    local left, right = 5501, 5502
    local savedReagents = finish.reagents
    finish.reagents = {reagent(left, 1), reagent(right, 1)}
    local leftCraft = recipe(5501, "Left intermediate", {reagent(supreme, 1)})
    local rightCraft = recipe(5502, "Right intermediate", {reagent(supreme, 1)})
    leftCraft.yield, leftCraft.yieldMax, rightCraft.yield, rightCraft.yieldMax = 1, 1, 1, 1
    local recipeIndex = {byItem = {[ancient] = {finish}, [supreme] = {base}, [left] = {leftCraft}, [right] = {rightCraft}}}
    local sharedData = FC.Network.BuildIndex({characters = {actor}, coverage = {[actor.key] = {bags = "live"}},
        byItem = {[dreamfoil] = {{characterKey = actor.key, location = "bags", quantity = 60, available = true}}}}, recipeIndex)
    local sharedItem = sharedData.byItem[ancient]
    local shared = assert(crafting.Preview(sharedData, sharedItem, 2, actor.key))
    assert(#shared.subcrafts == 3 and #shared.purchases == 0)
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, sharedData, sharedItem, shared, nil)
    local produced, allocation = assert(card(supreme, "Make")), assert(card(supreme, "Covered"))
    assert(produced.count:GetText() == "2–5" and produced.craftOutput:GetText() == FC.L.graphNeedAmount:format(1)
        and allocation.count:GetText() == "1" and allocation.entry.node.sourceLabel == FC.L.network.flowSharedCraftOutput
        and card(dreamfoil).count:GetText() == "30",
        "the tooltip shows one cast's output and the other branch's allocation without a second set of reagents")
    GameTooltip_InsertFrame = nil
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, sharedData, sharedItem, shared, nil)
    assert(hasText(FC.L.network.flowSharedCraftOutput) and hasText(FC.L.recipeOutputRange:format("2–5")))
    GameTooltip_InsertFrame = embed

    local originalLogistics, originalMarket, originalPreferences = FC.Logistics, FC.MarketAdapter, FC.state.db.preferences
    local depthRevision, rawDepth, outputDepth = 1, 60, false
    FC.Logistics = {
        GetAuctionDepthRevision = function() return depthRevision end,
        GetObservedAuctionPrice = function(id, quantity)
            if id == ancient and outputDepth then
                local copper = math.min(quantity, 2) * 150 + math.max(0, quantity - 2) * 450
                return {totalCopper = copper, quantity = quantity, complete = true}, true
            end
            if id ~= dreamfoil or rawDepth == nil then return end
            if quantity > rawDepth then return nil, true end
            local copper = math.min(quantity, 30) * 10 + math.max(0, quantity - 30) * 20
            return {totalCopper = copper, quantity = quantity, complete = true}, true
        end,
        QueueFinishedPurchase = function() error("a preview cannot create a shopping order") end,
    }
    FC.MarketAdapter = {GetQuote = function(id)
        if id == ancient then return {itemID = id, unitPrice = 450, unit = "item", age = 1} end
    end}
    local comparison = assert(crafting.ComparePurchase(sharedData, sharedItem, 1, actor.key))
    assert(comparison.cheaper == "make" and comparison.make == 300 and comparison.buy == 450,
        "buy advice prices one shared intermediate cast across both branches")
    local project = assert(crafting.Project(sharedData, sharedItem, shared, comparison))
    assert(project.manufacturingEstimate == 300 and project.estimatedProfit == 555,
        "the tooltip prices the actual materials and values the guaranteed two final items")
    local order = assert(crafting.Preview(sharedData, sharedItem, 1, actor.key, nil, {orderPricing = true}))
    assert(order.materialSupply and not order.purchaseSplit,
        "the order does not buy a finished item that costs more than the shared craft route")

    local larger = assert(crafting.Preview(sharedData, sharedItem, 4, actor.key))
    project = assert(crafting.Project(sharedData, sharedItem, larger))
    assert(project.manufacturingEstimate == 900,
        "the two required intermediate casts share one market-depth quote for all 60 Dreamfoil")
    outputDepth, depthRevision = true, depthRevision + 1
    local mixed = assert(crafting.Preview(sharedData, sharedItem, 4, actor.key, nil, {orderPricing = true})).purchaseSplit
    assert(mixed and mixed.buy == 2 and mixed.make == 2 and mixed.copper == 300 and mixed.total == 600,
        "buying a cheap tier can still replace a whole cast and price the smaller shared chain")
    rawDepth, depthRevision = 30, depthRevision + 1
    project = assert(crafting.Project(sharedData, sharedItem, larger))
    assert(not project.manufacturingEstimate and not project.estimatedProfit,
        "incomplete depth cannot price only the cheapest part of the planned material quantity")

    local originalReservations, originalRevision = FC.NetworkOrders.GetSupplyReservations, FC.NetworkOrders.GetRevision
    local holds, ordersRevision = {}, 0
    FC.NetworkOrders.GetSupplyReservations = function() return holds end
    FC.NetworkOrders.GetRevision = function() return ordersRevision end
    local saleQuote = FC.MarketAdapter.GetQuote
    FC.MarketAdapter.GetQuote = function(id)
        if id == supreme then return {itemID = id, unitPrice = 80, unit = "item", age = 1} end
        return saleQuote(id)
    end
    local withStock = FC.Network.BuildIndex({characters = {actor}, coverage = {[actor.key] = {bags = "live"}}, byItem = {
        [supreme] = {{characterKey = actor.key, location = "bags", quantity = 2, available = true}},
        [dreamfoil] = {{characterKey = actor.key, location = "bags", quantity = 30, available = true}},
    }}, recipeIndex)
    local withStockItem = withStock.byItem[ancient]
    assert(crafting.ComparePurchase(withStock, withStockItem, 1, actor.key).make == 160)
    local orderBasis = crafting.GetOrderPricingRevision()
    holds[FC.Network.SupplyStockKey(actor.key, "bags", supreme)], ordersRevision = 2, ordersRevision + 1
    assert(crafting.ComparePurchase(withStock, withStockItem, 1, actor.key).make == 300
        and crafting.GetOrderPricingRevision() ~= orderBasis,
        "reservations refresh buy advice and invalidate order pricing on the same inventory snapshot")
    FC.NetworkOrders.GetSupplyReservations, FC.NetworkOrders.GetRevision = originalReservations, originalRevision

    FC.MarketAdapter.GetQuote = function(id, _, provider, fallback)
        if id == dreamfoil and (provider ~= "tsm" or fallback) then
            return {itemID = id, unitPrice = 10, unit = "item", age = 1}
        end
    end
    local missing = FC.Network.BuildIndex({characters = {actor}, coverage = {[actor.key] = {bags = "live"}}, byItem = {}},
        recipeIndex)
    local missingItem = missing.byItem[ancient]
    local needDeepPurchase = assert(crafting.Preview(missing, missingItem, 4, actor.key))
    assert(not needDeepPurchase.purchaseCopper and not crafting.Project(missing, missingItem, needDeepPurchase).manufacturingEstimate,
        "observed shortages keep the cash quote and manufacturing value neutral even with a cached unit price")
    rawDepth, depthRevision = nil, depthRevision + 1
    FC.state.db.preferences = {provider = "tsm", allowFallback = false}
    local needPurchase = assert(crafting.Preview(missing, missingItem, 2, actor.key))
    assert(not needPurchase.purchaseCopper and not crafting.Project(missing, missingItem, needPurchase).manufacturingEstimate,
        "the cash quote and manufacturing value honor the selected market provider and fallback policy")
    FC.state.db.preferences.allowFallback = true
    needPurchase = assert(crafting.Preview(missing, missingItem, 2, actor.key))
    assert(needPurchase.purchaseCopper == 300 and crafting.Project(missing, missingItem, needPurchase).manufacturingEstimate == 300)
    FC.Logistics, FC.MarketAdapter = originalLogistics, originalMarket
    FC.state.db.preferences = originalPreferences
    finish.reagents = savedReagents
end

finish.reagents = {}
resetTip()
local noInputs = assert(crafting.Preview(data, item, 1, actor.key))
FC.NetworkCraftTooltip.AddLines(tip, data, item, noInputs, nil)
assert(card(ancient).count:GetText() == "2–5" and #tip.embedded.graph.layout == 1
    and not hasText(FC.L.network.craftMaterials), "A ranged craft without reagents still shows its output card")

finish.outputProfile = {outputMin = 2, outputMax = 2, possibleOutputMax = 3, bonusKnown = true,
    bonusPossible = true, chance = 0.3, extraMin = 1, extraMax = 1}
resetTip()
local verified = assert(crafting.Preview(data, item, 1, actor.key))
local quote = {itemID = ancient, unitPrice = 100, unit = "item", source = "fixture"}
local projected = assert(crafting.Project(data, item, verified, {
    recipe = verified.recipe, quantity = 1, make = 100, marketQuote = quote}))
FC.NetworkCraftTooltip.AddLines(tip, data, item, verified, projected)
assert(projected.estimatedProfit == 90 and hasText(FC.L.planExpectedOutput:format(2.3))
    and card(ancient).count:GetText() == "2–3" and verified.crafts == 1 and verified.outputMin == 2,
    "Account economics display a separate average and preserve the true range and queued minimum")

do
    local alt = {key = "fixture-alt", name = "Fixture alt", realm = actor.realm, region = actor.region,
        client = actor.client, faction = actor.faction, mailRecipient = "Fixturealt", scopeVerified = true}
    local function cachedRow(recipe, itemID, inputs, maximum)
        return {id = recipe.recipeId, name = recipe.name, learned = true, outputKind = "item", outputItemID = itemID,
            completeness = "complete", reagents = inputs, yield = 2, yieldMax = 2,
            outputProfile = {source = "mastery", masteryActive = true, bonusKnown = true, bonusPossible = true,
                outputMin = 2, outputMax = 2, possibleOutputMax = maximum}}
    end
    local function cachedBuild(maximum)
        return {revision = 1, professions = {[171] = {id = 171, name = "Alchemy", recipesById = {
            [finish.recipeId] = cachedRow(finish, ancient, {reagent(supreme, 1)}, maximum),
            [base.recipeId] = cachedRow(base, supreme, base.reagents, maximum),
        }, observedAtByRecipe = {[finish.recipeId] = 99, [base.recipeId] = 99}}}}
    end
    -- If the other interface leaked into this view, its newer alias would win.
    FC.state.db.catalog = {characters = {
        ["FixtureAlt"] = {networkActor = alt, builds = {[FC.state.build] = cachedBuild(5)}},
        ["FixtureOtherClient"] = {networkActor = {key = alt.key, name = alt.name, linkedAt = 100},
            builds = {[50504] = cachedBuild(9)}},
    }}
    FC.NetworkInventory.Snapshot = function()
        return {revision = 1, characters = {actor, alt},
            coverage = {[actor.key] = {bags = "live"}, [alt.key] = {bags = "cached"}},
            byItem = {[dreamfoil] = {{characterKey = alt.key, location = "bags", quantity = 30,
                transferable = true, available = true}}}}
    end
    assert(loadfile("FluxCraft/NetworkRecipes.lua"))("FluxLogistics", FC)
    local cachedData = FC.Network.Snapshot()
    local cachedItem = cachedData.byItem[ancient]
    local route = assert(crafting.Preview(cachedData, cachedItem, 1, alt.key))
    local supply = route.materialSupply[supreme].routes[1]
    assert(route.recipe.current == false and route.recipe.characterKey == alt.key and supply.sourceKey == alt.key
        and route.outputMin == 2 and route.outputMax == 5 and supply.quantity == 1 and supply.outputMax == 5,
        "The offline crafter's own recipe observations qualify both forecasts on the current client")
    resetTip()
    FC.NetworkCraftTooltip.AddLines(tip, cachedData, cachedItem, route)
    local made = assert(card(supreme, "Make"))
    assert(card(ancient).count:GetText() == "2–5" and made.count:GetText() == "2–5"
        and made.craftOutput:GetText() == FC.L.graphNeedAmount:format(1) and card(dreamfoil).count:GetText() == "30",
        "The saved crafter's tooltip uses both output ranges and the unchanged material demand")
end

print("Account craft tooltip output and material counts passed")
