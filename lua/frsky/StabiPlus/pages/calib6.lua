-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- 6-axis calibration: six receiver positions, one jobs.cali6 step each, with an isometric receiver picture.
local M = {}
local textLib = use("ui/text.lua")
local products = use("core/products.lua")
local theme = use("ui/theme.lua")

M.STEPS = 6
local BASIC_ADDR = 0xA4
local K = 0.866

-- Only the servo pin end opposite the arrow gets dots, so the manuals' "pins right/left" never meets a second row.
local BODIES = {
  ap_sr8 = { dims = { 2.0, 5.4, 1.0 }, plugs = "rear", ant = 2 },
  ap_sr10p = { dims = { 2.6, 4.2, 1.4 }, plugs = "rear", ant = 2 },
  ap_sr12p = { dims = { 3.0, 4.0, 1.5 }, plugs = "rear", ant = 2 },
  td_sr18 = { dims = { 3.4, 4.4, 1.5 }, plugs = "top", ant = 0 },
  td_sr6 = { dims = { 2.0, 4.8, 1.1 }, plugs = "rear", ant = 2 },
  ap_sr6_mini = { dims = { 1.6, 2.2, 0.7 }, plugs = "top", ant = 1, noLabel = true, texts = "mini" },
  sr6bl15a = { dims = { 1.8, 3.0, 0.4 }, plugs = "rear", ant = 1 },
  sr6l = { dims = { 1.4, 3.6, 0.8 }, plugs = "rear", ant = 1 },
}
local GENERIC = { dims = { 2.0, 3.2, 0.9 }, plugs = "rear", ant = 2 }
M.BODIES = BODIES
M.GENERIC = GENERIC

function M.body(prefix)
  return BODIES[prefix] or GENERIC
end

-- Receiver axis x (across), y (arrow), z (label normal) -> world axis and sign; gravity per step as in FrSky's pictures.
local POSE = {
  { { 1, 1 }, { 2, 1 }, { 3, 1 } },
  { { 1, -1 }, { 2, 1 }, { 3, -1 } },
  { { 1, 1 }, { 3, -1 }, { 2, 1 } },
  { { 1, -1 }, { 3, 1 }, { 2, 1 } },
  { { 3, 1 }, { 1, 1 }, { 2, 1 } },
  { { 3, -1 }, { 1, -1 }, { 2, 1 } },
}
M.POSE = POSE
local VISIBLE = { "top", "x1", "y1" }

function M.posKey(body, n)
  return ((body or GENERIC).texts == "mini" and "cal6.mini.pos" or "cal6.pos") .. n
end

function M.detKey(body, n)
  return ((body or GENERIC).texts == "mini" and "cal6.mini.det" or "cal6.det") .. n
end

local COLORS = {
  dark = { top = 0x3B434E, x1 = 0x2D343D, y1 = 0x252B33, edge = 0xAEB8C4, label = 0xFFB638, under = 0x6B7480,
    arrow = 0xFFFFFF, pins = 0xF0A030, wires = 0xC9D1DB, accent = 0xFFB638, text = 0xE6E9ED, text2 = 0x9AA4B2,
    curBg = 0x373020, ring = 0x5D6673, doneFill = 0xFFB638, check = 0xFFFFFF, warn = 0xF5B451, warnBg = 0x3A2A12 },
  light = { top = 0xDFE4EA, x1 = 0xCBD2DA, y1 = 0xB9C1CB, edge = 0x56606D, label = 0xFFB638, under = 0x8A939F,
    arrow = 0xFFFFFF, pins = 0xF0A030, wires = 0x56606D, accent = 0xFFB638, text = 0x1B1F24, text2 = 0x56606D,
    curBg = 0xFFF5E3, ring = 0x8A939F, doneFill = 0xFFB638, check = 0xFFFFFF, warn = 0xA85F00, warnBg = 0xFBECD6 },
}

local function rnd(v) return math.floor(v + 0.5) end

local function color(hex)
  lcd.color(lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF))
end

