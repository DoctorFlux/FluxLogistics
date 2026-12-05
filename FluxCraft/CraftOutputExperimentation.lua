local _, FC = ...
local Salvage = FC.CraftOutputSalvage
if not Salvage then return end

local Experimentation = {}
FC.CraftOutputExperimentation = Experimentation

local wildRecipe, meticulousRecipe, skillLine = 427174, 430345, 2871
local dragonIslesAlchemy = 2823

-- The four spells have no CraftedItemID. The basic and advanced recipes in
-- each family both roll that family's treasure on the pinned Retail builds.
local dragonRecipes = {
    [370743] = {recipeKind = "potion", nominalItemID = 193365},
    [370745] = {recipeKind = "potion", nominalItemID = 193367, advanced = true},
    [370746] = {recipeKind = "phial", nominalItemID = 192180},
    [370747] = {recipeKind = "phial", nominalItemID = 193366, advanced = true},
}
local breakthroughMilestones = {
    potion = {{id = 2207, bonus = 10}, {id = 2208, bonus = 5}, {id = 2210, bonus = 5}},
    phial = {{id = 3440, bonus = 10}, {id = 3441, bonus = 5}, {id = 3443, bonus = 5}},
}

-- Both spells accept the same five herb families at all three grades in
-- ItemSalvageLoot 66. The committed perks come from Alchemical Mastery.
local families = {
    [210796] = {{kind = "experiment-flask", perkID = 11533, guaranteed = false}, -- Mycobloom
        {kind = "experiment-potion-maximum", perkID = 11542}},
    [210799] = {{kind = "experiment-flask", perkID = 11523, guaranteed = false}, -- Luredrop
        {kind = "experiment-potion-maximum", perkID = 11532}},
    [210802] = {{kind = "experiment-flask", perkID = 11513, guaranteed = false}, -- Orbinid
        {kind = "experiment-potion-maximum", perkID = 11522}},
    [210805] = {{kind = "experiment-flask", perkID = 11493, guaranteed = false}, -- Blessing Blossom
        {kind = "experiment-potion-maximum", perkID = 11502}},
    [210808] = {{kind = "experiment-flask", perkID = 11503, guaranteed = false}, -- Arathor's Spear
        {kind = "experiment-potion-maximum", perkID = 11512}},
}
local herbs = {}
for firstItem, perks in pairs(families) do
    for itemID = firstItem, firstItem + 2 do herbs[itemID] = perks end
end

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

function Experimentation.Get(recipeID, professionID)
    if FC.target ~= "retail" or not safe(recipeID) or type(recipeID) ~= "number" or not safe(professionID)
        or (professionID ~= 171 and professionID ~= dragonIslesAlchemy) then return end
    local recipe = dragonRecipes[recipeID]
    if recipe then
        return {recipeID = recipeID, kind = "dragon-experiment", resultKind = recipe.recipeKind,
            nominalItemID = recipe.nominalItemID, skillLineID = dragonIslesAlchemy, advanced = recipe.advanced}
    end
end

local function perkEarned(perkID, config)
    local ok, state = pcall(C_ProfSpecs.GetStateForPerk, perkID, config)
    return ok and safe(state) and state == Enum.ProfessionsSpecPerkState.Earned
end

function Experimentation.ReadDragonPerks(recipeID)
    local recipe = Experimentation.Get(recipeID, dragonIslesAlchemy)
    local config = recipe and Salvage.ReadContext(recipeID, dragonIslesAlchemy, true)
    if not config then return end
    local bonuses = {}
    for _, perk in ipairs(breakthroughMilestones[recipe.resultKind]) do
        if perkEarned(perk.id, config) then bonuses[#bonuses + 1] = perk.bonus end
    end
    -- Milestones describe discovery breakthroughs. They give no current
    -- success probability, per-cast yield, or complete loot table.
    return {breakthroughBonuses = bonuses, decayDiscovery = perkEarned(2242, config) or nil}
end

function Experimentation.Read(recipeID, inputItemID)
    if FC.target ~= "retail" or not safe(recipeID) or (recipeID ~= wildRecipe and recipeID ~= meticulousRecipe)
        or not safe(inputItemID) or type(inputItemID) ~= "number" then return end
    local perks = herbs[inputItemID]
    local config = perks and Salvage.ReadContext(recipeID, skillLine)
    if not config then return end
    local effects = {}
    Salvage.AppendEarned(effects, config, perks)
    -- The +1 maximum requires every recipe for this herb to be known. The
    -- recipe info API does not expose that per-herb discovery condition.
    return {recipeID = recipeID, inputItemID = inputItemID, effects = effects}
end
