local _, ns = ...
local L = ns.L
local Public = ns.Public
local UI = ns.UI
local Print = ns.Print

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function SecondaryList()
    local out = {}
    for _, fam in ipairs(ns.knownList) do
        if fam.role ~= "primary" then
            out[#out + 1] = fam.key .. "=" .. ns.BuffMode(fam.key)
        end
    end
    return #out > 0 and table.concat(out, ", ") or L["none for your class"]
end

local function Diagnose()
    local _, class = UnitClass("player")
    Print(ns.VERSION .. ", " .. tostring(class) .. " level " .. tostring(Public(UnitLevel("player"))))
    local learned = {}
    for _, fam in ipairs(ns.knownList) do
        local ids = ns.known[fam.key]
        learned[#learned + 1] = fam.key .. " (" .. fam.role .. ", " .. tostring(ns.CastName(ids[#ids])) .. ")"
    end
    Print("Known: " .. (#learned > 0 and table.concat(learned, "; ") or "none"))
    Print("Placement: " .. SecondaryList())
    local emotes = {}
    for _, token in ipairs(ns.THANK_EMOTES) do if ns.db.thankEmotes[token] then emotes[#emotes + 1] = token:lower() end end
    Print("Thank strangers: " .. tostring(ns.db.thank) .. " (" .. table.concat(emotes, ", ") .. "; " .. ns.Thanks.Status() .. ")")
    Print("In a capital city: " .. tostring(UI.InCapital()) .. "; hide there: " .. tostring(ns.db.hideInCapitals))
    Print("Refresh: " .. tostring(ns.db.refresh) .. ", " .. ns.db.refreshMinutes .. " min per hour of buff")
    Print("Friendly nameplates on: " .. tostring(UI.FriendlyPlatesOn()) ..
        "; EUI skin: " .. tostring(UI.skin ~= nil) .. "; EUI Unlock Mode: " .. tostring(UI.euiUnlock == true))
    local scan = UI.lastScan or {}
    Print("Nameplates scanned: " .. #scan)
    for i, s in ipairs(scan) do
        if i > 10 then Print("..."); break end
        local name = ns.PlayerName(s.unit) or "?"
        if s.status == "need" then
            local d = s.data
            Print(string.format("  %s %s: need, left %s%s", s.unit, name, ns.DisplayName(d.left.spell),
                d.right and (", right " .. ns.DisplayName(d.right.spell)) or ""))
        else
            Print(string.format("  %s %s: %s (%s)", s.unit, name, s.status, tostring(s.reason)))
        end
    end
end

local function Help()
    local db = ns.db
    Print("/bnf - open the options")
    Print("/bnf unlock | lock | reset - move the list (EllesmereUI Unlock Mode also works)")
    Print("/bnf max N - how many players to show (now " .. db.max .. ")")
    Print("/bnf dismiss N - minutes a middle-click dismiss lasts (now " .. db.dismissMinutes .. ")")
    Print("/bnf buff KEY right|other|off - where a buff goes (" .. SecondaryList() .. ")")
    Print("/bnf extras - toggle the other buff buttons (now " .. (db.extras and "on" or "off") .. ")")
    Print("/bnf pvp - toggle hiding PvP-flagged players (now " .. (db.hidePvP and "hidden" or "shown") .. ")")
    Print("/bnf size ICON EXTRA - icon sizes (now " .. db.iconSize .. " " .. db.extraSize .. ")")
    Print("/bnf test - toggle sample rows for setting up the list")
    Print("/bnf clear - forget dismissed players")
    Print("/bnf notice - toggle the nameplate notice")
    Print("/bnf diagnose - what Benefactor sees right now")
end

SLASH_BENEFACTOR1 = "/benefactor"
SLASH_BENEFACTOR2 = "/bnf"
SlashCmdList.BENEFACTOR = function(msg)
    if not ns.ready then return end
    local db = ns.db
    local cmd, a, b = msg:match("^(%S*)%s*(%S*)%s*(%S*)")
    cmd = (cmd or ""):lower()
    if cmd == "diagnose" then Diagnose(); return end
    if cmd == "" then ns.Options.Open(); return end
    if cmd == "help" then Help(); return end
    if InCombatLockdown() then Print(L["available after combat."]); return end
    if cmd == "unlock" then
        UI.SetUnlocked(true)
    elseif cmd == "lock" then
        UI.SetUnlocked(false)
    elseif cmd == "reset" then
        UI.ResetPosition()
    elseif cmd == "max" then
        local n = tonumber(a)
        if not n or n < 1 then Print("/bnf max N"); return end
        db.max = math.floor(n)
        UI.EnsurePool(db.max)
        UI.Resize()
        Print("showing up to " .. db.max)
    elseif cmd == "dismiss" then
        local n = tonumber(a)
        if not n or n <= 0 then Print("/bnf dismiss MINUTES"); return end
        db.dismissMinutes = n
        Print("dismiss lasts " .. n .. " min")
    elseif cmd == "buff" then
        local fam = ns.familyByKey[a]
        local ok = b == "other" or b == "off" or (b == "right" and fam and fam.role == "secondary")
        if not fam or fam.role == "primary" or not ok then Print("/bnf buff KEY right|other|off (" .. SecondaryList() .. ")"); return end
        ns.SetBuffMode(a, b)
        UI.Resize()
        Print(SecondaryList())
    elseif cmd == "extras" then
        db.extras = not db.extras
        UI.Resize()
    elseif cmd == "pvp" then
        db.hidePvP = not db.hidePvP
        Print("PvP-flagged players " .. (db.hidePvP and "hidden" or "shown"))
    elseif cmd == "size" then
        local i, e = tonumber(a), tonumber(b)
        if i and i >= 12 then db.iconSize = math.floor(i) end
        if e and e >= 10 then db.extraSize = math.floor(e) end
        UI.Resize()
    elseif cmd == "test" then
        UI.SetTestMode(not UI.testMode)
        Print("test mode " .. (UI.testMode and "on" or "off"))
    elseif cmd == "clear" then
        UI.ClearDismissed()
        Print("dismissed list cleared")
    elseif cmd == "notice" then
        db.notice = not db.notice
    else
        Help()
        return
    end
    UI.dirty = true
end