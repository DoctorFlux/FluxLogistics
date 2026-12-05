local function client(flavor, version)
    GetBuildInfo = function() return version, "1", "fixture", 1 end
    local FC = {target = flavor, enchantingTarget = flavor}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputCooking", "CraftOutputLegacy", "CraftOutputRanks", "CraftOutputModern"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
    end
    return FC
end

do
    local priorBuildInfo, priorTradeSkillUI = GetBuildInfo, C_TradeSkillUI
    local foreverFirstAid = client("forever", "1.60.1")
    local build, nativeLearned, wrongSpell = "71139", true, false
    GetBuildInfo = function() return "1.60.1", build end
    C_TradeSkillUI = {GetRecipeInfo = function(id)
        return {recipeID = wrongSpell and id + 1 or id, learned = nativeLearned}
    end}

    local output = foreverFirstAid.CraftOutput
    local recipe = {professionId = 129, professionSkillLineID = 2942, outputKind = "item", learned = true}
    for _, row in ipairs({
        {3275, 1251}, {3276, 2581}, {3277, 3530}, {3278, 3531}, {7928, 6450}, {7929, 6451},
        {10840, 8544}, {10841, 8545}, {18629, 14529}, {18630, 14530}, {470349, 232433},
        {1244431, 118}, {1244432, 858}, {1244433, 929}, {1244434, 1710}, {1244435, 3928}, {1244436, 13446},
        {1259347, 255720}, {1259348, 255721}, {1259349, 255722},
        {1230117, 279968}, {1262996, 279940}, {1263001, 279951},
    }) do
        recipe.recipeID, recipe.outputItemID = row[1], row[2]
        local profile = assert(output.Resolve(recipe))
        assert(profile.baseOutputMin == 1 and profile.baseOutputMax == 1 and profile.outputMin == 1
            and profile.outputMax == 1 and not profile.bonusPossible, "the exact First Aid recipe produces one item")
    end

    recipe.recipeID, recipe.outputItemID = 1244436, 13446
    nativeLearned = false
    assert(not output.Resolve(recipe), "a saved learned flag cannot replace the exact live learned First Aid recipe")
    nativeLearned, wrongSpell = true, true
    assert(not output.Resolve(recipe), "a different reported spell cannot confirm one's learned recipe")
    wrongSpell, recipe.professionId = false, 171
    assert(not output.Resolve(recipe), "Forever's healing potion fallback belongs to First Aid")
    recipe.professionId, recipe.outputItemID = 129, 3928
    assert(not output.Resolve(recipe), "a different potion cannot supply the missing native quantity")
    recipe.outputItemID, recipe.recipeID = 13446, nil
    assert(not output.Resolve(recipe), "the product cannot substitute for the learned spell identity")
    recipe.recipeID, build = 1244436, "71140"
    assert(not output.Resolve(recipe), "the First Aid stock fallback uses the exact audited build")
    build, recipe.baseOutputMin = "71139", 2
    assert(output.Resolve(recipe).baseOutputMin == 2, "a known native quantity stays authoritative")
    C_TradeSkillUI, GetBuildInfo = priorTradeSkillUI, priorBuildInfo
end

local learned = {}
IsSpellKnown = function(id) return learned[id] == true end
local tbc = client("anniversary", "2.5.6")
local spellcloth = {outputKind = "item", legacy = true, legacySpellID = 31373, outputItemID = 24271,
    professionId = 197, baseOutputMin = 1, baseOutputMax = 1}
assert(tbc.CraftOutput.Resolve(spellcloth).outputMin == 1)
local masteryOutput = tbc.CraftOutput.GetGuaranteedMasteryOutput
assert(masteryOutput(spellcloth).masteryActive == false and masteryOutput(spellcloth).outputMin == 1)
learned[26797] = true
local double = tbc.CraftOutput.Resolve(spellcloth)
assert(double.outputMin == 2 and double.possibleOutputMax == 2 and double.masterySpellID == 26797)
assert(tbc.CraftOutput.Resolve(spellcloth, {foreign = true}).outputMin == 1)
spellcloth.baseOutputMin, spellcloth.baseOutputMax = 2, 2
local alreadyAdjusted = tbc.CraftOutput.Resolve(spellcloth)
assert(alreadyAdjusted.outputMin == 2 and alreadyAdjusted.baseOutputMin == 1, "do not double the native result again")
assert(masteryOutput(spellcloth).outputMin == 2 and masteryOutput(spellcloth).masterySpellID == 26797)
local knownSpell = IsSpellKnown
IsSpellKnown = nil
assert(not masteryOutput(spellcloth), "an unavailable spellbook cannot prove a closed profession's guarantee")
IsSpellKnown = knownSpell
spellcloth.professionId = 165
assert(not masteryOutput(spellcloth), "the exact item and spell still require the matching profession")
do
    local linkless = {legacy = true, outputKind = "item", outputItemID = 24271, baseOutputMin = 1, baseOutputMax = 1}
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 1, "A linkless row requires a verified Tailoring profession")
    linkless.professionSkillLineID = 197
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 2)
    linkless.professionId = 165
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 1, "An unrelated profession cannot gain Tailoring mastery")
    linkless.professionId, linkless.professionSkillLineID = 197, 165
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 1)

    assert(loadfile("FluxCraft/Clients.lua"))("FluxLogistics", tbc)
    local originalBook = C_SpellBook
    C_SpellBook = {FindBaseSpellByID = function(id) return id == 12180 and 3908 or id end}
    linkless.professionId, linkless.professionSkillLineID = 12180, nil
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 2, "A verified Artisan Tailoring opener identifies a linkless row")
    linkless.professionSkillLineID = 197
    assert(tbc.CraftOutput.Resolve(linkless).outputMin == 2)
    C_SpellBook = originalBook
    tbc.Clients = nil
end
spellcloth.baseOutputMin, spellcloth.baseOutputMax = 1, 1
assert(tbc.CraftOutput.Resolve(spellcloth).outputMin == 1, "The exact spell cannot override conflicting profession identity")
spellcloth.professionId = 197
local mists = client("classic", "5.5.4")
spellcloth.baseOutputMin, spellcloth.baseOutputMax = 1, 1
assert(mists.CraftOutput.Resolve(spellcloth).outputMin == 1, "respect removal of the tailoring bonus")
assert(not mists.CraftOutput.GetGuaranteedMasteryOutput(spellcloth))
local wrath = client("classic", "3.4.3")
assert(wrath.CraftOutput.Resolve({legacySpellID = 56003, outputItemID = 41595, yield = 1}).outputMin == 2)

do
    local previousBuild, previousKnown = GetBuildInfo, IsSpellKnown
    local activeMastery
    IsSpellKnown = function(id) return id == activeMastery end
    local cloth = {
        {26751, 21845, 26798}, {31373, 24271, 26797}, {36686, 24272, 26801},
        {56001, 41594, 26798}, {56002, 41593, 26801}, {56003, 41595, 26797},
    }
    for _, pin in ipairs({{"anniversary", "2.5.6", "70577", 3}, {"classic", "3.4.3", "54261", 6},
        {"classic", "3.4.5", "63697", 6}}) do
        local output = client(pin[1], pin[2]).CraftOutput
        GetBuildInfo = function() return pin[2], pin[3] end
        for index, row in ipairs(cloth) do
            local recipe = {legacy = true, legacySpellID = row[1], outputItemID = row[2], professionId = 197}
            activeMastery = row[3]
            local profile = output.GetGuaranteedMasteryOutput(recipe)
            if index <= pin[4] then
                assert(profile and profile.baseOutputMin == 1 and profile.outputMin == 2 and profile.possibleOutputMax == 2)
                activeMastery = nil
                assert(output.Resolve(recipe).outputMin == 1 and not output.Resolve(recipe).masteryActive)
                assert(not output.Resolve(recipe, {foreign = true}), "The recovery stays in the owned profession")
                recipe.baseOutputMax = 2
                assert(not output.Resolve(recipe), "A partial native tuple cannot use the stock fallback")
                recipe.baseOutputMax, recipe.professionId = nil, 165
                assert(not output.Resolve(recipe), "The exact recipe also requires its correct profession")
            else
                assert(not profile, "Northrend cloth needs its corresponding audited client")
            end
        end
    end
    GetBuildInfo, IsSpellKnown = previousBuild, previousKnown
end

local seasonID, completed = 2, {}
C_Seasons = {GetActiveSeason = function() return seasonID end}
C_QuestLog = {IsQuestFlaggedCompleted = function(id) return completed[id] == true end}
local subclasses = {[13510] = 0, [233964] = 0, [13446] = 0, [13452] = 0, [3824] = 5}
C_Item = {GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 0, subclasses[id] end}
local era = client("era", "1.15.9")
local seasonMasteryOutput = era.CraftOutput.GetGuaranteedMasteryOutput
local function alchemy(output, spell, quantity)
    return {outputKind = "item", legacy = true, legacySpellID = spell, outputItemID = output,
        professionId = 171, baseOutputMin = quantity or 1, baseOutputMax = quantity or 1}
end
local flask, potion, elixir, oil, transmute = alchemy(13510, 17635), alchemy(13446, 17556),
    alchemy(13452, 17571), alchemy(3824, 3451), alchemy(12360, 17187)
assert(era.CraftOutput.Resolve(flask).outputMin == 1)
completed[82090] = true
local flaskOutput = era.CraftOutput.Resolve(flask)
assert(flaskOutput.outputMin == 2 and flaskOutput.possibleOutputMax == 5 and flaskOutput.masteryQuestID == 82090)
assert(era.CraftOutput.SpecializationText(flaskOutput) == "Mixology active")
assert(era.CraftOutput.SpecializationText(flaskOutput, true) == "Last recorded: Mixology active")
assert(era.CraftOutput.SpecializationText(era.CraftOutput.Resolve(transmute)) == "Transmutation Mastery inactive")
assert(era.CraftOutput.Resolve(alchemy(233964)).possibleOutputMax == 5, "AQ flask IDs cover legacy generic items")
flask.baseOutputMin, flask.baseOutputMax = 2, 2
assert(era.CraftOutput.Resolve(flask).outputMin == 2 and era.CraftOutput.Resolve(flask).possibleOutputMax == 5)
assert(era.CraftOutput.Resolve(potion).outputMin == 2 and era.CraftOutput.Resolve(elixir).outputMin == 2)
assert(era.CraftOutput.Resolve(oil).outputMin == 1 and era.CraftOutput.Resolve(transmute).outputMin == 1)
completed[82089] = true
assert(era.CraftOutput.Resolve(transmute).outputMin == 2 and era.CraftOutput.Resolve(transmute).masteryQuestID == 82089)
assert(era.CraftOutput.Resolve(alchemy(12360)).outputMin == 2, "Arcanite without a legacy recipe link")
assert(era.CraftOutput.Resolve(alchemy(7068, nil, 3)).outputMin == 4, "Elemental Fire has a three-item base")
assert(seasonMasteryOutput(flask).possibleOutputMax == 5)
local adjustedPotion = alchemy(241650, 1231583, 3)
adjustedPotion.baseOutputMax = 5
local adjusted = seasonMasteryOutput(adjustedPotion)
assert(adjusted.baseOutputMin == 2 and adjusted.baseOutputMax == 4 and adjusted.outputMin == 3 and adjusted.outputMax == 5)
completed[82090] = nil
local inactive = seasonMasteryOutput(adjustedPotion)
assert(inactive.masteryActive == false and inactive.outputMin == 2 and inactive.outputMax == 4,
    "an audited native range can lose the permanent bonus while the profession is closed")
