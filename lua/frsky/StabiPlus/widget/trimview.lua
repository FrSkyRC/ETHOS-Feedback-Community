-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Auto-Level-Trimm widget view kit: texts (built in wakeup), text fitting, colours, drawing primitives and the value
-- digit masks. Layout and painting of the full screen live in widget/trimlay.lua and widget/trimfull.lua; a smaller
-- zone only shows a hint (paintSmall).
local M = {}
local theme = use("ui/theme.lua")

local LIMIT = 20
M.LIMIT = LIMIT
M.AXES = { "ail", "ele" }
-- Design colours (Trimm-*.dc.html) as 0xRRGGBB; trackHi and btnOff are lighter/darker than the boards because the
-- simulator showed the board values without contrast on the radio screen.
local HEX = {
  bg = 0x0E1013, panel = 0x171A1F, line = 0x2A2F37, selBg = 0x373020, accent = 0xFFB638, errBg = 0x231617,
  errLine = 0xB3261E, text = 0xF1F3F5, text1 = 0xE6E9ED, text2 = 0x9AA4B2, muted = 0x5D6673, white = 0xFFFFFF,
  tabOn = 0xFFB638, accentBg = 0x373020, accentFg = 0xFFB638, greyBg = 0x262C34, warn = 0xF5B451, warnBg = 0x3A2A12,
  warnLine = 0x6B4A16, errText = 0xFFB4AB, btnLine = 0x3A414B, pressed = 0x34404E, trackHi = 0x39414C,
  tick = 0x56606D, footBg = 0x15181D, footWarn = 0x1D1A15, footErrLine = 0x4A2320, tile = 0x13161A, btnOff = 0x2E343C,
}

---------------------------------------------------------------------------------------------------------------------
-- Drawing: dry = the wakeup pass through the paint code that only fills the text fit cache and loads masks.

local syncTheme
local dry = false
local lastColor, lastFont = nil, nil

function M.reset()
  lastColor, lastFont = nil, nil
  syncTheme()
end

local function setColor(c)
  if dry then return end
  if c ~= lastColor then
    lastColor = c
    lcd.color(c)
  end
end
M.setColor = setColor

local function setFont(f)
  if f ~= lastFont then
    lastFont = f
    lcd.font(f)
  end
end
M.setFont = setFont

function M.fill(x, y, wd, h, c)
  if dry then return end
  setColor(c)
  lcd.drawFilledRectangle(x, y, wd, h)
end

function M.disc(x, y, r, c)
  if dry then return end
  setColor(c)
  lcd.drawFilledCircle(x, y, r)
end

function M.tri(x1, y1, x2, y2, x3, y3, c)
  if dry then return end
  setColor(c)
  lcd.drawFilledTriangle(x1, y1, x2, y2, x3, y3)
end

-- Resolved lcd colours per opacity step (1 = full, 0.5 = inactive card, ...); numbers only.
local COLORS = {}
local themeAccent, themeContrast

syncTheme = function()
  local pal = theme.get(true)
  if themeAccent == pal.accent and themeContrast == pal.onAccent then return end
  themeAccent, themeContrast = pal.accent, pal.onAccent
  HEX.accent, HEX.tabOn, HEX.accentFg = pal.accent, pal.accent, pal.accent
  HEX.selBg, HEX.accentBg, HEX.onAccent = pal.cardSel, pal.cardSel, pal.onAccent
  COLORS = {}
end
local function col(name, alpha)
  alpha = alpha or 1
  local set = COLORS[alpha]
  if not set then
    set = {}
    COLORS[alpha] = set
  end
  local c = set[name]
  if c == nil then
    local h, b = HEX[name], HEX.bg
    local function mix(s)
      local a, z = (h >> s) & 0xFF, (b >> s) & 0xFF
      return math.floor(z + (a - z) * alpha + 0.5)
    end
    c = lcd.RGB(mix(16), mix(8), mix(0))
    set[name] = c
  end
  return c
end
M.col = col

