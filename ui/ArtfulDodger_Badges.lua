--==============================================================
--  ui/ArtfulDodger_Badges.lua
--  Target frame + nameplate badge.
--  Reads spawn state only; never writes to it. Loads after Core
--  so ns.Addon and ns.Readable exist.
--==============================================================
local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local Badges = {}
ns.Badges = Badges

local PickpocketStates = ns.PickpocketStates
local BadgePositions = ns.BadgePositions
local BadgeLimits = ns.BadgeLimits
-- Gap between an auto anchor and the badge.
local AUTO_ANCHOR_GAP = 4
-- A base offset plus the player's adjustment can reach twice the slider range.
local MAX_TOTAL_OFFSET = BadgeLimits.MaxOffset * 2
local TEXT  = { [PickpocketStates.Robbed] = ns.Voice.emptied }
local COLOR = { [PickpocketStates.Robbed] = { 0.60, 0.60, 0.60 } }

-- nameplate frames are recycled; cache one fontstring per parent frame
local attached = setmetatable({}, { __mode = "k" })
local icons = setmetatable({}, { __mode = "k" })
local borders = setmetatable({}, { __mode = "k" })
local cooldowns = setmetatable({}, { __mode = "k" })
local pickpocketIcon = "Interface\\Icons\\Ability_Sap"
if C_Spell and type(C_Spell.GetSpellTexture) == "function" then
    local ok, texture = pcall(C_Spell.GetSpellTexture, ns.ClientCompatibility.pickpocketSpellID)
    if ok and texture then pickpocketIcon = texture end
end

--========== state lookup ==========
local function GetState(unit)
    return Addon:GetPickpocketState(unit)
end

local function BadgeFor(parent, anchor, point, relativePoint, x, y)
    local fs = attached[parent]
    if not fs then
        fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        attached[parent] = fs
    end
    fs:ClearAllPoints()
    fs:SetPoint(point, anchor, relativePoint, x, y)
    return fs
end

local function Hide(parent)
    local fs = parent and attached[parent]
    if fs then fs:Hide() end
    local icon = parent and icons[parent]
    if icon then icon:Hide() end
    local border = parent and borders[parent]
    if border then border:Hide() end
    local cooldown = parent and cooldowns[parent]
    if cooldown then cooldown:Hide() end
end

local function Apply(fs, state)
    if state == PickpocketStates.Likely then
        if fs then fs:Hide() end
        return
    end
    local label = state and TEXT[state]
    if not label then
        if fs then fs:Hide() end
        return
    end
    local c = COLOR[state]
    fs:SetText(label)
    fs:SetTextColor(c[1], c[2], c[3])
    fs:Show()
end

local function IconFor(parent, anchor, point, relativePoint, x, y, configuredSize)
    local icon = icons[parent]
    if not icon then
        icon = parent:CreateTexture(nil, "OVERLAY")
        ns.ApplyRoundMask(parent, icon)
        icons[parent] = icon
    end
    local size = tonumber(configuredSize) or BadgeLimits.DefaultIconSize
    size = math.max(BadgeLimits.MinIconSize, math.min(BadgeLimits.MaxIconSize, size))
    icon:SetSize(size, size)
    icon:ClearAllPoints()
    icon:SetPoint(point, anchor, relativePoint, x, y)
    icon:SetTexture(pickpocketIcon)
    return icon
end

local function BorderFor(parent, icon)
    local border = borders[parent]
    if not border then
        border = parent:CreateTexture(nil, "OVERLAY", nil, -1)
        border:SetColorTexture(1, 0.72, 0.05, 1)
        ns.ApplyRoundMask(parent, border)
        borders[parent] = border
    end
    border:ClearAllPoints()
    border:SetPoint("CENTER", icon, "CENTER")
    border:SetSize(icon:GetWidth() + 4, icon:GetHeight() + 4)
    return border
end

local function CooldownFor(parent, icon)
    local cooldown = cooldowns[parent]
    if not cooldown then
        cooldown = CreateFrame("Cooldown", nil, parent, "CooldownFrameTemplate")
        cooldown:SetAllPoints(icon)
        -- Masks don't clip the cooldown sweep, so it needs its own round texture.
        if cooldown.SetSwipeTexture then
            cooldown:SetSwipeTexture(ns.ROUND_MASK_TEXTURE)
            cooldown:SetSwipeColor(0, 0, 0, 0.8)
        end
        if cooldown.SetUseCircularEdge then
            cooldown:SetUseCircularEdge(true)
        end
        if cooldown.SetHideCountdownNumbers then
            cooldown:SetHideCountdownNumbers(false)
        end
        cooldowns[parent] = cooldown
    end
    return cooldown
end

