local function actor(key, name, realm)
    return {key = key, name = name, realm = realm, client = "forever", region = 1,
        faction = "Alliance", currentlyActive = true, scopeVerified = true}
end

local sender = actor("sender-pve", "Sender", "PvE")
local recipient = actor("recipient-pve", "Recipient", "PvE")
local otherWorld = actor("sender-pvp", "Sender", "PvP")
local actors = {[sender.key] = sender, [recipient.key] = recipient, [otherWorld.key] = otherWorld}
local active = sender
local warbandAvailable = true
local ns = {state = {ready = true, db = {schema = 2}}, NetworkInventory = {
    GetCurrentActor = function() return active end,
    GetActor = function(key) return actors[key] end,
    HasWarband = function() return warbandAvailable end,
}}
for _, module in ipairs({"NetworkOrders", "NetworkFollowup"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", ns)
end
local orders, followup = ns.NetworkOrders, ns.NetworkFollowup
local mailbox, combat, revision, reads = false, false, 0, 0
local now, logoutMenuOpens, menuShown = 100, 0, false
local open, byID, options, staged = {}, {}, {}, {}
local collected, inspected, queued
local reject, reenter, replaceDuringPrepare

local world = assert(orders.GetScope(sender))
ns.state.db.networkFollowup = {schema = 1,
    worlds = {[world] = {[sender.key] = false}},
    autoSendWorlds = {[world] = {[sender.key] = false}},
    autoCollectWorlds = {[world] = {[recipient.key] = false}},
}

MailFrame = {IsShown = function() return mailbox end}
GetServerTime = function() return now end
Logout = function() error("the client forbids addon-owned logout") end
ChatFrame_OpenChat = function() error("the handoff leaves chat untouched") end
GameMenuFrame = {IsShown = function() return menuShown end}
GameMenuFrame_Show = function()
    logoutMenuOpens = logoutMenuOpens + 1
    menuShown = true
end
InCombatLockdown = function() return combat end
SendMail = function() error("the player owns the native Send action") end

local function arrange(...)
    open, byID = {...}, {}
    for _, order in ipairs(open) do byID[order.id] = order end
    revision = revision + 1
end

local function itemOrder(id, source, receiver, amount)
    return {id = id, itemID = 700, kind = "item", status = "requested", quantity = amount or 5,
        sourceKey = source.key, requesterKey = receiver.key, nextActorKey = source.key, createdAt = now}
end

orders.GetOpen = function() return open end
orders.GetOpenMailboxOrders = nil
orders.Get = function(id) return byID[id] end
orders.GetRevision = function() return revision end
orders.SendPreparedMail = nil
orders.HasMailTransport = function() return true end
orders.GetMailOptions = function(id) reads = reads + 1; return options[id] end
orders.PrepareTrackedMail = function(id, identity)
    local stack = assert(options[id][1])
    assert(stack.identity == identity)
    staged[#staged + 1] = id
    if reenter then assert(not followup.AutoStageAtMailbox(), "only one staging operation can run at the mailbox") end
    if reject then return nil, "mail-draft-in-use" end
    local order = assert(byID[id])
    order.status = "ready"
    order.mail = {state = "staged", reference = "FL-NET-" .. id, quantity = stack.quantity, identity = identity}
    revision = revision + 1
    if replaceDuringPrepare then order.mail.identity = "different-stack" end
    return order
end
orders.CollectMail = function(id, reference) collected = {id, reference}; return true end
orders.InspectMail = function(id, reference) inspected = {id, reference}; return byID[id] end
orders.QueueCraft = function(id)
    queued = id
    byID[id].sourceQueueID = 7
    revision = revision + 1
    return byID[id]
end

do
    local send = itemOrder(8001, sender, recipient)
    send.createdAt, send.requestedIdentity = now - 60, "item:700:0:1"
    local incoming = itemOrder(8002, recipient, sender)
    incoming.nextActorKey, incoming.status = sender.key, "sent"
    incoming.mail = {state = "inbox", reference = "FL-NET-8002-1", variant = "item:700:0:2", quantity = 5}
    local remote = itemOrder(8003, recipient, sender)
    local expired = itemOrder(8004, sender, sender)
    expired.createdAt, expired.localRetrieval, expired.sourceLocation = now - 60, true, "mail"
    options[send.id] = {{identity = "mailbox-first", itemID = 700, quantity = 3, variantKey = send.requestedIdentity}}
    recipient.mailRecipient = "Recipient-PvE"
    arrange(send, incoming, remote, expired)
    assert(#followup.GetMailboxActions() == 0)
    mailbox = true
    for _, action in ipairs(followup.GetActions()) do
        assert(action.orderID ~= expired.id, "expired ordinary requests drop from the temporary reminder")
    end
    local rows = followup.GetMailboxActions()
    assert(#rows == 3 and rows[1].orderID == incoming.id and rows[1].phase == "collect-mail"
        and rows[1].peerName == "Recipient · PvE")
    assert(rows[2].orderID == expired.id and rows[2].phase == "retrieve-mail" and not rows[2].expiresAt,
        "mailbox work remains actionable after reminder expiry")
    local selected = rows[3]
    assert(selected.orderID == send.id and selected.phase == "prepare-mail" and selected.quantity == 3
        and selected.recipient == "Recipient-PvE" and selected.requestedIdentity == send.requestedIdentity,
        "outgoing mailbox work uses the verified recipient")

    options[send.id][1].identity = "changed-stack"
    local applied, problem = followup.ClickMailboxAction(selected)
    assert(not applied and problem == "action-changed" and #staged == 0)
    options[send.id][1].identity = "mailbox-first"
    combat = true
    assert(not followup.ClickMailboxAction(selected) and #staged == 0)
    combat = false
    ns.MailStorage = {IsBusy = function() return true end}
    assert(not followup.ClickMailboxAction(selected) and #staged == 0)
    ns.MailStorage = nil

    send.status = "ready"
    send.mail = {state = "staged", liveDraft = true, reference = "FL-NET-8001-1", variant = send.requestedIdentity,
        quantity = 3}
    local draftRows = followup.GetMailboxActions()
    assert(#draftRows == 1 and draftRows[1].orderID == send.id and draftRows[1].phase == "send-mail",
        "the owned live draft remains the available action")
    assert(not followup.ClickMailboxAction(rows[1]) and not collected,
        "a token selected before a competing tracked draft cannot act")
    send.status, send.mail = "requested", nil
    assert(followup.ClickMailboxAction(rows[1]) and collected[1] == incoming.id)
    reject = true
    local denied, reason = followup.ClickMailboxAction(selected)
    assert(not denied and reason == "mail-draft-in-use" and not send.mail,
        "the authoritative native owner can refuse an unrelated draft")
    reject = false
    assert(followup.ClickMailboxAction(selected) and send.mail and send.mail.reference == "FL-NET-8001")
    assert(not followup.ClickMailboxAction(selected), "the accepted native edit invalidates its old token")
    local many = {}
    for id = 8100, 8110 do
        many[#many + 1] = itemOrder(id, sender, recipient)
        options[id] = {{identity = "mailbox-slot-" .. id, itemID = 700, quantity = 1}}
    end
    arrange((table.unpack or unpack)(many))
    local before = reads
    assert(#followup.GetMailboxActions() == 8 and reads == before + 8, "the viewport bounds live bag qualification")
    for id = 8100, 8110 do options[id] = nil end
    options[send.id], staged, collected, mailbox, recipient.mailRecipient = nil, {}, nil, false, nil
    reads = 0
    arrange()
end

local remoteOrder, order = itemOrder(1, recipient, sender), itemOrder(2, sender, recipient)
arrange(remoteOrder, order)
local action = assert(followup.GetAction())
assert(action.actorKey == sender.key and action.viewerKey == sender.key and action.phase == "open-mailbox" and reads == 0)
local ok, reason, id = followup.Click(action)
assert(ok and reason == "mail-unavailable" and id == 2 and #staged == 0)

mailbox = true
action = assert(followup.GetAction())
assert(action.actorKey == sender.key and action.phase == "check-mail" and not action.reference and not action.identity,
    "a pending sender still has a follow-up when no exact stack fits")
ok, reason, id = followup.Click(action)
assert(ok and reason == "mail-no-exact-stack" and id == 2 and #staged == 0)
arrange(remoteOrder)
action = assert(followup.GetAction())
assert(action.actorKey == recipient.key and action.actorName == "Recipient · PvE" and action.phase == "log-out"
    and action.expiresAt == now + 30 and logoutMenuOpens == 0,
    "remote work shows the character and ruleset")
ok, reason, id = followup.Click(action)
assert(ok and reason == nil and id == 1 and #staged == 0 and logoutMenuOpens == 1,
    "the handoff opens Blizzard's native Game Menu and leaves logout to the player")
assert(followup.Click(action) and logoutMenuOpens == 1, "an already open menu is not reopened")
menuShown = false
arrange(remoteOrder, order)

options[2] = {{identity = "stack-A", itemID = 700, quantity = 3}}
action = assert(followup.GetAction())
assert(action.phase == "prepare-mail" and action.quantity == 3 and action.identity == "stack-A")
options[2][1].identity = "stack-B"
ok, reason = followup.Click(action)
assert(not ok and reason == "action-changed" and #staged == 0)
options[2][1].identity = "stack-A"
options[2][1].quantity = 4
assert(not followup.Click(action) and #staged == 0, "the displayed stack count is part of the selection")
options[2][1].quantity = 3
active = recipient
assert(not followup.Click(action), "a saved click cannot act for a different logged-in character")
active = sender
revision = revision + 1
assert(not followup.Click(action) and #staged == 0, "a newer order revision rejects the old action")
assert(followup.Click(assert(followup.GetAction())) and staged[1] == 2)
action = assert(followup.GetAction())
assert(action.phase == "send-mail" and action.reference == "FL-NET-2")
ok, reason, id = followup.Click(action)
assert(ok and reason == "mail-send-confirm" and id == 2 and #staged == 1)
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-confirm" and id == 2 and #staged == 1,
    "the current tracked draft takes precedence on the native Send path")

local nextOrder = itemOrder(3, sender, recipient)
options[3] = {{identity = "stack-C", itemID = 700, quantity = 5}}
order = itemOrder(2, sender, recipient)
arrange(order, nextOrder)
combat = true
assert(not followup.AutoStageAtMailbox() and #staged == 1)
combat, reject = false, true
ok, reason, id = followup.AutoStageAtMailbox()
assert(not ok and reason == "mail-draft-in-use" and id == 2 and #staged == 2,
    "an occupied draft stops the automatic pass before any later order")
reject, reenter = false, true
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-confirm" and id == 2 and #staged == 3 and not nextOrder.mail)
assert(not followup.AutoStageAtMailbox(), "repeat mailbox calls leave the prepared draft untouched")

local returned = itemOrder(4, sender, recipient)
returned.status = "sent"
returned.mail = {state = "returned", returnedAt = 40, quantity = 2, reference = "FL-NET-return"}
arrange(returned)
action = assert(followup.GetAction())
assert(action.phase == "collect-mail" and action.quantity == 2 and followup.Click(action))
assert(collected[1] == 4 and collected[2] == "FL-NET-return")

active = sender
local craft = itemOrder(5, sender, recipient)
craft.kind = "craft"
arrange(craft)
assert(followup.GetAction().phase == "craft-order" and followup.Click(followup.GetAction()) and queued == 5)
queued = nil
assert(followup.Click(followup.GetAction()) and not queued, "an existing craft opens its order without queuing again")
assert(not followup.AutoStageAtMailbox(), "an unfinished craft does not become an outgoing parcel")

local function pending(id)
    options[id] = {{identity = "stack-" .. id, itemID = 700, quantity = 5}}
    return itemOrder(id, sender, recipient)
end
local unsupported = pending(6)
arrange(unsupported)
local before = #staged
active = recipient
assert(not followup.AutoStageAtMailbox() and #staged == before, "a recipient cannot stage the sender's parcel")
active = otherWorld
assert(not followup.AutoStageAtMailbox() and #staged == before, "a character on another ruleset cannot stage the parcel")
active, mailbox = sender, false
assert(not followup.AutoStageAtMailbox() and #staged == before, "a closed mailbox cannot stage the parcel")
mailbox, combat = true, true
assert(not followup.AutoStageAtMailbox() and #staged == before, "combat prevents automatic staging")
combat = false
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-confirm" and id == 6 and #staged == before + 1
    and unsupported.mail.state == "staged", "automation stages a native draft despite the former opt-out")
assert(not followup.AutoStageAtMailbox() and #staged == before + 1)

local attempts = {}
local sendFailure
orders.SendPreparedMail = function(orderID, reference)
    local draft = assert(byID[orderID].mail)
    assert(draft.state == "staged" and draft.reference == reference and not draft.sendRequestedAt)
    attempts[#attempts + 1] = orderID
    if sendFailure == "mail-send-native" or sendFailure == "mail-send-waiting" then return false, sendFailure end
    draft.sendRequestedAt = 25
    revision = revision + 1
    if sendFailure then
        draft.state = "uncertain"
        return false, sendFailure
    end
    draft.sendPending = true
    assert(not followup.AutoStageAtMailbox(), "a synchronous refresh leaves the active submission alone")
    return true, "mail-send-pending"
end

local first, second = pending(7), pending(8)
arrange(first, second)
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-pending" and id == 7 and attempts[1] == 7 and first.status == "ready",
    "a supported mail owner sends automatically despite the former opt-out")
assert(not followup.AutoStageAtMailbox() and not second.mail and #attempts == 1)
action, inspected = assert(followup.GetAction()), nil
ok, reason, id = followup.Click(action)
assert(action.phase == "check-mail" and ok and reason == "mail-send-pending" and id == 7 and not inspected)

assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", ns)
followup = ns.NetworkFollowup
first.mail.sendPending = nil
assert(not followup.AutoStageAtMailbox() and #attempts == 1 and not second.mail,
    "the persisted submission marker blocks another draft after a reload with no acknowledgement")
first.mail.state, first.status, first.nextActorKey = "in-transit", "sent", recipient.key
revision = revision + 1
assert(followup.AutoStageAtMailbox() and attempts[2] == 8 and second.mail.sendPending,
    "the next order advances after the first exact acknowledgement")

local failed, waiting = pending(9), pending(10)
arrange(failed, waiting)
sendFailure = "mail-send-unverified"
ok, reason, id = followup.AutoStageAtMailbox()
assert(not ok and reason == sendFailure and id == 9 and attempts[3] == 9 and failed.mail.state == "uncertain")
assert(not followup.AutoStageAtMailbox() and #attempts == 3 and not waiting.mail)

local fallback = pending(11)
arrange(fallback)
sendFailure = "mail-send-native"
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-confirm" and id == 11 and attempts[4] == 11)
assert(not followup.AutoStageAtMailbox() and #attempts == 4, "an unavailable send path leaves one native draft")

local paused = pending(12)
arrange(paused)
sendFailure = nil
replaceDuringPrepare = true
ok, reason, id = followup.AutoStageAtMailbox()
assert(ok and reason == "mail-send-confirm" and id == 12 and #attempts == 4,
    "automation verifies the chosen stack again after draft preparation")
replaceDuringPrepare = false
local manual = pending(13)
arrange(manual)
assert(followup.Click(assert(followup.GetAction())) and #attempts == 4)
action = assert(followup.GetAction())
assert(action.phase == "send-mail")
-- Keep the same pending guard for a direct player click during this fixture.
assert(followup.Click(action) and attempts[5] == 13 and manual.mail.sendPending)
assert(not followup.Click(action) and #attempts == 5)
local previousAction = assert(followup.GetAction())
manual.status = "complete"
assert(not followup.GetAction(), "a completed order clears its pending action immediately")
arrange()
assert(not followup.Click(previousAction) and #attempts == 5, "removing the order invalidates its old button")

do
    local savedSend, savedInspect = orders.SendPreparedMail, orders.InspectMail
    local unconfirmed, retained = pending(701), pending(702)
    unconfirmed.status, retained.status = "ready", "ready"
    unconfirmed.mail = {state = "uncertain", sendRequestedAt = 25, reference = "FL-NET-701-1", quantity = 1}
    retained.mail = {state = "staged", liveDraft = true, reference = "FL-NET-702-1", quantity = 1,
        reason = "mail-send-rejected"}
    local reads, sends = 0, 0
    orders.InspectMail = function(orderID, reference)
        assert(orderID == unconfirmed.id and reference == unconfirmed.mail.reference)
        reads = reads + 1
        return nil, "mail-not-found"
    end
    orders.SendPreparedMail = function(orderID, reference)
        assert(orderID == retained.id and reference == retained.mail.reference)
        sends = sends + 1
        return true
    end
    arrange(unconfirmed)
    local missing = assert(followup.GetAction())
    local completed, unavailable = followup.Click(missing)
    assert(not completed and unavailable == "mail-send-unverified" and reads == 1,
        "an unresolved outgoing send is not reported as missing recipient mail")

    local before, after = pending(700), pending(703)
    local savedDiscover = ns.NetworkInventory.GetRequestSupplyLocation
    local inspectedSources = {}
    ns.NetworkInventory.GetRequestSupplyLocation = function(order)
        inspectedSources[#inspectedSources + 1] = order.id
        return "bank"
    end
    arrange(before, unconfirmed, retained, after)
    local actions = followup.GetActions()
    assert(#actions == 1 and actions[1].phase == "send-mail" and actions[1].orderID == retained.id,
        "the alt's intact outgoing draft takes priority over an older unresolved envelope")
    assert(#inspectedSources == 1 and inspectedSources[1] == before.id,
        "the exact live draft skips source discovery for later orders")
    ns.NetworkInventory.GetRequestSupplyLocation = savedDiscover
    arrange(unconfirmed, retained)
    actions = followup.GetActions()
    assert(not followup.AutoStageAtMailbox() and sends == 0,
        "an explicit native rejection requires a new manual send")
    assert(followup.Click(actions[1]) and sends == 1 and reads == 1,
        "Pending retries only the exact retained sender draft")
    orders.SendPreparedMail, orders.InspectMail = savedSend, savedInspect
    arrange()
end

local updating = pending(14)
arrange(updating)
local retries, retryDelays = {}, {}
C_Timer = {After = function(delay, callback)
    retries[#retries + 1], retryDelays[#retryDelays + 1] = callback, delay
end}
sendFailure = "mail-send-waiting"
local priorAttempts = #attempts
before = #staged
ok, reason, id = followup.AutoStageAtMailbox()
assert(not ok and reason == "mail-send-waiting" and id == 14 and #retries == 1 and retryDelays[1] <= 0.05
    and #staged == before + 1 and not updating.mail.sendRequestedAt,
    "opening the mailbox prepares the parcel once while the native mail form updates")
retries[1]()
assert(#retries == 2 and not updating.mail.sendRequestedAt,
    "a native command can keep the draft waiting beyond its first update")
sendFailure = nil
retries[2]()
assert(updating.mail.sendPending and #staged == before + 1 and #attempts == priorAttempts + 3,
    "the exact draft is sent after the native form becomes ready")
assert(not followup.AutoStageAtMailbox() and #attempts == priorAttempts + 3, "an issued send still waits for confirmation")

local removed = pending(15)
arrange(removed)
sendFailure = "mail-send-waiting"
assert(not followup.AutoStageAtMailbox() and #retries == 3 and #attempts == priorAttempts + 4)
arrange()
retries[3]()
assert(#attempts == priorAttempts + 4, "a scheduled retry cannot send a removed request")

local busy = pending(17)
arrange(busy)
assert(not followup.AutoStageAtMailbox())
for index = 4, 8 do retries[index]() end
assert(#retries == 8 and not busy.mail.sendRequestedAt, "waiting retries stop after a bounded number of checks")
sendFailure = nil
assert(followup.AutoStageAtMailbox() and busy.mail.sendPending, "a later mailbox event can resume the same draft")
C_Timer, sendFailure = nil, nil

do
    local prepare = orders.PrepareTrackedMail
    for index, transient in ipairs({"mail-send-waiting", "mail-busy"}) do
        local order = pending(1400 + index)
        arrange(order)
        local wakes, prepareAttempts = {}, 0
        local failures = index == 1 and 2 or 6
        local beforeStaging, beforeSend = #staged, #attempts
        C_Timer = {After = function(delay, callback)
            wakes[#wakes + 1] = {delay, callback}
        end}
        orders.PrepareTrackedMail = function(orderID, identity)
            assert(orderID == order.id and identity == options[orderID][1].identity)
            prepareAttempts = prepareAttempts + 1
            if prepareAttempts <= failures then return nil, transient end
            return prepare(orderID, identity)
        end
        local issued, problem, waitingID = followup.AutoStageAtMailbox()
        assert(not issued and problem == transient and waitingID == order.id
            and #wakes == 1 and wakes[1][1] <= 0.05 and not order.mail,
            "a busy native form wakes the same exact order without creating a draft")
        wakes[1][2]()
        assert(#wakes == 2 and not order.mail and #attempts == beforeSend,
            "a delayed native form must not start sending before draft preparation succeeds")
        for wakeIndex = 2, math.min(failures, 5) do wakes[wakeIndex][2]() end
        if failures > 5 then
            assert(#wakes == 5 and not order.mail and #attempts == beforeSend,
                "the automatic checks end while the native form remains busy")
            assert(followup.AutoStageAtMailbox(), "the next native update can still resume preparation")
        end
        assert(prepareAttempts == failures + 1 and #staged == beforeStaging + 1 and #attempts == beforeSend + 1
            and attempts[#attempts] == order.id and order.mail.sendPending,
            "attempt only one exact native draft and send after the busy form releases")
        assert(not followup.AutoStageAtMailbox() and prepareAttempts == failures + 1 and #attempts == beforeSend + 1,
            "additional updates must leave the submitted send pending")
        C_Timer = nil
    end
    orders.PrepareTrackedMail = prepare
end

local interruptedDraft = pending(16)
interruptedDraft.status = "ready"
interruptedDraft.mail = {reference = "FL-NET-old-16", state = "uncertain", quantity = 5}
arrange(interruptedDraft)
local recoveries = 0
local recover = orders.RecoverUnsentMail
orders.RecoverUnsentMail = function(orderID, reference)
    assert(orderID == 16 and reference == "FL-NET-old-16")
    recoveries = recoveries + 1
    assert(not followup.AutoStageAtMailbox(), "recovery serializes with other automatic mail work")
    if recoveries == 1 then return false end
    interruptedDraft.mail.state = "failed"
    revision = revision + 1
    return true
end
assert(not followup.AutoStageAtMailbox() and recoveries == 1 and not interruptedDraft.mail.sendPending,
    "an unresolved draft waits for positive proof that the original item is still carried")
assert(followup.AutoStageAtMailbox() and recoveries == 2 and interruptedDraft.mail.sendPending,
    "a proved unsent draft is prepared and submitted")
orders.RecoverUnsentMail = recover

do
    local stoppedLead, activeMember = pending(17), pending(18)
    local reference = "FL-NET-17-1"
    stoppedLead.status, stoppedLead.chainStopped = "ready", true
    activeMember.status = "ready"
    for _, member in ipairs({stoppedLead, activeMember}) do
        member.mail = {reference = reference, state = "uncertain", quantity = 5, batchID = stoppedLead.id}
    end
    arrange(stoppedLead, activeMember)
    orders.RecoverUnsentMail = function(id, subject)
        assert(id == stoppedLead.id and subject == reference)
        stoppedLead.status, stoppedLead.mail.state, activeMember.mail.state = "cancelled", "failed", "failed"
        revision = revision + 1
        return true
    end
    local issued, _, recoveredID = followup.AutoStageAtMailbox()
    assert(issued and recoveredID == stoppedLead.id and activeMember.mail.state == "failed",
        "verified unsent recovery releases the active attachments of a batch with a canceled lead")
    orders.RecoverUnsentMail = recover
end

local delivery, unconfirmed = itemOrder(20, sender, recipient), itemOrder(21, sender, recipient)
delivery.status, delivery.nextActorKey = "sent", recipient.key
delivery.mail = {state = "in-transit", recipient = recipient.key, sentAt = 30, reference = "FL-NET-delivery",
    itemID = 700, quantity = 3}
unconfirmed.mail = {state = "staged", recipient = recipient.key, sendRequestedAt = 29, reference = "FL-NET-waiting",
    itemID = 700, quantity = 5}
arrange(delivery, unconfirmed)
assert(not next(followup.GetIncoming()) and not next(followup.GetIncoming(otherWorld.key)))
assert(followup.GetIncoming(recipient.key)[700] == 3, "only acknowledged parcels count for the exact receiver")
local another = itemOrder(22, sender, recipient)
another.status, another.nextActorKey = "sent", recipient.key
another.mail = {state = "in-transit", recipient = recipient.key, sentAt = 31, reference = "FL-NET-another",
    itemID = 700, quantity = 2}
arrange(delivery, unconfirmed, another)
assert(followup.GetIncoming(recipient.key)[700] == 5, "distinct acknowledged envelopes add to one item count")
arrange(delivery, unconfirmed)

active, mailbox = recipient, false
local inboxReads, activeObserved = 0, 0
orders.GetVerifiedInboxQuantity = function(orderID)
    assert(orderID == delivery.id)
    inboxReads = inboxReads + 1
    return activeObserved
end
assert(followup.GetIncoming()[700] == 3 and inboxReads == 0)
mailbox = true
assert(followup.GetIncoming()[700] == 3 and inboxReads == 1,
    "pending stock stays separate until the exact envelope is observed")
activeObserved = 3
assert(not next(followup.GetIncoming()) and inboxReads == 2)
mailbox = false
assert(not next(followup.GetIncoming()) and inboxReads == 2, "verified mailbox stock remains separate after closing")
delivery.status = "complete"
assert(not next(followup.GetIncoming()), "completed deliveries contribute no pending stock")

local observations, observed = {}, {}
orders.InspectMail = function(orderID, reference)
    observations[#observations + 1] = reference
    local state = observed[reference]
    if not state then return nil, "mail-not-found" end
    local currentOrder = assert(byID[orderID])
    local mail = assert(currentOrder.mail)
    assert(mail.reference == reference and mail.state ~= state)
    mail.state = state
    currentOrder.status = "sent"
    currentOrder.nextActorKey = state == "returned" and sender.key or recipient.key
    revision = revision + 1
    return currentOrder
end
local legacy = itemOrder(23, sender, recipient)
legacy.status = "ready"
legacy.mail = {state = "uncertain", reference = "FL-NET-23-1", quantity = 5}
arrange(legacy)
assert(not followup.ReconcileMailbox() and #observations == 0, "closed mailbox does no observations")
mailbox = true
assert(not followup.ReconcileMailbox() and #observations == 1 and legacy.status == "ready",
    "an absent exact envelope leaves a previously unconfirmed shipment unresolved")
observed[legacy.mail.reference] = "inbox"
active = sender
local attemptsBeforeReview = #attempts
assert(not followup.ReconcileMailbox() and not followup.AutoStageAtMailbox()
    and #observations == 1 and #attempts == attemptsBeforeReview,
    "the sender cannot automatically recover an ambiguous submission as unsent")
active = recipient
assert(followup.ReconcileMailbox() and legacy.status == "sent" and followup.GetAction().phase == "collect-mail",
    "the exact recipient envelope recovers the missed send and enables normal collection")
assert(not followup.ReconcileMailbox() and #observations == 2, "a verified inbox envelope does not get repeatedly probed")

local returning = itemOrder(24, sender, recipient)
returning.status = "sent"
returning.mail = {state = "inbox", reference = "FL-NET-24-1", envelopeObservedAt = 40, quantity = 5}
observed[returning.mail.reference] = "returned"
arrange(returning)
active = recipient
assert(not followup.ReconcileMailbox(), "an already verified envelope needs no repeated observation")
active = sender
assert(followup.ReconcileMailbox() and returning.mail.state == "returned",
    "an exact return can be recovered on the original sender")

active, observations = recipient, {}
local backlog = {}
for i = 1, 5 do
    backlog[i] = itemOrder(24 + i, sender, recipient)
    backlog[i].status = "ready"
    backlog[i].mail = {state = "staged", reference = "FL-NET-backlog-" .. i, quantity = 5}
end
arrange(backlog[1], backlog[2], backlog[3], backlog[4], backlog[5])
assert(not followup.ReconcileMailbox() and #observations == 4)
assert(not followup.ReconcileMailbox() and observations[5] == "FL-NET-backlog-5",
    "bounded mailbox updates rotate past older missing envelopes")

assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", ns)
followup = ns.NetworkFollowup

local function inbound(orderID)
    local order = itemOrder(orderID, sender, recipient)
    order.status, order.nextActorKey = "sent", recipient.key
    order.mail = {kind = "material", state = "inbox", itemID = order.itemID, sender = sender.key,
        recipient = recipient.key, quantity = order.quantity, reference = ("FL-NET-%d-1"):format(orderID)}
    return order
end

local pickupFirst, pickupSecond, pickupThird = inbound(31), inbound(32), inbound(33)
pickupFirst.mail.state, pickupSecond.mail.state, pickupThird.mail.state = "in-transit", "in-transit", "in-transit"
local keepReturn, wrongReference = inbound(35), inbound(36)
keepReturn.mail.returnedAt = 12
wrongReference.mail.reference = "FL-NET-999-1"
local pickupObserved, pickupReads, pickupCalls, pickupTimers = {}, {}, {}, {}
local pickupProblem
orders.GetVerifiedInboxQuantity = function(orderID)
    assert(orderID < 34, "returns and mismatched reference IDs are never probed for auto-collection")
    pickupReads[#pickupReads + 1] = orderID
    return pickupObserved[orderID] or 0
end
orders.CollectMail = function(orderID, reference)
    local currentOrder = assert(byID[orderID])
    local mail = currentOrder.mail
    assert(reference == mail.reference and active == recipient)
    assert(not followup.AutoCollectAtMailbox(), "a synchronous update cannot re-enter an active pickup call")
    pickupCalls[#pickupCalls + 1] = orderID
    if pickupProblem == "mail-receipt-unverified" then return nil, pickupProblem end
    if pickupProblem then return false, pickupProblem end
    mail.collectingAt = 51
    revision = revision + 1
    return true
end
arrange(keepReturn, wrongReference, pickupFirst, pickupSecond, pickupThird)
active, mailbox = sender, true
assert(not followup.AutoCollectAtMailbox() and #pickupReads == 0)
active, mailbox = recipient, false
assert(not followup.AutoCollectAtMailbox() and #pickupReads == 0)
mailbox, combat = true, true
assert(not followup.AutoCollectAtMailbox() and #pickupReads == 0)
combat = false

C_Timer = {After = function(_, callback) pickupTimers[#pickupTimers + 1] = callback end}
assert(not followup.AutoCollectAtMailbox() and #pickupCalls == 0 and #pickupTimers == 1,
    "the worker waits for live evidence of the active parcel")
pickupObserved[31] = 5
pickupProblem = "inventory-unavailable"
pickupTimers[1]()
assert(#pickupCalls == 1 and pickupCalls[1] == 31 and #pickupTimers == 2,
    "verified delivery ignores the former opt-out and can retry a definitive pre-dispatch readiness failure")
pickupProblem = nil
pickupTimers[2]()
assert(#pickupCalls == 2 and pickupCalls[2] == 31 and pickupFirst.mail.collectingAt)
assert(followup.AutoCollectAtMailbox() and #pickupCalls == 2 and #pickupTimers == 2,
    "an accepted take blocks reissue and reports pending work until exact acknowledgement")

pickupFirst.mail.state, pickupFirst.receivedQuantity = "collected", 3
assert(followup.AutoCollectAtMailbox() and #pickupCalls == 2,
    "a claimed collection without the exact quantity still blocks the next dispatch")
pickupFirst.mail.collectingAt, pickupFirst.receivedQuantity, pickupFirst.status = nil, 5, "complete"
pickupObserved[32], pickupObserved[33] = 5, 5
assert(followup.AutoCollectAtMailbox() and #pickupCalls == 3 and pickupCalls[3] == 32,
    "the next delivery can be collected only after the accepted take is acknowledged")
pickupSecond.mail.state, pickupSecond.mail.collectingAt = "collected", nil
pickupSecond.receivedQuantity, pickupSecond.status = 5, "complete"
assert(followup.AutoCollectAtMailbox() and #pickupCalls == 4 and pickupCalls[4] == 33,
    "the next delivery follows the confirmed second receipt")
pickupThird.mail.state, pickupThird.mail.collectingAt = "collected", nil
pickupThird.receivedQuantity, pickupThird.status = 5, "complete"
assert(not followup.AutoCollectAtMailbox() and #pickupCalls == 4 and #pickupTimers == 2)

local interrupted, unresolvedDelivery = inbound(27), inbound(28)
interrupted.status, interrupted.nextActorKey, interrupted.mail.state = "ready", sender.key, "uncertain"
unresolvedDelivery.mail.state = "in-transit"
pickupObserved[27], pickupObserved[28] = 5, 5
arrange(interrupted, unresolvedDelivery)
pickupProblem = "mail-receipt-unverified"
ok, reason, id = followup.AutoCollectAtMailbox()
assert(not ok and reason == pickupProblem and id == 27 and #pickupCalls == 5,
    "an exact envelope can recover a legacy delivery with no send acknowledgement")
pickupProblem = nil
assert(not followup.AutoCollectAtMailbox() and #pickupCalls == 5 and #pickupTimers == 2,
    "an ambiguous dispatch does not automatically retry or continue in the same mailbox session")
mailbox = false
assert(not followup.AutoCollectAtMailbox(true))
pickupObserved[27] = nil
mailbox = true
assert(followup.AutoCollectAtMailbox() and #pickupCalls == 6 and pickupCalls[6] == 28,
    "a new mailbox session verifies the next available exact parcel afresh")
C_Timer = nil

active, mailbox, now = sender, true, 200
local handoff = itemOrder(80, sender, recipient, 5)
handoff.status, handoff.nextActorKey, handoff.sentAt = "sent", recipient.key, 120
handoff.mail = {state = "in-transit", reference = "FL-NET-80-1", quantity = 2, sentAt = now}
local handoffTimers, refreshes = {}, 0
C_Timer = {After = function(delay, callback) handoffTimers[#handoffTimers + 1] = {delay, callback} end}
ns.NetworkUI = {RefreshPendingCharacterAction = function()
    refreshes = refreshes + 1
    assert(not followup.GetAction(), "the pending host drops an expired handoff on its own refresh")
end}
arrange(handoff)
local handoffAction = assert(followup.GetAction())
assert(handoffAction.phase == "log-out" and handoffAction.actorKey == recipient.key and handoffAction.quantity == 2
    and handoffAction.expiresAt == 230 and #handoffTimers == 1 and handoffTimers[1][1] == 30,
    "the active envelope gets a 30-second logout handoff for its exact quantity and character")
combat = true
assert(not followup.Click(handoffAction) and logoutMenuOpens == 1, "the native panel is not opened in combat")
combat = false
Kiosk = {IsEnabled = function() return true end}
assert(not followup.Click(handoffAction) and logoutMenuOpens == 1,
    "the native kiosk restriction is respected")
Kiosk = nil
StaticPopup_Visible = function(key) return key == "CAMP" end
assert(not followup.Click(handoffAction) and logoutMenuOpens == 1,
    "an existing native exit popup prevents another logout")
StaticPopup_Visible = nil

local localWork = itemOrder(81, sender, recipient)
arrange(handoff, localWork)
assert(followup.GetAction().orderID == 81 and not followup.Click(handoffAction), "local work takes precedence over the handoff")
arrange(handoff)
now = 229
handoffAction = assert(followup.GetAction())
assert(#handoffTimers == 1 and handoffAction.expiresAt == 230, "refreshing does not extend the handoff")
GameMenuFrame_Show = nil
local opened, failure = followup.Click(handoffAction)
assert(not opened and failure == "logout-unavailable" and logoutMenuOpens == 1,
    "the handoff reports when no native menu opener is available")
ChatFrameUtil = {OpenChat = ChatFrame_OpenChat, GetActiveWindow = function()
    error("the handoff leaves existing chat input untouched")
end}
ShowUIPanel = function(menu)
    assert(menu == GameMenuFrame)
    logoutMenuOpens = logoutMenuOpens + 1
    menuShown = true
end
assert(followup.Click(handoffAction) and logoutMenuOpens == 2,
    "legacy clients open the native panel before the current handoff expires")
now = 230
handoffTimers[1][2]()
assert(refreshes == 1 and not followup.GetAction() and not followup.Click(handoffAction) and logoutMenuOpens == 2,
    "an expired action disappears and its stale click cannot log out")

active, now = recipient, 237
handoff.mail.state = "inbox"
assert(followup.GetAction().phase == "collect-mail", "an expired sender handoff does not expire recipient work")
active = sender
handoff.status, handoff.mail.state, handoff.mail.collectedAt = "complete", "collected", now
assert(not followup.GetAction(), "a completed delivery cannot revive the sender's handoff")
handoff.status, handoff.nextActorKey, handoff.receivedQuantity = "ready", sender.key, 2
options[80] = {{identity = "remaining-stack", itemID = 700, quantity = 3}}
assert(followup.GetAction().phase == "prepare-mail" and followup.GetAction().quantity == 3,
    "a partial receipt brings back only the remaining work on the sender")
handoff.status, handoff.mail.state, handoff.mail.returnedAt = "sent", "returned", now
assert(followup.GetAction().phase == "collect-mail", "a verified return is local work on the sender")
handoff.nextActorKey = recipient.key
handoff.mail = {state = "in-transit", reference = "FL-NET-80-2", quantity = 3, sentAt = now}
assert(followup.GetAction().expiresAt == now + 30 and #handoffTimers == 2,
    "a new confirmed envelope gets a fresh handoff even when its old order timestamp remains")
active = sender
local waiting = itemOrder(999, sender, recipient, 15)
arrange(waiting)
options[999] = {{identity = "carried-reagent", itemID = waiting.itemID, quantity = 15, bag = 5}}
local location
ns.NetworkInventory.GetRequestSupplyLocation = function(request, remaining)
    assert(request == waiting and remaining == 15)
    return location
end
local beforeStaging = #staged
for _, region in ipairs({"bank", "mail", "warband"}) do
    location = region
    mailbox = false
    local storageAction = assert(followup.GetAction())
    assert(storageAction.phase == "retrieve-" .. region and storageAction.quantity == 15)
    local handled, reason = followup.Click(storageAction)
    if region == "bank" then
        assert(not handled and reason == "bank-restock-unavailable")
    else
        assert(handled and reason == storageAction.phase)
    end
    assert(#staged == beforeStaging)
    mailbox = true
    assert(not followup.AutoStageAtMailbox() and #staged == beforeStaging)
    assert(followup.GetAction().phase == storageAction.phase)
end
location, mailbox = "bank", false
local opened, inBags, inBank = false, 3, 50
local bankAction = assert(followup.GetAction())
local validateMove, moved, bankRuns
bankRuns = 0
local policyActor = "Player-100-002"
local offer = {kind = "bank", itemID = waiting.itemID, actorKey = policyActor, offerId = "bank-700",
    locationKey = "character-bank", qualified = true, unit = "item", bundleSize = 1, bundlePrice = 0}
ns.NetworkInventory.GetRequestCarriedCount = function(request)
    assert(request.id == waiting.id)
    return inBags
end
Flux = {
    Inventory = {
        IsBankOpen = function() return true end,
        IsBankLive = function() return opened end,
    },
    RestockPolicy = {
        GetActor = function() return policyActor end,
        GetAcquisitions = function(itemID, actorKey)
            assert(itemID == waiting.itemID and actorKey == policyActor)
            offer.availableUnits = inBank
            return {{kind = "vendor", itemID = itemID}, offer}
        end,
        ExecuteAcquisition = function(exact, quantity, validate)
            assert(exact == offer and validate(exact, quantity))
            bankRuns, validateMove, moved = bankRuns + 1, validate, quantity
            return true
        end,
    },
}
ok, reason = followup.Click(bankAction)
assert(not ok and reason == "bank-not-open" and bankRuns == 0,
    "an open cached bank view cannot authorize withdrawals")
opened, combat = true, true
ok, reason = followup.Click(bankAction)
assert(not ok and reason == "bank-withdraw-blocked" and bankRuns == 0)
combat = false
assert(followup.Click(bankAction) and moved == 12 and bankRuns == 1,
    "the pending button withdraws only the order shortage, ignoring vendor and permanent targets")
inBags = 13
assert(not validateMove(offer, 3) and validateMove(offer, 2), "live bag updates reduce the authorized withdrawal")
assert(not validateMove({kind = "bank", itemID = 701}, 1), "unrelated items are rejected")
opened = false
assert(not validateMove(offer, 1), "losing live bank access stops a pending move")
opened = true
waiting.status = "cancelled"
assert(not validateMove(offer, 1), "a cancelled request stops the restock session")
waiting.status, inBags, inBank = "requested", 3, 2
assert(followup.Click(bankAction) and moved == 2 and bankRuns == 2, "limited bank stock can be withdrawn in part")
inBank = 0
ok, reason = followup.Click(bankAction)
assert(not ok and reason == "bank-item-unavailable" and bankRuns == 2)
Flux, ns.NetworkInventory.GetRequestCarriedCount = nil, nil
location, mailbox = "warband", true
local warbandAction = assert(followup.GetAction())
warbandAvailable = false
assert(followup.GetAction().phase == "prepare-mail" and not followup.Click(warbandAction)
    and #staged == beforeStaging, "unsupported Warband hints do not advertise or run a withdrawal")
warbandAvailable = true
location, mailbox = "bags", false
assert(followup.GetAction().phase == "open-mailbox", "withdrawn materials send from carried bags")
local bagPrepares = 0
orders.PrepareMaterialInBags = function()
    bagPrepares = bagPrepares + 1
    assert(not followup.AutoPrepareInBags(), "bag preparation is serialized with mail actions")
    if bagPrepares == 1 then return true, nil, waiting.id end
    return false
end
combat = true
assert(not followup.AutoPrepareInBags() and bagPrepares == 0)
combat = false
assert(followup.AutoPrepareInBags() and followup.HasPendingMailPreparation()
    and followup.IsWaitingForMaterial(waiting.itemID) and #staged == beforeStaging)
mailbox = true
assert(not followup.AutoPrepareInBags() and bagPrepares == 1)
mailbox = false
assert(not followup.AutoPrepareInBags() and not followup.HasPendingMailPreparation() and bagPrepares == 2)
orders.PrepareMaterialInBags = nil
mailbox = true
local reagentAction = assert(followup.GetAction())
assert(reagentAction.phase == "prepare-mail" and reagentAction.identity == "carried-reagent")
local exact = options[999]
options[999] = nil
local wantsSplit = true
orders.GetMailOptions = function(id) return options[id], nil, wantsSplit end
local splitCalls = 0
orders.SplitForTrackedMail = function(id, preferExact)
    assert(id == waiting.id and preferExact == true)
    splitCalls = splitCalls + 1
    return true
end
combat = true
assert(not followup.AutoStageAtMailbox() and splitCalls == 0)
combat = false
options[999] = {{identity = "incomplete", itemID = waiting.itemID, quantity = 2}}
local splitIssued, splitReason = followup.AutoStageAtMailbox()
assert(splitIssued and splitReason == "mail-split-waiting" and splitCalls == 1 and #staged == beforeStaging
    and followup.IsWaitingForMaterial(waiting.itemID), "split the full order before sending a smaller stack")
options[999], wantsSplit = exact, false
assert(followup.AutoStageAtMailbox() and #staged == beforeStaging + 1 and splitCalls == 1)
assert(not followup.IsWaitingForMaterial(waiting.itemID))
local function checkStoppedMailFollowup()
    local stoppedDraft = itemOrder(1000, sender, recipient, 1)
    stoppedDraft.status, stoppedDraft.linkedJobID = "ready", 12
    stoppedDraft.mail = {state = "staged", liveDraft = true, quantity = 1, reference = "FL-NET-1000-1"}
    arrange(stoppedDraft)
    local oldAction = assert(followup.GetAction())
    assert(oldAction.phase == "send-mail")
    stoppedDraft.chainStopped = true

    local stoppedUncertain, stoppedSent, stoppedInbox = inbound(1005), inbound(1006), inbound(1007)
    stoppedUncertain.status, stoppedUncertain.nextActorKey, stoppedUncertain.mail.state = "ready", sender.key, "uncertain"
    stoppedUncertain.mail.reason, stoppedUncertain.mail.sendRequestedAt = "mail-draft-unresolved", now
    stoppedSent.mail.state, stoppedSent.mail.sentAt = "in-transit", now
    local stoppedUnsent = itemOrder(1008, sender, recipient, 1)
    for _, request in ipairs({stoppedUncertain, stoppedSent, stoppedInbox, stoppedUnsent}) do
        request.chainStopped, request.chainRootID = true, 12
    end

    local sent, recovered, picks = 0, 0, 0
    local send, recover = orders.SendPreparedMail, orders.RecoverUnsentMail
    local collect, verify = orders.CollectMail, orders.GetVerifiedInboxQuantity
    local location = ns.NetworkInventory.GetRequestSupplyLocation
    ns.NetworkInventory.GetRequestSupplyLocation = nil
    orders.SendPreparedMail = function() sent = sent + 1; return true end
    orders.RecoverUnsentMail = function() recovered = recovered + 1; return false end
    orders.CollectMail = function() picks = picks + 1; return false end
    orders.GetVerifiedInboxQuantity = function(id) return byID[id].quantity end
    assert(not followup.Click(oldAction) and sent == 0, "a previously displayed send cannot send after cancellation")

    arrange(stoppedDraft, stoppedUncertain, stoppedSent, stoppedInbox, stoppedUnsent)
    for _, actor in ipairs({sender, recipient}) do
        active, mailbox = actor, false
        assert(not followup.GetAction(), "cancellation hides mailbox and character handoff prompts")
        mailbox = true
        followup.AutoCollectAtMailbox(true)
        assert(not followup.GetAction() and not followup.AutoStageAtMailbox() and not followup.AutoCollectAtMailbox(),
            "cancellation hides mailbox actions and disarms new automatic mail work")
    end
    assert(sent == 0 and recovered == 0 and picks == 0 and stoppedDraft.mail.liveDraft
        and stoppedUncertain.mail.state == "uncertain" and stoppedSent.mail.state == "in-transit"
        and stoppedInbox.mail.state == "inbox", "cancelled shipment evidence is preserved")

    local outgoing = itemOrder(1014, sender, recipient, 1)
    options[outgoing.id] = {{identity = "unrelated-carried-stack", itemID = outgoing.itemID, quantity = 1}}
    orders.SendPreparedMail = function(id)
        assert(id == outgoing.id)
        sent = sent + 1
        return true
    end
    active = sender
    arrange(stoppedUncertain, outgoing)
    assert(followup.GetAction().orderID == outgoing.id and followup.AutoStageAtMailbox() and sent == 1,
        "a stopped ambiguous draft does not block unrelated outgoing mail")

    local unrelated = inbound(1009)
    active = recipient
    arrange(stoppedDraft, stoppedUncertain, stoppedSent, stoppedInbox, stoppedUnsent, unrelated)
    orders.CollectMail = function(id, reference)
        assert(id == unrelated.id and reference == unrelated.mail.reference)
        picks = picks + 1
        return true
    end
    local action = assert(followup.GetAction())
    assert(action.orderID == unrelated.id and action.phase == "collect-mail"
        and followup.AutoCollectAtMailbox() and picks == 1, "unrelated active deliveries still appear and collect")
    followup.AutoCollectAtMailbox(true)
    orders.SendPreparedMail, orders.RecoverUnsentMail = send, recover
    orders.CollectMail, orders.GetVerifiedInboxQuantity = collect, verify
    ns.NetworkInventory.GetRequestSupplyLocation = location
    active = sender
end
checkStoppedMailFollowup()
now = 300
local dust = itemOrder(1001, recipient, sender, 3)
local mote = itemOrder(1002, recipient, sender, 7)
mote.itemID, mote.createdAt = 701, 299
arrange(dust, mote)
local networkActions = followup.GetActions()
assert(#networkActions == 2 and networkActions[1].itemID == 700 and networkActions[2].itemID == 701
    and handoffTimers[#handoffTimers][1] == 29, "each item is listed and refresh is due at the first handoff expiry")
assert(followup.Click(networkActions[2]), "clicking a second handoff icon uses its own order")
now = 329
assert(#followup.GetActions() == 1 and followup.GetAction().itemID == 700 and not followup.Click(networkActions[2]),
    "an expired icon is removed while the other handoff remains")
local pendingMail = itemOrder(1003, sender, recipient, 7)
local craftOrder = itemOrder(1004, sender, recipient, 2)
craftOrder.kind, craftOrder.itemID = "craft", 702
options[1003] = {{identity = "stack-three", itemID = 700, quantity = 3}}
ns.NetworkInventory.GetRequestSupplyLocation = nil
arrange(pendingMail, craftOrder)
networkActions = followup.GetActions()
assert(#networkActions == 2 and networkActions[1].phase == "prepare-mail" and networkActions[1].quantity == 3
    and networkActions[1].pendingQuantity == 7 and networkActions[2].phase == "craft-order",
    "mail and craft have individual actions and the pending count covers the full order")
assert(followup.Click(networkActions[2]) and queued == craftOrder.id)

local ownBank = itemOrder(1010, sender, sender, 5)
ownBank.localRetrieval, ownBank.sourceLocation = true, "bank"
arrange(ownBank)
Flux = {
    Inventory = {IsBankLive = function() return true end},
    RestockPolicy = {
        GetActor = function() return policyActor end,
        GetAcquisitions = function() offer.availableUnits = 10; return {offer} end,
        ExecuteAcquisition = function(exact, quantity, validate)
            assert(exact == offer and quantity == 5 and validate(exact, quantity))
            moved = quantity
            return true
        end,
    },
}
ns.NetworkInventory.GetRequestCarriedCount = function() error("already-carried items do not cover a local pickup") end
local ownBankAction = assert(followup.GetAction())
assert(ownBankAction.phase == "retrieve-bank" and followup.Click(ownBankAction) and moved == 5)
Flux, ns.NetworkInventory.GetRequestCarriedCount = nil, nil

local selectedMailMatches = true
ns.NetworkInventory.ValidateLocalMailAttachment = function() return selectedMailMatches end
local ownMail = itemOrder(1011, sender, sender, 1)
ownMail.localRetrieval, ownMail.sourceLocation = true, "mail"
arrange(ownMail)
local take, movement, verifyMail = 0, false, {}
orders.ReconcileStorageRequests = function(location)
    assert(location == "mail")
    if movement then ownMail.status, ownMail.receivedQuantity = "complete", 1 end
end
local checkAlternatives, alternative = false, false
ns.NetworkInventory.FindLocalMailAttachment = function(actorKey, itemID, needed, storageOnly, accepts)
    assert(actorKey == sender.key and itemID == ownMail.itemID and needed == 1)
    if accepts then
        checkAlternatives = true
        assert(not accepts(4, "large") and accepts(1, "small"))
        if alternative then return {index = 3, slot = 2, count = 1, link = "small"} end
    end
    return {index = 2, slot = 2, count = 4, link = "large"}
end
C_Timer = {After = function(_, callback) verifyMail[#verifyMail + 1] = callback end}
TakeInboxItem = function(index, slot)
    assert(index == 3 and slot == 2)
    take = take + 1
end
mailbox = false
local ownMailAction = assert(followup.GetAction())
assert(ownMailAction.phase == "retrieve-mail" and not followup.Click(ownMailAction) and take == 0)
mailbox = true
selectedMailMatches = false
assert(not followup.Click(ownMailAction) and take == 0, "a changed ordinary selection never reaches native pickup")
selectedMailMatches = true
local oldQueue, oldLogistics = ns.Queue, ns.Logistics
local job = {rootRecipeId = 42, characterKey = sender.key}
ns.state.characterKey = sender.key
ns.Queue = {GetJob = function() return job end}
ns.Logistics = {CanTakeLinkedCraftMail = function(selectedJob, itemID, count, link)
    assert(selectedJob == job and itemID == ownMail.itemID and link == (count == 4 and "large" or "small"))
    return count == 1
end}
ownMail.linkedJobID = 555
ownMailAction = assert(followup.GetAction())
assert(not followup.Click(ownMailAction) and take == 0 and checkAlternatives,
    "a provider that cannot find a fitting alternative never dispatches the rejected stack")
alternative = true
assert(followup.Click(ownMailAction) and take == 1 and ownMail.status == "requested")
ns.Queue, ns.Logistics, ownMail.linkedJobID, ns.state.characterKey = oldQueue, oldLogistics, nil, nil
assert(not followup.Click(ownMailAction) and take == 1, "busy native mail never dispatches twice")
movement = true
verifyMail[1]()
assert(ownMail.status == "complete" and not followup.GetAction() and take == 1)

local mixed = itemOrder(1012, sender, recipient, 9)
mixed.accountQuantity, mixed.sourceLocation = 9, "bags-bank"
arrange(mixed)
verifyMail = {}
local availableToSend = 6
ns.NetworkInventory.GetRequestCarriedCount = function() return availableToSend end
ns.NetworkInventory.GetRequestSupplyLocation = function() return availableToSend < 9 and "mail" or "bags" end
ns.NetworkInventory.FindLocalMailAttachment = function(actorKey, itemID, needed, storageOnly)
    assert(actorKey == sender.key and itemID == mixed.itemID and needed == 3 and storageOnly == true)
    return {index = 3, slot = 2, count = 3, storageID = "mixed-storage"}
end
options[mixed.id] = {{identity = "carried-mixed-stock", itemID = mixed.itemID, quantity = 9}}
local gather = assert(followup.GetAction())
local storageBusy, hasStorage, supplyWakes, managedTakes = true, false, 0, 0
ns.MailStorage = {
    IsBusy = function() return storageBusy end,
    HasCollectibleStock = function() return hasStorage end,
    WakeSupplyCollection = function() supplyWakes = supplyWakes + 1 end,
    TakeForSupply = function(attachment)
        if attachment.storageID ~= "mixed-storage" then return end
        managedTakes = managedTakes + 1
        TakeInboxItem(attachment.index, attachment.slot)
        return true
    end,
}
assert(not followup.CollectStorageSupply() and take == 1, "an active storage operation owns the mailbox")
storageBusy = false
local getOpen = orders.GetOpen
orders.GetOpen = function() error("storage pickup must not build the unfiltered order list") end
assert(not followup.CollectStorageSupply() and take == 1, "an empty storage inbox does not look up orders")
hasStorage = true
orders.GetStorageSupplyCandidates = function(active)
    assert(active.key == sender.key)
    return {mixed}, orders.GetRevision()
end
local managedPickup = ns.MailStorage.TakeForSupply
ns.MailStorage.TakeForSupply = function() return nil end
assert(not followup.CollectStorageSupply() and take == 1, "an unqualified managed selection never falls back to native pickup")
ns.MailStorage.TakeForSupply = managedPickup
assert(gather.phase == "retrieve-mail" and followup.CollectStorageSupply() and take == 2 and managedTakes == 1
    and mixed.status == "requested" and not mixed.receivedQuantity,
    "a mixed account source automatically collects its requested storage materials before creating outgoing mail")
assert(followup.IsLocalMailPickupPending() and followup.CollectStorageSupply() and take == 2,
    "wait for the existing receipt before issuing another attachment command")
availableToSend = 9
verifyMail[1]()
orders.GetOpen, orders.GetStorageSupplyCandidates = getOpen, nil
assert(not followup.IsLocalMailPickupPending() and followup.GetAction().phase == "prepare-mail" and supplyWakes == 1,
    "the verified source pickup wakes storage immediately and releases the account request")
ns.MailStorage = nil
do
    local oldNetwork, oldTake = ns.Network, TakeInboxItem
    local oldLiveCount, oldReservations = ns.NetworkInventory.GetLiveLocationCount, orders.GetSupplyReservations
    local oldMark = orders.MarkSourceMailWork
    local reagent = itemOrder(1014, sender, recipient, 2)
    reagent.chainRootID, reagent.sourceLocation = reagent.id, "bags"
    arrange(reagent)
    local held, carried, gathered = 3, 10, 0
    local marked
    local callbacks = {}
    ns.Network = {SupplyStockKey = function() return "reserved-mail-reagent" end}
    orders.GetSupplyReservations = function() return {["reserved-mail-reagent"] = held} end
    orders.MarkSourceMailWork = function(id)
        assert(id == reagent.id and gathered == 1, "mark only after native submission")
        marked = id
    end
    ns.NetworkInventory.GetLiveLocationCount = function(actorKey, location, itemID)
        assert(actorKey == sender.key and location == "mail" and itemID == reagent.itemID)
        return 5
    end
    ns.NetworkInventory.GetRequestCarriedCount = function() return carried end
    ns.NetworkInventory.GetRequestSupplyLocation = function() return "bags" end
    ns.NetworkInventory.FindLocalMailAttachment = function(actorKey, itemID, needed)
        assert(actorKey == sender.key and itemID == reagent.itemID and needed == 2)
        return {index = 3, slot = 2, count = 5}
    end
    C_Timer = {After = function(_, callback) callbacks[#callbacks + 1] = callback end}
    TakeInboxItem = function(index, slot)
        assert(index == 3 and slot == 2)
        gathered = gathered + 1
    end
    options[reagent.id] = {{identity = "carried-reagent", itemID = reagent.itemID, quantity = 2}}
    assert(followup.GetAction().phase == "prepare-mail", "leaving a reserved mail attachment untouched")
    held = 0
    assert(followup.GetAction().phase == "retrieve-mail" and followup.AutoStageAtMailbox() and gathered == 1,
        "collecting an unreserved reagent from mail before staging bags for a waiting craft")
    carried = carried + 5
    callbacks[1]()
    assert(followup.GetAction().phase == "prepare-mail" and gathered == 1 and marked == reagent.id
        and followup.HasSourceMailWork(reagent.id),
        "verified pickup covers the requested amount without claiming another attachment")
    ns.Network, TakeInboxItem = oldNetwork, oldTake
    ns.NetworkInventory.GetLiveLocationCount, orders.GetSupplyReservations = oldLiveCount, oldReservations
    orders.MarkSourceMailWork = oldMark
end
local procParcel = itemOrder(1013, sender, recipient, 2)
procParcel.procurementReceiptID = "purchase:4"
options[procParcel.id] = {{identity = "procurement-stack", itemID = procParcel.itemID, quantity = 2}}
arrange(procParcel)
orders.SendPreparedMail = nil
ns.NetworkInventory.GetRequestSupplyLocation = function() error("procurement cannot substitute stored stock") end
local workerGroup, workerStopped = "Restock", nil
Flux = {Mail = {GetJobGroup = function() return workerGroup end, OnJobStateChanged = function() end}}
hooksecurefunc = function(mail, method, callback)
    assert(mail == Flux.Mail and method == "OnJobStateChanged")
    workerStopped = callback
end
local resumeSend
C_Timer = {After = function(delay, callback) if delay == 0 then resumeSend = callback end end}
local previousStaged = #staged
assert(not followup.AutoStageAtMailbox() and #staged == previousStaged and workerStopped
    and followup.IsWaitingForMaterial(procParcel.itemID),
    "a procurement parcel waits while the flux mail worker retrieves auction purchases")
workerGroup = nil
workerStopped(false)
assert(resumeSend and #staged == previousStaged, "the worker releases before sending starts")
resumeSend()
assert(#staged == previousStaged + 1 and staged[#staged] == procParcel.id
    and not followup.IsWaitingForMaterial(procParcel.itemID),
    "a stopped collection worker wakes automatic procurement mailing")
Flux, hooksecurefunc = nil, nil

local function runBatchFollowupCases()
    local leader = itemOrder(1020, sender, recipient, 20)
    local member = itemOrder(1021, sender, recipient, 3)
    local missing = itemOrder(1022, sender, recipient, 10)
    local ready = itemOrder(1023, sender, recipient, 4)
    member.itemID, missing.itemID, ready.itemID = 701, 702, 703
    for _, parcel in ipairs({leader, member, missing, ready}) do
        parcel.procurementReceiptID, parcel.status = "receipt-" .. parcel.id, "ready"
    end
    local subject, nextSubject = "FL-NET-1020-1", "FL-NET-1023-1"
    local function stage(parcel, batch, reference)
        parcel.mail = {batchID = batch and batch.id, kind = "material", state = "staged", itemID = parcel.itemID,
            quantity = parcel.quantity, identity = "stack-" .. parcel.id, reference = reference,
            sender = sender.key, recipient = recipient.key, liveDraft = true}
    end
    stage(leader, leader, subject)
    stage(member, leader, subject)
    active, mailbox = sender, true
    arrange(member, leader, missing, ready)
    orders.GetMailOptions = function(id)
        if id == missing.id then return {}, nil, true end
        assert(id == ready.id)
        return {{identity = "stack-" .. ready.id, itemID = ready.itemID, quantity = ready.quantity}}
    end
    orders.SplitForTrackedMail = function()
        error("a later exact stack can stage before an unavailable procurement stack splits")
    end
    orders.PrepareTrackedMail = function(id, identity)
        assert(id == ready.id and identity == "stack-" .. ready.id)
        stage(ready, nil, nextSubject)
        revision = revision + 1
        return ready
    end
    local sends = {}
    function orders.SendPreparedMail(id, reference)
        assert(id == leader.id and reference == subject or id == ready.id and reference == nextSubject)
        sends[#sends + 1] = id
        return true, "mail-send-pending"
    end
    local function confirmSend(parcel)
        parcel.mail.state, parcel.mail.sentAt, parcel.mail.liveDraft = "in-transit", now, false
        parcel.status, parcel.nextActorKey = "sent", recipient.key
    end
    local actions = followup.GetActions()
    for _, action in ipairs(actions) do
        assert(action.orderID ~= member.id, "the sender sees a single action for a staged envelope")
    end
    assert(actions[1].orderID == leader.id and actions[1].phase == "send-mail")
    assert(followup.AutoStageAtMailbox() and #sends == 1 and sends[1] == leader.id)
    leader.mail.sendPending, member.mail.sendPending = true, true
    assert(not followup.AutoStageAtMailbox() and #sends == 1, "wait for the first native send acknowledgement")
    leader.mail.sendPending, member.mail.sendPending = nil, nil
    confirmSend(leader)
    confirmSend(member)
    revision = revision + 1
    assert(followup.AutoStageAtMailbox() and #sends == 2 and sends[2] == ready.id,
        "the next ready parcel stages before a split, even while the first envelope is in transit")

    confirmSend(ready)
    active = recipient
    arrange(member, leader, ready)
    local verified = {[leader.id] = leader.quantity}
    orders.GetVerifiedInboxQuantity = function(id) return verified[id] or 0 end
    local incoming = followup.GetIncoming()
    assert(not incoming[leader.itemID] and incoming[member.itemID] == member.quantity)
    verified[leader.id] = nil
    incoming = followup.GetIncoming()
    assert(not incoming[leader.itemID] and incoming[member.itemID] == member.quantity,
        "observing one attachment leaves the other attachment in the incoming count")
    verified[leader.id], verified[member.id] = leader.quantity, member.quantity
    verified[ready.id] = ready.quantity
    local pickups, batchPickups = {}, 0
    local delayed = {}
    local previousTimer = C_Timer
    C_Timer = {After = function(delay) delayed[#delayed + 1] = delay end}
    orders.CollectMailBatch = function(id, reference)
        assert(id == member.id and reference == subject)
        batchPickups = batchPickups + 1
        if batchPickups == 2 then return false, "mail-batch-unavailable" end
        assert(batchPickups == 1 and not followup.AutoCollectAtMailbox(),
            "a synchronous wake cannot issue another pickup")
        leader.mail.state, member.mail.state = "inbox", "inbox"
        leader.mail.collectingAt, member.mail.collectingAt = now, now
        return true
    end
    orders.CollectMail = function(id, reference)
        assert(id == member.id and reference == subject or id == ready.id and reference == nextSubject)
        local parcel = assert(byID[id])
        pickups[#pickups + 1] = id
        parcel.mail.collectingAt = now
        return true
    end
    local function confirmPickup(parcel)
        parcel.mail.state, parcel.mail.collectingAt = "collected", nil
        parcel.status, parcel.receivedQuantity = "complete", parcel.quantity
    end
    followup.AutoCollectAtMailbox(true)
    assert(followup.AutoCollectAtMailbox() and batchPickups == 1 and #pickups == 0)
    assert(followup.AutoCollectAtMailbox() and batchPickups == 1 and #pickups == 0,
        "the open mailbox cannot issue an overlapping pickup while the native batch is pending")
    confirmPickup(leader)
    member.mail.collectingAt = nil
    assert(followup.AutoCollectAtMailbox() and batchPickups == 2 and #pickups == 1 and pickups[1] == member.id,
        "confirmed partial collection can immediately fall back to the final attachment")
    assert(followup.AutoCollectAtMailbox() and #pickups == 1, "the fallback still waits for native acknowledgement")
    confirmPickup(member)
    assert(followup.AutoCollectAtMailbox() and #pickups == 2 and pickups[2] == ready.id and #delayed == 0,
        "the next envelope follows the exact confirmation without waiting for a retry timer")
    confirmPickup(ready)
    assert(not followup.AutoCollectAtMailbox() and #pickups == 2)
    C_Timer = previousTimer
end

runBatchFollowupCases()

do
    local backlog, checks, wakes = {}, {}, {}
    for index = 1, 6 do
        local parcel = inbound(1100 + index)
        parcel.mail.state = "in-transit"
        backlog[index] = parcel
    end
    arrange((table.unpack or unpack)(backlog))
    active, mailbox = recipient, true
    followup.AutoCollectAtMailbox(true)
    local waitingForNative, pickups = true, 0
    local previousMail = C_Mail
    C_Mail = {IsCommandPending = function() return waitingForNative end}
    C_Timer = {After = function(delay, callback) wakes[#wakes + 1] = {delay, callback} end}
    orders.GetVerifiedInboxQuantity = function(id)
        checks[#checks + 1] = id
        return id == backlog[6].id and backlog[6].quantity or 0
    end
    orders.CollectMail = function(id)
        assert(id == backlog[6].id and not waitingForNative)
        backlog[6].mail.collectingAt = now
        pickups = pickups + 1
        return true
    end
    assert(not followup.AutoCollectAtMailbox() and #checks == 0 and #wakes == 1 and wakes[1][1] <= 0.05,
        "a native command keeps the next pickup idle and schedules a short readiness retry")
    waitingForNative = false
    wakes[1][2]()
    assert(#checks == 4 and pickups == 0 and #wakes == 2 and wakes[2][1] == 0,
        "a bounded scan continues with the unseen envelopes on the next frame")
    wakes[2][2]()
    assert(#checks == 6 and checks[5] == backlog[5].id and checks[6] == backlog[6].id and pickups == 1)
    assert(followup.AutoCollectAtMailbox() and #checks == 6 and pickups == 1,
        "a live pickup holds control without rescanning the previous envelope candidates")
    followup.AutoCollectAtMailbox(true)
    C_Mail = previousMail

    local paced = inbound(1199)
    paced.mail.state = "inbox"
    arrange(paced)
    local previousFlux, delay = Flux, 0.75
    Flux = {Mail = {GetPickupDelay = function() return delay end}}
    wakes, pickups = {}, 0
    orders.CollectMail = function(id)
        assert(id == paced.id and delay == 0)
        paced.mail.collectingAt = now
        pickups = pickups + 1
        return true
    end
    assert(not followup.AutoCollectAtMailbox() and not followup.AutoCollectAtMailbox())
    assert(#wakes == 1 and wakes[1][1] == 0.75 and pickups == 0,
        "an opening-speed wait coalesces repeated updates without consuming retry attempts")
    delay = 0
    wakes[1][2]()
    assert(pickups == 1, "the paced shipment pickup runs as soon as the delay clears")
    followup.AutoCollectAtMailbox(true)
    Flux = previousFlux
end

do
    local request = itemOrder(1200, sender, recipient)
    request.kind, request.accountCraft, request.recipeId = "craft", true, 3839
    arrange(request)
    active, mailbox = sender, false
    ns.enchantingTarget = "retail"
    local opened = 0
    orders.QueueCraft = function(id)
        assert(id == request.id)
        return nil, "manual-craft"
    end
    ns.Clients = {OpenNetworkCraftRecipe = function(order)
        assert(order == request)
        opened = opened + 1
        return true
    end}
    local pending = assert(followup.GetAction())
    assert(pending.phase == "craft-order" and followup.Click(pending) and opened == 1,
        "Retail craft requests hand off to the observed native recipe")
    request.accountCraft = nil
    assert(not followup.Click(pending) and opened == 1, "the fallback applies only to registered account craft requests")
end

TakeInboxItem = nil
C_Timer = nil
do
    local final = actor("final-pve", "Final", "PvE")
    local intermediate = actor("intermediate-pve", "Intermediate", "PvE")
    local supplier = actor("supplier-pve", "Supplier", "PvE")
    for _, character in ipairs({final, intermediate, supplier}) do actors[character.key] = character end
    ns.NetworkInventory.GetRequestSupplyLocation = nil

    active, mailbox, now = sender, false, 5000
    local readyForFinal = itemOrder(1220, sender, final, 1)
    readyForFinal.linkedJobID, readyForFinal.chainRootID = 10, 1220
    readyForFinal.status, readyForFinal.nextActorKey = "sent", final.key
    readyForFinal.mail = {state = "in-transit", reference = "FL-NET-1220-1", quantity = 1, sentAt = now}

    local anotherQueueSupply = itemOrder(1221, supplier, recipient, 4)
    anotherQueueSupply.linkedJobID, anotherQueueSupply.chainRootID, anotherQueueSupply.createdAt = 20, 1221, 100
    anotherQueueSupply.itemID, anotherQueueSupply.sourceLocation = 13465, "bags"

    local finalStep = itemOrder(1222, final, recipient, 1)
    finalStep.kind, finalStep.accountCraft, finalStep.itemID = "craft", true, 13446

    arrange(readyForFinal, finalStep)
    local premature = assert(followup.GetAction())
    assert(premature.actorKey == final.key, "a posted parcel can route to the final crafter when there is no upstream work")
    -- Reuse the published revision to verify the click also checks priority,
    -- independently of the ordinary stale-order revision check.
    open[#open + 1], byID[anotherQueueSupply.id] = anotherQueueSupply, anotherQueueSupply
    local actions, workflowStage = followup.GetActions()
    local nextAction = assert(actions[1])
    assert(nextAction.orderID == anotherQueueSupply.id and nextAction.phase == "log-out"
        and nextAction.actorKey == supplier.key and workflowStage == "supply"
        and nextAction.workflowStage == workflowStage and not nextAction.expiresAt,
        "an older unsent material from a different queued job takes precedence over the fresh final-crafter handoff")
    assert(not followup.Click(premature), "a previously visible final-crafter reminder cannot bypass outstanding alt mail")
    active = final
    arrange(finalStep)
    local staleLocalCraft = assert(followup.GetAction())
    assert(staleLocalCraft.phase == "craft-order")
    open[#open + 1], byID[anotherQueueSupply.id] = anotherQueueSupply, anotherQueueSupply
    assert(followup.GetAction().actorKey == supplier.key and not followup.Click(staleLocalCraft),
        "a local final craft cannot bypass the account's unsent queued materials")

    local prerequisite = itemOrder(1223, intermediate, final, 2)
    prerequisite.kind, prerequisite.itemID, prerequisite.createdAt = "craft", 6370, 100
    prerequisite.linkedJobID, prerequisite.chainRootID = 10, 1223
    local raw = itemOrder(1224, supplier, intermediate, 4)
    raw.itemID, raw.chainRootID, raw.parentOrderID = 6358, prerequisite.id, prerequisite.id
    prerequisite.dependencyIDs = {raw.id}
    prerequisite.waitingForMaterials, prerequisite.nextActorKey = true, nil
    local foreign = itemOrder(1219, otherWorld, final)
    foreign.linkedJobID, foreign.chainRootID = 10, 1219

    active = supplier
    arrange(readyForFinal, finalStep, prerequisite, foreign, raw)
    nextAction = assert(followup.GetAction())
    assert(nextAction.orderID == raw.id and nextAction.phase == "open-mailbox",
        "the actor already logged in sends the prerequisite's raw materials before switching to any crafter")
    raw.status, raw.nextActorKey = "sent", intermediate.key
    raw.mail = {state = "in-transit", reference = "FL-NET-1224-1", quantity = 4, sentAt = now}
    arrange(readyForFinal, finalStep, prerequisite, foreign, raw)
    nextAction = assert(followup.GetAction())
    assert(nextAction.orderID == raw.id and nextAction.actorKey == intermediate.key
        and nextAction.workflowStage == "prerequisite" and not nextAction.expiresAt,
        "the prerequisite crafter collects its own reagents before the final crafter collects finished supplies")

    active = sender
    prerequisite.waitingForMaterials, prerequisite.nextActorKey = nil, intermediate.key
    arrange(readyForFinal, finalStep, prerequisite, foreign)
    nextAction = assert(followup.GetAction())
    assert(nextAction.orderID == prerequisite.id and nextAction.actorKey == intermediate.key
        and nextAction.workflowStage == "prerequisite" and not nextAction.expiresAt,
        "the outstanding prerequisite craft wins over a fresh final handoff, even after its creation reminder aged out")
    active = intermediate
    prerequisite.sourceQueueID = 30
    actions, workflowStage = followup.GetActions()
    assert(#actions == 0 and workflowStage == "prerequisite",
        "the craft provider can offer the queued prerequisite without an inert character action or a final handoff")
    prerequisite.status = "ready"
    nextAction = assert(followup.GetAction())
    assert(nextAction.orderID == prerequisite.id and nextAction.phase == "open-mailbox",
        "the prerequisite's produced item still needs mailing before the final craft")

    prerequisite.status, prerequisite.nextActorKey = "sent", final.key
    prerequisite.mail = {state = "in-transit", reference = "FL-NET-1223-1", quantity = 2, sentAt = now}
    arrange(readyForFinal, finalStep, prerequisite, foreign)
    nextAction = assert(followup.GetAction())
    assert(nextAction.actorKey == final.key and nextAction.phase == "log-out"
        and not nextAction.workflowStage and nextAction.expiresAt == now + 30,
        "confirmed prerequisite delivery releases the final crafter handoff and ignores a different ruleset")
    now = now + 30
    assert(not followup.GetAction() and not followup.Click(nextAction),
        "the completed supply route preserves the final recipient's ordinary handoff expiry")
    arrange(readyForFinal, finalStep, prerequisite)
    active = otherWorld
    assert(not followup.GetAction(), "queued work from a foreign world cannot route the current character")
end
C_Timer, Logout, GetServerTime, ChatFrame_OpenChat, ChatFrameUtil = nil, nil, nil, nil, nil
GameMenuFrame, GameMenuFrame_Show, ShowUIPanel = nil, nil, nil

do
    local otherRecipient = actor("other-recipient", "Other", "PvE")
    actors[otherRecipient.key] = otherRecipient
    active, mailbox = sender, true
    GetServerTime = function() return now end
    followup.AutoStageAtMailbox(true)
    local draftIDs, sends, wakes = {}, {}, {}
    C_Timer = {After = function(delay, callback) wakes[#wakes + 1] = {delay, callback} end}
    orders.GetMailOptions = function(id)
        local order = byID[id]
        return {{identity = "stack-" .. id, itemID = order.itemID, quantity = order.quantity}}
    end
    orders.PrepareTrackedMail = function(id, identity)
        local order = byID[id]
        draftIDs[#draftIDs + 1] = id
        order.status = "ready"
        order.mail = {state = "staged", liveDraft = true, reference = "FL-NET-" .. id .. "-1",
            quantity = order.quantity, identity = identity}
        revision = revision + 1
        return order
    end
    orders.SendPreparedMail = function(id)
        local order = byID[id]
        sends[#sends + 1] = id
        order.mail.state, order.mail.sentAt = "in-transit", now
        order.status, order.nextActorKey = "sent", order.requesterKey
        revision = revision + 1
        return true
    end

    local shipped = itemOrder(1230, sender, recipient, 2)
    local inMailbox = itemOrder(1231, sender, recipient, 3)
    shipped.chainRootID, inMailbox.chainRootID, inMailbox.itemID = 800, 800, 701
    local carried, takes = 0, 0
    ns.NetworkInventory.GetRequestSupplyLocation = function(order)
        return order.id == inMailbox.id and carried == 0 and "mail" or "bags"
    end
    ns.NetworkInventory.GetRequestCarriedCount = function() return carried end
    ns.NetworkInventory.FindLocalMailAttachment = function(key, itemID, needed)
        assert(key == sender.key and itemID == inMailbox.itemID and needed == 3)
        return {index = 1, slot = 2, count = 3}
    end
    TakeInboxItem = function(index, slot)
        assert(index == 1 and slot == 2)
        carried, takes = 3, takes + 1
    end
    arrange(shipped, inMailbox)
    assert(followup.AutoStageAtMailbox() and takes == 1 and #draftIDs == 0,
        "live inbox stock joins its recipient's carried supplies before drafting")
    assert(followup.AutoStageAtMailbox() and sends[1] == shipped.id)

    local waiting = itemOrder(1232, sender, recipient, 2)
    local unrelated = itemOrder(1233, sender, otherRecipient, 2)
    ns.Procurement = {GetMailboxSupplyRecipients = function() return {[recipient.key] = true} end}
    arrange(waiting, unrelated)
    wakes = {}
    assert(followup.AutoStageAtMailbox() and sends[2] == unrelated.id and waiting.status == "requested",
        "the visible invoice delays only mail for the same recipient")
    assert(not followup.AutoStageAtMailbox() and #wakes == 1 and wakes[1][1] == 2)
    wakes[1][2]()
    assert(sends[3] == waiting.id, "an uncollected invoice cannot block carried supplies indefinitely")
    TakeInboxItem, C_Timer, GetServerTime = nil, nil, nil
end

do
    local isolated = {state = {ready = true, db = {}}, NetworkInventory = {
        GetCurrentActor = function() return sender end,
        GetActor = function(key) return actors[key] end,
    }}
    for _, module in ipairs({"NetworkOrders", "NetworkFollowup"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", isolated)
    end
    local liveOrders, liveFollowup = isolated.NetworkOrders, isolated.NetworkFollowup
    local scope = liveOrders.GetScope(sender)
    local journal = {}
    local worldData = {orders = journal, revision = 2}
    isolated.state.db.networkOrders = {schema = 1, worlds = {[scope] = worldData}}
    local function shipment(id, source, receiver, state)
        return {id = id, kind = "item", status = "sent", quantity = 1, sourceKey = source,
            requesterKey = receiver, mail = {state = state, reference = "projected-" .. id, sentAt = 1}}
    end
    journal[9] = shipment(9, recipient.key, sender.key, "in-transit")
    journal[2] = shipment(2, sender.key, recipient.key, "in-transit")
    journal[7] = shipment(7, recipient.key, "third", "in-transit")
    journal[4] = itemOrder(4, sender, recipient)
    journal.legacy = false
    local rows = liveOrders.GetOpenMailboxOrders(sender.key)
    assert(#rows == 2 and rows[1].id == 2 and rows[2].id == 9,
        "the mailbox projects only open shipment participants in existing ID order")
    assert(rows[1].mail ~= journal[2].mail and rows[1].mail.sendPending == false,
        "the private send decoration survives scoped projection")

    local reads = {}
    liveOrders.HasMailTransport = function() return true end
    liveOrders.InspectMail = function(id, reference) reads[#reads + 1] = {id, reference} end
    local legacyOpen = liveOrders.GetOpen
    liveOrders.GetOpen = function() error("reconciliation should use its mailbox order projection") end
    local wasOpen = mailbox
    mailbox = true
    assert(not liveFollowup.ReconcileMailbox() and #reads == 2 and reads[1][1] == 2 and reads[2][1] == 9
        and reads[1][2] == "projected-2" and reads[2][2] == "projected-9",
        "bounded reconciliation still inspects the exact sorted references")
    mailbox = wasOpen
    liveOrders.GetOpen = legacyOpen

    journal.duplicate = shipment(2, recipient.key, sender.key, "in-transit")
    journal.duplicate.mail.reference = "alternate-2"
    local legacyRows, fallbackRows = liveOrders.GetOpen(), liveOrders.GetOpenMailboxOrders(sender.key)
    assert(#legacyRows == #fallbackRows)
    for index, legacy in ipairs(legacyRows) do
        local fallback = fallbackRows[index]
        assert(legacy.id == fallback.id and (not legacy.mail or legacy.mail.reference == fallback.mail.reference),
            "legacy tie order keeps its full projection")
    end
end

do
    active, mailbox, combat = sender, true, false
    local oldRecipient = recipient.mailRecipient
    recipient.mailRecipient = "Recipient"
    local openWave = itemOrder(2000, sender, recipient, 190)
    openWave.sourceLocation, openWave.accountQuantity = "mail", 190
    local prepared, free, stacks = 0, 7, {}
    ns.Clients = {GetGenericFreeSlots = function() return free end}
    ns.Procurement = nil
    ns.MailStorage = {Recipients = function()
        return {{name = "Recipient", eligible = true, sameAccount = true}}
    end}
    ns.NetworkInventory.GetRequestSupplyLocation = function() return "mail" end
    ns.NetworkInventory.GetRequestCarriedCount = function() return #stacks * 5 end
    ns.NetworkInventory.FindLocalMailAttachment = function() end
    orders.GetMailOptions = function(id)
        assert(id == openWave.id)
        return stacks
    end
    orders.GetMailAttachmentLimit = function() return 12 end
    orders.PrepareTrackedMail = function(id, identity)
        assert(id == openWave.id and identity == stacks[1].identity)
        prepared = prepared + 1
        openWave.status = "ready"
        openWave.mail = {state = "staged", quantity = 5, identity = identity, reference = "FL-NET-2000-1"}
        revision = revision + 1
        return openWave
    end
    orders.SendPreparedMail = nil
    arrange(openWave)
    for n = 1, 11 do stacks[n] = {identity = "mail-wave-" .. n, itemID = openWave.itemID, quantity = 5} end
    assert(not followup.AutoStageAtMailbox() and prepared == 0,
        "an ordinary stock request fills its next envelope while space remains")
    stacks[12] = {identity = "mail-wave-12", itemID = openWave.itemID, quantity = 5}
    assert(followup.AutoStageAtMailbox() and prepared == 1,
        "the full envelope stages immediately with 130 requested units still in the mailbox")
    openWave.status, openWave.mail, free, stacks[12] = "requested", nil, 0, nil
    arrange(openWave)
    assert(followup.AutoStageAtMailbox() and prepared == 2,
        "a cramped bag can send the carried partial wave to reopen intake")
    recipient.mailRecipient = oldRecipient
end

do
    active, mailbox, combat = sender, true, false
    followup.AutoStageAtMailbox(true)
    local wanted, alternate = "item:700:0:1", "item:700:0:2"
    GetServerTime = function() return now end
    orders.GetStockHandoffAt = function() return now end
    local exact = itemOrder(10201, sender, sender, 2)
    exact.localRetrieval, exact.sourceLocation, exact.requestedIdentity = true, "mail", wanted
    arrange(exact)
    local selected, takes = alternate, 0
    orders.ReconcileStorageRequests = function(location) assert(location == "mail") end
    ns.NetworkInventory.GetLocalPickupCount = function(actorKey, location, itemID, requestedIdentity)
        assert(actorKey == sender.key and location == "bags" and itemID == exact.itemID and requestedIdentity == wanted)
        return 0
    end
    ns.NetworkInventory.FindLocalMailAttachment = function(actorKey, itemID, quantity, storageOnly, accepts, requestedIdentity)
        assert(actorKey == sender.key and itemID == exact.itemID and quantity == 2
            and not storageOnly and not accepts and requestedIdentity == wanted)
        return {index = 2, slot = 4, count = 2, link = selected}
    end
    ns.NetworkInventory.ValidateLocalMailAttachment = function(attachment) return attachment.link == wanted end
    GetInboxItemLink = function() return selected end
    TakeInboxItem = function(row, slot) assert(row == 2 and slot == 4); takes = takes + 1 end
    C_Timer = {After = function() end}
    Flux = {AcquisitionCosts = {GetIdentity = function(link) return link end}}
    local action = assert(followup.GetAction())
    assert(action.phase == "retrieve-mail" and action.requestedIdentity == wanted)
    assert(not followup.Click(action) and takes == 0, "an ID-only companion result cannot collect a different variant")
    selected = nil
    assert(not followup.Click(action) and takes == 0, "a linkless record cannot be collected for an exact request")
    selected = wanted
    exact.requestedIdentity = alternate
    assert(not followup.Click(action) and takes == 0, "a stale action cannot collect a different requested variant")
    exact.requestedIdentity = wanted
    assert(followup.Click(action) and takes == 1, "the exact attachment is dispatched once")
    followup.AutoStageAtMailbox(true)
    local stored = 0
    ns.MailStorage = {TakeForSupply = function(attachment)
        assert(attachment.identity == wanted and attachment.link == wanted)
        stored = stored + 1
        return true
    end}
    assert(followup.Click(action) and stored == 1 and takes == 1,
        "a managed parcel discovered in ordinary mail receives the exact identity at execution")
    ns.MailStorage = nil
    followup.AutoStageAtMailbox(true)

    exact.sourceLocation = "bank"
    arrange(exact)
    orders.ReconcileStorageRequests = function(location) assert(location == "bank") end
    ns.NetworkInventory.GetLocalPickupCount = function(_, _, itemID, requestedIdentity)
        assert(itemID == exact.itemID and requestedIdentity == wanted)
        return 2
    end
    Flux.Inventory = {IsBankLive = function() return true end}
    local moves, offeredIdentity = 0, nil
    Flux.RestockPolicy = {
        GetActor = function() return "native-sender" end,
        GetAcquisitions = function(itemID, actorKey, requestedIdentity)
            assert(itemID == exact.itemID and actorKey == "native-sender" and requestedIdentity == wanted)
            return {{kind = "bank", itemID = itemID, actorKey = actorKey, qualified = true, unit = "item",
                bundleSize = 1, bundlePrice = 0, availableUnits = 2, requestedIdentity = offeredIdentity}}
        end,
        ExecuteAcquisition = function(offer, units, validate)
            offer.requestedIdentity = alternate
            assert(not validate(offer, units), "revalidate the exact restriction at physical dispatch")
            offer.requestedIdentity = wanted
            assert(validate(offer, units))
            moves = moves + 1
            return true
        end,
    }
    action = assert(followup.GetAction())
    assert(action.phase == "retrieve-bank" and not followup.Click(action) and moves == 0,
        "an older ID-only bank owner cannot issue an exact-variant withdrawal")
    offeredIdentity = wanted
    assert(followup.Click(action) and moves == 1)
end

print("Network sender and receiver follow-up, native draft ownership and exact mailbox actions passed")
