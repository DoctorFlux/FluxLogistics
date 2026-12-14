local function load(path, namespace)
    return assert(loadfile("FluxCraft/" .. path .. ".lua"))("FluxLogistics", namespace)
end

local at = 100
GetServerTime = function() return at end
local current = {key = "alice-realm", name = "Alice", realm = "Realm", providerKey = "Alice-Realm", scopeVerified = true}

local function recipe(id, itemID)
    return {id = id, name = "Recipe " .. id, outputItemID = itemID, outputKind = "item", yield = 2, yieldMax = 4,
        learned = true, completeness = "complete", reagents = {{itemID = 50, quantity = 3}}}
end

local crafts = {
    [11] = recipe(11, 1001), [12] = recipe(12, 1002), [13] = recipe(13, 1003), [14] = recipe(14, 1004),
    [15] = recipe(15, 1005), [16] = recipe(16, 1006),
}
crafts[11].constraints = {cooldownUntil = 105}
crafts[16].constraints = {cooldownRechargeAt = 103, cooldownCharges = 2, maxCooldownCharges = 4,
    cooldownObservedAt = 98, cooldownDuration = 24, cooldownSampled = true}
crafts[12].learned = false
crafts[13].supersededByRecipeID = 11
crafts[14].outputKind = "enchant"
crafts[15].completeness = "partial"

local function build(recipes, observations)
    return {revision = 1, professions = {[197] = {id = 197, name = "Tailoring", recipesById = recipes,
        observedAtByRecipe = observations}}}
end

local ownBuild = build(crafts, {[11] = 97})
ownBuild.professions[197].skillRank, ownBuild.professions[197].skillMax = 217, 300
ownBuild.craftOutcomes = {[11] = {outputItemID = 1001, itemID = 1001, quantity = 4, at = 99}}
ownBuild.nativeCraftBatches = {[11] = {outputItemID = 1001, quantity = 7, casts = 2, at = 99}}
local altBuild = build({[21] = recipe(21, 1001)})
altBuild.professions[171] = {id = 171, name = "Alchemy", recipesById = {[78866] = recipe(78866, 54464)}}
altBuild.professions[333] = {id = 333, name = "Enchanting",
    recipesById = {[169092] = recipe(169092, 113588), [178241] = recipe(178241, 113588)}}
altBuild.craftOutcomes = {[21] = {outputItemID = 9999, itemID = 9999, quantity = 50, at = 99}}
altBuild.nativeCraftBatches = {[21] = {outputItemID = 9999, quantity = 50, casts = 5, at = 99}}
local records = {
    ["Player-test-1"] = {builds = {[16001] = ownBuild}},
    ["Player-test-2"] = {builds = {[16001] = altBuild}, networkActor = {key = "bob-realm", name = "Bob", realm = "Realm"}},
    ["Player-test-3"] = {builds = {[16001] = build({[31] = recipe(31, 3001)})}},
    ["Player-test-4"] = {builds = {[50504] = build({[41] = recipe(41, 4001)})},
        networkActor = {key = "cara-realm", name = "Cara", realm = "Realm"}},
    ["OldAlice-Realm"] = {builds = {[16001] = build({[51] = recipe(51, 5001)})}, networkActor = current},
}
FluxLogisticsDB = {catalog = {characters = records}}
local ns = {state = {characterKey = "Player-test-1", build = 16001},
    NetworkInventory = {GetCurrentActor = function() return current end}}
