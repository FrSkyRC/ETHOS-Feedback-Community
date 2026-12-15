-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Expert page (until stage 4 the start page of 0.2.3): model card with the mini airplane picture and live
-- mode/gain, tiles to all other pages. Its texts stay in the group home.
local M = {}

local radioLib = use("core/radio.lua")
local checks = use("core/checks.lua")
local icons = use("ui/icons.lua")
local textLib = use("ui/text.lua")
local widgets = use("ui/widgets.lua")

-- Setup first: a new user starts there; the rest follows the order of a normal session.
M.TILES = { "wizard", "servos", "settings", "flightmodes", "modelcheck", "backup", "calib6", "receiver" }
M.DEFAULT_INPUT = { modelType = "plane", ail = 2, flaps = 0, tail = "cross", ele = 1, rud = 1 }
M.LIVE_DT = 0.2
M.CHECK_DT = 3
-- Mask files in gfx/ (tools/gen_icons.py), loaded through ui/icons.lua.
M.ICONS = { servos = "servos", settings = "settings", flightmodes = "flightmodes", modelcheck = "modelcheck",
  calib6 = "calibration", wizard = "wizard", backup = "backup", receiver = "receiver" }
-- Unverified: a line break in a button text gives the design's second line; switch to " | " if Ethos shows it raw.
M.SUB_SEP = string.char(10)

-- Card and tile measures per size class; S/M show the wing only, a stacked tail made it too small to read (sim).
-- subInset: tile edge to text per side; Ethos cut a line at about 125 px in a 180 px tile on 800 (sim pass 3) and
-- showed 116 px uncut in a 144 px tile on 640 (sim pass 2); S has no second line.
local GEO = {
  L = { cardH = 104, imgW = 176, imgH = 88, tileH = 100, chipH = 26, subInset = 26 },
  M = { cardH = 88, imgW = 200, imgH = 70, tileH = 72, chipH = 24, wingOnly = true, subInset = 12 },
  S = { cardH = 76, imgW = 170, imgH = 60, tileH = 60, chipH = 20, wingOnly = true, subInset = 10 },
}
M.GEO = GEO
M.COLS = 4
local CHIP = { dark = { bg = 0x262C34, warnBg = 0x3A2A12, warnText = 0xF5B451, imgBg = 0x13161A },
  light = { bg = 0xE3E8EE, warnBg = 0xFBECD6, warnText = 0xA85F00, imgBg = 0xE9EDF2 } }

local function color(hex)
  lcd.color(lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF))
end

local function textW(text)
  local w = lcd.getTextSize(text)
  return w or 0
end

local function fit(text, maxW)
  if maxW <= 0 then return "" end
  return (textLib.fit(text, maxW, textW))
end

local function defValue(ctx, key)
  local def = ctx.layout and ctx.layout.defs and ctx.layout.defs[key]
  if not def then return nil end
  local w = ctx.regs:word(def.addr)
  if w == nil then return nil end
  return ((w >> (8 * ((def.byte or 1) - 1))) & 0xFF) - (def.bias or 0)
end

local function hasChannel(ctx, i)
  local ok, c = pcall(ctx.radio.api.getChannel, i)
  return ok and c ~= nil
end

