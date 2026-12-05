local _, FC = ...
if FC.disabled and not FC.enchantingTarget then return end

local Cooking = {}
FC.CraftOutputCooking = Cooking
local cookingSkillLineID = 185

-- Retail Spell descriptions identify these recipes as having skill-dependent servings.
-- SkillLineAbility and SpellEffect/CraftingData confirm the child skill and output item.
local servingRecipes = {
    [2543] = { -- Draenor Cooking
        [160958] = 111431, -- Hearty Elekk Steak
        [160962] = 111433, -- Blackrock Ham
        [160966] = 111434, -- Pan-Seared Talbuk
        [160968] = 111436, -- Braised Riverbeast
        [160969] = 111437, -- Rylak Crepes
        [160971] = 111438, -- Clefthoof Sausages
        [160973] = 111439, -- Steamed Scorpion
        [160978] = 111441, -- Grilled Gulper
        [160979] = 111442, -- Sturgeon Stew
        [160981] = 111444, -- Fat Sleeper Cakes
        [160982] = 111445, -- Fiery Calamari
        [160983] = 111446, -- Skulker Chowder
        [160984] = 111447, -- Talador Surf and Turf
        [160986] = 111449, -- Blackrock Barbecue
        [160987] = 111450, -- Frosty Stew
        [160989] = 111452, -- Sleeper Surprise
        [160999] = 111453, -- Calamari Crepes
        [161000] = 111454, -- Gorgrond Chowder
        [161001] = 111455, -- Saberfish Broth
        [161002] = 111456, -- Grilled Saberfish
        [173978] = 111457, -- Feast of Blood
        [173979] = 111458, -- Feast of the Waters
    },
    [2824] = { -- Dragon Isles Cooking
        [381365] = 197758, -- Twice-Baked Potato
        [381367] = 197759, -- Cheese and Quackers
        [381368] = 197760, -- Mackerel Snackerel
        [381369] = 197761, -- Probably Protein
        [381370] = 197762, -- Sweet and Sour Clam Chowder
        [381371] = 197763, -- Breakfast of Draconic Champions
        [381376] = 197766, -- Snow in a Cone
        [381377] = 197767, -- Blubbery Muffin
        [381380] = 197769, -- Tasty Hatchling's Treat
        [381381] = 197770, -- Zesty Water
        [381382] = 197771, -- Delicious Dragon Spittle
        [381385] = 197774, -- Charred Hornswog Steaks
        [381386] = 197775, -- Scrambled Basilisk Eggs
        [381388] = 197776, -- Thrice-Spiced Mammoth Kabob
        [381389] = 197777, -- Hopefully Healthy
        [381391] = 197778, -- Timely Demise
        [381392] = 197779, -- Filet of Fangs
        [381393] = 197780, -- Seamoth Surprise
        [381395] = 197781, -- Salt-Baked Fishcake
        [381396] = 197782, -- Feisty Fish Sticks
        [381397] = 197783, -- Aromatic Seafood Platter
        [381398] = 197784, -- Sizzling Seafood Medley
        [381399] = 197785, -- Revenge, Served Cold
        [381400] = 197786, -- Thousandbone Tongueslicer
        [381402] = 197787, -- Great Cerulean Sea
        [381403] = 197788, -- Braised Bruffalon Brisket
        [381404] = 197789, -- Riverside Picnic
        [381407] = 197790, -- Roast Duck Delight
        [381411] = 197791, -- Salted Meat Mash
        [381413] = 197793, -- Yusa's Hearty Stew
        [381415] = 197794, -- Gral's Reverence
        [381417] = 197794, -- Gral's Veneration
        [381418] = 197794, -- Gral's Devotion
        [398438] = 202290, -- Firewater Sorbet
        [403018] = 204072, -- Deviously Deviled Eggs
        [407066] = 204845, -- Rocks on the Rocks
        [407100] = 204848, -- Charitable Cheddar
        [416001] = 207054, -- Slumbering Peacebloom Tea
    },
    [2873] = { -- Khaz Algar Cooking
        [445082] = 222702, -- Skewered Fillet
        [445083] = 222703, -- Simple Stew
        [445084] = 222704, -- Unseasoned Field Steak
        [445085] = 222705, -- Roasted Mycobloom
        [445086] = 222706, -- Pan-Seared Mycobloom
        [445087] = 222707, -- Hallowfall Chili
        [445088] = 222708, -- Coreway Kabob
        [445089] = 222709, -- Flashfire Fillet
        [445090] = 222710, -- Meat and Potatoes
        [445091] = 222711, -- Rib Stickers
        [445092] = 222712, -- Sweet and Sour Meatballs
        [445093] = 222713, -- Tender Twilight Jerky
        [445094] = 222714, -- Zesty Nibblers
        [445095] = 222715, -- Fiery Fish Sticks
        [445096] = 222716, -- Ginger-Glazed Fillet
        [445097] = 222717, -- Salty Dog
        [445098] = 222718, -- Deepfin Patty
        [445099] = 222719, -- Sweet and Spicy Soup
        [445100] = 222720, -- The Sushi Special
        [445101] = 222721, -- Fish and Chips
        [445102] = 222722, -- Salt Baked Seafood
        [445103] = 222723, -- Marinated Tenderloins
        [445104] = 222724, -- Sizzling Honey Roast
        [445105] = 222725, -- Mycobloom Risotto
        [445106] = 222726, -- Stuffed Cave Peppers
        [445107] = 222727, -- Angler's Delight
        [445108] = 222728, -- Beledar's Bounty
        [445109] = 222729, -- Empress' Farewell
        [445110] = 222730, -- Jester's Board
        [445111] = 222731, -- Outsider's Provisions
        [445112] = 222732, -- Feast of the Divine Day
        [445113] = 222733, -- Feast of the Midnight Masquerade
        [445115] = 222735, -- Everything Stew
        [445116] = 222736, -- Chippy Tea
        [445479] = 222744, -- Cinder Nectar
        [445480] = 222745, -- Pep-In-Your-Step
        [445482] = 222747, -- Rockslide Shake
        [445483] = 222748, -- Sticky Sweet Treat
        [445484] = 222749, -- Melted Candlebar
        [447869] = 225876, -- Fine Egg Powder
        [447870] = 223966, -- Everything-on-a-Stick
        [447871] = 223967, -- Protein Slurp
        [447872] = 223968, -- Spongey Scramble
        [447873] = 223969, -- Secret Sauce
        [447874] = 223970, -- Little Buddy Biscuits
        [447875] = 223971, -- Azj-Kahet Special
        [447876] = 225855, -- Ghoulfish Delight
        [455424] = 225592, -- Exquisitely Eviscerated Muscle
        [1218414] = 235805, -- Authentic Undermine Clam Chowder
    },
    [2908] = { -- Midnight Cooking
        [1226166] = 242309, -- Farstrider Rations
        [1226168] = 242272, -- Quel'dorei Medley
        [1226169] = 242273, -- Blooming Feast
        [1226170] = 242274, -- Champion's Bento
        [1226171] = 242275, -- Royal Roast
        [1226172] = 242276, -- Braised Blood Hunter
        [1226173] = 242277, -- Crimson Calamari
        [1226174] = 242278, -- Tasty Smoked Tetra
        [1226175] = 255846, -- Harandar Celebration
        [1226176] = 242280, -- Buttered Root Crab
        [1226177] = 242281, -- Glitter Skewers
        [1226178] = 242282, -- Null and Void Plate
        [1226179] = 242283, -- Sun-Seared Lumifin
        [1226180] = 242284, -- Void-Kissed Fish Rolls
        [1226181] = 242285, -- Warped Wise Wings
        [1226182] = 242286, -- Fel-Kissed Filet
        [1226183] = 242287, -- Arcano Cutlets
        [1226184] = 242288, -- Twilight Angler's Medley
        [1226185] = 242289, -- Spellfire Filet
        [1226186] = 242290, -- Wise Tails
        [1226187] = 242291, -- Fried Bloomtail
        [1226188] = 242292, -- Eversong Pudding
        [1226189] = 242293, -- Sunwell Delight
        [1226190] = 242294, -- Felberry Figs
        [1226191] = 242295, -- Hearthflame Supper
        [1226192] = 242296, -- Bloodthistle-Wrapped Cutlets
        [1226193] = 242297, -- Mana Lily Tea
        [1226194] = 242298, -- Argentleaf Tea
        [1226195] = 242299, -- Sanguithorn Tea
        [1226196] = 242300, -- Tranquility Bloom Tea
        [1226197] = 242301, -- Azeroot Tea
        [1226198] = 242302, -- Bloom Skewers
        [1226199] = 242303, -- Mana-Infused Stew
        [1226200] = 242304, -- Spiced Biscuits
        [1226201] = 242305, -- Silvermoon Standard
        [1226202] = 242306, -- Forager's Medley
        [1226203] = 242307, -- Quick Sandwich
        [1226204] = 242308, -- Portable Snack
        [1257796] = 255845, -- Silvermoon Parade
        [1259654] = 255847, -- Impossibly Royal Roast
        [1259660] = 255848, -- Flora Frenzy
        [1295534] = 275264, -- Amani Cornucopia
        [1295776] = 275265, -- Loa's Gathering
        [1295777] = 275266, -- Feast of Knowledge
        [1295783] = 275258, -- Venom-Spiced Cutlets
        [1296418] = 275260, -- Puffer Plate
        [1296419] = 275261, -- Sweet-And-Sour Skewers
    },
}

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