local questComplete = C_QuestLog.IsQuestFlaggedCompleted
C_QuestLog.IsQuestFlaggedCompleted = nil
assert(not seasonMasteryOutput(adjustedPotion), "an unreadable quest cannot confirm an inactive mastery")
C_QuestLog.IsQuestFlaggedCompleted = questComplete
completed[82090] = true
adjustedPotion.baseOutputMax = 6
assert(not seasonMasteryOutput(adjustedPotion), "an unrecognized native quantity does not prove a guaranteed SoD yield")
seasonID = nil
assert(era.CraftOutput.Resolve(potion).outputMin == 1 and era.CraftOutput.Resolve(transmute).outputMin == 1)
learned[28675] = true
local random = tbc.CraftOutput.Resolve(potion)
assert(random.outputMin == 1 and random.bonusPossible == true and random.masterySpellID == 28675)
assert(not masteryOutput(potion), "a chance-based mastery provides no portable guaranteed-yield evidence")
assert(not tbc.CraftOutput.Resolve(oil).bonusPossible)
learned[28672] = true
local might = alchemy(23571)
might.recipeID = 62 -- The legacy inventory cache may carry the row as its recipe ID.
local linkless = tbc.CraftOutput.Resolve(might)
assert(linkless.masterySpellID == 28672 and linkless.bonusPossible == true and linkless.outputMin == 1)
might.legacySpellID = 123456
assert(not tbc.CraftOutput.Resolve(might).bonusPossible, "the fallback never overrides an exact different spell")
local function linklessTransmute(itemID, profession, quantity)
    local recipe = alchemy(itemID, nil, quantity)
    recipe.recipeID, recipe.professionId = 62, profession
    return recipe
end
for _, example in ipairs({
    {tbc, 3577, 28596, 1}, -- Gold / Master Alchemy opener
    {tbc, 21884, 28596, 1}, -- Primal Fire
    {tbc, 25867, 28596, 1}, -- Earthstorm Diamond
    {wrath, 35627, 51304, 1}, -- Eternal Shadow
    {wrath, 41163, 51304, 1}, -- Titanium
    {mists, 52303, 105206, 2}, -- Shadowspirit Diamond
    {mists, 51950, 105206, 3}, -- Pyrium Bar
    {mists, 72104, 105206, 1}, -- Living Steel and Riddle of Steel
    {mists, 76132, 105206, 1}, -- Primal Diamond
}) do
    local output = example[1].CraftOutput.Resolve(linklessTransmute(example[2], example[3], example[4]))
    assert(output.masterySpellID == 28672 and output.bonusPossible == true and output.outputMin == example[4]
        and output.possibleOutputMax == nil, "linkless stock recipes keep native floor and resolve the crafter's proc")
end
assert(not tbc.CraftOutput.Resolve(linklessTransmute(72104, 28596, 1)).bonusPossible)
assert(not mists.CraftOutput.Resolve(linklessTransmute(72095, 186, 1)).bonusPossible, "Mining also makes Trillium")
assert(not mists.CraftOutput.Resolve(linklessTransmute(76132, 755, 1)).bonusPossible, "Jewelcrafting also makes Primal Diamond")
assert(not tbc.CraftOutput.Resolve(alchemy(25868, 32765)).bonusPossible, "the spell and created item must agree")
assert(not wrath.CraftOutput.Resolve(alchemy(35624, 53778)).bonusPossible, "Lay on Hands does not create an item")
assert(mists.CraftOutput.Resolve(alchemy(76092, 114782)).masterySpellID == 28675, "Potion of Focus uses Potion Master")
local livingElements = alchemy(54464, 78866)
assert(not mists.CraftOutput.Resolve(livingElements), "the nominal placeholder has no fixed item yield")
local liveMap
C_Map = {GetBestMapForUnit = function(unit) assert(unit == "player"); return liveMap end}
for mapID, expected in pairs({[198] = 52325, [201] = 52326, [203] = 52326, [204] = 52326, [205] = 52326,
    [207] = 52327, [249] = 52328}) do
    liveMap = mapID
    local route = assert(mists.CraftOutput.GetVariableOutput(livingElements))
    assert(route.itemID == expected and route.masteryActive and route.bonusPossible and not route.outputMin)
end
liveMap = 1527
local route = assert(mists.CraftOutput.GetVariableOutput(livingElements))
assert(not route.itemID and #route.candidateItemIDs == 4, "phased Uldum has no verified fixed output")
assert(mists.CraftOutput.VariableOutputText(route):find("Volatile Earth", 1, true))
assert(not mists.CraftOutput.GetVariableOutput(livingElements, {foreign = true}))
assert(not mists.CraftOutput.GetVariableOutput(alchemy(54464, 75183)))
assert(not mists.CraftOutput.GetVariableOutput(alchemy(54464, nil)))
assert(not mists.CraftOutput.GetVariableOutput({recipeID = 78866, professionId = 202}))
assert(not mists.CraftOutput.GetVariableOutput({recipeID = 78866, legacy = true, professionId = 171}))
local noNominal = {recipeID = 78866, professionId = 171, outputKind = "special"}
assert(mists.CraftOutput.GetVariableOutput(noNominal).masteryActive)
mists.state = {characterKey = "main"}
noNominal.characterKey = "alt"
assert(not mists.CraftOutput.GetVariableOutput(noNominal))
noNominal.characterKey = nil
assert(not mists.CraftOutput.Resolve(linklessTransmute(54464, 171)).bonusPossible, "never match a random-output placeholder")
learned[28672] = nil
assert(mists.CraftOutput.GetVariableOutput(noNominal).masteryActive == false)
local inactiveTransmute = mists.CraftOutput.Resolve(linklessTransmute(72104, 105206))
assert(inactiveTransmute.outputMin == 1 and inactiveTransmute.bonusKnown and inactiveTransmute.masteryActive == false)
learned[28672] = true

local forever = client("forever", "1.60.1")
local chefRank, chefEntries, chefStaged = 3, {136850}, false
C_Traits = {
    GetConfigIDByTreeID = function(tree) assert(tree == 1187); return 42 end,
    GetNodeInfo = function(config, node)
        assert(config == 42)
        return {ID = node, activeRank = chefRank, entryIDsWithCommittedRanks = chefEntries}
    end,
    ConfigHasStagedChanges = function() return chefStaged end,
}
local food = {outputKind = "item", outputItemID = 6887, recipeID = 18238, professionId = 185,
    baseOutputMin = 2, baseOutputMax = 2}
local chef = forever.CraftOutput.Resolve(food)
assert(chef.outputMin == 2 and chef.possibleOutputMax == 3 and chef.chance == 0.3)
chefRank, chefEntries = 0, {}
assert(forever.CraftOutput.Resolve(food).possibleOutputMax == 2)
for _, bad in ipairs({{3, {136849}}, {3, {136850, 136849}}, {0, {136850}}, {6, {136850}}, {2.5, {136850}}}) do
    chefRank, chefEntries = bad[1], bad[2]
    local unknown = assert(forever.CraftOutput.Resolve(food))
    assert(unknown.outputMin == 2 and unknown.masteryActive == nil and unknown.bonusKnown == false
        and not unknown.possibleOutputMax and not unknown.chance, "invalid Master Chef evidence keeps only the base forecast")
end
chefRank, chefEntries, chefStaged = 0, {136850}, true
local stagedChef = assert(forever.CraftOutput.Resolve(food))
assert(stagedChef.masteryActive and stagedChef.possibleOutputMax == 3 and not stagedChef.chance,
    "an exact committed entry stays active while a staged rank cannot establish the chance")
chefRank, chefEntries, chefStaged = 0, {}, false

do
    local oldTraits, oldFactions, oldConstants = C_Traits, C_MajorFactions, Constants
    local factionID, trackLevel = 2802, 0
    local locked = {factionID = factionID, isUnlocked = false, renownLevel = 0}
    local track, config = locked, nil
    Constants = {LegacyConsts = {LEGACY_TREE_PROFESSIONS_ID = 1187, LEGACY_REWARD_TRACK_FACTION_ID = factionID}}
    C_Traits = {
        GetConfigIDByTreeID = function(id) assert(id == 1187); return config end,
        GetNodeInfo = function() return nil end,
    }
    C_MajorFactions = {
        GetMajorFactionData = function(id) assert(id == factionID); return track end,
        GetCurrentRenownLevel = function(id) assert(id == factionID); return trackLevel end,
    }
    local inactive = assert(forever.CraftOutput.Resolve(food))
    assert(inactive.masteryActive == false and inactive.bonusKnown == true
        and inactive.possibleOutputMax == inactive.outputMin,
        "a verified locked Legacy track establishes inactive Master Chef and the stock maximum")
    local function expectUnknown()
        local profile = assert(forever.CraftOutput.Resolve(food))
        assert(profile.masteryActive == nil and profile.bonusKnown == false and not profile.possibleOutputMax)
    end
    track = nil
    expectUnknown()
    track = {factionID = 2803, isUnlocked = false, renownLevel = 0}
    expectUnknown()
    track = {factionID = factionID, isUnlocked = true, renownLevel = 0}
    expectUnknown()
    track, trackLevel = locked, 1
    expectUnknown()
    trackLevel, config = 0, 42
    expectUnknown()
    C_Traits, C_MajorFactions, Constants = oldTraits, oldFactions, oldConstants
end

local retail = client("retail", "12.1.7")
local readRetail = retail.CraftOutputModern.Read
retail.CraftOutputModern.Read = function()
    return {source = "multicraft", chance = 0.125, bonusKnown = true, extraMin = 1,
        bonusUnitsModifiers = {{kind = "finishing-reagent", itemID = 222512, factor = 0.1875},
            {kind = "profession-perk", perkID = 1, factor = 0.5}}}
end
C_Item.GetItemNameByID = function(id) if id == 222512 then return "Adjustable Framework" end end
local retailOutput = retail.CraftOutput.Resolve({recipeID = 1, outputItemID = 1, baseOutputMin = 2})
local retailTooltip = retail.CraftOutput.BonusText(retailOutput)
assert(retailOutput.outputMin == 2 and retailOutput.possibleOutputMax == nil and retailOutput.chance == 0.125)
assert(retailTooltip:find("Adjustable Framework adds 18.75%", 1, true)
    and retailTooltip:find("Profession perk adds 50%", 1, true), "bonus quantity modifiers stay independent of chance")
retail.CraftOutputModern.Read = readRetail

C_CurrencyInfo = {GetCurrencyInfo = function(id) if id == 3050 then return {name = "Profession Knowledge"} end end}
local formatReceipt, labels = retail.CraftOutput.ObservationText, retail.L
local recorded = "Last recorded craft: 4 produced"
assert(formatReceipt({quantity = 4}) == recorded, "Older receipts keep their existing main line")
local outputs = {
    {kind = "item", id = 222512, quantity = 5},
    {kind = "currency", id = 3050, quantity = 7, firstCraftReward = true},
    {kind = "item", id = 808, quantity = 1},
    {kind = "currency", id = 808, quantity = 2},
    {kind = "item", id = 222512, quantity = 0},
    {kind = "unknown", id = 222512, quantity = 9},
}
assert(formatReceipt({quantity = 4, outputs = outputs}) == table.concat({recorded, "Additional outputs",
    "5 × Adjustable Framework", "7 × Profession Knowledge (first craft reward)",
    labels.craftOutputResultRow:format(1, labels.item:format(808)), "2 × Currency 808"}, "\n"),
    "Supplemental rows identify their rewards independently and keep the main yield unchanged")
assert(formatReceipt({quantity = 4, outputs = {{kind = "currency", id = 3050, quantity = -7}}}) == recorded)
assert(formatReceipt({outputs = outputs}) == nil, "A personal observation requires a confirmed main quantity")
local total, base, extra = retail.CraftOutput.CraftResultCounts({quantity = 2, multicraft = 3})
assert(total == 5 and base == 2 and extra == 3)
total, base, extra = retail.CraftOutput.CraftResultCounts({quantity = 4})
assert(total == 4 and base == 4 and extra == nil)
total, base, extra = retail.CraftOutput.CraftResultCounts({quantity = 4, multicraft = 0})
assert(total == 4 and base == 4 and extra == 0)
assert(not retail.CraftOutput.CraftResultCounts({quantity = 2, multicraft = -1}))
assert(not retail.CraftOutput.CraftResultCounts({quantity = 0, multicraft = 3}))
assert(not retail.CraftOutput.CraftResultCounts({quantity = 2, multicraft = "3"}))
local receiptWithSkill = formatReceipt({quantity = 8, baseQuantity = 4, multicraft = 4,
    skill = {skillLineID = 2908, rank = 44, maxRank = 100, effectiveSkill = 50}, outputs = outputs})
assert(receiptWithSkill:find("4 from the craft and 4 extra from Multicraft", 1, true)
    and receiptWithSkill:find("Cooking skill at that craft: 44/100", 1, true)
    and receiptWithSkill:find("Recipe skill at that craft: 50", 1, true)
    and receiptWithSkill:find("Additional outputs", 1, true))

C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
    if id == 1226171 then return {professionID = 2908, parentProfessionID = 185, skillLevel = 73, maxSkillLevel = 100} end
end}
local servings = retail.CraftOutput.Resolve({recipeID = 1226171, outputItemID = 242275, baseOutputMin = 2, baseOutputMax = 2},
    {skipModern = true})
