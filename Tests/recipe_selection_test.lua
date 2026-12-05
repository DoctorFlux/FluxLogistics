-- Native selection state changes immediately while expensive preview work
-- waits until the selected recipe has settled.
local function setup()
    local addon, flush, stock, events = dofile("Tests/ui_fixture.lua")("forever")
    local work, page = addon.UI, ProfessionsFrame.CraftingPage
    local catalog = addon.Catalog.Snapshot()
    catalog.recipesById[33].constraints = nil
    stock[300] = 8
    catalog.revision = catalog.revision + 1
    work.Refresh()
    flush()

    local function selectNative(id)
        page.SchematicForm.selectedID = id
        events["Professions.RecipeSelected"](page)
    end

    local planned, preview = {}, addon.Logistics.Preview
    addon.Logistics.Preview = function(args, ...)
        planned[#planned + 1] = args.recipeId
        return preview(args, ...)
    end
    return addon, work, page, flush, selectNative, planned, stock, events
end

local function useFrameClock()
    local now, timers = 0, {}
    C_Timer.After = function(delay, callback)
        timers[#timers + 1] = {at = now + (delay == 0 and 16 or delay * 1000), callback = callback}
    end
    return function(milliseconds)
        local untilTime = now + milliseconds
        while true do
            local nextTimer
            for index, timer in ipairs(timers) do
                if timer.at <= untilTime and (not nextTimer or timer.at < timers[nextTimer].at) then
                    nextTimer = index
                end
            end
            if not nextTimer then break end
            local timer = table.remove(timers, nextTimer)
            now = timer.at
            timer.callback()
        end
        now = untilTime
    end
end

do
    local _, work, _, flush, selectNative, planned = setup()
    assert(work.preview.rootRecipeId == 11)
    selectNative(33)
    assert(work.selectedRecipeId == 33 and work.preview == nil and work.context == nil and #planned == 0,
        "native selection must expose the new identity immediately and clear the stale plan")
    selectNative(11)
    selectNative(33)
    assert(work.selectedRecipeId == 33 and #planned == 0, "rapid native selection cannot run the planner inline")
    flush()
    assert(#planned == 1 and planned[1] == 33 and work.preview.rootRecipeId == 33,
        "rapid native selection must plan the latest choice once")

    selectNative(33)
    selectNative(33)
    flush()
    assert(#planned == 1 and work.preview.rootRecipeId == 33,
        "duplicate native selection while browsing cannot rebuild an unchanged draft")
end

do
    local addon, work, page, flush, selectNative, planned = setup()
    local catalog = addon.Catalog.Snapshot()
    catalog.recipesById[11].reagents = {{itemID = 110, quantity = 1}}
    catalog.revision = catalog.revision + 1
    work.Refresh()
    flush()
    local before = #planned
    local producer
    for _, card in ipairs(work.graph.cards) do
        if card:IsVisible() and card.entry and card.entry.node.itemID == 110 then producer = card; break end
    end
    assert(producer, "the Flowcraft fixture must expose its same-profession producer")
    local nativeRow = {GetData = function() return {recipeInfo = {recipeID = 33, learned = true}} end}
    page.RecipeList.ScrollBox = {FindElementDataByPredicate = function(_, predicate)
        return predicate(nativeRow) and nativeRow or nil
    end}
    local nativeSelects = 0
    function page:SelectRecipe(info)
        nativeSelects = nativeSelects + 1
        selectNative(info.recipeID)
    end
    producer:Fire("OnClick", "LeftButton")
    assert(not work.menu:IsShown() and nativeSelects == 1 and work.selectedRecipeId == 33 and work.preview == nil
        and #planned == before, "the synchronous Blizzard selection echo must not run planning")
    flush()
    assert(#planned == before + 1 and planned[#planned] == 33 and work.preview.rootRecipeId == 33,
        "Flowcraft browsing and its native echo must share one deferred plan")
end

do
    local addon, work, _, flush, selectNative, planned = setup()
    assert(work.preview.rootRecipeId == 11 and #addon.Queue.GetJobs() == 0)
    selectNative(33)
    work.queuePlan:Fire("OnClick")
    local job = assert(addon.Queue.GetJobs()[1], "Queue must refresh the newest selection at the time of the click")
    assert(job == work.job and job.rootRecipeId == 33 and #addon.Queue.GetJobs() == 1
        and #planned > 0 and planned[#planned] == 33, "the prior recipe cannot be queued by a fast click")
    for _, recipeID in ipairs(planned) do assert(recipeID == 33, "fast Queue planned an obsolete recipe") end
    flush()
    assert(work.job == job and #addon.Queue.GetJobs() == 1, "the deferred selection must not replace or submit the accepted job")

    selectNative(33)
    assert(work.selectedRecipeId == 33 and work.job == nil and job.status == "queued",
        "explicit native browsing of the same recipe must leave the accepted job intact while clearing its inspection")
    flush()
    assert(work.preview.rootRecipeId == 33 and addon.Queue.GetJob(job.id) == job)
end

do
    local addon, work, _, _, selectNative, _, stock, events = setup()
    local advance = useFrameClock()
    local revision = 1
    addon.InventoryAdapter.GetRevision = function() return "test-bags:" .. revision end
    local started, completed, preview = {}, {}, addon.Logistics.Preview
    addon.Logistics.Preview = function(args, ...)
        local pause = args.pauseSearch
        if not pause then return preview(args, ...) end
        started[#started + 1] = args.recipeId
        args.pauseSearch = nil
        local plan, context = preview(args, ...)
        args.pauseSearch = pause
        pause()
        pause()
        completed[#completed + 1] = args.recipeId
        return plan, context
    end

    selectNative(33)
    advance(16)
    local worker = assert(work.pendingDraft)
    assert(work.selectedRecipeId == 33 and work.status:GetText() == addon.L.calculatingPlan)
    stock[300], revision = 7, 2
    local function emitBagUpdate()
        addon:Emit("INVENTORY_CHANGED", addon.InventoryAdapter.GetStatus(), {regions = {bags = true}})
    end
    emitBagUpdate()
    advance(16)
    events.GET_ITEM_INFO_RECEIVED:Fire("OnEvent", "GET_ITEM_INFO_RECEIVED", 999999, true)
    emitBagUpdate()
    assert(work.pendingDraft == worker and worker.id == 33 and worker.worker and worker.refresh
        and #started == 1 and #completed == 0,
        "same-selection background notifications must let the cold search advance")
    advance(16)
    local displayed = assert(work.preview, "the first search must still publish during background activity")
    assert(#completed == 1 and displayed.rootRecipeId == 33 and work.context.inventory[300] == 8)

    for _ = 1, 20 do
        if #started == 2 then break end
        advance(16)
    end
    assert(#started == 2 and #completed == 1 and work.pendingDraft and work.preview == displayed
        and work.graph.root == displayed.tree and work.queuePlan.enabled,
        "the queued refresh keeps the graph visible while Queue can observe current stock")
    advance(48)
    assert(#completed == 2 and not work.pendingDraft and work.preview ~= displayed
        and work.preview.rootRecipeId == 33 and work.context.inventory[300] == 7 and work.queuePlan.enabled,
        "the one follow-up must settle with the updated bag snapshot")

    selectNative(11)
    advance(16)
    local obsolete = assert(work.pendingDraft)
    assert(obsolete.id == 11 and #started == 3)
    selectNative(33)
    advance(80)
    assert(#started == 4 and #completed == 3 and completed[3] == 33 and work.preview.rootRecipeId == 33
        and not work.pendingDraft, "explicit recipe selection must still retire the previous worker")
end

do
    local addon, work, _, _, selectNative = setup()
    local advance = useFrameClock()
    local asynchronous, synchronous, preview = 0, 0, addon.Logistics.Preview
    addon.Logistics.Preview = function(args, ...)
        if args.pauseSearch then
            asynchronous = asynchronous + 1
            args.pauseSearch()
            error("fixture interrupted the deferred search")
        end
        synchronous = synchronous + 1
        return preview(args, ...)
    end
    selectNative(33)
    advance(64)
    assert(asynchronous == 1 and synchronous == 1 and not work.pendingDraft and not work.recipeSelectionPending
        and work.preview.rootRecipeId == 33 and work.status:GetText() ~= addon.L.calculatingPlan,
        "a failed deferred search must retry once synchronously and leave the calculating state")
end

do
    local addon, work, _, _, selectNative = setup()
    local advance = useFrameClock()
    local preview = addon.Logistics.Preview
    local previousHandler, reported = geterrorhandler, false
    geterrorhandler = function() return function() reported = true end end
    addon.Logistics.Preview = function() error("fixture provider unavailable") end
    selectNative(33)
    advance(16)
    geterrorhandler = previousHandler
    assert(reported and not work.preview and not work.pendingDraft and work.status:GetText() == addon.L.previewFailed,
        "errors in both planning paths must leave the visible plan in a retryable state")
    addon.Logistics.Preview = preview
    selectNative(33)
    advance(16)
    assert(work.preview and work.preview.rootRecipeId == 33 and work.graph.root == work.preview.tree,
        "clicking the same native recipe after a failure must retry the preview")
end

for _, target in ipairs({"forever", "classic"}) do
    local addon, flush, stock = dofile("Tests/ui_fixture.lua")(target)
    local work = addon.UI
    stock[300] = 100
    work.Refresh()
    flush()
    local advance = useFrameClock()
    local calls, paints, recipePaints, snapshotReads = {}, 0, 0, 0
    local run, render, renderRecipes = addon.Logistics.Preview, work.graph.Render, work.RenderRecipes
    local snapshot = addon.Catalog.Snapshot
    addon.Logistics.Preview = function(args, ...)
        calls[#calls + 1] = args.quantity
        return run(args, ...)
    end
    addon.Catalog.Snapshot = function(...)
        snapshotReads = snapshotReads + 1
        return snapshot(...)
    end
    work.graph.Render = function(...)
        paints = paints + 1
        return render(...)
    end
    work.RenderRecipes = function(...)
        recipePaints = recipePaints + 1
        return renderRecipes(...)
    end

    work.quantityUp:Fire("OnClick", "LeftButton")
    advance(20)
    work.quantity:SetText("12")
    work.quantity:Fire("OnTextChanged", true)
    advance(20)
    work.quantityDown:Fire("OnClick", "LeftButton")
    work.quantity:Fire("OnEnterPressed")
    assert(#calls == 0 and paints == 0 and work.quantity:GetText() == "11", target .. " quantity work ran inline")
    advance(120)
    assert(#calls == 1 and calls[1] == 11 and paints == 1 and recipePaints == 0 and snapshotReads == 0,
        target .. " must plan and paint only the latest quantity without rebuilding unrelated UI")
    work.quantity:Fire("OnEnterPressed")
    assert(#calls == 1, target .. " Enter must reuse the preview for a settled quantity")

    work.quantityUp:Fire("OnClick", "LeftButton")
    work.queuePlan:Fire("OnClick")
    assert(work.job and work.job.goal.quantity == 12, target .. " Queue must use the pending edit")
    advance(200)
    assert(#addon.Queue.GetJobs() == 1 and work.job.goal.quantity == 12)
end

do
    local addon, flush, stock = dofile("Tests/ui_fixture.lua")("forever")
    local work = addon.UI
    stock[300] = 100
    work.Refresh()
    flush()
    local advance = useFrameClock()
    local previous, run = assert(work.preview), addon.Logistics.Preview
    addon.Logistics.Preview = function(args, ...)
        if args.pauseSearch then args.pauseSearch(); args.pauseSearch() end
        return run(args, ...)
    end
    work.quantityLast:Fire("OnClick", "LeftButton")
    advance(100)
    assert(work.pendingDraft and work.preview == previous and work.graph.root == previous.tree
        and work.queuePlan.enabled and work.status:GetText() == addon.L.calculatingPlan,
        "a yielding quantity preview keeps the old graph visible while Queue can use the current quantity")
    advance(64)
    assert(not work.pendingDraft and work.preview.goal.quantity == 11 and work.graph.root == work.preview.tree,
        "the graph switches directly to the completed quantity preview")
    work.quantityLast:Fire("OnClick", "LeftButton")
    advance(100)
    assert(work.pendingDraft and work.queuePlan.enabled)
    work.queuePlan:Fire("OnClick")
    assert(work.job and work.job.goal.quantity == 21, "the first Queue click uses the pending quantity")
    advance(200)
    assert(#addon.Queue.GetJobs() == 1, "the background preview cannot resubmit the order")
end

do
    local addon, work, _, flush, selectNative, _, stock = setup()
    selectNative(33)
    stock[300] = 0
    local quote, price = addon.MarketAdapter.QuoteItems, 5
    addon.MarketAdapter.QuoteItems = function(...)
        local quotes = quote(...)
        quotes[300] = price
        return quotes
    end
    work.saved.choices["33"] = {[300] = {source = "Buy"}}
    work.quantity:SetText("3")
    work.Refresh()
    flush()
    local old = work.preview
    assert(old.requirements[1].maxTotalPrice == 15 and work.queuePlan.enabled)
    price, stock[300] = 7, 1
    work.queuePlan:Fire("OnClick")
    local job = assert(work.job, "an older displayed auction estimate must not swallow the first Queue click")
    assert(job.planRevision ~= old.revision and job.rootRecipeId == 33 and job.goal.quantity == 3
        and job.requirements[1].quantity == 2 and job.requirements[1].maxTotalPrice == 14
        and job.reservations["300"] == 1 and job.goal.auctionOnly[300]
        and work.status:GetText() == addon.L.queueAccepted:format(job.id),
        "Queue uses current stock and prices and keeps the selected recipe, quantity, and source override")
    work.queuePlan:Fire("OnClick")
    assert(#addon.Queue.GetJobs() == 1, "a second click against the accepted view cannot duplicate the job")
end

do
    local addon, flush = dofile("Tests/ui_fixture.lua")("classic")
    local work = addon.UI
    flush()
    local quoted, painted = 0, 0
    local renderRecipes = work.RenderRecipes
    work.RenderRecipes = function(...)
        painted = painted + 1
        return renderRecipes(...)
    end
    addon.RecipeProfit.Quote = function(recipe)
        quoted = quoted + 1
        return {text = "fixture price " .. recipe.id}
    end
    work.classicProfit = nil
    work.RenderRecipes()
    flush()
    assert(quoted >= 2 and painted == 1, "visible quote updates should paint their own rows")
    for _, row in ipairs(work.recipeRows) do
        if row:IsVisible() then assert(row.value:GetText() == "fixture price " .. row.record.recipe.id) end
    end
end

do
    local oldLocale, oldItemInfo = GetLocale, GetItemInfoInstant
    local oldHead, oldChest, oldWrist = INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_WRIST
    local function checkCloth(target, locale, profession, cloth, head, chest, wrist, hoodLabel)
        GetLocale = function() return locale end
        INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_WRIST = head, chest, wrist
        local items = {
            [7048] = {"Azure Silk Hood", "INVTYPE_HEAD"},
            [2568] = {"Brown Linen Vest", "INVTYPE_CHEST"},
            [6238] = {"Brown Linen Robe", "INVTYPE_ROBE"},
            [4308] = {"Green Linen Bracers", "INVTYPE_WRIST"},
            [7050] = {"Silk Headband", "INVTYPE_HEAD", "Fixture Native Subsection"},
            [2996] = {"Bolt of Linen Cloth", ""},
        }
        GetItemInfoInstant = function(id)
            local item = items[id]
            if not item then return end
            if id == 2996 then return id, "Trade Goods", cloth, item[2], nil, 7, 0 end
            return id, "Armor", cloth, item[2], nil, 4, 1
        end
        local parent = #cloth .. ":" .. cloth
        local addon, flush = dofile("Tests/ui_fixture.lua")(target,
            {perProfession = {[tostring(profession)] = {category = parent}}}, function(context)
                context.Clients.CurrentProfessionID = function() return profession end
                context.Clients.ListProfessions = function()
                    return {{id = profession, skillLineID = 197, name = "Tailoring", rank = 300}}
                end
                local recipes = context.Catalog.Snapshot().recipesById
                for id, item in pairs(items) do
                    recipes[id] = {id = id, legacy = true, outputKind = "item", outputItemID = id,
                        name = item[1], yield = 1, learned = true, completeness = "complete",
                        characterKey = context.state.characterKey, professionId = profession, professionSkillLineID = 197,
                        reagents = {}, classicGroup = cloth, classicSubgroup = item[3], classicGroupOrder = 1}
                end
            end)
        local work = addon.UI
        local function painted()
            local headers, recipes = {}, {}
            for _, row in ipairs(work.classicVisible) do
                if row.header then headers[row.key] = row.name else recipes[row.recipe.id] = true end
            end
            return headers, recipes
        end
        local headers, recipes = painted()
        for id in pairs(items) do assert(recipes[id], "the saved native Cloth filter still includes every recipe") end
        assert(headers[parent] == cloth and headers[parent .. head] == hoodLabel
            and headers[parent .. chest] == chest and headers[parent .. wrist] == wrist,
            "native Cloth has localized subgroups for verified cloth armor slots")
        assert(headers[parent .. "Fixture Native Subsection"] == "Fixture Native Subsection"
            and select(2, addon.RecipeList.CategoryKeys(addon.Catalog.Get(2996))) == nil,
            "the original native subsection and material bolt grouping remain intact")
        work.saved.perProfession[tostring(profession)].category = parent .. chest
        work.Refresh(true)
        flush()
        local _, filtered = painted()
        assert(filtered[2568] and filtered[6238] and not filtered[7048] and not filtered[2996],
            "the equipment subgroup filter keeps vests and robes together")
    end

    checkCloth("era", "enUS", 12180, "Cloth", "Head", "Chest", "Wrist", "Hoods")
    checkCloth("anniversary", "frFR", 26790, "Tissu", "Tête", "Torse", "Poignets", "Tête")
    GetLocale, GetItemInfoInstant = oldLocale, oldItemInfo
    INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_WRIST = oldHead, oldChest, oldWrist
end

do
    local fixture = dofile("Tests/ui_fixture.lua")("classic")
    local catalog = fixture.Catalog.Snapshot()
    local reads = {}
    local function name(recipe)
        reads[recipe.id] = (reads[recipe.id] or 0) + 1
        return recipe.name
    end
    local metadata = {["33"] = {favorite = true, note = "Weekly material", group = "Cooldowns"}}
    catalog.recipesById[33].professionId = "5"
    local rows = fixture.RecipeList.Select(catalog, 5,
        {search = "MOONCLOTH weekly", filter = "favorites", group = "Cooldowns"}, metadata, name)
    assert(#rows == 1 and rows[1].recipe.id == 33 and rows[1].name == "Mooncloth",
        "filtering can match across the recipe name and note with a saved string profession ID")
    assert(reads[33] == 1 and reads[11] == nil, "only read the matched recipe's name once")
    rows = fixture.RecipeList.Select(catalog, 5, {search = "MATERIAL cooldowns"}, metadata, name)
    assert(#rows == 1 and rows[1].recipe.id == 33, "search can cross the note and group boundary")
end

print("Recipe selection and quantity coalesce without delaying exact queue intent")
