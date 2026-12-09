local _, FC = ...
if not CreateFrame or FC.disabled and not FC.enchantingTarget then return end

local Batch = {}
FC.CraftBatch = Batch
local L = FC.L
local bars = setmetatable({}, {__mode = "k"})
local outlineFlags = setmetatable({}, {__mode = "k"})
local fillAtlas, sparkAtlas = "ui-castingbar-filling-standard", "ui-castingbar-pip"
local fillTexture = "Interface\\TargetingFrame\\UI-StatusBar"
local sparkTexture = "Interface\\CastingBar\\UI-CastingBar-Spark"
local fillRed, fillGreen, fillBlue = 1, 0.83, 0.26
local initialRecastGap, maxRecastGap = 0.5, 3

local function hasAtlas(name)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
end

local function styleSpark(spark)
    if spark.SetAtlas and hasAtlas(sparkAtlas) then
        spark:SetAtlas(sparkAtlas)
        spark:SetWidth(8)
    else
        spark:SetTexture(sparkTexture)
        spark:SetWidth(18)
    end
    spark:SetBlendMode("ADD")
end

function Batch.ObserveCastTiming(batch, cast, completed)
    local timing = batch.timing
    if not timing then
        timing = {}
        batch.timing = timing
    end
    local finished = timing.finished
    if finished and finished.guid ~= cast.guid then
        local gap = (cast.startTimeMs - finished.endTimeMs) / 1000
        if gap >= 0 and gap <= maxRecastGap then
            timing.gap = timing.gap and (timing.gap + gap) / 2 or gap
        end
        timing.finished = nil
    end
    if not timing.cast or timing.cast.guid ~= cast.guid then timing.castStartCount = completed end
    timing.cast = cast
end

function Batch.FinishCastTiming(batch, cast)
    local timing = batch.timing
    if timing and timing.cast and timing.cast.guid == cast.guid then
        timing.cast, timing.finished = nil, cast
    end
end

local function progressFor(batch, display)
    if not batch then return end

    local unfinished = batch.total - batch.completed
    local value = batch.completed
    local perCraft = batch.secondsPerCraft
    local timing = batch.timing
    local gap = timing and (timing.gap or initialRecastGap) or 0
    local cast = batch.cast or timing and timing.cast
    local remaining, ticking
    if not batch.waiting and unfinished > 0 then
        local now = GetTime and GetTime()
        remaining = perCraft and unfinished * perCraft + (unfinished - 1) * gap
        if cast and now then
            local duration = (cast.endTimeMs - cast.startTimeMs) / 1000
            if duration > 0 then
                ticking = true
                -- A craft result can update the completed count before its cast ends.
                local startedAt = timing and timing.cast and timing.cast.guid == cast.guid and timing.castStartCount
                    or batch.completed
                local after = batch.total - startedAt - 1
                local afterCast = after > 0 and gap or 0
                local elapsed = math.max(0, math.min(duration + afterCast, now - cast.startTimeMs / 1000))
                value = startedAt + elapsed / (duration + afterCast)
                remaining = duration + after * ((perCraft or duration) + gap) - elapsed
            end
        elseif timing and timing.finished and now and batch.completed > 0 then
            -- The final part of the preceding segment covers its recast gap.
            local finished = timing.finished
            local duration = (finished.endTimeMs - finished.startTimeMs) / 1000
            local left = math.max(0, math.min(gap, finished.endTimeMs / 1000 + gap - now))
            ticking = left > 0
            value = value - left / (duration + gap)
            remaining = remaining and remaining + left
        end
    end
    if display then
        display.total, display.completed = batch.total, batch.completed
        display.value, display.remaining = value, remaining
        display.waiting, display.name = batch.waiting, batch.name
        return display
    end
    return {total = batch.total, completed = batch.completed, value = value, remaining = remaining,
        waiting = batch.waiting, name = batch.name, professionID = batch.professionID,
        job = batch.job, task = batch.task, recipeId = batch.recipeId, baseline = batch.baseline,
        secondsPerCraft = perCraft, ticking = ticking, deliveryBatch = batch.deliveryBatch}
end

