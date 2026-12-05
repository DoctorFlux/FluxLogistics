local selectedRequest, accountRequest, storageClear, picker, menu, refreshed
local observers, stockScans, requestScans, browseUpdates = {}, 0, 0, 0
local requested = {all = {[23] = 5}, bags = {[23] = 2}, bank = {[23] = 1}, mail = {[23] = 2}}
local actor = {key = "home", name = "Home", world = "same"}
local alt = {key = "alt", name = "Alt", world = "same"}
local other = {key = "other", name = "Other", world = "different"}
local hidden = {key = "hidden", name = "Hidden", world = "same", hidden = true}
local item = {itemID = 23, name = "Test material", stock = {
    {characterKey = "alt", location = "bags", quantity = 7, icon = 21, quality = 2},
    {characterKey = "alt", location = "bank", quantity = 3},
    {characterKey = "alt", location = "mail", quantity = 4, observed = true, expiresAt = 101},
    {characterKey = "alt", location = "mail", quantity = 18, expiresAt = 102},
    {characterKey = "alt", location = "mail", quantity = 8, observed = true, expiresAt = 99},
    {characterKey = "alt", location = "bags", quantity = 11, isBound = true},
    {characterKey = "home", location = "bags", quantity = 15},
    {characterKey = "home", location = "mail", quantity = 2, observed = true},
    {characterKey = "other", location = "bank", quantity = 9},
    {characterKey = "hidden", location = "bank", quantity = 80},
    {location = "warband", quantity = 6},
}}
local observedBrowseRows = {
    {characterKey = "home", itemID = 24, location = "equipped", quantity = 1, link = "|Hitem:24|h[Test equipment]|h"},
    {members = {home = true, other = true}, itemID = 25, location = "guild", quantity = 8, link = "|Hitem:25|h[Test guild stock]|h"},
}
local data = {characters = {actor, alt, other, hidden}, items = {item}, observedBrowseRows = observedBrowseRows,
    byCharacter = {home = actor, alt = alt, other = other, hidden = hidden}}
local FC = {
    L = {
        mailStorage = {title = "Mail Storage", viewCharacter = "View character", characterCrafts = "Crafts",
            myMailStorage = "My Mail Storage", myMail = "My Mail", accountScope = "All Characters", sourceFilter = "Source",
            requestToStorage = "%s (Mail Storage)", requestToBags = "%s (Bags)",
            characterStockCount = "Stock %d", characterRequestHint = "Request", observedStockHint = "View only"},
        network = {stockRequestCleared = "Cleared", stockRequestQuantity = "Requested %d", errors = {},
            locations = {bags = "Bags", bank = "Bank", mail = "Mail", warband = "Warband",
                equipped = "Equipped", guild = "Guild bank"}},
    },
    Network = {
        Snapshot = function() return data end,
        Search = function(_, _, key)
            stockScans = stockScans + 1
            return key ~= "hidden" and {item} or {}
        end,
        IsObservedMail = function(stock) return stock.observed end,
        IsBoundStock = function(_, stock) return stock.isBound end,
        GetStockRequestLimit = function(_, _, requester, source, scope)
            return requester == "home" and source == "home" and scope == "mail" and 2 or 0
        end,
    },
    NetworkInventory = {GetCurrentActor = function() return actor end},
    NetworkOrders = {
        SameWorld = function(a, b) return a.world == b.world end,
        AdjustMailboxStockRequest = function(itemID, key, count, clear, delivery, location)
            selectedRequest = {itemID, key, count, clear, delivery, location}
            return {quantity = count or 1}
        end,
        GetMailboxStockRequestLimit = function(_, key) return key == "alt" and 14 or 0 end,
        GetRequestedMailboxStock = function(key, scope)
            if key ~= "alt" then return end
            requestScans = requestScans + 1
            return requested[scope or "all"]
        end,
        GetRequestedSourceCount = function() return 0 end,
        GetAccountStockRequest = function() return 14 end,
        AdjustAccountStockRequest = function(itemID, count, clear, scope)
            accountRequest = {itemID, count, clear, scope}
            return {quantity = count or 1}
        end,
        ClearMailboxStorageRequest = function(itemID, source, scope)
            storageClear = {itemID, source, scope}
        end,
        AdjustStockRequest = function(itemID, source, scope, count, clear)
            selectedRequest = {itemID, source, count, clear, nil, scope}
            return {quantity = count or 1}
        end,
    },
    NetworkQuantity = {Open = function(anchor, options) picker = {anchor = anchor, options = options} end},
    On = function(_, event, handler) observers[event] = handler end,
    Emit = function(_, event)
        if event == "MAIL_STORAGE_BROWSE_CHANGED" then browseUpdates = browseUpdates + 1 end
    end,
}
GetServerTime = function() return 100 end
CreateFrame = function()
    return {
        SetText = function(self, text) self.text = text end,
        SetScript = function(self, script, handler)
            if script == "OnClick" then self.click = handler end
            if script == "OnHide" then self.onHide = handler end
        end,
        IsVisible = function(self) return self.visible ~= false end,
        IsShown = function(self) return self.visible ~= false end,
    }
