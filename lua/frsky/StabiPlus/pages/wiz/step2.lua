-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step 2: receiver mounting; only the plan input changes here, step 3 (setup flow: Weiter here) writes it.
local common = use("pages/wiz/common.lua")

local M = {}

M.MOUNTS = {
  { value = 0, title = "opt.mount.hor", sub = "wiz.s2.sub0" },
  { value = 1, title = "opt.mount.horRev", sub = "wiz.s2.sub1" },
  { value = 2, title = "opt.mount.vert", sub = "wiz.s2.sub2" },
  { value = 3, title = "opt.mount.vertRev", sub = "wiz.s2.sub3" },
}

local function selected(ctx, st)
  local m = common.input(ctx, st).mount
  for i, t in ipairs(M.MOUNTS) do
    if t.value == m then return i end
  end
  return 1
end

function M.pick(ctx, st, i)
  local t = M.MOUNTS[i]
  if not t then return end
  local input = common.input(ctx, st)
  if input.mount == t.value then return end
  input.mount = t.value
  common.touch(st)
end

function M.title(ctx)
  return ctx.tr("wiz.s2.title")
end

-- Ethos keeps every callback for good: one getter/setter for the runtime, reaching the page through the slot's handle.
local function mountGet(h)
  return h.st and selected(h.ctx, h.st)
end

local function mountSet(h, _, v)
  if h.st then M.pick(h.ctx, h.st, v) end
end

function M.build(ctx, st)
  local tr = ctx.tr
  st.s2 = st.s2 or {}
  local s2 = st.s2
  if not s2.choices then
    s2.choices = {}
    for i, t in ipairs(M.MOUNTS) do s2.choices[i] = { tr(t.title), i } end
  end
  local line = form.addLine(tr("wiz.s2.label"))
  local slots = form.getFieldSlots(line, { ctx.profile.fieldW })
  local h = common.handle(st, { ctx = ctx, st = st })
  local f = form.addChoiceField(line, slots[1], s2.choices, common.slot("wiz.s2.get", h, mountGet),
    common.slot("wiz.s2.set", h, mountSet))
  common.focus(st, f)
  s2.field = f
  return 1
end

-- FrSky's picture of the detected receiver per mounting (core/products.lua PICS): flat label up, flat label down, on
-- the side with the label to the left (seen from the left of the model, arrow to the nose = left) and to the right.
-- Which of the two FrSky calls "vertical" is still to be measured on the receiver (stage 1).
M.POSE = { [0] = 1, [1] = 2, [2] = 5, [3] = 6 }

-- Pictures of the tiles while the step is shown (paint loads them, leave drops them); false = no file, drawn instead.
local function pictures(ctx, st)
  local s2 = st.s2
  local pre = ctx.caps and ctx.caps.caliPrefix
  local P = s2.pics
  if P and P.pre == pre then return P end
  P = { pre = pre }
  s2.pics = P
  local products = ctx.products
  for i, t in ipairs(M.MOUNTS) do
    local path = products and products.picturePath and products.picturePath(pre, M.POSE[t.value])
    local ok, b = false, nil
    if path and lcd.loadBitmap then ok, b = pcall(lcd.loadBitmap, path) end
    -- Ethos returns a 0x0 bitmap for a missing file instead of nil.
    local okW, bw = false, 0
    if ok and b then okW, bw = pcall(b.width, b) end
    P[i] = (okW and (tonumber(bw) or 0) > 0) and b or false
  end
  return P
end