local function queuedBatch(includeSingle)
    local execution, enchanting = FC.Execution, FC.Enchanting
    return execution and execution.GetActiveBatch and execution.GetActiveBatch(includeSingle)
        or includeSingle and enchanting and enchanting.GetActiveBatch and enchanting.GetActiveBatch()
end

local function getProgress(includeSingle, display)
    local native = FC.CraftBatchNative
    return progressFor(queuedBatch(includeSingle) or native and native.GetActiveBatch(), display)
end

function Batch.GetProgress(includeSingle)
    return getProgress(includeSingle)
end

function Batch.GetQueueCast()
    return progressFor(queuedBatch(true))
end

local function readable(value)
    return not (issecretvalue and issecretvalue(value))
end

local function craftSeconds(task)
    local execution = FC.Execution
    local timing = execution and execution.GetCraftCastTiming and execution.GetCraftCastTiming(task)
    if timing then return timing.mean end
    local recipe = FC.Catalog and FC.Catalog.Get and FC.Catalog.Get(task.recipeId)
    local spell = recipe and (recipe.legacySpellID or recipe.recipeID or recipe.id)
    if not readable(spell) or type(spell) ~= "number" or spell <= 0 then return end
    local milliseconds
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spell)
        if readable(info) and type(info) == "table" then milliseconds = info.castTime end
    elseif GetSpellInfo then
        milliseconds = select(4, GetSpellInfo(spell))
    end
    if readable(milliseconds) and type(milliseconds) == "number" and milliseconds >= 0 and milliseconds < math.huge then
        return milliseconds / 1000
    end
end

local function estimatedTime(casts, seconds)
    if casts <= 0 then return 0 end
    if seconds then return casts * seconds + (seconds > 0 and (casts - 1) * initialRecastGap or 0) end
end

function Batch.GetQueueSummary(jobs, totalsOnly)
    local tasks = not totalsOnly and {} or nil
    local summary = {total = 0, completed = 0, seconds = 0, untimed = 0, tasks = tasks}
    for _, job in ipairs(jobs) do
        for _, task in ipairs(job.tasks or {}) do
            local total = task.executions
            local completed = FC.Queue.VisibleCompletedExecutions(task)
            local pending = total - completed
            local seconds = pending > 0 and craftSeconds(task) or nil
            local estimate = estimatedTime(pending, seconds)
            summary.total, summary.completed = summary.total + total, summary.completed + completed
            summary.seconds = summary.seconds + (estimate or 0)
            if not estimate then summary.untimed = summary.untimed + 1 end
            if tasks then
                tasks[task] = {job = job, completed = completed, seconds = seconds, estimate = estimate}
            end
        end
    end
    return summary
end

local function deliveryQueueProgress(summary, live)
    local completed, value, seconds, untimed = summary.completed, summary.completed, summary.seconds, summary.untimed
    local offset = 0
    for _, member in ipairs(live.deliveryBatch) do
        local task = member.task
        local current = summary.tasks[task]
        if not current or current.job ~= member.job then return end
        local prior = task.completedExecutions or 0
        local done = math.max(0, math.min(member.casts, live.completed - offset))
        local fill = math.max(0, math.min(member.casts, live.value - offset))
        completed = completed + prior + done - current.completed
        value = value + prior + fill - current.completed
        local after = estimatedTime(task.executions - prior - member.casts, live.secondsPerCraft or current.seconds)
        seconds = seconds - (current.estimate or 0) + (after or 0)
        untimed = untimed - (current.estimate and 0 or 1) + (after and 0 or 1)
        offset = offset + member.casts
    end
    local within = live.waiting and 0 or live.remaining or estimatedTime(live.total - live.completed, live.secondsPerCraft)
    return {total = summary.total, completed = completed, value = value,
        remaining = untimed == 0 and within and math.max(0, seconds + within) or nil,
        casting = live.ticking == true, waiting = live.waiting and completed == summary.total,
        caption = L.queueCastCount:format(completed, summary.total)}
end

