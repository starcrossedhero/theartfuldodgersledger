local _, ns = ...
if not ns.Addon then return end

local Addon = ns.Addon
local LedgerTable = {}
ns.LedgerTable = LedgerTable
local LedgerRows = ns.LedgerRows
local Views = ns.Views
local Labels = ns.Labels
local HeadingColor = ns.Colors.Heading

local ROW_HEIGHT = 24
local MAX_COLUMNS = 8
local LOOT_BUTTON_WIDTH = 22
local CLASSIFICATION_ICONS = {
    elite = { atlas = "nameplates-icon-elite-gold", label = "Elite" },
    worldboss = { atlas = "nameplates-icon-elite-gold", label = "World Boss" },
    rare = { atlas = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Star", label = "Rare" },
    rareelite = { atlas = "nameplates-icon-elite-silver", label = "Rare Elite" },
}
local FOOTER_COLUMNS = {
    [Views.History] = { items = "items", copper = "copper" },
    [Views.Creatures] = { picks = "picks", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
    [Views.Locations] = { picks = "picks", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
    [Views.Items] = { count = "count" },
    [Views.Containers] = { openings = "openings", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
}
local expandedLoot = setmetatable({}, { __mode = "k" })
local attributionDialog

local function HighlightText(value, query)
    local text = tostring(value or "")
    if query == "" then return text end
    local searchable = LedgerRows.SearchableText(text):lower()
    local first, last = searchable:find(query, 1, true)
    if not first then return text end

    local result, index, visible = {}, 1, 0
    local color, highlighted = nil, false
    while index <= #text do
        local character = text:sub(index, index)
        local markup
        if character == "|" then
            local tail = text:sub(index)
            markup = tail:match("^|T.-|t") or tail:match("^|c%x%x%x%x%x%x%x%x") or tail:match("^|r")
        end
        if markup then
            if highlighted then
                result[#result + 1] = "|r" .. (color or "")
                highlighted = false
            end
            result[#result + 1] = markup
            if markup:sub(1, 2) == "|c" then color = markup end
            if markup == "|r" then color = nil end
            index = index + #markup
        else
            visible = visible + 1
            if visible > last then first, last = searchable:find(query, visible, true) end
            local match = first and visible >= first and visible <= last
            if match and not highlighted then
                result[#result + 1] = "|cffffbd3b"
                highlighted = true
            elseif not match and highlighted then
                result[#result + 1] = "|r" .. (color or "")
                highlighted = false
            end
            result[#result + 1] = character
            index = index + 1
            if not last then
                result[#result + 1] = text:sub(index)
                break
            end
        end
    end
    if highlighted then result[#result + 1] = "|r" .. (color or "") end
    return table.concat(result)
end

function LedgerTable.CreateButton(parent)
    local button = CreateFrame("Button", nil, parent)
    local label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", 3, 0)
    label:SetPoint("RIGHT", -3, 0)
    label:SetWordWrap(false)
    button:SetFontString(label)
    button:SetNormalFontObject("GameFontNormalSmall")
    button:SetHighlightFontObject("GameFontHighlightSmall")
    button:SetPushedTextOffset(0, -1)

    button.background = button:CreateTexture(nil, "BACKGROUND")
    button.background:SetAllPoints()
    button.accent = button:CreateTexture(nil, "ARTWORK")
    button.accent:SetPoint("BOTTOMLEFT", 1, 0)
    button.accent:SetPoint("BOTTOMRIGHT", -1, 0)
    button.accent:SetHeight(2)
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(0.75, 0.62, 0.36, 0.16)
    return button
end

function LedgerTable.SetButtonSelected(button, selected)
    if selected then
        button.background:SetColorTexture(0.24, 0.18, 0.10, 0.95)
        button.accent:SetColorTexture(0.78, 0.61, 0.29, 1)
    else
        button.background:SetColorTexture(0.08, 0.07, 0.055, 0.8)
        button.accent:SetColorTexture(0.36, 0.29, 0.17, 0.65)
    end
end

function LedgerTable.ResizeViewport(f, width)
    if not f.tableMinWidth then return end
    local viewportWidth = math.max(1, width - 67)
    local tableWidth = math.max(f.tableMinWidth, viewportWidth)
    f.header:SetWidth(tableWidth)
    f.tableContent:SetWidth(tableWidth)
    f.tableFooterContent:SetWidth(tableWidth)
    f.scroll:UpdateScrollChildRect()
    f.headerScroll:UpdateScrollChildRect()
    f.tableFooter:UpdateScrollChildRect()
    local maxScroll = math.max(0, tableWidth - viewportWidth)
    f.horizontalScroll:SetMinMaxValues(0, maxScroll)
    f.horizontalScroll:SetValue(math.min(f.horizontalScroll:GetValue(), maxScroll))
    f.tableFooter:SetHorizontalScroll(f.horizontalScroll:GetValue())
    f.UpdateHorizontalButtons()
    if maxScroll > 0 then f.horizontalScroll:Show() else f.horizontalScroll:Hide() end
end

local function ItemIcon(itemID)
    if C_Item and type(C_Item.GetItemIconByID) == "function" then
        local ok, icon = pcall(C_Item.GetItemIconByID, itemID)
        if ok and icon then return icon end
    end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if type(getInstant) == "function" then
        local ok, _, _, _, _, icon = pcall(getInstant, itemID)
        if ok and icon then return icon end
    end
    return 134400
end

local function ShowLootTooltip(button, loaded)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    local getItemInfo = ns.ClientCompatibility.getItemInfo
    local cached = type(getItemInfo) == "function" and getItemInfo(button.itemID)
    local shown = false
    if cached and button.itemLink and GameTooltip.SetHyperlink then
        shown = pcall(GameTooltip.SetHyperlink, GameTooltip, button.itemLink)
    end
    if cached and not shown and GameTooltip.SetItemByID then
        shown = pcall(GameTooltip.SetItemByID, GameTooltip, button.itemID)
    end
    if not shown or GameTooltip:NumLines() == 0 then
        GameTooltip:SetText(button.itemName or tostring(button.itemID))
    end
    if button.searchQuery then
        GameTooltip:AddLine("Search match: " .. HighlightText(button.itemName, button.searchQuery), 1, 1, 1)
    end
    if button.hasDetails then
        local estimate = button.approximate and " (estimated)" or ""
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(Labels.Take, unpack(HeadingColor))
        local average = button.averageQuantity
            and ("%.1f%s"):format(button.averageQuantity, estimate) or "--"
        local rate = button.dropRate and ("%.1f%%%s"):format(button.dropRate, estimate) or "--"
        GameTooltip:AddDoubleLine("  Average quantity per drop", average, 0.9, 0.9, 0.9, 0.7, 0.85, 0.7)
        GameTooltip:AddDoubleLine("  Odds", rate, 0.9, 0.9, 0.9, 0.7, 0.85, 0.7)
        if button.samplePicks > 0 then
            GameTooltip:AddLine(("  %d items in %d drops across %d %s"):format(
                button.totalQuantity, button.itemHits, button.samplePicks, button.sampleLabel), 0.55, 0.55, 0.55)
        end
    end
    GameTooltip:Show()

    if not cached and not loaded and button.loadingItemID ~= button.itemID
        and Item and Item.CreateFromItemID then
        local itemID = button.itemID
        local item = Item:CreateFromItemID(itemID)
        if item then
            button.loadingItemID = itemID
            item:ContinueOnItemLoad(function()
                if button.loadingItemID == itemID then button.loadingItemID = nil end
                if button.itemID == itemID and button:IsVisible() and GameTooltip:IsOwned(button) then
                    ShowLootTooltip(button, true)
                end
            end)
        end
    end
end

local function CreateLootButton(row, index)
    row.lootButtons = row.lootButtons or {}
    local button = row.lootButtons[index]
    if button then return button end

    button = CreateFrame("Button", nil, row)
    button:SetSize(LOOT_BUTTON_WIDTH, 22)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(18, 18)
    button.icon:SetPoint("LEFT", button, "LEFT", 1, 0)
    button.searchHighlight = button:CreateTexture(nil, "BACKGROUND")
    button.searchHighlight:SetPoint("CENTER", button.icon)
    button.searchHighlight:SetSize(22, 22)
    button.searchHighlight:SetColorTexture(1, 0.65, 0.18, 1)
    button:SetScript("OnEnter", function(self)
        ShowLootTooltip(self)
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    row.lootButtons[index] = button
    return button
end

local function RenderLoot(row, items, x, compact, expanded, perLine, sampleLabel, query,
    rowTop, viewportTop, viewportBottom)
    items = items or {}
    local limit = compact and 1 or (expanded and #items or math.min(perLine, #items))
    local first = math.max(1, math.floor((viewportTop - rowTop) / ROW_HEIGHT) * perLine + 1)
    local last = math.min(limit, math.ceil((viewportBottom - rowTop) / ROW_HEIGHT) * perLine)
    for index = first, last do
        local item = items[index]
        local button = CreateLootButton(row, index - first + 1)
        if button.itemID ~= item.id and GameTooltip:IsOwned(button) then GameTooltip:Hide() end
        button:ClearAllPoints()
        button:SetPoint("LEFT", row, "TOPLEFT", x + ((index - 1) % perLine) * LOOT_BUTTON_WIDTH,
            -ROW_HEIGHT / 2 - math.floor((index - 1) / perLine) * ROW_HEIGHT)
        button.itemID = item.id
        button.itemLink = item.link
        button.itemName = item.name
        button.averageQuantity = item.averageQuantity
        button.dropRate = item.dropRate
        button.approximate = item.dropRateApproximate
        button.totalQuantity = item.count or 0
        button.itemHits = item.hits or 0
        button.samplePicks = item.samplePicks or 0
        button.hasDetails = not compact
        button.sampleLabel = sampleLabel
        button.searchQuery = query ~= "" and item.name:lower():find(query, 1, true) and query or nil
        button.searchHighlight:SetShown(button.searchQuery ~= nil)
        button.icon:SetTexture(item.icon or ItemIcon(item.id))
        button:Show()
        if GameTooltip:IsOwned(button) then ShowLootTooltip(button) end
    end
    local used = math.max(0, last - first + 1)
    for index = used + 1, #(row.lootButtons or {}) do
        local button = row.lootButtons[index]
        if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
        button:Hide()
    end
end

local function ShowGoodsLocationTooltip(button)
    local location = button.goodsLocation
    local worldLock = location.worldLock
    local boxLocation = location.haunt or {}
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip:SetText(location.name)
    if worldLock then
        GameTooltip:AddLine(" ")
        local summary = LedgerRows.GetLocationSummary(boxLocation)
        local indent = "  "
        GameTooltip:AddLine(indent .. (Labels.LockboxesCracked .. ": %d"):format(summary.picks), 1, 1, 1)
        GameTooltip:AddLine(indent .. (Labels.Gains .. ": %s"):format(ns.Coins(summary.copper)), 1, 1, 1)
        if summary.picks > 0 then
            GameTooltip:AddLine(indent .. ns.ItemData.FormatEstimatedTake(boxLocation, summary.picks),
                1, 1, 1)
        end
        if #summary.items > 0 then
            GameTooltip:AddLine(indent .. Labels.Take .. ":", unpack(HeadingColor))
            for index = 1, math.min(3, #summary.items) do
                ns.Tooltips.AddItemLine(GameTooltip, summary.items[index], indent .. "  ")
            end
        end
    else
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Top marks (overall odds by difficulty)", unpack(HeadingColor))
        local marks = LedgerRows.GetLocationMarks(location)
        for _, mark in ipairs(marks) do
            local estimate = mark.approximate and " (estimated)" or ""
            GameTooltip:AddDoubleLine(("%s (difficulty %s)"):format(mark.name, mark.diff),
                ("%.1f%%%s"):format(mark.rate, estimate), 0.9, 0.9, 0.9, 0.7, 0.85, 0.7)
            GameTooltip:AddLine(("%d drops in %d lifts"):format(mark.hits, mark.samples), 0.55, 0.55, 0.55)
        end
        if #marks == 0 then GameTooltip:AddLine("No mark odds recorded here yet", 0.7, 0.7, 0.7) end
    end
    GameTooltip:AddLine(" ")
    if location.mapID and location.mapID > 0 then
        GameTooltip:AddLine("Click to open the map", 0.7, 0.85, 0.7)
        if not location.haunt or (tonumber(location.haunt.positionSamples) or 0) <= 0 then
            GameTooltip:AddLine("No Haunt pin recorded here", 0.7, 0.7, 0.7)
        elseif not ns.Addon.db.settings.worldMapHaunts then
            GameTooltip:AddLine("Enable Haunt pins to show this pin", 0.7, 0.7, 0.7)
        end
    else
        GameTooltip:AddLine("No map recorded for this location", 0.7, 0.7, 0.7)
    end
    GameTooltip:Show()
end

local function RenderGoodsLocations(row, locations, x, width, expanded, rowTop, viewportTop, viewportBottom, query)
    local limit = expanded and #locations or math.min(1, #locations)
    local first = math.max(1, math.floor((viewportTop - rowTop) / ROW_HEIGHT) + 1)
    local last = math.min(limit, math.ceil((viewportBottom - rowTop) / ROW_HEIGHT))
    for index = first, last do
        local poolIndex = index - first + 1
        local button = row.goodsLocationButtons[poolIndex]
        if not button then
            button = CreateFrame("Button", nil, row)
            button:SetHeight(22)
            button.label = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            button.label:SetPoint("LEFT")
            button.label:SetPoint("RIGHT")
            button.label:SetJustifyH("LEFT")
            button.label:SetWordWrap(false)
            button:SetScript("OnClick", function(self)
                local location = self.goodsLocation
                if location.mapID and location.mapID > 0 then
                    local haunt = location.haunt
                    ns.Map:OpenLocation(location.mapID, location.subzone,
                        haunt and haunt.positionX, haunt and haunt.positionY, haunt)
                else
                    ns.Addon:Print("No map recorded for this location.")
                end
            end)
            button:SetScript("OnEnter", function(self)
                self.label:SetTextColor(1, 0.9, 0.68)
                ShowGoodsLocationTooltip(self)
            end)
            button:SetScript("OnLeave", function(self)
                self.label:SetTextColor(0.82, 0.72, 0.55)
                if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
            end)
            row.goodsLocationButtons[poolIndex] = button
        end
        if button.goodsLocation ~= locations[index] and GameTooltip:IsOwned(button) then GameTooltip:Hide() end
        button:ClearAllPoints()
        button:SetPoint("LEFT", row, "TOPLEFT", x, -ROW_HEIGHT / 2 - (index - 1) * ROW_HEIGHT)
        button:SetWidth(width)
        button.goodsLocation = locations[index]
        button.label:SetText(HighlightText(locations[index].name, query))
        button.label:SetTextColor(0.82, 0.72, 0.55)
        button:Show()
        if GameTooltip:IsOwned(button) then ShowGoodsLocationTooltip(button) end
    end
    local used = math.max(0, last - first + 1)
    for index = used + 1, #row.goodsLocationButtons do
        local button = row.goodsLocationButtons[index]
        if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
        button.goodsLocation = nil
        button:Hide()
    end
end

local function FooterText(column, totals, key)
    local value = totals[key]
    return column.format and column.format(value, totals) or tostring(value)
end

local function RowLayout(data, lootColumn, widths, expandOutsideLoot)
    local key = data.locationKey or data.expansionKey or data.lootKey
    local expanded = key and expandedLoot[key]
    local perLine = not data.locationKey and lootColumn
        and math.max(1, math.floor((widths[lootColumn] - 14) / LOOT_BUTTON_WIDTH)) or 1
    local locationCount = data.locations and #data.locations or 0
    local overflow = key and (data.lootCount > perLine or (not data.locationKey and locationCount > 1))
    if overflow and not data.locationKey and not expandOutsideLoot then
        perLine = math.max(1, math.floor((widths[lootColumn] - 14 - 24) / LOOT_BUTTON_WIDTH))
    end
    local lines = expanded and math.max(1, math.ceil(data.lootCount / perLine), locationCount) or 1
    return expanded, perLine, overflow, lines * ROW_HEIGHT
end

local function ClearRowReferences(row)
    row.location = nil
    row.historyEntry, row.historyIndex = nil, nil
    row.expand.lootKey = nil
    row.expand.contentLabel = nil
    if GameTooltip:IsOwned(row.difficultyIndicator) then GameTooltip:Hide() end
    row.difficultyIndicator.difficulty = nil
    row.difficultyIndicator:Hide()
    if GameTooltip:IsOwned(row.classificationIndicator) then GameTooltip:Hide() end
    row.classificationIndicator.difficulty = nil
    row.classificationIndicator:Hide()
    if GameTooltip:IsOwned(row.attributionButton) then GameTooltip:Hide() end
    row.attributionButton.entry = nil
    row.attributionButton:Hide()
    for _, button in ipairs(row.goodsLocationButtons) do
        if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
        button.goodsLocation = nil
        button:Hide()
    end
end

local function ClearVisibleLoot(render, first, last)
    if not render or not render.renderedFirst then return end
    for index = render.renderedFirst, render.renderedLast do
        if not first or index < first or index > last then
            render.rows[index].loot = nil
        end
    end
end

function LedgerTable.ClearRows(frame)
    ClearVisibleLoot(frame.tableRender)
    for _, row in ipairs(frame.rowPool) do
        ClearRowReferences(row)
        row:Hide()
    end
end

function LedgerTable.ReleaseRows(frame)
    LedgerTable.ClearRows(frame)
    for _, row in ipairs(frame.rowPool) do
        if GameTooltip:IsOwned(row.expand) then GameTooltip:Hide() end
        row.mapID, row.subzone, row.positionX, row.positionY = nil, nil, nil, nil
        for _, cell in ipairs(row.cells) do cell:SetText("") end
        for _, button in ipairs(row.lootButtons) do
            if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
            button.itemID, button.itemLink, button.itemName = nil, nil, nil
            button.averageQuantity, button.dropRate, button.approximate = nil, nil, nil
            button.totalQuantity, button.itemHits, button.samplePicks = nil, nil, nil
            button.hasDetails, button.sampleLabel = nil, nil
            button.searchQuery = nil
            button.searchHighlight:Hide()
            button.icon:SetTexture(nil)
        end
        for _, button in ipairs(row.goodsLocationButtons) do
            if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
            button.goodsLocation = nil
        end
    end
end

local function DifficultyName(difficulty)
    return LedgerRows.GetDifficultyName(difficulty) or "Unknown difficulty"
end

local function ShowAttributionDialog(parent, entry)
    if not attributionDialog then
        local dialog = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        attributionDialog = dialog
        dialog:SetSize(440, 350)
        dialog:SetPoint("CENTER")
        dialog:SetFrameStrata("FULLSCREEN_DIALOG")
        dialog:SetClampedToScreen(true)
        dialog:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 } })
        local title = dialog:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOP", 0, -18)
        title:SetText("Confirm the mark")
        dialog.message = dialog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        dialog.message:SetPoint("TOPLEFT", 22, -45)
        dialog.message:SetPoint("TOPRIGHT", -22, -45)
        dialog.message:SetJustifyH("LEFT")
        dialog.message:SetHeight(48)
        local close = CreateFrame("Button", nil, dialog, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
        dialog.scroll = CreateFrame("ScrollFrame", nil, dialog, "UIPanelScrollFrameTemplate")
        dialog.scroll:SetPoint("TOPLEFT", 22, -100)
        dialog.scroll:SetPoint("BOTTOMRIGHT", -40, 50)
        dialog.content = CreateFrame("Frame", nil, dialog.scroll)
        dialog.content:SetWidth(370)
        dialog.scroll:SetScrollChild(dialog.content)
        dialog.buttons = {}
        dialog.anonymous = LedgerTable.CreateButton(dialog)
        dialog.anonymous:SetSize(180, 24)
        dialog.anonymous:SetPoint("BOTTOM", 95, 17)
        dialog.anonymous:SetText("Keep anonymous")
        LedgerTable.SetButtonSelected(dialog.anonymous, false)
        dialog.anonymous:SetScript("OnClick", function(self)
            local ok, err = Addon:ConfirmPickAttribution(self:GetParent().entry, nil)
            if not ok then Addon:Print(err); return end
            self:GetParent():Hide()
            ns.UI:RefreshIfShown()
        end)
        dialog.confirm = LedgerTable.CreateButton(dialog)
        dialog.confirm:SetSize(180, 24)
        dialog.confirm:SetPoint("BOTTOM", -95, 17)
        dialog.confirm:SetText("Confirm")
        dialog.confirm:SetDisabledFontObject("GameFontDisableSmall")
        LedgerTable.SetButtonSelected(dialog.confirm, false)
        dialog.confirm:SetScript("OnClick", function(self)
            local window = self:GetParent()
            local ok, err = Addon:ConfirmPickAttribution(window.entry, window.selectedSource)
            if not ok then Addon:Print(err); return end
            window:Hide()
            ns.UI:RefreshIfShown()
        end)
    end
    local dialog = attributionDialog
    dialog.entry = entry
    dialog.selectedSource = entry.attributionSource
    local message = "Select a source only if its loot came from the picked target."
    if entry.sourcesIncomplete then
        message = "Some source details are unavailable. This job cannot be safely attributed."
    elseif #entry.sources > 1 then
        message = message .. "\nMultiple loot sources were present; only the selected source's loot is attributed."
    elseif entry.attributionAutomatic then
        message = "The only source was selected automatically; it is not a verified target."
            .. "\nConfirm it below or clear the attribution."
    else
        message = message .. "\nThe source is a suggestion, not a verified target."
    end
    dialog.message:SetText(message)
    dialog.anonymous:SetText(entry.attributionSource and "Clear attribution" or "Keep anonymous")
    dialog.confirm:SetEnabled(dialog.selectedSource ~= nil and not entry.sourcesIncomplete)
    for index, source in ipairs(entry.sources) do
        local button = dialog.buttons[index]
        if not button then
            button = LedgerTable.CreateButton(dialog.content)
            dialog.buttons[index] = button
            button:SetHeight(28)
            button:SetPoint("TOPLEFT", 0, -(index - 1) * 28)
            button:SetPoint("TOPRIGHT", 0, -(index - 1) * 28)
            button:SetScript("OnClick", function(self)
                local window = attributionDialog
                window.selectedSource = self.sourceIndex
                window.confirm:SetEnabled(true)
                for _, sourceButton in ipairs(window.buttons) do
                    LedgerTable.SetButtonSelected(sourceButton, sourceButton.sourceIndex == self.sourceIndex)
                end
            end)
        end
        local count = 0
        for _, item in ipairs(source.items) do count = count + item.qty end
        local name = (ns.MarkCensus and ns.MarkCensus[source.npc]) or ("NPC " .. source.npc)
        button.sourceIndex = index
        button:SetText(("%s (#%d, %s) - %s, %d items"):format(
            name, source.npc, source.guid:sub(-8), ns.CoinsText(source.copper), count))
        button:SetEnabled(not entry.sourcesIncomplete)
        LedgerTable.SetButtonSelected(button, dialog.selectedSource == index)
        button:Show()
    end
    for index = #entry.sources + 1, #dialog.buttons do dialog.buttons[index]:Hide() end
    dialog.content:SetHeight(math.max(1, #entry.sources * 28))
    dialog.scroll:SetVerticalScroll(0)
    dialog.scroll:UpdateScrollChildRect()
    dialog:Show()
end

local function CreateRow(frame)
    local row = CreateFrame("Button", nil, frame.tableContent)
    row:SetHeight(ROW_HEIGHT)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints(row)
    row.hover = row:CreateTexture(nil, "HIGHLIGHT")
    row.hover:SetAllPoints(row)
    row.hover:SetColorTexture(0.58, 0.49, 0.28, 0.18)
    row:SetScript("OnClick", function(self)
        if self.historyEntry then
            local selection = frame.historySelection
            local rows = frame.tableRender and frame.tableRender.rows
            local additive = IsControlKeyDown() or IsMetaKeyDown()
            local anchorIndex
            if IsShiftKeyDown() and rows then
                for index, data in ipairs(rows) do
                    if data.historyEntry == frame.historyAnchor then anchorIndex = index; break end
                end
            end
            if anchorIndex then
                if not additive then
                    selection = {}
                    frame.historySelection = selection
                end
                local first, last = math.min(anchorIndex, self.historyIndex), math.max(anchorIndex, self.historyIndex)
                for index = first, last do selection[rows[index].historyEntry] = true end
            elseif additive then
                selection[self.historyEntry] = not selection[self.historyEntry] or nil
                frame.historyAnchor = self.historyEntry
            else
                frame.historySelection = { [self.historyEntry] = true }
                frame.historyAnchor = self.historyEntry
            end
            ns.UI:UpdateTakeActions()
            if frame.tableRender then frame.tableRender.renderedFirst = nil end
            LedgerTable.RefreshVisible(frame)
            return
        end
        if self.mapID and self.mapID > 0 then
            ns.Map:OpenLocation(self.mapID, self.subzone, self.positionX, self.positionY, self.location)
        end
    end)
    row.cells = {}
    for cellIndex = 1, MAX_COLUMNS do
        local cell = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        cell:SetJustifyH("LEFT")
        cell:SetWordWrap(false)
        row.cells[cellIndex] = cell
    end
    row.lootButtons = {}
    row.goodsLocationButtons = {}
    row.difficultyIndicator = CreateFrame("Button", nil, row)
    row.difficultyIndicator:SetSize(20, ROW_HEIGHT)
    local indicatorLabel = row.difficultyIndicator:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    indicatorLabel:SetAllPoints()
    row.difficultyIndicator:SetFontString(indicatorLabel)
    row.difficultyIndicator:SetNormalFontObject("GameFontNormalSmall")
    row.difficultyIndicator:SetHighlightFontObject("GameFontHighlightSmall")
    row.difficultyIndicator:SetText("(i)")
    row.difficultyIndicator:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Difficulty")
        GameTooltip:AddLine(DifficultyName(self.difficulty), 1, 1, 1)
        GameTooltip:Show()
    end)
    row.difficultyIndicator:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    row.difficultyIndicator:Hide()
    row.classificationIndicator = CreateFrame("Button", nil, row)
    row.classificationIndicator:SetSize(20, ROW_HEIGHT)
    row.classificationIndicator.icon = row.classificationIndicator:CreateTexture(nil, "ARTWORK")
    row.classificationIndicator.icon:SetSize(16, 16)
    row.classificationIndicator.icon:SetPoint("CENTER")
    row.classificationIndicator:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.label)
        if self.difficulty then
            GameTooltip:AddDoubleLine("Difficulty", DifficultyName(self.difficulty), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:Show()
    end)
    row.classificationIndicator:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    row.classificationIndicator:Hide()
    row.attributionButton = LedgerTable.CreateButton(row)
    row.attributionButton:SetSize(20, ROW_HEIGHT)
    row.attributionButton:SetText("?")
    row.attributionButton:SetScript("OnClick", function(self)
        if self.entry then ShowAttributionDialog(frame, self.entry) end
    end)
    row.attributionButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Review possible loot sources")
        if self.entry and self.entry.attributionAutomatic then
            GameTooltip:AddLine("Automatically attributed; the target is not verified.", 1, 1, 1, true)
        else
            GameTooltip:AddLine("The source is not automatically matched to the target.", 1, 1, 1, true)
        end
        if self.entry and #self.entry.sources > 1 then
            GameTooltip:AddLine("This job's totals include multiple loot sources.", 1, 0.74, 0.23, true)
        end
        GameTooltip:Show()
    end)
    row.attributionButton:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    row.attributionButton:Hide()
    row.expand = LedgerTable.CreateButton(row)
    row.expand:SetSize(20, 20)
    row.expand:SetScript("OnClick", function(self)
        expandedLoot[self.lootKey] = not expandedLoot[self.lootKey] or nil
        GameTooltip:Hide()
        ns.UI:RefreshTable()
    end)
    row.expand:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText((self.expanded and "Show fewer " or "Show all ")
            .. (self.contentLabel or "items"))
        if self.searchChildMatch then GameTooltip:AddLine("Contains a search match", 1, 0.74, 0.23) end
        GameTooltip:Show()
    end)
    row.expand:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function RenderRows(frame, activeView, columns, widths, lootColumn, rows, first, last, rowOffset)
    local viewportTop = frame.scroll:GetVerticalScroll()
    local viewportBottom = viewportTop + frame.scroll:GetHeight()
    for rowIndex = first, last do
        local data = rows[rowIndex]
        local poolIndex = rowIndex - first + 1
        local row = frame.rowPool[poolIndex]
        if not row then
            row = CreateRow(frame)
            frame.rowPool[poolIndex] = row
        end

        local expanded, perLine, overflow, rowHeight = RowLayout(data, lootColumn, widths,
            activeView == Views.Containers)
        local rowTop = rowOffset
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", frame.tableContent, "TOPLEFT", 0, -rowOffset)
        row:SetPoint("TOPRIGHT", frame.tableContent, "TOPRIGHT", 0, -rowOffset)
        row:SetHeight(rowHeight)
        rowOffset = rowOffset + rowHeight
        row.mapID = activeView == Views.Locations and tonumber(data.mapID) or nil
        row.subzone = activeView == Views.Locations and data.subzone or nil
        row.positionX = activeView == Views.Locations and data.positionX or nil
        row.positionY = activeView == Views.Locations and data.positionY or nil
        row.location = activeView == Views.Locations and data.lootKey or nil
        row.historyEntry = activeView == Views.History and data.historyEntry or nil
        row.historyIndex = row.historyEntry and rowIndex or nil
        if row.historyEntry and frame.historySelection[row.historyEntry] then
            row.bg:SetColorTexture(0.46, 0.33, 0.14, 0.55)
        else
            row.bg:SetColorTexture(0.25, 0.20, 0.13, rowIndex % 2 == 0 and 0.24 or 0.08)
        end
        row:Show()
        row.expand.lootKey = nil
        row.expand:Hide()
        if GameTooltip:IsOwned(row.difficultyIndicator) then GameTooltip:Hide() end
        row.difficultyIndicator.difficulty = nil
        row.difficultyIndicator:Hide()
        if GameTooltip:IsOwned(row.classificationIndicator) then GameTooltip:Hide() end
        row.classificationIndicator.difficulty = nil
        row.classificationIndicator:Hide()
        if GameTooltip:IsOwned(row.attributionButton) then GameTooltip:Hide() end
        row.attributionButton.entry = nil
        row.attributionButton:Hide()
        local rowX = 0
        local renderedLoot = false
        local renderedLocations = false
        for columnIndex, column in ipairs(columns) do
            local cell = row.cells[columnIndex]
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "TOPLEFT", rowX + 7, -ROW_HEIGHT / 2)
            if columnIndex == #columns then
                cell:SetPoint("RIGHT", row, "TOPRIGHT", -5, -ROW_HEIGHT / 2)
            else
                cell:SetWidth(widths[columnIndex] - 12)
            end
            local limit = not expanded and (activeView == Views.Items and 1 or perLine) or nil
            local value = column.key == "loot" and LedgerRows.GetLoot(data, limit) or data[column.key]
            if column.key == "loot" then
                cell:SetText("")
                renderedLoot = true
                RenderLoot(row, value, rowX + 7, activeView == Views.Items, expanded, perLine,
                    activeView == Views.Containers and "openings" or "lifts", frame.matchQuery,
                    rowTop, viewportTop, viewportBottom)
            elseif column.key == "goodsLocations" then
                local label = not data.locations and "Not tracked"
                    or (#data.locations == 0 and "Not recorded" or "")
                cell:SetText(HighlightText(label, frame.matchQuery))
                renderedLocations = true
                if data.locations then
                    RenderGoodsLocations(row, LedgerRows.GetItemLocations(data), rowX + 7,
                        math.max(1, widths[columnIndex] - 14 - (overflow and 24 or 0)), expanded,
                        rowTop, viewportTop, viewportBottom, frame.matchQuery)
                else
                    for _, button in ipairs(row.goodsLocationButtons) do
                        if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
                        button.goodsLocation = nil
                        button:Hide()
                    end
                end
            else
                cell:SetText(HighlightText(column.format and column.format(value, data) or value, frame.matchQuery))
                if (activeView == Views.Creatures or activeView == Views.History) and column.key == "name" then
                    local classification = data.classification
                    local icon = ns.Readable(classification) and CLASSIFICATION_ICONS[classification]
                    local hasDifficulty = data.diff ~= nil and data.diff ~= 0
                    local hasAttribution = activeView == Views.History and data.attributionEntry
                    if icon or hasDifficulty or hasAttribution then
                        local indicators = (icon or hasDifficulty) and 1 or 0
                        if hasAttribution then indicators = indicators + 1 end
                        local nameWidth = math.max(1, widths[columnIndex] - 12 - indicators * 20)
                        cell:SetWidth(nameWidth)
                        local indicatorX = rowX + 7 + math.min(cell:GetStringWidth(), nameWidth) + 2
                        if icon then
                            row.classificationIndicator:ClearAllPoints()
                            row.classificationIndicator:SetPoint("LEFT", row, "TOPLEFT", indicatorX, -ROW_HEIGHT / 2)
                            row.classificationIndicator.icon:SetAtlas(icon.atlas)
                            row.classificationIndicator.label = icon.label
                            row.classificationIndicator.difficulty = hasDifficulty and data.diff or nil
                            row.classificationIndicator:Show()
                        elseif hasDifficulty then
                            row.difficultyIndicator:ClearAllPoints()
                            row.difficultyIndicator:SetPoint("LEFT", row, "TOPLEFT", indicatorX, -ROW_HEIGHT / 2)
                            row.difficultyIndicator.difficulty = data.diff
                            row.difficultyIndicator:Show()
                        end
                        if icon or hasDifficulty then indicatorX = indicatorX + 20 end
                        if hasAttribution then
                            row.attributionButton:ClearAllPoints()
                            row.attributionButton:SetPoint("LEFT", row, "TOPLEFT", indicatorX, -ROW_HEIGHT / 2)
                            row.attributionButton.entry = data.attributionEntry
                            row.attributionButton:Show()
                        end
                    end
                end
            end
            if overflow and (column.key == "goodsLocations"
                or (column.key == "loot" and activeView ~= Views.Items and activeView ~= Views.Containers)) then
                row.expand.lootKey = data.locationKey or data.expansionKey or data.lootKey
                row.expand.searchChildMatch = frame.matchQuery ~= "" and data.searchChildMatch
                row.expand.expanded = expanded
                row.expand.contentLabel = activeView == Views.Containers and "items and locations"
                    or (column.key == "goodsLocations" and "locations" or "items")
                row.expand:ClearAllPoints()
                row.expand:SetPoint("RIGHT", row, "TOPRIGHT", -4, -ROW_HEIGHT / 2)
                local marker = expanded and "-" or "+"
                if row.expand.searchChildMatch then marker = marker .. "*" end
                row.expand:SetText(marker)
                LedgerTable.SetButtonSelected(row.expand, expanded)
                row.expand:Show()
            end
            cell:Show()
            rowX = rowX + widths[columnIndex]
        end
        if not renderedLoot then
            for _, button in ipairs(row.lootButtons) do button:Hide() end
        end
        if not renderedLocations then
            for _, button in ipairs(row.goodsLocationButtons) do
                if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
                button.goodsLocation = nil
                button:Hide()
            end
        end
        for columnIndex = #columns + 1, MAX_COLUMNS do
            row.cells[columnIndex]:Hide()
        end
    end
    for poolIndex = last - first + 2, #frame.rowPool do
        local row = frame.rowPool[poolIndex]
        ClearRowReferences(row)
        row:Hide()
    end
end

function LedgerTable.RefreshVisible(frame)
    local render = frame.tableRender
    if not render then return end
    local offset = frame.scroll:GetVerticalScroll()
    local count = #render.rows
    local low, high = 1, count
    while low <= high do
        local middle = math.floor((low + high) / 2)
        if render.offsets[middle + 1] <= offset then low = middle + 1 else high = middle - 1 end
    end
    local first, last = low, low - 1
    local bottom = offset + frame.scroll:GetHeight()
    while last < count and render.offsets[last + 1] < bottom do last = last + 1 end
    local firstLine = math.floor(offset / ROW_HEIGHT)
    local lastLine = math.ceil(bottom / ROW_HEIGHT)
    if render.renderedFirst == first and render.renderedLast == last
        and render.renderedFirstLine == firstLine and render.renderedLastLine == lastLine then return end
    ClearVisibleLoot(render, first, last)
    render.renderedFirst, render.renderedLast = first, last
    render.renderedFirstLine, render.renderedLastLine = firstLine, lastLine
    RenderRows(frame, render.view, render.columns, render.widths, render.lootColumn,
        render.rows, first, last, render.offsets[first])
end

local function SetRender(frame, render)
    frame.tableRender = nil
    -- Offsets describe the full sorted row set; only the visible rows get frames.
    render.offsets = { 0 }
    for _, row in ipairs(render.rows) do
        local _, _, _, height = RowLayout(row, render.lootColumn, render.widths,
            render.view == Views.Containers)
        render.offsets[#render.offsets + 1] = render.offsets[#render.offsets] + height
    end
    frame.tableContent:SetHeight(math.max(1, render.offsets[#render.offsets]))
    frame.scroll:UpdateScrollChildRect()
    if frame.scroll:GetVerticalScroll() > frame.scroll:GetVerticalScrollRange() then
        frame.scroll:SetVerticalScroll(frame.scroll:GetVerticalScrollRange())
    end
    frame.tableRender = render
    LedgerTable.RefreshVisible(frame)
end

function LedgerTable.Refresh(frame, activeView, columns, sort)
    if not frame or activeView == Views.Report then return end
    ClearVisibleLoot(frame.tableRender)
    frame.tableRender = nil

    for index, button in ipairs(frame.headerButtons[activeView]) do
        local column = columns[index]
        local marker = sort.key == column.key and (sort.ascending and " ^" or " v") or ""
        button:SetText(column.label .. marker)
        LedgerTable.SetButtonSelected(button, sort.key == column.key)
    end

    -- Data-change messages invalidate the cached rows and their history totals together.
    frame.rowCache = frame.rowCache or {}
    local cached = frame.rowCache[activeView]
    if not cached then
        cached = { rows = LedgerRows.GetRows(activeView) }
        if activeView == Views.History then
            cached.footerTotals = ns.Stats:GetFooterTotals(activeView, cached.rows)
        end
        frame.rowCache[activeView] = cached
    end
    local allRows = cached.rows
    if cached.sortKey ~= sort.key or cached.ascending ~= sort.ascending then
        LedgerRows.SortRows(allRows, sort)
        cached.sortKey, cached.ascending = sort.key, sort.ascending
    end
    local search = LedgerRows.ParseSearch(allRows, activeView, frame.searchQuery)
    frame.matchQuery = search.text
    local rows = LedgerRows.FilterRows(allRows, columns, search)
    local footerTotals = #search.filters > 0 and ns.Stats:GetFooterTotals(activeView, rows)
        or cached.footerTotals or ns.Stats:GetFooterTotals(activeView)
    local footerColumns = FOOTER_COLUMNS[activeView]
    for _, row in ipairs(frame.tableFooter.rows) do
        for _, cell in ipairs(row.cells) do cell:Hide() end
    end
    local widths, totalWidth, lootColumn = {}, 0, nil
    for index, column in ipairs(columns) do
        widths[index] = column.width
        if activeView == Views.Containers and column.key == "loot" then
            local maxItems = 0
            for _, row in ipairs(rows) do maxItems = math.max(maxItems, row.lootCount) end
            local label = frame.headerButtons[activeView][index]:GetFontString()
            local minimum = math.ceil(label:GetStringWidth()) + 12
            widths[index] = math.max(minimum, math.min(column.width, 14 + maxItems * LOOT_BUTTON_WIDTH))
        end
        local cellKey = footerColumns[column.key]
        if cellKey then
            frame.lootMeasure:SetText(FooterText(column, footerTotals, cellKey))
            widths[index] = math.max(widths[index], math.ceil(frame.lootMeasure:GetStringWidth()) + 12)
        end
        if (column.key == "loot" and activeView ~= Views.Items)
            or (column.key == "goodsLocations" and activeView ~= Views.Containers) then
            lootColumn = index
        end
    end
    for _, width in ipairs(widths) do totalWidth = totalWidth + width end
    local minimumLastWidth = widths[#columns]
    local viewportWidth = math.max(1, frame:GetWidth() - 48)
    if totalWidth < viewportWidth then
        local extra = viewportWidth - totalWidth
        local fixedColumn = activeView == Views.Items and 1
            or (activeView == Views.Containers and lootColumn or nil)
        local weight = totalWidth - (fixedColumn and widths[fixedColumn] or 0)
        local allocated = 0
        for index = 1, #columns do
            if index ~= fixedColumn then
                local addition = index == #columns and extra - allocated
                    or extra * widths[index] / weight
                widths[index] = widths[index] + addition
                allocated = allocated + addition
            end
        end
        totalWidth = viewportWidth
    end
    frame.tableMinWidth = totalWidth - widths[#columns] + minimumLastWidth
    frame.header:SetWidth(totalWidth)
    frame.tableContent:SetWidth(totalWidth)
    local headerX = 0
    for index, button in ipairs(frame.headerButtons[activeView]) do
        button:ClearAllPoints()
        button:SetPoint("LEFT", frame.header, "LEFT", headerX, 0)
        if index == #columns then
            button:SetPoint("RIGHT", frame.header, "RIGHT", 0, 0)
        else
            button:SetWidth(widths[index])
        end
        local cellKey = footerColumns[columns[index].key]
        if cellKey then
            local row = frame.tableFooter.rows[1]
            local cell = row.cells[index]
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "LEFT", headerX + 7, 0)
            if index == #columns then
                cell:SetPoint("RIGHT", row, "RIGHT", -5, 0)
            else
                cell:SetWidth(widths[index] - 12)
            end
            cell:SetText(FooterText(columns[index], footerTotals, cellKey))
            cell:Show()
        end
        headerX = headerX + widths[index]
    end
    LedgerTable.ResizeViewport(frame, frame:GetWidth())
    if lootColumn == #columns then
        widths[lootColumn] = widths[lootColumn] + frame.tableContent:GetWidth() - totalWidth
    end
    if activeView == Views.History then
        frame.tableSummary:SetText("Recent jobs, including attempts with no take")
    elseif activeView == Views.Creatures then
        frame.tableSummary:SetText("Marks whose pockets were lifted, with their haul and possible take")
    elseif activeView == Views.Locations then
        frame.tableSummary:SetText("Click a Haunt to reveal it on the map")
    elseif activeView == Views.Items then
        local description = "Odds use recorded lifts from marks known to drop each good"
        for _, item in ipairs(allRows) do
            if item.dropRateApproximate then
                description = description .. " (legacy rates estimated)"
                break
            end
        end
        frame.tableSummary:SetText(description)
    elseif activeView == Views.Containers then
        frame.tableSummary:SetText("Lockboxes cracked, with their gains and possible take")
    end
    if search.error then
        frame.tableSummary:SetText(search.error)
        frame.empty:SetText("No matching records")
    elseif frame.searchQuery ~= "" then
        local totalsLabel = #search.filters == 0 and "Totals include all records."
            or (activeView == Views.Creatures and "Totals: matching identified marks."
                or "Totals: matching recent jobs.")
        frame.tableSummary:SetText(("%d of %d rows match. %s"):format(#rows, #allRows, totalsLabel))
        frame.empty:SetText("No matching records")
    elseif activeView == Views.Creatures then
        frame.empty:SetText("No pockets lifted from these marks yet")
    elseif activeView == Views.Items then
        frame.empty:SetText("No goods recorded yet")
    elseif activeView == Views.Containers then
        frame.empty:SetText("No lockboxes cracked yet")
    else
        frame.empty:SetText("Nothing recorded yet")
    end
    if #rows == 0 then frame.empty:Show() else frame.empty:Hide() end

    frame.baseTableSummary = frame.tableSummary:GetText()
    ns.UI:UpdateTakeActions()
    local render = { rows = rows, columns = columns, widths = widths, lootColumn = lootColumn, view = activeView }
    SetRender(frame, render)
    frame.scroll:UpdateScrollChildRect()
end
