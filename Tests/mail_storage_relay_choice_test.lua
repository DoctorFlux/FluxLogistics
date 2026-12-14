local function fixture()
    local scene = {
        mapID = 100, worldID = 1, instanceID = 0, instanceType = "none", difficultyID = 0,
        x = 0.5, y = 0.5, width = 1000, height = 100, coordinateReads = 0,
    }
    local env = setmetatable({}, {__index = _G})
    env.C_Map = {
        GetBestMapForUnit = function(unit)
            assert(unit == "player")
            return scene.mapID
        end,
        GetPlayerMapPosition = function(mapID, unit)
            assert(mapID == scene.mapID and unit == "player")
            return {x = scene.x, y = scene.y}
        end,
        GetWorldPosFromMapPos = function(mapID, position)
            assert(mapID == scene.mapID)
            scene.coordinateReads = scene.coordinateReads + 1
            return scene.worldID, {x = position.x * scene.width, y = position.y * scene.height}
        end,
    }
    env.GetInstanceInfo = function()
        return "Map", scene.instanceType, scene.difficultyID, nil, nil, nil, nil, scene.instanceID,
            nil, nil, nil, scene.instanceServerID
    end
    local addon = {}
    local chunk = assert(loadfile("../_FluxUI/Mail/MailStorageRelayChoice.lua"))
    setfenv(chunk, env)("_FluxUI", { MailStorageContext = addon })
    return addon.MailStorageRelayChoice, scene, env
end

local choice, scene, env = fixture()
local function chooseAssigned(choice, rows, characters, locations, requiredStacks)
    local roles = { favorite = true }
    return choice.Choose(rows, characters, locations, requiredStacks, function() return roles end)
end

local mailboxLocations = {}
local characters = {one = {}, two = {}, otherMap = {}, otherInstance = {}}
local rows = {
    {key = "otherMap", eligible = true},
    {key = "otherInstance", eligible = true},
    {key = "one", eligible = true},
    {key = "two", eligible = true},
}

