local addon = {enchantingTarget = "retail", target = "retail"}
assert(loadfile("FluxCraft/CraftOutputRanks.lua"))("FluxLogistics", addon)
local read = addon.CraftOutputRanks.Read

local recipe = {learned = true}
local result = assert(read(recipe, 229220, 142117, 7))
assert(result.source == "recipe-rank" and result.bonusPossible == true and result.bonusKnown == true)
assert(result.chance == nil and result.minimum == nil and result.possibleOutputMax == nil)
assert(read(recipe, 229220, 142117, 6) == nil)
assert(read(recipe, 229220, 127834, 7) == nil)
assert(read(recipe, 188341, 127848, 12) == nil, "A lower recipe rank does not inherit the proc")
assert(read({learned = false}, 188342, 127848, 12) == nil)

local cauldrons = {{276977, 162519}, {298864, 168656}}
for _, cauldron in ipairs(cauldrons) do
    local spellID, itemID = cauldron[1], cauldron[2]
    result = assert(read(recipe, spellID, itemID, 12))
    assert(result.source == "recipe-rank" and result.bonusKnown == true and result.bonusPossible == true)
    assert(result.minimum == nil and result.chance == nil and result.possibleOutputMax == nil)
    assert(read(recipe, spellID - 1, itemID, 12) == nil, "Rank two cauldrons yield no rank bonus")
    assert(read(recipe, spellID - 2, itemID, 12) == nil, "Rank one cauldrons yield no rank bonus")
    assert(read(recipe, spellID, itemID + 1, 12) == nil, "Cauldron bonuses require the matching output")
    assert(read(recipe, spellID, itemID, 7) == nil, "The cauldrons require Battle for Azeroth or later")
    assert(read({learned = false}, spellID, itemID, 12) == nil, "The higher rank must be learned")
end

local aura = {}
C_UnitAuras = {GetPlayerAuraBySpellID = function(id)
    assert(id == 293946)
    return aura
end}
assert(read(recipe, 300751, 169299, 12).source == "silas")
assert(read(recipe, 300751, 169299, 7) == nil)
assert(read(recipe, 188342, 127848, 12).source == "recipe-rank", "Silas is specific to Battle for Azeroth Alchemy")
assert(read(recipe, 255394, 153490, 12).source == "recipe-rank", "Silas does not apply to Engineering")
assert(read(recipe, 252363, 152634, 12).source == "silas", "Tinctures belong to Battle for Azeroth Alchemy")
issecretvalue = function(value) return value == aura end
assert(read(recipe, 300751, 169299, 12).source == "recipe-rank")
issecretvalue, aura = nil, nil
assert(read(recipe, 300751, 169299, 12).source == "recipe-rank")

