-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Small form helpers shared by the pages: window title, static texts, register-bound fields, table rows, dialogs.
local M = {}

local textLib = use("ui/text.lua")

local function identity(key) return key end

-- Byte of a register word with the def's bias removed; nil while the address has no valid value.
function M.read(regs, def)
  if not (regs and def and def.addr) then return nil end
  local e = regs:get(def.addr)
  if not (e and e.valid and type(e.word) == "number") then return nil end
  return ((e.word >> (8 * ((def.byte or 1) - 1))) & 0xFF) - (def.bias or 0)
end

-- Ethos choice values are {text, value} pairs; def options are {labelKey, params, value} (plain strings allowed).
function M.choices(def, tr)
  tr = tr or identity
  local list = {}
  for i, o in ipairs(def.options or {}) do
    if type(o) == "table" then
      local key = o.labelKey or o.text or o[1]
      local value = o.value
      if value == nil then value = o[2] end
      list[#list + 1] = { tr(key, o.params), value }
    else
      list[#list + 1] = { tr(o), i - 1 }
    end
  end
  return list
end

-- A placeholder Ethos can display while the real value is unknown.
local function placeholder(def, choices)
  if choices then
    for _, c in ipairs(choices) do
      if c[2] == def.default then return c[2] end
    end
    return choices[1] and choices[1][2] or 0
  end
  local v = def.default or def.min or 0
  if def.min and v < def.min then v = def.min end
  if def.max and v > def.max then v = def.max end
  return v
end

local W = {}
W.__index = W

-- ctx: {regs, engine, tr, profile}; every field stays disabled until its address holds a valid value.
function M.new(ctx)
  ctx = ctx or {}
  local self = setmetatable({}, W)
  self.regs, self.engine = ctx.regs, ctx.engine
  self.tr = ctx.tr or identity
  self.profile = ctx.profile or {}
  self.bound = {}
  self.handles = {}
  self.uses = {}
  self.choiceCache = setmetatable({}, { __mode = "k" })
  self.rev = nil
  self.texts = setmetatable({}, { __mode = "k" })
  -- Window title state outlives form rebuilds, because Ethos keeps the title across them.
  self.win = { base = nil, shown = nil, again = false, baseW = 0, logo = true }
  return self
end

function W:valid(def)
  return M.read(self.regs, def) ~= nil
end

local function bind(self, field, def, choices)
  if not field then return nil end
  local b = { field = field, def = def, choices = choices }
  b.enabled = self:valid(def)
  if field.enable then field:enable(b.enabled) end
  self.bound[#self.bound + 1] = b
  return field
end

---------------------------------------------------------------------------------------------------------------------
-- Callback slots: Ethos keeps every callback it was handed for the whole Lua lifetime (sim pass 5, luaL_ref), so a
-- new closure per build or session stays on the heap for good; a slot is created once per key and re-pointed.

local SLOTS = {}

-- Stable callback for key calling fn(h, arg, ...); fn must be module-level and arg a constant, h a droppable handle.
function M.slot(key, h, fn, arg)
  local s = SLOTS[key]
  if not s then
    s = {}
    s.call = function(...)
      local f, sh = s.fn, s.h
      if f and sh then return f(sh, s.arg, ...) end
      return nil
    end
    SLOTS[key] = s
  end
  s.h, s.fn, s.arg = h, fn, arg
  return s.call
end

-- Empties the slots whose key starts with one of the prefixes: a slot keeps the function it was last given, and that
-- function its whole module, so a page that gives its file back must also let go of its slots.
function M.clearSlots(prefixes)
  for key, s in pairs(SLOTS) do
    for _, p in ipairs(prefixes) do
      if key:sub(1, #p) == p then
        s.h, s.fn, s.arg = nil, nil, nil
        break
      end
    end
  end
end

-- Dialog button action that only closes the dialog.
function M.dismiss() return true end

local function slotGet(h)
  local w = h.w
  if not w then return nil end
  local v = M.read(w.regs, h.def)
  if v == nil then return placeholder(h.def, h.choices) end
  return v
end

local function slotSet(h, _, value)
  local w = h.w
  if not w or not w:valid(h.def) or not w.engine then return end
  w.engine:set(h.def, value)
end

-- W:clear empties h, so the kept slots drop def and choices; the key counts uses of a def within one build.
local function makeGetSet(self, def, choices)
  local h = { w = self, def = def, choices = choices }
  self.handles[#self.handles + 1] = h
  local n = (self.uses[def] or 0) + 1
  self.uses[def] = n
  local key = "W." .. tostring(def.key or def.addr) .. "#" .. n
  return M.slot(key .. ".get", h, slotGet), M.slot(key .. ".set", h, slotSet)
end

-- Ethos keeps every option table it was given, so one per def and session instead of one per visit.
function W:choicesOf(def)
  local c = self.choiceCache[def]
  if not c then
    c = M.choices(def, self.tr)
    self.choiceCache[def] = c
  end
  return c
end

function W:choice(line, rect, def)
  local choices = self:choicesOf(def)
  local get, set = makeGetSet(self, def, choices)
  return bind(self, form.addChoiceField(line, rect, choices, get, set), def, choices)
end

function W:number(line, rect, def)
  local get, set = makeGetSet(self, def, nil)
  local f = form.addNumberField(line, rect, def.min or 0, def.max or 255, get, set)
  if f then
    if def.step and f.step then f:step(def.step) end
    if def.unit and f.suffix then f:suffix(def.unit) end
    if def.default ~= nil and f.default then f:default(def.default) end
  end
  return bind(self, f, def, nil)
end

function W:field(line, rect, def)
  if def.kind == "choice" then return self:choice(line, rect, def) end
  if def.kind == "num" then return self:number(line, rect, def) end
  return nil
end

-- Call from wakeup: toggles enable() only for fields whose state changed and only after the register cache changed.
function W:refresh(force)
  local rev = self.regs and self.regs.rev
  if not force and rev ~= nil and rev == self.rev then return 0 end
  self.rev = rev
  local changed = 0
  for _, b in ipairs(self.bound) do
    local ok = self:valid(b.def)
    if ok ~= b.enabled then
      b.enabled = ok
      if b.field.enable then b.field:enable(ok) end
      changed = changed + 1
    end
  end
  return changed
end

function W:clear()
  for _, h in ipairs(self.handles or {}) do
    h.w, h.def, h.choices = nil, nil, nil
  end
  self.handles = {}
  self.uses = {}
  self.bound = {}
  self.rev = nil
  self.texts = setmetatable({}, { __mode = "k" })
end

---------------------------------------------------------------------------------------------------------------------
-- Header: title and status go into the Ethos window title, so pages keep every form line.

local function setTitle(text)
  if lcd and lcd.setWindowTitle then pcall(lcd.setWindowTitle, text) end
end

-- Title width in the header font; a character estimate when lcd cannot measure outside paint.
local titleCharW = 10
local function titleMeasure(s)
  local ok, w = pcall(lcd.getTextSize, s)
  if ok and type(w) == "number" and (w > 0 or s == "") then return w end
  return textLib.len(s) * titleCharW
end

-- Title and status within maxW, the status keeps at most the given share of it (default half); returns text, width.
local function fitInto(title, status, maxW, key, share)
  local sep = status ~= "" and textLib.SEP or ""
  local full = title .. sep .. status
  local w = titleMeasure(full)
  if w <= maxW then return full, w end
  local out
  if status == "" then
    out = textLib.fit(title, maxW, titleMeasure, nil, key)
  else
    local room = math.floor(maxW * (share or 0.5))
    if titleMeasure(sep .. status) > room then
      status = textLib.fit(status, room - titleMeasure(sep), titleMeasure, nil, key)
    end
    out = textLib.fit(title, maxW - titleMeasure(sep .. status), titleMeasure, nil, key) .. sep .. status
  end
  return out, titleMeasure(out)
end

-- Title and status within the window title room, measured in the Ethos title font (FONT_L on every size).
-- short: optional compact status for a title that would end inside the leftover ETHOS logo (default: the status
-- without a trailing "..."); there the status keeps two thirds, it says more than the page name. Returns text, width.
function W:titleFit(title, status, short)
  local sep = status ~= "" and textLib.SEP or ""
  local full = title .. sep .. status
  local p = self.profile
  if not (p.titleW and lcd and lcd.getTextSize) then return full, nil end
  titleCharW = p.titleCharW or titleCharW
  local font = p.fonts and (p.fonts.window or p.fonts.title)
  if font then pcall(lcd.font, font) end
  local key = tostring(font) .. ":" .. tostring(p.size)
  local out, w = fitInto(title, status, p.titleW, key)
  local logo = p.titleLogo
  -- A title with a second part ("Settings | model") drops that part instead of cutting it: "Settings | OM.." and
  -- "6-axis calibra.." said less than the plain page name (simulator 13.12.). Not where the shorter title would end
  -- inside a logo still shown: there it would be cut harder.
  local head = out ~= title .. sep .. status and title:find(textLib.SEP, 1, true)
  if head and head > 1 then
    local o2, w2 = fitInto(title:sub(1, head - 1), status, p.titleW, key)
    if not (logo and self.win.logo and self.win.base ~= nil and w2 > logo.from and w2 < logo.to) then out, w = o2, w2 end
  end
  -- A title ending inside the logo leaves half of it; the session's first title gets a fresh bar (800 px, sim pass 4).
  if logo and self.win.logo and self.win.base ~= nil and w > logo.from and w < logo.to then
    if short == nil or short == "" then short = (status:gsub(" *%.%.%.$", "")) end
    out, w = fitInto(title, short, logo.from, key, 2 / 3)
  elseif logo and w >= logo.from then
    -- The next shorter title redraws the logo only within this width; up to logo.to it left "ETHO" on 640 (pass 7).
    local space = titleMeasure(" ")
    if space > 0 and w < p.titleW then
      out = out .. string.rep(" ", math.floor((p.titleW - w) / space))
      w = titleMeasure(out)
    end
  end
  -- Pages set their own fonts in paint; FONT_STD is the Ethos default for those that do not.
  if font and FONT_STD then pcall(lcd.font, FONT_STD) end
  return out, w
end

-- Ethos repaints only the old title width when a title gets longer; a different text in a later wakeup repaints it all.
function W:setWindowTitle(text, width)
  local win = self.win
  if text == win.base then return false end
  win.base, win.shown, win.again, win.baseW = text, text, true, width or 0
  setTitle(text)
  return true
end

-- Call once at the start of every wakeup: the second set of a changed title, alternating a trailing space.
function W:titleTick()
  local win = self.win
  if not win.again then return false end
  win.again = false
  win.shown = win.shown == win.base and win.base .. " " or win.base
  setTitle(win.shown)
  -- Painted in full, a title reaching the logo start makes Ethos drop the logo (278..283 px on 800, sim pass 4).
  local logo = self.profile.titleLogo
  if logo and win.baseW >= logo.from then win.logo = false end
  return true
end

-- short: optional compact status (e.g. "14/36" for "Reading 14/36"), used only where the full one would hit the logo.
function W:header(title, status, short)
  local H = { titleText = tostring(title or ""), statusText = tostring(status or ""), shortText = short, shown = nil }
  local owner = self
  local function show()
    local text, w = owner:titleFit(textLib.clean(H.titleText), textLib.clean(H.statusText),
      H.shortText and textLib.clean(H.shortText) or nil)
    H.shown = text
    owner:setWindowTitle(text, w)
  end
  local function update(key, text)
    text = tostring(text or "")
    if H[key] == text then return false end
    H[key] = text
    show()
    return true
  end
  function H.status(_, text, compact)
    H.shortText = compact
    return update("statusText", text)
  end
  function H.title(_, text) return update("titleText", text) end
  show()
  return H
end

---------------------------------------------------------------------------------------------------------------------
-- Measures shared by the pages

-- The measured {0} value slot of a line; getFieldSlots(line, nil) gave no rect on 26.1.2 (flight modes, sim pass 3).
function W:slot(line)
  local p = self.profile
  local r = line and (form.getFieldSlots(line, { 0 }) or {})[1]
  if type(r) == "table" and r.x then return r end
  return { x = p.valueX or p.pad or 0, y = p.fieldY or 0, w = p.valueW or 0, h = p.fieldH or ((p.rowH or 40) - 8) }
end

-- Ethos keeps every callback it was handed (sim pass 5), so callbacks reach page data only through an emptied-on-leave handle.
function M.handle(st, t)
  local h = t or {}
  local list = st._handles
  if not list then
    list = {}
    st._handles = list
  end
  list[#list + 1] = h
  return h
end

-- A dialog outlives rebuilds, so its handle is emptied only with the page (dropHandles(st, true)).
function M.dialogHandle(st, t)
  local h = t or {}
  local list = st._dlgHandles
  if not list then
    list = {}
    st._dlgHandles = list
  end
  list[#list + 1] = h
  return h
end

local function drop(list)
  if not list then return end
  for i = #list, 1, -1 do
    local h = list[i]
    for k in pairs(h) do h[k] = nil end
    list[i] = nil
  end
end

-- Empties every handle of a page state (all: dialog handles too); callbacks holding one then keep only an empty table.
function M.dropHandles(st, all)
  if not st then return end
  drop(st._handles)
  if all then drop(st._dlgHandles) end
end
W.handle, W.dropHandles = M.handle, M.dropHandles

-- Width of a text in the form font (FONT_STD, measured for fields); a string spec of getFieldSlots is exactly this.
function M.textW(text)
  if FONT_STD ~= nil then pcall(lcd.font, FONT_STD) end
  local ok, w = pcall(lcd.getTextSize, textLib.clean(tostring(text or "")))
  return ok and tonumber(w) or 0
end

-- Button width: the label plus a pad on each side (Ethos adds no margin), at least minW; same as wiz/common.buttonW.
function W:buttonW(text, minW)
  return math.max(minW or 0, M.textW(text) + 2 * (self.profile.pad or 8))
end

---------------------------------------------------------------------------------------------------------------------
-- Static text. A {0} slot only covers the value half of a line, so full-width text needs an explicit rect.

-- line: a form line or nil (adds an unlabelled line); returns field, line.
function W:text(line, text, flags)
  if line == nil then line = form.addLine("") end
  local p = self.profile
  local pad = p.pad or 8
  local ref = self:slot(line)
  local rect = { x = pad, y = ref.y, w = (p.w or 0) - 2 * pad, h = ref.h }
  local raw = tostring(text or "")
  local field = form.addStaticText(line, rect, textLib.clean(raw), flags)
  if field then self.texts[field] = raw end
  return field, line
end

local function stdWidth(s)
  local ok, w = pcall(lcd.getTextSize, s)
  return ok and w or 0
end

-- A form line; joined leaves out the separator below it, so wrapped lines read as one block (sim pass 7).
function M.addLine(label, panel, joined)
  if joined then return form.addLine(label or "", panel, false) end
  return form.addLine(label or "", panel)
end

-- Ethos cuts static text without wrapping, so a long text gets as many full-width lines as it needs; returns fields.
function W:para(text, flags)
  local p = self.profile
  -- Half a pad of slack: the static text starts a few pixels inside its rect (sim screenshots).
  local maxW = (p.w or 0) - 3 * (p.pad or 8)
  if FONT_STD ~= nil then pcall(lcd.font, FONT_STD) end
  local out = {}
  local parts = textLib.wrap(textLib.clean(tostring(text or "")), maxW, stdWidth)
  for i, part in ipairs(parts) do
    out[#out + 1] = (self:text(M.addLine("", nil, i < #parts), part, flags))
  end
  return out
end

-- Sets a static text only when it changed; StaticText has no value() getter on Ethos, so the last text is cached here.
function W:setText(field, text)
  if not field then return false end
  local raw = tostring(text or "")
  if self.texts[field] == raw then return false end
  local ok = pcall(field.value, field, textLib.clean(raw))
  if not ok then return false end
  self.texts[field] = raw
  return true
end

---------------------------------------------------------------------------------------------------------------------
-- Table rows. cols is either getFieldSlots specs (widths / strings / 0) or explicit {x, w[, y, h]} rects.

local function explicit(cols)
  return type(cols[1]) == "table" and cols[1].x ~= nil
end

-- n equal columns over the whole line; buttons in the {0} value half cut labels like "Nochmal lesen" (sim).
function W:spread(n)
  local p = self.profile
  local pad, gap = p.pad or 8, p.gap or 8
  local w = math.floor(((p.w or 0) - 2 * pad - (n - 1) * gap) / n)
  local rects = {}
  for i = 1, n do rects[i] = { x = pad + (i - 1) * (w + gap), w = w } end
  return rects
end

-- joined: the next line continues this one (no separator between them).
function W:row(label, cols, panel, joined)
  local line = M.addLine(label, panel, joined)
  if not cols or #cols == 0 then return line, {} end
  if not explicit(cols) then
    return line, form.getFieldSlots(line, cols) or {}
  end
  local ref = self:slot(line)
  local rects = {}
  for i, c in ipairs(cols) do
    rects[i] = { x = c.x, y = c.y or ref.y, w = c.w, h = c.h or ref.h }
  end
  return line, rects
end

---------------------------------------------------------------------------------------------------------------------
-- Dialogs: requests are queued and opened from wakeup, because Ethos refuses them in create/setters and may return nil.

local D = {}
D.__index = D

local MAX_TRIES = 3

function M.dialogs()
  return setmetatable({ queue = {}, progressHandle = nil, want = {} }, D)
end

-- t: {title, message, buttons = {{label, action}}, ...} as for form.openDialog.
function D:ask(t)
  self.queue[#self.queue + 1] = { kind = "dialog", t = t, tries = 0 }
end

-- t: {title, message, close = fn}; value()/message()/close() may be called any time, they apply in wakeup.
function D:progress(t)
  self.want = { value = 0, message = t and t.message, close = false }
  self.queue[#self.queue + 1] = { kind = "progress", t = t or {}, tries = 0 }
end

function D:value(v) self.want.value = v end
function D:message(m) self.want.message = m end
function D:close() self.want.close = true end

function D:busy()
  if self.progressHandle then return true end
  for _, q in ipairs(self.queue) do
    if q.kind == "progress" then return true end
  end
  return false
end

local function forgetProgress(self)
  local k = self.progressToken
  self.progressToken = nil
  if k then
    for key in pairs(k) do k[key] = nil end
  end
end

local function open(self, q)
  if q.kind == "dialog" then
    if form.openDialog then return form.openDialog(q.t) end
    return nil
  end
  local fn = form.openProgressDialog or form.openWaitDialog
  if not fn then return nil end
  -- Ethos keeps t.close for good, so it holds only a token that is emptied once the dialog is closed.
  local k = { d = self, userClose = q.t.close }
  local t = {}
  for key, v in pairs(q.t) do t[key] = v end
  -- The user may close the dialog; forget the handle so later updates do not touch a dead dialog.
  t.close = function(...)
    local d, uc = k.d, k.userClose
    if d and k.h ~= nil and d.progressHandle == k.h then d.progressHandle = nil end
    for key in pairs(k) do k[key] = nil end
    if uc then return uc(...) end
  end
  local h = fn(t)
  if h == nil then
    k.d, k.userClose = nil, nil
    return nil
  end
  k.h = h
  forgetProgress(self)
  self.progressToken = k
  return h
end

-- Session end: a still open progress dialog's kept close callback must not reach this queue or the dialog.
function D:free()
  -- Forgetting the handle left Ethos' progress dialog on screen with nobody to close it
  local h = self.progressHandle
  if h and h.close then pcall(h.close, h) end
  forgetProgress(self)
  self.queue, self.want, self.progressHandle, self.shown = {}, {}, nil, nil
end

function D:wakeup()
  local rest = {}
  for _, q in ipairs(self.queue) do
    if q.kind == "progress" and self.want.close then
      -- Closed before it ever opened: drop it and still report the close.
      if q.t.close then q.t.close() end
    else
      local okOpen, h = pcall(open, self, q)
      if okOpen and h then
        if q.kind == "progress" then
          self.progressHandle = h
          self.shown = { value = nil, message = q.t.message }
        end
      else
        q.tries = q.tries + 1
        if q.tries < MAX_TRIES then rest[#rest + 1] = q end
      end
    end
  end
  self.queue = rest
  local h = self.progressHandle
  if not h then
    if self.want.close and #self.queue == 0 then self.want.close = false end
    return
  end
  if self.want.close then
    self.want.close = false
    self.progressHandle = nil
    if h.close then pcall(h.close, h) end
    forgetProgress(self)
    return
  end
  if self.want.value ~= self.shown.value and h.value then
    self.shown.value = self.want.value
    pcall(h.value, h, self.want.value)
  end
  if self.want.message ~= self.shown.message and h.message then
    self.shown.message = self.want.message
    pcall(h.message, h, self.want.message)
  end
end

return M
