local addonName, ns = ...
local Addon = ns.Addon
if not Addon then
    if ns.devBlocked then return end
    local prefix = addonName == "TheArtfulDodgersLedgerDev" and "ArtfulDodgerDev" or "ArtfulDodger"
    _G[prefix .. "_OnCompartmentClick"] = function() end
    _G[prefix .. "_OnCompartmentEnter"] = function() end
    _G[prefix .. "_OnCompartmentLeave"] = function() end
    return
end

local UI = {}
ns.UI = UI
local LedgerTable = ns.LedgerTable
local Views = ns.Views
local Labels = ns.Labels
local frame
local activeView = Views.History
local refreshPending = false
local refreshGeneration = 0
local DELETE_RECORDS = addonName .. "_DELETE_RECORDS"
local sortState = {
    [Views.History] = { key = "time", ascending = false },
    [Views.Creatures] = { key = "avgCopper", ascending = false },
    [Views.Locations] = { key = "avgCopper", ascending = false },
    [Views.Items] = { key = "count", ascending = false },
    [Views.Containers] = { key = "openings", ascending = false },
}

local TABLE_WIDTH = 840
local FOLDER_EDGE = 8
local FOLDER_LEFT = 11
local PANEL_TOP = 72
local TAB_TOP = 42
local INACTIVE_TAB_OFFSET = 5
local SELECTED_TAB_HEIGHT = 30
local INACTIVE_TAB_HEIGHT = 21

local PAPER_TEXTURE = "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal"
local PAPER_COLOR = { 1, 1, 1 }
local PAPER_SCALE = 2048
local PAPER_U_ORIGIN, PAPER_V_ORIGIN = 0.10, 0.15
local LEDGER_ICON = "Interface\\Icons\\INV_Misc_Bag_10"
ns.LedgerIcon = LEDGER_ICON

local function CreateFolderTab(parent)
    local tab = CreateFrame("Button", nil, parent)
    local label = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", 23, 0)
    label:SetPoint("RIGHT", -3, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    tab:SetFontString(label)
    tab.background = tab:CreateTexture(nil, "BACKGROUND")
    tab.background:SetAllPoints()
    tab.background:SetTexture(PAPER_TEXTURE)
    tab.background:SetVertexColor(unpack(PAPER_COLOR))
    tab.tint = tab:CreateTexture(nil, "ARTWORK")
    tab.tint:SetAllPoints()
    tab.shade = tab:CreateTexture(nil, "ARTWORK")
    tab.shade:SetPoint("TOPLEFT")
    tab.shade:SetPoint("TOPRIGHT")
    tab.shade:SetHeight(2)
    tab.leftEdge = tab:CreateTexture(nil, "ARTWORK")
    tab.leftEdge:SetPoint("TOPLEFT")
    tab.leftEdge:SetPoint("BOTTOMLEFT")
    tab.leftEdge:SetWidth(1)
    tab.rightEdge = tab:CreateTexture(nil, "ARTWORK")
    tab.rightEdge:SetPoint("TOPRIGHT")
    tab.rightEdge:SetPoint("BOTTOMRIGHT")
    tab.rightEdge:SetWidth(1)
    tab.icon = tab:CreateTexture(nil, "OVERLAY")
    tab.icon:SetSize(14, 14)
    tab.icon:SetPoint("LEFT", 5, 0)
    tab.icon:SetDesaturated(true)
    local highlight = tab:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 0.95, 0.75, 0.18)
    return tab
end

local function PositionFolderTab(tab)
    tab:ClearAllPoints()
    if tab.selected then
        tab:SetPoint("TOPLEFT", tab:GetParent(), "TOPLEFT", tab.tabX, -TAB_TOP)
        tab:SetHeight(SELECTED_TAB_HEIGHT)
    else
        tab:SetPoint("TOPLEFT", tab:GetParent(), "TOPLEFT", tab.tabX, -TAB_TOP - INACTIVE_TAB_OFFSET)
        tab:SetHeight(INACTIVE_TAB_HEIGHT)
    end
end

local function SetFolderTabSelected(tab, selected)
    tab.selected = selected
    if selected then
        tab.tint:SetColorTexture(1, 0.84, 0.56, 0.26)
        tab.shade:SetColorTexture(0.42, 0.12, 0.06, 0.95)
        tab.leftEdge:SetColorTexture(0.42, 0.12, 0.06, 0.75)
        tab.rightEdge:SetColorTexture(0.42, 0.12, 0.06, 0.75)
        tab.icon:SetVertexColor(0.55, 0.31, 0.17)
        tab:GetFontString():SetTextColor(0.35, 0.08, 0.04)
    else
        tab.tint:SetColorTexture(0.31, 0.22, 0.11, 0.14)
        tab.shade:SetColorTexture(0.78, 0.65, 0.41, 0.45)
        tab.leftEdge:SetColorTexture(0.35, 0.25, 0.14, 0.3)
        tab.rightEdge:SetColorTexture(0.35, 0.25, 0.14, 0.3)
        tab.icon:SetVertexColor(0.55, 0.46, 0.34)
        tab:GetFontString():SetTextColor(0.16, 0.09, 0.03)
    end
    PositionFolderTab(tab)