local rankRecipes = {
    {247622, 151608, 171, 2479, 7, 247619, 247620}, -- Lightblood Elixir
    {247691, 151609, 171, 2479, 7, 247688, 247690}, -- Tears of the Naaru
    {251658, 152615, 171, 2479, 7, 251646, 251651}, -- Astral Healing Potion
    {252363, 152634, 171, 2478, 8, 252361, 252362}, -- Renewed Combat
    {252378, 152636, 171, 2478, 8, 252376, 252377}, -- Fractional Power
    {252384, 152494, 171, 2478, 8, 252382, 252383}, -- Coastal Healing Potion
    {301312, 169451, 171, 2478, 8, 301310, 301311}, -- Abyssal Healing Potion
    {255394, 153490, 202, 2499, 8, 255392, 255393}, -- F.R.I.E.D.
    {255397, 153494, 202, 2499, 8, 255395, 255396}, -- Thermo-Accelerated Plague Spreader
    {255409, 153487, 202, 2499, 8, 255407, 255408}, -- Organic Discombobulation Grenade
}
for _, ids in ipairs(rankRecipes) do
    local spellID, itemID, parent, child, major, firstRank, secondRank = (table.unpack or unpack)(ids)
    local cached = {professionId = parent, learned = true}
    local live = {professionId = parent, professionSkillLineID = child, info = {recipeID = spellID, learned = true}}
    local rank = assert(read(cached, spellID, itemID, major))
    assert(rank.source == "recipe-rank" and rank.bonusPossible and rank.bonusKnown)
    assert(rank.chance == nil and rank.possibleOutputMax == nil and rank.minimum == nil)
    assert(read(live, spellID, itemID, 12))
    assert(not read(live, spellID, itemID, major - 1))
    assert(not read(cached, firstRank, itemID, 12))
    assert(not read(cached, secondRank, itemID, 12))
    assert(not read(cached, spellID, itemID + 1, 12))
    assert(not read({learned = true, professionId = 185}, spellID, itemID, 12))
    assert(not read({learned = true, professionId = parent, professionSkillLineID = child + 1}, spellID, itemID, 12))
    assert(not read({legacy = true, learned = true, professionId = parent}, spellID, itemID, 12))
    assert(not read({professionId = parent}, spellID, itemID, 12))
    live.info.recipeID = secondRank
    assert(not read(live, spellID, itemID, 12), "Live recipe identity must agree")
    live.info.recipeID, live.info.learned, live.learned = spellID, false, true
    assert(not read(live, spellID, itemID, 12), "An unlearned live rank overrides a cached flag")
end

local stones = {{252370, 152637}, {252381, 152632}}
local version, build = "11.0.7", "58533"
WOW_PROJECT_MAINLINE, WOW_PROJECT_ID = 1, 1
GetBuildInfo = function() return version, build end
for _, ids in ipairs(stones) do
    local spellID, itemID = (table.unpack or unpack)(ids)
    local known = {learned = true, professionId = 171, professionSkillLineID = 2478}
    local historical = assert(read(known, spellID, itemID, 11))
    assert(historical.bonusKnown and historical.bonusPossible and historical.source == "recipe-rank")
    assert(historical.minimum == nil and historical.possibleOutputMax == nil and historical.chance == nil)
    assert(not read(known, spellID - 1, itemID, 11), "Rank two did not get extra stones")
    assert(not read(known, spellID - 2, itemID, 11), "Rank one did not get extra stones")
    assert(not read(known, spellID, itemID + 1, 11), "The exact stone item must match")
    assert(not read({learned = true, professionId = 185}, spellID, itemID, 11))
    assert(not read({learned = true, professionSkillLineID = 2479}, spellID, itemID, 11))
    assert(not read({learned = false}, spellID, itemID, 11))

    WOW_PROJECT_ID = 14
    assert(not read(known, spellID, itemID, 11), "Only Mainline uses this historical rule")
    WOW_PROJECT_ID = 1
    version, build = "8.0.1", 27178
    assert(read(known, spellID, itemID, 8), "The archived BfA recipe documented bonus stones")
    build = 27177
    assert(not read(known, spellID, itemID, 8), "An earlier unverified build has no inferred bonus")
    version, build = "11.1.0", "58999"
    assert(not read(known, spellID, itemID, 11), "Undermine changed the rank bonus to a reagent discount")
    version, build = "12.1.7", "71138"
    assert(not read(known, spellID, itemID, 12), "Current rank three provides a reagent discount")
    version, build = "11.0.7", "58533"
end
WOW_PROJECT_MAINLINE, WOW_PROJECT_ID = nil, nil
assert(not read({learned = true, professionId = 202}, 255411, 153487, 12),
    "A nearby recipe ID cannot inherit the grenade bonus")
assert(not read({learned = true, professionId = 171, info = {recipeID = 4003, previousRecipeID = 4002}},
    4003, 5000, 12), "An unaudited rank chain cannot infer a bonus")

assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", addon)
GetBuildInfo = function() return "12.1.7" end
for _, ids in ipairs({rankRecipes[1], rankRecipes[4], rankRecipes[8]}) do
    local output = addon.CraftOutput.Resolve({recipeID = ids[1], outputItemID = ids[2], professionId = ids[3],
        learned = true, yield = 1})
    assert(output.outputMin == 1 and output.outputMax == 1 and output.possibleOutputMax == nil)
    assert(output.bonusPossible and output.chance == nil)
