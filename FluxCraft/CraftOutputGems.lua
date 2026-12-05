local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Gems = {}
FC.CraftOutputGems = Gems

local jewelcrafting, gemPerfection = 755, 55534
local gemPerfectionQuests = {12918, 12952, 13002, 13004}
local perfectionRankSpells = {51311, 73318, 110420}
local firstRankBySkillLine = {[2522] = 1, [2521] = 2, [2520] = 3}
local perfectionRankBuilds = {
    ["4.4.2"] = {[60895] = 2},
    ["5.5.4"] = {[70631] = 3, [71060] = 3, [71089] = 3},
}

-- Blizzard removed the Perfect outcomes of these daily quest cuts in its
-- December 14 Cataclysm hotfix. Later client tables retain the old item and
-- loot records without proving that the server restores the alternate cut.
local unverifiedPerfectCuts = {[73227] = true, [73243] = true, [73274] = true}

-- SpellEffect and SkillLineAbility identify the recipe and nominal cut.
-- ItemSparse identifies the corresponding Perfect cut in Retail 12.1.5,
-- 12.1.7 and Mists Classic 5.5.4. Some Northrend Perfect names have
-- duplicate IDs. Those recipes list only their verified nominal item.
local scopes = {
    [2522] = { -- Northrend Jewelcrafting
        [53831] = {39900, 41432}, -- Bold Bloodstone
        [53832] = {39905}, -- Delicate Bloodstone
        [53843] = {39907}, -- Subtle Sun Crystal
        [53844] = {39908, 41435}, -- Flashing Bloodstone
        [53845] = {39909}, -- Smooth Sun Crystal
        [53852] = {39912}, -- Brilliant Bloodstone
        [53854] = {39915, 41447}, -- Rigid Chalcedony
        [53856] = {39918, 41446}, -- Quick Sun Crystal
        [53857] = {39917, 41445}, -- Mystic Sun Crystal
        [53859] = {39934, 41461}, -- Sovereign Shadow Crystal
        [53860] = {39935}, -- Shifting Shadow Crystal
        [53861] = {39942}, -- Glinting Shadow Crystal
        [53865] = {39945, 41455}, -- Mysterious Shadow Crystal
        [53869] = {39939, 41451}, -- Defender's Shadow Crystal
        [53870] = {39933}, -- Jagged Dark Jade
        [53871] = {39940, 41453}, -- Guardian's Shadow Crystal
        [53872] = {39947, 41492}, -- Inscribed Huge Citrine
        [53873] = {39948, 41488}, -- Etched Shadow Crystal
        [53874] = {39949, 41483}, -- Champion's Huge Citrine
        [53875] = {39950, 41499}, -- Resplendent Huge Citrine
        [53876] = {39951, 41489}, -- Fierce Huge Citrine
        [53877] = {39952}, -- Deadly Huge Citrine
        [53879] = {39954}, -- Lucent Huge Citrine
        [53880] = {39955}, -- Deft Huge Citrine
        [53882] = {39956, 41495}, -- Potent Huge Citrine
        [53883] = {39957, 41502}, -- Veiled Shadow Crystal
        [53884] = {39958, 41486}, -- Willful Huge Citrine
        [53885] = {39959, 41497}, -- Reckless Huge Citrine
        [53891] = {39965}, -- Stalwart Huge Citrine
        [53892] = {39966, 41482}, -- Accurate Shadow Crystal
        [53893] = {39967, 41498}, -- Resolute Huge Citrine
        [53894] = {39968}, -- Timeless Shadow Crystal
        [53917] = {39975, 41481}, -- Nimble Dark Jade
        [53918] = {39976}, -- Regal Dark Jade
        [53919] = {39977, 41476}, -- Steady Dark Jade
        [53920] = {39978, 41466}, -- Forceful Dark Jade
        [53921] = {39979}, -- Purified Shadow Crystal
        [53922] = {39980}, -- Misty Dark Jade
        [53923] = {39981}, -- Lightning Dark Jade
        [53924] = {39982}, -- Turbid Dark Jade
        [53925] = {39983}, -- Energized Dark Jade
        [53932] = {39991}, -- Radiant Dark Jade
        [53933] = {39992, 41474}, -- Shattered Dark Jade
        [53934] = {39919, 41441}, -- Solid Chalcedony
        [53941] = {39927}, -- Sparkling Chalcedony
        [53943] = {39932, 41443}, -- Stormy Chalcedony
        [54017] = {39910, 41437}, -- Precise Bloodstone
    },
    [2521] = { -- Cataclysm Jewelcrafting
        [73222] = {52081, 52176}, -- Bold Carnelian
        [73223] = {52082, 52175}, -- Delicate Carnelian
        [73224] = {52083, 52174}, -- Flashing Carnelian
        [73225] = {52084, 52173}, -- Brilliant Carnelian
        [73226] = {52085, 52172}, -- Precise Carnelian
        [73227] = {52086, 52171}, -- Solid Zephyrite
        [73228] = {52087, 52170}, -- Sparkling Zephyrite
        [73229] = {52088, 52169}, -- Stormy Zephyrite
        [73230] = {52089, 52168}, -- Rigid Zephyrite
        [73231] = {52090, 52167}, -- Subtle Alicite
        [73232] = {52091, 52166}, -- Smooth Alicite
        [73233] = {52092, 52165}, -- Mystic Alicite
        [73234] = {52093, 52164}, -- Quick Alicite
        [73239] = {52094, 52163}, -- Fractured Alicite
        [73240] = {52095, 52162}, -- Sovereign Nightstone
        [73241] = {52096, 52161}, -- Shifting Nightstone
        [73242] = {52097, 52160}, -- Defender's Nightstone
        [73243] = {52098, 52159}, -- Timeless Nightstone
        [73244] = {52099, 52158}, -- Guardian's Nightstone
        [73245] = {52100, 52157}, -- Purified Nightstone
        [73246] = {52101, 52156}, -- Etched Nightstone
        [73247] = {52102, 52155}, -- Glinting Nightstone
        [73248] = {52103, 52154}, -- Retaliating Nightstone
        [73249] = {52104, 52153}, -- Veiled Nightstone
        [73250] = {52105, 52152}, -- Accurate Nightstone
        [73258] = {52106, 52151}, -- Polished Hessonite
        [73259] = {52107, 52150}, -- Resolute Hessonite
        [73260] = {52108, 52149}, -- Inscribed Hessonite
        [73262] = {52109, 52148}, -- Deadly Hessonite
        [73263] = {52110, 52147}, -- Potent Hessonite
        [73264] = {52111, 52146}, -- Fierce Hessonite
        [73265] = {52112, 52145}, -- Deft Hessonite
        [73266] = {52113, 52144}, -- Reckless Hessonite
        [73267] = {52114, 52143}, -- Skillful Hessonite
        [73268] = {52115, 52142}, -- Adept Hessonite
        [73269] = {52116, 52141}, -- Fine Hessonite
        [73270] = {52117, 52140}, -- Artful Hessonite
        [73271] = {52118, 52139}, -- Keen Hessonite
        [73272] = {52119, 52138}, -- Regal Jasper
        [73273] = {52120, 52137}, -- Nimble Jasper
        [73274] = {52121, 52136}, -- Jagged Jasper
        [73275] = {52122, 52135}, -- Piercing Jasper
        [73276] = {52123, 52134}, -- Steady Jasper
        [73277] = {52124, 52133}, -- Forceful Jasper
        [73278] = {52125, 52132}, -- Lightning Jasper
        [73279] = {52126, 52131}, -- Puissant Jasper
        [73280] = {52127, 52130}, -- Zen Jasper
        [73281] = {52128, 52129}, -- Sensei's Jasper
    },
    [2520] = { -- Pandaria Jewelcrafting
        [107598] = {76513, 76580}, -- Balanced Alexandrite
        [107599] = {76511, 76578}, -- Effulgent Alexandrite
        [107600] = {76519, 76585}, -- Energized Alexandrite
        [107601] = {76522, 76588}, -- Forceful Alexandrite
        [107602] = {76520, 76586}, -- Jagged Alexandrite
        [107604] = {76509, 76576}, -- Lightning Alexandrite
        [107605] = {76507, 76574}, -- Misty Alexandrite
        [107606] = {93706, 93707}, -- Nimble Alexandrite
        [107607] = {76508, 76575}, -- Piercing Alexandrite
        [107608] = {76524, 76590}, -- Puissant Alexandrite
        [107609] = {76517, 76583}, -- Radiant Alexandrite
        [107610] = {76521, 76587}, -- Regal Alexandrite
        [107611] = {76510, 76577}, -- Sensei's Alexandrite
        [107612] = {76518, 76584}, -- Shattered Alexandrite
        [107613] = {76525, 76591}, -- Steady Alexandrite
        [107614] = {76515, 76582}, -- Turbid Alexandrite
        [107615] = {76514, 76581}, -- Vivid Alexandrite
        [107616] = {76512, 76579}, -- Zen Alexandrite
        [107617] = {76502, 76570}, -- Rigid Lapis Lazuli
        [107619] = {76506, 76573}, -- Solid Lapis Lazuli
        [107620] = {76505, 76572}, -- Sparkling Lapis Lazuli
        [107621] = {76504, 76571}, -- Stormy Lapis Lazuli
        [107622] = {76564, 76630}, -- Bold Pandarian Garnet
        [107623] = {76562, 76628}, -- Brilliant Pandarian Garnet
        [107624] = {76560, 76626}, -- Delicate Pandarian Garnet
        [107625] = {76563, 76629}, -- Flashing Pandarian Garnet
        [107626] = {76561, 76627}, -- Precise Pandarian Garnet
        [107627] = {76549, 76615}, -- Accurate Roguestone
        [107628] = {76558, 76624}, -- Defender's Roguestone
        [107630] = {76552, 76618}, -- Etched Roguestone
        [107631] = {76548, 76614}, -- Glinting Roguestone
        [107632] = {76556, 76622}, -- Guardian's Roguestone
        [107633] = {76553, 76619}, -- Mysterious Roguestone
        [107634] = {76554, 76620}, -- Purified Roguestone
        [107635] = {76551, 76617}, -- Retaliating Roguestone
        [107636] = {76555, 76621}, -- Shifting Roguestone
        [107637] = {76559, 76625}, -- Sovereign Roguestone
        [107638] = {76557, 76623}, -- Timeless Roguestone
        [107639] = {76550, 76616}, -- Veiled Roguestone
        [107640] = {76568, 76634}, -- Fractured Sunstone
        [107641] = {76569, 76635}, -- Mystic Sunstone
        [107642] = {76567, 76633}, -- Quick Sunstone
        [107643] = {76565, 76631}, -- Smooth Sunstone
        [107644] = {76566, 76632}, -- Subtle Sunstone
        [107645] = {76538, 76604}, -- Adept Tiger Opal
        [107646] = {76540, 76606}, -- Artful Tiger Opal
        [107647] = {76533, 76599}, -- Champion's Tiger Opal
        [107648] = {76527, 76593}, -- Crafty Tiger Opal
        [107649] = {76526, 76592}, -- Deadly Tiger Opal
        [107650] = {76534, 76600}, -- Deft Tiger Opal
        [107651] = {76537, 76603}, -- Fierce Tiger Opal
        [107652] = {76541, 76607}, -- Fine Tiger Opal
        [107653] = {76529, 76595}, -- Inscribed Tiger Opal
        [107654] = {76539, 76605}, -- Keen Tiger Opal
        [107655] = {76543, 76609}, -- Lucent Tiger Opal
        [107656] = {76530, 76596}, -- Polished Tiger Opal
        [107657] = {76528, 76594}, -- Potent Tiger Opal
        [107658] = {76536, 76602}, -- Reckless Tiger Opal
        [107659] = {76531, 76597}, -- Resolute Tiger Opal
        [107660] = {76547, 76613}, -- Resplendent Tiger Opal
        [107661] = {76542, 76608}, -- Skillful Tiger Opal
        [107662] = {76546, 76612}, -- Splendid Tiger Opal
        [107663] = {76532, 76598}, -- Stalwart Tiger Opal
        [107665] = {76544, 76610}, -- Tenuous Tiger Opal
        [107666] = {76535, 76601}, -- Wicked Tiger Opal
        [107667] = {76545, 76611}, -- Willful Tiger Opal
        [130655] = {89675, 89676}, -- Tense Roguestone
        [130656] = {89678, 89679}, -- Assassin's Roguestone
    },
}

