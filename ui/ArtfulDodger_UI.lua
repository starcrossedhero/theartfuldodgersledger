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
local frame
local inspectFrame
local activeView = "history"
local refreshPending = false
local refreshGeneration = 0
local sortState = {
    history = { key = "time", ascending = false },
    creatures = { key = "avgCopper", ascending = false },
    locations = { key = "avgCopper", ascending = false },
    items = { key = "count", ascending = false },
    containers = { key = "openings", ascending = false },
}

local TABLE_WIDTH = 840
local ROW_HEIGHT = 24
local MAX_COLUMNS = 8
local LOOT_PER_LINE = 3
local expandedLoot = setmetatable({}, { __mode = "k" })

local function CreateLedgerButton(parent)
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

local function SetLedgerButtonSelected(button, selected)
    if selected then
        button.background:SetColorTexture(0.24, 0.18, 0.10, 0.95)
        button.accent:SetColorTexture(0.78, 0.61, 0.29, 1)
    else
        button.background:SetColorTexture(0.08, 0.07, 0.055, 0.8)
        button.accent:SetColorTexture(0.36, 0.29, 0.17, 0.65)
    end
end

local FOLDER_COLOR = { 0.78, 0.66, 0.41 }
local FOLDER_EDGE = 4

-- Manila folder tab: the selected tab is taller and shares the folder's color so it merges into the frame.
local function CreateFolderTab(parent)
    local tab = CreateFrame("Button", nil, parent)
    local label = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", 3, 0)
    label:SetPoint("RIGHT", -3, 0)
    label:SetWordWrap(false)
    tab:SetFontString(label)
    tab.background = tab:CreateTexture(nil, "BACKGROUND")
    tab.background:SetAllPoints()
    tab.shade = tab:CreateTexture(nil, "ARTWORK")
    tab.shade:SetPoint("TOPLEFT")
    tab.shade:SetPoint("TOPRIGHT")
    tab.shade:SetHeight(1)
    local highlight = tab:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 0.95, 0.75, 0.18)
    return tab
end

local function PositionFolderTab(tab, extra)
    tab:ClearAllPoints()
    if tab.selected then
        tab:SetPoint("TOPLEFT", tab:GetParent(), "TOPLEFT", tab.tabX, -64 - extra)
        tab:SetHeight(30)
    else
        tab:SetPoint("TOPLEFT", tab:GetParent(), "TOPLEFT", tab.tabX, -69 - extra)
        tab:SetHeight(21)
    end
end

local function SetFolderTabSelected(tab, selected, extra)
    tab.selected = selected
    local r, g, b = unpack(FOLDER_COLOR)
    if selected then
        tab.background:SetColorTexture(r, g, b, 1)
        tab.shade:SetColorTexture(1, 0.93, 0.72, 0.6)
        tab:GetFontString():SetTextColor(0.16, 0.09, 0.03)
    else
        tab.background:SetColorTexture(r * 0.62, g * 0.62, b * 0.62, 1)
        tab.shade:SetColorTexture(0, 0, 0, 0.35)
        tab:GetFontString():SetTextColor(0.97, 0.88, 0.62)
    end
    PositionFolderTab(tab, extra or 0)
end

local function ResizeTableViewport(f, width)
    if not f.tableMinWidth or activeView == "report" then return end
    local viewportWidth = math.max(1, width - 67)
    local tableWidth = math.max(f.tableMinWidth, viewportWidth)
    f.header:SetWidth(tableWidth)
    f.tableContent:SetWidth(tableWidth)
    f.scroll:UpdateScrollChildRect()
    f.headerScroll:UpdateScrollChildRect()
    local maxScroll = math.max(0, tableWidth - viewportWidth)
    f.horizontalScroll:SetMinMaxValues(0, maxScroll)
    f.horizontalScroll:SetValue(math.min(f.horizontalScroll:GetValue(), maxScroll))
    f.UpdateHorizontalButtons()
    if maxScroll > 0 then f.horizontalScroll:Show() else f.horizontalScroll:Hide() end
end

local SUMMARY_LINE_HEIGHT = 12

local function ApplyHeaderOffset(f, extra)
    if f.headerExtra == extra then return end
    f.headerExtra = extra
    f.panel:SetPoint("TOPLEFT", f, "TOPLEFT", 11, -94 - extra)
    for _, tab in pairs(f.tabs) do
        PositionFolderTab(tab, extra)
    end
    f.headerScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98 - extra)
    f.headerScroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -53, -98 - extra)
    f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -126 - extra)
    f.reportScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98 - extra)