local function BadgeAnchor(position, baseHorizontalOffset, horizontalAdjustment, verticalOffset)
    local horizontalOffset = (tonumber(baseHorizontalOffset) or 0)
        + (tonumber(horizontalAdjustment) or 0)
    horizontalOffset = math.max(-MAX_TOTAL_OFFSET, math.min(MAX_TOTAL_OFFSET, horizontalOffset))
    verticalOffset = tonumber(verticalOffset) or 0
    verticalOffset = math.max(-BadgeLimits.MaxOffset, math.min(BadgeLimits.MaxOffset, verticalOffset))
    local point, relativePoint
    if position == BadgePositions.Top then
        point, relativePoint = "BOTTOM", "TOP"
    elseif position == BadgePositions.Bottom then
        point, relativePoint = "TOP", "BOTTOM"
    elseif position == BadgePositions.Left then
        point, relativePoint = "RIGHT", "LEFT"
    else
        point, relativePoint = "LEFT", "RIGHT"
    end
    return point, relativePoint, horizontalOffset, verticalOffset
end

local function UsableAnchor(frame)
    if not frame or type(frame.IsShown) ~= "function" or type(frame.GetNumPoints) ~= "function" then
        return false
    end
    local ok, usable = pcall(function() return frame:IsShown() and frame:GetNumPoints() > 0 end)
    return ok and usable
end

local function AutoAnchor(parent, isNameplate)
    if isNameplate then
        local levelDiff = parent.PlayerLevelDiffFrame
        if UsableAnchor(levelDiff) and type(levelDiff.GetPoint) == "function" then
            local interfaceVersion = tonumber(ns.ClientCompatibility.interfaceVersion) or 0
            if interfaceVersion >= 16000 and interfaceVersion < 17000 then
                return levelDiff
            end
            local ok, relativePoint = pcall(function()
                local _, _, point = levelDiff:GetPoint()
                return point
            end)
            if ok and type(relativePoint) == "string" and relativePoint:find("RIGHT") then
                return levelDiff
            end
        end
        if UsableAnchor(parent.LevelFrame) then return parent.LevelFrame end
        local healthBar = parent.HealthBarsContainer and parent.HealthBarsContainer.healthBar
            or parent.healthBar
        if healthBar and UsableAnchor(healthBar.bgTexture) then return healthBar.bgTexture end
        if UsableAnchor(parent.HealthBarsContainer) then return parent.HealthBarsContainer end
        if UsableAnchor(healthBar) then return healthBar end
    else
        local texture = parent.TargetFrameContainer and parent.TargetFrameContainer.FrameTexture
            or parent.textureFrame and parent.textureFrame.texture
        if UsableAnchor(texture) then return texture end
    end
    return parent
end

local function SetBadge(parent, anchorParent, unit, enabledKey, positionKey, sizeKey,
    baseHorizontalOffsetKey, horizontalOffsetKey, verticalOffsetKey)
    local settings = Addon.db and Addon.db.settings
    if not parent then return end
    if not settings or not settings[enabledKey] then Hide(parent); return end
    if not unit then Hide(parent); return end
    local auto = settings[positionKey] == BadgePositions.Auto
    local anchor = auto and AutoAnchor(anchorParent, enabledKey == "nameplateBadge") or anchorParent
    local point, relativePoint, x, y = BadgeAnchor(
        settings[positionKey], auto and AUTO_ANCHOR_GAP or settings[baseHorizontalOffsetKey],
        settings[horizontalOffsetKey], settings[verticalOffsetKey])
    local state, remaining, duration, confirmed = GetState(unit)
    local border = borders[parent]
    if border then border:Hide() end
    if state == PickpocketStates.Likely then
        local fs = attached[parent]
        if fs then fs:Hide() end
        local cooldown = cooldowns[parent]
        if cooldown then cooldown:Hide() end
        local icon = IconFor(parent, anchor, point, relativePoint, x, y, settings[sizeKey])
        icon:Show()
        if not confirmed then BorderFor(parent, icon):Show() end
        return
    end
    if state == PickpocketStates.Cooldown then
        local fs = attached[parent]
        if fs then fs:Hide() end
        local icon = IconFor(parent, anchor, point, relativePoint, x, y, settings[sizeKey])
        icon:Show()
        local cooldown = CooldownFor(parent, icon)
        cooldown:SetCooldown(GetTime() - (duration - remaining), duration)
        cooldown:Show()
        return
    end
    local cooldown = cooldowns[parent]
    if cooldown then cooldown:Hide() end
    local icon = icons[parent]
    if icon then icon:Hide() end
    if state == PickpocketStates.Robbed then
        Apply(BadgeFor(parent, anchor, point, relativePoint, x, y), state)
    else
        local fs = attached[parent]
        if fs then fs:Hide() end
    end
end