local byRecipe, byNormalItem = {}, {}
for skillLineID, recipes in pairs(scopes) do
    for recipeID, pair in pairs(recipes) do
        local rule = {recipeID = recipeID, skillLineID = skillLineID, normalItemID = pair[1], perfectItemID = pair[2]}
        byRecipe[recipeID] = rule
        byNormalItem[pair[1]] = rule
    end
end

-- These builds have distinct spell loot entries and one matching Perfect
-- item per original cut name. Later clients renamed or retired some cuts.
local wrathByRecipe, wrathByNormalItem = {}, {}
for recipeID, pair in pairs({
    [53832] = {39905, 41434}, [53834] = {39911, 41438}, [53835] = {39906, 41433},
    [53843] = {39907, 41439}, [53845] = {39909, 41436}, [53852] = {39912, 41444},
    [53853] = {39914, 41448}, [53855] = {39916, 41449}, [53860] = {39935, 41460},
    [53861] = {39942, 41462}, [53862] = {39936, 41452}, [53863] = {39941, 41457},
    [53864] = {39943, 41459}, [53866] = {39937, 41450}, [53867] = {39944, 41454},
    [53868] = {39938, 41458}, [53870] = {39933, 41456}, [53877] = {39952, 41484},
    [53878] = {39953, 41491}, [53879] = {39954, 41493}, [53880] = {39955, 41485},
    [53881] = {39946, 41494}, [53886] = {39960, 41429}, [53887] = {39961, 41496},
    [53888] = {39962, 41487}, [53889] = {39963, 41501}, [53890] = {39964, 41500},
    [53891] = {39965, 41490}, [53894] = {39968, 41479}, [53916] = {39974, 41468},
    [53918] = {39976, 41464}, [53921] = {39979, 41473}, [53922] = {39980, 41470},
    [53923] = {39981, 41475}, [53924] = {39982, 41480}, [53925] = {39983, 41467},
    [53926] = {39984, 41463}, [53927] = {39985, 41477}, [53928] = {39986, 41469},
    [53929] = {39988, 41471}, [53930] = {39989, 41465}, [53931] = {39990, 41472},
    [53932] = {39991, 41478}, [53940] = {39920, 41442}, [53941] = {39927, 41440},
}) do
    local rule = {recipeID = recipeID, skillLineID = 2522, normalItemID = pair[1], perfectItemID = pair[2]}
    wrathByRecipe[recipeID], wrathByNormalItem[pair[1]] = rule, rule
