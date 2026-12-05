local herb, oil, flask, elixir = 13465, 3818, 13512, 13459
local recipeID, otherRecipeID, profession = 17638, 24365, 171
GetServerTime = function() return 1730000000 end
Enum = {ItemBind = {None = 0, OnEquip = 2}}
GetItemInfo = function(itemID)
    return "Item " .. itemID, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, Enum.ItemBind.None
end

local function exercise(client, interface, fragmented, interrupted, mixology, potions, remotePolicy)
    local potion, fish, emptyVial, leadedVial, kelp, blackmouthOil = 5634, 6358, 3371, 3372, 3820, 6370
    local potionSpell, oilSpell = 6624, 7836
    local modern = client == "retail" or client == "forever"
    local workbench = remotePolicy and remotePolicy:match("^workbench%-") ~= nil
    local flaskYield, flaskMaximum = mixology and 2 or 1, mixology and 5 or 1
    local executionEvents
    CreateFrame = function()
        return {
            events = {},
            RegisterEvent = function(self, event) self.events[event] = true end,
            SetScript = function(self, script, handler)
                if script == "OnEvent" and self.events.TRADE_SKILL_CRAFT_BEGIN then executionEvents = handler end
            end,
        }
    end
    local function event(name, ...)
        assert(executionEvents)(nil, name, ...)
    end
    -- This fixture drives native results and bag updates directly. Scheduled recovery cannot run between them.
    local receiptWait
    C_Timer = {After = function(delay, callback)
        if delay == 0.35 and (remotePolicy == "unproven" or remotePolicy == "missing-output") then
            receiptWait = callback
        end
    end}
    C_TradeSkillUI = modern and {GetRemainingRecasts = function() return 0 end} or nil
    local casting, castGUID
    UnitCastingInfo = function()
        if casting then return casting.name, casting.name, nil, 1000, 2000, true, castGUID, false, casting.id end
    end
    local directory, databases, bags = {}, {}, {}
    local function actor(name)
        local key = name .. "-Realm"
        local record = {key = key, name = name, mailRecipient = name, realm = "Realm", client = client,
            interface = interface, region = 3, faction = "Alliance", scopeVerified = true}
        directory[key], databases[key], bags[key] = record, {}, {}
        return record
    end
    local drflux, furry, mario = actor("Drflux"), actor("Furrynelf"), actor("Mariosuper")
    local active, generation, slotSequence = drflux, 1, 0
    local mailbox, draft, report, envelopes = false, nil, nil, {}
    local function stack(character, itemID, quantity)
        slotSequence = slotSequence + 1
        bags[character.key][slotSequence] = {itemID = itemID, count = quantity, bag = 0, slot = slotSequence,
            guid = character.key .. ":" .. slotSequence, variantKey = "item:" .. itemID,
            locked = false, protected = false, transfer = "mailable"}
        generation = generation + 1
    end
    local function counts(character)
        local result = {}
        for _, item in pairs(bags[character.key]) do
            result[item.itemID] = (result[item.itemID] or 0) + item.count
        end
        return result
    end
    local function count(itemID) return counts(active)[itemID] or 0 end
    local function changeCount(itemID, quantity)
        for slot, item in pairs(bags[active.key]) do
            if item.itemID == itemID then bags[active.key][slot] = nil end
        end
        generation = generation + 1
        if quantity > 0 then stack(active, itemID, quantity) end
    end
    if potions then
        if potions == "carried-oil" then
            stack(mario, blackmouthOil, 6)
        else
            stack(drflux, fish, 12)
            stack(drflux, emptyVial, 6)
        end
        stack(drflux, leadedVial, 3)
        stack(drflux, kelp, 3)
        stack(furry, fish, 8)
        stack(furry, emptyVial, 4)
        stack(furry, leadedVial, 2)
        stack(furry, kelp, 2)
    else
        stack(drflux, herb, 4)
        stack(furry, herb, 6)
        stack(furry, oil, 1)
        stack(mario, herb, 2)
    end

    local fc = {target = client, state = {build = interface, clientBuild = "fixture", db = {}, ready = true}}
    local listeners = {}
    function fc:On(event, listener)
        listeners[event] = listeners[event] or {}
        table.insert(listeners[event], listener)
    end
    function fc:Emit(event, ...)
        for _, listener in ipairs(listeners[event] or {}) do listener(self, ...) end
    end
    local function recipe(id, output, input, quantity, minimum, maximum)
        return {id = id, recipeId = id, recipeID = id, name = "Item " .. output, outputItemID = output, outputKind = "item",
            yield = minimum, yieldMin = minimum, yieldMax = maximum,
            professionId = profession, learned = true, completeness = "complete", characterKey = mario.key,
            legacySpellID = not modern and not (mixology and output == flask) and id or nil,
            reagents = {{itemID = input, quantity = quantity}}}
    end
    local flaskRecipe = recipe(recipeID, flask, herb, 3 * flaskYield, flaskYield, flaskMaximum)
    local elixirRecipe = recipe(otherRecipeID, elixir, oil, 1, 1, 1)
    local catalog = {recipesById = {[recipeID] = flaskRecipe, [otherRecipeID] = elixirRecipe},
        byOutput = {[flask] = {recipeID}, [elixir] = {otherRecipeID}}, revision = 1}
    local observedRecipes = {[flask] = {flaskRecipe}, [elixir] = {elixirRecipe}}
    local finalRecipe, finalCatalog
    if remotePolicy then
        finalRecipe = recipe(1213546, 233964, flask, 1, 2, workbench and 2 or 5)
        finalRecipe.characterKey = furry.key
        finalCatalog = {recipesById = {[finalRecipe.id] = finalRecipe},
            byOutput = {[finalRecipe.outputItemID] = {finalRecipe.id}}, revision = 1}
        observedRecipes[finalRecipe.outputItemID] = {finalRecipe}
        stack(mario, herb, 16)
        LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create %sx%d."
    end
    local oilRecipe, potionRecipe
    if potions then
        oilRecipe = recipe(oilSpell, blackmouthOil, fish, 2, 1, 1)
        oilRecipe.name = "Blackmouth Oil"
        table.insert(oilRecipe.reagents, {itemID = emptyVial, quantity = 1})
        potionRecipe = recipe(potionSpell, potion, blackmouthOil, 2, 1, 1)
        potionRecipe.name = "Free Action Potion"
        table.insert(potionRecipe.reagents, {itemID = kelp, quantity = 1})
        table.insert(potionRecipe.reagents, {itemID = leadedVial, quantity = 1})
        for _, observed in ipairs({oilRecipe, potionRecipe}) do
            catalog.recipesById[observed.id] = observed
            catalog.byOutput[observed.outputItemID] = {observed.id}
            observedRecipes[observed.outputItemID] = {observed}
        end
    end
    local emptyCatalog = {recipesById = {}, byOutput = {}, revision = 1}
    local function activeCatalog()
        return active == mario and catalog or active == furry and finalCatalog or emptyCatalog
    end
    fc.Catalog = {Refresh = function() end, Get = function(id) return activeCatalog().recipesById[id] end, Snapshot = activeCatalog}
    fc.NetworkRecipes = {Snapshot = function() return {revision = 1, byItem = observedRecipes} end}
    local submissions, beforeNative = {}
    fc.Clients = {
        CurrentProfessionID = function() return (active == mario or active == furry and finalRecipe) and profession or nil, 1 end,
        Resolve = function(task)
            local selected = activeCatalog().recipesById[task.recipeId]
            return {kind = modern and client or "classic", recipeID = modern and task.recipeId or nil, index = 1,
                choice = selected.reagents, maxYield = selected.yieldMax}
        end,
        Craft = function(task, _, batch, beforeClick)
            if beforeNative then beforeNative() end
            if not beforeClick(batch) then return false, "Native batch authorization failed", "not_submitted" end
            submissions[#submissions + 1] = {recipeID = task.recipeId, batch = batch}
            return true, nil, batch
        end,
    }
    fc.InventoryAdapter = {Snapshot = function() return counts(active) end, Count = count,
        GetRevision = function() return "bags:" .. generation end,
        GetStatus = function() return {source = "fixture", sourceGeneration = 1, reliable = true} end}
    local function carried(key, location, itemID)
        if key == active.key and location == "bags" then return count(itemID) end
    end
    fc.NetworkInventory = {
        GetCurrentActor = function() return active end,
        GetActor = function(key) return directory[key] end,
        GetLocalPickupCount = carried,
        GetLiveLocationCount = carried,
        GetRequestCarriedCount = function(order) return carried(order.sourceKey, "bags", order.itemID) end,
        GetRequestSupplyLocation = function() return "bags" end,
        Snapshot = function()
            local coverage, byItem = {}, {}
            for _, character in ipairs({drflux, furry, mario}) do
                local status = character == active and "live" or "cached"
                coverage[character.key] = {bags = status}
                for itemID, quantity in pairs(counts(character)) do
                    byItem[itemID] = byItem[itemID] or {}
                    table.insert(byItem[itemID], {characterKey = character.key, location = "bags", status = status,
                        available = true, transferable = true, quantity = quantity})
                end
            end
            return {characters = {drflux, furry, mario}, activeCharacter = active, coverage = coverage,
                byItem = byItem, ready = true, provider = "fixture", revision = generation}
        end,
    }

    MailFrame = {IsShown = function() return mailbox end}
    SendMailFrame = MailFrame
    local function attachments(shipment)
        return shipment.attachments or {shipment}
    end
    Flux = {Mail = {IsDisenchantShipment = function() return true end}, Disenchant = {
        SupportsNetworkMaterialBatches = true,
        Snapshot = function()
            local items = {}
            for _, item in pairs(bags[active.key]) do items[#items + 1] = item end
            return {reliable = true, source = "fixture", sourceGeneration = 1, generation = generation, items = items}
        end,
        SplitNetworkMaterial = function(item, quantity, authorize)
            local source = assert(bags[active.key][item.slot])
            assert(source.guid == item.guid and source.count > quantity and authorize(source))
            source.count = source.count - quantity
            stack(active, source.itemID, quantity)
            return true
        end,
        PrepareShipment = function(shipment, items, confirm, authorize)
            assert(mailbox and shipment.sender == active.key and #items == #attachments(shipment))
            local attached = {}
            for _, item in ipairs(items) do
                local source = assert(bags[active.key][item.slot])
                assert(source.guid == item.identity and source.count == item.quantity and authorize(source, item, attached))
                bags[active.key][item.slot], attached[source.guid] = nil, true
                generation = generation + 1
            end
            draft, report = shipment, confirm
            return true
        end,
        SendPreparedShipment = function(shipment)
            assert(draft.reference == shipment.reference and not envelopes[shipment.reference])
            local packet = {sender = shipment.sender, recipient = shipment.recipient, byID = {}, count = 0}
            for _, member in ipairs(attachments(shipment)) do
                packet.byID[member.id], packet.count = member, packet.count + 1
            end
            envelopes[shipment.reference] = packet
            return report(shipment.id, {kind = "sent", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity, attachmentCount = packet.count,
                exactDraft = true, recipient = shipment.recipient})
        end,
        ObserveMaterialShipment = function(shipment)
            local packet = envelopes[shipment.reference]
            if not packet or packet.recipient ~= active.key then return end
            assert(packet.count == #attachments(shipment) and packet.byID[shipment.id])
            return {kind = "inbox", confirmed = true, reference = shipment.reference, itemID = shipment.itemID,
                quantity = shipment.quantity, attachmentCount = packet.count, exactEnvelope = true,
                sender = packet.sender, daysRemaining = 30, variant = shipment.variant}
        end,
        CollectShipment = function(shipment, _, attachment, capture, confirm)
            local packet = assert(envelopes[shipment.reference])
            local member = assert(packet.byID[attachment.id])
            assert(packet.recipient == active.key)
            local before = assert(capture(shipment.id, attachment.id))
            stack(active, member.itemID, member.quantity)
            packet.byID[attachment.id], packet.count = nil, packet.count - 1
            if packet.count == 0 then envelopes[shipment.reference] = nil end
            return confirm(shipment.id, {kind = "collected", confirmed = true, reference = shipment.reference,
                itemID = shipment.itemID, quantity = shipment.quantity, sender = packet.sender,
                markID = attachment.id, before = before})
        end,
    }}

    for _, module in ipairs({"Locale", "CraftOutput", "Planner", "Pricing", "Queue", "Network", "NetworkOrders",
        "NetworkFollowup", "Logistics", "NetworkCrafting", "Procurement", "Execution"}) do
        assert(loadfile("FluxCraft/" .. module .. ".lua"))("FluxLogistics", fc)
    end
    local orders, queue, followup = fc.NetworkOrders, fc.Queue, fc.NetworkFollowup
    local function login(character)
        active.currentlyActive = false
        active, generation = character, generation + 1
        character.currentlyActive = true
        fc.state.characterKey, fc.state.char = character.key, databases[character.key]
        assert(queue.Initialize(fc.state.char))
        orders.ReconcileSupply()
    end
    local function send()
        mailbox = true
        for _ = 1, 12 do followup.AutoStageAtMailbox() end
    end
    local function receive()
        for _ = 1, 12 do followup.AutoCollectAtMailbox() end
        orders.ReconcileSupply()
    end
    local function cast(selected, sequence, output)
        if modern then event("TRADE_SKILL_CRAFT_BEGIN", selected.id) end
        local guid = "cast-" .. sequence
        if not modern then
            casting, castGUID = selected, guid
            event("UNIT_SPELLCAST_START", "player", guid, selected.id)
            casting, castGUID = nil, nil
        end
        for _, input in ipairs(selected.reagents) do
            assert(count(input.itemID) >= input.quantity)
            changeCount(input.itemID, count(input.itemID) - input.quantity)
        end
        local splitResult = selected == flaskRecipe and sequence == 1
            and (remotePolicy == "split-output" or remotePolicy == "missing-output")
        if splitResult then
            stack(active, selected.outputItemID, selected.yield)
        elseif fragmented and selected.outputItemID == flask then
            stack(active, selected.outputItemID, output)
        else
            changeCount(selected.outputItemID, count(selected.outputItemID) + output)
        end
        if modern then
            event("TRADE_SKILL_ITEM_CRAFTED_RESULT", {itemID = selected.outputItemID, quantity = output, operationID = sequence})
        else
            event("UNIT_SPELLCAST_SUCCEEDED", "player", guid, selected.id)
            if splitResult then event("BAG_UPDATE_DELAYED") end
            if remotePolicy and remotePolicy ~= "unproven" then
                local link = ("|Hitem:%d|h[%s]|h"):format(selected.outputItemID, selected.name)
                event("CHAT_MSG_LOOT", ("You create %sx%d."):format(link, output),
                    "", "", "", "", "", 0, 0, "", 0, sequence, "")
                if splitResult and remotePolicy == "split-output" then
                    stack(active, selected.outputItemID, output - selected.yield)
                end
            end
        end
        event("BAG_UPDATE_DELAYED")
        orders.ReconcileSupply()
    end
    if finalRecipe then
        local adaptive = remotePolicy ~= "minimum" and remotePolicy ~= "workbench-minimum"
        local toggle = remotePolicy == "workbench-toggle"
        local startingPolicy = adaptive and not toggle and "adaptive" or "minimum"
        local partial = remotePolicy == "partial" or remotePolicy == "moved" or remotePolicy == "workbench-started"
        local firstOutput = remotePolicy == "moved" and 2 or partial and 3 or 5
        local final, finalJob
        if workbench then
            login(furry)
            local function preview()
                return fc.Logistics.Preview({recipeId = finalRecipe.id, requestedCasts = 5, bonusPolicy = startingPolicy})
            end
            local plan = assert(preview())
            assert(plan.status == "sourcing" and plan.tasks[1].executions == 5 and not fc.CraftOutput.HasVariableYield(finalRecipe)
                and fc.CraftOutput.HasVariableYield(nil, plan),
                "an actual variable supplier enables settings when the Workbench final craft has a fixed yield")
            finalJob = assert(queue.Accept(plan, preview))
            assert(queue.CanSetBonusPolicy(finalJob))
        else
            login(drflux)
            final = assert(orders.RequestCraft(finalRecipe.outputItemID, finalRecipe.id, furry.key, 10,
                {requestedCasts = 5, bonusPolicy = startingPolicy}))
        end
        local intermediate
        for _, order in ipairs(orders.GetOpen()) do
            if order.itemID == flask and order.kind == "craft" then intermediate = order end
        end
        assert(intermediate and intermediate.quantity == 5 and intermediate.sourceKey == mario.key
            and intermediate.requesterKey == furry.key and intermediate.bonusPolicy == startingPolicy)
        if workbench then
            assert(intermediate.linkedJobID == finalJob.id and not intermediate.parentOrderID)
        else
            assert(not orders.Get(final.id).sourceQueueID)
        end
        login(mario)
        local supplyJob = assert(queue.GetJob(assert(orders.Get(intermediate.id).sourceQueueID)))
        local supplyTask = supplyJob.tasks[1]
        assert(supplyTask.executions == 3 and supplyTask.yield == 2 and supplyTask.yieldMax == 5)
        if toggle then
            assert(supplyJob.goal.bonusPolicy == "minimum" and queue.CraftExecutionLimit(supplyJob, supplyTask) == 3)
            login(furry)
            assert(queue.SetBonusPolicy(finalJob, "adaptive"))
            login(mario)
            assert(supplyJob.goal.bonusPolicy == "adaptive" and orders.Get(intermediate.id).bonusPolicy == "adaptive")
        end
        assert(not queue.CanSetBonusPolicy(supplyJob)
            and not queue.SetBonusPolicy(supplyJob, adaptive and "minimum" or "adaptive"),
            "a linked supplier inherits the policy chosen for the order")
        assert(queue.CraftExecutionLimit(supplyJob, supplyTask) == (adaptive and 1 or 3))
        assert(fc.Execution.ProcessClick(supplyJob, supplyTask))
        assert(submissions[1].batch == (adaptive and 1 or 3))
        cast(flaskRecipe, 1, firstOutput)
        if remotePolicy == "unproven" or remotePolicy == "missing-output" then
            assert(receiptWait)
            receiptWait()
            orders.ReconcileSupply()
            local receipt = supplyTask.adaptiveSupplyReceipt
            assert(supplyJob.status ~= "complete" and supplyTask.remainingExecutions >= 2
                and (not receipt or receipt.quantity <= 2)
                and orders.Get(intermediate.id).status == "requested",
                "bonuses without matching creation and carried quantities cannot satisfy the shipment early")
            return
        elseif partial then
            assert(supplyJob.status == "queued" and supplyTask.remainingExecutions == math.ceil((5 - firstOutput) / supplyTask.yield)
                and supplyTask.adaptiveSupplyReceipt.quantity == firstOutput and queue.Reserved()[tostring(flask)] == firstOutput,
                "partial confirmed output is held once by its shipment")
            login(workbench and furry or drflux)
            local supplyKey = fc.Network.SupplyStockKey(mario.key, "bags", flask)
            assert(orders.GetSupplyReservations()[supplyKey] == firstOutput,
                "a requester sees the same held quantity in the offline supplier stock")
            if workbench then assert(queue.SetBonusPolicy(finalJob, "minimum")) end
            login(mario)
            if workbench then
                assert(supplyJob.goal.bonusPolicy == "adaptive" and orders.Get(intermediate.id).bonusPolicy == "adaptive",
                    "a policy change cannot restore casts already saved by a verified supplier result")
            end
            if remotePolicy == "moved" then changeCount(flask, 0) end
            assert(fc.Execution.ProcessClick(supplyJob, supplyTask) and submissions[2].batch == 1)
            cast(flaskRecipe, 2, 5 - firstOutput)
            assert(supplyJob.status == "complete" and supplyTask.completedExecutions == 2
                and supplyTask.adaptiveSupplyReceipt.quantity == 5 and count(herb) == 6,
                "confirmed lots can jointly satisfy the assigned quantity across a login")
            if remotePolicy == "moved" then
                assert(count(flask) == 5 - firstOutput and orders.Get(intermediate.id).status == "ready",
                    "the source job retains production proof while earlier units are temporarily out of bags")
                stack(mario, flask, firstOutput)
            end
        elseif adaptive then
            assert(supplyJob.status == "complete" and supplyTask.completedExecutions == 1
                and supplyTask.adaptiveSupplyReceipt.quantity == 5 and count(herb) == 12,
                "one exact five-flask result satisfies the supplier and releases the two unused casts")
        else
            assert(supplyJob.status ~= "complete" and orders.Get(intermediate.id).status == "requested",
                "minimum mode keeps the three-cast plan after the first bonus")
            cast(flaskRecipe, 2, 2)
            cast(flaskRecipe, 3, 2)
            assert(supplyJob.status == "complete" and supplyTask.completedExecutions == 3)
        end
        login(drflux)
        login(mario)
        assert(orders.Get(intermediate.id).status == "ready" and orders.Get(intermediate.id).observedOutputQuantity == 5)
        if remotePolicy == "adaptive" and client == "forever" then
            local visible = fc.NetworkCrafting.IsRecipeVisible
            fc.NetworkCrafting.IsRecipeVisible = function() return true end
            fc.NetworkRecipes.GetCooldown = function(row)
                if row.recipeId == flaskRecipe.id then
                    return {known = true, charges = 2, maxCharges = 2, observedAt = GetServerTime() - 1}
                end
            end
            local second = assert(orders.RequestCooldownCraft(flask, flaskRecipe.id, mario.key, 1, profession))
            assert(supplyTask.completedExecutions == 1 and not second.waitingForCooldown,
                "one confirmed five-item cast leaves one of the two previously observed charges available")
            assert(orders.Cancel(second.id))
            fc.NetworkRecipes.GetCooldown, fc.NetworkCrafting.IsRecipeVisible = nil, visible
        end
        if remotePolicy == "workbench-parcels" then
            changeCount(flask, 0)
            stack(mario, flask, 2)
            stack(mario, flask, 3)
        end
        send()
        login(furry)
        if workbench then
            assert(count(flask) == 0 and not queue.AreJobInputsCarried(finalJob, count),
                "a ready supplier does not unlock the Workbench before the delivery")
        else
            assert(not orders.Get(final.id).sourceQueueID, "the final order waits for its own carried delivery")
        end
        receive()
        finalJob = workbench and finalJob or assert(queue.GetJob(assert(orders.Get(final.id).sourceQueueID)))
        local finalTask = finalJob.tasks[1]
        assert(count(flask) == 5 and finalJob.goal.requestedCasts == 5 and finalTask.remainingExecutions == 5)
        if workbench then
            receive()
            assert(queue.AreJobInputsCarried(finalJob, count) and #queue.GetRequirements(finalJob) == 0
                and finalJob.reservations[tostring(flask)] == 5,
                "verified parcels credit only the matching accepted requirement, once")
        end
        mailbox = false
        assert(fc.Execution.ProcessClick(finalJob, finalTask))
        assert(submissions[#submissions].batch == 5, "the early intermediate bonus keeps the exact five final casts")
        for sequence = 4, 8 do cast(finalRecipe, sequence, sequence == 4 and not workbench and 5 or 2) end
        assert(finalJob.status == "complete" and finalTask.completedExecutions == 5
            and count(flask) == 0 and count(finalRecipe.outputItemID) == (workbench and 10 or 13))
        return
    end
    if potions then
        local cancelShare = potions == "cancel-share"
        local initialOil = potions == "carried-oil" and 6 or 0
        local totalPotions = cancelShare and 2 or 5
        local oilCasts = 2 * totalPotions - initialOil
        local route = {actor = mario, recipe = potionRecipe}
        login(drflux)
        local first = assert(fc.NetworkCrafting.RequestOutput(potion, route, 3))
        login(furry)
        local second = assert(fc.NetworkCrafting.RequestOutput(potion, route, 2))
        send()
        login(mario)
        receive()
        assert(count(kelp) > 0 and count(kelp) < 5 and count(blackmouthOil) == initialOil)
        mailbox = false
        assert(not fc.Execution.GetReadyRestockCraft() and not fc.Execution.ProcessClick() and #submissions == 0,
            "one recipe order waits for its combined material requirements before crafting the oil")

        login(drflux)
        if cancelShare then assert(orders.Cancel(first.id)) else send() end
        login(mario)
        receive()
        assert(count(fish) == 2 * oilCasts and count(emptyVial) == oilCasts
            and count(kelp) == totalPotions and count(leadedVial) == totalPotions,
            "the active requests source all materials for their potions and prerequisite")
        mailbox = false
        if potions == true then
            changeCount(fish, 2 * oilCasts - 2)
            assert(not fc.Execution.ProcessClick() and #submissions == 0,
                "a physical shortage in the combined materials cannot dispatch a single recipient's share")
            changeCount(fish, 2 * oilCasts)
        end
        local leadOrder = orders.Get(cancelShare and second.id or first.id)
        local selected = assert(queue.GetJob(assert(leadOrder.sourceQueueID)))
        local nextCraft, nextCount = fc.Execution.GetReadyRestockCraft(selected)
        assert(nextCraft and nextCraft.outputItemID == blackmouthOil and nextCount == oilCasts,
            "the pending button shows the combined oil step for the selected order")
        assert(fc.Execution.ProcessClick(selected))
        assert(#submissions == 1 and submissions[1].recipeID == oilSpell and submissions[1].batch == oilCasts,
            "make all missing Blackmouth Oil in one native batch even when another recipient has all its oil")
        for i = 1, oilCasts do cast(oilRecipe, i, 1) end
        assert(count(blackmouthOil) == 2 * totalPotions and count(potion) == 0 and not next(envelopes))
        nextCraft, nextCount = fc.Execution.GetReadyRestockCraft(selected)
        assert(nextCraft and nextCraft.outputItemID == potion and nextCount == totalPotions,
            "the pending button shows the combined potion step")
        assert(fc.Execution.ProcessClick(selected))
        assert(#submissions == 2 and submissions[2].recipeID == potionSpell and submissions[2].batch == totalPotions,
            "the crafter submits one potion batch for all active requests")
        for i = oilCasts + 1, oilCasts + totalPotions - 1 do cast(potionRecipe, i, 1) end
        send()
        assert(count(potion) == totalPotions - 1 and not next(envelopes),
            "no requester receives a share while the combined craft is running")
        mailbox = false
        cast(potionRecipe, oilCasts + totalPotions, 1)
        send()
        assert(count(potion) == 0 and count(blackmouthOil) == 0 and #submissions == 2)
        login(drflux)
        receive()
        local firstOrder = orders.Get(first.id)
        if cancelShare then
            assert(count(potion) == 0 and firstOrder.status == "cancelled")
        else
            assert(count(potion) == 3 and firstOrder.receivedQuantity == 3 and firstOrder.status == "complete")
        end
        login(furry)
        receive()
        local secondOrder = orders.Get(second.id)
        assert(count(potion) == 2 and secondOrder.receivedQuantity == 2 and secondOrder.status == "complete"
            and not next(envelopes))
        return
    end
    login(drflux)
    local flaskRoute = {actor = mario, recipe = flaskRecipe}
    local flaskOptions = fc.NetworkCrafting.HasVariableYield(flaskRoute) and {bonusPolicy = "adaptive"} or nil
    assert((flaskOptions ~= nil) == (mixology == true))
    local first = assert(fc.NetworkCrafting.RequestOutput(flask, flaskRoute, 2, flaskOptions))
    login(furry)
    local second = assert(fc.NetworkCrafting.RequestOutput(flask, flaskRoute, 2, flaskOptions))
    local different = assert(orders.RequestCraft(elixir, otherRecipeID, mario.key, 1))
    assert(first.id ~= second.id and first.requesterKey == drflux.key and second.requesterKey == furry.key,
        "matching recipe and quantity still create separate orders for distinct requesters")
    local reservedSupplies = {}
    for _, order in ipairs(orders.GetOpen()) do
        if order.kind == "item" and order.itemID == herb and order.requesterKey == mario.key then
            reservedSupplies[order.sourceKey] = (reservedSupplies[order.sourceKey] or 0) + order.quantity
        end
    end
    assert(reservedSupplies[drflux.key] == 4 and reservedSupplies[furry.key] == 6,
        "the two orders use the crafter's own two reagents once and supply the other ten from alts")

    send()
    login(mario)
    receive()
    assert(count(herb) == 8 and orders.Get(second.id).sourceQueueID and not orders.Get(first.id).sourceQueueID,
        "each order waits for its own supplies and a later request can become ready first")
    login(drflux)
    local crafterBags = fc.Network.SupplyStockKey(mario.key, "bags", herb)
    assert(orders.GetSupplyReservations()[crafterBags] == 8,
        "the crafter's queued and waiting orders keep their input reservations when another alt logs in")
    send()
    login(mario)
    receive()
    assert(count(herb) == 12 and count(oil) == 1, "all requested crafts' materials reach the assigned crafter")
    local function craftJob(request)
        local live = assert(orders.Get(request.id))
        local job = assert(queue.GetJob(assert(live.sourceQueueID)))
        local task = assert(job.tasks[1])
        assert(job.goal.networkOrderID == request.id and task.outputItemID == request.itemID
            and task.remainingExecutions == request.quantity / task.yield and #queue.GetRequirements(job) == 0)
        return job, task
    end
    local firstJob, firstTask = craftJob(first)
    local secondJob, secondTask = craftJob(second)
    local otherJob, otherTask = craftJob(different)
    assert(firstJob.id ~= secondJob.id and secondJob.id ~= otherJob.id)
    if mixology then
        assert(orders.Get(first.id).bonusPolicy == "adaptive" and orders.Get(second.id).bonusPolicy == "adaptive"
            and firstJob.goal.bonusPolicy == "adaptive" and secondJob.goal.bonusPolicy == "adaptive",
            "the default variable-yield policy survives account order storage and craft queue acceptance")
    end
    mailbox = false
    beforeNative = function() changeCount(herb, 6) end
    assert(not fc.Execution.ProcessClick(firstJob, firstTask) and #submissions == 0
        and firstTask.status == "pending" and secondTask.status == "pending",
        "stock lost during native preparation blocks the combined dispatch without crediting either order")
    beforeNative = nil
    changeCount(herb, 12)
    assert(fc.Execution.ProcessClick(firstJob, firstTask))
    local flaskCasts = 4 / flaskYield
    assert(#submissions == 1 and submissions[1].recipeID == recipeID and submissions[1].batch == flaskCasts,
        "one native submission must craft all four units for both recipients")
    local bonus = mixology and 1 or 0
    for i = 1, flaskCasts / 2 do cast(flaskRecipe, i, flaskYield + bonus) end
    send()
    assert(count(flask) == 2 + bonus and not next(envelopes), "the first recipient's two units cannot mail mid-batch")
    mailbox = false
    local flaskSubmissions = 1
    if interrupted then
        event("TRADE_SKILL_CLOSE")
        orders.ReconcileSupply()
        local ready, unfinished = orders.Get(first.id), orders.Get(second.id)
        assert(ready.status == "ready" and ready.waitingForGroupedCraft and unfinished.status == "requested",
            "an interrupted batch proves the first recipient's units while retaining the other recipient's work")
        send()
        assert(count(flask) == 2 and not next(envelopes), "proven partial output waits for the remaining casts before mailing")
        mailbox = false
        event("TRADE_SKILL_SHOW")
        assert(fc.Execution.ProcessClick(secondJob, secondTask))
        assert(#submissions == 2 and submissions[2].recipeID == recipeID and submissions[2].batch == 2,
            "resuming an interrupted order submits only its unfinished casts")
        flaskSubmissions = 2
    end
    for i = flaskCasts / 2 + 1, flaskCasts do cast(flaskRecipe, i, flaskYield) end
    assert(firstJob.status == "complete" and secondJob.status == "complete" and #submissions == flaskSubmissions,
        "both recipient orders must complete before delivery")
    assert(orders.Get(first.id).status == "ready" and orders.Get(second.id).status == "ready"
        and orders.Get(different.id).status == "requested" and count(flask) == 4 + bonus)
    assert(fc.Execution.ProcessClick(otherJob, otherTask))
    local otherSubmission = submissions[flaskSubmissions + 1]
    assert(#submissions == flaskSubmissions + 1 and otherSubmission.recipeID == otherRecipeID and otherSubmission.batch == 1,
        "a different recipe stays out of the combined craft")
    cast(elixirRecipe, 5, 1)
    assert(otherJob.status == "complete" and orders.Get(different.id).status == "ready" and count(elixir) == 1)
    send()
    assert(count(flask) == bonus and count(elixir) == 0,
        "the requested units leave the crafter's bags and bonus output stays with the crafter")
    if fragmented then
        local shipments = {}
        for _, packet in pairs(envelopes) do
            for _, member in pairs(packet.byID) do
                if member.itemID == flask then
                    assert(member.quantity == 1)
                    shipments[packet.recipient] = (shipments[packet.recipient] or 0) + 1
                end
            end
        end
        assert(shipments[drflux.key] == 2 and shipments[furry.key] == 2,
            "separate finished stacks retain each request's destination")
    end
    local function delivered(request, character, otherItem, otherQuantity)
        login(character)
        if fragmented and character == drflux then
            assert(followup.AutoCollectAtMailbox() and count(flask) == 1)
            assert(orders.Get(request.id).status ~= "complete",
                "the first of two finished parcels cannot complete the original request")
        end
        receive()
        assert(count(request.itemID) == request.quantity and count(otherItem) == otherQuantity)
        local order = assert(orders.Get(request.id))
        assert(order.status == "complete" and order.quantity == request.quantity
            and order.receivedQuantity == request.quantity,
            "collection settles the original request's full quantity without shrinking it to one parcel")
    end
    delivered(first, drflux, elixir, 0)
    delivered(second, furry, elixir, 1)
    assert(orders.Get(different.id).status == "complete" and not next(envelopes),
        "every output reaches its own requester and no shipment remains")
end

for client, interface in pairs({retail = 120107, forever = 16001, classic = 50504, anniversary = 20506, era = 11509}) do
    exercise(client, interface)
    exercise(client, interface, false, false, false, true)
end
exercise("era", 11509, true)
exercise("era", 11509, true, true)
exercise("era", 11509, false, false, true)
exercise("era", 11509, false, false, true, nil, "adaptive")
exercise("era", 11509, false, false, true, nil, "split-output")
exercise("era", 11509, false, false, true, nil, "missing-output")
exercise("era", 11509, false, false, true, nil, "minimum")
exercise("era", 11509, false, false, true, nil, "partial")
exercise("era", 11509, false, false, true, nil, "moved")
exercise("era", 11509, false, false, true, nil, "unproven")
exercise("forever", 16001, false, false, true, nil, "adaptive")
exercise("era", 11509, false, false, true, nil, "workbench-adaptive")
exercise("era", 11509, false, false, true, nil, "workbench-minimum")
exercise("era", 11509, false, false, true, nil, "workbench-toggle")
exercise("era", 11509, false, false, true, nil, "workbench-started")
exercise("era", 11509, false, false, true, nil, "workbench-parcels")
exercise("era", 11509, false, false, false, "carried-oil")
exercise("anniversary", 20506, false, false, false, "cancel-share")
print("Account craft requests reserve shared inputs, craft a single native batch and deliver exact quantities")
