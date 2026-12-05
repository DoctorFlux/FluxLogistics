local FC = {target = "retail", enchantingTarget = "retail"}
for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy", "Catalog"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local Legacy = FC.CraftOutputLegacy
local version, build
GetBuildInfo = function() return version, build end
C_Item = {GetItemInfoInstant = function(itemID)
    if itemID == 22841 then return itemID, nil, nil, nil, nil, 0, 1 end
end}

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
end

local function check(major, recipe, expected, message)
    local spell = recipe.legacySpellID or recipe.recipeID
    local item = recipe.outputItemID
    local prediction = Legacy.Read(recipe, spell, item, major)
    local minimum, maximum = Legacy.ReadVerifiedStockBase(recipe, spell, item, major)
    assert((prediction and prediction.minimum) == expected, message)
    assert(minimum == expected and maximum == expected, message .. " with unknown native quantity")
end

local function modern(spellID, itemID, skill)
    return {recipeID = spellID, professionId = skill, outputItemID = itemID, outputKind = "item"}
end

local function classic(spellID, itemID, skill)
    return {legacy = true, legacySpellID = spellID, professionId = skill, outputItemID = itemID, outputKind = "item"}
end

for _, pin in ipairs({{"12.1.5", 70961}, {"12.1.7", 71138}}) do
    client("retail", pin[1], pin[2])
    for rank, count in ipairs({5, 7, 10}) do
        local mossgill = ({201496, 201525, 201545})[rank]
        check(12, modern(mossgill, 133561, 2542), count, "Deep-Fried Mossgill uses the exact Legion recipe rank")
        local kakavia = ({297077, 297075, 297074})[rank]
        check(12, modern(kakavia, 168312, 2541), count, "Fragrant Kakavia uses rank order rather than numerical spell order")
    end
    check(12, modern(201545, 133561, 2541), nil, "BfA Cooking does not qualify as Legion Cooking")
    check(12, modern(201545, 133562, 2542), nil, "A nearby recipe's direct output cannot substitute")
    check(12, modern(201545, 133561, 185), 10, "A native descriptor can carry the parent Cooking skill")
    local selectedLevel = modern(201545, 133561, 2542)
    selectedLevel.recipeLevel = 2
    check(12, selectedLevel, nil, "An adjustable recipe level is separate from the learned recipe rank")
    local linkless = classic(nil, 133561, 185)
    assert(not Legacy.Read(linkless, nil, 133561, 12), "A product shared by three ranks cannot identify the rank")
    check(12, modern(24266, 19931, 2485), 3, "The restored Retail Gurubashi Mojo Madness provides three")
    check(12, modern(75247, 54442, 2537), 3, "Embersilk Net makes a batch of three")
end

client("retail", "12.1.7", 71138)
local itemID, counted = 133561, nil
local higherKnown = true
C_TradeSkillUI = {
    GetRecipeInfo = function(id)
        return {recipeID = id, learned = id == 201496 or higherKnown, nextRecipeID = id == 201496 and 201545 or nil}
    end,
    GetProfessionInfoByRecipeID = function() return {parentProfessionID = 185, professionID = 2542} end,
    GetRecipeSchematic = function(id)
        return {recipeID = id, outputItemID = itemID, quantityMin = counted, quantityMax = counted,
            reagentSlotSchematics = {}}
    end,
    HasNoReagentCost = function() return true end,
}
Professions = {
    GetHighestLearnedRecipe = function(info)
        return higherKnown and C_TradeSkillUI.GetRecipeInfo(201545) or info
    end,
    GetRecipeRank = function(info) return info.recipeID == 201545 and 3 or 1 end,
}
local book = FC.Catalog
local higher = assert(book.ReadModernRecipe(201545, 185))
assert(higher.minYield == 10 and higher.maxYield == 10 and higher.choices and not higher.blocker,
    "The catalog can plan the exact learned rank while native servings are unavailable")
local lower = assert(book.ReadModernRecipe(201496, 185))
assert(lower.minYield == 5 and lower.supersededByRecipeID == 201545,
    "The lower recipe keeps its own count and the live actor's higher rank still supersedes it")
higherKnown = false
assert(not book.ReadModernRecipe(201545, 185), "An unlearned rank cannot become eligible through output evidence")
lower = assert(book.ReadModernRecipe(201496, 185))
assert(lower.minYield == 5 and not lower.supersededByRecipeID,
    "Another character with only rank one can plan five servings")
counted, higherKnown = 10, true
higher = assert(book.ReadModernRecipe(201545, 185))
assert(higher.minYield == 10 and higher.maxYield == 10, "Exact native quantities are never added twice")
counted = nil
C_TradeSkillUI.IsTradeSkillLinked = function() return true end
assert(book.ReadModernRecipe(201545, 185).blocker == FC.L.catalog.missingOutput,
    "Missing-output recovery stays local to the character's own profession book")
C_TradeSkillUI = nil
client("retail", "12.1.7", 71140)
check(12, modern(201545, 133561, 2542), nil, "Unaudited builds keep the native recipe estimate")

client("anniversary", "2.5.6", 70577)
check(2, classic(24266, 19931, 171), 3, "Gurubashi Mojo Madness makes three before the Cataclysm removal")
check(2, classic(31460, 24268, 197), 2, "Netherweave Net makes two")
check(2, classic(31461, 24269, 197), nil, "The retired Heavy Netherweave Net has no fallback")
check(2, classic(55898, 41509, 197), nil, "A Wrath Tailoring recipe is outside Anniversary")
local fire = classic(28571, 22841, 171)
check(2, fire, 5, "TBC Major Fire Protection Potion makes five as its ordinary batch")
local activeMaster
C_SpellBook = {IsSpellKnown = function(spellID) return spellID == activeMaster end}
fire.yield = 1
local profile = FC.CraftOutput.Resolve(fire)
assert(profile.outputMin == 5 and profile.masterySpellID == 28675 and profile.masteryActive == false)
activeMaster = 28675
profile = FC.CraftOutput.Resolve(fire)
assert(profile.outputMin == 5 and profile.masteryActive == true and profile.bonusPossible == true,
    "Potion Master remains a separate possible bonus above the guaranteed five")

client("classic", "3.4.5", 63697)
check(3, classic(55898, 41509, 197), 5, "Frostweave Net makes five")
client("classic", "4.4.2", 60895)
check(4, classic(24266, 19931, 171), nil, "The dormant Cataclysm Gurubashi record has no fallback")
check(4, classic(80479, 58142, 171), 2, "Deathblood Venom makes two")
client("classic", "5.5.4", 71089)
check(5, classic(114761, 87872, 171), 2, "Desecrated Oil makes two")
check(5, classic(114775, 76098, 171), 2, "Master Mana Potion makes two")

client("forever", "1.60.1", 71139)
check(1, modern(1245320, 247786, 2940), 3, "Dust to Motes creates three Motes of Magic on Forever")
check(1, modern(435971, 215162, 2937), 5, "Forever uses its own five-unit Mildly Irradiated Rejuvenation Potion")
check(1, modern(24266, 19931, 2937), 3, "Forever retains the Gurubashi Alchemy recipe")
client("era", "1.15.9", 70576)
check(1, classic(1245320, 247786, 333), nil, "Dust to Motes is exclusive to Forever")

print("Exact learned Cooking ranks and older Tailoring, Alchemy, and Enchanting batches passed")