--========== plates ==========
local function PlateFrame(unit)
    return C_NamePlate and C_NamePlate.GetNamePlateForUnit(unit)
end

local overlays = setmetatable({}, { __mode = "k" })
local plateTokens = {}

local function OverlayFor(parent)
    local overlay = overlays[parent]
    if not overlay then
        overlay = CreateFrame("Frame", nil, parent)
        overlay:SetAllPoints(parent)
        overlay:EnableMouse(false)
        overlays[parent] = overlay
    end
    overlay:SetFrameLevel(parent:GetFrameLevel() + 10)
    return overlay
end

local function PlateAnchor(plate)
    local unitFrame = plate.UnitFrame
    if unitFrame and unitFrame:IsShown() then
        local alpha = unitFrame:GetAlpha()
        if not (type(issecretvalue) == "function" and issecretvalue(alpha))
            and type(alpha) == "number" and alpha > 0 then
            return unitFrame
        end
    end
    return plate
end

local function DescribePlate(plate, settings)
    local parent = PlateAnchor(plate)
    local function Name(frame)
        if not frame then return "none" end
        if frame == parent then return "parent" end
        if frame == parent.PlayerLevelDiffFrame then return "PlayerLevelDiffFrame" end
        if frame == parent.LevelFrame then return "LevelFrame" end
        local healthBar = parent.HealthBarsContainer and parent.HealthBarsContainer.healthBar
            or parent.healthBar
        if healthBar and frame == healthBar.bgTexture then return "healthBar.bgTexture" end
        if frame == parent.HealthBarsContainer then return "HealthBarsContainer" end
        if frame == healthBar then return "healthBar" end
        return "other"
    end
    local function Details(frame)
        if not frame then return "missing" end
        local function Read(fn)
            local ok, value = pcall(fn)
            if not ok then return "error:" .. tostring(value) end
            if type(issecretvalue) == "function" and issecretvalue(value) then return "secret" end
            return tostring(value)
        end
        return "shown:" .. Read(function() return frame:IsShown() end)
            .. ",points:" .. Read(function() return frame:GetNumPoints() end)
            .. ",relative:" .. Read(function() local _, _, point = frame:GetPoint(); return point end)
    end
    local icon = icons[overlays[plate]]
    local actualAnchor
    if icon then
        local ok, anchor = pcall(function() local _, relativeTo = icon:GetPoint(); return relativeTo end)
        if ok then actualAnchor = anchor end
    end
    return "mode=" .. tostring(settings.nameplateBadgePosition)
        .. " offset=" .. tostring(settings.nameplateBadgeHorizontalOffset)
        .. " auto=" .. Name(AutoAnchor(parent, true)) .. " icon=" .. Name(actualAnchor)
        .. " levelDiff=" .. Details(parent.PlayerLevelDiffFrame)
        .. " level=" .. Details(parent.LevelFrame)
end

function Badges:DescribePlate(unit)
    local parent = PlateFrame(unit)
    if not parent then return "no nameplate" end
    return DescribePlate(parent, Addon.db and Addon.db.settings or {})
end

local watchedPlates = setmetatable({}, { __mode = "k" })
local pendingPlates = setmetatable({}, { __mode = "k" })

local function SchedulePlateRefresh(parent)
    local settings = Addon.db and Addon.db.settings
    if not settings or not settings.nameplateBadge or settings.nameplateBadgePosition ~= BadgePositions.Auto
        or pendingPlates[parent] then return end
    pendingPlates[parent] = true
    C_Timer.After(0, function()
        pendingPlates[parent] = nil
        local unit = parent.unit
        local plate = type(unit) == "string" and PlateFrame(unit)
        if plate and plate.UnitFrame == parent then
            Badges:RefreshPlate(unit)
        end
    end)
end

local function WatchPlate(parent)
    if watchedPlates[parent] then return end
    watchedPlates[parent] = true
    for _, key in ipairs({ "LevelFrame", "PlayerLevelDiffFrame" }) do
        local level = parent[key]
        if level and type(level.HookScript) == "function" then
            pcall(level.HookScript, level, "OnShow", function() SchedulePlateRefresh(parent) end)
            pcall(level.HookScript, level, "OnHide", function() SchedulePlateRefresh(parent) end)
        end
    end
    if type(hooksecurefunc) == "function" and type(parent.UpdateAnchors) == "function" then
        pcall(hooksecurefunc, parent, "UpdateAnchors", SchedulePlateRefresh)
    end
end

function Badges:RefreshPlate(unit)
    local plate = PlateFrame(unit)
    if not plate then return end
    if plate.UnitFrame then WatchPlate(plate.UnitFrame) end
    SetBadge(OverlayFor(plate), PlateAnchor(plate), unit, "nameplateBadge", "nameplateBadgePosition",
        "nameplateBadgeIconSize", "nameplateBadgePadding",
        "nameplateBadgeHorizontalOffset", "nameplateBadgeVerticalOffset")
