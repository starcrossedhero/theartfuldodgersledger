local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local LedgerRows = {}
ns.LedgerRows = LedgerRows

local pendingItems = {}

local function ItemQuality(itemID)
    local getItemInfo = ns.ClientCompatibility.getItemInfo
    if type(getItemInfo) ~= "function" then return nil end
    local _, _, quality = getItemInfo(itemID)
    if type(quality) == "number" then return quality end

    if not pendingItems[itemID] and Item and Item.CreateFromItemID then
        local item = Item:CreateFromItemID(itemID)
        if item then
            pendingItems[itemID] = true
            item:ContinueOnItemLoad(function()
                local _, _, loadedQuality = getItemInfo(itemID)
                if type(loadedQuality) == "number" then
                    pendingItems[itemID] = nil
                    if ns.UI then ns.UI:QueueRefreshIfShown() end
                else
                    Addon:Debug("item quality unavailable for " .. itemID)
                end
            end)
        end
    end
end

local function ItemQuantity(counts)
    local total, distinct = 0, 0
    for id, count in pairs(counts or {}) do
        local quantity = tonumber(count) or 0
        total = total + quantity
        if type(tonumber(id) or id) == "number" and quantity > 0 then
            distinct = distinct + 1
        end
    end
    return total, distinct
end

local function ItemSummary(counts, names, links, qualities, icons, pickCounts, samplePicks, approximate)
    local items = {}
    for id, count in pairs(counts or {}) do
        local itemID, quantity = tonumber(id) or id, tonumber(count)
        if type(itemID) == "number" and quantity and quantity > 0 then
            local link = links and (links[itemID] or links[tostring(itemID)])
            local name = names and (names[itemID] or names[tostring(itemID)])
            if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
            local hits = tonumber(pickCounts and (pickCounts[itemID] or pickCounts[tostring(itemID)])) or 0
            items[#items + 1] = {
                name = name or tostring(id),
                id = itemID,
                link = link,
                quality = (qualities and (qualities[itemID] or qualities[tostring(itemID)]))
                    or ItemQuality(itemID),
                icon = icons and (icons[itemID] or icons[tostring(itemID)]),
                count = quantity,
                hits = hits,
                samplePicks = samplePicks or 0,
                averageQuantity = hits > 0 and quantity / hits or nil,
                dropRate = samplePicks and samplePicks > 0
                    and (hits / samplePicks * 100) or nil,
                dropRateApproximate = approximate,
            }
        end
    end
    table.sort(items, function(a, b)
        local aq, bq = a.quality or -1, b.quality or -1
        if aq ~= bq then return aq > bq end
        local ar, br = a.dropRate or -1, b.dropRate or -1
        if ar ~= br then return ar > br end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return items
end

function LedgerRows.GetRows(view)
    local db, rows = Addon.db, {}
    if view == "history" then
        for index = 1, #db.recent do
            local entry = Addon:GetRecent(index)
            rows[#rows + 1] = {
                historyIndex = index,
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
                local quantity, lootCount = ItemQuantity(entry.items)
                rows[#rows + 1] = {
                    lootKey = entry,
                    name = ns.ResolveNPCName(entry.npc, entry.name),
                    diff = entry.diff or 0,
                    picks = entry.picks or 0,
                    copper = entry.copper or 0,
                    avgCopper = (entry.picks or 0) > 0 and (entry.copper or 0) / entry.picks or 0,
                    quantity = quantity,
                    lootCount = lootCount,
                    itemSamplePicks = entry.itemSamplePicks or 0,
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
                                local quantity, lootCount = ItemQuantity(entry.items)
                                rows[#rows + 1] = {
                                    lootKey = entry,
                                    mapID = entry.mapID or tonumber(mapKey) or 0,
                                    positionX = entry.positionX,
                                    positionY = entry.positionY,
                                    zone = entry.zone or zoneKey,
                                    subzone = entry.subzone or subzoneKey,
                                    picks = entry.picks or 0,
                                    copper = entry.copper or 0,
                                    avgCopper = (entry.picks or 0) > 0
                                        and (entry.copper or 0) / entry.picks or 0,
                                    quantity = quantity,
                                    lootCount = lootCount,
                                    itemSamplePicks = entry.itemSamplePicks or 0,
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
                local quantity, lootCount = ItemQuantity(entry.items)
                rows[#rows + 1] = {
                    lootKey = entry,
                    id = entry.id or tonumber(itemKey) or 0,
                    name = entry.name or tostring(entry.id or itemKey),
                    openings = openings,
                    copper = entry.copper or 0,
                    avgCopper = openings > 0 and (entry.copper or 0) / openings or 0,
                    quantity = quantity,
                    lootCount = lootCount,
                    itemSamplePicks = entry.itemSamplePicks or 0,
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
                    link = entry.link,
                    count = entry.count or 0,
                    picks = entry.picks or 0,
                    dropRate = (Addon.db.itemSamplePicks or 0) > 0
                        and (entry.picks or 0) / Addon.db.itemSamplePicks * 100 or nil,
                    dropRateApproximate = entry.dropRateApproximate,
                    last = entry.last or 0,
                }
            end
        end
    end
    return rows
end

function LedgerRows.GetLoot(row)
    if not row.loot then
        local entry = row.lootKey
        if entry then
            row.loot = ItemSummary(entry.items, entry.itemNames, entry.itemLinks, entry.itemQualities,
                entry.itemIcons, entry.itemPicks, entry.itemSamplePicks or 0, entry.itemRatesApproximate)
        else
            row.loot = { { id = row.id, name = row.name, link = row.link, count = row.count } }
        end
    end
    return row.loot
end

function LedgerRows.SortRows(rows, sort)
    table.sort(rows, function(a, b)
        local av, bv = a[sort.key], b[sort.key]
        if type(av) == "string" then av = av:lower() end
        if type(bv) == "string" then bv = bv:lower() end
        if av == bv then
            if sort.key == "time" and a.historyIndex and b.historyIndex then
                if sort.ascending then return a.historyIndex < b.historyIndex end
                return a.historyIndex > b.historyIndex
            end
            local aTie = tostring(a.name or a.zone or "") .. tostring(a.subzone or "")
            local bTie = tostring(b.name or b.zone or "") .. tostring(b.subzone or "")
            if aTie == bTie and a.historyIndex and b.historyIndex then
                return a.historyIndex > b.historyIndex
            end
            return aTie < bTie
        end
        if av == nil then return false end
        if bv == nil then return true end
        if sort.ascending then return av < bv end
        return av > bv
    end)
end
