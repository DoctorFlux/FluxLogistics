local subscribers, pending = {}, {}

local function widget(parent)
    local object = {parent = parent, shown = true, scripts = {}, text = ""}
    function object:IsShown() return self.shown end
    function object:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function object:GetParent() return self.parent end
    function object:SetShown(shown) self.shown = shown end
    function object:GetText() return self.text end
    function object:SetText(value) self.text = tostring(value or "") end
    function object:HookScript(name, callback) self.scripts[name] = callback end
    function object:SetScript(name, callback) self.scripts[name] = callback end
    function object:RegisterEvent(name) subscribers[name] = self end
    return object
end

local locationTooltip
CreateFrame = function(kind)
    local object = widget()
    if kind == "GameTooltip" then
        locationTooltip = object
        function object:SetOwner(owner) self.owner, self.lines = owner, {} end
        function object:SetText(value) self.lines = {value} end
        function object:AddLine(value) self.lines[#self.lines + 1] = value end
        function object:Show() self:SetShown(true) end
        function object:Hide() self:SetShown(false) end
    end
    return object
end
C_Timer = {After = function(_, callback) pending[#pending + 1] = callback end}
hooksecurefunc = function(object, method, callback)
    if type(object) == "string" then object, method, callback = _G, object, method end
    local original = object[method]
    object[method] = function(...)
        original(...)
        callback(...)
    end
end

local function flush()
    while #pending > 0 do table.remove(pending, 1)() end
end

local function event(name, ...)
    local frame = assert(subscribers[name], name)
    frame.scripts.OnEvent(frame, name, ...)
end

GameTooltip = {lines = {}, GetOwner = function(self) return self.owner end,
    IsShown = function(self) return self.shown end, Show = function(self) self.shown = true end,
    AddLine = function(self, text) self.lines[#self.lines + 1] = text end}
local noStockTooltip = false
function GameTooltip:SetTradeSkillItem()
    self.lines = {}
    if noStockTooltip then self.owner, self.shown = nil, false end
end

local foreign, mastered, observed = false, true, {}
local locationItem, crystalRank = 52325, 640
local namedSpell, namedQuality, namedBonus = 430618, 2, false
local researchSpell, gemSpell, normalGem, perfectGem = 61288, 107598, 76513, 76580
local perfectMastery = false
local addon = {disabled = true, enchantingTarget = "retail"}
assert(loadfile("FluxCraft/Locale.lua"))("FluxLogistics", addon)
local selectedEvents, addonEvents = {}, {}
function addon:On(name, callback) addonEvents[name] = callback end
function addon:Emit(name, recipeID)
    assert(name == "NATIVE_OUTPUT_CHANGED")
    selectedEvents[#selectedEvents + 1] = recipeID
end
addon.Catalog = {
    IsForeignSession = function() return foreign end,
    ObserveModernOutput = function(id, profile)
        assert(not profile.qualityID and not profile.craftingQuality and not profile.reagents)
        observed[id] = profile.outputMin
    end,
    GetLastCraftOutput = function(id, outputItemID)
        if id == 101 and outputItemID == 202 then return {quantity = 8} end
        assert(id ~= 201 and id ~= 301, "Order tooltips must not look up personal craft receipts")
    end,
    GetLastNativeCraftBatch = function(id, outputItemID)
        if id == 101 and outputItemID == 202 then return {quantity = 17, casts = 3} end
        assert(id ~= 201 and id ~= 301, "Order tooltips must not look up personal batch receipts")
    end,
    GetLastVariableCraftOutput = function(id)
        if id == namedSpell then return end
        assert(id == 78866 or id == 169092 or id == researchSpell or id == gemSpell)
        return {recipeID = id, quantity = id == 78866 and 3 or id == 169092 and 7 or 1}
    end,
}
addon.Clients = {CurrentProfessionID = function(_, frame)
    assert(frame == TradeSkillFrame)
    if GetTradeSkillLine() == "Fixture Inscription" then return 773 end
    if GetTradeSkillLine() == "Fixture Jewelcrafting" then return 755 end
    return 197
end}
addon.CraftOutput = {
    Resolve = function(recipe, context)
        assert(context.native == true and recipe.outputKind == "item")
        local minimum, maximum = recipe.baseOutputMin, recipe.baseOutputMax
        if recipe.legacySpellID == 31373 then
            assert(recipe.professionId == 197 and recipe.outputItemID == 24271)
            if mastered then minimum, maximum = 2, 2 end
        elseif recipe.legacySpellID == 17635 and mastered then
            assert(recipe.professionId == 171 and recipe.outputItemID == 13510)
            return {outputMin = 2, outputMax = 2, possibleOutputMax = 5, bonusPossible = true}
        elseif recipe.recipeID == 101 then
            assert(context.form == ProfessionsFrame.CraftingPage.SchematicForm)
            assert(recipe.info.learned and recipe.schematic.quantityMin == 1)
            if context.operationInfo then minimum, maximum = context.operationInfo.units, context.operationInfo.units end
            return {outputMin = minimum, outputMax = maximum, bonusPossible = true}
        elseif recipe.recipeID == 201 or recipe.recipeID == 301 then
            if context.operationInfo then
                assert(recipe.recipeID == 201 and context.orderID == "order-511")
                assert(context.operationInfo.rating == 29 and context.skipOperation and not context.foreign)
                return {outputMin = minimum, outputMax = maximum, bonusPossible = true}
            end
            assert(context.foreign, "Only a confirmed local order can use personal stats")
        end
        return {outputMin = minimum, outputMax = maximum}
    end,
    BonusText = function(profile) if profile.bonusPossible then return "Possible extra output" end end,
    ObservationText = function(result, batch)
        if result then
            assert(batch and batch.quantity == 17 and batch.casts == 3)
            return "Last craft output  " .. result.quantity .. "\nLast native batch output  " .. batch.quantity
        end
    end,
    GetVariableOutput = function(recipe, context)
        local id = recipe.legacySpellID or recipe.recipeID
        if not id and recipe.legacy and recipe.professionId == 755 and recipe.outputItemID == normalGem then id = gemSpell end
        if id ~= 78866 and id ~= 169092 and id ~= namedSpell and id ~= researchSpell and id ~= gemSpell then return end
        assert(context.native and (recipe.legacy or context.form == ProfessionsFrame.CraftingPage.SchematicForm))
        if id == researchSpell then
            assert(recipe.professionId == 773)
            return {recipeID = id, kind = "research"}
        end
        if id == gemSpell then
            assert(recipe.professionId == 755)
            return {recipeID = id, kind = "gem-cut", candidateItemIDs = {normalGem, perfectGem}, perfectionKnown = perfectMastery}
        end
        if id == namedSpell then
            assert(recipe.professionId == 171 and not recipe.legacy)
            local side = namedBonus and {effects = {{kind = "transmutation-byproduct", perkID = 601, itemID = 225670}}}
            return {recipeID = id, kind = "transmutation", transmutation = {recipeID = id, qualityBased = true},
                transmutationSideOutput = side}
        end
        if id == 78866 then
            assert(recipe.professionId == 171)
            return {recipeID = id, kind = "location", itemID = locationItem}
        end
        assert(recipe.professionId == 333)
        return {recipeID = id, kind = "skill", skillRank = not recipe.legacy and crystalRank or nil}
    end,
    VariableOutputText = function(profile)
        if profile.kind == "research" then return "Random Inscription output; may discover a recipe" end
        if profile.kind == "gem-cut" then
            return "Normal or Perfect gem" .. (profile.perfectionKnown and "\nGem Perfection known" or "")
        end
        if profile.kind == "transmutation" then
            local quality = profile.transmutation.craftingQuality
            return "Materials vary" .. (quality and "\nOperation quality  " .. quality or "")
                .. (profile.transmutationSideOutput and "\nEarned transmutation byproduct" or "")
        end
        if profile.kind == "skill" then
            local variants = "Temporal Crystal or Fractured Temporal Crystal"
            return profile.skillRank and variants .. "\nDraenor Enchanting  " .. profile.skillRank or variants
        end
        if profile.itemID then return "Zone output  " .. profile.itemID end
        return "Output varies by zone"
    end,
    VariableObservationsText = function(recipeID)
        local result = addon.Catalog.GetLastVariableCraftOutput(recipeID)
        if not result then return end
        if result.recipeID == researchSpell then return "Observed research item  " .. result.quantity end
        if result.recipeID == gemSpell then return "Observed gem result  " .. result.quantity end
        return (result.recipeID == 78866 and "Observed location output  " or "Observed crystal output  ") .. result.quantity
    end,
}

-- Blizzard loads its Classic window after the addon and updates its own icon on each selection.
assert(loadfile("FluxCraft/CraftOutputNative.lua"))("FluxLogistics", addon)
flush()
TradeSkillFrame = widget()
TradeSkillSkillIcon = widget(TradeSkillFrame)
TradeSkillSkillIconCount = widget(TradeSkillSkillIcon)
local selection = 1
GetTradeSkillSelectionIndex = function() return selection end
GetTradeSkillLine = function()
    if selection == 7 then return "Fixture Inscription" end
    if selection == 8 then return "Fixture Jewelcrafting" end
    if selection == 6 then return "Fixture Enchanting" end
    return selection >= 4 and "Fixture Alchemy" or "Tailoring"
end
GetSpellInfo = function(id)
    if id == 2259 then return "Fixture Alchemy" end
    if id == 7411 then return "Fixture Enchanting" end
end
GetTradeSkillInfo = function(index) return "Fixture", index == 3 and "header" or "trivial" end
local itemLink = {[1] = "|Hitem:24271|h[Spellcloth]|h", [4] = "|Hitem:13510|h[Flask of the Titans]|h",
    [8] = ("|Hitem:%d|h[Normal gem]|h"):format(normalGem)}
local recipeLink = {[1] = "|Henchant:31373|h[Spellcloth]|h", [4] = "|Henchant:17635|h[Flask of the Titans]|h",
    [5] = "|Henchant:78866|h[Transmute: Living Elements]|h", [6] = "|Henchant:169092|h[Temporal Crystal]|h",
    [7] = ("|Henchant:%d|h[Inscription Research]|h"):format(researchSpell)}
GetTradeSkillItemLink = function(index)
    if index ~= 5 and index ~= 6 and index ~= 7 then return itemLink[index] or "|Hitem:24272|h[Other]|h" end
end
GetTradeSkillRecipeLink = function(index) return recipeLink[index] end
GetTradeSkillNumMade = function(index)
    if index == 1 or index == 8 then return 1, 1 end
    if index ~= 5 and index ~= 6 and index ~= 7 then return 2, 2 end
end
local numMade = GetTradeSkillNumMade
TradeSkillFrame_SetSelection = function(index)
    if index == 3 then return end
    selection, TradeSkillFrame.selectedSkill = index, index
    TradeSkillSkillIconCount:SetText((index == 1 or index == 8) and "" or "2")
end
local function enterTradeSkillOutput()
    GameTooltip.owner = TradeSkillSkillIcon
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    TradeSkillSkillIcon.scripts.OnEnter()
end
event("ADDON_LOADED", "Blizzard_TradeSkillUI")
TradeSkillFrame_SetSelection(1)
flush()
assert(TradeSkillSkillIconCount:GetText() == "2")
assert(GetTradeSkillNumMade == numMade and GetTradeSkillNumMade(1) == 1)
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Output per craft  2")
do
    TradeSkillFrame.selectedSkill = 2
    GameTooltip:SetTradeSkillItem(1)
    assert(#GameTooltip.lines == 0, "An API row cannot borrow the native result icon from a different painted row")
    event("TRADE_SKILL_UPDATE")
    flush()
    assert(TradeSkillSkillIconCount:GetText() == "", "An unpainted selection cannot keep the previous count override")
    TradeSkillFrame_SetSelection(1)
    flush()
    local oldRecipeLink = recipeLink[1]
    recipeLink[1] = "|Henchant:26751|h[Primal Mooncloth]|h"
    GameTooltip:SetTradeSkillItem(1)
    assert(#GameTooltip.lines == 0, "A reused index and item cannot show a different recipe's mastery")
    recipeLink[1] = oldRecipeLink
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == "Output per craft  2")
end

do
    local tbc = {target = "anniversary", enchantingTarget = "anniversary", L = addon.L}
    for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", tbc)
    end
    local oldBuild, oldBook, oldResolve = GetBuildInfo, C_SpellBook, addon.CraftOutput.Resolve
    local oldKnowsSpell = addon.CraftOutput.KnowsSpell
    local learned = false
    GetBuildInfo = function() return "2.5.6", "70577", "", 20506 end
    C_SpellBook = {IsSpellKnown = function(id) return id == 26797 and learned end}
    addon.CraftOutput.KnowsSpell = tbc.CraftOutput.KnowsSpell
    addon.CraftOutput.Resolve = function(recipe, context)
        if recipe.legacySpellID == 31373 then return tbc.CraftOutput.Resolve(recipe, context) end
        return oldResolve(recipe, context)
    end
    TradeSkillFrame_SetSelection(1)
    flush()
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == "Output per craft  1")
    learned = true
    event("LEARNED_SPELL_IN_SKILL_LINE", 26798, 3, false)
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  1", "An unrelated specialty cannot invalidate the held Spellcloth forecast")
    if subscribers.LEARNED_SPELL_IN_SKILL_LINE then event("LEARNED_SPELL_IN_SKILL_LINE", 26797, 3, false) end
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0, "The exact learned specialty removes the old maximum before the deferred forecast")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.owner == TradeSkillSkillIcon and GameTooltip.lines[1] == "Output per craft  2"
        and TradeSkillSkillIconCount:GetText() == "2",
        "The exact spellbook learn notification refreshes the held Spellcloth tooltip and badge")
    event("SPELLS_CHANGED")
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2", "A generic spellbook event leaves an unchanged specialty visible")
    flush()
    learned = false
    event("SPELLS_CHANGED")
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0 and TradeSkillSkillIconCount:GetText() == "",
        "A confirmed unlearn retires the old maximum and badge before the deferred forecast")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  1" and TradeSkillSkillIconCount:GetText() == "",
        "The generic spellbook event refreshes a held Spellcloth result after unlearning mastery")
    learned = true
    event("SPELLS_CHANGED")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2")
    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    learned = false
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0 and TradeSkillSkillIconCount:GetText() == "",
        "A newly changed source cannot show the old held Spellcloth maximum during its deferred read")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  1" and GameTooltip.owner == TradeSkillSkillIcon)
    GetBuildInfo, C_SpellBook, addon.CraftOutput.Resolve = oldBuild, oldBook, oldResolve
    addon.CraftOutput.KnowsSpell = oldKnowsSpell
    TradeSkillFrame_SetSelection(1)
    flush()
end

do
    local tbc = {target = "anniversary", enchantingTarget = "anniversary", L = addon.L}
    for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", tbc)
    end
    local oldOutput, oldLegacy = addon.CraftOutput, addon.CraftOutputLegacy
    local oldBuild, oldBook = GetBuildInfo, C_SpellBook
    local oldRecipeLink, oldItemLink, oldQuantity = recipeLink[4], itemLink[4], GetTradeSkillNumMade
    local learned = false
    GetBuildInfo = function() return "2.5.6", "70577", "", 20506 end
    C_SpellBook = {IsSpellKnown = function(id) return id == 41500 and learned end}
    recipeLink[4] = "|Henchant:28571|h[Major Fire Protection Potion]|h"
    itemLink[4] = "|Hitem:22841|h[Major Fire Protection Potion]|h"
    GetTradeSkillNumMade = function(index)
        if index == 4 then return 5, 5 end
        return oldQuantity(index)
    end
    addon.CraftOutput, addon.CraftOutputLegacy = tbc.CraftOutput, tbc.CraftOutputLegacy
    TradeSkillFrame_SetSelection(4)
    flush()
    enterTradeSkillOutput()
    local name = addon.L.craftOutputItemNames[32849] or addon.L.item:format(32849)
    local discovery = addon.L.craftOutputAnniversaryCauldronDiscovery:format(name)
    local function has(text)
        for _, line in ipairs(GameTooltip.lines) do
            if line:find(text, 1, true) then return true end
        end
    end
    assert(GameTooltip.lines[1] == "Output per craft  5" and has(discovery), "exact held fire protection discovery baseline")
    learned = true
    event("NEW_RECIPE_LEARNED", 41501)
    GameTooltip:SetTradeSkillItem(4)
    assert(has(discovery), "unrelated Frost Cauldron learn must not retire the Fire discovery")
    event("NEW_RECIPE_LEARNED", 41500)
    GameTooltip:SetTradeSkillItem(4)
    assert(GameTooltip.lines[1] == "Output per craft  5" and not has(discovery),
        "The exact Fire Cauldron learn retires the held discovery claim without hiding the proven amount")
    flush()
    GameTooltip:SetTradeSkillItem(4)
    local known = addon.L.craftOutputAnniversaryCauldronKnown:format(name)
    assert(GameTooltip.lines[1] == "Output per craft  5" and has(known))
    event("SPELLS_CHANGED")
    GameTooltip:SetTradeSkillItem(4)
    assert(has(known), "An unchanged spellbook must leave the learned Cauldron knowledge on the held tooltip")
    flush()
    learned = false
    event("SPELLS_CHANGED")
    GameTooltip:SetTradeSkillItem(4)
    assert(has(discovery) and not has(known), "Lost Cauldron knowledge refreshes from the exact selected recipe")
    flush()
    learned = true
    event("LEARNED_SPELL_IN_SKILL_LINE", 41500, 3, false)
    GameTooltip:SetTradeSkillItem(4)
    assert(GameTooltip.lines[1] == "Output per craft  5" and has(known),
        "The exact skill-line learn updates the held discovery without discarding the proven five potions")
    flush()
    addon.CraftOutput, addon.CraftOutputLegacy = oldOutput, oldLegacy
    GetBuildInfo, C_SpellBook = oldBuild, oldBook
    recipeLink[4], itemLink[4], GetTradeSkillNumMade = oldRecipeLink, oldItemLink, oldQuantity
    TradeSkillFrame_SetSelection(1)
    flush()
end

TradeSkillFrame_SetSelection(2)
flush()
assert(TradeSkillSkillIconCount:GetText() == "2", "A stock count equal to the previous adjustment is preserved")
TradeSkillFrame_SetSelection(1)
TradeSkillFrame_SetSelection(3)
flush()
mastered = false
event("SPELLS_CHANGED")
flush()
assert(TradeSkillSkillIconCount:GetText() == "", "Unlearning restores the original icon text")
mastered = true
event("SPELLS_CHANGED")
flush()
assert(TradeSkillSkillIconCount:GetText() == "2")
foreign = true
enterTradeSkillOutput()
assert(#GameTooltip.lines == 0, "A foreign hover cannot borrow a cached personal count before the next refresh")
event("TRADE_SKILL_UPDATE")
flush()
assert(TradeSkillSkillIconCount:GetText() == "", "Personal bonuses must not be shown for a linked profession")

do
    local oldTarget, oldLinked, oldQuantity = addon.target, IsTradeSkillLinked, GetTradeSkillNumMade
    local oldVariable, oldRecipeLink = addon.CraftOutput.IsVariableRecipeID, recipeLink[8]
    addon.target = "classic"
    IsTradeSkillLinked = function() return true end
    GetTradeSkillNumMade = function(index)
        if index == 1 then return 1, 3 end
        return oldQuantity(index)
    end
    addon.CraftOutput.IsVariableRecipeID = function(id) return id == gemSpell end
    recipeLink[8] = ("|Henchant:%d|h[Gem cut]|h"):format(gemSpell)
    enterTradeSkillOutput()
    local base = addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(1, 3)
    assert(#GameTooltip.lines == 1 and GameTooltip.lines[1] == base and TradeSkillSkillIconCount:GetText() == "",
        "Mists linked output shows the selected recipe's native base range with no local mastery or icon edit")
    GameTooltip:SetTradeSkillItem(1, 1)
    assert(#GameTooltip.lines == 0, "A reagent tooltip cannot receive the linked output range")
    GameTooltip:SetTradeSkillItem(2)
    assert(#GameTooltip.lines == 0, "An old row tooltip cannot receive the selected linked output range")
    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0, "A changing linked source cannot supply a range")
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    flush()
    TradeSkillFrame_SetSelection(8)
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0, "A linked variable-identity craft cannot promise its placeholder result")
    TradeSkillFrame_SetSelection(1)
    addon.target = "anniversary"
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0, "The Mists linked surface remains target scoped")
    addon.target, IsTradeSkillLinked, GetTradeSkillNumMade = oldTarget, oldLinked, oldQuantity
    addon.CraftOutput.IsVariableRecipeID, recipeLink[8] = oldVariable, oldRecipeLink
end

foreign = false
assert(GetTradeSkillNumMade(4) == 2)
TradeSkillFrame_SetSelection(4)
flush()
assert(TradeSkillSkillIconCount:GetText() == "2–5", "A known Season of Discovery Mixology range belongs on the stock icon")
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Output per craft  2–5" and GameTooltip.lines[2] == "Possible extra output")
do
    local oldSpell, oldItem, oldQuantity = recipeLink[4], GetTradeSkillItemLink, GetTradeSkillNumMade
    local ready = false
    recipeLink[4] = "|Henchant:28564|h[Haste Potion]|h"
    GetTradeSkillItemLink = function(index)
        if index == 4 then return "|Hitem:22838|h[Haste Potion]|h" end
        return oldItem(index)
    end
    GetTradeSkillNumMade = function(index)
        if index ~= 4 then return oldQuantity(index) end
        if ready then return 1, 1 end
    end
    TradeSkillFrame_SetSelection(4)
    flush()
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0)
    ready = true
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == "Output per craft  1", "Native details arrival refreshes the same selected output")
    ready = false
    event("TRADE_SKILL_DETAILS_UPDATE")
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0, "The native details event invalidates an old forecast before the deferred read")
    flush()
    recipeLink[4], GetTradeSkillItemLink, GetTradeSkillNumMade = oldSpell, oldItem, oldQuantity
    TradeSkillFrame_SetSelection(4)
    flush()
