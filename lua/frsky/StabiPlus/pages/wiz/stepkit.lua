-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Shared helpers for the wizard steps after the servo plan: plan lookup, live radio state, painted text, drawings.
local M = {}

local profileLib = use("ui/profile.lua")
local widgets = use("ui/widgets.lua")
local textLib = use("ui/text.lua")

-- Ethos keeps every callback for the Lua lifetime: steps reach page data only through this droppable handle.
M.handle = widgets.handle
M.slot, M.dismiss, M.dialogHandle = widgets.slot, widgets.dismiss, widgets.dialogHandle

---------------------------------------------------------------------------------------------------------------------
-- State and data

-- Each step keeps its data under its own key so steps never clash inside the shared wizard state.
function M.state(st, key)
  local s = st[key]
  if s == nil then
    s = {}
    st[key] = s
  end
  return s
end

local solved = setmetatable({}, { __mode = "k" })

local function isResult(t)
  return type(t) == "table" and t.conflicts ~= nil and type(t.channels) == "table"
end

-- The wizard's plan (steps 1-3 via pages/wiz/common.lua), else ctx.planState {input, result} or a bare input.
function M.plan(ctx, st)
  if st.planInput ~= nil then
    local okC, common = pcall(use, "pages/wiz/common.lua")
    if okC and type(common) == "table" and common.result then
      local ok, res = pcall(common.result, ctx, st)
      if ok and isResult(res) then return res end
    end
  end
  local src = st.planResult or ctx.planState
  if type(src) ~= "table" then return nil end
  if isResult(src) then return src end
  if isResult(src.result) then return src.result end
  local hit = solved[src]
  if hit then return hit end
  local input = src
  if type(src.input) == "table" then input = src.input elseif type(src.plan) == "table" then input = src.plan end
  if not (ctx.plan and ctx.plan.solve) then return nil end
  local ok, res = pcall(ctx.plan.solve, input, ctx.caps)
  if not ok or type(res) ~= "table" then return nil end
  solved[src] = res
  return res
end

function M.def(ctx, key)
  return ctx.layout and ctx.layout.defs and ctx.layout.defs[key]
end

function M.value(ctx, key)
  local def = M.def(ctx, key)
  if not def then return nil end
  return widgets.read(ctx.regs, def)
end

-- Group 2 counts as on when the plan says so or the receiver already has it switched on.
function M.groupOn(ctx, st, g)
  if g == 1 then return M.def(ctx, "g1.stab") ~= nil end
  if not M.def(ctx, "g2.stab") then return false end
  local p = M.plan(ctx, st)
  if p and p.group2On then return true end
  return M.value(ctx, "g2.stab") == 1
end

