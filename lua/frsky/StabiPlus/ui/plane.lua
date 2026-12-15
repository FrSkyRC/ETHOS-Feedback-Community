-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Airplane picture: the Ethos 26.1 model-wizard bitmaps (wing strip + tail) with our channel badges on top.
local M = {}

local PATH = "SYSTEM:/bitmaps/system/"
-- X18RS 26.2.0 (radio test 20./21.11.2026, StabiPlus 0.2.0): the files lie on the radio drive (/bitmaps/system, PNG
-- intact), yet loadBitmap on SYSTEM: logged "empty or missing file". The radio drive comes first; the simulator has
-- them only under SYSTEM: (26.2.0: io.open on RADIO: and on /bitmaps finds nothing there).
local ROOTS = { "RADIO:/bitmaps/system/", "/bitmaps/system/", PATH }
local PNG = string.char(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
local MAX_CACHE = 2

-- Badge centres measured on the 26.1 PNGs (L = X20, S = X14/480x320); strings keep RAM low until an image is parsed.
local DATA = {
  L = {
    airplane_00A00F = "440x75",
    airplane_00A01F = "440x75 flap_l=100,55 flap_r=339,55",
    airplane_00A02F = "440x75 flap_l=100,55 flap_r=339,55",
    airplane_00A04F = "440x75 flap_lo=57,55 flap_li=145,55 flap_ri=296,55 flap_ro=383,55",
    airplane_01A00F = "440x75 ail_l=100,55 ail_r=339,55",
    airplane_01A01F = "440x75 ail_l=57,55 ail_r=382,55 flap_l=145,55 flap_r=294,55",
    airplane_01A02F = "440x75 ail_l=57,55 ail_r=382,55 flap_l=145,55 flap_r=294,55",
    airplane_01A04F = "440x75 ail_l=45,55 ail_r=388,55 flap_lo=99,55 flap_li=155,55 flap_ri=277,55 flap_ro=332,55",
    airplane_02A00F = "440x75 ail_l=100,55 ail_r=339,55",
    airplane_02A01F = "440x75 ail_l=57,55 ail_r=382,55 flap_l=145,55 flap_r=294,55",
    airplane_02A02F = "440x75 ail_l=57,55 ail_r=382,55 flap_l=145,55 flap_r=294,55",
    airplane_02A04F = "440x75 ail_l=45,55 ail_r=388,55 flap_lo=99,55 flap_li=155,55 flap_ri=277,55 flap_ro=332,55",
    airplane_04A00F = "440x75 ail_lo=57,55 ail_li=145,55 ail_ri=296,55 ail_ro=383,55",
    airplane_04A01F = "440x75 ail_lo=45,55 ail_li=101,55 ail_ri=339,55 ail_ro=395,55 flap_l=158,55 flap_r=282,55",
    airplane_04A02F = "440x75 ail_lo=45,55 ail_li=101,55 ail_ri=339,55 ail_ro=395,55 flap_l=158,55 flap_r=282,55",
    airplane_04A04F = "440x75 ail_lo=37,55 ail_li=81,55 ail_ri=360,55 ail_ro=402,55 flap_lo=122,55 flap_li=165,55 flap_ri=274,55 flap_ro=317,55",
    glider_00A00F = "440x43",
    glider_00A01F = "440x44 flap_l=117,31 flap_r=323,31",
    glider_00A02F = "440x44 flap_l=117,31 flap_r=323,31",
    glider_00A04F = "440x44 flap_lo=66,29 flap_li=162,30 flap_ri=278,30 flap_ro=374,29",
    glider_01A00F = "440x44 ail_l=117,31 ail_r=323,31",
    glider_01A01F = "440x44 ail_l=66,28 ail_r=374,28 flap_l=162,30 flap_r=278,30",
    glider_01A02F = "440x44 ail_l=66,28 ail_r=374,28 flap_l=162,30 flap_r=278,30",
    glider_01A04F = "440x44 ail_l=47,28 ail_r=392,28 flap_lo=112,29 flap_li=177,30 flap_ri=262,30 flap_ro=328,29",
    glider_02A00F = "440x44 ail_l=117,31 ail_r=323,31",
    glider_02A01F = "440x44 ail_l=66,28 ail_r=374,28 flap_l=162,30 flap_r=278,30",
    glider_02A02F = "440x44 ail_l=66,28 ail_r=374,28 flap_l=162,30 flap_r=278,30",
    glider_02A04F = "440x44 ail_l=47,28 ail_r=392,28 flap_lo=112,29 flap_li=177,30 flap_ri=262,30 flap_ro=328,29",
    glider_04A00F = "440x44 ail_lo=66,28 ail_li=162,30 ail_ri=278,30 ail_ro=374,28",
    glider_04A01F = "440x44 ail_lo=47,28 ail_li=112,29 ail_ri=327,29 ail_ro=391,28 flap_l=177,30 flap_r=263,30",
    glider_04A02F = "440x44 ail_lo=47,28 ail_li=112,29 ail_ri=327,29 ail_ro=391,28 flap_l=177,30 flap_r=263,30",
    glider_04A04F = "440x44 ail_lo=39,28 ail_li=88,29 ail_ri=352,29 ail_ro=401,28 flap_lo=137,31 flap_li=186,32 flap_ri=256,32 flap_ro=304,31",
    tail_01R01E = "219x203 ele_l=57,84 ele_r=172,119 rud=124,56",
    tail_01R02E = "219x203 ele_l=57,84 ele_r=172,119 rud=124,56",
    tail_01R04E = "219x203 ele_lo=46,81 ele_li=70,90 ele_ri=156,114 ele_ro=192,125 rud=126,55",
    tail_02R01E = "220x203 ele_l=57,84 ele_r=173,119 rud_top=126,31 rud_bot=125,78",
    tail_02R02E = "220x203 ele_l=57,84 ele_r=173,119 rud_top=126,31 rud_bot=125,78",
    tail_02R04E = "220x203 ele_lo=47,80 ele_li=70,90 ele_ri=157,114 ele_ro=193,125 rud_top=125,32 rud_bot=124,79",
    tail_v = "224x106 v_l=64,79 v_r=160,79",
  },
  S = {
    airplane_00A00F = "265x45",
    airplane_00A01F = "265x45 flap_l=60,33 flap_r=204,33",
    airplane_00A02F = "265x45 flap_l=60,33 flap_r=204,33",
    airplane_00A04F = "265x45 flap_lo=34,33 flap_li=87,33 flap_ri=178,33 flap_ro=231,33",
    airplane_01A00F = "265x45 ail_l=60,33 ail_r=204,33",
    airplane_01A01F = "265x45 ail_l=34,33 ail_r=230,33 flap_l=87,33 flap_r=177,33",
    airplane_01A02F = "265x45 ail_l=34,33 ail_r=230,33 flap_l=87,33 flap_r=177,33",
    airplane_01A04F = "265x45 ail_l=27,33 ail_r=234,33 flap_lo=60,33 flap_li=94,33 flap_ri=167,33 flap_ro=200,33",
    airplane_02A00F = "265x45 ail_l=60,33 ail_r=204,33",
    airplane_02A01F = "265x45 ail_l=34,33 ail_r=230,33 flap_l=87,33 flap_r=177,33",
    airplane_02A02F = "265x45 ail_l=34,33 ail_r=230,33 flap_l=87,33 flap_r=177,33",
    airplane_02A04F = "265x45 ail_l=27,33 ail_r=234,33 flap_lo=60,33 flap_li=94,33 flap_ri=167,33 flap_ro=200,33",
    airplane_04A00F = "265x45 ail_lo=34,33 ail_li=87,33 ail_ri=178,33 ail_ro=231,33",
    airplane_04A01F = "265x45 ail_lo=27,33 ail_li=61,33 ail_ri=204,33 ail_ro=238,33 flap_l=95,33 flap_r=170,33",
    airplane_04A02F = "265x45 ail_lo=27,33 ail_li=61,33 ail_ri=204,33 ail_ro=238,33 flap_l=95,33 flap_r=170,33",
    airplane_04A04F = "265x45 ail_lo=22,33 ail_li=49,33 ail_ri=217,33 ail_ro=242,33 flap_lo=74,33 flap_li=100,33 flap_ri=165,33 flap_ro=191,33",
    glider_00A00F = "265x26",
    glider_00A01F = "265x26 flap_l=70,18 flap_r=195,18",
    glider_00A02F = "265x26 flap_l=70,18 flap_r=195,18",
    glider_00A04F = "265x26 flap_lo=40,17 flap_li=97,18 flap_ri=168,18 flap_ro=225,17",
    glider_01A00F = "265x26 ail_l=70,18 ail_r=195,18",
    glider_01A01F = "265x26 ail_l=40,17 ail_r=225,17 flap_l=97,18 flap_r=168,18",
    glider_01A02F = "265x26 ail_l=40,17 ail_r=225,17 flap_l=97,18 flap_r=168,18",
    glider_01A04F = "265x26 ail_l=28,17 ail_r=236,17 flap_lo=67,18 flap_li=106,18 flap_ri=158,18 flap_ro=198,18",
    glider_02A00F = "265x26 ail_l=70,18 ail_r=195,18",
    glider_02A01F = "265x26 ail_l=40,17 ail_r=225,17 flap_l=97,18 flap_r=168,18",
    -- The 26.1 file for this variant is shifted right and cut off; these centres follow the real pixels.
    glider_02A02F = "265x26 ail_l=46,20 ail_r=248,20 flap_l=112,20 flap_r=194,20",
    glider_02A04F = "265x26 ail_l=28,17 ail_r=236,17 flap_lo=67,18 flap_li=106,18 flap_ri=158,18 flap_ro=198,18",
    glider_04A00F = "265x26 ail_lo=40,17 ail_li=98,18 ail_ri=167,18 ail_ro=225,17",
    glider_04A01F = "265x26 ail_lo=28,17 ail_li=67,18 ail_ri=197,18 ail_ro=236,17 flap_l=107,18 flap_r=158,18",
    glider_04A02F = "265x26 ail_lo=28,17 ail_li=67,18 ail_ri=197,18 ail_ro=236,17 flap_l=107,18 flap_r=158,18",
    glider_04A04F = "265x26 ail_lo=23,17 ail_li=53,17 ail_ri=212,17 ail_ro=242,17 flap_lo=82,19 flap_li=112,19 flap_ri=154,19 flap_ro=184,19",
    tail_01R01E = "143x132 ele_l=37,55 ele_r=113,77 rud=83,36",
    tail_01R02E = "143x132 ele_l=37,55 ele_r=113,77 rud=83,36",
    tail_01R04E = "142x132 ele_lo=30,52 ele_li=45,59 ele_ri=101,74 ele_ro=125,81 rud=82,36",
    tail_02R01E = "143x132 ele_l=37,55 ele_r=112,77 rud_top=82,20 rud_bot=82,51",
    tail_02R02E = "143x132 ele_l=37,55 ele_r=112,77 rud_top=82,20 rud_bot=82,51",
    tail_02R04E = "143x132 ele_lo=31,52 ele_li=45,59 ele_ri=101,74 ele_ro=125,81 rud_top=81,20 rud_bot=81,51",
    tail_v = "135x64 v_l=39,48 v_r=96,48",
  },
}

-- One-servo surfaces are painted as a pair in Ethos; the badge goes on one half (elevator: near half, like the concept).
local ALIAS = { ail = "ail_l", flap = "flap_l", ele = "ele_r", rud = "rud_top", rud_top = "rud", v = "v_l" }

local C = {
  ail = 0xEA7F2B, flap = 0x17A4A4, ele = 0xEA5514, rud = 0x601986, v = 0x076BAF,
  wing = 0xFFFFFF, wingLine = 0xAFAFAF, body = 0xEFEFEF, bodyLine = 0x231815,
  fill = 0x15181D, text = 0xFFFFFF, stab = 0xFFB638, aux = 0x6B7480, warn = 0xF0A030,
}

-- Colours are asked for many times per paint: each hex value is converted once (paint stays under 10000 instructions)
local RGB = {}
local function rgb(hex)
  local c = RGB[hex]
  if c == nil then
    c = lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF)
    RGB[hex] = c
  end
  return c
