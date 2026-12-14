local _, FC = ...

local NetworkRecipes = {}
FC.NetworkRecipes = NetworkRecipes

local cached, generation = nil, 0
local foreverMoonclothDuration = 95 * 3600

local function safe(value)
    return not (issecretvalue and issecretvalue(value))
end

local function stringValue(value)
    return safe(value) and type(value) == "string" and value ~= "" and value or nil
end

local function positiveInteger(value)
    return safe(value) and type(value) == "number" and value > 0 and value < math.huge
        and value % 1 == 0 and value or nil
end

local function now()
    return (GetServerTime and positiveInteger(GetServerTime())) or (time and positiveInteger(time()))
end

local function cooldownFacts(constraints)
    local readyAt = positiveInteger(constraints.cooldownReadyAt) or positiveInteger(constraints.cooldownUntil)
        or positiveInteger(constraints.cooldownRechargeAt)
    local maximum = positiveInteger(constraints.maxCooldownCharges)
    local charges = constraints.cooldownCharges
    if not (safe(charges) and type(charges) == "number" and charges >= 0 and charges < math.huge and charges % 1 == 0) then
        charges = nil
    end
    local limited = readyAt or maximum or charges ~= nil or constraints.sharedCooldownUnverified == true
        or constraints.cooldownLimited == true
    if not limited then return end
    if not maximum and not charges and readyAt then charges = 0 end
    maximum = maximum or math.max(1, (charges or 0) + (readyAt and 1 or 0))
    if charges then charges = math.min(charges, maximum) end
    return true, charges, maximum, readyAt
end

local function cooldownDuration(recipe, constraints, maximum, seconds)
    local measured = positiveInteger(constraints.cooldownDuration)
    if measured and (not seconds or seconds <= measured + 1) then return measured end
    -- SpellCooldowns for Forever 1.60.1 stores 342000000 ms for Mooncloth
    -- (18560). The recipe description rounds it to four days.
    local recipeID = positiveInteger(recipe.legacySpellID) or positiveInteger(recipe.recipeID)
        or positiveInteger(recipe.recipeId) or positiveInteger(recipe.id)
    if maximum == 1 and (FC.enchantingTarget or FC.target) == "forever" and recipeID == 18560
        and (not seconds or seconds <= foreverMoonclothDuration + 1) then
        return foreverMoonclothDuration
    end
end

-- Blizzard's recipe query exposes the next use, not a series of recharge
-- times. A saved timer can advance the known charge count only once.
function NetworkRecipes.GetCooldown(recipe, at)
    if type(recipe) ~= "table" then return end
    local constraints = type(recipe.constraints) == "table" and recipe.constraints or recipe
    local limited, charges, maximum, readyAt = cooldownFacts(constraints)
    if not limited then return end
    at = positiveInteger(at) or now()
    local projected = readyAt and at and at >= readyAt
    if projected then
        charges = math.min((charges or 0) + 1, maximum)
        readyAt = nil
    end
    local seconds = readyAt and at and readyAt - at or nil
    local duration = cooldownDuration(recipe, constraints, maximum, seconds)
    return {charges = charges, maxCharges = maximum, readyAt = readyAt,
        seconds = seconds, duration = duration,
        known = charges ~= nil, projected = projected and true or nil,
        estimated = recipe.current == false or projected and true or nil,
        observedAt = positiveInteger(constraints.cooldownObservedAt) or positiveInteger(recipe.observedAt)}
end

local function savedCatalog()
    local db
    if FC.Catalog and FC.Catalog.GetAccountDatabase then
        db = FC.Catalog.GetAccountDatabase(false)
    else
        db = FC.state and FC.state.db or _G.FluxLogisticsDB
    end
    local catalog = type(db) == "table" and db.catalog
    return type(catalog) == "table" and type(catalog.characters) == "table" and catalog.characters or nil
end

local function currentCatalogKey()
    return FC.state and stringValue(FC.state.characterKey) or (UnitGUID and stringValue(UnitGUID("player")))
end

local function currentInterface()
    return FC.state and positiveInteger(FC.state.build) or (GetBuildInfo and positiveInteger(select(4, GetBuildInfo())))
end

