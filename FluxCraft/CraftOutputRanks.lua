local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Ranks = {}
FC.CraftOutputRanks = Ranks

-- Rank-specific game spell records describe extra output, with no numerical odds.
-- Each entry pairs the exact rank's casting spell with its produced item.
local legion = {
    [188300] = 127834, -- Ancient Healing Potion
    [188303] = 127835, -- Ancient Mana Potion
    [188306] = 127836, -- Ancient Rejuvenation Potion
    [188309] = 127837, -- Draught of Raw Magic
    [188312] = 127838, -- Sylvan Elixir
    [188315] = 127839, -- Avalanche Elixir
    [188318] = 127840, -- Skaggldrynk
    [188321] = 127841, -- Skystep Potion
    [188327] = 127843, -- Potion of Deadly Grace
    [188330] = 127844, -- Potion of the Old War
    [188333] = 127845, -- Unbending Potion
    [188336] = 127846, -- Leytorrent Potion
    [188339] = 127847, -- Flask of the Whispered Pact
    [188342] = 127848, -- Flask of the Seventh Demon
    [188345] = 127849, -- Flask of the Countless Armies
    [188348] = 127850, -- Flask of Ten Thousand Scars
    [188351] = 127851, -- Spirit Cauldron
    [229220] = 142117, -- Potion of Prolonged Power
    [247622] = 151608, -- Lightblood Elixir
    [247691] = 151609, -- Tears of the Naaru
    [251658] = 152615, -- Astral Healing Potion
}
local battleForAzerothAlchemy = {
    [252336] = 152557, -- Steelskin Potion
    [252340] = 152561, -- Potion of Replenishment
    [252343] = 152560, -- Potion of Bursting Blood
    [252346] = 152559, -- Potion of Rising Death
    [252350] = 152638, -- Flask of the Currents
    [252353] = 152639, -- Flask of Endless Fathoms
    [252356] = 152640, -- Flask of the Vast Horizon
    [252359] = 152641, -- Flask of the Undertow
    [252363] = 152634, -- Endless Tincture of Renewed Combat
    [252378] = 152636, -- Endless Tincture of Fractional Power
    [252384] = 152494, -- Coastal Healing Potion
    [252387] = 152495, -- Coastal Mana Potion
    [252390] = 163082, -- Coastal Rejuvenation Potion
    [252393] = 152496, -- Demitri's Draught of Deception
    [252396] = 152497, -- Lightfoot Potion
    [252399] = 152550, -- Sea Mist Potion
    [252402] = 152503, -- Potion of Concealment
    [276977] = 162519, -- Mystical Cauldron
    [279161] = 163223, -- Battle Potion of Agility
    [279164] = 163222, -- Battle Potion of Intellect
    [279167] = 163225, -- Battle Potion of Stamina
    [279170] = 163224, -- Battle Potion of Strength
    [287449] = 166270, -- Potion of the Unveiling Eye
    [298728] = 168529, -- Potion of Empowered Proximity
    [298731] = 168489, -- Superior Battle Potion of Agility
    [298736] = 168501, -- Superior Steelskin Potion
    [298743] = 168498, -- Superior Battle Potion of Intellect
    [298746] = 168506, -- Potion of Focused Resolve
    [298749] = 168499, -- Superior Battle Potion of Stamina
    [298752] = 168500, -- Superior Battle Potion of Strength
    [298845] = 168651, -- Greater Flask of the Currents
    [298848] = 168652, -- Greater Flask of Endless Fathoms
    [298852] = 168653, -- Greater Flask of the Vast Horizon
    [298855] = 168654, -- Greater Flask of the Undertow
    [298864] = 168656, -- Greater Mystical Cauldron
    [300751] = 169299, -- Potion of Unbridled Fury
    [300754] = 169300, -- Potion of Wild Mending
    [301312] = 169451, -- Abyssal Healing Potion
}
local battleForAzerothEngineering = {
    [255394] = 153490, -- F.R.I.E.D.
    [255397] = 153494, -- Thermo-Accelerated Plague Spreader
    [255409] = 153487, -- Organic Discombobulation Grenade
}
-- Both rank-three recipes switched from additional stones to lower reagent
-- requirements in 11.1.0, as recorded in Spell and SpellReagents.
local historicalAlchemistStones = {
    [252370] = 152637, -- Siren's Alchemist Stone
    [252381] = 152632, -- Surging Alchemist Stone
}
local silasAuras = {293945, 293946} -- Kul Tiran and Zandalari.

