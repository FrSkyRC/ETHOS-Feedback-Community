-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step 6: stabilizer gain per axis (group 1, mirrored to group 2 when it is on and follows group 1), with one
-- button back to FrSky's defaults. No estimated start values (decision 6.12.2026, confirmed 12.12.2026).
-- Group 2 follows like on the settings page: the stored choice, else only while no group 2 value differs.
local kit = use("pages/wiz/stepkit.lua")
local common = use("pages/wiz/common.lua")

local M = { titleKey = "wizb.s6.title", skippable = true }

local AXES = { "ail", "ele", "rud" }
-- v nil: the values come from the layout's FrSky defaults.
M.PRESETS = {
  { id = "std" },
}
local MIN, MAX = 0, 200

local function key(g, ax)
  return "g" .. g .. ".gain.stab." .. ax
end

function M.title(ctx, st)
  return ctx.tr("wizb.s6.title")
end

local function current(ctx, ax)
  return kit.value(ctx, key(1, ax))
end

-- "Aeussere Servos wie innere" (g2Sync) and per-value links (g2Links) live in the model's store record; sync is nil
-- while the user never chose it on the settings page.
function M.loadFlags(ctx)
  local rec
  if ctx.store and ctx.fs then
    local ok, r = pcall(ctx.store.load, ctx.fs, common.modelPath(ctx))
    if ok and type(r) == "table" then rec = r end
  end
  if rec == nil and type(ctx.planState) == "table" then rec = ctx.planState end
  rec = rec or {}
  local sync = nil
  if rec.g2Sync ~= nil then sync = rec.g2Sync ~= false end
  return { sync = sync, links = type(rec.g2Links) == "table" and rec.g2Links or {} }
end

local function flags(ctx, st)
  local s = kit.state(st, "s6")
  if s.flags == nil then s.flags = M.loadFlags(ctx) end
  return s.flags
end

-- Value slots both groups share (gains, offsets, angles, priorities): the pages/settings.lua differs() set.
local FIRST_VALUE_SLOT, LAST_VALUE_SLOT = 6, 18