end

assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", addon)
assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", addon)
local getWild = addon.CraftOutputRanks.GetWildTransmutation
local output = addon.CraftOutput
for rank, spellID in ipairs({188800, 188801, 188802}) do
    local rule = assert(getWild(spellID, 2479))
    assert(rule.kind == "wild-transmutation" and rule.rank == rank and rule.nominalItemID == 141323)
    assert(getWild(spellID, 171) and not getWild(spellID, 2478) and not getWild(spellID, 773))
    assert(not rule.knownItemIDs and not rule.itemID and not rule.outputMin and not rule.chance)
    assert(not read({learned = true, professionId = 171}, spellID, 141323, 12))
    assert(output.IsVariableRecipe(spellID, 2479) and output.IsVariableRecipeID(spellID))
    assert(not output.CanRecordVariableOutput(spellID), "opaque loot does not qualify as an exact item receipt")
    local descriptor = {recipeID = spellID, professionSkillLineID = 2479, professionId = 171, outputItemID = 141323}
    local profile = assert(output.GetVariableOutput(descriptor))
    assert(profile.recipeRank == rank and (profile.bonusPossible == true) == (rank == 3))
    local text, caption = output.VariableOutputText(profile)
    assert(caption == addon.L.craftOutputWildTransmutation)
    assert(text:find(addon.L.craftOutputWildTransmutationRank:format(rank), 1, true))
    assert((text:find(addon.L.craftOutputWildTransmutationExtra, 1, true) ~= nil) == (rank == 3))
end
assert(not getWild(213248, 171), "fixed-output container crafts remain ordinary")

C_TradeSkillUI = {
    GetProfessionInfoByRecipeID = function() return {professionID = 2479, parentProfessionID = 171} end,
    GetRecipeSchematic = function()
        return {recipeID = 188802, outputItemID = 141323, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {}}
    end,
}
local wild = assert(addon.Catalog.ReadModernRecipe(188802, 171, {recipeID = 188802, learned = true}))
assert(wild.variableOutput and wild.special and wild.blocker == addon.L.catalog.nativeOnly
    and not wild.outputItemID and not wild.minYield and not wild.choices,
    "the nominal schematic item never becomes a fixed plan result")
addon.target = "forever"
assert(not getWild(188802, 171) and not output.IsVariableRecipeID(188802))

