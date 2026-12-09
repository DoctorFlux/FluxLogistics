local _, FC = ...
local L = FC.L
local RecipeList = {}
FC.RecipeList = RecipeList

local emptyMetadata = {}

local function showFavoriteTooltip(button)
    if not GameTooltip then return end
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(button.favorite and L.unfavorite or L.favorite)
    GameTooltip:Show()
end

function RecipeList.CreateFavoriteButton(row, toggle)
    local button = CreateFrame("Button", nil, row)
    button:SetSize(15, 15)
    button:RegisterForClicks("LeftButtonUp")
    button.star = button:CreateTexture(nil, "ARTWORK")
    button.star:SetAllPoints()
    button.star:SetTexture("Interface\\Common\\FavoritesIcon")
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    button:SetScript("OnClick", function(self)
        toggle()
        if self:IsVisible() and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
            showFavoriteTooltip(self)
        end
    end)
    local function hideTooltip(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end
    button:SetScript("OnEnter", showFavoriteTooltip)
    button:SetScript("OnLeave", hideTooltip)
    button:SetScript("OnHide", hideTooltip)
    return button
end

function RecipeList.PaintFavorite(button, favorited)
    if button.favorite == favorited then return end
    button.favorite = favorited
    if favorited then button.star:SetVertexColor(1, 1, 1, 1)
    else button.star:SetVertexColor(0.65, 0.65, 0.65, 0.65) end
end

local equipmentOrder = {
    INVTYPE_HEAD = 10, INVTYPE_NECK = 20, INVTYPE_SHOULDER = 30, INVTYPE_CLOAK = 40,
    INVTYPE_CHEST = 50, INVTYPE_BODY = 60, INVTYPE_WRIST = 70, INVTYPE_HAND = 80,
    INVTYPE_WAIST = 90, INVTYPE_LEGS = 100, INVTYPE_FEET = 110, INVTYPE_FINGER = 120,
    INVTYPE_TRINKET = 130, INVTYPE_WEAPON = 140, INVTYPE_SHIELD = 150, INVTYPE_RANGED = 160,
}
local normalizedSlots = {
    INVTYPE_ROBE = "INVTYPE_CHEST", INVTYPE_SHIRT = "INVTYPE_BODY", INVTYPE_2HWEAPON = "INVTYPE_WEAPON",
    INVTYPE_WEAPONMAINHAND = "INVTYPE_WEAPON", INVTYPE_WEAPONOFFHAND = "INVTYPE_WEAPON",
    INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED", INVTYPE_THROWN = "INVTYPE_RANGED",
}
local slotAliases = {INVTYPE_ROBE = "INVTYPE_CHEST", INVTYPE_SHIRT = "INVTYPE_BODY",
    INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED", INVTYPE_THROWN = "INVTYPE_RANGED"}
local extraSlotOrder = {INVTYPE_WEAPONMAINHAND = 141, INVTYPE_WEAPONOFFHAND = 142,
    INVTYPE_2HWEAPON = 143, INVTYPE_HOLDABLE = 155, INVTYPE_TABARD = 165,
    INVTYPE_RELIC = 166, INVTYPE_BAG = 170, INVTYPE_QUIVER = 171}
local ordinaryBagOrder, specialtyBagOrder = 170, 171
local tailoringOrder = {[ordinaryBagOrder] = 6, [specialtyBagOrder] = 7, [equipmentOrder.INVTYPE_CLOAK] = 8}
local locale = GetLocale and GetLocale() or "enUS"
local english = locale == "enUS" or locale == "enGB"
local outputCategories = {}

local function equipmentCategory(slot)
    slot = normalizedSlots[slot] or slot
    local order = equipmentOrder[slot]
    local names = L.classicEquipmentGroups
    local label = order and (_G[slot] or names and names[slot])
    if slot == "INVTYPE_BODY" then label = label or _G.INVTYPE_SHIRT or names and names.INVTYPE_SHIRT end
    return label, order
end

local function equipmentSlotInfo(slot)
    if type(slot) ~= "string" then return end
    slot = slotAliases[slot] or slot
    local order = equipmentOrder[slot] or extraSlotOrder[slot]
    if not order then return end
    local label = _G[slot] or L.classicEquipmentGroups[slot] or L.classicEquipmentSlotNames[slot]
    if type(label) == "string" and label ~= "" then return slot, label, order end
end

function RecipeList.EquipmentSlotName(slot)
    local _, name = equipmentSlotInfo(slot)
    return name
end

local function enchantCategory(slots)
    local group, order
    for slot, supported in pairs(slots or {}) do
        if supported then
            local label, rank = equipmentCategory(slot)
            if label and (not order or rank < order) then group, order = label, rank end
        end
    end
    return group, order
end

local function outputCategory(itemID)
    local cached = outputCategories[itemID]
    if cached then return cached end
    local lookup = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if type(lookup) ~= "function" then return end
    local id, itemClass, subclass, location, _, classID, subclassID = lookup(itemID)
    if issecretvalue and (issecretvalue(id) or issecretvalue(itemClass) or issecretvalue(subclass)
        or issecretvalue(location) or issecretvalue(classID) or issecretvalue(subclassID)) then return end
    if id ~= itemID or type(classID) ~= "number" then return nil, true end
    local classes = Enum and Enum.ItemClass or {}
    local info = {location = location}
    local group, order = equipmentCategory(location)
    local armor = classID == (classes.Armor or 4)
    local awaiting = type(location) ~= "string" and (armor or classID == (classes.Weapon or 2))
    local armorSubclasses = Enum and Enum.ItemArmorSubclass
    if armor and subclassID == (armorSubclasses and armorSubclasses.Cloth or 1) then
        if type(subclass) == "string" and subclass ~= "" then info.clothLabel = subclass
        else awaiting = true end
    end
    if classID == (classes.Container or 1) then
        local containers = Enum and Enum.ItemContainerSubclass
        local ordinary = containers and containers.Bag or 0
        group, order = INVTYPE_BAG or L.classicRecipeBags, ordinaryBagOrder
        if not location or location == "" then info.location = "INVTYPE_BAG" end
        if type(subclassID) ~= "number" or subclassID < 0 or subclassID >= math.huge or subclassID % 1 ~= 0 then
            info.group, info.order = group, order
            return info, true
        end
        if subclassID ~= ordinary then group, order = L.classicRecipeSpecialtyBags, specialtyBagOrder end
    elseif classID == (classes.Tradegoods or 7) or classID == (classes.Reagent or 5) then
        group, order = SPELL_REAGENTS or L.classicLinkedReagents, 5
    elseif classID == (classes.Consumable or 0) then
        awaiting = type(subclassID) ~= "number"
        group, order = subclass or itemClass, 180
        local labels = L.classicConsumableGroups
        local legacy = FC.CraftOutputLegacy
        local subtype = labels[subclassID] and subclassID
            or legacy and legacy.ConsumableSubclass(itemID, classID, subclassID)
        if subtype then
            local label = (english and labels[subtype]) or (subtype == subclassID and subclass)
            if type(label) ~= "string" or label == "" or label == itemClass then
                local getSubclass = C_Item and C_Item.GetItemSubClassInfo or GetItemSubClassInfo
                label = getSubclass and getSubclass(classID, subtype)
            end
            if type(label) == "string" and label ~= "" and label ~= itemClass then
                info.itemClass, info.consumableGroup, info.consumableOrder = itemClass, label, subtype
                if subclassID == 0 then group = itemClass or group end
            end
        end
    elseif not group and itemClass then
        group, order = itemClass, 190
    end
    if type(group) == "string" and group ~= "" then
        info.group, info.order = group, order
        if not awaiting then outputCategories[itemID] = info end
    end
    return info, awaiting
end

local function recipeOutputCategory(recipe, pending)
    local id = recipe.outputItemID
    if not id then return end
    local output, awaiting = outputCategory(id)
    if awaiting and pending and recipe.legacy then pending[id] = true end
    return output
end

local function indexEquipmentSlot(options, slot)
    local key, name, order = equipmentSlotInfo(slot)
    if key and not options[key] then options[key] = {key = key, name = name, order = order} end
    return key
end

local function recipeInEquipmentSlot(options, recipe, chosen, pending)
    if recipe.outputKind == "enchant" and type(recipe.enchantSlots) == "table" then
        local matches
        for slot, supported in pairs(recipe.enchantSlots) do
            local key = supported and indexEquipmentSlot(options, slot)
            if key and key == chosen then matches = true end
        end
        return matches
    end
    local output = recipe.outputKind == "item" and recipeOutputCategory(recipe, pending)
    local key = output and indexEquipmentSlot(options, output.location)
    return key and key == chosen
end

local function nativeCategory(recipe, pending)
    local group, subgroup = recipe.classicGroup, recipe.classicSubgroup
    local missing = type(group) ~= "string" or group == ""
    if type(subgroup) ~= "string" or subgroup == "" then subgroup = nil end
    local generic = not subgroup and (group == (_G.MISCELLANEOUS or "Miscellaneous")
        or _G.AUCTION_CATEGORY_MISCELLANEOUS and group == _G.AUCTION_CATEGORY_MISCELLANEOUS)
    local output = not subgroup and recipe.legacy and recipeOutputCategory(recipe, pending)
    local profession = tonumber(recipe.professionSkillLineID) or tonumber(recipe.professionId)
    local tailoring = profession == 197 or profession == 3908
    if missing or generic then
        local fallback, order
        if output then fallback, order = output.group, output.order
        elseif recipe.legacy and recipe.enchantSlots then fallback, order = enchantCategory(recipe.enchantSlots) end
        if fallback then
            local label = fallback
            if tailoring then
                if english then
                    if order == ordinaryBagOrder then label = L.classicRecipeBags
                    elseif order == equipmentOrder.INVTYPE_CLOAK then label = L.classicEquipmentGroups.INVTYPE_CLOAK
                    elseif order == equipmentOrder.INVTYPE_HEAD then label = L.classicTailoringHoods
                    elseif order == equipmentOrder.INVTYPE_CHEST then label = L.classicEquipmentGroups.INVTYPE_CHEST
                    elseif order == equipmentOrder.INVTYPE_BODY then label = L.classicEquipmentGroups.INVTYPE_SHIRT end
                end
                order = tailoringOrder[order] or order
            end
            if output and output.consumableGroup and fallback == output.itemClass then
                return fallback, output.consumableGroup, order, label, output.consumableOrder, output.consumableGroup
            end
            return fallback, nil, order, label
        end
        if missing then return end
    end
    if tailoring and output and output.clothLabel == group then
        local slot, order = equipmentCategory(output.location)
        if slot then
            local label = english and order == equipmentOrder.INVTYPE_HEAD and L.classicTailoringHoods or slot
            return group, slot, recipe.classicGroupOrder, nil, order, label
        end
    end
    if output and output.consumableGroup and (group == output.itemClass
        or group == AUCTION_CATEGORY_CONSUMABLE or group == AUCTION_CATEGORY_CONSUMABLES
        or english and (group == "Consumable" or group == "Consumables")) then
        local label = output.consumableGroup
        return group, label, recipe.classicGroupOrder, nil, output.consumableOrder, label
    end
    return group, subgroup, recipe.classicGroupOrder, nil, recipe.classicSubgroupOrder
end

local function categoryKey(group, subgroup)
    -- Prefix the group length so different localized paths never share a key.
    return #group .. ":" .. group .. (subgroup or "")
end

function RecipeList.CategoryKeys(recipe)
    local group, subgroup = nativeCategory(recipe)
    if group then return categoryKey(group), subgroup and categoryKey(group, subgroup) end
end

local function addCategory(nodes, group, subgroup, order, derivedLabel)
    local key = categoryKey(group, subgroup)
    local node = nodes[key]
    if not node then
        node = {key = key, name = derivedLabel or subgroup or group, native = not derivedLabel,
            depth = subgroup and 1 or 0, group = group, subgroup = subgroup}
        nodes[key] = node
    elseif not derivedLabel and not node.native then
        node.name, node.order, node.native = subgroup or group, nil, true
    end
    if node.native == (not derivedLabel) and type(order) == "number"
        and order > 0 and order < (node.order or math.huge) then node.order = order end
    return node
end

local function indexRecipeCategory(nodes, recipe, pending)
    local group, subgroup, order, displayName, subgroupOrder, derivedSubgroup = nativeCategory(recipe, pending)
    if not group then return end
    local parent = addCategory(nodes, group, nil, order, displayName)
    if not subgroup then return parent, nil, displayName end
    parent.children = parent.children or {}
    return parent, addCategory(parent.children, group, subgroup, subgroupOrder, derivedSubgroup)
end

local function sortedCategories(nodes)
    local ordered = {}
    for _, node in pairs(nodes or {}) do ordered[#ordered + 1] = node end
    table.sort(ordered, function(a, b)
        local ao, bo = a.order or math.huge, b.order or math.huge
        if ao ~= bo then return ao < bo end
        return a.name < b.name
    end)
    return ordered
end

local function matches(recipe, filter, search, group, meta, name, category, subcategory, displayName)
    if filter == "favorites" and not meta.favorite then return false end
    if group and group ~= meta.group then return false end
    if search == "" then return true end
    local display = name(recipe)
    local text = display .. " " .. (meta.note or "") .. " " .. (meta.group or "") .. " "
        .. (displayName or "") .. " " .. (category and category.group or "") .. " " .. (subcategory and subcategory.name or "")
    return text:lower():find(search, 1, true) ~= nil, display
end

local function positiveInteger(value)
    return not (issecretvalue and issecretvalue(value)) and type(value) == "number"
        and value > 0 and value < math.huge and value % 1 == 0
end

function RecipeList.ItemLevelBounds(search)
    if FC.target ~= "anniversary" and FC.target ~= "classic" then return end
    local approx = tonumber(search:match("^%s*~(%d+)%s*$"))
    if positiveInteger(approx) then return math.max(1, approx - 2), approx + 2 end
    local minimum, maximum = search:match("^%s*(%d+)%s*%-%s*(%d+)%s*$")
    minimum, maximum = tonumber(minimum), tonumber(maximum)
    if positiveInteger(minimum) and positiveInteger(maximum) then return minimum, math.max(minimum, maximum) end
    local exact = tonumber(search:match("^%s*(%d+)%s*$"))
    if positiveInteger(exact) then return exact, exact end
end

local outputLevels = {}
function RecipeList.MatchesItemLevel(id, minimum, maximum, pending)
    if not positiveInteger(id) then return false end
    local level = outputLevels[id]
    if not level then
        local lookup = GetItemInfo or C_Item and C_Item.GetItemInfo
        if type(lookup) == "function" then level = select(4, lookup(id)) end
        if not positiveInteger(level) then
            pending[id] = true
            return false
        end
        outputLevels[id] = level
    end
    return level >= minimum and level <= maximum
end

local difficulty = {optimal = 1, orange = 1, medium = 2, yellow = 2, easy = 3, green = 3,
    trivial = 4, gray = 4, grey = 4}

local function rankDifficulty(recipe)
    local value = recipe.difficulty
    return type(value) == "number" and value or difficulty[value] or 99
end

function RecipeList.SkillUpRank(recipe)
    if not recipe or recipe.canSkillUp ~= true then return end
    local value = recipe.difficulty
    local native = Enum and Enum.TradeskillRelativeDifficulty
    if native and type(value) == "number" then
        if value == native.Optimal then return 1 end
        if value == native.Medium then return 2 end
        if value == native.Easy then return 3 end
    end
    local rank = difficulty[value]
    if rank and rank <= 3 then return rank end
end

function RecipeList.Metadata(catalog, records, id)
    local aliases = catalog and catalog.classicRecipeAliases
    local canonical = aliases and aliases[id] or id
    local byID = catalog and catalog.classicRecipeAliasSourcesById
    local sources = byID and byID[canonical]
    if not records then return nil, canonical, sources end
    local current = records[tostring(canonical)]
    local merged
    if sources then
        for _, source in ipairs(sources) do
            local previous = records[tostring(source)]
            if previous then
                merged = merged or {}
                for key, value in pairs(previous) do
                    if merged[key] == nil then merged[key] = value end
                end
            end
        end
    end
    if not merged then return current, canonical, sources end
    if current then for key, value in pairs(current) do merged[key] = value end end
    return merged, canonical, sources
end

function RecipeList.Select(catalog, profession, preferences, metadata, name, availability, skillAvailable)
    local rows, groups, nativeCategories, equipmentSlots = {}, {}, {}, {}
    local search = (preferences.search or ""):lower()
    local minimumLevel, maximumLevel = RecipeList.ItemLevelBounds(search)
    local pendingItemData = {}
    if minimumLevel then search = "" end
    local aliases = catalog.classicRecipeAliases or {}
    local chosenSlot = indexEquipmentSlot(equipmentSlots, preferences.equipmentSlot)
    local professionKey = tostring(profession)
    for key, recipe in pairs(catalog.recipesById or {}) do
        if not aliases[key] and recipe.learned and not recipe.recipeLevel and not recipe.qualityID
            and (recipe.professionId == profession or tostring(recipe.professionId) == professionKey) then
            local meta = RecipeList.Metadata(catalog, metadata, key) or emptyMetadata
            if meta.group and meta.group ~= "" then groups[meta.group] = true end
            local category, subcategory, displayName = indexRecipeCategory(nativeCategories, recipe, pendingItemData)
            local count = availability and availability[recipe.id]
            local slotMatches = recipeInEquipmentSlot(equipmentSlots, recipe, chosenSlot, pendingItemData)
            if (not chosenSlot or slotMatches) and (not preferences.onlyMakeable or count and count > 0)
                and (not preferences.onlySkillUp or skillAvailable ~= false and RecipeList.SkillUpRank(recipe)) then
                local matched, display = matches(recipe, preferences.filter, search, preferences.group, meta, name,
                    category, subcategory, displayName)
                if matched and (not minimumLevel or recipe.outputKind == "item"
                    and RecipeList.MatchesItemLevel(recipe.outputItemID, minimumLevel, maximumLevel, pendingItemData)) then
                    rows[#rows + 1] = {recipe = recipe, name = display or name(recipe), favorite = meta.favorite, available = count}
                end
            end
        end
    end
    local categories, categoryExists = {}, false
    local chosen = preferences.category
    local function appendCategory(category)
        categories[#categories + 1] = category
        if category.key == chosen then categoryExists = true end
    end
    for _, category in ipairs(sortedCategories(nativeCategories)) do
        appendCategory(category)
        for _, subcategory in ipairs(sortedCategories(category.children)) do appendCategory(subcategory) end
    end
    if categoryExists then
        local filtered = {}
        for _, row in ipairs(rows) do
            local groupKey, subgroupKey = RecipeList.CategoryKeys(row.recipe)
            if groupKey == chosen or subgroupKey == chosen then filtered[#filtered + 1] = row end
        end
        rows = filtered
    end
    table.sort(rows, function(a, b)
        if preferences.sort == "difficulty" then
            local ra, rb = rankDifficulty(a.recipe), rankDifficulty(b.recipe)
            if ra ~= rb then return ra < rb end
        end
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.recipe.id) < tostring(b.recipe.id)
    end)
    local sorted = {}
    for group in pairs(groups) do sorted[#sorted + 1] = group end
    table.sort(sorted)
    return rows, sorted, categories, sortedCategories(equipmentSlots), next(pendingItemData) and pendingItemData or nil
end

function RecipeList.VisibleRows(rows, collapsed, includeFavorites)
    local nativeCategories, ungrouped = {}, {}
    for _, row in ipairs(rows) do
        local group, subgroup = indexRecipeCategory(nativeCategories, row.recipe)
        local category = subgroup or group
        if category then
            category.rows = category.rows or {}
            category.rows[#category.rows + 1] = row
        else
            ungrouped[#ungrouped + 1] = row
        end
    end
    if not includeFavorites and not next(nativeCategories) then return rows end

    local visible = {}
    local function appendRows(recipes)
        for _, row in ipairs(recipes) do visible[#visible + 1] = row end
    end
    local function appendCategory(category)
        category.header = true
        category.collapsed = collapsed ~= nil and collapsed[category.key] == true
        visible[#visible + 1] = category
        if category.collapsed then return end
        if category.rows then appendRows(category.rows) end
        for _, subcategory in ipairs(sortedCategories(category.children)) do appendCategory(subcategory) end
    end
    if includeFavorites then
        local favorites = {}
        for _, row in ipairs(rows) do
            if row.favorite then favorites[#favorites + 1] = row end
        end
        if #favorites > 0 then
            appendCategory({key = "favorites", name = L.favorites, depth = 0, rows = favorites})
        end
    end
    for _, category in ipairs(sortedCategories(nativeCategories)) do appendCategory(category) end
    if #visible == 0 then return rows end
    appendRows(ungrouped)
    return visible
end

function RecipeList.EvaluateCost(row, catalog)
    local output = row.recipe.yield
    if type(output) ~= "number" or output < 1 then
        row.badge = L.unknown
        return
    end
    local plan = FC.Logistics.Preview({recipeId = row.recipe.id, quantity = output, intent = "additional",
        limits = {states = 600, craftChoices = 30, depth = 16}}, catalog)
    if not plan or not plan.summary or (plan.status ~= "ready" and plan.status ~= "sourcing") then
        row.badge = L.unknown
        return
    end
    row.money = plan.summary.fullValue
    row.score = row.money and -row.money
    if not row.score then row.badge = L.unknown end
end

function RecipeList.Rank(rows)
    table.sort(rows, function(a, b)
        local av, bv = a.score or -math.huge, b.score or -math.huge
        if av ~= bv then return av > bv end
        if a.name ~= b.name then return a.name < b.name end
        return tostring(a.recipe.id) < tostring(b.recipe.id)
    end)
end
