local _, ns = ...

-- Buff families for WoW Forever. Rank tables are { spellID, level learned },
-- lowest first. A rank can go on a target whose level is at least the rank's
-- learn level minus ten. Unlearned ranks (for example level 70 ones) are
-- simply never found in the spellbook.
--
--   role       "primary"   offered by the automatic pick (left-click)
--              "secondary" can go on right-click or among the other buffs
--              "extra"     only ever among the other buffs (never automatic)
--   group      greater/group versions that count as already buffed
--   groupRank  which single-target rank each group version equals, for refreshes
--   blessing   paladin: one blessing from you per target
--   exclusive  extras that replace each other on a target
--   only       recipient class filter for the automatic pick
--   overlaps   scroll effects that do not stack, with their stat amount
--   talent     comes from a talent, so a player of your class may not have it
--   power      stat amount per rank, compared against overlaps

local MANA = { MAGE=true, PRIEST=true, WARLOCK=true, DRUID=true, SHAMAN=true, PALADIN=true, HUNTER=true }
local PHYSICAL = { WARRIOR=true, ROGUE=true, HUNTER=true, PALADIN=true, SHAMAN=true }
local MELEE = { WARRIOR=true, ROGUE=true, PALADIN=true, DRUID=true }

ns.FAMILIES = {
    -- Priest
    { key="fortitude", class="PRIEST", role="primary",
      ranks={ {1243,1},{1244,12},{1245,24},{2791,36},{10937,48},{10938,60},{25389,70} },
      group={ 21562,21564,25392 }, groupRank={ [21562]=5,[21564]=6,[25392]=7 },
      power={ [1243]=3,[1244]=8,[1245]=20,[2791]=32,[10937]=43,[10938]=54,[25389]=79 },
      overlaps={ [8099]=4,[8100]=8,[8101]=12,[12178]=16,[33081]=20 } },
    { key="spirit", talent=true, class="PRIEST", role="primary", only=MANA,
      ranks={ {14752,30},{14818,40},{14819,50},{27841,60},{25312,70} },
      group={ 27681,32999 }, groupRank={ [27681]=4,[32999]=5 },
      power={ [14752]=17,[14818]=23,[14819]=33,[27841]=40,[25312]=50 },
      overlaps={ [8112]=3,[8113]=7,[8114]=11,[12177]=15,[33080]=30 } },
    { key="shadowprot", class="PRIEST", role="secondary",
      ranks={ {976,30},{10957,42},{10958,56},{25433,68} },
      group={ 27683,39374 }, groupRank={ [27683]=3,[39374]=4 } },

    -- Mage
    { key="intellect", class="MAGE", role="primary", only=MANA,
      ranks={ {1459,1},{1460,14},{1461,28},{10156,42},{10157,56},{27126,70} },
      group={ 23028,27127 }, groupRank={ [23028]=5,[27127]=6 },
      power={ [1459]=2,[1460]=7,[1461]=15,[10156]=22,[10157]=31,[27126]=40 },
      overlaps={ [8096]=4,[8097]=8,[8098]=12,[12176]=16,[33078]=20 } },
    { key="amplify", class="MAGE", role="extra", exclusive="magic",
      ranks={ {1008,18},{8455,30},{10169,42},{10170,54} } },
    { key="dampen", class="MAGE", role="extra", exclusive="magic",
      ranks={ {604,12},{8450,24},{8451,36},{10173,48},{10174,60} } },

    -- Druid
    { key="motw", class="DRUID", role="primary",
      ranks={ {1126,1},{5232,10},{6756,20},{5234,30},{8907,40},{9884,50},{9885,60},{26990,70} },
      group={ 21849,21850,26991 }, groupRank={ [21849]=6,[21850]=7,[26991]=8 } },
    { key="thorns", class="DRUID", role="secondary", only=MELEE,
      ranks={ {467,6},{782,14},{1075,24},{8914,34},{9756,44},{9910,54},{26992,64} } },

    -- Paladin
    { key="might", class="PALADIN", role="primary", blessing=true, only=PHYSICAL,
      ranks={ {19740,4},{19834,12},{19835,22},{19836,32},{19837,42},{19838,52},{25291,60},{27140,70} },
      group={ 25782,25916,27141 }, groupRank={ [25782]=6,[25916]=7,[27141]=8 } },
    { key="wisdom", class="PALADIN", role="primary", blessing=true, only=MANA,
      ranks={ {19742,14},{19850,24},{19852,34},{19853,44},{19854,54},{25290,60},{27142,65} },
      group={ 25894,25918,27143 }, groupRank={ [25894]=5,[25918]=6,[27143]=7 } },
    { key="kings", talent=true, class="PALADIN", role="primary", blessing=true,
      ranks={ {20217,20} }, group={ 25898 }, groupRank={ [25898]=1 } },
    { key="light", class="PALADIN", role="secondary", blessing=true,
      ranks={ {19977,40},{19978,50},{19979,60},{27144,70} }, group={ 25890,27145 }, groupRank={ [25890]=3,[27145]=4 } },
    { key="sanctuary", talent=true, class="PALADIN", role="secondary", blessing=true,
      ranks={ {20911,30},{20912,40},{20913,50},{20914,60},{27168,70} }, group={ 25899,27169 }, groupRank={ [25899]=4,[27169]=5 } },
    { key="salvation", class="PALADIN", role="extra", blessing=true,
      ranks={ {1038,26} }, group={ 25895 }, groupRank={ [25895]=1 } },
}

