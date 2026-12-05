local _, FC = ...
local Essences = {}
FC.Essences = Essences

local byOutput, related = {}, {}
local function combine(small, large, spell)
    byOutput[large] = {input = small, output = large, count = 3, yield = 1,
        spell = spell, action = "Combine"}
    related[small], related[large] = true, true
end

local function pair(lesser, greater, combineSpell, splitSpell)
    combine(lesser, greater, combineSpell)
    byOutput[lesser] = {input = greater, output = lesser, count = 1, yield = 3,
        spell = splitSpell, action = "Split"}
end

pair(10938, 10939, 13361, 13362) -- Magic
pair(10998, 11082, 13497, 13498) -- Astral
pair(11134, 11135, 13632, 13633) -- Mystic
pair(11174, 11175, 13739, 13740) -- Nether
pair(16202, 16203, 20039, 20040) -- Eternal
pair(22447, 22446, 32977, 32978) -- Planar
pair(34056, 34055, 44123, 44122) -- Cosmic
pair(52718, 52719, 74186, 74187) -- Celestial
combine(34053, 34052, 61755) -- Dream Shard
combine(52720, 52721, 74188) -- Heavenly Shard
combine(74252, 74247, 103850) -- Ethereal Shard

local requested, confirmed, revision = {}, {}, 0
local function public(value)
    return not issecretvalue or not issecretvalue(value)
end

function Essences.GetRevision()
    return revision
end

function Essences.IsRelatedItem(itemID)
    return related[tonumber(itemID)] == true
end

function Essences.GetPair(itemID)
    local route = byOutput[tonumber(itemID)]
    if not route or not byOutput[route.input] then return end
    if route.action == "Split" then return route.output, route.input end
    return route.input, route.output
end

function Essences.FromOutput(itemID)
    local route = byOutput[tonumber(itemID)]
    local getSpell = C_Item and C_Item.GetItemSpell or GetItemSpell
    if not route or not getSpell then return end
    if confirmed[route.input] then return route end
    local ok, _, spell = pcall(getSpell, route.input)
    if ok and public(spell) and spell == route.spell then
        confirmed[route.input] = true
        revision = revision + 1
        return route
    end
    if C_Item and C_Item.RequestLoadItemDataByID and not requested[route.input] then
        requested[route.input] = true
        C_Item.RequestLoadItemDataByID(route.input)
    end
end

function Essences.Recipe(itemID, actor)
    local route = actor and Essences.FromOutput(itemID)
    if not route then return end
    return {id = "essence:" .. route.output, outputKind = "item", outputItemID = route.output,
        yield = route.yield, essenceAction = route.action, learned = true, completeness = "complete",
        characterKey = actor, reagents = {{itemID = route.input, quantity = route.count}}}
end

-- Account previews use the same whole conversion batches when only purchase
-- quotes are available. The workbench planner additionally allocates stock.
function Essences.BestPurchase(itemID, quantity, quote, cash)
    local best = quote(itemID, quantity) or nil
    local route = Essences.FromOutput(itemID)
    if not route then return best end
    local function cost(price)
        return (not cash and price.materialValue) or price.copper
    end
    local function compare(executions)
        if executions < 1 then return end
        local converted = math.min(quantity, executions * route.yield)
        local inputCount, shortfall = executions * route.count, quantity - converted
        local inputPrice = quote(route.input, inputCount)
        local directPrice = shortfall > 0 and quote(itemID, shortfall)
        if not inputPrice or shortfall > 0 and not directPrice then return end
        local copper = inputPrice.copper + (directPrice and directPrice.copper or 0)
        local value = (inputPrice.materialValue or inputPrice.copper) * converted / (executions * route.yield)
            + (directPrice and (directPrice.materialValue or directPrice.copper) or 0)
        local score = cash and copper or value
        if best and (score > cost(best) or score == cost(best) and copper >= best.copper) then return end
        best = {copper = copper, materialValue = value, quantity = quantity,
            confidence = (inputPrice.confidence == "observed" and (not directPrice or directPrice.confidence == "observed"))
                and "observed" or "estimate",
            estimated = inputPrice.estimated or directPrice and directPrice.estimated,
            conversion = {action = route.action, input = route.input, inputCount = inputCount,
                price = inputPrice, output = converted}, directQuantity = shortfall, directPrice = directPrice or nil}
    end
    local full = math.ceil(quantity / route.yield)
    compare(full)
    compare(full - 1)
    for executions = 1, math.min(full - 2, 24) do compare(executions) end
    return best
end

-- Item use shares the bag right-click API with selling and transfers. Wait
-- until those interaction modes and any cursor operation have ended.
function Essences.CanUse()
    local inventory = _G.FluxInv
    if inventory and inventory.IsBankOpen and inventory.IsBankOpen() then return false end
    for _, name in ipairs({"BankFrame", "AccountBankPanel", "GuildBankFrame", "MailFrame", "MerchantFrame",
        "TradeFrame", "AuctionFrame", "AuctionHouseFrame", "VoidStorageFrame", "ItemUpgradeFrame"}) do
        local frame = _G[name]
        local visible = frame and (frame.IsVisible or frame.IsShown)
        if visible and visible(frame) then return false end
    end
    local cursor = GetCursorInfo and GetCursorInfo()
    local isTargeting = C_Spell and C_Spell.IsSpellTargeting or SpellIsTargeting
    local targeting = isTargeting and isTargeting()
    return public(cursor) and cursor == nil and public(targeting) and not targeting
end

function Essences.FindCarriedSlot(itemID)
    local container = C_Container
    local slots = container and container.GetContainerNumSlots or GetContainerNumSlots
    local info = container and container.GetContainerItemInfo or GetContainerItemInfo
    local cooldown = container and container.GetContainerItemCooldown or GetContainerItemCooldown
    if not (slots and info) then return end
    local owner = _G.Flux
    local containers = owner and owner.Inventory and owner.Inventory.Containers
    local bags = containers and containers.GetCarriedBagIDs and containers.GetCarriedBagIDs()
    if not bags then
        bags = {}
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do bags[#bags + 1] = bag end
    end
    local found
    for _, bag in ipairs(bags) do
        local count = slots(bag)
        if public(count) and type(count) == "number" then
            for slot = 1, count do
                local data, _, locked, _, _, _, _, _, _, id = info(bag, slot)
                if public(data) and type(data) == "table" then id, locked = data.itemID, data.isLocked end
                if public(id) and id == itemID then
                    found = true
                    if public(locked) and not locked then
                        if not cooldown then return bag, slot end
                        local start, duration = cooldown(bag, slot)
                        if public(start) and public(duration) and type(start) == "number" and type(duration) == "number"
                            and (duration == 0 or start == 0 or GetTime and GetTime() >= start + duration) then
                            return bag, slot
                        end
                    end
                end
            end
        end
    end
    return nil, nil, found
end
