local FC = {enchantingTarget = "forever", state = {ready = true, characterKey = "player", build = 16001},
    Clients = {IsEnchantingOpen = function() return true end}}
local listeners, receipt, receiptJob = {}
local requirementConfirmations = {}
function FC:On(signal, callback) listeners[signal] = callback end
function FC:Emit(signal, message, job, token)
    if signal == "ENCHANT_APPLICATION_CHANGED" then receipt, receiptJob = message, job end
    if signal == "CLASSIC_REQUIREMENT_ATTEMPT" then
        assert(job == nil)
        requirementConfirmations[#requirementConfirmations + 1] = {recipeID = message, token = token}
    end
end
local events, timers = {}, {}
function CreateFrame()
    return {
        RegisterEvent = function(_, event) events[event] = true end,
        RegisterUnitEvent = function(_, event, unit) assert(unit == "player"); events[event] = true end,
        SetScript = function(_, script, callback) assert(script == "OnEvent"); events.fire = callback end,
    }
end
C_Timer = {After = function(delay, callback) timers[#timers + 1] = {delay = delay, callback = callback} end}
local function fire(event, ...)
    assert(events[event], event .. " must be registered")
    events.fire(nil, event, ...)
end
local function runTimers(delay)
    for index = #timers, 1, -1 do
        if timers[index].delay == delay then table.remove(timers, index).callback() end
    end
end

for _, file in ipairs({"Locale", "Queue", "Enchanting"}) do
    assert(loadfile("FluxCraft/" .. file .. ".lua"))("FluxLogistics", FC)
end
local enchant, queue, L = FC.Enchanting, FC.Queue, FC.L.enchanting
local dustID, spellID = 10940, 7420
local recipe = {id = spellID, recipeID = spellID, outputKind = "enchant", learned = true, name = "Enchant Chest",
    enchantSlots = {INVTYPE_CHEST = true}, reagents = {{itemID = dustID, quantity = 2}}}
local carried = 4
FC.InventoryAdapter = {Count = function(id) assert(id == dustID); return carried end,
    GetStatus = function() return {reliable = true} end}

local function makePlan()
    return {status = "ready", revision = "queued-enchants:" .. queue.GetRevision(), rootRecipeId = spellID, outputKind = "enchant",
        goal = {intent = "additional", outputKind = "enchant"}, summary = {requested = 2, output = 2},
        tree = {children = {{itemID = dustID, ownedUsed = 4}}}, requirements = {}, allocations = {},
        tasks = {{kind = "enchant", taskId = "effect", recipeId = spellID, professionId = 333,
            outputKind = "enchant", executions = 2, yield = 1, outputQuantity = 2, allocations = {},
            inputs = {{itemID = dustID, quantity = 4}}}},
    }
end
assert(queue.Initialize({}))
local job = assert(queue.Accept(makePlan(), makePlan))
local task = queue.GetEnchantTask(job)

local function gear(guid, effect)
    return {scope = "equipment", equipLoc = "INVTYPE_CHEST", slot = 5, itemID = 10001, guid = guid,
        link = "|Hitem:10001:" .. effect .. ":0:1|h[Test Chest]|h"}
end
local current = gear("selected-first", 0)
local submissions = 0
FC.Clients = {
    ReadEnchantTarget = function() return current end,
    Enchant = function(actualRecipe, target, _, actualJob)
        assert(actualRecipe == recipe and actualJob == job and target == current)
        submissions = submissions + 1
        return true, nil, "native_target"
    end,
}

local function start()
    local preview = assert(enchant.Preview(recipe, current, job))
    assert(preview.ready)
    local started, message, phase = enchant.Apply(preview, current, job)
    assert(started and message == L.nativeTarget and phase == "native_target" and enchant.IsApplying())
    assert(not enchant.Apply(preview, current, job), "only one native application can be pending")
    runTimers(0)
end

start()
fire("UNIT_SPELLCAST_SENT", "party1", "Other player", "Cast-interrupted", spellID)
fire("UNIT_SPELLCAST_SENT", "player", "Other spell", "Cast-other", 7418)
fire("UNIT_SPELLCAST_SENT", "player", "Own slot", "Cast-interrupted", spellID)
fire("UNIT_SPELLCAST_FAILED", "player", "Cast-other", spellID)
assert(enchant.IsApplying() and task.completedExecutions == 0)
fire("UNIT_SPELLCAST_INTERRUPTED", "player", "Cast-interrupted", spellID)
assert(not enchant.IsApplying() and receipt == L.interrupted and receiptJob == job
    and task.completedExecutions == 0 and queue.VisibleOutstandingOutput(job) == 2,
    "interrupting an owned enchant permits retry without consuming a queued application")

start()
fire("UNIT_SPELLCAST_START", "player", "Cast-first", spellID)
UnitCastingInfo = function() return nil, nil, nil, 1000, 4000, nil, "Cast-first", nil, spellID end
local activeCast = assert(enchant.GetActiveBatch())
assert(activeCast.job == job and activeCast.task == task and activeCast.cast.endTimeMs == 4000
    and activeCast.secondsPerCraft == 3 and activeCast.completed == 0)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-other", spellID)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-first", spellID)
assert(enchant.GetActiveBatch().waiting and enchant.GetActiveBatch().completed == 1)
current, carried = gear("wrong-identical-item", 15), 2
fire("PLAYER_EQUIPMENT_CHANGED", 5)
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = true, itemGUID = "wrong-identical-item"})
assert(enchant.IsApplying() and task.completedExecutions == 0,
    "matching spell and reagents cannot credit an enchant to a different same-link target")
