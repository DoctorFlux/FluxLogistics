local _, FC = ...
if FC.disabled then return end

local flux = _G.Flux
local storage = flux and flux.MailStorage
if not storage or storage.version ~= 1 then return end
FC.MailStorage = storage
FC.MailStorageTransfer = storage.Transfer

local function attach()
    local current = type(_G.FluxLogisticsDB) == "table" and _G.FluxLogisticsDB
    local previous = type(_G.FluxCraftDB) == "table" and _G.FluxCraftDB
    local legacy = current or previous or {}
    -- Other settings can already have moved to FluxLogisticsDB while the
    -- storage journal still belongs to the prior root. A present journal is
    -- authoritative even if it is empty.
    if current and current.mailStorage == nil and previous and previous.mailStorage ~= nil then
        legacy = previous
    end
    if (tonumber(legacy.schema) or 0) > 2 or current and (tonumber(current.schema) or 0) > 2 then
        FC.state.mailStorageMigrationError = "legacy-schema"
        return
    end
    local followup, orders, stock = FC.NetworkFollowup, FC.NetworkOrders, FC.NetworkInventory
    local layout = current and current.mailStorageWindow
    if type(layout) ~= "table" then layout = legacy.mailStorageWindow end
    local ok, status = storage.AttachLogistics(legacy.mailStorage, layout, {
        version = 1,
        GetCurrentActor = stock and stock.GetCurrentActor,
        HasPendingMailPreparation = followup and followup.HasPendingMailPreparation,
        IsLocalMailPickupPending = followup and followup.IsLocalMailPickupPending,
        CollectStorageSupply = orders and orders.CollectStorageSupply,
        notify = function(event)
            if event ~= "NETWORK_ORDERS_CHANGED" and event ~= "READY" then FC:Emit(event) end
        end,
    })
    FC.state.mailStorageMigrationError = not ok and status or nil
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, _, name)
    if name ~= FC.name then return end
    self:UnregisterEvent("ADDON_LOADED")
    attach()
end)

FC:On("NETWORK_ORDERS_CHANGED", storage.NotifyOrders)