function Cooking.Read(recipeID, outputItemID)
    if not positiveInteger(recipeID) or not positiveInteger(outputItemID) then return end

    local skillLineID
    for child, recipes in pairs(servingRecipes) do
        if recipes[recipeID] == outputItemID then
            skillLineID = child
            break
        end
    end
    if not skillLineID then return end

    local rank, maximum = FC.CraftOutput.ReadChildProfessionRank(recipeID, skillLineID, cookingSkillLineID)
    return {skillLineID = skillLineID, rank = rank, maxRank = maximum}
end

-- Both Retail pins give five inputs per Khaz Algar preparation and one
-- per Midnight preparation. The exact materials come from ItemSalvageLoot.
local algariMeats = {
    [223512] = true, [225565] = true, [225566] = true, [225567] = true,
    [225568] = true, [225569] = true, [225911] = true,
}
local algariFish = {
    [220134] = true, [220135] = true, [220136] = true, [220137] = true, [220138] = true,
    [220139] = true, [220141] = true, [220142] = true, [220143] = true, [220144] = true,
    [220145] = true, [220146] = true, [220147] = true, [220148] = true, [220149] = true,
    [220150] = true, [220151] = true, [220152] = true, [220153] = true, [222533] = true, [227673] = true,
}
local algariPreparations = {
    -- CraftingReagentQuality category 508 establishes each herb grade.
    [445117] = {itemID = 222737, reagentQualities = {[210796] = 1, [210797] = 2, [210798] = 3}},
    [445118] = {itemID = 222738, inputs = algariMeats},
    [445119] = {itemID = 222739, inputs = algariMeats},
    [445127] = {itemID = 222741, inputs = algariFish, fishRarity = true},
}

