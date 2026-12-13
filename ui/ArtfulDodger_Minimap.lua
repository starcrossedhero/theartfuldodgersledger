local _, ns = ...
local Addon = ns.Addon
if not Addon then return end
local UI = ns.UI

local minimapButton

local function MinimapButtonAngle()
    local position = Addon.db.settings.ledgerButtonPosition
    if type(position) == "table" then
        if type(position.angle) == "number" then return position.angle end
        if type(position.x) == "number" and type(position.y) == "number"
            and (position.x ~= 0 or position.y ~= 0) then
            position.angle = math.atan2(position.y, position.x)
            return position.angle
        end
    end
    return math.rad(135)
end

local function PositionMinimapButton()
    if not minimapButton or minimapButton:GetParent() ~= Minimap then return end
    local angle = MinimapButtonAngle()
    local x, y = math.cos(angle), math.sin(angle)
    if type(GetMinimapShape) == "function" and GetMinimapShape() == "SQUARE" then
        local scale = math.max(math.abs(x), math.abs(y))
        x, y = x / scale, y / scale
    end
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER",
        x * (Minimap:GetWidth() / 2 + 5), y * (Minimap:GetHeight() / 2 + 5))
end

function UI:IsMinimapButtonEnabled()
    local setting = Addon.db.settings.minimapButton
    if setting ~= nil then return setting end
    -- Preserve the previous default until the user chooses a setting, including late-loaded minimap addons.
    local isAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
    return not rawget(_G, "AddonCompartmentFrame")
        or (isAddOnLoaded and isAddOnLoaded("EllesmereUIMinimap")) or false
end

local function CreateMinimapButton()
    if minimapButton or not Minimap then return end

    local button = CreateFrame("Button", "ArtfulDodgerMinimapButton", Minimap)
    minimapButton = button
    button:SetSize(24, 24)
    button:SetFrameStrata("HIGH")
    button:RegisterForDrag("RightButton")
    button:RegisterForClicks("LeftButtonUp")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    button.icon = icon
    icon:SetSize(20, 20)
    icon:ClearAllPoints()
    icon:SetPoint("CENTER", button, "CENTER")
    local iconMask = button:CreateMaskTexture()
    iconMask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    iconMask:SetAllPoints(icon)
    icon:AddMaskTexture(iconMask)

    local border = button:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints(button)
    border:SetColorTexture(0.72, 0.62, 0.38, 1)
    local borderMask = button:CreateMaskTexture()
    borderMask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    borderMask:SetAllPoints(border)
    border:AddMaskTexture(borderMask)
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    PositionMinimapButton()
    Minimap:HookScript("OnSizeChanged", PositionMinimapButton)
    button:SetScript("OnDragStart", function(self)
        if self:GetParent() ~= Minimap then return end
        self:SetScript("OnUpdate", function(self)
            if self:GetParent() ~= Minimap then
                self:SetScript("OnUpdate", nil)
                return
            end
            local minimapX, minimapY = Minimap:GetCenter()
            if not minimapX or not minimapY then return end
            local cursorX, cursorY = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            local x, y = cursorX / scale - minimapX, cursorY / scale - minimapY
            if x == 0 and y == 0 then return end
            local position = Addon.db.settings.ledgerButtonPosition
            if type(position) ~= "table" then position = {} end
            position.angle = math.atan2(y, x)
            Addon.db.settings.ledgerButtonPosition = position
            PositionMinimapButton()
        end)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)
    button:SetScript("OnClick", function() UI:Toggle() end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(Addon.title, 1, 1, 1)
        GameTooltip:AddLine("Click to open", 1, 1, 1)
        if self:GetParent() == Minimap then
            GameTooltip:AddLine("Right-click and drag to move", 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function UI:RefreshMinimapButton()
    if self:IsMinimapButtonEnabled() then
        CreateMinimapButton()
        if minimapButton then
            PositionMinimapButton()
            minimapButton:Show()
        end
    elseif minimapButton then
        minimapButton:Hide()
    end
end
