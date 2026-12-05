local function accountActor(name)
    return {key = name:lower() .. "-examplerealm", name = name, realm = "ExampleRealm",
        mailRecipient = name .. "-ExampleRealm", client = "anniversary"}
end

local sender, crafter, unconfirmed = accountActor("Sender"), accountActor("Crafter"), accountActor("Unconfirmed")
sender.currentlyActive = true
local actors = {[sender.key] = sender, [crafter.key] = crafter, [unconfirmed.key] = unconfirmed}
local function request(id, recipient, location)
    return {id = id, kind = "item", status = "requested", itemID = 700 + id, quantity = 10,
        sourceKey = sender.key, requesterKey = recipient.key, nextActorKey = sender.key, sourceLocation = location}
end

local legacy, supply, explicit, foreign = request(1, crafter, "bank"), request(2, crafter, "bank"),
    request(3, crafter, "mail"), request(4, unconfirmed, "bags")
supply.linkedJobID, supply.linkedRequirementID = 90, 1
explicit.mailboxRequest, foreign.mailboxRequest = true, true
local openOrders = {legacy, supply, explicit, foreign}
local quantities = {[legacy.id] = 4, [supply.id] = 6, [explicit.id] = 3, [foreign.id] = 10}
local mailboxOpen, manualDraft, revision = true, true, 0
local preparations, submissions, options = {}, {}, {}
local FC = {
    NetworkInventory = {
        GetCurrentActor = function() return sender end,
        GetActor = function(key) return actors[key] end,
        GetRequestSupplyLocation = function(order) return order.sourceLocation end,
    },
    MailStorage = {
        Recipients = function()
            return {
                {address = crafter.mailRecipient, eligible = true, sameAccount = true},
                {address = unconfirmed.mailRecipient, eligible = true, sameAccount = false},
            }
        end,
    },
    MailStorageTransfer = {DraftReady = function() return not manualDraft end},
}
local orders = {
    GetScope = function(actor) if actor then return "anniversary/example" end end,
    GetOpen = function() return openOrders end,
    Get = function(id) return openOrders[id] end,
    GetRevision = function() return revision end,
    HasMailTransport = function() return true end,
}
FC.NetworkOrders = orders
MailFrame = {IsShown = function() return mailboxOpen end}
GetSendMailItem, GetSendMailItemLink = function() end, function() end

local function stackIdentity(id) return "verified-stack-" .. id end
function orders.GetMailOptions(id)
    options[#options + 1] = id
    local order, quantity = orders.Get(id), quantities[id]
    return {{itemID = order.itemID, quantity = quantity, identity = stackIdentity(id)}}
end
function orders.PrepareTrackedMail(id, identity)
    assert(not manualDraft and identity == stackIdentity(id))
    local order = orders.Get(id)
    assert(order.requesterKey == crafter.key)
    preparations[#preparations + 1] = id
    order.status, revision = "ready", revision + 1
    order.mail = {state = "staged", quantity = quantities[id], identity = identity, reference = "ref-" .. id}
    return order
end
function orders.SendPreparedMail(id, reference)
    local order = orders.Get(id)
    assert(order.mail.reference == reference and not order.mail.sendPending)
    submissions[#submissions + 1] = {id = id, quantity = order.mail.quantity}
    order.mail.sendPending = true
    return true
end

local function acknowledge(order)
    order.status, order.nextActorKey, revision = "sent", order.requesterKey, revision + 1
    order.mail.state, order.mail.sendPending = "in-transit", nil
end

local followup = assert(loadfile("FluxCraft/NetworkFollowup.lua"))("FluxLogistics", FC)
assert(not followup.AutoStageAtMailbox() and #options == 0 and #submissions == 0,
    "native draft ownership blocks automatic preparation and splitting")
manualDraft = false
assert(followup.AutoStageAtMailbox() and preparations[1] == supply.id
    and submissions[1].id == supply.id and submissions[1].quantity == 6,
    "the accepted craft sends the exact carried quantity while its remaining allocation stays in the bank")
assert(not followup.AutoStageAtMailbox() and #submissions == 1 and #preparations == 1,
    "the transport must acknowledge the original outgoing draft before another one is prepared")
acknowledge(supply)
assert(followup.AutoStageAtMailbox() and preparations[2] == explicit.id
    and submissions[2].id == explicit.id and submissions[2].quantity == 3,
    "an explicit mailbox request also forwards its exact carried stock")
acknowledge(explicit)
assert(not followup.AutoStageAtMailbox() and #submissions == 2 and #preparations == 2)
for _, id in ipairs(options) do
    assert(id == supply.id or id == explicit.id, "unconfirmed destinations and unrelated storage routes stay untouched")
end
mailboxOpen = false
assert(not followup.AutoStageAtMailbox() and #submissions == 2)

print("network_mailbox_fulfillment_test passed")