end

-- Each summary line stays whole when it fits; otherwise it splits at its " | " divider.
local function UpdateSummary(f)
    if not f.summaryLines or not f.reportScroll then return end
    f.summary:SetWidth(f:GetWidth() - 28)
    f.summary:SetText(table.concat(f.summaryLines, "\n"))
    -- Let the engine wrap and measure the real text; coin icons make manual width estimates unreliable.
    f.summaryMeasure:SetText("X")
    local lineHeight = math.max(1, f.summaryMeasure:GetStringHeight())
    local lines = math.floor(f.summary:GetStringHeight() / lineHeight + 0.5)
    local extra = math.max(0, lines - 2) * (lineHeight + 2)
    ApplyHeaderOffset(f, extra)
end

local function ItemQuantity(counts)
    local total = 0
    for _, count in pairs(counts or {}) do
        total = total + (tonumber(count) or 0)
    end
    return total
end

local function ItemSummary(counts, names, links, pickCounts, samplePicks, approximate)
    local items = {}
    for id, count in pairs(counts or {}) do
        local itemID, quantity = tonumber(id) or id, tonumber(count)
        if type(itemID) == "number" and quantity and quantity > 0 then
            local link = links and (links[id] or links[itemID])
            local name = names and (names[id] or names[itemID])
            if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
            local hits = tonumber(pickCounts and (pickCounts[id] or pickCounts[tostring(id)])) or 0
            local averageQuantity = hits > 0 and quantity / hits or 1
            items[#items + 1] = {
                name = name or tostring(id),
                id = itemID,
                link = link,
                count = quantity,
                hits = hits,
                samplePicks = samplePicks or 0,
                averageQuantity = averageQuantity,
                displayedQuantity = math.max(1, math.floor(averageQuantity + 0.5)),
                dropRate = samplePicks and samplePicks > 0
                    and (hits / samplePicks * 100) or nil,
                dropRateApproximate = approximate,
            }
        end
    end
    table.sort(items, function(a, b)
        if a.count == b.count then return a.name < b.name end
        return a.count > b.count
    end)
    return items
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

