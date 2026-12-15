-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
local map = use("core/controlmap.lua")
local widgets = use("ui/widgets.lua")
local radio = use("core/radio.lua")
local M = {}

local function api()
  return { getCurve = model and model.getCurve, createCurve = model and model.createCurve,
    customType = CURVE_TYPE_CUSTOM }
end

local function quick(ctx)
  local def = ctx.layout and ctx.layout.defs["g1.quick"]
  local value = def and widgets.read(ctx.regs, def)
  if value == nil then return nil end
  return value == 1
end

function M.title(ctx) return ctx.tr("cm.title") end
function M.addrs(ctx)
  local def = ctx.layout and ctx.layout.defs["g1.quick"]
  return def and { def.addr } or {}
end

local function modeGet(h, index)
  local c = h.st and h.st.config
  if c then
    for i, name in ipairs(map.MODES) do if name == c.modes[index] then return i end end
  end
  return 1
end

local function modeSet(h, index, value)
  if h.st and map.MODES[value] then
    local modes, nextMode = h.st.config.modes, map.MODES[value]
    local previous = modes[index]
    for i = 1, 3 do
      if i ~= index and modes[i] == nextMode then modes[i] = previous end
    end
    modes[index] = nextMode
    h.st.edited = true
    h.st.message = nil
    h.ctx.rebuild()
  end
end

local function gainGet(h) return h.st and h.st.config.gain or 1 end
local function gainSet(h, _, value)
  if h.st then h.st.config.gain, h.st.message, h.st.edited = value, nil, true end
end
local function applyPress(h)
  if h.st then h.st.applyReq = true end
end

function M.build(ctx, st)
  widgets.dropHandles(st)
  st.statusKey, st.liveText = nil, nil
  local tr, W = ctx.tr, ctx.W
  local q = quick(ctx)
  if not st.config then
    local ok, config = pcall(map.read, api(), q ~= false)
    st.config = ok and config or map.defaults()
    st.loadedQuick = q
  end
  local h = widgets.handle(st, { ctx = ctx, st = st })
  local bl, slots = W:row("", { { x = ctx.profile.pad, w = ctx.profile.w - 2 * ctx.profile.pad } })
  st.apply = form.addButton(bl, slots[1], { text = tr("cm.apply"),
    press = widgets.slot("cm.apply", h, applyPress) })
  local modes = {}
  for i, name in ipairs(map.MODES) do modes[i] = { tr("fm.mode." .. name), i } end
  st.choices = {}
  for i, key in ipairs({ "cm.up", "cm.mid", "cm.down" }) do
    local line = form.addLine(tr(key))
    local slot = W:slot(line)
    st.choices[i] = form.addChoiceField(line, slot, modes,
      widgets.slot("cm.get" .. i, h, modeGet, i), widgets.slot("cm.set" .. i, h, modeSet, i))
  end
  local line = form.addLine(tr("cm.gain"))
  st.gain = form.addChoiceField(line, W:slot(line), {
    { tr("cm.gain.left"), 1 }, { tr("cm.gain.mid"), 2 }, { tr("cm.gain.right"), 3 } },
    widgets.slot("cm.gain.get", h, gainGet), widgets.slot("cm.gain.set", h, gainSet))
  st.status = W:text(nil, "")
  st.live = W:text(nil, "")
  if st.choices[1].focus then st.choices[1]:focus() end
end

function M.wakeup(ctx, st)
  local q = quick(ctx)
  if st.loadedQuick == nil and q ~= nil then
    if not st.edited then
      local ok, config = pcall(map.read, api(), q)
      if ok then st.config = config end
    end
    st.loadedQuick = q
  elseif q ~= nil and st.loadedQuick ~= q then
    st.loadedQuick, st.message = q, "cm.quickChanged"
  end
  local a = api()
  local available = a.getCurve and a.createCurve and a.customType ~= nil
  local valid = map.valid(st.config)
  st.apply:enable(available and valid and q ~= nil)
  if st.applyReq then
    st.applyReq = nil
    local ok, why = map.apply(a, st.config, q)
    st.message = ok and "cm.saved" or "cm.error." .. tostring(why)
  end
  local key = st.message or (not available and "cm.error.api" or q == nil and "cm.wait"
    or not valid and "cm.error.invalid" or "cm.ready")
  if st.statusKey ~= key then ctx.W:setText(st.status, ctx.tr(key)); st.statusKey = key end
  if ctx.radio then
    local R = ctx.radio
    -- Review D: without CH14 the missing value counted as 0 and showed "Stab"
    local mode = q ~= nil and R:has(14) and radio.flightMode(R:value(14), R:value(15), q, R.fullScale)
    local text = ctx.tr("cm.live", { gain = radio.gainPercent(R:value(13), R.fullScale) or "-",
      mode = mode and ctx.tr("fm.mode." .. mode) or "-" })
    if st.liveText ~= text then ctx.W:setText(st.live, text); st.liveText = text end
  end
end

return M