function Batch.GetQueueProgress(summary, live)
    if not summary then return {total = 1, value = 0, caption = L.queueCastsPending} end
    if summary.total == 0 then return {total = 1, value = 0, caption = L.queueNoCasts} end
    if live and live.deliveryBatch and summary.tasks then
        local progress = deliveryQueueProgress(summary, live)
        if progress then return progress end
    end
    local completed, value = summary.completed, summary.completed
    local seconds, untimed = summary.seconds, summary.untimed
    local current = live and summary.tasks and summary.tasks[live.task]
    local casting, waiting
    if current and current.job == live.job then
        local task = live.task
        local confirmed = task.completedExecutions or 0
        local prior = live.baseline or confirmed
        local done = math.min(task.executions, math.max(current.completed, prior + live.completed))
        completed = completed + done - current.completed
        value = value + math.min(task.executions, math.max(confirmed, prior + live.value)) - current.completed
        local duration = live.secondsPerCraft or current.seconds
        local later = task.executions - prior - live.total
        local remaining
        if live.waiting then
            remaining = estimatedTime(task.executions - done, duration)
        else
            local within = live.remaining or estimatedTime(live.total - live.completed, duration)
            local after = estimatedTime(later, duration)
            remaining = within and after and within + after
        end
        seconds = seconds - (current.estimate or 0) + (remaining or 0)
        untimed = untimed - (current.estimate and 0 or 1) + (remaining and 0 or 1)
        casting, waiting = live.ticking, live.waiting and completed == summary.total
    end
    return {total = summary.total, completed = completed, value = value, remaining = untimed == 0 and math.max(0, seconds) or nil,
        casting = casting == true, waiting = waiting, caption = L.queueCastCount:format(completed, summary.total)}
end

function Batch.GetTimeText(progress, compact)
    if progress.waiting then return L.craftBatchFinishing end
    local seconds = progress.remaining
    if not seconds then return compact and "…" or L.craftBatchEstimating end
    local total = math.ceil(seconds)
    local hours, minutes = math.floor(total / 3600), math.floor(total / 60) % 60
    local label = hours > 0 and ("%d:%02d:%02d"):format(hours, minutes, total % 60)
        or ("%d:%02d"):format(minutes, total % 60)
    return compact and label or L.craftBatchTimeLeft:format(label)
end

function Batch.SetTextOutlined(text, enabled)
    local originalFlags = outlineFlags[text]
    if enabled == (originalFlags ~= nil) then return end
    local font, height, flags = text:GetFont()
    if not font or not height then return end
    if enabled then
        flags = flags or ""
        if flags:find("OUTLINE", 1, true) then return end
        text:SetFont(font, height, flags ~= "" and flags .. ",OUTLINE" or "OUTLINE")
        outlineFlags[text] = flags
    else
        text:SetFont(font, height, originalFlags)
        outlineFlags[text] = nil
    end
end

function Batch.PaintCardFill(card, progress, width, opacity)
    local span = width and width - 2 or 0
    local filled = progress and span * progress.value / progress.total or 0
    if filled <= 0 then
        if card.batchFill then
            card.batchFill:Hide()
            card.batchSpark:Hide()
        end
        return
    end
    if not card.batchFill then
        local fill = card:CreateTexture(nil, "BORDER", nil, 1)
        fill:SetPoint("TOPLEFT", 1, -1)
        fill:SetPoint("BOTTOMLEFT", 1, 1)
        if fill.SetAtlas and hasAtlas(fillAtlas) then
            fill:SetAtlas(fillAtlas)
        else
            fill:SetTexture(fillTexture)
        end
        fill:SetVertexColor(fillRed, fillGreen, fillBlue, opacity or 1)
        card.batchFill = fill
        local spark = card:CreateTexture(nil, "BORDER", nil, 2)
        styleSpark(spark)
        spark:SetPoint("TOP", fill, "TOPRIGHT")
        spark:SetPoint("BOTTOM", fill, "BOTTOMRIGHT")
        card.batchSpark = spark
    end
    card.batchFill:SetWidth(filled)
    card.batchFill:Show()
    local sparkRadius = card.batchSpark:GetWidth() / 2
    card.batchSpark:SetShown(filled >= sparkRadius and filled <= span - sparkRadius
        and not progress.waiting and progress.casting ~= false)
end

function Batch.PaintQueueRow(row, progress)
    row.castProgress = progress
    local show = progress and progress.completed ~= nil
    local timer = show and Batch.GetTimeText(progress, true) or ""
    if row.castTimer:GetText() ~= timer then row.castTimer:SetText(timer) end
    row.castTimer:SetShown(not not show)
    Batch.PaintCardFill(row, show and progress or nil, row:GetWidth(), 0.62)