local function CreateLootButton(row, index)
    row.lootButtons = row.lootButtons or {}
    local button = row.lootButtons[index]
    if button then return button end

    button = CreateFrame("Button", nil, row)
    button:SetSize(94, 22)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(18, 18)
    button.icon:SetPoint("LEFT", button, "LEFT", 1, 0)
    button.count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.count:SetPoint("LEFT", button.icon, "RIGHT", 2, 0)
    button.count:SetJustifyH("LEFT")
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local shown = false
        if self.itemLink and GameTooltip.SetHyperlink then
            shown = pcall(GameTooltip.SetHyperlink, GameTooltip, self.itemLink)
        end
        if not shown and GameTooltip.SetItemByID then
            shown = pcall(GameTooltip.SetItemByID, GameTooltip, self.itemID)
        end
        if not shown then GameTooltip:SetText(self.itemName or tostring(self.itemID)) end
        if self.samplePicks and self.samplePicks > 0 then
            GameTooltip:AddLine(("Average drop: %.2f items (shown rounded)"):format(self.averageQuantity), 0.8, 0.8, 0.8)
            GameTooltip:AddLine(("%d total in %d drops across %d pockets"):format(
                self.totalQuantity, self.itemHits, self.samplePicks), 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.lootButtons[index] = button
    return button
end

local function LootText(item)
    local drop = item.dropRate and (" " .. math.floor(item.dropRate + 0.5) .. "%") or " --"
    return "x" .. tostring(item.displayedQuantity or 1) .. drop
end

local function LootButtonWidth(measure, item)
    measure:SetText(LootText(item))
    return 27 + math.ceil(measure:GetStringWidth())
end

local function RenderLoot(row, items, x, compact, expanded, measure)
    items = items or {}
    local limit = compact and 1 or (expanded and #items or math.min(LOOT_PER_LINE, #items))
    local offset = 0
    for index, item in ipairs(items) do
        if index > limit then break end
        if (index - 1) % LOOT_PER_LINE == 0 then offset = 0 end
        local width = compact and 22 or LootButtonWidth(measure, item)
        local button = CreateLootButton(row, index)
        button:ClearAllPoints()
        button:SetSize(width, 22)
        button:SetPoint("LEFT", row, "TOPLEFT", x + offset,
            -ROW_HEIGHT / 2 - math.floor((index - 1) / LOOT_PER_LINE) * ROW_HEIGHT)
        button.itemID = item.id
        button.itemLink = item.link
        button.itemName = item.name
        button.averageQuantity = item.averageQuantity or 1
        button.totalQuantity = item.count or 0
        button.itemHits = item.hits or 0
        button.samplePicks = item.samplePicks or 0
        button.icon:SetTexture(ItemIcon(item.id))
        button.count:SetText(LootText(item))
        if compact then button.count:Hide() else button.count:Show() end
        button:Show()
        offset = offset + width
    end
    for index = limit + 1, #(row.lootButtons or {}) do
        row.lootButtons[index]:Hide()
    end
end

local COLUMNS = {
    history = {
                { key = "time", label = "Time", width = 90, ascending = false,
          format = function(v) return type(v) == "number" and date("%m/%d %H:%M", v) or "" end },
                { key = "name", label = "Mark", width = 160 },
                { key = "zone", label = "Haunt", width = 130 },
                { key = "subzone", label = "Spot", width = 165 },
                { key = "outcome", label = "Job", width = 90 },
                { key = "items", label = "Qty", width = 60, ascending = false },
                { key = "copper", label = "Gains", width = 120, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
    },
    creatures = {
                    { key = "name", label = "Mark", width = 150 },
                    { key = "diff", label = "Diff", width = 65, ascending = true },
                    { key = "picks", label = "Lifts", width = 55, ascending = false },
                    { key = "copper", label = "Gains", width = 90, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
                    { key = "avgCopper", label = "Avg Purse", width = 90, ascending = false,
                format = function(v) return ns.Coins(v or 0) end },
                    { key = "quantity", label = "Items", width = 55, ascending = false },
                    { key = "loot", label = "Possible Take", width = 300 },
    },
    locations = {
                    { key = "mapID", label = "Map", width = 55, ascending = true },
                    { key = "zone", label = "Haunt", width = 120 },
                    { key = "subzone", label = "Spot", width = 120 },
                    { key = "picks", label = "Lifts", width = 55, ascending = false },
                    { key = "copper", label = "Gains", width = 90, ascending = false,
          format = function(v) return ns.Coins(v or 0) end },
                    { key = "avgCopper", label = "Avg Purse", width = 90, ascending = false,
                format = function(v) return ns.Coins(v or 0) end },
                    { key = "quantity", label = "Items", width = 55, ascending = false },
                    { key = "loot", label = "Possible Take", width = 250 },
        },
        items = {
            { key = "loot", label = "", width = 32 },
                { key = "name", label = "Find", width = 260 },
                { key = "count", label = "Quantity", width = 110, ascending = false },
                { key = "picks", label = "Lifts", width = 110, ascending = false,
                    format = function(v) return type(v) == "number" and v >= 0 and tostring(v) or "--" end },
                { key = "dropRate", label = "Take %", width = 85, ascending = false,
                    format = function(v, row)
                        if type(v) ~= "number" then return "--" end
                        return ("%.1f%%"):format(v)
                    end },
                { key = "last", label = "Last Lift", width = 140, ascending = false,
                    format = function(v) return type(v) == "number" and v > 0 and date("%m/%d %H:%M", v) or "" end },
    },
        containers = {
                { key = "name", label = "Box", width = 180 },
                { key = "openings", label = "Cracked", width = 70, ascending = false },
                { key = "copper", label = "Gains", width = 100, ascending = false,
                    format = function(v) return ns.Coins(v or 0) end },
                { key = "avgCopper", label = "Avg Box", width = 100, ascending = false,
                    format = function(v) return ns.Coins(v or 0) end },
                { key = "quantity", label = "Items", width = 55, ascending = false },
                { key = "loot", label = "Possible Take", width = 260 },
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
        UI:RefreshTable()
    end
end

local function GetRows(view)
    local db, rows = Addon.db, {}
    if view == "history" then
        for _, entry in ipairs(db.recent or {}) do
            rows[#rows + 1] = {
                time = entry.t or 0,
                name = entry.name or (entry.npc and tostring(entry.npc)) or "?",
                zone = entry.zone or "",
                subzone = entry.subzone or "",
                outcome = entry.outcome or "Picked",
                items = entry.items or 0,
                copper = entry.copper or 0,
            }
        end
    elseif view == "creatures" then
        for _, entry in pairs(db.npcs or {}) do
            if not entry.pocketless then
                rows[#rows + 1] = {
                    lootKey = entry,
                    name = ns.ResolveNPCName(entry.npc, entry.name),
                    diff = entry.diff or 0,
                    picks = entry.picks or 0,
                    copper = entry.copper or 0,
                    avgCopper = (entry.picks or 0) > 0 and (entry.copper or 0) / entry.picks or 0,
                    quantity = ItemQuantity(entry.items),
                    itemSamplePicks = entry.itemSamplePicks or 0,
                    loot = ItemSummary(entry.items, entry.itemNames, entry.itemLinks,
                        entry.itemPicks, entry.itemSamplePicks or 0, entry.itemRatesApproximate),
                }
            end
        end
    elseif view == "locations" then
        for mapKey, zones in pairs(db.locations or {}) do
            if type(zones) == "table" then
                for zoneKey, subzones in pairs(zones) do
                    if type(subzones) == "table" then
                        for subzoneKey, entry in pairs(subzones) do
                            if type(entry) == "table" then
                                rows[#rows + 1] = {
                                    lootKey = entry,
                                    mapID = entry.mapID or tonumber(mapKey) or 0,
                                    zone = entry.zone or zoneKey,
                                    subzone = entry.subzone or subzoneKey,
                                    picks = entry.picks or 0,
                                    copper = entry.copper or 0,
                                    avgCopper = (entry.picks or 0) > 0
                                        and (entry.copper or 0) / entry.picks or 0,
                                    quantity = ItemQuantity(entry.items),
                                    itemSamplePicks = entry.itemSamplePicks or 0,
                                    loot = ItemSummary(entry.items, entry.itemNames, entry.itemLinks,
                                        entry.itemPicks, entry.itemSamplePicks or 0,
                                        entry.itemRatesApproximate),
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    if view == "containers" then
        for itemKey, entry in pairs(db.containers or {}) do
            if type(entry) == "table" then
                local openings = tonumber(entry.openings) or 0
                rows[#rows + 1] = {
                    lootKey = entry,
                    id = entry.id or tonumber(itemKey) or 0,
                    name = entry.name or tostring(entry.id or itemKey),
                    openings = openings,
                    copper = entry.copper or 0,
                    avgCopper = openings > 0 and (entry.copper or 0) / openings or 0,
                    quantity = ItemQuantity(entry.items),
                    itemSamplePicks = entry.itemSamplePicks or 0,
                    loot = ItemSummary(entry.items, entry.itemNames, entry.itemLinks,
                        entry.itemPicks, entry.itemSamplePicks or 0),
                }
            end
            end
    end
    if view == "items" then
        for itemKey, entry in pairs(db.items or {}) do
            if type(entry) == "table" then
                rows[#rows + 1] = {
                    id = entry.id or tonumber(itemKey) or 0,
                    name = entry.name or tostring(entry.id or itemKey),
                    count = entry.count or 0,
                    picks = entry.picks or 0,
                    dropRate = (Addon.db.itemSamplePicks or 0) > 0
                        and (entry.picks or 0) / Addon.db.itemSamplePicks * 100 or nil,
                    dropRateApproximate = entry.dropRateApproximate,
                    last = entry.last or 0,
                    loot = { {
                        id = entry.id or tonumber(itemKey) or 0,
                        name = entry.name or tostring(entry.id or itemKey),
                        link = entry.link,
                        count = entry.count or 0,
                    } },
                }
            end
        end
    end
    return rows
end

local function SortRows(rows, sort)
    table.sort(rows, function(a, b)
        local av, bv = a[sort.key], b[sort.key]
        if type(av) == "string" then av = av:lower() end
        if type(bv) == "string" then bv = bv:lower() end
        if av == bv then
            local aTie = tostring(a.name or a.zone or "") .. tostring(a.subzone or "")
            local bTie = tostring(b.name or b.zone or "") .. tostring(b.subzone or "")
            return aTie < bTie
        end
        if av == nil then return false end
        if bv == nil then return true end
        if sort.ascending then return av < bv end
        return av > bv
    end)
end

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

function UI:Init()
    Addon:RegisterMessage(ns.Events.UI.Toggle, self, "Toggle")
    Addon:RegisterMessage(ns.Events.Loot.PickRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Loot.ContainerRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.History.AttemptRecorded, self, "QueueRefreshIfShown")
    Addon:RegisterMessage(ns.Events.Session.Reset, self, "RefreshIfShown")
    Addon:RegisterMessage(ns.Events.History.Reset, self, "RefreshIfShown")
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

function UI:Create()
    local f = CreateFrame("Frame", "ArtfulDodgerFrame", UIParent, "BackdropTemplate")
    f:SetSize(940, 600)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetResizable(true)
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                    tile = true, tileSize = 32, edgeSize = 24,
                    insets = { left = 5, right = 5, top = 5, bottom = 5 } })
    f:SetBackdropColor(0.42, 0.32, 0.22, 1)
    f:SetBackdropBorderColor(0.72, 0.60, 0.40, 1)

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -12)
    title:SetText(Addon.title)

    CreateFrame("Button", nil, f, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -2, -2)

    f.summary = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.summary:SetPoint("TOPLEFT", 14, -40)
    f.summary:SetJustifyH("LEFT")
    f.summary:SetWordWrap(true)
    f.summary:SetNonSpaceWrap(false)
    f.summary:SetSpacing(2)
    f.summary:SetTextColor(0.86, 0.81, 0.68)
    f.summaryMeasure = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.summaryMeasure:Hide()

    local panel = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.panel = panel
    panel:SetPoint("TOPLEFT", 11, -94)
    panel:SetPoint("BOTTOMRIGHT", -27, 38)
    panel:SetColorTexture(0.035, 0.03, 0.025, 0.83)

    -- Manila folder frame around the table; the selected tab covers the top edge.
    local topEdge = f:CreateTexture(nil, "BORDER")
    topEdge:SetPoint("TOPLEFT", panel, "TOPLEFT", -FOLDER_EDGE, FOLDER_EDGE)
    topEdge:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", FOLDER_EDGE, 0)
    topEdge:SetColorTexture(unpack(FOLDER_COLOR))
    local bottomEdge = f:CreateTexture(nil, "BORDER")
    bottomEdge:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", -FOLDER_EDGE, 0)
    bottomEdge:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", FOLDER_EDGE, -FOLDER_EDGE)
    bottomEdge:SetColorTexture(unpack(FOLDER_COLOR))    local leftEdge = f:CreateTexture(nil, "BORDER")
    leftEdge:SetPoint("TOPRIGHT", panel, "TOPLEFT")
    leftEdge:SetPoint("BOTTOMRIGHT", panel, "BOTTOMLEFT")
    leftEdge:SetWidth(FOLDER_EDGE)
    leftEdge:SetColorTexture(unpack(FOLDER_COLOR))
    local rightEdge = f:CreateTexture(nil, "BORDER")
    rightEdge:SetPoint("TOPLEFT", panel, "TOPRIGHT")
    rightEdge:SetPoint("BOTTOMLEFT", panel, "BOTTOMRIGHT")
    rightEdge:SetWidth(FOLDER_EDGE)
    rightEdge:SetColorTexture(unpack(FOLDER_COLOR))

    f.tabs = {}
    local tabSpecs = {
        { id = "history", text = "The Take", width = 88 },
        { id = "creatures", text = "Marks", width = 96 },
        { id = "locations", text = "Haunts", width = 96 },
        { id = "items", text = "Goods", width = 76 },
        { id = "containers", text = "Lockboxes", width = 102 },
        { id = "report", text = "Chronicle", width = 78 },
    }
    local tabX = 14
    for _, spec in ipairs(tabSpecs) do
        local tab = CreateFolderTab(f)
        tab:SetWidth(spec.width)
        tab:SetText(spec.text)
        tab:SetScript("OnClick", TabClick(spec.id))
        tab.tabX = tabX
        SetFolderTabSelected(tab, false)
        f.tabs[spec.id] = tab
        tabX = tabX + spec.width + 4
    end
    f:SetResizeBounds(tabX - 4 + 50, 420, 1400, 1200)

    f.headerScroll = CreateFrame("ScrollFrame", nil, f)
    f.headerScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98)
    f.headerScroll:SetPoint("TOPRIGHT", f, "TOPRIGHT", -53, -98)
    f.headerScroll:SetHeight(24)
    f.header = CreateFrame("Frame", nil, f.headerScroll)
    f.header:SetSize(TABLE_WIDTH, 24)
    f.headerScroll:SetScrollChild(f.header)
    f.headerButtons = {}
    for view, columns in pairs(COLUMNS) do
        local buttons, x = {}, 0
        for index, column in ipairs(columns) do
            local button = CreateLedgerButton(f.header)
            button:SetSize(column.width, 24)
            button:SetPoint("LEFT", f.header, "LEFT", x, 0)
            button:SetText(column.label)
            button:SetScript("OnClick", SortClick(view, column.key, column.ascending))
            if column.key == "loot" then button:EnableMouse(false) end
            SetLedgerButtonSelected(button, false)
            buttons[index] = button
            x = x + column.width
        end
        f.headerButtons[view] = buttons
    end

    f.scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -126)
    f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -53, 60)
    f.tableContent = CreateFrame("Frame", nil, f.scroll)
    f.tableContent:SetSize(TABLE_WIDTH, 1)
    f.scroll:SetScrollChild(f.tableContent)
    f.rowPool = {}
    f.lootMeasure = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.lootMeasure:Hide()

    f.horizontalScroll = CreateFrame("Slider", nil, f)
    f.horizontalScroll:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 32, 41)
    f.horizontalScroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -52, 41)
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
    f.tableSummary:SetTextColor(0.72, 0.67, 0.55)
    f:SetScript("OnSizeChanged", function(self, width)
        self.tableSummary:SetWidth(math.max(100, width - 180))
        UpdateSummary(self)
        if frame == self and self.initialized and activeView ~= "report" then
            if self.resizing then
                if width ~= self.resizeWidth then
                    self.resizeWidth = width
                    ResizeTableViewport(self, width)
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

    f.reportScroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    f.reportScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -98)
    f.reportScroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -53, 42)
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
        if not f.diagnosticText then UI:SetView("report") end
        f.editBox:SetFocus(); f.editBox:HighlightText()
        if not f.diagnosticText then print(Addon.prefix .. "selected - press Ctrl+C") end
    end)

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
    frame.summaryLines = {
        ns.Stats:GetPrettyPrintTotalLootedString(),
        ns.Stats:GetPrettyPrintSessionLootedString(),
    }
    UpdateSummary(frame)
    if activeView == "report" then
        frame.reportInfo:SetText(ns.Stats:GetReportMetadata())
        frame.editBox:SetText(table.concat(ns.Stats:BuildReport(), "\n"))
        frame.editBox:SetCursorPosition(0)
    else
        self:RefreshTable()
    end
