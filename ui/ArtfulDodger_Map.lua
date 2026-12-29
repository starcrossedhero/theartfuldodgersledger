local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local Map = {}
ns.Map = Map

local PIN_TEMPLATE = Addon.isDev and "ArtfulDodgerDevMapPinTemplate" or "ArtfulDodgerMapPinTemplate"
local provider
local mapButton
local mapButtonUsesLibrary = false
local refreshPending = false
local refreshAfterCombat = false
local refreshGeneration = 0
local mapShowHooked = false
local locationZoomGeneration = 0
local selectedLocation
local MAP_PICKS = "Lifts"
local MAP_GAINS = "Gains"
local MAP_PURSE = "Average"
local MAP_ITEMS = "Take"
local MAP_LOCKBOXES = "Lockboxes cracked"
local MIN_MAP_COORDINATE, MAX_MAP_COORDINATE = 0, 1
local MAX_MAP_ANCESTORS = 100
local PIN_SIZE = 30
local PIN_ICON_SIZE = 24
local PIN_GAP = 4
local PIN_OVERLAP_TOLERANCE = 1e-10
local MARK_PIN_SIZE = 16
local MARK_PIN_ICON_SIZE = 12
local MARK_LAYOUT_RINGS = 8
local zoomWarningShown = false

local function IsMarkPin(location)
    return location and (location.kind == "recentPick" or location.kind == "recentLock")
end

local function UpdateMapButtonTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(Addon.title, 1, 1, 1)
    GameTooltip:AddLine(Addon.db.settings.worldMapHaunts and "Left-click to hide Haunt pins"
        or "Left-click to show Haunt pins", 1, 1, 1)
    GameTooltip:AddLine(Addon.db.settings.worldMapMarks and "Right-click to hide Mark pins"
        or "Right-click to show Mark pins", 1, 1, 1)
    GameTooltip:Show()
end

local function UpdateMapButton()
    if not mapButton then return end
    local enabled = Addon.db.settings.worldMapHaunts or Addon.db.settings.worldMapMarks
    mapButton.icon:SetDesaturated(not enabled)
    mapButton.icon:SetAlpha(enabled and 1 or 0.5)
end

local function PositionMapButton()
    if not mapButton or mapButtonUsesLibrary then return end
    local map = WorldMapFrame
    local anchor = map.WorldMapTrackingPinButton
    if not (anchor and anchor:IsShown()) then anchor = map.WorldMapTrackingOptionsButton end
    mapButton:ClearAllPoints()
    if anchor and anchor:IsShown() then
        mapButton:SetPoint("TOP", anchor, "BOTTOM", 0, 0)
    else
        local canvas = map:GetCanvasContainer()
        mapButton:SetPoint("TOPRIGHT", canvas, "TOPRIGHT", -4, -2)
    end
end

