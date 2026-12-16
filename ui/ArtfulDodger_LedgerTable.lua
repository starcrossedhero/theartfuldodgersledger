local _, ns = ...
if not ns.Addon then return end

local LedgerTable = {}
ns.LedgerTable = LedgerTable
local LedgerRows = ns.LedgerRows

local ROW_HEIGHT = 24
local MAX_COLUMNS = 8
local LOOT_BUTTON_WIDTH = 22
local FOOTER_COLUMNS = {
    history = { items = "items", copper = "copper" },
    creatures = { picks = "picks", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
    locations = { picks = "picks", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
    items = { count = "count" },
    containers = { openings = "openings", copper = "copper", avgCopper = "avgCopper", quantity = "quantity" },
}
local expandedLoot = setmetatable({}, { __mode = "k" })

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
    if button.hasDetails then
        local estimate = button.approximate and " (estimated)" or ""
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Possible Take", 0.9, 0.82, 0.45)
        local average = button.averageQuantity
            and ("%d%s"):format(math.floor(button.averageQuantity + 0.5), estimate) or "--"
        local rate = button.dropRate and ("%d%%%s"):format(math.floor(button.dropRate + 0.5), estimate) or "--"
        GameTooltip:AddDoubleLine("  Average quantity per drop", average, 0.9, 0.9, 0.9, 0.7, 0.85, 0.7)
        GameTooltip:AddDoubleLine("  Drop rate", rate, 0.9, 0.9, 0.9, 0.7, 0.85, 0.7)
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
    button:SetScript("OnEnter", function(self)
        ShowLootTooltip(self)
    end)
    button:SetScript("OnLeave", function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    row.lootButtons[index] = button
    return button
end

local function RenderLoot(row, items, x, compact, expanded, perLine, sampleLabel)
    items = items or {}
    local limit = compact and 1 or (expanded and #items or math.min(perLine, #items))
    for index, item in ipairs(items) do
        if index > limit then break end
        local button = CreateLootButton(row, index)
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
        button.icon:SetTexture(item.icon or ItemIcon(item.id))
        button:Show()
        if GameTooltip:IsOwned(button) then ShowLootTooltip(button) end
    end
    for index = limit + 1, #(row.lootButtons or {}) do
        row.lootButtons[index]:Hide()
    end
end

local function FooterText(column, totals, key)
    local value = totals[key]
    return column.format and column.format(value, totals) or tostring(value)
end

local function RowLayout(data, lootColumn, widths)
    local expanded = data.lootKey and expandedLoot[data.lootKey]
    local perLine = lootColumn and math.max(1, math.floor((widths[lootColumn] - 14) / LOOT_BUTTON_WIDTH)) or 1
    local overflow = data.lootKey and data.lootCount > perLine
    if overflow then
        perLine = math.max(1, math.floor((widths[lootColumn] - 14 - 24) / LOOT_BUTTON_WIDTH))
    end
    local lines = expanded and math.max(1, math.ceil(data.lootCount / perLine)) or 1
    return expanded, perLine, overflow, lines * ROW_HEIGHT
end

local function ClearRowReferences(row)
    row.location = nil
    row.expand.lootKey = nil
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
    for _, row in ipairs(frame.rowPool) do ClearRowReferences(row) end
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
            button.icon:SetTexture(nil)
        end
    end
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
    row.expand = LedgerTable.CreateButton(row)
    row.expand:SetSize(20, 20)
    row.expand:SetScript("OnClick", function(self)
        expandedLoot[self.lootKey] = not expandedLoot[self.lootKey] or nil
        GameTooltip:Hide()
        ns.UI:RefreshTable()
    end)
    row.expand:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(expandedLoot[self.lootKey] and "Show fewer items" or "Show all items")
        GameTooltip:Show()
    end)
    row.expand:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local function RenderRows(frame, activeView, columns, widths, lootColumn, rows, first, last, rowOffset)
    for rowIndex = first, last do
        local data = rows[rowIndex]
        local poolIndex = rowIndex - first + 1
        local row = frame.rowPool[poolIndex]
        if not row then
            row = CreateRow(frame)
            frame.rowPool[poolIndex] = row
        end

        local expanded, perLine, overflow, rowHeight = RowLayout(data, lootColumn, widths)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", frame.tableContent, "TOPLEFT", 0, -rowOffset)
        row:SetPoint("TOPRIGHT", frame.tableContent, "TOPRIGHT", 0, -rowOffset)
        row:SetHeight(rowHeight)
        rowOffset = rowOffset + rowHeight
        row.mapID = activeView == "locations" and tonumber(data.mapID) or nil
        row.subzone = activeView == "locations" and data.subzone or nil
        row.positionX = activeView == "locations" and data.positionX or nil
        row.positionY = activeView == "locations" and data.positionY or nil
        row.location = activeView == "locations" and data.lootKey or nil
        row.bg:SetColorTexture(0.25, 0.20, 0.13, rowIndex % 2 == 0 and 0.24 or 0.08)
        row:Show()
        row.expand.lootKey = nil
        row.expand:Hide()
        local rowX = 0
        local renderedLoot = false
        for columnIndex, column in ipairs(columns) do
            local cell = row.cells[columnIndex]
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "TOPLEFT", rowX + 7, -ROW_HEIGHT / 2)
            if columnIndex == #columns then
                cell:SetPoint("RIGHT", row, "TOPRIGHT", -5, -ROW_HEIGHT / 2)
            else
                cell:SetWidth(widths[columnIndex] - 12)
            end
            local value = column.key == "loot" and LedgerRows.GetLoot(data) or data[column.key]
            if column.key == "loot" then
                cell:SetText("")
                renderedLoot = true
                RenderLoot(row, value, rowX + 7, activeView == "items", expanded, perLine,
                    activeView == "containers" and "openings" or "pockets")
                if overflow then
                    row.expand.lootKey = data.lootKey
                    row.expand:ClearAllPoints()
                    row.expand:SetPoint("RIGHT", row, "TOPRIGHT", -4, -ROW_HEIGHT / 2)
                    row.expand:SetText(expanded and "-" or "+")
                    LedgerTable.SetButtonSelected(row.expand, expanded)
                    row.expand:Show()
                end
            else
                cell:SetText(column.format and column.format(value, data) or tostring(value or ""))
            end
            cell:Show()
            rowX = rowX + widths[columnIndex]
        end
        if not renderedLoot then
            for _, button in ipairs(row.lootButtons) do button:Hide() end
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
    if render.renderedFirst == first and render.renderedLast == last then return end
    ClearVisibleLoot(render, first, last)
    render.renderedFirst, render.renderedLast = first, last
    RenderRows(frame, render.view, render.columns, render.widths, render.lootColumn,
        render.rows, first, last, render.offsets[first])
end

local function SetRender(frame, render)
    frame.tableRender = nil
    -- Offsets describe the full sorted row set; only the visible rows get frames.
    render.offsets = { 0 }
    for _, row in ipairs(render.rows) do
        local _, _, _, height = RowLayout(row, render.lootColumn, render.widths)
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
    if not frame or activeView == "report" then return end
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
        if activeView == "history" then
            cached.footerTotals = ns.Stats:GetFooterTotals(activeView, cached.rows)
        end
        frame.rowCache[activeView] = cached
    end
    local rows = cached.rows
    if cached.sortKey ~= sort.key or cached.ascending ~= sort.ascending then
        LedgerRows.SortRows(rows, sort)
        cached.sortKey, cached.ascending = sort.key, sort.ascending
    end
    local footerTotals = cached.footerTotals or ns.Stats:GetFooterTotals(activeView)
    local footerColumns = FOOTER_COLUMNS[activeView]
    for _, row in ipairs(frame.tableFooter.rows) do
        for _, cell in ipairs(row.cells) do cell:Hide() end
    end
    local widths, totalWidth, lootColumn = {}, 0, nil
    for index, column in ipairs(columns) do
        widths[index] = column.width
        local cellKey = footerColumns[column.key]
        if cellKey then
            frame.lootMeasure:SetText(FooterText(column, footerTotals, cellKey))
            widths[index] = math.max(widths[index], math.ceil(frame.lootMeasure:GetStringWidth()) + 12)
        end
        if column.key == "loot" and activeView ~= "items" then lootColumn = index end
    end
    for _, width in ipairs(widths) do totalWidth = totalWidth + width end
    local minimumLastWidth = widths[#columns]
    local viewportWidth = math.max(1, frame:GetWidth() - 48)
    if totalWidth < viewportWidth then
        local extra = viewportWidth - totalWidth
        local weight = totalWidth - (activeView == "items" and widths[1] or 0)
        local allocated = 0
        for index = 1, #columns do
            if activeView ~= "items" or index ~= 1 then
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
    if activeView == "history" then
        frame.tableSummary:SetText("Recent jobs, including attempts with no take")
    elseif activeView == "creatures" then
        frame.tableSummary:SetText("Marks whose pockets were lifted, with their haul and possible take")
    elseif activeView == "locations" then
        frame.tableSummary:SetText("Click a row to reveal the location on the map.")
    elseif activeView == "items" then
        local description = "Goods lifted from pockets, with quantities and take rates"
        for _, item in ipairs(rows) do
            if item.dropRateApproximate then
                description = description .. " (legacy rates estimated)"
                break
            end
        end
        frame.tableSummary:SetText(description)
    elseif activeView == "containers" then
        frame.tableSummary:SetText("Lockboxes cracked, with their gains and possible take")
    end
    if activeView == "creatures" then
        frame.empty:SetText("No pockets lifted from these marks yet")
    elseif activeView == "items" then
        frame.empty:SetText("No goods recorded yet")
    elseif activeView == "containers" then
        frame.empty:SetText("No lockboxes cracked yet")
    else
        frame.empty:SetText("Nothing recorded yet")
    end
    if #rows == 0 then frame.empty:Show() else frame.empty:Hide() end

    local render = { rows = rows, columns = columns, widths = widths, lootColumn = lootColumn, view = activeView }
    SetRender(frame, render)
    frame.scroll:UpdateScrollChildRect()
end