end

local function round(v)
  return math.floor(v + 0.5)
end

local function kindOf(surface)
  return surface:match("^(%a+)")
end

function M.path(name)
  return PATH .. name .. ".png"
end

local parsed = { L = {}, S = {} }

-- Returns {w, h, spots = {[surface] = {x, y}}, order = {...}} or nil for names we have no table for.
function M.info(name, set)
  set = (set == "L") and "L" or "S"
  local cached = parsed[set][name]
  if cached then return cached end
  local s = DATA[set][name]
  if not s then return nil end
  local w, h = s:match("^(%d+)x(%d+)")
  local info = { name = name, w = tonumber(w), h = tonumber(h), spots = {}, order = {} }
  for key, x, y in s:gmatch("([%a_]+)=(%d+),(%d+)") do
    info.spots[key] = { x = tonumber(x), y = tonumber(y) }
    info.order[#info.order + 1] = key
  end
  parsed[set][name] = info
  return info
end

function M.names()
  local list = {}
  for name in pairs(DATA.L) do list[#list + 1] = name end
  table.sort(list)
  return list
end

-- Wing first, tail below; tail_none and unknown names are skipped (the concept shows nothing there).
local function partsOf(image)
  if type(image) == "string" then return { image } end
  if type(image) ~= "table" then return {} end
  local list = {}
  if image.wing then list[#list + 1] = image.wing end
  if image.tail then list[#list + 1] = image.tail end
  for _, n in ipairs(image) do list[#list + 1] = n end
  return list
end

local P = {}
P.__index = P

function M.new(profile)
  profile = profile or {}
  local self = setmetatable({}, P)
  self.prof = profile
  self.set = (profile.imgSet == "L" or profile.size == "L") and "L" or "S"
  self.r = profile.badgeR or (self.set == "L" and 11 or 9)
  self.gap = profile.imgGap or (self.set == "L" and 8 or 5)
  self.cache, self.order, self.failed = {}, {}, {}
  self._hits = {}
  return self
end

function P:cachedCount()
  return #self.order
end

-- Rough RAM of cached bitmaps: Ethos keeps 16-bit pixels.
function P:ram()
  local n = 0
  for _, name in ipairs(self.order) do
    local b = self.cache[name]
    n = n + b.w * b.h * 2
  end
  return n
end

local function touch(self, name)
  for i, n in ipairs(self.order) do
    if n == name then
      table.remove(self.order, i)
      break
    end
  end
  self.order[#self.order + 1] = name
end

-- A missing or empty file is skipped before loadBitmap: Ethos would log "Bitmap::load(...) failed" on every open (X18RS
-- 26.2.0, radio test 20.11.2026). io.open tells present from missing SYSTEM: files (simulator 26.2.0, 21.11.2026); the
-- first 8 bytes must be the PNG signature. Returns true, false, or nil when io cannot tell (no io, open raises).
local function usable(path)
  if not (io and io.open) then return nil end
  local ok, f = pcall(io.open, path, "rb")
  if not ok then return nil end
  if not f then return false end
  local okR, head = pcall(f.read, f, 8)
  pcall(f.close, f)
  return okR and head == PNG
end

-- Every place holding a usable file, in ROOTS order; when io cannot tell anywhere, the SYSTEM: path as before.
function M.candidates(name)
  local out, unknown = {}, false
  for _, root in ipairs(ROOTS) do
    local path = root .. name .. ".png"
    local u = usable(path)
    if u then out[#out + 1] = path elseif u == nil then unknown = true end
  end
  if #out == 0 and unknown then out[1] = M.path(name) end
  return out
end

-- A bitmap of size > 0 from path, else nil.
local function load(path)
  local ok, bmp = pcall(lcd.loadBitmap, path)
  if not (ok and bmp) then return nil end
  local okW, bw = pcall(bmp.width, bmp)
  local okH, bh = pcall(bmp.height, bmp)
  local w, h = okW and tonumber(bw) or 0, okH and tonumber(bh) or 0
  if w <= 0 or h <= 0 then return nil end
  return bmp, w, h
end

-- Ethos never returns nil for a missing file, only a 0x0 bitmap; both count as failure.
function P:bitmap(name)
  if self.failed[name] then return nil end
  local c = self.cache[name]
  if c then
    touch(self, name)
    return c
  end
  local bmp, w, h
  if lcd and lcd.loadBitmap then
    -- A place whose file Ethos still cannot load (0x0) hands over to the next one.
    for _, path in ipairs(M.candidates(name)) do
      bmp, w, h = load(path)
      if bmp then break end
    end
  end
  if not bmp then
    self.failed[name] = true
    return nil
  end
  c = { bmp = bmp, w = w, h = h }
  self.cache[name] = c
  touch(self, name)
  while #self.order > MAX_CACHE do
    local old = table.remove(self.order, 1)
    self.cache[old] = nil
  end
  return c
end

function P:free()
  self.cache, self.order, self.failed = {}, {}, {}
  self._hits = {}
  self.last = nil
  self.lastLay = nil
end

-- Space a badge needs around its centre: ring, selection ring and the warning/direction glyphs.
function P:margin()
  return self.r + 5
end

-- Fits the composite into the box (scaled down if needed) and returns part rects and badge centres.
function P:layout(image, x, y, w, h)
  local parts = {}
  local cw, chh = 0, 0
  for _, name in ipairs(partsOf(image)) do
    local info = M.info(name, self.set)
    if info then
      local pw, ph = info.w, info.h
      local c = self:bitmap(name)
      if c then pw, ph = c.w, c.h end
      parts[#parts + 1] = { name = name, info = info, nw = pw, nh = ph, bitmap = c ~= nil }
      cw = math.max(cw, pw)
      chh = chh + ph
    end
  end
  if #parts == 0 then return nil end
  chh = chh + self.gap * (#parts - 1)
  local m = self:margin()
  if w == nil or h == nil then
    w, h = cw + 2 * m, chh + 2 * m
  end
  local s = math.min(1, (w - 2 * m) / cw, (h - 2 * m) / chh)
  if s <= 0 then return nil end
  local L = { x = x, y = y, w = w, h = h, scale = s, parts = parts, spots = {} }
  local total = 0
  for _, p in ipairs(parts) do
    p.w, p.h = math.floor(p.nw * s), math.floor(p.nh * s)
    total = total + p.h
  end
  local gap = math.floor(self.gap * s)
  total = total + gap * (#parts - 1)
  local cy = y + m + math.floor((h - 2 * m - total) / 2)
  for _, p in ipairs(parts) do
    p.x = x + math.floor((w - p.w) / 2)
    p.y = cy
    cy = cy + p.h + gap
    local fx, fy = p.w / p.info.w, p.h / p.info.h
    for _, key in ipairs(p.info.order) do
      local sp = p.info.spots[key]
      L.spots[key] = { x = p.x + round(sp.x * fx), y = p.y + round(sp.y * fy), part = p.name }
    end
  end
  self.last = L
  return L
end

local function spotFor(L, surface)
  if not surface then return nil end
  return L.spots[surface] or L.spots[ALIAS[surface] or ""]
end

---------------------------------------------------------------------------------------------------------------------
-- Fallback drawing with lcd primitives, placed on the same badge centres as the real bitmaps.

local function clampRect(p, x, y, w, h)
  local x0, y0 = math.max(p.x, math.floor(x)), math.max(p.y, math.floor(y))
  local x1, y1 = math.min(p.x + p.w, math.floor(x + w)), math.min(p.y + p.h, math.floor(y + h))
  if x1 > x0 and y1 > y0 then lcd.drawFilledRectangle(x0, y0, x1 - x0, y1 - y0) end
end

local function blockWidth(xs, x, limit)
  local best = limit
  for _, o in ipairs(xs) do
    if o ~= x then best = math.min(best, math.abs(o - x) * 0.8) end
  end
  return math.max(4, best)
end

local function drawWing(p, spots)
  local glider = p.name:sub(1, 6) == "glider"
  local top = p.y + math.floor(p.h * (glider and 0.25 or 0.3))
  local bottom = p.y + p.h - math.max(1, math.floor(p.h * 0.05))
  local left, right = p.x + math.floor(p.w * 0.03), p.x + p.w - math.floor(p.w * 0.03)
  lcd.color(rgb(C.wing))
  lcd.drawFilledRectangle(left, top, right - left, bottom - top)
  local mid = p.x + math.floor(p.w / 2)
  local peak = p.y + math.floor(p.h * 0.1)
  lcd.drawFilledTriangle(left, top, mid, peak, mid, top)
  lcd.drawFilledTriangle(mid, peak, right, top, mid, top)
  lcd.color(rgb(C.wingLine))
  lcd.drawRectangle(left, top, right - left, bottom - top)
  lcd.drawLine(left, top, mid, peak)
  lcd.drawLine(mid, peak, right - 1, top)
  local bh = math.max(4, math.floor((bottom - top) * 0.45))
  for _, s in ipairs(spots) do
    lcd.color(rgb(C[s.kind] or C.ail))
    clampRect(p, s.x - s.bw / 2, s.y - bh / 2, s.bw, bh)
  end
end

local function drawTail(p, spots)
  if p.name == "tail_v" then
    local cx, base = p.x + math.floor(p.w / 2), p.y + p.h - 2
    lcd.color(rgb(C.body))
    lcd.drawFilledTriangle(cx - math.floor(p.w * 0.08), base, cx + math.floor(p.w * 0.08), base, cx, p.y + 2)
    for _, s in ipairs(spots) do
      local bw, bh = math.floor(p.w * 0.34), math.max(4, math.floor(p.h * 0.22))
      lcd.color(rgb(C.v))
      clampRect(p, s.x - bw / 2, s.y - bh / 2, bw, bh)
    end
    return
  end
  local eles, ruds = {}, {}
  for _, s in ipairs(spots) do
    if s.kind == "ele" then eles[#eles + 1] = s else ruds[#ruds + 1] = s end
  end
  local finX = ruds[1] and ruds[1].x or (p.x + math.floor(p.w * 0.57))
  local finW = math.max(4, math.floor(p.w * 0.1))
  local finTop, finBottom = p.y + math.floor(p.h * 0.03), p.y + math.floor(p.h * 0.55)
  lcd.color(rgb(C.body))
  lcd.drawFilledTriangle(finX - finW, finBottom, finX + finW, finBottom, p.x + math.floor(p.w * 0.15), p.y + p.h - 2)
  if #eles >= 2 then
    local a, b = eles[1], eles[#eles]
    local t = math.max(3, math.floor(p.h * 0.07))
    lcd.drawFilledTriangle(a.x - 8, a.y - t, b.x + 8, b.y - t, b.x + 8, b.y + t)
    lcd.drawFilledTriangle(a.x - 8, a.y - t, b.x + 8, b.y + t, a.x - 8, a.y + t)
  end
  clampRect(p, finX - finW / 2, finTop, finW, finBottom - finTop)
  lcd.color(rgb(C.bodyLine))
  lcd.drawRectangle(finX - math.floor(finW / 2), finTop, finW, finBottom - finTop)
  local ew = math.floor(p.w * (#eles > 2 and 0.1 or 0.16))
  local eh = math.max(3, math.floor(p.h * 0.05))
  for _, s in ipairs(eles) do
    lcd.color(rgb(C.ele))
    clampRect(p, s.x - ew / 2, s.y - eh / 2, ew, eh)
  end
  local rh = math.floor(p.h * (#ruds > 1 and 0.2 or 0.42))
  local rw = math.max(3, math.floor(finW * 0.6))
  for _, s in ipairs(ruds) do
    lcd.color(rgb(C.rud))
    clampRect(p, s.x - rw / 2, s.y - rh / 2, rw, rh)
  end
end

-- Spots of a part without bitmap, with the wing's block widths: once per layout (kept with it, P:layoutFor).
local function fallbackSpots(p, L)
  local spots = p.fallback
  if spots then return spots end
  spots = {}
  for _, key in ipairs(p.info.order) do
    local sp = L.spots[key]
    spots[#spots + 1] = { x = sp.x, y = sp.y, kind = kindOf(key) }
  end
  if p.name:sub(1, 4) ~= "tail" then
    local xs = {}
    for _, s in ipairs(spots) do xs[#xs + 1] = s.x end
    for _, s in ipairs(spots) do s.bw = blockWidth(xs, s.x, p.w * 0.36) end
  end
  p.fallback = spots
  return spots
end

local function drawFallback(p, L)
  local spots = fallbackSpots(p, L)
  if p.name:sub(1, 4) == "tail" then drawTail(p, spots) else drawWing(p, spots) end
end

---------------------------------------------------------------------------------------------------------------------
-- Badges

local function drawBadge(self, x, y, b)
  local r = self.r
  local pal = self.prof.palette
  if b.selected then
    lcd.color(rgb(pal and pal.selected or 0xFFFFFF))
    lcd.drawFilledCircle(x, y, r + 2)
  end
  local st = b.status
  local ring = pal and (st == "stab" and pal.ringStab or st == "aux" and pal.ringAux or st == "warn" and pal.ringWarn)
    or nil
  lcd.color(rgb(ring or C[b.status] or C.aux))
  lcd.drawFilledCircle(x, y, r)
  lcd.color(rgb(C.fill))
  lcd.drawFilledCircle(x, y, r - 2)
  local font = self.prof.fonts and self.prof.fonts.badge
  if font then lcd.font(font) end
  local txt = tostring(b.ch or "")
  local _, th = lcd.getTextSize(txt)
  lcd.color(rgb(C.text))
  lcd.drawText(x, y - math.floor((th or 0) / 2), txt, CENTERED or 0)
  if b.status == "warn" then
    lcd.color(rgb(C.warn))
    lcd.drawFilledTriangle(x + r - 1, y - r - 4, x + r - 6, y - r + 4, x + r + 4, y - r + 4)
  end
  if b.reversed then
    lcd.color(rgb(C.text))
    lcd.drawFilledTriangle(x + r - 4, y + r + 1, x + r + 3, y + r - 3, x + r + 3, y + r + 4)
  end
end

-- The same picture in the same box keeps its layout: paint ran it every frame (user rule 30.11.2026: every call under
-- 10000 instructions).
function P:layoutFor(image, x, y, w, h)
  local k = self.lastLay
  if k and k.image == image and k.x == x and k.y == y and k.w == w and k.h == h then return k.L end
  local L = self:layout(image, x, y, w, h)
  self.lastLay = { image = image, x = x, y = y, w = w, h = h, L = L }
  return L
end

-- Everything a draw computes the first time (layout, bitmaps, drawn parts), done ahead in a wakeup.
function P:prepare(image, x, y, w, h)
  local L = self:layoutFor(image, x, y, w, h)
  if not L then return end
  for _, p in ipairs(L.parts) do
    if not self:bitmap(p.name) then fallbackSpots(p, L) end
  end
end

-- Also accepts the contract order (x, y, image, badges); unplaced badges are returned so pages can show them as chips.
function P:draw(image, x, y, badges, w, h)
  if type(image) == "number" then
    local cx, cy, cimg, cbadges = image, x, y, badges
    image, x, y, badges, w, h = cimg, cx, cy, cbadges, nil, nil
  end
  local L = self:layoutFor(image, x, y, w, h)
  self._hits = {}
  if not L then return nil, badges or {} end
  for _, p in ipairs(L.parts) do
    local c = self:bitmap(p.name)
    if c then
      if L.scale < 1 then
        lcd.drawBitmap(p.x, p.y, c.bmp, p.w, p.h)
      else
        lcd.drawBitmap(p.x, p.y, c.bmp)
      end
    else
      drawFallback(p, L)
    end
  end
  local missing = {}
  for _, b in ipairs(badges or {}) do
    local sp = spotFor(L, b.surface)
    if sp then
      drawBadge(self, sp.x, sp.y, b)
      self._hits[#self._hits + 1] = { x = sp.x, y = sp.y, ch = b.ch, badge = b }
    else
      missing[#missing + 1] = b
    end
  end
  return L, missing
end

-- Badges placed by the last draw as {x, y, ch, badge}, appended to out; pages drawing wing and tail in two calls
-- collect both parts this way, because each draw replaces the list.
function P:hits(out)
  out = out or {}
  local n = #out
  for i, h in ipairs(self._hits) do out[n + i] = h end
  return out
end

-- Nearest badge of the last draw within touch reach.
function P:hit(x, y)
  local reach = math.max(self.r + 6, math.floor((self.prof.touch or 0) / 2))
  local best, bestD = nil, reach * reach + 1
  for _, h in ipairs(self._hits) do
    local d = (h.x - x) ^ 2 + (h.y - y) ^ 2
    if d < bestD then best, bestD = h, d end
  end
  if best then return best.ch, best.badge end
  return nil
end

M.ALIAS = ALIAS
return M