local smithingHammer, smithingHammerAura = 152839, 253205
local blacksmithing, battleForAzerothSmithing = 164, 2437

-- Both Retail pins list these Battle for Azeroth Blacksmithing weapon and
-- armor outputs. SkillLineAbility identifies the recipe expansion, and
-- SpellEffect and Item identify the exact output item and class.
local hammerGear = {
    [253113] = 152818, [253116] = 152819, [253117] = 152819, [253118] = 152819,
    [253125] = 152827, [253132] = 152831, [253135] = 152828, [253138] = 152832,
    [253141] = 152833, [253144] = 162652, [253149] = 162652, [253156] = 152835,
    [253157] = 152835, [253158] = 152835, [253159] = 152834, [253160] = 152834,
    [253161] = 152834, [253162] = 152802, [253165] = 152803, [253168] = 152804,
    [253171] = 152805, [253174] = 152806, [253177] = 152807, [253180] = 152808,
    [253183] = 152809, [253186] = 161888, [253187] = 162491, [253188] = 162464,
    [253190] = 161889, [253191] = 162492, [253192] = 162466, [256786] = 162652,
    [269421] = 159861, [269422] = 159861, [269423] = 159861, [269424] = 159860,
    [269425] = 159860, [269426] = 159860, [269444] = 159863, [269446] = 159863,
    [269447] = 159863, [269448] = 159865, [269449] = 159865, [269450] = 159865,
    [269451] = 159866, [269452] = 159866, [269453] = 159866, [269458] = 159851,
    [269459] = 159851, [269460] = 159851, [269464] = 159853, [269465] = 159853,
    [269466] = 159853, [269470] = 159855, [269471] = 159855, [269472] = 159855,
    [269476] = 159857, [269477] = 159857, [269478] = 159857, [269479] = 159858,
    [269480] = 159858, [269481] = 159858, [278131] = 162655, [278132] = 162655,
    [278133] = 162655, [282859] = 164652, [282860] = 164652, [282861] = 164652,
    [282862] = 164651, [282863] = 164651, [282864] = 164651, [282865] = 164719,
    [282866] = 164719, [282867] = 164719, [282868] = 164650, [282869] = 164650,
    [282870] = 164650, [282871] = 164649, [282872] = 164649, [282873] = 164649,
    [282876] = 164648, [282878] = 164648, [282879] = 164648, [282889] = 164657,
    [283237] = 164657, [283238] = 164657, [283239] = 164656, [283240] = 164656,
    [283241] = 164656, [283242] = 164655, [283243] = 164655, [283244] = 164655,
    [283245] = 164654, [283247] = 164654, [283248] = 164654, [283249] = 164653,
    [283250] = 164653, [283251] = 164653, [285081] = 165406, [285082] = 165379,
    [285089] = 165414, [285090] = 165389, [285097] = 165422, [285098] = 165397,
    [294748] = 167967, [294749] = 167967, [294750] = 167967, [294751] = 167969,
    [294752] = 167969, [294753] = 167969, [294754] = 167971, [294755] = 167971,
    [294756] = 167971, [294757] = 167991, [294758] = 167991, [294759] = 167991,
    [294760] = 167973, [294761] = 167973, [294762] = 167973, [294763] = 167965,
    [294764] = 167965, [294765] = 167965, [294766] = 167937, [294767] = 167937,
    [294768] = 167937, [294769] = 167939, [294770] = 167939, [294771] = 167939,
    [294772] = 167995, [294773] = 167995, [294774] = 167995, [294775] = 167989,
    [294776] = 167989, [294777] = 167989, [294778] = 167975, [294779] = 167975,
    [294780] = 167975, [298998] = 168677, [298999] = 168678, [299000] = 168679,
    [299001] = 168680, [299002] = 168681, [299003] = 168682, [304307] = 170285,
    [304308] = 170286, [304312] = 170287, [304314] = 170364, [304315] = 170288,
    [304317] = 170289, [304318] = 170294, [304320] = 170293, [304322] = 170292,
    [304323] = 170291, [304324] = 170290, [305838] = 170391, [305839] = 170390,
    [305840] = 170389, [305841] = 170388, [305842] = 170387, [305843] = 170386,
    [305844] = 170290, [305845] = 170290, [305846] = 170291, [305847] = 170291,
    [305848] = 170292, [305849] = 170292, [305850] = 170293, [305851] = 170293,
    [305852] = 170294, [305853] = 170294, [306078] = 170289, [306079] = 170289,
    [306080] = 170288, [306081] = 170288, [306082] = 170287, [306083] = 170287,
    [306084] = 170286, [306085] = 170286, [306086] = 170285, [306087] = 170285,
    [306310] = 170364, [306312] = 170364,
}

