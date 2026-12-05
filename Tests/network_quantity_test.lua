local ns = {}
assert(loadfile("FluxCraft/NetworkQuantity.lua"))("FluxLogistics", ns)
local picker = ns.NetworkQuantity

local opened, refreshed, accepted, prompted
FluxBuyEmAllCompat = {GetPurchasableBagSpace = function(itemID)
    assert(itemID == 4306)
    return 52, 20
end}
FluxBuyEmAll = {
    OpenQuantityRequest = function(_, anchor, maximum, stack, accept, initial, partial)
        opened = {anchor = anchor, maximum = maximum, stack = stack, accept = accept, initial = initial, partial = partial}
        return true
    end,
    IsQuantityRequestOpen = function(_, accept) return opened and opened.accept == accept end,
    RefreshQuantityRequest = function(_, accept, maximum)
        assert(opened.accept == accept)
        refreshed = maximum
        if maximum < 1 then opened = nil end
    end,
}

local available, anchor = 30, {}
anchor.HookScript = function(self, event, callback)
    assert(event == "OnHide" and not self.onHide)
    self.onHide = callback
end
local options = {itemID = 4306, initial = 26, getMaximum = function() return available end,
    submit = function(count)
        accepted = count
        return prompted
    end}
assert(picker.Open(anchor, options))
assert(opened.anchor == anchor and opened.maximum == 30 and opened.stack == 20
    and opened.initial == 26 and opened.partial == 12, "uses FluxUI vendor stack and partial increments")
assert(picker.IsShown())
available = 18
assert(not opened.accept(26) and refreshed == 18 and not accepted, "checks availability again before requesting")
assert(not opened.accept(17) and accepted == 17 and picker.IsShown(), "a failed request leaves the vendor picker open")
local first = opened.accept
assert(picker.Open(anchor, options) and opened.initial == 18)
assert(not first(12) and accepted == 17, "a stale picker callback cannot submit a replacement request")
prompted = true
assert(opened.accept(12) and accepted == 12 and not picker.IsShown())
assert(picker.Open(anchor, options))
anchor:onHide()
assert(not picker.IsShown() and not opened, "hiding the source closes its active picker")
assert(picker.Open(nil, options))
available = 0
picker.Refresh()
assert(not picker.IsShown() and refreshed == 0)

-- The release test runs without the separate addon. Passing its Lua file
-- exercises the installed bridge in addition to the public adapter seam.
local vendorPath = arg and arg[1]
if vendorPath then
    dofile("Tests/ui_fixture.lua")
    local nativeCreateFrame = CreateFrame
    local frames = {}
    CreateFrame = function(...)
        local frame = nativeCreateFrame(...)
        frame.Enable = function(self) self:SetEnabled(true) end
        frame.Disable = function(self) self:SetEnabled(false) end
        frame.IsEnabled = function(self) return self.enabled ~= false end
        frames[#frames + 1] = frame
        return frame
    end
    local frame = CreateFrame("Frame")
    BuyEmAllFrame = frame
    frame.strata, frame.clamped = "HIGH", false
    frame.GetFrameStrata = function(self) return self.strata end
    frame.IsClampedToScreen = function(self) return self.clamped end
    frame.SetFrameStrata = function(self, value) self.strata = value end
    frame.SetClampedToScreen = function(self, value) self.clamped = value end
    frame:Hide()
    for _, name in ipairs({"LeftButton", "RightButton", "OkayButton", "CancelButton", "MaxButton", "StackButton", "Text",
        "Currency1", "Currency2", "Currency3", "CurrencyAmt1", "CurrencyAmt2", "CurrencyAmt3"}) do
        _G["BuyEmAll" .. name] = CreateFrame("Frame")
    end
    StaticPopup_Hide = function() end
    GameTooltip = CreateFrame("Frame")
    GameTooltip.SetOwner = function() end
    floor = math.floor
    local purchases = {}
    BuyMerchantItem = function(slot, count) purchases[#purchases + 1] = {slot, count} end
    MerchantFrame = CreateFrame("Frame")
    FluxBuyEmAll = nil
    local firstOwnerFrame = #frames + 1
    assert(loadfile(vendorPath))()
    local owner, purchaseLoop = FluxBuyEmAll, frames[firstOwnerFrame + 1]
    frame:SetScript("OnHide", function() owner:OnHide() end)
    owner.stack, owner.max, owner.split, owner.itemIndex = 5, 65, 3, 7
    available, prompted = 30, false
    options.initial = nil
    assert(picker.Open(anchor, options) and frame:IsShown() and frame.strata == "FULLSCREEN_DIALOG")
    assert(BuyEmAllText:GetText() == 1 and frame.points.BOTTOMLEFT[1] == anchor)
    owner:OnKeyDown("LEFT")
    assert(BuyEmAllText:GetText() == 1, "keyboard cannot go below one in request mode")
    owner:OnClick(BuyEmAllStackButton, "LeftButton")
    assert(BuyEmAllText:GetText() == 12, "Stack uses the vendor partial-fit increment")
    owner:OnClick(BuyEmAllStackButton, "RightButton")
    assert(BuyEmAllText:GetText() == 1)
    owner:OnChar("2")
    owner:OnChar("9")
    owner:OnKeyDown("ENTER")
    assert(accepted == 29 and frame:IsShown())
    owner:DoPurchase(1)
    assert(not purchaseLoop.scripts.OnUpdate and #purchases == 0, "an active request cannot dispatch a merchant purchase")
    owner:OnClick(BuyEmAllMaxButton)
    assert(BuyEmAllText:GetText() == 30)
    available = 12
    picker.Refresh()
    assert(BuyEmAllText:GetText() == 12 and BuyEmAllCurrencyAmt1:GetText() == "")
    prompted = true
    owner:OnClick(BuyEmAllOkayButton)
    assert(accepted == 12 and not frame:IsShown() and not picker.IsShown())
    assert(owner.stack == 5 and owner.max == 65 and owner.split == 3 and frame.strata == "HIGH" and not frame.clamped)
    owner:DoPurchase(3)
    purchaseLoop:Fire("OnUpdate", 0.6)
    assert(#purchases == 1 and purchases[1][1] == 7 and purchases[1][2] == 3,
        "native merchant purchases still run after dismissing a request")
end

print("Network requests reuse the vendor quantity controls without purchasing or submitting stale amounts")
