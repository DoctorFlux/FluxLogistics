local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local read = FC.CraftOutputLegacy.Read
local version, build
GetBuildInfo = function() return version, build end

local function quantity(major, spell, item, skill, unlinked)
    local recipe = {id = spell, professionId = skill, outputItemID = item, yield = 1, legacy = unlinked}
    local result = read(recipe, spell, item, major)
    return result and result.minimum
end

local function check(major, spell, item, skill, count)
    assert(quantity(major, spell, item, skill) == count, "Exact stock formula for " .. spell)
    if FC.target ~= "retail" then
        assert(quantity(major, spell, item, skill, true) == count, "Unique unlinked stock formula for " .. spell)
    end
end

for _, client in ipairs({
    {"era", "1.14.3", 43154, 1}, {"era", "1.15.9", "70576", 1}, {"anniversary", "2.5.6", 70577, 2},
    {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3}, {"classic", "4.4.2", 60895, 4},
    {"classic", "5.5.4", 70631, 5}, {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
    {"retail", "12.1.5", 70961, 12}, {"retail", "12.1.7", 71138, 12}, {"forever", "1.60.1", 71139, 1},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    local retail = target == "retail"
    local cooking = retail and 2548 or 185
    local engineering = retail and 2506 or 202
    check(major, 2543, 733, cooking, major == 3 and 5 or major > 3 and 2 or nil)
    check(major, 3919, 4358, engineering, major <= 3 and 2 or nil)
    check(major, 3923, 4360, engineering, major <= 3 and 2 or nil)
    check(major, 3973, 4404, engineering, major <= 3 and 5 or nil)
    check(major, 23096, 18645, engineering, major >= 3 and 2 or nil)
    check(major, 26443, 21570, engineering, major >= 3 and 2 or nil)
    check(major, 39895, 7191, engineering, major >= 3 and 5 or nil)
    check(major, 30551, 33092, retail and 2505 or 202, major >= 2 and 20 or nil)
    check(major, 30552, 33093, retail and 2505 or 202, major >= 2 and 20 or nil)
    check(major, 30568, 23841, retail and 2505 or 202, major >= 2 and 3 or nil)
    check(major, 56476, 37567, retail and 2504 or 202, major >= 3 and 8 or nil)
    check(major, 56477, 42546, retail and 2504 or 202, major >= 3 and 8 or nil)
    check(major, 84430, 68049, retail and 2503 or 202, major >= 4 and 2 or nil)

    local forever = target == "forever"
    local mining = retail and 2572 or forever and 2946 or 186
    local blacksmithing = retail and 2477 or forever and 2938 or 164
    check(major, 2659, 2841, mining, 2)
    check(major, 35750, 22573, retail and 2571 or 186, major >= 2 and 10 or nil)
    check(major, 35751, 22574, retail and 2571 or 186, major >= 2 and 10 or nil)
    for _, ids in ipairs({{8768, 7071}, {19666, 15869}, {19667, 15870}, {19668, 15871}, {19669, 15872}}) do
        check(major, ids[1], ids[2], blacksmithing, 2)
    end
    check(major, 59405, 43854, retail and 2475 or 164, major >= 3 and 10 or nil)
    check(major, 59406, 43853, retail and 2475 or 164, major >= 3 and 20 or nil)
    check(major, 76438, 55053, retail and 2474 or 164, major >= 4 and 2 or nil)
    check(major, 146613, 102351, retail and 2528 or 165, major >= 5 and 20 or nil)

    local firstAid = retail and 2485 or forever and 2942 or 129
    check(major, 7934, 6452, firstAid, 3)
    check(major, 7935, 6453, firstAid, 3)
    assert(quantity(major, 23787, 19440, firstAid) == (forever and 3 or nil), "Powerful Anti-Venom only triples in Forever")
    for _, ids in ipairs({{1259341, 255715}, {1259342, 255716}, {1259343, 255717}, {1259344, 255718}, {1259345, 255719}}) do
        check(major, ids[1], ids[2], firstAid, forever and 3 or nil)
    end
    assert(not quantity(major, 30021, 23684, firstAid), "The dormant Crystal Infused Bandage remains native")
end

FC.target, FC.enchantingTarget, version, build = "classic", "classic", "3.4.5", 63697
local resolve = FC.CraftOutput.Resolve
local stew = {legacy = true, legacySpellID = 2543, professionId = 185, outputItemID = 733, yield = 1}
local profile = resolve(stew)
assert(profile.outputMin == 5 and profile.outputMax == 5 and profile.possibleOutputMax == 5)
stew.yield = 5
assert(resolve(stew).outputMin == 5, "The native count is not added twice")
assert(resolve(stew, {foreign = true}).outputMin == 5, "Linked recipes use the native quantity")
stew.yield = 1
assert(resolve(stew, {foreign = true}).outputMin == 1, "Local correction is not imposed on foreign rows")
stew.legacySpellID = 79450
assert(resolve(stew).outputMin == 1, "A different explicit spell cannot fall back to the product ID")
assert(not quantity(3, 39895, 7191, 185), "A different profession cannot inherit the recipe count")
build = 63698
assert(not quantity(3, 39895, 7191, 202), "Unaudited builds retain the native quantity")

build = 63697
local key = {legacy = true, legacySpellID = 59406, professionId = 164, outputItemID = 43853, yield = 1}
profile = resolve(key)
assert(profile.outputMin == 20 and profile.possibleOutputMax == 20, "Titanium Skeleton Key creates a stack of twenty")
key.yield = 20
assert(resolve(key).outputMin == 20, "A complete native stack is used directly")
assert(not quantity(3, 35751, 22573, 186), "Fire Sunder cannot use Earth Shatter's output")
assert(not quantity(3, 35750, 22573, 171), "A different profession cannot inherit the shatter")

FC.target, FC.enchantingTarget, version, build = "retail", "retail", "12.1.7", 71138
IsPlayerSpell = function(id) return id == 28675 end
local remedy = {id = 7934, professionId = 171, professionSkillLineID = 2485, outputItemID = 6452, yield = 1}
profile = resolve(remedy)
assert(profile.outputMin == 3 and profile.possibleOutputMax == 3 and not profile.masterySpellID,
    "Retail's relocated formula stays a non-potion consumable")
assert(not quantity(12, 7934, 6452, 129) and not quantity(12, 7934, 6452, 2482),
    "Neither old First Aid nor unrelated Alchemy tiers qualify on Retail")
remedy.professionId = 129
assert(resolve(remedy).outputMin == 1, "Conflicting parent and child cannot qualify")
assert(not quantity(12, 2659, 2841, 2571), "The Outland Mining book has no Smelt Bronze recipe")
assert(not quantity(12, 2657, 2840, 2572), "Fractional variance is left to the native recipe")

FC.target, FC.enchantingTarget, version, build = "forever", "forever", "1.60.1", 69876
assert(quantity(1, 1259345, 255719, 2942) == 3)
build = 69875
assert(not quantity(1, 1259345, 255719, 2942), "Unaudited Forever builds retain the native count")

build = 71139
local study = {recipeID = 1302508, professionId = 3012, outputItemID = 277651, outputKind = "item", learned = true}
local minimum, maximum = FC.CraftOutput.ReadVerifiedStockYield(study)
assert(minimum == 1 and maximum == 1, "Study creates one Bundle of Scrolls when its native counts are unavailable")
local bundle = assert(resolve(study))
assert(bundle.outputMin == 1 and bundle.possibleOutputMax == 1)
assert(not resolve(study, {foreign = true}))
study.recipeID = 1302696
assert(not FC.CraftOutput.ReadVerifiedStockYield(study), "The spell that teaches Study does not create its result")
study.recipeID, study.professionId = 1302508, 185
assert(not FC.CraftOutput.ReadVerifiedStockYield(study))
study.professionId, study.outputItemID = 3012, 17056
assert(not FC.CraftOutput.ReadVerifiedStockYield(study), "The reagent is not the craft result")
study.outputItemID, build = 277651, 71138
assert(not FC.CraftOutput.ReadVerifiedStockYield(study), "The fallback is limited to the exact Forever pin")

build = 71139
local bandage = {recipeID = 30021, professionId = 129, professionSkillLineID = 2942, outputItemID = 23684,
    outputKind = "item", learned = true}
local bandageInfo = {recipeID = 30021, learned = false}
local ready, loading, localMode = true, false, true
C_TradeSkillUI = {
    GetRecipeInfo = function(id) assert(id == 30021); return bandageInfo end,
    IsTradeSkillReady = function() return ready end,
    IsDataSourceChanging = function() return loading end,
}
Professions = {InLocalCraftingMode = function() return localMode end}
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage), "Saved learning cannot qualify a native unlearned row")
bandageInfo.learned = true
minimum, maximum = FC.CraftOutput.ReadVerifiedStockYield(bandage)
assert(minimum == 4 and maximum == 4 and assert(resolve(bandage)).outputMin == 4)
bandageInfo.recipeID = 30022
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage), "A different live recipe cannot qualify")
bandageInfo.recipeID, localMode = 30021, false
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage))
localMode, loading = true, true
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage))
loading, ready = false, false
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage))
ready, bandage.professionId = true, 171
assert(not FC.CraftOutput.ReadVerifiedStockYield(bandage), "First Aid provenance is required")

