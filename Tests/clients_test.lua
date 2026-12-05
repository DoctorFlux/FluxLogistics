local FC = {target = "forever", state = {characterKey = "actor", build = 16001, catalogStore = {}}}
local function loadModule(module)
    return assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
loadModule("Locale")
FC.target = "era"
loadModule("ClassicToolRequirements")
loadModule("ClassicStationRequirements")
FC.target = "forever"
loadModule("Catalog")
loadModule("Clients")

do
    local lookup = FC.ClassicStationRequirements.ForRecipe
    local focus, name, spell = lookup("era", 70576, 2538, 185, 2679, nil, "esES")
    assert(focus == 4 and name == "Fuego de cocina" and spell == 2538,
        "Era uses its own localized client label for the exact fire requirement")
    focus, name, spell = lookup("classic", 70631, nil, 975, 2679, "2679:1:1:2672x1", "esES")
    assert(focus == 4 and name == "Lumbre" and spell == 2538,
        "a Mists cooking child skill uses the verified reagent signature and the Mists focus label")
    assert(not lookup("era", 70577, 2538, 185, 2679, nil, "esES")
        and not lookup("era", 70576, 2538, 185, 2679, nil, "itIT")
        and not lookup("classic", 70631, nil, 975, 2679, "2679:1:1:2672x2", "esES")
        and not lookup("classic", 70631, nil, 975, 2679, "999999:1:1:2672x1", "esES"),
        "wrong builds, unavailable locales and inconsistent recipe signatures cannot supply a station")
    focus, name = lookup("anniversary", 70577, 2657, 186, 2840, nil, "enGB")
    assert(focus == 3 and name == "Forge", "the verified enGB focus export is identical to enUS")
end

do
    local lookup = FC.ClassicToolRequirements.ForEnchant
    local title, other = "Fixture Localized Enchant", "Fixture Other Enchant"
    local names = {[7418] = title, [7420] = other}
    local function readName(id) return names[id] end
    for _, build in ipairs({{"era", 70576}, {"anniversary", 70577}, {"classic", 70631}}) do
        local tools = lookup(build[1], build[2], title, "enchant:10940x1", readName)
        assert(tools and tools[6218], "a unique localized enchant name and full reagents identify its rod")
        assert(not lookup(build[1], build[2], title, "enchant:10940x2", readName)
            and not lookup(build[1], build[2] - 1, title, "enchant:10940x1", readName),
            "a different reagent amount or build cannot identify the enchant")
    end
    names[7420] = nil
    assert(not lookup("era", 70576, title, "enchant:10940x1", readName),
        "an unreadable same-reagent spell cannot be ruled out")
    names[7420] = title
    assert(not lookup("era", 70576, title, "enchant:10940x1", readName),
        "matching localized names and reagents may still refer to two different enchants")
    names = {[13817] = other, [13836] = other, [439156] = title}
    assert(not lookup("era", 70576, title, "enchant:11137x5", readName),
        "an item-producing recipe can compete for identity without supplying an enchant tool")
end

local openProfession, ready, foreign = 171, true, false
local recipeID, outputID, cooldown, requirementsMet = 9221, 621, nil, true
local recipeInfo = {recipeID = recipeID, learned = true, canCreateMultiple = true, craftable = true}
local schematic = {recipeType = 1, quantityMin = 2, quantityMax = 3, outputItemID = outputID,
    reagentSlotSchematics = {
        {reagentType = 1, quantityRequired = 1, slotIndex = 1, dataSlotIndex = 11, dataSlotType = 1,
            reagents = {{itemID = 410}}},
        {reagentType = 1, quantityRequired = 2, slotIndex = 2, dataSlotIndex = 12, dataSlotType = 2,
            reagents = {{itemID = 420}, {itemID = 430}}},
        {reagentType = 2, quantityRequired = 1, slotIndex = 3, dataSlotIndex = 13, dataSlotType = 2,
            reagents = {{itemID = 440}}},
    },
}
_G.Enum = {
    TradeskillRecipeType = {Item = 1},
    CraftingReagentType = {Basic = 1, Optional = 2},
    TradeskillSlotDataType = {Reagent = 1, ModifiedReagent = 2},
}
_G.C_TradeSkillUI = {
    GetChildProfessionInfo = function() return {professionID = 1001, parentProfessionID = openProfession, sourceCounter = 5} end,
    IsTradeSkillReady = function() return ready end,
    IsNPCCrafting = function() return foreign end,
    GetRecipeInfo = function(id) if id == recipeID then return recipeInfo end end,
    GetRecipeSchematic = function(id) if id == recipeID then return schematic end end,
    GetProfessionInfoByRecipeID = function() return {professionID = 171} end,
    GetRecipeCooldown = function() return cooldown, cooldown ~= nil, cooldown and 0, cooldown and 1 end,
    GetRecipeRequirements = function() return {{name = "Test station", met = requirementsMet}} end,
}
_G.GetServerTime = function() return 300 end

local selected, spinner, clicks, submitted, freeSlots, nativeCap = nil, 0, 0, nil, 2, 30
local nativePress = false
local allocations = {}
local transaction = {
    OverwriteAllocation = function(_, slot, reagent, quantity)
        allocations[slot] = {dataSlotIndex = schematic.reagentSlotSchematics[slot].dataSlotIndex,
            reagent = reagent, quantity = quantity}
    end,
    HasAnyAllocations = function(_, slot) return allocations[slot] ~= nil end,
    CreateReagentInfoTbl = function() return {allocations[1]} end,
    CreateCraftingReagentInfoTbl = function() return {allocations[2], allocations[3]} end,
}
local shown = function() return true end
local page = {
    IsShown = shown,
    SchematicForm = {
        GetRecipeInfo = function() return selected end,
        GetTransaction = function() return transaction end,
    },
    SelectRecipe = function(_, info) selected = info end,
    SetOverrideCastBarActive = function() end,
    CreateInternal = function(self)
        assert(nativePress, "the adapter activated Blizzard Create")
        self:SetOverrideCastBarActive(true)
        clicks = clicks + 1
    end,
    CreateButton = {
        IsShown = shown,
        IsEnabled = shown,
        Click = function() error("the adapter must not synthesize a Forever button click") end,
    },
    GetCraftableCount = function() return nativeCap end,
    CreateMultipleInputBox = {
        IsEnabled = shown,
        SetValue = function(_, number) spinner = number end,
        GetValue = function() return spinner end,
    },
}
_G.hooksecurefunc = function(object, method, callback)
    local original = assert(object[method])
    object[method] = function(...)
        original(...)
        callback(...)
    end
end
local function createNatively(id, count)
    nativePress = true
    page:CreateInternal(id, count, 1)
    nativePress = false
end
local switchedTo = nil
_G.ProfessionsFrame = {IsShown = shown, CraftingPage = page, rightProfessionTabs = {
    {IsShown = shown, skillLine = 197, OnClick = function() switchedTo = 197 end},
}}
local locations = {}
_G.Flux = {
    Inventory = {
        Containers = {
            GetCarriedBagIDs = function() return {0, 1, 2, 5, -1} end,
            IsReagentBag = function(bag) return bag == 5 end,
            IsKeyringBag = function(bag) return bag == -1 end,
        },
        Find = function(_, options)
            assert(options.bags and not options.bank)
            return locations
        end,
    },
    Container = {
        GetNumFreeSlots = function(bag)
            if bag == 0 then return freeSlots, nil end
            if bag == 1 then return 12, 32 end
            if bag == 2 then return 12, nil end
            return 6, 0 -- fixture uses explicit owner identity for these special bags
        end,
    },
}
_G.FluxInv = {
    GetTotalFreeBagSlots = function()
        return freeSlots + 36 -- installed legacy helper does not qualify output bags
    end,
}
_G.C_Item = {GetItemMaxStackSizeByID = function() return 5 end}