do
    addon.target = "retail"
    local ranks = addon.CraftOutputRanks
    local armory = {recipeID = 253162, outputItemID = 152802, professionId = 164, outputKind = "item", yield = 1,
        info = {recipeID = 253162, learned = true}}
    local assessed = assert(output.Resolve(armory, {native = true}))
    assert(assessed.smithingHammerRecipeID == 253162 and assessed.outputMin == 1 and assessed.outputMax == 1)
    assert(not assessed.bonusPossible and not assessed.chance)
    assert(not assessed.possibleOutputMax or assessed.possibleOutputMax == assessed.outputMax)
    assert(not output.Resolve(armory, {orderID = 50}).smithingHammerRecipeID)
    assert(not output.Resolve(armory, {foreign = true}).smithingHammerRecipeID)

    local carried, equipped, level, rank, child = 0, false, 50, 150, 2437
    local aura, foreign, live = nil, false, armory.info
    addon.Catalog.IsForeignSession = function() return foreign end
    C_TradeSkillUI.GetRecipeInfo = function(id)
        assert(id == 253162)
        return live
    end
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
        assert(id == 253162)
        return {professionID = child, parentProfessionID = 164, skillLevel = rank, maxSkillLevel = 175}
    end
    C_Item = {
        GetItemCount = function(itemID, bank, charges, reagentBank, accountBank)
            assert(itemID == 152839 and bank == false and charges == false and reagentBank == false and accountBank == false)
            return carried
        end,
        IsEquippedItem = function(itemID)
            assert(itemID == 152839)
            return equipped
        end,
    }
    UnitLevel = function(unit) assert(unit == "player"); return level end
    C_UnitAuras.GetPlayerAuraBySpellID = function(id) assert(id == 253205); return aura end
    local labels = addon.L.craftOutputSmithingHammer
    assert(not output.BonusText(assessed, true))
    carried = 1
    assert(output.BonusText(assessed, true) == labels.carried and not output.BonusText(assessed))
    aura = {spellId = 395392}
    assert(output.BonusText(assessed, true) == labels.carried, "the equipment skill aura is separate")
    aura.spellId = 253205
    assert(output.BonusText(assessed, true) == labels.active)
    rank = 149
    assert(output.BonusText(assessed, true) == labels.requirements)
    rank, level = 150, 49
    assert(output.BonusText(assessed, true) == labels.requirements)
    level, child = 50, 2822
    assert(output.BonusText(assessed, true) == labels.carried, "rank in another expansion does not qualify")
    child, live = 2437, {recipeID = 253162, learned = false}
    assert(not output.BonusText(assessed, true), "an unlearned live recipe overrides a cached qualifying recipe")
    live, carried, equipped = armory.info, 0, true
    assert(output.BonusText(assessed, true) == labels.active)
    issecretvalue = function(value) return value == aura end
    assert(output.BonusText(assessed, true) == labels.carried)
    issecretvalue, foreign = nil, true
    assert(not output.BonusText(assessed, true))
    foreign, equipped = false, false
    assert(not output.BonusText(assessed, true), "removing the tool clears the cached recipe's personal tooltip")

    for _, pair in ipairs({{253113, 152818}, {253125, 152827}, {306312, 170364}}) do
        local known = {id = pair[1], outputItemID = pair[2], outputKind = "item", learned = true, professionSkillLineID = 2437}
        assert(ranks.SmithingHammerRecipe(known) == pair[1])
        known.professionSkillLineID = 2822
        assert(not ranks.SmithingHammerRecipe(known))
        known.professionSkillLineID, known.outputItemID = 2437, pair[2] + 1
        assert(not ranks.SmithingHammerRecipe(known))
    end
    armory.info.isRecraft = true
    assert(not ranks.SmithingHammerRecipe(armory))
    armory.info.isRecraft, armory.learned = false, false
    assert(not ranks.SmithingHammerRecipe(armory))
    armory.recipeID, armory.outputItemID, armory.info = 253145, 152839, nil
    armory.learned = true
    assert(not ranks.SmithingHammerRecipe(armory), "crafting a profession tool cannot gain the armor and weapon tertiary")
    armory.recipeID, armory.outputItemID = 253110, 152812
    assert(not ranks.SmithingHammerRecipe(armory), "blacksmithing consumables are excluded")
    addon.target = "forever"
    assert(not ranks.ReadSmithingHammer(253162) and not output.BonusText(assessed, true))
end

