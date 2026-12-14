local _, FC = ...
local L = FC.L
local Graph = {}
FC.Graph = Graph

local WIDTH, HEIGHT = 186, 32
local OUTPUT_WIDTH, OUTPUT_HEIGHT = 214, 46
local PRICED_OUTPUT_WIDTH, PRICED_OUTPUT_HEIGHT = 232, 62
local X_STEP, Y_STEP = 206, 70
local CARD_RIGHT_INSET, SOURCE_LINE_HEIGHT, SOURCE_LINE_TOP = 7, 15, -17
local DESCRIPTION_INSET, DESCRIPTION_PADDING = 7, 6

local function readMeasurement(value)
    if (not issecretvalue or not issecretvalue(value)) and type(value) == "number" then return value end
end

local function viewportSize(view)
    if view.fixedViewportWidth then return view.fixedViewportWidth, view.fixedViewportHeight end
    local width, height = view.frame:GetSize()
    return readMeasurement(width), readMeasurement(height)
end

function Graph.RootPath(root)
    if not root then return end
    if root.outputKind == "enchant" then
        return "enchant:" .. tostring(root.recipeID or root.recipeId)
    end
    return tostring(root.itemID)
end

function Graph.EnchantDescription(node)
    local function readable(value)
        return (not issecretvalue or not issecretvalue(value)) and type(value) == "string" and value:find("%S")
            and value or nil
    end
    local description = readable(node.description)
    if description then return description end
    -- Older saved plans can pick up the description from the current catalog.
    if node.outputKind == "enchant" and FC.Catalog and FC.Catalog.Get then
        local recipe = FC.Catalog.Get(node.recipeID or node.recipeId)
        if recipe and recipe.outputKind == "enchant" then return readable(recipe.description) end
    end
end

function Graph.CompactWidth(viewWidth)
    return math.max(148, math.min(324, viewWidth - 28))
end

