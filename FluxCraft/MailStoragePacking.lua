local _, FC = ...
if FC.disabled then return end

local Packing = {}
FC.MailStoragePacking = Packing

local function packable(entry)
    return type(entry) == "table" and entry.complete == true and type(entry.id) == "string" and entry.id ~= ""
        and type(entry.sender) == "string" and entry.sender ~= ""
        and type(entry.expiresAt) == "number"
        and type(entry.items) == "table" and #entry.items > 0
end

local function available(entry, now)
    return packable(entry) and entry.expiresAt > now
end

function Packing.BuildMailboxPlan(entries)
    local work, bySource, bySender = {}, {}, {}
    for _, entry in ipairs(type(entries) == "table" and entries or {}) do
        if packable(entry) and #entry.items <= 12 and not bySource[entry.id] then
            local lanes = bySender[entry.sender]
            if not lanes then
                lanes = {}
                bySender[entry.sender] = lanes
            end
            local phase
            if entry.relay == true then
                phase = entry.returned == true and "returnedRelay" or "relay"
            else
                phase = entry.returned == true and "returned" or "ordinary"
            end
            local lane = lanes[phase]
            if not lane then
                lane = {}
                lanes[phase] = lane
            end
            work[#work + 1] = entry
            lane[#lane + 1] = entry
            bySource[entry.id] = lane
        end
    end
    return work, bySource
end

local function orderedItems(items)
    local ordered = {}
    for index, item in ipairs(items) do ordered[index] = item end
    -- Taking the highest slot first keeps lower slots stable on clients that compact attachments.
    table.sort(ordered, function(first, second) return first.slot > second.slot end)
    return ordered
end

local function copyAttachment(row, parcelID)
    local item = {}
    for field, value in pairs(row) do item[field] = value end
    item.parcelID = parcelID
    return item
end

local function append(items, sources, entry, limit, selected)
    local ordered = orderedItems(selected or entry.items)
    local count = math.min(limit - #items, #ordered)
    for index = 1, count do
        items[#items + 1] = copyAttachment(ordered[index], entry.id)
    end
    sources[entry.id] = count == #entry.items
end

local function wholePlan(candidates, limit)
    local items, sources = {}, {}
    append(items, sources, candidates[1], limit)
    if #items == limit then return items, sources end

    local remaining = limit - #items
    local fits = {[0] = false}
    local identities = {}
    for _, item in ipairs(items) do
        if item.identity then identities[item.identity] = true end
    end
    for index = 2, #candidates do
        local entry = candidates[index]
        local count, matched = #entry.items, 0
        for _, item in ipairs(entry.items) do
            if identities[item.identity] then matched = matched + 1 end
        end
        for slots = remaining, count, -1 do
            local previous = fits[slots - count]
            if previous ~= nil then
                local score = matched + (previous and previous.score or 0)
                local savings = count - 1 + (previous and previous.savings or 0)
                local current = fits[slots]
                if not current or score > current.score or (score == current.score and savings > current.savings) then
                    fits[slots] = {entry = entry, previous = previous, score = score, savings = savings}
                end
            end
        end
    end

    local best = remaining
    while fits[best] == nil do best = best - 1 end
    local whole = {}
    local choice = fits[best]
    while choice do
        whole[#whole + 1] = choice.entry
        choice = choice.previous
    end
    for index = #whole, 1, -1 do append(items, sources, whole[index], limit) end
    if #items < limit then
        for _, entry in ipairs(candidates) do
            if sources[entry.id] == nil then
                append(items, sources, entry, limit)
                break
            end
        end
    end
    return items, sources
end

local function repeatScore(items)
    local seen, score = {}, 0
    for _, item in ipairs(items) do
        if item.identity then
            local previous = seen[item.identity] or 0
            score = score + previous
            seen[item.identity] = previous + 1
        end
    end
    return score
end

Packing.GroupingScore = repeatScore

local function hasRepeatedIdentity(candidates)
    local seen = {}
    for _, entry in ipairs(candidates) do
        for _, item in ipairs(entry.items) do
            local identity = item.identity
            if identity then
                if seen[identity] then return true end
                seen[identity] = true
            end
        end
    end
    return false
end

local function identityGroups(candidates, limit)
    local byIdentity, groups = {}, {}
    for position, entry in ipairs(candidates) do
        local identity = entry.items[1].identity
        local uniform = identity ~= nil
        for index = 2, #entry.items do
            if entry.items[index].identity ~= identity then uniform = false break end
        end
        for index, item in ipairs(orderedItems(entry.items)) do
            local group = byIdentity[item.identity]
            if not group then
                group = {fromSeed = position == 1, savings = {[0] = 0}}
                groups[#groups + 1] = group
                if item.identity then byIdentity[item.identity] = group end
            end
            local count = #group
            if count < limit then
                group[count + 1] = {entry = entry, item = item}
                local savings = uniform and index == #entry.items and #entry.items - 1 or 0
                group.savings[count + 1] = group.savings[count] + savings
            end
        end
    end
    return groups
end

local function groupedChoice(groups, limit, allowUnseeded)
    local seeded, unseeded = {}, {[0] = {score = 0, savings = 0}}
    local reachable = 0
    local function consider(states, slots, previous, group, take)
        local score = previous.score + take * (take - 1) / 2
        local savings = previous.savings + group.savings[take]
        local current = states[slots]
        if not current or score > current.score or (score == current.score and savings > current.savings) then
            states[slots] = {score = score, savings = savings, previous = previous, group = group, take = take}
        end
    end
    -- One state per slot count and seed flag. Processing slot counts downward uses each identity once.
    for _, group in ipairs(groups) do
        for slots = math.min(reachable, limit - 1), 0, -1 do
            local withSeed, withoutSeed = seeded[slots], unseeded[slots]
            for take = 1, math.min(#group, limit - slots) do
                if withSeed then consider(seeded, slots + take, withSeed, group, take) end
                if withoutSeed then
                    consider(group.fromSeed and seeded or unseeded, slots + take, withoutSeed, group, take)
                end
            end
        end
        reachable = math.min(limit, reachable + #group)
    end
    local anchored, unanchored = seeded[limit], allowUnseeded and unseeded[limit]
    if unanchored and (not anchored or unanchored.score > anchored.score
        or (unanchored.score == anchored.score and unanchored.savings > anchored.savings)) then
        return unanchored
    end
    return anchored
end

local function unpackChoice(choice, entries, limit)
    local selected, items, sources = {}, {}, {}
    while choice.group do
        for index = 1, choice.take do
            local row = choice.group[index]
            local chosen = selected[row.entry]
            if not chosen then
                chosen = {}
                selected[row.entry] = chosen
            end
            chosen[#chosen + 1] = row.item
        end
        choice = choice.previous
    end
    for _, entry in ipairs(entries) do
        if selected[entry] then
            append(items, sources, entry, limit, selected[entry])
        end
    end
    return items, sources
end

local function withdrawalSavings(items, sources)
    local seen, savings = {}, 0
    for _, item in ipairs(items) do
        local id = item.parcelID
        if sources[id] then
            -- A complete parcel can be looted in one native operation.
            if seen[id] then savings = savings + 1 end
            seen[id] = true
        end
    end
    return savings
end

local function planCandidates(first, entries, now, canInclude)
    local relay, returned = first.relay == true, first.returned == true
    local candidates, seen, total = {first}, {[first.id] = true}, #first.items
    for _, entry in ipairs(type(entries) == "table" and entries or {}) do
        if available(entry, now) and not seen[entry.id] and entry.sender == first.sender
            and (entry.relay == true) == relay and (entry.returned == true) == returned
            and (not canInclude or canInclude(entry)) then
            candidates[#candidates + 1], seen[entry.id] = entry, true
            total = total + #entry.items
        end
    end
    return candidates, total
end

function Packing.Plan(first, entries, limit, now, canInclude, allowUnseeded)
    if type(limit) ~= "number" or limit < 1 or limit % 1 ~= 0
        or type(now) ~= "number" or not available(first, now)
        or (canInclude and not canInclude(first)) then return {}, {} end

    limit = math.min(limit, 12)
    local relay, returned = first.relay == true, first.returned == true
    if relay and returned then
        if #first.items > limit then return {}, {} end
        return wholePlan({first}, limit)
    end

    local maxScore = limit * (limit - 1) / 2
    local score = #first.items == limit and repeatScore(first.items)
    if score == maxScore then return wholePlan({first}, limit) end

    local candidates, total = planCandidates(first, entries, now, canInclude)

    local items, sources = wholePlan(candidates, limit)
    if total <= limit then return items, sources end
    score = score or repeatScore(items)
    if score == maxScore or not hasRepeatedIdentity(candidates) then return items, sources end

    local choice = groupedChoice(identityGroups(candidates, limit), limit, allowUnseeded == true)
    if not choice or choice.score < score then return items, sources end

    local grouped, groupedSources = unpackChoice(choice, candidates, limit)
    if choice.score > score or withdrawalSavings(grouped, groupedSources) > withdrawalSavings(items, sources) then
        return grouped, groupedSources
    end
    return items, sources
end

local function outgoingAllocation(groups, limit)
    local choices = {[0] = { score = 0, reserveScore = 0 }}
    for _, group in ipairs(groups) do
        local nextChoices = {}
        for slots = limit, 0, -1 do
            local previous = choices[slots]
            if previous then
                for take = 0, math.min(#group, limit - slots) do
                    local left = #group - take
                    local score = previous.score + take * (take - 1) / 2
                    local reserveScore = previous.reserveScore + left * (left - 1) / 2
                    local total = slots + take
                    local current = nextChoices[total]
                    if not current or score > current.score
                        or (score == current.score and reserveScore > current.reserveScore) then
                        nextChoices[total] = {
                            score = score, reserveScore = reserveScore, group = group, take = take, previous = previous,
                        }
                    end
                end
            end
        end
        choices = nextChoices
    end
    local selected, choice = {}, choices[limit]
    while choice.group do
        selected[choice.group] = choice.take
        choice = choice.previous
    end
    return selected
end

local function outgoingRows(groups, selected, reserve)
    local runs = {}
    for _, group in ipairs(groups) do
        local first, last = 1, selected[group]
        if reserve then first, last = last + 1, #group end
        if first <= last then
            runs[#runs + 1] = { group = group, first = first, last = last, size = last - first + 1 }
        end
    end
    table.sort(runs, function(first, second)
        if first.size ~= second.size then return first.size > second.size end
        return first.group.order < second.group.order
    end)
    local rows = {}
    for _, run in ipairs(runs) do
        for index = run.first, run.last do
            local row = run.group[index]
            rows[#rows + 1] = copyAttachment(row, row.parcelID)
        end
    end
    return rows
end

function Packing.SortOutgoing(rows, limit)
    if limit == nil then limit = 12 end
    if type(rows) ~= "table" or type(limit) ~= "number" or limit < 1 or limit % 1 ~= 0 then return end
    local groups, byIdentity, total = {}, {}, 0
    for _, row in ipairs(rows) do
        if type(row) ~= "table" or type(row.identity) ~= "string" or row.identity == ""
            or type(row.count) ~= "number" or row.count < 1 or row.count % 1 ~= 0 then return end
        local group = byIdentity[row.identity]
        if not group then
            group = { order = #groups + 1 }
            groups[#groups + 1], byIdentity[row.identity] = group, group
        end
        group[#group + 1] = row
        total = total + 1
    end
    if total ~= #rows then return end
    limit = math.min(limit, total, 12)
    local selected
    if limit == total then
        selected = {}
        for _, group in ipairs(groups) do selected[group] = #group end
    else
        selected = outgoingAllocation(groups, limit)
    end
    return outgoingRows(groups, selected), outgoingRows(groups, selected, true)
end

function Packing.FastWholePlan(first, entries, limit, now, canInclude, minimumGrouping)
    if type(limit) ~= "number" or limit < 2 or limit % 1 ~= 0
        or type(now) ~= "number" or not available(first, now)
        or (canInclude and not canInclude(first)) or first.relay == true and first.returned == true
        or (minimumGrouping ~= nil and (type(minimumGrouping) ~= "number" or minimumGrouping < 0)) then return end

    local function keepsGrouping(items)
        return not minimumGrouping or minimumGrouping == 0 or repeatScore(items) >= minimumGrouping
    end

    limit = math.min(limit, 12)
    if #first.items == limit then
        local items, sources = wholePlan({first}, limit)
        if keepsGrouping(items) then return items, sources, 1 end
        return
    end
    local candidates, total = planCandidates(first, entries, now, canInclude)
    limit = math.min(limit, total)
    local choices, reachable = {[0] = { calls = 0 }}, 0
    for position, entry in ipairs(candidates) do
        local size = #entry.items
        reachable = math.min(limit, reachable + size)
        -- Read only smaller slot counts so a source can be selected once.
        for slots = reachable, 1, -1 do
            for take = math.min(size, slots), 1, -1 do
                local previous = choices[slots - take]
                if previous then
                    local calls = previous.calls + (take == size and 1 or take)
                    local current = choices[slots]
                    if not current or calls < current.calls then
                        choices[slots] = { entry = entry, previous = previous, take = take, calls = calls }
                    end
                end
            end
        end
        if position == 1 then choices[0] = nil end
    end
    local best = choices[limit]
    if not best or best.calls >= limit then return end

    local wholeItems, wholeSources = wholePlan(candidates, limit)
    local wholeCalls = #wholeItems - withdrawalSavings(wholeItems, wholeSources)
    local wholeKeepsGrouping = keepsGrouping(wholeItems)
    if wholeCalls == best.calls and wholeKeepsGrouping then return wholeItems, wholeSources, best.calls end

    local ordered, choice = {}, best
    while choice.entry do
        ordered[#ordered + 1] = choice
        choice = choice.previous
    end
    local items, sources = {}, {}
    for index = #ordered, 1, -1 do
        local selected = ordered[index]
        append(items, sources, selected.entry, #items + selected.take)
    end
    if keepsGrouping(items) then return items, sources, best.calls end
    if wholeKeepsGrouping and wholeCalls < #wholeItems then return wholeItems, wholeSources, wholeCalls end
end

local function nativeAttachment(item)
    return type(item) == "table" and type(item.slot) == "number"
        and item.slot >= 1 and item.slot <= 12 and item.slot % 1 == 0
        and type(item.identity) == "string" and item.identity ~= ""
        and type(item.link) == "string" and item.link ~= ""
        and type(item.count) == "number" and item.count > 0 and item.count % 1 == 0
end

function Packing.WholeForwardPlan(items, sources, byID, maxNativeRows)
    if type(items) ~= "table" or #items == 0 or #items > 12
        or type(sources) ~= "table" or type(byID) ~= "table" then return end
    if maxNativeRows ~= nil and (type(maxNativeRows) ~= "number" or maxNativeRows < 1 or maxNativeRows % 1 ~= 0) then return end
    local sourceLimit = maxNativeRows and 4 or 3
    local nativeLimit = maxNativeRows and math.min(48, maxNativeRows) or 24
    local reserveLimit = math.max(12, nativeLimit - 12)

    local selected, order = {}, {}
    for _, item in ipairs(items) do
        if not nativeAttachment(item) then return end
        local id = item.parcelID
        if type(id) ~= "string" or type(sources[id]) ~= "boolean" then return end
        local slots = selected[id]
        if not slots then
            slots = {}
            selected[id], order[#order + 1] = slots, id
        end
        if slots[item.slot] then return end
        slots[item.slot] = item
    end
    if #order < 2 or #order > sourceLimit then return end
    for id in pairs(sources) do
        if not selected[id] then return end
    end

    local native, reserve, reserveSources = {}, {}, {}
    local first = byID[order[1]]
    for _, id in ipairs(order) do
        local entry = byID[id]
        if type(entry) ~= "table" or entry.id ~= id or entry.complete ~= true
            or type(entry.sender) ~= "string" or entry.sender == "" or entry.sender ~= first.sender
            or (entry.relay == true) ~= (first.relay == true) or (entry.returned == true) ~= (first.returned == true)
            or type(entry.items) ~= "table" or #entry.items < 1 or #entry.items > 12 then return end
        if #native + #entry.items > nativeLimit then return end
        local seen, matched = {}, 0
        for _, item in ipairs(entry.items) do
            if not nativeAttachment(item) or seen[item.slot] then return end
            seen[item.slot] = true
        end
        for _, item in ipairs(orderedItems(entry.items)) do
            local outgoing = selected[id][item.slot]
            if outgoing then
                if item.identity ~= outgoing.identity or item.count ~= outgoing.count then return end
                matched = matched + 1
            else
                reserve[#reserve + 1] = copyAttachment(item, id)
                reserveSources[id] = true
            end
            native[#native + 1] = copyAttachment(item, id)
        end
        for slot in pairs(selected[id]) do
            if not seen[slot] then return end
        end
        if sources[id] ~= (matched == #entry.items) then return end
    end
    if #reserve == 0 or #reserve > reserveLimit then return end
    return native, reserve, reserveSources
end

local function appendRouteGroup(draft, group, count)
    for index = group.first, group.first + count - 1 do draft[#draft + 1] = group[index] end
    group.first = group.first + count
end

local function enqueueRouteGroup(buckets, size, group)
    local bucket = buckets[size]
    bucket.last = bucket.last + 1
    bucket[bucket.last] = group
end

local function dequeueRouteGroup(bucket)
    local group = bucket[bucket.first]
    bucket[bucket.first], bucket.first = nil, bucket.first + 1
    return group
end

local function routeGroupCounts(buckets, limit)
    local counts = {}
    for size = 1, limit - 1 do
        local bucket = buckets[size]
        counts[size] = bucket.last - bucket.first + 1
    end
    return counts
end

local function adjustRouteCounts(counts, quantities, direction)
    for size, count in pairs(quantities) do counts[size] = counts[size] + direction * count end
end

local function wholeRouteGroups(counts, limit)
    local fits = {[0] = { score = 0 }}
    for size = limit - 1, 1, -1 do
        local available = counts[size]
        local groupScore = size * (size - 1) / 2
        for slots = limit, size, -1 do
            for count = math.min(available, math.floor(slots / size)), 1, -1 do
                local previous = fits[slots - count * size]
                if previous then
                    local score = previous.score + count * groupScore
                    local current = fits[slots]
                    if not current or score > current.score then
                        fits[slots] = { size = size, count = count, score = score, previous = previous }
                    end
                end
            end
        end
    end
    local slots = limit
    while not fits[slots] do slots = slots - 1 end
    local quantities, choice = {}, fits[slots]
    while choice.size do
        quantities[choice.size] = choice.count
        choice = choice.previous
    end
    return quantities, slots
end

local function routePatterns(limit)
    local patterns, quantities = {}, {}
    local function collect(slots, size, score)
        if slots == 0 then
            local pattern = {}
            for groupSize, count in pairs(quantities) do pattern[groupSize] = count end
            patterns[#patterns + 1] = { quantities = pattern, score = score, order = #patterns + 1 }
            return
        end
        for groupSize = math.min(slots, size), 1, -1 do
            quantities[groupSize] = (quantities[groupSize] or 0) + 1
            collect(slots - groupSize, groupSize, score + groupSize * (groupSize - 1) / 2)
            quantities[groupSize] = quantities[groupSize] > 1 and quantities[groupSize] - 1 or nil
        end
    end
    collect(limit, limit - 1, 0)
    table.sort(patterns, function(first, second)
        if first.score ~= second.score then return first.score > second.score end
        return first.order < second.order
    end)
    return patterns
end

local function intactRoute(counts, remaining, limit, routePlanning)
    local patterns = routePlanning and routePlanning[limit]
    if not patterns then
        patterns = routePatterns(limit)
        if routePlanning then routePlanning[limit] = patterns end
    end
    local drafts, rejected = {}, {}
    local tail, attempts = remaining % limit, 0
    local function search(slots)
        if slots < limit then return true end
        local key = table.concat(counts, ":", 1, limit - 1)
        if rejected[key] then return false end
        local required
        -- A group too big for the tail can always be included in the next full draft of an intact route.
        for size = limit - 1, tail + 1, -1 do
            if counts[size] > 0 then required = size; break end
        end
        for _, pattern in ipairs(patterns) do
            attempts = attempts + 1
            if attempts > 8000 then return false end
            local quantities = pattern.quantities
            if not required or quantities[required] then
                local fits = true
                for size, count in pairs(quantities) do
                    if counts[size] < count then fits = false; break end
                end
                if fits then
                    adjustRouteCounts(counts, quantities, -1)
                    drafts[#drafts + 1] = quantities
                    if search(slots - limit) then return true end
                    drafts[#drafts] = nil
                    adjustRouteCounts(counts, quantities, 1)
                end
            end
        end
        rejected[key] = true
        return false
    end
    if search(remaining) then return drafts end
end

local function wholeRouteChoices(buckets, remaining, limit, routePlanning)
    local counts, prefix, slots = routeGroupCounts(buckets, limit), {}, remaining
    while slots >= limit do
        local quantities, filled = wholeRouteGroups(counts, limit)
        if filled < limit then
            -- Reconsider earlier choices only if a greedy full draft left groups that would have to split.
            if #prefix > 0 then return intactRoute(routeGroupCounts(buckets, limit), remaining, limit, routePlanning) or prefix end
            return prefix
        end
        prefix[#prefix + 1] = quantities
        adjustRouteCounts(counts, quantities, -1)
        slots = slots - limit
    end
    return prefix
end

function Packing.PlanRoute(first, entries, limit, now, canInclude, routePlanning)
    local drafts = {}
    if type(limit) ~= "number" or limit < 1 or limit % 1 ~= 0
        or type(now) ~= "number" or not available(first, now)
        or (canInclude and not canInclude(first)) then return drafts end
    limit = math.min(limit, 12)

    local candidates = planCandidates(first, entries, now, canInclude)
    local groups, byIdentity = {}, {}
    for _, entry in ipairs(candidates) do
        local slots = {}
        for _, row in ipairs(entry.items) do
            if not nativeAttachment(row) or slots[row.slot] then return {} end
            slots[row.slot] = row
        end
        for slot = 12, 1, -1 do
            local row = slots[slot]
            if row then
                local group = byIdentity[row.identity]
                if not group then
                    group = { first = 1 }
                    groups[#groups + 1], byIdentity[row.identity] = group, group
                end
                group[#group + 1] = copyAttachment(row, entry.id)
            end
        end
    end

    local buckets, remaining = {}, 0
    for size = 1, limit - 1 do buckets[size] = { first = 1, last = 0 } end
    for _, group in ipairs(groups) do
        while #group - group.first + 1 >= limit do
            local draft = {}
            appendRouteGroup(draft, group, limit)
            drafts[#drafts + 1] = draft
        end
        local size = #group - group.first + 1
        if size > 0 then enqueueRouteGroup(buckets, size, group) end
        remaining = remaining + size
    end

    local preferred, nextWhole = wholeRouteChoices(buckets, remaining, limit, routePlanning), 1
    while remaining >= limit do
        local quantities, filled = preferred[nextWhole], limit
        if quantities then
            nextWhole = nextWhole + 1
        else
            quantities, filled = wholeRouteGroups(routeGroupCounts(buckets, limit), limit)
        end
        local draft = {}
        for size = limit - 1, 1, -1 do
            local bucket = buckets[size]
            for _ = 1, quantities[size] or 0 do
                appendRouteGroup(draft, dequeueRouteGroup(bucket), size)
            end
        end
        if filled < limit then
            -- A maximal whole fill means every remaining group is bigger than the gap.
            local needed = limit - filled
            for size = needed + 1, limit - 1 do
                local bucket = buckets[size]
                if bucket.first <= bucket.last then
                    local group = dequeueRouteGroup(bucket)
                    appendRouteGroup(draft, group, needed)
                    enqueueRouteGroup(buckets, size - needed, group)
                    break
                end
            end
        end
        drafts[#drafts + 1] = draft
        remaining = remaining - limit
    end

    if remaining > 0 then
        local draft = {}
        for size = limit - 1, 1, -1 do
            local bucket = buckets[size]
            while bucket.first <= bucket.last do appendRouteGroup(draft, dequeueRouteGroup(bucket), size) end
        end
        drafts[#drafts + 1] = draft
    end
    return drafts
end

return Packing