load("CraftOutput", ns)
load("Locale", ns)
load("Catalog", ns)
local network = load("NetworkRecipes", ns)
do
    ns.NetworkInventory.GetActorByProviderKey = function(key)
        if key == "Alice-Realm" then return current end
        if key == "Bob-Realm" then return {key = "bob-realm", scopeVerified = true} end
        if key == "Cara-Realm" then return {key = "cara-realm", scopeVerified = true} end
        if key == "Unverified-Realm" then return {key = "bob-realm", scopeVerified = false} end
    end
    ownBuild.networkProfessions = {[197] = "Tailoring", [356] = "Fishing"}
    altBuild.professions[171].observed = true
    local aliceProfile = assert(network.GetCharacterProfessions("Alice-Realm"))
    assert(#aliceProfile == 2 and aliceProfile[1].name == "Fishing" and not aliceProfile[1].rank
        and aliceProfile[2].name == "Tailoring" and aliceProfile[2].rank == 217 and aliceProfile[2].maximum == 300)
    local bobProfile = assert(network.GetCharacterProfessions("Bob-Realm"))
    records["Player-1-00000001"] = records["Player-test-2"]
    records["Player-test-2"] = nil
    assert(network.GetCharacterProfessions("Bob-Realm", "Player-1-00000001")
        and not network.GetCharacterProfessions("Bob-Realm", "Player-1-00000002"),
        "a new character with the same provider name cannot borrow the previous actor GUID")
    records["Player-test-2"], records["Player-1-00000001"] = records["Player-1-00000001"], nil
    assert(#bobProfile == 1 and bobProfile[1].name == "Alchemy" and not bobProfile[1].rank,
        "an alt shows its observed professions without borrowing another actor's rank")
    assert(not network.GetCharacterProfessions("Cara-Realm") and not network.GetCharacterProfessions("Unverified-Realm")
        and not network.GetCharacterProfessions("Bob"), "stale builds and unqualified names cannot resolve a profile")
    ns.NetworkInventory.GetActorByProviderKey, ownBuild.networkProfessions, altBuild.professions[171].observed = nil, nil, nil
end
local snapshot = network.Snapshot()
assert(#snapshot.characters == 2 and snapshot.characters[1].key == "alice-realm"
    and snapshot.characters[1].current and snapshot.characters[2].key == "bob-realm")
assert(not snapshot.byItem[1002] and not snapshot.byItem[1003] and not snapshot.byItem[1004])
assert(not snapshot.byItem[3001] and not snapshot.byItem[4001] and not snapshot.byItem[5001],
    "unresolved, cross-client and obsolete alias records cannot enter routing")
assert(not snapshot.byItem[54464], "an older alt observation cannot advertise the variable output placeholder")
assert(#snapshot.byItem[113588] == 1 and snapshot.byItem[113588][1].recipeId == 178241,
    "the fixed Temporal Crystal recipe stays routable while an older variable observation is excluded")
local alice, bob = snapshot.byItem[1001][1], snapshot.byItem[1001][2]
assert(alice.characterKey == "alice-realm" and alice.cooldownUntil == 105 and alice.profession == "Tailoring"
    and alice.skillRank == 217 and alice.skillMax == 300
    and alice.observedAt == 97 and not alice.stale and alice.yield == 2 and alice.yieldMax == 4
    and alice.reagents[1].quantity == 3 and alice.reagents ~= crafts[11].reagents)
assert(bob.characterKey == "bob-realm" and not bob.current and bob.stale and not bob.cooldownUntil)
assert(alice.outputObservation.quantity == 4 and alice.yield == 2 and not bob.outputObservation,
    "actual output belongs to the exact character and recipe output without changing the guaranteed yield")
assert(alice.batchOutputObservation.quantity == 7 and alice.batchOutputObservation.casts == 2
    and not bob.batchOutputObservation, "native batch history follows the same exact character and item")
local charged = snapshot.byItem[1006][1]
local available = assert(network.GetCooldown(charged))
assert(available.charges == 2 and available.maxCharges == 4 and available.readyAt == 103
    and available.seconds == 3 and available.duration == 24 and available.observedAt == 98
    and charged.cooldownDuration == 24 and charged.cooldownSampled
    and not charged.cooldownUntil and not available.estimated)
assert(not network.GetCooldown(bob), "an ordinary route does not gain a charge limit")
assert(snapshot.byItem[1005][1].completeness == "partial" and not snapshot.byItem[1005][1].reagents)
assert(network.Snapshot() == snapshot and not records["Player-test-1"].networkActor,
    "snapshot reuse performs no persistent identity write")