end
do
    local core = {target = "era", enchantingTarget = "era"}
    for _, module in ipairs({"Locale", "CraftOutput", "CraftOutputLegacy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", core)
    end
    local oldBuild, oldSeason, oldQuest = GetBuildInfo, C_Seasons, C_QuestLog
    local oldSpell, oldItem, oldQuantity = recipeLink[4], GetTradeSkillItemLink, GetTradeSkillNumMade
    local oldResolve, oldBefore = addon.CraftOutput.Resolve, addon.CraftOutput.BeforeBonusMaximum
    local oldMissing = addon.CraftOutput.ReadMissingStockYield
    local nativeMinimum, nativeMaximum = 2, 4
    local quest = false
    GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
    C_Seasons = {GetActiveSeason = function() return 2 end}
    C_QuestLog = {IsQuestFlaggedCompleted = function(id)
        if id == 82090 then return quest end
        return false
    end}
    recipeLink[4] = "|Henchant:1231583|h[Major Discolored Healing Potion]|h"
    GetTradeSkillItemLink = function(index)
        if index == 4 then return "|Hitem:241650|h[Major Discolored Healing Potion]|h" end
        return oldItem(index)
    end
    GetTradeSkillNumMade = function(index)
        if index == 4 then return nativeMinimum, nativeMaximum end
        return oldQuantity(index)
    end
    addon.CraftOutput.Resolve = function(recipe, context)
        if recipe.legacySpellID == 1231583 and recipe.outputItemID == 241650 then
            return core.CraftOutput.Resolve({legacy = true, legacySpellID = 1231583, name = "Major Discolored Healing Potion",
                professionId = 171, outputKind = "item", outputItemID = 241650,
                yield = recipe.baseOutputMin, yieldMax = recipe.baseOutputMax})
        end
        return oldResolve(recipe, context)
    end
    addon.CraftOutput.BeforeBonusMaximum = core.CraftOutput.BeforeBonusMaximum
    TradeSkillFrame_SetSelection(4)
    flush()
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == "Output per craft  2–4")
    quest = true
    event("QUEST_TURNED_IN", 82089, 0, 0)
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2–4", "An unrelated mastery quest leaves the current tooltip visible")
    event("QUEST_TURNED_IN", 82090, 0, 0)
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0, "Mixology turn-in removes the old held range before its deferred refresh")
    flush()
    assert(TradeSkillSkillIconCount:GetText() == "3+", "A verified Mixology bonus with an unknown cap should show the floor")
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.owner == TradeSkillSkillIcon and GameTooltip.lines[1] == addon.L.recipeOutputBeforeBonus:format("3–5"),
        "Mixology turn-in refreshes the held tooltip with known bounds before additional bonus output")
    quest = nil
    event("SPELLS_CHANGED")
    flush()
    assert(TradeSkillSkillIconCount:GetText() ~= "3+" and TradeSkillSkillIconCount:GetText() ~= "2+",
        "Unverified Mixology does not claim an active uncapped bonus")

    addon.CraftOutput.ReadMissingStockYield = core.CraftOutput.ReadMissingStockYield
    quest = false
    local function expectNativeRange(minimum, maximum, expected)
        nativeMinimum, nativeMaximum = minimum, maximum
        TradeSkillFrame_SetSelection(4)
        flush()
        enterTradeSkillOutput()
        assert(GameTooltip.lines[1] == (expected and "Output per craft  " .. expected or nil))
    end
    expectNativeRange(2, nil, "2–4")
    assert(TradeSkillSkillIconCount:GetText() == "2–4", "A lone exact minimum can restore the audited native badge")
    expectNativeRange(nil, 4, "2–4")
    expectNativeRange(3, nil, "3")
    expectNativeRange(nil, 6)
    expectNativeRange(2, 6, "2–6")

    GetBuildInfo, C_Seasons, C_QuestLog = oldBuild, oldSeason, oldQuest
    recipeLink[4], GetTradeSkillItemLink, GetTradeSkillNumMade = oldSpell, oldItem, oldQuantity
    addon.CraftOutput.Resolve, addon.CraftOutput.BeforeBonusMaximum = oldResolve, oldBefore
    addon.CraftOutput.ReadMissingStockYield = oldMissing
    TradeSkillFrame_SetSelection(4)
    flush()
