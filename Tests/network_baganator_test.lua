local calls, listeners = {}, {}
local mailCalls, registry = {}, {}
local mailAvailable = {["alt-realm"] = true, ["self-realm"] = true}
local orderChanged
local shift, control, alt, combat, chat = false, false, false, false, nil

IsShiftKeyDown = function() return shift end
IsAltKeyDown = function() return alt end
IsControlKeyDown = function() return control end
InCombatLockdown = function() return combat end
ChatFrameUtil = {GetActiveWindow = function() return chat end}

local function noop() end
BaganatorRetailCachedItemButtonMixin = {SetItemDetails = function() end}
BaganatorClassicCachedItemButtonMixin = {SetItemDetails = function() end}
BaganatorSingleViewBackpackViewMixin = {UpdateForCharacter = function(self, character) self.lastCharacter = character end}
BaganatorCategoryViewBackpackViewMixin = {UpdateForCharacter = function() end}
BaganatorItemViewCommonBankViewMixin = {GetBankType = function() end}

local function frame(parent)
    return {GetParent = function() return parent end}
end

local function button(parent, itemLink, mixin, protected)
    return {
        BGR = {itemLink = itemLink},
        GetParent = function() return parent end,
        IsVisible = function(self) return self.visible ~= false end,
        HookScript = function(self, name, handler)
            assert(not self[name], "pooled buttons are hooked once")
            self[name] = handler
        end,
        IsProtected = function() return protected == true end,
        SetItemDetails = mixin and mixin.SetItemDetails or noop,
        CreateFontString = function(self)
            local badge = {SetPoint = noop, SetTextColor = noop,
                SetText = function(label, value) label.text = value end,
                Show = function(label) label.shown = true end,
                Hide = function(label) label.shown = false end}
            self.badge = badge
            return badge
        end,
    }
end

local backpack = frame()
backpack.UpdateForCharacter = BaganatorSingleViewBackpackViewMixin.UpdateForCharacter
backpack.lastCharacter, backpack.liveCharacter, backpack.isLive = "Alt-Realm", "Self-Realm", false
local bank = frame()
bank.GetBankType = BaganatorItemViewCommonBankViewMixin.GetBankType
local characterBank, warband = frame(bank), frame(bank)
bank.Character, bank.currentTab = characterBank, characterBank
characterBank.lastCharacter, characterBank.liveCharacter = "Alt-Realm", "Self-Realm"
characterBank.isLive = bank.liveBankActive and characterBank.lastCharacter == characterBank.liveCharacter
warband.lastCharacter, warband.isLive = "Alt-Realm", false

local bagItem = button(frame(backpack), "|cffffffff|Hitem:249391::::::::|h[Reagent]|h|r", BaganatorRetailCachedItemButtonMixin)
bagItem.widgetContainer = {CreateFontString = bagItem.CreateFontString}
local bankItem = button(frame(characterBank), "item:249391", BaganatorClassicCachedItemButtonMixin)
local liveItem = button(backpack, "item:249391")
local protectedItem = button(backpack, "item:249391", BaganatorRetailCachedItemButtonMixin, true)
local sharedItem = button(warband, "item:249391", BaganatorClassicCachedItemButtonMixin)

