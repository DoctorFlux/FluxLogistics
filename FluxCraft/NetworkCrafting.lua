local _, FC = ...
local Crafting = {MaxQuantity = 10000, MaxPriority = 999}
FC.NetworkCrafting = Crafting
local professionSnapshot, professionActor, professions, comparisonCache

local function validKey(value)
    if type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0 then return value end
    if type(value) == "string" and value ~= "" then return value end
end

local function professionKey(recipe)
    local value = recipe and validKey(recipe.professionId)
    return value and tostring(value)
end

local function exactKey(profession, recipe)
    local id = validKey(recipe)
    if id then return (profession or "") .. ":" .. type(id) .. ":" .. tostring(id) end
end

local function recipeKey(recipe)
    return exactKey(professionKey(recipe), recipe.recipeId)
end

local function aliasedRecipe(actorKey, professionID, recipeID)
    local observed = FC.NetworkRecipes
    return actorKey and recipeID ~= nil and observed and observed.GetAliasedRecipe
        and observed.GetAliasedRecipe(actorKey, tonumber(professionID), recipeID)
end

local function matchesRecipe(recipe, id)
    local observed = FC.NetworkRecipes
    return recipe.recipeId == id or observed and observed.MatchesRecipe and observed.MatchesRecipe(recipe, id)
end

local function stableRecipeID(recipe)
    local observed = FC.NetworkRecipes
    return observed and observed.StableRecipeID and observed.StableRecipeID(recipe) or recipe.recipeId or recipe.id
end

local function requester(data)
    local inventory = FC.NetworkInventory
    return data and data.activeCharacter or inventory and inventory.GetCurrentActor and inventory.GetCurrentActor()
end

local function currentTime()
    return GetServerTime and GetServerTime() or time and time()
end

