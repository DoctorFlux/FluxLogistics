local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Inscription = {}
FC.CraftOutputInscription = Inscription

local profession, assortedGlyphs = 773, 141644

-- Both Retail pins list the same random craft-loot effect and a separate
-- discovery script. Assorted Glyphs is the result shown in the schematic.
local inkResearch = {
    [165304] = 2514, -- Midnight Ink
    [165456] = 2514, -- Lion's Ink
    [165460] = 2514, -- Jadefire Ink
    [165461] = 2514, -- Celestial Ink
    [165463] = 2514, -- Shimmering Ink
    [165464] = 2513, -- Ethereal Ink
    [165465] = 2512, -- Ink of the Sea
    [165466] = 2511, -- Blackfallow Ink
    [165467] = 2510, -- Ink of Dreams
    [165564] = 2514, -- Moonglow Ink
}

-- The first six spells also have matching craft-loot rows in Mists Classic.
-- Dragon Isles Bundle O' Cards and fortune cards instead make a usable item.
local classicCards = {
    [59502] = {2514, 44316}, -- Darkmoon Card
    [59503] = {2513, 44317}, -- Greater Darkmoon Card
    [59504] = {2512, 44318}, -- Darkmoon Card of the North
    [86615] = {2511, 61987}, -- Darkmoon Card of Destruction
    [111830] = {2510, 79318}, -- Darkmoon Card of Mists
    [130407] = {2510, 79318}, -- Mystery of the Mists
}
local retailCards = {
    [163294] = {2509, 112270}, -- Darkmoon Card of Draenor
    [191659] = {2508, 128712}, -- Darkmoon Card of the Legion, rank 1
    [192859] = {2508, 128712}, -- rank 2
    [192890] = {2508, 128712}, -- rank 3
    [278527] = {2507, 153598}, -- Darkmoon Card of War, rank 1
    [256245] = {2507, 153598}, -- rank 2
    [256246] = {2507, 153598}, -- rank 3
    [311441] = {2756, 173066}, -- Darkmoon Card of Death
    [324035] = {2756, 177874}, -- Darkmoon Card of Voracity
    [324036] = {2756, 177876}, -- Darkmoon Card of Repose
    [324037] = {2756, 177875}, -- Darkmoon Card of Putrescence
    [324039] = {2756, 177873}, -- Darkmoon Card of the Indomitable
}

