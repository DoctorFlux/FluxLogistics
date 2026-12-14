local actor = "alchemy-fixture"
local FC = {target = "forever", version = "fixture", state = {characterKey = actor, build = 16001, db = {}, char = {}}}
local onReady, onInventoryChanged, collector, followup
local logisticsEvents = {}
function FC:On(event, listener)
    if event == "READY" then onReady = listener end
    if event == "INVENTORY_CHANGED" then onInventoryChanged = listener end
end
function FC:Emit() end

local fish, kelp, empty, leaded, oil, potion = 6358, 3820, 3371, 3372, 6370, 5634
local makeOil, makePotion = 7836, 6624
local itemIDs = {fish, kelp, empty, leaded, oil, potion}
local stackSizes = {[fish] = 20, [kelp] = 20, [empty] = 20, [leaded] = 20, [oil] = 20, [potion] = 5}
local carried, bag, bagRevision = {}, {}, 0
local generalSlots, reagentSlots = 59, 0

local function link(itemID)
    return "|Hitem:" .. itemID .. "|h[Reagent]|h"
end

local function setBags(stock)
    carried, bag = stock, {}
    bagRevision = bagRevision + 1
    for _, itemID in ipairs(itemIDs) do
        local amount, stackSize = stock[itemID] or 0, stackSizes[itemID] or 1
        while amount > 0 do
            local stack = math.min(amount, stackSize)
            bag[#bag + 1] = {itemID = itemID, stackCount = stack, isLocked = false, hyperlink = link(itemID)}
            amount = amount - stack
        end
    end
    assert(#bag <= generalSlots, "the fixture cannot place more items than fit in the bags")
end

C_Item = {GetItemInfo = function(itemID)
    return nil, link(itemID), nil, nil, nil, nil, nil, stackSizes[itemID], nil, nil, nil, nil, nil, nil, nil, nil, itemID ~= potion
end, GetItemMaxStackSizeByID = function(item)
    local itemID = tonumber(item) or type(item) == "string" and tonumber(item:match("item:(%d+)"))
    return stackSizes[itemID]
end}
Flux = {
    Mail = {RegisterLogisticsCollector = function(provider) collector = provider end},
    Events = {Register = function(event, listener) logisticsEvents[event] = listener end},
    Inventory = {
        Containers = {
            GetCarriedBagIDs = function() return reagentSlots > 0 and {0, 5} or {0} end,
            IsKeyringBag = function() return false end,
            IsReagentBag = function(bagID) return bagID == 5 end,
        },
        IsReliable = function() return true end,
        GetLiveCount = function(itemID) return carried[itemID] or 0 end,
        Find = function(itemID)
            if not carried[itemID] then return nil end
            local locations = {}
            for slot, item in ipairs(bag) do
                if item.itemID == itemID then
                    locations[#locations + 1] = {bag = 0, slot = slot, region = "bags", link = item.hyperlink}
                end
            end
            return locations
        end,
    },
    Container = {
        GetNumFreeSlots = function(bagID)
            if bagID == 5 then return reagentSlots, 0 end
            return generalSlots - #bag, 0
        end,
        GetNumSlots = function() return generalSlots end,
        GetItemInfo = function(_, slot) return bag[slot] end,
    },
}
FC.InventoryAdapter = {
    Count = Flux.Inventory.GetLiveCount,
    GetStatus = function() return {ready = true, reliable = true, source = "fixture"} end,
}

local recipes = {
    [makeOil] = {id = makeOil, name = "Blackmouth Oil", professionId = 171, characterKey = actor,
        learned = true, completeness = "complete", yield = 1, yieldMax = 1, outputKind = "item",
        outputItemID = oil, outputLink = link(oil), reagents = {{itemID = fish, quantity = 2}, {itemID = empty, quantity = 1}}},
    [makePotion] = {id = makePotion, name = "Free Action Potion", professionId = 171, characterKey = actor,
        learned = true, completeness = "complete", yield = 1, yieldMax = 1, outputKind = "item",
        outputItemID = potion, outputLink = link(potion),
        reagents = {{itemID = oil, quantity = 2}, {itemID = kelp, quantity = 1}, {itemID = leaded, quantity = 1}}},
}
local catalog = {characterKey = actor, revision = 1, recipesById = recipes,
    byOutput = {[oil] = {makeOil}, [potion] = {makePotion}}}
FC.Catalog = {Snapshot = function() return catalog end}
for _, module in ipairs({"Locale", "Planner", "Pricing", "Queue", "Clients", "Logistics"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end

local observedMailbox, openedShopping = {}, nil
Flux.Inventory.Mail = {
    GetObservedCount = function(itemID) return observedMailbox[itemID] or 0 end,
    GetCount = function(itemID) return observedMailbox[itemID] or 0 end,
    HasObservedInbox = function() return true end,
}
Flux.Inventory.GetSnapshotGeneration = function() return 1 end
FluxAuctionRestock = {
    GetPolicyCoverage = function() return 0 end,
    Followup = {RegisterLogisticsCraft = function(provider) followup = provider; return true end, Refresh = function() end},
}
FC.UI = {OpenAuctionShopping = function(_, selection) openedShopping = selection; return true end}
assert(onReady)()
assert(collector, "the ready handler must connect the real mailbox collector")
local queue, logistics = FC.Queue, FC.Logistics
local inventoryRevision = 0
local function acceptOrder(onlyFishAndKelp, preserveOrders)
    inventoryRevision = inventoryRevision + 1
    setBags({})
    if not preserveOrders then assert(queue.Initialize({})) end
    local request = {catalog = catalog, characterKey = actor, rootRecipeId = makePotion, quantity = 200,
        destination = {actorKey = actor, locationKey = "bags"}, revisions = {inventory = inventoryRevision},
        quotes = {[fish] = 20, [kelp] = 40, [empty] = 10},
        vendorEstimates = {[leaded] = {itemID = leaded, unit = "item", source = "vendor", estimate = true,
            bundleSize = 1, bundlePrice = 10, unitPrice = 10, provenance = "fixture"}},
        choices = {[oil] = {source = "Make"}, [fish] = {source = "Buy"}, [kelp] = {source = "Buy"},
            [empty] = {source = "Buy"}, [leaded] = {source = "Vendor"}}}
    local function preview() return FC.Planner.Preview(request) end
    local proposal = preview()
    assert(proposal.status == "sourcing", proposal.blocker)
    local job, reason = queue.Accept(proposal, preview)
    assert(job, reason)
    local requirements = {}
    for _, entry in ipairs(queue.GetRequirements(job)) do requirements[entry.itemID] = entry end
    local paid = {[fish] = 800, [kelp] = 200}
    if not onlyFishAndKelp then paid[empty] = 400 end
    for itemID, quantity in pairs(paid) do
        local entry = assert(requirements[itemID])
        assert(entry.kind == "auction" and entry.quantity == quantity)
        if not preserveOrders then entry.requirement.auctionAwaiting = quantity end
    end
    assert(requirements[leaded].kind == "vendor" and requirements[leaded].quantity == 200)
    return job, requirements, paid
end

local vendor = {increment = 1, demand = 200, live = {}}
local function mailAttachments(paid)
    local attachments = {}
    for _, itemID in ipairs({fish, kelp, empty}) do
        for before = 0, (paid[itemID] or 0) - 1, stackSizes[itemID] do
            attachments[#attachments + 1] = {index = #attachments + 1, slot = 1, itemID = itemID, link = link(itemID),
                quantity = math.min(paid[itemID] - before, stackSizes[itemID])}
        end
    end
    return attachments
end

local function planMail(job, paid)
    local attachments = mailAttachments(paid)
    local function selectAttachments(needed)
        local amounts, selection = {}, {}
        for _, attachment in ipairs(attachments) do
            local itemID = attachment.itemID
            local collected = amounts[itemID] or 0
            if collected < (needed[itemID] or 0) then
                amounts[itemID] = collected + attachment.quantity
                selection[#selection + 1] = attachment
            end
        end
        return amounts, selection
    end
    return logistics.PlanCraftAcquisition(queue.GetRequirements(job), paid, {surface = "mail", reserveSlots = 2,
        vendorByItem = {[leaded] = vendor}, select = selectAttachments})
end

do
    local originalSlots, originalBuild = generalSlots, FC.state.clientBuild
    generalSlots, FC.state.clientBuild = 80, 71346
    local order, materials = acceptOrder()
    setBags({[fish] = 798, [empty] = 339, [oil] = 1, [kelp] = 60, [leaded] = 180})
    for _, itemID in ipairs({fish, empty, kelp, leaded}) do
        assert(queue.CreditAcquisition(order, materials[itemID].id, carried[itemID], carried[itemID]) == carried[itemID])
    end
    local intermediate = order.tasks[1]
    assert(intermediate.recipeId == makeOil
        and queue.Begin(order, intermediate, {batch = 24, beforeOutput = 1, maxYield = 1, recipeId = makeOil}))
    queue.CraftEvent(order, intermediate, 24, 24)
    setBags({[fish] = 750, [empty] = 315, [oil] = 25, [kelp] = 60, [leaded] = 180})
    assert(queue.Reconcile(order, intermediate, 25))
    assert(queue.Begin(order, intermediate, {batch = 315, beforeOutput = 25, maxYield = 1,
        recipeId = makeOil, professionId = 171, dispatch = "process"}))
    queue.SaveCraftStock(order, intermediate, "fixture", {
        [fish] = {before = 750, perCraft = 2}, [empty] = {before = 315, perCraft = 1},
    })
    assert(intermediate.evidence.carriedStock)
    queue.MarkUncertain(order, intermediate, FC.L.execClosed)
    local function count(itemID) return carried[itemID] or 0 end
    setBags({[fish] = 748, [empty] = 315, [oil] = 26, [kelp] = 60, [leaded] = 180})
    assert(not queue.ReconcileSavedCraft(order, "fixture", count), "the missing vial debit keeps the result uncertain")
    setBags({[fish] = 748, [empty] = 314, [oil] = 26, [kelp] = 60, [leaded] = 180})
    assert(not queue.ReconcileSavedCraft(order, "fixture", function(itemID)
        if itemID == oil then return 25 end
        return count(itemID)
    end), "the reagent debits alone do not prove the missing oil craft")
    local remainingKelp = materials[kelp].requirement.remaining
    local remainingLeaded = materials[leaded].requirement.remaining
    assert(not queue.ReconcileSavedCraft(order, "other-provider", count))
    intermediate.blocker = FC.L.execProviderChanged
    assert(not queue.ReconcileSavedCraft(order, "fixture", count))
    intermediate.blocker = FC.L.execClosed
    assert(queue.ReconcileSavedCraft(order, "fixture", count) and order.status == "queued"
        and intermediate.completedExecutions == 25 and intermediate.remainingExecutions == 375
        and queue.OutstandingOutput(order) == 200 and not queue.ReconcileSavedCraft(order, "fixture", count))
    assert(materials[kelp].requirement.remaining == remainingKelp
        and materials[leaded].requirement.remaining == remainingLeaded)

    generalSlots = #bag + 2
    setBags(carried)
    local kelpDelivery = {[kelp] = 120}
    observedMailbox = kelpDelivery
    local before = #collector.PlanMail(mailAttachments(kelpDelivery), 2)
    assert(before == 0 and not logistics.CanTakeLinkedCraftMail(order, kelp, 20, link(kelp)),
        "neither collector may spend the mailbox reserve on an extra kelp stack")
    assert(queue.Begin(order, intermediate, {batch = 14, beforeOutput = 26, recipeId = makeOil}))
    queue.CraftEvent(order, intermediate, 14, 14)
    setBags({[fish] = 720, [empty] = 300, [oil] = 40, [kelp] = 60, [leaded] = 180})
    assert(queue.Reconcile(order, intermediate, 40) and FC.Clients.GetGenericFreeSlots() == 5,
        "oil merges into an existing stack while fully consumed reagents free three slots")
    local pickup = collector.PlanMail(mailAttachments(kelpDelivery), 2)
    assert(#pickup > before and #pickup < 6,
        "the resumed craft plan opens a partial pickup sized to the newly free slots")
    assert(logistics.CanTakeLinkedCraftMail(order, kelp, 20, link(kelp))
        and not logistics.CanTakeLinkedCraftMail(order, kelp, 120, link(kelp)),
        "linked storage can collect a whole matching stack when the new wave allows it")
    Flux.Mail.GetSetting = function(section, key)
        assert(section == "OpenAll" and key == "KeepFreeSpace")
        return 5
    end
    assert(not logistics.CanTakeLinkedCraftMail(order, kelp, 20, link(kelp)),
        "linked storage respects a mailbox reserve changed before collection")
    Flux.Mail.GetSetting = nil
    observedMailbox = {}
    generalSlots, FC.state.clientBuild = originalSlots, originalBuild
end
print("Closed intermediate recovery and ordinary and linked storage pickup space passed")

local job, entries, paid = acceptOrder()
local mail, evaluated = planMail(job, paid)
assert(evaluated and mail and mail.executions == 160, "59 general slots should stage 160 potions before buying Leaded Vials")
assert(mail.rootTask.recipeId == makePotion and mail.task.recipeId == makeOil and mail.stageExecutions == 320,
    "the mail wave should prepare the oil step before the final potions")
assert(mail.quantities[fish] == 640 and mail.quantities[kelp] == 160 and mail.quantities[empty] == 320
    and (mail.quantities[leaded] or 0) == 0 and #mail.selection == 56,
    "the first wave should collect 56 whole attachments in the recipe's exact proportions")
local selection = assert(collector.PlanMail(mailAttachments(paid), 2))
assert(#selection == 56 and collector.CanTakeMail(fish, 20, link(fish), 2),
    "the registered FluxUI handler must stage the balanced set and recheck each actual attachment")
assert(queue.OutstandingOutput(job) == 200 and entries[fish].requirement.auctionAwaiting == 800,
    "planning a smaller pickup must preserve the full queue and paid arrival amounts")

setBags({[fish] = 640, [kelp] = 160, [empty] = 320})
for itemID, amount in pairs(mail.quantities) do
    assert(queue.CreditAcquisition(job, entries[itemID].id, amount, carried[itemID]) == amount)
end
assert(queue.Begin(job, mail.task, {batch = 320, beforeOutput = 0, recipeId = makeOil}))
queue.CraftEvent(job, mail.task, 320, 320)
setBags({[kelp] = 160, [oil] = 320})
assert(queue.Reconcile(job, mail.task, 320), "confirmed oil output should release the spaces used by its inputs")

local purchase, vendorEvaluated = logistics.PlanCraftAcquisition(queue.GetRequirements(job), nil,
    {surface = "vendor", reserveSlots = 2, vendorByItem = {[leaded] = vendor}})
assert(vendorEvaluated and purchase and purchase.executions == 200 and purchase.quantities[leaded] == 200
    and purchase.fullIntake and purchase.pendingQuantities[fish] == 160,
    "after the oil frees space, buy enough Leaded Vials for all 200 potions and reserve room for the rest of the mail")

setBags({[kelp] = 160, [oil] = 320, [leaded] = 200})
assert(queue.CreditAcquisition(job, entries[leaded].id, 200, 200) == 200)
assert(queue.Begin(job, mail.rootTask, {batch = 160, beforeOutput = 0, recipeId = makePotion}))
queue.CraftEvent(job, mail.rootTask, 160, 160)
setBags({[potion] = 160, [leaded] = 40})
assert(queue.Reconcile(job, mail.rootTask, 160) and queue.OutstandingOutput(job) == 40
    and entries[fish].requirement.auctionAwaiting == 160,
    "the same order should retain the remaining 40 potions and their already paid materials")

job, entries, paid = acceptOrder()
stackSizes[potion] = 1
local small = assert(planMail(job, paid))
assert(small.executions > 0 and small.executions <= 57,
    "the physical output footprint must limit the wave when the potion cannot stack")
stackSizes[potion] = nil
local unknown = assert(planMail(job, paid))
assert(unknown.executions == small.executions,
    "unknown potion stack metadata must use the same conservative room as a one-item stack")
stackSizes[potion] = 5
generalSlots, reagentSlots = 46, 13
assert(collector.CanTakeMail(fish, 20, link(fish), 2))
assert(logistics.CanFitCraftAcquisitions({[fish] = 1120}, {reserveSlots = 2})
    and not logistics.CanFitCraftAcquisitions({[potion] = 225}, {reserveSlots = 2}),
    "reagent room may be used for eligible inputs but cannot be spent on finished potions")
assert(assert(planMail(job, paid)).executions == 160, "the shared reagent bag fits the same balanced initial wave")
generalSlots = 1
assert(collector.CanTakeMail(fish, 20, link(fish), 2)
    and not logistics.CanFitCraftAcquisitions({[potion] = 1}, {reserveSlots = 2}),
    "an eligible attachment can use specialty space and preserve the last general slot")
generalSlots = 46
Flux.Inventory.IsReliable = function() return false end
local unavailable, checked = planMail(job, paid)
assert(not unavailable and checked, "unreliable observed bags must defer the capacity-dependent queue wave")

generalSlots, reagentSlots = 46, 13
Flux.Inventory.IsReliable = function() return true end
job, entries, paid = acceptOrder(true)
local mixed = assert(planMail(job, paid))
assert(mixed.executions == 160 and mixed.quantities[fish] == 640 and mixed.quantities[kelp] == 160
    and mixed.quantities[empty] == nil and mixed.futureQuantities[empty] == 320,
    "unbought Empty Vials should budget room for a later trip without blocking paid fish and kelp")
assert(#collector.PlanMail(mailAttachments(paid), 2) == 40 and not followup.GetReview(),
    "the real collector stages the reachable paid mail before sending the player shopping")

setBags({[fish] = mixed.quantities[fish], [kelp] = mixed.quantities[kelp]})
for itemID, amount in pairs(mixed.quantities) do
    assert(queue.CreditAcquisition(job, entries[itemID].id, amount, carried[itemID]) == amount)
end
local waiting = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(job), nil,
    {surface = "vendor", reserveSlots = 2, vendorByItem = {[leaded] = vendor}}))
assert(not next(waiting.quantities) and waiting.futureQuantities[empty] == 320,
    "Leaded Vials alone should wait until the current batch can make its oil")
local shopping = assert(followup.GetReview())
assert(shopping.itemID == empty and shopping.quantity == 320 and followup.OpenReview(shopping)
    and openedShopping.itemID == empty and openedShopping.jobId == job.id,
    "after the fish and kelp are carried, Pending opens Shopping for the exact unpaid reagent")
local emptyOffer = {increment = 1, demand = 400, live = {}}
local market = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(job), nil,
    {surface = "vendor", reserveSlots = 2, vendorByItem = {[empty] = emptyOffer, [leaded] = vendor}}))
assert(market.quantities[empty] == 320 and market.quantities[leaded] == nil,
    "if a merchant is authorized for Empty Vials, the quote stages those before Leaded Vials")
assert(entries[empty].requirement.auctionAwaiting == nil and queue.OutstandingOutput(job) == 200,
    "planning a future pickup does not submit a purchase or change the full order")

job, entries, paid = acceptOrder(true)
entries[fish].requirement.auctionMailboxBaseline = 0
entries[kelp].requirement.auctionMailboxBaseline = 0
observedMailbox[fish], observedMailbox[kelp] = 800, 200
assert(queue.Cancel(job.id) and not next(followup.GetIncoming()),
    "a canceled craft by itself does not surface a mailbox action")
local replacement, replacementEntries = acceptOrder(true, true)
local existing = followup.GetIncoming()
assert(existing[fish] == 800 and existing[kelp] == 200 and #collector.PlanMail(mailAttachments(paid), 2) == 40
    and replacementEntries[fish].requirement.auctionAwaiting == nil and queue.OutstandingOutput(replacement) == 200,
    "a new craft can collect still-observed auction mail from a released paid receipt without buying twice")

print("Staged 59-slot Free Action Potion acquisition and continuation passed")

do
    local oldGeneral, oldReagents = generalSlots, reagentSlots
    local oldMailbox = observedMailbox
    local estimates = {}
    for _, itemID in ipairs({empty, leaded}) do
        estimates[itemID] = {itemID = itemID, source = "vendor", unit = "item", estimate = true,
            bundleSize = 5, bundlePrice = 20, unitPrice = 4, provenance = "fixture"}
    end
    local supplies = {[empty] = 20, [leaded] = 10}
    for _, surface in ipairs({"vendor", "mail"}) do
        local useVendor = surface == "vendor"
        local source = useVendor and "Vendor" or "Buy"
        generalSlots, reagentSlots = 20, 0
        setBags({[fish] = 40, [kelp] = 30})
        generalSlots = #bag + 4
        observedMailbox = useVendor and {} or supplies
        assert(queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 30, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                vendorEstimates = estimates, quotes = {[fish] = 4, [empty] = 4, [leaded] = 4},
                choices = {[oil] = {source = "Make"}, [empty] = {source = source}, [leaded] = {source = source}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local entries = queue.GetRequirements(order)
        if useVendor then
            local wave = assert(logistics.PlanCraftAcquisition(entries, nil, {surface = surface, job = order,
                reserveSlots = 2, vendorByItem = {[empty] = {demand = 60, increment = 5, live = {}},
                    [leaded] = {demand = 30, increment = 5, live = {}}}}))
            assert(wave.executions == 10 and wave.stageExecutions == 20 and wave.task.outputItemID == oil
                and wave.quantities[empty] == 20 and wave.quantities[leaded] == 10 and not wave.fullIntake,
                "the merchant stocks both stages of the partial wave while keeping the two starter output slots")
            assert(logistics.CanFitCraftAcquisitions(wave.quantities, {reserveSlots = 2, job = order, plan = wave}))
        else
            local attachments = {}
            for index, itemID in ipairs({empty, leaded}) do
                attachments[index] = {index = index, slot = 1, itemID = itemID, link = link(itemID), quantity = supplies[itemID]}
            end
            for _, entry in ipairs(entries) do entry.requirement.auctionAwaiting = supplies[entry.itemID] end
            local chosen = collector.PlanMail(attachments, 2)
            assert(#chosen == 2, "the mailbox collects the two matching attachments for the same partial wave")
            for _, attachment in ipairs(chosen) do
                assert(collector.CanTakeMail(attachment.itemID, attachment.quantity, attachment.link, 2, attachment))
            end
        end
        assert(queue.OutstandingOutput(order) == 30, "restock planning preserves the rest of the final order")
    end
    generalSlots, reagentSlots, observedMailbox = oldGeneral, oldReagents, oldMailbox
end

do
    generalSlots, reagentSlots = 59, 0
    local merchantJob, merchantRows, merchantMail = acceptOrder()
    merchantRows[empty].requirement.auctionAwaiting = nil
    merchantMail[empty] = 0

    local early = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(merchantJob), nil, {
        surface = "vendor", reserveSlots = 2,
        vendorByItem = {[leaded] = vendor, [empty] = {demand = 400, increment = 1, live = {}}},
    }))
    assert(early.executions == 160 and early.quantities[empty] == 320 and not early.quantities[leaded]
        and early.pendingQuantities[fish] == 640 and early.pendingQuantities[kelp] == 160,
        "an early merchant visit must leave room for fish and kelp together on the next mailbox trip")

    setBags({[empty] = 320})
    assert(queue.CreditAcquisition(merchantJob, merchantRows[empty].id, 320, carried[empty]) == 320)
    local combinedMail = assert(planMail(merchantJob, merchantMail))
    assert(combinedMail.executions == 160 and combinedMail.quantities[fish] == 640
        and combinedMail.quantities[kelp] == 160 and #combinedMail.selection == 40,
        "the proposed purchase must preserve the same final output wave after the merchant receipt")
end

do
    generalSlots, reagentSlots = 46, 13
    local discoveryJob, rows, discovered = acceptOrder(true)
    for itemID in pairs(discovered) do rows[itemID].requirement.auctionAwaiting = nil end

    local inventory, version, nativeVersion = FC.InventoryAdapter, 1, 1
    local native = {[fish] = 800, [kelp] = 200}
    local reads = 0
    inventory.GetRevision = function() return version end
    inventory.InformationalMailCount = function()
        reads = reads + 1
        return nil
    end
    Flux.Mail.GetLogisticsObservedMail = function() return native, nativeVersion end

    local wants = collector.GetWanted()
    assert(wants[fish] == 800 and wants[kelp] == 200 and not next(followup.GetIncoming()),
        "native mailbox discovery must not depend on a paid receipt on the active craft")
    local initial = followup.GetObservedMail()
    assert(initial[fish] == 800 and initial[kelp] == 200,
        "Pending knows the owned mailbox stock even with an empty purchase ledger")
    local readsAfterFirst = reads
    for _ = 1, 20 do assert(followup.GetObservedMail() == initial) end
    assert(reads == readsAfterFirst, "repeated Pending reads reuse the current inventory observation")
    local selections = collector.PlanMail(mailAttachments(discovered), 2)
    assert(#selections == 40 and not followup.GetReview(),
        "only the feasible combined fish and kelp pickup is staged before the next missing ingredient")
    local row = selections[1]
    assert(not collector.CanTakeMail(row.itemID, row.quantity, row.link, 2)
        and collector.CanTakeMail(row.itemID, row.quantity, row.link, 2, row),
        "untracked auction stock needs a current authorized native attachment")

    native, nativeVersion = {[fish] = 160, [kelp] = 40}, nativeVersion + 1
    setBags({[fish] = 640, [kelp] = 160})
    version = version + 1
    assert(queue.CreditAcquisition(discoveryJob, rows[fish].id, 640, 640) == 640)
    assert(queue.CreditAcquisition(discoveryJob, rows[kelp].id, 160, 160) == 160)
    local afterTake = followup.GetObservedMail()
    assert(afterTake[fish] == 160 and afterTake[kelp] == 40 and reads > readsAfterFirst,
        "the settled batch and newer inbox observation refresh together")
    assert(#collector.PlanMail(mailAttachments(native), 2) == 0,
        "the owner leaves the rest in mail when the carried batch is ready for its next source")

    inventory.GetRevision, inventory.InformationalMailCount, Flux.Mail.GetLogisticsObservedMail = nil, nil, nil
end

do
    assert(queue.Initialize({}))
    local initial = {[oil] = 200, [empty] = 200, [kelp] = 200, [leaded] = 200}
    setBags(initial)
    local function preview()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 200, inventory = initial, destination = {actorKey = actor, locationKey = "bags"},
            choices = {[oil] = {source = "Make", useOwned = true}, [fish] = {source = "Buy"}}, quotes = {[fish] = 20}})
    end
    local tail = assert(queue.Accept(preview(), preview))
    local precursor, root = tail.tasks[1], tail.tasks[2]
    local receipt = assert(queue.GetRequirements(tail)[1])
    assert(receipt.itemID == fish and receipt.quantity == 400 and precursor.executions == 200 and root.executions == 200)
    receipt.requirement.auctionAwaiting = 400
    assert(queue.CreditAcquisition(tail, receipt.id, 398, 398) == 398)
    assert(queue.Begin(tail, precursor, {batch = 199, beforeOutput = 200, recipeId = makeOil}))
    queue.CraftEvent(tail, precursor, 199, 199)
    assert(queue.Reconcile(tail, precursor, 399))
    assert(queue.Begin(tail, root, {batch = 199, beforeOutput = 0, recipeId = makePotion}))
    queue.CraftEvent(tail, root, 199, 199)
    setBags({[oil] = 2, [kelp] = 1, [leaded] = 1, [potion] = 199})
    assert(queue.Reconcile(tail, root, 199) and queue.OutstandingOutput(tail) == 1
        and receipt.requirement.auctionAwaiting == 2)

    local attachments = mailAttachments({[fish] = 2})
    local selected = collector.PlanMail(attachments, 2)
    assert(#selected == 1 and selected[1] == attachments[1]
        and collector.CanTakeMail(fish, 2, link(fish), 2, selected[1]),
        "collect the final paid attachment even when carried oil already covers the last potion")

    local slots, specialty = generalSlots, reagentSlots
    generalSlots, reagentSlots = #bag + 2, 0
    assert(#collector.PlanMail(attachments, 2) == 0,
        "collecting a paid remainder still preserves the mailbox bag reserve")
    generalSlots, reagentSlots = slots, specialty
    receipt.requirement.auctionAwaiting = 0
    assert(#collector.PlanMail(attachments, 2) == 0,
        "unpaid surplus does not become an authorized pickup")
    receipt.requirement.auctionAwaiting = 2

    assert(queue.Begin(tail, root, {batch = 1, beforeOutput = 199, recipeId = makePotion}))
    queue.CraftEvent(tail, root, 1, 1)
    setBags({[potion] = 200})
    assert(queue.Reconcile(tail, root, 200) and tail.status == "queued" and precursor.completedExecutions == 199)
    assert(#collector.PlanMail(attachments, 2) == 1,
        "crafting the last potion first still leaves its paid attachment collectable")
    setBags({[potion] = 200, [fish] = 2})
    assert(queue.CreditAcquisition(tail, receipt.id, 2, 2) == 2 and tail.status == "complete")
end

do
    local silk, bolt, leather, thread, dye, pack = 4306, 4305, 4234, 2321, 2605, 5764
    local boltRecipe, packRecipe = 1483, 6693
    for _, itemID in ipairs({silk, bolt, leather, thread, dye, pack}) do
        itemIDs[#itemIDs + 1], stackSizes[itemID] = itemID, itemID == pack and 1 or 20
    end
    local savedGeneral, savedReagent = generalSlots, reagentSlots
    generalSlots, reagentSlots = 59, 0
    setBags({[silk] = 300})
    local tailoring = {characterKey = actor, revision = 2, byOutput = {[bolt] = {boltRecipe}}, recipesById = {
        [boltRecipe] = {id = boltRecipe, professionId = 197, characterKey = actor, learned = true, completeness = "complete",
            yield = 1, outputKind = "item", outputItemID = bolt, outputLink = link(bolt), reagents = {{itemID = silk, quantity = 4}}},
        [packRecipe] = {id = packRecipe, professionId = 197, characterKey = actor, learned = true, completeness = "complete",
            yield = 1, outputKind = "item", outputItemID = pack, outputLink = link(pack), reagents = {
                {itemID = bolt, quantity = 5}, {itemID = leather, quantity = 3}, {itemID = thread, quantity = 3},
                {itemID = dye, quantity = 1}}},
    }}
    local function estimate(itemID)
        return {itemID = itemID, unit = "item", source = "vendor", estimate = true,
            bundleSize = 1, bundlePrice = 90, unitPrice = 90, provenance = "fixture"}
    end
    local function preview()
        return FC.Planner.Preview({catalog = tailoring, characterKey = actor, rootRecipeId = packRecipe, quantity = 15,
            inventory = carried, destination = {actorKey = actor, locationKey = "bags"}, quotes = {[leather] = 320},
            choices = {[bolt] = {source = "Make"}, [leather] = {source = "Buy"},
                [thread] = {source = "Vendor"}, [dye] = {source = "Vendor"}},
            vendorEstimates = {[thread] = estimate(thread), [dye] = estimate(dye)}})
    end
    assert(queue.Initialize({}))
    local packs = assert(queue.Accept(preview(), preview))
    local rows, offered, leatherReceipt = queue.GetRequirements(packs), {}
    for _, entry in ipairs(rows) do
        offered[entry.itemID] = entry.quantity
        if entry.itemID == leather then leatherReceipt = entry.requirement end
    end
    assert(offered[leather] == 45 and offered[thread] == 45 and offered[dye] == 15)
    local vendors = {[thread] = {demand = 45, increment = 1, live = {}}, [dye] = {demand = 15, increment = 1, live = {}}}
    local whole = assert(logistics.PlanCraftAcquisition(rows, nil, {surface = "vendor", vendorByItem = vendors, reserveSlots = 2}))
    assert(whole.fullIntake and whole.task.recipeId == boltRecipe and whole.stageExecutions == 75
        and whole.quantities[thread] == 45 and whole.quantities[dye] == 15 and whole.futureQuantities[leather] == 45,
        "buy and shop for the finished bags' materials before making any Silk Bolts when the full order fits")
    assert(whole.intakeQuantities[leather] == 45 and whole.intakeQuantities[thread] == 45 and whole.intakeQuantities[dye] == 15,
        "the whole basket's intake includes all sources and retains the reserve")
    assert(logistics.ShouldAcquireBeforeCraft(packs, whole.task)
        and not logistics.ShouldAcquireBeforeCraft(packs, whole.rootTask),
        "only the prerequisite waits for the full-order supplies")
    local review = assert(followup.GetReview())
    assert(review.jobId == packs.id and review.itemID == leather and review.quantity == 45,
        "Pending takes the direct auction requirement before vendor alternatives")
    local savedAuctionFrame = AuctionFrame
    AuctionFrame = {IsShown = function() return true end}
    local passiveVendor = assert(followup.GetVendorStage())
    assert(not passiveVendor.canBuy and not passiveVendor.beforeMail,
        "a passive vendor reminder cannot hide Shopping at the open auction house")
    AuctionFrame = savedAuctionFrame

    leatherReceipt.auctionAwaiting = 45
    local attachments = {
        {index = 1, slot = 1, itemID = leather, quantity = 20, link = link(leather)},
        {index = 2, slot = 1, itemID = leather, quantity = 20, link = link(leather)},
        {index = 3, slot = 1, itemID = leather, quantity = 5, link = link(leather)},
    }
    assert(#collector.PlanMail(attachments, 2) == 3,
        "the roomy mailbox visit takes the whole Heavy Leather delivery before the bolts")
    local pending = assert(logistics.PlanCraftAcquisition(rows, offered,
        {surface = "review", vendorByItem = {}, reserveSlots = 2, fullIntakeOnly = true}))
    assert(pending.fullIntake and pending.pendingQuantities[leather] == 45 and not pending.futureQuantities[leather]
        and pending.futureQuantities[thread] == 45 and pending.futureQuantities[dye] == 15,
        "the pure full-order check keeps paid mailbox stock distinct from reagents still to buy")

    generalSlots = #bag + 7
    local squeezed, checked = logistics.PlanCraftAcquisition(rows, offered,
        {surface = "review", vendorByItem = {}, reserveSlots = 2, fullIntakeOnly = true})
    assert(checked and not squeezed and not logistics.ShouldAcquireBeforeCraft(packs, whole.task),
        "when the ingredients cannot all fit up front, let the bolts free space")
    local staged = assert(logistics.PlanCraftAcquisition(rows, nil, {surface = "vendor", vendorByItem = vendors, reserveSlots = 2}))
    assert(not staged.fullIntake and staged.task.recipeId == boltRecipe and not next(staged.quantities),
        "reagents for a later step still wait when only the next craft fits at the current stage")

    generalSlots, reagentSlots = 59, 0
    setBags({[silk] = 300, [leather] = 45, [thread] = 45, [dye] = 15})
    for _, entry in ipairs(rows) do
        assert(queue.CreditAcquisition(packs, entry.id, entry.quantity, carried[entry.itemID]) == entry.quantity)
    end
    assert(not logistics.ShouldAcquireBeforeCraft(packs, whole.task) and queue.CanProcess(packs, whole.task, 75),
        "confirmed acquisitions release all 75 intermediate casts")
    generalSlots, reagentSlots = savedGeneral, savedReagent
end

do
    assert(queue.Initialize({}))
    local general, specialty = generalSlots, reagentSlots
    generalSlots, reagentSlots = 8, 0
    setBags({[empty] = 2})
    local firstRecipe, secondRecipe = 731201, 731202
    local collection = {characterKey = actor, revision = 3, byOutput = {}, recipesById = {
        [firstRecipe] = {id = firstRecipe, professionId = 171, characterKey = actor,
            learned = true, completeness = "complete", yield = 1, outputKind = "item", outputItemID = oil,
            outputLink = link(oil), reagents = {{itemID = fish, quantity = 2}, {itemID = empty, quantity = 1}}},
        [secondRecipe] = {id = secondRecipe, professionId = 171, characterKey = actor,
            learned = true, completeness = "complete", yield = 1, outputKind = "item", outputItemID = potion,
            outputLink = link(potion), reagents = {{itemID = kelp, quantity = 2}, {itemID = empty, quantity = 1}}},
    }}
    local function accept(recipeID, itemID)
        local function preview()
            return FC.Planner.Preview({catalog = collection, characterKey = actor, rootRecipeId = recipeID,
                quantity = 1, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                choices = {[itemID] = {source = "Buy"}}, quotes = {[itemID] = 20}})
        end
        local accepted = assert(queue.Accept(preview(), preview))
        queue.GetRequirements(accepted)[1].requirement.auctionAwaiting = 2
        return accepted
    end
    local first, second = accept(firstRecipe, fish), accept(secondRecipe, kelp)
    local attachments = mailAttachments({[fish] = 2, [kelp] = 2})
    local selected = collector.PlanMail(attachments, 2)
    assert(#selected == 2 and selected[1] == attachments[1] and selected[2] == attachments[2],
        "one roomy mailbox pass can collect exact attachments for two queued jobs")
    generalSlots = 5
    local fitting = collector.PlanMail(attachments, 2)
    assert(#fitting == 2 and fitting[1] == attachments[1] and fitting[2] == attachments[2],
        "both orders fit with room for their two output stacks and the collection reserve")
    generalSlots = 4
    local tight = collector.PlanMail(attachments, 2)
    assert(#tight == 1 and tight[1] == attachments[1],
        "leave room for recipe output when two orders fit alone but cannot share an intake")

    generalSlots = 8
    setBags({[empty] = 1})
    local plans = {
        {job = first, fullIntake = true, intakeQuantities = {[fish] = 2},
            stages = {{task = first.tasks[1], executions = 1, inputs = {[fish] = 2, [empty] = 1}}}},
        {job = second, fullIntake = true, intakeQuantities = {[kelp] = 2},
            stages = {{task = second.tasks[1], executions = 1, inputs = {[kelp] = 2, [empty] = 1}}}},
    }
    assert(not logistics.CanFitQueuedCraftIntake(plans, 2),
        "two orders cannot both use the same unreserved carried reagent")
    setBags({[empty] = 2})
    assert(logistics.CanFitQueuedCraftIntake(plans, 2),
        "the shared bag simulation admits both when enough unreserved reagents exist")
    plans[2].stages[1].inputs[oil] = 1
    assert(not logistics.CanFitQueuedCraftIntake(plans, 2),
        "another order cannot consume the first order's promised finished output")
    plans[2].stages[1].inputs[oil] = nil

    local thirdRecipe = 731203
    collection.recipesById[thirdRecipe] = {id = thirdRecipe, professionId = 171, characterKey = actor,
        learned = true, completeness = "complete", yield = 1, outputKind = "item", outputItemID = leaded,
        outputLink = link(leaded), reagents = {{itemID = empty, quantity = 1}}}
    local function heldPreview()
        return FC.Planner.Preview({catalog = collection, characterKey = actor, rootRecipeId = thirdRecipe,
            quantity = 1, inventory = {[empty] = 1}, destination = {actorKey = actor, locationKey = "bags"}})
    end
    local holding = assert(queue.Accept(heldPreview(), heldPreview))
    assert(holding.reservations[tostring(empty)] == 1 and not logistics.CanFitQueuedCraftIntake(plans, 2),
        "other jobs' held inventory cannot be used to approve the pooled intake")
    generalSlots, reagentSlots = general, specialty
end

do
    local craftEvent
    CreateFrame = function()
        return {RegisterEvent = function() end, SetScript = function(_, _, handler) craftEvent = handler end}
    end
    local registerFollowup = onReady
    assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", FC)
    assert(loadfile("FluxCraft/Execution.lua"))("FluxLogistics", FC)
    registerFollowup()

    local profession, prepared
    FC.InventoryAdapter.GetRevision = function() return "one-slot:bags:" .. bagRevision end
    FC.Clients.CurrentProfessionID = function() return profession, 1 end
    FC.Clients.Resolve = function(task)
        assert(task.recipeId == makeOil)
        return {kind = "forever", recipeID = makeOil, maxYield = 1, outputLink = link(oil)}
    end
    FC.Clients.Craft = function(task, _, count, begin)
        assert(task.recipeId == makeOil)
        prepared = {count = count, begin = begin}
        return true, nil, "native_click", count
    end
    Flux.Mail.GetSetting = function() return 2 end
    generalSlots, reagentSlots = 85, 0
    local vendorEstimate = {itemID = empty, unit = "item", source = "vendor", estimate = true,
        bundleSize = 1, bundlePrice = 4, unitPrice = 4, provenance = "fixture"}
    local leadedEstimate = {itemID = leaded, unit = "item", source = "vendor", estimate = true,
        bundleSize = 1, bundlePrice = 36, unitPrice = 36, provenance = "fixture"}
    local function preview()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 400, destination = {actorKey = actor, locationKey = "bags"},
            quotes = {[fish] = 20, [kelp] = 40},
            vendorEstimates = {[empty] = vendorEstimate, [leaded] = leadedEstimate},
            choices = {[oil] = {source = "Make"}, [fish] = {source = "Buy"}, [kelp] = {source = "Buy"},
                [empty] = {source = "Vendor"}, [leaded] = {source = "Vendor"}}})
    end

    local function prepareOrder(exactReceipt)
        observedMailbox = {}
        setBags({})
        assert(queue.Initialize({}))
        local order = assert(queue.Accept(preview(), preview))
        local entries = {}
        for _, entry in ipairs(queue.GetRequirements(order)) do entries[entry.itemID] = entry end
        assert(order.tasks[1].recipeId == makeOil and order.tasks[2].recipeId == makePotion)

        -- In the exact receipt case, the last vial only replaces previously reserved stock.
        local reservedBefore = exactReceipt and 177 or 176
        setBags({[fish] = 472, [empty] = reservedBefore, [kelp] = 400, [oil] = 6})
        for itemID, quantity in pairs({[fish] = 472, [empty] = reservedBefore, [kelp] = 400}) do
            assert(queue.CreditAcquisition(order, entries[itemID].id, quantity, quantity) == quantity)
        end
        setBags({[fish] = 472, [empty] = 176, [kelp] = 400, [oil] = 6})
        local receipt = {kind = "vendor", status = "issued", index = entries[empty].id, source = "fixture",
            before = 176, quantity = 144, startedAt = 1}
        assert(queue.AddVendorAcquisition(order, receipt))
        setBags({[fish] = 932, [empty] = exactReceipt and 320 or 319, [kelp] = 400, [oil] = 6})
        assert(queue.CreditAcquisition(order, entries[empty].id, 143, carried[empty]) == 143 and receipt.credited == 143)
        assert(FC.Clients.GetGenericFreeSlots() == 1)

        profession = 171
        assert(not followup.GetReady(true), "an issued vendor purchase still blocks another native action")
        receipt.status, receipt.blocksAutomaticPurchase = "uncertain", true
        entries[empty].requirement.autoBuyBlocked = true
        return order, entries, receipt
    end

    local exactOrder, exactEntries, exactReceipt = prepareOrder(true)
    local exactVialRemainder = exactEntries[empty].requirement.remaining
    assert(exactOrder.reservations[tostring(empty)] == 320)
    onInventoryChanged(nil, FC.InventoryAdapter.GetStatus(), {regions = {bags = true}})
    assert(not exactOrder.acquisition and exactReceipt.status == "confirmed" and exactReceipt.credited == 144
        and exactOrder.reservations[tostring(empty)] == 320 and not exactEntries[empty].requirement.autoBuyBlocked
        and exactEntries[empty].requirement.remaining == exactVialRemainder,
        "the exact observed delivery settles the receipt without reserving or crediting the last vial twice")
    local fullBatch = assert(followup.GetReady(true))
    assert(fullBatch.itemID == oil and fullBatch.quantity == 320 and fullBatch.freeSlots > 0,
        "once the bag stock has reconciled, the craft can use all 320 vials with only one initial slot")

    local order, entries, receipt = prepareOrder(false)
    local oilTask = order.tasks[1]
    local attachment = mailAttachments({[fish] = 20})[1]
    entries[fish].requirement.auctionAwaiting = 20
    observedMailbox = {[fish] = 20}
    local vialRemainder = entries[empty].requirement.remaining
    assert(#collector.PlanMail({attachment}, 2) == 0 and not collector.CanTakeMail(fish, 20, link(fish), 2, attachment),
        "the full attachment cannot fit while preserving the mailbox reserve")

    profession = nil
    local opener = assert(followup.GetProfession(true), "the mailbox can offer the profession that frees space")
    assert(opener.itemID == oil and opener.quantity == 236 and opener.freeSlots > 0)
    profession = 171
    local action = assert(followup.GetReady(true), "the uncertain purchase must leave confirmed materials craftable")
    assert(action.itemID == oil and action.quantity == 236 and action.freeSlots == opener.freeSlots)
    assert(order.acquisition == receipt and receipt.credited == 143)
    assert(followup.Process(action) and prepared.count == 236 and prepared.begin(prepared.count))
    craftEvent(nil, "TRADE_SKILL_CRAFT_BEGIN", makeOil)
    craftEvent(nil, "TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = oil, quantity = prepared.count, operationID = 1})
    setBags({[fish] = 932 - 2 * prepared.count, [empty] = 319 - prepared.count, [kelp] = 400,
        [oil] = 6 + prepared.count})
    craftEvent(nil, "BAG_UPDATE_DELAYED")
    assert(oilTask.completedExecutions == 236 and order.status == "queued" and queue.OutstandingOutput(order) == 400)
    assert(not order.acquisition and receipt.credited == 143 and receipt.status == "uncertain"
        and entries[empty].requirement.remaining == vialRemainder and entries[empty].requirement.autoBuyBlocked,
        "spending confirmed vials archives the old receipt without crediting its missing vial or authorizing a rebuy")
    local pickup = collector.PlanMail({attachment}, 2)
    assert(followup.GetIncoming()[fish] == 20 and #pickup == 1 and pickup[1] == attachment
        and collector.CanTakeMail(fish, 20, link(fish), 2, attachment),
        "the same mail remains available after crafting opens space for its whole attachment")
end
print("One-slot Blackmouth Oil crafting and vendor receipt continuation passed")

do
    local savedGeneral, savedReagent = generalSlots, reagentSlots
    local savedMerchant, savedAuction, savedMoney, savedPolicy = MerchantFrame, AuctionFrame, GetMoney, Flux.RestockPolicy
    local savedResolve, savedProfession = FC.Clients.Resolve, FC.Clients.CurrentProfessionID
    local originalRecipes = catalog.recipesById
    local offer = {offerId = "fixture-vendor", kind = "vendor", itemID = leaded, itemLink = link(leaded),
        actorKey = actor, unit = "item", qualified = true, bundleSize = 5, bundlePrice = 180, availableUnits = 2000,
        marketContext = "fixture-vendor", locationKey = "fixture-vendor"}
    local function prepareWave(leadedSource, snapshot)
        local completed = snapshot and snapshot.completed or 100
        local vials = snapshot and snapshot.vials or 5
        local fishCount = snapshot and snapshot.fish or 370
        local freeSlots = snapshot and snapshot.freeSlots or 8
        generalSlots, reagentSlots = 85, 0
        observedMailbox = {}
        setBags({[oil] = 626, [kelp] = 400, [leaded] = completed + vials, [fish] = fishCount})
        assert(queue.Initialize({}))
        local function estimate(itemID, price)
            return {itemID = itemID, unit = "item", source = "vendor", estimate = true,
                bundleSize = 5, bundlePrice = price, unitPrice = price / 5, provenance = "fixture"}
        end
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 400, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[fish] = 20, [leaded] = 24, [kelp] = 40},
                choices = {[oil] = {source = "Make", useOwned = true}, [fish] = {source = "Buy"},
                    [empty] = {source = "Vendor"}, [leaded] = {source = leadedSource}, [kelp] = {source = "Buy"}},
                vendorEstimates = {[empty] = estimate(empty, 20), [leaded] = estimate(leaded, 180)}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local materials = {}
        for _, entry in ipairs(queue.GetRequirements(order)) do materials[entry.itemID] = entry end
        local final = order.tasks[2]
        assert(final.recipeId == makePotion
            and queue.Begin(order, final, {batch = completed, beforeOutput = 0, recipeId = makePotion}))
        queue.CraftEvent(order, final, completed, completed)
        setBags({[potion] = completed, [oil] = 626 - completed * 2, [kelp] = 400 - completed,
            [leaded] = vials, [fish] = fishCount})
        assert(queue.Reconcile(order, final, completed))
        if snapshot then
            generalSlots = #bag + freeSlots
            setBags(carried)
        end
        assert(FC.Clients.GetGenericFreeSlots() == freeSlots and queue.OutstandingOutput(order) == 400 - completed)
        assert(materials[leaded].quantity == 400 - completed - vials)
        return order, materials
    end

    MerchantFrame, AuctionFrame = nil, nil
    FC.Clients.CurrentProfessionID = function() return 171, 1 end
    FC.Clients.Resolve = function(task)
        local recipe = originalRecipes[task.recipeId]
        return {kind = "forever", recipeID = recipe.id, maxYield = 1, outputLink = recipe.outputLink}
    end
    local order, materials = prepareWave("Vendor")
    local carriedCraft, carriedCasts = FC.Execution.GetReadyRestockCraft(order)
    assert(carriedCraft.outputItemID == potion and carriedCasts == 5,
        "carried oil, kelp and vials make the immediate five-pot craft available")
    local nextVendor = assert(followup.GetVendorStage())
    local pendingCraft = assert(followup.GetReady())
    assert(pendingCraft.itemID == potion and pendingCraft.quantity == 5 and not nextVendor.canBuy
        and nextVendor.items[leaded] > 20,
        "Pending can show the five ready crafts while a larger vendor wave requires opening the merchant")

    local bought, purchases = 0, 0
    GetMoney = function() return 1000000 end
    MerchantFrame = {IsShown = function() return true end}
    local merchantPolicy = {version = 1,
        GetAcquisitions = function(itemID) return itemID == leaded and {offer} or {} end,
        ExecuteAcquisition = function(live, quantity, validate)
            assert(live == offer and validate(live, quantity, quantity * 36))
            bought, purchases = bought + quantity, purchases + 1
            carried[leaded] = carried[leaded] + quantity
            setBags(carried)
            return true, nil, quantity
        end,
    }
    Flux.RestockPolicy = merchantPolicy
    local merchant = assert(followup.GetVendorStage())
    local plannedVials = merchant.items[leaded]
    assert(merchant.canBuy and plannedVials >= 60 and plannedVials < 295 and not merchant.items[empty],
        "the live merchant recommends several stacks of the final reagent when existing oil is ready to use")
    generalSlots = #bag + 4
    setBags(carried)
    assert(not followup.BuyVendorStage(merchant.key) and purchases == 0,
        "the old merchant action cannot buy after the bag budget changes")
    generalSlots = 85
    setBags(carried)
    merchant = assert(followup.GetVendorStage())
    plannedVials = merchant.items[leaded]
    assert(followup.BuyVendorStage(merchant.key) and purchases > 0 and bought == plannedVials
        and queue.OutstandingOutput(order) == 300
        and materials[leaded].requirement.remaining == 295 - bought,
        "the confirmed purchases match the displayed wave and the rest of the queue remains intact")
    MerchantFrame = nil
    local freeBeforeCraft = FC.Clients.GetGenericFreeSlots()
    local nextCraft = assert(followup.GetReady())
    assert(nextCraft.itemID == potion and nextCraft.quantity == bought + 5
        and nextCraft.quantity > freeBeforeCraft * stackSizes[potion],
        "output made in slots released by the craft permits more potions than the static free-slot count")
    local final = order.tasks[2]
    assert(final.recipeId == makePotion
        and queue.Begin(order, final, {batch = nextCraft.quantity, beforeOutput = carried[potion], recipeId = makePotion}))
    queue.CraftEvent(order, final, nextCraft.quantity, nextCraft.quantity)
    local completed = nextCraft.quantity
    setBags({[potion] = 100 + completed, [oil] = 426 - completed * 2, [kelp] = 300 - completed,
        [fish] = 370})
    assert(queue.Reconcile(order, final, carried[potion]) and queue.OutstandingOutput(order) == 300 - completed,
        "only completed final crafts reduce the original order")
    MerchantFrame = {IsShown = function() return true end}
    local continuation = assert(followup.GetVendorStage())
    assert(continuation.canBuy and continuation.key ~= merchant.key
        and continuation.items[leaded] > 0 and continuation.items[leaded] < plannedVials,
        "the next shopping wave uses the room and outstanding demand after making the first batch")

    MerchantFrame, Flux.RestockPolicy = nil, nil
    logisticsEvents.MERCHANT_CLOSED()
    local shown = function() return true end
    AuctionFrame = {IsShown = shown, IsVisible = shown}
    order, materials = prepareWave("Buy")
    local review = assert(followup.GetReview())
    assert(review.itemID == leaded and review.quantity >= 60 and review.quantity < 295,
        "Pending at the auction house offers the next feasible wave instead of the full unpaid requirement")
    local all = logistics.GetAuctionShoppingRequirements()
    assert(#all == 1 and all[1].itemID == leaded and all[1].quantity == 295,
        "the explicit Shopping List still covers the full queue")
    assert(followup.OpenReview(review) and openedShopping.itemID == leaded
        and openedShopping.batch and openedShopping.quantity == review.quantity,
        "the bounded Pending offer forwards the batch to the relevant auction row")

    local scoped = materials[leaded]
    scoped.shoppingBatch = {quantity = 12, before = 295}
    scoped.requirement.auctionLots = {{quantity = 5, total = 120, count = 59}}
    local indivisible = assert(logistics.GetAuctionNeed(scoped, nil, {}))
    assert(indivisible.toBuy == 12 and indivisible.stackSize == 5 and not indivisible.lotBlocked,
        "an approved five-unit lot fits inside the twelve-unit staged limit")
    scoped.requirement.auctionLots = nil
    scoped.shoppingBatch = {quantity = openedShopping.quantity, before = 295}
    local native = FluxAuctionRestock
    local savedPrepare = native.PrepareLogistics
    local quote
    native.PrepareLogistics = function(request, quantity, authorize)
        quote = {request = request, quantity = quantity, authorize = authorize}
        return true
    end
    assert(logistics.PrepareAuction(scoped, 295, true) and quote.quantity == review.quantity
        and quote.authorize(quote.request, quote.quantity) and not quote.authorize(quote.request, quote.quantity + 1),
        "the native offer remains capped when opened through Pending")
    generalSlots = #bag + 4
    setBags(carried)
    assert(not followup.OpenReview(review) and not quote.authorize(quote.request, quote.quantity),
        "a stale wave cannot open or buy after available room shrinks")
    native.PrepareLogistics = savedPrepare
    generalSlots = 85
    setBags(carried)

    materials[leaded].requirement.auctionAwaiting = 295
    observedMailbox = {[leaded] = 295}
    local attachments = {}
    for previous = 0, 294, stackSizes[leaded] do
        attachments[#attachments + 1] = {index = #attachments + 1, slot = 1, itemID = leaded,
            quantity = math.min(295 - previous, stackSizes[leaded]), link = link(leaded)}
    end
    local count = 0
    for _, attachment in ipairs(collector.PlanMail(attachments, 2)) do count = count + attachment.quantity end
    assert(count >= 60 and count < 295
        and logistics.CanFitCraftAcquisitions({[leaded] = count}, {reserveSlots = 2}),
        "the mail pickup is an actionable set of whole attachments that leaves bag room")
    assert(materials[leaded].requirement.auctionAwaiting == 295 and queue.OutstandingOutput(order) == 300,
        "planning a partial mailbox pickup preserves the full paid purchase")

    generalSlots, observedMailbox = 55, {}
    setBags({[kelp] = 20})
    assert(queue.Initialize({}))
    local function previewTwoPurchases()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 20, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
            quotes = {[oil] = 25, [leaded] = 24},
            choices = {[oil] = {source = "Buy"}, [leaded] = {source = "Buy"}, [kelp] = {source = "Use"}}})
    end
    local shoppingOrder = assert(queue.Accept(previewTwoPurchases(), previewTwoPurchases))
    local firstPurchase = assert(followup.GetReview())
    for _, entry in ipairs(queue.GetRequirements(shoppingOrder)) do
        if entry.itemID == firstPurchase.itemID then entry.requirement.auctionAwaiting = firstPurchase.quantity end
    end
    observedMailbox = {[firstPurchase.itemID] = firstPurchase.quantity}
    local secondPurchase = assert(followup.GetReview())
    assert(secondPurchase.itemID ~= firstPurchase.itemID
        and secondPurchase.quantity + firstPurchase.quantity == 60,
        "the same Auction House visit can finish sourcing two compatible mail deliveries")
    AuctionFrame = nil
    assert(not followup.GetReview(), "away from the Auction House, collect the paid materials first")

    local tightOrder = prepareWave("Vendor", {completed = 155, vials = 15, fish = 0, freeSlots = 5})
    local tightFinal = tightOrder.tasks[2]
    local function completeFinal(casts)
        assert(queue.Begin(tightOrder, tightFinal,
            {batch = casts, beforeOutput = carried[potion], recipeId = makePotion}))
        queue.CraftEvent(tightOrder, tightFinal, casts, casts)
        carried[potion] = carried[potion] + casts
        carried[oil] = carried[oil] - casts * 2
        carried[kelp] = carried[kelp] - casts
        carried[leaded] = carried[leaded] - casts
        setBags(carried)
        assert(queue.Reconcile(tightOrder, tightFinal, carried[potion]))
    end

    assert(FC.Clients.GetGenericFreeSlots() == 5 and carried[potion] == 155 and carried[oil] == 316
        and carried[kelp] == 245 and carried[leaded] == 15 and queue.OutstandingOutput(tightOrder) == 245)
    local firstCraft = assert(followup.GetReady())
    assert(firstCraft.itemID == potion and firstCraft.quantity == 15,
        "five empty slots are enough to craft all fifteen potions with the carried vials")

    local startingSlots = generalSlots
    generalSlots = #bag + 1
    setBags(carried)
    local reserve = logistics.GetCraftRestockBagReserve()
    assert(reserve > 0 and not logistics.CanFitCraftAcquisitions({[leaded] = 20}, {reserveSlots = reserve}),
        "buying a stack cannot take the only compatible output slot")
    local resolveFinal = FC.Clients.Resolve
    FC.Clients.Resolve = function(task)
        local live = resolveFinal(task)
        if task == tightFinal then live.maxExecutions = 4 end
        return live
    end
    local lastSlot = assert(followup.GetReady(), "the last slot remains usable for a ready craft")
    assert(lastSlot.itemID == potion and lastSlot.quantity == 4,
        "the four casts can use their final output slot even when they free no new slots")
    FC.Clients.Resolve = resolveFinal
    generalSlots = startingSlots
    setBags(carried)
    completeFinal(firstCraft.quantity)
    assert(queue.OutstandingOutput(tightOrder) == 230 and FC.Clients.GetGenericFreeSlots() == 5)

    MerchantFrame, Flux.RestockPolicy = {IsShown = shown}, merchantPolicy
    local merchantReserve = logistics.GetCraftRestockBagReserve()
    local nextWave = assert(followup.GetVendorStage())
    local nextVials = nextWave.items[leaded]
    assert(nextWave.canBuy and nextVials >= 40 and nextVials < 230 and not nextWave.items[empty],
        "the five-slot continuation buys multiple stacks of the vial that makes more final potions")
    local previouslyBought = bought
    assert(followup.BuyVendorStage(nextWave.key) and bought - previouslyBought == nextVials
        and FC.Clients.GetGenericFreeSlots() >= merchantReserve and queue.OutstandingOutput(tightOrder) == 230,
        "the merchant buys the displayed quantity while keeping output room and unfinished work")
    local afterVendor = assert(followup.GetReady())
    assert(afterVendor.itemID == potion and afterVendor.quantity == nextVials
        and afterVendor.quantity > FC.Clients.GetGenericFreeSlots() * stackSizes[potion],
        "the staged quantity can all be crafted by reusing the slots its ingredients release")

    -- Other carried items now occupy the rest of the compatible slots.
    generalSlots = #bag
    setBags(carried)
    local fullBags = followup.GetVendorStage()
    assert(not followup.GetReady() and (not fullBags or not fullBags.canBuy)
        and queue.OutstandingOutput(tightOrder) == 230,
        "when the next potion has no output slot, the active queue pauses without another purchase")
    carried[potion] = carried[potion] - 25
    setBags(carried)
    local reachableTask, reachableCasts = FC.Execution.GetReadyRestockCraft(tightOrder)
    assert(FC.Clients.GetGenericFreeSlots() == 5 and reachableTask == tightFinal and reachableCasts == nextVials,
        "Process can resume the carried potion batch as soon as the sale clears space")
    MerchantFrame = nil
    logisticsEvents.MERCHANT_CLOSED()
    local afterSale = assert(followup.GetReady())
    assert(afterSale.itemID == potion and afterSale.quantity == nextVials
        and queue.OutstandingOutput(tightOrder) == 230,
        "selling completed potions opens five slots and lets the active queue resume without resetting progress")
    completeFinal(afterSale.quantity)
    assert(queue.OutstandingOutput(tightOrder) == 230 - nextVials)
    MerchantFrame = {IsShown = shown}
    local afterSaleVendor = assert(followup.GetVendorStage())
    assert(afterSaleVendor.canBuy and afterSaleVendor.key ~= nextWave.key and afterSaleVendor.items[leaded] > 0,
        "the next vendor plan follows the new bag state after the resumed craft")

    generalSlots, reagentSlots = savedGeneral, savedReagent
    MerchantFrame, AuctionFrame, GetMoney, Flux.RestockPolicy = savedMerchant, savedAuction, savedMoney, savedPolicy
    FC.Clients.Resolve, FC.Clients.CurrentProfessionID = savedResolve, savedProfession
