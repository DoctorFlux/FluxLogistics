local function loadModule(ns, name)
    assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns)
end

local function harness(target, configure)
    local setup = dofile("Tests/ui_fixture.lua")
    local frames, listeners = {}, {}
    local createFrame = CreateFrame
    CreateFrame = function(kind, name, parent, template)
        local frame = createFrame(kind, name, parent, template)
        frames[#frames + 1] = frame
        frame.RegisterEvent = function(self, event)
            listeners[event] = listeners[event] or {}
            listeners[event][#listeners[event] + 1] = self
        end
        return frame
    end
    hooksecurefunc = function(owner, key, hook)
        if type(owner) == "string" then owner, key, hook = _G, owner, key end
        local original = assert(owner[key])
        owner[key] = function(...)
            original(...)
            hook(...)
        end
    end
    local clock = {now = 10, recasts = 0}
    GetTime = function() return clock.now end
    UnitCastingInfo = function(unit)
        local cast = unit == "player" and clock.cast
        if cast then
            return cast.name, cast.name, nil, cast.startTimeMs, cast.endTimeMs, true, cast.guid, false, cast.spellID
        end
    end
    UnitChannelInfo, C_TradeSkillUI, C_Spell, CraftFrame, DoTradeSkill, GetTradeSkillSelectionIndex = nil, nil, nil, nil, nil, nil
    C_Texture = nil
    TradeSkillDetailScrollChildFrame, TradeSkillReagentLabel = nil, nil
    local ns, _, stock = setup(target, nil, function(fixture)
        if target == "forever" then
            local form = ProfessionsFrame.CraftingPage.SchematicForm
            local materials = form.Reagents
            form.left = 335
            form:SetWidth(355)
            materials.left = 350
            materials:SetSize(250, 140)
            materials:SetPoint("TOPLEFT", form, "TOPLEFT", 15, -140)
            materials.Label = materials:CreateFontString()
            materials.Label:SetText("Reagents")
            materials.Label:SetPoint("TOPLEFT")
        else
            local details = CreateFrame("Frame", nil, TradeSkillFrame)
            details.left = 38
            details:SetSize(295, 176)
            local heading = details:CreateFontString()
            heading.left = 46
            heading:SetText("Reagents")
            heading:SetWidth(heading:GetStringWidth())
            heading:SetPoint("TOPLEFT", details, "TOPLEFT", 8, -60)
            TradeSkillDetailScrollChildFrame, TradeSkillReagentLabel = details, heading
        end
        loadModule(fixture, "Locale")
        loadModule(fixture, "CraftBatch")
        fixture.NetworkInventory = {GetCurrentActor = function() return {key = fixture.state.characterKey} end}
        fixture.NetworkCrafting = {
            GetPriority = function() end,
            IsVisible = function() return true end,
            IsRecipeVisible = function() return false end,
        }
        fixture.Catalog.GetNativePrioritySelection = function() return 5, fixture.Catalog.Get(11) end
        fixture.Catalog.Refresh = function() end
        configure(fixture, clock)
        loadModule(fixture, "NetworkCraftControls")
    end)
    local function event(name, ...)
        for _, frame in ipairs(listeners[name] or {}) do frame:Fire("OnEvent", name, ...) end
    end
    local timers = {}
    C_Timer.After = function(delay, callback)
        timers[#timers + 1] = {at = clock.now + delay, callback = callback}
    end
    local function flush()
        for _ = 1, 100 do
            local nextTimer
            for i, timer in ipairs(timers) do
                if timer.at <= clock.now and (not nextTimer or timer.at < timers[nextTimer].at) then nextTimer = i end
            end
            if not nextTimer then return end
            table.remove(timers, nextTimer).callback()
        end
        error("Unexpected timer loop")
    end
    return ns, clock, event, flush, stock, frames
end

local function findNativeBar(frames, root)
    for _, frame in ipairs(frames) do
        if frame.caption and frame.eta and (not root or frame:GetParent():GetParent() == root) then return frame end
    end
end

local function startCast(clock, event, guid, seconds, spellID, name)
    clock.cast = {
        startTimeMs = clock.now * 1000, endTimeMs = (clock.now + seconds) * 1000,
        guid = guid, spellID = spellID, name = name,
    }
    event("UNIT_SPELLCAST_START", "player", guid, spellID)
end

do
    local native
    local ns, clock, _, _, _, frames = harness("forever", function(fixture)
        C_Texture = {GetAtlasInfo = function(name)
            if name == "ui-castingbar-filling-standard" or name == "ui-castingbar-pip" then return {} end
        end}
        fixture.CraftBatchNative = {GetActiveBatch = function() return native end}
    end)
    local ui = ns.UI
    local graph = ui.graph
    graph:Fit(true)
    local originalTop = ui.plan.points.TOPLEFT[2]
    local originalOutputY = graph.layout[1].y
    local originalReagentY = graph.layout[2].y
    local output, reagent = graph.cards[1], graph.cards[2]
    local normalOutputSource = output.source:GetText()
    local normalReagentSource = reagent.source:GetText()
    assert(normalOutputSource == ns.L.Make and normalReagentSource == ns.L.Make)
    assert(not graph.batchCard and not ns.CraftBatch.GetProgress())

    native = {total = 5, completed = 1, secondsPerCraft = 4, name = "Thread", professionID = 6, recipeId = 22,
        cast = {startTimeMs = 10000, endTimeMs = 14000}}
    clock.now = 12
    ns.CraftBatch.Refresh()
    local progress = assert(ns.CraftBatch.GetProgress())
    assert(progress.total == 5 and progress.completed == 1 and progress.value == 1.5
        and progress.remaining == 14 and progress.name == "Thread",
        "the live cast advances the whole batch and contributes its remaining time only once")
    assert(graph.batchCard == reagent and reagent.batchFill:IsVisible() and reagent.batchFill:GetParent() == reagent
        and reagent.source:IsShown() and reagent.source:GetText() == "0:14"
        and math.abs(reagent.batchFill:GetWidth() - (graph.layout[2].width - 2) * 1.5 / 5) < 0.001,
        "the running prerequisite shows a batch fill inside its own card and replaces the source label with the timer")
    assert(output.source:GetText() == normalOutputSource and (not output.batchFill or not output.batchFill:IsShown())
        and ui.plan.points.TOPLEFT[2] == originalTop and graph.layout[1].y == originalOutputY
        and graph.layout[2].y == originalReagentY,
        "tracking a prerequisite leaves the output card and material layout in place")
    local graphWidth = graph.frame:GetWidth()
    graph.frame:SetWidth(190)
    assert(graph.batchCard == reagent and reagent.source:IsShown() and reagent.source:GetText() == "0:14",
        "compact cards give the active timer room beside a long item name")
    graph.frame:SetWidth(graphWidth)
    graph:Zoom(0.12)
    assert(graph.batchCard == reagent and reagent.scale == graph.zoom and reagent.batchFill:IsVisible(),
        "the embedded fill scales with its card")
    graph:Fit(true)
    clock.now = 13
    graph.batchTicker:Fire("OnUpdate", 1)
    assert(reagent.source:GetText() == "0:13"
        and math.abs(reagent.batchFill:GetWidth() - (graph.layout[2].width - 2) * 1.75 / 5) < 0.001,
        "the embedded fill and timer advance without a new cast event")

    local form = ProfessionsFrame.CraftingPage.SchematicForm
    local reagentAnchor = form.Reagents.points.TOPLEFT
    ui.ShowNative()
    local nativeBar = assert(findNativeBar(frames))
    assert(nativeBar:IsVisible() and not reagent.batchFill:IsVisible()
        and nativeBar.maximum == 5 and nativeBar.value == 1.75,
        "switching to Native UI retains the same batch and count")
    local tint = reagent.batchFill.vertexColor
    assert(reagent.batchFill.atlas == "ui-castingbar-filling-standard"
        and reagent.batchFill.atlas == nativeBar.statusBarTexture and tint[4] == 1
        and table.concat(tint, ",", 1, 3) == table.concat(nativeBar.statusBarColor, ",")
        and reagent.batchSpark.atlas == "ui-castingbar-pip" and reagent.batchSpark.atlas == nativeBar.spark.atlas
        and reagent.batchSpark.blendMode == nativeBar.spark.blendMode,
        "the recipe card shares the full cast fill and spark with the standalone bar")
    local nativeHost = nativeBar:GetParent()
    local nativeAnchor = assert(nativeHost.points.TOPLEFT)
    assert(nativeHost:GetParent() == form and nativeAnchor[1] == form.Reagents and nativeAnchor[2] == "TOPLEFT"
        and nativeAnchor[3] > form.Reagents.Label:GetStringWidth() and nativeAnchor[4] == 0
        and nativeHost:GetWidth() <= form:GetRight() - form.Reagents:GetLeft() - nativeAnchor[3]
        and form.Reagents.points.TOPLEFT == reagentAnchor,
        "the native craft bar uses the reagents header without moving the materials")
    assert(nativeBar.caption.font[2] >= 12 and nativeBar.eta.font[2] >= 12,
        "the native bar keeps readable cast bar labels")
    form.Reagents:Hide()
    ns.NetworkCraftControls.RefreshNative()
    assert(not nativeBar:IsVisible(), "the native bar hides when the reagents header is unavailable")
    form.Reagents:Show()
    ns.NetworkCraftControls.RefreshNative()
    assert(nativeBar:IsVisible())
    ui.ShowWorkbench(true)
    assert(graph.batchCard == reagent and reagent.batchFill:IsVisible() and not nativeBar:IsVisible())

    native.timing = {finished = native.cast, gap = 0.5}
    native.cast, native.completed, clock.now = nil, 2, 14.25
    graph.batchTicker:Fire("OnUpdate", 1)
    local gapProgress = assert(ns.CraftBatch.GetProgress())
    assert(gapProgress.value > 1.9 and gapProgress.value < 2 and reagent.batchFill:IsVisible()
        and math.abs(reagent.batchFill:GetWidth() - (graph.layout[2].width - 2) * gapProgress.value / 5) < 0.001,
        "the card keeps filling while no craft is casting")

    native = nil
    ns.CraftBatch.Refresh()
    assert(not graph.batchCard and not reagent.batchFill:IsVisible() and not nativeBar:IsVisible()
        and reagent.source:GetText() == normalReagentSource and graph.layout[2].y == originalReagentY,
        "ending the batch clears the fill and restores the original source caption")
end

do
    local managed, native
    local ns = harness("forever", function(fixture)
        fixture.Execution.GetActiveBatch = function() return managed end
        fixture.CraftBatchNative = {GetActiveBatch = function() return native end}
    end)
    local graph = ns.UI.graph
    local job = {id = "queued-craft"}
    local root = {itemID = 100, recipeId = 11, source = "Make",
        crafts = {{taskId = "t1", recipeId = 11}}, children = {
            {itemID = 200, recipeId = 22, source = "Make", crafts = {{taskId = "t2", recipeId = 22}}},
            {itemID = 200, recipeId = 22, source = "Make", crafts = {{taskId = "t3", recipeId = 22}}},
        }}
    managed = {total = 3, completed = 1, secondsPerCraft = 4, name = "Thread", professionID = 6,
        job = job, task = {taskId = "t3", recipeId = 22, outputItemID = 200}}
    graph:Render(root, {}, {}, nil, "t3", job, nil, nil)
    assert(graph.batchCard == graph.cards[3] and graph.cards[3].source:GetText() == "0:08"
        and graph.cards[2].source:GetText() == ns.L.Make,
        "the exact queued task owns the fill when more than one node uses its recipe")
    graph:Render(root, {}, {}, nil, "t3", {id = "some-other-job"}, nil, nil)
    assert(not graph.batchCard and graph.cards[3].source:GetText() == ns.L.Make,
        "a matching task ID from another job does not receive progress")
    managed = nil
    native = {total = 3, completed = 1, secondsPerCraft = 4, name = "Thread", professionID = 6, recipeId = 22}
    ns.CraftBatch.Refresh()
    assert(not graph.batchCard, "an ambiguous native recipe ID does not pick a duplicate card")
end

do
    local ns, clock, event, flush, _, frames = harness("forever", function(fixture, time)
        C_TradeSkillUI = {
            GetRecipeInfo = function(id) return {recipeID = id, name = fixture.Catalog.Get(id).name} end,
            GetRemainingRecasts = function() return time.recasts end,
        }
        ProfessionsFrame.CraftingPage.CreateInternal = function(_, _, count) time.recasts = count - 1 end
        loadModule(fixture, "CraftBatchNative")
    end)
    ns.UI.ShowNative()
    event("TRADE_SKILL_SHOW")
    local page = ProfessionsFrame.CraftingPage
    page:CreateInternal(11, 3)
    local batch = assert(ns.CraftBatchNative.GetActiveBatch)
    assert(not batch(), "a native request alone cannot certify that a craft started")
    startCast(clock, event, "unrelated", 4, 22, "Thread")
    assert(not batch(), "a different cast cannot activate a trade skill batch")
    startCast(clock, event, "native-1", 4, 11, "Bolt of cloth")
    local current = assert(batch())
    assert(current.total == 3 and current.completed == 0 and current.secondsPerCraft == 4
        and ns.CraftBatch.GetProgress().recipeId == 11)
    assert(ns.CraftBatch.GetProgress().remaining == 13, "the first ETA includes the two expected recast gaps")
    clock.now = 14
    clock.cast = nil
    event("UNIT_SPELLCAST_STOP", "player", "native-1", 11)
    local endOfCast = ns.CraftBatch.GetProgress()
    assert(endOfCast.value > 0.88 and endOfCast.value < 1 and endOfCast.remaining == 9,
        "a STOP before SUCCEEDED keeps the fill at the end of the cast portion")
    event("UPDATE_TRADESKILL_CAST_STOPPED", false)
    flush()
    assert(batch(), "the native stop notification does not end a batch with queued recasts")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "native-1", 11)
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "native-1", 11)
    event("UNIT_SPELLCAST_SUCCEEDED", "party1", "other", 11)
    assert(batch().completed == 1, "duplicate and foreign success notifications do not advance the count")
    clock.now = 14.25
    local bar = assert(findNativeBar(frames))
    bar:Fire("OnUpdate", 0.25)
    assert(bar:IsVisible() and bar.value > endOfCast.value and bar.value < 1
        and ns.CraftBatch.GetProgress().remaining == 8.75,
        "the native fill and ETA advance between casts")
    clock.now = 14.75
    startCast(clock, event, "native-2", 4, 11, "Bolt of cloth")
    assert(batch().completed == 1 and batch().cast.startTimeMs == 14750
        and ns.CraftBatch.GetProgress().remaining == 8.75,
        "the next cast uses the measured gap for the remaining recast")
    clock.cast, clock.recasts = nil, 0
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "native-2", 11)
    flush()
    assert(not batch(), "an interrupted native batch clears after its last valid operation")
end