do
    local oldID, newID, otherID = "legacy:fp:197:24271:1:1:21884x1", "legacy:spell:31373", "legacy:spell:919191"
    local bucket = altBuild.professions[197]
    local recipes = bucket.recipesById
    local old, current, other = recipe(oldID, 24271), recipe(newID, 24271), recipe(otherID, 24271)
    old.professionId, current.professionId, other.professionId = 197, 197, 197
    old.yield, old.yieldMax, current.yield, current.yieldMax = 1, 1, 2, 2
    recipes[oldID], recipes[newID], recipes[otherID] = old, current, other
    altBuild.craftOutcomes[oldID] = {outputItemID = 24271, itemID = 24271, quantity = 1, at = 99}
    altBuild.nativeCraftBatches[oldID] = {outputItemID = 24271, quantity = 3, casts = 3, at = 99}
    bucket.classicRecipeAliases = {[oldID] = newID}
    altBuild.revision = altBuild.revision + 1
    local routes = assert(network.Snapshot().byItem[24271])
    assert(#routes == 2, "one proved pair is one producer and an independent formula still appears")
    local linked, otherRoute = network.GetAliasedRecipe("bob-realm", 197, oldID), routes[2]
    assert(linked == routes[1] and linked.recipeId == newID and linked.yield == 2 and linked.yieldMax == 2
        and network.GetAliasedRecipe("bob-realm", 197, newID) == linked
        and network.MatchesRecipe(linked, oldID) and not network.MatchesRecipe(otherRoute, oldID)
        and not network.GetAliasedRecipe("alice-realm", 197, oldID)
        and not network.GetAliasedRecipe("bob-realm", 202, oldID))
    assert(recipes[oldID] == old and old.yield == 1 and altBuild.craftOutcomes[oldID].quantity == 1
        and not linked.outputObservation and not linked.batchOutputObservation,
        "Earlier orders keep their exact saved identity and receipts")

    current.completeness = "partial"
    altBuild.revision = altBuild.revision + 1
    assert(#network.Snapshot().byItem[24271] == 3 and not network.GetAliasedRecipe("bob-realm", 197, oldID),
        "an incomplete target cannot replace the original route")
    bucket.classicRecipeAliases = nil
    recipes[oldID], recipes[newID], recipes[otherID] = nil, nil, nil
    altBuild.craftOutcomes[oldID], altBuild.nativeCraftBatches[oldID] = nil, nil
    altBuild.revision = altBuild.revision + 1
end

do
    local priorTarget, priorBuild = ns.target, GetBuildInfo
    ns.target = "forever"
    GetBuildInfo = function() return "1.60.1", "71139" end
    load("CraftOutputSalvage", ns)
    load("CraftOutputEngineering", ns)
    -- An old saved row only carries its parent profession in the containing bucket.
    local reload = recipe(13240, 10577)
    reload.reagents = {{itemID = 10577, quantity = 1}, {itemID = 3860, quantity = 1}, {itemID = 10505, quantity = 3}}
    local create = recipe(12716, 10577)
    altBuild.professions[202] = {id = 202, name = "Engineering", recipesById = {[13240] = reload, [12716] = create}}
    altBuild.revision = altBuild.revision + 1
    local routes = assert(network.Snapshot().byItem[10577])
    assert(#routes == 1 and routes[1].recipeId == 12716 and routes[1].characterKey == "bob-realm",
        "an old alt's recharge cannot supply a new mortar")
    altBuild.professions[202] = nil
    altBuild.revision = altBuild.revision + 1
    ns.target, GetBuildInfo = priorTarget, priorBuild
end

do
    local saved = altBuild.professions[197].recipesById
    local stock = recipe(71, 1007)
    stock.stockYieldClientBuild = 71139
    stock.outputProfile = {outputMin = 2, outputMax = 4}
    saved[stock.id] = stock
    local originalBuild, clientBuild = GetBuildInfo, "71139"
    GetBuildInfo = function() return "1.60.1", clientBuild, "", 16001 end
    altBuild.revision = altBuild.revision + 1
    local route = assert(network.Snapshot().byItem[1007])[1]
    assert(route.characterKey == "bob-realm" and route.completeness == "complete" and route.yield == 2)

    clientBuild = "71140"
    local updated = network.Snapshot()
    route = assert(updated.byItem[1007])[1]
    assert(route.characterKey == "bob-realm" and route.completeness == "partial"
        and not route.yield and not route.yieldMax and not route.outputProfile and not route.reagents,
        "An alt's previous build fallback remains inspectable without becoming qualified account supply")
    assert(updated.byItem[1001][2].yield == 2 and saved[stock.id] == stock and stock.yield == 2,
        "Account views preserve native counts and do not rewrite another character's recipe")

    GetBuildInfo, saved[stock.id] = originalBuild, nil
    altBuild.revision = altBuild.revision + 1
end

do
    local originalTarget = ns.target
    ns.target = "retail"
    load("CraftOutputModern", ns)
    local alchemy = altBuild.professions[171].recipesById
    local potion = recipe(430591, 212947)
    potion.outputProfile = {source = "multicraft", outputMin = 2, outputMax = 4, chance = 0.61,
        bonusKnown = true, observedOperation = true, baselineOperation = true}
    alchemy[potion.id] = potion
    altBuild.revision = altBuild.revision + 1
    local route = assert(network.Snapshot().byItem[212947])[1]
    assert(route.characterKey == "bob-realm" and route.yield == 2 and route.yieldMax == 4
        and route.outputProfile.bonusKnown == false and not route.outputProfile.chance,
        "an older alt observation does not advertise an unverified Spillover chance")
    potion.outputProfile.temporaryStatsVerified = true
    altBuild.revision = altBuild.revision + 1
    assert(network.Snapshot().byItem[212947][1].outputProfile.chance == 0.61,
        "a chance captured with verified absence of Spillover remains available for alt economics")
    alchemy[potion.id] = nil
    altBuild.revision = altBuild.revision + 1
    ns.target = originalTarget
end

do
    local originalCreateFrame = CreateFrame
    CreateFrame = function() error("tile state should only read cooldown data") end
    load("Locale", ns)
    load("NetworkCooldownView", ns)
    CreateFrame = originalCreateFrame
    local view = ns.NetworkCooldownView
    do
        local oldID, newID = "legacy:fp:197:24271:1:1:21884x1", "legacy:spell:31373"
        local linkless = {recipeId = oldID, recipeAliases = {[newID] = true}, professionId = 197,
            characterKey = "linkless", cooldownCharges = 2, maxCooldownCharges = 2}
        local exact = {recipeId = newID, professionId = 197, characterKey = "exact",
            cooldownCharges = 1, maxCooldownCharges = 1}
        local unrelated = {recipeId = "legacy:spell:919191", recipeAliases = {[oldID] = true}, professionId = 197,
            characterKey = "unrelated", cooldownCharges = 1, maxCooldownCharges = 1}
        local cooldown = assert(view.TileState({exact, linkless, unrelated}, linkless, at))
        assert(cooldown.charges == 3 and cooldown.maxCharges == 3,
            "Cooldowns group proved owners of the same spell and exclude a different spell with the same old fingerprint")
    end
    local single = {recipeId = 11, professionId = 197, characterKey = "alice-realm",
        cooldownReadyAt = 110, cooldownObservedAt = 98, cooldownDuration = 30}
    local readyAlt = {recipeId = 11, professionId = 197, characterKey = "bob-realm",
        cooldownCharges = 1, maxCooldownCharges = 1}
    local spentAlt = {recipeId = 11, professionId = 197, characterKey = "cara-realm",
        cooldownReadyAt = 120, cooldownObservedAt = 97, cooldownDuration = 75}
    local unrelated = {recipeId = 12, professionId = 197, characterKey = "dave-realm",
        cooldownCharges = 4, maxCooldownCharges = 4}
    local unknownAlt = {recipeId = 11, professionId = 197, characterKey = "emma-realm",
        cooldownLimited = true}
    local otherProfession = {recipeId = 11, professionId = 164, characterKey = "finn-realm",
        cooldownReadyAt = 102, cooldownObservedAt = 99}
    local sampledAlt = {recipeId = 11, professionId = 197, characterKey = "gail-realm", cooldownSampled = true}
    local unsampledAlt = {recipeId = 11, professionId = 197, characterKey = "helen-realm"}
    local lone = assert(view.TileState({single}, single, at))
    assert(not lone.chargeMode and lone.charges == 0 and lone.readyAt == 110 and lone.seconds == 10
        and lone.duration == 30 and lone.observedAt == 98, "one-use tiles keep the full duration and sample separate")
    local partial = assert(view.TileState({readyAlt, unsampledAlt}, readyAlt, at))
    assert(partial.chargeMode and partial.charges == 1 and partial.unknown,
        "account tiles count known ready uses while another recipe owner is unobserved")
    local many = {single, readyAlt, readyAlt, spentAlt, unrelated, otherProfession, unknownAlt, sampledAlt, unsampledAlt}
    local account = assert(view.TileState(many, single, at))
    assert(account.chargeMode and account.charges == 2 and account.maxCharges == 5 and account.unknown
        and account.readyAt == 110 and account.duration == 30 and account.observedAt == 98,
        "account charges group the same recipe across distinct observed characters, including successful idle samples")
    account = assert(view.TileState(many, single, 110))
    assert(account.charges == 3 and account.readyAt == 120 and account.duration == 75
        and account.observedAt == 97 and account.seconds == 10,
        "one recharge increments account charges and switches the sweep to the next recorded timer")
    local recipeCharges = assert(view.TileState({charged}, charged, at))
    assert(recipeCharges.chargeMode and recipeCharges.charges == 2 and recipeCharges.maxCharges == 4
        and recipeCharges.readyAt == 103 and recipeCharges.duration == 24,
        "a character with native charges uses the recharge duration")
    recipeCharges = assert(view.TileState({charged}, charged, 110))
    assert(recipeCharges.charges == 3 and not recipeCharges.readyAt,
        "the tile only counts the one recharge that it observed")
    local sampledChargedAlt = {recipeId = charged.recipeId, professionId = charged.professionId,
        characterKey = "gail-realm", cooldownSampled = true}
    recipeCharges = assert(view.TileState({charged, sampledChargedAlt}, charged, at))
    assert(recipeCharges.charges == 2 and recipeCharges.unknown, "a timer-less sample cannot establish native charge count")
    assert(not view.TileState({unrelated, otherProfession}, single, at),
        "other producers with the same output cannot create a badge for the selected recipe")

    local clock = 1000000
    local remaining = 49 * 3600
    local mooncloth = {recipeId = 18560, professionId = 197, characterKey = "alice-realm",
        cooldownUntil = clock + remaining, cooldownObservedAt = clock - 60}
    ns.target = "forever"
    local fixed = assert(view.TileState({mooncloth}, mooncloth, clock))
    local detail = view.Text(mooncloth, clock, true)
    ns.target = nil
    assert(fixed.seconds == remaining and fixed.duration == 95 * 3600 and fixed.observedAt == clock - 60,
        "a pre-update Forever Mooncloth snapshot supports the full native cooldown without changing its expiry")
    assert(detail:find("2d1h", 1, true) and detail:find("3d23h", 1, true),
        "the cooldown tooltip distinguishes time remaining from the full cooldown")
    local variable = {recipeId = 201, professionId = 197, characterKey = "alice-realm",
        cooldownUntil = clock + 3670, cooldownObservedAt = clock - 30}
    assert(view.Text(variable, clock):find("Next in 1h", 1, true)
        and not view.Text(variable, clock):find("1h0", 1, true))
    assert(view.Text(variable, clock + 71):find("Next in 59:59", 1, true))
    variable.cooldownUntil = clock + 250
    local reset = assert(view.TileState({variable}, variable, clock))
    assert(reset.seconds == 250 and not reset.duration and reset.observedAt == clock - 30,
        "an unknown reset schedule keeps the actual sample and does not invent a full duration")
    variable.cooldownDuration = 120
    reset = assert(view.TileState({variable}, variable, clock))
    assert(reset.seconds == 250 and not reset.duration,
        "saved duration evidence shorter than the remaining cooldown is ignored")
end

network.RememberCurrentActor("Player-test-1")
network.RememberCurrentActor("Player-test-3")
assert(not records["Player-test-3"].networkActor, "the current player cannot label a different GUID's recipe cache")
current = {key = "alice-realm", name = "Alice", realm = "Realm", providerKey = "Alice-Shared", scopeVerified = true}
network.RememberCurrentActor("Player-test-1")
assert(network.Snapshot().byItem[1001][1].characterKey == alice.characterKey
    and records["Player-test-1"].networkActor.providerKey == "Alice-Shared")
local originalActor = current
ns.state.characterKey = "Player-test-2"
current = {key = "bob-realm", name = "Bob", realm = "Realm", scopeVerified = true}
local altCharged = network.Snapshot().byItem[1006][1]
local altCooldown = network.GetCooldown(altCharged)
assert(not altCharged.current and altCooldown.estimated and altCooldown.readyAt == 103 and altCooldown.observedAt == 98
    and altCooldown.duration == 24,
    "another character's saved observation keeps its countdown after switching characters")
ns.state.characterKey, current = "Player-test-1", originalActor
at = 103
local partialRecharge = network.Snapshot()
assert(partialRecharge.revision > snapshot.revision, "partial charge transitions expire the snapshot")
local projected = network.GetCooldown(partialRecharge.byItem[1006][1])
assert(projected.charges == 3 and projected.maxCharges == 4 and projected.projected and not projected.readyAt)
assert(network.GetCooldown(partialRecharge.byItem[1006][1], 300).charges == 3,
    "a single observed timer cannot infer additional charges without another measurement")
local missingMaximum = network.GetCooldown({cooldownCharges = 3})
assert(missingMaximum.charges == 3 and missingMaximum.maxCharges >= missingMaximum.charges,
    "an old observation without a maximum keeps its known charges")
at = 105
local expired = network.Snapshot()
assert(expired.revision > snapshot.revision and not expired.byItem[1001][1].cooldownUntil)
assert(network.GetCooldown(expired.byItem[1001][1]).charges == 1,
    "a legacy cache retains the one-use limit after its ready time")
altBuild.professions[197].recipesById[21].learned = false
altBuild.revision = altBuild.revision + 1
assert(#network.Snapshot().byItem[1001] == 1, "a newer unlearn record removes the route")

-- The disabled Retail workbench still captures same-character observations from
-- the settled provider pulse. Inspecting linked or unready recipes saves no data.
FluxLogisticsDB = nil
UnitGUID = function() return "Player-retail-1" end
GetBuildInfo = function() return "12.1.5", "1", "", 120105 end
local seenAt, linked, ready, callback, pulseRegions = 110, false, true
local alchemyRank = 45
local rows = {{recipeID = 61, skillLineID = 171, skillName = "Alchemy"}}
local function readsOpenRecipes(skillKey)
    assert(skillKey == 171)
    return rows, "observed"
end
Flux = {Inventory = {
    Register = function(_, listener, options) callback, pulseRegions = listener, options.regions end,
    Professions = {ListCachedRecipes = readsOpenRecipes, GetSkillInfo = function() return {scannedAt = seenAt} end},
}}
CreateFrame = function() error("already logged in") end
IsLoggedIn = function() return true end
ProfessionsFrame = {CraftingPage = {IsVisible = function() return true end}}
C_TradeSkillUI = {GetBaseProfessionInfo = function() return {professionID = 171} end,
    IsTradeSkillLinked = function() return linked end, IsTradeSkillReady = function() return ready end}
local retail = {disabled = true, enchantingTarget = "retail",
    Clients = {ListProfessions = function() return {{id = 171, name = "Alchemy", rank = alchemyRank, maxRank = 100}} end},
    NetworkInventory = ns.NetworkInventory}
load("Locale", retail)
local catalog = load("Catalog", retail)
local readModern = catalog.ReadModernRecipe
catalog.ReadModernRecipe = function(id)
    return {info = {name = "Potion " .. id}, minYield = 1, maxYield = 1, outputItemID = 6100 + id,
        choices = {{reagents = {{itemID = 50, quantity = 1}}}}, constraints = catalog.ReadConstraints(id)}
end
network = load("NetworkRecipes", retail)
assert(retail.disabled and callback and pulseRegions[1] == "professions")
local observed = network.Snapshot()
assert(observed.byItem[6161][1].observedAt == 110 and observed.byItem[6161][1].recipeId == 61)
local localCatalog = catalog.Snapshot()
seenAt = 120
callback()
assert(network.Snapshot().byItem[6161][1].observedAt == 120 and catalog.Snapshot() == localCatalog,
    "new observation dates refresh account views without rebuilding Flowcraft's recipe shapes")
alchemyRank = 46
callback()
assert(network.Snapshot().byItem[6161][1].skillRank == 46 and catalog.Snapshot() == localCatalog,
    "skill-only updates rerank account routes without rebuilding the local catalog")

local cooldownSeconds = 10.3
C_TradeSkillUI.GetRecipeCooldown = function() return cooldownSeconds, false, 1, 2 end
at = 120
callback()
local firstCharges = network.GetCooldown(network.Snapshot().byItem[6161][1])
assert(firstCharges.charges == 1 and firstCharges.maxCharges == 2 and firstCharges.readyAt == 131
    and firstCharges.observedAt == 120, "new public cooldown evidence uses an absolute server timer")
local observedCatalog = catalog.Snapshot()
cooldownSeconds, at = 9.3, 121
callback()
assert(catalog.Snapshot() == observedCatalog, "counting down does not churn the local catalog")
C_TradeSkillUI.GetRecipeCooldown = function() error("temporarily unavailable") end
callback()
assert(catalog.Snapshot() == observedCatalog, "a failed native read preserves verified cooldown state")
C_TradeSkillUI.GetRecipeCooldown = nil
rows[1].recipeID = 62
linked = true
callback()
assert(not network.Snapshot().byItem[6162])
linked, ready = false, false
callback()
assert(not network.Snapshot().byItem[6162])

FluxLogisticsDB, FluxCraftDB = nil, {schema = 2, setting = {marker = true}}
assert(catalog.GetAccountDatabase(false) == FluxCraftDB and not FluxLogisticsDB,
    "standalone reads leave the old save in place")
ready = true
callback()
assert(FluxLogisticsDB.setting.marker and FluxLogisticsDB.setting ~= FluxCraftDB.setting
    and not FluxCraftDB.catalog and network.Snapshot().byItem[6162], "Retail observation copies the legacy save")

rows[1].recipeID = 63
catalog.ReadModernRecipe = readModern
C_TradeSkillUI.GetRecipeInfo = function(id)
    return {name = "Quality potion", recipeID = id, learned = true, supportsQualities = true}
end
C_TradeSkillUI.GetProfessionInfoByRecipeID = function() return {parentProfessionID = 171} end
C_TradeSkillUI.GetRecipeSchematic = function()
    return {outputItemID = 6163, quantityMin = 2, quantityMax = 2,
        reagentSlotSchematics = {{quantityRequired = 3, reagents = {{itemID = 50}}}}}
end
callback()
local grade = network.Snapshot().byItem[6163][1]
assert(grade.nativePreview and grade.completeness == "complete" and grade.reagents[1].quantity == 3
    and catalog.Get(63).completeness == "partial", "Retail retains a native-only quality recipe with a material preview")

local newer = {schema = 3}
FluxLogisticsDB = newer
callback()
assert(FluxLogisticsDB == newer and not newer.catalog and not network.Snapshot().byItem[6162],
    "standalone observation declines a newer account schema")

do
    Flux, FluxLogisticsDB = nil, {}
    local book = {[1] = {171, "Alchemy"}, [4] = {356, "Fishing"}, [5] = {185, "Cooking"}, [6] = {129, "First Aid"}}
    GetProfessions = function() return 1, nil, nil, 4, 5, 6 end
    GetProfessionInfo = function(index)
        local line = assert(book[index])
        return line[2], nil, 40, 75, nil, nil, line[1]
    end
    local account = {state = {characterKey = "Player-test-1", build = 16001}, NetworkInventory = ns.NetworkInventory}
    load("Locale", account)
    local known = load("Catalog", account)
    local network = load("NetworkRecipes", account)
    known.Refresh()
    local learned = network.Snapshot()
    local professions = learned.characters[1].professions
    assert(#professions == 4 and professions[1].id == 171 and professions[2].id == 185
        and professions[3].id == 129 and professions[4].id == 356 and professions[4].recipes == 0
        and not next(learned.byItem), "the known roster saves secondary skills without an open or cached recipe list")
    GetProfessions = function() end
    known.Refresh()
    assert(network.Snapshot() == learned, "a transient empty roster does not discard learned professions")
    current = {key = "bob-realm", name = "Bob", realm = "Realm", scopeVerified = true}
    account.state.characterKey = "Player-test-2"
    local offline = network.Snapshot().characters[1]
    assert(not offline.current and offline.key == "alice-realm" and offline.professions[2].id == 185,
        "a known secondary skill remains visible after switching characters")
end

do
    local key, altKey, interface, clientBuild = "Player-Scoped-1", "Player-Scoped-2", 30405, 63697
    local id, itemID = "legacy:spell:53834", 39911
    local ownCut, altCut = recipe(id, itemID), recipe(id, itemID)
    for _, cut in ipairs({ownCut, altCut}) do
        cut.legacy, cut.legacySpellID, cut.build, cut.professionId = true, 53834, interface, 755
        cut.yieldMin, cut.yield, cut.yieldMax = 1, 1, 1
    end
    ownCut.characterKey, altCut.characterKey = key, altKey
    local localBuild = {revision = 1, clientBuild = tostring(clientBuild), professions = {[755] = {
        id = 755, name = "Jewelcrafting", recipesById = {[id] = ownCut},
    }}}
    local remoteBuild = {revision = 1, clientBuild = tostring(clientBuild), professions = {[755] = {
        id = 755, name = "Jewelcrafting", recipesById = {[id] = altCut},
    }}}
    local actor = {key = "alice-realm", name = "Alice", scopeVerified = true}
    local liveActor = actor
    local altActor = {key = "bob-realm", name = "Bob", scopeVerified = true}
    local db = {catalog = {characters = {
        [key] = {networkActor = actor, builds = {[interface] = localBuild}},
        [altKey] = {networkActor = altActor, builds = {[interface] = remoteBuild}},
    }}}
    local inactive, recognized, reads = true, true, 0
    local historical = {target = "classic", state = {characterKey = key, build = interface, db = db},
        Catalog = {CurrentClientBuild = function() return clientBuild end},
        NetworkInventory = {GetCurrentActor = function() return liveActor end},
        CraftOutput = {IsVariableRecipe = function(cut) return recognized and cut.id == id end,
            GetGuaranteedVariableRecipeOutput = function(cut, scope)
                assert(cut == ownCut and scope.characterKey == key and scope.build == interface and scope.clientBuild == clientBuild,
                    "Only an explicit current actor/build proof may consult the live passive")
                reads = reads + 1
                if inactive then
                    return {source = "gem-perfection", itemID = itemID, outputMin = 1, outputMax = 1,
                        masteryActive = false, bonusKnown = true}
                end
            end}}
    local savedRoutes = load("NetworkRecipes", historical)
    local routes = assert(savedRoutes.Snapshot().byItem[itemID])
    assert(#routes == 1 and routes[1].current and routes[1].characterKey == actor.key
        and routes[1].yield == 1 and routes[1].yieldMax == 1
        and routes[1].outputProfile.source == "gem-perfection" and reads == 1,
        "Current qualification cannot promote the same cut from an offline character's stable snapshot")
    liveActor = nil
    assert(not savedRoutes.Snapshot().byItem[itemID] and reads == 1,
        "A saved actor identity cannot preserve a cached route after the live owner proof disappears")
    liveActor = actor
    assert(savedRoutes.Snapshot().byItem[itemID][1].characterKey == actor.key and reads == 2)
    inactive, localBuild.revision = false, 2
    assert(not savedRoutes.Snapshot().byItem[itemID] and reads == 3,
        "A mastery resample removes the previously guaranteed route after the catalog revision changes")
    inactive, localBuild.revision, ownCut.characterKey = true, 3, altKey
    assert(not savedRoutes.Snapshot().byItem[itemID] and reads == 3,
        "A current bucket cannot confer ownership upon a stale recipe from another character")
    ownCut.characterKey, localBuild.revision = key, 4
    assert(savedRoutes.Snapshot().byItem[itemID][1].characterKey == actor.key and reads == 4)
    localBuild.clientBuild = "63698"
    assert(not savedRoutes.Snapshot().byItem[itemID] and reads == 4,
        "Live mastery cannot qualify a differently pinned catalog source")
    recognized, localBuild.revision = false, 5
    ownCut.outputProfile, altCut.outputProfile = {source = "gem-perfection"}, {source = "gem-perfection"}
    assert(not savedRoutes.Snapshot().byItem[itemID] and reads == 4,
        "A persisted gem proof still needs current qualification after the static family becomes unknown")
end

print("Account recipe identities, availability, observation freshness and Retail capture verified")