choice.RecordMailbox({}, mailboxLocations, 10)
assert(#mailboxLocations == 1 and mailboxLocations[1].observedAt == 10)
scene.x = 0.508
choice.RecordMailbox({}, mailboxLocations, 20)
assert(#mailboxLocations == 1 and mailboxLocations[1].observedAt == 20,
    "nearby visits on the same map coalesce and refresh the observation")

scene.x, scene.y = 0.55, 0.5
choice.RecordLogin(characters.one, 300)
choice.RecordLogout(characters.one, false, 301)

scene.x, scene.y = 0.508, 0.7
choice.RecordLogin(characters.two, 100)
choice.RecordLogout(characters.two, false, 110)

scene.mapID, scene.y = 101, 0.5
choice.RecordLogin(characters.otherMap, 400)
choice.RecordLogout(characters.otherMap, false, 401)

scene.mapID, scene.instanceID = 100, 33
choice.RecordLogin(characters.otherInstance, 500)
choice.RecordLogout(characters.otherInstance, false, 501)

local reads = scene.coordinateReads
assert(chooseAssigned(choice, rows, characters, mailboxLocations) == rows[4],
    "distance uses world yards on matching maps and instances instead of normalized deltas or recency")
assert(scene.coordinateReads == reads, "choosing a relay uses persisted observations only")

choice.RecordLogout(characters.otherInstance, true, 502)
assert(chooseAssigned(choice, rows, characters, mailboxLocations) == rows[2], "a confirmed mailbox takes priority")
rows[2].eligible = false
assert(chooseAssigned(choice, rows, characters, mailboxLocations) == rows[4], "ineligible characters cannot be selected")
rows[2].eligible = true

env.C_Map = false
choice.RecordLogout(characters.otherInstance, false, 503)
assert(not characters.otherInstance.relayAtMailbox and not characters.otherInstance.relayPosition,
    "an unavailable logout sample cannot keep a stale mailbox or distance claim")
choice.RecordLogout(characters.otherInstance, true, 504)
assert(characters.otherInstance.relayAtMailbox and not characters.otherInstance.relayPosition,
    "an open mailbox confirms availability without inventing a position")
choice.RecordLogin(characters.otherInstance, 510)
assert(not characters.otherInstance.relayAtMailbox and not characters.otherInstance.relayPosition)

choice.RecordMailbox(characters.one, mailboxLocations, 11)
choice.RecordMailbox(characters.two, mailboxLocations, 12)
choice.RecordLogout(characters.one, false, 510)
choice.RecordLogout(characters.two, false, 510)
assert(chooseAssigned(choice, {rows[3], rows[4]}, characters, mailboxLocations) == rows[4],
    "mailbox visit time breaks unmeasured distance ties before login recency")
choice.RecordMailbox(characters.one, mailboxLocations, 12)
choice.RecordLogout(characters.one, false, 511)
assert(chooseAssigned(choice, {rows[4], rows[3]}, characters, mailboxLocations) == rows[3],
    "last login breaks an equal visit time")
choice.RecordLogin(characters.two, 300)
assert(chooseAssigned(choice, {rows[4], rows[3]}, characters, mailboxLocations) == rows[4],
    "original eligible order breaks a complete tie")
assert(chooseAssigned(choice, {{key = "one", eligible = false}}, characters, mailboxLocations) == nil)

local bounded, boundedScene, boundedEnv = fixture()
local learned = {}
boundedScene.mapID, boundedScene.width = 200, 5000
for index = 1, 120 do
    boundedScene.x = index * 0.007
    bounded.RecordMailbox({}, learned, index)
end
assert(#learned == 100 and learned[1].observedAt == 21 and learned[100].observedAt == 120,
    "the learned location cache is bounded by the most recent visits")

local secret = {}
boundedEnv.issecretvalue = function(value) return value == secret end
boundedScene.x = secret
local unknown = {}
local previousReads = boundedScene.coordinateReads
bounded.RecordMailbox(unknown, learned, 130)
assert(unknown.relayAtMailbox and not unknown.relayPosition and boundedScene.coordinateReads == previousReads,
    "unavailable coordinates stay opaque and never reach the world conversion")
boundedScene.x = 0.1
boundedEnv.C_Map.GetWorldPosFromMapPos = function() error("position unavailable at logout") end
bounded.RecordLogout(unknown, false, 131)
assert(not unknown.relayPosition and not unknown.relayAtMailbox,
    "a refused map read does not retain previous positional evidence")

local instanced, instanceScene = fixture()
local instanceMailboxes, instanceCharacters = {}, {same = {}, different = {}}
instanceScene.instanceType, instanceScene.instanceID, instanceScene.difficultyID = "party", 81, 1
instanceScene.instanceServerID = 987
instanced.RecordMailbox({}, instanceMailboxes, 400)
instanceScene.x = 0.52
instanced.RecordLogout(instanceCharacters.same, false, 401)
instanceScene.x, instanceScene.instanceServerID = 0.5, 654
instanced.RecordLogout(instanceCharacters.different, false, 402)
assert(chooseAssigned(instanced, {{key = "different"}, {key = "same"}}, instanceCharacters, instanceMailboxes).key == "same",
    "identical map layouts in different server instances are independent")

local capacity, capacityScene = fixture()
local capacityMailboxes = {}
local capacityCharacters = {near = {}, far = {}, withoutEstimate = {}}
local capacityRows = {{key = "near"}, {key = "far"}, {key = "withoutEstimate"}}
capacity.RecordMailbox({}, capacityMailboxes, 10)
capacityScene.x = 0.51
capacity.RecordLogout(capacityCharacters.near, true, 11)
capacityScene.x = 0.95
capacity.RecordLogout(capacityCharacters.far, false, 12)
capacity.RecordLogout(capacityCharacters.withoutEstimate, false, 13)
capacityCharacters.near.relayFreeSlots, capacityCharacters.far.relayFreeSlots = 0, 10
assert(chooseAssigned(capacity, capacityRows, capacityCharacters, capacityMailboxes, 6) == capacityRows[2],
    "a known full fit is selected ahead of zero and unknown capacity")
assert(chooseAssigned(capacity, capacityRows, capacityCharacters, capacityMailboxes) == capacityRows[1],
    "capacity is ignored when the caller provides no parcel size")
capacityCharacters.near.relayFreeSlots = 6
assert(chooseAssigned(capacity, capacityRows, capacityCharacters, capacityMailboxes, 6) == capacityRows[1],
    "among full fits, proximity matters more than additional unused bag space")
capacityCharacters.near.relayFreeSlots, capacityCharacters.far.relayFreeSlots = 0, 3
assert(chooseAssigned(capacity, {capacityRows[1], capacityRows[2]}, capacityCharacters, capacityMailboxes, 6) == capacityRows[2],
    "positive known partial capacity is preferred to zero when there is no full fit")
capacityCharacters.withoutEstimate.relayAtMailbox = true
assert(chooseAssigned(capacity, capacityRows, capacityCharacters, capacityMailboxes, 6) == capacityRows[3],
    "an unknown estimate remains viable when there is no known full fit")

-- Relay selection uses the strongest assigned role before considering mailbox history.
local priority = { "banker", "gold", "overflow", "disenchant", "mail", "seller", "buyer", "favorite" }
local candidates, observations = {}, {}
local function getRoles(row) return row.roles end
for rank = #priority, 1, -1 do
    local role = priority[rank]
    candidates[#candidates + 1] = { key = role, roles = { [role] = true } }
end
candidates[2].roles.favorite = true
observations.recent = { relayLastMailboxAt = 900, relayFreeSlots = 20 }
observations.older = { relayLastMailboxAt = 800, relayLastLoginAt = 1000, relayAtMailbox = true }
observations.noVisit = { relayLastLoginAt = 1200, relayAtMailbox = true }
candidates[#candidates + 1] = { key = "recent" }
candidates[#candidates + 1] = { key = "older" }
candidates[#candidates + 1] = { key = "noVisit" }
observations.banker = { relayFreeSlots = 1 }
local expected = { "banker", "gold", "overflow", "disenchant", "mail", "seller", "buyer", "favorite", "recent", "older" }
for _, key in ipairs(expected) do
    local selected = choice.Choose(candidates, observations, mailboxLocations, 12, getRoles)
    assert(selected and selected.key == key, "expected relay " .. key)
    selected.eligible = false
end
assert(choice.Choose(candidates, observations, mailboxLocations, 12, getRoles) == nil,
    "login or inferred mailbox presence alone does not qualify as a fallback")
assert(choice.Choose({{key = "buyer", roles = {buyer = true}}, {key = "recent"}}, observations,
    mailboxLocations, 12, getRoles).key == "buyer", "an auction buyer takes priority over an unassigned alt")

print("mail storage relay choice tests passed")
