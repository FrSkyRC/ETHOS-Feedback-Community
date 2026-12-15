-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step 1: wing type; only the plan input changes here, the receiver is written in step 3.
local common = use("pages/wiz/common.lua")

local M = {}

M.TYPES = {
  { tail = "cross", title = "opt.wing.normal", sub = "wiz.s1.normalSub" },
  { tail = "v", title = "opt.wing.vtail", sub = "wiz.s1.vtailSub" },
  { tail = "none", title = "wiz.s1.flying", sub = "wiz.s1.deltaSub" },
}

local function selected(ctx, st)
  local tail = common.input(ctx, st).tail
  for i, t in ipairs(M.TYPES) do
    if t.tail == tail then return i end
  end
  return 1
end

function M.pick(ctx, st, i)
  local t = M.TYPES[i]
  if not t then return end
  local input = common.input(ctx, st)
  if input.tail == t.tail then return end
  common.setTail(input, t.tail)
  common.touch(st)
end

function M.title(ctx)
  return ctx.tr("wiz.s1.title")
end

-- Ethos keeps every callback for good: one getter/setter for the runtime, reaching the page through the slot's handle.
local function typeGet(h)
  return h.st and selected(h.ctx, h.st)
end

local function typeSet(h, _, v)
  if h.st then M.pick(h.ctx, h.st, v) end
end

function M.build(ctx, st)
  local tr = ctx.tr
  st.s1 = st.s1 or {}
  local s1 = st.s1
  if not s1.choices then
    s1.choices = {}
    for i, t in ipairs(M.TYPES) do s1.choices[i] = { tr(t.title), i } end
  end
  local line = form.addLine(tr("wiz.s1.label"))
  local slots = form.getFieldSlots(line, { ctx.profile.fieldW })
  local h = common.handle(st, { ctx = ctx, st = st })
  local f = form.addChoiceField(line, slots[1], s1.choices, common.slot("wiz.s1.get", h, typeGet),
    common.slot("wiz.s1.set", h, typeSet))
  common.focus(st, f)
  s1.field = f
  return 1
end

-- Tail pictures scaled into the tile (common.TAIL_PICS); missing files leave the tile text only.
M.PICS = common.TAIL_PICS
local function icon(i, x, y, w, h)
  common.picture(M.PICS[i], x, y, w, h)
end

function M.paint(ctx, st)
  local area = st.area
  if not area then return end
  local p, tr = ctx.profile, ctx.tr
  local sel = selected(ctx, st)
  local tileH = math.min(area.h, p.size == "L" and 170 or 130)
  local items = {}
  for i, t in ipairs(M.TYPES) do items[i] = { title = tr(t.title), sub = tr(t.sub) } end
  st.s1 = st.s1 or {}
  st.s1.tiles = common.tiles(ctx, { x = area.x, y = area.y, w = area.w, h = tileH }, items, sel, icon)
end

function M.event(ctx, st, category, value, x, y)
  if not common.isTouch(category, value) then return nil end
  local i = common.hit(st.s1 and st.s1.tiles, x, y)
  if not i then return nil end
  M.pick(ctx, st, i)
  lcd.invalidate()
  return true
end

function M.canNext()
  return true
end

return M
