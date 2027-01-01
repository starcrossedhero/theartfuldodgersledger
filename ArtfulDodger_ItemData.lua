local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local ItemData = {}
ns.ItemData = ItemData

local pendingItems = {}

local function EstimatedTake(row, count, includeJunkboxes)
    local copper = tonumber(row.copper)
    local value = (copper or 0) / count
    local samples = tonumber(row.itemSamplePicks) or 0
    local itemValue, partial = 0, samples ~= count or copper == nil
    for key, quantity in pairs(row.items or {}) do
        local amount, itemID = tonumber(quantity), tonumber(key)
        if amount and amount > 0 then
            local unitValue, unitPartial
            if includeJunkboxes and itemID and ns.JunkboxItemIDs[itemID] then
                local containers = Addon.db.containers or {}
                local box = containers[itemID] or containers[tostring(itemID)]
                local openings = box and tonumber(box.openings) or 0
                if openings > 0 then
                    unitValue, unitPartial = EstimatedTake(box, openings, false)
                end
            elseif itemID then
                unitValue = Addon:ResolvePrice(itemID)
            end
            if samples > 0 and unitValue ~= nil then
                itemValue = itemValue + amount * unitValue
                if unitPartial then partial = true end
            else
                partial = true
            end
        end
    end
    if samples > 0 then value = value + itemValue / samples end
    return value, partial
end

function ItemData.FormatEstimatedTake(row, count)
    count = tonumber(count) or 0
    if count <= 0 then return nil end

    local value, partial = EstimatedTake(row, count, true)
    return ("Typical purse: %s%s"):format(ns.Coins(value), partial and " (partial)" or "")
end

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
                    Addon:SendMessage(ns.Events.Item.QualityLoaded)
                else
                    Addon:Debug("item quality unavailable for " .. itemID)
                end
            end)
        end
    end
end

local function ItemNameLess(a, b)
    if a.name ~= b.name then return a.name < b.name end
    if type(a.id) == type(b.id) then return a.id < b.id end
    return tostring(a.id) < tostring(b.id)
end

local function ItemRarityLess(a, b)
    local aq, bq = a.quality or -1, b.quality or -1
    if aq ~= bq then return aq > bq end
    local ar, br = a.dropRate or -1, b.dropRate or -1
    if ar ~= br then return ar > br end
    return ItemNameLess(a, b)
end

local function ItemRateLess(a, b)
    local ar, br = a.dropRate or -1, b.dropRate or -1
    if ar ~= br then return ar > br end
    return ItemNameLess(a, b)
end

local function InsertTop(items, item, limit, less)
    for i = 1, limit do
        if not items[i] or less(item, items[i]) then
            table.insert(items, i, item)
            if #items > limit then items[limit + 1] = nil end
            return
        end
    end
end

function ItemData.GetSummary(counts, names, links, qualities, icons, pickCounts, samplePicks, approximate, limit)
    local items, candidate = {}, {}
    for id, count in pairs(counts or {}) do
        local itemID, quantity = tonumber(id) or id, tonumber(count)
        if type(itemID) == "number" and quantity and quantity > 0 then
            local link = links and (links[itemID] or links[tostring(itemID)])
            local name = names and (names[itemID] or names[tostring(itemID)])
            if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
            local hits = tonumber(pickCounts and (pickCounts[itemID] or pickCounts[tostring(itemID)])) or 0
            candidate.name = name or tostring(id)
            candidate.id = itemID
            candidate.quality = (qualities and (qualities[itemID] or qualities[tostring(itemID)]))
                or ItemQuality(itemID)
            candidate.dropRate = samplePicks and samplePicks > 0 and (hits / samplePicks * 100) or nil
            if not limit or #items < limit or ItemRarityLess(candidate, items[limit]) then
                local item = {
                    name = candidate.name,
                    id = itemID,
                    link = link,
                    quality = candidate.quality,
                    icon = icons and (icons[itemID] or icons[tostring(itemID)]),
                    count = quantity,
                    hits = hits,
                    samplePicks = samplePicks or 0,
                    averageQuantity = hits > 0 and quantity / hits or nil,
                    dropRate = candidate.dropRate,
                    dropRateApproximate = approximate,
                }
                if limit then
                    InsertTop(items, item, limit, ItemRarityLess)
                else
                    items[#items + 1] = item
                end
            end
        end
    end
    if not limit then table.sort(items, ItemRarityLess) end
    return items
end

function ItemData.GetTooltipItems(row, includeUnknown)
    local samplePicks = tonumber(row.itemSamplePicks) or 0
    if (samplePicks <= 0 and not includeUnknown) or type(row.items) ~= "table" then return {} end

    local limit, commonLimit = 5, 2
    local rarest, commonest, candidate = {}, {}, {}
    for itemKey, quantity in pairs(row.items) do
        local itemID = tonumber(itemKey) or itemKey
        local stringID = tostring(itemID)
        local hits = tonumber(row.itemPicks and (row.itemPicks[itemID] or row.itemPicks[stringID])) or 0
        local numericQuantity = tonumber(quantity) or 0
        if numericQuantity > 0 and (hits > 0 or includeUnknown) then
            local link = row.itemLinks and (row.itemLinks[itemID] or row.itemLinks[stringID])
            local name = row.itemNames and (row.itemNames[itemID] or row.itemNames[stringID])
            if not name and type(link) == "string" then name = link:match("%[(.-)%]") end
            local quality = row.itemQualities and (row.itemQualities[itemID] or row.itemQualities[stringID])
            candidate.id = itemID
            candidate.name = name or tostring(itemID)
            candidate.quality = quality or (type(itemID) == "number" and ItemQuality(itemID)) or nil
            candidate.dropRate = samplePicks > 0 and hits > 0 and hits / samplePicks * 100 or nil
            local isRare = #rarest < limit or ItemRarityLess(candidate, rarest[limit])
            local isCommon = candidate.dropRate
                and (#commonest < commonLimit or ItemRateLess(candidate, commonest[commonLimit]))
            if isRare or isCommon then
                local item = {
                    id = candidate.id,
                    name = candidate.name,
                    quality = candidate.quality,
                    averageQuantity = hits > 0 and numericQuantity / hits or nil,
                    dropRate = candidate.dropRate,
                    dropRateApproximate = row.itemRatesApproximate,
                }
                if isRare then InsertTop(rarest, item, limit, ItemRarityLess) end
                if isCommon then InsertTop(commonest, item, commonLimit, ItemRateLess) end
            end
        end
    end

    local selected, included = {}, {}
    for _, item in ipairs(commonest) do
        selected[#selected + 1], included[item] = item, true
    end
    for _, item in ipairs(rarest) do
        if #selected == limit then break end
        if not included[item] then selected[#selected + 1] = item end
    end
    table.sort(selected, ItemRarityLess)
    return selected
end