local function arrangeBranches(root, viewWidth, sizeCard)
    local margin, gutter = 12, 12
    local minColumnWidth, maxCardWidth = 220, 432
    local right = 0
    local function arrange(card, x, y, space)
        card.x, card.y = x, y
        card.width = math.min(maxCardWidth, space)
        if sizeCard then sizeCard(card) end
        right = math.max(right, x + card.width)
        local bottom = y + card.height
        local children = card.children
        if not children then return bottom end

        local indent = math.min(14, math.max(0, space - 138))
        local childSpace = space - indent
        local columns = math.min(3, #children, math.max(1, math.floor((childSpace + gutter) / (minColumnWidth + gutter))))
        local columnWidth = math.floor((childSpace - (columns - 1) * gutter) / columns)
        local columnEnds = {}
        for column = 1, columns do columnEnds[column] = bottom end
        for _, child in ipairs(children) do
            local column = 1
            for candidate = 2, columns do
                if columnEnds[candidate] < columnEnds[column] then column = candidate end
            end
            local left = x + indent + (column - 1) * (columnWidth + gutter)
            if columns > 1 then child.branchRailY = y + card.height + 5 end
            local gap = columns > 1 and columnEnds[column] == y + card.height and 13 or 3
            columnEnds[column] = arrange(child, left, columnEnds[column] + gap, columnWidth)
            bottom = math.max(bottom, columnEnds[column])
        end
        return bottom
    end

    local bottom = arrange(root, margin, 8, math.max(148, math.floor(viewWidth) - 2 * margin))
    return right + margin, bottom + margin
end

-- Layout reads the plan only. Occurrences share allocations in that plan, while
-- retaining independent fold state and hit regions.
function Graph.Layout(root, collapsed, compactWidth, showOutputPrices, responsiveWidth, sizeCard)
    local cards, leaves, cursor, width, height = {}, 0, 8, compactWidth or WIDTH, HEIGHT
    local outputWidth = showOutputPrices and PRICED_OUTPUT_WIDTH or OUTPUT_WIDTH
    local outputHeight = showOutputPrices and PRICED_OUTPUT_HEIGHT or OUTPUT_HEIGHT
    local function visit(node, path, depth, parent)
        local output = not parent
        local y = parent and parent.y + math.max(Y_STEP, parent.height + 3) or 12
        local card = {node = node, path = path, parent = parent, y = y,
            width = output and outputWidth or WIDTH, height = output and outputHeight or HEIGHT}
        if compactWidth then
            local indent = math.min(depth * 14, math.max(0, compactWidth - 138))
            card.width = output and compactWidth or math.max(138, compactWidth - math.max(32, indent + 8))
            card.x, card.y = 12 + indent, cursor
        end
        if not responsiveWidth and sizeCard then sizeCard(card) end
        if compactWidth then
            cursor = cursor + card.height + 3
        end
        cards[#cards + 1] = card
        if parent and responsiveWidth then
            parent.children = parent.children or {}
            parent.children[#parent.children + 1] = card
        end
        local children = node.children or {}
        -- Keep the recipe's direct reagents visible even if an older view folded the output.
        card.foldable = not output and #children > 0
        if #children == 0 or card.foldable and collapsed[path] then
            if not compactWidth then card.x = leaves * X_STEP + 22 end
            leaves = leaves + 1
        else
            local first, last
            for i, child in ipairs(children) do
                local nested = visit(child, path .. "/" .. i .. "-" .. tostring(child.itemID), depth + 1, card)
                local center = nested.x + nested.width / 2
                first, last = first or center, center
            end
            if not compactWidth then card.x = (first + last - card.width) / 2 end
        end
        width, height = math.max(width, card.x + card.width + 12), math.max(height, card.y + card.height + 12)
        return card
    end
    if root then visit(root, Graph.RootPath(root), 0) end
    if responsiveWidth and cards[1] then width, height = arrangeBranches(cards[1], responsiveWidth, sizeCard) end
    return cards, width, height
end

local function color(texture, r, g, b, a)
    if texture.SetColorTexture then texture:SetColorTexture(r, g, b, a)
    else texture:SetTexture(r, g, b, a) end
end

local function label(frame, font)
    local text = frame:CreateFontString(nil, "OVERLAY", font)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    return text
end

local function networkSupply(purchase, byRequirement)
    local supply = byRequirement and byRequirement[purchase.requirementId]
    return supply and supply.covered > 0 and supply.routes and #supply.routes > 0 and supply or nil
end

local function networkCaption(supply)
    for _, route in ipairs(supply.routes) do
        if route.kind == "craft" then return L.network.flowCraft end
    end
    return L.network.flowSupply
end

function Graph.SourceLabel(node, byRequirement)
    if node.nativePreview then
        return node.craftingQuality and L.craftOutputQuality:format(node.craftingQuality) or ""
    end
    if node.outputKind == "enchant" then
        return L.enchanting.apply
    end
    local parts = {}
    for _, craft in ipairs(node.crafts or {}) do
        local count = craft.executions or craft.count or craft.craftCount
        if count then
            parts[#parts + 1] = L.sourceFrom:format(L[craft.essenceAction] or L.Make, count * (craft.yield or node.yield or 1))
        end
    end
    if #parts == 0 and (node.craftCount or 0) > 0 then
        parts[#parts + 1] = L.sourceFrom:format(L.Make, node.craftCount * (node.yield or 1))
    end
    for _, purchase in ipairs(node.purchases or {}) do
        local supply = networkSupply(purchase, byRequirement)
        if supply then
            parts[#parts + 1] = networkCaption(supply)
        else
            local name = purchase.kind == "bank" and L.Bank or purchase.kind == "vendor" and L.Vendor or L.Buy
            parts[#parts + 1] = L.sourceFrom:format(name, purchase.purchased or purchase.quantity or 0)
        end
    end
    if not node.purchases and (node.buy or 0) > 0 then
        parts[#parts + 1] = L.sourceFrom:format(L.Buy, node.buy)
    end
    return #parts > 0 and table.concat(parts, " + ") or L[node.source] or L.unknown
end


function Graph:NetworkCaption(node)
    local entry = self.networkPresentation and self.networkPresentation[node]
    local caption = entry and entry.caption
    return caption and node.essenceAction and (L[node.essenceAction] .. " + " .. caption) or caption
end

function Graph.OutputAmount(recipe, summary)
    local total = summary and summary.output
    if type(total) ~= "number" or total < 1 or total % 1 ~= 0 then return end
    local minimum, maximum = recipe and recipe.yield, recipe and recipe.yieldMax
    local executions = summary.executions
    if type(minimum) == "number" and minimum > 0 and minimum % 1 == 0 and type(maximum) == "number"
        and maximum > minimum and maximum % 1 == 0 and type(executions) == "number" and executions > 0 then
        return L.recipeYieldRange:format(total, total + executions * (maximum - minimum))
    end
    return ("%d"):format(total)
end

function Graph.CraftTasks(job)
    if not job or not job.tasks then return end
    local byID = {}
    for _, task in ipairs(job.tasks) do
        if task.taskId then byID[task.taskId] = task end
    end
    return byID
end

local function positiveUnits(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local function perCraftRange(minimum, maximum)
    if positiveUnits(maximum) and maximum > minimum then
        return L.recipeYieldRange:format(minimum, maximum)
    end
end

function Graph.PossibleAmount(minimum, maximum, unbounded)
    if not positiveUnits(minimum) then return end
    if unbounded then return L.graphBonusAmount:format(minimum) end
    return perCraftRange(minimum, maximum)
end

local function beforeBonusText(minimum, maximum)
    local range = positiveUnits(minimum) and perCraftRange(minimum, maximum)
    return range and L.recipeOutputBeforeBonus:format(range) or nil
end

function Graph.YieldRangeText(minimum, maximum, unbounded, maximumBeforeBonus)
    local range = Graph.PossibleAmount(minimum, maximum, unbounded)
    local text = range and L.recipeOutputRange:format(range)
    local before = beforeBonusText(minimum, maximumBeforeBonus)
    if text and before then return text .. "\n" .. before end
    return text or before
end

function Graph.BatchOutputRange(minimum, maximum, unbounded, casts, total)
    if not (positiveUnits(minimum) and positiveUnits(casts)) then return end
    total = total or minimum * casts
    if not positiveUnits(total) then return end
    local possible = positiveUnits(maximum) and maximum >= minimum
        and total + (maximum - minimum) * casts or nil
    return Graph.PossibleAmount(total, possible, unbounded)
end

function Graph.YieldForecast(recipe)
    if not recipe or not positiveUnits(recipe.yield) then return end
    local maximum, unbounded, skillScaled = recipe.yieldMax, recipe.unboundedBonus, recipe.skillScaled
    if recipe.outputRangeUnknown then maximum = nil end
    local profile, maximumBeforeBonus = recipe.outputProfile, recipe.yieldMaxBeforeBonus
    if profile then
        skillScaled = profile.skillOutput ~= nil
        if profile.possibleOutputMax then
            maximum = profile.possibleOutputMax
            unbounded = nil
        elseif profile.bonusPossible or profile.bonusKnown == false then
            maximum = nil
            unbounded = profile.bonusPossible == true and profile.bonusKnown == true
            local output = FC.CraftOutput
            if output and output.BeforeBonusMaximum then
                maximumBeforeBonus = output.BeforeBonusMaximum(profile, recipe.yield)
            end
        elseif maximum == nil and not recipe.outputRangeUnknown then
            maximum = profile.outputMax
        end
    end
    if skillScaled then maximum, unbounded = nil, nil end
    if not positiveUnits(maximum) or maximum < recipe.yield then maximum = nil end
    if maximum or skillScaled or not positiveUnits(maximumBeforeBonus) or maximumBeforeBonus <= recipe.yield then
        maximumBeforeBonus = nil
    end
    return recipe.yield, maximum, unbounded, maximumBeforeBonus
end

local function canExtendCraftForecast(forecast)
    return not (forecast.skillScaled or forecast.unboundedBonus)
        and (not forecast.maximum or forecast.maximum == forecast.minimum)
end

local function extendCraftForecast(forecast, recipe)
    local minimum, maximum, unbounded, maximumBeforeBonus = Graph.YieldForecast(recipe)
    if minimum ~= forecast.minimum then return end
    if not forecast.maximum and not forecast.skillScaled and not forecast.maximumBeforeBonus then
        forecast.maximumBeforeBonus = maximumBeforeBonus
    end
    if not canExtendCraftForecast(forecast) then return end
    local profile = recipe.outputProfile
    forecast.skillScaled = recipe.skillScaled == true or (profile ~= nil and profile.skillOutput ~= nil)
    if forecast.skillScaled then
        forecast.maximum, forecast.unboundedBonus, forecast.maximumBeforeBonus = nil, nil, nil
    elseif unbounded or maximum and maximum > minimum then
        forecast.maximum, forecast.unboundedBonus = maximum, unbounded
        if maximum then forecast.maximumBeforeBonus = nil end
    end
end

function Graph.PlannedCraftForecast(plan, recipe)
    if not (positiveUnits(plan.crafts) and positiveUnits(plan.outputMin)) then return end
    local casts = plan.crafts
    local minimum = plan.outputMin / casts
    if not positiveUnits(minimum) then return end
    local maximum = positiveUnits(plan.outputMax) and plan.outputMax / casts or nil
    if not positiveUnits(maximum) or maximum < minimum then maximum = nil end
    local forecast = {casts = casts, minimum = minimum, skillScaled = plan.skillScaled == true}
    if not plan.skillScaled then
        forecast.maximum, forecast.unboundedBonus = maximum, plan.unboundedBonus
        local before = plan.yieldMaxBeforeBonus
        if not maximum and positiveUnits(before) and before > minimum then forecast.maximumBeforeBonus = before end
    end
    if recipe then extendCraftForecast(forecast, recipe) end
    return forecast
end

function Graph.SupplyCraftForecast(work, recipesForItem)
    if work.kind ~= "craft" then return end
    local forecast = Graph.PlannedCraftForecast(work)
    if not forecast then return end
    if recipesForItem and (canExtendCraftForecast(forecast) or forecast.unboundedBonus and not forecast.maximumBeforeBonus)
        and work.sourceKey and work.recipeId then
        local match
        local recipes = FC.NetworkRecipes
        local matchesRecipe = recipes and recipes.MatchesRecipe
        for _, recipe in ipairs(recipesForItem(work.itemID) or {}) do
            if recipe.characterKey == work.sourceKey and (recipe.recipeId == work.recipeId
                or matchesRecipe and matchesRecipe(recipe, work.recipeId)) then
                if match then match = nil; break end
                match = recipe
            end
        end
        if match then extendCraftForecast(forecast, match) end
    end
    return forecast
end

local accountStockLocations = {"bags", "bank", "mail", "warband"}

function Graph.NetworkPresentation(root, supply)
    if not (root and supply and next(supply)) then return end
    local claims = {}
    for _, assignment in pairs(supply) do
        if assignment.requirementId and positiveUnits(assignment.covered) and assignment.routes and #assignment.routes > 0 then
            local qualified = true
            for _, work in ipairs(assignment.routes) do
                if work.itemID ~= assignment.itemID or not positiveUnits(work.required or work.quantity) then
                    qualified = false
                    break
                end
            end
            claims[assignment.requirementId] = {assignment = assignment, index = 1, used = 0,
                remaining = assignment.covered, qualified = qualified}
        end
    end
    if not next(claims) then return end

    local catalog, checked
    local function recipesForItem(itemID)
        if not checked then
            local recipes = FC.NetworkRecipes
            catalog, checked = recipes and recipes.Snapshot and recipes.Snapshot(), true
        end
        return catalog and catalog.byItem and catalog.byItem[itemID]
    end
    local entries = {}
    local function visit(node)
        local entry, uncovered, accountStock
        for _, purchase in ipairs(node.purchases or {}) do
            local claim = claims[purchase.requirementId]
            local need = purchase.kind == "vendor" and purchase.required
                or purchase.purchased or purchase.required or purchase.quantity or node.required
            if claim and (not claim.assignment.itemID or claim.assignment.itemID == node.itemID) then
                accountStock = accountStock or purchase.accountStock
                if not claim.qualified or not positiveUnits(need) then
                    entry = entry or {}
                    entry.caption = entry.caption or networkCaption(claim.assignment)
                else
                    local requested = need
                    need = math.min(need, claim.remaining)
                    local outsideCoverage = requested - need
                    local routes = claim.assignment.routes
                    while need > 0 and routes[claim.index] do
                        local work = routes[claim.index]
                        local amount = work.required or work.quantity
                        local used = math.min(need, amount - claim.used)
                        entry = entry or {}
                        if work.kind == "craft" and claim.used == 0 then
                            entry.caption = L.network.flowCraft
                            local forecast = work.itemID == node.itemID and Graph.SupplyCraftForecast(work, recipesForItem)
                            if forecast then
                                entry.outputs = entry.outputs or {}
                                entry.outputs[#entry.outputs + 1] = forecast
                            elseif work.itemID == node.itemID then
                                entry.incompleteOutput = true
                            end
                        elseif work.kind == "craft" or work.kind == "craft-output" then
                            if entry.caption ~= L.network.flowCraft then entry.caption = L.network.flowSharedCraftOutput end
                        elseif work.sourceKey and work.sourceKey == work.requesterKey and L.locations
                            and (work.sourceLocation == "bags" or work.sourceLocation == "bank"
                                or work.sourceLocation == "mail" or work.sourceLocation == "warband")
                            and L.locations[work.sourceLocation] then
                            local location = work.sourceLocation
                            entry.locations = entry.locations or {}
                            entry.locations[location] = (entry.locations[location] or 0) + used
                        else
                            entry.caption = entry.caption or L.network.flowSupply
                        end
                        need, claim.remaining, claim.used = need - used, claim.remaining - used, claim.used + used
                        if claim.used == amount then claim.index, claim.used = claim.index + 1, 0 end
                    end
                    local remaining = outsideCoverage + need
                    if remaining > 0 then
                        uncovered = uncovered or {}
                        local source = purchase.kind == "bank" and L.Bank or purchase.kind == "vendor" and L.Vendor or L.Buy
                        uncovered[#uncovered + 1] = L.sourceFrom:format(source, remaining)
                    end
                end
            end
        end
        if entry and accountStock and not node.essenceAction then
            local made = 0
            for _, craft in ipairs(node.crafts or {}) do made = made + (craft.outputQuantity or 0) end
            if made > 0 then
                uncovered = uncovered or {}
                uncovered[#uncovered + 1] = L.sourceFrom:format(L.Make, made)
            end
            for _, purchase in ipairs(node.purchases or {}) do
                if not claims[purchase.requirementId] and positiveUnits(purchase.required) then
                    uncovered = uncovered or {}
                    local source = purchase.kind == "bank" and L.Bank or purchase.kind == "vendor" and L.Vendor or L.Buy
                    uncovered[#uncovered + 1] = L.sourceFrom:format(source, purchase.required)
                end
            end
        end
        if entry then
            local parts = {}
            if entry.caption then parts[#parts + 1] = entry.caption end
            if entry.locations then
                for _, location in ipairs(accountStockLocations) do
                    local quantity = entry.locations[location]
                    if positiveUnits(quantity) then
                        local label = location == "mail" and (L.graphStockMailPickup or L.locations.mail) or L.locations[location]
                        parts[#parts + 1] = L.sourceFrom:format(label, quantity)
                    end
                end
            end
            for _, remainder in ipairs(uncovered or {}) do parts[#parts + 1] = remainder end
            entry.caption = table.concat(parts, " + ")
        end
        entries[node] = entry
        for _, child in ipairs(node.children or {}) do visit(child) end
    end
    visit(root)
    return next(entries) and entries or nil
end

function Graph.SameCraftOutputRows(left, right)
    if left == right then return true end
    left, right = left or {}, right or {}
    if #left ~= #right then return false end
    for index, forecast in ipairs(left) do
        local other = right[index]
        if forecast.casts ~= other.casts or forecast.minimum ~= other.minimum or forecast.maximum ~= other.maximum
            or forecast.maximumBeforeBonus ~= other.maximumBeforeBonus
            or forecast.unboundedBonus ~= other.unboundedBonus or forecast.skillScaled ~= other.skillScaled then return false end
    end
    return true
end

function Graph.SameNetworkPresentation(left, right)
    if left == right then return true end
    if not left or not right then return false end
    for node, entry in pairs(left) do
        local other = right[node]
        if not other or entry.caption ~= other.caption or entry.incompleteOutput ~= other.incompleteOutput
            or not Graph.SameCraftOutputRows(entry.outputs, other.outputs) then return false end
    end
    for node in pairs(right) do if not left[node] then return false end end
    return true
end

function Graph.IsBaselineForecast(recipe, minimum, maximum, unbounded)
    return recipe and minimum and (not maximum or maximum == minimum) and not unbounded and not recipe.outputProfile
        and not recipe.outputRangeUnknown and not recipe.skillScaled
end

local function currentQueueActor(job)
    local active = FC.state
    return job and active and job.characterKey == active.characterKey and job.build
        and tostring(job.build) == tostring(active.build)
end

local function supportsCurrentQueueYield()
    local target, interface = FC.target, FC.expectedInterface
    return target == "forever" or target == "era" or target == "anniversary"
        or target == "classic" and (interface == 30403 or interface == 30405)
end

local function copyTaskView(task)
    local view = {}
    for field, value in pairs(task) do view[field] = value end
    return view
end

local function intermediateSubmissionView(job, task)
    if task.status ~= "in_flight" or not positiveUnits(task.executions) or not FC.Queue then return task end
    local visible = FC.Queue.VisibleCompletedExecutions(task)
    local remaining = task.executions - visible
    if remaining < 1 then return task end
    local rows, submitted = Graph.QueueTaskOutputRows(job, task, task, remaining)
    if not submitted then return task end
    -- A material card covers the original planned casts. Visible results retire the submission bound.
    if visible > 0 then
        local accepted = Graph.QueueTaskOutputRows(nil, task, task, visible)
        rows[#rows + 1] = accepted[1]
    end
    local view = copyTaskView(task)
    view.craftOutputRows = rows
    return view
end

function Graph.ObservedQueueRoot(job)
    local read = job and FC.Queue and FC.Queue.GetRootObservedOutput
    if not read then return end
    local quantity, casts = read(job)
    if quantity then return {quantity = quantity, casts = casts} end
end

function Graph.QueueCraftTasks(job, refreshRoot)
    local catalog = FC.Catalog
    local getRecipe = catalog and (catalog.GetRecipeForQueue or catalog.Get)
    if not (currentQueueActor(job) and getRecipe) then return end
    local scoped = supportsCurrentQueueYield()
    refreshRoot = refreshRoot and scoped

    local tasks = Graph.CraftTasks(job)
    if not tasks then return end
    for _, task in ipairs(job.tasks) do
        local root = task.recipeId == job.rootRecipeId and task.outputItemID == job.rootItemID
        if task.taskId and task.recipeId and task.outputItemID and task.kind ~= "essence-conversion"
            and (not task.actorKey or task.actorKey == job.characterKey) then
            local submitted = scoped and not root and (task.status == "in_flight" or task.status == "uncertain")
            if submitted then tasks[task.taskId] = intermediateSubmissionView(job, task) end
            local recipe = not submitted and (not root or refreshRoot and task.status == "pending") and getRecipe(task.recipeId)
            local profile = recipe and recipe.outputProfile
            local selected = root and recipe and (recipe.recipeLevel or recipe.qualityID or recipe.outputVariantKey
                or profile and profile.observedOperation or task.outputProfile and task.outputProfile.observedOperation)
            if recipe and not selected and recipe.id == task.recipeId and recipe.outputItemID == task.outputItemID
                and recipe.characterKey == job.characterKey and recipe.learned == true and recipe.outputKind == "item"
                and (not root or not recipe.build or tostring(recipe.build) == tostring(job.build))
                and task.qualityID == recipe.qualityID and task.outputVariantKey == recipe.outputVariantKey then
                local minimum, maximum, unbounded, maximumBeforeBonus = Graph.YieldForecast(recipe)
                local taskMin, taskMax, taskUnbounded, taskBefore = Graph.YieldForecast(task)
                local baseline = Graph.IsBaselineForecast(recipe, minimum, maximum, unbounded)
                if minimum and minimum == taskMin
                    and not (baseline and (taskUnbounded or taskBefore or taskMax and taskMax > minimum)) then
                    tasks[task.taskId] = {taskId = task.taskId, kind = task.kind,
                        recipeId = task.recipeId, outputItemID = task.outputItemID,
                        outputKind = task.outputKind, executions = task.executions, yield = minimum, yieldMax = maximum,
                        yieldMaxBeforeBonus = maximumBeforeBonus, outputMastery = root and profile or nil,
                        unboundedBonus = unbounded, skillScaled = task.skillScaled or recipe.skillScaled
                            or profile and profile.skillOutput ~= nil}
                end
            end
            if scoped and FC.Queue and FC.Queue.GetTaskObservedOutput then
                local quantity, casts = FC.Queue.GetTaskObservedOutput(job, task)
                if quantity then
                    local view = tasks[task.taskId]
                    if view == task then view = copyTaskView(task); tasks[task.taskId] = view end
                    view.confirmedCraftQuantity, view.confirmedCraftCasts = quantity, casts
                end
            end
        end
    end
    return tasks
end

function Graph.QueueTaskOutputRows(job, task, view, casts)
    local minimum, maximum, unbounded, before = Graph.YieldForecast(view)
    local skillScaled = view.skillScaled == true
    if view.outputProfile then skillScaled = view.outputProfile.skillOutput ~= nil end
    local planned = {casts = casts, minimum = minimum, maximum = maximum, unboundedBonus = unbounded,
        maximumBeforeBonus = before, skillScaled = skillScaled, outputMastery = view.outputMastery}
    local evidence = task.status == "in_flight" and task.evidence
    if not (evidence and supportsCurrentQueueYield() and currentQueueActor(job)
        and (not task.actorKey or task.actorKey == job.characterKey) and not evidence.deliveryLeadJobID
        and positiveUnits(minimum) and not skillScaled and positiveUnits(task.executions)
        and task.professionId and evidence.recipeId == task.recipeId and evidence.professionId == task.professionId
        and evidence.outputVariantKey == task.outputVariantKey and evidence.qualityID == task.qualityID
        and evidence.craftingQuality == task.craftingQuality
        and FC.state.clientBuild and tostring(evidence.clientBuild) == tostring(FC.state.clientBuild)
        and (evidence.sessionGeneration == 0 or positiveUnits(evidence.sessionGeneration))
        and positiveUnits(evidence.batch) and positiveUnits(evidence.maxYield) and evidence.maxYield >= minimum) then
        return {planned}
    end

    local completed = task.completedExecutions or 0
    local progress = task.executions - casts - completed
    if progress < 0 or progress > evidence.batch or evidence.batch > task.executions - completed then
        return {planned}
    end
    local capped = evidence.uncappedYield ~= true
    local submittedMax = capped and evidence.maxYield or nil
    local submittedUnbounded = not capped and unbounded == true or nil
    if submittedMax == maximum and (submittedUnbounded == true) == (unbounded == true) then return {planned} end

    -- Visible results already count toward progress. Apply the submission cap only to this batch's remaining casts.
    local submittedCasts = evidence.batch - progress
    if submittedCasts == 0 then return {planned}, true end
    local submitted = {casts = submittedCasts, minimum = minimum, maximum = submittedMax,
        unboundedBonus = submittedUnbounded, maximumBeforeBonus = not capped and before or nil,
        outputMastery = view.outputMastery}
    planned.casts = casts - submittedCasts
    if planned.casts == 0 then return {submitted}, true end
    return {planned, submitted}, true
end

function Graph.CraftAmount(minimum, maximum, skillScaled, unboundedBonus, showRange)
    if not positiveUnits(minimum) then return end
    if skillScaled then return L.graphEstimatedPerCast:format(minimum) end
    local range = showRange and Graph.PossibleAmount(minimum, maximum, unboundedBonus)
    return range and L.graphRangePerCast:format(range) or L.graphOutputPerCast:format(minimum)
end

function Graph.OutputDisplay(minimum, maximum, unbounded, skillScaled, casts, total)
    local range = Graph.BatchOutputRange(minimum, maximum, unbounded, casts, total)
    local perCast = ((range and casts > 1) or skillScaled and positiveUnits(casts))
        and Graph.CraftAmount(minimum, maximum, skillScaled, unbounded, true) or nil
    return range, perCast
end

function Graph.CraftOutputs(node, tasks, showRanges, supplyOutputs, incompleteSupply)
    if not node.itemID or node.outputKind == "enchant" or node.essenceAction then return end
    local incomplete = node.incompleteCraftOutput or incompleteSupply
    local confirmed = node.confirmedCraftOutput
    if type(confirmed) ~= "table" or not positiveUnits(confirmed.quantity) or not positiveUnits(confirmed.casts) then
        confirmed = nil
    end
    if not node.craftOutputs and not (node.crafts and #node.crafts > 0) and not (tasks and node.taskId)
        and (not supplyOutputs or #supplyOutputs == 0) then return nil, incomplete, confirmed end

    local outputs, confirmedTasks = {}, {}
    local confirmedQuantity, confirmedCasts = 0, 0
    local missingTask
    local function add(casts, minimum, maximum, skillScaled, unboundedBonus, maximumBeforeBonus)
        if casts == 0 then return end
        if not (positiveUnits(casts) and positiveUnits(minimum)) then incomplete = true; return end
        skillScaled = skillScaled == true
        unboundedBonus = showRanges == true and not skillScaled and unboundedBonus == true
        if not showRanges or skillScaled or unboundedBonus or not positiveUnits(maximum) or maximum < minimum then
            maximum = nil
        end
        if not showRanges or skillScaled or maximum or not positiveUnits(maximumBeforeBonus) or maximumBeforeBonus <= minimum then
            maximumBeforeBonus = nil
        end
        for _, output in ipairs(outputs) do
            if output.minimum == minimum and output.maximum == maximum and output.skillScaled == skillScaled
                and output.unboundedBonus == unboundedBonus and output.maximumBeforeBonus == maximumBeforeBonus then
                output.casts = output.casts + casts
                return
            end
        end
        outputs[#outputs + 1] = {casts = casts, minimum = minimum, maximum = maximum, skillScaled = skillScaled,
            unboundedBonus = unboundedBonus, maximumBeforeBonus = maximumBeforeBonus}
    end
    local function addOutput(output, skillScaled)
        add(output.casts, output.minimum, output.maximum, output.skillScaled or skillScaled,
            output.unboundedBonus, output.maximumBeforeBonus)
    end
    local function addTask(task, recipeId, skillScaled)
        if task and task.recipeId == recipeId and task.outputItemID == node.itemID
            and (not task.outputKind or task.outputKind == "item") and task.kind ~= "essence-conversion" then
            if task.taskId and not confirmedTasks[task.taskId] and positiveUnits(task.confirmedCraftQuantity)
                and positiveUnits(task.confirmedCraftCasts) then
                confirmedTasks[task.taskId] = true
                confirmedQuantity = confirmedQuantity + task.confirmedCraftQuantity
                confirmedCasts = confirmedCasts + task.confirmedCraftCasts
            end
            if task.craftOutputRows then
                for _, output in ipairs(task.craftOutputRows) do addOutput(output, skillScaled) end
            else
                local minimum, maximum, unbounded, maximumBeforeBonus = Graph.YieldForecast(task)
                add(task.executions, minimum, maximum, task.skillScaled or skillScaled, unbounded, maximumBeforeBonus)
            end
        else
            missingTask = true
        end
    end
    if node.craftOutputs then
        for _, output in ipairs(node.craftOutputs) do addOutput(output) end
    elseif node.crafts and #node.crafts > 0 then
        for _, craft in ipairs(node.crafts) do
            if not craft.essenceAction then
                if tasks then
                    addTask(tasks[craft.taskId], craft.recipeId, craft.skillScaled)
                else
                    add(craft.executions, craft.yield, craft.yieldMax, craft.skillScaled, craft.unboundedBonus,
                        craft.yieldMaxBeforeBonus)
                end
            end
        end
        incomplete = incomplete or missingTask
    elseif tasks and node.taskId then
        addTask(tasks[node.taskId], node.recipeId)
    end
    for _, output in ipairs(supplyOutputs or {}) do addOutput(output) end
    if confirmedCasts > 0 then
        local plannedCasts = 0
        for _, output in ipairs(outputs) do plannedCasts = plannedCasts + output.casts end
        confirmed = {quantity = confirmedQuantity, casts = confirmedCasts,
            complete = not incomplete and not missingTask and confirmedCasts == plannedCasts}
    end
    return #outputs > 0 and outputs or nil, incomplete, confirmed
end

function Graph.CraftOutputTotals(outputs)
    if not outputs or #outputs == 0 then return end
    local casts, minimum, maximum, maximumBeforeBonus = 0, 0, 0, 0
    local capUnknown, varies
    for _, output in ipairs(outputs) do
        if output.skillScaled or not (positiveUnits(output.casts) and positiveUnits(output.minimum)) then return end
        casts = casts + output.casts
        minimum = minimum + output.minimum * output.casts
        local limit = output.maximum
        if positiveUnits(limit) and limit >= output.minimum then
            maximum = maximum + limit * output.casts
            varies = varies or limit > output.minimum
        else
            capUnknown = true
            varies = varies or output.unboundedBonus
            limit = output.maximumBeforeBonus
        end
        if maximumBeforeBonus then
            if positiveUnits(limit) and limit >= output.minimum then
                maximumBeforeBonus = maximumBeforeBonus + limit * output.casts
            else
                maximumBeforeBonus = nil
            end
        end
    end
    return {casts = casts, minimum = minimum, maximum = not capUnknown and maximum or nil,
        unboundedBonus = capUnknown and varies == true or nil,
        maximumBeforeBonus = capUnknown and maximumBeforeBonus and maximumBeforeBonus > minimum and maximumBeforeBonus or nil}
end

function Graph.ValidateCraftOutputTotals(totals, casts)
    if type(totals) ~= "table" or not positiveUnits(casts) or totals.casts ~= casts
        or not positiveUnits(totals.minimum) or totals.minimum < casts then return end
    local maximum, unbounded = totals.maximum, totals.unboundedBonus
    if maximum ~= nil and (not positiveUnits(maximum) or maximum < totals.minimum or unbounded) then return end
    local before = totals.maximumBeforeBonus
    if maximum or not positiveUnits(before) or before <= totals.minimum then before = nil end
    return {casts = casts, minimum = totals.minimum, maximum = maximum, unboundedBonus = unbounded == true or nil,
        maximumBeforeBonus = before}
end

function Graph.CombineCraftOutputTotals(first, second)
    if not first then return second end
    local combined = {casts = first.casts + second.casts, minimum = first.minimum + second.minimum}
    if first.maximum and second.maximum then
        combined.maximum = first.maximum + second.maximum
    elseif first.unboundedBonus or second.unboundedBonus
        or first.maximum and first.maximum > first.minimum or second.maximum and second.maximum > second.minimum then
        combined.unboundedBonus = true
    end
    if not combined.maximum then
        local firstBefore, secondBefore = first.maximum or first.maximumBeforeBonus, second.maximum or second.maximumBeforeBonus
        if firstBefore and secondBefore then combined.maximumBeforeBonus = firstBefore + secondBefore end
    end
    return combined
end

local function producedAmount(outputs)
    local totals = Graph.CraftOutputTotals(outputs)
    if totals then return Graph.PossibleAmount(totals.minimum, totals.maximum, totals.unboundedBonus) end
end

function Graph.CraftOutputText(node, outputs, includeRequired, incomplete, confirmed)
    if not outputs and not incomplete and not confirmed then return end
    local lines = {}
    if includeRequired and positiveUnits(node.required) then
        lines[#lines + 1] = L.graphRequired:format(node.required)
    end
    if confirmed then
        lines[#lines + 1] = (confirmed.casts == 1 and L.graphConfirmedOneCast or L.graphConfirmedCasts)
            :format(confirmed.quantity, confirmed.casts)
    end
    for _, output in ipairs(outputs or {}) do
        local casts = output.casts == 1 and L.graphOnePlannedCast or L.graphPlannedCasts:format(output.casts)
        local yieldLabel = output.skillScaled and L.queueEstimatedPerCraft or L.craftOutputGuaranteed
        lines[#lines + 1] = casts .. " • " .. yieldLabel:format(output.minimum)
        local range = perCraftRange(output.minimum, output.maximum)
        if range then
            lines[#lines + 1] = L.recipeOutputRange:format(range)
        elseif output.unboundedBonus then
            lines[#lines + 1] = L.craftOutputBonusPossible
        end
        local before = beforeBonusText(output.minimum, output.maximumBeforeBonus)
        if before then lines[#lines + 1] = before end
    end
    if incomplete then lines[#lines + 1] = L.graphCraftOutputIncomplete end
    return table.concat(lines, "\n")
end

local function hideCardTooltip(view, card)
    if view.tooltipCard ~= card then return end
    view.tooltipCard = nil
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(card) then GameTooltip:Hide() end
end

local function makeCard(view)
    local button = CreateFrame(view.passive and "Frame" or "Button", nil, view.frame)
    local edge = button:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    button.edge = edge
    local fill = button:CreateTexture(nil, "BORDER")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMRIGHT", -1, 1)
    button.fill = fill
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.count = label(button, "NumberFontNormalSmall")
    button.count:SetJustifyH("RIGHT")
    button.count:SetPoint("BOTTOMRIGHT", button.icon, "BOTTOMRIGHT", -1, 0)
    button.name = label(button, "GameFontNormal")
    button.source = label(button, "GameFontHighlightSmall")
    button.source:SetJustifyH("RIGHT")
    button.source:SetTextColor(0.77, 0.73, 0.67)
    button.cost = label(button, "GameFontHighlight")
    if view.passive then return button end

    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:EnableMouseWheel(true)
    local focus = button:CreateTexture(nil, "HIGHLIGHT")
    focus:SetAllPoints()
    color(focus, 0.75, 0.53, 0.18, 0.15)
    button:SetScript("OnClick", function(self, mouse)
        local entry = self.entry
        if not entry then return end
        if mouse == "RightButton" then
            local stockpile = FC.Stockpile
            local node = entry.node
            if entry.parent and IsControlKeyDown and IsControlKeyDown() and stockpile
                and stockpile.GetMaterialPolicy and stockpile.Open and stockpile.GetMaterialPolicy(node) then
                stockpile.Open({itemID = node.itemID, link = node.itemLink})
            elseif entry.foldable then view:Toggle(entry.path) end
        elseif view.onSelect then
            view.onSelect(entry.node, entry.path)
        end
    end)
    button:SetScript("OnMouseWheel", function(_, delta) view:Scroll(delta) end)
    button:SetScript("OnEnter", function(self) view:ShowTooltip(self) end)
    button:SetScript("OnLeave", function(self) hideCardTooltip(view, self) end)
    button:SetScript("OnHide", function(self) hideCardTooltip(view, self) end)
    return button
end

local function styleCard(card, output)
    if card.outputStyle == output then return end
    card.outputStyle = output
    card.costNode = nil
    local iconSize = output and 30 or 21
    card.icon:ClearAllPoints()
    card.icon:SetSize(iconSize, iconSize)
    card.icon:SetPoint("LEFT", 6, 0)
    if output then color(card.fill, 0.175, 0.129, 0.079, 1)
    else color(card.fill, 0.09, 0.07, 0.055, 1) end
end

local function textWidth(text)
    local measure = text.GetUnboundedStringWidth or text.GetStringWidth
    return measure and readMeasurement(measure(text))
end

local function informationCount(reader, itemID)
    if type(reader) ~= "function" then return 0 end
    local amount, cached = reader(itemID)
    if issecretvalue and issecretvalue(amount) then return 0 end
    return positiveUnits(amount) and amount or 0, cached == true
end

local function mergeStockActor(assigned, tasks, taskId)
    local task = taskId and tasks and tasks[taskId]
    local key = task and task.actorKey
    if key then
        if assigned == nil then return key end
        if assigned ~= key then return false end
    end
    return assigned
end

function Graph.StockActors(root, tasks, actor)
    local actors = {}
    local function collect(node, inherited)
        local assigned, taskId = node.stockActorKey, node.taskId
        if taskId then assigned = mergeStockActor(assigned, tasks, taskId) end
        local crafts = node.crafts
        if crafts then
            for _, craft in ipairs(crafts) do assigned = mergeStockActor(assigned, tasks, craft.taskId) end
        end
        if assigned == nil then assigned = inherited end
        actors[node] = assigned
        local children = node.children
        if children then
            for _, child in ipairs(children) do collect(child, assigned) end
        end
    end
    if root then collect(root, actor) end
    return actors
end

local function materialStock(view, node)
    local cache, inventory, labels = view.stockCache, FC.InventoryAdapter, L.locations
    local itemID = node and node.itemID
    if not cache or not inventory or not labels or not itemID or node.outputKind == "enchant" then return end
    local actor = view.stockActors[node]
    if actor == false then return end
    local localActor = FC.state and FC.state.characterKey
    if actor and actor ~= localActor and view.activeStockActor == nil then
        local network = FC.NetworkInventory
        local active = network and network.GetCurrentActor and network.GetCurrentActor()
        view.activeStockActor = active and active.key or false
    end
    local current = not actor or actor == localActor or actor == view.activeStockActor
    local actorKey = current or actor
    local byItem = cache[actorKey]
    if not byItem then byItem = {}; cache[actorKey] = byItem end
    local stock = byItem[itemID]
    if not stock then
        local bags, bank, mail, mailCached = 0, 0, 0, false
        if current then
            bags = informationCount(inventory.Count, itemID)
            bank = informationCount(inventory.InformationalBankCount, itemID)
            mail, mailCached = informationCount(inventory.InformationalMailCount, itemID)
        elseif inventory.InformationalRecordedStock then
            if view.stockSnapshot == nil then
                local network = FC.NetworkInventory
                view.stockSnapshot = network and network.Snapshot and network.Snapshot() or false
            end
            bags, bank, mail = inventory.InformationalRecordedStock(itemID, actor, view.stockSnapshot)
            mailCached = true
        end
        local mailLabel = mailCached and L.graphStockMailCached or labels.mail
        local lines = {}
        if bags > 0 then lines[#lines + 1] = L.stockLocationCount:format(labels.bags, bags) end
        if bank > 0 then lines[#lines + 1] = L.stockLocationCount:format(labels.bank, bank) end
        if mail > 0 then lines[#lines + 1] = L.stockLocationCount:format(mailLabel, mail) end
        stock = {bags = bags, bank = bank, mail = mail, mailLabel = mailLabel, current = current,
            tooltip = #lines > 0 and table.concat(lines, "\n") or nil}
        byItem[itemID] = stock
    end
    return stock
end

local function draftLocation(view, node)
    if not view.stockDraft then return end
    local mixedBags = node.source == "Mixed" and positiveUnits(node.ownedUsed)
        and not positiveUnits(node.craftCount) and not positiveUnits(node.surplusUsed)
    if node.source ~= "Buy" and not mixedBags then return end
    local required = positiveUnits(node.buy) and node.buy or node.required
    if not positiveUnits(required) then return end
    local stock = materialStock(view, node)
    if not stock then return end
    local location
    if stock.mail >= required then location = stock.mailLabel
    elseif stock.bank >= required then location = L.locations.bank
    elseif stock.mail > 0 and stock.bank > 0 and stock.mail + stock.bank >= required then
        location = stock.mailLabel .. " + " .. L.locations.bank
    end
    return location and mixedBags and L.locations.bags .. " + " .. location or location
end

local function cardSource(view, node)
    local caption = view:NetworkCaption(node) or node.sourceLabel
    if not caption then
        local location = draftLocation(view, node)
        if location then return location end
        caption = (node.outputKind == "enchant" and Graph.SourceLabel(node)) or L[node.source] or ""
    end
    local stock = materialStock(view, node)
    local route = view.networkPresentation and view.networkPresentation[node]
    local plannedMail = route and route.locations and route.locations.mail or node.stockMailRouted
    if stock and stock.current and plannedMail and stock.mail == 0 and stock.bags > 0 and L.graphStockMailCaption then
        return L.graphStockMailCaption:format(caption, L.locations.bags, stock.bags)
    end
    if stock and stock.mail > 0 and not plannedMail and L.graphStockMailCaption then
        return caption ~= "" and L.graphStockMailCaption:format(caption, stock.mailLabel, stock.mail)
            or L.stockLocationCount:format(stock.mailLabel, stock.mail)
    end
    return caption
end

local function classicCardSizing(view)
    local target = FC.target
    if not view.root or not view.responsive or view.passive
        or (target ~= "era" and target ~= "anniversary" and target ~= "classic") then return end
    if not view.nameMeasure then
        view.nameMeasure = label(view.frame, "GameFontNormal")
        view.sourceMeasure = label(view.frame, "GameFontHighlightSmall")
        view.nameMeasure:Hide()
        view.sourceMeasure:Hide()
    end
    return function(entry)
        local node = entry.node
        local source = cardSource(view, node)
        if source == "" then return end
        local name
        if node.outputKind == "enchant" then name = node.name
        else name = view.itemInfo(node.itemID) end
        if not name or name == "" then return end
        view.nameMeasure:SetText(name)
        view.sourceMeasure:SetText(source)
        local nameWidth, sourceWidth = textWidth(view.nameMeasure), textWidth(view.sourceMeasure)
        local left = entry.parent and 33 or 42
        if nameWidth and sourceWidth and sourceWidth > 0
            and nameWidth + sourceWidth + 8 > entry.width - left - CARD_RIGHT_INSET then
            entry.separateSource = true
            entry.height = entry.height + SOURCE_LINE_HEIGHT
        end
    end
end

local function cardSizing(view)
    local sizeClassicCard = classicCardSizing(view)
    return function(entry)
        if sizeClassicCard then sizeClassicCard(entry) end
        local description = Graph.EnchantDescription(entry.node)
        if not description then return end
        if not view.descriptionMeasure then
            view.descriptionMeasure = label(view.frame, "GameFontHighlightSmall")
            view.descriptionMeasure:SetWordWrap(true)
            view.descriptionMeasure:Hide()
        end
        local width = entry.width - DESCRIPTION_INSET * 2
        local measure = view.descriptionMeasure
        measure:SetWidth(width)
        measure:SetText(description)
        local height = measure.GetStringHeight and readMeasurement(measure:GetStringHeight())
        if not height or height <= 0 then
            local lines, characters = 0, math.max(1, math.floor(width / 6))
            for line in (description .. "\n"):gmatch("(.-)\n") do
                lines = lines + math.max(1, math.ceil(#line / characters))
            end
            height = lines * 12
        end
        entry.description, entry.descriptionHeight = description, math.ceil(height) + DESCRIPTION_PADDING
        entry.height = entry.height + entry.descriptionHeight
    end
end

local function paintDescription(card, entry)
    local text = card.description
    local extra = entry.descriptionHeight or 0
    local base = entry.height - extra
    if entry.description then
        if not text then
            text = label(card, "GameFontHighlightSmall")
            text:SetWordWrap(true)
            card.description = text
        end
        text:ClearAllPoints()
        text:SetPoint("TOPLEFT", DESCRIPTION_INSET, -base)
        text:SetPoint("TOPRIGHT", -DESCRIPTION_INSET, -base)
        text:SetText(entry.description)
    end
    if text then text:SetShown(entry.description ~= nil) end
    card.icon:ClearAllPoints()
    if extra > 0 then
        local iconSize = card.outputStyle and 30 or 21
        card.icon:SetPoint("TOPLEFT", 6, -(base - iconSize) / 2)
    else card.icon:SetPoint("LEFT", 6, 0) end
end

local function placeCount(card, count, produced)
    card.count:SetText(count)
    local width = produced and textWidth(card.count)
    local iconSize = card.outputStyle and 30 or 21
    local alignLeft = width and width > iconSize + 4 or false
    if alignLeft ~= (card.countLeftAligned == true) then
        local anchor = alignLeft and "BOTTOMLEFT" or "BOTTOMRIGHT"
        card.count:ClearAllPoints()
        card.count:SetPoint(anchor, card.icon, anchor, -1, 0)
        card.countLeftAligned = alignLeft
    end
    card.countOverhang = alignLeft and width or nil
end

local function setPriceCaption(text, caption, fallback, width)
    if text:GetText() ~= caption then text:SetText(caption) end
    if fallback and fallback ~= caption and (textWidth(text) or 0) > width then text:SetText(fallback) end
end

local function placeCaption(card, width, text, node, prices, timer)
    local left, right = card.outputStyle and 42 or 33, CARD_RIGHT_INSET
    local outputPrices = card.outputStyle and prices
    local auctionPrice = outputPrices and outputPrices.auction
    local target = card.outputStyle and node.outputKind == "enchant" and node.targetLabel
    local showCost = not card.outputStyle or not not (outputPrices or target)
    local separateSource = card.entry.separateSource
    local extra = card.entry.descriptionHeight or 0
    local top = showCost or separateSource
    local leftPoint = (top or extra > 0) and "TOPLEFT" or "LEFT"
    local rightPoint = (top or extra > 0) and "TOPRIGHT" or "RIGHT"
    local y = top and -3 or extra > 0 and -(card.entry.height - extra - 14) / 2 or 0
    local available = width - left - right
    local bottomLeft = card.countOverhang and math.max(left, card.countOverhang + 12) or left
    local bottomAvailable = width - bottomLeft - right
    local costRight, costWidth = right, bottomAvailable
    local craftAmount = card.entry.craftAmount
    local needAtTop
    if craftAmount then
        if not card.craftOutput then
            card.craftOutput = label(card, "GameFontHighlightSmall")
            card.craftOutput:SetJustifyH("RIGHT")
        end
        card.craftOutput:ClearAllPoints()
        card.craftOutput:SetPoint("BOTTOMRIGHT", -right, 4 + extra)
        card.craftOutput:SetText(craftAmount)
        local craftWidth = textWidth(card.craftOutput) or #craftAmount * 6
        if craftWidth + 8 < bottomAvailable then
            costRight, costWidth = right + craftWidth + 8, bottomAvailable - craftWidth - 8
        else
            if card.entry.parent and card.entry.producedCount and not timer then
                text, needAtTop = craftAmount, true
            end
            craftAmount = nil
        end
    end
    if card.craftOutput then card.craftOutput:SetShown(craftAmount ~= nil) end
    card.cost:SetShown(showCost)
    if card.outputStyle then
        if target then
            if card.cost:GetText() ~= target then card.cost:SetText(target) end
        elseif outputPrices then
            local priceWidth = auctionPrice and available or costWidth
            setPriceCaption(card.cost, outputPrices.cost, outputPrices.compactCost, priceWidth)
            if auctionPrice then
                card.auction = card.auction or label(card, "GameFontHighlight")
                setPriceCaption(card.auction, auctionPrice, outputPrices.compactAuction, costWidth)
                card.auction:ClearAllPoints()
                card.auction:SetPoint("BOTTOMLEFT", bottomLeft, 4 + extra)
                card.auction:SetPoint("BOTTOMRIGHT", -costRight, 4 + extra)
            end
        end
    else
        if card.costNode ~= node or card.costWidth ~= costWidth or card.materialCount ~= node.materialCount then
            card.costNode, card.costWidth, card.materialCount = node, costWidth, node.materialCount
            local unit, average = node.displayUnitPrice, node.displayAverage
            if not unit then unit, average = FC.Pricing.MaterialUnitPrice(node) end
            local value = node.fullValue
            local total = value ~= nil and FC.Pricing.FormatCopper(value) or L.unknown
            if unit then
                local perItem = FC.Pricing.FormatCopper(unit)
                local unitText = (average and L.materialUnitAverage or L.materialUnit):format(perItem)
                card.cost:SetText(total ~= perItem and L.materialCostPair:format(total, unitText) or unitText)
                if (textWidth(card.cost) or 0) > costWidth then card.cost:SetText(unitText) end
            else
                card.cost:SetText(total)
            end
            if node.materialCount then
                local price = card.cost:GetText()
                local caption = value ~= nil and L.materialCostPair:format(node.materialCount, price) or node.materialCount
                card.cost:SetText(caption)
                if (textWidth(card.cost) or 0) > costWidth then card.cost:SetText(node.materialCount) end
            end
        end
    end
    if card.auction then card.auction:SetShown(not not auctionPrice) end
    if showCost then
        local bottom = (auctionPrice and 20 or 3) + extra
        card.cost:ClearAllPoints()
        card.cost:SetPoint("BOTTOMLEFT", auctionPrice and left or bottomLeft, bottom)
        card.cost:SetPoint("BOTTOMRIGHT", auctionPrice and -right or -costRight, bottom)
    end
    card.source:SetText(text)
    local sourceWidth = textWidth(card.source) or #text * 6
    local nameWidth = textWidth(card.name)
    local minimumName = nameWidth and math.min(nameWidth, available * 0.66) or available * 0.66
    local showSource = sourceWidth > 0 and (separateSource or timer or needAtTop or minimumName + sourceWidth + 8 <= available)
    card.source:SetShown(showSource)
    if showSource then
        card.source:ClearAllPoints()
        card.source:SetPoint(rightPoint, -right, separateSource and SOURCE_LINE_TOP or y)
        if not separateSource then right = right + sourceWidth + 8 end
    end
    card.name:ClearAllPoints()
    card.name:SetPoint(leftPoint, left, y)
    card.name:SetPoint(rightPoint, -right, y)
end

function Graph.ClampPan(viewWidth, viewHeight, graphWidth, graphHeight, scale, x, y)
    local minX = math.min(0, viewWidth - graphWidth * scale)
    local minY = math.min(0, viewHeight - graphHeight * scale)
    return math.max(minX, math.min(0, x or 0)), math.max(minY, math.min(0, y or 0))
end

function Graph:SavePosition()
    self.position.x, self.position.y = self.x, self.y
    self.position.zoom = self.zoom
end

function Graph:Scroll(delta)
    if IsControlKeyDown and IsControlKeyDown() then
        self:Zoom(delta * 0.12)
    elseif IsShiftKeyDown and IsShiftKeyDown() then
        self:Pan(delta * 38, 0)
    else
        self:Pan(0, delta * 38)
    end
end

local function move(view, dx, dy)
    if dx == 0 and dy == 0 then return false end
    local width, height = viewportSize(view)
    if not width or width < 1 or not height or height < 1 then return false end
    local x, y = Graph.ClampPan(width, height, view.width, view.height, view.zoom, view.x + dx, view.y + dy)
    if x == view.x and y == view.y then return false end
    view.x, view.y = x, y
    view:Paint()
    return true
end

function Graph:Pan(dx, dy)
    if move(self, dx, dy) then self:SavePosition() end
end

function Graph:Reveal(path)
    if not path or not self.frame:IsVisible() then return end
    local width, height = viewportSize(self)
    if not width or not height then return end
    local zoom = self.zoom
    local origin = self.x + (self.compactWidth and 0 or math.max(0, (width - self.width * zoom) / 2))
    for _, entry in ipairs(self.layout) do
        if entry.path == path then
            local x, y = origin + entry.x * zoom, self.y + entry.y * zoom
            local dx = x < 0 and -x or math.min(0, width - x - entry.width * zoom)
            local dy = y < 0 and -y or math.min(0, height - y - entry.height * zoom)
            self:Pan(dx, dy)
            return
        end
    end
end

function Graph:Zoom(delta)
    local zoom = math.max(0.82, math.min(1.35, self.zoom + delta))
    if zoom == self.zoom then return end
    local ratio = zoom / self.zoom
    self.x, self.y = self.x * ratio, self.y * ratio
    self.zoom = zoom
    self:NotifyExtentChanged()
    self:Paint()
    self:SavePosition()
end

function Graph:Fit(reset)
    local width, height = viewportSize(self)
    if not width or not height then return end
    local zoom = (reset or self.responsive) and 1 or math.max(0.82, math.min(1, width / self.width, height / self.height))
    local resized = self.zoom ~= zoom
    self.zoom = zoom
    self.x, self.y = 0, 0
    local root = self.layout[1]
    if root and self.width * self.zoom > width then
        self.x = self.compactWidth and 0 or width / 2 - (root.x + root.width / 2) * self.zoom
    end
    if resized then self:NotifyExtentChanged() end
    self:Paint()
    self:SavePosition()
end

function Graph:Toggle(path)
    if not self.collapsed or path == Graph.RootPath(self.root) then return end
    self.collapsed[path] = not self.collapsed[path] or nil
    self:Relayout()
    self:Paint()
end

function Graph:NotifyExtentChanged()
    if not self.onExtentChanged or self.notifyingExtent then return end
    self.notifyingExtent = true
    self.onExtentChanged()
    self.notifyingExtent = nil
end

function Graph:Relayout(zoomChanged)
    local previousHeight = self.height
    local width = viewportSize(self) or self.viewportWidth or WIDTH + 28
    self.viewportWidth = width
    self.compactWidth = self.compact and Graph.CompactWidth(width) or nil
    self.layout, self.width, self.height = Graph.Layout(self.root, self.collapsed or {}, self.compactWidth,
        self.outputPrices and self.outputPrices.auction ~= nil, self.responsive and width or nil, cardSizing(self))
    if zoomChanged or self.height ~= previousHeight then self:NotifyExtentChanged() end
end

function Graph:Render(root, position, collapsed, selected, nextTask, job, outputAmount, outputPrices, supply, options)
    local newView = self.position ~= position
    self.root, self.position, self.collapsed = root, position, collapsed
    self.job = job
    self.craftTasks = options and options.craftTasks or Graph.CraftTasks(job)
    self.nextTask = nextTask
    self.outputAmount = outputAmount
    self.outputPrices = root and root.outputKind ~= "enchant" and outputPrices or nil
    self.showOutputRanges = options and (options.showOutputRanges == true
        or self.passive and options.tooltipRanges == true)
    self.rootCastAmount = self.showOutputRanges and options.rootCastAmount or nil
    self.rootOutputCount = self.showOutputRanges and options.rootOutputCount or nil
    self.rootObservedOutput = Graph.ObservedQueueRoot(job)
    local inventory = FC.InventoryAdapter
    local selectedActor = options and options.stockActorKey or root and root.stockActorKey
    local actor = selectedActor or (job and job.characterKey) or (FC.state and FC.state.characterKey)
    local revision = inventory and inventory.GetRevision and inventory.GetRevision()
    self.stockDraft = root and not job and not self.passive
    self.stockActors = Graph.StockActors(root, job and Graph.CraftTasks(job) or self.craftTasks, actor)
    if root and (not self.passive or job or selectedActor) and inventory then
        if self.stockRevision ~= revision or self.stockAdapter ~= inventory or not self.stockCache then
            self.stockCache, self.stockSnapshot, self.activeStockActor = {}, nil, nil
        end
    else
        self.stockCache, self.stockSnapshot, self.activeStockActor = nil, nil, nil
    end
    self.stockRevision, self.stockAdapter = revision, inventory
    self.networkPresentation = Graph.NetworkPresentation(root, supply or job and job.networkSupply)
    local previousZoom = self.zoom
    if newView then
        -- Earlier automatic fit saved a reduced zoom with the view at its origin.
        if self.responsive and not position.responsive then
            position.responsive = true
            if position.zoom and position.zoom < 1 and (position.x or 0) == 0 and (position.y or 0) == 0 then
                position.zoom = 1
            end
        end
        self.x, self.y, self.zoom = position.x or 0, position.y or 0, position.zoom or 1
    end
    self:Relayout(previousZoom ~= self.zoom)
    local selection = selected and self.layout[1]
    if selection and selection.path ~= selected then
        for index = 2, #self.layout do
            local entry = self.layout[index]
            if entry.path == selected then selection = entry; break end
        end
    end
    self.selected = selection and selection.path
    if self.batchTicker then self:UpdateBatch(FC.CraftBatch.GetProgress(true), true) end
    if root and not position.zoom then self:Fit() else self:Paint() end
    return selection
end

function Graph:RefreshMaterialStock(skipCurrentRevision)
    if not self.stockCache then return end
    local inventory = FC.InventoryAdapter
    local revision = inventory and inventory.GetRevision and inventory.GetRevision()
    if skipCurrentRevision and revision ~= nil and self.stockRevision == revision then return end
    self.stockRevision = revision
    self.stockCache, self.stockSnapshot, self.activeStockActor = {}, nil, nil
    local changed
    for _, card in ipairs(self.cards) do
        if card.entry and card:IsShown() then
            local stock = materialStock(self, card.entry.node)
            if card.stockTooltip ~= (stock and stock.tooltip) then changed = true end
        end
    end
    if not changed then return end
    self:Paint()
    local card = self.tooltipCard
    if card and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(card) then self:ShowTooltip(card, card.entry.node) end
end

function Graph:ShowTooltip(card, previous)
    if not self.onTooltip then return end
    local entry = card.entry
    local material, labels = entry.node, FC.L.displayCostBasis
    local stock = materialStock(self, material)
    local text = stock and stock.tooltip
    local stockpile, account = FC.Stockpile, _G.Flux and _G.Flux.AccountInventory
    local policy = GameTooltip and entry.parent and account and account.Snapshot and stockpile and stockpile.GetMaterialPolicy
        and stockpile.GetMaterialPolicy(material)
    if policy then
        local now = GetTime and GetTime()
        local cache = self.tooltipStockSnapshot
        if not cache or cache.account ~= account or cache.revision ~= self.stockRevision or not now or now >= cache.expires then
            cache = {account = account, revision = self.stockRevision, snapshot = account.Snapshot(), expires = (now or 0) + 1}
            self.tooltipStockSnapshot = cache
        end
        text = stockpile.GetMaterialTooltip(material, policy, cache.snapshot) or text
        if stockpile.Open then text = text and text .. "\n" .. L.materialStockpile.shortcut end
    end
    if material.displayHistoricalRequired and labels then
        local coverage = labels.coverage:format(material.displayHistoricalKnown, material.displayHistoricalRequired)
        text = text and text .. "\n" .. coverage or coverage
        if not policy and material.displayHistoricalUnit then
            text = text .. "\n" .. labels.historicalUnit:format(FC.Pricing.FormatCopper(material.displayHistoricalUnit))
        end
    end
    self.onTooltip(card, material, previous,
        Graph.CraftOutputText(material, entry.craftOutputs, true, entry.incompleteCraftOutput, entry.confirmedCraftOutput), text)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(card) then self.tooltipCard = card end
end

local function segment(view, index, x1, y1, x2, y2, width, height)
    local left, top = math.max(0, math.min(x1, x2)), math.max(0, math.min(y1, y2))
    local right, bottom = math.min(width, math.max(x1, x2) + 1.5), math.min(height, math.max(y1, y2) + 1.5)
    if left >= right or top >= bottom then return index end
    index = index + 1
    local line = view.lines[index]
    if not line then
        line = view.frame:CreateTexture(nil, "ARTWORK")
        color(line, 0.6, 0.43, 0.24, 0.9)
        view.lines[index] = line
    end
    if line.paintLeft ~= left or line.paintTop ~= top then
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", view.frame, "TOPLEFT", left, -top)
        line.paintLeft, line.paintTop = left, top
    end
    local span, thickness = right - left, bottom - top
    if line.paintWidth ~= span or line.paintHeight ~= thickness then
        line:SetSize(span, thickness)
        line.paintWidth, line.paintHeight = span, thickness
    end
    line:Show()
    return index
end

local function batchTarget(root, job, progress)
    if not root or not progress then return end
    local taskId, recipeId
    if progress.job then
        if progress.job ~= job or not progress.task then return end
        taskId = progress.task.taskId
    else
        recipeId = progress.recipeId
    end
    if not taskId and not recipeId then return end

    local match
    local function visit(node)
        local matches = taskId and node.taskId == taskId
        for _, craft in ipairs(node.crafts or {}) do
            if taskId and craft.taskId == taskId or recipeId and craft.recipeId == recipeId then
                matches = true
                break
            end
        end
        if recipeId and node.recipeId == recipeId and (node.craftCount or 0) > 0 then matches = true end
        if matches then
            if match then return false end
            match = node
        end
        for _, child in ipairs(node.children or {}) do
            if not visit(child) then return false end
        end
        return true
    end
    if visit(root) then return match end
end

local function paintBatch(view, card, refreshCaption)
    local entry = card.entry
    local progress = entry.node == view.batchNode and view.batch or nil
    local batch = FC.CraftBatch
    local timer = progress and batch.GetTimeText(progress, true) or nil
    if progress or card.batchFill then
        batch.PaintCardFill(card, progress, entry.width)
    end
    if progress then view.batchCard = card end
    local outlined = progress ~= nil
    local outlineChanged = outlined ~= (card.batchOutlined == true)
    if outlineChanged then
        batch.SetTextOutlined(card.name, outlined)
        batch.SetTextOutlined(card.source, outlined)
        batch.SetTextOutlined(card.cost, outlined)
        batch.SetTextOutlined(card.count, outlined)
        card.batchOutlined = outlined
    end
    if refreshCaption or card.batchTimer ~= timer then
        local node = entry.node
        card.batchTimer = timer
        if timer then card.source:SetTextColor(1, 0.97, 0.82)
        else card.source:SetTextColor(0.77, 0.73, 0.67) end
        placeCaption(card, entry.width, timer or cardSource(view, node), node, view.outputPrices, timer ~= nil)
        if card.auction and (outlined or outlineChanged) then batch.SetTextOutlined(card.auction, outlined) end
    end
end

function Graph:UpdateBatch(progress, skipPaint)
    local previous, oldNode = self.batch, self.batchNode
    self.batch = progress
    if self.batchRoot ~= self.root or self.batchJob ~= self.job
        or (previous and previous.job) ~= (progress and progress.job)
        or (previous and previous.task) ~= (progress and progress.task)
        or (previous and previous.recipeId) ~= (progress and progress.recipeId) then
        self.batchRoot, self.batchJob = self.root, self.job
        self.batchNode = batchTarget(self.root, self.job, progress)
    end
    self.batchTicker:SetShown(self.batchNode ~= nil)
    if skipPaint or not self.frame:IsVisible() then return end
    if oldNode ~= self.batchNode then self:Paint()
    elseif self.batchCard then paintBatch(self, self.batchCard) end
end

local function paintCard(view, card, entry, x, y)
    local node = entry.node
    local width, height, zoom = entry.width, entry.height, view.zoom
    local newEntry = card.entry ~= entry
    if newEntry then
        card.entry = entry
        styleCard(card, not entry.parent)
        if entry.description or card.description then paintDescription(card, entry) end
        if entry.parent then
            local supply = view.networkPresentation and view.networkPresentation[node]
            local outputs, incomplete, confirmed = Graph.CraftOutputs(node, view.craftTasks, view.showOutputRanges,
                supply and supply.outputs, supply and supply.incompleteOutput)
            entry.craftOutputs, entry.incompleteCraftOutput = outputs, incomplete
            entry.confirmedCraftOutput = confirmed
            local output = outputs and #outputs == 1 and outputs[1]
            entry.producedCount = view.showOutputRanges and (confirmed and confirmed.complete and not incomplete
                and tostring(confirmed.quantity) or incomplete and "?" or outputs and producedAmount(outputs)) or nil
            if entry.producedCount and positiveUnits(node.required) then
                entry.craftAmount = L.graphNeedAmount:format(node.required)
            elseif output and (output.minimum ~= node.required or output.casts > 1 or output.unboundedBonus
                or output.skillScaled) then
                entry.craftAmount = Graph.CraftAmount(output.minimum, output.maximum, output.skillScaled,
                    output.unboundedBonus, view.showOutputRanges)
            end
        elseif node.outputKind ~= "enchant" then
            entry.craftAmount = view.rootCastAmount
            entry.producedCount = view.rootOutputCount
            local _, _, confirmed = Graph.CraftOutputs(node, view.craftTasks, view.showOutputRanges)
            entry.confirmedCraftOutput = view.rootObservedOutput or confirmed
        end
        local nextStep = false
        for _, craft in ipairs(node.crafts or {}) do
            if craft.taskId and craft.taskId == view.nextTask then nextStep = true; break end
        end
        if node.taskId and node.taskId == view.nextTask then nextStep = true end
        card.nextStep = nextStep
        if nextStep then color(card.edge, 0.53, 0.78, 0.36, 1)
        elseif entry.path == view.selected then color(card.edge, 0.91, 0.67, 0.27, 1)
        else color(card.edge, 0.44, 0.35, 0.24, 1) end
        local count = node.outputKind == "enchant" and node.applicationCount and tostring(node.applicationCount)
            or node.outputKind ~= "enchant" and (not entry.parent and view.outputAmount
            or (node.required or 0) > 0 and tostring(node.required)) or ""
        placeCount(card, entry.producedCount or count, entry.producedCount ~= nil)
    end
    local zoomChanged = (card.paintZoom or 1) ~= zoom
    if zoomChanged then
        card:SetScale(zoom)
        card.paintZoom = zoom
    end
    if zoomChanged or card.paintX ~= x or card.paintY ~= y then
        card:ClearAllPoints()
        -- Anchor offsets are in the scaled card's coordinates.
        card:SetPoint("TOPLEFT", view.frame, "TOPLEFT", x / zoom, -y / zoom)
        card.paintX, card.paintY = x, y
    end
    local resized = card.paintWidth ~= width or card.paintHeight ~= height
    if resized then
        card:SetSize(width, height)
        card.paintWidth, card.paintHeight = width, height
    end
    -- Item data can become available while scrolling through the existing plan.
    local name, icon
    if node.outputKind == "enchant" then
        name, icon = node.name, node.icon
    else
        name, icon = view.itemInfo(node.itemID)
    end
    local renamed = card.itemName ~= name
    if renamed then
        card.name:SetText(name)
        card.itemName = name
    end
    if card.itemIcon ~= icon then
        card.icon:SetTexture(icon)
        card.itemIcon = icon
    end
    local stock = materialStock(view, node)
    local stockTooltip = stock and stock.tooltip
    local stockChanged = card.stockTooltip ~= stockTooltip
    card.stockTooltip = stockTooltip
    paintBatch(view, card, newEntry or resized or renamed or stockChanged)
    card:Show()
end

function Graph:Paint()
    local width, height = viewportSize(self)
    if not width or width < 1 or not height or height < 1 then return end
    local hovered = self.tooltipCard
    local previous = hovered and hovered.entry
    local index, lineIndex, zoom = 0, 0, self.zoom
    self.x, self.y = Graph.ClampPan(width, height, self.width, self.height, zoom, self.x, self.y)
    local ox = self.x + (self.compactWidth and 0 or math.max(0, (width - self.width * zoom) / 2))
    self.batchCard = nil
    local partial = self.frame.SetClipsChildren ~= nil
    for _, entry in ipairs(self.layout) do
        local cardWidth, cardHeight = entry.width * zoom, entry.height * zoom
        local x, y = ox + entry.x * zoom, self.y + entry.y * zoom
        local parent = entry.parent
        if parent and y + cardHeight + 1.5 > 0 then
            local start = self.y + (parent.y + parent.height) * zoom
            if start < height then
                if entry.branchRailY then
                    local rail = x - 5 * zoom
                    local parentRail = ox + (parent.x + 9) * zoom
                    local bend = self.y + entry.branchRailY * zoom
                    local finish = y + cardHeight / 2
                    lineIndex = segment(self, lineIndex, parentRail, start, parentRail, bend, width, height)
                    lineIndex = segment(self, lineIndex, parentRail, bend, rail, bend, width, height)
                    lineIndex = segment(self, lineIndex, rail, bend, rail, finish, width, height)
                    lineIndex = segment(self, lineIndex, rail, finish, x, finish, width, height)
                elseif self.compactWidth then
                    local rail = math.min(x - 4 * zoom, ox + (parent.x + 8) * zoom)
                    local finish = y + cardHeight / 2
                    lineIndex = segment(self, lineIndex, rail, start, rail, finish, width, height)
                    lineIndex = segment(self, lineIndex, rail, finish, x, finish, width, height)
                else
                    local px = ox + (parent.x + parent.width / 2) * zoom
                    local center, bend = x + cardWidth / 2, (start + y) / 2
                    lineIndex = segment(self, lineIndex, px, start, px, bend, width, height)
                    lineIndex = segment(self, lineIndex, px, bend, center, bend, width, height)
                    lineIndex = segment(self, lineIndex, center, bend, center, y, width, height)
                end
            end
        end
        local visible = partial and x + cardWidth > 0 and y + cardHeight > 0 and x < width and y < height
            or not partial and x >= 0 and y >= 0 and x + cardWidth <= width and y + cardHeight <= height
        if visible then
            index = index + 1
            local card = self.cards[index] or makeCard(self)
            self.cards[index] = card
            paintCard(self, card, entry, x, y)
        end
    end
    for i = index + 1, #self.cards do self.cards[i]:Hide() end
    for i = lineIndex + 1, #self.lines do self.lines[i]:Hide() end
    if hovered and self.tooltipCard == hovered then
        if not (GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(hovered)) then
            self.tooltipCard = nil
        elseif not hovered:IsVisible() or hovered.IsMouseOver and not hovered:IsMouseOver()
            or self.frame.IsMouseOver and not self.frame:IsMouseOver() then
            hideCardTooltip(self, hovered)
        elseif previous ~= hovered.entry then
            self:ShowTooltip(hovered, previous.node)
        end
    end
end

-- Tooltip anchoring can make even an addon-owned child's geometry secret.
-- The tooltip graph already has dimensions supplied by the addon.
function Graph:SetViewportSize(width, height)
    self.fixedViewportWidth, self.fixedViewportHeight = width, height
    self.frame:SetSize(width, height)
end

function Graph.New(parent, itemInfo, onSelect, onTooltip, passive)
    local view = setmetatable({cards = {}, lines = {}, layout = {}, width = 1, height = 1,
        position = {}, x = 0, y = 0, zoom = 1, itemInfo = itemInfo,
        onSelect = onSelect, onTooltip = onTooltip, passive = passive}, {__index = Graph})
    local frame = CreateFrame("Frame", nil, parent)
    view.frame = frame
    local fill = frame:CreateTexture(nil, "BACKGROUND")
    fill:SetAllPoints()
    color(fill, 0.055, 0.047, 0.041, 1)
    local atlas = "Professions-background-summarylist"
    if FC.target == "forever" and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        local artwork = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
        artwork:SetAllPoints()
        artwork:SetAtlas(atlas)
        artwork:SetAlpha(0.45)
    end
    if frame.SetClipsChildren then frame:SetClipsChildren(true) end
    if passive then return view end
    if FC.CraftBatch then
        local ticker = CreateFrame("Frame", nil, frame)
        local elapsed = 0
        ticker:Hide()
        ticker:SetScript("OnUpdate", function(_, delta)
            elapsed = elapsed + delta
            if elapsed < 0.08 then return end
            elapsed = 0
            view:UpdateBatch(FC.CraftBatch.GetProgress(true))
        end)
        view.batchTicker = ticker
        frame:HookScript("OnShow", function()
            view:UpdateBatch(FC.CraftBatch.GetProgress(true), true)
            view:Paint()
        end)
    end
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:SetScript("OnSizeChanged", function()
        -- The queue can resize the viewport height for a new extent. The caller
        -- already has the updated layout and will paint at the new height.
        if view.notifyingExtent then return end
        local width = viewportSize(view)
        if width and width ~= view.viewportWidth then view:Relayout() end
        view:Paint()
    end)
    frame:SetScript("OnMouseWheel", function(_, delta) view:Scroll(delta) end)
    frame:SetScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" or not GetCursorPosition then return end
        local x, y = GetCursorPosition()
        self:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                self:SetScript("OnUpdate", nil)
                view:SavePosition()
                return
            end
            local nx, ny = GetCursorPosition()
            if nx == x and ny == y then return end
            local scale = self:GetEffectiveScale()
            move(view, (nx - x) / scale, (y - ny) / scale)
            x, y = nx, ny
        end)
    end)
    frame:SetScript("OnMouseUp", function(self)
        self:SetScript("OnUpdate", nil)
        view:SavePosition()
    end)
    return view
end
