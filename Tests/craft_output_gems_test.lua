local namespace = {target = "retail"}
assert(loadfile("FluxCraft/CraftOutputGems.lua"))("FluxLogistics", namespace)
local gems = namespace.CraftOutputGems

local function check(recipeID, normalItemID, perfectItemID, child)
    local rule = assert(gems.Get(recipeID, 755))
    assert(rule.kind == "gem-cut" and rule.recipeID == recipeID and rule.skillLineID == child)
    assert(rule.normalItemID == normalItemID and rule.perfectItemID == perfectItemID)
    assert(gems.Get(recipeID, child) and not gems.Get(recipeID, 171))
    assert(rule.chance == nil and rule.outputMin == nil and rule.outputMax == nil)
    return rule
end

for _, target in ipairs({"retail", "classic"}) do
    namespace.target = target
    check(53831, 39900, 41432, 2522) -- Bold Bloodstone
    check(53832, 39905, nil, 2522) -- Delicate Bloodstone has duplicate Perfect IDs.
    check(73222, 52081, 52176, 2521) -- Bold Carnelian
    check(107622, 76564, 76630, 2520) -- Bold Pandarian Garnet
    check(107667, 76545, 76611, 2520) -- Willful Tiger Opal uses the shared item ID.
    check(130656, 89678, 89679, 2520) -- Assassin's Roguestone
    assert(not gems.Get(106947, 755), "the rare Rigid River's Heart recipe has no verified Perfect alternate")
    assert(not gems.Get(107622, 2521), "a mismatching tier cannot qualify the recipe")
end

local linkless = assert(gems.GetByNormalItem(76564, 755))
assert(linkless.recipeID == 107622 and not gems.GetByNormalItem(76630, 755)
    and not gems.GetByNormalItem(76564, 171))
linkless.perfectItemID = 1
assert(gems.GetByNormalItem(76564, 755).perfectItemID == 76630)

local known, calls = nil, 0
namespace.CraftOutput = {KnowsSpell = function(id)
    assert(id == 55534)
    calls = calls + 1
    return known
end}
assert(gems.Read(53831, 755).masteryActive == nil and calls == 1)
known = true
local north = gems.Read(53831, 755)
assert(north.masteryActive and north.masterySpellID == 55534 and calls == 2)
assert(gems.Read(73222, 755).masteryActive == nil and gems.Read(107622, 755).masteryActive == nil and calls == 2,
    "the explicit spellbook proof is scoped to Northrend")
known = false
assert(gems.Read(53831, 755).masteryActive == nil, "absence from the spellbook does not disprove a hidden passive")

local version, build = "5.5.4", "70631"
GetBuildInfo = function() return version, build end
local learned = {}
namespace.CraftOutput.KnowsSpell = function(id) return learned[id] == true end
for _, threshold in ipairs({{"5.5.4", 70631}, {"5.5.4", 71060}, {"5.5.4", 71089}, {"4.4.2", 60895}}) do
    version, build = threshold[1], threshold[2]
    learned = {[51311] = true}
    assert(gems.Read(53831, 755).masterySpellID == 51311 and not gems.Read(73222, 755).masteryActive,
        "Grand Master Jewelcrafting verifies the Northrend perk")
    learned = {[73318] = true}
    assert(gems.Read(53831, 755).masterySpellID == 73318 and gems.Read(73222, 755).masterySpellID == 73318,
        "A higher trained rank also verifies the earlier tier")
    learned = {[110420] = true}
    assert((gems.Read(107622, 755).masterySpellID == 110420) == (version == "5.5.4"),
        "Only the audited Mists builds carry the Zen Master perk")
