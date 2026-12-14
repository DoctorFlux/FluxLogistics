local _, FC = ...
local Followup = {}
FC.NetworkFollowup = Followup

local priority = { ["send-mail"] = 1, ["collect-mail"] = 2, ["prepare-mail"] = 3,
    ["check-mail"] = 4, ["craft-order"] = 5, ["open-mailbox"] = 6,
    ["retrieve-bank"] = 7, ["retrieve-mail"] = 7, ["retrieve-warband"] = 7 }
local workflowStages = {"supply", "prerequisite"}
local retrievalPhase = {bank = "retrieve-bank", mail = "retrieve-mail", warband = "retrieve-warband"}
local retrievalLocation = {["retrieve-bank"] = "bank", ["retrieve-mail"] = "mail", ["retrieve-warband"] = "warband"}
local settledMail = { failed = true, collected = true, ["return-collected"] = true }
local MAIL_INSPECTIONS_PER_UPDATE = 4
local HANDOFF_SECONDS = 30
local MAILBOX_ACTION_LIMIT = 8
local mailboxPhases = {"send-mail", "collect-mail", "check-mail", "retrieve-mail", "prepare-mail"}
local handoffWake
local staging
local autoSendAttempts, autoSendRetries = {}, {}
local MAIL_RETRY_DELAYS = {0.025, 0.15, 0.4, 0.8, 1.6}
local prepareWait = { ["mail-busy"] = true, ["mail-send-waiting"] = true, ["mail-unavailable"] = true,
    ["mail-split-waiting"] = true, ["mail-split-unverified"] = true, ["inventory-unavailable"] = true }
local observedInbox = {}
local mailboxContext, mailboxCursor = nil, 0
local autoCollectPass, collectingAutomatically
local stageRetry, hookedMailWorker
local purchasePickupWaits = {}
local localMailPickup
local carriedDraft
local bagPreparationItem
local splitForMail, retryMaterial

local function context()
    local inventory, orders = FC.NetworkInventory, FC.NetworkOrders
    if not (inventory and inventory.GetCurrentActor and orders and orders.GetScope) then return end
    local actor = inventory.GetCurrentActor()
    local world = orders.GetScope(actor)
    if actor and actor.currentlyActive == true and world then
        return {actor = actor, world = world, inventory = inventory, orders = orders}
    end
end

local function mailboxOpen()
    local frame = _G.MailFrame
    local shown = frame and (frame.IsVisible or frame.IsShown)
    return type(shown) == "function" and shown(frame) == true
end

local function storageMailBusy()
    local storage = FC.MailStorage
    return storage and storage.IsBusy and storage.IsBusy()
end

local function canInspectMail(mail, recoveringReturn)
    if not mail or settledMail[mail.state] or mail.sendPending or type(mail.reference) ~= "string"
        or mail.reference == "" then return false end
    if recoveringReturn then
        -- On the sender, a missing envelope must not recover an ambiguous send as an unsent draft.
        if not (mail.sentAt or mail.envelopeObservedAt) then return false end
        return mail.state ~= "returned" or mail.collectingAt ~= nil
    end
    return not mail.returnedAt and (mail.state == "staged" or mail.state == "uncertain"
        or mail.state == "in-transit" or mail.state == "inbox" and mail.collectingAt ~= nil)
end