-- Legion Wild Transmutation ranks roll separate craft-loot tables. The
-- shared display item never identifies the material made by the cast.
local wildTransmutation = {[188800] = 1, [188801] = 2, [188802] = 3}

-- Retail 12.1.5 and 12.1.7 ship a craft treasure for each spell and no
-- fixed CraftedItemID. The spell's display item comes from EffectItemType.
local dragonConversions = {
    [370714] = {professionID = 171, skillLineID = 2823, mode = "decay", nominalItemID = 192182,
        inputItemID = 190331},
    [370715] = {professionID = 171, skillLineID = 2823, mode = "order", nominalItemID = 192181,
        inputItemID = 190324},
    [376563] = {professionID = 197, skillLineID = 2831, mode = "cutters", nominalItemID = 194537,
        inputItemID = 194125, leftBladeID = 194070, rightBladeID = 194069},
    [376564] = {professionID = 197, skillLineID = 2831, mode = "cutters", nominalItemID = 194538,
        inputItemID = 194126, leftBladeID = 198041, rightBladeID = 194065},
}

-- A direct Create Item spell produces the container. ItemSparse describes
-- what is inside and specifies the two pet sacs' inventory duration.
local transmutationContainers = {
    [213248] = 137590, [213249] = 137591, [213250] = 137592,
    [213251] = 137593, [213252] = 137593, [213253] = 137593,
    [213254] = 137594, [213255] = 137600, [213256] = 137599,
    [251305] = 160322, [251306] = 152580, [251309] = 152578,
    [251310] = 152580, [251311] = 152581, [251314] = 152582,
    [251808] = 160325, [251822] = 152581, [286547] = 165851,
}
local transmutationStockBuilds = {["12.1.5"] = 70961, ["12.1.7"] = 71138}
local containerContents = {
    [137590] = {skillLineID = 2479, items = {124437}, sideItemID = 137595}, -- Pile of Silk
    [137591] = {skillLineID = 2479, items = {124113, 124115}, sideItemID = 137595}, -- Pile of Skins
    [137592] = {skillLineID = 2479, items = {123918, 123919}, sideItemID = 137595}, -- Pile of Ore
    [137593] = {skillLineID = 2479, kind = "legion-herbs", sideItemID = 137596},
    [137594] = {skillLineID = 2479, kind = "legion-gems", sideItemID = 137597},
    [137600] = {skillLineID = 2479, kind = "pants", sideItemID = 137597},
    [137599] = {skillLineID = 2479, maturationDays = 7}, -- Pulsating Sac
    [160322] = {skillLineID = 2478, kind = "bfa-ore"},
    [152580] = {skillLineID = 2478, kind = "bfa-cloth"},
    [152578] = {skillLineID = 2478, kind = "bfa-herbs"},
    [152581] = {skillLineID = 2478, kind = "bfa-gems"},
    [152582] = {skillLineID = 2478, kind = "bfa-skins"},
    [160325] = {skillLineID = 2478, maturationDays = 7}, -- Quivering Sac
    [165851] = {skillLineID = 2478, kind = "anchors"},
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

function Ranks.GetWildTransmutation(recipeID, professionID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number" or not safe(professionID)
        or (professionID ~= 171 and professionID ~= 2479) then return end
    local rank = wildTransmutation[recipeID]
    if rank then
        return {recipeID = recipeID, kind = "wild-transmutation", skillLineID = 2479, nominalItemID = 141323,
            rank = rank, bonusPossible = rank == 3 or nil}
    end
end

function Ranks.GetDragonIslesConversion(recipeID, professionID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number" or not safe(professionID) then return end
    local recipe = dragonConversions[recipeID]
    if not recipe or (professionID ~= recipe.professionID and professionID ~= recipe.skillLineID) then return end
    local reagents = {{itemID = recipe.inputItemID, quantity = 1}}
    local blades
    if recipe.mode == "cutters" then
        reagents[2] = {itemID = 191239, quantity = 1}
        -- Both blades are reported from casts. The loot table itself is opaque.
        blades = {recipe.leftBladeID, recipe.rightBladeID}
    end
    return {recipeID = recipeID, kind = "dragon-conversion", skillLineID = recipe.skillLineID,
        nominalItemID = recipe.nominalItemID, mode = recipe.mode, reagents = reagents, reportedBladeItemIDs = blades}
end

local function professionMatches(recipe, parentID, childID)
    local parent, child = recipe.professionId, recipe.professionSkillLineID
    return safe(parent) and (parent == nil or parent == parentID or parent == childID)
        and safe(child) and (child == nil or child == parentID or child == childID)
end

local function transmutationContents(recipe)
    if FC.target ~= "retail" or not readableTable(recipe) or not safe(recipe.legacy) or recipe.legacy
        or not safe(recipe.recipeID) or not safe(recipe.id) or not safe(recipe.outputItemID)
        or not safe(recipe.outputKind) or (recipe.outputKind and recipe.outputKind ~= "item") then return end
    local recipeID, itemID = recipe.recipeID or recipe.id, recipe.outputItemID
    if type(recipeID) ~= "number" or type(itemID) ~= "number" or transmutationContainers[recipeID] ~= itemID then return end
    local contents = containerContents[itemID]
    if not contents or not professionMatches(recipe, 171, contents.skillLineID) then return end
    return contents, itemID
end

function Ranks.GetTransmutationOpening(recipe)
    local contents, itemID = transmutationContents(recipe)
    if not contents then return end
    local items
    if contents.items then
        items = {}
        for index, resultItemID in ipairs(contents.items) do items[index] = resultItemID end
    end
    return {itemID = itemID, kind = contents.kind, items = items, sideItemID = contents.sideItemID,
        maturationDays = contents.maturationDays}
end

function Ranks.ReadTransmutationContainerYield(recipe)
    if type(GetBuildInfo) ~= "function" or not transmutationContents(recipe) then return end
    if recipe.professionId == nil and recipe.professionSkillLineID == nil then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or not safe(build) then return end
    local verifiedBuild = transmutationStockBuilds[version]
    if verifiedBuild and verifiedBuild == tonumber(build) then return 1, 1 end
end

function Ranks.SmithingHammerRecipe(recipe)
    if FC.target ~= "retail" or not readableTable(recipe) or not safe(recipe.legacy) or recipe.legacy
        or not safe(recipe.recipeID) or not safe(recipe.id) or not safe(recipe.outputItemID)
        or not safe(recipe.outputKind) or recipe.outputKind ~= "item" then return end
    local recipeID, itemID = recipe.recipeID or recipe.id, recipe.outputItemID
    if type(recipeID) ~= "number" or type(itemID) ~= "number" or hammerGear[recipeID] ~= itemID
        or not professionMatches(recipe, blacksmithing, battleForAzerothSmithing) then return end
    local info = recipe.info
    if not safe(info) or not safe(recipe.learned) or recipe.learned == false then return end
    if info ~= nil and (not readableTable(info) or not safe(info.learned) or info.learned ~= true
        or not safe(info.recipeID) or info.recipeID and info.recipeID ~= recipeID
        or not safe(info.isRecraft) or info.isRecraft) then return end
    if info or recipe.learned == true then return recipeID end
end

local function call(api, name, ...)
    local fn = api and api[name]
    if type(fn) ~= "function" then return end
    local ok, value = pcall(fn, ...)
    if ok and safe(value) then return value end
end

function Ranks.ReadSmithingHammer(recipeID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number" or not hammerGear[recipeID] then return end
    local catalog = FC.Catalog
    if catalog and catalog.IsForeignSession and call(catalog, "IsForeignSession") ~= false then return end
    local count = call(C_Item, "GetItemCount", smithingHammer, false, false, false, false)
    if not (type(count) == "number" and count > 0) and call(C_Item, "IsEquippedItem", smithingHammer) ~= true then return end
    local info = call(C_TradeSkillUI, "GetRecipeInfo", recipeID)
    if readableTable(info) and ((safe(info.recipeID) and info.recipeID and info.recipeID ~= recipeID)
        or (safe(info.learned) and info.learned == false) or (safe(info.isRecraft) and info.isRecraft)) then return end
    local level = call(_G, "UnitLevel", "player")
    local output = FC.CraftOutput
    local rank = output and output.ReadChildProfessionRank
        and output.ReadChildProfessionRank(recipeID, battleForAzerothSmithing, blacksmithing)
    if (type(level) == "number" and level > 0 and level < 50) or (rank and rank < 150) then return "requirements" end
    if type(level) == "number" and level >= 50 and rank and rank >= 150
        and readableTable(info) and safe(info.recipeID) and info.recipeID == recipeID
        and safe(info.learned) and info.learned == true and safe(info.isRecraft) then
        -- The pickup effect is separate from the repair and equipment-stat
        -- effects. A readable player aura establishes current activation.
        local aura = call(C_UnitAuras, "GetPlayerAuraBySpellID", smithingHammerAura)
        if readableTable(aura) and safe(aura.spellId) and aura.spellId == smithingHammerAura then return "active" end
    end
    return "carried"
end

local function hasHistoricalStoneBonus(clientMajor)
    if clientMajor < 8 or clientMajor > 11 or not WOW_PROJECT_MAINLINE
        or WOW_PROJECT_ID ~= WOW_PROJECT_MAINLINE or type(GetBuildInfo) ~= "function" then return false end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or type(version) ~= "string" or not safe(build) then return false end
    local major, minor = version:match("^(%d+)%.(%d+)%.%d+$")
    build = tonumber(build)
    return tonumber(major) == clientMajor and build ~= nil and build >= 27178
        and (clientMajor < 11 or tonumber(minor) == 0)
end

function Ranks.HasSilasBoost()
    local getAura = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    if type(getAura) ~= "function" then return end
    local allReadable = true
    for _, spellID in ipairs(silasAuras) do
        local ok, aura = pcall(getAura, spellID)
        if ok and safe(aura) then
            if type(aura) == "table" then return true end
        else
            allReadable = false
        end
    end
    if allReadable then return false end
end

function Ranks.Read(recipe, spellID, itemID, clientMajor)
    if not (itemID and spellID and clientMajor and clientMajor >= 7) or recipe.legacy
        or not safe(recipe.learned) or recipe.learned == false then return end
    local info = recipe.info
    if not readableTable(info) then info = nil end
    if info and (not safe(info.recipeID) or info.recipeID ~= nil and info.recipeID ~= spellID
        or not safe(info.learned) or info.learned == false) then return end
    if recipe.learned ~= true and (not info or info.learned ~= true) then return end
    if legion[spellID] == itemID and professionMatches(recipe, 171, 2479)
        or clientMajor >= 8 and battleForAzerothEngineering[spellID] == itemID and professionMatches(recipe, 202, 2499)
        or historicalAlchemistStones[spellID] == itemID and professionMatches(recipe, 171, 2478)
            and hasHistoricalStoneBonus(clientMajor) then
        return {source = "recipe-rank", bonusKnown = true, bonusPossible = true}
    end
    if clientMajor >= 8 and battleForAzerothAlchemy[spellID] == itemID and professionMatches(recipe, 171, 2478) then
        return {source = Ranks.HasSilasBoost() and "silas" or "recipe-rank", bonusKnown = true, bonusPossible = true}
    end
end