end

-- Map the tabs and folder to one continuous sheet of parchment.
local function UpdatePaperTexture(f)
    local paperWidth = f.folderPaper:GetWidth()
    local tabSpace = PANEL_TOP - FOLDER_EDGE - TAB_TOP
    local paperHeight = f.folderPaper:GetHeight()
    f.folderPaper:SetTexCoord(PAPER_U_ORIGIN, PAPER_U_ORIGIN + paperWidth / PAPER_SCALE,
        PAPER_V_ORIGIN + tabSpace / PAPER_SCALE, PAPER_V_ORIGIN + (tabSpace + paperHeight) / PAPER_SCALE)
    if f.reportPaper then
        f.reportPaper:SetTexCoord(PAPER_U_ORIGIN, PAPER_U_ORIGIN + f.panel:GetWidth() / PAPER_SCALE,
            PAPER_V_ORIGIN, PAPER_V_ORIGIN + f.panel:GetHeight() / PAPER_SCALE)
    end
    for _, tab in pairs(f.tabs) do
        local left = tab.tabX - (FOLDER_LEFT - FOLDER_EDGE)
        local top = tab.selected and 0 or INACTIVE_TAB_OFFSET
        local height = tab.selected and SELECTED_TAB_HEIGHT or INACTIVE_TAB_HEIGHT
        tab.background:SetTexCoord(PAPER_U_ORIGIN + left / PAPER_SCALE,
            PAPER_U_ORIGIN + (left + tab:GetWidth()) / PAPER_SCALE,
            PAPER_V_ORIGIN + top / PAPER_SCALE, PAPER_V_ORIGIN + (top + height) / PAPER_SCALE)
    end
end

local HISTORY_OUTCOME_LABELS = {
    [ns.HistoryOutcomes.Picked] = "Picked",
    [ns.HistoryOutcomes.NoPockets] = "No pockets",
    [ns.HistoryOutcomes.LockboxOpened] = "Cracked",
}

