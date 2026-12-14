-- Load the real addon manifest in order. The desktop fixture supplies only the
-- widget and owner surfaces needed by the addon. No test addon code is in the TOC.
local folder = arg[1] or "."
local packageTarget = arg[2]
local expected = {
    forever = {version = "1.60.1", build = "71139", interface = 16001},
    classic = {version = "5.5.4", build = "70631", interface = 50504},
    anniversary = {version = "2.5.6", build = "70577", interface = 20506},
    era = {version = "1.15.9", build = "70576", interface = 11509},
}
local wrathReference = {
    {version = "3.4.3", build = "54261", interface = 30403},
    {version = "3.4.5", build = "63697", interface = 30405},
}
assert(not packageTarget or packageTarget == "retail" or expected[packageTarget], "unknown package target")

local function stationDiagnostic()
    local originalPrint, lines = print, {}
    print = function(line) lines[#lines + 1] = line end
    local ok, err = pcall(SlashCmdList.FLUXLOGISTICS, "station")
    print = originalPrint
    assert(ok, err)
    return table.concat(lines, "\n")
end

local function readManifest(name)
    local files, interfaces, savedCharacter, requiresFluxUI = {}, {}, {}, false
    for line in io.lines(folder .. "/" .. name) do
        local list = line:match("^## Interface:%s*(.+)$")
        if list then
            for number in list:gmatch("%d+") do interfaces[tonumber(number)] = true end
        end
        local saved = line:match("^## SavedVariablesPerCharacter:%s*(.+)$")
        if saved then
            for name in saved:gmatch("[%w_]+") do savedCharacter[name] = true end
        end
        if line:match("^## Dependencies:%s*_FluxUI%s*$") then requiresFluxUI = true end
        local path = line:match("^%s*([^#%s].-)%s*$")
        if path then
            assert(not path:match("^Disenchant"), "a client manifest still loads the retired module")
            files[#files + 1] = path:gsub("\\", "/")
            assert(not path:match("Tests"), "test source is declared in the runtime TOC")
        end
    end
    return files, interfaces, savedCharacter, requiresFluxUI
end

local function checkManifest(name, target)
    local files, interfaces, savedCharacter, requiresFluxUI = readManifest(name)
    assert(requiresFluxUI, "FluxUI must remain a mandatory TOC dependency")
    assert(savedCharacter.FluxLogisticsCharDB and savedCharacter.FluxCraftCharDB
        and savedCharacter.FluxLogisticsAuctionSalesDB, "the workbench and auction notices require character storage")
    local retail = not target or target == "retail"
    assert((interfaces[120105] == true) == retail and (interfaces[120107] == true) == retail,
        "TOC Retail interfaces do not match the target")
    interfaces[120105], interfaces[120107] = nil, nil
    for flavor, info in pairs(expected) do
        assert((interfaces[info.interface] == true) == (not target or target == flavor),
            "TOC " .. flavor .. " interface does not match the target")
        interfaces[info.interface] = nil
    end
    for _, info in ipairs(wrathReference) do
        assert((interfaces[info.interface] == true) == (target == nil),
            "Only the source manifest declares the two historical Wrath interfaces")
        interfaces[info.interface] = nil
    end
    assert(not next(interfaces), "TOC advertises an unexpected interface")
    assert(files[1] == "FluxCraft/Target.lua", "check the client before registering runtime services")
    assert(files[2] == "FluxCraft/Locale.lua" and files[3] == "FluxCraft/AuctionSales.lua",
        "auction sale messages must load after their locale catalog")
    local modules = {}
    for position, path in ipairs(files) do
        assert(not modules[path], "manifest declares a module twice: " .. path)
        modules[path] = position
        assert(loadfile(folder .. "/" .. path))
    end
    local init = assert(modules["FluxCraft/Init.lua"])
    assert(modules["FluxCraft/MailStorageBridge.lua"] == init + 1, "the owner bridge must follow companion initialization")
    for path in pairs(modules) do
        assert(not path:match("^FluxCraft/MailStorage") or path == "FluxCraft/MailStorageBridge.lua",
            "the companion no longer loads a physical Mail Storage implementation")
    end
    local tools = assert(modules["FluxCraft/ClassicToolRequirements.lua"])
    local stations = assert(modules["FluxCraft/ClassicStationRequirements.lua"])
    local catalog = assert(modules["FluxCraft/Catalog.lua"])
    local execution = assert(modules["FluxCraft/Execution.lua"])
    local ui = assert(modules["FluxCraft/UI.lua"])
    local enchant = assert(modules["FluxCraft/Enchanting.lua"])
    assert(init < tools and tools < stations and stations < catalog and catalog < modules["FluxCraft/Clients.lua"]
        and modules["FluxCraft/Planner.lua"] < execution and modules["FluxCraft/Queue.lua"] < execution
        and execution < ui and ui < enchant, "the workbench and enchanting must load after their adapters")
    return files
end

local files = checkManifest("FluxLogistics.toc", packageTarget)
local retailFiles
if not packageTarget then
    retailFiles = checkManifest("FluxLogistics_Standard.toc", "retail")
    assert(table.concat(retailFiles, "\n") == table.concat(files, "\n"),
        "source and Retail release manifests must load the same files in order")
end

local permittedTemplates = {UIPanelButtonTemplate = true, UIPanelCloseButton = true,
    UICheckButtonTemplate = true, InputBoxTemplate = true, BackdropTemplate = true}

local function checkInlineCraftPreferences(ui)
    local preferences, plan = assert(ui.craftPreferences), ui.plan
    assert(preferences:IsVisible() and preferences:GetParent() == plan:GetParent()
        and plan.points.TOPLEFT[2] < preferences.points.TOPLEFT[2] - preferences:GetHeight(),
        "the inline craft preferences share the workbench and leave room above the graph")
end

local nativeTools = {RequiredTools = "|cffff0000Moonwell|r", RecraftingRequiredTools = "Alchemy Lab"}

local function mockNativeTools(page)
    local form = CreateFrame("Frame", nil, page)
    page.SchematicForm = form
    for field, caption in pairs(nativeTools) do
        local label = form:CreateFontString()
        label.SetTextColor = function(self, r, g, b) self.color = {r, g, b} end
        label:SetTextColor(0.78, 0.68, 0.45)
        label:SetText(caption)
        form[field] = label
    end
end

local function checkNativeTools(page)
    for field, caption in pairs(nativeTools) do
        local label = page.SchematicForm[field]
        assert(label.color and label.color[1] == 0.78 and label.color[2] == 0.68 and label.color[3] == 0.45
            and label:GetText() == caption,
            "native requirement labels retain both their own base tint and stock red markup")
    end
end

local function trackedRecipeRow(tracking, kind, recipeID, itemID)
    for _, row in ipairs(tracking.pane and tracking.pane.rows or {}) do
        if row:IsVisible() and row.kind == kind and row.recipeID == recipeID and (not itemID or row.itemID == itemID) then
            return row
        end
    end
end

local function checkPendingRefresh(ns, dispatch, settleEvents)
    local previousOwner, previousMailbox = FluxAuctionRestock, MailFrame
    local events, actionContext, provider, receiptChanged
    local function record(event)
        if events then events[#events + 1] = event end
    end
    local owner = {}
    owner.RegisterLogisticsCraft = function(current)
        assert(type(current.GetIncoming) == "function" and type(current.GetObservedMail) == "function"
            and type(current.GetMailPlanRevision) == "function" and type(current.GetNetworkIncoming) == "function")
        provider = current
        return true
    end
    owner.IsContextOpen = function(kind) return kind == actionContext end
    owner.Refresh = function() record("paint") end
    local function syncReceipts()
        assert(provider, "receipt aggregation stays with the registered owner")
        record("receipts")
        local changed = receiptChanged
        receiptChanged = nil
        return changed
    end
    owner.RefreshLogistics = function()
        syncReceipts()
        owner.Refresh()
    end
    owner.RefreshLogisticsIfChanged = function()
        if syncReceipts() then owner.Refresh() end
    end
    owner.RefreshCraftProgress = function() record("progress") end
    FluxAuctionRestock = {Followup = owner}
    MailFrame = nil
    dispatch("ADDON_LOADED", "FluxLogistics")
    settleEvents()
    assert(ns.state.ready and provider)

    local automation = ns.NetworkFollowup
    automation.AutoPrepareInBags = function() record("prepare"); return false end
    automation.HasPendingMailPreparation = function() return true end
    local status = {source = "builtin", sourceGeneration = 1, reliable = true, bagGeneration = 0}
    local regions = {regions = {bags = true}}
    local function bagsChanged()
        status.bagGeneration = status.bagGeneration + 1
        ns:Emit("INVENTORY_CHANGED", status, regions)
    end
    local direct = ns.target == "retail" and "receipts,paint" or "paint"
    local function replay(label, expected, trigger)
        events = {}
        trigger()
        settleEvents()
        local actual = table.concat(events, ",")
        assert(actual == expected, label .. " expected " .. expected .. ", got " .. actual)
    end

    local merged = ns.target == "retail" and "prepare,receipts,receipts,paint" or "prepare,receipts,paint"
    replay("new bag observation retains receipt timing and shares the final paint", merged, bagsChanged)
    replay("unchanged generation retains the standalone refresh", "prepare," .. direct, function()
        ns:Emit("INVENTORY_CHANGED", status, regions)
    end)
    replay("changed orders share the final paint", merged, function()
        ns:Emit("NETWORK_ORDERS_CHANGED")
    end)
    replay("plain queued refresh retains its mode after immediate receipt checks", "prepare," .. direct, function()
        dispatch("CURSOR_UPDATE")
        C_Timer.After(0, function()
            assert(ns.target ~= "retail" or table.concat(events, ",") == "prepare,receipts",
                "Retail reconciles stable receipts before a queued observer and leaves paint to the plain refresh")
        end)
        ns:Emit("PROFESSION_CHANGED")
    end)
    if ns.target == "retail" then
        replay("changed receipts publish before intervening queued work", "prepare,receipts,paint,observe,paint", function()
            receiptChanged = true
            dispatch("CURSOR_UPDATE")
            C_Timer.After(0, function()
                assert(receiptChanged == nil and events[3] == "paint", "changed receipts publish immediately")
                record("observe")
            end)
            ns:Emit("PROFESSION_CHANGED")
        end)
        local refreshIfChanged = owner.RefreshLogisticsIfChanged
        owner.RefreshLogisticsIfChanged = nil
        replay("older owners retain the immediate full receipt refresh",
            "prepare,receipts,paint,receipts,paint", bagsChanged)
        owner.RefreshLogisticsIfChanged = refreshIfChanged
    end
    replay("a full refresh that ran earlier cannot cover automation", "receipts,paint,prepare," .. direct, function()
        ns:Emit("PROFESSION_CHANGED")
        bagsChanged()
    end)
    replay("progress-only work cannot cover the full refresh", "prepare," .. direct .. ",progress", function()
        dispatch("CURSOR_UPDATE")
        ns:Emit("CRAFT_PROGRESS")
    end)
    for _, kind in ipairs({"mail", "bank", "vendor"}) do
        actionContext = kind
        replay("open " .. kind .. " keeps native action ordering", "prepare," .. direct .. ",receipts,paint", bagsChanged)
    end
    actionContext = nil
    local contextQuery = owner.IsContextOpen
    owner.IsContextOpen = nil
    replay("unknown native context keeps the existing refresh", "prepare," .. direct .. ",receipts,paint", bagsChanged)
    owner.IsContextOpen = contextQuery

    MailFrame = {IsShown = function() return true end, IsVisible = function() return true end}
    automation.AutoCollectAtMailbox = function() record("collect"); return false end
    automation.AutoStageAtMailbox = function() record("stage") end
    replay("active mailbox automation keeps its own refresh", "collect,stage," .. direct .. ",receipts,paint", function()
        ns:Emit("NETWORK_ORDERS_CHANGED")
    end)
    MailFrame = nil

    local replaced = {Refresh = function() record("replacement") end, RefreshLogistics = function() record("replacement") end}
    FluxAuctionRestock.Followup = replaced
    replay("different owner keeps its own refresh", "prepare,replacement,receipts,paint", bagsChanged)
    FluxAuctionRestock.Followup = owner
    replay("explicit user refresh stays immediate", "paint,paint", function()
        ns:Emit("PROFESSION_CHANGED")
        ns.NetworkUI.RefreshPendingCharacterAction()
        assert(events[1] == "paint", "explicit refresh runs before the queued callback")
    end)
    FluxAuctionRestock, MailFrame = previousOwner, previousMailbox
end

local function run(client, info, enabled, manifestFiles, selectionReadinessOnly)
    dofile("Tests/ui_fixture.lua")
    local baseFrame = CreateFrame
    local frames = {}
    local subscriptions, plannerRegistrations, clientCallbacks = 0, 0, {}
    local gamepad, inCombat = false, false
    InCombatLockdown = function() return inCombat end
    local timers = {}
    C_Timer.After = function(_, callback) timers[#timers + 1] = callback end
    local function settleEvents()
        for _ = 1, 100 do
            if #timers == 0 then return end
            table.remove(timers, 1)()
        end
        error("profession update did not settle")
    end
    GetBuildInfo = function() return info.version, info.build, "Nov 21 2026", info.interface end
    IsLoggedIn = function() return true end
    UnitGUID = function() return "Player-0-C0D3" end
    BackdropTemplateMixin = {}
    geterrorhandler = function()
        return function(errorText) error(errorText, 0) end
    end
    CreateFrame = function(kind, name, parent, template)
        assert(enabled, "unsupported client created a frame")
        assert(not template or permittedTemplates[template], "unknown fixture template " .. tostring(template))
        local widget = baseFrame(kind, name, parent, template)
        if kind == "Button" and not widget.IsEnabled then
            widget.IsEnabled = function(self) return self.enabled ~= false end
        end
        if template == "BackdropTemplate" then
            widget.SetBackdrop = function(self, backdrop) self.backdrop = backdrop end
        end
        local register = widget.RegisterEvent
        widget.subscribed = {}
        widget.RegisterEvent = function(self, event)
            self.subscribed[event] = true
            register(self, event)
        end
        widget.UnregisterEvent = function(self, event) self.subscribed[event] = nil end
        widget.RegisterUnitEvent = function(self, event) self:RegisterEvent(event) end
        frames[#frames + 1] = widget
        return widget
    end
    local function dispatch(event, ...)
        for _, frame in ipairs(frames) do
            if frame.subscribed[event] then frame:Fire("OnEvent", event, ...) end
        end
    end
    EventRegistry = {
        RegisterCallback = function(_, event, callback, owner)
            assert(enabled and type(callback) == "function" and type(owner) == "table")
            clientCallbacks[event] = (clientCallbacks[event] or 0) + 1
        end,
    }
    Flux = {
        Inventory = {
            GetCount = function() return 0 end,
            GetSource = function() return "builtin" end,
            IsReady = function() return true end,
            IsReliable = function() return true end,
            GetUniqueItems = function() return {} end,
            Register = function()
                assert(enabled)
                subscriptions = subscriptions + 1
            end,
            Professions = {ListCachedRecipes = function() return {} end},
        },
        RestockPolicy = {
            version = 1,
            RegisterPlanner = function(provider)
                assert(enabled and type(provider.GetCraftMaterialIDs) == "function")
                assert(not next(provider.GetCraftMaterialIDs()), "an empty starting queue must not protect any items")
                plannerRegistrations = plannerRegistrations + 1
            end,
        },
    }
    InputUtil = (client == "forever" or client == "retail")
        and {IsGamepadUIEnabled = function() return gamepad end} or nil
    ProfessionsFrame, TradeSkillFrame, CraftFrame, C_TradeSkillUI = nil, nil, nil, nil
    IsTradeSkillLinked, GetCraftName, GetTradeSkillSelectionIndex = nil, nil, nil
    GetTradeSkillListLink, IsModifiedClick, ChatEdit_InsertLink = nil, nil, nil
    ChatEdit_ChooseBoxForSend, ChatEdit_ActivateChat, ChatEdit_SendText, SendChatMessage, C_ChatInfo = nil, nil, nil, nil, nil
    ChatFrameUtil = nil
    hooksecurefunc, TradeSkillListScrollFrame = nil, nil
    UIPanelWindows, SetUIPanelAttribute, UpdateUIPanelPositions = nil, nil, nil
    HideUIPanel = nil
    GetItemInfoInstant, C_Item, Enum = nil, nil, nil
    AUCTION_CATEGORY_CONSUMABLE, AUCTION_CATEGORY_CONSUMABLES = nil, nil
    TradeSkillCreateButton, CraftCreateButton, TradeSkillRankFrame, CraftRankFrame = nil, nil, nil, nil
    TradeSkillFramePortrait, TradeSkillDetailScrollFrame, TradeSkillInputBox = nil, nil, nil
    TradeSkillHorizontalBarLeft = nil
    GetTradeSkillSubClassFilter, SetTradeSkillSubClassFilter = nil, nil
    GetTradeSkillInvSlotFilter, SetTradeSkillInvSlotFilter = nil, nil
    GetTradeSkillSubClasses, GetTradeSkillInvSlots = nil, nil
    ExpandTradeSkillSubClass, CollapseTradeSkillSubClass = nil, nil
    GetOnlyShowMakeable, TradeSkillOnlyShowMakeable, GetOnlyShowSkillUps, TradeSkillOnlyShowSkillUps = nil, nil, nil, nil
    SetTradeSkillItemLevelFilter, SetTradeSkillItemNameFilter = nil, nil
    GetTradeSkillItemLevelFilter, GetTradeSkillItemNameFilter = nil, nil
    GetCraftDisplaySkillLine, GetNumCrafts, GetCraftInfo, GetCraftItemLink = nil, nil, nil, nil
    CraftIsEnchanting, GetCraftName = nil, nil
    GetCraftNumReagents, GetCraftReagentInfo, GetCraftReagentItemLink, GetCraftSelectionIndex = nil, nil, nil, nil
    GetSpellInfo = nil
    FluxLogisticsDB, FluxLogisticsCharDB = nil, nil
    FluxCraftDB, FluxCraftCharDB = {legacyData = {bookmark = true}}, {bookmark = "retained"}
    SLASH_FLUXLOGISTICS1, SLASH_FLUXLOGISTICS2, SLASH_FLUXLOGISTICSDISENCHANT1 = nil, nil, nil
    if client == "retail" then
        UnitName = function() return "Fixture" end
        GetNormalizedRealmName = function() return "Realm" end
        FluxCraftDB.disenchant = {marks = {{id = 1, state = "ready"}}}
    end
    local ns = {}
    for _, path in ipairs(manifestFiles or files) do
        assert(loadfile(folder .. "/" .. path))("FluxLogistics", ns)
    end
    assert(not ns.Disenchant and not SlashCmdList.FLUXLOGISTICSDISENCHANT)
    if not enabled then
        assert(ns.disabled and not (ns.state and ns.state.ready) and not ns.enchantingTarget)
        assert(not (ns.Enchanting and ns.Enchanting.UseWorkbench) and (not ns.listeners or not next(ns.listeners)) and #frames == 0)
        assert(not SlashCmdList.FLUXLOGISTICS and not FluxLogisticsDB and not FluxLogisticsCharDB)
        assert(subscriptions == 0 and plannerRegistrations == 0)
        assert(next(clientCallbacks) == nil)
        assert(FluxCraftDB.legacyData.bookmark and FluxCraftCharDB.bookmark == "retained")
        return
    end
    assert(ns.target == client and ns.enchantingTarget == client and ns.expectedInterface == info.interface
        and ns.Enchanting and not ns.disabled and not ns.state.ready)
    if client == "forever" or client == "era" or client == "anniversary" then
        local recipe = {professionId = 202, outputItemID = 10577, outputKind = "item"}
        local identity = client == "forever" and "recipeID" or "legacySpellID"
        recipe.legacy = client ~= "forever"
        recipe[identity] = 13240
        assert(ns.CraftOutput.IsVariableRecipe(recipe), "the release manifest loads the audited mortar reload")
        recipe[identity] = 12716
        assert(not ns.CraftOutput.IsVariableRecipe(recipe), "making a new mortar stays an ordinary item craft")
    end
    dispatch("ADDON_LOADED", "UnrelatedAddon")
    assert(not ns.state.ready)
    if client == "forever" then
        -- A UI reload can already have the native profession frame when the
        -- Execution READY listener announces the initial profession.
        ProfessionsFrame = CreateFrame("Frame", nil, UIParent)
        ProfessionsFrame.CraftingPage = CreateFrame("Frame", nil, ProfessionsFrame)
        ProfessionsFrame.CraftingPage:SetFrameLevel(100)
        ProfessionsFrame.CraftingPage.RecipeList = CreateFrame("Frame", nil, ProfessionsFrame.CraftingPage)
        mockNativeTools(ProfessionsFrame.CraftingPage)
        ProfessionsFrame.BookPage = CreateFrame("Frame", nil, ProfessionsFrame)
        ProfessionsFrame.BookPage:Hide()
    end
    if selectionReadinessOnly == "pending-refresh" then
        checkPendingRefresh(ns, dispatch, settleEvents)
        return
    end
    dispatch("ADDON_LOADED", "FluxLogistics")
    assert(ns.state.ready and ns.state.build == info.interface and ns.state.characterKey == "Player-0-C0D3")
    if info.interface == 30403 or info.interface == 30405 then
        local previousBook, previousPlayer, previousKnown, previousQuest = C_SpellBook, IsPlayerSpell, IsSpellKnown, C_QuestLog
        local perk = false
        C_SpellBook, IsSpellKnown = nil, nil
        IsPlayerSpell = function(id) return id == 55534 and perk end
        C_QuestLog = {IsQuestFlaggedCompleted = function() return false end}
        local cut = {legacy = true, legacySpellID = 53834, professionId = 755, learned = true,
            outputKind = "item", outputItemID = 39911, yieldMin = 1, yieldMax = 1}
        local guaranteed = assert(ns.CraftOutput.GetGuaranteedVariableRecipeOutput(cut))
        assert(guaranteed.itemID == 39911 and guaranteed.outputMin == 1 and guaranteed.masteryActive == false)
        perk = true
        local alternate = assert(ns.CraftOutput.GetVariableOutput(cut))
        assert(alternate.perfectionKnown and alternate.candidateItemIDs[2] == 41438
            and not ns.CraftOutput.GetGuaranteedVariableRecipeOutput(cut),
            "the loaded historical adapter must expose and revalidate real Wrath gem outcomes")
        C_SpellBook, IsPlayerSpell, IsSpellKnown, C_QuestLog = previousBook, previousPlayer, previousKnown, previousQuest
    end
    if client == "forever" then
        assert(not ns.state.lastError and ns.UI.saved == FluxLogisticsCharDB.ui and ns.UI.window and ns.UI.graph,
            "early profession notifications must not build a workbench before its saved UI state")
    end
    assert(FluxLogisticsDB.legacyData.bookmark and FluxLogisticsDB.legacyData ~= FluxCraftDB.legacyData)
    assert(FluxLogisticsCharDB.bookmark == "retained")
    assert(type(SlashCmdList.FLUXLOGISTICS) == "function" and SLASH_FLUXLOGISTICS1 == "/fluxlogistics")
    assert(subscriptions == 1 and plannerRegistrations == 1 and not ns.Options)
    local lines = ns.Diagnostics.Lines()
    assert(lines[1]:find(tostring(info.build), 1, true) and lines[2]:find("builtin", 1, true)
        and lines[4]:find("FluxUI bridge 1", 1, true), "loaded diagnostics did not report actual providers and build")
    assert(lines[2]:find("inbox requires FluxUI update", 1, true))
    local inboxObserved = false
    Flux.Inventory.GetSnapshotGeneration = function() return 1 end
    Flux.Inventory.Mail = {GetCount = function() return 0 end, HasObservedInbox = function() return inboxObserved end}
    assert(ns.Diagnostics.Lines()[2]:find("inbox unverified", 1, true))
    inboxObserved = true
    assert(ns.Diagnostics.Lines()[2]:find("inbox verified", 1, true))
    local actualJobs = ns.Queue.GetJobs
    local lastAcquisition = {kind = "auction", status = "confirmed", index = 1, quantity = 3, startedAt = 1}
    ns.Queue.GetJobs = function()
        return {{id = 1, lastAcquisition = lastAcquisition,
            requirements = {{itemID = 123, quantity = 5, remaining = 4, auctionAwaiting = 2}}}}
    end
    local receipt = ns.Diagnostics.Lines()[5]
    assert(receipt:find("1 arrived of 5 needed", 1, true) and receipt:find("2 awaiting mail", 1, true)
        and not receipt:find("recorded by", 1, true), "older receipts must remain readable without claiming a source version")
    lastAcquisition.addonVersion, lastAcquisition.clientBuild = "older-version", "older-build"
    assert(ns.Diagnostics.Lines()[5]:find("recorded by older-version on build older-build", 1, true),
        "a past action keeps its source versions after the addon reloads")
    ns.Queue.GetJobs = actualJobs
    dispatch("PLAYER_LOGIN")
    assert(subscriptions == 1 and plannerRegistrations == 1, "duplicate login initialized services again")

    assert((ns.ClassicToolRequirements ~= nil) == (client ~= "retail" and client ~= "forever"),
        "the client must load its own tool data after selecting its target")
    assert((ns.ClassicStationRequirements ~= nil) == (client ~= "retail" and client ~= "forever"),
        "station data loads only with the Classic profession workbench")

    if client == "retail" then
        assert(ns.AuctionSales and ns.NetworkUI and ns.NetworkOrders and FluxLogisticsDB.disenchant.marks[1].state == "ready",
            "Retail keeps auction notices, Account stock and its archived data")
        for _, module in ipairs({"ClassicProfessionTabs", "ClassicRecipeView", "ClassicRecipeDetails",
            "ClassicLinkedRecipes", "ClassicNativeLayout", "ClassicWorkbenchSkin", "ClassicWindowMove", "ClassicProfessions",
            "ClassicRecipeTracking"}) do
            assert(not ns[module], "Retail loaded a Classic profession module: " .. module)
        end
        local ui = ns.UI
        assert(ui.saved == FluxLogisticsCharDB.ui and not ui.window,
            "Retail waits for Blizzard's load-on-demand profession frame")
        GetProfessions = function() return 1 end
        GetProfessionInfo = function() return "Fixturesmithing", nil, 50, 100, 1, 0, 164 end
        ProfessionsFrame = CreateFrame("Frame", nil, UIParent)
        local page = CreateFrame("Frame", nil, ProfessionsFrame)
        page.RecipeList = CreateFrame("Frame", nil, page)
        mockNativeTools(page)
        ProfessionsFrame.CraftingPage = page
        C_TradeSkillUI = {
            GetBaseProfessionInfo = function() return {professionID = 164, professionName = "Fixturesmithing"} end,
            IsTradeSkillReady = function() return true end,
        }
        dispatch("ADDON_LOADED", "Blizzard_Professions")
        dispatch("TRADE_SKILL_SHOW")
        settleEvents()
        assert(ui.returnButton:IsVisible() and not ui.window:IsVisible(),
            "Retail opens the native recipe window with a Flowcraft toggle")
        checkNativeTools(page)
        ui.returnButton:Fire("OnClick")
        settleEvents()
        assert(ui.window:IsVisible() and ui.window:GetParent() == page and ui.graph.frame:IsVisible(),
            "Retail opens the existing Flowcraft workbench in Blizzard's crafting page")
        checkInlineCraftPreferences(ui)
        page:Hide()
        assert(not ui.window:IsVisible() and not ui.returnButton:IsVisible(),
            "switching away from Blizzard's crafting page hides Flowcraft")
        assert(not ns.state.lastError, ns.state.lastError)
        return
    end

    GetProfessions = function() return 1 end
    GetProfessionInfo = function() return "Fixturesmithing", nil, 50, 100, 1, 0, 5 end
    GetTradeSkillLine = function() return "Fixturesmithing", 50, 100 end
    if client == "forever" then
        C_TradeSkillUI = {
            GetBaseProfessionInfo = function() return {professionID = 5} end,
            IsTradeSkillReady = function() return true end,
        }
    else
        local professions = {
            {name = "Fixturesmithing", rank = 50, maxRank = client == "classic" and 425 or 100,
                id = 164, spell = 2018, texture = 1234,
                recipe = "Fixture Buckle", recipeSpell = 998301, output = 2862, reagent = 2835},
            {name = "Fixturetailoring", rank = 70, maxRank = 150, id = 197, spell = 3908, texture = 2345,
                recipe = "Fixture Bolt", recipeSpell = 2963, output = 2996, reagent = 2589},
            {name = "Fixture Cooking", rank = 30, maxRank = 75, id = 185, spell = 2550, texture = 3456,
                recipe = "Fixture Roast", recipeSpell = 998305, output = 2679, reagent = 2672},
            {name = "Fixture First Aid", rank = 30, maxRank = 75, id = 129, spell = 3273, texture = 4567},
            {name = "Fixture Fishing", rank = 15, maxRank = 75, id = 356, spell = 7620, texture = 5678},
            {name = "Fixture Enchanting", rank = 5, maxRank = 75, id = 333, spell = 7411, texture = 6789},
        }
        local secondSmithingRecipe = {recipe = "Fixture Nail", recipeSpell = 998302, output = 2871, reagent = 2840}
        local otherSmithingRecipe = {recipe = "Fixture Rod", recipeSpell = 998303, output = 2872, reagent = 2841}
        local unclassifiedSmithingRecipe = {recipe = "Fixture Hook", recipeSpell = 998304, output = 2880, reagent = 2842, yield = 2}
        local fallbackRecipes = {
            head = {recipe = "Fixture Hood", recipeSpell = 998101, output = 998201, reagent = 2840},
            robe = {recipe = "Fixture Robe", recipeSpell = 998102, output = 998202, reagent = 2840},
            goods = {recipe = "Fixture Thread", recipeSpell = 998103, output = 998203, reagent = 2840},
            bag = {recipe = "Fixture Cloth Bag", recipeSpell = 998104, output = 998204, reagent = 2840},
            specialtyBag = {recipe = "Fixture Enchanting Bag", recipeSpell = 998106, output = 998206, reagent = 2840},
        }
        local foreignRecipe = {recipe = "Fixture Guild Hood", recipeSpell = 998105, output = 998205, reagent = 2840}
        local consumableRecipes = {
            potion = {recipe = "Fixture Potion", recipeSpell = 998210, output = 998230, reagent = 2840},
            elixir = {recipe = "Fixture Elixir", recipeSpell = 998211, output = 998231, reagent = 2840},
            flask = {recipe = "Fixture Flask", recipeSpell = 998212, output = 998232, reagent = 2840},
            genericElixir = {recipe = "Arcane Elixir", recipeSpell = 11461, output = 9155, reagent = 2840},
            unknown = {recipe = "Fixture Generic Consumable", recipeSpell = 998213, output = 998233, reagent = 2840},
            explicit = {recipe = "Fixture Native Potion", recipeSpell = 998214, output = 998234, reagent = 2840},
        }
        local ownFirst, ownSecond, foreignIndex = 8, 9, 22
        local miscellaneous = MISCELLANEOUS or "Miscellaneous"
        local consumableHeader, nativeConsumableSubgroup = "Fixture Consumables", "Fixture Specialty Draughts"
        if client == "era" then AUCTION_CATEGORY_CONSUMABLE = consumableHeader
        else AUCTION_CATEGORY_CONSUMABLES = consumableHeader end
        local smithingHeaders = {[6] = {"Fixture Armor", "header"}, [7] = {"Fixture Plate", "subheader"},
            [10] = {"Fixture Tools", "header"}, [12] = {miscellaneous, "header"}, [14] = {consumableHeader, "header"},
            [20] = {nativeConsumableSubgroup, "subheader"}}
        local smithingRows = {[1] = unclassifiedSmithingRecipe, [2] = fallbackRecipes.head, [3] = fallbackRecipes.robe,
            [4] = fallbackRecipes.goods, [5] = fallbackRecipes.bag, [ownFirst] = professions[1],
            [ownSecond] = secondSmithingRecipe, [11] = otherSmithingRecipe, [13] = fallbackRecipes.specialtyBag,
            [15] = consumableRecipes.potion, [16] = consumableRecipes.elixir, [17] = consumableRecipes.flask,
            [18] = consumableRecipes.genericElixir, [19] = consumableRecipes.unknown, [21] = consumableRecipes.explicit}
        local itemClass = {Armor = 4, Tradegoods = 7, Container = 1, Consumable = 0}
        Enum = {ItemClass = itemClass}
        INVTYPE_HEAD, INVTYPE_CHEST, INVTYPE_ROBE = "Fixture Head Slot", "Fixture Chest Slot", "Fixture Robe Slot"
        INVTYPE_BAG, SPELL_REAGENTS = "Fixture Bag Slot", "Fixture Reagents"
        local items = {
            [fallbackRecipes.head.output] = {"Fixture Armor Class", "Cloth", "INVTYPE_HEAD", itemClass.Armor},
            [fallbackRecipes.robe.output] = {"Fixture Armor Class", "Cloth", "INVTYPE_ROBE", itemClass.Armor},
            [fallbackRecipes.goods.output] = {"Fixture Trade Goods Class", "Cloth", "", itemClass.Tradegoods},
            [fallbackRecipes.bag.output] = {"Fixture Container Class", "Bag", "", itemClass.Container, 0},
            [fallbackRecipes.specialtyBag.output] = {"Fixture Container Class", "Enchanting Bag", "", itemClass.Container, 3},
            [secondSmithingRecipe.output] = {"Fixture Container Class", "Enchanting Bag", "", itemClass.Container, 3},
            [foreignRecipe.output] = {"Fixture Armor Class", "Cloth", "INVTYPE_HEAD", itemClass.Armor},
            [consumableRecipes.potion.output] = {"Fixture Consumable Class", "Raw Potion", "", itemClass.Consumable, 1},
            [consumableRecipes.elixir.output] = {"Fixture Consumable Class", "Raw Elixir", "", itemClass.Consumable, 2},
            [consumableRecipes.flask.output] = {"Fixture Consumable Class", "Raw Flask", "", itemClass.Consumable, 3},
            [consumableRecipes.genericElixir.output] = {"Fixture Consumable Class", "Raw Generic", "", itemClass.Consumable, 0},
            [consumableRecipes.unknown.output] = {"Fixture Consumable Class", "Raw Generic", "", itemClass.Consumable, 0},
            [consumableRecipes.explicit.output] = {"Fixture Consumable Class", "Raw Potion", "", itemClass.Consumable, 1},
        }
        local coldHeadData = items[fallbackRecipes.head.output]
        items[fallbackRecipes.head.output] = nil
        local function itemInfoInstant(item)
            local id = type(item) == "string" and tonumber(item:match("item:(%d+)") or item) or item
            local info = items[id]
            if info then return id, info[1], info[2], info[3], 12345, info[4], info[5] end
            return id
        end
        if client == "era" then GetItemInfoInstant = itemInfoInstant
        else C_Item = {GetItemInfoInstant = itemInfoInstant} end
        local spellSlots = {professions[1], professions[2], professions[4], professions[5]}
        local cookingLearned, foreignKind, bridgeTest = false, nil, false
        local active, requested
        local casts = 0
        local chat = {editor = {}, activations = 0, drafts = {}, sent = 0}
        local professionLink = "|Htrade:164:50:425:Player-0-C0D3:fixture|h[Fixturesmithing]|h"
        if client == "classic" then GetTradeSkillListLink = function() return active and professionLink end end
        IsModifiedClick = function(action) return action == "CHATLINK" and chat.modified == true end
        local function insertDraft(link)
            if not chat.active then return false end
            chat.drafts[#chat.drafts + 1] = link
            return true
        end
        local function chooseDraft() return chat.editor end
        local function activateDraft(editor)
            assert(editor == chat.editor)
            chat.active, chat.activations = true, chat.activations + 1
        end
        local function unexpectedSend() chat.sent = chat.sent + 1 end
        if client == "anniversary" then
            ChatEdit_InsertLink, ChatEdit_ChooseBoxForSend, ChatEdit_ActivateChat = insertDraft, chooseDraft, activateDraft
        else
            ChatFrameUtil = {InsertLink = insertDraft, ChooseBoxForSend = chooseDraft, ActivateChat = activateDraft,
                SendText = unexpectedSend}
        end
        ChatEdit_SendText, SendChatMessage = unexpectedSend, unexpectedSend
        C_ChatInfo = {SendChatMessage = unexpectedSend}
        local nativeFilter = {writes = 0, expansions = 0, collapses = 0, collapsedArmor = true}
        local function nativeFiltered()
            return nativeFilter.subclass or nativeFilter.slot or nativeFilter.makeable or nativeFilter.skillUps
                or nativeFilter.level or nativeFilter.name
        end
        local function exposedRows()
            local indices = {}
            if nativeFilter.hideAll and nativeFiltered() then return indices end
            for index = 1, (foreignKind and foreignIndex or foreignIndex - 1) do
                local armorHidden = nativeFilter.collapsedArmor and index >= 7 and index <= ownSecond
                if not armorHidden and (not nativeFiltered() or index ~= ownSecond) then indices[#indices + 1] = index end
            end
            return indices
        end
        local function filterWriter(field, value)
            nativeFilter[field] = value
            nativeFilter.writes = nativeFilter.writes + 1
            if nativeFilter.afterWrite then nativeFilter.afterWrite(field) end
        end
        GetTradeSkillSubClasses = function() return "Fixture Armor", "Fixture Tools" end
        GetTradeSkillInvSlots = function() return "Fixture Helm", "Fixture Gloves" end
        GetTradeSkillSubClassFilter = function(index)
            if index == 0 then return not nativeFilter.subclass and 1 or nil end
            if index == (nativeFilter.subclass == true and 1 or nativeFilter.subclass) then return 1 end
        end
        SetTradeSkillSubClassFilter = function(index) filterWriter("subclass", index ~= 0 and index or nil) end
        GetTradeSkillInvSlotFilter = function(index)
            if index == 0 then return not nativeFilter.slot and 1 or nil end
            if index == (nativeFilter.slot == true and 1 or nativeFilter.slot) then return 1 end
        end
        SetTradeSkillInvSlotFilter = function(index) filterWriter("slot", index ~= 0 and index or nil) end
        if client ~= "era" then
            GetOnlyShowMakeable = function() return nativeFilter.makeable or false end
            TradeSkillOnlyShowMakeable = function(value) filterWriter("makeable", value or nil) end
            GetTradeSkillItemLevelFilter = function()
                local level = nativeFilter.level
                return level and level[1] or 0, level and level[2] or 0
            end
            GetTradeSkillItemNameFilter = function() return nativeFilter.name end
            SetTradeSkillItemLevelFilter = function(low, high) filterWriter("level", high > 0 and {low, high} or nil) end
            SetTradeSkillItemNameFilter = function(name) filterWriter("name", name ~= "" and name or nil) end
        end
        if client == "classic" then
            GetOnlyShowSkillUps = function() return nativeFilter.skillUps or false end
            TradeSkillOnlyShowSkillUps = function(value) filterWriter("skillUps", value or nil) end
        end
        ExpandTradeSkillSubClass = function(index)
            assert(index == 0 or exposedRows()[index] == 6, "only the collapsed native armor group can be expanded")
            nativeFilter.collapsedArmor, nativeFilter.expansions = false, nativeFilter.expansions + 1
        end
        CollapseTradeSkillSubClass = function(index)
            assert(exposedRows()[index] == 6, "stock mode restores only the originally collapsed armor group")
            nativeFilter.collapsedArmor, nativeFilter.collapses = true, nativeFilter.collapses + 1
        end
        local tabActions = {}
        Flux.SecureClickProxy = {
            Attach = function(tab, options)
                assert(not tabActions[tab], "a pooled tab must only attach its secure action once")
                tabActions[tab] = options
            end,
            Refresh = function(tab)
                local action = assert(tabActions[tab])
                action.armed = action.enabled() and action.spell() or nil
            end,
        }
        GetTradeSkillLine = function()
            if active then return active.name, active.rank, active.maxRank end
            return "UNKNOWN", 0, 0
        end
        IsTradeSkillLinked = function() return foreignKind == "linked" end
        C_TradeSkillUI = {
            IsTradeSkillGuild = function() return foreignKind == "guild" end,
            IsTradeSkillGuildMember = function() return foreignKind == "guild-member" end,
        }
        GetCraftName = function() return professions[6].name end
        if client ~= "classic" then
            GetSpellInfo = function(id) if id == 7411 then return professions[6].name end end
            GetCraftDisplaySkillLine = function() return professions[6].name, professions[6].rank, professions[6].maxRank end
            GetNumCrafts = function() return 2 end
            GetCraftInfo = function(index)
                if index == 1 then return "Fixture Gloves", nil, "header", nil, true end
                if index == 2 then return "Enchant Gloves - Strength", nil, "optimal", 5 end
            end
            GetCraftItemLink = function() return "|Henchant:13887|h[Enchant Gloves - Strength]|h" end
            GetCraftNumReagents = function() return 1 end
            GetCraftReagentInfo = function() return "Vision Dust", nil, 3 end
            GetCraftReagentItemLink = function() return "|Hitem:11137|h[Vision Dust]|h" end
            GetCraftSelectionIndex = function() return 2 end
        end
        if client == "classic" then
            GetProfessions = function() return 1, 2, nil, 5, cookingLearned and 3 or nil, 4 end
            GetProfessionInfo = function(index)
                local profession = professions[index]
                local slot
                for i, entry in ipairs(spellSlots) do if entry == profession then slot = i end end
                return profession.name, profession.texture, profession.rank, profession.maxRank, 1, slot - 1, profession.id
            end
        else
            GetProfessions, GetProfessionInfo = nil, nil
        end
        GetNumSpellTabs = function() return 1 end
        GetSpellTabInfo = function() return "General", nil, 0, #spellSlots end
        GetSpellBookItemName = function(index) return spellSlots[index].name end
        GetSpellBookItemInfo = function(index) return "SPELL", spellSlots[index].spell end
        GetSpellBookItemTexture = function(index) return spellSlots[index].texture end
        CastSpell = function(index)
            requested = assert(spellSlots[index], "switch must use a learned profession's native spell")
            active, casts = nil, casts + 1
            if bridgeTest then TradeSkillFrame:Hide() end
            if requested == professions[6] then
                TradeSkillFrame:Hide()
                CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
                CraftFrame:SetSize(384, 512)
                CraftRankFrame = CreateFrame("StatusBar", nil, CraftFrame)
                CraftCreateButton = CreateFrame("Button", nil, CraftFrame)
                CraftCreateButton:SetAlpha(0.73)
            end
        end
        -- The first legacy SHOW can precede both the live rows and the owner cache.
        local function rowAt(index)
            if active == professions[1] then
                index = exposedRows()[index]
                if foreignKind and index == foreignIndex then return foreignRecipe end
                return smithingRows[index]
            end
            if index == 1 then return active end
        end
        GetNumTradeSkills = function()
            if not active then return 0 end
            if active ~= professions[1] then return 1 end
            return #exposedRows()
        end
        GetTradeSkillInfo = function(index)
            local original = active == professions[1] and exposedRows()[index]
            local header = original and smithingHeaders[original]
            if header then return header[1], header[2], 0, original ~= 6 or not nativeFilter.collapsedArmor end
            local row = rowAt(index)
            if row then return row.recipe, row.difficulty or "optimal", row.available or 5, nil, row.altVerb end
        end
        GetTradeSkillItemLink = function(index) return "item:" .. rowAt(index).output end
        GetTradeSkillRecipeLink = client ~= "era" and function(index)
            local row = rowAt(index)
            return "|Henchant:" .. row.recipeSpell .. "|h[" .. row.recipe .. "]|h"
        end or nil
        GetTradeSkillNumMade = function(index)
            local row = rowAt(index)
            local count = row and row.yield or 1
            return count, count
        end
        GetTradeSkillNumReagents = function() return 1 end
        GetTradeSkillReagentInfo = function() return "Fixture reagent", nil, 2, 10 end
        GetTradeSkillReagentItemLink = function(index) return "item:" .. rowAt(index).reagent end
        Flux.Inventory.GetCount = function() return 10 end
        local providerOnlyOutput, providerReads = 997001, 0
        if client == "era" then
            Flux.Inventory.Professions = nil
        elseif client == "anniversary" then
            Flux.Inventory.Professions.ListCachedRecipes = function()
                providerReads = providerReads + 1
                return {}, "complete"
            end
        else
            Flux.Inventory.Professions.ListCachedRecipes = function()
                providerReads = providerReads + 1
                if not active then return {} end
                return {{legacy = true, recipeID = ownSecond, skillName = active.name, outputItemID = providerOnlyOutput,
                    quantityMin = 1, quantityMax = 1, reagents = {{itemID = 997002, count = 3}}}}, "complete"
            end
        end
        TradeSkillFrame = CreateFrame("Frame", "TradeSkillFrame", UIParent)
        local stockWidth, stockHeight = 384, 512
        TradeSkillFrame:SetSize(stockWidth, stockHeight)
        TradeSkillFrame:SetAlpha(0.65)
        local nativeAlphas = {}
        local function nativeVisual(widget, alpha)
            widget:SetAlpha(alpha)
            nativeAlphas[widget] = alpha
            return widget
        end
        local function checkNativePresentation(masked)
            for widget, alpha in pairs(nativeAlphas) do
                assert(widget:IsShown() and widget:GetAlpha() == (masked and 0 or alpha),
                    "staging preserves native object visibility and restores its exact original alpha")
            end
            assert(TradeSkillFrame:GetAlpha() == 0.65, "the parent Blizzard frame retains its original opacity")
        end
        local function nativeInput(widget, click, motion, wheel)
            widget.click, widget.motion, widget.wheel = click, motion, wheel
            widget.IsMouseClickEnabled = function(self) return self.click end
            widget.IsMouseMotionEnabled = function(self) return self.motion end
            widget.IsMouseWheelEnabled = function(self) return self.wheel end
            widget.SetMouseClickEnabled = function(self, value) self.click = value end
            widget.SetMouseMotionEnabled = function(self, value) self.motion = value end
            widget.EnableMouseWheel = function(self, value) self.wheel = value end
            return function(suppressed)
                assert(widget.click == (click and not suppressed) and widget.motion == (motion and not suppressed)
                    and widget.wheel == (wheel and not suppressed),
                    "inactive profession input is suppressed and restored with separate mouse flags")
            end
        end
        local panelWidth, panelHeight = 340, 425
        UIPanelWindows = {
            TradeSkillFrame = {width = panelWidth, height = panelHeight},
            CraftFrame = {width = panelWidth, height = panelHeight},
        }
        SetUIPanelAttribute = function(panel, key, value)
            if not panel:GetAttribute("UIPanelLayout-defined") then
                for field, initial in pairs(UIPanelWindows[panel:GetName()] or {}) do
                    panel:SetAttribute("UIPanelLayout-" .. field, initial)
                end
                panel:SetAttribute("UIPanelLayout-defined", true)
            end
            panel:SetAttribute("UIPanelLayout-" .. key, value)
        end
        local repositionCount = 0
        UpdateUIPanelPositions = function() repositionCount = repositionCount + 1 end
        TradeSkillListScrollFrame = nativeVisual(CreateFrame("ScrollFrame", "TradeSkillListScrollFrame", TradeSkillFrame), 0.81)
        TradeSkillListScrollFrame:SetPoint("TOPLEFT", TradeSkillFrame, "TOPLEFT", 21, -73)
        TradeSkillListScrollFrame:SetPoint("TOPRIGHT", TradeSkillFrame, "TOPRIGHT", -47, -73)
        local stack = CreateFrame("Button", nil, TradeSkillListScrollFrame)
        TradeSkillListScrollFrame.GetChildren = function() return stack end
        local checkTradeRoot = nativeInput(TradeSkillFrame, true, true, false)
        local checkTradeChild = nativeInput(stack, false, true, true)
        local function checkTradeInput(suppressed)
            checkTradeRoot(suppressed)
            checkTradeChild(suppressed)
        end
        TradeSkillRankFrame = nativeVisual(CreateFrame("StatusBar", nil, TradeSkillFrame), 0.87)
        TradeSkillRankFrame:SetPoint("TOPLEFT", TradeSkillFrame, "TOPLEFT", 49, -30)
        TradeSkillCreateButton = nativeVisual(CreateFrame("Button", nil, TradeSkillFrame), 0.91)
        TradeSkillCreateButton:SetPoint("BOTTOMRIGHT", TradeSkillFrame, "BOTTOMRIGHT", -42, 75)
        TradeSkillFramePortrait = nativeVisual(TradeSkillFrame:CreateTexture(nil, "ARTWORK"), 0.93)
        TradeSkillDetailScrollFrame = nativeVisual(CreateFrame("ScrollFrame", nil, TradeSkillFrame), 0.86)
        TradeSkillInputBox = nativeVisual(CreateFrame("EditBox", nil, TradeSkillFrame), 0.82)
        TradeSkillHorizontalBarLeft = nativeVisual(TradeSkillFrame:CreateTexture(nil, "ARTWORK"), 0.83)
        local rightDivider = nativeVisual(TradeSkillFrame:CreateTexture(nil, "ARTWORK"), 0.84)
        rightDivider.GetObjectType = function() return "Texture" end
        rightDivider:SetSize(75, 16)
        rightDivider:SetPoint("LEFT", TradeSkillHorizontalBarLeft, "RIGHT")
        local stockCorner = nativeVisual(TradeSkillFrame:CreateTexture(nil, "ARTWORK"), 0.78)
        stockCorner.GetObjectType = function() return "Texture" end
        stockCorner.GetDrawLayer = function() return "ARTWORK" end
        stockCorner.GetTextureFilePath = function() return "INTERFACE/CLASSTRAINERFRAME/UI-ClassTrainer-TopRight.BLP" end
        stockCorner:SetSize(60, 110)
        stockCorner:SetPoint("TOPRIGHT", TradeSkillFrame, "TOPRIGHT")
        local thirdPartyCorner = TradeSkillFrame:CreateTexture(nil, "ARTWORK")
        thirdPartyCorner.GetObjectType = stockCorner.GetObjectType
        thirdPartyCorner.GetDrawLayer = stockCorner.GetDrawLayer
        thirdPartyCorner.GetTextureFilePath = function() return "Interface/AddOns/Fixture/AnotherCorner" end
        thirdPartyCorner:SetSize(60, 110)
        thirdPartyCorner:SetPoint("TOPRIGHT", TradeSkillFrame, "TOPRIGHT")
        thirdPartyCorner:SetAlpha(0.74)
        TradeSkillFrame.GetRegions = function() return rightDivider, stockCorner, thirdPartyCorner end
        local nativeCreates = 0
        TradeSkillCreateButton:SetScript("OnClick", function() nativeCreates = nativeCreates + 1 end)
        TradeSkillFrame_SetSelection = function(index) TradeSkillFrame.selectedSkill = index end
        GetTradeSkillSelectionIndex = function() return TradeSkillFrame.selectedSkill end
        hooksecurefunc = function(method, callback)
            if method ~= "TradeSkillFrame_SetSelection" then return end
            local original = _G[method]
            _G[method] = function(index) original(index); callback(index) end
        end
        assert(not ns.UI.window, "legacy workbench should wait for Blizzard's load-on-demand frame")
        dispatch("ADDON_LOADED", "Blizzard_TradeSkillUI")
        dispatch("TRADE_SKILL_SHOW")
        settleEvents()
        local ui, classic = ns.UI, assert(ns.ClassicProfessions)
        local surface = assert(classic.surfaces[TradeSkillFrame])
        local rail = assert(surface.tabBar).frame
        assert(classic.GetActiveOwner() == TradeSkillFrame and rail:IsVisible()
            and not surface.toolbar and not surface.recipes and not surface.workbench and not surface.overview,
            "learned profession tabs attach when Blizzard's window loads, with no top navigation buttons")
        local insight = surface.insight
        assert(not ui.classic and not ui.returnButton and ui.window and ui.window:IsVisible()
            and not (insight and insight:IsVisible())
            and ui.classicCover:IsVisible() and not ui.preview and TradeSkillFrame:GetAlpha() == 0.65,
            "the combined canvas owns the default view while the original profession data is loading")
        checkNativePresentation(true)
        local fluxBorder = nativeVisual(CreateFrame("Frame", nil, TradeSkillFrame), 0.79)
        fluxBorder._fluxBorderInsets = {0, 0}
        fluxBorder.BackgroundFrame = nativeVisual(CreateFrame("Frame", nil, TradeSkillFrame), 0.76)
        TradeSkillFrame.FluxBorderFrame = fluxBorder
        local otherAddonWidget = CreateFrame("Frame", nil, TradeSkillFrame)
        otherAddonWidget:SetAlpha(0.88)

        local function tabFor(profession)
            for _, candidate in ipairs(surface.tabBar.buttons) do
                if candidate:IsVisible() and candidate.profession and candidate.profession.name == profession.name then
                    return candidate
                end
            end
        end
        local function checkTab(profession)
            local tab = assert(tabFor(profession), "missing learned profession tab for " .. profession.name)
            assert(tab:GetParent() == surface.tabBar.frame and tab.icon.texture == profession.texture,
                "the profession switcher must show the learned spell's own icon")
            assert(tabActions[tab] and tabActions[tab].spell() == profession.spell,
                "the secure action must reference the current tab's exact learned opening spell")
            return tab
        end
        for _, index in ipairs({1, 2, 4}) do
            assert(not checkTab(professions[index]).selected, "the profession source has not started loading")
        end
        assert(not tabFor(professions[3]) and not tabFor(professions[5]) and casts == 0,
            "the tab rail mirrors the learned crafting openers before any recipe observation")

        local function recipeKey(profession, row)
            local yield = row.yield or 1
            return client == "era" and ("legacy:fp:%d:%d:%d:%d:%dx2"):format(profession.spell, row.output,
                yield, yield, row.reagent) or "legacy:spell:" .. row.recipeSpell
        end

        local function observe(profession, inspectWorkbench)
            active = profession
            TradeSkillFrame.selectedSkill = profession == professions[1] and ownFirst or 1
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            local recipeID = recipeKey(profession, profession)
            local recipe = ns.Catalog.Get(recipeID)
            assert(recipe and recipe.completeness == "complete" and not ns.Catalog.Snapshot().byOutput[providerOnlyOutput],
                "the open Classic window supplies live recipes without depending on absent, empty or stale inventory cache rows")
            if inspectWorkbench then
                assert(ui.selectedRecipeId == recipeID and ui.preview and ui.preview.rootRecipeId == recipeID,
                    "the live legacy recipe did not reach the selected Flowcraft graph for " .. client .. " " .. profession.name)
            end
            for _, tab in ipairs(surface.tabBar.buttons) do
                if tab:IsVisible() and tab.profession then
                    local selected = tab.profession.name == profession.name
                    assert(tab.selected == selected and tabActions[tab].enabled() == (not selected),
                        "only the currently open native profession should be selected")
                end
            end
        end
        assert(not next(ns.Catalog.Snapshot().recipesById), "a pending native source cannot seed the owned recipe catalog")
        local wasBusy = ns.Execution.IsBusy
        ns.Execution.IsBusy = function() return true end
        active = professions[1]
        TradeSkillFrame.selectedSkill = 1
        dispatch("TRADE_SKILL_UPDATE")
        settleEvents()
        local hiddenRecipeID = recipeKey(professions[1], secondSmithingRecipe)
        assert(nativeFilter.collapsedArmor and nativeFilter.expansions == 0 and nativeFilter.writes == 0
            and GetTradeSkillSelectionIndex() == 1 and not ns.Catalog.Get(hiddenRecipeID),
            "a busy native craft keeps the collapsed headings and exact selection untouched")
        ns.Execution.IsBusy = wasBusy
        ns:Emit("EXECUTION_CHANGED")
        settleEvents()
        local newlyVisible = assert(ns.Catalog.Get(hiddenRecipeID))
        assert(not nativeFilter.collapsedArmor and nativeFilter.expansions == 1 and nativeFilter.writes == 0
            and GetTradeSkillSelectionIndex() == 1 and newlyVisible.classicGroup == "Fixture Armor",
            "settled owned sessions reveal collapsed recipes without resetting native filters or changing the selected recipe")
        observe(professions[1], true)
        if selectionReadinessOnly then
            local fallback = assert(ns.Catalog.Get(recipeKey(professions[1], professions[1])))
            local remembered = assert(ns.Catalog.Get(recipeKey(professions[1], secondSmithingRecipe)))
            local fallbackIndex = assert(ns.Catalog.ResolveLive(fallback))
            local rememberedIndex = assert(ns.Catalog.ResolveLive(remembered))
            assert(rememberedIndex ~= fallbackIndex)
            TradeSkillFrame:Hide()
            dispatch("TRADE_SKILL_CLOSE")
            settleEvents()
            local preferences = ui.saved.perProfession[tostring(remembered.professionId)]
            preferences.recipeId = remembered.id
            ui.saved.classicDetailMode = false
            nativeFilter.collapsedArmor = false
            TradeSkillFrame.selectedSkill = fallbackIndex
            local readSelection = GetTradeSkillSelectionIndex
            GetTradeSkillSelectionIndex = function() end
            TradeSkillFrame:Show()
            dispatch("TRADE_SKILL_SHOW")
            settleEvents()
            assert(ui.window:IsVisible() and not ui.classicDetailMode and ui.selectedRecipeId == remembered.id
                and ui.classicSelectionRestore and not ui.classicSelectionRestore.waiting and not ui.nativeRecipeId,
                "the reopened Flowcraft view remembers its recipe before any native selection is readable")

            GetTradeSkillSelectionIndex = readSelection
            local revision, notifications = ns.Catalog.Snapshot().revision, 0
            ns:On("PROFESSION_CHANGED", function() notifications = notifications + 1 end)
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            local profession, selected = ns.Catalog.GetNativePrioritySelection(TradeSkillFrame, true)
            assert(notifications > 0 and ns.Catalog.Snapshot().revision == revision,
                "the execution observer processes native selection readiness without a catalog change")
            assert(profession == remembered.professionId and selected and selected.id == remembered.id
                and GetTradeSkillSelectionIndex() == rememberedIndex and ui.nativeRecipeId == remembered.id
                and ui.selectedRecipeId == remembered.id and preferences.recipeId == remembered.id
                and not ui.classicSelectionRestore and not ui.classicDetailMode,
                "the native row update restores the exact remembered selection in Flowcraft")
            return
        end
        if client ~= "era" then
            local catalog, tracking = ns.Catalog, ns.ClassicRecipeTracking
            local recipeLink = GetTradeSkillRecipeLink
            local stableID = recipeKey(professions[1], professions[1])
            local stable = assert(catalog.Get(stableID))
            local function update()
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                return catalog.Snapshot()
            end
            local function displayed()
                local rows = {}
                for _, row in ipairs(ui.list) do
                    if row.recipe.name == stable.name and row.recipe.legacyFingerprint == stable.legacyFingerprint then
                        rows[row.recipe.id] = row
                    end
                end
                return rows
            end

            ui.ToggleRecipeFavorite(stableID)
            assert(tracking.SetTracked(stableID, true))
            GetTradeSkillRecipeLink = function(index)
                if index ~= ownFirst then return recipeLink(index) end
            end
            local _, raw = catalog.GetNativePrioritySelection(TradeSkillFrame, true)
            assert(raw and raw.id ~= stableID and not raw.legacySpellID
                and raw.name == stable.name and raw.legacyFingerprint == stable.legacyFingerprint,
                "the selected native row keeps its exact shape while the spell link is unavailable")
            local initial = catalog.Snapshot()
            assert(not initial.recipesById[raw.id] and not initial.classicRecipeAliases[raw.id]
                and not initial.classicRecipeAliases[stableID],
                "the first link loss starts with only the verified linked observation")

            local snapshot = update()
            local rows = displayed()
            assert(snapshot.classicRecipeAliases[stableID] == raw.id and snapshot.recipesById[stableID]
                and rows[raw.id] and rows[raw.id].favorite and not rows[stableID]
                and tracking.IsTracked(raw.id) and not tracking.IsTracked(stableID)
                and ui.selectedRecipeId == raw.id and GetTradeSkillSelectionIndex() == ownFirst
                and catalog.ResolveLive(raw) == ownFirst and not catalog.ResolveLive(stable),
                "first link loss keeps one actionable recipe and cannot authorize the saved linked identity")

            GetTradeSkillRecipeLink = recipeLink
            snapshot = update()
            rows = displayed()
            assert(snapshot.classicRecipeAliases[raw.id] == stableID and snapshot.recipesById[raw.id]
                and rows[stableID] and rows[stableID].favorite and not rows[raw.id]
                and tracking.IsTracked(stableID) and not tracking.IsTracked(raw.id)
                and ui.selectedRecipeId == stableID and GetTradeSkillSelectionIndex() == ownFirst
                and catalog.ResolveLive(stable) == ownFirst,
                "restored links promote the exact recipe, favorite, and tracking with the original native selection")
            ui.ToggleRecipeFavorite(stableID)
            assert(tracking.SetTracked(stableID, false))

            local nativeCount = GetNumTradeSkills
            local competingSlot = nativeCount() + 1
            local nativeReaders = {}
            for _, name in ipairs({"GetTradeSkillInfo", "GetTradeSkillItemLink", "GetTradeSkillNumMade",
                "GetTradeSkillNumReagents", "GetTradeSkillReagentInfo", "GetTradeSkillReagentItemLink"}) do
                local read = _G[name]
                nativeReaders[name] = read
                _G[name] = function(index, ...) return read(index >= competingSlot and ownFirst or index, ...) end
            end
            GetNumTradeSkills = function() return competingSlot end
            local competingID = "legacy:spell:994401"
            GetTradeSkillRecipeLink = function(index)
                if index == competingSlot then return "|Henchant:994401|h[Same shape, different spell]|h" end
                if index < competingSlot then return recipeLink(index) end
            end
            snapshot = update()
            rows = displayed()
            local competing = snapshot.recipesById[competingID]
            assert(competing and rows[stableID] and rows[competingID]
                and snapshot.classicRecipeAliases[raw.id] == stableID and not rows[raw.id]
                and catalog.ResolveLive(stable) == ownFirst and catalog.ResolveLive(competing) == competingSlot,
                "two live equal-shape spell links remain separate without reviving the already matched inactive row")

            local rawSlot = competingSlot + 1
            GetNumTradeSkills = function() return rawSlot end
            snapshot = update()
            rows = displayed()
            local rawIndex, reason = catalog.ResolveLive(raw)
            assert(rows[stableID] and rows[competingID] and rows[raw.id]
                and not snapshot.classicRecipeAliases[raw.id] and not snapshot.classicRecipeAliases[stableID]
                and not rawIndex and reason == ns.L.catalog.ambiguous
                and catalog.ResolveLive(stable) == ownFirst and catalog.ResolveLive(competing) == competingSlot,
                "a live linkless row remains visible without authorizing an ambiguous native action")

            for name, read in pairs(nativeReaders) do _G[name] = read end
            GetNumTradeSkills, GetTradeSkillRecipeLink = nativeCount, recipeLink
            local store = ns.state.catalogBuildStore
            local records = store.professions[tostring(stable.professionId)].recipesById
            records[raw.id], records[competingID] = nil, nil
            store.revision = store.revision + 1
            update()
        end
        local originalInfo, previousProviderReads = GetTradeSkillInfo, providerReads
        local completeSnapshot = ns.Catalog.Snapshot().revision
        GetTradeSkillInfo = function(index)
            local name, kind, availability, expanded = originalInfo(index)
            if index == 1 then active = professions[2] end
            return name, kind, availability, expanded
        end
        local accepted, reason = ns.Catalog.Refresh()
        GetTradeSkillInfo, active = originalInfo, professions[1]
        assert(not accepted and reason == ns.L.catalog.stillLoading and providerReads == previousProviderReads
            and ns.Catalog.Snapshot().revision == completeSnapshot and ns.Catalog.Get(hiddenRecipeID).learned,
            "a mid-scan profession change discards the incomplete snapshot instead of reading stale provider rows")
        local dock, layout = assert(ui.classicDock), assert(surface.layout)
        -- The fixture does not derive viewport height from its two native anchors.
        ui.listPane:SetHeight(dock:GetHeight() - 88)
        ui.RenderRecipes()
        local stock = assert(layout.stock)
        assert(dock:GetWidth() == 900 and dock:GetHeight() == 852
            and ui.classicTitle:GetText() == professions[1].name and ui.classicRank:IsVisible()
            and ui.classicRank.value == professions[1].rank and ui.classicRank.maximum == professions[1].maxRank
            and ui.classicRankText:GetText() == professions[1].name .. "  50/" .. professions[1].maxRank
            and ui.listPane:GetWidth() >= 285 and ui.listPane:GetWidth() <= 320,
            "the default Classic skin shows the exact owned skill and cap within its tall canvas and wide recipe column")
        local function checkVisibleShell(owner, professionRail)
            local scale = dock:GetEffectiveScale() / owner:GetEffectiveScale()
            assert(owner:GetWidth() == math.ceil(dock:GetWidth() * scale)
                and owner:GetHeight() == math.ceil(dock:GetHeight() * scale),
                "the native frame's physical bounds stop at the edge of the scaled Flowcraft shell")
            assert(professionRail.points.TOPLEFT[1] == dock and professionRail.points.TOPLEFT[2] == "TOPRIGHT"
                and professionRail:GetEffectiveScale() == dock:GetEffectiveScale(),
                "the separate rail sits outside the painted native bounds and follows the shell scale")
        end
        assert(dock:GetParent() == TradeSkillFrame and ui.window:GetParent() == dock
            and dock.layoutSide == "inside" and ui.window:IsVisible() and ui.graph.frame:IsVisible()
            and dock.points.TOPLEFT[1] == stock and stock.points.TOPLEFT[1] == TradeSkillFrame
            and dock.mouseEnabled and ui.classicCover:IsVisible() and ui.classicCover.mouseEnabled
            and ui.classicCover:GetFrameLevel() > TradeSkillFrame:GetFrameLevel()
            and TradeSkillFrame:GetWidth() > stockWidth and TradeSkillFrame:GetAlpha() == 0.65,
            "the original Blizzard frame opens expanded with the combined Flowcraft canvas covering its old presentation")
        checkNativePresentation(true)
        checkVisibleShell(TradeSkillFrame, rail)
        assert(not chat.active and chat.activations == 0 and #chat.drafts == 0 and chat.sent == 0,
            "displaying an owned profession never opens chat or inserts and sends links")
        if client == "classic" then
            assert(not ChatEdit_InsertLink and classic.GetBookLink(TradeSkillFrame) == professionLink
                and ui.classicLinkProfession:IsVisible(),
                "the supported Mists tradeskill link appears with only Blizzard's namespaced chat helpers")
            ui.classicLinkProfession:Fire("OnClick", "LeftButton")
            assert(chat.active and chat.activations == 1 and #chat.drafts == 1 and chat.drafts[1] == professionLink
                and chat.sent == 0, "clicking the header opens chat and inserts the exact link without sending")
        else
            assert(not classic.GetBookLink(TradeSkillFrame) and not ui.classicLinkProfession:IsVisible(),
                "a client without the tradeskill book link getter has no header link action")
        end
        do
            local item = "|Hitem:2840|h[Fixture Copper Bar]|h"
            local activeChat, drafts, activations = chat.active, #chat.drafts, chat.activations
            assert(not classic.ChatLinkRequested(), "an ordinary click has no chat-link modifier")
            chat.active, chat.modified = false, true
            assert(classic.ChatLinkRequested() and not classic.InsertChatLink(item)
                and not chat.active and chat.activations == activations and #chat.drafts == drafts,
                "modified item links leave an inactive chat editor closed")
            chat.active = true
            assert(classic.InsertChatLink(item) and #chat.drafts == drafts + 1
                and chat.drafts[#chat.drafts] == item and chat.activations == activations and chat.sent == 0,
                "item links use the supported chat helper and never send the draft")
            chat.active, chat.modified = activeChat, nil
        end
        assert(otherAddonWidget:GetAlpha() == 0.88 and thirdPartyCorner:GetAlpha() == 0.74 and dock:GetAlpha() == 1,
            "the replacement and unrelated addon controls are outside the stock presentation staging")
        assert(layout.reservedRailWidth >= rail:GetWidth() + 34
            and TradeSkillFrame:GetAttribute("UIPanelLayout-width") == panelWidth + TradeSkillFrame:GetWidth()
                - stockWidth + layout.reservedRailWidth
            and TradeSkillFrame:GetAttribute("UIPanelLayout-height") == panelHeight + TradeSkillFrame:GetHeight()
                - stockHeight + 75 and repositionCount > 0,
            "Blizzard's panel manager reserves the rail and classic padding without enlarging the painted bounds")
        assert(stock:GetParent() == TradeSkillFrame and stock:GetWidth() == stockWidth
            and TradeSkillListScrollFrame:GetParent() == TradeSkillFrame,
            "the combined canvas retains the original recipe list under the same game-owned frame")
        assert(ui.listPane and ui.listPane:IsVisible() and ui.recipeRows[1]:IsVisible(),
            "the combined canvas opens with the Flowcraft recipe browser visible")
        assert(ui.search:IsVisible() and ui.recipeFilter:IsVisible() and not ui.filter and not ui.sort and not ui.groups,
            "one recipe filter beside Search replaces the stacked filter controls")
        local recipeID = recipeKey(professions[1], secondSmithingRecipe)
        local function visibleRow(name)
            for _, row in ipairs(ui.recipeRows) do
                if row:IsVisible() and row.record and row.record.name == name then return row end
            end
        end
        local function checkRecipeDensity(expected)
            local first = assert(visibleRow(professions[1].recipe))
            local second = assert(visibleRow(secondSmithingRecipe.recipe))
            local firstPoint, firstParent, _, _, firstTop = first:GetPoint(1)
            local secondPoint, secondParent, _, _, secondTop = second:GetPoint(1)
            assert(firstPoint == "TOPLEFT" and secondPoint == "TOPLEFT"
                and firstParent == ui.listPane and secondParent == ui.listPane
                and first:GetHeight() == expected and second:GetHeight() == expected
                and firstTop - secondTop == expected,
                "adjacent learned recipes use the current view's row height and step")
            assert(visibleRow("Fixture Armor"):GetHeight() == 21 and visibleRow("Fixture Plate"):GetHeight() == 20,
                "top-level and nested category headings keep their own heights")
        end
        assert(ns.RecipeDensity.WorkbenchRowHeight == 15)
        checkRecipeDensity(ns.RecipeDensity.WorkbenchRowHeight)
        local secondRecipe = assert(ns.Catalog.Get(recipeID))
        do
            local selected, nativeSelected = ui.selectedRecipeId, GetTradeSkillSelectionIndex()
            local target = assert(visibleRow(secondSmithingRecipe.recipe))
            if target.record.recipe.id == selected then target = assert(visibleRow(professions[1].recipe)) end
            local recipe = target.record.recipe
            assert(recipe.id ~= selected)
            local oldModifier, oldOutput, oldDress = IsModifiedClick, GetTradeSkillItemLink, DressUpItemLink
            local wasActive, drafts = chat.active, #chat.drafts
            local modifier, dressed = "CHATLINK", nil
            IsModifiedClick = function(action)
                return modifier ~= nil and (action == nil or action == modifier)
            end
            chat.active = false
            target:Fire("OnClick", "LeftButton")
            target:Fire("OnClick", "RightButton")
            assert(ui.selectedRecipeId == selected and GetTradeSkillSelectionIndex() == nativeSelected
                and not ui.menu:IsShown() and #chat.drafts == drafts and not chat.active,
                "an unsuccessful modified recipe click cannot open the menu, change selection, or activate chat")

            local index = assert(ns.Catalog.ResolveLive(recipe))
            local link = "|Hitem:" .. recipe.outputItemID .. "|h[Live recipe output]|h"
            GetTradeSkillItemLink = function(row) return row == index and link or oldOutput(row) end
            DressUpItemLink = function(item) dressed = item end
            modifier = "DRESSUP"
            target:Fire("OnClick", "LeftButton")
            assert(dressed == link and ui.selectedRecipeId == selected and GetTradeSkillSelectionIndex() == nativeSelected,
                "dress-up opens the exact live output instead of selecting the recipe")
            dressed = nil
            local reads = 0
            GetTradeSkillItemLink = function(row)
                if row == index then
                    reads = reads + 1
                    if reads == 2 then return "|Hitem:999999|h[Different output]|h" end
                end
                return oldOutput(row)
            end
            target:Fire("OnClick", "LeftButton")
            assert(reads >= 2 and not dressed and ui.selectedRecipeId == selected
                and GetTradeSkillSelectionIndex() == nativeSelected,
                "dress-up rejects a conflicting live output returned after the recipe was matched")

            GetTradeSkillItemLink = oldOutput
            target:Fire("OnClick", "LeftButton")
            modifier = "OTHER"
            target:Fire("OnClick", "LeftButton")
            target:Fire("OnClick", "RightButton")
            assert(not dressed and not ui.menu:IsShown() and ui.selectedRecipeId == selected
                and GetTradeSkillSelectionIndex() == nativeSelected,
                "missing live item links and other configured modifiers leave the recipe and menu unchanged")

            modifier = nil
            target:Fire("OnClick", "RightButton")
            assert(ui.menu:IsShown() and ui.menu.recipeId == recipe.id and ui.selectedRecipeId == selected,
                "plain right-click still opens the metadata menu for the clicked recipe")
            ui.menu:Hide()
            IsModifiedClick, DressUpItemLink, chat.active = oldModifier, oldDress, wasActive
        end
        local otherRecipe = assert(ns.Catalog.Get(recipeKey(professions[1], otherSmithingRecipe)))
        local unclassifiedRecipe = assert(ns.Catalog.Get(recipeKey(professions[1], unclassifiedSmithingRecipe)))
        assert(secondRecipe.classicGroup == "Fixture Armor" and secondRecipe.classicSubgroup == "Fixture Plate"
            and otherRecipe.classicGroup == "Fixture Tools" and not otherRecipe.classicSubgroup
            and not unclassifiedRecipe.classicGroup, "the live Classic headers categorize recipes without creating fake recipes")
        local fallbackKeys = {}
        local fallbackLabels = {head = INVTYPE_HEAD, robe = INVTYPE_CHEST, bag = INVTYPE_BAG, goods = SPELL_REAGENTS,
            specialtyBag = ns.L.classicRecipeSpecialtyBags}
        do
            local itemID = fallbackRecipes.head.output
            local function hasHeadSlot()
                for _, slot in ipairs(ui.classicEquipmentSlots) do
                    if slot.key == "INVTYPE_HEAD" then return true end
                end
            end
            local revision, selection = ns.Catalog.Snapshot().revision, GetTradeSkillSelectionIndex()
            local selected, writes = ui.selectedRecipeId, nativeFilter.writes
            assert(ui.classicPendingItemData[itemID] and not hasHeadSlot(),
                "the Classic list tracks missing output category metadata without inventing a slot")
            dispatch("GET_ITEM_INFO_RECEIVED", itemID, false)
            settleEvents()
            assert(not hasHeadSlot(), "an unsuccessful notification leaves the current category list intact")
            items[itemID] = coldHeadData
            dispatch("GET_ITEM_INFO_RECEIVED", itemID, true)
            settleEvents()
            assert(hasHeadSlot() and visibleRow(INVTYPE_HEAD) and (not ui.classicPendingItemData or not ui.classicPendingItemData[itemID])
                and ns.Catalog.Snapshot().revision == revision and GetTradeSkillSelectionIndex() == selection
                and ui.selectedRecipeId == selected and nativeFilter.writes == writes,
                "a successful output load restores its grouping and equipment slot without native changes")
        end
        do
            local row = {id = 1, legacy = true, learned = true, professionId = 171, name = "Fixture ungrouped elixir",
                outputKind = "item", outputItemID = consumableRecipes.genericElixir.output, classicGroup = miscellaneous}
            local _, _, groups = ns.RecipeList.Select({recipesById = {[1] = row}}, 171, {}, {}, function(recipe) return recipe.name end)
            assert(groups[1].name == "Fixture Consumable Class" and groups[2].name == ns.L.classicConsumableGroups[2]
                and groups[2].depth == 1, "known generic elixir outputs have a subtype even outside a native Consumable header")
        end
        for kind, row in pairs(fallbackRecipes) do
            local fallback = assert(ns.Catalog.Get(recipeKey(professions[1], row)))
            local nativeGroup = kind == "specialtyBag" and miscellaneous or nil
            assert(fallback.classicGroup == nativeGroup and not fallback.classicSubgroup,
                "derived item groups leave the catalog's native category evidence untouched")
            local group, subgroup = ns.RecipeList.CategoryKeys(fallback)
            local key = assert(subgroup or group, "missing item-data fallback group for " .. kind)
            assert(not fallbackKeys[key], "distinct item slots or classes share an indistinguishable fallback group")
            fallbackKeys[key] = kind
        end
        local fallbackHeaders = 0
        for _, row in ipairs(ui.recipeRows) do
            if row:IsVisible() and row.record and row.record.header and fallbackKeys[row.record.key] then
                assert(row.record.name == fallbackLabels[fallbackKeys[row.record.key]],
                    "fallback categories use the client-localized slot and material labels")
                fallbackHeaders = fallbackHeaders + 1
            end
        end
        assert(fallbackHeaders == 5 and not ns.RecipeList.CategoryKeys(unclassifiedRecipe),
            "slot and class fallback groups appear in Flowcraft while unavailable item data stays uncategorized")
        do
            local favorite = {recipe = unclassifiedRecipe, name = unclassifiedRecipe.name, favorite = true}
            local rows = ns.RecipeList.VisibleRows({favorite}, nil, true)
            assert(rows[1].header and rows[1].name == ns.L.favorites and rows[2] == favorite,
                "an unclassified recipe can still appear in the top Favorites section")
        end
        do
            local delayedBag = {legacy = true, outputItemID = 998299}
            items[delayedBag.outputItemID] = {"Fixture Container Class", "Bag", "", itemClass.Container}
            local oldBagKey = ("%d:%s"):format(#INVTYPE_BAG, INVTYPE_BAG)
            assert(ns.RecipeList.CategoryKeys(delayedBag) == oldBagKey,
                "a missing container subtype temporarily uses the ordinary bag group")
            items[delayedBag.outputItemID][5] = 3
            local specialtyKey = ns.RecipeList.CategoryKeys(delayedBag)
            assert(fallbackKeys[specialtyKey] == "specialtyBag",
                "a later verified specialty subtype can replace the temporary ordinary grouping")
        end
        do
            local cloak, recipes = 998298, {}
            items[cloak] = {"Fixture Armor Class", "Cloth", "INVTYPE_CLOAK", itemClass.Armor}
            for index, output in ipairs({fallbackRecipes.head.output, cloak, fallbackRecipes.specialtyBag.output,
                fallbackRecipes.bag.output}) do
                recipes[index] = {id = index, name = "Fixture Tailoring recipe " .. index, legacy = true, learned = true,
                    professionId = 197, outputItemID = output}
            end
            local _, _, groups = ns.RecipeList.Select({recipesById = recipes}, 197, {}, {}, function(recipe) return recipe.name end)
            assert(groups[1].name == ns.L.classicRecipeBags and fallbackKeys[groups[1].key] == "bag"
                and groups[2].name == ns.L.classicRecipeSpecialtyBags
                and groups[3].name == (INVTYPE_CLOAK or ns.L.classicEquipmentGroups.INVTYPE_CLOAK)
                and groups[4].name == ns.L.classicTailoringHoods and fallbackKeys[groups[4].key] == "head",
                "inferred Tailoring groups lead with Bags, Specialty Bags and Cloaks while retaining their stored keys")
            recipes[5] = {id = 5, name = "Fixture Native Hood", legacy = true, learned = true, professionId = 197,
                outputItemID = fallbackRecipes.head.output, classicGroup = INVTYPE_HEAD, classicGroupOrder = 1}
            local _, _, nativeGroups = ns.RecipeList.Select({recipesById = recipes}, 197, {}, {}, function(recipe) return recipe.name end)
            assert(nativeGroups[1].name == INVTYPE_HEAD and nativeGroups[1].key == groups[4].key,
                "an explicit Tailoring heading keeps its native title and order when an inferred category shares its key")
            local hoodSearch = ns.RecipeList.Select({recipesById = recipes}, 197, {search = ns.L.classicTailoringHoods}, {},
                function(recipe) return recipe.name end)
            local headSearch = ns.RecipeList.Select({recipesById = recipes}, 197, {search = INVTYPE_HEAD}, {},
                function(recipe) return recipe.name end)
            assert(#hoodSearch == 1 and hoodSearch[1].recipe == recipes[1] and #headSearch == 2,
                "the inferred label finds its recipe and the canonical label covers both uses of the same key")

            local oldBody = INVTYPE_BODY
            INVTYPE_BODY = "Fixture Shirt Slot"
            items[998297] = {"Fixture Armor Class", "Miscellaneous", "INVTYPE_BODY", itemClass.Armor}
            items[998296] = {"Fixture Armor Class", "Miscellaneous", "INVTYPE_SHIRT", itemClass.Armor}
            local shirts = {recipesById = {}}
            for index, output in ipairs({998297, 998296}) do
                shirts.recipesById[index] = {id = index, name = "Fixture Shirt " .. index, legacy = true, learned = true,
                    professionId = 197, outputKind = "item", outputItemID = output}
            end
            local function shirtName(recipe) return recipe.name end
            local shirtRows, _, shirtGroups, shirtSlots = ns.RecipeList.Select(shirts, 197,
                {equipmentSlot = "INVTYPE_BODY"}, {}, shirtName)
            local compatibilityRows = ns.RecipeList.Select(shirts, 197, {equipmentSlot = "INVTYPE_SHIRT"}, {}, shirtName)
            assert(#shirtRows == 2 and #compatibilityRows == 2 and #shirtGroups == 1
                and shirtGroups[1].name == ns.L.classicEquipmentGroups.INVTYPE_SHIRT
                and #shirtSlots == 1 and shirtSlots[1].key == "INVTYPE_BODY" and shirtSlots[1].name == INVTYPE_BODY,
                "native and compatibility shirt tokens share the Shirts group and the saved Body equipment filter")
            INVTYPE_BODY = oldBody
        end
        local armor = assert(visibleRow("Fixture Armor"))
        local plate = assert(visibleRow("Fixture Plate"))
        assert(armor.record.header and armor.record.depth == 0 and plate.record.header and plate.record.depth == 1
            and select(2, ns.RecipeList.CategoryKeys(secondRecipe)) == plate.record.key,
            "the displayed list preserves the native subgroup even when the item subtype identifies a specialty bag")
        local secondRow = assert(visibleRow(secondSmithingRecipe.recipe), "the second native recipe appears under its category")
        secondRow:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(ui.selectedRecipeId == recipeID and ui.preview.rootRecipeId == recipeID
            and GetTradeSkillSelectionIndex() == ownSecond,
            "choosing a Flowcraft recipe updates the graph and selects that exact recipe in Blizzard's craft state")
        do
            local tools, ticker = GetTradeSkillTools, C_Timer.NewTicker
            local snapshot = ns.Catalog.Snapshot().revision
            local facilityRecipe = fallbackRecipes.robe
            local facilityID = recipeKey(professions[1], facilityRecipe)
            local stored = ns.Catalog.Get(facilityID).constraints
            assert(not stored.requirements or #stored.requirements == 0,
                "the fixture starts with a recipe observed without native tools")
            assert(visibleRow(facilityRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            do
                local index, creates = GetTradeSkillSelectionIndex(), nativeCreates
                local buttonEnabled, writes = TradeSkillCreateButton:IsEnabled(), nativeFilter.writes
                GetTradeSkillTools = function(row)
                    assert(row == index and rowAt(row) == facilityRecipe)
                    return "Moonwell", 1, "Alchemy Lab", false, "Fixture Unreported Tool", nil
                end
                local sample = stationDiagnostic()
                assert(sample:find(facilityRecipe.recipe, 1, true) and sample:find("row " .. index, 1, true)
                    and sample:find("GetTradeSkillTools • sampled", 1, true)
                    and sample:find("Moonwell = number 1", 1, true)
                    and sample:find("Alchemy Lab = boolean false", 1, true)
                    and sample:find("Fixture Unreported Tool = nil", 1, true),
                    "station diagnostics report the exact owned row and distinguish numeric, boolean and missing flags")
                GetTradeSkillTools = function() end
                assert(stationDiagnostic():find("GetTradeSkillTools • empty result", 1, true))
                GetTradeSkillTools = nil
                assert(stationDiagnostic():find("GetTradeSkillTools • unavailable", 1, true))
                assert(GetTradeSkillSelectionIndex() == index and ui.selectedRecipeId == facilityID
                    and nativeCreates == creates and TradeSkillCreateButton:IsEnabled() == buttonEnabled
                    and nativeFilter.writes == writes and ns.Catalog.Snapshot().revision == snapshot,
                    "probing native requirements does not select, craft, change filters or update the catalog")
            end
            if client == "era" then
                local probeRequirements, getter = ns.Catalog.ProbeClassicRequirements, ClosestGameObjectPosition
                local getContext, secret = ui.GetClassicRequirementContext, issecretvalue
                local recipe = {id = "legacy:fp:11611:233964:1:1:8925x1", legacy = true, outputItemID = 233964}
                local sample = {name = "Flask of Ancient Knowledge", recipeId = recipe.id, index = 1,
                    outputItemID = recipe.outputItemID, requirements = {{name = "Alchemy Lab", proximityUnchecked = true}},
                    legacy = {name = "GetTradeSkillTools", rows = {}, status = "read"},
                    modern = {name = "C_TradeSkillUI.GetRecipeRequirements", rows = {}, status = "unavailable"}}
                local context, unreadable, distance, calls = {}, {}, 3.125, 0
                ns.Catalog.ProbeClassicRequirements = function() return sample end
                ui.GetClassicRequirementContext = function(id) if id == recipe.id then return context end end
                issecretvalue = function(value) return value == unreadable or (secret and secret(value)) end
                ClosestGameObjectPosition = function(entry)
                    assert(entry == 527677, "the position probe uses the observed game-object entry")
                    calls = calls + 1
                    return 0.123456, 0.789, distance
                end
                local first = stationDiagnostic()
                assert(first:find("Alchemy Lab object 527677 • distance 3.125", 1, true)
                    and not first:find("0.123456", 1, true) and not sample.requirements[1].met,
                    "the diagnostic reports only distance and does not infer a requirement color")
                local before = assert(ns.Diagnostics.CaptureClassicStation(recipe, sample.requirements))
                distance = 12.75
                ns.Diagnostics.RecordClassicStation(before, "Philosopher's Stone")
                assert(not stationDiagnostic():find(ns.L.diagnosticStationRejected, 1, true),
                    "a rejection for a different requirement is not evidence about the lab")
                ns.Diagnostics.RecordClassicStation(before)
                local far = assert(ns.Diagnostics.CaptureClassicStation(recipe, sample.requirements))
                ns.Diagnostics.RecordClassicStation(far, "Alchemy Lab")
                local stale = assert(ns.Diagnostics.CaptureClassicStation(recipe, sample.requirements))
                context, distance = {}, unreadable
                ns.Diagnostics.RecordClassicStation(stale)
                local results = stationDiagnostic()
                assert(results:find("Alchemy Lab object 527677 • restricted result", 1, true)
                    and results:find(ns.L.diagnosticStationAccepted .. " • distance 3.125 at submission", 1, true)
                    and results:find(ns.L.diagnosticStationRejected .. " • distance 12.750 at submission", 1, true),
                    "the diagnostic keeps paired submit readings and rejects stale results after a context change")
                distance = nil
                assert(stationDiagnostic():find("Alchemy Lab object 527677 • result missing", 1, true),
                    "no returned distance is reported without assuming the station is out of range")
                local recordedCalls = calls
                sample.legacySpellID = 999001
                assert(not stationDiagnostic():find("Alchemy Lab object", 1, true) and calls == recordedCalls,
                    "a conflicting spell identity cannot invoke the object probe")
                sample.legacySpellID = nil
                local build = ns.state.clientBuild
                ns.state.clientBuild = "70577"
                assert(not stationDiagnostic():find("Alchemy Lab object", 1, true) and calls == recordedCalls,
                    "a different build cannot use the exact Era evidence")
                ns.state.clientBuild = build
                ns.Catalog.ProbeClassicRequirements, ClosestGameObjectPosition = probeRequirements, getter
                ui.GetClassicRequirementContext, issecretvalue = getContext, secret
            end
            if info.interface == 30403 or info.interface == 30405 then
                -- The archival profession and FlowCraft paths above use the shared Classic UI.
                -- The remaining station and client-specific fixture cases are pinned to installed builds.
                assert(not ns.state.lastError, ns.state.lastError)
                return
            end
            do
                local probeRequirements, getter = ns.Catalog.ProbeClassicRequirements, ClosestGameObjectPosition
                local getContext = ui.GetClassicRequirementContext
                local roast = {id = "legacy:spell:2538", legacy = true, legacySpellID = 2538, outputItemID = 2679}
                local sample = {name = "Charred Wolf Meat", recipeId = roast.id, index = 1,
                    legacySpellID = roast.legacySpellID, outputItemID = roast.outputItemID,
                    requirements = {{name = "Cooking Fire", proximityUnchecked = true}},
                    legacy = {name = "GetTradeSkillTools", rows = {}, status = "read"},
                    modern = {name = "C_TradeSkillUI.GetRecipeRequirements", rows = {}, status = "unavailable"}}
                local context, distance = {}, 2.5
                ns.Catalog.ProbeClassicRequirements = function() return sample end
                ui.GetClassicRequirementContext = function(id) if id == sample.recipeId then return context end end
                ClosestGameObjectPosition = function(entry)
                    assert(entry == 29784, "the cross-client cooking probe uses the exact Basic Campfire entry")
                    return 0.1, 0.2, distance
                end
                local first = assert(ns.Diagnostics.CaptureClassicStation(roast, sample.requirements))
                ns.Diagnostics.RecordClassicStation(first)
                assert(stationDiagnostic():find("Cooking Fire object 29784 • distance 2.500", 1, true)
                    and stationDiagnostic():find(ns.L.diagnosticStationAccepted .. " • distance 2.500 at submission", 1, true)
                    and sample.requirements[1].met == nil,
                    "a verified campfire probe keeps the real craft result without inventing a live range color")
                if client ~= "classic" then
                    local smith = {id = "legacy:spell:2663", legacy = true, legacySpellID = 2663, outputItemID = 2853}
                    sample.recipeId, sample.legacySpellID, sample.outputItemID = smith.id, smith.legacySpellID, smith.outputItemID
                    sample.requirements, distance = {{name = "Anvil", proximityUnchecked = true}}, 13
                    local campfireGetter = ClosestGameObjectPosition
                    ClosestGameObjectPosition = function(entry)
                        assert(entry == 171714, "the anvil probe uses the exact cached object entry")
                        return 0.1, 0.2, distance
                    end
                    local far = assert(ns.Diagnostics.CaptureClassicStation(smith, sample.requirements))
                    ns.Diagnostics.RecordClassicStation(far, "Anvil")
                    local anvil = stationDiagnostic()
                    assert(anvil:find("Anvil object 171714", 1, true) and anvil:find(ns.L.diagnosticStationRejected, 1, true)
                        and not anvil:find(ns.L.diagnosticStationAccepted, 1, true),
                        "a rejection for one focus has no accepted sample from another")
                    sample.recipeId, sample.legacySpellID, sample.outputItemID = roast.id, roast.legacySpellID, roast.outputItemID
                    sample.requirements = {{name = "Cooking Fire", proximityUnchecked = true}}
                    ClosestGameObjectPosition = campfireGetter
                    local cooking = stationDiagnostic()
                    assert(cooking:find(ns.L.diagnosticStationAccepted .. " • distance 2.500 at submission", 1, true)
                        and not cooking:find(ns.L.diagnosticStationRejected, 1, true),
                        "switching professions preserves separate proven station results")
                end
                sample.legacySpellID, roast.legacySpellID = nil, nil
                assert(not ns.Diagnostics.CaptureClassicStation(roast, sample.requirements)
                    and not stationDiagnostic():find("Cooking Fire object", 1, true),
                    "a shared output with no exact cooking spell does not probe a station")
                sample.requirements = {{name = "Kochstelle", stationID = 4, stationSpellID = 2538,
                    proximityUnchecked = true}}
                local localized = assert(ns.Diagnostics.CaptureClassicStation(roast, sample.requirements))
                assert(localized.spellID == 2538 and localized.entry == 29784 and localized.name == "Kochstelle",
                    "exact linkless identity and the station ID qualify the same probe with its localized name")
                ns.Catalog.ProbeClassicRequirements, ClosestGameObjectPosition = probeRequirements, getter
                ui.GetClassicRequirementContext = getContext
            end
            local nearFacilities, requirementTickers = nil, {}
            GetTradeSkillTools = function(index)
                if nearFacilities ~= nil and rowAt(index) == facilityRecipe then
                    return "Alchemist's Stone", true, "Moonwell", nearFacilities, "Alchemy Lab", nearFacilities
                end
            end
            C_Timer.NewTicker = function(interval, callback)
                local tick = {run = callback, Cancel = function(self) self.cancelled = true end}
                if interval == 0.75 then requirementTickers[#requirementTickers + 1] = tick end
                return tick
            end
            local function refreshFacilities()
                local ran = false
                for index = 1, #requirementTickers do
                    local tick = requirementTickers[index]
                    if not tick.cancelled then tick.run(); ran = true end
                end
                if not ran then ui.Refresh() end
                settleEvents()
            end
            local function hasRequirementColor(text, name, available)
                for red, green, caption in text:gmatch("|c%x%x(%x%x)(%x%x)%x%x([^|]+)|r") do
                    local r, g = tonumber(red, 16), tonumber(green, 16)
                    if caption:find(name, 1, true) and ((available and g > r) or (not available and r > g)) then
                        return true
                    end
                end
            end
            local function showsFacilities(text, available)
                return hasRequirementColor(text, "Moonwell", available)
                    and hasRequirementColor(text, "Alchemy Lab", available)
                    and hasRequirementColor(text, "Alchemist's Stone", true)
            end
            local function showsUnverified(text, name)
                local neutral = ns.L.clients.requirementUnknown:match("^(|c%x%x%x%x%x%x%x%x)")
                for color, caption in text:gmatch("(|c%x%x%x%x%x%x%x%x)([^|]+)|r") do
                    if color == neutral and caption:find(name, 1, true) then return true end
                end
            end
            ui.Refresh()
            settleEvents()
            nearFacilities = 1
            refreshFacilities()
            assert(showsUnverified(ui.status:GetText(), "Moonwell") and showsUnverified(ui.status:GetText(), "Alchemy Lab")
                and hasRequirementColor(ui.status:GetText(), "Alchemist's Stone", true),
                "an initial numeric station marker is neutral while an explicit portable tool remains green")
            if client == "era" then
                local readTools, moving = GetTradeSkillTools, IsPlayerMoving
                local messageInfo, focusError = GetGameMessageInfo, SPELL_FAILED_REQUIRES_SPELL_FOCUS
                local fit = ns.Clients.GetCraftBagCapacity
                local input, stock = TradeSkillInputBox, TradeSkillCreateButton
                local setNumber, getNumber, click = input.SetNumber, input.GetNumber, stock.Click
                local operationStatus = ui.message
                local priorJobs = #ns.Queue.GetJobs()
                local amount, presses
                ns.Clients.GetCraftBagCapacity = function(_, _, batch) return batch end
                input.SetNumber = function(_, value) amount = value end
                input.GetNumber = function() return amount end
                IsPlayerMoving = function() return true end
                GetGameMessageInfo = function(code)
                    if code == 19 then return "ERR_SPELL_FAILED_S" end
                    return messageInfo and messageInfo(code)
                end
                SPELL_FAILED_REQUIRES_SPELL_FOCUS = "Requires %s"
                stock.Click = function(self)
                    assert(self == stock and amount == 1 and rowAt(GetTradeSkillSelectionIndex()) == facilityRecipe,
                        "the ordinary craft presses the exact stock Create control")
                    presses = (presses or 0) + 1
                    dispatch("UI_ERROR_MESSAGE", 19, "Requires Moonwell")
                end
                assert(ui.craftOne:IsEnabled())
                ui.craftOne:Fire("OnClick", "LeftButton")
                settleEvents()
                local missingMoonwell = ns.L.clients.requires:format("Moonwell")
                assert(presses == 1 and ui.message == missingMoonwell
                    and ui.status:GetText():find(missingMoonwell, 1, true),
                    "the native named denial remains visible when movement prevents recording cast history")

                IsPlayerMoving = function() return false end
                GetTradeSkillTools = function(index)
                    if rowAt(index) == facilityRecipe then
                        return "Alchemist's Stone", true, "Moonwell", true, "Alchemy Lab", false
                    end
                    return readTools(index)
                end
                dispatch("PLAYER_STOPPED_MOVING")
                refreshFacilities()
                local status = ui.status:GetText()
                assert(hasRequirementColor(status, "Moonwell", true) and hasRequirementColor(status, "Alchemy Lab", false)
                    and ui.craftRequirement == ns.L.clients.requires:format("Alchemy Lab")
                    and not status:find(missingMoonwell, 1, true),
                    "fresh native Moonwell evidence clears its old red denial while the other facility remains missing")
                ns:Emit("EXECUTION_CHANGED", ns.L.execAwaitingCastResult)
                GetTradeSkillTools = readTools
                refreshFacilities()
                assert(ui.status:GetText():find(ns.L.execAwaitingCastResult, 1, true),
                    "a new requirement read preserves an unrelated operation status")
                input.SetNumber, input.GetNumber, stock.Click = setNumber, getNumber, click
                ns.Clients.GetCraftBagCapacity = fit
                IsPlayerMoving, GetGameMessageInfo, SPELL_FAILED_REQUIRES_SPELL_FOCUS = moving, messageInfo, focusError
                local jobs = ns.Queue.GetJobs()
                local fixtureJob = jobs[priorJobs + 1]
                assert(#jobs == priorJobs + 1 and fixtureJob.rootRecipeId == facilityID and ns.Queue.Cancel(fixtureJob.id))
                -- Remove only this test's retired order before the no-order assertions below.
                table.remove(ns.Queue.GetJobs(), priorJobs + 1)
                ns:Emit("EXECUTION_CHANGED", operationStatus)
                assert(visibleRow(facilityRecipe.recipe)):Fire("OnClick", "LeftButton")
                settleEvents()
            end
            local context = assert(ui.GetClassicRequirementContext(facilityID))
            ns:Emit("CLASSIC_REQUIREMENT_ATTEMPT", facilityID, "Moonwell", context)
            assert(hasRequirementColor(ui.status:GetText(), "Moonwell", false))
            dispatch("CRAFT_CLOSE")
            settleEvents()
            assert(hasRequirementColor(ui.status:GetText(), "Moonwell", false)
                and showsUnverified(ui.status:GetText(), "Alchemy Lab")
                and ui.GetClassicRequirementContext(facilityID) == context,
                "an unrelated CraftFrame close keeps the exact current station rejection")
            dispatch("PLAYER_STARTED_MOVING")
            settleEvents()
            assert(showsUnverified(ui.status:GetText(), "Moonwell"), "motion still expires the exact station rejection")
            ui.classicViewToggle:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(showsUnverified(ui.classicDetails.requirements:GetText(), "Moonwell")
                and ui.classicDetails.create:IsEnabled() and ui.classicDetails.createAll:IsEnabled(),
                "an approximate station marker leaves the native craft action available for Blizzard to validate")
            ui.classicViewToggle:Fire("OnClick", "LeftButton")
            settleEvents()
            nearFacilities = false
            refreshFacilities()
            assert(showsFacilities(ui.status:GetText(), false) and ui.craftRequirement
                and ns.Catalog.Snapshot().revision == snapshot,
                "Flowcraft reveals both live missing facilities without rescanning the stored recipe")
            nearFacilities = true
            refreshFacilities()
            assert(showsFacilities(ui.status:GetText(), true) and not ui.craftRequirement,
                "Flowcraft keeps available facilities visible in green after approaching them")
            nearFacilities = 0
            refreshFacilities()
            assert(showsFacilities(ui.status:GetText(), false) and ui.craftRequirement,
                "the numeric zero native availability flag marks both facilities red")

            ui.classicViewToggle:Fire("OnClick", "LeftButton")
            settleEvents()
            local details = ui.classicDetails
            assert(details.requirements:IsVisible() and showsFacilities(details.requirements:GetText(), false)
                and details.status:GetText() == "" and not details.create.enabled and not details.createAll.enabled,
                "Native UI lists all native requirements once and blocks crafting away from the facilities")
            nearFacilities = 1
            refreshFacilities()
            assert(details.requirements:IsVisible() and showsFacilities(details.requirements:GetText(), true)
                and details.create.enabled and details.createAll.enabled and not ui.craftRequirement,
                "both Create actions become ready when numeric one marks the live facilities available")
            do
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                local cached = ns.Catalog.Get(facilityID).constraints.requirements
                assert(cached and cached[2].met and cached[3].met, "the catalog captured the last verified green state")
                local availableTools = GetTradeSkillTools
                local sample = "partial"
                GetTradeSkillTools = function(index)
                    if rowAt(index) ~= facilityRecipe then return availableTools(index) end
                    if sample == "partial" then return "Alchemist's Stone", true, "Moonwell", true end
                    if sample == "unknown" then return "Alchemist's Stone", true, "Moonwell", true, "Alchemy Lab", "pending" end
                    if sample == "error" then error("fixture cannot read station availability") end
                end
                refreshFacilities()
                local text = details.requirements:GetText()
                assert(hasRequirementColor(text, "Alchemist's Stone", true) and hasRequirementColor(text, "Moonwell", true)
                    and showsUnverified(text, "Alchemy Lab") and not details.create:IsEnabled(),
                    "an incomplete station sample preserves verified tools and reports the omitted requirement neutrally")
                sample = "unknown"
                refreshFacilities()
                assert(showsUnverified(details.requirements:GetText(), "Alchemy Lab") and not details.create:IsEnabled(),
                    "a named station with an unreadable flag remains visible without a verified color")
                sample = "empty"
                refreshFacilities()
                local unknown = ns.L.clients.requirementUnknown:format("Alchemist's Stone, Moonwell, Alchemy Lab")
                assert(details.requirements:GetText() == unknown and not details.create:IsEnabled()
                    and not details.createAll:IsEnabled() and TradeSkillCreateButton:IsEnabled(),
                    "a successful empty read retains known requirements neutrally and disables Create")
                sample = "error"
                refreshFacilities()
                assert(details.requirements:GetText() == unknown and not details.create:IsEnabled(),
                    "an unreadable live sample keeps the known requirements neutral")
                GetTradeSkillTools = nil
                refreshFacilities()
                assert(details.requirements:GetText() == unknown and not details.create:IsEnabled(),
                    "loss of the live provider cannot turn a cached station green")
                ui.classicViewToggle:Fire("OnClick", "LeftButton")
                settleEvents()
                assert(ui.status:GetText():find(unknown, 1, true) and not ui.craftRequirement
                    and not hasRequirementColor(ui.status:GetText(), "Moonwell", true)
                    and not hasRequirementColor(ui.status:GetText(), "Moonwell", false),
                    "Flowcraft keeps the last known facility name neutral while live availability is unknown")
                GetTradeSkillTools = availableTools
                refreshFacilities()
                assert(showsFacilities(ui.status:GetText(), true), "a confirmed live read restores the green requirements")
                ui.classicViewToggle:Fire("OnClick", "LeftButton")
                settleEvents()
                assert(details.create:IsEnabled() and details.createAll:IsEnabled())
            end
            nearFacilities = false
            refreshFacilities()
            assert(not details.create.enabled and not details.createAll.enabled,
                "leaving the facilities disables both owned Native UI actions again")
            assert(visibleRow(professions[1].recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(not details.requirements:IsShown() and not ui.craftRequirement and details.create:IsEnabled()
                and GetTradeSkillSelectionIndex() == ownFirst,
                "an unrelated recipe without facilities clears the previous requirements and remains craftable")

            GetTradeSkillTools, C_Timer.NewTicker = tools, ticker
            ns.Catalog.Get(facilityID).constraints = stored
            dispatch("TRADE_SKILL_UPDATE")
            ui.classicViewToggle:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
        end
        armor:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(visibleRow("Fixture Armor").record.collapsed and not visibleRow("Fixture Plate")
            and not visibleRow(secondSmithingRecipe.recipe) and visibleRow(otherSmithingRecipe.recipe)
            and ui.preview.rootRecipeId == recipeID and GetTradeSkillSelectionIndex() == ownSecond,
            "collapsing a category hides only its rows and preserves the selected craft plan")
        visibleRow("Fixture Armor"):Fire("OnClick", "LeftButton")
        settleEvents()
        assert(visibleRow("Fixture Plate") and visibleRow(secondSmithingRecipe.recipe),
            "expanding restores the original subcategory and recipe rows")
        ui.search:SetText("Fixture Tools")
        ui.search:Fire("OnTextChanged", true)
        settleEvents()
        assert(visibleRow(otherSmithingRecipe.recipe) and not visibleRow(secondSmithingRecipe.recipe),
            "search matches a native category name as well as a recipe name")
        ui.search:SetText("")
        ui.search:Fire("OnTextChanged", true)
        settleEvents()
        do
            local pref = ui.saved.perProfession[tostring(ui.professionID)]
            local oldInfo, oldMetadata, itemAPI = GetItemInfo, ui.saved.recipeMeta[recipeID], C_Item
            local oldRequest = itemAPI and itemAPI.RequestLoadItemDataByID
            local nativeSelection, writes = GetTradeSkillSelectionIndex(), nativeFilter.writes
            local head, robe, reagent = fallbackRecipes.head, fallbackRecipes.robe, fallbackRecipes.goods
            local bag, specialty = fallbackRecipes.bag, fallbackRecipes.specialtyBag
            local levels = {[head.output] = 50, [robe.output] = 52, [secondSmithingRecipe.output] = 54,
                [otherSmithingRecipe.output] = 55, [bag.output] = 62, [specialty.output] = 100}
            local requests = {}
            GetItemInfo = function(id)
                if levels[id] then return "Fixture item", "item:" .. id, 2, levels[id] end
                if oldInfo then return oldInfo(id) end
            end
            if itemAPI then
                itemAPI.RequestLoadItemDataByID = function(id) requests[id] = (requests[id] or 0) + 1 end
            end
            ui.saved.recipeMeta[recipeID] = {note = "Fixture text ~52x and 52-"}
            local function search(query)
                ui.search:SetText(query)
                ui.search:Fire("OnTextChanged", true)
                settleEvents()
            end
            local function visible(row) return visibleRow(row.recipe) ~= nil end
            search("52")
            if client == "era" then
                assert(visible(secondSmithingRecipe) and not visible(robe) and not requests[reagent.output],
                    "Era still treats numeric queries as literal name or metadata text")
            else
                assert(visible(robe) and not visible(secondSmithingRecipe) and not visible(reagent)
                    and requests[reagent.output] == 1, "exact item level uses cached values and requests missing metadata once")
                search("50 - 55")
                assert(visible(head) and visible(robe) and visible(secondSmithingRecipe) and visible(otherSmithingRecipe)
                    and not visible(bag), "item level ranges include both endpoints")
                search("~52")
                assert(visible(head) and visible(robe) and visible(secondSmithingRecipe) and not visible(otherSmithingRecipe),
                    "approximate item level covers two levels on either side")
                search("54-50")
                assert(visible(secondSmithingRecipe) and not visible(head) and not visible(robe),
                    "a reversed item level range uses only the first level")
                search("62-100")
                assert(visible(bag) and visible(specialty), "item level bounds are compared numerically across digit lengths")
                pref.equipmentSlot = "INVTYPE_CHEST"
                pref.category = ns.RecipeList.CategoryKeys(ns.Catalog.Get(recipeKey(professions[1], robe)))
                search("50-55")
                assert(visible(robe) and not visible(head) and not visible(secondSmithingRecipe),
                    "item level, native category, and equipment slot filters intersect")
                pref.equipmentSlot, pref.category = nil, nil
                search("52")
                levels[reagent.output] = 52
                local event = client == "anniversary" and "GET_ITEM_INFO_RECEIVED" or "ITEM_DATA_LOAD_RESULT"
                dispatch(event, reagent.output, false)
                settleEvents()
                assert(not visible(reagent), "an unsuccessful item data notification does not repaint the result")
                dispatch(event, reagent.output, true)
                settleEvents()
                assert(visible(robe) and visible(reagent) and requests[reagent.output] == 1,
                    "loaded item data refreshes the current query without another request")
            end
            search("~52x")
            assert(visible(secondSmithingRecipe) and not visible(robe), "a mixed numeric query keeps normal text matching")
            search("52-")
            assert(visible(secondSmithingRecipe) and not visible(robe), "an incomplete range remains literal text")
            assert(nativeFilter.writes == writes and GetTradeSkillSelectionIndex() == nativeSelection
                and ui.selectedRecipeId == recipeID, "item level searches never change native filters or selection")
            GetItemInfo, ui.saved.recipeMeta[recipeID] = oldInfo, oldMetadata
            if itemAPI then itemAPI.RequestLoadItemDataByID = oldRequest end
            search("")
        end
        local function groupChoice(name)
            for _, choice in ipairs(ui.menu.actions) do
                if choice:IsVisible() and choice:GetText():gsub("^%s+", ""):gsub("^✓%s*", "") == name then
                    return choice
                end
            end
        end
        local function chooseGroup(name)
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            local choice = assert(groupChoice(name), "missing profession group " .. name)
            assert(choice:IsEnabled(), "disabled profession group " .. name)
            choice:Fire("OnClick", "LeftButton")
            settleEvents()
        end
        local function chooseSlot(name)
            chooseGroup(ns.L.classicEquipmentSlotFilter)
            local choice = assert(groupChoice(name), "missing profession equipment slot " .. name)
            choice:Fire("OnClick", "LeftButton")
            settleEvents()
        end
        do
            local pref = ui.saved.perProfession[tostring(ui.professionID)]
            local originalKey = ("%d:%s"):format(#consumableHeader, consumableHeader)
            local groupNames = ns.L.classicConsumableGroups
            local observed = {}
            for kind, row in pairs(consumableRecipes) do
                observed[kind] = assert(ns.Catalog.Get(recipeKey(professions[1], row)))
                assert(observed[kind].classicGroup == consumableHeader,
                    "the native consumable heading stays in the catalog")
            end
            local keys = {}
            for _, kind in ipairs({"potion", "elixir", "flask", "genericElixir"}) do
                local parent, subgroup = ns.RecipeList.CategoryKeys(observed[kind])
                assert(parent == originalKey and subgroup, "verified consumables receive subgroups under the original heading")
                keys[kind] = subgroup
            end
            assert(keys.potion ~= keys.elixir and keys.elixir ~= keys.flask and keys.potion ~= keys.flask
                and keys.genericElixir == keys.elixir and observed.genericElixir.classicSubgroup == nil,
                "the audited generic Arcane Elixir joins the known elixirs without changing native metadata")
            local _, unknownKey = ns.RecipeList.CategoryKeys(observed.unknown)
            local _, explicitKey = ns.RecipeList.CategoryKeys(observed.explicit)
            assert(not unknownKey and explicitKey and explicitKey ~= keys.potion
                and observed.explicit.classicSubgroup == nativeConsumableSubgroup,
                "unknown consumables stay in their parent and a meaningful native subgroup beats the inferred subtype")

            local nativeSelection = GetTradeSkillSelectionIndex()
            pref.category = originalKey
            ui.Refresh(true)
            settleEvents()
            assert(pref.category == originalKey and visibleRow(consumableRecipes.unknown.recipe)
                and visibleRow(consumableRecipes.genericElixir.recipe) and visibleRow(nativeConsumableSubgroup),
                "the previously saved Consumables key still filters all recipes under its heading")
            for kind, subClass in pairs({potion = 1, elixir = 2, flask = 3}) do
                local heading = assert(visibleRow(groupNames[subClass]))
                assert(heading.record.header and heading.record.depth == 1 and heading.record.key == keys[kind],
                    "the native Consumables heading shows separate potion, elixir and flask subheads")
            end
            assert(visibleRow(consumableHeader)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(pref.collapsedCategories[originalKey] and not visibleRow(groupNames[1])
                and not visibleRow(consumableRecipes.unknown.recipe) and GetTradeSkillSelectionIndex() == nativeSelection,
                "the original collapse key hides all descendants without moving Blizzard's selected recipe")
            assert(visibleRow(consumableHeader)):Fire("OnClick", "LeftButton")
            settleEvents()
            chooseGroup(groupNames[1])
            assert(visibleRow(consumableRecipes.potion.recipe) and not visibleRow(consumableRecipes.explicit.recipe)
                and not visibleRow(consumableRecipes.unknown.recipe),
                "the inferred Potions filter leaves explicit and unknown recipes in their own groups")

            chooseGroup(consumableHeader)
            local armorKey = ns.RecipeList.CategoryKeys(secondRecipe)
            pref.collapsedCategories[armorKey] = true
            local nativeExpansions, nativeCollapses, nativeWrites = nativeFilter.expansions, nativeFilter.collapses, nativeFilter.writes
            local nativeCount = GetNumTradeSkills()
            chooseGroup(ns.L.classicCollapseGroups)
            assert(pref.category == originalKey and visibleRow(consumableHeader).record.collapsed
                and pref.collapsedCategories[keys.potion] and pref.collapsedCategories[explicitKey]
                and not visibleRow(groupNames[1]) and not visibleRow(consumableRecipes.unknown.recipe),
                "Collapse All saves the matching parent and nested groups without clearing the category filter")

            ui.search:SetText(consumableRecipes.potion.recipe)
            ui.search:Fire("OnTextChanged", true)
            settleEvents()
            assert(visibleRow(consumableRecipes.potion.recipe), "search shows recipes even while their groups are collapsed")
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            for _, label in ipairs({ns.L.classicExpandGroups, ns.L.classicCollapseGroups}) do
                local choice = groupChoice(label)
                assert(not choice or not choice:IsEnabled(), "bulk group actions are unavailable during search")
            end
            ui.menu:Hide()
            ui.search:SetText("")
            ui.search:Fire("OnTextChanged", true)
            settleEvents()
            assert(visibleRow(consumableHeader).record.collapsed,
                "leaving search restores the saved collapsed list")

            chooseGroup(ns.L.classicExpandGroups)
            assert(pref.category == originalKey and visibleRow(groupNames[1])
                and visibleRow(nativeConsumableSubgroup) and visibleRow(consumableRecipes.unknown.recipe)
                and not pref.collapsedCategories[originalKey] and not pref.collapsedCategories[keys.potion]
                and pref.collapsedCategories[armorKey],
                "Expand All restores matching groups and recipes while keeping unrelated groups collapsed")
            assert(ui.selectedRecipeId == recipeID and ui.preview.rootRecipeId == recipeID
                and GetTradeSkillSelectionIndex() == nativeSelection and GetNumTradeSkills() == nativeCount
                and nativeFilter.expansions == nativeExpansions and nativeFilter.collapses == nativeCollapses
                and nativeFilter.writes == nativeWrites,
                "bulk addon group actions preserve the selected plan, Blizzard's recipe list and its hidden headers")
            pref.collapsedCategories[armorKey] = nil
            chooseGroup(ns.L.allGroups)
        end
        do
            local pref = ui.saved.perProfession[tostring(ui.professionID)]
            local oldBagKey = ("%d:%s"):format(#INVTYPE_BAG, INVTYPE_BAG)
            pref.category = oldBagKey
            ui.Refresh(true)
            settleEvents()
            assert(pref.category == oldBagKey and visibleRow(fallbackRecipes.bag.recipe)
                and not visibleRow(fallbackRecipes.specialtyBag.recipe),
                "the saved ordinary bag group keeps its key and excludes specialty bags")
            chooseGroup(ns.L.classicRecipeSpecialtyBags)
            assert(visibleRow(fallbackRecipes.specialtyBag.recipe) and not visibleRow(fallbackRecipes.bag.recipe)
                and not visibleRow(secondSmithingRecipe.recipe),
                "the Specialty Bags filter shows inferred specialty bags while respecting an explicit subgroup")
            chooseGroup(ns.L.allGroups)
        end
        do
            local tools, ticker = GetTradeSkillTools, C_Timer.NewTicker
            local stored = ns.Catalog.Get(recipeID).constraints
            local stationRecipe = fallbackRecipes.head
            local nearStation, facilityReads, facilitySample = false, 0, "full"
            GetTradeSkillTools = function(index)
                if rowAt(index) == stationRecipe then
                    facilityReads = facilityReads + 1
                    if facilitySample == "partial" then return "Fixture Pliers", true end
                    if facilitySample == "empty" then return end
                    if facilitySample == "reordered" then
                        smithingRows[2], smithingRows[3] = smithingRows[3], smithingRows[2]
                        return "Fixture Anvil", true, "Fixture Pliers", true
                    end
                    return "Fixture Anvil", nearStation, "Fixture Pliers", true
                end
                if tools then return tools(index) end
            end
            C_Timer.NewTicker = function(_, callback)
                return {run = callback, Cancel = function(self) self.cancelled = true end}
            end
            stationRecipe.available = 2
            unclassifiedSmithingRecipe.available, unclassifiedSmithingRecipe.difficulty = 3, "trivial"
            otherSmithingRecipe.available, otherSmithingRecipe.difficulty = 0, "easy"
            local nativeWrites, nativeRows, nativeSelection = nativeFilter.writes, GetNumTradeSkills(), GetTradeSkillSelectionIndex()
            local function updateAvailability()
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
            end
            local function visible(recipe) return visibleRow(recipe.recipe) end
            local function checkNativeUnchanged()
                assert(nativeFilter.writes == nativeWrites and GetNumTradeSkills() == nativeRows
                    and GetTradeSkillSelectionIndex() == nativeSelection and ui.selectedRecipeId == recipeID,
                    "addon filters do not write to the native filters or change the selected recipe")
            end
            updateAvailability()
            chooseGroup(ns.L.classicMakeableOnly)
            assert(visible(unclassifiedSmithingRecipe) and not visible(otherSmithingRecipe) and not visible(stationRecipe),
                "Can craft now accepts a trivial recipe with materials and excludes zero counts and an unmet station")
            checkNativeUnchanged()
            nearStation = true
            local stationTicker = assert(ui.classicAvailabilityTicker, "the filter watches live station availability")
            stationTicker.run()
            settleEvents()
            assert(visible(stationRecipe), "Can craft now includes the recipe after its station becomes available")

            updateAvailability()
            facilitySample = "partial"
            updateAvailability()
            assert(not visible(stationRecipe) and visible(unclassifiedSmithingRecipe),
                "a native refresh cannot mark a recipe craftable when one of its known requirements is omitted")
            facilitySample = "empty"
            stationTicker.run()
            settleEvents()
            assert(not visible(stationRecipe) and ui.classicAvailabilityTicker == stationTicker,
                "an empty requirement sample keeps the recipe unverified and polling active")
            facilitySample = "reordered"
            stationTicker.run()
            settleEvents()
            assert(rowAt(2) == fallbackRecipes.robe and rowAt(3) == stationRecipe and not visible(stationRecipe),
                "a same-length native reorder during a poll cannot apply a different recipe's station sample")
            smithingRows[2], smithingRows[3] = smithingRows[3], smithingRows[2]
            facilitySample = "full"
            stationTicker.run()
            settleEvents()
            assert(visible(stationRecipe).available:GetText() == "[2]", "a complete fresh sample restores the available count")
            checkNativeUnchanged()

            updateAvailability()
            local revision = ns.Catalog.Snapshot().revision
            otherSmithingRecipe.available = 4
            updateAvailability()
            assert(visible(otherSmithingRecipe) and ns.Catalog.Snapshot().revision == revision,
                "a native count-only change updates the visible recipes without changing the catalog")
            assert(visible(otherSmithingRecipe).available:GetText() == "[4]", "the live count appears on the recipe row")
            chooseGroup(ns.L.classicSkillUpsOnly)
            assert(not visible(unclassifiedSmithingRecipe) and visible(stationRecipe) and visible(otherSmithingRecipe),
                "Can gain skill combines with Can craft now and excludes genuinely trivial recipes")
            otherSmithingRecipe.available = 0
            updateAvailability()
            assert(not visible(otherSmithingRecipe), "the combined filters remove a recipe when its live count reaches zero")
            chooseGroup(ns.L.classicMakeableOnly)
            assert(not visible(unclassifiedSmithingRecipe) and visible(stationRecipe) and visible(otherSmithingRecipe)
                and not visible(otherSmithingRecipe).available:IsShown(),
                "Can gain skill alone still shows recipes with zero craftable count")
            chooseGroup(ns.L.classicSkillUpsOnly)
            checkNativeUnchanged()

            do
                local owner, root = TradeSkillFrame, UIParent
                local stationID = recipeKey(professions[1], stationRecipe)
                assert(visible(stationRecipe)):Fire("OnClick", "LeftButton")
                settleEvents()
                local exactRow = GetTradeSkillSelectionIndex()
                chooseSlot(INVTYPE_HEAD)
                chooseGroup(ns.L.classicMakeableOnly)
                local pref = ui.saved.perProfession[tostring(ui.professionID)]
                assert(pref.equipmentSlot == "INVTYPE_HEAD" and pref.onlyMakeable
                    and visible(stationRecipe) and not visible(unclassifiedSmithingRecipe)
                    and rowAt(exactRow) == stationRecipe and ui.selectedRecipeId == stationID,
                    "equipment slot and live craftability intersect on the exact selected native recipe")

                local rootWidth, rootHeight = root:GetSize()
                local rootScale, ownerScale = root:GetScale(), owner:GetScale()
                local originalLeft, originalTop = owner.GetLeft, owner.GetTop
                local originalPoint = {owner:GetPoint()}
                local originalPosition = ui.saved.classicPosition
                local originalMover, originalCursor = Flux.WindowMover, GetCursorPosition
                local originalHidePanel = HideUIPanel
                local settings = {enabled = true, savePosition = true, frames = {}}
                local applications, cursorX, cursorY = 0, 180, 400
                GetCursorPosition = function() return cursorX, cursorY end
                -- Model the bottom-left offsets used by FluxUI's saved frame profile.
                Flux.WindowMover = {
                    Settings = function() return settings end,
                    Apply = function(name, frame)
                        assert(name == "TradeSkillFrame" and frame == owner)
                        local position = assert(settings.frames[name])
                        frame:ClearAllPoints()
                        frame:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", position.x, position.y)
                        applications = applications + 1
                    end,
                }
                owner.GetLeft = function(frame)
                    local _, parent, _, x = frame:GetPoint()
                    return parent == root and x or originalLeft(frame)
                end
                owner.GetTop = function(frame)
                    local point, parent, _, _, y = frame:GetPoint()
                    local top = root:GetTop() * root:GetEffectiveScale() / frame:GetEffectiveScale()
                    if parent == root and point == "BOTTOMLEFT" then return frame:GetHeight() + y end
                    return parent == root and top + y or top
                end
                root:SetSize(1250, 1000)
                root:SetScale(0.75)
                owner:SetScale(0.8)
                owner:ClearAllPoints()
                owner:SetPoint("TOPLEFT", root, "TOPLEFT")
                ui.PositionClassicDock(owner)
                ui.classicDrag:Fire("OnMouseDown", "LeftButton")
                cursorX, cursorY = cursorX + 90, cursorY - 60
                ui.classicDrag:Fire("OnUpdate")
                ui.classicDrag:Fire("OnMouseUp", "LeftButton")
                settleEvents()
                local position = assert(ui.saved.classicPosition)
                assert(applications == 1 and owner:GetPoint() == "BOTTOMLEFT"
                    and math.abs(position.x - 120) < 0.1 and math.abs(position.y - 80) < 0.1,
                    "a drag through the scaled FluxUI mover saves normalized profession coordinates")

                local previousPolling = assert(ui.classicAvailabilityTicker)
                local previousCollapses = nativeFilter.collapses
                local dismissed
                HideUIPanel = function(frame)
                    assert(frame == owner and not dismissed and nativeFilter.collapsedArmor
                        and nativeFilter.collapses == previousCollapses + 1 and nativeFilter.writes == nativeWrites,
                        "the managed close restores its owned native headings before Blizzard dismisses the book")
                    dismissed = frame
                    frame:Hide()
                    dispatch("TRADE_SKILL_CLOSE")
                end
                ui.classicClose:Fire("OnClick", "LeftButton")
                settleEvents()
                assert(dismissed == owner and not classic.GetActiveOwner() and not dock:IsVisible() and not rail:IsVisible()
                    and previousPolling.cancelled and not ui.classicAvailabilityTicker,
                    "managed dismissal releases the native owner, floating tabs and availability poller")
                local closedReads = facilityReads
                nearStation = false
                previousPolling.run()
                settleEvents()
                assert(facilityReads == closedReads, "a pending poll cannot sample the closed native profession")

                -- The panel manager initially places the reopened stock window at its default point.
                owner:ClearAllPoints()
                owner:SetPoint("TOPLEFT", root, "TOPLEFT")
                owner:Show()
                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                local polling = assert(ui.classicAvailabilityTicker)
                assert(classic.GetActiveOwner() == owner and dock:GetParent() == owner and rail:IsVisible()
                    and pref.equipmentSlot == "INVTYPE_HEAD" and pref.onlyMakeable and not visible(stationRecipe)
                    and ui.selectedRecipeId == stationID and GetTradeSkillSelectionIndex() == exactRow
                    and polling ~= previousPolling and not polling.cancelled,
                    "reopening restores the owned recipe and both filters with a fresh availability poller")
                checkVisibleShell(owner, rail)
                local geometry = ui.classicMove:Geometry(owner)
                assert(ui.saved.classicPosition == position and math.abs(geometry.x - position.x) < 0.1
                    and math.abs(geometry.y - position.y) < 0.1
                    and (owner:GetRight() + rail:GetWidth() * rail:GetScale()) * geometry.scale < root:GetWidth(),
                    "reopening applies the saved scaled position with the side rail inside the viewport")
                nearStation = true
                polling.run()
                settleEvents()
                assert(visible(stationRecipe) and not visible(unclassifiedSmithingRecipe)
                    and ui.selectedRecipeId == stationID and GetTradeSkillSelectionIndex() == exactRow
                    and nativeFilter.writes == nativeWrites,
                    "the restarted poll makes the exact recipe visible without touching Blizzard's filter controls")

                -- The minimal frame fixture doesn't dispatch inherited visibility scripts.
                root:Hide()
                owner:Fire("OnHide")
                settleEvents()
                assert(owner:IsShown() and not dock:IsVisible() and not rail:IsVisible()
                    and not classic.GetActiveOwner() and polling.cancelled,
                    "loss of UIParent visibility releases the workbench without dismissing the native window")
                root:Show()
                owner:Fire("OnShow")
                settleEvents()
                assert(classic.GetActiveOwner() == owner and dock:IsVisible() and rail:IsVisible()
                    and ui.classicAvailabilityTicker and ui.classicAvailabilityTicker ~= polling
                    and nativeFilter.writes == nativeWrites,
                    "regaining UIParent visibility restores the same profession with fresh polling")

                chooseGroup(ns.L.classicMakeableOnly)
                chooseSlot(ns.L.classicAllEquipmentSlots)
                local externalCollapses, externalExpansions = nativeFilter.collapses, nativeFilter.expansions
                do
                    local originalMenu, menuOwner, actions = MenuUtil, nil, nil
                    MenuUtil = {CreateContextMenu = function(row, generate)
                        menuOwner, actions = row, {}
                        generate(row, {
                            CreateButton = function(_, label, apply) actions[label] = apply end,
                            CreateCheckbox = function(_, label, _, apply) actions[label] = apply end,
                        })
                    end}
                    local nativeDismissals = 0
                    HideUIPanel = function(frame)
                        assert(frame == owner)
                        nativeDismissals = nativeDismissals + 1
                        frame:Hide()
                        dispatch("TRADE_SKILL_CLOSE")
                    end
                    -- Classic's ToggleGameMenu offers Escape to the menu manager first.
                    local function pressEscape()
                        if menuOwner then menuOwner = nil else HideUIPanel(owner) end
                    end
                    local recipeRow = assert(visible(stationRecipe))
                    recipeRow:Fire("OnClick", "RightButton")
                    assert(menuOwner == recipeRow and actions[ns.L.favorite] and actions[ns.L.classicTrackRecipe]
                        and not ui.menu:IsShown(), "Classic recipe context actions open in Blizzard's menu manager")
                    local editNote = assert(actions[ns.L.editNote])
                    menuOwner = nil
                    editNote()
                    assert(ui.menu:IsShown() and ui.menu.recipeId == stationID and ui.menu.editor:IsVisible(),
                        "the managed menu opens the existing editor for that exact recipe")
                    ui.menu.editor:Fire("OnEscapePressed")
                    assert(not ui.menu:IsShown() and owner:IsVisible(), "the focused editor clears before the profession")
                    recipeRow:Fire("OnClick", "RightButton")
                    pressEscape()
                    assert(not menuOwner and nativeDismissals == 0 and owner:IsVisible()
                        and ui.selectedRecipeId == stationID and GetTradeSkillSelectionIndex() == exactRow,
                        "the first Escape dismisses the managed menu and leaves the exact selection open")
                    ui.estimate:Fire("OnClick", "LeftButton")
                    assert(menuOwner == ui.estimate and (actions[ns.L.pricesAuto] or actions["> " .. ns.L.pricesAuto])
                        and not ui.menu:IsShown(), "Classic price choices use the native menu manager")
                    pressEscape()
                    assert(not menuOwner and nativeDismissals == 0 and owner:IsVisible()
                        and ui.selectedRecipeId == stationID and GetTradeSkillSelectionIndex() == exactRow,
                        "Escape closes the price choices before dismissing the profession")
                    pressEscape()
                    assert(nativeDismissals == 1 and not owner:IsVisible(),
                        "the next Escape follows the native panel-manager dismissal path")
                    MenuUtil = originalMenu
                end
                settleEvents()
                assert(not nativeFilter.collapsedArmor and nativeFilter.collapses == externalCollapses,
                    "external dismissal does not mutate an unreadable native list")
                foreignKind = "linked"
                owner:Show()
                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                assert(ui.classicReadOnly:IsVisible() and nativeFilter.collapses == externalCollapses
                    and nativeFilter.expansions == externalExpansions and nativeFilter.writes == nativeWrites,
                    "the reopened linked book cannot consume or apply the owned header snapshot")
                owner:Hide()
                dispatch("TRADE_SKILL_CLOSE")
                settleEvents()
                foreignKind = nil
                owner:Show()
                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                ui.ShowStock()
                assert(nativeFilter.collapsedArmor and nativeFilter.collapses == externalCollapses + 1
                    and nativeFilter.writes == nativeWrites,
                    "stock view can restore a header carried through external dismissal and a linked session")
                ui.ShowWorkbench(true)
                settleEvents()
                HideUIPanel, Flux.WindowMover, GetCursorPosition = originalHidePanel, originalMover, originalCursor
                ui.saved.classicPosition = originalPosition
                owner.GetLeft, owner.GetTop = originalLeft, originalTop
                owner:ClearAllPoints()
                if originalPoint[1] then owner:SetPoint((table.unpack or unpack)(originalPoint, 1, 5)) end
                owner:SetScale(ownerScale)
                root:SetSize(rootWidth, rootHeight)
                root:SetScale(rootScale)
                ui.PositionClassicDock(owner)
                settleEvents()
            end

            GetTradeSkillTools, C_Timer.NewTicker = tools, ticker
            ns.Catalog.Get(recipeID).constraints = stored
            stationRecipe.available = nil
            unclassifiedSmithingRecipe.available, unclassifiedSmithingRecipe.difficulty = nil, nil
            otherSmithingRecipe.available, otherSmithingRecipe.difficulty = nil, nil
            assert(visibleRow(professions[1].recipe)):Fire("OnClick", "LeftButton")
            updateAvailability()
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
        end
        do
            local pref = ui.saved.perProfession[tostring(ui.professionID)]
            local nativeSelection, writes = GetTradeSkillSelectionIndex(), nativeFilter.writes
            local menuAPI, slotRadios = MenuUtil, {}
            MenuUtil = {CreateContextMenu = function(owner, generate)
                assert(owner == ui.recipeFilter)
                generate(owner, {CreateButton = function(_, label)
                    if label ~= ns.L.classicEquipmentSlotFilter then return {} end
                    return {CreateRadio = function(_, slot, checked, activate)
                        slotRadios[slot] = {checked = checked, activate = activate}
                    end}
                end})
            end}
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            assert(slotRadios[ns.L.classicAllEquipmentSlots].checked())
            local chest = assert(slotRadios[INVTYPE_CHEST])
            chest.activate()
            MenuUtil = menuAPI
            settleEvents()
            assert(chest.checked() and pref.equipmentSlot == "INVTYPE_CHEST" and visibleRow(fallbackRecipes.robe.recipe)
                and not visibleRow(fallbackRecipes.head.recipe) and not visibleRow(secondSmithingRecipe.recipe)
                and ui.recipeFilterClear:IsVisible(), "the Chest filter includes a robe by its actual equip slot")
            chooseSlot(INVTYPE_BAG)
            assert(visibleRow(fallbackRecipes.bag.recipe) and visibleRow(fallbackRecipes.specialtyBag.recipe)
                and visibleRow(secondSmithingRecipe.recipe) and not visibleRow(fallbackRecipes.robe.recipe),
                "the Bag filter finds equipped bags across different native categories")
            chooseGroup("Fixture Plate")
            assert(pref.category and pref.equipmentSlot == "INVTYPE_BAG" and visibleRow(secondSmithingRecipe.recipe)
                and not visibleRow(fallbackRecipes.bag.recipe), "slot and native subgroup filters intersect")
            ui.search:SetText(fallbackRecipes.bag.recipe)
            ui.search:Fire("OnTextChanged", true)
            settleEvents()
            assert(not visibleRow(secondSmithingRecipe.recipe) and not visibleRow(fallbackRecipes.bag.recipe),
                "search respects the active slot and native subgroup filters")
            chooseGroup(ns.L.allGroups)
            assert(pref.equipmentSlot == "INVTYPE_BAG" and visibleRow(fallbackRecipes.bag.recipe),
                "clearing the subgroup leaves the saved equipment slot active")
            ui.search:SetText("")
            ui.search:Fire("OnTextChanged", true)
            settleEvents()
            chooseSlot(ns.L.classicAllEquipmentSlots)
            assert(not pref.equipmentSlot and visibleRow(fallbackRecipes.head.recipe) and visibleRow(fallbackRecipes.robe.recipe)
                and not ui.recipeFilterClear:IsVisible() and nativeFilter.writes == writes
                and GetTradeSkillSelectionIndex() == nativeSelection and ui.selectedRecipeId == recipeID,
                "slot filtering and clearing leave the native filters and recipe selection untouched")

            local weaponItems, sample = {998240, 998241}, {recipesById = {}}
            for index, slot in ipairs({"INVTYPE_WEAPON", "INVTYPE_2HWEAPON"}) do
                local output = weaponItems[index]
                items[output] = {"Fixture Weapons", "Fixture Swords", slot, 2}
                sample.recipesById[index] = {id = index, name = slot, learned = true, legacy = true, professionId = 164,
                    outputKind = "item", outputItemID = output, classicGroup = "Fixture Swords"}
            end
            local visible, _, _, slots = ns.RecipeList.Select(sample, 164, {equipmentSlot = "INVTYPE_2HWEAPON"}, {},
                function(recipe) return recipe.name end)
            assert(#visible == 1 and visible[1].recipe.outputItemID == weaponItems[2] and #slots == 2,
                "the dedicated two-hand slot excludes one-hand weapons inside the same native group")
        end
        chooseGroup("Fixture Plate")
        local _, subgroupKey = ns.RecipeList.CategoryKeys(secondRecipe)
        assert(ui.saved.perProfession[tostring(ui.professionID)].category == subgroupKey and visibleRow(secondSmithingRecipe.recipe)
            and not visibleRow(otherSmithingRecipe.recipe), "the group menu can filter the native nested category")
        chooseGroup(ns.L.allGroups)
        assert(visibleRow(otherSmithingRecipe.recipe), "clearing the group restores recipes from other categories")
        do
            ui.ShowStock()
            settleEvents()
            nativeFilter.subclass, nativeFilter.slot, nativeFilter.hideAll = 2, 1, true
            if client ~= "era" then nativeFilter.makeable, nativeFilter.level, nativeFilter.name = true, {72, 81}, "stock search" end
            if client == "classic" then nativeFilter.skillUps = true end
            assert(GetNumTradeSkills() == 0)
            local function checkStockFilters()
                assert(nativeFilter.subclass == 2 and nativeFilter.slot == 1, "stock restores its exact native category and slot")
                if client ~= "era" then
                    assert(nativeFilter.makeable and nativeFilter.level[1] == 72 and nativeFilter.level[2] == 81
                        and nativeFilter.name == "stock search", "stock restores its exact makeable, range and name filters")
                end
                if client == "classic" then assert(nativeFilter.skillUps, "stock restores its skill-up filter") end
            end
            local writes = nativeFilter.writes
            ns.Execution.IsBusy = function() return true end
            ui.ShowWorkbench(true)
            settleEvents()
            assert(nativeFilter.writes == writes and GetNumTradeSkills() == 0,
                "the default workbench waits to borrow stock filters while a craft is active")
            local previousAPI = C_TradeSkillUI
            C_TradeSkillUI = C_TradeSkillUI or {}
            local previousChanging = C_TradeSkillUI.IsDataSourceChanging
            local changing = true
            C_TradeSkillUI.IsDataSourceChanging = function() return changing end
            ns.Execution.IsBusy = wasBusy
            ns:Emit("EXECUTION_CHANGED")
            settleEvents()
            assert(nativeFilter.writes == writes and GetNumTradeSkills() == 0,
                "a changing native source cannot reset the old session's inherited filters")
            changing = false
            nativeFilter.afterWrite = function(field) if field == "subclass" then changing = true end end
            ns:Emit("EXECUTION_CHANGED")
            settleEvents()
            assert(nativeFilter.writes == writes + 1 and not nativeFilter.subclass and nativeFilter.slot == 1,
                "a source change during the first setter stops the remaining writes until the book is stable")
            nativeFilter.afterWrite = nil
            C_TradeSkillUI.IsDataSourceChanging = previousChanging
            C_TradeSkillUI = previousAPI
            ns:Emit("EXECUTION_CHANGED")
            settleEvents()
            assert(not nativeFiltered() and GetNumTradeSkills() > 0 and visibleRow(otherSmithingRecipe.recipe)
                and GetTradeSkillSelectionIndex() == ownSecond,
                "the default workbench reads the complete native rows even when inherited filters hid every row")
            ui.ShowStock()
            settleEvents()
            checkStockFilters()
            ui.ShowWorkbench(true)
            settleEvents()
            local previousHide, dismissed = HideUIPanel, false
            HideUIPanel = function(owner)
                checkStockFilters()
                dismissed = owner == TradeSkillFrame
                owner:Hide()
            end
            ui.classicClose:Fire("OnClick", "LeftButton")
            settleEvents()
            HideUIPanel = previousHide
            assert(dismissed and not TradeSkillFrame:IsShown(), "Flowcraft restores borrowed stock filters before native close")
            nativeFilter.hideAll = nil
            TradeSkillFrame:Show()
            dispatch("TRADE_SKILL_SHOW")
            settleEvents()
            assert(not nativeFiltered() and GetTradeSkillSelectionIndex() == ownSecond,
                "reopening the owned workbench again defaults to all native rows without changing the saved selection")

            ui.ShowStock()
            settleEvents()
            local setSubclass, attempts = SetTradeSkillSubClassFilter, 0
            previousAPI = C_TradeSkillUI
            C_TradeSkillUI = C_TradeSkillUI or {}
            previousChanging = C_TradeSkillUI.IsDataSourceChanging
            C_TradeSkillUI.IsDataSourceChanging = function() return changing end
            changing = false
            nativeFilter.hideAll = true
            SetTradeSkillSubClassFilter = function(index, ...)
                if index == 0 then
                    attempts, changing = attempts + 1, true
                    return
                end
                return setSubclass(index, ...)
            end
            ui.ShowWorkbench(true)
            settleEvents()
            changing = false
            ns:Emit("EXECUTION_CHANGED")
            settleEvents()
            assert(attempts == 1 and nativeFilter.subclass == 2 and not nativeFilter.slot and GetNumTradeSkills() == 0,
                "an accepted nil no-op is attempted once while the same book remains empty and other filters resume")
            SetTradeSkillSubClassFilter = setSubclass
            C_TradeSkillUI.IsDataSourceChanging = previousChanging
            C_TradeSkillUI = previousAPI
            ui.ShowStock()
            settleEvents()
            checkStockFilters()
            nativeFilter.hideAll = nil
            ui.ShowWorkbench(true)
            settleEvents()
            assert(not nativeFiltered(), "a new workbench view can again neutralize inherited native filters")
        end
        visibleRow(secondSmithingRecipe.recipe).favorite:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(ui.recipeRows[1].record.header and ui.recipeRows[1].record.name == ns.L.favorites,
            "a learned favorite appears in its own section above the native categories")
        visibleRow(secondSmithingRecipe.recipe).favorite:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(not visibleRow(ns.L.favorites), "removing the last favorite removes the empty section")
        visibleRow(secondSmithingRecipe.recipe).favorite:Fire("OnClick", "LeftButton")
        chooseGroup("Fixture Plate")
        chooseSlot(INVTYPE_BAG)
        chooseGroup(ns.L.favorites)
        ui.search:SetText(secondSmithingRecipe.recipe)
        ui.search:Fire("OnTextChanged", true)
        settleEvents()
        local pref = ui.saved.perProfession[tostring(ui.professionID)]
        local previousSort = pref.sort
        assert(pref.filter == "favorites" and pref.category == subgroupKey and pref.search ~= ""
            and pref.equipmentSlot == "INVTYPE_BAG"
            and ui.recipeFilterClear:IsVisible() and not visibleRow(otherSmithingRecipe.recipe))
        nativeFilter.subclass, nativeFilter.slot = true, true
        if client ~= "era" then nativeFilter.makeable, nativeFilter.level, nativeFilter.name = true, {72, 81}, "stock search" end
        if client == "classic" then nativeFilter.skillUps = true end
        local nativeWrites = nativeFilter.writes
        ns.Execution.IsBusy = function() return true end
        ui.recipeFilterClear:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(pref.filter == "all" and not pref.category and not pref.group and not pref.equipmentSlot
            and pref.search == "" and pref.sort == previousSort
            and not ui.recipeFilterClear:IsVisible() and ui.search:GetText() == "" and visibleRow(otherSmithingRecipe.recipe)
            and ui.saved.recipeMeta[recipeID].favorite and ui.selectedRecipeId == recipeID,
            "one click clears search and filtering while preserving sorting, favorites and the selected recipe")
        assert(nativeFiltered() and nativeFilter.writes == nativeWrites and ns.Catalog.Get(recipeID).learned,
            "the native portion of clearing filters waits for the craft without dropping temporarily hidden recipes")
        ns.Execution.IsBusy = wasBusy
        ns:Emit("EXECUTION_CHANGED")
        settleEvents()
        assert(not nativeFiltered() and nativeFilter.writes > nativeWrites and GetTradeSkillSelectionIndex() == ownSecond
            and ui.selectedRecipeId == recipeID and visibleRow(otherSmithingRecipe.recipe),
            "after crafting, clearing inherited native filters restores the complete list and the canonical selection")
        ui.ShowStock()
        settleEvents()
        assert(not nativeFiltered(), "an explicit Clear Filters discards the original native filter snapshot")
        ui.ShowWorkbench(true)
        settleEvents()
        visibleRow(secondSmithingRecipe.recipe).favorite:Fire("OnClick", "LeftButton")
        settleEvents()
        local fullListHeight = ui.listPane:GetHeight()
        ui.listPane:SetHeight(130)
        ui.RenderRecipes()
        assert(ui.recipeSlider:IsVisible() and ui.recipeSlider.orientation == "VERTICAL")
        local firstVisible = ui.recipeRows[1].record
        ui.recipeSlider:Fire("OnValueChanged", 1)
        assert(ui.recipeRows[1].record ~= firstVisible and ui.recipeSlider.value == 1,
            "dragging the recipe scrollbar advances through category headers and recipe rows")
        ui.recipeSlider:Fire("OnValueChanged", ui.recipeSlider.maximum)
        assert(visibleRow(unclassifiedSmithingRecipe.recipe) and ui.recipeSlider.value == ui.recipeSlider.maximum
            and ui.selectedRecipeId == recipeID and GetTradeSkillSelectionIndex() == ownSecond,
            "mixed-height rows scroll to the final recipe while retaining the selected craft")
        ui.listPane:SetHeight(fullListHeight)
        ui.RenderRecipes()
        assert(not ui.recipeSlider:IsVisible(), "the recipe scrollbar hides when every row fits")
        local wideScreen = UIParent:GetWidth()
        UIParent:SetWidth(360)
        dispatch("DISPLAY_SIZE_CHANGED")
        settleEvents()
        assert(ui.window:IsVisible() and ui.listPane:IsVisible() and ui.selectedRecipeId == recipeID
            and dock:GetWidth() * dock:GetScale() <= UIParent:GetWidth()
            and TradeSkillFrame:GetWidth() < stockWidth and TradeSkillFrame:GetHeight() < stockHeight,
            "a small display can fit the combined shell below both stock dimensions without leaving old edges exposed")
        checkVisibleShell(TradeSkillFrame, rail)
        UIParent:SetWidth(wideScreen)
        dispatch("DISPLAY_SIZE_CHANGED")
        settleEvents()
        assert(dock.layoutSide == "inside" and ui.preview.rootRecipeId == recipeID,
            "a wider display restores the integrated layout without changing the selected recipe")
        checkVisibleShell(TradeSkillFrame, rail)
        checkInlineCraftPreferences(ui)
        observe(professions[1], true)
        checkTab(professions[1]):Fire("OnClick")
        assert(casts == 0, "clicking the active profession must not cast it again")
        local sharedList, nativeToggle, expandedWidth = ui.listPane, assert(ui.classicViewToggle), TradeSkillFrame:GetWidth()
        local selectedRecipe, selectedIndex = ui.selectedRecipeId, GetTradeSkillSelectionIndex()
        nativeToggle:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(nativeToggle:IsVisible() and ui.classicDetails:IsVisible() and not ui.plan:IsVisible()
            and ui.listPane == sharedList and sharedList:IsVisible() and dock:IsVisible()
            and ui.classicCover:IsVisible() and TradeSkillFrame:GetWidth() > stockWidth
            and ui.selectedRecipeId == selectedRecipe and GetTradeSkillSelectionIndex() == selectedIndex,
            "Native UI switches the right pane while retaining the shared shell, recipe list and native selection")
        checkRecipeDensity(20)
        checkNativePresentation(true)
        checkVisibleShell(TradeSkillFrame, rail)
        assert(ui.classicDetails.recipe and ui.classicDetails.recipe.id == selectedRecipe,
            "Native UI renders the details of the current selection")
        do
            local pane, itemAPI = ui.classicDetails, C_Item
            local getItem, palette, nativeDescription = GetItemInfo, ITEM_QUALITY_COLORS, GetTradeSkillDescription
            local apiItem, apiQuality = itemAPI and itemAPI.GetItemInfo, itemAPI and itemAPI.GetItemQualityByID
            local title, rim, measure = pane.output.title, pane.output.rim, assert(pane.descriptionMeasure)
            local titleColor, rimColor, qualityOverride, description, measuredHeight
            local setColor, setRim, getHeight = title.SetTextColor, rim.SetColorTexture, measure.GetStringHeight
            title.SetTextColor = function(self, r, g, b, a)
                titleColor = {r, g, b}
                setColor(self, r, g, b, a)
            end
            rim.SetColorTexture = function(self, r, g, b, a)
                rimColor = {r, g, b}
                setRim(self, r, g, b, a)
            end
            measure.GetStringHeight = function() return measuredHeight or 0 end
            local function itemInfo(id)
                if id == secondSmithingRecipe.output then
                    return "Fixture Rare Output", "|Hitem:" .. id .. "|h[Fixture Rare Output]|h", 3, 80
                end
                if getItem then return getItem(id) end
            end
            GetItemInfo = itemInfo
            if itemAPI then
                itemAPI.GetItemInfo = itemInfo
                itemAPI.GetItemQualityByID = function(item)
                    local id = type(item) == "string" and tonumber(item:match("item:(%d+)")) or item
                    if id == secondSmithingRecipe.output then return qualityOverride end
                end
            end
            ITEM_QUALITY_COLORS = {[3] = {r = 0.1, g = 0.4, b = 0.9}, [4] = {r = 0.6, g = 0.2, b = 0.9}}
            GetTradeSkillDescription = function(index)
                if rowAt(index) == secondSmithingRecipe then return description end
                if nativeDescription then return nativeDescription(index) end
            end
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(pane.output.quality == 3 and titleColor[1] == 0.1 and titleColor[2] == 0.4 and titleColor[3] == 0.9
                and rimColor[1] == 0.1 and rimColor[2] == 0.4 and rimColor[3] == 0.9,
                "the selected title and icon rim use item quality from the third GetItemInfo return")
            if itemAPI then
                qualityOverride = 4
                ui.Refresh(true)
                assert(pane.output.quality == 4 and titleColor[1] == 0.6,
                    "verified item quality by ID takes precedence when the client provides it")
            end

            description, measuredHeight = ("A long native recipe description with wrapped words. "):rep(15), 420
            ui.Refresh(true)
            assert(pane.description:IsVisible() and pane.description.wordWrap and measure:GetText() == description
                and pane.description:GetHeight() < measuredHeight and pane.reagentTitle:IsVisible()
                and pane.output.fullDescription == description,
                "a long description wraps inside a bounded body and remains readable in the output tooltip")
            local previousTooltip, tooltipLine = GameTooltip
            GameTooltip = {SetOwner = function(_, owner) assert(owner == pane.output) end,
                SetHyperlink = function() end, AddLine = function(_, line, _, _, _, wrap)
                    if wrap then tooltipLine = line end
                end, Show = function() end}
            pane.output:Fire("OnEnter")
            GameTooltip = previousTooltip
            assert(tooltipLine == description, "the output tooltip includes the full wrapped recipe description")
            local longHeight = pane.description:GetHeight()
            description, measuredHeight = "Short description.", 14
            ui.Refresh(true)
            assert(pane.description:GetHeight() < longHeight and not pane.output.fullDescription,
                "a short description frees its extra space and clears the previous tooltip text")

            local favorite = assert(pane.favoriteRecipe)
            local previousFavorite = not not (ui.saved.recipeMeta[recipeID] and ui.saved.recipeMeta[recipeID].favorite)
            favorite:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(favorite.favorite ~= previousFavorite and ui.selectedRecipeId == recipeID,
                "the Native UI favorite shares recipe metadata and keeps the selected native row")
            assert(visibleRow(unclassifiedSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(pane.output.quality == nil and titleColor[1] > titleColor[3] and rimColor[1] > rimColor[3]
                and not favorite.favorite,
                "moving to an unverified output resets the title color and favorite mark for the new selection")
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(favorite.favorite ~= previousFavorite, "the detail favorite returns to the selected recipe's saved value")
            favorite:Fire("OnClick", "LeftButton")
            settleEvents()

            GetItemInfo, ITEM_QUALITY_COLORS, GetTradeSkillDescription = getItem, palette, nativeDescription
            if itemAPI then itemAPI.GetItemInfo, itemAPI.GetItemQualityByID = apiItem, apiQuality end
            title.SetTextColor, rim.SetColorTexture, measure.GetStringHeight = setColor, setRim, getHeight
            ui.Refresh(true)
        end
        local quote, quoteRevision = ns.RecipeProfit.Quote, ns.RecipeProfit.Revision
        local quoteMode = "cost"
        ns.RecipeProfit.Revision = function(catalog, status) return quoteRevision(catalog, status) .. quoteMode end
        ns.RecipeProfit.Quote = function(recipe, catalog)
            if recipe.id ~= recipeID then return quote(recipe, catalog) end
            assert(recipe.learned and recipe.completeness == "complete" and catalog.recipesById[recipeID])
            if quoteMode == "cost" then return {text = ns.L.recipeProfitUnknown}, 12345 end
            return {text = "Fixture sale profit"}
        end
        visibleRow(secondSmithingRecipe.recipe):Fire("OnClick", "LeftButton")
        settleEvents()
        assert(ui.classicDetails.recipe and ui.classicDetails.recipe.id == recipeID
            and GetTradeSkillSelectionIndex() == ownSecond,
            "the same recipe list updates Native UI details and the exact native craft row")
        assert(ui.classicDetails.estimateCost:IsVisible()
            and ui.classicDetails.estimateCost:GetText():find(ns.Pricing.FormatCopper(12345), 1, true)
            and not ui.classicDetails.estimateProfit:IsVisible(), "the details show a verified cost when the sale price is unknown")
        quoteMode = "profit"
        ui.Refresh(true)
        settleEvents()
        assert(not ui.classicDetails.estimateCost:IsVisible() and ui.classicDetails.estimateProfit:IsVisible()
            and ui.classicDetails.estimateProfit:GetText():find("Fixture sale profit", 1, true),
            "the details refresh a known profit independently of the cost line")
        ns.RecipeProfit.Quote, ns.RecipeProfit.Revision = quote, quoteRevision
        local useOne, useAll = ns.Execution.CreateSelected, ns.Execution.CraftSelected
        local one, all
        ns.Execution.CreateSelected = function() error("Native Details must not use the Flowcraft order builder") end
        ns.Execution.CraftSelected = function(id, createAll, _, maximum, fromClick, options)
            assert(fromClick and options and options.classicNativeDetails, "the native click must request a direct craft")
            local request = {recipeId = id, count = maximum}
            if createAll then all = request else one = request end
            return true
        end
        do
            local pane = ui.classicDetails
            local flowQuantity, savedQuantity = ui.quantity:GetText(), ui.saved.quantity
            local clearFocus, quantityFocused = pane.quantity.ClearFocus, false
            pane.quantity.ClearFocus = function(self)
                quantityFocused = false
                clearFocus(self)
            end
            assert(pane.decrement:IsVisible() and pane.increment:IsVisible(), "the owned item recipe shows both quantity steps")
            pane.quantity:SetText("3")
            pane.quantity:Fire("OnEnterPressed")
            quantityFocused = true
            pane.decrement:Fire("OnClick", "LeftButton")
            assert(tonumber(pane.quantity:GetText()) == 2 and not quantityFocused,
                "decrement changes the operation count by one and releases quantity focus")
            quantityFocused = true
            pane.increment:Fire("OnClick", "LeftButton")
            assert(tonumber(pane.quantity:GetText()) == 3 and not quantityFocused
                and ui.quantity:GetText() == flowQuantity and ui.saved.quantity == savedQuantity,
                "increment releases quantity focus and native controls leave the Flowcraft amount unchanged")
            pane.quantity.ClearFocus = clearFocus
            pane.quantity:SetText("9999")
            pane.quantity:Fire("OnEnterPressed")
            pane.increment:Fire("OnClick", "LeftButton")
            assert(tonumber(pane.quantity:GetText()) == 9999, "increment respects the upper operation limit")
            pane.quantity:SetText("0")
            pane.quantity:Fire("OnEnterPressed")
            assert(tonumber(pane.quantity:GetText()) == 1, "Enter normalizes an invalid zero count to one")
            pane.decrement:Fire("OnClick", "LeftButton")
            assert(tonumber(pane.quantity:GetText()) == 1, "decrement respects the lower operation limit")
            pane.quantity:SetText("3")
            pane.quantity:Fire("OnEnterPressed")

            secondSmithingRecipe.available = 0
            dispatch("BAG_UPDATE_DELAYED")
            settleEvents()
            assert(not pane.createAll:IsEnabled() and pane.quantity:GetText() == "3",
                "a bag refresh disables Create All at zero available without changing the requested operations")
            secondSmithingRecipe.available = 7
            dispatch("BAG_UPDATE_DELAYED")
            settleEvents()
            assert(pane.createAll:IsEnabled() and pane.createAll:GetText():find("7", 1, true)
                and pane.quantity:GetText() == "3", "Create All reflects live craftability without overwriting the request")
            secondSmithingRecipe.available = nil

            active = nil
            ui.RenderClassicDetails()
            assert(pane:IsVisible() and not pane.recipe and not pane.create:IsEnabled() and not pane.createAll:IsEnabled(),
                "an unavailable profession disables both native actions even while the quantity is retained")
            pane.create:Fire("OnClick", "LeftButton")
            pane.createAll:Fire("OnClick", "LeftButton")
            assert(not one and not all, "an unowned pane cannot submit a craft")
            active = professions[1]
            ui.RenderClassicDetails()
            settleEvents()
            assert(pane.recipe.id == recipeID and GetTradeSkillSelectionIndex() == ownSecond
                and pane.quantity:GetText() == "3" and ui.quantity:GetText() == flowQuantity and ui.saved.quantity == savedQuantity,
                "the same recipe returns with its original request while Flowcraft's quantity stays independent")
        end
        TradeSkillCreateButton:SetEnabled(false)
        ui.Refresh(true)
        assert(not ui.classicDetails.create.enabled and not ui.classicDetails.createAll.enabled,
            "Native UI disables both actions while the native recipe cannot be created")
        TradeSkillCreateButton:SetEnabled(true)
        ui.Refresh(true)
        assert(ui.classicDetails.create.enabled and ui.classicDetails.createAll.enabled)
        secondSmithingRecipe.altVerb = "Fixture Single"
        ui.Refresh(true)
        assert(ui.classicDetails.create:GetText() == secondSmithingRecipe.altVerb
            and ui.classicDetails.create.enabled and not ui.classicDetails.createAll:IsShown()
            and not ui.classicDetails.quantity:IsShown() and not ui.classicDetails.decrement:IsShown()
            and not ui.classicDetails.increment:IsShown(),
            "a native alternate verb keeps its label and restricts the recipe to a single craft")
        ui.classicDetails.create:Fire("OnClick", "LeftButton")
        assert(one and one.recipeId == recipeID and one.count == 1,
            "a native alternate action creates one craft with a larger saved quantity")
        secondSmithingRecipe.altVerb = nil
        ui.Refresh(true)
        do
            local ready, process = ui.ReadyCraftChain, ns.Execution.ProcessClick
            local job = {rootRecipeId = recipeID}
            local task = {recipeId = recipeKey(professions[1], unclassifiedSmithingRecipe), remainingExecutions = 1}
            local continuation = {job = job, task = task}
            local continuations = 0
            ui.ReadyCraftChain = function() return continuation end
            ns.Execution.ProcessClick = function(queuedJob, queuedTask)
                assert(queuedJob == job and queuedTask == task)
                continuations = continuations + 1
                continuation = nil
                return true
            end
            local pane, getInfo = ui.classicDetails, GetTradeSkillInfo
            local nativeCount = 7
            GetTradeSkillInfo = function(index)
                local name, kind, count, expanded, verb = getInfo(index)
                if index == ownSecond then count = nativeCount end
                return name, kind, count, expanded, verb
            end
            ui.RenderClassicDetails()
            assert(pane.createAll:GetText() == ns.L.craftAll .. " [7]")
            local clearFocus, quantityFocused = pane.quantity.ClearFocus, true
            pane.quantity.ClearFocus = function(self)
                quantityFocused = false
                clearFocus(self)
            end
            pane.create:Fire("OnClick", "LeftButton")
            assert(not quantityFocused, "Create releases focus from its operation amount")
            nativeCount = 2
            quantityFocused = true
            pane.createAll:Fire("OnClick", "LeftButton")
            assert(not quantityFocused, "Create All releases focus from the operation amount")
            pane.quantity.ClearFocus = clearFocus
            assert(one and one.recipeId == recipeID and one.count == 3 and all and all.recipeId == recipeID and all.count == 2
                and continuations == 0, "both Native UI actions craft the displayed recipe even when a queued continuation exists")

            local previousRequest = all
            nativeCount = 9
            pane.createAll:Fire("OnClick", "LeftButton")
            assert(all ~= previousRequest and all.count == 2 and pane.createAll:GetText() == ns.L.craftAll .. " [9]",
                "the fresh cap can decrease a request, while a higher reading needs a new displayed count and click")
            nativeCount = -4
            ui.RenderClassicDetails()
            pane.createAll:Fire("OnClick", "LeftButton")
            assert(pane.createAll:GetText() == ns.L.craftAll .. " [4]" and all.count == 4,
                "the native signed count is displayed and sent as a positive craft cap")

            local function verifyUnavailable(count)
                nativeCount = 7
                ui.RenderClassicDetails()
                local previous = all
                nativeCount = count
                pane.createAll:Fire("OnClick", "LeftButton")
                assert(all == previous and not pane.createAll:IsEnabled(),
                    "a stale button cannot submit Create All when its new available count is zero or unverified")
            end
            verifyUnavailable(0)
            verifyUnavailable(nil)
            verifyUnavailable(1.5)
            nativeCount = 7
            ui.RenderClassicDetails()
            local previous = all
            TradeSkillFrame.selectedSkill = ownFirst
            pane.createAll:Fire("OnClick", "LeftButton")
            assert(all == previous and not pane.createAll:IsEnabled(),
                "an availability sample from a different native row cannot start the displayed recipe")
            TradeSkillFrame.selectedSkill = ownSecond
            GetTradeSkillInfo = getInfo

            ui.ShowWorkbench(true)
            settleEvents()
            assert(ui.craftOne:IsVisible() and ui.craftOne:IsEnabled() and ui.craftOne:GetText() == ns.L.orderContinueCraft)
            local directCreate, directCreateAll = one, all
            ui.craftOne:Fire("OnClick", "LeftButton")
            assert(continuations == 1 and one == directCreate and all == directCreateAll,
                "the labeled Flowcraft Continue action still processes the exact queued task")
            ui.ReadyCraftChain, ns.Execution.ProcessClick = ready, process
            ui.ShowNative()
            settleEvents()
        end
        do
            local pane = ui.classicDetails
            local flowQuantity = ui.quantity:GetText()
            assert(visibleRow(unclassifiedSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            local twoOutput = recipeKey(professions[1], unclassifiedSmithingRecipe)
            assert(pane.recipe.id == twoOutput and pane.recipe.yield == 2 and tonumber(pane.quantity:GetText()) == 1,
                "selecting a different recipe resets its native operation count and preserves its observed yield")
            pane.increment:Fire("OnClick", "LeftButton")
            pane.create:Fire("OnClick", "LeftButton")
            assert(one and one.recipeId == twoOutput and one.count == 2 and ui.quantity:GetText() == flowQuantity,
                "the yield-two recipe sends two native operations and keeps the Flowcraft amount")
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(pane.recipe.id == recipeID and pane.quantity:GetText() == "1",
                "switching between genuinely different recipes still resets the operation count")
        end
        ns.Execution.CreateSelected, ns.Execution.CraftSelected = useOne, useAll
        do
            local tracking = assert(ns.ClassicRecipeTracking)
            local checkbox = assert(ui.classicDetails.trackRecipe)
            local otherID = recipeKey(professions[1], unclassifiedSmithingRecipe)
            assert(checkbox:IsVisible() and not checkbox:GetChecked() and not tracking.IsTracked(recipeID),
                "the owned Native UI starts with the selected recipe untracked")
            checkbox:SetChecked(true)
            checkbox:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(tracking.IsTracked(recipeID) and ns.state.char.classicTrackedRecipes[recipeID] == true
                and trackedRecipeRow(tracking, "recipe", recipeID) and not next(ns.Queue.GetJobs()),
                "Track Recipe saves the canonical learned identity and opens its tracker without starting an order")
            assert(visibleRow(unclassifiedSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(checkbox:IsVisible() and not checkbox:GetChecked(), "the checkbox follows the newly selected recipe")
            checkbox:SetChecked(true)
            checkbox:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(tracking.IsTracked(otherID) and trackedRecipeRow(tracking, "recipe", otherID)
                and trackedRecipeRow(tracking, "recipe", recipeID),
                "tracking a second recipe leaves the first recipe in the tracker")
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(checkbox:GetChecked() and ui.selectedRecipeId == recipeID,
                "returning to the first tracked recipe restores its checked state")
        end
        nativeToggle:Fire("OnClick", "LeftButton")
        settleEvents()
        assert(ui.listPane == sharedList and ui.plan:IsVisible() and not ui.classicDetails:IsVisible()
            and ui.preview.rootRecipeId == recipeID and TradeSkillFrame:GetWidth() == expandedWidth,
            "Flowcraft restores the selected graph in the same profession window")
        checkRecipeDensity(ns.RecipeDensity.WorkbenchRowHeight)
        local beforeStockWrites, beforeStockCollapses = nativeFilter.writes, nativeFilter.collapses
        local beforeAliasSelection = GetTradeSkillSelectionIndex()
        assert(SLASH_FLUXLOGISTICS2 == "/fluxcraft")
        SlashCmdList.FLUXLOGISTICS("stock")
        settleEvents()
        assert(ui.window:IsVisible() and dock:IsVisible() and ui.classicCover:IsVisible()
            and ui.listPane == sharedList and ui.listPane:IsVisible() and not ui.plan:IsVisible()
            and ui.classicDetails:IsVisible() and ui.classicDetails.recipe and ui.classicDetails.recipe.id == recipeID
            and ui.selectedRecipeId == recipeID and GetTradeSkillSelectionIndex() == beforeAliasSelection,
            "the legacy stock command opens themed Native Details with the existing selected recipe")
        checkNativePresentation(true)
        checkTradeInput(true)
        ui.ShowStock()
        assert(not ui.window:IsVisible() and not ui.classicCover:IsVisible()
            and TradeSkillFrame:GetWidth() == stockWidth and TradeSkillFrame:GetHeight() == stockHeight
            and TradeSkillFrame:GetAlpha() == 0.65 and TradeSkillListScrollFrame:IsVisible()
            and TradeSkillListScrollFrame.points.TOPRIGHT[1] == TradeSkillFrame
            and TradeSkillFrame:GetAttribute("UIPanelLayout-width") == panelWidth
            and TradeSkillFrame:GetAttribute("UIPanelLayout-height") == panelHeight and layout.reservedRailWidth == 0,
            "the explicit native fallback restores the original window dimensions and recipe anchors")
        checkNativePresentation(false)
        local stockDrafts = #chat.drafts
        assert(not ui.classicLinkProfession:IsVisible() and not classic.GetBookLink(TradeSkillFrame),
            "the themed copy of the book link is not available in stock mode")
        ui.classicLinkProfession:Fire("OnClick", "LeftButton")
        assert(#chat.drafts == stockDrafts and chat.sent == 0, "the hidden stock action cannot paste a profession link")
        assert(nativeFilter.writes == beforeStockWrites and nativeFilter.collapsedArmor
            and nativeFilter.collapses == beforeStockCollapses + 1,
            "stock mode restores the categories temporarily opened by the addon while leaving filters alone")
        TradeSkillCreateButton:Fire("OnClick")
        assert(nativeCreates == 1, "the native fallback keeps Blizzard's original Create action")
        ui.ShowWorkbench(true)
        assert(dock:IsVisible())
        if client == "classic" then
            local tailoring = professions[2]
            local alchemy = {name = "Fixture Alchemy", rank = 500, maxRank = 600, id = 171, spell = 2259, texture = 9012,
                recipe = "Transmute: Living Elements", recipeSpell = 78866, reagent = 52329, available = 2}
            local itemLink, numMade, reagentInfo = GetTradeSkillItemLink, GetTradeSkillNumMade, GetTradeSkillReagentInfo
            local toolInfo, cooldownInfo, map = GetTradeSkillTools, GetTradeSkillCooldown, C_Map
            local clicks, nativeQuantity, zone, nearStation, cooldown, required = {}, 12, 198, true, 0, 15
            local input, button = TradeSkillInputBox, TradeSkillCreateButton
            local setNumber, getNumber, click = input.SetNumber, input.GetNumber, button.Click
            input.SetNumber = function(_, quantity) nativeQuantity = quantity end
            input.GetNumber = function() return nativeQuantity end
            button.Click = function(self, mouse)
                clicks[#clicks + 1] = {recipe = GetTradeSkillSelectionIndex(), quantity = input:GetNumber()}
                self:Fire("OnClick", mouse or "LeftButton")
            end
            GetTradeSkillItemLink = function(index)
                if rowAt(index) ~= alchemy then return itemLink(index) end
            end
            GetTradeSkillNumMade = function(index)
                if rowAt(index) ~= alchemy then return numMade(index) end
            end
            GetTradeSkillReagentInfo = function(index, reagent)
                if rowAt(index) == alchemy then return "Volatile Life", nil, required, 30 end
                return reagentInfo(index, reagent)
            end
            GetTradeSkillTools = function(index)
                if rowAt(index) == alchemy then return "Philosopher's Stone", nearStation end
                if toolInfo then return toolInfo(index) end
            end
            GetTradeSkillCooldown = function(index)
                if rowAt(index) == alchemy then return cooldown end
                if cooldownInfo then return cooldownInfo(index) end
            end
            C_Map = {GetBestMapForUnit = function(unit) if unit == "player" then return zone end end}
            professions[2], spellSlots[2], active = alchemy, alchemy, alchemy
            TradeSkillFrame.selectedSkill = 1
            dispatch("TRADE_SKILL_SHOW")
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            local locationID = "legacy:spell:78866"
            local located = assert(ns.Catalog.Get(locationID), "the exact native link identifies Living Elements")
            assert(located.outputKind == "special" and located.completeness == "partial"
                and not located.outputItemID and not located.yield and located.reagents[1].itemID == 52329
                and located.reagents[1].quantity == 15 and ui.selectedRecipeId == locationID,
                "the observed location recipe carries its real reagent and no fixed craft output")
            local availability = ns.Catalog.GetClassicAvailability(TradeSkillFrame, 171)
            assert(availability and availability[locationID] == 1,
                "the location recipe offers one native craft even with materials for two")
            nativeToggle:Fire("OnClick", "LeftButton")
            settleEvents()
            local details = ui.classicDetails
            assert(details:IsVisible() and details.recipe.id == locationID and ui.listPane == sharedList
                and ui.listPane:IsVisible() and dock:GetParent() == TradeSkillFrame and ui.classicCover:IsVisible()
                and GetTradeSkillSelectionIndex() == 1 and not details.createAll:IsShown() and not details.quantity:IsShown()
                and not details.increment:IsShown() and not details.decrement:IsShown(),
                "Native UI keeps Living Elements inside the same FluxLogistics window with only a single Create action")
            assert(details.trackRecipe:IsVisible() and ns.ClassicRecipeTracking.CanTrack(located),
                "the location recipe's complete native reagent list can still be tracked")
            local outputNames = ns.L.craftOutputItemNames or ns.L.craftOutputVolatileItems
            assert(details.yield:GetText() == ns.L.craftOutputLocationPrimary:format(outputNames[52325]))
            zone = 249
            dispatch("ZONE_CHANGED_NEW_AREA")
            settleEvents()
            assert(details.yield:GetText() == ns.L.craftOutputLocationPrimary:format(outputNames[52328])
                and ui.selectedRecipeId == locationID, "moving zones updates the expected output without changing selection")

            nearStation = false
            ui.Refresh(true)
            details.create:Fire("OnClick", "LeftButton")
            assert(not details.create:IsEnabled() and #clicks == 0, "an unmet tool prevents the native action")
            nearStation, cooldown = true, 10
            ui.Refresh(true)
            details.create:Fire("OnClick", "LeftButton")
            assert(not details.create:IsEnabled() and #clicks == 0, "a live cooldown prevents the native action")
            cooldown, alchemy.available = 0, 0
            ui.Refresh(true)
            details.create:Fire("OnClick", "LeftButton")
            assert(not details.create:IsEnabled() and #clicks == 0, "zero available native crafts cannot dispatch")
            alchemy.available = 1
            button:SetEnabled(false)
            details.create:Fire("OnClick", "LeftButton")
            assert(not details.create:IsEnabled() and #clicks == 0, "a disabled Blizzard Create button cannot dispatch")
            button:SetEnabled(true)
            required = 16
            details.create:Fire("OnClick", "LeftButton")
            assert(#clicks == 0, "a changed native reagent fingerprint cannot dispatch the previously observed recipe")
            required = 15
            ui.Refresh(true)
            assert(details.create:IsEnabled() and ns.Catalog.ResolveLive(located) == 1)
            details.create:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(#clicks == 1 and clicks[1].recipe == 1 and clicks[1].quantity == 1
                and details:IsVisible() and not next(ns.Queue.GetJobs()) and not ns.Catalog.Get(locationID).outputItemID,
                "verified Create sends one native action without leaving FluxLogistics or creating a fixed-output order")

            local windwool = {name = tailoring.name, rank = 550, maxRank = 600, id = tailoring.id,
                spell = tailoring.spell, texture = tailoring.texture, recipe = "Windwool Hood", recipeSpell = 125523,
                output = 82397, reagent = 82441, available = 3}
            professions[2], spellSlots[2], active = windwool, windwool, windwool
            TradeSkillFrame.selectedSkill = 1
            dispatch("TRADE_SKILL_SHOW")
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            local rareID = "legacy:spell:125523"
            local hood = assert(ns.Catalog.Get(rareID))
            local counts = ns.Catalog.GetClassicAvailability(TradeSkillFrame, 197)
            assert(hood.outputKind == "special" and not hood.outputItemID and counts and counts[rareID] == 3)
            assert(details:IsVisible() and details.recipe.id == rareID and details.createAll:IsEnabled()
                and details.quantity:IsShown() and details.yield:GetText() == ns.L.craftOutputRareGear,
                "the themed native window shows variable equipment details and available batch controls")
            details.createAll:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(#clicks == 2 and clicks[2].recipe == 1 and clicks[2].quantity == 3 and not next(ns.Queue.GetJobs()),
                "the variable native batch uses the confirmed stock count without creating an item order")
            ui.ShowWorkbench()
            settleEvents()
            assert(ui.plan:IsVisible() and ui.craftOne:IsEnabled() and not ui.quantity:IsShown()
                and not ui.queuePlan:IsShown() and not ui.craftAll:IsShown(),
                "the variable-output recipe exposes one native craft directly in Flowcraft")
            ui.craftOne:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(#clicks == 3 and clicks[3].recipe == 1 and clicks[3].quantity == 1 and not next(ns.Queue.GetJobs()),
                "the Flowcraft native action dispatches a single selected craft without planning an item quantity")
            ui.ShowNative()
            settleEvents()

            professions[2], spellSlots[2] = tailoring, tailoring
            GetTradeSkillItemLink, GetTradeSkillNumMade, GetTradeSkillReagentInfo = itemLink, numMade, reagentInfo
            GetTradeSkillTools, GetTradeSkillCooldown, C_Map = toolInfo, cooldownInfo, map
            input.SetNumber, input.GetNumber, button.Click = setNumber, getNumber, click
            do
                local runeforging = {name = "Runeforging", id = 960, spell = 53428, texture = 9013,
                    rank = 1, maxRank = 1, recipe = "Rune of the Fallen Crusader", recipeSpell = 53344}
                local count, info, recipeLink = GetNumTradeSkills, GetTradeSkillInfo, GetTradeSkillRecipeLink
                local reagentCount, action, targeting = GetTradeSkillNumReagents, DoTradeSkill, SpellIsTargeting
                local nearForge, duplicate, cursor, castCount = true, false, false, 0
                local runeID = "legacy:spell:53344"
                GetNumTradeSkills = function() return duplicate and 2 or 1 end
                GetTradeSkillInfo = function(index)
                    if index == 1 or duplicate and index == 2 then return runeforging.recipe, "optimal", 0, nil, "Engrave Rune" end
                end
                GetTradeSkillRecipeLink = function() return "|Henchant:53344|h[Fixture Rune]|h" end
                GetTradeSkillItemLink, GetTradeSkillNumMade = function() end, function() end
                GetTradeSkillNumReagents = function() return 0 end
                GetTradeSkillTools = function() return "Runeforge", nearForge end
                SpellIsTargeting = function() return cursor end
                DoTradeSkill = function(index, amount)
                    assert(index == 1 and amount == 1, "Runeforging starts one native targeting action")
                    castCount, cursor = castCount + 1, true
                end
                professions[2], spellSlots[2], active = runeforging, runeforging, runeforging
                TradeSkillFrame.selectedSkill = 1
                dispatch("TRADE_SKILL_SHOW")
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                local rune = assert(ns.Catalog.Get(runeID), "the owned Runeforging row keeps its stable spell identity")
                assert(rune.nativeRuneforge and rune.outputKind == "special" and rune.completeness == "complete"
                    and not rune.outputItemID and #rune.reagents == 0 and not rune.yield
                    and details:IsVisible() and details.recipe.id == runeID
                    and details.create:GetText() == "Engrave Rune" and details.create:IsEnabled()
                    and not details.createAll:IsShown() and not details.quantity:IsShown(),
                    "owned item-targeted runes show one localized native action without a synthetic output or quantity")
                nearForge = false
                details.create:Fire("OnClick", "LeftButton")
                assert(castCount == 0 and not details.create:IsEnabled(), "a missing runeforge blocks the native action")
                nearForge, duplicate = true, true
                assert(not ns.Catalog.ResolveLive(rune) and not ns.Catalog.MatchLegacyLive(rune, 1))
                details.create:Fire("OnClick", "LeftButton")
                assert(castCount == 0, "an ambiguous rune never dispatches")
                duplicate = false
                ui.RenderClassicDetails()
                details.create:Fire("OnClick", "LeftButton")
                details.create:Fire("OnClick", "LeftButton")
                assert(castCount == 1 and cursor and not next(ns.Queue.GetJobs()) and details:IsVisible(),
                    "Runeforging leaves weapon targeting to the player and cannot queue or repeat the pending action")
                settleEvents()
                assert(not details.create:IsEnabled())
                cursor = false
                dispatch("CURRENT_SPELL_CAST_CHANGED", true)
                settleEvents()
                assert(details.create:IsEnabled(), "canceling the weapon cursor restores the visible native action")
                ui.ShowWorkbench()
                settleEvents()
                assert(ui.plan:IsVisible() and ui.craftOne:IsEnabled() and ui.craftOne:GetText() == "Engrave Rune"
                    and not ui.quantity:IsShown() and not ui.craftAll:IsShown() and not ui.queuePlan:IsShown(),
                    "Flowcraft exposes the exact localized rune action without a quantity or order")
                local function updateRuneforge()
                    dispatch("TRADE_SKILL_DETAILS_UPDATE")
                    settleEvents()
                end
                nearForge = false
                updateRuneforge()
                local missingForge = ns.L.clients.requires:format("Runeforge")
                assert(ui.craftRequirement == missingForge and ui.status:GetText():find(missingForge, 1, true)
                    and not ui.craftOne:IsEnabled(),
                    "a native detail update disables the Flowcraft rune action when the forge is missing")
                nearForge = true
                updateRuneforge()
                local availableForge = ns.L.clients.requirementMet:format("Runeforge")
                assert(not ui.craftRequirement and ui.status:GetText():find(availableForge, 1, true)
                    and ui.craftOne:IsEnabled() and ui.selectedRecipeId == runeID,
                    "the same native detail event restores the selected rune action when the forge is available")
                local readRuneforgeTools = GetTradeSkillTools
                GetTradeSkillTools = function() return "Runeforge" end
                updateRuneforge()
                assert(not ui.craftRequirement and ui.craftRequirementUnverified and not ui.craftOne:IsEnabled(),
                    "an unavailable native flag disables Create even without a definite red warning")
                GetTradeSkillTools = readRuneforgeTools
                updateRuneforge()
                assert(ui.craftOne:IsEnabled() and ui.selectedRecipeId == runeID,
                    "returning the verified requirement restores Create without changing the rune")
                ui.craftOne:Fire("OnClick", "LeftButton")
                ui.craftOne:Fire("OnClick", "LeftButton")
                settleEvents()
                assert(castCount == 2 and cursor and not ui.craftOne:IsEnabled() and not next(ns.Queue.GetJobs()),
                    "the Flowcraft rune action starts the native cursor once and cannot dispatch while it is active")
                cursor = false
                dispatch("CURRENT_SPELL_CAST_CHANGED", true)
                settleEvents()
                assert(ui.craftOne:IsEnabled(), "canceling the weapon cursor also restores the Flowcraft action")
                do
                    nearForge = 1
                    dispatch("TRADE_SKILL_UPDATE")
                    settleEvents()
                    assert(not ui.craftRequirement and ui.craftOne:IsEnabled(),
                        "an ambiguous static Runeforge marker leaves the ordinary native action available")
                    local outcomes = {}
                    local unlink = ns:On("CLASSIC_REQUIREMENT_ATTEMPT", function(_, id, missing, context)
                        if id == runeID and missing == nil then outcomes[#outcomes + 1] = {context = context} end
                    end)
                    local function sent(guid, spell)
                        dispatch("UNIT_SPELLCAST_SENT", "player", "Fixture weapon", guid, spell or runeforging.recipeSpell)
                    end
                    local function succeeded(guid, spell, unit)
                        dispatch("UNIT_SPELLCAST_SUCCEEDED", unit or "player", guid, spell or runeforging.recipeSpell)
                    end
                    local function start(guid, immediate, nativeAccepted)
                        local context = assert(ui.GetClassicRequirementContext(runeID))
                        DoTradeSkill = function(index, amount)
                            assert(index == 1 and amount == 1)
                            if immediate then
                                sent(guid)
                                succeeded(guid)
                            else
                                cursor = true
                            end
                            return nativeAccepted
                        end
                        local accepted = ns.Clients.RuneforgeClassic(runeID, 1)
                        assert(accepted == (nativeAccepted ~= false), "the exact native rune press reports its own result")
                        return context
                    end
                    local function resetCursor()
                        cursor = false
                        dispatch("CURRENT_SPELL_CAST_CHANGED", true)
                        settleEvents()
                    end

                    local immediate = start("Cast-Rune-Immediate", true)
                    assert(#outcomes == 1 and outcomes[1].context == immediate,
                        "accepted synchronous Runeforge success reports the exact originating context")
                    local confirmed = ns.L.clients.requirementLastMet:format("Runeforge")
                    assert(ui.craftRequirementText and ui.craftRequirementText:find(confirmed, 1, true)
                        and ui.status:GetText():find(confirmed, 1, true),
                        "the visible Flowcraft status reports the verified Runeforge result")
                    succeeded("Cast-Rune-Immediate")
                    assert(#outcomes == 1, "an exact terminal event cannot report the same Runeforge twice")
                    start("Cast-Rune-Unaccepted", true, false)
                    assert(#outcomes == 1, "a native press rejected after synchronous events cannot report success")

                    local delayed = start("Cast-Rune-Delayed")
                    dispatch("CURRENT_SPELL_CAST_CHANGED", false)
                    sent("Cast-Rune-Delayed")
                    succeeded("Cast-Rune-Delayed")
                    assert(#outcomes == 2 and outcomes[2].context == delayed,
                        "a valid later SEND while still targeting binds the exact Runeforge cast")
                    resetCursor()

                    start("Cast-Rune-Failed")
                    sent("Cast-Rune-Failed")
                    succeeded("Cast-Rune-Foreign")
                    succeeded("Cast-Rune-Failed", 53341)
                    succeeded("Cast-Rune-Failed", nil, "party1")
                    assert(#outcomes == 2, "wrong GUID, spell or unit cannot complete the monitored rune")
                    dispatch("UNIT_SPELLCAST_FAILED", "player", "Cast-Rune-Failed", runeforging.recipeSpell)
                    succeeded("Cast-Rune-Failed")
                    assert(#outcomes == 2, "a failed exact cast cannot later report success")
                    resetCursor()

                    start("Cast-Rune-Replaced")
                    sent("Cast-Rune-Other-Spell", 53341)
                    sent("Cast-Rune-Replaced")
                    succeeded("Cast-Rune-Replaced")
                    assert(#outcomes == 2, "a different player SEND retires the weapon-targeting request")
                    resetCursor()

                    for _, cue in ipairs({"CURRENT_SPELL_CAST_CHANGED", "UPDATE_SPELL_TARGET_ITEM_CONTEXT"}) do
                        start("Cast-Rune-Cancelled")
                        cursor = false
                        if cue == "CURRENT_SPELL_CAST_CHANGED" then dispatch(cue, true) else dispatch(cue) end
                        sent("Cast-Rune-Cancelled")
                        succeeded("Cast-Rune-Cancelled")
                        assert(#outcomes == 2, "a cleared native cursor cannot bind a later rune SEND")
                        resetCursor()
                    end

                    start("Cast-Rune-Moved")
                    sent("Cast-Rune-Moved")
                    dispatch("PLAYER_STARTED_MOVING")
                    succeeded("Cast-Rune-Moved")
                    assert(#outcomes == 2, "movement retires the exact monitored rune")
                    resetCursor()

                    start("Cast-Rune-Old-Source")
                    sent("Cast-Rune-Old-Source")
                    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
                    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
                    succeeded("Cast-Rune-Old-Source")
                    assert(#outcomes == 2, "the replaced native recipe session cannot report an old rune result")
                    resetCursor()
                    unlink()
                    nearForge = true
                end
                GetNumTradeSkills, GetTradeSkillInfo, GetTradeSkillRecipeLink = count, info, recipeLink
                GetTradeSkillItemLink, GetTradeSkillNumMade, GetTradeSkillTools = itemLink, numMade, toolInfo
                GetTradeSkillNumReagents, DoTradeSkill, SpellIsTargeting = reagentCount, action, targeting
                professions[2], spellSlots[2] = tailoring, tailoring
            end
            active = professions[1]
            ui.ShowWorkbench(true)
            observe(professions[1])
            assert(visibleRow(secondSmithingRecipe.recipe)):Fire("OnClick", "LeftButton")
            settleEvents()
        end
        do
            local tab = checkTab(professions[2])
            local action = tabActions[tab]
            local previousBusy, previousPending = ns.Execution.IsBusy, ns.Execution.HasNativeCraftPending
            assert(action.armed == professions[2].spell)
            ns.Execution.IsBusy = function() return true end
            ns:Emit("EXECUTION_CHANGED")
            assert(not action.armed and not action.enabled() and tab:GetAlpha() == 0.50,
                "an already armed secure switch must be disabled and dimmed when execution starts")
            tab:Fire("OnClick", "LeftButton")
            assert(casts == 0 and active == professions[1], "the fallback click cannot leave an executing profession")

            ui.ShowNative()
            settleEvents()
            local selected = ui.selectedRecipeId
            assert(ui.classicDetails:IsVisible() and not ui.plan:IsVisible())
            local setView, restored = classic.SetView, false
            local cancelCraft, cancelled = ns.Execution.CancelNativeCraft, false
            ns.Execution.CancelNativeCraft = function() cancelled = true end
            classic.SetView = function(view)
                restored = view == "workbench"
                setView(view)
            end
            checkTab(professions[1]):Fire("OnClick", "LeftButton")
            classic.SetView, ns.Execution.CancelNativeCraft = setView, cancelCraft
            settleEvents()
            assert(restored and ui.plan:IsVisible() and not ui.classicDetails:IsVisible()
                and ui.selectedRecipeId == selected and casts == 0 and not cancelled and ns.Execution.IsBusy(),
                "the selected tab restores Flowcraft from Native Details without recasting or cancelling a craft")

            ns.Execution.IsBusy = previousBusy
            ns.Execution.HasNativeCraftPending = function() return true end
            ns:Emit("EXECUTION_CHANGED")
            assert(not action.armed and not action.enabled(), "a pending native craft locks the switch before the cast starts")
            ns.Execution.HasNativeCraftPending = previousPending
            ns:Emit("EXECUTION_CHANGED")
            assert(action.armed == professions[2].spell and tab:GetAlpha() == 1,
                "settling the execution immediately rearms the unchanged learned spell")

            local previousCasting, previousRecasts = UnitCastingInfo, C_TradeSkillUI.GetRemainingRecasts
            local isCraft = false
            UnitCastingInfo = function() return "Fixture Cast", "Fixture Cast", nil, 100, 200, isCraft end
            dispatch("UNIT_SPELLCAST_START", "player", "Cast-Fixture", professions[1].recipeSpell)
            assert(action.armed == professions[2].spell and action.enabled(),
                "an unrelated player cast leaves the profession switch available")
            isCraft = true
            dispatch("UNIT_SPELLCAST_START", "player", "Cast-Fixture", professions[1].recipeSpell)
            assert(not action.armed and not action.enabled(), "a native tradeskill cast revokes the secure action")
            dispatch("UNIT_SPELLCAST_STOP", "player", "Cast-Fixture", professions[1].recipeSpell)
            UnitCastingInfo = previousCasting
            settleEvents()
            assert(action.armed == professions[2].spell,
                "the post-event check rearms the switch after the cast API clears")

            local remaining = 2
            C_TradeSkillUI.GetRemainingRecasts = function() return remaining end
            dispatch("UPDATE_TRADESKILL_RECAST")
            assert(not action.armed and not action.enabled(), "a native batch stays protected between its casts")
            remaining = 0
            dispatch("UPDATE_TRADESKILL_RECAST")
            assert(action.armed == professions[2].spell and action.enabled(), "the last native recast unlocks the switch")
            C_TradeSkillUI.GetRemainingRecasts = previousRecasts
            settleEvents()
        end
        bridgeTest = true
        checkTab(professions[2]):Fire("OnClick")
        assert(requested == professions[2] and casts == 1, "an unopened profession tab must reach its learned spell")
        assert(not TradeSkillFrame:IsVisible() and not dock:IsVisible(),
            "changing profession can temporarily close the original frame and its addon panel")
        bridgeTest = false
        TradeSkillFrame:Show()
        dispatch("TRADE_SKILL_SHOW")
        observe(requested, true)
        assert(ui.classicDock == dock and dock:IsVisible(),
            "a native frame reopening during the explicit tab switch should reuse the active planning panel")
        do
            local previousTooltip = GameTooltip
            local tooltip = {
                SetOwner = function(self, owner) self.owner = owner end,
                IsOwned = function(self, owner) return self.owner == owner end,
                SetText = function(self, title) self.title, self.line = title, nil end,
                AddLine = function(self, line) self.line = line end,
                Show = function(self) self.shown = true end,
                Hide = function(self) self.shown, self.owner = false, nil end,
                IsShown = function(self) return self.shown end,
            }
            GameTooltip = tooltip
            local hovered = checkTab(professions[4])
            hovered:Fire("OnEnter")
            assert(tooltip.title == professions[4].name and tooltip:IsOwned(hovered))

            cookingLearned = true
            -- Inserting a newly learned spell also changes the later spellbook slots.
            table.insert(spellSlots, 2, professions[3])
            dispatch("SPELLS_CHANGED")
            settleEvents()
            assert(checkTab(professions[3]) == hovered and tooltip:IsOwned(hovered)
                and tooltip.title == professions[3].name,
                "the tooltip on a reused tab must describe the same learned profession as its click action")

            local tailoring = professions[2]
            checkTab(tailoring):Fire("OnEnter")
            local oldRank = tailoring.rank
            assert(tooltip.line == ("%d / %d"):format(oldRank, tailoring.maxRank))
            tailoring.rank = oldRank + 1
            dispatch("SKILL_LINES_CHANGED")
            settleEvents()
            assert(tooltip.line == ("%d / %d"):format(tailoring.rank, tailoring.maxRank),
                "the shown tooltip must update when the hovered profession gains a skill point")

            tooltip:SetOwner(dock)
            tooltip:SetText("Unrelated tooltip")
            tailoring.rank = oldRank
            dispatch("SKILL_LINES_CHANGED")
            settleEvents()
            assert(tooltip:IsOwned(dock) and tooltip.title == "Unrelated tooltip",
                "updating the rail must leave tooltips owned by another frame alone")
            GameTooltip = previousTooltip
        end
        do
            local book = professions[2]
            local oldName, api = book.recipe, C_TradeSkillUI.IsDataSourceChanging
            local id = recipeKey(book, book)
            local recipe = assert(ns.Catalog.Get(id))
            ui.ShowWorkbench(true)
            settleEvents()
            local outgoing = assert(visibleRow(oldName))
            assert(ui.preview and ui.graph.root and ui.graph.root.recipeId == id)
            ui.ShowNative()
            settleEvents()
            local details = ui.classicDetails
            assert(details.recipe.id == id and details.create:IsEnabled())
            outgoing:Fire("OnClick", "RightButton")
            local favorite = assert(ui.menu.actions[1].activate)
            local beforeFavorite = not not (ui.saved.recipeMeta[id] and ui.saved.recipeMeta[id].favorite)
            local revision = ns.Catalog.Snapshot().revision
            C_TradeSkillUI.IsDataSourceChanging = nil
            dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
            assert(TradeSkillFrame:IsVisible() and dock:IsVisible() and GetTradeSkillLine() == book.name
                and GetTradeSkillSelectionIndex() == 1 and not ui.professionID and not outgoing:IsVisible()
                and ui.classicTitle:GetText() == ns.L.workbench and not ui.classicRank:IsShown()
                and not ui.preview and not ui.graph.root and not details.recipe and not details.create:IsEnabled(),
                "the native source-changing event alone clears outgoing recipes while Blizzard can still read the old book")
            favorite()
            outgoing.favorite:Fire("OnClick", "LeftButton")
            local nativeAction, attempts = ns.Execution.CraftSelected, 0
            ns.Execution.CraftSelected = function() attempts = attempts + 1 end
            details.create:Fire("OnClick", "LeftButton")
            ns.Execution.CraftSelected = nativeAction
            assert(attempts == 0 and not not (ui.saved.recipeMeta[id] and ui.saved.recipeMeta[id].favorite) == beforeFavorite
                and not ns.Clients.CurrentProfessionID(nil, TradeSkillFrame)
                and not ns.Catalog.ResolveLive(recipe) and not ns.Catalog.GetNativePrioritySelection(TradeSkillFrame)
                and not ns.Catalog.GetClassicAvailability(TradeSkillFrame, recipe.professionId),
                "a changing book cannot submit a craft, change a favorite, or supply a native row")

            book.recipe = "Fixture Reloaded Weave"
            ns.Catalog.Refresh()
            settleEvents()
            assert(ns.Catalog.Get(id).name == oldName and ns.Catalog.Snapshot().revision == revision and not details.recipe,
                "partially replaced recipes do not update the catalog that feeds Network while the native source is changing")
            dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
            settleEvents()
            assert(ui.selectedRecipeId == id and details.recipe and details.recipe.name == book.recipe
                and details.create:IsEnabled() and ns.Catalog.Get(id).name == book.recipe,
                "source-changed alone reads and displays the newly settled book even when its profession title has not changed")

            book.recipe, C_TradeSkillUI.IsDataSourceChanging = oldName, api
            dispatch("TRADE_SKILL_UPDATE")
            ui.ShowWorkbench(true)
            settleEvents()
        end
        do
            local tools = GetTradeSkillTools
            GetTradeSkillTools = function(index)
                local row = rowAt(index)
                if row == professions[2] then return "Fixture Weaving Table", false end
                if row == professions[3] then return "Fixture Stove", true end
            end
            ui.ShowNative()
            settleEvents()
            local details = ui.classicDetails
            assert(details.recipe.id == recipeKey(professions[2], professions[2])
                and details.requirements:GetText():find("Fixture Weaving Table", 1, true) and ui.craftRequirement,
                "the selected Tailoring row initially requires its own unavailable station")
            local search, focused, menuAPI = ui.search, true, MenuUtil
            local hasFocus, clearFocus = search.HasFocus, search.ClearFocus
            search.HasFocus = function() return focused end
            search.ClearFocus = function() focused = false end
            local tailoringPref = ui.saved.perProfession[tostring(ui.professionID)]
            local cookingKey
            for _, profession in ipairs(ns.Clients.ListProfessions()) do
                if profession.name == professions[3].name then cookingKey = tostring(profession.id); break end
            end
            local cookingPref = ui.saved.perProfession[cookingKey] or {}
            ui.saved.perProfession[cookingKey] = cookingPref
            local tailoringQuery, tailoringScroll = tailoringPref.search, tailoringPref.scroll
            local cookingQuery, cookingScroll = cookingPref.search, cookingPref.scroll
            local function typeQuery(text)
                search:SetText(text)
                search:Fire("OnTextChanged", true)
                settleEvents()
            end
            typeQuery(professions[2].recipe)
            cookingPref.search = professions[3].recipe
            local context
            MenuUtil = {CreateContextMenu = function(owner, generate)
                local menu = {}
                function menu:SetClosedCallback(callback) self.closedCallback = callback end
                function menu:Close()
                    self.closed = true
                    if self.closedCallback then self.closedCallback() end
                end
                generate(owner, {CreateButton = function(_, label, apply)
                    if label == ns.L.classicClearFilters then menu.clear = apply end
                    return {CreateButton = function() end, CreateRadio = function() end}
                end})
                context = menu
                return menu
            end}
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            local outgoingMenu = assert(context)
            checkTab(professions[3]):Fire("OnClick")
            assert(requested == professions[3] and casts == 2 and TradeSkillFrame:IsVisible())
            dispatch("TRADE_SKILL_SHOW")
            assert(not ui.professionID and details:IsVisible() and not details.recipe and not details.requirements:IsShown()
                and not ui.craftRequirement and not details.create:IsEnabled(),
                "the shared native owner clears the outgoing recipe, facility and Create action as soon as the switch starts")
            assert(not focused and search:GetText() == "" and outgoingMenu.closed,
                "the leading unknown event releases the outgoing search and dismisses its managed filter")
            typeQuery("Fixture ignored during ownership change")
            assert(tailoringPref.search == professions[2].recipe and cookingPref.search == professions[3].recipe,
                "queued input during a Classic source transition cannot save a query to either profession")
            assert(not details.recipe and not details.requirements:IsShown() and not ui.craftRequirement
                and not details.create:IsEnabled(), "deferred refresh leaves the pane ready for the incoming profession")
            observe(requested)
            local cookingID = recipeKey(professions[3], professions[3])
            assert(ui.selectedRecipeId == cookingID and ui.nativeRecipeId == cookingID and details.recipe.id == cookingID
                and GetTradeSkillSelectionIndex() == 1 and not ui.craftRequirement and details.create:IsEnabled()
                and details.requirements:GetText() == ns.L.clients.requirementMet:format("Fixture Stove"),
                "the retained pane follows the destination recipe and displays only its available station")
            outgoingMenu.clear()
            assert(search:GetText() == professions[3].recipe and cookingPref.search == professions[3].recipe,
                "the new source paints its own saved query and an outgoing Clear Filters action cannot touch it")
            focused = true
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            local directMenu = assert(context)
            observe(professions[2])
            directMenu.clear()
            assert(not focused and directMenu.closed and search:GetText() == professions[2].recipe
                and tailoringPref.search == professions[2].recipe and cookingPref.search == professions[3].recipe,
                "an immediate recognized switch on the same owner also restores the destination search and closes its old menu")
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            local stockMenu = assert(context)
            ui.ShowStock()
            stockMenu.clear()
            assert(stockMenu.closed and tailoringPref.search == professions[2].recipe,
                "entering stock restores its presentation and invalidates the owned filter callbacks")
            ui.ShowWorkbench(true)
            settleEvents()
            ui.recipeFilter:Fire("OnClick", "LeftButton")
            local linkedMenu = assert(context)
            foreignKind = "linked"
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            linkedMenu.clear()
            assert(linkedMenu.closed and ui.classicReadOnly:IsVisible() and tailoringPref.search == professions[2].recipe,
                "the shared owner becoming linked closes the owned filter without changing its saved query")
            foreignKind, MenuUtil = nil, menuAPI
            search.HasFocus, search.ClearFocus = hasFocus, clearFocus
            tailoringPref.search, tailoringPref.scroll = tailoringQuery, tailoringScroll
            cookingPref.search, cookingPref.scroll = cookingQuery, cookingScroll
            observe(professions[3])
            GetTradeSkillTools = tools
            ui.ShowWorkbench(true)
            settleEvents()
        end
        checkTab(professions[2]):Fire("OnClick")
        assert(requested == professions[2] and casts == 3, "an existing tab must resolve the moved spellbook slot")
        observe(requested)
        cookingLearned = false
        table.remove(spellSlots, 2)
        dispatch("SPELLS_CHANGED")
        settleEvents()
        assert(not tabFor(professions[3]), "the rail must hide an unlearned profession even after its recipes were observed")
        checkTab(professions[1]):Fire("OnClick")
        assert(requested == professions[1] and casts == 4)
        observe(requested)

        ui.ShowWorkbench(true)
        settleEvents()
        assert(dock:IsVisible())
        local otherProfessionTab = checkTab(professions[2])
        local foreignRecipeID = recipeKey(professions[1], foreignRecipe)
        for _, readOnly in ipairs({"linked", "guild", "guild-member"}) do
            if readOnly == "linked" then nativeFilter.collapsedArmor = true end
            local previousSelection, previousCatalog = GetTradeSkillSelectionIndex(), ns.Catalog.Snapshot().revision
            local previousWrites, previousExpansions, previousCollapses = nativeFilter.writes, nativeFilter.expansions, nativeFilter.collapses
            foreignKind = readOnly
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            assert(TradeSkillFrame:IsVisible() and dock:IsVisible() and ui.classicCover:IsVisible()
                and ui.classicReadOnly:IsVisible() and not ui.window:IsVisible()
                and not (insight and insight:IsVisible()) and TradeSkillFrame:GetWidth() > stockWidth,
                readOnly .. " professions retain the combined canvas and expose a distinct read-only browser")
            checkNativePresentation(true)
            checkVisibleShell(TradeSkillFrame, rail)
            local linkedDrafts = #chat.drafts
            assert(not ui.classicLinkProfession:IsVisible() and not classic.GetBookLink(TradeSkillFrame),
                "linked and guild sessions do not expose an owned profession link")
            ui.classicLinkProfession:Fire("OnClick", "LeftButton")
            assert(#chat.drafts == linkedDrafts and chat.sent == 0, "a read-only session cannot paste an owned book link")
            local browser = ui.classicReadOnly
            local function visibleRow(name, link)
                for _, row in ipairs(browser.buttons) do
                    if row:IsVisible() and row.row and row.row.name == name
                        and (not link or row.row.index and GetTradeSkillItemLink(row.row.index) == link) then return row end
                end
            end
            if readOnly == "linked" then
                local previousGetter, previousRecipe = IsTradeSkillLinked, foreignRecipe
                local previousHeight = browser.viewport:GetHeight()
                IsTradeSkillLinked = function() return true, "Fixture Reposting Alchemist" end
                browser:Refresh(TradeSkillFrame, true)
                browser.viewport:SetHeight(23)
                browser.search:SetText(previousRecipe.recipe)
                browser.viewport:Fire("OnMouseWheel", -1)
                local offset = browser.offset
                assert(offset > 0 and visibleRow(previousRecipe.recipe))
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                assert(browser.search:GetText() == previousRecipe.recipe and browser.offset == offset
                    and visibleRow(previousRecipe.recipe),
                    "a normal linked recipe update preserves the query and scroll")

                foreignRecipe = {recipe = "Fixture New Linked Gloves", recipeSpell = 999901, output = 999902, reagent = 2840}
                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                local newRecipe
                for _, row in ipairs(browser.filtered) do
                    if row.index and row.name == foreignRecipe.recipe then newRecipe = row; break end
                end
                assert(browser.search:GetText() == "" and browser.offset == 0 and newRecipe,
                    "a new native link from the same author opens without the previous book's search and scroll")
                IsTradeSkillLinked, foreignRecipe = previousGetter, previousRecipe
                browser.viewport:SetHeight(previousHeight)
                browser:Refresh(TradeSkillFrame, true)
                dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
                assert(dock:IsVisible() and classic.GetActiveOwner() == TradeSkillFrame
                    and browser.empty:GetText() == ns.L.loading and not visibleRow(previousRecipe.recipe)
                    and not browser.selected,
                    "the linked browser immediately withdraws the previous book while its data source is changing")
                dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
                settleEvents()
                assert(visibleRow(previousRecipe.recipe),
                    "the settled linked data-source event also repopulates its current recipe list")
            end
            if readOnly == "linked" then
                local closed = assert(visibleRow("Fixture Armor"))
                assert(not visibleRow(secondSmithingRecipe.recipe) and nativeFilter.expansions == previousExpansions,
                    "a linked header remains reachable without automatically expanding its native children")
                closed:Fire("OnClick", "RightButton")
                inCombat = true
                closed:Fire("OnClick", "LeftButton")
                inCombat, foreignKind = false, "guild"
                closed:Fire("OnClick", "LeftButton")
                foreignKind = readOnly
                local info = GetTradeSkillInfo
                GetTradeSkillInfo = function(index)
                    if index == closed.row.nativeIndex then return "Fixture Moved Header", "header", 0, false end
                    return info(index)
                end
                closed:Fire("OnClick", "LeftButton")
                GetTradeSkillInfo = info
                assert(nativeFilter.expansions == previousExpansions,
                    "a stale header or source, right-click, or combat cannot expand a native group")
                closed:Fire("OnClick", "LeftButton")
                previousExpansions = previousExpansions + 1
                assert(visibleRow(secondSmithingRecipe.recipe) and nativeFilter.expansions == previousExpansions,
                    "an explicit click opens the verified native group and exposes its recipes")

                local duplicate = smithingRows[21]
                local originalName, expectedLink = duplicate.recipe, "item:" .. foreignRecipe.output
                duplicate.recipe = foreignRecipe.recipe
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                assert(visibleRow(foreignRecipe.recipe, expectedLink)):Fire("OnClick", "LeftButton")
                smithingRows[21], foreignRecipe = foreignRecipe, smithingRows[21]
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                assert(browser.detail.output.itemLink == expectedLink,
                    "reordering same-name linked recipes preserves the exact selected output")
                local exact = smithingRows[21]
                local oldSpell, oldOutput = exact.recipeSpell, exact.output
                exact.recipeSpell, exact.output = oldSpell + 50000, oldOutput + 50000
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                assert(not browser.selected and browser.detail.output.title:GetText() == ns.L.pickRecipe,
                    "a stale linked identity does not transfer selection to a same-name or first visible recipe")
                exact.recipeSpell, exact.output = oldSpell, oldOutput
                smithingRows[21], foreignRecipe = foreignRecipe, smithingRows[21]
                duplicate.recipe = originalName
                dispatch("TRADE_SKILL_UPDATE")
                settleEvents()
                assert(browser.detail.output.itemLink == expectedLink,
                    "refresh restores selection when the exact linked identity returns")
            end
            assert(visibleRow(foreignRecipe.recipe), "each linked source starts with its recipe groups expanded")
                :Fire("OnClick", "LeftButton")
            assert(browser.detail.output.title:GetText() == foreignRecipe.recipe and not ns.Catalog.Get(foreignRecipeID)
                and GetTradeSkillSelectionIndex() == previousSelection,
                "the linked-only item updates only the read-only details and stays out of the owned catalog")
            local subgroupInfo = GetTradeSkillInfo
            GetTradeSkillInfo = function(index)
                local name, kind, count, expanded = subgroupInfo(index)
                if name == nativeConsumableSubgroup and kind == "subheader" then return name, kind, count end
                return name, kind, count, expanded
            end
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            assert(visibleRow(nativeConsumableSubgroup)):Fire("OnClick", "LeftButton")
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            assert(not visibleRow(foreignRecipe.recipe) and browser.detail.output.title:GetText() == foreignRecipe.recipe,
                "an open subgroup without an expansion flag remains locally collapsible through a refresh")
            GetTradeSkillInfo = subgroupInfo
            browser.search:SetText(foreignRecipe.recipe)
            assert(visibleRow(foreignRecipe.recipe), "search can show a recipe inside a collapsed linked subgroup")
            if readOnly == "linked" then
                browser.search:SetText("Fixture")
                local recipes = {}
                for _, row in ipairs(browser.filtered) do
                    if row.index then recipes[#recipes + 1] = row end
                end
                assert(#recipes > 1 and visibleRow(recipes[1].name)):Fire("OnClick", "LeftButton")
                local previousFocus = browser.search.HasFocus
                browser.search.HasFocus = function() return true end
                browser.search:Fire("OnEditFocusGained")
                browser.search:Fire("OnArrowPressed", "UP")
                assert(browser.selected == recipes[1], "linked keyboard selection stops at the first recipe")
                browser.search:Fire("OnArrowPressed", "DOWN")
                assert(browser.selected == recipes[2] and browser.search:HasFocus(),
                    "linked Search navigates to the next recipe without selecting a header or leaving the search field")
                browser.search:Fire("OnArrowPressed", "UP")
                assert(browser.selected == recipes[1] and GetTradeSkillSelectionIndex() == previousSelection,
                    "linked arrow navigation restores the preview without selecting a native recipe")
                browser.search.HasFocus = previousFocus
                browser.search:Fire("OnEditFocusLost")
                browser.search:Fire("OnArrowPressed", "DOWN")
                assert(browser.selected == recipes[1], "an unfocused linked search does not handle navigation")

                local oldOutput, oldReagents = GetTradeSkillItemLink, GetTradeSkillReagentItemLink
                local oldHandler, oldModified, oldDress = HandleModifiedItemClick, IsModifiedClick, DressUpItemLink
                local outputLink = "|Hitem:" .. foreignRecipe.output .. "|h[Linked output]|h"
                local reagentLink = "|Hitem:" .. foreignRecipe.reagent .. "|h[Linked reagent]|h"
                GetTradeSkillItemLink = function(index)
                    if rowAt(index) == foreignRecipe then return outputLink end
                    return oldOutput(index)
                end
                GetTradeSkillReagentItemLink = function(index, slot)
                    if rowAt(index) == foreignRecipe and slot == 1 then return reagentLink end
                    return oldReagents(index, slot)
                end
                browser:Refresh(TradeSkillFrame)
                browser.search:SetText(foreignRecipe.recipe)
                local linkedRow = assert(visibleRow(foreignRecipe.recipe))
                if ns.target == "classic" then
                    local tools, newTicker = GetTradeSkillTools, C_Timer.NewTicker
                    local stationMet, reads = nil, 0
                    local station = "Fixture Peer Forge"
                    GetTradeSkillTools = function(index)
                        if rowAt(index) == foreignRecipe then
                            reads = reads + 1
                            if stationMet ~= nil then return station, stationMet end
                        elseif tools then return tools(index) end
                    end
                    C_Timer.NewTicker = function(interval, callback)
                        assert(interval == 0.75)
                        return {Tick = callback, Cancel = function(self) self.cancelled = true end}
                    end
                    linkedRow:Fire("OnClick", "LeftButton")
                    assert(reads > 0 and browser.detail.tools:GetText() == ""
                        and browser.selected.name == foreignRecipe.recipe)
                    local ticker = assert(browser.requirementTicker,
                        "an initially empty linked requirement read still watches the exact selected recipe")
                    stationMet = false
                    ticker:Tick()
                    assert(browser.detail.tools:GetText() == ns.L.clients.requires:format(station))
                    stationMet = true
                    ticker:Tick()
                    assert(browser.detail.tools:GetText() == ns.L.clients.requirementMet:format(station)
                        and GetTradeSkillSelectionIndex() == previousSelection,
                        "linked requirements update automatically without changing the native selection")
                    local readsBeforeChange = reads
                    foreignKind = "guild"
                    ticker:Tick()
                    assert(reads == readsBeforeChange and ticker.cancelled and not browser.requirementTicker,
                        "the linked watcher stops without reading a different source")
                    foreignKind = readOnly
                    GetTradeSkillTools, C_Timer.NewTicker = tools, newTicker
                end
                linkedRow:Fire("OnClick", "LeftButton")
                local selected = browser.selected
                local exactLink = GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(selected.index)
                local modified, active, drafts = chat.modified, chat.active, #chat.drafts
                local handled = {}
                HandleModifiedItemClick = function(link) handled[#handled + 1] = link; return true end
                chat.modified = true
                linkedRow:Fire("OnClick", "LeftButton")
                assert(#handled == (exactLink and 1 or 0) and handled[1] == exactLink and browser.selected == selected,
                    "a linked recipe row links its exact native recipe when available, preserving preview selection")
                local clicks = #handled
                browser.detail.output:Fire("OnClick", "LeftButton")
                browser.detail.materials[1]:Fire("OnClick", "LeftButton")
                assert(handled[clicks + 1] == outputLink and handled[clicks + 2] == reagentLink,
                    "linked output and reagent controls use their exact native links")
                foreignKind = "guild"
                linkedRow:Fire("OnClick", "LeftButton")
                browser.detail.output:Fire("OnClick", "LeftButton")
                browser.detail.materials[1]:Fire("OnClick", "LeftButton")
                foreignKind = readOnly
                assert(#handled == clicks + 2, "stale controls cannot link an item from another profession source")

                HandleModifiedItemClick, chat.active = nil, true
                browser.detail.output:Fire("OnClick", "LeftButton")
                assert(#chat.drafts == drafts + 1 and chat.drafts[#chat.drafts] == outputLink and chat.sent == 0,
                    "the Classic fallback pastes into the open chat editor")
                local dressed
                IsModifiedClick = function(action) return action == "DRESSUP" end
                DressUpItemLink = function(link) dressed = link end
                browser.detail.output:Fire("OnClick", "LeftButton")
                assert(dressed == outputLink and browser.selected == selected and GetTradeSkillSelectionIndex() == previousSelection,
                    "a linked dress-up click previews the item without changing native or linked selection")
                chat.active, chat.modified = active, modified
                HandleModifiedItemClick, IsModifiedClick, DressUpItemLink = oldHandler, oldModified, oldDress
                GetTradeSkillItemLink, GetTradeSkillReagentItemLink = oldOutput, oldReagents
                browser:Refresh(TradeSkillFrame)
            end
            browser.search:SetText("")
            assert(not visibleRow(foreignRecipe.recipe), "clearing search restores the linked subgroup's collapse state")
            assert(visibleRow(consumableHeader)):Fire("OnClick", "LeftButton")
            assert(not visibleRow(nativeConsumableSubgroup) and browser.detail.output.title:GetText() == foreignRecipe.recipe,
                "a collapsed linked parent also hides its subgroups without changing the selected recipe")
            assert(visibleRow(consumableHeader)):Fire("OnClick", "LeftButton")
            assert(visibleRow(nativeConsumableSubgroup) and not visibleRow(foreignRecipe.recipe),
                "reopening a linked parent preserves its subgroup's own collapse state")
            do
                local itemInfo, itemAPI = GetItemInfo, C_Item
                local request = itemAPI and itemAPI.RequestLoadItemDataByID
                local itemID, level, requests = foreignRecipe.output, readOnly ~= "linked" and 64 or nil, 0
                GetItemInfo = function(ref)
                    if ref == itemID then
                        if level then return "Linked test item", "item:" .. itemID, 2, level end
                        return
                    end
                    if itemInfo then return itemInfo(ref) end
                end
                if itemAPI then itemAPI.RequestLoadItemDataByID = function(id)
                    if id == itemID then requests = requests + 1 end
                end end
                browser.search:SetText("64")
                if client == "era" then
                    assert(not visibleRow(foreignRecipe.recipe) and requests == 0,
                        "Era linked numeric search continues to match recipe text")
                else
                    if readOnly == "linked" then
                        assert(not visibleRow(foreignRecipe.recipe) and requests == 1,
                            "unknown linked output levels request metadata once")
                        level = 64
                        local event = client == "anniversary" and "GET_ITEM_INFO_RECEIVED" or "ITEM_DATA_LOAD_RESULT"
                        dispatch(event, itemID, false)
                        settleEvents()
                        assert(not visibleRow(foreignRecipe.recipe), "an unsuccessful linked item load does not show a match")
                        dispatch(event, itemID, true)
                        settleEvents()
                        assert(requests == 1, "loaded linked output does not request metadata twice")
                    end
                    assert(visibleRow(foreignRecipe.recipe), "the linked book finds the exact loaded output level")
                    browser.search:SetText("63-64")
                    assert(visibleRow(foreignRecipe.recipe), "linked level ranges include the matching upper endpoint")
                    browser.search:SetText("~66")
                    assert(visibleRow(foreignRecipe.recipe), "linked approximate searches include two levels below")
                    browser.search:SetText("~67")
                    assert(not visibleRow(foreignRecipe.recipe), "linked approximate searches exclude a three-level gap")
                end
                GetItemInfo = itemInfo
                if itemAPI then itemAPI.RequestLoadItemDataByID = request end
                browser.search:SetText("")
                assert(not visibleRow(foreignRecipe.recipe), "clearing a level search restores the linked subgroup collapse")
            end
            do
                local cast, presses = CastSpell, 0
                CastSpell = function(slot)
                    assert(spellSlots[slot] == professions[2], "a linked pivot may only open the exact learned profession")
                    presses = presses + 1
                end
                local sameTab = checkTab(professions[1])
                sameTab:Fire("OnClick", "LeftButton")
                assert(not tabActions[sameTab].enabled() and not tabActions[sameTab].armed and presses == 0,
                    "the linked book's own skill does not recast a profession")
                if readOnly == "linked" then
                    local action = tabActions[otherProfessionTab]
                    local previousBusy, npc, line = ns.Execution.IsBusy, C_TradeSkillUI.IsNPCCrafting, GetTradeSkillLine
                    ns.Execution.IsBusy = function() return true end
                    ns:Emit("EXECUTION_CHANGED")
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and not action.armed and presses == 0, "an active craft blocks a linked pivot")
                    ns.Execution.IsBusy = previousBusy
                    ns:Emit("EXECUTION_CHANGED")
                    inCombat = true
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and presses == 0, "combat blocks a linked pivot")
                    inCombat = false

                    C_TradeSkillUI.IsNPCCrafting = function() return true end
                    classic.Refresh(TradeSkillFrame)
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and not action.armed and presses == 0, "an NPC source cannot pivot")
                    C_TradeSkillUI.IsNPCCrafting = function() error("unknown native owner") end
                    classic.Refresh(TradeSkillFrame)
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and not action.armed and presses == 0, "an uncertain native source cannot pivot")
                    C_TradeSkillUI.IsNPCCrafting = npc
                    local isChanging = C_TradeSkillUI.IsDataSourceChanging
                    C_TradeSkillUI.IsDataSourceChanging = function() return true end
                    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
                    settleEvents()
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and not action.armed and presses == 0, "a changing native source cannot pivot")
                    C_TradeSkillUI.IsDataSourceChanging = isChanging
                    dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
                    settleEvents()
                    GetTradeSkillLine = function() return "Fixture unknown skill" end
                    classic.Refresh(TradeSkillFrame)
                    otherProfessionTab:Fire("OnClick", "LeftButton")
                    assert(not action.enabled() and not action.armed and presses == 0, "an unidentified linked skill cannot pivot")
                    GetTradeSkillLine = line
                    classic.Refresh(TradeSkillFrame)
                end
                local action = tabActions[otherProfessionTab]
                assert(otherProfessionTab.readOnly and action.enabled() and action.armed == professions[2].spell,
                    "a different learned profession has an exact secure action while the book remains read-only")
                otherProfessionTab:Fire("OnClick", "LeftButton")
                CastSpell = cast
                assert(presses == 1 and foreignKind == readOnly and active == professions[1],
                    "opening a different profession leaves the fixture source until Blizzard acknowledges it")
            end
            ui.ShowWorkbench(true)
            settleEvents()
            assert(otherProfessionTab.readOnly and ui.classicReadOnly:IsVisible() and not ui.window:IsVisible()
                and not next(ns.Queue.GetJobs())
                and nativeFilter.writes == previousWrites and nativeFilter.expansions == previousExpansions
                and nativeFilter.collapses == previousCollapses
                and GetTradeSkillSelectionIndex() == previousSelection and ns.Catalog.Snapshot().revision == previousCatalog,
                "the read-only browser leaves native filters, selection, queue and owned memory untouched before acknowledgement")
            foreignKind = nil
            observe(professions[2])
            assert(dock:IsVisible() and ui.classicCover:IsVisible() and ui.window:IsVisible()
                and not ui.classicReadOnly:IsVisible() and TradeSkillFrame:GetWidth() > stockWidth
                and ui.selectedRecipeId == recipeKey(professions[2], professions[2]),
                "acknowledging the different owned profession restores the integrated view on the same host")
            observe(professions[1])
        end
        ui.conflict = true
        dispatch("TRADE_SKILL_UPDATE")
        settleEvents()
        assert(not rail:IsVisible() and not (insight and insight:IsVisible()) and TradeSkillCreateButton:IsVisible(),
            "when a competing tradeskill addon owns the native frame FluxLogistics leaves the native controls alone")
        checkNativePresentation(false)
        ui.conflict = false
        dispatch("TRADE_SKILL_UPDATE")
        settleEvents()
        ui.ShowWorkbench(true)
        settleEvents()
        assert(dock:IsVisible() and dock == ui.classicDock)
        ui.classicClose:Fire("OnClick", "LeftButton")
        dispatch("TRADE_SKILL_CLOSE")
        settleEvents()
        assert(not dock:IsVisible() and not rail:IsVisible() and TradeSkillFrame:GetWidth() == stockWidth,
            "closing Blizzard hides its addon panels and restores the original window dimensions")
        checkNativePresentation(false)
        TradeSkillFrame:Show()
        dispatch("TRADE_SKILL_SHOW")
        settleEvents()
        assert(dock:IsVisible() and rail:IsVisible() and classic.surfaces[TradeSkillFrame] == surface
            and TradeSkillFrame:GetWidth() > stockWidth,
            "reopening Blizzard reuses the navigation and expands the same frame")
        ui.ShowWorkbench(true)
        settleEvents()
        assert(dock:IsVisible() and TradeSkillFrame:GetAlpha() == 0.65)
        InputUtil = {IsGamepadUIEnabled = function() return gamepad end}
        gamepad = true
        dispatch("INPUT_DEVICE_INTERFACE_TRANSITION", 1, 0)
        assert(TradeSkillFrame:GetAlpha() == 0.65 and TradeSkillCreateButton:IsVisible(),
            "gamepad mode preserves Blizzard's craft state and the original frame opacity")
        gamepad = false
        dispatch("INPUT_DEVICE_INTERFACE_TRANSITION", 0, 1)
        settleEvents()
        assert(rail:IsVisible() and TradeSkillFrame:GetAlpha() == 0.65)
        inCombat = true
        TradeSkillFrame:Hide()
        dispatch("TRADE_SKILL_CLOSE")
        settleEvents()
        assert(not dock:IsVisible() and not ui.classicCover:IsShown() and TradeSkillFrame:GetWidth() > stockWidth,
            "combat close can hide the replacement immediately while deferring protected panel restoration")
        checkNativePresentation(true)
        inCombat = false
        dispatch("PLAYER_REGEN_ENABLED")
        settleEvents()
        assert(TradeSkillFrame:GetWidth() == stockWidth and TradeSkillFrame:GetHeight() == stockHeight,
            "leaving combat restores the closed Blizzard frame's original dimensions")
        checkNativePresentation(false)
        TradeSkillFrame:Show()
        dispatch("TRADE_SKILL_SHOW")
        settleEvents()
        local function checkLinkedTradeBesideEnchanting()
            local enchantID = "legacy:spell:13887"
            local enchant = assert(ns.Catalog.Get(enchantID))
            local checkCraftInput = nativeInput(CraftFrame, true, false, true)
            local previousActive = active
            active = professions[1]
            foreignKind = "linked"
            TradeSkillFrame:Show()
            classic.Refresh(TradeSkillFrame)
            settleEvents()
            assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible()
                and not ns.Clients.IsEnchantingOpen() and not ns.Catalog.ResolveLive(enchant),
                "the active linked book cannot use the background Enchanting frame")
            checkTradeInput(true)
            checkCraftInput(true)

            local enchantTab = checkTab(professions[6])
            local cast, presses = CastSpell, 0
            CastSpell = function(slot)
                assert(spellSlots[slot] == professions[6])
                presses = presses + 1
            end
            assert(tabActions[enchantTab].armed == professions[6].spell)
            enchantTab:Fire("OnClick", "LeftButton")
            assert(presses == 1 and classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible(),
                "the linked tab can request Enchanting without taking ownership away from its read-only view")
            active = previousActive
            dispatch("CRAFT_SHOW")
            settleEvents()
            assert(CraftFrame:IsVisible() and TradeSkillFrame:IsVisible() and classic.GetActiveOwner() == CraftFrame
                and ns.Catalog.IsForeignSession() and ns.Clients.IsEnchantingOpen()
                and not tabActions[enchantTab].enabled() and not tabActions[enchantTab].armed,
                "the acknowledged CraftFrame becomes active and retires the older linked tab action")
            checkNativePresentation(true)
            checkTradeInput(true)
            checkCraftInput(true)
            assert(otherAddonWidget:GetAlpha() == 0.88 and TradeSkillFrame:GetWidth() == stockWidth,
                "the inactive stock panel releases its size without exposing native widgets or masking other add-ons")
            enchantTab:Fire("OnClick", "LeftButton")
            CastSpell = cast
            assert(presses == 1, "a stale linked owner cannot reopen its tab over the active CraftFrame")
            local selectedTab
            for _, tab in ipairs(classic.surfaces[CraftFrame].tabBar.buttons) do
                if tab.selected then selectedTab = tab; break end
            end
            assert(selectedTab and selectedTab.tooltipName == professions[6].name
                and selectedTab.tooltipRank == professions[6].rank and selectedTab.tooltipMaxRank == professions[6].maxRank,
                "the selected Enchanting tab uses its active CraftFrame skill progress beside a linked book")
            local profession, selected = ns.Catalog.GetNativePrioritySelection(CraftFrame)
            local requirements, index = ns.Catalog.ReadLiveRequirements(enchant)
            local available = ns.Catalog.GetClassicAvailability(CraftFrame, 333)
            assert(profession == 333 and selected and selected.id == enchantID
                and ns.Catalog.ResolveLive(enchant) == 2 and index == 2 and requirements
                and requirements[1] and requirements[1].name == "Fixture Enchanting Focus" and available,
                "the active CraftFrame independently resolves, samples and observes its own recipe")
            dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
            settleEvents()
            assert(classic.GetActiveOwner() == CraftFrame and dock:GetParent() == CraftFrame
                and ns.Clients.IsEnchantingOpen() and ns.Catalog.ResolveLive(enchant) == 2,
                "an unrelated TradeSkill source transition does not suspend the active CraftFrame")
            dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
            settleEvents()
            do
                local itemAPI, focus, tools = C_Item, GetCraftSpellFocus, GetTradeSkillTools
                local reads = 0
                C_Item = setmetatable({GetItemCount = function(id, bank, uses, reagentBank, accountBank)
                    assert(not (bank or uses or reagentBank or accountBank), "portable requirements read carried tools only")
                    if id == 11145 then reads = reads + 1; return 1 end
                    return 0
                end}, {__index = itemAPI})
                GetCraftSpellFocus = function(row)
                    assert(row == 2)
                    return "Fixture Enchanting Focus", false, "Runed Truesilver Rod", 1
                end
                local localRequirements = ns.Catalog.ReadLiveRequirements(enchant, 2, {})
                assert(localRequirements and localRequirements[1].met == false
                    and localRequirements[2].name == "Runed Truesilver Rod" and localRequirements[2].met == true and reads > 0,
                    "owned Enchanting checks its rod independently of a missing focus and a linked TradeSkillFrame")
                local ownedReads = reads
                GetTradeSkillTools = function() return "Runed Truesilver Rod", 1 end
                local linkedRequirements = ns.Catalog.ReadLinkedRequirements(1)
                assert(linkedRequirements and linkedRequirements[1].met == nil and reads == ownedReads,
                    "the linked book itself cannot borrow the carried rod")
                C_Item, GetCraftSpellFocus, GetTradeSkillTools = itemAPI, focus, tools
            end
            do
                local items, inventory = C_Item, ns.InventoryAdapter
                local button, focus, craft, emit = CraftCreateButton, GetCraftSpellFocus, DoCraft, ns.Emit
                local focusError, gameMessageInfo = SPELL_FAILED_REQUIRES_SPELL_FOCUS, GetGameMessageInfo
                if not button then CraftCreateButton = CreateFrame("Button", nil, CraftFrame) end
                C_Item = setmetatable({GetItemCount = function(id)
                    if id == 11145 then return 1 end
                    return items and items.GetItemCount and items.GetItemCount(id)
                end}, {__index = items})
                ns.InventoryAdapter = {GetStatus = function() return {reliable = true} end,
                    Count = function(id) return id == 11137 and 150 or 0 end}
                GetCraftSpellFocus = function(row)
                    assert(row == 2)
                    return "Fixture Enchanting Focus", 1
                end
                SPELL_FAILED_REQUIRES_SPELL_FOCUS = "Requires %s"
                GetGameMessageInfo = function(code)
                    if code == 19 then return "ERR_SPELL_FAILED_S" end
                end
                local casts, castGUID, rejections = 0, nil, 0
                DoCraft = function(row)
                    assert(row == 2)
                    casts = casts + 1
                    castGUID = "Cast-Fixture-Enchanting-" .. casts
                    dispatch("UNIT_SPELLCAST_SENT", "player", "", castGUID, 13887)
                end
                ns.Emit = function(self, signal, id, reason, ...)
                    if signal == "CLASSIC_REQUIREMENT_ATTEMPT" and id == enchantID
                        and reason == "Fixture Enchanting Focus" then rejections = rejections + 1 end
                    return emit(self, signal, id, reason, ...)
                end
                local function start()
                    local ok, reason, phase = ns.Clients.Enchant(enchant)
                    assert(ok and phase == "native_target", tostring(reason))
                end
                local function fail()
                    dispatch("UI_ERROR_MESSAGE", 19, "Requires Fixture Enchanting Focus")
                    dispatch("UNIT_SPELLCAST_FAILED", "player", castGUID, 13887)
                end
                local function checkEnchantSource()
                    assert(classic.GetActiveOwner() == CraftFrame and GetCraftSelectionIndex() == 2
                        and ns.Catalog.ResolveLive(enchant) == 2,
                        "background TradeSkill events leave the exact CraftFrame recipe active")
                end
                start()
                fail()
                assert(casts == 1 and rejections == 1, "an exact CraftFrame rejection is observed without a book transition")
                start()
                dispatch("TRADE_SKILL_DATA_SOURCE_CHANGING")
                checkEnchantSource()
                dispatch("TRADE_SKILL_DATA_SOURCE_CHANGED")
                fail()
                assert(casts == 2 and rejections == 2,
                    "a background TradeSkill source change preserves an exact CraftFrame rejection")
                start()
                TradeSkillFrame:Hide()
                dispatch("TRADE_SKILL_CLOSE")
                checkEnchantSource()
                fail()
                assert(casts == 3 and rejections == 3, "a background TradeSkill close preserves the exact CraftFrame rejection")
                start()
                CraftFrame:Hide()
                dispatch("CRAFT_CLOSE")
                fail()
                assert(casts == 4 and rejections == 3, "the attempted CraftFrame closing invalidates the delayed rejection")
                C_Item, ns.InventoryAdapter = items, inventory
                CraftCreateButton, GetCraftSpellFocus, DoCraft, ns.Emit = button, focus, craft, emit
                SPELL_FAILED_REQUIRES_SPELL_FOCUS, GetGameMessageInfo = focusError, gameMessageInfo
                TradeSkillFrame:Show()
                CraftFrame:Show()
                dispatch("CRAFT_SHOW")
                settleEvents()
            end
            assert(not ns.Catalog.GetNativePrioritySelection(TradeSkillFrame),
                "the background linked book still cannot supply an owned recipe")
            local alternate
            for _, tab in ipairs(classic.surfaces[CraftFrame].tabBar.buttons) do
                if tab.profession and not tab.selected and tabActions[tab] then alternate = tab; break end
            end
            assert(alternate and not alternate.readOnly and tabActions[alternate].enabled(),
                "owned profession tabs stay usable beside a linked book")

            dispatch("TRADE_SKILL_SHOW")
            settleEvents()
            assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible()
                and CraftFrame:IsVisible() and not tabActions[alternate].armed,
                "the native trade show hands back to an already visible linked book")
            checkTradeInput(true)
            checkCraftInput(true)
            do
                local craftLine = GetCraftDisplaySkillLine
                GetCraftDisplaySkillLine = function() return "Fixture Beast Training" end
                CraftFrame:Hide()
                dispatch("CRAFT_CLOSE")
                CraftFrame:Show()
                assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible(),
                    "fresh Beast Training OnShow leaves the existing linked replacement active")
                dispatch("CRAFT_SHOW")
                settleEvents()
                assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible()
                    and CraftFrame:IsVisible() and not ns.Clients.IsEnchantingOpen(),
                    "an unrelated CraftFrame show keeps its native panel and leaves the linked book selected")
                checkCraftInput(false)
                GetCraftDisplaySkillLine = craftLine
            end
            do
                local mode, craftLine, craftName = CraftIsEnchanting, GetCraftDisplaySkillLine, GetCraftName
                local ready = false
                CraftIsEnchanting = function() if ready then return true end end
                GetCraftDisplaySkillLine = function() if ready then return craftLine() end end
                GetCraftName = function() end
                CraftFrame:Hide()
                dispatch("CRAFT_CLOSE")
                dispatch("CRAFT_SHOW")
                CraftFrame:Show()
                settleEvents()
                assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible(),
                    "an unreadable Enchanting opening leaves the current linked book active while it loads")
                ready = true
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == CraftFrame and dock:GetParent() == CraftFrame
                    and not ui.classicReadOnly:IsVisible() and ns.Clients.IsEnchantingOpen(),
                    "the pending opening follows a late verified Enchanting update")

                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                ready = false
                dispatch("CRAFT_SHOW")
                dispatch("TRADE_SKILL_SHOW")
                ready = true
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == TradeSkillFrame and ui.classicReadOnly:IsVisible(),
                    "a newer trade opening cancels the pending Enchanting handoff")
                CraftIsEnchanting, GetCraftDisplaySkillLine, GetCraftName = mode, craftLine, craftName
            end
            dispatch("CRAFT_SHOW")
            settleEvents()
            assert(classic.GetActiveOwner() == CraftFrame and tabActions[alternate].enabled(),
                "a verified native CraftFrame show reactivates Enchanting and its tabs")

            local display = GetCraftDisplaySkillLine
            GetCraftDisplaySkillLine = function() return "Fixture Beast Training" end
            assert(not ns.Catalog.GetNativePrioritySelection(CraftFrame) and not ns.Catalog.ResolveLive(enchant)
                and not ns.Clients.IsEnchantingOpen() and not tabActions[alternate].enabled(),
                "an unqualified CraftFrame cannot bypass a foreign book")
            GetCraftDisplaySkillLine = display

            do
                local craftSurface = classic.surfaces[CraftFrame]
                local oldMode = CraftIsEnchanting
                local oldName, oldToken, oldPoints = GetCraftName, GetCraftButtonToken, GetPetTrainingPoints
                local oldCount, oldInfo = GetNumCrafts, GetCraftInfo
                CraftIsEnchanting = function() return true end
                GetCraftDisplaySkillLine, GetCraftName = function() end, function() end
                dispatch("CRAFT_UPDATE")
                settleEvents()
                local detected, currentRecipe = ns.Catalog.GetNativePrioritySelection(CraftFrame)
                assert(detected == 333 and currentRecipe and currentRecipe.id == enchantID
                    and ns.Clients.CurrentProfessionID(nil, CraftFrame) == 333
                    and ns.Catalog.ResolveLive(enchant) == 2 and dock:IsVisible() and dock:GetParent() == CraftFrame
                    and craftSurface.tabBar.frame:IsVisible() and not ui.classicReadOnly:IsVisible(),
                    "native Enchanting mode qualifies the exact CraftFrame before either title or rank is ready")

                CraftIsEnchanting = nil
                GetCraftName = function() return professions[6].name end
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(ns.Clients.CurrentProfessionID(nil, CraftFrame) == 333
                    and ns.Catalog.GetNativePrioritySelection(CraftFrame) == 333
                    and ns.Catalog.ResolveLive(enchant) == 2 and dock:IsVisible(),
                    "an exact native title qualifies Enchanting on clients without the mode predicate or rank line")
                CraftIsEnchanting = function() end
                assert(not ns.Clients.CurrentProfessionID(nil, CraftFrame) and not ns.Catalog.ResolveLive(enchant),
                    "an unreadable native mode does not admit a stale Enchanting title")
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == CraftFrame and dock:IsVisible() and dock:GetParent() == CraftFrame
                    and craftSurface.tabBar.frame:IsVisible() and not ui.classicReadOnly:IsVisible()
                    and not ns.Clients.IsEnchantingOpen() and not ns.Catalog.ResolveLive(enchant),
                    "an already verified CraftFrame keeps its loading cover while its unreadable data stays inaccessible")
                checkCraftInput(true)

                local previousHide, dismissed = HideUIPanel
                HideUIPanel = function(owner) dismissed = owner end
                ui.classicClose:Fire("OnClick", "LeftButton")
                assert(dismissed == CraftFrame, "the current held cover can still dismiss its own CraftFrame")
                CraftIsEnchanting, dismissed = function() return false end, nil
                assert(not classic.Close(CraftFrame) and not dismissed,
                    "the held cover cannot dismiss a source that is now explicitly non-Enchanting")
                HideUIPanel = previousHide

                CraftIsEnchanting = function() return true end
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == CraftFrame and dock:IsVisible() and ns.Clients.IsEnchantingOpen()
                    and ns.Catalog.ResolveLive(enchant) == 2,
                    "verified Enchanting data reactivates the existing shell")
                CraftIsEnchanting = function() end
                dispatch("CRAFT_SHOW")
                settleEvents()
                assert(CraftFrame:IsVisible() and not dock:IsVisible() and not craftSurface.tabBar.frame:IsVisible(),
                    "a new unknown CraftFrame opening cannot inherit a previous session's cover")
                checkCraftInput(false)

                CraftIsEnchanting = nil
                GetCraftDisplaySkillLine = function() return "Fixture Beast Training" end
                assert(not ns.Clients.CurrentProfessionID(nil, CraftFrame) and not ns.Catalog.ResolveLive(enchant),
                    "a readable different skill line has priority over the fallback title")

                GetCraftDisplaySkillLine = display
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(ns.Catalog.GetClassicAvailability(CraftFrame, 333), "the qualified source publishes availability")
                CraftIsEnchanting = function() return false end
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(CraftFrame:IsVisible() and not dock:IsVisible() and not craftSurface.tabBar.frame:IsVisible()
                    and CraftFrame:GetWidth() == stockWidth and not ns.Clients.IsEnchantingOpen()
                    and not ns.Catalog.GetNativePrioritySelection(CraftFrame) and not ns.Catalog.ResolveLive(enchant)
                    and not ns.Catalog.GetClassicAvailability(CraftFrame, 333),
                    "native non-Enchanting mode restores stock and gates live data even with stale Enchanting labels and rows")

                CraftIsEnchanting = nil
                GetCraftDisplaySkillLine = function() end
                GetCraftName = function() return "Fixture Beast Training" end
                GetCraftButtonToken = function() return "TRAIN" end
                GetPetTrainingPoints = function() return 25, 4 end
                GetNumCrafts = function() return 1 end
                GetCraftInfo = function(index)
                    if index == 1 then return "Fixture Growl", "Rank 2", "available", 1, nil, 1, 10 end
                end
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == CraftFrame and CraftFrame:IsVisible()
                    and not dock:IsVisible() and not ui.classicCover:IsVisible() and not craftSurface.tabBar.frame:IsVisible()
                    and not tabActions[alternate].armed and not craftSurface.session and not craftSurface.ownsList
                    and not ns.Catalog.GetNativePrioritySelection(CraftFrame),
                    "Beast Training keeps the same native CraftFrame without an empty profession replacement")
                assert(CraftFrame:GetWidth() == stockWidth and CraftFrame:GetHeight() == stockHeight
                    and CraftFrame:GetAttribute("UIPanelLayout-width") == panelWidth
                    and CraftFrame:GetAttribute("UIPanelLayout-height") == panelHeight
                    and (not CraftCreateButton or CraftCreateButton:GetAlpha() == 0.73),
                    "releasing the shared host restores stock geometry and the training action")

                classic.Refresh(TradeSkillFrame)
                settleEvents()
                assert(ui.classicReadOnly:IsVisible(), "the regular linked recipe route still opens beside Beast Training")
                assert(classic.Close(TradeSkillFrame) and not TradeSkillFrame:IsVisible() and CraftFrame:IsVisible()
                    and not dock:IsVisible(), "closing a profession leaves an unrelated Beast Training frame open")
                TradeSkillFrame:Show()
                classic.Refresh(CraftFrame)

                CraftIsEnchanting = oldMode
                GetCraftName, GetCraftButtonToken, GetPetTrainingPoints = oldName, oldToken, oldPoints
                GetNumCrafts, GetCraftInfo, GetCraftDisplaySkillLine = oldCount, oldInfo, display
                dispatch("CRAFT_UPDATE")
                settleEvents()
                assert(classic.GetActiveOwner() == CraftFrame and classic.surfaces[CraftFrame] == craftSurface
                    and dock:IsVisible() and dock:GetParent() == CraftFrame and craftSurface.tabBar.frame:IsVisible()
                    and ns.Catalog.GetNativePrioritySelection(CraftFrame) == 333,
                    "recognized Enchanting on the same host reattaches the existing profession replacement")
            end

            local unrelated = CreateFrame("Frame", nil, UIParent)
            ui.ShowStock()
            settleEvents()
            assert(TradeSkillFrame:IsShown() and CraftFrame:IsShown() and not dock:IsVisible())
            checkNativePresentation(false)
            checkTradeInput(false)
            checkCraftInput(false)
            classic.SetView("workbench")
            settleEvents()
            checkNativePresentation(true)
            checkTradeInput(true)
            local dismissed = {}
            HideUIPanel = function(owner)
                assert(owner == TradeSkillFrame or owner == CraftFrame,
                    "the themed close may only dismiss native profession owners")
                dismissed[#dismissed + 1] = owner
                owner:Hide()
                dispatch(owner == TradeSkillFrame and "TRADE_SKILL_CLOSE" or "CRAFT_CLOSE")
                if owner == TradeSkillFrame then
                    assert(classic.GetActiveOwner() == CraftFrame and dock:GetParent() == CraftFrame,
                        "closing the background book keeps the current owner until its dismissal")
                end
            end
            inCombat = true
            ui.classicClose:Fire("OnClick", "LeftButton")
            assert(#dismissed == 0 and TradeSkillFrame:IsShown() and CraftFrame:IsShown() and dock:IsVisible(),
                "the themed close makes no panel-manager calls during combat lockdown")
            checkTradeInput(true)
            inCombat = false
            ui.classicClose:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(#dismissed == 2 and dismissed[1] == TradeSkillFrame and dismissed[2] == CraftFrame
                and not classic.GetActiveOwner() and not TradeSkillFrame:IsShown() and not CraftFrame:IsShown()
                and not dock:IsVisible() and not rail:IsVisible() and not classic.surfaces[CraftFrame].tabBar.frame:IsVisible()
                and unrelated:IsVisible(),
                "one themed close dismisses both profession panels through Blizzard, leaving other UI open")
            for _, owner in ipairs(dismissed) do
                assert(owner:GetWidth() == stockWidth and owner:GetHeight() == stockHeight
                    and owner:GetAttribute("UIPanelLayout-width") == panelWidth
                    and owner:GetAttribute("UIPanelLayout-height") == panelHeight,
                    "closing both professions restores their stock dimensions and panel reservations")
            end
            checkNativePresentation(false)
            checkTradeInput(false)
            checkCraftInput(false)
            assert(not CraftCreateButton or CraftCreateButton:GetAlpha() == 0.73)
            HideUIPanel = nil
            foreignKind = nil
            CraftFrame:Show()
            dispatch("CRAFT_SHOW")
            settleEvents()
        end
        if client ~= "classic" then
            spellSlots[2] = professions[6]
            dispatch("SPELLS_CHANGED")
            settleEvents()
            assert(not tabFor(professions[2]), "the native rail should replace a forgotten primary profession")
            local tools, focus, items = GetTradeSkillTools, GetCraftSpellFocus, C_Item
            local inventoryCount = items and items.GetItemCount or GetItemCount
            C_Item = setmetatable({GetItemCount = function(id, ...)
                if id == 11145 then return 1 end
                return inventoryCount and inventoryCount(id, ...)
            end}, {__index = items})
            local enchantRequirements = ns.L.clients.requires:format("Fixture Enchanting Focus") .. "  "
                .. ns.L.clients.requirementMet:format("Runed Truesilver Rod")
            GetTradeSkillTools = function(index)
                if rowAt(index) == professions[1] then return "Fixture Forge", false end
            end
            GetCraftSpellFocus = function(index)
                if index == 2 then return "Fixture Enchanting Focus", false end
            end
            observe(professions[1])
            ui.ShowNative()
            settleEvents()
            local details = ui.classicDetails
            assert(details.recipe.id == recipeKey(professions[1], professions[1])
                and ui.craftRequirement and details.requirements:GetText():find("Fixture Forge", 1, true),
                "the outgoing TradeSkillFrame has a different recipe and facility from the incoming CraftFrame")
            checkTab(professions[6]):Fire("OnClick")
            assert(not TradeSkillFrame:IsVisible() and not details:IsVisible() and not ui.craftRequirement,
                "the old owner disappearing retires its facility immediately before CRAFT_SHOW")
            dispatch("CRAFT_SHOW")
            settleEvents()
            assert(requested == professions[6] and casts == 5 and CraftFrame and CraftFrame:IsVisible()
                and classic.GetActiveOwner() == CraftFrame and classic.surfaces[CraftFrame].tabBar.frame:IsVisible()
                and ui.classicDock:GetParent() == CraftFrame and ui.classicCover:GetParent() == CraftFrame
                and ui.listPane:IsVisible() and CraftFrame:GetWidth() > stockWidth
                and CraftCreateButton:IsVisible() and CraftCreateButton:GetAlpha() == 0
                and not rail:IsVisible() and not next(ns.Queue.GetJobs()),
                "Enchanting must apply the same combined canvas to the original CraftFrame without starting an order")
            local enchant = assert(ns.Catalog.Get("legacy:spell:13887"), "an owned CraftFrame must supply its live enchant")
            assert(enchant.legacyCraft and enchant.outputKind == "enchant" and enchant.enchantSlots.INVTYPE_HAND
                and enchant.classicGroup == "Fixture Gloves",
                "the native Enchanting scan preserves item targeting and headings without an inventory recipe cache")
            assert(ui.selectedRecipeId == enchant.id and ui.nativeRecipeId == enchant.id and details.recipe.id == enchant.id
                and GetCraftSelectionIndex() == 2 and not details.create:IsEnabled()
                and details.requirements:GetText() == enchantRequirements,
                "the destination CraftFrame shows its own missing focus and independently confirms the omitted rod")
            do
                local readInfo, readCount, outputLink, recipeLink = GetCraftInfo, GetNumCrafts,
                    GetCraftItemLink, GetCraftRecipeLink
                local readFocus = GetCraftSpellFocus
                local catalog, tracking = ns.Catalog, ns.ClassicRecipeTracking
                local function update()
                    dispatch("CRAFT_UPDATE")
                    settleEvents()
                    return catalog.Snapshot()
                end
                local function displayed()
                    local ids = {}
                    for _, row in ipairs(ui.list) do
                        if row.recipe.legacyCraft and row.recipe.name == enchant.name then
                            ids[row.recipe.id] = row
                        end
                    end
                    return ids
                end
                GetCraftSpellFocus = function(index)
                    if index == 2 then return "Fixture Enchanting Focus", true end
                end
                GetCraftItemLink, GetCraftRecipeLink = nil, nil
                local _, raw = catalog.GetNativePrioritySelection(CraftFrame, true)
                assert(raw and raw.id ~= enchant.id and raw.legacyFingerprint == enchant.legacyFingerprint
                    and raw.name == enchant.name and not raw.legacySpellID,
                    "the same native Enchanting row has a linkless identity while its hyperlink is absent")
                local snapshot = update()
                local rows = displayed()
                assert(snapshot.classicRecipeAliases[enchant.id] == raw.id and rows[raw.id] and not rows[enchant.id]
                    and ui.selectedRecipeId == raw.id and details.recipe.id == raw.id
                    and catalog.ResolveLive(raw) == 2 and not catalog.ResolveLive(enchant)
                    and catalog.GetClassicAvailability(CraftFrame, 333)[raw.id] == 5,
                    "the unique linkless row owns the visible selection and availability without authorizing the stored spell")
                ui.ToggleRecipeFavorite(raw.id)
                assert(tracking.SetTracked(raw.id, true))
                GetCraftItemLink, GetCraftRecipeLink = outputLink, recipeLink
                snapshot, rows = update(), displayed()
                assert(snapshot.classicRecipeAliases[raw.id] == enchant.id and rows[enchant.id]
                    and rows[enchant.id].favorite and not rows[raw.id] and tracking.IsTracked(enchant.id)
                    and not tracking.IsTracked(raw.id) and snapshot.recipesById[raw.id]
                    and ui.selectedRecipeId == enchant.id and details.recipe.id == enchant.id
                    and catalog.ResolveLive(enchant) == 2 and not catalog.ResolveLive(raw)
                    and catalog.GetClassicAvailability(CraftFrame, 333)[enchant.id] == 5,
                    "the restored link keeps one actionable row and carries the old favorite and tracking state")
                ui.ToggleRecipeFavorite(enchant.id)
                assert(tracking.SetTracked(enchant.id, false))

                GetNumCrafts = function() return 3 end
                GetCraftInfo = function(index) return readInfo(index == 3 and 2 or index) end
                GetCraftItemLink = function(index) if index ~= 3 then return outputLink(index) end end
                GetCraftRecipeLink = function(index) if index ~= 3 and recipeLink then return recipeLink(index) end end
                snapshot, rows = update(), displayed()
                assert(not snapshot.classicRecipeAliases[raw.id] and not snapshot.classicRecipeAliases[enchant.id]
                    and rows[raw.id] and rows[enchant.id]
                    and catalog.ResolveLive(enchant) == 2 and catalog.ResolveLive(raw) == 3,
                    "two simultaneous native rows with the same shape remain separately visible and exact")

                local competingSpell = "legacy:spell:992034"
                GetCraftItemLink = function(index)
                    if index == 3 then return "|Henchant:992034|h[Enchant Gloves - Strength]|h" end
                    return outputLink(index)
                end
                snapshot = update()
                assert(snapshot.recipesById[competingSpell], "the competing linked row must be observed")
                GetCraftInfo, GetNumCrafts, GetCraftItemLink, GetCraftRecipeLink = readInfo, readCount, outputLink, recipeLink
                snapshot = update()
                assert(not snapshot.classicRecipeAliases[raw.id] and not snapshot.classicRecipeAliases[enchant.id],
                    "a competing saved spell prevents guessing the old linkless row's identity")
                ns.state.catalogBuildStore.professions["333"].recipesById[competingSpell] = nil
                GetCraftSpellFocus = readFocus
                update()
            end
            do
                local readInfo, itemLink, recipeLink = GetCraftInfo, GetCraftItemLink, GetCraftRecipeLink
                local reagentCount, reagentInfo, reagentLink = GetCraftNumReagents, GetCraftReagentInfo, GetCraftReagentItemLink
                local spell, item = C_Spell, C_Item
                local nativeName, carried = "Enchant Gloves - Strength", false
                C_Spell = setmetatable({GetSpellName = function(id)
                    if id == 13887 then return "Enchant Gloves - Strength" end
                    return spell and spell.GetSpellName and spell.GetSpellName(id)
                end}, {__index = spell})
                C_Item = setmetatable({GetItemCount = function(id) return id == 11145 and carried and 1 or 0 end},
                    {__index = item})
                GetCraftInfo = function(index)
                    if index == 2 then return nativeName, "Fixture Subname", "optimal", 5 end
                    return readInfo(index)
                end
                GetCraftItemLink, GetCraftRecipeLink = nil, nil
                GetCraftNumReagents = function() return 2 end
                GetCraftReagentInfo = function(_, slot)
                    if slot == 1 then return "Vision Dust", nil, 3 end
                    return "Lesser Nether Essence", nil, 2
                end
                GetCraftReagentItemLink = function(_, slot)
                    if slot == 1 then return "|Hitem:11137|h[Vision Dust]|h" end
                    return "|Hitem:11174|h[Lesser Nether Essence]|h"
                end
                local function activeEnchantTools()
                    local skill, live = ns.Catalog.GetNativePrioritySelection(CraftFrame, true)
                    assert(skill == 333 and live and not live.legacySpellID
                        and live.name == nativeName .. " (Fixture Subname)",
                        "resolving tool requirements preserves the native linkless row identity and display name")
                    return ns.Catalog.ReadLiveRequirements(live, 2)
                end
                local currentTools = activeEnchantTools()
                assert(currentTools[1].name == "Fixture Enchanting Focus" and currentTools[1].met == false
                    and currentTools[2].name == "Runed Truesilver Rod" and currentTools[2].met == false,
                    "owned CraftFrame identifies the omitted rod for the linkless enchant independently of its focus")
                carried = true
                currentTools = activeEnchantTools()
                assert(currentTools[1].met == false and currentTools[2].met == true,
                    "adding the rod turns only that verified requirement green")
                nativeName = "Enchant Gloves - Different Recipe"
                currentTools = activeEnchantTools()
                assert(#currentTools == 1 and currentTools[1].name == "Fixture Enchanting Focus",
                    "matching reagents alone cannot assign a rod to a different enchant")
                GetCraftInfo, GetCraftItemLink, GetCraftRecipeLink = readInfo, itemLink, recipeLink
                GetCraftNumReagents, GetCraftReagentInfo, GetCraftReagentItemLink = reagentCount, reagentInfo, reagentLink
                C_Spell, C_Item = spell, item
            end
            do
                local describe, reagentInfo = GetCraftDescription, GetCraftReagentInfo
                local token, caption = GetCraftButtonToken, FLUX_FIXTURE_CRAFT_ACTION
                FLUX_FIXTURE_CRAFT_ACTION = "Fixture Localized Enchant"
                GetCraftButtonToken = function() return "FLUX_FIXTURE_CRAFT_ACTION" end
                GetCraftDescription = function() return "Fixture live enchant description" end
                local _, activeRecipe = ns.Catalog.GetNativePrioritySelection(CraftFrame, true)
                assert(activeRecipe and activeRecipe.id == enchant.id
                    and activeRecipe.description == "Fixture live enchant description",
                    "the exact native Enchanting row also supplies the Flowcraft description")
                ui.RenderClassicDetails()
                assert(details.description:GetText() == "Fixture live enchant description"
                    and details.create:GetText() == FLUX_FIXTURE_CRAFT_ACTION,
                    "matching Enchanting row details use the localized native action label")
                FLUX_FIXTURE_CRAFT_ACTION = nil
                ui.RenderClassicDetails()
                assert(details.create:GetText() == ns.L.craft, "an unresolved native localization token uses the craft label")
                GetCraftReagentInfo = function(index, slot)
                    local name, icon, amount, available = reagentInfo(index, slot)
                    return name, icon, amount + 1, available
                end
                GetCraftDescription = function() return "Fixture replacement enchant description" end
                ui.RenderClassicDetails()
                assert(details.recipe.id == enchant.id and details.description:GetText() ~= "Fixture replacement enchant description"
                    and not details.create:IsEnabled(), "a changed native Enchanting fingerprint cannot supply another recipe's details")
                GetCraftDescription, GetCraftReagentInfo = describe, reagentInfo
                GetCraftButtonToken, FLUX_FIXTURE_CRAFT_ACTION = token, caption
                ui.RenderClassicDetails()
            end
            local sample = stationDiagnostic()
            assert(sample:find("GetCraftSpellFocus • sampled", 1, true)
                and sample:find("Fixture Enchanting Focus = boolean false", 1, true)
                and not sample:find("GetTradeSkillTools", 1, true) and not sample:find("Fixture Forge", 1, true)
                and GetCraftSelectionIndex() == 2 and not details.create:IsEnabled(),
                "the station command probes the exact owned CraftFrame and keeps the TradeSkillFrame out of its result")
            do
                local getInfo, getFocus, setMakeable = GetCraftInfo, GetCraftSpellFocus, CraftOnlyShowMakeable
                local available, nearFocus, nativeWrites = 0, true, 0
                GetCraftInfo = function(index)
                    if index ~= 2 then return getInfo(index) end
                    local name, subName, kind = getInfo(index)
                    return name, subName, kind, available
                end
                GetCraftSpellFocus = function(index)
                    if index == 2 then return "Fixture Enchanting Focus", nearFocus end
                end
                CraftOnlyShowMakeable = function() nativeWrites = nativeWrites + 1 end
                local function updateCraftAvailability()
                    dispatch("CRAFT_UPDATE")
                    settleEvents()
                end
                updateCraftAvailability()
                chooseGroup(ns.L.classicMakeableOnly)
                assert(not visibleRow(enchant.name), "Can craft now honors zero from GetCraftInfo's fourth return")
                available = 3
                updateCraftAvailability()
                assert(visibleRow(enchant.name).available:GetText() == "[3]",
                    "CraftFrame shows the verified native enchant count when its focus is met")
                nearFocus = false
                updateCraftAvailability()
                assert(not visibleRow(enchant.name) and nativeWrites == 0 and GetCraftSelectionIndex() == 2
                    and ui.selectedRecipeId == enchant.id and details.recipe.id == enchant.id,
                    "missing CraftFrame focus hides the row without touching native filters or selection")
                chooseGroup(ns.L.classicMakeableOnly)
                GetCraftInfo, GetCraftSpellFocus, CraftOnlyShowMakeable = getInfo, getFocus, setMakeable
                updateCraftAvailability()
            end
            checkLinkedTradeBesideEnchanting()
            checkVisibleShell(CraftFrame, classic.surfaces[CraftFrame].tabBar.frame)
            checkNativePresentation(false)
            checkTradeInput(false)
            ui.saved.perProfession[tostring(ns.Catalog.Get(recipeID).professionId)].recipeId = nil
            active = professions[1]
            TradeSkillFrame.selectedSkill = ownSecond
            TradeSkillFrame:Show()
            dispatch("TRADE_SKILL_SHOW")
            settleEvents()
            local profession, nativeRecipe = ns.Catalog.GetNativePrioritySelection(TradeSkillFrame)
            assert(CraftFrame:IsVisible() and TradeSkillFrame:IsVisible() and classic.GetActiveOwner() == TradeSkillFrame
                and ui.classicDock:GetParent() == TradeSkillFrame and profession == ns.Catalog.Get(recipeID).professionId
                and nativeRecipe.id == recipeID and ui.selectedRecipeId == recipeID and details.recipe.id == recipeID
                and not ui.craftRequirement,
                "the active TradeSkillFrame keeps its own selected recipe and station state while CraftFrame is also visible")
            TradeSkillFrame:Hide()
            dispatch("TRADE_SKILL_CLOSE")
            settleEvents()
            assert(classic.GetActiveOwner() == CraftFrame and details.recipe.id == enchant.id
                and details.requirements:GetText() == enchantRequirements,
                "closing the TradeSkillFrame returns the pane to the still-visible CraftFrame and its facility")
            CraftFrame:Hide()
            dispatch("CRAFT_CLOSE")
            settleEvents()
            assert(CraftFrame:GetWidth() == stockWidth and CraftFrame:GetHeight() == stockHeight
                and not ui.classicCover:IsShown() and CraftCreateButton:GetAlpha() == 0.73 and not ui.craftRequirement,
                "closing Enchanting clears the mask and restores the original CraftFrame")
            GetTradeSkillTools, GetCraftSpellFocus, C_Item = tools, focus, items
            ui.SetClassicDetails(false)
            CraftFrame = nil
        else
            local secondSpell, allProfessions, spellInfo = spellSlots[2], GetProfessions, GetSpellInfo
            local focus = GetCraftSpellFocus
            spellSlots[2] = professions[6]
            GetProfessions = function() return 1, 6, nil, 5, cookingLearned and 3 or nil, 4 end
            GetSpellInfo = function(id) if id == 7411 then return professions[6].name end end
            GetCraftDisplaySkillLine = function() return professions[6].name, professions[6].rank, professions[6].maxRank end
            GetNumCrafts = function() return 2 end
            GetCraftInfo = function(index)
                if index == 1 then return "Fixture Gloves", nil, "header", nil, true end
                if index == 2 then return "Enchant Gloves - Strength", nil, "optimal", 5 end
            end
            GetCraftItemLink = function() return "|Henchant:13887|h[Enchant Gloves - Strength]|h" end
            GetCraftNumReagents = function() return 1 end
            GetCraftReagentInfo = function() return "Vision Dust", nil, 3 end
            GetCraftReagentItemLink = function() return "|Hitem:11137|h[Vision Dust]|h" end
            GetCraftSelectionIndex = function() return 2 end
            GetCraftSpellFocus = function(index) if index == 2 then return "Fixture Enchanting Focus", false end end
            CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
            CraftFrame:SetSize(stockWidth, stockHeight)
            TradeSkillFrame:Hide()
            dispatch("CRAFT_SHOW")
            settleEvents()
            checkLinkedTradeBesideEnchanting()
            CraftFrame:Hide()
            dispatch("CRAFT_CLOSE")
            settleEvents()
            CraftFrame = nil
            spellSlots[2], GetProfessions, GetSpellInfo, GetCraftSpellFocus = secondSpell, allProfessions, spellInfo, focus
        end
        TradeSkillFrame:Hide()
        assert(not dock:IsVisible() and TradeSkillFrame:GetAlpha() == 0.65 and TradeSkillFrame:GetWidth() == stockWidth,
            "leaving the profession window must release the addon panel without changing the owner alpha")
        if client ~= "era" then
            -- Two link-bearing rows can share their entire displayed/output identity.
            otherSmithingRecipe.recipe = secondSmithingRecipe.recipe
            otherSmithingRecipe.output, otherSmithingRecipe.reagent = secondSmithingRecipe.output, secondSmithingRecipe.reagent
            ui.saved.perProfession[tostring(ns.Catalog.Get(recipeID).professionId)].recipeId = nil
            active = professions[1]
            TradeSkillFrame:Show()
            dispatch("TRADE_SKILL_SHOW")
            observe(professions[1], true)
            local twinID = recipeKey(professions[1], otherSmithingRecipe)
            local function visibleIdentity(id)
                for _, row in ipairs(ui.recipeRows) do
                    local identity = row.record and row.record.recipe
                    if row:IsVisible() and identity and identity.id == id then return row end
                end
            end
            assert(twinID ~= recipeID and visibleIdentity(recipeID).record.name == visibleIdentity(twinID).record.name,
                "the browser exposes both same-name recipes by the stable native spell links")
            local function editMetadata(id, action, text)
                visibleIdentity(id):Fire("OnClick", "RightButton")
                ui.menu.actions[action]:Fire("OnClick", "LeftButton")
                ui.menu.editor:SetText(text)
                ui.menu.editor:Fire("OnEnterPressed")
                settleEvents()
            end
            editMetadata(recipeID, 2, "Fixture Raid Batch")
            editMetadata(recipeID, 3, "Fixture stock urgent")
            editMetadata(twinID, 2, "Fixture Guild Batch")
            editMetadata(twinID, 3, "Fixture guild reserve")

            smithingRows[ownSecond], smithingRows[11] = otherSmithingRecipe, secondSmithingRecipe
            dispatch("TRADE_SKILL_UPDATE")
            settleEvents()
            chooseGroup("Fixture Raid Batch")
            ui.search:SetText("stock urgent")
            ui.search:Fire("OnTextChanged", true)
            settleEvents()
            local tagged, other = ui.saved.recipeMeta[recipeID], ui.saved.recipeMeta[twinID]
            assert(tagged.group == "Fixture Raid Batch" and tagged.note == "Fixture stock urgent"
                and other.group == "Fixture Guild Batch" and other.note == "Fixture guild reserve"
                and not visibleIdentity(twinID), "tagging and filtering never exchange metadata between equal display names")
            chat.active, chat.modified = true, true
            local beforeLink, selectedBeforeLink, nativeBeforeLink = #chat.drafts, ui.selectedRecipeId, GetTradeSkillSelectionIndex()
            assert(visibleIdentity(recipeID)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(#chat.drafts == beforeLink + 1 and chat.drafts[#chat.drafts] == GetTradeSkillRecipeLink(11)
                and chat.drafts[#chat.drafts] ~= GetTradeSkillRecipeLink(ownSecond)
                and ui.selectedRecipeId == selectedBeforeLink and GetTradeSkillSelectionIndex() == nativeBeforeLink
                and chat.sent == 0, "a modified click pastes the exact reordered spell link and leaves selection unchanged")
            chat.modified = false
            assert(visibleIdentity(recipeID)):Fire("OnClick", "LeftButton")
            settleEvents()
            assert(ui.selectedRecipeId == recipeID and ui.preview.rootRecipeId == recipeID
                and ns.Catalog.ResolveLive(ns.Catalog.Get(recipeID)) == 11 and GetTradeSkillSelectionIndex() == 11,
                "clicking the tagged recipe after reorder selects the exact native row and graph")
            ui.quantity:SetText("3")
            ui.quantity:Fire("OnTextChanged", true)
            settleEvents()
            assert(ui.queuePlan.enabled, "the resolved tagged recipe should be eligible to queue")
            ui.queuePlan:Fire("OnClick", "LeftButton")
            settleEvents()
            local job = assert(ns.Queue.GetOpenJobs()[1])
            assert(job.rootRecipeId == recipeID and job.goal.quantity == 3 and job.tasks[#job.tasks].recipeId == recipeID,
                "the accepted queue retains the tagged spell identity and exact requested quantity")
            TradeSkillFrame:Hide()
            settleEvents()
        end
        do
            local tracking = ns.ClassicRecipeTracking
            local otherID = recipeKey(professions[1], unclassifiedSmithingRecipe)
            assert(not TradeSkillFrame:IsVisible() and not ui.classicDetails.trackRecipe:IsVisible()
                and tracking.pane:IsVisible() and tracking.pane:GetParent() == UIParent
                and trackedRecipeRow(tracking, "recipe", recipeID) and trackedRecipeRow(tracking, "recipe", otherID),
                "both recipes remain tracked in the UI root after the native profession window closes")
            local count, reads = Flux.Inventory.GetCount, 0
            Flux.Inventory.GetCount = function(itemID, options)
                if itemID == secondSmithingRecipe.reagent and options and options.bags and options.bank == false
                    and options.warband == false then
                    reads = reads + 1
                    return 1
                end
                return count(itemID, options)
            end
            ns:Emit("INVENTORY_CHANGED", ns.InventoryAdapter.GetStatus(), {regions = {bags = true}})
            settleEvents()
            local reagent = assert(trackedRecipeRow(tracking, "reagent", recipeID, secondSmithingRecipe.reagent))
            assert(reads > 0 and reagent.have == 1 and reagent.required == 2,
                "a bags-only inventory update refreshes reagent progress with the profession window closed")
            assert(trackedRecipeRow(tracking, "recipe", recipeID)).remove:Fire("OnClick", "LeftButton")
            settleEvents()
            assert(not tracking.IsTracked(recipeID) and tracking.IsTracked(otherID) and tracking.pane:IsVisible(),
                "removing one tracked recipe leaves the other visible")
            tracking.SetTracked(otherID, false)
            settleEvents()
            assert(not tracking.pane:IsVisible() and not next(ns.state.char.classicTrackedRecipes or {}),
                "untracking the last recipe hides the tracker and clears its saved ID")
            Flux.Inventory.GetCount = count
        end
        if client == "classic" then
            local smithing, engineering = professions[1], professions[2]
            local previous = {}
            for _, name in ipairs({"GetNumTradeSkills", "GetTradeSkillInfo", "GetTradeSkillItemLink",
                "GetTradeSkillRecipeLink", "GetTradeSkillNumMade", "GetTradeSkillNumReagents", "GetTradeSkillReagentInfo",
                "GetTradeSkillReagentItemLink", "GetTradeSkillTools", "C_Map", "UnitPosition", "IsPlayerMoving"}) do
                previous[#previous + 1] = {name, _G[name]}
            end
            engineering.name, engineering.id, engineering.spell = "Engineering", 202, 4036
            local recipes = {
                [smithing] = {spell = 2672, item = 2868, name = "Patterned Bronze Bracers", reagents = {{2841, 5}, {3478, 2}}},
                [engineering] = {spell = 12584, item = 10558, name = "Gold Power Core", reagents = {{3577, 1}}},
            }
            GetNumTradeSkills = function() return active and recipes[active] and 1 or 0 end
            local function nativeRow(index)
                return index == 1 and recipes[active]
            end
            GetTradeSkillInfo = function(index)
                local recipe = nativeRow(index)
                if recipe then return recipe.name, "optimal", 5 end
            end
            GetTradeSkillItemLink = function(index) return "item:" .. nativeRow(index).item end
            GetTradeSkillRecipeLink = function(index)
                local recipe = nativeRow(index)
                return "|Henchant:" .. recipe.spell .. "|h[" .. recipe.name .. "]|h"
            end
            GetTradeSkillNumMade = function() return 1, 1 end
            GetTradeSkillNumReagents = function(index) return #nativeRow(index).reagents end
            GetTradeSkillReagentInfo = function(index, slot) return "Fixture metal", nil, nativeRow(index).reagents[slot][2], 10 end
            GetTradeSkillReagentItemLink = function(index, slot) return "item:" .. nativeRow(index).reagents[slot][1] end
            local stationMet = 1
            GetTradeSkillTools = function(index) if nativeRow(index) then return "Anvil", stationMet end end
            C_Map = nil
            UnitPosition = function() return 40, 50, 13, 0 end
            IsPlayerMoving = function() return false end

            local function open(profession)
                active, TradeSkillFrame.selectedSkill = profession, 1
                TradeSkillFrame:Show()
                dispatch("TRADE_SKILL_SHOW")
                settleEvents()
                local id = "legacy:spell:" .. recipes[profession].spell
                assert(classic.GetActiveOwner() == TradeSkillFrame and ui.requirementRecipe and ui.requirementRecipe.id == id,
                    "the same native owner has changed to the exact owned Anvil recipe")
                local requirements = ui.requirementEvidence
                local anchor
                for _, requirement in ipairs(requirements) do
                    if requirement.name == "Anvil" then anchor = requirement end
                end
                assert(anchor and anchor.stationID == 1 and anchor.met == nil)
                return id
            end
            local previousJob = ui.job
            ui.job = nil
            local smith = open(smithing)
            local exact = assert(ui.GetClassicRequirementContext(smith))
            ns:Emit("CLASSIC_REQUIREMENT_ATTEMPT", smith, nil, exact)
            local historical = ns.L.clients.requirementLastMet:format("Anvil")
            assert(ui.classicStationOutcomes and ui.classicStationOutcomes[1] == true
                and ui.craftRequirementText:find(ns.L.clients.requirementLastMet:format("Anvil, Blacksmith Hammer"), 1, true))
            local engineer = open(engineering)
            local engineeringContext = assert(ui.GetClassicRequirementContext(engineer))
            assert(engineer ~= smith and engineeringContext ~= exact and not ui.classicRequirementAttempt
                and ui.craftRequirementText:find(historical, 1, true) and not ui.craftRequirement,
                "a same-position owned profession switch keeps only the exact Anvil history")
            ns:Emit("CLASSIC_REQUIREMENT_ATTEMPT", smith, "Anvil", exact, 1)
            assert(ui.craftRequirementText:find(historical, 1, true),
                "the old craft context cannot revise the new recipe's shared record")

            stationMet = false
            dispatch("TRADE_SKILL_DETAILS_UPDATE")
            settleEvents()
            assert(ui.craftRequirement:find(ns.L.clients.requires:format("Anvil"), 1, true)
                and not (ui.classicStationOutcomes and ui.classicStationOutcomes[1]),
                "a current negative station flag supersedes shared history")
            stationMet = 1
            dispatch("TRADE_SKILL_DETAILS_UPDATE")
            settleEvents()
            assert(not ui.craftRequirementText:find(historical, 1, true))
            ns:Emit("CLASSIC_REQUIREMENT_ATTEMPT", engineer, nil, engineeringContext)
            assert(ui.classicStationOutcomes and ui.classicStationOutcomes[1])
            dispatch("PLAYER_STARTED_MOVING")
            settleEvents()
            assert(not ui.classicStationOutcomes and not ui.craftRequirementText:find(historical, 1, true),
                "movement clears the shared station history")
            TradeSkillFrame:Hide()
            settleEvents()
            ui.job = previousJob
            for _, entry in ipairs(previous) do _G[entry[1]] = entry[2] end
        end
        assert(not ns.state.lastError, ns.state.lastError)
        return
    end
    dispatch("ADDON_LOADED", client == "forever" and "Blizzard_Professions" or "Blizzard_TradeSkillUI")
    dispatch("TRADE_SKILL_SHOW")
    assert(ns.UI.window:IsVisible() and ns.UI.graph.frame:IsVisible(), "workbench does not attach after Blizzard load-on-demand")
    checkInlineCraftPreferences(ns.UI)
    if client == "forever" then
        assert(not ns.ClassicRecipeTracking, "Forever retains its native recipe tracking")
        assert(ns.UI.window.parent == ProfessionsFrame.CraftingPage)
        assert(ns.UI.window:GetFrameLevel() > ProfessionsFrame.CraftingPage:GetFrameLevel())
        checkNativeTools(ProfessionsFrame.CraftingPage)
        assert(clientCallbacks["Professions.RecipeSelected"] == 1, "duplicate native recipe hook")
        local savedMode = ns.UI.saved.nativeMode
        gamepad = true
        dispatch("INPUT_DEVICE_INTERFACE_TRANSITION", 1, 0)
        assert(not ns.UI.window:IsVisible() and not ns.UI.returnButton:IsShown()
            and ProfessionsFrame.CraftingPage:IsVisible(),
            "controller interface did not hand back the visible native working region")
        assert(ns.UI.saved.nativeMode == savedMode, "controller interface changed the user's saved view")
        gamepad = false
        dispatch("INPUT_DEVICE_INTERFACE_TRANSITION", 0, 1)
        assert(ns.UI.window:IsVisible(), "mouse and keyboard interface did not restore the previous workbench view")
    end
end

local retail = {version = "12.1.5", build = "70961", interface = 120105}
local retailCurrent = {version = "12.1.7", build = "71138", interface = 120107}
if packageTarget == "retail" then
    run("retail", retail, true)
    run("retail", retailCurrent, true)
    run("era", expected.era, false)
    run("unexpected-version", {version = "9.9.9", build = "99999", interface = 120105}, false)
else
    for client, info in pairs(expected) do
        run(client, info, not packageTarget or packageTarget == client)
    end
    run("retail", retail, not packageTarget)
    if not packageTarget then
        run("retail", retailCurrent, true)
        run("retail", retail, true, retailFiles)
        run("retail", retailCurrent, true, retailFiles)
    end
    run("unexpected-version", {version = "9.9.9", build = "99999", interface = 16001}, false)
end
for _, info in ipairs(wrathReference) do
    run("classic", info, not packageTarget)
    run("unexpected-version", {version = info.version, build = tostring(tonumber(info.build) + 1),
        interface = info.interface}, false)
end
if not packageTarget or packageTarget == "era" then run("era", expected.era, true, nil, true) end
if not packageTarget or packageTarget == "retail" then run("retail", retailCurrent, true, nil, "pending-refresh") end
if not packageTarget or packageTarget == "forever" then run("forever", expected.forever, true, nil, "pending-refresh") end
print("runtime TOC load, late owner and native host, and client capability checks passed")
