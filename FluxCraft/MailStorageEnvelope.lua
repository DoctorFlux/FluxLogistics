local _, FC = ...
local Envelope = {}
FC.MailStorageEnvelope = Envelope

local function arrayLength(rows)
    if type(rows) ~= "table" then return end
    local length, seen = #rows, 0
    for index in pairs(rows) do
        if type(index) ~= "number" or index < 1 or index > length or index % 1 ~= 0 then return end
        seen = seen + 1
    end
    if seen == length then return length end
end

local function positiveInteger(value)
    return type(value) == "number" and value > 0 and value % 1 == 0
end

local function validStack(row)
    return type(row) == "table" and type(row.identity) == "string" and row.identity ~= "" and positiveInteger(row.count)
end

local function copyForParcel(row, parcelID)
    if row.parcelID == parcelID then return row end
    local copy = {}
    for key, value in pairs(row) do copy[key] = value end
    copy.parcelID = parcelID
    return copy
end

local function descendingSlot(first, second)
    return first.slot > second.slot
end

function Envelope.Compare(planned, remaining)
    local plannedCount, remainingCount = arrayLength(planned), arrayLength(remaining)
    if not plannedCount or plannedCount == 0 or not remainingCount or remainingCount > plannedCount then return end
    local first = planned[1]
    if not validStack(first) or type(first.parcelID) ~= "string" or first.parcelID == "" then return end
    local parcelID = first.parcelID

    local signatureCounts, seenSlots, stillPresent = {}, {}, {}
    for index, row in ipairs(remaining) do
        if not validStack(row) or not positiveInteger(row.slot) or seenSlots[row.slot]
            or row.parcelID ~= nil and row.parcelID ~= parcelID then return end
        seenSlots[row.slot] = true
        local counts = signatureCounts[row.identity]
        if not counts then
            counts = {}
            signatureCounts[row.identity] = counts
        end
        counts[row.count] = (counts[row.count] or 0) + 1
        stillPresent[index] = copyForParcel(row, parcelID)
    end

    local removed, matched = {}, 0
    for _, row in ipairs(planned) do
        if not validStack(row) or row.parcelID ~= parcelID then return end
        local counts = signatureCounts[row.identity]
        local available = counts and counts[row.count]
        if available and available > 0 then
            counts[row.count] = available - 1
            matched = matched + 1
        else
            removed[#removed + 1] = row
        end
    end
    if matched ~= remainingCount then return end

    table.sort(stillPresent, descendingSlot)
    return removed, stillPresent
end
