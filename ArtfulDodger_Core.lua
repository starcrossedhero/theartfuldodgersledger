--==============================================================
--  Addon namespace, shared state, and event dispatch.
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
    History = {
        Reset = "ADL_HISTORY_RESET",
        AttemptRecorded = "ADL_HISTORY_ATTEMPT_RECORDED",
        RecordsDeleted = "ADL_HISTORY_RECORDS_DELETED",
    },
    Loot    = {
        PickRecorded = "ADL_PICK_RECORDED",
        ContainerRecorded = "ADL_CONTAINER_RECORDED",
        MarkClassificationChanged = "ADL_MARK_CLASSIFICATION_CHANGED",
        AttributionChanged = "ADL_ATTRIBUTION_CHANGED",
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
    pickLockSpellID = 1804,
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
ns.IsSecretValue = IsSecretValue
ns.Readable = Readable
ns.ReadableNum = ReadableNum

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

function Addon:UpdateMarkClassification(row, classification, deferNotification)
    if row and Readable(classification) and classification ~= "" and row.classification ~= classification then
        row.classification = classification
        if not deferNotification then self:SendMessage(Events.Loot.MarkClassificationChanged) end
    end
end

function ns.MarkClassification(row)
    if not row then return nil end
    if row.classification then return row.classification end
    local classification
    for value, count in pairs(row.manualClassifications or {}) do
        if count > 0 then
            if classification then return nil end
            classification = value
        end
    end
    return classification
end

function ns.KnownPickpocketable(row)
    return row and (row.pickpocketable or (row.manualPicks or 0) > 0)
end

function Addon:TouchMark(row)
    row.last = time()
    if row.manualTimes then row.manualBaseLast = row.last end
end

function Addon:HasPockets(npcID, diff)
    local row = self.db.npcs[NpcKey(npcID, diff or Difficulty())]
    if ns.KnownPickpocketable(row) then return true end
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

function Addon:SetSpawnState(guid, state, npc, diff)
    SetSpawn(guid, state, npc, diff)
end

function Addon:ResetSpawnStates()
    spawns = {}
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
    local knownPickpocketable = ns.KnownPickpocketable(row)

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

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if (...) ~= Addon.addonName then return end
        Addon:Initialize()
        return
    end
    local traceOK, traceError = pcall(Addon.TraceLootEvent, Addon, event, ...)
    if not traceOK then Addon:Print("loot trace error (" .. event .. "): " .. tostring(traceError)) end
    local fn = Addon[event]
    if fn then
        local ok, err = pcall(fn, Addon, ...)
        if not ok then Addon:Print("error in " .. event .. ": " .. tostring(err)) end
    end
end)
frame:RegisterEvent("ADDON_LOADED")

function Addon:Initialize()
    self:InitializeDatabase()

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
    self:RegisterEvent("LOOT_SLOT_CLEARED")
    self:RegisterEvent("LOOT_CLOSED")
    self:RegisterEvent("UI_ERROR_MESSAGE")
    self:RegisterEvent("PLAYER_ENTERING_WORLD")
    self:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    self:RegisterEvent("UNIT_LOOT")

    if not self.registered.LOOT_READY then self:Print("fast-loot tracking unavailable: LOOT_READY registration failed") end
    if not self.registered.LOOT_SLOT_CLEARED then self:Print("pickpocket loot tracking unavailable: LOOT_SLOT_CLEARED registration failed") end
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

local function ItemQuantity(item)
    return ReadableNum(item.qty) and item.qty > 0 and item.qty or 1
end