local COLUMNS = {
    [Views.History] = {
                { key = "time", label = "Time", width = 90, ascending = false,
          format = function(v) return type(v) == "number" and date("%m/%d %H:%M", v) or "" end },
                { key = "name", label = "Mark", width = 160 },
                { key = "zone", label = "Haunt", width = 130 },
                { key = "subzone", label = "Spot", width = 165 },
                { key = "outcome", label = "Outcome", width = 90,
                    format = function(v) return HISTORY_OUTCOME_LABELS[v] or tostring(v or "") end },
                { key = "items", label = "Items", width = 60, ascending = false },
                { key = "copper", label = Labels.Gains, width = 120, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
    },
    [Views.Creatures] = {
                    { key = "name", label = "Mark", width = 150 },
                    { key = "picks", label = Labels.Lifts, width = 55, ascending = false },
                    { key = "copper", label = Labels.Gains, width = 90, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
                    { key = "avgCopper", label = "Average", width = 90, ascending = false,
                format = function(v) return ns.Coins(v or 0) end },
                    { key = "quantity", label = "Items", width = 55, ascending = false },
                    { key = "loot", label = Labels.Take, width = 300 },
    },
    [Views.Locations] = {
                    { key = "zone", label = "Haunt", width = 120 },
                    { key = "subzone", label = "Spot", width = 120 },
                    { key = "picks", label = Labels.Lifts, width = 55, ascending = false },
                    { key = "copper", label = Labels.Gains, width = 90, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
                    { key = "avgCopper", label = "Average", width = 90, ascending = false,
                format = function(v) return ns.Coins(v or 0) end },
                    { key = "quantity", label = "Items", width = 55, ascending = false },
                    { key = "loot", label = Labels.Take, width = 250 },
        },
        [Views.Items] = {
            { key = "loot", label = "", width = 32 },
                { key = "name", label = "Find", width = 190 },
                { key = "count", label = "Items", width = 85, ascending = false },
                { key = "dropRate", label = "Odds", width = 85, ascending = false,
                    format = function(v)
                        if type(v) ~= "number" then return "--" end
                        return ("%.1f%%"):format(v)
                    end },
                { key = "last", label = "Latest", width = 110, ascending = false,
                    format = function(v) return type(v) == "number" and v > 0 and date("%m/%d %H:%M", v) or "" end },
                { key = "goodsLocations", label = "Locations", width = 250 },
    },
        [Views.Containers] = {
                { key = "name", label = "Box", width = 180 },
                { key = "openings", label = "Cracked", width = 70, ascending = false },
                { key = "copper", label = Labels.Gains, width = 100, ascending = false,
                    format = function(v) return ns.Coins(v or 0) end },
                { key = "avgCopper", label = "Average", width = 100, ascending = false,
                    format = function(v) return ns.Coins(v or 0) end },
                { key = "quantity", label = "Items", width = 55, ascending = false },
                { key = "loot", label = Labels.Take, width = 260 },
                { key = "goodsLocations", label = "Locations", width = 250 },
        },
}

local function TabClick(view)
    return function() UI:SetView(view) end
end

local function SortClick(view, key, ascending)
    return function()
        local state = sortState[view]
        if state.key == key then
            state.ascending = not state.ascending
        else
            state.key = key
            state.ascending = ascending ~= false
        end
        if view == Views.History then
            frame.scroll:SetVerticalScroll(0)
        end
        UI:RefreshTable()
    end
end

function UI:Init()
    Addon:RegisterMessage(ns.Events.UI.Toggle, self, "Toggle")
    Addon:RegisterMessage(ns.Events.Item.QualityLoaded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Loot.PickRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Loot.ContainerRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Loot.MarkClassificationChanged, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Loot.AttributionChanged, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.History.AttemptRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.History.RecordsDeleted, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Session.Reset, self, "RefreshIfShown")
    Addon:RegisterMessage(ns.Events.History.Reset, self, "RefreshIfShown")
    StaticPopupDialogs[DELETE_RECORDS] = {
        text = "Are you sure you want to delete %s records?\n\nKnown statistics will be adjusted where possible, but some aggregate details may remain.",
        button1 = "Delete",
        button2 = CANCEL,
        OnAccept = function(_, selected)
            if type(selected) ~= "table" then
                Addon:Print("unable to delete records: selection is unavailable")
                return
            end
            local deleted, incomplete = Addon:DeleteRecent(selected)
            Addon:Print(("Deleted %d records."):format(deleted))
            if incomplete > 0 then
                Addon:Print(("%d records could not be fully removed from all statistics."):format(incomplete))
            end
            UI:RefreshIfShown()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
    self:RefreshMinimapButton()
    local listener = CreateFrame("Frame")
    listener:RegisterEvent("PLAYER_LOGIN")
    listener:RegisterEvent("ADDON_LOADED")
    listener:SetScript("OnEvent", function(_, event, name)
        if event == "PLAYER_LOGIN" or name == "EllesmereUIMinimap" then
            UI:RefreshMinimapButton()
        end
    end)
end

function UI:UpdateTakeActions()
    if not frame then return end
    local count, unconfirmed = 0, 0
    for entry in pairs(frame.historySelection) do
        if not Addon:IsRecent(entry) then
            frame.historySelection[entry] = nil
        else
            count = count + 1
            if type(entry.sources) == "table" then unconfirmed = unconfirmed + 1 end
        end
    end
    if frame.historyAnchor and not Addon:IsRecent(frame.historyAnchor) then frame.historyAnchor = nil end
    local selected = activeView == Views.History and count > 0
    local showBulk = selected and unconfirmed > 0
    frame.deleteRecords:SetShown(selected)
    frame.confirmRecords:SetShown(showBulk)
    frame.clearRecords:SetShown(showBulk)
    local reserved = showBulk and 472 or (selected and 260 or 180)
    frame.tableSummary:SetWidth(math.max(60, frame:GetWidth() - reserved))
    if selected then
        frame.tableSummary:SetText(("%d selected (Ctrl-click, Shift-click)"):format(count))
    elseif frame.baseTableSummary then
        frame.tableSummary:SetText(frame.baseTableSummary)
    end
end

function UI:DeleteSelected()
    local selected, count = {}, 0
    for entry in pairs(frame.historySelection) do
        if Addon:IsRecent(entry) then
            selected[entry] = true
            count = count + 1
        end
    end
    if count == 0 then
        self:UpdateTakeActions()
        return
    end
    if not StaticPopup_Show(DELETE_RECORDS, tostring(count), nil, selected) then
        Addon:Print("unable to show the delete confirmation")
    end
end

function UI:BulkAttribution(confirm)
    local changed, skipped, attempted = 0, 0, false
    for entry in pairs(frame.historySelection) do
        if Addon:IsRecent(entry) and type(entry.sources) == "table" then
            local source = confirm and entry.attributionSource or nil
            if confirm and (not source or entry.sourcesIncomplete) then
                skipped = skipped + 1
            else
                attempted = true
                local ok, err = Addon:ConfirmPickAttribution(entry, source, true)
                if ok then
                    changed = changed + 1
                else
                    skipped = skipped + 1
                    Addon:Print("unable to update attribution:", err)
                end
            end
        end
    end
    if attempted then
        Addon:SendMessage(ns.Events.Loot.MarkClassificationChanged)
        Addon:SendMessage(ns.Events.Loot.AttributionChanged)
    end
    local action = confirm and "Confirmed" or "Cleared"
    Addon:Print(("%s %d records; skipped %d."):format(action, changed, skipped))
    if confirm and skipped > 0 then
        Addon:Print("Records without a selected, complete source cannot be confirmed in bulk.")
    end
    self:RefreshIfShown()
end

function UI:Create()
    local f = CreateFrame("Frame", "ArtfulDodgerFrame", UIParent, "BackdropTemplate")
    f:SetSize(940, 600)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetResizable(true)
    f.historySelection = {}
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                    tile = true, tileSize = 32, edgeSize = 24,
                    insets = { left = 5, right = 5, top = 5, bottom = 5 } })
    f:SetBackdropColor(0.42, 0.32, 0.22, 1)
    f:SetBackdropBorderColor(0.72, 0.60, 0.40, 1)

    local seal = f:CreateTexture(nil, "ARTWORK")
    seal:SetSize(26, 26)
    seal:SetPoint("TOPLEFT", 14, -8)
    seal:SetTexture(LEDGER_ICON)
    local sealMask = f:CreateMaskTexture()
    sealMask:SetTexture(ns.ROUND_MASK_TEXTURE)
    sealMask:SetAllPoints(seal)
    seal:AddMaskTexture(sealMask)
    local sealBorder = f:CreateTexture(nil, "BORDER")
    sealBorder:SetSize(30, 30)
    sealBorder:SetPoint("CENTER", seal)
    sealBorder:SetColorTexture(0.72, 0.60, 0.40, 1)
    local sealBorderMask = f:CreateMaskTexture()
    sealBorderMask:SetTexture(ns.ROUND_MASK_TEXTURE)
    sealBorderMask:SetAllPoints(sealBorder)
    sealBorder:AddMaskTexture(sealBorderMask)
    local rogueMark = f:CreateTexture(nil, "OVERLAY")
    rogueMark:SetSize(13, 13)
    rogueMark:SetPoint("BOTTOMRIGHT", seal, "BOTTOMRIGHT", 3, -2)
    rogueMark:SetTexture("Interface\\Icons\\Ability_Sap")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 48, -12)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetText(Addon.title)

    CreateFrame("Button", nil, f, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -2, -2)

    local search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    f.search = search
    f.searchQuery = ""
    f.pendingSearchQuery = ""
    search:SetSize(190, 22)
    search:SetPoint("TOPRIGHT", f, "TOPRIGHT", -45, -9)
    search:SetAutoFocus(false)
    search:SetMaxLetters(100)
    search:SetTextInsets(5, 20, 0, 0)
    title:SetPoint("RIGHT", search, "LEFT", -10, 0)
    local placeholder = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", 5, 0)
    placeholder:SetText("Search this tab")
    local clear = CreateFrame("Button", nil, search)
    clear:SetSize(18, 18)
    clear:SetPoint("RIGHT", -1, 0)
    clear:SetNormalFontObject("GameFontHighlightSmall")
    clear:SetText("x")
    clear:SetScript("OnClick", function() search:SetText(""); search:ClearFocus() end)
    clear:Hide()
    search:SetScript("OnEnter", function(self)
        if activeView ~= Views.History and activeView ~= Views.Creatures then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Search")
        GameTooltip:AddLine("Filter marks with class:rare elite or diff:heroic.", 1, 1, 1, true)
        GameTooltip:AddLine("Use class:unknown or diff:unknown for missing data; diff:world for the open world.",
            1, 1, 1, true)
        GameTooltip:Show()
    end)
    search:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    search:SetScript("OnTextChanged", function(self)
        local text = self:GetText()
        f.pendingSearchQuery = text:lower():match("^%s*(.-)%s*$")
        placeholder:SetShown(text == "")
        clear:SetShown(text ~= "")
        f.searchGeneration = (f.searchGeneration or 0) + 1
        local generation = f.searchGeneration
        C_Timer.After(0.15, function()
            if generation == f.searchGeneration and frame == f and f:IsShown() and activeView ~= Views.Report then
                UI:RefreshTable()
            end
        end)
    end)

    local panel = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.panel = panel
    panel:SetPoint("TOPLEFT", FOLDER_LEFT, -PANEL_TOP)
    panel:SetPoint("BOTTOMRIGHT", -27, 50)
    panel:SetColorTexture(0.035, 0.03, 0.025, 0.80)

    f.reportPaper = f:CreateTexture(nil, "ARTWORK", nil, 2)
    f.reportPaper:SetAllPoints(panel)
    f.reportPaper:SetTexture(PAPER_TEXTURE)
    f.reportPaper:SetVertexColor(0.65, 0.52, 0.36, 0.14)
    f.reportPaper:Hide()

    local paper = f:CreateTexture(nil, "ARTWORK")
    f.folderPaper = paper
    paper:SetPoint("TOPLEFT", panel, "TOPLEFT", -FOLDER_EDGE, FOLDER_EDGE)
    paper:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", FOLDER_EDGE, -FOLDER_EDGE)
    paper:SetTexture(PAPER_TEXTURE)
    paper:SetVertexColor(unpack(PAPER_COLOR))

    -- Thin ink-colored edges leave the paper visible around the dark ledger.
    local bottomEdge = f:CreateTexture(nil, "ARTWORK", nil, 2)
    bottomEdge:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT")
    bottomEdge:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT")
    bottomEdge:SetHeight(1)
    bottomEdge:SetColorTexture(0.35, 0.25, 0.14, 0.8)
    local leftEdge = f:CreateTexture(nil, "ARTWORK", nil, 2)
    leftEdge:SetPoint("TOPLEFT", paper, "TOPLEFT")
    leftEdge:SetPoint("BOTTOMLEFT", paper, "BOTTOMLEFT")
    leftEdge:SetWidth(1)
    leftEdge:SetColorTexture(0.35, 0.25, 0.14, 0.8)
    local rightEdge = f:CreateTexture(nil, "ARTWORK", nil, 2)
    rightEdge:SetPoint("TOPRIGHT", paper, "TOPRIGHT")
    rightEdge:SetPoint("BOTTOMRIGHT", paper, "BOTTOMRIGHT")
    rightEdge:SetWidth(1)
    rightEdge:SetColorTexture(0.35, 0.25, 0.14, 0.8)

    f.tabs = {}
    local tabSpecs = {
        { id = Views.History, text = "The Take", width = 88, icon = LEDGER_ICON },
        { id = Views.Creatures, text = "Marks", width = 96, icon = "Interface\\Icons\\Ability_Stealth" },
        { id = Views.Locations, text = "Haunts", width = 96, icon = "Interface\\Icons\\INV_Misc_Map_01",
            atlas = "Waypoint-MapPin-Untracked" },
        { id = Views.Items, text = "Goods", width = 76, icon = "Interface\\Icons\\INV_Jewelry_TrinketPVP_01" },
        { id = Views.Containers, text = "Lockboxes", width = 102, icon = "Interface\\Buttons\\LockButton-Locked-Up",
            texCoord = { 0.1875, 0.78125, 0.21875, 0.78125 } },
        { id = Views.Report, text = "Chronicle", width = 78, icon = "Interface\\Icons\\INV_Inscription_Tradeskill01" },
    }
    local tabX = 14
    local textureAPI = _G.C_Texture
    for _, spec in ipairs(tabSpecs) do
        local tab = CreateFolderTab(f)
        tab:SetWidth(spec.width)
        tab:SetText(spec.text)
        if spec.atlas and textureAPI and textureAPI.GetAtlasInfo and textureAPI.GetAtlasInfo(spec.atlas) then
            tab.icon:SetAtlas(spec.atlas)
        else
            tab.icon:SetTexture(spec.icon)
            if spec.texCoord then tab.icon:SetTexCoord(unpack(spec.texCoord)) end
        end
        tab:SetScript("OnClick", TabClick(spec.id))
        tab.tabX = tabX
        SetFolderTabSelected(tab, false)
        f.tabs[spec.id] = tab
        tabX = tabX + spec.width + 4
    end

    f:SetResizeBounds(tabX - 4 + 50, 420, 1400, 1200)

    f.headerScroll = CreateFrame("ScrollFrame", nil, f)
    f.headerScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -76)
    f.headerScroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -53, -76)
    f.headerScroll:SetHeight(24)
    f.header = CreateFrame("Frame", nil, f.headerScroll)
    f.header:SetSize(TABLE_WIDTH, 24)
    f.headerScroll:SetScrollChild(f.header)
    f.headerButtons = {}
    for view, columns in pairs(COLUMNS) do
        local buttons, x = {}, 0
        for index, column in ipairs(columns) do
            local button = LedgerTable.CreateButton(f.header)
            button:SetSize(column.width, 24)
            button:SetPoint("LEFT", f.header, "LEFT", x, 0)
            button:SetText(column.label)
            button:SetScript("OnClick", SortClick(view, column.key, column.ascending))
            if column.key == "loot" or column.key == "goodsLocations" then button:EnableMouse(false) end
            LedgerTable.SetButtonSelected(button, false)
            buttons[index] = button
            x = x + column.width
        end
        f.headerButtons[view] = buttons
    end

    f.scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -104)
    f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -53, 120)
    f.scroll.ScrollBar:SetPoint("TOPLEFT", f.scroll, "TOPRIGHT", 6, 12)
    f.tableContent = CreateFrame("Frame", nil, f.scroll)
    f.tableContent:SetSize(TABLE_WIDTH, 1)
    f.scroll:SetScrollChild(f.tableContent)
    f.tableFooter = CreateFrame("ScrollFrame", nil, f)
    f.tableFooter:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 72)
    f.tableFooter:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -53, 72)
    f.tableFooter:SetHeight(24)
    f.tableFooterContent = CreateFrame("Frame", nil, f.tableFooter)
    f.tableFooterContent:SetSize(TABLE_WIDTH, 24)
    f.tableFooter:SetScrollChild(f.tableFooterContent)
    local footerRow = CreateFrame("Frame", nil, f.tableFooterContent)
    footerRow:SetPoint("TOPLEFT")
    footerRow:SetPoint("TOPRIGHT")
    footerRow:SetHeight(24)
    local footerBackground = footerRow:CreateTexture(nil, "BACKGROUND")
    footerBackground:SetAllPoints()
    footerBackground:SetColorTexture(0.13, 0.10, 0.065, 0.95)
    local footerRule = footerRow:CreateTexture(nil, "ARTWORK")
    footerRule:SetPoint("TOPLEFT")
    footerRule:SetPoint("TOPRIGHT")
    footerRule:SetHeight(1)
    footerRule:SetColorTexture(0.63, 0.48, 0.27, 0.7)
    local footerTitle = footerRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    footerTitle:SetPoint("LEFT", 7, 0)
    footerTitle:SetText("Totals:")
    footerTitle:SetTextColor(0.86, 0.81, 0.68)
    footerRow.cells = {}
    for columnIndex = 1, 8 do
        local cell = footerRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cell:SetJustifyH("LEFT")
        cell:SetWordWrap(false)
        cell:SetTextColor(0.86, 0.81, 0.68)
        footerRow.cells[columnIndex] = cell
    end
    f.tableFooter.rows = { footerRow }
    f.tableFooter:Hide()
    f.rowPool = {}
    f.lootMeasure = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.lootMeasure:Hide()

    f.horizontalScroll = CreateFrame("Slider", nil, f)
    f.horizontalScroll:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 32, 53)
    f.horizontalScroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -52, 53)
    f.horizontalScroll:SetHeight(18)
    f.horizontalScroll:SetOrientation("HORIZONTAL")
    f.horizontalScroll:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    local thumb = f.horizontalScroll:GetThumbTexture()
    thumb:SetSize(24, 18)
    thumb:SetTexCoord(0.80, 0.125, 0.20, 0.125, 0.80, 0.875, 0.20, 0.875)

    local left = CreateFrame("Button", nil, f.horizontalScroll, "UIPanelScrollUpButtonTemplate")
    local right = CreateFrame("Button", nil, f.horizontalScroll, "UIPanelScrollDownButtonTemplate")
    left:SetSize(16, 18)
    right:SetSize(16, 18)
    left:SetPoint("RIGHT", f.horizontalScroll, "LEFT")
    right:SetPoint("LEFT", f.horizontalScroll, "RIGHT")
    for _, button in ipairs({ left, right }) do
        for _, texture in ipairs({ button:GetNormalTexture(), button:GetPushedTexture(),
            button:GetDisabledTexture(), button:GetHighlightTexture() }) do
            texture:SetTexCoord(0.80, 0.25, 0.20, 0.25, 0.80, 0.75, 0.20, 0.75)
        end
    end
    left:SetScript("OnClick", function()
        f.horizontalScroll:SetValue(f.horizontalScroll:GetValue() - 75)
    end)
    right:SetScript("OnClick", function()
        f.horizontalScroll:SetValue(f.horizontalScroll:GetValue() + 75)
    end)
    f.UpdateHorizontalButtons = function()
        local value = f.horizontalScroll:GetValue()
        local minimum, maximum = f.horizontalScroll:GetMinMaxValues()
        if value > minimum then left:Enable() else left:Disable() end
        if value < maximum then right:Enable() else right:Disable() end
    end
    f.horizontalScroll:SetMinMaxValues(0, 0)
    f.horizontalScroll:SetScript("OnValueChanged", function(_, value)
        f.scroll:SetHorizontalScroll(value)
        f.headerScroll:SetHorizontalScroll(value)
        f.tableFooter:SetHorizontalScroll(value)
        f.UpdateHorizontalButtons()
    end)
    f.horizontalScroll:Hide()
    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("TOPLEFT", f.scroll, "TOPLEFT", 10, -10)
    f.empty:SetText("Nothing recorded yet")
    f.empty:SetTextColor(0.65, 0.59, 0.47)

    f.tableSummary = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.tableSummary:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 14)
    f.tableSummary:SetJustifyH("LEFT")
    f.tableSummary:SetWordWrap(false)
    f.tableSummary:SetTextColor(0.72, 0.67, 0.55)

    f.scroll:HookScript("OnVerticalScroll", function() LedgerTable.RefreshVisible(f) end)
    f.scroll:HookScript("OnSizeChanged", function() LedgerTable.RefreshVisible(f) end)
    f:SetScript("OnShow", function() LedgerTable.RefreshVisible(f) end)
    f:SetScript("OnHide", function()
        refreshGeneration = refreshGeneration + 1
        refreshPending = false
        LedgerTable.ReleaseRows(f)
        f.tableRender, f.rowCache = nil, nil
        f.editBox:SetText("")
        f.search:ClearFocus()
    end)
    f:SetScript("OnSizeChanged", function(self, width)
        self.tableSummary:SetWidth(math.max(100, width - 180))
        UpdatePaperTexture(self)
        if frame == self and self.initialized and activeView ~= Views.Report then
            if self.resizing then
                if width ~= self.resizeWidth then
                    self.resizeWidth = width
                    LedgerTable.ResizeViewport(self, width)
                end
            else
                UI:RefreshTable()
            end
        end
    end)

    local resize = CreateFrame("Button", nil, f)
    resize:SetSize(16, 16)
    resize:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
    resize:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resize:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resize:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resize:SetScript("OnMouseDown", function()
        f.resizing = true
        f.resizeStartWidth = f:GetWidth()
        f.resizeWidth = f.resizeStartWidth
        f:StartSizing("BOTTOMRIGHT")
    end)
    resize:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        f.resizing = false
        if f:GetWidth() ~= f.resizeStartWidth then UI:RefreshTable() end
    end)

    f.reportDecoration = CreateFrame("Frame", nil, f)
    f.reportDecoration:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -3)
    f.reportDecoration:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -3)
    f.reportDecoration:SetHeight(20)
    local flourish = f.reportDecoration:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    flourish:SetPoint("CENTER")
    flourish:SetText("~")
    flourish:SetTextColor(0.68, 0.49, 0.30, 0.8)
    local flourishLeft = f.reportDecoration:CreateTexture(nil, "ARTWORK")
    flourishLeft:SetPoint("RIGHT", flourish, "LEFT", -5, 0)
    flourishLeft:SetSize(64, 1)
    flourishLeft:SetColorTexture(0.60, 0.43, 0.27, 0.5)
    local flourishRight = f.reportDecoration:CreateTexture(nil, "ARTWORK")
    flourishRight:SetPoint("LEFT", flourish, "RIGHT", 5, 0)
    flourishRight:SetSize(64, 1)
    flourishRight:SetColorTexture(0.60, 0.43, 0.27, 0.5)

    f.reportDecoration:Hide()

    f.reportScroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    f.reportScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98)
    f.reportScroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -53, 54)
    local stampBorder = f.reportScroll:CreateTexture(nil, "BACKGROUND", nil, -1)
    stampBorder:SetSize(64, 64)
    stampBorder:SetPoint("BOTTOMRIGHT", -10, 10)
    stampBorder:SetColorTexture(0.62, 0.29, 0.18, 0.34)
    local stampBorderMask = f.reportScroll:CreateMaskTexture()
    stampBorderMask:SetTexture(ns.ROUND_MASK_TEXTURE)
    stampBorderMask:SetAllPoints(stampBorder)
    stampBorder:AddMaskTexture(stampBorderMask)
    local stamp = f.reportScroll:CreateTexture(nil, "BACKGROUND")
    stamp:SetSize(54, 54)
    stamp:SetPoint("CENTER", stampBorder)
    stamp:SetTexture("Interface\\Icons\\INV_Inscription_Tradeskill01")
    stamp:SetDesaturated(true)
    stamp:SetVertexColor(0.72, 0.42, 0.29, 0.4)
    local stampMask = f.reportScroll:CreateMaskTexture()
    stampMask:SetTexture(ns.ROUND_MASK_TEXTURE)
    stampMask:SetAllPoints(stamp)
    stamp:AddMaskTexture(stampMask)
    f.editBox = CreateFrame("EditBox", nil, f.reportScroll)
    f.editBox:SetMultiLine(true)
    f.editBox:SetFontObject(ChatFontNormal)
    f.editBox:SetTextColor(0.90, 0.86, 0.75)
    f.editBox:SetWidth(TABLE_WIDTH)
    f.editBox:SetAutoFocus(false)
    f.editBox:SetMaxLetters(0)
    f.editBox:SetTextInsets(4, 4, 4, 4)
    f.editBox:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
    f.reportScroll:SetScrollChild(f.editBox)

    local copy = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    copy:SetSize(110, 22); copy:SetPoint("BOTTOMRIGHT", -32, 12)
    copy:SetText("Copy Report")
    f.copyButton = copy
    copy:SetScript("OnClick", function()
        if not f.diagnosticText then UI:SetView(Views.Report) end
        f.editBox:SetFocus(); f.editBox:HighlightText()
        if not f.diagnosticText then print(Addon.prefix .. "selected - press Ctrl+C") end
    end)

    local function TakeButton(text, rightOf, width, onClick)
        local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        button:SetSize(width, 22)
        if rightOf then
            button:SetPoint("RIGHT", rightOf, "LEFT", -6, 0)
        else
            button:SetPoint("BOTTOMRIGHT", -32, 12)
        end
        button:SetText(text)
        button:SetScript("OnClick", onClick)
        button:Hide()
        return button
    end
    f.deleteRecords = TakeButton("Delete", nil, 90, function() UI:DeleteSelected() end)
    f.clearRecords = TakeButton("Clear All", f.deleteRecords, 90, function() UI:BulkAttribution(false) end)
    f.confirmRecords = TakeButton("Confirm All", f.clearRecords, 90, function() UI:BulkAttribution(true) end)

    f.reportInfo = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.reportInfo:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 16)
    f.reportInfo:SetPoint("RIGHT", copy, "LEFT", -10, 0)
    f.reportInfo:SetJustifyH("LEFT")
    f.reportInfo:SetWordWrap(false)
    f.reportInfo:SetTextColor(0.72, 0.67, 0.55)

    return f