assert(servings.outputMin == 2 and servings.skillOutput.rank == 73 and not servings.possibleOutputMax)
assert(retail.CraftOutput.BonusText(servings):find(retail.L.craftOutputCookingScaled, 1, true))
assert(retail.CraftOutput.BonusText(servings):find("Cooking skill: 73/100", 1, true))

for spellID, itemID in pairs({[168042] = 108996, [178242] = 111366, [178240] = 112377, [171713] = 110611}) do
    local replacement = {recipeID = spellID, outputItemID = itemID, baseOutputMin = 1}
    local resolved = retail.CraftOutput.Resolve(replacement, {skipModern = true})
    assert(resolved.outputMin == 10 and resolved.source == "skill")
    replacement.outputItemID = 123
    assert(retail.CraftOutput.Resolve(replacement, {skipModern = true}).outputMin == 1)
end

_G.FluxCraft = era
dofile("FluxCraft/Planner.lua")
dofile("FluxCraft/Pricing.lua")
local observed = {id = 17635, professionId = 171, outputKind = "item", outputItemID = 13510,
    yield = flaskOutput.outputMin, yieldMax = flaskOutput.possibleOutputMax, outputProfile = flaskOutput,
    learned = true, completeness = "complete", reagents = {{itemID = 8846, quantity = 2}}, characterKey = "player"}
local plan = era.Planner.Preview({rootRecipeId = observed.id, quantity = 5, characterKey = "player",
    catalog = {recipesById = {[observed.id] = observed}, byOutput = {[observed.outputItemID] = {observed.id}}},
    inventory = {[8846] = 12}})
assert(plan.tasks[1].executions == 3 and plan.summary.output == 6 and plan.tasks[1].inputs[1].quantity == 6,
    "guaranteed output sizes both the craft and materials even when five may drop from one flask craft")
local price = era.Pricing.Project({rootItemID = observed.outputItemID,
    summary = {output = observed.yield, executions = 1, fullValue = 120, valueKnown = true}},
    {saleQuote = {itemID = observed.outputItemID, unitPrice = 100, source = "fixture", unit = "item"},
        outputProfile = flaskOutput})
assert(price.costPerOutput == 60 and price.estimatedProfit == 70 and not price.expected,
    "the guaranteed units drive profit when only the flask cap is known")

do
    local pricing = era.Pricing
    local cooking = {rootItemID = 6887,
        summary = {executions = 2, output = 4, requested = 3, fullValue = 100, valueKnown = true}}
    local quote = {itemID = 6887, unitPrice = 100, source = "fixture", unit = "item"}
    local cooked = pricing.Project(cooking, {saleQuote = quote, outputProfile = chef})
    assert(cooked.costPerOutput == 25 and cooked.saleAssumptions.quantity == 3 and cooked.estimatedProfit == 185)
    assert(math.abs(cooked.expected.output - 4.6) < 0.0001
        and math.abs(cooked.expected.costPerOutput - 100 / 4.6) < 0.0001
        and math.abs(cooked.expected.profit - 337) < 0.0001,
        "two Master Chef casts value 4.6 items on average, with the guaranteed order and fee math preserved")
    assert(pricing.ExpectedOutputText(cooked):find(era.L.planExpectedOutput:format(4.6), 1, true)
        and not pricing.ExpectedOutputText(cooked, false):find("Average profit", 1, true))
    local noQuote = pricing.Project(cooking, {outputProfile = chef})
    assert(noQuote.expected.costPerOutput and noQuote.expected.profit == nil,
        "an unavailable sale quote leaves bonus-aware profit unavailable")
    assert(not pricing.Project(cooking, {saleQuote = quote, outputProfile = retailOutput}).expected,
        "a chance without a verified extra quantity does not establish an average")
    cooking.summary.output = 5
    assert(not pricing.Project(cooking, {saleQuote = quote, outputProfile = chef}).expected,
        "predicted crafts must account for the entire manufactured output")

    local previousMarket = era.MarketAdapter
    local materialPrice, resultQuote = 25
    local resultLink = "|Hitem:6887::::::::|h[Spotted Yellowtail]|h"
    era.MarketAdapter = {GetQuote = function(item, identity)
        if item == 4603 and materialPrice then return {itemID = item, unitPrice = materialPrice} end
        if item == 6887 then
            assert(identity.itemLink == resultLink and identity.requireExact == true)
            return resultQuote
        end
    end}
    local selected = {itemID = 6887, hyperlink = resultLink, qualityGuaranteed = true,
        outputMin = 2, profile = chef, reagents = {{itemID = 4603, quantity = 2}}}
    local selectedSummary, selectedProjection = pricing.GetSelectedCraftProjection(selected)
    assert(selectedSummary.output == 2 and selectedSummary.fullValue == 50 and selectedProjection.costPerOutput == 25)
    assert(math.abs(selectedProjection.expected.output - 2.3) < 0.0001
        and math.abs(selectedProjection.expected.costPerOutput - 50 / 2.3) < 0.0001
        and selectedProjection.expected.profit == nil and not selectedProjection.saleAssumptions,
        "A known selected-craft output and material cost survive missing sale data")
    resultQuote = {itemID = 6887, unitPrice = 100, itemLink = resultLink, variantExact = false}
    local _, imprecise = pricing.GetSelectedCraftProjection(selected)
    assert(imprecise.expected.costPerOutput and not imprecise.estimatedProfit and not imprecise.expected.profit)
    resultQuote.variantExact = true
    local _, quoted = pricing.GetSelectedCraftProjection(selected)
    assert(quoted.saleAssumptions.quantity == 2 and quoted.estimatedProfit == 140
        and math.abs(quoted.expected.profit - 168.5) < 0.0001)
    materialPrice, selected.qualityGuaranteed = nil, false
    local _, incomplete = pricing.GetSelectedCraftProjection(selected)
    assert(incomplete.expected.output == 2.3 and not incomplete.expected.costPerOutput and not incomplete.expected.profit)
    era.MarketAdapter = previousMarket
end

local seasonCrafts = {
    alchemy(12360, 17187),
    {legacy = true, legacySpellID = 18560, professionId = 197, outputItemID = 14342, yield = 1},
    {legacy = true, legacySpellID = 19047, professionId = 165, outputItemID = 15407, yield = 1},
}
local skill = {[171] = 300, [197] = 300, [165] = 299}
local masterySeason = client("era", "1.14.3")
masterySeason.Clients = {GetClassicProfessionRank = function(id) return skill[id] end}
seasonID = 1
UnitLevel = function() return 35 end
local seasonalOutput = masterySeason.CraftOutput
for i, recipe in ipairs(seasonCrafts) do
    local result = seasonalOutput.Resolve(recipe)
    assert(result.outputMin == 1 and result.requiredSkill == 300 and result.bonusKnown == true)
    assert((result.bonusPossible == true) == (i <= 2))
    assert(result.possibleOutputMax == (i == 3 and 1 or nil))
end
assert(seasonalOutput.Resolve(flask).bonusPossible, "the AQ patch dropped the character-level restriction")
assert(seasonalOutput.BonusText(seasonalOutput.Resolve(seasonCrafts[3])):find("Reach 300", 1, true))
skill[165] = nil
assert(seasonalOutput.Resolve(seasonCrafts[3]).bonusKnown == false, "unknown profession rank remains unverified")
assert(not seasonalOutput.Resolve(seasonCrafts[1], {foreign = true}).bonusPossible)
assert(not seasonalOutput.Resolve({legacySpellID = 18560, professionId = 165, outputItemID = 14342, yield = 1}).source)
assert(seasonalOutput.Resolve({legacy = true, recipeID = 7, professionId = 197, outputItemID = 14342, yield = 1}).bonusPossible)
assert(not seasonalOutput.Resolve({legacy = true, legacySpellID = 7, professionId = 197, outputItemID = 14342, yield = 1}).source)

GetBuildInfo = function() return "1.14.2", "42214" end
assert(not seasonalOutput.Resolve(potion).bonusPossible and seasonalOutput.Resolve(potion).requiredLevel == 60)
UnitLevel = function() return 60 end
assert(seasonalOutput.Resolve(potion).bonusPossible and not seasonalOutput.Resolve(seasonCrafts[2]).bonusPossible)
GetBuildInfo = function() return "1.14.2", "42000" end
assert(not seasonalOutput.Resolve(potion).source, "an earlier 1.14.2 build predates the confirmed buff")

seasonID = 2
GetBuildInfo = function() return "1.15.9", "70576" end
for i = 2, 3 do
    local result = era.CraftOutput.Resolve(seasonCrafts[i])
    assert(result.outputMin == 1 and result.bonusPossible and result.bonusKnown == false and not result.possibleOutputMax)
    assert(era.CraftOutput.BonusText(result):find("Season of Discovery", 1, true))
end
seasonID = 11 -- Fresh Era is a different ruleset.
assert(not era.CraftOutput.Resolve(seasonCrafts[2]).bonusPossible)
seasonID = nil

GetBuildInfo = function() return "1.60.1", "71139" end
assert(forever.CraftOutput.Resolve(seasonCrafts[3]).outputMin == 2)
seasonCrafts[3].yield = 2
assert(forever.CraftOutput.Resolve(seasonCrafts[3]).outputMin == 2, "preserve a native count that already includes two")
assert(forever.CraftOutput.Resolve(seasonCrafts[2]).outputMin == 1)

GetBuildInfo = function() return "12.1.7", "71138" end
for _, example in ipairs({{156587, 108996, 113261, 113262, 2480, 171, 8}, {168835, 111556, 113262, 113264, 2535, 197, 8},
    {169080, 111366, 113261, 113264, 2501, 202, 4}, {169081, 112377, 113262, 113263, 2509, 773, 4},
    {170700, 115524, 113263, 113264, 2519, 755, 8}, {171391, 110611, 113263, 113262, 2527, 165, 8},
    {171690, 108257, 113261, 113263, 2472, 164, 8}, {178241, 113588, 113264, 113261, nil, nil, 1}}) do
    local recipeID, itemID, sideOne, sideTwo, child, parent, floor = (table.unpack or unpack)(example, 1, 7)
    C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
        assert(id == recipeID)
        return {professionID = child, parentProfessionID = parent, skillLevel = 42, maxSkillLevel = 100}
    end}
    local recipe = {recipeID = recipeID, outputItemID = itemID, yield = 1}
    local profile = retail.CraftOutput.Resolve(recipe, {skipModern = true})
    assert(profile.sideOutputItemIDs[1] == sideOne and profile.sideOutputItemIDs[2] == sideTwo and profile.outputMin == floor)
    local bonus = retail.CraftOutput.BonusText(profile)
    assert(bonus:find("Possible additional items: Sorcerous", 1, true))
    if child then
        assert(profile.materialSkill.rank == 42 and profile.materialSkill.maxRank == 100
            and profile.materialSkill.skillLineID == child and not profile.possibleOutputMax and not profile.skillOutput)
        assert(bonus:find(retail.L.craftOutputDraenorRank:format(42, 100), 1, true))
        assert(not retail.CraftOutput.Resolve(recipe, {foreign = true}).materialSkill)
    else
        assert(not profile.materialSkill and profile.possibleOutputMax == 1)
    end