end
version, build, learned = "3.4.3", 54261, {[51311] = true}
assert(not gems.Read(53831, 755).masteryActive, "Wrath Grand Master training cannot replace the quest passive")
learned[55534] = true
assert(gems.Read(53831, 755).masterySpellID == 55534)
for _, pin in ipairs({{"3.4.3", "54261"}, {"3.4.5", "63697"}}) do
    version, build = pin[1], pin[2]
    for _, ids in ipairs({{53832, 39905, 41434}, {53834, 39911, 41438}, {53835, 39906, 41433},
        {53843, 39907, 41439}, {53868, 39938, 41458}, {53886, 39960, 41429},
        {53931, 39990, 41472}, {53940, 39920, 41442}}) do
        local recipeID, itemID, perfectItemID = ids[1], ids[2], ids[3]
        check(recipeID, itemID, perfectItemID, 2522)
        local unlinked = gems.GetByNormalItem(itemID, 755)
        assert(unlinked.recipeID == recipeID and unlinked.perfectItemID == perfectItemID)
        assert(not gems.GetByNormalItem(itemID, 171))
        assert(gems.Read(recipeID, 755).masterySpellID == 55534)
        learned[55534] = false
        assert(not gems.Read(recipeID, 755).masteryActive, "Grand Master training does not prove the quest passive")
        learned[55534] = true
    end
end
for _, pin in ipairs({
    {"classic", "3.4.3", "54262"}, {"classic", "3.4.5", "63698"}, {"classic", "4.4.2", "60895"},
    {"classic", "5.5.4", "70631"}, {"anniversary", "3.4.5", "63697"}, {"retail", "12.1.7", "71138"},
}) do
    namespace.target, version, build = pin[1], pin[2], pin[3]
    assert(not gems.Get(53834, 755) and not gems.GetByNormalItem(39911, 755))
    local shared = gems.Get(53832, 755)
    assert(not shared or not shared.perfectItemID, "Other builds cannot use a Wrath-only Perfect association")
end
namespace.target = "classic"
version, build, learned = "5.5.4", 79999, {[110420] = true}
assert(not gems.Read(107622, 755).masteryActive)

version, build = "5.5.4", 70631
for _, exception in ipairs({{73227, 52086}, {73243, 52098}, {73274, 52121}}) do
    local recipeID, normalItemID = exception[1], exception[2]
    local rule = assert(gems.Read(recipeID, 755))
    assert(rule.normalItemID == normalItemID and not rule.perfectItemID and not rule.masteryActive
        and rule.perfectAvailabilityUnverified, "The disabled daily cut stays uncertain on the pinned client")
    local linklessRule = assert(gems.GetByNormalItem(normalItemID, 755))
    assert(linklessRule.recipeID == recipeID and linklessRule.perfectAvailabilityUnverified
        and not linklessRule.perfectItemID, "Linkless lookup cannot restore an unsupported Perfect ID")
end

namespace.target = "retail"
assert(not gems.GetByNormalItem(76564, 755) and not gems.Get("107622", 755))
assert(not gems.Read(107622, 755).masteryActive and gems.Read(73243, 755).perfectAvailabilityUnverified)
issecretvalue = function(value) return value == 107622 or value == 755 end
assert(not gems.Get(107622, 2520) and not gems.Get(53831, 755))
issecretvalue = nil
for _, target in ipairs({"era", "anniversary", "forever", "unsupported"}) do
    namespace.target = target
    assert(not gems.Get(53831, 755) and not gems.GetByNormalItem(39900, 755))
end