end

function UI:Refresh()
    frame = frame or self:Create()
    if not frame.initialized then
        frame.initialized = true
        self:SetView(activeView)
    end
    if activeView == Views.Report then
        frame.reportInfo:SetText(ns.Stats:GetReportMetadata())
        frame.editBox:SetText(table.concat(ns.Stats:BuildReport(), "\n"))
        frame.editBox:SetCursorPosition(0)
    else
        self:RefreshTable()
    end
end

function UI:SetView(view)
    frame = frame or self:Create()
    if activeView ~= view then
        LedgerTable.ClearRows(frame)
        frame.tableRender = nil
        frame.horizontalScroll:SetValue(0)
        frame.scroll:SetVerticalScroll(0)
    end
    activeView = view
    self:UpdateTakeActions()
    frame.tableSummary:SetWidth(math.max(100, frame:GetWidth() - 180))
    frame.diagnosticText = false
    frame.copyButton:SetText("Copy Report")
    local isReport = view == Views.Report
    frame.copyButton:SetShown(isReport)
    if isReport then
        frame.search:ClearFocus()
        frame.search:Hide()
        frame.reportPaper:Show()
        frame.reportDecoration:Show()
        local _, fontSize, fontFlags = ChatFontNormal:GetFont()
        frame.editBox:SetFont("Interface\\AddOns\\" .. addonName .. "\\fonts\\IBMPlexMono-Medium.ttf", fontSize, fontFlags)
        frame.headerScroll:Hide()
        frame.scroll:Hide()
        frame.tableFooter:Hide()
        frame.horizontalScroll:Hide()
        frame.empty:Hide()
        frame.reportScroll:Show()
        frame.tableSummary:Hide()
        frame.reportInfo:Show()
    else
        frame.search:Show()
        frame.reportPaper:Hide()
        frame.reportDecoration:Hide()
        frame.headerScroll:Show()
        frame.scroll:Show()
        frame.tableFooter:Show()
        frame.reportScroll:Hide()
        frame.tableSummary:Show()
        frame.reportInfo:Hide()
    end
    for id, buttons in pairs(frame.headerButtons) do
        local columns = COLUMNS[id]
        local state = sortState[id]
        for index, button in ipairs(buttons) do
            local column = columns[index]
            local marker = state.key == column.key and (state.ascending and " ^" or " v") or ""
            button:SetText(column.label .. marker)
        end
        if id == view then
            for _, button in ipairs(buttons) do button:Show() end
        else
            for _, button in ipairs(buttons) do button:Hide() end
        end
    end
    for id, tab in pairs(frame.tabs) do
        SetFolderTabSelected(tab, id == view)
    end
    UpdatePaperTexture(frame)
    if isReport then self:Refresh() else self:RefreshTable() end