end
assert(not retail.CraftOutput.Resolve({recipeID = 9999, outputItemID = 113588, yield = 1}, {skipModern = true}).sideOutputItemIDs)
local resolveSkill = retail.CraftOutput.GetSkillOutput
assert(not resolveSkill(178242, 111366), "a fixed recipe with the same item does not scale with skill")
assert(not resolveSkill(169080, 112377), "matching the exact output item is required")
C_TradeSkillUI.GetProfessionInfoByRecipeID = function() return {professionID = 2910, parentProfessionID = 202} end
C_TradeSkillUI.GetProfessionInfoBySkillLineID = function()
    error("a contradictory expansion must not fall through to the requested skill line")
end
assert(not resolveSkill(169080, 111366).rank)
C_TradeSkillUI.GetProfessionInfoByRecipeID = function() return {professionID = 202} end
C_TradeSkillUI.GetProfessionInfoBySkillLineID = function(id)
    assert(id == 2501)
    return {professionID = 2501, parentProfessionID = 202, skillLevel = 55, maxSkillLevel = 100}
end
assert(resolveSkill(169080, 111366).rank == 55)

local crystal = {recipeID = 169092, professionId = 333, outputKind = "item", outputItemID = 113588, yield = 1}
local currentSkill = {professionID = 2488, parentProfessionID = 333, skillLevel = 24, maxSkillLevel = 100}
C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id) assert(id == 169092); return currentSkill end}
local crystalOutput = retail.CraftOutput
local crystalPreview = assert(crystalOutput.GetVariableOutput(crystal))
assert(crystalPreview.kind == "skill" and crystalPreview.candidateItemIDs[1] == 113588
    and crystalPreview.candidateItemIDs[2] == 115504 and not crystalPreview.itemID and not crystalPreview.outputMin)
assert(crystalPreview.skillRank == 24 and crystalPreview.maxSkillRank == 100)
local crystalText = crystalOutput.VariableOutputText(crystalPreview)
assert(crystalText:find("Fractured Temporal Crystal", 1, true) and crystalText:find("24/100", 1, true)
    and crystalText:find("Sorcerous Air", 1, true))
assert(not crystalOutput.Resolve(crystal, {skipModern = true}), "the nominal output cannot become a guaranteed crystal")
assert(not crystalOutput.GetVariableOutput(crystal, {foreign = true}))
assert(not crystalOutput.IsVariableRecipe({recipeID = 169092, professionId = 197}))
assert(not crystalOutput.IsVariableRecipe({recipeID = 178241, professionId = 333}))
assert(crystalOutput.IsVariableOutputItem(169092, 113264) and not crystalOutput.IsVariableMainItem(169092, 113264))
assert(not crystalOutput.IsVariableOutputItem(169092, 52325) and not crystalOutput.IsVariableOutputItem(78866, 115504))
local crystalReceipt = crystalOutput.VariableObservationText({recipeID = 169092, outputs = {
    {kind = "item", id = 113264, quantity = 1}, {kind = "item", id = 115504, quantity = 4},
}})
assert(crystalReceipt:find("4 × Fractured Temporal Crystal\nAdditional outputs\n1 × Sorcerous Air", 1, true))
currentSkill.professionID = 333
assert(not crystalOutput.GetVariableOutput(crystal).skillRank, "an overall profession rank is not Draenor skill")

assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", mists)
local catalog = mists.Catalog
local nominal = {id = 78866, recipeID = 78866, name = "Living Elements", learned = true, professionId = 171,
    outputKind = "item", outputItemID = 54464, yield = 15, completeness = "complete", revision = 5}
local oldLegacyID = "legacy:spell:78866"
livingElements.id, livingElements.learned, livingElements.completeness = oldLegacyID, true, "complete"
local entries = {[78866] = nominal, [oldLegacyID] = livingElements}
local store = {professions = {["171"] = {recipesById = entries}}, revision = 1}
mists.state.catalogBuildStore = store
local view = catalog.Snapshot()
assert(not view.byOutput[54464] and view.recipesById[78866].outputKind == "special")
assert(not view.recipesById[oldLegacyID].outputItemID and not view.recipesById[oldLegacyID].baseOutputMin)
assert(entries[78866] == nominal, "read-only catalog lookup leaves saved observations intact")
catalog.RefreshStoredOutput()
assert(entries[78866].revision == 6 and entries[78866].completeness == "partial" and store.revision == 2)
assert(not catalog.Get(oldLegacyID).yield and not catalog.Get(78866).outputItemID)

C_TradeSkillUI = {
    GetRecipeInfo = function(id) return {recipeID = id, learned = true} end,
    GetProfessionInfoByRecipeID = function() return {parentProfessionID = 171, professionID = 2483} end,
    GetRecipeSchematic = function() return {outputItemID = 54464, quantityMin = 15, quantityMax = 15} end,
}
local sample = assert(catalog.ReadModernRecipe(78866, 171))
assert(sample.special and sample.blocker == mists.L.catalog.nativeOnly and not sample.outputItemID and not sample.minYield)
C_TradeSkillUI.GetRecipeInfo = function(id) return {recipeID = id, learned = true, isSalvageRecipe = true} end
C_TradeSkillUI.GetRecipeSchematic = function() return {outputItemID = 211796, quantityMin = 20, quantityMax = 20} end
local salvageSchematic = assert(catalog.ReadModernRecipe(430315, 171))
assert(salvageSchematic.targetedSalvage and salvageSchematic.special and not salvageSchematic.minYield
    and not salvageSchematic.outputItemID, "a salvage schematic's required input cannot become a fixed output")

catalog.RecordVariableCraftOutput(78866, {{kind = "item", id = 54464, quantity = 15}})
assert(not catalog.GetLastVariableCraftOutput(78866), "the nominal placeholder cannot be recorded")
catalog.RecordVariableCraftOutput(78866, {{kind = "item", id = 52325, quantity = 14}, {kind = "item", id = 52328, quantity = 5}})
local lastObservation = assert(catalog.GetLastVariableCraftOutput(78866))
assert(#lastObservation.outputs == 2 and lastObservation.outputs[2].quantity == 5
    and not catalog.GetLastCraftOutput(78866, 52325), "variable receipts are separate from fixed-item yields")
assert(store.revision == 2, "a cast receipt does not change planning coverage")

do
    assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", retail)
    local perks = true
    local modern = retail.CraftOutputModern
    local read = modern.ReadRefiningSideOutput
    modern.ReadRefiningSideOutput = function(recipe)
        if perks and recipe.recipeID == 383649 and recipe.outputItemID == 190396 then return "serevite" end
    end
    local recipe = {id = 383649, recipeID = 383649, outputKind = "item", outputItemID = 190396,
        learned = true, professionId = 186, yield = 1, yieldMax = 1, baseOutputMin = 1, baseOutputMax = 1,
        outputProfile = {source = "multicraft", outputMin = 1, outputMax = 1, chance = 0.13,
            observedOperation = true, baselineOperation = true}}
    local mining = {recipesById = {[recipe.id] = recipe}}
    retail.state = {catalogBuildStore = {professions = {["186"] = mining}, revision = 1}}
    retail.Catalog.RefreshStoredOutput()
    local updated = mining.recipesById[recipe.id]
    assert(updated.outputProfile.refiningSideOutput == "serevite" and updated.outputProfile.chance == 0.13
        and updated.outputProfile.observedOperation and updated.yield == 1,
        "refreshing a stable, earned side-output perk leaves captured crafting stats and the primary yield intact")
    perks = false
    retail.Catalog.RefreshStoredOutput()
    assert(not mining.recipesById[recipe.id].outputProfile.refiningSideOutput
        and mining.recipesById[recipe.id].outputProfile.chance == 0.13,
        "losing the perk clears the recorded side-output chance without discarding the operation")
    modern.ReadRefiningSideOutput = read
end

do
    assert(loadfile("FluxCraft/CraftOutputGems.lua"))("FluxLogistics", retail)
    local function storedRecipe(recipeID, itemID, professionID, skillLineID)
        return {id = recipeID, recipeID = recipeID, outputKind = "item", outputItemID = itemID,
            learned = true, professionId = professionID, professionSkillLineID = skillLineID,
            yield = 1, yieldMax = 1, baseOutputMin = 1, baseOutputMax = 1,
            outputProfile = {source = "multicraft", outputMin = 1, outputMax = 1, chance = 0.13,
                observedOperation = true, baselineOperation = true}}
    end
    local transmute = storedRecipe(251808, 160325, 171, 2478)
    local hoard = storedRecipe(374546, 192888, 755, 2829)
    local facets = storedRecipe(131593, 90395, 755, 2520)
    local prism = storedRecipe(62242, 44943, 755, 2522)
    local cocoon = storedRecipe(125557, 92960, 197, 2536)
    local alchemy = {[transmute.id] = transmute}
    local jewelcrafting = {[hoard.id] = hoard, [facets.id] = facets, [prism.id] = prism}
    local buildStore = {professions = {["171"] = {recipesById = alchemy},
        ["755"] = {recipesById = jewelcrafting}, ["197"] = {recipesById = {[cocoon.id] = cocoon}}}, revision = 1}
    retail.state = {catalogBuildStore = buildStore}
    local previousBuild = GetBuildInfo
    GetBuildInfo = function() return "12.1.7", "71138" end
    retail.Catalog.RefreshStoredOutput()
    local transmuteOutput = alchemy[transmute.id].outputProfile
    local hoardOutput = jewelcrafting[hoard.id].outputProfile
    assert(transmuteOutput.transmutationOpening.maturationDays == 7 and transmuteOutput.chance == 0.13
        and transmuteOutput.outputMin == 1 and transmuteOutput.observedOperation)
    assert(hoardOutput.gemHoardOpening.gemItemID == 192852 and hoardOutput.chance == 0.13
        and hoardOutput.outputMin == 1 and hoardOutput.observedOperation)
    local research = jewelcrafting[facets.id].outputProfile
    local researchText = retail.CraftOutput.BonusText(research)
    assert(research.jewelcraftingResearch.inputItemID == 76138 and research.outputMin == 1
        and researchText:find(retail.L.craftOutputJewelResearchDiscovery, 1, true)
        and researchText:find(retail.L.craftOutputJewelResearchOpening, 1, true))
    assert(not retail.CraftOutput.Resolve(facets, {foreign = true}).jewelcraftingResearch)
    local prismOutput = jewelcrafting[prism.id].outputProfile
    assert(prismOutput.outputMin == 1 and prismOutput.jewelcraftingContainerOpening.itemID == 44943
        and retail.CraftOutput.BonusText(prismOutput):find(retail.L.craftOutputJewelContainerOpening, 1, true))
    local silkResearch = buildStore.professions["197"].recipesById[cocoon.id].outputProfile
    assert(silkResearch.outputMin == 1 and silkResearch.outputMax == 1
        and silkResearch.pandariaMaterialResearch.itemID == 92960
        and silkResearch.pandariaMaterialResearch.openingItemID == 82447)
    local silkText = retail.CraftOutput.BonusText(silkResearch)
    assert(silkText:find(retail.L.craftOutputPandariaMaterialDiscovery, 1, true)
        and silkText:find(retail.L.craftOutputImperialSilkCocoon:match("^[^%%]+"), 1, true))
    local revision = buildStore.revision
    retail.Catalog.RefreshStoredOutput()
    assert(buildStore.revision == revision, "reapplying unchanged container previews leaves the catalog stable")
    GetBuildInfo = previousBuild
