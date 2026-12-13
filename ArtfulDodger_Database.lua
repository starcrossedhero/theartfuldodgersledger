local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ClientCompatibility = ns.ClientCompatibility

local DB_VERSION = 4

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
        containers = {}, -- [container itemID] = aggregate
        itemSamplePicks = 0,
        recent   = {},   -- ring buffer, 50
        prices   = {},   -- [itemID] = sellPrice
    }
end

function Addon:InitializeDatabase()
    local db = _G[self.databaseName]
    if type(db) == "table" and db.version == 1 then
        db.version = 2
        db.containers = {}
    end
    if type(db) == "table" and db.version == 2 then
        db.version = 3
    end
    if type(db) == "table" and db.version == 3 then
        local totals = db.totals
        if type(totals) == "table" then
            totals.pocketless = tonumber(totals.pocketless) or tonumber(totals.barren) or 0
            totals.barren = nil
        end
        for _, row in pairs(db.npcs or {}) do
            if type(row) == "table" then
                if row.pocketless == nil then row.pocketless = row.barren end
                row.barren = nil
            end
        end
        db.version = DB_VERSION
    end
    if type(db) ~= "table" or db.version ~= DB_VERSION then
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
    if type(self.db.itemSamplePicks) ~= "number" then
        self.db.itemSamplePicks = 0
        for _, item in pairs(self.db.items) do
            if type(item) == "table" then item.picks = 0 end
        end
    end

    if not next(self.db.items) then
        for _, creature in pairs(self.db.npcs or {}) do
            for itemKey, count in pairs(creature.items or {}) do
                local itemID, quantity = tonumber(itemKey), tonumber(count)
                if itemID and quantity and quantity > 0 then
                    local item = self.db.items[itemID]
                    if not item then
                        item = { id = itemID, count = 0, picks = 0, last = 0 }
                        self.db.items[itemID] = item
                    end
                    item.count = item.count + quantity
                    local names, links = creature.itemNames or {}, creature.itemLinks or {}
                    local link = links[itemKey] or links[itemID]
                    item.name = item.name or names[itemKey] or names[itemID]
                        or (type(link) == "string" and link:match("%[(.-)%]"))
                    item.link = item.link or link
                end
            end
        end
    end
    for _, item in pairs(self.db.items) do
        if type(item) == "table" and (type(item.picks) ~= "number" or item.picks < 0) then
            item.picks = 0
        end
    end

    if self.db.dropRateVersion ~= 1 then
        local creatureHits = {}
        local creaturePicks = 0
        for _, creature in pairs(self.db.npcs or {}) do
            local picks = tonumber(creature.picks) or 0
            creaturePicks = creaturePicks + picks
            creature.itemSamplePicks = picks
            creature.itemPicks = creature.itemPicks or {}
            creature.itemRatesApproximate = true
            for itemKey, count in pairs(creature.items or {}) do
                local itemID, quantity = tonumber(itemKey) or itemKey, tonumber(count)
                if quantity and quantity > 0 then
                    local hits = tonumber(creature.itemPicks[itemID] or creature.itemPicks[itemKey]) or 0
                    hits = math.max(hits, 1)
                    creature.itemPicks[itemID] = hits
                    creatureHits[itemID] = (creatureHits[itemID] or 0) + hits
                end
            end
        end

        for _, zones in pairs(self.db.locations or {}) do
            if type(zones) == "table" then
                for _, subzones in pairs(zones) do
                    if type(subzones) == "table" then
                        for _, location in pairs(subzones) do
                            if type(location) == "table" then
                                location.itemSamplePicks = tonumber(location.picks) or 0
                                location.itemPicks = location.itemPicks or {}
                                location.itemRatesApproximate = true
                                for itemKey, count in pairs(location.items or {}) do
                                    local itemID, quantity = tonumber(itemKey) or itemKey, tonumber(count)
                                    if quantity and quantity > 0 then
                                        local hits = tonumber(location.itemPicks[itemID]
                                            or location.itemPicks[itemKey]) or 0
                                        location.itemPicks[itemID] = math.max(hits, 1)
                                        if not creatureHits[itemID] then creatureHits[itemID] = 1 end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        for itemKey, item in pairs(self.db.items) do
            if type(item) == "table" then
                local itemID = tonumber(itemKey) or item.id or itemKey
                item.picks = math.max(tonumber(item.picks) or 0, creatureHits[itemID] or 0)
                item.dropRateApproximate = true
            end
        end
        self.db.itemSamplePicks = math.max(tonumber(self.db.totals.picks) or 0, creaturePicks)
        self.db.dropRateVersion = 1
    end

    -- pocket availability is learned per build and may change with patches
    if self.db.build ~= ClientCompatibility.buildNumber then
        for _, row in pairs(self.db.npcs) do
            row.pocketless = false
            row.pickpocketable = false
        end
        self.db.build = ClientCompatibility.buildNumber
    end
end