current, carried = gear("selected-first", 15), 3
fire("PLAYER_EQUIPMENT_CHANGED", 5)
assert(enchant.IsApplying() and task.completedExecutions == 0, "link-only evidence requires the exact reagent delta")
carried = 2
listeners.INVENTORY_CHANGED()
assert(not enchant.IsApplying() and receipt == L.confirmed and receiptJob == job
    and task.completedExecutions == 1 and queue.VisibleOutstandingOutput(job) == 1)

current = gear("selected-second", 15)
start()
fire("UNIT_SPELLCAST_SENT", "player", "Own slot", "Cast-second", spellID)
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = false, itemGUID = "selected-second"})
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-second", spellID)
assert(enchant.IsApplying() and task.completedExecutions == 1,
    "an ordinary craft receipt cannot confirm an enchant to the same target")
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = true, itemGUID = "selected-second"})
assert(not enchant.IsApplying() and receipt == L.confirmed and task.completedExecutions == 2
    and job.status == "complete" and #queue.GetOpenJobs() == 0 and carried == 2,
    "an exact native enchant receipt handles an unchanged link and refunded reagents")
runTimers(60)
assert(receipt == L.confirmed and submissions == 3 and task.completedExecutions == 2,
    "timeouts for settled attempts cannot replay or overwrite the result")

current, carried = gear("selected-for-reapply", 15), 4
job = assert(queue.Accept(makePlan(), makePlan))
FC.Clients.Enchant = function(_, target)
    assert(target == current)
    return true, nil, "submitted", true
end
assert(enchant.Apply(enchant.Preview(recipe, current, job), current, job))
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-same-effect", spellID)
assert(enchant.IsApplying() and queue.VisibleOutstandingOutput(job) == 2)
carried = 2
fire("BAG_UPDATE_DELAYED")
assert(not enchant.IsApplying() and queue.VisibleOutstandingOutput(job) == 1,
    "exact owned slot application and spent reagents verify a re-enchant without a changed link or modern receipt")

local targeting = false
SpellIsTargeting = function() return targeting end
FC.Clients.ReadEnchantTarget = function() error("an unbound application cannot inspect or select gear") end
local function startUnbound(knownRecipe, order)
    FC.Clients.Enchant = function(actualRecipe, target, _, actualJob)
        assert(actualRecipe == knownRecipe and target == nil and actualJob == order)
        targeting = true
        return true, nil, "native_target"
    end
    local started, message, phase = enchant.Apply(enchant.Preview(knownRecipe, nil, order), nil, order)
    assert(started and phase == "native_target" and type(L.nativeChooseTarget) == "string"
        and message == L.nativeChooseTarget and enchant.IsApplying())
    runTimers(0)
end

startUnbound(recipe, job)
fire("CURRENT_SPELL_CAST_CHANGED")
runTimers(0.3)
assert(enchant.IsApplying() and queue.VisibleOutstandingOutput(job) == 1,
    "opening the native cursor without choosing gear does not count an application")
targeting = false
fire("CURRENT_SPELL_CAST_CHANGED")
runTimers(0.3)
assert(not enchant.IsApplying() and receipt == L.interrupted and queue.VisibleOutstandingOutput(job) == 1,
    "the player can cancel the native cursor and retry the same application")