end

local function paintBar(bar, progress)
    local show = progress ~= nil
    if show then
        if bar.total ~= progress.total then
            bar.total = progress.total
            bar:SetMinMaxValues(0, progress.total)
        end
        if not bar.GetValue or bar:GetValue() ~= progress.value then bar:SetValue(progress.value) end
        local compact = bar:GetWidth() < 215
        local label = (compact and L.craftBatchShortCount or L.craftBatchCount):format(progress.completed, progress.total)
        if not compact and progress.name and progress.name ~= "" then label = label .. "  " .. progress.name end
        if bar.caption:GetText() ~= label then bar.caption:SetText(label) end
        local eta = Batch.GetTimeText(progress)
        if bar.eta:GetText() ~= eta then bar.eta:SetText(eta) end
        local sparkShown = progress.value > 0 and progress.value < progress.total and not progress.waiting
        if bar.spark:IsShown() ~= sparkShown then bar.spark:SetShown(sparkShown) end
    end
    if bar:IsShown() ~= show then bar:SetShown(show) end
end

function Batch.Refresh()
    local graph = FC.UI and FC.UI.graph
    if next(bars) then
        local progress = Batch.GetProgress()
        for bar in pairs(bars) do paintBar(bar, progress) end
    end
    if graph and graph.batchTicker then graph:UpdateBatch(Batch.GetProgress(true)) end
end

function Batch.CreateBar(parent)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetHeight(26)
    bar:SetStatusBarTexture(hasAtlas(fillAtlas) and fillAtlas or fillTexture)
    bar:SetStatusBarColor(fillRed, fillGreen, fillBlue)
    bar:EnableMouse(false)
    local background = bar:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetTexture(fillTexture)
    background:SetVertexColor(0.20, 0.17, 0.13, 1)

    local border = CreateFrame("Frame", nil, bar, BackdropTemplateMixin and "BackdropTemplate" or nil)
    border:SetAllPoints(bar)
    if border.SetBackdrop then
        border:SetBackdrop({edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 9})
        local theme = _G.FluxBorder
        local r, g, b = 0.90, 0.69, 0.37
        if theme and theme.GetThemedVertexRGB then r, g, b = theme:GetThemedVertexRGB() end
        border:SetBackdropBorderColor(r, g, b, 1)
    end
    local overlay = CreateFrame("Frame", nil, bar)
    overlay:SetAllPoints(bar)
    overlay:SetFrameLevel(border:GetFrameLevel() + 1)
    local spark = overlay:CreateTexture(nil, "ARTWORK")
    styleSpark(spark)
    spark:SetHeight(bar:GetHeight() - 2)
    bar:HookScript("OnSizeChanged", function(_, _, height) spark:SetHeight(math.max(1, height - 2)) end)
    local fill = bar.GetStatusBarTexture and bar:GetStatusBarTexture()
    if fill then spark:SetPoint("CENTER", fill, "RIGHT") end
    bar.spark = spark
    bar.eta = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.eta:SetPoint("RIGHT", -7, 0)
    bar.caption = overlay:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.caption:SetPoint("LEFT", 7, 0)
    bar.caption:SetPoint("RIGHT", bar.eta, "LEFT", -8, 0)
    bar.caption:SetJustifyH("LEFT")
    bar.caption:SetWordWrap(false)
    bar.caption:SetFont("Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
    bar.eta:SetFont("Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
    bar:Hide()
    local display = {}
    bar:SetScript("OnUpdate", function(self, elapsed)
        self.elapsed = (self.elapsed or 0) + elapsed
        if self.elapsed < 0.08 then return end
        self.elapsed = 0
        paintBar(self, getProgress(nil, display))
    end)
    bars[bar] = true
    paintBar(bar, getProgress(nil, display))
    return bar
end

if FC.On then
    FC:On("CRAFT_CAST_CHANGED", Batch.Refresh)
    FC:On("EXECUTION_CHANGED", Batch.Refresh)
    FC:On("QUEUE_CHANGED", Batch.Refresh)
end