end

do
    local catalog = retail.Catalog
    local id = 431999
    local info = {recipeID = id, learned = true, supportsCraftingStats = true}
    Enum = {TradeskillSlotDataType = {Reagent = 1, ModifiedReagent = 2}}
    local slots = {{dataSlotType = 1}, {dataSlotType = 2, required = false}}
    local recipe = {id = id, recipeID = id, professionId = 171, outputKind = "item", learned = true,
        outputItemID = 222500, yield = 2, yieldMax = 2, baseOutputMin = 2, baseOutputMax = 2, info = info,
        schematic = {recipeID = id, reagentSlotSchematics = slots},
        outputProfile = {source = "multicraft", outputMin = 2, outputMax = 2, chance = 0.52,
            observedOperation = true, bonusKnown = true, bonusPossible = true,
            bonusUnitsModifiers = {{kind = "finishing-reagent", itemID = 222512, factor = 0.1875}}},
    }
    local entries = {[id] = recipe}
    retail.state = {catalogBuildStore = {professions = {["171"] = {recipesById = entries}}, revision = 1}}
    local unknown = assert(catalog.Get(id)).outputProfile
    assert(unknown.bonusKnown == false and not unknown.chance and not unknown.bonusUnitsModifiers
        and entries[id].outputProfile.chance == 0.52, "an older allocation sample does not enter the generic recipe view")
    local operations = 0
    Professions = {InLocalCraftingMode = function() return true end}
    C_TradeSkillUI = {
        GetProfessionInfoByRecipeID = function() return {professionID = 2906, parentProfessionID = 171} end,
        GetCraftingOperationInfo = function(recipeID, allocation, guid, concentrated)
            assert(recipeID == id and not next(allocation) and guid == nil and concentrated == false)
            operations = operations + 1
            return {recipeID = id, bonusStats = {{bonusStatName = "Multicraft", ratingPct = 7}}}
        end,
    }
    slots[2].required = true
    catalog.ObserveModernOutput(id, recipe.outputProfile, recipe)
    assert(operations == 0 and not catalog.Get(id).outputProfile.chance,
        "a required modified slot cannot use the empty default allocation")
    slots[2].required = false
    catalog.ObserveModernOutput(id, recipe.outputProfile, recipe)
    local baseline = assert(catalog.Get(id)).outputProfile
    assert(operations == 1 and baseline.baselineOperation and baseline.chance == 0.07
        and not baseline.bonusUnitsModifiers and baseline.outputMin == 2,
        "the account forecast samples the default independently of the selected finishing reagent")

    recipe.schematic.quantityMin, recipe.schematic.quantityMax, recipe.schematic.outputItemID = 2, 2, 222500
    C_TradeSkillUI.GetRecipeSchematic = function() return recipe.schematic end
    local read = assert(catalog.ReadModernRecipe(id, 171, info))
    assert(read.professionSkillLineID == 2906 and read.outputProfile.chance == 0.07,
        "a normal rescan can reuse the matching default sample")
    recipe.schematic.outputItemID = 222501
    assert(not catalog.ReadModernRecipe(id, 171, info).outputProfile.chance,
        "the old operation does not apply to a different output with the same base quantity")
    recipe.schematic.outputItemID = 222500
    local readProfession = C_TradeSkillUI.GetProfessionInfoByRecipeID
    C_TradeSkillUI.GetProfessionInfoByRecipeID = nil
    catalog.InvalidateProfessionOutput(2906)
    C_TradeSkillUI.GetProfessionInfoByRecipeID = readProfession
    assert(not catalog.Get(id).outputProfile.chance, "the observed forecast also clears with a closed profession lookup")
    read = assert(catalog.ReadModernRecipe(id, 171, info))
    assert(read.outputProfile.bonusKnown == false and not read.outputProfile.chance and operations == 1,
        "a rescan cannot restore the invalidated in-memory sample")
    catalog.ObserveModernOutput(id, recipe.outputProfile, recipe)
    assert(operations == 2 and catalog.Get(id).outputProfile.chance == 0.07,
        "a newly qualified native baseline can be published again")
end

do
    local originalTradeSkill, originalProfessions = C_TradeSkillUI, Professions
    local client = {target = "retail", enchantingTarget = "retail", disabled = true, L = retail.L,
        CraftOutput = retail.CraftOutput}
    assert(loadfile("FluxCraft/Catalog.lua"))("FluxLogistics", client)

    local function baseline(id, profession)
        return {id = id, recipeID = id, professionId = profession, outputKind = "item", learned = true,
            outputItemID = 222500, yield = 2, yieldMin = 2, yieldMax = 4, revision = 6,
            baseOutputMin = 2, baseOutputMax = 4, outputProfile = {source = "multicraft", bonusKnown = true,
                bonusPossible = true, bonusApplicable = true, chance = 0.4, observedOperation = true,
                baselineOperation = true, baseOutputMin = 2, baseOutputMax = 4, outputMin = 2, outputMax = 4,
                transmutationSideOutput = "tempered", bonusUnitsModifiers = {
                    {kind = "profession-perk", perkID = 123, factor = 0.25},
                }}}
    end
    local matched, sibling, other = baseline(431991, 171), baseline(431992, 171), baseline(431993, 333)
    matched.professionSkillLineID, sibling.professionSkillLineID = 2906, 2871
    local quality, siblingQuality = baseline(matched.id, 171), baseline(sibling.id, 171)
    quality.id, quality.qualityID, quality.professionSkillLineID = "quality:431991:1", 1, 2906
    siblingQuality.id, siblingQuality.qualityID, siblingQuality.professionSkillLineID = "quality:431992:1", 1, 2871
    quality.outputProfile.baselineOperation, quality.outputProfile.observedOperation = nil, nil
    siblingQuality.outputProfile.baselineOperation, siblingQuality.outputProfile.observedOperation = nil, nil
    local qualities = {[quality.id] = quality, [siblingQuality.id] = siblingQuality}
    local entries, otherEntries = {[matched.id] = matched, [sibling.id] = sibling}, {[other.id] = other}
    local store = {revision = 1, professions = {["171"] = {id = 171, recipesById = entries},
        ["333"] = {id = 333, recipesById = otherEntries}}, craftOutcomes = {[matched.id] = {quantity = 5}},
        recipeQualities = qualities}
    client.state = {characterKey = "Main", build = 120107, catalogBuildStore = store}
    local emitted = {}
    function client:Emit(event) emitted[event] = (emitted[event] or 0) + 1 end
    local event = client.Catalog.InvalidateProfessionOutput
    Professions = {InLocalCraftingMode = function() return false end}
    C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
        if id == other.id then return {professionID = 2909, parentProfessionID = 333} end
    end}
    event("2906")
    event(9999)
    assert(store.revision == 1 and entries[matched.id] == matched and not next(emitted),
        "missing metadata and unrecognized skill lines leave saved samples intact")
    event(2906)
    local cleaned = assert(client.Catalog.Get(matched.id))
    local profile = cleaned.outputProfile
    assert(store.revision == 2 and emitted.CATALOG_CHANGED == 1 and emitted.PROFESSION_CHANGED == 1
        and not profile.chance and profile.bonusKnown == false and not profile.observedOperation
        and not profile.baselineOperation and not profile.bonusPossible,
        "an exact accessory change invalidates the sampled operation and republishes the Account catalog")
    assert(cleaned.yield == 2 and cleaned.yieldMax == 4 and cleaned.revision == 6 and profile.outputMax == 4
        and profile.transmutationSideOutput == "tempered" and profile.bonusUnitsModifiers[1].perkID == 123
        and store.craftOutcomes[matched.id].quantity == 5,
        "base quantity, earned perks, accepted recipe revision and historical results remain intact")
    assert(entries[sibling.id] == sibling and otherEntries[other.id] == other,
        "an expansion skill line leaves sibling expansions and other professions intact")
    local affectedQuality = qualities[quality.id]
    assert(affectedQuality.qualityID == quality.qualityID and affectedQuality.revision == quality.revision
        and affectedQuality.yield == quality.yield and affectedQuality.outputProfile.bonusKnown == false
        and not affectedQuality.outputProfile.chance and qualities[siblingQuality.id] == siblingQuality,
        "equipment changes clear the old exact-quality operation without changing the saved product or other tiers")
    event(171)
    assert(not entries[sibling.id].outputProfile.chance and otherEntries[other.id] == other
        and entries[matched.id].outputProfile == profile and store.revision == 3,
        "a base profession tool change clears only the remaining baseline for that profession")
    assert(not qualities[siblingQuality.id].outputProfile.chance)
    event(171)
    assert(store.revision == 3 and emitted.CATALOG_CHANGED == 2,
        "duplicate equipment events leave the catalog stable")
    otherEntries[other.id] = other
    event(2909, false)
    local changedSpecialization = otherEntries[other.id].outputProfile
    assert(changedSpecialization.bonusKnown == false and not changedSpecialization.chance
        and not changedSpecialization.bonusUnitsModifiers and changedSpecialization.outputMax == 4
        and changedSpecialization.transmutationSideOutput == "tempered" and otherEntries[other.id].revision == 6,
        "specialization changes invalidate operation-linked modifiers and retain separate output facts")
    C_TradeSkillUI, Professions = originalTradeSkill, originalProfessions
end

do
    local api, currentProfessions, auras, secrets = C_TradeSkillUI, Professions, C_UnitAuras, C_Secrets
    local catalog, id, item = retail.Catalog, 430591, 212947
    local profile = {source = "multicraft", baseOutputMin = 5, baseOutputMax = 5, outputMin = 5, outputMax = 5,
        bonusKnown = true, bonusPossible = true, chance = 0.67, observedOperation = true, baselineOperation = true}
    local recipe = {id = id, recipeID = id, professionId = 171, professionSkillLineID = 2871, outputKind = "item",
        learned = true, outputItemID = item, yield = 5, yieldMax = 5, baseOutputMin = 5, baseOutputMax = 5,
        info = {recipeID = id, learned = true, supportsCraftingStats = true}, outputProfile = profile,
        schematic = {recipeID = id, outputItemID = item, reagentSlotSchematics = {}, quantityMin = 5, quantityMax = 5}}
    local variantID = "quality:430591:1"
    local entries, variants = {[id] = recipe}, {[variantID] = {recipeID = id, professionId = 171,
        characterKey = "Alchemist", build = 71138, outputProfile = profile, yieldMax = 5}}
    local store = {professions = {["171"] = {recipesById = entries}}, recipeQualities = variants, revision = 1}
    retail.state = {characterKey = "Alchemist", build = 71138, catalogBuildStore = store}
    local chance = 23
    Professions = {InLocalCraftingMode = function() return true end}
    C_TradeSkillUI = {
        GetProfessionInfoByRecipeID = function() return {professionID = 2871, parentProfessionID = 171} end,
        GetCraftingOperationInfo = function() return {recipeID = id, bonusStats = {
            {bonusStatName = "Multicraft", ratingPct = chance},
        }} end,
    }
    C_Secrets = nil
    local active = true
    C_UnitAuras = {GetPlayerAuraBySpellID = function(spellID)
        assert(spellID == 433187)
        if active then return {spellId = spellID, applications = 3} end
    end}
    assert(not catalog.Get(id).outputProfile.chance, "saved potion chances without aura provenance are stale")
    assert(not catalog.Get(variantID).outputProfile.chance,
        "previously saved quality choices also discard a chance without aura provenance")
    catalog.ObserveModernOutput(id, profile, recipe)
    assert(entries[id] == recipe and not catalog.Get(id).outputProfile.chance,
        "a matching active Spillover aura cannot publish its temporary chance")
    C_UnitAuras = nil
    catalog.ObserveModernOutput(id, profile, recipe)
    assert(entries[id] == recipe, "missing aura access cannot prove a baseline chance")
    C_UnitAuras = {GetPlayerAuraBySpellID = function() return nil end}
    catalog.ObserveModernOutput(id, profile, recipe)
    local baseline = assert(catalog.Get(id)).outputProfile
    assert(baseline.chance == 0.23 and baseline.temporaryStatsVerified == true and not baseline.temporaryStats)
    chance = 89
    C_UnitAuras.GetPlayerAuraBySpellID = function() return {spellId = 433187, applications = 4} end
    catalog.ObserveModernOutput(id, profile, recipe)
    assert(catalog.Get(id).outputProfile == baseline and catalog.Get(id).yield == 5,
        "a temporary chance leaves a verified saved chance and guaranteed quantity intact")
    C_TradeSkillUI, Professions, C_UnitAuras, C_Secrets = api, currentProfessions, auras, secrets
