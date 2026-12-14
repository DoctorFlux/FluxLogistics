local function actor(key, options)
    local row = {key = key, client = "forever", interface = 16001, region = 3, realm = "Test Realm", faction = "Alliance",
        scopeVerified = true}
    for field, value in pairs(options or {}) do row[field] = value end
    return row
end

local requester = actor("Buyer-TestRealm")
requester.mailRecipient = "Buyer Surname"
local source = actor("Tailor-TestRealm", {realm = "TestRealm"})
local banker = actor("Banker-TestRealm")
local outside = actor("Stranger-TestRealm", {region = 1})
local otherFaction = actor("Horde-TestRealm", {faction = "Horde"})
local unknown = actor("Unknown-TestRealm", {scopeVerified = false})
local actors = {[requester.key] = requester, [source.key] = source, [banker.key] = banker,
    [outside.key] = outside, [otherFaction.key] = otherFaction, [unknown.key] = unknown}
local current = requester
local warbandAvailable = false
local inventory = {
    GetCurrentActor = function() return current end,
    GetActor = function(key) return actors[key] end,
    HasWarband = function() return warbandAvailable end,
}
local function logInAs(actorRecord)
    current.currentlyActive = false
    current = actorRecord
    current.currentlyActive = true
end
logInAs(requester)

local account = {disenchant = {revision = 12}}
local changes = 0
local function loadOrders()
    local FC = {state = {ready = true, db = account, characterKey = "active-wow-guid"}, NetworkInventory = inventory,
        Emit = function(_, event) assert(event == "NETWORK_ORDERS_CHANGED"); changes = changes + 1 end}
    assert(loadfile("FluxCraft/NetworkOrders.lua"))("FluxLogistics", FC)
    return FC.NetworkOrders, FC
end
local clock = 800
GetServerTime = function() clock = clock + 1; return clock end
local orders, runtime = loadOrders()
assert(#orders.GetOpen() == 0 and orders.GetRevision() == 0 and not account.networkOrders,
    "reading an empty account leaves its unrelated saved data alone")

do
    runtime.Network = {SupplyStockKey = function(key, location, id) return key .. "/" .. location .. "/" .. id end}
    local held, qualified = orders.GetSupplyReservations()
    assert(qualified and not next(held) and not account.networkOrders, "a fresh account has a qualified empty hold set")
    account.networkOrders = {schema = 999, worlds = {}}
    held, qualified = orders.GetSupplyReservations()
    assert(not qualified and not next(held), "an incompatible store cannot qualify a zero hold")
    account.networkOrders = nil
    runtime.Network = nil
end

local function request(kind, sourceKey, extras)
    local args = {kind = kind, itemID = 4305, quantity = 7, requesterKey = requester.key, sourceKey = sourceKey}
    for field, value in pairs(extras or {}) do args[field] = value end
    return orders.Create(args)
end
assert(not request("craft", source.key))
assert(not request("item", outside.key) and not request("item", otherFaction.key) and not request("item", unknown.key),
    "observed accounts cannot assign across worlds, factions, or unverified regions")
assert(not request("item", banker.key, {sourceLocation = "guild"}))
assert(not request("item", banker.key, {quantity = math.huge}))
assert(not request("item", banker.key, {quantity = 1.5}))
assert(not request("item", banker.key, {requesterKey = source.key}), "the current actor owns new requests")
assert(not account.networkOrders, "invalid requests must not create saved storage")

local draft = assert(request("craft", source.key, {recipeId = 3839, linkedJobID = 14, linkedRequirementID = 3}))
assert(draft.id == 1 and draft.status == "requested" and draft.nextAction == "await-source"
    and draft.createdAt == 801 and draft.recipeId == 3839 and draft.sourceLocation == "bags")
draft.quantity, draft.sourceKey = 900, requester.key
local duplicate = assert(request("craft", source.key, {recipeId = 3839, linkedJobID = 14, linkedRequirementID = 3}))
assert(duplicate.id == draft.id and duplicate.quantity == 7 and duplicate.sourceKey == source.key
    and orders.GetRevision() == 1 and changes == 1, "duplicate clicks must return the detached original order")