function M.summary(ctx, input, short)
  local tr = ctx.tr
  local pre = short and "home.sumS." or "home.sum."
  local parts = {}
  if input.tail == "none" then
    parts[#parts + 1] = tr("home.sum.delta")
  else
    if (input.ail or 0) > 0 then parts[#parts + 1] = tr(pre .. "ail", { n = input.ail }) end
    if input.tail == "v" then
      parts[#parts + 1] = tr("home.sum.vtail")
    else
      parts[#parts + 1] = tr(pre .. "ele", { n = input.ele or 1 })
      parts[#parts + 1] = tr(pre .. "rud", { n = input.rud or 1 })
    end
  end
  if (input.flaps or 0) > 0 then parts[#parts + 1] = tr(pre .. "flap", { n = input.flaps }) end
  local stab = defValue(ctx, "g1.stab")
  if stab ~= nil then parts[#parts + 1] = tr(stab == 1 and "home.sum.stabOn" or "home.sum.stabOff") end
  return table.concat(parts, ", ")
end

-- The model check's warning rows (its summary number) without loading the page; session-only fix rows aside.
function M.warnings(ctx)
  local n = 0
  local gc = ctx.radio:gainCheck()
  if gc.code == "missing" then n = n + 1 end
  local ps = ctx.planState
  local res = ps and ps.result or nil
  if type(res) ~= "table" or type(res.channels) ~= "table" then res = nil end
  local current = ctx.radio:channels()
  if ps and ps.channels and #ctx.store.channelChanges(ps.channels, current) > 0 then n = n + 1 end
  if ctx.layout and ctx.layout.defs then n = n + checks.channelWarnings(ctx, res, current) end
  n = n + checks.planWarnings(res, ctx.caps) + checks.probeWarnings(ctx.probeResults, res)
  -- ADV is for the bench with RB Mixer only; without this count it showed only on the receiver page
  if defValue(ctx, "basic.adv") == 1 then n = n + 1 end
  if defValue(ctx, "basic.gyro") == 2 then n = n + 1 end
  -- A record without the flag predates it, so only an explicit false counts
  if res and ps.dirTested == false then n = n + 1 end
  return n
end

function M.tileIndex(name)
  for i, n in ipairs(M.TILES) do
    if n == name then return i end
  end
  return nil
end


-- Tile width of the 4-column grid, shared by build and the subtitle fit.
function M.tileW(p)
  return math.floor((p.w - 2 * p.pad - (M.COLS - 1) * p.gap) / M.COLS)
end

-- Room for the second tile line in the tile font; Ethos cuts a longer line itself ("FW 3.1.0, Int...").
function M.subRoom(p)
  local g = GEO[p.size] or GEO.S
  return M.tileW(p) - 2 * g.subInset
end

local function subW(ctx, text)
  local font = ctx.profile.fonts and ctx.profile.fonts.small
  if font then lcd.font(font) end
  return textW(text)
end

-- First text that fits the tile, else the last one cut; the module is dropped first, the gyro mode kept longest.
local function firstFit(ctx, list)
  local room = M.subRoom(ctx.profile)
  local out
  for _, text in ipairs(list) do
    if subW(ctx, text) <= room then
      out = text
      break
    end
  end
  out = out or textLib.fit(list[#list], room, function(s) return subW(ctx, s) end)
  -- Measuring runs in build and wakeup; paint expects the Ethos default font.
  if FONT_STD then lcd.font(FONT_STD) end
  return out
end

-- Second tile line (mockups); none on S and none for the receiver: its antenna icon ran into the line on M and L
-- (sim, review H); the receiver page shows firmware and gyro mode itself.
function M.subtitle(ctx, name, size)
  local tr = ctx.tr
  if size == "S" then return nil end
  if name == "servos" then
    local ps = ctx.planState
    local res = type(ps) == "table" and ps.result or nil
    if type(res) ~= "table" or type(res.channels) ~= "table" then return nil end
    local n = ctx.plan.outputCount(res)
    if n == 0 then return nil end
    if n == 1 then return firstFit(ctx, { tr("home.sub.servos1") }) end
    return firstFit(ctx, { tr("home.sub.servos", { n = n }), tr("home.sub.servosShort", { n = n }) })
  end
  return nil
end

local function liveTexts(ctx, st)
  local tr = ctx.tr
  local R = ctx.radio
  -- Quick mode is the factory setting, so an unread register counts as on
  local quick = defValue(ctx, "g1.quick") ~= 0
  local mode
  if st.has14 then
    mode = radioLib.flightMode(R:value(14), st.has15 and R:value(15) or nil, quick, R.fullScale)
  end
  local pct = st.has13 and radioLib.gainPercent(R:value(13), R.fullScale) or nil
  local gain = pct and tr("home.gain", { pct = pct }) or tr("home.gainNone")
  return tr("home.mode", { mode = tr("home.mode." .. (mode or "unknown")) }), gain
end

local function checkLabel(ctx, n)
  if n == 1 then return ctx.tr("home.check.one") end
  return ctx.tr("home.check.many", { n = n })
end

function M.title(ctx)
  return ctx.tr("page.expert")
end

function M.addrs(ctx)
  local L = ctx.layout
  if not (L and L.groups and L.groups[1]) then return {} end
  -- Slots 0, 2 and 3 carry stabilizer on/off and the channel modes the warnings compare with the plan
  local list = { L.slotAddr(1, 0), L.slotAddr(1, 1), L.slotAddr(1, 2), L.slotAddr(1, 3) }
  if L.groups[2] then
    for _, s in ipairs({ 0, 2, 3 }) do list[#list + 1] = L.slotAddr(2, s) end
  end
  local gyro = L.defs and L.defs["basic.gyro"]
  if gyro then list[#list + 1] = gyro.addr end
  return list
end

-- RB-35(S)/RB-25(S) calibrate on the box's own address (pages/rbbox.lua), not through calib6 (radio test 19.11.2026).
function M.isRbBox(ctx)
  local p = ctx.device and ctx.device.product
  return p ~= nil and p.family == 3 and (p.id == 22 or p.id == 23)
end

function M.tileTarget(ctx, name)
  if name == "calib6" and M.isRbBox(ctx) then return "rbbox", { part = "cali" } end
  return name
end

local function tilePress(h, i)
  if h.st == nil then return end
  h.st.focus = i
  h.ctx.nav.push(M.tileTarget(h.ctx, M.TILES[i]))
end

function M.build(ctx, st)
  local p = ctx.profile
  local g = GEO[p.size] or GEO.S
  st.has13, st.has14, st.has15 = hasChannel(ctx, 13), hasChannel(ctx, 14), hasChannel(ctx, 15)
  -- Rebuilds run inside a wakeup, so work that wakeup already did is not repeated here (instruction limit).
  if st.warn == nil or ctx.clock() >= (st.checkAt or 0) then
    st.warn = M.warnings(ctx)
    st.checkAt = ctx.clock() + M.CHECK_DT
  end
  st.mode, st.gain = liveTexts(ctx, st)
  st.liveAt = ctx.clock() + M.LIVE_DT
  st.rev = ctx.regs.rev
  if not st.defaultImage or st.defaultFor ~= ctx.caps then
    st.defaultFor = ctx.caps
    st.defaultImage = ctx.plan.solve(M.DEFAULT_INPUT, ctx.caps or {}).image
  end

  local top = (form.height and form.height() or p.titleH) + p.gap
  local card = { x = p.pad, y = top, w = p.w - 2 * p.pad, h = g.cardH }
  st.card = card
  local tilesY = card.y + card.h + p.gap
  local cols = M.COLS
  local tw = M.tileW(p)
  local rows = math.ceil(#M.TILES / cols)
  local th = math.min(g.tileH, math.floor((p.h - tilesY - p.pad - (rows - 1) * p.gap) / rows))
  if th < p.btnH then th = p.btnH end
  st.tiles, st.tileText = {}, {}
  widgets.dropHandles(st)
  -- Ethos keeps every press function for good: one per tile for the whole runtime, pointed at this build's handle.
  local h = widgets.handle(st, { st = st, ctx = ctx })
  for i, name in ipairs(M.TILES) do
    local c, r = (i - 1) % cols, (i - 1) // cols
    local rect = { x = p.pad + c * (tw + p.gap), y = tilesY + r * (th + p.gap), w = tw, h = th }
    local label = ctx.tr("page." .. name)
    if name == "modelcheck" and st.warn > 0 then label = label .. " (" .. st.warn .. ")" end
    local sub = M.subtitle(ctx, name, p.size)
    if sub then label = label .. M.SUB_SEP .. sub end
    local icon = icons.tile(M.ICONS[name], p.size)
    st.tileText[i] = label
    local spec = { text = label, options = p.fonts.small, press = widgets.slot("home.tile" .. i, h, tilePress, i) }
    if icon then spec.icon = icon end
    st.tiles[i] = form.addButton(nil, rect, spec)
  end
  -- Rotary-only radios would start again at the first tile after every rebuild.
  local f = st.focus and st.tiles[st.focus]
  if f and f.focus then f:focus() end
end

function M.wakeup(ctx, st)
  local now = ctx.clock()
  local changed = false
  if now >= (st.liveAt or 0) then
    st.liveAt = now + M.LIVE_DT
    local mode, gain = liveTexts(ctx, st)
    if mode ~= st.mode or gain ~= st.gain then
      st.mode, st.gain = mode, gain
      changed = true
    end
  end
  if now >= (st.checkAt or 0) then
    st.checkAt = now + M.CHECK_DT
    local n = M.warnings(ctx)
    if n ~= st.warn then
      st.warn = n
      -- The model check tile label carries the count, so its button must be rebuilt
      ctx.rebuild()
    end
  end
  if ctx.regs.rev ~= st.rev then
    st.rev = ctx.regs.rev
    changed = true
    -- The receiver tile names the gyro mode once it is read; button texts only change by a rebuild
    local i = M.tileIndex("receiver")
    local label = ctx.tr("page.receiver")
    local sub = M.subtitle(ctx, "receiver", ctx.profile.size)
    if sub then label = label .. M.SUB_SEP .. sub end
    if st.tileText and st.tileText[i] ~= label then ctx.rebuild() end
  end
  if changed then ctx.invalidate() end
end

-- Lead in front of the chip text: the live dot, or the warning triangle (Ethos fonts lack a warning sign glyph).
local function leadW(h, dot, icon)
  if icon then return h // 2 + 6 end
  return dot and (h // 3 + 6) or 0
end

local function chipW(h, text, dot, icon)
  return textW(text) + 2 * math.floor(h / 2) + leadW(h, dot, icon)
end

local function chip(x, y, h, text, bg, fg, dot, icon)
  local padX = math.floor(h / 2)
  local lead = leadW(h, dot, icon)
  local w = textW(text) + 2 * padX + lead
  color(bg)
  lcd.drawFilledRectangle(x, y, w, h)
  if dot then
    color(dot)
    local r = math.max(3, h // 6)
    lcd.drawFilledCircle(x + padX + r, y + h // 2, r)
  elseif icon then
    local s = h // 2
    local tx, ty = x + padX, y + (h - s) // 2
    color(fg)
    lcd.drawFilledTriangle(tx + s // 2, ty, tx + s, ty + s, tx, ty + s)
    color(bg)
    lcd.drawLine(tx + s // 2, ty + s // 3, tx + s // 2, ty + s - 3)
  end
  color(fg)
  local _, th = lcd.getTextSize(text)
  lcd.drawText(x + padX + lead, y + math.floor((h - (th or 0)) / 2), text)
  return x + w
end

-- The warning chip must never drop out (sim pass 10, 480 and 640 px): short form "triangle n" first, then no gain chip.
function M.chipPlan(room, modeW, gainW, warnW, shortW, gap)
  local function fits(...)
    local sum, n = 0, select("#", ...)
    for i = 1, n do sum = sum + select(i, ...) end
    return sum + (n - 1) * gap <= room
  end
  if not warnW then return { mode = fits(modeW), gain = fits(modeW, gainW) } end
  if fits(modeW, gainW, warnW) then return { mode = true, gain = true, warn = "full" } end
  if fits(modeW, gainW, shortW) then return { mode = true, gain = true, warn = "short" } end
  if fits(modeW, warnW) then return { mode = true, warn = "full" } end
  if fits(modeW, shortW) then return { mode = true, warn = "short" } end
  return { warn = "short" }
end

function M.paint(ctx, st)
  local card = st.card
  if not card then return end
  local p = ctx.profile
  local g = GEO[p.size] or GEO.S
  local pal = p.palette
  local cp = CHIP[p.dark and "dark" or "light"]
  color(pal.card)
  lcd.drawFilledRectangle(card.x, card.y, card.w, card.h)
  color(pal.line)
  lcd.drawRectangle(card.x, card.y, card.w, card.h)

  local inner = math.floor((card.h - g.imgH) / 2)
  local img = { x = card.x + inner, y = card.y + inner, w = g.imgW, h = g.imgH }
  color(cp.imgBg)
  lcd.drawFilledRectangle(img.x, img.y, img.w, img.h)
  local ps = ctx.planState
  local image = ps and ps.result and ps.result.image
  if not image then image = st.defaultImage end
  if g.wingOnly and type(image) == "table" then image = { wing = image.wing } end
  -- The card has no badges, so the badge margin around the picture is given back to it.
  local m = ctx.plane.margin and ctx.plane:margin() or 0
  ctx.plane:draw(image, img.x - m, img.y - m, nil, img.w + 2 * m, img.h + 2 * m)

  local tx = img.x + img.w + p.gap
  local right = card.x + card.w - p.pad
  local info = ctx.modelInfo()
  local y = card.y + inner
  lcd.font(p.fonts.title or FONT_STD)
  color(pal.text)
  local name = fit(info.name ~= "" and info.name or "-", right - tx)
  local _, nh = lcd.getTextSize(name)
  lcd.drawText(tx, y, name)
  y = y + (nh or 0) + 2
  lcd.font(p.fonts.small or FONT_S)
  color(pal.text2)
  local sum
  if ps and ps.input then sum = M.summary(ctx, ps.input, p.size == "S") else sum = ctx.tr("home.noPlan") end
  local line = fit(sum, right - tx)
  local _, sh = lcd.getTextSize(line)
  lcd.drawText(tx, y, line)
  y = y + (sh or 0) + 4
  local chipY = math.min(y, card.y + card.h - g.chipH - 4)
  local h, gap = g.chipH, 6
  local mode, gain = st.mode or "", st.gain or ""
  local label, short, warnW, shortW
  if (st.warn or 0) > 0 then
    label, short = checkLabel(ctx, st.warn), tostring(st.warn)
    warnW, shortW = chipW(h, label), chipW(h, short, nil, true)
  end
  local plan = M.chipPlan(right - tx, chipW(h, mode, true), chipW(h, gain, true), warnW, shortW, gap)
  local x = tx
  if plan.mode then x = chip(x, chipY, h, mode, cp.bg, pal.text, pal.accent) + gap end
  if plan.gain then x = chip(x, chipY, h, gain, cp.bg, pal.text, pal.accent) + gap end
  st.warnRect = nil
  if plan.warn then
    local full = plan.warn == "full"
    local nx = chip(x, chipY, h, full and label or short, cp.warnBg, cp.warnText, nil, not full)
    st.warnRect = { x = x, y = chipY, w = nx - x, h = h, short = not full }
  end
end

-- Touching the warning chip opens the model check, like the chip link in the mockup.
function M.event(ctx, st, category, value, x, y)
  local r = st.warnRect
  if r and category == EVT_TOUCH and value == TOUCH_END and x and y then
    if x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h then
      ctx.nav.push("modelcheck")
      return true
    end
  end
  return nil
end

return M
