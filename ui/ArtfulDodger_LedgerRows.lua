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

function LedgerRows.GetLocationSummary(location)
    location = location or {}
    local summary = {
        picks = tonumber(location.picks) or 0,
        copper = tonumber(location.copper) or 0,
        items = {},
    }
    local samplePicks = tonumber(location.itemSamplePicks) or 0
    for itemKey, count in pairs(location.items or {}) do
        local itemID, quantity = tonumber(itemKey), tonumber(count)
        if itemID and quantity and quantity > 0 then
            local name = location.itemNames
                and (location.itemNames[itemKey] or location.itemNames[itemID])
            local link = location.itemLinks
                and (location.itemLinks[itemKey] or location.itemLinks[itemID])
            if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
            local hits = tonumber(location.itemPicks
                and (location.itemPicks[itemKey] or location.itemPicks[itemID])) or 0
            summary.items[#summary.items + 1] = {
                name = name or tostring(itemID),
                quantity = quantity,
                rate = samplePicks > 0 and hits / samplePicks * 100 or nil,
            }
        end
    end
    table.sort(summary.items, function(a, b)
        if a.quantity == b.quantity then return a.name < b.name end
        return a.quantity > b.quantity
    end)
    return summary
end

local function LocationName(mapID, zone, subzone)
    local place = zone ~= "" and zone or (mapID ~= "0" and "Map " .. mapID or "")
    if subzone ~= "" and subzone ~= zone then
        place = place ~= "" and (subzone .. ", " .. place) or subzone
    end
    return place
end

