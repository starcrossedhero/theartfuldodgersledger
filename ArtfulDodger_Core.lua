--==============================================================
--  Namespace, database, detection. Replaces AceAddon/AceEvent/
--  AceDB and the dead COMBAT_LOG_EVENT_UNFILTERED trigger.
--==============================================================
local addonName, ns = ...

if ns.devBlocked then return end
if select(3, UnitClass("player")) ~= 4 then return end   -- rogues only

local Addon = {}
ns.Addon = Addon
Addon.addonName = addonName
Addon.isDev = addonName == "TheArtfulDodgersLedgerDev"
Addon.title = "The Artful Dodger's Ledger" .. (Addon.isDev and " [DEV]" or "")
Addon.databaseName = Addon.isDev and "ArtfulDodgerDevDB" or "ArtfulDodgerDB"
local getAddOnMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or rawget(_G, "GetAddOnMetadata")
Addon.version = (getAddOnMetadata and getAddOnMetadata(addonName, "Version")) or "unknown"
if Addon.version:match("^@project%-version@$") then Addon.version = "development" end
Addon.prefix = Addon.isDev and "|cffff9900ADL DEV|r " or "|cff69ccf0ADL|r "

function Addon:Print(...)
    local p = {}
    for i = 1, select("#", ...) do p[i] = tostring((select(i, ...))) end
    print(self.prefix .. table.concat(p, " "))
end

function Addon:Debug(...)
    if not (self.db and self.db.settings and self.db.settings.debug) then return end
    self:Print("|cffffd100[debug]|r", ...)
end

--========== message bus (replaces AceEvent) ==========
local Events = {
    UI      = { Toggle = "ADL_UI_TOGGLE" },
    Session = { Reset  = "ADL_SESSION_RESET" },
    History = { Reset  = "ADL_HISTORY_RESET", AttemptRecorded = "ADL_HISTORY_ATTEMPT_RECORDED" },
    Loot    = {
        PickRecorded = "ADL_PICK_RECORDED",
        ContainerRecorded = "ADL_CONTAINER_RECORDED",
    },
}
ns.Events = Events

ns.Voice = {
    lifted = "pockets lifted",
    gains = "ill-gotten gains",
    purse = "typical purse",
    knownMark = "Known mark",
    likelyMark = "Likely mark",
    noPockets = "No pockets",
    emptied = "Lifted",
    possibleTake = "Possible take",
}

local bus = {}

