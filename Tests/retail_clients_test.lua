local FC = {target = "retail", enchantingTarget = "retail", state = {characterKey = "retail-fixture", build = 120105}}
FC.state.catalogBuildStore = {professions = {}}
for _, module in ipairs({"Locale", "AdaptersInventory", "CraftOutput", "CraftOutputModern", "Catalog", "Clients"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end

local ordinaryID, qualityID, materialID = 1001, 1002, 2001
local base = {professionID = 171, professionName = "Alchemy"}
local child = {professionID = 2871, parentProfessionID = base.professionID, skillLevel = 42, maxSkillLevel = 100,
    sourceCounter = 71}
local info = {
    [ordinaryID] = {recipeID = ordinaryID, name = "Unranked reagent", learned = true,
        supportsQualities = false, supportsCraftingStats = true},
    [qualityID] = {recipeID = qualityID, name = "Quality-selected reagent", learned = true,
        supportsQualities = true, supportsCraftingStats = true},
}
local schematic = {
    [ordinaryID] = {outputItemID = 3001, quantityMin = 2, quantityMax = 2, recipeType = 1,
        reagentSlotSchematics = {{slotIndex = 1, dataSlotIndex = 10, dataSlotType = 1,
            reagentType = 1, quantityRequired = 2, reagents = {{itemID = materialID}}}}},
    [qualityID] = {outputItemID = 3002, quantityMin = 1, quantityMax = 1, recipeType = 1,
        reagentSlotSchematics = {{slotIndex = 1, dataSlotIndex = 10, dataSlotType = 2,
            reagentType = 1, quantityRequired = 2, reagents = {{itemID = materialID}, {itemID = 2002}}}}},
}
local changing, foreign, localMode, shown = false, false, true, true
local selected, openedRecipe, openedProfession, remainingCasts, spinner = nil, nil, nil, 0, 0
local shownFn = function() return shown end
local transaction = {}
ProfessionsFrame = {IsShown = shownFn, CraftingPage = {
    IsShown = shownFn,
    SchematicForm = {GetRecipeInfo = function() return selected end, GetTransaction = function() return transaction end},
    CreateButton = {IsShown = shownFn, IsEnabled = function() return true end},
    CreateMultipleInputBox = {IsEnabled = function() return true end,
        GetValue = function() return spinner end, SetValue = function(_, value) spinner = value end},
    GetCraftableCount = function() return 7 end,
}}
Enum = {
    TradeskillRecipeType = {Item = 1},
    CraftingReagentType = {Basic = 1},
    TradeskillSlotDataType = {Reagent = 1, ModifiedReagent = 2, Currency = 3},
}
Professions = {InLocalCraftingMode = function() return localMode end}
C_TradeSkillUI = {
    IsTradeSkillReady = function() return true end,
    IsDataSourceChanging = function() return changing end,
    IsTradeSkillLinked = function() return foreign end,
    GetChildProfessionInfo = function() return child end,
    GetBaseProfessionInfo = function() return base end,
    GetRecipeInfo = function(id) return info[id] end,
    GetProfessionInfoByRecipeID = function(id) if info[id] then return child end end,
    GetRecipeSchematic = function(id) return schematic[id] end,
    GetCraftingOperationInfo = function() return nil end,
    OpenRecipe = function(id) openedRecipe = id end,
    OpenTradeSkill = function(id) openedProfession = id; return true end,
    GetRemainingRecasts = function() return remainingCasts end,
    GetCraftableCount = function() return 7 end,
    CraftRecipe = function() error("Retail queue must await the physical native click") end,
}
GetProfessions = function() return 1, 2 end
GetProfessionInfo = function(index)
    if index == 1 then return "Alchemy", nil, 42, 100, nil, nil, 171 end
    return "Mining", nil, 39, 100, nil, nil, 186
end
Flux = {Inventory = {Professions = {ListCachedRecipes = function(id)
    assert(id == 171)
    return {{recipeID = ordinaryID, skillLineID = 171}, {recipeID = qualityID, skillLineID = 171}}, "complete"
end}}}

local clients, catalog = FC.Clients, FC.Catalog
local profession, session = clients.CurrentProfessionID()
assert(profession == 171 and session == 71)
assert(clients.ListProfessions()[2].opensTradeSkill, "Retail Mining can have native refining recipes")
assert(clients.SwitchProfession(197) and openedProfession == 197)
assert(catalog.Refresh())
local ordinary, quality = catalog.Get(ordinaryID), catalog.Get(qualityID)
assert(ordinary and ordinary.completeness == "complete" and ordinary.yield == 2 and ordinary.outputProfile.bonusKnown == false)
assert(quality and quality.completeness == "partial" and quality.nativePreview and quality.outputItemID == 3002)
local rank, maximum = clients.GetRecipeSkillProgress(ordinary)
assert(rank == 42 and maximum == 100)

local task = {recipeId = ordinaryID, professionId = 171, outputKind = "item", outputItemID = ordinary.outputItemID,
    executions = 3, yield = 2, inputs = {{itemID = materialID, quantity = 6}}}
local live = assert(clients.Resolve(task, ordinary))
assert(live.kind == "retail" and live.singleResult == true and live.uncappedYield == true and live.maxYield == 2)
assert(clients.UsesNativeCraftHandoff() and not clients.CanDispatchQueuedCraft(live))
assert(not clients.Resolve(task, quality), "the queue cannot execute a different output variant")

do
    local variableID, fixedID, crystal, fractured = 169092, 178241, 113588, 115504
    local priorBase, priorChild, priorGetProfessionInfo = base, child, GetProfessionInfo
    local provider = Flux.Inventory.Professions
    local priorListCachedRecipes = provider.ListCachedRecipes
    base = {professionID = 333, professionName = "Enchanting"}
    child = {professionID = 2488, parentProfessionID = 333, sourceCounter = 72}
    GetProfessionInfo = function(index)
        if index == 1 then return "Enchanting", nil, 100, 100, nil, nil, 333 end
        return priorGetProfessionInfo(index)
    end
    provider.ListCachedRecipes = function(id)
        assert(id == 333)
        return {{recipeID = variableID, skillLineID = 333, outputItemID = crystal},
            {recipeID = fixedID, skillLineID = 333, outputItemID = crystal}}, "complete"
    end
    info[variableID] = {recipeID = variableID, name = "Temporal Crystal", learned = true}
    info[fixedID] = {recipeID = fixedID, name = "Temporal Crystal", learned = true}
    schematic[variableID] = {outputItemID = crystal, quantityMin = 1, quantityMax = 1, recipeType = 1,
        reagentSlotSchematics = schematic[ordinaryID].reagentSlotSchematics}
    schematic[fixedID] = schematic[variableID]

    local stale = {id = variableID, recipeID = variableID, professionId = 333, name = "Temporal Crystal",
        learned = true, completeness = "complete", outputKind = "item", outputItemID = crystal,
        outputLink = "|Hitem:113588|h[Temporal Crystal]|h", yield = 1, yieldMin = 1, yieldMax = 1,
        reagents = {{itemID = materialID, quantity = 2}}, revision = 2}
    local store = FC.state.catalogBuildStore
    store.professions["333"] = {id = 333, name = "Enchanting", observed = true, recipesById = {[variableID] = stale}}
    store.revision = (store.revision or 0) + 1
    local oldTask = {recipeId = variableID, professionId = 333, outputKind = "item", outputItemID = crystal,
        yield = 1, executions = 1, inputs = stale.reagents}
    local queued, reason = clients.Resolve(oldTask, stale)
    assert(not queued and reason == FC.L.clients.special, "a saved fixed-item task cannot execute a variable recipe")
    assert(catalog.Get(variableID).outputKind == "special" and not catalog.Snapshot().byOutput[crystal]
        and stale.outputItemID == crystal, "reading a saved recipe excludes its nominal output without a write")
    catalog.RefreshStoredOutput()
    local migrated = store.professions["333"].recipesById[variableID]
    assert(migrated.revision == 3 and migrated.outputKind == "special" and migrated.completeness == "partial"
        and not migrated.outputItemID and not migrated.outputLink and not migrated.yield and migrated.reagents == stale.reagents)

    assert(catalog.Refresh())
    local variable, fixed = catalog.Get(variableID), catalog.Get(fixedID)
    assert(variable and variable.outputKind == "special" and variable.blocker == FC.L.catalog.nativeOnly
        and not variable.outputItemID and not variable.nativePreview)
    assert(fixed and fixed.outputKind == "item" and fixed.completeness == "complete"
        and fixed.outputItemID == crystal and #catalog.Snapshot().byOutput[crystal] == 1)
    assert(clients.OpenNativeCraftRecipe(variable) and openedRecipe == variableID)
    local page = ProfessionsFrame.CraftingPage
    selected, page.SchematicForm.recipeSchematic = info[variableID], schematic[variableID]
    local _, selectedVariable = catalog.GetNativePrioritySelection(page)
    assert(selectedVariable.id == variableID and selectedVariable.outputKind == "special" and not selectedVariable.outputItemID)

    local function item(id) return {kind = "item", id = id, quantity = 1} end
    catalog.RecordVariableCraftOutput(variableID, {item(113261), item(113264)})
    catalog.RecordVariableCraftOutput(variableID, {item(crystal), item(crystal)})
    catalog.RecordVariableCraftOutput(variableID, {item(crystal), item(54464)})
    assert(not catalog.GetLastVariableCraftOutput(variableID), "side-only, duplicate and foreign outputs are rejected")
    catalog.RecordVariableCraftOutput(variableID, {item(113261), item(fractured), item(crystal)})
    local receipt = assert(catalog.GetLastVariableCraftOutput(variableID))
    assert(#receipt.outputs == 3 and receipt.outputs[2].id == fractured and receipt.outputs[3].id == crystal)
    assert(not catalog.RecordCraftOutput(variableID, crystal, fractured, 1))
    store.craftOutcomes = {[variableID] = {outputItemID = crystal, itemID = crystal, quantity = 1}}
    assert(not catalog.GetLastCraftOutput(variableID, crystal), "an old fixed receipt cannot supply a variable recipe")
    local oldQualities, oldLevels, previousGet = store.recipeQualities, store.recipeLevels, catalog.Get
    local rankedID, levelID = ("quality:%d:902"):format(variableID), ("level:%d:2"):format(variableID)
    local ranked = {recipeID = variableID, professionId = 333, qualityID = 902, craftingQuality = 2,
        outputItemID = crystal, outputLink = stale.outputLink, characterKey = FC.state.characterKey, build = FC.state.build}
    local leveled = {recipeID = variableID, professionId = 333, recipeLevel = 2,
        outputItemID = crystal, outputLink = stale.outputLink, characterKey = FC.state.characterKey, build = FC.state.build}
    store.recipeQualities, store.recipeLevels = {[rankedID] = ranked}, {[levelID] = leveled}
    store.revision = store.revision + 1
    assert(not catalog.Get(rankedID) and not catalog.Get(levelID), "an old exact alias cannot shadow a variable recipe")
    local key = assert(FC.InventoryAdapter.CraftVariantKey(crystal, stale.outputLink))
    local batchKey = ("quality:%d:2\031%s"):format(variableID, key)
    local oldBatches = store.nativeCraftBatches
    store.nativeCraftBatches = {[batchKey] = {craftingQuality = 2, outputItemID = crystal, outputVariantKey = key,
        quantity = 2, casts = 2, outputs = {{kind = "item", id = crystal, quantity = 2, craftingQuality = 2}}}}
    catalog.Get = function(id) if id == rankedID then return ranked end; return previousGet(id) end
    assert(not catalog.GetLastNativeCraftBatch(rankedID, crystal), "stale rank lookup cannot expose a fixed batch")
    catalog.Get, store.nativeCraftBatches = previousGet, oldBatches
    store.recipeQualities, store.recipeLevels = oldQualities, oldLevels
    store.revision = store.revision + 1
    catalog.RecordVariableCraftOutput(fixedID, {item(crystal)})
    assert(not catalog.GetLastVariableCraftOutput(fixedID), "a fixed recipe cannot receive a variable receipt")
    receipt.outputs[1].id = 54464
    assert(catalog.GetLastVariableCraftOutput(variableID).outputs[1].id == 113261)

    base, child, GetProfessionInfo = priorBase, priorChild, priorGetProfessionInfo
    provider.ListCachedRecipes = priorListCachedRecipes
    page.SchematicForm.recipeSchematic = nil
end

assert(clients.OpenNativeCraftRecipe(quality) and openedRecipe == qualityID)
selected, openedRecipe = info[ordinaryID], nil
assert(clients.OpenNativeCraftRecipe(ordinary) and openedRecipe == nil, "retain an already selected transaction")
assert(not clients.OpenNativeCraftRecipe({recipeID = ordinaryID, professionId = 197}))
assert(not clients.OpenNativeCraftRecipe({recipeID = ordinaryID, professionId = 171, characterKey = "other"}))
assert(clients.PrepareNativeCraftBatch(ordinaryID, 4) == 4 and spinner == 4)
remainingCasts = 3
local count, liveTransaction = clients.ReadNativeCraftRecasts(ordinaryID)
assert(count == 3 and liveTransaction == transaction)
ProfessionsFrame.CraftingPage.SchematicForm.isRecraft = true
assert(not clients.ReadNativeCraftRecasts(ordinaryID) and not clients.PrepareNativeCraftBatch(ordinaryID, 4))
ProfessionsFrame.CraftingPage.SchematicForm.isRecraft = nil

do
    local recipeID, product = 1003, 3003
    local page = ProfessionsFrame.CraftingPage
    local form = page.SchematicForm
    local selectedLevel, nativeProduct, canCraft, hardwareClick = 2, product, true, false
    local nativeCalls, entryCalls, defaultOperationCalls = 0, 0, 0
    local finished, failed, itemLink = nil, nil, "|Hitem:3003:45|h[Selected level]|h"
    local reagents = {{itemID = materialID, quantity = 2, slotIndex = 1}}
    local selectedAllocation = {{reagent = {itemID = materialID}, quantity = 2, dataSlotIndex = 10}}
    local liveSchematic = {recipeID = recipeID, outputItemID = product, recipeType = Enum.TradeskillRecipeType.Item,
        quantityMin = 2, quantityMax = 2, reagentSlotSchematics = schematic[ordinaryID].reagentSlotSchematics}
    local previousSchematic, previousOperation, previousCraft = C_TradeSkillUI.GetRecipeSchematic,
        C_TradeSkillUI.GetCraftingOperationInfo, C_TradeSkillUI.CraftRecipe
    local previousItem, previousTooltip, previousHook = C_Item, C_TooltipInfo, hooksecurefunc
    local exact = {id = "level:" .. recipeID .. ":2", recipeID = recipeID, recipeLevel = 2,
        outputItemID = product, outputLink = itemLink, characterKey = FC.state.characterKey, professionId = 171,
        outputKind = "item", learned = true, completeness = "complete", yield = 2, yieldMax = 2,
        reagentChoices = {{reagents = reagents}}}
    local exactTask = {recipeId = exact.id, nativeRecipeID = recipeID, recipeLevel = 2,
        professionId = 171, outputKind = "item", outputItemID = product, yield = 2, executions = 3,
        reagentChoice = exact.reagentChoices[1], inputs = {{itemID = materialID, quantity = 6}}}
    info[recipeID] = {recipeID = recipeID, name = "Level-aware recipe", learned = true, unlockedRecipeLevel = 2,
        supportsQualities = false, supportsCraftingStats = false, canCreateMultiple = true}
    selected, form.recipeSchematic, remainingCasts = info[recipeID], liveSchematic, 0
    form.GetCurrentRecipeLevel = function() return selectedLevel end
    transaction.GetRecipeID = function() return recipeID end
    transaction.GetRecipeSchematic = function() return form.recipeSchematic end
    transaction.HasRecraftAllocation = function() return false end
    transaction.GetAllocationItemGUID = function() end
    transaction.HasMetAllRequirements = function() return canCraft end
    transaction.CreateReagentInfoTbl = function() return selectedAllocation end
    transaction.CreateCraftingReagentInfoTbl = function() return {} end
    C_TradeSkillUI.GetRecipeSchematic = function(id, recraft, level)
        if id ~= recipeID then return previousSchematic(id, recraft, level) end
        assert(recraft == false and level == selectedLevel, "no default schematic may prove a level")
        return liveSchematic
    end
    C_TradeSkillUI.GetCraftingOperationInfo = function()
        defaultOperationCalls = defaultOperationCalls + 1
    end
    C_TradeSkillUI.CraftRecipe = function(id, amount, _, level)
        assert(hardwareClick and id == recipeID and amount == 2)
        assert(level == 2 or level == 1)
        nativeCalls = nativeCalls + 1
        canCraft = false
    end
    C_Item = {GetItemMaxStackSizeByID = function(id) assert(id == product); return 20 end}
    Enum.TooltipDataType = {Item = 0}
    C_TooltipInfo = {GetRecipeResultItem = function(id, _, allocation, level)
        assert(id == recipeID and not allocation and level == selectedLevel)
        return {type = 0, id = nativeProduct, hyperlink = itemLink}
    end}
    Flux.Inventory.Containers = {GetCarriedBagIDs = function() return {0} end,
        IsReagentBag = function() return false end, IsKeyringBag = function() return false end}
    Flux.Container = {GetNumFreeSlots = function() return 5 end}
    page.SetOverrideCastBarActive = function() end
    page.CreateInternal = function(self, id, amount, level)
        self:SetOverrideCastBarActive(true)
        C_TradeSkillUI.CraftRecipe(id, amount, {}, level)
    end
    hooksecurefunc = function(object, method, callback)
        local original = assert(object[method])
        object[method] = function(...)
            original(...)
            callback(...)
        end
    end
    local function attempted(count, reason) finished, failed = count, reason end
    local function enter() entryCalls = entryCalls + 1 end
    local function press(level)
        hardwareClick = true
        page:CreateInternal(recipeID, 2, level)
        hardwareClick = false
        canCraft = true
    end

    local leveled = assert(clients.Resolve(exactTask, exact))
    assert(leveled.recipeID == recipeID and leveled.recipeLevel == 2 and leveled.recipe == exact
        and leveled.choice == reagents and leveled.maxYield == 2 and not leveled.singleResult)
    assert(not clients.CanDispatchQueuedCraft(leveled))
    assert((clients.ReadNativeCraftRecasts(recipeID, 2)) == 0
        and not clients.ReadNativeCraftRecasts(recipeID, 1) and not clients.ReadNativeCraftRecasts(recipeID))
    local started, _, phase, maximum = clients.Craft(exactTask, leveled, 2, attempted, enter)
    assert(started and phase == "native_click" and maximum == 2 and nativeCalls == 0)
    assert(clients.PrepareNativeCraftBatch(recipeID, 2, 2) == 2 and spinner == 2
        and not clients.PrepareNativeCraftBatch(recipeID, 2, 1), "prepare only the exact selected level")
    press(2)
    assert(finished == 2 and not failed and nativeCalls == 1 and entryCalls == 1,
        "accept only the stock click and retain proof if the click consumed the last reagent")

    assert(clients.Craft(exactTask, leveled, 2, attempted, enter))
    press(1)
    assert(not finished and failed and nativeCalls == 2,
        "the physical stock action can proceed but cannot pay the wrong queued level")
    selectedLevel = 1
    assert(not clients.Resolve(exactTask, exact) and not clients.RevalidateCraft(exactTask, leveled)
        and not clients.PrepareNativeCraftBatch(recipeID, 2, 2), "no automatic switch to the task's chosen level")
    selectedLevel = 2
    assert(clients.Craft(exactTask, leveled, 2, attempted, enter))
    selectedLevel = 1
    press(2)
    assert(not finished and failed and nativeCalls == 3, "the level must still match at the native entry")
    selectedLevel = 2
    selectedAllocation[1].quantity = 1
    assert(not clients.Resolve(exactTask, exact), "the current allocated quantities must match the accepted slots")
    selectedAllocation[1].quantity = 2
    liveSchematic.quantityMin, liveSchematic.quantityMax = 3, 3
    assert(not clients.Resolve(exactTask, exact), "the current level's guaranteed minimum can require a new plan")
    liveSchematic.quantityMin, liveSchematic.quantityMax = 2, 2
    exactTask.nativeRecipeID = ordinaryID
    assert(not clients.Resolve(exactTask, exact), "the accepted native base recipe must also match")
    exactTask.nativeRecipeID = recipeID
    exactTask.actorKey = "another-crafter"
    assert(not clients.Resolve(exactTask, exact), "a locally selected recipe cannot execute another crafter's task")
    exactTask.actorKey, exact.build = nil, FC.state.build - 1
    assert(not clients.Resolve(exactTask, exact), "a previous client build cannot prove the selected level")
    exact.build = FC.state.build
    itemLink = "|Hitem:3003:9|h[Different item variant]|h"
    assert(not clients.Resolve(exactTask, exact), "the accepted exact item link cannot change under the same item ID")
    itemLink = exact.outputLink
    info[recipeID].supportsQualities = true
    assert(not clients.Resolve(exactTask, exact), "level plus quality stays in the native-only path")
    info[recipeID].supportsQualities = false
    foreign = true
    assert(not clients.Resolve(exactTask, exact), "a foreign profession does not lend a selected level")
    foreign = false
    assert(defaultOperationCalls == 0, "default-level operation stats cannot qualify a native level")
    selected, form.recipeSchematic, form.GetCurrentRecipeLevel = info[ordinaryID], nil, nil
    C_TradeSkillUI.GetRecipeSchematic, C_TradeSkillUI.GetCraftingOperationInfo, C_TradeSkillUI.CraftRecipe =
        previousSchematic, previousOperation, previousCraft
    C_Item, C_TooltipInfo, hooksecurefunc = previousItem, previousTooltip, previousHook
end

do
    local product, overrideID, rank = 3002, 902, 2
    local nativeID = qualityID
    local rankedID = ("quality:%d:%d"):format(nativeID, overrideID)
    local outputLink = "|Hitem:3002:0:0:0:0:0:0:0:80:62:13:1:902|h[Selected quality]|h"
    local key = assert(FC.InventoryAdapter.CraftVariantKey(product, outputLink))
    local oldPage, oldHook = ProfessionsFrame.CraftingPage, hooksecurefunc
    local oldGetOperation, oldGetOutput, oldGetQuality = C_TradeSkillUI.GetCraftingOperationInfo,
        C_TradeSkillUI.GetRecipeOutputItemData, C_TradeSkillUI.GetItemCraftedQualityByItemInfo
    local oldQualityIDs = info[nativeID].qualityIDs
    info[nativeID].qualityIDs = {701, overrideID}
    local liveSchematic = schematic[nativeID]
    liveSchematic.recipeID, liveSchematic.hasCraftingOperationInfo, liveSchematic.isRecraft = nativeID, true, false
    local concentration, requirementsMet = false, true
    local guaranteed, currentLink = overrideID, outputLink
    local modified = {{reagent = {itemID = materialID}, quantity = 1, dataSlotIndex = 10},
        {reagent = {itemID = 2002}, quantity = 1, dataSlotIndex = 10}}
    local allocations = {}
    for index, row in ipairs(modified) do
        allocations[index] = {GetQuantity = function() return row.quantity end, GetReagent = function() return row.reagent end}
    end
    local nativeCalls, entryCalls = 0, 0
    local liveTransaction = {
        GetRecipeID = function() return nativeID end, GetRecipeSchematic = function() return liveSchematic end,
        HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() end,
        IsApplyingConcentration = function() return concentration end, HasMetAllRequirements = function() return requirementsMet end,
        CreateReagentInfoTbl = function() return {} end, CreateCraftingReagentInfoTbl = function() return modified end,
        EnumerateAllocations = function(_, slot) assert(slot == 1); return ipairs(allocations) end,
    }
    local page = {IsShown = oldPage.IsShown, IsVisible = oldPage.IsShown, CreateButton = oldPage.CreateButton,
        CreateMultipleInputBox = oldPage.CreateMultipleInputBox, GetCraftableCount = oldPage.GetCraftableCount,
        SchematicForm = {IsVisible = oldPage.IsShown, GetRecipeInfo = function() return info[nativeID] end,
            recipeSchematic = liveSchematic,
            GetTransaction = function() return liveTransaction end},
        SetOverrideCastBarActive = function() end}
    ProfessionsFrame.CraftingPage = page
    hooksecurefunc = function(object, method, callback)
        local original = assert(object[method])
        object[method] = function(...) original(...); callback(...) end
    end
    C_TradeSkillUI.GetCraftingOperationInfo = function(id, reagents, target, apply)
        if id ~= nativeID then return end
        assert(reagents == modified and target == nil and apply == concentration)
        return {recipeID = id, isQualityCraft = true, craftingQuality = rank, guaranteedCraftingQualityID = guaranteed,
            bonusStats = {}}
    end
    C_TradeSkillUI.GetRecipeOutputItemData = function(id, reagents, target, override)
        assert(id == nativeID and reagents == modified and target == nil and override == overrideID)
        return {itemID = product, hyperlink = currentLink}
    end
    C_TradeSkillUI.GetItemCraftedQualityByItemInfo = function(link)
        if link == currentLink then return rank end
    end
    page.CreateInternal = function(self, id, amount)
        assert(id == nativeID and amount == 1)
        self:SetOverrideCastBarActive(true)
        nativeCalls, requirementsMet = nativeCalls + 1, false
    end

    local before = catalog.Snapshot()
    assert(before.recipesById[nativeID] == quality and not catalog.Get(rankedID))
    guaranteed = 701
    assert(not catalog.ObserveSelectedRecipeQuality(nativeID, overrideID) and catalog.Snapshot() == before,
        "a projected quality without the matching guaranteed quality cannot publish a recipe")
    guaranteed, concentration = overrideID, true
    assert(not catalog.ObserveSelectedRecipeQuality(nativeID, overrideID) and catalog.Snapshot() == before,
        "Concentration cannot publish an exact recipe for repeatable planning")
    concentration = false
    assert(not catalog.ObserveSelectedRecipeQuality(nativeID, 701) and catalog.Snapshot() == before)

    local ranked = assert(catalog.ObserveSelectedRecipeQuality(nativeID, overrideID))
    local after = catalog.Snapshot()
    assert(ranked.id == rankedID and ranked.recipeID == nativeID and ranked.qualityID == overrideID
        and ranked.craftingQuality == rank and ranked.outputItemID == product and ranked.outputLink == outputLink
        and ranked.outputVariantKey == key and key == "item:3002:0:0:0:0:0:0:0:::13:1:902"
        and ranked.characterKey == after.characterKey and ranked.build == after.build and ranked.yield == 1
        and after.recipesById[rankedID] == ranked and catalog.Get(rankedID) == ranked
        and after.recipesById[nativeID] == quality,
        "the local exact recipe alias keeps the normalized variant, rank and native identity")
    assert(after.learnedRecipeCounts["171"] == before.learnedRecipeCounts["171"]
        and #after.byOutput[product] == #before.byOutput[product],
        "the exact alias adds neither a learned row nor an automatic producer")
    for index, recipeID in ipairs(after.byOutput[product]) do
        assert(recipeID == before.byOutput[product][index] and recipeID ~= rankedID)
    end
    local choice = ranked.reagentChoices[1]
    assert(#ranked.reagentChoices == 1 and #choice.reagents == 2 and #ranked.reagents == 2)
    for index, row in ipairs(choice.reagents) do
        assert(row.slotIndex == 1 and row.dataSlotIndex == 10 and row.itemID == modified[index].reagent.itemID
            and row.quantity == 1 and ranked.reagents[index].itemID == row.itemID and ranked.reagents[index].quantity == 1,
            "both reagents in the same slot survive publication alongside their aggregate quantities")
    end
    assert(catalog.ObserveSelectedRecipeQuality(nativeID, overrideID) == ranked and catalog.Snapshot() == after,
        "a repeated identical observation preserves the published recipe and revision")

    local rankedTask = {recipeId = ranked.id, nativeRecipeID = nativeID, professionId = 171, outputKind = "item",
        outputItemID = product, outputVariantKey = key, qualityID = overrideID, craftingQuality = rank,
        executions = 2, yield = 1, reagentChoice = choice,
        inputs = {{itemID = materialID, quantity = 2}, {itemID = 2002, quantity = 2}}}
    local resolved = assert(clients.Resolve(rankedTask, ranked))
    assert(resolved.recipeID == nativeID and resolved.qualityID == overrideID and resolved.craftingQuality == rank
        and resolved.outputVariantKey == key and resolved.singleResult and #resolved.choice == 2,
        "multiple quality reagents in one slot can prove the exact accepted allocation")
    FC.target = "forever"
    local foreverRanked = assert(clients.Resolve(rankedTask, ranked))
    assert(foreverRanked.kind == "forever" and not clients.CanDispatchQueuedCraft(foreverRanked),
        "the same exact quality proof is qualified for a native press on Forever")
    FC.target = "retail"
    guaranteed = 701
    assert(not clients.Resolve(rankedTask, ranked), "the forecast rank must be the guaranteed native rank")
    guaranteed, concentration = overrideID, true
    assert(not clients.Resolve(rankedTask, ranked), "Concentration is outside the initial exact queue flow")
    concentration, currentLink = false, "|Hitem:3002:777|h[Different quality variant]|h"
    assert(not clients.Resolve(rankedTask, ranked), "same-item output links cannot substitute for the accepted variant")
    currentLink, modified[2].quantity = outputLink, 2
    assert(not clients.Resolve(rankedTask, ranked), "a changed allocation cannot prove the accepted per-slot input quantities")
    modified[2].quantity = 1

    local attempted, attemptProblem, verified, verifyProblem
    local function onAttempt(count, reason) attempted, attemptProblem = count, reason end
    local function onEntry(live, reason) verified, verifyProblem, entryCalls = live, reason, entryCalls + 1 end
    local ok, _, phase, maximum = clients.Craft(rankedTask, resolved, 2, onAttempt, onEntry)
    assert(ok and phase == "native_click" and maximum == 1 and nativeCalls == 0)
    assert(clients.PrepareNativeCraftBatch(nativeID, 2) == 1 and spinner == 1)
    page:CreateInternal(nativeID, 1)
    assert(attempted == 1 and not attemptProblem and verified and not verifyProblem and nativeCalls == 1 and entryCalls == 1,
        "a physical single craft uses the qualified pre-submission selection even if materials run out")
    requirementsMet = true
    assert(clients.Craft(rankedTask, resolved, 2, onAttempt, onEntry))
    guaranteed = 701
    assert(not clients.PrepareNativeCraftBatch(nativeID, 2))
    page:CreateInternal(nativeID, 1)
    assert(attempted == 1 and attemptProblem and not verified and verifyProblem and nativeCalls == 2,
        "a physical submission after the rank changes must be reported for review")
    ProfessionsFrame.CraftingPage, hooksecurefunc = oldPage, oldHook
    C_TradeSkillUI.GetCraftingOperationInfo, C_TradeSkillUI.GetRecipeOutputItemData,
        C_TradeSkillUI.GetItemCraftedQualityByItemInfo = oldGetOperation, oldGetOutput, oldGetQuality
    info[nativeID].qualityIDs = oldQualityIDs
end

do
    local itemID = ordinary.outputItemID
    local function link(bonus)
        return ("|Hitem:%d:0:0:0:0:0:0:0:80:62:13:1:%d|h[Selected variant]|h"):format(itemID, bonus)
    end
    local firstLink, secondLink, otherLink = link(101), link(102), link(103)
    local function record(level, selectedLink, quantity)
        local key = assert(FC.InventoryAdapter.CraftVariantKey(itemID, selectedLink))
        local receipt = assert(catalog.RecordCraftOutput(ordinaryID, itemID, itemID, quantity, nil, nil,
            {recipeLevel = level, outputVariantKey = key}))
        catalog.RecordNativeCraftBatch(ordinaryID, itemID, quantity * 2, 2, nil, level, key)
        assert(catalog.GetLastNativeCraftBatch(ordinaryID, itemID, level, selectedLink).quantity == quantity * 2)
        return receipt, key
    end
    local baseReceipt = assert(catalog.RecordCraftOutput(ordinaryID, itemID, itemID, 2))
    catalog.RecordNativeCraftBatch(ordinaryID, itemID, 4, 2)
    local first = record(1, firstLink, 3)
    local second, secondKey = record(2, secondLink, 5)
    local other, otherKey = record(2, otherLink, 7)
    assert(catalog.GetLastCraftOutput(ordinaryID, itemID) == baseReceipt
        and catalog.GetLastNativeCraftBatch(ordinaryID, itemID).quantity == 4,
        "Native level observations must never replace base recipe observations")
    assert(catalog.GetLastCraftOutput(ordinaryID, itemID, 1, firstLink) == first
        and catalog.GetLastCraftOutput(ordinaryID, itemID, 2, secondLink) == second
        and catalog.GetLastCraftOutput(ordinaryID, itemID, 2, otherLink) == other
        and catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 2, secondLink).quantity == 10,
        "Identical item IDs have independent receipts across recipe levels and hyperlinks")
    assert(not catalog.GetLastCraftOutput(ordinaryID, itemID, 2)
        and not catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 1, secondLink)
        and not catalog.RecordCraftOutput(ordinaryID, itemID, itemID, 9, nil, nil, {recipeLevel = 2})
        and not catalog.RecordCraftOutput(ordinaryID, itemID, itemID + 1, 9, nil, nil,
            {recipeLevel = 2, outputVariantKey = secondKey}),
        "Level-only observations and mismatched items cannot be used as proof")

    local alias = ("level:%d:2"):format(ordinaryID)
    local get = catalog.Get
    catalog.Get = function(id)
        if id == alias then return {recipeID = ordinaryID, recipeLevel = 2, outputItemID = itemID, outputLink = otherLink} end
        return get(id)
    end
    assert(catalog.GetLastCraftOutput(alias, itemID) == other
        and catalog.GetLastCraftOutput(alias, itemID, nil, secondKey) == second,
        "A queued link selects its original receipt even after the displayed level changes variant")
    catalog.Get = get

    local mixed = {
        {itemID = itemID, craftingQuality = 1, outputVariantKey = secondKey, quantity = 6, casts = 2},
        {itemID = itemID, craftingQuality = 2, outputVariantKey = otherKey, quantity = 4, casts = 1},
    }
    catalog.RecordNativeLeveledQualityBatch(ordinaryID, 2, 3, mixed)
    local batch = assert(catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 2, secondLink))
    local otherBatch = assert(catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 2, otherLink))
    assert(batch.mixedLevelQualities and batch.casts == 3 and batch.quantity == 10
        and batch.outputs[1].quantity == 6 and batch.outputs[2].quantity == 4
        and otherBatch.mixedLevelQualities and otherBatch.quantity == 10
        and not catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 2, firstLink),
        "A complete mixed batch preserves the per-rank totals under observed variants at its own level")
    mixed[2].casts, mixed[2].quantity = 2, 5
    catalog.RecordNativeLeveledQualityBatch(ordinaryID, 2, 3, mixed)
    assert(catalog.GetLastNativeCraftBatch(ordinaryID, itemID, 2, secondLink) == batch,
        "Inconsistent cast totals cannot replace a proved mixed batch")

    local store = FC.state.catalogBuildStore
    store.craftOutcomes[ordinaryID] = {recipeLevel = 2, outputItemID = itemID, itemID = itemID, quantity = 77}
    store.nativeCraftBatches[ordinaryID] = {recipeLevel = 2, outputItemID = itemID, quantity = 88, casts = 2}
    assert(not catalog.GetLastCraftOutput(ordinaryID, itemID) and not catalog.GetLastNativeCraftBatch(ordinaryID, itemID)
        and catalog.GetLastCraftOutput(ordinaryID, itemID, 2, secondLink) == second,
        "Older level observations stored under the base recipe cannot appear as exact or generic results")
end

foreign = true
assert(not clients.CurrentProfessionID() and not clients.OpenNativeCraftRecipe(ordinary) and not catalog.Refresh())
foreign, changing = false, true
assert(not clients.CurrentProfessionID() and not clients.SwitchProfession(197))
changing, localMode = false, false
assert(not clients.CurrentProfessionID())
localMode, shown = true, false
assert(not clients.CurrentProfessionID() and not clients.ReadNativeCraftRecasts(ordinaryID))

print("Retail catalog, exact native handoff and qualified craft outputs passed")