local function ItemLocations(locations)
    local byItem, lookup = {}, {}
    local function GetLocation(itemID, mapID, zone, subzone)
        mapID, zone, subzone = tostring(tonumber(mapID) or 0), zone or "", subzone or ""
        if mapID == "0" and zone == "" and subzone == "" then return nil end
        local maps = lookup[itemID] or {}
        lookup[itemID] = maps
        local zones = maps[mapID] or {}
        maps[mapID] = zones
        local subzones = zones[zone] or {}
        zones[zone] = subzones
        if not subzones[subzone] then
            local location = {
                name = LocationName(mapID, zone, subzone),
                itemID = itemID, mapID = tonumber(mapID), zone = zone, subzone = subzone,
            }
            subzones[subzone] = location
            byItem[itemID] = byItem[itemID] or {}
            byItem[itemID][#byItem[itemID] + 1] = location
        end
        return subzones[subzone]
    end

    for mapID, zones in pairs(locations or {}) do
        if type(zones) == "table" then
            for zone, subzones in pairs(zones) do
                if type(subzones) == "table" then
                    for subzone, entry in pairs(subzones) do
                        if type(entry) == "table" then
                            for key, count in pairs(entry.items or {}) do
                                local itemID = tonumber(key)
                                if itemID and (tonumber(count) or 0) > 0 then
                                    local location = GetLocation(itemID, mapID, zone, subzone)
                                    if location then location.haunt = entry end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return byItem
end

local function ContainerLocations(locations)
    local result = {}
    for mapID, zones in pairs(locations or {}) do
        for zone, subzones in pairs(zones) do
            for subzone, location in pairs(subzones) do
                result[#result + 1] = {
                    name = LocationName(tostring(mapID), zone, subzone),
                    mapID = tonumber(mapID), subzone = subzone,
                    haunt = location, worldLock = true,
                }
            end
        end
    end
    return result
end

function LedgerRows.GetItemLocations(row)
    if not row.locationsSorted then
        table.sort(row.locations, function(a, b) return a.name < b.name end)
        row.locationsSorted = true
    end
    return row.locations
end

local function MarkBefore(a, b)
    if a.rate ~= b.rate then return a.rate > b.rate end
    if a.name ~= b.name then return a.name < b.name end
    if a.id ~= b.id then return tostring(a.id or "") < tostring(b.id or "") end
    return a.diff < b.diff
end

local function HasItemLocation(locations, location)
    local itemID = location.itemID
    local itemLocations = locations and (locations[itemID] or locations[tostring(itemID)])
    local zones = itemLocations
        and (itemLocations[location.mapID] or itemLocations[tostring(location.mapID)])
    local subzones = zones and zones[location.zone]
    return subzones and subzones[location.subzone]
end

function LedgerRows.GetLocationMarks(location)
    local generation = ns.LocationMarksGeneration or 0
    if location.marks and location.marksGeneration == generation then return location.marks end
    local marks, itemID = {}, location.itemID
    for _, entry in pairs(Addon.db.npcs or {}) do
        if type(entry) == "table" then
            local quantity = tonumber(entry.items
                and (entry.items[itemID] or entry.items[tostring(itemID)])) or 0
            local samples = tonumber(entry.itemSamplePicks) or 0
            if (HasItemLocation(entry.itemLocations, location) or HasItemLocation(entry.manualItemLocations, location))
                and quantity > 0 and samples > 0 then
                local hits = tonumber(entry.itemPicks
                    and (entry.itemPicks[itemID] or entry.itemPicks[tostring(itemID)])) or 0
                local mark = {
                    id = entry.npc,
                    name = ns.ResolveNPCName(entry.npc, entry.name),
                    diff = entry.diff or 0,
                    hits = hits,
                    samples = samples,
                    rate = hits / samples * 100,
                    approximate = entry.itemRatesApproximate,
                }
                local key = mark.id and tostring(mark.id) or mark.name
                local existing
                for index, previous in ipairs(marks) do
                    if (previous.id and tostring(previous.id) or previous.name) == key then
                        existing = index
                        break
                    end
                end
                if not existing then
                    marks[#marks + 1] = mark
                elseif MarkBefore(mark, marks[existing]) then
                    marks[existing] = mark
                end
                table.sort(marks, MarkBefore)
                if #marks > 3 then marks[4] = nil end
            end
        end
    end
    location.marks = marks
    location.marksGeneration = generation
    return marks
end

local function ItemRates(npcs)
    local marks, rates = {}, {}
    for _, entry in pairs(npcs or {}) do
        if type(entry) == "table" and entry.npc then
            local npcID = tostring(entry.npc)
            local mark = marks[npcID] or { samples = 0, items = {} }
            marks[npcID] = mark
            local samples = tonumber(entry.itemSamplePicks) or 0
            mark.samples = mark.samples + samples
            if samples > 0 and entry.itemRatesApproximate then mark.approximate = true end
            for key, count in pairs(entry.items or {}) do
                local itemID = tonumber(key)
                if itemID and (tonumber(count) or 0) > 0 then
                    local hits = tonumber(entry.itemPicks
                        and (entry.itemPicks[itemID] or entry.itemPicks[key])) or 0
                    mark.items[itemID] = (mark.items[itemID] or 0) + hits
                end
            end
        end
    end
    for _, mark in pairs(marks) do
        for itemID, hits in pairs(mark.items) do
            local rate = rates[itemID] or { hits = 0, samples = 0 }
            rates[itemID] = rate
            rate.hits = rate.hits + hits
            rate.samples = rate.samples + mark.samples
            if mark.approximate then rate.approximate = true end
        end
    end
    return rates
end

function LedgerRows.GetRows(view)
    local db, rows = Addon.db, {}
    if view == "history" then
        for index = 1, #db.recent do
            local entry = Addon:GetRecent(index)
            local mark = entry.npc and entry.diff ~= nil and db.npcs[Addon.NpcKey(entry.npc, entry.diff)]
            local isLockbox = entry.containerID or entry.worldObjectID or entry.outcome == "Lockbox opened"
            rows[#rows + 1] = {
                historyIndex = index,
                historyEntry = entry,
                attributionEntry = type(entry.sources) == "table" and #entry.sources > 0 and entry or nil,
                time = entry.t or 0,
                name = entry.name or (entry.npc and tostring(entry.npc)) or "?",
                classification = entry.classification or ns.MarkClassification(mark),
                diff = entry.diff,
                isMark = not isLockbox,
                zone = entry.zone or "",
                subzone = entry.subzone or "",
                outcome = isLockbox and "Cracked" or entry.outcome or "Picked",
                items = entry.items or 0,
                copper = entry.copper or 0,
            }
        end
    elseif view == "creatures" then
        for _, entry in pairs(db.npcs or {}) do
            local name = ns.ResolveNPCName(entry.npc, entry.name)
            if entry.npc and name ~= "Anonymous Citizen"
                and (not entry.pocketless or (entry.manualPicks or 0) > 0) then
                local quantity, lootCount = ItemQuantity(entry.items)
                rows[#rows + 1] = {
                    lootKey = entry,
                    name = name,
                    classification = ns.MarkClassification(entry),
                    diff = entry.diff or 0,
                    isMark = true,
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
        for _, entry in ipairs(Addon:GetContainerGroups()) do
            local openings = tonumber(entry.openings) or 0
            local quantity, lootCount = ItemQuantity(entry.items)
            rows[#rows + 1] = {
                lootKey = entry,
                expansionKey = entry.groupKey,
                id = entry.id or 0,
                name = entry.name or tostring(entry.id or 0),
                openings = openings,
                copper = entry.copper or 0,
                avgCopper = openings > 0 and (entry.copper or 0) / openings or 0,
                quantity = quantity,
                lootCount = lootCount,
                itemSamplePicks = entry.itemSamplePicks or 0,
                locations = entry.world and ContainerLocations(entry.locations) or nil,
            }
        end
    end
    if view == "items" then
        local locationsByItem = ItemLocations(db.locations)
        local ratesByItem = ItemRates(db.npcs)
        for itemKey, entry in pairs(db.items or {}) do
            if type(entry) == "table" then
                local locations = locationsByItem[tonumber(entry.id or itemKey)] or {}
                local rate = ratesByItem[tonumber(entry.id or itemKey)]
                rows[#rows + 1] = {
                    id = entry.id or tonumber(itemKey) or 0,
                    name = entry.name or tostring(entry.id or itemKey),
                    link = entry.link,
                    count = entry.count or 0,
                    picks = entry.picks or 0,
                    dropRate = rate and rate.samples > 0 and rate.hits / rate.samples * 100 or nil,
                    dropRateApproximate = rate and rate.approximate,
                    last = entry.last or 0,
                    locations = locations,
                    locationKey = entry,
                    lootCount = #locations,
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

function LedgerRows.SearchableText(value)
    return tostring(value or ""):gsub("|T.-|t", "")
        :gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

local function BuildSearchText(row, columns)
    if not row.searchText then
        local text, children, hasLocationColumn = {}, {}, false
        for _, column in ipairs(columns) do
            if column.key == "goodsLocations" then hasLocationColumn = true end
            if column.key ~= "loot" and column.key ~= "goodsLocations" then
                local value = row[column.key]
                local formatted = column.format and column.format(value, row) or value
                text[#text + 1] = LedgerRows.SearchableText(formatted)
            end
        end
        if row.lootKey then
            local entry = row.lootKey
            for id, count in pairs(entry.items or {}) do
                if type(tonumber(id) or id) == "number" and (tonumber(count) or 0) > 0 then
                    local itemID = tonumber(id) or id
                    local name = entry.itemNames and (entry.itemNames[itemID] or entry.itemNames[tostring(itemID)])
                    local link = entry.itemLinks and (entry.itemLinks[itemID] or entry.itemLinks[tostring(itemID)])
                    name = name or (type(link) == "string" and link:match("%[(.-)%]")) or tostring(id)
                    children[#children + 1] = name
                end
            end
        end
        if row.locations then
            if #row.locations == 0 then text[#text + 1] = "Not recorded" end
            for _, location in ipairs(row.locations) do
                children[#children + 1] = location.name
            end
        elseif hasLocationColumn then
            text[#text + 1] = "Not tracked"
        end
        row.searchText = table.concat(text, "\n"):lower()
        row.searchChildText = table.concat(children, "\n"):lower()
    end
end

function LedgerRows.GetDifficultyName(difficulty)
    if type(_G.GetDifficultyInfo) ~= "function" then return nil end
    local ok, name = pcall(_G.GetDifficultyInfo, difficulty)
    if not ok then
        Addon:Debug("difficulty name unavailable for ID", difficulty)
        return nil
    end
    return name
end

local CLASS_FILTER_OPTIONS = {
    { value = "normal", name = "normal" },
    { value = "minus", name = "minus" },
    { value = "trivial", name = "trivial" },
    { value = "elite", name = "elite" },
    { value = "rare", name = "rare" },
    { value = "rareelite", name = "rare elite" },
    { value = "rareelite", name = "elite rare" },
    { value = "worldboss", name = "world boss" },
    { value = "unknown", name = "unknown" },
}

local function FilterKey(text)
    return text:lower():gsub("[%s%p]+", "")
end

local function WordKey(text)
    local words = {}
    for word in text:lower():gmatch("[^%s%p]+") do words[#words + 1] = word end
    table.sort(words)
    return table.concat(words, " ")
end

local function MatchFilterOptions(options, text, field)
    local key = FilterKey(text)
    if key == "" then return nil end
    local words = WordKey(text)
    local exact, partial = {}, {}
    for _, option in ipairs(options) do
        local optionKey = FilterKey(option.name)
        if key == optionKey or words == WordKey(option.name) then
            exact[option.value] = true
        elseif field == "class" and optionKey:sub(1, #key) == key then
            partial[option.value] = true
        elseif field == "diff" and not tonumber(key) and optionKey:find(key, 1, true) then
            partial[option.value] = true
        end
    end
    if field == "diff" and key ~= "world" and key ~= "openworld" and key ~= "unknown" then
        for value in pairs(partial) do exact[value] = true end
    end
    if next(exact) then return exact end
    if next(partial) then return partial end
end

local function DifficultyOptions(rows)
    local options = {
        { value = 0, name = "world" },
        { value = 0, name = "open world" },
        { value = "unknown", name = "unknown" },
    }
    local seen = {}
    for _, row in ipairs(rows) do
        local diff = row.diff
        if row.isMark and type(diff) == "number" and diff ~= 0 and not seen[diff] then
            seen[diff] = true
            options[#options + 1] = { value = diff, name = tostring(diff) }
            local name = LedgerRows.GetDifficultyName(diff)
            if ns.Readable(name) and name ~= "" then
                options[#options + 1] = { value = diff, name = name }
            end
        end
    end
    return options
end

function LedgerRows.ParseSearch(rows, view, query)
    local result = { text = query, filters = {} }
    if view ~= "history" and view ~= "creatures" then return result end
    local tokens = {}
    for token in query:gmatch("%S+") do tokens[#tokens + 1] = token end
    local text, index, difficultyOptions = {}, 1, nil
    while index <= #tokens do
        local field, value = tokens[index]:match("^(%a+):(.*)$")
        if field == "class" or field == "diff" then
            local options = CLASS_FILTER_OPTIONS
            if field == "diff" then
                difficultyOptions = difficultyOptions or DifficultyOptions(rows)
                options = difficultyOptions
            end
            local matched, last, candidate = nil, index, value
            for nextIndex = index, #tokens do
                if nextIndex > index then
                    if tokens[nextIndex]:match("^class:") or tokens[nextIndex]:match("^diff:") then break end
                    candidate = candidate .. " " .. tokens[nextIndex]
                end
                local values = MatchFilterOptions(options, candidate, field)
                if values then matched, last = values, nextIndex end
            end
            result.filters[#result.filters + 1] = { field = field, values = matched }
            if not matched and not result.error then
                result.error = value == "" and ("Enter a " .. field .. " filter value")
                    or ("No matching " .. field .. " filter: " .. value)
            end
            index = last + 1
        else
            text[#text + 1] = tokens[index]
            index = index + 1
        end
    end
    if #result.filters > 0 then result.text = table.concat(text, " ") end
    return result
end

function LedgerRows.FilterRows(rows, columns, search)
    local query = search.text
    if query == "" and #search.filters == 0 then return rows end
    local filtered = {}
    for _, row in ipairs(rows) do
        local matchesFilters = not search.error
        for _, filter in ipairs(search.filters) do
            local value
            if filter.field == "class" then
                value = row.classification
                value = ns.Readable(value) and value ~= "" and value or "unknown"
            else
                value = type(row.diff) == "number" and row.diff or "unknown"
            end
            if not row.isMark or not filter.values or not filter.values[value] then
                matchesFilters = false
                break
            end
        end
        row.searchChildMatch = nil
        if matchesFilters then
            local matches = query == ""
            if not matches then
                BuildSearchText(row, columns)
                matches = row.searchText:find(query, 1, true)
                row.searchChildMatch = row.searchChildText:find(query, 1, true)
            end
            if matches or row.searchChildMatch then filtered[#filtered + 1] = row end
        end
    end
    return filtered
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
