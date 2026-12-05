local _, FC = ...
local L = FC.L
local Diagnostics = {}
FC.Diagnostics = Diagnostics

local lastStationResults = {}
local stationBuilds = {era = 70576, anniversary = 70577, classic = 70631}
-- Entries identify objects confirmed to have the recipe's focus. Nearby
-- stations of the same kind may use different entries and server ranges.
local stationRecipes = {
    [2663] = {focus = 1, name = "Anvil", output = 2853, entries = {era = 171714, anniversary = 171714}},
    [2657] = {focus = 3, name = "Forge", output = 2840, entries = {era = 181130, anniversary = 1685}},
    [2538] = {focus = 4, name = "Cooking Fire", output = 2679, entries = {era = 29784, anniversary = 29784, classic = 29784}},
    [1213546] = {focus = 663, name = "Alchemy Lab", output = 233964, entries = {era = 527677}},
}

local requirementStatusLabels = {
    unavailable = L.diagnosticRequirementUnavailable,
    error = L.diagnosticRequirementError,
    restricted = L.diagnosticRequirementRestricted,
    noSpell = L.diagnosticRequirementNoSpell,
    noResult = L.diagnosticRequirementNoResult,
}

local function lastCraft()
    local newest, jobID, task
    for _, job in ipairs(FC.Queue.GetJobs()) do
        for _, candidate in ipairs(job.tasks or {}) do
            local evidence = candidate.evidence
            local stamp = evidence and evidence.startedAt
            if type(stamp) == "number" and (not newest or stamp >= newest) then
                newest, jobID, task = stamp, job.id, candidate
            end
        end
    end
    return jobID, task
end

local function lastAcquisition()
    local selectedJob, selectedAction, selectedRequirement
    for _, job in ipairs(FC.Queue.GetJobs()) do
        local action = job.acquisition or job.lastAcquisition
        local requirement = action and job.requirements and job.requirements[action.index]
        if requirement and type(action.startedAt) == "number" and (not selectedAction
            or action.startedAt > selectedAction.startedAt
            or action.startedAt == selectedAction.startedAt and job.id > selectedJob.id) then
            selectedJob, selectedAction, selectedRequirement = job, action, requirement
        end
    end
    return selectedJob, selectedAction, selectedRequirement
end

local function actionVersion(evidence)
    if not evidence.addonVersion or not evidence.clientBuild then return "" end
    return L.diagnosticActionVersion:format(evidence.addonVersion, evidence.clientBuild)
end