do
    local priorVersion, priorBuild, priorSpell = version, build, IsPlayerSpell
    local priorQuestLog, priorQuestFlag = C_QuestLog, IsQuestFlaggedCompleted
    version, build = "3.4.5", "63697"
    local historical = {target = "classic", enchantingTarget = "classic"}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputGems"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", historical)
    end
    local output = historical.CraftOutput
    local recipe = {legacy = true, legacySpellID = 53834, professionId = 755, outputItemID = 39911, yield = 1}
    IsPlayerSpell = function(id) return id == 55534 end
    local preview = assert(output.GetVariableOutput(recipe))
    assert(preview.recipeID == 53834 and preview.perfectionKnown and #preview.candidateItemIDs == 2
        and preview.candidateItemIDs[1] == 39911 and preview.candidateItemIDs[2] == 41438 and not output.Resolve(recipe))
    assert(output.IsVariableOutputItem(53834, 39911) and output.IsVariableOutputItem(53834, 41438)
        and not output.IsVariableOutputItem(53834, 41433), "Only the exact historical pair is accepted")
    recipe.legacySpellID = nil
    assert(output.GetVariableOutput(recipe).perfectionKnown, "A unique local matching normal item identifies the linkless cut")
    local questIDs = {[12918] = true, [12952] = true, [13002] = true, [13004] = true}
    local flags, checked = {}, {}
    C_QuestLog = {IsQuestFlaggedCompleted = function(id)
        assert(questIDs[id])
        checked[id] = true
        return flags[id]
    end}
    IsQuestFlaggedCompleted = nil
    IsPlayerSpell = function() return false end
    for _, pin in ipairs({{"3.4.3", "54261"}, {"3.4.5", "63697"}}) do
        version, build = pin[1], pin[2]
        for id in pairs(questIDs) do flags[id] = false end
        checked = {}
        preview = assert(output.GetVariableOutput(recipe))
        for id in pairs(questIDs) do assert(checked[id], "each trainer quest must be checked") end
        assert(preview.perfectionKnown == false and #preview.candidateItemIDs == 1
            and preview.candidateItemIDs[1] == 39911 and not output.Resolve(recipe))
        assert(output.VariableOutputText(preview):find(historical.L.craftOutputGemPerfectionInactive, 1, true))
        assert(not output.GetVariableOutput(recipe, {foreign = true})
            and output.IsVariableOutputItem(53834, 41438), "previous Perfect receipts retain their recipe identity")
        for id in pairs(questIDs) do
            flags[id] = true
            preview = assert(output.GetVariableOutput(recipe))
            assert(preview.perfectionKnown == nil and preview.candidateItemIDs[2] == 41438,
                "an earned reward without readable spellbook proof is inconclusive")
            flags[id] = nil
            assert(output.GetVariableOutput(recipe).perfectionKnown == nil,
                "an unreadable trainer quest flag cannot confirm the passive is inactive")
            flags[id] = false
        end
    end
    C_QuestLog = nil
    IsQuestFlaggedCompleted = function(id) assert(questIDs[id]); return false end
    assert(output.GetVariableOutput(recipe).perfectionKnown == false, "the historical global quest API is also supported")
    IsPlayerSpell = nil
    assert(output.GetVariableOutput(recipe).perfectionKnown == nil, "missing spellbook proof is inconclusive")

    IsPlayerSpell = function() return false end
    historical.state = {characterKey = "Player-1", build = 30405, clientBuild = 63697}
    local id = "legacy:spell:53834"
    local fixed = {id = id, legacy = true, legacySpellID = 53834, professionId = 755,
        learned = true, outputKind = "item", outputItemID = 39911, yieldMin = 1, yieldMax = 1,
        characterKey = "Player-1", build = 30405, completeness = "complete", revision = 1,
        reagents = {{itemID = 36917, quantity = 1}}}
    local proof = assert(output.GetGuaranteedVariableRecipeOutput(fixed))
    assert(proof.recipeID == 53834 and proof.itemID == 39911 and proof.outputMin == 1 and proof.outputMax == 1
        and proof.masteryActive == false and output.Resolve(fixed).source == "gem-perfection")
    assert(not output.GetGuaranteedVariableRecipeOutput(fixed, {foreign = true}))
    fixed.characterKey = "Player-2"
    assert(not output.GetGuaranteedVariableRecipeOutput(fixed), "the current spellbook cannot qualify another crafter")
    fixed.characterKey, fixed.yieldMax = "Player-1", 2
    assert(not output.GetGuaranteedVariableRecipeOutput(fixed), "a contradictory native count cannot qualify")
    fixed.yieldMax, fixed.outputItemID = 1, 41438
    assert(not output.GetGuaranteedVariableRecipeOutput(fixed), "the reported item must match the normal cut")
    fixed.outputItemID, fixed.legacySpellID = 39911, nil
    assert(not output.GetGuaranteedVariableRecipeOutput(fixed), "a linkless recipe cannot put an ordinary order into the queue")
    fixed.legacySpellID = 53834

    assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", historical)
    local catalog = historical.Catalog
    local bucket = {id = 755, recipesById = {[id] = fixed}}
    historical.state.catalogBuildStore = {professions = {["755"] = bucket}, revision = 1}
    catalog.RefreshStoredOutput()
    local owned = assert(catalog.Snapshot().recipesById[id])
    assert(owned.outputKind == "item" and owned.outputItemID == 39911 and owned.yieldMin == 1
        and owned.outputProfile.source == "gem-perfection" and catalog.Snapshot().byOutput[39911])
    IsPlayerSpell = function(spellID) return spellID == 55534 end
    catalog.RefreshStoredOutput()
    local snapshot = catalog.Snapshot()
    local variable = assert(snapshot.recipesById[id])
    assert(variable.outputKind == "special" and not variable.outputItemID and not snapshot.byOutput[39911]
        and not snapshot.byOutput[41438] and variable.revision > owned.revision)
    assert(output.IsVariableRecipeID(53834) and output.IsVariableOutputItem(53834, 41438),
        "acceptance and withdrawal leave the historical Perfect receipt identity intact")
    IsPlayerSpell = function() return false end
    catalog.RefreshStoredOutput()
    assert(not catalog.Snapshot().byOutput[39911], "a stripped row requires another exact native observation")
    C_QuestLog, IsQuestFlaggedCompleted = priorQuestLog, priorQuestFlag
    version, build, IsPlayerSpell = priorVersion, priorBuild, priorSpell