local function currentActor()
    local inventory = FC.NetworkInventory
    local actor = inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
    if type(actor) == "table" and actor.scopeVerified == true and stringValue(actor.key) and stringValue(actor.name) then
        return actor
    end
end

-- Catalog keys are local GUIDs. Record the relationship only while both the
-- catalog and inventory provider identify the same logged-in character.
function NetworkRecipes.RememberCurrentActor(catalogKey)
    if not stringValue(catalogKey) or catalogKey ~= currentCatalogKey() then return end
    local records = savedCatalog()
    local record = records and records[catalogKey]
    if type(record) ~= "table" then return end
    local actor = currentActor()
    if not actor then return end
    local realm = stringValue(actor.realm)
    local providerKey = stringValue(actor.providerKey)
    local old = record.networkActor
    if type(old) == "table" and old.key == actor.key and old.name == actor.name
        and old.realm == realm and old.providerKey == providerKey then return end
    record.networkActor = {key = actor.key, name = actor.name, realm = realm, providerKey = providerKey, linkedAt = now()}
end

local function sourcesForBuild(records, interface, ownCatalogKey, actor)
    local byKey, sources = {}, {}
    for catalogKey, entry in pairs(records or {}) do
        local builds = type(entry) == "table" and entry.builds
        local build = type(builds) == "table" and builds[interface]
        local current = catalogKey == ownCatalogKey
        local identity = current and actor or type(entry) == "table" and entry.networkActor
        if type(build) == "table" and type(identity) == "table" and stringValue(catalogKey)
            and stringValue(identity.key) and stringValue(identity.name) then
            local source = {catalogKey = catalogKey, actor = identity, build = build, current = current,
                linkedAt = positiveInteger(identity.linkedAt) or 0}
            local previous = byKey[identity.key]
            if not previous or current or (not previous.current and (source.linkedAt > previous.linkedAt
                or source.linkedAt == previous.linkedAt and catalogKey < previous.catalogKey)) then
                byKey[identity.key] = source
            end
        end
    end
    for _, source in pairs(byKey) do sources[#sources + 1] = source end
    table.sort(sources, function(a, b) return a.actor.key < b.actor.key end)
    return sources
end

function NetworkRecipes.GetCharacterProfessions(providerKey, guid)
    local inventory = FC.NetworkInventory
    local actor = inventory and inventory.GetActorByProviderKey and inventory.GetActorByProviderKey(providerKey)
    local interface = currentInterface()
    if not (actor and actor.scopeVerified == true and interface) then return end
    for _, source in ipairs(sourcesForBuild(savedCatalog(), interface, currentCatalogKey(), currentActor())) do
        local savedGUID = source.catalogKey:match("^Player%-%d+%-%x+$")
        if source.actor.key == actor.key and (not stringValue(guid) or not savedGUID or savedGUID == guid) then
            local byID, rows = {}, {}
            local roster, professions = source.build.networkProfessions, source.build.professions
            for id, name in pairs(type(roster) == "table" and roster or {}) do
                if positiveInteger(id) and stringValue(name) then byID[id] = {name = name} end
            end
            for _, bucket in pairs(type(professions) == "table" and professions or {}) do
                local id = type(bucket) == "table" and positiveInteger(bucket.id)
                local name = id and stringValue(bucket.name)
                if name and (bucket.observed == true or byID[id]) then
                    local row = byID[id] or {name = name}
                    local rank, maximum = positiveInteger(bucket.skillRank), positiveInteger(bucket.skillMax)
                    if rank and maximum and rank <= maximum then row.rank, row.maximum = rank, maximum end
                    byID[id] = row
                end
            end
            for _, row in pairs(byID) do rows[#rows + 1] = row end
            table.sort(rows, function(left, right) return left.name < right.name end)
            return rows
        end
    end
end

local function signature(sources, interface)
    local parts = {tostring(interface)}
    for _, source in ipairs(sources) do
        local actor, build = source.actor, source.build
        parts[#parts + 1] = table.concat({actor.key, actor.name, stringValue(actor.realm) or "",
            stringValue(actor.providerKey) or "", source.catalogKey, source.current and "1" or "0",
            tostring(build.revision or 0), tostring(build.networkRevision or 0), tostring(build.clientBuild or 0)}, "\t")
    end
    return table.concat(parts, "\n")
end

local function copyReagents(source)
    if type(source) ~= "table" then return end
    local reagents = {}
    for _, reagent in ipairs(source) do
        local itemID = type(reagent) == "table" and positiveInteger(reagent.itemID)
        local quantity = itemID and positiveInteger(reagent.quantity)
        if not quantity then return end
        reagents[#reagents + 1] = {itemID = itemID, quantity = quantity}
    end
    return reagents
end

local function itemProducer(recipe, professionID, currentScope)
    if type(recipe) ~= "table" or recipe.learned ~= true or recipe.supersededByRecipeID
        or recipe.outputKind ~= "item" or not stringValue(recipe.name) then return end
    local itemID, output = positiveInteger(recipe.outputItemID), FC.CraftOutput
    local savedProfile = recipe.outputProfile
    local savedGemProof = type(savedProfile) == "table" and savedProfile.source == "gem-perfection"
    if itemID and not savedGemProof
        and not (output and output.IsVariableRecipe and output.IsVariableRecipe(recipe, professionID)) then
        return itemID
    end
    if not (itemID and currentScope and recipe.characterKey == currentScope.characterKey
        and recipe.build == currentScope.build and recipe.completeness == "complete"
        and output and output.GetGuaranteedVariableRecipeOutput) then return end
    local fixed = output.GetGuaranteedVariableRecipeOutput(recipe, currentScope)
    if fixed and fixed.source == "gem-perfection" and fixed.itemID == itemID
        and fixed.outputMin == 1 and fixed.outputMax == 1 then
        return itemID, fixed
    end
end

local function recipeAliases(bucket, catalog)
    local links, sources = {}, {}
    if not (catalog and catalog.IsUsableClassicRecipeAlias and type(bucket.classicRecipeAliases) == "table") then
        return links, sources
    end
    for id, target in pairs(bucket.classicRecipeAliases) do
        local old, current = bucket.recipesById[id], bucket.recipesById[target]
        if catalog.WithCurrentStockYield then current = catalog.WithCurrentStockYield(current) end
        if stringValue(id) and stringValue(target) and id ~= target and catalog.IsUsableClassicRecipeAlias(old, current) then
            local itemID = itemProducer(current, bucket.id)
            if itemID and old.outputKind == "item" and old.outputItemID == itemID then links[id] = target end
        end
    end
    for id, target in pairs(links) do
        if not links[target] then
            sources[target] = sources[target] or {}
            sources[target][id] = true
        end
    end
    return links, sources
end

function NetworkRecipes.MatchesRecipe(recipe, id)
    return type(recipe) == "table" and id ~= nil and (recipe.recipeId == id
        or type(recipe.recipeAliases) == "table" and recipe.recipeAliases[id] == true) or false
end

function NetworkRecipes.StableRecipeID(recipe)
    local id = recipe.recipeId or recipe.id
    if type(id) ~= "string" or not id:match("^legacy:fp:") or not recipe.recipeAliases then return id end
    local linked
    for source in pairs(recipe.recipeAliases) do
        if type(source) == "string" and source:match("^legacy:spell:[1-9]%d*$") then
            if linked and source ~= linked then return id end
            linked = source
        end
    end
    return linked or id
end

function NetworkRecipes.SameRecipe(first, second)
    local id = NetworkRecipes.StableRecipeID(first)
    return first == second or id ~= nil and id == NetworkRecipes.StableRecipeID(second)
        and first.professionId == second.professionId
end

local function addProfession(character, snapshot, bucket, buildStore, at, expires, currentScope)
    if type(bucket) ~= "table" or type(bucket.recipesById) ~= "table" then return expires end
    local profession = {id = positiveInteger(bucket.id), name = stringValue(bucket.name), recipes = 0}
    local skillRank, skillMax = positiveInteger(bucket.skillRank), positiveInteger(bucket.skillMax)
    local catalog = FC.Catalog
    local outcomes = buildStore.craftOutcomes
    local links, aliases = recipeAliases(bucket, catalog)
    for recipeId, saved in pairs(bucket.recipesById) do
        local recipe = catalog and catalog.WithCurrentStockYield and catalog.WithCurrentStockYield(saved) or saved
        local validId = positiveInteger(recipeId) or stringValue(recipeId)
        local target = links[recipeId]
        local hiddenAlias = target and aliases[target] and aliases[target][recipeId]
        local itemID, fixed
        if not hiddenAlias then itemID, fixed = itemProducer(recipe, profession.id, currentScope) end
        if validId and itemID then
            local yield = fixed and fixed.outputMin or positiveInteger(recipe.yieldMin) or positiveInteger(recipe.yield)
            local profile = fixed or recipe.outputProfile
            local storedProfile = catalog and catalog.StoredOutputProfile
            if storedProfile then profile = storedProfile(profile, recipe.recipeID or validId) end
            local yieldMax = fixed and fixed.outputMax or profile ~= recipe.outputProfile and profile.outputMax or recipe.yieldMax
            local receipt = type(outcomes) == "table" and outcomes[recipeId]
            local nativePreview = FC.enchantingTarget == "retail" and recipe.nativePreview
            local reagents = copyReagents(recipe.completeness == "complete" and recipe.reagents or nativePreview)
            local observedAt = type(bucket.observedAtByRecipe) == "table"
                and positiveInteger(bucket.observedAtByRecipe[recipeId]) or positiveInteger(recipe.observedAt)
            local constraints = type(recipe.constraints) == "table" and recipe.constraints or {}
            local limited, charges, maxCharges, readyAt = cooldownFacts(constraints)
            local cooldown = readyAt and (not charges or charges == 0) and (not at or readyAt > at) and readyAt or nil
            if readyAt and at and readyAt > at then expires = math.min(expires, readyAt) end
            local route = {characterKey = character.key, recipeId = validId, name = recipe.name,
                recipeAliases = aliases[recipeId],
                profession = stringValue(recipe.professionName) or profession.name,
                professionId = positiveInteger(recipe.professionId) or profession.id,
                skillRank = skillRank, skillMax = skillMax, outputLink = stringValue(recipe.outputLink),
                icon = positiveInteger(recipe.icon) or stringValue(recipe.icon),
                nativePreview = nativePreview and true or nil,
                yield = yield, yieldMax = positiveInteger(yieldMax) or yield, outputProfile = profile,
                outputObservation = type(receipt) == "table" and receipt.outputItemID == itemID
                    and receipt.recipeLevel == nil and receipt.outputVariantKey == nil and receipt or nil,
                batchOutputObservation = catalog and catalog.ReadNativeCraftBatch
                    and catalog.ReadNativeCraftBatch(buildStore, recipeId, itemID),
                cooldownUntil = cooldown, cooldownReadyAt = readyAt, cooldownLimited = limited,
                cooldownRechargeAt = readyAt and charges and charges > 0 and readyAt or nil,
                cooldownCharges = charges, maxCooldownCharges = maxCharges,
                cooldownDuration = limited and cooldownDuration(recipe, constraints, maxCharges,
                    readyAt and at and readyAt - at) or nil,
                cooldownSampled = constraints.cooldownSampled == true or nil,
                cooldownObservedAt = positiveInteger(constraints.cooldownObservedAt) or limited and observedAt,
                reagents = reagents,
                completeness = reagents and yield and "complete" or "partial", observedAt = observedAt,
                stale = observedAt == nil, current = character.current}
            local routes = snapshot.byItem[itemID]
            if not routes then routes = {}; snapshot.byItem[itemID] = routes end
            routes[#routes + 1] = route
            if route.recipeAliases and route.professionId then
                local all = snapshot.aliasedRecipes
                local actor = all[character.key] or {}
                all[character.key] = actor
                local skill = actor[route.professionId] or {}
                actor[route.professionId] = skill
                skill[validId] = route
                for id in pairs(route.recipeAliases) do skill[id] = route end
            end
            profession.recipes = profession.recipes + 1
            if observedAt and (not profession.observedAt or observedAt > profession.observedAt) then
                profession.observedAt = observedAt
            end
        end
    end
    if profession.recipes > 0 then character.professions[#character.professions + 1] = profession end
    return expires
end

function NetworkRecipes.Snapshot()
    local records, interface, catalogKey = savedCatalog(), currentInterface(), currentCatalogKey()
    local activeActor = currentActor()
    local sources = sourcesForBuild(records, interface, catalogKey, activeActor)
    local catalog = FC.Catalog
    local clientBuild = catalog and catalog.CurrentClientBuild and catalog.CurrentClientBuild()
    local key, at = signature(sources, interface), now()
    key = key .. "\n" .. tostring(clientBuild) .. "\n" .. tostring(activeActor ~= nil)
    if cached and cached.records == records and cached.key == key and (not at or at < cached.expires) then
        return cached.value
    end
    generation = generation + 1
    local value = {characters = {}, byItem = {}, aliasedRecipes = {}, revision = generation}
    local expires = math.huge
    for _, source in ipairs(sources) do
        local actor = source.actor
        local character = {key = actor.key, name = actor.name, realm = stringValue(actor.realm),
            providerKey = stringValue(actor.providerKey), current = source.current, professions = {}}
        local currentScope
        if source.current and activeActor and actor.key == activeActor.key and catalogKey == source.catalogKey and clientBuild
            and tonumber(source.build.clientBuild) == clientBuild then
            currentScope = {characterKey = catalogKey, build = interface, clientBuild = clientBuild}
        end
        value.characters[#value.characters + 1] = character
        for _, bucket in pairs(type(source.build.professions) == "table" and source.build.professions or {}) do
            expires = addProfession(character, value, bucket, source.build, at, expires, currentScope)
        end
        local learned = source.build.networkProfessions
        if type(learned) == "table" then
            local seen = {}
            for _, profession in ipairs(character.professions) do
                if profession.id then seen[profession.id] = true end
            end
            for id, name in pairs(learned) do
                if positiveInteger(id) and stringValue(name) and not seen[id] then
                    character.professions[#character.professions + 1] = {id = id, name = name, recipes = 0}
                end
            end
        end
        table.sort(character.professions, function(a, b)
            if (a.name or "") == (b.name or "") then return (a.id or 0) < (b.id or 0) end
            return (a.name or "") < (b.name or "")
        end)
    end
    for _, routes in pairs(value.byItem) do
        table.sort(routes, function(a, b)
            if a.characterKey == b.characterKey then return tostring(a.recipeId) < tostring(b.recipeId) end
            return a.characterKey < b.characterKey
        end)
    end
    cached = {records = records, key = key, value = value, expires = expires}
    return value
end

function NetworkRecipes.GetAliasedRecipe(actorKey, professionID, recipeID)
    local snapshot = NetworkRecipes.Snapshot()
    local actor = snapshot.aliasedRecipes and snapshot.aliasedRecipes[actorKey]
    local recipes = actor and actor[positiveInteger(professionID)]
    return recipes and recipes[recipeID]
end

-- The companion can run without Flowcraft's Execution inventory listener.
if FC.disabled and FC.enchantingTarget == "retail" and CreateFrame then
    local function canObserve()
        local characters = savedCatalog()
        local saved = type(_G.FluxLogisticsDB) == "table" and characters and characters[currentCatalogKey()]
        local native = _G.ProfessionsFrame
        local page = native and native.CraftingPage
        return saved or (page and page.IsVisible and page:IsVisible())
            or (GetProfessions and GetProfessionInfo and currentActor())
    end
    local function observe()
        if not canObserve() then return end
        FC.Catalog.Refresh()
        local orders = FC.NetworkOrders
        if orders and orders.ReconcileCooldowns then orders.ReconcileCooldowns() end
    end
    local function register()
        local inventory = _G.Flux and _G.Flux.Inventory
        if not (inventory and inventory.Register and canObserve()) then return end
        inventory.Register("FluxLogistics.NetworkRecipes", observe, {regions = {"professions"}})
        observe()
        return true
    end
    if not (IsLoggedIn and IsLoggedIn() and register()) then
        local events = CreateFrame("Frame")
        events:RegisterEvent("PLAYER_LOGIN")
        events:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
        events:SetScript("OnEvent", function(self)
            if register() then
                self:UnregisterEvent("PLAYER_LOGIN")
                self:UnregisterEvent("TRADE_SKILL_LIST_UPDATE")
            end
        end)
    end
end

return NetworkRecipes