end

do
    for _, module in ipairs({"CraftOutputSalvage", "CraftOutputThaumaturgy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", retail)
    end
    local transmutations = retail.Catalog
    local nominalItems = {[430618] = 223883, [449938] = 225677, [449573] = 211803}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) return {recipeID = id, learned = true} end,
        GetProfessionInfoByRecipeID = function() return {parentProfessionID = 171, professionID = 2871} end,
        GetRecipeSchematic = function(id) return {outputItemID = nominalItems[id], quantityMin = 1,
            quantityMax = 1, reagentSlotSchematics = {}} end,
        HasNoReagentCost = function() return true end,
    }
    Enum = {ProfessionsSpecPerkState = {Earned = 1, Unearned = 0}}
    C_ProfSpecs = {
        GetConfigIDForSkillLine = function(id) if id == 2871 then return 51 end end,
        GetStateForPerk = function(id, config) return config == 51 and id == 12426 and 1 or 0 end,
    }
    local alchemy = {id = 171, recipesById = {}}
    retail.state.catalogBuildStore = {professions = {["171"] = alchemy}, revision = 1}
    for _, id in ipairs({430618, 449938}) do
        local itemID = nominalItems[id]
        alchemy.recipesById[id] = {recipeID = id, id = id, learned = true, professionId = 171, revision = 1,
            completeness = "complete", outputKind = "item", outputItemID = itemID, yield = 1, yieldMax = 1}
    end
    local snapshot = transmutations.Snapshot()
    for _, id in ipairs({430618, 449938}) do
        local itemID = nominalItems[id]
        local sample = assert(transmutations.ReadModernRecipe(id, 171))
        assert(sample.variableOutput and sample.special and not sample.outputItemID and not sample.minYield)
        local descriptor = snapshot.recipesById[id]
        assert(descriptor.completeness == "partial" and descriptor.outputKind == "special" and not snapshot.byOutput[itemID])
        assert(not transmutations.RecordCraftOutput(id, itemID, itemID, 1), "a schematic alias is not an output receipt")
    end
    transmutations.RefreshStoredOutput()
    assert(alchemy.recipesById[430618].revision == 2 and not alchemy.recipesById[430618].outputItemID)
    local fixed = assert(transmutations.ReadModernRecipe(449573, 171))
    assert(not fixed.special and fixed.outputItemID == 211803 and fixed.minYield == 1 and fixed.maxYield == 1)
    assert(fixed.outputProfile.transmutationSideOutput.effects[1].itemID == 211802,
        "earned side items are independent of the exact fixed Coalescence result")
end

do
    GetBuildInfo = function() return "5.5.4", "70631", "", 50504 end
    local research = mists.CraftOutput
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
        return {parentProfessionID = id == 107657 and 755 or 773}
    end
    C_TradeSkillUI.GetRecipeSchematic = function(id)
        return {outputItemID = id == 107657 and 76528 or 79731, quantityMin = 1,
            quantityMax = 1, reagentSlotSchematics = {}}
    end
    for _, id in ipairs({61177, 61288}) do
        local recipe = {recipeID = id, professionId = 773, yield = 1}
        local variable = assert(research.GetVariableOutput(recipe))
        assert(variable.kind == "research" and not variable.candidateItemIDs and not variable.itemID
            and research.VariableOutputText(variable):find("discover an Inscription recipe", 1, true))
        assert(not research.GetVariableOutput(recipe, {foreign = true}) and not research.CanRecordVariableOutput(id))
        local sample = assert(catalog.ReadModernRecipe(id, 773))
        assert(sample.special and not sample.outputItemID and not sample.minYield)
    end
    local daily = assert(catalog.ReadModernRecipe(112996, 773))
    assert(daily.outputItemID == 79731 and daily.minYield == 1 and not daily.special,
        "Scroll of Wisdom has one fixed physical output")

    assert(loadfile("FluxCraft/CraftOutputGems.lua"))("FluxLogistics", mists)
    assert(research.IsVariableRecipe(107657, 2520) and not research.IsVariableRecipe(107657, 2522),
        "an exact child profession qualifies without falling through to a different gem family")
    local id = "legacy:item-cut"
    local linkless = {id = id, learned = true, professionId = 755, revision = 1, legacy = true,
        completeness = "complete", outputKind = "item", outputItemID = 76528, yield = 1, yieldMax = 1}
    local wrongRecipe = {id = 6600, legacy = true, legacySpellID = 6600, professionId = 755,
        outputKind = "item", outputItemID = 76528}
    assert(not research.IsVariableRecipe(wrongRecipe), "contradictory link cannot fall through to the item identity")
    local jewelcrafting = {id = 755, recipesById = {[id] = linkless}}
    mists.state.catalogBuildStore = {professions = {["755"] = jewelcrafting}, revision = 1}
    local sample = assert(catalog.ReadModernRecipe(107657, 755))
    assert(sample.variableOutput and sample.special and not sample.outputItemID)
    local view = catalog.Snapshot()
    local descriptor = view.recipesById[id]
    assert(descriptor.variableOutputRecipeID == 107657 and descriptor.outputKind == "special"
        and not view.byOutput[76528] and not view.byOutput[76594])
    catalog.RefreshStoredOutput()
    local saved = jewelcrafting.recipesById[id]
    local possible = assert(research.GetVariableOutput(saved))
    assert(saved.revision == 2 and possible.candidateItemIDs[1] == 76528 and possible.candidateItemIDs[2] == 76594,
        "a linkless recipe keeps the exact discovery identity after removing any fixed SKU")
    assert(research.CanRecordVariableOutput(53832) and research.IsVariableMainItem(53832, 39905)
        and not research.IsVariableMainItem(53832, 41433) and not research.IsVariableMainItem(53832, 41434),
        "The normal cut can establish a receipt even when the Perfect item ID is ambiguous")
    assert(not catalog.RecordCraftOutput(107657, 76528, 76528, 1))
    catalog.RecordVariableCraftOutput(107657, {{kind = "item", id = 76594, quantity = 1}})
    local gem = assert(catalog.GetLastVariableCraftOutput(107657))
    catalog.RecordVariableCraftOutput(107657, {{kind = "item", id = 76528, quantity = 1},
        {kind = "item", id = 76594, quantity = 1}})
    assert(catalog.GetLastVariableCraftOutput(107657).outputs[1].id == gem.outputs[1].id,
        "a Perfect cut is an alternate result and cannot be counted as a second gem")
    catalog.RecordVariableCraftOutput(107657, {{kind = "item", id = 76528, quantity = 2},
        {kind = "item", id = 76594, quantity = 1}}, 3)
    local batch = assert(catalog.GetLastVariableCraftOutput(107657, true))
    assert(batch.casts == 3 and batch.outputs[1].quantity == 2 and batch.outputs[2].id == 76594
        and catalog.GetLastVariableCraftOutput(107657).outputs[1].id == gem.outputs[1].id)
    local observed = research.VariableObservationsText(107657)
    assert(observed:find(mists.L.craftOutputVariableSample, 1, true)
        and observed:find(mists.L.craftOutputVariableBatch:format(3), 1, true),
        "show single and batch outcomes independently of the recipe guarantee")
    catalog.RecordVariableCraftOutput(107657, {{kind = "item", id = 76528, quantity = 1}}, 2)
    catalog.RecordVariableCraftOutput(107657, {{kind = "item", id = 76595, quantity = 2}}, 2)
    assert(catalog.GetLastVariableCraftOutput(107657, true).casts == 3, "partial or unknown gem outputs do not replace a batch")
    local gated = research.GetVariableOutput({id = 73243, professionId = 755})
    assert(gated and gated.perfectAvailabilityUnverified and not gated.candidateItemIDs[2]
        and research.VariableOutputText(gated):find(mists.L.craftOutputPerfectAvailabilityUnknown, 1, true),
        "a documented hotfix leaves current Perfect availability explicit and unverified")
end

