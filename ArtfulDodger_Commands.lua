local _, ns = ...
local Addon = ns.Addon
if not Addon then return end

-- passthrough so the original L["..."] call style keeps working;
-- a real localization table can override it later.
local L = setmetatable({}, { __index = function(_, k) return k end })
ns.L = L

local Commands = {}
ns.Commands = Commands

function Commands:Init()
    SLASH_ARTFULDODGERLEDGER1 = "/" .. L["adl"]
    SlashCmdList["ARTFULDODGERLEDGER"] = function(input)
        Commands:ChatCommandListener(input or "")
    end
    SLASH_ADLPROBE1 = "/adlprobe"
    SLASH_ADLPROBE2 = "/adlp"
    SlashCmdList["ADLPROBE"] = function(input)
        Commands:ProbeListener(input)   -- no lowercasing: GUIDs keep their case
    end
end

function Commands:ChatCommandListener(input)
    input = (input or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")

    if input == L["history"] then
        print(ns.Stats:GetPrettyPrintTotalLootedString())
        ns.UI:Show()
    elseif input == L["session"] then
        print(ns.Stats:GetPrettyPrintSessionLootedString())
    elseif input == L["toggle"] then
        Addon:SendMessage(ns.Events.UI.Toggle)
    elseif input == "inspect" or input == "inspect on" or input == "inspect off" then
        if input == "inspect off" or (input == "inspect" and Addon.inspectEnabled) then
            Addon:StopInspect()
        else
            Addon:StartInspect()
        end
    elseif input == "profile" then
        ns.Profiler:Show()
    elseif input == "profile on" then
        ns.Profiler:Start()
    elseif input == "profile off" then
        ns.Profiler:Stop()
    elseif input == "debug" or input == "debug on" or input == "debug off" then
        local enabled
        if input == "debug on" then enabled = true
        elseif input == "debug off" then enabled = false
        else enabled = not Addon.db.settings.debug end
        Addon.db.settings.debug = enabled
        Addon:Print("debug logging " .. (enabled and "enabled" or "disabled"))
        if enabled then
            for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
                "UNIT_SPELLCAST_FAILED_QUIET", "UNIT_SPELLCAST_INTERRUPTED" }) do
                if not Addon.registered[event] then Addon:Print("spellcast event unavailable: " .. event) end
            end
        end
    elseif input == L["reset"] .. " " .. L["session"] then
        Addon:SendMessage(ns.Events.Session.Reset)
        print(Addon.prefix .. "session ledger cleared")
    elseif input == L["reset"] .. " " .. L["history"] then
        Addon:SendMessage(ns.Events.History.Reset)
        print(Addon.prefix .. "ledger wiped clean")
    elseif input == L["help"] or input == "" then
        print(L["Usage"])
        print("/" .. L["adl"] .. " " .. L["help"])
        print("/" .. L["adl"] .. " " .. L["history"] .. " - " .. L["Show lifetime take and open the ledger"])
        print("/" .. L["adl"] .. " " .. L["session"] .. " - " .. L["Recite this session's take"])
        print("/" .. L["adl"] .. " " .. L["toggle"] .. " - " .. L["Open or close the ledger"])
        print("/" .. L["adl"] .. " debug [on|off] - " .. L["Enable or disable debug logging"])
        print("/" .. L["adl"] .. " inspect on|off - " .. L["Capture hovered unit details"])
        print("/" .. L["adl"] .. " profile [on|off] - " .. L["Log map timings and addon memory, or show the log"])
        print("/" .. L["adl"] .. " " .. L["reset"] .. " " .. L["session"] .. " - " .. L["Clear this session's take"])
        print("/" .. L["adl"] .. " " .. L["reset"] .. " " .. L["history"] .. " - " .. L["Wipe the ledger's recorded history"])
    else
        print(Addon.prefix .. "unknown command: " .. input .. "   (/adl help)")
    end
end

