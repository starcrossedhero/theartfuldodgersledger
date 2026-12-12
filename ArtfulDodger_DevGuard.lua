local _, ns = ...
local production = "TheArtfulDodgersLedger"
local getInfo = (C_AddOns and C_AddOns.GetAddOnInfo) or _G.GetAddOnInfo
local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
local modernEnableState = C_AddOns and C_AddOns.GetAddOnEnableState
local legacyEnableState = _G.GetAddOnEnableState

-- The dev XML has its own template, even when the rest of the addon is blocked.
_G.ArtfulDodgerDevMapPinMixin = {}

local reason
if not getInfo or not isLoaded or not (modernEnableState or legacyEnableState) then
    reason = "cannot check whether the production addon is enabled"
elseif getInfo(production) then
    local character
    if modernEnableState then
        character = UnitGUID("player")
    else
        character = UnitName("player")
    end
    local state
    if isLoaded(production) then
        reason = "the production addon is loaded"
    elseif not character then
        reason = "cannot determine the current character"
    elseif modernEnableState then
        state = modernEnableState(production, character)
    else
        state = legacyEnableState(character, production)
    end
    if not reason and type(state) ~= "number" then
        reason = "cannot determine whether the production addon is enabled"
    elseif not reason and state ~= 0 then
        reason = "the production addon is enabled"
    end
end

if reason then
    ns.devBlocked = true
    _G.ArtfulDodgerDev_OnCompartmentClick = function() end
    _G.ArtfulDodgerDev_OnCompartmentEnter = function() end
    _G.ArtfulDodgerDev_OnCompartmentLeave = function() end
    local warning = CreateFrame("Frame")
    warning:RegisterEvent("PLAYER_LOGIN")
    warning:SetScript("OnEvent", function(self)
        print("|cffff9900ADL DEV|r not started: " .. reason
            .. ". DEV is disabled for safety; check the addon selection and reload.")
        self:UnregisterEvent("PLAYER_LOGIN")
    end)
end
