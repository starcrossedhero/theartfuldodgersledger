local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

local Readable = ns.Readable
local PickpocketStates = ns.PickpocketStates
local Tooltips = {}
ns.Tooltips = Tooltips

local TIP_ROBBED  = "Robbed"
local TIP_YES     = "Known Mark"
local TIP_LIKELY  = "Likely Mark"
local TIP_NO      = "No Pockets"
local TIP_REFRESH = "Robbed (Next paycheck: %s)"
local TIP_PICKS   = "Lifts"
local TIP_PURSE   = "Average"
local TIP_ITEMS   = "Take"

local function FormatRemaining(seconds)
    seconds = math.max(0, math.ceil(seconds))
    return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

function Tooltips.AddItemLine(tooltip, item, indent)
    local quantity = item.averageQuantity and math.floor(item.averageQuantity + 0.5)
    local name = item.name .. (quantity and quantity > 1 and (" x%d"):format(quantity) or "")
    local rate = item.dropRate and ("%.1f%%%s"):format(item.dropRate,
        item.dropRateApproximate and " (estimated)" or "") or "--"
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.quality or -1]
    local r, g, b = 0.9, 0.9, 0.9
    if color then r, g, b = color.r, color.g, color.b end
    if type(tooltip.AddDoubleLine) == "function" then
        tooltip:AddDoubleLine(indent .. name, rate, r, g, b, 0.9, 0.9, 0.9)
    else
        name = ("|cff%02x%02x%02x%s|r"):format(
            math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
            math.floor(b * 255 + 0.5), name)
        tooltip:AddLine(indent .. name .. " - " .. rate, 0.9, 0.9, 0.9)
    end
end

local function GuidFromTooltip(tooltip, data)
    if tooltip and type(tooltip.GetUnit) == "function" then
        local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
        if ok and unit then
            local guid
            if type(UnitGUID) == "function" then
                local fine, value = pcall(UnitGUID, unit)
                if fine and Readable(value) then guid = value end
            end
            return guid, unit
        end
    end
    if type(data) == "table" then
        local guid = data.guid
        if Readable(guid) then return guid end
    end
end

local function OnUnitTooltip(tooltip, data)
    local db = Addon.db
    local guid, unit = GuidFromTooltip(tooltip, data)

    if Addon.inspectEnabled and unit and ns.Commands then
        ns.Commands:InspectUnit(unit, tooltip, data)
    end

    if not db or not db.settings then return end
    if not guid then return end
    if type(tooltip.AddLine) ~= "function" then return end

    local npcID = Addon.NpcID(guid)
    local row = npcID and db.npcs
        and db.npcs[Addon.NpcKey(npcID, Addon.Difficulty())]
    local knownTarget = type(row) == "table" and (tonumber(row.picks) or 0) > 0
    local statusShown = false
    if db.settings.tooltip and type(Addon.GetPickpocketState) == "function" then
        local ok, state, remaining = pcall(Addon.GetPickpocketState, Addon, unit, guid)
        if not ok then state = nil end

        local pocketStatus
        if state == PickpocketStates.Cooldown then
            if unit and ns.UnitBool(UnitIsDeadOrGhost, unit) == true then
                pocketStatus = TIP_ROBBED
            else
                pocketStatus = TIP_REFRESH:format(FormatRemaining(remaining))
            end
        elseif state == PickpocketStates.Robbed then
            pocketStatus = TIP_ROBBED
        elseif state == PickpocketStates.Pocketless then
            pocketStatus = TIP_NO
        elseif knownTarget or (type(row) == "table" and ns.KnownPickpocketable(row)) then
            pocketStatus = TIP_YES
        elseif state == PickpocketStates.Likely then
            pocketStatus = TIP_LIKELY
        end

        if pocketStatus then
            tooltip:AddLine(pocketStatus, 0.55, 0.55, 0.55)
            statusShown = true
        end
    end

    if type(row) ~= "table" then return end

    local picks = tonumber(row.picks) or 0
    local drops = {}
    if db.settings.tooltipItems then
        drops = ns.ItemData.GetTooltipItems(row)
    end

    local showAverage = db.settings.tooltipCopper and picks > 0
    local showItems = #drops > 0
    local indent = statusShown and "  " or ""
    if showAverage or showItems then
        tooltip:AddLine(indent .. ("%s: %d"):format(TIP_PICKS, picks), 0.9, 0.82, 0.45)
    end
    if showAverage then
        tooltip:AddLine(indent .. ("%s: %s")
            :format(TIP_PURSE, ns.Coins((tonumber(row.copper) or 0) / picks)), 0.9, 0.82, 0.45)
    end
    if showItems then
        tooltip:AddLine(indent .. TIP_ITEMS .. ":", 0.9, 0.82, 0.45)
        for _, drop in ipairs(drops) do
            Tooltips.AddItemLine(tooltip, drop, indent .. "  ")
        end
    end
end

local function FormatHookError(message)
    local ok, text = pcall(tostring, message)
    if not ok or not Readable(text) then text = "<unreadable error>" end

    local trace = ""
    if type(debug) == "table" and type(debug.traceback) == "function" then
        local fine, result = pcall(debug.traceback, "", 2)
        if fine and Readable(result) then trace = result end
    end
    return text .. trace
end

local function InstallTooltipHook()
    local function HandleUnitTooltip(tooltip, data)
        local fine, errorMessage = xpcall(
            function() OnUnitTooltip(tooltip, data) end,
                FormatHookError)
        if not fine and not Addon.tipErrored then
            Addon.tipErrored = true
            Addon:Print("|cffff2020tooltip hook error|r\n" .. tostring(errorMessage))
        end
    end

    local ok, err
    if TooltipDataProcessor and type(TooltipDataProcessor.AddTooltipPostCall) == "function"
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
        ok, err = pcall(TooltipDataProcessor.AddTooltipPostCall,
            Enum.TooltipDataType.Unit, HandleUnitTooltip)
    elseif GameTooltip and type(GameTooltip.HookScript) == "function" then
        ok, err = pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", HandleUnitTooltip)
    else
        return false
    end

    if not ok then Addon:Print("Tooltip hook failed: " .. tostring(err)) end
    return ok
end

local tooltipLoader = CreateFrame("Frame")
tooltipLoader:RegisterEvent("PLAYER_LOGIN")
tooltipLoader:SetScript("OnEvent", function()
    Addon.tooltipHooked = InstallTooltipHook()
    Addon:Debug("tooltip hook " ..
        (Addon.tooltipHooked and "installed" or "|cffff2020UNAVAILABLE|r"))
end)