local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

-- Session-only timing and memory diagnostics for this addon (/adl profile).
local Profiler = {}
ns.Profiler = Profiler

local SAMPLE_SECONDS = 5
local LOG_LIMIT = 200

local ticker
local log = {}
local interval, totals = {}, {}
local startedAt, startMemory, previousMemory

local function Log(line)
    log[#log + 1] = line
    if #log > LOG_LIMIT then table.remove(log, 1) end
    Addon:Print("[profile] " .. line)
end

local function Record(stats, label, elapsed, allocated)
    local row = stats[label]
    if not row then
        row = { calls = 0, time = 0, max = 0 }
        stats[label] = row
    end
    row.calls = row.calls + 1
    row.time = row.time + elapsed
    row.max = math.max(row.max, elapsed)
    if allocated then row.allocated = (row.allocated or 0) + allocated end
end

-- For functions without return values.
function Profiler:Measure(label, fn, ...)
    if not ticker then return fn(...) end
    local elapsed, allocated
    if C_AddOnProfiler and C_AddOnProfiler.MeasureCall then
        local result = C_AddOnProfiler.MeasureCall(fn, ...)
        elapsed, allocated = result.elapsedMilliseconds, result.allocatedBytes
    else
        local started = debugprofilestop()
        fn(...)
        elapsed = debugprofilestop() - started
    end
    Record(interval, label, elapsed, allocated)
    Record(totals, label, elapsed, allocated)
end

local function MemoryKB()
    if not (UpdateAddOnMemoryUsage and GetAddOnMemoryUsage) then return end
    UpdateAddOnMemoryUsage()
    return GetAddOnMemoryUsage(Addon.addonName)
end

local function LogOperations(stats)
    local labels = {}
    for label in pairs(stats) do labels[#labels + 1] = label end
    table.sort(labels)
    for _, label in ipairs(labels) do
        local row = stats[label]
        local line = ("  %s: %d calls, avg %.2f ms, max %.2f ms, total %.1f ms"):format(
            label, row.calls, row.time / row.calls, row.max, row.time)
        if row.allocated then
            line = line .. (", avg alloc %.1f KB"):format(row.allocated / row.calls / 1024)
        end
        Log(line)
    end
end

local function LogSample(title)
    local sampleStarted = debugprofilestop()
    local memory = MemoryKB()
    local sampleCost = debugprofilestop() - sampleStarted

    Log(("%s at +%.0fs: history %d, map pins %d"):format(title, GetTime() - startedAt,
        #(Addon.db.recent or {}), ns.Map and ns.Map:GetPinCount() or 0))
    if memory then
        startMemory = startMemory or memory
        Log(("  memory %.1f KB (%+.1f since last, %+.1f since start); sample took %.1f ms"):format(
            memory, memory - (previousMemory or memory), memory - startMemory, sampleCost))
        previousMemory = memory
    else
        Log("  memory unavailable on this client")
    end
end

function Profiler:Start()
    if ticker then
        Addon:Print("profiling is already on")
        return
    end
    log, interval, totals = {}, {}, {}
    startMemory, previousMemory = nil, nil
    startedAt = GetTime()
    -- Start and stop collect first so their difference is retained memory, not garbage.
    collectgarbage("collect")
    LogSample("baseline")
    ticker = C_Timer.NewTicker(SAMPLE_SECONDS, function()
        LogSample("sample")
        LogOperations(interval)
        interval = {}
    end)
    Addon:Print(("profiling on; sampling every %d seconds. /adl profile shows the log."):format(SAMPLE_SECONDS))
end

function Profiler:Stop()
    if not ticker then
        Addon:Print("profiling is already off")
        return
    end
    ticker:Cancel()
    ticker = nil
    collectgarbage("collect")
    LogSample("final (whole run)")
    LogOperations(totals)
    interval, totals = {}, {}
    Addon:Print("profiling off. /adl profile shows the log.")
end

function Profiler:Show()
    if #log == 0 then
        Addon:Print("no profile recorded; use /adl profile on")
        return
    end
    ns.UI:ShowText(table.concat(log, "\n"))
end