-- These display pieces correspond to spell loot. The finished cards can be
-- used to assemble a deck and are the inventory items emitted by the craft.
local tarotCards = {
    [48247] = {37168, {37140, 37143, 37156}}, -- Mysterious Tarot, Rogues
    [59480] = {44142, {37145, 37147, 37159, 37160}}, -- Strange Tarot, Swords
    [59487] = {44161, {44165, 44144, 44145, 44146, 44147}}, -- Arcane Tarot, Mages
    [59491] = {44163, {44143, 44154, 44155, 44156, 44157}}, -- Shadowy Tarot, Demons
}
local tarotBuilds = {
    classic = {
        ["3.4.3"] = {[54261] = 0},
        ["3.4.5"] = {[63697] = 0},
        ["4.4.2"] = {[60895] = 1},
        ["5.5.4"] = {[70631] = 1, [71060] = 1, [71089] = 1},
    },
    retail = {
        ["12.1.5"] = {[70961] = 1},
        ["12.1.7"] = {[71138] = 1},
    },
}
-- Their craft effects roll the book or partial receipt itself. The item-use
-- spells transform the player or combine a matching pair after the craft.
local otherRecipes = {
    [64051] = {skillLineID = 2512, kind = "ritual-book", nominalItemID = 45854, nominalQuantity = 1,
        classic = true, knownItemIDs = {45850, 45851, 45852, 45853}},
    [176513] = {skillLineID = 2509, kind = "merchant-receipt", nominalItemID = 119126, nominalQuantity = 2,
        knownItemIDs = {118592, 119094, 119095, 119096, 119097, 119098, 119099, 119100, 119101, 119102}},
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function matchesProfession(professionID, skillLineID)
    return skillLineID and (professionID == profession or professionID == skillLineID)
end

local scrollOfWisdomRecipe, scrollOfWisdomItem, pandariaInscription = 112996, 79731, 2510
local scrollOfWisdomBuilds = {
    ["5.5.4"] = {[70631] = "classic", [71060] = "classic", [71089] = "classic"},
    ["12.1.5"] = {[70961] = "retail"},
    ["12.1.7"] = {[71138] = "retail"},
}

local function scrollOfWisdomTarget(recipe)
    if not safe(recipe) or type(recipe) ~= "table" or (canaccesstable and not canaccesstable(recipe))
        or not safe(recipe.legacy) or not safe(recipe.outputItemID) or recipe.outputItemID ~= scrollOfWisdomItem
        or not safe(recipe.outputKind) or (recipe.outputKind and recipe.outputKind ~= "item")
        or not safe(recipe.recipeLevel) or recipe.recipeLevel ~= nil
        or not safe(recipe.learned) or recipe.learned == false then return end
    local recipeID
    if recipe.legacy then
        if not safe(recipe.legacySpellID) then return end
        recipeID = recipe.legacySpellID
    else
        if not safe(recipe.recipeID) or not safe(recipe.id) then return end
        recipeID = recipe.recipeID or recipe.id
    end
    if recipeID ~= scrollOfWisdomRecipe or not safe(recipe.professionId)
        or not safe(recipe.professionSkillLineID) then return end

    local target = FC.enchantingTarget or FC.target
    if target ~= "classic" and target ~= "retail" or target == "retail" and recipe.legacy then return end
    local child = target == "retail" and pandariaInscription or profession
    local skillLine = FC.CraftOutput and FC.CraftOutput.ProfessionID(recipe)
    if not matchesProfession(skillLine, child) then return end
    local declared = recipe.professionId
    if declared and not matchesProfession(declared, child) then
        local normalize = recipe.legacy and FC.Clients and FC.Clients.ProfessionSkillLineID
        if not normalize or normalize(declared, recipe.professionName) ~= profession then return end
    end

    if type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not ok or not safe(version) or not safe(build) then return end
    local builds = scrollOfWisdomBuilds[version]
    if builds and builds[tonumber(build)] == target then return target end
end

function Inscription.ReadScrollOfWisdomYield(recipe)
    -- Both client families create one inventory reagent.
    if scrollOfWisdomTarget(recipe) then return 1, 1 end
end

function Inscription.GetScrollOfWisdomResearch(recipe)
    -- The Mists cast also has a separate glyph discovery script. It expands
    -- to older glyphs only after the new Pandaria glyphs have been learned.
    if scrollOfWisdomTarget(recipe) == "classic" then
        return {recipeID = scrollOfWisdomRecipe, itemID = scrollOfWisdomItem, olderGlyphsAfterPandaria = true}
    end
end

-- Both Retail pins list these 20-material recipes in SkillLineAbility and
-- SpellReagents, with craft-loot effect 157 in SpellEffect. The third column
-- is the display item when it differs from the consumed material.
local massMilling = {
    [190381] = {2509, 109124, 114931}, -- Frostweed
    [190382] = {2509, 109125, 114931}, -- Fireweed
    [190383] = {2509, 109126, 114931}, -- Gorgrond Flytrap
    [190384] = {2509, 109127, 114931}, -- Starflower
    [190385] = {2509, 109128, 114931}, -- Nagrand Arrowbloom
    [190386] = {2509, 109129, 114931}, -- Talador Orchid
    [209658] = {2508, 124101, 129100}, -- Aethril
    [209659] = {2508, 124102, 136926}, -- Dreamleaf
    [209660] = {2508, 124103, 128304}, -- Foxflower
    [209661] = {2508, 124104, 129032}, -- Fjarnskaggl
    [209662] = {2508, 124105, 129032}, -- Starlight Rose
    [209664] = {2508, 124106, 129034}, -- Felwort
    [210116] = {2508, 128304, 129032}, -- Yseralline Seeds
    [247861] = {2508, 151565, 129034}, -- Astral Glory
    [256217] = {2507, 152505}, -- Riverbud
    [256218] = {2507, 152506}, -- Star Moss
    [256219] = {2507, 152507}, -- Akunda's Bite
    [256220] = {2507, 152508}, -- Winter's Kiss
    [256221] = {2507, 152509}, -- Siren's Pollen
    [256223] = {2507, 152511}, -- Sea Stalk
    [256308] = {2507, 152510}, -- Anchor Weed
    [298927] = {2507, 168487}, -- Zin'anthid
    [311413] = {2756, 169701}, -- Death Blossom
    [311414] = {2756, 170554}, -- Vigil's Torch
    [311415] = {2756, 168583}, -- Widowbloom
    [311416] = {2756, 168589}, -- Marrowroot
    [311417] = {2756, 168586}, -- Rising Glory
    [311418] = {2756, 171315}, -- Nightshade
    [359490] = {2756, 187699}, -- First Flower
}

function Inscription.GetMassMilling(recipeID, professionID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(professionID) then return end
    local recipe = massMilling[recipeID]
    if not recipe or not matchesProfession(professionID, recipe[1]) then return end
    return {recipeID = recipeID, kind = "mass-milling", skillLineID = recipe[1], inputItemID = recipe[2],
        inputQuantity = 20, nominalItemID = recipe[3] or recipe[2]}
end

-- Both Retail pins list these exact selected materials in ItemSalvageLoot
-- 13, 67 and 242. The treasure records do not specify output grade or amount.
local selectedMilling = {
    [382981] = {quantity = 5, fish = 200061, pigments = {
        [191460] = 198421, [191461] = 198421, [191462] = 198421, -- Hochenblume
        [191464] = 198418, [191465] = 198418, [191466] = 198418, -- Saxifrage
        [191467] = 198412, [191468] = 198412, [191469] = 198412, -- Bubble Poppy
        [191470] = 198415, [191471] = 198415, [191472] = 198415, -- Writhebark
    }},
    [444181] = {quantity = 10, fish = 220141, pigments = {
        [210796] = 222618, [210797] = 222618, [210798] = 222618, -- Mycobloom
        [210799] = 222612, [210800] = 222612, [210801] = 222612, -- Luredrop
        [210802] = 224800, [210803] = 224800, [210804] = 224800, -- Orbinid
        [210805] = 224803, [210806] = 224803, [210807] = 224803, -- Blessing Blossom
    }},
    [1269575] = {quantity = 10, pigments = {
        [236761] = 245807, [236767] = 245807, -- Tranquility Bloom
        [236770] = 245864, [236771] = 245864, -- Sanguithorn
        [236776] = 245803, [236777] = 245803, -- Argentleaf
        [236778] = 245866, [236779] = 245866, -- Mana Lily
    }},
}

function Inscription.ReadSelectedMilling(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(inputItemID) or type(inputItemID) ~= "number" then return end
    local rule = selectedMilling[recipeID]
    if not rule then return end
    local family, fish = rule.pigments[inputItemID], inputItemID == rule.fish
    if family or fish then
        return {recipeID = recipeID, inputItemID = inputItemID, conversion = {
            inputQuantity = rule.quantity, outputFamilyItemID = family, millingFish = fish or nil,
        }}
    end
end

-- Retail 12.1.5.70961 and 12.1.7.71138 tie these learned spells to
-- suit-specific salvage tables. Each suit has eight cards, Ace through Eight.
-- Transcribe accepts the other three suits from the same expansion.
local algariSuits = {ascension = 222681, vivacity = 222672, symbiosis = 222654, radiance = 222663}
local thalassianSuits = {void = 245838, rot = 245847, hunt = 245830, blood = 245856}
local thalassianInks = {[245802] = true, [245806] = true, [251923] = true}
local targetedCards = {
    [444224] = {algariSuits, "ascension", 2},
    [444225] = {algariSuits, "vivacity", 2},
    [444226] = {algariSuits, "symbiosis", 2},
    [444227] = {algariSuits, "radiance", 2},
    [1230078] = {thalassianSuits, "void", 1},
    [1230080] = {thalassianSuits, "rot", 1},
    [1230082] = {thalassianSuits, "hunt", 1},
    [1230084] = {thalassianSuits, "blood", 1},
    [1230079] = {thalassianSuits, "void", 2, thalassianInks},
    [1230081] = {thalassianSuits, "rot", 2, thalassianInks},
    [1230083] = {thalassianSuits, "hunt", 2, thalassianInks},
    [1230085] = {thalassianSuits, "blood", 2, thalassianInks},
}

local function canTranscribe(suits, outputSuit, inputItemID)
    for suit, firstCard in pairs(suits) do
        if suit ~= outputSuit and inputItemID >= firstCard and inputItemID < firstCard + 8 then return true end
    end
end

function Inscription.ReadTargetedCard(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(inputItemID) or type(inputItemID) ~= "number" or inputItemID % 1 ~= 0 then return end
    local rule = targetedCards[recipeID]
    if not rule then return end
    local suits, outputSuit, inputQuantity, inks = rule[1], rule[2], rule[3], rule[4]
    if inks then
        if not inks[inputItemID] then return end
    elseif not canTranscribe(suits, outputSuit, inputItemID) then
        return
    end
    local firstCard, outputItemIDs = suits[outputSuit], {}
    for offset = 0, 7 do outputItemIDs[offset + 1] = firstCard + offset end
    return {recipeID = recipeID, inputItemID = inputItemID,
        cardOutput = {suit = outputSuit, inputQuantity = inputQuantity, outputItemIDs = outputItemIDs}}
end

-- Dragon Isles ItemSalvageLoot tables 36-39 each accept eight cards.
-- Both Retail pins consume one card and send Aces to a separate loot table.
-- Neither table discloses the awarded item denomination or quantity.
local extractedElements = {
    [388274] = {"fire", {[194785] = true, [194786] = true, [194787] = true, [194788] = true,
        [194789] = true, [194790] = true, [194792] = true, [194799] = true}},
    [388280] = {"frost", {[194791] = true, [194793] = true, [194794] = true, [194795] = true,
        [194796] = true, [194797] = true, [194798] = true, [194800] = true}},
    [388281] = {"earth", {[194809] = true, [194810] = true, [194811] = true, [194812] = true,
        [194813] = true, [194814] = true, [194815] = true, [194816] = true}},
    [388282] = {"air", {[194801] = true, [194802] = true, [194803] = true, [194804] = true,
        [194805] = true, [194806] = true, [194807] = true, [194808] = true}},
}

function Inscription.ReadCardExtraction(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(inputItemID) or type(inputItemID) ~= "number" then return end
    local rule = extractedElements[recipeID]
    if rule and rule[2][inputItemID] then
        return {recipeID = recipeID, inputItemID = inputItemID, extraction = {element = rule[1], inputQuantity = 1}}
    end
end

local function tarotRule(recipeID, professionID, tarot)
    if not matchesProfession(professionID, 2514) or type(GetBuildInfo) ~= "function" then return end
    local ok, version, build = pcall(GetBuildInfo)
    if not (ok and safe(version) and safe(build)) then return end
    local builds = tarotBuilds[FC.target][version]
    local count = builds and builds[tonumber(build)]
    if not count then return end

    local rule = {recipeID = recipeID, skillLineID = 2514, kind = "tarot-card", nominalItemID = tarot[1]}
    if count > 0 then
        rule.nominalQuantity, rule.knownItemIDs = count, {}
        for index, itemID in ipairs(tarot[2]) do rule.knownItemIDs[index] = itemID end
    end
    return rule
end

function Inscription.Get(recipeID, professionID)
    local retail = FC.target == "retail"
    if not (retail or FC.target == "classic") or not safe(recipeID) or type(recipeID) ~= "number"
        or not safe(professionID) then return end
    local tarot = tarotCards[recipeID]
    if tarot then return tarotRule(recipeID, professionID, tarot) end
    local other = otherRecipes[recipeID]
    if other then
        if not (retail or other.classic) or not matchesProfession(professionID, other.skillLineID) then return end
        local items = {}
        for index, itemID in ipairs(other.knownItemIDs) do items[index] = itemID end
        return {recipeID = recipeID, skillLineID = other.skillLineID, kind = other.kind,
            nominalItemID = other.nominalItemID, nominalQuantity = retail and other.nominalQuantity or nil,
            knownItemIDs = items}
    end
    local card = classicCards[recipeID] or retail and retailCards[recipeID]
    local researchSkill = retail and inkResearch[recipeID]
    local skillLineID = card and card[1] or researchSkill
    if not matchesProfession(professionID, skillLineID) then return end

    local rule = {recipeID = recipeID, skillLineID = skillLineID, kind = card and "darkmoon-card" or "research",
        nominalItemID = card and card[2] or assortedGlyphs}
    -- The recipe text describes occasional blanks. The data does not give
    -- their rate or say whether a blank replaces the usual card.
    if recipeID == 311441 then rule.blankCardItemIDs = {177840, 177841, 177842, 177843} end
    return rule
end