end

function UI:ShowText(text)
    frame = frame or self:Create()
    self:SetView(Views.Report)
    frame.diagnosticText = true
    frame.editBox:SetFont(ChatFontNormal:GetFont())
    frame.copyButton:SetText("Select Text")
    frame.reportInfo:Hide()
    frame.editBox:SetText(text)
    frame.editBox:SetCursorPosition(0)
    frame:Show()
    frame.editBox:SetFocus()
    frame.editBox:HighlightText()
end

function UI:RefreshTable()
    if frame.searchQuery ~= frame.pendingSearchQuery then
        frame.scroll:SetVerticalScroll(0)
        frame.searchQuery = frame.pendingSearchQuery
    end
    LedgerTable.Refresh(frame, activeView, COLUMNS[activeView], sortState[activeView])
end

function UI:Show()
    frame = frame or self:Create()
    self:Refresh()
    frame:Show()
end

function UI:RefreshIfShown()
    refreshGeneration = refreshGeneration + 1
    refreshPending = false
    if frame then frame.rowCache = nil end
    if frame and frame:IsShown() then self:Refresh() end
end

function UI:QueueRefreshIfShown()
    if frame then frame.rowCache = nil end
    if not frame or not frame:IsShown() or refreshPending then return end

    refreshPending = true
    local generation = refreshGeneration
    C_Timer.After(0, function()
        if generation ~= refreshGeneration then return end
        refreshPending = false
        UI:RefreshIfShown()
    end)
end

function UI:Toggle()
    if frame and frame:IsShown() then frame:Hide() else self:Show() end
end

-- addon compartment (replaces LibDataBroker + LibDBIcon)
local compartmentPrefix = Addon.isDev and "ArtfulDodgerDev" or "ArtfulDodger"
_G[compartmentPrefix .. "_OnCompartmentClick"] = function() ns.UI:Toggle() end
_G[compartmentPrefix .. "_OnCompartmentEnter"] = function(_, button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(Addon.title)
    GameTooltip:AddLine("Click to open", 1, 1, 1)
    GameTooltip:Show()
end
_G[compartmentPrefix .. "_OnCompartmentLeave"] = function() GameTooltip:Hide() end