local function EnsureMapButton()
    local libStub = _G.LibStub
    local buttons = libStub and libStub("Krowi_WorldMapButtons-1.4", true)
    if mapButton and (mapButtonUsesLibrary or not buttons) then
        PositionMapButton()
        return
    end
    if mapButton then mapButton:Hide() end

    if buttons then
        mapButton = buttons:Add(nil, "BUTTON")
        mapButtonUsesLibrary = true
    else
        local parent = WorldMapFrame.overlayFrames and WorldMapFrame or WorldMapFrame.ScrollContainer
        mapButton = CreateFrame("Button", nil, parent)
    end
    local button = mapButton
    local noOverlay = buttons and buttons.HasNoOverlay or not WorldMapFrame.overlayFrames
    button:SetFrameStrata(noOverlay and "TOOLTIP" or "HIGH")
    button:SetSize(32, 32)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(25, 25)
    background:SetPoint("TOPLEFT", 3, -4)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    local icon = button:CreateTexture(nil, "ARTWORK")
    button.icon = icon
    icon:SetSize(22, 22)
    icon:SetPoint("TOPLEFT", 5, -5)
    icon:SetTexture(ns.LedgerIcon)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    button.Refresh = UpdateMapButton
    button:SetScript("OnClick", function(self, mouseButton)
        local key = mouseButton == "RightButton" and "worldMapMarks" or "worldMapHaunts"
        Addon.db.settings[key] = not Addon.db.settings[key]
        Map:Refresh()
        if ns.Options then ns.Options:RefreshMapSetting() end
        UpdateMapButtonTooltip(self)
    end)
    button:SetScript("OnEnter", UpdateMapButtonTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    PositionMapButton()
    UpdateMapButton()
    button:Show()
end

local function ArrangeHauntPins(mapCanvas)
    local canvas = mapCanvas:GetCanvas()
    local width, height = canvas:GetWidth(), canvas:GetHeight()
    local canvasScale = mapCanvas:GetCanvasScale()
    if not width or not height or not canvasScale then return end
    if width <= 0 or height <= 0 or canvasScale <= 0 then return end

    local pins = {}
    for pin in mapCanvas:EnumeratePinsByTemplate(PIN_TEMPLATE) do
        if pin.locationX and pin.locationY then
            pin:ApplyCurrentScale()
            if not IsMarkPin(pin.location) then pins[#pins + 1] = pin end
        end
    end
    table.sort(pins, function(first, second)
        if first.locationX ~= second.locationX then return first.locationX < second.locationX end
        if first.locationY ~= second.locationY then return first.locationY < second.locationY end
        return tostring(first.location.displayName or first.location.subzone or first.location.zone or "")
            < tostring(second.location.displayName or second.location.subzone or second.location.zone or "")
    end)

    local placed = {}
    for _, pin in ipairs(pins) do
        local halfWidth = (pin:GetWidth() * pin:GetScale() + PIN_GAP / canvasScale) / (2 * width)
        local halfHeight = (pin:GetHeight() * pin:GetScale() + PIN_GAP / canvasScale) / (2 * height)
        local minX, maxX = halfWidth, MAX_MAP_COORDINATE - halfWidth
        local minY, maxY = halfHeight, MAX_MAP_COORDINATE - halfHeight
        if minX <= maxX and minY <= maxY then
            local originalX = math.max(minX, math.min(maxX, pin.locationX))
            local originalY = math.max(minY, math.min(maxY, pin.locationY))
            local xs, ys = { originalX }, { originalY }
            local overlaps = false
            for _, other in ipairs(placed) do
                xs[#xs + 1] = other.x - other.halfWidth - halfWidth
                xs[#xs + 1] = other.x + other.halfWidth + halfWidth
                ys[#ys + 1] = other.y - other.halfHeight - halfHeight
                ys[#ys + 1] = other.y + other.halfHeight + halfHeight
                if math.abs(originalX - other.x) < halfWidth + other.halfWidth - PIN_OVERLAP_TOLERANCE
                    and math.abs(originalY - other.y) < halfHeight + other.halfHeight - PIN_OVERLAP_TOLERANCE then
                    overlaps = true
                end
            end
            local bestX, bestY, bestDistance = originalX, originalY
            if overlaps then
                xs[#xs + 1], xs[#xs + 2] = minX, maxX
                ys[#ys + 1], ys[#ys + 2] = minY, maxY
                for _, x in ipairs(xs) do
                    if x >= minX and x <= maxX then
                        for _, y in ipairs(ys) do
                            if y >= minY and y <= maxY then
                                local distance = ((x - pin.locationX) * width)^2 + ((y - pin.locationY) * height)^2
                                if not bestDistance or distance < bestDistance then
                                    local available = true
                                    for _, other in ipairs(placed) do
                                        if math.abs(x - other.x) < halfWidth + other.halfWidth - PIN_OVERLAP_TOLERANCE
                                            and math.abs(y - other.y) < halfHeight + other.halfHeight - PIN_OVERLAP_TOLERANCE then
                                            available = false
                                            break
                                        end
                                    end
                                    if available then bestX, bestY, bestDistance = x, y, distance end
                                end
                            end
                        end
                    end
                end
            end
            placed[#placed + 1] = { x = bestX, y = bestY, halfWidth = halfWidth, halfHeight = halfHeight }
            pin:SetPosition(bestX, bestY)
        else
            pin:SetPosition(pin.locationX, pin.locationY)
        end
    end
end

local function LayoutHauntPins(mapCanvas)
    ns.Profiler:Measure("haunt layout", ArrangeHauntPins, mapCanvas)
end

local function MapProjection(sourceMapID, targetMapID)
    if sourceMapID == targetMapID then
        return MIN_MAP_COORDINATE, MAX_MAP_COORDINATE, MIN_MAP_COORDINATE, MAX_MAP_COORDINATE
    end
    if not (C_Map and type(C_Map.GetMapRectOnMap) == "function") then return end
    local ok, left, right, top, bottom = pcall(C_Map.GetMapRectOnMap, sourceMapID, targetMapID)
    if not ok or not left or not right or not top or not bottom then return end
    if right <= left or bottom <= top then return end
    local outsideTarget = right < MIN_MAP_COORDINATE or left > MAX_MAP_COORDINATE
        or bottom < MIN_MAP_COORDINATE or top > MAX_MAP_COORDINATE
    if outsideTarget then return end
    return left, right, top, bottom
end

local function LocationPosition(positionX, positionY, left, right, top, bottom)
    local x, y = tonumber(positionX), tonumber(positionY)
    if not x or not y then return end
    local outsideSource = x < MIN_MAP_COORDINATE or x > MAX_MAP_COORDINATE
        or y < MIN_MAP_COORDINATE or y > MAX_MAP_COORDINATE
    if outsideSource then return end
    x = left + (right - left) * x
    y = top + (bottom - top) * y
    local outsideTarget = x < MIN_MAP_COORDINATE or x > MAX_MAP_COORDINATE
        or y < MIN_MAP_COORDINATE or y > MAX_MAP_COORDINATE
    if outsideTarget then return end
    return x, y
end

local function MapInfo(mapID, cache)
    if cache[mapID] == nil then
        cache[mapID] = false
        if C_Map and type(C_Map.GetMapInfo) == "function" then
            local ok, info = pcall(C_Map.GetMapInfo, mapID)
            if ok and type(info) == "table" then cache[mapID] = info end
        end
    end
    return cache[mapID] or nil
end

local function ChildMapOnTarget(sourceMapID, targetMapID, mapInfoCache)
    if sourceMapID == targetMapID then return end
    local currentMapID = sourceMapID
    for _ = 1, MAX_MAP_ANCESTORS do
        local info = MapInfo(currentMapID, mapInfoCache)
        local parentMapID = info and tonumber(info.parentMapID)
        if not parentMapID or parentMapID <= 0 or parentMapID == currentMapID then return end
        if parentMapID == targetMapID then return currentMapID end
        currentMapID = parentMapID
    end
end

local function IsDetailMap(mapCanvas)
    local mapID = mapCanvas:GetMapID()
    if not mapID then return false end
    local info = MapInfo(mapID, {})
    local mapTypes = Enum and Enum.UIMapType
    local mapType = info and info.mapType
    if not mapType or (mapType ~= (mapTypes and mapTypes.Zone or 3)
        and mapType ~= (mapTypes and mapTypes.Dungeon or 4)
        and mapType ~= (mapTypes and mapTypes.Micro or 5)) then
        return false
    end
    return true
end

local function ZoomThreshold(mapCanvas, depth)
    depth = tonumber(depth)
    if depth == 0 then return false end
    if not depth or depth < 1 or depth % 1 ~= 0 then return nil end
    local scroll = mapCanvas.ScrollContainer
    local levels = scroll and scroll.zoomLevels
    if type(levels) ~= "table" or #levels == 0 then return nil end
    local level = levels[math.max(1, #levels - depth + 1)]
    local scale = type(level) == "table" and tonumber(level.scale)
    if not scale or scale <= 0 then return nil end
    return scale
end

local function MapLayerVisibility(mapCanvas, settings, reportError)
    local showHaunts = not not settings.worldMapHaunts
    local showMarks = not not settings.worldMapMarks
    if not IsDetailMap(mapCanvas) then return showHaunts, false end

    local hauntThreshold, markThreshold = false, false
    if showHaunts then hauntThreshold = ZoomThreshold(mapCanvas, settings.worldMapHauntZoom) end
    if showMarks then markThreshold = ZoomThreshold(mapCanvas, settings.worldMapMarkZoom) end
    local scale = mapCanvas:GetCanvasScale()
    if hauntThreshold == nil or markThreshold == nil
        or ((hauntThreshold or markThreshold) and (not scale or scale <= 0)) then
        if reportError and not zoomWarningShown then
            Addon:Print("Map zoom unavailable; pin zoom settings ignored.")
            zoomWarningShown = true
        end
        return showHaunts, showMarks
    end
    if hauntThreshold and scale >= hauntThreshold then showHaunts = false end
    if markThreshold and scale < markThreshold then showMarks = false end
    return showHaunts, showMarks
end

local function NewLocationAggregate(mapID, name)
    return {
        mapID = mapID, displayName = name, zone = name,
        picks = 0, copper = 0, items = {}, itemNames = {}, itemLinks = {}, itemQualities = {},
        itemPicks = {}, itemSamplePicks = 0, last = 0,
        positionSamples = 0, weightedX = 0, weightedY = 0,
    }
end

local function SameLocation(first, second)
    if first == second then return first ~= nil end
    return first and second and first.kind == "worldLock" and second.kind == "worldLock"
        and first.boxName == second.boxName and first.mapID == second.mapID
        and first.zone == second.zone and first.subzone == second.subzone
end

local function AddToAggregate(aggregate, location, x, y)
    if SameLocation(location, selectedLocation) then aggregate.containsSelected = true end
    aggregate.picks = aggregate.picks + (tonumber(location.picks) or 0)
    aggregate.copper = aggregate.copper + (tonumber(location.copper) or 0)
    aggregate.itemSamplePicks = aggregate.itemSamplePicks + (tonumber(location.itemSamplePicks) or 0)
    if location.itemRatesApproximate then aggregate.itemRatesApproximate = true end
    aggregate.last = math.max(aggregate.last, tonumber(location.last) or 0)

    for key, quantity in pairs(location.items or {}) do
        local itemID = tonumber(key) or key
        aggregate.items[itemID] = (tonumber(aggregate.items[itemID]) or 0) + (tonumber(quantity) or 0)
    end
    for key, name in pairs(location.itemNames or {}) do
        local itemID = tonumber(key) or key
        aggregate.itemNames[itemID] = aggregate.itemNames[itemID] or name
    end
    for key, link in pairs(location.itemLinks or {}) do
        local itemID = tonumber(key) or key
        aggregate.itemLinks[itemID] = aggregate.itemLinks[itemID] or link
    end
    for key, quality in pairs(location.itemQualities or {}) do
        local itemID = tonumber(key) or key
        aggregate.itemQualities[itemID] = aggregate.itemQualities[itemID] or quality
    end
    for key, picks in pairs(location.itemPicks or {}) do
        local itemID = tonumber(key) or key
        aggregate.itemPicks[itemID] = (tonumber(aggregate.itemPicks[itemID]) or 0) + (tonumber(picks) or 0)
    end

    local samples = tonumber(location.positionSamples) or 0
    aggregate.positionSamples = aggregate.positionSamples + samples
    aggregate.weightedX = aggregate.weightedX + x * samples
    aggregate.weightedY = aggregate.weightedY + y * samples
end

local function ShowOverallTake(row, count, title, countLabel)
    local copper = tonumber(row.copper) or 0
    GameTooltip:AddLine(title, 0.9, 0.82, 0.45)
    GameTooltip:AddLine(("  " .. countLabel .. ": %d"):format(count), 1, 1, 1)
    GameTooltip:AddLine(("  " .. MAP_PURSE .. ": %s"):format(ns.Coins(copper / count)), 1, 1, 1)
    local items = ns.ItemData.GetTooltipItems(row, true)
    if #items > 0 then
        GameTooltip:AddLine("  " .. MAP_ITEMS .. ":", 0.9, 0.82, 0.45)
        for _, item in ipairs(items) do
            ns.Tooltips.AddItemLine(GameTooltip, item, "    ")
        end
    end
end

local function ShowMarkTooltip(pin)
    local location = pin.location
    local entry = location.entry
    local mark = entry.npc and Addon.db.npcs[Addon.NpcKey(entry.npc, entry.diff)]
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    GameTooltip:SetText(ns.ResolveNPCName(entry.npc, mark and mark.name, entry.name))
    local place = entry.subzone or entry.zone
    if place then GameTooltip:AddLine(place, 0.75, 0.75, 0.75) end
    if entry.diff and entry.diff > 0 then
        local difficulty = ns.LedgerRows.GetDifficultyName(entry.diff) or ("Difficulty " .. entry.diff)
        GameTooltip:AddLine(difficulty, 0.75, 0.75, 0.75)
    end
    GameTooltip:AddLine(("Nearby recent lifts: %d"):format(location.picks), 1, 1, 1)
    if mark and (tonumber(mark.picks) or 0) > 0 then
        ShowOverallTake(mark, tonumber(mark.picks), "Mark history (all locations):", MAP_PICKS)
    elseif not entry.npc then
        GameTooltip:AddLine("Mark not identified", 0.75, 0.75, 0.75)
        GameTooltip:AddLine(("Recorded " .. MAP_GAINS .. ": %s"):format(
            ns.Coins(tonumber(entry.copper) or 0)), 1, 1, 1)
    else
        GameTooltip:AddLine("Mark statistics unavailable", 0.75, 0.75, 0.75)
    end
    if type(entry.sources) == "table" and #entry.sources > 1 then
        GameTooltip:AddLine("This job includes multiple loot sources.", 0.75, 0.75, 0.75)
    end
    if type(entry.t) == "number" and entry.t > 0 then
        GameTooltip:AddLine("Latest: " .. date("%m/%d %H:%M", entry.t), 0.75, 0.75, 0.75)
    end
    GameTooltip:Show()
end

local function ShowMarkLockTooltip(pin)
    local location, entry = pin.location, pin.location.entry
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    GameTooltip:SetText(location.boxName)
    local place = entry.subzone or entry.zone
    if place then GameTooltip:AddLine(place, 0.75, 0.75, 0.75) end
    GameTooltip:AddLine(("Nearby recent lockboxes cracked: %d"):format(location.picks), 1, 1, 1)
    local group
    for _, candidate in ipairs(Addon:GetContainerGroups()) do
        if candidate.world and candidate.name == location.boxName then
            group = candidate
            break
        end
    end
    if group and (tonumber(group.openings) or 0) > 0 then
        ShowOverallTake(group, tonumber(group.openings), "Lockbox history (all locations):", MAP_LOCKBOXES)
    else
        GameTooltip:AddLine("Lockbox statistics unavailable", 0.75, 0.75, 0.75)
    end
    if type(entry.t) == "number" and entry.t > 0 then
        GameTooltip:AddLine("Latest: " .. date("%m/%d %H:%M", entry.t), 0.75, 0.75, 0.75)
    end
    GameTooltip:Show()
end

local function ShowLocationTooltip(pin)
    local location = pin.location
    if not location then return end
    if location.kind == "recentPick" then
        ShowMarkTooltip(pin)
        return
    elseif location.kind == "recentLock" then
        ShowMarkLockTooltip(pin)
        return
    end

    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    GameTooltip:SetText(location.boxName or location.displayName or location.subzone or location.zone or "Known Haunt")
    if location.kind == "worldLock" then
        local place = location.subzone or location.zone
        if place then GameTooltip:AddLine(place, 0.75, 0.75, 0.75) end
        if location.subzone and location.zone and location.subzone ~= location.zone then
            GameTooltip:AddLine(location.zone, 0.75, 0.75, 0.75)
        end
    elseif location.zone and location.subzone and location.zone ~= location.subzone then
        GameTooltip:AddLine(location.zone, 0.75, 0.75, 0.75)
    end

    local indent = "  "
    local worldLock = location.kind == "worldLock"
    local picks = tonumber(location.picks) or 0
    local copper = tonumber(location.copper) or 0
    local countLabel = worldLock and MAP_LOCKBOXES or MAP_PICKS
    GameTooltip:AddLine(indent .. (countLabel .. ": %d"):format(picks), 1, 1, 1)
    GameTooltip:AddLine(indent .. (MAP_GAINS .. ": %s"):format(ns.Coins(copper)), 1, 1, 1)
    if picks > 0 then
        GameTooltip:AddLine(indent .. (MAP_PURSE .. ": %s"):format(ns.Coins(copper / picks)), 1, 1, 1)
    end

    local items = ns.ItemData.GetTooltipItems(location, true)
    if #items > 0 then
        GameTooltip:AddLine(indent .. MAP_ITEMS .. ":", 0.9, 0.82, 0.45)
        for _, item in ipairs(items) do
            ns.Tooltips.AddItemLine(GameTooltip, item, indent .. "  ")
        end
    end
    GameTooltip:Show()
end

local PinMixin = CreateFromMixins(MapCanvasPinMixin)
local function ApplyRoundMask(frame, texture)
    local mask = frame:CreateMaskTexture()
    mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    mask:SetAllPoints(texture)
    texture:AddMaskTexture(mask)
    return mask
end

function PinMixin:OnLoad()
    self:SetSize(PIN_SIZE, PIN_SIZE)
    self:UseFrameLevelType("PIN_FRAME_LEVEL_TOPMOST")
    self.MarkerBackground = self:CreateTexture(nil, "ARTWORK")
    self.MarkerBackground:SetAllPoints(self)
    self.MarkerBackground:SetColorTexture(0.05, 0.05, 0.05, 0.9)
    self.MarkerBackgroundMask = ApplyRoundMask(self, self.MarkerBackground)
    self.Texture = self:CreateTexture(nil, "OVERLAY", nil, 7)
    self.Texture:SetSize(PIN_ICON_SIZE, PIN_ICON_SIZE)
    self.Texture:SetPoint("CENTER", self, "CENTER")
    self.TextureMask = ApplyRoundMask(self, self.Texture)
    self.Count = self:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    self.Count:SetPoint("BOTTOM", self, "BOTTOM", 0, -1)
    self.Count:SetJustifyH("CENTER")
    self.Count:SetShadowColor(0, 0, 0, 1)
    self.Count:SetShadowOffset(1, -1)
end

function PinMixin:OnAcquired(location)
    self.location = location
    local isSelected = SameLocation(location, selectedLocation) or location.containsSelected
    if IsMarkPin(location) then
        self.MarkerBackground:SetColorTexture(0.35, 0.22, 0.05, 0.95)
        self:SetSize(MARK_PIN_SIZE, MARK_PIN_SIZE)
        self.Texture:SetSize(MARK_PIN_ICON_SIZE, MARK_PIN_ICON_SIZE)
    elseif isSelected then
        self.MarkerBackground:SetColorTexture(0.65, 0.05, 0.15, 1)
        self:SetSize(PIN_SIZE + 8, PIN_SIZE + 8)
        self.Texture:SetSize(PIN_ICON_SIZE + 2, PIN_ICON_SIZE + 2)
    else
        self.MarkerBackground:SetColorTexture(0.05, 0.05, 0.05, 0.9)
        self:SetSize(PIN_SIZE, PIN_SIZE)
        self.Texture:SetSize(PIN_ICON_SIZE, PIN_ICON_SIZE)
    end
    local baseScale = self:GetMap():GetScaleForMinZoom()
    self:SetScalingLimits(1, baseScale, baseScale)
    self:ApplyCurrentScale()
    self.Texture:SetTexture((location.kind == "worldLock" or location.kind == "recentLock")
        and "Interface\\Icons\\INV_Box_01" or "Interface\\Icons\\INV_Misc_Coin_01")
    self.Texture:SetTexCoord(0, 1, 0, 1)
    self.Texture:SetVertexColor(1, 1, 1, 1)
    self.Texture:SetAlpha(1)
    self.Texture:Show()
    if IsMarkPin(location) then
        self.Count:Hide()
    else
        self.Count:SetText(tostring(location.picks or 0))
        self.Count:SetTextColor(1, 1, 1, 1)
        self.Count:Show()
    end
    self:SetAlpha(1)
    self:Show()
end

function PinMixin:OnReleased()
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    self.location = nil
    self.locationX, self.locationY = nil, nil
    MapCanvasPinMixin.OnReleased(self)
end

function PinMixin:OnMouseEnter()
    ShowLocationTooltip(self)
end

function PinMixin:OnMouseLeave()
    GameTooltip:Hide()
end

_G[Addon.isDev and "ArtfulDodgerDevMapPinMixin" or "ArtfulDodgerMapPinMixin"] = PinMixin

local ProviderMixin = CreateFromMixins(MapCanvasDataProviderMixin)
function ProviderMixin:OnAdded(mapCanvas)
    MapCanvasDataProviderMixin.OnAdded(self, mapCanvas)
    self:RefreshAllData()
end

function ProviderMixin:OnRemoved(mapCanvas)
    self:RemoveAllData()
    MapCanvasDataProviderMixin.OnRemoved(self, mapCanvas)
end

function ProviderMixin:RemoveAllData()
    if self:GetMap() then self:GetMap():RemoveAllPinsByTemplate(PIN_TEMPLATE) end
end

function ProviderMixin:OnCanvasScaleChanged()
    local mapCanvas = self:GetMap()
    if not mapCanvas then return end
    local settings = Addon.db and Addon.db.settings
    if mapCanvas:IsShown() and settings and (settings.worldMapHaunts or settings.worldMapMarks) then
        local showHaunts, showMarks = MapLayerVisibility(mapCanvas, settings)
        if self.showHaunts ~= showHaunts or self.showMarks ~= showMarks then
            if InCombatLockdown() then
                refreshAfterCombat = true
            else
                Map:Refresh()
            end
        end
    end
    LayoutHauntPins(mapCanvas)
end

function ProviderMixin:OnCanvasSizeChanged()
    local mapCanvas = self:GetMap()
    if not mapCanvas then return end
    LayoutHauntPins(mapCanvas)
    local settings = Addon.db and Addon.db.settings
    local needsRefresh = self.showMarks
    if mapCanvas:IsShown() and settings and (settings.worldMapHaunts or settings.worldMapMarks) then
        local showHaunts, showMarks = MapLayerVisibility(mapCanvas, settings)
        needsRefresh = needsRefresh or self.showHaunts ~= showHaunts or self.showMarks ~= showMarks
    end
    if needsRefresh then
        if InCombatLockdown() then
            refreshAfterCombat = true
        else
            Map:Refresh()
        end
    end
end

local function PlaceMarkPins(mapCanvas, locations, width, height)
    if #locations == 0 then return end
    local currentScale = mapCanvas:GetCanvasScale()
    local minimum = mapCanvas:GetScaleForMinZoom()
    local detailScale = ZoomThreshold(mapCanvas, Addon.db.settings.worldMapMarkZoom) or minimum
    if not currentScale or currentScale <= 0 or not detailScale or detailScale <= 0 then return end

    local widthPixels, heightPixels = width * detailScale, height * detailScale
    local size = MARK_PIN_SIZE * locations[1].pin:GetScale() * currentScale + 2
    local occupied = {}
    local maxHalfWidth, maxHalfHeight = size / 2, size / 2
    local function AddPoint(x, y, halfWidth, halfHeight)
        local column, row = math.floor(x / size), math.floor(y / size)
        occupied[column] = occupied[column] or {}
        occupied[column][row] = occupied[column][row] or {}
        local points = occupied[column][row]
        points[#points + 1] = { x = x, y = y, halfWidth = halfWidth, halfHeight = halfHeight }
        maxHalfWidth, maxHalfHeight = math.max(maxHalfWidth, halfWidth), math.max(maxHalfHeight, halfHeight)
    end
    for pin in mapCanvas:EnumeratePinsByTemplate(PIN_TEMPLATE) do
        if pin.location and not IsMarkPin(pin.location) then
            local x, y = pin:GetPosition()
            if x and y then
                AddPoint(x * widthPixels, y * heightPixels,
                    pin:GetWidth() * pin:GetScale() * currentScale / 2 + 1,
                    pin:GetHeight() * pin:GetScale() * currentScale / 2 + 1)
            end
        end
    end
    local function IsAvailable(x, y)
        if x < 0 or x > widthPixels or y < 0 or y > heightPixels then return false end
        local column, row = math.floor(x / size), math.floor(y / size)
        local rangeX = math.ceil((size / 2 + maxHalfWidth) / size)
        local rangeY = math.ceil((size / 2 + maxHalfHeight) / size)
        for dx = -rangeX, rangeX do
            local nearby = occupied[column + dx]
            if nearby then
                for dy = -rangeY, rangeY do
                    for _, point in ipairs(nearby[row + dy] or {}) do
                        if math.abs(x - point.x) < size / 2 + point.halfWidth
                            and math.abs(y - point.y) < size / 2 + point.halfHeight then return false end
                    end
                end
            end
        end
        return true
    end
    local function FindPosition(x, y)
        if IsAvailable(x, y) then return x, y end
        for ring = 1, MARK_LAYOUT_RINGS do
            for dx = -ring, ring do
                for dy = -ring, ring do
                    if math.abs(dx) == ring or math.abs(dy) == ring then
                        local candidateX, candidateY = x + dx * size, y + dy * size
                        if IsAvailable(candidateX, candidateY) then return candidateX, candidateY end
                    end
                end
            end
        end
    end
    local overlapping = 0
    for _, location in ipairs(locations) do
        local originalX, originalY = location.x * widthPixels, location.y * heightPixels
        local x, y = FindPosition(originalX, originalY)
        if not x then
            overlapping = overlapping + 1
            x, y = originalX, originalY
        end
        AddPoint(x, y, size / 2, size / 2)
        location.pin:SetPosition(x / widthPixels, y / heightPixels)
    end
    if overlapping > 0 then
        Addon:Print(("%d Mark pins may overlap."):format(overlapping))
    end
end

local function AddMarkPins(mapCanvas, targetMapID)
    local canvas = mapCanvas:GetCanvas()
    local width, height = canvas:GetWidth(), canvas:GetHeight()
    local scale = mapCanvas:GetScaleForMaxZoom()
    if not width or not height or not scale or width <= 0 or height <= 0 or scale <= 0 then return end

    local projections, cells, locations = {}, {}, {}
    local recent = Addon.db.recent or {}
    for index = #recent, 1, -1 do
        local entry = Addon:GetRecent(index)
        local sourceMapID = tonumber(entry.mapID)
        local isPick = entry.recordType == ns.HistoryRecordTypes.Mark and entry.outcome == ns.HistoryOutcomes.Picked
        local isWorldLock = entry.recordType == ns.HistoryRecordTypes.Lockbox
            and entry.outcome == ns.HistoryOutcomes.LockboxOpened
            and tonumber(entry.worldObjectID) and tonumber(entry.worldObjectID) > 0
        if (isPick or isWorldLock) and sourceMapID and sourceMapID > 0 then
            if projections[sourceMapID] == nil then
                local left, right, top, bottom = MapProjection(sourceMapID, targetMapID)
                projections[sourceMapID] = left and { left, right, top, bottom } or false
            end
            local projection = projections[sourceMapID]
            if projection then
                local x, y = LocationPosition(entry.mapX, entry.mapY,
                    projection[1], projection[2], projection[3], projection[4])
                if x and y then
                    local cellX = math.floor(x * width * scale / MARK_PIN_SIZE)
                    local cellY = math.floor(y * height * scale / MARK_PIN_SIZE)
                    local column = cells[cellX]
                    if not column then
                        column = {}
                        cells[cellX] = column
                    end
                    local cell = column[cellY] or {}
                    column[cellY] = cell
                    local key, boxName
                    if isWorldLock then
                        local container = Addon.db.containers[ns.ContainerKey(entry.worldObjectID, true)]
                        boxName = container and container.name or entry.name
                        if type(boxName) ~= "string" or boxName == "" then
                            boxName = "Lockbox " .. entry.worldObjectID
                        end
                        key = "lockbox:" .. boxName
                    else
                        key = entry.npc and ("npc:" .. Addon.NpcKey(entry.npc, entry.diff)) or entry
                    end
                    local location = cell[key]
                    if not location then
                        location = {
                            kind = isWorldLock and "recentLock" or "recentPick",
                            picks = 0, entry = entry, boxName = boxName, x = x, y = y,
                        }
                        cell[key] = location
                        locations[#locations + 1] = location
                    end
                    location.picks = location.picks + 1
                end
            end
        end
    end
    for _, location in ipairs(locations) do
        local pin = mapCanvas:AcquirePin(PIN_TEMPLATE, location)
        location.pin = pin
        pin.locationX, pin.locationY = location.x, location.y
        pin:SetPosition(location.x, location.y)
        pin:Show()
    end
    PlaceMarkPins(mapCanvas, locations, width, height)
end

local function AddHauntPins(mapCanvas, targetMapID)
    local mapInfoCache, aggregates, worldAggregates = {}, {}, {}
    for mapKey, zones in pairs(Addon.db.locations or {}) do
        local sourceMapID = tonumber(mapKey)
        if sourceMapID and sourceMapID > 0 and type(zones) == "table" then
            local left, right, top, bottom = MapProjection(sourceMapID, targetMapID)
            if left then
                local groupMapID, groupResolved
                for _, subzones in pairs(zones) do
                    if type(subzones) == "table" then
                        for _, location in pairs(subzones) do
                            if type(location) == "table" and (tonumber(location.positionSamples) or 0) > 0 then
                                local x, y = LocationPosition(location.positionX, location.positionY,
                                    left, right, top, bottom)
                                if x and y then
                                    if not groupResolved then
                                        groupMapID = ChildMapOnTarget(sourceMapID, targetMapID, mapInfoCache)
                                        groupResolved = true
                                    end
                                    if groupMapID then
                                        local info = MapInfo(groupMapID, mapInfoCache)
                                        local groupName = info and info.name or location.zone or tostring(groupMapID)
                                        local aggregate = aggregates[groupMapID]
                                        if not aggregate then
                                            aggregate = NewLocationAggregate(groupMapID, groupName)
                                            aggregates[groupMapID] = aggregate
                                        end
                                        AddToAggregate(aggregate, location, x, y)
                                    else
                                        local pin = mapCanvas:AcquirePin(PIN_TEMPLATE, location)
                                        pin.locationX, pin.locationY = x, y
                                        pin:SetPosition(x, y)
                                        pin:Show()
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    for _, aggregate in pairs(aggregates) do
        aggregate.positionX = aggregate.weightedX / aggregate.positionSamples
        aggregate.positionY = aggregate.weightedY / aggregate.positionSamples
        aggregate.weightedX, aggregate.weightedY = nil, nil
        local pin = mapCanvas:AcquirePin(PIN_TEMPLATE, aggregate)
        pin.locationX, pin.locationY = aggregate.positionX, aggregate.positionY
        pin:SetPosition(aggregate.positionX, aggregate.positionY)
        pin:Show()
    end
    for _, group in ipairs(Addon:GetContainerGroups()) do
        if group.world then
            for mapKey, zones in pairs(group.locations) do
                local sourceMapID = tonumber(mapKey)
                local left, right, top, bottom
                if sourceMapID and sourceMapID > 0 then
                    left, right, top, bottom = MapProjection(sourceMapID, targetMapID)
                end
                if left then
                    local groupMapID = ChildMapOnTarget(sourceMapID, targetMapID, mapInfoCache)
                    for _, subzones in pairs(zones) do
                        for _, location in pairs(subzones) do
                            if (tonumber(location.positionSamples) or 0) > 0 then
                                local x, y = LocationPosition(location.positionX, location.positionY,
                                    left, right, top, bottom)
                                if x and y then
                                    if groupMapID then
                                        local byName = worldAggregates[groupMapID] or {}
                                        worldAggregates[groupMapID] = byName
                                        local aggregate = byName[group.name]
                                        if not aggregate then
                                            local info = MapInfo(groupMapID, mapInfoCache)
                                            aggregate = NewLocationAggregate(groupMapID,
                                                info and info.name or location.zone or tostring(groupMapID))
                                            aggregate.kind, aggregate.boxName = "worldLock", group.name
                                            byName[group.name] = aggregate
                                        end
                                        AddToAggregate(aggregate, location, x, y)
                                    else
                                        local pin = mapCanvas:AcquirePin(PIN_TEMPLATE, location)
                                        pin.locationX, pin.locationY = x, y
                                        pin:SetPosition(x, y)
                                        pin:Show()
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    for _, byName in pairs(worldAggregates) do
        for _, aggregate in pairs(byName) do
            aggregate.positionX = aggregate.weightedX / aggregate.positionSamples
            aggregate.positionY = aggregate.weightedY / aggregate.positionSamples
            aggregate.weightedX, aggregate.weightedY = nil, nil
            local pin = mapCanvas:AcquirePin(PIN_TEMPLATE, aggregate)
            pin.locationX, pin.locationY = aggregate.positionX, aggregate.positionY
            pin:SetPosition(aggregate.positionX, aggregate.positionY)
            pin:Show()
        end
    end
end

local function RebuildPins(self)
    self:RemoveAllData()
    self.showHaunts, self.showMarks = false, false
    refreshAfterCombat = false
    local mapCanvas = self:GetMap()
    if not mapCanvas or not mapCanvas:IsShown() then return end
    local settings = Addon.db and Addon.db.settings
    if not settings or not (settings.worldMapHaunts or settings.worldMapMarks) then return end

    local targetMapID = mapCanvas:GetMapID()
    if not targetMapID then return end
    -- AcquirePin updates protected mouse passthrough settings on current clients.
    if InCombatLockdown() then
        refreshAfterCombat = true
        return
    end
    self.showHaunts, self.showMarks = MapLayerVisibility(mapCanvas, settings, true)
    if self.showHaunts then ns.Profiler:Measure("haunt pins", AddHauntPins, mapCanvas, targetMapID) end
    LayoutHauntPins(mapCanvas)
    if self.showMarks then ns.Profiler:Measure("mark pins", AddMarkPins, mapCanvas, targetMapID) end
end

-- Blizzard can request several refreshes in one frame (map change, show, resize); build once on the next.
function ProviderMixin:RefreshAllData()
    self:RemoveAllData()
    Map:Refresh()
end

function Map:Attach()
    if not (WorldMapFrame and type(WorldMapFrame.AddDataProvider) == "function") then return end
    if not (MapCanvasDataProviderMixin and MapCanvasPinMixin) then return end
    if provider then return end

    provider = CreateFromMixins(ProviderMixin)
    WorldMapFrame:AddDataProvider(provider)
    if not mapShowHooked and type(WorldMapFrame.HookScript) == "function" then
        WorldMapFrame:HookScript("OnShow", function()
            EnsureMapButton()
            Map:Refresh()
        end)
        WorldMapFrame:HookScript("OnHide", function()
            selectedLocation = nil
            locationZoomGeneration = locationZoomGeneration + 1
            refreshAfterCombat = false
            provider:RemoveAllData()
        end)
        mapShowHooked = true
    end
    hooksecurefunc(WorldMapFrame, "OnMapChanged", PositionMapButton)
    if WorldMapFrame:IsShown() then EnsureMapButton() end
end

function Map:Refresh()
    UpdateMapButton()
    local mapCanvas = provider and provider:GetMap()
    if not mapCanvas or not mapCanvas:IsShown() or refreshPending then return end

    refreshPending = true
    local generation = refreshGeneration
    C_Timer.After(0, function()
        if generation ~= refreshGeneration then return end
        refreshPending = false
        Map:RefreshNow()
    end)
end

function Map:RefreshNow()
    refreshGeneration = refreshGeneration + 1
    refreshPending = false
    if provider and provider:GetMap() then
        ns.Profiler:Measure("map refresh (total)", RebuildPins, provider)
    end
end

function Map:GetPinCount()
    local mapCanvas = provider and provider:GetMap()
    local count = 0
    if mapCanvas then
        for _ in mapCanvas:EnumeratePinsByTemplate(PIN_TEMPLATE) do count = count + 1 end
    end
    return count
end

function Map:OpenLocation(mapID, subzone, positionX, positionY, location)
    mapID = tonumber(mapID)
    if not mapID or mapID <= 0 then return end
    locationZoomGeneration = locationZoomGeneration + 1
    local generation = locationZoomGeneration
    positionX, positionY = tonumber(positionX), tonumber(positionY)
    if not positionX or not positionY
        or positionX < MIN_MAP_COORDINATE or positionX > MAX_MAP_COORDINATE
        or positionY < MIN_MAP_COORDINATE or positionY > MAX_MAP_COORDINATE then
        positionX, positionY = nil, nil
    end
    if not (C_Map and type(C_Map.OpenWorldMap) == "function") then
        Addon:Print("World map navigation is unavailable on this client.")
        return
    end

    local previousLocation = selectedLocation
    selectedLocation = location
    local ok, err = pcall(C_Map.OpenWorldMap, mapID)
    if not ok then
        selectedLocation = previousLocation
        Addon:Print(("Could not open map %d: %s"):format(mapID, tostring(err)))
        return
    end
    self:Refresh()

    if positionX and ((type(subzone) == "string" and subzone ~= "")
        or (location and location.kind == "worldLock")) then
        C_Timer.After(0, function()
            local worldMap = WorldMapFrame
            if generation ~= locationZoomGeneration or not worldMap or not worldMap:IsShown()
                or worldMap:GetMapID() ~= mapID then
                return
            end

            if type(worldMap.GetScaleForMaxZoom) ~= "function" then
                Addon:Print("World map zoom is unavailable on this client.")
                return
            end
            local scale = worldMap:GetScaleForMaxZoom()
            if type(worldMap.InstantPanAndZoom) == "function" then
                worldMap:InstantPanAndZoom(scale, positionX, positionY, true)
            elseif worldMap.ScrollContainer
                and type(worldMap.ScrollContainer.InstantPanAndZoom) == "function"
                and type(worldMap.PanTo) == "function" then
                worldMap.ScrollContainer:InstantPanAndZoom(scale, positionX, positionY)
                worldMap:PanTo(positionX, positionY)
            else
                Addon:Print("World map zoom is unavailable on this client.")
            end
        end)
    end
end

function Map:Debug()
    local lines = {}
    local worldMap = provider and provider:GetMap()
    if not worldMap then
        lines[1] = "Map provider is not attached."
    else
        local count, markPins, recentLifts, recentLocks = 0, 0, 0, 0
        for pin in worldMap:EnumeratePinsByTemplate(PIN_TEMPLATE) do
            count = count + 1
            if pin.location and pin.location.kind == "recentPick" then
                markPins = markPins + 1
                recentLifts = recentLifts + pin.location.picks
            elseif pin.location and pin.location.kind == "recentLock" then
                markPins = markPins + 1
                recentLocks = recentLocks + pin.location.picks
            end
            if count == 1 then
                local x, y = pin:GetPosition()
                local texture = pin.Texture
                lines[#lines + 1] = "Map: " .. tostring(worldMap:GetMapID())
                lines[#lines + 1] = "Position: " .. tostring(x) .. ", " .. tostring(y)
                lines[#lines + 1] = ("Frame: %.0fx%.0f shown=%s alpha=%s"):format(
                    pin:GetWidth(), pin:GetHeight(), tostring(pin:IsShown()), tostring(pin:GetAlpha()))
                lines[#lines + 1] = "Layer: " .. tostring(pin:GetFrameStrata())
                    .. " / " .. tostring(pin:GetFrameLevel())
                lines[#lines + 1] = "Texture: " .. tostring(texture and texture:GetTexture())
                lines[#lines + 1] = "Texture shown=" .. tostring(texture and texture:IsShown())
                    .. " alpha=" .. tostring(texture and texture:GetAlpha())
            end
        end
        lines[#lines + 1] = "Active pins: " .. tostring(count)
        lines[#lines + 1] = ("Mark pins: %d (%d lifts, %d lockboxes)"):format(
            markPins, recentLifts, recentLocks)
        lines[#lines + 1] = "Haunt pins visible: " .. tostring(provider.showHaunts == true)
        lines[#lines + 1] = "Mark pins visible: " .. tostring(provider.showMarks == true)
        if worldMap:IsShown() then
            local scale = worldMap:GetCanvasScale()
            local scroll = worldMap.ScrollContainer
            local levels = scroll and scroll.zoomLevels
            if type(levels) == "table" and #levels > 0 and scale
                and type(scroll.GetZoomLevelIndexForScale) == "function" then
                lines[#lines + 1] = ("Zoom level: %d / %d"):format(scroll:GetZoomLevelIndexForScale(scale), #levels)
            end
            lines[#lines + 1] = "Canvas scale: " .. tostring(scale)
                .. " (min " .. tostring(worldMap:GetScaleForMinZoom())
                .. ", max " .. tostring(worldMap:GetScaleForMaxZoom()) .. ")"
        end
    end
    lines[#lines + 1] = "Haunt pins enabled: " .. tostring(Addon.db.settings.worldMapHaunts)
    lines[#lines + 1] = "Mark pins enabled: " .. tostring(Addon.db.settings.worldMapMarks)
    local output = table.concat(lines, "\n")
    if ns.UI and type(ns.UI.ShowText) == "function" then
        ns.UI:ShowText(output)
    else
        Addon:Print(output)
    end
end

function Map:Init()
    Addon:RegisterMessage(ns.Events.Loot.PickRecorded, self, "Refresh")
    Addon:RegisterMessage(ns.Events.Loot.ContainerRecorded, self, "Refresh")
    Addon:RegisterMessage(ns.Events.Loot.AttributionChanged, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.AttemptRecorded, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.RecordsDeleted, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.Reset, self, "OnHistoryReset")

    self:Attach()
    local events = CreateFrame("Frame")
    events:RegisterEvent("ADDON_LOADED")
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    events:SetScript("OnEvent", function(_, event, loadedAddon)
        if event == "PLAYER_REGEN_ENABLED" and refreshAfterCombat then
            self:RefreshNow()
        elseif event == "ADDON_LOADED"
            and (loadedAddon == "Blizzard_WorldMap" or loadedAddon == "Blizzard_MapCanvas") then
            self:Attach()
        end
    end)
end

function Map:OnHistoryReset()
    selectedLocation = nil
    locationZoomGeneration = locationZoomGeneration + 1
    self:Refresh()
end

SLASH_ADLMAP1 = "/adlmap"
SlashCmdList["ADLMAP"] = function() Map:Debug() end
