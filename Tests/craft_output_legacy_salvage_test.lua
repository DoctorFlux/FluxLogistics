local known = {[31252] = true, [51005] = true}
local version, build = "2.5.6", 70577
GetBuildInfo = function() return version, build end
Enum = {BagIndex = {Backpack = 0, Bag_4 = 4, ReagentBag = 5}}

local oreLink, herbLink = "|Hitem:2770|h[Copper Ore]|h", "|Hitem:72234|h[Green Tea Leaf]|h"
local bags = {
    [1] = {itemID = 2770, hyperlink = oreLink},
    [2] = {itemID = 72234, hyperlink = herbLink},
    [3] = {itemID = 2770, hyperlink = herbLink},
}
C_Container = {GetContainerItemInfo = function(bag, slot)
    assert(bag >= 0 and bag <= 4, "A Classic bank slot must not be read as carried")
    return bags[slot]
end}
local titaniumPowderName
C_Item = {GetItemNameByID = function(id)
    if id == 46849 then return titaniumPowderName end
end}
local hover, link, lines, colors, forbidden = nil, oreLink, {}, {}, false
GameTooltip = {
    SetBagItem = function() end,
    IsForbidden = function() return forbidden end,
    GetItem = function() return "Selected material", link end,
    AddLine = function(_, text, red, green, blue)
        lines[#lines + 1] = text
        colors[#colors + 1] = {red, green, blue}
    end,
}
hooksecurefunc = function(frame, method, handler)
    assert(frame == GameTooltip and method == "SetBagItem")
    hover = handler
end

local function loadFor(target)
    local fc = {target = target}
    for _, name in ipairs({"Locale", "CraftOutput", "CraftOutputLegacySalvage"}) do
        assert(loadfile("FluxCraft/" .. name .. ".lua"))("FluxLogistics", fc)
    end
    fc.CraftOutput.KnowsSpell = function(id) return known[id] end
    return fc.CraftOutputLegacySalvage, fc.L
end

local tbc, L = loadFor("anniversary")
for _, itemID in ipairs({2770, 2771, 2772, 3858, 10620, 23424, 23425}) do
    local profile = assert(tbc.ReadAction(31252, itemID))
    assert(profile.spellID == 31252 and profile.inputItemID == itemID and profile.inputQuantity == 5
        and profile.outputFamily == "gems" and not profile.minimum and not profile.maximum and not profile.chance)
end
assert(not tbc.ReadAction(51005, 765) and not tbc.ReadAction(31252, 36910)
    and not tbc.ReadAction(31252, 24115) and not tbc.ReadAction(31252, 24190))
hover(GameTooltip, 0, 1)
assert(#lines == 1 and lines[1] == L.craftOutputClassicProspecting:format(5))
hover(GameTooltip, 5, 1)
hover(GameTooltip, 0, 3)
assert(#lines == 1 and not tbc.ReadBagTarget(0, 3))

version, build = "5.5.4", "71089"
local mists = assert(loadFor("classic"))
for _, pin in ipairs({70631, 71060, "71089"}) do
    build = pin
    assert(mists.ReadAction(31252, 36910) and not mists.ReadAction(31252, 36910).sideOutputItemIDs
        and mists.ReadAction(31252, 72092))
    local profile = assert(mists.ReadAction(51005, 72234))
    assert(profile.inputItemID == 72234 and profile.inputQuantity == 5 and profile.outputFamily == "pigments"
        and not profile.minimum and not profile.maximum and not profile.chance)
end
assert(not mists.ReadAction(51005, 72238) and not mists.ReadAction(31252, 2775)
    and not mists.ReadAction(31252, 72234) and not mists.ReadAction(51005, 2770))
link = herbLink
hover(GameTooltip, 4, 2)
assert(#lines == 2 and lines[2] == L.craftOutputClassicMilling:format(5))
forbidden = true
hover(GameTooltip, 4, 2)
forbidden, link = false, oreLink
hover(GameTooltip, 4, 2)
known[51005] = false
assert(not mists.ReadAction(51005, 72234) and #lines == 2)
build = "71090"
assert(not mists.ReadAction(31252, 2770))

local titaniumLink = "|Hitem:36910|h[Titanium Ore]|h"
local goldcloverLink = "|Hitem:36901|h[Goldclover]|h"
bags[4] = {itemID = 36910, hyperlink = titaniumLink}
bags[5] = {itemID = 36901, hyperlink = goldcloverLink}
known[51005] = true
for _, pin in ipairs({{"3.4.3", 54261}, {"3.4.5", "63697"}}) do
    version, build = pin[1], pin[2]
    titaniumPowderName = version == "3.4.5" and "Titanpulver" or nil
    for _, itemID in ipairs({2770, 2771, 2772, 3858, 10620, 23424, 23425, 36909, 36910, 36912}) do
        local profile = assert(mists.ReadAction(31252, itemID))
        assert(profile.inputItemID == itemID and profile.inputQuantity == 5 and profile.outputFamily == "gems"
            and not profile.minimum and not profile.maximum and not profile.chance)
        if itemID == 36910 then
            assert(#profile.sideOutputItemIDs == 1 and profile.sideOutputItemIDs[1] == 46849
                and not profile.extraMin and not profile.extraMax, "Only Titanium Powder is verified without quantities")
        else
            assert(not profile.sideOutputItemIDs, "Other ores cannot borrow the Titanium result")
        end
    end
    for _, itemID in ipairs({765, 785, 13467, 22785, 22793, 36901, 36903, 36904, 36905, 36906, 36907, 37921, 39969, 39970}) do
        local profile = assert(mists.ReadAction(51005, itemID))
        assert(profile.inputItemID == itemID and profile.inputQuantity == 5 and profile.outputFamily == "pigments"
            and not profile.minimum and not profile.maximum and not profile.chance and not profile.sideOutputItemIDs)
    end
    assert(not tbc.ReadAction(31252, 36910) and not mists.ReadAction(51005, 36910))
    for _, itemID in ipairs({24115, 24190, 24243, 36911, 52183, 72092}) do
        assert(not mists.ReadAction(31252, itemID), "Test and later ores and powder outputs are not Wrath inputs")
    end
    for _, itemID in ipairs({36908, 44299, 52983, 72234}) do
        assert(not mists.ReadAction(51005, itemID), "Unverified and later herbs are not Wrath inputs")
    end
    link = titaniumLink
    hover(GameTooltip, 0, 4)
    assert(lines[#lines - 1] == L.craftOutputClassicProspecting:format(5)
        and lines[#lines] == L.craftOutputSideItems:format(titaniumPowderName or "Titanium Powder"))
    link = goldcloverLink
    hover(GameTooltip, 0, 5)
    assert(lines[#lines] == L.craftOutputClassicMilling:format(5))
end
assert(#lines == 8)
known[31252], known[51005], link = false, false, titaniumLink
hover(GameTooltip, 0, 4)
assert(#lines == 8 and not mists.ReadAction(31252, 36910) and not mists.ReadAction(51005, 36901))
known[31252], known[51005], version = true, true, "3.4.1"
assert(not mists.ReadAction(31252, 36910) and not mists.ReadAction(51005, 36901))

local rank, temporary, modifier, duplicate = 319, 0, 5, false
GetSpellInfo = function(id)
    if id == 25229 then return "Juwelierskunst" end
    if id == 45357 then return "Inschriftenkunde" end
end
ITEM_MIN_SKILL = "Benötigt %s (%d)"
GetNumSkillLines = function() return duplicate and 4 or 3 end
GetSkillLineInfo = function(index)
    if index == 1 then return "Berufe", true, true, 0, 0, 0, 0 end
    if index == 3 then return "Inschriftenkunde", false, nil, 324, 0, 0, 450 end
    return "Juwelierskunst", false, nil, rank, temporary, modifier, 450
end
GetTradeSkillLine = function() return "Juwelierskunst", 450, 450 end

version, build = "2.5.6", 70577
local anniversary = assert(loadFor("anniversary"))
local adamantiteLink = "|Hitem:23425|h[Adamantite Ore]|h"
bags[6] = {itemID = 23425, hyperlink = adamantiteLink}
link = adamantiteLink
local function adamantite() return assert(anniversary.ReadBagTarget(0, 6)) end
local profile = adamantite()
assert(profile.requiredSkill == 325 and profile.professionName == "Juwelierskunst" and profile.skillMet == false,
    "The player's own skill stays insufficient even if another profession view would say otherwise")
hover(GameTooltip, 0, 6)
assert(lines[#lines] == "Benötigt Juwelierskunst (325)" and colors[#colors][1] == 1 and colors[#colors][2] == 0.1)
rank = 320
assert(adamantite().skillMet == nil, "A reported modifier alone cannot prove which side of the threshold applies")
hover(GameTooltip, 0, 6)
assert(lines[#lines] == "Benötigt Juwelierskunst (325)"
    and colors[#colors][1] == colors[#colors][2], "An unknown rank status has a neutral requirement")
rank, modifier = 325, 0
assert(adamantite().skillMet == true, "The exact earned skill meets the requirement")
hover(GameTooltip, 0, 6)
assert(lines[#lines] == L.craftOutputClassicProspecting:format(5))
rank, temporary = 323, 2
assert(adamantite().skillMet == nil, "Temporary points crossing the threshold remain uncertain")
rank, temporary, modifier = 330, 0, -6
assert(adamantite().skillMet == nil, "A reported negative modifier crossing the threshold remains uncertain")
rank, temporary, modifier, duplicate = 325, 0, 0, true
assert(adamantite().skillMet == nil, "Duplicate matching player rows are not proof")
duplicate, modifier = false, nil
assert(adamantite().skillMet == nil, "An incomplete bonus payload is not zero")

for _, pin in ipairs({{"3.4.3", 54261}, {"3.4.5", "63697"}}) do
    version, build, rank, modifier = pin[1], pin[2], 449, 0
    assert(mists.ReadAction(31252, 36910).requiredSkill == 450 and mists.ReadAction(31252, 36910).skillMet == false)
    assert(mists.ReadAction(31252, 36912).requiredSkill == 400 and mists.ReadAction(31252, 36912).skillMet == true)
    profile = assert(mists.ReadAction(51005, 36901))
    assert(profile.requiredSkill == 325 and profile.professionName == "Inschriftenkunde" and profile.skillMet == false)
    assert(mists.ReadAction(51005, 785).requiredSkill == 0 and mists.ReadAction(51005, 785).skillMet == true)
end
GetNumSkillLines = nil
assert(mists.ReadAction(51005, 36901).skillMet == nil)
version, build = "5.5.4", 71089
assert(mists.ReadAction(31252, 36910) and not mists.ReadAction(31252, 36910).requiredSkill)

assert(not loadFor("era") and not loadFor("forever") and not loadFor("retail"))
print("Classic Prospecting and Milling input previews passed")