local midnightFish = {[279091] = true, [279093] = true, [279094] = true}
for itemID = 238365, 238384 do midnightFish[itemID] = true end
for itemID = 274587, 274594 do midnightFish[itemID] = true end
local midnightPreparations = {
    [1259655] = {itemID = 253403, inputs = midnightFish, fishRarity = true},
    [1296449] = {itemID = 242639, inputs = {
        [275280] = true, [275281] = true, [275282] = true, [275283] = true, [275284] = true,
    }},
    [1296450] = {itemID = 242640, inputs = {
        [275285] = true, [275286] = true, [275287] = true, [275288] = true, [275289] = true,
    }},
}

function Cooking.GetSalvagePreparation(recipeID, inputItemID)
    if FC.target ~= "retail" or not positiveInteger(recipeID) or not positiveInteger(inputItemID) then return end
    local algariRule = algariPreparations[recipeID]
    local rule = algariRule or midnightPreparations[recipeID]
    if not rule then return end
    local reagentQuality = rule.reagentQualities and rule.reagentQualities[inputItemID]
    if reagentQuality or rule.inputs and rule.inputs[inputItemID] then
        return {recipeID = recipeID, inputItemID = inputItemID, conversion = {
            inputQuantity = algariRule and 5 or 1, outputItemIDs = {rule.itemID},
            fishRarity = rule.fishRarity, reagentQuality = reagentQuality,
            cookingSkill = {skillLineID = algariRule and 2873 or 2908},
        }}
    end
end

local preparedItemID, preparedSpellID, legionCooking = 146757, 239550, 2542
local preparedBuilds = {["12.1.5"] = 70961, ["12.1.7"] = 71138}
local chefKnife, prepareFish, fishSteaks = 273636, 1292332, 273295
local foreverFishing, fishing = 2943, 356
-- Forever 1.60.1.71139 ItemSalvageLoot 266 accepts these two fish.
-- The treasure record does not publish the number of steaks.
local seasonalFish = {[13755] = true, [13756] = true}