local function wholeAmount(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function quantityForCasts(recipe, casts, now)
    local orders, observed = FC.NetworkOrders, FC.NetworkRecipes
    local quantity = orders and orders.CastsToItems and orders.CastsToItems(recipe, casts)
    if not quantity then return end
    local cooldown = observed and observed.GetCooldown and observed.GetCooldown(recipe, now)
    if not cooldown or not wholeAmount(cooldown.maxCharges) or casts <= cooldown.maxCharges then return quantity end
end

function Crafting.CanRequestCasts(recipe)
    return quantityForCasts(recipe, 1, currentTime()) ~= nil
end

local function evaluateCrafters(data, itemID, recipes, quantity, activeKey, now, reserved, price, search, casts)
    if not casts then
        return FC.Network.Crafters(data, {itemID = itemID, recipes = recipes}, quantity,
            nil, now, activeKey, reserved, price, search)
    end
    local routes = {}
    for _, recipe in ipairs(recipes) do
        local ownQuantity = quantityForCasts(recipe, casts, now)
        if ownQuantity then
            local options = FC.Network.Crafters(data, {itemID = itemID, recipes = {recipe}}, ownQuantity,
                nil, now, activeKey, reserved, price, search)
            if options[1] then routes[#routes + 1] = options[1] end
        end
    end
    return FC.Network.SortCrafters(routes)
end

local function accountDB(write)
    local state = FC.state
    local db = state and state.db or _G.FluxLogisticsDB or _G.FluxCraftDB
    if db == nil and write then
        if state and not state.ready then return end
        db = {}
        _G.FluxLogisticsDB = db
    end
    if type(db) == "table" and (tonumber(db.schema) or 0) <= 2 then return db end
end

local function priorityScope(actor)
    local orders = FC.NetworkOrders
    return orders and orders.GetScope and orders.GetScope(actor)
end

local function priorityRules(db, world, field, write)
    if not db or not world then return end
    local worlds = db[field]
    if worlds == nil and write then
        worlds = {}
        db[field] = worlds
    end
    if type(worlds) ~= "table" then return end
    local rules = worlds[world]
    if rules == nil and write then
        rules = {}
        worlds[world] = rules
    end
    if type(rules) == "table" then return rules end
end

local routePreferenceRevision = 0

local function changed(reason, actorKey, professionID, recipeID)
    routePreferenceRevision = routePreferenceRevision + 1
    if FC.Emit then FC:Emit("CRAFTING_PREFERENCES_CHANGED", reason, actorKey, professionID, recipeID) end
end

function Crafting.IsVisible()
    local db = accountDB()
    return not db or db.networkCraftingVisible ~= false
end

function Crafting.SetVisible(visible)
    if type(visible) ~= "boolean" then return false, "invalid-request" end
    if Crafting.IsVisible() == visible then return true end
    local db = accountDB(true)
    if not db then return false, "saved-unavailable" end
    if visible then db.networkCraftingVisible = nil
    else db.networkCraftingVisible = false end
    changed("visibility")
    return true
end

local function recipeListingRules(actor)
    return priorityRules(accountDB(), priorityScope(actor), "networkCraftRecipeListings")
end

local function recipeListed(rules, key, profession, aliases)
    if not rules or not key then return false end
    if rules[key] == true then return true end
    for id in pairs(aliases or {}) do
        if rules[exactKey(profession, id)] == true then return true end
    end
    return false
end

function Crafting.IsRecipeVisible(professionID, recipeID, actorKey)
    local actor = requester()
    local profession = validKey(professionID)
    local recipe = profession and aliasedRecipe(actorKey or actor and actor.key, profession, recipeID)
    local key = profession and exactKey(tostring(profession), recipe and recipe.recipeId or recipeID)
    return recipeListed(recipeListingRules(actor), key, tostring(profession), recipe and recipe.recipeAliases)
end

function Crafting.SetRecipeVisible(professionID, recipeID, visible)
    local profession = validKey(professionID)
    local actor = requester()
    local recipe = profession and aliasedRecipe(actor and actor.key, profession, recipeID)
    local key = profession and exactKey(tostring(profession), recipe and recipe.recipeId or recipeID)
    if not key or type(visible) ~= "boolean" then return false, "invalid-request" end
    local world = priorityScope(actor)
    if not world then return false, "source-unavailable" end
    local rules = priorityRules(accountDB(visible), world, "networkCraftRecipeListings", visible)
    if not rules then
        if visible then return false, "saved-unavailable" end
        return true
    end
    local aliases = recipe and recipe.recipeAliases
    if recipeListed(rules, key, tostring(profession), aliases) ~= visible then
        for id in pairs(aliases or {}) do rules[exactKey(tostring(profession), id)] = nil end
        rules[key] = visible or nil
        professionSnapshot, comparisonCache = nil, nil
        changed("recipe-visibility", nil, professionID, recipeID)
    end
    return true
end

local function sameWorld(first, second)
    local orders = FC.NetworkOrders
    return first and second and orders and orders.SameWorld and orders.SameWorld(first, second)
end

local function usableActor(actor)
    return actor and actor.hidden ~= true and actor.stockUnverified ~= true
end

local function canRoute(actor, recipient)
    return usableActor(actor) and recipient and (actor.key == recipient.key
        or sameWorld(actor, recipient) and type(actor.mailRecipient) == "string" and actor.mailRecipient ~= ""
        and type(recipient.mailRecipient) == "string" and recipient.mailRecipient ~= "")
end

local function visibleCandidates(data, item, crafterKey, active, rules, includeBound)
    local candidates = {}
    if not (active and rules and item and item.recipes) then return candidates end
    local binding, bindingChecked
    for _, recipe in ipairs(item.recipes) do
        if (not crafterKey or recipe.characterKey == crafterKey)
            and recipeListed(rules, recipeKey(recipe), professionKey(recipe), recipe.recipeAliases) then
            local actor = data.byCharacter[recipe.characterKey]
            if canRoute(actor, active) then
                if actor.key ~= active.key and not bindingChecked then
                    binding = FC.Network.CanRequestItem(item.itemID, nil, true)
                    bindingChecked = true
                end
                if actor.key == active.key or binding ~= false or includeBound then
                    candidates[#candidates + 1] = recipe
                end
            end
        end
    end
    return candidates, binding
end

function Crafting.Candidates(data, item, crafterKey)
    local active = requester(data)
    return (visibleCandidates(data, item, crafterKey, active, recipeListingRules(active)))
end

function Crafting.MailboxCandidates(data, item, crafterKey)
    local active = requester(data)
    local candidates, binding = visibleCandidates(data, item, crafterKey, active, recipeListingRules(active), true)
    return candidates, binding, active and active.key
end

function Crafting.SupportsMailboxRecraft()
    return type(_G.ProfessionsCustomerOrders_LoadUI) == "function" and EventRegistry and EventRegistry.RegisterCallback
        and C_Timer and C_Timer.After and C_CraftingOrders and C_CraftingOrders.OpenCustomerCraftingOrders
        and C_CraftingOrders.PlaceNewOrder
        and C_TradeSkillUI and C_TradeSkillUI.GetRecraftItems and C_TradeSkillUI.GetOriginalCraftRecipeID
        and C_Item and C_Item.GetItemLocation and C_Item.DoesItemExist and C_Item.GetItemID and C_Item.GetItemGUID
        and Enum and Enum.CraftingOrderType and Enum.CraftingOrderType.Personal ~= nil
end

local function mailboxRecraftSource(data, item, crafterKey)
    if not item or not crafterKey then return end
    local active, source = requester(data), data.byCharacter[crafterKey]
    if not (active and usableActor(source) and active.key ~= crafterKey and sameWorld(active, source)) then return end
    local target = source.mailRecipient
    if type(target) ~= "string" or target == "" then return end
    local recipes = {}
    for _, recipe in ipairs(Crafting.MailboxCandidates(data, item, crafterKey)) do
        if type(recipe.recipeId) == "number" then recipes[recipe.recipeId] = true end
    end
    if next(recipes) then return active.key, target, recipes end
end

local function mailboxRecraftItem(guid, itemID, recipes)
    local location = C_Item.GetItemLocation(guid)
    if not (location and C_Item.DoesItemExist(location) and C_Item.GetItemGUID(location) == guid
        and C_Item.GetItemID(location) == itemID) then return end
    local recipeID, abilityID = C_TradeSkillUI.GetOriginalCraftRecipeID(guid)
    if recipes[recipeID] and type(abilityID) == "number" and abilityID > 0 then return location, recipeID end
end

function Crafting.GetMailboxRecraftTargets(data, itemID, crafterKey)
    local items = {}
    if not Crafting.SupportsMailboxRecraft() or InCombatLockdown and InCombatLockdown() then return items end
    local player, target, recipes = mailboxRecraftSource(data, data.byItem[itemID], crafterKey)
    if not recipes then return items end
    for _, guid in ipairs(C_TradeSkillUI.GetRecraftItems() or {}) do
        local location, recipeID = mailboxRecraftItem(guid, itemID, recipes)
        if location then
            items[#items + 1] = {guid = guid, recipeID = recipeID, location = location,
                link = C_Item.GetItemLink and C_Item.GetItemLink(location)}
        end
    end
    return items, player, target
end

local pendingMailboxRecraft, watchingMailboxRecraft
local function applyMailboxRecraft()
    local intent = pendingMailboxRecraft
    if not intent then return end
    C_Timer.After(0, function()
        if pendingMailboxRecraft ~= intent or InCombatLockdown and InCombatLockdown() then return end
        local frame = _G.ProfessionsCustomerOrdersFrame
        local form = frame and frame.Form
        local order = form and form.order
        if not (form and form:IsVisible() and order and order.isRecraft and not form.committed
            and not form.pendingOrderPlacement and not form.recraftGUID and form.Init and form.SetRecraftItemGUID
            and form.OrderRecipientTarget and form.OrderRecipientTarget.SetText) then return end

        pendingMailboxRecraft = nil
        local data = FC.Network.Snapshot()
        local player, target, recipes = mailboxRecraftSource(data, data.byItem[intent.itemID], intent.crafterKey)
        local eligible
        if player == intent.player and target == intent.target and recipes then
            for _, guid in ipairs(C_TradeSkillUI.GetRecraftItems(intent.recipeID) or {}) do
                if guid == intent.guid then
                    local _, recipeID = mailboxRecraftItem(guid, intent.itemID, recipes)
                    eligible = recipeID == intent.recipeID
                    break
                end
            end
        end
        if not eligible then
            if intent.onChanged then intent.onChanged() end
            return
        end

        -- Initialise the new native draft as personal without changing the saved order type.
        local personal = Enum.CraftingOrderType.Personal
        if order.orderType ~= personal then
            order.orderType = personal
            form:Init(order)
        end
        form:SetRecraftItemGUID(intent.guid)
        form.OrderRecipientTarget:SetText(target)
    end)
end

function Crafting.StageMailboxRecraft(data, itemID, crafterKey, guid, onChanged)
    local items, player, target = Crafting.GetMailboxRecraftTargets(data, itemID, crafterKey)
    for _, item in ipairs(items) do
        if item.guid == guid then
            pendingMailboxRecraft = {player = player, target = target, crafterKey = crafterKey, itemID = itemID,
                guid = guid, recipeID = item.recipeID, onChanged = onChanged}
            if not watchingMailboxRecraft then
                EventRegistry:RegisterCallback("ProfessionsCustomerOrders.RecraftCategorySelected", applyMailboxRecraft, Crafting)
                watchingMailboxRecraft = true
            end
            return target
        end
    end
end

local function validPriority(value)
    return type(value) == "number" and value >= 0 and value <= Crafting.MaxPriority and value % 1 == 0
end

local function characterPriority(rules, actorKey)
    local value = rules and rules[actorKey]
    return validPriority(value) and value or 0
end

function Crafting.GetCharacterPriority(actorKey)
    return characterPriority(priorityRules(accountDB(), priorityScope(requester()), "networkCraftCharacterPriority"), actorKey)
end

local function editor(actorKey)
    local active = requester()
    if usableActor(active) and active.key == actorKey then return priorityScope(active) end
    local data = FC.Network.Snapshot()
    active = active or requester(data)
    local actor = data.byCharacter[actorKey]
    if usableActor(actor) and active and (actorKey == active.key or sameWorld(actor, active)) then
        return priorityScope(active)
    end
end

function Crafting.SetCharacterPriority(actorKey, value)
    if type(actorKey) ~= "string" or not validPriority(value) then return false, "invalid-request" end
    local world = editor(actorKey)
    if not world then return false, "source-unavailable" end
    local rules = priorityRules(accountDB(true), world, "networkCraftCharacterPriority", true)
    if not rules then return false, "saved-unavailable" end
    local override = value > 0 and value or nil
    if rules[actorKey] ~= override then
        rules[actorKey] = override
        changed("priority", actorKey)
    end
    return true
end

local function scopedPriority(scoped, actorKey, profession, recipe, aliases)
    local overrides = scoped and scoped[actorKey]
    if type(overrides) ~= "table" then return end
    local recipes, disciplines = overrides.recipes, overrides.professions
    local exact = recipe and type(recipes) == "table" and recipes[recipe]
    if not validPriority(exact) and type(recipes) == "table" then
        exact = nil
        for id in pairs(aliases or {}) do
            local previous = recipes[exactKey(profession, id)]
            if validPriority(previous) and (not exact or previous > exact) then exact = previous end
        end
    end
    local group = profession and type(disciplines) == "table" and disciplines[profession]
    return validPriority(exact) and exact or nil, validPriority(group) and group or nil
end

-- The first result is the value at this level. The second includes inherited values.
function Crafting.GetPriority(actorKey, professionID, recipeID)
    local db, world = accountDB(), priorityScope(requester())
    local profession = validKey(professionID) and tostring(professionID)
    local aliased = aliasedRecipe(actorKey, professionID, recipeID)
    local recipe = exactKey(profession, aliased and aliased.recipeId or recipeID)
    local scoped = priorityRules(db, world, "networkCraftScopedPriority")
    local exact, group = scopedPriority(scoped, actorKey, profession, recipe, aliased and aliased.recipeAliases)
    local inherited = characterPriority(priorityRules(db, world, "networkCraftCharacterPriority"), actorKey)
    if recipeID ~= nil then return exact, exact or group or inherited end
    return group, group or inherited
end

function Crafting.QueueOnPreferredCrafter(recipe, quantity, options)
    local orders, observed = FC.NetworkOrders, FC.NetworkRecipes
    local inventory, network = FC.NetworkInventory, FC.Network
    if not (recipe and recipe.outputKind == "item" and validKey(recipe.id) and validKey(recipe.outputItemID)
        and type(quantity) == "number" and quantity >= 1 and quantity <= Crafting.MaxQuantity and quantity % 1 == 0
        and orders and orders.RequestCraft and observed and observed.Snapshot and inventory and inventory.GetActor
        and network and network.CanRequestItem) then return end
    local active = requester()
    if not active then return end
    local at = currentTime()
    local casts = options and options.requestedCasts
    local _, localPriority = Crafting.GetPriority(active.key, recipe.professionId, recipe.id)
    local localRecipe = aliasedRecipe(active.key, recipe.professionId, recipe.id)
    local selectedID = stableRecipeID(localRecipe or recipe)
    local bestPriority, candidates = localPriority, {}
    for _, candidate in ipairs(observed.Snapshot().byItem[recipe.outputItemID] or {}) do
        if candidate.characterKey ~= active.key and matchesRecipe(candidate, selectedID)
            and tostring(candidate.professionId) == tostring(recipe.professionId) and candidate.completeness == "complete"
            and not candidate.stale and not candidate.nativePreview
            and (not casts or quantityForCasts(candidate, casts, at)) then
            local _, priority = Crafting.GetPriority(candidate.characterKey, candidate.professionId, candidate.recipeId)
            if priority > localPriority and priority >= bestPriority then
                local actor = inventory.GetActor(candidate.characterKey)
                if canRoute(actor, active) then
                    if priority > bestPriority then candidates, bestPriority = {}, priority end
                    candidates[#candidates + 1] = candidate
                end
            end
        end
    end
    if #candidates == 0 or network.CanRequestItem(recipe.outputItemID, nil, true) ~= true then return end

    local bestRecipe = candidates[1]
    if #candidates > 1 then
        local routes = evaluateCrafters(network.Snapshot(), recipe.outputItemID, candidates, quantity,
            active.key, at, {}, nil, nil, casts)
        Crafting.Rank(routes, active)
        if routes[1] then bestRecipe = routes[1].recipe end
    end

    if casts then
        quantity = quantityForCasts(bestRecipe, casts, at)
        if not quantity then return end
    end
    local order, reason
    if bestRecipe.cooldownLimited and orders.RequestCooldownCraft then
        order, reason = orders.RequestCooldownCraft(recipe.outputItemID, bestRecipe.recipeId, bestRecipe.characterKey, quantity,
            recipe.professionId, options)
    else
        order, reason = orders.RequestCraft(recipe.outputItemID, bestRecipe.recipeId, bestRecipe.characterKey, quantity, options)
    end
    return order, reason, true
end

function Crafting.SetPriority(actorKey, professionID, recipeID, value)
    local profession = validKey(professionID) and tostring(professionID)
    local aliased = profession and aliasedRecipe(actorKey, professionID, recipeID)
    local recipe = recipeID ~= nil and profession and exactKey(profession, aliased and aliased.recipeId or recipeID)
    if type(actorKey) ~= "string" or not profession or (recipeID ~= nil and not recipe)
        or (value ~= nil and not validPriority(value)) then return false, "invalid-request" end
    local world = editor(actorKey)
    if not world then return false, "source-unavailable" end
    local db = accountDB(true)
    if not db then return false, "saved-unavailable" end
    local rules = priorityRules(db, world, "networkCraftScopedPriority", true)
    if not rules then return false, "saved-unavailable" end
    local overrides = rules[actorKey]
    if overrides == nil then
        if value == nil then return true end
        overrides = {recipes = {}, professions = {}}
        rules[actorKey] = overrides
    end
    if type(overrides) ~= "table" then return false, "saved-unavailable" end
    local values = recipe and overrides.recipes or overrides.professions
    if type(values) ~= "table" then return false, "saved-unavailable" end
    local key = recipe or profession
    local updated = values[key] ~= value
    for id in pairs(aliased and aliased.recipeAliases or {}) do
        local previous = exactKey(profession, id)
        if values[previous] ~= nil then values[previous], updated = nil, true end
    end
    if updated then
        values[key] = value
        changed("priority", actorKey, professionID, recipeID)
    end
    return true
end

function Crafting.Professions(data)
    local active = requester(data)
    if not active then return {} end
    if data == professionSnapshot and active.key == professionActor then return professions end
    local entries, seen = {}, {}
    local function add(id, name)
        if validKey(id) and type(name) == "string" and name ~= "" and not seen[id] then
            entries[#entries + 1], seen[id] = {id = id, name = name}, true
        end
    end
    for _, actor in ipairs(data.characters or {}) do
        if canRoute(actor, active) then
            for _, profession in ipairs(actor.professions or {}) do
                if type(profession) == "table" then add(profession.id, profession.name) end
            end
        end
    end
    local rules = recipeListingRules(active)
    if rules and next(rules) then
        for _, item in ipairs(data.items) do
            if #item.recipes > 0 then
                for _, recipe in ipairs(visibleCandidates(data, item, nil, active, rules)) do
                    add(recipe.professionId, recipe.profession)
                end
            end
        end
    end
    table.sort(entries, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.id) < tostring(b.id)
    end)
    professionSnapshot, professionActor, professions = data, active.key, entries
    return entries
end

local function routePriority(route, rules, scoped)
    local recipe = route.recipe
    local exact, group = scopedPriority(scoped, recipe.characterKey, professionKey(recipe), recipeKey(recipe), recipe.recipeAliases)
    return exact or group or characterPriority(rules, recipe.characterKey)
end

local function observedBonus(recipe)
    local profile = recipe.outputProfile
    if type(profile) ~= "table" or profile.observedOperation and profile.baselineOperation ~= true or profile.bonusKnown ~= true
        or type(profile.source) ~= "string" then return end
    if not profile.bonusPossible then return profile.source, false, 0 end
    local chance = profile.chance
    if type(chance) ~= "number" or not (chance > 0 and chance <= 1) then chance = nil end
    return profile.source, true, chance
end

function Crafting.Rank(routes, active)
    if #routes == 0 then return routes end
    local db, world = accountDB(), priorityScope(active)
    local rules = priorityRules(db, world, "networkCraftCharacterPriority")
    local scoped = priorityRules(db, world, "networkCraftScopedPriority")
    if #routes == 1 then
        routes[1].priority = routePriority(routes[1], rules, scoped)
        return routes
    end
    local sortData, groups = {}, {}
    for index, route in ipairs(routes) do
        local key = exactKey(professionKey(route.recipe), stableRecipeID(route.recipe))
        local ineligible = route.status == "unverified" or route.orderable == false
            or route.delivery and not route.delivery.eligible or false
        route.priority = routePriority(route, rules, scoped)
        local groupKey = key and table.concat({tostring(ineligible), route.priority, route.status, key}, "|")
        local group = groupKey and groups[groupKey]
        local source, bonus, chance
        if route.status ~= "unverified" then source, bonus, chance = observedBonus(route.recipe) end
        if not group then
            group = {index = index, source = source, compareChance = chance ~= nil}
            if groupKey then groups[groupKey] = group end
        else
            if group.source ~= source then group.source = nil end
            group.compareChance = group.compareChance and chance ~= nil
        end
        local yield = route.status ~= "unverified" and route.recipe.yield
        local skill = tonumber(route.recipe.skillRank)
        sortData[route] = {index = index, group = group, ineligible = ineligible,
            crafts = wholeAmount(route.crafts) and route.crafts or math.huge,
            yield = wholeAmount(yield) and yield or 0, bonus = bonus, chance = chance,
            skill = skill and skill > 0 and skill < math.huge and skill or 0}
    end
    table.sort(routes, function(first, second)
        local a, b = sortData[first], sortData[second]
        if a.ineligible ~= b.ineligible then return not a.ineligible end
        if first.priority ~= second.priority then return first.priority > second.priority end
        if a.group ~= b.group then return a.group.index < b.group.index end
        if a.crafts ~= b.crafts then return a.crafts < b.crafts end
        if a.yield ~= b.yield then return a.yield > b.yield end
        if a.group.source then
            if a.bonus ~= b.bonus then return a.bonus end
            if a.group.compareChance and a.chance ~= b.chance then return a.chance > b.chance end
        end
        if a.skill ~= b.skill then return a.skill > b.skill end
        return a.index < b.index
    end)
    return routes
end

local function revision(owner, method)
    local get = owner and owner[method]
    return type(get) == "function" and get() or false
end

local function comparisonRevision(settings, includeAge)
    local market = FC.MarketAdapter or FC.AuctionatorAdapter
    local policy = Flux and Flux.RestockPolicy
    return table.concat({settings.provider or "auto", tostring(settings.allowFallback == true),
        tostring(revision(market, "GetRevision")), tostring(revision(FC.Logistics, "GetAuctionDepthRevision")),
        tostring(revision(FC.Essences, "GetRevision")), tostring(revision(FC.Stockpile, "GetRevision")),
        tostring(revision(policy, "GetRevision")), tostring(revision(FluxVendorAuto, "GetMerchantIndexGeneration")),
        tostring(revision(FC.NetworkOrders, "GetRevision")), tostring(revision(FC.Queue, "GetRevision")),
        tostring(routePreferenceRevision),
        includeAge and tostring(math.floor((currentTime() or 0) / 15)) or "",}, "\031")
end

local function comparisonQuote(context, itemID, quantity, link, auctionOnly)
    local key = table.concat({itemID, quantity, link or "", auctionOnly and 1 or 0}, "\031")
    local cache = context.quotes
    local cached = cache.values[key]
    if cached ~= nil then return cached or nil end
    local buy, estimated, marketQuote
    if context.purchasePrices then
        local priceKey = table.concat({itemID, link or ""}, "\031")
        local priceAt = context.purchasePrices[priceKey]
        if priceAt == nil then
            priceAt = FC.Pricing.PrepareAuctionPurchase(itemID, link, context.settings) or false
            context.purchasePrices[priceKey] = priceAt
        end
        if priceAt then buy, estimated, marketQuote = priceAt(quantity) end
    else
        buy, estimated, marketQuote = FC.Pricing.GetAuctionPurchaseEstimate(itemID, quantity, link, context.settings)
    end
    if not auctionOnly and FC.Pricing.GetVendorPrice then
        local vendor = FC.Pricing.GetVendorPrice(itemID, nil, quantity)
        -- This comparison can value the same reagent in separate branches.
        -- Finite offers belong in quantity-tracked procurement plans.
        if vendor and vendor.availableUnits == nil and vendor.unit == "item"
            and type(vendor.bundleSize) == "number" and vendor.bundleSize > 0
            and vendor.bundleSize < math.huge
            and type(vendor.bundlePrice) == "number" and vendor.bundlePrice > 0 and vendor.bundlePrice < math.huge then
            -- Allocate the bundle value to the consumed units. The rest is still stock.
            local total = quantity / vendor.bundleSize * vendor.bundlePrice
            if not buy or total < buy then buy, estimated = total, vendor.estimate ~= false end
        end
    end
    local result = buy and {copper = buy, estimated = estimated, marketQuote = auctionOnly and marketQuote or nil}
    if cache.count >= 512 then cache.values, cache.count = {}, 0 end
    cache.values[key], cache.count = result or false, cache.count + 1
    return result
end

local replacementCost

local function reagentReplacementQuote(context, itemID, quantity)
    if FC.Essences and FC.Essences.IsRelatedItem(itemID) then
        local purchase = FC.Essences.BestPurchase(itemID, quantity, function(id, count)
            if not context.path[id] then return comparisonQuote(context, id, count) end
        end)
        if purchase then return {copper = purchase.materialValue or purchase.copper, estimated = purchase.estimated} end
        return
    end
    return comparisonQuote(context, itemID, quantity)
end

local function manufacturingCost(context, recipe, quantity, depth)
    context.remaining = context.remaining - 1
    if context.remaining < 0 or depth > 12 or recipe.completeness ~= "complete" or recipe.stale
        or type(recipe.reagents) ~= "table" or not wholeAmount(recipe.yield) then return end
    local executions = math.ceil(quantity / recipe.yield)
    local materials = {}
    for _, reagent in ipairs(recipe.reagents) do
        if type(reagent) ~= "table" or not wholeAmount(reagent.itemID) or not wholeAmount(reagent.quantity) then return end
        materials[reagent.itemID] = (materials[reagent.itemID] or 0) + reagent.quantity * executions
    end
    local copper, estimated = 0, false
    local actor = context.data.byCharacter[recipe.characterKey]
    for itemID, needed in pairs(materials) do
        local price = replacementCost(context, itemID, needed, actor, depth)
        if not price then return end
        copper, estimated = copper + price.copper, estimated or price.estimated
    end
    return {copper = copper, estimated = estimated}
end

replacementCost = function(context, itemID, quantity, actor, depth)
    if context.path[itemID] then return end
    local best = reagentReplacementQuote(context, itemID, quantity)
    local item = context.data.byItem[itemID]
    if not item or #item.recipes == 0 then return best end
    context.path[itemID] = true
    local incomplete
    for _, recipe in ipairs(item.recipes) do
        local source = context.data.byCharacter[recipe.characterKey]
        if canRoute(source, actor) and (source.key == actor.key or FC.Network.CanRequestItem(itemID, nil, true) ~= false) then
            local cost = manufacturingCost(context, recipe, quantity, depth + 1)
            if not cost then incomplete = true; break end
            if not best or cost.copper < best.copper then best = cost end
        end
    end
    context.path[itemID] = nil
    if not incomplete then return best end
end

local function pricingCache(data)
    local active = requester(data)
    if not active then return end
    local db = accountDB()
    local settings = db and type(db.preferences) == "table" and db.preferences or {}
    local epoch = comparisonRevision(settings, true)
    local cache = comparisonCache
    if not cache or cache.data ~= data or cache.actor ~= active.key or cache.epoch ~= epoch or cache.count >= 256 then
        cache = {data = data, actor = active.key, epoch = epoch, results = {}, count = 0,
            quotes = {values = {}, count = 0}}
        comparisonCache = cache
    end
    return cache, settings
end

local function newPricingContext(data, itemID, fresh, cache, settings)
    return {data = data, settings = settings, quotes = fresh and {values = {}, count = 0} or cache.quotes,
        path = {[itemID] = true}, remaining = 96}
end

local function pricingContext(data, itemID, fresh)
    local cache, settings = pricingCache(data)
    if cache then return newPricingContext(data, itemID, fresh, cache, settings) end
end

function Crafting.GetOrderPricingRevision()
    local db = accountDB()
    return comparisonRevision(db and type(db.preferences) == "table" and db.preferences or {})
end

local estimateForRecipe

function Crafting.PreviewPurchaseSplit(data, item, recipe, quantity, checkpoint, allCraftRoute)
    local pricing = FC.Pricing
    if not (pricing and pricing.PrepareAuctionPurchase and FC.Network.CanAuctionItem(item.itemID, recipe.outputLink) == true
        and wholeAmount(quantity) and quantity <= Crafting.MaxQuantity and wholeAmount(recipe.yield)) then return end
    local context = pricingContext(data, item.itemID, true)
    if not context then return end
    local priceAt = pricing.PrepareAuctionPurchase(item.itemID, recipe.outputLink, context.settings, true)
    if not priceAt then return end
    context.purchasePrices = {}
    local options = checkpoint and {checkpoint = checkpoint} or nil
    local allCraft = estimateForRecipe(context, item, recipe, quantity, allCraftRoute, options)
    if not allCraft or allCraft.copper == 0 then return end
    local bestCost, split = allCraft.copper, nil
    local costs = {[math.ceil(quantity / recipe.yield)] = allCraft, [0] = {copper = 0}}
    for buy = 1, quantity do
        if checkpoint then checkpoint() end
        local purchase, estimate = priceAt(buy)
        if purchase and purchase < bestCost then
            local make = quantity - buy
            local casts = math.ceil(make / recipe.yield)
            if costs[casts] == nil then
                context.remaining = 96
                costs[casts] = estimateForRecipe(context, item, recipe, make, nil, options) or false
            end
            local cost = costs[casts]
            local total = cost and cost.copper + purchase
            if total and total < bestCost then
                bestCost = total
                split = {buy = buy, make = make, copper = purchase, total = total,
                    estimated = estimate or cost.estimated or allCraft.estimated}
            end
        end
    end
    return split
end

function Crafting.RequestOutput(itemID, route, quantity, options)
    local orders = FC.NetworkOrders
    local mailboxRequest = options and options.mailboxRequest == true
    if mailboxRequest and not orders.SupportsMailboxCraftRequests then return nil, "source-queue-unavailable" end
    local recipe = route.recipe
    local casts = options and options.requestedCasts
    local split = not casts and not mailboxRequest and route.purchaseSplit
    if casts then
        quantity = quantityForCasts(recipe, casts, currentTime())
        if not quantity then return nil, "source-recipe-unavailable" end
    end
    local auctionJob, why, added
    if split then
        local key = table.concat({itemID, route.actor.key, tostring(recipe.professionId),
            type(recipe.recipeId), tostring(recipe.recipeId), quantity}, "\031")
        auctionJob, why, added = FC.Logistics.QueueFinishedPurchase(itemID, split.buy, recipe.outputLink, split.copper, key)
        if not auctionJob then return nil, why end
        if split.make == 0 then return auctionJob end
        quantity = split.make
    end
    local order
    if orders.RequestCooldownCraft then
        order, why = orders.RequestCooldownCraft(itemID, recipe.recipeId, route.actor.key, quantity,
            recipe.professionId, options)
    else
        order, why = orders.RequestCraft(itemID, recipe.recipeId, route.actor.key, quantity, options)
    end
    if not order and added then FC.Queue.Cancel(auctionJob.id) end
    return order, why
end

local function addMaterialAmount(materials, itemID, quantity)
    if wholeAmount(itemID) and wholeAmount(quantity) then
        materials[itemID] = (materials[itemID] or 0) + quantity
    end
end

local function routedManufacturingCost(context, route)
    if route.materialSupplyBounded then return end
    local materials, purchases = {}, {}
    local function collect(work)
        if work.kind == "craft" then
            for _, input in ipairs(work.dependencies or {}) do collect(input) end
        elseif work.kind == "owned" or work.kind == "item" then
            addMaterialAmount(materials, work.itemID, work.quantity)
        end
        -- Shared output is already represented by the producing cast's inputs.
    end
    for _, line in ipairs(route.reagents) do
        for _, source in ipairs(line.sources or {}) do addMaterialAmount(materials, line.itemID, source.quantity) end
        local conversion = line.stockConversion
        for _, source in ipairs(conversion and conversion.sources or {}) do
            addMaterialAmount(materials, conversion.input, source.quantity)
        end
        local requirement = route.materialSupply[line.itemID]
        for _, work in ipairs(requirement and requirement.routes or {}) do collect(work) end
    end
    for _, line in ipairs(route.purchases) do
        addMaterialAmount(materials, line.itemID, line.quantity)
        purchases[line.itemID] = line
    end
    local copper, estimated = 0, false
    for itemID, quantity in pairs(materials) do
        local planned = purchases[itemID]
        local offer = planned and planned.quantity == quantity and planned.purchase
        local price = offer and (offer.confidence == "observed" or offer.source == "vendor") and offer
            or reagentReplacementQuote(context, itemID, quantity)
        if not price then return end
        copper = copper + (price.materialValue or price.copper)
        estimated = estimated or price.estimated or price.confidence == "estimate"
    end
    return {copper = copper, estimated = estimated}
end

estimateForRecipe = function(context, item, recipe, quantity, route, options)
    if not route and recipe.completeness == "complete" and not recipe.stale and type(recipe.reagents) == "table" then
        for _, reagent in ipairs(recipe.reagents) do
            local ingredient = type(reagent) == "table" and context.data.byItem[reagent.itemID]
            if ingredient and #ingredient.recipes > 0 then
                route = Crafting.Preview(context.data, item, quantity, recipe.characterKey, recipe.recipeId, options)
                break
            end
        end
    end
    if route and route.recipe == recipe and route.materialSupply then
        return routedManufacturingCost(context, route)
    end
    return manufacturingCost(context, recipe, quantity, 1)
end

local function ownedStockRows(owned)
    local rows = {}
    for itemID, quantity in pairs(owned) do rows[#rows + 1] = {itemID = itemID, quantity = quantity} end
    table.sort(rows, function(a, b) return a.itemID < b.itemID end)
    return next(rows) and rows or nil
end

local function auctionPurchaseLimit(itemID, quantity, estimate)
    local logistics, planner = FC.Logistics, FC.Planner
    local book = estimate.confidence == "observed" and logistics and logistics.GetObservedAuctionBook
        and logistics.GetObservedAuctionBook(itemID)
    if book and planner and planner.DirectCost then
        local total, units, evidence = planner.DirectCost({}, itemID, quantity, {[itemID] = book})
        if total == estimate.copper and units == quantity and evidence and evidence.complete
            and wholeAmount(evidence.maxUnitPrice) then return evidence.maxUnitPrice end
    end
    return math.ceil(estimate.copper / (estimate.quantity or quantity))
end

local function procurementRequirements(shortages)
    local network, pricing = FC.Network, FC.Pricing
    local requirements, complete = {}, true
    for itemID, quantity in pairs(shortages) do
        local before = #requirements
        if not network.CanRequestItem or network.CanRequestItem(itemID, nil, true) ~= false then
            local estimate = network.PurchaseEstimate and network.PurchaseEstimate(itemID, quantity)
            local auctionable = not network.CanAuctionItem or network.CanAuctionItem(itemID) ~= false
            local vendor = (not auctionable or estimate and estimate.source == "vendor") and pricing and pricing.GetVendorPrice
                and pricing.GetVendorPrice(itemID, nil, quantity)
            if vendor and vendor.unit == "item" and wholeAmount(vendor.bundleSize) and wholeAmount(vendor.bundlePrice) then
                local unit = vendor.bundlePrice / vendor.bundleSize
                -- Merchant slots and discounts belong to the buyer. Store only price terms.
                local offer = {kind = "vendor", source = "vendor", itemID = itemID, unit = "item",
                    bundleSize = vendor.bundleSize, bundlePrice = vendor.bundlePrice, unitPrice = unit,
                    exactQuantity = vendor.exactQuantity == true or nil, estimate = true}
                requirements[#requirements + 1] = {itemID = itemID, quantity = quantity, kind = "vendor",
                    source = "vendor", offer = offer, estimate = true, unitPrice = unit,
                    maxUnitPrice = math.ceil(unit), maxTotalPrice = pricing.VendorCost(offer, pricing.VendorOrderQuantity(offer, quantity))}
            elseif auctionable then
                local auction = estimate and estimate.source == "auction" and estimate or nil
                local unit = auction and auction.copper / (auction.quantity or quantity)
                requirements[#requirements + 1] = {itemID = itemID, quantity = quantity, kind = "auction",
                    source = "auction", estimate = true, unitPrice = unit,
                    maxUnitPrice = auction and auctionPurchaseLimit(itemID, quantity, auction), maxTotalPrice = auction and auction.copper}
            end
        end
        complete = complete and #requirements > before
    end
    table.sort(requirements, function(a, b) return a.itemID < b.itemID end)
    return next(requirements) and requirements or nil, complete
end

local function addMakeChoice(choices, itemID, recipeID)
    local key = tostring(itemID)
    local choice = choices[key]
    if not choice then
        choices[key] = {source = "make", recipeId = recipeID, useOwned = true}
    elseif choice.recipeId ~= recipeID then
        -- The same item can require two learned recipes in a single queue.
        choice.recipeId = nil
    end
end

local function routedDependencies(routes, recipient, bounded, validation)
    local dependencies, choices, shortages, owned = {}, {}, {}, {}
    local shared
    for _, work in ipairs(routes) do
        if work.kind == "craft" then
            local inputs, inputsChoices, inputsShortages, inputsOwned, sharedInputs =
                routedDependencies(work.dependencies or {}, work.sourceKey, bounded, validation)
            for _, shortage in ipairs(work.purchaseRemainder or {}) do
                if shortage.requesterKey == work.sourceKey then
                    addMaterialAmount(inputsShortages, shortage.itemID, shortage.quantity)
                end
            end
            if work.sourceKey == recipient then
                -- A local intermediate is executed by the recipient's regular queue.
                for _, input in ipairs(inputs) do dependencies[#dependencies + 1] = input end
                for itemID, quantity in pairs(inputsShortages) do addMaterialAmount(shortages, itemID, quantity) end
                for itemID, quantity in pairs(inputsOwned) do addMaterialAmount(owned, itemID, quantity) end
                if #inputs > 0 or next(inputsOwned) or inputsChoices or work.required or sharedInputs
                    or not bounded and next(inputsShortages) then
                    for itemID, choice in pairs(inputsChoices or {}) do addMakeChoice(choices, itemID, choice.recipeId) end
                    addMakeChoice(choices, work.itemID, work.recipeId)
                end
                shared = shared or sharedInputs
            else
                work.dependencies, work.sourceChoices = inputs, inputsChoices
                work.ownedStock = ownedStockRows(inputsOwned)
                if not bounded then
                    local purchases, complete = procurementRequirements(inputsShortages)
                    work.purchases = purchases
                    if validation and not complete then validation.unavailable = true end
                end
                dependencies[#dependencies + 1] = work
            end
        elseif work.kind == "item" then
            dependencies[#dependencies + 1] = work
        elseif work.kind == "craft-output" then
            -- The producer's single delivery covers this allocation.
            shared = shared or work.requesterKey == recipient
        elseif work.kind == "owned" and work.sourceKey == recipient and work.sourceLocation == "bags" then
            addMaterialAmount(owned, work.itemID, work.quantity)
        end
    end
    return dependencies, next(choices) and choices or nil, shortages, owned, shared
end

function Crafting.PlanRequestSupply(itemID, recipeID, crafterKey, quantity, casts, requireProcurement)
    local network, orders = FC.Network, FC.NetworkOrders
    if not (network and network.Snapshot and network.ResolveCraftSupply and orders and orders.GetSupplyReservations
        and validKey(recipeID) and wholeAmount(itemID) and wholeAmount(quantity) and quantity <= Crafting.MaxQuantity) then return end
    local data = network.Snapshot()
    local active = data and data.activeCharacter
    local crafter = data and data.byCharacter and data.byCharacter[crafterKey]
    if not (usableActor(active) and active.scopeVerified == true and canRoute(crafter, active)) then return end
    local item = data.byItem[itemID]
    for _, recipe in ipairs(item and item.recipes or {}) do
        if recipe.characterKey == crafterKey and matchesRecipe(recipe, recipeID) and recipe.completeness == "complete"
            and not recipe.stale and not recipe.nativePreview then
            local coverage = data.coverage[crafterKey]
            local bags = coverage and coverage.bags
            if type(recipe.reagents) ~= "table" or #recipe.reagents > 0 and bags ~= "live" and bags ~= "cached" then return end
            local at = currentTime()
            local needed = quantity
            if casts then
                needed = quantityForCasts(recipe, casts, at)
                if not needed then return end
            end
            local plan = network.ResolveCraftSupply(data, itemID, recipe, needed, at, orders.GetSupplyReservations())
            if not plan or requireProcurement and plan.bounded then return end
            local tooltip = FC.NetworkCraftTooltip
            local tree = casts and tooltip and tooltip.RequestSupplyGraph(data, recipe, itemID, needed, plan)
            local validation = requireProcurement and {}
            local routes, choices, shortages, owned = routedDependencies(plan.routes, crafterKey, plan.bounded, validation)
            if not plan.bounded then
                for _, requirement in pairs(plan.requirements or {}) do
                    addMaterialAmount(shortages, requirement.itemID, requirement.remaining)
                end
            end
            local purchases, complete
            if not plan.bounded then purchases, complete = procurementRequirements(shortages) end
            if validation and (validation.unavailable or not complete) then return end
            return routes, nil, choices, purchases, ownedStockRows(owned), tree
        end
    end
end

-- Use full replacement cost, including materials already owned. The separate
-- shopping preview continues to report only the additional cash needed.
function Crafting.ComparePurchase(data, item, quantity, crafterKey, professionID, fresh)
    local pricing = FC.Pricing
    if not (data and item and wholeAmount(quantity) and quantity <= Crafting.MaxQuantity and pricing
        and pricing.GetAuctionPurchaseEstimate and pricing.CompareCraftPurchase) then return end
    local itemID = item.itemID
    local cache, settings = pricingCache(data)
    if not cache then return end
    local key = table.concat({item.itemID, quantity, crafterKey or "", professionID or ""}, "\031")
    local cached = cache.results[key]
    if not fresh and cached ~= nil then return cached or nil end
    local context = newPricingContext(data, itemID, fresh, cache, settings)
    if FC.Network.CanRequestItem(item.itemID, nil, true) == false then return end
    local candidates = Crafting.Candidates(data, item, crafterKey)
    local comparison
    for _, recipe in ipairs(candidates) do
        if not professionID or professionID == recipe.professionId then
            local buy = comparisonQuote(context, item.itemID, quantity, recipe.outputLink, true)
            local make = buy and estimateForRecipe(context, item, recipe, quantity)
            local value = make and pricing.CompareCraftPurchase(make.copper, buy.copper, quantity, make.estimated or buy.estimated)
            if not value then comparison = nil; break end
            if not comparison or value.buy - value.make > comparison.buy - comparison.make then
                value.recipe, value.marketQuote = recipe, buy.marketQuote
                comparison = value
            end
        end
    end
    if cached == nil then cache.count = cache.count + 1 end
    cache.results[key] = comparison or false
    return comparison
end

function Crafting.Project(data, item, route, comparison)
    local pricing, recipe = FC.Pricing, route and route.recipe
    local output = route and route.outputMin
    if not (data and item and recipe and wholeAmount(output) and pricing and pricing.Project
        and pricing.GetAuctionPurchaseEstimate) then return end
    local cost, saleQuote
    local matching = comparison and comparison.recipe == recipe
        and math.ceil(comparison.quantity / recipe.yield) == route.crafts
    if matching then saleQuote = comparison.marketQuote end
    if matching and not route.materialSupply then
        cost = comparison.make
    else
        local context = pricingContext(data, item.itemID)
        if not context then return end
        local materials = estimateForRecipe(context, item, recipe, output, route)
        cost = materials and materials.copper
    end
    local market = FC.MarketAdapter or FC.AuctionatorAdapter
    if not saleQuote and cost and FC.Network.CanRequestItem(item.itemID, nil, true) ~= false
        and market and market.GetQuote then
        local db = accountDB()
        local settings = db and type(db.preferences) == "table" and db.preferences or {}
        saleQuote = market.GetQuote(item.itemID, recipe.outputLink, settings.provider, settings.allowFallback)
    end
    return pricing.Project({rootItemID = item.itemID, summary = {output = output, executions = route.crafts,
        fullValue = cost, valueKnown = cost ~= nil}},
        {saleQuote = saleQuote, outputLink = recipe.outputLink, outputProfile = recipe.outputProfile})
end

local function inputName(data, itemID)
    local input = data.byItem[itemID]
    return input and input.name or FC.L.item:format(itemID)
end

function Crafting.HasVariableYield(route)
    local output = FC.CraftOutput
    if not route or not output or not output.HasVariableYield then return false end
    if output.HasVariableYield(route.recipe) then return true end
    for _, subcraft in ipairs(route.subcrafts or {}) do
        if subcraft.variableYield then return true end
    end
    return false
end

local function expandMaterials(data, item, route, now, reserved, options)
    if not (route.actor and route.reagents and route.missing > 0) then return end
    local hasSubcraft
    for _, line in ipairs(route.reagents) do
        local ingredient = line.missing > 0 and data.byItem[line.itemID]
        if ingredient and #ingredient.recipes > 0 then
            hasSubcraft = true
            break
        end
    end
    if not hasSubcraft then return end

    local network = FC.Network
    local initial, requirements = {}, {}
    for key, count in pairs(reserved or {}) do initial[key] = count end
    for _, line in ipairs(route.reagents) do
        for _, source in ipairs(line.sources) do
            local key = network.SupplyStockKey(source.characterKey, source.location, line.itemID)
            network.AddSupplyReservation(initial, key, source.quantity, source.requestedIdentity)
        end
        local conversion = line.stockConversion
        for _, source in ipairs(conversion and conversion.sources or {}) do
            local key = network.SupplyStockKey(source.characterKey, source.location, conversion.input)
            network.AddSupplyReservation(initial, key, source.quantity, source.requestedIdentity)
        end
        if line.missing > 0 then
            requirements[#requirements + 1] = {id = line.itemID, itemID = line.itemID, quantity = line.missing}
        end
    end
    local plan = network.ResolveSupply(data, route.actor.key, requirements, now, initial, item.itemID, options)
    local purchases, subcrafts = {}, {}
    local function addPurchase(itemID, quantity, actorKey)
        local coverage = data.coverage[actorKey]
        local group = purchases[itemID]
        if not group then
            group = {itemID = itemID, name = inputName(data, itemID), quantity = 0}
            purchases[itemID] = group
        end
        group.quantity = group.quantity + quantity
        group.unverified = group.unverified or not coverage or (coverage.bags ~= "live" and coverage.bags ~= "cached")
    end
    local function addSubcraft(work)
        if work.kind ~= "craft" then return end
        local variableYield, output = false, FC.CraftOutput
        local item = data.byItem[work.itemID]
        for _, observed in ipairs(item and item.recipes or {}) do
            if matchesRecipe(observed, work.recipeId) and observed.characterKey == work.sourceKey then
                variableYield = output and output.HasVariableYield and output.HasVariableYield(observed) or false
                break
            end
        end
        subcrafts[#subcrafts + 1] = {itemID = work.itemID, name = inputName(data, work.itemID),
            actor = data.byCharacter[work.sourceKey], quantity = work.quantity, crafts = work.crafts,
            variableYield = variableYield or nil}
        for _, shorter in ipairs(work.purchaseRemainder) do
            addPurchase(shorter.itemID, shorter.quantity, shorter.requesterKey)
        end
        for _, dependency in ipairs(work.dependencies) do addSubcraft(dependency) end
    end
    for _, work in ipairs(plan.routes) do addSubcraft(work) end
    if #subcrafts == 0 then return end
    local purchaseList, copper, confidence = {}, 0, plan.bounded and "unknown" or "observed"
    for _, line in ipairs(route.reagents) do
        local result = plan.requirements[line.itemID]
        if result then
            line.craftQuantity = result.covered
            line.uncovered = result.remaining
            if result.covered > 0 then line.purchase = nil end
            if result.remaining > 0 then addPurchase(line.itemID, result.remaining, route.actor.key) end
        end
    end
    for _, group in pairs(purchases) do
        if options.checkpoint then options.checkpoint() end
        group.purchase = not group.unverified and network.PurchaseEstimate(group.itemID, group.quantity, true) or nil
        if group.purchase then
            copper = copper + group.purchase.copper
            if confidence == "observed" then confidence = group.purchase.confidence end
        else confidence = "unknown" end
        purchaseList[#purchaseList + 1] = group
    end
    table.sort(purchaseList, function(a, b) return a.itemID < b.itemID end)
    route.materialSupply = plan.requirements
    route.materialSupplyBounded = plan.bounded or nil
    route.subcrafts, route.purchases = subcrafts, purchaseList
    route.purchaseCopper = confidence ~= "unknown" and copper or nil
    route.priceConfidence = confidence
end

function Crafting.Preview(data, item, quantity, crafterKey, recipeId, options)
    if type(quantity) ~= "number" or quantity < 1 or quantity > Crafting.MaxQuantity or quantity % 1 ~= 0 then
        return nil, {}
    end
    local candidates = Crafting.Candidates(data, item, crafterKey)
    if recipeId ~= nil then
        local matching = {}
        for _, recipe in ipairs(candidates) do
            if matchesRecipe(recipe, recipeId) then matching[#matching + 1] = recipe end
        end
        candidates = matching
    end
    if #candidates == 0 then return nil, {} end
    local active = requester(data)
    local casts = options and options.requestedCasts
    local priceOrder = not casts and options and options.orderPricing and FC.Logistics and FC.Logistics.QueueFinishedPurchase
    local pricingRevision = priceOrder and Crafting.GetOrderPricingRevision()
    local orders = FC.NetworkOrders
    local reserved = orders and orders.GetSupplyReservations and orders.GetSupplyReservations()
    local now = currentTime()
    local search = {checkpoint = options and options.checkpoint, carriedHolds = {}}
    local routes = evaluateCrafters(data, item.itemID, candidates, quantity, active.key, now, reserved, true, search, casts)
    for _, route in ipairs(routes) do
        route.orderable = not route.delivery or route.delivery.eligible == true
        for _, line in ipairs(route.reagents or {}) do
            line.name = inputName(data, line.itemID)
        end
    end
    Crafting.Rank(routes, active)
    local selected, selectedIndex = options and options.selected, 1
    if selected then
        for index, route in ipairs(routes) do
            local recipe = route.recipe
            if recipe.characterKey == selected.characterKey and recipe.professionId == selected.professionId
                and matchesRecipe(recipe, selected.recipeId) then
                selectedIndex = index
                break
            end
        end
    end
    local route = routes[selectedIndex]
    if route then
        expandMaterials(data, item, route, now, reserved, search)
        if pricingRevision and route.orderable then
            route.orderPricingRevision = pricingRevision
            route.orderPricingSnapshot = route.materialSupply and data or nil
            route.purchaseSplit = Crafting.PreviewPurchaseSplit(data, item, route.recipe, quantity, search.checkpoint, route)
        end
    end
    return route, routes, selectedIndex
end

return Crafting