end

function Badges:HidePlate(unit)
    local plate = plateTokens[unit] or PlateFrame(unit)
    plateTokens[unit] = nil
    if plate then Hide(overlays[plate]) end
end

--========== target ==========
local targetParent

local function RefreshTarget()
    local replacement = _G.EllesmereUIUnitFrames_Target
    local frame = replacement and replacement:IsShown() and replacement or TargetFrame
    local parent = frame == replacement and frame and OverlayFor(frame) or frame
    if targetParent and targetParent ~= parent then Hide(targetParent) end
    targetParent = parent
    if not parent then return end
    if not UnitExists("target") then Hide(parent); return end
    SetBadge(parent, frame, "target", "targetBadge", "targetBadgePosition",
        "targetBadgeIconSize", "targetBadgePadding",
        "targetBadgeHorizontalOffset", "targetBadgeVerticalOffset")
end

local function RefreshCurrent()
    RefreshTarget()
    if UnitExists("target") then Badges:RefreshPlate("target") end
    if UnitExists("mouseover") then Badges:RefreshPlate("mouseover") end
end

local function PlateUnit(plate)
    if type(plate.GetUnit) == "function" then
        local ok, unit = pcall(plate.GetUnit, plate)
        if ok and type(unit) == "string" then return unit end
    end
    return plate.unitToken or plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
end

local function RefreshAllPlates()
    if C_NamePlate and type(C_NamePlate.GetNamePlates) == "function" then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        if ok and type(plates) == "table" then
            for _, plate in ipairs(plates) do
                local unit = PlateUnit(plate)
                if type(unit) == "string" then Badges:RefreshPlate(unit) end
            end
            return
        end
    end
    if not (C_NamePlate and C_NamePlate.GetNumNameplateNodes) then return end
    local ok, n = pcall(C_NamePlate.GetNumNameplateNodes)
    if not ok or not n then return end
    for i = 1, n do
        local ok2, plat = pcall(C_NamePlate.GetNamePlateNodeByIndex, i)
        local uf = ok2 and plat and plat.Unit
        if uf and type(uf.GetUnit) == "function" then
            local ok3, unit = pcall(uf.GetUnit, uf)
            if ok3 and unit then Badges:RefreshPlate(unit) end
        end
    end
end

--========== events ==========
local function HandleEvent(event, arg1)
    if event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        RefreshCurrent()
        C_Timer.After(0, RefreshTarget)
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        plateTokens[arg1] = PlateFrame(arg1)
        Badges:RefreshPlate(arg1)
        local plate = plateTokens[arg1]
        C_Timer.After(0, function()
            if plate and plateTokens[arg1] == plate and PlateFrame(arg1) == plate then
                Badges:RefreshPlate(arg1)
            end
        end)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        Badges:HidePlate(arg1)
    elseif event == "UNIT_FLAGS" or event == "UNIT_FACTION" then
        if arg1 == "target" then
            RefreshTarget()
            Badges:RefreshPlate(arg1)
        elseif type(arg1) == "string" and arg1:match("^nameplate%d+$") then
            Badges:RefreshPlate(arg1)
        end
    elseif event == "UI_ERROR_MESSAGE" then
        C_Timer.After(0.1, function()      -- let Core learn pocketlessness first
            RefreshTarget()
            RefreshAllPlates()
        end)
    end
end

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event, arg1)
    local ok, err = pcall(HandleEvent, event, arg1)
    if not ok and not Badges.errored then
        Badges.errored = true
        Addon:Print("|cffff2020badge error|r " .. tostring(err))
    end
end)


function Badges:Init()
    for _, e in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_ENTERING_WORLD",
                         "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED",
                         "UNIT_FLAGS", "UNIT_FACTION",
                         "UI_ERROR_MESSAGE" }) do
        f:RegisterEvent(e)
    end
    Addon:RegisterMessage(ns.Events.Loot.PickRecorded, self, "OnPickRecorded")
    Addon:RegisterMessage(ns.Events.Loot.AttributionChanged, self, "Refresh")
    Addon:RegisterMessage(ns.Events.History.RecordsDeleted, self, "Refresh")
    RefreshCurrent()
    Addon:Debug("badges ready")
end

function Badges:OnPickRecorded(rec)
    RefreshCurrent()
    RefreshAllPlates()
    if not rec then return end

    local duration = Addon:GetPocketRefreshSeconds(rec.npc, rec.diff, rec.mapID)
    C_Timer.After(duration + 0.25, function()
        RefreshCurrent()
        RefreshAllPlates()
    end)
end

function Badges:Refresh()
    RefreshCurrent()
    RefreshAllPlates()
end