local FC = {}
for _, module in ipairs({"Locale", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local legacy = FC.CraftOutputLegacy
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
local version, build, activeMastery, activeQuest, objectives
local questReads = 0
GetBuildInfo = function() return version, tostring(build) end
C_SpellBook = {IsSpellKnown = function(spellID) return spellID == activeMastery end}
C_QuestLog = {
    IsOnQuest = function(questID)
        assert(questID == 14151)
        questReads = questReads + 1
        return activeQuest
    end,
    GetQuestObjectives = function(questID)
        assert(questID == 14151)
        return objectives
    end,
}

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
    loadOutput("FluxLogistics", FC)
    return FC.CraftOutput
end

local function recipe(professionID, spellID, itemID)
    return {legacy = true, legacySpellID = spellID, outputItemID = itemID, outputKind = "item", learned = true,
        professionId = professionID}
end

local output = client("anniversary", "2.5.6", 70577)
local spellcloth = recipe(197, 31373, 24271)
local base = assert(output.Resolve(spellcloth))
local encounter = assert(base.spellclothEncounter)
assert(encounter.recipeID == 31373 and encounter.itemID == 24271 and encounter.triggerSpellID == 31374
    and encounter.npcID == 17870 and encounter.lootItemIDs[1] == 22574 and encounter.lootItemIDs[2] == 22576)
assert(base.outputMin == 1 and base.outputMax == 1 and not base.sideOutputItemIDs
    and not output.IsVariableRecipe(spellcloth))
local caption = output.BonusText(base, true)
assert(caption:find("Mote of Fire", 1, true) and caption:find("Mote of Mana", 1, true)
    and caption:find("if defeated and looted", 1, true))
activeMastery = 26797
local spellfire = assert(output.Resolve(spellcloth))
assert(spellfire.outputMin == 2 and spellfire.outputMax == 2 and not spellfire.sideOutputItemIDs
    and spellfire.spellclothEncounter.npcID == 17870,
    "Spellfire Tailoring affects the manufactured cloth and never counts wraith loot")
assert(not legacy.GetSpellclothEncounter(recipe(197, 26751, 21845)))
assert(not legacy.GetSpellclothEncounter(recipe(197, 31374, 24271)))
assert(not legacy.GetSpellclothEncounter(recipe(171, 31373, 24271)))
assert(not legacy.GetSpellclothEncounter(recipe(197, 31373, 24272)))
assert(not output.Resolve(spellcloth, {foreign = true}))
for _, pin in ipairs({{"3.4.3", 54261}, {"3.4.5", 63697}}) do
    output = client("classic", pin[1], pin[2])
    activeMastery = nil
    local historical = assert(output.Resolve(spellcloth))
    local historicalEncounter = assert(historical.spellclothEncounter)
    assert(historicalEncounter.npcID == 17870 and historicalEncounter.triggerSpellID == 31374
        and historicalEncounter.lootItemIDs[1] == 22574 and historicalEncounter.lootItemIDs[2] == 22576)
    assert(historical.outputMin == 1 and historical.outputMax == 1 and not historical.sideOutputItemIDs
        and not output.IsVariableRecipe(spellcloth) and output.BonusText(historical, true) == caption)
    activeMastery = 26797
    historical = assert(output.Resolve(spellcloth))
    assert(historical.outputMin == 2 and historical.outputMax == 2
        and historical.spellclothEncounter and not historical.sideOutputItemIDs)
    assert(not output.Resolve(spellcloth, {foreign = true}))
end
for _, pin in ipairs({
    {"anniversary", "2.5.6", 70578}, {"anniversary", "3.4.5", 63697}, {"classic", "3.4.3", 54262},
    {"classic", "3.4.5", 63698}, {"classic", "4.4.2", 60895}, {"era", "1.15.9", 70576},
}) do
    client(pin[1], pin[2], pin[3])
    assert(not legacy.GetSpellclothEncounter(spellcloth))
end

local epicGems = {
    {66658, 36931}, {66659, 36919}, {66660, 36922}, {66662, 36928}, {66663, 36925}, {66664, 36934},
}
activeQuest = true
objectives = {{finished = false, numFulfilled = 2, numRequired = 5}}
activeMastery = 28672
for _, pin in ipairs({{"3.4.3", 54261}, {"3.4.5", 63697}}) do
    output = client("classic", pin[1], pin[2])
    for _, ids in ipairs(epicGems) do
        local row = recipe(171, ids[1], ids[2])
        questReads = 0
        local profile = assert(output.Resolve(row))
        local quest = assert(profile.wrathEpicGemQuest)
        assert(quest.questID == 14151 and quest.recipeID == ids[1] and quest.itemID == ids[2] and questReads == 0)
        assert(profile.outputMin == 1 and profile.outputMax == 1 and profile.bonusPossible
            and profile.masterySpellID == 28672 and not profile.sideOutputItemIDs,
            "The exact item base and mastery can coexist without counting the quest objective")
        local own = output.BonusText(profile, true)
        if ids[1] == 66659 then
            assert(quest.kind == "reward" and questReads == 0 and own:find(FC.L.craftOutputCardinalRubyReward, 1, true))
        else
            assert(quest.kind == "credit" and questReads == 1 and own:find(FC.L.craftOutputCardinalRubyQuest, 1, true))
            local remote = output.BonusText(profile, false)
            assert(questReads == 1 and (not remote or not remote:find(FC.L.craftOutputCardinalRubyQuest, 1, true)))
        end
        row.yield, row.yieldMax = 2, 2
        assert(output.Resolve(row).outputMin == 2, "Native inventory quantities retain precedence")
    end
end
local ametrine = recipe(171, 66658, 36931)
local profile = assert(output.Resolve(ametrine))
for _, state in ipairs({{}, {{finished = true, numRequired = 5, numFulfilled = 5}},
    {{finished = false, numRequired = 5, numFulfilled = 5}}, {{finished = false, numRequired = 4, numFulfilled = 2}}}) do
    objectives = state
    local note = output.BonusText(profile, true)
    assert(not note or not note:find(FC.L.craftOutputCardinalRubyQuest, 1, true))
end
objectives, activeQuest = {{finished = false, numRequired = 5, numFulfilled = 2}}, false
assert(not legacy.HasIncompleteCardinalRubyQuest())
activeQuest = true
for _, row in ipairs({recipe(755, 66658, 36931), recipe(171, 66658, 36919), recipe(171, 66661, 36919),
    {legacy = true, id = 66658, professionId = 171, outputItemID = 36931}}) do
    assert(not legacy.GetWrathEpicGemQuestOutput(row) and not output.ReadVerifiedStockYield(row))
end
for _, pin in ipairs({{"anniversary", "2.5.6", 70577}, {"anniversary", "3.4.5", 63697},
    {"classic", "3.4.5", 63698}, {"classic", "4.4.2", 60895}}) do
    output = client(pin[1], pin[2], pin[3])
    assert(not legacy.GetWrathEpicGemQuestOutput(ametrine) and not output.ReadVerifiedStockYield(ametrine)
        and not legacy.HasIncompleteCardinalRubyQuest())
end

print("Anniversary and historical Wrath Spellcloth encounter and epic gem yields passed")
