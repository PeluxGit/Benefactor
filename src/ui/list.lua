local _, ns = ...
local L = ns.L
local Public = ns.Public

local UI = {}
ns.UI = UI

local GRACE = 1.0          -- seconds before a vanished/out-of-range person leaves
local UNKNOWN_GRACE = 5.0  -- longer hold while the client gives no answer
local PENDING_TIMEOUT = 3.0

local db
local anchor, container, mover, notice, nextButton
local rows = {}            -- slot index -> { main = button, extras = { buttons } }
local entries = {}         -- guid -> entry
local slots = {}           -- slot index -> guid, or false for a placeholder
local dismissed = {}       -- guid -> { expires, missing = { key = true } }
local plateUnits = {}      -- tracked nameplate tokens
local visibilityDriver
UI.dirty = true

---------------------------------------------------------------------------
-- Sizes
---------------------------------------------------------------------------
-- Names and the name column scale with the main icon (32 is the base size),
-- so a bigger icon gets bigger, wider text to match.
local function IconSize() return db.iconSize end
local function Scale() return IconSize() / 32 end
local function NameSize() return math.max(9, math.min(30, math.floor(15 * Scale() + 0.5))) end
local function SubSize() return math.max(8, NameSize() - 3) end
local function NameWidth() return math.max(70, math.floor(130 * Scale() + 0.5)) end  -- longest allowed
local function TextOneLine() return NameSize() + 4 end
local function TextTwoLines() return NameSize() + SubSize() + 3 end
local function BadgeTextSize() return NameSize() + 2 end  -- badge beside the name when the icon is hidden

local function Gap() return db.rowSpacing end
local function Pad() return db.padding end
local function ExtraSize() return db.extraSize end
local function IconSpace() return db.showIcon and (IconSize() + 6) or 0 end
local function ExtrasCount() return db.extras and ns.OtherSlotCount() or 0 end  -- most a row can have

-- The list is as wide as what it shows: the name column fits the longest
-- name or spell line on screen (up to NameWidth), and the other buffs column
-- holds the most buttons any shown row has. Measured in UI.Layout.
local nameColumn, extrasShown
local RowTexts  -- defined with the rows below
local function NameColumn() return nameColumn or NameWidth() end
local function ExtrasShown() return extrasShown or ExtrasCount() end

local function MainWidth() return IconSpace() + NameColumn() end
local function RowWidthFor(main, extras)
    if extras == 0 then return main end
    return main + 6 + extras * (ExtraSize() + 2)
end
local function RowWidth() return RowWidthFor(MainWidth(), ExtrasShown()) end
-- Widest the list can get, for the space reserved in Unlock Mode.
local function MaxRowWidth() return RowWidthFor(IconSpace() + NameWidth(), ExtrasCount()) end
-- Row height uses the most other buffs a row can have, so rows don't change
-- height as players come and go.
local function RowHeight()
    local h = db.showSpellText and TextTwoLines() or TextOneLine()
    if db.showIcon then h = math.max(h, IconSize()) end
    if ExtrasCount() > 0 then h = math.max(h, ExtraSize()) end
    return h
end
-- Outer size of the list frame, padding included.
local function FrameWidth() return RowWidth() + 2 * Pad() end
local function ListHeight(count)
    count = math.max(1, count)
    return count * RowHeight() + (count - 1) * Gap() + 2 * Pad()
end

---------------------------------------------------------------------------
-- Position
---------------------------------------------------------------------------
function UI.ApplyPosition()
    if InCombatLockdown() then return end
    local pos = db.pos
    anchor:ClearAllPoints()
    if pos and pos.point then
        anchor:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    else
        anchor:SetPoint("CENTER", UIParent, "CENTER", 300, 100)
    end
end

local function SizeAnchor()
    if InCombatLockdown() then return end
    anchor:SetSize(MaxRowWidth() + 2 * Pad(), ListHeight(db.max))
end

---------------------------------------------------------------------------
-- Look: EllesmereUI skin when present, a plain square icon otherwise.
---------------------------------------------------------------------------
local function StyleIcon(button)
    local S = UI.skin
    -- Our own 1px black border stays either way: passing the wide row button
    -- to SquareIcon would border the whole row, not the icon.
    if S and S.IsEnabled and S.IsEnabled() and S.SquareIcon then
        S.SquareIcon(button.icon)
    else
        button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    end
end

local function StyleFont(fs)
    local S = UI.skin
    if S and S.IsEnabled and S.IsEnabled() and S.Font then S.Font(fs) end
end

function UI.ApplySkin(S)
    UI.skin = S
    for _, row in ipairs(rows) do
        StyleIcon(row.main)
        StyleFont(row.main.label)
        StyleFont(row.main.sub)
        for _, b in ipairs(row.extras) do StyleIcon(b) end
    end
    if mover then StyleFont(mover.text) end
    if notice then StyleFont(notice.text) end
    UI.Resize()  -- the skin sets its own font size; put the scaled sizes back
end

---------------------------------------------------------------------------
-- Secure buttons
---------------------------------------------------------------------------
local function SecureButton(name, parent)
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate,SecureHandlerStateTemplate")
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("useOnKeyDown", false)
    b:SetAttribute("type", nil)
    b:SetAttribute("type3", nil)
    -- In combat, drop both cast actions inside secure code.
    b:SetAttribute("_onstate-blocked", [[
        if newstate == "1" then
            self:SetAttribute("type1", nil)
            self:SetAttribute("type2", nil)
        end
    ]])
    RegisterStateDriver(b, "blocked", "[combat] 1; 0")
    return b
end