local function call(api, name, ...)
    local method = api and api[name]
    if type(method) ~= "function" then return end
    local ok, value, second = pcall(method, ...)
    if ok and safe(value) then return value, safe(second) and second or nil end
end

local function readableTable(value)
    return safe(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value))
end

local function carriedItem(bag, slot, last)
    local bags = Enum and Enum.BagIndex
    local lastBag = bags and bags[last]
    if not (lastBag and safe(bag) and type(bag) == "number" and bag % 1 == 0
        and bag >= bags.Backpack and bag <= lastBag and positiveInteger(slot)) then return end
    local item = call(C_Container, "GetContainerItemInfo", bag, slot)
    if readableTable(item) and positiveInteger(item.itemID) and safe(item.hyperlink) and type(item.hyperlink) == "string"
        and tonumber(item.hyperlink:match("|Hitem:(%d+)[:|]")) == item.itemID then return item end
end

function Cooking.ReadPreparedIngredients(bag, slot)
    if FC.target ~= "retail" then return end
    local item = carriedItem(bag, slot, "ReagentBag")
    if not item or item.itemID ~= preparedItemID then return end
    local version, build = call(_G, "GetBuildInfo")
    if not preparedBuilds[version] or tonumber(build) ~= preparedBuilds[version] then return end
    local _, spellID = call(C_Item, "GetItemSpell", item.hyperlink)
    if spellID ~= preparedSpellID then return end
    local info = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", legionCooking)
    if not (readableTable(info) and safe(info.professionID) and info.professionID == legionCooking
        and safe(info.parentProfessionID) and info.parentProfessionID == cookingSkillLineID
        and positiveInteger(info.skillLevel)) then return end

    -- Both audited Retail builds use ten ingredients and the same craft-loot
    -- table. Blizzard's 7.2 notes state the cap and the known-recipe condition.
    return {spellID = spellID, inputItemID = preparedItemID, inputQuantity = 10,
        maximumServings = 10, itemLink = item.hyperlink}
end

local function readPreparedFish(item)
    if not item or not seasonalFish[item.itemID] then return end
    local version, build = call(_G, "GetBuildInfo")
    if version ~= "1.60.1" or tonumber(build) ~= 71139 then return end
    local count = call(C_Item, "GetItemCount", chefKnife, false, false, false, false)
    if not positiveInteger(count) or call(C_Item, "IsUsableItem", chefKnife) ~= true then return end
    local _, spellID = call(C_Item, "GetItemSpell", chefKnife)
    local level = call(_G, "UnitLevel", "player")
    if spellID ~= prepareFish or not positiveInteger(level) or level < 35 then return end
    local info = call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", foreverFishing)
    if not readableTable(info) or not safe(info.professionID) or info.professionID ~= foreverFishing
        or not safe(info.parentProfessionID) or info.parentProfessionID ~= fishing
        or not positiveInteger(info.skillLevel) or info.skillLevel < 275 then return end
    return {spellID = spellID, inputItemID = item.itemID, inputQuantity = 1, toolItemID = chefKnife,
        outputItemID = fishSteaks, itemLink = item.hyperlink}
end

function Cooking.ReadPreparedFish(bag, slot)
    if FC.target == "forever" then return readPreparedFish(carriedItem(bag, slot, "Bag_4")) end
end

local function itemName(itemID)
    local name = call(C_Item, "GetItemNameByID", itemID)
    if type(name) == "string" and name ~= "" then return name end
    return FC.L.craftOutputItemNames[itemID] or FC.L.item:format(itemID)
end

-- Forever 1.60.1.71139 ties these auras to Fishing Rack and Fishing Hut,
-- whose use spells enable uncommon and rare catches respectively.
local fishingCampAuras = {
    {1280341, "craftOutputUncommonFishing"},
    {1280342, "craftOutputRareFishing"},
}