do
    local spellID, itemID = 445002, 123456
    local recipe = {id = spellID, recipeID = spellID, learned = true, professionId = 185,
        name = "Fixture Cooking", outputKind = "item", outputItemID = itemID, supportsQualities = false,
        supportsCraftingStats = true}
    local recorded, dispatch = {}, nil
    local oldProfessions, oldEnum = Professions, Enum
    local ns, clock, event, flush = harness("forever", function(fixture, time)
        fixture.enchantingTarget = "forever"
        Professions = {InLocalCraftingMode = function() return true end}
        Enum = {TradeskillRecipeType = {Item = 1}}
        local page = ProfessionsFrame.CraftingPage
        local form = page.SchematicForm
        form.GetRecipeInfo = function() return recipe end
        form.recipeSchematic = {recipeID = spellID, outputItemID = itemID, quantityMin = 2, quantityMax = 2}
        form.GetTransaction = function()
            return {GetRecipeID = function() return spellID end,
                IsRecipeType = function(_, kind) return kind == Enum.TradeskillRecipeType.Item end,
                HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() return nil end}
        end
        C_TradeSkillUI = {
            CraftRecipe = function(id, count)
                time.recasts = count - 1
                dispatch("TRADE_SKILL_CRAFT_BEGIN", id)
            end,
            GetRemainingRecasts = function() return time.recasts end,
        }
        page.CreateInternal = function(_, id, count) C_TradeSkillUI.CraftRecipe(id, count) end
        fixture.Catalog.GetNativePrioritySelection = function(owner)
            if owner == page then return recipe.professionId, recipe end
        end
        fixture.Catalog.RecordNativeCraftBatch = function(id, output, quantity, casts)
            recorded[#recorded + 1] = {recipeID = id, itemID = output, quantity = quantity, casts = casts}
        end
        loadModule(fixture, "CraftOutput")
        loadModule(fixture, "CraftBatchNative")
    end)
    dispatch = event
    ns.UI.ShowNative()
    event("TRADE_SKILL_SHOW")
    local page = ProfessionsFrame.CraftingPage
    local batch = ns.CraftBatchNative.GetActiveBatch
    local function result(operationID, extra)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {operationID = operationID, itemID = itemID,
            quantity = 2, multicraft = extra or 0, firstCraftReward = false, isEnchant = false, bonusCraft = false})
    end
    local function finish(guid)
        clock.now, clock.cast = clock.now + 1, nil
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
    end
    local function startPair(label, operationID)
        page:CreateInternal(spellID, 3)
        startCast(clock, event, label .. "-1", 1, spellID, recipe.name)
        result(operationID)
        finish(label .. "-1")
        startCast(clock, event, label .. "-2", 1, spellID, recipe.name)
        finish(label .. "-2")
        assert(batch() and batch().total == 3 and batch().completed == 2 and batch().outputLoot.count == 1)
    end
    local function stop(scrapping)
        event("UPDATE_TRADESKILL_CAST_STOPPED", scrapping)
        flush()
    end
    local function settle()
        clock.now = clock.now + 0.5
        flush()
    end

    startPair("forever-stopped-batch", 5501)
    clock.recasts = 1
    stop(false)
    assert(batch(), "queued Forever recasts keep the native batch active")
    clock.recasts = 0
    stop(true)
    assert(batch(), "scrapping does not settle a Forever crafting batch")
    stop(false)
    assert(not batch(), "a terminal Forever crafting stop clears the native batch")
    result(5502, 1)
    settle()
    local observed = recorded[1]
    assert(#recorded == 1 and observed.recipeID == spellID and observed.itemID == itemID
        and observed.casts == 2 and observed.quantity == 5,
        "stopping Forever Create All after two verified results preserves the actual five items from two casts")

    startPair("forever-stopped-missing-result", 5503)
    clock.recasts = 0
    stop(false)
    result(5502, 1)
    settle()
    assert(#recorded == 1, "a missing or replayed Forever packet cannot replace verified batch history")
    Professions, Enum = oldProfessions, oldEnum
end

do
    local ns, clock, event, _, _, frames = harness("classic", function(fixture)
        GetTradeSkillSelectionIndex = function() return 7 end
        fixture.Catalog.MatchLegacyLive = function(recipe, index) return recipe.id == 11 and index == 7 end
        fixture.Clients.ReadClassicTradeSkillAvailability = function(index) return index == 7 and 2 or nil end
        DoTradeSkill = function() end
        loadModule(fixture, "CraftBatchNative")
    end)
    local batch = assert(ns.CraftBatchNative.GetActiveBatch)
    ns.UI.ShowStock()
    DoTradeSkill(9, 2)
    startCast(clock, event, "unselected-index", 4, 179, "Bolt of cloth")
    assert(not batch(), "an unrelated legacy selection does not start a batch")
    clock.cast = nil
    DoTradeSkill(7, 2)
    startCast(clock, event, "legacy-1", 4, 179, "Bolt of cloth")
    assert(batch().total == 2 and ns.CraftBatch.GetProgress().recipeId == 11,
        "legacy Create All matches the active tradeskill cast and keeps its recipe ID when there is no spell link")
    local bar = assert(findNativeBar(frames, TradeSkillDetailScrollChildFrame))
    local legacyCard = CreateFrame("Frame", nil, ns.UI.graph.frame)
    ns.CraftBatch.PaintCardFill(legacyCard, {total = 2, value = 1}, 120)
    assert(legacyCard.batchFill.texture == bar.statusBarTexture
        and legacyCard.batchSpark.texture == bar.spark.texture and legacyCard.batchSpark:GetWidth() == bar.spark:GetWidth(),
        "clients without cast atlases use the same fallback art in both views")
    local host = bar:GetParent()
    local anchor = assert(host.points.LEFT)
    assert(bar:IsVisible() and host:GetParent() == TradeSkillDetailScrollChildFrame
        and anchor[1] == TradeSkillReagentLabel and anchor[2] == "RIGHT" and anchor[3] > 0
        and host:GetWidth() <= TradeSkillDetailScrollChildFrame:GetRight() - TradeSkillReagentLabel:GetRight() - anchor[3],
        "the legacy cast bar fits beside the reagents heading within the scroll pane")
    ns.UI.ShowNative()
    local themedProgress = assert(ns.UI.classicDetails.batchProgress)
    assert(themedProgress:IsVisible() and themedProgress:GetParent() == ns.UI.classicDetails
        and themedProgress.total == 2 and themedProgress.eta:GetText() == bar.eta:GetText(),
        "Native UI displays the same active batch inside the themed details pane")
    clock.now, clock.cast = 14, nil
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "legacy-1", 179)
    assert(batch().completed == 1)
    startCast(clock, event, "legacy-2", 4, 179, "Bolt of cloth")
    clock.now, clock.cast = 18, nil
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "legacy-2", 179)
    assert(not batch(), "the last legacy success clears the batch")
end

for _, target in ipairs({"era", "anniversary"}) do
    local spellID, itemID = 2963, 2996
    local fingerprint = "2996:1:1:2589x2"
    local recipe = {id = "legacy:fp:197:" .. fingerprint, legacy = true, learned = true,
        legacyFingerprint = fingerprint, completeness = "complete", professionId = 197,
        name = "Bolt of Linen Cloth", outputKind = "item", outputItemID = itemID, yield = 1, yieldMax = 1}
    local stored, observations = nil, 0
    local ns, clock, event, flush = harness(target, function(fixture)
        GetTradeSkillSelectionIndex = function() return 7 end
        DoTradeSkill = function() end
        TradeSkillFrame.selectedSkill = 7
        local simulatedCatalog = fixture.Catalog
        loadModule(fixture, "Catalog")
        stored = fixture.Catalog
        fixture.Catalog = simulatedCatalog
        fixture.state.catalogBuildStore = {}
        stored.Get = function(id) if id == recipe.id then return recipe end end
        simulatedCatalog.GetNativePrioritySelection = function(owner)
            if owner == TradeSkillFrame then return recipe.professionId, recipe end
        end
        simulatedCatalog.RecordNativeCraftBatch = function(...)
            observations = observations + 1
            return stored.RecordNativeCraftBatch(...)
        end
        fixture.Execution.ParseCreatedItem = function(message)
            if message == "Created linen bolt" then return itemID, 1 end
        end
        loadModule(fixture, "CraftBatchNative")
    end)
    local function cast(guid, spell, line)
        startCast(clock, event, guid, 1, spell, recipe.name)
        event("CHAT_MSG_LOOT", "Created linen bolt", "", "", "", "", "", 0, 0, "", 0, line, "")
        clock.now, clock.cast = clock.now + 1, nil
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spell)
    end
    local function receipt()
        clock.now = clock.now + 0.5
        flush()
        return stored.GetLastNativeCraftBatch(recipe.id, itemID)
    end
    ns.UI.ShowStock()
    DoTradeSkill(7, 2)
    cast("linen-linkless-1", spellID, 31501)
    cast("linen-linkless-2", spellID, 31502)
    event("TRADE_SKILL_CLOSE")
    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    event("TRADE_SKILL_SHOW")
    event("CHAT_MSG_LOOT", "Created linen bolt", "", "", "", "", "", 0, 0, "", 0, 31509, "")
    local verified = assert(receipt(), "closing after exact native successes retains their result")
    assert(observations == 1 and verified.quantity == 2 and verified.casts == 2
        and not stored.GetLastNativeCraftBatch("legacy:spell:" .. spellID, itemID))
    DoTradeSkill(7, 2)
    cast("linen-changed-spell-1", spellID, 31503)
    cast("linen-changed-spell-2", spellID + 1, 31504)
    assert(receipt() == verified and observations == 1, "a different cast spell cannot join the linkless batch")
    DoTradeSkill(7, 2)
    cast("linen-closed-1", spellID, 31505)
    event("TRADE_SKILL_CLOSE")
    cast("linen-closed-2", spellID, 31506)
    assert(receipt() == verified and observations == 1, "a closed native window clears pending linkless proof")
    ns.Execution.GetActiveBatch = function()
        return {total = 2, completed = 0, task = {recipeId = "legacy:spell:" .. spellID}}
    end
    DoTradeSkill(7, 2)
    cast("linen-owned-1", spellID, 31507)
    cast("linen-owned-2", spellID, 31508)
    assert(receipt() == verified and observations == 1,
        "an owned queue batch cannot publish a second observation under a linkless ID")
end

