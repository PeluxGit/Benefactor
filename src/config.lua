local ADDON, ns = ...
local L = ns.L

-- From the TOC, which the release workflow fills in.
local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
ns.VERSION = (getMeta and getMeta(ADDON, "Version")) or "dev"
local PREFIX = "|cff69ccf0Benefactor|r: "
function ns.Print(msg) print(PREFIX .. msg) end

BINDING_HEADER_BENEFACTOR = "Benefactor"
_G["BINDING_NAME_CLICK BenefactorNextButton:LeftButton"] = L["Buff the next player in the list"]

local function CopyTable(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local DEFAULTS = {
    max = 5,
    dismissMinutes = 5,
    hidePvP = true,
    hideInCombat = true,
    skipOwnClass = true,
    hideInCapitals = false,
    extras = true,
    notice = true,
    showIcon = true,
    showSpellText = true,
    iconSize = 32,
    padding = 4,
    rowSpacing = 4,
    bgColor = { r = 0, g = 0, b = 0 },
    bgOpacity = 0,
    borderSize = 0,
    borderColor = { r = 0, g = 0, b = 0, a = 1 },
    rowBgOpacity = 0,
    rowBgMode = "class",            -- class | custom | accent
    rowBgColor = { r = 0.2, g = 0.2, b = 0.2 },
    nameColorMode = "class",
    nameColor = { r = 1, g = 1, b = 1 },
    rowBorderSize = 0,
    rowBorderColor = { r = 0, g = 0, b = 0, a = 1 },
    extraSize = 22,
    buffMode = {},
    thank = true,
    thankEmotes = { THANK = true, BOW = true, CHEER = true, SALUTE = true, WAVE = true },
    refresh = true,
    refreshMinutes = 5,
}
ns.DEFAULTS = DEFAULTS

function ns.InitDB()
    BenefactorDB = type(BenefactorDB) == "table" and BenefactorDB or {}
    local db = BenefactorDB
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then
            db[k] = type(v) == "table" and CopyTable(v) or v
        end
    end
    -- 0.1/0.2 kept right-click toggles in db.secondary.
    if type(db.secondary) == "table" then
        for key, on in pairs(db.secondary) do
            if db.buffMode[key] == nil then db.buffMode[key] = on and "right" or "other" end
        end
        db.secondary = nil
    end
    db.thankEmote = nil  -- 0.4.x single emote, replaced by thankEmotes
    if db.rowBgClass ~= nil then  -- 0.8.x toggle, replaced by rowBgMode
        db.rowBgMode = db.rowBgClass and "class" or "custom"
        db.rowBgClass = nil
    end
    -- 0.4.0 saved thank = false as its default; switch it on once.
    if not db.thankDefaultOn then
        db.thank = true
        db.thankDefaultOn = true
    end
    ns.db = db
end

-- Back to defaults, keeping the list's position.
function ns.ResetSettings()
    local db = ns.db
    for k, v in pairs(DEFAULTS) do
        db[k] = type(v) == "table" and CopyTable(v) or v
    end
    ns.UI.EnsurePool(db.max)
    ns.UI.Resize()
    if ns.Options.RefreshWindow then ns.Options.RefreshWindow() end
end
