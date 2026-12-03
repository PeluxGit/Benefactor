local ADDON, ns = ...
local Public = ns.Public
local UI = ns.UI

-- EllesmereUI's skinning API: runs at login if EUI is installed and
-- third-party skinning is on for Benefactor.
if EllesmereUI and EllesmereUI.RegisterSkin then
    EllesmereUI.RegisterSkin(ADDON, function(S)
        if ns.ready then UI.ApplySkin(S) else ns.pendingSkin = S end
    end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED", "NAME_PLATE_UNIT_ADDED",
    "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED", "UNIT_AURA", "GROUP_ROSTER_UPDATE",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "PLAYER_LEVEL_UP" }) do
    pcall(events.RegisterEvent, events, e)
end

events:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_LOGIN" then
        ns.InitDB()
        ns.Learn()
        UI.Init(ns.db)
        ns.ready = true
        if ns.pendingSkin then UI.ApplySkin(ns.pendingSkin); ns.pendingSkin = nil end
        UI.RegisterUnlock()
        UI.Refresh()
        return
    end
    if not ns.ready then return end
    if event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED" then
        UI.TrackPlate(event, unit)
    elseif event == "PLAYER_ENTERING_WORLD" then
        UI.ResetPlates()
        UI.dirty = true
    elseif event == "PLAYER_TARGET_CHANGED" then
        -- A target Benefactor picked by name is not pinned. Any other non-empty
        -- target (picked by you) clears that, so it can be pinned.
        local tg = Public(UnitGUID("target"))
        if tg and tg ~= ns.macroTargeted then ns.macroTargeted = nil end
        UI.dirty = true
    elseif event == "UNIT_AURA" then
        if UI.IsTrackedUnit(Public(unit)) then UI.dirty = true end
    elseif event == "SPELLS_CHANGED" or event == "PLAYER_LEVEL_UP" then
        if not InCombatLockdown() then
            ns.Learn()
            UI.Resize()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        UI.ClearAllPending()
        if UI.testMode then
            UI.SetTestMode(false)
            if ns.Options.RefreshWindow then ns.Options.RefreshWindow() end
            -- So EUI's page says "Show Test Rows" again next time it is open.
            if ns.Options.euiRegistered and EllesmereUI.RefreshPage then pcall(EllesmereUI.RefreshPage, EllesmereUI) end
        end
        UI.UpdateNotice()
    elseif event == "PLAYER_REGEN_ENABLED" then
        ns.Learn()
        UI.Resize()
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if unit == "player" then UI.ClearRecentPending() end
    else
        UI.dirty = true
    end
end)

local elapsed = 0
events:SetScript("OnUpdate", function(_, dt)
    if not ns.ready then return end
    elapsed = elapsed + dt
    if (UI.dirty and elapsed >= 0.1) or elapsed >= 0.5 then
        elapsed = 0
        UI.Refresh()
    end
end)