local conflict, reason = request("item", banker.key, {linkedJobID = 14, linkedRequirementID = 3})
assert(not conflict and reason == "linked-request-exists", "a linked requirement can only have one pending source")
local supplies = assert(request("item", banker.key, {sourceLocation = "bank", linkedJobID = 14, linkedRequirementID = 4}))
assert(supplies.id == 2 and supplies.sourceLocation == "bank" and #orders.GetOpen() == 2)
assert(orders.HasCharacterDependencies(requester) and orders.HasCharacterDependencies(source)
    and orders.HasCharacterDependencies(banker) and not orders.HasCharacterDependencies(outside)
    and not orders.HasCharacterDependencies(unknown),
    "deletion checks the active order participants in their own partition without editing the orders")
assert(not orders.MarkReady(draft.id) and not orders.Complete(draft.id))
logInAs(outside)
assert(not orders.Get(draft.id) and #orders.GetOpen() == 0,
    "another world sees none of this partition's requests")
logInAs(banker)
assert(not orders.Get(draft.id).nextAction and not orders.MarkReady(draft.id) and not orders.Cancel(draft.id),
    "another actor in this world sees the request without control over it")
assert(orders.Get(supplies.id).nextAction == "gather" and orders.Cancel(supplies.id).status == "cancelled")
assert(not orders.HasCharacterDependencies(banker), "a settled cancelled order does not block cached-character removal")
assert(not orders.Clear(draft.id) and orders.Clear(supplies.id) and not orders.Get(supplies.id))

logInAs(source)
source.interface = 16002
local runtime
orders, runtime = loadOrders()
local pending = assert(orders.Get(draft.id))
assert(pending.nextAction == "craft" and pending.interface == 16001,
    "the assigned source discovers the same pending craft after a relog or interface update")
assert(not orders.Complete(draft.id))

local recipe = {learned = true, outputKind = "item", outputItemID = 9999, characterKey = runtime.state.characterKey}
local queueAccepts, queued, previews = 0, nil, 0
local pureGoal = {intent = "additional"}
runtime.Catalog = {Get = function(id) assert(id == 3839); return recipe end}
runtime.Logistics = {Preview = function(args)
    assert(args.recipeId == 3839 and args.quantity == 7 and args.intent == "additional")
    previews = previews + 1
    return {status = "ready", rootRecipeId = 3839, rootItemID = 4305, summary = {requested = 7}, goal = pureGoal}
end}
runtime.Queue = {
    GetJobs = function() return queued and {queued} or {} end,
    GetJob = function(id) return queued and queued.id == id and queued end,
    Accept = function(plan, revalidate)
        assert(plan.goal.networkOrderID == draft.id and not pureGoal.networkOrderID)
        local concurrent, why = orders.QueueCraft(draft.id)
        assert(not concurrent and why == "source-queue-busy")
        local fresh = assert(revalidate())
        assert(fresh.goal.networkOrderID == draft.id and fresh.rootItemID == plan.rootItemID)
        queueAccepts = queueAccepts + 1
        queued = {id = 6, goal = fresh.goal, status = "queued"}
        return queued
    end,
}
assert(not orders.QueueCraft(draft.id) and previews == 0, "an observed option is not authorization for a different recipe")
recipe.outputItemID = 4305
local linked = assert(orders.QueueCraft(draft.id))
assert(linked.sourceQueueID == 6 and linked.linkedJobID == 14 and linked.linkedRequirementID == 3
    and orders.QueueCraft(draft.id).sourceQueueID == 6 and queueAccepts == 1 and previews == 2,
    "the source accepts one reviewed local plan separately from the requester requirement")
assert(not orders.MarkReady(draft.id), "the source cannot mark a linked craft ready until the queue confirms completion")
queued.status = "complete"
local ready = assert(orders.MarkReady(draft.id))
assert(ready.status == "ready" and ready.nextAction == "deliver" and ready.readyAt > ready.createdAt)
assert(not orders.MarkReady(draft.id))

local mailVisible, sendVisible, recipient, subject, attachment, copper, cod = false, false, "", "", nil, 0, 0
local switches, writes = 0, 0
MailFrame = {IsShown = function() return mailVisible end}
SendMailFrame = {IsShown = function() return sendVisible end}
MailFrameTab2 = {}
MailFrameTab_OnClick = function(tab, index)
    assert(tab == MailFrameTab2 and index == 2)
    switches, sendVisible = switches + 1, true
end
SendMailNameEditBox = {GetText = function() return recipient end,
    SetText = function(_, value) recipient, writes = value, writes + 1 end}
SendMailSubjectEditBox = {GetText = function() return subject end}
MailEditBox = {GetInputText = function() return "" end}
GetSendMailMoney, GetSendMailCOD = function() return copper end, function() return cod end
GetSendMailItem = function(slot) if slot == 1 and attachment then return "Other item", attachment end end
SendMail = function() error("preparing the recipient cannot send mail") end
assert(not orders.PrepareMail(draft.id) and switches == 0 and writes == 0)
mailVisible = true
recipient = "Someone Else"
assert(not orders.PrepareMail(draft.id) and switches == 1 and writes == 0 and recipient == "Someone Else")
recipient, subject = "", "Existing subject"
assert(not orders.PrepareMail(draft.id) and writes == 0 and subject == "Existing subject")
subject, attachment = "", 111
assert(not orders.PrepareMail(draft.id) and writes == 0 and recipient == "")
attachment, copper = nil, 100
assert(not orders.PrepareMail(draft.id) and writes == 0 and recipient == "")
copper = 0
assert(orders.PrepareMail(draft.id) and switches == 1 and writes == 1 and recipient == requester.mailRecipient)
assert(orders.PrepareMail(draft.id) and writes == 1 and orders.Get(draft.id).status == "ready",
    "the selected source can prepare only the verified recipient; this is not a send or queue receipt")
logInAs(requester)
assert(orders.Get(draft.id).nextAction == "await-delivery" and not account.queueByBuild and not orders.PrepareMail(draft.id))
assert(not orders.MarkSent(draft.id) and not orders.Complete(draft.id),
    "the requester cannot acknowledge the send or close it before the source marks the order sent")
logInAs(source)
local sent = assert(orders.MarkSent(draft.id))
assert(sent.status == "sent" and sent.senderComplete and sent.nextAction == "await-receipt" and sent.sentAt > sent.readyAt
    and #orders.GetOpen() == 1 and not orders.PrepareMail(draft.id) and not orders.MarkSent(draft.id))
logInAs(requester)
assert(orders.Get(draft.id).nextAction == "confirm-receipt" and not orders.Get(draft.id).senderComplete)
current.scopeVerified = false
assert(not orders.Get(draft.id) and not orders.Complete(draft.id) and #orders.GetOpen() == 0,
    "cached or unverified actor scope has no authority over persistent orders")
current.scopeVerified = true
local completed = assert(orders.Complete(draft.id))
assert(completed.status == "complete" and completed.completedAt > completed.sentAt
    and #orders.GetOpen() == 0 and not account.queueByBuild and account.disenchant.revision == 12,
    "manual acknowledgement closes the request without claiming inventory or mutating an execution queue")
assert(not orders.Complete(draft.id))
logInAs(source)
assert(orders.Get(draft.id).senderComplete, "a completed order retains the sender's confirmed milestone")
logInAs(banker)
assert(not orders.Clear(draft.id), "another same-world character cannot erase the completed request")
logInAs(requester)
assert(orders.Clear(draft.id) and not orders.Get(draft.id) and not orders.Clear(draft.id)
    and queued.status == "complete", "clearing removes the terminal record and leaves source crafting alone")

local abandoned = assert(request("craft", source.key, {itemID = 14144, recipeId = 18560}))
local partition = account.networkOrders.worlds[orders.GetScope(requester)]
partition.orders[abandoned.id].sourceQueueID = 20
local activeCraft = {id = 20, status = "queued", goal = {networkOrderID = abandoned.id}}
runtime.Queue.GetJob = function(id) if id == activeCraft.id then return activeCraft end end
assert(abandoned.id > supplies.id and orders.Cancel(abandoned.id) and not orders.Clear(abandoned.id))
logInAs(source)
assert(not orders.Clear(abandoned.id) and activeCraft.status == "queued", "clearing must not abandon a still-active source queue")
activeCraft.status = "cancelled"
assert(orders.Clear(abandoned.id) and not orders.Get(abandoned.id))
logInAs(requester)

do
    source.mailRecipient = "Tailor Surname"
    local tracked = assert(request("item", source.key, {itemID = 10940, quantity = 5}))
    local function stack(guid, count, variant, slot, extra)
        local item = {guid = guid, itemID = tracked.itemID, count = count, variantKey = variant,
            bag = 0, slot = slot, transfer = "mailable", locked = false, protected = false}
        for key, value in pairs(extra or {}) do item[key] = value end
        return item
    end
    local function material(guid, count, slot, extra) return stack(guid, count, "item:10940:0", slot, extra) end
    local bags, generation, epoch = {}, 1, 1
    local native, nativeByReference, draftMail, pendingTake
    local excluded, history = false, {}
    Flux = {AccountInventory = {RecordConfirmedLogisticsMail = function(record) history[#history + 1] = record end},
        Mail = {IsDisenchantShipment = function(subject) return excluded and subject == "FL-NET-1-1" end},
        Disenchant = {
            Snapshot = function() return {source = "builtin", sourceGeneration = epoch, generation = generation,
                reliable = true, items = bags} end,
            PrepareShipment = function(shipment, items, report)
                assert(#items == 1 and items[1].identity == shipment.identity and items[1].quantity == shipment.quantity
                    and shipment.recipientName == requester.mailRecipient and shipment.senderName == source.mailRecipient)
                draftMail = {shipment = shipment, report = report}
                return true
            end,
            ObserveMaterialShipment = function(shipment, sender, returned)
                assert(sender == (returned and requester.mailRecipient or source.mailRecipient))
                local evidence = native
                if nativeByReference then evidence = nativeByReference[shipment.reference] end
                if not evidence then return nil, "mail-not-found" end
                assert(shipment.reference == evidence.reference)
                return {kind = returned and "returned" or "inbox", reference = evidence.reference, confirmed = true,
                    exactEnvelope = true, itemID = shipment.itemID, quantity = evidence.quantity, variant = evidence.variant,
                    sender = evidence.sender, attachmentCount = 1, daysRemaining = evidence.days}
            end,
            CollectShipment = function(shipment, sender, attachment, capture, report)
                assert(shipment.id == tracked.id and attachment.itemID == tracked.itemID and attachment.id == tracked.id)
                assert(sender == (shipment.state == "returned" and requester.mailRecipient or source.mailRecipient))
                local before = assert(capture(tracked.id, attachment.id))
                pendingTake = {shipment = shipment, report = report, before = before}
                return true
            end,
        },
    }
    local function acknowledgeSend(expected)
        local shipment = draftMail.shipment
        local proof = {kind = "sent", confirmed = true, reference = shipment.reference, attachmentCount = 1,
            itemID = shipment.itemID, quantity = shipment.quantity, exactDraft = true, recipient = requester.key}
        proof.recipient = source.key
        assert(not draftMail.report(tracked.id, proof))
        proof.recipient = requester.key
        assert(draftMail.report(tracked.id, proof) and not draftMail.report(tracked.id, proof))
        local sentLeg = assert(orders.Get(tracked.id))
        assert(sentLeg.mail.state == "in-transit" and sentLeg.status == "sent" and sentLeg.senderComplete,
            "an exact send acknowledges the sender's current parcel while the shared order stays open")
        assert(shipment.quantity == expected)
        return shipment
    end
    local function envelope(shipment, sender, days)
        native = {reference = shipment.reference, quantity = shipment.quantity, variant = shipment.variant,
            sender = sender, days = days or 30}
        if nativeByReference then nativeByReference[shipment.reference] = native end
    end
    local function takeProof(kind, sender)
        local currentShipment = pendingTake.shipment
        return {kind = kind, before = pendingTake.before, confirmed = true, reference = currentShipment.reference,
            itemID = tracked.itemID, quantity = currentShipment.quantity, sender = sender, markID = tracked.id}
    end

    logInAs(source)
    recipient = ""
    assert(orders.MarkReady(tracked.id))
    bags = {material("whole-three", 3, 1), material("whole-two", 2, 2), material("protected", 5, 3, {protected = true}),
        material("bound", 5, 4, {transfer = "self"}), material("too-many", 8, 5)}
    assert(not orders.HasMailTransport() and not orders.PrepareTrackedMail(tracked.id),
        "older owners remain on the manual path without a managed-envelope exclusion")
    excluded = true
    local owner = Flux.Disenchant
    local snapshot, prepare = owner.Snapshot, owner.PrepareShipment
    local currentStacks = {material("bank-withdrawal", 5, 7,
        {bag = 5, protected = true, craftProtected = true, gearProtected = false})}
    owner.GetNetworkMaterialStacks = function(itemID)
        assert(itemID == tracked.itemID)
        return currentStacks
    end
    owner.Snapshot = function() error("the cached full-bag snapshot has not caught up to the withdrawal") end
    local unreserved = 0
    runtime.Queue = {AvailableCount = function(itemID, carried, _, except)
        assert(itemID == tracked.itemID and carried == 5 and except == tracked.id)
        return unreserved
    end}
    assert(#assert(orders.GetMailOptions(tracked.id)) == 0, "another craft's reservation still blocks the transfer")
    unreserved = 5
    assert(orders.GetMailOptions(tracked.id)[1].identity == "bank-withdrawal")
    owner.PrepareShipment = function(_, items, _, authorize)
        local live = currentStacks[1]
        assert(#items == 1 and items[1].quantity == 5 and authorize(live))
        unreserved = 4
        assert(not authorize(live), "the mail owner rechecks reservations before attaching")
        return false, "mail-allocation-unverified"
    end
    assert(not orders.PrepareTrackedMail(tracked.id, "bank-withdrawal"))
    owner.GetNetworkMaterialStacks, owner.Snapshot, owner.PrepareShipment, runtime.Queue = nil, snapshot, prepare, nil
    local options = assert(orders.GetMailOptions(tracked.id))
    assert(orders.HasMailTransport() and #options == 2 and options[1].identity == "whole-three")
    assert(not orders.PrepareTrackedMail(tracked.id, "bound"))
    local staged = assert(orders.PrepareTrackedMail(tracked.id))
    assert(staged.mail.reference:match("^FL%-NET%-%d+%-2$") and staged.mail.state == "staged"
        and staged.status == "ready" and staged.nextAction == "send" and not orders.MarkSent(tracked.id)
        and not orders.Cancel(tracked.id), "staging an exact stack neither sends it nor accepts manual proof")
    local reference = staged.mail.reference
    assert(orders.HasLiveDraft(tracked.id, reference) and not orders.CanSendPreparedMail(tracked.id, reference))
    assert(not orders.CanClear(tracked.id) and not orders.Clear(tracked.id), "a live draft cannot be cleared")
    local submitted, nativeReason = orders.SendPreparedMail(tracked.id, reference)
    assert(not submitted and nativeReason == "mail-send-native" and not orders.Get(tracked.id).mail.sendRequestedAt,
        "an older owner still leaves a native draft without marking it sent")
    local sendCalls, rejectSend = 0, true
    Flux.Disenchant.SendPreparedShipment = function(shipment)
        assert(shipment.reference == reference and shipment.recipient == requester.key and shipment.quantity == 3
            and shipment.sendRequestedAt)
        sendCalls = sendCalls + 1
        if rejectSend then return false, "mail-send-native" end
        local repeated, why = orders.SendPreparedMail(tracked.id, reference)
        assert(not repeated and why == "mail-send-pending")
        return true
    end
    assert(orders.CanSendPreparedMail(tracked.id, reference) and not orders.SendPreparedMail(tracked.id, reference .. "-old"))
    logInAs(requester)
    assert(not orders.SendPreparedMail(tracked.id, reference) and sendCalls == 0)
    logInAs(source)
    assert(not orders.SendPreparedMail(tracked.id, reference) and sendCalls == 1
        and orders.HasLiveDraft(tracked.id, reference), "a proven pre-dispatch rejection leaves Blizzard Send available")
    rejectSend = false
    assert(orders.SendPreparedMail(tracked.id, reference) and sendCalls == 2)
    local waiting = assert(orders.Get(tracked.id))
    assert(waiting.status == "ready" and waiting.mail.state == "staged" and waiting.mail.sendPending
        and not waiting.senderComplete and waiting.nextAction == "wait-send" and not waiting.mail.sentAt and waiting.mail.sendRequestedAt
        and not orders.HasLiveDraft(tracked.id, reference) and not orders.CanSendPreparedMail(tracked.id, reference))
    assert(not orders.SendPreparedMail(tracked.id, reference) and sendCalls == 2,
        "a submitted parcel can only advance on exact native acknowledgment")
    assert(not orders.CanClear(tracked.id) and not orders.Clear(tracked.id), "a native send awaiting acknowledgement cannot be cleared")
    local rejected = {kind = "send-rejected", confirmed = true, reference = reference, attachmentCount = 1,
        itemID = tracked.itemID, quantity = 3, exactDraft = true, recipient = source.key}
    assert(not draftMail.report(tracked.id, rejected), "a rejection for the wrong recipient cannot unlock a send")
    rejected.recipient, rejected.attachmentCount = requester.key, 2
    assert(not draftMail.report(tracked.id, rejected), "a changed attachment manifest cannot unlock a send")
    rejected.attachmentCount = 1
    assert(draftMail.report(tracked.id, rejected))
    local retry = assert(orders.Get(tracked.id))
    assert(retry.status == "ready" and retry.mail.reference == reference and retry.mail.liveDraft
        and not retry.mail.sendRequestedAt and not retry.mail.sentAt and not retry.mail.sendPending
        and retry.mail.reason == "mail-send-rejected" and orders.CanSendPreparedMail(tracked.id, reference),
        "a native rejection with the intact draft returns the same parcel to the sender")
    assert(orders.SendPreparedMail(tracked.id, reference) and sendCalls == 3)
    assert(#history == 0, "submitting or rejecting a send does not publish History")
    local first = acknowledgeSend(3)
    assert(#history == 1 and history[1].confirmed and history[1].phase == "sent"
        and history[1].reference == first.reference and history[1].orderID == tracked.id
        and history[1].identity == "item:10940:0" and history[1].quantity == 3)
    local link = history[1]
    assert(orders.GetHistoryOrder(link.world, link.orderID, link.createdAt)
        and not orders.GetHistoryOrder("other-scope", link.orderID, link.createdAt)
        and not orders.GetHistoryOrder(link.world, link.orderID, link.createdAt + 1),
        "History resolves an order only at its recorded scope and creation identity")

    logInAs(requester)
    orders, runtime = loadOrders()
    assert(orders.Get(tracked.id).mail.reference == first.reference and not orders.Complete(tracked.id))
    envelope(first, "other-sender")
    assert(not orders.InspectMail(tracked.id) and not orders.GetVerifiedInboxQuantity(tracked.id))
    envelope(first, source.key, 0.5)
    assert(orders.GetVerifiedInboxQuantity(tracked.id) == 3)
    local inbox = assert(orders.InspectMail(tracked.id))
    assert(inbox.mail.state == "inbox" and inbox.mail.expiresAt > 1000 and not inbox.receivedQuantity)
    bags = {}
    assert(orders.CollectMail(tracked.id) and not orders.GetVerifiedInboxQuantity(tracked.id)
        and not orders.Complete(tracked.id))
    assert(not orders.CanClear(tracked.id) and not orders.Clear(tracked.id), "an active native pickup cannot be cleared")
    local proof = takeProof("collected", source.key)
    assert(not pendingTake.report(tracked.id, proof), "native acknowledgement alone cannot fake carried stock")
    bags, generation = {stack("other-variant", 3, "item:10940:6", 1)}, 2
    assert(not pendingTake.report(tracked.id, proof), "gaining different variants does not match the attachment")
    bags, epoch = {material("received", 3, 1)}, 2
    assert(not pendingTake.report(tracked.id, proof), "a provider handover invalidates the pickup baseline")
    epoch = 1
    assert(pendingTake.report(tracked.id, proof) and not pendingTake.report(tracked.id, proof))
    assert(#history == 2 and history[2].phase == "received" and history[2].reference == first.reference
        and history[2].sender == source.mailRecipient and history[2].recipient == requester.mailRecipient,
        "only a verified pickup publishes the receipt")
    local partial = assert(orders.Get(tracked.id))
    assert(partial.status == "ready" and partial.receivedQuantity == 3 and partial.mail.state == "collected")

    logInAs(source)
    assert(not orders.Get(tracked.id).senderComplete, "the unshipped remainder becomes new source work")
    bags = {material("second-stack", 2, 1)}
    assert(orders.PrepareTrackedMail(tracked.id))
    local second = acknowledgeSend(2)
    assert(second.reference ~= first.reference and second.reference:match("%-3$"))
    envelope(second, requester.key)
    bags = {}
    local returned = assert(orders.InspectMail(tracked.id))
    assert(returned.nextAction == "collect-return" and returned.nextActorKey == source.key and returned.receivedQuantity == 3
        and not returned.senderComplete, "an exact return reopens work on the sender")
    assert(orders.CollectMail(tracked.id))
    assert(pendingTake.report(tracked.id, {kind = "uncertain", confirmed = true, reference = second.reference}))
    assert(orders.Get(tracked.id).nextActorKey == source.key, "an uncertain returned pickup still belongs to the source")
    logInAs(requester)
    assert(not orders.InspectMail(tracked.id) and not orders.GetVerifiedInboxQuantity(tracked.id))
    logInAs(source)
    assert(orders.CollectMail(tracked.id))
    bags, generation = {material("returned-to-source", 2, 1)}, 3
    assert(pendingTake.report(tracked.id, takeProof("return-collected", requester.key)))
    assert(orders.Get(tracked.id).status == "ready" and orders.Get(tracked.id).receivedQuantity == 3,
        "a returned attachment reopens the remainder without claiming recipient delivery")

    assert(orders.PrepareTrackedMail(tracked.id))
    local third = acknowledgeSend(2)
    logInAs(requester)
    envelope(third, source.key, 0)
    assert(not orders.GetVerifiedInboxQuantity(tracked.id) and not orders.CollectMail(tracked.id))
    envelope(third, source.key)
    bags = {material("prior-receipt", 3, 1)}
    assert(orders.CollectMail(tracked.id))
    bags, generation = {material("recipient-total", 5, 1)}, 4
    assert(pendingTake.report(tracked.id, takeProof("collected", source.key)))
    local delivered = assert(orders.Get(tracked.id))
    assert(delivered.receivedQuantity == 5 and delivered.status == "complete" and #orders.GetOpen() == 0)
    assert(not account.queueByBuild and orders.SameWorld(requester, source) and not orders.SameWorld(requester, outside))

    local storage = assert(orders.Create({kind = "item", requesterKey = requester.key, sourceKey = source.key,
        itemID = 10940, quantity = 2, sourceLocation = "bags-bank", mailboxRequest = true, delivery = "storage"}))
    local ordinary = assert(orders.Create({kind = "item", requesterKey = requester.key, sourceKey = source.key,
        itemID = 10940, quantity = 1, sourceLocation = "bags-bank", mailboxRequest = true}))
    logInAs(source)
    bags = {material("storage-output", 2, 1), material("ordinary-output", 1, 2)}
    local ordinarySend, storageAPI = owner.SendPreparedShipment, runtime.MailStorage
    local storageSubject = "Flux Storage 2S test-parcel stamps"
    owner.SupportsStorageMail, owner.SupportsNetworkMaterialBatches = true, true
    runtime.MailStorage = {CreateRequestSubject = function(name)
        assert(name == requester.mailRecipient)
        return storageSubject
    end}
    local storageMail = assert(orders.PrepareTrackedMail(storage.id)).mail
    assert(storageMail.storageSubject == storageSubject and not storageMail.batchID and not orders.Get(ordinary.id).mail,
        "storage and ordinary requests for the same recipient remain separate")
    owner.SendPreparedShipment = function(shipment)
        assert(shipment.reference == storageMail.reference and shipment.storageSubject == storageSubject)
        return true
    end
    assert(orders.SendPreparedMail(storage.id, storageMail.reference))
    local storageProof = {kind = "sent", confirmed = true, reference = storageMail.reference, attachmentCount = 1,
        itemID = storage.itemID, quantity = 2, exactDraft = true, recipient = requester.key}
    assert(not draftMail.report(storage.id, storageProof), "ordinary proof cannot complete a storage shipment")
    storageProof.storageSubject = storageSubject
    assert(draftMail.report(storage.id, storageProof) and not draftMail.report(storage.id, storageProof))
    assert(orders.Get(storage.id).status == "complete" and orders.Get(storage.id).receivedQuantity == 2,
        "verified storage delivery closes the request without an inventory pickup")
    owner.SendPreparedShipment, runtime.MailStorage = ordinarySend, storageAPI
    owner.SupportsStorageMail, owner.SupportsNetworkMaterialBatches = nil, nil
    logInAs(requester)
    assert(orders.Cancel(ordinary.id))

    local pendingCraft = assert(request("craft", source.key, {itemID = 10940, quantity = 5, recipeId = 7420}))
    logInAs(source)
    assert(not orders.GetMailOptions(pendingCraft.id) and not orders.PrepareTrackedMail(pendingCraft.id)
        and orders.Get(pendingCraft.id).status == "requested" and orders.Cancel(pendingCraft.id))

    logInAs(requester)
    tracked = assert(request("item", source.key, {itemID = 10940, quantity = 3}))
    logInAs(source)
    bags = {material("uncertain-send", 3, 1)}
    local pending = assert(orders.PrepareTrackedMail(tracked.id)).mail
    Flux.Disenchant.SendPreparedShipment = function(shipment)
        assert(shipment.reference == pending.reference)
        sendCalls = sendCalls + 1
        return nil
    end
    local expectedSendCalls = sendCalls + 1
    local acknowledged, failure = orders.SendPreparedMail(tracked.id, pending.reference)
    assert(not acknowledged and failure == "mail-send-unverified" and sendCalls == expectedSendCalls)
    assert(not orders.SendPreparedMail(tracked.id, pending.reference) and not orders.PrepareTrackedMail(tracked.id))
    local unresolved = assert(orders.Get(tracked.id))
    assert(unresolved.mail.state == "uncertain" and unresolved.mail.sendRequestedAt and not unresolved.mail.sentAt)
    assert(draftMail.report(tracked.id, {kind = "uncertain", confirmed = true, reference = pending.reference,
        reason = "mail-draft-unresolved"}) and not orders.SendPreparedMail(tracked.id, pending.reference),
        "the native failure callback releases the operation for inspection without authorizing a resend")
    orders, runtime = loadOrders()
    assert(not orders.HasLiveDraft(tracked.id, pending.reference) and not orders.SendPreparedMail(tracked.id, pending.reference)
        and not orders.MarkSent(tracked.id) and sendCalls == expectedSendCalls, "a live session and native acknowledgment cannot be replaced by a reload")
    logInAs(requester)
    envelope(pending, source.key)
    local located = assert(orders.InspectMail(tracked.id))
    assert(located.status == "sent" and located.mail.state == "inbox" and located.mail.envelopeObservedAt
        and not located.mail.sentAt and not located.senderComplete and sendCalls == expectedSendCalls,
        "only a positive native inbox can recover a lost send acknowledgment")
    logInAs(source)
    assert(orders.Get(tracked.id).senderComplete, "exact recipient inbox recovery also settles the sender's leg")
    logInAs(requester)
    bags = {}
    assert(not orders.ResolveNativeMail(pending.reference, true) and not orders.ResolveNativeMail("Other message", false))
    local manual = assert(orders.ResolveNativeMail(pending.reference, false))
    local receipt = assert(manual.capture(tracked.id, tracked.id))
    local proof = {kind = "collected", confirmed = true, reference = pending.reference, itemID = tracked.itemID,
        quantity = 3, sender = source.key, markID = tracked.id, before = receipt}
    assert(not manual.report(tracked.id, proof))
    bags, generation = {material("ordinary-native-pickup", 3, 1)}, 7
    assert(manual.report(tracked.id, proof) and orders.Get(tracked.id).status == "complete" and orders.Clear(tracked.id),
        "the ordinary native attachment pickup uses the same exact receipt and permits clearing")

    do
        local owner = Flux.Disenchant
        local providerSnapshot = owner.Snapshot
        local liveAll, liveMatching, nativeAvailable = 2, 1, true
        local function pickupRoute(identity)
            logInAs(requester)
            tracked = assert(request("item", source.key, {itemID = 10940, quantity = 3}))
            logInAs(source)
            bags = {material(identity, 3, 1)}
            local mail = assert(orders.PrepareTrackedMail(tracked.id)).mail
            assert(draftMail.report(tracked.id, {kind = "sent", confirmed = true, reference = mail.reference,
                itemID = mail.itemID, quantity = 3, attachmentCount = 1, exactDraft = true, recipient = requester.key}))
            logInAs(requester)
            bags = {}
            envelope(mail, source.key)
            return assert(orders.ResolveNativeMail(mail.reference, false)), mail
        end
        local function pickupProof(route, mail)
            return {kind = "collected", confirmed = true, reference = mail.reference, itemID = mail.itemID,
                quantity = 3, sender = source.key, markID = tracked.id,
                before = assert(route.capture(tracked.id, tracked.id))}
        end

        local route, mail = pickupRoute("live-receipt")
        owner.GetMaterialReceiptCounts = function(itemID, variant)
            assert(itemID == mail.itemID and variant == mail.variant)
            if nativeAvailable then return liveAll, liveMatching end
        end
        owner.Snapshot = function() error("native receipt must not read a stalled provider snapshot") end
        local evidence = pickupProof(route, mail)
        assert(evidence.before.nativeCounts and evidence.before.all == 2 and evidence.before.matching == 1)
        liveAll, liveMatching = 5, 3
        assert(not route.report(tracked.id, evidence), "wrong variant gain cannot complete a native receipt")
        liveAll, liveMatching = 6, 4
        assert(not route.report(tracked.id, evidence), "wrong total gain cannot complete a native receipt")
        nativeAvailable = false
        assert(not route.report(tracked.id, evidence), "native receipt proof must remain in its original mode")
        nativeAvailable, liveAll = true, 5
        assert(route.report(tracked.id, evidence) and orders.Get(tracked.id).status == "complete",
            "an exact native receipt completes without a provider publication")

        owner.Snapshot = providerSnapshot
        route, mail = pickupRoute("provider-receipt")
        nativeAvailable = false
        evidence = pickupProof(route, mail)
        assert(not evidence.before.nativeCounts and evidence.before.source == "builtin")
        bags = {material("provider-gain", 3, 1)}
        nativeAvailable, liveAll, liveMatching = true, 3, 3
        assert(not route.report(tracked.id, evidence), "provider receipt still requires a new generation")
        local priorEpoch = epoch
        generation, epoch = generation + 1, epoch + 1
        assert(not route.report(tracked.id, evidence), "provider receipt still requires the same source generation")
        epoch = priorEpoch
        assert(route.report(tracked.id, evidence) and orders.Get(tracked.id).status == "complete",
            "unsupported native counts preserve the existing provider fallback")
        owner.GetMaterialReceiptCounts = nil
    end

    tracked = assert(request("item", source.key, {itemID = 10940, quantity = 3}))
    logInAs(source)
    bags = {material("old-draft", 3, 1)}
    local old = assert(orders.PrepareTrackedMail(tracked.id))
    assert(not orders.CanClear(tracked.id))
    orders, runtime = loadOrders()
    assert(old.mail.state == "staged" and not orders.HasLiveDraft(tracked.id, old.mail.reference))
    logInAs(banker)
    assert(not orders.CanClear(tracked.id) and not orders.Clear(tracked.id), "only a participant may clear historical delivery")
    logInAs(source)
    local record = partition.orders[tracked.id]
    local revision = orders.GetRevision()
    assert(orders.CanClear(tracked.id) and orders.Clear(tracked.id) and not orders.Get(tracked.id)
        and orders.GetRevision() == revision + 1, "a persisted delivery with no live draft can be removed explicitly")
    for _, open in ipairs(orders.GetOpen()) do assert(open.id ~= tracked.id) end
    for _, listed in ipairs(orders.List()) do assert(listed.id ~= tracked.id) end
    assert(record.mail.state == "staged" and not record.mail.sentAt and not record.receivedQuantity,
        "removing the task does not infer sending, collection or stock")

    logInAs(requester)
    tracked = assert(request("item", source.key, {itemID = 10940, quantity = 3}))
    logInAs(source)
    bags = {material("reload-draft", 3, 1)}
    local saved = assert(orders.PrepareTrackedMail(tracked.id)).mail
    local proof, probes
    probes = 0
    Flux.Disenchant.ObserveUnsentMaterialShipment = function(candidate)
        assert(sendVisible and candidate.reference == saved.reference and candidate.state == "uncertain")
        probes = probes + 1
        return proof
    end
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and probes == 0,
        "an in-session draft remains active rather than recoverable")
    orders, runtime = loadOrders()
    local persisted = partition.orders[tracked.id].mail
    native, nativeByReference = nil, nil
    sendVisible, mailVisible = false, false
    local beforeSwitch, beforeRevision = switches, orders.GetRevision()
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and switches == beforeSwitch and probes == 0,
        "recovery cannot open a closed mailbox")
    mailVisible = true
    logInAs(requester)
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and switches == beforeSwitch)
    logInAs(source)
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference .. "-wrong") and switches == beforeSwitch)
    for _, field in ipairs({"sendRequestedAt", "sentAt", "envelopeObservedAt"}) do
        persisted[field] = 1
        assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and switches == beforeSwitch and probes == 0,
            "an observed or attempted send must never be automatically retried")
        persisted[field] = nil
    end
    native = {reference = saved.reference, quantity = 3, variant = saved.variant, sender = requester.key, days = 1}
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and persisted.state == "staged" and probes == 0,
        "a returned envelope is not proof that the draft was never sent")
    native = nil
    assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and switches == beforeSwitch + 1
        and probes == 1 and orders.GetRevision() == beforeRevision,
        "an empty inbox without the original carried stack cannot authorize a resend")
    proof = {kind = "failed", confirmed = true, reference = saved.reference, itemID = saved.itemID,
        quantity = saved.quantity, identity = saved.identity, variant = saved.variant, originalStackCarried = true}
    for _, mismatch in ipairs({{"identity", "different-stack"}, {"quantity", 2}, {"variant", "item:10940:1"}}) do
        local field, value = mismatch[1], proof[mismatch[1]]
        proof[field] = mismatch[2]
        assert(not orders.RecoverUnsentMail(tracked.id, saved.reference) and persisted.state == "staged")
        proof[field] = value
    end
    local recovered = assert(orders.RecoverUnsentMail(tracked.id, saved.reference))
    assert(recovered.status == "ready" and recovered.mail.state == "failed" and not recovered.mail.sentAt
        and recovered.mail.identity == saved.identity and orders.GetRevision() == beforeRevision + 1 and sendCalls == expectedSendCalls,
        "the exact original stack releases a persisted unsent draft without sending it")
    local retry = assert(orders.PrepareTrackedMail(tracked.id)).mail
    assert(retry.reference ~= saved.reference and retry.identity == saved.identity,
        "the released draft can be prepared again with a fresh reference")

    logInAs(requester)
    local oversized = assert(request("item", source.key, {itemID = 10940, quantity = 15}))
    logInAs(source)
    bags = {material("oversized-reagent", 200, 1, {bag = 5})}
    local splits = 0
    Flux.Disenchant.SplitNetworkMaterial = function(item, amount)
        assert(item.bag == 5 and item.guid == "oversized-reagent" and item.count == 200 and amount == 15)
        splits = splits + 1
        return true
    end
    assert(orders.SplitForTrackedMail(oversized.id) and #orders.GetMailOptions(oversized.id) == 0
        and orders.Get(oversized.id).status == "requested")
    local repeated, waiting = orders.SplitForTrackedMail(oversized.id)
    assert(not repeated and waiting == "mail-split-waiting" and splits == 1)
    bags = {material("oversized-reagent", 185, 1, {bag = 5}), material("exact-reagent", 15, 2, {bag = 5})}
    generation = generation + 1
    local splitOptions = assert(orders.GetMailOptions(oversized.id))
    assert(#splitOptions == 1 and splitOptions[1].identity == "exact-reagent" and splitOptions[1].quantity == 15)
    Flux = nil
end

do
    logInAs(requester)
    banker.mailRecipient = "Banker Surname"
    local cloth, dye, herb, flask, vendor = 4338, 61235, 10940, 3371, 2321
    local dyeRecipe = 216069
    local function transfer(itemID, quantity, character, location)
        return {kind = "item", itemID = itemID, quantity = quantity, sourceKey = character.key,
            sourceLocation = location or "bags"}
    end
    local function proposal(itemID, quantity, routes)
        return {itemID = itemID, quantity = quantity, covered = #routes > 0 and quantity or 0,
            remaining = #routes == 0 and quantity or 0, routes = routes}
    end
    local rootJob = {id = 144, status = "queued", characterKey = runtime.state.characterKey,
        requirements = {{itemID = cloth, quantity = 8}, {itemID = dye, quantity = 4}, {itemID = vendor, quantity = 2}},
        networkSupply = {
            proposal(cloth, 8, {transfer(cloth, 6, banker, "bank"), transfer(cloth, 2, source)}),
            proposal(dye, 4, {{kind = "craft", itemID = dye, quantity = 4, sourceKey = source.key, recipeId = dyeRecipe,
                dependencies = {transfer(herb, 3, banker), transfer(flask, 1, banker)}}}),
            proposal(vendor, 2, {}),
        }}
    local dyeJob, localAccepts
    localAccepts = 0
    local function stockKey(actorKey, location, itemID) return table.concat({actorKey, location, itemID}, "/") end
    runtime.Network = {SupplyStockKey = stockKey}
    runtime.Queue = {
        GetJob = function(id)
            if current == requester and id == rootJob.id then return rootJob end
            if current == source and dyeJob and id == dyeJob.id then return dyeJob end
        end,
        GetJobs = function()
            if current == source and dyeJob then return {dyeJob} end
            if current == requester then return {rootJob} end
            return {}
        end,
        AvailableCount = function(itemID, physical, _, exceptOrderID)
            return math.max(0, physical - (orders.GetCarriedSupplyHolds(exceptOrderID)[tostring(itemID)] or 0))
        end,
        Accept = function(plan, revalidate)
            assert(revalidate().goal.networkOrderID == plan.goal.networkOrderID)
            localAccepts = localAccepts + 1
            dyeJob = {id = 27, goal = plan.goal, rootRecipeId = plan.rootRecipeId, rootItemID = plan.rootItemID,
                characterKey = runtime.state.characterKey, status = "queued", tasks = {}}
            return dyeJob
        end,
    }
    runtime.Catalog = {Get = function(id)
        assert(current == source and id == dyeRecipe)
        return {learned = true, outputKind = "item", outputItemID = dye, characterKey = runtime.state.characterKey}
    end}
    runtime.Logistics = {Preview = function(args)
        assert(args.recipeId == dyeRecipe and args.quantity == 4 and args.disableNetworkSupply == true)
        return {status = "ready", rootRecipeId = dyeRecipe, rootItemID = dye, summary = {requested = 4},
            goal = {intent = "additional"}}
    end}
    local beforeCount, beforeRevision = #orders.GetOpen(), orders.GetRevision()
    local dependency = rootJob.networkSupply[2].routes[1].dependencies[2]
    dependency.sourceKey = outside.key
    assert(not orders.CommitJobSupply(rootJob) and #orders.GetOpen() == beforeCount
        and orders.GetRevision() == beforeRevision, "an invalid leaf must leave the entire approved set untouched")
    dependency.sourceKey = banker.key
    assert(orders.CommitJobSupply(rootJob) and #orders.GetOpen() == beforeCount + 5
        and orders.GetRevision() == beforeRevision + 1)
    assert(orders.CommitJobSupply(rootJob) and #orders.GetOpen() == beforeCount + 5
        and orders.GetRevision() == beforeRevision + 1, "reapplying the saved routes cannot duplicate either round of delivery")
    local clothOrders, dyeOrders = orders.GetLinkedSupply(rootJob.id, 1), orders.GetLinkedSupply(rootJob.id, 2)
    local dyeOrder = assert(dyeOrders[1])
    assert(#clothOrders == 2 and #dyeOrders == 1 and dyeOrder.sourceKey == source.key
        and dyeOrder.requesterKey == requester.key and dyeOrder.waitingForMaterials and not dyeOrder.nextActorKey)
    local herbOrder = assert(orders.Get(dyeOrder.dependencyIDs[1]))
    local flaskOrder = assert(orders.Get(dyeOrder.dependencyIDs[2]))
    assert(herbOrder.sourceKey == banker.key and herbOrder.requesterKey == source.key
        and flaskOrder.sourceKey == banker.key and flaskOrder.requesterKey == source.key
        and herbOrder.parentOrderID == dyeOrder.id and flaskOrder.parentOrderID == dyeOrder.id)
    local reserved = orders.GetSupplyReservations()
    assert(reserved[stockKey(banker.key, "bank", cloth)] == 6 and reserved[stockKey(banker.key, "bags", herb)] == 3
        and reserved[stockKey(source.key, "bags", dye)] == nil)
    local committed = orders.GetSupplyReservations(nil, true)
    assert(committed[stockKey(banker.key, "bags", herb)] == 3,
        "an identified ingredient shipment is committed to its parent craft")
    assert(not committed[stockKey(banker.key, "bank", cloth)],
        "an order without verified craft input linkage stays in the general reserved count")
    logInAs(source)
    orders.ReconcileSupply()
    assert(not orders.QueueCraft(dyeOrder.id) and not orders.MarkReady(dyeOrder.id) and localAccepts == 0)

    local bags, generation, draft, take = {}, 1
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        Snapshot = function()
            return {source = "fixture", sourceGeneration = 1, generation = generation, reliable = true, items = bags}
        end,
        PrepareShipment = function(shipment, _, report)
            draft = {shipment = shipment, report = report}
            return true
        end,
        ObserveMaterialShipment = function(shipment)
            return {kind = "inbox", confirmed = true, exactEnvelope = true, attachmentCount = 1, daysRemaining = 30,
                reference = shipment.reference, itemID = shipment.itemID, quantity = shipment.quantity,
                variant = shipment.variant, sender = shipment.sender}
        end,
        CollectShipment = function(shipment, _, attachment, capture, report)
            take = {before = assert(capture(shipment.id, attachment.id)), report = report}
            return true
        end,
    }}
    local function ship(order, sender, receiver)
        logInAs(sender)
        mailVisible, sendVisible = true, true
        local variant = "item:" .. order.itemID .. ":0"
        local function stack()
            return {guid = "chain-" .. order.id, itemID = order.itemID, count = order.quantity, variantKey = variant,
                bag = 0, slot = 1, transfer = "mailable", locked = false, protected = false}
        end
        bags = {stack()}
        local staged = assert(orders.PrepareTrackedMail(order.id)).mail
        assert(staged.sender == sender.key and staged.recipient == receiver.key and staged.quantity == order.quantity)
        assert(draft.report(order.id, {kind = "sent", confirmed = true, reference = staged.reference,
            attachmentCount = 1, itemID = order.itemID, quantity = order.quantity, exactDraft = true, recipient = receiver.key}))
        assert(not orders.GetSupplyReservations()[stockKey(sender.key, order.sourceLocation, order.itemID)])
        logInAs(receiver)
        bags = {}
        assert(orders.InspectMail(order.id) and orders.CollectMail(order.id))
        local receipt = {kind = "collected", confirmed = true, before = take.before, reference = staged.reference,
            itemID = order.itemID, quantity = order.quantity, sender = sender.key, markID = order.id}
        assert(not take.report(order.id, receipt), "mail receipt still requires a matching carried increase")
        bags, generation = {stack()}, generation + 1
        assert(take.report(order.id, receipt) and orders.Get(order.id).receivedQuantity == order.quantity)
        orders.ReconcileSupply()
    end
    ship(clothOrders[1], banker, requester)
    ship(herbOrder, banker, source)
    assert(localAccepts == 0 and not orders.Clear(herbOrder.id), "the first ingredient does not release the recipe")
    ship(flaskOrder, banker, source)
    assert(localAccepts == 1 and orders.Get(dyeOrder.id).sourceQueueID == dyeJob.id
        and not orders.Get(dyeOrder.id).waitingForMaterials and not orders.MarkReady(dyeOrder.id))
    orders.ReconcileSupply()
    assert(localAccepts == 1, "resuming the source reuses its existing queued craft")
    dyeJob.status = "paused"
    dyeJob.tasks[1] = {recipeId = dyeRecipe, outputItemID = dye, status = "pending", completedExecutions = 2, yield = 1}
    orders.ReconcileSupply()
    assert(localAccepts == 1 and orders.Get(dyeOrder.id).status == "requested"
        and orders.GetCarriedSupplyHolds()[tostring(dye)] == 2,
        "paused batches retain proven partial output without scheduling another batch")
    dyeJob.status = "complete"
    dyeJob.tasks[1] = {recipeId = dyeRecipe, outputItemID = dye, status = "complete", completedExecutions = 4,
        yield = 1, fulfilledFromCarried = 1}
    orders.ReconcileSupply()
    assert(orders.Get(dyeOrder.id).status == "requested", "unrelated carried output is not proof of this recipe's output")
    dyeJob.tasks[1].fulfilledFromCarried = nil
    orders.ReconcileSupply()
    assert(orders.Get(dyeOrder.id).craftReceipt.quantity == 4 and orders.GetCarriedSupplyHolds()[tostring(dye)] == 4
        and not orders.GetCarriedSupplyHolds(dyeOrder.id)[tostring(dye)],
        "verified output is protected for the correct shipment but remains available to that order")
    ship(dyeOrder, source, requester)
    assert(orders.Get(dyeOrder.id).status == "complete" and #orders.GetLinkedSupply(rootJob.id, 2) == 0)
    rootJob.status = "cancelled"
    orders.ReconcileSupply()
    assert(orders.Get(clothOrders[2].id).status == "cancelled"
        and orders.Get(clothOrders[1].id).status == "complete", "clearing the craft stops unsent stock without erasing delivery proof")
    rootJob.status = "queued"
    local clearedRevision = orders.GetRevision()
    assert(orders.Clear(dyeOrder.id))
    assert(orders.CommitJobSupply(rootJob) and orders.GetRevision() == clearedRevision + 1
        and #orders.GetLinkedSupply(rootJob.id, 2) == 0, "clearing the displayed completed record cannot recreate its shipment")
    Flux = nil
end

-- The gated Retail companion has no Flowcraft state, but shares the account DB.
local retailActor = actor("Buyer-TestRealm", {client = "retail", interface = 120105})
actors[retailActor.key] = retailActor
logInAs(retailActor)
FluxLogisticsDB = nil
FluxCraftDB = {schema = 2, preserved = {value = true}}
local standard = {disabled = true, NetworkInventory = inventory}
assert(loadfile("FluxCraft/NetworkOrders.lua"))("FluxLogistics", standard)
assert(#standard.NetworkOrders.GetOpen() == 0 and not FluxLogisticsDB)
assert(standard.NetworkOrders.Create({kind = "item", itemID = 10940, quantity = 2,
    requesterKey = retailActor.key, sourceKey = retailActor.key}))
local retailDraft = assert(standard.NetworkOrders.Create({kind = "craft", itemID = 4305, recipeId = 3839,
    quantity = 2, requesterKey = retailActor.key, sourceKey = retailActor.key}))
local crafted, manual = standard.NetworkOrders.QueueCraft(retailDraft.id)
assert(not crafted and manual == "manual-craft" and standard.NetworkOrders.Get(retailDraft.id).status == "requested")
assert(FluxLogisticsDB.preserved.value and FluxCraftDB.networkOrders == nil)

local savedStore = FluxLogisticsDB.networkOrders
local partition = savedStore.worlds[standard.NetworkOrders.GetScope(retailActor)]
local savedRevision = standard.NetworkOrders.GetRevision()
warbandAvailable = true
for index, location in ipairs({"bags", "bank", "mail", "warband"}) do
    local id = 100 + index
    local retired = {id = id, kind = "item", status = "requested", itemID = 10940, quantity = 20,
        requesterKey = retailActor.key, sourceKey = retailActor.key, sourceLocation = "bags", destinationLocation = location}
    partition.orders[id] = retired
    local created, reason = standard.NetworkOrders.Create(retired)
    assert(not created and reason == "invalid-location", "destination-based order creation is unavailable")
    assert(not standard.NetworkOrders.Get(id) and not standard.NetworkOrders.MarkReady(id)
        and not standard.NetworkOrders.Clear(id) and not standard.NetworkOrders.PrepareTrackedMail(id),
        "old destination-based orders remain inactive")
    assert(partition.orders[id] == retired and retired.status == "requested",
        "reading an unsupported order preserves its saved history")
end
assert(#standard.NetworkOrders.GetOpen() == 2 and #standard.NetworkOrders.List() == 2
    and standard.NetworkOrders.GetRequestedSourceCount(10940, retailActor.key, "bags") == 2
    and standard.NetworkOrders.GetRevision() == savedRevision,
    "old orders cannot appear in the worklist or reserve current stock")
local warbandOrder = assert(standard.NetworkOrders.Create({kind = "item", itemID = 10940, quantity = 2,
    requesterKey = retailActor.key, sourceKey = retailActor.key, sourceLocation = "warband"}))
warbandAvailable = false
assert(not standard.NetworkOrders.Get(warbandOrder.id) and not standard.NetworkOrders.MarkReady(warbandOrder.id),
    "a saved Warband withdrawal requires client support")
warbandAvailable = true
assert(standard.NetworkOrders.Get(warbandOrder.id).localRetrieval,
    "Warband withdrawals can still supply the current character")
FluxLogisticsDB.networkOrders.schema = 2
assert(not standard.NetworkOrders.Create({kind = "item", itemID = 10940, quantity = 3,
    requesterKey = retailActor.key, sourceKey = retailActor.key}) and FluxLogisticsDB.networkOrders.schema == 2,
    "older code preserves an unknown newer order schema")

do
    logInAs(requester)
    local quick, quickNS = loadOrders()
    local warbandSupported, bankCount, bagCount, pickupReads = true, 3, 0, 0
    inventory.HasWarband = function() return warbandSupported end
    inventory.GetLiveLocationCount = function(actorKey, location)
        assert(actorKey == requester.key)
        pickupReads = pickupReads + 1
        return location == "warband" and bankCount or bagCount
    end
    quickNS.Network = {
        Snapshot = function() return {} end,
        CanRequestItem = function(itemID, bound) return itemID ~= 92340 and not bound end,
        GetStockRequestLimit = function(_, _, actorKey, sourceKey, location)
            assert(actorKey == requester.key and sourceKey == (location == "warband" and requester.key or banker.key))
            return location == "warband" and bankCount or location == "bags-bank" and 40 or 3
        end,
    }
    local item = 92341
    local first = assert(quick.AdjustStockRequest(item, banker.key, "bags", 1))
    local second = assert(quick.AdjustStockRequest(item, banker.key, "bags", 1))
    assert(first.id == second.id and second.quantity == 2 and quick.GetRequestedStock(banker.key, "bags")[item] == 2)
    assert(not quick.AdjustStockRequest(item, banker.key, "bags", 2))
    assert(not quick.AdjustStockRequest(92340, banker.key, "bags", 1))
    assert(not quick.AdjustStockRequest(item, banker.key, "bags", 1, false, true))
    local separate = assert(quick.AdjustStockRequest(item, banker.key, "mail", 1))
    assert(quick.AdjustStockRequest(item, banker.key, "bags", 1, true))
    assert(quick.Get(first.id).status == "cancelled" and quick.Get(separate.id).status == "requested")
    local oldBags = assert(quick.AdjustStockRequest(item, banker.key, "bags", 2))
    local oldBank = assert(quick.AdjustStockRequest(item, banker.key, "bank", 3))
    assert(quick.GetRequestedStock(banker.key, "bags-bank")[item] == 5, "existing requests also show in the pooled badge")
    local combined = assert(quick.AdjustStockRequest(item, banker.key, "bags-bank", 35))
    assert(combined.id == oldBags.id and combined.quantity == 40 and combined.sourceLocation == "bags-bank"
        and quick.Get(oldBank.id).status == "cancelled" and quick.GetRequestedStock(banker.key, "bags-bank")[item] == 40
        and quick.GetRequestedSourceCount(item, banker.key, "bags-bank") == 40)
    assert(not quick.AdjustStockRequest(item, banker.key, "bags-bank", 1)
        and not quick.AdjustStockRequest(item, banker.key, "bank", 1), "pooled requests cannot exceed available stock")
    assert(quick.AdjustStockRequest(item, banker.key, "bags-bank", 1, true).quantity == 40
        and quick.Get(separate.id).status == "requested", "clearing pooled stock keeps the separate mail request")
    local pickup = assert(quick.AdjustStockRequest(item, banker.key, "warband", 2))
    assert(pickup.sourceKey == requester.key and pickup.requesterKey == requester.key and not quick.MarkReady(pickup.id))
    local journal = account.networkOrders.worlds[quick.GetScope(requester)].orders
    local rawPairs, scans = pairs, 0
    pairs = function(rows)
        if rows == journal then scans = scans + 1 end
        return rawPairs(rows)
    end
    quick.ReconcileWarbandRequests()
    quick.ReconcileWarbandRequests()
    pairs = rawPairs
    assert(scans == 1, "unchanged pickup requests need only one journal scan")
    local beforeReads = pickupReads
    warbandSupported, bankCount, bagCount = false, 2, 1
    quick.ReconcileWarbandRequests()
    assert(pickupReads == beforeReads, "live warband loss stops pickup reads without a journal change")
    warbandSupported = true
    quick.ReconcileWarbandRequests()
    assert(quick.Get(pickup.id).receivedQuantity == 1 and quick.GetRequestedStock(nil, "warband")[item] == 1)
    bankCount, bagCount = 1, 2
    quick.ReconcileWarbandRequests()
    assert(quick.Get(pickup.id).status == "complete" and not quick.GetRequestedStock(nil, "warband"))
    warbandSupported = false
    assert(not quick.AdjustStockRequest(item, banker.key, "warband", 1))
end

do
    logInAs(requester)
    local localOrders, localNS = loadOrders()
    local counts = {bags = 25, mail = 6}
    local item = 92360
    inventory.GetLiveLocationCount = function(actorKey, location, itemID)
        assert(actorKey == requester.key and itemID == item)
        return counts[location]
    end
    localNS.Network = {
        Snapshot = function() return {} end,
        CanRequestItem = function() return false end,
        GetStockRequestLimit = function(_, itemID, actorKey, sourceKey, location)
            assert(itemID == item and actorKey == requester.key and sourceKey == requester.key)
            return location == "bank" and 7 or counts[location]
        end,
    }
    local bank = assert(localOrders.AdjustStockRequest(item, requester.key, "bank", 3, false, true))
    assert(bank.localRetrieval and bank.status == "requested" and not localOrders.MarkReady(bank.id)
        and not localOrders.MarkSent(bank.id) and not localOrders.GetMailOptions(bank.id),
        "soulbound items can be withdrawn locally and never produce send actions")
    assert(not localOrders.AdjustStockRequest(item, requester.key, "bank", 5))
    assert(not localOrders.Create({kind = "item", itemID = item, quantity = 1,
        requesterKey = requester.key, sourceKey = requester.key, sourceLocation = "bank"}),
        "distinct quantities cannot create parallel local bank requests")
    local more = assert(localOrders.AdjustStockRequest(item, requester.key, "bank", 2))
    assert(more.id == bank.id and more.quantity == 5 and localOrders.GetRequestedStock(requester.key, "bank")[item] == 5)
    local requestedMail = assert(localOrders.AdjustStockRequest(item, requester.key, "mail", 2))
    assert(requestedMail.localRetrieval and requestedMail.id ~= bank.id)
    assert(not localOrders.AdjustStockRequest(item, requester.key, "bags", 1))

    counts.bank, counts.bags = 7, 40
    localOrders.ReconcileStorageRequests("bank")
    assert(not localOrders.Get(bank.id).receivedQuantity, "opening a cached bank only establishes the live baseline")
    counts.bags = 42
    localOrders.ReconcileStorageRequests("bank")
    assert(not localOrders.Get(bank.id).receivedQuantity, "unrelated bag gains do not settle a bank request")
    counts.bank = 5
    localOrders.ReconcileStorageRequests("bank")
    assert(localOrders.Get(bank.id).receivedQuantity == 2 and localOrders.GetRequestedStock(requester.key, "bank")[item] == 3)
    counts.bank, counts.bags = 2, 43
    localOrders.ReconcileStorageRequests("bank")
    assert(localOrders.Get(bank.id).receivedQuantity == 3 and localOrders.GetRequestedStock(requester.key, "bank")[item] == 2)
    counts.bags = 45
    localOrders.ReconcileStorageRequests("bank")
    assert(localOrders.Get(bank.id).status == "complete" and not localOrders.Get(bank.id).senderComplete)

    counts.bags, counts.mail = 51, 0
    localOrders.ReconcileStorageRequests("mail")
    local receivedMail = localOrders.Get(requestedMail.id)
    assert(receivedMail.status == "complete" and receivedMail.receivedQuantity == 2 and not receivedMail.mail,
        "whole attachments are credited only up to the local request")
end

do
    account = {}
    actors[requester.key] = requester
    local transferOrders, transferRuntime = loadOrders()
    local itemID, carried, otherReservations, validated = 4305, 0, 0, false
    local request = {recipientKey = requester.key, jobID = 42, requirementID = 1,
        itemID = itemID, quantity = 4, receiptID = "vendor:1"}
    inventory.GetLiveLocationCount = function(key, location, id)
        assert(key == source.key and location == "bags" and id == itemID)
        return carried
    end
    transferRuntime.Queue = {
        AvailableCount = function(id, count)
            assert(id == itemID)
            local held = transferOrders.GetCarriedSupplyHolds()[tostring(id)] or 0
            return math.max(0, count - otherReservations - held)
        end,
    }
    transferRuntime.Procurement = {ValidateTransfer = function(transfer)
        return validated and transfer.receiptID == request.receiptID
    end}
    logInAs(source)
    assert(not transferOrders.CreateProcurementTransfer(request) and not account.networkOrders,
        "an unverified vendor or auction receipt cannot create an outgoing transfer")
    validated = true
    assert(not transferOrders.CreateProcurementTransfer(request) and not account.networkOrders,
        "an auction purchase does not create outgoing mail before the materials are carried")
    carried, otherReservations = 5, 2
    assert(not transferOrders.CreateProcurementTransfer(request) and not account.networkOrders,
        "stock reserved for the shopper's own queue stays available to its original queue")
    otherReservations = 1
    request.recipientKey = otherFaction.key
    assert(not transferOrders.CreateProcurementTransfer(request) and not account.networkOrders)
    request.recipientKey = requester.key

    local stacks = {}
    for index, count in ipairs({2, 2, 1}) do
        stacks[index] = {itemID = itemID, count = count, guid = "vendor-stack-" .. index,
            variantKey = "item:4305:0", bag = 0, slot = index, transfer = "mailable", locked = false, protected = false}
    end
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        GetNetworkMaterialStacks = function(id) assert(id == itemID); return stacks end,
        Snapshot = function() end,
        PrepareShipment = function() end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    local order = assert(transferOrders.CreateProcurementTransfer(request))
    assert(order.quantity == 2 and order.procurementReceiptQuantity == 4 and order.sourceKey == source.key and order.requesterKey == requester.key
        and order.linkedJobID == 42 and order.linkedRequirementID == 1 and order.nextAction == "gather"
        and order.sourceLocation == "bags" and order.chainRootID == order.id)
    assert(transferOrders.GetCarriedSupplyHolds()[tostring(itemID)] == 4
        and transferOrders.GetCarriedSupplyHolds(order.id)[tostring(itemID)] == 2)
    local parcels = transferOrders.GetLinkedSupply(42, 1, requester.key)
    assert(#transferOrders.GetLinkedSupply(42, 1) == 0
        and #parcels == 2 and parcels[1].pendingSupplyQuantity == 2 and parcels[2].pendingSupplyQuantity == 2
        and parcels[2].procurementReceiptID == order.procurementReceiptID,
        "independent parcels send the purchased stacks without waiting for the crafter to receive each one")

    local revision = transferOrders.GetRevision()
    validated, carried = false, 0
    transferOrders, transferRuntime = loadOrders()
    assert(transferOrders.CreateProcurementTransfer(request).id == order.id
        and transferOrders.GetRevision() == revision, "a replay after reload returns the same purchase transfer")
    request.quantity = 5
    assert(not transferOrders.CreateProcurementTransfer(request))
    request.quantity = 4
    assert(not transferOrders.MarkSent(order.id), "the sender must have tracked mail confirmation")

    carried = 5
    transferRuntime.Queue = {AvailableCount = function(id, count, _, exceptOrderID)
        return count - otherReservations - (transferOrders.GetCarriedSupplyHolds(exceptOrderID)[tostring(id)] or 0)
    end}
    local draft, pickup, generation = nil, nil, 1
    local owner = Flux.Disenchant
    owner.Snapshot = function()
        return {source = "procurement", sourceGeneration = 1, generation = generation, reliable = true, items = stacks}
    end
    owner.PrepareShipment = function(shipment, _, report)
        draft = {shipment = shipment, report = report}
        return true
    end
    owner.ObserveMaterialShipment = function(shipment)
        return {kind = "inbox", confirmed = true, exactEnvelope = true, attachmentCount = 1, daysRemaining = 30,
            reference = shipment.reference, itemID = shipment.itemID, quantity = shipment.quantity,
            variant = shipment.variant, sender = shipment.sender}
    end
    owner.CollectShipment = function(shipment, _, attachment, capture, report)
        pickup = {before = assert(capture(shipment.id, attachment.id)), report = report}
        return true
    end
    mailVisible, sendVisible = true, true
    local shipment = assert(transferOrders.PrepareTrackedMail(order.id)).mail
    assert(draft.report(order.id, {kind = "sent", confirmed = true, reference = shipment.reference,
        attachmentCount = 1, itemID = itemID, quantity = 2, exactDraft = true, recipient = requester.key}))
    assert(transferOrders.GetCarriedSupplyHolds()[tostring(itemID)] == 2,
        "the sent parcel releases its hold without waiting for the other parcel")
    local receivedStack = stacks[1]
    logInAs(requester)
    local root = {id = 42, status = "queued", characterKey = transferRuntime.state.characterKey,
        requirements = {{itemID = itemID, remaining = 4}}}
    transferRuntime.Queue = {
        GetJob = function(jobID) if jobID == 42 then return root end end,
        CreditAcquisition = function(job, index, quantity, physical, external)
            assert(job == root and index == 1 and quantity == 2 and physical == 2 and external
                and transferOrders.IsCollectingProcurement(itemID))
            job.requirements[index].remaining = job.requirements[index].remaining - quantity
        end,
    }
    stacks = {}
    assert(transferOrders.GetLinkedSupply(42, 1)[1].id == order.id)
    local getActor, actorReads = inventory.GetCurrentActor, 0
    inventory.GetCurrentActor = function()
        actorReads = actorReads + 1
        return getActor()
    end
    assert(not transferOrders.IsCollectingProcurement(itemID))
    local idleReads = actorReads
    assert(transferOrders.CollectMail(order.id))
    local beforeChecks = actorReads
    assert(transferOrders.IsCollectingProcurement(itemID) and not transferOrders.IsCollectingProcurement(itemID + 1))
    logInAs(source)
    assert(not transferOrders.IsCollectingProcurement(itemID), "another actor does not own the active collection")
    logInAs(requester)
    assert(actorReads == beforeChecks + 3, "active collection checks use the current actor")
    local evidence = {kind = "collected", confirmed = true, before = pickup.before, reference = shipment.reference,
        itemID = itemID, quantity = 2, sender = source.key, markID = order.id}
    assert(not pickup.report(order.id, evidence) and root.requirements[1].remaining == 4,
        "a callback alone cannot credit unobserved materials")
    stacks, generation = {receivedStack}, generation + 1
    assert(pickup.report(order.id, evidence) and root.requirements[1].remaining == 2)
    local afterReceipt = actorReads
    assert(not transferOrders.IsCollectingProcurement(itemID))
    local settledReads = actorReads - afterReceipt
    inventory.GetCurrentActor = getActor
    assert(transferOrders.Get(order.id).status == "complete"
        and transferOrders.GetLinkedSupply(42, 1)[1].id == parcels[2].id)
    root.status = "cancelled"
    transferOrders.ReconcileSupply()
    assert(#transferOrders.GetLinkedSupply(42, 1) == 0 and transferOrders.Get(order.id).status == "complete"
        and transferOrders.Get(parcels[2].id).status == "cancelled",
        "cancelling the original craft preserves the verified delivery and stops the unsent parcel")
    assert(idleReads == 0 and settledReads == 0, "inactive procurement checks should skip actor reads")
    inventory.GetLiveLocationCount, Flux = nil, nil
end

do
    account = {}
    logInAs(source)
    local batchOrders, batchRuntime = loadOrders()
    local senderBags, recipientBags, stocked, jobs = {}, {}, {}, {}
    local expectedOrders, otherOrder, expectedStack = {}, nil, {}
    local generation = 1
    local previousCap = ATTACHMENTS_MAX_SEND
    ATTACHMENTS_MAX_SEND = 12

    local function carriedRows()
        local slots = current == source and senderBags or recipientBags
        local rows = {}
        for slot = 1, 14 do
            if slots[slot] then rows[#rows + 1] = slots[slot] end
        end
        return rows
    end

    inventory.GetLiveLocationCount = function(key, location, itemID)
        assert(key == current.key and location == "bags")
        local total = 0
        for _, stack in ipairs(carriedRows()) do
            if stack.itemID == itemID then total = total + stack.count end
        end
        return total
    end
    batchRuntime.Queue = {AvailableCount = function(itemID, count, _, exceptOrderID)
        local held = batchOrders.GetCarriedSupplyHolds(exceptOrderID)[tostring(itemID)] or 0
        return math.max(0, count - held)
    end}
    batchRuntime.Procurement = {ValidateTransfer = function(receipt)
        return stocked[receipt.receiptID] == receipt.itemID
    end}

    local draftMail, pickup, sendCalls, credits = nil, nil, 0, 0
    local batchPickup, batchTakes = nil, 0
    local nativeEnvelopes, badInboxCount = {}, false
    local function liveAttachmentCount(reference)
        local count = 0
        for _ in pairs(nativeEnvelopes[reference]) do count = count + 1 end
        return count
    end
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = true,
        Snapshot = function()
            return {source = "batch-test", sourceGeneration = 1, generation = generation, reliable = true, items = carriedRows()}
        end,
        PrepareShipment = function(shipment, items, report, authorize)
            assert(current == source and shipment.kind == "material" and not nativeEnvelopes[shipment.reference]
                and shipment.recipient == requester.key and shipment.recipientName == requester.mailRecipient)
            local members = shipment.attachments or {shipment}
            local firstIndex = draftMail and ATTACHMENTS_MAX_SEND + 1 or 1
            assert(#items == #members and #items == (draftMail and 1 or ATTACHMENTS_MAX_SEND),
                "fill the first envelope up to the native attachment limit and stage overflow separately")
            local attached, envelope = {}, {}
            for index, member in ipairs(members) do
                local order = expectedOrders[firstIndex + index - 1]
                local item = items[index]
                local live = assert(senderBags[item.slot])
                assert(member.id == order.id and member.itemID == order.itemID and member.quantity == order.quantity
                    and member.variant == live.variantKey and member.identity == live.guid
                    and (not shipment.attachments or item.id == order.id)
                    and item.identity == live.guid and live == expectedStack[order.id],
                    "each child keeps a separate validated attachment, including identical stacks for different orders")
                assert(authorize(live, item, attached), "remaining stacks are reauthorized as previous batch members leave the bags")
                envelope[member.id] = live
                senderBags[live.slot] = nil
                attached[live.guid] = true
                generation = generation + 1
            end
            nativeEnvelopes[shipment.reference] = envelope
            draftMail = {shipment = shipment, report = report}
            return true
        end,
        SendPreparedShipment = function(shipment)
            assert(draftMail.shipment.reference == shipment.reference
                and liveAttachmentCount(shipment.reference) == (shipment.attachments and #shipment.attachments or 1))
            sendCalls = sendCalls + 1
            return true
        end,
        ObserveMaterialShipment = function(shipment, sender, returned)
            assert(current == requester and sender == source.mailRecipient and not returned)
            local envelope = assert(nativeEnvelopes[shipment.reference])
            local stack = assert(envelope[shipment.id])
            local remaining = liveAttachmentCount(shipment.reference)
            local members = shipment.attachments or {shipment}
            assert(#members == remaining, "every subsequent read describes only the remaining attachments")
            local seen = {}
            for _, member in ipairs(members) do
                local present = assert(envelope[member.id])
                assert(not seen[member.id] and member.itemID == present.itemID and member.quantity == present.count
                    and member.variant == present.variantKey)
                seen[member.id] = true
            end
            return {kind = "inbox", confirmed = true, exactEnvelope = true, daysRemaining = 30,
                attachmentCount = remaining + (badInboxCount and 1 or 0), reference = shipment.reference,
                itemID = stack.itemID, variant = stack.variantKey, quantity = stack.count, sender = source.key}
        end,
        CollectShipment = function(shipment, sender, mark, capture, report)
            assert(shipment.id == mark.id and sender == source.mailRecipient and nativeEnvelopes[shipment.reference][mark.id]
                and (shipment.attachments and #shipment.attachments or 1) == liveAttachmentCount(shipment.reference))
            pickup = {before = assert(capture(shipment.id, mark.id)), report = report}
            return true
        end,
        CollectMaterialBatch = function(shipment, sender, capture, report)
            if badInboxCount then return false, "mail-allocation-unverified" end
            assert(shipment.id == expectedOrders[1].id and sender == source.mailRecipient
                and #shipment.attachments == 12 and liveAttachmentCount(shipment.reference) == 12)
            batchTakes = batchTakes + 1
            batchPickup = {before = assert(capture(shipment.id)), report = report}
            return true
        end,
    }}

    for slot = 1, 14 do
        local isRepeated = slot == 1 or slot == 3
        senderBags[slot] = {itemID = isRepeated and 6256 or 6200 + slot, count = isRepeated and 2 or slot == 4 and 4 or 1,
            guid = "batch-stack-" .. slot, variantKey = "item:" .. (isRepeated and 6256 or 6200 + slot) .. ":0",
            bag = 0, slot = slot, transfer = "mailable", locked = false, protected = true,
            craftProtected = true, gearProtected = false}
    end
    for slot = 1, 14 do
        local stack = senderBags[slot]
        local recipientKey = slot == 2 and banker.key or requester.key
        local jobID = slot == 3 and 62 or slot == 2 and 63 or 61
        local requirement = slot <= 3 and 1 or slot - 2
        local order
        if slot == 1 or slot == 4 then
            logInAs(requester)
            order = assert(batchOrders.Create({kind = "item", requesterKey = requester.key, sourceKey = source.key,
                itemID = stack.itemID, quantity = stack.count}))
            logInAs(source)
        else
            local receiptID = "purchase:" .. slot
            stocked[receiptID] = stack.itemID
            order = assert(batchOrders.CreateProcurementTransfer({recipientKey = recipientKey, jobID = jobID,
                requirementID = requirement, itemID = stack.itemID, quantity = stack.count, receiptID = receiptID}))
            jobs[jobID] = jobs[jobID] or {id = jobID, status = "queued", characterKey = batchRuntime.state.characterKey, requirements = {}}
            jobs[jobID].requirements[requirement] = {itemID = stack.itemID, remaining = stack.count}
        end
        expectedStack[order.id] = stack
        if slot == 2 then otherOrder = order else expectedOrders[#expectedOrders + 1] = order end
    end

    mailVisible, sendVisible = true, true
    local leadID = expectedOrders[1].id
    local shipment = assert(batchOrders.PrepareTrackedMail(leadID)).mail
    for index = 1, 12 do
        local child = assert(batchOrders.Get(expectedOrders[index].id)).mail
        assert(child.batchID == leadID and child.reference == shipment.reference and child.state == "staged")
    end
    local overflowID = expectedOrders[13].id
    assert(not batchOrders.Get(otherOrder.id).mail and not batchOrders.Get(overflowID).mail,
        "a different recipient and the next envelope never occupy the first draft")
    assert(batchOrders.SendPreparedMail(leadID, shipment.reference) and sendCalls == 1)
    assert(not batchOrders.SendPreparedMail(leadID, shipment.reference) and sendCalls == 1)
    local acknowledgement = {kind = "sent", confirmed = true, reference = shipment.reference, attachmentCount = 11,
        itemID = shipment.itemID, quantity = shipment.quantity, exactDraft = true, recipient = requester.key}
    assert(not draftMail.report(leadID, acknowledgement) and batchOrders.Get(leadID).mail.state == "staged")
    acknowledgement.attachmentCount, acknowledgement.recipient = 12, banker.key
    assert(not draftMail.report(leadID, acknowledgement))
    acknowledgement.recipient = requester.key
    acknowledgement.kind = "send-rejected"
    assert(draftMail.report(leadID, acknowledgement))
    for index = 1, 12 do
        local child = batchOrders.Get(expectedOrders[index].id)
        assert(child.status == "ready" and child.mail.state == "staged" and child.mail.reference == shipment.reference
            and not child.mail.sendRequestedAt and not child.mail.sentAt,
            "all attachments remain staged under the same reference for a manual retry")
    end
    assert(batchOrders.SendPreparedMail(leadID, shipment.reference) and sendCalls == 2)
    acknowledgement.kind = "sent"
    assert(draftMail.report(leadID, acknowledgement) and not draftMail.report(leadID, acknowledgement))
    for index = 1, 12 do assert(batchOrders.Get(expectedOrders[index].id).status == "sent") end

    local overflow = assert(batchOrders.PrepareTrackedMail(overflowID)).mail
    assert(overflow.reference ~= shipment.reference and not overflow.batchID and not batchOrders.Get(otherOrder.id).mail
        and liveAttachmentCount(shipment.reference) == 12 and liveAttachmentCount(overflow.reference) == 1)
    assert(batchOrders.SendPreparedMail(overflowID, overflow.reference) and sendCalls == 3)
    local overflowProof = {kind = "sent", confirmed = true, reference = overflow.reference, attachmentCount = 1,
        itemID = overflow.itemID, quantity = overflow.quantity, exactDraft = true, recipient = requester.key}
    assert(draftMail.report(overflowID, overflowProof) and not draftMail.report(overflowID, overflowProof)
        and not batchOrders.PrepareTrackedMail(overflowID), "the overflow envelope also sends only once")

    do
        local function copy(value)
            if type(value) ~= "table" then return value end
            local result = {}
            for key, entry in pairs(value) do result[key] = copy(entry) end
            return result
        end
        local savedOrders = account.networkOrders
        account.networkOrders = copy(savedOrders)
        local observe = Flux.Disenchant.ObserveMaterialShipment
        Flux.Disenchant.ObserveMaterialShipment = function(nativeShipment, correspondent, returned)
            assert(returned and correspondent == requester.mailRecipient and nativeShipment.reference == shipment.reference)
            return {kind = "returned", confirmed = true, exactEnvelope = true, daysRemaining = 30,
                attachmentCount = #nativeShipment.attachments, reference = nativeShipment.reference,
                itemID = nativeShipment.itemID, variant = nativeShipment.variant, quantity = nativeShipment.quantity,
                sender = requester.key}
        end
        assert(not batchOrders.ResolveNativeMail(shipment.reference, false), "the sender cannot credit a delivery")
        local route = assert(batchOrders.ResolveNativeMail(shipment.reference, true))
        assert(route.batch and route.shipment.state == "returned" and route.correspondent == requester.mailRecipient)
        local before = assert(route.capture(leadID))
        local member = expectedOrders[2]
        assert(not batchOrders.IsCollectingProcurement(member.itemID) and batchTakes == 0,
            "a manual return pickup neither dispatches nor claims procurement on the sender")
        local evidence = {kind = "batch-return-collected", confirmed = true, reference = shipment.reference,
            sender = requester.key, before = before, collectedIDs = {member.id}}
        assert(not route.report(leadID, evidence), "the returned attachment still needs a matching carried gain")
        local envelope = nativeEnvelopes[shipment.reference]
        local stack = envelope[member.id]
        senderBags[stack.slot], envelope[member.id] = stack, nil
        generation = generation + 1
        evidence.kind = "batch-collected"
        assert(not route.report(leadID, evidence), "delivery evidence cannot settle a returned parcel")
        evidence.kind = "batch-return-collected"
        assert(route.report(leadID, evidence) and not route.report(leadID, evidence))
        local recovered, waiting = batchOrders.Get(member.id), batchOrders.Get(leadID)
        assert(recovered.status == "ready" and recovered.mail.state == "return-collected"
            and (recovered.receivedQuantity or 0) == 0 and credits == 0
            and waiting.status == "sent" and waiting.mail.state == "returned",
            "partial return pickup restores only the verified stack and leaves the original request outstanding")
        senderBags[stack.slot], envelope[member.id] = nil, stack
        account.networkOrders, Flux.Disenchant.ObserveMaterialShipment = savedOrders, observe
    end

    logInAs(requester)
    local function reloadRecipientOrders()
        batchOrders, batchRuntime = loadOrders()
        batchRuntime.Queue = {
            GetJob = function(id) return jobs[id] end,
            CreditAcquisition = function(job, index, quantity, physical, external)
                local requirement = job.requirements[index]
                assert(quantity == requirement.remaining and physical >= quantity and external
                    and batchOrders.IsCollectingProcurement(requirement.itemID))
                requirement.remaining = requirement.remaining - quantity
                credits = credits + 1
            end,
        }
    end
    reloadRecipientOrders()
    badInboxCount = true
    assert(not batchOrders.GetVerifiedInboxQuantity(leadID) and not batchOrders.CollectMail(leadID)
        and not batchOrders.CollectMailBatch(leadID, shipment.reference) and batchTakes == 0,
        "a different envelope attachment count cannot authorize collection")
    badInboxCount = false
    local secondID, thirdID = expectedOrders[2].id, expectedOrders[3].id
    local ledger = account.networkOrders.worlds[batchOrders.GetScope(requester)].orders
    ledger[secondID].chainStopped = true
    local collected, reason = batchOrders.CollectMailBatch(leadID, shipment.reference)
    assert(not collected and reason == "mail-batch-unavailable" and batchTakes == 0
        and not batchOrders.ResolveNativeMail(shipment.reference, false)
        and not batchOrders.CollectMail(secondID, shipment.reference),
        "an active order cannot start a bulk collect that includes a canceled attachment")
    ledger[secondID].chainStopped = nil
    assert(batchOrders.CollectMailBatch(leadID, shipment.reference) and batchTakes == 1)
    assert(not batchOrders.CollectMailBatch(secondID, shipment.reference) and not batchOrders.CollectMail(thirdID)
        and batchTakes == 1 and batchOrders.IsCollectingProcurement(expectedOrders[2].itemID)
        and not batchOrders.IsCollectingProcurement(expectedOrders[3].itemID),
        "a native batch holds all attachments while marking only the purchased materials as procurement")
    local batchProof = {kind = "batch-collected", confirmed = true, reference = shipment.reference,
        sender = source.key, before = batchPickup.before, collectedIDs = {leadID, secondID, thirdID}}
    assert(not batchPickup.report(leadID, batchProof) and credits == 0,
        "a native notification with no new carried materials cannot credit the batch")
    local firstEnvelope = nativeEnvelopes[shipment.reference]
    recipientBags[1], firstEnvelope[leadID] = firstEnvelope[leadID], nil
    recipientBags[3], firstEnvelope[thirdID] = firstEnvelope[thirdID], nil
    generation = generation + 1
    assert(not batchPickup.report(leadID, batchProof) and credits == 0,
        "two identical attachments require the aggregate quantity, not just the first identical stack")
    recipientBags[2], firstEnvelope[secondID] = firstEnvelope[secondID], nil
    generation = generation + 1
    batchProof.collectedIDs = {leadID, leadID, thirdID}
    assert(not batchPickup.report(leadID, batchProof) and credits == 0, "duplicate member IDs cannot credit two orders")
    batchProof.collectedIDs = {leadID, secondID, thirdID}
    assert(batchPickup.report(leadID, batchProof) and not batchPickup.report(leadID, batchProof) and credits == 1)
    for index = 1, 3 do assert(batchOrders.Get(expectedOrders[index].id).status == "complete") end
    assert(batchOrders.Get(expectedOrders[4].id).status == "sent" and liveAttachmentCount(shipment.reference) == 9
        and not batchOrders.IsCollectingProcurement(expectedOrders[2].itemID),
        "partial native progress leaves the remaining members pending for another pickup")
    reloadRecipientOrders()
    assert(not batchOrders.CollectMailBatch(overflowID, overflow.reference), "a single attachment retains the legacy path")
    for index = 4, 13 do
        local order = expectedOrders[index]
        local reference = index <= 12 and shipment.reference or overflow.reference
        local envelope = nativeEnvelopes[reference]
        assert(batchOrders.GetVerifiedInboxQuantity(order.id) == order.quantity)
        local report, proof
        if index == 4 or index == 12 then
            local route = assert(batchOrders.ResolveNativeMail(reference, false))
            assert(route.batch and route.shipment.id == order.id and #route.shipment.attachments == 13 - index
                and batchTakes == 1, "a native click observes the remaining manifest after the original lead is settled")
            local before = assert(route.capture(order.id))
            assert(not route.capture(order.id) and not batchOrders.ResolveNativeMail(reference, false))
            report = route.report
            proof = {kind = "batch-collected", confirmed = true, reference = reference,
                sender = source.key, before = before, collectedIDs = {order.id}}
        else
            assert(batchOrders.CollectMail(order.id))
            report = pickup.report
            proof = {kind = "collected", confirmed = true, reference = reference, itemID = order.itemID,
                quantity = order.quantity, sender = source.key, markID = order.id, before = pickup.before}
        end
        assert(not report(order.id, proof) and credits == index - 3,
            "a receipt must observe the matching material gain before crediting that recipe requirement")
        recipientBags[index], envelope[order.id] = envelope[order.id], nil
        generation = generation + 1
        assert(report(order.id, proof) and not report(order.id, proof))
        assert(batchOrders.Get(order.id).status == "complete" and credits == index - 2)
        if index < 13 then assert(batchOrders.Get(expectedOrders[index + 1].id).status == "sent") end
    end
    assert(liveAttachmentCount(shipment.reference) == 0 and liveAttachmentCount(overflow.reference) == 0 and credits == 11
        and jobs[62].requirements[1].remaining == 0 and jobs[63].requirements[1].remaining == 1
        and jobs[61].requirements[12].remaining == 0 and batchTakes == 1,
        "only delivered attachments credit their matching requirements, even across crafting orders")
    ATTACHMENTS_MAX_SEND = previousCap
    inventory.GetLiveLocationCount, Flux = nil, nil
end

do
    logInAs(requester)
    local item, recipeId = 50001, "legacy:fp:197:50001:1:1:50002x1"
    local linkedRecipeId, otherAlias = "legacy:spell:17101", "legacy:fp:197:50001:1:1:50003x1"
    local candidates = {byItem = {[item] = {{recipeId = recipeId, characterKey = source.key}}}}
    local transferable = true
    local function loadCraftOrders()
        local api, namespace = loadOrders()
        assert(loadfile("FluxCraft/NetworkRecipes.lua"))("FluxLogistics", namespace)
        namespace.NetworkRecipes.Snapshot = function() return candidates end
        namespace.Network = {CanRequestItem = function(id, bound, output)
            assert(id == item and bound == nil and output == true)
            return transferable
        end}
        return api, namespace
    end
    local api = loadCraftOrders()
    assert(not api.RequestCraft(item, "unobserved", source.key, 2)
        and not api.RequestCraft(item, recipeId, otherFaction.key, 2)
        and not api.RequestCraft(item, recipeId, source.key, 0))
    transferable = false
    assert(not api.RequestCraft(item, recipeId, source.key, 2), "an alt cannot receive bound output")
    transferable = true
    local request = assert(api.RequestCraft(item, recipeId, source.key, 2))
    assert(request.accountCraft and request.nextAction == "await-source" and not request.sourceQueueID)
    assert(api.RequestCraft(item, recipeId, source.key, 2).id == request.id, "repeated submissions reuse the open request")
    candidates.byItem[item] = {
        {recipeId = linkedRecipeId, characterKey = source.key, recipeAliases = {[recipeId] = true}},
        {recipeId = "legacy:spell:17102", characterKey = requester.key, recipeAliases = {[otherAlias] = true}},
    }
    assert(api.RequestCraft(item, recipeId, source.key, 2).id == request.id
        and api.RequestCraft(item, linkedRecipeId, source.key, 2).id == request.id
        and not api.RequestCraft(item, otherAlias, source.key, 2),
        "only the assigned actor's exact recipe alias can reuse a pending request")
    local separate = assert(api.RequestCraft(item, linkedRecipeId, source.key, 3))
    assert(separate.id ~= request.id and separate.recipeId == linkedRecipeId and api.Cancel(separate.id),
        "a linked recipe's distinct quantity creates its own durable request")
    logInAs(source)
    local namespace
    api, namespace = loadCraftOrders()
    local queue, accepts = nil, 0
    local cooldown = clock + 20
    namespace.Catalog = {Get = function(id)
        if id == recipeId then return {learned = true, outputKind = "item", outputItemID = item,
            characterKey = namespace.state.characterKey, constraints = {cooldownUntil = cooldown}} end
    end}
    namespace.Logistics = {Preview = function(args)
        assert(args.recipeId == recipeId and args.quantity == 2 and args.preferAccountStock and not args.disableNetworkSupply)
        return {status = "sourcing", rootRecipeId = recipeId, rootItemID = item, summary = {requested = 2},
            goal = {intent = "additional"}}
    end}
    namespace.Queue = {
        GetJob = function(id) if queue and queue.id == id then return queue end end,
        GetJobs = function() return queue and {queue} or {} end,
        Accept = function(plan)
            accepts = accepts + 1
            queue = {id = 20 + accepts, goal = plan.goal, status = "queued", rootRecipeId = plan.rootRecipeId,
                rootItemID = plan.rootItemID, characterKey = namespace.state.characterKey, tasks = {}}
            return queue
        end,
    }
    local previousTimer, retry = C_Timer
    C_Timer = {After = function(delay, callback)
        assert(delay > 0 and not retry)
        retry = callback
    end}
    api.ReconcileSupply()
    api.ReconcileSupply()
    assert(accepts == 0 and retry, "a cooling recipe waits for one retry on the assigned crafter")
    clock = cooldown
    retry()
    C_Timer = previousTimer
    assert(api.Get(request.id).sourceQueueID == queue.id and queue.goal.networkOrderID == request.id and accepts == 1
        and queue.rootRecipeId == recipeId and api.Get(request.id).recipeId == recipeId)
    api.ReconcileSupply()
    assert(accepts == 1 and not api.Get(request.id).nextAction and not api.MarkReady(request.id))
    queue.status = "complete"
    queue.tasks = {{recipeId = linkedRecipeId, outputItemID = item, completedExecutions = 2, yield = 1}}
    api.ReconcileSupply()
    assert(api.Get(request.id).status == "requested", "a producer alias does not replace the exact task in a craft receipt")
    queue.tasks[1].recipeId, queue.tasks[1].fulfilledFromCarried = recipeId, 1
    api.ReconcileSupply()
    assert(api.Get(request.id).status == "requested", "ordinary carried stock cannot satisfy an actual crafting request")
    queue.tasks[1].fulfilledFromCarried = nil
    api.ReconcileSupply()
    local ready = assert(api.Get(request.id))
    assert(ready.status == "ready" and ready.craftReceipt.quantity == 2 and not api.MarkSent(request.id)
        and api.GetCarriedSupplyHolds()[tostring(item)] == 2 and not api.GetCarriedSupplyHolds(request.id)[tostring(item)],
        "only verified crafted output becomes available to its tracked shipment")
    transferable = false
    local personal = assert(api.RequestCraft(item, recipeId, source.key, 2))
    assert(personal.sourceQueueID == queue.id and accepts == 2, "a recipe can craft bind-on-pickup output for its owner")
    queue.status = "complete"
    queue.tasks = {{recipeId = recipeId, outputItemID = item, completedExecutions = 2, yield = 1}}
    api.ReconcileSupply()
    assert(api.Get(personal.id).status == "complete" and not api.Get(personal.id).nextAction)

    logInAs(retailActor)
    local manualOrders, manualRuntime = loadCraftOrders()
    manualRuntime.enchantingTarget = "retail"
    candidates.byItem[item] = {{recipeId = recipeId, characterKey = retailActor.key}}
    local carried = 1
    inventory.GetRequestCarriedCount = function(order)
        assert(order.sourceKey == retailActor.key and order.itemID == item)
        return carried
    end
    local native = assert(manualOrders.RequestCraft(item, recipeId, retailActor.key, 2))
    local accepted, fallback = manualOrders.QueueCraft(native.id)
    assert(not accepted and fallback == "manual-craft" and not native.sourceQueueID)
    assert(not manualOrders.MarkReady(native.id) and manualOrders.Get(native.id).status == "requested")
    carried = 2
    assert(manualOrders.MarkReady(native.id).status == "complete", "only explicit native confirmation completes the order")

    local savedNative = assert(manualOrders.RequestCraft(item, recipeId, retailActor.key, 2))
    local fullOrders, fullRuntime = loadCraftOrders()
    fullRuntime.enchantingTarget = "retail"
    local qualityBlocker = "quality requires a qualified variant"
    local exact = {learned = true, outputKind = "item", outputItemID = item, characterKey = fullRuntime.state.characterKey,
        completeness = "partial", nativePreview = {}, blocker = qualityBlocker}
    fullRuntime.L = {catalog = {qualityVariant = qualityBlocker}}
    fullRuntime.Catalog = {Get = function(id) if id == recipeId then return exact end end}
    local planReads, accepts, retailJob = 0, 0
    fullRuntime.Logistics = {Preview = function(args)
        planReads = planReads + 1
        if exact.completeness ~= "complete" then return nil, "blocked" end
        return {status = "ready", rootRecipeId = args.recipeId, rootItemID = item,
            summary = {requested = args.quantity}, goal = {intent = "additional"}}
    end}
    fullRuntime.Queue = {
        GetJob = function(id) if retailJob and retailJob.id == id then return retailJob end end,
        GetJobs = function() return retailJob and {retailJob} or {} end,
        Accept = function(plan)
            accepts = accepts + 1
            retailJob = {id = 41, status = "queued", goal = plan.goal, rootRecipeId = plan.rootRecipeId,
                rootItemID = plan.rootItemID, characterKey = fullRuntime.state.characterKey, tasks = {}}
            return retailJob
        end,
    }
    accepted, fallback = fullOrders.QueueCraft(savedNative.id)
    assert(not accepted and fallback == "manual-craft" and planReads == 0 and accepts == 0,
        "an exact saved Retail quality craft retains its explicit native action with Flowcraft loaded")
    exact.outputItemID = item + 1
    accepted, fallback = fullOrders.QueueCraft(savedNative.id)
    assert(not accepted and fallback == "source-recipe-unavailable" and not fullOrders.MarkReady(savedNative.id),
        "the handoff refuses a stale output item")
    exact.outputItemID = item
    exact.characterKey = "other-wow-guid"
    accepted, fallback = fullOrders.QueueCraft(savedNative.id)
    assert(not accepted and fallback == "source-recipe-unavailable" and not fullOrders.MarkReady(savedNative.id),
        "the handoff refuses another character's recipe")
    exact.characterKey = fullRuntime.state.characterKey
    exact.blocker = "missing recipe data"
    accepted, fallback = fullOrders.QueueCraft(savedNative.id)
    assert(not accepted and fallback == "blocked" and not fullOrders.MarkReady(savedNative.id),
        "a partial item with a different blocker does not use native confirmation")
    exact.blocker = qualityBlocker
    carried = 1
    assert(not fullOrders.MarkReady(savedNative.id), "the native action still requires possession of the requested quantity")
    carried = 2
    assert(fullOrders.MarkReady(savedNative.id).status == "complete" and accepts == 0)

    local recovered = assert(fullOrders.RequestCraft(item, recipeId, retailActor.key, 3))
    retailJob = {id = 40, status = "queued", goal = {networkOrderID = recovered.id}}
    carried = 3
    assert(not fullOrders.MarkReady(recovered.id)
        and fullOrders.QueueCraft(recovered.id).sourceQueueID == retailJob.id,
        "a recovered queue job has priority over the native fallback")
    retailJob = nil
    exact.completeness, exact.nativePreview, exact.blocker = "complete", nil, nil
    local ordinary = assert(fullOrders.RequestCraft(item, recipeId, retailActor.key, 4))
    assert(ordinary.sourceQueueID == 41 and accepts == 1 and not fullOrders.MarkReady(ordinary.id),
        "an ordinary Retail recipe uses Flowcraft and requires its queue receipt")
    inventory.GetRequestCarriedCount = nil
end

local function exactClassicShipment(client, interface, procurement, prepareBeforeMail, manual)
    account = {}
    local crafter = actor("Mariosuper-TestRealm", {client = client, interface = interface, mailRecipient = "Mariosuper"})
    local buyer = actor("Auctionalt-TestRealm", {client = client, interface = interface, mailRecipient = "Auctionalt"})
    local otherCrafter = actor("Othercrafter-TestRealm", {client = client, interface = interface, mailRecipient = "Othercrafter"})
    actors[crafter.key], actors[buyer.key], actors[otherCrafter.key] = crafter, buyer, otherCrafter
    logInAs(buyer)
    local classicOrders, classic = loadOrders()
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", classic)
    local followup = classic.NetworkFollowup
    local function stack(slot, itemID, count)
        return {guid = "stack-" .. slot, itemID = itemID, variantKey = "item:" .. itemID .. ":0",
            count = count, bag = 0, slot = slot, transfer = "mailable", locked = false, protected = false}
    end
    local silversage, essence = 13465, 16203
    local bags = {stack(1, silversage, 20), stack(2, essence, 10)}
    if procurement then bags[6] = stack(6, silversage, 2) end
    local split, draft, report, sends = nil, nil, nil, 0
    local splitCount, generation, credits = 0, 1, 0
    local previousGetTime, splitTime = GetTime, 100
    GetTime = function() return splitTime end
    local bagPreparationReady = false
    local reviewedQuantities = {[silversage] = 4, [essence] = 1}
    local function liveCount(itemID)
        local count = 0
        for _, item in pairs(bags) do
            if item.itemID == itemID then count = count + item.count end
        end
        return count
    end
    classic.InventoryAdapter = {Count = liveCount}
    classic.Procurement = {ValidateTransfer = function(data)
        return data.recipientKey == crafter.key and data.quantity == reviewedQuantities[data.itemID]
    end}
    inventory.GetLiveLocationCount = function(key, location, itemID)
        assert(key == current.key and location == "bags")
        return liveCount(itemID)
    end
    classic.Queue = {AvailableCount = function(itemID, count, _, exceptOrderID)
        local held = classicOrders.GetCarriedSupplyHolds(exceptOrderID)[tostring(itemID)] or 0
        return math.max(0, count - held)
    end}
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = true,
        SupportsNetworkMaterialBagPreparation = prepareBeforeMail,
        CanPrepareNetworkMaterialInBags = function() return bagPreparationReady, "mail-busy" end,
        Snapshot = function()
            local items = {}
            for _, item in pairs(bags) do items[#items + 1] = item end
            return {source = "native-classic", sourceGeneration = 1, generation = generation, reliable = true, items = items}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize, prepareInBags)
            assert((prepareInBags and prepareBeforeMail and not mailVisible and not sendVisible
                or not prepareInBags and mailVisible and sendVisible) and not split and not draft and item == bags[item.slot]
                and quantity == reviewedQuantities[item.itemID] and authorize(item))
            splitCount = splitCount + 1
            split = {item = item, quantity = quantity, destination = item.slot + 2}
            return true
        end,
        PrepareShipment = function(shipment, items, confirm, authorize)
            assert(shipment.storageSubject == nil,
                "ordinary stock and craft-material drafts omit the optional storage subject")
            assert(not draft and not split and current == buyer and shipment.recipientName == "Mariosuper"
                and shipment.senderName == "Auctionalt" and #items == 2 and #shipment.attachments == 2)
            local attached = {}
            for _, item in ipairs(items) do
                local live = assert(bags[item.slot])
                assert(item.quantity == reviewedQuantities[item.itemID] and item.slot > 2 and authorize(live, item, attached),
                    "the envelope contains only the reviewed amount for each craft reagent")
                bags[item.slot], attached[live.guid] = nil, true
            end
            draft, report = shipment, confirm
            return true
        end,
        SendPreparedShipment = function(shipment)
            assert(draft.reference == shipment.reference and shipment.recipientName == "Mariosuper")
            sends = sends + 1
            return true
        end,
        ObserveMaterialShipment = function(shipment, sender)
            assert(current == crafter and sender == "Auctionalt" and shipment.reference == draft.reference)
            return {kind = "inbox", confirmed = true, exactEnvelope = true, attachmentCount = 2,
                reference = shipment.reference, sender = buyer.key, itemID = shipment.itemID,
                variant = shipment.variant, quantity = shipment.quantity}
        end,
        CollectShipment = function() error("the two verified attachments can be collected in one envelope") end,
        CollectMaterialBatch = function(shipment, sender, capture, confirm)
            assert(current == crafter and sender == "Auctionalt" and #shipment.attachments == 2)
            local before = assert(capture(shipment.id))
            for slot, member in ipairs(shipment.attachments) do
                bags[slot] = stack(slot, member.itemID, member.quantity)
            end
            generation = generation + 1
            return confirm(shipment.id, {kind = "batch-collected", confirmed = true, reference = shipment.reference,
                sender = buyer.key, before = before, collectedIDs = {shipment.attachments[1].id, shipment.attachments[2].id}})
        end,
    }}
    local function requestReagent(itemID, requirement)
        return assert(classicOrders.CreateProcurementTransfer({recipientKey = crafter.key, jobID = 34,
            requirementID = requirement, itemID = itemID, quantity = reviewedQuantities[itemID], receiptID = "classic:" .. itemID}))
    end
    local job = {id = 34, status = "queued", characterKey = classic.state.characterKey, build = tostring(classic.state.build),
        requirements = {{itemID = silversage, remaining = 4}, {itemID = essence, remaining = 1}}}
    local unrelated, separateJob
    classic.Queue.GetJob = function(id)
        if id == job.id then return job end
        if separateJob and id == separateJob.id then return separateJob end
    end
    local herbs, enchanting
    if procurement then
        herbs, enchanting = requestReagent(silversage, 1), requestReagent(essence, 2)
    elseif manual then
        logInAs(crafter)
        local function requestMaterial(itemID, requirement)
            return assert(classicOrders.Create({kind = "item", itemID = itemID, quantity = reviewedQuantities[itemID],
                requesterKey = crafter.key, sourceKey = buyer.key, sourceLocation = "bags",
                linkedJobID = job.id, linkedRequirementID = requirement}))
        end
        herbs, enchanting = requestMaterial(silversage, 1), requestMaterial(essence, 2)
        assert(not herbs.chainRootID and not enchanting.chainRootID)
        logInAs(buyer)
    else
        logInAs(crafter)
        local function fromAlt(itemID, quantity)
            return {itemID = itemID, covered = quantity, routes = {
                {kind = "item", itemID = itemID, quantity = quantity, sourceKey = buyer.key, sourceLocation = "bags"},
            }}
        end
        job.networkSupply = {fromAlt(silversage, 4), fromAlt(essence, 1)}
        assert(classicOrders.CommitJobSupply(job))
        herbs = assert(classicOrders.GetLinkedSupply(job.id, 1)[1])
        enchanting = assert(classicOrders.GetLinkedSupply(job.id, 2)[1])
        assert(herbs.chainRootID == herbs.id and not herbs.procurementReceiptID
            and enchanting.chainRootID == enchanting.id and not enchanting.procurementReceiptID)
        local unrelatedItem = 13463
        bags[5] = stack(5, unrelatedItem, 1)
        logInAs(otherCrafter)
        separateJob = {id = 35, status = "queued", characterKey = classic.state.characterKey,
            requirements = {{itemID = unrelatedItem, remaining = 1}}, networkSupply = {fromAlt(unrelatedItem, 1)}}
        assert(classicOrders.CommitJobSupply(separateJob))
        unrelated = assert(classicOrders.GetLinkedSupply(separateJob.id, 1)[1])
        logInAs(buyer)
    end
    local function finishSplit(itemID)
        assert(split and split.item.itemID == itemID)
        local item, quantity = split.item, split.quantity
        item.count = item.count - quantity
        bags[split.destination] = stack(split.destination, itemID, quantity)
        split, generation = nil, generation + 1
    end

    mailVisible, sendVisible = false, false
    if prepareBeforeMail then
        local blocked, problem, blockedID = classicOrders.PrepareMaterialInBags()
        assert(not blocked and problem == "mail-busy" and blockedID == herbs.id and splitCount == 0)
        bagPreparationReady = true
        local issued, _, id = classicOrders.PrepareMaterialInBags()
        assert(issued and id == herbs.id and splitCount == 1 and not draft and sends == 0)
        local retry, reason, waitingID = classicOrders.PrepareMaterialInBags()
        assert(not retry and reason == "mail-split-waiting" and waitingID == herbs.id and splitCount == 1,
            "bag preparation must wait for the exact first stack before issuing another split")
        finishSplit(silversage)
        assert(classicOrders.PrepareMaterialInBags() and splitCount == 2 and not draft and sends == 0)
        assert(not classicOrders.Get(herbs.id).mail and not classicOrders.Get(enchanting.id).mail and not sendVisible,
            "splitting while away from a mailbox must never create a draft or shipment record")
        mailVisible = true
    else
        assert(not classicOrders.PrepareMaterialInBags() and splitCount == 0,
            "an older FluxUI owner must never be called while the mailbox is closed")
        mailVisible = true
        local selected = assert(followup.GetAction())
        assert(selected.phase == "prepare-mail" and selected.orderID == herbs.id and not selected.identity and selected.quantity == 4,
            "the pending button can start a split even when only larger bag stacks exist")
        assert(followup.Click(selected) and splitCount == 1 and not draft and sends == 0)
        assert(not followup.AutoStageAtMailbox() and splitCount == 1,
            "an inbox event cannot repeat a split while the native bag update is pending")
        finishSplit(silversage)
        assert(not followup.Click(selected), "the pre-split pending action cannot attach a newly created stack blindly")
        followup.AutoStageAtMailbox()
        assert(splitCount == 2 and not draft and sends == 0, "split the second reagent before preparing the envelope")
    end
    assert(not followup.AutoStageAtMailbox() and splitCount == 2 and not draft and sends == 0
        and not classicOrders.Get(herbs.id).mail,
        "another mailbox update waits for the second split before creating the envelope")
    finishSplit(essence)
    assert(followup.AutoStageAtMailbox() and draft and sends == 1 and bags[1].count == 16 and bags[2].count == 9)
    if procurement then assert(bags[6].count == 2, "a smaller partial stack cannot replace the exact split") end
    assert(not followup.AutoStageAtMailbox() and sends == 1
        and classicOrders.Get(herbs.id).status == "ready" and classicOrders.Get(enchanting.id).status == "ready",
        "a repeated mailbox event does not resend a draft before confirmation")
    assert(report(draft.id, {kind = "sent", confirmed = true, reference = draft.reference, attachmentCount = 2,
        itemID = draft.itemID, quantity = draft.quantity, exactDraft = true, recipient = crafter.key}))
    assert(classicOrders.Get(herbs.id).status == "sent" and classicOrders.Get(enchanting.id).status == "sent")
    if unrelated then
        assert(not classicOrders.Get(unrelated.id).mail and bags[5].count == 1,
            "a different recipient's material stays out of the verified batch")
    end

    logInAs(crafter)
    bags = {}
    classic.Queue.CreditAcquisition = function(target, requirement, amount, physical, external)
        assert(target == job and reviewedQuantities[job.requirements[requirement].itemID] == amount and physical == amount and external)
        job.requirements[requirement].remaining = job.requirements[requirement].remaining - amount
        credits = credits + 1
    end
    assert(classicOrders.CollectMailBatch(draft.id, draft.reference) and liveCount(silversage) == 4 and liveCount(essence) == 1
        and classicOrders.Get(herbs.id).status == "complete" and classicOrders.Get(enchanting.id).status == "complete",
        "verified delivery completes both linked materials with the exact bag gains")
    assert(#classicOrders.GetLinkedSupply(job.id, 1) == 0 and #classicOrders.GetLinkedSupply(job.id, 2) == 0)
    classicOrders.CollectMailBatch(draft.id, draft.reference)
    assert(credits == 2 and job.requirements[1].remaining == 0 and job.requirements[2].remaining == 0,
        "known deliveries credit verified quantities to the exact linked requirements once")
    inventory.GetLiveLocationCount, GetTime, Flux = nil, previousGetTime, nil
end

for client, clientInterface in pairs({era = 11509, anniversary = 20506}) do
    exactClassicShipment(client, clientInterface, true)
    exactClassicShipment(client, clientInterface, false)
    exactClassicShipment(client, clientInterface, true, true)
    exactClassicShipment(client, clientInterface, false, true)
    exactClassicShipment(client, clientInterface, false, false, true)
end

do
    account = {}
    local crafter = actor("Mariosuper-TestRealm", {client = "era", interface = 11509, mailRecipient = "Mariosuper"})
    local sender = actor("Drflux-TestRealm", {client = "era", interface = 11509, mailRecipient = "Drflux"})
    actors[crafter.key], actors[sender.key] = crafter, sender
    logInAs(crafter)
    local eraOrders, era = loadOrders()
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", era)
    local followup = era.NetworkFollowup
    local itemID, jobID = 13465, 36
    local job = {id = jobID, status = "queued", characterKey = era.state.characterKey,
        requirements = {{itemID = itemID, remaining = 4}}, networkSupply = {{itemID = itemID, covered = 4,
            routes = {{kind = "item", itemID = itemID, quantity = 4, sourceKey = sender.key, sourceLocation = "bags"}}}}}
    era.Queue = {GetJob = function(id) if id == jobID then return job end end,
        AvailableCount = function(_, count) return count end}
    assert(eraOrders.CommitJobSupply(job))
    local orderID = assert(eraOrders.GetLinkedSupply(jobID, 1)[1]).id
    local order = account.networkOrders.worlds[eraOrders.GetScope(crafter)].orders[orderID]
    order.status, order.receivedQuantity, order.mailSequence = "ready", 1, 1
    order.mail = {state = "collected", reference = "FL-NET-" .. orderID .. "-1", quantity = 1}
    job.requirements[1].remaining = 3
    logInAs(sender)

    local function stack(slot, guid, count, locked)
        return {guid = guid, itemID = itemID, variantKey = "item:13465:0", count = count,
            bag = 0, slot = slot, transfer = "mailable", locked = locked, protected = false}
    end
    local donor = stack(1, "original-four", 4, false)
    local bags, splits, sends, prepared = {donor}, 0, 0, {}
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        Snapshot = function()
            return {source = "native-classic", sourceGeneration = 1, generation = 1, reliable = true, items = bags}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize)
            assert(item == donor and donor.count == 4 and quantity == 3 and authorize(item))
            splits = splits + 1
            donor.count = 1
            return true, nil, {bag = 0, slot = 2, itemID = itemID, variantKey = donor.variantKey,
                quantity = quantity, sourceBag = 0, sourceSlot = 1, sourceIdentity = donor.guid, sourceCount = 4}
        end,
        PrepareShipment = function(shipment, items)
            prepared[#prepared + 1] = {shipment = shipment, item = items[1]}
            return true
        end,
        SendPreparedShipment = function()
            sends = sends + 1
            return true
        end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    local previousGetTime, splitTime = GetTime, 100
    GetTime = function() return splitTime end
    mailVisible, sendVisible = true, true
    assert(followup.AutoStageAtMailbox() and splits == 1 and donor.count == 1)

    local function assertWaitingForThree()
        local options = eraOrders.GetMailOptions(orderID)
        local action = followup.GetAction()
        assert(not (options and options[1]) and (not action or action.quantity == 3),
            "the temporarily unlocked one-unit donor remainder is not a packing option")
        assert(not eraOrders.PrepareTrackedMail(orderID, donor.guid)
            and not followup.AutoStageAtMailbox() and splits == 1 and #prepared == 0 and sends == 0,
            "early manual or automatic staging cannot send a one-unit remainder")
    end
    assertWaitingForThree()
    splitTime = 103
    assertWaitingForThree()
    bags[2] = stack(2, "split-three", 3, true)
    assertWaitingForThree()
    bags[2].locked = false
    assert(not eraOrders.PrepareTrackedMail(orderID, donor.guid) and #prepared == 0,
        "the exact stack becoming ready does not authorize an old donor-slot selection")
    assert(followup.AutoStageAtMailbox() and #prepared == 1 and sends == 1 and donor.count == 1
        and prepared[1].shipment.quantity == 3 and prepared[1].item.identity == "split-three"
        and prepared[1].shipment.recipientName == "Mariosuper")
    assert(not followup.AutoStageAtMailbox() and sends == 1, "later mailbox events cannot resend the three-unit draft")
    GetTime, Flux = previousGetTime, nil
end

do
    account = {}
    local sourceRecipient = source.mailRecipient
    source.mailRecipient = "Tailor"
    logInAs(requester)
    local packOrders, pack = loadOrders()
    local itemID, leadItemID, jobID = 13465, 13463, 37
    local job = {id = jobID, status = "queued", characterKey = pack.state.characterKey,
        requirements = {{itemID = itemID, remaining = 5}}, networkSupply = {{itemID = itemID, covered = 5,
            routes = {{kind = "item", itemID = itemID, quantity = 5, sourceKey = source.key, sourceLocation = "bags"}}}}}
    pack.Queue = {GetJob = function(id) if id == jobID then return job end end,
        AvailableCount = function(id, count, _, except)
            return count - (packOrders.GetCarriedSupplyHolds(except)[tostring(id)] or 0)
        end}
    assert(packOrders.CommitJobSupply(job))
    local orderID = assert(packOrders.GetLinkedSupply(jobID, 1)[1]).id
    logInAs(source)

    local function stack(slot, count, locked)
        return {guid = "parcel-" .. slot, itemID = itemID, variantKey = "item:13465:0", count = count,
            bag = 0, slot = slot, transfer = "mailable", locked = locked, protected = false}
    end
    local bags, splits, draft = {stack(1, 3, false), stack(2, 3, false)}, 0
    local previousGetTime, splitTime = GetTime, 100
    GetTime = function() return splitTime end
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBagPreparation = true,
        SupportsNetworkMaterialBatches = true,
        Snapshot = function()
            return {source = "native", sourceGeneration = 1, generation = 1, reliable = true, items = bags}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize, prepareInBags)
            assert(prepareInBags and not mailVisible and not sendVisible and quantity == 2
                and item.guid == bags[2].guid and authorize(bags[2]))
            splits = splits + 1
            bags[2].count = 1
            return true
        end,
        PrepareShipment = function(shipment, items, _, authorize)
            assert(mailVisible and sendVisible and #items == 3 and #shipment.attachments == 3
                and shipment.senderName == "Tailor" and shipment.recipientName == "Buyer Surname")
            assert(items[1].itemID == leadItemID and items[1].quantity == 1 and items[2].quantity == 3
                and items[3].quantity == 2 and items[3].identity == "parcel-3")
            for _, item in ipairs(items) do assert(authorize(bags[item.slot], item, {})) end
            draft = shipment
            return true
        end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    mailVisible, sendVisible = false, false
    assert(packOrders.PrepareMaterialInBags() and splits == 1 and not draft and not packOrders.Get(orderID).mail
        and #packOrders.GetOpen() == 1, "closed mailbox preparation splits only the two-unit tail without changing the order")
    mailVisible = true
    local function assertWaitingForTail()
        local _, reason = packOrders.PrepareTrackedMail(orderID)
        assert(reason == "mail-split-waiting" and not draft and #packOrders.GetOpen() == 1,
            "a partial shipment cannot be staged while the split stack is still unavailable")
    end
    assertWaitingForTail()
    mailVisible, sendVisible = false, false
    bags[2].count, splitTime = 3, 104
    assert(packOrders.PrepareMaterialInBags() and splits == 2,
        "a player can recombine the stack and begin a fresh preparation from its observed contents")
    mailVisible = true
    bags[3] = stack(3, 2, true)
    assertWaitingForTail()
    bags[3].locked = false
    logInAs(requester)
    local lead = assert(packOrders.Create({kind = "item", itemID = leadItemID, quantity = 1,
        requesterKey = requester.key, sourceKey = source.key}))
    logInAs(source)
    bags[4] = stack(4, 1, false)
    bags[4].itemID, bags[4].variantKey = leadItemID, "item:" .. leadItemID .. ":0"
    assert(packOrders.PrepareTrackedMail(lead.id) and draft and splits == 2 and bags[2].count == 1
        and packOrders.Get(orderID).mail.reference == draft.reference,
        "the lead's exact stack and the linked sibling's two separate stacks fit one envelope")
    source.mailRecipient, GetTime, Flux = sourceRecipient, previousGetTime, nil
end

do
    account = {}
    local oldBankerRecipient = banker.mailRecipient
    banker.mailRecipient = "Banker"
    logInAs(requester)
    local itemOrders, runtime = loadOrders()
    local itemID, splits = 13465, 0
    runtime.Queue = {AvailableCount = function(_, count) return count end}
    local function request(quantity)
        return assert(itemOrders.Create({kind = "item", itemID = itemID, quantity = quantity,
            sourceKey = source.key, requesterKey = current.key}))
    end
    local first = request(3)
    logInAs(banker)
    assert(request(2).id ~= first.id)
    logInAs(source)

    local function stack(slot, count)
        return {guid = "request-" .. slot, itemID = itemID, variantKey = "item:13465:0", count = count,
            bag = 0, slot = slot, transfer = "mailable", locked = false, protected = false}
    end
    local bags = {stack(1, 7)}
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBagPreparation = true,
        Snapshot = function()
            return {source = "native", sourceGeneration = 1, generation = 1, reliable = true, items = bags}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize, prepareInBags)
            assert(prepareInBags and quantity == 3 and authorize(item))
            bags[1].count, bags[2], splits = 4, stack(2, 3), splits + 1
            return true
        end,
        PrepareShipment = function() error("the closed mailbox cannot attach items") end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    mailVisible, sendVisible = false, false
    assert(itemOrders.PrepareMaterialInBags() and splits == 1, "ordinary requests also prepare an exact carried stack")
    assert(not itemOrders.PrepareMaterialInBags() and splits == 1 and bags[2].count == 3,
        "a later order may not split the first order's ready stack before the mailbox opens")
    banker.mailRecipient, Flux = oldBankerRecipient, nil
end

do
    account = {}
    logInAs(source)
    local prepOrders, prepRuntime = loadOrders()
    prepRuntime.state.build = 16001
    prepRuntime.Queue = {AvailableCount = function(_, count) return count end}
    prepRuntime.disabled = true
    assert(loadfile("FluxCraft/Procurement.lua"))("FluxLogistics", prepRuntime)
    prepRuntime.disabled = nil

    local world = prepOrders.GetScope(source)
    local ledger, procurement = {}, {}
    for id = 1, 3000 do
        ledger[id] = {id = id, kind = "item", status = id <= 2500 and "complete" or "requested",
            sourceKey = id <= 2500 and source.key or banker.key, requesterKey = requester.key,
            sourceLocation = "bags", itemID = 13463, quantity = 1}
    end
    for id = 1, 600 do procurement[id] = {active = false} end
    account.networkOrders = {schema = 1, serial = 3000, worlds = {[world] = {orders = ledger, revision = 1}}}
    account.craftProcurement = {rows = procurement}

    local snapshots, splits, bagCount = 0, 0, 7
    local itemID = 13465
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBagPreparation = true,
        Snapshot = function()
            snapshots = snapshots + 1
            return {source = "native", sourceGeneration = 1, generation = 1, reliable = true, items = {
                {guid = "bag-donor", itemID = itemID, variantKey = "item:13465:0", count = bagCount,
                    bag = 0, slot = 1, transfer = "mailable", locked = false, protected = false},
            }}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize, prepareInBags)
            assert(prepareInBags and quantity == 3 and authorize(item))
            splits = splits + 1
            return true
        end,
        PrepareShipment = function() error("preparation cannot attach a stack") end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    mailVisible, sendVisible = false, false
    local originalPairs, orderVisits, procurementVisits = pairs, 0, 0
    local function countedPairs(values)
        if values ~= ledger and values ~= procurement then return originalPairs(values) end
        local function countVisit(rows, previous)
            local key, value = next(rows, previous)
            if key ~= nil then
                if rows == ledger then orderVisits = orderVisits + 1 else procurementVisits = procurementVisits + 1 end
            end
            return key, value
        end
        return countVisit, values, nil
    end
    pairs = countedPairs
    for _ = 1, 12 do assert(not prepOrders.PrepareMaterialInBags()) end
    pairs = originalPairs
    assert(orderVisits == 3000 and procurementVisits == 0 and snapshots == 0,
        "an inactive order history is indexed once and does not read procurement or the bags")

    local function request()
        logInAs(requester)
        local entry = assert(prepOrders.Create({kind = "item", itemID = itemID, quantity = 3,
            sourceKey = source.key, requesterKey = requester.key}))
        logInAs(source)
        return entry
    end
    local first = request()
    actors[requester.key] = nil
    assert(not prepOrders.PrepareMaterialInBags() and snapshots == 0, "an unknown recipient cannot authorize bag preparation")
    actors[requester.key] = requester
    assert(prepOrders.Cancel(first.id).status == "cancelled")
    assert(not prepOrders.PrepareMaterialInBags() and snapshots == 0, "a cancellation invalidates the preparation index")

    local nextOrder = request()
    local recorded = ledger[nextOrder.id]
    recorded.chainRootID, recorded.accountCraft, recorded.kind, recorded.status = nextOrder.id, true, "craft", "ready"
    recorded.readyAt, recorded.recipeId, recorded.sourceQueueID = clock, 3839, 17
    recorded.craftReceipt = {itemID = itemID, recipeId = 3839, sourceQueueID = 17, quantity = 3}
    local vendor = {active = true, world = world, build = "16001", kind = "vendor", craftOrderID = nextOrder.id,
        owner = source.key, itemID = itemID, remaining = 1, requirement = {}, receipts = {}}
    procurement[601] = vendor
    assert(not prepOrders.PrepareMaterialInBags() and snapshots == 0, "a live vendor hold delays the linked bag split")
    orderVisits, procurementVisits = 0, 0
    pairs = countedPairs
    local held = not prepOrders.PrepareMaterialInBags()
    pairs = originalPairs
    assert(held and orderVisits == 0 and procurementVisits == 601 and snapshots == 0,
        "an active vendor hold skips the grouped craft journal scan and bag reads")
    local revision = prepOrders.GetRevision()
    vendor.active = false
    actors[requester.key] = nil
    assert(not prepOrders.PrepareMaterialInBags() and snapshots == 0)
    actors[requester.key] = requester
    local issued, _, id = prepOrders.PrepareMaterialInBags()
    assert(issued and id == nextOrder.id and splits == 1 and prepOrders.GetRevision() == revision,
        "current recipient and vendor evidence can unblock the same indexed order and authorize its exact split")
    Flux = nil
end

do
    account = {}
    logInAs(requester)
    local supplyOrders, supplyRuntime = loadOrders()
    local job = {id = 87, status = "queued", characterKey = supplyRuntime.state.characterKey,
        requirements = {}, networkSupply = {}}
    for index, itemID in ipairs({13465, 13463, 13467}) do
        job.requirements[index] = {itemID = itemID, quantity = 30, remaining = 30}
        job.networkSupply[index] = {itemID = itemID, covered = 30, routes = {{kind = "item", itemID = itemID,
            quantity = 30, sourceKey = source.key, sourceLocation = "bags"}}}
    end
    supplyRuntime.Queue = {GetJob = function(id) if id == job.id then return job end end,
        AcquisitionRemaining = function(_, requirement) return requirement.remaining - (requirement.releasedCraftQuantity or 0) end}
    assert(supplyOrders.CommitJobSupply(job))
    local unsent = supplyOrders.GetLinkedSupply(job.id, 1)[1]
    local sent = supplyOrders.GetLinkedSupply(job.id, 2)[1]
    local uncertain = supplyOrders.GetLinkedSupply(job.id, 3)[1]
    local ledger = account.networkOrders.worlds[supplyOrders.GetScope(requester)].orders
    local shipment = {state = "in-transit", sentAt = clock, quantity = 30}
    ledger[sent.id].status, ledger[sent.id].mail = "sent", shipment
    ledger[uncertain.id].status = "ready"
    ledger[uncertain.id].mail = {state = "uncertain", sendRequestedAt = clock, quantity = 30}
    assert(supplyOrders.GetRequestedSourceCount(uncertain.itemID, source.key, "bags") == 30)
    for _, requirement in ipairs(job.requirements) do requirement.releasedCraftQuantity = 30 end
    supplyOrders.ReconcileSupply()
    assert(ledger[unsent.id].status == "cancelled" and #supplyOrders.GetLinkedSupply(job.id, 1) == 0,
        "the alt's unsent material is released once the planner no longer needs it")
    assert(ledger[sent.id].status == "sent" and ledger[sent.id].mail == shipment
        and supplyOrders.GetLinkedSupply(job.id, 2)[1].pendingSupplyQuantity == 30,
        "the sent envelope remains trackable at its original quantity")
    local stopped = supplyOrders.Get(uncertain.id)
    local stock = supplyOrders.GetRequestedStock(source.key, "bags") or {}
    assert(stopped.chainStopped and stopped.mail.state == "uncertain" and not stopped.nextActorKey
        and not stopped.nextAction and not stock[uncertain.itemID]
        and supplyOrders.GetRequestedSourceCount(uncertain.itemID, source.key, "bags") == 0,
        "an uncertain send retains evidence without keeping a request badge or reserving the source stock")
end

do
    logInAs(source)
    local groupedOrders, groupedRuntime = loadOrders()
    local journal = {}
    groupedRuntime.state.db = {networkOrders = {schema = 1, worlds = {
        [groupedOrders.GetScope(source)] = {orders = journal, revision = 2},
    }}}
    local function entry(id, itemID, status, fields)
        local order = {id = id, itemID = itemID, status = status, kind = "craft", accountCraft = true,
            recipeId = 3839, sourceKey = source.key, requesterKey = requester.key,
            sourceLocation = "bags", quantity = 3, createdAt = 100}
        for key, value in pairs(fields or {}) do order[key] = value end
        journal[id] = order
        return order
    end
    entry(1, 4305, "ready", {readyAt = 200})
    entry(2, 4305, "requested", {createdAt = 200})
    entry(3, 4305, "requested", {accountCraft = false, kind = "item", deliveryFor = 1})
    entry(4, 4306, "ready", {readyAt = 199})
    entry(5, 4306, "requested", {createdAt = 200})
    entry(6, 4307, "ready", {readyAt = 200})
    entry(7, 4307, "requested", {sourceKey = banker.key})
    entry(8, 4307, "requested", {recipeId = "3839"})
    entry(9, 4307, "requested", {chainStopped = true})
    entry(10, 4307, "requested", {cooldownDeferred = true})
    entry(11, 4307, "complete")
    entry(12, "4305", "ready", {readyAt = 200})
    entry(13, 4305, "ready", {readyAt = 200, requesterKey = source.key})
    entry(14, 4305, "ready")
    entry(15, 4308, "ready", {readyAt = 200})
    local legacy = entry(16, 4308, "requested")
    legacy.createdAt = nil

    local function check(list, waits)
        local rows = list()
        assert(#rows >= 15)
        for _, row in ipairs(rows) do
            local direct = assert(groupedOrders.Get(row.id))
            assert(row.waitingForGroupedCraft == (waits[row.id] or nil)
                and row.waitingForGroupedCraft == direct.waitingForGroupedCraft)
            assert(row.nextActorKey == direct.nextActorKey and row.nextAction == direct.nextAction)
        end
    end
    local waits = {[1] = true, [3] = true, [15] = true}
    check(groupedOrders.GetOpen, waits)
    check(groupedOrders.List, waits)
    assert(groupedOrders.Cancel(2))
    check(groupedOrders.List, {[15] = true})
    assert(groupedOrders.Get(1).nextAction == "deliver" and groupedOrders.Get(3).nextAction == "gather")
end

do
    logInAs(requester)
    local projected, runtime = loadOrders()
    local world = projected.GetScope(requester)
    local journal = {}
    runtime.state.db = {networkOrders = {schema = 1, worlds = {[world] = {orders = journal, revision = 1}}}}
    assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", runtime)
    local followup = runtime.NetworkFollowup
    local function add(id, status, receiver, sentAt)
        local order = {id = id, kind = "item", status = status, itemID = 4306, quantity = id,
            requesterKey = receiver, sourceKey = source.key, sourceLocation = "bags"}
        if sentAt then
            order.mail = {state = "in-transit", recipient = receiver, sentAt = sentAt,
                reference = "FL-NET-" .. id, itemID = order.itemID, quantity = id}
        end
        journal[id] = order
        return order
    end
    add(5, "sent", requester.key, 100)
    add(2, "sent", requester.key, 100)
    add(3, "requested", requester.key)
    add(4, "sent", source.key, 100)
    add(1, "complete", requester.key, 100)
    add(6, "sent", requester.key, 100).destinationLocation = "bank"
    add(7, "sent", requester.key, 100).mail.returnedAt = 101
    add(8, "sent", requester.key, 100).mail.recipient = source.key
    add(9, "sent", requester.key, 100).kind = "purchase"
    assert(#projected.GetOpen() == 6, "the ordinary open order projection retains its existing scope")
    local sent = projected.GetOpen(requester.key)
    assert(#sent == 4 and sent[1].id == 2 and sent[2].id == 5 and sent[3].id == 7 and sent[4].id == 8,
        "sent recipient projection admits only the requested recipient in journal order")
    sent[1].mail.quantity = 1000
    assert(journal[2].mail.quantity == 2, "the scoped projection still detaches mail from the saved journal")
    local frame = MailFrame
    local open, checked = false, {}
    MailFrame = {IsShown = function() return open end}
    projected.GetVerifiedInboxQuantity = function(id)
        checked[#checked + 1] = id
        return id == 2 and 2 or nil
    end
    assert(followup.GetIncoming()[4306] == 7 and #checked == 0)
    assert(followup.GetIncoming(source.key)[4306] == 4 and #checked == 0)
    open = true
    assert(followup.GetIncoming()[4306] == 5 and #checked == 2 and checked[1] == 2 and checked[2] == 5,
        "the scoped projection preserves sorted physical checks and exact observed quantities")
    open = false
    assert(followup.GetIncoming()[4306] == 5 and #checked == 2,
        "a closed mailbox retains the exact earlier observation")
    journal[2].status, journal[5].status = "complete", "complete"
    assert(not next(followup.GetIncoming()), "completed shipments no longer count as incoming")
    MailFrame = frame
end

do
    local actorReads, handlers = 0, {}
    local counts = {bank = 12, bags = 2}
    local inventory = {
        GetCurrentActor = function() actorReads = actorReads + 1; return requester end,
        GetActor = function() return requester end,
        GetLiveLocationCount = function(key, location, itemID)
            assert(key == requester.key and itemID == 17)
            return counts[location]
        end,
    }
    logInAs(requester)
    local fixture = {state = {ready = true, db = {}, characterKey = "fixture-character"},
        NetworkInventory = inventory, Queue = {GetJob = function() end}}
    function fixture:On(event, listener)
        handlers[event] = handlers[event] or {}
        handlers[event][#handlers[event] + 1] = listener
    end
    function fixture:Emit(event, ...)
        for _, fn in ipairs(handlers[event]) do fn(self, ...) end
    end
    assert(loadfile("FluxCraft/NetworkOrders.lua"))("FluxLogistics", fixture)
    local orders = fixture.NetworkOrders
    fixture:Emit("READY")
    fixture:Emit("INVENTORY_CHANGED")
    fixture:Emit("QUEUE_CHANGED")
    fixture:Emit("CATALOG_CHANGED")
    local emptyReads = actorReads
    assert(not fixture.state.db.networkOrders)

    local pickup = {id = 1, kind = "item", status = "requested", itemID = 17, quantity = 4,
        requesterKey = requester.key, sourceKey = requester.key, sourceLocation = "bank"}
    local world = assert(orders.GetScope(requester))
    local journal = {schema = 1, worlds = {[world] = {revision = 0, orders = {pickup}}}}
    fixture.state.db.networkOrders = journal
    fixture:Emit("INVENTORY_CHANGED")
    assert(pickup.status == "requested" and not pickup.receivedQuantity)
    counts.bank, counts.bags = 8, 6
    fixture:Emit("INVENTORY_CHANGED")
    assert(pickup.status == "complete" and pickup.receivedQuantity == 4 and orders.GetRevision() == 1,
        "an order first saved after idle still observes and settles its exact pickup")

    local virtual = 0
    fixture.state.db = setmetatable({}, {__index = function(_, key)
        if key == "networkOrders" then virtual = virtual + 1; return journal end
    end})
    local priorReads = actorReads
    fixture:Emit("INVENTORY_CHANGED")
    assert(virtual > 0 and actorReads == priorReads + 1, "dynamic saved roots retain normal provider and storage reads")
    assert(emptyReads == 0, "missing order journals should skip idle actor construction")
end

do
    local itemID, orderID, variant = 8827, 89, "item:8827"
    local function scenario(previouslySent, originalSource, previouslyCollected)
        account = {}
        logInAs(source)
        mailVisible, sendVisible = true, true
        local api, fc = loadOrders()
        fc.Queue = {GetJob = function() end, AvailableCount = function(_, count) return count end}
        local world = assert(api.GetScope(source))
        local order = {id = orderID, kind = "item", status = "requested", quantity = 71, itemID = itemID,
            sourceKey = source.key, requesterKey = requester.key, sourceLocation = originalSource or "mail"}
        local ledger = {[orderID] = order}
        account.networkOrders = {schema = 1, serial = orderID, worlds = {[world] = {revision = 0, orders = ledger}}}
        local live = {}
        for slot, quantity in ipairs(previouslySent and {20, 20, 11} or {20, 20, 20, 11}) do
            live[slot] = {guid = "draught-" .. slot, itemID = itemID, count = quantity, bag = 0,
                slot = slot, variantKey = variant, transfer = "mailable", locked = false, protected = false}
        end
        local draft, report
        Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
            SupportsNetworkMaterialBatches = true,
            Snapshot = function()
                local items = {}
                for _, item in pairs(live) do items[#items + 1] = item end
                return {source = "forever", sourceGeneration = 1, generation = 1, reliable = true, items = items}
            end,
            PrepareShipment = function(parcel, items, confirm, authorize)
                assert(not draft and current == source and parcel.recipient == requester.key)
                local total, attached = 0, {}
                for _, item in ipairs(items) do
                    local stack = assert(live[item.slot])
                    assert(authorize(stack, item, attached))
                    live[item.slot], attached[stack.guid] = nil, true
                    total = total + item.quantity
                end
                draft, report = {parcel = parcel, count = #items, total = total}, confirm
                return true
            end,
            ObserveMaterialShipment = function() end,
            CollectShipment = function() end,
        }}
        local dispatchID = orderID
        if previouslySent then
            local sentMail = {kind = "material", id = orderID, reference = "FL-NET-89-1", state = "in-transit",
                sender = source.key, recipient = requester.key, itemID = itemID, quantity = 20,
                identity = "sent-draught", variant = variant, sentAt = 1000}
            order.status, order.mail, order.sourceMailWork = "sent", sentMail, true
            if previouslyCollected then
                order.status, order.receivedQuantity, sentMail.state = "ready", 20, "collected"
            else
                logInAs(requester)
                api.ReconcileSupply()
                assert(order.quantity == 71 and not ledger[90], "the recipient cannot create a fresh sender order")
                logInAs(source)
                api.ReconcileSupply()
                assert(order.quantity == 20 and order.status == "sent" and order.mail == sentMail,
                    "preserve the exact already-sent stack and its original envelope")
                assert(ledger[90].quantity == 51 and ledger[90].status == "requested" and not ledger[90].mail)
                api.ReconcileSupply()
                assert(not ledger[91], "reconciliation must expose the unsent remainder once")
                dispatchID = 90
            end
        end
        assert(api.PrepareTrackedMail(dispatchID))
        local whole = originalSource == nil
        local quantity = previouslySent and 51 or 71
        assert(draft.total == (whole and quantity or 20))
        assert(draft.count == (whole and (previouslySent and 3 or 4) or 1))
        if whole then
            assert(draft.parcel.attachments and #draft.parcel.attachments == draft.count)
            assert(report(draft.parcel.id, {kind = "sent", confirmed = true, reference = draft.parcel.reference,
                sender = source.key, recipient = requester.key, itemID = itemID,
                quantity = draft.parcel.quantity, attachmentCount = draft.count, exactDraft = true}))
            local sent = 0
            for _, member in pairs(ledger) do
                assert(member.status == "sent" and member.mail.state == "in-transit")
                sent = sent + member.mail.quantity + (member.receivedQuantity or 0)
            end
            assert(sent == 71, "the native acknowledgements account for the original 71 and no duplicates")
            api.ReconcileSupply()
            assert(account.networkOrders.serial == (previouslyCollected and 91 or 92))
        end
    end
    scenario(false)
    scenario(true)
    scenario(true, nil, true)
    scenario(false, "bags")
    Flux = nil
end

do
    account = {}
    local oldLimit = ATTACHMENTS_MAX_SEND
    ATTACHMENTS_MAX_SEND = 12
    logInAs(source)
    mailVisible, sendVisible = true, true
    local api, fc = loadOrders()
    fc.Queue = {AvailableCount = function(_, count) return count end}
    local itemID, variant = 5634, "item:5634:0"
    local world = assert(api.GetScope(source))
    local request = {id = 1, kind = "item", status = "requested", quantity = 190, accountQuantity = 190,
        itemID = itemID, sourceKey = source.key, requesterKey = requester.key, sourceLocation = "mail"}
    local ledger = {[1] = request}
    account.networkOrders = {schema = 1, serial = 1, worlds = {[world] = {revision = 0, orders = ledger}}}
    local live, draft, report = {}, nil, nil
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = true,
        Snapshot = function()
            local items = {}
            for _, item in pairs(live) do items[#items + 1] = item end
            return {source = "forever", sourceGeneration = 1, generation = 1, reliable = true, items = items}
        end,
        PrepareShipment = function(parcel, items, confirm, authorize)
            local attached = {}
            for _, item in ipairs(items) do
                local stack = assert(live[item.slot])
                assert(authorize(stack, item, attached))
                live[item.slot], attached[stack.guid] = nil, true
            end
            draft, report = {parcel = parcel, count = #items}, confirm
            return true
        end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    local sent = 0
    for wave, stacks in ipairs({12, 12, 12, 2}) do
        for slot = 1, stacks do
            live[slot] = {guid = "pickup-" .. wave .. "-" .. slot, itemID = itemID, count = 5, bag = 0,
                slot = slot, variantKey = variant, transfer = "mailable", locked = false, protected = false}
        end
        local nextID
        for id, candidate in pairs(ledger) do
            if candidate.status == "requested" then assert(not nextID); nextID = id end
        end
        assert(api.PrepareTrackedMail(assert(nextID)) and draft.count == stacks and next(live) == nil,
            "a carried wave sends before the full account request fits in bags")
        assert(report(draft.parcel.id, {kind = "sent", confirmed = true, reference = draft.parcel.reference,
            sender = source.key, recipient = requester.key, itemID = itemID,
            quantity = draft.parcel.quantity, attachmentCount = stacks, exactDraft = true}))
        sent = sent + stacks * 5
        local outstanding, total = 0, 0
        for _, order in pairs(ledger) do
            assert(order.accountQuantity == order.quantity)
            total = total + order.accountQuantity
            if order.status == "requested" then outstanding = outstanding + order.quantity end
        end
        assert(total == 190 and outstanding == 190 - sent,
            "verified waves preserve every pending and sent unit under the same account request")
    end
    assert(sent == 190 and account.networkOrders.serial == 38)
    Flux, ATTACHMENTS_MAX_SEND = nil, oldLimit
end

do
    logInAs(requester)
    account.networkOrders = nil
    local api, ns = loadOrders()
    local itemID, first, second = 92020, "item:92020:0:1", "item:92020:0:2"
    local lots = {[first] = 4, [second] = 7}
    inventory.GetItemIdentity = function(id, link)
        if id == itemID and lots[link] then return link end
    end
    local function limit(identity)
        if identity then return lots[identity] or 0 end
        return lots[first] + lots[second]
    end
    ns.Network = {
        Snapshot = function() return {} end,
        CanRequestItem = function() return true end,
        GetStockRequestLimit = function(_, _, _, _, _, _, identity) return limit(identity) end,
        TransferSources = function(_, _, _, _, _, identity)
            return {{characterKey = source.key, location = "bags", quantity = limit(identity)}}
        end,
    }
    assert(not api.AdjustAccountStockRequest(itemID, 1, false, "bags", true, true, "item:92021"))
    local left = assert(api.AdjustAccountStockRequest(itemID, 10, false, "bags", true, true, first))
    local right = assert(api.AdjustStockRequest(itemID, source.key, "bags", 2, nil, nil, nil, true, second))
    assert(left.quantity == 4 and right.quantity == 2 and left.orders[1].id ~= right.id)
    assert(api.GetRequestedStock(source.key, "bags")[itemID] == 6
        and api.GetRequestedStock(source.key, "bags", true)[first] == 4
        and api.GetRequestedStock(source.key, "bags", true)[second] == 2)
    assert(api.AdjustStockRequest(itemID, source.key, "bags", -1, false, nil, nil, true, second).quantity == 1
        and api.GetRequestedAccountStock("bags", true, true)[first] == 4)
    local legacy = assert(api.AdjustStockRequest(itemID, source.key, "bags", 1))
    assert(legacy.id ~= right.id and legacy.requestedIdentity == nil
        and api.GetRequestedSourceCount(itemID, source.key, "bags", first) == 5,
        "an old-style generic request reserves stock without merging into an exact order")
    local queued = left.orders[1].id
    assert(not api.PrepareMail(queued))
    assert(api.Cancel(legacy.id) and api.Cancel(right.id))

    logInAs(source)
    mailVisible, sendVisible, recipient, subject, attachment = true, true, "", "", nil
    local rows = {
        {guid = "wrong", itemID = itemID, count = 4, bag = 0, slot = 1, variantKey = second,
            transfer = "mailable", locked = false, protected = false},
    }
    ns.Queue = {AvailableCount = function(_, carried) return carried end}
    local staged = 0
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        Snapshot = function() return {reliable = true, source = "builtin", sourceGeneration = 1, generation = 1, items = rows} end,
        GetNetworkMaterialStacks = function() return rows end,
        PrepareShipment = function(_, items, _, validate)
            local picked = items[1]
            local valid = rows[2]
            local changed = {}
            for key, value in pairs(valid) do changed[key] = value end
            changed.variantKey = second
            assert(picked.identity == "right" and not validate(changed) and validate(valid),
                "the live same-GUID sibling variant fails final native authorization")
            staged = staged + 1
            return true
        end,
        ObserveMaterialShipment = function() end,
        CollectShipment = function() end,
    }}
    assert(not api.PrepareTrackedMail(queued, "wrong") and #api.GetMailOptions(queued) == 0 and staged == 0,
        "a matching item ID alone cannot stage a shipment")
    rows[2] = {guid = "right", itemID = itemID, count = 4, bag = 0, slot = 2,
        variantKey = first, transfer = "mailable", locked = false, protected = false}
    assert(api.PrepareTrackedMail(queued, "right") and staged == 1 and api.Get(queued).requestedIdentity == first)
    Flux = nil

    logInAs(requester)
    local inventoryAt = {bank = {[first] = 7, [second] = 5}, bags = {[first] = 0, [second] = 0}}
    inventory.GetLiveLocationCount = function(_, location, _, identity)
        local found = inventoryAt[location]
        if identity then return found[identity] end
        return found[first] + found[second]
    end
    local function track(identity)
        return assert(api.AdjustStockRequest(itemID, requester.key, "bank", 2, nil, nil, nil, nil, identity)).id
    end
    local pickup, sibling, generic = track(first), track(second), track()
    inventoryAt.bank[first], inventoryAt.bags[first] = 5, 2
    api.ReconcileStorageRequests("bank")
    assert(api.Get(pickup).status == "complete" and not api.Get(sibling).receivedQuantity and not api.Get(generic).receivedQuantity)
    inventoryAt.bank[second], inventoryAt.bags[second] = 3, 2
    api.ReconcileStorageRequests("bank")
    api.ReconcileStorageRequests("bank")
    assert(api.Get(sibling).status == "complete" and not api.Get(generic).receivedQuantity,
        "a variant pickup cannot also settle a saved generic request for the same item")
    inventoryAt.bank[first], inventoryAt.bags[first] = 3, 4
    api.ReconcileStorageRequests("bank")
    assert(api.Get(generic).status == "complete", "later independent movement still fulfills the generic request")
end

print("network orders ownership, source queue, native mail recipient and completion tests passed")


do
    logInAs(requester)
    account.networkOrders = nil
    local api, ns = loadOrders()
    local sync, transferHistory = {}, {}
    local buyerGUID, bankGUID = "Player-1-00000001", "Player-1-00000002"
    local itemID, variant, other = 13463, "item:13463:0:1", "item:13463:0:2"
    source.providerKey, requester.providerKey = "HerbBank-TestRealm", "Crafter-TestRealm"
    GetCurrentRegion = function() return 1 end
    UnitGUID = function() return current == source and bankGUID or buyerGUID end
    mailVisible, sendVisible, recipient, subject, attachment = true, true, "", "", nil
    local bags, generation, draft, pending, envelope = {}, 1
    local notifySend, returned = true, false
    local function carried(tag, amount)
        for _, row in ipairs(bags) do if row.variantKey == tag then row.count = row.count + amount; return end end
        bags[#bags + 1] = {guid = "stack-" .. #bags, itemID = itemID, count = amount, variantKey = tag,
            bag = 0, slot = #bags + 1, transfer = "mailable", locked = false, protected = false}
    end
    local ledger, bank, buyer
    Flux = {
        Client = {branch = "forever"},
        Inventory = {Store = {GetSyncDB = function() return sync end}},
        AccountInventory = {
            GetCharacters = function() return {
                {key = source.providerKey, costOwner = bank}, {key = requester.providerKey, costOwner = buyer},
            } end,
            RecordConfirmedLogisticsMail = function(event) transferHistory[#transferHistory + 1] = event end,
        },
        Mail = {IsDisenchantShipment = function(reference) return reference:match("^FL%-NET%-") ~= nil end},
        Disenchant = {
            Snapshot = function()
                return {source = "builtin", sourceGeneration = 1, generation = generation, reliable = true, items = bags}
            end,
            PrepareShipment = function(shipment, chosen, report)
                assert(#chosen == 1 and chosen[1].variantKey == variant and shipment.identity ~= variant)
                draft = {shipment = shipment, report = report}
                return true
            end,
            SendPreparedShipment = function(shipment)
                envelope = shipment
                if notifySend then
                    local proof = {kind = "sent", confirmed = true, reference = shipment.reference, attachmentCount = 1,
                        itemID = itemID, quantity = shipment.quantity, exactDraft = true, recipient = requester.key,
                        storageSubject = shipment.storageSubject}
                    assert(draft.report(shipment.id, proof) and not draft.report(shipment.id, proof))
                end
                return true
            end,
            ObserveMaterialShipment = function(shipment, _, isReturn)
                if shipment.reference ~= envelope.reference or isReturn ~= returned then return nil, "mail-not-found" end
                return {kind = isReturn and "returned" or "inbox", reference = shipment.reference, confirmed = true,
                    exactEnvelope = true, itemID = itemID, quantity = shipment.quantity, variant = variant,
                    sender = isReturn and requester.key or source.key, attachmentCount = 1, daysRemaining = 20}
            end,
            CollectShipment = function(shipment, _, item, capture, report)
                pending = {shipment = shipment, before = assert(capture(shipment.id, item.id)), report = report}
                return true
            end,
        },
    }
    assert(loadfile("../_FluxUI/Inventory/AcquisitionCosts.lua"))("_FluxUI", {Flux = Flux})
    ledger = Flux.AcquisitionCosts
    bank, buyer = ledger.OwnerForGUID(bankGUID), ledger.OwnerForGUID(buyerGUID)
    assert(ledger.RecordAcquisition({id = "banker-herbs", identity = variant, owner = bank,
        quantity = 10, copper = 370, source = "auction", confirmed = true, at = GetServerTime()}))
    assert(ledger.RecordAcquisition({id = "sibling-herbs", identity = other, owner = bank,
        quantity = 10, copper = 850, source = "auction", confirmed = true, at = GetServerTime()}))
    inventory.GetItemIdentity = function(id, link) if id == itemID then return ledger.GetIdentity(link) end end
    ns.Queue = {AvailableCount = function(_, amount) return amount end}

    local function send(quantity, acknowledged, sentToStorage)
        logInAs(requester)
        local order = assert(api.Create({kind = "item", itemID = itemID, quantity = quantity,
            requestedIdentity = variant, requesterKey = requester.key, sourceKey = source.key, inventoryIncrement = true,
            mailboxRequest = sentToStorage, delivery = sentToStorage and "storage" or nil}))
        logInAs(source)
        bags = {}
        carried(variant, quantity)
        local staged = assert(api.PrepareTrackedMail(order.id))
        notifySend = acknowledged
        assert(api.SendPreparedMail(order.id, staged.mail.reference))
        return order.id, staged.mail.reference
    end
    local function collect(id, reference, isReturn, quantity)
        returned = isReturn
        logInAs(isReturn and source or requester)
        bags = {}
        if isReturn then assert(api.InspectMail(id, reference)) end
        assert(api.CollectMail(id, reference))
        local evidence = {kind = isReturn and "return-collected" or "collected", before = pending.before,
            confirmed = true, reference = reference, itemID = itemID, quantity = quantity,
            sender = isReturn and requester.key or source.key, markID = id}
        carried(other, quantity)
        generation = generation + 1
        assert(not pending.report(id, evidence), "a sibling carried increase is insufficient")
        bags = {}
        carried(variant, quantity)
        generation = generation + 1
        assert(pending.report(id, evidence) and not pending.report(id, evidence), "exact native receipt settles once")
    end

    local id, reference = send(4, true)
    assert(ledger.GetSummary(variant, bank).known == 6 and ledger.GetSummary(variant, buyer).known == 0,
        "an acknowledged send moves attributed cost out of the sender before collection")
    local transit = assert(ledger.GetMailCostOwner(reference, variant, buyer))
    assert(ledger.GetSummary(variant, transit).remainingCopper == 148
        and transferHistory[#transferHistory].costCopper == 148)
    collect(id, reference, false, 4)
    assert(not ledger.GetMailTransfer(reference) and ledger.GetSummary(variant, buyer).remainingCopper == 148
        and ledger.GetSummary(other, bank).remainingCopper == 850)

    id, reference = send(3, false)
    assert(not ledger.GetMailTransfer(reference), "submission without a receipt does not move cost")
    api, ns = loadOrders()
    ns.Queue = {AvailableCount = function(_, amount) return amount end}
    logInAs(requester)
    assert(api.InspectMail(id, reference) and ledger.GetMailCostOwner(reference, variant, buyer),
        "a matching native envelope after reload proves the unchanged pre-send lots")
    collect(id, reference, false, 3)
    assert(not ledger.GetMailTransfer(reference) and ledger.GetSummary(variant, buyer).remainingCopper == 259)

    id, reference = send(2, true)
    collect(id, reference, true, 2)
    assert(not ledger.GetMailTransfer(reference) and ledger.GetSummary(variant, bank).remainingCopper == 111,
        "returned exact stock restores the original owner's cost")

    Flux.Disenchant.SupportsStorageMail = true
    ns.MailStorage = {CreateRequestSubject = function() return "Managed storage subject" end}
    id, reference = send(1, true, true)
    assert(not ledger.GetMailTransfer(reference) and ledger.GetSummary(variant, bank).remainingCopper == 111,
        "the Mail Storage transport retains its existing cost owner")

    ns.Stockpile = {GetPolicy = function(id) if id == itemID then return {enabled = true} end end}
    logInAs(requester)
    local exactOrder = assert(api.Create({kind = "item", itemID = itemID, quantity = 1, requestedIdentity = variant,
        requesterKey = requester.key, sourceKey = source.key, inventoryIncrement = true}))
    local generic = assert(api.Create({kind = "item", itemID = itemID, quantity = 1,
        requesterKey = requester.key, sourceKey = source.key, inventoryIncrement = true}))
    logInAs(source)
    bags = {}
    carried(variant, 1)
    carried(other, 1)
    local options = assert(api.GetMailOptions(generic.id))
    assert(#options == 1 and options[1].variantKey == other,
        "a broad shipment cannot prepare a Stockpile variant reserved by another exact order")
    assert(api.Cancel(generic.id) and api.Cancel(exactOrder.id))

    local oldCount = inventory.GetLocalPickupCount
    inventory.GetLocalPickupCount = function(actorKey, location, material, identity)
        assert(actorKey == source.key and location == "bags" and material == itemID)
        local amount = 0
        for _, row in ipairs(bags) do
            if not identity or row.variantKey == identity then amount = amount + row.count end
        end
        return amount
    end
    local purchase = {stockpilePurchase = true, recipientKey = requester.key, receiptID = "stockpile-paid-fixture",
        itemID = itemID, quantity = 3, requestedIdentity = variant, jobID = 25, requirementID = 1}
    local verified = false
    ns.Logistics = {ValidateStockpilePurchaseDelivery = function(data) return data == purchase and verified end}
    ns.Procurement = {ValidateTransfer = function() error("ordinary procurement does not validate Stockpile receipts") end}
    ns.Queue.GetJob = function() return {status = "complete", requirements = {}} end
    assert(not api.CreateProcurementTransfer(purchase), "an unverified stock purchase cannot queue a transfer")
    verified = true
    bags = {}
    carried(variant, 2)
    carried(other, 5)
    assert(not api.CreateProcurementTransfer(purchase), "sibling carried stock cannot fill the paid exact quantity")
    bags[3] = {guid = "another-exact", itemID = itemID, count = 1, variantKey = variant,
        bag = 0, slot = 3, transfer = "mailable", locked = false, protected = false}
    local paidRoute = assert(api.CreateProcurementTransfer(purchase))
    assert(paidRoute.stockpilePurchase and paidRoute.requestedIdentity == variant and paidRoute.quantity == 2,
        "an exact paid receipt splits using only the verified variant's slots")
    assert(api.HasActiveStockpilePurchaseDelivery(itemID, variant)
        and not api.HasActiveStockpilePurchaseDelivery(itemID, other),
        "only the exact paid variant can hold off another Stockpile fill")
    assert(api.CreateProcurementTransfer(purchase).id == paidRoute.id, "replaying a verified purchase reuses its saved parcels")
    purchase.requestedIdentity = other
    assert(not api.CreateProcurementTransfer(purchase), "the paid receipt cannot be replayed for another item variant")
    logInAs(requester)
    api.ReconcileSupply()
    assert(api.Get(paidRoute.id).status == "requested",
        "settling the source purchase job does not cancel its Stockpiler delivery")
    inventory.GetLocalPickupCount = oldCount
    Flux = nil
end

do
    logInAs(requester)
    local api, ns = loadOrders()
    ns.state.db = {}
    local itemID, identity = 13463, "item:13463:0:1"
    inventory.GetItemIdentity = function(id, link) if id == itemID and link == identity then return identity end end
    assert(loadfile("FluxCraft/Network.lua"))("FluxLogistics", ns)
    local currentExact, jobs = 4, {}
    ns.Network.Snapshot = function() return {} end
    ns.Network.GetStockRequestLimit = function(_, id, recipient, sender, location, _, requestedIdentity)
        assert(id == itemID and recipient == requester.key and sender == source.key
            and (location == "bags" or location == "bags-bank"))
        return requestedIdentity and currentExact or 4
    end
    ns.Queue = {GetJob = function(id) return jobs[id] end}
    local function job(id)
        local entry = {id = id, status = "queued", characterKey = ns.state.characterKey, build = tostring(requester.interface),
            requirements = {{itemID = itemID, quantity = 2}},
            networkSupply = {{itemID = itemID, covered = 2, remaining = 0, routes = {{kind = "item", itemID = itemID,
                quantity = 2, sourceKey = source.key, sourceLocation = "bags", requestedIdentity = identity}}}}}
        jobs[id] = entry
        return entry
    end
    local previous, replacement = job(1), job(2)
    assert(api.CommitJobSupply(previous) and api.CanReplaceUntouchedJobSupply(previous))
    local first = assert(api.GetLinkedSupply(previous.id, 1)[1])
    local revision = api.GetRevision()
    currentExact = 0
    local ok, reason = api.CommitJobSupply(replacement, previous)
    assert(not ok and reason == "request-stock-unavailable" and api.GetRevision() == revision
        and api.Get(first.id).status == "requested",
        "a sibling's matching aggregate cannot replace the original exact source")
    currentExact = 4
    assert(api.Create({kind = "item", itemID = itemID, quantity = 2, sourceLocation = "bags-bank",
        requesterKey = requester.key, sourceKey = source.key, requestedIdentity = identity}))
    currentExact = 3
    assert(not api.CommitJobSupply(replacement, previous) and api.Get(first.id).status == "requested",
        "the exact bank-and-bags request competes with the replacement's exact bag allocation")
    currentExact = 4
    assert(api.CommitJobSupply(replacement, previous) and api.Get(first.id).status == "cancelled",
        "sufficient exact capacity across both locations permits safe replacement")
end
