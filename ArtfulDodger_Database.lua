local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ClientCompatibility = ns.ClientCompatibility

local DB_VERSION = 8
local MIN_DB_VERSION = 4
local RECENT_LIMIT = 10000

local MIGRATIONS = {
    -- Existing aggregates already include every legacy record.
    [5] = function() end,
    [6] = function(db)
        for _, entry in ipairs(db.recent or {}) do
            if type(entry) == "table"
                and (entry.containerID or entry.worldObjectID or entry.outcome == "Lockbox opened") then
                entry.outcome = "Cracked"
            end
        end
    end,
    [7] = function(db)
        for _, entry in ipairs(db.recent or {}) do
            if type(entry) == "table" then
                if entry.recordType == ns.HistoryRecordTypes.Lockbox
                    or entry.containerID or entry.worldObjectID
                    or entry.outcome == "Lockbox opened" or entry.outcome == "Cracked"
                    or entry.outcome == ns.HistoryOutcomes.LockboxOpened then
                    entry.recordType = ns.HistoryRecordTypes.Lockbox
                    entry.outcome = ns.HistoryOutcomes.LockboxOpened
                else
                    entry.recordType = ns.HistoryRecordTypes.Mark
                    if entry.outcome == "Picked" or entry.outcome == nil then
                        entry.outcome = ns.HistoryOutcomes.Picked
                    elseif entry.outcome == "No pockets" then
                        entry.outcome = ns.HistoryOutcomes.NoPockets
                    end
                end
            end
        end
    end,
    [8] = function(db)
        local settings = db.settings
        if not settings then return end
        if settings.worldMapHaunts == nil then settings.worldMapHaunts = settings.worldMap end
        if settings.worldMapMarks == nil then settings.worldMapMarks = settings.worldMapHaunts end
        settings.worldMap = nil
        settings.worldMapNPCs = nil
        settings.worldMapAggregateZoom = nil
        settings.worldMapLocationZoom = nil
    end,
}

local function MigrateDatabase(db)
    if db.version > DB_VERSION then
        error(("Database version %s is newer than supported version %d"):format(db.version, DB_VERSION))
    end
    if db.version % 1 ~= 0 then
        error(("Invalid database version: %s"):format(db.version))
    end

    while db.version < DB_VERSION do
        local targetVersion = db.version + 1
        local migrate = MIGRATIONS[targetVersion]
        assert(migrate, "Missing database migration to version " .. targetVersion)
        migrate(db)
        db.version = targetVersion
    end
end

local function NewDB()
    return {
        version  = DB_VERSION,
        build    = ClientCompatibility.buildNumber,
        settings = {
            debug = false,
            tooltip = true, tooltipCopper = true, tooltipItems = true, worldMapHaunts = true, worldMapMarks = true,
            worldMapHauntZoom = 2, worldMapMarkZoom = 2,
            minimapMarks = true,
            lockboxOpener = true, lockboxOpenerPosition = { x = 0, y = 0 },
            targetBadge = true, nameplateBadge = true,
            allCreatureTypes = false,
            targetBadgePosition = "AUTO", nameplateBadgePosition = "AUTO",
            targetBadgeIconSize = 16, targetBadgePadding = -20,
            nameplateBadgeIconSize = 16, nameplateBadgePadding = -5,
            targetBadgeHorizontalOffset = 0, nameplateBadgeHorizontalOffset = 0,
            targetBadgeVerticalOffset = 0, nameplateBadgeVerticalOffset = 0,
        },
        totals   = { casts = 0, picks = 0, already = 0, pocketless = 0, copper = 0 },
        npcs     = {},   -- ["<npcID>:<difficulty>"] = row
        locations = {},  -- [mapID][zone][subzone] = aggregate
        items    = {},   -- [itemID] = aggregate
        containers = {}, -- [container itemID or "GameObject:<id>"] = aggregate
        itemSamplePicks = 0,
        recent   = {},
        recentStart = 1,
        prices   = {},   -- [itemID] = sellPrice
    }
end