local clients = FC.Clients
do
    local oil, potion, fish = 6370, 5634, 6358
    local inventory, container, itemAPI = Flux.Inventory, Flux.Container, C_Item
    local cursorInfo, clearCursor, lockdown, merchant = GetCursorInfo, ClearCursor, InCombatLockdown, MerchantFrame
    local cursor, originBag, originSlot, inCombat, settling = nil, nil, nil, false, false
    local pickups, snapshotWalks, locationQueries = 0, 0, 0
    local fishIsReagent = true
    local function stack(itemID, count)
        return {itemID = itemID, stackCount = count, isLocked = false, hyperlink = "item:" .. itemID}
    end
    local bags = {[0] = {stack(oil, 6), stack(potion, 5)}, [5] = {stack(oil, 14)}}
    Flux.Inventory = {
        Containers = {
            GetCarriedBagIDs = function() return {0, 5} end,
            IsKeyringBag = function() return false end,
            IsReagentBag = function(bag) return bag == 5 end,
        },
        IsReliable = function() return true end,
        GetLiveCount = function() return 20 end,
        Find = function(itemID)
            locationQueries = locationQueries + 1
            local found = {}
            for bag, contents in pairs(bags) do
                for slot, info in pairs(contents) do
                    if info.itemID == itemID then found[#found + 1] = {region = "bags", bag = bag, slot = slot} end
                end
            end
            return found
        end,
        ForEachLocation = function(callback, options)
            assert(options.bags and not options.bank and not options.mail)
            snapshotWalks = snapshotWalks + 1
            -- The inventory walker excludes the dedicated reagent bag.
            for slot, info in pairs(bags[0]) do
                callback({region = "bags", bag = 0, slot = slot, itemID = info.itemID})
            end
        end,
    }
    Flux.Container = {
        GetNumFreeSlots = function(bag)
            local free = 0
            for slot = 1, 2 do if not bags[bag][slot] then free = free + 1 end end
            return free, 0
        end,
        GetNumSlots = function() return 2 end,
        GetItemInfo = function(bag, slot) return bags[bag][slot], bags[bag][slot] == nil end,
        PickupItem = function(bag, slot)
            pickups = pickups + 1
            local other = bags[bag][slot]
            if not cursor then
                originBag, originSlot = bag, slot
                cursor, bags[bag][slot] = other, nil
            else
                bags[bag][slot] = stack(cursor.itemID, cursor.stackCount + (other and other.stackCount or 0))
                bags[bag][slot].isLocked = settling
                cursor = nil
            end
        end,
    }
    C_Item = {
        GetItemInfo = function(itemID)
            return unpack({[8] = 20, [12] = 7, [17] = itemID == oil or itemID == fish and fishIsReagent}, 1, 17)
        end,
        GetItemMaxStackSizeByID = function() return 20 end,
    }
    GetCursorInfo = function() if cursor then return "item", cursor.itemID end end
    ClearCursor = function()
        if cursor then bags[originBag][originSlot], cursor = cursor, nil end
    end
    InCombatLockdown = function() return inCombat end
    MerchantFrame = {IsShown = function() return true end}

    local task = {outputItemID = potion, inputs = {{itemID = oil}}}
    bags[0][1].isLocked = true
    local locked, state = clients.FindCraftReagentMove(task)
    assert(not locked and state == "blocked" and pickups == 0, "a locked source can be checked after bags settle")
    bags[0][1].isLocked = false
    local move = assert(clients.FindCraftReagentMove(task))
    assert(move.sourceBag == 0 and move.targetBag == 5 and move.targetQuantity == 14 and pickups == 0)
    bags[5][1].isLocked = true
    assert(clients.MoveCraftReagentStack(task, move) == "blocked" and pickups == 0, "reject a stale locked destination")
    bags[5][1].isLocked = false
    cursor = stack(potion, 5)
    assert(clients.MoveCraftReagentStack(task, move) == "blocked" and pickups == 0, "leave a player cursor alone")
    cursor, inCombat = nil, true
    assert(clients.MoveCraftReagentStack(task, move) == "blocked" and pickups == 0, "no bag moves during combat")
    inCombat = false
    assert(clients.MoveCraftReagentStack(task, move) == "moved" and pickups == 2 and not bags[0][1]
        and bags[5][1].stackCount == 20, "merge the whole reagent stack while a merchant is visible")
    local _, reason = clients.FindCraftReagentMove(task)
    assert(reason == "unavailable" and bags[0][2].itemID == potion, "crafted potions stay in the general bag")

    bags[0][1], settling = stack(oil, 20), true
    local status, receipt = clients.MoveCraftReagentStack({outputItemID = oil, inputs = {}})
    assert(status == "pending" and receipt.targetSlot == 2 and pickups == 4 and not cursor)
    assert(clients.ConfirmCraftReagentMove(receipt) == nil, "wait for the moved stack to unlock")
    bags[5][2].isLocked = false
    assert(clients.ConfirmCraftReagentMove(receipt) and not bags[0][1] and bags[5][2].stackCount == 20,
        "the crafted reagent can also move into a verified empty reagent slot")

    settling = false
    bags[0][1], bags[5][2] = stack(fish, 6), stack(fish, 14)
    assert(not clients.FindCraftReagentMove(task), "unlisted reagents require an opted packing context")
    task.includeCarriedReagents = true
    local queries = locationQueries
    local fallback = assert(clients.FindCraftReagentMove(task))
    assert(fallback.itemID == fish and fallback.targetQuantity == 14 and fallback.targetBag == 5
        and snapshotWalks == 1 and locationQueries == queries,
        "one opted walk finds a compatible carried reagent and the native scan includes the dedicated target stack")
    fishIsReagent = false
    assert(clients.MoveCraftReagentStack(task, fallback) == "blocked" and pickups == 4,
        "a previously proposed fallback must still have verified crafting reagent metadata")
    fishIsReagent = true
    assert(clients.MoveCraftReagentStack(task, fallback) == "moved" and pickups == 6 and not bags[0][1]
        and bags[5][2].stackCount == 20, "the verified extra reagent frees a general slot")
    bags[5][1] = nil
    assert(not clients.FindCraftReagentMove(task), "the opted fallback leaves an ordinary potion in its general slot")

    bags[0][1], bags[0][2], bags[5][2] = stack(oil, 6), stack(fish, 6), stack(fish, 14)
    local explicit = assert(clients.FindCraftReagentMove(task))
    assert(explicit.itemID == oil and explicit.targetQuantity == 0,
        "an explicit recipe reagent retains priority over a carried fallback that could merge")

    Flux.Inventory, Flux.Container, C_Item = inventory, container, itemAPI
    GetCursorInfo, ClearCursor, InCombatLockdown, MerchantFrame = cursorInfo, clearCursor, lockdown, merchant
end
assert(clients.CurrentProfessionID() == 171, "uses the child's parent profession")
ready = false
assert(clients.CurrentProfessionID() == nil, "unready native source has no qualified profession")
ready, foreign = true, true
assert(clients.CurrentProfessionID() == nil, "NPC data source excluded")
foreign = false
do
    local frame = ProfessionsFrame
    local tab = frame.rightProfessionTabs[1]
    assert(not clients.SwitchProfession(197) and switchedTo == 197,
        "a visible tab that merely opens Recipes is not an acknowledged skill switch")
    local originalClick = tab.OnClick
    local nativeChanging = false
    C_TradeSkillUI.IsDataSourceChanging = function() return nativeChanging end
    tab.OnClick = function() nativeChanging = true end
    assert(clients.SwitchProfession(197) and not clients.CurrentProfessionID(),
        "the exact tab fallback can report a witnessed asynchronous transition")
    nativeChanging = false
    tab.OnClick = function() openProfession = 197 end
    assert(clients.SwitchProfession(197) and clients.CurrentProfessionID() == 197,
        "the exact tab fallback can verify a synchronous open")
    openProfession = 171

    local attempts, opened = 0, true
    local tabAttempts = 0
    tab.OnClick = function() tabAttempts = tabAttempts + 1; error("native tab unavailable") end
    C_TradeSkillUI.GetBaseProfessionInfo = function() return {professionID = openProfession} end
    C_TradeSkillUI.OpenTradeSkill = function(skillLineID)
        attempts = attempts + 1
        assert(skillLineID == 197, "open receives the exact saved base skill line")
        return opened
    end
    assert(clients.SwitchProfession(197) and attempts == 1 and tabAttempts == 0,
        "a different visible skill uses the acknowledged native opener, not the tab")
    opened = false
    assert(not clients.SwitchProfession(197) and attempts == 2 and tabAttempts == 0,
        "the refused cross-switch cannot fall through to a second action")
    opened = true

    local pageShown = false
    openProfession = 197
    page.IsShown = function() return pageShown end
    tab.OnClick = function() tabAttempts = tabAttempts + 1; pageShown = true end
    assert(clients.SwitchProfession(197) and pageShown and tabAttempts == 1 and attempts == 2,
        "the retained Book skill uses its exact tab to reveal Recipes without recasting")
    pageShown = false
    tab.OnClick = function() tabAttempts = tabAttempts + 1; error("native tab unavailable") end
    local bootstrap = OpenProfessionUIToSkillLine
    OpenProfessionUIToSkillLine = function(id) assert(id == openProfession); pageShown = true end
    assert(clients.SwitchProfession(197) and pageShown and tabAttempts == 2 and attempts == 2,
        "the retained Book skill uses the native reveal if its tab errors")
    OpenProfessionUIToSkillLine = bootstrap
    tab.OnClick = originalClick
    page.IsShown, openProfession = shown, 171

    frame.IsShown = function() return false end
    assert(clients.SwitchProfession(197) and attempts == 3 and clicks == 0, "one press opens a hidden native profession")
    ProfessionsFrame = nil
    assert(clients.SwitchProfession(197) and attempts == 4 and clicks == 0, "cold profession window opens by skill line")
    opened = false
    assert(not clients.SwitchProfession(197) and attempts == 5, "a refused open is not reported as a pending switch")
    opened = nil
    assert(not clients.SwitchProfession(197) and attempts == 6, "the native acknowledgement is required")
    InCombatLockdown = function() return true end
    assert(not clients.SwitchProfession(197) and attempts == 6, "combat blocks opening")
    InCombatLockdown = nil
    assert(not clients.SwitchProfession(0) and attempts == 6, "invalid skill lines do not reach the opener")
    local auction = FluxAuctionRestock
    local sharedCalls, sharedOpened = 0, true
    FluxAuctionRestock = {Followup = {OpenProfession = function(skillLineID)
        assert(skillLineID == 197)
        sharedCalls = sharedCalls + 1
        return sharedOpened
    end}}
    assert(clients.SwitchProfession(197) and sharedCalls == 1 and attempts == 6, "the shared owner handles cold opens")
    sharedOpened = false
    assert(not clients.SwitchProfession(197) and sharedCalls == 2 and attempts == 6,
        "a refusal from the shared owner never starts a second open route")
    FluxAuctionRestock = auction
    C_TradeSkillUI.OpenTradeSkill, C_TradeSkillUI.GetBaseProfessionInfo, C_TradeSkillUI.IsDataSourceChanging = nil, nil, nil
    ProfessionsFrame = frame
    frame.IsShown = shown
end

local exactRecipe = {id = recipeID, recipeID = recipeID, learned = true, completeness = "complete",
    outputKind = "item", yield = 2, yieldMax = 3, professionId = 171}
do
    local api = C_TradeSkillUI
    local base, byID = api.GetBaseProfessionInfo, api.GetProfessionInfoByRecipeID
    local native = Professions
    api.GetBaseProfessionInfo = function() return {professionID = 171, skillLevel = 261, maxSkillLevel = 300} end
    api.GetProfessionInfoByRecipeID = function() return {professionID = 171, skillLevel = 0, maxSkillLevel = 0} end
    local rank, maximum = clients.GetRecipeSkillProgress(exactRecipe)
    assert(rank == 261 and maximum == 300, "missing recipe ranks use the exact open profession progress")
    Professions = {GetProfessionInfo = function()
        return {professionID = 2948, parentProfessionID = 197, skillLevel = 237, maxSkillLevel = 300}
    end}
    assert(clients.GetRecipeSkillProgress(exactRecipe) == 261,
        "the native rank bar cannot lend its rank to a different profession")
    exactRecipe.professionId = 197
    api.GetProfessionInfoByRecipeID = function() return {professionID = 197, skillLevel = 300, maxSkillLevel = 300} end
    rank, maximum = clients.GetRecipeSkillProgress(exactRecipe)
    assert(rank == 237 and maximum == 300, "the difficulty strip shares the native Tailoring bar's skill scale")
    Professions = native
    api.GetProfessionInfoByRecipeID = function() return {professionID = 171, skillLevel = 0, maxSkillLevel = 0} end
    assert(not clients.GetRecipeSkillProgress(exactRecipe), "another profession must not supply the visible rank")
    exactRecipe.professionId = 171
    api.GetBaseProfessionInfo, api.GetProfessionInfoByRecipeID = base, byID
end
local liveFacts = assert(FC.Catalog.ReadModernRecipe(recipeID, openProfession))
assert(not liveFacts.blocker and #liveFacts.choices == 2, "only supported required choices are enumerated")
assert(liveFacts.minYield == 2 and liveFacts.maxYield == 3, "guaranteed yield and possible maximum preserved")
do
    local api = C_TradeSkillUI
    local byID, describe = api.GetProfessionInfoByRecipeID, api.GetRecipeDescription
    local effect = "Permanently enchant bracers to increase Stamina by 2."
    api.GetProfessionInfoByRecipeID = function() return {professionID = 333} end
    api.GetRecipeDescription = function(id, reagents)
        assert(id == recipeID and type(reagents) == "table")
        return effect
    end
    local info = {recipeID = recipeID, learned = true, isEnchantingRecipe = true, name = "Fixture Enchant"}
    assert(FC.Catalog.ReadModernRecipe(recipeID, 333, info).description == effect)
    effect = " \n  "
    assert(not FC.Catalog.ReadModernRecipe(recipeID, 333, info).description,
        "an unavailable enchant tooltip has no description")
    api.GetProfessionInfoByRecipeID, api.GetRecipeDescription = byID, describe
end
local task = {recipeId = recipeID, professionId = openProfession, outputItemID = outputID,
    outputKind = "item", executions = 4, yield = 2, reagentChoice = liveFacts.choices[2],
    inputs = {{itemID = 410, quantity = 4}, {itemID = 430, quantity = 8}}}
local function record(count) submitted = count; return true end

requirementsMet = false
local required, station = clients.Resolve(task, exactRecipe)
assert(required == nil and station == FC.L.clients.requires:format("Test station"),
    "required station blocks live execution with the named warning")
assert(FC.Catalog.ReadLiveRequirements(exactRecipe)[1].met == false)
requirementsMet, cooldown = true, 60
assert(FC.Catalog.ReadLiveRequirements(exactRecipe)[1].met == true, "the warning reads the current native requirement")
assert(clients.Resolve(task, exactRecipe) == nil, "cooldown blocks live execution")
cooldown = nil
do
    local getRequirements = C_TradeSkillUI.GetRecipeRequirements
    local native = {{name = "Test station", met = 0, type = 0}, {name = "Portable tool", met = 1, type = 1}}
    C_TradeSkillUI.GetRecipeRequirements = function(id)
        assert(id == recipeID, "requirements must belong to the exact modern recipe")
        return native
    end
    local live = FC.Catalog.ReadLiveRequirements(exactRecipe)
    assert(live[1].met == false and live[2].met == true,
        "modern requirement rows retain independent unavailable and available flags")
    local known = {{name = "Test station", met = true, kind = 0}, {name = "Portable tool", met = true, kind = 1}}
    native = {{name = "Portable tool", met = true, type = 1}}
    local result, unverified = FC.Catalog.ReconcileRequirements(FC.Catalog.ReadLiveRequirements(exactRecipe), known)
    assert(unverified and #result == 2 and result[1].met == true and result[2].name == "Test station"
        and result[2].met == nil, "a partial modern list preserves the omitted station without using its cached green state")
    native = {}
    result, unverified = FC.Catalog.ReconcileRequirements(FC.Catalog.ReadLiveRequirements(exactRecipe), known)
    assert(unverified and #result == 2 and result[1].met == nil and result[2].met == nil,
        "a successful empty list cannot verify known station availability")
    result, unverified = FC.Catalog.ReconcileRequirements(FC.Catalog.ReadLiveRequirements(exactRecipe))
    assert(#result == 0 and not unverified, "a recipe without known stations keeps a verified empty list")
    C_TradeSkillUI.GetRecipeRequirements = nil
    result, unverified = FC.Catalog.ReconcileRequirements(FC.Catalog.ReadLiveRequirements(exactRecipe), known)
    assert(unverified and #result == 2 and result[1].met == nil,
        "an absent modern provider retains known requirement names without confirming them")
    C_TradeSkillUI.GetRecipeRequirements = getRequirements
end
task.inputs[2].quantity = 4
assert(clients.Resolve(task, exactRecipe) == nil, "stale recipe quantities cannot craft")
task.inputs[2].quantity = 8

do
    local original = assert(clients.Resolve(task, exactRecipe))
    schematic.quantityMax = 5
    local current = assert(clients.RevalidateCraft(task, original))
    assert(current.recipe == exactRecipe and current.maxYield == 5 and original.maxYield == 3
        and exactRecipe.yieldMax == 3 and task.yield == 2,
        "A verified native maximum can change while the accepted minimum and inputs remain exact")
    schematic.quantityMin = 1
    local invalid, blocker = clients.RevalidateCraft(task, original)
    assert(not invalid and blocker == FC.L.clients.staleYield, "A changed minimum still needs a new plan")
    schematic.quantityMin, schematic.quantityMax = 2, 3
end

do
    loadModule("CraftOutputModern")
    loadModule("CraftOutput")
    local originalTarget, originalProfessions = FC.target, Professions
    FC.target = "retail"
    local localCraft = true
    Professions = {InLocalCraftingMode = function() return localCraft end}
    recipeInfo.supportsCraftingStats, recipeInfo.supportsQualities = true, false
    schematic.recipeID, schematic.hasCraftingOperationInfo, schematic.quantityMax = recipeID, true, 2
    schematic.reagentSlotSchematics[1].required = true
    schematic.reagentSlotSchematics[2].required = false
    schematic.reagentSlotSchematics[3].required = false
    local reads, known = 0, true
    C_TradeSkillUI.GetCraftingOperationInfo = function(id, reagents, allocation, concentration)
        reads = reads + 1
        assert(id == recipeID and allocation == nil and concentration == false)
        assert(#reagents == 1 and reagents[1].dataSlotIndex == 12 and reagents[1].quantity == 2,
            "forecast uses the exact modified slot with no optional allocation, ordinary reagent or extra quantity")
        if not known then return end
        local itemID = reagents[1].reagent.itemID
        assert(itemID == 420 or itemID == 430)
        return {recipeID = id, isQualityCraft = false,
            bonusStats = {{bonusStatName = "Multicraft", ratingPct = itemID == 430 and 15 or 0}}}
    end

    local rows = task.reagentChoice.reagents
    local model = FC.CraftOutputModern
    local descriptor = {recipeID = recipeID, professionId = openProfession, outputKind = "item", outputItemID = outputID}
    assert(not model.Read(descriptor, {recipeInfo = recipeInfo, schematic = schematic}) and reads == 0,
        "a modified basic slot cannot be assumed empty even if required is false")
    local chosen = assert(model.ResolveChoice(descriptor, nil, nil, rows))
    assert(chosen.chance == 0.15 and chosen.outputMin == 2 and reads == 1,
        "live preview can read the planned reagent without reading the native form allocation")
    assert(not model.ResolveChoice(descriptor, recipeInfo, schematic, {rows[1], rows[2],
        {itemID = 440, quantity = 1, slotIndex = 3}}) and reads == 1,
        "an injected finishing allocation does not belong to this plan")
    assert(not model.ResolveChoice(descriptor, recipeInfo, schematic, {rows[1],
        {itemID = 430, quantity = 3, slotIndex = 2}}) and reads == 1,
        "partial or excessive quantities do not qualify")
    assert(not model.ResolveChoice(descriptor, recipeInfo, schematic, {rows[1],
        {itemID = 9999, quantity = 2, slotIndex = 2}}) and reads == 1,
        "an unrelated reagent never reaches the operation API")
    recipeInfo.supportsQualities = true
    assert(not model.ResolveChoice(descriptor, nil, nil, rows) and reads == 1,
        "quality-dependent recipes keep the separate native selection path")
    recipeInfo.supportsQualities, localCraft = false, false
    assert(not model.ResolveChoice(descriptor, nil, nil, rows) and reads == 1,
        "another profession session cannot forecast a local plan")
    localCraft = true

    local bonus = assert(clients.Resolve(task, exactRecipe))
    assert(bonus.outputProfile.chance == 0.15 and bonus.maxYield == 2 and bonus.uncappedYield and bonus.singleResult)
    local choice = task.reagentChoice
    task.reagentChoice, task.inputs[2].itemID = liveFacts.choices[1], 420
    local zero = assert(clients.Resolve(task, exactRecipe))
    assert(zero.outputProfile.chance == 0 and zero.maxYield == 2 and not zero.uncappedYield and not zero.singleResult,
        "zero observed for the other allocation is distinct from an unknown capability")
    known = false
    local unknown = assert(clients.RevalidateCraft(task, zero))
    assert(not unknown.outputProfile.bonusKnown and unknown.uncappedYield and unknown.singleResult,
        "an unavailable exact operation keeps execution attribution conservative")
    task.reagentChoice, task.inputs[2].itemID = choice, 430
    C_TradeSkillUI.GetCraftingOperationInfo = nil
    schematic.reagentSlotSchematics[1].required = nil
    schematic.reagentSlotSchematics[2].required = nil
    schematic.reagentSlotSchematics[3].required = nil
    schematic.recipeID, schematic.hasCraftingOperationInfo, schematic.quantityMax = nil, nil, 3
    recipeInfo.supportsCraftingStats, recipeInfo.supportsQualities = nil, nil
    FC.target, Professions = originalTarget, originalProfessions
    FC.CraftOutput, FC.CraftOutputModern = nil, nil
end

local live = assert(clients.Resolve(task, exactRecipe))
freeSlots = 0
local wantedLink = "|Hitem:621:1|h[Bolt]|h"
live.outputLink = wantedLink
locations = {
    {region = "bags", link = "|Hitem:621:2|h[Different Bolt]|h", count = 1},
    {region = "bank", link = wantedLink, count = 1},
}
local started, reason = clients.Craft(task, live, 4, record)
assert(not started and reason == FC.L.clients.noCapacity and clicks == 0 and submitted == nil,
    "specialty bags, reagent bags, keyring, bank and a different variant cannot supply output space")
do
    local inventory, container = Flux.Inventory, Flux.Container
    local find = inventory.Find
    local output = {itemID = outputID, stackCount = 2, hyperlink = wantedLink, isLocked = false}
    local spare = {itemID = 430, stackCount = 1, isLocked = false}
    local carried = {
        [0] = {output, {itemID = 410, stackCount = 1, isLocked = false}, spare},
        [1] = {{itemID = 430, stackCount = 1, isLocked = false}},
    }
    local genericReagent = {bag = 0, slot = 3, region = "bags"}
    local byItemID = {
        [outputID] = {{bag = 0, slot = 1, region = "bags", link = wantedLink}},
        [410] = {{bag = 0, slot = 2, region = "bags"}},
        [430] = {genericReagent, {bag = 1, slot = 1, region = "bags"}, genericReagent},
    }
    local totals = {[410] = 1, [430] = 2}
    inventory.Find = function(itemID, options)
        assert(options.bags and not options.bank)
        return byItemID[itemID]
    end
    inventory.GetLiveCount = function(itemID, options)
        assert(options.bags and not options.bank)
        return totals[itemID]
    end
    container.GetItemInfo = function(bag, slot) return carried[bag][slot] end
    local fitting, blocker, released = clients.GetCraftBagCapacity(task, live, 4, true)
    assert(fitting == 1 and not blocker and released == 2,
        "a compatible output stack fits the batch and only distinct generic slots can be freed")
    output.isLocked = true
    fitting, blocker = clients.GetCraftBagCapacity(task, live, 4, true)
    assert(not fitting and blocker == FC.L.clients.noCapacity, "locked output cannot supply space for a ready craft")
    output.isLocked, totals[430] = false, 3
    fitting, blocker, released = clients.GetCraftBagCapacity(task, live, 4, true)
    assert(fitting == 1 and not blocker and released == 1,
        "other carried stock can supply units without emptying the verified generic reagent slots")
    totals[430] = nil
    fitting, blocker, released = clients.GetCraftBagCapacity(task, live, 4, true)
    assert(fitting == 1 and not blocker and released == nil,
        "unknown input counts cannot establish that a fitting craft frees slots")
    totals[430], spare.stackCount = 2, 3
    fitting, blocker, released = clients.GetCraftBagCapacity(task, live, 4, true)
    assert(fitting == 1 and not blocker and released == nil,
        "a slot snapshot that contradicts the live total supplies no space estimate")
    inventory.Find, inventory.GetLiveCount, container.GetItemInfo = find, nil, nil
end
do
    local inventory, container = Flux.Inventory, Flux.Container
    local find, maxStack, originalBit = inventory.Find, C_Item.GetItemMaxStackSizeByID, bit
    local reagent = 410
    local carried = {
        {itemID = reagent, stackCount = 2, isLocked = false},
        {itemID = reagent, stackCount = 1, isLocked = false},
        {itemID = reagent, stackCount = 1, isLocked = false},
    }
    inventory.Find = function(itemID)
        if itemID == reagent then
            return {{bag = 0, slot = 1, region = "bags"}, {bag = 0, slot = 2, region = "bags"},
                {bag = 0, slot = 3, region = "bags"}}
        end
    end
    inventory.GetLiveCount = function(itemID) if itemID == reagent then return 4 end end
    container.GetItemInfo = function(_, slot) return carried[slot] end
    C_Item.GetItemMaxStackSizeByID = function() return 2 end
    local batchTask = {outputItemID = outputID, yield = 1, executions = 4,
        inputs = {{itemID = reagent, quantity = 4}}}
    local batchLive = {kind = "forever", maxYield = 1, outputLink = wantedLink}

    freeSlots = 1
    assert(clients.GetCraftBagCapacity(batchTask, batchLive, 4) == 4,
        "the first two crafts fit one stack and necessarily empty a carried reagent slot for the rest")
    local fitting, blocker, gain, initial = clients.GetCraftBagCapacity(batchTask, batchLive, 4, false, 2)
    assert(fitting == 4 and not blocker and gain == 1 and initial == 1
        and clients.GetGenericFreeSlots() == 1,
        "a fitting prefix can borrow initial room and finish with the missing restock slot restored")
    batchLive.maxYield = 2
    assert(clients.GetCraftBagCapacity(batchTask, batchLive, 4) == 1,
        "variable-yield output keeps the initial maximum-yield safety cap")
    batchLive.maxYield = 1
    carried[3].isLocked = true
    assert(clients.GetCraftBagCapacity(batchTask, batchLive, 4) == 2,
        "a locked reagent stack cannot establish that the next craft will have room")
    fitting, blocker = clients.GetCraftBagCapacity(batchTask, batchLive, 4, false, 2)
    assert(not fitting and blocker == FC.L.clients.noCapacity,
        "a fitting prefix that would consume the last reserved slot is unavailable")
    freeSlots = 0
    fitting, blocker = clients.GetCraftBagCapacity(batchTask, batchLive, 4)
    assert(not fitting and blocker == FC.L.clients.noCapacity,
        "reagents allocated to the first craft cannot supply initial output room")

    bit = {band = function(bagFamily, itemFamily)
        return bagFamily == itemFamily and bagFamily or 0
    end}
    local family, class, craftingReagent = 32, 7, false
    C_Item.GetItemFamily = function() return family end
    C_Item.GetItemInfo = function() return unpack({[12] = class, [17] = craftingReagent}, 1, 17) end
    assert(clients.GetCraftBagCapacity(batchTask, batchLive, 30) == 24,
        "only the verified compatible specialty bag supplies initial output room")
    freeSlots = 1
    fitting, blocker, gain = clients.GetCraftBagCapacity(batchTask, batchLive, 30, false, 2)
    assert(fitting == 24 and not blocker and gain == 0,
        "matching specialty output space can be used while preserving the general restock slot")
    freeSlots = 2
    fitting, blocker, gain = clients.GetCraftBagCapacity(batchTask, batchLive, 4, false, 2)
    assert(fitting == 4 and not blocker and gain == 2,
        "at the reserve, an already fitting batch can still advertise freed general slots")
    freeSlots = 0
    class = 1
    fitting, blocker = clients.GetCraftBagCapacity(batchTask, batchLive, 4)
    assert(not fitting and blocker == FC.L.clients.noCapacity,
        "a crafted bag's contents family is not its placement family")
    family, class, craftingReagent = 8, 7, true
    assert(clients.GetCraftBagCapacity(batchTask, batchLive, 30) == 12,
        "an eligible crafting reagent can use the dedicated reagent bag")

    local containers = inventory.Containers
    local getCarriedBagIDs, getNumFreeSlots = containers.GetCarriedBagIDs, container.GetNumFreeSlots
    local bagEnumerations, slotReads, itemReads = 0, {}, {}
    containers.GetCarriedBagIDs = function()
        bagEnumerations = bagEnumerations + 1
        return getCarriedBagIDs()
    end
    container.GetNumFreeSlots = function(bagID)
        slotReads[bagID] = (slotReads[bagID] or 0) + 1
        return getNumFreeSlots(bagID)
    end
    inventory.Find = function() end
    inventory.GetLiveCount = function() return 0 end
    C_Item.GetItemFamily = function() return 32 end
    C_Item.GetItemInfo = function(itemID)
        itemReads[itemID] = (itemReads[itemID] or 0) + 1
        return unpack({[12] = itemID == outputID and 1 or 7, [17] = itemID == reagent}, 1, 17)
    end
    freeSlots = 3
    local snapshot, supported = clients.GetCraftAcquisitionSnapshot({[outputID] = {}, [reagent] = {}, [3371] = {}})
    assert(supported and snapshot.freeSlots == 3 and snapshot.specialtySlots[1] == 12
        and snapshot.specialtySlots[2] == 12 and snapshot.specialtySlots[5] == 6)
    assert(#snapshot.items[outputID].specialty == 0
        and table.concat(snapshot.items[reagent].specialty, ",") == "1,5"
        and table.concat(snapshot.items[3371].specialty, ",") == "1",
        "snapshot placement distinguishes crafted bags, reagents and specialty bags with unknown family")
    assert(bagEnumerations == 1 and slotReads[0] == 1 and slotReads[1] == 1 and slotReads[2] == 1
        and slotReads[5] == 1 and not slotReads[-1]
        and itemReads[outputID] == 1 and itemReads[reagent] == 1 and itemReads[3371] == 1,
        "one acquisition snapshot reads carried bag capacity and item metadata once each")
    containers.GetCarriedBagIDs, container.GetNumFreeSlots = getCarriedBagIDs, getNumFreeSlots

    inventory.Find, inventory.GetLiveCount, container.GetItemInfo = find, nil, nil
    C_Item.GetItemMaxStackSizeByID, C_Item.GetItemFamily, C_Item.GetItemInfo = maxStack, nil, nil
    bit = originalBit
end
do
    local oil = 6370
    local inventory, container = Flux.Inventory, Flux.Container
    local find, slotInfo = inventory.Find, container.GetItemInfo
    local maxStack, getInfo = C_Item.GetItemMaxStackSizeByID, C_Item.GetItemInfo
    local slot = {itemID = oil, stackCount = 1, isLocked = false,
        hyperlink = "|Hitem:6370::::::::18:62::::::::|h[Blackmouth Oil]|h"}
    local recipeLink = "|Hitem:6370::::::::60:::::::::|h[Blackmouth Oil]|h"
    local task = {outputItemID = oil, yield = 1}
    local live = {kind = "forever", maxYield = 1, outputLink = recipeLink}
    inventory.Find = function(itemID)
        assert(itemID == oil)
        return {{bag = 0, slot = 1, region = "bags", count = 1}}
    end
    container.GetItemInfo = function() return slot end
    C_Item.GetItemMaxStackSizeByID = function() return 20 end
    C_Item.GetItemInfo = function() return "Blackmouth Oil", recipeLink end
    freeSlots = 2
    local fitting, blocker, gain = clients.GetCraftBagCapacity(task, live, 20, false, 2)
    assert(fitting == 19 and not blocker and gain == 0,
        "the live Blackmouth Oil stack supplies room while both generic slots stay reserved")
    live.outputLink = nil
    assert(clients.GetCraftBagCapacity(task, live, 20, false, 2) == 19,
        "an ordinary output with an uncached recipe link can use the canonical item link")
    live.outputVariantKey = "quality:2"
    fitting, blocker = clients.GetCraftBagCapacity(task, live, 20, false, 2)
    assert(not fitting and blocker == FC.L.clients.noCapacity,
        "an explicitly selected output variant needs its own output link")
    live.outputLink, live.outputVariantKey = recipeLink, nil
    slot.hyperlink = "|Hitem:6370::::::1::18:62::::::::|h[Blackmouth Oil]|h"
    fitting, blocker = clients.GetCraftBagCapacity(task, live, 20, false, 2)
    assert(not fitting and blocker == FC.L.clients.noCapacity,
        "an actual suffix difference still cannot supply room for an ordinary output")
    local previewLink = "|cnIQ1:|Hitem:6370::::::::50:1482:::1:3524::::::|h[Blackmouth Oil]|h|r"
    local carriedLink = "|cnIQ1:|Hitem:6370::::::::50:1482:::::::::|h[Blackmouth Oil]|h|r"
    live.outputLink, slot.hyperlink, slot.stackCount = previewLink, carriedLink, 4
    assert(clients.GetCraftBagCapacity(task, live, 200, false, 1) == 36,
        "the recipe preview marker cannot hide the space in a real partial oil stack")
    live.outputLink = previewLink:gsub("3524", "9466")
    assert(clients.GetCraftBagCapacity(task, live, 200, false, 1) == 20,
        "a different bonus on the recipe link still requires an exact match")
    live.outputLink = previewLink

    local vials, fish = 3371, 6358
    local locationsByItem, records = {}, {}
    local function addStack(itemID, count, link)
        local location = {bag = 0, slot = #records + 1, region = "bags"}
        records[location.slot] = {itemID = itemID, stackCount = count, hyperlink = link, isLocked = false}
        local found = locationsByItem[itemID] or {}
        found[#found + 1], locationsByItem[itemID] = location, found
    end
    for _ = 1, 3 do addStack(oil, 20, carriedLink) end
    addStack(oil, 4, carriedLink)
    for _ = 1, 10 do addStack(vials, 20) end
    for _ = 1, 20 do addStack(fish, 20) end
    local liveCount = inventory.GetLiveCount
    inventory.Find = function(itemID) return locationsByItem[itemID] end
    inventory.GetLiveCount = function(itemID) return itemID == vials and 200 or itemID == fish and 400 end
    container.GetItemInfo = function(_, slotIndex) return records[slotIndex] end
    local pending = {outputItemID = oil, yield = 1, executions = 252,
        inputs = {{itemID = vials, quantity = 252}, {itemID = fish, quantity = 504}}}
    assert(clients.GetCraftBagCapacity(pending, live, 252, false, 1) == 200,
        "the settled vial and fish stacks can supply all 200 oils while preserving restock room")
    records[locationsByItem[vials][1].slot].isLocked = true
    records[locationsByItem[fish][1].slot].isLocked = true
    assert(clients.GetCraftBagCapacity(pending, live, 252, false, 1) == 36,
        "incomplete live views only use output space and guaranteed releases")

    inventory.Find, inventory.GetLiveCount, container.GetItemInfo = find, liveCount, slotInfo
    C_Item.GetItemMaxStackSizeByID, C_Item.GetItemInfo = maxStack, getInfo
end
do
    local oil, kelp, vial, potion = 6370, 3820, 3372, 5634
    local inventory, container = Flux.Inventory, Flux.Container
    local find, getLiveCount, getItemInfo = inventory.Find, inventory.GetLiveCount, container.GetItemInfo
    local getCarriedBagIDs, getFree = inventory.Containers.GetCarriedBagIDs, container.GetNumFreeSlots
    local maxStack, adapter = C_Item.GetItemMaxStackSizeByID, FC.InventoryAdapter
    local generic, bagGeneration, sourceGeneration = 3, 1, 1
    local records = {[0] = {}, [5] = {}}
    local function put(bag, slot, itemID, count)
        records[bag][slot] = count > 0 and {itemID = itemID, stackCount = count, isLocked = false} or nil
    end
    put(0, 1, kelp, 5)
    for slot = 2, 11 do put(0, slot, kelp, 20) end
    put(0, 12, oil, 16)
    for slot = 1, 11 do put(5, slot, oil, 20) end
    put(5, 12, vial, 20)
    inventory.Find = function(itemID)
        local found = {}
        for bag, slots in pairs(records) do
            for slot, info in pairs(slots) do
                if info.itemID == itemID then found[#found + 1] = {bag = bag, slot = slot, region = "bags"} end
            end
        end
        return found
    end
    inventory.GetLiveCount = function(itemID)
        local total = 0
        for _, loc in ipairs(inventory.Find(itemID)) do total = total + records[loc.bag][loc.slot].stackCount end
        return total
    end
    inventory.Containers.GetCarriedBagIDs = function() return {0, 5} end
    container.GetNumFreeSlots = function(bag) return bag == 0 and generic or 0, 0 end
    container.GetItemInfo = function(bag, slot) return records[bag][slot] end
    C_Item.GetItemMaxStackSizeByID = function(itemID) return itemID == potion and 5 or 20 end
    FC.InventoryAdapter = {GetStatus = function()
        return {source = "fixture", reliable = true, bagGeneration = bagGeneration, sourceGeneration = sourceGeneration}
    end}
    local queued = {recipeId = 6624, executions = 205, remainingExecutions = 205, outputItemID = potion, yield = 1,
        inputs = {{itemID = oil, quantity = 410}, {itemID = kelp, quantity = 205}, {itemID = vial, quantity = 205}}}
    local profile = {kind = "forever", maxYield = 1, outputLink = "item:5634"}
    assert(clients.GetCraftBagCapacity(queued, profile, 20) == 15)
    local capture = assert(clients.CaptureCraftStackOrder(queued, profile, 15))
    assert(clients.ConfirmCraftStackOrder(queued, capture, 15) == "pending"
        and not clients.GetObservedCraftStackOrder(queued), "an early craft result cannot establish an unchanged bag view")
    put(0, 1, kelp, 0)
    put(0, 2, kelp, 10)
    put(0, 12, oil, 0)
    put(5, 1, oil, 6)
    put(5, 12, vial, 5)
    generic = 2
    clients.ConfirmCraftStackOrder(queued, capture, 15)
    bagGeneration = 2
    local order = assert(clients.GetObservedCraftStackOrder(queued))
    assert(order[oil] and order[kelp] and not order[vial])
    put(5, 12, vial, 20)
    bagGeneration = 3
    assert(clients.GetCraftBagCapacity(queued, profile, 20) == 15,
        "the first ten potions empty the observed general kelp stack and allow five more in the same batch")
    local fitting, reason, gain = clients.GetCraftBagCapacity(queued, profile, 10, true)
    assert(fitting == 10 and not reason and gain == -1,
        "the emptied specialty oil stack cannot hold potions or count toward general free slots")
    records[0][2].isLocked = true
    assert(clients.GetCraftBagCapacity(queued, profile, 20) == 10,
        "an incomplete bag view cannot promise a release from the next stack")
    records[0][2].isLocked = false
    local contradiction = assert(clients.CaptureCraftStackOrder(queued, profile, 10))
    put(0, 3, kelp, 10)
    put(5, 1, oil, 0)
    put(5, 2, oil, 6)
    put(5, 12, vial, 10)
    bagGeneration = 4
    clients.ConfirmCraftStackOrder(queued, contradiction, 10)
    assert(not order[kelp] and order[oil] and clients.GetCraftBagCapacity(queued, profile, 20) == 10,
        "a confirmed contradictory drain restores conservative output sizing")
    sourceGeneration = 2
    assert(not clients.GetObservedCraftStackOrder(queued), "inventory provider handoff discards prior observations")

    local oldChar, oldBuild = FC.state.char, FC.state.clientBuild
    FC.state.char, FC.state.clientBuild = {}, "71139"
    queued.recipeId, queued.recipeRevision = 6625, "test-revision"
    put(0, 2, kelp, 15)
    put(0, 3, kelp, 20)
    put(5, 2, oil, 16)
    put(5, 12, vial, 5)
    generic = 1
    local short = assert(clients.CaptureCraftStackOrder(queued, profile, 5))
    put(0, 2, kelp, 10)
    put(5, 2, oil, 6)
    put(5, 12, vial, 0)
    bagGeneration, generic = 5, 2
    clients.ConfirmCraftStackOrder(queued, short, 5)
    local head = assert(clients.GetObservedCraftStackOrder(queued))[kelp]
    assert(type(head) == "table" and head.bag == 0 and head.slot == 2 and head.quantity == 10,
        "five casts that used part of the earliest kelp stack establish that stack alone")
    put(5, 12, vial, 20)
    bagGeneration = 6
    assert(clients.GetCraftBagCapacity(queued, profile, 20) == 15,
        "ten potions can empty the witnessed kelp stack and leave room for five more")
    put(0, 2, kelp, 11)
    assert(clients.GetCraftBagCapacity(queued, profile, 20) == 10,
        "a changed stack cannot supply the previously witnessed depletion threshold")
    put(0, 2, kelp, 10)
    sourceGeneration = 3
    assert(clients.GetObservedCraftStackOrder(queued)[kelp] == head
        and FC.state.char.craftStackOrder.recipes[queued.recipeId].items[kelp] == head,
        "confirmed stack evidence is saved against the exact recipe, build and inventory source")
    FC.state.clientBuild = "71140"
    assert(not clients.GetObservedCraftStackOrder(queued), "a different client build needs a new bag observation")
    FC.state.clientBuild = "71139"
    local emptied = assert(clients.CaptureCraftStackOrder(queued, profile, 10))
    put(0, 2, kelp, 0)
    put(5, 2, oil, 0)
    put(5, 3, oil, 6)
    put(5, 12, vial, 10)
    bagGeneration = 7
    clients.ConfirmCraftStackOrder(queued, emptied, 10)
    assert(not clients.GetObservedCraftStackOrder(queued)[kelp],
        "emptying exactly the observed stack gives no evidence about the stack the game will choose next")
    FC.state.char, FC.state.clientBuild = oldChar, oldBuild

    records[0], records[5], generic = {}, {}, 2
    put(0, 2, oil, 20)
    put(0, 3, oil, 20)
    put(0, 4, oil, 6)
    for slot = 1, 8 do put(5, slot, kelp, 20) end
    put(5, 9, vial, 20)
    for slot = 10, 14 do put(5, slot, oil, 20) end
    local casts = 160
    local nextOrder = {recipeId = 6626, professionId = openProfession, outputKind = "item", outputItemID = potion,
        executions = casts, remainingExecutions = casts, yield = 1, inputs = {
            {itemID = oil, quantity = 2 * casts}, {itemID = kelp, quantity = casts}, {itemID = vial, quantity = casts},
        }}
    local originalOrder = clients.GetObservedCraftStackOrder
    clients.GetObservedCraftStackOrder = function(task)
        if task == nextOrder then return {[oil] = true} end
        return originalOrder(task)
    end
    assert(clients.GetCraftBagCapacity(nextOrder, profile, 20) == 15,
        "the planner can project the oil release in a later stage")
    assert(clients.GetCraftBagCapacity(nextOrder, profile, 20, nil, nil, true) == 10,
        "Pending cannot advertise the third potion stack until a normal slot is actually available")

    local api, revalidate = C_TradeSkillUI, clients.RevalidateCraft
    local getRecipeInfo, getCraftableCount, craftRecipe = api.GetRecipeInfo, api.GetCraftableCount, api.CraftRecipe
    local native = {recipeID = nextOrder.recipeId, learned = true, canCreateMultiple = true}
    profile.info, profile.recipeID = native, nextOrder.recipeId
    profile.choice = {{itemID = oil, slotIndex = 1, quantity = 2}, {itemID = kelp, slotIndex = 2, quantity = 1},
        {itemID = vial, slotIndex = 3, quantity = 1}}
    local slots = {}
    for index, line in ipairs(profile.choice) do
        slots[index] = {slotIndex = index, reagentType = Enum.CraftingReagentType.Basic,
            dataSlotType = Enum.TradeskillSlotDataType.Reagent, quantityRequired = line.quantity,
            reagents = {{itemID = line.itemID}}}
    end
    profile.schematic = {recipeType = Enum.TradeskillRecipeType.Item, reagentSlotSchematics = slots}
    api.GetRecipeInfo = function() return native end
    api.GetCraftableCount = function() return 20 end
    clients.RevalidateCraft = function() return profile end
    local submissions, expected = 0, 10
    api.CraftRecipe = function(id, quantity)
        assert(id == nextOrder.recipeId and quantity == expected)
        submissions = submissions + 1
    end
    local function acceptBatch(batch)
        assert(batch == expected, "the recorded batch matches currently available output room")
        return true
    end
    local started, _, phase = clients.DispatchQueuedCraft(nextOrder, profile, 20, acceptBatch)
    assert(started and phase == 10 and submissions == 1)
    put(0, 2, oil, 0)
    put(5, 15, oil, 20)
    generic, expected = 3, 15
    assert(clients.GetCraftBagCapacity(nextOrder, profile, 20, nil, nil, true) == 15)
    started, _, phase = clients.DispatchQueuedCraft(nextOrder, profile, 15, acceptBatch)
    assert(started and phase == 15 and submissions == 2,
        "after a confirmed move opens the third slot, one native request submits all fifteen crafts")
    clients.GetObservedCraftStackOrder = originalOrder

    local function fillMixedBags()
        records[0], records[5], generic = {}, {}, 5
        put(0, 2, oil, 20)
        put(0, 3, oil, 20)
        put(5, 1, oil, 20)
        put(5, 2, oil, 20)
        for slot = 3, 5 do put(5, slot, kelp, slot == 5 and 15 or 20) end
        for slot = 6, 8 do put(5, slot, vial, slot == 8 and 15 or 20) end
        bagGeneration = bagGeneration + 1
    end
    local function consumeFinalInputs(count)
        for index = 0, 2 do
            local left = math.max(0, count - index * 20)
            put(5, 3 + index, kelp, math.max(0, (index == 2 and 15 or 20) - left))
            put(5, 6 + index, vial, math.max(0, (index == 2 and 15 or 20) - left))
        end
        bagGeneration = bagGeneration + 1
    end
    FC.state.char, FC.state.clientBuild = {}, "71139"
    fillMixedBags()
    assert(clients.GetCraftBagCapacity(nextOrder, profile, 40, nil, nil, true) == 25,
        "untested mixed inventory starts with five normal potion stacks")
    local witnessed = assert(clients.CaptureCraftStackOrder(nextOrder, profile, 25))
    put(0, 3, oil, 0)
    consumeFinalInputs(10)
    clients.ObserveCraftStackPrefix(witnessed, 10)
    put(0, 2, oil, 0)
    consumeFinalInputs(20)
    clients.ObserveCraftStackPrefix(witnessed, 20)
    put(5, 1, oil, 10)
    consumeFinalInputs(25)
    clients.ConfirmCraftStackOrder(nextOrder, witnessed, 25)
    fillMixedBags()
    sourceGeneration = sourceGeneration + 1
    assert(clients.GetConfirmedCraftStackPrefix(nextOrder)[oil] == 2
        and FC.state.char.craftStackOrder.recipes[nextOrder.recipeId].normalPrefix[oil] == 2
        and clients.GetObservedCraftStackOrder(nextOrder)[oil] == true
        and clients.GetCraftBagCapacity(nextOrder, profile, 40, nil, nil, true) == 35,
        "two observed normal releases grow the batch from 25 to 35 independent of their order")
    expected = 35
    api.GetCraftableCount = function() return 40 end
    started, _, phase = clients.DispatchQueuedCraft(nextOrder, profile, expected, acceptBatch)
    assert(started and phase == expected and submissions == 3,
        "the expanded preview submits the same 35 casts to the native API in one request")

    local switchedBags = assert(clients.CaptureCraftStackOrder(nextOrder, profile, 35))
    put(5, 1, oil, 0)
    consumeFinalInputs(10)
    clients.ConfirmCraftStackOrder(nextOrder, switchedBags, 10)
    fillMixedBags()
    assert(not clients.GetConfirmedCraftStackPrefix(nextOrder)
        and clients.GetCraftBagCapacity(nextOrder, profile, 40, nil, nil, true) == 25,
        "specialty consumption before any normal release clears the lifted native cap")
    FC.state.char, FC.state.clientBuild = oldChar, oldBuild

    api.GetRecipeInfo, api.GetCraftableCount, api.CraftRecipe = getRecipeInfo, getCraftableCount, craftRecipe
    clients.RevalidateCraft = revalidate

    inventory.Find, inventory.GetLiveCount, container.GetItemInfo = find, getLiveCount, getItemInfo
    inventory.Containers.GetCarriedBagIDs, container.GetNumFreeSlots = getCarriedBagIDs, getFree
    C_Item.GetItemMaxStackSizeByID, FC.InventoryAdapter = maxStack, adapter
end
locations = {}
freeSlots = 2
allocations[3] = {dataSlotIndex = 13, reagent = {itemID = 440}, quantity = 1}
local dispatch, permitted, mismatch
local function observe(count, blocker) submitted, mismatch = count, blocker; return count ~= nil end
started, reason, dispatch, permitted = clients.Craft(task, live, 4, observe)
assert(started and not reason and dispatch == "native_click" and permitted == 3 and clicks == 0
    and not selected and spinner == 0 and not submitted and not allocations[1] and not allocations[2],
    "preparation reports the bag-limited batch without changing the native form or invoking Create")
selected = recipeInfo
C_TradeSkillUI.GetRemainingRecasts = function() return 2 end
local recasts, nativeTransaction = clients.ReadNativeCraftRecasts(recipeID)
assert(recasts == 2 and nativeTransaction == transaction and not clients.ReadNativeCraftRecasts(recipeID + 1),
    "read the client repeat count only on the same native recipe transaction")
transaction:OverwriteAllocation(1, {itemID = 410}, 1)
transaction:OverwriteAllocation(2, {itemID = 430}, 2)
assert(not clients.PrepareNativeCraftBatch(recipeID, 3) and spinner == 0,
    "preparation preserves the user's input when the reagent allocations disagree")
createNatively(recipeID, 3)
assert(clicks == 1 and not submitted and mismatch == FC.L.clients.staleReagents and allocations[3],
    "the observer ignores a native craft with an unexpected optional reagent")
allocations[3] = nil
assert(clients.Craft(task, live, 4, observe))
createNatively(recipeID, 4)
assert(clicks == 2 and not submitted and mismatch == FC.L.clients.changedAmount,
    "only a batch within the queue's material and output limit can be correlated")
assert(clients.Craft(task, live, 4, observe))
createNatively(recipeID + 1, 3)
assert(clicks == 3 and not submitted and mismatch == FC.L.clients.sessionChanged,
    "an unrelated native Create cannot use the armed recipe")
local entries = 0
assert(clients.Craft(task, live, 4, observe, function()
    assert(nativePress and clicks == 3, "native entry is observable before submission")
    entries = entries + 1
end))
page:SetOverrideCastBarActive(false)
assert(entries == 0, "the native cast-bar reset cannot open a craft observation")
spinner = 1
assert(clients.PrepareNativeCraftBatch(recipeID, 3) == 3 and spinner == 3 and clicks == 3,
    "the default single craft is replaced with the verified native batch")
spinner, nativeCap = 30, 2
assert(clients.PrepareNativeCraftBatch(recipeID, 3) == 2 and spinner == 2 and clicks == 3,
    "the live native count caps a previously larger input without starting a craft")
spinner, nativeCap = 0, 30
createNatively(recipeID, 3)
assert(clicks == 4 and submitted == 3 and not mismatch and spinner == 0 and entries == 1,
    "the exact native recipe, selected inputs and limited amount are observed after the player click")

freeSlots = 0
locations = {{region = "bags", link = wantedLink, count = 2}}
submitted = nil
started, reason, dispatch, permitted = clients.Craft(task, live, 4, observe)
assert(started and permitted == 1 and clicks == 4 and not submitted,
    "a matching carried stack supplies only its remaining capacity")
clients.CancelNativeCraft()
createNatively(recipeID, 1)
assert(clicks == 5 and not submitted, "cancelling the handoff leaves the native Create independent")
freeSlots, locations = 2, {}

do
    local first, second = schematic.reagentSlotSchematics[1], schematic.reagentSlotSchematics[2]
    local firstDataIndex, secondDataIndex, secondDataType = first.dataSlotIndex, second.dataSlotIndex, second.dataSlotType
    first.dataSlotIndex, second.dataSlotIndex, second.dataSlotType = 0, 0, Enum.TradeskillSlotDataType.Reagent
    transaction:OverwriteAllocation(1, {itemID = 410}, 1)
    transaction:OverwriteAllocation(2, {itemID = 430}, 2)
    local function allocation(itemID, quantity)
        return {GetReagent = function() return {itemID = itemID} end, GetQuantity = function() return quantity end}
    end
    local liveSlots = {{allocation(410, 1)}, {allocation(430, 2)}, {}}
    transaction.EnumerateAllocations = function(_, slot)
        return ipairs(assert(liveSlots[slot]))
    end
    local craftInfo, reagentInfo = transaction.CreateCraftingReagentInfoTbl, transaction.CreateReagentInfoTbl
    transaction.CreateCraftingReagentInfoTbl = function() return {} end
    transaction.CreateReagentInfoTbl = function() return {allocations[1], allocations[2]} end
    assert(clients.Craft(task, live, 4, observe))
    assert(clients.PrepareNativeCraftBatch(recipeID, 3) == 3 and spinner == 3 and clicks == 5,
        "ordinary native reagent slots with the same serialized index still prefill their exact batch")
    liveSlots[1], liveSlots[2] = liveSlots[2], liveSlots[1]
    assert(not clients.PrepareNativeCraftBatch(recipeID, 3),
        "the accepted reagent totals cannot substitute for the exact assignment by native slot")
    liveSlots[1], liveSlots[2] = liveSlots[2], {allocation(430, 1)}
    assert(not clients.PrepareNativeCraftBatch(recipeID, 3), "a short native allocation cannot authorize the batch")
    liveSlots[2], liveSlots[3] = {allocation(430, 1), allocation(420, 1)}, {}
    assert(not clients.PrepareNativeCraftBatch(recipeID, 3), "a second reagent variant cannot fill the same accepted slot")
    liveSlots[2], liveSlots[3] = {allocation(430, 2)}, {allocation(440, 1)}
    assert(not clients.PrepareNativeCraftBatch(recipeID, 3), "an extra optional allocation blocks the native handoff")
    liveSlots[3] = {}
    for _, method in ipairs({"IsRecraft", "IsApplyingConcentration", "GetEnchantAllocation"}) do
        transaction[method] = function() return true end
        assert(not clients.PrepareNativeCraftBatch(recipeID, 3), "unsupported native modes remain blocked")
        transaction[method] = nil
    end
    clients.CancelNativeCraft()
    transaction.EnumerateAllocations = nil
    transaction.CreateCraftingReagentInfoTbl, transaction.CreateReagentInfoTbl = craftInfo, reagentInfo
    first.dataSlotIndex, second.dataSlotIndex, second.dataSlotType = firstDataIndex, secondDataIndex, secondDataType
end

do
    local slots = schematic.reagentSlotSchematics
    local api = C_TradeSkillUI
    local attempts, requested, available, response = 0, nil, 2, nil
    local function accept(batch)
        requested = batch
        return true
    end
    api.GetCraftableCount = function(id)
        assert(id == recipeID)
        return available
    end
    api.CraftRecipe = function(id, count, reagents, level, orderID, concentration)
        assert(nativePress and requested == count and id == recipeID)
        assert(type(reagents) == "table" and not next(reagents) and level == 0
            and orderID == nil and concentration == false)
        attempts = attempts + 1
        return response
    end
    assert(not clients.CanDispatchQueuedCraft(live), "modified or optional reagent slots keep their native handoff")
    schematic.reagentSlotSchematics = {slots[1]}
    local directTask = {
        recipeId = recipeID, professionId = openProfession, outputItemID = outputID,
        outputKind = "item", executions = 4, yield = 2, inputs = {{itemID = 410, quantity = 4}},
    }
    local direct = assert(clients.Resolve(directTask, exactRecipe))
    assert(clients.CanDispatchQueuedCraft(direct), "one exact ordinary basic slot qualifies for a direct Process press")
    local function press(callback)
        nativePress = true
        local ok, blocker, phase = clients.DispatchQueuedCraft(directTask, direct, 4, callback or accept)
        nativePress = false
        return ok, blocker, phase
    end

    local ok, blocker, phase = press()
    assert(ok and not blocker and phase == 2 and attempts == 1 and clicks == 5,
        "the native available count caps one direct call after the queue records the exact amount")
    ok, blocker, phase = press(function() return false end)
    assert(not ok and blocker == FC.L.clients.queueIntent and phase == "not_submitted" and attempts == 1)
    ok, blocker, phase = press(function(count)
        available = count - 1
        return accept(count)
    end)
    assert(not ok and blocker == FC.L.clients.nothingAvailable and phase == "not_submitted" and attempts == 1)
    available = 4
    ok, blocker, phase = press(function(count)
        openProfession = 197
        return accept(count)
    end)
    assert(not ok and blocker == FC.L.clients.sessionChanged and phase == "not_submitted" and attempts == 1)
    openProfession = 171
    ok, blocker, phase = press(function(count)
        schematic.quantityMax = 5
        return accept(count)
    end)
    assert(not ok and blocker == FC.L.clients.staleYield and phase == "not_submitted" and attempts == 1,
        "A cap change after recording Forever dispatch intent aborts that attempt before the native action")
    schematic.quantityMax = 3
    local exactReagents = slots[1].reagents
    ok, blocker, phase = press(function(count)
        slots[1].reagents = {{itemID = 411}}
        return accept(count)
    end)
    assert(not ok and blocker == FC.L.clients.staleReagents and phase == "not_submitted" and attempts == 1,
        "A different live reagent stops the exact planned Forever craft before submission")
    slots[1].reagents = exactReagents
    response = false
    ok, blocker, phase = press()
    assert(not ok and blocker == FC.L.clients.noSubmission and phase == "attempted" and requested == 3
        and attempts == 2 and clicks == 5, "a native refusal makes one attempt without a follow-up Create press")
    recipeInfo.nextRecipeID = recipeID + 1
    assert(not clients.CanDispatchQueuedCraft(direct), "direct Process never guesses a recipe rank")
    recipeInfo.nextRecipeID = nil
    FC.target = "classic"
    assert(not clients.CanDispatchQueuedCraft(direct), "Classic retains its existing process adapter")
    FC.target = "forever"
    api.GetCraftableCount, api.CraftRecipe = nil, nil
    schematic.reagentSlotSchematics = slots
end

schematic.reagentSlotSchematics, allocations = {}, {}
assert(FC.Catalog.ReadModernRecipe(recipeID, openProfession).blocker,
    "an empty schematic without client confirmation is still loading")
C_TradeSkillUI.HasNoReagentCost = function(id) return id == recipeID end
local freeTask = {recipeId = recipeID, professionId = openProfession, outputItemID = outputID,
    outputKind = "item", executions = 3, yield = 2, inputs = {}}
local freeCraft = assert(clients.Resolve(freeTask, exactRecipe))

spinner = 0
page.CreateMultipleInputBox.SetValue = function() error("single Create rewrote the hidden quantity") end
started, reason, dispatch, permitted = clients.Craft(freeTask, freeCraft, 3, record)
assert(started and not reason and dispatch == "native_click" and permitted == 1 and clicks == 5,
    "the no-cost recipe prepares one exact execution without clicking native Create")
assert(clients.PrepareNativeCraftBatch(recipeID, permitted) == 1 and spinner == 0)
createNatively(recipeID, 0)
assert(submitted == 1 and clicks == 6 and spinner == 0,
    "a client-confirmed no-cost recipe uses native single Create even though its batch count is zero")

-- An accepted exact rank may be superseded after the recipe was resolved.
local higherID = recipeID + 1
local higher = {recipeID = higherID, previousRecipeID = recipeID, learned = true}
recipeInfo.nextRecipeID = higherID
Professions = {
    GetHighestLearnedRecipe = function(info) return info == recipeInfo and higher or info end,
    GetRecipeRank = function(info) return info == higher and 2 or 1 end,
}
local selectionAttempts = 0
page.SelectRecipe = function(_, info)
    selectionAttempts = selectionAttempts + 1
    selected = Professions.GetHighestLearnedRecipe(info) or info
end
local unavailable, unavailableReason = clients.Resolve(freeTask, exactRecipe)
assert(not unavailable and unavailableReason == FC.L.clients.supersededRank,
    "an exact accepted lower rank cannot resolve to the higher recipe")
submitted, selected = nil, nil
started, reason = clients.Craft(freeTask, freeCraft, 1, record)
assert(not started and reason == FC.L.clients.supersededRank and selectionAttempts == 0
    and not selected and not submitted and clicks == 6,
    "newly learned rank blocks a stale prepared craft before native selection or intent")

FC.target = "era"
local bookName, bookSlot = "Schneiderei", 7
local legacyProfessionID = 3904
_G.C_TradeSkillUI = nil
_G.GetNumSpellTabs = function() return 1 end
_G.GetSpellTabInfo = function() return "Allgemein", nil, bookSlot - 1, 1 end
_G.GetSpellBookItemName = function(slot) assert(slot == bookSlot); return bookName end
_G.GetSpellBookItemInfo = function(slot) assert(slot == bookSlot); return "SPELL", legacyProfessionID end
_G.GetTradeSkillLine = function() return bookName, 115, 150 end
local castSlot
_G.CastSpell = function(slot) castSlot = slot end
local native, chosen = 0, 2
_G.TradeSkillFrame = {IsShown = shown}
_G.TradeSkillCreateButton = {
    IsEnabled = shown,
    Click = function()
        assert(TradeSkillFrame.selectedSkill == chosen and submitted == native)
        clicks = clicks + 1
    end,
}
_G.TradeSkillInputBox = {
    SetNumber = function(_, n) native = n end,
    GetNumber = function() return native end,
}
_G.TradeSkillFrame_SetSelection = function(row) TradeSkillFrame.selectedSkill = row end
_G.GetTradeSkillSelectionIndex = function() return TradeSkillFrame.selectedSkill end
_G.GetTradeSkillInfo = function(i) if i == chosen then return "Synthetic Bolt", "optimal", 2 end end
_G.GetNumTradeSkills = function() return 2 end
_G.GetTradeSkillItemLink = function() return "|Hitem:621|h[Bolt]|h" end
_G.GetTradeSkillNumMade = function() return 2, 2 end
_G.GetTradeSkillNumReagents = function() return 1 end
_G.GetTradeSkillReagentInfo = function() return "Synthetic Cloth", nil, 2 end
_G.GetTradeSkillReagentItemLink = function() return "|Hitem:410|h[Cloth]|h" end
_G.GetTradeSkillRecipeLink = function() return "|Henchant:8101|h[Synthetic Bolt]|h" end
assert(clients.CurrentProfessionID() == legacyProfessionID, "classic uses a stable spell in the observed profession")
bookSlot = bookSlot + 2
assert(clients.SwitchProfession(legacyProfessionID) and castSlot == bookSlot, "switch re-resolves moved spell book slots")
local legacy = {id = "legacy:spell:8101", professionName = bookName, professionId = legacyProfessionID,
    outputKind = "item", yield = 2, yieldMax = 2, completeness = "complete", learned = true,
    legacy = true, legacySpellID = 8101, legacyFingerprint = "621:2:2:410x2",
    reagents = {{itemID = 410, quantity = 2}}}
local legacyTask = {recipeId = legacy.id, professionId = legacyProfessionID, outputItemID = 621,
    outputKind = "item", executions = 4, yield = 2, inputs = {{itemID = 410, quantity = 8}}}
local legacyLive = assert(clients.Resolve(legacyTask, legacy))
assert(legacyLive.index == 2, "classic maps exact identity to latest visible row")
local nearLoom = false
GetTradeSkillTools = function(index)
    assert(index == chosen, "station checks must follow the observed recipe row")
    return "Spinning Wheel", nearLoom
end
local tools, knownIndex = FC.Catalog.ReadLiveRequirements(legacy)
assert(knownIndex == 2 and tools[1].met == false and tools[1].name == "Spinning Wheel")
chosen = 1
nearLoom = true
tools, knownIndex = FC.Catalog.ReadLiveRequirements(legacy, knownIndex)
assert(knownIndex == 1 and tools[1].met == true)
do
    local oldAPI, available = C_TradeSkillUI, false
    local oldConstraints = legacy.constraints
    legacy.constraints = {requirements = {{name = "Spinning Wheel", met = true}}}
    nearLoom = 1
    tools = FC.Catalog.ReadLiveRequirements(legacy, knownIndex)
    assert(tools[1].met == nil and tools[1].proximityUnchecked and clients.Resolve(legacyTask, legacy),
        "legacy numeric one alone does not confirm proximity")
    C_TradeSkillUI = {GetRecipeRequirements = function(id)
        assert(id == legacy.legacySpellID)
        return {{name = "Spinning Wheel", met = available, type = 0}}
    end}
    tools = FC.Catalog.ReadLiveRequirements(legacy, knownIndex)
    local blocked, requirement = clients.Resolve(legacyTask, legacy)
    assert(tools[1].met == false and tools[1].kind == 0 and not tools[1].proximityUnchecked and not blocked
        and requirement == FC.L.clients.requires:format("Spinning Wheel"),
        "an explicit native missing station result overrides the static legacy marker")
    available = true
    tools = FC.Catalog.ReadLiveRequirements(legacy, knownIndex)
    assert(tools[1].met == true and not tools[1].proximityUnchecked and clients.Resolve(legacyTask, legacy),
        "a confirmed native available result turns the same station green")
    C_TradeSkillUI = oldAPI
    GetTradeSkillTools = nil
    blocked, requirement = clients.Resolve(legacyTask, legacy)
    assert(not blocked and requirement == FC.L.clients.requirementUnavailable,
        "live craft resolution cannot use a cached green station after the provider disappears")
    legacy.constraints = oldConstraints
end
do
    local oldBook, oldProfession = bookName, legacyProfessionID
    local oldInfo, oldLink, oldTools = GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools
    local oldItemAPI, oldItemInfo, oldItemCount = C_Item, GetItemInfo, GetItemCount
    local oldEquipment = GetInventoryItemID
    bookName, legacyProfessionID = "Alchemie", 2259
    local recipe = {}
    for key, value in pairs(legacy) do recipe[key] = value end
    recipe.id, recipe.legacySpellID, recipe.name = "legacy:spell:8108", 8108, "Fixture Mixed Alchemy Tools"
    recipe.professionName, recipe.professionId = bookName, legacyProfessionID
    GetTradeSkillInfo = function(index) if index == chosen then return recipe.name, "optimal", 2 end end
    GetTradeSkillRecipeLink = function() return "|Henchant:8108|h[Fixture Mixed Alchemy Tools]|h" end

    local itemID, localized, english = 9149, "Stein der Weisen", "Philosopher's Stone"
    local stoneName, collision, labName = localized, "Stein der Weisen's Hammer", "Alchemy Lab"
    local itemName, bags, equipped, countShared, reads = localized, 1, nil, false, 0
    local function count(id, includeBank, includeUses, includeReagents, includeAccount)
        countShared = countShared or includeBank or includeUses or includeReagents or includeAccount or false
        if id == itemID then reads = reads + 1; return bags end
        return bags ~= nil and 0 or nil
    end
    GetItemInfo = function(id) if id == itemID then return itemName end end
    C_Item = {GetItemCount = count, GetItemNameByID = GetItemInfo}
    GetItemCount = count
    GetInventoryItemID = function(unit, slot) if unit == "player" and slot == 13 then return equipped end end
    local stoneFlag, labFlag, omitLabFlag, omitStoneFlag = 1, 1, false, false
    GetTradeSkillTools = function(index)
        assert(index == chosen, "tool availability must be isolated to the exact Alchemy row")
        if omitStoneFlag then return labName, labFlag, collision, 1, stoneName end
        if omitLabFlag then return stoneName, stoneFlag, collision, 1, labName end
        return stoneName, stoneFlag, collision, 1, labName, labFlag
    end
    local function requirementStates()
        local requirements, index = FC.Catalog.ReadLiveRequirements(recipe, chosen)
        assert(index == chosen and requirements, "the tool fixture resolved the exact open Alchemy recipe")
        local byName = {}
        for _, requirement in ipairs(requirements) do byName[requirement.name] = requirement end
        return byName, FC.CraftRequirementText(requirements)
    end
    local states, message = requirementStates()
    assert(states[localized].met == true and states[labName].met == nil and states[collision].met == nil
        and reads > 0 and not countShared and message == FC.L.clients.requirementMet:format(localized)
            .. "  " .. FC.L.clients.requirementUnknown:format(collision .. ", " .. labName),
        "carried inventory confirms the exact localized portable tool and cannot confirm the station or a name collision")
    do
        local apiEquipped = true
        C_Item.IsEquippedItem = function(id)
            assert(id == itemID, "equipment is checked by the exact localized tool ID")
            return apiEquipped
        end
        bags = 0
        states = requirementStates()
        assert(states[localized].met == true and states[labName].met == nil and states[collision].met == nil,
            "the exact equipped-item API confirms only the tool when bags are empty")
        apiEquipped = 1
        states = requirementStates()
        assert(states[localized].met == nil, "an untyped equipment result does not prove presence or absence")

        local previousSecretCheck, restricted, checked = issecretvalue, {}, false
        apiEquipped = restricted
        issecretvalue = function(value)
            if value == restricted then
                checked = true
                return true
            end
            return previousSecretCheck and previousSecretCheck(value) or false
        end
        states = requirementStates()
        issecretvalue = previousSecretCheck
        assert(checked and states[localized].met == nil, "a restricted equipment result leaves the tool unconfirmed")
        C_Item.IsEquippedItem = nil
    end
    bags, equipped = 0, itemID
    states = requirementStates()
    assert(states[localized].met == true and states[labName].met == nil,
        "the legacy equipment slot still confirms the tool when the exact API is unavailable")
    omitStoneFlag = true
    states = requirementStates()
    assert(states[localized].met == true and states[labName].met == nil,
        "verified carried inventory resolves the portable tool even when the native flag is omitted")
    omitStoneFlag, stoneFlag = false, "pending"
    states = requirementStates()
    assert(states[localized].met == true and states[labName].met == nil,
        "an unreadable tool flag cannot erase independent positive carried evidence")
    stoneFlag, equipped = 1, nil
    states = requirementStates()
    assert(states[localized].met == nil, "absence of one representative cannot prove the whole tool category is missing")
    equipped = itemID

    omitLabFlag = true
    states = requirementStates()
    assert(states[labName].met == nil and states[localized].met == true,
        "a missing trailing station slot cannot establish a negative witness")
    omitLabFlag, labFlag = false, 1
    states = requirementStates()
    assert(states[labName].met == nil, "the station stays unconfirmed after its trailing flag was omitted")
    labFlag = nil
    states = requirementStates()
    assert(states[labName].met == false and states[localized].met == true,
        "an explicit nil availability slot establishes the exact station's negative state independently of the tool")
    labFlag = 1
    states = requirementStates()
    assert(states[labName].met == true and states[localized].met == true and states[collision].met == nil,
        "the previously witnessed station can turn green without calibrating another named requirement")

    labFlag, stoneFlag = true, false
    states, message = requirementStates()
    assert(states[labName].met == true and states[localized].met == false
        and message == FC.L.clients.requires:format(localized) .. "  " .. FC.L.clients.requirementMet:format(labName)
            .. "  " .. FC.L.clients.requirementUnknown:format(collision),
        "an explicit native missing tool takes precedence over equipped inventory")
    labFlag, stoneFlag, bags, equipped = 0, true, nil, nil
    states, message = requirementStates()
    assert(states[labName].met == false and states[localized].met == true
        and message == FC.L.clients.requires:format(labName) .. "  " .. FC.L.clients.requirementMet:format(localized)
            .. "  " .. FC.L.clients.requirementUnknown:format(collision),
        "an explicit native portable confirmation survives an unreadable inventory while the station remains red")

    stoneName, stoneFlag, itemName, bags = english, 1, nil, 1
    states = requirementStates()
    assert(states[english].met == true and states[collision].met == nil and not countShared,
        "the exact English fallback still identifies a carried tool while item metadata is unavailable")
    local oldLinked, ownedReads = IsTradeSkillLinked, reads
    IsTradeSkillLinked = function() return true end
    labFlag = 1
    local linked = assert(FC.Catalog.ReadLinkedRequirements(chosen))
    assert(linked[1].name == english and linked[1].met == nil and linked[3].name == labName and linked[3].met == nil
        and reads == ownedReads, "a linked book cannot inherit the owned bag confirmation or exact station witness")
    IsTradeSkillLinked = oldLinked
    GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools = oldInfo, oldLink, oldTools
    C_Item, GetItemInfo, GetItemCount, GetInventoryItemID = oldItemAPI, oldItemInfo, oldItemCount, oldEquipment
    bookName, legacyProfessionID = oldBook, oldProfession
end
do
    local oldTarget, oldAlchemy = FC.target, FC.CraftOutputLegacy
    local oldBuild, oldSecret = FC.state.clientBuild, issecretvalue
    local oldInfo, oldLink, oldTools = GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools
    local oldItemAPI, oldEquipment, oldLocale = C_Item, GetInventoryItemID, GetLocale
    local oldBook, oldProfession = bookName, legacyProfessionID
    local oldOutput, oldYield = GetTradeSkillItemLink, GetTradeSkillNumMade
    local oldReagentInfo, oldReagentLink = GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    loadModule("CraftOutputLegacy")

    local recipe = {legacy = true, outputKind = "item", learned = true, completeness = "complete"}
    local spellID, carried, equipped, banked, unreadable
    local requirements, unpackTools = {}, table.unpack or unpack
    local bankRead = false
    C_Item = {
        GetItemCount = function(id, bank, uses, reagentBank, accountBank)
            if bank or uses or reagentBank or accountBank then bankRead = true end
            if unreadable and id == 9149 then return unreadable end
            return (id == carried or bank and id == banked) and 1 or 0
        end,
        IsEquippedItem = function(id) return id == equipped end,
    }
    GetInventoryItemID = nil
    GetLocale = function() return "enUS" end
    GetTradeSkillInfo = function(index) if index == chosen then return recipe.name, "optimal", 2 end end
    GetTradeSkillRecipeLink = function() return "|Henchant:" .. spellID .. "|h[Fixture Tool Recipe]|h" end
    GetTradeSkillTools = function(index)
        assert(index == chosen, "tool substitutions require the exact native row")
        return unpackTools(requirements)
    end
    local function prepare(target, profession, opener, id, label, output, reagent, quantity)
        bookName, legacyProfessionID, spellID = profession, opener, id
        recipe.name, recipe.professionName, recipe.professionId = label, profession, opener
        recipe.id, recipe.legacySpellID = "legacy:spell:" .. id, id
        recipe.outputItemID, recipe.legacyFingerprint = output, ("%d:1:1:%dx%d"):format(output, reagent, quantity)
        GetTradeSkillItemLink = function() return "|Hitem:" .. output .. "|h[Fixture Tool Output]|h" end
        GetTradeSkillNumMade = function() return 1, 1 end
        GetTradeSkillReagentInfo = function() return "Fixture Tool Reagent", nil, quantity end
        GetTradeSkillReagentItemLink = function() return "|Hitem:" .. reagent .. "|h[Fixture Tool Reagent]|h" end
        FC.target = target
    end
    local function readTools(...)
        requirements = {...}
        local found, index = FC.Catalog.ReadLiveRequirements(recipe, chosen)
        assert(found and index == chosen, "the current native tool tuple was read")
        for field = 1, #requirements, 2 do
            assert(found[(field + 1) / 2].name == requirements[field], "live names precede remembered requirements")
        end
        return found
    end

    prepare("anniversary", "Enchanting", 7411, 7428, "Fixture Enchant", 621, 410, 2)
    carried = 22463
    assert(readTools("Runed Copper Rod", 1)[1].met == true, "TBC accepts a higher rod for a lower named rod")
    assert(readTools("Runed Copper Rod", false)[1].met == false, "an explicitly missing native rod wins")
    carried = 6218
    assert(readTools("Runed Eternium Rod", 1)[1].met == nil, "TBC cannot reverse the rod hierarchy")
    carried, banked = nil, 22463
    assert(readTools("Runed Copper Rod", 1)[1].met == nil, "a higher rod stored in the bank cannot confirm the tool")
    carried, FC.target = 22463, "era"
    assert(readTools("Runed Copper Rod", 1)[1].met == nil, "Era does not borrow TBC rod substitution evidence")

    prepare("classic", "Enchanting", 7411, 7428, "Fixture Enchant", 621, 410, 2)
    banked = nil
    for _, rod in ipairs({6339, 11130, 11145, 16207, 22461, 22462, 22463, 44452, 52723}) do
        carried = rod
        assert(readTools("Runed Copper Rod", 1)[1].met == true,
            "the exact Mists Copper Rod requirement recognizes verified substitute " .. rod)
    end
    assert(readTools("Runed Copper Rod", false)[1].met == false,
        "an explicitly missing Mists rod wins over a carried Elementium Rod")
    carried = 22461
    assert(readTools("Runed Eternium Rod", 1)[1].met == nil, "the Mists Copper Rod mapping cannot reverse rod ranks")
    carried, banked = nil, 52723
    assert(readTools("Runed Copper Rod", 1)[1].met == nil, "a banked Elementium Rod leaves Mists availability unconfirmed")
    carried, FC.target = 52723, "anniversary"
    assert(readTools("Runed Copper Rod", 1)[1].met == nil, "TBC cannot borrow the Mists Elementium Rod substitute")

    prepare("classic", "Engineering", 4036, 3918, "Rough Blasting Powder", 4357, 2835, 1)
    carried, banked = 40772, nil
    local engineering = readTools("Blacksmith Hammer", 1, "Arclight Spanner", 1, "Gyromatic Micro-Adjustor", 1,
        "Mining Pick", 1, "Skinning Knife", 1)
    assert(engineering[1].met == true and engineering[2].met == true and engineering[3].met == true
        and engineering[4].met == nil and engineering[5].met == nil,
        "the Mists Army Knife confirms only its supported crafting tools")
    FC.target = "anniversary"
    assert(readTools("Arclight Spanner", 1)[1].met == nil, "TBC cannot borrow the Mists combination tool")

    prepare("classic", "Alchemy", 105206, 114780, "Transmute: Living Steel", 72104, 72095, 6)
    carried = 13503
    local alchemy = readTools("Philosopher's Stone", 1, "Alchemy Lab", 1)
    assert(alchemy[1].met == true and alchemy[2].met == nil, "Mists Alchemist's Stone confirms only the transmute tool")
    carried, equipped = nil, 75274
    assert(readTools("Philosopher's Stone", 1)[1].met == true, "an equipped Mists variant confirms the transmute tool")
    assert(readTools("Philosopher's Stone", false)[1].met == false,
        "an explicitly missing native stone wins over an equipped equivalent")
    FC.CraftOutputLegacy = nil
    assert(readTools("Philosopher's Stone", 1)[1].met == nil, "the tool remains unconfirmed without a spell classification")
    loadModule("CraftOutputLegacy")
    prepare("classic", "Alchemy", 105206, 2330, "Transmute: Living Steel", 72104, 72095, 6)
    assert(readTools("Philosopher's Stone", 1)[1].met == nil and not bankRead,
        "a matching recipe name or output cannot establish the exact transmutation spell or read shared stock")

    local hammer, spanner, jeweler, wheel = "Blacksmith Hammer", "Arclight Spanner", "Jeweler's Kit", "Spinning Wheel"
    FC.state.clientBuild = "70576"
    prepare("era", "Engineering", 4036, 3926, "Copper Modulator", 4363, 2840, 1)
    carried, equipped, banked = 6219, nil, 5956
    local engineeringTools = readTools(hammer, 1, spanner, 1, wheel, 1)
    assert(engineeringTools[1].met == false and engineeringTools[2].met == true and engineeringTools[3].met == nil,
        "Era checks both exact tools independently without assigning their status to a workstation")
    carried, banked = nil, nil
    GetInventoryItemID = function(unit, slot) assert(unit == "player"); return slot == 16 and 5956 or nil end
    local previousEquipmentRead = C_Item.IsEquippedItem
    C_Item.IsEquippedItem = nil
    engineeringTools = readTools(hammer, 1, spanner, 1)
    assert(engineeringTools[1].met == true and engineeringTools[2].met == false,
        "the Classic equipment slots can confirm a held hammer independently of the missing spanner")
    C_Item.IsEquippedItem, GetInventoryItemID = previousEquipmentRead, nil

    FC.state.clientBuild = "70577"
    local recipeLinkForTool = GetTradeSkillRecipeLink
    prepare("anniversary", "Jewelcrafting", 25229, 25278, "Bronze Setting", 20817, 2841, 2)
    recipe.legacySpellID, GetTradeSkillRecipeLink = nil, nil
    recipe.id = "legacy:fp:25229:20817:1:1:2841x2"
    local jewelry = readTools()
    assert(jewelry[1].name == jeweler and jewelry[1].met == false,
        "Anniversary recognizes a direct tool even when a verified linkless recipe omits the native tool tuple")
    carried = 20815
    assert(readTools()[1].met == true, "moving the exact Jeweler's Kit into the bags confirms the omitted tool")
    carried = nil
    prepare("anniversary", "Jewelcrafting", 25229, 25278, "Bronze Setting", 20817, 2841, 3)
    recipe.legacySpellID, recipe.id = nil, "legacy:fp:25229:20817:1:1:2841x3"
    assert(readTools(jeweler, 1)[1].met == nil, "a shared output with a different reagent count does not identify a spell")
    GetTradeSkillRecipeLink = recipeLinkForTool

    FC.state.clientBuild = "70631"
    prepare("classic", "Engineering", 4036, 3928, "Mechanical Squirrel Box", 4401, 2840, 1)
    carried = 40772
    engineeringTools = readTools(hammer, 1, spanner, 1)
    assert(engineeringTools[1].met and engineeringTools[2].met, "the documented Mists Army Knife can satisfy both tools")
    carried = 41125
    engineeringTools = readTools(hammer, 1, spanner, 1)
    assert(engineeringTools[1].met == nil and engineeringTools[2].met == nil,
        "a possible substitute known only from the Mists category mask is insufficient to confirm presence")
    carried = nil
    engineeringTools = readTools(hammer, 1, spanner, 1)
    assert(engineeringTools[1].met == false and engineeringTools[2].met == false,
        "absence of every direct item and possible substitute confirms both tools are missing")

    do
        local readLink, readRequirements = GetTradeSkillRecipeLink, GetTradeSkillTools
        FC.state.clientBuild = "70576"
        prepare("era", "Tailoring", 3908, 18560, "Mooncloth", 14342, 14256, 2)
        local station = readTools()
        assert(#station == 1 and station[1].name == "Moonwell" and station[1].met == nil
            and station[1].proximityUnchecked and station[1].stationID == 883 and station[1].stationSpellID == 18560,
            "an omitted station appears without claiming it is in range")
        station = readTools("Moonwell", false)
        assert(#station == 1 and station[1].met == false and station[1].stationID == 883,
            "the exact data marks the existing station without overriding a red native result or adding a duplicate")
        station = readTools("Moonwell", true)
        assert(#station == 1 and station[1].met == true and station[1].stationID == 883,
            "the same named native prerequisite can turn green on a fresh positive result")
        recipe.legacySpellID, GetTradeSkillRecipeLink, GetTradeSkillTools = nil, nil, nil
        recipe.id = "legacy:fp:3908:14342:1:1:14256x2"
        station = assert(FC.Catalog.ReadLiveRequirements(recipe, chosen))
        assert(#station == 1 and station[1].met == nil and station[1].stationSpellID == 18560,
            "the verified linkless live row supplies the requirement and its cast identity even without the native getter")
        GetTradeSkillRecipeLink, GetTradeSkillTools = readLink, readRequirements
    end

    local stone, lab = "Philosopher's Stone", "Alchemy Lab"
    FC.state.clientBuild = "70576"
    prepare("era", "Alchemy", 11611, 1213546, "Flask of Ancient Knowledge", 233964, 8925, 1)
    carried, equipped, banked = nil, nil, 9149
    local flask = readTools(stone, 1, lab, 1)
    assert(flask[1].met == false and flask[2].met == nil and not bankRead,
        "Era's exact bag-only stone turns red with a banked stone while the lab keeps its independent status")
    assert(FC.CraftRequirementText(flask) == FC.L.clients.requires:format(stone)
        .. "  " .. FC.L.clients.requirementUnknown:format(lab))
    carried = 9149
    flask = readTools(stone, 1, lab, false)
    assert(flask[1].met == true and flask[2].met == false,
        "putting the stone in the bags turns it green while an independently missing lab remains red")
    carried, unreadable = nil, "restricted inventory fixture"
    issecretvalue = function(value) return value == unreadable or oldSecret and oldSecret(value) or false end
    assert(readTools(stone, 1, lab, 1)[1].met == nil, "a restricted carried count cannot mark an exact item missing")
    unreadable, issecretvalue = nil, oldSecret
    local recipeLink = GetTradeSkillRecipeLink
    recipe.legacySpellID, GetTradeSkillRecipeLink = nil, nil
    recipe.id = "legacy:fp:11611:233964:1:1:8925x1"
    assert(readTools(stone, 1, lab, 1)[1].met == false,
        "a linkless owned row can use the uniquely matched flask output on the pinned Era build")
    do
        local oldNative, oldLinked = C_TradeSkillUI, IsTradeSkillLinked
        local oldCount, oldInfo, oldLink = GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
        local oldSkillLine = recipe.professionSkillLineID
        local reagents, vialCount = {8925, 13512, 16203, 234011}, 1
        recipe.professionSkillLineID = 171
        GetTradeSkillNumReagents = function() return #reagents end
        GetTradeSkillReagentInfo = function(_, slot) return "Fixture Flask Reagent", nil, slot == 1 and vialCount or 1 end
        GetTradeSkillReagentItemLink = function(_, slot) return "|Hitem:" .. reagents[slot] .. "|h[Fixture Flask Reagent]|h" end
        local function setFlaskSignature()
            recipe.legacyFingerprint = ("233964:1:1:8925x%d:13512x1:16203x1:234011x1"):format(vialCount)
            recipe.id = "legacy:fp:11611:" .. recipe.legacyFingerprint
        end
        setFlaskSignature()
        local met, reads = true, 0
        C_TradeSkillUI = {GetRecipeRequirements = function(id)
            assert(id == 1213546, "lookup uses only the exact spell of the linkless owned Flask")
            reads = reads + 1
            return {{name = lab, met = met}}
        end}

        carried = 9149
        flask = readTools(stone, 1, lab, 1)
        assert(reads == 1 and #flask == 2 and flask[1].met == true and flask[2].met == true
            and flask[2].stationSpellID == 1213546 and flask[2].stationID == 663,
            "an exact optional native positive confirms the linkless station independently of the carried stone")
        met = false
        flask = readTools(stone, 1, lab, 1)
        assert(reads == 2 and #flask == 2 and flask[1].met == true and flask[2].met == false,
            "a fresh native negative replaces the same linkless station status")
        met, carried = true, nil
        flask = readTools(stone, 1, lab, 1)
        assert(reads == 3 and flask[1].met == false and flask[2].met == true and not bankRead,
            "a verified live station can be available while the bag-only stone is missing")

        local oldYield, oldMax, oldReagents, oldConstraints = recipe.yield, recipe.yieldMax, recipe.reagents, recipe.constraints
        recipe.yield, recipe.yieldMax, recipe.reagents = 1, 1, {}
        for _, item in ipairs(reagents) do recipe.reagents[#recipe.reagents + 1] = {itemID = item, quantity = 1} end
        recipe.constraints = {requirementsMet = false, requirements = {{name = lab, met = false}}}
        local task = {recipeId = recipe.id, professionId = recipe.professionId, outputItemID = recipe.outputItemID,
            outputKind = "item", executions = 1, yield = 1, inputs = recipe.reagents}
        carried, requirements = 9149, {stone, 1, lab, false}
        local available = assert(clients.Resolve(task, recipe))
        assert(available.index == chosen and reads > 3,
            "readiness uses the exact fresh positive even when the ordinary unqualified sample said the lab was missing")
        met, requirements = false, {stone, 1, lab, true}
        local unavailable, reason = clients.Resolve(task, recipe)
        assert(not unavailable and reason == FC.L.clients.requires:format(lab),
            "a fresh exact negative blocks readiness despite a positive first sample")
        recipe.yield, recipe.yieldMax, recipe.reagents, recipe.constraints = oldYield, oldMax, oldReagents, oldConstraints
        local verifiedReads = reads

        IsTradeSkillLinked = function() return true end
        requirements = {stone, 1, lab, false}
        assert(not FC.Catalog.ReadLiveRequirements(recipe, chosen) and reads == verifiedReads)
        local linked = assert(FC.Catalog.ReadLinkedRequirements(chosen))
        assert(linked[1].met == nil and linked[2].met == false and not linked[2].stationID and reads == verifiedReads,
            "linked requirements keep their own native flags without querying the owned spell or inspecting bags")
        IsTradeSkillLinked = oldLinked

        vialCount = 2
        setFlaskSignature()
        flask = readTools(stone, 1, lab, 1)
        assert(reads == verifiedReads and not flask[2].stationID and flask[2].met == nil,
            "a different exact native reagent signature cannot borrow the same output's station lookup")
        C_TradeSkillUI = oldNative
        GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink = oldCount, oldInfo, oldLink
        recipe.professionSkillLineID = oldSkillLine
        recipe.legacyFingerprint = "233964:1:1:8925x1"
        recipe.id = "legacy:fp:11611:233964:1:1:8925x1"
        carried = nil
    end
    FC.state.clientBuild = "70575"
    assert(readTools(stone, 1, lab, 1)[1].met == nil, "unverified builds cannot infer absence from the Era snapshot")
    FC.state.clientBuild = "70576"
    GetTradeSkillRecipeLink = recipeLink
    prepare("era", "Alchemy", 11611, 1213547, "Other Fixture Alchemy Spell", 233964, 8925, 1)
    assert(readTools(stone, 1, lab, 1)[1].met == nil,
        "a different native spell does not borrow the linkless output mapping")

    FC.state.clientBuild = "70577"
    prepare("anniversary", "Alchemy", 11611, 28566, "Fixture Anniversary Transmute", 21884, 22457, 1)
    equipped, banked = nil, 35749
    assert(readTools(stone, 1, lab, 1)[1].met == false and not bankRead,
        "Anniversary reports the stone missing when all category items are out of the bags and equipment")
    equipped = 35749
    flask = readTools(stone, 1, lab, 1)
    assert(flask[1].met == true and flask[2].met == nil,
        "Anniversary recognizes the equipped substitute and leaves the lab independent")

    FC.state.clientBuild = "70631"
    prepare("classic", "Alchemy", 105206, 114780, "Transmute: Living Steel", 72104, 72095, 6)
    carried, equipped, banked = 68776, nil, nil
    assert(readTools(stone, 1, lab, false)[1].met == true, "Mists recognizes a carried category substitute")
    carried = nil
    assert(readTools(stone, 1, lab, false)[1].met == false, "Mists reports missing with no accepted stone")
    local readEquipped = C_Item.IsEquippedItem
    C_Item.IsEquippedItem = function(id) if id ~= 75274 then return readEquipped(id) end end
    assert(readTools(stone, 1, lab, false)[1].met == nil, "missing equipment evidence cannot establish category absence")
    C_Item.IsEquippedItem = readEquipped

    do
        FC.state.clientBuild = "70576"
        prepare("era", "Alchemy", 11611, 1213546, "Flask of Ancient Knowledge", 233964, 8925, 1)
        recipe.characterKey, recipe.build = FC.state.characterKey, FC.state.build
        recipe.yield, recipe.yieldMax, recipe.reagents = 1, 1, {{itemID = 8925, quantity = 1}}
        requirements = {stone, 1, lab, 1}
        carried, banked = nil, 9149
        local task = {recipeId = recipe.id, professionId = recipe.professionId, outputItemID = recipe.outputItemID,
            outputKind = "item", executions = 1, yield = 1, inputs = {{itemID = 8925, quantity = 1}}}
        local warning = FC.L.clients.requires:format(stone)
        local current, reason = clients.Resolve(task, recipe)
        assert(not current and reason == warning, "ordinary runtime readiness blocks the exact missing carried tool")

        local oldButton, oldRevalidate = TradeSkillCreateButton.Click, clients.RevalidateCraft
        local entries = 0
        TradeSkillCreateButton.Click = function()
            assert(TradeSkillFrame.selectedSkill == chosen and TradeSkillInputBox:GetNumber() == 1)
            entries = entries + 1
        end
        carried = 9149
        current = assert(clients.Resolve(task, recipe))
        clients.RevalidateCraft = function(candidate, live)
            local verified, problem = oldRevalidate(candidate, live)
            carried = nil
            return verified, problem
        end
        local ok, problem, dispatch = clients.Craft(task, current, 1, record)
        clients.RevalidateCraft = oldRevalidate
        assert(not ok and problem == warning and dispatch == "not_submitted" and entries == 0,
            "the final native press rechecks the verified tool even after successful execution revalidation")

        carried = 9149
        current = assert(clients.Resolve(task, recipe))
        assert(clients.Craft(task, current, 1, record) and entries == 1,
            "putting the tool back allows the same exact craft while the static station flag stays unconfirmed")

        requirements = {lab, 1}
        recipe.constraints = {requirements = {{name = stone}}}
        assert(clients.Resolve(task, recipe), "fresh exact carried proof resolves the remembered tool after the native tuple omits it")
        requirements = {stone, false, lab, 1}
        current, reason = clients.Resolve(task, recipe)
        assert(not current and reason == warning, "an explicit native rejection remains authoritative with a carried tool")
        requirements = {lab, 1}

        local oldOutput, oldGet = FC.CraftOutput, FC.Catalog.Get
        FC.CraftOutput = {IsVariableRecipe = function(candidate) return candidate == recipe end}
        FC.Catalog.Get = function(id) if id == recipe.id then return recipe end end
        carried = nil
        local ready
        ready, reason = clients.ClassicVariableCraftReady(recipe, chosen)
        assert(not ready and reason == warning and not clients.CraftClassicVariable(recipe.id, 1) and entries == 1,
            "the supported native variable action also blocks missing tools before Blizzard Create")
        carried = 9149
        assert(clients.ClassicVariableCraftReady(recipe, chosen)
            and clients.CraftClassicVariable(recipe.id, 1) and entries == 2,
            "the restored tool allows one native variable craft without an automatic retry")
        FC.CraftOutput, FC.Catalog.Get = oldOutput, oldGet
        TradeSkillCreateButton.Click = oldButton
    end

    FC.target, FC.CraftOutputLegacy = oldTarget, oldAlchemy
    FC.state.clientBuild, issecretvalue = oldBuild, oldSecret
    bookName, legacyProfessionID = oldBook, oldProfession
    GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools = oldInfo, oldLink, oldTools
    C_Item, GetInventoryItemID, GetLocale = oldItemAPI, oldEquipment, oldLocale
    GetTradeSkillItemLink, GetTradeSkillNumMade = oldOutput, oldYield
    GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink = oldReagentInfo, oldReagentLink
end
do
    local oldInfo, oldLink, oldTools = GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools
    local function exactRecipe(spellID, name)
        local recipe, task = {}, {}
        for key, value in pairs(legacy) do recipe[key] = value end
        for key, value in pairs(legacyTask) do task[key] = value end
        recipe.id, recipe.legacySpellID, recipe.name = "legacy:spell:" .. spellID, spellID, name
        task.recipeId = recipe.id
        return {recipe = recipe, task = task}
    end
    local first = exactRecipe(8201, "First Fixture Bolt")
    local other = exactRecipe(8202, "Second Fixture Bolt")
    local rows, samples = {first, other}, {false}
    GetTradeSkillInfo = function(index) return rows[index].recipe.name, "optimal", 2 end
    GetTradeSkillRecipeLink = function(index) return "|Henchant:" .. rows[index].recipe.legacySpellID .. "|h[Bolt]|h" end
    GetTradeSkillTools = function(index)
        if samples[index] ~= nil then return "Spinning Wheel", samples[index] end
    end

    assert(not first.recipe.constraints and not other.recipe.constraints, "neither recipe has a stored workstation")
    local live, seenIndex = FC.Catalog.ReadLiveRequirements(first.recipe)
    assert(seenIndex == 1 and live[1].name == "Spinning Wheel" and live[1].met == false)
    local allowed, reason = clients.Resolve(first.task, first.recipe)
    assert(not allowed and reason == FC.L.clients.requires:format("Spinning Wheel"),
        "live watcher evidence distinguishes a definitely missing station")

    samples[1] = "pending"
    live = FC.Catalog.ReadLiveRequirements(first.recipe, seenIndex)
    assert(live[1].name == "Spinning Wheel" and live[1].met == nil)
    allowed, reason = clients.Resolve(first.task, first.recipe)
    assert(not allowed and reason == FC.L.clients.requirementUnavailable,
        "a named but unverified station blocks the exact recipe without claiming it is absent")
    samples[1] = nil
    allowed, reason = clients.Resolve(first.task, first.recipe)
    assert(not allowed and reason == FC.L.clients.requirementUnavailable,
        "an omitted tuple cannot let a craft through after its station was observed only by the live watcher")

    assert(clients.Resolve(other.task, other.recipe).index == 2,
        "a different recipe with an empty sample never inherits the first recipe's known station")
    samples[2] = true
    live = FC.Catalog.ReadLiveRequirements(other.recipe)
    assert(live[1].name == "Spinning Wheel" and live[1].met == true and clients.Resolve(other.task, other.recipe).index == 2,
        "the shared provider can still confirm the same label on the other exact recipe")
    allowed, reason = clients.Resolve(first.task, first.recipe)
    assert(not allowed and reason == FC.L.clients.requirementUnavailable,
        "another recipe's verified green tuple cannot unblock the original recipe")

    samples[1] = true
    assert(clients.Resolve(first.task, first.recipe).index == 1,
        "a new exact sample for the first recipe restores its own craft eligibility")

    local moveRows = true
    GetTradeSkillTools = function(index)
        if moveRows then
            assert(index == 1)
            rows[1], rows[2] = rows[2], rows[1]
            moveRows = false
            return "Spinning Wheel", 0, "New Fixture Tool", false
        end
        return "Spinning Wheel", 1
    end
    live, seenIndex = FC.Catalog.ReadLiveRequirements(first.recipe, 1)
    assert(not live and not seenIndex and rows[2] == first,
        "a getter that replaces the verified row cannot return the other recipe's tools or the stale index")
    live, seenIndex = FC.Catalog.ReadLiveRequirements(first.recipe, 1)
    assert(seenIndex == 2 and #live == 1 and live[1].name == "Spinning Wheel"
        and live[1].met == nil and live[1].proximityUnchecked and clients.Resolve(first.task, first.recipe).index == 2,
        "the rejected zero and new tool name cannot calibrate or block the original recipe after it moves")
    GetTradeSkillInfo, GetTradeSkillRecipeLink, GetTradeSkillTools = oldInfo, oldLink, oldTools
end
GetTradeSkillTools = nil
assert(not clients.Craft(legacyTask, legacyLive, 4, record) and clicks == 6,
    "classic row changed between resolving and clicking")
GetTradeSkillTools = function(index)
    assert(index == chosen)
    return "Spinning Wheel", true
end
legacyLive = assert(clients.Resolve(legacyTask, legacy))
started, reason, dispatch = clients.Craft(legacyTask, legacyLive, 4, function(count)
    record(count)
    TradeSkillFrame.selectedSkill = 2
    return true
end)
assert(not started and reason == FC.L.clients.classicSelection and dispatch == "not_submitted" and clicks == 6,
    "a different Classic selection after recording intent must abort before Create")
assert(clients.Craft(legacyTask, legacyLive, 4, record) and native == 2 and clicks == 7,
    "classic issues native exact recipe and caps at reported availability")
legacy.name, legacy.legacySpellID, GetTradeSkillRecipeLink = "Synthetic Bolt", nil, nil
legacyLive = assert(clients.Resolve(legacyTask, legacy))
assert(clients.Craft(legacyTask, legacyLive, 4, record) and native == 2 and clicks == 8,
    "an unlinked but uniquely verified recipe can issue the same native craft")
do
    local oldCreateFrame, oldError, oldTemplate = CreateFrame, GetGameMessageInfo, SPELL_FAILED_REQUIRES_SPELL_FOCUS
    local oldClick, oldTools, oldEmit = TradeSkillCreateButton.Click, GetTradeSkillTools, FC.Emit
    local oldTimer, oldRecipeLink, oldSpell = C_Timer, GetTradeSkillRecipeLink, legacy.legacySpellID
    local oldID = legacy.id
    legacy.id = "legacy:fp:fixture-native-requirement"
    legacyTask.recipeId = legacy.id
    C_Timer = nil
    local registered, handler, missing, attempts, rejectedFocus = {}, nil, nil, 0, nil
    local function register(_, event) registered[event] = true; return true end
    CreateFrame = function()
        return {
            RegisterEvent = register,
            RegisterUnitEvent = register,
            IsEventRegistered = function(_, event) return registered[event] end,
            UnregisterEvent = function(_, event) registered[event] = nil end,
            UnregisterAllEvents = function() registered = {} end,
            SetScript = function(_, script, fn) assert(script == "OnEvent"); handler = fn end,
        }
    end
    local function fire(event, ...)
        if registered[event] then handler(nil, event, ...) end
    end
    GetGameMessageInfo = function(code)
        if code == 19 then return "ERR_SPELL_FAILED_S" end
        if code == 20 then return "ERR_SPELL_FAILED_TOTEMS" end
        return "ERR_UNRELATED"
    end
    SPELL_FAILED_REQUIRES_SPELL_FOCUS = "Requires %s"
    GetTradeSkillTools = function()
        return "Spinning Wheel", true, "Alchemy Lab", 1, "Philosopher's Stone", true, "Another Station", 1
    end
    local readRequirements = FC.Catalog.ReadLiveRequirements
    FC.Catalog.ReadLiveRequirements = function(...)
        local requirements, index = readRequirements(...)
        for _, requirement in ipairs(requirements or {}) do
            if requirement.name == "Alchemy Lab" then requirement.stationID = 663 end
        end
        return requirements, index
    end
    FC.Emit = function(_, event, id, name, _, focus)
        if event == "CLASSIC_REQUIREMENT_ATTEMPT" then
            assert(id == legacy.id, "the native response belongs to the exact requested recipe")
            missing, attempts, rejectedFocus = name, attempts + 1, focus
        end
    end
    TradeSkillCreateButton.Click = function()
        assert(registered.UI_ERROR_MESSAGE, "capture starts before native Create")
        fire("UI_ERROR_MESSAGE", 19, "Requires Alchemy Laboratory")
        fire("UI_ERROR_MESSAGE", 18, "Requires Another Station")
        fire("UI_ERROR_MESSAGE", 19, "Requires Philosopher's Stone")
        assert(not missing, "partial names, unrelated error classes and already verified flags cannot be attributed")
        fire("UI_ERROR_MESSAGE", 19, "Requires Alchemy Lab")
    end
    local current = assert(clients.Resolve(legacyTask, legacy))
    local diagnostics, probe, captured, rejected = FC.Diagnostics, {focusID = 663}
    FC.Diagnostics = {
        CaptureClassicStation = function(candidate)
            assert(candidate == legacy and not registered.UI_ERROR_MESSAGE)
            return probe
        end,
        RecordClassicStation = function(observed, name)
            assert(observed == captured and name == "Alchemy Lab")
            rejected = true
        end,
    }
    local accepted, failure, submission = clients.Craft(legacyTask, current, 4, record, function(observed)
        assert(observed == probe, "the submission receives the same diagnostic sample before the native action")
        captured = observed
    end)
    FC.Diagnostics = diagnostics
    assert(not accepted and failure == FC.L.clients.requires:format("Alchemy Lab") and submission == "not_submitted"
        and missing == "Alchemy Lab" and rejected
        and attempts == 1 and not next(registered), "a confirmed synchronous rejection marks only the requirement it names")
    handler(nil, "UI_ERROR_MESSAGE", 19, "Requires Another Station")
    assert(attempts == 1, "a late UI error has no correlation ID and cannot change the confirmed attempt")
    TradeSkillCreateButton.Click = function() return false end
    accepted, failure, submission = clients.Craft(legacyTask, current, 4, record)
    assert(not accepted and failure == FC.L.clients.noSubmission and submission == nil and attempts == 1,
        "an explicit native rejection without a named error remains an uncertain submission")
    SPELL_FAILED_REQUIRES_SPELL_FOCUS = "Benötigt %1$s"
    TradeSkillCreateButton.Click = function()
        fire("UI_ERROR_MESSAGE", 19, "Benötigt Alchemy Lab")
    end
    accepted, failure, submission = clients.Craft(legacyTask, current, 4, record)
    assert(not accepted and failure == FC.L.clients.requires:format("Alchemy Lab") and submission == "not_submitted"
        and attempts == 2 and missing == "Alchemy Lab", "a native positional string identifies the exact named rejection")
    SPELL_FAILED_REQUIRES_SPELL_FOCUS = "Requires %s"

    local spellID, guid = 8109, "Cast-Fixture-Exact"
    legacy.id, legacy.legacySpellID = "legacy:spell:" .. spellID, spellID
    legacyTask.recipeId = legacy.id
    GetTradeSkillRecipeLink = function() return "|Henchant:" .. spellID .. "|h[Synthetic Bolt]|h" end
    local timers = {}
    C_Timer = {After = function(delay, callback)
        assert(delay > 0 and delay <= 2, "the delayed observation must remain short-lived")
        timers[#timers + 1] = callback
    end}
    local function expire()
        local pending = timers
        timers = {}
        for _, callback in ipairs(pending) do callback() end
        assert(not next(registered), "delayed observation releases all native event listeners")
    end
    local function start(unit, sentSpell)
        TradeSkillCreateButton.Click = function()
            if unit then fire("UNIT_SPELLCAST_SENT", unit, "", guid, sentSpell or spellID) end
        end
        local before = attempts
        local live = assert(clients.Resolve(legacyTask, legacy))
        local ok, failure, count = clients.Craft(legacyTask, live, 2, record)
        assert(ok and not failure and count == 2 and submitted == 2 and attempts == before,
            "waiting for diagnostic events leaves the native craft submission and result intact")
        return before
    end
    local function fail(unit, cast, spell)
        fire("UNIT_SPELLCAST_FAILED", unit or "player", cast or guid, spell or spellID)
    end
    local function issue(name, errorType)
        fire("UI_ERROR_MESSAGE", errorType or 19, "Requires " .. (name or "Alchemy Lab"))
    end

    local before = start("player")
    assert(registered.UI_ERROR_MESSAGE and registered.UNIT_SPELLCAST_FAILED and #timers == 1)
    issue()
    assert(attempts == before, "a delayed named native error needs the matching failed cast")
    fail()
    assert(attempts == before + 1 and missing == "Alchemy Lab", "error then failure confirms the exact station once")
    issue("Another Station")
    fail()
    assert(attempts == before + 1)
    expire()

    before = start("player")
    fail()
    assert(attempts == before, "a failed cast alone does not identify a missing station")
    issue("Another Station")
    assert(attempts == before + 1 and missing == "Another Station", "failure then error confirms the separately named station")
    expire()

    before = start("player")
    issue()
    fail("party1")
    fail("player", "Cast-Fixture-Other")
    fail("player", guid, spellID + 1)
    assert(attempts == before, "foreign unit, mismatched GUID and mismatched spell failures cannot confirm the error")
    expire()

    before = start("player")
    issue()
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", guid, spellID)
    fail()
    assert(attempts == before, "successful completion rejects the delayed station warning")
    expire()

    before = start("player")
    issue()
    fire("UNIT_SPELLCAST_SENT", "player", "", "Cast-Fixture-Replacement", spellID + 1)
    fail()
    assert(attempts == before, "a later player cast cancels the observation for the original Create")
    expire()

    for _, event in ipairs({"PLAYER_STARTED_MOVING", "TRADE_SKILL_CLOSE"}) do
        before = start("player")
        issue()
        fire(event)
        fail()
        assert(attempts == before, "a changed position or profession window discards pending station evidence")
        expire()
    end

    before = start("player")
    issue("Alchemy Lab", 18)
    issue("Alchemy Laboratory")
    fail()
    assert(attempts == before, "unrelated UI error IDs and unverified names stay unrelated even to an exact failure")
    expire()

    before = start("player")
    issue()
    expire()
    handler(nil, "UNIT_SPELLCAST_FAILED", "player", guid, spellID)
    assert(attempts == before, "name evidence cannot be completed after the observation expires")

    for _, sent in ipairs({{"party1", spellID}, {"player", spellID + 1}, {}}) do
        before = start(sent[1], sent[2])
        fire("UNIT_SPELLCAST_SENT", "player", "", guid, spellID)
        issue()
        fail()
        assert(attempts == before, "a valid SENT outside the exact Create call cannot activate delayed evidence")
        expire()
    end

    legacy.id, legacy.legacySpellID, GetTradeSkillRecipeLink = "legacy:fp:fixture-native-requirement", nil, nil
    legacyTask.recipeId = legacy.id
    local labSpell = 1213546
    local labProbe, labRejects = {recipeID = legacy.id, spellID = labSpell, focusID = 663}, 0
    FC.Diagnostics = {
        CaptureClassicStation = function(candidate)
            assert(candidate == legacy and not candidate.legacySpellID)
            return labProbe
        end,
        RecordClassicStation = function(observed, name)
            assert(observed == labProbe and name == "Alchemy Lab")
            labRejects = labRejects + 1
        end,
    }
    before = start("player", labSpell + 1)
    issue()
    fail("player", guid, labSpell + 1)
    assert(attempts == before and labRejects == 0,
        "a known Era station recipe rejects another spell even if its native row omitted the recipe link")
    expire()

    before = start("player", labSpell)
    issue()
    fail("player", guid, labSpell)
    assert(attempts == before + 1 and missing == "Alchemy Lab" and labRejects == 1,
        "the verified Era spell can report a paired station rejection without a native recipe link")
    expire()
    do
        local read = FC.Catalog.ReadLiveRequirements
        local stationProbe, recorded = {spellID = 18560, focusID = 883}, 0
        FC.Diagnostics = {
            CaptureClassicStation = function() return stationProbe end,
            RecordClassicStation = function(sample, name)
                assert(sample == stationProbe and name == "Moonwell")
                recorded = recorded + 1
            end,
        }
        FC.Catalog.ReadLiveRequirements = function()
            return {{name = "Moonwell", stationID = 883, stationSpellID = 18560}}, chosen
        end
        before = start("player", 18561)
        issue("Moonwell")
        fail("player", guid, 18561)
        assert(attempts == before, "a requirement recovered for a linkless row cannot report a different spell's failure")
        expire()
        before = start("player", 18560)
        issue("Moonwell")
        fail("player", guid, 18560)
        assert(attempts == before + 1 and missing == "Moonwell" and rejectedFocus == 883 and recorded == 1,
            "the exact named station failure provides a historical result for its focus")
        expire()
        before = start("player", 18560)
        issue("Moonwell", 20)
        fail("player", guid, 18560)
        assert(attempts == before + 1 and missing == "Moonwell" and rejectedFocus == nil and recorded == 1,
            "a totem error with identical text stays local to the recipe")
        expire()
        before = start("player", 18560)
        issue("Moonwell")
        issue("Moonwell", 20)
        fail("player", guid, 18560)
        assert(attempts == before + 1 and missing == "Moonwell" and rejectedFocus == nil and recorded == 1,
            "conflicting native error types cannot provide cross-recipe station evidence")
        expire()
        FC.Catalog.ReadLiveRequirements = read
    end
    FC.Diagnostics = diagnostics
    FC.Catalog.ReadLiveRequirements = readRequirements

    CreateFrame, GetGameMessageInfo, SPELL_FAILED_REQUIRES_SPELL_FOCUS = oldCreateFrame, oldError, oldTemplate
    TradeSkillCreateButton.Click, GetTradeSkillTools, FC.Emit = oldClick, oldTools, oldEmit
    C_Timer, GetTradeSkillRecipeLink, legacy.legacySpellID = oldTimer, oldRecipeLink, oldSpell
    legacy.id, legacyTask.recipeId = oldID, oldID
end
do
    local readLegacyOutput = FC.Catalog.ReadLegacyOutput
    local minimum, maximum, chance = 2, 5, 0.1
    FC.Catalog.ReadLegacyOutput = function(recipe, index)
        assert(recipe == legacy and index == chosen)
        return {outputMin = minimum, outputMax = minimum, possibleOutputMax = maximum, chance = chance}
    end
    local current = assert(clients.RevalidateCraft(legacyTask, legacyLive))
    assert(current.maxYield == 5 and current.outputProfile.chance == 0.1 and legacy.yieldMax == 2,
        "The exact Classic row can use a current character cap without changing its saved recipe")
    local before = clicks
    started, reason, dispatch = clients.Craft(legacyTask, current, 2, function(count)
        maximum = 4
        return record(count)
    end)
    assert(not started and reason == FC.L.clients.staleYield and dispatch == "not_submitted" and clicks == before,
        "A cap change during Classic dispatch preparation aborts the already-authorized attempt")
    current = assert(clients.RevalidateCraft(legacyTask, current))
    assert(current.maxYield == 4 and clients.Craft(legacyTask, current, 2, function(count)
        chance = 0.4
        return record(count)
    end) and clicks == before + 1 and native == 2,
        "A fresh press uses the current cap, and a chance-only change can keep the same exact craft")
    started, reason, dispatch = clients.Craft(legacyTask, current, 2, function(count)
        minimum = 1
        return record(count)
    end)
    assert(not started and reason == FC.L.clients.staleYield and dispatch == "not_submitted" and clicks == before + 1,
        "A lower minimum during Classic dispatch still blocks the native button")
    local outputModel = FC.CraftOutput
    FC.CraftOutput = {Resolve = function() end}
    FC.Catalog.ReadLegacyOutput = function() end
    local unreadable, missing = clients.RevalidateCraft(legacyTask, current)
    assert(not unreadable and missing == FC.L.clients.staleYield,
        "A missing current Classic output sample cannot be replaced by the saved cap")
    FC.CraftOutput = outputModel
    FC.Catalog.ReadLegacyOutput = readLegacyOutput
end
local expansions = 0
chosen = nil
ExpandTradeSkillSubClass = function(index)
    assert(index == 0)
    expansions, chosen = expansions + 1, 2
end
assert(not clients.Resolve(legacyTask, legacy) and expansions == 0, "passive recipe resolution leaves native groups alone")
assert(clients.Resolve(legacyTask, legacy, true).index == 2 and expansions == 1,
    "an explicit craft can expand the native groups and resolve the exact row")
GetTradeSkillTools = nil

do
    local names = {[3908] = "Schneiderei", [3909] = "Schneiderei", [2018] = "Schmiedekunst",
        [2259] = "Alchemie", [7411] = "Verzauberkunst", [2550] = "Kochkunst", [3273] = "Erste Hilfe",
        [2656] = "Verhüttung", [2575] = "Bergbau", [7620] = "Angeln",
        [9901] = "Mehrdeutig", [9902] = "Mehrdeutig"}
    local slots = {3909, 3908, 2259, 7411, 2550, 3273, 2656, 2575, 7620, 2018, 9901, 9902}
    local current = "UNKNOWN"
    GetTradeSkillLine = function() return current, 115, 150 end
    GetSpellTabInfo = function() return "Allgemein", nil, 0, #slots end
    GetSpellBookItemName = function(slot) return names[slots[slot]] end
    GetSpellBookItemTexture = function(slot) return slots[slot] + 1000 end
    GetSpellBookItemInfo = function(slot)
        local id = slots[slot]
        return id == 2018 and "FUTURESPELL" or "SPELL", id
    end
    C_SpellBook = {FindBaseSpellByID = function(id) return id == 3909 and 3908 or id end}
    C_Spell = {GetSpellName = function(id) return names[id] end}
    local function byID(includeSecondary)
        local byID = {}
        for _, profession in ipairs(clients.ListProfessions(includeSecondary)) do byID[profession.id] = profession end
        return byID
    end
    local known = byID()
    assert(known[2259] and known[7411] and known[2550] and known[3273] and known[2656]
        and not known[2018] and not known[2575] and not known[7620],
        "the closed localized spellbook yields all learned crafting openers and excludes gathering and future spells")
    assert(known[3908].spellSlot == 2 and not known[3909] and known[2550].texture == 3550,
        "the canonical learned cast wins over equal localized rank names")
    local book = byID(true)
    assert(book[356] and book[356].name == names[7620] and not book[356].opensTradeSkill
        and not clients.SwitchProfession(356), "the learned roster observes Fishing without exposing a crafting cast")
    current = names[2575]
    assert(clients.CurrentProfessionID() == 2656 and clients.SwitchProfession(2656) and castSlot == 7,
        "the Mining line is an alias for the learned Smelting action")

    GetProfessions = function() return 1, 2 end
    GetProfessionInfo = function(index)
        if index == 1 then return names[2575], nil, 100, 150, 1, 7, 186 end
        return names[9901], nil, 100, 150, 1, 10, 9900
    end
    known = byID()
    assert(known[186].spellSlot == 7 and known[186].spellID == 2656 and not known[2656] and known[7411],
        "the native profession line ID stays stable while supplementing a partially reported roster")
    assert(clients.CurrentProfessionID() == 186 and clients.SwitchProfession(186) and castSlot == 7)
    assert(known[9900].opensTradeSkill == false and not clients.SwitchProfession(9900) and castSlot == 7,
        "an ambiguous native named action never silently falls back to its first offset")

    current = names[2656]
    local recipe = {legacy = true, legacyFingerprint = legacy.legacyFingerprint, name = legacy.name,
        professionId = 186, professionName = names[2575]}
    assert(clients.CurrentProfessionID() == 186 and FC.Catalog.MatchLegacyLive(recipe, chosen),
        "a saved Mining name still matches Smelting after verifying the native skill ID and exact row")
    slots[7] = 6000
    assert(not clients.SwitchProfession(186) and castSlot == 7,
        "the native Mining offset cannot dispatch a gathering spell without Smelting learned")
end
do
    local globals = {"GetProfessions", "GetProfessionInfo", "GetNumSpellTabs", "GetSpellBookItemInfo",
        "GetSpellBookItemName", "IsPassiveSpell", "CastSpell"}
    local original = {}
    for _, name in ipairs(globals) do original[name] = _G[name] end
    local spellID, spellBookName, passive = 133, "Feuerball", false
    local reads, casts, moved = 0, 0, false
    GetProfessions = function() return 1 end
    GetProfessionInfo = function() return "Alchemie", nil, 100, 150, 1, 0, 171 end
    GetNumSpellTabs = nil
    GetSpellBookItemInfo = function(slot)
        assert(slot == 1)
        reads = reads + 1
        return "SPELL", moved and reads > 1 and 133 or spellID
    end
    GetSpellBookItemName = function() return spellBookName end
    IsPassiveSpell = function() return passive end
    CastSpell = function(slot)
        assert(slot == 1)
        casts = casts + 1
    end

    assert(clients.ListProfessions()[1].opensTradeSkill == false and not clients.SwitchProfession(171) and casts == 0,
        "an unrelated learned spell at the native profession offset cannot become a tab opener")
    spellID, spellBookName, passive = 2259, "Alchemie", true
    assert(not clients.SwitchProfession(171) and casts == 0, "passive spell slots cannot open a crafting panel")
    passive = false
    local profession = clients.ListProfessions()[1]
    assert(profession.opensTradeSkill and profession.spellSlot == 1 and profession.spellID == 2259)
    assert(clients.SwitchProfession(171) and casts == 1, "the native offset can still prove an active opener")
    spellID = 11611
    assert(clients.SwitchProfession(171) and casts == 2, "Classic can verify an opener by its localized rank name")
    spellID, moved, reads = 2259, true, 0
    assert(not clients.SwitchProfession(171) and casts == 2, "spell identity is checked again immediately before casting")
    for _, name in ipairs(globals) do _G[name] = original[name] end
end
do
    local tradeEvent
    CreateFrame = function()
        return {RegisterEvent = function() end, SetScript = function(_, _, handler) tradeEvent = handler end}
    end
    loadModule("Clients")
    local enchanting = FC.Clients
    local chest = "|Hitem:601:0|h[Test Chest]|h"
    local gloves = "|Hitem:602:0|h[Test Gloves]|h"
    local wand = "|Hitem:603:0|h[Test Wand]|h"
    local tradeLink, equipmentLink, bagLink = gloves, chest, chest
    local equipmentGUID, visibleTrade, holding, inCombat = "equipped", true, nil, false
    local itemLocation = {CreateFromEquipmentSlot = function(_, slot) return {slot = slot} end,
        CreateFromBagAndSlot = function(_, bag, slot) return {bag = bag, slot = slot} end}
    local stock, reliable, submitted, nativeCursor, opened = 2, true, 0, 0
    local variants = {[601] = "INVTYPE_CHEST", [602] = "INVTYPE_HAND", [603] = "INVTYPE_RANGEDRIGHT"}
    _G.TRADE_ENCHANT_SLOT = 7
    TradeFrame = {IsShown = function() return visibleTrade end}
    GetTradeTargetItemLink = function(slot) assert(slot == 7); return tradeLink end
    GetInventoryItemLink = function(unit, slot) assert(unit == "player"); return slot == 5 and equipmentLink or nil end
    GetCursorInfo = function() return holding end
    InCombatLockdown = function() return inCombat end
    ItemLocation = itemLocation
    _G.Flux = {Inventory = {Containers = {GetCarriedBagIDs = function() return {0, -1, 8} end}},
        Container = {GetNumSlots = function(bag) assert(bag == 0); return 1 end}}
    C_Container = {GetContainerItemInfo = function(bag, slot)
        assert(bag == 0 and slot == 1)
        return {hyperlink = bagLink, isLocked = false}
    end}
    C_Item = {
        GetItemInfoInstant = function(link)
            local id = tonumber(link:match("item:(%d+)"))
            return id, nil, nil, variants[id], id
        end,
        DoesItemExist = function() return true end,
        GetItemGUID = function(location) return location.bag and "bag-item" or equipmentGUID end,
    }
    FC.InventoryAdapter = {
        GetStatus = function() return {reliable = reliable} end,
        Count = function(id) assert(id == 410); return stock end,
    }
    Enum.TradeskillRecipeType.Enchant = 2
    local reagents = {{itemID = 410, quantity = 2, slotIndex = 1}}
    local chestRecipe = {recipeID = 13858, professionId = 333, outputKind = "enchant", learned = true,
        enchantSlots = {INVTYPE_CHEST = true}, reagents = reagents}
    local handsRecipe = {recipeID = 13948, professionId = 333, outputKind = "enchant", learned = true,
        enchantSlots = {INVTYPE_HAND = true}, reagents = reagents}
    FC.Catalog.ReadModernRecipe = function(id)
        local recipe = id == chestRecipe.recipeID and chestRecipe or handsRecipe
        return {enchant = true, enchantSlots = recipe.enchantSlots, choices = {{reagents = reagents}},
            schematic = {recipeType = 2, reagentSlotSchematics = {{slotIndex = 1,
                dataSlotType = Enum.TradeskillSlotDataType.ModifiedReagent, dataSlotIndex = 13}}}}
    end
    C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        GetChildProfessionInfo = function() return {professionID = 1001, parentProfessionID = 333, sourceCounter = 5} end,
        IsEnchantTargetValid = function(id, guid) return id == chestRecipe.recipeID and guid ~= "invalid" end,
        CraftEnchant = function(id, count, allocation, target, concentration)
            assert(id == chestRecipe.recipeID and count == 1 and concentration == false)
            assert(#allocation == 1 and allocation[1].dataSlotIndex == 13 and allocation[1].reagent.itemID == 410)
            assert(target and (target.slot == 5 or target.slot == 1 and target.bag == 0))
            submitted = submitted + 1
        end,
        CraftRecipe = function(id, count, allocation, recraft, order, concentration)
            assert((id == handsRecipe.recipeID or id == chestRecipe.recipeID) and count == 1 and recraft == 0
                and order == nil and concentration == false)
            assert(#allocation == 1 and allocation[1].dataSlotIndex == 13 and allocation[1].reagent.itemID == 410)
            nativeCursor = nativeCursor + 1
        end,
        OpenTradeSkill = function(id) assert(id == 333); opened = true; return true end,
    }
    FC.target, FC.enchantingTarget = "forever", "forever"
    assert(enchanting.IsEnchantingOpen())
    tradeEvent(nil, "TRADE_SHOW")
    local targets = enchanting.GetEnchantTargets()
    assert(#targets == 3 and targets[1].scope == "trade" and targets[1].equipLoc == "INVTYPE_HAND"
        and targets[2].scope == "equipment" and targets[3].scope == "bag")
    local ok, _, phase = enchanting.Enchant(chestRecipe, targets[2], {reagents = reagents})
    assert(ok and phase == "native_target" and nativeCursor == 1 and submitted == 0,
        "Forever opens Blizzard's target cursor for the verified equipped item")
    equipmentGUID = "swapped"
    assert(not enchanting.Enchant(chestRecipe, targets[2]) and nativeCursor == 1 and submitted == 0,
        "the same hyperlink in the same slot with a new GUID needs a fresh selection")
    assert(not enchanting.Enchant(handsRecipe, targets[3]) and nativeCursor == 1 and submitted == 0)
    stock = 1
    assert(not enchanting.Enchant(chestRecipe, targets[3]))
    stock, reliable = 2, false
    assert(not enchanting.Enchant(chestRecipe, targets[3]) and nativeCursor == 1 and submitted == 0)
    reliable = true
    local queue, queuedJob = FC.Queue, {}
    FC.Queue = {AvailableCount = function(_, count, exceptJob) return exceptJob == queuedJob and count or 0 end}
    assert(not enchanting.Enchant(chestRecipe, targets[3]) and nativeCursor == 1,
        "an unqueued action cannot take reserved gear-enchant reagents")
    ok, _, phase = enchanting.Enchant(chestRecipe, targets[3], nil, queuedJob)
    assert(ok and phase == "native_target" and nativeCursor == 2 and submitted == 0,
        "the queued application can use its own reserved reagents")
    FC.Queue = queue
    ok, _, phase = enchanting.Enchant(handsRecipe, targets[1])
    assert(ok and phase == "native_target" and nativeCursor == 3 and submitted == 0,
        "trade uses the native enchant cursor and never attempts to treat foreign equipment as owned")
    tradeEvent(nil, "TRADE_TARGET_ITEM_CHANGED", 1)
    assert(enchanting.SameEnchantTarget(targets[1], enchanting.GetTradeEnchantTarget()))
    tradeEvent(nil, "TRADE_TARGET_ITEM_CHANGED", 7)
    assert(not enchanting.Enchant(handsRecipe, targets[1]) and nativeCursor == 3,
        "changing the non-traded slot invalidates the old selection even for an identical link")
    tradeEvent(nil, "TRADE_CLOSED")
    assert(not enchanting.GetTradeEnchantTarget())
    bagLink = "|Hitem:601:256|h[Test Chest]|h"
    local existing = enchanting.GetEnchantTargets()[2]
    ok, _, phase = enchanting.Enchant(chestRecipe, existing)
    assert(ok and phase == "native_target" and submitted == 0 and nativeCursor == 4,
        "a previously enchanted item keeps Blizzard's manual targeting and replacement path")

    FC.target, FC.enchantingTarget = "standard", "retail"
    local frame = ProfessionsFrame
    ProfessionsFrame = nil
    GetProfessions = function() return nil end
    assert(not enchanting.CanOpenEnchanting())
    GetProfessions = function() return 1 end
    GetProfessionInfo = function() return "Enchanting", nil, 100, 150, 1, 0, 333 end
    assert(enchanting.CanOpenEnchanting(), "the closed trade launcher requires a learned profession")
    assert(enchanting.OpenEnchanting() and opened)
    ProfessionsFrame = frame
    bagLink = chest
    ok, _, phase = enchanting.Enchant(chestRecipe, enchanting.GetEnchantTargets()[2])
    assert(ok and phase == "submitted" and submitted == 1 and nativeCursor == 4,
        "Retail uses the validated owned item location for gear without a previous enchant")
    holding = "item"
    assert(not enchanting.Enchant(chestRecipe, enchanting.GetEnchantTargets()[2]) and submitted == 1)
    holding, inCombat = nil, true
    assert(not enchanting.Enchant(chestRecipe, enchanting.GetEnchantTargets()[2]) and submitted == 1)
    inCombat = false

    FC.target, FC.enchantingTarget = "forever", "forever"
    local targeting, canTarget, swapOnDispatch, usedSlot = false, true, false, nil
    local prepareCursor = C_TradeSkillUI.CraftRecipe
    C_TradeSkillUI.CraftRecipe = function(...)
        prepareCursor(...)
        targeting = true
        if swapOnDispatch then equipmentGUID = "swapped-during-craft" end
    end
    SpellIsTargeting = function() return targeting end
    SpellCanTargetItem = function() return canTarget end
    UseInventoryItem = function(slot)
        assert(targeting and canTarget)
        usedSlot, targeting = slot, false
    end
    local equipped = enchanting.GetEnchantTargets()[1]
    assert(equipped.scope == "equipment")
    ok, _, phase = enchanting.Enchant(chestRecipe, equipped)
    assert(ok and phase == "submitted" and nativeCursor == 5 and usedSlot == 5 and submitted == 1,
        "Forever consumes its active enchant cursor only on the verified equipped slot")
    canTarget, usedSlot = false, nil
    ok, _, phase = enchanting.Enchant(chestRecipe, equipped)
    assert(ok and phase == "native_target" and targeting and not usedSlot,
        "without a confirmed enchant cursor it must not invoke the equipment action")
    targeting, canTarget, swapOnDispatch = false, true, true
    ok, _, phase = enchanting.Enchant(chestRecipe, equipped)
    assert(ok and phase == "native_target" and targeting and not usedSlot,
        "a changed item GUID after cursor dispatch prevents the equipment action")

    local bagUsed
    C_Container.UseContainerItem = function() bagUsed = true end
    swapOnDispatch = false
    for _, flavor in ipairs({"forever", "retail"}) do
        FC.enchantingTarget = flavor
        targeting, stock = false, 1
        local before = nativeCursor
        assert(not enchanting.Enchant(chestRecipe, nil) and nativeCursor == before,
            "manual targeting still needs the exact carried reagents")
        stock = 2
        ok, _, phase = enchanting.Enchant(chestRecipe, nil, {reagents = reagents})
        assert(ok and phase == "native_target" and targeting and nativeCursor == before + 1
            and not usedSlot and not bagUsed and submitted == 1,
            "modern manual targeting leaves Blizzard's cursor active without applying to an item")
        assert(not enchanting.Enchant(chestRecipe, nil) and nativeCursor == before + 1,
            "a second request cannot interrupt the active cursor")
    end
    C_Container.UseContainerItem = nil
    C_TradeSkillUI.CraftRecipe = prepareCursor
    SpellIsTargeting, SpellCanTargetItem, UseInventoryItem = nil, nil, nil

    FC.enchantingTarget = nil
    local legacyCrafts, tradeCrafts = 0, 0
    local selectedCraft, craftEnabled, craftKind = 4, true, "easy"
    local function readyLegacy() return "Enchant Chest", nil, craftKind, 0 end
    local row = {professionId = 333, learned = true, outputKind = "enchant",
        legacy = true, legacyCraft = true, enchantSlots = chestRecipe.enchantSlots, reagents = reagents}
    CraftFrame = {IsShown = function() return true end}
    CraftCreateButton = {IsEnabled = function() return craftEnabled end}
    GetCraftName = function() return "Enchanting" end
    GetCraftSelectionIndex = function() return selectedCraft end
    C_Spell = {GetSpellName = function(id) assert(id == 7411); return "Enchanting" end}
    GetCraftInfo = readyLegacy
    DoCraft = function(index) assert(index == 4); legacyCrafts = legacyCrafts + 1 end
    FC.Catalog.ResolveLive = function(recipe) assert(recipe == row); return 4 end
    local nearFocus
    GetCraftSpellFocus = function(index)
        assert(index == 4, "facility checks must use the exact legacy enchant row")
        return "Runed Copper Rod", true, "Enchanting Focus", nearFocus or false, "Moonwell", nearFocus
    end
    for _, flavor in ipairs({"era", "anniversary", "classic"}) do
        FC.target = flavor
        nearFocus = nil
        local before = legacyCrafts
        local accepted, reason = enchanting.Enchant(row, nil)
        assert(not accepted and reason == FC.L.clients.requires:format("Enchanting Focus, Moonwell")
            and legacyCrafts == before, "a false or trailing nil facility blocks legacy Enchant before DoCraft")
        nearFocus = true
        craftEnabled = false
        assert(not enchanting.Enchant(row, nil) and legacyCrafts == before,
            "zero GetCraftInfo availability does not bypass the stock disabled state")
        craftEnabled, stock = true, 1
        assert(not enchanting.Enchant(row, nil) and legacyCrafts == before,
            "the exact enchant still needs its carried reagents")
        stock, craftKind = 2, "used"
        assert(not enchanting.Enchant(row, nil) and legacyCrafts == before,
            "a used native row never arms the enchant cursor")
        craftKind, selectedCraft = "easy", 3
        assert(not enchanting.Enchant(row, nil) and legacyCrafts == before,
            "a different native selection does not authorize the enchant")
        CraftFrame_SetSelection = function(index) selectedCraft = index end
        assert(enchanting.Enchant(row, enchanting.GetEnchantTargets()[1]) and legacyCrafts == before + 1,
            "the exact native row can enchant with reagents even when GetCraftInfo reports zero")
        CraftFrame_SetSelection = nil
        ok, _, phase = enchanting.Enchant(row, nil)
        assert(ok and phase == "native_target", "Classic Era's native DoCraft path supports manual targeting")
    end
    GetCraftSpellFocus, GetCraftSelectionIndex, CraftCreateButton = nil, nil, nil
    CraftFrame, row.legacyCraft, FC.target = nil, nil, "classic"
    TradeSkillFrame = {IsShown = function() return true end}
    enchanting.CurrentProfessionID = function() return 333 end
    GetTradeSkillInfo = function(index) assert(index == 4); return "Enchant Chest", "easy", 1 end
    DoTradeSkill = function(index, count) assert(index == 4 and count == 1); tradeCrafts = tradeCrafts + 1 end
    assert(enchanting.Enchant(row, enchanting.GetEnchantTargets()[1]) and tradeCrafts == 1)
    ok, _, phase = enchanting.Enchant(row, nil)
    assert(ok and phase == "native_target" and tradeCrafts == 2 and legacyCrafts == 6,
        "Classic progression opens its native target cursor for a manual application")
end

do
    FC.enchantingTarget = "retail"
    local order = {accountCraft = true, id = 1, quantity = 4, itemID = 100, recipeId = 17}
    local opened, accepted, carried = 0, 0, 0
    FC.Catalog.Get = function(id)
        assert(id == 17)
        return {name = "Potion", learned = true, outputKind = "item", outputItemID = 100, recipeID = id}
    end
    FC.Catalog.IsForeignSession = function() return false end
    FC.NetworkInventory = {GetRequestCarriedCount = function() return carried end}
    FC.NetworkOrders = {MarkReady = function(id) assert(id == 1); accepted = accepted + 1; return true end}
    C_TradeSkillUI = {OpenRecipe = function(id) assert(id == 17); opened = opened + 1 end}
    StaticPopupDialogs = {}
    local confirm
    StaticPopup_Show = function(key, quantity, name, id)
        assert(quantity == 4 and name == "Potion")
        confirm = function() StaticPopupDialogs[key].OnAccept(nil, id) end
    end
    assert(FC.Clients.OpenNetworkCraftRecipe(order) and opened == 1 and not confirm and accepted == 0)
    carried = 4
    assert(FC.Clients.OpenNetworkCraftRecipe(order) and opened == 1 and confirm and accepted == 0)
    confirm()
    assert(accepted == 1, "only a Retail player's explicit acknowledgement can finish a native order")
end

do
    FC.target, FC.enchantingTarget = "era", nil
    local expanded, shown, foreign = false, false, false
    local openName, openRank, reads = "Alchemie", 300, 0
    C_Spell = {GetSpellName = function(id)
        if id == 2259 then return "Alchemie" end
        if id == 3908 then return "Schneiderei" end
    end}
    FC.Catalog.IsForeignSession = function() return foreign end
    TradeSkillFrame = {IsShown = function() return shown end}
    GetTradeSkillLine = function()
        reads = reads + 1
        return openName, openRank, 300, 10
    end
    GetNumSkillLines = function() return expanded and 3 or 1 end
    GetSkillLineInfo = function(index)
        if index == 1 then return "Berufe", true, expanded end
        if index == 2 then return "Alchemie", false, nil, 299, 2, 10, 300 end
        return "Schneiderei", false, nil, 300, 0, 0, 300
    end
    local getRank = FC.Clients.GetClassicProfessionRank
    assert(getRank(171) == nil and reads == 0, "A collapsed roster without an open profession has no proven rank")
    expanded = true
    local rank, cap = getRank(171)
    assert(rank == 299 and cap == 300 and getRank(197) == 300, "The player's earned rank excludes temporary points and modifiers")
    shown = true
    assert(getRank(171) == 300 and reads == 1, "The exact owner-open profession supplies its current rank")
    openName, openRank = "Schneiderei", 299
    assert(getRank(171) == 299, "Another open profession must not provide this skill's rank")
    local before = reads
    openName, openRank, foreign = "Alchemie", 300, true
    assert(getRank(171) == 299 and reads == before, "A linked profession cannot override the player's own Skills roster")
    expanded = false
    assert(getRank(171) == nil and reads == before, "A linked profession cannot fill in a hidden roster entry")
    FC.target, FC.enchantingTarget = "retail", "retail"
    assert(getRank(171) == nil)
end

do
    dofile("Tests/ui_fixture.lua")
    local alchemy, unrelated = "Fixture Alchemy", "Fixture Other Spell"
    local source, lineName, lineRank, lineMaximum, lineReads
    C_Spell = {GetSpellName = function(id) if id == 2259 then return alchemy end end}
    C_SpellBook, CraftFrame, Flux = nil, nil, nil
    IsPassiveSpell = function() return false end
    GetNumSpellTabs = function() return 1 end
    GetSpellTabInfo = function() return "Fixture General", nil, 0, 2 end
    GetSpellBookItemInfo = function(slot) return "SPELL", slot == 1 and 2259 or 99999 end
    GetSpellBookItemName = function(slot) return slot == 1 and alchemy or unrelated end
    GetSpellBookItemTexture = function(slot) return slot == 1 and 1234 or 2345 end
    GetTradeSkillLine = function()
        lineReads = lineReads + 1
        return lineName, lineRank, lineMaximum
    end
    IsTradeSkillLinked = function() return source == "linked" end
    C_TradeSkillUI = {
        IsTradeSkillGuild = function() return source == "guild" end,
        IsTradeSkillGuildMember = function() return source == "guild-member" end,
    }
    local tooltip = {
        SetOwner = function(self, owner) self.owner = owner end,
        IsOwned = function(self, owner) return self.owner == owner end,
        IsShown = function(self) return self.visible end,
        SetText = function(self, title) self.title, self.rank = title, nil end,
        AddLine = function(self, line) self.rank = line end,
        Show = function(self) self.visible = true end,
        Hide = function(self) self.owner, self.visible = nil, false end,
    }
    GameTooltip = tooltip
    for _, target in ipairs({"era", "anniversary", "classic"}) do
        source, lineName, lineRank, lineMaximum, lineReads = nil, alchemy, 51, 75, 0
        TradeSkillFrame = CreateFrame("Frame", "TradeSkillFrame", UIParent)
        GetProfessions = target == "classic" and function() return 1 end or nil
        GetProfessionInfo = target == "classic" and function() return alchemy, 1234, 50, 75, 1, 0, 171 end or nil
        local ns = {target = target, state = {catalogStore = {}}}
        for _, name in ipairs({"Locale", "Catalog", "Clients", "ClassicProfessionTabs"}) do
            assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns)
        end
        local rail = ns.ClassicProfessionTabs.Attach(TradeSkillFrame)
        local known = ns.Clients.ListProfessions()
        assert(#known == 1 and known[1].spellID == 2259 and known[1].opensTradeSkill)
        rail:Refresh(known[1].id, false, known)
        local tab = rail.buttons[1]
        tab:Fire("OnEnter")
        assert(tooltip.title == alchemy and tooltip.rank == "51 / 75")

        local before = lineReads
        for _, foreign in ipairs({"linked", "guild", "guild-member"}) do
            source, lineName, lineRank, lineMaximum = foreign, alchemy, 249, 300
            known = ns.Clients.ListProfessions()
            rail:Refresh(nil, true, known)
            tab:Fire("OnEnter")
            local playerRank = target == "classic" and "50 / 75" or nil
            assert(tooltip.title == alchemy and tooltip.rank == playerRank and lineReads == before,
                "foreign ranks never replace a player's profession tab rank")
            lineName = unrelated
            known = ns.Clients.ListProfessions()
            assert(#known == 1 and known[1].spellID == 2259 and lineReads == before,
                "a foreign display name cannot promote a same-named spell into an owned profession")
        end
        source = nil
        known = ns.Clients.ListProfessions()
        assert(#known == 2 and known[2].spellID == 99999 and known[2].opensTradeSkill and lineReads > before,
            "a genuinely owned profession can still qualify its extra learned opener by the live source")
        tooltip:Hide()
    end
end

do
    local original = {}
    local function mock(name, value)
        original[#original + 1] = {name, _G[name]}
        _G[name] = value
    end
    local enchanting, alchemy = "Verzauberkunst", "Alchimie"
    local names = {[7411] = enchanting, [7412] = enchanting, [2259] = alchemy}
    local casts, actions = {}, {}
    mock("Flux", {SecureClickProxy = {
        Attach = function(tab, options) actions[tab] = options end,
        Refresh = function() end,
    }})
    mock("GetProfessions", nil)
    mock("GetProfessionInfo", nil)
    mock("C_Spell", nil)
    mock("C_SpellBook", nil)
    mock("TradeSkillFrame", nil)
    mock("CraftFrame", nil)
    mock("IsPassiveSpell", nil)
    mock("GetSpellInfo", function(id) return names[id] end)
    mock("GetNumSpellTabs", function() return 1 end)
    mock("GetSpellTabInfo", function() return "General", nil, 0, 2 end)
    local spellSlots = {7412, 2259, 7411}
    mock("GetSpellBookItemInfo", function(index) return "SPELL", spellSlots[index] end)
    mock("GetSpellBookItemName", function(index) return index == 1 and enchanting or alchemy end)
    mock("CraftIsEnchanting", function() return true end)
    mock("GetCraftDisplaySkillLine", function() return enchanting, 69, 150 end)
    mock("CastSpell", function(index) casts[#casts + 1] = index end)

    for _, target in ipairs({"era", "anniversary", "classic"}) do
        CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
        local ns = {target = target, state = {catalogStore = {}}}
        for _, name in ipairs({"Locale", "Catalog", "Clients", "ClassicProfessionTabs"}) do
            assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns)
        end
        local current, known = ns.Clients.CurrentProfessionID(nil, CraftFrame), ns.Clients.ListProfessions()
        local restored = 0
        local rail = ns.ClassicProfessionTabs.Attach(CraftFrame, {onActiveClick = function() restored = restored + 1 end})
        rail:Refresh(current, false, known)
        local other, selected = rail.buttons[1], rail.buttons[2]
        assert(current == 333 and rail.count == 2 and selected.professionID == 7412
            and selected.tooltipName == enchanting and selected.profession.skillLineID == 333 and selected.selected,
            "a localized ranked opener highlights the active Enchanting skill without replacing its stored identity")
        assert(not actions[selected].enabled() and actions[other].enabled() and actions[other].spell() == 2259,
            "only the other learned profession arms a secure spell on the rail")
        local previous = #casts
        selected:Fire("OnClick", "LeftButton")
        assert(restored == 1 and #casts == previous, "clicking current Enchanting restores the view without recasting")
        other:Fire("OnClick", "LeftButton")
        assert(#casts == previous + 1 and casts[#casts] == 2, "the other localized profession still switches normally")

        CraftFrame:Hide()
        assert(ns.Clients.CanOpenEnchanting() and ns.Clients.OpenEnchanting()
            and #casts == previous + 2 and casts[#casts] == 1,
            "the Enchanting launcher recognizes and opens a learned ranked opener while the window is closed")
        assert(ns.Clients.SwitchProfession(333) and #casts == previous + 3 and casts[#casts] == 1
            and ns.Clients.SwitchProfession(7412) and #casts == previous + 4 and casts[#casts] == 1,
            "stored recipes can open Enchanting using its canonical skill or exact learned opener ID")

        local exact = {id = 333, skillLineID = 333, spellSlot = 3, spellID = 7411}
        ns.Clients.ListProfessions = function() return {selected.profession, exact} end
        assert(ns.Clients.SwitchProfession(333) and #casts == previous + 5 and casts[#casts] == 3,
            "an exact roster ID wins over an earlier skill-line match")
        exact.spellSlot = 2
        assert(not ns.Clients.SwitchProfession(333) and not ns.Clients.CanOpenEnchanting() and #casts == previous + 5,
            "a stale exact roster entry cannot redirect the action to the fallback")
        exact.skillLineID, exact.spellID = 171, 2259
        assert(not ns.Clients.SwitchProfession(333) and not ns.Clients.CanOpenEnchanting() and #casts == previous + 5,
            "a conflicting exact ID cannot cast the wrong learned profession")
        exact.id, exact.skillLineID, exact.spellSlot, exact.spellID = 7411, 333, 3, 7411
        assert(not ns.Clients.SwitchProfession(333) and not ns.Clients.CanOpenEnchanting() and #casts == previous + 5
            and ns.Clients.SwitchProfession(7412) and #casts == previous + 6 and casts[#casts] == 1,
            "multiple canonical candidates block the fallback but leave an exact opener available")
    end
    for _, entry in ipairs(original) do _G[entry[1]] = entry[2] end
end

do
    local ns = {target = "classic", state = {characterKey = "fixture-crafter", build = 50504}}
    for _, name in ipairs({"Locale", "Clients"}) do
        assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", ns)
    end
    local clients = ns.Clients
    local rareGear = {id = "legacy:spell:900101", legacySpellID = 900101, legacy = true, learned = true,
        characterKey = ns.state.characterKey, build = ns.state.build, professionId = 164,
        name = "Fixture variable rare gear", outputKind = "special"}
    local livingElements = {id = "legacy:spell:78866", legacySpellID = 78866, legacy = true, learned = true,
        characterKey = ns.state.characterKey, build = ns.state.build, professionId = 171,
        name = "Transmute: Living Elements", outputKind = "special"}
    local recipes = {[rareGear.id] = rareGear, [livingElements.id] = livingElements}
    local row = 4
    local selected, spinner, available, clicks = row, 0, 5, {}
    local active, foreignSession, inCombat, blocked, busy, pending = rareGear, false, false, false, false, false
    local cursor, casting, channeling, spinnerChange, insideButton, userClick
    local shown, enabled, liveMatch, resolveRow, variableGear = true, true, true, true, true
    local stockFrame = {selectedSkill = row, IsShown = function() return shown end}
    local owner = stockFrame
    ns.CraftOutput = {
        IsVariableRecipe = function(recipe) return recipe == rareGear and variableGear or recipe == livingElements end,
        IsLocationRecipe = function(recipe) return recipe == livingElements end,
    }
    ns.Catalog = {
        Get = function(id) return recipes[id] end,
        IsForeignSession = function() return foreignSession end,
        ResolveLive = function(recipe) if resolveRow and recipe == active then return row end end,
        MatchLegacyLive = function(recipe, index) return liveMatch and recipe == active and index == row end,
        ReadConstraints = function(spell, index, legacyCraft, id)
            assert(spell == active.legacySpellID and index == row and not legacyCraft and id == active.id)
            return {requirementsMet = not blocked}
        end,
    }
    ns.ClassicProfessions = {GetActiveOwner = function() return owner end}
    ns.Execution = {IsBusy = function() return busy end, HasNativeCraftPending = function() return pending end}
    local function unexpectedQueue() error("A native variable craft cannot enter the crafting queue") end
    ns.Queue = setmetatable({}, {__index = unexpectedQueue, __newindex = unexpectedQueue})
    clients.ListProfessions = function()
        return {{id = 164, name = "Fixture Blacksmithing"}, {id = 171, name = "Fixture Alchemy"}}
    end
    C_TradeSkillUI, CraftFrame = nil, nil
    C_Spell = {IsSpellTargeting = function() return cursor end}
    InCombatLockdown = function() return inCombat end
    GetCursorInfo = function() return nil end
    UnitCastingInfo = function() return casting end
    UnitChannelInfo = function() return channeling end
    GetTradeSkillLine = function() return active == rareGear and "Fixture Blacksmithing" or "Fixture Alchemy" end
    GetTradeSkillSelectionIndex = function() return selected end
    GetTradeSkillInfo = function(index)
        assert(index == row)
        return active.name, "easy", available
    end
    TradeSkillFrame = stockFrame
    TradeSkillFrame_SetSelection = function(index) selected, stockFrame.selectedSkill = index, index end
    TradeSkillInputBox = {
        SetNumber = function(_, count)
            spinner = count
            if spinnerChange then spinnerChange() end
        end,
        GetNumber = function() return spinner end,
    }
    DoTradeSkill = function(index, count)
        assert(userClick and insideButton and index == row)
        clicks[#clicks + 1] = {recipeID = active.id, count = count}
    end
    TradeSkillCreateButton = {
        IsEnabled = function() return enabled end,
        Click = function()
            insideButton = true
            DoTradeSkill(stockFrame.selectedSkill, TradeSkillInputBox:GetNumber())
            insideButton = false
        end,
    }
    local function press(id, count)
        userClick = true
        local ok, reason = clients.CraftClassicVariable(id, count)
        userClick = false
        return ok, reason
    end
    local function rejected(message, id, count)
        local previous = #clicks
        local ok, reason = press(id or rareGear.id, count or 3)
        assert(not ok and reason and #clicks == previous, message)
    end

    assert(clients.ClassicVariableCraftReady(rareGear, row))
    assert(press(rareGear.id, 3) and #clicks == 1 and clicks[1].recipeID == rareGear.id and clicks[1].count == 3,
        "Exact variable rare gear uses the requested count and the stock Create button without a queue")
    rejected("A missing recipe cannot reach native Create", "legacy:missing")
    variableGear = false
    rejected("A fixed-output recipe cannot use the variable-only native action")
    variableGear = true
    for _, count in ipairs({0, -1, 1.5, math.huge, "3"}) do
        rejected("Malformed cast counts cannot reach native Create", rareGear.id, count)
    end
    local hiddenCount = {}
    issecretvalue = function(value) return rawequal(value, hiddenCount) end
    rejected("A secret cast count cannot reach native Create", rareGear.id, hiddenCount)
    issecretvalue = nil

    foreignSession = true
    rejected("A linked or inspected profession cannot submit a personal craft")
    foreignSession, owner = false, {}
    rejected("A different active native owner cannot submit this craft")
    owner, inCombat = stockFrame, true
    rejected("Combat lockdown blocks native submission")
    inCombat, cursor = false, true
    rejected("A pending spell-targeting cursor blocks native submission")
    cursor, casting = nil, "Existing cast"
    rejected("An ongoing cast blocks native submission")
    casting, channeling = nil, "Existing channel"
    rejected("An ongoing channel blocks native submission")
    channeling, busy = nil, true
    rejected("An executing job cannot overlap a direct craft")
    busy, pending = false, true
    rejected("A pending native handoff cannot overlap a direct craft")
    pending, shown = false, false
    rejected("A hidden native profession cannot submit this craft")
    shown, enabled = true, false
    rejected("The stock disabled Create button cannot be overridden")
    enabled, available = true, 0
    rejected("No native craft availability blocks submission")
    available, blocked = 5, true
    rejected("An unmet current recipe requirement blocks native submission")
    blocked, liveMatch = false, false
    rejected("A row whose live recipe changed cannot submit a stale recipe")
    liveMatch, resolveRow = true, false
    rejected("A recipe without an exact live row cannot submit")
    resolveRow, selected = true, row + 1
    rejected("A different selected row stays selected and does not craft")
    assert(selected == row + 1)
    selected, rareGear.learned = row, false
    rejected("An unlearned recipe cannot be submitted")
    rareGear.learned, rareGear.characterKey = true, "different-crafter"
    rejected("A saved alt's recipe cannot be submitted")
    rareGear.characterKey, rareGear.build = ns.state.characterKey, 99999
    rejected("A stale client-build record cannot be submitted")
    rareGear.build = ns.state.build
    spinnerChange = function() available = 2 end
    rejected("Reduced availability during native editbox validation blocks the stale count")
    available = 5
    spinnerChange = function() selected, stockFrame.selectedSkill = row + 1, row + 1 end
    rejected("A changed selected row during native editbox validation cannot craft")
    spinnerChange, selected, stockFrame.selectedSkill = nil, row, row

    active = livingElements
    assert(clients.ClassicVariableCraftReady(livingElements, row))
    rejected("Living Elements still requires one cast", livingElements.id, 2)
    assert(press(livingElements.id, 1) and #clicks == 2 and clicks[2].recipeID == livingElements.id
        and clicks[2].count == 1, "The verified single Living Elements action still uses the stock button")
end

do
    local wrath = {target = "classic", enchantingTarget = "classic", state = {characterKey = "wrath-crafter"}}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputGems", "Clients"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", wrath)
    end
    local client, row, spellID, itemID, perfectID = wrath.Clients, 2, 53834, 39911, 41438
    local oldBuild, oldBook, oldQuest, oldKnown, oldPlayerSpell =
        GetBuildInfo, C_SpellBook, C_QuestLog, IsSpellKnown, IsPlayerSpell
    local oldFrame, oldButton, oldInput, oldSelect, oldSelected, oldInfo =
        TradeSkillFrame, TradeSkillCreateButton, TradeSkillInputBox, TradeSkillFrame_SetSelection,
        GetTradeSkillSelectionIndex, GetTradeSkillInfo
    local oldRecipeLink, oldItemLink, oldNumMade, oldCooldown, oldCombat =
        GetTradeSkillRecipeLink, GetTradeSkillItemLink, GetTradeSkillNumMade, GetTradeSkillCooldown, InCombatLockdown
    local known, reward, foreign, linked, shownItem = false, false, false, true, itemID
    local stockMax, casts, selected, amount, build = 1, 0, row, 0, "63697"
    GetBuildInfo = function() return "3.4.5", build, "", 30405 end
    C_SpellBook = {IsSpellKnown = function(id) return known and (id == 55534 or id == 55790) end}
    C_QuestLog = {IsQuestFlaggedCompleted = function(id) return id == 12918 and reward end}
    IsSpellKnown, IsPlayerSpell, InCombatLockdown, GetTradeSkillCooldown = nil, nil, nil, nil
    GetTradeSkillRecipeLink = function(index)
        if index == row and linked then return "|Henchant:53834|h[Flashing Bloodstone]|h" end
    end
    GetTradeSkillItemLink = function(index)
        if index == row and shownItem then return ("|Hitem:%d|h[Bloodstone]|h"):format(shownItem) end
    end
    GetTradeSkillNumMade = function(index) if index == row then return 1, stockMax end end
    GetTradeSkillSelectionIndex = function() return selected end
    GetTradeSkillInfo = function() return "Flashing Bloodstone", "trivial", 3 end
    TradeSkillFrame = {selectedSkill = row, IsShown = function() return true end}
    TradeSkillFrame_SetSelection = function(index) selected, TradeSkillFrame.selectedSkill = index, index end
    TradeSkillCreateButton = {IsEnabled = function() return true end, Click = function() casts = casts + 1 end}
    TradeSkillInputBox = {SetNumber = function(_, value) amount = value end, GetNumber = function() return amount end}
    wrath.Catalog = {
        IsForeignSession = function() return foreign end,
        ResolveLive = function() return row end,
        MatchLegacyLive = function(_, index) return index == row end,
        ReadConstraints = function() return {} end,
    }
    client.CurrentProfessionID = function() return 755 end
    client.GetCraftBagCapacity = function(_, _, batch) return batch end
    local recipe = {id = "legacy:spell:53834", legacy = true, legacySpellID = spellID, professionId = 755,
        characterKey = "wrath-crafter", learned = true, completeness = "complete", outputKind = "item", outputItemID = itemID,
        yield = 1, yieldMax = 1, reagents = {{itemID = 36917, quantity = 1}}}
    local task = {recipeId = recipe.id, professionId = 755, outputKind = "item", outputItemID = itemID,
        yield = 1, executions = 1, inputs = {{itemID = 36917, quantity = 1}}}
    local live = assert(client.Resolve(task, recipe))
    assert(wrath.CraftOutput.IsVariableRecipe(recipe) and live.index == row and live.maxYield == 1
        and live.outputProfile.source == "gem-perfection", "The actual inactive proof authorizes an exact normal cut")
    local function rejects()
        local current, reason = client.RevalidateCraft(task, live)
        assert(not current and reason == wrath.L.clients.staleYield)
    end
    reward = true
    rejects()
    reward, shownItem = false, perfectID
    rejects()
    shownItem = nil
    rejects()
    shownItem, linked = itemID, false
    rejects()
    linked, stockMax = true, 2
    rejects()
    stockMax, foreign = 1, true
    rejects()
    foreign = false
    recipe.outputProfile, build = live.outputProfile, "63698"
    assert(not wrath.CraftOutput.IsVariableRecipe(recipe))
    rejects()
    build = "63697"
    local ok, reason, phase = client.Craft(task, live, 1, function() known = true end)
    assert(not ok and reason == wrath.L.clients.staleYield and phase == "not_submitted" and casts == 0,
        "Gem Perfection learned during intent recording prevents the queued stock Create")
    known = false
    assert(client.Craft(task, live, 1, function() return true end) and casts == 1,
        "The verified inactive cut can use the native Create path")

    GetBuildInfo, C_SpellBook, C_QuestLog, IsSpellKnown, IsPlayerSpell =
        oldBuild, oldBook, oldQuest, oldKnown, oldPlayerSpell
    TradeSkillFrame, TradeSkillCreateButton, TradeSkillInputBox, TradeSkillFrame_SetSelection,
        GetTradeSkillSelectionIndex, GetTradeSkillInfo = oldFrame, oldButton, oldInput, oldSelect, oldSelected, oldInfo
    GetTradeSkillRecipeLink, GetTradeSkillItemLink, GetTradeSkillNumMade, GetTradeSkillCooldown, InCombatLockdown =
        oldRecipeLink, oldItemLink, oldNumMade, oldCooldown, oldCombat
end

print("client action and availability tests passed")