-- Ethos has no rounded rectangles: two rectangles and four filled circles.
local function fillRound(x, y, wd, h, r, c)
  if dry then return end
  setColor(c)
  r = math.max(0, math.min(r, wd // 2, h // 2))
  if r < 2 then
    lcd.drawFilledRectangle(x, y, wd, h)
    return
  end
  lcd.drawFilledRectangle(x + r, y, wd - 2 * r, h)
  lcd.drawFilledRectangle(x, y + r, wd, h - 2 * r)
  lcd.drawFilledCircle(x + r, y + r, r)
  lcd.drawFilledCircle(x + wd - r - 1, y + r, r)
  lcd.drawFilledCircle(x + r, y + h - r - 1, r)
  lcd.drawFilledCircle(x + wd - r - 1, y + h - r - 1, r)
end
M.fillRound = fillRound

function M.boxRound(x, y, wd, h, r, fill, border, t)
  fillRound(x, y, wd, h, r, border)
  fillRound(x + t, y + t, wd - 2 * t, h - 2 * t, math.max(0, r - t), fill)
end

-- Key focus: an accent frame around the whole widget, so the pilot sees the wheel belongs to it.
function M.focusFrame(W, H)
  local c = col("accent")
  M.fill(0, 0, W, 2, c)
  M.fill(0, H - 2, W, 2, c)
  M.fill(0, 0, 2, H, c)
  M.fill(W - 2, 0, 2, H, c)
end

---------------------------------------------------------------------------------------------------------------------
-- Masks (gfx/trim, tools/gen_trimgfx.py): value digits in Barlow SemiBold and the design's status icons, drawn in the
-- lcd colour. Loaded on first use and kept per instance (w.dg digits per size, w.ic icons).

local GFX = use("widget/trimgfx.lua")
local DIG = GFX.digits
M.DIGITS = DIG

local function loadMask(path)
  if not lcd.loadMask then return false end
  local ok, m = pcall(lcd.loadMask, path)
  return ok and m or false
end

-- Icon name in the box x, y, s x s: the largest generated size up to s, centred.
function M.icon(w, name, x, y, s, c)
  local size = GFX.icons[#GFX.icons]
  for _, z in ipairs(GFX.icons) do
    if z <= s then
      size = z
      break
    end
  end
  local key = name .. size
  local m = w.ic[key]
  if m == nil then
    m = loadMask("gfx/trim/i" .. size .. "/" .. name .. ".png")
    w.ic[key] = m
  end
  if m and not dry then
    setColor(c)
    lcd.drawMask(x + (s - size) // 2, y + (s - size) // 2, m)
  end
end

-- Status by kind: ok check, busy dot, warn triangle, err red disc with a white x, idle dot (card status lines).
function M.kindIcon(w, kind, x, y, s, a)
  if kind == "ok" then
    M.icon(w, "check", x, y, s, col("accentFg", a))
  elseif kind == "warn" then
    M.icon(w, "warn", x, y, s, col("warn", a))
  elseif kind == "err" then
    M.disc(x + s // 2, y + s // 2, s // 2, col("errLine"))
    M.icon(w, "x", x, y, s, col("white"))
  else
    M.disc(x + s // 2, y + s // 2, math.max(3, s // 4), col(kind == "busy" and "warn" or "muted", a))
  end
end

-- Footer icons of the boards: ok = accent disc with a contrasting check, idle = info ring.
function M.footIcon(w, kind, x, y, s)
  if kind == "ok" then
    M.disc(x + s // 2, y + s // 2, s // 2, col("tabOn"))
    M.icon(w, "okc", x, y, s, col("onAccent"))
  elseif kind == "idle" then
    M.icon(w, "info", x, y, s, col("text2"))
  else
    M.kindIcon(w, kind, x, y, s, 1)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Fonts and text fitting (cached per text slot until the view or the layout changes)

function M.font(...)
  for i = 1, select("#", ...) do
    local f = select(i, ...)
    if f ~= nil then return f end
  end
  return nil
end

-- Line height per font id, a radio constant (numbers only).
local FONT_H = {}
local function fontH(font)
  local h = FONT_H[font]
  if h == nil then
    setFont(font)
    local _
    _, h = lcd.getTextSize("0")
    h = h or 0
    FONT_H[font] = h
  end
  return h
end
M.fontH = fontH

local function textW(w, font, s)
  setFont(font)
  local tw = lcd.getTextSize(s)
  return math.ceil((tw or 0) * (w.fitScale or 1))
end
M.textW = textW

local function sepW(font) return math.max(7, fontH(font) * 45 // 100) end

local function measure(w, font, parts)
  local widths, total = {}, 0
  for i, p in ipairs(parts) do
    widths[i] = textW(w, font, p)
    total = total + widths[i]
  end
  return widths, total + sepW(font) * math.max(0, #parts - 1)
end

function M.widthOf(w, font, parts)
  local _, t = measure(w, font, parts)
  return t
end

local function dropLast(s)
  local i = #s
  while i > 1 and (s:byte(i) & 0xC0) == 0x80 do i = i - 1 end
  return s:sub(1, i - 1)
end

-- First variant that fits the room; only when none fits the narrowest is cut with ".." (counted in w.cuts).
function M.fit(w, id, vars, font, room)
  local e = w.fit[id]
  if e and e.vars == vars and e.room == room and e.font == font then return e end
  local parts, widths, total
  local best, bestW, bestT = nil, nil, math.huge
  for _, cand in ipairs(vars) do
    widths, total = measure(w, font, cand)
    parts = cand
    if total <= room then break end
    if total < bestT then best, bestW, bestT = cand, widths, total end
  end
  if total > room then
    w.cuts, w.lastCut = (w.cuts or 0) + 1, id
    local cut = {}
    for i, p in ipairs(best) do cut[i] = p end
    widths, total = bestW, bestT
    while #cut > 0 and total > room do
      local last = cut[#cut]
      while #last > 0 and total > room do
        last = dropLast(last)
        cut[#cut] = last .. ".."
        widths, total = measure(w, font, cut)
      end
      if total > room then cut[#cut] = nil end
    end
    parts = cut
    widths, total = measure(w, font, cut)
  end
  e = { vars = vars, room = room, font = font, parts = parts, widths = widths, total = total, sep = sepW(font) }
  w.fit[id] = e
  return e
end

-- " | " in a text is drawn as a middle dot (no Ethos font has U+00B7), centred in its gap at mid x-height.
function M.drawFit(e, x, y, align, c)
  if dry then return end
  local px = x
  if align == "center" then px = x - e.total // 2 elseif align == "right" then px = x - e.total end
  setColor(c)
  setFont(e.font)
  local fh = fontH(e.font)
  local r = fh >= 24 and 2 or 1
  for i, p in ipairs(e.parts) do
    lcd.drawText(px, y, p)
    px = px + e.widths[i]
    if i < #e.parts then
      lcd.drawFilledCircle(px + e.sep // 2, y + fh * 55 // 100, r)
      px = px + e.sep
    end
  end
end

-- Fit and draw in one call; returns the fit entry.
function M.text(w, id, vars, font, room, x, y, align, c)
  local e = M.fit(w, id, vars, font, room)
  M.drawFit(e, x, y, align, c)
  return e
end

-- Pill chip ending at x (right aligned): optional lead "dot" | "check" | "warn", 1 px border when border is set.
function M.chip(w, id, vars, font, x, y, h, room, padX, fill, fg, lead, leadC, border)
  local e = M.fit(w, id, vars, font, room)
  local is = h * 55 // 100
  local leadW = lead and (lead == "dot" and 8 or is) + 6 or 0
  local wd = e.total + 2 * padX + leadW
  local x0 = x - wd
  if border then
    M.fillRound(x0, y, wd, h, h // 2, border)
    M.fillRound(x0 + 1, y + 1, wd - 2, h - 2, h // 2 - 1, fill)
  else
    M.fillRound(x0, y, wd, h, h // 2, fill)
  end
  local lx, cy = x0 + padX, y + h // 2
  if lead == "dot" then
    M.disc(lx + 4, cy, 4, leadC)
  elseif lead then
    M.icon(w, lead, lx, cy - is // 2, is, leadC)
  end
  M.drawFit(e, lx + leadW, y + (h - fontH(font)) // 2, "left", fg)
  return wd
end

---------------------------------------------------------------------------------------------------------------------
-- Value digits

local FILE = { ["+"] = "p", ["-"] = "m" }

function M.digitsW(e, s)
  local n = 0
  for i = 1, #s do n = n + (e.w[s:sub(i, i)] or 0) end
  return n
end

-- Digit masks per glyph on first use (w.dg per size); a layout keeps only its sizes.
local function mask(w, e, ch)
  local set = w.dg[e.s]
  if not set then
    set = {}
    w.dg[e.s] = set
  end
  local m = set[ch]
  if m == nil then
    m = loadMask("gfx/trim/d" .. e.s .. "/" .. (FILE[ch] or ch) .. ".png")
    set[ch] = m
  end
  return m
end

function M.keepSizes(w, list)
  local keep = {}
  for _, e in ipairs(list) do
    if e then keep[e.s] = w.dg and w.dg[e.s] or {} end
  end
  w.dg = keep
end

-- s centred on cx at top y.
function M.drawDigits(w, e, s, cx, y, c)
  local x = cx - M.digitsW(e, s) // 2
  setColor(c)
  for i = 1, #s do
    local ch = s:sub(i, i)
    local m = e.w[ch] and mask(w, e, ch)
    if m and not dry then lcd.drawMask(x, y, m) end
    x = x + (e.w[ch] or 0)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- View model: built by widget/trimtext.lua, which is compiled per state change and dropped (its code stays off the
-- heap). The key lists stay here for the layout and the tests.

M.MODE_KEYS = { "level", "stab", "off", "hover", "knife", "unknown" }
M.MODE_LONG = { level = true, stab = true, off = true }
M.LINK_KEYS = { "ok", "lost", "search", "none", "unsupported", "paused" }
M.FOOT_KEYS = { "written", "read", "busy", "limit", "err", "idle", "idleN", "lost", "tool", "other", "search", "none",
  "unsupported", "hold", "noMode", "atStart" }
M.SUB_KEYS = { "ok", "read", "busy", "limit", "err", "idle", "lost", "lostR", "wait", "unread" }

local SEP = " | "
function M.split(s)
  local parts, i = {}, 1
  while true do
    local a, b = s:find(SEP, i, true)
    if not a then
      parts[#parts + 1] = s:sub(i)
      return parts
    end
    parts[#parts + 1] = s:sub(i, a - 1)
    i = b + 1
  end
end

function M.build(w)
  local chunk = loadfile("widget/trimtext.lua")
  w.view = chunk().build(w, M)
  return w.view
end

---------------------------------------------------------------------------------------------------------------------
-- Layout dispatch, hit test, prefit and paint

M.COMPACT_W = 400
M.COMPACT_H = 230

local function compact(W, H) return W < M.COMPACT_W or H < M.COMPACT_H end


function M.layout(w, W, H)
  M.reset()
  local v = w.view or M.build(w)
  local chunk = loadfile("widget/trimlay.lua")
  local L = chunk()[compact(W, H) and "small" or "full"](w, W, H, v, M)
  L.W, L.H, L.touch, L.cfgRev, L.scale = W, H, v.touch, w.cfgRev, w.fitScale or 1
  return L
end

-- Layout measures many texts, so it runs in wakeup (no per-call limit) for the size the last paint asked for.
function M.relayout(w)
  if not w.wantW or not w.view then return false end
  w.fit = {}
  w.dg, w.ic = w.dg or {}, w.ic or {}
  w.lay = M.layout(w, w.wantW, w.wantH)
  M.keepSizes(w, w.lay.digits or {})
  w.wantW, w.wantH = nil, nil
  -- The texts are fitted in the next wakeup (prefit); until then paint shows the background only
  w.unfitted = true
  return true
end

function M.hit(w, x, y)
  local L = w.lay
  if not L or type(x) ~= "number" or type(y) ~= "number" then return nil end
  for _, e in ipairs(L.hits) do
    local r = e.r
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return e.id end
  end
  return nil
end

-- Smaller zone: trimming needs the value, the scale and the confirmation in view, so the zone only names what it is.
local function paintSmall(w, L, v)
  M.boxRound(0, 0, L.W, L.H, 8, col("panel"), col("line"), 1)
  M.text(w, "title", v.titleV2, L.fT, L.room, L.W // 2, L.titleY, "center", col("text"))
  M.text(w, "need", v.needFull, L.fHint, L.room, L.W // 2, L.hintY, "center", col("text2"))
end

local function body(w, L, v)
  if L.compact then
    paintSmall(w, L, v)
  else
    use("widget/trimfull.lua").paint(w, L, v, M)
    if w.focus then M.focusFrame(L.W, L.H) end
  end
end

-- Wakeup after a view rebuild or relayout: every text is fitted and every needed mask loaded here.
function M.prefit(w)
  local L, v = w.lay, w.view
  if not L or not v then return end
  lastFont = nil
  dry = true
  local ok, err = pcall(body, w, L, v)
  dry = false
  if not ok then error(err, 0) end
  w.unfitted = nil
end

function M.paint(w)
  local W, H = lcd.getWindowSize()
  if not W or not H or W <= 0 or H <= 0 then return end
  local v = w.view
  if not v then return end
  local L = w.lay
  M.reset()
  M.fill(0, 0, W, H, col("bg"))
  if not L or L.W ~= W or L.H ~= H or L.touch ~= v.touch or L.cfgRev ~= w.cfgRev or L.scale ~= (w.fitScale or 1) then
    w.wantW, w.wantH = W, H
    return
  end
  if w.unfitted then return end
  body(w, L, v)
end

return M
