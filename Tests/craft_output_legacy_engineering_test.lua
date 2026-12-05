local FC = {}
for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
    assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", FC)
end
local Legacy = FC.CraftOutputLegacy
local version, build, season
GetBuildInfo = function() return version, build end
C_Seasons = {GetActiveSeason = function() return season end}

local function client(target, flavor, number)
    FC.target, FC.enchantingTarget, version, build = target, target, flavor, number
end

local function check(major, recipe, expected, message)
    local spell = recipe.legacySpellID or recipe.recipeID
    local item = recipe.outputItemID
    local result = Legacy.Read(recipe, spell, item, major)
    assert((result and result.minimum) == expected, message)
    local minimum, maximum = Legacy.ReadVerifiedStockBase(recipe, spell, item, major)
    assert(minimum == expected and maximum == expected, message .. " when the native quantity is absent")
end

local function classic(spell, item, profession)
    return {legacy = true, legacySpellID = spell, professionId = profession or 202, outputItemID = item, yield = 1}
end

client("era", "1.14.3", 43154)
check(1, classic(3967, 4394), 2, "Era Big Iron Bomb creates two")
check(1, classic(12754, 10586), 2, "The learned Goblin Engineering recipe for The Big One creates two")
check(1, classic(26416, 21558), 3, "Era makes three Small Blue Rockets")
check(1, classic(30310, 23736), nil, "Outland recipes do not apply on Era")

client("anniversary", "2.5.6", 70577)
check(2, classic(26428, 21718), 3, "Anniversary makes three Large Red Rocket Clusters")
check(2, classic(30303, 23781), 4, "Outland Elemental Blasting Powder makes four")
check(2, classic(39971, 32423), 10, "Outland Icy Blasting Primers makes ten")
check(2, classic(44391, 34113), 5, "Outland Field Repair Bot 110G makes five")
check(2, classic(30343, 23770), nil, "Blue Smoke Flare has no audited fallback")
check(2, classic(55252, 40769), nil, "Northrend Scrapbot does not apply on Anniversary")

client("classic", "3.4.5", 63697)
check(3, classic(55252, 40769), 5, "Northrend Scrapbot makes five")
check(3, classic(56514, 42641), 5, "Northrend Global Thermal Sapper Charge makes five")
check(3, classic(95707, 63396), nil, "Cataclysm Big Daddy does not apply on Wrath")
client("classic", "4.4.2", 60895)
check(4, classic(95707, 63396), 3, "Cataclysm Big Daddy makes three")
client("classic", "5.5.4", 71089)
check(5, classic(127113, 77467), 2, "Pandaria Ghost Iron Bolts makes two")
check(5, classic(128262, 87764), 5, "Pandaria Serpent's Heart Firework makes five")
check(5, classic(131563, 90146), 2, "Pandaria Tinker's Kit makes two")

client("retail", "12.1.7", 71138)
local bolts = {recipeID = 127113, professionId = 2502, outputItemID = 77467, yield = 1}
check(12, bolts, 2, "Retail recognizes the exact Pandaria Engineering child")
bolts.professionId = 2503
check(12, bolts, nil, "The Cataclysm Engineering child cannot borrow Pandaria's result")
bolts.professionId, bolts.outputItemID = 2502, 77468
check(12, bolts, nil, "A nearby recipe's exact ingredient cannot substitute for the product")
bolts.outputItemID, bolts.outputKind = 77467, "service"
assert(Legacy.ReadVerifiedStockBase(bolts, 127113, 77467, 12) == nil,
    "Missing-output fallback requires an item recipe")

client("era", "1.15.9", "70576")
local megabomb, obsidian = classic(1213573, 233984), classic(1213578, 233986)
check(1, megabomb, nil, "Era does not inherit a seasonal recipe while no season is active")
season = 1
check(1, megabomb, nil, "Season of Mastery does not inherit a Discovery formula")
season = 2
check(1, megabomb, 5, "Discovery Arcane Megabomb creates five")
check(1, obsidian, 3, "Discovery Obsidian Bomb creates three")
megabomb.yield = 5
local profile = FC.CraftOutput.Resolve(megabomb)
assert(profile.outputMin == 5 and profile.possibleOutputMax == 5, "The native guaranteed stack is never added twice")
megabomb.yield = 1
profile = FC.CraftOutput.Resolve(megabomb)
assert(profile.outputMin == 5 and profile.possibleOutputMax == 5, "The FlowCraft profile includes the verified batch")
megabomb.legacySpellID = nil
assert(Legacy.Read(megabomb, nil, 233984, 1).minimum == 5, "The exact, unique Discovery output supports old unlinked rows")
assert(Legacy.ReadVerifiedStockBase(megabomb, 1213573, 233984, 1) == nil, "An entirely missing native count requires the exact spell link")
megabomb.legacySpellID = 19831
check(1, megabomb, nil, "Arcane Bomb cannot inherit Arcane Megabomb's result")
client("era", "1.15.9", 70575)
check(1, obsidian, nil, "An unaudited Era build retains the native forecast")

season = nil
for _, pin in ipairs({69876, 71139}) do
    client("forever", "1.60.1", pin)
    check(1, classic(26416, 21558, 2941), 5, "Forever's Small Blue Rocket has its own five-rocket batch")
    check(1, classic(1319154, 21560, 2941), 5, "Forever adds the exact Small Purple Rocket recipe")
    check(1, classic(1319165, 21720, 2941), 5, "Forever adds the exact Large Yellow Rocket Cluster recipe")
    check(1, classic(1317270, 284869, 2941), 3, "Forever's Unsanctified Grenade makes three")
    check(1, obsidian, 3, "Forever's Obsidian Bomb uses its own shipped recipe without a seasonal API")
    check(1, classic(1317270, 284869, 2940), nil, "Forever Enchanting cannot inherit Engineering's recipe")
end
client("forever", "1.60.1", 71140)
check(1, obsidian, nil, "An unaudited Forever build retains the native forecast")

print("craft_output_legacy_engineering_test: ok")
