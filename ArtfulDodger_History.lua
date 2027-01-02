local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local Readable = ns.Readable
local ReadableNum = ns.ReadableNum
local NpcKey = Addon.NpcKey
local HistoryRecordTypes = ns.HistoryRecordTypes
local HistoryOutcomes = ns.HistoryOutcomes

ns.MARK_PIN_COLOR = { 0.35, 0.22, 0.05, 0.95 }

function ns.PinIcon(kind)
    if kind == "recentLock" or kind == "worldLock" then
        return "Interface\\Icons\\INV_Box_01"
    end
    return "Interface\\Icons\\INV_Misc_Coin_01"
end

-- The kind of map pin a job earns, if any.
function Addon:GetPinKind(entry)
    if entry.recordType == HistoryRecordTypes.Mark and entry.outcome == HistoryOutcomes.Picked then
        return "recentPick"
    end
    local worldObjectID = tonumber(entry.worldObjectID)
    if entry.recordType == HistoryRecordTypes.Lockbox and entry.outcome == HistoryOutcomes.LockboxOpened
        and worldObjectID and worldObjectID > 0 then
        return "recentLock"
    end
end

-- Aggregates retain lifetime totals; these baselines contain only non-additive
-- details from legacy and expired records, not another copy of those totals.
local function LocationKeys(entry)
    return ReadableNum(entry.mapID) and entry.mapID or 0,
        Readable(entry.zone) and entry.zone or "",
        Readable(entry.subzone) and entry.subzone or ""
end

local function Location(locations, entry)
    local mapID, zone, subzone = LocationKeys(entry)
    local maps = locations and locations[mapID]
    local zones = maps and maps[zone]
    return zones and zones[subzone]
end

local function LocationSlot(locations, itemID, entry, create)
    local mapID, zone, subzone = LocationKeys(entry)
    if mapID == 0 and zone == "" and subzone == "" then return nil end
    local maps = locations[itemID]
    if not maps and create then maps = {}; locations[itemID] = maps end
    local zones = maps and maps[mapID]
    if not zones and create then zones = {}; maps[mapID] = zones end
    local subzones = zones and zones[zone]
    if not subzones and create then subzones = {}; zones[zone] = subzones end
    return subzones, subzone, maps, zones, mapID, zone
end

local function PruneSlot(locations, itemID, entry)
    local subzones, _, maps, zones, mapID, zone = LocationSlot(locations, itemID, entry)
    if not subzones or next(subzones) then return end
    zones[zone] = nil
    if not next(zones) then maps[mapID] = nil end
    if not next(maps) then locations[itemID] = nil end
end

function Addon:PrepareHistoryLast(row)
    if row.historyBaseLast == nil then
        row.historyBaseLast = row.manualBaseLast or row.last or 0
    end
end

function Addon:PrepareHistoryMark(row, newRow)
    self:PrepareHistoryLast(row)
    if not row.historyMarkBase then
        local manualOnly = row.manualCreated and not row.pickpocketable and not row.pocketless
            and not row.classification and (row.already or 0) == 0
        row.historyMarkBase = {
            classification = row.classification, classificationSequence = 0,
            pickpocketable = row.pickpocketable, pocketless = row.pocketless,
            first = not newRow and not manualOnly and row.first or nil,
        }
    end
end

function Addon:HistoryClassification(row, classification, entry)
    if not row or not Readable(classification) or classification == "" then return end
    local base = row.historyMarkBase
    if not base then return end
    self.db.historySequence = (self.db.historySequence or 0) + 1
    if entry then
        entry.markSequence = self.db.historySequence
    else
        base.classification = classification
        base.classificationSequence = self.db.historySequence
        local timestamp = time()
        base.first = math.min(base.first or timestamp, timestamp)
    end
end

function Addon:HistoryIndependentMark(row)
    if row.historyBaseLast ~= nil then row.historyBaseLast = row.last or 0 end
    local base = row.historyMarkBase
    if base then base.first = math.min(base.first or row.last, row.last) end
end

