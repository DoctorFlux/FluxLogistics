local FC = {target = "forever", name = "FluxLogistics", state = {characterKey = "A", build = 16001}}
_G.FluxCraft = FC
function FC:Emit() end
function FC:On() end
local function loadModule(name)
    assert(loadfile("FluxCraft/" .. name .. ".lua"))(FC.name, FC)
end

local lesser, greater, output = 11174, 11175, 900001
local effects = {[lesser] = 13739, [greater] = 13740}
C_Item = {GetItemSpell = function(id) return "Item use", effects[id] end}
loadModule("Locale")
loadModule("Essences")
loadModule("Planner")
local essences, planner = FC.Essences, FC.Planner

local function preview(material, required, prices, bags, auction, objective)
    local recipe = {id = 1, professionId = 333, characterKey = "A", outputKind = "item", outputItemID = output,
        learned = true, completeness = "complete", yield = 1, reagents = {{itemID = material, quantity = required}}}
    local quotes = {}
    for id, price in pairs(prices) do
        quotes[id] = {itemID = id, unitPrice = price, unit = "item", source = "test", estimate = true}
    end
    return planner.Preview({rootRecipeId = recipe.id, quantity = 1, characterKey = "A",
        catalog = {recipesById = {[recipe.id] = recipe}, byOutput = {[output] = {recipe.id}}},
        inventory = bags, auctionDepth = auction, quotes = quotes, objective = objective})
end

local function quantity(plan, itemID)
    local count = 0
    for _, requirement in ipairs(plan.requirements) do
        if requirement.itemID == itemID then count = count + requirement.quantity end
    end
    return count
end

