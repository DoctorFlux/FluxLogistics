local FC = {}
assert(loadfile("../_FluxUI/Mail/MailStorageTransfer.lua"))("_FluxUI", { MailStorageContext = FC, Flux = {} })
local Transfer = assert(FC.MailStorageTransfer)

Enum = {BagIndex = {ReagentBag = 5}}
NUM_BAG_SLOTS, NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4, 5
local function link(id, variant)
    return "|Hitem:" .. id .. ":" .. (variant or 0) .. "|h[Item]|h"
end
local cloth, variant, herb, reagent, ordinary = link(101), link(101, 2), link(102), link(103), link(104)
local cold = link(105)
local metadata = {
    [cloth] = {max = 10}, [variant] = {max = 10}, [herb] = {max = 10, family = 32, reagent = true},
    [reagent] = {max = 10, reagent = true}, [ordinary] = {max = 1},
}
local bags = {
    [0] = {size = 2, free = 1, items = {{hyperlink = cloth, stackCount = 7}}},
    [1] = {size = 1, free = 1, family = 32}, [5] = {size = 1, free = 1, family = 0},
}
C_Container = {
    GetContainerNumSlots = function(bag) return bags[bag] and bags[bag].size or 0 end,
    GetContainerNumFreeSlots = function(bag) return bags[bag].free, bags[bag].family end,
    GetContainerItemInfo = function(bag, slot) return bags[bag].items and bags[bag].items[slot] end,
}
C_Item = {
    GetItemInfo = function(item)
        local info = metadata[item]
        if info then return unpack({[8] = info.max, [17] = info.reagent}, 1, 17) end
    end,
    GetItemFamily = function(item) return metadata[item] and metadata[item].family end,
}
bit = {band = function(first, second) return first == second and first or 0 end}

local function stack(item, count)
    return {link = item, identity = Transfer.Identity(item), count = count}
end

assert(Transfer.FreeBagSlots() == 1, "specialty and reagent bag slots are not generic space")
assert(Transfer.FitStacks({stack(cloth, 6), stack(cloth, 7), stack(ordinary, 1)}) == 2,
    "matching carried stack room and newly opened stack room are consumed only once across a batch")

bags[0].size, bags[0].free = 1, 0
assert(Transfer.FitStacks({stack(variant, 1)}) == 0, "a different exact variant cannot use the existing stack")
assert(Transfer.FitStacks({stack(cloth, 3)}) == 1)
bags[0].items[1].isLocked = true
assert(Transfer.FitStacks({stack(cloth, 3)}) == 0, "locked stack room is unavailable")
bags[0].items[1].isLocked = nil

assert(Transfer.FitStacks({stack(herb, 1), stack(reagent, 1), stack(ordinary, 1)}) == 2,
    "the herb bag handles its match and preserves the verified reagent slot for another reagent")
assert(Transfer.FitStacks({stack(cold, 1)}) == 0, "unknown affinity cannot consume a specialty or reagent slot")
bags[0].size, bags[0].free = 2, 1
assert(Transfer.FitStacks({stack(cold, 5), stack(cold, 5)}) == 1,
    "an uncached native stack fits an empty generic slot but provides no forecast merge room")

local modern = C_Container
C_Container = nil
GetContainerNumSlots, GetContainerNumFreeSlots = modern.GetContainerNumSlots, modern.GetContainerNumFreeSlots
GetContainerItemInfo = function(bag, slot)
    local item = modern.GetContainerItemInfo(bag, slot)
    if item then return nil, item.stackCount, item.isLocked, nil, nil, nil, item.hyperlink end
end
assert(Transfer.FreeBagSlots() == 1 and Transfer.FitStacks({stack(cloth, 6), stack(cloth, 7)}) == 2,
    "the legacy container surface provides the same live budget")
GetContainerNumFreeSlots = nil
assert(Transfer.FreeBagSlots() == nil and Transfer.FitStacks({stack(cloth, 1)}) == nil,
    "unavailable native free-slot data cannot authorize an automatic pickup")
print("Mailbox storage live bag capacity and stack fitting fixtures passed")