function Diagnostics.Lines()
    local state = FC.state
    if not state.ready then return {L.diagnosticWaiting} end
    local inv = FC.InventoryAdapter.GetStatus()
    local catalog = FC.Catalog.Snapshot()
    local options = FC.Logistics.GetSettings()
    local complete, known = 0, 0
    for _, recipe in pairs(catalog.recipesById) do
        if recipe.learned == true then
            known = known + 1
            if recipe.completeness == "complete" then complete = complete + 1 end
        end
    end
    local market = options.provider or "auto"
    local owner = Flux and Flux.RestockPolicy
    local current = FC.Clients.CurrentProfessionID()
    local lines = {
        L.diagnosticBuild:format(FC.version, FC.target, tostring(state.clientBuild), tostring(state.build), state.db.schema),
        L.diagnosticInventory:format(inv.source or L.unknown, inv.reliable and L.diagnosticReady or
            inv.reason or L.diagnosticWaiting, FC.InventoryAdapter.GetRevision(), FC.Logistics.MailboxStatus()),
        L.diagnosticCatalog:format(complete, known, tostring(catalog.revision), tostring(current or L.unknown)),
        L.diagnosticServices:format(market, #FC.Queue.GetJobs(), FC.Queue.GetRevision(),
            tostring(owner and owner.version or L.unknown)),
    }
    local ui = FC.UI
    local plan = ui and (ui.job or ui.preview)
    if plan then
        lines[#lines + 1] = L.diagnosticPlan:format(L[plan.status] or plan.status or L.unknown,
            tostring(plan.rootRecipeId or L.unknown), plan.blocker or ui.message or "")
    end
    local jobID, task = lastCraft()
    if task then
        local evidence = task.evidence
        lines[#lines + 1] = L.diagnosticCraft:format(jobID, tostring(task.recipeId), L[task.status] or task.status,
            tostring(evidence.matchedExecutions or 0), tostring(evidence.beforeOutput or L.unknown),
            tostring(evidence.afterOutput or L.unknown)) .. actionVersion(evidence)
    end
    local acquisitionJob, action, requirement = lastAcquisition()
    if action then
        local required = requirement.quantity or 0
        local carried = required - (requirement.remaining or required)
        local kind = action.kind or requirement.kind
        lines[#lines + 1] = L.diagnosticAcquisition:format(acquisitionJob.id, kind, L[action.status] or action.status,
            L.item:format(requirement.itemID), action.quantity, carried, required, requirement.auctionAwaiting or 0)
            .. actionVersion(action)
    end
    if state.lastError then lines[#lines + 1] = L.diagnosticError:format(state.lastError:sub(1, 240)) end
    return lines
end

function Diagnostics.Print()
    for _, line in ipairs(Diagnostics.Lines()) do print(line) end
end

local function stationForRecipe(itemID, spellID, requirements)
    local build = stationBuilds[FC.target]
    if not build or tonumber(FC.state.clientBuild) ~= build then return end
    if not spellID then
        for _, requirement in ipairs(requirements or {}) do
            if requirement.stationSpellID then
                spellID = requirement.stationSpellID
                break
            end
        end
    end
    -- This flask's output uniquely identifies its spell in the Era build.
    if spellID == nil and FC.target == "era" and itemID == 233964 then spellID = 1213546 end
    local station = stationRecipes[spellID]
    local entry = station and station.entries[FC.target]
    if entry and itemID == station.output then return station, entry, spellID end
end

local function readClassicStation(recipeID, station, entry, spellID, requirements)
    for _, requirement in ipairs(requirements or {}) do
        if requirement.stationID == station.focus or requirement.name == station.name then
            local sample = {recipeID = recipeID, spellID = spellID, focusID = station.focus,
                name = requirement.name, entry = entry, status = "unavailable"}
            if type(ClosestGameObjectPosition) ~= "function" then return sample end
            local ok, _, _, distance = pcall(ClosestGameObjectPosition, entry)
            if not ok then sample.status = "error"
            elseif issecretvalue and issecretvalue(distance) then sample.status = "restricted"
            elseif type(distance) == "number" and distance >= 0 and distance < math.huge then
                sample.status, sample.distance = "read", distance
            else sample.status = "noResult" end
            return sample
        end
    end
end

function Diagnostics.CaptureClassicStation(recipe, requirements)
    if not (recipe and recipe.legacy and not recipe.legacyCraft) then return end
    local station, entry, spell = stationForRecipe(recipe.outputItemID, recipe.legacySpellID, requirements)
    if not station then return end
    local getContext = FC.UI and FC.UI.GetClassicRequirementContext
    local context = getContext and getContext(recipe.id)
    if not context then return end
    local sample = readClassicStation(recipe.id, station, entry, spell, requirements)
    if sample then sample.context = context end
    return sample
end

function Diagnostics.RecordClassicStation(sample, missing)
    if not sample or not stationRecipes[sample.spellID] or (missing and missing ~= sample.name) then return end
    local getContext = FC.UI and FC.UI.GetClassicRequirementContext
    if not getContext or not sample.context or getContext(sample.recipeID) ~= sample.context then return end
    local results = lastStationResults[sample.spellID] or {}
    results[missing and "rejected" or "accepted"] = sample
    lastStationResults[sample.spellID] = results
end

local function stationReading(sample)
    return sample.distance and L.diagnosticStationDistance:format(sample.distance)
        or requirementStatusLabels[sample.status]
end

function Diagnostics.PrintClassicRequirements()
    local classic = FC.ClassicProfessions
    local owner = classic and classic.GetActiveOwner()
    local sample = FC.Catalog.ProbeClassicRequirements(owner)
    if not sample then print(L.diagnosticRequirementSelect); return end
    print(L.diagnosticRequirementRecipe:format(sample.name, tostring(sample.recipeId), sample.index,
        FC.target, tostring(FC.state.clientBuild or FC.state.build)))
    for _, source in ipairs({sample.legacy, sample.modern}) do
        local status = source.status == "read" and (#source.rows > 0 and L.diagnosticRequirementRead or L.diagnosticRequirementEmpty)
            or requirementStatusLabels[source.status]
        print(L.diagnosticRequirementProvider:format(source.name, status))
        for _, row in ipairs(source.rows) do
            local raw = L.diagnosticRequirementFlag:format(row.name, row.flag)
            if row.kind then raw = raw .. L.diagnosticRequirementKind:format(row.kind) end
            print(raw)
        end
    end
    local text = FC.CraftRequirementText(sample.requirements)
    if text then print(text) end
    local recipeStation, entry, spell = stationForRecipe(sample.outputItemID, sample.legacySpellID, sample.requirements)
    if not recipeStation then return end
    local station = readClassicStation(sample.recipeId, recipeStation, entry, spell, sample.requirements)
    if not station then return end
    print(L.diagnosticStationObject:format(station.name, station.entry, stationReading(station)))
    local results = lastStationResults[spell]
    if not results then return end
    for _, result in ipairs({"accepted", "rejected"}) do
        local observed = results[result]
        if observed and observed.recipeID == station.recipeID then
            local label = result == "accepted" and L.diagnosticStationAccepted or L.diagnosticStationRejected
            print(L.diagnosticStationOutcome:format(label, stationReading(observed)))
        end
    end
end