local function addFishingCampTooltip(tooltip, itemID)
    if not positiveInteger(itemID) or call(_G, "GetInventoryItemID", "player", INVSLOT_MAINHAND) ~= itemID then return end
    local version, build = call(_G, "GetBuildInfo")
    if version ~= "1.60.1" or tonumber(build) ~= 71139 then return end

    local classes, subclasses = Enum and Enum.ItemClass, Enum and Enum.ItemWeaponSubclass
    local itemInfo = C_Item and C_Item.GetItemInfoInstant
    if not (classes and subclasses and classes.Weapon ~= nil and subclasses.Fishingpole ~= nil
        and type(itemInfo) == "function") then return end
    local ok, resolvedID, _, _, _, _, classID, subclassID = pcall(itemInfo, itemID)
    if not (ok and safe(resolvedID) and resolvedID == itemID and safe(classID) and classID == classes.Weapon
        and safe(subclassID) and subclassID == subclasses.Fishingpole) then return end

    for _, effect in ipairs(fishingCampAuras) do
        local aura = call(C_UnitAuras, "GetPlayerAuraBySpellID", effect[1])
        if readableTable(aura) and safe(aura.spellId) and aura.spellId == effect[1] then
            tooltip:AddLine(FC.L[effect[2]], 0.9, 0.82, 0.62, true)
        end
    end
end

local function addPreparationTooltip(tooltip, data)
    if not tooltip or tooltip ~= GameTooltip or tooltip:IsForbidden() or not readableTable(data)
        or not safe(data.guid) or type(data.guid) ~= "string" then return end
    local location = call(C_Item, "GetItemLocation", data.guid)
    if not readableTable(location) or call(C_Item, "GetItemGUID", location) ~= data.guid then return end
    if FC.target == "forever" and positiveInteger(INVSLOT_MAINHAND) and call(location, "IsEquipmentSlot", location) == true
        and call(location, "GetEquipmentSlot", location) == INVSLOT_MAINHAND then
        local itemID = call(C_Item, "GetItemID", location)
        local lure = call(FC.CraftOutputLegacy, "ReadFishingLureYield")
        if lure and itemID == lure.itemID then
            tooltip:AddLine(FC.L.craftOutputLuremasterChance:format(lure.chance * 100), 0.9, 0.82, 0.62, true)
        else
            addFishingCampTooltip(tooltip, itemID)
        end
        return
    end
    if call(location, "IsBagAndSlot", location) ~= true then return end
    local bag, slot = call(location, "GetBagAndSlot", location)
    if FC.target == "forever" then
        local item = carriedItem(bag, slot, "Bag_4")
        local fish = readPreparedFish(item)
        if fish then
            tooltip:AddLine(FC.L.craftOutputPrepareSeasonalFish:format(
                fish.inputQuantity, itemName(fish.toolItemID), itemName(fish.outputItemID)), 0.9, 0.82, 0.62, true)
        elseif item and safe(data.id) and (data.id == nil or data.id == item.itemID) then
            local legacy = FC.CraftOutputLegacy
            local upgrade = call(legacy, "ReadScrollUpgrade", item.itemID, item.hyperlink)
            if upgrade then
                tooltip:AddLine(FC.L.craftOutputScrollWeaponUpgrade:format(upgrade.reagentQuantity,
                    itemName(upgrade.reagentItemID), upgrade.outputQuantity, itemName(upgrade.outputItemID)),
                    0.9, 0.82, 0.62, true)
                return
            end
            local hybridization = call(legacy, "ReadSeedHybridization", item.itemID)
            if hybridization then
                tooltip:AddLine(FC.L.craftOutputSeedHybridization:format(hybridization.inputQuantity),
                    0.9, 0.82, 0.62, true)
                return
            end
            local reforge = call(legacy, "ReadSmithingReforge", item.itemID, item.hyperlink)
            if reforge then
                local name = itemName(reforge.outputItemID)
                local text = reforge.bindsOnPickup and FC.L.craftOutputBoundSmithingReforge:format(
                    reforge.outputQuantity, name, reforge.skill, reforge.level)
                    or FC.L.craftOutputBrokenBladeReforge:format(reforge.outputQuantity, name)
                tooltip:AddLine(text, 0.9, 0.82, 0.62, true)
            end
        end
        return
    end
    local profile = Cooking.ReadPreparedIngredients(bag, slot)
    if profile then
        tooltip:AddLine(FC.L.craftOutputPreparedIngredients:format(profile.inputQuantity, profile.maximumServings),
            0.9, 0.82, 0.62, true)
    end
end

local processor, types = TooltipDataProcessor, Enum and Enum.TooltipDataType
if (FC.target == "retail" or FC.target == "forever") and processor
    and type(processor.AddTooltipPostCall) == "function" and types and types.Item ~= nil then
    processor.AddTooltipPostCall(types.Item, addPreparationTooltip)
end
