local _, ns = ...
local Public = ns.Public

-- Thank strangers who buff you, with a standard emote aimed at them.
-- Standard emotes (unlike custom /e text) need no click on Forever, so this
-- can run from an event.

local Thanks = {}
ns.Thanks = Thanks

ns.THANK_EMOTES = { "THANK", "BOW", "CHEER", "SALUTE", "WAVE" }

local PER_PLAYER = 120   -- seconds before the same player is thanked again
local GLOBAL = 5         -- seconds between any two thanks
local DELAY = 0.8        -- small pause so it doesn't feel instant

local lastBy, lastAny = {}, 0

local function GroupHas(guid)
    local function check(u) return Public(UnitGUID(u)) == guid end
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do if check("raid" .. i) then return true end end
    else
        for i = 1, GetNumSubgroupMembers() do if check("party" .. i) then return true end end
    end
    return false
end

-- A unit token for this GUID, if the player has one right now.
local function UnitFor(guid)
    for _, u in ipairs({ "target", "mouseover", "focus" }) do
        if Public(UnitGUID(u)) == guid then return u end
    end
    if C_NamePlate and C_NamePlate.GetNamePlates then
        for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
            local u = (plate.GetUnit and Public(plate:GetUnit())) or Public(plate.namePlateUnitToken)
            if u and Public(UnitGUID(u)) == guid then return u end
        end
    end
end

-- A random emote among the ones ticked in the options.
local function PickEmote()
    local choices = {}
    for _, token in ipairs(ns.THANK_EMOTES) do
        if ns.db.thankEmotes[token] then choices[#choices + 1] = token end
    end
    if #choices == 0 then return nil end
    return choices[math.random(#choices)]
end

local function Emote(name)
    local token = PickEmote()
    if not token then return end
    if C_ChatInfo and C_ChatInfo.PerformEmote then
        pcall(C_ChatInfo.PerformEmote, token, name)
    elseif DoEmote then
        pcall(DoEmote, token, name)
    end
end

-- guid: the caster. unit: a token for them if the aura gave one.
local function Consider(guid, unit)
    local db = ns.db
    if not (db and db.thank) or not guid or not PickEmote() then return end
    if type(guid) ~= "string" or not guid:match("^Player%-") then return end
    if guid == Public(UnitGUID("player")) or GroupHas(guid) then return end
    local now = GetTime()
    if now - lastAny < GLOBAL then return end
    if lastBy[guid] and now - lastBy[guid] < PER_PLAYER then return end

    unit = unit or UnitFor(guid)
    local name = unit and ns.PlayerName(unit)
    if type(name) ~= "string" or name == "" then return end
    if unit and Public(UnitCanAssist("player", unit)) == false then return end

    lastAny, lastBy[guid] = now, now
    C_Timer.After(DELAY, function() Emote(name) end)
end

local frame = CreateFrame("Frame")

-- Main path: new buffs on you, with the caster's unit token when the game has one.
pcall(frame.RegisterUnitEvent, frame, "UNIT_AURA", "player")

-- The combat log is off limits to addons on Forever: even trying to register
-- for it counts as a blocked action, so it is not used at all.

frame:SetScript("OnEvent", function(_, event, unit, info)
    if not ns.ready or not ns.db.thank then return end
    if event == "UNIT_AURA" then
        -- In combat the game hides these fields from addons (secret values):
        -- read them through Public() and skip the update when they are hidden.
        if type(info) ~= "table" then return end
        local full, added = Public(info.isFullUpdate), Public(info.addedAuras)
        if full ~= false and full ~= nil then return end
        if type(added) ~= "table" then return end
        for _, aura in ipairs(added) do
            if type(aura) ~= "table" then return end
            if Public(aura.isHelpful) ~= false then
                local source = Public(aura.sourceUnit)
                if source and Public(UnitIsPlayer(source)) == true then
                    Consider(Public(UnitGUID(source)), source)
                end
            end
        end
    end
end)

function Thanks.Status()
    return "aura events"
end