end
print("Eight-slot Free Action Potion next-wave, craft, auction, and mailbox planning passed")
print("Five-slot Free Action Potion crafting, vendor intake, and sale continuation passed")

do
    local savedGeneral, savedReagent, savedMailbox = generalSlots, reagentSlots, observedMailbox
    local vialVendor = {increment = 1, demand = 2, live = {availableUnits = 2}}
    local emptyEstimate = {itemID = empty, unit = "item", source = "vendor", estimate = true,
        bundleSize = 1, bundlePrice = 4, unitPrice = 4, provenance = "fixture"}

    local function planIntake(surface, potionStack, specialty)
        reagentSlots = specialty and 3 or 0
        generalSlots = (specialty and 3 or 5) + (potionStack > 0 and 1 or 0)
        setBags({[fish] = specialty and 4 or 8, [kelp] = 1, [leaded] = 1, [potion] = potionStack})
        observedMailbox = {}
        assert(queue.Initialize({}))

        local useVendor = surface == "vendor"
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 1, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[empty] = 4}, vendorEstimates = {[empty] = emptyEstimate},
                choices = {[oil] = {source = "Make"}, [empty] = {source = useVendor and "Vendor" or "Buy"}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local requirements = queue.GetRequirements(order)
        local entry = assert(requirements[1])
        assert(#requirements == 1 and entry.itemID == empty and entry.quantity == 2)

        if useVendor then
            local plan, evaluated = logistics.PlanCraftAcquisition(requirements, nil,
                {job = order, surface = "vendor", reserveSlots = 0, vendorByItem = {[empty] = vialVendor}})
            assert(evaluated)
            return plan and plan.quantities[empty] or 0
        end

        entry.requirement.auctionAwaiting = 2
        observedMailbox[empty] = 2
        local attachments = mailAttachments(observedMailbox)
        local selected = collector.PlanMail(attachments, 0)
        if #selected == 0 then return 0 end
        assert(#selected == 1 and selected[1] == attachments[1])
        local wave = assert(logistics.PlanCraftAcquisition(requirements, observedMailbox,
            {job = order, surface = "mail", reserveSlots = 0}))
        local completesPotions = wave.stages[#wave.stages].task.outputItemID == potion
        if potionStack == 4 and not specialty then
            local attachment = selected[1]
            assert(collector.CanTakeMail(empty, attachment.quantity, attachment.link, 0, attachment))
            local singles = {}
            for index = 1, 3 do
                singles[index] = {index = index, slot = 1, itemID = empty, link = link(empty), quantity = 1}
            end
            local grouped = collector.PlanMail(singles, 0)
            assert(#grouped == 2 and grouped[1] == singles[1] and grouped[2] == singles[2],
                "grouped attachments return distinct inbox rows and keep the remaining one in mail")
            local freeBefore = FC.Clients.GetGenericFreeSlots()
            carried[potion] = 5
            setBags(carried)
            assert(FC.Clients.GetGenericFreeSlots() == freeBefore
                and not collector.CanTakeMail(empty, attachment.quantity, attachment.link, 0, attachment),
                "mail pickup rechecks potion headroom even when the number of free slots stays the same")
        end
        return selected[1].quantity, completesPotions
    end

    for _, surface in ipairs({"vendor", "mail"}) do
        local count, completesPotions = planIntake(surface, 0, false)
        assert(surface == "vendor" and count == 0 or surface == "mail" and count == 2 and not completesPotions,
            surface .. " needs distinct starter room for a combined oil and potion wave")
        assert(planIntake(surface, 4, false) == 2,
            surface .. " intake can use matching partial potion-stack headroom")
        count, completesPotions = planIntake(surface, 5, false)
        assert(surface == "vendor" and count == 0 or surface == "mail" and count == 2 and not completesPotions,
            surface .. " intake with a full potion stack can stage only oil if the combined wave cannot fit")
        count, completesPotions = planIntake(surface, 0, true)
        assert(surface == "vendor" and count == 0 or surface == "mail" and count == 2 and not completesPotions,
            surface .. " intake cannot use a reagent-only slot as potion headroom")
        assert(planIntake(surface, 4, true) == 2,
            surface .. " intake can reserve a reagent slot for oil and partial stack space for potions")
    end
    generalSlots, reagentSlots, observedMailbox = savedGeneral, savedReagent, savedMailbox
end
print("Vendor and mail intake protect compatible slots for intermediate and final craft output")

do
    local savedGeneral, savedReagent, savedMailbox = generalSlots, reagentSlots, observedMailbox
    local savedMerchant, savedMoney, savedPolicy = MerchantFrame, GetMoney, Flux.RestockPolicy
    local estimate = {itemID = leaded, source = "vendor", estimate = true, unit = "item",
        bundleSize = 5, bundlePrice = 180, unitPrice = 36, provenance = "fixture"}
    local function observeBags(stock)
        setBags(stock)
        -- Emptying a five-kelp stack lets each group of five potions make
        -- room for the next stack of output.
        for index = #bag, 1, -1 do
            local stack = bag[index]
            if stack.itemID == kelp then
                table.remove(bag, index)
                for _ = 1, stack.stackCount / 5 do
                    bag[#bag + 1] = {itemID = kelp, stackCount = 5, isLocked = false, hyperlink = link(kelp)}
                end
            end
        end
        assert(#bag <= generalSlots)
    end

    for _, surface in ipairs({"vendor", "mail"}) do
        local useVendor = surface == "vendor"
        generalSlots, reagentSlots = 60, 0
        observedMailbox = useVendor and {} or {[leaded] = 40}
        observeBags({[oil] = 80, [kelp] = 60, [empty] = 120, [fish] = 240})
        generalSlots = #bag + 3
        assert(queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 60, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[leaded] = 36}, vendorEstimates = {[leaded] = estimate},
                choices = {[oil] = {source = "Make", useOwned = true},
                    [leaded] = {source = useVendor and "Vendor" or "Buy"}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local entries = queue.GetRequirements(order)
        assert(#entries == 1 and entries[1].itemID == leaded and entries[1].quantity == 60
            and order.tasks[1].outputItemID == oil and order.tasks[1].status == "pending"
            and FC.Clients.GetGenericFreeSlots() == 3)
        if not useVendor then entries[1].requirement.auctionAwaiting = 40 end
        local offer = {offerId = "wave-only-vendor", kind = "vendor", itemID = leaded, itemLink = link(leaded),
            actorKey = actor, unit = "item", qualified = true, bundleSize = 5, bundlePrice = 180, availableUnits = 40,
            marketContext = "wave-only-vendor", locationKey = "wave-only-vendor"}
        local vendorByItem = useVendor and {[leaded] = {increment = 5, demand = 40, live = offer}} or nil
        local wave = assert(logistics.PlanCraftAcquisition(entries, observedMailbox, {job = order, surface = surface,
            reserveSlots = 1, vendorByItem = vendorByItem}))
        assert(wave.task.outputItemID == potion and wave.stageExecutions == 40 and #wave.stages == 1
            and wave.quantities[leaded] == 40,
            surface .. " leaves one starter slot for the potions this wave while future oil stays queued")

        if useVendor then
            local purchased = 0
            MerchantFrame = {IsShown = function() return true end}
            GetMoney = function() return 1000000 end
            Flux.RestockPolicy = {version = 1,
                GetAcquisitions = function(itemID) return itemID == leaded and {offer} or {} end,
                ExecuteAcquisition = function(live, quantity, validate)
                    assert(live == offer and validate(live, quantity, quantity * 36))
                    carried[leaded] = (carried[leaded] or 0) + quantity
                    purchased = purchased + quantity
                    observeBags(carried)
                    return true, nil, quantity
                end,
            }
            local quoted = assert(followup.GetVendorStage())
            local itemID, quantity = logistics.GetPlannedVendorMaterial(order)
            assert(itemID == leaded and quantity == 40, "the workbench reads the published merchant wave")
            assert(quoted.canBuy and quoted.items[leaded] == 40 and followup.BuyVendorStage(quoted.key)
                and purchased == 40 and FC.Clients.GetGenericFreeSlots() == 1,
                "the live merchant preflight authorizes both stacks with room for this wave's output")
            MerchantFrame, GetMoney, Flux.RestockPolicy = savedMerchant, savedMoney, savedPolicy
            logisticsEvents.MERCHANT_CLOSED()
        else
            local first = {index = 1, slot = 1, itemID = leaded, quantity = 20, link = link(leaded)}
            local second = {index = 2, slot = 1, itemID = leaded, quantity = 20, link = link(leaded)}
            local selected = collector.PlanMail({first, second}, 1)
            assert(#selected == 2 and selected[1] == first and selected[2] == second
                and collector.CanTakeMail(leaded, first.quantity, first.link, 1, first),
                "the mailbox quotes both intact stacks for the potion-only wave")
            carried[leaded], observedMailbox[leaded] = first.quantity, second.quantity
            observeBags(carried)
            onInventoryChanged(nil, FC.InventoryAdapter.GetStatus(), {regions = {bags = true}})
            assert(FC.Clients.GetGenericFreeSlots() == 2 and entries[1].requirement.auctionAwaiting == 20
                and collector.CanTakeMail(leaded, second.quantity, second.link, 1, second),
                "the same wave leaves room to collect the second attachment after the first is confirmed")
        end
        assert(queue.OutstandingOutput(order) == 60 and order.tasks[1].status == "pending",
            "intake leaves the remaining oil and final crafts queued")
    end
    generalSlots, reagentSlots, observedMailbox = savedGeneral, savedReagent, savedMailbox
end
print("Three-slot potion intake reserves output space for the current wave")

do
    local savedGeneral, savedReagent, savedMailbox = generalSlots, reagentSlots, observedMailbox
    local clients, inventory, container = FC.Clients, Flux.Inventory, Flux.Container
    local find, getInfo, getFree = inventory.Find, container.GetItemInfo, container.GetNumFreeSlots
    local resolve, profession, snapshot = clients.Resolve, clients.CurrentProfessionID, clients.GetCraftAcquisitionSnapshot
    local reagentBag, captures = {}, 0
    clients.Resolve = function(task)
        return {kind = "forever", maxYield = 1, outputLink = recipes[task.recipeId].outputLink}
    end
    clients.CurrentProfessionID = function() return 171, 1 end
    clients.GetCraftAcquisitionSnapshot = function(...)
        captures = captures + 1
        return snapshot(...)
    end
    inventory.Find = function(itemID, ...)
        local stacks = find(itemID, ...)
        for slot, stack in ipairs(reagentBag) do
            if stack.itemID == itemID then
                stacks = stacks or {}
                stacks[#stacks + 1] = {bag = 5, slot = slot, region = "bags", link = stack.hyperlink}
            end
        end
        return stacks
    end
    container.GetItemInfo = function(bagID, slot)
        if bagID == 5 then return reagentBag[slot] end
        return getInfo(bagID, slot)
    end
    container.GetNumFreeSlots = function(bagID)
        if bagID == 5 then return reagentSlots - #reagentBag, 0 end
        return getFree(bagID)
    end

    local offer = {increment = 5, demand = 20, live = {availableUnits = 20}}
    local estimate = {itemID = leaded, source = "vendor", estimate = true, unit = "item",
        bundleSize = 5, bundlePrice = 180, unitPrice = 36, provenance = "fixture"}
    local attachment = {index = 1, slot = 1, itemID = leaded, quantity = 20, link = link(leaded)}
    -- Keep four general slots for other work. The dedicated reagent slot can
    -- hold the next vials independently of that general-slot reserve.
    local reserve = 4
    for _, surface in ipairs({"vendor", "mail"}) do
        local byVendor = surface == "vendor"
        generalSlots, reagentSlots, captures = 40, 1, 0
        observedMailbox = byVendor and {} or {[leaded] = 20}
        setBags({[potion] = 20, [oil] = 80, [kelp] = 40, [leaded] = 20})
        for index, stack in ipairs(bag) do
            if stack.itemID == oil then
                reagentBag[1] = table.remove(bag, index)
                break
            end
        end
        generalSlots = #bag + 4
        assert(#reagentBag == 1 and queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 40, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[leaded] = 36}, vendorEstimates = {[leaded] = estimate},
                choices = {[leaded] = {source = byVendor and "Vendor" or "Buy"}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local entries = queue.GetRequirements(order)
        assert(#entries == 1 and entries[1].itemID == leaded and entries[1].quantity == 20)
        if not byVendor then entries[1].requirement.auctionAwaiting = 20 end
        local function planWave()
            return logistics.PlanCraftAcquisition(entries, observedMailbox, {job = order, surface = surface,
                reserveSlots = reserve, vendorByItem = byVendor and {[leaded] = offer} or nil})
        end
        local task, casts = FC.Execution.GetReadyRestockCraft(order)
        assert(task.outputItemID == potion and casts == 20 and clients.GetGenericFreeSlots() == 4,
            "the twenty potions fit by spending carried reagents across both bag types")
        local carriedFirst = assert(planWave())
        assert(carriedFirst.task == task and carriedFirst.readyCraft and carriedFirst.stageExecutions == 20
            and carriedFirst.executions == 40 and not next(carriedFirst.quantities),
            "the next wave crafts the carried potions before acquiring vials for the rest")

        local attachments = {attachment}
        if not byVendor then
            assert(#collector.PlanMail(attachments, reserve) == 0)
            local alreadyCaptured = captures
            assert(#collector.PlanMail(attachments, reserve) == 0 and captures == alreadyCaptured,
                "the mail planner reuses its proof until the carried inventory changes")
        end
        local beforeCraft = captures
        assert(queue.Begin(order, task, {batch = 20, beforeOutput = carried[potion], recipeId = makePotion}))
        queue.CraftEvent(order, task, 20, 20)
        reagentBag = {}
        setBags({[potion] = 40, [oil] = 40, [kelp] = 20})
        assert(queue.Reconcile(order, task, carried[potion]))
        local status = FC.InventoryAdapter.GetStatus()
        status.bagGeneration = bagRevision
        onInventoryChanged(nil, status, {regions = {bags = true}})
        assert(clients.GetGenericFreeSlots() == 3 and container.GetNumFreeSlots(5) == 1
            and queue.OutstandingOutput(order) == 20,
            "completed potions use one more general slot while releasing the dedicated reagent slot")
        if byVendor then
            local nextWave = assert(planWave())
            assert(nextWave.quantities[leaded] == 20 and captures > beforeCraft,
                "the next merchant wave uses the reagent slot that the confirmed batch freed")
        else
            local selected = collector.PlanMail(attachments, reserve)
            assert(#selected == 1 and selected[1] == attachment and captures > beforeCraft
                and collector.CanTakeMail(leaded, attachment.quantity, attachment.link, reserve, attachment),
                "the previously blocked whole mail attachment fits the newly observed reagent slot")
            local afterCapture = captures
            assert(collector.PlanMail(attachments, reserve)[1] == attachment and captures == afterCapture,
                "the new bag generation becomes the stable cached mail plan")
        end
    end

    generalSlots, reagentSlots, observedMailbox = 80, 12, {}
    setBags({[potion] = 195, [oil] = 236, [kelp] = 135, [fish] = 8, [empty] = 4})
    for index = #bag, 1, -1 do
        local stack = bag[index]
        if stack.itemID == oil and stack.stackCount == stackSizes[oil] then
            reagentBag[#reagentBag + 1] = table.remove(bag, index)
        end
    end
    generalSlots = #bag + 3
    assert(#reagentBag == 11 and container.GetNumFreeSlots(5) == 1 and queue.Initialize({}))
    local function previewTopUp()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 120, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
            vendorEstimates = {[leaded] = estimate},
            choices = {[oil] = {source = "Make", useOwned = true}, [leaded] = {source = "Vendor"}}})
    end
    local topUpOrder = assert(queue.Accept(previewTopUp(), previewTopUp))
    local topUpWave = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(topUpOrder), nil,
        {job = topUpOrder, surface = "vendor", reserveSlots = 2, finalVendorReserve = 1,
            vendorByItem = {[leaded] = {increment = 5, demand = 120, live = {availableUnits = 120}}}}))
    assert(topUpWave.task.outputItemID == potion and topUpWave.stageExecutions == 15
        and topUpWave.quantities[leaded] == 20,
        "top up the reagent slot to twenty vials while forecasting just the fifteen potions with proven room")
    carried[leaded] = topUpWave.quantities[leaded]
    reagentBag[#reagentBag + 1] = {itemID = leaded, stackCount = carried[leaded], isLocked = false, hyperlink = link(leaded)}
    bagRevision = bagRevision + 1
    onInventoryChanged(nil, FC.InventoryAdapter.GetStatus(), {regions = {bags = true}})
    local nextPotion, readyCasts = FC.Execution.GetReadyRestockCraft(topUpOrder)
    assert(container.GetNumFreeSlots(5) == 0 and clients.GetGenericFreeSlots() == 3
        and nextPotion.outputItemID == potion and readyCasts == 15,
        "confirmed intake leaves three physical potion slots for the native batch")

    assert(queue.Begin(topUpOrder, nextPotion, {batch = 15, beforeOutput = carried[potion], recipeId = makePotion}))
    queue.CraftEvent(topUpOrder, nextPotion, 15, 15)
    local originalCapacity = generalSlots
    generalSlots = originalCapacity + reagentSlots
    setBags({[potion] = 210, [oil] = 206, [kelp] = 120, [leaded] = 5, [fish] = 8, [empty] = 4})
    generalSlots = originalCapacity
    reagentBag = {}
    local vialStack
    for index = #bag, 1, -1 do
        local stack = bag[index]
        if stack.itemID == oil or stack.itemID == leaded then
            reagentBag[#reagentBag + 1] = table.remove(bag, index)
            if stack.itemID == leaded then vialStack = stack end
        end
    end
    assert(vialStack and queue.Reconcile(topUpOrder, nextPotion, carried[potion]))
    local function confirmBags()
        local status = FC.InventoryAdapter.GetStatus()
        status.bagGeneration = bagRevision
        onInventoryChanged(nil, status, {regions = {bags = true}})
    end
    confirmBags()
    assert(clients.GetGenericFreeSlots() == 2 and container.GetNumFreeSlots(5) == 0
        and queue.OutstandingOutput(topUpOrder) == 105 and topUpOrder.tasks[1].status == "pending",
        "observed oil and kelp depletion leave two slots after finishing fifteen potions")
    local carryOn = assert(followup.GetReady())
    assert(carryOn.itemID == potion and carryOn.quantity == 5,
        "away from the merchant, Pending uses the five carried vials before making oil for the rest of the queue")

    local savedMerchant, savedMoney, savedPolicy = MerchantFrame, GetMoney, Flux.RestockPolicy
    local liveOffer = {offerId = "continuation-vendor", kind = "vendor", itemID = leaded, itemLink = link(leaded),
        actorKey = actor, unit = "item", qualified = true, bundleSize = 5, bundlePrice = 180, availableUnits = 120,
        marketContext = "continuation-vendor", locationKey = "continuation-vendor"}
    local ordered = 0
    MerchantFrame = {IsShown = function() return true end}
    GetMoney = function() return 1000000 end
    Flux.RestockPolicy = {version = 1,
        GetAcquisitions = function(itemID) return itemID == leaded and {liveOffer} or {} end,
        ExecuteAcquisition = function(live, quantity, validate)
            assert(live == liveOffer and validate(live, quantity, quantity * 36))
            ordered = ordered + quantity
            return true, nil, quantity
        end,
    }
    local topUp = assert(followup.GetVendorStage())
    assert(topUp.canBuy and topUp.items[leaded] == 15 and followup.BuyVendorStage(topUp.key)
        and ordered == 15 and vialStack.stackCount == 5,
        "the live merchant can fill the partial vial stack while its receipt is still pending")
    vialStack.stackCount, carried[leaded] = 20, 20
    bagRevision = bagRevision + 1
    confirmBags()
    local largerBatch = assert(followup.GetReady())
    assert(largerBatch.itemID == potion and largerBatch.quantity == 10 and clients.GetGenericFreeSlots() == 2
        and container.GetNumFreeSlots(5) == 0 and queue.OutstandingOutput(topUpOrder) == 105,
        "confirming the top-up keeps both output slots and makes ten more potions available")
    MerchantFrame, GetMoney, Flux.RestockPolicy = savedMerchant, savedMoney, savedPolicy
    logisticsEvents.MERCHANT_CLOSED()

    local readOrder = clients.GetObservedCraftStackOrder
    for _, surface in ipairs({"vendor", "mail"}) do
        local useVendor = surface == "vendor"
        generalSlots, reagentSlots, observedMailbox = 100, 12, useVendor and {} or {[leaded] = 15}
        setBags({[potion] = 210, [oil] = 206, [kelp] = 190, [leaded] = 5, [fish] = 370})
        reagentBag = {}
        for index = #bag, 1, -1 do
            local stack = bag[index]
            if stack.itemID == oil or stack.itemID == leaded then
                reagentBag[#reagentBag + 1] = table.remove(bag, index)
            elseif stack.itemID == kelp and stack.stackCount == 10 then
                table.insert(bag, 1, table.remove(bag, index))
            end
        end
        generalSlots = #bag + 2
        assert(#reagentBag == reagentSlots and queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 120, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[leaded] = 36}, vendorEstimates = {[leaded] = estimate},
                choices = {[oil] = {source = "Make", useOwned = true},
                    [leaded] = {source = useVendor and "Vendor" or "Buy"}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local entries = queue.GetRequirements(order)
        local vendorByItem = useVendor and {[leaded] = offer} or nil
        local function wave()
            return logistics.PlanCraftAcquisition(entries, observedMailbox, {job = order, surface = surface,
                reserveSlots = 2, finalVendorReserve = 1, vendorByItem = vendorByItem,
                select = not useVendor and function(wanted)
                    if wanted[leaded] and wanted[leaded] <= 15 then return {[leaded] = 15} end
                end})
        end
        clients.GetObservedCraftStackOrder = nil
        local conservative = assert(wave())
        assert(conservative.task.outputItemID == potion and conservative.stageExecutions == 10,
            surface .. " leaves the third potion stack unplanned until the reagent order is known")
        clients.GetObservedCraftStackOrder = function(task)
            return task.outputItemID == potion and {[kelp] = {bag = 0, slot = 1, quantity = 10}} or nil
        end
        local projected = assert(wave())
        assert(projected.task.outputItemID == potion and projected.stageExecutions == 15
            and projected.quantities[leaded] == 15 and clients.GetGenericFreeSlots() == 2,
            surface .. " fills the existing vial stack and schedules another five potions into the emptied kelp slot")
        if not useVendor then
            local incoming = {index = 1, slot = 1, itemID = leaded, quantity = 15, link = link(leaded)}
            local selected = collector.PlanMail({incoming}, 2)
            assert(#selected == 1 and selected[1] == incoming
                and collector.CanTakeMail(leaded, incoming.quantity, incoming.link, 2, incoming),
                "the whole attachment can merge right now without spending either general slot")
        end
    end

    for _, surface in ipairs({"vendor", "mail"}) do
        local useVendor = surface == "vendor"
        generalSlots, reagentSlots, observedMailbox = 100, 12, useVendor and {} or {[leaded] = 65}
        setBags({[potion] = 220, [oil] = 176, [kelp] = 175, [leaded] = 5, [fish] = 370})
        reagentBag = {}
        for index = #bag, 1, -1 do
            local stack = bag[index]
            if stack.itemID == oil or stack.itemID == leaded then
                reagentBag[#reagentBag + 1] = table.remove(bag, index)
            end
        end
        generalSlots = #bag + 1
        assert(#reagentBag == 10 and queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 175, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[leaded] = 36}, vendorEstimates = {[leaded] = estimate},
                choices = {[oil] = {source = "Make", useOwned = true},
                    [leaded] = {source = useVendor and "Vendor" or "Buy"}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        if useVendor then
            local staged = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(order), nil, {
                job = order, surface = "vendor", reserveSlots = 1, finalVendorReserve = 1,
                vendorByItem = {[leaded] = {increment = 5, demand = 170, live = {availableUnits = 200}}},
            }))
            assert(staged.task.outputItemID == potion and staged.stageExecutions == 5
                and staged.quantities[leaded] == 55,
                "one final stack fits after a partial vial top-up and both reagent slots are stocked")
            assert(logistics.CanFitCraftAcquisitions(staged.quantities, {reserveSlots = 1,
                linksByItem = {[leaded] = link(leaded)}, job = order, plan = staged}))
        else
            local attachments = {}
            for index, units in ipairs({20, 20, 15, 10}) do
                attachments[index] = {index = index, slot = 1, itemID = leaded, quantity = units, link = link(leaded)}
            end
            local selected = collector.PlanMail(attachments, 2)
            local total, collected = 0, {}
            for _, attachment in ipairs(selected) do
                total = total + attachment.quantity
                collected[attachment] = true
                assert(collector.CanTakeMail(leaded, attachment.quantity, attachment.link, 2, attachment))
            end
            assert(#selected == 3 and total == 55,
                ("collect the greatest whole vial bundle that fills only the vial stack and reagent slots, got %d from %d attachments")
                    :format(total, #selected))
            for _, stack in ipairs(reagentBag) do
                if stack.itemID == leaded then stack.stackCount = 20 end
            end
            for _ = 1, 2 do
                reagentBag[#reagentBag + 1] = {itemID = leaded, stackCount = 20, isLocked = false, hyperlink = link(leaded)}
            end
            carried[leaded] = 60
            bagRevision = bagRevision + 1
            for _, attachment in ipairs(attachments) do
                if not collected[attachment] then
                    assert(not collector.CanTakeMail(leaded, attachment.quantity, attachment.link, 2, attachment),
                        "the next attachment cannot spend the reserved potion slot")
                end
            end
        end
        assert(clients.GetGenericFreeSlots() == 1 and container.GetNumFreeSlots(5) == (useVendor and 2 or 0),
            "vendor and mailbox planning preserve the general output slot")
    end

    generalSlots, reagentSlots, observedMailbox = 100, 4, {}
    setBags({[potion] = 220, [oil] = 40, [kelp] = 30, [leaded] = 20})
    reagentBag = {}
    for index = #bag, 1, -1 do
        local stack = bag[index]
        if stack.itemID == oil or stack.itemID == leaded then
            reagentBag[#reagentBag + 1] = table.remove(bag, index)
        elseif stack.itemID == kelp and stack.stackCount == 10 then
            table.insert(bag, 1, table.remove(bag, index))
        end
    end
    generalSlots = #bag + 2
    assert(#reagentBag == 3 and queue.Initialize({}))
    clients.GetObservedCraftStackOrder = function(task)
        return task.outputItemID == potion and {[kelp] = {bag = 0, slot = 1, quantity = 10}} or nil
    end
    local function previewMixedIntake()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 40, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
            quotes = {[oil] = 100},
            vendorEstimates = {[leaded] = estimate, [kelp] = {itemID = kelp, unit = "item", source = "vendor",
                estimate = true, bundleSize = 1, bundlePrice = 10, unitPrice = 10, provenance = "fixture"}},
            choices = {[oil] = {source = "Buy", useOwned = true}, [kelp] = {source = "Vendor", useOwned = true},
                [leaded] = {source = "Vendor", useOwned = true}}})
    end
    local mixed = assert(queue.Accept(previewMixedIntake(), previewMixedIntake))
    local staged = assert(logistics.PlanCraftAcquisition(queue.GetRequirements(mixed), nil, {
        job = mixed, surface = "vendor", reserveSlots = 1, finalVendorReserve = 1,
        vendorByItem = {[leaded] = {increment = 1, demand = 20, live = {availableUnits = 200}},
            [kelp] = {increment = 1, demand = 10, live = {availableUnits = 200}}},
    }))
    assert(staged.stageExecutions == 15 and staged.quantities[leaded] == 20 and not staged.quantities[kelp],
        "stock the compatible vials even when extra kelp would delay freeing the third output slot")

    -- Both general slots can hold potions, but only the oil uses up the two
    -- general vial stacks. Other consumed reagents free specialty slots.
    generalSlots, reagentSlots, observedMailbox = 100, 14, {}
    clients.GetObservedCraftStackOrder = nil
    local function fillAlchemyBags(stock, special)
        local capacity = generalSlots
        generalSlots = capacity + reagentSlots
        setBags(stock)
        generalSlots = capacity
        local generalBag = {}
        reagentBag = {}
        for _, stack in ipairs(bag) do
            local wanted = special[stack.itemID] or 0
            if stack.stackCount <= wanted then
                reagentBag[#reagentBag + 1] = stack
                special[stack.itemID] = wanted - stack.stackCount
            else
                generalBag[#generalBag + 1] = stack
            end
        end
        bag = generalBag
        assert(#bag <= generalSlots and #reagentBag <= reagentSlots)
        for _, wanted in pairs(special) do assert(wanted == 0) end
    end
    fillAlchemyBags({[potion] = 315, [oil] = 30, [kelp] = 60, [empty] = 60, [leaded] = 25, [fish] = 202},
        {[oil] = 20, [kelp] = 60, [empty] = 20, [leaded] = 20, [fish] = 160})
    generalSlots = #bag + 1
    assert(queue.Initialize({}))
    local function previewTightAlchemy()
        return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
            quantity = 60, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
            vendorEstimates = {[leaded] = estimate, [empty] = {itemID = empty, unit = "item", source = "vendor",
                estimate = true, bundleSize = 5, bundlePrice = 18, unitPrice = 3.6, provenance = "fixture"}},
            choices = {[oil] = {source = "Make", useOwned = true}, [empty] = {source = "Vendor", useOwned = true},
                [leaded] = {source = "Vendor", useOwned = true}}})
    end
    local tightAlchemy = assert(queue.Accept(previewTightAlchemy(), previewTightAlchemy))
    local intermediate, final = tightAlchemy.tasks[1], tightAlchemy.tasks[2]
    assert(intermediate.recipeId == makeOil and final.recipeId == makePotion)
    assert(queue.Begin(tightAlchemy, final, {batch = 5, beforeOutput = carried[potion], recipeId = makePotion}))
    queue.CraftEvent(tightAlchemy, final, 5, 5)
    fillAlchemyBags({[potion] = 320, [oil] = 20, [kelp] = 55, [empty] = 60, [leaded] = 20, [fish] = 202},
        {[oil] = 20, [kelp] = 55, [empty] = 20, [leaded] = 20, [fish] = 160})
    assert(queue.Reconcile(tightAlchemy, final, carried[potion]))
    assert(queue.OutstandingOutput(tightAlchemy) == 55 and intermediate.remainingExecutions == 90
        and clients.GetGenericFreeSlots() == 2 and container.GetNumFreeSlots(5) == 0)
    local oilLimit, _, gained = clients.GetCraftBagCapacity(intermediate, clients.Resolve(intermediate),
        90, true, 0, true)
    assert(oilLimit == 60 and gained == 1, "one full safe oil batch pays back a normal slot through empty vial stacks")
    local nextTask, nextCasts = FC.Execution.GetReadyRestockCraft()
    assert(nextTask == intermediate and nextCasts == 60,
        "the queue uses the full intermediate run to make room for a larger final batch")
    assert(queue.Begin(tightAlchemy, intermediate, {batch = nextCasts, beforeOutput = carried[oil], recipeId = makeOil}))
    queue.CraftEvent(tightAlchemy, intermediate, nextCasts, nextCasts)
    fillAlchemyBags({[potion] = 320, [oil] = 80, [kelp] = 55, [leaded] = 20, [fish] = 82},
        {[oil] = 60, [kelp] = 55, [leaded] = 20, [fish] = 40})
    assert(queue.Reconcile(tightAlchemy, intermediate, carried[oil]))
    local finalTask, finalCasts = FC.Execution.GetReadyRestockCraft()
    assert(finalTask == final and finalCasts == 15 and clients.GetGenericFreeSlots() == 3,
        "the confirmed empty vial stacks leave room for fifteen potions in the next native batch")

    clients.GetObservedCraftStackOrder = readOrder
    clients.Resolve, clients.CurrentProfessionID, clients.GetCraftAcquisitionSnapshot = resolve, profession, snapshot
    inventory.Find, container.GetItemInfo, container.GetNumFreeSlots = find, getInfo, getFree
    generalSlots, reagentSlots, observedMailbox = savedGeneral, savedReagent, savedMailbox
end
print("Confirmed crafting reopens compatible vendor and mailbox intake")

do
    local oldGeneral, oldReagents, oldMailbox = generalSlots, reagentSlots, observedMailbox
    local estimate = {itemID = leaded, unit = "item", source = "vendor", estimate = true,
        bundleSize = 5, bundlePrice = 180, unitPrice = 36, provenance = "fixture"}
    for _, surface in ipairs({"vendor", "mail"}) do
        local useVendor = surface == "vendor"
        generalSlots, reagentSlots, observedMailbox = 100, 0, useVendor and {} or {[leaded] = 65}
        setBags({[potion] = 100, [oil] = 80, [kelp] = 90, [leaded] = 25})
        generalSlots = #bag + 4
        assert(queue.Initialize({}))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = 90, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[oil] = 100, [leaded] = 36}, vendorEstimates = {[leaded] = estimate},
                choices = {[oil] = {source = "Buy", useOwned = true},
                    [leaded] = {source = useVendor and "Vendor" or "Buy", useOwned = true}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local entries = queue.GetRequirements(order)
        if useVendor then
            local wave = assert(logistics.PlanCraftAcquisition(entries, nil, {surface = surface, job = order,
                reserveSlots = 1, finalVendorReserve = 1,
                vendorByItem = {[leaded] = {increment = 5, demand = 65, live = {availableUnits = 65}}}}))
            assert(wave.stageExecutions == 40 and wave.quantities[leaded] == 35,
                "the merchant stocks another normal vial stack while preserving the forty-cast wave")
        else
            for _, entry in ipairs(entries) do
                if entry.itemID == leaded then entry.requirement.auctionAwaiting = entry.quantity end
            end
            local attachments = {}
            for index, units in ipairs({20, 15, 20, 10}) do
                attachments[index] = {index = index, slot = 1, itemID = leaded, quantity = units, link = link(leaded)}
            end
            local selected, total = collector.PlanMail(attachments, 1), 0
            for _, attachment in ipairs(selected) do
                total = total + attachment.quantity
                assert(collector.CanTakeMail(attachment.itemID, attachment.quantity, attachment.link, 1, attachment))
            end
            assert(total == 35, "the mailbox stages whole additional vials for the same forty-cast wave")
        end
        setBags({[potion] = 100, [oil] = 80, [kelp] = 90, [leaded] = 60})
        local clients, final = FC.Clients, order.tasks[1]
        local capacity = clients.GetCraftBagCapacity(final,
            {kind = "forever", maxYield = 1, outputLink = link(potion)}, 40, false, 0, true)
        assert(clients.GetGenericFreeSlots() == 3 and capacity == 40,
            "existing reagent stacks open room to continue beyond the three starter output stacks")
    end
    generalSlots, reagentSlots, observedMailbox = oldGeneral, oldReagents, oldMailbox
end

do
    local oldGeneral, oldReagents, oldMailbox = generalSlots, reagentSlots, observedMailbox
    local inventory, container, clients = Flux.Inventory, Flux.Container, FC.Clients
    local find, getInfo, getFree = inventory.Find, container.GetItemInfo, container.GetNumFreeSlots
    local readOrder, readPrefix = clients.GetObservedCraftStackOrder, clients.GetConfirmedCraftStackPrefix
    local resolve, profession = clients.Resolve, clients.CurrentProfessionID
    clients.Resolve = function(task)
        local recipe = recipes[task.recipeId]
        return {kind = "forever", recipeID = task.recipeId, maxYield = 1, outputLink = recipe.outputLink,
            choice = recipe.reagents}
    end
    clients.CurrentProfessionID = function() return 171, 1 end
    local specialty = {}
    inventory.Find = function(itemID)
        local locations = find(itemID) or {}
        for slot, info in ipairs(specialty) do
            if info.itemID == itemID then
                locations[#locations + 1] = {bag = 5, slot = slot, region = "bags", link = info.hyperlink}
            end
        end
        return locations
    end
    container.GetItemInfo = function(bagID, slot)
        if bagID == 5 then return specialty[slot] end
        return getInfo(bagID, slot)
    end
    container.GetNumFreeSlots = function(bagID)
        if bagID == 5 then return reagentSlots - #specialty, 0 end
        return getFree(bagID)
    end
    local function arrange(stock, normalOil, free)
        generalSlots, reagentSlots = 100, 14
        setBags(stock)
        local normal = {}
        specialty = {}
        for _, info in ipairs(bag) do
            if info.itemID == potion or info.itemID == oil and normalOil >= info.stackCount then
                normal[#normal + 1] = info
                if info.itemID == oil then normalOil = normalOil - info.stackCount end
            else
                specialty[#specialty + 1] = info
            end
        end
        bag, generalSlots = normal, #normal + free
        assert(normalOil == 0 and #specialty <= reagentSlots)
    end
    local estimate = {itemID = empty, unit = "item", source = "vendor", estimate = true,
        bundleSize = 5, bundlePrice = 18, unitPrice = 3.6, provenance = "fixture"}
    local function runPrepThroughPending(oilTask, final, afterOil)
        local timer, trade, status = C_Timer, C_TradeSkillUI, FC.InventoryAdapter.GetStatus
        local canDispatch, dispatch = clients.CanDispatchQueuedCraft, clients.DispatchQueuedCraft
        local nativeCount, move = clients.ReadQueuedCraftAvailability, clients.MoveCraftReagentStack
        local callbacks, submitted, moved = {}, 0, 0
        C_Timer = {After = function(delay, callback)
            if delay < 1 then callbacks[#callbacks + 1] = callback end
        end}
        C_TradeSkillUI = {GetRemainingRecasts = function() return 0 end}
        FC.InventoryAdapter.GetStatus = function()
            return {ready = true, reliable = true, source = "fixture", sourceGeneration = 1, bagGeneration = bagRevision}
        end
        clients.CanDispatchQueuedCraft = function() return true end
        clients.ReadQueuedCraftAvailability = function() return 60 end
        clients.DispatchQueuedCraft = function(task, _, count, begin)
            assert((task == oilTask and submitted == 0 and count == 20
                or task == final and submitted == 1 and count == 35) and begin(count))
            submitted = submitted + 1
            return true, nil, count
        end
        clients.MoveCraftReagentStack = function()
            assert(FC.Execution.BlocksPurchase(empty) and not followup.GetReady(),
                "the remaining vial purchase and next craft wait until packing has settled")
            if moved == 3 then return "unavailable" end
            moved = moved + 1
            arrange(afterOil, 60 - moved * 20, 4 + moved)
            return "moved"
        end
        local pending = assert(followup.GetReady())
        assert(pending.direct and pending.itemID == oil and pending.quantity == 20)
        local ok, message, _, phase = followup.Process(pending)
        assert(ok and phase == "dispatched" and submitted == 1, message)
        arrange(afterOil, 60, 4)
        assert(FC.Execution.ReconcileActive())
        assert(clients.GetGenericFreeSlots() == 4 and container.GetNumFreeSlots(5) == 3)
        while #callbacks > 0 do table.remove(callbacks, 1)() end
        assert(moved == 3 and not FC.Execution.BlocksPurchase(empty) and submitted == 1,
            "one Pending click schedules three transfers without automatically recasting")
        clients.MoveCraftReagentStack = move
        pending = assert(followup.GetReady())
        assert(pending.direct and pending.itemID == potion and pending.quantity == 35
            and clients.GetGenericFreeSlots() == 7,
            "the packed prerequisite makes one 35-potion batch available without assuming a drain order")
        ok, message, _, phase = followup.Process(pending)
        assert(ok and phase == "dispatched" and submitted == 2, message)
        arrange({[potion] = 135, [oil] = 30, [kelp] = 20, [leaded] = 20, [fish] = 42}, 0, 0)
        assert(FC.Execution.ReconcileActive())
        while #callbacks > 0 do table.remove(callbacks, 1)() end
        FC.InventoryAdapter.GetStatus, C_Timer, C_TradeSkillUI = status, timer, trade
        clients.CanDispatchQueuedCraft, clients.DispatchQueuedCraft = canDispatch, dispatch
        clients.ReadQueuedCraftAvailability, clients.MoveCraftReagentStack = nativeCount, move
    end
    local function replay(surface, prepareOil)
        local useVendor = surface == "vendor"
        observedMailbox = useVendor and {} or {[empty] = 10}
        if prepareOil then
            generalSlots, reagentSlots, specialty = 100, 14, {}
            setBags({[potion] = 95, [oil] = 30, [kelp] = 60, [leaded] = 60, [empty] = 80, [fish] = 202})
        else
            arrange({[potion] = 100, [oil] = 80, [kelp] = 55, [leaded] = 55, [empty] = 20, [fish] = 82}, 40, 5)
        end
        local saved = {}
        assert(queue.Initialize(saved))
        local function preview()
            return FC.Planner.Preview({catalog = catalog, characterKey = actor, rootRecipeId = makePotion,
                quantity = prepareOil and 60 or 55, inventory = carried, destination = {actorKey = actor, locationKey = "bags"},
                quotes = {[empty] = 4}, vendorEstimates = {[empty] = estimate},
                choices = {[oil] = {source = "Make", useOwned = true},
                    [empty] = {source = useVendor and "Vendor" or "Buy", useOwned = true}}})
        end
        local order = assert(queue.Accept(preview(), preview))
        local oilTask, final = order.tasks[1], order.tasks[2]
        if prepareOil then
            assert(queue.Begin(order, final, {batch = 5, beforeOutput = carried[potion], recipeId = makePotion}))
            queue.CraftEvent(order, final, 5, 5)
            setBags({[potion] = 100, [oil] = 20, [kelp] = 55, [leaded] = 55, [empty] = 80, [fish] = 202})
            assert(queue.Reconcile(order, final, carried[potion]))
            assert(queue.Begin(order, oilTask, {batch = 60, beforeOutput = carried[oil], recipeId = makeOil}))
            queue.CraftEvent(order, oilTask, 60, 60)
            arrange({[potion] = 100, [oil] = 80, [kelp] = 55, [leaded] = 55, [empty] = 20, [fish] = 82}, 40, 5)
            assert(queue.Reconcile(order, oilTask, carried[oil]))
            assert(queue.Initialize(saved) and queue.GetJob(order.id) == order)
        end
        local entry = assert(queue.GetRequirements(order)[1])
        assert(entry.itemID == empty and entry.quantity == 10 and oilTask.remainingExecutions == 30)
        local function wave()
            return logistics.PlanCraftAcquisition(queue.GetRequirements(order), observedMailbox, {surface = surface,
                job = order, reserveSlots = 1, finalVendorReserve = 1,
                vendorByItem = useVendor and {[empty] = {increment = 5, demand = 10, live = {availableUnits = 10}}}})
        end
        if not useVendor then entry.requirement.auctionAwaiting = 10 end
        local function noStackOrder() end
        clients.GetObservedCraftStackOrder, clients.GetConfirmedCraftStackPrefix = noStackOrder, noStackOrder
        if prepareOil then
            clients.GetObservedCraftStackOrder = function(task)
                if task == final then return {[oil] = true} end
            end
            assert(clients.GetGenericFreeSlots() == 5 and container.GetNumFreeSlots(5) == 0)
            local ready, batch = FC.Execution.GetReadyRestockCraft()
            assert(ready == oilTask and batch == 20,
                "with no confirmed normal depletion, use the carried vials to make room through the prerequisite")
            local afterOil = {[potion] = 100, [oil] = 100, [kelp] = 55, [leaded] = 55, [fish] = 42}
            if useVendor then
                runPrepThroughPending(oilTask, final, afterOil)
            else
                assert(queue.Begin(order, oilTask, {batch = batch, beforeOutput = carried[oil], recipeId = makeOil}))
                queue.CraftEvent(order, oilTask, batch, batch)
                arrange(afterOil, 60, 4)
                assert(queue.Reconcile(order, oilTask, carried[oil]))
                assert(clients.GetGenericFreeSlots() == 4 and container.GetNumFreeSlots(5) == 3)
                arrange(afterOil, 0, 7)
                ready, batch = FC.Execution.GetReadyRestockCraft()
                assert(ready == final and batch == 35,
                    "the packed prerequisite makes one 35-potion batch available without assuming a drain order")
                assert(queue.Begin(order, final, {batch = batch, beforeOutput = carried[potion], recipeId = makePotion}))
                queue.CraftEvent(order, final, batch, batch)
                arrange({[potion] = 135, [oil] = 30, [kelp] = 20, [leaded] = 20, [fish] = 42}, 0, 0)
                assert(queue.Reconcile(order, final, carried[potion]))
            end
        else
            local original = assert(logistics.GetCraftRestockWave(order))
            assert(original.task == final and original.stageExecutions == 25)
            clients.GetConfirmedCraftStackPrefix = function(task)
                if task == final then return {[oil] = 2} end
            end
            local projected = assert(logistics.PlanCraftAcquisition({}, nil, {surface = "craft", job = order, reserveSlots = 1}))
            assert(projected.task == final and projected.stageExecutions == 35,
                "the final route can spend two confirmed normal oil stacks without claiming those slots up front")
            clients.GetConfirmedCraftStackPrefix = noStackOrder
            assert(queue.Begin(order, final, {batch = 25, beforeOutput = carried[potion], recipeId = makePotion}))
            queue.CraftEvent(order, final, 25, 25)
            arrange({[potion] = 125, [oil] = 30, [kelp] = 30, [leaded] = 30, [empty] = 20, [fish] = 82}, 30, 0)
            assert(queue.Reconcile(order, final, carried[potion]))
        end
        assert(clients.GetGenericFreeSlots() == 0 and container.GetNumFreeSlots(5) == (prepareOil and 7 or 4))
        local restock = assert(wave())
        assert(restock.task == oilTask and restock.stageExecutions == (prepareOil and 10 or 30) and restock.quantities[empty] == 10,
            "a newly free reagent slot can stock all outstanding vials and prepare the entire intermediate batch")
        assert(logistics.CanFitCraftAcquisitions(restock.quantities, {reserveSlots = 1,
            linksByItem = {[empty] = link(empty)}, job = order, plan = restock}))
        if useVendor then
            local oldMerchant, oldPolicy, oldMoney = MerchantFrame, Flux.RestockPolicy, GetMoney
            local live = {offerId = "post-craft-vials", kind = "vendor", itemID = empty, itemLink = link(empty),
                actorKey = actor, unit = "item", qualified = true, bundleSize = 5, bundlePrice = 18,
                availableUnits = 10, marketContext = "post-craft", locationKey = "post-craft"}
            MerchantFrame = {IsShown = function() return true end}
            GetMoney = function() return 1000000 end
            Flux.RestockPolicy = {version = 1, ExecuteAcquisition = function() error("a quote cannot buy") end,
                GetAcquisitions = function(itemID) return itemID == empty and {live} or {} end}
            local pending = assert(followup.GetVendorStage())
            assert(pending.canBuy and pending.items[empty] == 10,
                "the open merchant shows the full intermediate reagent pickup")
            MerchantFrame, Flux.RestockPolicy, GetMoney = oldMerchant, oldPolicy, oldMoney
            logisticsEvents.MERCHANT_CLOSED()
        else
            local attachment = {index = 1, slot = 1, itemID = empty, quantity = 10, link = link(empty)}
            local selected = collector.PlanMail({attachment}, 1)
            assert(#selected == 1 and selected[1] == attachment
                and collector.CanTakeMail(empty, attachment.quantity, attachment.link, 1, attachment),
                "the open mailbox can collect the entire intermediate supply into reagent room")
        end
    end
    for _, surface in ipairs({"vendor", "mail"}) do
        replay(surface, false)
        replay(surface, true)
    end
    inventory.Find, container.GetItemInfo, container.GetNumFreeSlots = find, getInfo, getFree
    clients.GetObservedCraftStackOrder, clients.GetConfirmedCraftStackPrefix = readOrder, readPrefix
    clients.Resolve, clients.CurrentProfessionID = resolve, profession
    generalSlots, reagentSlots, observedMailbox = oldGeneral, oldReagents, oldMailbox
end

do
    local execution, mail = FC.Execution, Flux.Mail
    local ready, profession = execution.GetReadyRestockCraft, execution.GetRestockProfession
    local open, getStage = mail.IsRestockContextOpen, mail.GetLogisticsRestockStage
    local assessed, checked = {[empty] = 20}, 0
    mail.IsRestockContextOpen = function() return true end
    mail.GetLogisticsRestockStage = function() return assessed end
    local function confirmSpaceCheck() checked = checked + 1 end
    execution.GetReadyRestockCraft, execution.GetRestockProfession = confirmSpaceCheck, confirmSpaceCheck
    followup.GetReady(true)
    followup.GetProfession(true)
    assert(checked == 0, "Pending leaves an assessed mailbox pickup ahead of its space-making craft fallback")
    assessed = {}
    followup.GetReady(true)
    followup.GetProfession(true)
    assert(checked == 2, "Pending rechecks space-making crafts when the mailbox cannot collect more")
    execution.GetReadyRestockCraft, execution.GetRestockProfession = ready, profession
    mail.IsRestockContextOpen, mail.GetLogisticsRestockStage = open, getStage
end

do
    local oldGeneral, oldReagents = generalSlots, reagentSlots
    local readActive = FC.Execution.GetActiveIntakeCraft
    local remaining = 10
    FC.Execution.GetActiveIntakeCraft = function() return recipes[makePotion], remaining, 1 end
    generalSlots, reagentSlots = 20, 0
    setBags({[potion] = 5, [empty] = 19})
    generalSlots = #bag + 2
    assert(queue.Initialize({}))
    local offer = {itemID = empty, itemLink = link(empty), bundleSize = 1}
    local options = {reserveSlots = 0, linksByItem = {[empty] = link(empty)}}
    assert(logistics.LimitActiveCraftVendorIntake(offer, 20) == 1
        and logistics.CanFitCraftAcquisitions({[empty] = 1}, options)
        and not logistics.CanFitCraftAcquisitions({[empty] = 20}, options),
        "merchant and mailbox can top up a reagent stack without taking the running batch's two normal slots")
    local whole = {itemID = empty, quantity = 20, link = link(empty)}
    local merge = {itemID = empty, quantity = 1, link = link(empty)}
    local fallback = logistics.FittingAuctionMail({whole, merge}, 0)
    assert(#fallback == 1 and fallback[1] == merge, "fallback mail collection skips over a stack that would spend a reserved slot")
    reagentSlots = 1
    assert(logistics.LimitActiveCraftVendorIntake(offer, 20) == 20
        and logistics.CanFitCraftAcquisitions({[empty] = 20}, options),
        "a separate reagent slot can receive the whole stack while both normal slots stay available for the batch")
    reagentSlots, remaining = 0, 5
    assert(logistics.LimitActiveCraftVendorIntake(offer, 20) == 20,
        "once only one output stack remains, later merchant supplies can use the other slot")

    remaining = 1
    generalSlots = 20
    setBags({[potion] = 4, [empty] = 19})
    generalSlots = #bag
    local outputOffer = {itemID = potion, itemLink = link(potion), bundleSize = 1}
    local outputMail = {itemID = potion, quantity = 1, link = link(potion)}
    assert(logistics.LimitActiveCraftVendorIntake(outputOffer, 1) == 0,
        "an incoming copy cannot fill the last spot reserved for the running craft output")
    assert(not logistics.CanFitCraftAcquisitions({[potion] = 1}, {reserveSlots = 0, linksByItem = {[potion] = link(potion)}})
        and #logistics.FittingAuctionMail({outputMail}, 0) == 0,
        "mail cannot merge into a stack that needs its last place for the running craft")
    assert(logistics.CanFitCraftAcquisitions({[empty] = 1}, options),
        "a different stack can still receive a unit without competing for the craft output")
    generalSlots = #bag + 1
    assert(logistics.LimitActiveCraftVendorIntake(outputOffer, 1) == 1
        and #logistics.FittingAuctionMail({outputMail}, 0) == 1,
        "one empty general slot lets incoming copies and the craft output both fit")

    remaining = 5
    generalSlots = 20
    setBags({[potion] = 5, [oil] = 18, [fish] = 4})
    generalSlots = #bag + 2
    local plans = {}
    for index, material in ipairs({kelp, leaded}) do
        local task = {recipeId = makeOil, outputItemID = oil, outputLink = link(oil), yield = 1,
            inputs = {{itemID = fish, itemLink = link(fish)}, {itemID = material, itemLink = link(material)}}}
        plans[index] = {job = {}, fullIntake = true, intakeQuantities = {[material] = 1},
            stages = {{task = task, executions = 1, inputs = {[fish] = 2, [material] = 1}}}}
    end
    assert(logistics.CanFitQueuedCraftIntake({plans[1]}, 0) and logistics.CanFitQueuedCraftIntake({plans[2]}, 0)
        and not logistics.CanFitQueuedCraftIntake(plans, 0),
        "multiple individually safe waves cannot reserve the same slot already needed by the running craft")
    FC.Execution.GetActiveIntakeCraft = readActive
    generalSlots, reagentSlots = oldGeneral, oldReagents
end

do
    local source, listener, reliable = "builtin", nil, true
    local inventory = Flux.Inventory
    inventory.GetCount = inventory.GetLiveCount
    inventory.GetSource = function() return source end
    inventory.IsReady = function() return true end
    inventory.IsReliable = function() return reliable end
    inventory.GetSnapshotGeneration = function(region) return region == "bags" and bagRevision or 1 end
    inventory.Register = function(_, callback) listener = callback end
    assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", FC)
    local adapter = FC.InventoryAdapter
    assert(adapter.Start(function(status, context) onInventoryChanged(nil, status, context) end))

    local _, _, paid = acceptOrder(false)
    local attachments = mailAttachments(paid)
    local captures, receiptPasses = 0, 0
    local capture, receiptJobs = FC.Clients.GetCraftAcquisitionSnapshot, queue.GetAcquisitionJobs
    FC.Clients.GetCraftAcquisitionSnapshot = function(...)
        captures = captures + 1
        return capture(...)
    end
    queue.GetAcquisitionJobs = function(...)
        receiptPasses = receiptPasses + 1
        return receiptJobs(...)
    end

    local bagEvent = {regions = {bags = true}}
    listener(bagEvent)
    collector.PlanMail(attachments, 2)
    local builtinCaptures = captures
    source = "syndicator"
    listener(bagEvent)
    collector.PlanMail(attachments, 2)
    assert(captures > builtinCaptures, "switching inventory provider rebuilds the plan even at the same bag generation")

    local handoverPasses = receiptPasses
    listener(bagEvent)
    collector.PlanMail(attachments, 2)
    assert(receiptPasses > handoverPasses, "the first settled observation reconciles receipts after handover")

    local planned, counted, broad = captures, receiptPasses, adapter.GetRevision()
    listener(bagEvent)
    collector.PlanMail(attachments, 2)
    assert(captures == planned and receiptPasses == counted and adapter.GetRevision() ~= broad,
        "an unchanged Syndicator bag notification reuses the plan and skips receipt scans")

    listener({regions = {mail = true}})
    collector.PlanMail(attachments, 2)
    assert(captures > planned, "inbox observations can change independently of the bag generation")

    planned = captures
    setBags({})
    listener(bagEvent)
    collector.PlanMail(attachments, 2)
    assert(captures > planned and receiptPasses > counted, "a new Syndicator bag generation refreshes acquisition state")

    local readyRevision = adapter.GetPlanningRevision()
    reliable = false
    assert(adapter.GetPlanningRevision() ~= readyRevision, "unreliable inventory cannot reuse a ready plan")
    adapter.Stop()
    FC.Clients.GetCraftAcquisitionSnapshot, queue.GetAcquisitionJobs = capture, receiptJobs
end
print("Syndicator inventory handover and duplicate notification handling passed")

do
    assert(queue.Initialize({}))
    local key = "item:" .. fish .. ":2"
    local wrong = "item:" .. fish .. ":3"
    FC.Execution = nil
    FC.Clients.GetCraftAcquisitionSnapshot = function()
        return {freeSlots = 20, specialtySlots = {}, items = {
            [fish] = {stackSize = 20, carried = 0, stacks = {}, specialty = {}},
        }}
    end
    local function preview()
        local plan = FC.Planner.Preview({rootItemID = fish, characterKey = actor, quantity = 5,
            destination = {actorKey = actor, locationKey = "bags"}, intent = "supply",
            quotes = {[fish] = {itemID = fish, unitPrice = 10}},
            choices = {[fish] = {source = "Buy"}}})
        plan.goal.stockpileListing = {itemLink = key}
        return plan
    end
    local job = assert(queue.Accept(preview(), preview))
    local receipt = assert(job.requirements[1])
    receipt.auctionAwaiting = 5
    generalSlots, reagentSlots = 20, 0
    setBags({})
    local other = {itemID = fish, quantity = 5, link = wrong}
    local linkless = {itemID = fish, quantity = 5}
    local first = {itemID = fish, quantity = 2, link = key}
    local second = {itemID = fish, quantity = 3, link = key}
    local oversize = {itemID = fish, quantity = 6, link = key}
    assert(#collector.PlanMail({other, linkless}, 2) == 0,
        "an exact receipt does not authorize collection of a different or unreadable variant")
    local selected = collector.PlanMail({other, linkless, oversize, first, second}, 2)
    assert(#selected == 2 and selected[1].link == key and selected[2].link == key
        and selected[1].quantity + selected[2].quantity == 5,
        "partial matching stacks can fill one exact receipt within bag capacity")
    assert(collector.CanTakeMail(fish, first.quantity, key, 2, first)
        and not collector.CanTakeMail(fish, first.quantity, wrong, 2, first)
        and not collector.CanTakeMail(fish, first.quantity, nil, 2, first),
        "the live attachment link must still match at pickup")
    local observed = 0
    FC.InventoryAdapter.CountVariant = function(id, value)
        assert(id == fish and value == key)
        return observed
    end
    local confirm = assert(collector.BeginMailReceipt(fish, first.quantity, first))
    assert(not confirm(), "a prepared exact pickup waits for its own carried gain")
    observed = 1
    assert(not confirm(), "a partial matching bag gain cannot confirm the full stack")
    observed = 2
    assert(confirm(), "the verifier observes the full selected variant stack")
    observed = nil
    assert(collector.BeginMailReceipt(fish, first.quantity, first) == false,
        "an unavailable variant baseline blocks the exact native submission")
    receipt.auctionAwaiting = 1
    assert(not collector.CanTakeMail(fish, first.quantity, key, 2, first),
        "a prior pickup can reduce the live allowance before the next stack")
end
print("Exact auction mail variant selection and dispatch passed")
