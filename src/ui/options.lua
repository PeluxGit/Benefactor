local ADDON, ns = ...
local L = ns.L

local Options = {}
ns.Options = Options

---------------------------------------------------------------------------
-- One description of every option, drawn either by EllesmereUI's widgets
-- (as a plugin page) or by Benefactor's own window when EUI is not installed.
-- Pages are lists of sections and two-column rows:
--   { header = "TEXT" }
--   { left = item, right = item }      right is optional
-- Item types: toggle | slider | choice | button
--   more = { title, items, get(key), set(key, v), disabled }: extra choices
--          behind EUI's three-dots button beside the setting
--   swatch = { tooltip, get() -> r, g, b, set(r, g, b), disabled }: a color
--          square beside the setting
--   disabled()      greys the control out (EUI and own window)
--   standaloneOnly  only in Benefactor's own window (EUI has Unlock Mode)
--   noCeiling       own window has no upper limit (EUI's slider needs a max)
---------------------------------------------------------------------------
local function DB() return ns.db end

local function Changed(layout)
    if layout then ns.UI.Resize() end
    ns.UI.dirty = true
    -- Re-read EUI's widgets so greyed-out states follow the change.
    if Options.euiRegistered and EllesmereUI.RefreshPage then pcall(EllesmereUI.RefreshPage, EllesmereUI) end
    if Options.RefreshWindow then Options.RefreshWindow() end
end

local function Toggle(key, text, tooltip, layout)
    return { type = "toggle", text = text, tooltip = tooltip,
        get = function() return DB()[key] and true or false end,
        set = function(v) DB()[key] = v and true or false; Changed(layout) end }
end

local function Slider(key, text, min, max, step, tooltip, layout, noCeiling)
    return { type = "slider", text = text, tooltip = tooltip, min = min, max = max, step = step, noCeiling = noCeiling,
        get = function() return DB()[key] end,
        set = function(v)
            v = math.max(min, math.floor(v / step + 0.5) * step)
            DB()[key] = v
            if key == "max" then ns.UI.EnsurePool(v) end
            Changed(layout)
        end }
end

local function Off(key) return function() return not DB()[key] end end

-- A color swatch beside a setting (EUI's inline swatches).
-- A color with three choices (EUI's Class / Custom / Accent boxes).
local function ColorMode(text, modeKey, colorKey, tooltip, disabled, disabledTip)
    return { type = "colorMode", text = text, tooltip = tooltip, disabled = disabled, disabledTooltip = disabledTip,
        getMode = function() return DB()[modeKey] end,
        setMode = function(m) DB()[modeKey] = m; Changed(false) end,
        getColor = function() local c = DB()[colorKey]; return c.r, c.g, c.b end,
        setColor = function(r, g, b)
            local c = DB()[colorKey]
            c.r, c.g, c.b = r, g, b
            DB()[modeKey] = "custom"
            Changed(false)
        end }
end

-- disabledTip: why it is greyed out, as a full sentence (may be a function).
local function WithSwatch(item, key, tooltip, disabled, disabledTip)
    item.swatch = { tooltip = tooltip, disabled = disabled, disabledTip = disabledTip,
        get = function() local c = DB()[key]; return c.r, c.g, c.b end,
        set = function(r, g, b)
            local c = DB()[key]
            c.r, c.g, c.b = r, g, b
            ns.UI.ApplyFrameStyle()
            ns.UI.dirty = true
        end }
    return item
end

local MODE_TEXT = { right = L["Right-click"], other = L["Other buffs"], off = L["Off"] }

-- One setting per non-primary buff your class knows: right-click, an other
-- buff button, or off. A buff is never in two places.
local function BuffItems()
    local items = {}
    for _, fam in ipairs(ns.knownList) do
        if fam.role ~= "primary" then
            local ids = ns.known[fam.key]
            local info = ns.SpellInfo(ids[#ids])
            local order = fam.role == "secondary" and { "right", "other", "off" } or { "other", "off" }
            local values = {}
            for _, k in ipairs(order) do values[k] = MODE_TEXT[k] end
            local tip
            if fam.blessing and fam.role == "secondary" then
                tip = L["On right-click, it is offered only to players without a blessing from you, instead of your main blessing."]
            elseif fam.role == "extra" then
                tip = L["Never cast automatically: it can hurt or get in the way of the player who receives it."]
            end
            items[#items + 1] = { type = "choice", text = info and info.name or fam.key, tooltip = tip,
                values = values, order = order,
                get = function() return ns.BuffMode(fam.key) end,
                set = function(v) ns.SetBuffMode(fam.key, v); Changed(true) end }
        end
    end
    return items
end

local function EmoteItems()
    local items = {}
    for _, token in ipairs(ns.THANK_EMOTES) do items[#items + 1] = { key = token, label = "/" .. token:lower() } end
    return items
end

Options.PAGES = { "General", "Buffs", "Display" }

function Options.Rows(page)
    if page == "General" then
        return {
            { header = L["Behavior"] },
            { left = Toggle("hidePvP", L["Hide PvP-flagged players"], L["Buffing a flagged player flags you. Ignored while you are flagged yourself."]),
              right = Slider("dismissMinutes", L["Dismiss duration (minutes)"], 1, 60, 1, L["How long a middle-click dismiss lasts. A player comes back sooner if they lose one of your main buffs."]) },
            { left = Toggle("hideInCombat", L["Hide players in combat"], L["Buffing a player who is fighting puts you in combat with their enemies. They show up again once their fight ends."]),
              right = { type = "button", text = L["Clear dismissed players"], func = function() ns.UI.ClearDismissed() end } },
            { left = Toggle("skipOwnClass", L["Skip players of your class"], L["They can cast your buffs themselves. Still listed when you can give a higher rank than they can have at their level. Talent buffs like Divine Spirit and Kings are always offered."]),
              right = Toggle("hideInCapitals", L["Hide in capital cities"], L["Hides the list in Stormwind, Ironforge, Darnassus, Orgrimmar, Thunder Bluff and Undercity. Thanking strangers still works there."]) },
            { header = L["Thanks"] },
            { left = (function()
                local t = Toggle("thank", L["Thank strangers who buff you"], L["Sends an emote at a player outside your group who buffs you. Once per player every two minutes. Use the dots to choose the emotes."])
                t.more = { title = L["Emotes"], items = EmoteItems(), disabled = Off("thank"),
                    disabledTooltip = L["Thank strangers who buff you"],
                    get = function(k) return DB().thankEmotes[k] == true end,
                    set = function(k, v) DB().thankEmotes[k] = v and true or nil end }
                return t
            end)() },
            { header = L["Position"], standaloneOnly = true },
            { standaloneOnly = true,
              left = { type = "toggle", text = L["Unlock to move"],
                  get = function() return ns.UI.unlocked == true end,
                  set = function(v) ns.UI.SetUnlocked(v) end },
              right = { type = "button", text = L["Reset position"], func = function() ns.UI.ResetPosition() end } },
            { standaloneOnly = true, left = { type = "button", text = L["Reset all settings"], func = function() ns.ResetSettings() end } },
        }
    elseif page == "Buffs" then
        local rows = {}
        local buffs = BuffItems()
        if #buffs > 0 then
            rows[#rows + 1] = { header = L["Buff placement"] }
            for i = 1, #buffs, 2 do rows[#rows + 1] = { left = buffs[i], right = buffs[i + 1] } end
        end
        rows[#rows + 1] = { header = L["Refresh"] }
        rows[#rows + 1] = {
            left = Toggle("refresh", L["Refresh buffs running out"], L["Also list players whose buff is about to expire, when you can cast the same rank or higher."]),
            right = (function()
                local s = Slider("refreshMinutes", L["Minutes left on a 1-hour buff"], 1, 30, 1,
                    L["Scales with the buff's length: 5 minutes on a 1-hour buff is 2.5 minutes on a 30-minute buff and 25 seconds on a 5-minute blessing."])
                s.disabled, s.disabledTooltip = Off("refresh"), L["Refresh buffs running out"]
                return s
            end)(),
        }
        return rows
    elseif page == "Display" then
        local iconSize = Slider("iconSize", L["Main icon size"], 12, 64, 1, nil, true)
        iconSize.disabled, iconSize.disabledTooltip = Off("showIcon"), L["Show main icon"]
        local extraSize = Slider("extraSize", L["Other buff button size"], 10, 48, 1, nil, true)
        extraSize.disabled, extraSize.disabledTooltip = Off("extras"), L["Show other buffs"]
        return {
            { header = L["List"] },
            { left = { type = "button", text = L["Test Rows"],
                  buttonText = function() return ns.UI.testMode and L["Hide Test Rows"] or L["Show Test Rows"] end,
                  tooltip = L["Fills the list with sample players to set up its look and position, until you press it again or enter combat. Clicks on them do nothing. Also shown while the list is unlocked and in EllesmereUI's Unlock Mode."],
                  func = function() ns.UI.SetTestMode(not ns.UI.testMode); Changed(false) end } },
            { left = Slider("max", L["Players shown"], 1, 40, 1, L["How many players the list shows at once."], true, true),
              right = Toggle("showSpellText", L["Show spell name"], L["The spell under each player's name. Turn off for a more compact list."], true) },
            { left = Toggle("showIcon", L["Show main icon"], L["The large buff icon at the start of each row. Without it, click the name."], true),
              right = iconSize },
            { left = Toggle("extras", L["Show other buffs"], L["Buttons next to each name for the buffs set to Other buffs on the Buffs page."], true),
              right = extraSize },
            { header = L["Rows"] },
            { left = Slider("rowBgOpacity", L["Row Background"], 0, 100, 5, L["Opacity of the bar behind each row. 0 for none."], true),
              right = ColorMode(L["Row Color"], "rowBgMode", "rowBgColor", L["The bar's color: the player's class, your own color, or the accent color."],
                  function() return DB().rowBgOpacity == 0 end, L["Set Row Background above 0 to pick a color."]) },
            { left = WithSwatch(Slider("rowBorderSize", L["Row Border Size"], 0, 4, 1, L["0 for no border."], true),
                  "rowBorderColor", L["Row Border Color"],
                  function() return DB().rowBorderSize == 0 end, L["Set Row Border Size above 0 to pick a color."]),
              right = Slider("rowSpacing", L["Row Spacing"], 0, 16, 1, L["Space between rows."], true) },
            { left = ColorMode(L["Name Color"], "nameColorMode", "nameColor", L["Color of player names. With class-colored rows, a custom color like white reads better."]) },
            { header = L["Frame"] },
            { left = WithSwatch(Slider("bgOpacity", L["Background"], 0, 100, 5, L["Opacity of the list's background. 0 for none."], true),
                  "bgColor", L["Background Color"],
                  function() return DB().bgOpacity == 0 end, L["Set Background above 0 to pick a color."]),
              right = WithSwatch(Slider("borderSize", L["Border Size"], 0, 4, 1, L["0 for no border."], true),
                  "borderColor", L["Border Color"],
                  function() return DB().borderSize == 0 end, L["Set Border Size above 0 to pick a color."]) },
            { left = Slider("padding", L["Padding"], 0, 20, 1, L["Space between the border and the rows."], true) },
            { header = L["Notices"] },
            { left = Toggle("notice", L["Explain when friendly nameplates are off"], L["Benefactor finds players through friendly nameplates. It never changes your nameplate settings."]) },
        }
    end
    return {}
end

---------------------------------------------------------------------------
-- EllesmereUI plugin pages
---------------------------------------------------------------------------
local function EUICfg(item)
    if not item then return nil end
    local t = item.type
    if t == "toggle" then
        return { type = "toggle", text = item.text, tooltip = item.tooltip, disabled = item.disabled,
            disabledTooltip = item.disabledTooltip, rawTooltip = item.rawTooltip,
            getValue = item.get, setValue = item.set }
    elseif t == "slider" then
        return { type = "slider", text = item.text, tooltip = item.tooltip, disabled = item.disabled,
            disabledTooltip = item.disabledTooltip, rawTooltip = item.rawTooltip,
            min = item.min, max = item.max, step = item.step, getValue = item.get, setValue = item.set }
    elseif t == "choice" then
        return { type = "dropdown", text = item.text, tooltip = item.tooltip, disabled = item.disabled,
            values = item.values, order = item.order, getValue = item.get, setValue = item.set }
    elseif t == "colorMode" then
        local function alpha(mode)
            return function()
                if item.disabled and item.disabled() then return 0.15 end
                return item.getMode() == mode and 1 or 0.3
            end
        end
        return { type = "multiSwatch", text = item.text, tooltip = item.tooltip,
            disabled = item.disabled, disabledTooltip = item.disabledTooltip,
            rawTooltip = item.disabledTooltip and true or nil,
            swatches = {
                { tooltip = L["Class Color"], hasAlpha = false,
                  getValue = function()
                      local _, class = UnitClass("player")
                      return ns.UI.ModeColor("class", nil, class)
                  end,
                  setValue = function() end,
                  onClick = function() item.setMode("class") end,
                  refreshAlpha = alpha("class") },
                { tooltip = L["Custom Color"], hasAlpha = false,
                  getValue = item.getColor,
                  setValue = function(r, g, b) item.setColor(r, g, b) end,
                  -- First click selects Custom; once selected, a click opens the picker.
                  onClick = function(self)
                      if item.getMode() ~= "custom" then item.setMode("custom"); return end
                      if self._eabOrigClick then self._eabOrigClick(self) end
                  end,
                  refreshAlpha = alpha("custom") },
                { tooltip = L["Accent Color"], hasAlpha = false,
                  getValue = function() return ns.UI.AccentColor() end,
                  setValue = function() end,
                  onClick = function() item.setMode("accent") end,
                  refreshAlpha = alpha("accent") },
            } }
    elseif t == "button" and item.buttonText then
        return { type = "labeledButton", text = item.text, buttonText = item.buttonText, tooltip = item.tooltip, onClick = item.func }
    elseif t == "button" then
        return { type = "button", text = item.text, onClick = item.func }
    end
end

-- The vertical three dots EUI puts beside a setting ("inline cog"), holding
-- one checkbox per choice.
local function AttachCog(region, more)
    if EllesmereUI._prebuilding or not EllesmereUI.BuildInlineCog then return end
    local rows = {}
    for _, it in ipairs(more.items) do
        rows[#rows + 1] = { type = "toggle", label = it.label,
            get = function() return more.get(it.key) end,
            set = function(v) more.set(it.key, v); Changed(false) end }
    end
    EllesmereUI.BuildInlineCog(region, { title = more.title, rows = rows,
        disabled = more.disabled, disabledTooltip = more.disabledTooltip })
end

local function AttachSwatch(region, sw)
    if EllesmereUI._prebuilding or not EllesmereUI.BuildInlineSwatches then return end
    EllesmereUI.BuildInlineSwatches(region, {
        { tooltip = sw.tooltip, disabled = sw.disabled, disabledTooltip = sw.disabledTip, rawTooltip = sw.disabledTip and true or nil,
          getValue = function() local r, g, b = sw.get(); return r, g, b, 1 end,
          setValue = function(r, g, b) sw.set(r, g, b) end },
    })
end

local function BuildEUIPage(pageName, parent, yOffset)
    local W = EllesmereUI.Widgets
    local y = yOffset
    local _, h
    parent._showRowDivider = true
    _, h = W:Spacer(parent, y, 12); y = y - h
    local first = true
    for _i, entry in ipairs(Options.Rows(pageName)) do
        if not entry.standaloneOnly then
            if entry.header then
                if not first then _, h = W:Spacer(parent, y, 8); y = y - h end
                _, h = W:SectionHeader(parent, entry.header:upper(), y); y = y - h
                first = false
            else
                local row
                -- An empty right half keeps the two-column look, as EUI's own pages do.
                local blank = EllesmereUI.BlankRowCfg and EllesmereUI.BlankRowCfg() or { type = "label", text = "" }
                row, h = W:DualRow(parent, y, EUICfg(entry.left), EUICfg(entry.right) or blank)
                y = y - h
                if entry.left and entry.left.swatch then AttachSwatch(row._leftRegion, entry.left.swatch) end
                if entry.right and entry.right.swatch then AttachSwatch(row._rightRegion, entry.right.swatch) end
                if entry.left and entry.left.more then AttachCog(row._leftRegion, entry.left.more) end
                if entry.right and entry.right.more then AttachCog(row._rightRegion, entry.right.more) end
            end
        end
    end
    return math.abs(y)
end

if EllesmereUI and EllesmereUI.RegisterPlugin then
    Options.euiRegistered = EllesmereUI.RegisterPlugin(ADDON, {
        label = "Benefactor",
        modules = {
            {
                key = "General",
                title = "Benefactor",
                description = L["Buff nearby players who are missing your buffs."],
                pages = Options.PAGES,
                buildPage = BuildEUIPage,
                onReset = function() ns.ResetSettings() end,
            },
        },
    }) == true
end

---------------------------------------------------------------------------
-- Benefactor's own window (no EllesmereUI), same two columns.
---------------------------------------------------------------------------
local window
local refreshers = {}
local PAD, COL_W, GAP, ROW_H = 16, 300, 16, 30

local function Tooltip(frame, item)
    if not item.tooltip then return end
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(item.text, 1, 1, 1)
        GameTooltip:AddLine(item.tooltip, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Each control lives in a cell frame so it can be greyed out as one piece.
local function Cell(x, y)
    local cell = CreateFrame("Frame", nil, window)
    cell:SetSize(COL_W, ROW_H)
    cell:SetPoint("TOPLEFT", window, "TOPLEFT", x, y)
    return cell
end

local function Label(cell, item)
    local label = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("LEFT", cell, "LEFT", 4, 0)
    label:SetText(item.text)
    local hover = CreateFrame("Frame", nil, cell)
    hover:SetAllPoints(label)
    Tooltip(hover, item)
    return label
end

local function Track(cell, item, update, controls)
    refreshers[#refreshers + 1] = function()
        if update then update() end
        local off = item.disabled and item.disabled() or false
        cell:SetAlpha(off and 0.4 or 1)
        for _, c in ipairs(controls or {}) do
            if off then c:Disable() else c:Enable() end
        end
    end
end

local function AddToggle(cell, item)
    local cb = CreateFrame("CheckButton", nil, cell, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("LEFT", cell, "LEFT", 0, 0)
    local label = cb.Text or cb.text
    if type(label) ~= "table" then
        label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    end
    label:SetText(item.text)
    cb:SetScript("OnClick", function(self) item.set(self:GetChecked() and true or false) end)
    Tooltip(cb, item)
    Track(cell, item, function() cb:SetChecked(item.get()) end, { cb })
end

local function AddSlider(cell, item)
    Label(cell, item)
    local plus = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("RIGHT", cell, "RIGHT", 0, 0)
    plus:SetText("+")
    local value = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("RIGHT", plus, "LEFT", -4, 0)
    value:SetWidth(30)
    value:SetJustifyH("CENTER")
    local minus = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("RIGHT", value, "LEFT", -4, 0)
    minus:SetText("-")
    local function Step(dir)
        local v = item.get() + dir * item.step * (IsShiftKeyDown() and 5 or 1)
        if not item.noCeiling then v = math.min(item.max, v) end
        item.set(math.max(item.min, v))
        value:SetText(item.get())
    end
    plus:SetScript("OnClick", function() Step(1) end)
    minus:SetScript("OnClick", function() Step(-1) end)
    Track(cell, item, function() value:SetText(item.get()) end, { plus, minus })
end

local function AddChoice(cell, item)
    Label(cell, item)
    local b = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
    b:SetSize(110, 20)
    b:SetPoint("RIGHT", cell, "RIGHT", 0, 0)
    local function Show() b:SetText(item.values[item.get()] or "?") end
    b:SetScript("OnClick", function()
        local current, nextKey = item.get(), item.order[1]
        for i, k in ipairs(item.order) do
            if k == current then nextKey = item.order[i % #item.order + 1] end
        end
        item.set(nextKey)
        Show()
    end)
    Tooltip(b, item)
    Track(cell, item, Show, { b })
end

-- A small "..." button at the right of a cell that opens a list of
-- checkboxes, standing in for EUI's three-dots menu.
local function AddMore(cell, more)
    local b = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
    b:SetSize(28, 20)
    b:SetPoint("RIGHT", cell, "RIGHT", 0, 0)
    b:SetText("...")
    local menu = CreateFrame("Frame", nil, window)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", 0, -2)
    menu:SetSize(140, #more.items * 24 + 30)
    local bg = menu:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.1, 0.1, 0.12, 0.98)
    local title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText(more.title)
    menu:Hide()
    local boxes = {}
    for i, it in ipairs(more.items) do
        local cb = CreateFrame("CheckButton", nil, menu, "UICheckButtonTemplate")
        cb:SetSize(22, 22)
        cb:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -26 - (i - 1) * 24)
        local text = cb.Text or cb.text
        if type(text) ~= "table" then
            text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        end
        text:SetText(it.label)
        cb:SetScript("OnClick", function(self) more.set(it.key, self:GetChecked() and true or false) end)
        boxes[#boxes + 1] = { box = cb, key = it.key }
    end
    b:SetScript("OnClick", function() menu:SetShown(not menu:IsShown()) end)
    window:HookScript("OnHide", function() menu:Hide() end)
    refreshers[#refreshers + 1] = function()
        for _, e in ipairs(boxes) do e.box:SetChecked(more.get(e.key)) end
        local off = more.disabled and more.disabled() or false
        b:SetAlpha(off and 0.4 or 1)
        if off then b:Disable(); menu:Hide() else b:Enable() end
    end
end

local function AddButton(cell, item)
    local b = CreateFrame("Button", nil, cell, "UIPanelButtonTemplate")
    b:SetSize(item.buttonText and 140 or 180, 22)
    if item.buttonText then
        -- Label on the left, button on the right, text that follows the state.
        Label(cell, item)
        b:SetPoint("RIGHT", cell, "RIGHT", 0, 0)
    else
        b:SetPoint("LEFT", cell, "LEFT", 0, 0)
        b:SetText(item.text)
    end
    b:SetScript("OnClick", function() item.func(); Options.RefreshWindow() end)
    Track(cell, item, item.buttonText and function() b:SetText(item.buttonText()) end, { b })
end

local function OpenPicker(r, g, b, apply)
    local function Apply() apply(ColorPickerFrame:GetColorRGB()) end
    local function Cancel() apply(r, g, b) end
    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({ r = r, g = g, b = b, hasOpacity = false,
            swatchFunc = Apply, cancelFunc = Cancel })
    else
        ColorPickerFrame.func, ColorPickerFrame.cancelFunc, ColorPickerFrame.hasOpacity = Apply, Cancel, false
        ColorPickerFrame:SetColorRGB(r, g, b)
        ColorPickerFrame:Show()
    end
end

local function Square(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    local edge = b:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    edge:SetColorTexture(1, 1, 1, 0.6)
    b.fill = b:CreateTexture(nil, "ARTWORK")
    b.fill:SetPoint("TOPLEFT", 1, -1)
    b.fill:SetPoint("BOTTOMRIGHT", -1, 1)
    b:SetMotionScriptsWhileDisabled(true)
    return b
end

-- Class / Custom / Accent boxes, the selected one at full strength.
local function AddColorMode(cell, item)
    Label(cell, item)
    local defs = {
        { mode = "class", tip = L["Class Color"], color = function() local _, c = UnitClass("player"); return ns.UI.ModeColor("class", nil, c) end },
        { mode = "custom", tip = L["Custom Color"], color = item.getColor },
        { mode = "accent", tip = L["Accent Color"], color = function() return ns.UI.AccentColor() end },
    }
    local squares = {}
    for k = #defs, 1, -1 do
        local d = defs[k]
        local b = Square(cell, 16)
        b:SetPoint("RIGHT", cell, "RIGHT", -((#defs - k) * 22), 0)
        b:SetScript("OnClick", function()
            if d.mode == "custom" and item.getMode() == "custom" then
                local r, g, bl = item.getColor()
                OpenPicker(r, g, bl, function(nr, ng, nb) item.setColor(nr, ng, nb) end)
            else
                item.setMode(d.mode)
            end
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(d.tip, 1, 1, 1)
            local why = item.disabled and item.disabled() and item.disabledTooltip
            if why then GameTooltip:AddLine(why, 1, 0.5, 0.5, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        squares[k] = { b = b, d = d }
    end
    refreshers[#refreshers + 1] = function()
        local off = item.disabled and item.disabled() or false
        cell:SetAlpha(1)
        for _, sq in ipairs(squares) do
            sq.b.fill:SetColorTexture(sq.d.color())
            sq.b:SetAlpha(off and 0.15 or (item.getMode() == sq.d.mode and 1 or 0.3))
            if off then sq.b:Disable() else sq.b:Enable() end
        end
    end
end

-- A color square beside a setting, opening the game's color picker.
local function AddSwatch(cell, sw, item)
    local b = Square(cell, 16)
    -- Left of the slider's "-" button: a slider cell is "label ... [-] n [+]".
    b:SetPoint("RIGHT", cell, "RIGHT", -96, 0)
    local function Show() b.fill:SetColorTexture(sw.get()) end
    b:SetScript("OnClick", function()
        local r, g, bl = sw.get()
        OpenPicker(r, g, bl, function(nr, ng, nb) sw.set(nr, ng, nb); Show() end)
    end)
    if sw.tooltip then
        b:SetMotionScriptsWhileDisabled(true)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(sw.tooltip, 1, 1, 1)
            local off = sw.disabled and sw.disabled()
            local why = off and sw.disabledTip
            if type(why) == "function" then why = why() end
            if why then GameTooltip:AddLine(why, 1, 0.5, 0.5, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    refreshers[#refreshers + 1] = function()
        Show()
        local off = (sw.disabled and sw.disabled()) or (item.disabled and item.disabled()) or false
        b:SetAlpha(off and 0.3 or 1)
        if off then b:Disable() else b:Enable() end
    end
end

local BUILDERS = { toggle = AddToggle, slider = AddSlider, choice = AddChoice, button = AddButton, colorMode = AddColorMode }

local function Build(cell, item)
    BUILDERS[item.type](cell, item)
    if item.swatch then AddSwatch(cell, item.swatch, item) end
    if item.more then AddMore(cell, item.more) end
end

local function BuildWindow()
    local width = PAD * 2 + COL_W * 2 + GAP
    window = CreateFrame("Frame", "BenefactorOptions", UIParent)
    window:SetFrameStrata("DIALOG")
    window:SetMovable(true)
    window:EnableMouse(true)
    window:RegisterForDrag("LeftButton")
    window:SetClampedToScreen(true)
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    window:SetPoint("CENTER")
    local bg = window:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.06, 0.06, 0.08, 0.95)
    local edge = window:CreateTexture(nil, "BACKGROUND", nil, -1)
    edge:SetPoint("TOPLEFT", -1, 1)
    edge:SetPoint("BOTTOMRIGHT", 1, -1)
    edge:SetColorTexture(0.41, 0.8, 0.94, 0.6)
    local title = window:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -12)
    title:SetText("Benefactor")
    local close = CreateFrame("Button", nil, window, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    tinsert(UISpecialFrames, "BenefactorOptions")

    local y = -40
    for _, page in ipairs(Options.PAGES) do
        for _, entry in ipairs(Options.Rows(page)) do
            if entry.header then
                local fs = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
                fs:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, y - 10)
                fs:SetText(entry.header)
                local line = window:CreateTexture(nil, "ARTWORK")
                line:SetColorTexture(1, 1, 1, 0.12)
                line:SetHeight(1)
                line:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, y - 26)
                line:SetPoint("TOPRIGHT", window, "TOPRIGHT", -PAD, y - 26)
                y = y - 32
            else
                if entry.left then Build(Cell(PAD, y), entry.left) end
                if entry.right then Build(Cell(PAD + COL_W + GAP, y), entry.right) end
                y = y - ROW_H
            end
        end
    end
    window:SetSize(width, math.abs(y) + PAD)
    window:SetScript("OnShow", Options.RefreshWindow)
    window:Hide()
end

function Options.RefreshWindow()
    if not window then return end
    for _, fn in ipairs(refreshers) do fn() end
end

function Options.Open()
    if Options.euiRegistered and EllesmereUI.OpenPlugin then
        if InCombatLockdown() then
            print("|cff69ccf0Benefactor|r: " .. L["options open after combat."])
            return
        end
        EllesmereUI.OpenPlugin(ADDON)
        return
    end
    if not window then BuildWindow() end
    if window:IsShown() then window:Hide() else window:Show() end
end