-- Receiver seen from above, nose up: antennas point forward, plugs backward, label patch shows the side facing up.
local function drawn(i, x, y, w, h, C, sel)
  local m = M.MOUNTS[i].value
  local arrowW = math.max(6, math.floor(w * 0.12))
  common.color(C.text2)
  local ax = x + math.floor(arrowW / 2)
  lcd.drawLine(ax, y + 2, ax, y + h - 1)
  lcd.drawFilledTriangle(ax, y, ax - math.floor(arrowW / 2), y + arrowW, ax + math.floor(arrowW / 2), y + arrowW)
  local bx, bw = x + arrowW + 4, w - arrowW - 4
  local vertical = m >= 2
  local rw = vertical and math.max(8, math.floor(bw * 0.22)) or math.max(12, math.floor(bw * 0.6))
  local rh = math.max(10, math.floor(h * 0.5))
  local rx = bx + math.floor((bw - rw) / 2)
  local ry = y + math.floor((h - rh) / 2)
  common.color(C.fill)
  lcd.drawFilledRectangle(rx, ry, rw, rh)
  common.color(sel and C.accent or C.stroke)
  lcd.drawRectangle(rx, ry, rw, rh)
  local ant = math.min(ry - y, math.floor(h * 0.2))
  lcd.drawLine(rx + 2, ry, rx + 2 - math.min(4, rx + 2 - bx), ry - ant)
  lcd.drawLine(rx + rw - 3, ry, rx + rw - 3 + math.min(4, bx + bw - (rx + rw - 3) - 1), ry - ant)
  local plugs = math.min(3, math.max(1, math.floor(rw / 6)))
  local stepW = math.floor(rw / (plugs + 1))
  local ph = math.min(y + h - (ry + rh), math.max(2, math.floor(h * 0.08)))
  for k = 1, plugs do
    lcd.drawFilledRectangle(rx + k * stepW - 1, ry + rh, 3, ph)
  end
  common.color(C.accent)
  if m == 0 then
    lcd.drawFilledRectangle(rx + 3, ry + 3, rw - 6, math.max(2, math.floor(rh * 0.35)))
  elseif m == 1 then
    lcd.drawRectangle(rx + 3, ry + 3, rw - 6, math.max(2, math.floor(rh * 0.35)))
  elseif m == 2 then
    lcd.drawFilledRectangle(rx + 1, ry + 3, 3, rh - 6)
  else
    lcd.drawFilledRectangle(rx + rw - 4, ry + 3, 3, rh - 6)
  end
end

-- The manual's note for the detected receiver; without caps or products the generic text.
function M.hintKey(ctx)
  local products = ctx.products
  if not (products and products.mountHintKey) then return "wiz.s2.hint" end
  return products.mountHintKey(ctx.caps)
end

function M.paint(ctx, st)
  local area = st.area
  if not area then return end
  local p, tr = ctx.profile, ctx.tr
  local lh = common.textH(p.fonts.small)
  local hintH = 2 * lh + p.gap
  st.s2 = st.s2 or {}
  local P = pictures(ctx, st)
  -- FrSky's pictures get all the room above the hint; the drawn receivers stay compact
  local tileH = area.h - hintH
  if not P[1] then tileH = math.min(tileH, p.size == "L" and 170 or 130) end
  local items = {}
  for i, t in ipairs(M.MOUNTS) do items[i] = { title = tr(t.title), sub = tr(t.sub) } end
  st.s2.tiles = common.tiles(ctx, { x = area.x, y = area.y, w = area.w, h = tileH }, items, selected(ctx, st),
    function(i, x, y, w, h, C, sel)
      local b = P[i]
      if not b then return drawn(i, x, y, w, h, C, sel) end
      local bw, bh = b:width(), b:height()
      local s = math.min(w / bw, h / bh)
      local dw, dh = math.floor(bw * s), math.floor(bh * s)
      lcd.drawBitmap(x + math.floor((w - dw) / 2), y + math.floor((h - dh) / 2), b, dw, dh)
    end)
  if #st.s2.tiles > 0 then
    lcd.font(p.fonts.small)
    common.color(common.colors().text2)
    common.wrapped(area.x, area.y + tileH + p.gap, area.w, area.y + area.h, tr(M.hintKey(ctx)))
  end
end

function M.event(ctx, st, category, value, x, y)
  if not common.isTouch(category, value) then return nil end
  local i = common.hit(st.s2 and st.s2.tiles, x, y)
  if not i then return nil end
  M.pick(ctx, st, i)
  lcd.invalidate()
  return true
end

-- Weiter writes the plan in the setup flow: a plan that does not solve would make it a button without effect.
function M.canNext(ctx, st)
  if not (ctx and st) then return true end
  local res = common.result(ctx, st)
  return res == nil or res.ok ~= false
end

function M.leave(ctx, st)
  if st.s2 then st.s2.pics = nil end
end

return M
