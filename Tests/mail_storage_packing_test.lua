local FC = {}
local Packing = assert(loadfile("../_FluxUI/Mail/MailStoragePacking.lua"))("_FluxUI", { MailStorageContext = FC, Flux = {} })

local function parcel(id, count, sender)
    local entry = {id = id, complete = true, expiresAt = 200, sender = sender or "holder", items = {}}
    for slot = 1, count do
        entry.items[slot] = {slot = slot * 2, count = slot * 10, identity = id .. ":" .. slot}
    end
    return entry
end

local first, second = parcel("one", 6), parcel("two", 6)
local items, sources = Packing.Plan(first, {second, first, second}, 12, 100)
assert(#items == 12 and sources.one == true and sources.two == true)
assert(items[1].parcelID == "one" and items[1].slot == 12 and items[1].count == 60
    and items[6].slot == 2 and items[7].parcelID == "two" and items[7].slot == 12
    and items[12].identity == second.items[1].identity,
    "the seed is first, each envelope uses descending slots, and six plus six fills the draft")
items[1].count = 1
assert(first.items[6].count == 60 and first.items[6].parcelID == nil, "the plan does not mutate live attachment records")

local oversized = parcel("oversized", 8)
items, sources = Packing.Plan(first, {oversized, second}, 12, 100)
assert(#items == 12 and sources.one == true and sources.two == true and sources.oversized == nil,
    "a later whole envelope beats splitting an earlier oversized one")

local shortOne, shortTwo = parcel("short-one", 3), parcel("short-two", 3)
items, sources = Packing.Plan(first, {shortOne, shortTwo, second}, 12, 100)
assert(#items == 12 and sources.one and sources.two and sources["short-one"] == nil and sources["short-two"] == nil,
    "equally grouped whole fits prefer fewer native mailbox operations")

local four, five, otherFour, lastFour = parcel("four", 4), parcel("five", 5),
    parcel("other-four", 4), parcel("last-four", 4)
items, sources = Packing.Plan(four, {five, otherFour, lastFour}, 12, 100)
assert(#items == 12 and sources["other-four"] == true and sources["last-four"] == true and sources.five == nil,
    "the whole fit can combine multiple envelopes without allocating the same source twice")

local unrelated, matching = parcel("unrelated", 6), parcel("matching", 6)
matching.items[2].identity = first.items[1].identity
items, sources = Packing.Plan(first, {unrelated, matching}, 12, 100)
assert(#items == 12 and sources.matching == true and sources.unrelated == nil,
    "an equally full whole fit with more exact seed identities wins")
matching.items[6] = nil
items, sources = Packing.Plan(first, {matching, unrelated}, 12, 100)
assert(#items == 12 and sources.matching ~= nil,
    "grouping can split a whole fit when both drafts fill the same number of slots")

local bigFirst, bigSecond, later = parcel("big-one", 7), parcel("big-two", 8), parcel("later", 3)
items, sources = Packing.Plan(bigFirst, {bigFirst, bigSecond}, 12, 100)
assert(#items == 12 and sources["big-one"] == true and sources["big-two"] == false and sources.later == nil)
assert(items[8].parcelID == "big-two" and items[8].slot == bigSecond.items[8].slot
    and items[12].slot == bigSecond.items[4].slot and #bigSecond.items == 8,
    "the partial source supplies its five highest slots, leaving the low slots in place")

local differentSender, returned, relay = parcel("wrong-owner", 2, "other"), parcel("returned", 3), parcel("relay", 3)
local expired, incomplete, suppressed = parcel("expired", 3), parcel("incomplete", 3), parcel("suppressed", 3)
returned.returned, relay.relay, expired.expiresAt, incomplete.complete = true, true, 100, false
items, sources = Packing.Plan(first, {differentSender, returned, relay, expired, incomplete, suppressed, later}, 12, 100,
    function(entry) return entry ~= suppressed end)
assert(#items == 9 and sources.one and sources.later and sources["wrong-owner"] == nil
    and sources.returned == nil and sources.relay == nil and sources.expired == nil
    and sources.incomplete == nil and sources.suppressed == nil,
    "the batch accepts only complete future sources in the same group that satisfy the caller's eligibility check")

first.returned, second.returned = true, true
items, sources = Packing.Plan(first, {second}, 12, 100)
assert(#items == 12 and sources.one == true and sources.two == true, "ordinary returned parcels can renew together")
first.returned, second.returned, first.relay, second.relay = nil, nil, true, true
items, sources = Packing.Plan(first, {second}, 12, 100)
assert(#items == 12 and sources.two == true, "forwarded self-relay parcels can batch together")
first.returned, second.returned = true, true
items, sources = Packing.Plan(first, {second}, 12, 100)
assert(#items == 6 and sources.one == true and sources.two == nil,
    "returned self-relay keeps the original manifest intact")

for _, relaying in ipairs({true, false}) do
    local mixed, mixedAgain = parcel("mixed", 12), parcel("mixed-again", 12)
    mixed.relay, mixedAgain.relay = relaying, relaying
    for slot = 1, 12 do
        local identity = slot % 2 == 0 and "ore" or "leather"
        mixed.items[slot].identity, mixedAgain.items[slot].identity = identity, identity
    end
    items, sources = Packing.Plan(mixed, {mixedAgain}, 12, 100)
    assert(#items == 12 and sources.mixed == false and sources["mixed-again"] == false,
        "two full mixed envelopes split into a full same-item draft")
    local chosenIdentity, lastSlot = items[1].identity, {}
    for _, attachment in ipairs(items) do
        local source = attachment.parcelID
        assert(attachment.identity == chosenIdentity and (not lastSlot[source] or attachment.slot < lastSlot[source]),
            "arbitrary matching slots are picked from highest to lowest within their source")
        lastSlot[source] = attachment.slot
    end
    for _, entry in ipairs({mixed, mixedAgain}) do
        local remainder = {}
        for _, attachment in ipairs(entry.items) do
            if attachment.identity ~= chosenIdentity then remainder[#remainder + 1] = attachment end
        end
        entry.items = remainder
    end
    items, sources = Packing.Plan(mixed, {mixedAgain}, 12, 100)
    assert(#items == 12 and sources.mixed and sources["mixed-again"],
        "the second draft fills all twelve slots with the remaining item")
    for _, attachment in ipairs(items) do assert(attachment.identity ~= chosenIdentity) end
end

local seed, powderOne, powderTwo = parcel("seed", 12), parcel("powder-one", 4), parcel("powder-two", 4)
for _, entry in ipairs({powderOne, powderTwo}) do
    for _, attachment in ipairs(entry.items) do attachment.identity = "powder" end
end
items, sources = Packing.Plan(seed, {powderOne, powderTwo}, 12, 100)
local powderStacks = 0
for _, attachment in ipairs(items) do
    if attachment.identity == "powder" then powderStacks = powderStacks + 1 end
end
assert(#items == 12 and powderStacks == 8 and sources.seed == false and sources["powder-one"]
    and sources["powder-two"] and items[1].parcelID == seed.id,
    "same-item groups from non-seed sources win while retaining a seed attachment")

local many = {}
for index = 1, 100 do many[index] = parcel("distinct-" .. index, 12) end
local function onlySource(plannedSources, parcelID)
    for source in pairs(plannedSources) do
        if source ~= parcelID then return false end
    end
    return plannedSources[parcelID] == true
end
local eligibilityCalls = 0
items, sources = Packing.Plan(many[1], many, 12, 100, function()
    eligibilityCalls = eligibilityCalls + 1
    return true
end)
assert(#items == 12 and onlySource(sources, many[1].id)
    and eligibilityCalls <= #many, "a full draft of unrelated stacks does not shuffle among one hundred envelopes")
for _, entry in ipairs({many[1], many[2]}) do
    for _, attachment in ipairs(entry.items) do attachment.identity = "fiber" end
end
items, sources = Packing.Plan(many[1], many, 12, 100)
assert(#items == 12 and onlySource(sources, many[1].id),
    "an already grouped full seed keeps the whole-envelope path")

items, sources = Packing.Plan(expired, {later}, 12, 100)
assert(#items == 0 and next(sources) == nil, "the seed parcel must also be eligible")

local function relayParcel(id, attachments)
    local entry = parcel(id, attachments)
    entry.relay = true
    for slot, attachment in ipairs(entry.items) do
        attachment.slot = slot
        attachment.identity = slot % 2 == 0 and "item:100" or "item:200"
        attachment.link = "|H" .. attachment.identity .. "|h[Material]|h"
    end
    return entry
end

local relayA, relayB = relayParcel("relay-a", 12), relayParcel("relay-b", 12)
local relayByID = {[relayA.id] = relayA, [relayB.id] = relayB}
local outgoing, forwardSources = Packing.Plan(relayA, {relayB}, 12, 100)
local native, reserve, reserveSources = Packing.WholeForwardPlan(outgoing, forwardSources, relayByID)
assert(native and #native == 24 and #reserve == 12 and reserveSources[relayA.id] and reserveSources[relayB.id],
    "two partial sources can bulk-loot both complete envelopes and reserve the unsent half")
local selectedIdentity = outgoing[1].identity
for index, row in ipairs(native) do
    local expectedParcel = index <= 12 and relayA or relayB
    local expectedSlot = 12 - (index - 1) % 12
    assert(row.parcelID == expectedParcel.id and row.slot == expectedSlot
        and row.count == expectedParcel.items[expectedSlot].count)
end
for _, row in ipairs(reserve) do
    assert(row.identity ~= selectedIdentity, "the reserve excludes each selected native slot")
end
local reserved = reserve[1]
local reservedCount = reserved.count
reserved.count = 1
assert(relayA.items[reserved.slot].count == reservedCount and native[13 - reserved.slot].count == reservedCount,
    "native and reserve rows are independent copies")

local originalCount = outgoing[1].count
outgoing[1].count = originalCount - 1
assert(not Packing.WholeForwardPlan(outgoing, forwardSources, relayByID), "a stale selected stack rejects the plan")
outgoing[1].count = originalCount
assert(not Packing.WholeForwardPlan({outgoing[1], outgoing[7]}, forwardSources, relayByID),
    "more than twelve reserve attachments rejects the plan")
forwardSources[relayA.id] = true
assert(not Packing.WholeForwardPlan(outgoing, forwardSources, relayByID), "inconsistent source exhaustion rejects the plan")
forwardSources[relayA.id] = false
forwardSources.extra = false
assert(not Packing.WholeForwardPlan(outgoing, forwardSources, relayByID), "an unselected source rejects the plan")
forwardSources.extra = nil
local lastSlot = relayB.items[12].slot
relayB.items[12].slot = 11
assert(not Packing.WholeForwardPlan(outgoing, forwardSources, relayByID), "ambiguous native slots reject the plan")
relayB.items[12].slot = lastSlot

local smallA, smallB = relayParcel("small-a", 2), relayParcel("small-b", 2)
local whole, wholeSources = Packing.Plan(smallA, {smallB}, 12, 100)
assert(not Packing.WholeForwardPlan(whole, wholeSources, {[smallA.id] = smallA, [smallB.id] = smallB}),
    "fully consumed sources already use native whole-envelope pickup")

local function planRelaySources(counts)
    local parcels, byID = {}, {}
    for index, count in ipairs(counts) do
        local entry = relayParcel("bulk-source-" .. index, count)
        parcels[index], byID[entry.id] = entry, entry
    end
    local planned, plannedSources = Packing.Plan(parcels[1], parcels, 12, 100)
    assert(#planned == 12)
    for _, entry in ipairs(parcels) do assert(plannedSources[entry.id] == false) end
    return planned, plannedSources, byID, parcels
end

local tripleDraft, tripleSources, tripleByID, tripleParcels = planRelaySources({8, 8, 8})
local threeNative, threeReserve, threeReserveSources = Packing.WholeForwardPlan(tripleDraft, tripleSources, tripleByID)
assert(threeNative and #threeNative == 24 and #threeReserve == 12,
    "three partial sources can bulk-loot their complete envelopes and carry one follow-up draft")
for index, row in ipairs(threeNative) do
    local parcel = tripleParcels[math.floor((index - 1) / 8) + 1]
    assert(row.parcelID == parcel.id and row.slot == 8 - (index - 1) % 8 and threeReserveSources[parcel.id])
end
for _, row in ipairs(threeReserve) do assert(row.identity ~= tripleDraft[1].identity) end

local oversizedDraft, oversizedSources, oversizedByID = planRelaySources({9, 8, 8})
assert(not Packing.WholeForwardPlan(oversizedDraft, oversizedSources, oversizedByID),
    "bulk relay staging cannot carry more than 24 native attachments")
local fourDraft, fourSources, fourByID = planRelaySources({6, 6, 6, 6})
assert(not Packing.WholeForwardPlan(fourDraft, fourSources, fourByID),
    "bulk staging stays bounded while the regular grouping planner can use four sources")

local shortSeed, fastTail = relayParcel("short-seed", 5), relayParcel("fast-tail", 11)
local fastItems, fastSources, pickupCalls = Packing.FastWholePlan(shortSeed, {fastTail}, 12, 100)
assert(#fastItems == 12 and pickupCalls == 2 and fastSources[shortSeed.id] == false and fastSources[fastTail.id],
    "the fallback keeps a full draft and minimizes the native pickup commands")
assert(fastItems[1].parcelID == shortSeed.id and fastItems[1].slot == 5
    and fastItems[2].parcelID == fastTail.id and fastItems[2].slot == 11,
    "the oldest source remains represented and every source starts at its highest live slot")

local foreignTail, wrongPhase = relayParcel("foreign-tail", 11), relayParcel("wrong-phase", 11)
foreignTail.sender, wrongPhase.returned = "different-holder", true
fastItems, fastSources, pickupCalls = Packing.FastWholePlan(shortSeed, {fastTail, foreignTail, wrongPhase}, 12, 100,
    function(entry) return entry ~= fastTail end)
assert(#fastItems == 5 and pickupCalls == 1 and fastSources[shortSeed.id]
    and fastSources[fastTail.id] == nil and fastSources[foreignTail.id] == nil and fastSources[wrongPhase.id] == nil,
    "the fallback respects sender, phase and the caller's eligibility test")

local oneStack, otherStack = relayParcel("one-stack", 1), relayParcel("other-stack", 1)
assert(not Packing.FastWholePlan(oneStack, {otherStack}, 12, 100),
    "the fallback is skipped when every stack already costs one native command")

local mixedSeed = relayParcel("mixed-fast-seed", 12)
fastItems, fastSources, pickupCalls = Packing.FastWholePlan(mixedSeed, {}, 12, 100, nil, 30)
assert(#fastItems == 12 and pickupCalls == 1 and Packing.GroupingScore(fastItems) == 30)
assert(not Packing.FastWholePlan(mixedSeed, {}, 12, 100, nil, 66),
    "a one-command mixed mail cannot replace a full single-identity draft")

local carried, sizes = {}, {8, 8, 4, 4}
for slot = 1, 8 do
    for group, size in ipairs(sizes) do
        if slot <= size then
            carried[#carried + 1] = {
                parcelID = "carried-" .. slot, slot = 5 - group, count = slot,
                identity = "item:" .. (group <= 2 and "501:0:" .. group or tostring(501 + group)),
            }
        end
    end
end
local firstDraft, remainingDraft = Packing.SortOutgoing(carried, 100)
assert(#firstDraft == 12 and #remainingDraft == 12 and Packing.GroupingScore(firstDraft) == 34
    and Packing.GroupingScore(remainingDraft) == 34, "equal first drafts preserve the strongest carried grouping")
local inFirst = {}
for _, attachment in ipairs(firstDraft) do inFirst[attachment.identity] = true end
for _, attachment in ipairs(remainingDraft) do
    assert(not inFirst[attachment.identity], "an equal-scoring arrangement does not split an exact identity")
end
assert(firstDraft[1].identity == firstDraft[8].identity and firstDraft[8].identity ~= firstDraft[9].identity
    and firstDraft[9].identity == firstDraft[12].identity, "the largest runs are contiguous")
local secondDraft, emptyReserve = Packing.SortOutgoing(remainingDraft)
assert(#secondDraft == 12 and #emptyReserve == 0 and Packing.GroupingScore(secondDraft) == 34)
local firstNative = firstDraft[1]
firstNative.count = 999
for _, attachment in ipairs(carried) do assert(attachment.count ~= 999, "sorting never mutates verified pickup rows") end
assert(firstNative.parcelID and firstNative.slot, "outgoing sorting preserves source and native slot identity")

local oldest, groupedOne, groupedTwo = relayParcel("oldest-singleton", 1), relayParcel("matching-one", 6),
    relayParcel("matching-two", 6)
for _, entry in ipairs({groupedOne, groupedTwo}) do
    for _, attachment in ipairs(entry.items) do
        attachment.identity, attachment.link = "item:830", "|Hitem:830|h[Material]|h"
    end
end
local anchored, anchoredSources = Packing.Plan(oldest, {groupedOne, groupedTwo}, 12, 100)
assert(#anchored == 12 and anchoredSources[oldest.id] and Packing.GroupingScore(anchored) == 55)
local unanchored, unanchoredSources = Packing.Plan(oldest, {groupedOne, groupedTwo}, 12, 100, nil, true)
assert(#unanchored == 12 and unanchoredSources[oldest.id] == nil and unanchoredSources[groupedOne.id]
    and unanchoredSources[groupedTwo.id] and Packing.GroupingScore(unanchored) == 66,
    "routine forwarding can leave the unrelated oldest stack for a later full grouping")

local expanded, expandedByID = {}, {}
for index = 1, 4 do
    local entry = relayParcel("expanded-" .. index, 12)
    for slot, attachment in ipairs(entry.items) do
        attachment.identity = slot > 9 and "item:920" or "item:" .. (2000 + index * 12 + slot)
        attachment.link = "|H" .. attachment.identity .. "|h[Material]|h"
    end
    expanded[index], expandedByID[entry.id] = entry, entry
end
local expandedDraft, expandedSources = Packing.Plan(expanded[1], expanded, 12, 100)
assert(#expandedDraft == 12 and Packing.GroupingScore(expandedDraft) == 66)
assert(not Packing.WholeForwardPlan(expandedDraft, expandedSources, expandedByID),
    "the default staging limit remains three sources and one follow-up draft")
local extendedRows, extendedReserve, extendedSources = Packing.WholeForwardPlan(expandedDraft, expandedSources,
    expandedByID, 48)
assert(extendedRows and #extendedRows == 48 and #extendedReserve == 36,
    "opt-in stages four complete mails and returns all three follow-up drafts")
for index, attachment in ipairs(extendedRows) do
    local source = expanded[math.floor((index - 1) / 12) + 1]
    assert(attachment.parcelID == source.id and attachment.slot == 12 - (index - 1) % 12 and extendedSources[source.id])
end
assert(not Packing.WholeForwardPlan(expandedDraft, expandedSources, expandedByID, 47),
    "the caller-supplied native row limit still applies")

local function routeStock(counts, width, prefix)
    local identities, maximum = {}, 0
    for _, count in ipairs(counts) do maximum = math.max(maximum, count) end
    for slot = 1, maximum do
        for identity, count in ipairs(counts) do
            if slot <= count then identities[#identities + 1] = "item:21123:0:" .. identity end
        end
    end
    local entries = {}
    for start = 1, #identities, width do
        local entry = relayParcel(prefix .. "-" .. (#entries + 1), math.min(width, #identities - start + 1))
        for index, row in ipairs(entry.items) do
            row.identity = identities[start + index - 1]
            row.link = "|H" .. row.identity .. "|h[Material]|h"
        end
        entries[#entries + 1] = entry
    end
    return entries
end

local function assertRouteCoverage(entries, drafts, limit)
    local expected = {}
    for _, entry in ipairs(entries) do
        for _, row in ipairs(entry.items) do expected[entry.id .. ":" .. row.slot] = row end
    end
    for index, draft in ipairs(drafts) do
        assert(#draft > 0 and #draft <= limit and (index == #drafts or #draft == limit),
            "only the route tail may have an open slot")
        local previous, seen = nil, {}
        for _, row in ipairs(draft) do
            local key = row.parcelID .. ":" .. row.slot
            local original = expected[key]
            assert(original and original ~= row and original.identity == row.identity
                and original.count == row.count and original.link == row.link, "every exact source slot is copied once")
            expected[key] = nil
            if previous ~= row.identity then
                assert(not seen[row.identity], "equal exact identities remain contiguous in the outgoing draft")
                seen[row.identity], previous = true, row.identity
            end
        end
    end
    assert(next(expected) == nil, "no eligible attachment remains outside the plan")
end

local fullRoute = routeStock({12, 12, 8, 8, 4, 4}, 8, "visible-route")
local outside = relayParcel("outside-route", 1)
outside.sender = "other"
local expiredRoute, incompleteRoute = relayParcel("expired-route", 1), relayParcel("incomplete-route", 1)
local returnedRoute, rejectedRoute = relayParcel("returned-route", 1), relayParcel("rejected-route", 1)
expiredRoute.expiresAt, incompleteRoute.complete, returnedRoute.returned = 100, false, true
local visible = {outside, expiredRoute, incompleteRoute, returnedRoute, rejectedRoute, fullRoute[3]}
for _, entry in ipairs(fullRoute) do visible[#visible + 1] = entry end
local routeDrafts = Packing.PlanRoute(fullRoute[1], visible, 100, 100, function(entry) return entry ~= rejectedRoute end)
assert(#fullRoute == 6 and #routeDrafts == 4)
assertRouteCoverage(fullRoute, routeDrafts, 12)
assert(Packing.GroupingScore(routeDrafts[1]) == 66 and Packing.GroupingScore(routeDrafts[2]) == 66
    and routeDrafts[1][1].identity ~= routeDrafts[2][1].identity, "the route begins with pure full exact-identity drafts")
assert(Packing.GroupingScore(routeDrafts[3]) == 34 and Packing.GroupingScore(routeDrafts[4]) == 34,
    "remainders of eight and four fill both drafts without splitting an identity")
local remainingIdentity = {}
for _, row in ipairs(routeDrafts[3]) do remainingIdentity[row.identity] = true end
for _, row in ipairs(routeDrafts[4]) do assert(not remainingIdentity[row.identity]) end
routeDrafts[1][1].count = 9999
for _, entry in ipairs(fullRoute) do
    for _, row in ipairs(entry.items) do assert(row.count ~= 9999, "editing an outgoing row leaves source mail unchanged") end
end

local splitRoute = routeStock({7, 7, 7}, 5, "split-route")
local splitDrafts = Packing.PlanRoute(splitRoute[1], splitRoute, 12, 100)
assert(#splitDrafts == 2 and #splitDrafts[1] == 12 and #splitDrafts[2] == 9)
assertRouteCoverage(splitRoute, splitDrafts, 12)
local firstIdentities, splitIdentities = {}, {}
for _, row in ipairs(splitDrafts[1]) do firstIdentities[row.identity] = true end
for _, row in ipairs(splitDrafts[2]) do
    if firstIdentities[row.identity] then splitIdentities[row.identity] = true end
end
local splitIdentity = next(splitIdentities)
assert(splitIdentity and next(splitIdentities, splitIdentity) == nil, "an unavoidable split touches only one item group")

local intact = routeStock({8, 7, 7, 3, 2, 2, 2, 2, 2, 1}, 5, "intact-route")
local intactDrafts = Packing.PlanRoute(intact[1], intact, 12, 100)
assert(#intactDrafts == 3)
assertRouteCoverage(intact, intactDrafts, 12)
local routeByIdentity = {}
for index, draftRows in ipairs(intactDrafts) do
    for _, row in ipairs(draftRows) do
        assert(not routeByIdentity[row.identity] or routeByIdentity[row.identity] == index,
            "an exact first fit can be revised to keep every item group together across the whole route")
        routeByIdentity[row.identity] = index
    end
end

local ambiguous = relayParcel("ambiguous-route", 2)
ambiguous.items[2].slot = ambiguous.items[1].slot
assert(#Packing.PlanRoute(fullRoute[1], {ambiguous}, 12, 100) == 0,
    "an otherwise eligible source with ambiguous native slots cannot create an incomplete plan")

local distinct = {}
for index = 1, 1200 do distinct[index] = 1 end
local fullInbox = routeStock(distinct, 12, "maximum-route")
local fullInboxDrafts = Packing.PlanRoute(fullInbox[1], fullInbox, 12, 100)
assert(#fullInboxDrafts == 100)
assertRouteCoverage(fullInbox, fullInboxDrafts, 12)

print("Mailbox storage packing limits, grouping, and source accounting checks passed")