--==============================================================
--  /adlprobe -- classify units one target click at a time.
--    /adlprobe            arm / disarm
--    /adlprobe np <tok>   one-shot probe of a nameplate token
--                         (works armed or not)
--    /adlprobe clear      wipe the box
--    /adlprobe close      hide the box
--  On each recorded unit, raw API values are dumped into a
--  text box (all pre-selected -> Ctrl+C). The [if] line is an
--  inductive guess from the values above it -- the data decides.
--==============================================================
function Commands:ProbeListener(input)
    input = (input or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local st = _G.__ADLprobe
    if not st then st = { on = false, box = nil, count = 0, frame = nil } end
    _G.__ADLprobe = st

    if input == "close" then
        if st.box then st.box:Hide() end
        return
    end
    if input == "clear" then
        if st.box then st.box:SetText("") end
        return
    end
    if input == "npall" then
        for i = 1, 20 do
            local token = "nameplate" .. i
            if type(UnitExists) == "function" and UnitExists(token) then
                Commands:Record(token)
            end
        end
        return
    end

    local token = input:match("^np%s+(%S+)$")
    if token then
        Commands:Record(token)
        return
    end

    if input == "on" then st.on = true
    elseif input == "off" then st.on = false
    else st.on = not st.on
    end

    if not st.frame then
        st.frame = CreateFrame("Frame")
        st.frame:SetScript("OnEvent", function()
            if st.on then Commands:Record("target") end
        end)
        st.frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    end
    print(Addon.prefix .. (st.on
        and "probe ARMED - click targets to record ( /adlprobe to disarm )"
        or "probe disarmed"))
end

function Commands:Record(token, inspect, tooltip, data)
    local st = _G.__ADLprobe
    if not st then
        st = { on = false, box = nil, count = 0, frame = nil }
        _G.__ADLprobe = st
    end
    local function Safe(value)
        local valueType = type(value)
        if valueType == "nil" then return "nil" end
        if type(issecretvalue) == "function" then
            local ok, secret = pcall(issecretvalue, value)
            if ok and secret then return "<secret " .. valueType .. ">" end
        end
        if valueType == "string" then return value:gsub("\n", "\\n") end
        if valueType == "number" or valueType == "boolean" then
            local ok, result = pcall(tostring, value)
            return ok and result or "<unreadable " .. valueType .. ">"
        end
        return "<" .. valueType .. ">"
    end
    local function cc(fn)
        local ok, value = pcall(fn)
        return ok and Safe(value) or "<error: " .. Safe(value) .. ">"
    end
    local exists = cc(function() return UnitExists(token) end)
    if not inspect and (type(UnitExists) ~= "function" or exists ~= "true") then
        print("[ADL] " .. token .. " is not a live unit - nothing recorded")
        return
    end

    if not inspect and not st.box then
        st.box = CreateFrame("EditBox", nil, UIParent)
        st.box:SetSize(520, 600)
        st.box:SetPoint("TOPLEFT", 40, 0)
        st.box:SetMultiLine(true)
        st.box:SetFontObject(ChatFontNormal)
        st.box:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
    end

    local out = {}
    local function P(s) out[#out + 1] = s end
    local function F(label, fn)
        P(string.format("  %-13s = %s", label, cc(fn)))
    end

    local you = cc(function() return UnitGUID("player") end)
    local count
    if inspect then
        Addon.inspectCount = (Addon.inspectCount or 0) + 1
        count = Addon.inspectCount
    else
        st.count = st.count + 1
        count = st.count
        P("")
    end
    P(string.format("#%d  %s  %s", count, date("%H:%M:%S"), Safe(token)))
    if inspect then
        P("  playerLocation = " .. Addon:GetLocationDiagnostics())
        F("gameTooltip", function() return tooltip == GameTooltip end)
        F("dataType", function() return type(data) end)
        F("dataGuid", function() return type(data) == "table" and data.guid end)
        F("tooltipUnit", function()
            if tooltip and type(tooltip.GetUnit) == "function" then
                local _, unit = tooltip:GetUnit()
                return unit
            end
        end)
    end
    P(string.format("  %-13s = %s", "exists", exists))
    F("name",       function() return UnitName(token) end)
    F("guid",       function() return UnitGUID(token) end)
    F("level",      function() return UnitLevel(token) end)
    F("creatureType", function() return UnitCreatureType(token) end)
    F("creatureTypeID", function() local _, id = UnitCreatureType(token); return id end)
    F("isDead",     function() return UnitIsDead(token) end)
    P(string.format("  %-13s = %s", "you", you))
    F("petToken",   function() return UnitIsUnit("pet", token) end)
    F("demon",      function() return UnitIsUnit("demon", token) end)
    F("totem",      function() return UnitIsUnit("totem", token) end)
    F("guardian",   function() return UnitIsUnit("guardian", token) end)
    local petGuid = cc(function() return UnitGUID("pet") end)
    P(string.format("  %-13s = %s", "petGuid", petGuid))
    F("playerCtl",  function() return UnitPlayerControlled(token) end)
    F("isControl",  function() return UnitIsControlling(token) end)
    F("canAttack",  function() return UnitCanAttack("player", token) end)
    F("reaction",   function() return UnitReaction("player", token) end)
    F("classify",   function() return UnitClassification(token) end)
    F("class",      function() return UnitClass(token) end)
    if inspect and ns.Badges then
        F("plateBadge", function() return ns.Badges:DescribePlate(token) end)
    end

    local mine = false
    local relationshipUnknown = false
    for _, relationship in ipairs({ "pet", "demon", "totem", "guardian" }) do
        local ok, value = pcall(function() return UnitIsUnit(relationship, token) end)
        local result = ok and Safe(value) or nil
        if result == "true" then mine = true break end
        if result ~= "false" then relationshipUnknown = true end
    end
    local guid = cc(function() return UnitGUID(token) end)
    if petGuid and petGuid ~= "nil" and petGuid ~= "ERR" and guid == petGuid then mine = true end
    local playerState = cc(function() return UnitIsPlayer(token) end)
    local isPlayer = playerState == "true"
    if isPlayer then
        P("  [if] = PLAYER -> hide, no label, no db row")
    elseif playerState ~= "false" or relationshipUnknown then
        P("  [if] = UNKNOWN -> protected unit classification")
    elseif mine then
        P("  [if] = MINE -> prelabel 'no pockets', no db row")
    else
        P("  [if] = NOT MINE (other players, their pets, wild) -> cast/db path")
    end

    local record = table.concat(out, "\n")
    if inspect then
        ns.UI:AppendInspectText(record)
    else
        local box = st.box
        box:Show()
        box:SetText(box:GetText() .. record)
        box:SetFocus()
        box:HighlightText()
    end
end

function Commands:InspectUnit(token, tooltip, data)
    if not Addon.inspectEnabled then return end
    if not ns.Readable(token) then token = "mouseover" end
    self:Record(token, true, tooltip, data)
end