function Addon:RegisterMessage(msg, target, method)
    bus[msg] = bus[msg] or {}
    bus[msg][#bus[msg] + 1] = { target = target or self, method = method }
end

function Addon:SendMessage(msg, ...)
    local list = bus[msg]
    if not list then return end
    for i = 1, #list do
        local listener = list[i]
        local fn = listener.target[listener.method]
        if fn then
            local ok, err = pcall(fn, listener.target, ...)
            if not ok and not listener.errorReported then
                listener.errorReported = true
                self:Print("message listener error (" .. tostring(msg) .. "/"
                    .. tostring(listener.method) .. "): " .. tostring(err))
            end
        end
    end
end

--========== client compatibility ==========
local _, buildNumber, _, interfaceVersion = GetBuildInfo()
local ClientCompatibility = {
    buildNumber = buildNumber,
    interfaceVersion = interfaceVersion,
    projectID = WOW_PROJECT_ID or 0,
    pickpocketSpellID = 921,
    alreadyPickedMessage = _G.ERR_ALREADY_PICKPOCKETED,
    noPocketsMessage = _G.SPELL_FAILED_TARGET_NO_POCKETS,
    getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo,
    getItemIDByGUID = C_Item and C_Item.GetItemIDByGUID,
    getBestMapForUnit = C_Map and C_Map.GetBestMapForUnit,
    getPlayerMapPosition = C_Map and C_Map.GetPlayerMapPosition,
}
ns.ClientCompatibility = ClientCompatibility

local secretValueCheck = _G.issecretvalue
local function IsSecretValue(v)
    if type(secretValueCheck) ~= "function" then return false end
    local ok, secret = pcall(secretValueCheck, v)
    return ok and secret == true
end

local function Readable(v)    return type(v) == "string" and not IsSecretValue(v) end
local function ReadableNum(v) return type(v) == "number" and not IsSecretValue(v) end
ns.Readable = Readable

local ANONYMOUS_CITIZEN = "Anonymous Citizen"
local MarkCensus = ns.MarkCensus or {}

-- Names in order of trust; the catalog only fills gaps.
function ns.ResolveNPCName(npcID, ...)
    for i = 1, select("#", ...) do
        local name = (select(i, ...))
        if Readable(name) and name ~= "" and name ~= ANONYMOUS_CITIZEN then return name end
    end
    return type(npcID) == "number" and MarkCensus[npcID] or ANONYMOUS_CITIZEN
end

local function Difficulty() return select(3, GetInstanceInfo()) or 0 end
Addon.Difficulty = Difficulty

local function NpcID(guid)   -- Creature-0-3020-2444-142988-190962-... -> 190962
    if not Readable(guid) then return nil end
    local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)")
        or guid:match("^Vehicle%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return tonumber(id)
end
Addon.NpcID = NpcID

local function NpcKey(npcID, diff)
    if not npcID then return nil end
    return npcID .. ":" .. tostring(diff or 0)
end
Addon.NpcKey = NpcKey

function ns.CoinsText(copper)
    local c = math.floor((copper or 0) + 0.5)
    local g, s, p = math.floor(c / 10000), math.floor((c % 10000) / 100), c % 100
    if g > 0 then return ("%dg %ds %dc"):format(g, s, p) end
    if s > 0 then return ("%ds %dc"):format(s, p) end
    return ("%dc"):format(p)
end

function ns.Coins(copper)
    local c = math.floor((copper or 0) + 0.5)
    local currencyInfo = C_CurrencyInfo
    if currencyInfo and type(currencyInfo.GetCoinTextureString) == "function" then
        return currencyInfo.GetCoinTextureString(c, 12)
    end
    return ns.CoinsText(c)
end

--========== failure taxonomy (verified enUS 12.1.5) ==========
local REASON_OF = {}
for _, name in ipairs({
    "TARGET_NO_POCKETS", "OUT_OF_RANGE", "NOT_IN_CONTROL", "ONLY_STEALTHED",
    "AFFECTING_COMBAT", "INTERRUPTED_COMBAT", "CANT_STEALTH", "BAD_TARGETS",
    "BAD_IMPLICIT_TARGETS", "TARGET_FRIENDLY", "TARGET_IS_PLAYER",
    "TARGETS_DEAD", "TARGET_NOT_LOOTED",
}) do
    local s = _G["SPELL_FAILED_" .. name]
    if type(s) == "string" then
        REASON_OF[s] = (REASON_OF[s] and false) or name
    end
end

--========== database ==========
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

function Addon:Row(npcID, diff)
    local k = NpcKey(npcID, diff)
    if not k then return nil end
    local row = self.db.npcs[k]
    if not row then
        row = { npc = npcID, diff = diff or 0, picks = 0, already = 0,
            pocketless = false, pickpocketable = false, copper = 0,
            items = {}, first = time(), last = 0 }
        self.db.npcs[k] = row
    end
    return row
end

function Addon:HasPockets(npcID, diff)
    local row = self.db.npcs[NpcKey(npcID, diff or Difficulty())]
    if row and row.pickpocketable then return true end
    return not (row and row.pocketless)
end

Addon.POCKET_REFRESH_SECONDS = 7 * 60

function Addon:GetPocketRefreshSeconds(npcID, diff, mapID)
    return self.POCKET_REFRESH_SECONDS
end

--========== runtime spawn state: array, never keyed by GUID ==========
local MAX_SPAWNS = 200
local spawns = {}

local function FindSpawn(guid)
    if not Readable(guid) then return nil end
    for i = 1, #spawns do
        if spawns[i].guid == guid then return spawns[i] end
    end
end

local function SetSpawn(guid, state, npc, diff)
    if not Readable(guid) then return end
    local s = FindSpawn(guid)
    if not s then
        if #spawns >= MAX_SPAWNS then table.remove(spawns, 1) end
        s = { guid = guid }
        spawns[#spawns + 1] = s
    end
    s.state, s.npc, s.diff, s.at = state or s.state, npc or s.npc, diff or s.diff, GetTime()
end

function Addon:GetSpawnState(guid)
    local s = FindSpawn(guid)
    if s and s.state then return s.state end
    local npc = NpcID(guid)
    local row = npc and self.db.npcs[NpcKey(npc, Difficulty())]
    if row and row.pocketless then return "pocketless" end
end

local function UnitBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or type(value) ~= "boolean" or IsSecretValue(value) then return nil end
    return value
end
ns.UnitBool = UnitBool

local function IsNPCUnit(unit)
    return type(unit) == "string"
        and UnitBool(UnitExists, unit) == true
        and UnitBool(UnitIsPlayer, unit) == false
        and UnitBool(UnitPlayerControlled, unit) == false
end

-- Only filters unknown NPCs to limit false positives; known and catalogued NPCs bypass it.
local LIKELY_POCKET_CREATURE_TYPES = {
    [3] = true, -- Demon
    [6] = true, -- Undead
    [7] = true, -- Humanoid
}

local function IsPickpocketCandidate(unit)
    if not IsNPCUnit(unit) or type(UnitCreatureType) ~= "function" then
        return false
    end

    local ok, _, creatureTypeID = pcall(UnitCreatureType, unit)
    return ok and ReadableNum(creatureTypeID)
        and LIKELY_POCKET_CREATURE_TYPES[creatureTypeID] == true
end

local function UnitNameIfReadable(unit)
    if type(UnitName) ~= "function" then return nil end
    local ok, name = pcall(UnitName, unit)
    if ok and Readable(name) and name ~= "" then return name end
end

function Addon:GetPickpocketState(unit, guid)
    if not Readable(guid) and type(unit) == "string" and type(UnitGUID) == "function" then
        local ok, value = pcall(UnitGUID, unit)
        if ok and Readable(value) then guid = value end
    end

    local npc = NpcID(guid)
    if not npc then return nil end

    local state = self:GetSpawnState(guid)
    if state == "robbed" then
        local spawn = FindSpawn(guid)
        if not (spawn and ReadableNum(spawn.pickedAt)) then return "robbed" end
        local duration = self:GetPocketRefreshSeconds(spawn.npc, spawn.diff, spawn.mapID)
        local remaining = duration - (GetTime() - spawn.pickedAt)
        if remaining > 0 then return "cooldown", remaining, duration end
    end
    if state == "pocketless" or not self:HasPockets(npc, Difficulty()) then
        return IsPickpocketCandidate(unit) and "pocketless" or nil
    end
    local row = self.db.npcs[NpcKey(npc, Difficulty())]
    local knownPickpocketable = row and row.pickpocketable

    if not IsNPCUnit(unit)
        or UnitBool(UnitIsDeadOrGhost, unit) ~= false
        or UnitBool(UnitCanAttack, "player", unit) ~= true
        or (not knownPickpocketable and MarkCensus[npc] == nil
            and not self.db.settings.allCreatureTypes and not IsPickpocketCandidate(unit)) then
        return nil
    end
    return "likely", nil, nil, knownPickpocketable == true
end

--========== event plumbing ==========
local frame = CreateFrame("Frame")
Addon.registered = {}

function Addon:RegisterEvent(event, unit)
    if self.registered[event] then return end
    local ok
    if unit then ok = pcall(frame.RegisterUnitEvent, frame, event, unit)
    else         ok = pcall(frame.RegisterEvent,     frame, event) end
    self.registered[event] = ok or nil
end
Addon.RegisterUnitEvent = Addon.RegisterEvent

local function TraceValue(value)
    if IsSecretValue(value) then return "<secret>" end
    local valueType = type(value)
    if valueType == "nil" then return "nil" end
    if valueType == "string" or valueType == "number" or valueType == "boolean" then
        return tostring(value)
    end
    return "<" .. valueType .. ">"
end

local function TraceUnit(unit)
    local guidOK, guid = pcall(UnitGUID, unit)
    local nameOK, name = pcall(UnitName, unit)
    return unit .. "GUID=" .. (guidOK and TraceValue(guid) or "<error:" .. TraceValue(guid) .. ">")
        .. " " .. unit .. "Name=" .. (nameOK and TraceValue(name) or "<error:" .. TraceValue(name) .. ">")
end

local function TraceLootEvent(event, ...)
    if not (Addon.db and Addon.db.settings and Addon.db.settings.debug) then return end
    local isCastSent = event == "UNIT_SPELLCAST_SENT"
    local isCastResult = event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_FAILED"
        or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_INTERRUPTED"
    if isCastSent or isCastResult then
        local spellID
        if isCastSent then spellID = select(4, ...) else spellID = select(3, ...) end
        if ReadableNum(spellID) and spellID ~= ClientCompatibility.pickpocketSpellID then return end
    elseif event ~= "UNIT_LOOT" and event ~= "LOOT_READY" and event ~= "LOOT_OPENED"
        and event ~= "LOOT_CLOSED" and event ~= "UI_ERROR_MESSAGE" then
        return
    end

    local pending = Addon.pending
    local timestamp = ("t=%.3f"):format(GetTime())
    local parts = {
        timestamp, event,
        "pending=" .. tostring(pending ~= nil),
        "age=" .. (pending and ("%.3f"):format(GetTime() - pending.at) or "nil"),
        "pendingGUID=" .. TraceValue(pending and pending.guid),
        "pendingNPC=" .. TraceValue(pending and pending.npc),
    }
    local castDetails
    if isCastSent then
        local unit, target, castGUID, spellID = ...
        castDetails = {
            "unit=" .. TraceValue(unit), "castTarget=" .. TraceValue(target),
            "castGUID=" .. TraceValue(castGUID), "spellID=" .. TraceValue(spellID),
        }
    elseif isCastResult then
        local unit, castGUID, spellID = ...
        castDetails = {
            "unit=" .. TraceValue(unit), "castGUID=" .. TraceValue(castGUID),
            "spellID=" .. TraceValue(spellID),
        }
    elseif event == "UNIT_LOOT" then
        local guid, hasLoot = ...
        parts[#parts + 1] = "guid=" .. TraceValue(guid)
        parts[#parts + 1] = "hasLoot=" .. TraceValue(hasLoot)
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
        local autoLoot, isFromItem = ...
        parts[#parts + 1] = "autoLoot=" .. TraceValue(autoLoot)
        if event == "LOOT_OPENED" then
            parts[#parts + 1] = "isFromItem=" .. TraceValue(isFromItem)
        end
        local count = GetNumLootItems()
        parts[#parts + 1] = "slots=" .. TraceValue(count)
        if ReadableNum(count) then
            for slot = 1, count do
                local sources = { GetLootSourceInfo(slot) }
                local guids = {}
                for source = 1, #sources, 2 do
                    guids[#guids + 1] = TraceValue(sources[source])
                end
                parts[#parts + 1] = "slot" .. slot .. "Sources=" .. table.concat(guids, ",")
            end
        end
    elseif event == "UI_ERROR_MESSAGE" then
        local errType, message = ...
        parts[#parts + 1] = "errorType=" .. TraceValue(errType)
        parts[#parts + 1] = "message=" .. TraceValue(message)
    end
    Addon:Debug(table.concat(parts, " "))
    if castDetails then Addon:Debug(timestamp, event, table.concat(castDetails, " ")) end
    if isCastSent or isCastResult or event == "LOOT_READY" or event == "UI_ERROR_MESSAGE" then
        Addon:Debug(timestamp, event, TraceUnit("target"))
        Addon:Debug(timestamp, event, TraceUnit("mouseover"))
    end
end

local function TraceLootDecision(...)
    if not (Addon.db and Addon.db.settings and Addon.db.settings.debug) then return end
    local ok, err = pcall(Addon.Debug, Addon, ("t=%.3f"):format(GetTime()), ...)
    if not ok then Addon:Print("loot decision trace error: " .. tostring(err)) end
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if (...) ~= Addon.addonName then return end
        Addon:Initialize()
        return
    end
    local traceOK, traceError = pcall(TraceLootEvent, event, ...)
    if not traceOK then Addon:Print("loot trace error (" .. event .. "): " .. tostring(traceError)) end
    local fn = Addon[event]
    if fn then
        local ok, err = pcall(fn, Addon, ...)
        if not ok then Addon:Print("error in " .. event .. ": " .. tostring(err)) end
    end
end)
frame:RegisterEvent("ADDON_LOADED")

function Addon:Initialize()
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

    if ns.Stats  then ns.Stats:Init()  end
    if ns.UI     then ns.UI:Init()     end
    if ns.Map    then ns.Map:Init()    end
    if ns.Commands then ns.Commands:Init() end
    if ns.Badges then ns.Badges:Init() end
    if ns.Opener then ns.Opener:Init() end
    if ns.Options then ns.Options:Init() end

    self:Enable()
end

function Addon:Enable()
    self:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_FAILED_QUIET", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
    self:RegisterEvent("LOOT_READY")
    self:RegisterEvent("LOOT_OPENED")
    self:RegisterEvent("LOOT_CLOSED")
    self:RegisterEvent("UI_ERROR_MESSAGE")
    self:RegisterEvent("PLAYER_ENTERING_WORLD")
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self:RegisterEvent("UNIT_LOOT")

    if not self.registered.LOOT_READY then self:Print("fast-loot tracking unavailable: LOOT_READY registration failed") end
    if not self.registered.LOOT_CLOSED then self:Print("pickpocket cleanup unavailable: LOOT_CLOSED registration failed") end
    self:Debug(self.version, "build " .. tostring(ClientCompatibility.buildNumber),
        "interface " .. tostring(ClientCompatibility.interfaceVersion),
        "pickpocket=" .. ClientCompatibility.pickpocketSpellID,
        "noPocketsMessage=" .. tostring(ClientCompatibility.noPocketsMessage ~= nil),
        "alreadyPickedMessage=" .. tostring(ClientCompatibility.alreadyPickedMessage ~= nil))
    for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
        "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED" }) do
        if not self.registered[event] then self:Debug("spellcast event unavailable:", event) end
    end
end

--========== detection ==========
local ATTEMPT_TIMEOUT = 6
local ERROR_TIMEOUT = 3

local function ClearAttempt(self)
    self.pending, self.sentCast, self.lastUnitLoot = nil, nil, nil
end

local function RecentAttempt(rec, timeout)
    if not rec then return false end
    local age = GetTime() - rec.at
    return age >= 0 and age <= timeout
end

local function ExpireAttempt(self, field, rec)
    C_Timer.After(ATTEMPT_TIMEOUT + 0.1, function()
        if self[field] == rec and not RecentAttempt(rec, ATTEMPT_TIMEOUT) then
            self[field] = nil
            if field == "pending" then self.lastUnitLoot = nil end
            TraceLootDecision(field .. " attempt expired")
        end
    end)
end

function Addon:PLAYER_ENTERING_WORLD()
    spawns = {}
    ClearAttempt(self)
end

function Addon:ZONE_CHANGED_NEW_AREA()
    ClearAttempt(self)
end

local function LocationText(fn)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn)
    if ok and Readable(value) and value ~= "" then return value end
end

local function InstanceName()
    if type(GetInstanceInfo) ~= "function" then return nil end
    local ok, name, instanceType = pcall(GetInstanceInfo)
    if ok and Readable(name) and name ~= "" and Readable(instanceType)
        and (instanceType == "party" or instanceType == "raid") then
        return name
    end
end

local function PlayerLocation()
    local mapID
    if type(ClientCompatibility.getBestMapForUnit) == "function" then
        local ok, value = pcall(ClientCompatibility.getBestMapForUnit, "player")
        if ok and ReadableNum(value) then mapID = value end
    end

    local zone = LocationText(GetRealZoneText) or LocationText(GetZoneText)
    local subzone = LocationText(GetSubZoneText)
    local instanceName = InstanceName()
    if instanceName then
        if subzone == zone then subzone = nil end
        zone = instanceName
    end

    local mapX, mapY
    if mapID and type(ClientCompatibility.getPlayerMapPosition) == "function" then
        local ok, position = pcall(ClientCompatibility.getPlayerMapPosition, mapID, "player")
        if ok and position and type(position.GetXY) == "function" then
            local fine, x, y = pcall(position.GetXY, position)
            if fine and ReadableNum(x) and ReadableNum(y)
                and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
                mapX, mapY = x, y
            end
        end
    end
    return mapID, zone, subzone, mapX, mapY
end

local function SnapshotUnit(unit)
    local ok, guid = pcall(UnitGUID, unit)
    if not ok then
        Addon:Debug("unit identity unavailable:", unit, TraceValue(guid))
        return { unit = unit }
    end
    local restricted = IsSecretValue(guid)
    local check = C_Secrets and C_Secrets.ShouldUnitIdentityBeSecret
    if not restricted and UnitBool(UnitExists, unit) == true and type(check) == "function" then
        local checked, value = pcall(check, unit)
        if not checked then
            Addon:Debug("unit restriction check failed:", unit, TraceValue(value))
        elseif type(value) == "boolean" and not IsSecretValue(value) then
            restricted = value
        end
    end
    return {
        unit = unit,
        guid = Readable(guid) and NpcID(guid) and guid or nil,
        name = UnitNameIfReadable(unit),
        dead = UnitBool(UnitIsDeadOrGhost, unit),
        restricted = restricted,
    }
end

local function CaptureCandidates(targetName)
    local candidates, restricted, restrictedDead = {}, false, false
    for _, unit in ipairs({ "target", "mouseover" }) do
        local candidate = SnapshotUnit(unit)
        local nameMatches = not targetName or candidate.name == targetName
        if candidate.restricted and (nameMatches or not candidate.name) then
            restricted = true
            if candidate.dead == true then restrictedDead = true end
        end
        if nameMatches and candidate.guid and candidate.dead ~= true then
            local duplicate = false
            for _, existing in ipairs(candidates) do
                if existing.guid == candidate.guid then duplicate = true; break end
            end
            if not duplicate then candidates[#candidates + 1] = candidate end
        end
    end
    return candidates, restricted, restrictedDead
end

local function CastGUIDMatches(expected, actual)
    return Readable(expected) and Readable(actual) and expected == actual
end

function Addon:UNIT_SPELLCAST_SENT(unit, target, castGUID, spellID)
    if not ReadableNum(spellID) or spellID ~= ClientCompatibility.pickpocketSpellID then return end
    ClearAttempt(self)
    local targetName = Readable(target) and target ~= "" and target or nil
    local candidates, restricted, restrictedDead = CaptureCandidates(targetName)
    local rec = {
        at = GetTime(), castGUID = Readable(castGUID) and castGUID or nil,
        candidates = candidates, restricted = restricted, restrictedDead = restrictedDead, diff = Difficulty(),
    }
    self.sentCast = rec
    ExpireAttempt(self, "sentCast", rec)
    TraceLootDecision("pickpocket cast sent:", #candidates, "candidates",
        "restricted=" .. tostring(restricted))
end

function Addon:UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)
    if not ReadableNum(spellID) then return end
    if spellID ~= ClientCompatibility.pickpocketSpellID then return end
    self.db.totals.casts = self.db.totals.casts + 1

    local sent = self.sentCast
    local candidates, restricted, restrictedDead
    if RecentAttempt(sent, ATTEMPT_TIMEOUT) and Readable(sent.castGUID)
        and Readable(castGUID) and sent.castGUID ~= castGUID then
        TraceLootDecision("pickpocket success ignored: cast GUID mismatch")
        ClearAttempt(self)
        return
    end
    if RecentAttempt(sent, ATTEMPT_TIMEOUT) and sent.failed then
        TraceLootDecision("pickpocket success ignored: cast already failed")
        ClearAttempt(self)
        return
    end
    if RecentAttempt(sent, ATTEMPT_TIMEOUT) and CastGUIDMatches(sent.castGUID, castGUID) then
        candidates, restricted, restrictedDead = sent.candidates, sent.restricted, sent.restrictedDead
    else
        candidates, restricted, restrictedDead = CaptureCandidates(nil)
    end
    ClearAttempt(self)
    local mapID, zone, subzone, mapX, mapY = PlayerLocation()
    local rec = {
        castGUID = Readable(castGUID) and castGUID or nil,
        candidates = candidates, restricted = restricted, restrictedDead = restrictedDead, diff = Difficulty(),
        mapID = mapID, zone = zone, subzone = subzone,
        mapX = mapX, mapY = mapY,
        at = GetTime(), copper = 0, items = {},
    }
    if #candidates == 1 then
        rec.guid, rec.name = candidates[1].guid, candidates[1].name
        rec.npc = NpcID(rec.guid)
    end
    self.pending = rec
    ExpireAttempt(self, "pending", rec)
    if self.db.settings.debug then
        TraceLootDecision("cast pending", "guid=" .. TraceValue(rec.guid),
            "npc=" .. TraceValue(rec.npc), "candidates=" .. #candidates,
            "restricted=" .. tostring(restricted))
    end
end

local function MarkCastFailed(self, castGUID, spellID)
    if not ReadableNum(spellID) or spellID ~= ClientCompatibility.pickpocketSpellID then return end
    local rec = self.pending or self.sentCast
    if rec and (not Readable(rec.castGUID) or not Readable(castGUID)
        or CastGUIDMatches(rec.castGUID, castGUID)) then
        rec.failed = true
        TraceLootDecision("pickpocket cast failed")
    end
end

function Addon:UNIT_SPELLCAST_FAILED(unit, castGUID, spellID)
    MarkCastFailed(self, castGUID, spellID)
end
Addon.UNIT_SPELLCAST_FAILED_QUIET = Addon.UNIT_SPELLCAST_FAILED
Addon.UNIT_SPELLCAST_INTERRUPTED = Addon.UNIT_SPELLCAST_FAILED

function Addon:UNIT_LOOT(guid, hasLoot)
    local guidReadable = Readable(guid)
    local pending = self.pending
    local age = pending and (GetTime() - pending.at)

    if guidReadable and age and age >= 0 and age <= ATTEMPT_TIMEOUT and not pending.failed then
        self.lastUnitLoot = { guid = guid, at = GetTime() }
        TraceLootDecision("UNIT_LOOT stored")
    else
        TraceLootDecision("UNIT_LOOT ignored: no recent pending cast or unreadable GUID")
    end
end

local function ReadLootWindow()
    local rec = { copper = 0, items = {} }
    for slot = 1, (GetNumLootItems() or 0) do
        local _, name, quantity, _, _, _, _, _, _, isCoin = GetLootSlotInfo(slot)
        local moneyType = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or 2
        if type(GetLootSlotType) == "function" and GetLootSlotType(slot) == moneyType then
            isCoin = true
        end
        if isCoin then
            local sources = { GetLootSourceInfo(slot) }
            for source = 2, #sources, 2 do
                local amount = sources[source]
                if ReadableNum(amount) then rec.copper = rec.copper + amount end
            end
        else
            local link = GetLootSlotLink(slot)
            local itemID = Readable(link) and tonumber(link:match("item:(%d+)")) or nil
            if itemID then
                rec.items[#rec.items + 1] = {
                    id = itemID,
                    qty = ReadableNum(quantity) and quantity or 1,
                    name = Readable(name) and name or (Readable(link) and link:match("%[(.-)%]")),
                    link = Readable(link) and link or nil,
                }
                Addon:ResolvePrice(itemID)
            end
        end
    end
    return rec
end

local function LootSourceMatches(guid)
    if not Readable(guid) then return nil end
    local foundReadableSource, matches = false, false
    for slot = 1, (GetNumLootItems() or 0) do
        local sources = { GetLootSourceInfo(slot) }
        for source = 1, #sources, 2 do
            local sourceGUID = sources[source]
            if Readable(sourceGUID) then
                foundReadableSource = true
                if sourceGUID ~= guid then return false end
                matches = true
            end
        end
    end
    if matches then return true end
    if foundReadableSource then return false end
end

local function LootHasNonCreatureSource()
    for slot = 1, (GetNumLootItems() or 0) do
        local sources = { GetLootSourceInfo(slot) }
        for source = 1, #sources, 2 do
            local guid = sources[source]
            if Readable(guid) and not NpcID(guid) then return true end
        end
    end
    return false
end

local function CurrentDeathState(guid)
    local alive = false
    for _, unit in ipairs({ "target", "mouseover" }) do
        local ok, currentGUID = pcall(UnitGUID, unit)
        if ok and Readable(currentGUID) and currentGUID == guid then
            local dead = UnitBool(UnitIsDeadOrGhost, unit)
            if dead == true then return true end
            if dead == false then alive = true end
        end
    end
    if alive then return false end
end

local function RestrictedUnitIsDead()
    for _, unit in ipairs({ "target", "mouseover" }) do
        local candidate = SnapshotUnit(unit)
        if candidate.restricted and candidate.dead == true then return true end
    end
    return false
end

local function RecordPendingPick(self, rec, event)
    ClearAttempt(self)
    self:RecordPick(rec)
    if self.db.settings.debug then
        TraceLootDecision("pick recorded from " .. event, "guid=" .. TraceValue(rec.guid),
            "npc=" .. TraceValue(rec.npc), "copper=" .. TraceValue(rec.copper),
            "items=" .. #rec.items)
    end
end

local function HandlePickLoot(self, event)
    local rec = self.pending
    if not rec then return end
    if not RecentAttempt(rec, ATTEMPT_TIMEOUT) then
        TraceLootDecision(event .. " ignored: pending pick expired")
        ClearAttempt(self)
        return
    end
    if rec.failed then
        TraceLootDecision(event .. " ignored: pickpocket cast failed")
        return
    end

    local container = self.pendingContainerOpen
    if container and GetTime() - container.at <= 5 and container.itemID then
        TraceLootDecision(event .. " ignored: pending container")
        ClearAttempt(self)
        return
    end
    local slotCount = GetNumLootItems()
    if not ReadableNum(slotCount) or slotCount <= 0 then
        TraceLootDecision(event .. " ignored: no readable loot slots")
        return
    end
    if LootHasNonCreatureSource() then
        TraceLootDecision(event .. " ignored: non-creature loot source")
        ClearAttempt(self)
        return
    end

    if #rec.candidates == 1 then
        local candidate = rec.candidates[1]
        local sourceMatches = LootSourceMatches(candidate.guid)
        local dead = CurrentDeathState(candidate.guid)
        local unitLoot = self.lastUnitLoot
        local unitLootMatches = not unitLoot or unitLoot.guid == candidate.guid
        if self.db.settings.debug then
            TraceLootDecision(event .. " attribution",
                "sourceGUID=" .. TraceValue(candidate.guid),
                "sourceMatch=" .. TraceValue(sourceMatches),
                "dead=" .. TraceValue(dead), "unitLootMatch=" .. tostring(unitLootMatches))
        end
        if sourceMatches == true and dead == false and unitLootMatches then
            local loot = ReadLootWindow()
            rec.guid, rec.npc, rec.name = candidate.guid, NpcID(candidate.guid), candidate.name
            rec.copper, rec.items = loot.copper, loot.items
            RecordPendingPick(self, rec, event)
            return
        end
        if sourceMatches == false or dead == true or not unitLootMatches then
            TraceLootDecision(event .. " ignored: conflicting source or dead candidate")
            ClearAttempt(self)
            return
        end
    end

    if rec.restricted and #rec.candidates == 0 then
        if rec.restrictedDead or RestrictedUnitIsDead() then
            TraceLootDecision(event .. " ignored: restricted unit is dead")
            return
        end
        for slot = 1, slotCount do
            local sources = { GetLootSourceInfo(slot) }
            for source = 1, #sources, 2 do
                local guid = sources[source]
                if Readable(guid) and CurrentDeathState(guid) == true then
                    TraceLootDecision(event .. " ignored: loot source is dead")
                    return
                end
            end
        end
        local loot = ReadLootWindow()
        rec.guid, rec.npc, rec.name = nil, nil, nil
        rec.copper, rec.items = loot.copper, loot.items
        TraceLootDecision(event .. ": recording anonymously with restricted identity")
        RecordPendingPick(self, rec, event)
        return
    end
    TraceLootDecision(event .. " ignored: identity or live source is ambiguous")
end

function Addon:LOOT_READY()
    HandlePickLoot(self, "LOOT_READY")
end

function Addon:LOOT_OPENED(autoLoot, isFromItem)
    local pending = self.pendingContainerOpen
    local pendingItemID = pending and GetTime() - pending.at <= 5 and pending.itemID
    self.pendingContainerOpen = nil
    if isFromItem or pendingItemID then
        TraceLootDecision("LOOT_OPENED: container; pending pick cleared")
        self:RecordContainerLoot(pendingItemID)
        ClearAttempt(self)
        return
    end
    HandlePickLoot(self, "LOOT_OPENED")
end

function Addon:LOOT_CLOSED()
    if self.pending then
        TraceLootDecision("LOOT_CLOSED: unresolved pick discarded")
        ClearAttempt(self)
    end
end

local function ContainerIDFromGUID(guid)
    local getItemID = ClientCompatibility.getItemIDByGUID
    if not Readable(guid) or type(getItemID) ~= "function" then return nil end
    local ok, itemID = pcall(getItemID, guid)
    if ok and ReadableNum(itemID) and ns.ContainerItemIDs[itemID] then return itemID end
end

local function LootFromOpenWindow(fallbackItemID)
    local containerID
    for slot = 1, (GetNumLootItems() or 0) do
        local sources = { GetLootSourceInfo(slot) }
        for source = 1, #sources, 2 do
            containerID = ContainerIDFromGUID(sources[source])
            if containerID then break end
        end
        if containerID then break end
    end
    if not containerID and ns.ContainerItemIDs[fallbackItemID] then
        containerID = fallbackItemID
    end
    if not containerID then return nil end

    local rec = ReadLootWindow()
    rec.id = containerID
    return rec
end

local function ItemQuantity(item)
    return ReadableNum(item.qty) and item.qty > 0 and item.qty or 1
end

local function AddItemSample(row, items, onItem)
    row.items = row.items or {}
    row.itemNames = row.itemNames or {}
    row.itemLinks = row.itemLinks or {}
    row.itemPicks = row.itemPicks or {}
    row.itemSamplePicks = (tonumber(row.itemSamplePicks) or 0) + 1

    local seenItems = {}
    local itemCount = 0
    for _, item in ipairs(items or {}) do
        local quantity = ItemQuantity(item)
        itemCount = itemCount + quantity
        row.items[item.id] = (tonumber(row.items[item.id]) or 0) + quantity
        if item.name then row.itemNames[item.id] = item.name end
        if item.link then row.itemLinks[item.id] = item.link end
        local firstInSample = not seenItems[item.id]
        if firstInSample then
            row.itemPicks[item.id] = (tonumber(row.itemPicks[item.id]) or 0) + 1
            seenItems[item.id] = true
        end
        if onItem then onItem(item, quantity, firstInSample) end
    end
    return itemCount
end

function Addon:RecordContainerLoot(fallbackItemID)
    local rec = LootFromOpenWindow(fallbackItemID)
    if not rec then return end

    local itemName, itemLink
    if type(ClientCompatibility.getItemInfo) == "function" then
        local ok, name, link = pcall(ClientCompatibility.getItemInfo, rec.id)
        if ok then
            itemName = Readable(name) and name or nil
            itemLink = Readable(link) and link or nil
        end
    end
    rec.name, rec.link = itemName, itemLink

    local container = self.db.containers[rec.id]
    if not container then
        container = {
            id = rec.id, openings = 0, copper = 0, items = {},
            itemNames = {}, itemLinks = {}, itemPicks = {}, itemSamplePicks = 0,
        }
        self.db.containers[rec.id] = container
    end
    container.name = rec.name or container.name
    container.link = rec.link or container.link
    container.openings = container.openings + 1
    container.copper = container.copper + rec.copper
    container.last = time()
    local itemCount = AddItemSample(container, rec.items)
    rec.t, rec.itemsCount = time(), itemCount
    rec.outcome = "Lockbox opened"
    self.db.recent[#self.db.recent + 1] = {
        t = rec.t, name = rec.name or ("Lockbox " .. rec.id), containerID = rec.id,
        copper = rec.copper, items = itemCount, outcome = rec.outcome,
    }
    while #self.db.recent > 50 do table.remove(self.db.recent, 1) end
    self:SendMessage(Events.Loot.ContainerRecorded, rec)
end

function Addon:UI_ERROR_MESSAGE(errType, message)
    if not Readable(message) then return end

    local already = ClientCompatibility.alreadyPickedMessage
        and message == ClientCompatibility.alreadyPickedMessage
    local reason = REASON_OF[message]
    if not already and not reason then return end

    local rec = self.pending or self.sentCast
    if not RecentAttempt(rec, ERROR_TIMEOUT) then
        TraceLootDecision("UI_ERROR_MESSAGE ignored: no recent pickpocket attempt")
        return
    end
    local candidate = #rec.candidates == 1 and rec.candidates[1] or nil
    local g = candidate and candidate.guid
    local npc = g and NpcID(g)

    if already then
        TraceLootDecision("UI_ERROR_MESSAGE: already picked; attempt cleared")
        if g then SetSpawn(g, "robbed", npc, rec.diff) end
        local row = self:Row(npc, rec.diff)
        if row then row.already = row.already + 1; row.last = time() end
        self.db.totals.already = self.db.totals.already + 1
        ClearAttempt(self)
        return
    end

    TraceLootDecision("UI_ERROR_MESSAGE:", reason, "; attempt cleared")

    if reason == "TARGET_NO_POCKETS" then
        if npc then
            local row = self:Row(npc, rec.diff)
            if row and not row.pickpocketable then
                if not row.pocketless then
                    row.pocketless = true; row.last = time()
                    self.db.totals.pocketless = self.db.totals.pocketless + 1
                end
                SetSpawn(g, "pocketless", npc, rec.diff)
            end
        end
        local mapID, zone, subzone = rec.mapID, rec.zone, rec.subzone
        if not mapID and not zone and not subzone then
            mapID, zone, subzone = PlayerLocation()
        end
        local row = npc and self.db.npcs[NpcKey(npc, rec.diff)]
        local name = ns.ResolveNPCName(npc, candidate and candidate.name, row and row.name)
        local entry = {
            t = time(), name = name, npc = npc,
            diff = rec.diff,
            mapID = mapID, zone = zone, subzone = subzone,
            copper = 0, items = 0, outcome = "No pockets",
        }
        self.db.recent[#self.db.recent + 1] = entry
        while #self.db.recent > 50 do table.remove(self.db.recent, 1) end
        self:SendMessage(Events.History.AttemptRecorded, entry)
    end

    ClearAttempt(self)
end

--========== recording ==========
local function LocationRow(rec)
    local locations = Addon.db.locations
    local mapID = ReadableNum(rec.mapID) and rec.mapID or 0
    local zone = Readable(rec.zone) and rec.zone or ""
    local subzone = Readable(rec.subzone) and rec.subzone or ""

    local byMap = locations[mapID]
    if not byMap then
        byMap = {}
        locations[mapID] = byMap
    end
    local byZone = byMap[zone]
    if not byZone then
        byZone = {}
        byMap[zone] = byZone
    end
    local row = byZone[subzone]
    if not row then
        row = {
            mapID = mapID > 0 and mapID or nil,
            zone = zone ~= "" and zone or nil,
            subzone = subzone ~= "" and subzone or nil,
            picks = 0, copper = 0, items = {}, itemNames = {}, itemLinks = {},
            itemPicks = {}, itemSamplePicks = 0, last = 0,
        }
        byZone[subzone] = row
    end
    return row
end

function Addon:RecordPick(rec)
    local t = self.db.totals
    t.picks  = t.picks + 1
    t.copper = t.copper + (rec.copper or 0)

    local location = LocationRow(rec)
    location.picks = location.picks + 1
    location.copper = location.copper + (rec.copper or 0)
    location.last = time()
    if ReadableNum(rec.mapX) and ReadableNum(rec.mapY)
        and rec.mapX >= 0 and rec.mapX <= 1 and rec.mapY >= 0 and rec.mapY <= 1 then
        local samples = tonumber(location.positionSamples) or 0
        location.positionX = ((tonumber(location.positionX) or 0) * samples + rec.mapX) / (samples + 1)
        location.positionY = ((tonumber(location.positionY) or 0) * samples + rec.mapY) / (samples + 1)
        location.positionSamples = samples + 1
    end
    self.db.itemSamplePicks = (self.db.itemSamplePicks or 0) + 1
    local itemCount = AddItemSample(location, rec.items, function(it, quantity, firstInSample)
        local item = self.db.items[it.id]
        if not item then
            item = { id = it.id, name = it.name, link = it.link, count = 0, picks = 0, last = 0 }
            self.db.items[it.id] = item
        end
        item.name = it.name or item.name
        item.link = it.link or item.link
        item.count = item.count + quantity
        if firstInSample then
            item.picks = (item.picks or 0) + 1
        end
        item.last = time()
    end)

    local name = Readable(rec.name) and rec.name or nil
    local row = self:Row(rec.npc, rec.diff)
    if row then
        row.name   = row.name or name
        row.pickpocketable = true
        row.pocketless = false
        row.picks  = row.picks + 1
        row.copper = row.copper + (rec.copper or 0)
        row.last   = time()
        AddItemSample(row, rec.items)
    end

    SetSpawn(rec.guid, "robbed", rec.npc, rec.diff)
    local spawn = FindSpawn(rec.guid)
    if spawn then
        spawn.pickedAt, spawn.mapID = GetTime(), rec.mapID
    end

    self.db.recent[#self.db.recent + 1] = {
        t = time(), name = ns.ResolveNPCName(rec.npc, name, row and row.name),
        npc = rec.npc, diff = rec.diff,
        mapID = rec.mapID, zone = rec.zone, subzone = rec.subzone,
        copper = rec.copper or 0, items = itemCount, outcome = "Picked",
    }
    while #self.db.recent > 50 do table.remove(self.db.recent, 1) end

    self:SendMessage(Events.Loot.PickRecorded, rec)
end

function Addon:ResolvePrice(itemID)
    if self.db.prices[itemID] then return end
    if not (Item and Item.CreateFromItemID) then return end
    local item = Item:CreateFromItemID(itemID)
    if not item then return end
    item:ContinueOnItemLoad(function()
        -- C_Item.GetItemInfo returns 18 ordered values; sellPrice is #11.
        local get = ClientCompatibility.getItemInfo
        if type(get) ~= "function" then return end
        local ok, price = pcall(function() return select(11, get(itemID)) end)
        if ok and type(price) == "number" and price > 0 then
            Addon.db.prices[itemID] = price
        end
    end)
end

--========== diagnostics ==========
function Addon:StartInspect()
    local db = self.db
    if not db then self:Print("not initialised yet"); return end

    local rows, npcLootRows, locationLootRows, itemRows = 0, 0, 0, 0
    for _ in pairs(db.npcs) do rows = rows + 1 end
    for _, row in pairs(db.npcs) do
        if type(row.items) == "table" and next(row.items) then
            npcLootRows = npcLootRows + 1
        end
    end
    for _ in pairs(db.items or {}) do itemRows = itemRows + 1 end
    for _, zones in pairs(db.locations or {}) do
        if type(zones) == "table" then
            for _, subzones in pairs(zones) do
                if type(subzones) == "table" then
                    for _, location in pairs(subzones) do
                        if type(location) == "table" and type(location.items) == "table"
                            and next(location.items) then
                            locationLootRows = locationLootRows + 1
                        end
                    end
                end
            end
        end
    end

    local lines = {
        "db=true",
        "tooltipSetting=" .. tostring(db.settings and db.settings.tooltip),
        "hooked=" .. tostring(self.tooltipHooked),
        "spawns=" .. #spawns, "npcRows=" .. rows,
        "npcLootRows=" .. npcLootRows, "locationLootRows=" .. locationLootRows,
        "itemRows=" .. itemRows,
    }
    local guid = UnitGUID("target")
    lines[#lines + 1] = "target=" .. tostring(UnitName("target"))
        .. " npc=" .. tostring(NpcID(guid)) .. " diff=" .. Difficulty()
        .. " state=" .. tostring(guid and self:GetSpawnState(guid))
    for i = 1, #spawns do
        local spawn = spawns[i]
        lines[#lines + 1] = "spawn" .. i .. " " .. (spawn.state or "?")
            .. " " .. tostring(spawn.npc) .. " " .. (spawn.guid or ""):sub(-10)
    end

    self.inspectEnabled, self.inspectCount, self.tipErrored = true, 0, nil
    if ns.UI then ns.UI:ShowInspectText(table.concat(lines, "\n")) end
    self:Print("inspection enabled; hover units to record (/adl inspect off or Exit Inspect to stop)")
end

function Addon:StopInspect(quiet)
    local wasEnabled = self.inspectEnabled
    self.inspectEnabled = false
    if wasEnabled and not quiet then self:Print("inspection disabled") end
end