end
MenuUtil = {CreateContextMenu = function(_, build)
    menu = {}
    build(nil, {
        CreateTitle = function() end,
        CreateRadio = function(_, text, checked, select) menu[text] = {checked = checked, select = select} end,
    })
end}

assert(loadfile("FluxCraft/MailStorageBrowse.lua"))("FluxLogistics", FC)
local browse = FC.MailStorageBrowse
local selector = browse.CreateSelector({}, function() refreshed = true end)
browse.Initialize(false)
assert(browse.Selected() and not browse.IsOwnMail(), "an empty mailbox starts in account stock")
browse.Initialize(true)
selector.click(selector)
assert(browse.IsOwnMail() and menu["My Mail Storage"].checked() and menu.Alt and menu.Home and menu.Other and not menu.Hidden,
    "all visible recorded characters can be selected independently of transfer eligibility")
menu.Alt.select()
assert(browse.Selected() == "alt" and refreshed and selector.text == "Alt · All Stock")

local groups = browse.GetGroups("alt")
assert(#groups == 1 and groups[1].item.itemID == 23 and groups[1].count == 25)
assert(groups[1].item.texture == 21 and groups[1].quality == 2 and browse.GetGroups("alt") == groups)
assert(groups[1].requested == 5 and stockScans == 1 and requestScans == 1,
    "All Stock shares one scoped pending lookup with the entire grid")
requested.all[23] = 6
observers.NETWORK_ORDERS_CHANGED()
assert(browseUpdates == 1 and browse.GetGroups("alt") == groups and groups[1].requested == 6 and groups[1].count == 25
    and stockScans == 1 and requestScans == 2, "order updates refresh only pending counts")
requested.all[23] = nil
observers.NETWORK_ORDERS_CHANGED()
assert(browse.GetGroups("alt") == groups and not groups[1].requested, "cleared orders remove the pending count")
data = {characters = data.characters, items = data.items, byCharacter = data.byCharacter,
    observedBrowseRows = data.observedBrowseRows}
assert(browse.GetGroups("alt") ~= groups)

local tile = {}
assert(browse.Click(groups[1], "LeftButton", tile))
assert(selectedRequest[1] == 23 and selectedRequest[2] == "alt" and selectedRequest[3] == 1 and not selectedRequest[5])
assert(not picker)
IsShiftKeyDown = function() return true end
browse.Click(groups[1], "LeftButton", tile)
assert(selectedRequest[3] == 1 and selectedRequest[5] == "storage" and not picker)
IsControlKeyDown = function() return true end
browse.Click(groups[1], "LeftButton", tile)
assert(picker.anchor == tile and picker.options.getMaximum() == 14)
assert(picker.options.title == "Test material (Mail Storage)" and picker.options.submit(2))
assert(selectedRequest[3] == 2 and selectedRequest[5] == "storage")
browse.Click(groups[1], "RightButton", tile)
assert(selectedRequest[4] and not selectedRequest[5])
selector.click(selector)
menu.Bags.select()
assert(browse.GetGroups("alt")[1].count == 18 and browse.GetGroups("alt")[1].requested == 2,
    "bound gear and materials remain visible in recorded stock")
menu.Bank.select()
assert(browse.GetGroups("alt")[1].count == 3 and browse.GetGroups("alt")[1].requested == 1)
menu.Mail.select()
local mailbox = browse.GetGroups("alt")
assert(mailbox[1].count == 4 and mailbox[1].requested == 2 and selector.text == "Alt · Mail")
local tooltip = {}
GameTooltip = {SetOwner = function() end, SetText = function() end, Show = function() end,
    AddLine = function(_, value) tooltip[#tooltip + 1] = value end}
browse.Tooltip(mailbox[1], tile)
assert(tooltip[1] == "Stock 4" and tooltip[2] == "Requested 2")
IsControlKeyDown = nil
browse.Click(mailbox[1], "LeftButton", tile)
assert(selectedRequest[5] == "storage" and selectedRequest[6] == "mail")

local recipe = {craft = true, count = 1, item = {itemID = 30, name = "Test craft"}}
local craftScope
FC.NetworkUI = {
    GetMailboxCraftGroups = function(snapshot, who)
        assert(snapshot == data)
        craftScope = who or "account"
        return {recipe}
    end,
    ClickMailboxCraft = function(group, button, anchor, delivery)
        assert(group == recipe and button == "LeftButton" and anchor == tile and delivery == "storage")
        return true
    end,
}
selector.click(selector)
menu.Crafts.select()
assert(browse.GetGroups("alt")[1] == recipe and craftScope == "alt" and browse.Click(recipe, "LeftButton", tile))
menu["All Characters"].select()
local account = browse.Selected()
assert(browse.GetGroups(account)[1] == recipe and craftScope == "account")
local beforeAccountSearch = stockScans
menu["All Stock"].select()
local combined = browse.GetGroups(account)[1]
assert(combined.count == 57 and combined.sources.alt and combined.sources.home and combined.sources.other
    and not combined.sources.hidden, "account stock totals include visible characters and shared storage once")
assert(stockScans == beforeAccountSearch, "unfiltered account browsing reads the complete sorted snapshot directly")
IsShiftKeyDown = nil
assert(browse.Click(combined, "LeftButton", tile) and accountRequest[1] == 23 and not accountRequest[4])
IsShiftKeyDown = function() return true end
assert(browse.Click(combined, "LeftButton", tile) and selectedRequest[2] == "alt" and selectedRequest[5] == "storage")
selector.click(selector)
menu.Equipped.select()
local equipped = browse.GetGroups(account)[1]
assert(equipped.item.name == "Test equipment" and equipped.count == 1 and equipped.viewOnly
    and not browse.Click(equipped, "LeftButton", tile), "equipped stock is visible without a transfer action")
menu["Guild bank"].select()
local guild = browse.GetGroups(account)[1]
assert(guild.count == 8 and guild.viewOnly)
menu.Home.select()
assert(browse.GetGroups("home")[1].count == 8, "one recorded Guild Bank can be viewed through its members")
menu["All Characters"].select()
menu.Warband.select()
local warband = browse.GetGroups(account)[1]
assert(warband.count == 6 and type(warband.sources) == "table" and next(warband.sources) == nil,
    "ownerless Warband stock stays visible without a character donor")
IsShiftKeyDown = nil
assert(browse.Click(warband, "LeftButton", tile) and accountRequest[4] == "warband")
assert(browse.Click(warband, "RightButton", tile) and accountRequest[3] and storageClear[3] == "warband")
menu["My Mail"].select()
local ownMail = browse.GetGroups(browse.Selected())[1]
assert(browse.Selected() == "home" and ownMail.count == 2 and selector.text == "My Mail")
assert(browse.Click(ownMail, "LeftButton", tile) and selectedRequest[2] == "home" and selectedRequest[6] == "mail")
menu["My Mail Storage"].select()
assert(browse.IsOwnMail(), "the native storage parcels remain directly accessible")
print("Mailbox character stock, destination clicks, and request clear passed")
