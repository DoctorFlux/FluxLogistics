local _, FC = ...
if FC.disabled and FC.enchantingTarget ~= "retail" then return end

local Clients = {}
FC.Clients = Clients
local L = FC.L.clients
local armedCraft
local resolveLeveledCraft, resolveQualityCraft
local observedPages = setmetatable({}, {__mode = "k"})

local function shown(frame)
    return frame and type(frame.IsShown) == "function" and frame:IsShown()
end

local function combat()
    return type(InCombatLockdown) == "function" and InCombatLockdown()
end

local function call(object, method, ...)
    if object and type(object[method]) == "function" then
        local ok, a, b = pcall(object[method], ...)
        if ok then return a, b end
    end
end

local function publicValue(value)
    return not (issecretvalue and issecretvalue(value))
end

local function usesModernCrafting()
    return FC.target == "forever" or FC.target == "retail" or FC.enchantingTarget == "retail"
end

local function publicProfessionID(value)
    if issecretvalue and issecretvalue(value) then return end
    local id = tonumber(value)
    if id and id > 0 and id < math.huge and id % 1 == 0 then return id end
end

local function professionIdentity(info)
    if (issecretvalue and issecretvalue(info)) or type(info) ~= "table"
        or (canaccesstable and not canaccesstable(info)) then return end
    local id = publicProfessionID(info.parentProfessionID) or publicProfessionID(info.professionID)
    local session = info.sourceCounter
    if issecretvalue and issecretvalue(session) then return end
    return id, session
end

-- Classic profession skill lines with an active spellbook action that opens a panel.
-- Gathering abilities are excluded, apart from Mining's distinct Smelting action.
local classicOpeners = {
    [40] = 2842,   -- Poisons
    [129] = 3273,  -- First Aid
    [164] = 2018,  -- Blacksmithing
    [165] = 2108,  -- Leatherworking
    [171] = 2259,  -- Alchemy
    [185] = 2550,  -- Cooking
    [186] = 2656,  -- Smelting
    [197] = 3908,  -- Tailoring
    [202] = 4036,  -- Engineering
    [333] = 7411,  -- Enchanting
    [755] = 25229, -- Jewelcrafting
    [773] = 45357, -- Inscription
    [960] = 53428, -- Runeforging
}
local nonCraftingSkills = {[182] = true, [356] = true, [393] = true, [794] = true}
local nonCraftingSpells = {[2366] = true, [2575] = true, [7620] = true, [8613] = true, [78670] = true}
local skillByOpener = {}
for skillID, spellID in pairs(classicOpeners) do skillByOpener[spellID] = skillID end

local function spellName(id)
    return call(C_Spell, "GetSpellName", id) or (GetSpellInfo and GetSpellInfo(id))
end

-- The profession book may identify an older skill by the learned opener's
-- rank spell. Effect lookups need the skill line, while recipe keys keep their ID.
function Clients.ProfessionSkillLineID(id, localizedName)
    if issecretvalue and issecretvalue(id) then return end
    id = tonumber(id)
    if classicOpeners[id] or nonCraftingSkills[id] then return id end
    local base = id and call(C_SpellBook, "FindBaseSpellByID", id)
    local skill = skillByOpener[id] or skillByOpener[base]
    if skill then return skill end
    local name = localizedName or (id and spellName(id))
    if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then return end
    local match
    for candidateSpell, candidateSkill in pairs(skillByOpener) do
        local candidateName = spellName(candidateSpell)
        if not (issecretvalue and issecretvalue(candidateName)) and candidateName == name then
            if match and match ~= candidateSkill then return end
            match = candidateSkill
        end
    end
    return match
end

local function validClassicRank(rank, maximum)
    return type(rank) == "number" and type(maximum) == "number"
        and publicProfessionID(rank) and publicProfessionID(maximum) and rank <= maximum
end

function Clients.GetClassicProfessionRank(skillLineID)
    if usesModernCrafting() then return end
    local opener = classicOpeners[publicProfessionID(skillLineID)]
    if not opener then return end
    local name = spellName(opener)
    if (issecretvalue and issecretvalue(name)) or type(name) ~= "string" or name == "" then return end

    local catalog = FC.Catalog
    if shown(_G.TradeSkillFrame) and type(GetTradeSkillLine) == "function"
        and catalog and catalog.IsForeignSession and not catalog.IsForeignSession() then
        local ok, openName, rank, maximum = pcall(GetTradeSkillLine)
        if ok and not (issecretvalue and issecretvalue(openName)) and openName == name
            and validClassicRank(rank, maximum) then return rank, maximum end
    end

    -- This is the player's own Skills roster. Earned rank is separate from
    -- temporary points and modifiers, and a collapsed category may omit a row.
    local count = publicProfessionID(call(_G, "GetNumSkillLines"))
    if not count or type(GetSkillLineInfo) ~= "function" then return end
    local rank, maximum
    for index = 1, count do
        local ok, skillName, header, _, earned, _, _, cap = pcall(GetSkillLineInfo, index)
        if ok and not (issecretvalue and (issecretvalue(skillName) or issecretvalue(header)))
            and not header and skillName == name then
            if rank or not validClassicRank(earned, cap) then return end
            rank, maximum = earned, cap
        end
    end
    return rank, maximum
end

local function legacyProfessionAction(profession, book)
    local slot = profession.spellSlot
    if not slot and profession.id ~= 186 and type(profession.spellOffset) == "number" then
        slot = profession.spellOffset + 1
    end
    if type(slot) ~= "number" or slot < 1 or slot % 1 ~= 0 then return end
    local kind, id = call(_G, "GetSpellBookItemInfo", slot, book)
    if kind ~= "SPELL" or type(id) ~= "number" or id <= 0 or id % 1 ~= 0 then return end
    if type(IsPassiveSpell) == "function" then
        local ok, passive = pcall(IsPassiveSpell, slot, book)
        if not ok or passive then return end
    end

    -- Full spellbook discovery already matched this learned opener. Re-read
    -- its slot before casting, in case the book moved or a skill was unlearned.
    if profession.spellID then
        if profession.spellID == id then return slot, id end
        return
    end

    -- A profession book offset alone does not identify the first spell.
    local skill = profession.skillLineID or profession.id
    local opener = classicOpeners[skill]
    if not opener then return end
    local base = call(C_SpellBook, "FindBaseSpellByID", id)
    if nonCraftingSpells[id] or nonCraftingSpells[base] then return end
    local knownSkill = skillByOpener[id] or skillByOpener[base]
    if knownSkill then
        if skill == knownSkill then return slot, id end
        return
    end
    local name = call(_G, "GetSpellBookItemName", slot, book) or spellName(id)
    if type(name) == "string" and name ~= "" and name == spellName(opener) then return slot, id end
end

local function bookProfessions(includeSecondary)
    local entries = {}
    if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return entries end
    local function collect(...)
        for i = 1, select("#", ...) do
            local index = select(i, ...)
            if index then
                local ok, name, texture, rank, maxRank, numSpells, spellOffset, id = pcall(GetProfessionInfo, index)
                id = tonumber(id)
                if ok and type(name) == "string" and id and id > 0
                    and (usesModernCrafting() or not nonCraftingSkills[id] or includeSecondary and i > 2) then
                    entries[#entries + 1] = {id = id, skillLineID = id, name = name, texture = texture,
                        rank = rank, maxRank = maxRank, spellOffset = spellOffset,
                        numSpells = numSpells, index = index, secondary = i > 2,
                        opensTradeSkill = FC.target == "retail"
                            or id ~= 186 and (FC.target == "forever" or not nonCraftingSkills[id])}
                end
            end
        end
    end
    collect(GetProfessions())
    return entries
end