for _, ids in ipairs({{1249637, 249726, 249426}, {1306126, 251291, 248815}}) do
    local spellID, bar, ore = ids[1], ids[2], ids[3]
    local smelt = {recipeID = spellID, professionId = 186, professionSkillLineID = 2946,
        outputItemID = bar, outputKind = "item", learned = true}
    local liveInfo = {recipeID = spellID, learned = false}
    C_TradeSkillUI.GetRecipeInfo = function(id) assert(id == spellID); return liveInfo end
    assert(not FC.CraftOutput.ReadVerifiedStockYield(smelt), "A saved Mining row needs live learned evidence")
    liveInfo.learned = true
    minimum, maximum = FC.CraftOutput.ReadVerifiedStockYield(smelt)
    assert(minimum == 1 and maximum == 1)
    local smeltProfile = assert(resolve(smelt))
    assert(smeltProfile.outputMin == 1 and smeltProfile.possibleOutputMax == 1)
    assert(not resolve(smelt, {foreign = true}))
    smelt.outputItemID = ore
    assert(not FC.CraftOutput.ReadVerifiedStockYield(smelt), "Ore does not qualify as smelt output")
    smelt.outputItemID, smelt.professionId = bar, 171
    assert(not FC.CraftOutput.ReadVerifiedStockYield(smelt), "The parent must match the Mining skill line")
    smelt.professionId, build = 186, 71140
    assert(not FC.CraftOutput.ReadVerifiedStockYield(smelt), "The Mining fallback uses the exact Forever build")
    build = 71139
end

print("Pinned stock Cooking, Engineering, First Aid, and material batch quantities passed")