end

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function supported()
    return FC.target == "retail" or FC.target == "classic"
end

local function historicalWrathCut(rule)
    if not rule or (FC.enchantingTarget or FC.target) ~= "classic" or type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or not safe(build) then return end
    build = tonumber(build)
    if version == "3.4.3" and build == 54261 or version == "3.4.5" and build == 63697 then return rule end
end

local function copy(rule, professionID)
    if not rule or not safe(professionID) or (professionID ~= jewelcrafting and professionID ~= rule.skillLineID) then return end
    local availabilityUnverified = unverifiedPerfectCuts[rule.recipeID]
    return {kind = "gem-cut", recipeID = rule.recipeID, skillLineID = rule.skillLineID,
        normalItemID = rule.normalItemID, perfectItemID = not availabilityUnverified and rule.perfectItemID or nil,
        perfectAvailabilityUnverified = availabilityUnverified}
end

function Gems.Get(recipeID, professionID)
    if supported() and safe(recipeID) and type(recipeID) == "number" then
        return copy(historicalWrathCut(wrathByRecipe[recipeID]) or byRecipe[recipeID], professionID)
    end
end

-- The effect item shown in the schematic is the ore being consumed.
local massProspecting = {
    [225902] = {2518, 123918}, -- Leystone
    [225904] = {2518, 123919}, -- Felslate
    [247761] = {2518, 151564}, -- Empyrium
    [256611] = {2517, 152512}, -- Monelite
    [256613] = {2517, 152579}, -- Storm Silver
    [256622] = {2517, 152513}, -- Platinum
    [300619] = {2517, 168185}, -- Osmenite
    [311948] = {2757, 171828}, -- Laestrite
    [311949] = {2757, 171829}, -- Solenium
    [311950] = {2757, 171830}, -- Oxxein
    [311951] = {2757, 171831}, -- Phaedrum
    [311952] = {2757, 171832}, -- Sinvyr
    [311953] = {2757, 171833}, -- Elethium
    [359492] = {2757, 187700}, -- Progenium
}