function Addon:GetRecent(index)
    local recent = self.db.recent
    -- Logical indices run oldest to newest, even after the full buffer wraps.
    return recent[((self.db.recentStart - 1 + index - 1) % #recent) + 1]
end

function Addon:IsRecent(entry)
    local recent = self.db.recent
    if self.recentIndexSource ~= recent then
        self.recentIndexSource, self.recentIndex = recent, {}
        for _, record in ipairs(recent) do self.recentIndex[record] = true end
    end
    return self.recentIndex[entry] == true
end

function Addon:RecordRecent(entry)
    local db, recent = self.db, self.db.recent
    if #recent < RECENT_LIMIT then
        recent[#recent + 1] = entry
    else
        local expired = recent[db.recentStart]
        if expired.attributionSource then self:FinalizePickAttribution(expired) end
        self:FoldHistory(expired)
        self:FoldSpawnHistory(expired)
        if self.recentIndexSource == recent then self.recentIndex[expired] = nil end
        recent[db.recentStart] = entry
        db.recentStart = db.recentStart % RECENT_LIMIT + 1
    end
    if self.recentIndexSource == recent then self.recentIndex[entry] = true end
end

function Addon:InitializeSettings()
    self.db.settings = self.db.settings or {}
    local settings = self.db.settings
    if settings.debug == nil then settings.debug = false end
    if settings.tooltip == nil then settings.tooltip = true end
    if settings.allCreatureTypes == nil then settings.allCreatureTypes = false end
    if settings.lockboxOpener == nil then settings.lockboxOpener = true end
    if type(settings.lockboxOpenerPosition) ~= "table" then
        settings.lockboxOpenerPosition = { x = 0, y = 0 }
    end
    if type(settings.lockboxOpenerPosition.x) ~= "number" then
        settings.lockboxOpenerPosition.x = 0
    end
    if type(settings.lockboxOpenerPosition.y) ~= "number" then
        settings.lockboxOpenerPosition.y = 0
    end
    if settings.targetBadge == nil then settings.targetBadge = true end
    if settings.nameplateBadge == nil then settings.nameplateBadge = true end
    if settings.targetBadgePosition == nil then settings.targetBadgePosition = "AUTO" end
    if settings.nameplateBadgePosition == nil then settings.nameplateBadgePosition = "AUTO" end
    if settings.targetBadgeIconSize == nil then settings.targetBadgeIconSize = 16 end
    if settings.targetBadgePadding == nil then settings.targetBadgePadding = -20 end
    if settings.nameplateBadgeIconSize == nil then settings.nameplateBadgeIconSize = 16 end
    if settings.nameplateBadgePadding == nil then settings.nameplateBadgePadding = -5 end
    if settings.targetBadgeHorizontalOffset == nil then settings.targetBadgeHorizontalOffset = 0 end
    if settings.nameplateBadgeHorizontalOffset == nil then settings.nameplateBadgeHorizontalOffset = 0 end
    if settings.tooltipCopper == nil then settings.tooltipCopper = true end
    if settings.tooltipItems == nil then settings.tooltipItems = true end
    if settings.targetBadgeVerticalOffset == nil then settings.targetBadgeVerticalOffset = 0 end
    if settings.nameplateBadgeVerticalOffset == nil then settings.nameplateBadgeVerticalOffset = 0 end
    if settings.worldMapHaunts == nil then settings.worldMapHaunts = false end
    if settings.worldMapMarks == nil then settings.worldMapMarks = false end
    if settings.worldMapHauntZoom == nil then settings.worldMapHauntZoom = 2 end
    if settings.worldMapMarkZoom == nil then settings.worldMapMarkZoom = 2 end
    if settings.minimapMarks == nil then settings.minimapMarks = true end
end

function Addon:InitializeDatabase()
    local db = _G[self.databaseName]
    if type(db) == "table" and type(db.version) == "number" and db.version >= MIN_DB_VERSION then
        MigrateDatabase(db)
    else
        if type(db) == "table" and next(db) ~= nil then
            self:Print("discarding database from an older schema")
        end
        db = NewDB()
        _G[self.databaseName] = db
    end
    self.db = db

    self:InitializeSettings()
    self.db.locations = self.db.locations or {}
    self.db.items = self.db.items or {}
    self.db.containers = self.db.containers or {}
    self.db.recentStart = self.db.recentStart or 1
end