local function mailCall(action, actor, backpack)
    mailCalls[#mailCalls + 1] = {action = action, actor = actor, backpack = backpack}
end

local ns = {
    On = function(_, event, callback)
        assert(event == "NETWORK_ORDERS_CHANGED")
        orderChanged = callback
    end,
    NetworkInventory = {GetActorByProviderKey = function(key)
        if key == "Alt-Realm" then return {key = "alt-realm", scopeVerified = true} end
        if key == "Self-Realm" then return {key = "self-realm", scopeVerified = true, currentlyActive = true} end
    end},
    NetworkUI = {
        OpenStockRequest = function(id, actor, location, anchor)
            calls[#calls + 1] = {id = id, actor = actor, location = location, anchor = anchor}
            return true
        end,
        ToggleBaganatorMail = function(actor, backpack) mailCall("toggle", actor, backpack) end,
        UpdateBaganatorMail = function(actor, backpack) mailCall("update", actor, backpack) end,
        CloseBaganatorMail = function(backpack) mailCall("close", nil, backpack) end,
        HasCharacterMail = function(actor) return mailAvailable[actor] end,
    },
}

assert(loadfile("FluxCraft/NetworkBaganator.lua"))("FluxLogistics", ns)
assert(not ns.NetworkBaganator.Attach(), "normal standalone operation has no dependency on Baganator")
ns.NetworkOrders = {Get = function() error("unattached Baganator must not read an order for a badge") end}
orderChanged(nil, "request-249391")
ns.NetworkOrders = nil

Baganator = {
    API = {Skins = {
        GetAllFrames = function()
            return {{region = bagItem}, {region = liveItem}, {region = protectedItem}, {region = sharedItem}}
        end,
        RegisterListener = function(callback) listeners[#listeners + 1] = callback end,
    }},
    CallbackRegistry = {RegisterCallback = function(_, event, callback) registry[event] = callback end},
}

assert(ns.NetworkBaganator.Attach() and ns.NetworkBaganator.Attach() and #listeners == 1)
assert(not liveItem.OnClick and not protectedItem.OnClick, "live and protected slots are left alone")
listeners[1]({region = bankItem})
listeners[1]({region = bankItem})

bagItem:OnClick("LeftButton")
assert(#calls == 0, "ordinary cached clicks keep their native behavior")
shift = true
bagItem:OnClick("LeftButton")
bankItem:OnClick("LeftButton")
sharedItem:OnClick("LeftButton")
assert(#calls == 2 and calls[1].id == 249391 and calls[1].actor == "alt-realm" and calls[1].location == "bags-bank"
    and calls[1].anchor == bagItem and calls[2].location == "bags-bank" and calls[2].anchor == bankItem,
    "both alt views open the same Bags + bank request while shared storage stays separate")

bank.currentTab = warband
bankItem:OnClick("LeftButton")
bank.currentTab = characterBank
characterBank.isLive = true
bankItem:OnClick("LeftButton")
characterBank.isLive = nil
backpack.lastCharacter = "Self-Realm"
bagItem:OnClick("LeftButton")
backpack.lastCharacter = "Unknown-Realm"
bagItem:OnClick("LeftButton")
backpack.lastCharacter = "Alt-Realm"
backpack.isLive = true
bagItem:OnClick("LeftButton")
backpack.isLive = false
bagItem.visible = false
bagItem:OnClick("LeftButton")
bagItem.visible = true

alt = true
bagItem:OnClick("LeftButton")
alt, control = false, true
bagItem:OnClick("LeftButton")
control, combat = false, true
bagItem:OnClick("LeftButton")
combat, chat = false, {}
bagItem:OnClick("LeftButton")
chat = nil
bagItem:OnClick("RightButton")
bagItem:OnClick("LeftButton", true)
bagItem.BGR.itemLink = "battlepet:123:1"
bagItem:OnClick("LeftButton")
assert(#calls == 2, "stale, live, unintended or hidden clicks cannot make requests")

local quick, counts = {}, {["bags-bank"] = {}, warband = {}}
local stockReads = 0
ns.NetworkOrders = {GetRequestedStock = function(actor, location)
    stockReads = stockReads + 1
    if actor == "alt-realm" or location == "warband" then return counts[location] end
end}
ns.NetworkUI.ClickStockRequest = function(id, actor, location, mouseButton)
    quick[#quick + 1] = {actor = actor, location = location, button = mouseButton}
    local stock = counts[location]
    stock[id] = mouseButton == "RightButton" and 0 or (stock[id] or 0) + 1
    orderChanged()
end
shift = false
bagItem.BGR.itemLink = "item:249391"
bagItem:OnClick("LeftButton")
assert(stockReads == 1, "visible bags and bank share one requested-stock read per source and refresh")
bagItem:OnClick("LeftButton")
bankItem:OnClick("LeftButton")
local bagBadge = bagItem.widgetContainer.badge
assert(bagBadge.text == "3" and bankItem.badge.text == "3", "both views show the same combined requested count")
backpack.lastCharacter = "Self-Realm"
registry.CharacterSelect()
registry.ViewComplete()
assert(not bagBadge.shown and bankItem.badge.shown, "switching characters clears the previous badge on pooled icons")
backpack.lastCharacter = "Alt-Realm"
registry.CharacterSelect()
registry.ViewComplete()
assert(bagBadge.shown and bagBadge.text == "3", "returning through All Characters restores that alt's pending count")
bagItem:OnClick("RightButton")
assert(not bagBadge.shown and not bankItem.badge.shown and quick[4].button == "RightButton")
ns.NetworkInventory.HasWarband = function() return true end
ns.NetworkInventory.GetCurrentActor = function() return {key = "self-realm", currentlyActive = true} end
bank.Warband, bank.currentTab = warband, warband
sharedItem:OnClick("LeftButton")
assert(quick[5].actor == "self-realm" and quick[5].location == "warband" and sharedItem.badge.text == "1")
warband.isLive = true
sharedItem:OnClick("RightButton")
orderChanged()
assert(#quick == 5 and not sharedItem.badge.shown, "live Warband clicks keep native behavior")
bank.currentTab = characterBank
shift = true

local rootLeft, rootWidth = 600, 360
UIParent = {GetLeft = function() return 0 end, GetRight = function() return 1000 end,
    GetEffectiveScale = function() return 1 end}
backpack.HookScript = function(self, name, handler)
    assert(not self[name])
    self[name] = handler
end
backpack.IsVisible = function(self) return self.visible ~= false end
backpack.GetCenter = function() return rootLeft + rootWidth / 2 end
backpack.GetWidth = function() return rootWidth end
backpack.GetLeft = function() return rootLeft end
backpack.GetRight = function() return rootLeft + rootWidth end
backpack.GetTop = function() return 600 end
backpack.GetEffectiveScale = function() return 1 end
backpack.TitleContainer = {TitleText = {GetStringWidth = function() return 100 end}}
local lastLeft = {
    GetWidth = function() return 26 end, GetHeight = function() return 18 end,
    GetRight = function() return rootLeft + 91 end, GetTop = function() return 598 end,
    GetFrameLevel = function() return 700 end,
}
backpack.ButtonsManager = {active = {topLeft = {lastLeft}}}
hooksecurefunc = function(host, method, post)
    local original = host[method]
    host[method] = function(self, ...)
        original(self, ...)
        post(self, ...)
    end
end
local toolbar, builds = nil, 0
local geometryWrites = {clear = 0, point = 0, size = 0, level = 0}
CreateFrame = function(kind, _, parent, template)
    assert(kind == "Button" and parent == backpack and template == "UIPanelButtonTemplate")
    toolbar = {
        SetScript = function(self, script, handler) self[script] = handler end,
        CreateTexture = function()
            return {SetTexture = noop, SetTexCoord = noop, SetPoint = noop}
        end,
        Hide = function(self) self.shown = false end,
        SetShown = function(self, value) self.shown = value end,
        GetNumPoints = function(self) return self.extraAnchor and 2 or self.anchor and 1 or 0 end,
        GetPoint = function(self) return (unpack or table.unpack)(self.anchor or {}) end,
        GetWidth = function(self) return self.width end,
        GetHeight = function(self) return self.height end,
        GetFrameLevel = function(self) return self.level end,
        ClearAllPoints = function(self)
            geometryWrites.clear = geometryWrites.clear + 1
            self.anchor, self.extraAnchor = nil, nil
        end,
        SetPoint = function(self, point, frame, relativePoint, dx, dy)
            geometryWrites.point = geometryWrites.point + 1
            self.anchor = {point, frame, relativePoint, dx, dy}
        end,
        SetSize = function(self, width, height)
            geometryWrites.size = geometryWrites.size + 1
            self.width, self.height = width, height
        end,
        SetFrameLevel = function(self, level)
            geometryWrites.level = geometryWrites.level + 1
            self.level = level
        end,
    }
    builds = builds + 1
    return toolbar
end

local details = {regionType = "ButtonFrame", region = backpack, tags = {"backpack"}}
listeners[1](details)
listeners[1](details)
assert(builds == 1 and toolbar.shown and toolbar.anchor[1] == "LEFT" and toolbar.anchor[2] == lastLeft
    and toolbar.anchor[3] == "RIGHT", "Mail is next to the native header controls")
for kind in pairs(geometryWrites) do geometryWrites[kind] = 0 end
rootWidth = rootWidth + 18
backpack:OnSizeChanged()
assert(toolbar.shown and geometryWrites.clear == 0 and geometryWrites.point == 0
    and geometryWrites.size == 0 and geometryWrites.level == 0,
    "resizing the backpack preserves its matching mail button geometry")
toolbar.extraAnchor, toolbar.width, toolbar.level = true, 42, 0
backpack:OnSizeChanged()
assert(toolbar:GetNumPoints() == 1 and toolbar.width == 26 and toolbar.height == 18 and toolbar.level == 701
    and geometryWrites.clear == 1 and geometryWrites.point == 1 and geometryWrites.size == 1 and geometryWrites.level == 1,
    "the resize repairs changed geometry together, including an extra anchor")
toolbar:OnClick()
assert(mailCalls[#mailCalls].action == "toggle" and mailCalls[#mailCalls].actor == "alt-realm"
    and mailCalls[#mailCalls].backpack == backpack, "Mail uses the displayed character")

mailAvailable["alt-realm"] = false
ns.NetworkBaganator.RefreshMail()
local before = #mailCalls
assert(not toolbar.shown and mailCalls[before].action == "close", "collecting the final mail hides its button and viewer")
toolbar:OnClick()
assert(#mailCalls == before, "a stale mail control cannot reopen an empty mailbox")
mailAvailable["alt-realm"] = true
ns.NetworkBaganator.RefreshMail()
assert(toolbar.shown and builds == 1, "new verified mail reuses the native toolbar control")

backpack:UpdateForCharacter("Self-Realm")
assert(mailCalls[#mailCalls].action == "update" and mailCalls[#mailCalls].actor == "self-realm",
    "the mailbox follows the selected character")
backpack:UpdateForCharacter("Alt-Realm")
bagItem.BGR.itemLink = "item:249391"
bagItem:OnClick("LeftButton")
assert(#calls == 3 and calls[3].location == "bags-bank", "the toolbar hook keeps cached Shift-click working")

rootWidth = 160
backpack:OnSizeChanged()
assert(toolbar.shown and toolbar.anchor[1] == "TOPLEFT" and toolbar.anchor[2] == backpack
    and toolbar.anchor[3] == "TOPRIGHT", "a narrow title uses vacant space beside the backpack")
rootLeft = 840
backpack:OnDragStop()
assert(toolbar.shown and toolbar.anchor[1] == "TOPRIGHT" and toolbar.anchor[3] == "TOPLEFT",
    "dragging a narrow backpack to the screen edge moves the toolbar to the other side")
backpack.ButtonsManager.active.topLeft = {}
registry.SetButtonsShown()
assert(not toolbar.shown, "visibility follows the native toolbar")
backpack.visible = false
backpack:OnHide()
assert(mailCalls[#mailCalls].action == "close" and mailCalls[#mailCalls].backpack == backpack)

local stockCalls, widgets = {}, {}
local accountButton, initialized
local panel = frame()
panel.GetName = function() return "Baganator_CharacterSelectFrameFixture" end
panel.IsVisible = function(self) return self.visible == true end
panel.HookScript = backpack.HookScript
local rosterLabels = {}
panel.CreateFontString = function(self)
    local label = {SetPoint = noop, SetText = function(widget, value) widget.text = value end}
    rosterLabels[#rosterLabels + 1] = label
    return label
end
panel.SearchBox, panel.ManageCharactersButton = {}, {}
panel.ScrollBar = {SetPoint = noop}
panel.ScrollBox = {
    SetPoint = noop,
    GetFrames = function() return widgets end,
}
ScrollUtil = {AddInitializedFrameCallback = function(_, fn, owner)
    assert(not initialized)
    initialized = function(row) fn(owner, row) end
end}
local overlays = {}
local accountLabel = {ClearAllPoints = noop, SetPoint = noop,
    SetJustifyH = function(self, value) self.justification = value end}
GameFontHighlight = {}
CreateFrame = function(kind, _, parent, template)
    local control = {
        SetScript = function(self, event, handler) self[event] = handler end,
        SetShown = function(self, shown) self.shown = shown end,
        SetHeight = noop, SetPoint = noop, SetAllPoints = noop, EnableMouse = noop,
        SetText = function(self, value) self.text = value end,
        GetParent = function() return parent end,
    }
    if kind == "Button" then
        assert(parent == panel and template == nil, "the account entry uses a flat row")
        control.SetNormalFontObject = function(_, font) assert(font == GameFontHighlight) end
        control.SetHighlightAtlas = function(self, atlas) self.highlight = atlas end
        control.GetFontString = function() return accountLabel end
        accountButton = control
    else
        assert(kind == "Frame" and parent.fullName)
        overlays[parent] = control
    end
    return control
end
ns.NetworkUI.OpenAccountStock = function(anchor) stockCalls[#stockCalls + 1] = {anchor = anchor} end
ns.NetworkUI.OpenAllCharacterStock = function(actor, anchor)
    stockCalls[#stockCalls + 1] = {actor = actor, anchor = anchor}
end
local function characterRow(name, enabled)
    local row = frame(panel.ScrollBox)
    row.fullName, row.enabled = name, enabled
    row.IsEnabled = function(self) return self.enabled end
    row.IsVisible = function() return true end
    row.HookScript = backpack.HookScript
    row.OnClick = noop
    return row
end
local row = characterRow("Alt-Realm", true)
widgets[1] = row
local characterDetails = {regionType = "ButtonFrame", region = panel}
listeners[1](characterDetails)
assert(not accountButton, "do not build the controls before the native hidden picker has initialized")
panel.visible = true
panel:OnShow()
listeners[1](characterDetails)
assert(accountButton.text == "Account stock" and #rosterLabels == 1 and rosterLabels[1].text
    and row.OnClick == noop, "the Baganator picker only shows the existing browse hint under Account stock")
assert(accountButton.highlight == "search-highlight" and accountLabel.justification == "LEFT")
accountButton:OnClick()
assert(#stockCalls == 1 and stockCalls[1].anchor == panel, "the header opens searchable account stock")
row:OnMouseDown("LeftButton")
row:OnMouseUp("LeftButton")
assert(#stockCalls == 1, "native left-click selection remains independent")
row:OnMouseDown("RightButton")
row:OnMouseUp("RightButton")
assert(#stockCalls == 2 and stockCalls[2].actor == "alt-realm" and stockCalls[2].anchor == panel)
row:OnMouseDown("RightButton")
row.fullName = "Self-Realm"
row:OnMouseUp("RightButton")
assert(#stockCalls == 2, "a pooled row cannot open a different character after recycling")
row.enabled = false
row:OnDisable()
local selected = assert(overlays[row], "the disabled native selection retains a right-click surface")
selected:OnMouseDown("RightButton")
selected:OnMouseUp("RightButton")
assert(selected.shown and #stockCalls == 3 and stockCalls[3].actor == "self-realm",
    "the selected current character can also show unified storage")
row.enabled = true
row:OnEnable()
assert(not selected.shown)
local inserted = characterRow("Alt-Realm", true)
initialized(inserted)
inserted:OnMouseDown("RightButton")
inserted:OnMouseUp("RightButton")
assert(#stockCalls == 4 and stockCalls[4].actor == "alt-realm", "rows allocated while scrolling receive the same action")

print("Baganator cached stock requests, verified Mail toolbar, and All Characters storage passed")