-- Register addresses of those slots in both groups; the wizard has read them all before its steps.
local function valueAddrs(ctx, st)
  local s = kit.state(st, "s6")
  local L = ctx.layout
  if not (L and L.slotAddr) then return {} end
  if s.addrLayout ~= L then
    s.addrLayout, s.addrs = L, {}
    for g = 1, 2 do
      for slot = FIRST_VALUE_SLOT, LAST_VALUE_SLOT do s.addrs[#s.addrs + 1] = L.slotAddr(g, slot) end
    end
  end
  return s.addrs
end

-- Like settings.syncOn without a stored choice: true when a group 2 value differs from group 1, nil while one of
-- them is unread (deciding then could overwrite group 2 values the receiver set up differently).
function M.groupsDiffer(ctx)
  local L, regs = ctx.layout, ctx.regs
  if not (L and L.list and L.slotAddr and regs) then return nil end
  local differ = false
  for _, d in ipairs(L.list) do
    if d.group == 1 and d.slot and d.slot >= FIRST_VALUE_SLOT and d.slot <= LAST_VALUE_SLOT then
      local w1, w2 = regs:word(d.addr), regs:word(L.slotAddr(2, d.slot))
      if w1 == nil or w2 == nil then return nil end
      local shift = 8 * ((d.byte or 1) - 1)
      if ((w1 >> shift) & 0xFF) ~= ((w2 >> shift) & 0xFF) then differ = true end
    end
  end
  return differ
end

-- Decided once per visit, before the first write: the step's own group 1 edits would count as a difference later.
local function syncOn(ctx, st, decide)
  local f = flags(ctx, st)
  if f.sync ~= nil then return f.sync end
  local s = kit.state(st, "s6")
  if s.autoSync == nil and decide then
    local differ = M.groupsDiffer(ctx)
    if differ ~= nil then s.autoSync = not differ end
  end
  return s.autoSync
end

-- Group 2 gets the group 1 value only while it is on and follows group 1 (whole group or this value linked);
-- nil while that is still unknown.
function M.mirrors(ctx, st, ax, decide)
  if not kit.groupOn(ctx, st, 2) then return false end
  if flags(ctx, st).links["gain.stab." .. ax] == true then return true end
  return syncOn(ctx, st, decide)
end

-- Nothing is written while it is open whether group 2 follows.
function M.setGain(ctx, st, ax, value)
  value = math.max(MIN, math.min(MAX, math.floor(value + 0.5)))
  local d1 = kit.def(ctx, key(1, ax))
  if not d1 then return false end
  local mirror = M.mirrors(ctx, st, ax, true)
  if mirror == nil then return false end
  ctx.engine:set(d1, value)
  if mirror then
    local d2 = kit.def(ctx, key(2, ax))
    if d2 then ctx.engine:set(d2, value) end
  end
  return true
end

-- True once every axis knows whether group 2 follows, so a preset or slider change can be written.
function M.ready(ctx, st)
  for _, ax in ipairs(AXES) do
    if M.mirrors(ctx, st, ax, true) == nil then return false end
  end
  return true
end

local function presetValue(ctx, p, ax)
  if p.v then return p.v[ax] end
  local def = kit.def(ctx, key(1, ax))
  return def and def.default
end

function M.applyPreset(ctx, st, id)
  for _, p in ipairs(M.PRESETS) do
    if p.id == id then
      for _, ax in ipairs(AXES) do
        local v = presetValue(ctx, p, ax)
        if v then M.setGain(ctx, st, ax, v) end
      end
      return true
    end
  end
  return false
end

local function presetOf(ctx)
  for _, p in ipairs(M.PRESETS) do
    local same = true
    for _, ax in ipairs(AXES) do
      if current(ctx, ax) ~= presetValue(ctx, p, ax) then same = false end
    end
    if same then return p.id end
  end
  return nil
end

local function servoCount(ctx, st, ax)
  local p = kit.plan(ctx, st)
  local n = 0
  for _, c in pairs(p and p.channels or {}) do
    if c.stab and c.axis == ax then n = n + 1 end
  end
  return n
end

local function valueText(ctx, ax)
  local def = kit.def(ctx, key(1, ax))
  local v = current(ctx, ax)
  if v == nil then return ctx.tr("wizb.reading") end
  return ctx.tr("wizb.s6.value", { v = v, std = def and def.default or "" })
end

local function gainText(ctx)
  local r = ctx.radio
  if not (r and r.gainCheck) then return "" end
  local ok, g = pcall(r.gainCheck, r)
  if not ok or type(g) ~= "table" then return "" end
  -- One full-width row: the model check's sentences were cut on 640 (DE), so the step has its own short texts
  if g.code ~= "ok" then
    local key = "wizb.s6.gain." .. tostring(g.code)
    local text = ctx.tr(key)
    if text == key then text = ctx.tr("check.gain." .. g.code) end
    return text
  end
  return ctx.tr("wizb.s6.gain", { p = math.abs(g.percent or 0) })
end

-- Preset row over the full width: in the value half three flexible slots cut "FrSky-Standard".
function M.presetCols(ctx)
  local tr, p = ctx.tr, ctx.profile
  local cols = { { x = p.pad, w = common.textW(tr("wizb.s6.preset")) + 4 } }
  local x = p.w - p.pad
  for i = #M.PRESETS, 1, -1 do
    local w = kit.buttonW(ctx, tr("wizb.s6.preset." .. M.PRESETS[i].id))
    x = x - w
    cols[i + 1] = { x = x, w = w }
    x = x - p.gap
  end
  return cols
end

-- Ethos keeps every callback for good: these module-level functions reach the step only through a slot's handle.
local function presetPress(h, id)
  if not h.s then return end
  h.s.presetReq = id
  h.s.focusKey = id
end

local function gainGet(h, ax)
  local dflt = h["d" .. ax] or MIN
  if not h.ctx then return dflt end
  local v = current(h.ctx, ax)
  if v == nil then return dflt end
  return math.max(MIN, math.min(MAX, v))
end

local function gainSet(h, ax, v)
  -- Only a value the user has seen may be changed; unread registers stay untouched
  if not h.ctx or current(h.ctx, ax) == nil then return end
  h.s.focusKey = ax
  M.setGain(h.ctx, h.st, ax, v)
end

function M.build(ctx, st, W)
  local tr = ctx.tr
  local s = kit.state(st, "s6")
  s.flags = M.loadFlags(ctx)
  s.fields = { slider = {}, value = {} }
  s.cache = {}
  local line, slots = ctx.W:row("", M.presetCols(ctx))
  form.addStaticText(line, slots[1], tr("wizb.s6.preset"))
  s.fields.preset = {}
  local h = kit.handle(st, { ctx = ctx, st = st, s = s })
  for i, p in ipairs(M.PRESETS) do
    local id = p.id
    s.fields.preset[id] = kit.button(line, slots[i + 1], tr("wizb.s6.preset." .. id),
      kit.slot("wiz.s6.preset." .. id, h, presetPress, id))
  end
  for _, ax in ipairs(AXES) do
    local n = servoCount(ctx, st, ax)
    local label = tr("wizb.s6.axis." .. ax)
    if n > 0 then label = tr("wizb.s6.axisN", { axis = label, n = n }) end
    local l = form.addLine(label)
    local sl = form.getFieldSlots(l, { 0, "000 % - Std 000" })
    local def = kit.def(ctx, key(1, ax))
    h["d" .. ax] = def and def.default or MIN
    local f = form.addSliderField(l, sl[1], MIN, MAX, kit.slot("wiz.s6.get." .. ax, h, gainGet, ax),
      kit.slot("wiz.s6.set." .. ax, h, gainSet, ax))
    s.fields.slider[ax] = f
    kit.setEnabled(f, s.cache, "sl" .. ax, current(ctx, ax) ~= nil and M.ready(ctx, st))
    s.fields.value[ax] = form.addStaticText(l, sl[2], valueText(ctx, ax))
  end
  -- Full-width row: in the value half the gain hint was cut after a few words
  s.fields.gain = ctx.W:text(nil, gainText(ctx))
  local key = s.focusKey or "ail"
  kit.focus(st, s.fields.slider[key] or s.fields.preset[key])
  return 2 + #AXES
end

function M.wakeup(ctx, st)
  local s = kit.state(st, "s6")
  local keys = { "g2.stab" }
  for _, ax in ipairs(AXES) do
    keys[#keys + 1] = key(1, ax)
    keys[#keys + 1] = key(2, ax)
  end
  kit.want(ctx, keys)
  if ctx.engine and kit.groupOn(ctx, st, 2) then ctx.engine:want(valueAddrs(ctx, st)) end
  local ready = M.ready(ctx, st)
  -- A preset pressed before both groups are read waits for them
  if s.presetReq and ready then
    local id = s.presetReq
    s.presetReq = nil
    M.applyPreset(ctx, st, id)
  end
  if not s.fields then return end
  local changed = false
  for _, ax in ipairs(AXES) do
    kit.setEnabled(s.fields.slider[ax], s.cache, "sl" .. ax, current(ctx, ax) ~= nil and ready)
    if kit.setText(s.fields.value[ax], s.cache, "v" .. ax, valueText(ctx, ax)) then changed = true end
  end
  ctx.W:setText(s.fields.gain, gainText(ctx))
  local preset = presetOf(ctx) or "custom"
  if preset ~= s.preset then
    s.preset = preset
    changed = true
  end
  if changed and lcd.invalidate then lcd.invalidate() end
end

function M.paint(ctx, st)
  local s = kit.state(st, "s6")
  local a = kit.area(ctx, st)
  kit.font(ctx, "small")
  local lh = kit.lineH()
  if a.h < lh or a.w < 40 then return end
  local tr = ctx.tr
  local pal = kit.pal(ctx)
  local maxY = a.y + a.h
  local y = a.y
  kit.font(ctx, "small")
  kit.color(pal.text)
  local name = tr("wizb.s6.preset." .. (s.preset or "custom"))
  y = y + kit.text(a.x, y, tr("wizb.s6.presetNow", { name = name }), a.w, maxY)
  kit.color(pal.text2)
  local mirrored = M.mirrors(ctx, st, "ail") or M.mirrors(ctx, st, "ele") or M.mirrors(ctx, st, "rud")
  if mirrored then
    y = y + kit.text(a.x, y, tr("wizb.s6.mirror"), a.w, maxY)
  elseif kit.groupOn(ctx, st, 2) and syncOn(ctx, st) == false then
    kit.text(a.x, y, tr("wizb.s6.own"), a.w, maxY)
  end
end

-- Gains are written as they change, so the step never blocks.
function M.canNext(ctx, st)
  return true
end

function M.onNext(ctx, st)
  return true
end

function M.event(ctx, st, category, value, x, y)
  return nil
end

return M
