local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ClientCompatibility = ns.ClientCompatibility
local Events = ns.Events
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
    self:ResetSpawnStates()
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
        local texture, name, quantity, _, quality, _, _, _, _, isCoin = GetLootSlotInfo(slot)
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
                    quality = ReadableNum(quality) and quality or nil,
                    icon = (ReadableNum(texture) or Readable(texture)) and texture or nil,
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
        if g then self:SetSpawnState(g, "robbed", npc, rec.diff) end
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
                self:SetSpawnState(g, "pocketless", npc, rec.diff)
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

