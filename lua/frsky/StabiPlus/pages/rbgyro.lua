-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- RB-35(S) / RB-25(S): gyro mode switch channel, mode per switch position, gain channel and heading hold gains of each
-- stabilizer group (0xBA-0xBC / 0xD4-0xD6 on 0x0C30, core/layout.lua rbxDefs). One group at a time to save memory.
local M = {}

local widgets = use("ui/widgets.lua")

-- Ethos keeps every callback for good: one closure per key, reaching the page only via CUR.h (emptied on leave).
local CUR = {}
local GET, SET = {}, {}

local function defOf(key)
  local h = CUR.h
  return h and h.ctx.layout and h.ctx.layout.defs[key]
end

local function getter(key)
  GET[key] = GET[key] or function()
    local h, def = CUR.h, defOf(key)
    local v = h and def and widgets.read(h.ctx.regs, def)
    if v == nil then return def and def.min or 0 end
    return v
  end
  return GET[key]
end

local function setter(key)
  SET[key] = SET[key] or function(v)
    local h, def = CUR.h, defOf(key)
    if h and def and widgets.read(h.ctx.regs, def) ~= nil then h.ctx.engine:set(def, v) end
  end
  return SET[key]
end

local function groupGet()
  local h = CUR.h
  return h and h.st.group or 1
end

local function groupSet(v)
  local h = CUR.h
  if not h or h.st.group == v then return end
  h.st.group = v
  h.ctx.rebuild()
end

local function trySet(field, method, ...)
  if field and field[method] then pcall(field[method], field, ...) end
end

function M.title(ctx) return ctx.tr("page.rbgyro") end

local function defs(ctx, st)
  local L = ctx.layout
  return L and L.rbx and L.rbx[st.group or 1] or {}
end

function M.addrs(ctx, st)
  local list, seen = {}, {}
  for _, def in ipairs(defs(ctx, st or {})) do
    if not seen[def.addr] then
      seen[def.addr] = true
      list[#list + 1] = def.addr
    end
  end
  return list
end

function M.build(ctx, st)
  local tr = ctx.tr
  CUR.h = { ctx = ctx, st = st }
  st.fields = {}
  local L = ctx.layout
  if not (L and L.rbx) then
    form.addStaticText(form.addLine(tr("rbg.none")), nil, "")
    return
  end
  if not L.rbx[st.group or 1] then st.group = 1 end
  st.group = st.group or 1
  if L.rbx[2] then
    form.addChoiceField(form.addLine(tr("rbg.group")), nil, { { tr("rx.g1"), 1 }, { tr("rx.g2"), 2 } }, groupGet,
      groupSet)
  end
  ctx.W:para(tr(st.dead and "rbg.dead" or "rbg.hint"))
  for _, def in ipairs(defs(ctx, st)) do
    local line = form.addLine(tr(def.labelKey, def.labelParams))
    local f
    if def.kind == "choice" then
      f = form.addChoiceField(line, nil, widgets.choices(def, tr), getter(def.key), setter(def.key))
    else
      f = form.addNumberField(line, nil, def.min, def.max, getter(def.key), setter(def.key))
      trySet(f, "enableInstantChange", false)
      if def.ch then
        trySet(f, "text", function(v) return "CH" .. (v + 1) end)
      elseif def.unit then
        trySet(f, "suffix", def.unit)
      end
    end
    trySet(f, "enable", false)
    st.fields[#st.fields + 1] = { field = f, def = def, on = false }
  end
  st.rev = nil
end

-- Fields open once their register is read and closed while it is written, as on the other value pages.
function M.wakeup(ctx, st)
  if not st.fields or st.rev == ctx.regs.rev then return end
  st.rev = ctx.regs.rev
  -- Registers the box never answers: say so instead of grey fields without a word.
  if not st.dead and ctx.regs.dead then
    for _, f in ipairs(st.fields) do
      if ctx.regs:dead(f.def.addr) then
        st.dead = true
        ctx.rebuild()
        return
      end
    end
  end
  for _, f in ipairs(st.fields) do
    local s = ctx.engine:addrState(f.def.addr)
    local on = widgets.read(ctx.regs, f.def) ~= nil and not s.writing
    if on ~= f.on then
      f.on = on
      trySet(f.field, "enable", on)
    end
  end
end

function M.leave(ctx, st)
  st.fields = nil
  CUR.h = nil
end

return M