end

do
    for _, module in ipairs({"Locale", "CraftOutput", "Catalog"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", namespace)
    end
    local output, catalog = namespace.CraftOutput, namespace.Catalog
    local examples = {
        {225902, 2518, 123918}, {225904, 2518, 123919}, {247761, 2518, 151564},
        {256611, 2517, 152512}, {256613, 2517, 152579}, {256622, 2517, 152513}, {300619, 2517, 168185},
        {311948, 2757, 171828}, {311949, 2757, 171829}, {311950, 2757, 171830}, {311951, 2757, 171831},
        {311952, 2757, 171832}, {311953, 2757, 171833}, {359492, 2757, 187700},
    }
    namespace.target = "retail"
    local previouslyObserved = {}
    namespace.state = {catalogBuildStore = {revision = 1, professions = {
        ["755"] = {id = 755, recipesById = previouslyObserved},
    }}}
    C_Item = {GetItemNameByID = function(id) return "Ore " .. id end}
    for _, example in ipairs(examples) do
        local recipeID, child, ore = example[1], example[2], example[3]
        local rule = assert(gems.GetMassProspecting(recipeID, child))
        assert(rule.kind == "mass-prospecting" and rule.skillLineID == child and rule.recipeID == recipeID
            and rule.inputItemID == ore and rule.inputQuantity == 20 and not rule.knownItemIDs)
        assert(gems.GetMassProspecting(recipeID, 755) and not gems.GetMassProspecting(recipeID, 171)
            and not gems.GetMassProspecting(recipeID, 2879) and not gems.GetMassProspecting(ore, 755))
        local profile = assert(output.GetVariableOutput({id = recipeID, professionSkillLineID = child, outputItemID = ore}))
        local text, caption = output.VariableOutputText(profile)
        assert(profile.kind == rule.kind and profile.inputItemID == ore and profile.inputQuantity == 20
            and not profile.candidateItemIDs and not profile.itemID and not profile.outputMin)
        assert(caption == namespace.L.craftOutputMassProspecting
            and text:find(namespace.L.craftOutputSalvageInputCount:format(20, "Ore " .. ore), 1, true))
        assert(output.IsVariableRecipeID(recipeID) and not output.IsVariableMainItem(recipeID, ore))
        assert(not output.CanRecordVariableOutput(recipeID) and not output.CanRecordVariableBatch(recipeID))
        assert(not catalog.RecordCraftOutput(recipeID, ore, ore, 1)
            and not catalog.RecordVariableCraftOutput(recipeID, {{itemID = 130176, quantity = 1}}))
        previouslyObserved[recipeID] = {id = recipeID, learned = true, professionId = 755, outputKind = "item",
            completeness = "complete", outputItemID = ore, yield = 1}
    end
    local snapshot = catalog.Snapshot()
    for _, example in ipairs(examples) do
        local recipe = assert(snapshot.recipesById[example[1]])
        assert(recipe.outputKind == "special" and not recipe.outputItemID and not snapshot.byOutput[example[3]],
            "The native display item must stay out of craftable supply")
    end
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) return {recipeID = id, learned = true} end,
        GetProfessionInfoByRecipeID = function() return {professionID = 2757, parentProfessionID = 755} end,
        GetRecipeSchematic = function() return {outputItemID = 187700, quantityMin = 1, quantityMax = 1} end,
    }
    local live = assert(catalog.ReadModernRecipe(359492, 755))
    assert(live.variableOutput and live.special and not live.outputItemID and not live.minYield)
    for _, targeted in ipairs({31252, 374627, 434018, 1231127}) do
        assert(not gems.GetMassProspecting(targeted, 755), "Targeted prospecting requires a selected bag input")
    end
    namespace.target = "classic"
    assert(not gems.GetMassProspecting(225902, 755))
    C_Item, C_TradeSkillUI = nil, nil
