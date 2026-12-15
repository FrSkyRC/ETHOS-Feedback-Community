-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Shared colours in 0xRRGGBB. Read the radio highlight without changing its theme.
local M = {}
local BASE = {
  dark = { bg = 0x0E1013, card = 0x171A1F, text = 0xE6E9ED, text2 = 0x9AA4B2, muted = 0x5D6673,
    line = 0x2A2F37, warn = 0xF0A030, ringRed = 0xF0524F, badgeFill = 0x15181D, badgeText = 0xFFFFFF, ringAux = 0x6B7480,
    selected = 0xFFFFFF, fill = 0x262C34, stroke = 0xC9D1DB },
  light = { bg = 0xEEF1F5, card = 0xFFFFFF, text = 0x1B1F24, text2 = 0x56606D, muted = 0x8A939F,
    line = 0xD5DBE2, warn = 0xA85F00, ringRed = 0xC62828, badgeFill = 0x15181D, badgeText = 0xFFFFFF, ringAux = 0x6B7480,
    selected = 0x1B1F24, fill = 0xE3E8EE, stroke = 0x56606D },
}
local cache = {}

function M.dark()
  if lcd and lcd.darkMode then
    local ok, value = pcall(lcd.darkMode)
    if ok then return value and true or false end
  end
  return true
end

-- ETHOS 26.1 uses RGB565 below its opacity bits; host tests may use RGB888.
local function hex(value)
  if (lcd.RGB(255, 0, 0) & 0xFFFFFF) ~= 0xF800 then return value & 0xFFFFFF end
  local r, g, b = (value >> 11) & 31, (value >> 5) & 63, value & 31
  return (((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | (b << 3) | (b >> 2)
end

local function read(index, fallback)
  if index ~= nil and lcd and lcd.themeColor and lcd.RGB then
    local ok, value = pcall(lcd.themeColor, index)
    if ok and type(value) == "number" then return hex(value) end
  end
  return fallback
end

local function blend(bg, fg)
  local out = 0
  for shift = 0, 16, 8 do
    local a, b = (bg >> shift) & 255, (fg >> shift) & 255
    out = out | (math.floor(a + (b - a) * 0.14 + 0.5) << shift)
  end
  return out
end

-- True when two colours are hard to tell apart (sum of the channel differences below 90).
function M.near(a, b)
  local d = 0
  for shift = 0, 16, 8 do d = d + math.abs(((a >> shift) & 255) - ((b >> shift) & 255)) end
  return d < 90
end

function M.get(dark)
  if dark == nil then dark = M.dark() end
  local mode = dark and "dark" or "light"
  local accent = read(THEME_HIGHLIGHT_COLOR, 0xFFB638)
  local contrast = read(THEME_HIGHLIGHT_CONTRASTING_COLOR, 0x000000)
  local p = cache[mode]
  if not p or p.accent ~= accent or p.onAccent ~= contrast then
    p = {}
    for k, v in pairs(BASE[mode]) do p[k] = v end
    p.accent, p.onAccent = accent, contrast
    -- Warning rings red: in orange they matched the default orange highlight of the stabilized rings (simulator
    -- 13.12.). With a highlight close to that red, the orange warning colour stays apart from it instead.
    p.ok, p.ringStab = accent, accent
    p.ringWarn = M.near(accent, p.ringRed) and p.warn or p.ringRed
    p.cardSel = blend(p.card, accent)
    cache[mode] = p
  end
  return p
end

return M
