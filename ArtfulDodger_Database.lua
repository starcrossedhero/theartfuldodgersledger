local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ClientCompatibility = ns.ClientCompatibility

local DB_VERSION = 7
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
            tooltip = true, tooltipCopper = true, tooltipItems = true, worldMap = false,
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

    self.db.settings = self.db.settings or {}
    if self.db.settings.debug == nil then self.db.settings.debug = false end
    if self.db.settings.tooltip == nil then self.db.settings.tooltip = true end
    if self.db.settings.allCreatureTypes == nil then self.db.settings.allCreatureTypes = false end
    if self.db.settings.lockboxOpener == nil then self.db.settings.lockboxOpener = true end
    if type(self.db.settings.lockboxOpenerPosition) ~= "table" then
        self.db.settings.lockboxOpenerPosition = { x = 0, y = 0 }
    end
    if type(self.db.settings.lockboxOpenerPosition.x) ~= "number" then
        self.db.settings.lockboxOpenerPosition.x = 0
    end
    if type(self.db.settings.lockboxOpenerPosition.y) ~= "number" then
        self.db.settings.lockboxOpenerPosition.y = 0
    end
    if self.db.settings.targetBadge == nil then self.db.settings.targetBadge = true end
    if self.db.settings.nameplateBadge == nil then self.db.settings.nameplateBadge = true end
    if self.db.settings.targetBadgePosition == nil then self.db.settings.targetBadgePosition = "AUTO" end
    if self.db.settings.nameplateBadgePosition == nil then self.db.settings.nameplateBadgePosition = "AUTO" end
    if self.db.settings.targetBadgeIconSize == nil then self.db.settings.targetBadgeIconSize = 16 end
    if self.db.settings.targetBadgePadding == nil then self.db.settings.targetBadgePadding = -20 end
    if self.db.settings.nameplateBadgeIconSize == nil then self.db.settings.nameplateBadgeIconSize = 16 end
    if self.db.settings.nameplateBadgePadding == nil then self.db.settings.nameplateBadgePadding = -5 end
    if self.db.settings.targetBadgeHorizontalOffset == nil then self.db.settings.targetBadgeHorizontalOffset = 0 end
    if self.db.settings.nameplateBadgeHorizontalOffset == nil then self.db.settings.nameplateBadgeHorizontalOffset = 0 end
    if self.db.settings.tooltipCopper == nil then self.db.settings.tooltipCopper = true end
    if self.db.settings.tooltipItems == nil then self.db.settings.tooltipItems = true end
    if self.db.settings.targetBadgeVerticalOffset == nil then self.db.settings.targetBadgeVerticalOffset = 0 end
    if self.db.settings.nameplateBadgeVerticalOffset == nil then self.db.settings.nameplateBadgeVerticalOffset = 0 end
    if self.db.settings.worldMap == nil then self.db.settings.worldMap = false end
    self.db.locations = self.db.locations or {}
    self.db.items = self.db.items or {}
    self.db.containers = self.db.containers or {}
    self.db.recentStart = self.db.recentStart or 1
end
