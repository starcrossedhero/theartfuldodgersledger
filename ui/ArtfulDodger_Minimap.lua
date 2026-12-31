local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local MinimapMarks = {}
ns.MinimapMarks = MinimapMarks

local PIN_SIZE = 12
local PIN_ICON_SIZE = 10
local UPDATE_INTERVAL = 0.05
local MERGE_YARDS = 10
local BUCKET_YARDS = 250

local layer
local pins = {}
local buckets = {}
local stale = true
local elapsedSinceUpdate = 0
local last = {}

-- Returns the name and the average copper across all locations, when known.
local function Describe(subject)
    local entry = subject.entry
    local name, copper, count = subject.boxName, 0, 0
    if name then
        for _, group in ipairs(Addon:GetContainerGroups()) do
            if group.world and group.name == name then
                copper, count = group.copper, group.openings
                break
            end
        end
    else
        local mark = entry.npc and Addon.db.npcs[Addon.NpcKey(entry.npc, entry.diff)]
        name = ns.ResolveNPCName(entry.npc, mark and mark.name, entry.name)
        if mark then copper, count = mark.copper, mark.picks end
    end
    count = tonumber(count) or 0
    return name, count > 0 and (tonumber(copper) or 0) / count or nil
end

local function ShowTooltip(pin)
    GameTooltip:SetOwner(pin, "ANCHOR_LEFT")
    for index, subject in ipairs(pin.point.subjects) do
        local name, average = Describe(subject)
        if index == 1 then
            GameTooltip:SetText(name)
        else
            GameTooltip:AddLine(name)
        end
        if average then
            GameTooltip:AddLine(("Average: %s"):format(ns.Coins(average)), 1, 1, 1)
        end
    end
    GameTooltip:Show()
end

local function HideTooltip(pin)
    if GameTooltip:IsOwned(pin) then GameTooltip:Hide() end
end

local function CreatePin()
    local pin = CreateFrame("Frame", nil, layer)
    pin:SetSize(PIN_SIZE, PIN_SIZE)
    local background = pin:CreateTexture(nil, "ARTWORK")
    background:SetAllPoints(pin)
    background:SetColorTexture(0.35, 0.22, 0.05, 0.95)
    ns.ApplyRoundMask(pin, background)
    pin.icon = pin:CreateTexture(nil, "OVERLAY")
    pin.icon:SetSize(PIN_ICON_SIZE, PIN_ICON_SIZE)
    pin.icon:SetPoint("CENTER", pin, "CENTER")
    ns.ApplyRoundMask(pin, pin.icon)
    pin:SetScript("OnEnter", ShowTooltip)
    pin:SetScript("OnLeave", HideTooltip)
    pin:SetScript("OnHide", HideTooltip)
    -- Let clicks through so the pin doesn't block minimap pings.
    if pin.SetMouseClickEnabled then pin:SetMouseClickEnabled(false) end
    return pin
end

-- World coordinates are in yards: north increases upward and west increases leftward.
local function MapGeometry(mapID)
    local ok, instance, origin = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0, 0))
    if not ok or not instance or not origin then return end
    local centerOK, _, center = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0.5, 0.5))
    if not centerOK or not center then return end
    local originOK, north, west = pcall(origin.GetXY, origin)
    local pointOK, centerNorth, centerWest = pcall(center.GetXY, center)
    if not originOK or not pointOK or not ns.ReadableNum(instance)
        or not ns.ReadableNum(north) or not ns.ReadableNum(west)
        or not ns.ReadableNum(centerNorth) or not ns.ReadableNum(centerWest) then
        return
    end
    return {
        instance = instance, north = north, west = west,
        height = (centerNorth - north) * 2, width = (centerWest - west) * 2,
    }
end