end

do
    namespace.target = "retail"
    assert(loadfile("FluxCraft/CraftOutputSalvage.lua"))("FluxLogistics", namespace)
    local recipe = {recipeID = 434542, outputItemID = 213486, outputKind = "item", professionId = 755, yield = 1}
    local info = {recipeID = recipe.recipeID, learned = true}
    local foreign, ready = false, true
    namespace.Catalog.IsForeignSession = function() return foreign end
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) if id == info.recipeID then return info end end,
        IsTradeSkillReady = function() return ready end,
    }
    Enum = {ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
    local perks = {[11178] = 1, [11130] = 2}
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(id) assert(id == 2879); return 48 end,
        GetStateForPerk = function(id, config) assert(config == 48); return perks[id] end,
    }
    local read = gems.ReadGemcuttingSideOutput
    assert(not read(recipe), "a pending or simply different gem-family perk cannot award Gemdust")
    perks[11178] = 2
    local profile = assert(namespace.CraftOutput.Resolve(recipe))
    local effect = assert(profile.gemcuttingSideOutput.effects[1])
    assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1)
    assert(effect.kind == "gemcutting-dust" and effect.itemID == 214043 and effect.perkID == 11178
        and effect.guaranteed == false and not effect.quantity and not effect.chance)
    assert(namespace.CraftOutput.BonusText(profile, true):find("Glittering Gemdust as a finishing reagent byproduct", 1, true))
    assert(not namespace.CraftOutput.Resolve(recipe, {foreign = true}).gemcuttingSideOutput
        and not namespace.CraftOutput.Resolve(recipe, {orderID = 18}).gemcuttingSideOutput)
    effect.itemID = 1
    assert(read(recipe).effects[1].itemID == 214043, "each read returns fresh result data")

    local cuts = {
        {11130, {{434553, 213465}, {434554, 213468}, {434555, 213471}, {434563, 213474}}},
        {11146, {{434549, 213462}, {434550, 213453}, {434551, 213456}, {434552, 213459}}},
        {11162, {{434545, 213489}, {434546, 213492}, {434547, 213498}, {434548, 213495}}},
        {11178, {{434541, 213477}, {434542, 213486}, {434543, 213480}, {434544, 213483}}},
    }
    for _, family in ipairs(cuts) do
        local perkID = family[1]
        perks[perkID] = 2
        for _, cut in ipairs(family[2]) do
            info.recipeID = cut[1]
            for itemID = cut[2], cut[2] + 2 do
                local side = assert(read({recipeID = cut[1], outputItemID = itemID, professionId = 2879}))
                assert(#side.effects == 1 and side.effects[1].perkID == perkID and side.effects[1].itemID == 214043)
            end
            assert(not read({recipeID = cut[1], outputItemID = cut[2] + 3, professionId = 2879}))
        end
    end
    for _, recipeID in ipairs({434536, 435338, 435339, 435369, 435370}) do
        info.recipeID = recipeID
        assert(not read({recipeID = recipeID, professionId = 2879}), "Amber and prisms do not share these cut perks")
    end
    info.recipeID = recipe.recipeID
    assert(read(recipe))
    recipe.professionId = 7550
    assert(not read(recipe))
    recipe.professionId = 755
    info.learned = false
    assert(not read(recipe))
    info.learned, foreign = true, true
    assert(not read(recipe))
    foreign, ready = false, false
    assert(not read(recipe))
    ready, namespace.target = true, "forever"
    assert(not read(recipe))
end

do
    namespace.target = "retail"
    local getOpening, readPerks = gems.GetGemHoardOpening, gems.ReadGemHoardOpeningPerks
    local hoards = {
        {374546, 192852, {192888, 202048, 202054}},
        {374547, 192859, {192889, 202049, 202055}},
        {374548, 192856, {192890, 202050, 202056}},
        {374549, 192862, {192891, 202051, 202057}},
        {374550, 192866, {192892, 202052, 202058}},
        {374551, nil, {192893}},
    }
    for _, row in ipairs(hoards) do
        local recipeID, gemItemID, itemIDs = row[1], row[2], row[3]
        for _, containerID in ipairs(itemIDs) do
            local record = {recipeID = recipeID, professionId = 755, professionSkillLineID = 2829,
                outputKind = "item", outputItemID = containerID, yield = 1}
            local opening = assert(getOpening(record))
            assert(opening.recipeID == recipeID and opening.gemItemID == gemItemID and not opening.quantity)
            assert(not namespace.CraftOutput.IsVariableRecipe(record), "the crafted container is a fixed item")
            record.outputItemID = 192951
            assert(not getOpening(record))
        end
        assert(getOpening({recipeID = recipeID, professionSkillLineID = 2829}),
            "opening family is known even before the native form establishes container quality")
    end
    assert(not getOpening({recipeID = 374518, professionId = 755}), "the hoard label also covers ordinary glassware")
    assert(not getOpening({recipeID = 374546, outputItemID = 192888, professionSkillLineID = 2879}))

    local recipe = {recipeID = 374546, outputItemID = 202048, professionId = 755, outputKind = "item", yield = 1}
    local info = {recipeID = recipe.recipeID, learned = true}
    local foreign, ready, reads = false, true, 0
    namespace.Catalog.IsForeignSession = function() return foreign end
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) if id == recipe.recipeID then return info end end,
        IsTradeSkillReady = function() return ready end,
    }
    Enum = {ProfessionsSpecPerkState = {Unearned = 0, Pending = 1, Earned = 2}}
    local earned = {[5312] = 0, [5317] = 1}
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(id) assert(id == 2829); return 42 end,
        GetStateForPerk = function(id, config)
            assert(config == 42 and earned[id] ~= nil)
            reads = reads + 1
            return earned[id]
        end,
    }
    local output = namespace.CraftOutput
    local profile = assert(output.Resolve(recipe))
    local openingText = namespace.L.craftOutputGemHoardOpening:format("Alexstraszite")
    assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.possibleOutputMax == 1)
    assert(output.BonusText(profile) == openingText and reads == 0,
        "the recipe retains its fixed container and generic text requires no character query")
    assert(output.BonusText(profile, true) == openingText, "a pending perk does not increase yield")
    earned[5312] = 2
    assert(readPerks(recipe.recipeID)[1].perkID == 5312)
    assert(output.BonusText(profile, true):find(namespace.L.craftOutputGemHoardPerks[5312], 1, true))
    earned[5317] = 2
    local perks = assert(readPerks(recipe.recipeID))
    assert(#perks == 2 and perks[2].perkID == 5317)
    assert(output.BonusText(profile, true):find(namespace.L.craftOutputGemHoardPerks.both, 1, true))
    assert(not output.Resolve(recipe, {foreign = true}).gemHoardOpening
        and not output.Resolve(recipe, {orderID = 56}).gemHoardOpening)
    ready = false
    assert(output.BonusText(profile, true) == openingText, "current specialization evidence has no stale fallback")
    ready, foreign = true, true
    assert(not readPerks(recipe.recipeID))
    info.learned, foreign = false, false
    assert(not readPerks(recipe.recipeID))
    info.recipeID, info.learned = 374547, true
    assert(not readPerks(recipe.recipeID))
    local dragonHeart = {recipeID = 374551, outputItemID = 192893, professionId = 755, outputKind = "item", yield = 1}
    assert(output.BonusText(output.Resolve(dragonHeart)) == namespace.L.craftOutputGemHoardDragonHeart)
    namespace.target = "forever"
    assert(not getOpening(recipe) and not readPerks(recipe.recipeID))
end

print("Perfect gem outcomes, spellbook evidence, mass prospecting, Algari Gemcutting and Dragon Isles gem hoards passed")
