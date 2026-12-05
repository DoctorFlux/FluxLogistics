local addon = {target = "retail", enchantingTarget = "retail"}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", addon)

local known, carried, rank, level = true, 1, 150, 50
local expansion, class, quality = 7, 4, 2
local profession, parent = 2486, 333
local targetLink = "|Hitem:154692|h[Tidespray Linen Bracers]|h"
local location, lines, callback = {bag = 0, slot = 1}, {}
local skippedLocation, currentGUID = false, "Item-1-example"

Enum = {
    BagIndex = {Backpack = 0, ReagentBag = 5},
    ProfessionsSpecPerkState = {Earned = 3}, TooltipDataType = {Item = 0},
}
addon.CraftOutput = {KnowsSpell = function(spellID)
    assert(spellID == 13262)
    return known
end}
function UnitLevel(unit)
    assert(unit == "player")
    return level
end
C_TradeSkillUI = {GetProfessionInfoBySkillLineID = function(id)
    assert(id == 2486)
    return {professionID = profession, parentProfessionID = parent, skillLevel = rank}
end}
function location:IsBagAndSlot() return not skippedLocation end
function location:GetBagAndSlot() return self.bag, self.slot end
C_Item = {
    GetItemCount = function(id, bank, uses, reagentBank, accountBank)
        assert(id == 164766 and bank == false and uses == false and reagentBank == false and accountBank == false)
        return carried
    end,
    GetItemInfo = function(link)
        assert(link == targetLink)
        return "Target", link, quality, 52, 45, "Armor", "Cloth", 1, "INVTYPE_WRIST", 0, 0, class, 1, 2, expansion
    end,
    GetItemLocation = function(guid) if guid == "Item-1-example" then return location end end,
    GetItemGUID = function(at)
        assert(at == location)
        return currentGUID
    end,
}
C_Container = {GetContainerItemInfo = function(bag, slot)
    assert(bag == 0 and slot == 1)
    return {hyperlink = targetLink, itemID = 154692}
end}
GameTooltip = {
    IsForbidden = function() return false end,
    AddLine = function(_, line) lines[#lines + 1] = line end,
}
TooltipDataProcessor = {AddTooltipPostCall = function(kind, func)
    assert(kind == Enum.TooltipDataType.Item)
    callback = func
end}

local load = assert(loadfile("FluxCraft/CraftOutputDisenchant.lua"))
load("FluxLogistics", addon)
local read = assert(addon.CraftOutputDisenchant)
local profile = assert(read.ReadBagTarget(0, 1))
assert(profile.itemLink == targetLink and profile.rodCarried and profile.rodRequirementsMet)
assert(not profile.effects and not profile.lootTableID, "Source expansion is not a trusted loot table")
callback(GameTooltip, {guid = "Item-1-example"})
assert(#lines == 1 and lines[1] == addon.L.craftOutputIwenReady)

rank = 149
assert(read.ReadBagTarget(0, 1).rodRequirementsMet == false)
callback(GameTooltip, {guid = "Item-1-example"})
assert(#lines == 2 and lines[2] == addon.L.craftOutputIwenRequirements)
rank, level = 150, 49
assert(read.ReadBagTarget(0, 1).rodRequirementsMet == false)
level, parent = 50, 197
assert(read.ReadBagTarget(0, 1).rodRequirementsMet == nil, "A contradictory skill line cannot prove eligibility")
callback(GameTooltip, {guid = "Item-1-example"})
assert(#lines == 3 and lines[3] == addon.L.craftOutputIwenCarried)
parent = 333

carried = 0
assert(not read.ReadBagTarget(0, 1))
carried, known = 1, false
assert(not read.ReadBagTarget(0, 1))
known, expansion = true, 8
assert(not read.ReadBagTarget(0, 1))
expansion, class = 7, 7
assert(not read.ReadBagTarget(0, 1))
class, quality = 4, 1
assert(not read.ReadBagTarget(0, 1))
quality = 2
assert(not read.ReadBagTarget(6, 1) and not read.ReadBagTarget(-1, 1))

callback({}, {guid = "Item-1-example"})
callback(GameTooltip, {guid = "Item-1-stale"})
callback(GameTooltip, {})
location.bag = 7
callback(GameTooltip, {guid = "Item-1-example"})
location.bag, currentGUID = 0, "Item-1-moved"
callback(GameTooltip, {guid = "Item-1-example"})
currentGUID, skippedLocation = "Item-1-example", true
callback(GameTooltip, {guid = "Item-1-example"})
skippedLocation = false
issecretvalue = function(value) return value == currentGUID end
callback(GameTooltip, {guid = "Item-1-example"})
issecretvalue = nil
assert(#lines == 3, "Only the current local carried slot can qualify the item tooltip")

local earned = {[8965] = true, [8969] = true, [8973] = true, [12159] = true, [15674] = true, [15660] = true}
C_ProfSpecs = {
    GetConfigIDForSkillLine = function(skill) return skill + 100 end,
    GetStateForPerk = function(perk, config)
        assert(config == (perk < 9000 and 2925 or perk < 13000 and 2974 or 3009))
        return earned[perk] and Enum.ProfessionsSpecPerkState.Earned or 0
    end,
}
local function action(loot)
    local result = assert(read.ReadAction(13262, loot))
    assert(result.lootTableID == loot and result.chance == nil and result.minimum == nil and result.maximum == nil)
    for _, effect in ipairs(result.effects) do assert(effect.guaranteed == false) end
    return result
end
local armor, weapon = action(314), action(312)
assert(armor.skillLineID == 2825 and weapon.skillLineID == 2825)
assert(armor.effects[2].perkID == 8969 and weapon.effects[2].perkID == 8973)
assert(action(321).effects[1].kind == "extra-gleaming-shards")
assert(action(326).effects[1].kind == "extra-eversinging-dust")
assert(action(331).effects[1].perkID == 15660)
assert(not read.ReadAction(13262, 327), "A learned dust bonus cannot be applied to a rare loot table")
assert(not read.ReadAction(13262, 154692), "An item ID is not a resolved loot table")
assert(not read.ReadAction(13262, 180), "A resolved BFA table does not prove a rod proc")
assert(not read.ReadAction(12345, 326), "Other actions cannot inherit Disenchant effects")
known = false
assert(not read.ReadAction(13262, 326))
local era = {enchantingTarget = "era"}
local retailCallback = callback
load("FluxLogistics", era)
assert(callback == retailCallback and era.CraftOutputDisenchant == nil)

do
    local legacyDisenchant, bountifulBags = true, true
    local classic = {enchantingTarget = "classic", L = addon.L, CraftOutput = {KnowsSpell = function(id)
        if id == 13262 then return legacyDisenchant end
        if id == 83966 then return bountifulBags end
        error("Unexpected Classic spell")
    end}}
    local bagIndexes = Enum.BagIndex
    Enum.BagIndex = {Backpack = 0, Bag_4 = 4, ReagentBag = 5}
    local version, build = "5.5.4", "71089"
    local bagCallback, displayed = nil, targetLink
    GetBuildInfo = function() return version, build end
    GameTooltip.SetBagItem = function() end
    GameTooltip.GetItem = function() return "Target", displayed end
    hooksecurefunc = function(frame, method, handler)
        assert(frame == GameTooltip and method == "SetBagItem")
        bagCallback = handler
    end
    load("FluxLogistics", classic)
    local source = assert(classic.CraftOutputDisenchant)
    assert(callback == retailCallback and bagCallback)
    for _, pin in ipairs({{"4.4.2", 60895}, {"5.5.4", 70631}, {"5.5.4", 71060}, {"5.5.4", "71089"}}) do
        version, build = pin[1], pin[2]
        local effect = assert(source.ReadAction(13262)).effects[1]
        assert(effect.kind == "bountiful-bags" and effect.passiveSpellID == 83966 and effect.guaranteed == false
            and not effect.chance and not effect.minimum and not effect.maximum)
    end
    local initialLines = #lines
    bagCallback(GameTooltip, 0, 1)
    assert(#lines == initialLines + 1 and lines[#lines] == addon.L.craftOutputBountifulBags)
    displayed = "another item"
    bagCallback(GameTooltip, 0, 1)
    bagCallback(GameTooltip, 5, 1)
    assert(#lines == initialLines + 1 and not source.ReadBagTarget(5, 1), "Slot 5 in Classic is not carried")
    displayed, bountifulBags = targetLink, false
    bagCallback(GameTooltip, 0, 1)
    assert(#lines == initialLines + 1 and not source.ReadAction(13262))
    legacyDisenchant, bountifulBags = false, true
    assert(not source.ReadAction(13262))
    legacyDisenchant = true
    assert(not source.ReadAction(13262 + 1) and not source.ReadShatter(391302, 200113))
    build = "71090"
    assert(not source.ReadAction(13262), "Unaudited builds do not inherit the passive forecast")
    GetBuildInfo, hooksecurefunc, GameTooltip.SetBagItem, GameTooltip.GetItem = nil, nil, nil, nil
    Enum.BagIndex = bagIndexes
end

do
    local forever = {enchantingTarget = "forever", L = addon.L, CraftOutput = addon.CraftOutput}
    local bagIndexes = Enum.BagIndex
    Enum.BagIndex = {Backpack = 0, Bag_4 = 4}
    known, expansion, class, quality, carried = true, 0, 4, 2, 0
    local aura
    C_UnitAuras = {GetPlayerAuraBySpellID = function(id)
        assert(id == 1283701)
        return aura
    end}
    load("FluxLogistics", forever)
    local source = assert(forever.CraftOutputDisenchant)
    local initialLines = #lines
    callback(GameTooltip, {guid = "Item-1-example"})
    assert(#lines == initialLines and not source.ReadBagTarget(0, 1))

    aura = {spellId = 1283701}
    local action = assert(source.ReadAction(13262))
    local effect = action.effects[1]
    assert(effect.auraSpellID == 1283701 and effect.requiresNearbyArcaneSalvager and effect.guaranteed == false
        and not action.lootTableID and not effect.chance and not effect.minimum and not effect.maximum)
    local bag = assert(source.ReadBagTarget(0, 1))
    assert(bag.itemLink == targetLink and bag.effects[1].kind == effect.kind and not bag.rodCarried)
    callback(GameTooltip, {guid = "Item-1-example"})
    assert(#lines == initialLines + 1 and lines[#lines] == addon.L.craftOutputArcaneSalvager)
    assert(not source.ReadAction(1307223) and not source.ReadShatter(391302, 200113)
        and not source.ReadBagTarget(-1, 1) and not source.ReadBagTarget(5, 1))

    quality = 1
    assert(not source.ReadBagTarget(0, 1))
    quality, class = 2, 7
    assert(not source.ReadBagTarget(0, 1))
    class, known = 4, false
    assert(not source.ReadAction(13262) and not source.ReadBagTarget(0, 1))
    known, aura.spellId = true, 1307223
    assert(not source.ReadAction(13262), "The item use spell cannot stand in for the player's aura")
    aura.spellId = 1283701
    issecretvalue = function(value) return value == aura or value == aura.spellId end
    assert(not source.ReadAction(13262))
    issecretvalue = nil
    aura = nil
    callback(GameTooltip, {guid = "Item-1-example"})
    assert(#lines == initialLines + 1, "The removed aura no longer appears")
    C_UnitAuras, Enum.BagIndex = nil, bagIndexes
end

assert(loadfile("FluxCraft/CraftOutputSalvage.lua"))("FluxLogistics", addon)
local selected = {learned = true, isSalvageRecipe = true, isRecraft = false}
local foreign = false
addon.Catalog = {IsForeignSession = function() return foreign end}
C_TradeSkillUI.GetRecipeInfo = function(id) if id == selected.recipeID then return selected end end
C_ProfSpecs = nil
local selectedOutput = addon.CraftOutputSalvage.Read
local cases = {
    {391302, 200113, nil, {194124}},
    {391302, 194124, nil, {194123}},
    {470726, 219949, 1, {219946}},
    {470726, 219950, 2, {219946, 219947}},
    {470726, 219951, 3, {219946, 219947, 219948}},
    {1280394, 243602, 1, {243599}},
    {1280394, 243603, 2, {243599, 243600}},
    {1280401, 243605, 1, {243602}},
    {1280401, 243606, 2, {243602, 243603}},
}
for _, example in ipairs(cases) do
    local recipeID, inputID, gradeCap, outputItems = example[1], example[2], example[3], example[4]
    selected.recipeID = recipeID
    local info = assert(selectedOutput(recipeID, inputID))
    local conversion = assert(info.conversion)
    assert(info.recipeID == recipeID and info.inputItemID == inputID)
    assert(conversion.inputQuantity == 1 and conversion.minimum == 3 and conversion.qualityCap == gradeCap
        and table.concat(conversion.outputItemIDs, ",") == table.concat(outputItems, ",")
        and not conversion.maximum and not conversion.chance)
    conversion.outputItemIDs[1] = 100
    assert(selectedOutput(recipeID, inputID).conversion.outputItemIDs[1] == outputItems[1])
end
assert(not selectedOutput(1280394, 243602), "another selected recipe cannot inherit the conversion")
assert(not selectedOutput(1280401, 243603) and not selectedOutput(1280401, 267401))
foreign = true
assert(not selectedOutput(1280401, 243605))
foreign, selected.learned = false, false
assert(not selectedOutput(1280401, 243605))
selected.learned, selected.isSalvageRecipe = true, false
assert(not selectedOutput(1280401, 243605))
selected.isSalvageRecipe = true
issecretvalue = function(value) return value == 243605 end
assert(not selectedOutput(1280401, 243605))
issecretvalue = nil

print("Disenchant and selected Shatter output tests passed")
