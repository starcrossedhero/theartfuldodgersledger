local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ClientCompatibility = ns.ClientCompatibility
local Events = ns.Events
local PickpocketStates = ns.PickpocketStates
local IsSecretValue = ns.IsSecretValue
local Readable = ns.Readable
local ReadableNum = ns.ReadableNum
local UnitBool = ns.UnitBool
local Difficulty = Addon.Difficulty
local NpcID = Addon.NpcID
local NpcKey = Addon.NpcKey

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

local function UnitNameIfReadable(unit)
    if type(UnitName) ~= "function" then return nil end
    local ok, name = pcall(UnitName, unit)
    if ok and Readable(name) and name ~= "" then return name end
end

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

function Addon:TraceLootEvent(event, ...)
    if not (Addon.db and Addon.db.settings and Addon.db.settings.debug) then return end
    local isCastSent = event == "UNIT_SPELLCAST_SENT"
    local isCastResult = event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_FAILED"
        or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_INTERRUPTED"
    if isCastSent or isCastResult then
        local spellID
        if isCastSent then spellID = select(4, ...) else spellID = select(3, ...) end
        if not ReadableNum(spellID) or (spellID ~= ClientCompatibility.pickpocketSpellID
            and spellID ~= ClientCompatibility.pickLockSpellID) then return end
    elseif event ~= "UNIT_LOOT" and event ~= "LOOT_READY" and event ~= "LOOT_OPENED"
        and event ~= "LOOT_SLOT_CLEARED"
        and event ~= "LOOT_CLOSED" and event ~= "UI_ERROR_MESSAGE" then
        return
    end

    local pending = Addon.pending
    local worldLock = Addon.pendingWorldLock
    local container = Addon.pendingContainerOpen
    local timestamp = ("t=%.3f"):format(GetTime())
    local parts = {
        timestamp, event,
        "pending=" .. tostring(pending ~= nil),
        "age=" .. (pending and ("%.3f"):format(GetTime() - pending.at) or "nil"),
        "pendingGUID=" .. TraceValue(pending and pending.guid),
        "pendingNPC=" .. TraceValue(pending and pending.npc),
        "worldLock=" .. tostring(worldLock ~= nil),
        "worldLockAge=" .. (worldLock and ("%.3f"):format(GetTime() - worldLock.at) or "nil"),
        "worldLockSucceeded=" .. TraceValue(worldLock and worldLock.succeeded),
        "worldLockTarget=" .. TraceValue(worldLock and worldLock.name),
        "worldLockCastGUID=" .. TraceValue(worldLock and worldLock.castGUID),
        "worldLockLootCaptured=" .. tostring(worldLock and worldLock.loot ~= nil),
        "worldLockObjectID=" .. TraceValue(worldLock and worldLock.loot and worldLock.loot.id),
        "containerItemID=" .. TraceValue(container and container.itemID),
        "containerAge=" .. (container and ("%.3f"):format(GetTime() - container.at) or "nil"),
        "containerRecorded=" .. tostring(Addon.activeContainerLoot == true),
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
                local sourceDetails = {}
                for source = 1, #sources, 2 do
                    local guid = sources[source]
                    local objectID = Readable(guid)
                        and guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
                    sourceDetails[#sourceDetails + 1] = TraceValue(guid)
                        .. "->" .. (objectID or "not-gameobject")
                end
                parts[#parts + 1] = "slot" .. slot .. "Sources=" .. table.concat(sourceDetails, ",")
            end
        end
    elseif event == "LOOT_SLOT_CLEARED" then
        parts[#parts + 1] = "slot=" .. TraceValue((...))
    elseif event == "UI_ERROR_MESSAGE" then
        local errType, message = ...
        parts[#parts + 1] = "errorType=" .. TraceValue(errType)
        parts[#parts + 1] = "message=" .. TraceValue(message)
    end
    Addon:Debug(table.concat(parts, " "))
    if castDetails then Addon:Debug(timestamp, event, table.concat(castDetails, " ")) end
    if isCastSent or isCastResult or event == "LOOT_READY" or event == "LOOT_OPENED"
        or event == "UI_ERROR_MESSAGE" then
        Addon:Debug(timestamp, event, TraceUnit("target"))
        Addon:Debug(timestamp, event, TraceUnit("mouseover"))
    end
end

local function TraceLootDecision(...)
    if not (Addon.db and Addon.db.settings and Addon.db.settings.debug) then return end
    local ok, err = pcall(Addon.Debug, Addon, ("t=%.3f"):format(GetTime()), ...)
    if not ok then Addon:Print("loot decision trace error: " .. tostring(err)) end
end

--========== detection ==========
local ATTEMPT_TIMEOUT = 6
local LOCK_CAST_TIMEOUT = 30
local ERROR_TIMEOUT = 3

local function ClearAttempt(self)
    self.pending, self.sentCast, self.lastUnitLoot = nil, nil, nil
end

local function RecentAttempt(rec, timeout)
    if not rec then return false end
    local age = GetTime() - rec.at
    return age >= 0 and age <= timeout
end

local function ExpireAttempt(self, field, rec, timeout)
    timeout = timeout or ATTEMPT_TIMEOUT
    C_Timer.After(timeout + 0.1, function()
        if self[field] == rec and not rec.lootSlots and not RecentAttempt(rec, timeout) then
            if field == "pendingWorldLock" then
                TraceLootDecision("Pick Lock tracking expired",
                    "target=" .. TraceValue(rec.name), "castGUID=" .. TraceValue(rec.castGUID),
                    "succeeded=" .. tostring(rec.succeeded),
                    "lootCaptured=" .. tostring(rec.loot ~= nil),
                    "objectID=" .. TraceValue(rec.loot and rec.loot.id))
            end
            self[field] = nil
            if field == "pending" then self.lastUnitLoot = nil end
            TraceLootDecision(field .. " attempt expired")
        end
    end)
end

function Addon:PLAYER_ENTERING_WORLD()
    self:ResetSpawnStates()
    ClearAttempt(self)
    self.pendingWorldLock = nil
    self.pendingContainerOpen, self.activeContainerLoot = nil, nil
end

function Addon:ZONE_CHANGED_NEW_AREA()
    ClearAttempt(self)
    self.pendingWorldLock = nil
    self.pendingContainerOpen, self.activeContainerLoot = nil, nil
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

local function DiagnosticValue(value)
    if IsSecretValue(value) then return "<secret>" end
    if type(value) == "string" then return ("%q"):format(value) end
    return TraceValue(value)
end

function Addon:GetLocationDiagnostics()
    local mapID, zone, subzone, mapX, mapY = PlayerLocation()
    local areaID = "unavailable"
    local getAreaID = rawget(_G, "GetAreaID")
    if type(getAreaID) == "function" then
        local ok, value = pcall(getAreaID)
        areaID = ok and DiagnosticValue(value) or "<error:" .. DiagnosticValue(value) .. ">"
    end

    local mapName, parentMapID, mapType = "unavailable", "unavailable", "unavailable"
    local getMapInfo = C_Map and C_Map.GetMapInfo
    local getMapInfoAtPosition = C_Map and C_Map.GetMapInfoAtPosition
    if mapID and type(getMapInfo) == "function" then
        local ok, info = pcall(getMapInfo, mapID)
        if ok and type(info) == "table" then
            mapName = info.name or "unavailable"
            parentMapID = info.parentMapID or "unavailable"
            mapType = info.mapType or "unavailable"
        elseif not ok then
            mapName = "<error:" .. DiagnosticValue(info) .. ">"
        end
    end

    local function MapInfoAtPosition(ignoreZoneMapPositionData)
        if not mapID or not mapX or not mapY or type(getMapInfoAtPosition) ~= "function" then
            return "unavailable"
        end
        local ok, info = pcall(getMapInfoAtPosition, mapID, mapX, mapY, ignoreZoneMapPositionData)
        if not ok then return "<error:" .. DiagnosticValue(info) .. ">" end
        if type(info) ~= "table" then return DiagnosticValue(info) end
        return ("id=%s,name=%s,parent=%s,type=%s"):format(
            DiagnosticValue(info.mapID), DiagnosticValue(info.name),
            DiagnosticValue(info.parentMapID), DiagnosticValue(info.mapType))
    end

    return ("mapID=%s areaID=%s mapName=%s parentMapID=%s mapType=%s mapPosition=%s,%s "
        .. "mapAtPosition={%s} mapAtPositionIgnoringZoneData={%s} zone=%s subzone=%s"):format(
        DiagnosticValue(mapID), areaID, DiagnosticValue(mapName),
        DiagnosticValue(parentMapID), DiagnosticValue(mapType),
        DiagnosticValue(mapX), DiagnosticValue(mapY),
        MapInfoAtPosition(false), MapInfoAtPosition(true),
        DiagnosticValue(zone), DiagnosticValue(subzone))
end

local function SnapshotUnit(unit)
    local ok, guid = pcall(UnitGUID, unit)
    if not ok then
        Addon:Debug("unit identity unavailable:", unit, TraceValue(guid))
        return { unit = unit, present = true }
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
    local readableGUID = Readable(guid) and NpcID(guid) and guid or nil
    local classification
    local present = IsSecretValue(guid) or guid ~= nil or UnitBool(UnitExists, unit) == true
    if present and type(UnitClassification) == "function" then
        local classified, value = pcall(UnitClassification, unit)
        if not classified then
            Addon:Debug("unit classification unavailable:", unit, TraceValue(value))
        elseif Readable(value) and value ~= "" then
            classification = value
        end
    end
    return {
        unit = unit,
        present = present,
        guid = readableGUID,
        name = UnitNameIfReadable(unit),
        classification = classification,
        dead = UnitBool(UnitIsDeadOrGhost, unit),
        restricted = restricted,
    }
end

local function CaptureCandidates(targetName)
    local candidates, restricted, restrictedDead = {}, false, false
    local classification, classificationAmbiguous
    for _, unit in ipairs({ "target", "mouseover" }) do
        local candidate = SnapshotUnit(unit)
        local nameMatches = not targetName or candidate.name == targetName
        -- A secret cast target cannot distinguish conflicting unit snapshots.
        if candidate.present and (nameMatches or not candidate.name) then
            if not candidate.classification or (classification and classification ~= candidate.classification) then
                classificationAmbiguous = true
            else
                classification = candidate.classification
            end
        end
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
    return candidates, restricted, restrictedDead, not classificationAmbiguous and classification or nil
end

local function CastGUIDMatches(expected, actual)
    return Readable(expected) and Readable(actual) and expected == actual
end

function Addon:UNIT_SPELLCAST_SENT(unit, target, castGUID, spellID)
    if ReadableNum(spellID) and spellID == ClientCompatibility.pickLockSpellID then
        local pending = self.pendingWorldLock
        if RecentAttempt(pending, LOCK_CAST_TIMEOUT) then
            TraceLootDecision("Pick Lock cast sent ignored: another attempt is pending",
                "pendingTarget=" .. TraceValue(pending.name),
                "pendingCastGUID=" .. TraceValue(pending.castGUID),
                "newTarget=" .. TraceValue(target), "newCastGUID=" .. TraceValue(castGUID),
                "succeeded=" .. tostring(pending.succeeded))
            return
        end
        ClearAttempt(self)
        local rec = {
            at = GetTime(), castGUID = Readable(castGUID) and castGUID or nil,
            name = Readable(target) and target ~= "" and target or nil,
        }
        self.pendingWorldLock = rec
        ExpireAttempt(self, "pendingWorldLock", rec, LOCK_CAST_TIMEOUT)
        TraceLootDecision("Pick Lock cast sent", "target=" .. TraceValue(rec.name),
            "castGUID=" .. TraceValue(rec.castGUID))
        return
    end
    if not ReadableNum(spellID) or spellID ~= ClientCompatibility.pickpocketSpellID then return end
    self.pendingWorldLock = nil
    ClearAttempt(self)
    local targetName = Readable(target) and target ~= "" and target or nil
    local candidates, restricted, restrictedDead, classification = CaptureCandidates(targetName)
    local rec = {
        at = GetTime(), castGUID = Readable(castGUID) and castGUID or nil,
        candidates = candidates, restricted = restricted, restrictedDead = restrictedDead, diff = Difficulty(),
        classification = classification, targetName = targetName,
    }
    if targetName and #candidates == 1 and not restricted then
        local candidate = candidates[1]
        local row = self.db.npcs[NpcKey(NpcID(candidate.guid), rec.diff)]
        self:UpdateMarkClassification(row, candidate.classification)
    end
    self.sentCast = rec
    ExpireAttempt(self, "sentCast", rec)
    TraceLootDecision("pickpocket cast sent:", #candidates, "candidates",
        "restricted=" .. tostring(restricted))
end

function Addon:UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)
    if not ReadableNum(spellID) then return end
    if spellID == ClientCompatibility.pickLockSpellID then
        local rec = self.pendingWorldLock
        if RecentAttempt(rec, LOCK_CAST_TIMEOUT) and Readable(rec.castGUID)
            and Readable(castGUID) and not CastGUIDMatches(rec.castGUID, castGUID) then
            TraceLootDecision("Pick Lock success ignored: cast GUID mismatch",
                "expected=" .. TraceValue(rec.castGUID), "actual=" .. TraceValue(castGUID),
                "target=" .. TraceValue(rec.name))
            self.pendingWorldLock = nil
            return
        end
        if not RecentAttempt(rec, LOCK_CAST_TIMEOUT) then
            TraceLootDecision("Pick Lock succeeded without a recent cast-sent record",
                "castGUID=" .. TraceValue(castGUID))
            rec = {
                at = GetTime(), castGUID = Readable(castGUID) and castGUID or nil,
            }
            self.pendingWorldLock = rec
        end
        rec.at = GetTime()
        rec.succeeded = true
        if rec.loot then
            self.pendingWorldLock = nil
            self:RecordContainerLoot(nil, rec.loot)
            TraceLootDecision("world lockbox recorded after Pick Lock success")
        else
            ExpireAttempt(self, "pendingWorldLock", rec)
        end
        return
    end
    if spellID ~= ClientCompatibility.pickpocketSpellID then return end
    self.db.totals.casts = self.db.totals.casts + 1

    local sent = self.sentCast
    local candidates, restricted, restrictedDead, classification, targetName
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
        candidates, restricted, restrictedDead, classification =
            sent.candidates, sent.restricted, sent.restrictedDead, sent.classification
        targetName = sent.targetName
    else
        candidates, restricted, restrictedDead, classification = CaptureCandidates(nil)
    end
    ClearAttempt(self)
    local mapID, zone, subzone, mapX, mapY = PlayerLocation()
    local rec = {
        castGUID = Readable(castGUID) and castGUID or nil,
        castCounted = true, castGeneration = self.historyGeneration or 0,
        candidates = candidates, restricted = restricted, restrictedDead = restrictedDead, diff = Difficulty(),
        classification = classification, targetName = targetName,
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
    if ReadableNum(spellID) and spellID == ClientCompatibility.pickLockSpellID then
        local rec = self.pendingWorldLock
        if rec and (not Readable(rec.castGUID) or not Readable(castGUID)
            or CastGUIDMatches(rec.castGUID, castGUID)) then
            self.pendingWorldLock = nil
            TraceLootDecision("Pick Lock cast failed", "target=" .. TraceValue(rec.name),
                "expectedCastGUID=" .. TraceValue(rec.castGUID),
                "actualCastGUID=" .. TraceValue(castGUID))
        elseif rec then
            TraceLootDecision("Pick Lock failure ignored: cast GUID mismatch",
                "target=" .. TraceValue(rec.name),
                "expectedCastGUID=" .. TraceValue(rec.castGUID),
                "actualCastGUID=" .. TraceValue(castGUID))
        end
        return
    end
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

local function ReadLootWindow(includeSources, onlySlot)
    local rec = { copper = 0, items = {} }
    local byGUID
    if includeSources then
        rec.sources, byGUID = {}, {}
    end
    for slot = onlySlot or 1, onlySlot or (GetNumLootItems() or 0) do
        local texture, name, quantity, _, quality, _, _, _, _, isCoin = GetLootSlotInfo(slot)
        local moneyType = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or 2
        if type(GetLootSlotType) == "function" and GetLootSlotType(slot) == moneyType then
            isCoin = true
        end
        local sources = (isCoin or includeSources) and { GetLootSourceInfo(slot) } or nil
        local item
        if isCoin then
            for source = 2, #sources, 2 do
                local amount = sources[source]
                if ReadableNum(amount) then rec.copper = rec.copper + amount end
            end
        else
            local link = GetLootSlotLink(slot)
            local itemID = Readable(link) and tonumber(link:match("item:(%d+)")) or nil
            if itemID then
                item = {
                    id = itemID,
                    qty = ReadableNum(quantity) and quantity or 1,
                    name = Readable(name) and name or (Readable(link) and link:match("%[(.-)%]")),
                    link = Readable(link) and link or nil,
                    quality = ReadableNum(quality) and quality or nil,
                    icon = (ReadableNum(texture) or Readable(texture)) and texture or nil,
                }
                rec.items[#rec.items + 1] = item
                Addon:ResolvePrice(itemID)
            end
        end
        if includeSources then
            local sourceQuantity = 0
            if #sources == 0 then rec.sourcesIncomplete = true end
            for index = 1, #sources, 2 do
                local guid, amount = sources[index], sources[index + 1]
                local npc = NpcID(guid)
                if not npc or not ReadableNum(amount) or amount < 0 or (not isCoin and not item) then
                    rec.sourcesIncomplete = true
                else
                    sourceQuantity = sourceQuantity + amount
                    local source = byGUID[guid]
                    if not source then
                        source = { guid = guid, npc = npc, copper = 0, items = {} }
                        byGUID[guid] = source
                        rec.sources[#rec.sources + 1] = source
                    end
                    if isCoin then
                        source.copper = source.copper + amount
                    elseif amount > 0 then
                        source.items[#source.items + 1] = {
                            id = item.id, qty = amount, name = item.name, link = item.link,
                            quality = item.quality, icon = item.icon,
                        }
                    else
                        rec.sourcesIncomplete = true
                    end
                end
            end
            if not isCoin and (not ReadableNum(quantity) or sourceQuantity ~= quantity) then
                rec.sourcesIncomplete = true
            end
        end
    end
    return rec
end

local function HandleWorldLockLoot(self, event)
    local pending = self.pendingWorldLock
    if not pending then return false end
    local timeout = pending and pending.succeeded and ATTEMPT_TIMEOUT or LOCK_CAST_TIMEOUT
    local age = GetTime() - pending.at
    if not RecentAttempt(pending, timeout) then
        TraceLootDecision(event .. ": world lock loot ignored: cast window expired",
            "age=" .. ("%.3f"):format(age), "timeout=" .. timeout,
            "succeeded=" .. tostring(pending.succeeded), "target=" .. TraceValue(pending.name),
            "castGUID=" .. TraceValue(pending.castGUID))
        return false
    end
    if pending.loot then
        TraceLootDecision(event .. ": world lock loot ignored: loot already captured",
            "objectID=" .. TraceValue(pending.loot.id))
        return true
    end

    local guid, objectID
    local slotCount = GetNumLootItems()
    if not ReadableNum(slotCount) or slotCount <= 0 then
        TraceLootDecision(event .. ": world lock loot ignored: no readable loot slots",
            "slots=" .. TraceValue(slotCount), "target=" .. TraceValue(pending.name),
            "castGUID=" .. TraceValue(pending.castGUID))
        return false
    end
    for slot = 1, slotCount do
        local sources = { GetLootSourceInfo(slot) }
        if #sources == 0 then
            TraceLootDecision(event .. ": world lock loot ignored: slot has no source",
                "slot=" .. slot, "target=" .. TraceValue(pending.name),
                "castGUID=" .. TraceValue(pending.castGUID))
            return false
        end
        for source = 1, #sources, 2 do
            local sourceGUID = sources[source]
            local id = Readable(sourceGUID)
                and sourceGUID:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
            if not id then
                TraceLootDecision(event .. ": world lock loot ignored: source is not a GameObject GUID",
                    "slot=" .. slot, "source=" .. source, "guid=" .. TraceValue(sourceGUID),
                    "target=" .. TraceValue(pending.name), "castGUID=" .. TraceValue(pending.castGUID))
                return false
            end
            if guid and guid ~= sourceGUID then
                TraceLootDecision(event .. ": world lock loot ignored: mixed GameObject sources",
                    "slot=" .. slot, "source=" .. source, "guid=" .. TraceValue(sourceGUID),
                    "firstGUID=" .. TraceValue(guid), "objectID=" .. TraceValue(id),
                    "target=" .. TraceValue(pending.name), "castGUID=" .. TraceValue(pending.castGUID))
                return false
            end
            guid, objectID = sourceGUID, tonumber(id)
        end
    end
    if not objectID then
        TraceLootDecision(event .. ": world lock loot ignored: no GameObject ID parsed",
            "target=" .. TraceValue(pending.name), "castGUID=" .. TraceValue(pending.castGUID))
        return false
    end

    local loot = ReadLootWindow()
    loot.id = objectID
    loot.name = pending.name
    loot.mapID, loot.zone, loot.subzone, loot.mapX, loot.mapY = PlayerLocation()
    pending.loot = loot
    TraceLootDecision(event .. ": world lockbox loot captured",
        "guid=" .. TraceValue(guid), "objectID=" .. objectID,
        "target=" .. TraceValue(pending.name), "castGUID=" .. TraceValue(pending.castGUID),
        "succeeded=" .. tostring(pending.succeeded), "age=" .. ("%.3f"):format(age))
    if pending.succeeded then
        self.pendingWorldLock = nil
        self:RecordContainerLoot(nil, loot)
        TraceLootDecision("world lockbox recorded")
    end
    return true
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
            "items=" .. #rec.items, "classification=" .. TraceValue(rec.classification))
    end
end

local function CapturePickLoot(rec, includeSources, slotCount)
    rec.lootSlots = {}
    for slot = 1, slotCount do
        rec.lootSlots[slot] = ReadLootWindow(includeSources, slot)
    end
    if includeSources then
        rec.sources, rec.sourceByGUID = {}, {}
    end
end

local function HandlePickLoot(self, event)
    local rec = self.pending
    if not rec then return end
    if rec.lootSlots then return end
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

    local candidate = #rec.candidates == 1 and rec.candidates[1] or nil
    if not candidate and #rec.candidates == 0 and not rec.restricted
        and rec.targetName then
        local currentCandidates, restricted = CaptureCandidates(rec.targetName)
        if not restricted and #currentCandidates == 1 then
            candidate = currentCandidates[1]
            TraceLootDecision(event .. ": recovered candidate from live unit",
                "guid=" .. TraceValue(candidate.guid))
        end
    end
    if candidate then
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
            rec.guid, rec.npc, rec.name = candidate.guid, NpcID(candidate.guid), candidate.name
            rec.classification = candidate.classification
            CapturePickLoot(rec, false, slotCount)
            TraceLootDecision(event .. ": pick loot captured; awaiting cleared slots")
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
        rec.guid, rec.npc, rec.name = nil, nil, nil
        CapturePickLoot(rec, true, slotCount)
        TraceLootDecision(event .. ": restricted pick loot captured; awaiting cleared slots")
        return
    end
    TraceLootDecision(event .. " ignored: identity or live source is ambiguous")
end

local function HandleInventoryContainerLoot(self, event, allowEmpty)
    if self.activeContainerLoot then return true end
    local count = GetNumLootItems()
    if not allowEmpty and (not ReadableNum(count) or count <= 0) then return false end
    local pending = self.pendingContainerOpen
    local pendingItemID = RecentAttempt(pending, 5) and pending.itemID or nil
    local rec = self:ReadContainerLoot(pendingItemID)
    if not rec then return false end

    self.pendingContainerOpen, self.pendingWorldLock = nil, nil
    ClearAttempt(self)
    self:RecordContainerLoot(nil, nil, rec)
    self.activeContainerLoot = true
    TraceLootDecision(event .. ": inventory container recorded", "itemID=" .. TraceValue(rec.id))
    return true
end

function Addon:LOOT_READY()
    if HandleWorldLockLoot(self, "LOOT_READY") then return end
    if HandleInventoryContainerLoot(self, "LOOT_READY", false) then return end
    HandlePickLoot(self, "LOOT_READY")
end

function Addon:LOOT_OPENED(autoLoot, isFromItem)
    if self.activeContainerLoot then return end
    if not isFromItem and HandleWorldLockLoot(self, "LOOT_OPENED") then return end
    if HandleInventoryContainerLoot(self, "LOOT_OPENED", true) then return end
    local pending = self.pendingContainerOpen
    local pendingItemID = RecentAttempt(pending, 5) and pending.itemID or nil
    self.pendingContainerOpen = nil
    if isFromItem or pendingItemID then
        self.pendingWorldLock = nil
        TraceLootDecision("LOOT_OPENED: container could not be identified; pending pick cleared")
        ClearAttempt(self)
        return
    end
    HandlePickLoot(self, "LOOT_OPENED")
end

function Addon:LOOT_SLOT_CLEARED(slot)
    local rec = self.pending
    if not rec or not rec.lootSlots or not ReadableNum(slot) then return end
    local loot = rec.lootSlots[slot]
    if not loot then
        TraceLootDecision("LOOT_SLOT_CLEARED ignored: slot not captured", "slot=" .. TraceValue(slot))
        return
    end
    rec.lootSlots[slot] = nil
    rec.looted = true
    rec.copper = rec.copper + loot.copper
    for _, item in ipairs(loot.items) do
        rec.items[#rec.items + 1] = item
    end
    if loot.sources then
        if loot.sourcesIncomplete then rec.sourcesIncomplete = true end
        for _, source in ipairs(loot.sources) do
            local combined = rec.sourceByGUID[source.guid]
            if not combined then
                combined = { guid = source.guid, npc = source.npc, copper = 0, items = {} }
                rec.sourceByGUID[source.guid] = combined
                rec.sources[#rec.sources + 1] = combined
            end
            combined.copper = combined.copper + source.copper
            for _, item in ipairs(source.items) do
                combined.items[#combined.items + 1] = item
            end
        end
    end
end

function Addon:LOOT_CLOSED()
    self.activeContainerLoot = nil
    if self.pendingWorldLock and not self.pendingWorldLock.loot then
        TraceLootDecision("LOOT_CLOSED: pending world lock cleared without captured loot",
            "target=" .. TraceValue(self.pendingWorldLock.name),
            "castGUID=" .. TraceValue(self.pendingWorldLock.castGUID),
            "succeeded=" .. tostring(self.pendingWorldLock.succeeded))
        self.pendingWorldLock = nil
    end
    if self.pending and self.pending.looted then
        RecordPendingPick(self, self.pending, "LOOT_CLOSED")
    elseif self.pending then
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

function Addon:ReadContainerLoot(fallbackItemID)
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
        if g then self:SetSpawnState(g, PickpocketStates.Robbed, npc, rec.diff) end
        local row = self:Row(npc, rec.diff)
        if row then
            if not rec.restricted then self:UpdateMarkClassification(row, candidate.classification) end
            row.already = row.already + 1
            self:TouchMark(row)
        end
        self.db.totals.already = self.db.totals.already + 1
        ClearAttempt(self)
        return
    end

    TraceLootDecision("UI_ERROR_MESSAGE:", reason, "; attempt cleared")

    if reason == "TARGET_NO_POCKETS" then
        local mapID, zone, subzone = rec.mapID, rec.zone, rec.subzone
        if not mapID and not zone and not subzone then
            mapID, zone, subzone = PlayerLocation()
        end
        local entry = {
            t = time(), npc = npc, diff = rec.diff,
            classification = candidate and candidate.classification,
            mapID = mapID, zone = zone, subzone = subzone,
            recordType = ns.HistoryRecordTypes.Mark,
            copper = 0, items = 0, outcome = ns.HistoryOutcomes.NoPockets, reversible = true,
            attemptCounted = rec.castCounted and rec.castGeneration == (self.historyGeneration or 0) or nil,
        }
        if npc then
            local existing = self.db.npcs[NpcKey(npc, rec.diff)]
            local row = self:Row(npc, rec.diff)
            self:PrepareHistoryMark(row, not existing)
            entry.reversibleObservation = true
            entry.pocketlessEvidence = true
            if not rec.restricted then self:UpdateMarkClassification(row, candidate.classification, nil, entry) end
            if row and not ns.KnownPickpocketable(row) then
                entry.pocketlessObserved = true
                if not row.pocketless then
                    row.pocketless = true
                    row.last = entry.t
                    if row.manualTimes then row.manualBaseLast = row.last end
                    self.db.totals.pocketless = self.db.totals.pocketless + 1
                    entry.pocketlessCounted, entry.pocketlessTouch = true, true
                end
                self:SetSpawnState(g, PickpocketStates.Pocketless, npc, rec.diff, entry)
            end
        end
        local row = npc and self.db.npcs[NpcKey(npc, rec.diff)]
        entry.name = ns.ResolveNPCName(npc, candidate and candidate.name, row and row.name)
        self:RecordRecent(entry)
        self:SendMessage(Events.History.AttemptRecorded, entry)
    end

    ClearAttempt(self)
end

