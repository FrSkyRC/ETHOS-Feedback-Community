-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Screen profiles: one set of measures per window class so pages never hard-code pixel sizes.
local M = {}

-- Ethos wizard picture sizes; 640x360 and 480x320 radios share the small set.
local IMG = {
  L = { airplane = { 440, 75 }, glider = { 440, 44 }, tail = { 219, 203 }, tailType = { 224, 106 } },
  S = { airplane = { 265, 45 }, glider = { 265, 26 }, tail = { 143, 132 }, tailType = { 135, 64 } },
}

-- rowH, valueX/valueW and fieldY/fieldH are measured on Ethos 26.1.2 (form line height, getFieldSlots {0} slot).
local BASE = {
  L = { titleH = 48, rowH = 58, row2H = 72, headH = 32, barH = 64, btnH = 40, pad = 16, gap = 12,
    labelW = 200, fieldW = 220, colW = 170, chW = 120, statusW = 180, touch = 44, badgeR = 11, imgGap = 8,
    valueX = 380, valueW = 400, fieldY = 8, fieldH = 40,
    fonts = { title = "FONT_L", label = "FONT_STD", small = "FONT_S", badge = "FONT_S", window = "FONT_L" } },
  M = { titleH = 44, rowH = 51, row2H = 62, headH = 28, barH = 52, btnH = 40, pad = 12, gap = 10,
    labelW = 160, fieldW = 170, colW = 130, chW = 90, statusW = 140, touch = 40, badgeR = 9, imgGap = 6,
    valueX = 325, valueW = 300, fieldY = 5, fieldH = 40,
    fonts = { title = "FONT_L", label = "FONT_STD", small = "FONT_XS", badge = "FONT_XS", window = "FONT_L" } },
  S = { titleH = 40, rowH = 43, row2H = 52, headH = 26, barH = 44, btnH = 32, pad = 8, gap = 8,
    labelW = 120, fieldW = 140, colW = 100, chW = 70, statusW = 110, touch = 36, badgeR = 9, imgGap = 5,
    valueX = 225, valueW = 240, fieldY = 5, fieldH = 32,
    fonts = { title = "FONT_STD", label = "FONT_S", small = "FONT_XS", badge = "FONT_XS", window = "FONT_L" } },
}

-- Window title room between the back arrow and the status icons (26.1.2 room 665/557/401 px, a margin kept).
-- logo: title widths in FONT_L that would end inside the ETHOS logo the system menu leaves in the title bar.
-- w: room left of the status icons. On the X18RS with a receiver connected (USB, RSSI "100 dB 2.4G", sound, battery)
-- the icons start at x 585 (radio test 19.11.2026; the simulator shows no RSSI, 650 ran under the icons). M and S are
-- not measured on a radio with a receiver yet. w and logo count from the start of the title text (x 55 on L), and the
-- window title draws about 4 % wider than getTextSize in FONT_L measures (simulator 26.2.0, 21.11.2026: measured 519,
-- ink x 55..593). 570 ran under the RSSI icon (radio test 20.11.2026, page Settings). Radio test 21.11.2026: with
-- "100 dB" the first icon starts at x 572 (x 588 with "98 dB"), 500 drew 507 px (x 55..561); 480 ends near x 554.
local TITLE = {
  L = { w = 480, charW = 13, logo = { from = 283, to = 407 } },
  -- M to: the X14 title starts at x 10, not 25, and the logo ends at x 369 (sim pass 7).
  M = { w = 545, charW = 12, logo = { from = 244, to = 360 } },
  S = { w = 385, charW = 10, logo = { from = 180, to = 252 } },
}

local theme = use("ui/theme.lua")

function M.sizeClass(w)
  w = tonumber(w) or 0
  if w >= 780 then return "L" end
  if w >= 620 then return "M" end
  return "S"
end

function M.rgb(hex)
  local r, g, b = (hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF
  if lcd and lcd.RGB then return lcd.RGB(r, g, b) end
  return hex
end

local function copy(t)
  local o = {}
  for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end
  return o
end

-- dark: optional override; default asks lcd.darkMode() when available.
function M.get(w, h, dark)
  if w == nil and lcd and lcd.getWindowSize then w, h = lcd.getWindowSize() end
  local size = M.sizeClass(w)
  local p = copy(BASE[size])
  p.size, p.w, p.h = size, w or 0, h or 0
  p.img = copy(IMG[size == "L" and "L" or "S"])
  p.imgSet = size == "L" and "L" or "S"
  p.titleW, p.titleCharW, p.titleLogo = TITLE[size].w, TITLE[size].charW, TITLE[size].logo
  local names = p.fonts
  p.fontNames = names
  p.fonts = {}
  for k, name in pairs(names) do p.fonts[k] = _ENV[name] end
  if dark == nil then
    dark = true
    if lcd and lcd.darkMode then
      local ok, d = pcall(lcd.darkMode)
      if ok then dark = d and true or false end
    end
  end
  p.dark = dark
  p.palette = copy(theme.get(dark))
  -- Widest value table that still fits: label column plus n equal columns.
  function p.columns(n, labelW)
    labelW = labelW or p.labelW
    local avail = p.w - 2 * p.pad - labelW - n * p.gap
    local cw = math.min(p.colW, math.floor(avail / n))
    local rects, x = {}, p.pad + labelW + p.gap
    for i = 1, n do
      rects[i] = { x = x, w = cw }
      x = x + cw + p.gap
    end
    return rects
  end
  return p
end

return M