function Followup.ReconcileMailbox()
    if not mailboxOpen() then return false end
    local ctx = context()
    local orders = ctx and ctx.orders
    if orders and orders.ReconcileStorageRequests then orders.ReconcileStorageRequests("mail") end
    local getMailboxOrders = orders and orders.GetOpenMailboxOrders
    if not (orders and (getMailboxOrders or orders.GetOpen) and orders.GetRevision and orders.InspectMail)
        or orders.HasMailTransport and not orders.HasMailTransport() then return false end

    local contextKey = ctx.world .. "/" .. ctx.actor.key
    if mailboxContext ~= contextKey then mailboxContext, mailboxCursor = contextKey, 0 end
    local revision, candidates = orders.GetRevision(), {}
    local openOrders = getMailboxOrders and getMailboxOrders(ctx.actor.key) or orders.GetOpen()
    for _, order in ipairs(openOrders) do
        local source = order.sourceKey == ctx.actor.key
        if (source or order.requesterKey == ctx.actor.key) and canInspectMail(order.mail, source) then
            candidates[#candidates + 1] = {id = order.id, reference = order.mail.reference}
        end
    end
    local pending = #candidates
    if pending == 0 then mailboxCursor = 0; return false end
    local first, count = mailboxCursor % pending, math.min(pending, MAIL_INSPECTIONS_PER_UPDATE)
    mailboxCursor = (first + count) % pending
    for offset = 0, count - 1 do
        local candidate = candidates[(first + offset) % pending + 1]
        orders.InspectMail(candidate.id, candidate.reference)
    end
    return orders.GetRevision() ~= revision
end

-- Pending deliveries and physical inbox counts have separate owners. A native
-- observation of the exact active envelope retires its pending count.
function Followup.GetIncoming(recipientKey)
    local incoming = {}
    local ctx = context()
    if not ctx or not ctx.orders.GetOpen then return incoming end
    local inventory, actor = ctx.inventory, ctx.actor
    local recipient = actor
    if recipientKey ~= nil and recipientKey ~= actor.key then
        recipient = inventory.GetActor and inventory.GetActor(recipientKey)
    end
    if not recipient or ctx.orders.GetScope(recipient) ~= ctx.world then return incoming end
    local key = ctx.world .. "/" .. recipient.key
    local previous, observed = observedInbox[key] or {}, {}
    local inspect = recipient.key == actor.key and mailboxOpen() and ctx.orders.GetVerifiedInboxQuantity
    for _, order in ipairs(ctx.orders.GetOpen(recipient.key)) do
        local mail = order.mail
        if order.status == "sent" and order.requesterKey == recipient.key and mail and mail.recipient == recipient.key
            and mail.state == "in-transit" and type(mail.sentAt) == "number" and mail.sentAt > 0 and not mail.returnedAt
            and type(mail.reference) == "string" and mail.reference ~= "" and mail.itemID == order.itemID
            and type(mail.itemID) == "number" and mail.itemID > 0 and mail.itemID % 1 == 0
            and type(mail.quantity) == "number" and mail.quantity > 0 and mail.quantity % 1 == 0 then
            local observationKey = mail.batchID and (mail.reference .. "/" .. order.id) or mail.reference
            local physicallyObserved = previous[observationKey]
                or type(mail.envelopeObservedAt) == "number" and mail.envelopeObservedAt > 0
            if not physicallyObserved and inspect then
                physicallyObserved = inspect(order.id) == mail.quantity
            end
            if physicallyObserved then
                observed[observationKey] = true
            else
                incoming[mail.itemID] = (incoming[mail.itemID] or 0) + mail.quantity
            end
        end
    end
    observedInbox[key] = next(observed) and observed or nil
    return incoming
end

local function label(actor)
    local name, realm = actor.name or actor.key, actor.realm
    return type(realm) == "string" and realm ~= "" and (name .. " · " .. realm) or name
end

local function unresolvedShipment(mail)
    return mail and (mail.sendPending or mail.state == "uncertain"
        or mail.state == "staged" and (mail.sendRequestedAt or mail.liveDraft == false))
end

local function leadsShipment(order, mail)
    return not mail or mail.batchID == nil or mail.batchID == order.id
end

local function mailPhase(order, mail)
    if order.localRetrieval then return retrievalPhase[order.sourceLocation] end
    if order.sourceLocation == "warband" and order.sourceKey == order.requesterKey then return "retrieve-warband" end
    if mail and mail.returnedAt and not settledMail[mail.state] then
        return mail.state == "returned" and not mail.collectingAt and "collect-mail" or "check-mail"
    end
    if mail and not settledMail[mail.state] then
        if mail.state == "staged" then
            if unresolvedShipment(mail) then return "check-mail" end
            return "send-mail"
        end
        if mail.state == "inbox" and not mail.collectingAt then
            return "collect-mail"
        end
        return "check-mail"
    end
    if order.status == "requested" and order.kind == "craft" then return "craft-order" end
    if order.status == "ready" or order.status == "requested" and order.kind == "item" then return "prepare-mail" end
    if order.status == "sent" then return "check-mail" end
end

local function clock()
    return GetServerTime and GetServerTime() or time and time() or 0
end

local function stockReminderOrder(ctx, order, actorKey)
    return (not order.mail or settledMail[order.mail.state]) and order.kind == "item" and not order.linkedJobID and not order.chainRootID
        and not order.deliveryFor and not order.procurementReceiptID
        and order.requesterKey == ctx.actor.key and actorKey == order.sourceKey
end

local function handoffExpiry(ctx, order, mail, actorKey)
    local started
    if actorKey == order.requesterKey then
        if mail then started = mail.sentAt or mail.envelopeObservedAt
        else started = order.sentAt end
    elseif mail then
        started = mail.collectedAt or mail.returnedAt
    end
    started = started or order.readyAt or order.createdAt
    local now = clock()
    if stockReminderOrder(ctx, order, actorKey) then
        if ctx.stockHandoffAt == nil then
            local getActivity = ctx.orders.GetStockHandoffAt
            ctx.stockHandoffAt = getActivity and getActivity() or false
        end
        local activity = ctx.stockHandoffAt
        if type(activity) == "number" and activity <= now then
            started = math.max(started or 0, activity)
        end
    end
    if type(started) == "number" and started > 0 and started <= now and now - started < HANDOFF_SECONDS then
        return started + HANDOFF_SECONDS
    end
end

local function wakeAtHandoffExpiry(action)
    local expiresAt = action and action.expiresAt
    if not expiresAt or handoffWake == expiresAt or not (C_Timer and C_Timer.After) then return end
    handoffWake = expiresAt
    C_Timer.After(math.max(0, expiresAt - clock()), function()
        if handoffWake ~= expiresAt then return end
        handoffWake = nil
        local ui = FC.NetworkUI
        if ui and ui.RefreshPendingCharacterAction then ui.RefreshPendingCharacterAction() end
    end)
end

local function actorInScope(ctx, key)
    if not key then return end
    local cache = ctx.scopedActors
    if not cache then cache = {}; ctx.scopedActors = cache end
    if cache[key] ~= nil then return cache[key] or nil end
    local actor = key == ctx.actor.key and ctx.actor or ctx.inventory.GetActor and ctx.inventory.GetActor(key)
    local verified = actor and actor.key == key and ctx.orders.GetScope(actor) == ctx.world
    cache[key] = verified and actor or false
    return cache[key] or nil
end

local function workflowStage(ctx, order)
    if order.chainStopped or not (order.linkedJobID ~= nil or order.parentOrderID ~= nil or order.chainRootID ~= nil)
        or not actorInScope(ctx, order.sourceKey) or not actorInScope(ctx, order.requesterKey) then return end
    local phase = mailPhase(order, order.mail)
    local nextActor = order.nextActorKey
    if nextActor == order.sourceKey then
        if order.sourceKey ~= order.requesterKey and (phase == "prepare-mail" or phase == "send-mail"
            or order.mail and order.mail.returnedAt or phase == "check-mail" and order.status ~= "sent") then
            return "supply"
        end
        if phase == "craft-order" or order.parentOrderID ~= nil and retrievalLocation[phase] then
            return "prerequisite"
        end
    elseif nextActor == order.requesterKey and (order.parentOrderID ~= nil or order.purchaseOrderID ~= nil) and phase then
        return "prerequisite"
    end
end

local function directMailboxSupply(order)
    return order.kind == "item" and order.sourceLocation == "mail" and order.sourceKey ~= order.requesterKey
        and not order.chainRootID and not order.linkedJobID and not order.procurementReceiptID
end

local function automaticCarriedOrder(ctx, order)
    return order.kind == "item" and not order.localRetrieval and order.sourceKey == ctx.actor.key
        and order.requesterKey ~= ctx.actor.key
        and (directMailboxSupply(order) or order.mailboxRequest == true or workflowStage(ctx, order) == "supply")
end

local function automaticRecipientAllowed(ctx, order, carried)
    if not carried and order.mailboxRequest ~= true and not directMailboxSupply(order) then return true end
    if not automaticCarriedOrder(ctx, order) then return true end
    local recipient = actorInScope(ctx, order.requesterKey)
    local destination = recipient and recipient.mailRecipient
    if type(destination) ~= "string" or destination == "" then return false end
    if not ctx.automaticRecipients then
        local storage = FC.MailStorage
        local approved = {}
        for _, row in ipairs(storage and storage.Recipients and storage.Recipients({}, false) or {}) do
            local address = ctx.actor.client == "forever" and row.name or row.address
            if row.eligible and row.sameAccount ~= false and type(address) == "string" and address ~= "" then
                approved[address:lower()] = true
            end
        end
        ctx.automaticRecipients = approved
    end
    return ctx.automaticRecipients[destination:lower()] == true
end

local function vendorHoldsMail(ctx, order)
    if not order.chainRootID then return end
    if not ctx.vendorMailHolds then
        local procurement = FC.Procurement
        if procurement and procurement.GetCraftVendorNeeds then
            local _, roots = procurement.GetCraftVendorNeeds()
            ctx.vendorMailHolds = roots
        end
        ctx.vendorMailHolds = ctx.vendorMailHolds or {}
    end
    return ctx.vendorMailHolds[order.chainRootID]
end

local sourceMailWork = {}

local function sourceMailWorkKey(ctx, orderID)
    return tostring(ctx.world) .. ":" .. orderID
end

function Followup.HasSourceMailWork(orderID)
    local ctx = context()
    if not ctx or type(orderID) ~= "number" then return false end
    local key = sourceMailWorkKey(ctx, orderID)
    return sourceMailWork[key] ~= nil or localMailPickup ~= nil and localMailPickup.sourceKey == key
end

local function matchesRequestedAttachment(order, attachment)
    if not order.requestedIdentity then return true end
    local costs = _G.Flux and _G.Flux.AcquisitionCosts
    return costs and costs.GetIdentity and costs.GetIdentity(attachment.link) == order.requestedIdentity
end

local function prioritizedSourceMail(ctx, order, remaining, open, storageOnly)
    local find = ctx.inventory.FindLocalMailAttachment
    if not find or order.kind ~= "item" or not order.chainRootID or order.procurementReceiptID
        or order.localRetrieval or order.sourceKey ~= ctx.actor.key
        or order.requesterKey == ctx.actor.key then return end
    local work = sourceMailWork[sourceMailWorkKey(ctx, order.id)]
    local needed = remaining - (work and work.collected or 0)
    if needed <= 0 then return end
    local plannedMail = order.sourceLocation == "mail"
    if not open then
        if plannedMail then return needed end
        return
    end
    if not plannedMail and (order.mail or order.sourceLocation ~= "bags" and order.sourceLocation ~= "bank") then return end
    local attachment = find(ctx.actor.key, order.itemID, needed, storageOnly, nil, order.requestedIdentity)
    if not attachment or not matchesRequestedAttachment(order, attachment) then return end
    if not plannedMail then
        local count, reservations = ctx.inventory.GetLiveLocationCount, ctx.orders.GetSupplyReservations
        local stockKey = FC.Network and FC.Network.SupplyStockKey
        if not (count and reservations and stockKey) then return end
        local available = count(ctx.actor.key, "mail", order.itemID, order.requestedIdentity)
        local held = reservations()[stockKey(ctx.actor.key, "mail", order.itemID)] or 0
        if type(available) ~= "number" or available - held < attachment.count then return end
    end
    return needed, attachment
end

local function actionFor(ctx, order, revision, open, stage)
    local key = order.nextActorKey
    if not key or order.chainStopped or order.status == "complete" or order.status == "cancelled" then return end
    local active = key == ctx.actor.key
    local actor = actorInScope(ctx, key)
    if not actor then return end
    local mail = order.mail
    if order.requestedIdentity and mail and not settledMail[mail.state] and mail.variant ~= order.requestedIdentity then return end
    local phase = mailPhase(order, mail)
    if not phase then return end
    if order.sourceKey == ctx.actor.key and not leadsShipment(order, mail)
        and (mail.state == "staged" or unresolvedShipment(mail) and not mail.sentAt) then return end
    local remaining = order.quantity - (order.receivedQuantity or 0)
    local expiresAt = not active and not stage and handoffExpiry(ctx, order, mail, key) or nil
    if not active and not stage and not expiresAt then return end
    local preferSourceMail
    if active and phase == "prepare-mail" and remaining > 0 and not order.procurementReceiptID then
        local discover = ctx.inventory.GetRequestSupplyLocation
        preferSourceMail = prioritizedSourceMail(ctx, order, remaining, open) ~= nil
        local location = preferSourceMail and "mail"
            or discover and discover(order, remaining) or order.sourceLocation
        if location ~= "warband" or ctx.inventory.HasWarband and ctx.inventory.HasWarband() == true then
            phase = retrievalPhase[location] or phase
        end
    end
    if (phase == "prepare-mail" or phase == "send-mail" or phase == "check-mail"
        or phase == "retrieve-mail" or phase == "collect-mail") and vendorHoldsMail(ctx, order) then return end
    if active and not open and not retrievalLocation[phase] and phase ~= "craft-order" then
        phase = "open-mailbox"
    end
    local count = mail and not settledMail[mail.state] and mail.quantity or remaining
    if count <= 0 then return end
    return {orderID = order.id, itemID = order.itemID, actorKey = key, actorName = label(actor), quantity = count,
        revision = revision, phase = active and phase or "log-out", viewerKey = ctx.actor.key, expiresAt = expiresAt,
        workflowStage = stage, preferSourceMail = preferSourceMail, requestedIdentity = order.requestedIdentity,
        outboundRecipient = active and key == order.sourceKey and key ~= order.requesterKey
            and not (mail and mail.returnedAt) and order.requesterKey or nil,
        reference = mail and not settledMail[mail.state] and mail.reference or nil}
end

local function qualifyDraft(ctx, action, identity)
    local orders = ctx.orders
    if not (orders.HasMailTransport and orders.HasMailTransport() and orders.GetMailOptions
        and orders.PrepareTrackedMail) then return nil, "mail-unavailable" end
    local options, reason, wantsSplit = orders.GetMailOptions(action.orderID)
    for _, option in ipairs(options or {}) do
        if (not identity or identity == option.identity) and type(option.identity) == "string" and option.identity ~= ""
            and option.itemID == action.itemID and type(option.quantity) == "number"
            and (not action.requestedIdentity or option.variantKey == action.requestedIdentity)
            and option.quantity > 0 and option.quantity <= action.quantity then
            if option.quantity < action.quantity then action.pendingQuantity = action.quantity end
            action.identity, action.quantity = option.identity, option.quantity
            return action, nil, wantsSplit, #options
        end
    end
    return nil, reason or "mail-no-exact-stack", wantsSplit
end

local function qualifyPendingDraft(ctx, action)
    local qualified, reason, wantsSplit = qualifyDraft(ctx, action)
    if ctx.orders.SplitForTrackedMail and (wantsSplit or reason == "mail-split-waiting") then
        action.quantity = action.pendingQuantity or action.quantity
        action.identity, action.pendingQuantity = nil, nil
        return action, nil, true
    end
    return qualified, reason
end

local function classifyLocalActions(ctx, actions)
    local leavingByMail = {}
    for _, action in ipairs(actions.pending) do
        if action.outboundRecipient and action.phase == "open-mailbox" then leavingByMail[action.outboundRecipient] = true end
    end
    local function stepPriority(action)
        if action.outboundRecipient and leavingByMail[action.outboundRecipient]
            and (action.phase == "retrieve-bank" or action.phase == "retrieve-warband") then
            return priority["open-mailbox"] - 0.5
        end
        return priority[action.phase]
    end
    table.sort(actions.pending, function(a, b)
        local first, second = stepPriority(a), stepPriority(b)
        if first ~= second then return first < second end
        return a.orderID < b.orderID
    end)
    for _, action in ipairs(actions.pending) do
        if action.phase ~= "prepare-mail" or qualifyPendingDraft(ctx, action) then
            actions.ready[#actions.ready + 1] = action
        else
            action.phase = "check-mail"
            actions.blocked[#actions.blocked + 1] = action
        end
    end
end

function Followup.GetActions()
    local ctx = context()
    local orders = ctx and ctx.orders
    if not (orders and orders.GetOpen and orders.GetRevision) then return {} end
    local revision, open = orders.GetRevision(), mailboxOpen()
    local candidates = {}
    for _, stage in ipairs({"supply", "prerequisite", "ordinary"}) do
        candidates[stage] = {pending = {}, remote = {}, ready = {}, blocked = {}}
    end
    local earliest
    local localPrerequisiteQueued
    for _, order in ipairs(orders.GetOpen()) do
        local stage = workflowStage(ctx, order)
        local bucket = candidates[stage or "ordinary"]
        local action = actionFor(ctx, order, revision, open, stage)
        if action and action.actorKey == ctx.actor.key then
            if stockReminderOrder(ctx, order, action.actorKey) then
                action.expiresAt = handoffExpiry(ctx, order, nil, action.actorKey)
                if not action.expiresAt then action = nil end
            end
        end
        if action and action.expiresAt and (not earliest or action.expiresAt < earliest.expiresAt) then
            earliest = action
        end
        if action and action.actorKey == ctx.actor.key then
            if action.phase == "send-mail" and order.sourceKey == ctx.actor.key and order.mail.liveDraft then
                return {action}, action.workflowStage
            end
            if stage == "prerequisite" and action.phase == "craft-order" and order.sourceQueueID then
                -- Once queued, the craft provider owns the local Cast action.
                localPrerequisiteQueued = true
            elseif order.sourceKey == ctx.actor.key and unresolvedShipment(order.mail) then
                bucket.ready[#bucket.ready + 1] = action
            else
                bucket.pending[#bucket.pending + 1] = action
            end
        elseif action then
            bucket.remote[#bucket.remote + 1] = action
        end
    end
    wakeAtHandoffExpiry(earliest)

    -- Across the account, finish the currently available sender work before a
    -- prerequisite crafter, and finish that stage before a final recipient.
    for _, stage in ipairs(workflowStages) do
        local bucket = candidates[stage]
        classifyLocalActions(ctx, bucket)
        if #bucket.ready > 0 then return bucket.ready, stage end
        if #bucket.remote > 0 then
            local chosen, key = {}, bucket.remote[1].actorKey
            for _, action in ipairs(bucket.remote) do
                if action.actorKey == key then chosen[#chosen + 1] = action end
            end
            return chosen, stage
        end
        if #bucket.blocked > 0 then return bucket.blocked, stage end
    end
    if localPrerequisiteQueued then return {}, "prerequisite" end

    local ordinary = candidates.ordinary
    classifyLocalActions(ctx, ordinary)
    local ready, blocked = ordinary.ready, ordinary.blocked
    for _, action in ipairs(blocked) do ready[#ready + 1] = action end
    if #ready > 0 then return ready end
    return ordinary.remote
end

function Followup.GetAction()
    return Followup.GetActions()[1]
end

local function mailboxAction(ctx, order, revision)
    local action = actionFor(ctx, order, revision, true, workflowStage(ctx, order))
    if not action then return end
    local supported
    for _, phase in ipairs(mailboxPhases) do
        if phase == action.phase then supported = true; break end
    end
    if not supported then return end
    if action.phase == "prepare-mail" and not qualifyPendingDraft(ctx, action) then action.phase = "check-mail" end
    local peerKey = order.sourceKey == ctx.actor.key and order.requesterKey or order.sourceKey
    local peer = peerKey ~= ctx.actor.key and actorInScope(ctx, peerKey)
    action.peerName = peer and label(peer) or nil
    action.recipient = action.outboundRecipient and peer and peer.mailRecipient or nil
    return action
end

function Followup.GetMailboxActions()
    local ctx = context()
    local orders = ctx and ctx.orders
    if not (orders and orders.GetOpen and orders.GetRevision and mailboxOpen()) then return {} end
    local revision, buckets = orders.GetRevision(), {}
    for _, phase in ipairs(mailboxPhases) do buckets[phase] = {} end
    -- Keep native inventory qualification bounded to the mailbox rows.
    for _, order in ipairs(orders.GetOpen()) do
        if order.nextActorKey == ctx.actor.key and not order.chainStopped
            and order.status ~= "complete" and order.status ~= "cancelled" then
            local mail = order.mail
            local phase = mailPhase(order, mail)
            if phase == "send-mail" and mail.liveDraft and order.sourceKey == ctx.actor.key then
                local action = mailboxAction(ctx, order, revision)
                if action then return {action} end
            end
            local bucket = buckets[phase]
            if bucket and #bucket < MAILBOX_ACTION_LIMIT then bucket[#bucket + 1] = order end
        end
    end
    local actions = {}
    for _, phase in ipairs(mailboxPhases) do
        for _, order in ipairs(buckets[phase]) do
            local action = mailboxAction(ctx, order, revision)
            if action then
                actions[#actions + 1] = action
                if #actions == MAILBOX_ACTION_LIMIT then return actions end
            end
        end
    end
    return actions
end

-- Prepared parcels have a known stack count. A future shipment contributes
-- one estimated slot until its exact packing is available.
function Followup.GetPostageFundingStacks(providerKey)
    local ctx = context()
    local lookup = ctx and ctx.inventory.GetActorByProviderKey
    local source = lookup and lookup(providerKey)
    if not (source and source.key ~= ctx.actor.key and actorInScope(ctx, source.key) and ctx.orders.GetOpen) then return 0 end
    local stacks, batches = 0, {}
    for _, order in ipairs(ctx.orders.GetOpen()) do
        if order.sourceKey == source.key and order.nextActorKey == source.key then
            local mail = order.mail
            local phase = mailPhase(order, mail)
            if phase == "send-mail" and mail.batchID and mail.reference then
                local batch = batches[mail.reference]
                if not batch then batch = {stacks = 0}; batches[mail.reference] = batch end
                batch.stacks = batch.stacks + 1
                batch.suppliesCraft = batch.suppliesCraft or workflowStage(ctx, order) == "supply"
            elseif (phase == "prepare-mail" or phase == "send-mail") and workflowStage(ctx, order) == "supply" then
                stacks = stacks + 1
            end
        end
    end
    for _, batch in pairs(batches) do
        if batch.suppliesCraft then stacks = stacks + batch.stacks end
    end
    return stacks
end

local function matches(current, selected)
    return current and current.orderID == selected.orderID and current.itemID == selected.itemID
        and current.actorKey == selected.actorKey and current.viewerKey == selected.viewerKey
        and current.quantity == selected.quantity and current.revision == selected.revision
        and current.phase == selected.phase and current.identity == selected.identity
        and current.requestedIdentity == selected.requestedIdentity
        and current.reference == selected.reference and current.expiresAt == selected.expiresAt
        and current.workflowStage == selected.workflowStage
end

local function logoutBlocked()
    return InCombatLockdown and InCombatLockdown()
        or Kiosk and Kiosk.IsEnabled and Kiosk.IsEnabled()
        or StaticPopup_Visible and (StaticPopup_Visible("CAMP") or StaticPopup_Visible("PLUNDERSTORM_LEAVE")
            or StaticPopup_Visible("QUIT"))
end

local function openLogoutMenu()
    local menu = _G.GameMenuFrame
    if not menu then return false end
    if not menu:IsShown() then
        -- The player's click on Blizzard's menu button owns the protected logout.
        if type(GameMenuFrame_Show) == "function" then
            GameMenuFrame_Show()
        elseif type(ShowUIPanel) == "function" then
            ShowUIPanel(menu)
        end
    end
    return menu:IsShown()
end

local function withdrawFromBank(ctx, order, action)
    local flux = _G.Flux
    local policy = flux and flux.RestockPolicy
    local inventory = flux and flux.Inventory
    local isBankLive = inventory and inventory.IsBankLive
    local carried = ctx.inventory.GetRequestCarriedCount
    local localPickup = order.localRetrieval == true
    local requestedIdentity = order.requestedIdentity
    if not (policy and policy.GetActor and policy.GetAcquisitions and policy.ExecuteAcquisition and (localPickup or carried)
        and isBankLive) then
        return false, "bank-restock-unavailable"
    end
    if isBankLive() ~= true then return false, "bank-not-open" end
    if InCombatLockdown and InCombatLockdown() then return false, "bank-withdraw-blocked" end
    if localPickup and ctx.orders.ReconcileStorageRequests then
        local count = ctx.inventory.GetLocalPickupCount
        if count and (count(ctx.actor.key, "bank", order.itemID, requestedIdentity) == nil
            or count(ctx.actor.key, "bags", order.itemID, requestedIdentity) == nil) then
            return false, "inventory-unavailable"
        end
        ctx.orders.ReconcileStorageRequests("bank")
        local current = ctx.orders.Get(action.orderID)
        if not current or current.status == "complete" or current.receivedQuantity ~= order.receivedQuantity then
            return false, "action-changed"
        end
    end
    local inBags = 0
    if not localPickup then inBags = carried(order) end
    if inBags == nil then return false, "inventory-unavailable" end
    local needed = action.quantity - inBags
    if needed <= 0 then return false, "action-changed" end

    -- The restock policy uses the live player identity rather than the journal key.
    local actorKey = policy.GetActor()
    if not actorKey then return false, "actor-unavailable" end
    for _, offer in ipairs(policy.GetAcquisitions(action.itemID, actorKey, requestedIdentity) or {}) do
        if offer.kind == "bank" and offer.itemID == action.itemID and offer.actorKey == actorKey
            and offer.requestedIdentity == requestedIdentity
            and offer.qualified == true and offer.unit == "item" and offer.bundleSize == 1 and offer.bundlePrice == 0
            and type(offer.availableUnits) == "number" and offer.availableUnits >= 1 then
            local quantity = math.min(needed, offer.availableUnits)
            local function validate(live, units)
                if live.kind ~= "bank" or live.offerId ~= offer.offerId or live.actorKey ~= actorKey
                    or live.locationKey ~= offer.locationKey or live.itemID ~= action.itemID
                    or live.requestedIdentity ~= requestedIdentity
                    or type(units) ~= "number" or units < 1 or units > quantity
                    or isBankLive() ~= true or policy.GetActor() ~= actorKey then return false end
                local current = ctx.orders.Get(action.orderID)
                if not current or current.sourceKey ~= ctx.actor.key or current.requesterKey ~= order.requesterKey
                    or current.itemID ~= order.itemID or current.quantity ~= order.quantity
                    or current.requestedIdentity ~= requestedIdentity
                    or current.sourceLocation ~= order.sourceLocation or current.chainStopped
                    or mailPhase(current, current.mail) ~= (localPickup and "retrieve-bank" or "prepare-mail") then
                    return false
                end
                local confirmed = 0
                if not localPickup then confirmed = carried(current) end
                local fulfilled = current.receivedQuantity or 0
                return confirmed ~= nil and units <= current.quantity - fulfilled - confirmed
            end
            return policy.ExecuteAcquisition(offer, quantity, validate)
        end
    end
    return false, "bank-item-unavailable"
end

local sourcePickupWake

local function pickupDelay()
    local mail = _G.Flux and _G.Flux.Mail
    return mail and mail.GetPickupDelay and mail.GetPickupDelay() or 0
end

local function craftBuyerMail(mail, attachment)
    if attachment.storageID or not (mail and mail.ShouldCheckLogisticsMessage and mail.TakeRestockItems) then return false end
    local subject = GetInboxHeaderInfo and select(4, GetInboxHeaderInfo(attachment.index))
    return mail.ShouldCheckLogisticsMessage(attachment.index, subject)
end

local function sourceAttachmentLink(attachment)
    local link = attachment.link or GetInboxItemLink and GetInboxItemLink(attachment.index, attachment.slot)
    if not (issecretvalue and issecretvalue(link)) and type(link) == "string" then return link end
end

local function collectSourceMail(ctx, order, action, automatic, storageOnly)
    local orders = ctx.orders
    local mail = _G.Flux and _G.Flux.Mail
    local pickup = order.localRetrieval
    local requestedIdentity = order.requestedIdentity
    if localMailPickup or storageMailBusy() or not mailboxOpen() or InCombatLockdown and InCombatLockdown()
        or C_Mail and C_Mail.IsCommandPending and C_Mail.IsCommandPending()
        or mail and mail.GetJobGroup and mail.GetJobGroup()
        or OpenAllMail and OpenAllMail.timeUntilNextRetrieval ~= nil or CursorHasItem and CursorHasItem()
        or not (TakeInboxItem and C_Timer and C_Timer.After and (not pickup or orders.ReconcileStorageRequests)
            and ctx.inventory.FindLocalMailAttachment) then
        return false, "mail-unavailable"
    end
    local needed, before, attachment = action.quantity
    if pickup then
        -- A previous manual collection may have settled this request.
        orders.ReconcileStorageRequests("mail")
        local current = orders.Get(order.id)
        if not current or current.status == "complete" or current.receivedQuantity ~= order.receivedQuantity then
            return false, "action-changed"
        end
    else
        local carried = ctx.inventory.GetRequestCarriedCount
        before = carried and carried(order)
        if before == nil then return false, "inventory-unavailable" end
        local prioritized
        prioritized, attachment = prioritizedSourceMail(ctx, order, needed, true, storageOnly)
        if action.preferSourceMail and not prioritized then return false, "mail-attachment-not-found" end
        needed = prioritized or needed - before
        if needed <= 0 then return false, "action-changed" end
    end
    local storage = FC.MailStorage
    if not attachment and not storageOnly and directMailboxSupply(order)
        and storage and storage.HasCollectibleStock and storage.HasCollectibleStock(order.itemID) then
        attachment = ctx.inventory.FindLocalMailAttachment(ctx.actor.key, order.itemID, needed, true, nil, requestedIdentity)
        if attachment then storageOnly = true end
    end
    attachment = attachment or ctx.inventory.FindLocalMailAttachment(ctx.actor.key, order.itemID, needed, storageOnly,
        nil, requestedIdentity)
    if not attachment or not matchesRequestedAttachment(order, attachment) then return false, "mail-attachment-not-found" end
    local delay = automatic and pickupDelay() or 0
    if delay > 0 then
        if not sourcePickupWake then
            local wake = {}
            sourcePickupWake = wake
            C_Timer.After(delay, function()
                if sourcePickupWake ~= wake then return end
                sourcePickupWake = nil
                local storage = storageOnly and FC.MailStorage
                if storage and storage.WakeSupplyCollection then storage.WakeSupplyCollection()
                else Followup.AutoStageAtMailbox() end
            end)
        end
        return true
    end
    local count = ctx.inventory.GetLocalPickupCount
    if count and count(ctx.actor.key, "bags", order.itemID, requestedIdentity) == nil then
        return false, "inventory-unavailable"
    end
    local validate = ctx.inventory.ValidateLocalMailAttachment
    if not attachment.storageID and not (validate and validate(attachment)) then
        return false, "mail-attachment-not-found"
    end
    local queue, logistics = FC.Queue, FC.Logistics
    local job = pickup and order.linkedJobID and queue and queue.GetJob and queue.GetJob(order.linkedJobID)
    if job and job.rootRecipeId and job.characterKey == FC.state.characterKey and logistics then
        if craftBuyerMail(mail, attachment) then
            if requestedIdentity then return false, "mail-attachment-not-found" end
            return mail.TakeRestockItems(true)
        end
        local fit = logistics.CanTakeLinkedCraftMail
        local link = sourceAttachmentLink(attachment)
        if fit and not fit(job, order.itemID, attachment.count, link) then
            local fitting = {[link or false] = {[attachment.count] = false}}
            local function accepts(quantity, exactLink)
                local key = exactLink or false
                local counts = fitting[key]
                if not counts then counts = {}; fitting[key] = counts end
                if counts[quantity] == nil then counts[quantity] = fit(job, order.itemID, quantity, exactLink) == true end
                return counts[quantity]
            end
            attachment = ctx.inventory.FindLocalMailAttachment(ctx.actor.key, order.itemID, needed, storageOnly,
                accepts, requestedIdentity)
            if not attachment then return false, "mail-space-unavailable" end
            if not matchesRequestedAttachment(order, attachment) then return false, "mail-attachment-not-found" end
            local selectedLink = sourceAttachmentLink(attachment)
            if not accepts(attachment.count, selectedLink) then return false, "mail-space-unavailable" end
            if not attachment.storageID and not (validate and validate(attachment)) then
                return false, "mail-attachment-not-found"
            end
            if craftBuyerMail(mail, attachment) then
                if requestedIdentity then return false, "mail-attachment-not-found" end
                return mail.TakeRestockItems(true)
            end
        end
    end
    local waitFor = (before or order.receivedQuantity or 0) + (pickup and math.min(attachment.count, needed) or attachment.count)
    local sourceKey = not pickup and sourceMailWorkKey(ctx, order.id)
    local transfer = {submitting = true, sourceKey = sourceKey}
    local function verify(final)
        if localMailPickup ~= transfer or transfer.submitting or transfer.verifying then return end
        transfer.verifying = true
        local observed
        if pickup then
            orders.ReconcileStorageRequests("mail")
            local current = orders.Get(order.id)
            observed = not current or (current.receivedQuantity or 0) >= waitFor
        else
            local carried = ctx.inventory.GetRequestCarriedCount(order)
            observed = carried ~= nil and carried >= waitFor
        end
        if observed and sourceKey then
            local work = sourceMailWork[sourceKey]
            work.collected = work.collected + math.min(attachment.count, needed)
        end
        transfer.verifying = nil
        if final or observed then localMailPickup = nil end
        if observed and automatic then
            local storage = storageOnly and FC.MailStorage
            if storage and storage.WakeSupplyCollection then storage.WakeSupplyCollection() end
            C_Timer.After(0, function() Followup.AutoStageAtMailbox() end)
        end
        return observed
    end
    transfer.verify = verify
    localMailPickup = transfer
    local called, result = true, nil
    if storage and storage.TakeForSupply then
        -- An ordinary lookup can still discover managed mail from its live subject.
        if requestedIdentity then attachment.identity = requestedIdentity end
        called, result = pcall(storage.TakeForSupply, attachment)
    end
    if called and result == nil and not attachment.storageID then
        if mail and mail.NotePickup then mail.NotePickup() end
        called, result = pcall(TakeInboxItem, attachment.index, attachment.slot)
    end
    transfer.submitting = nil
    if not called or result == false or attachment.storageID and result == nil then
        localMailPickup = nil
        return false, "mail-receipt-unverified"
    end
    if sourceKey then
        sourceMailWork[sourceKey] = sourceMailWork[sourceKey] or {collected = 0}
        if orders.MarkSourceMailWork then orders.MarkSourceMailWork(order.id) end
    end
    if not verify() then
        C_Timer.After(0.025, verify)
        C_Timer.After(0.25, verify)
        C_Timer.After(1, verify)
        C_Timer.After(4, function() verify(true) end)
    end
    return true
end

local function sourcePickupPending()
    local pickup = localMailPickup
    if pickup then pickup.verify() end
    return localMailPickup ~= nil
end

function Followup.IsLocalMailPickupPending()
    return localMailPickup ~= nil
end

function Followup.CollectStorageSupply()
    if sourcePickupPending() then return true end
    if staging or collectingAutomatically or storageMailBusy() or not mailboxOpen() then return false end
    local storage = FC.MailStorage
    if not storage or storage.HasCollectibleStock and not storage.HasCollectibleStock() then return false end
    local ctx = context()
    local orders = ctx and ctx.orders
    if not (orders and orders.GetOpen and orders.GetRevision and orders.Get) then return false end
    local candidates, revision
    if orders.GetStorageSupplyCandidates then
        candidates, revision = orders.GetStorageSupplyCandidates(ctx.actor, ctx.world)
    else
        candidates, revision = orders.GetOpen(), orders.GetRevision()
    end
    for _, order in ipairs(candidates) do
        if order.kind == "item" and order.sourceKey == ctx.actor.key and order.nextActorKey == ctx.actor.key
            and automaticRecipientAllowed(ctx, order) then
            local action = actionFor(ctx, order, revision, true)
            if action and action.phase == "retrieve-mail" then
                if directMailboxSupply(order) and carriedDraft(ctx, order, action) then
                    return Followup.AutoStageAtMailbox()
                end
                if collectSourceMail(ctx, order, action, true, true) then return true end
            end
        end
    end
    return false
end

local function dispatchMailCommand(operation, id, evidence)
    if storageMailBusy() then return false, "mail-busy" end
    -- The transport can publish synchronous updates during a Pending click.
    -- Keep the automatic pass out until the exact command has finished.
    local previousStaging = staging
    staging = true
    local ok, result, reason = pcall(operation, id, evidence)
    staging = previousStaging
    if not ok then return false, "mail-unverified" end
    return result, reason
end

local function click(selected, fromMailbox)
    local ctx = context()
    local orders = ctx and ctx.orders
    if type(selected) ~= "table" or not (orders and orders.Get and orders.GetRevision) then
        return false, "action-changed"
    end
    local revision = orders.GetRevision()
    local order = revision == selected.revision and orders.Get(selected.orderID)
    local stage = selected.workflowStage and order and workflowStage(ctx, order)
    local action = order and actionFor(ctx, order, revision, mailboxOpen(), stage)
    if action and selected.expiresAt and not action.expiresAt and stockReminderOrder(ctx, order, action.actorKey) then
        action.expiresAt = handoffExpiry(ctx, order, nil, action.actorKey)
    end
    local draftProblem, needsSplit
    if action and action.phase == "prepare-mail" and action.actorKey == ctx.actor.key then
        if selected.identity then
            action = qualifyDraft(ctx, action, selected.identity)
        else
            local qualified, reason, split = qualifyPendingDraft(ctx, action)
            if qualified then
                action, needsSplit = qualified, split
            else
                action.phase, draftProblem = "check-mail", reason
            end
        end
    end
    if not matches(action, selected) then return false, "action-changed" end
    local id, phase = action.orderID, action.phase
    if fromMailbox or phase == "log-out" or phase == "craft-order" or stage then
        local read = fromMailbox and Followup.GetMailboxActions or Followup.GetActions
        local available
        for _, pending in ipairs(read()) do
            if matches(pending, selected) then available = true; break end
        end
        if not available then return false, "action-changed" end
    end
    if phase == "log-out" then
        if logoutBlocked() or not openLogoutMenu() then return false, "logout-unavailable", id end
        return true, nil, id
    end
    if draftProblem then return true, draftProblem, id end
    if needsSplit then
        local issued, problem = splitForMail(ctx, order, true)
        if issued or problem == "mail-split-waiting" then return true, nil, id end
        return false, problem or "mail-no-exact-stack", id
    end
    if phase == "send-mail" then
        if not orders.SendPreparedMail then return true, "mail-send-confirm", id end
        local issued, reason = dispatchMailCommand(orders.SendPreparedMail, id, action.reference)
        if not issued and reason == "mail-send-native" then return true, "mail-send-confirm", id end
        return not not issued, reason, id
    end
    if phase == "open-mailbox" then return true, "mail-unavailable", id end
    if phase == "retrieve-bank" then
        local issued, reason = withdrawFromBank(ctx, order, action)
        return issued == true, reason, id
    end
    if phase == "retrieve-mail" and (order.localRetrieval or order.accountQuantity or order.chainRootID) then
        local issued, reason = collectSourceMail(ctx, order, action)
        return issued, reason, id
    end
    if phase == "retrieve-warband" and orders.ReconcileStorageRequests then orders.ReconcileStorageRequests("warband") end
    if retrievalLocation[phase] then return true, phase, id end
    local mail = order.mail
    if phase == "check-mail" and mail and mail.sendPending then return true, "mail-send-pending", id end

    local operation, evidence
    if phase == "prepare-mail" then operation, evidence = orders.PrepareTrackedMail, action.identity
    elseif phase == "collect-mail" then operation, evidence = orders.CollectMail, action.reference
    elseif phase == "check-mail" and action.reference then operation, evidence = orders.InspectMail, action.reference
    elseif phase == "craft-order" and not order.sourceQueueID then operation = orders.QueueCraft end
    if not operation then return true, nil, id end
    local result, reason
    if phase == "prepare-mail" or phase == "collect-mail" or phase == "check-mail" then
        result, reason = dispatchMailCommand(operation, id, evidence)
    else
        result, reason = operation(id, evidence)
    end
    if not result and phase == "prepare-mail" and prepareWait[reason] then
        retryMaterial(ctx, order)
    elseif not result and phase == "check-mail" and reason == "mail-not-found"
        and order.sourceKey == ctx.actor.key and mail and not mail.sentAt
        and not mail.envelopeObservedAt and not mail.returnedAt and unresolvedShipment(mail) then
        return false, "mail-send-unverified", id
    end
    if not result and phase == "craft-order" and order.accountCraft and reason == "manual-craft"
        and FC.enchantingTarget == "retail" and FC.Clients and FC.Clients.OpenNetworkCraftRecipe then
        result, reason = FC.Clients.OpenNetworkCraftRecipe(order)
    end
    return not not result, reason, id
end

function Followup.Click(selected)
    return click(selected)
end

function Followup.ClickMailboxAction(selected)
    if not mailboxOpen() or InCombatLockdown and InCombatLockdown() then return false, "mail-unavailable" end
    if staging or storageMailBusy() then return false, "mail-busy" end
    return click(selected, true)
end

local function sendAutomatically(ctx, action)
    if not action or action.phase ~= "send-mail" or not action.reference then return false end
    local order = ctx.orders.Get(action.orderID)
    if order and order.mail and order.mail.reason == "mail-send-rejected" then return false end
    local settingKey = ctx.world .. "/" .. ctx.actor.key
    if autoSendAttempts[settingKey] == action.reference then return false end
    autoSendAttempts[settingKey] = action.reference
    local issued, reason, id = Followup.Click(action)
    if not issued and reason == "mail-send-waiting" then
        autoSendAttempts[settingKey] = nil
        local retry = autoSendRetries[settingKey]
        if not retry or retry.reference ~= action.reference then
            retry = {reference = action.reference, count = 0}
            autoSendRetries[settingKey] = retry
        end
        local delay = MAIL_RETRY_DELAYS[retry.count + 1]
        if delay and not retry.pending and C_Timer and C_Timer.After then
            retry.count, retry.pending = retry.count + 1, true
            -- A native mail command may finish after its update event. Allow
            -- a short bounded wait for this exact draft to finish preparing.
            C_Timer.After(delay, function()
                retry.pending = nil
                if autoSendRetries[settingKey] ~= retry then return end
                local current = context()
                local order = current and current.world == ctx.world and current.actor.key == ctx.actor.key
                    and current.orders.Get(action.orderID)
                local draft = order and order.mail
                if draft and draft.reference == action.reference and draft.state == "staged"
                    and not draft.sendRequestedAt then
                    Followup.AutoStageAtMailbox()
                end
            end)
        end
    end
    return issued, reason, id
end

local function runAutomatic(ctx, action)
    if action.phase == "send-mail" then return sendAutomatically(ctx, action) end
    local orders = ctx.orders
    local id = action.orderID
    if orders.GetRevision() ~= action.revision then return false, "action-changed", id end
    -- This action was resolved in the current mailbox pass. The order service
    -- rechecks its live source and exact stack before preparing a native draft.
    local prepared, reason = dispatchMailCommand(orders.PrepareTrackedMail, id, action.identity)
    if not prepared then
        if prepareWait[reason] then
            local order = orders.Get(id)
            if order then retryMaterial(ctx, order) end
        end
        return false, reason, id
    end
    stageRetry = nil
    if type(prepared) == "table" and prepared.deliveryFor == id then id = prepared.id end
    local order = orders.Get(id)
    local draft = order and order.mail
    if not (draft and draft.identity == action.identity and draft.quantity == action.quantity) then
        return true, "mail-send-confirm", id
    end
    local send = actionFor(ctx, order, orders.GetRevision(), mailboxOpen())
    local issued, problem = sendAutomatically(ctx, send)
    if not issued and not problem then return true, "mail-send-confirm", id end
    return issued, problem, id
end

local function dispatchAutomatic(ctx, action)
    local order = ctx.orders.Get(action.orderID)
    if not order or not automaticRecipientAllowed(ctx, order, action.carried) then
        return false, "recipient-unavailable", action.orderID
    end
    staging = true
    local passed, result, reason = pcall(runAutomatic, ctx, action)
    staging = nil
    if not passed then return false, "mail-unverified", action.orderID end
    return result, reason, action.orderID
end

local function recoverUnsentDraft(ctx, order)
    local orders, mail = ctx.orders, order.mail
    if not orders.RecoverUnsentMail or mail.sendPending or mail.sendRequestedAt or mail.liveDraft
        or not automaticRecipientAllowed(ctx, order) then return false end
    staging = true
    local ok, recovered = pcall(orders.RecoverUnsentMail, order.id, mail.reference)
    staging = nil
    if not ok or not recovered then return false end
    local current = orders.Get(order.id)
    if not current or not current.mail or current.mail.state ~= "failed" then return false end
    local action = actionFor(ctx, current, orders.GetRevision(), mailboxOpen())
    if action and action.actorKey == ctx.actor.key and action.phase == "prepare-mail" and qualifyDraft(ctx, action) then
        return dispatchAutomatic(ctx, action)
    end
    return false
end

function retryMaterial(ctx, order)
    local retry = stageRetry
    if not retry or retry.actorKey ~= ctx.actor.key or retry.world ~= ctx.world or retry.orderID ~= order.id then
        retry = {actorKey = ctx.actor.key, world = ctx.world, orderID = order.id, itemID = order.itemID, count = 0}
        stageRetry = retry
    end
    local delay = MAIL_RETRY_DELAYS[retry.count + 1]
    if not delay or retry.pending or not (C_Timer and C_Timer.After) then return end
    retry.pending, retry.count = true, retry.count + 1
    C_Timer.After(delay, function()
        if stageRetry ~= retry then return end
        retry.pending = nil
        local current = context()
        if current and current.actor.key == retry.actorKey and current.world == retry.world
            and current.orders.Get(retry.orderID) then Followup.AutoStageAtMailbox() end
    end)
end

local function nativeMailBusy()
    local flux = _G.Flux
    local mail = flux and flux.Mail
    if mail and mail.GetJobGroup and mail.GetJobGroup() then
        if hookedMailWorker ~= mail and hooksecurefunc and type(mail.OnJobStateChanged) == "function" then
            local hooked = pcall(hooksecurefunc, mail, "OnJobStateChanged", function(running)
                if not running and (stageRetry or autoCollectPass) and mailboxOpen() then
                    local function resume()
                        if not Followup.AutoCollectAtMailbox() then Followup.AutoStageAtMailbox() end
                    end
                    if C_Timer and C_Timer.After then C_Timer.After(0, resume)
                    else resume() end
                end
            end)
            if hooked then hookedMailWorker = mail end
        end
        return true
    end
    return C_Mail and C_Mail.IsCommandPending and C_Mail.IsCommandPending()
end

local function waitForPurchasePickup(ctx, recipient)
    local procurement = FC.Procurement
    if not (recipient and procurement and procurement.GetMailboxSupplyRecipients and C_Timer and C_Timer.After) then return end
    if not ctx.purchasePickupRecipients then ctx.purchasePickupRecipients = procurement.GetMailboxSupplyRecipients() end
    if not ctx.purchasePickupRecipients[recipient] then
        purchasePickupWaits[recipient] = nil
        return
    end
    local wait = purchasePickupWaits[recipient]
    if not wait or wait.actor ~= ctx.actor.key or wait.world ~= ctx.world then
        wait = {actor = ctx.actor.key, world = ctx.world}
        purchasePickupWaits[recipient] = wait
        -- Only an identified invoice or an observed pickup is worth waiting
        -- for. A full bag or a failed pickup must still let the carried mail go.
        C_Timer.After(2, function()
            if purchasePickupWaits[recipient] == wait then
                wait.expired = true
                Followup.AutoStageAtMailbox()
            end
        end)
    end
    return not wait.expired
end

function Followup.IsWaitingForMaterial(itemID)
    return itemID ~= nil and (itemID == bagPreparationItem or stageRetry ~= nil and stageRetry.itemID == itemID)
end

function Followup.HasPendingMailPreparation()
    return bagPreparationItem ~= nil or stageRetry ~= nil
end

function Followup.AutoPrepareInBags()
    if staging or collectingAutomatically or localMailPickup or mailboxOpen()
        or InCombatLockdown and InCombatLockdown() then return false end
    local ctx = context()
    local prepare = ctx and ctx.orders.PrepareMaterialInBags
    if not prepare then return false end
    staging = true
    local ok, issued, reason, id = pcall(prepare)
    staging = nil
    local order = ok and id and ctx.orders.Get and ctx.orders.Get(id)
    bagPreparationItem = order and order.itemID or nil
    if not ok then return false, "mail-split-unverified" end
    return issued, reason, id
end

function splitForMail(ctx, order, wantsSplit)
    staging = true
    local ok, issued, problem = pcall(ctx.orders.SplitForTrackedMail, order.id, wantsSplit)
    staging = nil
    if not ok then return false, "mail-split-unverified", order.id end
    if issued or prepareWait[problem] then
        retryMaterial(ctx, order)
        return issued, problem or "mail-split-waiting", order.id
    end
    return false, problem
end

function carriedDraft(ctx, order, action)
    if action.preferSourceMail or not retrievalLocation[action.phase] or not automaticCarriedOrder(ctx, order)
        or not automaticRecipientAllowed(ctx, order, true) then return end
    local transfer = FC.MailStorageTransfer
    if transfer and transfer.DraftReady and GetSendMailItem and GetSendMailItemLink
        and not transfer.DraftReady({}) then return end
    local freeSlots = directMailboxSupply(order) and FC.Clients and FC.Clients.GetGenericFreeSlots
        and FC.Clients.GetGenericFreeSlots()
    local probe = action
    local limit
    if directMailboxSupply(order) and not order.mailboxRequest and action.phase == "retrieve-mail" and freeSlots ~= 0
        and ctx.orders.GetMailAttachmentLimit then
        limit = ctx.orders.GetMailAttachmentLimit(order)
        -- A draft probe can choose a smaller stack. Leave the live pickup
        -- quantity unchanged when there are still slots to fill.
        probe = {}
        for key, value in pairs(action) do probe[key] = value end
    end
    local qualified, reason, wantsSplit, stacks = qualifyDraft(ctx, probe)
    if limit and (not stacks or stacks < limit) then return end
    if not qualified and not wantsSplit and reason ~= "mail-split-waiting" then return end
    action = probe
    action.phase, action.carried = "prepare-mail", true
    return {order = order, action = action, carried = true, qualified = qualified, reason = reason, wantsSplit = wantsSplit}
end

function Followup.AutoStageAtMailbox(closed)
    if closed then
        stageRetry, localMailPickup, sourcePickupWake, purchasePickupWaits = nil, nil, nil, {}
        return false
    end
    local ctx = context()
    local orders = ctx and ctx.orders
    if staging or collectingAutomatically or storageMailBusy() or not mailboxOpen()
        or InCombatLockdown and InCombatLockdown() or not (orders and orders.GetOpen and orders.GetRevision and orders.Get)
        or sourcePickupPending() then return false end
    bagPreparationItem = nil
    local openOrders, revision = orders.GetOpen(), orders.GetRevision()
    local activeBatches = {}
    for _, order in ipairs(openOrders) do
        local mail = order.sourceKey == ctx.actor.key and not order.chainStopped and order.mail
        if mail and mail.batchID then activeBatches[mail.batchID] = true end
    end
    local prepared, unresolved
    for _, order in ipairs(openOrders) do
        local mail = order.sourceKey == ctx.actor.key and order.mail
        if mail and order.chainStopped then
            -- A canceled lead cannot send. Recover an unsent batch only when
            -- another member still needs delivery and the originals are verified.
            if mail.batchID == order.id and activeBatches[order.id] and unresolvedShipment(mail) then
                recoverUnsentDraft(ctx, order)
                if orders.GetRevision() ~= revision then return true, nil, order.id end
            end
            mail = nil
        end
        if mail and (order.waitingForGroupedCraft or vendorHoldsMail(ctx, order)) then mail = nil end
        if mail and leadsShipment(order, mail) then
            if unresolvedShipment(mail) then
                unresolved = unresolved or order
            elseif mail.state == "staged" then
                if prepared then return false end
                prepared = order
            end
        end
    end
    if prepared then
        local action = actionFor(ctx, prepared, revision, true)
        if action and action.phase == "send-mail" then return dispatchAutomatic(ctx, action) end
        return false
    end
    if unresolved then return recoverUnsentDraft(ctx, unresolved) end
    local carried, prepare, sources = {}, {}, {}
    for _, order in ipairs(openOrders) do
        local action = actionFor(ctx, order, revision, true)
        if action and action.actorKey == ctx.actor.key and automaticRecipientAllowed(ctx, order) then
            local ready = carriedDraft(ctx, order, action)
            if ready then
                carried[#carried + 1] = ready
            elseif action.phase == "retrieve-mail" and (directMailboxSupply(order)
                or order.chainRootID or order.linkedJobID or order.mailboxRequest == true) then
                sources[#sources + 1] = {order = order, action = action, storageOnly = order.mailboxRequest == true}
            elseif action.phase == "prepare-mail" then
                prepare[#prepare + 1] = {order = order, action = action}
            end
        end
    end
    for _, candidate in ipairs(prepare) do carried[#carried + 1] = candidate end
    local retryOrder, deferredSplits, attemptedPickups = nil, {}, {}
    local function collectFor(recipient)
        for _, source in ipairs(sources) do
            local order = source.order
            if not attemptedPickups[order.id] and (not recipient or order.requesterKey == recipient) then
                attemptedPickups[order.id] = true
                if nativeMailBusy() then
                    retryMaterial(ctx, order)
                    return false, "mail-send-waiting", order.id
                end
                staging = true
                local ok, issued, reason = pcall(collectSourceMail, ctx, order, source.action, true, source.storageOnly)
                staging = nil
                if ok and issued then return true, nil, order.id end
                if ok and (reason == "inventory-unavailable" or reason == "mail-unavailable") then
                    retryOrder = retryOrder or order
                end
            end
        end
    end
    for _, candidate in ipairs(carried) do
        local order, action = candidate.order, candidate.action
        if not candidate.carried then
            local picked, problem, id = collectFor(order.requesterKey)
            if id then return picked, problem, id end
        end
        if not waitForPurchasePickup(ctx, order.requesterKey) then
            if nativeMailBusy() then
                retryMaterial(ctx, order)
                return false, "mail-send-waiting", order.id
            end
            local qualified, reason, wantsSplit = candidate.qualified, candidate.reason, candidate.wantsSplit
            if not candidate.carried then qualified, reason, wantsSplit = qualifyDraft(ctx, action) end
            if reason == "mail-split-waiting" then
                retryMaterial(ctx, order)
                return false, reason, order.id
            end
            if order.procurementReceiptID and wantsSplit and orders.SplitForTrackedMail then
                -- An exact stack may already be available for a later order.
                -- Stage its batch before waiting for a source stack to split.
                deferredSplits[#deferredSplits + 1] = {order = order, action = qualified}
            else
                if (wantsSplit or not order.procurementReceiptID and reason == "mail-no-exact-stack")
                    and orders.SplitForTrackedMail then
                    local issued, problem, id = splitForMail(ctx, order, wantsSplit)
                    if id then return issued, problem, id end
                end
                if qualified then
                    return dispatchAutomatic(ctx, qualified)
                end
            end
            if not retryOrder and (reason == "inventory-unavailable" or reason == "mail-no-exact-stack") then
                retryOrder = order
            end
        end
    end
    local picked, problem, id = collectFor()
    if id then return picked, problem, id end
    for _, candidate in ipairs(deferredSplits) do
        local issued, problem, id = splitForMail(ctx, candidate.order, true)
        if id then return issued, problem, id end
        if candidate.action then
            return dispatchAutomatic(ctx, candidate.action)
        end
    end
    if retryOrder then retryMaterial(ctx, retryOrder) else stageRetry = nil end
    return false
end

local function inboundDelivery(order, recipient)
    local mail = order and order.mail
    if not mail or order.chainStopped or mail.kind ~= "material" or order.requesterKey ~= recipient or mail.recipient ~= recipient
        or mail.sender ~= order.sourceKey or order.sourceKey == recipient or mail.itemID ~= order.itemID
        or order.requestedIdentity and mail.variant ~= order.requestedIdentity
        or mail.returnedAt or mail.state == "returned"
        or settledMail[mail.state] or mail.sendPending or mail.liveDraft
        or order.status ~= "ready" and (order.status ~= "sent" or order.nextActorKey ~= recipient) then return end
    local orderID = type(mail.reference) == "string" and mail.reference:match("^FL%-NET%-(%d+)%-%d+$")
    local quantity, received = mail.quantity, order.receivedQuantity or 0
    if not orderID or tonumber(orderID) ~= (mail.batchID or order.id) or type(quantity) ~= "number" or quantity <= 0
        or quantity % 1 ~= 0 or quantity > order.quantity - received then return end
    return mail, received
end

local function retryAutoCollect(pass, moreCandidates, paceDelay)
    local delay = paceDelay or (moreCandidates and 0 or MAIL_RETRY_DELAYS[pass.retries + 1])
    if not delay or not (C_Timer and C_Timer.After) then return end
    if pass.retry and (pass.retry.paced or not paceDelay and (pass.retry.immediate or not moreCandidates)) then return end
    local retry = {immediate = moreCandidates, paced = paceDelay ~= nil}
    pass.retry = retry
    if not paceDelay and not moreCandidates then pass.retries = pass.retries + 1 end
    C_Timer.After(delay, function()
        if autoCollectPass ~= pass or pass.retry ~= retry then return end
        pass.retry = nil
        Followup.AutoCollectAtMailbox()
    end)
end

local function collectNextDelivery(ctx, pass)
    local orders, recipient = ctx.orders, ctx.actor.key
    local candidates, unobserved = {}, {}
    for _, order in ipairs(orders.GetOpen()) do
        local mail = inboundDelivery(order, recipient)
        if mail and not mail.collectingAt and not vendorHoldsMail(ctx, order) and pass.skipped[order.id] ~= mail.reference then
            local list = mail.state == "inbox" and candidates or unobserved
            list[#list + 1] = order
        end
    end
    for _, order in ipairs(unobserved) do candidates[#candidates + 1] = order end
    local pending = #candidates
    if pending == 0 then return false end
    local delay = pickupDelay()
    if delay > 0 then retryAutoCollect(pass, false, delay); return false end
    if nativeMailBusy() then retryAutoCollect(pass); return false end
    local first, count = pass.cursor % pending, math.min(pending, MAIL_INSPECTIONS_PER_UPDATE)
    for offset = 0, count - 1 do
        local order = candidates[(first + offset) % pending + 1]
        pass.cursor = (first + offset + 1) % pending
        pass.scanned = pass.scanned + 1
        local activeQuantity = order.mail.state == "inbox" and order.mail.quantity
            or orders.GetVerifiedInboxQuantity(order.id)
        if activeQuantity == order.mail.quantity then
            local current = orders.Get(order.id)
            local mail, received = inboundDelivery(current, recipient)
            local active = ctx.inventory.GetCurrentActor()
            if not mail or mail.reference ~= order.mail.reference or mail.quantity ~= activeQuantity
                or not active or active.currentlyActive ~= true or active.key ~= recipient or orders.GetScope(active) ~= ctx.world
                or autoCollectPass ~= pass or not mailboxOpen() then return false end

            -- Lock before the owner call, which may publish a synchronous
            -- receipt. Only definitive pre-dispatch failures can be retried.
            local pick = {id = order.id, reference = mail.reference, quantity = mail.quantity, received = received,
                state = mail.state, reason = mail.reason}
            pass.pending = pick
            local issued, reason
            local collectBatch = mail.batchID and orders.CollectMailBatch
            if collectBatch then
                issued, reason = collectBatch(order.id, mail.reference)
                pick.batch = issued == true
            end
            if not collectBatch or issued == false and reason == "mail-batch-unavailable" then
                issued, reason = orders.CollectMail(order.id, mail.reference)
            end
            pick.dispatched = issued == true
            if issued == false and reason ~= "mail-receipt-unverified" then
                pass.pending = nil
                retryAutoCollect(pass, pass.scanned < pending)
            end
            return issued == true, reason, order.id
        end
    end
    retryAutoCollect(pass, pass.scanned < pending)
    return false
end

function Followup.AutoCollectAtMailbox(closed, inboxChanged)
    if closed == true or not mailboxOpen() then
        localMailPickup, autoCollectPass = nil, nil
        return false
    end
    local ctx = context()
    local orders = ctx and ctx.orders
    if staging or collectingAutomatically or storageMailBusy() or InCombatLockdown and InCombatLockdown() or sourcePickupPending()
        or not (orders and orders.GetOpen and orders.Get and orders.GetVerifiedInboxQuantity and orders.CollectMail)
        or orders.HasMailTransport and not orders.HasMailTransport() then return false end

    local key = ctx.world .. "/" .. ctx.actor.key
    local pass = autoCollectPass
    if not pass or pass.key ~= key then
        pass = {key = key, cursor = 0, retries = 0, scanned = 0, skipped = {}}
        autoCollectPass = pass
    end
    if inboxChanged then pass.scanned, pass.retries = 0, 0 end
    local pending = pass.pending
    if pending then
        local order = orders.Get(pending.id)
        local mail = order and order.mail
        local exact = mail and mail.reference == pending.reference
        if exact and mail.collectingAt then return true, nil, pending.id end
        local collected = exact and mail.state == "collected"
            and order.receivedQuantity == pending.received + pending.quantity
        local partial = exact and pending.batch and mail.state == "inbox"
        if not collected and not partial then
            local failed = exact and mail.state == "uncertain"
                and (pending.dispatched or pending.state ~= mail.state or pending.reason ~= mail.reason)
            if exact and not order.chainStopped and not failed and not settledMail[mail.state] then return false, nil, pending.id end
            -- Another attachment can still be collected. The unresolved receipt
            -- keeps its own journal status and is left for explicit recovery.
            pass.skipped[pending.id] = pending.reference
        end
        pass.pending, pass.scanned, pass.retries, pass.cursor, pass.retry = nil, 0, 0, 0, nil
    end

    collectingAutomatically = true
    local ok, issued, reason, id = pcall(collectNextDelivery, ctx, pass)
    collectingAutomatically = nil
    if not ok then return false, "mail-receipt-unverified" end
    return issued, reason, id
end

return Followup