function Addon:HistoryItemLocation(row, itemID, entry, action)
    row.historyItemLocations = row.historyItemLocations or {}
    local refs, key = LocationSlot(row.historyItemLocations, itemID, entry, action == "add")
    if not refs then
        if not next(row.historyItemLocations) then row.historyItemLocations = nil end
        local mapID, zone, subzone = LocationKeys(entry)
        if mapID == 0 and zone == "" and subzone == "" then return true end
        self:Print("unable to reconcile a recorded item location")
        return false
    end
    local ref = refs[key]
    if action == "add" then
        if not ref then
            local existing, existingKey = LocationSlot(row.itemLocations or {}, itemID, entry)
            ref = { count = 0, base = existing and existing[existingKey] and true or false }
            refs[key] = ref
        end
        ref.count = ref.count + 1
        return
    end
    if not ref or ref.count < 1 then
        self:Print("unable to reconcile a recorded item location")
        return false
    end
    ref.count = ref.count - 1
    if action == "fold" then ref.base = true end
    if ref.count == 0 then
        if not ref.base then
            local existing, existingKey = LocationSlot(row.itemLocations or {}, itemID, entry)
            if existing then
                existing[existingKey] = nil
                PruneSlot(row.itemLocations, itemID, entry)
            end
        end
        refs[key] = nil
        PruneSlot(row.historyItemLocations, itemID, entry)
        if not next(row.historyItemLocations) then row.historyItemLocations = nil end
    end
    return true
end

function Addon:HistoryBaselineLocation(row, itemID, entry)
    if not row.historyItemLocations then return end
    local refs, key = LocationSlot(row.historyItemLocations, itemID, entry)
    if refs and refs[key] then refs[key].base = true end
end

local function EachItem(items, fn)
    local seen = {}
    for _, item in ipairs(items or {}) do
        if not seen[item.id] then
            seen[item.id] = true
            fn(item.id)
        end
    end
end

local function MarkRow(db, entry)
    return entry.npc and db.npcs[NpcKey(entry.npc, entry.diff)]
end

local function ContainerRow(db, entry)
    local key = ns.ContainerKey(entry.worldObjectID or entry.containerID, entry.worldObjectID)
    return key and db.containers[key]
end

local function FoldLast(row, timestamp)
    if row and row.historyBaseLast ~= nil then
        row.historyBaseLast = math.max(row.historyBaseLast, timestamp)
    end
end

function Addon:FoldHistory(entry)
    if not entry.reversible then return end
    local db, timestamp = self.db, entry.t or 0
    if entry.recordType == HistoryRecordTypes.Lockbox then
        local container = ContainerRow(db, entry)
        FoldLast(container, timestamp)
        if entry.worldObjectID then FoldLast(container and Location(container.locations, entry), timestamp) end
        return
    end
    if entry.outcome == HistoryOutcomes.NoPockets and entry.reversibleObservation then
        local row = MarkRow(db, entry)
        local base = row and row.historyMarkBase
        if entry.pocketlessTouch then FoldLast(row, timestamp) end
        if base then
            base.first = math.min(base.first or timestamp, timestamp)
            if entry.pocketlessObserved and not base.pickpocketable then base.pocketless = true end
            if entry.markSequence and entry.markSequence > (base.classificationSequence or 0) then
                base.classification, base.classificationSequence = entry.classification, entry.markSequence
            end
        end
        return
    end
    if entry.outcome ~= HistoryOutcomes.Picked then return end
    FoldLast(Location(db.locations, entry), timestamp)
    EachItem(entry.itemDetails, function(itemID) FoldLast(db.items[itemID], timestamp) end)
    if not entry.reversibleMark then return end
    local row = MarkRow(db, entry)
    if not row then
        self:Print("unable to fold a recorded mark into lifetime history")
        return
    end
    FoldLast(row, timestamp)
    local base = row.historyMarkBase
    if base then
        base.first = math.min(base.first or timestamp, timestamp)
        base.pickpocketable, base.pocketless = true, false
        if entry.markSequence and entry.markSequence > (base.classificationSequence or 0) then
            base.classification, base.classificationSequence = entry.classification, entry.markSequence
        end
    end
    EachItem(entry.markItemDetails or entry.itemDetails, function(itemID)
        if not self:HistoryItemLocation(row, itemID, entry, "fold") then
            row.historyBaseUncertain = true
        end
    end)
end

