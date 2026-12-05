local _, FC = ...
local Tooltip = {}
FC.NetworkCraftTooltip = Tooltip

local L = FC.L
local graphWidth, graphScale = 340, 0.88
local panels = setmetatable({}, {__mode = "k"})
local snapshots = setmetatable({}, {__mode = "k"})

local function descriptionText(value)
    if (not issecretvalue or not issecretvalue(value)) and type(value) == "string" and value:find("%S") then
        return value
    end
end

local function stockSource(line)
    if (line.fromBags or 0) >= line.quantity then return "Owned" end
    local source = line.sources and line.sources[1]
    if source and source.transfer then return "Covered", L.network.flowSupply end
    if source and source.location == "bank" then return "Bank" end
    return "Covered"
end

local function supplyMaterialRow(data, supply, purchaseRow)
    local row = {itemID = supply.itemID, required = supply.required or supply.quantity}
    if supply.kind == "owned" then
        row.source = supply.sourceLocation == "bank" and "Bank"
            or supply.sourceLocation == "bags" and "Owned" or "Covered"
        row.materialCount = L.network.locations[supply.sourceLocation]
    elseif supply.kind == "item" then
        row.source, row.sourceLabel = "Covered", L.network.flowSupply
        row.materialCount = L.network.locations[supply.sourceLocation]
    elseif supply.kind == "craft-output" then
        row.source, row.sourceLabel = "Covered", L.network.flowSharedCraftOutput
    else
        local crafter = data.byCharacter[supply.sourceKey]
        row.source, row.materialCount, row.children = "Make", crafter and crafter.name, {}
        local forecast = FC.Graph and FC.Graph.SupplyCraftForecast(supply, function(itemID)
            local known = data.byItem[itemID]
            return known and known.recipes
        end)
        if forecast then row.craftOutputs = {forecast}
        elseif supply.kind == "craft" then row.incompleteCraftOutput = true end
        for _, child in ipairs(supply.dependencies or {}) do
            row.children[#row.children + 1] = supplyMaterialRow(data, child, purchaseRow)
        end
        for _, shortage in ipairs(supply.purchaseRemainder or {}) do
            row.children[#row.children + 1] = purchaseRow(shortage.itemID, shortage.quantity)
        end
    end
    return row
end

function Tooltip.RequestSupplyGraph(data, recipe, itemID, quantity, plan)
    if plan.bounded or not plan.requirements then return end
    local root = {itemID = itemID, required = quantity, source = "Make", children = {},
        description = descriptionText(recipe.description)}
    local function purchaseRow(item, count)
        return {itemID = item, required = count, source = "Buy"}
    end
    local represented = {}
    for _, reagent in ipairs(recipe.reagents) do
        local material = plan.requirements[reagent.itemID]
        if material and not represented[reagent.itemID] then
            local parts = {}
            for _, route in ipairs(material.routes) do
                parts[#parts + 1] = supplyMaterialRow(data, route, purchaseRow)
            end
            if material.remaining > 0 then parts[#parts + 1] = purchaseRow(material.itemID, material.remaining) end
            if #parts == 0 then return end
            local row = #parts == 1 and parts[1] or {itemID = material.itemID, source = "Mixed", children = parts}
            row.required = material.quantity
            root.children[#root.children + 1] = row
            represented[reagent.itemID] = true
        end
    end
    return root
end

local function materialTree(data, item, route)
    local rows, offers, represented = {}, {}, {}
    local names = {[item.itemID] = item.name}
    for _, entry in ipairs(route.purchases or {}) do offers[entry.itemID] = entry end
    local function pricedRow(itemID, quantity, price, quotedQuantity)
        local vendor = price and price.source == "vendor"
        local row = {itemID = itemID, required = quantity, source = vendor and "Vendor" or "Buy"}
        if price then
            local unitCount = vendor and price.materialValue and quotedQuantity or price.quantity or quotedQuantity
            if unitCount > 0 then
                row.fullValue = (price.materialValue or price.copper) * quantity / unitCount
                row.purchases = {{purchased = quantity}}
            end
        end
        return row
    end

    local function purchaseRow(itemID, quantity, price)
        local total = offers[itemID]
        if total then
            represented[itemID] = (represented[itemID] or 0) + quantity
            names[itemID] = total.name
        end
        local quotedQuantity = quantity
        if total and total.purchase then price, quotedQuantity = total.purchase, total.quantity end
        local conversion = price and price.conversion
        if not conversion or quotedQuantity ~= quantity then return pricedRow(itemID, quantity, price, quotedQuantity) end
        local row = {itemID = itemID, required = quantity, source = "Make", sourceLabel = L[conversion.action],
            fullValue = price.materialValue, children = {
                pricedRow(conversion.input, conversion.inputCount, conversion.price, conversion.inputCount),
            }}
        if price.directQuantity > 0 then
            row.source, row.sourceLabel = "Mixed", L.essenceMixed:format(row.sourceLabel, L.Buy)
            row.children[#row.children + 1] = pricedRow(itemID, price.directQuantity, price.directPrice, price.directQuantity)
        end
        return row
    end

    local function supplyRow(supply)
        return supplyMaterialRow(data, supply, purchaseRow)
    end

    local function sourceRow(itemID, source)
        return supplyRow({itemID = itemID, sourceLocation = source.location, quantity = source.quantity,
            kind = source.transfer and "item" or "owned"})
    end

    for _, line in ipairs(route.reagents or {}) do
        local planned = route.materialSupply and route.materialSupply[line.itemID]
        local sources = line.sources or {}
        local missing = line.uncovered or line.missing or 0
        local supplies = planned and planned.routes or {}
        local conversion, converted = line.stockConversion
        if conversion then
            converted = {itemID = line.itemID, source = "Make", sourceLabel = L[conversion.action],
                required = conversion.output, children = {}}
            for _, source in ipairs(conversion.sources) do
                converted.children[#converted.children + 1] = sourceRow(conversion.input, source)
            end
        end
        local branches = #sources + #supplies + (converted and 1 or 0) + (missing > 0 and 1 or 0)
        local row
        if branches > 1 then
            local children = {}
            for _, source in ipairs(sources) do children[#children + 1] = sourceRow(line.itemID, source) end
            for _, supply in ipairs(supplies) do children[#children + 1] = supplyRow(supply) end
            if converted then children[#children + 1] = converted end
            if missing > 0 then children[#children + 1] = purchaseRow(line.itemID, missing, line.purchase) end
            row = {itemID = line.itemID, source = "Mixed", children = children}
        elseif #supplies == 1 then
            row = supplyRow(supplies[1])
        elseif converted then
            row = converted
        elseif missing > 0 then
            row = purchaseRow(line.itemID, missing, line.purchase)
        else
            local source, label = stockSource(line)
            row = {itemID = line.itemID, source = source, sourceLabel = label}
            if line.covered and line.covered > 0 then
                row.materialCount = ("%d/%d"):format(line.covered, line.quantity)
            end
        end
        names[line.itemID], row.required = line.name or names[line.itemID], line.quantity
        rows[#rows + 1] = row
    end

    for _, entry in ipairs(route.purchases or {}) do
        local remaining = entry.quantity - (represented[entry.itemID] or 0)
        if remaining > 0 then
            rows[#rows + 1] = purchaseRow(entry.itemID, remaining, entry.purchase)
        end
    end
    return {itemID = item.itemID, required = route.outputMin, source = "Make", children = rows,
        description = descriptionText(route.recipe.description)}, names
end

local function itemInfo(data, names, itemID, fallbackIcon)
    local item = data.byItem[itemID]
    local name = names[itemID] or item and item.name
    local fallback = L.item:format(itemID)
    if not name or name == fallback then
        local getName = C_Item and C_Item.GetItemNameByID or GetItemInfo
        local cached = getName and getName(itemID)
        name = (not issecretvalue or not issecretvalue(cached)) and type(cached) == "string" and cached or fallback
    end
    local getIcon = C_Item and C_Item.GetItemIconByID or GetItemIcon
    local icon = getIcon and getIcon(itemID)
    if issecretvalue and issecretvalue(icon) then icon = nil end
    if not icon and item then
        local stock = item.stock and item.stock[1]
        local recipe = item.recipes and item.recipes[1]
        icon = stock and stock.icon or recipe and recipe.icon
    end
    return name, icon or fallbackIcon or 134400
end

local function addMaterialLines(tip, lookup, rows, depth, tasks, ranges, network)
    local graph = FC.Graph
    for _, row in ipairs(rows or {}) do
        local name, icon = lookup(row.itemID)
        local iconText = ("|T%s:13:13|t "):format(icon)
        local left = string.rep("  ", math.min(depth, 3)) .. iconText .. L.network.craftMaterial:format(row.required or 0, name)
        local unit = row.displayUnitPrice or FC.Pricing.MaterialUnitPrice(row)
        local detail = unit and L.materialUnit:format(FC.Pricing.FormatCopper(unit)) or row.materialCount
        local supply = network and network.networkPresentation and network.networkPresentation[row]
        local caption = network and graph.NetworkCaption(network, row)
        local source = caption or row.sourceLabel or L[row.source] or L.unknown
        local right = detail and L.network.craftMaterialDetail:format(source, detail) or source
        tip:AddLine(L.network.craftMaterialDetail:format(left, right), 1, 0.95, 0.85, true)
        local description = descriptionText(row.description)
        if description then tip:AddLine(description, 1, 1, 1, true) end
        local output
        if graph then
            local outputs, incomplete, confirmed = graph.CraftOutputs(row, tasks, ranges, supply and supply.outputs,
                supply and supply.incompleteOutput)
            output = graph.CraftOutputText(row, outputs, false, incomplete, confirmed)
        end
        if output then tip:AddLine(output, 0.85, 0.8, 0.67, true) end
        addMaterialLines(tip, lookup, row.children, depth + 1, tasks, ranges, network)
    end
end

function Tooltip.SnapshotGraph(root, supply, job, craftTasks)
    if not root or not FC.Graph then return end
    local saved = snapshots[root]
    local tasks = job and job.tasks
    local byTask = craftTasks or FC.Graph.CraftTasks(job)
    local forecasts = {}
    local observed = FC.Graph.ObservedQueueRoot and FC.Graph.ObservedQueueRoot(job)
    local previousRoot = saved and saved.rootObservedOutput
    local sameRoot = not observed and not previousRoot or observed and previousRoot
        and observed.quantity == previousRoot.quantity and observed.casts == previousRoot.casts
    local actorKey = job and job.characterKey
    local same = saved and sameRoot and saved.supply == supply and saved.tasks == tasks and saved.actorKey == actorKey
        and #saved.forecasts == #(tasks or {})
    for index, raw in ipairs(tasks or {}) do
        local task = byTask[raw.taskId] or raw
        local minimum, maximum, unbounded, maximumBeforeBonus = FC.Graph.YieldForecast(task)
        unbounded = unbounded == true
        local previous = saved and saved.forecasts[index]
        local matches = previous and previous.taskId == task.taskId and previous.recipeId == task.recipeId
            and previous.itemID == task.outputItemID and previous.casts == task.executions and previous.actorKey == raw.actorKey
            and previous.kind == task.kind and previous.outputKind == task.outputKind
            and previous.skillScaled == task.skillScaled and previous.minimum == minimum
            and previous.maximum == maximum and previous.unbounded == unbounded
            and previous.maximumBeforeBonus == maximumBeforeBonus
            and FC.Graph.SameCraftOutputRows(previous.outputRows, task.craftOutputRows)
            and previous.confirmedQuantity == task.confirmedCraftQuantity and previous.confirmedCasts == task.confirmedCraftCasts
        forecasts[index] = matches and previous or {taskId = task.taskId, recipeId = task.recipeId, itemID = task.outputItemID,
            kind = task.kind, outputKind = task.outputKind, casts = task.executions, skillScaled = task.skillScaled,
            minimum = minimum, maximum = maximum, unbounded = unbounded, maximumBeforeBonus = maximumBeforeBonus,
            outputRows = task.craftOutputRows, confirmedQuantity = task.confirmedCraftQuantity,
            confirmedCasts = task.confirmedCraftCasts, actorKey = raw.actorKey}
        same = same and matches
    end
    local network = FC.Graph.NetworkPresentation(root, supply)
    if same and FC.Graph.SameNetworkPresentation(saved.network, network) then return saved.tree end
    local viewContext = {networkPresentation = network}
    local actorByNode = FC.Graph.StockActors and FC.Graph.StockActors(root, FC.Graph.CraftTasks(job), actorKey) or {}
    local function snapshot(node)
        local unitPrice, average = FC.Pricing.MaterialUnitPrice(node)
        local entry = network and network[node]
        local view = {itemID = node.itemID, name = node.name, icon = node.icon, required = node.required,
            outputKind = node.outputKind, recipeId = node.recipeId, recipeID = node.recipeID,
            applicationCount = node.applicationCount, source = node.source, fullValue = node.fullValue,
            materialCount = node.materialCount, displayUnitPrice = unitPrice, displayAverage = average,
            description = descriptionText(node.description),
            sourceLabel = FC.Graph.NetworkCaption(viewContext, node) or node.sourceLabel,
            stockActorKey = actorByNode[node], stockMailRouted = entry and entry.locations and entry.locations.mail ~= nil}
        local outputs, incomplete, confirmed = FC.Graph.CraftOutputs(node, byTask, true,
            entry and entry.outputs, entry and entry.incompleteOutput)
        view.confirmedCraftOutput = node == root and observed or confirmed
        if node ~= root then view.craftOutputs, view.incompleteCraftOutput = outputs, incomplete end
        if node.children and #node.children > 0 then
            view.children = {}
            for index, child in ipairs(node.children) do view.children[index] = snapshot(child) end
        end
        return view
    end
    local tree = snapshot(root)
    snapshots[root] = {supply = supply, tasks = tasks, forecasts = forecasts, network = network, tree = tree,
        rootObservedOutput = observed, actorKey = actorKey}
    return tree
end

local function readNumber(value)
    return (not issecretvalue or not issecretvalue(value)) and type(value) == "number"
        and value >= 0 and value < math.huge and value or nil
end

function Tooltip.Clear(tip)
    local panel = panels[tip]
    if panel then
        local originalWidth, insertedWidth = panel.originalWidth, panel.insertedWidth
        panel.owner, panel.lookup, panel.overflow = nil, nil, nil
        panel.originalWidth, panel.insertedWidth = nil, nil
        panel:Hide()
        if insertedWidth and not (tip.IsForbidden and tip:IsForbidden())
            and readNumber(tip:GetMinimumWidth()) == insertedWidth then
            tip:SetMinimumWidth(originalWidth)
        end
    end
end

local function panelFor(tip)
    local panel = panels[tip]
    if not panel then
        panel = CreateFrame("Frame", nil, tip)
        panel:EnableMouse(false)
        panel:Hide()
        local function lookup(itemID)
            return panel.lookup(itemID)
        end
        local view = FC.Graph.New(panel, lookup, nil, nil, true)
        view.compact = true
        view.frame:SetPoint("TOPLEFT", panel, "TOPLEFT")
        view.frame:SetScale(graphScale)
        panel.graph = view
        panels[tip] = panel
        tip:HookScript("OnHide", Tooltip.Clear)
        tip:HookScript("OnTooltipCleared", Tooltip.Clear)
    end
    return panel
end

local function canEmbed(tip)
    if not (FC.Graph and GameTooltip_InsertFrame and tip.GetMinimumWidth and tip.NumLines
        and tip.GetLeftLine and tip.HookScript) or tip.IsForbidden and tip:IsForbidden() then return false end
    if tip.GetWidth and not readNumber(tip:GetWidth()) then return false end
    local line = tip:GetLeftLine(2)
    local height = line and line.GetLineHeight and readNumber(line:GetLineHeight())
    local spacing
    if tip.GetCustomLineSpacing then spacing = tip:GetCustomLineSpacing() end
    if issecretvalue and issecretvalue(spacing) then return false end
    return height and height > 0 and readNumber(tip:GetMinimumWidth()) and readNumber(tip:NumLines())
        and (spacing == nil or readNumber(spacing) ~= nil)
end

local function heightBudget(tip)
    local screen = GetScreenHeight and readNumber(GetScreenHeight()) or 768
    local scale = tip.GetEffectiveScale and readNumber(tip:GetEffectiveScale())
    local parentScale = UIParent and UIParent.GetEffectiveScale and readNumber(UIParent:GetEffectiveScale())
    if scale and scale > 0 and parentScale then screen = screen * parentScale / scale end
    local header = tip.GetHeight and readNumber(tip:GetHeight()) or 0
    -- Reserve space for the native header, economics, and the footer.
    return math.max(56, math.min(screen * 0.66, screen - header - 96))
end

function Tooltip.AddGraph(tip, root, lookup, output, job, compact, options)
    if not root then return end
    local function addText()
        local description = descriptionText(root.description)
        if description then tip:AddLine(description, 1, 1, 1, true) end
        local tasks = options and options.craftTasks or FC.Graph and FC.Graph.CraftTasks(job)
        local ranges = options and options.tooltipRanges
        if ranges and options.rootOutputCount and options.rootCastAmount then
            tip:AddLine(L.graphBatchOutput:format(options.rootOutputCount), 1, 1, 1, true)
        end
        local graph = FC.Graph
        local presentation = graph and graph.NetworkPresentation(root, job and job.networkSupply)
        local network = presentation and {networkPresentation = presentation}
        addMaterialLines(tip, lookup, root.children, 0, tasks, ranges, network)
    end
    if not canEmbed(tip) then
        addText()
        return
    end
    local panel = panelFor(tip)
    local view = panel.graph
    local width, scale = compact and 320 or graphWidth, compact and 0.82 or graphScale
    local budget = math.min(heightBudget(tip), compact and 272 or math.huge)
    panel.lookup = lookup
    panel.owner = tip.GetOwner and tip:GetOwner()
    view.frame:SetScale(scale)
    view:SetViewportSize(width, budget / scale)
    view:Render(root, {x = 0, y = 0, zoom = 1}, {}, nil, nil, job, output, nil, nil, options)
    local naturalHeight = view.height * scale
    local height = math.min(naturalHeight, budget)
    panel.overflow = height < naturalHeight
    panel:SetSize(width * scale, height + 4)
    view:SetViewportSize(width, height / scale)
    local originalWidth = readNumber(tip:GetMinimumWidth())
    -- The Blizzard insertion helper performs arithmetic on the panel's size.
    if not (originalWidth and readNumber(panel:GetWidth()) and readNumber(panel:GetHeight())) then
        Tooltip.Clear(tip)
        addText()
        return
    end
    GameTooltip_InsertFrame(tip, panel, 4)
    local insertedWidth = readNumber(tip:GetMinimumWidth())
    if insertedWidth and originalWidth ~= insertedWidth and tip.SetMinimumWidth then
        panel.originalWidth, panel.insertedWidth = originalWidth, insertedWidth
    end
    if panel.overflow then tip:AddLine(L.network.craftMaterialScroll, 0.75, 0.75, 0.75, true) end
end

function Tooltip.Scroll(tip, tile, delta)
    local panel = panels[tip]
    if not (panel and panel.overflow and panel.owner == tile and panel:IsVisible()
        and tip:IsOwned(tile)) then return false end
    panel.graph:Pan(0, delta * 70)
    return true
end

function Tooltip.PreserveScroll(tip, tile, redraw)
    local panel = panels[tip]
    local y = panel and panel.owner == tile and panel.overflow and panel:IsVisible() and panel.graph.y
    redraw()
    if y and panel.owner == tile and panel.overflow and panel:IsVisible() and tip:IsOwned(tile) then
        panel.graph:Pan(0, y - panel.graph.y)
    end
end

function Tooltip.AddLines(tip, data, item, route, projection, source)
    if not (tip and tip.AddLine and FC.Pricing and route) then return end
    local pricing = FC.Pricing
    local cost = projection and projection.manufacturingEstimate
    local costText = cost and pricing.FormatCopper(cost) or L.unknown
    if cost and (route.outputMin or 0) > 1 then
        costText = L.network.craftBatchCost:format(costText, route.outputMin)
    end
    local profit = projection and projection.estimatedProfit and pricing.FormatProfit(projection.estimatedProfit)
    local percent = projection and pricing.FormatProfitPercent(projection.profitOnCostPercent)
    tip:AddLine(" ")
    if source then tip:AddLine(source, 1, 0.82, 0, true) end
    tip:AddLine(L.planToCraft:format(costText))
    if pricing.CanAuctionOutput(item.itemID, route.recipe.outputLink) then
        tip:AddLine(L.planProfitCompact:format(profit or L.unknown, percent and L.planProfitRate:format(percent) or ""))
    end
    local expected = pricing.ExpectedOutputText(projection)
    if expected then tip:AddLine(expected, 0.9, 0.85, 0.72, true) end
    if route.purchaseCopper and route.purchaseCopper > 0 then
        local confidence = L.network.priceConfidence[route.priceConfidence]
        tip:AddLine(L.network.craftPurchaseCost:format(pricing.FormatCopper(route.purchaseCopper),
            confidence and confidence ~= "" and " " .. confidence or ""), 0.8, 0.8, 0.8)
    end
    if route.recipe.nativePreview then tip:AddLine(L.network.craftNativePreview, 0.75, 0.75, 0.75, true) end
    local recipe, graph = route.recipe, FC.Graph
    local output, profile = FC.CraftOutput, recipe.outputProfile
    local options = {tooltipRanges = true}
    local range
    if graph then
        local forecast = graph.PlannedCraftForecast(route, recipe)
        local minimum, maximum, unbounded, maximumBeforeBonus
        if forecast then
            minimum, maximum, unbounded = forecast.minimum, forecast.maximum, forecast.unboundedBonus
            maximumBeforeBonus = forecast.maximumBeforeBonus
            options.rootOutputCount, options.rootCastAmount =
                graph.OutputDisplay(minimum, maximum, unbounded, forecast.skillScaled, forecast.casts)
        else
            minimum, maximum, unbounded, maximumBeforeBonus = graph.YieldForecast(recipe)
        end
        range = graph.YieldRangeText(minimum, maximum, unbounded, maximumBeforeBonus)
    elseif output and output.RecipeRangeText then
        range = output.RecipeRangeText(recipe)
    end
    if range then tip:AddLine(range, 1, 1, 1, true) end
    if output and profile then
        local specialization = output.SpecializationText(profile, route.recipe.current == false)
        local active = data.activeCharacter
        local bonus = output.BonusText(profile, active and active.scopeVerified == true
            and route.recipe.characterKey == active.key)
        if specialization then tip:AddLine(specialization, 0.75, 0.75, 0.75, true) end
        if bonus then tip:AddLine(bonus, 0.75, 0.75, 0.75, true) end
    end
    local observation = output and output.ObservationText(route.recipe.outputObservation, route.recipe.batchOutputObservation)
    if observation then tip:AddLine(observation, 0.75, 0.75, 0.75, true) end
    local root, names = materialTree(data, item, route)
    local hasMaterials = #root.children > 0
    if hasMaterials or options.rootOutputCount then
        if hasMaterials then tip:AddLine(L.network.craftMaterials, 1, 0.82, 0) end
        local function lookup(itemID)
            return itemInfo(data, names, itemID, itemID == item.itemID and route.recipe.icon or nil)
        end
        local outputAmount = graph and graph.OutputAmount(nil, {output = route.outputMin})
        options.stockActorKey = route.recipe.characterKey or (route.actor and route.actor.key)
        Tooltip.AddGraph(tip, root, lookup, outputAmount, nil, nil, options)
    end
end