local function faceOf(name, X, Y, Z)
  if name == "top" then return { { 0, 0, Z }, { X, 0, Z }, { X, Y, Z }, { 0, Y, Z } } end
  if name == "x1" then return { { X, 0, 0 }, { X, Y, 0 }, { X, Y, Z }, { X, 0, Z } } end
  return { { 0, Y, 0 }, { X, Y, 0 }, { X, Y, Z }, { 0, Y, Z } }
end

-- Viewer at +X+Y+Z: +X goes left-down, +Y right-down, so the picture is not mirrored and "arrow left" reads true.
local function proj(p)
  return { (p[2] - p[1]) * K, (p[1] + p[2]) * 0.5 - p[3] }
end

local function toWorld(pose, D, p)
  local w = { 0, 0, 0 }
  for a = 1, 3 do
    local ax, sg = pose[a][1], pose[a][2]
    w[ax] = sg > 0 and p[a] or (D[a] - p[a])
  end
  return w
end

-- Receiver face on axis a with outward sign s faces the viewer when it lands on +X, +Y or +Z.
local function faceVisible(pose, a, s)
  return pose[a][2] * s > 0
end
M.faceVisible = faceVisible

-- World axis that points down (-Z) for step n, as receiver axis and sign: what the accelerometer calibrates.
function M.down(n)
  local pose = POSE[n]
  for a = 1, 3 do
    if pose[a][1] == 3 then return a, -pose[a][2] end
  end
end

