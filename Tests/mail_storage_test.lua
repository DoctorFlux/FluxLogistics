local day = 86400
local workPlanBuilds, failWorkPlan
local now = 1760000000
local db, inboxes = {}, { Smith = {}, Banker = {} }
local character, frame, timers, draft, bags, cursor, failPickup, failSend, returns, sends, overflow
local monotonic, headers, attachments, largestSlice = 0, 0, 0, 0
local clientScope, realmScope = "retail", "TestRealm"
local bagSize, lockBags, genericSendAck = 12, false, false
local bagStackLimits = { [501] = 20, [502] = 20 }
local quietInbox, temporaryPickupFailures, nativeMail, portableWire
local slotCalls, wholeCalls = 0, 0
local pickupSpeed, nativeDispatches
local priceStorage, delayStorageBag, delayedAttachment
local function link(id) return "|cffffffff|Hitem:" .. id .. ":0:0|h[Material]|h|r" end
local function item(id, count) return { id = id, count = count } end
local function receive(recipient, mail) table.insert(inboxes[recipient], mail) end
local function mail(index) return inboxes[character][index] end
local function emit(event, ...) frame.OnEvent(frame, event, ...) end
local function pulse(count)
    for _ = 1, count or 8 do
        monotonic = monotonic + 0.25
        local before = attachments
        local work = timers
        timers = {}
        for _, timer in ipairs(work) do
            if not timer.cancelled then
                if timer.due <= monotonic then timer.callback() else timers[#timers + 1] = timer end
            end
        end
        largestSlice = math.max(largestSlice, attachments - before)
    end
end

function GetServerTime() return now end
function GetTime() return monotonic end
function UnitName() return character end
function GetNormalizedRealmName() return realmScope end
function GetCurrentRegion() return 3 end
function UnitFactionGroup() return "Alliance" end
function CreateFrame()
    frame = {
        RegisterEvent = function() end,
        SetScript = function(self, script, fn) self[script] = fn end,
    }
    return frame
end
C_Timer = {
    NewTimer = function(delay, fn)
        local timer = { due = monotonic + delay, callback = fn, Cancel = function(self) self.cancelled = true end }
        timers[#timers + 1] = timer
        return timer
    end,
}
C_Mail = { IsCommandPending = function() return nativeMail and nativeMail.commandPending == true or false end }
function GetInboxNumItems() return #inboxes[character], #inboxes[character] + (overflow or 0) end
function GetInboxHeaderInfo(index)
    headers = headers + 1
    local entry = mail(index)
    if not entry then return end
    local count = 0
    for _ in pairs(entry.items) do count = count + 1 end
    if nativeMail and count == 0 then count = nil end
    return nil, nil, entry.sender, entry.subject, entry.money, entry.cod, (entry.expiresAt - now) / day,
        count, false, entry.returned, false, true, entry.gm
end
function GetInboxText()
    error("mail storage must not read or create letter text")
end
function GetInboxItem(index, slot)
    attachments = attachments + 1
    local attachment = mail(index).items[slot]
    if attachment then return "Material", attachment.id, 123, attachment.count end
end
function GetInboxItemLink(index, slot)
    local attachment = mail(index).items[slot]
    return attachment and link(attachment.id)
end
function InboxItemCanDelete(index) return mail(index).returned == true end
local function deliverReturn(owner, index)
    local entry = table.remove(inboxes[owner], index)
    local recipient = entry.sender:match("^[^-]+")
    entry.sender, entry.subject, entry.returned = owner, "Returned: " .. entry.subject, true
    entry.expiresAt = now + 30 * day
    receive(recipient, entry)
end
function ReturnInboxItem(index)
    returns = returns + 1
    deliverReturn(character, index)
    if not quietInbox then emit("MAIL_INBOX_UPDATE") end
end
local function addToBags(attachment)
    local remaining = attachment.count
    local maximum = bagStackLimits[attachment.id] or math.huge
    for _, stack in pairs(bags) do
        if stack.id == attachment.id and stack.count < maximum then
            local moved = math.min(remaining, maximum - stack.count)
            stack.count, remaining = stack.count + moved, remaining - moved
            if remaining == 0 then return end
        end
    end
    for slot = 1, bagSize do
        if not bags[slot] then
            local moved = math.min(remaining, maximum)
            bags[slot], remaining = item(attachment.id, moved), remaining - moved
            if remaining == 0 then return end
        end
    end
end
function TakeInboxItem(index, slot)
    if nativeDispatches then nativeDispatches[#nativeDispatches + 1] = {kind = "take", at = monotonic} end
    slotCalls = slotCalls + 1
    if failPickup then emit("MAIL_FAILED"); return end
    if temporaryPickupFailures and temporaryPickupFailures > 0 then
        temporaryPickupFailures = temporaryPickupFailures - 1
        emit("MAIL_FAILED")
        return
    end
    local entry = mail(index)
    if delayStorageBag then delayedAttachment = entry.items[slot]
    else addToBags(entry.items[slot]) end
    entry.items[slot] = nil
    if not next(entry.items) and not nativeMail then table.remove(inboxes[character], index) end
    if not quietInbox then
        emit("MAIL_SUCCESS")
        emit("MAIL_INBOX_UPDATE")
    end
end
NUM_BAG_SLOTS = 0
C_Container = {
    GetContainerNumSlots = function() return bagSize end,
    GetContainerNumFreeSlots = function()
        local empty = 0
        for slot = 1, bagSize do if not bags[slot] then empty = empty + 1 end end
        return empty, 0
    end,
    GetContainerItemInfo = function(_, slot)
        local stack = bags[slot]
        if stack then return { hyperlink = link(stack.id), stackCount = stack.count, isLocked = lockBags } end
    end,
    PickupContainerItem = function(_, slot) cursor, bags[slot] = bags[slot], nil end,
    SplitContainerItem = function(_, slot, count)
        cursor = item(bags[slot].id, count)
        bags[slot].count = bags[slot].count - count
    end,
}
function GetCursorInfo() if cursor then return "item" end end
function ClearCursor() if cursor then addToBags(cursor); cursor = nil end end
function ClickSendMailItemButton(slot, clear)
    if clear and draft[slot] then
        addToBags(draft[slot])
        draft[slot] = nil
    else
        draft[slot], cursor = cursor, nil
        if nativeMail and nativeMail.lateDraft and draft[slot] then
            nativeMail.lateDraft, nativeMail.pendingDraft = nil, slot
        end
    end
end
function HasSendMailItem(slot) return draft[slot] ~= nil end
function GetSendMailItem(slot)
    if nativeMail and nativeMail.pendingDraft == slot then return end
    local attachment = draft[slot]
    if attachment then return "Material", attachment.id, 123, attachment.count end
end
function GetSendMailItemLink(slot)
    if nativeMail and nativeMail.pendingDraft == slot then return end
    return draft[slot] and link(draft[slot].id)
end
function SendMail(recipient, subject, body)
    if nativeDispatches then nativeDispatches[#nativeDispatches + 1] = {kind = "send", at = monotonic} end
    assert(body == "", "storage and relay sends leave the native body empty")
    if failSend then emit("MAIL_FAILED"); return end
    sends = sends + 1
    receive(recipient:match("^[^-]+"), {
        sender = character, subject = subject, body = body, expiresAt = now + 30 * day, items = draft,
    })
    draft = {}
    if nativeMail and nativeMail.deferTypedSendAck then
        nativeMail.commandPending = true
    else
        emit(genericSendAck and "MAIL_SUCCESS" or "MAIL_SEND_SUCCESS")
    end
end

local function login(name)
    character, timers, draft, bags, cursor = name, {}, {}, {}, nil
    local callbacks = {}
    local ns = { target = clientScope, enchantingTarget = clientScope, state = { db = db, characterKey = "player-" .. name } }
    function ns:On(event, fn) callbacks[event] = fn end
    function ns:Emit() end
    ns.L = {}
    assert(loadfile("../_FluxUI/Mail/StorageLocale.lua"))("_FluxUI", { MailStorageContext = ns })
    assert(loadfile("../_FluxUI/Mail/MailStorageTransfer.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} })
    assert(loadfile("../_FluxUI/Mail/MailStorageRecipients.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} })
    assert(loadfile("../_FluxUI/Mail/MailStoragePacking.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} })
    if workPlanBuilds then
        local build = ns.MailStoragePacking.BuildMailboxPlan
        ns.MailStoragePacking.BuildMailboxPlan = function(...)
            if workPlanBuilds then workPlanBuilds = workPlanBuilds + 1 end
            if failWorkPlan then
                failWorkPlan = nil
                error("fixture plan failure")
            end
            return build(...)
        end
    end
    assert(loadfile("../_FluxUI/Mail/MailStorageRelayChoice.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} })
    assert(loadfile("../_FluxUI/Mail/MailStorageEnvelope.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} })
    if portableWire then assert(loadfile("../_FluxUI/Mail/MailStorageWire.lua"))("_FluxUI", { MailStorageContext = ns, Flux = {} }) end
    local account = { GetCharacters = function()
        return { { key = "Courier-TestRealm", guid = "player-Courier", roles = { banker = true } } }
    end }
    local inventory = { Store = { ResolveAccountRecipient = function(address) return address end } }
    local last
    local mail = pickupSpeed and {
        NotePickup = function() last = monotonic end,
        GetPickupDelay = function() return last and math.max(0, last + pickupSpeed - monotonic) or 0 end,
    }
    local owner = { MailStorageContext = ns, Flux = { AccountInventory = account, Inventory = inventory, Mail = mail } }
    if priceStorage then
        local guids = {["player-Smith"] = "Player-1-00000001", ["player-Banker"] = "Player-1-00000002"}
        UnitGUID = function() return guids["player-" .. character] end
        inventory.Store.GetSyncDB = function() return db end
        owner.Flux.Client = {branch = "live"}
        owner.Flux.Item = {GetInfo = function(id) return "Material", link(id) end}
        assert(loadfile("../_FluxUI/Inventory/AcquisitionCosts.lua"))("_FluxUI", owner)
        local costs = owner.Flux.AcquisitionCosts
        local ownerForGUID = costs.OwnerForGUID
        costs.OwnerForGUID = function(key) return ownerForGUID(guids[key] or key) end
    end
    assert(loadfile("../_FluxUI/Mail/MailStorage.lua"))("_FluxUI", owner)
    callbacks.READY()
    return ns.MailStorage, ns.MailStorageWire, owner.Flux.AcquisitionCosts
end
local function openMailbox(frames)
    emit("MAIL_SHOW")
    emit("MAIL_INBOX_UPDATE")
    pulse(frames)
end

returns, sends = 0, 0
login("Banker")
local smith = login("Smith")
openMailbox()
draft[1], draft[12] = item(72, 10), item(73, 4)
assert(not smith.Deposit("Other"), "only an account character may receive a storage parcel")
assert(smith.Deposit("Banker"), "deposit includes the native draft's final attachment slot")
pulse()
assert(sends == 1 and #inboxes.Banker == 1)
assert(smith.HasCharacterDependencies({key = "Banker-TestRealm", name = "Banker", realm = "TestRealm"})
    and smith.HasCharacterDependencies({guid = "player-Smith"})
    and not smith.HasCharacterDependencies({guid = "player-Stranger"})
    and not smith.HasCharacterDependencies({key = "Stranger-TestRealm", name = "Stranger", realm = "TestRealm"}),
    "a sent storage parcel protects its two participants before the receiver opens mail")
emit("MAIL_CLOSED")

local original = inboxes.Banker[1]
local banker = login("Banker")
openMailbox()
assert(FluxLogistics_HasUnreadOrdinaryMail() == false, "a complete unread storage-only inbox suppresses the badge")
overflow = 1
emit("MAIL_INBOX_UPDATE")
pulse()
assert(FluxLogistics_HasUnreadOrdinaryMail() == nil, "unseen overflow may contain ordinary mail")
overflow = 0
emit("MAIL_INBOX_UPDATE")
pulse()
emit("MAIL_CLOSED")
assert(FluxLogistics_HasUnreadOrdinaryMail() == false, "the last scan remains valid after closing")
emit("UPDATE_PENDING_MAIL")
assert(FluxLogistics_HasUnreadOrdinaryMail() == nil, "new pending mail invalidates the last verified classification")
receive("Banker", { sender = "Other", subject = original.subject, expiresAt = now + day, items = { item(72, 99) } })
receive("Banker", { sender = "Smith", subject = original.subject, expiresAt = now + day, items = { item(72, 99) }, cod = 100 })
openMailbox()
assert(FluxLogistics_IsStorageMail(1) and not FluxLogistics_IsStorageMail(2) and not FluxLogistics_IsStorageMail(3))
assert(FluxLogistics_HasUnreadOrdinaryMail() == true, "ordinary unread mail stays visible beside storage")
assert(banker.Count(72) == 10 and banker.Inventory()[1].live)
assert(banker.View().entries[1].expiresAt == original.expiresAt)
local firstParcel = banker.View().entries[1].id
assert(banker.GetParcelTiming(firstParcel).expectedReturnAt == original.expiresAt)
emit("MAIL_CLOSED")
assert(not banker.Inventory()[1].live, "closed mail stock remains a cached observation")

-- Native inbox updates can move rows or refresh ordinary mail without changing a storage plan.
workPlanBuilds = 0
banker = login("Banker")
openMailbox()
local savedEntry = banker.View().entries[1]
local headerReads, attachmentReads = headers, attachments
inboxes.Banker[1], inboxes.Banker[2] = inboxes.Banker[2], inboxes.Banker[1]
emit("MAIL_INBOX_UPDATE")
pulse()
assert(headers == headerReads + #inboxes.Banker and attachments == attachmentReads
    and banker.View().entries[1] == savedEntry and workPlanBuilds == 1,
    "unchanged storage rows keep the work plan after every native header is rechecked")
inboxes.Banker[1], inboxes.Banker[2] = inboxes.Banker[2], inboxes.Banker[1]
original.expiresAt = original.expiresAt - 300
emit("MAIL_INBOX_UPDATE")
pulse()
assert(banker.View().entries[1] ~= savedEntry and workPlanBuilds == 2,
    "a verified change to a storage row replaces the work plan")
failWorkPlan = true
original.expiresAt = original.expiresAt - 300
emit("MAIL_INBOX_UPDATE")
local planBuilt, planError = pcall(pulse)
assert(not planBuilt and planError:find("fixture plan failure", 1, true))
emit("MAIL_INBOX_UPDATE")
pulse()
assert(workPlanBuilds == 4, "a failed rebuild retries the latest rows after the next inbox update")
emit("MAIL_CLOSED")
openMailbox()
assert(workPlanBuilds == 5, "a new mailbox session builds its own work plan")
emit("MAIL_CLOSED")
workPlanBuilds = nil

now = original.expiresAt - day - 1
pulse()
assert(returns == 0, "renewal never acts with the mailbox closed")
openMailbox()
assert(returns == 0, "renewal waits until exactly 24 hours remain")
emit("MAIL_CLOSED")
now = now + 1
openMailbox()
assert(returns == 1 and #inboxes.Banker == 2 and banker.Count(72) == 0)
emit("MAIL_CLOSED")

smith = login("Smith")
bags[1] = item(72, 20)
failPickup = true
openMailbox()
assert(smith.View().waiting and sends == 1, "failed pickup pauses renewal without sending")
failPickup, failSend = false, true
emit("BAG_UPDATE_DELAYED")
pulse(24)
pulse(12)
assert(smith.View().waiting and sends == 1, "a rejected send keeps renewal queued")
failSend = false
emit("BAG_UPDATE_DELAYED")
pulse(24)
pulse(12)
assert(sends == 2 and bags[1].count == 20, "renewal sends just the withdrawn quantities even after stack merging")
assert(not smith.View().waiting and #inboxes.Banker == 3)
emit("MAIL_CLOSED")

banker = login("Banker")
openMailbox()
local view = banker.View()
assert(#view.entries == 1 and view.entries[1].expiresAt == now + 30 * day)
local parcel = view.entries[1]
local slot = parcel.items[1].itemID == 73 and parcel.items[1].slot or parcel.items[2].slot
assert(banker.Take(parcel.id, slot), "manual pickup finds the current inbox index for a storage attachment")
pulse()
assert(banker.Count(73) == 0 and banker.Count(72) == 10)
assert(#inboxes.Banker == 3, "manual pickup leaves ordinary mail and the other attachment alone")
banker.SetAutoRenew(false)
assert(banker.Renew(parcel.id), "an explicit renewal returns the parcel even with automatic renewal disabled")
pulse()
assert(returns == 2)
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(sends == 3 and not smith.View().waiting, "explicit renewal completes on the original sender")
smith.SetAutoRenew(true)
emit("MAIL_CLOSED")

banker = login("Banker")
openMailbox()
local expiring = banker.View().entries[1]
assert(expiring and not expiring.returned)
emit("MAIL_CLOSED")
now = expiring.expiresAt + 1
smith = login("Smith")
assert(smith.GetParcelTiming(expiring.id).awaitingReturn, "the native return deadline is available after character switches")
openMailbox()
assert(sends == 3, "an elapsed timestamp alone never authorizes forwarding")
deliverReturn("Banker", #inboxes.Banker)
emit("MAIL_INBOX_UPDATE")
pulse(1)
assert(smith.GetParcelTiming(expiring.id).returnedAt == now)
pulse(16)
assert(sends == 4 and returns == 2, "server-expired mail is verified and sent back to its original holder")

smith.SetAutoRenew(false)
assert(#smith.Recipients() == 1 and smith.Recipients()[1].address == "Banker-TestRealm")
draft[1] = item(89, 7)
assert(not smith.Deposit("Smith"), "the current character cannot be a direct recipient")
assert(smith.DepositSelf(), "self storage chooses the confirmed alt without the native To field")
pulse()
local relay = smith.GetRelayActions()[1]
assert(sends == 5 and relay.phase == "visit-alt" and relay.alt == "Banker-TestRealm" and relay.confirmedSent)
emit("MAIL_CLOSED")

banker = login("Banker")
failPickup = true
openMailbox()
assert(banker.Count(89) == 0, "in-transit self deposits stay out of bank and crafting stock")
assert(FluxLogistics_IsStorageMail(#inboxes.Banker), "bulk looting also excludes the relay parcel")
assert(banker.View().waiting and banker.GetRelayActions()[1].phase == "waiting")
assert(not banker.ResumeRelay("different-parcel"))
failPickup, lockBags, genericSendAck = false, true, true
emit("BAG_UPDATE_DELAYED")
pulse(3)
assert(sends == 5, "a temporarily locked receipt stays in bags until the native unlock")
lockBags = false
emit("ITEM_LOCK_CHANGED")
pulse(16)
assert(sends == 6 and #banker.GetRelayActions() == 0,
    "the alt sends fresh storage back with auto-renew off and its Pending work ends on confirmation")
genericSendAck = false
emit("MAIL_CLOSED")

smith = login("Smith")
openMailbox()
assert(#smith.GetRelayActions() == 0 and smith.Count(89) == 7,
    "seeing the fresh home parcel clears pending and turns the items into ordinary storage stock")
emit("MAIL_CLOSED")

inboxes.Smith, inboxes.Banker = {}, {}
smith = login("Smith")
openMailbox()
draft[1] = item(91, 4)
local beforeDelayedRelay = sends
assert(smith.DepositSelf())
pulse()
local delayedRelay = smith.GetRelayActions()[1].id
emit("MAIL_CLOSED")
banker = login("Banker")
SendMailNameEditBox = { GetText = function() return "An unrelated draft" end }
openMailbox()
local delayedDeadline = banker.GetParcelTiming(delayedRelay).expectedReturnAt
assert(delayedDeadline and sends == beforeDelayedRelay + 1, "an unrelated draft blocks pickup without losing the relay")
emit("MAIL_CLOSED")
SendMailNameEditBox = nil
now = delayedDeadline + 1
smith = login("Smith")
assert(smith.GetRelayActions()[1].phase == "return-expected")
openMailbox()
assert(sends == beforeDelayedRelay + 1, "the expected return does not send anything before actual receipt")
deliverReturn("Banker", 1)
emit("MAIL_INBOX_UPDATE")
pulse(16)
assert(sends == beforeDelayedRelay + 2 and smith.GetRelayActions()[1].phase == "visit-alt",
    "an expired outbound self deposit resumes its original route")
emit("MAIL_CLOSED")
banker = login("Banker")
openMailbox(20)
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(sends == beforeDelayedRelay + 3 and #smith.GetRelayActions() == 0 and smith.Count(91) == 4)
emit("MAIL_CLOSED")

local function testCombinedReturns(label, sizes, expectedSizes)
    inboxes.Smith, inboxes.Banker = {}, {}
    local priorSends, contents = sends, 0
    for index, count in ipairs(sizes) do
        local id = label .. "-" .. index
        db.mailStorage.parcels[id] = { sender = "player-Smith", recipient = "player-Banker", renewing = true }
        local stacks = {}
        for i = 1, count do
            contents = contents + 1
            stacks[i] = item(300 + contents, contents)
        end
        receive("Smith", {
            sender = "Banker", returned = true, subject = "Returned: Flux Storage " .. id,
            expiresAt = now + 30 * day, items = stacks,
        })
    end
    local sender = login("Smith")
    sender.SetAutoRenew(true)
    openMailbox(100)
    assert(sends == priorSends + #expectedSizes and #inboxes.Smith == 0, "renewal combines returns within the active capacity")
    for index, count in ipairs(expectedSizes) do assert(#inboxes.Banker[index].items == count) end
    local observed = {}
    for _, envelope in ipairs(inboxes.Banker) do
        for _, stack in pairs(envelope.items) do
            assert(not observed[stack.id] and stack.count == stack.id - 300, "each attachment is preserved exactly once")
            observed[stack.id] = true
        end
    end
    for index = 1, contents do assert(observed[300 + index]) end
    emit("MAIL_CLOSED")
    return sender
end
local combined = testCombinedReturns("six-plus-six", {6, 6}, {12})
assert(combined.GetParcelTiming("six-plus-six-1").renewedTo == combined.GetParcelTiming("six-plus-six-2").renewedTo)
testCombinedReturns("partial", {8, 8, 7}, {12, 11})
bagSize = 5
testCombinedReturns("capacity-limited", {6, 6}, {5, 5, 2})
bagSize = 12

quietInbox = true
temporaryPickupFailures = 3
workPlanBuilds = 0
testCombinedReturns("quiet-queue", {12, 12, 12}, {12, 12, 12})
assert(workPlanBuilds == 2, "three acknowledged batches reuse the opening plan until the final inbox refresh")
workPlanBuilds = nil
assert(temporaryPickupFailures == 0)
temporaryPickupFailures = nil
inboxes.Smith, inboxes.Banker = {}, {}
for index = 1, 3 do
    local id = "quiet-due-" .. index
    db.mailStorage.parcels[id] = { sender = "player-Smith", recipient = "player-Banker" }
    receive("Banker", {
        sender = "Smith", subject = "Flux Storage " .. id, expiresAt = now + day,
        items = { item(510 + index, 1) },
    })
end
local beforeQuietReturns = returns
banker = login("Banker")
openMailbox(40)
assert(returns == beforeQuietReturns + 3 and #inboxes.Banker == 0,
    "every due parcel returns with no separate inbox notification")
emit("MAIL_CLOSED")
quietInbox = nil

local lootLimit = 12
function AutoLootMailItem(index)
    wholeCalls = wholeCalls + 1
    local entry = mail(index)
    if nativeMail and nativeMail.holdCommand then nativeMail.commandPending = true end
    local moved = 0
    for slot = 16, 1, -1 do
        if entry.items[slot] and moved < lootLimit then
            local attachment = entry.items[slot]
            if nativeMail and nativeMail.lateBag then
                nativeMail.lateBag[#nativeMail.lateBag + 1] = attachment
            else
                addToBags(attachment)
            end
            entry.items[slot] = nil
            moved = moved + 1
            if nativeMail and nativeMail.itemSuccess then emit("MAIL_SUCCESS", attachment.id) end
        end
    end
    if next(entry.items) then
        if not (nativeMail and nativeMail.itemSuccess) then emit("MAIL_FAILED") end
    else
        if not nativeMail then table.remove(inboxes[character], index) end
        if not (nativeMail and nativeMail.itemSuccess) then emit("MAIL_SUCCESS") end
    end
    emit("MAIL_INBOX_UPDATE")
end
local previousSlotCalls = slotCalls
testCombinedReturns("whole-envelope", {12}, {12})
assert(wholeCalls == 1 and slotCalls == previousSlotCalls, "a verified full parcel takes one native loot command")
lootLimit = 5
testCombinedReturns("whole-partial-receipt", {12}, {12})
assert(wholeCalls == 4 and slotCalls == previousSlotCalls,
    "native bulk retries collect only the verified remainder after a moving partial result")
local autoLootNative = AutoLootMailItem
AutoLootMailItem = nil

inboxes.Smith, inboxes.Banker = {}, {}
smith = login("Smith")
openMailbox()
smith.SetAutoRenew(false)
local beforeBatchedRelay = sends
for source = 1, 2 do
    for slot = 1, 6 do draft[slot] = item(400 + (source - 1) * 6 + slot, 1) end
    assert(smith.DepositSelf())
    pulse()
end
assert(#smith.GetRelayActions() == 2)
emit("MAIL_CLOSED")
banker = login("Banker")
openMailbox(75)
assert(sends == beforeBatchedRelay + 3 and #inboxes.Smith == 1 and #inboxes.Smith[1].items == 12,
    "two six-stack self deposits share one trip back")
assert(#banker.GetRelayActions() == 0, "a confirmed batch clears both Pending rows on the relay alt")
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(#smith.GetRelayActions() == 0 and #smith.View().entries == 1, "one home envelope settles both relay requests")
emit("MAIL_CLOSED")

inboxes.Smith, inboxes.Banker = {}, {}
smith = login("Smith")
openMailbox()
local beforeMixedRelay = sends
for source = 1, 2 do
    for slot = 1, 12 do draft[slot] = item(slot <= 6 and 501 or 502, 20) end
    assert(smith.DepositSelf())
    pulse()
end
assert(#smith.GetRelayActions() == 2)
emit("MAIL_CLOSED")
banker = login("Banker")
openMailbox(100)
assert(sends == beforeMixedRelay + 4 and #inboxes.Smith == 2 and #inboxes.Banker == 0)
local mixedReceived = {}
for _, envelope in ipairs(inboxes.Smith) do
    assert(#envelope.items == 12, "grouping keeps both outgoing parcels full")
    local id = envelope.items[1].id
    assert(not mixedReceived[id], "the two exact item identities go in separate outgoing parcels")
    for _, stack in ipairs(envelope.items) do
        assert(stack.id == id and stack.count == 20, "each full outgoing parcel has one matching stack type")
    end
    mixedReceived[id] = true
end
assert(mixedReceived[501] and mixedReceived[502])
assert(#banker.GetRelayActions() == 0, "the final confirmed mixed-parcel send clears Pending on the relay alt")
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(#smith.GetRelayActions() == 0 and smith.Count(501) == 240 and smith.Count(502) == 240,
    "split-source forwarding settles both relay records and preserves every item")
emit("MAIL_CLOSED")

inboxes.Smith, inboxes.Banker = {}, {}
bagSize, lootLimit, AutoLootMailItem = 24, 12, autoLootNative
smith = login("Smith")
openMailbox()
local beforeBulkRelay, beforeBulkLoot, beforeBulkSlots = sends, wholeCalls, slotCalls
for source = 1, 2 do
    for slot = 1, 12 do draft[slot] = item(slot <= 6 and 501 or 502, 20) end
    assert(smith.DepositSelf())
    pulse()
end
emit("MAIL_CLOSED")
banker = login("Banker")
openMailbox(1)
for _ = 1, 40 do
    if sends == beforeBulkRelay + 3 then break end
    pulse(1)
end
assert(sends == beforeBulkRelay + 3, "the first sorted draft is sent before closing")
assert(wholeCalls == beforeBulkLoot + 2 and slotCalls == beforeBulkSlots and #inboxes.Banker == 0,
    "sorting two full relay parcels collects both in two native operations")
emit("MAIL_CLOSED")
local stillCarried = bags
banker = login("Banker")
bags = stillCarried
emit("MAIL_SHOW")
pulse(30)
assert(sends == beforeBulkRelay + 4 and #inboxes.Smith == 2, "the second sorted draft sends automatically after reopening")
assert(wholeCalls == beforeBulkLoot + 2 and slotCalls == beforeBulkSlots)
local bulkReceived = {}
for _, envelope in ipairs(inboxes.Smith) do
    local id = envelope.items[1].id
    assert(#envelope.items == 12 and not bulkReceived[id])
    for _, stack in ipairs(envelope.items) do assert(stack.id == id and stack.count == 20) end
    bulkReceived[id] = true
end
assert(bulkReceived[501] and bulkReceived[502])
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(#smith.GetRelayActions() == 0 and smith.Count(501) == 240 and smith.Count(502) == 240)
emit("MAIL_CLOSED")
bagSize, AutoLootMailItem = 12, nil

local function testSortedRelay(capacity, kinds, reopen, layout)
    inboxes.Smith, inboxes.Banker = {}, {}
    bagSize, lootLimit, AutoLootMailItem = capacity, 12, autoLootNative
    local stacksPerKind = 12 / kinds
    local sourceCount = layout and #layout or kinds
    for offset = 1, kinds do bagStackLimits[500 + offset] = 20 end
    smith = login("Smith")
    openMailbox()
    local beforeSend, beforeBulk, beforeSingle = sends, wholeCalls, slotCalls
    for source = 1, sourceCount do
        local slot = 0
        for offset = 1, kinds do
            local quantity = layout and layout[source][offset] or stacksPerKind
            for _ = 1, quantity do
                slot = slot + 1
                draft[slot] = item(500 + offset, 20)
            end
        end
        assert(slot == 12)
        assert(smith.DepositSelf())
        pulse()
    end
    emit("MAIL_CLOSED")
    banker = login("Banker")
    openMailbox(1)
    if reopen then
        for _ = 1, 90 do
            if sends == beforeSend + sourceCount + 1 then break end
            pulse(1)
        end
        assert(sends == beforeSend + sourceCount + 1, "the first outgoing draft is confirmed before closing")
        emit("MAIL_CLOSED")
        local carried = bags
        banker = login("Banker")
        bags = carried
        emit("MAIL_SHOW")
    end
    pulse(140)
    assert(sends == beforeSend + sourceCount + kinds and #inboxes.Smith == kinds and #inboxes.Banker == 0)
    if capacity == sourceCount * 12 then
        assert(wholeCalls == beforeBulk + sourceCount and slotCalls == beforeSingle,
            "each mixed source envelope needs exactly one native bulk pickup across the full plan")
    end
    local delivered = {}
    for _, envelope in ipairs(inboxes.Smith) do
        local id = envelope.items[1].id
        assert(#envelope.items == 12 and not delivered[id],
            "every outgoing envelope is full and spends its slots on one matching item")
        for _, stack in ipairs(envelope.items) do
            assert(stack.id == id and stack.count == 20,
                "the lower-command pickup path must preserve the sorted parcel")
        end
        delivered[id] = true
    end
    assert(#banker.GetRelayActions() == 0)
    emit("MAIL_CLOSED")
    smith = login("Smith")
    openMailbox()
    assert(#smith.GetRelayActions() == 0)
    for offset = 1, kinds do
        assert(delivered[500 + offset] and smith.Count(500 + offset) == 240,
            "all matching stacks arrive exactly once")
    end
    emit("MAIL_CLOSED")
end

testSortedRelay(12, 2, false)
testSortedRelay(36, 3, false, {{6, 3, 3}, {6, 3, 3}, {0, 6, 6}})
testSortedRelay(72, 6, true)
bagSize, AutoLootMailItem = 12, nil
for id = 503, 506 do bagStackLimits[id] = nil end

inboxes.Smith, inboxes.Courier = {}, {}
FluxUI_GetMailAlts = function()
    return {
        { name = "Faraway", address = "Faraway-OtherRealm", realm = "OtherRealm", faction = "Alliance",
            sameAccount = true, source = "Alt", label = "Faraway-OtherRealm [Other realm]" },
        { name = "Courier", address = "Courier-TestRealm", realm = "TestRealm", faction = "Alliance",
            sameAccount = true, source = "Alt", label = "Courier-TestRealm [Same realm]" },
        { name = "Outsider", address = "Outsider-TestRealm", realm = "TestRealm", faction = "Alliance",
            sameAccount = false, source = "Contact" },
    }
end
smith = login("Smith")
openMailbox()
draft[1] = item(504, 2)
local contactRoster = smith.Recipients(nil, true)
assert(#contactRoster == 2 and contactRoster[1].name == "Faraway" and not contactRoster[1].eligible
    and contactRoster[2].name == "Courier" and contactRoster[2].eligible
    and contactRoster[2].label == "Courier-TestRealm [Same realm]", "the menu keeps FluxUI's rows, labels and order")
assert(#smith.Recipients() == 1 and not smith.Deposit("Outsider"))
assert(smith.DepositSelf(), "an assigned alt already confirmed by FluxUI needs no prior mailbox visit")
pulse()
assert(smith.GetRelayActions()[1].alt == "Courier-TestRealm" and not db.mailStorage.characters["player-Courier"])
emit("MAIL_CLOSED")
local courier = login("Courier")
assert(courier.GetRelayActions()[1].phase == "relay", "the alt's first login binds existing parcels before the mailbox opens")
openMailbox(20)
emit("MAIL_CLOSED")
smith = login("Smith")
openMailbox()
assert(#smith.GetRelayActions() == 0 and smith.Count(504) == 2)
local delegated = {
    name = "Banker", address = "Banker-TestRealm", realm = "TestRealm", faction = "Alliance",
    sameAccount = false, source = "Alt",
}
FluxUI_GetMailAlts = function() return { delegated } end
assert(smith.Recipients()[1].key == "player-Banker", "a captured own alt remains confirmed when the provider delegates")
delegated.guid = "conflicting-player"
assert(not smith.Recipients(nil, true)[1].eligible, "a conflicting player identity cannot inherit the saved ownership")
FluxUI_GetMailAlts = function() return {} end
assert(#smith.Recipients(nil, true) == 0, "an empty FluxUI Alts menu is authoritative")
FluxUI_GetMailAlts = nil
emit("MAIL_CLOSED")

-- A full inbox needs one attachment read per stack on first scan. Subsequent
-- inbox-event bursts reuse verified attachments and produce no idle polling.
inboxes.Banker = {}
for index = 1, 100 do
    local id = "fixture-" .. index
    db.mailStorage.parcels[id] = { sender = "player-Smith", recipient = "player-Banker" }
    local items = {}
    for slot = 1, 12 do items[slot] = item(50 + slot, 10 + index) end
    receive("Banker", { sender = "Smith", subject = "Flux Storage " .. id, expiresAt = now + 30 * day, items = items })
end
banker = login("Banker")
headers, attachments, largestSlice = 0, 0, 0
openMailbox(40)
assert(#banker.View().entries == 100 and headers == 100 and attachments == 1200)
assert(largestSlice <= 48, "cold mail scans read at most four full parcels per slice")
local storedEntries = banker.View().entries
local headerCount = headers
assert(FluxLogistics_IsStorageMail(1, "Flux Storage fixture-1", "Smith", 0, 0, false, false))
assert(headers == headerCount, "FluxUI reuses its native header fields")
for _ = 1, 20 do emit("MAIL_INBOX_UPDATE") end
pulse(8)
assert(headers == 200 and attachments == 1200, "a burst coalesces into one header-only scan")
assert(banker.View().entries == storedEntries, "unchanged parcels preserve the bank grid projection")
local stack = banker.FindCollectibleAttachment(55, 33)
assert(stack.index == 23 and stack.slot == 5 and stack.count == 33, "crafting finds and verifies one cached stack")
assert(headers == 201 and attachments == 1201)
local expiryWake = timers[1]
assert(#timers == 1 and expiryWake.due > monotonic + 29 * day, "only the parcel expiry can wake the idle mailbox")
pulse(100)
assert(headers == 201 and attachments == 1201 and #timers == 1 and timers[1] == expiryWake,
    "an idle mailbox performs no background scans or periodic wakes")
emit("MAIL_CLOSED")
assert(expiryWake.cancelled, "closing the mailbox cancels the expiry wake")

-- Reproduce the Anniversary account's legacy recipient shape with a delegated overlay.
clientScope, realmScope = "anniversary", "ExampleRealm"
db = { mailStorage = { characters = {
    ["player-Priestalt"] = { name = "Priestalt", address = "Priestalt-ExampleRealm", realm = realmScope },
    ["player-Magealt"] = { name = "Magealt", address = "Magealt-ExampleRealm", realm = realmScope },
} } }
inboxes.Bankalt, inboxes.Priestalt, inboxes.Magealt = {}, {}, {}
FluxUIInventoryDB = { Characters = {
    ["Priestalt-ExampleRealm"] = { details = { faction = "Alliance", race = "Draenei", realm = realmScope } },
    ["Magealt-ExampleRealm"] = { details = { faction = "Alliance", race = "Gnome", realm = realmScope } },
} }
FluxUI_GetMailAlts = function()
    return {
        { name = "Priestalt", address = "Priestalt-ExampleRealm", sameAccount = false, source = "Alt" },
        { name = "Magealt", address = "Magealt-ExampleRealm", sameAccount = false, source = "Alt" },
    }
end
local bankAlt = login("Bankalt")
openMailbox()
for slot = 1, 12 do draft[slot] = item(600 + slot, 1) end
local anniversaryAlts = bankAlt.Recipients(nil, true)
assert(#anniversaryAlts == 2 and anniversaryAlts[1].eligible and anniversaryAlts[2].eligible,
    "both same-realm Anniversary alts recover faction and ownership from existing records")
assert(bankAlt.Deposit("Priestalt-ExampleRealm"))
pulse()
assert(#inboxes.Priestalt[1].items == 12, "ordinary attachments send through the recovered route")
emit("MAIL_CLOSED")

-- A complete receipt can still be waiting for its matching bag update.
FluxUI_GetMailAlts, FluxUIInventoryDB = nil, nil
clientScope, realmScope = "retail", "TestRealm"
db, inboxes = {}, {Smith = {}, Banker = {}}
login("Banker")
smith = login("Smith")
local lateID = "late-withdrawal"
local lateItem = {itemID = 701, identity = "item:701:0:0", count = 3, slot = 1, parcelID = lateID}
db.mailStorage.parcels[lateID] = {sender = "player-Smith", recipient = "player-Banker"}
local lateTransfer = {
    source = lateID, sources = {[lateID] = true}, items = {lateItem}, taken = {},
    baseline = {}, withdrawal = {item = lateItem, before = 0, attachments = 1},
    paused = true, pauseReason = "mailStorageResumeFailed",
}
db.mailStorage.transfers["player-Smith"] = lateTransfer
local beforeLate = sends
openMailbox()
assert(lateTransfer.paused and lateTransfer.withdrawal and sends == beforeLate,
    "an earlier inbox update cannot claim a withdrawal before the matching bag delta exists")
bags[1] = item(701, 3)
emit("BAG_UPDATE_DELAYED")
pulse()
assert(not lateTransfer.withdrawal and #lateTransfer.taken == 1 and sends == beforeLate + 1,
    "the late bag delta reconciles and sends the paused transfer without a manual wake")
emit("MAIL_CLOSED")

-- A native mail link can be complete before its maximum stack size is cached.
db, inboxes = {}, {Smith = {}, Banker = {}}
login("Banker")
smith = login("Smith")
local coldID = "cold-bag-metadata"
db.mailStorage.parcels[coldID] = {sender = "player-Smith", recipient = "player-Banker"}
receive("Smith", {sender = "Banker", subject = "Returned: Flux Storage " .. coldID,
    expiresAt = now + 30 * day, items = {item(702, 1)}, returned = true})
local previousItemAPI, previousBagSize = C_Item, bagSize
local itemDataReady = false
C_Item = {GetItemInfo = function(query)
    if itemDataReady and query == link(702) then return unpack({[8] = 20}, 1, 8) end
end}
bagSize, bags[1] = 1, item(702, 2)
local beforeCold, beforeColdSlots = sends, slotCalls
openMailbox()
local coldExpiryWake = timers[1]
assert(sends == beforeCold and slotCalls == beforeColdSlots and #timers == 1
    and coldExpiryWake.due > monotonic + 29 * day,
    "unknown merge capacity leaves the returned parcel idle until expiry or matching item data")
emit("GET_ITEM_INFO_RECEIVED", 703, true)
emit("GET_ITEM_INFO_RECEIVED", 702, false)
assert(#timers == 1 and timers[1] == coldExpiryWake and not coldExpiryWake.cancelled,
    "unrelated or failed item data leaves the expiry wake unchanged")
itemDataReady = true
emit("GET_ITEM_INFO_RECEIVED", 702, true)
pulse()
assert(slotCalls == beforeColdSlots + 1 and sends == beforeCold + 1,
    "matching item data wakes the transfer and uses the existing carried stack")
emit("MAIL_CLOSED")
C_Item, bagSize = previousItemAPI, previousBagSize

-- Anniversary can leave the read mail header after collecting its last attachment.
local oilID = 20749
bagStackLimits[oilID] = 1
local function seedOilRelay(last)
    clientScope, realmScope = "anniversary", "ExampleRealm"
    db, inboxes = {}, {Smith = {}, Banker = {}}
    login("Banker")
    openMailbox()
    emit("MAIL_CLOSED")
    local home = login("Smith")
    openMailbox()
    for slot = 1, 12 do draft[slot] = slot == 12 and last or item(oilID, 1) end
    assert(home.DepositSelf(), "seed the Anniversary relay with twelve independent oil stacks")
    pulse()
    assert(#inboxes.Banker == 1 and #inboxes.Banker[1].items == 12)
    emit("MAIL_CLOSED")
    return login("Banker")
end

local function assertOilDelivery(beforeSend, beforeWhole, beforeSlots, expectedWhole)
    assert(sends == beforeSend + 1 and wholeCalls == beforeWhole + expectedWhole and slotCalls == beforeSlots,
        "the Anniversary relay sends once with only the expected pickup commands")
    assert(#inboxes.Banker == 1 and select(8, GetInboxHeaderInfo(1)) == nil,
        "the native source header remains visible with no attachment count")
    assert(#inboxes.Smith == 1 and #inboxes.Smith[1].items == 12)
    for _, stack in ipairs(inboxes.Smith[1].items) do assert(stack.id == oilID and stack.count == 1) end
end

AutoLootMailItem, lootLimit = autoLootNative, 12
nativeMail = {itemSuccess = true}
seedOilRelay()
local beforeOilSend, beforeOilWhole, beforeOilSlots = sends, wholeCalls, slotCalls
openMailbox(32)
assertOilDelivery(beforeOilSend, beforeOilWhole, beforeOilSlots, 1)
emit("MAIL_CLOSED")

do
    nativeMail, lootLimit = {itemSuccess = true}, 12
    local courier = seedOilRelay()
    local beforeSend, beforeWhole, beforeSlots = sends, wholeCalls, slotCalls
    nativeMail.deferTypedSendAck = true
    openMailbox(32)
    local transfer = assert(db.mailStorage.transfers["player-Banker"])
    local parcel = assert(db.mailStorage.parcels[transfer.outgoing])
    assert(sends == beforeSend + 1 and nativeMail.commandPending and transfer.sending and not parcel.sentAt
        and #courier.GetRelayActions() == 1, "dispatch awaits the native typed acknowledgement")

    emit("MAIL_CLOSED")
    pulse(16)
    assert(sends == beforeSend + 1 and not parcel.sentAt, "closing leaves the send unresolved without repeating it")
    nativeMail.commandPending, nativeMail.deferTypedSendAck = false, false
    emit("MAIL_SEND_SUCCESS")
    pulse(16)
    assert(parcel.sentAt == now and not db.mailStorage.transfers["player-Banker"] and #courier.GetRelayActions() == 0,
        "typed acknowledgement after close settles the exact send and clears Pending without reopening")
    assert(sends == beforeSend + 1, "the closed receipt never dispatches more mail")

    openMailbox(24)
    assertOilDelivery(beforeSend, beforeWhole, beforeSlots, 1)
    assert(#courier.GetRelayActions() == 0, "reopening does not recreate completed relay work")
    emit("MAIL_CLOSED")
end

local function testOilPartial(extraWait)
    nativeMail, lootLimit = {itemSuccess = true, holdCommand = true}, 5
    seedOilRelay()
    local beforeSend, beforeWhole, beforeSlots = sends, wholeCalls, slotCalls
    openMailbox(20)
    if extraWait > 0 then
        now, monotonic = now + extraWait, monotonic + extraWait
        pulse(4)
    end
    assert(nativeMail.commandPending and sends == beforeSend and wholeCalls == beforeWhole + 1
        and slotCalls == beforeSlots and #inboxes.Banker[1].items == 7,
        "item-level successes cannot issue more commands while the native bulk operation is pending")
    nativeMail.commandPending, nativeMail.holdCommand, lootLimit = false, false, 12
    pulse(40)
    assertOilDelivery(beforeSend, beforeWhole, beforeSlots, 2)
    emit("MAIL_CLOSED")
end
testOilPartial(0)
testOilPartial(12)

local function testOilReopen(legacy)
    nativeMail, lootLimit = {itemSuccess = true, lateBag = {}}, 12
    seedOilRelay()
    local beforeSend, beforeWhole, beforeSlots = sends, wholeCalls, slotCalls
    if legacy then
        bagSize, bags[1] = 13, item(oilID, 1)
    end
    openMailbox()
    local transfer = db.mailStorage.transfers["player-Banker"]
    assert(transfer and transfer.envelopeWithdrawal and #nativeMail.lateBag == 12 and sends == beforeSend,
        "the emptied native header still needs its exact bag receipt before forwarding")
    emit("MAIL_CLOSED")
    assert(transfer.envelopeWithdrawal, "closing keeps the unresolved bulk receipt")
    if legacy then
        transfer.envelopeWithdrawal = nil
        transfer.singleOnly = {[transfer.source] = true}
        transfer.paused, transfer.pauseReason = true, "mailStoragePickupFailed"
    end
    local carried = bags
    login("Banker")
    bags = carried
    for _, stack in ipairs(nativeMail.lateBag) do addToBags(stack) end
    nativeMail.lateBag = nil
    openMailbox(32)
    assertOilDelivery(beforeSend, beforeWhole, beforeSlots, 1)
    assert(not db.mailStorage.transfers["player-Banker"], "reopening settles the carried receipt automatically")
    if legacy then
        local personal = 0
        for _, stack in pairs(bags) do
            if stack.id == oilID then personal = personal + stack.count end
        end
        assert(personal == 1, "legacy receipt recovery keeps the original personal bag stock")
        bagSize = 12
    end
    emit("MAIL_CLOSED")
end
testOilReopen(false)
testOilReopen(true)

nativeMail, lootLimit = {itemSuccess = true, lateDraft = true}, 12
seedOilRelay()
beforeOilSend, beforeOilWhole, beforeOilSlots = sends, wholeCalls, slotCalls
openMailbox(1)
for _ = 1, 16 do
    if nativeMail.pendingDraft then break end
    pulse(1)
end
local lateAttachment = db.mailStorage.transfers["player-Banker"]
assert(lateAttachment and lateAttachment.attaching and lateAttachment.attaching.slot == nativeMail.pendingDraft
    and sends == beforeOilSend, "the native draft can own the attachment before its exact metadata arrives")
emit("MAIL_SEND_INFO_UPDATE")
pulse(1)
assert(lateAttachment.attaching and sends == beforeOilSend, "an early draft update cannot replace exact evidence")
nativeMail.pendingDraft = nil
emit("MAIL_SEND_INFO_UPDATE")
pulse(24)
assertOilDelivery(beforeOilSend, beforeOilWhole, beforeOilSlots, 1)
emit("MAIL_CLOSED")

nativeMail, AutoLootMailItem, bagStackLimits[oilID] = nil, nil, nil

-- Older transfers could snapshot bag items from a relay that had just been sent.
local secondOil = 20746
seedOilRelay(item(secondOil, 3))
now = now + 10
local sourceMail = inboxes.Banker[1]
local baselineSource = assert(sourceMail.subject:match("^Flux Storage (.+)$"))
local baselineStore = db.mailStorage
local baselineShipment, priorShipment = "stale-baseline-current", "stale-baseline-prior"
local previousDelivery = {
    sender = "player-Banker", recipient = "player-Smith", createdAt = now - 20, sentAt = now - 19,
    relaySources = {"confirmed-prior-source"},
}
baselineStore.parcels[priorShipment] = previousDelivery
baselineStore.parcels[baselineShipment] = {
    sender = "player-Banker", recipient = "player-Smith", createdAt = now - 1, relaySources = {baselineSource},
}
local planned, taken = {}, {}
for slot, stack in ipairs(sourceMail.items) do
    local identity = "item:" .. stack.id .. ":0:0"
    planned[slot] = {parcelID = baselineSource, slot = slot, itemID = stack.id,
        identity = identity, link = link(stack.id), count = stack.count}
    taken[slot], bags[slot] = {identity = identity, count = stack.count}, stack
end
sourceMail.items = {}
local oilIdentity = planned[1].identity
local staleTransfer = {
    source = baselineSource, sources = {[baselineSource] = true}, outgoing = baselineShipment,
    items = planned, taken = taken, baseline = {[oilIdentity] = 12},
    paused = true, pauseReason = "mailStorageResumeFailed",
}
baselineStore.transfers["player-Banker"] = staleTransfer
beforeOilSend, beforeOilWhole, beforeOilSlots = sends, wholeCalls, slotCalls
openMailbox()
assert(sends == beforeOilSend and staleTransfer.baseline[oilIdentity] == 12,
    "an old shipment cannot be used to lower a personal bag baseline")
emit("MAIL_CLOSED")
previousDelivery.createdAt, previousDelivery.sentAt = now - 4, now - 3
local verifiedCarried = bags
login("Banker")
bags = verifiedCarried
openMailbox(24)
assert(sends == beforeOilSend + 1 and wholeCalls == beforeOilWhole and slotCalls == beforeOilSlots,
    "the immediately preceding confirmed relay releases the complete saved pickup without repeating it")
assert(#inboxes.Smith == 1 and #inboxes.Smith[1].items == 12)
local sentOil, sentSecond = 0, 0
for _, stack in ipairs(inboxes.Smith[1].items) do
    if stack.id == oilID then sentOil = sentOil + stack.count
    elseif stack.id == secondOil then sentSecond = sentSecond + stack.count end
end
assert(sentOil == 11 and sentSecond == 3 and not baselineStore.transfers["player-Banker"],
    "legacy recovery sends exactly the verified eleven oils and three other units")
emit("MAIL_CLOSED")

-- A portable relay can be recognized and safely completed on a second installation.
do
    local firstItem, secondItem = 710, 711
    local beforeSend = sends
    portableWire, clientScope, realmScope = true, "anniversary", "TestRealm"
    FluxUI_GetMailAlts = nil
    db, inboxes = {}, { Smith = {}, Banker = {} }
    login("Banker")
    openMailbox()
    emit("MAIL_CLOSED")
    local home, wire = login("Smith")
    openMailbox()
    draft[1], draft[12] = item(firstItem, 7), item(secondItem, 3)
    assert(home.DepositSelf())
    pulse(16)
    assert(sends == beforeSend + 1 and #inboxes.Banker == 1)
    local relay = inboxes.Banker[1]
    local marker = assert(wire.Decode(relay.subject), "the outgoing relay has a portable subject")
    assert(marker.kind == "R" and #home.GetRelayActions() == 1)
    emit("MAIL_CLOSED")

    local homeDB = db
    db = {}
    local alt = login("Banker")
    receive("Banker", { sender = "Other", subject = relay.subject, expiresAt = now + day, items = {item(firstItem, 1)} })
    receive("Banker", {
        sender = "Smith", subject = relay.subject:sub(1, -2), expiresAt = now + day, items = {item(firstItem, 1)},
    })
    openMailbox(24)
    assert(FluxLogistics_IsStorageMail(1, relay.subject, relay.sender, nil, nil, false, false),
        "Open All protects the self-describing relay even without local parcel records")
    assert(not FluxLogistics_IsStorageMail(2) and not FluxLogistics_IsStorageMail(3),
        "an unauthenticated sender or malformed subject is ordinary mail")
    assert(sends == beforeSend + 1 and #inboxes.Smith == 0 and relay.items[1] and relay.items[12],
        "a recognized relay waits for affirmative same-account proof before taking or sending items")
    emit("MAIL_CLOSED")
    table.remove(inboxes.Banker, 3)
    table.remove(inboxes.Banker, 2)

    login("Smith")
    alt = login("Banker")
    openMailbox(32)
    assert(sends == beforeSend + 2 and #inboxes.Banker == 0 and #inboxes.Smith == 1,
        "local login of the actual sender releases the relay automatically and exactly once")
    assert(#alt.GetRelayActions() == 0, "confirmed forwarding completes Pending on the relay character")
    local delivery = inboxes.Smith[1]
    assert(assert(wire.Decode(delivery.subject)).kind == "H")
    local receipt = assert(wire.Decode(delivery.subject), "the automatic send carries a portable subject")
    local receipts = assert(wire.MatchReceipt(receipt, {marker.id}), "the subject carries its exact origin receipt")
    assert(delivery.body == "", "the returned storage parcel does not leave written mail")
    assert(#receipts == 1 and receipts[1] == marker.id)
    emit("MAIL_CLOSED")

    db = homeDB
    home = login("Smith")
    openMailbox(24)
    assert(sends == beforeSend + 2 and #home.GetRelayActions() == 0,
        "the portable receipt completes the original Pending row without an extra send")
    assert(home.Count(firstItem) == 7 and home.Count(secondItem) == 3,
        "the original installation recognizes the actual delivered attachment quantities")
    emit("MAIL_CLOSED")
end

-- A native return can carry the portable subject through a localized prefix.
do
    local beforeSend = sends
    db, inboxes = {}, { Smith = {}, Banker = {} }
    local _, wire = login("Smith")
    local subject = assert(wire.Encode("1760000000-1-123456", "R", "Smith-TestRealm", "Banker-TestRealm"))
    receive("Smith", {
        sender = "Banker", subject = "Zurückgesandt: " .. subject, expiresAt = now + day, returned = true,
        items = {item(712, 4)},
    })
    openMailbox(24)
    assert(FluxLogistics_IsStorageMail(1) and sends == beforeSend and #inboxes.Banker == 0,
        "a native return is protected and waits until the returning alt is verified")
    emit("MAIL_CLOSED")

    login("Banker")
    login("Smith")
    openMailbox(32)
    assert(sends == beforeSend + 1 and #inboxes.Smith == 0 and #inboxes.Banker == 1,
        "the returned portable relay retries automatically to the verified native sender")
    local retry = inboxes.Banker[1]
    assert(assert(wire.Decode(retry.subject)).kind == "R" and retry.items[1].id == 712 and retry.items[1].count == 4)
    emit("MAIL_CLOSED")
end

do
    emit("MAIL_CLOSED")
    db, nativeMail = {}, nil
    inboxes.Smith, inboxes.Banker = {}, {}
    login("Banker")
    local sender = login("Smith")
    openMailbox(12)
    local recipient
    for _, row in ipairs(sender.Recipients({}, true)) do
        if row.name == "Banker" then recipient = row; break end
    end
    assert(recipient and recipient.normalEligible, "the native route uses the confirmed alt list")

    local typed, clicks, enabled = nil, 0, true
    SendMailFrame = {IsShown = function() return true end}
    SendMailNameEditBox = {SetText = function(_, value) typed = value end}
    SendMailSubjectEditBox = {GetText = function() return "Ordinary draft" end}
    SendMailBodyEditBox = {GetText = function() return "The author's original message" end}
    SendMailMailButton = {
        IsEnabled = function() return enabled end,
        Click = function()
            clicks = clicks + 1
            assert(typed == recipient.address)
            assert(SendMailSubjectEditBox:GetText() == "Ordinary draft")
            assert(SendMailBodyEditBox:GetText() == "The author's original message")
        end,
    }
    assert(sender.SendNormal(recipient.address) and clicks == 1, "normal mail uses Blizzard's existing send action")
    enabled, typed = false, nil
    assert(sender.SendNormal(recipient.address) and typed == recipient.address and clicks == 1,
        "normal mail prefills the recipient if Blizzard's send action is disabled")
    assert(not sender.SendNormal("Unconfirmed-Elsewhere") and clicks == 1)
end

for _, speed in ipairs({0, 0.75}) do
    db, inboxes = {}, {Smith = {}, Banker = {}}
    SendMailFrame, SendMailNameEditBox, SendMailSubjectEditBox, SendMailBodyEditBox, SendMailMailButton = nil, nil, nil, nil, nil
    pickupSpeed, AutoLootMailItem = speed, nil
    login("Banker")
    openMailbox()
    emit("MAIL_CLOSED")
    local sender = login("Smith")
    openMailbox()
    draft[1], draft[2] = item(501, 2), item(502, 2)
    assert(sender.DepositSelf())
    pulse()
    emit("MAIL_CLOSED")
    login("Banker")
    nativeDispatches = {}
    openMailbox(24)
    assert(#nativeDispatches == 3 and nativeDispatches[1].kind == "take"
        and nativeDispatches[2].kind == "take" and nativeDispatches[3].kind == "send",
        "the relay issues two verified pickups and one send")
    for step = 2, #nativeDispatches do
        assert(nativeDispatches[step].at - nativeDispatches[step - 1].at == math.max(0.25, speed),
            "relay pickup and forwarding use the configured delay or the next available frame")
    end
    nativeDispatches = nil
    emit("MAIL_CLOSED")
end
do
    db, inboxes = {}, {Smith = {}, Banker = {}}
    priceStorage, pickupSpeed, portableWire = true, nil, nil
    login("Banker")
    local sender, _, costs = login("Smith")
    local smithOwner, exact = costs.GetCurrentOwner(), costs.GetIdentity(link(501))
    assert(costs.RecordAcquisition({id = "exact-buy", owner = smithOwner, identity = exact,
        copper = 7, quantity = 2, at = now, confirmed = true, source = "auction"}))
    assert(costs.RecordAcquisition({id = "ordinary-buy", owner = smithOwner, identity = "item:501",
        copper = 13, quantity = 4, at = now, confirmed = true, source = "auction"}))
    openMailbox()
    draft[1] = item(501, 5)
    assert(sender.Deposit("Banker"))
    pulse(16)
    emit("MAIL_CLOSED")

    local receiver, _, ledger = login("Banker")
    openMailbox(16)
    local bankerOwner = ledger.GetCurrentOwner()
    local attachment = assert(receiver.FindCollectibleAttachment(501, 5))
    assert(attachment.storageID and attachment.count == 5)
    local other = {index = attachment.index, slot = attachment.slot, count = 4, storageID = attachment.storageID}
    assert(receiver.TakeForSupply(other) == false, "a changed stack cannot dispatch a managed take")
    delayStorageBag = true
    assert(receiver.TakeForSupply(attachment), "the supply pickup uses the same native Mail Storage command")
    pulse(4)
    assert(receiver.IsBusy() and ledger.GetStockSummary(exact, bankerOwner).known == 0,
        "an inbox update alone does not award acquisition cost before the bag delta")
    addToBags(delayedAttachment)
    delayStorageBag, delayedAttachment = nil, nil
    emit("BAG_UPDATE_DELAYED")
    pulse(8)
    local result = ledger.GetStockSummary(exact, bankerOwner)
    assert(result.known == 5 and result.remainingCopper == 16,
        "the automatic pickup preserves matching exact and ordinary lots after evidence settles")
    assert(ledger.GetStockSummary(exact, smithOwner).remainingCopper == 4)
    assert(receiver.TakeForSupply(attachment) == false and ledger.GetStockSummary(exact, bankerOwner).known == 5,
        "a repeated selection cannot transfer a second receipt")
    emit("MAIL_CLOSED")
end
do
    db, inboxes = {}, {Smith = {}, Banker = {}}
    portableWire, bagSize, lootLimit, AutoLootMailItem = true, 24, 12, autoLootNative
    local _, _, altLedger = login("Banker")
    openMailbox()
    emit("MAIL_CLOSED")
    local altOwner = altLedger.GetCurrentOwner()
    local first, second = altLedger.GetIdentity(link(501)), altLedger.GetIdentity(link(502))
    assert(altLedger.RecordAcquisition({id = "alt-stock", owner = altOwner, identity = first,
        quantity = 30, copper = 900, at = now, confirmed = true, source = "auction"}))
    local sender, wire, costs = login("Smith")
    local home = costs.GetCurrentOwner()
    assert(costs.RecordAcquisition({id = "home-stock-first", owner = home, identity = first,
        quantity = 245, copper = 491, at = now, confirmed = true, source = "auction"}))
    assert(costs.RecordAcquisition({id = "home-stock-second", owner = home, identity = second,
        quantity = 240, copper = 721, at = now, confirmed = true, source = "auction"}))
    openMailbox()
    for _ = 1, 2 do
        for slot = 1, 12 do draft[slot] = item(slot <= 6 and 501 or 502, 20) end
        assert(sender.DepositSelf())
        pulse(12)
    end
    assert(costs.GetSummary(first, home).known == 5 and costs.GetSummary(first, home).remainingCopper == 11
        and costs.GetSummary(second, home).known == 0 and costs.HasPendingMailTransfer(home),
        "confirmation reserves only the relayed quantities without exposing them as available stock")
    emit("MAIL_CLOSED")

    login("Banker")
    openMailbox(120)
    assert(#inboxes.Smith == 2 and #inboxes.Banker == 0)
    for _, envelope in ipairs(inboxes.Smith) do
        assert(wire.Decode(envelope.subject).kind == "H", "partial-source returns still identify the self relay")
    end
    assert(costs.GetSummary(first, altOwner).remainingCopper == 900 and costs.GetSummary(first, home).known == 5,
        "forwarding keeps the escrow with its original owner")
    emit("MAIL_CLOSED")

    local receiver, _, finalLedger = login("Smith")
    openMailbox(20)
    local renewal
    for _, entry in ipairs(receiver.View().entries) do
        if entry.items[1].itemID == 502 then renewal = entry.id end
    end
    assert(renewal and receiver.Renew(renewal), "the returned relay parcel can renew before its items are claimed")
    pulse(16)
    emit("MAIL_CLOSED")
    login("Banker")
    openMailbox(90)
    emit("MAIL_CLOSED")
    receiver, _, finalLedger = login("Smith")
    openMailbox(20)
    assert(#inboxes.Smith == 2 and receiver.GetParcelTiming(renewal),
        "renewing a relay delivery preserves the original receipt identity")
    local function collect(itemID)
        local attachment = assert(receiver.FindCollectibleAttachment(itemID, 20))
        assert(receiver.TakeForSupply(attachment))
        pulse(8)
        return attachment
    end
    local attachment = collect(501)
    assert(not receiver.TakeForSupply(attachment), "an emptied attachment slot cannot credit the cost twice")
    assert(finalLedger.GetSummary(first, home).known == 25 and finalLedger.GetSummary(first, altOwner).known == 30)
    emit("MAIL_CLOSED")
    local carried = bags
    receiver, _, finalLedger = login("Smith")
    bags = carried
    openMailbox(20)
    for _ = 2, 12 do collect(501) end
    for _ = 1, 12 do collect(502) end
    assert(finalLedger.GetSummary(first, home).known == 245 and finalLedger.GetSummary(first, home).remainingCopper == 491
        and finalLedger.GetSummary(second, home).known == 240 and finalLedger.GetSummary(second, home).remainingCopper == 721
        and not finalLedger.HasPendingMailTransfer(home),
        "all cost and rounding follow two repacked return parcels across reload")
    assert(finalLedger.GetSummary(first, altOwner).known == 30 and finalLedger.GetSummary(first, altOwner).remainingCopper == 900,
        "receiving a self relay never debits the alt's identical stock")

    local older = assert(wire.Encode(("%d-991-999991"):format(now), "H", "Banker-TestRealm", "Smith-TestRealm"))
    receive("Smith", {sender = "Banker", subject = older, expiresAt = now + 30 * day, items = {item(501, 1)}})
    emit("MAIL_INBOX_UPDATE")
    pulse(16)
    collect(501)
    assert(finalLedger.GetSummary(first, home).known == 245 and finalLedger.GetSummary(first, altOwner).known == 30,
        "an older or imported relay without local costs neither invents basis nor charges the alt")
    draft[1], failSend = item(501, 1), true
    assert(receiver.DepositSelf())
    pulse(16)
    failSend = false
    assert(finalLedger.GetSummary(first, home).remainingCopper == 491 and not finalLedger.HasPendingMailTransfer(home),
        "a failed native send leaves the original cost available")
    emit("MAIL_CLOSED")
end
print("mail_storage_test passed")
