local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local Options = {}
ns.Options = Options

local SESSION_RESET = "ADL_CONFIRM_SESSION_RESET"
local HISTORY_RESET = "ADL_CONFIRM_HISTORY_RESET"

local function CreateLabel(parent, text, template, point, relativeTo, relativePoint, x, y)
    local label = parent:CreateFontString(nil, "ARTWORK", template)
    label:SetPoint(point, relativeTo, relativePoint, x, y)
    label:SetText(text)
    return label
end

local function CreateCheckbox(parent, text, key, y)
    local checkbox = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    checkbox:SetSize(26, 26)
    checkbox:SetPoint("TOPLEFT", parent, "TOPLEFT", 28, y)
    checkbox:SetChecked(Addon.db.settings[key])

    local label = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
    label:SetText(text)

    checkbox:SetScript("OnClick", function(self)
        Addon.db.settings[key] = self:GetChecked() and true or false
        if (key == "targetBadge" or key == "nameplateBadge" or key == "allCreatureTypes") and ns.Badges then
            ns.Badges:Refresh()
        end
        if key == "lockboxOpener" and ns.Opener then ns.Opener:Refresh() end
        if (key == "worldMapHaunts" or key == "worldMapMarks") and ns.Map then ns.Map:Refresh() end
        if key == "minimapButton" and ns.UI then ns.UI:RefreshMinimapButton() end
        if key == "minimapMarks" and ns.MinimapMarks then ns.MinimapMarks:Refresh() end
    end)
    return checkbox
end