local function Rebuild()
    buckets = {}
    local maps, merged = {}, {}
    -- Newest first, so a tooltip leads with the latest job.
    for index = #(Addon.db.recent or {}), 1, -1 do
        local entry = Addon:GetRecent(index)
        local kind = Addon:GetPinKind(entry)
        local mapID, x, y = tonumber(entry.mapID), tonumber(entry.mapX), tonumber(entry.mapY)
        if kind and mapID and mapID > 0 and x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            if maps[mapID] == nil then maps[mapID] = MapGeometry(mapID) or false end
            local map = maps[mapID]
            if map then
                local north, west = map.north + map.height * y, map.west + map.width * x
                local key = ("%s:%d:%d:%d"):format(kind, map.instance,
                    math.floor(north / MERGE_YARDS), math.floor(west / MERGE_YARDS))
                local point = merged[key]
                if not point then
                    point = { north = north, west = west, kind = kind, subjects = {}, seen = {} }
                    merged[key] = point
                    local instance = buckets[map.instance] or {}
                    buckets[map.instance] = instance
                    local row = math.floor(north / BUCKET_YARDS)
                    instance[row] = instance[row] or {}
                    local column = math.floor(west / BUCKET_YARDS)
                    local points = instance[row][column] or {}
                    instance[row][column] = points
                    points[#points + 1] = point
                end
                local boxName, subject
                if kind == "recentLock" then
                    local container = Addon.db.containers[ns.ContainerKey(entry.worldObjectID, true)]
                    boxName = container and container.name or entry.name
                    if type(boxName) ~= "string" or boxName == "" then
                        boxName = "Lockbox " .. entry.worldObjectID
                    end
                    subject = boxName
                else
                    subject = entry.npc and Addon.NpcKey(entry.npc, entry.diff) or "name:" .. tostring(entry.name)
                end
                if not point.seen[subject] then
                    point.seen[subject] = true
                    point.subjects[#point.subjects + 1] = { entry = entry, boxName = boxName }
                end
            end
        end
    end
end

local function HidePins(first)
    for index = first, #pins do pins[index]:Hide() end
end

-- Any of these values may be missing or secret on a restricted client.
local function PlayerView()
    local ok, north, west, _, instance = pcall(UnitPosition, "player")
    if not ok or not ns.ReadableNum(north) or not ns.ReadableNum(west) or not ns.ReadableNum(instance) then
        return
    end
    local radiusOK, radius = pcall(C_Minimap.GetViewRadius)
    if not radiusOK or not ns.ReadableNum(radius) or radius <= 0 then return end
    local rotateOK, rotate = pcall(GetCVar, "rotateMinimap")
    if not rotateOK or ns.IsSecretValue(rotate) then return end
    local facing = 0
    if rotate == "1" then
        local facingOK, value = pcall(GetPlayerFacing)
        if not facingOK or not ns.ReadableNum(value) then return end
        facing = value
    end
    local widthOK, width = pcall(Minimap.GetWidth, Minimap)
    local heightOK, height = pcall(Minimap.GetHeight, Minimap)
    if not widthOK or not heightOK or not ns.ReadableNum(width) or not ns.ReadableNum(height) then return end
    return north, west, instance, radius, facing, width / 2, height / 2
end

local function HideAll()
    HidePins(1)
    last.north = nil
end

local function Update()
    -- Markers are unsupported in instances, so don't query restricted position APIs there.
    if IsInInstance() then
        HideAll()
        return
    end

    local rebuilt = stale
    if stale then
        stale = false
        ns.Profiler:Measure("minimap markers", Rebuild)
    end

    local north, west, instance, radius, facing, halfWidth, halfHeight = PlayerView()
    if not north then
        HideAll()
        return
    end
    local square = type(GetMinimapShape) == "function" and GetMinimapShape() == "SQUARE"
    if not rebuilt and last.north == north and last.west == west and last.instance == instance
        and last.radius == radius and last.facing == facing and last.halfWidth == halfWidth
        and last.halfHeight == halfHeight and last.square == square then
        return
    end
    last.north, last.west, last.instance, last.radius, last.facing = north, west, instance, radius, facing
    last.halfWidth, last.halfHeight, last.square = halfWidth, halfHeight, square

    local used = 0
    local rows = buckets[instance]
    if rows and halfWidth > 0 and halfHeight > 0 then
        local cos, sin = math.cos(facing), math.sin(facing)
        local limit = 1 - PIN_SIZE / 2 / math.min(halfWidth, halfHeight)
        -- A square minimap's corners reach farther than its view radius.
        local reach = radius * (square and 1.5 or 1)
        for row = math.floor((north - reach) / BUCKET_YARDS), math.floor((north + reach) / BUCKET_YARDS) do
            for column = math.floor((west - reach) / BUCKET_YARDS), math.floor((west + reach) / BUCKET_YARDS) do
                for _, point in ipairs(rows[row] and rows[row][column] or {}) do
                    local east, up = (west - point.west) / radius, (point.north - north) / radius
                    local x, y = east * cos + up * sin, up * cos - east * sin
                    local inside
                    if square then
                        inside = math.abs(x) <= limit and math.abs(y) <= limit
                    else
                        inside = x * x + y * y <= limit * limit
                    end
                    if inside then
                        used = used + 1
                        local pin = pins[used] or CreatePin()
                        pins[used] = pin
                        pin.icon:SetTexture(point.kind == "recentLock"
                            and "Interface\\Icons\\INV_Box_01" or "Interface\\Icons\\INV_Misc_Coin_01")
                        pin:ClearAllPoints()
                        pin:SetPoint("CENTER", layer, "CENTER", x * halfWidth, y * halfHeight)
                        pin:Show()
                        -- Pins are reused, so an open tooltip may now describe another point.
                        if pin.point ~= point then
                            pin.point = point
                            if GameTooltip:IsOwned(pin) then ShowTooltip(pin) end
                        end
                    end
                end
            end
        end
    end
    HidePins(used + 1)
end

local function CreateLayer()
    layer = CreateFrame("Frame", nil, Minimap)
    layer:SetAllPoints(Minimap)
    layer:SetScript("OnUpdate", function(_, elapsed)
        elapsedSinceUpdate = elapsedSinceUpdate + elapsed
        if elapsedSinceUpdate < UPDATE_INTERVAL then return end
        elapsedSinceUpdate = 0
        Update()
    end)
end

local function IsSupported()
    return Minimap and C_Minimap and C_Minimap.GetViewRadius and UnitPosition
        and C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D
end

function MinimapMarks:Refresh()
    stale = true
    if not Addon.db.settings.minimapMarks then
        if layer then layer:Hide() end
        buckets = {}
        return
    end
    if not IsSupported() then return end
    if not layer then CreateLayer() end
    layer:Show()
end

function MinimapMarks:Init()
    Addon:RegisterMessage(ns.Events.Loot.PickRecorded, self, "Refresh")
    Addon:RegisterMessage(ns.Events.Loot.ContainerRecorded, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.RecordsDeleted, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.Reset, self, "Refresh")
    self:Refresh()
end