end

function UI:SetView(view)
    frame = frame or self:Create()
    if activeView ~= view then frame.horizontalScroll:SetValue(0) end
    activeView = view
    frame.diagnosticText = false
    frame.copyButton:SetText("Copy Report")
    local isReport = view == "report"
    if isReport then
        local _, fontSize, fontFlags = ChatFontNormal:GetFont()
        frame.editBox:SetFont("Interface\\AddOns\\" .. addonName .. "\\fonts\\IBMPlexMono-Medium.ttf", fontSize, fontFlags)
        frame.headerScroll:Hide()
        frame.scroll:Hide()
        frame.horizontalScroll:Hide()
        frame.empty:Hide()
        frame.reportScroll:Show()
        frame.tableSummary:Hide()
        frame.reportInfo:Show()
    else
        frame.headerScroll:Show()
        frame.scroll:Show()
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
        SetFolderTabSelected(tab, id == view, frame.headerExtra or 0)
    end
    if isReport then self:Refresh() else self:RefreshTable() end
end

function UI:ShowText(text)
    frame = frame or self:Create()
    self:SetView("report")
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

function UI:ShowInspectText(text)
    if not inspectFrame then
        local f = CreateFrame("Frame", "ADLInspectFrame", UIParent, "BackdropTemplate")
        inspectFrame = f
        f:SetSize(680, 520)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                        edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        f:SetBackdropColor(0, 0, 0, 0.95)
        f:SetBackdropBorderColor(1, 1, 1, 0.5)

        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 14, -12)
        title:SetText("Artful Dodger Inspect")
        CreateFrame("Button", nil, f, "UIPanelCloseButton"):SetPoint("TOPRIGHT", -2, -2)

        f.scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        f.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -38)
        f.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -30, 44)
        f.editBox = CreateFrame("EditBox", nil, f.scroll)
        f.editBox:SetMultiLine(true)
        f.editBox:SetFontObject(ChatFontNormal)
        f.editBox:SetWidth(620)
        f.editBox:SetAutoFocus(false)
        f.editBox:SetMaxLetters(0)
        f.editBox:SetTextInsets(4, 4, 4, 4)
        f.editBox:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
        f.scroll:SetScrollChild(f.editBox)

        f.measure = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
        f.measure:SetWidth(620)
        f.measure:SetWordWrap(true)
        f.measure:SetJustifyH("LEFT")
        f.measure:Hide()

        local selectText = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        selectText:SetSize(110, 22)
        selectText:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 12)
        selectText:SetText("Select Text")
        selectText:SetScript("OnClick", function()
            f.editBox:SetFocus()
            f.editBox:HighlightText()
        end)

        local exit = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        exit:SetSize(110, 22)
        exit:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 12)
        exit:SetText("Exit Inspect")
        exit:SetScript("OnClick", function()
            f.inspecting = false
            Addon:StopInspect(true)
            f:Hide()
        end)
        f:SetScript("OnHide", function(self)
            if self.inspecting then
                self.inspecting = false
                Addon:StopInspect(true)
            end
        end)
    end

    inspectFrame.inspecting = true
    self:SetInspectText(text)
    inspectFrame.scroll:SetVerticalScroll(0)
    inspectFrame:Show()
