local addon = {}
assert(loadfile("../_FluxUI/Mail/MailStorageEnvelope.lua"))("_FluxUI", { MailStorageContext = addon, Flux = {} })
local compare = addon.MailStorageEnvelope.Compare
local parcelID = "known-parcel"
local planned = {
    {parcelID = parcelID, slot = 1, identity = "item:100", count = 5, metadata = "first copy"},
    {parcelID = parcelID, slot = 2, identity = "item:100", count = 5, metadata = "second copy"},
    {parcelID = parcelID, slot = 3, identity = "item:100", count = 8, metadata = "different quantity"},
    {parcelID = parcelID, slot = 4, identity = "item:200", count = 2, metadata = "last stack"},
}

local removed, stillPresent = compare(planned, {})
assert(#removed == 4 and #stillPresent == 0)
for index, row in ipairs(planned) do assert(removed[index] == row) end
assert(removed ~= planned, "full collection preserves stack metadata without aliasing the input array")

local compacted = {
    {slot = 1, identity = "item:100", count = 5, nativeName = "duplicate left"},
    {slot = 2, identity = "item:200", count = 2, nativeName = "moved from slot four"},
}
removed, stillPresent = compare(planned, compacted)
assert(#removed == 2 and removed[1] == planned[2] and removed[2] == planned[3],
    "remaining duplicates consume equal planned signatures one at a time")
assert(#stillPresent == 2 and stillPresent[1].slot == 2 and stillPresent[2].slot == 1)
assert(stillPresent[1].nativeName == "moved from slot four" and stillPresent[1].parcelID == parcelID)
assert(stillPresent[2].nativeName == "duplicate left" and stillPresent[2].parcelID == parcelID)
assert(compacted[1].parcelID == nil and compacted[2].parcelID == nil and compacted[1].slot == 1,
    "live rows keep their remapped slots and are never mutated")

removed, stillPresent = compare(planned, {planned[4], planned[1], planned[3], planned[2]})
assert(#removed == 0 and #stillPresent == 4)
for index = 1, #planned do assert(stillPresent[index] == planned[#planned - index + 1]) end
assert(planned[1].slot == 1 and planned[4].slot == 4, "no removal is valid and leaves the plan untouched")

assert(compare(planned, {{slot = 1, identity = "item:999", count = 5}}) == nil,
    "an unexpected identity invalidates the whole observation")
assert(compare(planned, {{slot = 1, identity = "item:100", count = 10}}) == nil,
    "two equal stack quantities cannot be combined into one different signature")
assert(compare(planned, {
    {slot = 1, identity = "item:100", count = 5},
    {slot = 2, identity = "item:100", count = 5},
    {slot = 3, identity = "item:100", count = 5},
}) == nil, "an extra duplicate within the total planned size invalidates the whole observation")
assert(compare(planned, {{slot = 1, identity = "item:100", count = 5, parcelID = "other"}}) == nil)
assert(compare(planned, {{slot = 1, identity = "item:100", count = 5}, {slot = 1, identity = "item:100", count = 8}}) == nil)
assert(compare(planned, {[2] = {slot = 1, identity = "item:100", count = 5}}) == nil)

print("mail storage envelope comparison tests passed")
