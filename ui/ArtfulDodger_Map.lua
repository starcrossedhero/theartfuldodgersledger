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

local function UpdateMapButtonTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(Addon.title, 1, 1, 1)
    GameTooltip:AddLine(Addon.db.settings.worldMap and "Click to hide map pins" or "Click to show map pins",
        1, 1, 1)
    GameTooltip:Show()
end

local function UpdateMapButton()
    if not mapButton then return end
    mapButton.icon:SetDesaturated(not Addon.db.settings.worldMap)
    mapButton.icon:SetAlpha(Addon.db.settings.worldMap and 1 or 0.5)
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
    button:RegisterForClicks("LeftButtonUp")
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
    button:SetScript("OnClick", function(self)
        Addon.db.settings.worldMap = not Addon.db.settings.worldMap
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

local function LayoutPins(mapCanvas)
    local canvas = mapCanvas:GetCanvas()
    local width, height = canvas:GetWidth(), canvas:GetHeight()
    local canvasScale = mapCanvas:GetCanvasScale()
    if not width or not height or not canvasScale then return end
    if width <= 0 or height <= 0 or canvasScale <= 0 then return end

    local pins = {}
    for pin in mapCanvas:EnumeratePinsByTemplate(PIN_TEMPLATE) do
        if pin.locationX and pin.locationY then
            pin:ApplyCurrentScale()
            pins[#pins + 1] = pin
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

local function LocationPosition(location, left, right, top, bottom)
    local x, y = tonumber(location.positionX), tonumber(location.positionY)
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

local function ShowLocationTooltip(pin)
    local location = pin.location
    if not location then return end

    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    GameTooltip:SetText(location.boxName or location.displayName or location.subzone or location.zone or "Known Haunt")
    if location.kind == "worldLock" then
        local place = location.subzone or location.zone
        if place then GameTooltip:AddLine(place, 0.75, 0.75, 0.75) end
        if location.subzone and location.zone and location.subzone ~= location.zone then
            GameTooltip:AddLine(location.zone, 0.75, 0.75, 0.75)
        end
        GameTooltip:AddLine("Average player position when lockboxes were cracked", 0.7, 0.7, 0.7)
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
    if isSelected then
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
    self.Texture:SetTexture(location.kind == "worldLock"
        and "Interface\\Icons\\INV_Box_01" or "Interface\\Icons\\INV_Misc_Coin_01")
    self.Texture:SetTexCoord(0, 1, 0, 1)
    self.Texture:SetVertexColor(1, 1, 1, 1)
    self.Texture:SetAlpha(1)
    self.Texture:Show()
    self.Count:SetText(tostring(location.picks or 0))
    self.Count:SetTextColor(1, 1, 1, 1)
    self.Count:Show()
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
    LayoutPins(self:GetMap())
end

function ProviderMixin:OnCanvasSizeChanged()
    LayoutPins(self:GetMap())
end

function ProviderMixin:RefreshAllData()
    self:RemoveAllData()
    refreshAfterCombat = false
    local mapCanvas = self:GetMap()
    if not mapCanvas or not mapCanvas:IsShown() then return end
    if not (Addon.db and Addon.db.settings and Addon.db.settings.worldMap) then return end

    local targetMapID = mapCanvas:GetMapID()
    if not targetMapID then return end
    -- AcquirePin updates protected mouse passthrough settings on current clients.
    if InCombatLockdown() then
        refreshAfterCombat = true
        return
    end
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
                                local x, y = LocationPosition(location, left, right, top, bottom)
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
                                        local pin = self:GetMap():AcquirePin(PIN_TEMPLATE, location)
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
        local pin = self:GetMap():AcquirePin(PIN_TEMPLATE, aggregate)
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
                                local x, y = LocationPosition(location, left, right, top, bottom)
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
    LayoutPins(mapCanvas)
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
            Map:RefreshNow()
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
    if provider and provider:GetMap() then provider:RefreshAllData() end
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
    self:RefreshNow()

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
        local count = 0
        for pin in worldMap:EnumeratePinsByTemplate(PIN_TEMPLATE) do
            count = count + 1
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
    end
    lines[#lines + 1] = "Map display enabled: " .. tostring(Addon.db.settings.worldMap)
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
