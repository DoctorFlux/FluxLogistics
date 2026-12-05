local function observeSpellcloth()
    local FC = {target = "anniversary", enchantingTarget = "anniversary"}
    local book = {count = 1, ingredients = {21842, 21884, 22457}, rows = 1, spellfire = false}
    GetBuildInfo = function() return "2.5.6", "70577", "", 20506 end
    UnitGUID = function() return "Player-fixture" end
    IsSpellKnown = function(id)
        if id == 26797 then return book.spellfire end
        return false
    end
    GetSpellInfo = function(id)
        if id == 3908 or id == 12180 then return "Tailoring" end
    end
    GetNumSpellTabs = function() return 1 end
    GetSpellTabInfo = function() return "General", nil, 0, 1 end
    GetSpellBookItemInfo = function() return "SPELL", 12180 end
    GetSpellBookItemName = function() return "Tailoring" end
    TradeSkillFrame = {IsShown = function() return true end, IsVisible = function() return true end}
    GetTradeSkillLine = function() return "Tailoring", 375, 375 end
    GetTradeSkillInfo = function() return "Spellcloth", "optimal" end
    GetNumTradeSkills = function() return book.rows end
    GetTradeSkillSelectionIndex = function() return 1 end
    GetTradeSkillNumMade = function() return book.count, book.count end
    GetTradeSkillItemLink = function() return "|Hitem:24271|h[Spellcloth]|h" end
    GetTradeSkillRecipeLink = function()
        if book.link then return "|Henchant:" .. book.link .. "|h[Spellcloth]|h" end
    end
    GetTradeSkillNumReagents = function() return #book.ingredients end
    GetTradeSkillReagentInfo = function() return "reagent", nil, 1 end
    GetTradeSkillReagentItemLink = function(_, slot)
        return "|Hitem:" .. book.ingredients[slot] .. "|h[reagent]|h"
    end
    Flux = {Inventory = {Professions = {ListCachedRecipes = function() return {}, "complete" end}}}
    FluxLogisticsDB = {}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog", "Clients", "Graph", "RecipeList"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    local oldID = "legacy:fp:12180:24271:1:1:21842x1:21884x1:22457x1"
    local old = assert(snapshot.recipesById[oldID])
    assert(old.yield == 1 and #snapshot.byOutput[24271] == 1 and snapshot.learnedRecipeCounts["12180"] == 1)
    return FC, book, oldID
end

local FC, book, oldID = observeSpellcloth()
local linkedID = "legacy:spell:31373"
book.count, book.link, book.spellfire = 2, 31373, true
for _ = 1, 2 do
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    local linked = assert(snapshot.recipesById[linkedID])
    assert(linked.yield == 2 and linked.outputProfile.masteryActive)
    assert(snapshot.classicRecipeAliases[oldID] == linkedID and snapshot.learnedRecipeCounts["12180"] == 1
        and #snapshot.byOutput[24271] == 1 and snapshot.byOutput[24271][1] == linkedID,
        "hydrating the learned Spellcloth link and its exact second output keeps one producer")
    local rows = FC.RecipeList.Select(snapshot, 12180, {}, {[oldID] = {favorite = true}}, function(row) return row.name end, {})
    assert(#rows == 1 and rows[1].recipe == linked and rows[1].favorite)
    assert(FC.Catalog.ResolveLive(FC.Catalog.Get(oldID)) == 1, "an older queue can still validate its original recipe")
end

for _, failure in ipairs({"inactive", "unavailable", "different spell", "different reagent", "duplicate rows"}) do
    FC, book, oldID = observeSpellcloth()
    book.count, book.link, book.spellfire = 2, 31373, true
    if failure == "inactive" then book.spellfire = false end
    if failure == "unavailable" then IsSpellKnown = nil end
    if failure == "different spell" then book.link = 26751 end
    if failure == "different reagent" then book.ingredients[3] = 22456 end
    if failure == "duplicate rows" then book.rows = 2 end
    assert(FC.Catalog.Refresh())
    assert(not FC.Catalog.Snapshot().classicRecipeAliases[oldID], failure .. " cannot prove the alternate yield identity")
end

local doubledID = "legacy:fp:12180:24271:2:2:21842x1:21884x1:22457x1"
for _, linkHadBonus in ipairs({false, true}) do
    FC, book, oldID = observeSpellcloth()
    book.link, book.count, book.spellfire = 31373, linkHadBonus and 2 or 1, linkHadBonus
    assert(FC.Catalog.Refresh())
    assert(FC.Catalog.Snapshot().classicRecipeAliases[oldID] == linkedID)
    book.link, book.count, book.spellfire = nil, 2, true
    local metadata = {[oldID] = {favorite = true}, [linkedID] = {note = "saved after the link appeared"}}
    for _ = 1, 2 do
        assert(FC.Catalog.Refresh())
        local snapshot = FC.Catalog.Snapshot()
        local aliases = snapshot.classicRecipeAliases
        assert(aliases[oldID] == doubledID and aliases[linkedID] == doubledID and not aliases[doubledID],
            "an older recipe identity follows the current row directly when the exact link disappears")
        local rows = FC.RecipeList.Select(snapshot, 12180, {}, metadata, function(row) return row.name end, {})
        assert(#rows == 1 and rows[1].recipe.id == doubledID and rows[1].recipe.yield == 2 and rows[1].favorite
            and #snapshot.byOutput[24271] == 1 and snapshot.learnedRecipeCounts["12180"] == 1)
        local searched = FC.RecipeList.Select(snapshot, 12180, {search = "after the link"},
            metadata, function(row) return row.name end, {})
        assert(#searched == 1 and searched[1].recipe.id == doubledID,
            "saved metadata under either observed identity stays with the visible producer")
        assert(not FC.Catalog.ResolveLive(FC.Catalog.Get(linkedID)),
            "a display alias does not authorize a linked native craft while its link is unavailable")
    end
    book.link = 31373
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    assert(snapshot.classicRecipeAliases[oldID] == linkedID and snapshot.classicRecipeAliases[doubledID] == linkedID
        and not snapshot.classicRecipeAliases[linkedID] and #snapshot.byOutput[24271] == 1,
        "rehydrating the link keeps flattened aliases and one producer")
end

for _, failure in ipairs({"inactive", "unavailable", "different reagent", "duplicate rows"}) do
    FC, book, oldID = observeSpellcloth()
    book.link = 31373
    assert(FC.Catalog.Refresh())
    book.link, book.count, book.spellfire = nil, 2, true
    if failure == "inactive" then book.spellfire = false end
    if failure == "unavailable" then IsSpellKnown = nil end
    if failure == "different reagent" then book.ingredients[3] = 22456 end
    if failure == "duplicate rows" then book.rows = 2 end
    assert(FC.Catalog.Refresh())
    assert(not FC.Catalog.Snapshot().classicRecipeAliases[linkedID], failure .. " cannot prove the linkless replacement")
end
do
    FC, book, oldID = observeSpellcloth()
    local info, made, item, link = GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink, GetTradeSkillRecipeLink
    local size, reagent, reagentLink = GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    book.rows = 2
    GetTradeSkillInfo = function(index)
        if index == 2 then return "Fixture garment", "optimal" end
        return info(index)
    end
    GetTradeSkillNumMade = function(index)
        if index == 2 then return 1, 1 end
        return made(index)
    end
    GetTradeSkillItemLink = function(index)
        return index == 2 and "|Hitem:990002|h[Fixture garment]|h" or item(index)
    end
    GetTradeSkillRecipeLink = function(index)
        return index == 2 and "|Henchant:990001|h[Fixture garment]|h" or link(index)
    end
    GetTradeSkillNumReagents = function(index) return index == 2 and 1 or size(index) end
    GetTradeSkillReagentInfo = function(index, slot)
        if index == 2 then return "Spellcloth", nil, 2 end
        return reagent(index, slot)
    end
    GetTradeSkillReagentItemLink = function(index, slot)
        return index == 2 and "|Hitem:24271|h[Spellcloth]|h" or reagentLink(index, slot)
    end
    assert(FC.Catalog.Refresh())
    local before = FC.Catalog.Snapshot()
    FC.state = {characterKey = before.characterKey, build = before.build, clientBuild = 70577,
        db = FluxLogisticsDB, char = {}, ready = true}
    FC.On, FC.Emit = function() end, function() end
    CreateFrame = function() return {RegisterEvent = function() end, SetScript = function() end} end
    local bags = {[21842] = 4, [21884] = 4, [22457] = 4}
    FC.InventoryAdapter = {Snapshot = function() return bags end, Count = function(id) return bags[id] or 0 end,
        GetStatus = function() return {reliable = true, source = "fixture"} end,
        GetRevision = function() return "fixture-bags" end}
    for _, module in ipairs({"Planner", "Pricing", "Queue", "Logistics", "Execution"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    assert(FC.Queue.Initialize(FC.state.char))
    local function preview()
        return FC.Logistics.Preview({recipeId = oldID, requestedCasts = 2, bagsOnly = true, autoBuyVendor = false})
    end
    local job = assert(FC.Queue.Accept(assert(preview()), preview))
    assert(job.tasks[1].yield == 1 and job.tasks[1].executions == 2)
    local function previewGarment()
        return FC.Logistics.Preview({recipeId = "legacy:spell:990001", quantity = 1, bagsOnly = true,
            autoBuyVendor = false, choices = {[24271] = {source = "Make", recipeId = oldID}}})
    end
    local garment = assert(FC.Queue.Accept(assert(previewGarment()), previewGarment))
    assert(#garment.tasks == 2 and garment.tasks[1].recipeId == oldID and garment.tasks[1].executions == 2)

    book.count, book.link, book.spellfire = 2, 31373, true
    assert(FC.Catalog.Refresh())
    local queued, linked = FC.Catalog.GetRecipeForQueue(oldID)
    assert(queued.id == oldID and queued.revision == job.tasks[1].recipeRevision
        and queued.legacySpellID == 31373 and linked == linkedID
        and queued.yield == 2 and FC.Catalog.Get(oldID).yield == 1,
        "queues can use the current learned output under their saved ID without rewriting the earlier observation")
    local openProfession = FC.Clients.CurrentProfessionID
    FC.Clients.CurrentProfessionID = function() end
    local review = assert(FC.Execution.GetYieldReview(job))
    local plan = assert(FC.Execution.PreviewYieldReview(job, review))
    assert(plan.rootRecipeId == oldID and plan.summary.output == 4 and plan.tasks[1].executions == 2)
    book.spellfire = false
    assert(not FC.Execution.AcceptYieldReview(job, review, plan) and job.status == "queued",
        "the live spellbook is checked again before the older queue ID is revised")
    book.spellfire = true
    local replacement = assert(FC.Execution.AcceptYieldReview(job, review, plan))
    assert(replacement.rootRecipeId == oldID and replacement.summary.output == 4 and job.status == "replaced")
    FC.Clients.CurrentProfessionID = openProfession
    assert(FC.Clients.Resolve(replacement.tasks[1], FC.Catalog.GetRecipeForQueue(oldID)),
        "the revised task still resolves through the exact native Spellcloth row")
    local garmentReview = assert(FC.Execution.GetYieldReview(garment))
    local garmentPlan = assert(FC.Execution.PreviewYieldReview(garment, garmentReview))
    local revisedGarment = assert(FC.Execution.AcceptYieldReview(garment, garmentReview, garmentPlan))
    assert(#revisedGarment.tasks == 2 and revisedGarment.tasks[1].recipeId == oldID
        and revisedGarment.tasks[1].executions == 1 and revisedGarment.goal.sourceChoices["24271"].recipeId == oldID
        and FC.Catalog.Snapshot().byOutput[24271][1] == linkedID,
        "the reviewed precursor uses its current yield and keeps the accepted Make choice without changing the catalog")
end

do
    FC, book = observeSpellcloth()
    book.count, book.link, book.spellfire = 2, 31373, true
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    FC.state = {characterKey = snapshot.characterKey, build = snapshot.build, clientBuild = 70577,
        db = FluxLogisticsDB, char = {}, ready = true}
    FC.On, FC.Emit = function() end, function() end
    local bags = {[21842] = 4, [21884] = 4, [22457] = 4}
    FC.InventoryAdapter = {Snapshot = function() return bags end, Count = function(id) return bags[id] or 0 end,
        GetStatus = function() return {reliable = true, source = "fixture"} end,
        GetRevision = function() return "fixture-bags" end}
    for _, module in ipairs({"Planner", "Pricing", "Queue", "Logistics", "Execution"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    assert(FC.Queue.Initialize(FC.state.char))
    local function preview()
        return FC.Logistics.Preview({recipeId = linkedID, quantity = 1, bagsOnly = true, autoBuyVendor = false})
    end
    local function stockTarget()
        return assert(FC.Logistics.Preview({recipeId = linkedID, intent = "stockUpTo", quantity = 2,
            bagsOnly = true, autoBuyVendor = false}))
    end
    local job = assert(FC.Queue.Accept(assert(preview()), preview))
    assert(job.tasks[1].yield == 2 and FC.Queue.SetPaused(job.id, true))
    assert(stockTarget().summary.requested == 0 and FC.Queue.PendingCarriedSurplus(job) == 1)

    book.count, book.spellfire = 1, false
    assert(FC.Catalog.Refresh())
    FC.Queue.InvalidateRecipes(FC.Catalog.Snapshot())
    local review = assert(FC.Execution.GetYieldReview(job))
    assert(review.previousYield == 2 and review.currentYield == 1 and job.status == "paused")
    local plan = stockTarget()
    assert(plan.status == "ready" and plan.summary.requested == 1 and plan.tasks[1].yield == 1
        and plan.tasks[1].executions == 1, "Stock Up To credits only the remaining guaranteed Spellcloth")
    assert(job.tasks[1].yield == 2 and job.reservations["21842"] == 1,
        "forecasting leaves the paused queue journal and reagent holds intact")
    bags[24271] = 1
    assert(stockTarget().summary.requested == 0, "observed carried cloth still contributes to the target")
end
do
    FC, book = observeSpellcloth()
    book.count, book.link, book.spellfire, book.rows = 2, 31373, true, 2
    local pantsID, pantsItem = "legacy:spell:31452", 24262
    local pantsReagents = {{24271, 10}, {23571, 5}, {23572, 1}}
    local info, made, item, link = GetTradeSkillInfo, GetTradeSkillNumMade, GetTradeSkillItemLink, GetTradeSkillRecipeLink
    local size, reagent, reagentLink = GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    GetTradeSkillInfo = function(index)
        if index == 2 then return "Spellstrike Pants", "optimal" end
        return info(index)
    end
    GetTradeSkillNumMade = function(index)
        if index == 2 then return 1, 1 end
        return made(index)
    end
    GetTradeSkillItemLink = function(index)
        return index == 2 and "|Hitem:24262|h[Spellstrike Pants]|h" or item(index)
    end
    GetTradeSkillRecipeLink = function(index)
        return index == 2 and "|Henchant:31452|h[Spellstrike Pants]|h" or link(index)
    end
    GetTradeSkillNumReagents = function(index)
        return index == 2 and #pantsReagents or size(index)
    end
    GetTradeSkillReagentInfo = function(index, slot)
        if index == 2 then return "reagent", nil, pantsReagents[slot][2] end
        return reagent(index, slot)
    end
    GetTradeSkillReagentItemLink = function(index, slot)
        return index == 2 and "|Hitem:" .. pantsReagents[slot][1] .. "|h[reagent]|h" or reagentLink(index, slot)
    end
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    FC.state = {characterKey = snapshot.characterKey, build = snapshot.build, clientBuild = 70577,
        db = FluxLogisticsDB, char = {}, ready = true}
    FC.On, FC.Emit = function() end, function() end
    local bags = {[21842] = 20, [21884] = 20, [22457] = 20, [23571] = 15, [23572] = 3}
    FC.InventoryAdapter = {Snapshot = function() return bags end, Count = function(id) return bags[id] or 0 end,
        GetStatus = function() return {reliable = true, source = "fixture"} end,
        GetRevision = function() return "fixture-bags" end}
    for _, module in ipairs({"Planner", "Pricing", "Queue", "Logistics", "Execution"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    assert(FC.Queue.Initialize(FC.state.char))
    local function preview()
        return FC.Logistics.Preview({recipeId = pantsID, quantity = 2, bagsOnly = true, autoBuyVendor = false})
    end
    local function stockTarget()
        return assert(FC.Logistics.Preview({recipeId = pantsID, intent = "stockUpTo", quantity = 2,
            bagsOnly = true, autoBuyVendor = false}))
    end
    local job = assert(FC.Queue.Accept(assert(preview()), preview))
    local cloth, pants = job.tasks[1], job.tasks[2]
    assert(cloth.recipeId == linkedID and cloth.yield == 2 and cloth.executions == 10
        and pants.recipeId == pantsID and pants.executions == 2)
    assert(FC.Queue.SetPaused(job.id, true) and stockTarget().summary.requested == 0)

    book.spellfire = false
    local known = IsSpellKnown
    IsSpellKnown = function(spellID) return spellID == 26798 or known(spellID) end
    TradeSkillFrame.IsShown = function() return false end
    TradeSkillFrame.IsVisible = TradeSkillFrame.IsShown
    FC.Catalog.RefreshStoredOutput()
    FC.Queue.InvalidateRecipes(FC.Catalog.Snapshot())
    local review = assert(FC.Execution.GetYieldReview(job))
    assert(review.task == cloth and review.previousYield == 2 and review.currentYield == 1
        and review.rootYield == 1)
    assert(stockTarget().summary.requested == 1,
        "Ten guaranteed Spellcloth leave exactly one of two queued Spellstrike Pants covered")
    assert(job.status == "paused" and cloth.yield == 2 and cloth.remainingExecutions == 10
        and pants.remainingExecutions == 2 and job.reservations["21842"] == 10,
        "The stock forecast leaves the accepted task counts and reserved reagents intact")
    bags[pantsItem] = 1
    assert(stockTarget().summary.requested == 0, "The remaining queued pants and counted bags still cover the stock target")
end
local function sharedSpellstrikeCoverage(quantity, carriedCloth)
    local FC, book = observeSpellcloth()
    book.count, book.link, book.spellfire, book.rows = 2, 31373, true, 4
    local pantsSpell, componentSpell = "legacy:spell:31452", "legacy:spell:990103"
    local rows = {
        [2] = {spellID = 31452, itemID = 24262, name = "Spellstrike Pants",
            reagents = {{24271, 10}, {23571, 5}, {23572, 1}}},
        -- These two fixture-only recipes make the planner share the extra
        -- Spellcloth from the first Spellstrike Pants prerequisite batch.
        [3] = {spellID = 990103, itemID = 990104, name = "Fixture-only Cloth Component", reagents = {{24271, 1}}},
        [4] = {spellID = 990101, itemID = 990102, name = "Fixture-only Cloth Set", reagents = {{24262, 1}, {990104, 1}}},
    }
    local function overrideRow(api, read)
        local native = _G[api]
        _G[api] = function(index, ...)
            if rows[index] then return read(rows[index], ...) end
            return native(index, ...)
        end
    end
    overrideRow("GetTradeSkillInfo", function(row) return row.name, "optimal" end)
    overrideRow("GetTradeSkillNumMade", function() return 1, 1 end)
    overrideRow("GetTradeSkillItemLink", function(row) return ("|Hitem:%d|h[%s]|h"):format(row.itemID, row.name) end)
    overrideRow("GetTradeSkillRecipeLink", function(row) return ("|Henchant:%d|h[%s]|h"):format(row.spellID, row.name) end)
    overrideRow("GetTradeSkillNumReagents", function(row) return #row.reagents end)
    overrideRow("GetTradeSkillReagentInfo", function(row, slot) return "reagent", nil, row.reagents[slot][2] end)
    overrideRow("GetTradeSkillReagentItemLink", function(row, slot)
        return ("|Hitem:%d|h[reagent]|h"):format(row.reagents[slot][1])
    end)
    assert(FC.Catalog.Refresh())
    local snapshot = FC.Catalog.Snapshot()
    FC.state = {characterKey = snapshot.characterKey, build = snapshot.build, clientBuild = 70577,
        db = FluxLogisticsDB, char = {}, ready = true}
    FC.On, FC.Emit = function() end, function() end
    local bags = {[21842] = 80, [21884] = 80, [22457] = 80, [23571] = 80, [23572] = 16, [24271] = carriedCloth}
    FC.InventoryAdapter = {Snapshot = function() return bags end, Count = function(id) return bags[id] or 0 end,
        GetStatus = function() return {reliable = true, source = "fixture"} end,
        GetRevision = function() return "fixture-bags" end}
    for _, module in ipairs({"Planner", "Pricing", "Queue", "Logistics", "Execution"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    local queue = FC.Queue
    assert(queue.Initialize(FC.state.char))
    local function preview()
        return FC.Logistics.Preview({recipeId = "legacy:spell:990101", quantity = quantity,
            bagsOnly = true, autoBuyVendor = false})
    end
    local function stockTarget()
        return assert(FC.Logistics.Preview({recipeId = "legacy:spell:990101", intent = "stockUpTo",
            quantity = quantity, bagsOnly = true, autoBuyVendor = false}))
    end
    local job = assert(queue.Accept(assert(preview()), preview))
    assert(stockTarget().summary.requested == 0)
    local producers, consumers, byRecipe = {}, {}, {}
    local clothCasts = 0
    for _, task in ipairs(job.tasks) do
        if task.recipeId == linkedID then
            assert(task.yield == 2)
            producers[#producers + 1] = task
            clothCasts = clothCasts + task.executions
        elseif task.recipeId == pantsSpell or task.recipeId == componentSpell then
            assert(task.executions == quantity)
            consumers[#consumers + 1] = task
            byRecipe[task.recipeId] = task
        end
    end
    assert(#consumers == 2 and #producers == quantity and clothCasts == math.ceil((11 * quantity - carriedCloth) / 2),
        "The planner records the full input needs as ordinary Spellcloth batches")
    local shared = producers[1]
    local claims = {}
    for _, allocation in ipairs(job.allocations) do
        if allocation.producerTaskId == shared.taskId then
            claims[allocation.consumerTaskId] = (claims[allocation.consumerTaskId] or 0) + allocation.quantity
        end
    end
    assert(claims[byRecipe[pantsSpell].taskId] == 10 * quantity - carriedCloth
        and claims[byRecipe[componentSpell].taskId] == 1, "The planner naturally shares the first cloth batch's surplus")
    assert(select(2, queue.NextTask(shared.professionId, job)) == shared)

    -- With the full accepted production settled, both siblings are runnable.
    -- The scheduler prefers the first eligible task in the open profession.
    for _, producer in ipairs(producers) do
        producer.status, producer.completedExecutions, producer.remainingExecutions = "complete", producer.executions, 0
    end
    job.producedReservations["24271"] = 11 * quantity - carriedCloth
    bags[24271] = carriedCloth + clothCasts * shared.yield
    for _, consumer in ipairs(consumers) do
        assert(queue.CanPrepareCraft(job, consumer) and queue.CraftExecutionLimit(job, consumer) == quantity)
    end
    assert(select(2, queue.NextTask(shared.professionId, job)) == consumers[1]
        and select(2, queue.NextTask(shared.professionId, job, function(_, task) return task == consumers[2] end))
            == consumers[2], "Recorded order breaks a runnable tie and does not make the later sibling ineligible")
    for _, producer in ipairs(producers) do
        producer.status, producer.completedExecutions, producer.remainingExecutions = "pending", 0, producer.executions
    end
    job.producedReservations["24271"], bags[24271] = nil, carriedCloth
    assert(queue.SetPaused(job.id, true))
    book.spellfire = false
    local known = IsSpellKnown
    IsSpellKnown = function(spellID) return spellID == 26798 or known(spellID) end
    TradeSkillFrame.IsShown = function() return false end
    TradeSkillFrame.IsVisible = TradeSkillFrame.IsShown
    FC.Catalog.RefreshStoredOutput()
    queue.InvalidateRecipes(FC.Catalog.Snapshot())
    local review = assert(FC.Execution.GetYieldReview(job))
    assert(review.task == shared and review.previousYield == 2 and review.currentYield == 1)
    local requested = stockTarget().summary.requested
    assert(job.status == "paused" and shared.yield == 2 and shared.remainingExecutions == shared.executions
        and job.reservations["21842"] == clothCasts and job.reservations["24271"] == carriedCloth)
    return requested
end

local uncoveredSingle = sharedSpellstrikeCoverage(1, 1)
local uncoveredPartial = sharedSpellstrikeCoverage(2, 19)
assert(uncoveredSingle == 1 and uncoveredPartial == 1,
    ("A shared cloth shortage leaves zero of one or one of two sets covered (uncovered %s and %s)"):format(
        uncoveredSingle, uncoveredPartial))

print("Anniversary Tailoring yield aliases, queued mastery review, and pending stock coverage passed")
