-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Receiver page: device facts, RF module, gyro mode and ADV configuration (0xA4), group status, links.
local M = {}

local widgets = use("ui/widgets.lua")
local deviceLib = use("core/device.lua")

local GROUP_RANGE = { [1] = "CH1-CH6", [2] = "CH7-CH11" }
local STAB_CH = { [1] = { 1, 2, 4, 5, 6 }, [2] = { 7, 8, 9, 10, 11 } }

-- Values that only belong on the bench with RB Mixer get a confirmation first.
local function needsConfirm(def, v)
  return (def.key == "basic.adv" and v == 1) or (def.key == "basic.gyro" and v == 2)
end

local function confirmYes(d)
  if d.ctx then d.ctx.engine:set(d.def, d.v) end
  return true
end

-- Ethos preselects the last button, so Cancel goes there and the write needs a deliberate choice.
local function confirm(h, def, v)
  local ctx = h.ctx
  local tr = ctx.tr
  local kind = def.key == "basic.adv" and "adv" or "gyroAdv"
  local d = widgets.dialogHandle(h.st, { ctx = ctx, def = def, v = v })
  ctx.dialog({ title = tr("rx.confirm." .. kind .. ".title"), message = tr("rx.confirm." .. kind .. ".msg"),
    buttons = {
      { label = tr("rx.confirm.yes"), action = widgets.slot("rx.confirm.yes", d, confirmYes) },
      { label = tr("app.cancel"), action = widgets.dismiss },
    } })
end

local function fullRow(ctx, text)
  return (ctx.W:text(nil, text))
end

local function groupText(ctx, g)
  local tr, L = ctx.tr, ctx.layout
  if not (L.groups and L.groups[g]) then return tr("rx.groupMissing") end
  local def = L.defs["g" .. g .. ".stab"]
  local v = widgets.read(ctx.regs, def)
  if v == nil then
    local cell = ctx.regs:get(def.addr)
    return tr(cell.err and "rx.notRead" or "rx.reading")
  end
  return tr("rx.groupVal", { range = GROUP_RANGE[g], state = tr(v == 1 and "opt.on" or "opt.off") })
end

