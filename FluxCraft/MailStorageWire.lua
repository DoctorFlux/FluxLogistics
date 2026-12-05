local _, FC = ...
if FC.disabled then return end

local Wire = {}
FC.MailStorageWire = Wire

local SUBJECT_PREFIX = "Flux Storage 2"
local RECEIPT_PREFIX = "FS3H "
local SUBJECT_BYTES = 60
local STAMP_BYTES = 8
local ID_BYTES = SUBJECT_BYTES - #SUBJECT_PREFIX - 3 - 2 * STAMP_BYTES
local RECEIPT_LIMIT = 12
local RECEIPT_WINDOW = 24
local INTEGER_MAX = 4294967295
local BASE36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local kinds = {S = true, R = true, H = true}

local function validID(id)
    return type(id) == "string" and #id <= ID_BYTES
        and id:match("^[0-9][0-9%-]+[0-9]$") and id:find("-", 1, true) and not id:find("--", 1, true)
end

local function checksum(text, foldCase)
    local value = 5381
    for index = 1, #text do
        local byte = text:byte(index)
        if byte < 32 or byte == 127 then return end
        if foldCase and byte >= 65 and byte <= 90 then byte = byte + 32 end
        value = (value * 65599 + byte) % (INTEGER_MAX + 1)
    end
    return value
end

local function stamp(address)
    if type(address) ~= "string" or #address > 128 then return end
    address = address:match("^ *(.-) *$")
    if address == "" then return end
    -- Route checksums complement the independent account ownership check.
    local value = checksum(address, true)
    if not value then return end
    return ("%04x%04x"):format(math.floor(value / 65536), value % 65536)
end

local function base36(value)
    local encoded = ""
    repeat
        local digit = value % 36 + 1
        encoded = BASE36:sub(digit, digit) .. encoded
        value = math.floor(value / 36)
    until value == 0
    return encoded
end

local function readBase36(text, maximum)
    if #text > 7 or #text > 1 and text:sub(1, 1) == "0" then return end
    local value = 0
    for index = 1, #text do
        local digit = BASE36:find(text:sub(index, index), 1, true)
        if not digit then return end
        value = value * 36 + digit - 1
    end
    if value <= maximum then return value end
end

local function originSerial(id)
    if not validID(id) then return end
    local token = id:match("^[0-9]+%-([0-9]+)%-[0-9]+$")
    local serial = token and tonumber(token)
    if serial and serial >= 1 and serial <= INTEGER_MAX then return serial end
end

local function setHash(id, sender, recipient, origins)
    return checksum(id .. "/" .. sender .. recipient .. "/" .. table.concat(origins, ","))
end

local function receiptSubject(id, sender, recipient, originIDs)
    if type(originIDs) ~= "table" or #originIDs == 0 or #originIDs > RECEIPT_LIMIT then return end
    local bySerial, serials = {}, {}
    for index = 1, #originIDs do
        local origin = originIDs[index]
        local serial = originSerial(origin)
        if not serial or bySerial[serial] then return end
        bySerial[serial], serials[index] = origin, serial
    end
    table.sort(serials)
    local start, mask, origins = serials[1], 0, {}
    if serials[#serials] - start >= RECEIPT_WINDOW then return end
    for index, serial in ipairs(serials) do
        mask = mask + 2 ^ (serial - start)
        origins[index] = bySerial[serial]
    end
    local receipt = base36(start) .. "." .. base36(mask) .. "." .. base36(setHash(id, sender, recipient, origins))
    local subject = RECEIPT_PREFIX .. id .. " " .. sender .. recipient .. " " .. receipt
    if #subject <= SUBJECT_BYTES then return subject end
end

function Wire.Encode(id, kind, senderAddress, recipientAddress, originIDs)
    if not validID(id) or not kinds[kind] then return end
    local sender, recipient = stamp(senderAddress), stamp(recipientAddress)
    if not sender or not recipient then return end
    if kind == "H" then
        local subject = receiptSubject(id, sender, recipient, originIDs)
        if subject then return subject end
    end
    return SUBJECT_PREFIX .. kind .. " " .. id .. " " .. sender .. recipient
end

function Wire.MaybeSubject(subject)
    return type(subject) == "string" and #subject <= 256
        and (subject:find(SUBJECT_PREFIX, 1, true) ~= nil or subject:find(RECEIPT_PREFIX, 1, true) ~= nil)
end

local function decodeReceipt(receipt)
    local start, mask, hash = receipt:match("^([0-9a-z]+)%.([0-9a-z]+)%.([0-9a-z]+)$")
    if not start then return end
    start = readBase36(start, INTEGER_MAX)
    mask = readBase36(mask, 2 ^ RECEIPT_WINDOW - 1)
    hash = readBase36(hash, INTEGER_MAX)
    if not start or start < 1 or not mask or mask % 2 ~= 1 or not hash then return end
    local serial, serials = start, {}
    while mask > 0 do
        if mask % 2 == 1 then
            if #serials == RECEIPT_LIMIT or serial > INTEGER_MAX then return end
            serials[#serials + 1] = serial
        end
        serial, mask = serial + 1, math.floor(mask / 2)
    end
    return {serials = serials, hash = hash}
end

function Wire.Decode(subject, wasReturned)
    if not Wire.MaybeSubject(subject) then return end
    local decoration, id, stamps, receipt = subject:match(
        "^(.-)" .. RECEIPT_PREFIX .. "([0-9%-]+) ([0-9a-f]+) ([0-9a-z%.]+)$")
    local kind = "H"
    if not id then
        decoration, kind, id, stamps = subject:match(
            "^(.-)" .. SUBJECT_PREFIX .. "([SRH]) ([0-9%-]+) ([0-9a-f]+)$")
    end
    if not id or decoration ~= "" and wasReturned ~= true or #subject - #decoration > SUBJECT_BYTES
        or not validID(id) or #stamps ~= 2 * STAMP_BYTES then return end
    if receipt then
        receipt = decodeReceipt(receipt)
        if not receipt then return end
    end
    return {id = id, kind = kind, sender = stamps:sub(1, STAMP_BYTES),
        recipient = stamps:sub(STAMP_BYTES + 1), receipt = receipt}
end

function Wire.Matches(row, senderAddress, recipientAddress)
    if type(row) ~= "table" then return false end
    local sender, recipient = stamp(senderAddress), stamp(recipientAddress)
    return sender ~= nil and recipient ~= nil and sender == row.sender and recipient == row.recipient
end

function Wire.MatchReceipt(wire, candidateOriginIDs)
    local receipt = type(wire) == "table" and wire.receipt
    if not receipt or type(candidateOriginIDs) ~= "table" then return end
    local wanted, matched, origins = {}, {}, {}
    for _, serial in ipairs(receipt.serials) do wanted[serial] = true end
    for _, id in ipairs(candidateOriginIDs) do
        local serial = originSerial(id)
        if serial and wanted[serial] then
            if matched[serial] and matched[serial] ~= id then return end
            matched[serial] = id
        end
    end
    for index, serial in ipairs(receipt.serials) do
        if not matched[serial] then return end
        origins[index] = matched[serial]
    end
    if setHash(wire.id, wire.sender, wire.recipient, origins) == receipt.hash then return origins end
end

return Wire