local function SetAction(b, index, macro, mode, spell)
    b:SetAttribute("type" .. index, macro and "macro" or nil)
    b:SetAttribute("macrotext" .. index, macro)
    b["base" .. index] = macro
    b["mode" .. index] = macro and mode or nil
    b["spell" .. index] = macro and spell or nil
end

local function ClearActions(b)
    SetAction(b, 1, nil)
    SetAction(b, 2, nil)
end

-- The person is our target: cast on the target. Otherwise target them by name.
-- /cleartarget first, so a vanished player never gets the buff aimed at
-- whoever was targeted before. The line that puts your own target back is
-- added at click time (see RestoreTarget), when your target is known.
local function BuildMacro(entry, spell)
    local cast = ns.CastName(spell)
    if not cast then return nil end
    if Public(UnitGUID("target")) == entry.guid then
        return "/cast [@target,help,nodead] " .. cast, "target"
    end
    return "/cleartarget\n/targetexact " .. entry.data.name ..
        "\n/cast [@target,exists,help,nodead] " .. cast, "name"
end

-- After a by-name cast, give back the target you had before the click: your
-- previous target, or none.
local function RestoreTarget(self, index)
    local base = self["base" .. index]
    if not base then return end
    local back = Public(UnitExists("target")) == true and "\n/targetlasttarget" or "\n/cleartarget"
    self:SetAttribute("macrotext" .. index, base .. back)
end

local function PreClick(self, button, down)
    if down or InCombatLockdown() then return end
    self.fired = nil
    if button == "MiddleButton" then
        if self.canDismiss and self.guid then UI.Dismiss(self.guid) end
        return
    end
    local index = button == "RightButton" and 2 or 1
    if not self:GetAttribute("type" .. index) then return end
    local mode = self["mode" .. index]
    if mode == "target" and Public(UnitGUID("target")) ~= self.guid then
        -- Target changed since the last refresh: cancel, never redirect.
        SetAction(self, index, nil)
        UI.dirty = true
        print("|cff69ccf0Benefactor|r: " .. L["your target changed, click again."])
        return
    end
    if mode == "name" then
        ns.macroTargeted = self.guid
        RestoreTarget(self, index)
    end
    self.fired = self["spell" .. index]
end

local function PostClick(self, button, down)
    if down or not self.fired then return end
    local spell = self.fired
    self.fired = nil
    UI.MarkPending(self.guid, spell)
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
function UI.FormatTime(seconds)
    seconds = math.max(0, math.floor(seconds))
    if seconds >= 60 then return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60) end
    return seconds .. "s"
end

local function ClassColor(class)
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c then return c.r, c.g, c.b end
    return 1, 1, 1
end

-- EUI's accent color when present (skinning API first, it is documented),
-- Benefactor's blue otherwise.
function UI.AccentColor()
    local S = UI.skin
    if S and S.GetAccentColor then
        local r, g, b = S.GetAccentColor()
        if r then return r, g, b end
    end
    if EllesmereUI and EllesmereUI.ResolveActiveAccent then
        local ok, r, g, b = pcall(EllesmereUI.ResolveActiveAccent)
        if ok and r then return r, g, b end
    end
    return 0.41, 0.8, 0.94
end

-- A color setting with three choices: the player's class, a custom color,
-- or the accent color.
function UI.ModeColor(mode, custom, class)
    if mode == "accent" then return UI.AccentColor() end
    if mode == "custom" then return custom.r, custom.g, custom.b end
    return ClassColor(class)
end

local function MainTooltip(self)
    local e = self.guid and entries[self.guid]
    if not e or not GameTooltip then return end
    local d = e.data
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(d.name, ClassColor(d.class))
    GameTooltip:AddLine(string.format(L["Level %d %s"], d.level, (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[d.class]) or d.class), 0.8, 0.8, 0.8)
    if e.pending then
        GameTooltip:AddLine(L["Casting..."], 1, 0.82, 0)
    else
        local function Line(label, spell)
            local fam = ns.familyBySpell[spell]
            local left = fam and d.refresh[fam.key]
            local text = ns.DisplayName(spell)
            if left then text = text .. string.format(L[" (refresh, %s left)"], UI.FormatTime(left)) end
            GameTooltip:AddDoubleLine(label, text, 1, 1, 1, 0.5, 1, 0.5)
        end
        if self.spell1 then Line(L["Left-click"], self.spell1) end
        if self.spell2 then Line(L["Right-click"], self.spell2) end
    end
    GameTooltip:AddDoubleLine(L["Middle-click"], string.format(L["Dismiss (%d min)"], db.dismissMinutes), 1, 1, 1, 0.7, 0.7, 0.7)
    if d.pvp == "yes" then GameTooltip:AddLine(L["PvP flagged: buffing will flag you."], 1, 0.5, 0.2, true)
    elseif d.pvp == "maybe" then GameTooltip:AddLine(L["PvP status unknown."], 1, 0.5, 0.2, true) end
    if d.lowMana then GameTooltip:AddLine(L["Not enough mana."], 1, 0.3, 0.3) end
    GameTooltip:Show()
end