end
do
    local core = {target = "era", enchantingTarget = "era", L = addon.L}
    for _, module in ipairs({"Clients", "CraftOutput", "CraftOutputLegacy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", core)
    end
    local oldBuild, oldSeason = GetBuildInfo, C_Seasons
    local oldLine, oldInfo, oldItem, oldQuantity, oldSpell = GetTradeSkillLine, GetTradeSkillInfo,
        GetTradeSkillItemLink, GetTradeSkillNumMade, recipeLink[4]
    local oldProfession, oldResolve, oldRead, oldStock = addon.Clients.CurrentProfessionID,
        addon.CraftOutput.Resolve, addon.CraftOutput.ReadMissingStockYield, addon.CraftOutput.ReadVerifiedStockYield
    local ready, recipeName, product, minimum = false, "Tinkerbox", 238737, 2
    local profession, difficulty, maximum = "Engineering", "optimal", nil
    GetBuildInfo = function() return "1.15.9", "70576", "", 11509 end
    C_Seasons = {GetActiveSeason = function() return 2 end}
    core.ClassicProfessions = {IsTradeSourceChanging = function() return not ready end}
    core.Clients.ListProfessions = function() return {{id = 202, name = "Engineering"}} end
    addon.Clients.CurrentProfessionID = core.Clients.CurrentProfessionID
    GetTradeSkillLine = function() if selection == 4 then return profession end; return oldLine() end
    GetTradeSkillInfo = function(index) if index == 4 then return recipeName, difficulty end; return oldInfo(index) end
    GetTradeSkillItemLink = function(index)
        if index == 4 then return ("|Hitem:%d|h[%s]|h"):format(product, recipeName) end
        return oldItem(index)
    end
    GetTradeSkillNumMade = function(index) if index == 4 then return minimum, maximum end; return oldQuantity(index) end
    addon.CraftOutput.Resolve = function(recipe, context)
        if recipe.legacyIndex == 4 then return core.CraftOutput.Resolve(recipe, context) end
        return oldResolve(recipe, context)
    end
    addon.CraftOutput.ReadMissingStockYield = core.CraftOutput.ReadMissingStockYield
    addon.CraftOutput.ReadVerifiedStockYield = core.CraftOutput.ReadVerifiedStockYield
    recipeLink[4] = "|Henchant:1226206|h[Tinkerbox]|h"
    TradeSkillFrame_SetSelection(4)
    flush()
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == "Output per craft  2", "A readable profession name alone cannot qualify the stock fallback")
    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2")
    ready = true
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2–4" and TradeSkillSkillIconCount:GetText() == "2–4",
        "The same Engineering name re-resolves its exact profession identity when the source becomes ready")

    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    recipeName, product, minimum = "Tinkerbox: Teleport", 238734, 1
    recipeLink[4] = "|Henchant:1226207|h[Tinkerbox: Teleport]|h"
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0, "The reused native icon waits for the new craft action's verified result")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  1–2")

    event("TRADE_SKILL_DATA_SOURCE_CHANGING")
    profession, recipeName, product, minimum = "Poisons", "Instant Poison", 6947, nil
    recipeLink[4] = "|Henchant:8681|h[Instant Poison]|h"
    core.Clients.ListProfessions = function() return {{id = 40, name = "Poisons"}} end
    event("TRADE_SKILL_DATA_SOURCE_CHANGED")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  1", "An owned learned Instant Poison row uses its verified stock fallback")
    difficulty = "unavailable"
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(#GameTooltip.lines == 0, "An unavailable poison row cannot qualify the learned stock fallback")
    difficulty, minimum, maximum = "trivial", 2, 3
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(TradeSkillFrame.selectedSkill)
    assert(GameTooltip.lines[1] == "Output per craft  2–3", "Readable native poison quantities take precedence")

    GetBuildInfo, C_Seasons = oldBuild, oldSeason
    GetTradeSkillLine, GetTradeSkillInfo, GetTradeSkillItemLink, GetTradeSkillNumMade, recipeLink[4] =
        oldLine, oldInfo, oldItem, oldQuantity, oldSpell
    addon.Clients.CurrentProfessionID, addon.CraftOutput.Resolve, addon.CraftOutput.ReadMissingStockYield =
        oldProfession, oldResolve, oldRead
    addon.CraftOutput.ReadVerifiedStockYield = oldStock
    TradeSkillFrame_SetSelection(4)
    flush()
end
do
    local anniversary = {target = "anniversary", enchantingTarget = "anniversary", L = addon.L}
    anniversary.Clients = {
        CurrentProfessionID = function(_, frame) if frame == TradeSkillFrame then return 202 end end,
        ListProfessions = function() return {{id = 202, skillLineID = 202, name = "Engineering"}} end,
    }
    for _, module in ipairs({"CraftOutput", "CraftOutputLegacy", "CraftOutputSalvage", "CraftOutputEngineering", "Catalog"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", anniversary)
    end
    local oldCatalog, oldOutput, oldEngineering = addon.Catalog, addon.CraftOutput, addon.CraftOutputEngineering
    local oldProfession = addon.Clients.CurrentProfessionID
    local oldBuild, oldLine, oldInfo = GetBuildInfo, GetTradeSkillLine, GetTradeSkillInfo
    local oldItem, oldQuantity, oldSpell = GetTradeSkillItemLink, GetTradeSkillNumMade, recipeLink[4]
    local oldSlots, oldReagent, oldReagentLink = GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink
    local name, reagents, missingReagentLink = "The Mortar: Reloaded", {{10577, 1}, {3860, 1}, {10505, 3}}, false
    addon.Catalog, addon.CraftOutput = anniversary.Catalog, anniversary.CraftOutput
    addon.CraftOutputEngineering = anniversary.CraftOutputEngineering
    addon.Clients.CurrentProfessionID = anniversary.Clients.CurrentProfessionID
    GetBuildInfo = function() return "2.5.6", "70577", "", 20506 end
    GetTradeSkillLine = function() if selection == 4 then return "Engineering" end; return oldLine() end
    GetTradeSkillInfo = function(index) if index == 4 then return name, "optimal", 1 end; return oldInfo(index) end
    GetTradeSkillItemLink = function(index) if index == 4 then return "|Hitem:10577|h[Goblin Mortar]|h" end; return oldItem(index) end
    GetTradeSkillNumMade = function(index) if index == 4 then return 1, 1 end; return oldQuantity(index) end
    GetTradeSkillNumReagents = function(index) assert(index == 4); return #reagents end
    GetTradeSkillReagentInfo = function(index, slot) assert(index == 4); return "Reagent", nil, reagents[slot][2] end
    GetTradeSkillReagentItemLink = function(index, slot)
        assert(index == 4)
        if not (missingReagentLink and slot == 1) then return ("|Hitem:%d|h[Reagent]|h"):format(reagents[slot][1]) end
    end
    recipeLink[4] = nil
    TradeSkillFrame_SetSelection(4)
    flush()
    local _, observed = anniversary.Catalog.GetNativePrioritySelection(TradeSkillFrame, true)
    assert(observed.variableOutputRecipeID == 13240 and observed.legacySpellID == nil and not observed.outputItemID)
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == addon.L.craftOutputEngineeringReload:format("Goblin Mortar", 6, 0),
        "The linkless native reload uses the exact recipe signature and shows its charges and zero net output")
    GameTooltip:SetTradeSkillItem(4, 1)
    assert(#GameTooltip.lines == 0, "The consumed item sharing the product ID cannot receive the result preview")
    missingReagentLink = true
    GameTooltip:SetTradeSkillItem(4)
    assert(#GameTooltip.lines == 0, "A held linkless result cannot retain a reload after its exact ingredient identity is unavailable")
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(4)
    assert(#GameTooltip.lines == 0, "A partial linkless Mortar row cannot promise a new item")

    missingReagentLink = false
    name, reagents = "Goblin Mortar", {{10559, 2}, {3860, 4}, {10505, 5}, {10558, 1}, {7068, 1}}
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(4)
    assert(GameTooltip.lines[1] == "Output per craft  1", "The verified linkless fresh craft supplies one Mortar sharing the item link")
    recipeLink[4] = "|Henchant:12716|h[Goblin Mortar]|h"
    GameTooltip:SetTradeSkillItem(4)
    assert(#GameTooltip.lines == 0, "The old linkless snapshot does not attach to newly linked data before refresh")
    event("TRADE_SKILL_DETAILS_UPDATE")
    flush()
    GameTooltip:SetTradeSkillItem(4)
    assert(GameTooltip.lines[1] == "Output per craft  1")

    addon.Catalog, addon.CraftOutput, addon.Clients.CurrentProfessionID = oldCatalog, oldOutput, oldProfession
    addon.CraftOutputEngineering = oldEngineering
    GetBuildInfo, GetTradeSkillLine, GetTradeSkillInfo = oldBuild, oldLine, oldInfo
    GetTradeSkillItemLink, GetTradeSkillNumMade, recipeLink[4] = oldItem, oldQuantity, oldSpell
    GetTradeSkillNumReagents, GetTradeSkillReagentInfo, GetTradeSkillReagentItemLink = oldSlots, oldReagent, oldReagentLink
    TradeSkillFrame_SetSelection(4)
    flush()
end
do
    local oldSelection, oldObservation = addon.Catalog.GetNativePrioritySelection, addon.CraftOutput.ObservationText
    local oldReceipt, oldBatch = addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch
    local reads = 0
    addon.Catalog.GetLastCraftOutput = function(id, product)
        assert(id == "legacy:spell:17635" and product == 13510)
        reads = reads + 1
        return {quantity = 4}
    end
    addon.Catalog.GetLastNativeCraftBatch = function(id, product)
        assert(id == "legacy:spell:17635" and product == 13510)
        return {quantity = 7, casts = 2}
    end
    addon.CraftOutput.ObservationText = function(receipt, batch)
        return ("Observed %d, batch %d"):format(receipt.quantity, batch.quantity)
    end
    addon.Catalog.GetNativePrioritySelection = nil
    enterTradeSkillOutput()
    assert(GameTooltip.lines[3] == "Observed 4, batch 7" and reads == 1,
        "Exact native spell and item can show saved craft results before the catalog resolves the selected row")
    addon.Catalog.GetNativePrioritySelection = function()
        error("An exact spell receipt must not depend on rebuilding the catalog selection")
    end
    enterTradeSkillOutput()
    assert(GameTooltip.lines[3] == "Observed 4, batch 7" and reads == 2)
    addon.Catalog.GetNativePrioritySelection = nil
    local oldLink = recipeLink[4]
    recipeLink[4] = "|Henchant:12345|h[Different flask recipe]|h"
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0 and reads == 2, "A different spell for the same item cannot read that recipe's receipt")
    recipeLink[4] = oldLink
    foreign = true
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0 and reads == 2, "A foreign native result cannot read personal saved observations")
    foreign = false
    local oldClassicReceipt = addon.Catalog.GetLastClassicCraftOutput
    local oldClassicBatch = addon.Catalog.GetLastClassicNativeCraftBatch
    addon.Catalog.GetLastClassicCraftOutput = function(id, product)
        assert(id == "legacy:spell:17635" and product == 13510)
        return {quantity = 6}
    end
    addon.Catalog.GetLastClassicNativeCraftBatch = function(id, product)
        assert(id == "legacy:spell:17635" and product == 13510)
        return {quantity = 9, casts = 2}
    end
    enterTradeSkillOutput()
    assert(GameTooltip.lines[3] == "Observed 6, batch 9" and reads == 2,
        "Current personal Classic native hover uses the verified display history lookup")
    addon.Catalog.GetLastClassicCraftOutput = oldClassicReceipt
    addon.Catalog.GetLastClassicNativeCraftBatch = oldClassicBatch
    addon.Catalog.GetNativePrioritySelection, addon.CraftOutput.ObservationText = oldSelection, oldObservation
    addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch = oldReceipt, oldBatch
end
mastered = false
event("SPELLS_CHANGED")
flush()
assert(TradeSkillSkillIconCount:GetText() == "2", "A character without Mixology keeps the stock flask output")

TradeSkillFrame_SetSelection(5)
flush()
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Zone output  52325" and GameTooltip.lines[2] == "Observed location output  3")
assert(TradeSkillSkillIconCount:GetText() == "2", "A location-dependent output leaves Blizzard's icon count alone")
locationItem = 52328
event("ZONE_CHANGED_NEW_AREA")
flush()
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Zone output  52328" and GameTooltip.lines[2] == "Observed location output  3")

TradeSkillFrame_SetSelection(6)
flush()
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Temporal Crystal or Fractured Temporal Crystal"
    and GameTooltip.lines[2] == "Observed crystal output  7" and TradeSkillSkillIconCount:GetText() == "2",
    "The exact Enchanting recipe can describe variable results without a nominal item or quantity")

TradeSkillFrame_SetSelection(7)
GameTooltip:SetTradeSkillItem(7)
assert(#GameTooltip.lines == 0, "A selected row never borrows the previous recipe's tooltip while waiting to repaint")
flush()
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Random Inscription output; may discover a recipe" and GameTooltip.lines[2] == "Observed research item  1")
GameTooltip:SetTradeSkillItem(7)
assert(#GameTooltip.lines == 2 and GameTooltip.lines[1] == "Random Inscription output; may discover a recipe",
    "Stock OnUpdate rebuilds preserve the exact output once without duplicate lines")
GameTooltip:SetTradeSkillItem(7, 1)
assert(#GameTooltip.lines == 0, "Reagent tooltips cannot borrow variable output")
noStockTooltip = true
enterTradeSkillOutput()
flush()
assert(locationTooltip:IsShown() and locationTooltip.lines[2] == "Random Inscription output; may discover a recipe")
event("TRADE_SKILL_DATA_SOURCE_CHANGING")
assert(not locationTooltip:IsShown(), "The fallback closes immediately when the painted recipe loses its data source")
event("TRADE_SKILL_DATA_SOURCE_CHANGED")
flush()
assert(locationTooltip:IsShown(), "The exact variable recipe can return once the profession data source is ready")
TradeSkillSkillIcon.scripts.OnLeave()
assert(not locationTooltip:IsShown(), "The fallback follows the legacy output icon's hover lifetime")
noStockTooltip = false

TradeSkillFrame_SetSelection(8)
flush()
enterTradeSkillOutput()
assert(GameTooltip.lines[1] == "Normal or Perfect gem" and GameTooltip.lines[2] == "Observed gem result  1"
    and TradeSkillSkillIconCount:GetText() == "", "The exact linkless cut uses its resolved recipe ID for prior output")
do
    local output = addon.CraftOutput
    local oldText = output.VariableOutputText
    output.VariableOutputText = function(profile)
        if profile.perfectionKnown == true then return "Gem Perfection learned" end
        if profile.perfectionKnown == false then return "Gem Perfection inactive" end
        return "Gem Perfection unverified"
    end
    local function expect(text)
        GameTooltip:SetTradeSkillItem(8)
        assert(GameTooltip.lines[1] == text)
    end
    expect("Gem Perfection inactive")
    event("QUEST_TURNED_IN", 12345)
    expect("Gem Perfection inactive")
    flush()
    perfectMastery = nil
    event("QUEST_TURNED_IN", 12918)
    expect(nil)
    flush()
    expect("Gem Perfection unverified")
    perfectMastery = true
    event("SPELLS_CHANGED")
    expect(nil)
    flush()
    expect("Gem Perfection learned")
    perfectMastery = false
    output.VariableOutputText = oldText
    event("SPELLS_CHANGED")
    flush()
end
local oldGemLink = itemLink[8]
itemLink[8] = "|Hitem:76514|h[Different cut]|h"
GameTooltip:SetTradeSkillItem(8)
assert(#GameTooltip.lines == 0, "A recycled linkless row cannot borrow another item's observed outcome")
itemLink[8] = oldGemLink
foreign = true
enterTradeSkillOutput()
assert(#GameTooltip.lines == 0, "Linked Classic books cannot read a personal variant or prior result")
TradeSkillSkillIcon.scripts.OnLeave()

do
    local oldSelection = addon.Catalog.GetNativePrioritySelection
    local oldActive = addon.Catalog.IsActiveCraftEnchanting
    local selectedCraft, owned, craftType = 1, true, "optimal"
    local effect = {legacy = true, legacyCraft = true, learned = true, outputKind = "enchant", yield = 1}
    CraftFrame = widget()
    CraftIcon = widget(CraftFrame)
    CraftIconCount = widget(CraftIcon)
    CraftIconCount:SetText("2-4")
    GetCraftSelectionIndex = function() return selectedCraft end
    GetCraftInfo = function(index) assert(index == selectedCraft); return "Fixture craft", nil, craftType end
    GetCraftItemLink = function(index)
        if index == 2 then return "|Hitem:20744|h[Fixture oil]|h" end
        return "|Henchant:7418|h[Fixture enchant]|h"
    end
    GetCraftRecipeLink = function() return "|Henchant:25124|h[Fixture oil]|h" end
    local function craftNumMade(index) assert(index == selectedCraft); return 2, 4 end
    GetCraftNumMade = craftNumMade
    addon.Catalog.IsActiveCraftEnchanting = function(frame) return frame == CraftFrame and owned end
    addon.Catalog.GetNativePrioritySelection = function(frame, skipConstraints)
        assert(frame == CraftFrame and skipConstraints and selectedCraft == 1)
        return 333, effect
    end
    function GameTooltip:SetCraftSpell() self.lines = {"Blizzard craft"} end
    GameTooltip.owner = CraftIcon
    GameTooltip:SetCraftSpell(1)
    assert(#GameTooltip.lines == 1)
    event("CRAFT_SHOW")
    event("ADDON_LOADED", "Blizzard_CraftUI")
    flush()
    GameTooltip:SetCraftSpell(1)
    assert(GameTooltip.lines[2] == addon.L.enchanting.nativeApplicationOutput and #GameTooltip.lines == 2,
        "The own CraftFrame can identify a target enchant independently of a linked TradeSkillFrame")
    GameTooltip:SetCraftSpell(1)
    assert(#GameTooltip.lines == 2, "Late CraftUI attachment and native refreshes do not duplicate the output line")
    GameTooltip:SetCraftSpell(2)
    assert(#GameTooltip.lines == 1, "A different row cannot borrow the selected enchant's output")
    owned = false
    GameTooltip:SetCraftSpell(1)
    assert(#GameTooltip.lines == 1, "A CraftFrame outside the player's own active profession cannot add an output")

    owned, selectedCraft = true, 2
    GameTooltip:SetCraftSpell(2)
    assert(GameTooltip.lines[2] == "Output per craft  2–4" and GetCraftNumMade == craftNumMade
        and CraftIconCount:GetText() == "2-4", "A physical CraftFrame result uses the native count and preserves the stock icon")
    craftType = "header"
    GameTooltip:SetCraftSpell(2)
    assert(#GameTooltip.lines == 1)
    craftType, GetCraftNumMade = "optimal", nil
    GameTooltip:SetCraftSpell(2)
    assert(#GameTooltip.lines == 1, "An item result remains unqualified when there is no native quantity")
    GameTooltip.owner = TradeSkillSkillIcon
    GameTooltip:SetCraftSpell(2)
    assert(#GameTooltip.lines == 1)
    CraftFrame, CraftIcon, CraftIconCount = nil, nil, nil
    GetCraftSelectionIndex, GetCraftInfo, GetCraftItemLink, GetCraftRecipeLink = nil, nil, nil, nil
    addon.Catalog.GetNativePrioritySelection, addon.Catalog.IsActiveCraftEnchanting = oldSelection, oldActive
end

do
    local oldSelection, oldItemLink = addon.Catalog.GetNativePrioritySelection, GetTradeSkillItemLink
    local effect = {legacy = true, learned = true, outputKind = "enchant", yield = 1}
    GetTradeSkillItemLink = function() return "|Henchant:7418|h[Fixture enchant]|h" end
    addon.Catalog.GetNativePrioritySelection = function(frame, skipConstraints)
        assert(frame == TradeSkillFrame and skipConstraints)
        return 333, effect
    end
    foreign = false
    TradeSkillFrame_SetSelection(9)
    flush()
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == addon.L.enchanting.nativeApplicationOutput)
    GameTooltip:SetTradeSkillItem(9, 1)
    assert(#GameTooltip.lines == 0, "A reagent hover cannot show an enchant application")
    effect.outputKind, effect.nativeRuneforge, effect.yield = "special", true, nil
    enterTradeSkillOutput()
    assert(GameTooltip.lines[1] == addon.L.enchanting.nativeRuneforgeOutput)
    foreign = true
    enterTradeSkillOutput()
    assert(#GameTooltip.lines == 0, "A linked TradeSkillFrame cannot borrow a target effect")
    addon.Catalog.GetNativePrioritySelection, GetTradeSkillItemLink = oldSelection, oldItemLink
end

-- Retail and Forever use the selected schematic and can update its output without changing the selected recipe.
foreign = false
TradeSkillFrame:SetShown(false)
ProfessionsFrame = widget()
ProfessionsFrame.CraftingPage = widget(ProfessionsFrame)
local form = widget(ProfessionsFrame.CraftingPage)
ProfessionsFrame.CraftingPage.SchematicForm = form
form.OutputIcon = widget(form)
form.OutputIcon.Count = widget(form.OutputIcon)
form.OutputIcon.CountShadow = widget(form.OutputIcon)
function form:GetRecipeInfo() return self.info end
function form:UpdateOutputItem()
    self.OutputIcon.Count:SetText("")
    self.OutputIcon.CountShadow:SetShown(false)
end
function form:UpdateDetailsStats() end
function form:SetSelectedRecipeLevel(id, level)
    if self.info and self.info.recipeID == id then self.recipeLevel = level end
end
function form:Init(id, isRecraft)
    self.info, self.recipeSchematic = nil, nil
    self.isRecraft = isRecraft
    if id then
        self.info = {recipeID = id, learned = true}
        self.recipeSchematic = {recipeID = id, quantityMin = 1, quantityMax = 1, outputItemID = 202}
        self:UpdateOutputItem()
    end
end
local tooltipPostCall
TooltipDataProcessor = {AllTypes = "all", AddTooltipPostCall = function(_, callback) tooltipPostCall = callback end}
event("ADDON_LOADED", "Blizzard_Professions")
form:Init(101)
form:UpdateDetailsStats({recipeID = 101, units = 3})
flush()
assert(form.OutputIcon.Count:GetText() == "3" and form.OutputIcon.CountShadow:IsShown())
assert(observed[101] == 3)
GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {}
tooltipPostCall(GameTooltip)
assert(GameTooltip.lines[1] == "Output per craft  3" and GameTooltip.lines[2] == "Possible extra output")
assert(GameTooltip.lines[3] == "Last craft output  8\nLast native batch output  17")

do
    local oldEnum, oldPrimary = Enum, GameTooltip.GetPrimaryTooltipInfo
    Enum = {TooltipDataType = {Item = 0}}
    local data = {type = 0, id = 202}
    local args = {101, {}}
    local query = {getterName = "GetRecipeResultItem", getterArgs = args, tooltipData = data}
    function GameTooltip:GetPrimaryTooltipInfo() return query end
    local function hover(typed)
        GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {"Native item"}
        tooltipPostCall(GameTooltip, typed or data)
        return GameTooltip.lines
    end
    assert(hover()[2] == "Output per craft  3"
        and hover()[4] == "Last craft output  8\nLast native batch output  17",
        "Current personal craft quantities and receipts attach to the exact native item getter")
    assert(#hover({type = 0, id = 202}) == 1, "A secondary item payload cannot duplicate the output details")
    query.getterName = "GetItemByID"
    assert(#hover() == 1, "An unrelated item getter cannot borrow the personal output")
    query.getterName, args[1] = "GetRecipeResultItem", 102
    assert(#hover() == 1, "A different recipe making the same item cannot borrow the previous craft's output")
    args[1], args[3] = 101, "recraft-target"
    assert(#hover() == 1, "An ordinary profile cannot attach to a recraft target")
    args[3], data.id = nil, 203
    assert(#hover() == 1, "A mismatched native item cannot use the personal output details")
    data.id, data.hyperlink = nil, "|Hitem:202|h[Native item]|h"
    assert(hover()[2] == "Output per craft  3", "An exact native item link qualifies a result whose tooltip has no numeric item field")
    data.id, data.hyperlink = 202, nil
    form.info.recipeID = 102
    assert(#hover() == 1, "A previously drawn tooltip cannot outlive its actual recipe selection")
    form.info.recipeID = 101
    form:UpdateDetailsStats({recipeID = 101, units = 4})
    assert(#hover() == 1, "An updated operation cannot reuse the previous quantity before refresh")
    flush()
    assert(hover()[2] == "Output per craft  4")
    Enum, GameTooltip.GetPrimaryTooltipInfo = oldEnum, oldPrimary
end

form:UpdateDetailsStats({recipeID = 101, units = 4})
form:Init(102)
flush()
assert(form.OutputIcon.Count:GetText() == "" and not form.OutputIcon.CountShadow:IsShown())
assert(observed[102] == 1, "A previous recipe's operation information must not be reused")
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 1 and GameTooltip.lines[1] == "Output per craft  1")

form:Init(101, true)
flush()
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "Recrafts do not create an additional item")

do
    local id = 7420
    local oldEnum, oldProfessions, oldAPI = Enum, Professions, C_TradeSkillUI
    local oldGetTransaction, oldTargetSlot = form.GetTransaction, form.enchantSlot
    local oldPrimary, oldShown = GameTooltip.GetPrimaryTooltipInfo, GameTooltip.shown
    local targetGUID, targetItem, localCraft, recraft = nil, nil, true, false
    local resolvedID, getter = id
    Enum = {TradeskillRecipeType = {Item = 1, Enchant = 2}, TooltipDataType = {Item = 0}}
    Professions = {InLocalCraftingMode = function() return localCraft end}
    C_TradeSkillUI = {CanStoreEnchantInItem = function(guid)
        assert(guid == targetGUID, "Only the current exact target can determine the enchant result category")
        return guid == "Item-vellum"
    end}
    local target = {GetItemGUID = function() return targetGUID end, GetItemID = function() return targetItem end}
    local transaction = {GetRecipeID = function() return resolvedID end,
        GetRecipeSchematic = function() return form.recipeSchematic end,
        HasRecraftAllocation = function() return recraft end,
        GetEnchantAllocation = function() if targetGUID then return target end end,
        GetAllocationItemGUID = function() return targetGUID end}
    function form:GetTransaction() return transaction end
    local targetButton = widget(form)
    form.enchantSlot = {Button = targetButton}
    function GameTooltip:GetPrimaryTooltipInfo() return getter end
    local function outputTooltip(recipeID, guid)
        getter = {getterName = "GetRecipeResultItem", getterArgs = {recipeID, {}, guid}}
        GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {"Blizzard enchant tooltip"}
        tooltipPostCall(GameTooltip)
        return GameTooltip.lines
    end
    local function targetTooltip(guid, itemID)
        getter = {getterName = "GetItemByGUID", getterArgs = {guid}}
        GameTooltip.owner, GameTooltip.lines = targetButton, {"Blizzard target tooltip"}
        tooltipPostCall(GameTooltip, {type = Enum.TooltipDataType.Item, id = itemID})
        return GameTooltip.lines
    end
    form:Init(id)
    form.info.isEnchantingRecipe, form.info.name = true, "Fixture enchant"
    form.recipeSchematic.recipeType, form.recipeSchematic.isRecraft = Enum.TradeskillRecipeType.Enchant, false
    flush()
    assert(outputTooltip(id)[2] == addon.L.enchanting.nativeApplicationOutput and form.OutputIcon.Count:GetText() == ""
        and not observed[id] and addon.CraftOutputNative.GetSelectedOutput(id) == nil,
        "A known native enchant describes one application without exposing stock or planning output")
    assert(#outputTooltip(101) == 1, "A cached result tooltip for a different recipe cannot show this enchant")

    GameTooltip.shown = false
    form.OutputIcon.scripts.OnEnter()
    flush()
    assert(locationTooltip:IsShown() and locationTooltip.lines[1] == "Fixture enchant"
        and locationTooltip.lines[2] == addon.L.enchanting.nativeApplicationOutput,
        "An enchant with no stock result tooltip retains its verified application description")

    targetGUID, targetItem = "Item-equipment", 5012
    form:UpdateDetailsStats()
    flush()
    assert(targetTooltip(targetGUID, targetItem)[2] == addon.L.enchanting.nativeApplicationOutput)
    targetGUID = "Item-other-equipment"
    assert(#targetTooltip("Item-equipment", targetItem) == 1,
        "A cached target tooltip cannot borrow the effect for another copy of the same item")
    targetGUID, targetItem = "Item-vellum", 38682
    form:UpdateDetailsStats()
    flush()
    assert(locationTooltip.lines[2] == addon.L.enchanting.nativeScrollOutput)
    assert(outputTooltip(id, targetGUID)[2] == addon.L.enchanting.nativeScrollOutput
        and targetTooltip(targetGUID, targetItem)[2] == addon.L.enchanting.nativeScrollOutput,
        "The exact target's native storage capability identifies the scroll result in both tooltips")
    assert(#outputTooltip(id, "Item-equipment") == 1 and #targetTooltip(targetGUID, 5012) == 1)
    form.OutputIcon.scripts.OnLeave()
    assert(not locationTooltip:IsShown())

    recraft = true
    assert(#targetTooltip(targetGUID, targetItem) == 1)
    recraft, resolvedID = false, 101
    assert(#targetTooltip(targetGUID, targetItem) == 1)
    resolvedID, localCraft = id, false
    assert(#targetTooltip(targetGUID, targetItem) == 1)
    localCraft, foreign = true, true
    assert(#targetTooltip(targetGUID, targetItem) == 1 and #outputTooltip(id, targetGUID) == 1,
        "An exact-looking linked native form cannot supply personal output")
    foreign = false
    Enum, Professions, C_TradeSkillUI = oldEnum, oldProfessions, oldAPI
    form.GetTransaction, form.enchantSlot = oldGetTransaction, oldTargetSlot
    GameTooltip.GetPrimaryTooltipInfo, GameTooltip.shown = oldPrimary, oldShown
    form:Init(101, true)
    flush()
end

do
    local id, product = 390001, 191234
    local guid, orderID, selectedID = "Item-first", nil, id
    local rank, concentration, localCraft, ownedLocation = 4, true, true, true
    local oldEnum, oldProfessions, oldAPI, oldItemAPI, oldTooltipAPI = Enum, Professions, C_TradeSkillUI, C_Item, C_TooltipInfo
    local oldTransaction, oldSlot, oldPrimary = form.GetTransaction, form.recraftSlot, GameTooltip.GetPrimaryTooltipInfo
    local oldOperation, oldOverride = form.GetRecipeOperationInfo, form.GetOutputOverrideQualityID
    local modified, location = {}, {}
    local overrides, getter, operations = {701, 702, 703, 704}, nil, 0
    local function resultLink(value) return ("|Hitem:%d:%d|h[Recrafted item]|h"):format(product, value) end
    Enum = {TradeskillRecipeType = {Item = 1}, TooltipDataType = {Item = 0}}
    Professions = {InLocalCraftingMode = function() return localCraft end}
    C_TradeSkillUI = {
        GetCraftingOperationInfo = function(recipeID, rows, targetGUID, concentrated)
            assert(recipeID == id and rows == modified and targetGUID == guid and concentrated == concentration)
            operations = operations + 1
            return {recipeID = id, isQualityCraft = true, craftingQuality = rank}
        end,
        GetItemCraftedQualityByItemInfo = function(link) if link == resultLink(rank) then return rank end end,
    }
    C_Item = {GetItemLocation = function(targetGUID) if ownedLocation and targetGUID == guid then return location end end,
        GetItemGUID = function(target) if target == location then return guid end end,
        GetItemID = function(target) if target == location then return product end end}
    C_TooltipInfo = {GetRecipeResultItem = function(recipeID, rows, targetGUID, level, override)
        assert(recipeID == id and rows == modified and targetGUID == guid and level == nil and override == overrides[rank])
        return {type = Enum.TooltipDataType.Item, id = product, hyperlink = resultLink(rank)}
    end}
    local transaction = {GetRecipeID = function() return selectedID end,
        GetRecipeSchematic = function() return form.recipeSchematic end,
        HasRecraftAllocation = function() return guid ~= nil or orderID ~= nil end,
        GetRecraftAllocation = function() return guid, orderID end,
        GetAllocationItemGUID = function() return guid end,
        CreateCraftingReagentInfoTbl = function() return modified end,
        IsApplyingConcentration = function() return concentration end}
    function form:GetTransaction() return transaction end
    function form:GetRecipeOperationInfo() error("the native form helper can mutate Concentration") end
    function form:GetOutputOverrideQualityID() error("the native override helper can mutate Concentration") end
    form:Init(id, true)
    form.OutputIcon:SetShown(false)
    form.info.supportsQualities, form.info.qualityIDs = true, overrides
    form.recipeSchematic.recipeType, form.recipeSchematic.isRecraft = Enum.TradeskillRecipeType.Item, true
    local input, output = widget(form), widget(form)
    form.recraftSlot = {InputSlot = input, OutputSlot = output}
    function GameTooltip:GetPrimaryTooltipInfo() return getter end
    local function hover(owner, targetGUID, recipeID, item)
        getter = owner == output and {getterName = "GetRecipeResultItem", getterArgs = {recipeID, modified, targetGUID}}
            or {getterName = "GetItemByGUID", getterArgs = {targetGUID}}
        GameTooltip.owner, GameTooltip.lines = owner, {"Blizzard recraft"}
        tooltipPostCall(GameTooltip, {type = Enum.TooltipDataType.Item, id = item or product})
        return GameTooltip.lines
    end
    flush()
    assert(hover(output, guid, id)[2] == addon.L.craftOutputOneRecraft and operations == 0)
    local inputLines = hover(input, guid)
    assert(inputLines[2] == addon.L.craftOutputOneRecraft
        and inputLines[3] == addon.L.craftOutputProjectedQuality:format(4, resultLink(4)) and operations == 1,
        "The existing item has one recraft and the input tooltip can show the exact native projected result")
    rank, concentration = 3, false
    assert(hover(input, guid)[3] == addon.L.craftOutputProjectedQuality:format(3, resultLink(3)) and operations == 2)
    form.info.unlockedRecipeLevel = 2
    assert(#hover(input, guid) == 2 and operations == 2,
        "An adjustable-level result keeps the one recraft label without a level-less quality prediction")
    form.info.unlockedRecipeLevel = nil

    guid = "Item-second"
    assert(#hover(input, "Item-first") == 1 and #hover(output, "Item-first", id) == 1,
        "The same item ID cannot borrow a different selected target's recraft")
    assert(#hover(output, guid, id - 1) == 1 and #hover(output, guid, id, product + 1) == 1)
    selectedID = id - 1
    assert(#hover(input, guid) == 1)
    selectedID, orderID = id, "order-77"
    assert(#hover(output, guid, id) == 1)
    orderID, ownedLocation = nil, false
    assert(#hover(input, guid) == 1)
    ownedLocation, localCraft = true, false
    assert(#hover(input, guid) == 1)
    localCraft, foreign = true, true
    assert(#hover(output, guid, id) == 1)
    foreign = false
    assert(addon.CraftOutputNative.GetSelectedOutput(id) == nil and observed[id] == nil and operations == 2,
        "The recraft output never enters personal item planning or observations")

    form.OutputIcon:SetShown(true)
    form.GetTransaction, form.recraftSlot, GameTooltip.GetPrimaryTooltipInfo = oldTransaction, oldSlot, oldPrimary
    form.GetRecipeOperationInfo, form.GetOutputOverrideQualityID = oldOperation, oldOverride
    Enum, Professions, C_TradeSkillUI, C_Item, C_TooltipInfo = oldEnum, oldProfessions, oldAPI, oldItemAPI, oldTooltipAPI
    form:Init(101, true)
    flush()
end

-- Personal exact output is transient and updates for allocation changes even
-- when the recipe spell, resulting item and crafting quality stay the same.
local native = addon.CraftOutputNative
local variant, allocatedItem, concentrated, guaranteed = 303, 601, false, false
addon.CraftOutputModern = {ReadSelectedOutput = function(recipeID, selectedForm)
    assert(selectedForm == form, "Only the exact personal form may read a quality preview")
    if recipeID ~= 101 then return end
    return {recipeID = recipeID, itemID = variant, craftingQuality = 2, qualityID = 5,
        hyperlink = "|Hitem:" .. variant .. "|h[Selected variant]|h", applyConcentration = concentrated,
        reagents = {{itemID = allocatedItem, quantity = 2}}, qualityGuaranteed = guaranteed}, {recipeID = recipeID, units = 4}
end}
assert(native.GetSelectedOutput(101) == nil)
form:Init(101)
form:UpdateDetailsStats({recipeID = 101, units = 99})
flush()
local quality = assert(native.GetSelectedOutput(101))
assert(quality.itemID == 303 and quality.outputMin == 4 and quality.outputMax == 4 and quality.profile.bonusPossible)
assert(quality.reagents[1].itemID == 601 and quality.reagents[1].quantity == 2)
assert(native.GetSelectedOutput(102) == nil and #selectedEvents == 1 and selectedEvents[1] == 101)
assert(form.OutputIcon.Count:GetText() == "4", "The exact quality operation is used for the native quantity profile")
GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {}
tooltipPostCall(GameTooltip)
assert(GameTooltip.lines[2] == addon.L.craftOutputSelectedQuality:format(2, quality.hyperlink))

allocatedItem = 602
form:UpdateDetailsStats()
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "The old quantity and quality are invalidated before the queued refresh")
assert(native.GetSelectedOutput(101).reagents[1].itemID == 602, "The direct snapshot reads the live allocation")
flush()
assert(#selectedEvents == 2, "Same-quality material changes notify FlowCraft for pricing")
event("CRAFTING_DETAILS_UPDATE")
flush()
assert(#selectedEvents == 2, "Identical allocation snapshots do not notify again")
guaranteed = true
form:UpdateDetailsStats()
flush()
assert(native.GetSelectedOutput(101).qualityGuaranteed and #selectedEvents == 3)
variant, concentrated = 304, true
form:UpdateDetailsStats()
flush()
assert(native.GetSelectedOutput(101).applyConcentration and #selectedEvents == 4)

foreign = true
assert(native.GetSelectedOutput(101) == nil)
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "A foreign session cannot retain the previous personal output or quality")
event("TRADE_SKILL_UPDATE")
flush()
assert(#selectedEvents == 5 and selectedEvents[5] == 101)
foreign = false
form:Init(101, true)
flush()
assert(native.GetSelectedOutput(101) == nil and #selectedEvents == 5)

C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
    if id == 78866 or id == namedSpell then return {parentProfessionID = 171} end
    if id == 169092 then return {parentProfessionID = 333, professionID = 2488} end
    if id == researchSpell then return {parentProfessionID = 773} end
    if id == gemSpell then return {parentProfessionID = 755} end
end}
form:Init(78866)
form.recipeSchematic.outputItemID, form.recipeSchematic.quantityMin, form.recipeSchematic.quantityMax = nil, nil, nil
flush()
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(GameTooltip.lines[1] == "Zone output  52328" and GameTooltip.lines[2] == "Observed location output  3")
GameTooltip.shown = false
form.OutputIcon.scripts.OnEnter()
flush()
assert(locationTooltip:IsShown() and locationTooltip.owner == form.OutputIcon and locationTooltip.lines[2] == "Zone output  52328",
    "A missing stock tooltip still leaves the exact location result readable")
form.recipeSchematic.outputItemID, form.recipeSchematic.quantityMin, form.recipeSchematic.quantityMax = 52329, 1, 1
locationItem = nil
event("ZONE_CHANGED_INDOORS")
flush()
assert(locationTooltip:IsShown() and locationTooltip.lines[2] == "Output varies by zone")
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(GameTooltip.lines[1] == "Output varies by zone" and GameTooltip.lines[2] == "Observed location output  3")
assert(not locationTooltip:IsShown(), "The addon tooltip yields when Blizzard supplies native data")
form.OutputIcon.scripts.OnLeave()
assert(form.OutputIcon.Count:GetText() == "" and observed[78866] == nil and #selectedEvents == 7
    and selectedEvents[6] == 78866 and selectedEvents[7] == 78866)

Enum = {TradeskillRecipeType = {Item = 1, Enchant = 2}}
local selectedCrystalSpell, targetGUID, recraftAllocation, selectedRecipeType = 169092, nil, false, 1
local crystalTransaction = {
    GetRecipeID = function() return selectedCrystalSpell end,
    GetRecipeSchematic = function() return {recipeID = selectedCrystalSpell, recipeType = selectedRecipeType} end,
    HasRecraftAllocation = function() return recraftAllocation end,
    GetAllocationItemGUID = function() return targetGUID end,
}
form.GetTransaction = function() return crystalTransaction end
form:Init(169092)
form.info.name = "Temporal Crystal"
form.recipeSchematic.outputItemID = nil
form.OutputIcon.Count:SetText("2")
flush()
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(GameTooltip.lines[1] == "Temporal Crystal or Fractured Temporal Crystal\nDraenor Enchanting  640"
    and GameTooltip.lines[2] == "Observed crystal output  7" and native.GetSelectedOutput(169092) == nil)
assert(form.OutputIcon.Count:GetText() == "2" and observed[169092] == nil and #selectedEvents == 8
    and selectedEvents[8] == 169092)

GameTooltip.shown = false
form.OutputIcon.scripts.OnEnter()
flush()
assert(locationTooltip:IsShown() and locationTooltip.lines[1] == "Temporal Crystal")
crystalRank = 650
event("SKILL_LINES_CHANGED")
flush()
assert(locationTooltip.lines[2] == "Temporal Crystal or Fractured Temporal Crystal\nDraenor Enchanting  650",
    "The fallback refreshes the selected profession rank during a hover")
assert(#selectedEvents == 9 and selectedEvents[9] == 169092)
targetGUID = "enchant-target"
form:UpdateDetailsStats()
flush()
GameTooltip.lines = {}
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0 and not locationTooltip:IsShown(), "An enchant target cannot qualify a variable craft")
assert(#selectedEvents == 10 and selectedEvents[10] == 169092)
targetGUID, recraftAllocation = nil, true
form:UpdateDetailsStats()
flush()
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "A recraft allocation cannot qualify a variable craft")
recraftAllocation, selectedCrystalSpell = false, 101
form:UpdateDetailsStats()
flush()
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "The transaction must be for the exact selected spell")
selectedCrystalSpell, selectedRecipeType = 169092, Enum.TradeskillRecipeType.Enchant
form:UpdateDetailsStats()
flush()
tooltipPostCall(GameTooltip)
assert(#GameTooltip.lines == 0, "An enchanting operation is distinct from crafting a Temporal Crystal")
form.OutputIcon.scripts.OnLeave()
form:Init(101, true)
flush()

do
    local start = #selectedEvents
    local localCrafting = true
    local oldPrimary = GameTooltip.GetPrimaryTooltipInfo
    local currentReagent = 210801
    local function nativeAllocation()
        return {{dataSlotIndex = 0, quantity = 20, reagent = {itemID = currentReagent}}}
    end
    crystalTransaction.CreateCraftingReagentInfoTbl = nativeAllocation
    local resultData = {type = 0, id = 202}
    local resultQuery = {getterName = "GetRecipeResultItem", getterArgs = {namedSpell, nativeAllocation()}, tooltipData = resultData}
    GameTooltip.GetPrimaryTooltipInfo = function() return resultQuery end
    Professions = {InLocalCraftingMode = function() return localCrafting end}
    addon.CraftOutputModern.ReadSelectedVariableOperation = function(id, selected)
        assert(id == namedSpell and selected == form, "Named transmutation reads only the current personal allocation")
        return {recipeID = id, craftingQuality = namedQuality}, selected:GetRecipeInfo()
    end
    addon.CraftOutputThaumaturgy = {ReadVariableTransmutationQuality = function(material, info, operation)
        assert(material.recipeID == namedSpell and info.recipeID == namedSpell and operation.recipeID == namedSpell)
        return operation.craftingQuality
    end}
    selectedCrystalSpell, selectedRecipeType = namedSpell, Enum.TradeskillRecipeType.Item
    form:Init(namedSpell)
    form.info.supportsCraftingStats, form.info.supportsQualities = true, true
    form.info.name = "Mercurial Coalescence"
    assert(native.GetSelectedVariableOutput(namedSpell).transmutation.craftingQuality == 2,
        "FlowCraft can read the exact selected operation before any native paint")
    flush()
    assert(#selectedEvents == start + 1 and selectedEvents[#selectedEvents] == namedSpell)
    assert(observed[namedSpell] == nil and native.GetSelectedOutput(namedSpell) == nil,
        "A variable operation never becomes a fixed output or stored sample")
    GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {}
    tooltipPostCall(GameTooltip, resultData)
    assert(GameTooltip.lines[1] == "Materials vary\nOperation quality  2")

    GameTooltip.shown = false
    form.OutputIcon.scripts.OnEnter()
    flush()
    assert(locationTooltip:IsShown() and locationTooltip.lines[2] == "Materials vary\nOperation quality  2")
    namedQuality, currentReagent = 3, 210802
    form:UpdateDetailsStats({recipeID = namedSpell, craftingQuality = 1})
    GameTooltip.lines = {}
    tooltipPostCall(GameTooltip, resultData)
    assert(#GameTooltip.lines == 0 and not locationTooltip:IsShown(),
        "A pending allocation change cannot display the old native quality or fallback")
    assert(native.GetSelectedVariableOutput(namedSpell).transmutation.craftingQuality == 3)
    flush()
    assert(#selectedEvents == start + 2 and selectedEvents[#selectedEvents] == namedSpell
        and locationTooltip.lines[2] == "Materials vary\nOperation quality  3",
        "The current allocation wins over an older same-recipe stats callback")
    tooltipPostCall(GameTooltip, resultData)
    assert(#GameTooltip.lines == 0, "The stock tooltip still holds the previous allocation after the selection has refreshed")
    resultQuery.getterArgs[2] = nativeAllocation()
    resultQuery.getterArgs[1] = namedSpell + 1
    tooltipPostCall(GameTooltip, resultData)
    assert(#GameTooltip.lines == 0, "A cached stock tooltip for another recipe cannot display the selected forecast")
    resultQuery.getterArgs[1] = namedSpell
    tooltipPostCall(GameTooltip, resultData)
    assert(GameTooltip.lines[1] == "Materials vary\nOperation quality  3" and not locationTooltip:IsShown(),
        "A fresh native result tooltip shows the forecast for its own allocation")

    namedBonus = true
    event("TRAIT_CONFIG_UPDATED")
    flush()
    assert(#selectedEvents == start + 3 and locationTooltip.lines[2] == "Materials vary\nOperation quality  3\nEarned transmutation byproduct")
    event("TRAIT_CONFIG_UPDATED")
    flush()
    assert(#selectedEvents == start + 3, "Equivalent earned effects don't republish a snapshot")
    local stockRefreshes = 0
    GameTooltip.RefreshDataNextUpdate = function(self)
        assert(self.owner == form.OutputIcon)
        stockRefreshes = stockRefreshes + 1
        self.lines = {}
        tooltipPostCall(self, resultData)
    end
    GameTooltip.shown = true
    namedBonus = false
    event("TRAIT_CONFIG_UPDATED")
    flush()
    assert(#selectedEvents == start + 4 and stockRefreshes == 1 and not locationTooltip:IsShown()
        and GameTooltip.lines[1] == "Materials vary\nOperation quality  3",
        "An open Blizzard tooltip asks the native data handler to refresh changed extra output")
    form.isRecraftOverride = true
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    form:UpdateDetailsStats()
    flush()
    assert(#selectedEvents == start + 5 and selectedEvents[#selectedEvents] == namedSpell and stockRefreshes == 2
        and #GameTooltip.lines == 0 and not locationTooltip:IsShown())
    GameTooltip.RefreshDataNextUpdate, GameTooltip.shown = nil, false
    form.isRecraftOverride = nil
    localCrafting = false
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    localCrafting, foreign = true, true
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    foreign, form.info.learned = false, false
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    form.info.learned, recraftAllocation = true, true
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    recraftAllocation, selectedCrystalSpell = false, 101
    assert(native.GetSelectedVariableOutput(namedSpell) == nil)
    form.OutputIcon.scripts.OnLeave()
    form:Init(101, true)
    flush()
    assert(#selectedEvents == start + 5, "Rejected contexts remain cleared")
    GameTooltip.GetPrimaryTooltipInfo, crystalTransaction.CreateCraftingReagentInfoTbl = oldPrimary, nil
end

do
    local localCrafting = true
    Professions = {InLocalCraftingMode = function() return localCrafting end}
    local cases = {{id = researchSpell, kind = "research", text = "Random Inscription output; may discover a recipe"},
        {id = gemSpell, kind = "gem-cut", text = "Normal or Perfect gem"}}
    for _, case in ipairs(cases) do
        local start = #selectedEvents
        selectedCrystalSpell, selectedRecipeType = case.id, Enum.TradeskillRecipeType.Item
        form:Init(case.id)
        if case.kind == "research" then form.recipeSchematic.outputItemID = nil end
        flush()
        assert(native.GetSelectedVariableOutput(case.id).kind == case.kind and observed[case.id] == nil)
        assert(#selectedEvents == start + 1 and selectedEvents[#selectedEvents] == case.id)
        GameTooltip.lines = {}
        tooltipPostCall(GameTooltip)
        assert(GameTooltip.lines[1] == case.text, "Exact variable output belongs on the personal result tooltip")
        if case.kind == "gem-cut" then
            perfectMastery = true
            event("SPELLS_CHANGED")
            flush()
            assert(native.GetSelectedVariableOutput(case.id).perfectionKnown and #selectedEvents == start + 2)
            GameTooltip.lines = {}
            tooltipPostCall(GameTooltip)
            assert(GameTooltip.lines[1] == case.text .. "\nGem Perfection known")
        end
        localCrafting = false
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        localCrafting, recraftAllocation = true, true
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        recraftAllocation, selectedCrystalSpell = false, 101
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        selectedCrystalSpell, targetGUID = case.id, "external-target"
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        targetGUID, form.isRecraftOverride = nil, true
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        form.isRecraftOverride, form.isInspection = nil, true
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        form.isInspection, form.info.learned = nil, false
        assert(native.GetSelectedVariableOutput(case.id) == nil)
        form:Init(101, true)
        flush()
    end
end

-- The displayed rank may differ from the actual order spell. Blizzard sends the order spell
-- and the crafter-supplied modified reagents when submitting the craft.
local beforeOrders = #selectedEvents
Enum = {CraftingOrderState = {Created = 1, Claimed = 2, Fulfilled = 3}, TradeskillRecipeType = {Item = 1},
    TradeskillSlotDataType = {ModifiedReagent = 1, Reagent = 2}}
local states = Enum.CraftingOrderState
local function transaction(recipeID, quantity, reagentSlots)
    return {
        GetRecipeID = function() return recipeID end,
        GetRecipeSchematic = function()
            return {recipeID = recipeID, recipeType = Enum.TradeskillRecipeType.Item, outputItemID = 414,
                quantityMin = quantity, quantityMax = quantity, hasCraftingOperationInfo = true}
        end,
        CreateCraftingReagentInfoTblIf = function(self, predicate)
            local filtered = {}
            for i, slot in ipairs(reagentSlots) do
                if predicate({reagentSlotSchematic = {dataSlotType = slot}}, i) then filtered[#filtered + 1] = i end
            end
            return filtered
        end,
        IsApplyingConcentration = function() return true end,
    }
end
ProfessionsFrame.OrdersPage = widget(ProfessionsFrame)
local orderView = widget(ProfessionsFrame.OrdersPage)
ProfessionsFrame.OrdersPage.OrderView = orderView
orderView.OrderDetails = widget(orderView)
local orderForm = widget(orderView.OrderDetails)
orderView.OrderDetails.SchematicForm = orderForm
orderForm.OutputIcon = widget(orderForm)
orderForm.OutputIcon.Count = widget(orderForm.OutputIcon)
orderForm.OutputIcon.Count:SetText("2")
orderForm.GetRecipeInfo = function() return {recipeID = 204, learned = true} end
orderForm.UpdateDetailsStats = function() end
orderForm.transaction = transaction(204, 2, {1, 1, 2})
orderForm.recipeSchematic = orderForm.transaction:GetRecipeSchematic()
orderView.reagentSlotProvidedByCustomer = {[1] = true}
orderView.order = {orderID = "order-511", orderState = states.Created, spellID = 201}
local claimed, apiCalls, correctOperation = nil, 0, true
C_CraftingOrders = {GetClaimedOrder = function() return claimed end}
C_TradeSkillUI = {
    GetRecipeSchematic = function(recipeID, isRecraft)
        assert(recipeID == 201 and isRecraft == false)
        return transaction(201, 2):GetRecipeSchematic()
    end,
    GetCraftingOperationInfoForOrder = function(recipeID, reagents, orderID, concentration)
        assert(recipeID == 201 and orderID == "order-511" and concentration)
        assert(#reagents == 1 and reagents[1] == 2, "Customer and regular reagent slots must be excluded")
        apiCalls = apiCalls + 1
        return {recipeID = correctOperation and recipeID or 204, rating = 29}
    end,
}

local function tooltipFor(icon, tooltipData)
    GameTooltip.owner, GameTooltip.lines = icon, {}
    tooltipPostCall(GameTooltip, tooltipData)
    return GameTooltip.lines
end

event("ADDON_LOADED", "Blizzard_Professions")
flush()
assert(apiCalls == 0 and tooltipFor(orderForm.OutputIcon)[1] == "Base output per craft  2")
orderView.order.orderState = states.Claimed
claimed = {orderID = "order-511", spellID = 201}
orderForm:UpdateDetailsStats({recipeID = 201, rating = 999})
flush()
local orderLines = tooltipFor(orderForm.OutputIcon)
assert(apiCalls == 1 and orderLines[1] == "Output per craft  2" and orderLines[2] == "Possible extra output")
assert(#orderLines == 2 and observed[201] == nil and orderForm.OutputIcon.Count:GetText() == "2")
do
    local oldPrimary, oldTypes = GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType
    local shownItem = orderForm.recipeSchematic.outputItemID
    Enum.TooltipDataType = {Item = 0}
    local data, args = {type = 0, id = shownItem}, {204, {}}
    local query = {getterName = "GetRecipeResultItem", getterArgs = args, tooltipData = data}
    GameTooltip.GetPrimaryTooltipInfo = function() return query end
    local function hover() return tooltipFor(orderForm.OutputIcon, data) end
    assert(hover()[1] == "Output per craft  2" and #hover() == 2,
        "A proven stock higher-rank hover shows the actual ordered lower-rank quantity")
    args[1] = 201
    assert(#hover() == 0, "A different stock getter recipe cannot inherit the claimed result")
    args[1], args[4] = 204, 2
    assert(#hover() == 0, "A different stock getter level cannot inherit the claimed result")
    args[4], data.id = nil, shownItem + 1
    assert(#hover() == 0, "An unrelated item cannot inherit the claimed result")
    data.id = shownItem
    local oldOrder, oldClaimed = orderView.order, claimed
    orderView.order = {orderID = oldOrder.orderID, orderState = oldOrder.orderState, spellID = oldOrder.spellID}
    assert(#hover() == 0, "Rebuilding even the same order identity invalidates the old order's operation")
    orderView.order, claimed = oldOrder, {orderID = "elsewhere", spellID = oldOrder.spellID}
    assert(#hover() == 0, "An order whose claim changed cannot retain the previous actor's forecast")
    claimed, oldOrder.orderState = oldClaimed, states.Created
    assert(#hover() == 0, "Changing an order's state in place immediately removes its claimed output")
    oldOrder.orderState = states.Claimed
    local oldConcentration = orderForm.transaction.IsApplyingConcentration
    orderForm.transaction.IsApplyingConcentration = function() return false end
    assert(#hover() == 0, "Changing Concentration immediately invalidates the old operation")
    orderForm.transaction.IsApplyingConcentration = oldConcentration
    assert(hover()[1] == "Output per craft  2")
    GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType = oldPrimary, oldTypes
end
correctOperation = false
event("CRAFTINGORDERS_CLAIMED_ORDER_UPDATED")
flush()
assert(apiCalls == 2 and tooltipFor(orderForm.OutputIcon)[1] == "Base output per craft  2")
foreign = true
event("TRADE_SKILL_UPDATE")
flush()
assert(apiCalls == 2 and #tooltipFor(orderForm.OutputIcon) == 0)
foreign = false
orderForm.isInspection = true
event("TRADE_SKILL_UPDATE")
flush()
assert(apiCalls == 2 and #tooltipFor(orderForm.OutputIcon) == 0)
orderForm.isInspection = false
orderView.order.isFulfillable = true
event("CRAFTINGORDERS_CLAIMED_ORDER_UPDATED")
flush()
assert(apiCalls == 2 and #tooltipFor(orderForm.OutputIcon) == 0)
orderView.order.isFulfillable = nil
claimed = {orderID = "another-order", spellID = 201}
event("CRAFTINGORDERS_CLAIMED_ORDER_UPDATED")
flush()
assert(apiCalls == 2 and tooltipFor(orderForm.OutputIcon)[1] == "Base output per craft  2")

orderForm.transaction = transaction(201, 2, {1, 1, 2})
orderForm.recipeSchematic = transaction(201, 3):GetRecipeSchematic()
claimed = {orderID = "order-511", spellID = 201}
Professions = {InLocalCraftingMode = function() return false end}
event("CRAFTINGORDERS_CLAIMED_ORDER_UPDATED")
flush()
assert(apiCalls == 2 and tooltipFor(orderForm.OutputIcon)[1] == "Base output per craft  3")

local allowOrderLink = true
local orderLink = "|Hitem:418|h[Confirmed order variant]|h"
addon.CraftOutputModern.ReadClaimedOrderOutput = function(view, operation, reagents, orderID, concentration)
    assert(view == orderView and operation.recipeID == 201 and operation.rating == 29)
    assert(orderID == "order-511" and concentration == true and #reagents == 1 and reagents[1] == 2)
    if allowOrderLink then return {recipeID = 201, itemID = 418, craftingQuality = 3, hyperlink = orderLink} end
end
correctOperation = true
Professions.InLocalCraftingMode = function() return true end
event("CRAFTINGORDERS_CLAIMED_ORDER_UPDATED")
flush()
orderLines = tooltipFor(orderForm.OutputIcon)
assert(apiCalls == 3 and orderLines[1] == "Output per craft  3"
    and orderLines[2] == addon.L.craftOutputSelectedQuality:format(3, orderLink))
assert(orderLines[3] == "Possible extra output" and #orderLines == 3)
assert(native.GetSelectedOutput(201) == nil and #selectedEvents == beforeOrders and observed[201] == nil,
    "A claimed order's quality is confined to its native tooltip")

allowOrderLink = false
orderForm:UpdateDetailsStats()
assert(#tooltipFor(orderForm.OutputIcon) == 0, "Allocation changes remove the old order quality before the refresh")
flush()
orderLines = tooltipFor(orderForm.OutputIcon)
assert(apiCalls == 4 and #orderLines == 2 and orderLines[2] == "Possible extra output",
    "When the order tooltip API cannot verify a link the operation's quantity and bonus remain available")

allowOrderLink = true
orderForm:UpdateDetailsStats()
flush()
assert(apiCalls == 5 and #tooltipFor(orderForm.OutputIcon) == 3)
claimed = nil
event("CRAFTINGORDERS_CLAIMED_ORDER_REMOVED")
assert(#tooltipFor(orderForm.OutputIcon) == 0, "Released orders clear the prior result before the next refresh")
flush()
assert(apiCalls == 5 and tooltipFor(orderForm.OutputIcon)[1] == "Base output per craft  3")

ProfessionsCustomerOrdersFrame = widget()
local customerForm = widget(ProfessionsCustomerOrdersFrame)
ProfessionsCustomerOrdersFrame.Form = customerForm
customerForm.OutputIcon = widget(customerForm)
customerForm.transaction = transaction(301, 5)
customerForm.order = {spellID = 301}
event("ADDON_LOADED", "Blizzard_ProfessionsCustomerOrders")
flush()
foreign = true
assert(tooltipFor(customerForm.OutputIcon)[1] == "Base output per craft  5")
do
    local oldTypes, oldPrimary = Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo
    Enum.TooltipDataType = {Item = 0}
    local product = customerForm.transaction:GetRecipeSchematic().outputItemID
    local data, args = {type = 0, id = product}, {301, {}}
    local query = {getterName = "GetRecipeResultItem", getterArgs = args, tooltipData = data}
    GameTooltip.GetPrimaryTooltipInfo = function() return query end
    local function hover() return tooltipFor(customerForm.OutputIcon, data) end
    assert(#hover() == 1 and hover()[1] == "Base output per craft  5")
    args[1] = 201
    assert(#hover() == 0, "A stale customer tooltip cannot use a different recipe's current base")
    args[1], args[3] = 301, "customer-recraft"
    assert(#hover() == 0, "A customer recraft target cannot qualify an ordinary item forecast")
    args[3], data.id = nil, product + 1
    assert(#hover() == 0, "Customer output is keyed to the exact stock item family")
    Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo = oldTypes, oldPrimary
end
customerForm.order.orderID, customerForm.order.orderState = "order-511", states.Claimed
assert(#tooltipFor(customerForm.OutputIcon) == 1 and apiCalls == 5 and observed[301] == nil)
customerForm.order.orderState = states.Fulfilled
assert(#tooltipFor(customerForm.OutputIcon) == 0, "Completed customer output should stay in Blizzard's receipt")
customerForm.order.orderState, customerForm.order.isRecraft = states.Created, true
assert(#tooltipFor(customerForm.OutputIcon) == 0, "Customer recrafts should have no new item output")

do
    local oldOrder, oldTransaction = orderView.order, orderForm.transaction
    local oldCustomerOrder, oldCustomerTransaction = customerForm.order, customerForm.transaction
    local oldPrimary, oldItemAPI = GameTooltip.GetPrimaryTooltipInfo, C_Item
    local oldTooltipTypes = Enum.TooltipDataType
    Enum.TooltipDataType = {Item = 0}
    local original = "|Hitem:456:0:1|h[Original gear]|h"
    local upgraded = "|Hitem:456:0:2|h[Recrafted gear]|h"
    local orderID, recipeID, guid = "recraft-456", 201, "Item-fixture-456"
    local order = {orderID = orderID, orderState = states.Created, isRecraft = true, spellID = recipeID,
        recraftItemHyperlink = original, outputItemHyperlink = upgraded}
    local schematic = {isRecraft = true, recipeType = Enum.TradeskillRecipeType.Item}
    local currentID, allocationOrderID, allocationGUID = recipeID, orderID, nil
    local recraftTransaction = {
        GetRecipeID = function() return currentID end,
        GetRecipeSchematic = function() return schematic end,
        GetRecraftAllocation = function() return allocationGUID, allocationOrderID end,
    }
    local crafterSlots = {InputSlot = widget(orderForm), OutputSlot = widget(orderForm)}
    local customerSlots = {InputSlot = widget(customerForm), OutputSlot = widget(customerForm)}
    orderView.order, orderForm.transaction, orderForm.isRecraft = order, recraftTransaction, true
    orderForm.recraftSlot, customerForm.RecraftSlot = crafterSlots, customerSlots
    local getter, arguments
    GameTooltip.GetPrimaryTooltipInfo = function() return {getterName = getter, getterArgs = arguments} end
    local function recraftTooltip(icon, method, args, item)
        getter, arguments = method, args
        return tooltipFor(icon, {type = Enum.TooltipDataType.Item, id = item or 456})
    end
    local selectedBefore = #selectedEvents
    local hint = addon.L.craftOutputOneRecraft
    foreign = false
    assert(recraftTooltip(crafterSlots.InputSlot, "GetHyperlink", {upgraded})[1] == hint)
    assert(#recraftTooltip(crafterSlots.InputSlot, "GetHyperlink", {original}) == 0,
        "A recraft order input hover must match the exact displayed link even when the item ID matches")
    assert(recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID})[1] == hint)
    assert(#recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, "old-order"}) == 0)
    currentID = 204
    assert(#recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID}) == 0)
    currentID, order.orderState = recipeID, states.Claimed
    assert(recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID})[1] == hint)
    order.isFulfillable = true
    assert(#recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID}) == 0)
    order.isFulfillable, foreign = nil, true
    assert(#recraftTooltip(crafterSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID}) == 0)

    customerForm.order, customerForm.transaction, customerForm.committed = order, recraftTransaction, true
    assert(recraftTooltip(customerSlots.InputSlot, "GetHyperlink", {original})[1] == hint)
    assert(recraftTooltip(customerSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID})[1] == hint)
    order.orderState = states.Fulfilled
    assert(#recraftTooltip(customerSlots.OutputSlot, "GetRecipeResultItemForOrder", {recipeID, {}, orderID}) == 0)

    customerForm.order = {isRecraft = true, spellID = recipeID}
    customerForm.committed, customerForm.recraftGUID = false, guid
    allocationOrderID, allocationGUID = nil, guid
    local location = {}
    C_Item = {GetItemLocation = function(candidate) if candidate == guid then return location end end,
        GetItemID = function(candidate) assert(candidate == location); return 456 end,
        GetItemGUID = function(candidate) assert(candidate == location); return guid end}
    assert(recraftTooltip(customerSlots.InputSlot, "GetItemByGUID", {guid})[1] == hint)
    assert(recraftTooltip(customerSlots.OutputSlot, "GetRecipeResultItem", {recipeID, {}, guid})[1] == hint)
    assert(#recraftTooltip(customerSlots.OutputSlot, "GetRecipeResultItem", {recipeID, {}, "old-item"}) == 0)
    customerForm.recraftGUID = nil
    assert(#recraftTooltip(customerSlots.InputSlot, "GetItemByGUID", {guid}) == 0)
    assert(#selectedEvents == selectedBefore and observed[recipeID] == nil and apiCalls == 5,
        "Work-order recrafts keep preview and history separate from personal production")

    GameTooltip.GetPrimaryTooltipInfo, C_Item = oldPrimary, oldItemAPI
    Enum.TooltipDataType = oldTooltipTypes
    orderView.order, orderForm.transaction, orderForm.isRecraft = oldOrder, oldTransaction, nil
    customerForm.order, customerForm.transaction, customerForm.committed = oldCustomerOrder, oldCustomerTransaction, nil
end

do
    local oldPrimary = GameTooltip.GetPrimaryTooltipInfo
    local oldTooltipTypes = Enum.TooltipDataType
    local oldGetSchematic = C_TradeSkillUI.GetRecipeSchematic
    local oldQualityItems = C_TradeSkillUI.GetRecipeQualityItemIDs
    Enum.TooltipDataType = {Item = 0}
    local browse = widget(ProfessionsCustomerOrdersFrame)
    local list = widget(browse)
    local scroll = widget(list)
    ProfessionsCustomerOrdersFrame.BrowseOrders, browse.RecipeList, list.ScrollBox = browse, list, scroll
    ProfessionsCustomerOrdersFrame.currentPage = browse
    local row = widget(scroll)
    local unrelated = widget(browse)
    row.option = {spellID = 301, itemID = 414}
    unrelated.option = row.option
    local indexed = true
    function scroll:FindFrameElementDataIndex(frame) if indexed and frame == row then return 14 end end

    local schematic = {recipeID = 301, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
        outputItemID = 414, quantityMin = 2, quantityMax = 5}
    local schematicReads = 0
    C_TradeSkillUI.GetRecipeSchematic = function(recipeID, isRecraft, level)
        assert(recipeID == 301 and isRecraft == false and level == nil)
        schematicReads = schematicReads + 1
        return schematic
    end
    C_TradeSkillUI.GetRecipeQualityItemIDs = function(recipeID)
        assert(recipeID == 301)
        return {418, 419}
    end
    local query = {getterName = "GetRecipeResultItem", getterArgs = {301, {}, [5] = 179}}
    GameTooltip.GetPrimaryTooltipInfo = function() return query end
    local function browseTooltip(element, itemID)
        return tooltipFor(element, {type = Enum.TooltipDataType.Item, id = itemID})
    end
    local base = addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(2, 5)
    assert(browseTooltip(row, 414)[1] == base)
    assert(browseTooltip(row, 418)[1] == base, "A verified quality variant uses the same base quantity range")
    assert(#browseTooltip(row, 420) == 0, "A result item outside the recipe must be ignored")
    assert(schematicReads == 3 and observed[301] == nil and apiCalls == 5,
        "Browse shows only the schematic and cannot sample any character's operation")
    indexed = false
    assert(#browseTooltip(row, 414) == 0, "A recycled row must still belong to the live list")
    indexed = true
    assert(#browseTooltip(unrelated, 414) == 0)
    list:SetShown(false)
    assert(#browseTooltip(row, 414) == 0)
    list:SetShown(true)
    ProfessionsCustomerOrdersFrame.currentPage = widget(ProfessionsCustomerOrdersFrame)
    assert(#browseTooltip(row, 414) == 0, "Other customer-order modes must not expose Browse forecasts")
    ProfessionsCustomerOrdersFrame.currentPage = browse
    query.getterArgs[1] = 201
    assert(#browseTooltip(row, 414) == 0)
    query.getterArgs[1], query.getterArgs[3] = 301, "old-recraft-target"
    assert(#browseTooltip(row, 414) == 0)
    query.getterArgs[3], query.getterArgs[4] = nil, 2
    assert(#browseTooltip(row, 414) == 0)
    query.getterArgs[4], query.getterArgs[2] = nil, {{itemID = 17}}
    assert(#browseTooltip(row, 414) == 0 and schematicReads == 3)
    query.getterArgs[2], schematic.isRecraft = {}, true
    assert(#browseTooltip(row, 414) == 0)

    GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType = oldPrimary, oldTooltipTypes
    C_TradeSkillUI.GetRecipeSchematic = oldGetSchematic
    C_TradeSkillUI.GetRecipeQualityItemIDs = oldQualityItems
    ProfessionsCustomerOrdersFrame.BrowseOrders, ProfessionsCustomerOrdersFrame.currentPage = nil, nil
end

do
    local oldPrimary, oldTypes = GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType
    local oldTarget, oldForeign = addon.enchantingTarget, foreign
    local provider = {}
    assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", provider)
    addon.CraftOutput.CraftResultCounts = provider.CraftOutput.CraftResultCounts

    Enum.TooltipDataType = {Item = 0}
    foreign = false
    local page = ProfessionsFrame.CraftingPage
    local log = widget(page)
    local scroll = widget(log)
    local row = widget(scroll)
    local container = widget(row)
    local icon = widget(container)
    local otherIcon = widget(container)
    page.CraftingOutputLog, log.ScrollBox, row.ItemContainer, container.Item = log, scroll, container, icon
    local activeRow = row
    function scroll:FindFrameElementDataIndex(frame) if frame == activeRow then return 7 end end
    local link = "|Hitem:418:1|h[First quality]|h"
    local otherLink = "|Hitem:418:2|h[Second quality]|h"
    local result = {itemID = 418, hyperlink = link, quantity = 2, multicraft = 3, firstCraftReward = false,
        isEnchant = false, childData = {{itemID = 418, quantity = 8}}, resourcesReturned = {{itemID = 418, quantity = 1}}}
    function row:GetElementData() return result end

    local itemTooltip = {type = Enum.TooltipDataType.Item, id = 418}
    local primary = {getterName = "GetHyperlink", getterArgs = {link}, tooltipData = itemTooltip}
    GameTooltip.GetPrimaryTooltipInfo = function() return primary end
    local function hover()
        return tooltipFor(icon, itemTooltip)
    end
    for _, target in ipairs({"retail", "forever"}) do
        addon.enchantingTarget = target
        local lines = hover()
        assert(#lines == 2 and lines[1] == addon.L.craftOutputLogResult:format(5)
            and lines[2] == addon.L.craftOutputResultMulticraft:format(2, 3),
            "The native result row totals the shown item and its Multicraft extra")
        tooltipPostCall(GameTooltip, {type = Enum.TooltipDataType.Item, id = 418})
        assert(#lines == 2, "A secondary item tooltip must not append a second result to the same hover")
    end
    addon.enchantingTarget = oldTarget
    assert(#tooltipFor(otherIcon, itemTooltip) == 0, "Other items in the log must not use the primary result")
    primary.getterArgs[1] = otherLink
    assert(#hover() == 0, "The same item ID with a different link cannot borrow the previous result")
    result.hyperlink, result.quantity, result.multicraft = otherLink, 4, 0
    local updated = hover()
    assert(#updated == 1 and updated[1] == addon.L.craftOutputLogResult:format(4),
        "A recycled log row uses its new native data, without retaining its prior Multicraft")
    activeRow = nil
    assert(#hover() == 0)
    activeRow = row
    result.firstCraftReward = true
    assert(#hover() == 0)
    result.firstCraftReward, result.isEnchant = false, true
    assert(#hover() == 0)
    result.isEnchant, result.multicraft = false, -1
    assert(#hover() == 0)
    result.multicraft, itemTooltip.id = 0, 419
    assert(#hover() == 0)
    itemTooltip.id, foreign = 418, true
    assert(#hover() == 0)
    foreign = false
    log:SetShown(false)
    assert(#hover() == 0)

    page.CraftingOutputLog, addon.CraftOutput.CraftResultCounts = nil, nil
    GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType, foreign = oldPrimary, oldTypes, oldForeign
end

do
    local oldAPI, oldProfessions, oldPrimary = C_TradeSkillUI, Professions, GameTooltip.GetPrimaryTooltipInfo
    local oldTypes, oldTarget, oldForeign = Enum.TooltipDataType, addon.enchantingTarget, foreign
    local oldInfo, oldSchematic = form.info, form.recipeSchematic
    local oldTx, oldLevel = form.GetTransaction, form.GetCurrentRecipeLevel
    local oldInspection, oldRecraft = form.isInspection, form.isRecraft
    Enum.TooltipDataType = {Item = 0}
    local inspection, ready, switching = false, true, false
    local localCraft, allocated, recrafting = false, nil, false
    local selected, level, levelSchematic = 301, nil, nil
    local baseSchematic = {recipeID = 301, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
        outputItemID = 414, quantityMin = 2, quantityMax = 5}
    form.info, form.recipeSchematic = {recipeID = 301, learned = true}, baseSchematic
    local tx = {
        GetRecipeID = function() return selected end,
        HasRecraftAllocation = function() return recrafting end,
        GetAllocationItemGUID = function() return allocated end,
    }
    form.GetTransaction, form.GetCurrentRecipeLevel = function() return tx end, function() return level end
    form.isInspection, form.isRecraft = inspection, false
    C_TradeSkillUI = {
        IsTradeSkillReady = function() return ready end,
        IsDataSourceChanging = function() return switching end,
        GetRecipeSchematic = function(id, isRecraft, requestedLevel)
            assert(id == 301 and isRecraft == false and requestedLevel == 2)
            return levelSchematic
        end,
        GetRecipeQualityItemIDs = function(id) assert(id == 301); return {414, 419} end,
    }
    Professions = {InLocalCraftingMode = function() return localCraft end}
    local itemTooltip = {type = Enum.TooltipDataType.Item, id = 414}
    local request = {getterName = "GetRecipeResultItem", getterArgs = {301, {}}, tooltipData = itemTooltip}
    GameTooltip.GetPrimaryTooltipInfo = function() return request end
    local function hover(owner)
        return tooltipFor(owner or form.OutputIcon, itemTooltip)
    end
    local baseHint = addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(2, 5)
    local before = #selectedEvents
    for _, target in ipairs({"retail", "forever"}) do
        addon.enchantingTarget = target
        assert(#hover() == 1 and hover()[1] == baseHint,
            "An exact external profession result can show the base range without using any personal perks")
    end
    addon.enchantingTarget = oldTarget
    localCraft, form.info.learned = true, false
    assert(hover()[1] == baseHint, "An unlearned recipe shows the exact schematic range")
    form.info.learned, form.isInspection = true, true
    assert(hover()[1] == baseHint, "An inspection can use the native range")
    form.isInspection = false
    assert(#hover() == 0, "A normal owned recipe is handled only by the personal path")
    localCraft, itemTooltip.id = false, 419
    assert(hover()[1] == baseHint)
    itemTooltip.id = 420
    assert(#hover() == 0, "An unrelated output item cannot borrow the range")
    itemTooltip.id, selected = 414, 302
    assert(#hover() == 0)
    selected, request.getterArgs[1] = 301, 302
    assert(#hover() == 0)
    request.getterArgs[1], request.getterArgs[3], allocated = 301, "not-a-fresh-craft", "not-a-fresh-craft"
    assert(#hover() == 0)
    request.getterArgs[3], allocated, recrafting = nil, nil, true
    assert(#hover() == 0)
    recrafting, switching = false, true
    assert(#hover() == 0)
    switching, ready = false, false
    assert(#hover() == 0)
    ready, level, request.getterArgs[4] = true, 2, 1
    assert(#hover() == 0)
    request.getterArgs[4] = 2
    assert(#hover() == 0, "The base schematic must not stand in for unavailable level data")
    levelSchematic = {recipeID = 301, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
        outputItemID = 418, quantityMin = 3, quantityMax = 6}
    itemTooltip.id = 418
    assert(hover()[1] == addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(3, 6))
    assert(#selectedEvents == before and not observed[301], "Base-only native views do not publish personal evidence")

    C_TradeSkillUI, Professions, GameTooltip.GetPrimaryTooltipInfo = oldAPI, oldProfessions, oldPrimary
    Enum.TooltipDataType, addon.enchantingTarget, foreign = oldTypes, oldTarget, oldForeign
    form.info, form.recipeSchematic, form.GetTransaction, form.GetCurrentRecipeLevel = oldInfo, oldSchematic, oldTx, oldLevel
    form.isInspection, form.isRecraft = oldInspection, oldRecraft
end

do
    local oldAPI, oldProfessions, oldBuild = C_TradeSkillUI, Professions, GetBuildInfo
    local oldPrimary, oldOutput, oldTarget = GameTooltip.GetPrimaryTooltipInfo, addon.CraftOutput, addon.enchantingTarget
    local oldInfo, oldSchematic, oldTx, oldStars = form.info, form.recipeSchematic, form.GetTransaction, form.Stars
    local oldForeign, oldRecraft = foreign, form.isRecraft
    foreign, form.isRecraft = false, false
    local provider = {target = "retail", L = addon.L}
    for _, module in ipairs({"CraftOutput", "CraftOutputRanks"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", provider)
    end
    local resolvedWithoutOperation
    provider.CraftOutputModern = {Read = function(_, context)
        resolvedWithoutOperation = context.skipOperation == true and not context.operationInfo
    end}
    addon.CraftOutput = provider.CraftOutput
    GetBuildInfo = function() return "12.1.7" end
    local rank, learnedRank, txID, crafting, changing = 3, 3, 188300, true, false
    local data = {type = 0}
    local primary = {getterName = "GetRecipeRankInfo", getterArgs = {188300, 3}, tooltipData = data}
    GameTooltip.GetPrimaryTooltipInfo = function() return primary end
    C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        IsDataSourceChanging = function() return changing end,
        GetRecipeInfo = function(id) if form.info.recipeID == id then return form.info end end,
        GetProfessionInfoByRecipeID = function() return {parentProfessionID = 171, professionID = 2479} end,
    }
    Professions = {
        InLocalCraftingMode = function() return crafting end,
        HasRecipeRanks = function(info) return info.previousRecipeID end,
        GetRecipeRank = function() return rank end,
        GetRecipeRankLearned = function() return learnedRank end,
    }
    form.Stars = widget(form)
    form.GetTransaction = function()
        return {GetRecipeID = function() return txID end,
            GetRecipeSchematic = function() return form.recipeSchematic end,
            HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() end}
    end
    local function choose(id, item, minimum, maximum, currentRank)
        txID, rank, learnedRank = id, currentRank, currentRank
        form.info = {recipeID = id, learned = true, previousRecipeID = id - 1}
        form.recipeSchematic = {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
            outputItemID = item, quantityMin = minimum, quantityMax = maximum}
        primary.getterArgs = {id, currentRank}
    end
    local function hover(owner)
        return tooltipFor(owner or form.Stars, data)
    end
    local before = #selectedEvents
    choose(188300, 127834, 1, 1, 3)
    local lines = hover()
    assert(#lines == 2 and lines[1] == "Output per craft  1" and lines[2] == addon.L.craftOutputBonusPossible,
        "The learned rank-three Legion recipe uses its exact extra-output rule")
    tooltipPostCall(GameTooltip, {type = 0})
    assert(#lines == 2, "Additional tooltip data cannot duplicate the rank details")
    primary.getterArgs[2] = 2
    assert(#hover() == 0)
    primary.getterArgs[2], learnedRank = 3, 2
    assert(#hover() == 0)
    learnedRank, txID = 3, 188299
    assert(#hover() == 0)
    txID, form.info.learned = 188300, false
    assert(#hover() == 0)
    form.info.learned, foreign = true, true
    assert(#hover() == 0)
    foreign, crafting = false, false
    assert(#hover() == 0)
    crafting, changing = true, true
    assert(#hover() == 0)
    changing = false
    assert(#hover(widget(form)) == 0)

    choose(188299, 127834, 1, 1, 2)
    assert(#hover() == 1 and resolvedWithoutOperation, "A rank-two recipe cannot inherit the rank-three bonus")
    choose(188802, 141323, 1, 1, 3)
    lines = hover()
    assert(#lines == 1 and lines[1]:find(addon.L.craftOutputWildTransmutationExtra, 1, true),
        "A known random-output rank describes the result without labeling its placeholder as an item")

    addon.enchantingTarget, provider.target = "forever", "forever"
    choose(57000, 127834, 2, 4, 2)
    lines = hover()
    assert(#lines == 1 and lines[1] == "Output per craft  " .. addon.L.recipeYieldRange:format(2, 4),
        "The same rank tooltip exposes an exact native range on Forever")
    provider.CraftOutputModern.Read = function()
        return {source = "multicraft", bonusKnown = false}
    end
    lines = hover()
    assert(#lines == 1 and lines[1] == addon.L.recipeOutputBeforeBonus:format(addon.L.recipeYieldRange:format(2, 4)),
        "A known native base range with unknown Multicraft is labeled before bonus")
    provider.CraftOutputModern.Read = function()
        return {source = "multicraft", bonusKnown = true, bonusPossible = true, possibleOutputMax = 7}
    end
    lines = hover()
    assert(lines[1] == "Output per craft  " .. addon.L.recipeYieldRange:format(2, 7),
        "An exact overall cap keeps the ordinary per-craft label")
    assert(#selectedEvents == before and not observed[188300] and not observed[57000])

    C_TradeSkillUI, Professions, GetBuildInfo = oldAPI, oldProfessions, oldBuild
    GameTooltip.GetPrimaryTooltipInfo, addon.CraftOutput, addon.enchantingTarget = oldPrimary, oldOutput, oldTarget
    form.info, form.recipeSchematic, form.GetTransaction, form.Stars = oldInfo, oldSchematic, oldTx, oldStars
    foreign, form.isRecraft = oldForeign, oldRecraft
end

do
    local oldMenu, oldMenuUtil, oldAPI, oldProfessions = Menu, MenuUtil, C_TradeSkillUI, Professions
    local oldInfo, oldSchematic, oldDropdown = form.info, form.recipeSchematic, form.RecipeLevelDropdown
    local oldTx, oldLevel, oldResolve = form.GetTransaction, form.GetCurrentRecipeLevel, addon.CraftOutput.Resolve
    local oldForeign, oldRecraft = foreign, form.isRecraft
    local registered, registrationCount
    Menu = {ModifyMenu = function(tag, fn)
        assert(tag == "MENU_PROFESSIONS_RECIPE_LEVEL")
        registrationCount, registered = (registrationCount or 0) + 1, fn
    end}
    local tooltips
    MenuUtil = {ShowTooltipEx = function(owner, tooltip, initializer, ...)
        assert(tooltip == GameTooltip)
        tooltip.owner, tooltip.lines = owner, {}
        tooltips = (tooltips or 0) + 1
        initializer(tooltip, ...)
    end}
    foreign, form.isRecraft = false, false
    local id = 7201
    local level, liveMax, actorMode, txID, recraftTarget = 1, 2, true, id, nil
    local info = {recipeID = id, learned = true, unlockedRecipeLevel = 2}
    local schematics = {
        {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false, outputItemID = 8211,
            quantityMin = 1, quantityMax = 1},
        {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false, outputItemID = 8212,
            quantityMin = 2, quantityMax = 5},
    }
    form.info, form.recipeSchematic = info, schematics[1]
    form.GetCurrentRecipeLevel = function() return level end
    form.GetTransaction = function()
        return {GetRecipeID = function() return txID end,
            GetRecipeSchematic = function() return form.recipeSchematic end,
            HasRecraftAllocation = function() return recraftTarget ~= nil end,
            GetAllocationItemGUID = function() return recraftTarget end}
    end
    local menu = widget(form)
    form.RecipeLevelDropdown, menu.recipeInfo, menu.currentLevel = menu, info, 1
    local calls = {}
    C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        IsDataSourceChanging = function() return false end,
        GetRecipeInfo = function(recipeID)
            assert(recipeID == id)
            return {recipeID = id, learned = info.learned, unlockedRecipeLevel = liveMax}
        end,
        GetRecipeSchematic = function(recipeID, isRecraft, requestedLevel)
            assert(recipeID == id and isRecraft == false and (requestedLevel == 1 or requestedLevel == 2))
            calls[#calls + 1] = requestedLevel
            return schematics[requestedLevel]
        end,
    }
    Professions = {InLocalCraftingMode = function() return actorMode end}
    addon.CraftOutput.Resolve = function(recipe, context)
        if recipe.recipeID == id then assert(context.foreign == true and not context.operationInfo) end
        return oldResolve(recipe, context)
    end
    local function entry(data, isRadio, before)
        return {data = data, onEnter = before, GetData = function(self) return self.data end,
            IsRadio = function() return isRadio end, GetOnEnter = function(self) return self.onEnter end,
            GetTooltipFrame = function() return GameTooltip end,
            HookOnEnter = function(self, callback) assert(not self.onEnter); self.onEnter = callback end}
    end
    local retained = function() end
    local first, second = entry(1, true), entry(2, true)
    local locked, other, existing = entry(3, true), entry(1, false), entry(2, true, retained)
    local root = {EnumerateElementDescriptions = function() return ipairs({first, second, locked, other, existing}) end}
    event("ADDON_LOADED", "Blizzard_Professions")
    event("ADDON_LOADED", "Blizzard_Professions")
    assert(registrationCount == 1 and registered)
    registered(widget(form), root)
    assert(not first.onEnter)
    menu:SetShown(false) -- SetRecipeInfo can generate the menu before the dropdown is shown.
    registered(menu, root)
    registered(menu, root)
    assert(first.onEnter and second.onEnter and not locked.onEnter and not other.onEnter and existing.onEnter == retained)
    menu:SetShown(true)
    local row = widget()
    local displayed = first
    row.GetElementDescription = function() return displayed end
    first.onEnter(row)
    assert(tooltips == 1 and #GameTooltip.lines == 1 and GameTooltip.lines[1] == "Base output per craft  1")
    displayed = second
    second.onEnter(row)
    assert(tooltips == 2 and GameTooltip.lines[1] == "Base output per craft  " .. addon.L.recipeYieldRange:format(2, 5)
        and calls[1] == 1 and calls[2] == 2 and level == 1,
        "Each unlocked native menu choice reads its own schematic without selecting that level")
    first.onEnter(row)
    liveMax = 1
    second.onEnter(row)
    liveMax, actorMode = 2, false
    second.onEnter(row)
    actorMode, recraftTarget = true, "selected-recraft"
    second.onEnter(row)
    recraftTarget, txID = nil, id + 1
    second.onEnter(row)
    txID, menu.currentLevel = id, 2
    second.onEnter(row)
    menu.currentLevel, foreign = 1, true
    second.onEnter(row)
    foreign = false
    assert(#calls == 2 and tooltips == 2, "Unverified or recycled choices never read an output")
    schematics[2].outputItemID = nil
    second.onEnter(row)
    assert(#calls == 3 and tooltips == 2, "An alternate level cannot borrow a generic output link")

    Menu, MenuUtil, C_TradeSkillUI, Professions = oldMenu, oldMenuUtil, oldAPI, oldProfessions
    form.info, form.recipeSchematic, form.RecipeLevelDropdown = oldInfo, oldSchematic, oldDropdown
    form.GetTransaction, form.GetCurrentRecipeLevel, addon.CraftOutput.Resolve = oldTx, oldLevel, oldResolve
    foreign, form.isRecraft = oldForeign, oldRecraft
    flush()
end

do
    local oldHost, oldInspect, oldProcessor, oldSubscribers = ProfessionsFrame, InspectRecipeFrame, TooltipDataProcessor, subscribers
    local oldTypes, oldPrimary, oldAPI = Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo, C_TradeSkillUI
    ProfessionsFrame, InspectRecipeFrame, subscribers = nil, widget(), {}
    Enum.TooltipDataType = {Item = 0}
    local inspection = widget(InspectRecipeFrame)
    InspectRecipeFrame.SchematicForm, inspection.isInspection = inspection, true
    inspection.OutputIcon = widget(inspection)
    local id, variant = 301, 417
    local txID, level, targetGUID, variable = id, nil, nil, false
    local reads, readyReads = 0, 0
    inspection.info = {recipeID = id, learned = true}
    inspection.recipeSchematic = {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
        outputItemID = 414, quantityMin = 2, quantityMax = 5}
    function inspection:GetRecipeInfo() return self.info end
    function inspection:GetCurrentRecipeLevel() return level end
    function inspection:GetTransaction()
        return {GetRecipeID = function() return txID end,
            HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() return targetGUID end}
    end
    local levelSchematic = {recipeID = id, recipeType = Enum.TradeskillRecipeType.Item, isRecraft = false,
        outputItemID = 418, quantityMin = 3, quantityMax = 6}
    C_TradeSkillUI = {
        IsTradeSkillReady = function() readyReads = readyReads + 1; return false end,
        IsDataSourceChanging = function() readyReads = readyReads + 1; return true end,
        GetRecipeQualityItemIDs = function(recipeID) assert(recipeID == id); return {variant} end,
        GetRecipeSchematic = function(recipeID, isRecraft, requestedLevel)
            assert(recipeID == id and isRecraft == false and requestedLevel == 2)
            reads = reads + 1
            return levelSchematic
        end,
    }
    local tooltipData = {type = Enum.TooltipDataType.Item, id = 414}
    local args = {id, {}}
    GameTooltip.GetPrimaryTooltipInfo = function()
        return {getterName = "GetRecipeResultItem", getterArgs = args, tooltipData = tooltipData}
    end
    for _, target in ipairs({"retail", "forever"}) do
        local callback
        TooltipDataProcessor = {AllTypes = "all", AddTooltipPostCall = function(_, postCall) callback = postCall end}
        local viewer = {target = target, L = addon.L, CraftOutput = {
            Resolve = function(recipe, context)
                assert(context.foreign and context.native and not context.form)
                return {outputMin = recipe.baseOutputMin, outputMax = recipe.baseOutputMax}
            end,
            IsVariableRecipeID = function(recipeID) assert(recipeID == id); return variable end,
        }, Catalog = {GetLastCraftOutput = function() error("inspection cannot sample personal history") end}}
        assert(loadfile("FluxCraft/CraftOutputNative.lua"))("FluxLogistics", viewer)
        assert(callback, "The standalone panel can attach even before a main profession page is present")
        event("TRADE_SKILL_CLOSE")
        flush()
        local function hover(owner, data)
            GameTooltip.owner, GameTooltip.lines = owner or inspection.OutputIcon, {}
            callback(GameTooltip, data or tooltipData)
            return GameTooltip.lines
        end
        local base = addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(2, 5)
        assert(hover()[1] == base and readyReads == 0,
            "The exact native inspection stays readable with the main tradeskill closed or changing")
        tooltipData.id = variant
        assert(hover()[1] == base)
        assert(#hover(widget(inspection)) == 0)
        assert(#hover(nil, {type = tooltipData.type, id = variant}) == 0)
        tooltipData.id = 419
        assert(#hover() == 0)
        tooltipData.id, txID = 414, id + 1
        assert(#hover() == 0)
        txID, args[1] = id, id + 1
        assert(#hover() == 0)
        args[1], targetGUID = id, "different-recraft"
        assert(#hover() == 0)
        targetGUID, inspection.isInspection = nil, false
        assert(#hover() == 0)
        inspection.isInspection, variable = true, true
        assert(#hover() == 0, "A variable output does not give its placeholder a fixed range")
        variable = false
        InspectRecipeFrame:SetShown(false)
        assert(#hover() == 0)
        InspectRecipeFrame:SetShown(true)
        inspection.info.unlockedRecipeLevel, level, args[4], tooltipData.id = 2, 2, 2, 418
        assert(hover()[1] == addon.L.craftOutputOrderBase .. "  " .. addon.L.recipeYieldRange:format(3, 6))
        inspection.info.unlockedRecipeLevel = 1
        assert(#hover() == 0)
        inspection.info.unlockedRecipeLevel, level, args[4], tooltipData.id = nil, nil, nil, 414
    end
    assert(reads == 2 and readyReads == 0)
    ProfessionsFrame, InspectRecipeFrame, TooltipDataProcessor, subscribers = oldHost, oldInspect, oldProcessor, oldSubscribers
    Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo, C_TradeSkillUI = oldTypes, oldPrimary, oldAPI
end

local selectedInput, guaranteedBonus = 210801, false
local function selectedInputGUID()
    return selectedInput and ("Item-fixture-" .. selectedInput)
end
addon.CraftOutputReceipts = {GetSalvageSelection = function(selectedForm)
    assert(selectedForm == form, "Only the selected personal form can supply salvage context")
    local info = selectedForm:GetRecipeInfo()
    if info and info.isSalvageRecipe and selectedInput then return info.recipeID, selectedInput, 20, selectedInputGUID() end
end}
addon.CraftOutputSalvage = {Read = function(recipeID, inputItemID)
    if recipeID ~= 430315 then return end
    return {recipeID = recipeID, inputItemID = inputItemID, family = "ominous", inputKind = "material",
        effects = {{kind = "family-transmutagen", perkID = 601, guaranteed = guaranteedBonus}}}
end}
addon.CraftOutput.SalvagePreviewText = function(profile)
    local selected = "Selected salvage input  " .. profile.inputItemID
    if not profile.bonus then return selected end
    local effect = profile.bonus.effects[1]
    return selected .. (effect.guaranteed and "\nGuaranteed side output" or "\nPossible side output")
end
addon.CraftOutput.SalvageText = function(receipt) return receipt and "Observed salvage output  " .. receipt.quantity end
local genericSample
addon.Catalog.GetLastSalvageOutput = function(recipeID, inputItemID)
    if recipeID == 430315 and inputItemID == 210801 then return {quantity = 4} end
    if recipeID == 501 and inputItemID == 210802 and genericSample then return {quantity = genericSample} end
end

foreign = false
local initialEvents = #selectedEvents
local oldSalvageTx, oldSalvagePrimary = form.GetTransaction, GameTooltip.GetPrimaryTooltipInfo
local salvageTransaction = {GetRecipeID = function() return form.info and form.info.recipeID end,
    GetAllocationItemGUID = selectedInputGUID, CreateCraftingReagentInfoTbl = function() return {} end}
form.GetTransaction = function() return salvageTransaction end
local salvageResultData = {type = 0, id = 202}
local salvageResultQuery = {getterName = "GetRecipeResultItem", getterArgs = {430315, {}, selectedInputGUID()},
    tooltipData = salvageResultData}
GameTooltip.GetPrimaryTooltipInfo = function() return salvageResultQuery end
form:Init(430315)
form.info.isSalvageRecipe, form.info.name = true, "Thaumaturgy"
flush()
local salvage = assert(native.GetSelectedSalvageOutput(430315))
assert(salvage.recipeID == 430315 and salvage.inputItemID == 210801 and salvage.inputQuantity == 20 and not salvage.itemGUID)
assert(salvage.bonus.family == "ominous" and native.GetSelectedSalvageOutput(201) == nil)
assert(#selectedEvents == initialEvents + 1 and selectedEvents[#selectedEvents] == 430315)
assert(observed[430315] == nil and native.GetSelectedOutput(430315) == nil, "Salvage is separate from fixed item output")
local salvageLines = tooltipFor(form.OutputIcon, salvageResultData)
assert(salvageLines[1] == "Selected salvage input  210801\nPossible side output"
    and salvageLines[2] == "Observed salvage output  4")
form:UpdateDetailsStats()
assert(#tooltipFor(form.OutputIcon, salvageResultData) == 0,
    "A cached salvage receipt does not bypass the result tooltip's pending context")
flush()

GameTooltip.shown = false
form.OutputIcon.scripts.OnEnter()
flush()
assert(locationTooltip:IsShown() and locationTooltip.lines[1] == "Thaumaturgy"
    and locationTooltip.lines[2] == "Selected salvage input  210801\nPossible side output")
guaranteedBonus = true
event("TRAIT_CONFIG_UPDATED")
flush()
assert(#selectedEvents == initialEvents + 2 and locationTooltip.lines[2] == "Selected salvage input  210801\nGuaranteed side output")
event("TRAIT_CONFIG_UPDATED")
flush()
assert(#selectedEvents == initialEvents + 2, "Unchanged profile data does not repaint FlowCraft")
selectedInput = 210802
form:UpdateDetailsStats()
assert(not locationTooltip:IsShown(), "The fallback closes as soon as its original salvage input changes")
assert(native.GetSelectedSalvageOutput(430315).inputItemID == 210802, "The public getter reads the actual current allocation")
flush()
assert(#selectedEvents == initialEvents + 3 and locationTooltip.lines[2] == "Selected salvage input  210802\nGuaranteed side output"
    and #locationTooltip.lines == 2, "A different input never displays the prior input's receipt")
assert(#tooltipFor(form.OutputIcon, salvageResultData) == 0, "An old stock salvage GUID cannot borrow the new input's tooltip")
salvageResultQuery.getterArgs[3] = selectedInputGUID()
assert(tooltipFor(form.OutputIcon, salvageResultData)[1] == "Selected salvage input  210802\nGuaranteed side output")
form.OutputIcon.scripts.OnLeave()
assert(not locationTooltip:IsShown())

form:Init(501)
form.info.isSalvageRecipe, form.info.name = true, "Fixture Prospecting"
local salvageButton = widget(form)
form.salvageSlot = {Button = salvageButton}
flush()
salvage = assert(native.GetSelectedSalvageOutput(501))
assert(salvage.inputItemID == 210802 and not salvage.bonus and #selectedEvents == initialEvents + 4,
    "Other targeted salvage forms expose the verified input without borrowing Thaumaturgy perks")
GameTooltip.shown = false
form.OutputIcon.scripts.OnEnter()
flush()
assert(locationTooltip:IsShown() and locationTooltip.lines[1] == "Fixture Prospecting"
    and locationTooltip.lines[2] == "Selected salvage input  210802" and #locationTooltip.lines == 2,
    "A generic targeted salvage recipe also shows an output tooltip when the stock result has none")
local receiptChanged = assert(addonEvents.VARIABLE_CRAFT_OUTPUT_CHANGED)
genericSample = 7
receiptChanged(addon, 501)
assert(locationTooltip.lines[3] == "Observed salvage output  7" and #selectedEvents == initialEvents + 4,
    "A new exact salvage receipt refreshes the open tooltip without changing the selected inputs")
form.OutputIcon.scripts.OnLeave()
assert(not locationTooltip:IsShown())

local oldTooltipTypes = Enum.TooltipDataType
Enum.TooltipDataType = {Item = 0}
local inputTooltip = {type = Enum.TooltipDataType.Item, id = 210802}
local inputLines = tooltipFor(salvageButton, inputTooltip)
assert(inputLines[1] == "Selected salvage input  210802" and inputLines[2] == "Observed salvage output  7",
    "The native selected input tooltip also exposes the recipe's receipt for that exact input")
selectedInput = 210803
assert(#tooltipFor(salvageButton, inputTooltip) == 0,
    "A cached stock tooltip for the previous input cannot borrow the new input's forecast")
selectedInput = 210802
local stockRefreshes = 0
GameTooltip.shown = true
GameTooltip.RefreshDataNextUpdate = function(self)
    stockRefreshes = stockRefreshes + 1
    self.lines = {"Native input item"}
    tooltipPostCall(self, inputTooltip)
end
genericSample = 9
receiptChanged(addon, 430315)
assert(stockRefreshes == 0, "An unrelated receipt does not refresh the native tooltip")
receiptChanged(addon, 501)
assert(stockRefreshes == 1 and GameTooltip.lines[1] == "Native input item"
    and GameTooltip.lines[3] == "Observed salvage output  9",
    "The stock salvage input tooltip refreshes after a new observation while preserving native lines")
GameTooltip.shown, GameTooltip.RefreshDataNextUpdate = false, nil
foreign = true
event("TRADE_SKILL_UPDATE")
flush()
assert(native.GetSelectedSalvageOutput(501) == nil and #selectedEvents == initialEvents + 5)
assert(#tooltipFor(salvageButton, inputTooltip) == 0, "A foreign native form cannot borrow the personal selected salvage receipt")
Enum.TooltipDataType = oldTooltipTypes
foreign = false
selectedInput = nil
event("TRADE_SKILL_UPDATE")
flush()
assert(native.GetSelectedSalvageOutput(501) == nil and #selectedEvents == initialEvents + 5)
form.GetTransaction, GameTooltip.GetPrimaryTooltipInfo = oldSalvageTx, oldSalvagePrimary

do
    local oldBagIndex, oldSalvage = Enum.BagIndex, addon.CraftOutputSalvage
    local bagEquipped = false
    Enum.BagIndex = {Bag_1 = 1, Bag_4 = 4}
    addon.CraftOutputSalvage = {
        UsesProfessionBag = function(id) return id == 434020 end,
        Read = function(id, input)
            if bagEquipped and id == 434020 then
                return {recipeID = id, inputItemID = input, family = "crushing", inputKind = "gem",
                    effects = {{kind = "profession-bag-maximum", itemID = 222867}}}
            end
        end,
    }
    selectedInput = 213458
    form:Init(434020)
    form.info.isSalvageRecipe = true
    flush()
    local beforeBagChange = #selectedEvents
    bagEquipped = true
    event("BAG_UPDATE", 0)
    flush()
    assert(#selectedEvents == beforeBagChange, "backpack changes do not refresh equipment effects")
    event("BAG_UPDATE", 1)
    flush()
    assert(#selectedEvents == beforeBagChange + 1 and selectedEvents[#selectedEvents] == 434020
        and native.GetSelectedSalvageOutput(434020).bonus.effects[1].itemID == 222867,
        "equipping a profession bag refreshes the current preview")
    event("BAG_UPDATE", 1)
    flush()
    assert(#selectedEvents == beforeBagChange + 1, "bag contents alone do not republish the same output effect")
    bagEquipped = false
    event("BAG_UPDATE", 1)
    flush()
    assert(#selectedEvents == beforeBagChange + 2 and not native.GetSelectedSalvageOutput(434020).bonus)
    Enum.BagIndex, addon.CraftOutputSalvage, selectedInput = oldBagIndex, oldSalvage, nil
end

do
    local oldTarget, oldSalvage = addon.target, addon.CraftOutputSalvage
    local receipts = addon.CraftOutputReceipts
    local oldSelection = receipts.GetSalvageSelection
    local oldShown, oldOwner = GameTooltip.shown, GameTooltip.owner
    local oldRefresh = GameTooltip.RefreshDataNextUpdate
    local recipeID, input = 1310030, 281015
    local skill, bonus = 160
    addon.target = "forever"
    receipts.GetSalvageSelection = function(selected)
        if selected == form and form.info and form.info.recipeID == recipeID then return recipeID, input, 1 end
    end
    addon.CraftOutputSalvage = {Read = function(id, item)
        assert(id == recipeID and item == input)
        return {recipeID = id, inputItemID = item, comprehension = {
            requiredSkill = 175, inputQuantity = 1, effectiveSkill = skill, scrollBonus = bonus}}
    end}
    form:Init(recipeID)
    form.info.isSalvageRecipe = true
    flush()
    local before, refreshed = #selectedEvents, 0
    GameTooltip.shown, GameTooltip.owner = true, form.OutputIcon
    GameTooltip.RefreshDataNextUpdate = function() refreshed = refreshed + 1 end
    assert(native.GetSelectedSalvageOutput(recipeID).bonus.comprehension.effectiveSkill == 160)
    skill, bonus = 175, 15
    event("UNIT_AURA", "target")
    flush()
    assert(#selectedEvents == before)
    for _ = 1, 25 do event("UNIT_AURA", "player") end
    assert(#pending == 1, "selected Comprehension aura updates coalesce")
    flush()
    assert(#selectedEvents == before + 1 and selectedEvents[#selectedEvents] == recipeID and refreshed == 1)
    assert(native.GetSelectedSalvageOutput(recipeID).bonus.comprehension.scrollBonus == 15)
    event("UNIT_AURA", "player")
    flush()
    assert(#selectedEvents == before + 1 and refreshed == 1, "the same skill state stays quiet")
    skill, bonus = 160, nil
    event("UNIT_AURA", "player")
    flush()
    assert(#selectedEvents == before + 2 and refreshed == 2)
    assert(not native.GetSelectedSalvageOutput(recipeID).bonus.comprehension.scrollBonus)
    skill = 161
    event("SKILL_LINES_CHANGED")
    flush()
    assert(#selectedEvents == before + 3 and refreshed == 3)
    GameTooltip.shown, GameTooltip.owner, GameTooltip.RefreshDataNextUpdate = oldShown, oldOwner, oldRefresh
    addon.target, addon.CraftOutputSalvage, receipts.GetSalvageSelection = oldTarget, oldSalvage, oldSelection
end

do
    local oldModern = addon.CraftOutputModern
    local oldInvalidate = addon.Catalog.InvalidateProfessionOutput
    local invalidations = {}
    addon.Catalog.InvalidateProfessionOutput = function(skillLineID)
        invalidations[#invalidations + 1] = skillLineID
    end
    addon.CraftOutputModern = nil
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
        if id == 101 then return {professionID = 2906, parentProfessionID = 171} end
    end
    form:Init(101)
    form.info.supportsCraftingStats = true
    form:UpdateDetailsStats({recipeID = 101, units = 7})
    event("PROFESSION_EQUIPMENT_CHANGED", 333, true)
    flush()
    assert(observed[101] == 7 and invalidations[1] == 333,
        "equipment changes still reach the Account catalog when no matching native form is selected")
    form:UpdateDetailsStats({recipeID = 101, units = 8})
    event("PROFESSION_EQUIPMENT_CHANGED", 2906, false)
    flush()
    assert(observed[101] == 1 and invalidations[2] == 2906,
        "an accessory change discards the obsolete sample and invalidates the exact Catalog skill")

    local reads, units = 0, 4
    addon.CraftOutputModern = {ReadSelectedOutput = function(id, selected)
        assert(id == 101 and selected == form, "events read the exact current personal selection")
        reads = reads + 1
        return {recipeID = id, itemID = 303}, {recipeID = id, units = units}
    end}
    event("PROFESSION_EQUIPMENT_CHANGED", 171, true)
    flush()
    assert(reads == 1 and observed[101] == 4, "a tool change on the parent skill refreshes the current operation")
    units = 5
    event("UNIT_AURA", "target")
    flush()
    assert(reads == 1)
    for _ = 1, 25 do event("UNIT_AURA", "player") end
    assert(reads == 1 and #pending == 1, "player aura bursts coalesce without immediate operation calls")
    flush()
    assert(reads == 2 and observed[101] == 5, "a selected modern recipe refreshes without a Silas-only filter")
    event("UNIT_AURA", "player")
    form:SetShown(false)
    flush()
    for _ = 1, 25 do event("UNIT_AURA", "player") end
    event("PROFESSION_EQUIPMENT_CHANGED", 171, true)
    flush()
    assert(reads == 2 and #pending == 0 and invalidations[4] == 171,
        "equipment changes still invalidate the Account sample when the native form is hidden")
    event("PROFESSION_EQUIPMENT_CHANGED", 171)
    assert(#invalidations == 4, "incomplete event arguments cannot invalidate the Account catalog")
    addon.Catalog.InvalidateProfessionOutput = oldInvalidate
    addon.CraftOutputModern = oldModern
end

do
    local oldModern, oldSpecType = addon.CraftOutputModern, Enum.TraitConfigType
    local oldTraits, oldSpecs = C_Traits, C_ProfSpecs
    local oldSnapshot, oldInvalidate = addon.Catalog.Snapshot, addon.Catalog.InvalidateProfessionOutput
    local oldProfessionInfo = C_TradeSkillUI.GetProfessionInfoByRecipeID
    local baseline = {source = "multicraft", baselineOperation = true}
    local recipes = {
        [101] = {recipeID = 101, professionId = 171, professionSkillLineID = 2906, learned = true, outputProfile = baseline},
        [102] = {recipeID = 102, professionId = 171, professionSkillLineID = 2906, learned = true, outputProfile = baseline},
        [103] = {recipeID = 103, professionId = 171, learned = true, outputProfile = baseline},
        [104] = {recipeID = 104, professionId = 333, learned = true, outputProfile = baseline},
        [105] = {recipeID = 105, professionId = 333, learned = false, outputProfile = baseline},
    }
    local skills = {[101] = 2906, [102] = 2906, [103] = 2871, [104] = 2909, [105] = 2825}
    local configs = {[2906] = 81, [2871] = 82, [2909] = 83, [2825] = 81}
    local calls, invalidated = {}, {}
    Enum.TraitConfigType = {Profession = 2, Combat = 1}
    C_Traits = {GetConfigInfo = function(id)
        if id == 91 then return {ID = id, type = 1} end
        if id == 92 then return {ID = 81, type = 2} end
        return {ID = id, type = 2}
    end}
    C_ProfSpecs = {GetConfigIDForSkillLine = function(id)
        calls[id] = (calls[id] or 0) + 1
        return configs[id]
    end}
    C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
        if not form:IsShown() and (id == 101 or id == 102) then return end
        local recipe = recipes[id]
        if recipe then return {professionID = skills[id], parentProfessionID = recipe.professionId} end
    end
    addon.Catalog.Snapshot = function() return {recipesById = recipes} end
    addon.Catalog.InvalidateProfessionOutput = function(skillLineID, preservePerks)
        assert(preservePerks == false)
        invalidated[#invalidated + 1] = skillLineID
    end
    addon.CraftOutputModern = nil
    form:SetShown(false)
    event("TRAIT_CONFIG_UPDATED", 91)
    event("TRAIT_CONFIG_UPDATED", 92)
    event("TRAIT_CONFIG_UPDATED", "81")
    foreign = true
    event("TRAIT_CONFIG_UPDATED", 81)
    flush()
    foreign = false
    assert(not next(calls) and #invalidated == 0,
        "nonprofession, mismatched and foreign config updates do not inspect or invalidate personal skills")
    event("TRAIT_CONFIG_UPDATED", 81)
    assert(#invalidated == 1 and invalidated[1] == 2906 and calls[2906] == 1 and not calls[2825],
        "a hidden workbench can invalidate the saved exact child skill when its native info is unavailable")
    flush()

    recipes[101], recipes[102] = nil, nil
    form:SetShown(true)
    form:Init(101)
    recipes[101] = {recipeID = 101, professionId = 171, learned = true}
    form:UpdateDetailsStats({recipeID = 101, units = 7})
    event("TRAIT_CONFIG_UPDATED", 82)
    flush()
    assert(observed[101] == 7 and invalidated[2] == 2871,
        "updating a sibling specialization leaves the selected operation intact")
    form:UpdateDetailsStats({recipeID = 101, units = 8})
    event("TRAIT_CONFIG_UPDATED", 81)
    flush()
    assert(observed[101] == 1 and invalidated[3] == 2906 and #invalidated == 3,
        "a matching selected recipe invalidates stale live stats even before it has a saved baseline")

    form:SetShown(false)
    local oldObserved = addon.Catalog.HasObservedOutputOperation
    local rankRecipe = {id = "quality:106:2", recipeID = 106, professionId = 171, professionSkillLineID = 2850,
        learned = true, qualityID = 2, outputProfile = {source = "multicraft", observedOperation = true}}
    recipes[rankRecipe.id], configs[2850] = rankRecipe, 84
    addon.Catalog.HasObservedOutputOperation = function(recipe) return recipe == rankRecipe end
    event("TRAIT_CONFIG_UPDATED", 84)
    flush()
    assert(invalidated[4] == 2850 and #invalidated == 4,
        "The Catalog can qualify a saved exact-quality operation without a generic baseline")
    addon.Catalog.HasObservedOutputOperation = oldObserved
    addon.Catalog.Snapshot, addon.Catalog.InvalidateProfessionOutput = oldSnapshot, oldInvalidate
    addon.CraftOutputModern, Enum.TraitConfigType = oldModern, oldSpecType
    C_Traits, C_ProfSpecs = oldTraits, oldSpecs
    C_TradeSkillUI.GetProfessionInfoByRecipeID = oldProfessionInfo
end

do
    local oldModern = addon.CraftOutputModern
    local id = 801
    local oldLevel, oldPrimary, oldTypes = form.GetCurrentRecipeLevel, GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType
    local oldReceipt, oldBatch = addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch
    local oldObservation = addon.CraftOutput.ObservationText
    local links = {"|Hitem:6205:1|h[First level]|h", "|Hitem:6205:2|h[Second level]|h"}
    local function verifyScope(recipeID, itemID, level, link)
        assert(recipeID == id and itemID == 6205 and links[level] == link,
            "Native tooltips must query the level and exact result link even when the item ID does not change")
    end
    addon.Catalog.GetLastCraftOutput = function(recipeID, itemID, level, link)
        verifyScope(recipeID, itemID, level, link)
        return {quantity = 10 + level}
    end
    addon.Catalog.GetLastNativeCraftBatch = function(recipeID, itemID, level, link)
        verifyScope(recipeID, itemID, level, link)
        return {quantity = 20 + level, casts = 2}
    end
    addon.CraftOutput.ObservationText = function(result, batch)
        return ("Last craft output  %d\nLast native batch output  %d"):format(result.quantity, batch.quantity)
    end
    addon.CraftOutputModern = {
        ReadSelectedLeveledOutput = function(recipeID, selected)
            assert(recipeID == id and selected == form)
            local level = selected.recipeLevel
            local minimum = level == 2 and 3 or 1
            return {recipeID = id, recipeLevel = level, itemID = 6205, hyperlink = links[level]},
                {recipeID = id, outputItemID = 6205, quantityMin = minimum, quantityMax = minimum + 2}
        end,
    }
    form.GetCurrentRecipeLevel = function(self) return self.recipeLevel end
    form:SetShown(true)
    form:Init(id)
    form.info.unlockedRecipeLevel = 2
    form:SetSelectedRecipeLevel(id, 1)
    flush()
    assert(native.GetSelectedOutput(id).recipeLevel == 1 and form.OutputIcon.Count:GetText() == "1–3")
    assert(table.concat(tooltipFor(form.OutputIcon), "\n"):find("Last craft output  11\nLast native batch output  21", 1, true))
    Enum.TooltipDataType = {Item = 0}
    local data, args = {type = 0, id = 6205}, {id, {}, [4] = 1}
    local query = {getterName = "GetRecipeResultItem", getterArgs = args, tooltipData = data}
    GameTooltip.GetPrimaryTooltipInfo = function() return query end
    local function levelHover(level, hyperlink)
        args[4] = level
        data.hyperlink = hyperlink or links[level]
        return tooltipFor(form.OutputIcon, data)
    end
    assert(levelHover(1)[2] == addon.L.craftOutputSelectedRecipeLevel:format(1) and #levelHover(2) == 0)
    local before = #selectedEvents
    form:SetSelectedRecipeLevel(id, 2)
    assert(#levelHover(1) == 0 and #levelHover(2) == 0,
        "A new native level cannot display the previous level's output while its forecast refreshes")
    flush()
    local selected = assert(native.GetSelectedOutput(id))
    assert(#selectedEvents == before + 1 and selected.recipeLevel == 2 and selected.outputMin == 3
        and form.OutputIcon.Count:GetText() == "3–5" and observed[id] == nil,
        "new level yield reaches the native icon and FlowCraft without sampling it into the recipe catalog")
    assert(tooltipFor(form.OutputIcon)[2] == addon.L.craftOutputSelectedRecipeLevel:format(2))
    assert(#levelHover(1) == 0 and levelHover(2)[2] == addon.L.craftOutputSelectedRecipeLevel:format(2),
        "A same-item tooltip for the old level cannot display the refreshed level's forecast")
    local otherVariant = levelHover(2, links[1])
    assert(#otherVariant == 1 and otherVariant[1] == "Base output per craft  3–5",
        "A different full link at the same item and level gets only the base range")
    assert(table.concat(tooltipFor(form.OutputIcon), "\n"):find("Last craft output  12\nLast native batch output  22", 1, true))
    form:SetShown(false)
    addon.CraftOutputModern = oldModern
    form.GetCurrentRecipeLevel, GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType = oldLevel, oldPrimary, oldTypes
    addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch = oldReceipt, oldBatch
    addon.CraftOutput.ObservationText = oldObservation
    flush()
end

do
    local oldModern = addon.CraftOutputModern
    local oldReceipt, oldBatch = addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch
    local oldObservation = addon.CraftOutput.ObservationText
    local recipeID, variantItemID, selectedRank = 802, 6206, 2
    local function variantLink(viewerLevel, viewerSpec, bonusID)
        return ("|Hitem:6206:0:0:0:0:0:0:0:%d:%d:0:16:1:%d|h[Variant]|h"):format(viewerLevel, viewerSpec, bonusID)
    end
    local links = {variantLink(80, 4, 701), variantLink(80, 4, 902)}
    local function verifyScope(id, itemID, level, link, rank)
        assert(id == recipeID and itemID == variantItemID and level == nil
            and rank == selectedRank and link == links[selectedRank],
            "Ordinary native history must be queried for the actual selected rank and linked output variant")
    end
    addon.CraftOutputModern = {ReadSelectedOutput = function(id, selectedForm)
        assert(id == recipeID and selectedForm == form)
        return {recipeID = id, itemID = variantItemID, craftingQuality = selectedRank,
            qualityID = 20 + selectedRank, hyperlink = links[selectedRank]}
    end}
    addon.Catalog.GetLastCraftOutput = function(id, itemID, level, link, rank)
        verifyScope(id, itemID, level, link, rank)
        if rank == 2 then return {quantity = 4} end
    end
    addon.Catalog.GetLastNativeCraftBatch = function(id, itemID, level, link, rank)
        verifyScope(id, itemID, level, link, rank)
        if rank == 2 then return {quantity = 7} end
    end
    addon.CraftOutput.ObservationText = function(result, batch)
        if result then return ("Rank 2 observations  %d / %d"):format(result.quantity, batch.quantity) end
    end
    form:SetShown(true)
    form:Init(recipeID)
    form.info.supportsQualities = true
    flush()
    assert(table.concat(tooltipFor(form.OutputIcon), "\n"):find("Rank 2 observations  4 / 7", 1, true))
    do
        local oldTypes, oldPrimary, oldInventory, oldItemAPI = Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo,
            addon.InventoryAdapter, C_Item
        local inventory = {}
        assert(loadfile("FluxCraft/AdaptersInventory.lua"))("FluxLogistics", inventory)
        addon.InventoryAdapter, Enum.TooltipDataType = inventory.InventoryAdapter, {Item = 0}
        local data = {type = 0, id = variantItemID, hyperlink = variantLink(81, 5, 902)}
        local query = {getterName = "GetRecipeResultItem", getterArgs = {recipeID, {}, [5] = 22}, tooltipData = data}
        GameTooltip.GetPrimaryTooltipInfo = function() return query end
        local function hover() return table.concat(tooltipFor(form.OutputIcon, data), "\n") end
        assert(hover():find("Rank 2 observations  4 / 7", 1, true),
            "The same crafted variant qualifies through its normalized viewer fields")
        query.getterArgs[5] = 21
        assert(hover() == "", "A different stock quality override cannot use the selected rank's forecast")
        query.getterArgs[5], data.hyperlink = 22, variantLink(80, 4, 999)
        assert(hover() == "Base output per craft  1",
            "The same recipe, item and rank with a different crafted variant gets only the base quantity")
        data.hyperlink = nil
        assert(hover() == "Base output per craft  1", "Missing native variant proof also keeps only the known base")
        data.guid, data.hyperlink = "exact-result", variantLink(80, 4, 999)
        C_Item = {GetItemLinkByGUID = function(guid)
            assert(guid == "exact-result")
            return links[2]
        end}
        assert(hover():find("Rank 2 observations  4 / 7", 1, true),
            "The stock tooltip's current GUID link is authoritative when both link fields exist")
        Enum.TooltipDataType, GameTooltip.GetPrimaryTooltipInfo, addon.InventoryAdapter, C_Item =
            oldTypes, oldPrimary, oldInventory, oldItemAPI
    end
    selectedRank = 1
    form:UpdateDetailsStats()
    flush()
    local lines = table.concat(tooltipFor(form.OutputIcon), "\n")
    assert(lines:find(addon.L.craftOutputSelectedQuality:format(1, links[1]), 1, true)
        and not lines:find("Rank 2 observations", 1, true),
        "A different rank with the same item ID does not show the previous rank's history")
    form:SetShown(false)
    addon.CraftOutputModern = oldModern
    addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch = oldReceipt, oldBatch
    addon.CraftOutput.ObservationText = oldObservation
    flush()
end

do
    local oldReceipt, oldBatch = addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch
    local oldObservation = addon.CraftOutput.ObservationText
    local firstLink, secondLink = "|Hitem:6205:1|h[First quality]|h", "|Hitem:6205:2|h[Second quality]|h"
    local selection = {recipeID = 801, recipeLevel = 2, hasLeveledQualities = true, craftingQuality = 2,
        hyperlink = secondLink, qualityVariants = {{itemID = 6205, craftingQuality = 1, hyperlink = firstLink},
            {itemID = 6205, craftingQuality = 2, hyperlink = secondLink}}}
    addon.Catalog.GetLastCraftOutput = function(id, itemID, level, link)
        assert(id == 801 and itemID == 6205 and level == 2)
        if link == firstLink then return {quantity = 3} end
    end
    addon.Catalog.GetLastNativeCraftBatch = function(id, itemID, level, link)
        assert(id == 801 and itemID == 6205 and level == 2 and (link == firstLink or link == secondLink))
        return {mixedLevelQualities = true, quantity = 9}
    end
    addon.CraftOutput.ObservationText = function(result, batch)
        if result then return ("Observed output %d"):format(result.quantity) end
        if batch then return ("Mixed batch %d"):format(batch.quantity) end
    end
    local text = native.LeveledQualityText(selection)
    local _, batchLines = text:gsub("Mixed batch 9", "")
    assert(text:find(addon.L.craftOutputProjectedQuality:format(2, secondLink), 1, true)
        and text:find(addon.L.craftOutputObservedQuality:format(1, firstLink) .. "\nObserved output 3", 1, true)
        and batchLines == 1, "A projected rank and exact observed ranks stay distinct, with one full mixed batch summary")
    selection.craftingQuality, selection.hyperlink = nil, nil
    text = native.LeveledQualityText(selection)
    assert(text:find(addon.L.craftOutputLeveledQualityPending, 1, true) and text:find("Mixed batch 9", 1, true))
    addon.Catalog.GetLastCraftOutput, addon.Catalog.GetLastNativeCraftBatch = oldReceipt, oldBatch
    addon.CraftOutput.ObservationText = oldObservation
end

do
    local provider = {target = "retail", L = addon.L}
    for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", provider)
    end
    local oldAPI, oldProfessions, oldBuild = C_TradeSkillUI, Professions, GetBuildInfo
    local oldOutput, oldModern, oldTypes = addon.CraftOutput, addon.CraftOutputModern, Enum.TradeskillRecipeType
    local oldPrimary, oldInfo, oldSchematic, oldTransaction = GameTooltip.GetPrimaryTooltipInfo,
        form.info, form.recipeSchematic, form.GetTransaction
    local oldRecraft, oldShown, oldForeign = form.isRecraft, form:IsShown(), foreign
    addon.CraftOutput, addon.CraftOutputModern = provider.CraftOutput, nil
    foreign, Enum.TradeskillRecipeType = false, {Item = 1}
    GetBuildInfo = function() return "12.1.7", "71138" end
    Professions = {InLocalCraftingMode = function() return true end}
    local recipeID, itemID = 124231, 81410
    local transactionRecipe, transactionItem, openProfession = recipeID, itemID, 185
    local transactionMinimum, transactionMaximum
    C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        IsDataSourceChanging = function() return false end,
        GetBaseProfessionInfo = function() return {professionID = openProfession} end,
        GetProfessionInfoByRecipeID = function(id)
            if id == recipeID then return {professionID = 2544, parentProfessionID = 185} end
        end,
    }
    form.GetTransaction = function()
        return {GetRecipeID = function() return transactionRecipe end,
            GetRecipeSchematic = function()
                return {recipeID = transactionRecipe, outputItemID = transactionItem, recipeType = 1, isRecraft = false,
                    quantityMin = transactionMinimum, quantityMax = transactionMaximum}
            end,
            HasRecraftAllocation = function() return false end, GetAllocationItemGUID = function() end}
    end
    form:SetShown(true)
    form:Init(recipeID)
    form.recipeSchematic = {recipeID = recipeID, outputItemID = itemID, recipeType = 1, isRecraft = false}
    GameTooltip.GetPrimaryTooltipInfo = nil
    local function hover()
        form:UpdateDetailsStats()
        flush()
        GameTooltip.owner, GameTooltip.lines = form.OutputIcon, {}
        tooltipPostCall(GameTooltip)
        return GameTooltip.lines
    end
    assert(hover()[1] == "Output per craft  2" and form.OutputIcon.Count:GetText() == "2",
        "Missing personal Retail stock quantities use the exact audited recipe and selected output SKU")
    form.recipeSchematic.quantityMax = 4
    assert(#hover() == 0 and form.OutputIcon.Count:GetText() == "",
        "A partial modern stock tuple cannot trigger the exact fallback")
    form.recipeSchematic.quantityMax, transactionRecipe = nil, recipeID + 1
    assert(#hover() == 0, "A stale transaction cannot use the exact quantity fallback")
    transactionRecipe, transactionItem = recipeID, itemID + 1
    assert(#hover() == 0, "A conflicting transaction product cannot use the exact quantity fallback")
    transactionItem, transactionMinimum, transactionMaximum = itemID, 3, 3
    assert(#hover() == 0, "Stock quantities in the actual transaction cannot be treated as missing")
    transactionMinimum, transactionMaximum = nil, nil
    transactionItem, openProfession = itemID, 171
    assert(#hover() == 0, "The current profession must match the exact recipe")
    openProfession, foreign = 185, true
    assert(#hover() == 0, "A foreign form cannot receive a personal quantity fallback")
    foreign, form.info.supportsQualities = false, true
    assert(#hover() == 0, "Quality variants continue to require live native quantities")
    form.info.supportsQualities, form.recipeSchematic.quantityMin, form.recipeSchematic.quantityMax = nil, 3, 3
    form.OutputIcon.Count:SetText("3")
    assert(hover()[1] == "Output per craft  3" and form.OutputIcon.Count:GetText() == "3",
        "Valid live quantities take precedence over a previously applied fallback")

    C_TradeSkillUI, Professions, GetBuildInfo = oldAPI, oldProfessions, oldBuild
    addon.CraftOutput, addon.CraftOutputModern, Enum.TradeskillRecipeType = oldOutput, oldModern, oldTypes
    GameTooltip.GetPrimaryTooltipInfo, form.info, form.recipeSchematic, form.GetTransaction =
        oldPrimary, oldInfo, oldSchematic, oldTransaction
    form.isRecraft, foreign = oldRecraft, oldForeign
    form:SetShown(oldShown)
end

local function knownForeverMasterChef(provider)
    local oldBuild, oldConstants, oldTraits = GetBuildInfo, Constants, C_Traits
    assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", provider)
    GetBuildInfo = function() return "1.60.1", "71139" end
    Constants = {LegacyConsts = {LEGACY_TREE_PROFESSIONS_ID = 1187}}
    local rank = 3
    C_Traits = {
        GetConfigIDByTreeID = function(id) assert(id == 1187); return 42 end,
        GetNodeInfo = function(config, node)
            assert(config == 42 and node == 110289)
            return {ID = node, activeRank = rank, entryIDsWithCommittedRanks = rank > 0 and {136850} or {}}
        end,
        ConfigHasStagedChanges = function() return false end,
    }
    return function() GetBuildInfo, Constants, C_Traits = oldBuild, oldConstants, oldTraits end,
        function(value) rank = value end
end

do
    local oldTracker, oldOutput, oldAPI, oldTarget = ProfessionsRecipeTracker, addon.CraftOutput,
        C_TradeSkillUI, addon.enchantingTarget
    local oldTooltip, oldFrame = GameTooltip, ProfessionsFrame
    GameTooltip = {lines = {}}
    function GameTooltip:SetOwner(owner) self.owner, self.shown = owner, false end
    function GameTooltip:GetOwner() return self.owner end
    function GameTooltip:SetText(value) self.lines = {value} end
    function GameTooltip:AddLine(value) self.lines[#self.lines + 1] = value end
    function GameTooltip:IsShown() return self.shown end
    function GameTooltip:Show() self.shown = true end
    function GameTooltip:Hide() self.shown = false end
    ProfessionsFrame = nil

    for _, target in ipairs({"retail", "forever"}) do
        local provider = {target = target, L = addon.L, CraftOutputModern = {
            Read = function() error("a tracker header has no selected crafter operation") end,
        }}
        assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", provider)
        addon.enchantingTarget, addon.CraftOutput = target, provider.CraftOutput
        local tracker = widget()
        local block = widget(tracker)
        block.id, block.parentModule, block.HeaderButton, block.used = 901, tracker, widget(block), true
        local active, tracked, level, beforeEnter = block, {901}, nil, 0
        function tracker:GetExistingBlock(id) if active and active.id == id then return active end end
        function tracker:OnBlockHeaderEnter() beforeEnter = beforeEnter + 1 end
        function tracker:OnBlockHeaderLeave() end
        function tracker:OnFreeBlock() active = nil end
        ProfessionsRecipeTracker = tracker
        local itemType, recipeType = Enum.TradeskillRecipeType.Item, Enum.TradeskillRecipeType.Item
        local maximum, rawID = 5, 901
        C_TradeSkillUI = {
            GetRecipesTracked = function(recraft)
                assert(recraft == false)
                return tracked
            end,
            GetRecipeInfo = function(id) return {recipeID = id, unlockedRecipeLevel = level} end,
            GetRecipeSchematic = function(id, recraft)
                assert(id == 901 and recraft == false)
                return {recipeID = rawID, name = "Tracked craft", outputItemID = 201, recipeType = recipeType,
                    isRecraft = false, quantityMin = 2, quantityMax = maximum}
            end,
        }
        event("ADDON_LOADED", "Blizzard_ObjectiveTracker")
        event("ADDON_LOADED", "Blizzard_ObjectiveTracker")
        flush()
        tracker:OnBlockHeaderEnter(block)
        assert(GameTooltip:GetOwner() == block.HeaderButton and GameTooltip:IsShown() and #GameTooltip.lines == 2
            and GameTooltip.lines[1] == "Tracked craft"
            and GameTooltip.lines[2] == addon.L.craftOutputOrderBase .. "  2–5" and beforeEnter == 1,
            "The exact ordinary tracked header presents the native base range with no craft window open")
        tracker:OnBlockHeaderLeave(block)
        assert(not GameTooltip:IsShown())
        tracker:OnBlockHeaderEnter(block)
        tracker:OnFreeBlock(block)
        assert(not GameTooltip:IsShown(), "A recycled tracker block hides its previous tooltip")
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A released block has no current recipe identity")
        active, tracked = block, {}
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "An untracked recipe does not qualify while the tracker redraws")
        tracked, level = {901}, 2
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "Tracking alone does not establish a selected adjustable level")
        level, block.id = nil, -901
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A tracked recraft has no ordinary base result")
        block.id, tracked = 78866, {78866}
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A known variable result cannot be presented as a fixed tracked output")
        block.id, tracked, recipeType = 901, {901}, itemType + 1
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A non-item schematic has no direct tracked output count")
        recipeType, rawID = itemType, 902
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A mismatched schematic cannot supply a tracked result")
        rawID, maximum = 901, nil
        tracker:OnBlockHeaderEnter(block)
        assert(not GameTooltip:IsShown(), "A tracker must have both native quantity bounds")
        if target == "forever" then
            assert(loadfile("FluxCraft/CraftOutputLegacy.lua"))("FluxLogistics", provider)
            local oldBuild, skillLine, sourceChanging = GetBuildInfo, 2946, false
            GetBuildInfo = function() return "1.60.1", "71139" end
            block.id, tracked = 2659, {2659}
            C_TradeSkillUI.GetRecipeInfo = function(id) return {recipeID = id, learned = true} end
            C_TradeSkillUI.GetRecipeSchematic = function(id, recraft)
                assert(id == 2659 and recraft == false)
                return {recipeID = id, name = "Smelt Bronze", outputItemID = 2841, recipeType = itemType, isRecraft = false}
            end
            C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
                assert(id == 2659)
                return {professionID = skillLine, parentProfessionID = 186}
            end
            C_TradeSkillUI.IsDataSourceChanging = function() return sourceChanging end
            tracker:OnBlockHeaderEnter(block)
            assert(GameTooltip:IsShown() and #GameTooltip.lines == 2 and GameTooltip.lines[1] == "Smelt Bronze"
                and GameTooltip.lines[2] == addon.L.craftOutputOrderBase .. "  2",
                "A closed profession tracker can show an audited historical base quantity for its exact learned recipe")
            tracker:OnBlockHeaderLeave(block)
            sourceChanging = true
            tracker:OnBlockHeaderEnter(block)
            assert(not GameTooltip:IsShown(), "A changing data source cannot provide a learned stock fallback")
            sourceChanging, skillLine = false, 2947
            tracker:OnBlockHeaderEnter(block)
            assert(not GameTooltip:IsShown(), "A different profession child cannot establish the audited stock recipe")
            GetBuildInfo = oldBuild

            local restoreChef, setChefRank = knownForeverMasterChef(provider)
            local oldProfessions, localMode, learned = Professions, true, true
            Professions = nil
            C_TradeSkillUI.IsNPCCrafting = function() return false end
            C_TradeSkillUI.IsTradeSkillGuild = function() return false end
            C_TradeSkillUI.IsTradeSkillGuildMember = function() return false end
            C_TradeSkillUI.IsTradeSkillLinked = function() return not localMode end
            block.id, tracked = 2538, {2538}
            C_TradeSkillUI.GetRecipeInfo = function(id) return {recipeID = id, learned = learned} end
            C_TradeSkillUI.GetRecipeSchematic = function(id, recraft)
                assert(id == 2538 and recraft == false)
                return {recipeID = id, name = "Charred Wolf Meat", outputItemID = 2679, recipeType = itemType,
                    isRecraft = false, quantityMin = 1, quantityMax = 1}
            end
            C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
                assert(id == 2538)
                return {professionID = 2939}
            end
            tracker:OnBlockHeaderEnter(block)
            local range = addon.L.classicOutputPerCraft .. "  1–2"
            local chance = addon.L.craftOutputBonusChance:format(30)
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == range
                and table.concat(GameTooltip.lines, "\n"):find(chance, 1, true),
                "A learned Forever Cooking tracker uses the current character's committed Master Chef forecast")
            setChefRank(4)
            event("TRAIT_CONFIG_UPDATED", 41)
            flush()
            assert(table.concat(GameTooltip.lines, "\n"):find(chance, 1, true),
                "An unrelated trait config cannot replace the held Cooking forecast")
            event("TRAIT_CONFIG_UPDATED", 42)
            flush()
            local updated = table.concat(GameTooltip.lines, "\n")
            assert(GameTooltip:IsShown() and GameTooltip:GetOwner() == block.HeaderButton
                and GameTooltip.lines[2] == range and updated:find(addon.L.craftOutputBonusChance:format(40), 1, true)
                and not updated:find(chance, 1, true),
                "A held tracker replaces the previous chance after the current Legacy config changes")
            local stock = addon.L.craftOutputOrderBase .. "  1"
            event("TRADE_SKILL_DATA_SOURCE_CHANGING")
            flush()
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == stock and #GameTooltip.lines == 2,
                "A held tracker falls back to native stock during a source handoff")
            localMode = false
            event("TRADE_SKILL_DATA_SOURCE_CHANGED")
            flush()
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == stock and #GameTooltip.lines == 2)
            localMode = true
            event("TRADE_SKILL_DATA_SOURCE_CHANGED")
            flush()
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == range
                and table.concat(GameTooltip.lines, "\n"):find(addon.L.craftOutputBonusChance:format(40), 1, true),
                "The same tracked recipe recovers the bonus once the active source is personal again")
            tracker:OnBlockHeaderLeave(block)
            localMode = false
            tracker:OnBlockHeaderEnter(block)
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == stock and #GameTooltip.lines == 2,
                "An external view leaves the tracker stock-only")
            tracker:OnBlockHeaderLeave(block)
            localMode, learned = true, false
            tracker:OnBlockHeaderEnter(block)
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == stock and #GameTooltip.lines == 2,
                "Tracking alone cannot claim a current character bonus for an unlearned recipe")
            tracker:OnBlockHeaderLeave(block)
            Professions = oldProfessions
            restoreChef()
        end
    end
    ProfessionsRecipeTracker, addon.CraftOutput, C_TradeSkillUI, addon.enchantingTarget =
        oldTracker, oldOutput, oldAPI, oldTarget
    GameTooltip, ProfessionsFrame = oldTooltip, oldFrame
end

do
    local oldRegistry, oldHost, oldTooltip, oldAPI, oldProfessions = EventRegistry, ProfessionsFrame, GameTooltip,
        C_TradeSkillUI, Professions
    local oldOutput, oldTarget = addon.CraftOutput, addon.enchantingTarget
    GameTooltip = {lines = {}}
    function GameTooltip:SetOwner(owner) self.owner, self.shown = owner, false end
    function GameTooltip:GetOwner() return self.owner end
    function GameTooltip:SetText(value) self.lines = {value} end
    function GameTooltip:AddLine(value) self.lines[#self.lines + 1] = value end
    function GameTooltip:IsShown() return self.shown end
    function GameTooltip:Show() self.shown = true end
    function GameTooltip:Hide() self.shown = false end

    for _, target in ipairs({"retail", "forever"}) do
        local provider = {target = target, L = addon.L, CraftOutputModern = {
            Read = function() error("a recipe list row has no selected crafter operation") end,
        }}
        assert(loadfile("FluxCraft/CraftOutput.lua"))("FluxLogistics", provider)
        addon.enchantingTarget, addon.CraftOutput = target, provider.CraftOutput
        local list, form = widget(), widget()
        local row, base = widget(list), {recipeID = 901, name = "Base rank"}
        local highest, current = {recipeID = 902, name = "Displayed rank", learned = true}, base
        row.Label = widget(row)
        row.Label:SetText(highest.name)
        function row:GetElementData()
            return {GetData = function() return {recipeInfo = current} end}
        end
        local owned, localMode, reads = true, true, 0
        list.ScrollBox = {FindFrameElementDataIndex = function(_, frame)
            if frame == row and owned then return 1 end
        end}
        ProfessionsFrame = {CraftingPage = {RecipeList = list, SchematicForm = form}}
        Professions = {InLocalCraftingMode = function() return localMode end,
            GetHighestLearnedRecipe = function(info) if info == base then return highest end end}
        C_TradeSkillUI = {
            GetRecipeInfo = function(id) return {recipeID = id} end,
            GetRecipeSchematic = function(id, recraft)
                assert(id == 902 and recraft == false)
                reads = reads + 1
                return {recipeID = id, name = highest.name, recipeType = Enum.TradeskillRecipeType.Item,
                    outputItemID = 280, isRecraft = false, quantityMin = 2, quantityMax = 5}
            end,
        }
        local callback, owner, registrations
        EventRegistry = {RegisterCallback = function(_, name, handler, targetOwner)
            if name == "ProfessionsDebug.CraftingRecipeListRecipeEntered" then
                callback, owner, registrations = handler, targetOwner, (registrations or 0) + 1
            else
                assert(name == "TalentDisplay.TooltipCreated")
            end
        end}
        event("ADDON_LOADED", "Blizzard_Professions")
        event("ADDON_LOADED", "Blizzard_Professions")
        flush()
        assert(registrations == 1 and owner == native)
        callback(owner, row, base)
        local line = addon.L.craftOutputOrderBase .. "  2–5"
        assert(GameTooltip:GetOwner() == row and GameTooltip:IsShown() and #GameTooltip.lines == 2
            and GameTooltip.lines[1] == highest.name and GameTooltip.lines[2] == line and reads == 1,
            "The native recipe list qualifies the displayed learned rank instead of the recipe family's base rank")
        row.scripts.OnLeave(row)
        assert(not GameTooltip:IsShown())
        GameTooltip:SetOwner(row.Label)
        GameTooltip:SetText("Blizzard's original truncated-label tooltip")
        GameTooltip:Show()
        callback(owner, row, base)
        assert(GameTooltip:GetOwner() == row.Label and GameTooltip:IsShown() and #GameTooltip.lines == 2
            and GameTooltip.lines[1] == "Blizzard's original truncated-label tooltip" and GameTooltip.lines[2] == line,
            "The output line extends an existing stock label tooltip without replacing it")
        row.scripts.OnHide(row)
        assert(not GameTooltip:IsShown(), "A recycled list row closes its tooltip when hidden")
        owned = false
        callback(owner, row, base)
        owned, current = true, {recipeID = 901, name = base.name}
        callback(owner, row, base)
        current, localMode = base, false
        callback(owner, row, base)
        localMode, form.isRecraftOverride = true, true
        callback(owner, row, base)
        form.isRecraftOverride, foreign = false, true
        callback(owner, row, base)
        foreign = false
        assert(not GameTooltip:IsShown() and reads == 2,
            "Rows outside the active list, reused rows, foreign sessions and recraft screens cannot supply a range")
        if target == "forever" then
            local restoreChef, setChefRank = knownForeverMasterChef(provider)
            local learned = true
            base.recipeID, base.name, current, highest = 2538, "Charred Wolf Meat", base, nil
            row.Label:SetText(base.name)
            C_TradeSkillUI.GetRecipeInfo = function(id) return {recipeID = id, learned = learned} end
            C_TradeSkillUI.GetRecipeSchematic = function(id, recraft)
                assert(id == 2538 and recraft == false)
                return {recipeID = id, name = base.name, outputItemID = 2679, recipeType = Enum.TradeskillRecipeType.Item,
                    isRecraft = false, quantityMin = 1, quantityMax = 1}
            end
            C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
                assert(id == 2538)
                return {professionID = 2939, parentProfessionID = 185}
            end
            callback(owner, row, base)
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == addon.L.classicOutputPerCraft .. "  1–2"
                and table.concat(GameTooltip.lines, "\n"):find(addon.L.craftOutputBonusChance:format(30), 1, true),
                "The actual Forever recipe-list callback shows the learned character's Master Chef forecast")
            row.scripts.OnLeave(row)

            do
                local oldUtil, oldPrimary, oldTypes = ProfessionsUtil, GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType
                local page = ProfessionsFrame.CraftingPage
                local oldPageShown, oldPageVisible = page.IsShown, page.IsVisible
                local oldListShown, oldListVisible = list.IsShown, list.IsVisible
                ProfessionsUtil = {IsCraftingMinimized = function() return true end}
                Enum.TooltipDataType = {Item = 1}
                page.IsShown = function() return true end
                page.IsVisible = page.IsShown
                list.IsShown = function() return false end
                list.IsVisible = list.IsShown

                local searchBox, suggestion = widget(), widget()
                local results, resultRow = widget(), widget()
                local displayed = {recipeID = 2538, name = base.name, learned = true}
                local ownsRow = true
                page.MinimizedSearchBox, page.MinimizedSearchResults = searchBox, results
                suggestion.recipeInfo = displayed
                function searchBox:GetButtons() return {suggestion} end
                function resultRow:GetElementData() return displayed end
                results.ScrollBox = {FindFrame = function(_, element)
                    if ownsRow and element == displayed then return resultRow end
                end}

                local resultData = {type = Enum.TooltipDataType.Item, id = 2679}
                local recipeID, allocations = 2538, {}
                function GameTooltip:GetPrimaryTooltipInfo()
                    return {getterName = "GetRecipeResultItem", getterArgs = {recipeID, allocations}, tooltipData = resultData}
                end
                local expected = addon.L.classicOutputPerCraft .. "  1–2"
                local lines = tooltipFor(suggestion, resultData)
                assert(lines[1] == expected and table.concat(lines, "\n"):find(addon.L.craftOutputBonusChance:format(30), 1, true),
                    "The exact minimized Forever search result shows the current personal craft forecast")
                assert(tooltipFor(resultRow, resultData)[1] == expected,
                    "The actual All Results row shows the same craft forecast")
                ownsRow = false
                assert(#tooltipFor(resultRow, resultData) == 0, "A recycled All Results row cannot retain its forecast")
                recipeID = 902
                assert(#tooltipFor(suggestion, resultData) == 0, "A stale stock getter cannot qualify a different search recipe")
                recipeID, resultData.id = 2538, 280
                assert(#tooltipFor(suggestion, resultData) == 0, "A mismatched item cannot display the search recipe yield")
                resultData.id, allocations[1] = 2679, {}
                assert(#tooltipFor(suggestion, resultData) == 0, "The search result cannot claim a different allocation")
                allocations[1], foreign = nil, true
                assert(#tooltipFor(suggestion, resultData) == 0, "A linked source cannot borrow the search recipe's mastery")
                foreign, form.isInspection = false, true
                assert(#tooltipFor(suggestion, resultData) == 0, "Inspection cannot borrow a minimized personal result")
                form.isInspection = nil
                list.IsShown, list.IsVisible = oldListShown, oldListVisible
                page.IsShown, page.IsVisible = oldPageShown, oldPageVisible
                page.MinimizedSearchBox, page.MinimizedSearchResults = nil, nil
                ProfessionsUtil, GameTooltip.GetPrimaryTooltipInfo, Enum.TooltipDataType = oldUtil, oldPrimary, oldTypes
            end

            local oldMixin = ProfessionsRecipeListRecipeMixin
            local caption = "Blizzard's original Cooking recipe caption"
            function row.Label:IsTruncated() return true end
            function GameTooltip:ClearLines() self.lines = {} end
            ProfessionsRecipeListRecipeMixin = {OnEnter = function(button)
                assert(button == row)
                GameTooltip:SetOwner(button.Label)
                GameTooltip:AddLine(caption)
                GameTooltip:Show()
            end}
            ProfessionsRecipeListRecipeMixin.OnEnter(row)
            callback(owner, row, base)
            setChefRank(4)
            event("TRAIT_CONFIG_UPDATED", 42)
            flush()
            local updated = table.concat(GameTooltip.lines, "\n")
            local _, captions = updated:gsub(caption, "")
            assert(GameTooltip:IsShown() and GameTooltip:GetOwner() == row.Label
                and GameTooltip.lines[1] == caption and captions == 1
                and updated:find(addon.L.craftOutputBonusChance:format(40), 1, true)
                and not updated:find(addon.L.craftOutputBonusChance:format(30), 1, true),
                "A held row refresh replaces the bonus and preserves Blizzard's truncated-label caption")
            current = {recipeID = base.recipeID, name = base.name}
            event("TRADE_SKILL_DATA_SOURCE_CHANGED")
            flush()
            assert(not GameTooltip:IsShown(), "A recycled row cannot keep an earlier character's held forecast")
            current = base
            ProfessionsRecipeListRecipeMixin = oldMixin

            learned = false
            callback(owner, row, base)
            assert(GameTooltip:IsShown() and GameTooltip.lines[2] == addon.L.craftOutputOrderBase .. "  1" and #GameTooltip.lines == 2,
                "An unlearned row can show the stock quantity without assuming a character bonus")
            row.scripts.OnLeave(row)
            restoreChef()
        end
        if target == "retail" then
            assert(loadfile("FluxCraft/CraftOutputRanks.lua"))("FluxLogistics", provider)
            local oldBuild, product, learned, minimum = GetBuildInfo, 137590, true
            GetBuildInfo = function() return "12.1.7", "71138" end
            base.recipeID, base.name, current, highest = 213248, "Transmute: Meat to Cloth", base, nil
            row.Label:SetText(base.name)
            C_TradeSkillUI.GetRecipeInfo = function(id) return {recipeID = id, learned = learned} end
            C_TradeSkillUI.GetRecipeSchematic = function(id, recraft)
                assert(id == 213248 and recraft == false)
                return {recipeID = id, name = base.name, outputItemID = product, recipeType = Enum.TradeskillRecipeType.Item,
                    isRecraft = false, quantityMin = minimum}
            end
            C_TradeSkillUI.GetProfessionInfoByRecipeID = function(id)
                assert(id == 213248)
                return {professionID = 2479, parentProfessionID = 171}
            end
            callback(owner, row, base)
            assert(GameTooltip:IsShown() and #GameTooltip.lines == 2 and GameTooltip.lines[1] == base.name
                and GameTooltip.lines[2] == addon.L.craftOutputOrderBase .. "  1",
                "An audited transmutation shows the one crafted container when both native quantity fields are absent")
            row.scripts.OnLeave(row)
            minimum = 1
            callback(owner, row, base)
            assert(not GameTooltip:IsShown(), "A partial stock range cannot be filled with historical data")
            minimum, product = nil, 137591
            callback(owner, row, base)
            assert(not GameTooltip:IsShown(), "An unaudited spell and item pairing cannot borrow another container's count")
            product, learned = 137590, false
            callback(owner, row, base)
            assert(not GameTooltip:IsShown(), "A cached recipe list row is insufficient proof that the exact recipe is learned")
            GetBuildInfo = oldBuild
        end
    end
    EventRegistry, ProfessionsFrame, GameTooltip, C_TradeSkillUI, Professions =
        oldRegistry, oldHost, oldTooltip, oldAPI, oldProfessions
    addon.CraftOutput, addon.enchantingTarget = oldOutput, oldTarget
end

do
    local retailEvents = subscribers.PROFESSION_EQUIPMENT_CHANGED
    local oldRegistry = EventRegistry
    EventRegistry = nil
    local forever = {target = "forever", L = addon.L}
    assert(loadfile("FluxCraft/CraftOutputNative.lua"))("FluxLogistics", forever)
    assert(subscribers.PROFESSION_EQUIPMENT_CHANGED and subscribers.PROFESSION_EQUIPMENT_CHANGED ~= retailEvents
        and subscribers.UNIT_AURA == subscribers.PROFESSION_EQUIPMENT_CHANGED,
        "Forever also subscribes to bodyless profession slots and player aura changes")
    flush()

    do
        for _, module in ipairs({"CraftOutput", "CraftOutputLegacy"}) do
            assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", forever)
        end
        local oldFrame, oldAPI, oldMajorFactions = ProfessionsFrame, C_TradeSkillUI, C_MajorFactions
        local oldConstants, oldTraits, oldBuild = Constants, C_Traits, GetBuildInfo
        local oldPrimary = GameTooltip.GetPrimaryTooltipInfo
        local factionID, unlocked, renown = 700, false, 0
        Constants = {LegacyConsts = {LEGACY_TREE_PROFESSIONS_ID = 1187, LEGACY_REWARD_TRACK_FACTION_ID = factionID}}
        C_Traits = {GetConfigIDByTreeID = function() end}
        C_MajorFactions = {
            GetMajorFactionData = function(id)
                assert(id == factionID)
                return {factionID = id, isUnlocked = unlocked, renownLevel = renown}
            end,
            GetCurrentRenownLevel = function(id) assert(id == factionID); return renown end,
        }
        local recipeID, itemID, parentProfession = 2538, 2679, 185 -- Charred Wolf Meat
        local cooking = widget()
        cooking.OutputIcon = widget(cooking)
        cooking.OutputIcon.Count = widget(cooking.OutputIcon)
        cooking.recipeSchematic = {recipeID = recipeID, outputItemID = itemID, quantityMin = 1, quantityMax = 1}
        function cooking:GetRecipeInfo() return {recipeID = recipeID, name = "Charred Wolf Meat", learned = true} end
        C_TradeSkillUI = {GetProfessionInfoByRecipeID = function(id)
            assert(id == recipeID)
            return {professionID = 2939, parentProfessionID = parentProfession}
        end}
        ProfessionsFrame = {CraftingPage = {SchematicForm = cooking}}
        GameTooltip.GetPrimaryTooltipInfo = nil
        GetBuildInfo = function() return "1.60.1", "71139" end
        local unknown = forever.L.craftOutputBonusUnknown
        local function currentOutput()
            GameTooltip.owner, GameTooltip.lines = cooking.OutputIcon, {}
            tooltipPostCall(GameTooltip)
            return table.concat(GameTooltip.lines, "\n")
        end
        local function checkEvent(name, ...)
            if subscribers[name] then event(name, ...) end
            flush()
        end

        event("TRADE_SKILL_SHOW")
        flush()
        local base = currentOutput()
        assert(base:find("Output per craft  1", 1, true) and not base:find(unknown, 1, true),
            "A proven locked track lets the selected Cooking recipe show its native stock yield")
        unlocked, renown = true, 1
        checkEvent("MAJOR_FACTION_UNLOCKED", factionID + 1)
        checkEvent("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", factionID, 2, 1)
        assert(currentOutput() == base, "Other factions and later renown levels do not refresh the Cooking forecast")
        checkEvent("MAJOR_FACTION_UNLOCKED", factionID)
        assert(currentOutput():find(unknown, 1, true),
            "An exact Legacy unlock refreshes the same selected Cooking recipe before its config becomes readable")

        unlocked, renown, parentProfession = false, 0, nil
        event("TRADE_SKILL_SHOW")
        flush()
        assert(currentOutput() == base)
        unlocked, renown = true, 1
        checkEvent("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", factionID, 1, 0)
        assert(currentOutput():find(unknown, 1, true), "The first exact Legacy renown also refreshes the open Cooking recipe")

        cooking:SetShown(false)
        local oldTracker, oldProfessions, oldTooltip = ProfessionsRecipeTracker, Professions, GameTooltip
        local tracker = widget()
        local block = {id = recipeID, parentModule = tracker, HeaderButton = widget(tracker), used = true}
        function tracker:GetExistingBlock(id) if id == recipeID then return block end end
        function tracker:OnBlockHeaderEnter() end
        function tracker:OnBlockHeaderLeave() end
        function tracker:OnFreeBlock() end
        ProfessionsRecipeTracker = tracker
        Professions = {InLocalCraftingMode = function() return true end}
        C_TradeSkillUI.GetRecipesTracked = function(recraft) assert(recraft == false); return {recipeID} end
        C_TradeSkillUI.GetRecipeInfo = function(id) if id == recipeID then return cooking:GetRecipeInfo() end end
        C_TradeSkillUI.GetRecipeSchematic = function(id, recraft)
            assert(id == recipeID and recraft == false)
            return {recipeID = id, name = "Charred Wolf Meat", outputItemID = itemID, quantityMin = 1, quantityMax = 1,
                isRecraft = false, recipeType = Enum.TradeskillRecipeType.Item}
        end
        GameTooltip = CreateFrame("GameTooltip")
        function GameTooltip:GetOwner() return self.owner end
        unlocked, renown = false, 0
        event("ADDON_LOADED", "Blizzard_ObjectiveTracker")
        flush()
        tracker:OnBlockHeaderEnter(block)
        assert(GameTooltip:IsShown() and GameTooltip:GetOwner() == block.HeaderButton
            and not table.concat(GameTooltip.lines, "\n"):find(unknown, 1, true))
        unlocked, renown = true, 1
        checkEvent("MAJOR_FACTION_UNLOCKED", factionID)
        assert(GameTooltip:GetOwner() == block.HeaderButton and table.concat(GameTooltip.lines, "\n"):find(unknown, 1, true),
            "An exact Legacy unlock refreshes the held tracker with no selected Cooking form")
        local otherOwner = widget()
        GameTooltip:SetOwner(otherOwner)
        GameTooltip:SetText("Unrelated tooltip")
        checkEvent("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", factionID, 1, 0)
        assert(GameTooltip:GetOwner() == otherOwner and GameTooltip.lines[1] == "Unrelated tooltip" and #GameTooltip.lines == 1,
            "A new tooltip owner cannot be overwritten by the prior tracked recipe")
        ProfessionsRecipeTracker, Professions, GameTooltip = oldTracker, oldProfessions, oldTooltip
        ProfessionsFrame, C_TradeSkillUI, C_MajorFactions = oldFrame, oldAPI, oldMajorFactions
        Constants, C_Traits, GetBuildInfo = oldConstants, oldTraits, oldBuild
        GameTooltip.GetPrimaryTooltipInfo = oldPrimary
        flush()
    end

    local callback, callbackOwner, registrations
    EventRegistry = {RegisterCallback = function(_, name, registered, owner)
        assert(name == "TalentDisplay.TooltipCreated")
        callback, callbackOwner = registered, owner
        registrations = (registrations or 0) + 1
    end}
    event("ADDON_LOADED", "Blizzard_LegacySystem")
    event("ADDON_LOADED", "Blizzard_LegacySystem")
    flush()
    assert(registrations == 1, "A late-loaded Legacy UI attaches exactly one tooltip callback")

    Constants = {LegacyConsts = {LEGACY_TREE_PROFESSIONS_ID = 1187}}
    C_Traits = {GetConfigIDByTreeID = function(id) assert(id == 1187); return 555 end}
    local config, tree, node, entry, spell, inspecting = 555, 1187, 110284, 136844, 1225469, false
    local treeFrame = {GetConfigID = function() return config end, GetTalentTreeID = function() return tree end}
    local button = widget()
    button.GetTalentFrame = function() return treeFrame end
    button.IsInspecting = function() return inspecting end
    button.GetNodeID = function() return node end
    button.GetEntryID = function() return entry end
    button.GetSpellID = function() return spell end
    local study = {kind = "dedicated-study", spellID = 1225469, masteryActive = true, requiredSkill = 300,
        essenceEligible = true, outputMin = 2, outputMax = 4}
    local reads = 0
    forever.CraftOutputLegacy = {ReadDedicatedStudy = function() reads = reads + 1; return study end}
    local function openLegacyTooltip(owner)
        GameTooltip.owner, GameTooltip.lines = owner, {"Blizzard description"}
        callback(callbackOwner, button, GameTooltip)
        return GameTooltip.lines[2]
    end

    assert(openLegacyTooltip(button) == forever.L.craftOutputDedicatedStudyEssences:format(2, 4))
    study.essenceEligible = false
    assert(openLegacyTooltip(button) == forever.L.craftOutputDedicatedStudyRequirement:format(300))
    study.essenceEligible = nil
    assert(openLegacyTooltip(button) == forever.L.craftOutputDedicatedStudyUnknown)
    study.masteryActive = false
    assert(openLegacyTooltip(button) == forever.L.craftOutputDedicatedStudyRequirement:format(300))
    study = nil
    assert(openLegacyTooltip(button) == nil and reads == 5, "Unverified builds have no extra tooltip line")
    assert(openLegacyTooltip(widget()) == nil)
    inspecting = true
    assert(openLegacyTooltip(button) == nil)
    inspecting, config = false, 556
    assert(openLegacyTooltip(button) == nil)
    config, tree = 555, 1188
    assert(openLegacyTooltip(button) == nil)
    tree, node = 1187, 110283
    assert(openLegacyTooltip(button) == nil)
    node, entry = 110284, 136850
    assert(openLegacyTooltip(button) == nil)
    entry, spell = 136844, 1214670
    assert(openLegacyTooltip(button) == nil and reads == 5, "Only the exact personal Legacy perk can disclose output")
    EventRegistry = oldRegistry
end

print("Craft output native tests passed")
