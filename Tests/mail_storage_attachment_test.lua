local FC = {}
assert(loadfile("../_FluxUI/Mail/MailStorageTransfer.lua"))("_FluxUI", { MailStorageContext = FC, Flux = {} })
local Transfer = FC.MailStorageTransfer

local expected = "item:20749:0:0"
local oilLink = "|H" .. expected .. "|h[Oil]|h"
local bank, cursor, draft, written, waiting, suppressPickup, owner
local clicks = 0

C_Container = {
    GetContainerItemInfo = function() return bank end,
    PickupContainerItem = function()
        if not suppressPickup then cursor, bank = bank, nil end
    end,
}

function GetCursorInfo() if cursor then return "item" end end
function ClearCursor() bank, cursor = cursor, nil end
function HasSendMailItem(slot) return draft[slot] ~= nil end
function GetSendMailItem(slot)
    if draft[slot] then return nil, nil, nil, draft[slot].stackCount end
end
function GetSendMailItemLink(slot) return draft[slot] and draft[slot].hyperlink end
function ClickSendMailItemButton(slot)
    clicks = clicks + 1
    if owner then
        assert(owner.attaching and owner.attaching.slot == slot and owner.attaching.identity == expected,
            "ownership is recorded before the native click")
    end
    if waiting then written = cursor else draft[slot] = cursor end
    cursor = nil
end

local function reset()
    bank = {hyperlink = oilLink, stackCount = 1}
    cursor, written, waiting, suppressPickup, owner = nil, nil, nil, nil, nil
    draft = {}
    return {}, {identity = expected, count = 1}, {{bag = 0, slot = 1, count = 1}}
end

local staged, requirement, slots = reset()
waiting, owner = true, {}
local count, pending = Transfer.Attach(staged, requirement, slots, owner)
assert(not count and pending and not next(staged) and clicks == 1 and owner.attaching.count == 1)
assert(Transfer.ConfirmAttachment(staged, owner.attaching) == nil and not next(Transfer.Draft()),
    "native attachment evidence may remain completely absent after the click")
draft[1] = {}
assert(Transfer.Draft()[1] and not Transfer.DraftReady({})
    and Transfer.ConfirmAttachment(staged, owner.attaching) == nil,
    "native occupancy stays visible before any item metadata arrives")
draft[1].stackCount = 1
assert(Transfer.ConfirmAttachment(staged, owner.attaching) == nil, "count alone cannot prove exact identity")
draft[1].hyperlink = "|Hitem:20749:0:1|h[Oil]|h"
assert(Transfer.ConfirmAttachment(staged, owner.attaching) == false and not next(staged),
    "a fully observed identity variant cannot substitute for the intended item")
draft[1] = written
assert(Transfer.ConfirmAttachment(staged, owner.attaching) == true and Transfer.DraftReady(staged))
assert(staged[1].identity == expected and staged[1].count == 1 and clicks == 1)

staged, requirement, slots = reset()
owner, suppressPickup = {}, true
count, pending = Transfer.Attach(staged, requirement, slots, owner)
assert(not count and not pending and not owner.attaching and clicks == 1, "no click creates no intent")

staged, requirement, slots = reset()
owner, draft[1] = {}, {}
count, pending = Transfer.Attach(staged, requirement, slots, owner)
assert(not count and not pending and not owner.attaching and bank and clicks == 1,
    "an attachment with unavailable metadata prevents taking ownership of its existing slot")

staged, requirement, slots = reset()
owner = {}
count, pending = Transfer.Attach(staged, requirement, slots, owner)
assert(count == 1 and not pending and not owner.attaching and clicks == 2 and Transfer.DraftReady(staged))

staged, requirement, slots = reset()
assert(Transfer.Attach(staged, requirement, slots) == 1 and clicks == 3 and Transfer.DraftReady(staged),
    "the synchronous caller can continue without an intent ledger")

print("mail_storage_attachment_test passed")