do
    local originalAPI, originalTarget = C_TradeSkillUI, addon.target
    local readConversion = addon.CraftOutputRanks.GetDragonIslesConversion
    local conversions = {
        {370714, 171, 2823, 192182, 190331, "decay"},
        {370715, 171, 2823, 192181, 190324, "order"},
        {376563, 197, 2831, 194537, 194125, "cutters", 194070, 194069},
        {376564, 197, 2831, 194538, 194126, "cutters", 198041, 194065},
    }
    addon.target = "retail"
    for _, row in ipairs(conversions) do
        local id, parent, child, nominal, reagentID, mode, leftBlade, rightBlade = (table.unpack or unpack)(row)
        local rule = assert(readConversion(id, child))
        assert(rule.nominalItemID == nominal and rule.skillLineID == child and rule.reagents[1].itemID == reagentID)
        assert(rule.reagents[1].quantity == 1 and readConversion(id, parent) and not readConversion(id, 773))
        assert(output.IsVariableRecipe(id, child) and output.IsVariableRecipeID(id))
        assert(not output.CanRecordVariableOutput(id) and not output.IsVariableOutputItem(id, nominal),
            "an opaque treasure and its display item are not qualified craft receipts")
        local descriptor = {recipeID = id, professionId = parent, professionSkillLineID = child, outputItemID = nominal}
        local profile = assert(output.GetVariableOutput(descriptor))
        local text, caption = output.VariableOutputText(profile)
        assert(profile.kind == "dragon-conversion" and profile.conversionMode == mode
            and not profile.candidateItemIDs and caption == addon.L.craftOutputDragonConversions[mode])
        assert(text:find(addon.L.craftOutputItemNames[reagentID], 1, true))
        if leftBlade then
            assert(rule.reagents[2].itemID == 191239 and rule.reagents[2].quantity == 1)
            assert(profile.reportedBladeItemIDs[1] == leftBlade and profile.reportedBladeItemIDs[2] == rightBlade)
            assert(text:find("Reported blade results", 1, true) and text:find("Draconium Needle Set", 1, true))
            assert(text:find(addon.L.craftOutputItemNames[leftBlade], 1, true))
            assert(not output.IsVariableOutputItem(id, leftBlade), "reported blade identities do not qualify for receipt capture")
        else
            assert(#rule.reagents == 1 and not profile.reportedBladeItemIDs)
        end
        descriptor.professionSkillLineID = 773
        assert(not output.GetVariableOutput(descriptor), "the alternate-craft profile requires the exact profession scope")

        C_TradeSkillUI = {
            GetProfessionInfoByRecipeID = function() return {professionID = child, parentProfessionID = parent} end,
            GetRecipeSchematic = function()
                return {recipeID = id, outputItemID = nominal, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {}}
            end,
        }
        local observed = assert(addon.Catalog.ReadModernRecipe(id, parent, {recipeID = id, learned = true}))
        assert(observed.variableOutput and observed.special and observed.blocker == addon.L.catalog.nativeOnly
            and not observed.outputItemID and not observed.minYield and not observed.choices,
            "the schematic placeholder cannot become a fixed item route")
    end
    assert(not readConversion(370711, 2823) and not readConversion(376562, 2831),
        "fixed elemental transmutes and native Unravelling keep their own rules")
    addon.target = "forever"
    assert(not readConversion(370714, 171) and not output.IsVariableRecipeID(376564))
    local unreadable = function(value) return value == 370715 end
    addon.target, issecretvalue = "retail", unreadable
    assert(not readConversion(370715, 171))
    C_TradeSkillUI, addon.target, issecretvalue = originalAPI, originalTarget, nil
end

do
    local originalTarget = addon.target
    addon.target = "retail"
    local readOpening = addon.CraftOutputRanks.GetTransmutationOpening
    local legion = {
        {213248, 137590, 137595}, {213249, 137591, 137595}, {213250, 137592, 137595},
        {213251, 137593, 137596}, {213252, 137593, 137596}, {213253, 137593, 137596},
        {213254, 137594, 137597}, {213255, 137600, 137597}, {213256, 137599, nil, 7},
    }
    local battleForAzeroth = {
        {251305, 160322}, {251306, 152580}, {251309, 152578}, {251310, 152580}, {251311, 152581},
        {251314, 152582}, {251808, 160325, nil, 7}, {251822, 152581}, {286547, 165851},
    }
    for skillLine, rows in pairs({[2478] = battleForAzeroth, [2479] = legion}) do
        for _, row in ipairs(rows) do
            local recipe = {recipeID = row[1], outputItemID = row[2], outputKind = "item", yield = 1,
                professionId = 171, professionSkillLineID = skillLine}
            local opening = assert(readOpening(recipe))
            assert(opening.itemID == row[2] and opening.sideItemID == row[3] and opening.maturationDays == row[4])
            assert(not opening.quantity and not opening.chance and not output.IsVariableRecipe(recipe),
                "container contents neither prescribe amounts nor turn their craft into a variable result")
            local profile = assert(output.Resolve(recipe))
            local preview = output.BonusText(profile, true)
            assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1 and preview)
            if row[3] then assert(preview:find(addon.L.craftOutputItemNames[row[3]], 1, true)) end
            if row[4] then assert(preview:find("7 days to mature", 1, true)) end
            assert(not output.Resolve(recipe, {foreign = true}).transmutationOpening
                and not output.Resolve(recipe, {orderID = 17}).transmutationOpening)
            recipe.outputItemID = 137608
            assert(not readOpening(recipe), "a mature sac is not the directly crafted item")
            recipe.outputItemID, recipe.professionSkillLineID = row[2], 2823
            assert(not readOpening(recipe))
        end
    end
    local ore = {recipeID = 213250, outputItemID = 137592, professionId = 2479, yield = 1}
    local contents = assert(readOpening(ore)).items
    assert(contents[1] == 123918 and contents[2] == 123919)
    contents[1] = nil
    local oreText = output.BonusText(output.Resolve(ore))
    assert(oreText:find("Leystone Ore, Felslate", 1, true) and oreText:find("Viscous Transmutagen", 1, true))
    assert(not readOpening({recipeID = 251832, outputItemID = 152668, professionId = 2478}),
        "Expulsom is a direct reagent")
    assert(not readOpening({recipeID = 188802, outputItemID = 141323, professionId = 2479}),
        "Wild Transmutation is a variable craft")
    addon.target = "forever"
    assert(not readOpening(ore))
    addon.target = "retail"

    local originalAPI, originalBuild = C_TradeSkillUI, GetBuildInfo
    local container = {recipeID = 251808, outputItemID = 160325, outputKind = "item", professionId = 171,
        professionSkillLineID = 2478}
    local version, build = "12.1.5", "70961"
    GetBuildInfo = function() return version, build end
    local fallback = assert(output.Resolve(container))
    assert(fallback.outputMin == 1 and fallback.outputMax == 1 and fallback.transmutationOpening.maturationDays == 7)
    assert(not output.Resolve({recipeID = 251808, outputItemID = 160325}),
        "the stock fallback needs explicit matching profession evidence")
    version, build = "12.1.7", 71138
    local schematic = {recipeID = 251808, outputItemID = 160325, reagentSlotSchematics = {
        {quantityRequired = 10, reagents = {{itemID = 154898}}},
        {quantityRequired = 10, reagents = {{itemID = 154897}}},
        {quantityRequired = 5, reagents = {{itemID = 154164}}},
    }}
    C_TradeSkillUI = {
        GetProfessionInfoByRecipeID = function(id)
            assert(id == 251808)
            return {professionID = 2478, parentProfessionID = 171}
        end,
        GetRecipeSchematic = function(id)
            assert(id == 251808)
            return schematic
        end,
    }
    local learned = {recipeID = 251808, learned = true}
    local observed = assert(addon.Catalog.ReadModernRecipe(251808, 171, learned))
    assert(observed.outputItemID == 160325 and observed.minYield == 1 and observed.maxYield == 1,
        "the stock client path can recover this container yield only when native counts are unavailable")
    schematic.quantityMin, schematic.quantityMax = 2, 2
    observed = assert(addon.Catalog.ReadModernRecipe(251808, 171, learned))
    assert(observed.minYield == 2 and observed.maxYield == 2, "verified native counts keep precedence")
    schematic.quantityMin, schematic.quantityMax, schematic.outputItemID = nil, nil, 137599
    observed = assert(addon.Catalog.ReadModernRecipe(251808, 171, learned))
    assert(not observed.minYield, "a different sack cannot qualify the fixed fallback")
    build = 71139
    assert(not output.Resolve(container), "an unaudited build cannot use these fallback counts")
    C_TradeSkillUI, GetBuildInfo = originalAPI, originalBuild
    addon.target = originalTarget
end

print("Craft output ranks and transmutation containers passed")