end

function UI:SetInspectText(text)
    inspectFrame.editBox:SetText(text)
    inspectFrame.measure:SetText(text)
    inspectFrame.editBox:SetHeight(math.max(
        inspectFrame.measure:GetStringHeight() + 8, inspectFrame.scroll:GetHeight()))
    inspectFrame.scroll:UpdateScrollChildRect()
end

function UI:AppendInspectText(text)
    if not inspectFrame or not inspectFrame.inspecting then return end
    local combinedText = inspectFrame.editBox:GetText() .. "\n\n" .. text
    self:SetInspectText(combinedText)
    inspectFrame.scroll:SetVerticalScroll(math.max(0,
        inspectFrame.editBox:GetHeight() - inspectFrame.scroll:GetHeight()))
end

function UI:RefreshTable()
    if not frame or activeView == "report" then return end

    local columns = COLUMNS[activeView]
    local sort = sortState[activeView]
    for index, button in ipairs(frame.headerButtons[activeView]) do
        local column = columns[index]
        local marker = sort.key == column.key and (sort.ascending and " ^" or " v") or ""
        button:SetText(column.label .. marker)
        SetLedgerButtonSelected(button, sort.key == column.key)
    end

    local rows = GetRows(activeView)
    SortRows(rows, sort)
    local widths, totalWidth, lootColumn = {}, 0, nil
    for index, column in ipairs(columns) do
        widths[index] = column.width
        if column.key == "loot" and activeView ~= "items" then lootColumn = index end
    end
    if lootColumn then
        for _, data in ipairs(rows) do
            local items = data.loot or {}
            local limit = expandedLoot[data.lootKey] and #items or math.min(LOOT_PER_LINE, #items)
            local lineWidth = 0
            for index = 1, limit do
                lineWidth = lineWidth + LootButtonWidth(frame.lootMeasure, items[index])
                if index % LOOT_PER_LINE == 0 or index == limit then
                    widths[lootColumn] = math.max(widths[lootColumn],
                        14 + lineWidth + (#items > LOOT_PER_LINE and 24 or 0))
                    lineWidth = 0
                end
            end
        end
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
    local x = 0
    for index, button in ipairs(frame.headerButtons[activeView]) do
        button:ClearAllPoints()
        button:SetPoint("LEFT", frame.header, "LEFT", x, 0)
        if index == #columns then
            button:SetPoint("RIGHT", frame.header, "RIGHT", 0, 0)
        else
            button:SetWidth(widths[index])
        end
        x = x + widths[index]
    end
    ResizeTableViewport(frame, frame:GetWidth())
    if activeView == "history" then
        frame.tableSummary:SetText("Recent jobs, including attempts with no take")
    elseif activeView == "creatures" then
        frame.tableSummary:SetText("Marks whose pockets were lifted, with their haul and possible take")
    elseif activeView == "locations" then
        frame.tableSummary:SetText("Locations of successful lifts, with gains and possible take")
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

    local rowOffset = 0
    for rowIndex, data in ipairs(rows) do
        local row = frame.rowPool[rowIndex]
        if not row then
            row = CreateFrame("Button", nil, frame.tableContent)
            row:SetHeight(ROW_HEIGHT)
            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetAllPoints(row)
            row.hover = row:CreateTexture(nil, "HIGHLIGHT")
            row.hover:SetAllPoints(row)
            row.hover:SetColorTexture(0.58, 0.49, 0.28, 0.18)
            row.cells = {}
            for cellIndex = 1, MAX_COLUMNS do
                local cell = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                cell:SetJustifyH("LEFT")
                cell:SetWordWrap(false)
                row.cells[cellIndex] = cell
            end
            row.lootButtons = {}
            row.expand = CreateLedgerButton(row)
            row.expand:SetSize(20, 20)
            row.expand:SetScript("OnClick", function(self)
                expandedLoot[self.lootKey] = not expandedLoot[self.lootKey] or nil
                GameTooltip:Hide()
                UI:RefreshTable()
            end)
            row.expand:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(expandedLoot[self.lootKey] and "Show fewer items" or "Show all items")
                GameTooltip:Show()
            end)
            row.expand:SetScript("OnLeave", function() GameTooltip:Hide() end)
            frame.rowPool[rowIndex] = row
        end

        local expanded = data.lootKey and expandedLoot[data.lootKey]
        local lines = expanded and math.max(1, math.ceil(#data.loot / LOOT_PER_LINE)) or 1
        local rowHeight = lines * ROW_HEIGHT
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", frame.tableContent, "TOPLEFT", 0, -rowOffset)
        row:SetPoint("TOPRIGHT", frame.tableContent, "TOPRIGHT", 0, -rowOffset)
        row:SetHeight(rowHeight)
        rowOffset = rowOffset + rowHeight
        row.bg:SetColorTexture(0.25, 0.20, 0.13, rowIndex % 2 == 0 and 0.24 or 0.08)
        row:Show()
        row.expand:Hide()
        for _, button in ipairs(row.lootButtons or {}) do button:Hide() end

        local x = 0
        for columnIndex, column in ipairs(columns) do
            local cell = row.cells[columnIndex]
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "TOPLEFT", x + 7, -ROW_HEIGHT / 2)
            if columnIndex == #columns then
                cell:SetPoint("RIGHT", row, "TOPRIGHT", -5, -ROW_HEIGHT / 2)
            else
                cell:SetWidth(widths[columnIndex] - 12)
            end
            local value = data[column.key]
            if column.key == "loot" then
                cell:SetText("")
                RenderLoot(row, value, x + 7, activeView == "items", expanded, frame.lootMeasure)
                if data.lootKey and #value > LOOT_PER_LINE then
                    row.expand.lootKey = data.lootKey
                    row.expand:ClearAllPoints()
                    row.expand:SetPoint("RIGHT", row, "TOPRIGHT", -4, -ROW_HEIGHT / 2)
                    row.expand:SetText(expanded and "-" or "+")
                    SetLedgerButtonSelected(row.expand, expanded)
                    row.expand:Show()
                end
            else
                cell:SetText(column.format and column.format(value, data) or tostring(value or ""))
            end
            cell:Show()
            x = x + widths[columnIndex]
        end
        for columnIndex = #columns + 1, MAX_COLUMNS do
            row.cells[columnIndex]:Hide()
        end
    end
    for rowIndex = #rows + 1, #frame.rowPool do
        frame.rowPool[rowIndex]:Hide()
    end
    frame.tableContent:SetHeight(math.max(1, rowOffset))
    frame.scroll:UpdateScrollChildRect()
end

function UI:Show()
    frame = frame or self:Create()
    self:Refresh()
    frame:Show()
end

function UI:RefreshIfShown()
    refreshGeneration = refreshGeneration + 1
    refreshPending = false
    if frame and frame:IsShown() then self:Refresh() end
end

function UI:QueueRefreshIfShown()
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
