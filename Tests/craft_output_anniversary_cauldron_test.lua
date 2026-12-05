local FC = {}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", FC)
local loadOutput = assert(loadfile("FluxCraft/CraftOutput.lua"))
assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", FC)
local Legacy = FC.CraftOutputLegacy
local version, build
GetBuildInfo = function() return version, build end

local function client(target, flavor, pin)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, pin
    loadOutput("FluxLogistics", FC)
end

local pairsByElement = {
    {28575, 22845, 41458, 32839, 41443, 32840}, -- Arcane
    {28571, 22841, 41500, 32849, 41494, 32846}, -- Fire
    {28572, 22842, 41501, 32850, 41495, 32847}, -- Frost
    {28573, 22844, 41502, 32851, 41497, 32844}, -- Nature
    {28576, 22846, 41503, 32852, 41498, 32845}, -- Shadow
}

local mastered = false
local cauldronKnown, cauldronSpell, checkedDiscovery
C_SpellBook = {IsSpellKnown = function(spellID)
    if spellID == 28675 then return mastered end
    checkedDiscovery = spellID
    if spellID == cauldronSpell then return cauldronKnown end
end}
C_Item = {GetItemInfoInstant = function(itemID)
    for _, row in ipairs(pairsByElement) do
        if row[2] == itemID then return itemID, nil, nil, nil, nil, 0, 1 end
    end
end}

local function recipe(spellID, itemID)
    return {legacy = true, legacySpellID = spellID, professionId = 171, outputItemID = itemID,
        outputKind = "item", learned = true}
end

client("anniversary", "2.5.6", "70577")
for _, ids in ipairs(pairsByElement) do
    local potion, cauldron = recipe(ids[1], ids[2]), recipe(ids[3], ids[4])
    local use = assert(Legacy.GetAnniversaryCauldronOutput(cauldron))
    assert(use.kind == "cauldron" and use.recipeID == ids[3] and use.itemID == ids[4] and use.useSpellID == ids[5]
        and use.withdrawalItemID == ids[6] and use.withdrawalQuantity == 1 and use.maxWithdrawals == 25,
        "Each cauldron has one distinct raid-potion withdrawal type")
    assert(use.withdrawalItemID ~= potion.outputItemID, "Conjured and crafted potions have distinct IDs")
    local produced = assert(FC.CraftOutput.Resolve(cauldron))
    assert(produced.outputMin == 1 and produced.outputMax == 1 and not produced.bonusPossible,
        "The manufacturable inventory output is one cauldron")
    assert(produced.anniversaryCauldron.withdrawalItemID == ids[6]
        and FC.CraftOutput.BonusText(produced, true):find("up to 25 withdrawals of 1", 1, true))
    assert(not FC.CraftOutput.Resolve(cauldron, {foreign = true}))
    assert(not FC.CraftOutput.IsVariableRecipe(cauldron))
    cauldron.yield, cauldron.yieldMax = 2, 2
    assert(FC.CraftOutput.Resolve(cauldron).outputMin == 2, "A readable native result remains authoritative")

    cauldronSpell, cauldronKnown, checkedDiscovery = ids[3], nil, nil
    local discovery = assert(Legacy.GetAnniversaryCauldronOutput(potion))
    assert(discovery.kind == "discovery" and discovery.recipeID == ids[1] and discovery.itemID == ids[2]
        and discovery.cauldronRecipeID == ids[3] and discovery.cauldronItemID == ids[4]
        and checkedDiscovery == ids[3] and discovery.cauldronRecipeKnown == nil
        and not discovery.chance and not discovery.withdrawalQuantity,
        "The spellbook is checked for this potion's exact cauldron recipe independently of its yield")
    local potionProfile = assert(FC.CraftOutput.Resolve(potion))
    assert(potionProfile.outputMin == 5 and potionProfile.anniversaryCauldron.cauldronRecipeID == ids[3]
        and FC.CraftOutput.BonusText(potionProfile, true):find("This craft can discover", 1, true))
    cauldronKnown = false
    assert(Legacy.GetAnniversaryCauldronOutput(potion).cauldronRecipeKnown == nil,
        "A generic negative spellbook answer does not prove a tradeskill recipe unlearned")
    cauldronKnown = true
    assert(Legacy.GetAnniversaryCauldronOutput(potion).cauldronRecipeKnown == true)
    assert(FC.CraftOutput.BonusText(FC.CraftOutput.Resolve(potion), true):find("recipe learned.", 1, true))

    mastered = true
    local batch = assert(FC.CraftOutput.Resolve(potion))
    assert(batch.outputMin == 5 and batch.masteryActive == true and batch.bonusPossible,
        "Potion Master remains a separate possible output bonus above the five crafted potions")
    mastered = false
    potion.outputItemID = ids[6]
    assert(not Legacy.GetAnniversaryCauldronOutput(potion), "A withdrawal cannot trigger recipe discovery")