do
    assert(loadfile("FluxCraft/CraftOutputInscription.lua"))("FluxLogistics", retail)
    local output, book = retail.CraftOutput, retail.Catalog
    local aliases = {[165304] = 141644, [311441] = 173066, [64051] = 45854, [176513] = 119126, [383512] = 194827,
        [190381] = 114931, [209659] = 136926, [298927] = 168487, [359490] = 187699}
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function() return {parentProfessionID = 773} end
    C_TradeSkillUI.GetRecipeSchematic = function(id)
        return {outputItemID = aliases[id], quantityMin = 1, quantityMax = 1, reagentSlotSchematics = {}}
    end
    local recipes = {}
    for id in pairs(aliases) do
        recipes[id] = {recipeID = id, id = id, learned = true, professionId = 773,
            completeness = "complete", outputKind = "item", outputItemID = aliases[id], yield = 1, yieldMax = 1}
    end
    retail.state.catalogBuildStore = {professions = {["773"] = {id = 773, recipesById = recipes}}, revision = 1}
    local snapshot = book.Snapshot()
    for _, id in ipairs({165304, 311441, 64051, 176513, 190381, 209659, 298927, 359490}) do
        local api = assert(book.ReadModernRecipe(id, 773))
        assert(api.variableOutput and api.special and not api.outputItemID and not api.minYield
            and not snapshot.byOutput[aliases[id]], "a directly randomized Inscription output has no guaranteed SKU")
    end
    local bundle = assert(book.ReadModernRecipe(383512, 773))
    assert(not bundle.special and bundle.outputItemID == 194827 and snapshot.byOutput[194827][1] == 383512,
        "the finished openable Bundle O' Cards stays a fixed physical output")
    local milling = assert(output.GetVariableOutput(recipes[298927]))
    local detail, compact = output.VariableOutputText(milling)
    assert(milling.kind == "mass-milling" and milling.inputItemID == 168487 and milling.inputQuantity == 20
        and compact == retail.L.craftOutputMassMilling and detail:find("20", 1, true))
    assert(not milling.candidateItemIDs and not output.CanRecordVariableOutput(298927)
        and not output.IsVariableOutputItem(298927, 168487) and not output.Resolve(recipes[298927]))
    local card = output.GetVariableOutput(recipes[311441])
    assert(card.sideOutputItemIDs[1] == 177840 and #card.sideOutputItemIDs == 4
        and not output.CanRecordVariableOutput(311441), "show verified blank-card possibilities without assuming the primary loot pool")
    assert(output.VariableOutputText(output.GetVariableOutput(recipes[64051])) == retail.L.craftOutputRitualBook)
    assert(output.CanRecordVariableOutput(176513) and not output.IsVariableOutputItem(176513, 119126))
    book.RecordVariableCraftOutput(176513, {{kind = "item", id = 118592, quantity = 1}})
    assert(not book.GetLastVariableCraftOutput(176513), "one packet cannot prove the two-unit Merchant Order result")
    book.RecordVariableCraftOutput(176513, {{kind = "item", id = 118592, quantity = 1},
        {kind = "item", id = 119094, quantity = 1}})
    assert(#book.GetLastVariableCraftOutput(176513).outputs == 2)
end

do
    GetBuildInfo = function() return "5.5.4", "70631", "", 50504 end
    local output = mists.CraftOutput
    local shatter = {id = 69412, professionId = 333, outputKind = "item", outputItemID = 89738, yield = 1}
    local band = {id = 122661, professionId = 755, outputKind = "item", outputItemID = 83793, yield = 1}
    local dust = assert(output.GetVariableOutput(shatter))
    assert(dust.kind == "shatter" and dust.candidateItemIDs[1] == 34054 and dust.candidateItemIDs[2] == 34055
        and not output.IsVariableOutputItem(69412, 89738) and not output.Resolve(shatter))
    local rare = assert(output.GetVariableOutput(band))
    assert(rare.kind == "rare-gear" and rare.candidateItemIDs[2] == 90904 and not output.Resolve(band))
    assert(output.CanRecordVariableOutput(122661) and output.CanRecordVariableBatch(122661)
        and not output.CanRecordVariableBatch(69412), "only verified one-item recipes support complete batch receipts")
    local recipes = {[69412] = shatter, [122661] = band}
    for _, recipe in pairs(recipes) do recipe.learned, recipe.completeness = true, "complete" end
    mists.state.catalogBuildStore = {professions = {["333"] = {id = 333, recipesById = {[69412] = shatter}},
        ["755"] = {id = 755, recipesById = {[122661] = band}}}, revision = 1}
    local snapshot = mists.Catalog.Snapshot()
    for id in pairs(recipes) do assert(snapshot.recipesById[id].outputKind == "special") end
    assert(not snapshot.byOutput[89738] and not snapshot.byOutput[83793], "variant items cannot be reserved as fixed output")
    mists.Catalog.RecordVariableCraftOutput(69412, {{kind = "item", id = 34054, quantity = 7}})
    assert(mists.Catalog.GetLastVariableCraftOutput(69412).outputs[1].quantity == 7,
        "shattering receipts use the observed count without a client-data floor")
    mists.Catalog.RecordVariableCraftOutput(122661, {{kind = "item", id = 90904, quantity = 1}})
    local itemName = C_Item.GetItemNameByID
    C_Item.GetItemNameByID = function(id)
        if id == 83793 or id == 90904 then return "Ornate Band" end
        return itemName and itemName(id)
    end
    assert(output.VariableObservationsText(122661):find("Rare Ornate Band", 1, true),
        "the recorded name distinguishes quality even when two gear items share their name")
    C_Item.GetItemNameByID = itemName
    mists.Catalog.RecordVariableCraftOutput(122661, {{kind = "item", id = 83793, quantity = 2}})
    assert(mists.Catalog.GetLastVariableCraftOutput(122661).outputs[1].id == 90904)
end

do
    GetBuildInfo = function() return "12.1.7", "71138", "", 120107 end
    for _, module in ipairs({"CraftOutputEngineering", "CraftOutputExperimentation"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", retail)
    end
    local output, book = retail.CraftOutput, retail.Catalog
    local aliases = {[447322] = 221786, [447312] = 224640, [69412] = 89738}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) return {recipeID = id, learned = true, isSalvageRecipe = id == 427174} end,
        GetProfessionInfoByRecipeID = function(id)
            return {parentProfessionID = id == 69412 and 333 or 202, professionID = id == 69412 and 2492 or 2875}
        end,
        GetRecipeSchematic = function(id) return {outputItemID = aliases[id], quantityMin = 1, quantityMax = 1,
            reagentSlotSchematics = {}} end,
        HasNoReagentCost = function() return true end,
    }
    local perks = {[12828] = 1, [12924] = 1, [11493] = 1, [11502] = 1}
    C_ProfSpecs = {GetConfigIDForSkillLine = function(id) return id end,
        GetStateForPerk = function(id) return perks[id] or 0 end}
    local gear = assert(book.ReadModernRecipe(447322, 202))
    assert(gear.outputItemID == 221786 and gear.minYield == 1 and gear.maxYield == 1
        and output.BonusText(gear.outputProfile):find("Pile of Rusted Scrap", 1, true),
        "Engineering side materials do not affect the guaranteed equipment SKU or quantity")
    local invent = assert(book.ReadModernRecipe(447312, 202))
    assert(invent.variableOutput and invent.special and not invent.outputItemID and not invent.minYield)
    local profile = assert(output.GetVariableOutput({id = 447312, recipeID = 447312, professionId = 2875}))
    assert(#profile.engineeringSideOutput.effects == 3 and not output.CanRecordVariableOutput(447312))
    assert(output.VariableOutputText(profile):find("Scribbled notes", 1, true))
    assert(output.IsVariableRecipe(69412, 2492) and book.ReadModernRecipe(69412, 333).variableOutput)
    local selected = assert(retail.CraftOutputSalvage.Read(427174, 210805))
    local bonus = output.SalvageBonusText(selected)
    assert(bonus:find("Flask result", 1, true) and bonus:find("after learning every recipe", 1, true),
        "experimentation explains both the earned chance and the herb-specific condition")
end

do
    local stock = {target = "classic", enchantingTarget = "classic",
        Clients = {CurrentProfessionID = function() return 185 end}}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", stock)
    end
    GetBuildInfo = function() return "5.5.4", "70631", nil, 50504 end
    local recipe = {legacy = true, legacySpellID = 2543, outputItemID = 733, professionId = 185, outputKind = "item"}
    local count = assert(stock.CraftOutput.Resolve(recipe))
    assert(count.outputMin == 2 and count.possibleOutputMax == 2
        and not stock.CraftOutput.Resolve(recipe, {foreign = true}))

    local schematic = {recipeID = 2543, outputItemID = 733, reagentSlotSchematics = {}}
    C_TradeSkillUI = {
        GetRecipeInfo = function(id) return {recipeID = id, learned = true, name = "Westfall Stew"} end,
        GetProfessionInfoByRecipeID = function() return {professionID = 185} end,
        GetRecipeSchematic = function() return schematic end,
        HasNoReagentCost = function() return true end,
    }
    local modern = assert(stock.Catalog.ReadModernRecipe(2543, 185))
    assert(modern.minYield == 2 and modern.maxYield == 2 and modern.choices and not modern.blocker,
        "the catalog can plan a complete ordinary recipe with independently verified stock bounds")
    local invalid, mismatch = stock.Catalog.ReadModernRecipe(2543, 202)
    assert(not invalid and mismatch == stock.L.catalog.differentProfession)
    schematic.recipeID = 2544
    assert(stock.Catalog.ReadModernRecipe(2543, 185).blocker == stock.L.catalog.missingOutput,
        "a schematic for another spell cannot establish the missing count")
    schematic.recipeID = 2543
    schematic.outputItemID = 734
    assert(stock.Catalog.ReadModernRecipe(2543, 185).blocker == stock.L.catalog.missingOutput)
    schematic.outputItemID, schematic.quantityMin, schematic.quantityMax = 733, 3, 3
    assert(stock.Catalog.ReadModernRecipe(2543, 185).minYield == 3, "a higher native count stays live")

    local link = "|Henchant:2543|h[Westfall Stew]|h"
    GetTradeSkillInfo = function() return "Westfall Stew", "optimal" end
    GetTradeSkillItemLink = function() return "item:733" end
    GetTradeSkillRecipeLink = function() return link end
    GetTradeSkillLine = function() return "Cooking" end
    GetTradeSkillNumMade = function() end
    local classic = assert(stock.Catalog.ReadLegacyOutput(recipe, 1))
    assert(classic.outputMin == 2 and classic.possibleOutputMax == 2)
    C_TradeSkillUI.IsTradeSkillLinked = function() return true end
    assert(not stock.Catalog.ReadLegacyOutput(recipe, 1), "the audited fallback does not qualify a foreign live row")
    C_TradeSkillUI.IsTradeSkillLinked = nil
    link = nil
    assert(not stock.Catalog.ReadLegacyOutput(recipe, 1), "a linkless recipe cannot supply missing quantity by item alone")
end

do
    local forever = client("forever", "1.60.1")
    forever.state = {characterKey = "Mage", build = 16001, clientBuild = "71139", catalogBuildStore = {}}
    for _, module in ipairs({"Clients", "Catalog"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", forever)
    end
    local catalog = forever.Catalog
    local shown, localMode, changing, foreign = true, true, false, false
    local version, clientBuild = "1.60.1", "71139"
    local study, firstTier, secondTier, unrelated = 1302508, 1309973, 1309965, 2543
    local names = {[study] = "Study", [firstTier] = "Comprehend Scroll", [secondTier] = "Unlearned Scroll"}
    local ids = {firstTier, secondTier, unrelated}
    local nativeYield, useBase, forgotStudy
    local skill = {professionID = 3012, professionName = "Comprehension", skillLevel = 24, maxSkillLevel = 300}
    Flux, GetProfessions = nil, nil
    GetBuildInfo = function() return version, clientBuild, nil, 16001 end
    ProfessionsFrame = {IsShown = function() return shown end, CraftingPage = {IsShown = function() return shown end}}
    Professions = {InLocalCraftingMode = function() return localMode end}
    C_TradeSkillUI = {
        GetChildProfessionInfo = function() return useBase and {professionID = 0} or skill end,
        GetBaseProfessionInfo = function() return skill end,
        IsDataSourceChanging = function() return changing end,
        IsTradeSkillReady = function() return true end,
        IsTradeSkillLinked = function() return foreign end,
        GetFilteredRecipeIDs = function() return ids end,
        IsRecipeInSkillLine = function(id, skillID) return skillID == 3012 and names[id] ~= nil end,
        GetRecipeInfo = function(id)
            assert(id ~= unrelated, "A foreign skill row never reaches recipe normalization")
            return names[id] and {recipeID = id, name = names[id], learned = id ~= secondTier and not (id == study and forgotStudy),
                isSalvageRecipe = id == firstTier or id == secondTier}
        end,
        GetProfessionInfoByRecipeID = function(id) return names[id] and skill end,
        GetRecipeSchematic = function(id)
            if id == study then
                return {recipeID = id, outputItemID = 277651, quantityMin = nativeYield, quantityMax = nativeYield,
                    reagentSlotSchematics = {{quantityRequired = 1, reagents = {{itemID = 17056}}}}}
            end
        end,
    }

    assert(#catalog.KnownProfessions() == 0 and catalog.Refresh(),
        "An owned native class skill can populate the catalog without a spellbook roster or companion")
    local bundle, salvage = assert(catalog.Get(study)), assert(catalog.Get(firstTier))
    assert(bundle.professionId == 3012 and bundle.professionName == "Comprehension"
        and bundle.observationSource == "native" and bundle.completeness == "complete"
        and bundle.outputItemID == 277651 and bundle.yieldMin == 1 and bundle.yieldMax == 1
        and bundle.stockYieldClientBuild == 71139
        and #bundle.reagents == 1 and bundle.reagents[1].itemID == 17056 and bundle.reagents[1].quantity == 1,
        "The pinned learned Study spell is captured even when the native list filter hides its row")
    assert(salvage.targetedSalvage and salvage.outputKind == "special" and not salvage.outputItemID)
    assert(catalog.Snapshot().byOutput[277651][1] == study and not catalog.Get(secondTier) and not catalog.Get(unrelated))

    nativeYield = 3
    for _, condition in ipairs({"hidden", "orders", "changing", "linked"}) do
        shown, localMode, changing, foreign = condition ~= "hidden", condition ~= "orders",
            condition == "changing", condition == "linked"
        assert(not catalog.Refresh() and catalog.Get(study).yieldMin == 1, condition)
    end
    shown, localMode, changing, foreign = true, true, false, false
    clientBuild, ids, useBase = "71140", {study}, true
    forever.state.clientBuild = clientBuild
    local stale = assert(catalog.Get(study))
    assert(stale.learned and stale.completeness == "partial" and stale.outputItemID == 277651
        and not stale.yield and not stale.yieldMin and not stale.yieldMax and not stale.outputProfile,
        "A build change withdraws the audited count even before the next profession scan")
    local saved = forever.state.catalogBuildStore.professions["3012"].recipesById
    assert(saved[study] == bundle and saved[study].yield == 1, "The read-only view leaves the save intact")
    catalog.RefreshStoredOutput()
    assert(saved[study].revision == bundle.revision + 1 and not saved[study].baseOutputMin and not saved[study].yield)
    assert(catalog.Refresh() and catalog.Get(study).yieldMin == 3,
        "A later build uses the learned filtered row and native quantity from the visible base skill")
    forever.state.clientBuild = "71141"
    assert(catalog.Get(study).yieldMin == 3 and not catalog.Get(study).stockYieldClientBuild,
        "An observed native count has no audit build restriction")
    forever.state.clientBuild = clientBuild

    Flux = {Inventory = {Professions = {
        ListCachedRecipes = function() return {} end,
        GetProfessionKnowledge = function() return false end,
        GetSkillInfo = function() return {unlearnedRecipeIDs = {[study] = true}} end,
    }}}
    shown = false
    catalog.Refresh()
    assert(catalog.Get(study).learned, "Omission from the companion roster does not discard observed class recipes")
    shown, forgotStudy = true, true
    assert(catalog.Refresh() and not catalog.Get(study).learned and not catalog.Snapshot().byOutput[277651],
        "An exact unlearned row in the owned native skill revokes the recipe")
    forgotStudy = false
    assert(catalog.Refresh() and catalog.Get(study).learned and catalog.Snapshot().byOutput[277651][1] == study)

    clientBuild, forever.state.clientBuild = "71139", "71139"
    local partial = {id = study, recipeID = study, outputKind = "item", outputItemID = 277651, professionId = 3012,
        professionName = "Comprehension", completeness = "partial", learned = true}
    saved[study] = partial
    catalog.RefreshStoredOutput()
    assert(saved[study].yield == 1 and saved[study].stockYieldClientBuild == 71139,
        "Recovering a missing count from an older saved recipe records the audited build")
    clientBuild, forever.state.clientBuild = "71140", "71140"
    assert(not catalog.Get(study).yield, "Build checks also cover stock counts recovered from an older saved recipe")
end

do
    local oldBuild, oldTrade, oldProfessions = GetBuildInfo, C_TradeSkillUI, Professions
    local camp = client("forever", "1.60.1").CraftOutput
    local build, selected, learned = 71139, nil, true
    GetBuildInfo = function() return "1.60.1", tostring(build), "", 16001 end
    Professions = nil
    C_TradeSkillUI = {GetRecipeInfo = function() return {recipeID = selected, learned = learned} end}
    local cases = {
        {1263070, 279947, 2944}, -- Seed Hybridizer, child Herbalism
        {1263071, 279952, 186}, -- Molten Foundry, parent Mining
        {1263056, 279985, 2940}, -- Arcane Salvager, child Enchanting
        {1229504, 279972, 197}, {1263425, 279973, 197}, -- both Faction Banner recipes
    }
    for _, row in ipairs(cases) do
        selected = row[1]
        local recipe = {recipeID = selected, outputItemID = row[2], professionId = row[3],
            outputKind = "item", learned = true}
        local profile = assert(camp.Resolve(recipe, {skipModern = true}))
        assert(profile.baseOutputMin == 1 and profile.outputMin == 1 and profile.possibleOutputMax == 1,
            "an exact learned Forever camp recipe recovers one kit when native counts are unavailable")
    end
    local recipe = {recipeID = 1263070, outputItemID = 279947, professionId = 182,
        outputKind = "item", learned = true}
    assert(not camp.Resolve(recipe), "a different live recipe does not qualify the kit quantity")
    selected, learned = 1263070, false
    assert(not camp.Resolve(recipe), "a saved learned flag alone does not qualify the kit quantity")
    learned, recipe.professionId = true, 171
    assert(not camp.Resolve(recipe), "the exact crafting profession must match")
    recipe.professionId, recipe.outputItemID = 182, 279964
    assert(not camp.Resolve(recipe), "a different camp item cannot borrow the recipe quantity")
    recipe.outputItemID, build = 279947, 71138
    assert(not camp.Resolve(recipe), "the fallback is scoped to the audited Forever build")
    build, recipe.baseOutputMin, recipe.baseOutputMax = 71139, 2, 2
    assert(camp.Resolve(recipe).outputMin == 2, "readable native counts still govern the recipe")
    GetBuildInfo, C_TradeSkillUI, Professions = oldBuild, oldTrade, oldProfessions
end

do
    local oldBuild, oldAPI, oldProfessions = GetBuildInfo, C_TradeSkillUI, Professions
    local currentBuild, learned = 71139, true
    GetBuildInfo = function() return "1.60.1", tostring(currentBuild) end
    Professions = nil
    C_TradeSkillUI = {GetRecipeInfo = function(id) return {recipeID = id, learned = learned} end}
    local forever = {target = "forever"}
    assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", forever)
    assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", forever)
    local output = forever.CraftOutput
    local recipe = {recipeID = 8681, outputItemID = 6947, outputKind = "item", professionId = 40,
        professionSkillLineID = 2988}
    local min, max = output.ReadVerifiedStockYield(recipe)
    assert(min == 1 and max == 1, "learned Forever Instant Poison has a one-item stock fallback")
    recipe.recipeID, recipe.outputItemID = 25347, 20844
    min, max = output.ReadVerifiedStockYield(recipe)
    assert(min == 1 and max == 1, "the exact higher learned poison rank has the same one-item output")
    learned = false
    assert(not output.ReadVerifiedStockYield(recipe), "unlearned ranks have no stock fallback")
    learned = true
    currentBuild = 71138
    assert(not output.ReadVerifiedStockYield(recipe), "Forever Poison fallback is pinned to 71139")
    currentBuild = 71139
    recipe.professionId, recipe.professionSkillLineID = 171, 2937
    assert(not output.ReadVerifiedStockYield(recipe), "matching poison IDs cannot qualify under another profession")
    recipe.professionId, recipe.professionSkillLineID = 40, 2988
    recipe.outputItemID = 6947
    assert(not output.ReadVerifiedStockYield(recipe), "a different poison SKU cannot borrow the recipe yield")
    recipe.recipeID, recipe.outputItemID = 439500, 217345
    assert(not output.ReadVerifiedStockYield(recipe), "an unrelated retained seasonal poison spell does not qualify")
    GetBuildInfo, C_TradeSkillUI, Professions = oldBuild, oldAPI, oldProfessions
end

do
    local priorBuildInfo, priorSeasons = GetBuildInfo, C_Seasons
    local era = client("era", "1.15.9").CraftOutput
    local anniversary = client("anniversary", "2.5.6").CraftOutput
    local wrath = client("classic", "3.4.5").CraftOutput
    local version, build, season = "1.15.9", "70576", 0
    GetBuildInfo = function() return version, build end
    C_Seasons = {GetActiveSeason = function() return season end}
    local function recipe(spellID, itemID)
        return {legacy = true, legacySpellID = spellID, outputKind = "item", outputItemID = itemID,
            professionId = 40, professionSkillLineID = 40, learned = true}
    end
    local function verify(output, spellID, itemID)
        local min, max = output.ReadMissingStockYield(recipe(spellID, itemID))
        assert(min == 1 and max == 1, "an exact learned poison produces one item")
    end
    verify(era, 8681, 6947)
    assert(not era.ReadMissingStockYield(recipe(439500, 217345)))
    assert(not era.ReadMissingStockYield(recipe(26786, 21835)))

    season = 2
    for _, row in ipairs({{439500, 217345}, {439503, 217347}, {439505, 217346}, {458822, 226374}, {1214168, 234444}}) do
        verify(era, row[1], row[2])
    end
    assert(not era.ReadMissingStockYield(recipe(439500, 217347)))
    local poison = recipe(8681, 6947)
    poison.professionId = 171
    assert(not era.ReadMissingStockYield(poison))
    poison.professionId, poison.learned = 40, false
    assert(not era.ReadMissingStockYield(poison))
    poison.learned, poison.legacySpellID = true, nil
    assert(not era.ReadMissingStockYield(poison))
    poison.legacySpellID = 8681
    assert(not era.ReadMissingStockYield(poison, 2, nil))
    poison.baseOutputMin, poison.baseOutputMax = 2, 2
    assert(era.Resolve(poison).outputMin == 2, "readable native quantities stay authoritative")
    build = "70577"
    assert(not era.ReadMissingStockYield(poison))

    version, build, season = "2.5.6", "70577", 0
    verify(anniversary, 8681, 6947)
    for _, row in ipairs({{26786, 21835}, {26892, 21927}, {26969, 22053}, {27282, 22054}, {27283, 22055}}) do
        verify(anniversary, row[1], row[2])
    end
    assert(not anniversary.ReadMissingStockYield(recipe(439500, 217345)))
    version, build = "3.4.5", "63697"
    assert(not wrath.ReadMissingStockYield(poison))
    assert(not wrath.ReadMissingStockYield(recipe(27282, 22054)))
    GetBuildInfo, C_Seasons = priorBuildInfo, priorSeasons
end

do
    local visible, linked, difficulty = true, false, "trivial"
    local spellLink = "|Henchant:8681|h[Instant Poison]|h"
    local minimum, maximum
    local globals = {
        GetBuildInfo = function() return "1.15.9", "70576", nil, 11509 end,
        C_TradeSkillUI = {IsTradeSkillLinked = function() return linked end},
        Professions = {},
        TradeSkillFrame = {IsVisible = function() return visible end},
        GetTradeSkillLine = function() return "Poisons", 300, 300 end,
        GetTradeSkillInfo = function() return "Instant Poison", difficulty end,
        GetTradeSkillRecipeLink = function() return spellLink end,
        GetTradeSkillItemLink = function() return "item:6947" end,
        GetTradeSkillNumMade = function() return minimum, maximum end,
    }
    local previous = {}
    for key, value in pairs(globals) do previous[key], _G[key] = _G[key], value end
    local native = {target = "era", enchantingTarget = "era",
        Clients = {CurrentProfessionID = function() return 40 end}}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", native)
    end
    local poison = {legacy = true, legacySpellID = 8681, professionId = 40, outputItemID = 6947}
    local function read() return native.Catalog.ReadLegacyOutput(poison, 1) end
    local recovered = assert(read())
    assert(recovered.outputMin == 1 and recovered.outputMax == 1,
        "Catalog recovers the quantityless poison in the open acquired recipe list")
    difficulty = "unlearned"
    assert(not read(), "an otherwise matching row without acquired difficulty cannot recover a quantity")
    difficulty, linked = "optimal", true
    assert(not read(), "a linked list grants no learned proof")
    linked, visible = false, false
    assert(not read(), "a hidden legacy book grants no learned proof")
    visible, minimum, maximum = true, 2, 2
    assert(read().outputMin == 2, "Catalog preserves explicit native output")
    for key in pairs(globals) do _G[key] = previous[key] end
end

print("character-specific craft yields and guaranteed-output planning passed")