local function ExtraTooltip(self)
    if not GameTooltip or not self.fam then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local e = self.guid and entries[self.guid]
    local ex = e and e.data.extras[self.fam.key]
    local spell = ex and ex.spell or (ns.known[self.fam.key] and ns.known[self.fam.key][#ns.known[self.fam.key]])
    GameTooltip:SetText(spell and ns.DisplayName(spell) or self.fam.key)
    if e then
        if not ex or not ex.spell then GameTooltip:AddLine(L["Too low level for any rank."], 0.7, 0.7, 0.7)
        elseif ex.mine then GameTooltip:AddLine(L["Has your blessing."], 1, 0.82, 0)
        elseif ex.has then GameTooltip:AddLine(L["Already has it."], 0.7, 0.7, 0.7)
        else GameTooltip:AddLine(string.format(L["Left-click: cast on %s"], e.data.name), 1, 1, 1) end
    end
    GameTooltip:Show()
end

local function HideTooltip()
    if GameTooltip then GameTooltip:Hide() end
    UI.dirty = true
end

---------------------------------------------------------------------------
-- Row creation
---------------------------------------------------------------------------
local function AddIcon(b, size)
    b.iconBg = b:CreateTexture(nil, "BACKGROUND")
    b.iconBg:SetColorTexture(0, 0, 0, 1)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(size, size)
    b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.iconBg:SetPoint("TOPLEFT", b.icon, "TOPLEFT", -1, 1)
    b.iconBg:SetPoint("BOTTOMRIGHT", b.icon, "BOTTOMRIGHT", 1, -1)
end

-- Change only the size, keeping the font face (Blizzard's, or EUI's when
-- its skin applied one) and outline.
local function SetFontSize(fs, size)
    local face, _, flags = fs:GetFont()
    if face then fs:SetFont(face, size, flags) end
end

-- Background and border around the whole list.
local frameStyle

function UI.ApplyFrameStyle()
    if not container then return end
    local st = frameStyle
    if not st then
        st = {}
        st.bg = container:CreateTexture(nil, "BACKGROUND", nil, -8)
        st.bg:SetAllPoints()
        st.edges = {}
        for i = 1, 4 do st.edges[i] = container:CreateTexture(nil, "BORDER") end
        frameStyle = st
    end
    local bg = db.bgColor
    st.bg:SetColorTexture(bg.r, bg.g, bg.b, db.bgOpacity / 100)
    st.bg:SetShown(db.bgOpacity > 0)
    local size, bc = db.borderSize, db.borderColor
    local e = st.edges
    for i = 1, 4 do
        e[i]:SetColorTexture(bc.r, bc.g, bc.b, bc.a or 1)
        e[i]:ClearAllPoints()
        e[i]:SetShown(size > 0)
    end
    if size > 0 then
        e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT"); e[1]:SetHeight(size)
        e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT"); e[2]:SetHeight(size)
        e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT"); e[3]:SetWidth(size)
        e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT"); e[4]:SetWidth(size)
    end
end

-- Place the icon, badge and text inside a main button for the current
-- display options (icon on/off and size, spell line on/off).
function UI.LayoutMain(main)
    main:SetSize(MainWidth(), RowHeight())
    local x0 = 2
    local labelW = NameColumn() - 4
    if db.showIcon then
        main.icon:SetSize(IconSize(), IconSize())
        main.icon:Show(); main.iconBg:Show()
        x0 = IconSize() + 6
        local b = math.max(8, math.floor(IconSize() * 0.45))
        main.badge:SetSize(b, b)
        main.badge:ClearAllPoints()
        main.badge:SetPoint("BOTTOMRIGHT", main.icon, "BOTTOMRIGHT", 3, -3)
    else
        main.icon:Hide(); main.iconBg:Hide()
        -- No icon to sit on: the badge goes at the right end of the name.
        main.badge:SetSize(BadgeTextSize(), BadgeTextSize())
        main.badge:ClearAllPoints()
        main.badge:SetPoint("RIGHT", main, "RIGHT", -2, 0)
        labelW = labelW - BadgeTextSize() - 4
    end
    SetFontSize(main.label, NameSize())
    SetFontSize(main.sub, SubSize())
    main.label:ClearAllPoints()
    main.sub:ClearAllPoints()
    main.label:SetWidth(labelW)
    main.sub:SetWidth(labelW)
    if db.showSpellText then
        local half = math.floor((NameSize() + SubSize() + 1) / 2)
        main.label:SetPoint("LEFT", main, "LEFT", x0, half - math.floor(NameSize() / 2))
        main.sub:SetPoint("LEFT", main, "LEFT", x0, math.floor(SubSize() / 2) - half)
        main.sub:Show()
    else
        main.label:SetPoint("LEFT", main, "LEFT", x0, 0)
        main.sub:Hide()
    end
end

local function CreateRow(i)
    local row = { extras = {} }
    local main = SecureButton("BenefactorRow" .. i, container)
    AddIcon(main, IconSize())
    local hl = main:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)

    main.badge = main:CreateTexture(nil, "OVERLAY")
    main.badge:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    main.badgeBg = main:CreateTexture(nil, "ARTWORK", nil, 7)
    main.badgeBg:SetColorTexture(0, 0, 0, 1)
    main.badgeBg:SetPoint("TOPLEFT", main.badge, "TOPLEFT", -1, 1)
    main.badgeBg:SetPoint("BOTTOMRIGHT", main.badge, "BOTTOMRIGHT", 1, -1)

    main.label = main:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    main.label:SetJustifyH("LEFT")
    main.label:SetWordWrap(false)
    main.sub = main:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    main.sub:SetJustifyH("LEFT")
    main.sub:SetWordWrap(false)
    UI.LayoutMain(main)

    main:SetScript("PreClick", PreClick)
    main:SetScript("PostClick", PostClick)
    main:SetScript("OnEnter", MainTooltip)
    main:SetScript("OnLeave", HideTooltip)
    main.canDismiss = true
    main:Hide()
    StyleIcon(main)
    StyleFont(main.label)
    StyleFont(main.sub)
    UI.LayoutMain(main)  -- again after the skin font, to keep the scaled size
    row.main = main
    rows[i] = row
    return row
end

local function GetExtra(row, i, j)
    local b = row.extras[j]
    if b then return b end
    b = SecureButton("BenefactorRow" .. i .. "Extra" .. j, container)
    b:SetSize(ExtraSize(), ExtraSize())
    AddIcon(b, ExtraSize())
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(b.icon)
    hl:SetColorTexture(1, 1, 1, 0.2)
    b.mineBorder = b:CreateTexture(nil, "OVERLAY")
    b.mineBorder:SetPoint("TOPLEFT", b.icon, "TOPLEFT", -2, 2)
    b.mineBorder:SetPoint("BOTTOMRIGHT", b.icon, "BOTTOMRIGHT", 2, -2)
    b.mineBorder:SetColorTexture(1, 0.82, 0, 0.6)
    b.mineBorder:SetDrawLayer("BACKGROUND", 1)
    b:SetScript("PreClick", PreClick)
    b:SetScript("PostClick", PostClick)
    b:SetScript("OnEnter", ExtraTooltip)
    b:SetScript("OnLeave", HideTooltip)
    b:Hide()
    StyleIcon(b)
    row.extras[j] = b
    return b
end

function UI.EnsurePool(n)
    if InCombatLockdown() then UI.poolPending = true; return end
    for i = #rows + 1, n do CreateRow(i) end
    UI.poolPending = nil
end

-- Re-apply sizes after a setting change.
function UI.Resize()
    if InCombatLockdown() then return end
    for _, row in ipairs(rows) do
        UI.LayoutMain(row.main)
        for _, b in ipairs(row.extras) do
            b:SetSize(ExtraSize(), ExtraSize())
            b.icon:SetSize(ExtraSize(), ExtraSize())
        end
    end
    SizeAnchor()
    UI.ApplyFrameStyle()
    UI.dirty = true
end

---------------------------------------------------------------------------
-- Filling a row
---------------------------------------------------------------------------
-- Per-row bar and border, drawn on the list frame behind each row (the
-- damage meter look): class-colored or a custom color.
local function RowDeco(row)
    if row.deco then return row.deco end
    local deco = { edges = {} }
    deco.bg = container:CreateTexture(nil, "BACKGROUND", nil, -6)
    for k = 1, 4 do deco.edges[k] = container:CreateTexture(nil, "BACKGROUND", nil, -5) end
    row.deco = deco
    return deco
end

local function HideDeco(row)
    if not row.deco then return end
    row.deco.bg:Hide()
    for _, e in ipairs(row.deco.edges) do e:Hide() end
end

local function ShowDeco(row, y, class)
    local deco = RowDeco(row)
    local w, h = RowWidth(), RowHeight()
    local x = Pad()
    deco.bg:ClearAllPoints()
    deco.bg:SetPoint("TOPLEFT", container, "TOPLEFT", x, y)
    deco.bg:SetSize(w, h)
    if db.rowBgOpacity > 0 then
        local r, g, b = UI.ModeColor(db.rowBgMode, db.rowBgColor, class)
        deco.bg:SetColorTexture(r, g, b, db.rowBgOpacity / 100)
        deco.bg:Show()
    else
        deco.bg:Hide()
    end
    local size, c = db.rowBorderSize, db.rowBorderColor
    local e = deco.edges
    for k = 1, 4 do
        e[k]:ClearAllPoints()
        e[k]:SetColorTexture(c.r, c.g, c.b, c.a or 1)
        e[k]:SetShown(size > 0)
    end
    if size > 0 then
        local bg = deco.bg
        e[1]:SetPoint("TOPLEFT", bg, "TOPLEFT"); e[1]:SetPoint("TOPRIGHT", bg, "TOPRIGHT"); e[1]:SetHeight(size)
        e[2]:SetPoint("BOTTOMLEFT", bg, "BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT"); e[2]:SetHeight(size)
        e[3]:SetPoint("TOPLEFT", bg, "TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT", bg, "BOTTOMLEFT"); e[3]:SetWidth(size)
        e[4]:SetPoint("TOPRIGHT", bg, "TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT"); e[4]:SetWidth(size)
    end
end

local function HideRow(row)
    HideDeco(row)
    local main = row.main
    ClearActions(main)
    main.guid = nil
    main:Hide()
    for _, b in ipairs(row.extras) do
        ClearActions(b)
        b.guid = nil
        b:Hide()
    end
end

-- The name line and the spell line of a row. With forMeasure, the refresh
-- timer is a fixed "0:00" so the column doesn't twitch as seconds tick.
RowTexts = function(entry, forMeasure)
    local d = entry.data
    local tag = ""
    if d.pvp == "yes" then tag = " |cffff8030[PvP]|r" elseif d.pvp == "maybe" then tag = " |cffff8030[PvP?]|r" end
    if entry.pending then return d.name .. tag, L["Casting..."] end
    local sub = ns.DisplayName(d.left.spell)
    local left = d.refresh[d.left.key]
    if left then sub = sub .. " |cffffd100" .. (forMeasure and "0:00" or UI.FormatTime(left)) .. "|r" end
    return d.name .. tag, sub
end

local function ApplyRow(i, entry)
    local row = rows[i]
    if not row then return end
    local y = -Pad() - (i - 1) * (RowHeight() + Gap())
    if not entry then HideRow(row); return end

    local d = entry.data
    ShowDeco(row, y, d.class)
    local main = row.main
    main:ClearAllPoints()
    main:SetPoint("TOPLEFT", container, "TOPLEFT", Pad(), y)
    main.guid = entry.guid

    main.icon:SetTexture(ns.SpellIcon(d.left.spell))
    main.icon:SetDesaturated(entry.pending ~= nil)
    if d.lowMana then main.icon:SetVertexColor(1, 0.35, 0.35) else main.icon:SetVertexColor(1, 1, 1) end

    if d.right and d.right.key ~= d.left.key and not entry.pending then
        main.badge:SetTexture(ns.SpellIcon(d.right.spell))
        main.badge:Show(); main.badgeBg:Show()
    else
        main.badge:Hide(); main.badgeBg:Hide()
    end

    local nameText, subText = RowTexts(entry)
    main.label:SetText(nameText)
    main.label:SetTextColor(UI.ModeColor(db.nameColorMode, db.nameColor, d.class))
    main.sub:SetText(subText)
    main:SetAlpha(entry.pending and 0.6 or 1)

    if entry.pending or entry.test then
        ClearActions(main)
    else
        local macro, mode = BuildMacro(entry, d.left.spell)
        SetAction(main, 1, macro, mode, d.left.spell)
        if d.right then
            local macro, mode = BuildMacro(entry, d.right.spell)
            SetAction(main, 2, macro, mode, d.right.spell)
        else
            SetAction(main, 2, nil)
        end
    end
    main:Show()

    -- Other buffs: fixed slots in data order, dimmed when not castable.
    local x = Pad() + MainWidth() + 6
    local others = db.extras and ns.OtherFamiliesFor(d) or {}
    local count = #others
    for j = 1, math.max(count, #row.extras) do
        local fam = j <= count and others[j]
        if fam then
            local b = GetExtra(row, i, j)
            local ex = d.extras[fam.key]
            b.fam, b.guid = fam, entry.guid
            b:ClearAllPoints()
            b:SetPoint("LEFT", container, "TOPLEFT", x + (j - 1) * (ExtraSize() + 2), y - RowHeight() / 2)
            local learned = ns.known[fam.key]
            local spell = ex and ex.spell or learned[#learned]
            b.icon:SetTexture(ns.SpellIcon(spell))
            local castable = ex and ex.spell and not ex.has and not entry.pending
            b.icon:SetDesaturated(not castable)
            b.icon:SetAlpha(castable and 1 or 0.35)
            if ex and ex.mine then b.mineBorder:Show() else b.mineBorder:Hide() end
            if castable and not entry.test then
                local macro, mode = BuildMacro(entry, ex.spell)
                SetAction(b, 1, macro, mode, ex.spell)
            else
                ClearActions(b)
            end
            SetAction(b, 2, nil)
            b:Show()
        elseif row.extras[j] then
            ClearActions(row.extras[j])
            row.extras[j]:Hide()
        end
    end
end

---------------------------------------------------------------------------
-- Scanning
---------------------------------------------------------------------------
function UI.TrackPlate(event, unit)
    unit = Public(unit)
    if type(unit) ~= "string" or not unit:match("^nameplate%d+$") then return end
    plateUnits[unit] = event == "NAME_PLATE_UNIT_ADDED" or nil
    UI.dirty = true
end

function UI.ResetPlates() plateUnits = {} end

function UI.IsTrackedUnit(unit)
    return unit == "target" or (unit and plateUnits[unit]) or false
end

local function NameplateUnits()
    local units, seen = {}, {}
    local function add(u) if u and not seen[u] then seen[u] = true; units[#units + 1] = u end end
    for u in pairs(plateUnits) do add(u) end
    if C_NamePlate and C_NamePlate.GetNamePlates then
        for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
            if not (plate.IsForbidden and plate:IsForbidden()) then
                local u = (plate.GetUnit and Public(plate:GetUnit())) or Public(plate.namePlateUnitToken)
                    or (plate.UnitFrame and Public(plate.UnitFrame.unit))
                add(u)
            end
        end
    end
    return units
end

local function GroupGUIDs()
    local set = {}
    local function add(u) local g = Public(UnitGUID(u)); if g then set[g] = true end end
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do add("raid" .. i) end
    else
        for i = 1, GetNumSubgroupMembers() do add("party" .. i) end
    end
    return set
end

-- A dismissed person stays hidden unless a primary buff goes missing that
-- was not missing when they were dismissed.
local function StillDismissed(guid, data, now)
    local d = dismissed[guid]
    if not d then return false end
    if now >= d.expires then dismissed[guid] = nil; return false end
    for key in pairs(data.missing) do
        local fam = ns.familyByKey[key]
        if fam.role == "primary" and not d.missing[key] then
            dismissed[guid] = nil
            return false
        end
    end
    return true
end

---------------------------------------------------------------------------
-- Test mode: sample rows to set up size, style and position. Clicks on them
-- do nothing. On while toggled, while the list is unlocked, and during
-- EllesmereUI's Unlock Mode. Never saved.
---------------------------------------------------------------------------
local TEST_NAMES = { "Aldric", "Brynn", "Corwin", "Daelia", "Eamon", "Fenna", "Garrick", "Hale", "Isolde", "Jory" }
local TEST_CLASSES = { "WARRIOR", "MAGE", "ROGUE", "PRIEST", "HUNTER", "DRUID", "WARLOCK", "PALADIN", "SHAMAN" }
local testBuiltFor  -- true while the sample rows are in place

function UI.TestActive()
    return UI.testMode or UI.unlocked or (EllesmereUI and EllesmereUI._unlockActive) or false
end

function UI.SetTestMode(on)
    UI.testMode = on and true or nil
    UI.dirty = true
end

local function TestData(i, now)
    local class = TEST_CLASSES[(i - 1) % #TEST_CLASSES + 1]
    local name = TEST_NAMES[(i - 1) % #TEST_NAMES + 1]
    if i > #TEST_NAMES then name = name .. " " .. math.ceil(i / #TEST_NAMES) end
    local _, myClass = UnitClass("player")
    local order = {}
    if myClass == "PALADIN" then
        for _, key in ipairs(ns.BLESSING_ORDER[class] or ns.BLESSING_ORDER.DEFAULT) do order[#order + 1] = key end
    end
    for _, fam in ipairs(ns.knownList) do
        if fam.role == "primary" then order[#order + 1] = fam.key end
    end
    local left, right
    for _, key in ipairs(order) do
        if ns.known[key] then local ids = ns.known[key]; left = { key = key, spell = ids[#ids] }; break end
    end
    for _, fam in ipairs(ns.knownList) do
        if ns.BuffMode(fam.key) == "right" then local ids = ns.known[fam.key]; right = { key = fam.key, spell = ids[#ids] }; break end
    end
    left = left or right
    if not left then return nil end
    local extras, j = {}, 0
    for _, fam in ipairs(ns.knownList) do
        j = j + 1
        local ids = ns.known[fam.key]
        -- Every third button dimmed, to preview both looks.
        extras[fam.key] = { spell = ids[#ids], has = (i + j) % 3 == 0, mine = false }
    end
    local refresh = {}
    if i == 2 then refresh[left.key] = 150 end
    return {
        guid = "Test-" .. i, name = name, class = class, level = 60,
        left = left, right = right, extras = extras, missing = { [left.key] = left.spell },
        refresh = refresh, pvp = (i == 3 and not db.hidePvP) and "yes" or false, lowMana = false,
    }
end

-- Rebuilt every scan so setting changes show at once; rows keep their order.
local function BuildTest(now)
    if not testBuiltFor then entries = {} end
    testBuiltFor = true
    local keep = {}
    for i = 1, db.max do
        local data = TestData(i, now)
        if data then
            local e = entries[data.guid] or { guid = data.guid, firstSeen = i, test = true }
            e.data, e.lastNeed = data, now
            entries[data.guid] = e
            keep[data.guid] = true
        end
    end
    for guid in pairs(entries) do
        if not keep[guid] then entries[guid] = nil end
    end
end

function UI.Scan()
    local now = GetTime()
    if UI.TestActive() then
        BuildTest(now)
        return
    end
    if testBuiltFor then
        -- Leaving test mode: drop the sample rows, real ones come back on this scan.
        entries, testBuiltFor = {}, nil
    end
    local group = GroupGUIDs()
    local seen = {}
    UI.lastScan = {}
    for _, unit in ipairs(NameplateUnits()) do
        local guid = Public(UnitGUID(unit))
        if guid and not seen[guid] then
            seen[guid] = true
            local status, data, reason = ns.Evaluate(unit, group, db)
            UI.lastScan[#UI.lastScan + 1] = { unit = unit, status = status, reason = reason, data = data }
            local e = entries[guid]
            if status == "need" then
                if StillDismissed(guid, data, now) then
                    entries[guid] = nil
                else
                    if not e then
                        e = { guid = guid, firstSeen = now }
                        entries[guid] = e
                    end
                    -- The pending cast landed: its family is now covered.
                    if e.pending then
                        local fam = ns.familyBySpell[e.pending.spell]
                        local ex = fam and data.extras[fam.key]
                        if ex and ex.has then e.pending = nil end
                    end
                    e.data, e.unit, e.lastNeed, e.unknownSince = data, unit, now, nil
                end
            elseif status == "done" then
                entries[guid] = nil
            elseif status == "unknown" and e then
                e.unknownSince = e.unknownSince or now
            end
        end
    end
    for guid, e in pairs(entries) do
        if e.pending and now - e.pending.time > PENDING_TIMEOUT then e.pending = nil end
        if e.lastNeed < now then
            local hold = (now - e.lastNeed <= GRACE) or (e.unknownSince and now - e.lastNeed <= UNKNOWN_GRACE)
            if not hold then entries[guid] = nil end
        end
    end
end

---------------------------------------------------------------------------
-- Layout: order, cap, and the hover freeze.
---------------------------------------------------------------------------
local function Ordered()
    local list = {}
    for _, e in pairs(entries) do list[#list + 1] = e end
    table.sort(list, function(a, b)
        if a.firstSeen == b.firstSeen then return a.guid < b.guid end
        return a.firstSeen < b.firstSeen
    end)
    -- Your own target goes first, unless Benefactor targeted them itself.
    local tg = Public(UnitGUID("target"))
    if tg and tg ~= ns.macroTargeted and entries[tg] then
        for i, e in ipairs(list) do
            if e.guid == tg then table.remove(list, i); table.insert(list, 1, e); break end
        end
    end
    return list
end

local function SetVisibility(driver)
    if driver ~= visibilityDriver then
        RegisterStateDriver(container, "visibility", driver)
        visibilityDriver = driver
    end
end

local measurer
-- Width of the name column and number of other buff buttons for the rows
-- about to be shown. Returns true when either changed.
function UI.MeasureColumns()
    if not measurer then
        measurer = UIParent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        measurer:Hide()
    end
    local face = rows[1] and rows[1].main.label:GetFont()
    local function Width(text, size)
        if face then measurer:SetFont(face, size, "") end
        measurer:SetText(text)
        return (measurer.GetUnboundedStringWidth and measurer:GetUnboundedStringWidth()) or measurer:GetStringWidth() or 0
    end
    local widest, extras, any = 0, 0, false
    for i = 1, #slots do
        local e = slots[i] and entries[slots[i]]
        if e then
            any = true
            local nameText, subText = RowTexts(e, true)
            widest = math.max(widest, Width(nameText, NameSize()))
            if db.showSpellText then widest = math.max(widest, Width(subText, SubSize())) end
            if db.extras then extras = math.max(extras, #ns.OtherFamiliesFor(e.data)) end
        end
    end
    if not any then return false end
    local w = widest + 8
    if not db.showIcon then w = w + BadgeTextSize() + 4 end
    -- Steps of 8 px, so small differences between names don't resize it.
    w = math.min(NameWidth(), math.max(40, math.ceil(w / 8) * 8))
    local changed = w ~= nameColumn or extras ~= extrasShown
    nameColumn, extrasShown = w, extras
    return changed
end

function UI.Layout()
    if InCombatLockdown() then return end
    local ordered = Ordered()
    local cap = db.max
    local frozen = container:IsVisible() and container:IsMouseOver()
    local newSlots = {}
    if frozen then
        -- Keep everyone where they are; gaps stay as placeholders; newcomers
        -- only go after the last occupied slot.
        local placed = {}
        for i, guid in ipairs(slots) do
            if guid and entries[guid] then newSlots[i] = guid; placed[guid] = true
            else newSlots[i] = false end
        end
        for _, e in ipairs(ordered) do
            if #newSlots >= cap then break end
            if not placed[e.guid] then newSlots[#newSlots + 1] = e.guid; placed[e.guid] = true end
        end
    else
        for i = 1, math.min(cap, #ordered) do newSlots[i] = ordered[i].guid end
    end
    slots = newSlots
    UI.EnsurePool(math.max(cap, #slots))
    -- Fit the width to what is shown. Frozen while the cursor is on the list,
    -- so nothing moves under it.
    if not frozen and UI.MeasureColumns() then
        for _, row in ipairs(rows) do UI.LayoutMain(row.main) end
    end
    for i = 1, #rows do
        local guid = slots[i]
        ApplyRow(i, guid and entries[guid] or nil)
    end
    container:SetSize(FrameWidth(), ListHeight(#slots))
    SetVisibility(#slots > 0 and "[combat] hide; show" or "hide")
    UI.UpdateNext()
end

---------------------------------------------------------------------------
-- Pending, dismiss, next
---------------------------------------------------------------------------
function UI.MarkPending(guid, spell)
    local e = guid and entries[guid]
    if not e then return end
    e.pending = { spell = spell, time = GetTime() }
    UI.Layout()
end

function UI.ClearRecentPending()
    local now = GetTime()
    for _, e in pairs(entries) do
        if e.pending and now - e.pending.time < 2 then e.pending = nil end
    end
    UI.dirty = true
end

function UI.ClearAllPending()
    for _, e in pairs(entries) do e.pending = nil end
end

function UI.Dismiss(guid)
    local e = entries[guid]
    if not e or e.test then return end
    local missing = {}
    for key in pairs(e.data.missing) do missing[key] = true end
    dismissed[guid] = { expires = GetTime() + db.dismissMinutes * 60, missing = missing }
    entries[guid] = nil
    if GameTooltip then GameTooltip:Hide() end
    UI.Layout()
end

function UI.ClearDismissed()
    dismissed = {}
    UI.dirty = true
end

function UI.UpdateNext()
    if not nextButton or InCombatLockdown() then return end
    for i = 1, #slots do
        local e = slots[i] and entries[slots[i]]
        if e and not e.pending and not e.test then
            local macro, mode = BuildMacro(e, e.data.left.spell)
            nextButton.guid = e.guid
            SetAction(nextButton, 1, macro, mode, e.data.left.spell)
            return
        end
    end
    nextButton.guid = nil
    ClearActions(nextButton)
end

---------------------------------------------------------------------------
-- Nameplate guidance (read-only: Benefactor never changes these settings)
---------------------------------------------------------------------------
local function GetCVarSafe(name)
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    if not get then return nil end
    local ok, v = pcall(get, name)
    if ok then return Public(v) end
end

function UI.FriendlyPlatesOn()
    local any, on = false, false
    for _, name in ipairs({ "nameplateShowFriends", "nameplateShowFriendlyPlayers" }) do
        local v = GetCVarSafe(name)
        if v ~= nil then
            any = true
            if tostring(v) == "1" then on = true end
        end
    end
    return (not any) or on
end

local function NoticeText()
    if #ns.knownList == 0 then return nil end  -- nothing to cast, say nothing
    if UI.FriendlyPlatesOn() then return nil end
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUINameplates")
    if loaded then
        return L["Benefactor needs friendly nameplates. Turn them on in EllesmereUI's Nameplates settings; Name Only mode keeps them to just names."]
    elseif GetCVarSafe("nameplateShowOnlyNames") ~= nil then
        return L["Benefactor needs friendly nameplates. Turn on friendly player nameplates in the game's options. For names only, type /console nameplateShowOnlyNames 1"]
    end
    return L["Benefactor needs friendly nameplates. Turn on friendly player nameplates in the game's options; your nameplate addon may have a names-only mode."]
end

function UI.UpdateNotice()
    local text = (not InCombatLockdown() and db.notice ~= false and not UI.TestActive() and not UI.HiddenHere()) and NoticeText()
    if text then
        notice.text:SetText(text)
        notice:SetHeight(notice.text:GetStringHeight() + 12)
        notice:Show()
    else
        notice:Hide()
    end
end

---------------------------------------------------------------------------
-- Moving
---------------------------------------------------------------------------
local function SavePosition()
    local l, t = anchor:GetLeft(), anchor:GetTop()
    if l and t then db.pos = { point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = l, y = t } end
    UI.ApplyPosition()
end

function UI.SetUnlocked(on)
    if InCombatLockdown() then return end
    UI.unlocked = on
    if on then
        mover:SetSize(anchor:GetWidth(), anchor:GetHeight())
        mover:Show()
    else
        mover:Hide()
    end
end

function UI.ResetPosition()
    db.pos = nil
    UI.ApplyPosition()
end

function UI.RegisterUnlock()
    if not (EllesmereUI and EllesmereUI.RegisterUnlockElements) then return end
    local elem = {
        key = "Benefactor_List",
        label = "Benefactor",
        group = "Benefactor",
        order = 900,
        noResize = true,
        noAnchorTarget = true,
        getFrame = function() return anchor end,
        getSize = function() return anchor:GetWidth(), anchor:GetHeight() end,
        savePos = function(_, point, relPoint, x, y)
            db.pos = { point = point, relPoint = relPoint, x = x, y = y }
            if not EllesmereUI._unlockActive then UI.ApplyPosition() end
        end,
        loadPos = function() return db.pos end,
        clearPos = function() db.pos = nil end,
        applyPos = function() UI.ApplyPosition() end,
    }
    -- "Element Options" in the mover's cog menu opens Benefactor's Display
    -- page at the List section (EUI plugin API 7). The module key only exists
    -- once Benefactor's settings page is registered with EUI.
    local moduleKey = EllesmereUI.GetPluginModuleKey and EllesmereUI.GetPluginModuleKey("Benefactor", "General")
    if type(moduleKey) == "string" then
        elem.elementOptions = { module = moduleKey, page = "Display", sectionName = L["List"]:upper() }
    end
    if EllesmereUI.MakeUnlockElement then elem = EllesmereUI.MakeUnlockElement(elem) end
    local ok, err = pcall(EllesmereUI.RegisterUnlockElements, EllesmereUI, { elem })
    UI.euiUnlock = ok
    if not ok and db.debug then print("Benefactor: Unlock Mode registration failed: " .. tostring(err)) end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
function UI.Init(database)
    db = database

    anchor = CreateFrame("Frame", "BenefactorAnchor", UIParent)
    anchor:SetMovable(true)
    anchor:SetClampedToScreen(true)
    SizeAnchor()
    UI.ApplyPosition()

    container = CreateFrame("Frame", "BenefactorList", UIParent, "SecureHandlerStateTemplate")
    container:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
    container:SetSize(FrameWidth(), ListHeight(1))
    UI.ApplyFrameStyle()
    SetVisibility("hide")

    mover = CreateFrame("Frame", "BenefactorMover", UIParent)
    mover:SetPoint("TOPLEFT", anchor, "TOPLEFT")
    mover:SetFrameStrata("DIALOG")
    mover:EnableMouse(true)
    mover:RegisterForDrag("LeftButton")
    local bg = mover:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.41, 0.8, 0.94, 0.25)
    mover.text = mover:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    mover.text:SetPoint("CENTER")
    mover.text:SetText(L["Benefactor: drag to move, /bnf lock when done"])
    mover:SetScript("OnDragStart", function() if not InCombatLockdown() then anchor:StartMoving() end end)
    mover:SetScript("OnDragStop", function() anchor:StopMovingOrSizing(); SavePosition() end)
    mover:Hide()

    notice = CreateFrame("Frame", "BenefactorNotice", UIParent)
    notice:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
    notice:SetWidth(260)
    local nbg = notice:CreateTexture(nil, "BACKGROUND")
    nbg:SetAllPoints()
    nbg:SetColorTexture(0, 0, 0, 0.6)
    notice.text = notice:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    notice.text:SetPoint("TOPLEFT", 6, -6)
    notice.text:SetWidth(248)
    notice.text:SetJustifyH("LEFT")
    notice:Hide()

    nextButton = SecureButton("BenefactorNextButton", UIParent)
    nextButton:SetSize(1, 1)
    nextButton:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -10, 10)
    nextButton:EnableMouse(false)
    nextButton:SetScript("PreClick", PreClick)
    nextButton:SetScript("PostClick", PostClick)

    UI.EnsurePool(db.max)
    StyleFont(mover.text)
    StyleFont(notice.text)
end

-- The six capitals, by map ID (the same ones EllesmereUI's Forever code uses).
-- Their districts and Stormwind's harbor are part of the same map.
local CAPITALS = {
    [1453] = true, -- Stormwind City
    [1455] = true, -- Ironforge
    [1457] = true, -- Darnassus
    [1454] = true, -- Orgrimmar
    [1456] = true, -- Thunder Bluff
    [1458] = true, -- Undercity
}

function UI.InCapital()
    if not (C_Map and C_Map.GetBestMapForUnit) then return false end
    local id = Public(C_Map.GetBestMapForUnit("player"))
    return id ~= nil and CAPITALS[id] == true
end

-- Hidden by the "Hide in capital cities" option (never while testing or
-- moving the list, so it can be set up in a city).
function UI.HiddenHere()
    return db.hideInCapitals and not UI.TestActive() and UI.InCapital()
end

function UI.Refresh()
    if InCombatLockdown() then return end
    if UI.poolPending then UI.EnsurePool(db.max) end
    if UI.HiddenHere() then
        -- No scanning in the city: the list empties and hides, and the
        -- "buff next" key has no one to cast on.
        entries = {}
        UI.Layout()
        UI.UpdateNotice()
        UI.dirty = false
        return
    end
    UI.Scan()
    UI.Layout()
    UI.UpdateNotice()
    UI.dirty = false
end

function UI.Entries() return entries end
function UI.Slots() return slots end