end

local firePotion = recipe(28571, 22841)
local shownRecipe, shownItem, nativeProfession, foreign = 41500, 32849, 171, false
TradeSkillFrame = {}
FC.Catalog = {IsForeignSession = function() return foreign end}
FC.Clients = {CurrentProfessionID = function(_, frame)
    assert(frame == TradeSkillFrame)
    return nativeProfession
end}
GetNumTradeSkills = function() return 1 end
GetTradeSkillRecipeLink = function() return ("|Henchant:%d|h[Cauldron]|h"):format(shownRecipe) end
GetTradeSkillItemLink = function() return ("|Hitem:%d:0|h[Cauldron]|h"):format(shownItem) end
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == true,
    "An exact current local Alchemy recipe supplies positive knowledge when the spellbook cannot")
shownItem = 32851
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == nil)
shownRecipe, shownItem = 41502, 32849
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == nil)
shownRecipe, foreign = 41500, true
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == nil)
foreign, nativeProfession = false, 333
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == nil)
nativeProfession = nil
assert(Legacy.GetAnniversaryCauldronOutput(firePotion).cauldronRecipeKnown == nil)

assert(not Legacy.GetAnniversaryCauldronOutput(recipe(28577, 22847)),
    "Major Holy Protection has no matching cauldron")
local fire = recipe(41500, 32849)
fire.legacySpellID = 41494
assert(not Legacy.GetAnniversaryCauldronOutput(fire) and not FC.CraftOutput.ReadVerifiedStockYield(fire),
    "The cauldron's item-use spell is not its crafting recipe")
fire.id, fire.legacySpellID = 41500, nil
assert(not Legacy.GetAnniversaryCauldronOutput(fire) and not FC.CraftOutput.ReadVerifiedStockYield(fire),
    "A linkless row has no verified crafting spell")
fire.legacySpellID, fire.professionId = 41500, 333
assert(not Legacy.GetAnniversaryCauldronOutput(fire) and not FC.CraftOutput.ReadVerifiedStockYield(fire),
    "A contradictory profession does not qualify")
fire.professionId, fire.recipeLevel = 171, 2
assert(not Legacy.GetAnniversaryCauldronOutput(fire) and not FC.CraftOutput.ReadVerifiedStockYield(fire),
    "An adjustable recipe level keeps its native output")
fire.recipeLevel = nil

for _, pin in ipairs({
    {"era", "1.15.9", 70576}, {"forever", "1.60.1", 71139}, {"classic", "3.4.5", 63697},
    {"anniversary", "2.5.6", 70578}, {"retail", "12.1.7", 71138},
}) do
    client(pin[1], pin[2], pin[3])
    assert(not Legacy.GetAnniversaryCauldronOutput(fire) and not FC.CraftOutput.ReadVerifiedStockYield(fire),
        "Only the audited TBC Anniversary build applies these forecasts")
end

print("Exact Anniversary cauldron crafting, withdrawals, and recipe discovery passed")