effects[greater] = 1
local wrongEffect = preview(lesser, 30, {[lesser] = 5220, [greater] = 10000})
assert(#wrongEffect.tasks == 1 and quantity(wrongEffect, lesser) == 30, "unknown item use must never become a task")
effects[greater] = 13740

local split = preview(lesser, 30, {[lesser] = 5220, [greater] = 10000})
assert(split.summary.fullValue == 100000 and quantity(split, greater) == 10 and quantity(split, lesser) == 0)
assert(split.tree.children[1].sourceLabel == FC.L.Split and not split.diagnostics.cycle)

local direct = preview(lesser, 30, {[lesser] = 5220, [greater] = 16000})
assert(direct.summary.fullValue == 156600 and #direct.tasks == 1 and quantity(direct, lesser) == 30)

local rounded = preview(lesser, 4, {[lesser] = 5220, [greater] = 10000})
assert(math.abs(rounded.summary.fullValue - 20000 * 4 / 6) < 0.001 and rounded.summary.additionalCash == 20000
    and quantity(rounded, greater) == 2 and quantity(rounded, lesser) == 0)

local twoLesser = preview(lesser, 2, {[lesser] = 195, [greater] = 519})
assert(twoLesser.summary.fullValue == 346 and twoLesser.summary.additionalCash == 519
    and quantity(twoLesser, greater) == 1 and twoLesser.tree.children[1].essenceSpare == 1,
    "two lesser essences are valued at two thirds of the greater while the full purchase is queued")
local carried = preview(lesser, 2, {[lesser] = 100, [greater] = 519}, {[greater] = 1})
assert(carried.summary.fullValue == 346 and carried.summary.additionalCash == 0 and #carried.requirements == 0,
    "an essence received from an alt can be split from bags before buying a substitute")
local cash = preview(lesser, 4, {[lesser] = 5220, [greater] = 10000}, nil, nil, "cash")
assert(cash.summary.additionalCash == 15220 and quantity(cash, greater) == 1 and quantity(cash, lesser) == 1,
    "minimum cash mode can prefer a mixed order when it costs less up front")

do
    local intermediate = output + 1
    local function craft(id, itemID, reagents)
        return {id = id, characterKey = "A", outputKind = "item", outputItemID = itemID,
            learned = true, completeness = "complete", yield = 1, reagents = reagents}
    end
    local root = craft(1, output, {{itemID = lesser, quantity = 2}, {itemID = intermediate, quantity = 1}})
    local part = craft(2, intermediate, {{itemID = lesser, quantity = 1}})
    local plan = planner.Preview({rootRecipeId = 1, quantity = 1, characterKey = "A",
        catalog = {recipesById = {[1] = root, [2] = part}, byOutput = {[output] = {1}, [intermediate] = {2}}},
        inventory = {}, quotes = {[lesser] = 195, [greater] = 519}})
    assert(plan.summary.fullValue == 519 and plan.summary.additionalCash == 519 and quantity(plan, greater) == 1,
        "using the spare lesser essence in another branch restores its value without a second purchase")
end

local combine = preview(greater, 2, {[lesser] = 1200, [greater] = 5000})
assert(combine.summary.fullValue == 7200 and quantity(combine, lesser) == 6 and quantity(combine, greater) == 0)
assert(combine.tree.children[1].sourceLabel == FC.L.Combine)
local mixedCombine = preview(greater, 2, {}, {}, {
    [lesser] = {itemID = lesser, commodity = true, complete = true,
        offers = {{quantity = 3, unitPrice = 1200}, {quantity = 3, unitPrice = 2000}}},
    [greater] = {itemID = greater, commodity = true, complete = true, offers = {{quantity = 2, unitPrice = 5000}}},
})
assert(mixedCombine.summary.fullValue == 8600 and quantity(mixedCombine, lesser) == 3
    and quantity(mixedCombine, greater) == 1, "buying a greater and combining the cheap lesser tier can cost less")

local mixed = preview(lesser, 30, {}, {}, {
    [lesser] = {itemID = lesser, commodity = true, complete = true, offers = {{quantity = 30, unitPrice = 5220}}},
    [greater] = {itemID = greater, commodity = true, complete = true,
        offers = {{quantity = 4, unitPrice = 10000}, {quantity = 10, unitPrice = 20000}}},
})
assert(mixed.summary.fullValue == 133960 and quantity(mixed, greater) == 4 and quantity(mixed, lesser) == 18)
assert(mixed.tree.children[1].source == "Mixed")

local market = essences.BestPurchase(lesser, 4, function(id, count)
    return {copper = count * (id == lesser and 5220 or 10000), confidence = "estimate"}
end)
assert(market.copper == 20000 and math.abs(market.materialValue - 20000 * 4 / 6) < 0.001
    and market.conversion.inputCount == 2 and market.directQuantity == 0)

do
    local showAuction = true
    local prices = {[lesser] = 195, [greater] = 519}
    local tips = {}
    Auctionator = {
        Config = {Options = {AUCTION_TOOLTIPS = "auction"}, Get = function() return showAuction end},
        API = {v1 = {GetAuctionPriceByItemID = function(_, id) return prices[id] end}},
        Tooltip = tips,
    }
    function tips.AddAuctionTip(tip)
        if showAuction then tip:AddDoubleLine("Auction", "original") end
    end
    function tips.ShowTipWithPricingDBKey(tip, _, link, count)
        local id = tonumber(link:match("item:(%d+)"))
        local price = prices[id] and prices[id] * (count or 1)
        tips.AddAuctionTip(tip, price, count and (" x" .. count) or "", false)
    end
    loadModule("AdaptersAuctionator")
    loadModule("Pricing")
    local lines, tip = {}, {}
    function tip:AddDoubleLine(label, price) lines[#lines + 1] = {label, price} end
    local money = FC.Pricing.FormatCopper
    local greaterWithEquivalent = FC.L.essenceAuctionTotal:format(money(519), money(173))
    tips.ShowTipWithPricingDBKey(tip, {}, "item:" .. lesser, 2)
    assert(#lines == 2 and lines[1][1] == "Auction Greater (1×)" and lines[1][2] == greaterWithEquivalent
        and lines[2][1] == "Auction Lesser (1×)" and lines[2][2] == money(195),
        "on a Lesser, compare the cost of one Lesser to the normalized Greater quote")
    lines = {}
    tips.ShowTipWithPricingDBKey(tip, {}, "item:" .. greater, 2)
    assert(#lines == 2 and lines[1][1] == "Auction Greater (1×)" and lines[1][2] == money(519)
        and lines[2][1] == "Auction Lesser (3×)" and lines[2][2] == money(585),
        "on a Greater, show the conversion totals even when Auctionator supplies a stack price")
    lines, prices[greater] = {}, nil
    tips.ShowTipWithPricingDBKey(tip, {}, "item:" .. lesser)
    assert(#lines == 2 and lines[1][2] == FC.L.unknown and lines[2][2] == money(195))
    lines = {}
    tips.ShowTipWithPricingDBKey(tip, {}, "item:" .. output)
    assert(#lines == 1 and lines[1][1] == "Auction", "normal items retain Auctionator's row")
    lines, showAuction = {}, false
    tips.ShowTipWithPricingDBKey(tip, {}, "item:" .. lesser)
    assert(#lines == 0, "the Auctionator price tooltip setting still controls essence pricing")
    Auctionator = nil
end

local stock, calls, timeout = {[lesser] = 0, [greater] = 2}, 0, nil
local handler
function CreateFrame()
    return {RegisterEvent = function() end, SetScript = function(_, _, callback) handler = callback end}
end
C_Timer = {After = function(delay, callback) if delay == 4 then timeout = callback end end}
C_Container = {
    GetContainerNumSlots = function(bag) return bag == 5 and 1 or 0 end,
    GetContainerItemInfo = function() return {itemID = greater, isLocked = false} end,
    GetContainerItemCooldown = function() return 0, 0, 0 end,
    UseContainerItem = function() error("the addon must not use a protected item API directly") end,
}
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
FC.InventoryAdapter = {
    Count = function(id) return stock[id] or 0 end,
    GetStatus = function() return {reliable = true} end,
    GetRevision = function() return 1 end,
}
FC.Catalog = {Snapshot = function() return {recipesById = {}} end}
local openProfession
FC.Clients = {CurrentProfessionID = function() return openProfession end}
loadModule("Queue")
loadModule("Execution")
assert(FC.Queue.Initialize({}))
local plan = preview(lesser, 6, {[lesser] = 5220, [greater] = 10000}, stock)
local job = assert(FC.Queue.Accept(plan, function() return plan end))
local task = FC.Execution.GetReadyRestockCraft(job)
assert(task and task.kind == "essence-conversion" and task.remainingExecutions == 2)
assert(not FC.Execution.ProcessNext(job, task) and calls == 0)
local function prepare()
    local step = assert(FC.Execution.GetQueuedEssence(job, task, true))
    return FC.Execution.PrepareEssenceClick(step)
end

local root = os.getenv("FLUX_ESSENCE_UI_ROOT") or "../_FluxUI"
do
    local frames, withMouse, combat, applied = {}, false, false, 0
    local methods = {}
    local function frame(kind, parent, template)
        local widget = setmetatable({kind = kind, parent = parent, template = template, left = 120,
            scale = 0.75, visible = true, scripts = {}, attrs = {}}, {__index = methods})
        frames[#frames + 1] = widget
        return widget
    end
    function methods:SetScript(event, handler) self.scripts[event] = handler end
    function methods:GetScript(event) return self.scripts[event] end
    function methods:HookScript(event, handler)
        assert(not self.scripts[event])
        self:SetScript(event, handler)
    end
    function methods:Hide()
        local visible = self.visible
        self.visible = false
        if visible and self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    function methods:Show() self.visible = true end
    function methods:IsShown() return self.visible end
    function methods:IsVisible() return self.visible end
    function methods:IsEnabled() return true end
    function methods:IsMouseOver() return withMouse end
    function methods:GetEffectiveScale() return self.scale end
    function methods:GetRect() return self.left, 200, 30, 30 end
    function methods:GetLeft() return 0 end
    function methods:GetBottom() return 0 end
    function methods:GetFrameStrata() return "HIGH" end
    function methods:GetFrameLevel() return 12 end
    function methods:ClearAllPoints() self.anchor = nil end
    function methods:SetPoint(_, _, _, x, y) self.anchor = {x, y} end
    function methods:SetSize(w, h) self.size = {w, h} end
    function methods:SetFrameStrata(strata) self.strata = strata end
    function methods:SetFrameLevel(level) self.level = level end
    function methods:RegisterEvent() end
    function methods:RegisterForClicks(click) self.click = click end
    function methods:SetAttribute(key, value)
        assert(not combat, "protected attributes can only be set outside lockdown")
        self.attrs[key] = value
    end
    function methods:GetAttribute(key) return self.attrs[key] end
    local flux = {}
    local env = setmetatable({UIParent = frame("Root"), InCombatLockdown = function() return combat end,
        CreateFrame = function(kind, _, parent, template) return frame(kind, parent, template) end,
        RegisterStateDriver = function() end,
        C_Timer = {After = function(_, callback) callback() end}}, {__index = _G})
    env.UIParent.scale = 1
    local source = os.getenv("FLUX_ESSENCE_PROXY_SOURCE") or root .. "/Core/SecureClickProxy.lua"
    local script = assert(loadfile(source, "t", env))
    if setfenv then setfenv(script, env) end
    script("_FluxUI", {Flux = flux})
    local owner = frame("Profession dock")
    local proxy = flux.SecureClickProxy
    proxy.Attach(owner, {item = function() return true end, enabled = function() return owner:IsVisible() end,
        clicks = "LeftButtonUp", prepareItem = function()
            return "5 1", function() applied = applied + 1 end
        end})
    local secure = frames[#frames]
    assert(secure.parent == env.UIParent and secure.template:match("SecureActionButtonTemplate"))
    assert(not secure.scripts.OnClick and secure.click == "LeftButtonUp")
    proxy.Refresh(owner, true)
    local watcher = frames[#frames]
    assert(secure:IsShown() and secure.anchor[1] == 90 and secure.strata == "FULLSCREEN_DIALOG")
    withMouse = true
    watcher.scripts.OnUpdate()
    withMouse = false
    owner.scripts.OnLeave()
    owner.left = 300
    watcher.scripts.OnUpdate()
    assert(secure:IsShown() and secure.anchor[1] == 225, "the dock remains clickable after hover and after moving")
    secure.scripts.PreClick(secure, "LeftButton", false)
    assert(secure.attrs.type == "item" and secure.attrs.item == "5 1")
    secure.scripts.PostClick(secure)
    assert(applied == 1 and not secure.attrs.item)
    combat = true
    secure.scripts.PreClick(secure, "LeftButton", false)
    secure.scripts.PostClick(secure)
    assert(applied == 1 and not secure.attrs.item)
    combat = false
    proxy.Refresh(owner, false)
    assert(not secure:IsShown(), "undocking clears the persistent region before the next hover")
    proxy.Refresh(owner, true)
    owner:Hide()
    assert(not secure:IsShown(), "closing the profession hides its secure hit target")
end

local settings, paints, readyReads = {}, 0, 0
local inventory = {IsReliable = function() return true end}
local uiEnv = setmetatable({
    FluxRestock = {Inv = inventory},
    FluxAuctionRestock = {Number = tonumber, Settings = function() return settings end, IsInventoryReliable = inventory.IsReliable},
    InCombatLockdown = function() return false end,
}, {__index = _G})
uiEnv._G = uiEnv
local runtime = assert(loadfile(root .. "/Inventory/Restock/Auction/FluxAuctionRestockFollowup.lua", "t", uiEnv))
if setfenv then setfenv(runtime, uiEnv) end
runtime("_FluxUI", {Flux = {Inventory = inventory, Events = {Register = function() end, Unregister = function() end}}})
local followup = uiEnv.FluxAuctionRestock.Followup
followup.UsesNativeCraftHandoff = function() return openProfession ~= nil end
followup.Paint = function() paints = paints + 1 end
assert(followup.RegisterLogisticsCraft({
    GetReady = function()
        readyReads = readyReads + 1
        local nextTask = FC.Execution.GetReadyRestockCraft(job)
        if nextTask == task then
            return {jobId = job.id, taskId = task.taskId, planRevision = job.planRevision,
                itemID = lesser, outputQuantity = 3, quantity = 1,
                essenceAction = "Split", essenceInputItemID = greater, essenceInputQuantity = 1}
        end
    end,
    Process = function() error("essence use is handled by the secure click") end,
    PrepareEssence = function(selection)
        assert(selection.jobId == job.id and selection.taskId == task.taskId and selection.itemID == lesser)
        return prepare()
    end,
}))
local function secureClick()
    followup.Refresh()
    local shown = assert(followup.GetState())
    assert(shown.canAct and not shown.nativeCraft and not shown.nativeCraftPrepared,
        "essence conversion remains item use when a tradeskill is open")
    assert(not followup.PrepareEssence(shown, greater), "a different badge cannot use the item")
    local beforePaint, beforeReads = paints, readyReads
    local slot, finish = followup.PrepareEssence(shown, lesser)
    assert(slot == "5 1" and type(finish) == "function")
    assert(paints == beforePaint and readyReads == beforeReads,
        "preparing the secure click cannot reflow the dock or select a different reminder")
    calls = calls + 1
    finish()
end
MailFrame = {IsShown = function() return true end}
assert(not prepare() and calls == 0)
MailFrame = nil
C_Container.GetContainerItemCooldown = function() return 10, 0.5, 1 end
assert(not prepare() and calls == 0 and task.status == "pending")
C_Container.GetContainerItemCooldown = function() return 0, 0, 0 end
secureClick()
assert(calls == 1 and task.status == "in_flight")
stock[greater] = 1
handler(nil, "BAG_UPDATE_DELAYED")
assert(task.completedExecutions == 0, "consumption without output must not complete the task")
stock[lesser] = 3
handler(nil, "BAG_UPDATE_DELAYED")
assert(job.status == "queued" and task.remainingExecutions == 1 and task.completedExecutions == 1)
openProfession = 333
secureClick()
assert(calls == 2)
stock[greater], stock[lesser] = 0, 6
handler(nil, "BAG_UPDATE_DELAYED")
timeout()
assert(job.status == "queued" and task.status == "complete" and task.completedExecutions == 2)
assert(job.producedReservations[tostring(lesser)] == 6 and calls == 2)

local function bagsChanged()
    FC.Execution.InventoryChanged(FC.InventoryAdapter.GetStatus(), {regions = {bags = true}})
end

local function conversionFor(order)
    local step = FC.Execution.GetQueuedEssence(order, nil, true)
    return step and step.task
end

-- A manual combine spends previously confirmed output. Restore the split
-- before the remaining craft and preserve the original job and receipts.
local rootTask, completedSplit = job.tasks[#job.tasks], task
local unrelated = {itemID = 900002, kind = "auction", quantity = 1, remaining = 1, auctionAwaiting = 1}
job.requirements[#job.requirements + 1] = unrelated
stock[lesser], stock[greater] = 3, 1
bagsChanged()
local repair = assert(conversionFor(job))
assert(repair ~= completedSplit and repair.outputItemID == lesser and repair.remainingExecutions == 1)
assert(completedSplit.completedExecutions == 2 and FC.Queue.GetJob(job.id) == job)
assert(job.requirements[#job.requirements] == unrelated and unrelated.auctionAwaiting == 1)
assert(not FC.Queue.CanProcess(job, rootTask))

-- Applying the scheduled split manually makes the waiting craft ready without
-- creating a fake conversion receipt or touching the other purchase.
stock[lesser], stock[greater] = 6, 0
bagsChanged()
assert(not conversionFor(job) and FC.Queue.CanProcess(job, rootTask))
assert(job.reservations[tostring(lesser)] == 6 and unrelated.auctionAwaiting == 1)
assert(FC.Queue.Cancel(job.id))

stock[lesser], stock[greater] = 0, 2
local twoGreater = preview(greater, 2, {[lesser] = 1200, [greater] = 5000}, stock)
local greaterJob = assert(FC.Queue.Accept(twoGreater, function() return twoGreater end))
local greaterRoot = greaterJob.tasks[#greaterJob.tasks]
stock[lesser], stock[greater] = 3, 1
local heldLesser = preview(lesser, 3, {[lesser] = 1200, [greater] = 5000}, {[lesser] = 3})
local other = assert(FC.Queue.Accept(heldLesser, function() return heldLesser end))
bagsChanged()
assert(not conversionFor(greaterJob), "repair cannot use another queued order's source essence")
assert(FC.Queue.Cancel(other.id))
bagsChanged()
local combineAgain = assert(conversionFor(greaterJob))
assert(combineAgain.outputItemID == greater and combineAgain.inputs[1].quantity == 3)
assert(not FC.Queue.CanProcess(greaterJob, greaterRoot))
stock[lesser], stock[greater] = 0, 2
bagsChanged()
assert(not conversionFor(greaterJob) and FC.Queue.CanProcess(greaterJob, greaterRoot))

do
    local ordinaryItem = output + 10
    local saved = {}
    assert(FC.Queue.Initialize(saved))
    stock[ordinaryItem] = 3
    local ordinary = preview(ordinaryItem, 3, {[ordinaryItem] = 100}, stock)
    local previous = assert(FC.Queue.Accept(ordinary, function() return ordinary end))
    assert(FC.Queue.Initialize(saved))
    assert(FC.Queue.GetJob(previous.id) == previous)
    bagsChanged()
    bagsChanged()
    assert(#previous.tasks == 1 and not conversionFor(previous), "old ordinary jobs need no essence repair")

    stock[lesser], stock[greater] = 3, 0
    local revisedPlan = preview(lesser, 3, {[lesser] = 100, [greater] = 519}, stock)
    local revised = assert(FC.Queue.Accept(revisedPlan, function() return revisedPlan end, previous))
    local craft = revised.tasks[1]
    bagsChanged()
    assert(previous.status == "replaced" and not conversionFor(revised))
    assert(FC.Queue.Begin(revised, craft, {beforeOutput = 0, batch = 1}))
    assert(FC.Queue.AbortBeforeSubmission(revised, craft, craft.evidence))
    assert(craft.status == "pending" and revised.status == "queued")

    stock[lesser], stock[greater] = 0, 1
    FC.Execution.InventoryChanged({reliable = false}, {regions = {bags = true}})
    FC.Execution.InventoryChanged(FC.InventoryAdapter.GetStatus(), {regions = {mail = true}})
    assert(not conversionFor(revised), "repair still requires a reliable carried-inventory observation")
    bagsChanged()
    local conversion = assert(conversionFor(revised))
    assert(conversion.outputItemID == lesser and conversion.remainingExecutions == 1 and #revised.tasks == 2)
    assert(FC.Queue.GetJob(revised.id) == revised and revised.tasks[2] == craft)
    stock[lesser], stock[greater] = 3, 0
    bagsChanged()
    assert(not conversionFor(revised) and #revised.tasks == 1 and revised.tasks[1] == craft)
end

print("essence conversion tests passed")
