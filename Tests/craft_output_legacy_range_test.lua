local FC = {target = "classic", enchantingTarget = "classic"}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end

local legacy, output = FC.CraftOutputLegacy, FC.CraftOutput
local version, build = "5.5.4", 71089
GetBuildInfo = function() return version, build end

local function check(profession, spell, item, minimum, maximum, major)
    local recipe = {legacy = true, legacySpellID = spell, professionId = profession, outputItemID = item, yield = 1}
    local linked = assert(legacy.Read(recipe, spell, item, major))
    assert(linked.minimum == minimum and linked.maximumFloor == maximum, "Incorrect range for spell " .. spell)
    recipe.legacySpellID = nil
    local unlinked = assert(legacy.Read(recipe, 1, item, major))
    assert(unlinked.minimum == minimum and unlinked.maximumFloor == maximum, "Incorrect linkless range for " .. item)
end

for _, client in ipairs({
    {"era", "1.14.3", 43154, 1}, {"era", "1.15.9", "70576", 1},
    {"anniversary", "2.5.6", 70577, 2}, {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"classic", "4.4.2", 60895, 4}, {"classic", "5.5.4", 70631, 5},
    {"classic", "5.5.4", 71060, 5}, {"classic", "5.5.4", 71089, 5},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    check(202, 3937, 4370, 2, 4, major)
    check(202, 3941, 4374, 1, 3, major)
    check(202, 3946, 4378, 1, 5, major)
    check(202, 3950, 4380, 2, 4, major)
    check(202, 3962, 4390, 2, 4, major)
    check(202, 8339, 6714, 1, 3, major)
    if major <= 3 then
        check(202, 3931, 4365, 1, 3, major)
    else
        assert(not legacy.Read({professionId = 202}, 3931, 4365, major), "Coarse Dynamite is fixed from Cataclysm")
    end
    if major >= 3 then
        check(171, 53812, 40195, 1, 2, major)
        check(202, 56349, 39681, 1, 3, major)
    end
    if major >= 4 then
        check(171, 80269, 58489, 1, 2, major)
        check(171, 80486, 56850, 1, 2, major)
        check(202, 84403, 60224, 2, 4, major)
        check(202, 94748, 67749, 2, 3, major)
    end
    if major == 5 then check(185, 124231, 81410, 2, 3, major) end
end

local recipe = {legacy = true, legacySpellID = 84403, professionId = 202, outputItemID = 60224, yield = 1}
local profile = output.Resolve(recipe)
assert(profile.outputMin == 2 and profile.outputMax == 4 and profile.possibleOutputMax == 4
    and not profile.bonusPossible, "The native and Flowcraft profile receives the exact stock roll")
profile = output.Resolve(recipe, {foreign = true})
assert(profile.outputMin == 1 and profile.outputMax == 1, "Inspecting another character does not sample a local profile")
recipe.yield, recipe.yieldMax = 2, 4
profile = output.Resolve(recipe)
assert(profile.outputMin == 2 and profile.outputMax == 4, "A complete native range is not applied twice")

recipe.legacySpellID = 7
assert(not legacy.Read(recipe, 7, 60224, 5), "An explicit different recipe must not use the unlinked fallback")
recipe.legacySpellID = 84403
assert(not legacy.Read(recipe, 84403, 67749, 5), "An unrelated output item must not inherit the range")
recipe.professionId, recipe.professionSkillLineID = 185, 202
assert(not legacy.Read(recipe, 84403, 60224, 5), "Conflicting profession identities do not qualify")
recipe.professionId = 4036
FC.Clients = {ProfessionSkillLineID = function(id) if id == 4036 then return 202 end end}
assert(legacy.Read(recipe, 84403, 60224, 5), "An audited legacy opener may identify Engineering")
build = 71088
assert(not legacy.Read(recipe, 84403, 60224, 5), "An unaudited build uses the native count")
version, build = "5.5.4", 71089
FC.target, FC.enchantingTarget = "classic", "classic"
C_Item = {GetItemInfoInstant = function(id)
    if id == 58489 then return id, nil, nil, nil, nil, 0, 1 end
    if id == 56850 then return id, nil, nil, nil, nil, 7, 11 end
end}
local potionMaster = true
IsPlayerSpell = function(id) return id == 28675 and potionMaster end
local potion = {professionId = 171, id = 80269, outputItemID = 58489, yield = 1}
profile = output.Resolve(potion)
assert(profile.outputMin == 1 and profile.outputMax == 2 and profile.bonusPossible
    and not profile.possibleOutputMax, "Potion Master can add to the normal roll with no known combined cap")
potionMaster = false
profile = output.Resolve(potion)
assert(profile.outputMax == 2 and profile.possibleOutputMax == 2 and not profile.bonusPossible)
potionMaster = true
profile = output.Resolve({professionId = 171, id = 80486, outputItemID = 56850, yield = 1})
assert(profile.possibleOutputMax == 2 and not profile.masterySpellID, "Trade material oils do not become potions")

for _, client in ipairs({
    {"era", "1.14.3", 43154, 1}, {"era", "1.15.9", "70576", 1},
    {"anniversary", "2.5.6", 70577, 2}, {"classic", "3.4.3", 54261, 3}, {"classic", "3.4.5", 63697, 3},
    {"forever", "1.60.1", 69876, 1}, {"forever", "1.60.1", 71139, 1},
}) do
    local target, major = client[1], client[4]
    FC.target, FC.enchantingTarget, version, build = target, target, client[2], client[3]
    for _, ids in ipairs({{3920, 8067}, {3930, 8068}, {3947, 8069}, {12596, 10512}, {12621, 10513}, {19800, 15997}}) do
        check(202, ids[1], ids[2], 200, nil, major)
    end
    if major <= 2 then check(202, 12719, 10579, 100, nil, major)
    else assert(not legacy.Read({professionId = 202}, 12719, 10579, major), "No Explosive Arrow craft in Wrath") end
    if major == 1 then check(40, 6510, 5530, 3, nil, major)
    else assert(not legacy.Read({professionId = 40}, 6510, 5530, major), "Blinding Powder is no longer crafted") end
    if major >= 2 then check(202, 30346, 23772, 200, nil, major) end
    if major == 3 then
        for _, ids in ipairs({{56474, 41164}, {56475, 41165}, {72952, 52020}, {72953, 52021}}) do
            check(202, ids[1], ids[2], 1000, nil, major)
        end
    end
    if target == "forever" then
        check(2941, 1293849, 274387, 200, nil, major)
        check(2941, 1293850, 274388, 200, nil, major)
        check(2988, 6510, 5530, 3, nil, major)
    else
        assert(not legacy.Read({professionId = 202}, 1293849, 274387, major), "Forever's arrows are client-specific")
    end
end
assert(not legacy.Read({professionId = 185, professionSkillLineID = 2941}, 1293850, 274388, 1),
    "A conflicting Forever skill cannot claim the ammo effect")
local swiftstrike = {id = 1293850, professionId = 2941, outputItemID = 274388, yield = 1}
profile = output.Resolve(swiftstrike)
assert(profile.outputMax == 200 and profile.outputMin == 200 and profile.possibleOutputMax == 200)
swiftstrike.yield = 200
assert(output.Resolve(swiftstrike).outputMin == 200)
build = 71140
assert(output.Resolve(swiftstrike).outputMin == 200 and not output.Resolve(swiftstrike).source)
FC.target, FC.enchantingTarget, version, build = "anniversary", "anniversary", "2.5.6", 70577
assert(not legacy.Read({professionId = 202}, 30347, 34504, 2), "Crafting one ammo machine yields a machine")
assert(not legacy.Read({professionId = 202}, 30347, 23772, 2), "The machine is not a direct ammunition recipe")
FC.target, FC.enchantingTarget, version, build = "classic", "classic", "4.4.2", 60895
assert(not legacy.Read({professionId = 202}, 19800, 15997, 4), "Retired ammunition does not qualify")

local function nativeRange(spell, item, skill, minimum, maximum)
    local recipe = {recipeID = spell, professionSkillLineID = skill, outputItemID = item, outputKind = "item"}
    local first, last = output.ReadVerifiedStockYield(recipe)
    assert(first == minimum and last == maximum, "Exact missing-native range for " .. spell)
    local result = assert(output.Resolve(recipe))
    assert(result.outputMin == minimum and result.outputMax == maximum)
    assert(not output.Resolve(recipe, {foreign = true}), "A linked recipe cannot use the local missing-output fallback")
    return recipe, result
end

for _, client in ipairs({
    {"forever", "1.60.1", 69876, 2941}, {"forever", "1.60.1", 71139, 2941},
    {"retail", "12.1.5", 70961, 2506}, {"retail", "12.1.7", 71138, 2506},
}) do
    FC.target, FC.enchantingTarget, version, build = client[1], client[1], client[2], client[3]
    local skill = client[4]
    nativeRange(3937, 4370, skill, 2, 4)
    nativeRange(3941, 4374, skill, 1, 3)
    nativeRange(3946, 4378, skill, 1, 5)
    nativeRange(3950, 4380, skill, 2, 4)
    nativeRange(3962, 4390, skill, 2, 4)
    nativeRange(8339, 6714, skill, 1, 3)
    if client[1] == "forever" then
        nativeRange(3931, 4365, skill, 1, 3)
        assert(not output.ReadVerifiedStockYield({recipeID = 435964, professionId = skill, outputItemID = 215127}),
            "The same SoD radiation bomb spell does not prove Forever's exact roll")
    else
        nativeRange(56349, 39681, 2504, 1, 3)
        nativeRange(84403, 60224, 2503, 2, 4)
        nativeRange(94748, 67749, 2503, 2, 3)
        nativeRange(80486, 56850, 2482, 1, 2)
        local _, knownPotion = nativeRange(80269, 58489, 2482, 1, 2)
        assert(knownPotion.bonusPossible and not knownPotion.possibleOutputMax,
            "The Retail potion base range preserves the applicable mastery possibility")
        assert(not output.ReadVerifiedStockYield({recipeID = 53812, professionId = 2483, outputItemID = 40195}),
            "Pygmy Oil's different Retail recipe effect does not inherit the Classic bounds")
        assert(not output.ReadVerifiedStockYield({recipeID = 3931, professionId = skill, outputItemID = 4365}),
            "Coarse Dynamite keeps the native fixed Retail count")
    end
end

local bolts = {recipeID = 84403, professionSkillLineID = 2506, outputItemID = 60224, outputKind = "item"}
assert(not output.ReadVerifiedStockYield(bolts), "The wrong Retail Engineering tier cannot claim the bounds")
bolts.professionSkillLineID, bolts.outputItemID = 2503, 67749
assert(not output.ReadVerifiedStockYield(bolts), "The wrong item cannot claim the bounds")
bolts.outputItemID, bolts.yieldMin, bolts.yieldMax = 60224, 2, 4
local existing = assert(output.Resolve(bolts))
assert(existing.outputMin == 2 and existing.outputMax == 4, "A complete native range is never added twice")
build = 71140
bolts.yieldMin, bolts.yieldMax = nil, nil
assert(not output.Resolve(bolts), "An unaudited Retail build keeps the native quantity")

print("Pinned stock Classic, Forever, and Retail craft output ranges passed")
