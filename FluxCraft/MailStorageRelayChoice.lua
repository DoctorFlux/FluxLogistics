local _, FC = ...
local Choice = {}
FC.MailStorageRelayChoice = Choice

local MAX_MAILBOXES = 100
local MERGE_RADIUS_SQUARED = 12 * 12
local NO_DISTANCE = math.huge
local EMPTY = {}

local function public(value)
    return not issecretvalue or not issecretvalue(value)
end

local function number(value)
    return public(value) and type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function coordinates(position)
    if not public(position) or type(position) ~= "table" or canaccesstable and not canaccesstable(position) then return end
    local x, y = position.x, position.y
    if number(x) and number(y) then return x, y end
end

local function currentPosition(now)
    local map = C_Map
    if not (map and map.GetBestMapForUnit and map.GetPlayerMapPosition and map.GetWorldPosFromMapPos
        and GetInstanceInfo) then return end

    local mapID = map.GetBestMapForUnit("player")
    if not number(mapID) or mapID <= 0 or mapID % 1 ~= 0 then return end
    local mapPosition = map.GetPlayerMapPosition(mapID, "player")
    local mapX, mapY = coordinates(mapPosition)
    if not mapX or mapX < 0 or mapX > 1 or mapY < 0 or mapY > 1 or mapX == 0 and mapY == 0 then return end

    local worldID, worldPosition = map.GetWorldPosFromMapPos(mapID, mapPosition)
    local x, y = coordinates(worldPosition)
    if not number(worldID) or not x then return end
    local _, instanceType, difficultyID, _, _, _, _, instanceID, _, _, _, instanceServerID = GetInstanceInfo()
    if not (public(instanceType) and type(instanceType) == "string" and instanceType ~= ""
        and number(difficultyID) and number(instanceID)) then return end

    return {
        mapID = mapID, worldID = worldID, x = x, y = y, observedAt = now,
        instanceType = instanceType, instanceID = instanceID, difficultyID = difficultyID,
        instanceServerID = instanceType ~= "none" and number(instanceServerID) and instanceServerID or nil,
    }
end

local function readPosition(now)
    local success, position = pcall(currentPosition, now)
    if success then return position end
end

local function distanceSquared(position, mailbox)
    -- World coordinates remove UI map aspect distortion. Require the same map
    -- as well, since different map floors may occupy the same world coordinates.
    if type(mailbox) ~= "table" or position.mapID ~= mailbox.mapID or position.worldID ~= mailbox.worldID
        or position.instanceID ~= mailbox.instanceID or position.instanceType ~= mailbox.instanceType
        or position.difficultyID ~= mailbox.difficultyID or position.instanceServerID ~= mailbox.instanceServerID
        or not number(mailbox.x) or not number(mailbox.y) then return end
    local dx, dy = position.x - mailbox.x, position.y - mailbox.y
    return dx * dx + dy * dy
end

function Choice.RecordLogin(character, now)
    if type(character) ~= "table" then return end
    character.relayLastLoginAt = now
    character.relayAtMailbox, character.relayPosition = nil, nil
end

function Choice.RecordMailbox(character, mailboxLocations, now)
    if type(character) ~= "table" then return end
    local position = readPosition(now)
    character.relayLastMailboxAt, character.relayAtMailbox = now, true
    character.relayPosition = position
    if not position or type(mailboxLocations) ~= "table" then return end

    for index = #mailboxLocations, 1, -1 do
        local distance = distanceSquared(position, mailboxLocations[index])
        if distance and distance <= MERGE_RADIUS_SQUARED then
            table.remove(mailboxLocations, index)
        end
    end
    while #mailboxLocations >= MAX_MAILBOXES do table.remove(mailboxLocations, 1) end
    mailboxLocations[#mailboxLocations + 1] = position
end

function Choice.RecordLogout(character, mailboxOpen, now)
    if type(character) ~= "table" then return end
    character.relayAtMailbox = mailboxOpen == true
    -- A prior visit cannot stand in for a missing logout position.
    character.relayPosition = readPosition(now)
end

local function nearestMailbox(position, mailboxLocations)
    local nearest = NO_DISTANCE
    if type(position) ~= "table" or not number(position.x) or not number(position.y) then return nearest end
    for _, mailbox in ipairs(mailboxLocations) do
        local distance = distanceSquared(position, mailbox)
        if distance and distance < nearest then nearest = distance end
    end
    return nearest
end

local function capacityTier(character, requiredStacks)
    if not requiredStacks then return 0 end
    local free = character.relayFreeSlots
    if not number(free) or free < 0 then return 1 end
    if free >= requiredStacks then return 2 end
    return free > 0 and 1 or 0
end

function Choice.Choose(eligibleRows, characters, mailboxLocations, requiredStacks)
    characters, mailboxLocations = characters or EMPTY, mailboxLocations or EMPTY
    if not number(requiredStacks) or requiredStacks <= 0 then requiredStacks = nil end
    local bestRow, bestCapacity, bestAtMailbox, bestDistance, bestVisit, bestLogin
    for _, row in ipairs(eligibleRows or EMPTY) do
        if row.eligible ~= false then
            local character = characters[row.key] or EMPTY
            local capacity = capacityTier(character, requiredStacks)
            local atMailbox = character.relayAtMailbox == true and 1 or 0
            local preferred = not bestRow or capacity > bestCapacity
                or capacity == bestCapacity and atMailbox > bestAtMailbox
            if preferred or capacity == bestCapacity and atMailbox == bestAtMailbox then
                local distance = nearestMailbox(character.relayPosition, mailboxLocations)
                local visit = number(character.relayLastMailboxAt) and character.relayLastMailboxAt or 0
                local login = number(character.relayLastLoginAt) and character.relayLastLoginAt or 0
                if preferred or distance < bestDistance
                    or distance == bestDistance and (visit > bestVisit or visit == bestVisit and login > bestLogin) then
                    bestRow, bestCapacity, bestAtMailbox, bestDistance, bestVisit, bestLogin =
                        row, capacity, atMailbox, distance, visit, login
                end
            end
        end
    end
    return bestRow
end