startUnbound(recipe, job)
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = true, itemGUID = "unrelated-gear"})
targeting = false
fire("CURRENT_SPELL_CAST_CHANGED")
fire("UNIT_SPELLCAST_SENT", "player", "Manually selected gear", "Cast-manual", spellID)
runTimers(0.3)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-manual", spellID)
assert(enchant.IsApplying() and queue.VisibleOutstandingOutput(job) == 1,
    "a receipt before binding the cast and success alone do not credit the manual application")
carried = 1
fire("BAG_UPDATE_DELAYED")
assert(enchant.IsApplying() and queue.VisibleOutstandingOutput(job) == 1)
carried = 0
fire("BAG_UPDATE_DELAYED")
assert(not enchant.IsApplying() and receipt == L.confirmed and job.status == "complete",
    "a matching successful cast and exact spent reagents settle the native manual application")

local noCost = {id = 7419, recipeID = 7419, outputKind = "enchant", learned = true, name = "No-cost Enchant",
    enchantSlots = {INVTYPE_CHEST = true}, reagents = {}}
local noCostPlan = makePlan()
noCostPlan.rootRecipeId, noCostPlan.tasks[1].recipeId = noCost.id, noCost.id
noCostPlan.tree.children, noCostPlan.tasks[1].inputs = {}, {}
local noCostOrder = assert(queue.Accept(noCostPlan, function() return noCostPlan end))
startUnbound(noCost, noCostOrder)
targeting = false
fire("UNIT_SPELLCAST_START", "player", "Cast-no-cost", noCost.id)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-no-cost", noCost.id)
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = false})
assert(enchant.IsApplying() and queue.VisibleOutstandingOutput(noCostOrder) == 2,
    "an empty reagent list cannot confirm a native manual application by itself")
fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", {isEnchant = true})
assert(not enchant.IsApplying() and receipt == L.confirmed and queue.VisibleOutstandingOutput(noCostOrder) == 1,
    "a matching success and subsequent native enchant receipt confirm the unbound result without a reagent delta")

do
    assert(#requirementConfirmations == 0, "modern enchant applications do not emit legacy station evidence")
    FC.target, FC.enchantingTarget = "era", "era"
    local legacy = {id = "legacy:spell:" .. spellID, legacySpellID = spellID, legacy = true, legacyCraft = true,
        outputKind = "enchant", learned = true, name = recipe.name, enchantSlots = recipe.enchantSlots, reagents = recipe.reagents}
    local context, replacement = {}, {}
    local selectionContext = context
    FC.UI = {GetClassicRequirementContext = function(id)
        assert(id == legacy.id, "legacy application requests the displayed recipe's station context")
        return selectionContext
    end}
    current, carried = gear("selected-legacy", 0), 4
    FC.Clients.ReadEnchantTarget = function() return current end
    FC.Clients.Enchant = function(actual, target, _, order)
        assert(actual == legacy and target == current and order == nil)
        return true, nil, "native_target"
    end
    assert(enchant.Apply(enchant.Preview(legacy, current), current))
    runTimers(0)
    selectionContext = replacement
    fire("UNIT_SPELLCAST_SENT", "player", "Own slot", "Cast-legacy-confirm", spellID)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Other cast", spellID)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-legacy-confirm", spellID)
    assert(enchant.IsApplying() and #requirementConfirmations == 0,
        "even a matching cast cannot confirm a station before the enchant application is verified")
    current, carried = gear("wrong-legacy-target", 15), 2
    fire("BAG_UPDATE_DELAYED")
    assert(enchant.IsApplying() and #requirementConfirmations == 0,
        "reagents spent on an unrelated target cannot qualify the selected enchant")
    current = gear("selected-legacy", 15)
    fire("PLAYER_EQUIPMENT_CHANGED", 5)
    assert(not enchant.IsApplying() and receipt == L.confirmed and #requirementConfirmations == 1
        and requirementConfirmations[1].recipeID == legacy.id and requirementConfirmations[1].token == context,
        "only the verified legacy application carries its original station context")
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-legacy-confirm", spellID)
    runTimers(60)
    assert(#requirementConfirmations == 1, "duplicate successes and elapsed timers do not repeat station evidence")
end

print("enchanting application tests passed")