local function CompactItemDetails(items)
    local details = {}
    for _, item in ipairs(items or {}) do
        details[#details + 1] = { id = item.id, qty = ItemQuantity(item) }
    end
    return details
end

local function AddItemSample(row, items, onItem)
    row.items = row.items or {}
    row.itemNames = row.itemNames or {}
    row.itemLinks = row.itemLinks or {}
    row.itemQualities = row.itemQualities or {}
    row.itemIcons = row.itemIcons or {}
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
        if ReadableNum(item.quality) then row.itemQualities[item.id] = item.quality end
        if ReadableNum(item.icon) or Readable(item.icon) then row.itemIcons[item.id] = item.icon end
        local firstInSample = not seenItems[item.id]
        if firstInSample then
            row.itemPicks[item.id] = (tonumber(row.itemPicks[item.id]) or 0) + 1
            seenItems[item.id] = true
        end
        if onItem then onItem(item, quantity, firstInSample) end
    end
    return itemCount
end

local function LocationRow(locations, rec)
    local mapID = ReadableNum(rec.mapID) and rec.mapID or 0
    local zone = Readable(rec.zone) and rec.zone or ""
    local subzone = Readable(rec.subzone) and rec.subzone or ""
    local byMap = locations[mapID] or {}
    locations[mapID] = byMap
    local byZone = byMap[zone] or {}
    byMap[zone] = byZone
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

local function RecordLocationPosition(location, rec)
    if ReadableNum(rec.mapX) and ReadableNum(rec.mapY)
        and rec.mapX >= 0 and rec.mapX <= 1 and rec.mapY >= 0 and rec.mapY <= 1 then
        local samples = tonumber(location.positionSamples) or 0
        location.positionX = ((tonumber(location.positionX) or 0) * samples + rec.mapX) / (samples + 1)
        location.positionY = ((tonumber(location.positionY) or 0) * samples + rec.mapY) / (samples + 1)
        location.positionSamples = samples + 1
    end
end

function Addon:RecordContainerLoot(fallbackItemID, worldContainer, inventoryContainer)
    local rec = worldContainer or inventoryContainer or self:ReadContainerLoot(fallbackItemID)
    if not rec then return end

    local itemName, itemLink = rec.name, rec.link
    if not worldContainer and type(ClientCompatibility.getItemInfo) == "function" then
        local ok, name, link = pcall(ClientCompatibility.getItemInfo, rec.id)
        if ok then
            itemName = Readable(name) and name or nil
            itemLink = Readable(link) and link or nil
        end
    end
    rec.name, rec.link = itemName, itemLink

    local key = worldContainer and ("GameObject:" .. rec.id) or rec.id
    local container = self.db.containers[key]
    if not container then
        container = {
            id = rec.id, openings = 0, copper = 0, items = {},
            itemNames = {}, itemLinks = {}, itemPicks = {}, itemSamplePicks = 0,
        }
        self.db.containers[key] = container
    end
    container.name = rec.name or container.name or (worldContainer and ("Lockbox " .. rec.id) or nil)
    container.link = rec.link or container.link
    container.openings = container.openings + 1
    container.copper = container.copper + rec.copper
    container.last = time()
    local itemCount = AddItemSample(container, rec.items)
    if worldContainer and (rec.mapID or rec.zone or rec.subzone) then
        container.locations = container.locations or {}
        local location = LocationRow(container.locations, rec)
        location.picks = location.picks + 1
        location.copper = location.copper + rec.copper
        location.last = container.last
        RecordLocationPosition(location, rec)
        AddItemSample(location, rec.items)
    end
    rec.t, rec.itemsCount = time(), itemCount
    rec.outcome = "Lockbox opened"
    local recent = {
        t = rec.t, name = rec.name or container.name or ("Lockbox " .. rec.id),
        copper = rec.copper, items = itemCount, outcome = rec.outcome,
        itemDetails = CompactItemDetails(rec.items),
    }
    if worldContainer then
        recent.worldObjectID = rec.id
        recent.mapID, recent.zone, recent.subzone = rec.mapID, rec.zone, rec.subzone
        recent.mapX, recent.mapY = rec.mapX, rec.mapY
    else
        recent.containerID = rec.id
    end
    self:RecordRecent(recent)
    rec.historyEntry = recent
    self:SendMessage(Events.Loot.ContainerRecorded, rec)
end

local function MergeContainerSamples(group, entry)
    group.copper = group.copper + (tonumber(entry.copper) or 0)
    group.itemSamplePicks = group.itemSamplePicks + (tonumber(entry.itemSamplePicks) or 0)
    if entry.itemRatesApproximate then group.itemRatesApproximate = true end
    for _, field in ipairs({ "items", "itemPicks" }) do
        for itemID, value in pairs(entry[field] or {}) do
            local id = tonumber(itemID) or itemID
            group[field][id] = (group[field][id] or 0) + (tonumber(value) or 0)
        end
    end
    for _, field in ipairs({ "itemNames", "itemLinks", "itemQualities", "itemIcons" }) do
        for itemID, value in pairs(entry[field] or {}) do
            local id = tonumber(itemID) or itemID
            group[field][id] = group[field][id] or value
        end
    end
end

function Addon:GetContainerGroups()
    local groups, worldByName = {}, {}
    for key, entry in pairs(self.db.containers or {}) do
        if type(entry) == "table" then
            local isWorld = type(key) == "string" and key:match("^GameObject:%d+$")
            local name = entry.name
            if isWorld and type(name) == "string" and name ~= "" then
                local group = worldByName[name]
                if not group then
                    group = {
                        id = entry.id, name = name, groupKey = "world-lockbox:" .. name, world = true,
                        openings = 0, copper = 0, itemSamplePicks = 0,
                        items = {}, itemPicks = {}, itemNames = {}, itemLinks = {},
                        itemQualities = {}, itemIcons = {}, locations = {},
                    }
                    worldByName[name] = group
                    groups[#groups + 1] = group
                end
                group.openings = group.openings + (tonumber(entry.openings) or 0)
                MergeContainerSamples(group, entry)
                for _, zones in pairs(entry.locations or {}) do
                    for _, subzones in pairs(zones) do
                        for _, location in pairs(subzones) do
                            local combined = LocationRow(group.locations, location)
                            combined.kind, combined.boxName = "worldLock", name
                            combined.itemQualities = combined.itemQualities or {}
                            combined.itemIcons = combined.itemIcons or {}
                            combined.picks = combined.picks + (tonumber(location.picks) or 0)
                            combined.last = math.max(combined.last, tonumber(location.last) or 0)
                            MergeContainerSamples(combined, location)
                            local samples = tonumber(location.positionSamples) or 0
                            if samples > 0 and type(location.positionX) == "number"
                                and type(location.positionY) == "number" then
                                local existing = combined.positionSamples or 0
                                combined.positionX = ((combined.positionX or 0) * existing
                                    + location.positionX * samples) / (existing + samples)
                                combined.positionY = ((combined.positionY or 0) * existing
                                    + location.positionY * samples) / (existing + samples)
                                combined.positionSamples = existing + samples
                            end
                        end
                    end
                end
            else
                groups[#groups + 1] = entry
            end
        end
    end
    return groups
end

--========== recording ==========
local function RecordItemLocation(row, item, rec)
    local mapID = ReadableNum(rec.mapID) and rec.mapID or 0
    local zone = Readable(rec.zone) and rec.zone or ""
    local subzone = Readable(rec.subzone) and rec.subzone or ""
    if mapID == 0 and zone == "" and subzone == "" then return end
    row.itemLocations = row.itemLocations or {}
    local byMap = row.itemLocations[item.id] or {}
    row.itemLocations[item.id] = byMap
    local byZone = byMap[mapID] or {}
    byMap[mapID] = byZone
    local subzones = byZone[zone] or {}
    byZone[zone] = subzones
    subzones[subzone] = true
end

function Addon:RecordPick(rec)
    local t = self.db.totals
    t.picks  = t.picks + 1
    t.copper = t.copper + (rec.copper or 0)

    local location = LocationRow(self.db.locations, rec)
    location.picks = location.picks + 1
    location.copper = location.copper + (rec.copper or 0)
    location.last = time()
    RecordLocationPosition(location, rec)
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
        if name and (not row.name or row.name == row.manualFallbackName) then
            row.name, row.manualFallbackName = name, nil
        end
        self:UpdateMarkClassification(row, rec.classification)
        row.pickpocketable = true
        row.pocketless = false
        row.picks  = row.picks + 1
        row.copper = row.copper + (rec.copper or 0)
        self:TouchMark(row)
        AddItemSample(row, rec.items, function(item, _, firstInSample)
            if firstInSample then RecordItemLocation(row, item, rec) end
        end)
    end

    SetSpawn(rec.guid, "robbed", rec.npc, rec.diff)
    local spawn = FindSpawn(rec.guid)
    if spawn then
        spawn.pickedAt, spawn.mapID = GetTime(), rec.mapID
    end

    local recent = {
        t = time(), name = ns.ResolveNPCName(rec.npc, name, row and row.name),
        npc = rec.npc, diff = rec.diff,
        classification = not rec.npc and rec.classification or nil,
        sources = not rec.npc and rec.sources or nil,
        sourcesIncomplete = not rec.npc and rec.sourcesIncomplete or nil,
        mapID = rec.mapID, zone = rec.zone, subzone = rec.subzone,
        mapX = rec.mapX, mapY = rec.mapY,
        copper = rec.copper or 0, items = itemCount, outcome = "Picked",
        itemDetails = CompactItemDetails(rec.items),
    }
    self:RecordRecent(recent)
    rec.historyEntry = recent
    if not rec.npc and rec.sources and #rec.sources == 1 and not rec.sourcesIncomplete then
        local ok, err = self:SetPickAttribution(recent, 1, true)
        if not ok then
            self:Print("automatic loot attribution failed:", err)
        else
            self:Debug("loot source automatically attributed:", recent.npc)
        end
    end

    self:SendMessage(Events.Loot.PickRecorded, rec)
end

local function ChangeManualLocation(row, itemID, entry, delta)
    local mapID = ReadableNum(entry.mapID) and entry.mapID or 0
    local zone = Readable(entry.zone) and entry.zone or ""
    local subzone = Readable(entry.subzone) and entry.subzone or ""
    if mapID == 0 and zone == "" and subzone == "" then return end
    row.manualItemLocations = row.manualItemLocations or {}
    local maps = row.manualItemLocations[itemID] or {}
    row.manualItemLocations[itemID] = maps
    local zones = maps[mapID] or {}
    maps[mapID] = zones
    local subzones = zones[zone] or {}
    zones[zone] = subzones
    local count = (subzones[subzone] or 0) + delta
    subzones[subzone] = count > 0 and count or nil
end

local function ChangeManualSource(row, entry, source, delta)
    row.manualPicks = (row.manualPicks or 0) + delta
    row.picks = row.picks + delta
    row.copper = row.copper + delta * source.copper
    if entry.classification then
        row.manualClassifications = row.manualClassifications or {}
        local count = (row.manualClassifications[entry.classification] or 0) + delta
        row.manualClassifications[entry.classification] = count > 0 and count or nil
    end
    if not row.manualTimes then
        row.manualTimes, row.manualBaseLast = {}, row.last or 0
    end
    local timestamp = entry.t or 0
    local times = (row.manualTimes[timestamp] or 0) + delta
    row.manualTimes[timestamp] = times > 0 and times or nil
    if delta > 0 then
        row.last = math.max(row.last or 0, timestamp)
    elseif timestamp == row.last and times == 0 then
        row.last = row.manualBaseLast
        for recorded in pairs(row.manualTimes) do row.last = math.max(row.last, recorded) end
    end
    if not next(row.manualTimes) then row.manualTimes, row.manualBaseLast = nil, nil end

    if delta > 0 then
        AddItemSample(row, source.items, function(item, _, firstInSample)
            if firstInSample then ChangeManualLocation(row, item.id, entry, 1) end
        end)
    else
        row.itemSamplePicks = row.itemSamplePicks - 1
        local seen = {}
        for _, item in ipairs(source.items) do
            row.items[item.id] = row.items[item.id] - ItemQuantity(item)
            if row.items[item.id] == 0 then row.items[item.id] = nil end
            if not seen[item.id] then
                row.itemPicks[item.id] = row.itemPicks[item.id] - 1
                if row.itemPicks[item.id] == 0 then row.itemPicks[item.id] = nil end
                ChangeManualLocation(row, item.id, entry, -1)
                seen[item.id] = true
            end
        end
    end
end

function Addon:FinalizePickAttribution(entry)
    local source = entry.sources and entry.sources[entry.attributionSource]
    local key = source and NpcKey(source.npc, entry.diff)
    local row = key and self.db.npcs[key]
    local timestamp = entry.t or 0
    local times = row and row.manualTimes and row.manualTimes[timestamp]
    if not times or times <= 0 then
        self:Print("unable to finalize expired loot attribution")
        return
    end
    row.manualBaseLast = math.max(row.manualBaseLast or 0, timestamp)
    row.manualTimes[timestamp] = times > 1 and times - 1 or nil
    if not next(row.manualTimes) then row.manualTimes, row.manualBaseLast = nil, nil end
end

function Addon:SetPickAttribution(entry, sourceIndex, automatic, deferNotification)
    if not self:IsRecent(entry) or type(entry.sources) ~= "table" then
        return false, "This job is no longer available for attribution."
    end
    local source = sourceIndex and entry.sources[sourceIndex]
    if sourceIndex and (not source or entry.sourcesIncomplete) then
        return false, "The loot source details are incomplete."
    end
    if entry.attributionSource == sourceIndex then
        if sourceIndex and entry.attributionAutomatic and not automatic then
            entry.attributionAutomatic = nil
            if not deferNotification then self:SendMessage(Events.Loot.AttributionChanged, entry) end
        end
        return true
    end

    if entry.attributionSource then
        local old = entry.sources[entry.attributionSource]
        local key = old and NpcKey(old.npc, entry.diff)
        local row = key and self.db.npcs[key]
        if not row then return false, "The previous mark record is unavailable." end
        ChangeManualSource(row, entry, old, -1)
        if row.manualPicks == 0 and row.name == row.manualFallbackName then
            row.name, row.manualFallbackName = nil, nil
        end
        if row.manualCreated and row.picks == 0 and not row.pickpocketable
            and not row.pocketless and not row.classification and (row.already or 0) == 0 then
            self.db.npcs[key] = nil
        end
    end
    if source then
        local key = NpcKey(source.npc, entry.diff)
        local existing = self.db.npcs[key]
        local row = self:Row(source.npc, entry.diff)
        if not existing then
            row.manualCreated = true
            row.first = entry.t or row.first
        end
        if not row.name and not (ns.MarkCensus and ns.MarkCensus[source.npc]) then
            row.name = "NPC " .. source.npc
            row.manualFallbackName = row.name
        end
        ChangeManualSource(row, entry, source, 1)
        entry.npc, entry.name = source.npc, ns.ResolveNPCName(source.npc, row.name)
    else
        entry.npc, entry.name = nil, ANONYMOUS_CITIZEN
    end
    entry.attributionSource = sourceIndex
    entry.attributionAutomatic = sourceIndex and automatic or nil
    entry.markItemDetails, entry.markCopper = nil, nil
    ns.LocationMarksGeneration = (ns.LocationMarksGeneration or 0) + 1
    if not deferNotification then self:SendMessage(Events.Loot.AttributionChanged, entry) end
    return true
end

local function CompletePickAttribution(self, entry, deferNotification)
    entry.sources, entry.sourcesIncomplete = nil, nil
    entry.attributionSource, entry.attributionAutomatic = nil, nil
    ns.LocationMarksGeneration = (ns.LocationMarksGeneration or 0) + 1
    if not deferNotification then self:SendMessage(Events.Loot.AttributionChanged, entry) end
    return true
end

function Addon:ConfirmPickAttribution(entry, sourceIndex, deferNotification)
    local ok, err = self:SetPickAttribution(entry, sourceIndex, nil, deferNotification)
    if not ok then return false, err end
    if not sourceIndex then return CompletePickAttribution(self, entry, deferNotification) end

    local source = entry.sources[sourceIndex]
    local row = self.db.npcs[NpcKey(source.npc, entry.diff)]
    local timestamp = entry.t or 0
    if not row or not row.manualTimes or not row.manualTimes[timestamp]
        or (row.manualPicks or 0) <= 0 then
        return false, "The selected loot attribution cannot be finalized."
    end

    ChangeManualSource(row, entry, source, -1)
    row.picks = row.picks + 1
    row.copper = row.copper + source.copper
    row.pickpocketable, row.pocketless = true, false
    row.manualCreated = nil
    row.last = math.max(row.last or 0, timestamp)
    if row.manualTimes then row.manualBaseLast = math.max(row.manualBaseLast or 0, timestamp) end
    if row.manualPicks == 0 then
        row.manualPicks, row.manualClassifications, row.manualItemLocations = nil, nil, nil
    end
    self:UpdateMarkClassification(row, entry.classification, deferNotification)
    AddItemSample(row, source.items, function(item, _, firstInSample)
        if firstInSample then RecordItemLocation(row, item, entry) end
    end)

    entry.markItemDetails, entry.markCopper = CompactItemDetails(source.items), source.copper
    return CompletePickAttribution(self, entry, deferNotification)
end

local function ItemCounts(items)
    if type(items) ~= "table" then return nil end
    local counts, total = {}, 0
    for _, item in ipairs(items) do
        if type(item) ~= "table" or not ReadableNum(item.id) then return nil end
        local quantity = ItemQuantity(item)
        counts[item.id] = (counts[item.id] or 0) + quantity
        total = total + quantity
    end
    return counts, total
end

local function RecordedItems(entry)
    local counts, total = ItemCounts(entry.itemDetails)
    if counts and total == entry.items then return entry.itemDetails end
    if entry.items == 0 then return {} end
    if type(entry.sources) ~= "table" or entry.sourcesIncomplete then return nil end
    local items, copper = {}, 0
    for _, source in ipairs(entry.sources) do
        if not ReadableNum(source.copper) or type(source.items) ~= "table" then return nil end
        copper = copper + source.copper
        for _, item in ipairs(source.items) do items[#items + 1] = item end
    end
    counts, total = ItemCounts(items)
    if counts and total == entry.items and copper == entry.copper then return items end
end

local function SubtractValue(row, key, amount)
    if type(row) ~= "table" or not ReadableNum(row[key]) or not ReadableNum(amount)
        or amount < 0 or row[key] < amount then return false end
    row[key] = row[key] - amount
    return true
end

local function SubtractSample(row, items)
    local counts = ItemCounts(items)
    if not counts or type(row) ~= "table" or not ReadableNum(row.itemSamplePicks)
        or row.itemSamplePicks < 1 then return false end
    for id, quantity in pairs(counts) do
        if not row.items or not ReadableNum(row.items[id]) or row.items[id] < quantity
            or not row.itemPicks or not ReadableNum(row.itemPicks[id]) or row.itemPicks[id] < 1 then
            return false
        end
    end
    row.itemSamplePicks = row.itemSamplePicks - 1
    for id, quantity in pairs(counts) do
        row.items[id] = row.items[id] - quantity
        row.itemPicks[id] = row.itemPicks[id] - 1
        if row.items[id] == 0 then row.items[id] = nil end
        if row.itemPicks[id] == 0 then row.itemPicks[id] = nil end
    end
    return true
end

local function SubtractGlobalItems(db, items)
    local counts = ItemCounts(items)
    if not counts or not ReadableNum(db.itemSamplePicks) or db.itemSamplePicks < 1 then return false end
    for id, quantity in pairs(counts) do
        local item = db.items[id]
        if not item or not ReadableNum(item.count) or item.count < quantity
            or not ReadableNum(item.picks) or item.picks < 1 then return false end
    end
    db.itemSamplePicks = db.itemSamplePicks - 1
    for id, quantity in pairs(counts) do
        local item = db.items[id]
        item.count, item.picks = item.count - quantity, item.picks - 1
        if item.count == 0 and item.picks == 0 then db.items[id] = nil end
    end
    return true
end

local function ExistingLocation(locations, entry)
    local mapID = ReadableNum(entry.mapID) and entry.mapID or 0
    local zone = Readable(entry.zone) and entry.zone or ""
    local subzone = Readable(entry.subzone) and entry.subzone or ""
    local byMap = locations and locations[mapID]
    local byZone = byMap and byMap[zone]
    return byZone and byZone[subzone]
end

local function PruneLocation(locations, entry)
    local mapID = ReadableNum(entry.mapID) and entry.mapID or 0
    local zone = Readable(entry.zone) and entry.zone or ""
    local subzone = Readable(entry.subzone) and entry.subzone or ""
    local byMap = locations and locations[mapID]
    local byZone = byMap and byMap[zone]
    local row = byZone and byZone[subzone]
    if row and row.picks == 0 and row.copper == 0 and row.itemSamplePicks == 0
        and (row.positionSamples or 0) == 0 and not next(row.items or {}) then
        byZone[subzone] = nil
        if not next(byZone) then byMap[zone] = nil end
        if not next(byMap) then locations[mapID] = nil end
    end
end

local function SubtractPosition(row, entry)
    if not ReadableNum(entry.mapX) or not ReadableNum(entry.mapY) then return false end
    local samples = row and row.positionSamples
    if not ReadableNum(samples) or samples < 1
        or not ReadableNum(row.positionX) or not ReadableNum(row.positionY) then return false end
    if samples == 1 then
        row.positionSamples, row.positionX, row.positionY = nil, nil, nil
    else
        row.positionX = (row.positionX * samples - entry.mapX) / (samples - 1)
        row.positionY = (row.positionY * samples - entry.mapY) / (samples - 1)
        row.positionSamples = samples - 1
    end
    return true
end

local function SubtractTake(row, countKey, entry, items)
    local complete = SubtractValue(row, countKey, 1)
    if not SubtractValue(row, "copper", entry.copper) then complete = false end
    if not SubtractSample(row, items) then complete = false end
    return complete
end

local function LatestMayBeDeleted(row, entry)
    return row and ReadableNum(row.last) and row.last <= (entry.t or 0)
end

local function RemovePick(self, entry, items)
    local complete = true
    if entry.attributionSource then
        local ok, err = self:SetPickAttribution(entry, nil, nil, true)
        if not ok then return false, err end
    elseif entry.npc then
        local row = self.db.npcs[NpcKey(entry.npc, entry.diff)]
        local markItems = entry.markItemDetails or items
        local markEntry = { copper = entry.markCopper or entry.copper, t = entry.t }
        if not SubtractTake(row, "picks", markEntry, markItems) then complete = false end
        if row and row.picks == 0 and row.copper == 0 and row.itemSamplePicks == 0
            and (row.already or 0) == 0 and not row.pocketless and not next(row.items or {}) then
            self.db.npcs[NpcKey(entry.npc, entry.diff)] = nil
        elseif row then
            if LatestMayBeDeleted(row, entry) then complete = false end
            for _, item in ipairs(markItems or {}) do
                if not row.items then
                    complete = false
                elseif not row.items[item.id] then
                    if row.itemLocations then row.itemLocations[item.id] = nil end
                    if row.manualItemLocations then row.manualItemLocations[item.id] = nil end
                else
                    complete = false
                end
            end
        end
    end

    if not SubtractValue(self.db.totals, "picks", 1) then complete = false end
    if not SubtractValue(self.db.totals, "copper", entry.copper) then complete = false end
    if not SubtractGlobalItems(self.db, items) then complete = false end
    for _, item in ipairs(items or {}) do
        if LatestMayBeDeleted(self.db.items[item.id], entry) then complete = false end
    end
    local location = ExistingLocation(self.db.locations, entry)
    if not SubtractTake(location, "picks", entry, items) then complete = false end
    if ReadableNum(entry.mapX) and ReadableNum(entry.mapY)
        and not SubtractPosition(location, entry) then complete = false end
    PruneLocation(self.db.locations, entry)
    if LatestMayBeDeleted(ExistingLocation(self.db.locations, entry), entry) then complete = false end
    return true, complete
end

local function RemoveContainer(self, entry, items)
    local key = entry.worldObjectID and ("GameObject:" .. entry.worldObjectID) or entry.containerID
    local container = key and self.db.containers[key]
    local complete = SubtractTake(container, "openings", entry, items)
    if entry.worldObjectID then
        local location = container and ExistingLocation(container.locations, entry)
        if not SubtractTake(location, "picks", entry, items) then complete = false end
        if ReadableNum(entry.mapX) and ReadableNum(entry.mapY) then
            if not SubtractPosition(location, entry) then complete = false end
        elseif location and (location.positionSamples or 0) > 0 and not entry.itemDetails then
            complete = false
        end
        if container then PruneLocation(container.locations, entry) end
        if container and LatestMayBeDeleted(ExistingLocation(container.locations, entry), entry) then
            complete = false
        end
    end
    if container and container.openings == 0 and container.copper == 0 and container.itemSamplePicks == 0
        and not next(container.items or {}) and not next(container.locations or {}) then
        self.db.containers[key] = nil
    elseif LatestMayBeDeleted(container, entry) then
        complete = false
    end
    return true, complete
end

function Addon:DeleteRecent(selected)
    local recent, kept, deleted, incomplete = self.db.recent, {}, 0, 0
    for index = 1, #recent do
        local entry = self:GetRecent(index)
        local removed, complete = false, false
        if selected[entry] then
            local items = RecordedItems(entry)
            if entry.containerID or entry.worldObjectID or entry.outcome == "Lockbox opened" then
                removed, complete = RemoveContainer(self, entry, items)
            elseif entry.outcome == "Picked" or entry.outcome == nil then
                removed, complete = RemovePick(self, entry, items)
            else
                removed = true
            end
            if removed then
                deleted = deleted + 1
                if complete ~= true then incomplete = incomplete + 1 end
                if ns.Stats then ns.Stats:RemoveRecent(entry) end
            else
                self:Print("unable to delete record:", complete)
            end
        end
        if not removed then kept[#kept + 1] = entry end
    end
    self.db.recent, self.db.recentStart = kept, 1
    self.recentIndexSource, self.recentIndex = nil, nil
    if deleted > 0 then
        ns.LocationMarksGeneration = (ns.LocationMarksGeneration or 0) + 1
        self:SendMessage(Events.History.RecordsDeleted)
    end
    return deleted, incomplete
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
    self.inspectEnabled = false
    if not quiet then self:Print("inspection disabled") end
end