function Addon:DirtyHistory(entry, dirty, items)
    local db = self.db
    local uncertain = entry.reversible and entry.outcome == HistoryOutcomes.Picked
        and db.historyItemsUncertain and (entry.items or 0) > 0
    local function Add(row)
        if row then
            if entry.reversible then
                if row.historyBaseLast ~= nil then dirty[row] = true end
                if row.historyBaseUncertain then uncertain = true end
            else
                row.historyBaseUncertain = true
            end
        end
    end
    if entry.recordType == HistoryRecordTypes.Lockbox then
        local container = ContainerRow(db, entry)
        Add(container)
        if entry.worldObjectID then Add(container and Location(container.locations, entry)) end
    elseif entry.outcome == HistoryOutcomes.Picked then
        Add(Location(db.locations, entry))
        EachItem(items, function(itemID) Add(db.items[itemID]) end)
        if entry.reversibleMark or not entry.reversible then Add(MarkRow(db, entry)) end
    elseif entry.reversibleObservation or entry.outcome == HistoryOutcomes.NoPockets then
        Add(MarkRow(db, entry))
    end
    if not entry.reversible and entry.outcome == HistoryOutcomes.Picked
        and not items and (entry.items or 0) > 0 then
        db.historyItemsUncertain = true
    end
    return uncertain
end

function Addon:RebuildHistory(dirty, entries)
    for row in pairs(dirty) do
        row.last = row.historyBaseLast
        if row.manualTimes then row.manualBaseLast = row.last end
        for timestamp in pairs(row.manualTimes or {}) do row.last = math.max(row.last, timestamp) end
        local base = row.historyMarkBase
        if base then
            row.first = base.first
            for timestamp in pairs(row.manualTimes or {}) do
                row.first = math.min(row.first or timestamp, timestamp)
            end
            row.classification = base.classification
            row.pickpocketable, row.pocketless = base.pickpocketable, base.pocketless
            dirty[row] = base.classificationSequence or 0
        end
    end
    local function Include(row, timestamp)
        if row and dirty[row] then
            row.last = math.max(row.last, timestamp)
            if row.manualTimes and row.historyMarkBase then
                row.manualBaseLast = math.max(row.manualBaseLast, timestamp)
            end
        end
    end
    for _, entry in ipairs(entries) do
        if entry.reversible then
            local timestamp = entry.t or 0
            if entry.recordType == HistoryRecordTypes.Lockbox then
                local container = ContainerRow(self.db, entry)
                Include(container, timestamp)
                if entry.worldObjectID then Include(container and Location(container.locations, entry), timestamp) end
            elseif entry.outcome == HistoryOutcomes.Picked then
                Include(Location(self.db.locations, entry), timestamp)
                EachItem(entry.itemDetails, function(itemID) Include(self.db.items[itemID], timestamp) end)
                if entry.reversibleMark then
                    local row = MarkRow(self.db, entry)
                    Include(row, timestamp)
                    if row and dirty[row] then
                        row.first = math.min(row.first or timestamp, timestamp)
                        row.pickpocketable, row.pocketless = true, false
                        if entry.markSequence and entry.markSequence > dirty[row] then
                            row.classification, dirty[row] = entry.classification, entry.markSequence
                        end
                    end
                end
            elseif entry.reversibleObservation then
                local row = MarkRow(self.db, entry)
                if row and dirty[row] then
                    row.first = math.min(row.first or timestamp, timestamp)
                    -- A removed lift may have suppressed this later observation.
                    if entry.pocketlessEvidence and not entry.pocketlessObserved
                        and not row.pickpocketable and (row.manualPicks or 0) == 0 then
                        entry.pocketlessObserved = true
                        if not row.pocketless then
                            entry.pocketlessCounted, entry.pocketlessTouch = true, true
                            self.db.totals.pocketless = self.db.totals.pocketless + 1
                        end
                    end
                    if entry.pocketlessTouch then Include(row, timestamp) end
                    if entry.pocketlessObserved and not row.pickpocketable then row.pocketless = true end
                    if entry.markSequence and entry.markSequence > dirty[row] then
                        row.classification, dirty[row] = entry.classification, entry.markSequence
                    end
                end
            end
        end
    end
end