-- A known opener must be learned in the player spellbook. Resolve names from
-- the client so the fallback works before any profession has been opened.
local function legacyBookProfessions(entries, includeSecondary)
    if not (GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo and GetSpellBookItemName) then return end
    local observed, byName, bySkill = {}, {}, {}
    local openerByName, found = {}, {}
    local book = BOOKTYPE_SPELL or "spell"
    local currentName, rank, maxRank
    local catalog = FC.Catalog
    if shown(_G.TradeSkillFrame) and GetTradeSkillLine
        and not (catalog and catalog.IsForeignSession and catalog.IsForeignSession()) then
        currentName, rank, maxRank = GetTradeSkillLine()
    end
    if currentName and currentName ~= "" then observed[currentName] = true end
    for _, bucket in pairs(FC.state and FC.state.catalogStore or {}) do
        if bucket.name then observed[bucket.name] = bucket end
    end
    for _, profession in ipairs(entries) do
        byName[profession.name], bySkill[profession.id] = profession, profession
    end
    for id in pairs(skillByOpener) do
        local name = spellName(id)
        if type(name) == "string" and name ~= "" then openerByName[name] = id end
    end
    local fishingName = includeSecondary and spellName(7620)
    for tab = 1, (GetNumSpellTabs() or 0) do
        local _, _, offset, count = GetSpellTabInfo(tab)
        for slot = (offset or 0) + 1, (offset or 0) + (count or 0) do
            local kind, spellID = GetSpellBookItemInfo(slot, book)
            if kind == "SPELL" and type(spellID) == "number" and spellID > 0
                and not (IsPassiveSpell and IsPassiveSpell(slot, book)) then
                local name = GetSpellBookItemName(slot, book)
                local base = call(C_SpellBook, "FindBaseSpellByID", spellID)
                local skill = skillByOpener[spellID] or skillByOpener[base] or skillByOpener[openerByName[name]]
                local profession = bySkill[skill] or byName[name]
                local remembered = observed[name]
                if includeSecondary and type(name) == "string"
                    and (spellID == 7620 or base == 7620 or name == fishingName) then
                    if not bySkill[356] then
                        local fishing = {id = 356, name = name, secondary = true, opensTradeSkill = false}
                        bySkill[356] = fishing
                        entries[#entries + 1] = fishing
                    end
                elseif type(name) == "string" and (skill or remembered or profession)
                    and not (nonCraftingSpells[spellID] or nonCraftingSpells[base])
                    and (not profession or profession.id ~= 186 or skill == 186) then
                    -- The canonical spell wins over localized name matches. Two
                    -- different spells with only a name match remain ambiguous.
                    local key = (profession and profession.id) or skill or name
                    local priority = skillByOpener[spellID] and 3 or skillByOpener[base] and 2 or 1
                    local existing = found[key]
                    if not existing or priority > existing.priority then
                        found[key] = {name = name, slot = slot, spellID = spellID, skill = skill,
                            priority = priority, profession = profession, remembered = remembered}
                    elseif priority == existing.priority and existing.spellID ~= spellID then
                        existing.ambiguous = true
                    end
                end
            end
        end
    end
    local additional = {}
    for _, match in pairs(found) do
        if match.ambiguous then
            if match.profession then match.profession.opensTradeSkill = false end
        else
            local profession = match.profession
            if not profession then
                local remembered = type(match.remembered) == "table" and match.remembered.id
                profession = {id = remembered or match.spellID, name = match.name,
                    secondary = match.skill == 129 or match.skill == 185}
                additional[#additional + 1] = profession
            end
            profession.spellSlot, profession.spellID, profession.spellName = match.slot, match.spellID, match.name
            profession.skillLineID = match.skill or profession.skillLineID
            profession.opensTradeSkill = true
            if match.skill == 186 then profession.skillName = spellName(2575) end
            if not profession.texture and GetSpellBookItemTexture then
                profession.texture = GetSpellBookItemTexture(match.slot, book)
            end
        end
    end
    table.sort(additional, function(a, b)
        if a.secondary ~= b.secondary then return not a.secondary end
        return a.name < b.name
    end)
    for _, profession in ipairs(additional) do entries[#entries + 1] = profession end
    for _, profession in ipairs(entries) do
        if currentName and (currentName == profession.name or currentName == profession.spellName
            or currentName == profession.skillName) then
            profession.rank, profession.maxRank = rank, maxRank
        end
    end
end

function Clients.ListProfessions(includeSecondary)
    local entries = bookProfessions(includeSecondary)
    if not usesModernCrafting() then
        -- Spell book slot coordinates can move; the switch action re-resolves them.
        legacyBookProfessions(entries, includeSecondary)
        local book = BOOKTYPE_SPELL or "spell"
        for _, profession in ipairs(entries) do
            if profession.opensTradeSkill ~= false and not profession.spellSlot then
                local slot, id = legacyProfessionAction(profession, book)
                profession.spellSlot, profession.spellID = slot, id
                profession.opensTradeSkill = slot ~= nil
            end
        end
    end
    return entries
end

function Clients.CurrentProfessionID(professions, owner)
    if usesModernCrafting() then
        local frame = _G.ProfessionsFrame
        if not (shown(frame) and shown(frame.CraftingPage)) then return nil end
        if FC.Catalog and FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession() then return nil end
        if (FC.target == "retail" or FC.enchantingTarget == "retail")
            and Professions and type(Professions.InLocalCraftingMode) == "function"
            and call(Professions, "InLocalCraftingMode") ~= true then return nil end
        local api = C_TradeSkillUI
        if call(api, "IsDataSourceChanging") == true then return nil end
        if api and type(api.IsTradeSkillReady) == "function" and call(api, "IsTradeSkillReady") ~= true then
            return nil
        end
        local id, session = professionIdentity(call(api, "GetChildProfessionInfo"))
        if id then return id, session end
        return professionIdentity(call(api, "GetBaseProfessionInfo"))
    end
    local workbench = FC.ClassicProfessions
    if not owner and workbench and workbench.GetActiveOwner then owner = workbench.GetActiveOwner() end
    if (owner == nil or owner == _G.CraftFrame) and shown(_G.CraftFrame) then
        local readCraft = FC.Catalog and FC.Catalog.ReadClassicCraftEnchanting
        if readCraft then
            if readCraft(professions) == true then return 333 end
        else
            local name = call(_G, "GetCraftDisplaySkillLine") or call(_G, "GetCraftName")
            if publicValue(name) and type(name) == "string" then
                if name == spellName(classicOpeners[333]) then return 333 end
                for _, profession in ipairs(professions or Clients.ListProfessions()) do
                    if profession.id == 333 and name == profession.name then return 333 end
                end
            end
        end
        if owner then return nil end
    end
    if (owner == nil or owner == _G.TradeSkillFrame) and shown(_G.TradeSkillFrame) and GetTradeSkillLine then
        if workbench and workbench.IsTradeSourceChanging and workbench.IsTradeSourceChanging() then return nil end
        if FC.Catalog and FC.Catalog.IsForeignSession() then return nil end
        local name = GetTradeSkillLine()
        if not publicValue(name) or type(name) ~= "string" or name == "" then return nil end
        for _, profession in ipairs(professions or Clients.ListProfessions()) do
            if name == profession.name or name == profession.spellName or name == profession.skillName then
                return profession.id
            end
        end
    end
end

local function selectForeverProfessionTab(frame, professionID, api)
    if not shown(frame) then return false end
    for _, tab in ipairs(frame.rightProfessionTabs or {}) do
        if shown(tab) and tonumber(tab.skillLine) == professionID and type(tab.OnClick) == "function" then
            if not pcall(tab.OnClick, tab) then return false end
            -- A tab always reveals Recipes, even if its spell could not open.
            return Clients.CurrentProfessionID() == professionID or call(api, "IsDataSourceChanging") == true
        end
    end
    return false
end

local function foreverProfession(professionID)
    local api, frame = C_TradeSkillUI, _G.ProfessionsFrame
    if FC.Catalog and FC.Catalog.IsForeignSession() or call(api, "IsDataSourceChanging") == true then return false end
    if Clients.CurrentProfessionID() == professionID then return true end
    local retained = call(api, "GetBaseProfessionInfo")
    if type(retained) == "table" and retained.professionID == professionID then
        if selectForeverProfessionTab(frame, professionID, api) then return true end
        -- The bootstrap only reveals Recipes when its base skill already matches.
        local current = call(api, "GetBaseProfessionInfo")
        if type(current) == "table" and current.professionID == professionID
            and type(OpenProfessionUIToSkillLine) == "function" and pcall(OpenProfessionUIToSkillLine, professionID) then
            return Clients.CurrentProfessionID() == professionID
        end
        return false
    end
    if not api or type(api.OpenTradeSkill) ~= "function" then
        return selectForeverProfessionTab(frame, professionID, api)
    end
    -- Switch directly to the exact skill. Refusal must not recast via a tab.
    local auction = _G.FluxAuctionRestock
    local followup = auction and auction.Followup
    if followup and type(followup.OpenProfession) == "function" then
        return call(followup, "OpenProfession", professionID) == true
    end
    return call(api, "OpenTradeSkill", professionID) == true
end

local function professionSkillProgress(info, professionID)
    if professionIdentity(info) ~= professionID then return end
    local rank, maximum = info.skillLevel, info.maxSkillLevel
    if not (issecretvalue and (issecretvalue(rank) or issecretvalue(maximum)))
        and type(rank) == "number" and type(maximum) == "number" and rank >= 0 and maximum > 0 then
        return rank, maximum
    end
end

function Clients.GetRecipeSkillProgress(recipe)
    if recipe.legacy then
        if recipe.legacyCraft then
            if GetCraftDisplaySkillLine then
                local _, rank, maximum = GetCraftDisplaySkillLine()
                return rank, maximum
            end
            return
        end
        if GetTradeSkillLine then
            local _, rank, maximum = GetTradeSkillLine()
            return rank, maximum
        end
        return
    end
    local id = tonumber(recipe.professionId)
    if not id or id <= 0 then return end
    if FC.target == "forever" then
        local rank, maximum = professionSkillProgress(call(Professions, "GetProfessionInfo"), id)
        if rank then return rank, maximum end
    end
    local api = C_TradeSkillUI
    local rank, maximum = professionSkillProgress(call(api, "GetProfessionInfoByRecipeID", recipe.recipeID), id)
    if rank then return rank, maximum end
    if not usesModernCrafting() then return end
    rank, maximum = professionSkillProgress(call(api, "GetChildProfessionInfo"), id)
    if rank then return rank, maximum end
    return professionSkillProgress(call(api, "GetBaseProfessionInfo"), id)
end

local function classicProfessionSlot(professionID, book)
    local canonical = classicOpeners[professionID] ~= nil
    local fallback, ambiguous
    for _, profession in ipairs(Clients.ListProfessions()) do
        if profession.id == professionID then
            if profession.opensTradeSkill ~= false
                and (not canonical or not profession.skillLineID or profession.skillLineID == professionID) then
                return legacyProfessionAction(profession, book)
            end
            return
        end
        if canonical and profession.skillLineID == professionID and profession.opensTradeSkill ~= false then
            if fallback then ambiguous = true else fallback = profession end
        end
    end
    -- The Classic spellbook can store an opener's rank as the roster ID while
    -- the crafting window and recipes identify the canonical skill line.
    if fallback and not ambiguous then return legacyProfessionAction(fallback, book) end
end

function Clients.SwitchProfession(professionID)
    if combat() then return false, L.switchCombat end
    professionID = tonumber(professionID)
    if not professionID or professionID <= 0 or professionID % 1 ~= 0 then return false, L.professionIdentity end
    if FC.target == "forever" then
        if foreverProfession(professionID) then return true end
        return false, L.nativeTab
    end
    if FC.target == "retail" then
        if Clients.CurrentProfessionID() == professionID then return true end
        local api = C_TradeSkillUI
        if (FC.Catalog and FC.Catalog.IsForeignSession and FC.Catalog.IsForeignSession())
            or call(api, "IsDataSourceChanging") == true then return false, L.nativeTab end
        if call(api, "OpenTradeSkill", professionID) == true then return true end
        return false, L.nativeTab
    end
    local book = BOOKTYPE_SPELL or "spell"
    local slot = classicProfessionSlot(professionID, book)
    if slot and type(CastSpell) == "function" then
        local ok, accepted = pcall(CastSpell, slot, book)
        if ok and accepted ~= false then return true end
    end
    return false, L.spellBook
end

function Clients.OpenNativeCraftRecipe(recipe)
    if FC.enchantingTarget ~= "retail" then return false, L.openPage end
    if combat() then return false, L.combat end
    local catalog, api = FC.Catalog, C_TradeSkillUI
    if (catalog and catalog.IsForeignSession and catalog.IsForeignSession())
        or call(api, "IsDataSourceChanging") == true then return false, L.noSession end
    local id = recipe and not recipe.legacy and publicProfessionID(recipe.recipeID)
    local profession = recipe and publicProfessionID(recipe.professionId)
    local actor = FC.state and FC.state.characterKey
    if not id or not profession or recipe.learned == false
        or (actor and recipe.characterKey and recipe.characterKey ~= actor) then return false, L.stalePlan end
    local info = call(api, "GetRecipeInfo", id)
    if (issecretvalue and issecretvalue(info)) or type(info) ~= "table"
        or (canaccesstable and not canaccesstable(info))
        or publicProfessionID(info.recipeID) ~= id or info.learned ~= true or info.isRecraft or info.isDummyRecipe then
        return false, L.stalePlan
    end
    if catalog and catalog.GetSupersedingRank and catalog.GetSupersedingRank(info, id) then
        return false, L.supersededRank
    end
    if professionIdentity(call(api, "GetProfessionInfoByRecipeID", id)) ~= profession then
        return false, L.stalePlan
    end
    local frame = _G.ProfessionsFrame
    local page = frame and frame.CraftingPage
    local form = page and page.SchematicForm
    if Clients.CurrentProfessionID() == profession and form and not form.isInspection and not form.isRecraft then
        local selected = call(form, "GetRecipeInfo", form)
        if type(selected) == "table" and not (issecretvalue and issecretvalue(selected))
            and (not canaccesstable or canaccesstable(selected)) and publicProfessionID(selected.recipeID) == id
            and selected.learned == true and not selected.isRecraft then return true end
    end
    if not api or type(api.OpenRecipe) ~= "function" then return false, L.openPage end
    local ok, accepted = pcall(api.OpenRecipe, id)
    if ok and accepted ~= false then return true end
    return false, L.openPage
end

local openedNetworkRecipe

function Clients.OpenNetworkCraftRecipe(order)
    local orders, inventory = FC.NetworkOrders, FC.NetworkInventory
    if FC.enchantingTarget ~= "retail" or combat() or not (orders and inventory and order and order.accountCraft) then
        return false, "manual-craft"
    end
    local recipe = FC.Catalog and FC.Catalog.Get(order.recipeId)
    if not recipe or recipe.learned ~= true or recipe.outputKind ~= "item" or recipe.outputItemID ~= order.itemID
        or type(recipe.recipeID) ~= "number" or FC.Catalog.IsForeignSession() then return false, "source-recipe-unavailable" end

    local carried = inventory.GetRequestCarriedCount and inventory.GetRequestCarriedCount(order)
    if openedNetworkRecipe == order.id and type(carried) == "number" and carried >= order.quantity
        and StaticPopupDialogs and StaticPopup_Show then
        local key = "FLUXLOGISTICS_CONFIRM_NATIVE_CRAFT"
        StaticPopupDialogs[key] = StaticPopupDialogs[key] or {
            text = FC.L.network.craftNativeConfirm, button1 = ACCEPT, button2 = CANCEL,
            timeout = 0, hideOnEscape = true,
            OnAccept = function(_, id)
                if not combat() and orders.MarkReady(id) then
                    openedNetworkRecipe = nil
                    if FC.NetworkUI then FC.NetworkUI.RefreshPendingCharacterAction() end
                end
            end,
        }
        StaticPopup_Show(key, order.quantity, recipe.name, order.id)
        return true
    end

    local api = C_TradeSkillUI
    if not api or type(api.OpenRecipe) ~= "function" then return false, "manual-craft" end
    local ok = pcall(api.OpenRecipe, recipe.recipeID)
    if not ok then return false, "manual-craft" end
    openedNetworkRecipe = order.id
    return true, FC.L.network.craftNativeOpened
end

local function constraintsAllow(constraints, recipe, requirements)
    if constraints.cooldownUntil or constraints.maxExecutions == 0 then
        return false, L.cooldown
    end
    if constraints.requirementsMet == false then
        return false, FC.MissingCraftRequirement(constraints.requirements) or constraints.blockedReason or L.requirements
    end
    local known = recipe and recipe.constraints and recipe.constraints.requirements
    local reconcile = FC.Catalog.ReconcileRequirements
    local _, unverified
    requirements = requirements or constraints.requirements
    if reconcile then _, unverified = reconcile(requirements, known)
    else unverified = not requirements and known and #known > 0 end
    if unverified then return false, L.requirementUnavailable end
    return true
end

local function readClassicRequirements(recipe, index)
    local read = FC.Catalog.ReadLiveRequirements
    if not read then return end
    local requirements, matchedIndex = read(recipe, index)
    if matchedIndex == index then return requirements, FC.MissingCraftRequirement(requirements) end
end

local function classicConstraintsAllow(constraints, recipe, index)
    local allowed, reason = constraintsAllow(constraints, recipe)
    if not allowed and reason ~= L.requirementUnavailable then return false, reason end
    local requirements, missing = readClassicRequirements(recipe, index)
    if missing then return false, missing end
    if not allowed and requirements then allowed, reason = constraintsAllow(constraints, recipe, requirements) end
    if not allowed then return false, reason end
    return true, nil, requirements or constraints.requirements
end

local function readClassicConstraints(recipe, index)
    local catalog, verify = FC.Catalog
    local modern = C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements
    if not recipe.legacySpellID and type(modern) == "function" then
        verify = function() return catalog.ResolveLive(recipe) == index end
    end
    return catalog.ReadConstraints(recipe.legacySpellID, index, recipe.legacyCraft, recipe.id, verify and recipe, verify)
end

local function wholeCount(value, minimum)
    return not (issecretvalue and issecretvalue(value))
        and type(value) == "number" and value >= minimum and value < math.huge and value % 1 == 0
end

local function identicalChoice(a, b)
    local totals = {}
    local function add(rows, sign)
        if not publicValue(rows) or type(rows) ~= "table" or (canaccesstable and not canaccesstable(rows)) then return false end
        for _, row in ipairs(rows) do
            if not publicValue(row) or type(row) ~= "table" or (canaccesstable and not canaccesstable(row))
                or not wholeCount(row.slotIndex, 1) or not wholeCount(row.itemID, 1) or not wholeCount(row.quantity, 1) then
                return false
            end
            local key = row.slotIndex .. ":" .. row.itemID
            local quantity = (totals[key] or 0) + sign * row.quantity
            totals[key] = quantity ~= 0 and quantity or nil
        end
        return true
    end
    return add(a, 1) and add(b, -1) and not next(totals)
end

-- The plan may aggregate repeated reagents, whereas native allocation identifies slots.
local function exactInputs(choice, task)
    local totals = {}
    for _, line in ipairs(choice) do
        totals[line.itemID] = (totals[line.itemID] or 0) + line.quantity * task.executions
    end
    for _, input in ipairs(task.inputs or {}) do
        local quantity = totals[input.itemID]
        if not quantity or quantity < input.quantity then return false end
        totals[input.itemID] = quantity - input.quantity
    end
    for _, remaining in pairs(totals) do
        if remaining ~= 0 then return false end
    end
    return true
end

local function readFixedAlternateOutput(catalog, output, task, recipe, index)
    if call(catalog, "IsForeignSession") ~= false then return end
    local spellID = recipe.legacySpellID
    if not wholeCount(spellID, 1) or recipe.id ~= "legacy:spell:" .. spellID then return end
    local spellLink = call(_G, "GetTradeSkillRecipeLink", index)
    local linkedSpellID = publicValue(spellLink) and type(spellLink) == "string"
        and tonumber(spellLink:match("|Henchant:(%d+)") or spellLink:match("|Hspell:(%d+)"))
    local link = call(_G, "GetTradeSkillItemLink", index)
    local itemID = publicValue(link) and type(link) == "string" and tonumber(link:match("|Hitem:(%d+)[:|]"))
    if linkedSpellID ~= spellID or not wholeCount(itemID, 1)
        or itemID ~= recipe.outputItemID or itemID ~= tonumber(task.outputItemID) then return end
    local quantity = _G.GetTradeSkillNumMade
    if type(quantity) ~= "function" then return end
    local ok, minimum, maximum = pcall(quantity, index)
    if not ok or not publicValue(minimum) or not publicValue(maximum) then return end
    local descriptor = {legacy = true, learned = true, legacySpellID = spellID, name = recipe.name,
        professionId = recipe.professionId, professionSkillLineID = recipe.professionSkillLineID,
        professionName = recipe.professionName, characterKey = recipe.characterKey,
        outputKind = "item", outputItemID = itemID, baseOutputMin = minimum, baseOutputMax = maximum}
    local proof = output.GetGuaranteedVariableRecipeOutput(descriptor, {native = true})
    if proof and proof.source == "gem-perfection" and proof.recipeID == spellID and proof.itemID == itemID
        and proof.masteryActive == false
        and proof.outputMin == 1 and proof.outputMax == 1 then return proof, link end
end

function Clients.Resolve(task, recipe, revealLegacy)
    local catalog = FC.Catalog
    if not task or not recipe or not catalog or task.recipeId ~= recipe.id
        or recipe.learned ~= true or recipe.completeness ~= "complete" then
        return nil, L.stalePlan
    end
    if Clients.CurrentProfessionID() ~= tonumber(task.professionId) then
        return nil, L.waitProfession
    end
    local outputModel = FC.CraftOutput
    local modernClient = usesModernCrafting()
    local savedProfile = recipe.outputProfile
    local alternate = type(savedProfile) == "table" and savedProfile.source == "gem-perfection"
        or outputModel and outputModel.IsVariableRecipe and outputModel.IsVariableRecipe(recipe, tonumber(task.professionId))
    if task.outputKind ~= "item" or recipe.outputKind ~= "item" or alternate
        and (modernClient or recipe.legacy ~= true or not (outputModel and outputModel.GetGuaranteedVariableRecipeOutput)) then
        return nil, L.special
    end
    if modernClient then
        if recipe.recipeLevel ~= nil or task.recipeLevel ~= nil
            or type(recipe.id) == "string" and recipe.id:match("^level:") then
            return resolveLeveledCraft(task, recipe)
        end
        if recipe.qualityID ~= nil or task.qualityID ~= nil
            or type(recipe.id) == "string" and recipe.id:match("^quality:") then
            return resolveQualityCraft(task, recipe)
        end
        local professionID = tonumber(task.professionId)
        local live, reason = catalog.ReadModernRecipe(recipe.recipeID, professionID)
        if recipe.supersededByRecipeID or live and live.supersededByRecipeID then return nil, L.supersededRank end
        if not live or live.blocker or not live.choices then return nil, reason or (live and live.blocker) end
        if live.outputItemID ~= tonumber(task.outputItemID) or not wholeCount(live.minYield, 1)
            or live.minYield ~= task.yield or not wholeCount(live.maxYield, live.minYield) then
            return nil, L.staleYield
        end
        local allowed, constraint = constraintsAllow(live.constraints, recipe)
        if not allowed then return nil, constraint end
        local selected
        for _, choice in ipairs(live.choices) do
            if (task.reagentChoice and identicalChoice(choice.reagents, task.reagentChoice.reagents)
                    or not task.reagentChoice and #live.choices == 1)
                and exactInputs(choice.reagents, task) then
                selected = choice.reagents
                break
            end
        end
        if not selected then return nil, L.staleReagents end
        local modern = FC.CraftOutputModern
        local chosenProfile = modern and modern.ResolveChoice and modern.ResolveChoice({recipeID = recipe.recipeID,
            outputItemID = live.outputItemID, outputKind = "item", professionId = professionID},
            live.info, live.schematic, selected)
        local profile = chosenProfile or live.outputProfile
        local minimum = chosenProfile and chosenProfile.outputMin or live.minYield
        local maximum = chosenProfile and (chosenProfile.possibleOutputMax or chosenProfile.outputMax) or live.maxYield
        if minimum ~= task.yield or not wholeCount(maximum, minimum) then
            return nil, L.staleYield
        end
        local uncertainModernBonus = not chosenProfile and live.info.supportsCraftingStats == true
            and (not profile or not profile.source or profile.source == "multicraft")
        local uncertainMastery = FC.target == "forever" and profile and profile.source == "mastery"
            and profile.bonusKnown == false
        local possibleBonus = profile and profile.bonusPossible == true or uncertainModernBonus or uncertainMastery
        local cappedOutput = profile and profile.possibleOutputMax
        local skillScaled = profile and profile.skillOutput ~= nil
        local variableYield = FC.target == "retail" and maximum > minimum
        return {kind = FC.target, recipe = recipe, recipeID = recipe.recipeID, info = live.info, schematic = live.schematic,
            choice = selected, maxExecutions = live.constraints.maxExecutions,
            maxYield = maximum, outputLink = live.outputLink or recipe.outputLink, outputProfile = profile,
            singleResult = skillScaled or possibleBonus or variableYield or nil,
            uncappedYield = skillScaled or possibleBonus and (uncertainModernBonus or not cappedOutput) or nil}
    end
    local index, reason = catalog.ResolveLive(recipe)
    if not index and revealLegacy and reason == FC.L.catalog.notVisible and not combat()
        and type(ExpandTradeSkillSubClass) == "function" and pcall(ExpandTradeSkillSubClass, 0) then
        index, reason = catalog.ResolveLive(recipe)
    end
    if not index then return nil, reason end
    local profile, outputLink
    if alternate then
        profile, outputLink = readFixedAlternateOutput(catalog, outputModel, task, recipe, index)
        if not profile then return nil, L.staleYield end
    elseif catalog.ReadLegacyOutput then
        profile = catalog.ReadLegacyOutput(recipe, index)
    end
    local minimum, maxYield = recipe.yield, recipe.yieldMax
    if profile then
        minimum, maxYield = profile.outputMin, profile.possibleOutputMax or profile.outputMax
    elseif catalog.ReadLegacyOutput and outputModel and outputModel.Resolve then
        return nil, L.staleYield
    end
    if not wholeCount(minimum, 1) or minimum ~= task.yield or not wholeCount(maxYield, minimum) then return nil, L.staleYield end
    if not exactInputs(recipe.reagents or {}, task) then return nil, L.classicReagents end
    local constraints = readClassicConstraints(recipe, index)
    local allowed, blocker = classicConstraintsAllow(constraints, recipe, index)
    if not allowed then return nil, blocker end
    return {kind = "classic", index = index, recipe = recipe, choice = recipe.reagents,
        maxExecutions = constraints.maxExecutions,
        maxYield = maxYield, outputLink = outputLink or recipe.outputLink, outputProfile = profile,
        uncappedYield = profile and (profile.skillOutput ~= nil or profile.bonusPossible == true and not profile.possibleOutputMax) or nil}
end

-- Re-read the same recipe and selected inputs. The current maximum is a new
-- observation, so it can differ from the accepted or previously resolved cap.
function Clients.RevalidateCraft(task, live)
    if not live or not live.recipe then return nil, L.stalePlan end
    local current, reason = Clients.Resolve(task, live.recipe)
    if not current then return nil, reason end
    if current.kind ~= live.kind or current.recipeID ~= live.recipeID or current.recipeLevel ~= live.recipeLevel
        or current.qualityID ~= live.qualityID or current.craftingQuality ~= live.craftingQuality
        or current.outputVariantKey ~= live.outputVariantKey then
        return nil, L.stalePlan
    end
    if current.kind == "classic" then
        if current.index ~= live.index then return nil, L.classicSelection end
    elseif not identicalChoice(current.choice, live.choice) then
        return nil, L.staleReagents
    end
    return current
end

local function dispatchProfile(task, live, count)
    local current, reason = Clients.RevalidateCraft(task, live)
    if not current then return nil, reason end
    if current.maxYield ~= live.maxYield or current.uncappedYield ~= live.uncappedYield
        or current.singleResult ~= live.singleResult then return nil, L.staleYield end
    if current.maxExecutions and count > current.maxExecutions then return nil, L.cooldown end
    return current
end

local function acceptsSpecialtyItem(reagentBag, family, itemFamily, itemClass, craftingReagent, band)
    if reagentBag then return publicValue(craftingReagent) and craftingReagent == true end
    -- A container's family describes what it holds, not where the container fits.
    return band and wholeCount(family, 1) and wholeCount(itemFamily, 1)
        and wholeCount(itemClass, 0) and itemClass ~= 1 and itemClass ~= 11
        and band(family, itemFamily) ~= 0
end

local function outputBagSlots(owner, itemID, recordBags, specialty)
    local containers = owner and owner.Inventory and owner.Inventory.Containers
    local bags = call(containers, "GetCarriedBagIDs")
    if type(bags) ~= "table" or type(containers.IsReagentBag) ~= "function"
        or type(containers.IsKeyringBag) ~= "function" then return nil end
    local backpack = _G.BACKPACK_CONTAINER or 0
    local total, genericFree, itemFamily, itemClass, craftingReagent, checkedItem
    if not itemID then checkedItem = true end
    local genericBags, compatibleBags = recordBags and {}, recordBags and {}
    local band = bit and bit.band or bit32 and bit32.band
    for _, bag in ipairs(bags) do
        local keyring = containers.IsKeyringBag(bag)
        local recordSpecialty = specialty and wholeCount(bag, 0)
        if not keyring or recordSpecialty then
            local reagentBag = not keyring and containers.IsReagentBag(bag)
            local free, family = call(owner.Container, "GetNumFreeSlots", bag)
            local classified = not keyring and publicValue(family)
            local generic = classified and not reagentBag and (family == 0 or bag == backpack and family == nil)
            local validFree = wholeCount(free, 0)
            if validFree and recordSpecialty and not generic then
                specialty[bag] = {free = free, family = family, reagentBag = reagentBag, classified = classified}
            end
            if validFree and classified then
                if not generic and not checkedItem then
                    checkedItem = true
                    local getFamily = C_Item and C_Item.GetItemFamily or GetItemFamily
                    if getFamily then itemFamily = getFamily(itemID) end
                    local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
                    if getInfo then
                        local class, _, _, _, _, isCraftingReagent = select(12, getInfo(itemID))
                        itemClass, craftingReagent = class, isCraftingReagent
                    end
                end
                local compatible = generic or acceptsSpecialtyItem(reagentBag, family, itemFamily, itemClass,
                    craftingReagent, band)
                if compatible then
                    total = (total or 0) + free
                    if compatibleBags then compatibleBags[bag] = true end
                    if generic then
                        genericFree = (genericFree or 0) + free
                        if genericBags then genericBags[bag] = true end
                    end
                end
            end
        end
    end
    return total, genericBags, compatibleBags, genericFree
end

function Clients.GetGenericFreeSlots()
    local _, _, _, free = outputBagSlots(_G.Flux)
    return free
end

local carriedOnly = {
    bags = true, bank = false, warband = false, equipped = false,
    mail = false, void = false, auctions = false, guild = false, charges = false,
}

local function itemLinkKey(link)
    if not (issecretvalue and issecretvalue(link)) and type(link) == "string" then
        return link:match("|H([^|]+)|h") or link:match("^(item:[%d:-]+)$")
    end
end

local function ordinaryStackKey(key, itemID, recipePreview)
    if not key then return end
    local id, fields = key:match("^item:(%d+)(.*)$")
    if not id or tonumber(id) ~= itemID or fields ~= "" and fields:sub(1, 1) ~= ":" then return end
    local index, previewBonus = 1, false
    for field in (fields:sub(2) .. ":"):gmatch("(.-):") do
        index = index + 1
        -- Forever's ordinary crafting preview adds bonus 3524 to the link for
        -- output that the player receives as the base item.
        if recipePreview and index == 13 and field == "1" then
            field, previewBonus = "", true
        elseif previewBonus then
            if field ~= "3524" then return end
            field, previewBonus = "", false
        end
        -- Link level and specialization describe the character sharing the link.
        if field ~= "" and field ~= "0" and not ((index == 9 or index == 10) and field:match("^%d+$")) then
            return
        end
    end
    if not previewBonus then return "item:" .. itemID end
end

local function liveStack(owner, location, itemID)
    if type(location) ~= "table" or location.region ~= "bags" or not wholeCount(location.slot, 1)
        or not wholeCount(location.bag, 0) then return end
    local info = call(owner.Container, "GetItemInfo", location.bag, location.slot)
    if type(info) == "table" and not (issecretvalue and (issecretvalue(info.itemID) or issecretvalue(info.isLocked)))
        and info.itemID == itemID and info.isLocked == false and wholeCount(info.stackCount, 1) then return info end
end

local function craftAcquisitionProvider()
    local owner = _G.Flux
    local inventory, container = owner and owner.Inventory, owner and owner.Container
    if not inventory or type(inventory.Find) ~= "function" or type(inventory.GetLiveCount) ~= "function"
        or not container or type(container.GetItemInfo) ~= "function" then return end
    return owner, inventory, container
end

function Clients.HasCraftAcquisitionSnapshot()
    return craftAcquisitionProvider() ~= nil
end

function Clients.GetCraftAcquisitionSnapshot(itemRefs)
    local owner, inventory, container = craftAcquisitionProvider()
    if not owner then return nil, false end
    if call(inventory, "IsReliable") == false then return nil, true end
    local specialtyBags = {}
    local _, genericBags, _, free = outputBagSlots(owner, nil, true, specialtyBags)
    if not wholeCount(free, 0) or not genericBags then return nil, true end
    local items, specialtySlots, specialtyOrder = {}, {}, {}
    local getItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
    local band = bit and bit.band or bit32 and bit32.band
    local getItemFamily
    for bag, facts in pairs(specialtyBags) do
        specialtySlots[bag] = facts.free
        if facts.classified then
            specialtyOrder[#specialtyOrder + 1] = bag
            if band and not facts.reagentBag and wholeCount(facts.family, 1) then
                getItemFamily = C_Item and C_Item.GetItemFamily or GetItemFamily
            end
        end
    end
    table.sort(specialtyOrder)
    for itemID, ref in pairs(itemRefs) do
        local total = call(inventory, "GetLiveCount", itemID, carriedOnly)
        local locations = call(inventory, "Find", itemID, carriedOnly)
        if not wholeCount(total, 0) then return nil, true end
        if locations == nil and total == 0 then locations = {} end
        if type(locations) ~= "table" then return nil, true end
        local stackSize = call(C_Item, "GetItemMaxStackSizeByID", itemID)
        local canonical, itemClass, craftingReagent
        if getItemInfo then
            local _, link, _, _, _, _, _, size, _, _, _, class, _, _, _, _, reagent = getItemInfo(itemID)
            canonical, itemClass, craftingReagent = itemLinkKey(link), class, reagent
            if not wholeCount(stackSize, 1) then stackSize = size end
        end
        stackSize = wholeCount(stackSize, 1) and stackSize or 1
        local link = itemLinkKey(ref.link)
        local ordinary = not ref.exactVariant and ordinaryStackKey(link or canonical, itemID, ref.recipePreview)
        local family = getItemFamily and getItemFamily(itemID)
        local item = {stackSize = stackSize, carried = total, stacks = {}, specialty = {}}
        for _, bag in ipairs(specialtyOrder) do
            local facts = specialtyBags[bag]
            if acceptsSpecialtyItem(facts.reagentBag, facts.family, family, itemClass, craftingReagent, band) then
                item.specialty[#item.specialty + 1] = bag
            end
        end
        local seen, observed = {}, 0
        for _, location in ipairs(locations) do
            local info = liveStack(owner, location, itemID)
            if info then
                local identity = location.bag .. ":" .. location.slot
                if not seen[identity] then
                    seen[identity] = true
                    local key = itemLinkKey(info.hyperlink) or itemLinkKey(info.link)
                        or itemLinkKey(call(container, "GetItemLink", location.bag, location.slot))
                    local merge = key and (key == link or ordinary and ordinaryStackKey(key, itemID) == ordinary)
                    local stack = {quantity = info.stackCount, bag = location.bag, slot = location.slot,
                        generic = genericBags[location.bag] == true, merge = not not merge}
                    item.stacks[#item.stacks + 1] = stack
                    observed = observed + stack.quantity
                end
            end
        end
        if observed > total then return nil, true end
        if observed < total then item.stacks[#item.stacks + 1] = {quantity = total - observed} end
        item.verified = observed == total
        items[itemID] = item
    end
    return {freeSlots = free, specialtySlots = specialtySlots, items = items}, true
end

do
    local function moveContext()
        local mover = _G.FluxItemMover
        if FC.target ~= "forever" or combat() or shown(_G.TradeFrame) or shown(_G.MailFrame)
            or shown(_G.AuctionHouseFrame) or shown(_G.BankFrame) or shown(_G.GuildBankFrame)
            or shown(_G.VoidStorageFrame) or call(mover, "IsRunning") or call(mover, "IsActionActive")
            or type(GetCursorInfo) ~= "function" or type(ClearCursor) ~= "function" then return end
        local ok, cursor = pcall(GetCursorInfo)
        if not ok or not publicValue(cursor) or cursor ~= nil then return end
        local owner, inventory, container = craftAcquisitionProvider()
        if owner and call(inventory, "IsReliable") == true and type(container.PickupItem) == "function" then
            return owner, inventory, container
        end
    end

    local function reagentMoveItems(taskOrInputs)
        if type(taskOrInputs) ~= "table" then return {}, {} end
        local ids, kinds = {}, {}
        for _, line in ipairs(taskOrInputs.inputs or taskOrInputs) do
            local itemID = type(line) == "table" and line.itemID
            if wholeCount(itemID, 1) and not kinds[itemID] then ids[#ids + 1], kinds[itemID] = itemID, true end
        end
        local output = taskOrInputs.outputItemID
        if wholeCount(output, 1) and not kinds[output] then ids[#ids + 1], kinds[output] = output, "output" end
        return ids, kinds
    end

    local function collectPackingLocations(inventory, container, generic, specialty, ids, kinds)
        if type(inventory.ForEachLocation) ~= "function" then return end
        local locations, normalItems, scannedBags = {}, {}, {}
        local function collect(loc)
            if type(loc) ~= "table" or loc.region ~= "bags" or not wholeCount(loc.bag, 0)
                or not wholeCount(loc.slot, 1) or not wholeCount(loc.itemID, 1) then return end
            if not generic[loc.bag] and not (specialty[loc.bag] and specialty[loc.bag].classified) then return end
            scannedBags[loc.bag] = true
            if generic[loc.bag] then normalItems[loc.itemID] = true end
            local rows = locations[loc.itemID]
            if not rows then rows = {}; locations[loc.itemID] = rows end
            rows[#rows + 1] = loc
        end
        if not pcall(inventory.ForEachLocation, collect, carriedOnly) then return end

        -- The inventory walker can skip the dedicated reagent bag. Read it
        -- once so an opted move can still use existing partial stacks there.
        for bag, facts in pairs(specialty) do
            if facts.classified and facts.reagentBag and not scannedBags[bag] then
                local slots = call(container, "GetNumSlots", bag)
                for slot = 1, wholeCount(slots, 1) and slots or 0 do
                    local itemID
                    if type(container.GetItemID) == "function" then
                        itemID = call(container, "GetItemID", bag, slot)
                    else
                        local info = call(container, "GetItemInfo", bag, slot)
                        if type(info) == "table" then itemID = info.itemID end
                    end
                    if wholeCount(itemID, 1) and (normalItems[itemID] or kinds[itemID]) then
                        collect({region = "bags", bag = bag, slot = slot, itemID = itemID})
                    end
                end
            end
        end
        local fallback = {}
        for itemID in pairs(normalItems) do
            if not kinds[itemID] then fallback[#fallback + 1] = itemID end
        end
        table.sort(fallback)
        for _, itemID in ipairs(fallback) do ids[#ids + 1], kinds[itemID] = itemID, "carried" end
        return locations
    end

    local function readMoveSlot(container, bag, slot)
        local info, empty = call(container, "GetItemInfo", bag, slot)
        if not publicValue(info) then return end
        if type(info) == "table" and publicValue(info.isLocked) and info.isLocked == false
            and wholeCount(info.itemID, 1) and wholeCount(info.stackCount, 1) then
            local link = itemLinkKey(info.hyperlink) or itemLinkKey(info.link)
                or itemLinkKey(call(container, "GetItemLink", bag, slot))
            if link then return info, false, link end
        elseif info == nil and publicValue(empty) and empty == true then
            return nil, true
        end
    end

    local function canMergeReagent(source, target, link, targetLink, maxStack)
        return target and target.itemID == source.itemID and link == targetLink
            and publicValue(source.isBound) and publicValue(target.isBound) and source.isBound == target.isBound
            and target.stackCount + source.stackCount <= maxStack
    end

    local function reagentMove(source, from, link, targetBag, targetSlot, targetQuantity)
        return {itemID = source.itemID, quantity = source.stackCount, link = link,
            sourceBag = from.bag, sourceSlot = from.slot, targetBag = targetBag, targetSlot = targetSlot,
            targetQuantity = targetQuantity}
    end

    function Clients.FindCraftReagentMove(taskOrInputs)
        local owner, inventory, container = moveContext()
        if not owner then return nil, "blocked" end
        local specialty, emptySlots = {}, {}
        local _, generic = outputBagSlots(owner, nil, true, specialty)
        local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        local getFamily = C_Item and C_Item.GetItemFamily or GetItemFamily
        local band = bit and bit.band or bit32 and bit32.band
        if not generic or not next(specialty) or not getInfo then return nil, "unavailable" end
        local emptyCandidate, unsettled
        local ids, kinds = reagentMoveItems(taskOrInputs)
        local explicit = #ids
        local includeCarried = type(taskOrInputs) == "table" and taskOrInputs.includeCarriedReagents == true
        local indexed = includeCarried and collectPackingLocations(inventory, container, generic, specialty, ids, kinds)
        for index, itemID in ipairs(ids) do
            if index == explicit + 1 and emptyCandidate then break end
            local _, _, _, _, _, _, _, stackSize, _, _, _, itemClass, _, _, _, _, craftingReagent = getInfo(itemID)
            local qualified = kinds[itemID] == true or publicValue(craftingReagent) and craftingReagent == true
            local family = qualified and getFamily and getFamily(itemID)
            local compatible, compatibleBags = {}, {}
            for bag, facts in pairs(specialty) do
                if qualified and facts.classified and acceptsSpecialtyItem(facts.reagentBag, facts.family, family,
                        itemClass, craftingReagent, band) then
                    compatible[bag] = true
                    compatibleBags[#compatibleBags + 1] = bag
                end
            end
            if #compatibleBags > 0 then
                local maxStack = call(C_Item, "GetItemMaxStackSizeByID", itemID)
                if not wholeCount(maxStack, 1) then maxStack = wholeCount(stackSize, 1) and stackSize or 1 end
                table.sort(compatibleBags)
                local sources, targets = {}, {}
                local locations = indexed and (indexed[itemID] or {}) or call(inventory, "Find", itemID, carriedOnly)
                for _, loc in ipairs(type(locations) == "table" and locations or {}) do
                    if loc.region == "bags" and wholeCount(loc.bag, 0) and wholeCount(loc.slot, 1) then
                        if generic[loc.bag] then sources[#sources + 1] = loc
                        elseif compatible[loc.bag] then
                            local target, empty, link = readMoveSlot(container, loc.bag, loc.slot)
                            if not target and not empty then unsettled = true end
                            if target and target.itemID == itemID and target.stackCount < maxStack then
                                targets[#targets + 1] = {bag = loc.bag, slot = loc.slot, info = target, link = link}
                            end
                        end
                    end
                end
                for _, from in ipairs(sources) do
                    local source, empty, link = readMoveSlot(container, from.bag, from.slot)
                    if not source and not empty then unsettled = true end
                    if source and source.itemID == itemID and source.stackCount <= maxStack then
                        for _, to in ipairs(targets) do
                            if canMergeReagent(source, to.info, link, to.link, maxStack) then
                                return reagentMove(source, from, link, to.bag, to.slot, to.info.stackCount)
                            end
                        end
                        if not emptyCandidate or source.stackCount < emptyCandidate.quantity then
                            for _, bag in ipairs(compatibleBags) do
                                if specialty[bag].free > 0 and emptySlots[bag] == nil then
                                    emptySlots[bag] = false
                                    local slotCount = call(container, "GetNumSlots", bag)
                                    for slot = 1, wholeCount(slotCount, 1) and slotCount or 0 do
                                        local _, empty = readMoveSlot(container, bag, slot)
                                        if empty then emptySlots[bag] = slot; break end
                                    end
                                    if not emptySlots[bag] then unsettled = true end
                                end
                                if emptySlots[bag] then
                                    emptyCandidate = reagentMove(source, from, link, bag, emptySlots[bag], 0)
                                    break
                                end
                            end
                        end
                    end
                end
            end
        end
        if emptyCandidate then return emptyCandidate end
        return nil, unsettled and "blocked" or "unavailable"
    end

    function Clients.ConfirmCraftReagentMove(move)
        if type(move) ~= "table" then return false end
        local owner = _G.Flux
        local container = owner and owner.Container
        if not container then return false end
        local source, empty = readMoveSlot(container, move.sourceBag, move.sourceSlot)
        local target, _, targetLink = readMoveSlot(container, move.targetBag, move.targetSlot)
        if empty and target and target.itemID == move.itemID and targetLink == move.link
            and target.stackCount == move.targetQuantity + move.quantity then return true end
        if source and source.itemID ~= move.itemID or target and (target.itemID ~= move.itemID or targetLink ~= move.link) then
            return false
        end
    end

    function Clients.MoveCraftReagentStack(taskOrInputs, move)
        if not move then
            local reason
            move, reason = Clients.FindCraftReagentMove(taskOrInputs)
            if not move then return reason end
        end
        local owner, _, container = moveContext()
        if not owner then return "blocked" end
        local _, kinds = reagentMoveItems(taskOrInputs)
        local kind = kinds[move.itemID]
        if not kind and type(taskOrInputs) == "table" and taskOrInputs.includeCarriedReagents == true then kind = "carried" end
        if not kind then return "blocked" end
        local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        if kind ~= true then
            local reagent = getInfo and select(17, getInfo(move.itemID))
            if not publicValue(reagent) or reagent ~= true then return "blocked" end
        end
        local _, generic, compatible = outputBagSlots(owner, move.itemID, true)
        if not generic or not compatible or not generic[move.sourceBag] or generic[move.targetBag]
            or not compatible[move.targetBag] then return "blocked" end
        local source, _, link = readMoveSlot(container, move.sourceBag, move.sourceSlot)
        if not source or source.itemID ~= move.itemID or source.stackCount ~= move.quantity or link ~= move.link then
            return "blocked"
        end
        local maxStack = call(C_Item, "GetItemMaxStackSizeByID", move.itemID)
        if not wholeCount(maxStack, 1) then maxStack = getInfo and select(8, getInfo(move.itemID)) end
        local function targetStillFits()
            local target, empty, targetLink = readMoveSlot(container, move.targetBag, move.targetSlot)
            if move.targetQuantity == 0 then return empty end
            return target and target.stackCount == move.targetQuantity
                and canMergeReagent(source, target, link, targetLink, maxStack)
        end
        if not wholeCount(maxStack, source.stackCount) or not targetStillFits() then return "blocked" end

        call(container, "PickupItem", move.sourceBag, move.sourceSlot)
        local ok, cursor, cursorID = pcall(GetCursorInfo)
        if not ok or not publicValue(cursor) or cursor ~= "item" or not publicValue(cursorID) or cursorID ~= move.itemID then
            return "blocked"
        end
        if not targetStillFits() then
            pcall(ClearCursor)
            return "blocked"
        end
        call(container, "PickupItem", move.targetBag, move.targetSlot)
        ok, cursor, cursorID = pcall(GetCursorInfo)
        if not ok or not publicValue(cursor) or cursor ~= nil then
            -- Restore only the item this operation itself picked up.
            if ok and publicValue(cursor) and cursor == "item" and publicValue(cursorID) and cursorID == move.itemID then
                pcall(ClearCursor)
            end
            return "blocked"
        end
        local confirmed = Clients.ConfirmCraftReagentMove(move)
        if confirmed then return "moved", move end
        if confirmed == nil then return "pending", move end
        return "blocked"
    end
end

local function depletionThresholds(stacks, total)
    -- Budget for the other bags to be used first, then the largest eligible
    -- stacks. This gives the latest slot releases in a stack-at-a-time craft.
    table.sort(stacks, function(a, b) return a > b end)
    local threshold = total
    for _, count in ipairs(stacks) do threshold = threshold - count end
    for index, count in ipairs(stacks) do
        threshold = threshold + count
        stacks[index] = threshold
    end
    return stacks
end

local function craftInputRates(task)
    if not wholeCount(task.executions, 1) or type(task.inputs) ~= "table" then return end
    local inputs = {}
    for _, line in ipairs(task.inputs) do
        if type(line) ~= "table" or not wholeCount(line.quantity, 1) or not wholeCount(line.itemID, 1) then return end
        local unit = line.quantity / task.executions
        if not wholeCount(unit, 1) then return end
        inputs[line.itemID] = (inputs[line.itemID] or 0) + unit
    end
    return inputs
end

-- The native API does not expose a reagent stack order. Learn it from
-- confirmed crafts, scoped to the exact game build and inventory source.
local observedStackOrder, stackOrderRevision = {}, 0

local function earlierCraftSlot(left, right)
    if left.bag == right.bag then return left.slot < right.slot end
    return left.bag < right.bag
end

local function stackOrderStatus()
    local adapter = FC.InventoryAdapter
    local status = FC.target == "forever" and adapter and adapter.GetStatus and adapter.GetStatus()
    if status and status.reliable then return status end
end

local function sameStackOrderSource(status, previous)
    return previous and status.sourceGeneration == previous.sourceGeneration and status.source == previous.source
end

local function savedStackOrders(create)
    local state = FC.state
    local char, build = state and state.char, state and tonumber(state.clientBuild)
    if type(char) ~= "table" or not build or not state.characterKey then return end
    local saved = char.craftStackOrder
    if type(saved) == "table" and saved.version == 1 and saved.build == build and saved.actor == state.characterKey
        and type(saved.recipes) == "table" then return saved.recipes end
    if create then
        saved = {version = 1, build = build, actor = state.characterKey, recipes = {}}
        char.craftStackOrder = saved
        return saved.recipes
    end
end

local function stackOrderEntry(task)
    local saved = savedStackOrders()
    local previous = saved and saved[task.recipeId] or observedStackOrder[task.recipeId]
    if type(previous) == "table" and previous.recipeRevision == task.recipeRevision
        and type(previous.items) == "table" then return previous end
end

local function matchingStackOrder(previous, status)
    if previous and status.source == previous.source
        and (previous.sourceGeneration == nil or sameStackOrderSource(status, previous)) then
        return previous.items, previous.normalPrefix
    end
end

function Clients.GetObservedCraftStackOrder(task)
    local previous = stackOrderEntry(task)
    local status = previous and stackOrderStatus()
    if status then
        local order = matchingStackOrder(previous, status)
        return order
    end
end

function Clients.GetConfirmedCraftStackPrefix(task)
    local previous = stackOrderEntry(task)
    local status = previous and stackOrderStatus()
    if status then
        local _, prefix = matchingStackOrder(previous, status)
        if type(prefix) == "table" then return prefix end
    end
end

function Clients.GetCraftStackOrderRevision()
    return stackOrderRevision
end

local function positionedCraftStacks(owner, itemID)
    local inv = owner and owner.Inventory
    local total = call(inv, "GetLiveCount", itemID, carriedOnly)
    local locations = call(inv, "Find", itemID, carriedOnly)
    if not wholeCount(total, 0) then return end
    if type(locations) ~= "table" then
        if total == 0 then return {}, 0 end
        return
    end
    local stacks, seen, units = {}, {}, 0
    for _, location in ipairs(locations) do
        local info = liveStack(owner, location, itemID)
        if info then
            local key = location.bag .. ":" .. location.slot
            if not seen[key] then
                seen[key] = true
                stacks[#stacks + 1] = {quantity = info.stackCount, bag = location.bag, slot = location.slot}
                units = units + info.stackCount
            end
        end
    end
    if units ~= total then return end
    table.sort(stacks, earlierCraftSlot)
    return stacks, total
end

function Clients.CaptureCraftStackOrder(task, live, batch)
    if not wholeCount(task.recipeId, 1) or live.kind ~= "forever" or live.uncappedYield or live.singleResult
        or (live.maxYield or task.yield) ~= task.yield or live.outputVariantKey or live.qualityID
        or live.recipeLevel or live.info and live.info.supportsCraftingStats then return end
    local status = stackOrderStatus()
    if not status then return end
    local learned, prefix = matchingStackOrder(stackOrderEntry(task), status)
    local inputs = craftInputRates(task)
    local owner = _G.Flux
    if not inputs or inputs[task.outputItemID] or not owner or not owner.Container then return end
    local _, generic = outputBagSlots(owner, nil, true)
    local sampleNext = math.huge
    local hasLaterCraft = (task.remainingExecutions or task.executions or 0) > batch
    local facts = {}
    for itemID, rate in pairs(inputs) do
        local stacks, total = positionedCraftStacks(owner, itemID)
        if stacks and #stacks > 1 then
            local largest, normalCount, normalUnits = 0, 0, 0
            for _, stack in ipairs(stacks) do
                if generic and generic[stack.bag] then
                    normalUnits, normalCount = normalUnits + stack.quantity, normalCount + 1
                    largest = math.max(largest, stack.quantity)
                end
            end
            local mixed = normalUnits > 0 and normalUnits < total
            if mixed or hasLaterCraft or learned and next(learned) or prefix and next(prefix) then
                local fact = {stacks = stacks, total = total, rate = rate}
                if mixed then
                    fact.normalUnits, fact.normalCount = normalUnits, normalCount
                    fact.firstSample = math.ceil(largest / rate)
                    fact.lastSample = math.floor(normalUnits / rate)
                    fact.nextSample = fact.firstSample
                    if fact.nextSample < batch then sampleNext = math.min(sampleNext, fact.nextSample) end
                end
                facts[itemID] = fact
            end
        end
    end
    if next(facts) then return {status = status, items = facts, generic = generic, nextSample = sampleNext} end
end

local function confirmNormalPrefix(before, remaining, generic, consumed)
    local nextStack, normalUnits, normalCount = 1, 0, 0
    for _, stack in ipairs(before.stacks) do
        local current = remaining[nextStack]
        if current and current.bag == stack.bag and current.slot == stack.slot then
            if current.quantity > stack.quantity then return end
            nextStack = nextStack + 1
            if generic[stack.bag] then
                normalUnits, normalCount = normalUnits + current.quantity, normalCount + 1
            end
        end
    end
    if nextStack <= #remaining then return end
    local emptied = before.normalCount - normalCount
    return emptied, consumed > before.normalUnits - normalUnits
end

function Clients.ObserveCraftStackPrefix(capture, executions)
    if not capture or executions < (capture.nextSample or math.huge) then return end
    local status = stackOrderStatus()
    if not status or not sameStackOrderSource(status, capture.status) then return end
    local nextSample = math.huge
    for itemID, before in pairs(capture.items) do
        if before.nextSample and executions >= before.nextSample then
            local remaining, total = positionedCraftStacks(_G.Flux, itemID)
            local consumed = executions * before.rate
            if remaining and total == before.total - consumed then
                local emptied, specialtyUsed = confirmNormalPrefix(before, remaining, capture.generic, consumed)
                if emptied and not specialtyUsed then before.normalWitness = emptied end
                if emptied and specialtyUsed then before.specialtyWitness = emptied end
            end
            -- Inspect at most the first full stack and the end of the normal stock.
            before.nextSample = executions < before.lastSample and before.lastSample or nil
        end
        if before.nextSample then nextSample = math.min(nextSample, before.nextSample) end
    end
    capture.nextSample = nextSample
end

function Clients.ConfirmCraftStackOrder(task, capture, executions)
    if not capture or not wholeCount(executions, 1) then return end
    local status = stackOrderStatus()
    if not status then return "pending" end
    if not sameStackOrderSource(status, capture.status) then return end
    local learned, prefix = matchingStackOrder(stackOrderEntry(task), status)
    learned, prefix = learned or {}, type(prefix) == "table" and prefix or {}
    local changed, pending = false, false
    for itemID, before in pairs(capture.items) do
        local consumed = executions * before.rate
        local remaining, total = positionedCraftStacks(_G.Flux, itemID)
        local exact = remaining and total == before.total - consumed
        if exact and before.normalUnits then
            local emptied, specialtyUsed = confirmNormalPrefix(before, remaining, capture.generic, consumed)
            if emptied then
                local known = wholeCount(prefix[itemID], 1) and prefix[itemID] or 0
                local witnessed = math.max(before.normalWitness or 0, not specialtyUsed and emptied or 0)
                local earlySpecialty = before.specialtyWitness or specialtyUsed and emptied
                local confirmed = math.max(witnessed, earlySpecialty and math.min(known, earlySpecialty) or known)
                if confirmed ~= known then
                    prefix[itemID], changed = confirmed > 0 and confirmed or nil, true
                end
            end
        end
        if not exact then
            -- A craft result can settle before the inventory provider
            -- publishes the matching bag state. Retry on that publication.
            if not remaining or status.bagGeneration == capture.status.bagGeneration then
                pending = true
            else
                capture.items[itemID] = nil
            end
        elseif total > 0 then
            capture.items[itemID] = nil
            local spent, nextStack, matches = consumed, 1, true
            for _, stack in ipairs(before.stacks) do
                local used = math.min(spent, stack.quantity)
                spent = spent - used
                if used < stack.quantity then
                    local current = remaining[nextStack]
                    if not current or current.bag ~= stack.bag or current.slot ~= stack.slot
                        or current.quantity ~= stack.quantity - used then
                        matches = false
                        break
                    end
                    nextStack = nextStack + 1
                end
            end
            if not matches or nextStack <= #remaining then
                if learned[itemID] ~= false then learned[itemID], changed = false, true end
            elseif learned[itemID] ~= true then
                local first = before.stacks[1]
                if consumed > first.quantity then
                    learned[itemID], changed = true, true
                elseif consumed < first.quantity then
                    -- A short batch shows where this stack is being drained.
                    -- It does not show which stack will be used afterward.
                    learned[itemID], changed = remaining[1], true
                elseif learned[itemID] then
                    learned[itemID], changed = nil, true
                end
            end
        else
            capture.items[itemID] = nil
        end
    end
    if changed then
        local saved = savedStackOrders(next(learned) ~= nil or next(prefix) ~= nil)
        local store = saved or observedStackOrder
        local entry
        if next(learned) or next(prefix) then
            entry = {source = status.source, recipeRevision = task.recipeRevision, items = learned,
                normalPrefix = next(prefix) and prefix or nil}
            if not saved then entry.sourceGeneration = status.sourceGeneration end
        end
        store[task.recipeId] = entry
        stackOrderRevision = stackOrderRevision + 1
    end
    if pending then return "pending" end
end

local function thresholdsAfterHead(stacks, total, head, opensSlot)
    local thresholds = depletionThresholds(stacks, total - head)
    for index, threshold in ipairs(thresholds) do thresholds[index] = threshold + head end
    if opensSlot then table.insert(thresholds, 1, head) end
    return thresholds
end

local function normalPrefixThresholds(generic, specialty, total, count)
    table.sort(generic, function(left, right) return left > right end)
    local thresholds, spent, normalRemaining = {}, 0, {}
    for index, quantity in ipairs(generic) do
        if index <= count then
            spent = spent + quantity
            thresholds[#thresholds + 1] = spent
        else
            normalRemaining[#normalRemaining + 1] = quantity
            specialty[#specialty + 1] = quantity
        end
    end
    local function append(stacks)
        local result = {}
        for index, threshold in ipairs(thresholds) do result[index] = threshold end
        for _, threshold in ipairs(depletionThresholds(stacks, total - spent)) do
            result[#result + 1] = threshold + spent
        end
        return result
    end
    return append(specialty), append(normalRemaining)
end

local function observedReagentSlots(owner, compatibleBags, genericBags, task, drainStacks, useObservedOrder)
    if not owner.Inventory or call(owner.Inventory, "IsReliable") == false then return end
    local inputs = craftInputRates(task)
    if not inputs then return end
    local observed, materialLimit = {}, math.huge
    local order = drainStacks and useObservedOrder and Clients.GetObservedCraftStackOrder(task)
    local confirmedPrefix = drainStacks and Clients.GetConfirmedCraftStackPrefix(task)
    for itemID, perExecution in pairs(inputs) do
        local total = call(owner.Inventory, "GetLiveCount", itemID, carriedOnly)
        local stacks = call(owner.Inventory, "Find", itemID, carriedOnly)
        if not wholeCount(total, 0) or type(stacks) ~= "table" then return end
        local slots, genericSlots, units, seen = 0, 0, 0, {}
        local compatible, generic = drainStacks and {}, drainStacks and {}
        local prefix = confirmedPrefix and confirmedPrefix[itemID]
        local prefixSpecialty = wholeCount(prefix, 1) and {} or nil
        local evidence = not prefixSpecialty and order and order[itemID]
        local positioned = evidence == true and {}
        local expectedHead = type(evidence) == "table" and evidence
        local head
        for _, location in ipairs(stacks) do
            local record = liveStack(owner, location, itemID)
            if record then
                local identity = location.bag .. ":" .. location.slot
                if not seen[identity] then
                    seen[identity] = true
                    units = units + record.stackCount
                    if positioned then
                        positioned[#positioned + 1] = {bag = location.bag, slot = location.slot, quantity = record.stackCount}
                    end
                    local isHead = expectedHead and location.bag == expectedHead.bag and location.slot == expectedHead.slot
                        and record.stackCount == expectedHead.quantity
                    if isHead then head = expectedHead end
                    if compatibleBags[location.bag] then
                        slots = slots + 1
                        if compatible and not isHead then compatible[#compatible + 1] = record.stackCount end
                        if genericBags[location.bag] then
                            genericSlots = genericSlots + 1
                            if generic and not isHead then generic[#generic + 1] = record.stackCount end
                        elseif prefixSpecialty then
                            prefixSpecialty[#prefixSpecialty + 1] = record.stackCount
                        end
                    end
                end
            end
        end
        if units > total then return end
        local reagent = {total = total, perExecution = perExecution, slots = slots, genericSlots = genericSlots}
        if drainStacks and units == total then
            if prefixSpecialty then
                reagent.compatibleThresholds, reagent.genericThresholds =
                    normalPrefixThresholds(generic, prefixSpecialty, total, prefix)
            elseif positioned then
                table.sort(positioned, earlierCraftSlot)
                local spent = 0
                reagent.compatibleThresholds, reagent.genericThresholds = {}, {}
                for _, stack in ipairs(positioned) do
                    spent = spent + stack.quantity
                    if compatibleBags[stack.bag] then
                        table.insert(reagent.compatibleThresholds, spent)
                        if genericBags[stack.bag] then table.insert(reagent.genericThresholds, spent) end
                    end
                end
            elseif head then
                reagent.compatibleThresholds = thresholdsAfterHead(compatible, total, head.quantity, compatibleBags[head.bag])
                reagent.genericThresholds = thresholdsAfterHead(generic, total, head.quantity, genericBags[head.bag])
            else
                reagent.compatibleThresholds = depletionThresholds(compatible, total)
                reagent.genericThresholds = depletionThresholds(generic, total)
            end
        end
        observed[#observed + 1] = reagent
        materialLimit = math.min(materialLimit, math.floor(total / perExecution))
    end
    return observed, materialLimit, inputs[task.outputItemID] ~= nil
end

local function crossedThresholds(thresholds, spent)
    local first, last = 1, #thresholds
    while first <= last do
        local middle = math.floor((first + last) / 2)
        if thresholds[middle] <= spent then first = middle + 1
        else last = middle - 1 end
    end
    return last
end

local function releasedReagentSlots(reagents, executions)
    local released, generic = 0, 0
    for _, reagent in ipairs(reagents) do
        local spent = executions * reagent.perExecution
        local remaining = reagent.total - spent
        -- An incomplete or locked inventory can only claim a slot when even
        -- spreading the remaining units across every observed stack won't fill it.
        released = released + (reagent.compatibleThresholds and crossedThresholds(reagent.compatibleThresholds, spent)
            or math.max(0, reagent.slots - remaining))
        generic = generic + (reagent.genericThresholds and crossedThresholds(reagent.genericThresholds, spent)
            or math.max(0, reagent.genericSlots - remaining))
    end
    return released, generic
end

function Clients.GetCraftBagCapacity(task, live, batch, estimateSpace, reserveSlots, nativeRequest)
    local maxYield = live.maxYield or task.yield
    if not wholeCount(batch, 1) or not wholeCount(maxYield, 1) then return nil, L.unknownCapacity end
    local canReuseSlots = (live.kind == "classic" or live.kind == "forever")
        and not live.uncappedYield and not live.singleResult and maxYield == task.yield
        and not (live.info and live.info.supportsCraftingStats)
    local reserve = wholeCount(reserveSlots, 1) and reserveSlots or 0
    local verifyOutputStacks = estimateSpace or reserve > 0
    local owner = _G.Flux
    local free, genericBags, compatibleBags, genericFree =
        outputBagSlots(owner, task.outputItemID, verifyOutputStacks or canReuseSlots)
    genericFree = genericFree or 0
    if free == nil then return nil, L.unknownCapacity end
    if live.uncappedYield then
        if estimateSpace then return nil, L.unknownCapacity, nil, genericFree end
        if free == 0 then return nil, L.noCapacity, nil, genericFree end
    end
    if live.uncappedYield or live.singleResult then
        -- Without the number of executions in the result, an aggregate can
        -- be indistinguishable from a single bonus craft.
        batch = 1
    end
    local stackSize = call(C_Item, "GetItemMaxStackSizeByID", task.outputItemID)
    if not stackSize then
        local getItemInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        if getItemInfo then stackSize = select(8, getItemInfo(task.outputItemID)) end
    end
    stackSize = wholeCount(stackSize, 1) and stackSize or 1
    local capacity = free * stackSize
    if not verifyOutputStacks and capacity >= batch * maxYield then
        return batch, nil, nil, genericFree
    end
    local link = itemLinkKey(live.outputLink)
    local exactVariant = live.outputVariantKey or live.qualityID or live.craftingQuality or live.recipeLevel
        or task.outputVariantKey or task.qualityID or task.craftingQuality or task.recipeLevel
    if not link and not exactVariant and stackSize > 1 and (FC.target == "classic" or FC.target == "forever") then
        local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
        local canonical = getInfo and itemLinkKey(select(2, getInfo(task.outputItemID)))
        link = ordinaryStackKey(canonical, task.outputItemID)
    end
    if link and stackSize > 1 then
        local recipePreview = FC.target == "forever" and (live.kind == "forever" or task.recipeId ~= nil)
            and not (live.info and live.info.supportsQualities)
        local ordinary = not exactVariant and ordinaryStackKey(link, task.outputItemID, recipePreview)
        local function matches(candidate)
            return candidate == link or ordinary and ordinaryStackKey(candidate, task.outputItemID) == ordinary
        end
        local stacks = call(owner.Inventory, "Find", task.outputItemID, carriedOnly)
        local canReadSlot = owner.Container and type(owner.Container.GetItemInfo) == "function"
        local counted = {}
        for _, stack in ipairs(type(stacks) == "table" and stacks or {}) do
            -- Only a partial stack can increase verified output room.
            if stack.region == "bags" and not wholeCount(stack.count, stackSize) then
                if canReadSlot and wholeCount(stack.bag, 0) and wholeCount(stack.slot, 1) then
                    local identity = stack.bag .. ":" .. stack.slot
                    local info = not counted[identity] and liveStack(owner, stack, task.outputItemID)
                    if info then
                        local slotLink = itemLinkKey(info.hyperlink) or itemLinkKey(info.link)
                            or itemLinkKey(call(owner.Container, "GetItemLink", stack.bag, stack.slot))
                        if matches(slotLink) then
                            capacity = capacity + math.max(0, stackSize - info.stackCount)
                            counted[identity] = true
                        end
                    end
                elseif not verifyOutputStacks and matches(itemLinkKey(stack.link)) then
                    capacity = capacity + math.max(0, stackSize - (tonumber(stack.count) or stackSize))
                end
            end
        end
    end
    local limited = math.min(batch, math.floor(capacity / maxYield))
    if limited < 1 then return nil, L.noCapacity, nil, genericFree end

    local protected = math.min(reserve, genericFree)
    local reservedLimit = math.min(limited, math.floor((capacity - protected * stackSize) / maxYield))
    local reagents, materialLimit, usesOutput
    if estimateSpace or canReuseSlots
        and (limited < batch or reservedLimit < limited or reserve > 0 and genericFree <= reserve) then
        -- Observed Forever fixed-input crafts consume successive stacks.
        -- Require live slot coverage of the full count for each reagent.
        local drainStacks = canReuseSlots and live.kind == "forever"
        -- A native request can use a witnessed normal-slot prefix. Within a
        -- set of bags it still budgets for the largest stacks to drain first.
        reagents, materialLimit, usesOutput =
            observedReagentSlots(owner, compatibleBags, genericBags, task, drainStacks, not nativeRequest)
    end
    local canExtend = canReuseSlots and reagents and #reagents > 0 and not usesOutput
    if reserve > 0 or estimateSpace and canExtend then
        local nonGenericRoom = capacity - genericFree * stackSize
        local fitting = reservedLimit
        local net = -math.ceil(math.max(0, fitting * maxYield - nonGenericRoom) / stackSize)
        if canExtend then
            local released, genericReleased, usedGeneric = 0, 0, 0
            local preferred, preferredNet
            for executions = 1, math.min(batch, materialLimit) do
                local output = executions * maxYield
                -- A completed prefix can restore reserved slots, but each
                -- individual cast must fit before its own reagents are spent.
                if output > capacity + released * stackSize then break end
                local specialRoom = nonGenericRoom + (released - genericReleased) * stackSize
                usedGeneric = math.max(usedGeneric, math.ceil((output - specialRoom) / stackSize))
                released, genericReleased = releasedReagentSlots(reagents, executions)
                local gain = genericReleased - usedGeneric
                if executions >= fitting and genericFree + gain >= protected then
                    fitting, net = executions, gain
                end
                if estimateSpace and reserve > 0 and gain > 0 then preferred, preferredNet = executions, gain end
            end
            if preferred then fitting, net = preferred, preferredNet end
        end
        if fitting < 1 then return nil, L.noCapacity, nil, genericFree end
        return fitting, nil, net, genericFree
    end

    if canExtend then
        local wanted = math.min(batch, materialLimit)
        while limited < wanted do
            -- Every cast up to this limit fits in the room we can already
            -- prove. Only those casts can release slots for the next group.
            local released = releasedReagentSlots(reagents, limited)
            local reachable = math.min(wanted, math.floor((capacity + released * stackSize) / maxYield))
            if reachable <= limited then break end
            limited = reachable
        end
    end
    local freed
    if estimateSpace and reagents and not usesOutput and limited <= materialLimit then
        local _, genericReleased = releasedReagentSlots(reagents, limited)
        local nonGenericRoom = capacity - genericFree * stackSize
        freed = genericReleased - math.ceil(math.max(0, limited * maxYield - nonGenericRoom) / stackSize)
    end
    return limited, nil, freed, genericFree
end

local function matchingNativeSlots(transaction, slots, planned)
    for index, slot in ipairs(slots) do
        local slotIndex = slot.slotIndex or index
        local line = planned[slotIndex]
        local remaining = line and line.quantity or 0
        -- Blizzard indexes allocations by the schematic's position, while the
        -- serialized dataSlotIndex can be shared by different reagent slots.
        for _, allocation in transaction:EnumerateAllocations(index) do
            local quantity = allocation:GetQuantity()
            if (issecretvalue and issecretvalue(quantity)) or type(quantity) ~= "number"
                or quantity < 0 or quantity % 1 ~= 0 then return false end
            if quantity > 0 then
                local reagent = allocation:GetReagent()
                local itemID = reagent and reagent.itemID
                if not line or (issecretvalue and issecretvalue(itemID))
                    or itemID ~= line.itemID or quantity > remaining then return false end
                remaining = remaining - quantity
            end
        end
        if remaining ~= 0 then return false end
        planned[slotIndex] = nil
    end
    return not next(planned)
end

local function matchingNativeAllocations(transaction, live)
    if not transaction then return false end
    if type(transaction.IsRecraft) == "function" and transaction:IsRecraft() then return false end
    if type(transaction.IsApplyingConcentration) == "function" and transaction:IsApplyingConcentration() then
        return false
    end
    if type(transaction.GetEnchantAllocation) == "function" and transaction:GetEnchantAllocation() then return false end
    local planned = {}
    for _, line in ipairs(live.choice) do planned[line.slotIndex] = line end
    local slots = live.schematic.reagentSlotSchematics
    if type(transaction.EnumerateAllocations) == "function" then
        return matchingNativeSlots(transaction, slots, planned)
    end
    if type(transaction.CreateCraftingReagentInfoTbl) ~= "function" then return false end
    local expected = {}
    for index, slot in ipairs(slots) do
        local slotIndex = slot.slotIndex or index
        if planned[slotIndex] then
            expected[slot.dataSlotIndex or slotIndex] = planned[slotIndex]
        elseif type(transaction.HasAnyAllocations) == "function"
            and transaction:HasAnyAllocations(slotIndex) then
            return false
        end
    end
    local function matchObserved(observed)
        if type(observed) ~= "table" then return false end
        for _, allocation in ipairs(observed) do
            local expectedLine = expected[allocation.dataSlotIndex]
            if not expectedLine or not allocation.reagent or allocation.reagent.itemID ~= expectedLine.itemID
                or allocation.quantity ~= expectedLine.quantity then return false end
            expected[allocation.dataSlotIndex] = nil
        end
        return true
    end
    if not matchObserved(transaction:CreateCraftingReagentInfoTbl()) then return false end
    if type(transaction.CreateReagentInfoTbl) == "function"
        and not matchObserved(transaction:CreateReagentInfoTbl()) then
        return false
    end
    return not next(expected)
end

local function matchingNativeLevel(form, info, recipeLevel)
    local unlocked = info.unlockedRecipeLevel
    if not publicValue(unlocked) or not publicValue(recipeLevel) then return false end
    if recipeLevel == nil then return not wholeCount(unlocked, 2) end
    return wholeCount(unlocked, 2) and wholeCount(recipeLevel, 1) and recipeLevel <= unlocked
        and call(form, "GetCurrentRecipeLevel", form) == recipeLevel
end

resolveLeveledCraft = function(task, recipe)
    local recipeID, recipeLevel = recipe.recipeID, recipe.recipeLevel
    local professionID = tonumber(task.professionId)
    local catalog, modern, output, state = FC.Catalog, FC.CraftOutputModern, FC.CraftOutput, FC.state
    if not (wholeCount(recipeID, 1) and wholeCount(recipeLevel, 1)
        and recipe.id == ("level:%d:%d"):format(recipeID, recipeLevel)
        and wholeCount(task.executions, 1)
        and publicValue(task.nativeRecipeID) and task.nativeRecipeID == recipeID
        and publicValue(task.recipeLevel) and task.recipeLevel == recipeLevel and recipe.professionId == professionID
        and (not recipe.characterKey or recipe.characterKey == state.characterKey)
        and (not task.actorKey or task.actorKey == state.characterKey)
        and (not recipe.build or tostring(recipe.build) == tostring(state.build))) then return nil, L.stalePlan end
    if not (modern and modern.ReadSelectedLeveledOutput and output and output.Resolve
        and professionIdentity(call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeID)) == professionID) then
        return nil, L.stalePlan
    end

    local frame = _G.ProfessionsFrame
    local page = shown(frame) and frame.CraftingPage
    local form = shown(page) and page.SchematicForm
    local info = call(form, "GetRecipeInfo", form)
    if not (publicValue(info) and type(info) == "table" and (not canaccesstable or canaccesstable(info))
        and publicValue(info.recipeID) and info.recipeID == recipeID
        and publicValue(info.supportsQualities) and info.supportsQualities == false
        and publicValue(info.supportsCraftingStats)) then return nil, L.stalePlan end
    if not matchingNativeLevel(form, info, recipeLevel) then return nil, L.selectRecipeLevel:format(recipeLevel) end
    if recipe.supersededByRecipeID or catalog.GetSupersedingRank(info, recipeID) then return nil, L.supersededRank end

    local selected, schematic = modern.ReadSelectedLeveledOutput(recipeID, form)
    local itemID = tonumber(task.outputItemID)
    local link = selected and itemLinkKey(selected.hyperlink)
    if not (selected and selected.recipeID == recipeID and selected.recipeLevel == recipeLevel
        and selected.qualityGuaranteed == true and wholeCount(selected.itemID, 1)
        and type(schematic) == "table" and type(schematic.reagentSlotSchematics) == "table"
        and selected.itemID == itemID and recipe.outputItemID == itemID and link and link == itemLinkKey(recipe.outputLink)) then
        return nil, L.staleYield
    end
    local choices = recipe.reagentChoices
    local choice = type(choices) == "table" and #choices == 1 and choices[1].reagents
    if type(choice) ~= "table" or type(selected.reagents) ~= "table"
        or (task.reagentChoice and not identicalChoice(choice, task.reagentChoice.reagents))
        or not exactInputs(choice, task) or not exactInputs(selected.reagents, task)
        or not matchingNativeAllocations(call(form, "GetTransaction", form), {choice = choice, schematic = schematic}) then
        return nil, L.staleReagents
    end

    local constraints = catalog.ReadConstraints(recipeID)
    local allowed, reason = constraintsAllow(constraints, recipe)
    if not allowed then return nil, reason end
    if publicValue(info.craftable) and info.craftable == false then
        return nil, publicValue(info.disabledReason) and info.disabledReason or L.requirements
    end
    local profile = output.Resolve({recipeID = recipeID, outputItemID = itemID, outputKind = "item",
        professionId = professionID, baseOutputMin = schematic.quantityMin, baseOutputMax = schematic.quantityMax,
        info = info}, {recipeInfo = info, schematic = schematic, skipOperation = true})
    local minimum = profile and profile.outputMin
    local maximum = profile and (profile.possibleOutputMax or profile.outputMax)
    if not wholeCount(minimum, 1) or minimum ~= task.yield or not wholeCount(maximum, minimum) then
        return nil, L.staleYield
    end
    local skillScaled = profile.skillOutput ~= nil
    local uncertainBonus = info.supportsCraftingStats == true and (not profile.source or not profile.bonusKnown)
    return {kind = FC.target, recipe = recipe, recipeID = recipeID, recipeLevel = recipeLevel,
        info = info, schematic = schematic, choice = choice, maxExecutions = constraints.maxExecutions,
        maxYield = maximum, outputLink = selected.hyperlink, outputProfile = profile,
        singleResult = skillScaled or profile.bonusPossible == true or uncertainBonus or maximum > minimum or nil,
        uncappedYield = skillScaled or uncertainBonus or profile.bonusPossible == true and not profile.possibleOutputMax or nil}
end

resolveQualityCraft = function(task, recipe)
    local recipeID, qualityID, rank = recipe.recipeID, recipe.qualityID, recipe.craftingQuality
    local itemID, professionID = task.outputItemID, tonumber(task.professionId)
    local catalog, modern, output, state = FC.Catalog, FC.CraftOutputModern, FC.CraftOutput, FC.state
    local inventory, key = FC.InventoryAdapter, task.outputVariantKey
    if not (wholeCount(recipeID, 1) and wholeCount(qualityID, 1) and wholeCount(rank, 1)
        and recipe.id == ("quality:%d:%d"):format(recipeID, qualityID) and wholeCount(itemID, 1)
        and wholeCount(task.executions, 1) and task.nativeRecipeID == recipeID and task.qualityID == qualityID
        and task.craftingQuality == rank and recipe.recipeLevel == nil and task.recipeLevel == nil
        and recipe.outputItemID == itemID and recipe.professionId == professionID
        and (not recipe.characterKey or recipe.characterKey == state.characterKey)
        and (not task.actorKey or task.actorKey == state.characterKey)
        and (not recipe.build or tostring(recipe.build) == tostring(state.build))
        and publicValue(key) and type(key) == "string" and inventory and inventory.CraftVariantKey
        and inventory.CraftVariantKey(itemID, recipe.outputLink) == key and modern and modern.ReadSelectedOutput
        and output and output.Resolve
        and professionIdentity(call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeID)) == professionID) then
        return nil, L.stalePlan
    end

    local frame = _G.ProfessionsFrame
    local page = shown(frame) and frame.CraftingPage
    local form = shown(page) and page.SchematicForm
    local info = call(form, "GetRecipeInfo", form)
    if not (publicValue(info) and type(info) == "table" and (not canaccesstable or canaccesstable(info))
        and publicValue(info.recipeID) and info.recipeID == recipeID
        and publicValue(info.supportsQualities) and info.supportsQualities == true
        and matchingNativeLevel(form, info)) then return nil, L.stalePlan end
    if recipe.supersededByRecipeID or catalog.GetSupersedingRank(info, recipeID) then return nil, L.supersededRank end

    local selected, operation, modified, schematic = modern.ReadSelectedOutput(recipeID, form)
    if not (selected and selected.recipeID == recipeID and selected.itemID == itemID and selected.qualityID == qualityID
        and selected.craftingQuality == rank and selected.qualityGuaranteed == true and selected.applyConcentration == false
        and operation and publicValue(operation.guaranteedCraftingQualityID)
        and operation.guaranteedCraftingQualityID == qualityID
        and inventory.CraftVariantKey(itemID, selected.hyperlink) == key) then return nil, L.staleYield end

    local choices = recipe.reagentChoices
    local choice = type(choices) == "table" and #choices == 1 and choices[1].reagents
    local selectedChoice = selected.reagentChoice and selected.reagentChoice.reagents
    if type(schematic) ~= "table" or form.recipeSchematic ~= schematic or type(schematic.reagentSlotSchematics) ~= "table"
        or type(choice) ~= "table" or not task.reagentChoice or not identicalChoice(choice, task.reagentChoice.reagents)
        or not identicalChoice(choice, selectedChoice) or not exactInputs(choice, task) then
        return nil, L.staleReagents
    end

    local constraints = catalog.ReadConstraints(recipeID)
    local allowed, reason = constraintsAllow(constraints, recipe)
    if not allowed then return nil, reason end
    if publicValue(info.craftable) and info.craftable == false then
        return nil, publicValue(info.disabledReason) and info.disabledReason or L.requirements
    end
    local profile = output.Resolve({recipeID = recipeID, outputItemID = itemID, outputKind = "item",
        professionId = professionID, baseOutputMin = schematic.quantityMin, baseOutputMax = schematic.quantityMax,
        info = info}, {recipeInfo = info, schematic = schematic, operationInfo = operation, craftingReagents = modified,
        applyConcentration = false})
    local minimum = profile and profile.outputMin
    local maximum = profile and (profile.possibleOutputMax or profile.outputMax)
    if not wholeCount(minimum, 1) or minimum ~= task.yield or not wholeCount(maximum, minimum) then
        return nil, L.staleYield
    end
    local uncertainBonus = info.supportsCraftingStats == true and (not profile.source or not profile.bonusKnown)
    return {kind = FC.target, recipe = recipe, recipeID = recipeID, qualityID = qualityID, craftingQuality = rank,
        outputVariantKey = key, info = info, schematic = schematic, choice = choice, maxExecutions = constraints.maxExecutions,
        maxYield = maximum, outputLink = selected.hyperlink, outputProfile = profile, singleResult = true,
        uncappedYield = profile.skillOutput ~= nil or uncertainBonus
            or profile.bonusPossible == true and not profile.possibleOutputMax or nil}
end

function Clients.CancelNativeCraft()
    armedCraft = nil
end

local function observedCraft(page, recipeID, count, recipeLevel)
    local request = armedCraft
    if not request or request.page ~= page then return end
    armedCraft = nil
    local form = page.SchematicForm
    local selected = form and form:GetRecipeInfo()
    if (issecretvalue and (issecretvalue(recipeID) or issecretvalue(count) or issecretvalue(recipeLevel)))
        or recipeID ~= request.live.recipeID or not selected or selected.recipeID ~= recipeID
        or Clients.CurrentProfessionID() ~= tonumber(request.task.professionId) then
        request.onAttempt(nil, L.sessionChanged)
        return
    end
    if request.free and count == 0 then count = 1 end
    local expectedLevel = request.live.recipeLevel
    if type(count) ~= "number" or count < 1 or count > request.batch or count % 1 ~= 0
        or (not expectedLevel and recipeLevel and recipeLevel ~= 0 and recipeLevel ~= 1) then
        request.onAttempt(nil, L.changedAmount)
        return
    end
    if expectedLevel and (not request.enteredLevel or recipeLevel ~= expectedLevel
        or not matchingNativeLevel(form, selected, expectedLevel)) then
        request.onAttempt(nil, FC.L.catalog.levelVariant)
        return
    end
    local exactQuality = request.live.qualityID ~= nil
    if exactQuality then
        local mismatch = (not request.enteredQuality or not matchingNativeLevel(form, selected))
            and (request.qualityProblem or L.staleYield) or nil
        request.onAttempt(count, mismatch)
        return
    end
    if not matchingNativeAllocations(form:GetTransaction(), request.live) then
        request.onAttempt(nil, L.staleReagents)
        return
    end
    request.onAttempt(count)
end

local function observeCraftEntry(page, isCrafting)
    local request = armedCraft
    if isCrafting ~= true or not request or request.page ~= page then return end
    if request.live.recipeLevel then
        local form = page.SchematicForm
        local info = call(form, "GetRecipeInfo", form)
        request.enteredLevel = info and publicValue(info.recipeID) and info.recipeID == request.live.recipeID
            and matchingNativeLevel(form, info, request.live.recipeLevel)
    elseif request.live.qualityID then
        local current, reason = Clients.RevalidateCraft(request.task, request.live)
        request.enteredQuality = current ~= nil
        request.qualityProblem = not current and (reason or L.staleYield) or nil
        request.onEntry(current, request.qualityProblem)
        return
    end
    if request.onEntry then request.onEntry() end
end

local function modernCraft(task, live, batch, onAttempt, onEntry)
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    if not page or not page.SchematicForm or type(page.CreateInternal) ~= "function"
        or type(hooksecurefunc) ~= "function" then return false, L.openPage end
    local currentInfo = call(C_TradeSkillUI, "GetRecipeInfo", live.recipeID)
    if FC.Catalog.GetSupersedingRank(currentInfo, live.recipeID) then return false, L.supersededRank end
    if live.recipeLevel or live.qualityID then
        if type(page.SetOverrideCastBarActive) ~= "function" then return false, L.openPage end
        if live.qualityID then
            if type(onEntry) ~= "function" then return false, L.openPage end
            batch = 1
        end
        local current, reason = dispatchProfile(task, live, batch)
        if not current then return false, reason, "not_submitted" end
        live = current
    end
    if not observedPages[page] then
        -- The pinned native CreateInternal enables its cast bar before submitting.
        -- Observe that entry separately from the final recipe and quantity check.
        if type(page.SetOverrideCastBarActive) == "function" then
            hooksecurefunc(page, "SetOverrideCastBarActive", observeCraftEntry)
        end
        hooksecurefunc(page, "CreateInternal", observedCraft)
        observedPages[page] = true
    end
    local free = #live.choice == 0 and call(C_TradeSkillUI, "HasNoReagentCost", live.recipeID) == true
    batch = math.min(batch, (free or live.info.canCreateMultiple == false) and 1 or 999)
    armedCraft = {page = page, task = task, live = live, batch = batch, free = free,
        onAttempt = onAttempt, onEntry = onEntry}
    return true, nil, "native_click", batch
end

local function positiveCount(value)
    return wholeCount(value, 1)
end

function Clients.ReadNativeCraftRecasts(recipeID, recipeLevel)
    if not usesModernCrafting() then return end
    local frame = _G.ProfessionsFrame
    local page = shown(frame) and frame.CraftingPage
    local form = shown(page) and page.SchematicForm
    local info = form and form.GetRecipeInfo and form:GetRecipeInfo()
    if not info or not positiveCount(info.recipeID) or info.recipeID ~= recipeID
        or info.isRecraft or form.isInspection or form.isRecraft
        or not matchingNativeLevel(form, info, recipeLevel) then return end
    local transaction = form.GetTransaction and form:GetTransaction()
    if not transaction then return end
    local remaining = call(C_TradeSkillUI, "GetRemainingRecasts")
    if (issecretvalue and issecretvalue(remaining)) or type(remaining) ~= "number"
        or remaining < 0 or remaining % 1 ~= 0 then return end
    return remaining, transaction
end

function Clients.PrepareNativeCraftBatch(recipeID, batch, recipeLevel)
    if not usesModernCrafting() or combat() or not positiveCount(recipeID) or not positiveCount(batch) then return end
    local frame = _G.ProfessionsFrame
    local page = shown(frame) and frame.CraftingPage
    local form = shown(page) and page.SchematicForm
    local info = form and form.GetRecipeInfo and form:GetRecipeInfo()
    local create = page and page.CreateButton
    if not info or not positiveCount(info.recipeID) or info.recipeID ~= recipeID
        or info.isRecraft or form.isInspection or form.isRecraft then return end
    if not matchingNativeLevel(form, info, recipeLevel) then return nil, FC.L.catalog.levelVariant end
    if not shown(create) or not create.IsEnabled or not create:IsEnabled() then
        local tooltip = create and create.tooltipText
        if not (issecretvalue and issecretvalue(tooltip)) and type(tooltip) == "string" and tooltip ~= "" then
            return nil, tooltip
        end
        return nil, L.nativeCreateUnavailable
    end
    local request = armedCraft
    if request then
        if request.page ~= page or request.live.recipeID ~= recipeID or request.live.recipeLevel ~= recipeLevel then
            return nil, L.staleReagents
        end
        if request.live.qualityID then
            local current, reason = Clients.RevalidateCraft(request.task, request.live)
            if not current then return nil, reason end
        elseif not matchingNativeAllocations(form:GetTransaction(), request.live) then
            return nil, L.staleReagents
        end
    end
    if info.canCreateMultiple == false or (request and request.free)
        or call(C_TradeSkillUI, "HasNoReagentCost", recipeID) == true then
        return 1
    end
    local cap = page.GetCraftableCount and page:GetCraftableCount()
    local input = page.CreateMultipleInputBox
    if not positiveCount(cap) or not input or not input.IsEnabled or not input:IsEnabled()
        or not input.GetValue or not input.SetValue then return end
    local quantity = math.min(batch, cap, request and request.batch or batch)
    if input:GetValue() ~= quantity then input:SetValue(quantity) end
    if input:GetValue() == quantity then return quantity end
end

function Clients.UsesNativeCraftHandoff()
    return usesModernCrafting()
end

local function ordinaryRecipeInfo(info, recipeID)
    return type(info) == "table" and positiveCount(info.recipeID) and info.recipeID == recipeID and info.learned == true
        and not (info.isRecraft or info.isDummyRecipe or info.isGatheringRecipe or info.isEnchantingRecipe)
        and not positiveCount(info.previousRecipeID) and not positiveCount(info.nextRecipeID)
        and (not positiveCount(info.unlockedRecipeLevel) or info.unlockedRecipeLevel == 1)
end

function Clients.CanDispatchQueuedCraft(live)
    local trade = C_TradeSkillUI
    local recipeTypes = Enum and Enum.TradeskillRecipeType
    local reagentTypes = Enum and Enum.CraftingReagentType
    local dataTypes = Enum and Enum.TradeskillSlotDataType
    local schematic = live and live.schematic
    local slots = schematic and schematic.reagentSlotSchematics
    if FC.target ~= "forever" or not live or live.kind ~= "forever" or live.recipeLevel ~= nil or live.qualityID ~= nil
        or not positiveCount(live.recipeID)
        or not ordinaryRecipeInfo(live.info, live.recipeID) or not trade
        or type(trade.CraftRecipe) ~= "function" or type(trade.GetCraftableCount) ~= "function"
        or not recipeTypes or recipeTypes.Item == nil or not reagentTypes or reagentTypes.Basic == nil
        or not dataTypes or dataTypes.Reagent == nil or not schematic or schematic.isRecraft
        or schematic.recipeType ~= recipeTypes.Item or type(slots) ~= "table"
        or type(live.choice) ~= "table" or #slots == 0 or #slots ~= #live.choice then return false end

    local bySlot = {}
    for _, line in ipairs(live.choice) do
        if not positiveCount(line.slotIndex) or bySlot[line.slotIndex] then return false end
        bySlot[line.slotIndex] = line
    end
    for index, slot in ipairs(slots) do
        local slotIndex = slot.slotIndex or index
        local line = bySlot[slotIndex]
        local reagents = slot.reagents
        local reagent = type(reagents) == "table" and #reagents == 1 and reagents[1]
        if slot.reagentType ~= reagentTypes.Basic or slot.dataSlotType ~= dataTypes.Reagent
            or not line or not reagent or not positiveCount(line.itemID) or line.itemID ~= reagent.itemID
            or not positiveCount(slot.quantityRequired) or line.quantity ~= slot.quantityRequired
            or type(slot.variableQuantities) == "table" and next(slot.variableQuantities) then return false end
        bySlot[slotIndex] = nil
    end
    return not next(bySlot)
end

function Clients.ReadQueuedCraftAvailability(live)
    if not C_TradeSkillUI or type(C_TradeSkillUI.GetCraftableCount) ~= "function" then return end
    local available = call(C_TradeSkillUI, "GetCraftableCount", live.recipeID)
    return positiveCount(available) and available or 0
end

-- Only the queue's physical Process action calls this adapter. The native
-- engine allocates every basic input for these exact, unambiguous recipes.
function Clients.DispatchQueuedCraft(task, live, batch, beforeClick)
    if not Clients.CanDispatchQueuedCraft(live) then return false, L.noCraft, "unsupported" end
    if combat() then return false, L.combat, "not_submitted" end
    local profession, session = Clients.CurrentProfessionID()
    if not task or not profession or profession ~= tonumber(task.professionId)
        or tonumber(task.recipeId) ~= live.recipeID or not positiveCount(batch)
        or type(beforeClick) ~= "function" or armedCraft then return false, L.noSession, "not_submitted" end
    if not exactInputs(live.choice, task) then return false, L.staleReagents, "not_submitted" end
    local trade, recipeID = C_TradeSkillUI, live.recipeID
    local info = call(trade, "GetRecipeInfo", recipeID)
    if not ordinaryRecipeInfo(info, recipeID) then return false, L.stalePlan, "not_submitted" end
    local available = Clients.ReadQueuedCraftAvailability(live)
    if not available or available == 0 then return false, L.nothingAvailable, "not_submitted" end
    local maximum = math.min(batch, available, live.maxExecutions or math.huge,
        info.canCreateMultiple == false and 1 or 999)
    local count, reason = Clients.GetCraftBagCapacity(task, live, maximum, nil, nil, true)
    if not count then return false, reason, "not_submitted" end
    if beforeClick(count) ~= true then return false, L.queueIntent, "not_submitted" end
    local currentProfession, currentSession = Clients.CurrentProfessionID()
    if combat() or profession ~= currentProfession or session ~= currentSession then
        return false, L.sessionChanged, "not_submitted"
    end
    info = call(trade, "GetRecipeInfo", recipeID)
    if not ordinaryRecipeInfo(info, recipeID) or count > 1 and info.canCreateMultiple == false then
        return false, L.stalePlan, "not_submitted"
    end
    available = Clients.ReadQueuedCraftAvailability(live)
    if not available or available < count then
        return false, L.nothingAvailable, "not_submitted"
    end
    local current, outputReason = dispatchProfile(task, live, count)
    if not current then return false, outputReason, "not_submitted" end
    if not Clients.CanDispatchQueuedCraft(current) then return false, L.stalePlan, "not_submitted" end
    currentProfession, currentSession = Clients.CurrentProfessionID()
    if combat() or profession ~= currentProfession or session ~= currentSession then
        return false, L.sessionChanged, "not_submitted"
    end
    -- A rejected or thrown call has entered the native path. The caller must
    -- reconcile it and wait for another player press before any alternative.
    if trade.CraftRecipe(recipeID, count, {}, 0, nil, false) == false then
        return false, L.noSubmission, "attempted"
    end
    return true, nil, count
end

function Clients.ReadClassicTradeSkillAvailability(index)
    if not positiveCount(index) or type(GetTradeSkillInfo) ~= "function" then return end
    local ok, name, kind, count, _, verb = pcall(GetTradeSkillInfo, index)
    if not ok or issecretvalue and (issecretvalue(name) or issecretvalue(kind))
        or type(name) ~= "string" or name == "" or not kind or kind == "header" or kind == "subheader" then return end
    local available
    if not (issecretvalue and issecretvalue(count)) and type(count) == "number" then
        count = math.abs(count)
        if wholeCount(count, 0) then available = math.min(count, 999) end
    end
    return available, verb
end

local requirementErrorFrame, activeRequirementAttempt
local requirementCastEvents = {
    "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
    "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED",
}
local requirementContextEvents = {
    "PLAYER_STARTED_MOVING", "PLAYER_STOPPED_MOVING", "PLAYER_ENTERING_WORLD",
    "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "CRAFT_SHOW", "CRAFT_CLOSE",
    "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED",
    "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED",
}
local requirementTargetEvents = {"CURRENT_SPELL_CAST_CHANGED", "UPDATE_SPELL_TARGET_ITEM_CONTEXT"}

local function spellTargetingState()
    local method = C_Spell and C_Spell.IsSpellTargeting or SpellIsTargeting
    if type(method) ~= "function" then return end
    local ok, targeting = pcall(method)
    if ok and publicValue(targeting) and type(targeting) == "boolean" then return targeting end
end

local function requirementBookIndex(attempt)
    local recipe, owner = attempt.recipe, attempt.owner
    local classic = FC.ClassicProfessions
    if owner and classic and classic.GetActiveOwner and classic.GetActiveOwner() == owner
        and Clients.CurrentProfessionID(nil, owner) == tonumber(recipe.professionId) then
        return FC.Catalog.ResolveLive(recipe)
    end
end

local function runeforgeRequirementUnchanged(attempt)
    local getContext = FC.UI and FC.UI.GetClassicRequirementContext
    local owner, index = attempt.owner, attempt.runeIndex
    return owner == _G.TradeSkillFrame and shown(owner) and owner.selectedSkill == index
        and call(_G, "GetTradeSkillSelectionIndex") == index and requirementBookIndex(attempt) == index
        and attempt.context and getContext and getContext(attempt.recipeID) == attempt.context
end

local function requirementErrorName(attempt, errorType, message)
    if not publicValue(errorType) or not publicValue(message)
        or type(errorType) ~= "number" or type(message) ~= "string" then return end
    local errorName = call(_G, "GetGameMessageInfo", errorType)
    if not publicValue(errorName) then return end
    local spellFailure = errorName == "ERR_SPELL_FAILED_S" or errorType == _G.LE_GAME_ERR_SPELL_FAILED_S
    local totemFailure = errorName == "ERR_SPELL_FAILED_TOTEMS" or errorType == _G.LE_GAME_ERR_SPELL_FAILED_TOTEMS
    if not spellFailure and not totemFailure then return end
    local missing = attempt.messages and attempt.messages[message]
    local focus = missing and spellFailure and not totemFailure and attempt.stationMessages
        and attempt.stationMessages[message]
    return missing, focus or nil
end

local function finishRequirementAttempt(attempt, missing, succeeded)
    if not attempt or activeRequirementAttempt ~= attempt then return end
    activeRequirementAttempt = nil
    if requirementErrorFrame.UnregisterAllEvents then requirementErrorFrame:UnregisterAllEvents()
    else
        requirementErrorFrame:UnregisterEvent("UI_ERROR_MESSAGE")
        if attempt.watchCast then
            for _, event in ipairs(requirementCastEvents) do pcall(requirementErrorFrame.UnregisterEvent, requirementErrorFrame, event) end
            for _, event in ipairs(requirementContextEvents) do pcall(requirementErrorFrame.UnregisterEvent, requirementErrorFrame, event) end
        end
        if attempt.watchRuneforge then
            for _, event in ipairs(requirementTargetEvents) do pcall(requirementErrorFrame.UnregisterEvent, requirementErrorFrame, event) end
        end
    end
    if missing then
        local probe = attempt.stationProbe
        if probe and attempt.rejectedFocus and probe.focusID == attempt.rejectedFocus
            and (not attempt.spell or attempt.spell == probe.spellID) then
            call(FC.Diagnostics, "RecordClassicStation", probe, missing)
        end
        FC:Emit("CLASSIC_REQUIREMENT_ATTEMPT", attempt.recipeID, missing, attempt.context, attempt.rejectedFocus)
    elseif succeeded and attempt.watchRuneforge and runeforgeRequirementUnchanged(attempt) then
        if attempt.stationProbe then call(FC.Diagnostics, "RecordClassicStation", attempt.stationProbe) end
        FC:Emit("CLASSIC_REQUIREMENT_ATTEMPT", attempt.recipeID, nil, attempt.context)
    end
end

local function expireRequirementAttempt(attempt, delay)
    C_Timer.After(delay, function() finishRequirementAttempt(attempt) end)
end

local function requirementBookUnchanged(attempt, event)
    local recipe = attempt.recipe
    local tradeChanged = event == "TRADE_SKILL_CLOSE" or event == "TRADE_SKILL_DATA_SOURCE_CHANGING"
        or event == "TRADE_SKILL_DATA_SOURCE_CHANGED"
    local otherBook = recipe.legacyCraft and tradeChanged or not recipe.legacyCraft and event == "CRAFT_CLOSE"
    return otherBook and requirementBookIndex(attempt) ~= nil
end

local function captureRequirementEvent(_, event, a, b, c, d)
    local attempt = activeRequirementAttempt
    if not attempt then return end
    if event == "UI_ERROR_MESSAGE" then
        if attempt.waitingForWeapon then return end
        local missing, focus = requirementErrorName(attempt, a, b)
        if not missing then return end
        if attempt.missing then
            if attempt.missing ~= missing then finishRequirementAttempt(attempt); return end
            if attempt.rejectedFocus ~= focus then attempt.rejectedFocus = nil end
        else attempt.rejectedFocus = focus end
        attempt.missing = missing
        if not attempt.dispatching and attempt.failed then finishRequirementAttempt(attempt, missing) end
    elseif event == "UNIT_SPELLCAST_SENT" then
        if not publicValue(a) or a ~= "player" then return end
        local spell = publicProfessionID(d)
        local fromWeapon = attempt.waitingForWeapon and spellTargetingState() == true and runeforgeRequirementUnchanged(attempt)
        if not (attempt.dispatching or fromWeapon) or not publicValue(c) or type(c) ~= "string" or c == ""
            or not spell or (attempt.expectedSpell and attempt.expectedSpell ~= spell)
            or (attempt.guid and attempt.guid ~= c) then
            finishRequirementAttempt(attempt)
            return
        end
        attempt.guid, attempt.spell = c, spell
        if fromWeapon then
            attempt.waitingForWeapon = nil
            expireRequirementAttempt(attempt, 60)
        end
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_FAILED_QUIET"
        or event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if not attempt.guid or not (publicValue(a) and publicValue(b) and publicValue(c))
            or a ~= "player" or b ~= attempt.guid or c ~= attempt.spell then return end
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            if attempt.watchRuneforge and attempt.dispatching then attempt.succeeded = true
            else finishRequirementAttempt(attempt, nil, not attempt.failed) end
        elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
            finishRequirementAttempt(attempt)
        else
            attempt.failed = true
            if not attempt.dispatching then
                if attempt.missing then finishRequirementAttempt(attempt, attempt.missing)
                elseif attempt.watchRuneforge then expireRequirementAttempt(attempt, 1) end
            end
        end
    elseif event == "CURRENT_SPELL_CAST_CHANGED" or event == "UPDATE_SPELL_TARGET_ITEM_CONTEXT" then
        if attempt.waitingForWeapon and ((event == "CURRENT_SPELL_CAST_CHANGED" and publicValue(a) and a == true)
            or spellTargetingState() ~= true) then finishRequirementAttempt(attempt) end
    elseif not requirementBookUnchanged(attempt, event) then
        finishRequirementAttempt(attempt)
    end
end

local function callClassicCraft(recipe, requirements, onNativeEntry, action, ...)
    finishRequirementAttempt(activeRequirementAttempt)
    local stationProbe = call(FC.Diagnostics, "CaptureClassicStation", recipe, requirements)
    if stationProbe and type(onNativeEntry) == "function" then pcall(onNativeEntry, stationProbe) end
    local expectedSpell = publicProfessionID(recipe.legacySpellID)
        or publicProfessionID(stationProbe and stationProbe.spellID)
    local errors, stationMessages, unknown
    for _, requirement in ipairs(requirements or {}) do
        expectedSpell = expectedSpell or publicProfessionID(requirement.stationSpellID)
        if requirement.met == nil then
            unknown = true
            for _, key in ipairs({"SPELL_FAILED_REQUIRES_SPELL_FOCUS", "SPELL_FAILED_TOTEMS", "SPELL_FAILED_TOTEM_CATEGORY"}) do
                local format = _G[key]
                local ok, message
                if type(format) == "string" then
                    ok, message = pcall(string.format, format, requirement.name)
                    -- Some native translations use a positional placeholder for the only name.
                    if not ok and format:find("%1$s", 1, true) then
                        ok, message = pcall(string.format, format:gsub("%%1%$s", "%%s"), requirement.name)
                    end
                end
                if ok and message:find(requirement.name, 1, true) then
                    errors = errors or {}
                    local known = errors[message]
                    errors[message] = (known == nil or known == requirement.name) and requirement.name or false
                    local focus = key == "SPELL_FAILED_REQUIRES_SPELL_FOCUS" and publicProfessionID(requirement.stationID)
                    if focus then
                        stationMessages = stationMessages or {}
                        local previous = stationMessages[message]
                        stationMessages[message] = (previous == nil or previous == focus) and focus or false
                    end
                end
            end
        end
    end
    local firstArgument = ...
    local runeIndex = unknown and recipe.nativeRuneforge == true and publicProfessionID(recipe.legacySpellID) and firstArgument
    if (not errors and not runeIndex) or not CreateFrame then return pcall(action, ...) end
    if not requirementErrorFrame then
        requirementErrorFrame = CreateFrame("Frame")
        requirementErrorFrame:SetScript("OnEvent", captureRequirementEvent)
    end
    local context = FC.UI and FC.UI.GetClassicRequirementContext
    local owner = recipe.legacyCraft and _G.CraftFrame or not recipe.legacyCraft and _G.TradeSkillFrame
    local attempt = {messages = errors, stationMessages = stationMessages, recipeID = recipe.id, expectedSpell = expectedSpell,
        context = context and context(recipe.id), recipe = recipe, owner = owner,
        stationProbe = stationProbe, dispatching = true, runeIndex = runeIndex,
        watchCast = C_Timer and C_Timer.After and requirementErrorFrame.RegisterUnitEvent}
    attempt.watchRuneforge = attempt.watchCast and attempt.context and positiveCount(runeIndex)
    local freeCursor = attempt.watchRuneforge and spellTargetingState() == false
    activeRequirementAttempt = attempt
    requirementErrorFrame:RegisterEvent("UI_ERROR_MESSAGE")
    if attempt.watchCast then
        for _, event in ipairs(requirementCastEvents) do pcall(requirementErrorFrame.RegisterUnitEvent, requirementErrorFrame, event, "player") end
        for _, event in ipairs(requirementContextEvents) do pcall(requirementErrorFrame.RegisterEvent, requirementErrorFrame, event) end
    end
    if attempt.watchRuneforge then
        for _, event in ipairs(requirementTargetEvents) do pcall(requirementErrorFrame.RegisterEvent, requirementErrorFrame, event) end
    end
    local ok, accepted = pcall(action, ...)
    local missing
    if activeRequirementAttempt == attempt then
        attempt.dispatching = false
        if attempt.missing or not ok or accepted == false then
            missing = attempt.missing
            finishRequirementAttempt(attempt, missing)
        elseif attempt.succeeded then
            finishRequirementAttempt(attempt, nil, not attempt.failed)
        elseif attempt.guid then
            expireRequirementAttempt(attempt, attempt.watchRuneforge and not attempt.failed and 60 or 1)
        elseif freeCursor and spellTargetingState() == true and runeforgeRequirementUnchanged(attempt) then
            attempt.waitingForWeapon = true
        else
            finishRequirementAttempt(attempt)
        end
    end
    return ok, accepted, missing
end

local function classicCraft(task, live, batch, beforeClick, onNativeEntry)
    local frame, button, input = _G.TradeSkillFrame, _G.TradeSkillCreateButton, _G.TradeSkillInputBox
    if not shown(frame) or not button or not input or type(TradeSkillFrame_SetSelection) ~= "function" then
        return false, L.classicWindow
    end
    local function exactSelection()
        return frame == _G.TradeSkillFrame and frame.selectedSkill == live.index
            and call(_G, "GetTradeSkillSelectionIndex") == live.index and FC.Catalog.MatchLegacyLive(live.recipe, live.index)
    end
    TradeSkillFrame_SetSelection(live.index)
    if not exactSelection() then
        return false, L.classicSelection
    end
    local available = Clients.ReadClassicTradeSkillAvailability(live.index)
    if not button:IsEnabled() or not available or available < 1 then
        return false, L.classicUnavailable
    end
    batch = math.min(batch, available)
    input:SetNumber(batch)
    if input:GetNumber() ~= batch then return false, L.changedAmount end
    if beforeClick(batch) == false then return false, L.queueIntent end
    if combat() then return false, L.combat, "not_submitted" end
    if task.outputKind == "item" then
        local current, reason = dispatchProfile(task, live, batch)
        if not current then return false, reason, "not_submitted" end
    end
    local requirements, requirementBlocker = readClassicRequirements(live.recipe, live.index)
    available = Clients.ReadClassicTradeSkillAvailability(live.index)
    if Clients.CurrentProfessionID() ~= tonumber(task.professionId) or input:GetNumber() ~= batch
        or not button:IsEnabled() or not exactSelection() then
        return false, L.classicSelection, "not_submitted"
    end
    if not available or available < batch then return false, L.classicUnavailable, "not_submitted" end
    if requirementBlocker then return false, requirementBlocker, "not_submitted" end
    local ok, accepted, missing = callClassicCraft(live.recipe, requirements, onNativeEntry, button.Click, button)
    if missing then return false, L.requires:format(missing), "not_submitted" end
    if not ok or accepted == false then return false, L.noSubmission end
    return true, nil, batch
end

function Clients.Craft(task, live, batch, beforeClick, onNativeEntry)
    if combat() then return false, L.combat end
    if not live or batch < 1 or type(beforeClick) ~= "function"
        or Clients.CurrentProfessionID() ~= tonumber(task.professionId) then
        return false, L.noSession
    end
    batch = math.min(batch, live.maxExecutions or math.huge)
    local limited, reason = Clients.GetCraftBagCapacity(task, live, batch, nil, nil, true)
    if not limited then return false, reason end
    if (live.kind == "forever" or live.kind == "retail") and live.kind == FC.target then
        return modernCraft(task, live, limited, beforeClick, onNativeEntry)
    end
    if live.kind == "classic" then return classicCraft(task, live, limited, beforeClick, onNativeEntry) end
    return false, L.noCraft
end

local enchantProfessionID = 333
local tradeRevision = 0
local tradeSession = 0
local activeTrade

local function enchantReason(key, fallback)
    return FC.L.enchanting and FC.L.enchanting[key] or fallback
end

local function describeEnchantTarget(scope, link, slot, bag)
    if not publicValue(link) or type(link) ~= "string" or not itemLinkKey(link) then return end
    local getInfo = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    if type(getInfo) ~= "function" then return end
    local itemID, _, _, equipLoc, icon = getInfo(link)
    if not positiveCount(itemID) or not publicValue(equipLoc) or type(equipLoc) ~= "string" or equipLoc == "" then return end
    local key = table.concat({scope, bag or "", slot, link, scope == "trade" and tradeRevision or ""}, ":")
    return {scope = scope, link = link, itemID = itemID, name = link:match("|h%[(.-)%]|h") or link,
        equipLoc = equipLoc, icon = publicValue(icon) and icon or nil, slot = slot, bag = bag, key = key,
        tradeSession = scope == "trade" and tradeSession or nil}
end

function Clients.GetTradeEnchantTarget()
    if activeTrade == false or not shown(_G.TradeFrame) or type(GetTradeTargetItemLink) ~= "function" then return end
    local slot = _G.TRADE_ENCHANT_SLOT
    if not positiveCount(slot) then return end
    local target = describeEnchantTarget("trade", GetTradeTargetItemLink(slot), slot)
    if target and type(GetTradeTargetItemInfo) == "function" then
        local _, _, _, _, _, enchant = GetTradeTargetItemInfo(slot)
        if publicValue(enchant) and type(enchant) == "string" and enchant ~= "" then
            target.tradeEnchant = enchant
        end
    end
    return target
end

function Clients.SameEnchantTarget(first, second)
    return first and second and publicValue(first.key) and publicValue(second.key)
        and type(first.key) == "string" and first.key == second.key
end

local function enchantItemLocation(scope, slot, bag)
    if not ItemLocation or not positiveCount(slot) then return end
    if scope == "equipment" and type(ItemLocation.CreateFromEquipmentSlot) == "function" then
        return ItemLocation:CreateFromEquipmentSlot(slot)
    elseif scope == "bag" and wholeCount(bag, 0) and type(ItemLocation.CreateFromBagAndSlot) == "function" then
        return ItemLocation:CreateFromBagAndSlot(bag, slot)
    end
end

local function bagCount()
    return wholeCount(_G.NUM_BAG_SLOTS, 0) and _G.NUM_BAG_SLOTS or 4
end

local function ownedEnchantTarget(scope, slot, bag)
    if not positiveCount(slot) then return end
    local link
    if scope == "equipment" then
        if slot > (_G.INVSLOT_LAST_EQUIPPED or 19) or type(GetInventoryItemLink) ~= "function" then return end
        link = GetInventoryItemLink("player", slot)
    elseif scope == "bag" and wholeCount(bag, 0) and bag <= bagCount() then
        local getInfo = C_Container and C_Container.GetContainerItemInfo
        local info = type(getInfo) == "function" and getInfo(bag, slot)
        if publicValue(info) and type(info) == "table" then
            if not publicValue(info.isLocked) or info.isLocked then return end
            link = info.hyperlink
        else
            local getLink = C_Container and C_Container.GetContainerItemLink or GetContainerItemLink
            if type(getLink) ~= "function" then return end
            link = getLink(bag, slot)
        end
    else
        return
    end
    local target = describeEnchantTarget(scope, link, slot, bag)
    if not target then return end

    local location = enchantItemLocation(scope, slot, bag)
    if location and C_Item and type(C_Item.GetItemGUID) == "function" then
        if type(C_Item.DoesItemExist) == "function" and call(C_Item, "DoesItemExist", location) ~= true then return end
        local guid = call(C_Item, "GetItemGUID", location)
        if not publicValue(guid) or type(guid) ~= "string" or guid == "" then return end
        target.guid, target.key = guid, target.key .. ":" .. guid
    end
    return target, location
end

local function enchantCarriedBags(owner)
    local bags = call(owner and owner.Inventory and owner.Inventory.Containers, "GetCarriedBagIDs")
    if type(bags) == "table" then return bags end
    bags = {}
    for bag = 0, bagCount() do bags[#bags + 1] = bag end
    return bags
end

function Clients.GetEnchantTargets()
    local targets = {}
    local trade = Clients.GetTradeEnchantTarget()
    if trade then targets[#targets + 1] = trade end
    for slot = 1, _G.INVSLOT_LAST_EQUIPPED or 19 do
        local target = ownedEnchantTarget("equipment", slot)
        if target then targets[#targets + 1] = target end
    end
    local owner = _G.Flux
    local getNumSlots = owner and owner.Container and owner.Container.GetNumSlots
        or C_Container and C_Container.GetContainerNumSlots or GetContainerNumSlots
    if type(getNumSlots) == "function" then
        for _, bag in ipairs(enchantCarriedBags(owner)) do
            local slots = wholeCount(bag, 0) and bag <= bagCount() and getNumSlots(bag)
            if wholeCount(slots, 0) then
                for slot = 1, slots do
                    local target = ownedEnchantTarget("bag", slot, bag)
                    if target then targets[#targets + 1] = target end
                end
            end
        end
    end
    return targets
end

function Clients.ReadEnchantTarget(target)
    if type(target) ~= "table" then return end
    if target.scope == "trade" then return Clients.GetTradeEnchantTarget() end
    return ownedEnchantTarget(target.scope, target.slot, target.bag)
end

local function verifiedEnchantTarget(target)
    local current, location = Clients.ReadEnchantTarget(target)
    if Clients.SameEnchantTarget(target, current) then return current, location end
end

local function usesModernEnchanting()
    local target = FC.enchantingTarget or FC.target
    return target == "forever" or target == "retail"
end

local function currentEnchantProfession()
    local id, session = Clients.CurrentProfessionID()
    if not usesModernEnchanting() and id == classicOpeners[enchantProfessionID] then id = enchantProfessionID end
    return id, session
end

function Clients.IsEnchantingOpen()
    return currentEnchantProfession() == enchantProfessionID
end

local function learnedEnchanting()
    local opener = classicOpeners[enchantProfessionID]
    for _, profession in ipairs(bookProfessions()) do
        if profession.opensTradeSkill ~= false
            and (profession.id == enchantProfessionID or profession.id == opener or profession.spellID == opener) then
            return profession.id
        end
    end
end

function Clients.CanOpenEnchanting()
    if Clients.IsEnchantingOpen() then return true end
    if usesModernEnchanting() then return learnedEnchanting() ~= nil end
    return classicProfessionSlot(enchantProfessionID, BOOKTYPE_SPELL or "spell") ~= nil
end

function Clients.OpenEnchanting()
    if combat() then return false, L.switchCombat end
    if Clients.IsEnchantingOpen() then return true end
    if (FC.enchantingTarget or FC.target) == "retail" then
        if C_TradeSkillUI and type(C_TradeSkillUI.OpenTradeSkill) == "function" then
            local ok, opened = pcall(C_TradeSkillUI.OpenTradeSkill, enchantProfessionID)
            if ok and opened ~= false then return true end
        end
        return false, L.nativeTab
    end
    return Clients.SwitchProfession(usesModernEnchanting() and learnedEnchanting() or enchantProfessionID)
end

local function enchantCursorFree()
    local spellAPI = C_Spell and C_Spell.IsSpellTargeting or SpellIsTargeting
    local spellTargeting = type(spellAPI) == "function" and spellAPI()
    local holding = type(GetCursorInfo) == "function" and GetCursorInfo()
    local casting = type(UnitCastingInfo) == "function" and UnitCastingInfo("player")
    local channeling = type(UnitChannelInfo) == "function" and UnitChannelInfo("player")
    return publicValue(spellTargeting) and not spellTargeting and publicValue(holding) and not holding
        and publicValue(casting) and not casting and publicValue(channeling) and not channeling
end

function Clients.ClassicVariableCraftReady(recipe, index)
    local catalog, output = FC.Catalog, FC.CraftOutput
    local frame, button, input = _G.TradeSkillFrame, _G.TradeSkillCreateButton, _G.TradeSkillInputBox
    if combat() then return false, L.combat end
    if not (not usesModernCrafting() and catalog and type(recipe) == "table"
        and output and output.IsVariableRecipe and output.IsVariableRecipe(recipe)
        and recipe.legacy and not recipe.legacyCraft and recipe.learned == true
        and recipe.characterKey == FC.state.characterKey and recipe.build == FC.state.build) then
        return false, L.stalePlan
    end
    local workbench, execution = FC.ClassicProfessions, FC.Execution
    if not shown(frame) or not (button and button.IsEnabled and button.Click and input and input.SetNumber and input.GetNumber)
        or type(TradeSkillFrame_SetSelection) ~= "function" then return false, L.classicWindow end
    if (workbench and workbench.GetActiveOwner and workbench.GetActiveOwner() ~= frame)
        or Clients.CurrentProfessionID(nil, frame) ~= tonumber(recipe.professionId) then
        return false, L.waitProfession
    end
    if not enchantCursorFree() or execution and (execution.IsBusy and execution.IsBusy()
        or execution.HasNativeCraftPending and execution.HasNativeCraftPending()) then return false, L.noSession end
    if not positiveCount(index) or frame.selectedSkill ~= index
        or call(_G, "GetTradeSkillSelectionIndex") ~= index or not catalog.MatchLegacyLive(recipe, index) then
        return false, L.classicSelection
    end
    local available = Clients.ReadClassicTradeSkillAvailability(index)
    if not positiveCount(available) or not button:IsEnabled() then return false, L.classicUnavailable end
    local constraints = readClassicConstraints(recipe, index)
    return classicConstraintsAllow(constraints, recipe, index)
end

function Clients.CraftClassicVariable(recipeID, count)
    local catalog = FC.Catalog
    local recipe = catalog and catalog.Get(recipeID)
    if not recipe then return false, L.stalePlan end
    local output = FC.CraftOutput
    if not positiveCount(count) or (count ~= 1 and output and output.IsLocationRecipe and output.IsLocationRecipe(recipe)) then
        return false, L.changedAmount
    end
    local index = catalog.ResolveLive(recipe)
    local ready, reason = Clients.ClassicVariableCraftReady(recipe, index)
    if not ready then return false, reason end
    local ok, message = classicCraft({professionId = recipe.professionId}, {index = index, recipe = recipe}, count, function()
        ready, reason = Clients.ClassicVariableCraftReady(recipe, index)
        return ready
    end)
    return ok, reason or message
end

function Clients.ClassicRuneforgeReady(recipe, index)
    local catalog, workbench, execution = FC.Catalog, FC.ClassicProfessions, FC.Execution
    local frame, button = _G.TradeSkillFrame, _G.TradeSkillCreateButton
    if combat() then return false, L.combat end
    if not (FC.target == "classic" and catalog and recipe and recipe.nativeRuneforge == true
        and recipe.learned == true and recipe.characterKey == FC.state.characterKey and recipe.build == FC.state.build
        and Clients.ProfessionSkillLineID(recipe.professionId, recipe.professionName) == 960) then
        return false, L.stalePlan
    end
    if not (shown(frame) and button and button.IsEnabled and type(DoTradeSkill) == "function") then
        return false, L.classicWindow
    end
    if not enchantCursorFree() or execution and (execution.IsBusy and execution.IsBusy()
        or execution.HasNativeCraftPending and execution.HasNativeCraftPending()) then return false, L.noSession end
    local function exactSelection()
        return (not workbench or workbench.GetActiveOwner() == frame)
            and Clients.CurrentProfessionID(nil, frame) == tonumber(recipe.professionId)
            and positiveCount(index) and frame.selectedSkill == index
            and call(_G, "GetTradeSkillSelectionIndex") == index and catalog.ResolveLive(recipe) == index
    end
    if not exactSelection() then return false, L.classicSelection end
    local _, verb = Clients.ReadClassicTradeSkillAvailability(index)
    if not (publicValue(verb) and type(verb) == "string" and verb ~= "" and button:IsEnabled()) then
        return false, L.classicUnavailable
    end
    local constraints = readClassicConstraints(recipe, index)
    local allowed, reason, requirements = classicConstraintsAllow(constraints, recipe, index)
    if not allowed then return false, reason end
    if not exactSelection() then return false, L.classicSelection end
    return true, nil, requirements
end

function Clients.RuneforgeClassic(recipeID, count)
    if count ~= 1 then return false, L.changedAmount end
    local catalog = FC.Catalog
    local recipe = catalog and catalog.Get(recipeID)
    local index = recipe and catalog.ResolveLive(recipe)
    local ready, reason, requirements = Clients.ClassicRuneforgeReady(recipe, index)
    if not ready then return false, reason end
    -- This cast opens Blizzard's weapon-targeting cursor on the player's press.
    local ok, accepted, missing = callClassicCraft(recipe, requirements, nil, DoTradeSkill, index, 1)
    if missing then return false, L.requires:format(missing) end
    if not ok or accepted == false then return false, L.noSubmission end
    return true
end

local function applyEnchantCursor(target)
    if not target or target.scope == "trade" or combat() then return "native_target" end
    local isTargeting = C_Spell and C_Spell.IsSpellTargeting or SpellIsTargeting
    if type(isTargeting) ~= "function" or type(SpellCanTargetItem) ~= "function" then return "native_target" end
    local targeting, canTarget = isTargeting(), SpellCanTargetItem()
    if not publicValue(targeting) or targeting ~= true or not publicValue(canTarget) or canTarget ~= true
        or not verifiedEnchantTarget(target) then return "native_target" end
    -- Use the same slot actions as Blizzard's item-targeting buttons. This
    -- stays on the initiating player click and requires an active spell cursor.
    local ok
    if target.scope == "equipment" and type(UseInventoryItem) == "function" then
        ok = pcall(UseInventoryItem, target.slot)
    elseif target.scope == "bag" then
        local useItem = C_Container and C_Container.UseContainerItem or UseContainerItem
        if type(useItem) == "function" then ok = pcall(useItem, target.bag, target.slot) end
    end
    targeting = isTargeting()
    if ok and publicValue(targeting) and targeting == false then return "submitted", true end
    return "native_target"
end

local function enchantCanUseReagents(reagents, job)
    if type(reagents) ~= "table" then return false end
    local inventory = FC.InventoryAdapter
    local status = inventory and inventory.GetStatus and inventory.GetStatus()
    if inventory and inventory.GetStatus and (not status or status.reliable ~= true) then return false end
    local countItem = inventory and inventory.Count
        or C_Item and C_Item.GetItemCount or GetItemCount
    local totals = {}
    for _, reagent in ipairs(reagents) do
        if not positiveCount(reagent.itemID) or not positiveCount(reagent.quantity) then return false end
        totals[reagent.itemID] = (totals[reagent.itemID] or 0) + reagent.quantity
    end
    for itemID, quantity in pairs(totals) do
        local count = type(countItem) == "function" and countItem(itemID)
        if not wholeCount(count, 0) then return false end
        if FC.Queue and FC.Queue.AvailableCount then count = FC.Queue.AvailableCount(itemID, count, job) end
        if count < quantity then return false end
    end
    return true
end

Clients.CanUseEnchantReagents = enchantCanUseReagents

local function modernEnchantAllocation(schematic, selected)
    local dataTypes = Enum and Enum.TradeskillSlotDataType
    if not dataTypes or dataTypes.Reagent == nil or dataTypes.ModifiedReagent == nil
        or type(schematic) ~= "table" or type(schematic.reagentSlotSchematics) ~= "table" then return end
    local bySlot, allocations = {}, {}
    for _, line in ipairs(selected) do
        if not positiveCount(line.slotIndex) or bySlot[line.slotIndex] then return end
        bySlot[line.slotIndex] = line
    end
    for index, slot in ipairs(schematic.reagentSlotSchematics) do
        local slotIndex = slot.slotIndex or index
        local line = bySlot[slotIndex]
        if line then
            if slot.dataSlotType == dataTypes.ModifiedReagent then
                if not positiveCount(slot.dataSlotIndex) then return end
                allocations[#allocations + 1] = {reagent = {itemID = line.itemID},
                    dataSlotIndex = slot.dataSlotIndex, quantity = line.quantity}
            elseif slot.dataSlotType ~= dataTypes.Reagent or type(slot.reagents) ~= "table" or #slot.reagents ~= 1 then
                return
            end
            bySlot[slotIndex] = nil
        end
    end
    if not next(bySlot) then return allocations end
end

local function modernEnchant(recipe, target, requested, session, job)
    local catalog = FC.Catalog
    local live, reason = catalog.ReadModernRecipe(recipe.recipeID, enchantProfessionID)
    if not live or not live.enchant or live.blocker then return false, reason or (live and live.blocker) or L.stalePlan end
    if recipe.supersededByRecipeID or live.supersededByRecipeID then return false, L.supersededRank end
    local eligible, problem = constraintsAllow(live.constraints or {}, recipe)
    if not eligible then return false, problem end
    local selected
    for _, choice in ipairs(live.choices or {}) do
        if identicalChoice(requested, choice.reagents) then selected = choice.reagents; break end
    end
    if not selected then return false, L.staleReagents end
    local allocation = modernEnchantAllocation(live.schematic, selected)
    if not allocation then return false, L.staleReagents end
    if not enchantCanUseReagents(selected, job) then return false, enchantReason("missingReagents", L.nothingAvailable) end
    local profession, liveSession = currentEnchantProfession()
    if profession ~= enchantProfessionID or session ~= liveSession or combat() then return false, L.sessionChanged end

    local trade = C_TradeSkillUI
    if not trade then return false, L.noCraft end
    local current, location
    if target then
        current, location = verifiedEnchantTarget(target)
        if not current then return false, enchantReason("targetChanged", L.selectionUnavailable) end
        if current.scope == "trade" then
            if not live.enchantSlots or not live.enchantSlots[current.equipLoc] then
                return false, enchantReason("badTarget", L.selectionUnavailable)
            end
        elseif not location or not current.guid or type(trade.IsEnchantTargetValid) ~= "function"
            or call(trade, "IsEnchantTargetValid", recipe.recipeID, current.guid, allocation) ~= true then
            return false, enchantReason("badTarget", L.selectionUnavailable)
        end
    end
    local enchantID = current and tonumber(itemLinkKey(current.link):match("^item:%d+:(%d+)"))
    if not current or (FC.enchantingTarget or FC.target) == "forever" or current.scope == "trade" or enchantID and enchantID > 0 then
        -- An unallocated enchant starts Blizzard's target cursor.
        if type(trade.CraftRecipe) ~= "function" then return false, L.noCraft end
        local ok, accepted = pcall(trade.CraftRecipe, recipe.recipeID, 1, allocation, 0, nil, false)
        if ok and accepted ~= false then return true, nil, applyEnchantCursor(current) end
        return false, L.noSubmission
    end
    if type(trade.CraftEnchant) ~= "function" then return false, L.noCraft end
    local ok, accepted = pcall(trade.CraftEnchant, recipe.recipeID, 1, allocation, location, false)
    if ok and accepted ~= false then return true, nil, "submitted" end
    return false, L.noSubmission
end

local function legacyEnchant(recipe, target, job)
    local catalog = FC.Catalog
    local index, reason = catalog.ResolveLive(recipe)
    if not positiveCount(index) then return false, reason or L.classicSelection end
    local craft, available, craftButton
    if recipe.legacyCraft then
        craftButton = _G.CraftCreateButton
        if not shown(_G.CraftFrame) or type(GetCraftInfo) ~= "function" or type(GetCraftSelectionIndex) ~= "function"
            or not craftButton or type(craftButton.IsEnabled) ~= "function" then return false, L.classicWindow end
        local _, _, kind = GetCraftInfo(index)
        if not publicValue(kind) or type(kind) ~= "string" or kind == "header" or kind == "subheader" or kind == "used" then
            return false, L.classicUnavailable
        end
        craft = DoCraft
    else
        if not shown(_G.TradeSkillFrame) or type(GetTradeSkillInfo) ~= "function" then return false, L.classicWindow end
        local _, _, count = GetTradeSkillInfo(index)
        craft, available = DoTradeSkill, count
    end
    local constraints = readClassicConstraints(recipe, index)
    local eligible, problem = classicConstraintsAllow(constraints, recipe, index)
    if not eligible then return false, problem end
    if (not craftButton and not positiveCount(available)) or not enchantCanUseReagents(recipe.reagents, job) then
        return false, enchantReason("missingReagents", L.classicUnavailable)
    end
    if type(craft) ~= "function" then return false, L.noCraft end
    if craftButton then
        local selected = call(_G, "GetCraftSelectionIndex")
        if not positiveCount(selected) or selected ~= index then
            if not combat() and type(CraftFrame_SetSelection) == "function" then pcall(CraftFrame_SetSelection, index) end
            selected = call(_G, "GetCraftSelectionIndex")
        end
        if not positiveCount(selected) or selected ~= index or catalog.ResolveLive(recipe) ~= index then
            return false, L.classicSelection
        end
        -- The stock CraftFrame enables this action from reagent counts, even when GetCraftInfo reports zero.
        local enabled = call(craftButton, "IsEnabled", craftButton)
        if not publicValue(enabled) or (enabled ~= true and enabled ~= 1) then return false, L.classicUnavailable end
    end
    local requirements, requirementBlocker = readClassicRequirements(recipe, index)
    if requirementBlocker then return false, requirementBlocker end
    if catalog.ResolveLive(recipe) ~= index or (craftButton and call(_G, "GetCraftSelectionIndex") ~= index) then
        return false, L.classicSelection
    end
    if (target and not verifiedEnchantTarget(target)) or currentEnchantProfession() ~= enchantProfessionID or combat() then
        return false, enchantReason("targetChanged", L.classicSelection)
    end
    requirements = requirements or constraints.requirements
    local ok, accepted, missing
    if recipe.legacyCraft then ok, accepted, missing = callClassicCraft(recipe, requirements, nil, craft, index)
    else ok, accepted, missing = callClassicCraft(recipe, requirements, nil, craft, index, 1) end
    if missing then return false, L.requires:format(missing) end
    if ok and accepted ~= false then return true, nil, applyEnchantCursor(target) end
    return false, L.noSubmission
end

-- Invoked by the Enchant button only. Leaving the target out opens Blizzard's
-- cursor. Revalidate a selected item at the click before using its slot.
function Clients.Enchant(recipe, target, choice, job)
    if combat() then return false, L.combat end
    if not enchantCursorFree() or armedCraft or FC.Execution and FC.Execution.IsBusy and FC.Execution.IsBusy()
        or positiveCount(call(C_TradeSkillUI, "GetRemainingRecasts")) then
        return false, enchantReason("cursorBusy", L.noSession)
    end
    local profession, session = currentEnchantProfession()
    if profession ~= enchantProfessionID then return false, L.waitProfession end
    if type(recipe) ~= "table" or recipe.learned ~= true or recipe.outputKind ~= "enchant"
        or tonumber(recipe.professionId) ~= enchantProfessionID then return false, L.stalePlan end
    local current
    if target ~= nil then
        current = verifiedEnchantTarget(target)
        if not current then return false, enchantReason("targetChanged", L.selectionUnavailable) end
        if not recipe.enchantSlots or not recipe.enchantSlots[current.equipLoc] then
            return false, enchantReason("badTarget", L.selectionUnavailable)
        end
    end
    if usesModernEnchanting() and positiveCount(recipe.recipeID) then
        return modernEnchant(recipe, current, choice and (choice.reagents or choice) or recipe.reagents, session, job)
    end
    return legacyEnchant(recipe, current, job)
end

if type(CreateFrame) == "function" then
    local events = CreateFrame("Frame")
    for _, event in ipairs({"TRADE_SHOW", "TRADE_CLOSED", "TRADE_TARGET_ITEM_CHANGED"}) do
        events:RegisterEvent(event)
    end
    events:SetScript("OnEvent", function(_, event, slot)
        if event == "TRADE_TARGET_ITEM_CHANGED" then
            if publicValue(slot) and slot and slot ~= _G.TRADE_ENCHANT_SLOT then return end
        else
            activeTrade = event == "TRADE_SHOW"
            tradeSession = tradeSession + 1
        end
        tradeRevision = tradeRevision + 1
    end)
end