do
    local spellID, itemID = 17637, 13512
    local recipe = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, learned = true,
        professionId = 171, name = "Flask of Supreme Power", outputKind = "item", outputItemID = itemID, yield = 1}
    local originalBuild, originalSeasons, originalQuestLog = GetBuildInfo, C_Seasons, C_QuestLog
    local observations, singles = {}, {}
    local ns, clock, event, flush = harness("era", function(fixture)
        GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
        C_Seasons = {GetActiveSeason = function() return 2 end}
        C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 82090 end}
        GetTradeSkillSelectionIndex = function() return 7 end
        DoTradeSkill = function() end
        TradeSkillFrame.selectedSkill = 7
        loadModule(fixture, "CraftOutput")
        loadModule(fixture, "CraftOutputLegacy")
        recipe.outputProfile = fixture.CraftOutput.Resolve(recipe)
        fixture.Catalog.GetNativePrioritySelection = function(owner)
            if owner == TradeSkillFrame then return recipe.professionId, recipe end
        end
        fixture.Catalog.RecordNativeCraftBatch = function(id, product, quantity, casts)
            observations[#observations + 1] = {recipeID = id, itemID = product, quantity = quantity, casts = casts}
        end
        fixture.Catalog.RecordCraftOutput = function(id, product, actual, quantity)
            singles[#singles + 1] = {recipeID = id, itemID = product, resultID = actual, quantity = quantity}
        end
        fixture.Execution.ParseCreatedItem = function(message)
            return itemID, tonumber(message:match("^Created flasks: (%d+)$"))
        end
        loadModule(fixture, "CraftBatchNative")
    end)
    assert(recipe.outputProfile.outputMin == 2 and recipe.outputProfile.possibleOutputMax == 5)
    local lineID = 31700
    local function loot(quantity)
        lineID = lineID + 1
        event("CHAT_MSG_LOOT", ("Created flasks: %d"):format(quantity), "", "", "", "", "", 0, 0, "", 0, lineID, "")
    end
    local function stopBatch(label, quantities, late, close)
        DoTradeSkill(7, 4)
        for index, quantity in ipairs(quantities) do
            local guid = label .. "-" .. index
            startCast(clock, event, guid, 1, spellID, recipe.name)
            loot(quantity)
            clock.now, clock.cast = clock.now + 1, nil
            event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
        end
        local stopped = label .. "-stopped"
        startCast(clock, event, stopped, 1, spellID, recipe.name)
        assert(ns.CraftBatchNative.GetActiveBatch().completed == #quantities)
        clock.cast = nil
        event("UNIT_SPELLCAST_INTERRUPTED", "player", stopped, spellID)
        if close then event("TRADE_SKILL_CLOSE") end
        if late then loot(late) end
        clock.now = clock.now + 0.5
        flush()
        assert(not ns.CraftBatchNative.GetActiveBatch())
    end
    ns.UI.ShowStock()
    stopBatch("partial-range", {2, 5})
    local observed = assert(observations[1], "the interrupted batch retains the two verified successful casts")
    assert(#observations == 1 and observed.recipeID == recipe.id and observed.itemID == itemID
        and observed.quantity == 7 and observed.casts == 2)
    stopBatch("one-success", {5}, 2, true)
    local single = assert(singles[1], "the interrupted one-cast prefix retains its exact receipt")
    assert(single.recipeID == recipe.id and single.itemID == itemID and single.resultID == itemID and single.quantity == 5
        and #observations == 1, "an observed singleton preserves the previously recorded batch")
    stopBatch("late-interrupted-loot", {2, 2}, 2)
    stopBatch("late-interrupted-single", {2}, 2)
    assert(#observations == 1 and #singles == 1, "conflicting loot for the interrupted cast invalidates its observation")
    ns.Execution.GetActiveBatch = function()
        return {total = 4, completed = 0, task = {recipeId = recipe.id}}
    end
    stopBatch("managed-one-success", {5})
    assert(#observations == 1 and #singles == 1, "a queue-owned batch cannot publish a second observation")
    GetBuildInfo, C_Seasons, C_QuestLog = originalBuild, originalSeasons, originalQuestLog
end

do
    local spellID, normalItem, perfectItem = 107657, 76528, 76594
    local recipe = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, learned = true,
        professionId = 755, name = "Potent Tiger Opal", outputKind = "special"}
    local rareSpell, uncommonHood, rareHood = 125523, 82397, 90479
    local recorded, fixed, selection, foreign = {}, {}, 7, false
    local oldUnitGUID, oldGetBuildInfo = UnitGUID, GetBuildInfo
    local ns, clock, event, flush = harness("classic", function(fixture)
        GetBuildInfo = function() return "5.5.4", "70631", "", 50504 end
        GetTradeSkillSelectionIndex = function() return selection end
        DoTradeSkill = function() end
        UnitGUID = function(unit) if unit == "player" then return "batch-owner" end end
        TradeSkillFrame.selectedSkill = 7
        local fixtureCatalog = fixture.Catalog
        loadModule(fixture, "Catalog")
        local outputCatalog = fixture.Catalog
        fixture.Catalog = fixtureCatalog
        fixture.state.catalogBuildStore = {}
        fixtureCatalog.GetNativePrioritySelection = function(page)
            if not foreign and page == TradeSkillFrame then return recipe.professionId, recipe end
        end
        fixtureCatalog.RecordVariableCraftOutput = function(id, outputs, casts)
            if id == rareSpell then return outputCatalog.RecordVariableCraftOutput(id, outputs, casts) end
            recorded[#recorded + 1] = {recipeID = id, outputs = outputs, casts = casts}
        end
        fixtureCatalog.RecordNativeCraftBatch = function(id, itemID, quantity, casts)
            fixed[#fixed + 1] = {recipeID = id, itemID = itemID, quantity = quantity, casts = casts}
        end
        fixtureCatalog.GetLastVariableCraftOutput = outputCatalog.GetLastVariableCraftOutput
        fixture.Execution.ParseCreatedItem = function(message)
            local item, count = message:match("^You create item:(%d+)x(%d+)%.$")
            return tonumber(item), tonumber(count)
        end
        loadModule(fixture, "CraftOutputGems")
        loadModule(fixture, "CraftOutputLegacy")
        loadModule(fixture, "CraftBatchNative")
    end)
    ns.UI.ShowStock()
    local batch = ns.CraftBatchNative.GetActiveBatch
    local function start(guid)
        startCast(clock, event, guid, 1, spellID, recipe.name)
    end
    local function finish(guid)
        clock.now, clock.cast = clock.now + 1, nil
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
    end
    local function loot(line, item, sender, quantity)
        local message = ("You create item:%dx%d."):format(item, quantity or 1)
        event("CHAT_MSG_LOOT", message, "", "", "", "", "", 0, 0, "", 0, line, sender or "batch-owner")
    end
    local function settle()
        clock.now = clock.now + 0.5
        flush()
    end

    DoTradeSkill(7, 1)
    start("gem-single")
    loot(31001, normalItem)
    finish("gem-single")
    settle()
    assert(not batch() and #recorded == 0, "The batch observer leaves singleton results to the individual craft observer")

    DoTradeSkill(8, 2)
    start("gem-unselected")
    assert(not batch(), "Create All cannot bind to a different selected row")
    clock.cast = nil
    foreign = true
    DoTradeSkill(7, 2)
    start("gem-foreign")
    assert(not batch(), "A linked profession cannot open a personal gem batch")
    foreign, clock.cast = false, nil

    local exactID = recipe.id
    recipe.id = "legacy:item-cut"
    DoTradeSkill(7, 2)
    start("gem-unlinked-1")
    loot(31002, normalItem)
    finish("gem-unlinked-1")
    start("gem-unlinked-2")
    loot(31003, perfectItem)
    finish("gem-unlinked-2")
    settle()
    assert(#recorded == 0, "An unlinked row cannot record a native aggregate based on a later cast name")
    recipe.id = exactID

    DoTradeSkill(selection, 2)
    assert(not batch(), "Submission alone provides no cast GUID")
    start("gem-mixed-1")
    loot(31004, perfectItem, "other-player")
    loot(31005, normalItem)
    loot(31005, normalItem)
    finish("gem-mixed-1")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "gem-mixed-1", spellID)
    assert(batch().completed == 1 and #recorded == 0, "A replayed success does not count as a second craft")
    start("gem-mixed-2")
    finish("gem-mixed-2")
    assert(not batch() and #recorded == 0, "The final cast can settle before the second item arrives")
    loot(31004, perfectItem)
    loot(31004, perfectItem)
    settle()
    local result = assert(recorded[1])
    assert(#recorded == 1 and result.recipeID == spellID and result.casts == 2 and #result.outputs == 2
        and result.outputs[1].kind == "item" and result.outputs[1].id == normalItem and result.outputs[1].quantity == 1
        and result.outputs[2].kind == "item" and result.outputs[2].id == perfectItem and result.outputs[2].quantity == 1,
        "Create All records one aggregate from two exact successes and two unique personal result lines")

    DoTradeSkill(selection, 2)
    start("gem-conflict-1")
    loot(31006, normalItem)
    loot(31006, perfectItem)
    finish("gem-conflict-1")
    start("gem-conflict-2")
    loot(31007, perfectItem)
    finish("gem-conflict-2")
    settle()
    assert(#recorded == 1, "A conflicting packet cannot replace the verified aggregate")

    DoTradeSkill(selection, 2)
    start("gem-incomplete-1")
    loot(31008, normalItem)
    finish("gem-incomplete-1")
    start("gem-incomplete-2")
    loot(31004, perfectItem)
    finish("gem-incomplete-2")
    settle()
    assert(#recorded == 1, "Two successful casts with an old or missing result cannot replace the receipt")

    DoTradeSkill(selection, 2)
    start("gem-interrupted-1")
    loot(31009, normalItem)
    finish("gem-interrupted-1")
    start("gem-interrupted-2")
    loot(31010, perfectItem)
    clock.cast = nil
    event("UNIT_SPELLCAST_INTERRUPTED", "player", "gem-interrupted-2", spellID)
    settle()
    assert(not batch() and #recorded == 1, "A matching item packet cannot substitute for an interrupted cast")

    DoTradeSkill(selection, 2)
    start("gem-closing-1")
    loot(31011, normalItem)
    finish("gem-closing-1")
    start("gem-closing-2")
    finish("gem-closing-2")
    event("TRADE_SKILL_CLOSE")
    loot(31012, perfectItem)
    settle()
    assert(#recorded == 1 and recorded[1] == result, "Closing before receipt settlement preserves the last verified batch")

    spellID = rareSpell
    recipe = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, learned = true,
        professionId = 197, name = "Windwool Hood", outputKind = "special"}
    local catalog = ns.Catalog
    catalog.RecordVariableCraftOutput(rareSpell, {{kind = "item", id = rareHood, quantity = 1}})
    assert(catalog.GetLastVariableCraftOutput(rareSpell).outputs[1].id == rareHood
        and not catalog.GetLastVariableCraftOutput(rareSpell, true))
    event("TRADE_SKILL_SHOW")
    DoTradeSkill(selection, 2)
    start("windwool-uncommon")
    loot(31013, uncommonHood)
    finish("windwool-uncommon")
    assert(batch().completed == 1 and not catalog.GetLastVariableCraftOutput(rareSpell, true))
    start("windwool-rare")
    finish("windwool-rare")
    loot(31014, rareHood)
    settle()
    local gearBatch = assert(catalog.GetLastVariableCraftOutput(rareSpell, true))
    assert(gearBatch.casts == 2 and #gearBatch.outputs == 2
        and gearBatch.outputs[1].id == uncommonHood and gearBatch.outputs[1].quantity == 1
        and gearBatch.outputs[2].id == rareHood and gearBatch.outputs[2].quantity == 1,
        "Native Create All saves both exact Windwool Hood qualities as a two-cast receipt")
    local singleHood = assert(catalog.GetLastVariableCraftOutput(rareSpell))
    assert(not singleHood.casts and #singleHood.outputs == 1 and singleHood.outputs[1].id == rareHood,
        "The rare-gear batch does not replace the previous single-cast receipt")

    spellID = 17635
    local flask = 13512
    recipe = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, learned = true,
        professionId = 171, name = "Flask of Supreme Power", outputKind = "item", outputItemID = flask,
        yield = 2, yieldMax = 5, outputProfile = {baseOutputMin = 1, outputMin = 2, possibleOutputMax = 5}}
    local function fixedPair(label, first, second)
        DoTradeSkill(selection, 2)
        start(label .. "-1")
        first()
        finish(label .. "-1")
        start(label .. "-2")
        finish(label .. "-2")
        second()
        settle()
    end
    fixedPair("flask-observed", function()
        loot(31101, flask, "other-player", 5)
        loot(31101, flask, nil, 2)
        loot(31101, flask, nil, 2)
    end, function() loot(31102, flask, nil, 5) end)
    local flasks = assert(fixed[1])
    assert(#fixed == 1 and flasks.recipeID == recipe.id and flasks.itemID == flask and flasks.quantity == 7
        and flasks.casts == 2, "Create All records the adjusted 2–5 minimum/cap and real personal 2+5 yield")
    fixedPair("flask-merged", function() end, function() loot(31103, flask, nil, 5) end)
    fixedPair("flask-pre-mastery", function() loot(31104, flask, nil, 1) end,
        function() loot(31105, flask, nil, 5) end)
    fixedPair("flask-conflict", function()
        loot(31106, flask, nil, 5)
        loot(31106, flask, nil, 4)
    end, function() loot(31107, flask, nil, 5) end)
    loot(31108, flask, nil, 5)
    fixedPair("flask-replayed", function() loot(31108, flask, nil, 5) end,
        function() loot(31109, flask, nil, 5) end)
    assert(#fixed == 1, "no receipt merges two casts, accepts the obsolete base, or replaces verified output on replay")
    recipe.outputProfile.possibleOutputMax = nil
    fixedPair("flask-proc-unknown", function() loot(31110, flask, nil, 8) end,
        function() loot(31111, flask, nil, 3) end)
    assert(#fixed == 2 and fixed[2].quantity == 11, "a higher result is accepted only with individual proof when no cap is known")
    ns.Execution.GetActiveBatch = function()
        return {total = 2, completed = 0, task = {recipeId = recipe.id}}
    end
    fixedPair("flask-owned-by-queue", function()
        assert(batch(), "queue ownership leaves the native timer usable")
        loot(31112, flask, nil, 2)
    end, function() loot(31113, flask, nil, 2) end)
    assert(#fixed == 2, "FlowCraft already owns an exact legacy queue batch")
    UnitGUID, GetBuildInfo = oldUnitGUID, oldGetBuildInfo
end

do
    local spellID, normalItem, perfectItem = 107657, 76528, 76594
    local recipe = {id = spellID, recipeID = spellID, learned = true, professionId = 755,
        name = "Potent Tiger Opal", outputKind = "special"}
    local recorded, fixed, levelQualityBatches, mixedRankBatches, dispatch, api
    local beginDuringCall, useAPI, localCraft, recraft, orderID, actualCount, handoff = true, true, true, false
    local submittedReagents, submittedRecipeLevel, transactionSchematic, concentrate
    local oldProfessions, oldEnum, oldTooltip = Professions, Enum, C_TooltipInfo
    local _, clock, event, flush = harness("retail", function(fixture)
        recorded, fixed, levelQualityBatches, mixedRankBatches = {}, {}, {}, {}
        Enum = {TradeskillRecipeType = {Item = 1}, TooltipDataType = {Item = 0},
            TradeskillSlotDataType = {Reagent = 0, ModifiedReagent = 1}}
        Professions = {InLocalCraftingMode = function() return localCraft end}
        local page = ProfessionsFrame.CraftingPage
        local form = page.SchematicForm
        form.GetRecipeInfo = function() return recipe end
        form.GetTransaction = function()
            return {GetRecipeID = function() return spellID end,
                IsRecipeType = function(_, kind) return kind == Enum.TradeskillRecipeType.Item end,
                HasRecraftAllocation = function() return recraft end,
                GetRecipeSchematic = function() return transactionSchematic or form.recipeSchematic end,
                GetAllocationItemGUID = function() return nil end,
                HasMetAllRequirements = function() return true end, CreateReagentInfoTbl = function() return {} end,
                CreateCraftingReagentInfoTbl = function() return submittedReagents or {} end,
                IsApplyingConcentration = function() return concentrate == true end}
        end
        api = {CraftRecipe = function(id)
            if beginDuringCall then dispatch("TRADE_SKILL_CRAFT_BEGIN", id) end
        end}
        C_TradeSkillUI = api
        page.CreateInternal = function(_, id, count, level)
            if useAPI then
                api.CraftRecipe(id, actualCount or count, submittedReagents, submittedRecipeLevel or level, orderID, concentrate)
            end
            handoff = nil
        end
        fixture.Execution.GetNativeCraftRecipe = function() return handoff end
        fixture.Catalog.GetNativePrioritySelection = function(owner)
            if owner == page then return 755, recipe end
        end
        local inventory = {}
        loadModule(inventory, "AdaptersInventory")
        fixture.InventoryAdapter.CraftVariantKey = inventory.InventoryAdapter.CraftVariantKey
        fixture.Catalog.RecordVariableCraftOutput = function(id, outputs, casts)
            recorded[#recorded + 1] = {recipeID = id, outputs = outputs, casts = casts}
        end
        fixture.Catalog.RecordNativeCraftBatch = function(id, itemID, quantity, casts, outputs, level, variantKey, rank)
            fixed[#fixed + 1] = {recipeID = id, itemID = itemID, quantity = quantity, casts = casts,
                outputs = outputs, recipeLevel = level, outputVariantKey = variantKey, craftingQuality = rank}
        end
        fixture.Catalog.RecordNativeLeveledQualityBatch = function(id, level, casts, outputs)
            levelQualityBatches[#levelQualityBatches + 1] = {recipeID = id, recipeLevel = level, casts = casts, outputs = outputs}
        end
        fixture.Catalog.RecordNativeRankedBatch = function(id, casts, outputs)
            mixedRankBatches[#mixedRankBatches + 1] = {recipeID = id, casts = casts, outputs = outputs}
        end
        loadModule(fixture, "CraftOutputGems")
        loadModule(fixture, "CraftOutputModern")
        loadModule(fixture, "CraftBatchNative")
    end)
    dispatch = event
    local page = ProfessionsFrame.CraftingPage
    local function operation(id, item, quantity, firstCraft, extra, rank, linkItem, link)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {operationID = id, itemID = item, quantity = quantity or 1,
            firstCraftReward = firstCraft or false, isEnchant = false, bonusCraft = false, multicraft = extra or 0,
            craftingQuality = rank, hyperlink = link or ("|Hitem:%d|h[Stock product]|h"):format(linkItem or item)})
    end
    local function start(guid)
        startCast(clock, event, guid, 1, spellID, recipe.name)
    end
    local function finish(guid)
        clock.now, clock.cast = clock.now + 1, nil
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
    end
    local function settle()
        clock.now = clock.now + 0.5
        flush()
    end
    local function createPair(label, first, second, between, level)
        page:CreateInternal(spellID, 2, level)
        if between then between() end
        start(label .. "-1")
        first()
        finish(label .. "-1")
        event("UNIT_SPELLCAST_SUCCEEDED", "player", label .. "-1", spellID)
        start(label .. "-2")
        finish(label .. "-2")
        second()
        settle()
    end

    createPair("modern-gem-mixed", function()
        operation(1000, normalItem, 1, true)
        operation(1000, normalItem)
        operation(1000, normalItem)
    end, function() operation(1001, perfectItem) end)
    local mixed = assert(recorded[1])
    assert(#recorded == 1 and mixed.recipeID == spellID and mixed.casts == 2 and #mixed.outputs == 2
        and mixed.outputs[1].id == normalItem and mixed.outputs[1].quantity == 1
        and mixed.outputs[2].id == perfectItem and mixed.outputs[2].quantity == 1,
        "Retail Create All counts distinct typed operations from confirmed casts, including a final late result")
    beginDuringCall = false
    createPair("modern-gem-identical", function() operation(1002, normalItem) end,
        function() operation(1003, normalItem) end, function() event("TRADE_SKILL_CRAFT_BEGIN", spellID) end)
    local identical = assert(recorded[2])
    assert(identical.casts == 2 and #identical.outputs == 1 and identical.outputs[1].id == normalItem
        and identical.outputs[1].quantity == 2, "Two one-unit operations can aggregate the same result item")

    createPair("modern-gem-no-begin", function() operation(1004, normalItem) end, function() operation(1005, perfectItem) end)
    assert(#recorded == 2, "Typed results alone cannot authorize an exact native batch")
    beginDuringCall = true
    createPair("modern-gem-overcount", function() operation(1006, normalItem, 2) end, function() end)
    assert(#recorded == 2, "A merged packet does not prove one operation for each observed cast")
    createPair("modern-gem-conflict", function()
        operation(1007, normalItem)
        operation(1007, perfectItem)
    end, function() operation(1008, perfectItem) end)
    assert(#recorded == 2, "A conflicting item for the same operation invalidates the batch witness")
    createPair("modern-gem-replay", function() operation(1000, normalItem) end, function() operation(1009, perfectItem) end)
    assert(#recorded == 2, "A replayed operation cannot complete a later batch")
    operation(1024, perfectItem)
    createPair("modern-gem-untracked-replay", function() operation(1025, normalItem) end, function() operation(1024, perfectItem) end)
    assert(#recorded == 2, "A previous operation outside the observed batch cannot count toward it")
    createPair("modern-gem-unknown", function() operation(1010, normalItem) end, function() operation(1011, 76595) end)
    assert(#recorded == 2, "A noncandidate gem does not complete this exact recipe")
    createPair("modern-gem-competing", function()
        operation(1012, normalItem)
        api.CraftRecipe(spellID, 1)
    end, function() operation(1013, perfectItem) end)
    assert(#recorded == 2, "A competing low-level submission invalidates this receipt even for the same spell")
    useAPI = false
    createPair("modern-gem-page-only", function() operation(1014, normalItem) end,
        function() operation(1015, perfectItem) end, function() event("TRADE_SKILL_CRAFT_BEGIN", spellID) end)
    assert(#recorded == 2, "A page click without an actual matching CraftRecipe cannot claim the casts")
    useAPI, orderID = true, "order-1"
    createPair("modern-gem-order", function() operation(1016, normalItem) end, function() operation(1017, perfectItem) end)
    orderID, recraft = nil, true
    createPair("modern-gem-recraft", function() operation(1018, normalItem) end, function() operation(1019, perfectItem) end)
    recraft, localCraft = false, false
    createPair("modern-gem-foreign", function() operation(1020, normalItem) end, function() operation(1021, perfectItem) end)
    localCraft, actualCount = true, 3
    createPair("modern-gem-count-mismatch", function() operation(1022, normalItem) end, function() operation(1023, perfectItem) end)
    assert(#recorded == 2, "Orders, recrafts, foreign selections, and a different native count cannot replace the verified receipt")

    spellID = 445002
    local bolts = 123456
    recipe = {id = spellID, recipeID = spellID, learned = true, professionId = 755,
        name = "Fixture Bolts", outputKind = "item", outputItemID = bolts, supportsQualities = false,
        supportsCraftingStats = true}
    page.SchematicForm.recipeSchematic = {recipeID = spellID, outputItemID = bolts, quantityMin = 2, quantityMax = 2}
    actualCount = nil
    createPair("modern-bolts", function()
        operation(1101, bolts, 2, true, 3)
        operation(1101, 219150, 1)
        operation(1101, bolts, 2, false, 3)
        operation(1101, bolts, 2, false, 3)
    end, function()
        operation(1102, bolts, 2)
        operation(1102, 219150, 1)
    end)
    local typed = assert(fixed[1])
    assert(#fixed == 1 and typed.recipeID == spellID and typed.itemID == bolts and typed.quantity == 7
        and typed.casts == 2 and not typed.outputs,
        "a typed 2+3 Multicraft result and a late two-unit result form a seven-unit batch even with byproducts")
    createPair("modern-bolts-merged", function() operation(1103, bolts, 4) end, function() end)
    createPair("modern-bolts-late-first", function() end, function()
        operation(1104, bolts, 2)
        operation(1105, bolts, 2)
    end)
    createPair("modern-bolts-extra-operation", function()
        operation(1106, bolts, 2)
        operation(1107, bolts, 2)
    end, function() operation(1108, bolts, 2) end)
    recipe.supportsQualities = true
    createPair("modern-bolts-quality", function() operation(1109, bolts, 2) end,
        function() operation(1110, bolts, 2) end)
    assert(#fixed == 1, "merged, ambiguous, and quality-variant results never replace a stable stock item receipt")
    recipe.supportsQualities = false
    handoff = {recipeID = spellID}
    createPair("modern-bolts-existing-handoff", function() operation(1111, bolts, 2) end,
        function() operation(1112, bolts, 2) end)
    assert(#fixed == 1, "ownership at the CraftRecipe hook survives the page consuming a queue handoff")
    createPair("modern-bolts-supplement-only", function() operation(1113, 219150, 1) end,
        function() operation(1114, bolts, 2) end)
    createPair("modern-bolts-supplement-replay", function() operation(1113, bolts, 2) end,
        function() operation(1115, bolts, 2) end)
    assert(#fixed == 1, "a supplemental operation alone cannot establish output or be replayed as a later primary")

    local qualityOne, qualityTwo = 123458, 123457
    recipe.supportsQualities, recipe.qualityIDs = true, {701, 902}
    recipe.qualityItemIDs = {qualityTwo, qualityOne}
    submittedReagents = {{reagent = {itemID = 123400}, dataSlotIndex = 5, quantity = 1}}
    local tierReads, complete = 0, true
    api.GetRecipeOutputItemData = function(id, rows, allocation, qualityID)
        assert(id == spellID and rows == submittedReagents and allocation == nil,
            "variant proof queries the exact submitted allocation and omits the recraft target")
        tierReads = tierReads + 1
        local itemID = qualityID == 701 and qualityOne or qualityID == 902 and complete and qualityTwo
        if itemID then return {itemID = itemID, hyperlink = ("|Hitem:%d|h[Proof]|h"):format(itemID)} end
    end
    createPair("modern-quality-verified", function()
        operation(1201, qualityOne, 2, true, 5, 1)
        operation(1201, qualityOne, 2, false, 3, 1)
        operation(1201, qualityOne, 2, false, 3, 1)
    end, function() operation(1202, qualityTwo, 2) end)
    local qualities = assert(fixed[2])
    assert(#fixed == 2 and tierReads == 2 and qualities.recipeID == spellID and qualities.itemID == bolts
        and qualities.quantity == 7 and qualities.casts == 2 and #qualities.outputs == 2,
        "the receipt separates canonical recipe identity from the observed variant totals")
    assert(qualities.outputs[1].kind == "item" and qualities.outputs[1].id == qualityTwo
        and qualities.outputs[1].quantity == 2 and qualities.outputs[1].craftingQuality == 2
        and qualities.outputs[2].id == qualityOne and qualities.outputs[2].quantity == 5
        and qualities.outputs[2].craftingQuality == 1,
        "item-ID sorting is independent from rank, and the override supplies a missing event rank")
    createPair("modern-quality-conflict", function() operation(1203, qualityOne, 2, false, 0, 2) end,
        function() operation(1204, qualityTwo, 2, false, 0, 2) end)
    createPair("modern-quality-link-mismatch", function() operation(1205, qualityOne, 2, false, 0, 1, qualityTwo) end,
        function() operation(1206, qualityTwo, 2) end)
    createPair("modern-quality-unlisted", function() operation(1207, bolts, 2, false, 0, 1) end,
        function() operation(1208, qualityTwo, 2) end)
    complete = false
    createPair("modern-quality-unresolved", function() operation(1209, qualityOne, 2) end,
        function() operation(1210, qualityTwo, 2) end)
    complete = true
    recipe.qualityItemIDs[2] = qualityTwo
    createPair("modern-quality-repeated-base", function() operation(1211, qualityOne, 2) end,
        function() operation(1212, qualityTwo, 2) end)
    recipe.qualityItemIDs[2] = qualityOne
    handoff = {recipeID = spellID}
    createPair("modern-quality-owned-by-queue", function() operation(1213, qualityOne, 2) end,
        function() operation(1214, qualityTwo, 2) end)
    assert(#fixed == 2, "wrong rank, hyperlink, variant, incomplete mapping and queue ownership leave the prior batch")

    local gear = 123460
    local gearOne = ("|Hitem:%d:101|h[Gear I]|h"):format(gear)
    local gearTwo = ("|Hitem:%d:102|h[Gear II]|h"):format(gear)
    local gearTwoModified = ("|Hitem:%d:102:5|h[Gear with optional reagent]|h"):format(gear)
    local uncachedGear = ("|Hitem:%d:102:7|h[Uncached gear]|h"):format(gear)
    recipe.outputItemID, recipe.qualityItemIDs, recipe.hasSingleItemOutput = gear, {gear}, true
    page.SchematicForm.recipeSchematic = {recipeID = spellID, outputItemID = gear, quantityMin = 1, quantityMax = 1}
    local repeatedLink, conflictingPreview
    api.GetRecipeOutputItemData = function(id, rows, allocation, qualityID)
        assert(id == spellID and rows == submittedReagents and allocation == nil)
        local link = (qualityID == 701 or repeatedLink) and gearOne or gearTwo
        return {itemID = gear, hyperlink = link}
    end
    api.GetItemCraftedQualityByItemInfo = function(link)
        if link == gearOne then return 1 end
        if link == gearTwo or link == gearTwoModified then return conflictingPreview and 1 or 2 end
    end
    createPair("modern-gear-mixed", function()
        operation(1215, gear, 1, false, 0, 2, nil, gearTwo)
        operation(1215, gear, 1, false, 0, nil, nil, gearTwo)
    end, function() operation(1216, gear, 1, false, 0, nil, nil, gearOne) end)
    local gearBatch = assert(fixed[3])
    assert(gearBatch.itemID == gear and gearBatch.quantity == 2 and gearBatch.casts == 2 and #gearBatch.outputs == 2
        and gearBatch.outputs[1].id == gear and gearBatch.outputs[1].quantity == 1
        and gearBatch.outputs[1].craftingQuality == 1 and gearBatch.outputs[2].id == gear
        and gearBatch.outputs[2].quantity == 1 and gearBatch.outputs[2].craftingQuality == 2,
        "two qualities with one item ID have independent, rank-sorted totals")

    recipe.qualityItemIDs = nil
    createPair("modern-gear-same-rank", function()
        operation(1217, gear, 1, false, 0, nil, nil, gearTwoModified)
    end, function() operation(1218, gear, 1, false, 0, 2, nil, uncachedGear) end)
    local oneRank = assert(fixed[4])
    assert(oneRank.quantity == 2 and #oneRank.outputs == 1 and oneRank.outputs[1].id == gear
        and oneRank.outputs[1].quantity == 2 and oneRank.outputs[1].craftingQuality == 2,
        "a native decoded link and an otherwise uncached typed result can confirm the same verified rank")

    createPair("modern-gear-disagrees", function() operation(1219, gear, 1, false, 0, 2, nil, gearOne) end,
        function() operation(1220, gear, 1, false, 0, 2, nil, gearTwo) end)
    createPair("modern-gear-unverified", function() operation(1221, gear, 1, false, 0, nil, nil, uncachedGear) end,
        function() operation(1222, gear, 1, false, 0, 2, nil, gearTwo) end)
    createPair("modern-gear-replayed-rank", function()
        operation(1223, gear, 1, false, 0, 1, nil, gearOne)
        operation(1223, gear, 1, false, 0, 2, nil, gearTwo)
    end, function() operation(1224, gear, 1, false, 0, 2, nil, gearTwo) end)
    repeatedLink = true
    createPair("modern-gear-ambiguous-overrides", function() operation(1225, gear, 1, false, 0, 1, nil, gearOne) end,
        function() operation(1226, gear, 1, false, 0, 2, nil, gearTwo) end)
    repeatedLink, conflictingPreview = false, true
    createPair("modern-gear-contradictory-preview", function() operation(1227, gear, 1, false, 0, 1, nil, gearOne) end,
        function() operation(1228, gear, 1, false, 0, 2, nil, gearTwo) end)
    conflictingPreview = false
    handoff = {recipeID = spellID}
    createPair("modern-gear-owned-by-queue", function() operation(1229, gear, 1, false, 0, 1, nil, gearOne) end,
        function() operation(1230, gear, 1, false, 0, 2, nil, gearTwo) end)
    assert(#fixed == 4 and fixed[4] == oneRank,
        "same-ID receipts require a proven rank on every cast and exclude conflicting, replayed and managed batches")

    local gearLevelTwo = 123461
    local form = page.SchematicForm
    local selectedLevel = 1
    local schematicAt = {
        {recipeID = spellID, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
            outputItemID = gear, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {}},
        {recipeID = spellID, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
            outputItemID = gearLevelTwo, quantityMin = 3, quantityMax = 3, reagentSlotSchematics = {}},
    }
    local function levelKey(itemID, level)
        return ("item:%d::::::::::::1:%d"):format(itemID, 6600 + level)
    end
    local function levelLink(itemID, level)
        return "|H" .. levelKey(itemID, level) .. "|h[Proof]|h"
    end
    recipe.supportsQualities, recipe.qualityIDs, recipe.unlockedRecipeLevel = false, nil, 2
    form.GetCurrentRecipeLevel = function() return selectedLevel end
    api.GetRecipeSchematic = function(id, isRecraft, level)
        assert(id == spellID and isRecraft == false and level == selectedLevel,
            "read the exact native level instead of Blizzard's default schematic")
        return schematicAt[level]
    end
    C_TooltipInfo = {GetRecipeResultItem = function(id, _, qualityID, level)
        assert(id == spellID and qualityID == nil and level == selectedLevel)
        local itemID = schematicAt[level].outputItemID
        return {id = itemID, type = Enum.TooltipDataType.Item, hyperlink = levelLink(itemID, level)}
    end}
    local defaultOperationQueries = 0
    api.GetCraftingOperationInfo = function()
        defaultOperationQueries = defaultOperationQueries + 1
    end
    local function selectLevel(level)
        selectedLevel, form.recipeSchematic = level, schematicAt[level]
        recipe.outputItemID = form.recipeSchematic.outputItemID
    end
    local function leveledPair(label, operationID, level, itemID, units, rank)
        local hyperlink = levelLink(itemID, selectedLevel)
        createPair(label, function() operation(operationID, itemID, units, false, 0, rank, nil, hyperlink) end,
            function() operation(operationID + 1, itemID, units, false, 0, rank, nil, hyperlink) end, nil, level)
    end
    selectLevel(1)
    leveledPair("modern-level-one", 1231, 1, gear, 1)
    local levelOne = assert(fixed[5])
    assert(levelOne.recipeID == spellID and levelOne.itemID == gear and levelOne.recipeLevel == 1
        and levelOne.casts == 2 and levelOne.quantity == 2 and not levelOne.outputs
        and levelOne.outputVariantKey == levelKey(gear, 1))
    selectLevel(2)
    leveledPair("modern-level-two", 1233, 2, gearLevelTwo, 3)
    local levelTwo = assert(fixed[6])
    assert(levelTwo.recipeID == spellID and levelTwo.itemID == gearLevelTwo and levelTwo.recipeLevel == 2
        and levelTwo.casts == 2 and levelTwo.quantity == 6 and not levelTwo.outputs
        and levelTwo.outputVariantKey == levelKey(gearLevelTwo, 2),
        "actual level-two item and yield use the exact verified link")

    submittedRecipeLevel = 1
    leveledPair("modern-level-wrong-native-argument", 1235, 2, gearLevelTwo, 3)
    submittedRecipeLevel = nil
    leveledPair("modern-level-wrong-selection", 1237, 1, gearLevelTwo, 3)
    leveledPair("modern-level-wrong-quantity", 1239, 2, gearLevelTwo, 1)
    leveledPair("modern-level-default-submission", 1241, nil, gearLevelTwo, 3)
    form.recipeSchematic = schematicAt[1]
    leveledPair("modern-level-stale-form", 1243, 2, gearLevelTwo, 3)
    form.recipeSchematic = schematicAt[2]
    transactionSchematic = schematicAt[1]
    leveledPair("modern-level-stale-transaction", 1245, 2, gearLevelTwo, 3)
    transactionSchematic = nil
    recipe.supportsQualities = true
    leveledPair("modern-level-plus-quality", 1247, 2, gearLevelTwo, 3)
    recipe.supportsQualities = false
    leveledPair("modern-level-unexpected-quality", 1249, 2, gearLevelTwo, 3, 1)
    assert(#fixed == 6 and fixed[6] == levelTwo and defaultOperationQueries == 0,
        "inexact levels leave the receipt intact and never ask for default-level operation stats")

    schematicAt[2].outputItemID = gear
    selectLevel(2)
    leveledPair("modern-level-same-item", 1251, 2, gear, 3)
    local sameItemLevelTwo = assert(fixed[7])
    assert(sameItemLevelTwo.itemID == levelOne.itemID and sameItemLevelTwo.recipeLevel == 2
        and sameItemLevelTwo.quantity == 6 and sameItemLevelTwo.outputVariantKey == levelKey(gear, 2),
        "the shared item ID still stores a distinct link and level for the batch")
    createPair("modern-level-same-item-mixed", function()
        operation(1253, gear, 3, false, 0, nil, nil, levelLink(gear, 2))
        operation(1253, gear, 3, false, 0, nil, nil, levelLink(gear, 1))
    end, function() operation(1254, gear, 3, false, 0, nil, nil, levelLink(gear, 2)) end, nil, 2)
    createPair("modern-level-missing-link", function()
        operation(1255, gear, 3, false, 0, nil, nil, "")
    end, function() operation(1256, gear, 3, false, 0, nil, nil, levelLink(gear, 2)) end, nil, 2)
    recipe.unlockedRecipeLevel, submittedRecipeLevel = nil, 1
    leveledPair("modern-level-no-generic-fallback", 1257, 2, gear, 3)
    assert(#fixed == 7 and fixed[7] == sameItemLevelTwo,
        "wrong-level duplicates, missing links and unverified levels cannot create a batch receipt")

    local qualityLevelLinks = {levelLink(gear, 11), levelLink(gear, 12)}
    recipe.supportsQualities, recipe.qualityIDs, recipe.unlockedRecipeLevel = true, {701, 902}, 2
    submittedRecipeLevel = nil
    C_TooltipInfo.GetRecipeResultItem = function(id, allocations, allocationGUID, level, qualityID)
        assert(id == spellID and allocations == submittedReagents and allocationGUID == nil and level == 2)
        local rank = qualityID == 902 and 2 or 1
        return {id = gear, type = Enum.TooltipDataType.Item, hyperlink = qualityLevelLinks[rank]}
    end
    api.GetItemCraftedQualityByItemInfo = function(link)
        if link == qualityLevelLinks[1] then return 1 end
        if link == qualityLevelLinks[2] then return 2 end
    end
    local function expectQuality(id, rank, hyperlink)
        operation(id, gear, 3, false, 0, rank, nil, hyperlink or qualityLevelLinks[rank])
    end
    concentrate = true
    createPair("modern-level-quality-actual", function() expectQuality(1259, 2) end,
        function() expectQuality(1260, 2) end, nil, 2)
    local oneQuality = assert(fixed[8])
    assert(oneQuality.itemID == gear and oneQuality.recipeLevel == 2 and oneQuality.outputVariantKey == levelKey(gear, 12)
        and oneQuality.quantity == 6 and oneQuality.outputs[1].craftingQuality == 2 and not next(levelQualityBatches),
        "every typed cast of a homogeneous batch resolves to the same exact selected-level quality")

    concentrate = false
    createPair("modern-level-quality-mixed", function() expectQuality(1261, 2) end,
        function() expectQuality(1262, 1) end, nil, 2)
    local mixedQuality = assert(levelQualityBatches[1])
    assert(mixedQuality.recipeID == spellID and mixedQuality.recipeLevel == 2 and mixedQuality.casts == 2
        and #mixedQuality.outputs == 2 and #fixed == 8)
    for rank, row in ipairs(mixedQuality.outputs) do
        assert(row.itemID == gear and row.craftingQuality == rank and row.outputVariantKey == levelKey(gear, rank + 10)
            and row.casts == 1 and row.quantity == 3, "each confirmed mixed-rank cast belongs to its exact variant")
    end
    createPair("modern-level-quality-conflict", function() expectQuality(1263, 2, qualityLevelLinks[1]) end,
        function() expectQuality(1264, 1) end, nil, 2)
    createPair("modern-level-quality-rank-missing", function() expectQuality(1265, nil, qualityLevelLinks[2]) end,
        function() expectQuality(1266, 1) end, nil, 2)
    createPair("modern-level-quality-link-missing", function() expectQuality(1267, 2, "") end,
        function() expectQuality(1268, 1) end, nil, 2)
    assert(#levelQualityBatches == 1 and #fixed == 8 and defaultOperationQueries == 0,
        "unproven combined level and quality leave exact batch receipts intact")

    recipe.unlockedRecipeLevel, form.GetCurrentRecipeLevel = nil, nil
    selectLevel(1)
    api.GetRecipeOutputItemData = function(_, _, _, qualityID)
        return {itemID = gear, hyperlink = qualityID == 701 and gearOne or gearTwo}
    end
    api.GetItemCraftedQualityByItemInfo = function(link)
        if link == gearOne then return 1 end
        if link == gearTwo or link == gearTwoModified then return 2 end
    end
    local function rankPair(label, id, firstRank, firstLink, secondRank, secondLink)
        createPair(label, function() operation(id, gear, 1, false, 0, firstRank, nil, firstLink) end,
            function() operation(id + 1, gear, 1, false, 0, secondRank, nil, secondLink) end)
    end
    rankPair("modern-exact-batch", 1300, 2, gearTwo, 2, gearTwo)
    local exact = assert(fixed[10])
    assert(#fixed == 10 and fixed[9].craftingQuality == nil and exact.craftingQuality == 2
        and exact.outputVariantKey == ("item:%d:102"):format(gear) and exact.quantity == 2 and exact.casts == 2,
        "every operation's typed rank and exact normalized link qualify a separate batch receipt")
    rankPair("modern-batch-different-modifier", 1302, 2, gearTwo, 2, gearTwoModified)
    local mixed = assert(mixedRankBatches[1])
    assert(mixed.recipeID == spellID and mixed.casts == 2 and #mixed.outputs == 2
        and mixed.outputs[1].outputVariantKey ~= mixed.outputs[2].outputVariantKey)
    for _, row in ipairs(mixed.outputs) do
        assert(row.itemID == gear and row.craftingQuality == 2 and row.quantity == 1 and row.casts == 1)
    end
    rankPair("modern-batch-no-typed-rank", 1304, nil, gearTwo, 2, gearTwo)
    assert(#mixedRankBatches == 1, "an inferred rank cannot contribute a complete variant breakdown")
    rankPair("modern-batch-different-rank", 1306, 1, gearOne, 2, gearTwo)
    local ranked = assert(mixedRankBatches[2])
    assert(#fixed == 13 and not fixed[11].outputVariantKey and not fixed[12].outputVariantKey
        and not fixed[13].outputVariantKey and fixed[10] == exact
        and ranked.outputs[1].craftingQuality ~= ranked.outputs[2].craftingQuality,
        "mixed ordinary results keep independent variant groups alongside generic batch totals")

    createPair("modern-batch-rank-late", function()
        operation(1308, gear, 1, false, 0, nil, nil, gearOne)
        operation(1308, gear, 1, false, 0, 1, nil, gearOne)
    end, function() operation(1309, gear, 1, false, 0, 2, nil, gearTwo) end)
    assert(#fixed == 14 and #mixedRankBatches == 3, "a matching typed replay can verify the same cast's exact link")
    createPair("modern-batch-conflicting-link", function()
        operation(1310, gear, 1, false, 0, 2, nil, gearTwo)
        operation(1310, gear, 1, false, 0, 2, nil, gearTwoModified)
        operation(1310, gear, 1, false, 0, 2, nil, gearTwo)
    end, function() operation(1311, gear, 1, false, 0, 1, nil, gearOne) end)
    assert(#fixed == 15 and #mixedRankBatches == 3,
        "conflicting links for one operation preserve only the generic total")
    Professions, Enum, C_TooltipInfo = oldProfessions, oldEnum, oldTooltip
end

do
    local ns, clock, event, _, stock = harness("forever", function(fixture, time)
        C_TradeSkillUI = {GetRemainingRecasts = function() return time.recasts end}
        C_Spell = {GetSpellInfo = function() return {castTime = 4000} end}
        fixture.Catalog.Get(11).yield = 2
        fixture.InventoryAdapter.Start = function() end
        fixture.Clients.Resolve = function(task) return {kind = "forever", recipeID = task.recipeId, maxYield = 2} end
        fixture.Clients.Craft = function(_, _, count, beforeClick)
            assert(count == 4 and beforeClick(count))
            time.recasts = count - 1
            return true, nil, count
        end
        loadModule(fixture, "Execution")
    end)
    stock[200], stock[300] = 8, 0
    local ok, reason, job = ns.Execution.CraftSelected(11, true)
    assert(ok and job, reason)
    local row = ns.UI.queueRows[1]
    local timer = assert(row.castTimer)
    assert(row:GetHeight() == 20 and timer:IsVisible() and timer.points.TOPRIGHT[1] == -23
        and row.castProgress.total == 4 and row.castProgress.caption == "0 / 4 casts"
        and timer:GetText() == "0:18", "the queue row shows its timer beside the X")
    local originalWidth = ns.UI.plan:GetWidth()
    ns.UI.plan:SetWidth(330)
    assert(row:GetHeight() == 34 and timer.points.TOPRIGHT[1] == -23 and row.progress.points.TOPLEFT[2] == -17,
        "the narrow row keeps the two lines and the timer beside the X")
    ns.UI.plan:SetWidth(originalWidth)
    startCast(clock, event, "managed-1", 4, 11, "Bolt of cloth")
    event("TRADE_SKILL_CRAFT_BEGIN", 11)
    local batch = assert(ns.Execution.GetActiveBatch())
    assert(batch.total == 4 and batch.completed == 0 and batch.secondsPerCraft == 4,
        "Create All tracks four successful executions for eight items at two per craft")
    clock.now = 12.5
    ns.UI.queueCastTicker:Fire("OnUpdate", 2.5)
    assert(row.castProgress.value > 0.55 and row.castProgress.value < 0.56 and row.castProgress.caption == "0 / 4 casts"
        and timer:GetText() == "0:15" and row.batchSpark:IsShown() and row.batchFill:IsVisible()
        and math.abs(row.batchFill:GetWidth() - (row:GetWidth() - 2) * row.castProgress.value / 4) < 0.001,
        "the cast fill advances inside the queue row")
    clock.now = 14
    clock.cast = nil
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 100, quantity = 2, operationID = 1})
    local earlyResult = ns.CraftBatch.GetProgress()
    assert(earlyResult.completed == 1 and earlyResult.value > 0.88 and earlyResult.value < 1,
        "an early result increments the count without advancing the fill into the next cast")
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "managed-1", 11)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 100, quantity = 2, operationID = 1})
    assert(ns.Execution.GetActiveBatch().completed == 1, "a cast success and its output count as the same execution")
    stock[200], stock[100], clock.recasts = 6, 2, 2
    event("BAG_UPDATE_DELAYED")
    assert(ns.Execution.GetActiveBatch().completed == 1, "bag confirmation does not count the execution again")
    clock.now = 14.25
    local recast = ns.CraftBatch.GetProgress()
    assert(recast.value > 0.94 and recast.value < 1 and recast.remaining == 13.25,
        "the managed Create All batch advances through the gap before its next cast")
    ns.UI.queueCastTicker:Fire("OnUpdate", 0.25)
    assert(row.castProgress.caption == "1 / 4 casts" and math.abs(row.castProgress.value - recast.value) < 0.001
        and timer:GetText() == "0:14", "cast count and continuous progress survive the recast gap")
    for operation = 2, 4 do
        local guid = "managed-" .. operation
        clock.now = operation == 2 and 14.75 or clock.now + 0.75
        startCast(clock, event, guid, 4, 11, "Bolt of cloth")
        if operation == 2 then
            assert(ns.CraftBatch.GetProgress().remaining == 13.5,
                "the managed batch ETA includes its measured recast gaps")
        elseif operation == 4 then
            assert(ns.CraftBatch.GetProgress().remaining == 4, "the final craft has no recast delay")
        end
        event("TRADE_SKILL_CRAFT_BEGIN", 11)
        clock.now = clock.now + 4
        clock.cast = nil
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, 11)
        event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 100, quantity = 2, operationID = operation})
        if operation == 4 then
            local waiting = assert(ns.CraftBatch.GetProgress())
            assert(waiting.completed == 4 and waiting.value == 4 and waiting.waiting and not waiting.remaining,
                "all successful casts show finishing while the final output is still unconfirmed")
        end
        stock[200], stock[100], clock.recasts = 8 - operation * 2, operation * 2, math.max(0, 3 - operation)
        event("BAG_UPDATE_DELAYED")
    end
    assert(job.status == "complete" and not ns.Execution.GetActiveBatch() and not ns.UI.graph.batchCard
        and not row.batchFill:IsVisible() and not timer:IsVisible() and not ns.UI.queueCastTicker:IsShown(),
        "confirmed completion clears the batch fill")
end

do
    local ns, clock, event, _, stock = harness("forever", function(fixture)
        C_TradeSkillUI = {GetRemainingRecasts = function() return 0 end}
        fixture.InventoryAdapter.Start = function() end
        fixture.Clients.Resolve = function(task) return {kind = "forever", recipeID = task.recipeId, maxYield = 1} end
        fixture.Clients.Craft = function(_, _, count, beforeClick)
            assert(count == 1 and beforeClick(count))
            return true, nil, count
        end
        loadModule(fixture, "Execution")
    end)
    stock[200], stock[300] = 2, 0
    local function preview() return ns.Logistics.Preview({recipeId = 11, quantity = 1}) end
    local job = assert(ns.Queue.Accept(preview(), preview))
    ns.UI.process:Fire("OnClick", "LeftButton")
    local graph = ns.UI.graph
    assert(ns.UI.job == job and graph.root == job.tree, "Process selects the queued recipe's graph")
    startCast(clock, event, "single", 4, 11, "Bolt of cloth")
    clock.now = 12
    ns.UI.queueCastTicker:Fire("OnUpdate", 2)
    graph.batchTicker:Fire("OnUpdate", 2)
    local row = ns.UI.queueRows[1]
    assert(row.castProgress.value == 0.5 and row.castTimer:GetText() == "0:02"
        and row.castProgress.caption == "0 / 1 casts" and not ns.Execution.GetActiveBatch(),
        "a single cast animates the queue row")
    local card = graph.cards[1]
    assert(graph.batchCard == card and card.batchFill:IsVisible() and card.source:GetText() == "0:02"
        and card.batchFill:GetWidth() == (graph.layout[1].width - 2) / 2,
        "the active single cast fills the final product card with the same timer as the queue")
    for _, text in ipairs({row.caption, row.progress, row.castTimer, card.name, card.source, card.cost, card.auction}) do
        local _, height, flags = text:GetFont()
        assert(height == 11 and flags == "OUTLINE", "text over the fill retains its size and gains an outline")
    end
    assert(card.auction and select(3, graph.cards[2].name:GetFont()) == "", "only active cards get an outline")
    clock.now, clock.cast = 14, nil
    event("UNIT_SPELLCAST_SUCCEEDED", "player", "single", 11)
    event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = 100, quantity = 1, operationID = 1})
    stock[200], stock[100] = 0, 1
    event("BAG_UPDATE_DELAYED")
    assert(job.status == "complete" and not card.batchFill:IsVisible()
        and select(3, card.name:GetFont()) == "" and select(3, card.auction:GetFont()) == "",
        "completing the cast clears the card fill and restores its fonts")
end

do
    local ns = harness("forever", function()
        C_Spell = {GetSpellInfo = function(id) return {castTime = id == 22 and 2000 or 4000} end}
    end)
    local material = {recipeId = 22, executions = 4, completedExecutions = 0, yield = 2}
    local product = {recipeId = 11, executions = 2, completedExecutions = 0, yield = 1}
    local job = {tasks = {material, product}, requirements = {{quantity = 55, auctionAwaiting = 40}}}
    local batch = ns.CraftBatch
    local summary = batch.GetQueueSummary({job})
    assert(summary.total == 6 and summary.completed == 0 and summary.seconds == 18)
    job.requirements[1].auctionAwaiting, job.requirements[1].remaining = 0, 0
    job.networkSupply, job.acquisition = {{receivedQuantity = 15}}, {status = "confirmed"}
    local sourced = batch.GetQueueSummary({job})
    assert(sourced.total == summary.total and sourced.completed == summary.completed and sourced.seconds == summary.seconds,
        "buying and receiving the materials contribute no casts or time")
    local live = {job = job, task = material, total = 2, value = 1.5, completed = 1, remaining = 1, secondsPerCraft = 2}
    local progress = batch.GetQueueProgress(sourced, live)
    assert(progress.total == 6 and progress.completed == 1 and progress.value == 1.5 and progress.remaining == 14,
        "queue ETA includes the rest of the batch and the final recipe")
    material.completedExecutions = 4
    progress = batch.GetQueueProgress(batch.GetQueueSummary({job}))
    assert(progress.completed == 4 and progress.value == 4 and progress.remaining == 8.5,
        "the finished subcrafts remain counted while the next task is waiting")
    product.completedExecutions = 1
    local confirmed = {job = job, task = product, total = 1, completed = 1, value = 1, waiting = true, baseline = 0}
    progress = batch.GetQueueProgress(batch.GetQueueSummary({job}), confirmed)
    assert(progress.completed == 5 and progress.value == 5 and progress.remaining == 4,
        "settling a live application must not count its success twice")
    product.completedExecutions = 0
    local remote = batch.GetQueueSummary({job})
    remote.tasks = nil
    assert(batch.GetQueueProgress(remote, live).value == 4 and batch.GetQueueProgress(remote, live).remaining == 8.5,
        "another character's saved bar stays still during local casts")

    local otherTask = {recipeId = 11, executions = 2, completedExecutions = 0, yield = 1}
    local otherJob = {tasks = {otherTask}}
    local combined = {job = job, task = product, total = 4, completed = 3, value = 3.5, remaining = 2,
        secondsPerCraft = 4, deliveryBatch = {{job = job, task = product, casts = 2},
            {job = otherJob, task = otherTask, casts = 2}}}
    local grouped = batch.GetQueueProgress(batch.GetQueueSummary({job, otherJob}), combined)
    assert(grouped.total == 8 and grouped.completed == 7 and grouped.value == 7.5 and grouped.remaining == 2,
        "a native delivery batch fills every matched queue member and counts its remaining time once")
end

do
    local ns = harness("forever", function(fixture)
        loadModule(fixture, "NetworkCraftTooltip")
        C_Spell = {GetSpellInfo = function() return {castTime = 5000} end}
        fixture.MarketAdapter.QuoteItems = function()
            return {[200] = {unitPrice = 90, unit = "item"}, [300] = 1}
        end
        fixture.NetworkInventory.GetCurrentActor = function()
            return {key = fixture.state.characterKey, currentlyActive = true}
        end
        fixture.NetworkInventory.GetActor = function() end
        fixture.NetworkOrders = {GetScope = function() return "fixture-world" end}
    end)
    local ui = ns.UI
    local function preview() return ns.Logistics.Preview({recipeId = 22, quantity = 2}) end
    local job = assert(ns.Queue.Accept(preview(), preview))
    local row = ui.queueRows[1]
    assert(row.line.job == job and ui.selectedRecipeId == 11)

    local previousTip, previousInsert, previousShift = GameTooltip, GameTooltip_InsertFrame, IsShiftKeyDown
    local tip = CreateFrame("Frame", nil, UIParent)
    GameTooltip = tip
    tip:Hide()
    function tip:SetOwner(owner)
        self:Fire("OnTooltipCleared")
        self.owner, self.lines, self.embedded = owner, {}, nil
    end
    function tip:GetOwner() return self.owner end
    function tip:IsOwned(owner) return self.owner == owner end
    function tip:SetText(value) self.lines = {value} end
    function tip:AddLine(value) self.lines[#self.lines + 1] = value end
    function tip:NumLines() return #self.lines end
    function tip:GetLeftLine() return {GetLineHeight = function() return 14 end} end
    function tip:GetHeight() return 80 end
    function tip:GetMinimumWidth() return self.minimumWidth or 180 end
    function tip:SetMinimumWidth(width) self.minimumWidth = width end
    local function hasLine(value)
        for _, line in ipairs(tip.lines) do if line == value then return true end end
    end
    local L, pricing = ns.L, ns.Pricing
    local function costLine(cost, unit)
        return L.planToCraft:format(L.materialCostPair:format(pricing.FormatCopper(cost),
            L.materialUnit:format(pricing.FormatCopper(unit))))
    end
    local function profitLine(profit, percent)
        return L.planProfitCompact:format(pricing.FormatProfit(profit),
            L.planProfitRate:format(pricing.FormatProfitPercent(percent)))
    end
    GameTooltip_InsertFrame = function(owner, panel)
        assert(owner == tip and panel:GetParent() == tip)
        owner.embedded = panel
        owner:SetMinimumWidth(panel:GetWidth() + 16)
        panel:Show()
    end

    local originalNewGraph, originalSecretCheck = ns.Graph.New, issecretvalue
    local secretSize = {}
    issecretvalue = function(value)
        return rawequal(value, secretSize) or originalSecretCheck and originalSecretCheck(value)
    end
    function ns.Graph.New(...)
        local graph = originalNewGraph(...)
        assert(graph.passive)
        graph.frame.GetWidth = function() return secretSize end
        graph.frame.GetSize = function() return secretSize, secretSize end
        return graph
    end
    row:Fire("OnEnter")
    ns.Graph.New = originalNewGraph
    local panel = assert(tip.embedded)
    assert(panel:IsVisible() and panel:GetWidth() < 280 and panel.graph.root == job.tree
        and panel.graph.cards[1].entry.node.itemID == 200 and panel.graph.cards[2].entry.node.itemID == 300,
        "hovering an unselected job embeds its actual recipe and reagent cards")
    assert(hasLine("0 / 1 casts"), "the cast count is available in the tooltip without adding height to the row")
    local cost = assert(job.summary.fullValue)
    local profit = 180 * 0.95 - cost
    assert(hasLine(costLine(cost, cost / 2)) and hasLine(profitLine(profit, 100 * profit / cost)),
        "the tooltip shows the queue's total cost, unit cost and net auction profit")
    local world = ns.state.db.accountCraftQueue["fixture-world"]
    local economics = world[ns.state.characterKey].jobs[1].economics
    assert(economics.cost == cost and economics.unit == cost / 2 and economics.profit == profit,
        "the alt snapshot includes economics when the queue accepts the job")
    for _, card in ipairs(panel.graph.cards) do
        card.cost.GetStringWidth = function() return secretSize end
        card.name.GetStringWidth = card.cost.GetStringWidth
        card.source.GetStringWidth = card.cost.GetStringWidth
    end

    row:Fire("OnClick", "LeftButton")
    assert(ui.job == job and tip.embedded == panel and panel:IsVisible() and panel.graph.root == job.tree,
        "selecting the hovered job keeps the recipe and reagent cards available in its tooltip")
    row:Fire("OnLeave")
    row:Fire("OnEnter")
    assert(tip:IsVisible() and tip.embedded == panel, "hovering the selected recipe keeps the embedded graph")
    assert(hasLine(costLine(cost, cost / 2)) and hasLine(profitLine(profit, 100 * profit / cost)))
    local originalTree, treeReads = ui.QueueTooltipTree, 0
    ui.QueueTooltipTree = function(...)
        treeReads = treeReads + 1
        return originalTree(...)
    end
    job.projection = nil
    ui.RefreshQueueTooltip()
    assert(treeReads == 1 and hasLine(L.planProfitCompact:format(L.unknown, "")),
        "a changed hovered tooltip paints the freshly read projection once")
    ui.QueueTooltipTree = originalTree
    ns.MarketAdapter.GetQuote = function(itemID)
        if itemID == 200 then return {unitPrice = 90, unit = "item"} end
    end
    ui.RefreshQueueTooltip()
    assert(hasLine(profitLine(profit, 100 * profit / cost)), "a saved local job can recover a missing sale estimate")
    row:Fire("OnLeave")

    local tree = {itemID = 100, source = "Make", required = 2, fullValue = 50, children = {}}
    for itemID = 1000, 1019 do
        tree.children[#tree.children + 1] = {itemID = itemID, source = "Buy", required = 1}
    end
    local savedTree = ns.NetworkCraftTooltip.SnapshotGraph(tree)
    world.alt = {owner = "Alt", build = tostring(ns.state.build), jobs = {
        {id = 1, recipeId = 11, itemID = 100, status = "queued", quantity = 1, tree = savedTree,
            economics = {cost = 50, unit = 50, profit = -5}},
    }}
    ui.RenderQueue()
    local altRow = ui.queueRows[2]
    altRow:Fire("OnEnter")
    assert(tip.embedded == panel and panel.graph.root == savedTree and panel.overflow,
        "an observed alt plan reuses a compact scrollable graph")
    assert(hasLine(costLine(50, 50)) and hasLine(profitLine(-5, -10)), "alt orders show their saved economics")
    IsShiftKeyDown = function() return true end
    altRow:Fire("OnMouseWheel", -1)
    assert(panel.graph.y < 0 and ui.queueOffset == 0, "Shift+wheel scrolls the tooltip without moving the queue")
    altRow:Fire("OnLeave")
    assert(not panel:IsVisible() and not tip:IsVisible())

    world.alt.jobs[1].economics = nil
    ns.NetworkRecipes = {Snapshot = function()
        return {byItem = {[100] = {{characterKey = "alt", recipeId = 11, outputLink = "item:100"}}}}
    end}
    local stale = true
    ns.MarketAdapter.GetQuote = function(itemID, link)
        if itemID == 100 then
            assert(link == "item:100", "the quote uses the saved alt recipe's output link")
            return {unitPrice = 50, unit = "item", stale = stale}
        end
    end
    ui.RenderQueue()
    altRow:Fire("OnEnter")
    assert(hasLine(L.planProfitCompact:format(L.unknown, "")), "stale sale quotes leave profit unknown")
    stale = false
    ui.RefreshQueueTooltip()
    assert(hasLine(L.planToCraft:format(pricing.FormatCopper(50))) and hasLine(profitLine(45, 90)),
        "legacy alt snapshots estimate profit for the original batch even when only one output remains")
    altRow:Fire("OnLeave")
    for _, frame in ipairs({tip, panel}) do
        local width = frame.GetWidth
        frame.GetWidth = function() return secretSize end
        altRow:Fire("OnEnter")
        local materialFound
        local firstMaterial = L.network.craftMaterial:format(1, GetItemInfo(1000))
        for _, line in ipairs(tip.lines) do
            if line:find(firstMaterial, 1, true) then materialFound = true; break end
        end
        assert(not tip.embedded and materialFound and hasLine(L.planToCraft:format(pricing.FormatCopper(50))),
            "restricted tooltip insertion uses material lines and keeps the cost visible")
        altRow:Fire("OnLeave")
        frame.GetWidth = width
    end
    altRow:Fire("OnEnter")
    assert(tip.embedded == panel and panel:IsVisible(),
        "the same panel can embed again once the host geometry is readable")
    altRow:Fire("OnLeave")

    do
        loadModule(ns, "CraftOutput")
        local recipe = ns.Catalog.Get(11)
        recipe.name, recipe.outputItemID = "Flask of Ancient Knowledge", 233964
        recipe.legacy, recipe.yield, recipe.yieldMin, recipe.yieldMax = true, 2, 2, 5
        recipe.outputProfile = {baseOutputMin = 1, baseOutputMax = 1, outputMin = 2, outputMax = 2,
            possibleOutputMax = 5, bonusPossible = true, masteryActive = true, masteryQuestID = 82090}
        local mixology = L.craftOutputQuestMastery[82090]
        local masteryLine = L.craftOutputMasteryActive:format(mixology)
        local observation = masteryLine .. "\n" .. L.craftOutputLastCraft:format(4)
        local materialRecipe = ns.Catalog.Get(22)
        materialRecipe.name, materialRecipe.yield, materialRecipe.yieldMax = "Flask of Supreme Power", 2, 5
        ns.Catalog.GetLastCraftOutput = function(recipeID, itemID)
            if recipeID == recipe.id and itemID == 233964 then return {quantity = 4} end
        end
        local function queuedFlask(id, casts, finished)
            local root = {taskId = "t1", recipeId = recipe.id, outputItemID = recipe.outputItemID,
                outputKind = "item", executions = casts, completedExecutions = finished, yield = 1, yieldMax = 1}
            local intermediate = {taskId = "t2", recipeId = 22, outputItemID = 200,
                outputKind = "item", executions = 1, completedExecutions = 0, yield = 2, yieldMax = 2}
            local queued = {id = id, rootRecipeId = recipe.id, rootItemID = recipe.outputItemID,
                characterKey = ns.state.characterKey, build = tostring(ns.state.build), outputKind = "item", status = "queued",
                summary = {requested = casts, output = casts, executions = casts + intermediate.executions},
                tree = {itemID = recipe.outputItemID, recipeId = recipe.id, source = "Make", required = casts,
                    children = {{itemID = intermediate.outputItemID, recipeId = intermediate.recipeId,
                        taskId = intermediate.taskId, source = "Make", required = 1},
                        {itemID = 300, source = "Buy", required = 3}}},
                tasks = {root, intermediate}}
            return queued, root
        end
        local first, firstRoot = queuedFlask("old-flask-a", 3, 1)
        local second, secondRoot = queuedFlask("old-flask-b", 2, 1)
        local line = {job = first, jobs = {first, second}}
        local perCraft, remaining, graph, _, range, graphRange = ui.QueueTooltipOutput(line)
        assert(perCraft == L.queueOutputPerCraft:format("2"))
        assert(remaining == L.queueRemainingCraftOutput:format(3, "6") .. "\n" .. L.queueYieldChanged,
            "The grouped tooltip uses remaining root crafts and discloses an outdated accepted yield")
        assert(graph == "4" and range == L.recipeOutputRange:format("2–5") and graphRange == "4–10",
            "The tooltip exposes the representative job's guaranteed and possible outputs")
        local preview = ui.GraphCraftPreview(recipe, nil, {output = 4, executions = 2})
        assert(preview.rootOutputCount == graphRange and preview.rootCastAmount == L.graphRangePerCast:format("2–5"),
            "The main FlowCraft and queue tooltip use the same output amount for the same casts")
        assert(firstRoot.yield == 1 and secondRoot.yield == 1 and first.summary.output == 3,
            "Showing current output leaves the accepted plan intact")

        row.line = line
        row:Fire("OnEnter")
        assert(hasLine(perCraft) and hasLine(remaining) and tip.embedded == panel and panel.graph.root == first.tree)
        assert(hasLine(observation) and not hasLine(L.craftOutputBonusPossible),
            "The tooltip shows the current character's mastery and the separately recorded output")
        assert(panel.graph.cards[1].count:GetText() == "4–10"
            and panel.graph.cards[1].craftOutput:GetText() == L.graphRangePerCast:format("2–5")
            and panel.graph.cards[2].count:GetText() == "2–5"
            and panel.graph.cards[2].craftOutput:GetText() == L.graphNeedAmount:format(1)
            and panel.graph.cards[3].count:GetText() == "3",
            "The finished item and crafted prerequisite show output ranges while fixed materials show their needed quantity")
        local insertGraph = GameTooltip_InsertFrame
        GameTooltip_InsertFrame = nil
        ui.ShowQueueTooltip(row)
        assert(hasLine(L.graphBatchOutput:format("4–10")),
            "The plain-text tooltip retains the root badge's full batch range")
        assert(hasLine(L.graphOnePlannedCast .. " • " .. L.craftOutputGuaranteed:format(2)
            .. "\n" .. L.recipeOutputRange:format("2–5")),
            "The plain-text tooltip fallback also uses the exact prerequisite range")
        GameTooltip_InsertFrame = insertGraph
        ui.ShowQueueTooltip(row)
        materialRecipe.yieldMax = 6
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "2–6" and first.tasks[2].yieldMax == 2,
            "A prerequisite mastery change refreshes the open tooltip without rewriting its minimum plan")
        materialRecipe.yield = 1
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "1" and first.tasks[2].yield == 2,
            "A changed minimum does not label the accepted prerequisite casts with a different forecast")
        materialRecipe.yield = 2
        materialRecipe.yieldMax, materialRecipe.characterKey = 5, "other-crafter"
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "1", "another crafter's forecast cannot replace the accepted quantity")
        materialRecipe.characterKey = ns.state.characterKey
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "2–5")
        local build = first.build
        first.build = tonumber(build)
        assert(first.build and ns.Graph.QueueCraftTasks(first)["t2"].yieldMax == 5,
            "Orders stored with numeric build IDs still use the same character's prerequisite range")
        first.build = build
        local getForQueue = ns.Catalog.GetRecipeForQueue
        local linkedRecipe = {}
        for field, value in pairs(materialRecipe) do linkedRecipe[field] = value end
        linkedRecipe.legacySpellID = 17637
        materialRecipe.yieldMax = 2
        ns.Catalog.GetRecipeForQueue = function(id)
            if id == materialRecipe.id then return linkedRecipe, "legacy:spell:17637" end
            if getForQueue then return getForQueue(id) end
            return ns.Catalog.Get(id)
        end
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "2–5" and first.tasks[2].recipeId == materialRecipe.id
            and first.tasks[2].yieldMax == 2,
            "The queued precursor uses a newly verified Classic link while retaining its saved recipe identity")
        linkedRecipe.outputItemID = 99999
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[2].count:GetText() == "1", "a linked preview cannot replace a different output item")
        ns.Catalog.GetRecipeForQueue = getForQueue
        materialRecipe.yieldMax = 5
        local getBatch = ns.Queue.GetLastCraftBatch
        ns.Queue.GetLastCraftBatch = function(job)
            assert(job == first, "the tooltip asks for the visible same-crafter recipe")
            return 7, 2
        end
        ui.RefreshQueueTooltip()
        assert(hasLine(observation .. "\n" .. L.queueLastCraftBatch:format(7, 2)),
            "A newly corroborated batch is displayed alongside the separate per-craft record")
        ns.Queue.GetLastCraftBatch = getBatch
        firstRoot.completedExecutions = 2
        ui.RefreshQueueTooltip()
        assert(hasLine(L.queueRemainingCraftOutput:format(2, "4") .. "\n" .. L.queueYieldChanged)
            and panel.graph.cards[1].count:GetText() == "2–5" and not panel.graph.cards[1].craftOutput:IsShown()
            and panel.graph.cards[2].count:GetText() == "2–5",
            "The same per-cast range appears on both a finished item and a crafted prerequisite")

        firstRoot.yield, firstRoot.yieldMax, secondRoot.yield, secondRoot.yieldMax = 2, 3, 2, 4
        ui.RefreshQueueTooltip()
        assert(hasLine(L.queueRemainingCraftOutput:format(2, "4"))
            and not hasLine(L.queueRemainingCraftOutput:format(2, "4") .. "\n" .. L.queueYieldChanged),
            "A maximum-only change does not affect the minimum or add a stale-plan caveat")

        recipe.outputItemID = 99999
        ns:Emit("CATALOG_CHANGED")
        assert(hasLine(L.queuePlannedPerCraft:format("2")) and panel.graph.cards[1].count:GetText() == "2–3"
            and hasLine(L.queueRemainingBatchRange:format(2, "4–7"))
            and not hasLine(L.recipeOutputRange:format("2–3")) and not hasLine(L.recipeOutputRange:format("2–4")),
            "A grouped row sums the distinct accepted maxima and the card still shows its represented craft")
        secondRoot.yieldMax = firstRoot.yieldMax
        ui.RefreshQueueTooltip()
        assert(panel.graph.cards[1].count:GetText() == "2–3" and hasLine(L.recipeOutputRange:format("2–3")),
            "A shared accepted range appears without a current catalog match")
        recipe.outputItemID = 233964
        local knownProfile, knownMaximum = recipe.outputProfile, recipe.yieldMax
        recipe.outputProfile, recipe.yieldMax = nil, recipe.yield
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[1].count:GetText() == "2–3" and hasLine(L.recipeOutputRange:format("2–3")),
            "A catalog row with only the same minimum preserves the accepted range")
        recipe.outputProfile, recipe.yieldMax = knownProfile, knownMaximum
        recipe.yield = nil
        ns:Emit("CATALOG_CHANGED")
        assert(panel.graph.cards[1].count:GetText() == "2–3" and hasLine(L.recipeOutputRange:format("2–3")),
            "A partial catalog row preserves the accepted range until the current yield is readable")
        recipe.yield = 2

        secondRoot.completedExecutions = 2
        ui.RefreshQueueTooltip()
        assert(hasLine(L.queueRemainingOneCraftOutput:format("2")))
        recipe.outputItemID = 99999
        ns:Emit("CATALOG_CHANGED")
        assert(hasLine(L.queuePlannedPerCraft:format("2")) and not hasLine(L.queueOutputPerCraft:format("2")),
            "A different observed item cannot qualify the accepted plan's yield as current")

        recipe.outputItemID = 233964
        firstRoot.completedExecutions, secondRoot.completedExecutions = 3, 1
        ns:Emit("CATALOG_CHANGED")
        assert(hasLine(L.queueRemainingOneCraftOutput:format("2")) and panel.graph.cards[1].count:GetText() == "0",
            "The completed representative graph stays at zero while another grouped job has one cast left")
        row:Fire("OnLeave")

        do
            local mixed, firstMixed = queuedFlask("mixed-yields", 3, 1)
            firstMixed.yield, firstMixed.yieldMax = 2, 5
            mixed.tasks[#mixed.tasks + 1] = {recipeId = recipe.id, outputItemID = 233964, outputKind = "item",
                executions = 1, yield = 3, yieldMax = 4}
            local _, total, count, _, batchRange, badge = ui.QueueTooltipOutput({job = mixed})
            assert(total == L.queueRemainingCraftOutput:format(3, "7") .. "\n" .. L.queueYieldChanged
                and count == "7" and batchRange == L.queueRemainingBatchRange:format(3, "7–14") and badge == "7–14",
                "The local tooltip sums each accepted cast range when the plan has distinct yields")
            row.line = {job = mixed}
            row:Fire("OnEnter")
            assert(panel.graph.cards[1].count:GetText() == "7–14" and hasLine(batchRange))
            row:Fire("OnLeave")
            local secondMixed = mixed.tasks[#mixed.tasks]
            secondMixed.outputRangeUnknown, secondMixed.unboundedBonus = true, true
            local _, _, _, _, unknownCap, uncappedBadge = ui.QueueTooltipOutput({job = mixed})
            assert(unknownCap == L.queueRemainingBatchRange:format(3, "7+") and uncappedBadge == "7+",
                "A known proc with unknown size never acquires the other range's finite upper limit")
            secondMixed.yield = nil
            local current, uncertain, _, _, unavailableRange, unknownBadge = ui.QueueTooltipOutput({job = mixed})
            assert(current == L.queueOutputPerCraft:format("2")
                and uncertain == L.queueRemainingCraftOutput:format(3, L.unknown)
                and not unavailableRange and unknownBadge == "?",
                "A current per-cast forecast cannot substitute for an unresolved accepted batch")
        end

        local remote = {ownerKey = "alt", recipeId = recipe.id, itemID = 233964, quantity = 2}
        local routes = {{characterKey = ns.state.characterKey, recipeId = recipe.id, yield = 2, yieldMax = 5}}
        ns.NetworkRecipes.Snapshot = function() return {byItem = {[233964] = routes}} end
        assert(ui.QueueTooltipOutput({remote = remote}) == nil, "Another crafter's queue cannot use the active crafter's yield")
        routes[2] = {characterKey = remote.ownerKey, recipeId = remote.recipeId, yield = 1, yieldMax = 9,
            outputObservation = {quantity = 4}, outputProfile = {masteryActive = false, masteryQuestID = 82090}}
        perCraft, remaining, graph = ui.QueueTooltipOutput({remote = remote})
        assert(perCraft == L.queueRecordedPerCraft:format("1") and remaining == nil and graph == nil,
            "The remote tooltip uses the exact owner's observation and does not infer a cast count")
        local _, _, _, details, remoteRange, remoteGraphRange = ui.QueueTooltipOutput({remote = remote})
        local altObservation = L.craftOutputRecorded:format(L.craftOutputMasteryInactive:format(mixology))
            .. "\n" .. L.craftOutputLastCraft:format(4)
        assert(details == altObservation and remoteRange == L.recipeOutputRange:format("1–9")
            and not remoteGraphRange, "The recorded result and the exact owner's per-craft range use separate lines")
        remote.rootCraftBatch = {quantity = 7, casts = 2}
        row.line = {remote = remote}
        row:Fire("OnEnter")
        assert(hasLine(altObservation .. "\n" .. L.queueLastRecordedCraftBatch:format(7, 2)),
            "The Account tooltip shows the order's saved batch separately from recipe history")
        row:Fire("OnLeave")
        routes[2].outputProfile = nil
        local pending = {ownerKey = remote.ownerKey, recipeId = recipe.id, itemID = remote.itemID, quantity = 10,
            requestedCasts = 5, bonusPolicy = "minimum", current = true}
        local pendingLine = {remote = pending, remoteMembers = {pending}}
        local _, pendingRemaining, _, _, _, pendingRange = ui.QueueTooltipOutput(pendingLine)
        assert(pendingRemaining == L.queueRemainingCraftOutput:format(5, "5") and pendingRange == "5–45"
            and ui.QueueYieldSettingsText(pendingLine) == L.orderCastsRequested:format(5) .. "\n" .. L.orderKeepMinimum,
            "The pending alt tooltip uses its explicit cast count and policy even when the recorded minimum changed")
        row.line = pendingLine
        row:Fire("OnEnter")
        assert(hasLine(L.graphBatchOutput:format("5–45")),
            "A pending request shows its possible batch output before there is an accepted material tree")
        row:Fire("OnLeave")
        local inputs, choices = recipe.reagents, recipe.reagentChoices
        local complete, learned = recipe.completeness, recipe.learned
        recipe.reagents, recipe.reagentChoices = {{itemID = 300, quantity = 3}}, nil
        recipe.completeness, recipe.learned, recipe.yield = "complete", true, 1
        local groupMaterials = ui.QueueGroupMaterials({networkKey = "same-output", jobs = {first}, remoteMembers = {pending}})
        assert(groupMaterials and groupMaterials:find(L.queueRowTitle:format(15, GetItemInfo(300)), 1, true),
            "Grouped reagent counts multiply by five requested casts even when the item total no longer matches")
        recipe.reagents, recipe.reagentChoices = inputs, choices
        recipe.completeness, recipe.learned, recipe.yield = complete, learned, 2

        remote.remainingRootCasts, routes[2].yield, routes[2].yieldMax = 1, 2, 5
        remote.tree = {itemID = remote.itemID, source = "Make", required = 2,
            children = {{itemID = 200, source = "Make", required = 1,
                craftOutputs = {{casts = 1, minimum = 2, maximum = 5}}}}}
        row.line = {remote = remote}
        row:Fire("OnEnter")
        assert(panel.graph.cards[1].count:GetText() == "2–5" and panel.graph.cards[2].count:GetText() == "2–5",
            "An alt's embedded graph uses its own recorded craft ranges and known remaining casts")
        row:Fire("OnLeave")
        remote.rootOutputForecast = {recipeId = recipe.id, outputItemID = remote.itemID, yield = 2, yieldMax = 5,
            outputMastery = {masteryActive = true, masteryQuestID = 82090}}
        local catalogWithRoutes = ns.NetworkRecipes.Snapshot
        ns.NetworkRecipes.Snapshot = function() return {byItem = {}} end
        local recordedYield, _, _, recordedMastery = ui.QueueTooltipOutput({remote = remote})
        local recordedLine = L.craftOutputRecorded:format(masteryLine)
        assert(recordedYield == L.queueRecordedPerCraft:format("2") and recordedMastery:find(recordedLine, 1, true),
            "The accepted owner's known mastery survives a missing live Account recipe row")
        ns.NetworkRecipes.Snapshot = catalogWithRoutes
        remote.rootOutputForecast.outputMastery = nil
        remote.remainingRootCasts = 2
        routes[2].yieldMax = routes[2].yield
        row:Fire("OnEnter")
        assert(panel.graph.cards[1].count:GetText() == "4–10" and hasLine(L.recipeOutputRange:format("2–5")),
            "An alt's minimum-only catalog row preserves its own accepted maximum")
        row:Fire("OnLeave")
        routes[2].yield, routes[2].yieldMax = 1, 3
        row:Fire("OnEnter")
        assert(panel.graph.cards[1].count:GetText() == "4–10"
            and hasLine(L.queueRemainingCraftOutput:format(2, "4") .. "\n" .. L.queueYieldChanged),
            "A changed alt yield is disclosed while the graph keeps the recorded plan's exact counts")
        row:Fire("OnLeave")
        routes[2] = nil
        row:Fire("OnEnter")
        assert(panel.graph.cards[1].count:GetText() == "4–10" and panel.graph.cards[2].count:GetText() == "2–5",
            "The alt's saved root forecast supplies the same range before its catalog loads")
        row:Fire("OnLeave")
        remote.rootOutputForecast.outputItemID = 99999
        assert(ui.QueueTooltipOutput({remote = remote}) == nil, "A saved forecast for a different output is ignored")
        remote.remainingRootCasts = 3
        remote.rootOutputForecast = {recipeId = remote.recipeId, outputItemID = remote.itemID,
            batch = {casts = 3, minimum = 7, maximum = 14}}
        row:Fire("OnEnter")
        assert(panel.graph.cards[1].count:GetText() == "7–14" and hasLine(L.queueRemainingBatchRange:format(3, "7–14")),
            "The alt's tooltip and graph use the recorded total for mixed yields")
        row:Fire("OnLeave")
        remote.remainingRootCasts = 2
        assert(ui.QueueTooltipOutput({remote = remote}) == nil, "A stale batch total cannot supply a different cast count")
        remote.rootOutputForecast.mixed = true
        routes[2] = {characterKey = remote.ownerKey, recipeId = remote.recipeId, yield = 2, yieldMax = 5}
        local _, unresolved, _, _, unavailableRange, unknownBadge = ui.QueueTooltipOutput({remote = remote})
        assert(unresolved == L.queueRemainingCraftOutput:format(2, L.unknown)
            and not unavailableRange and unknownBadge == "?",
            "The alt's current per-cast catalog cannot fill a mixed order's unknown total")

        do
            remote.jobID, remote.remainingRootCasts = 31, 2
            remote.rootOutputForecast = {recipeId = remote.recipeId, outputItemID = remote.itemID, yield = 2, yieldMax = 5}
            local secondRemote = {ownerKey = remote.ownerKey, recipeId = remote.recipeId, itemID = remote.itemID,
                jobID = 32, quantity = 3, remainingRootCasts = 1, rootOutputForecast = {
                    recipeId = remote.recipeId, outputItemID = remote.itemID, yield = 3, yieldMax = 4,
                }}
            local grouped = {remote = remote, remoteMembers = {remote, secondRemote}}
            routes[2].yieldMax = 9
            local perCraft, total, rootCount, _, groupedRange, graphBadge = ui.QueueTooltipOutput(grouped)
            assert(not perCraft and total == L.queueRemainingCraftOutput:format(3, "7") and rootCount == "4"
                and groupedRange == L.queueGroupRecordedRange:format(3, "7–14") and graphBadge == "4–10",
                "The grouped Account tooltip uses accepted totals and keeps the selected order's own recorded range")
            row.line = grouped
            row:Fire("OnEnter")
            assert(panel.graph.cards[1].count:GetText() == "4–10" and hasLine(groupedRange))
            row:Fire("OnLeave")

            local secondForecast = secondRemote.rootOutputForecast
            secondRemote.remainingRootCasts = 2
            secondRemote.rootOutputForecast = {recipeId = remote.recipeId, outputItemID = remote.itemID,
                mixed = true, batch = {casts = 2, minimum = 5, maximum = 8}}
            local _, _, _, _, mixedRange = ui.QueueTooltipOutput(grouped)
            assert(mixedRange == L.queueGroupRecordedRange:format(4, "9–18"),
                "A saved mixed batch adds its total once alongside a homogeneous request")
            secondRemote.remainingRootCasts, secondRemote.rootOutputForecast = 1, secondForecast

            remote.remainingRootCasts = 0
            local _, oneRemaining, _, _, oneRange, completedBadge = ui.QueueTooltipOutput(grouped)
            assert(oneRemaining == L.queueRemainingOneCraftOutput:format("3")
                and oneRange == L.recipeOutputRange:format("3–4") and completedBadge == "0",
                "Completed casts contribute zero and the graph still represents the completed request")
            remote.remainingRootCasts = 2

            secondRemote.rootOutputForecast.yieldMax, secondRemote.rootOutputForecast.unboundedBonus = nil, true
            local _, _, _, _, uncapped = ui.QueueTooltipOutput(grouped)
            assert(uncapped == L.queueGroupRecordedRange:format(3, "7+"),
                "An uncapped saved member does not acquire another member's finite cap")
            secondRemote.rootOutputForecast.yieldMaxBeforeBonus = 5
            local _, _, _, _, withBaseline, baselineBadge = ui.QueueTooltipOutput(grouped)
            assert(withBaseline == uncapped .. "\n" .. L.queueRemainingBatchBeforeBonus:format(3, "7–15")
                and baselineBadge == "4–10",
                "The grouped tooltip retains the known total before bonuses without changing the selected graph")
            secondRemote.remainingRootCasts = 2
            secondRemote.rootOutputForecast = {recipeId = remote.recipeId, outputItemID = remote.itemID,
                mixed = true, batch = {casts = 2, minimum = 5, unboundedBonus = true, maximumBeforeBonus = 8}}
            local _, _, _, _, mixedBaseline = ui.QueueTooltipOutput(grouped)
            assert(mixedBaseline == L.queueGroupRecordedRange:format(4, "9+") .. "\n"
                .. L.queueRemainingBatchBeforeBonus:format(4, "9–18"),
                "The saved mixed batch contributes the verified range for exactly its remaining casts")
            secondRemote.jobID, secondRemote.remainingRootCasts, secondRemote.requestedCasts = nil, nil, 1
            secondRemote.quantity = 2
            secondRemote.rootOutputForecast = {recipeId = secondRemote.recipeId, outputItemID = secondRemote.itemID,
                yield = 2, yieldMax = 5}
            local _, pendingTotal, _, _, pendingRange, pendingBadge = ui.QueueTooltipOutput(grouped)
            assert(pendingTotal == L.queueRemainingCraftOutput:format(3, "6")
                and pendingRange == L.queueGroupRecordedRange:format(3, "6–15") and pendingBadge == "4–10",
                "A pending cast request with a verified forecast contributes its own output range")
            local _, _, _, _, requestedRange, requestedBadge = ui.QueueTooltipOutput({remote = secondRemote})
            assert(requestedRange == L.recipeOutputRange:format("2–5") and requestedBadge == "2–5",
                "A single pending request displays its recorded range after the crafter's catalog changes")
            secondRemote.rootOutputForecast = nil
            local _, incomplete, _, _, unknownRange, keptBadge = ui.QueueTooltipOutput(grouped)
            assert(incomplete == L.queueRemainingCraftOutput:format(3, L.unknown) and not unknownRange and keptBadge == "4–10",
                "A pending cast request without a verified forecast contributes its count and leaves combined yield unknown")
            secondRemote.requestedCasts = nil
            local _, pending = ui.QueueTooltipOutput(grouped)
            assert(pending == L.queueGroupOutputUnknown,
                "A pending item request does not infer a cast count from the crafter's current catalog")
            secondRemote.jobID, secondRemote.remainingRootCasts, secondRemote.ownerKey = 32, 1, "other-crafter"
            local _, foreignGroup = ui.QueueTooltipOutput(grouped)
            assert(foreignGroup == L.queueGroupOutputUnknown, "The grouped forecast cannot borrow another crafter's record")

            local localJob, localRoot = queuedFlask("partially-accepted-group", 2, 0)
            localRoot.yield, localRoot.yieldMax = 2, 5
            secondRemote.jobID, secondRemote.remainingRootCasts, secondRemote.requestedCasts = nil, nil, 4
            local _, localGroup, _, _, localGroupRange, localBadge =
                ui.QueueTooltipOutput({job = localJob, jobs = {localJob}, remoteMembers = {secondRemote}})
            assert(localGroup == L.queueRemainingCraftOutput:format(6, L.unknown) and not localGroupRange and localBadge == "4–10",
                "A mixed local and pending row retains the selected FlowCraft graph and discloses the unknown combined yield")

            local profile, maximum = recipe.outputProfile, recipe.yieldMax
            recipe.yield, recipe.yieldMax, recipe.outputProfile = 1, 3, nil
            local _, changedGroup, _, _, _, changedBadge =
                ui.QueueTooltipOutput({job = localJob, jobs = {localJob}, remoteMembers = {secondRemote}})
            local _, _, _, _, _, workbenchBadge = ui.QueueTooltipOutput({job = localJob})
            assert(changedGroup == L.queueRemainingCraftOutput:format(6, L.unknown) .. "\n" .. L.queueYieldChanged
                and changedBadge == "2–6" and changedBadge == workbenchBadge,
                "A grouped tooltip mirrors the live local FlowCraft graph and retains the changed-yield notice")
            recipe.yield, recipe.yieldMax, recipe.outputProfile = 2, maximum, profile

            local previousTarget, previousOwner = ns.target, recipe.characterKey
            ns.target, recipe.characterKey = "era", ns.state.characterKey
            localRoot.yieldMax, localRoot.status = 2, "pending"
            local pending = {ownerKey = localJob.characterKey, recipeId = recipe.id, itemID = recipe.outputItemID,
                requestedCasts = 4, quantity = 8, rootOutputForecast = {recipeId = recipe.id,
                    outputItemID = recipe.outputItemID, yield = 2, yieldMax = 5}}
            local combined = {job = localJob, jobs = {localJob}, remoteMembers = {pending}}
            local _, total, _, _, currentRange, currentBadge = ui.QueueTooltipOutput(combined)
            assert(total == L.queueRemainingCraftOutput:format(6, "12") and currentBadge == "4–10"
                and currentRange == L.queueGroupRecordedRange:format(6, "12–30") and localRoot.yieldMax == 2,
                "A grouped tooltip combines the same verified local range as its selected graph with a pending recorded range")
            localRoot.status = "in_flight"
            local _, _, _, _, inFlightRange = ui.QueueTooltipOutput(combined)
            assert(inFlightRange == L.queueGroupRecordedRange:format(6, "12–24"),
                "Work already submitted still contributes its accepted range")
            do (function()
                local previousBuild = ns.state.clientBuild
                ns.state.clientBuild, localRoot.professionId = 70576, 171
                localRoot.evidence = {batch = 1, maxYield = 5, clientBuild = 70576, sessionGeneration = 1,
                    recipeId = localRoot.recipeId, professionId = localRoot.professionId}
                local _, _, _, _, issuedRange, issuedBadge = ui.QueueTooltipOutput(combined)
                assert(issuedRange == L.queueGroupRecordedRange:format(6, "12–27") and issuedBadge == "4–7"
                    and localRoot.yieldMax == 2,
                    "Only the issued cast uses the verified submission cap alongside saved pending work")
                localRoot.evidence.carriedProgress = 1
                local _, _, _, _, progressedRange, progressedBadge = ui.QueueTooltipOutput(combined)
                assert(progressedRange == L.queueGroupRecordedRange:format(5, "10–22") and progressedBadge == "2",
                    "A visible result removes its submission cap from the remaining forecast")
                localRoot.evidence.carriedProgress, localRoot.evidence.uncappedYield = nil, true
                local _, _, _, _, openRange, openBadge = ui.QueueTooltipOutput(combined)
                assert(openRange == L.queueGroupRecordedRange:format(6, "12+") and openBadge == "4",
                    "An unverified submission ceiling cannot become a finite cap or guarantee a bonus")
                localRoot.evidence.carriedProgress, localRoot.evidence.clientBuild = nil, 99999
                local _, _, _, _, foreignRange = ui.QueueTooltipOutput(combined)
                assert(foreignRange == inFlightRange, "A different client build cannot supply an attempt's range")
                ns.state.clientBuild = previousBuild
            end)() end
            ns.target, recipe.characterKey = previousTarget, previousOwner
        end
    end

    do
        local recipe = ns.Catalog.Get(11)
        local previousProfile, previousDaily, previousReceipt = recipe.outputProfile, ns.Catalog.GetDailySideOutput,
            ns.Catalog.GetLastCraftOutput
        recipe.outputProfile = {dailySideOutput = "potion"}
        ns.Catalog.GetDailySideOutput = function(kind)
            assert(kind == "potion")
            return 212945, 5
        end
        ns.Catalog.GetLastCraftOutput = function() end
        local job = {rootRecipeId = recipe.id, rootItemID = recipe.outputItemID,
            characterKey = ns.state.characterKey, build = tostring(ns.state.build), tasks = {}}
        local _, _, _, details = ui.QueueTooltipOutput({job = job})
        assert(details:find("Bulk Production observed this reset: 5", 1, true))
        job.characterKey = "another-crafter"
        local _, _, _, foreignDetails = ui.QueueTooltipOutput({job = job})
        assert(not foreignDetails or not foreignDetails:find("observed this reset", 1, true),
            "queue rows never expose the active character's Bulk Production to another owner")
        recipe.outputProfile, ns.Catalog.GetDailySideOutput, ns.Catalog.GetLastCraftOutput = previousProfile,
            previousDaily, previousReceipt
    end

    do
        local recipe = {id = 1226171, outputItemID = 242275, outputKind = "item", yield = 2, yieldMax = 2,
            outputProfile = {skillOutput = {skillLineID = 2908, rank = 60, maxRank = 100}}}
        local lookup = ns.Catalog.Get
        local receipt = ns.Catalog.GetLastCraftOutput
        ns.Catalog.Get = function(id) if id == recipe.id then return recipe end return lookup(id) end
        ns.Catalog.GetLastCraftOutput = function()
            return {quantity = 5, baseQuantity = 2, multicraft = 3, skill = {rank = 60, maxRank = 100}}
        end
        local root = {recipeId = recipe.id, outputItemID = recipe.outputItemID, executions = 2, completedExecutions = 1,
            yield = recipe.yield, yieldMax = recipe.yieldMax}
        local job = {rootRecipeId = recipe.id, rootItemID = recipe.outputItemID, tasks = {root}}
        local perCraft, remaining, graph, details = ui.QueueTooltipOutput({job = job})
        assert(perCraft == L.queueEstimatedPerCraft:format("2")
            and remaining == L.queueRemainingOneServingEstimate:format("2") and graph == "2")
        assert(details:find("2 from the craft and 3 extra from Multicraft", 1, true)
            and details:find("Cooking skill at that craft: 60/100", 1, true))
        ns.Catalog.Get, ns.Catalog.GetLastCraftOutput = lookup, receipt
    end

    issecretvalue = originalSecretCheck
    GameTooltip, GameTooltip_InsertFrame, IsShiftKeyDown = previousTip, previousInsert, previousShift
end

for _, action in ipairs({"craftOne", "craftAll", "queueAll"}) do
    local submitted, hardwareClick, attemptedOutsideClick = {}, false, false
    local stockRecipe, rootRecipe
    local ns, clock, event, flush, stock = harness("era", function(fixture)
        fixture.state.build, fixture.state.clientBuild = 11509, 70576
        rootRecipe, stockRecipe = fixture.Catalog.Get(11), fixture.Catalog.Get(22)
        local function setFlask(recipe, name, spellID, itemID, reagents)
            recipe.name, recipe.legacy, recipe.legacySpellID, recipe.outputItemID = name, true, spellID, itemID
            recipe.yield, recipe.yieldMax, recipe.reagents = 2, 5, reagents
            recipe.professionId = 5
        end
        setFlask(stockRecipe, "Flask of Supreme Power", 17637, 13512, {{itemID = 13463, quantity = 30},
            {itemID = 13465, quantity = 10}, {itemID = 13468, quantity = 1}, {itemID = 8925, quantity = 1}})
        setFlask(rootRecipe, "Flask of Ancient Knowledge", 1213546, 233964, {{itemID = 13512, quantity = 1},
            {itemID = 16203, quantity = 1}, {itemID = 234011, quantity = 1}, {itemID = 8925, quantity = 1}})
        fixture.Catalog.Snapshot().byOutput = {[stockRecipe.outputItemID] = {stockRecipe.id},
            [rootRecipe.outputItemID] = {rootRecipe.id}}
        fixture.Catalog.ResolveLive = function(recipe) return recipe.id == rootRecipe.id and 1 or 2 end
        TradeSkillFrame.selectedSkill = 1
        TradeSkillFrame_SetSelection = function(index) TradeSkillFrame.selectedSkill = index end
        GetTradeSkillSelectionIndex = function() return TradeSkillFrame.selectedSkill end
        fixture.InventoryAdapter.GetStatus = function()
            return {ready = true, reliable = true, source = "builtin", sourceGeneration = 1}
        end
        fixture.InventoryAdapter.Start = function() end
        fixture.Clients.Resolve = function(_, recipe)
            return {kind = "classic", index = fixture.Catalog.ResolveLive(recipe), choice = recipe.reagents, maxYield = 5}
        end
        fixture.Clients.Craft = function(task, live, count, authorize)
            if not hardwareClick then attemptedOutsideClick = true end
            assert(hardwareClick, "asynchronous settlement cannot press Classic Create")
            assert(authorize(count), "persist the selected queue operation before dispatch")
            TradeSkillFrame_SetSelection(live.index)
            submitted[#submitted + 1] = {task = task, count = count}
            return true, nil, count
        end
        LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create %sx%d."
        loadModule(fixture, "Execution")
    end)

    local ui, readyEvents = ns.UI, {}
    ns:On("CRAFT_CHAIN_READY", function(_, job, task)
        readyEvents[#readyEvents + 1] = {job = job, task = task}
    end)
    local function click(button)
        assert(button:IsEnabled())
        hardwareClick = true
        button:Fire("OnClick", "LeftButton")
        hardwareClick = false
        flush()
    end
    local function finish(recipe, produced, line)
        local guid = "flask-fixture-" .. line
        startCast(clock, event, guid, 4, recipe.legacySpellID, recipe.name)
        clock.now, clock.cast = clock.now + 4, nil
        for _, reagent in ipairs(recipe.reagents) do
            stock[reagent.itemID] = stock[reagent.itemID] - reagent.quantity
        end
        stock[recipe.outputItemID] = (stock[recipe.outputItemID] or 0) + produced
        local link = ("|Hitem:%d|h[%s]|h"):format(recipe.outputItemID, recipe.name)
        event("CHAT_MSG_LOOT", ("You create %sx%d."):format(link, produced), "", "", "", "", "",
            0, 0, "", 0, line, "")
        event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, recipe.legacySpellID)
        event("BAG_UPDATE_DELAYED")
        flush()
    end
    stock[13512], stock[233964] = 0, 0
    stock[13463], stock[13465], stock[13468], stock[8925] = 90, 30, 3, 8
    stock[16203], stock[234011] = 5, 5
    assert(ui.selectedRecipeId == rootRecipe.id)
    if action == "craftOne" then
        ui.saved.quantityMode = "Crafts"
        ui.quantity:SetText("5")
    else
        ui.quantity:SetText("10")
    end
    flush()
    click(ui[action])
    local job = assert(ui.job)
    assert(job.rootRecipeId == rootRecipe.id and #ns.Queue.GetJobs() == 1)
    if action == "craftOne" then
        assert(job.goal.requestedCasts == 5, "an explicit cast count survives the prerequisite result")
    end
    if action == "queueAll" then
        assert(#submitted == 0 and not ui.chainReady, "Queue All saves the chain without issuing a craft")
        click(ui.process)
    end
    assert(#submitted == 1 and submitted[1].task.recipeId == stockRecipe.id and submitted[1].count == 1,
        "the first click submits only the prerequisite batch")
    finish(stockRecipe, 5, 32001)
    assert(#submitted == 1 and not attemptedOutsideClick and job.status == "queued" and ui.job == job,
        "the bonus makes the next batch available without crafting from an event")
    if action == "queueAll" then
        assert(not ui.chainReady and #readyEvents == 0, "an independently processed queue does not enter Create continuation")
        click(ui.process)
    else
        assert(ui.chainReady and ui.craftOne:GetText() == ns.L.orderContinueCraft and #readyEvents == 1
            and readyEvents[1].job == job and readyEvents[1].task.recipeId == rootRecipe.id
            and readyEvents[1].task.remainingExecutions == 5,
            "Create shows the next exact batch on the current job")
        click(ui[action])
    end
    local root = submitted[2] and submitted[2].task
    assert(#submitted == 2 and root and root.recipeId == rootRecipe.id and submitted[2].count == 5
        and root.executions == 5 and #ns.Queue.GetJobs() == 1 and ui.job == job,
        "the next physical click submits all five remaining casts from the same queued job")
    for i = 1, 5 do finish(rootRecipe, 2, 32001 + i) end
    assert(job.status == "complete" and root.completedExecutions == 5 and stock[13512] == 0 and stock[233964] == 10
        and stock[13463] == 60 and #submitted == 2 and not attemptedOutsideClick and not ui.chainReady,
        "the complete chain uses one Supreme Power cast and five Ancient Knowledge casts")
end

do
    assert(loadfile("Tests/ui_fixture.lua"))()
    local now = 100
    GetTime = function() return now end
    local batch = {total = 6, completed = 1, name = "Test Elixir", secondsPerCraft = 4,
        cast = {guid = "craft-bar", startTimeMs = 100000, endTimeMs = 104000}}
    local ns = {Execution = {GetActiveBatch = function() return batch end}}
    assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", ns)
    assert(loadfile("FluxCraft/CraftBatch.lua"))("FluxLogistics", ns)
    local owner = ns.CraftBatch
    local bar = owner.CreateBar(CreateFrame("Frame"))
    function bar:GetValue() return self.value end
    local valueWrites, barVisibilityWrites, sparkVisibilityWrites = 0, 0, 0
    local writeValue, showBar, showSpark = bar.SetValue, bar.SetShown, bar.spark.SetShown
    function bar:SetValue(value)
        valueWrites = valueWrites + 1
        writeValue(self, value)
    end
    function bar:SetShown(shown)
        barVisibilityWrites = barVisibilityWrites + 1
        showBar(self, shown)
    end
    function bar.spark:SetShown(shown)
        sparkVisibilityWrites = sparkVisibilityWrites + 1
        showSpark(self, shown)
    end

    local snapshot = owner.GetProgress()
    now = 100.04
    bar:Fire("OnUpdate", 0.04)
    assert(valueWrites == 0 and bar.value == 1, "the regular visible bar keeps its original cadence")
    now = 100.08
    bar:Fire("OnUpdate", 0.04)
    assert(valueWrites == 1 and bar.value > 1 and bar.value < 2 and bar.spark:IsShown(),
        "the regular visible bar paints fractional cast progress")
    assert(owner.GetProgress() ~= snapshot and snapshot.value == 1,
        "public progress snapshots remain independent of timer refreshes")
    local expectedText = ns.L.craftBatchCount:format(1, 6) .. "  Test Elixir"
    assert(bar.caption:GetText() == expectedText and bar.eta:GetText() == owner.GetTimeText(owner.GetProgress()))

    bar:SetWidth(214)
    bar:Fire("OnUpdate", 0.08)
    assert(bar.caption:GetText() == ns.L.craftBatchShortCount:format(1, 6),
        "crossing the compact bar width still changes the caption")
    assert(valueWrites == 1 and barVisibilityWrites == 0 and sparkVisibilityWrites == 0,
        "a stable sample avoids writing unchanged fill and visibility")

    batch.completed, batch.waiting = batch.total, true
    owner.Refresh()
    assert(bar.value == batch.total and bar.eta:GetText() == ns.L.craftBatchFinishing
        and not bar.spark:IsShown() and bar:IsShown(), "the receipt wait remains visible immediately")
    local waitValueWrites, waitSparkWrites = valueWrites, sparkVisibilityWrites
    bar:Fire("OnUpdate", 0.08)
    assert(valueWrites == waitValueWrites and sparkVisibilityWrites == waitSparkWrites and barVisibilityWrites == 0,
        "the receipt wait avoids duplicate fill and visibility writes")

    bar.value, bar.shown, bar.spark.shown = 0, false, true
    bar.caption:SetText("changed caption")
    bar.eta:SetText("changed timer")
    owner.Refresh()
    assert(bar.value == batch.total and bar:IsShown() and not bar.spark:IsShown()
        and bar.caption:GetText() == ns.L.craftBatchShortCount:format(6, 6)
        and bar.eta:GetText() == ns.L.craftBatchFinishing, "refresh repairs widget state changed externally")
    batch = nil
    owner.Refresh()
    assert(not bar:IsShown(), "finishing the owned batch immediately hides the bar")
end

print("Aggregate craft progress, ETA, native results and Flowcraft handoffs passed")
