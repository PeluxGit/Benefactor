local _, ns = ...

-- Forever hides some values from addons ("secret" values). Anything secret is
-- treated as unknown, never as a real answer.
local function Public(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end
ns.Public = Public

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------
-- Forever's UnitName returns first name and surname. The second value is not
-- a realm, so it is joined with a space for /targetexact.
function ns.PlayerName(unit)
    local first, surname = UnitName(unit)
    first, surname = Public(first), Public(surname)
    if type(first) ~= "string" or first == "" then return nil end
    local name = first
    if type(surname) == "string" and surname ~= "" and first:sub(-#surname - 1) ~= " " .. surname then
        name = first .. " " .. surname
    end
    -- Keep anything that could break macro syntax out of the macro.
    if name:find("[\r\n%[%];/]") then return nil end
    return name
end

---------------------------------------------------------------------------
-- Spellbook
---------------------------------------------------------------------------
ns.known = {}       -- family key -> list of learned rank IDs, ascending
ns.knownList = {}   -- families the player knows, in data order
local castNames, spellSlots = {}, {}

function ns.Learn()
    ns.known, ns.knownList, castNames, spellSlots = {}, {}, {}, {}
    local _, class = UnitClass("player")
    local learned = {}
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    if C_SpellBook and bank ~= nil and C_SpellBook.GetNumSpellBookSkillLines then
        for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local data = C_SpellBook.GetSpellBookSkillLineInfo(line)
            if data then
                for slot = data.itemIndexOffset + 1, data.itemIndexOffset + data.numSpellBookItems do
                    local entry = C_SpellBook.GetSpellBookItemInfo(slot, bank)
                    local id = entry and Public(entry.spellID)
                    if id then
                        learned[id] = true
                        spellSlots[id] = slot
                        if C_SpellBook.GetSpellBookItemName then
                            local name, sub = C_SpellBook.GetSpellBookItemName(slot, bank)
                            name, sub = Public(name), Public(sub)
                            if name and sub and sub ~= "" then castNames[id] = name .. "(" .. sub .. ")" end
                        end
                    end
                end
            end
        end
    end
    local function Has(id)
        if learned[id] then return true end
        if IsPlayerSpell and Public(IsPlayerSpell(id)) == true then return true end
        return false
    end
    for _, fam in ipairs(ns.FAMILIES) do
        if fam.class == class then
            for _, r in ipairs(fam.ranks) do
                if Has(r[1]) then
                    ns.known[fam.key] = ns.known[fam.key] or {}
                    table.insert(ns.known[fam.key], r[1])
                end
            end
            if ns.known[fam.key] then ns.knownList[#ns.knownList + 1] = fam end
        end
    end
end

-- Highest learned rank this target can receive, or nil.
function ns.RankFor(fam, level)
    local learned = ns.known[fam.key]
    if not learned then return nil end
    local best
    for _, id in ipairs(learned) do
        local minimum = math.max(1, fam.ranks[fam.rankIndex[id]][2] - 10)
        if not level or level >= minimum then best = id end
    end
    return best
end

function ns.SpellInfo(id)
    return C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(id)
end

function ns.SpellIcon(id)
    local info = ns.SpellInfo(id)
    return info and info.iconID or 134400
end

-- Name used in /cast, with the rank for multi-rank families.
function ns.CastName(id)
    if castNames[id] then return castNames[id] end
    local info = ns.SpellInfo(id)
    if not info then return nil end
    local fam = ns.familyBySpell[id]
    if fam and #fam.ranks > 1 and fam.rankIndex[id] then
        return info.name .. "(" .. string.format(SPELL_RANK or "Rank %d", fam.rankIndex[id]) .. ")"
    end
    return info.name
end

function ns.DisplayName(id)
    local info = ns.SpellInfo(id)
    local fam = ns.familyBySpell[id]
    if not info then return "?" end
    if fam and #fam.ranks > 1 and fam.rankIndex[id] then
        return info.name .. " " .. string.format(SPELL_RANK or "Rank %d", fam.rankIndex[id])
    end
    return info.name
end

---------------------------------------------------------------------------
-- Range: true, false, or nil when the client gives no answer. Never guessed.
---------------------------------------------------------------------------
function ns.SpellRange(spell, unit)
    local function Read(check, ...)
        local ok, value = pcall(check, ...)
        if not ok then return nil end
        if issecretvalue and issecretvalue(value) then return nil, true end
        if value == true or value == 1 then return true end
        if value == false or value == 0 then return false end
        return nil
    end
    if C_Spell and C_Spell.IsSpellInRange then
        local value, restricted = Read(C_Spell.IsSpellInRange, spell, unit)
        if value ~= nil or restricted then return value end
        local name = ns.CastName(spell)
        if name then
            value, restricted = Read(C_Spell.IsSpellInRange, name, unit)
            if value ~= nil or restricted then return value end
        end
    end
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    if C_SpellBook and C_SpellBook.IsSpellBookItemInRange and spellSlots[spell] and bank ~= nil then
        local value, restricted = Read(C_SpellBook.IsSpellBookItemInRange, spellSlots[spell], bank, unit)
        if value ~= nil or restricted then return value end
    end
    return nil
end

---------------------------------------------------------------------------
-- Auras: spellID -> { mine = true/false/nil, amount = number/nil }.
-- Returns nil when the buffs cannot be read.
---------------------------------------------------------------------------
function ns.ReadAuras(unit)
    if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return nil end
    local result = {}
    for i = 1, 255 do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
        if not ok then return nil end
        if not aura then return result end
        local id = Public(aura.spellId)
        if not id then return nil end
        local mine
        local source = Public(aura.sourceUnit)
        if source then mine = Public(UnitIsUnit(source, "player")) end
        if mine == nil then mine = Public(aura.isFromPlayerOrPlayerPet) end
        local amount
        local points = Public(aura.points)
        if type(points) == "table" then
            local v = Public(points[1])
            if type(v) == "number" and v >= 0 and v < math.huge then amount = v end
        end
        -- Time left: nil when unreadable, math.huge for buffs without a duration.
        local duration, expires = Public(aura.duration), Public(aura.expirationTime)
        local remaining
        if type(duration) == "number" and type(expires) == "number" then
            if duration <= 0 or expires <= 0 then remaining = math.huge
            else remaining = expires - GetTime() end
        end
        local existing = result[id]
        if not existing then
            result[id] = { mine = mine, amount = amount, duration = duration, remaining = remaining }
        else
            if mine == true then existing.mine = true
            elseif existing.mine ~= true and mine == nil then existing.mine = nil end
            if amount and (not existing.amount or amount > existing.amount) then existing.amount = amount end
            if remaining == nil or existing.remaining == nil then existing.remaining = nil
            elseif remaining > existing.remaining then existing.remaining, existing.duration = remaining, duration end
        end
    end
    return nil
end

-- Is this buff running low? The threshold is set for 1-hour buffs and
-- scales with the buff's length: 5 min on 1 hour is 2.5 min on 30 min.
function ns.Expiring(aura)
    local db = ns.db
    if not (db and db.refresh) then return false end
    local duration, remaining = aura.duration, aura.remaining
    if type(duration) ~= "number" or duration <= 0 or type(remaining) ~= "number" or remaining == math.huge then
        return false
    end
    return remaining <= db.refreshMinutes * 60 * (duration / 3600)
end

-- true: covered. false: missing. "refresh": present but running low, at the
-- same or a lower rank than the one we would cast (second value: seconds left).
-- A higher rank, a buff that is not running low, or one we cannot time all
-- count as covered: we never "upgrade" someone.
function ns.Covered(fam, present, spell)
    local castRank = (spell and fam.rankIndex[spell]) or 0
    local refreshLeft
    local function check(id, rank)
        local aura = present[id]
        if not aura then return nil end
        if rank and rank <= castRank and ns.Expiring(aura) then
            refreshLeft = math.min(refreshLeft or math.huge, aura.remaining)
            return nil
        end
        return true
    end
    for i, r in ipairs(fam.ranks) do if check(r[1], i) then return true end end
    for _, id in ipairs(fam.group or {}) do
        if check(id, fam.groupRank and fam.groupRank[id]) then return true end
    end
    if refreshLeft then return "refresh", refreshLeft end
    if fam.overlaps and spell then
        local power = fam.power and fam.power[spell]
        if power then
            for id, base in pairs(fam.overlaps) do
                local aura = present[id]
                if aura and (aura.amount or base) >= power then return true end
            end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- PvP: true flagged, false not, nil unknown.
---------------------------------------------------------------------------
function ns.PvPRisk(unit)
    local unknown = false
    for i, name in ipairs({ "UnitIsPVP", "UnitIsPVPFreeForAll" }) do
        local api = _G[name]
        if api then
            local ok, value = pcall(api, unit)
            if not ok or (issecretvalue and issecretvalue(value)) then unknown = true
            elseif value == true or value == 1 then return true end
        elseif i == 1 then unknown = true end
    end
    if unknown then return nil end
    return false
end

---------------------------------------------------------------------------
-- Evaluate one unit.
-- Returns status, data, reason. Status:
--   "need"    listed; data holds what to cast
--   "done"    definitely nothing to cast
--   "gone"    not eligible right now (out of range, dead, grouped, ...)
--   "unknown" the client would not say
---------------------------------------------------------------------------
local function Suits(fam, class)
    return not fam.only or fam.only[class] == true
end

-- Your rank beats the best one a player of your class could have learned at
-- their level. Talent buffs always count: they may not have the talent.
local function BetterThanTheirOwn(fam, spell, level)
    if fam.talent then return true end
    local theirs = 0
    for i, r in ipairs(fam.ranks) do
        if r[2] <= level then theirs = i end
    end
    return (fam.rankIndex[spell] or 0) > theirs
end

function ns.Evaluate(unit, groupGUIDs, db)
    if not UnitExists(unit) then return "gone", nil, "no unit" end
    if Public(UnitIsPlayer(unit)) ~= true then return "gone", nil, "not a player" end
    if Public(UnitIsUnit(unit, "player")) then return "gone", nil, "self" end
    local guid = Public(UnitGUID(unit))
    if not guid then return "unknown", nil, "no GUID" end
    if groupGUIDs[guid] then return "gone", nil, "group member" end
    if Public(UnitCanAssist("player", unit)) ~= true then return "gone", nil, "cannot assist" end
    if Public(UnitIsDeadOrGhost(unit)) ~= false then return "gone", nil, "dead or unknown" end
    -- Buffing someone in combat pulls you into their fight. Only a clear
    -- "in combat" hides them; if the game will not say, they stay listed.
    if db.hideInCombat and UnitAffectingCombat and Public(UnitAffectingCombat(unit)) == true then
        return "gone", nil, "in combat"
    end
    if UnitIsConnected and Public(UnitIsConnected(unit)) == false then return "gone", nil, "offline" end

    local name = ns.PlayerName(unit)
    if not name then return "unknown", nil, "name unavailable" end
    local _, class = UnitClass(unit)
    class = Public(class)
    local level = Public(UnitLevel(unit))
    if not class or type(level) ~= "number" or level < 1 then return "unknown", nil, "class or level unavailable" end

    -- PvP: only matters if we are not flagged ourselves.
    local pvp = false
    if ns.PvPRisk("player") ~= true then
        local risk = ns.PvPRisk(unit)
        if risk ~= false then
            if db.hidePvP then return "gone", nil, "PvP flagged" end
            pvp = risk == true and "yes" or "maybe"
        end
    end

    local present = ns.ReadAuras(unit)
    if not present then return "unknown", nil, "buffs unreadable" end

    -- Paladin: which blessing is ours, if any.
    local mineBlessing, blessingUnknown
    for id, aura in pairs(present) do
        local fam = ns.familyBySpell[id]
        if fam and fam.blessing then
            if aura.mine == true then mineBlessing = fam.key
            elseif aura.mine == nil then blessingUnknown = true end
        end
    end

    local missing, refresh, unknownAny = {}, {}, false
    -- Same class as you: they can cast these themselves, so only offer a buff
    -- when your rank is higher than the best they can have at their level.
    local _, playerClass = UnitClass("player")
    local sameClass = db.skipOwnClass and class == playerClass
    local extras = {}
    for _, fam in ipairs(ns.knownList) do
        local spell = ns.RankFor(fam, level)
        local has, left
        if spell then has, left = ns.Covered(fam, present, spell) end
        extras[fam.key] = { spell = spell, has = has == true, mine = mineBlessing == fam.key }
        local auto = fam.role == "primary" or (fam.role == "secondary" and ns.SecondaryOn(fam.key))
        if auto and spell and sameClass and not BetterThanTheirOwn(fam, spell, level) then auto = false end
        if auto and spell and Suits(fam, class) then
            local covered = has
            if fam.blessing then
                -- Your own blessing on them: only that one can be refreshed.
                if mineBlessing then covered = (mineBlessing == fam.key) and has or true
                elseif blessingUnknown then covered = nil end
            end
            if covered == false then missing[fam.key] = spell
            elseif covered == "refresh" then missing[fam.key] = spell; refresh[fam.key] = left
            elseif covered == nil then unknownAny = true end
        end
    end

    -- Left: first missing primary (blessings by recipient class), else secondary.
    local left, right
    local order = {}
    local _, myClass = UnitClass("player")
    if myClass == "PALADIN" then
        for _, key in ipairs(ns.BLESSING_ORDER[class] or ns.BLESSING_ORDER.DEFAULT) do order[#order + 1] = key end
    end
    for _, fam in ipairs(ns.knownList) do
        if fam.role == "primary" then order[#order + 1] = fam.key end
    end
    for _, key in ipairs(order) do
        if missing[key] then left = { key = key, spell = missing[key] }; break end
    end
    for _, fam in ipairs(ns.knownList) do
        if fam.role == "secondary" and missing[fam.key] then
            right = { key = fam.key, spell = missing[fam.key] }; break
        end
    end
    if not left then left = right end

    if not left then
        if unknownAny then return "unknown", nil, "some buffs unreadable" end
        return "done", nil, "nothing missing"
    end

    local range = ns.SpellRange(left.spell, unit)
    if range == false then return "gone", nil, "out of range" end
    if range == nil then return "unknown", nil, "range unknown" end

    local lowMana
    if C_Spell and C_Spell.IsSpellUsable then
        local usable = Public(C_Spell.IsSpellUsable(left.spell))
        lowMana = usable == false
    end

    return "need", {
        guid = guid, name = name, class = class, level = level,
        left = left, right = right, extras = extras,
        missing = missing, refresh = refresh, pvp = pvp, lowMana = lowMana,
    }
end