-- Which primary blessing to offer first, by recipient class.
ns.BLESSING_ORDER = {
    WARRIOR = { "might", "kings" },
    ROGUE   = { "might", "kings" },
    HUNTER  = { "might", "kings", "wisdom" },
    MAGE    = { "wisdom", "kings" },
    PRIEST  = { "wisdom", "kings" },
    WARLOCK = { "wisdom", "kings" },
    DRUID   = { "wisdom", "kings", "might" },
    SHAMAN  = { "wisdom", "kings", "might" },
    PALADIN = { "wisdom", "kings", "might" },
    DEFAULT = { "kings", "might", "wisdom" },
}

-- Lookups built once.
ns.familyByKey = {}
ns.familyBySpell = {}   -- any rank or group ID -> family
for _, fam in ipairs(ns.FAMILIES) do
    ns.familyByKey[fam.key] = fam
    fam.rankIndex = {}
    for i, r in ipairs(fam.ranks) do
        ns.familyBySpell[r[1]] = fam
        fam.rankIndex[r[1]] = i
    end
    for _, id in ipairs(fam.group or {}) do ns.familyBySpell[id] = fam end
end

-- Where each non-primary buff goes:
--   "right" right-click on the main icon (secondaries only)
--   "other" its own button among the other buffs
--   "off"   nowhere
-- Thorns and Shadow Protection are safe on anyone, so they start on
-- right-click. Light and Sanctuary replace your primary blessing, and the
-- extras can hurt (Amplify, Dampen) or break a tank (Salvation), so those only
-- ever start as buttons you click on purpose.
ns.MODE_DEFAULTS = { thorns = "right", shadowprot = "right" }

function ns.BuffMode(key)
    local fam = ns.familyByKey[key]
    if not fam or fam.role == "primary" then return "auto" end
    local mode = ns.db and ns.db.buffMode[key]
    if mode == "right" and fam.role ~= "secondary" then mode = nil end
    return mode or ns.MODE_DEFAULTS[key] or "other"
end

function ns.SetBuffMode(key, mode)
    ns.db.buffMode[key] = mode
end

function ns.SecondaryOn(key)
    return ns.BuffMode(key) == "right"
end

-- Families shown as other-buff buttons, in data order. Primaries and
-- right-click buffs are left out: left and right click already cast them.
function ns.OtherFamilies()
    local list = {}
    for _, fam in ipairs(ns.knownList) do
        if ns.BuffMode(fam.key) == "other" then list[#list + 1] = fam end
    end
    return list
end

-- Paladin primary blessings you know. A target gets only one blessing from
-- you, so the ones left-click did not pick for that target are alternatives,
-- shown among the other buffs.
function ns.PrimaryBlessings()
    local list = {}
    for _, fam in ipairs(ns.knownList) do
        if fam.role == "primary" and fam.blessing then list[#list + 1] = fam end
    end
    return list
end

-- Other-buff buttons for one target: the primary blessings not already on
-- its left or right click, then the buffs set to "other".
function ns.OtherFamiliesFor(data)
    local list = {}
    for _, fam in ipairs(ns.PrimaryBlessings()) do
        local onClick = (data.left and data.left.key == fam.key) or (data.right and data.right.key == fam.key)
        if not onClick then list[#list + 1] = fam end
    end
    for _, fam in ipairs(ns.OtherFamilies()) do list[#list + 1] = fam end
    return list
end

-- Width to reserve: normally one primary blessing is on left-click.
function ns.OtherSlotCount()
    return math.max(0, #ns.PrimaryBlessings() - 1) + #ns.OtherFamilies()
end