-- Picture of position n in model units (2D after projection); pure maths so tests can check it without drawing.
function M.shape(n, body)
  body = body or GENERIC
  local pose, D = POSE[n], body.dims
  local WD = { 0, 0, 0 }
  for a = 1, 3 do WD[pose[a][1]] = D[a] end
  local sh = { faces = {}, pins = {}, wires = {} }
  for _, name in ipairs(VISIBLE) do
    local p2 = {}
    for i, p in ipairs(faceOf(name, WD[1], WD[2], WD[3])) do p2[i] = proj(p) end
    sh.faces[#sh.faces + 1] = { name = name, pts = p2 }
  end
  local function P(p) return proj(toWorld(pose, D, p)) end
  local W, L, H = D[1], D[2], D[3]
  local labelUp = faceVisible(pose, 3, 1)
  sh.labelVisible = labelUp
  local mx = body.plugs == "top" and W * 0.3 or W * 0.14
  local my, mz = L * 0.12, labelUp and H or 0
  sh.marker = { P({ mx, my, mz }), P({ W - mx, my, mz }), P({ W - mx, L - my, mz }), P({ mx, L - my, mz }) }
  if not labelUp then
    sh.markerStyle = "under"
  else
    sh.markerStyle = body.noLabel and "none" or "label"
  end
  if labelUp and not body.noLabel then
    local cx, cy, half = W / 2, L / 2, (L - 2 * my) * 0.36
    local hw = math.min((W - 2 * mx) * 0.4, half * 0.6)
    local sw = hw * 0.38
    local tip, base, tail = cy + half, cy + half - hw * 1.5, cy - half
    sh.arrow = {
      { P({ cx, tip, H }), P({ cx - hw, base, H }), P({ cx + hw, base, H }) },
      { P({ cx - sw, tail, H }), P({ cx + sw, tail, H }), P({ cx + sw, base, H }) },
      { P({ cx - sw, tail, H }), P({ cx + sw, base, H }), P({ cx - sw, base, H }) },
    }
    sh.arrowTip, sh.arrowTail = P({ cx, tip, H }), P({ cx, tail, H })
  end
  local function dots(list)
    for _, p in ipairs(list) do sh.pins[#sh.pins + 1] = P(p) end
  end
  if body.plugs == "top" and labelUp then
    for _, k in ipairs({ 0.25, 0.5, 0.75 }) do
      dots({ { W * 0.13, L * k, H }, { W * 0.87, L * k, H } })
    end
  end
  if body.plugs == "rear" and faceVisible(pose, 2, -1) then
    dots({ { W * 0.25, 0, H * 0.5 }, { W * 0.5, 0, H * 0.5 }, { W * 0.75, 0, H * 0.5 } })
  end
  local ant = body.ant or 0
  for i = 1, ant do
    local x = ant == 1 and W * 0.5 or W * (0.3 + 0.4 * (i - 1))
    sh.wires[#sh.wires + 1] = { P({ x, L, H * 0.5 }), P({ x, L + 1.4, H * 0.5 }) }
  end
  sh.wiresVisible = faceVisible(pose, 2, 1)
  local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
  local function grow(p)
    if p[1] < minX then minX = p[1] end
    if p[1] > maxX then maxX = p[1] end
    if p[2] < minY then minY = p[2] end
    if p[2] > maxY then maxY = p[2] end
  end
  for _, f in ipairs(sh.faces) do for _, p in ipairs(f.pts) do grow(p) end end
  for _, w in ipairs(sh.wires) do grow(w[1]); grow(w[2]) end
  sh.box = { minX, minY, maxX, maxY }
  return sh
end

local function quad(pts)
  lcd.drawFilledTriangle(pts[1][1], pts[1][2], pts[2][1], pts[2][2], pts[3][1], pts[3][2])
  lcd.drawFilledTriangle(pts[1][1], pts[1][2], pts[3][1], pts[3][2], pts[4][1], pts[4][2])
end

local function outline(pts)
  for i = 1, #pts do
    local a, b = pts[i], pts[i % #pts + 1]
    lcd.drawLine(a[1], a[2], b[1], b[2])
  end
end

-- Dashed outline by hand, a line style API is not needed this way
local function dashed(pts, dash, gap)
  for i = 1, #pts do
    local a, b = pts[i], pts[i % #pts + 1]
    local dx, dy = b[1] - a[1], b[2] - a[2]
    local l = math.sqrt(dx * dx + dy * dy)
    local t = 0
    while l > 0 and t < l do
      local t2 = math.min(t + dash, l)
      lcd.drawLine(rnd(a[1] + dx * t / l), rnd(a[2] + dy * t / l), rnd(a[1] + dx * t2 / l), rnd(a[2] + dy * t2 / l))
      t = t2 + gap
    end
  end
end

local function thickLine(a, b)
  lcd.drawLine(a[1], a[2], b[1], b[2])
  if math.abs(b[1] - a[1]) >= math.abs(b[2] - a[2]) then
    lcd.drawLine(a[1], a[2] + 1, b[1], b[2] + 1)
  else
    lcd.drawLine(a[1] + 1, a[2], b[1] + 1, b[2])
  end
end

function M.drawReceiver(n, x, y, w, h, C, body)
  local sh = M.shape(n, body)
  local bw, bh = sh.box[3] - sh.box[1], sh.box[4] - sh.box[2]
  -- 0.2 units of slack keep the pin dots (radius 0.1) inside the box
  local s = math.min((w - 8) / (bw + 0.2), (h - 8) / (bh + 0.2))
  if s <= 0 then return end
  local ox = x + (w - bw * s) / 2 - sh.box[1] * s
  local oy = y + (h - bh * s) / 2 - sh.box[2] * s
  local function T(p) return { rnd(ox + p[1] * s), rnd(oy + p[2] * s) } end
  local function TL(list)
    local out = {}
    for i, p in ipairs(list) do out[i] = T(p) end
    return out
  end
  color(C.wires)
  if not sh.wiresVisible then
    for _, wv in ipairs(sh.wires) do thickLine(T(wv[1]), T(wv[2])) end
  end
  for _, f in ipairs(sh.faces) do
    local pts = TL(f.pts)
    color(C[f.name])
    quad(pts)
    color(C.edge)
    outline(pts)
  end
  local marker = TL(sh.marker)
  if sh.markerStyle == "label" then
    color(C.label)
    quad(marker)
  elseif sh.markerStyle == "under" then
    color(C.under)
    dashed(marker, 4, 3)
  end
  if sh.arrow then
    color(C.arrow)
    for _, t in ipairs(sh.arrow) do
      local a, b, c = T(t[1]), T(t[2]), T(t[3])
      lcd.drawFilledTriangle(a[1], a[2], b[1], b[2], c[1], c[2])
    end
  end
  color(C.pins)
  local r = math.max(2, rnd(s * 0.1))
  for _, p in ipairs(sh.pins) do
    local q = T(p)
    lcd.drawFilledCircle(q[1], q[2], r)
  end
  if sh.wiresVisible then
    color(C.wires)
    for _, wv in ipairs(sh.wires) do thickLine(T(wv[1]), T(wv[2])) end
  end
end

local function drawDone(x, y, w, h, C)
  local cx, cy = rnd(x + w / 2), rnd(y + h / 2)
  local r = math.floor(math.min(w, h) * 0.32)
  if r < 6 then return end
  color(C.accent)
  local t = math.max(2, math.floor(r / 12))
  for i = 0, t - 1 do lcd.drawCircle(cx, cy, r - i) end
  local k = r / 64
  local pts = { { cx - rnd(30 * k), cy + rnd(2 * k) }, { cx - rnd(8 * k), cy + rnd(24 * k) },
    { cx + rnd(32 * k), cy - rnd(20 * k) } }
  for d = -1, 1 do
    lcd.drawLine(pts[1][1], pts[1][2] + d, pts[2][1], pts[2][2] + d)
    lcd.drawLine(pts[2][1], pts[2][2] + d, pts[3][1], pts[3][2] + d)
  end
end

---------------------------------------------------------------------------------------------------------------------

local function supported(ctx)
  return not (ctx.caps and ctx.caps.cali6 == false)
end

local function needsGyro(ctx)
  return ctx.caps ~= nil and ctx.caps.basic == true and ctx.layout.defs["basic.gyro"] ~= nil
end

function M.prefixOf(ctx)
  local pre = ctx.caps and ctx.caps.caliPrefix
  if pre == nil and ctx.device and ctx.device.product then pre = ctx.device.product.caliPrefix end
  return pre
end

-- Picture and texts follow the product's CaliPrefix; an unknown receiver gets the plain box with label and arrow.
function M.bodyOf(ctx)
  return M.body(M.prefixOf(ctx))
end

-- FrSky's own position pictures (core/products.lua PICS): one in memory at a time like pages/rbbox.lua, the drawn
-- receiver without a file.
M.PIC_DIR, M.PICS = products.PIC_DIR, products.PICS

function M.picturePath(ctx, n)
  return products.picturePath(M.prefixOf(ctx), n)
end

local function picture(ctx, st, n)
  local want = M.picturePath(ctx, n)
  if st.picName ~= want then
    st.picBmp, st.picName = false, want
    local ok, b = false, nil
    if want and lcd and lcd.loadBitmap then ok, b = pcall(lcd.loadBitmap, want) end
    -- Ethos returns a 0x0 bitmap for a missing file instead of nil.
    if ok and b then
      local okW, w = pcall(b.width, b)
      if okW and (tonumber(w) or 0) > 0 then st.picBmp = b end
    end
  end
  return st.picBmp or nil
end

-- Scaled into the box, aspect kept, centred.
local function drawFit(b, x, y, w, h)
  local bw, bh = b:width(), b:height()
  local s = math.min(w / bw, h / bh)
  local dw, dh = math.floor(bw * s), math.floor(bh * s)
  lcd.drawBitmap(x + math.floor((w - dw) / 2), y + math.floor((h - dh) / 2), b, dw, dh)
end

-- What the action line shows; build remembers it so wakeup only rebuilds when it really changes
function M.mode(ctx, st)
  if not supported(ctx) then return "unsupported" end
  if st.step >= M.STEPS then return "done" end
  if st.running then return "busy" end
  if needsGyro(ctx) then
    if st.gyroWriting then return "gyroBusy" end
    local c = ctx.regs:get(BASIC_ADDR)
    if c.valid then
      if (c.word & 0xFF) == 0 then return "gyroOff" end
    elseif c.err then
      -- Unknown gyro mode: FrSky's tool blocks until the check passed, so does this page.
      return "gyroErr"
    else
      return "reading"
    end
  end
  return "ready"
end

-- Idle text for the app header; the app itself shows engine activity and offline state
local function headerText(ctx, st)
  if st.step >= M.STEPS then return ctx.tr("cal6.done") end
  return ctx.tr("cal6.stepOf", { n = st.step + 1, total = M.STEPS })
end

local function showStatus(ctx, st)
  local text = headerText(ctx, st)
  if text ~= st.statusShown then
    st.statusShown = text
    ctx.status(text)
  end
end

local function startStep(ctx, st)
  if st.running or st.step >= M.STEPS then return end
  st.running = true
  local step = st.step
  st.run = ctx.jobs.cali6(ctx.engine, step, function(res)
    st.result = res
    st.result.step = step
  end)
end

local function enableGyro(ctx, st)
  if st.gyroWriting then return end
  local def = ctx.layout.defs["basic.gyro"]
  st.gyroWriting = true
  -- Only D1 of 0xA4 changes; the engine keeps D3 and never sends the D2 command byte
  local ok = ctx.engine:set(def, 1, function(done, info)
    st.gyroWriting = false
    if not done then st.failure = { kind = "gyro", reason = info } end
  end)
  if ok == false then st.gyroWriting = false end
end

function M.title(ctx)
  return ctx.tr("cal6.title")
end

function M.addrs(ctx)
  if needsGyro(ctx) then return { BASIC_ADDR } end
  return {}
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local PRESS = {}

function PRESS.finish()
  local c = CUR.h and CUR.h.ctx
  if c then c.nav.back() end
end

function PRESS.gyroOn()
  local h = CUR.h
  if h and h.st then enableGyro(h.ctx, h.st) end
end

-- Clears the read error so the page reads the gyro mode again.
function PRESS.gyroRead()
  local c = CUR.h and CUR.h.ctx
  if c and c.retry then c.retry() end
end

function PRESS.step()
  local h = CUR.h
  if h and h.st then startStep(h.ctx, h.st) end
end

-- RB-35(S)/RB-25(S): the calibration sits on the box page (pages/rbbox.lua).
function PRESS.toRb()
  local c = CUR.h and CUR.h.ctx
  if c then c.nav.replace("rbbox", { part = "cali" }) end
end

function PRESS.restart()
  local s = CUR.h and CUR.h.st
  if s == nil or s.running then return end
  s.step = 0
end

function M.build(ctx, st)
  local tr = ctx.tr
  st.step = st.step or 0
  st.statusShown = nil
  showStatus(ctx, st)
  local mode = M.mode(ctx, st)
  st.builtMode, st.builtStep = mode, st.step
  st.buttons = {}
  local line = form.addLine("")
  if mode == "unsupported" then
    local prod = ctx.device and ctx.device.product
    if prod and prod.family == 3 and (prod.id == 22 or prod.id == 23) then
      local W = use("ui/widgets.lua")
      W.dropHandles(st)
      CUR.h = W.handle(st, { ctx = ctx, st = st })
      local p, ref = ctx.profile, ctx.W:slot(line)
      st.buttons.main = form.addButton(line, { x = p.pad, y = ref.y, w = p.w - 2 * p.pad, h = ref.h },
        { text = tr("cal6.toRb"), press = PRESS.toRb })
      return
    end
    ctx.W:text(line, tr("cal6.unsupported"))
    return
  end
  -- Whole-line buttons: in the {0} value half "Position n kalibrieren" was cut on every radio (sim).
  local p = ctx.profile
  local ref = ctx.W:slot(line)
  local y, h = ref.y, ref.h
  local slots = { { x = p.pad, y = y, w = p.w - 2 * p.pad, h = h } }
  if mode ~= "gyroOff" and mode ~= "gyroBusy" and mode ~= "gyroErr" then
    local rw = ctx.W:buttonW(tr("cal6.restart"), p.touch)
    slots[1].w = p.w - 2 * p.pad - p.gap - rw
    slots[2] = { x = p.w - p.pad - rw, y = y, w = rw, h = h }
  end
  local W = use("ui/widgets.lua")
  W.dropHandles(st)
  CUR.h = W.handle(st, { ctx = ctx, st = st })
  local main
  if mode == "done" then
    main = form.addButton(line, slots[1], { text = tr("cal6.finish"), press = PRESS.finish })
  elseif mode == "gyroErr" then
    main = form.addButton(line, slots[1], { text = tr("cal6.gyroRead"), press = PRESS.gyroRead })
  elseif mode == "gyroOff" or mode == "gyroBusy" then
    main = form.addButton(line, slots[1], { text = tr("cal6.gyroOn"), press = PRESS.gyroOn })
    main:enable(mode == "gyroOff")
  else
    local text = mode == "busy" and tr("cal6.busy") or tr("cal6.calibrate", { n = st.step + 1 })
    main = form.addButton(line, slots[1], { text = text, press = PRESS.step })
    main:enable(mode == "ready")
  end
  st.buttons.main = main
  if slots[2] then
    local restart = form.addButton(line, slots[2], { text = tr("cal6.restart"), press = PRESS.restart })
    restart:enable(mode ~= "busy")
    st.buttons.restart = restart
  end
  if main.focus then main:focus() end
end

function M.wakeup(ctx, st)
  local addrs = M.addrs(ctx)
  if #addrs > 0 then ctx.engine:want(addrs, ctx.engine.VISIBLE) end
  local res = st.result
  if res then
    st.result = nil
    st.running = false
    st.run = nil
    if res.ok then
      st.step = math.max(st.step, res.step + 1)
    elseif res.reason ~= "cancelled" then
      st.failure = { kind = "step", reason = res.reason, n = res.step + 1 }
    end
  end
  if st.failure then
    local f = st.failure
    st.failure = nil
    local msg
    if f.kind == "gyro" then
      msg = ctx.tr("cal6.gyroFail")
    elseif f.reason == "timeout" then
      msg = ctx.tr("cal6.failTimeout", { n = f.n })
    else
      msg = ctx.tr("cal6.failOther", { reason = tostring(f.reason) })
    end
    ctx.dialog({ title = ctx.tr("cal6.failTitle"), message = msg,
      buttons = { { label = ctx.tr("cal6.ok"), action = function() return true end } } })
  end
  showStatus(ctx, st)
  local mode = M.mode(ctx, st)
  if mode ~= st.builtMode or st.step ~= st.builtStep then
    st.builtMode, st.builtStep = mode, st.step
    ctx.rebuild()
    lcd.invalidate()
  end
end

local function measure(s)
  return (lcd.getTextSize(s))
end

-- One font for all six labels (X14 drew only 6 small): the list widens up to 60 % before the small font is used.
local function listLayout(ctx, st, total, lead, body)
  local p = ctx.profile
  local L = st.listLay
  if L and L.total == total and L.lead == lead and L.tr == ctx.tr and L.profile == p and L.body == body then
    return L
  end
  local labels = {}
  for i = 1, M.STEPS do labels[i] = textLib.clean(ctx.tr(M.posKey(body, i))) end
  local function widest(font)
    lcd.font(font)
    local w = 0
    for _, s in ipairs(labels) do w = math.max(w, measure(s)) end
    return w
  end
  local half, cap = math.floor(total / 2), math.floor(total * 0.6)
  local font = p.fonts.label
  local need = widest(font) + lead
  if need > cap and p.fonts.small then
    font = p.fonts.small
    need = widest(font) + lead
  end
  local w = math.max(half, math.min(cap, need))
  lcd.font(font)
  for i, s in ipairs(labels) do labels[i] = textLib.fit(s, w - lead, measure) end
  L = { total = total, lead = lead, tr = ctx.tr, profile = p, body = body, w = w, font = font, labels = labels }
  st.listLay = L
  return L
end

-- Wraps a caption text onto at most maxLines in the first font that holds it; the last font may end with "..".
local function addWrapped(out, text, maxW, fonts, maxLines)
  for i, f in ipairs(fonts) do
    lcd.font(f)
    local ls = textLib.wrap(textLib.clean(text), maxW, measure)
    if #ls <= maxLines or i == #fonts then
      if #ls > maxLines then ls[maxLines] = textLib.fit(ls[maxLines] .. " " .. ls[maxLines + 1], maxW, measure) end
      local _, lh = lcd.getTextSize("Ag")
      for k = 1, math.min(#ls, maxLines) do out[#out + 1] = { text = ls[k], font = f, h = lh } end
      return
    end
  end
end

-- Caption below the picture: how to place the receiver, then the hold-still rule; wrapped once per step and width.
local function captionLayout(ctx, st, colW, step, body)
  local p, tr = ctx.profile, ctx.tr
  local L = st.capLay
  if L and L.colW == colW and L.step == step and L.tr == tr and L.profile == p and L.body == body then return L end
  local lines = {}
  local fonts = { p.fonts.label, p.fonts.small or p.fonts.label }
  local small = { p.fonts.small or p.fonts.label }
  if step >= M.STEPS then
    addWrapped(lines, tr("cal6.doneHead"), colW - 4, fonts, 2)
  else
    local n = step + 1
    addWrapped(lines, tr("cal6.headline", { n = n, label = tr(M.detKey(body, n)) }), colW - 4, fonts, 2)
    local first = #lines
    addWrapped(lines, tr("cal6.still"), colW - 4, small, 2)
    for k = first + 1, #lines do lines[k].dim = true end
  end
  local h = 0
  for _, l in ipairs(lines) do h = h + l.h end
  L = { colW = colW, step = step, tr = tr, profile = p, body = body, lines = lines, h = h + 4 }
  st.capLay = L
  return L
end

-- Text that shrinks to the small font before it would leave its column
local function fitText(x, y, text, maxW, fonts, flags)
  local f = fonts.label
  lcd.font(f)
  local tw = lcd.getTextSize(text)
  if tw > maxW and fonts.small then
    f = fonts.small
    lcd.font(f)
  end
  lcd.drawText(x, y, text, flags)
  return f
end

local function legendItems(body)
  local items = {}
  if not body.noLabel then items[#items + 1] = { "cal6.legend.label", "label", "box" } end
  if body.plugs then items[#items + 1] = { "cal6.legend.pins", "pins", "dot" } end
  if (body.ant or 0) > 0 then
    items[#items + 1] = { body.ant == 1 and "cal6.legend.ant1" or "cal6.legend.ant", "wires", "bar" }
  end
  return items
end

function M.paint(ctx, st)
  if not supported(ctx) then return end
  local p = ctx.profile
  local tr = ctx.tr
  local C = COLORS[lcd.darkMode() and "dark" or "light"]
  local pal = theme.get()
  C.accent, C.doneFill, C.label = pal.accent, pal.accent, pal.accent
  C.check, C.arrow, C.curBg = pal.onAccent, pal.onAccent, pal.cardSel
  C.text, C.text2, C.warn = pal.text, pal.text2, pal.warn
  local W, H = p.w, p.h
  local top = form.height() + p.gap
  local bottom = H - p.pad
  if bottom - top < 60 then return end
  local fonts = p.fonts
  local body = M.bodyOf(ctx)
  local step = st.step or 0
  local done = step >= M.STEPS
  local rowH = math.min(p.rowH - 4, math.floor((bottom - top) / M.STEPS))
  local ir = math.max(5, math.min(9, math.floor(rowH / 2) - 4))
  local L = listLayout(ctx, st, W - 2 * p.pad - p.gap, 2 * ir + 18, body)
  local listW = L.w
  local colW = W - 2 * p.pad - p.gap - listW
  local lx, rx = p.pad, p.pad + colW + p.gap

  -- Step list on the right: one font and one vertical centre for all six (a smaller, top-aligned 6 on X14)
  lcd.font(L.font)
  local _, th = lcd.getTextSize("Ag")
  for i = 1, M.STEPS do
    local y = top + (i - 1) * rowH
    local isDone = done or i <= step
    local isCur = not done and i == step + 1
    if isCur then
      color(C.curBg)
      lcd.drawFilledRectangle(rx, y + 1, listW, rowH - 2)
    end
    local cx, cy = rx + 6 + ir, y + math.floor(rowH / 2)
    if isDone then
      color(C.doneFill)
      lcd.drawFilledCircle(cx, cy, ir)
      color(C.check)
      local k = ir / 10
      lcd.drawLine(rnd(cx - 4.5 * k), rnd(cy + 0.5 * k), rnd(cx - 1.4 * k), rnd(cy + 3.5 * k))
      lcd.drawLine(rnd(cx - 1.4 * k), rnd(cy + 3.5 * k), rnd(cx + 4.5 * k), rnd(cy - 2.8 * k))
    elseif isCur then
      color(C.accent)
      lcd.drawCircle(cx, cy, ir)
      lcd.drawFilledCircle(cx, cy, math.max(2, math.floor(ir / 2)))
    else
      color(C.ring)
      lcd.drawCircle(cx, cy, ir)
    end
    color((isDone or isCur) and C.text or C.text2)
    lcd.font(L.font)
    lcd.drawText(cx + ir + 8, y + math.floor((rowH - th) / 2), L.labels[i])
  end

  -- Picture and caption on the left
  lcd.font(fonts.label)
  local _, lineH = lcd.getTextSize("Ag")
  local mode = M.mode(ctx, st)
  local cap = captionLayout(ctx, st, colW, step, body)
  local captionH = cap.h
  -- FrSky's picture needs no colour legend; it is loaded here so the caption height knows about it
  local bmp = not done and picture(ctx, st, step + 1) or nil
  local legend = p.size ~= "S" and not done and mode ~= "gyroOff" and bmp == nil
  local items = legend and legendItems(body) or {}
  lcd.font(fonts.small or fonts.label)
  local _, smallH = lcd.getTextSize("Ag")
  if #items > 0 then captionH = captionH + smallH + 4 end
  if mode == "gyroOff" then captionH = 2 * lineH + 8 end
  local picH = bottom - top - captionH
  if picH >= 40 then
    if done then
      drawDone(lx, top, colW, picH, C)
    else
      if bmp then drawFit(bmp, lx, top, colW, picH) else M.drawReceiver(step + 1, lx, top, colW, picH, C, body) end
    end
  end
  local y = top + math.max(0, picH)
  local mid = lx + math.floor(colW / 2)
  if mode == "gyroOff" then
    color(C.warnBg)
    lcd.drawFilledRectangle(lx, y, colW, captionH)
    color(C.warn)
    fitText(lx + 6, y + 3, tr("cal6.gyroOff"), colW - 12, fonts)
    fitText(lx + 6, y + 4 + lineH, tr("cal6.gyroNeeded"), colW - 12, fonts)
    return
  end
  local ly = y + 2
  for _, l in ipairs(cap.lines) do
    color(l.dim and C.text2 or C.text)
    lcd.font(l.font)
    lcd.drawText(mid, ly, l.text, CENTERED)
    ly = ly + l.h
  end
  if #items > 0 then
    ly = ly + 2
    lcd.font(fonts.small or fonts.label)
    local widths, total = {}, 0
    for i, it in ipairs(items) do
      widths[i] = lcd.getTextSize(tr(it[1])) + 22
      total = total + widths[i]
    end
    local x = mid - math.floor(total / 2)
    if x < lx then x = lx end
    for i, it in ipairs(items) do
      local cy = ly + math.floor(smallH / 2)
      color(C[it[2]])
      if it[3] == "box" then
        lcd.drawFilledRectangle(x, cy - 4, 9, 9)
      elseif it[3] == "dot" then
        lcd.drawFilledCircle(x + 4, cy, 4)
      else
        lcd.drawFilledRectangle(x, cy - 1, 14, 2)
      end
      color(C.text2)
      lcd.drawText(x + 18, ly, tr(it[1]))
      x = x + widths[i]
    end
  end
end

function M.leave(ctx, st)
  -- Leaving mid-step stops retries; the receiver finishes or drops the running step on its own
  if st.run and st.run.cancel then st.run.cancel() end
  st.picBmp, st.picName = nil, nil
  use("ui/widgets.lua").dropHandles(st)
end

return M