function Gems.GetMassProspecting(recipeID, professionID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(professionID) then return end
    local recipe = massProspecting[recipeID]
    if not recipe or (professionID ~= jewelcrafting and professionID ~= recipe[1]) then return end
    return {recipeID = recipeID, kind = "mass-prospecting", skillLineID = recipe[1],
        inputItemID = recipe[2], inputQuantity = 20}
end

local algariJewelcrafting, glitteringGemdust = 2879, 214043
local algariCuts = {}
-- The four 30-point Gemcutting perks use spell labels 3149–3152. Those
-- labels include prisms, so verify each eligible cut's recipe category and
-- its three output variants in SkillLineAbility and CraftingDataItemQuality.
for perkID, cuts in pairs({
    [11130] = {[434553] = 213465, [434554] = 213468, [434555] = 213471, [434563] = 213474}, -- Sapphire
    [11146] = {[434549] = 213462, [434550] = 213453, [434551] = 213456, [434552] = 213459}, -- Ruby
    [11162] = {[434545] = 213489, [434546] = 213492, [434547] = 213498, [434548] = 213495}, -- Onyx
    [11178] = {[434541] = 213477, [434542] = 213486, [434543] = 213480, [434544] = 213483}, -- Emerald
}) do
    local effects = {{kind = "gemcutting-dust", perkID = perkID, itemID = glitteringGemdust, guaranteed = false}}
    for recipeID, firstItemID in pairs(cuts) do
        algariCuts[recipeID] = {firstItemID = firstItemID, effects = effects}
    end
end

function Gems.ReadGemcuttingSideOutput(recipe)
    if FC.target ~= "retail" or not safe(recipe) or type(recipe) ~= "table" or (canaccesstable and not canaccesstable(recipe))
        or not safe(recipe.legacy) or recipe.legacy or not safe(recipe.outputKind)
        or (recipe.outputKind and recipe.outputKind ~= "item") then return end
    local recipeID, professionID, itemID = recipe.recipeID, recipe.professionId, recipe.outputItemID
    if not safe(recipeID) or type(recipeID) ~= "number" or not safe(professionID) or not safe(itemID)
        or (professionID ~= nil and professionID ~= jewelcrafting and professionID ~= algariJewelcrafting) then return end
    local cut, salvage = algariCuts[recipeID], FC.CraftOutputSalvage
    if not cut or not salvage then return end
    if itemID ~= nil and (type(itemID) ~= "number" or not (itemID >= cut.firstItemID and itemID <= cut.firstItemID + 2)
        or itemID % 1 ~= 0) then return end

    local config = salvage.ReadContext(recipeID, algariJewelcrafting, true)
    if not config then return end
    local effects = {}
    salvage.AppendEarned(effects, config, cut.effects)
    if #effects > 0 then return {effects = effects} end
end

local dragonIslesJewelcrafting = 2829
-- Exact crafted container variants from CraftingDataItemQuality. ItemSparse
-- describes their gem families. These materials are loot from opening.
local dragonGemHoards = {
    [374546] = {192888, 202048, 202054, gemItemID = 192852}, -- Queen's Gift
    [374547] = {192889, 202049, 202055, gemItemID = 192859}, -- Dreamer's Vision
    [374548] = {192890, 202050, 202056, gemItemID = 192856}, -- Keeper's Glory
    [374549] = {192891, 202051, 202057, gemItemID = 192862}, -- Earthwarden's Prize
    [374550] = {192892, 202052, 202058, gemItemID = 192866}, -- Timewatcher's Patience
    [374551] = {192893}, -- Jeweled Dragon's Heart
}
local hoardYieldPerks = {
    {kind = "gem-hoard-yield", perkID = 5312},
    {kind = "gem-hoard-further-yield", perkID = 5317},
}

function Gems.GetGemHoardOpening(recipe)
    if FC.target ~= "retail" or not safe(recipe) or type(recipe) ~= "table" or (canaccesstable and not canaccesstable(recipe))
        or not safe(recipe.legacy) or recipe.legacy or not safe(recipe.outputKind)
        or (recipe.outputKind and recipe.outputKind ~= "item") then return end
    local recipeID, parent, child, itemID = recipe.recipeID, recipe.professionId, recipe.professionSkillLineID, recipe.outputItemID
    if not safe(recipeID) or type(recipeID) ~= "number" or not safe(parent) or not safe(child) or not safe(itemID)
        or (parent ~= nil and parent ~= jewelcrafting and parent ~= dragonIslesJewelcrafting)
        or (child ~= nil and child ~= jewelcrafting and child ~= dragonIslesJewelcrafting) then return end
    local hoard = dragonGemHoards[recipeID]
    if not hoard or (itemID ~= nil and itemID ~= hoard[1] and itemID ~= hoard[2] and itemID ~= hoard[3]) then return end
    return {recipeID = recipeID, gemItemID = hoard.gemItemID}
end

function Gems.ReadGemHoardOpeningPerks(recipeID)
    local salvage = FC.CraftOutputSalvage
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not dragonGemHoards[recipeID] or not salvage then return end
    local config = salvage.ReadContext(recipeID, dragonIslesJewelcrafting, true)
    if not config then return end
    local perks = {}
    salvage.AppendEarned(perks, config, hoardYieldPerks)
    if #perks > 0 then return perks end
end

-- Some Classic rows lack a recipe link. The exact normal item has
-- one producer in the pinned Jewelcrafting recipe list.
function Gems.GetByNormalItem(itemID, professionID)
    if FC.target == "classic" and safe(itemID) and type(itemID) == "number" then
        return copy(historicalWrathCut(wrathByNormalItem[itemID]) or byNormalItem[itemID], professionID)
    end
end

local function knownPerfectionRank(skillLineID, knowsSpell)
    if FC.target ~= "classic" or type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or not safe(build) then return end
    local builds = perfectionRankBuilds[version]
    local highest = builds and builds[tonumber(build)]
    if not highest then return end
    local first = firstRankBySkillLine[skillLineID]
    for rank = highest, first, -1 do
        local spellID = perfectionRankSpells[rank]
        if knowsSpell(spellID) == true then return spellID end
    end
end

local function questCompleted(questID)
    local ok, completed = pcall(C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted, questID)
    if not (ok and safe(completed) and type(completed) == "boolean") then
        ok, completed = pcall(_G.IsQuestFlaggedCompleted, questID)
    end
    if ok and safe(completed) and type(completed) == "boolean" then return completed end
end

local function hasNoPerfectionQuest()
    for _, questID in ipairs(gemPerfectionQuests) do
        if questCompleted(questID) ~= false then return false end
    end
    return true
end

function Gems.Read(recipeID, professionID)
    local rule = Gems.Get(recipeID, professionID)
    local knowsSpell = FC.CraftOutput and FC.CraftOutput.KnowsSpell
    if rule and not rule.perfectAvailabilityUnverified and knowsSpell then
        local known
        if rule.skillLineID == 2522 then known = knowsSpell(gemPerfection) end
        local spellID = known == true and gemPerfection or knownPerfectionRank(rule.skillLineID, knowsSpell)
        if spellID then
            rule.masterySpellID, rule.masteryActive = spellID, true
        elseif known == false and historicalWrathCut(wrathByRecipe[recipeID]) and hasNoPerfectionQuest() then
            rule.masterySpellID, rule.masteryActive = gemPerfection, false
        end
    end
    return rule
end