local DIRECTIONS = {
    { value = ns.BadgePositions.Auto, label = "Auto" },
    { value = ns.BadgePositions.Top, label = "Top" },
    { value = ns.BadgePositions.Bottom, label = "Bottom" },
    { value = ns.BadgePositions.Left, label = "Left" },
    { value = ns.BadgePositions.Right, label = "Right" },
}
local ZOOM_OPTIONS = { { value = 0, label = "Any zoom level" } }
for count = 1, 10 do
    local label = ("%d closest %s"):format(count, count == 1 and "level" or "levels")
    ZOOM_OPTIONS[#ZOOM_OPTIONS + 1] = { value = count, label = label }
end

local function ChoiceLabel(choices, selectedValue)
    for _, choice in ipairs(choices) do
        if choice.value == selectedValue then return choice.label end
    end
    return choices[1].label
end

local function CreateDropdown(parent, text, key, choices, y)
    local label = CreateLabel(parent, text, "GameFontHighlight", "TOPLEFT", parent, "TOPLEFT", 28, y)
    local dropdown = CreateFrame("Frame", nil, parent, "UIDropDownMenuTemplate")
    dropdown:SetPoint("TOPLEFT", parent, "TOPLEFT", 185, y + 6)
    UIDropDownMenu_SetWidth(dropdown, 120)
    UIDropDownMenu_Initialize(dropdown, function(self, level)
        for _, choice in ipairs(choices) do
            local selectedValue = choice.value
            local selectedLabel = choice.label
            local info = UIDropDownMenu_CreateInfo()
            info.text = selectedLabel
            info.checked = Addon.db.settings[key] == selectedValue
            info.func = function()
                Addon.db.settings[key] = selectedValue
                UIDropDownMenu_SetText(dropdown, selectedLabel)
                if key == "worldMapHauntZoom" or key == "worldMapMarkZoom" then
                    if ns.Map then ns.Map:Refresh() end
                elseif ns.Badges then
                    ns.Badges:Refresh()
                end
            end
            UIDropDownMenu_AddButton(info, level)
        end
    end)
    UIDropDownMenu_SetText(dropdown, ChoiceLabel(choices, Addon.db.settings[key]))
    return dropdown, label
end

local function CreateSlider(parent, name, key, label, minValue, maxValue, y)
    local slider = CreateFrame("Slider", name, parent, "OptionsSliderTemplate")
    slider:SetWidth(260)
    slider:SetPoint("TOPLEFT", parent, "TOPLEFT", 28, y)
    slider:SetMinMaxValues(minValue, maxValue)
    slider:SetValueStep(1)
    slider:SetObeyStepOnDrag(true)
    local title = _G[name .. "Text"]
    if title then title:SetText(label) end
    local low = _G[name .. "Low"]
    if low then low:SetText("-") end
    local high = _G[name .. "High"]
    if high then high:SetText("+") end

    local function UpdateValue(value)
        value = math.floor(value + 0.5)
        Addon.db.settings[key] = value
        if title then title:SetText(label .. ": " .. value) end
        if ns.Badges then ns.Badges:Refresh() end
    end
    slider:SetScript("OnValueChanged", function(_, value) UpdateValue(value) end)
    slider:SetValue(Addon.db.settings[key])
    return slider
end

local function CreateButton(parent, text, x, y, onClick)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(190, 26)
    button:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    return button
end

local function SetBadgeOptionsEnabled(enabled, dropdown, label, ...)
    if enabled then
        UIDropDownMenu_EnableDropDown(dropdown)
    else
        UIDropDownMenu_DisableDropDown(dropdown)
    end
    label:SetAlpha(enabled and 1 or 0.5)
    for _, slider in ipairs({...}) do
        slider:SetEnabled(enabled)
        slider:SetAlpha(enabled and 1 or 0.5)
    end
end

local function RegisterDialogs()
    StaticPopupDialogs[SESSION_RESET] = {
        text = "Reset this play session's statistics?",
        button1 = YES,
        button2 = CANCEL,
        OnAccept = function()
            Addon:SendMessage(ns.Events.Session.Reset)
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    StaticPopupDialogs[HISTORY_RESET] = {
        text = "Clear all recorded history and reset the current session? This cannot be undone.",
        button1 = YES,
        button2 = CANCEL,
        OnAccept = function()
            Addon:SendMessage(ns.Events.History.Reset)
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

function Options:Init()
    if not (Settings and Settings.RegisterCanvasLayoutCategory
        and Settings.RegisterAddOnCategory) then
        Addon:Print("Settings API unavailable; options page not registered")
        return
    end

    RegisterDialogs()

    local panel = CreateFrame("Frame")
    panel.name = Addon.title

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -26, 0)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
    content:SetSize(1, 992)
    scroll:SetScrollChild(content)
    local function ResizeContent(self)
        content:SetWidth(math.max(1, self:GetWidth()))
    end
    scroll:SetScript("OnSizeChanged", ResizeContent)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local position = self:GetVerticalScroll() - delta * 40
        self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), position)))
    end)
    ResizeContent(scroll)

    CreateLabel(content, panel.name, "GameFontNormalLarge",
        "TOPLEFT", content, "TOPLEFT", 24, -24)
    CreateLabel(content, "Display", "GameFontNormal",
        "TOPLEFT", content, "TOPLEFT", 28, -64)

    local limits = ns.BadgeLimits
    local tooltipCheckbox = CreateCheckbox(content, "Show pickpocket status in unit tooltips", "tooltip", -86)
    local targetBadgeCheckbox = CreateCheckbox(content, "Show target frame pickpocket badge", "targetBadge", -116)
    local targetPosition, targetPositionLabel = CreateDropdown(content, "Badge anchor", "targetBadgePosition", DIRECTIONS, -146)
    local targetIconSize = CreateSlider(content, "ADLTargetBadgeIconSizeSlider", "targetBadgeIconSize", "Badge size", limits.MinIconSize, limits.MaxIconSize, -188)
    local targetHorizontalOffset = CreateSlider(content, "ADLTargetBadgeHorizontalOffsetSlider", "targetBadgeHorizontalOffset", "Horizontal offset", -limits.MaxOffset, limits.MaxOffset, -232)
    local targetVerticalOffset = CreateSlider(content, "ADLTargetBadgeVerticalOffsetSlider", "targetBadgeVerticalOffset", "Vertical offset", -limits.MaxOffset, limits.MaxOffset, -266)
    local nameplateBadgeCheckbox = CreateCheckbox(content, "Show nameplate pickpocket badges", "nameplateBadge", -314)
    local nameplatePosition, nameplatePositionLabel = CreateDropdown(content, "Badge anchor", "nameplateBadgePosition", DIRECTIONS, -344)
    local nameplateIconSize = CreateSlider(content, "ADLNameplateBadgeIconSizeSlider", "nameplateBadgeIconSize", "Badge size", limits.MinIconSize, limits.MaxIconSize, -386)
    local nameplateHorizontalOffset = CreateSlider(content, "ADLNameplateBadgeHorizontalOffsetSlider", "nameplateBadgeHorizontalOffset", "Horizontal offset", -limits.MaxOffset, limits.MaxOffset, -430)
    local nameplateVerticalOffset = CreateSlider(content, "ADLNameplateBadgeVerticalOffsetSlider", "nameplateBadgeVerticalOffset", "Vertical offset", -limits.MaxOffset, limits.MaxOffset, -464)
    local copperCheckbox = CreateCheckbox(content, "Show expected pickpocket haul in unit tooltips", "tooltipCopper", -514)
    local itemsCheckbox = CreateCheckbox(content, "Show pickpocket loot and drop rates in unit tooltips", "tooltipItems", -544)
    local hauntPinsCheckbox = CreateCheckbox(content, "Show Haunt pins on the world map", "worldMapHaunts", -574)
    local markPinsCheckbox = CreateCheckbox(content, "Show Mark pins on the world map", "worldMapMarks", -604)
    local hauntZoom, hauntZoomLabel = CreateDropdown(content, "Show Haunt pins when zoomed out past", "worldMapHauntZoom",
        ZOOM_OPTIONS, -634)
    local markZoom, markZoomLabel = CreateDropdown(content, "Show Mark pins when zoomed in to", "worldMapMarkZoom",
        ZOOM_OPTIONS, -690)
    hauntZoom:ClearAllPoints()
    hauntZoom:SetPoint("TOPLEFT", hauntZoomLabel, "BOTTOMLEFT", -16, -2)
    markZoom:ClearAllPoints()
    markZoom:SetPoint("TOPLEFT", markZoomLabel, "BOTTOMLEFT", -16, -2)
    UIDropDownMenu_SetWidth(hauntZoom, 160)
    UIDropDownMenu_SetWidth(markZoom, 160)
    self.hauntPinsCheckbox = hauntPinsCheckbox
    self.markPinsCheckbox = markPinsCheckbox
    local allTypesCheckbox = CreateCheckbox(content, "Treat unknown NPCs of all creature types as possible marks", "allCreatureTypes", -746)
    local minimapCheckbox = CreateCheckbox(content, "Show minimap button", "minimapButton", -776)
    local minimapMarksCheckbox = CreateCheckbox(content, "Show Mark pins on the minimap", "minimapMarks", -806)
    CreateLabel(content, "Utilities", "GameFontNormal",
        "TOPLEFT", content, "TOPLEFT", 28, -854)
    local openerCheckbox = CreateCheckbox(content, "Show lockbox and junkbox opener", "lockboxOpener", -874)

    CreateLabel(content, "Data", "GameFontNormal",
        "TOPLEFT", content, "TOPLEFT", 28, -920)
    CreateButton(content, "Reset Session", 28, -940, function()
        StaticPopup_Show(SESSION_RESET)
    end)
    CreateButton(content, "Clear History", 230, -940, function()
        StaticPopup_Show(HISTORY_RESET)
    end)

    local function UpdateBadgeOptions()
        SetBadgeOptionsEnabled(Addon.db.settings.targetBadge, targetPosition, targetPositionLabel,
            targetIconSize, targetHorizontalOffset, targetVerticalOffset)
        SetBadgeOptionsEnabled(Addon.db.settings.nameplateBadge, nameplatePosition, nameplatePositionLabel,
            nameplateIconSize, nameplateHorizontalOffset, nameplateVerticalOffset)
    end
    targetBadgeCheckbox:HookScript("OnClick", UpdateBadgeOptions)
    nameplateBadgeCheckbox:HookScript("OnClick", UpdateBadgeOptions)

    panel:SetScript("OnShow", function()
        tooltipCheckbox:SetChecked(Addon.db.settings.tooltip)
        targetBadgeCheckbox:SetChecked(Addon.db.settings.targetBadge)
        nameplateBadgeCheckbox:SetChecked(Addon.db.settings.nameplateBadge)
        UIDropDownMenu_SetText(targetPosition, ChoiceLabel(DIRECTIONS, Addon.db.settings.targetBadgePosition))
        UIDropDownMenu_SetText(nameplatePosition, ChoiceLabel(DIRECTIONS, Addon.db.settings.nameplateBadgePosition))
        targetIconSize:SetValue(Addon.db.settings.targetBadgeIconSize)
        targetHorizontalOffset:SetValue(Addon.db.settings.targetBadgeHorizontalOffset)
        targetVerticalOffset:SetValue(Addon.db.settings.targetBadgeVerticalOffset)
        nameplateIconSize:SetValue(Addon.db.settings.nameplateBadgeIconSize)
        nameplateHorizontalOffset:SetValue(Addon.db.settings.nameplateBadgeHorizontalOffset)
        nameplateVerticalOffset:SetValue(Addon.db.settings.nameplateBadgeVerticalOffset)
        copperCheckbox:SetChecked(Addon.db.settings.tooltipCopper)
        itemsCheckbox:SetChecked(Addon.db.settings.tooltipItems)
        hauntPinsCheckbox:SetChecked(Addon.db.settings.worldMapHaunts)
        markPinsCheckbox:SetChecked(Addon.db.settings.worldMapMarks)
        UIDropDownMenu_SetText(hauntZoom, ChoiceLabel(ZOOM_OPTIONS, Addon.db.settings.worldMapHauntZoom))
        UIDropDownMenu_SetText(markZoom, ChoiceLabel(ZOOM_OPTIONS, Addon.db.settings.worldMapMarkZoom))
        allTypesCheckbox:SetChecked(Addon.db.settings.allCreatureTypes)
        openerCheckbox:SetChecked(Addon.db.settings.lockboxOpener)
        minimapCheckbox:SetChecked(ns.UI and ns.UI:IsMinimapButtonEnabled())
        minimapMarksCheckbox:SetChecked(Addon.db.settings.minimapMarks)
        UpdateBadgeOptions()
    end)

    local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
    Settings.RegisterAddOnCategory(category)
    self.category = category
end

function Options:RefreshMapSetting()
    if self.hauntPinsCheckbox then self.hauntPinsCheckbox:SetChecked(Addon.db.settings.worldMapHaunts) end
    if self.markPinsCheckbox then self.markPinsCheckbox:SetChecked(Addon.db.settings.worldMapMarks) end
end