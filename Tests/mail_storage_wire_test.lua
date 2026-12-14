local FC = {}
local Wire = assert(loadfile("../_FluxUI/Mail/MailStorageWire.lua"))("_FluxUI", { MailStorageContext = FC, Flux = {} })
assert(FC.MailStorageWire == Wire)

local sender, recipient = "Mailalt-MoonGuard", "Crafter-MoonGuard"
for _, kind in ipairs({"S", "R", "H"}) do
    local id = "1796212345-42"
    local subject = assert(Wire.Encode(id, kind, sender, recipient))
    local received = assert(Wire.Decode(subject))
    assert(subject:match("^Flux Storage 2" .. kind .. " " .. id:gsub("%-", "%%-") .. " [0-9a-f]+$")
        and received.id == id and received.kind == kind and #received.sender == 8 and #received.recipient == 8)
    assert(Wire.Matches(received, sender:upper(), recipient:lower()))
    assert(not Wire.Matches(received, recipient, sender) and not Wire.Matches(received, sender, "Crafter-Proudmoore")
        and not Wire.Matches(received, nil, recipient))
    local returned = "Renvoi — " .. subject
    assert(not Wire.Decode(returned) and Wire.Matches(assert(Wire.Decode(returned, true)), sender, recipient))
    assert(not Wire.Decode(subject .. " ", true) and not Wire.Decode(subject .. " follow-up", true)
        and not Wire.Decode(subject:sub(1, -2), true) and not Wire.Decode(subject .. "f", true))
end

local longest = string.rep("1", 10) .. "-" .. string.rep("9", 16)
local subject = assert(Wire.Encode(longest, "H", sender, recipient))
assert(#subject == 60 and Wire.Decode(subject).id == longest)
assert(not Wire.Encode(longest .. "9", "H", sender, recipient)
    and not Wire.Encode("1796212345--42", "S", sender, recipient)
    and not Wire.Encode("1796212345", "S", sender, recipient)
    and not Wire.Encode("1796212345-42", "X", sender, recipient)
    and not Wire.Encode("1796212345-42", "S", " ", recipient))
assert(not Wire.Decode("Flux Storage 1796212345-42", true), "legacy mail has its own adoption rules")

local forever = assert(Wire.Decode(assert(Wire.Encode("1796212345-42", "R", " D'Ærinn North-Vale ", "Willow"))))
assert(Wire.Matches(forever, "d'Ærinn north-vale", "willow")
    and not Wire.Matches(forever, "D'ÆrinnNorth-Vale", "Willow")
    and not Wire.Matches(forever, "D'Ærinn North-Vale\t", "Willow"))

local outgoing = "1796212345-1234-235255"
local ids, reversed = {}, {}
for index = 1, 12 do
    ids[index] = ("1796212345-%d-235255"):format(1200 + index)
    reversed[13 - index] = ids[index]
end
local receipt = assert(Wire.Encode(outgoing, "H", sender, recipient, reversed))
local decoded = assert(Wire.Decode(receipt))
assert(Wire.MaybeSubject(receipt) and receipt:match("^FS3H ") and #receipt <= 60
    and decoded.id == outgoing and decoded.kind == "H" and Wire.Matches(decoded, sender, recipient))
local receivedIDs = assert(Wire.MatchReceipt(decoded, reversed))
assert(#receivedIDs == 12 and table.concat(receivedIDs, ",") == table.concat(ids, ","))
assert(not Wire.MatchReceipt(decoded, {ids[1]}) and not Wire.MatchReceipt(decoded, nil))
local alternate = "1796212345-1201-111111"
reversed[13] = alternate
assert(not Wire.MatchReceipt(decoded, reversed), "two different origins with the same marked serial are ambiguous")
reversed[13], reversed[12] = nil, alternate
assert(not Wire.MatchReceipt(decoded, reversed), "matching serials cannot substitute a different origin")
reversed[12] = ids[1]
assert(Wire.MatchReceipt(decoded, reversed))
assert(not Wire.Decode("Returned: " .. receipt) and Wire.Decode("Returned: " .. receipt, true))
assert(not Wire.Decode(receipt .. " ") and not Wire.Decode((receipt:gsub("%.[0-9a-z]+$", ".00")))
    and not Wire.Decode((receipt:gsub(" [0-9a-z%.]+$", " 1.0.0")))
    and not Wire.Decode((receipt:gsub(" [0-9a-z%.]+$", " 1.2.0"))))

local otherRoute = assert(Wire.Encode(outgoing, "H", sender, "Crafter-Proudmoore", reversed))
local otherPrefix = assert(otherRoute:match("^(.*) [0-9a-z%.]+$"))
local receiptSuffix = assert(receipt:match("([0-9a-z%.]+)$"))
local moved = assert(Wire.Decode(otherPrefix .. " " .. receiptSuffix))
assert(not Wire.MatchReceipt(moved, reversed) and not Wire.Matches(decoded, sender, "Crafter-Proudmoore"))
local otherShipment = assert(Wire.Decode((receipt:gsub("235255 ", "235256 ", 1))))
assert(not Wire.MatchReceipt(otherShipment, reversed))
local sparseReceipt = assert(Wire.Encode(outgoing, "H", sender, recipient, {ids[9], ids[1], ids[6]}))
local sparseIDs = assert(Wire.MatchReceipt(assert(Wire.Decode(sparseReceipt)), reversed))
assert(#sparseIDs == 3 and sparseIDs[1] == ids[1] and sparseIDs[2] == ids[6] and sparseIDs[3] == ids[9])

local overflow = {}
for index = 1, 13 do overflow[index] = ("1796212345-%d-235255"):format(1200 + index) end
local ordinary = Wire.Encode(outgoing, "H", sender, recipient)
assert(ordinary == Wire.Encode(outgoing, "H", sender, recipient, overflow)
    and ordinary == Wire.Encode(outgoing, "H", sender, recipient, {ids[1], ids[1]})
    and ordinary == Wire.Encode(outgoing, "H", sender, recipient, {ids[1], "1796212345-1225-235255"})
    and ordinary == Wire.Encode(outgoing, "H", sender, recipient, {"1796212345-42"})
    and not Wire.MatchReceipt(assert(Wire.Decode(ordinary)), ids)
    and not Wire.MaybeSubject("Ordinary parcel"))
local longOutgoing = "1796212345-947483647-235255"
local distant = {"1796212345-947483600-235255", "1796212345-947483620-235255"}
local longReceipt = assert(Wire.Encode(longOutgoing, "H", sender, recipient, distant))
assert(#longReceipt <= 60 and not Wire.Decode(longReceipt).receipt, "an overlong receipt falls back to ordinary H")

print("Mail Storage wire subjects and subject-only completion receipts passed")