-- Stabilized inputs that have no servo output on this receiver (they need pin mapping).
function M.outputsText(ctx)
  local tr = ctx.tr
  local pins = ctx.caps and ctx.caps.pins
  if not pins then return tr("rx.outputsUnknown") end
  local used = {}
  local ps = ctx.planState
  if ps and ps.result and ps.result.channels then
    for ch, c in pairs(ps.result.channels) do
      if c.stab then used[#used + 1] = ch end
    end
  else
    for _, ch in ipairs(STAB_CH[1]) do used[#used + 1] = ch end
    local g2 = ctx.layout.defs["g2.stab"]
    if g2 and widgets.read(ctx.regs, g2) == 1 then
      for _, ch in ipairs(STAB_CH[2]) do used[#used + 1] = ch end
    end
  end
  table.sort(used)
  local over = {}
  for _, ch in ipairs(used) do
    if ch > pins then over[#over + 1] = "CH" .. ch end
  end
  if #over == 0 then return tr("rx.outputsOk", { pins = pins }) end
  return tr("rx.outputsOver", { pins = pins, channels = table.concat(over, ", ") })
end

local function advText(ctx)
  local def = ctx.layout.defs["basic.adv"]
  if def and widgets.read(ctx.regs, def) == 1 then return ctx.tr("rx.advOn") end
  return ctx.tr("rx.advSub")
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local NONE = {}
local function cur() return CUR.h or NONE end

local function getModule()
  local c = cur().ctx
  return c and c.module or 0
end

local function setModule(v)
  local c = cur().ctx
  if c and v ~= c.module then c.setModule(v) end
end

local BASIC = { "basic.gyro", "basic.adv" }
local GET, SET, PRESS = {}, {}, {}
for _, key in ipairs(BASIC) do
  GET[key] = function()
    local h = cur()
    local c = h.ctx
    local def = c and c.layout.defs[key]
    local v = def and widgets.read(c.regs, def)
    if v == nil then return h.fallback and h.fallback[key] or 0 end
    return v
  end
  SET[key] = function(v)
    local h = cur()
    local c = h.ctx
    local def = c and c.layout.defs[key]
    if not def or widgets.read(c.regs, def) == nil then return end
    if needsConfirm(def, v) then confirm(h, def, v) else c.engine:set(def, v) end
  end
end
for _, page in ipairs({ "calib6", "diagnose", "rbbox", "rbgyro" }) do
  PRESS[page] = function()
    local h = cur()
    if h.st == nil then return end
    h.st.focus = page
    h.ctx.nav.push(page)
  end
end

-- Ethos keeps every option table it gets, so the lists are built once per session.
local function choiceLists(ctx)
  local cache = ctx.cache or {}
  local c = cache.rxChoices
  if not c then
    c = { modules = { { ctx.tr("app.module.int"), 0 }, { ctx.tr("app.module.ext"), 1 } }, byDef = {} }
    cache.rxChoices = c
  end
  return c
end

local function choicesOf(ctx, def)
  local byDef = choiceLists(ctx).byDef
  local list = byDef[def]
  if not list then
    list = widgets.choices(def, ctx.tr)
    byDef[def] = list
  end
  return list
end

-- Ethos needs a value while the register is unknown: the default when it is a choice, else the first one.
local function placeholder(def, choices)
  for _, o in ipairs(choices) do
    if o[2] == def.default then return o[2] end
  end
  return choices[1] and choices[1][2] or 0
end

local function refreshEnabled(ctx, st)
  for _, b in ipairs(st.basicFields or {}) do
    local on = widgets.read(ctx.regs, b.def) ~= nil
    if on ~= b.on then
      b.on = on
      if b.field.enable then b.field:enable(on) end
    end
  end
end

function M.title(ctx)
  return ctx.tr("page.receiver")
end

function M.addrs(ctx)
  local L = ctx.layout
  local list = {}
  if L.basic then list[#list + 1] = 0xA4 end
  for g = 1, 2 do
    if L.groups and L.groups[g] then list[#list + 1] = L.slotAddr(g, 0) end
  end
  return list
end

function M.build(ctx, st)
  local tr, L = ctx.tr, ctx.layout
  local dev = ctx.device or {}
  st.fields = {}
  local f = st.fields

  form.addStaticText(form.addLine(tr("rx.type")), nil, dev.product and dev.product.name or "?")
  form.addStaticText(form.addLine(tr("rx.fw")), nil, dev.fwText or "?")
  fullRow(ctx, tr("rx.fwSub", { min = table.concat(deviceLib.MIN_FW, ".") }))

  widgets.dropHandles(st)
  local h = widgets.handle(st, { st = st, ctx = ctx, fallback = {} })
  CUR.h = h
  local mline = form.addLine(tr("app.module"))
  form.addChoiceField(mline, nil, choiceLists(ctx).modules, getModule, setModule)

  -- The setters ask before the bench-only values are written; fields stay disabled until their value is read.
  st.basicFields = {}
  if L.basic then
    for i, key in ipairs(BASIC) do
      local def = L.defs[key]
      local choices = choicesOf(ctx, def)
      h.fallback[key] = placeholder(def, choices)
      local field = form.addChoiceField(form.addLine(tr(def.labelKey)), nil, choices, GET[key], SET[key])
      if field then st.basicFields[#st.basicFields + 1] = { field = field, def = def } end
      if i == 1 then fullRow(ctx, tr("rx.gyroSub")) end
    end
    refreshEnabled(ctx, st)
    f.adv = fullRow(ctx, advText(ctx))
  else
    local p = dev.product
    local box = p and p.family == 3 and (p.id == 22 or p.id == 23)
    fullRow(ctx, tr(box and "rx.boxBasic" or "rx.noBasic"))
  end

  f.g1 = form.addStaticText(form.addLine(tr("rx.g1")), nil, groupText(ctx, 1))
  f.g2 = form.addStaticText(form.addLine(tr("rx.g2")), nil, groupText(ctx, 2))
  f.out = fullRow(ctx, M.outputsText(ctx))

  local caps = ctx.caps or {}
  -- RB-35(S)/RB-25(S): outputs, failsafe and gyro memory sit on the box's own address (pages/rbbox.lua).
  local isBox = dev.product and dev.product.family == 3 and (dev.product.id == 22 or dev.product.id == 23)
  -- Whole line for the links: in the value half "6-Achs-Kalibrierung" and "Diagnose (nur lesen)" were cut (sim).
  local line, slots = ctx.W:row("", ctx.W:spread((caps.cali6 and 1 or 0) + 1))
  local links = {}
  local function link(rect, key, page)
    links[page] = form.addButton(line, rect, { text = tr(key), press = PRESS[page] })
  end
  if caps.cali6 then link(slots[1], "rx.cali6", "calib6") end
  link(slots[#slots], "rx.diag", "diagnose")
  -- The box pages get a line of their own: four buttons in one line do not fit on the X10/X12 (size S).
  if isBox then
    line, slots = ctx.W:row("", ctx.W:spread(caps.rbx and 2 or 1))
    link(slots[1], "rx.rbbox", "rbbox")
    if caps.rbx then link(slots[2], "rx.rbgyro", "rbgyro") end
  end
  -- Back from a linked page the pressed button keeps the focus, as on the start page (rotary radios).
  local back = st.focus and links[st.focus]
  if back and back.focus then back:focus() end
  st.rev = nil
end

function M.wakeup(ctx, st)
  if st.rev == ctx.regs.rev or not st.fields then return end
  st.rev = ctx.regs.rev
  refreshEnabled(ctx, st)
  local f, W = st.fields, ctx.W
  W:setText(f.adv, advText(ctx))
  W:setText(f.g1, groupText(ctx, 1))
  W:setText(f.g2, groupText(ctx, 2))
  W:setText(f.out, M.outputsText(ctx))
end

function M.leave(ctx, st)
  st.basicFields = nil
  widgets.dropHandles(st)
end

return M