function M.groups(ctx, st)
  local list = {}
  for g = 1, 2 do
    if M.groupOn(ctx, st, g) then list[#list + 1] = g end
  end
  return list
end

function M.want(ctx, keys)
  local addrs, seen = {}, {}
  for _, key in ipairs(keys) do
    local def = M.def(ctx, key)
    if def and not seen[def.addr] then
      seen[def.addr] = true
      addrs[#addrs + 1] = def.addr
    end
  end
  if #addrs > 0 and ctx.engine then ctx.engine:want(addrs) end
end

function M.now(ctx)
  if ctx.engine and ctx.engine.clock then return ctx.engine.clock() end
  return os.clock()
end

-- Short surface name used for row labels and sender channel names.
function M.shortName(tr, c)
  if not c then return "" end
  if c.func == "extra" and c.name and c.name ~= "" then return c.name end
  local key = "wizb.name." .. tostring(c.role or c.func or "")
  local text = tr(key)
  if text == key then return tr("role." .. tostring(c.role or c.func or "")) end
  return text
end

-- Flight mode via core/radio so every page decodes CH14/CH15 the same way; unread quick counts as ON (FrSky default).
function M.mode(ctx)
  local r = ctx.radio
  if not (r and r.value) then return nil end
  local ok14, v14 = pcall(r.value, r, 14)
  local ok15, v15 = pcall(r.value, r, 15)
  if not ok14 or type(v14) ~= "number" then return nil end
  if not ok15 or type(v15) ~= "number" then v15 = 0 end
  local quick = M.value(ctx, "g1.quick")
  return use("core/radio.lua").flightMode(v14, v15, quick == nil or quick == 1, r.fullScale)
end

-- CH13 gain through radio:gainCheck (code "ok"|"zero"|"missing") and its amount 0..100 % to either side.
function M.gain(ctx)
  local r = ctx.radio
  if not (r and r.gainCheck) then return "missing", 0 end
  local ok, g = pcall(r.gainCheck, r)
  if not ok or type(g) ~= "table" then return "missing", 0 end
  return g.code, use("core/radio.lua").gainPercent(g.value, r.fullScale) or 0
end

-- The receiver corrects only in a stabilizing mode with gain on CH13; without that a direction test shows nothing.
function M.active(mode, gainCode)
  return (mode == "level" or mode == "stab") and gainCode == "ok"
end

-- Shared motor line of the steps that move the model by hand: always a warning, the script cannot see the motor.
M.MOTOR_KEY = "wizb.s4.motor"

-- Paints the motor warning (icon and wrapped text in the small font) at x, y; returns the height used.
function M.motorWarning(ctx, x, y, w, maxY)
  M.font(ctx, "small")
  local lh = M.lineH()
  if maxY and y + lh > maxY then return 0 end
  local icon = math.max(8, lh - 4)
  M.icon(ctx, "warn", x, y + 2, icon)
  M.color(M.pal(ctx).text)
  return M.para(x + icon + 4, y, ctx.tr(M.MOTOR_KEY), w - icon - 4, maxY)
end

---------------------------------------------------------------------------------------------------------------------
-- Form helpers

-- Static text setter that touches the field only when the text really changes.
function M.setText(field, cache, key, text)
  text = tostring(text or "")
  if cache[key] == text then return false end
  cache[key] = text
  if field and field.value then field:value(textLib.clean(text)) end
  return true
end

-- Same contract as common.focus: the frame only falls back to Weiter when no step field took the focus.
function M.focus(st, field)
  if not (field and field.focus) then return false end
  field:focus()
  st.focusSet = true
  return true
end

function M.setEnabled(field, cache, key, on)
  on = on and true or false
  if cache[key] == on then return end
  cache[key] = on
  if field and field.enable then field:enable(on) end
end

function M.button(line, rect, text, press)
  return form.addButton(line, rect, { text = text, press = press })
end

-- Same measure as the frame and steps 1-3, so every wizard button gets the same margin.
function M.buttonW(ctx, text)
  return use("pages/wiz/common.lua").buttonW(ctx, text)
end

---------------------------------------------------------------------------------------------------------------------
-- Painting

function M.pal(ctx)
  local p = ctx.profile or {}
  return p.palette or {}
end

function M.color(hex)
  lcd.color(profileLib.rgb(hex or 0xFFFFFF))
end

local curFont = nil

function M.font(ctx, name)
  local f = ctx.profile and ctx.profile.fonts and ctx.profile.fonts[name]
  if f then lcd.font(f) end
  curFont = f
end

-- Region below the form lines; the frame may reserve its own region through st.area or st.footerH.
function M.area(ctx, st)
  if type(st.area) == "table" then return st.area end
  local w, h = lcd.getWindowSize()
  local top = 0
  if form.height then
    local ok, fh = pcall(form.height)
    if ok and type(fh) == "number" then top = fh end
  end
  local pad = (ctx.profile and ctx.profile.pad) or 8
  local bottom = h - (st.footerH or 0)
  return { x = pad, y = top + 4, w = w - 2 * pad, h = bottom - top - 8 }
end

local function measure(s)
  return (lcd.getTextSize(s))
end

-- Cutting a long text costs thousands of instructions; every repaint reuses the result for the same font and width.
local fitCache, fitCount = {}, 0
local MAX_FITS = 64

function M.fit(text, maxW)
  text = textLib.clean(text)
  if maxW <= 0 then return "" end
  local key = curFont and (tostring(curFont) .. ":" .. maxW .. ":" .. text)
  local hit = key and fitCache[key]
  if hit then return hit end
  local s = textLib.fit(text, maxW, measure)
  if key then
    if fitCount >= MAX_FITS then fitCache, fitCount = {}, 0 end
    fitCache[key] = s
    fitCount = fitCount + 1
  end
  return s
end

-- Draws one line of text clipped to maxW; returns the height used (0 when it does not fit vertically).
function M.text(x, y, text, maxW, maxY)
  local s = M.fit(text, maxW)
  local _, th = lcd.getTextSize(s ~= "" and s or "Ag")
  if s == "" or (maxY and y + th > maxY) then return 0 end
  lcd.drawText(x, y, s)
  return th
end

function M.lineH()
  local _, th = lcd.getTextSize("Ag")
  return th or 14
end

-- Words of a text with their widths in the current font: line breaks for any width then need no more measuring.
function M.words(text)
  local list = { n = 0, space = measure(" ") }
  for _, w in ipairs(textLib.words(textLib.clean(tostring(text or "")))) do
    list.n = list.n + 1
    list[list.n] = { w, measure(w) }
  end
  return list
end

-- maxW is a width or a function of the line number (lines beside a drawing and below it differ).
local function widthOf(maxW, k)
  if type(maxW) == "function" then return maxW(k) end
  return maxW
end

-- Greedy line breaks of measured words at maxW; only the count, so trying several widths stays cheap.
function M.countLines(ws, maxW)
  local n, curW = 1, nil
  for i = 1, ws.n do
    local ww = ws[i][2]
    if curW and curW + ws.space + ww <= widthOf(maxW, n) then
      curW = curW + ws.space + ww
    else
      if curW then n = n + 1 end
      curW = ww
    end
  end
  return n
end

-- The lines countLines counted; a single word wider than its line is cut (current font must be the words' font).
function M.breakLines(ws, maxW)
  local lines, cur, curW = {}, nil, 0
  for i = 1, ws.n do
    local w, ww = ws[i][1], ws[i][2]
    local lw = widthOf(maxW, #lines + 1)
    if cur and curW + ws.space + ww <= lw then
      cur, curW = cur .. " " .. w, curW + ws.space + ww
    else
      if cur then
        lines[#lines + 1] = cur
        lw = widthOf(maxW, #lines + 1)
      end
      cur, curW = w, ww
      if ww > lw then cur = M.fit(w, lw) end
    end
  end
  lines[#lines + 1] = cur or ""
  return lines
end

-- Cached word wrap for paint, which repeats the same texts on every refresh (bounded, text and number keys).
local wrapCache, wrapCount = {}, 0

function M.wrap(text, maxW)
  text = textLib.clean(tostring(text or ""))
  if maxW <= 0 then return { "" } end
  local key = curFont and (tostring(curFont) .. ":" .. maxW .. ":" .. text)
  local hit = key and wrapCache[key]
  if hit then return hit end
  local lines = measure(text) <= maxW and { text } or M.breakLines(M.words(text), maxW)
  if key then
    if wrapCount >= MAX_FITS then wrapCache, wrapCount = {}, 0 end
    wrapCache[key] = lines
    wrapCount = wrapCount + 1
  end
  return lines
end

-- Draws lines one below the other while they fit above maxY; returns the height used.
function M.drawLines(x, y, lines, maxY)
  local lh = M.lineH()
  local used = 0
  for _, s in ipairs(lines) do
    if maxY and y + used + lh > maxY then break end
    if s ~= "" then lcd.drawText(x, y + used, s) end
    used = used + lh
  end
  return used
end

-- Word-wrapped text within maxW; returns the height used (text.fit's ".." stays for single overlong words only).
function M.para(x, y, text, maxW, maxY)
  return M.drawLines(x, y, M.wrap(text, maxW), maxY)
end

-- Status icons from the design: ok = filled accent circle, warn = orange triangle, open = hollow grey circle.
function M.icon(ctx, kind, x, y, size)
  local pal = M.pal(ctx)
  local r = math.floor(size / 2)
  local cx, cy = x + r, y + r
  if kind == "ok" then
    M.color(pal.accent)
    lcd.drawFilledCircle(cx, cy, r)
    M.color(pal.onAccent)
    lcd.drawLine(cx - r + 3, cy, cx - 1, cy + r - 4)
    lcd.drawLine(cx - 1, cy + r - 4, cx + r - 3, cy - r + 4)
  elseif kind == "warn" then
    M.color(pal.warn or 0xF0A030)
    lcd.drawFilledTriangle(cx, y, x + size, y + size, x, y + size)
    M.color(0x1A1206)
    lcd.drawLine(cx, y + math.floor(size * 0.35), cx, y + math.floor(size * 0.7))
  else
    M.color(pal.muted or 0x5D6673)
    lcd.drawCircle(cx, cy, r)
  end
end

function M.bar(ctx, x, y, w, h, frac)
  local pal = M.pal(ctx)
  M.color(pal.line or 0x2A2F37)
  lcd.drawFilledRectangle(x, y, w, h)
  local fw = math.floor(w * math.max(0, math.min(1, frac or 0)))
  if fw > 0 then
    M.color(pal.accent or 0xFFB638)
    lcd.drawFilledRectangle(x, y, fw, h)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Vector drawings in a 220 x 130 design box (same coordinates as the mockup SVGs), scaled into a screen box.
-- Ethos stops a callback after a fixed instruction count, so a drawing is computed once into an op list and replayed.

local VB_W, VB_H = 220, 130

local function frame(x, y, w, h)
  local s = math.min(w / VB_W, h / VB_H)
  local ox = x + math.floor((w - VB_W * s) / 2)
  local oy = y + math.floor((h - VB_H * s) / 2)
  return { s = s, ox = ox, oy = oy, x0 = x, y0 = y, x1 = x + w, y1 = y + h, rot = 0, cx = 0, cy = 0, ca = 1, sa = 0,
    ops = {} }
end

-- Positive angles turn clockwise on screen (y grows downwards), like SVG rotate(); sin/cos once per rotation.
local function rotate(T, deg, cx, cy)
  T.rot, T.cx, T.cy = deg, cx or 0, cy or 0
  local a = math.rad(deg)
  T.ca, T.sa = math.cos(a), math.sin(a)
end

local function pt(T, px, py)
  if T.rot ~= 0 then
    local dx, dy = px - T.cx, py - T.cy
    px = T.cx + dx * T.ca - dy * T.sa
    py = T.cy + dx * T.sa + dy * T.ca
  end
  local sx = math.floor(T.ox + px * T.s + 0.5)
  local sy = math.floor(T.oy + py * T.s + 0.5)
  if sx < T.x0 then sx = T.x0 elseif sx > T.x1 then sx = T.x1 end
  if sy < T.y0 then sy = T.y0 elseif sy > T.y1 then sy = T.y1 end
  return sx, sy
end

local function op(T, ...)
  T.ops[#T.ops + 1] = { ... }
end

local function color(T, hex)
  op(T, "c", hex)
end

-- Design points to screen points, once per shape.
local function screen(T, pts)
  local out = {}
  for i = 1, #pts - 1, 2 do
    out[i], out[i + 1] = pt(T, pts[i], pts[i + 1])
  end
  return out
end

local function line(T, x1, y1, x2, y2)
  local a, b = pt(T, x1, y1)
  local c, d = pt(T, x2, y2)
  op(T, "l", a, b, c, d)
end

local function fillPoly(T, sp)
  local n = #sp // 2
  for i = 2, n - 1 do
    op(T, "t", sp[1], sp[2], sp[2 * i - 1], sp[2 * i], sp[2 * i + 1], sp[2 * i + 2])
  end
end

local function strokePoly(T, sp, closed)
  local n = #sp // 2
  for i = 1, n - 1 do op(T, "l", sp[2 * i - 1], sp[2 * i], sp[2 * i + 1], sp[2 * i + 2]) end
  if closed and n > 2 then op(T, "l", sp[2 * n - 1], sp[2 * n], sp[1], sp[2]) end
end

-- Thick stroke as one quad (two triangles) so it stays visible at small scales.
local function thick(T, x1, y1, x2, y2, width)
  local dx, dy = x2 - x1, y2 - y1
  local len = math.sqrt(dx * dx + dy * dy)
  if len == 0 then return end
  local nx, ny = -dy / len * width / 2, dx / len * width / 2
  fillPoly(T, screen(T, { x1 + nx, y1 + ny, x2 + nx, y2 + ny, x2 - nx, y2 - ny, x1 - nx, y1 - ny }))
end

local function shape(T, pal, pts)
  local sp = screen(T, pts)
  color(T, pal.fill)
  fillPoly(T, sp)
  color(T, pal.stroke)
  strokePoly(T, sp, true)
end

local function rect(x, y, w, h)
  return { x, y, x + w, y, x + w, y + h, x, y + h }
end

local function quad(p0x, p0y, p1x, p1y, p2x, p2y, steps)
  local pts = {}
  for i = 0, steps do
    local t = i / steps
    local u = 1 - t
    pts[#pts + 1] = u * u * p0x + 2 * u * t * p1x + t * t * p2x
    pts[#pts + 1] = u * u * p0y + 2 * u * t * p1y + t * t * p2y
  end
  return pts
end

local function dashed(T, x1, x2, y)
  local x = x1
  while x < x2 do
    line(T, x, y, math.min(x + 6, x2), y)
    x = x + 12
  end
end

-- Movement arrow: the curve drawn twice one pixel apart instead of a triangle strip.
local function arrowCurve(T, pal, curve, head)
  color(T, pal.move)
  local sp = screen(T, curve)
  strokePoly(T, sp, false)
  for i = 2, #sp, 2 do sp[i] = sp[i] + 1 end
  strokePoly(T, sp, false)
  strokePoly(T, screen(T, head), false)
end

local function circle(T, px, py, r, pal)
  local cx, cy = pt(T, px, py)
  local rr = math.max(2, math.floor(r * T.s))
  color(T, pal.fill)
  op(T, "fc", cx, cy, rr)
  color(T, pal.stroke)
  op(T, "cc", cx, cy, rr)
end

local function colors(ctx)
  local p = M.pal(ctx)
  local dark = ctx.profile == nil or ctx.profile.dark ~= false
  return {
    fill = dark and 0x262C34 or 0xE3E8EE,
    stroke = dark and 0xC9D1DB or 0x56606D,
    react = p.warn or 0xF0A030,
    move = p.accent or 0xFFB638,
    horizon = dark and 0x3A414B or 0xB8C0CA,
  }
end

local builders = {}

-- Rear view, right wing down: the right aileron must go down and the left one up.
function builders.roll(T, pal)
  color(T, pal.horizon)
  dashed(T, 10, 210, 70)
  rotate(T, 14, 110, 70)
  shape(T, pal, rect(22, 66, 176, 8))
  shape(T, pal, { 110, 57, 110, 30, 117, 57 })
  circle(T, 110, 70, 13, pal)
  color(T, pal.react)
  fillPoly(T, screen(T, rect(28, 58, 30, 8)))
  fillPoly(T, screen(T, rect(162, 74, 30, 8)))
  thick(T, 43, 54, 43, 40, 2)
  strokePoly(T, screen(T, { 38, 46, 43, 40, 48, 46 }), false)
  thick(T, 177, 86, 177, 100, 2)
  strokePoly(T, screen(T, { 172, 94, 177, 100, 182, 94 }), false)
  rotate(T, 0)
  arrowCurve(T, pal, quad(188, 34, 214, 52, 204, 92, 6), { 198, 86, 204, 92, 208, 84 })
end

-- Side view nose right, nose down: the elevator must go up.
local function pitch(T, pal, level)
  color(T, pal.horizon)
  dashed(T, 10, 210, 68)
  if not level then rotate(T, 12, 110, 68) end
  shape(T, pal, { 36, 62, 26, 34, 44, 34, 58, 61 })
  shape(T, pal, rect(22, 66, 34, 5))
  shape(T, pal, { 40, 62, 168, 58, 186, 60, 196, 68, 186, 76, 168, 78, 40, 74 })
  shape(T, pal, { 92, 68, 118, 64, 144, 68, 118, 72 })
  if level then return end
  color(T, pal.react)
  thick(T, 22, 68, 9, 59, 5)
  thick(T, 10, 50, 10, 36, 2)
  strokePoly(T, screen(T, { 5, 42, 10, 36, 15, 42 }), false)
  rotate(T, 0)
  arrowCurve(T, pal, quad(186, 36, 210, 50, 204, 84, 6), { 198, 78, 204, 84, 208, 76 })
end
function builders.pitch(T, pal) pitch(T, pal, false) end
function builders.level(T, pal) pitch(T, pal, true) end

-- Top view nose up, nose turned right: the rudder must go left.
function builders.yaw(T, pal)
  rotate(T, 18, 110, 66)
  shape(T, pal, { 34, 44, 186, 44, 182, 60, 38, 60 })
  shape(T, pal, { 88, 104, 132, 104, 130, 114, 90, 114 })
  shape(T, pal, { 110, 10, 116, 14, 118, 34, 115, 112, 110, 118, 105, 112, 102, 34, 104, 14 })
  color(T, pal.stroke)
  thick(T, 110, 100, 110, 118, 3)
  color(T, pal.react)
  thick(T, 110, 118, 100, 128, 4)
  thick(T, 92, 126, 78, 126, 2)
  strokePoly(T, screen(T, { 84, 121, 78, 126, 84, 131 }), false)
  rotate(T, 0)
  arrowCurve(T, pal, quad(84, 20, 110, 2, 138, 16, 6), { 131, 12, 138, 16, 132, 22 })
end

-- Bench check: model tilted, the surface on the AUX channel stays still (drawn as a level surface with a stop bar).
function builders.bench(T, pal)
  color(T, pal.horizon)
  dashed(T, 10, 210, 70)
  rotate(T, -10, 110, 70)
  shape(T, pal, rect(22, 66, 176, 8))
  color(T, pal.stroke)
  fillPoly(T, screen(T, rect(60, 74, 34, 6)))
  rotate(T, 0)
  color(T, pal.react)
  thick(T, 150, 30, 190, 30, 3)
  thick(T, 150, 40, 190, 40, 3)
end

local function replay(ops)
  for i = 1, #ops do
    local o = ops[i]
    local k = o[1]
    if k == "t" then
      lcd.drawFilledTriangle(o[2], o[3], o[4], o[5], o[6], o[7])
    elseif k == "l" then
      lcd.drawLine(o[2], o[3], o[4], o[5])
    elseif k == "c" then
      M.color(o[2])
    elseif k == "fc" then
      lcd.drawFilledCircle(o[2], o[3], o[4])
    else
      lcd.drawCircle(o[2], o[3], o[4])
    end
  end
end

local drawCache = { list = {}, n = 0 }
local MAX_DRAWINGS = 4

local function drawKey(ctx, name, x, y, w, h)
  return string.format("%s:%d:%d:%d:%d:%s", name, x, y, w, h, tostring(colors(ctx).fill))
end

-- Replays a drawing only when a wakeup already built it (true); paint never pays for the computation then.
function M.drawIfBuilt(ctx, name, x, y, w, h)
  x, y, w, h = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
  local ops = drawCache.list[drawKey(ctx, name, x, y, w, h)]
  if not ops then return false end
  replay(ops)
  return true
end

-- True when the drawing is cached, so a wakeup can give a new one a callback of its own.
function M.hasDrawing(ctx, name, x, y, w, h)
  x, y, w, h = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
  return drawCache.list[drawKey(ctx, name, x, y, w, h)] ~= nil
end

-- Op list of one drawing in one box; a small cache keeps the pages of a step without growing without bound.
function M.drawing(ctx, name, x, y, w, h)
  local pal = colors(ctx)
  local key = drawKey(ctx, name, x, y, w, h)
  local ops = drawCache.list[key]
  if ops then return ops end
  local build = builders[name]
  if not build then return {} end
  local T = frame(x, y, w, h)
  build(T, pal)
  if drawCache.n >= MAX_DRAWINGS then drawCache.list, drawCache.n = {}, 0 end
  drawCache.list[key] = T.ops
  drawCache.n = drawCache.n + 1
  return T.ops
end

function M.draw(ctx, name, x, y, w, h)
  replay(M.drawing(ctx, name, math.floor(x), math.floor(y), math.floor(w), math.floor(h)))
end

function M.drawRoll(ctx, x, y, w, h) M.draw(ctx, "roll", x, y, w, h) end
function M.drawPitch(ctx, x, y, w, h, level) M.draw(ctx, level and "level" or "pitch", x, y, w, h) end
function M.drawYaw(ctx, x, y, w, h) M.draw(ctx, "yaw", x, y, w, h) end
function M.drawBench(ctx, x, y, w, h) M.draw(ctx, "bench", x, y, w, h) end

-- One stick gimbal (Mode 2 drawings): square, crosshair and the dot where the stick should be.
function M.drawStick(ctx, x, y, size, dotX, dotY, corners)
  local pal = colors(ctx)
  local p = M.pal(ctx)
  M.color(pal.fill)
  lcd.drawFilledRectangle(x, y, size, size)
  M.color(pal.stroke)
  lcd.drawRectangle(x, y, size, size)
  local half = math.floor(size / 2)
  M.color(pal.horizon)
  lcd.drawLine(x + half, y + 3, x + half, y + size - 4)
  lcd.drawLine(x + 3, y + half, x + size - 4, y + half)
  if corners then
    M.color(p.accent or 0xFFB638)
    local m = math.max(3, math.floor(size * 0.12))
    for _, c in ipairs({ { m, m }, { size - m, m }, { m, size - m }, { size - m, size - m } }) do
      lcd.drawLine(x + half, y + half, x + c[1], y + c[2])
    end
  end
  local r = math.max(3, math.floor(size * 0.09))
  local dx = x + half + math.floor(dotX * (half - r - 2))
  local dy = y + half + math.floor(dotY * (half - r - 2))
  M.color(p.warn or 0xF0A030)
  lcd.drawFilledCircle(dx, dy, r)
end

return M
