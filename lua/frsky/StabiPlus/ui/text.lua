-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- UTF-8 text helpers without the utf8 library (Ethos has none) and a cleaner for glyphs the Ethos fonts lack.
local M = {}

local C = string.char
local CONT = "[" .. C(0x80) .. "-" .. C(0xBF) .. "]"
local LEAD = "[^" .. C(0x80) .. "-" .. C(0xBF) .. "]"

M.DOT = C(0xC2, 0xB7)
M.MINUS = C(0xE2, 0x88, 0x92)
M.ELLIPSIS = C(0xE2, 0x80, 0xA6)
M.CHECK = C(0xE2, 0x9C, 0x93)
M.MISSING = { M.DOT, M.MINUS, M.ELLIPSIS, M.CHECK }
M.SEP = " | "

-- Counts characters as bytes that are not continuation bytes, so invalid input never raises.
function M.len(s)
  s = tostring(s or "")
  local _, conts = s:gsub(CONT, "")
  return #s - conts
end

-- Byte index where character k starts; #s + 1 past the end.
local function charStart(s, k)
  local pos = 0
  for _ = 1, k do
    pos = s:find(LEAD, pos + 1)
    if not pos then return #s + 1 end
  end
  return pos
end

-- string.sub on characters, including negative indices.
function M.sub(s, i, j)
  s = tostring(s or "")
  local n = M.len(s)
  i = math.floor(tonumber(i) or 1)
  j = math.floor(tonumber(j) or -1)
  if i < 0 then i = math.max(n + i + 1, 1) elseif i == 0 then i = 1 end
  if j < 0 then j = n + j + 1 elseif j > n then j = n end
  if i > j then return "" end
  return s:sub(charStart(s, i), charStart(s, j + 1) - 1)
end

local function width(measure, s)
  local w = measure(s)
  return tonumber(w) or 0
end

local LEAD_POS = "()" .. LEAD
M.FIT_CACHE_MAX = 200
-- Weak keys: a measure closure of one tool session must not keep that session alive after close.
local WEAK_KEYS = { __mode = "k" }
local fitCache, fitCount = setmetatable({}, WEAK_KEYS), 0

local function cut(s, maxWidth, measure, suffix)
  if width(measure, s) <= maxWidth then return s, false end
  if width(measure, suffix) > maxWidth then return "", true end
  -- Character starts are collected once, so each probe of the binary search is a single string.sub.
  local starts, n = {}, 0
  for pos in s:gmatch(LEAD_POS) do
    n = n + 1
    starts[n] = pos
  end
  starts[n + 1] = #s + 1
  local first = starts[1]
  local lo, hi = 0, n - 1
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    if width(measure, s:sub(first, starts[mid + 1] - 1) .. suffix) <= maxWidth then lo = mid else hi = mid - 1 end
  end
  return (s:sub(first, starts[lo + 1] - 1):gsub(" +$", "")) .. suffix, true
end

-- Longest prefix plus suffix (default "..") within maxWidth, found by binary search.
-- key (e.g. the font) turns on a cache: paint repeats the same cuts on every refresh (instruction limit);
-- it must name everything measure depends on besides the text.
function M.fit(s, maxWidth, measure, suffix, key)
  s = tostring(s or "")
  suffix = suffix or ".."
  if key == nil then return cut(s, maxWidth, measure, suffix) end
  local byMeasure = fitCache[measure]
  if not byMeasure then
    byMeasure = {}
    fitCache[measure] = byMeasure
  end
  local ck = tostring(key) .. "|" .. maxWidth .. "|" .. suffix .. "|" .. s
  local hit = byMeasure[ck]
  if hit then return hit[1], hit[2] end
  if fitCount >= M.FIT_CACHE_MAX then
    byMeasure = {}
    fitCache, fitCount = setmetatable({ [measure] = byMeasure }, WEAK_KEYS), 0
  end
  local out, wasCut = cut(s, maxWidth, measure, suffix)
  byMeasure[ck] = { out, wasCut }
  fitCount = fitCount + 1
  return out, wasCut
end

-- Units that stay on the line of the number before them; "%" and the degree sign are matched by their first bytes.
local UNITS = { s = true, ms = true, mm = true, cm = true, V = true, Hz = true, us = true, px = true, KB = true, kB = true }
local DEG = C(0xC2, 0xB0)

local function isUnit(w)
  local c = w:sub(1, 1)
  if c == "%" or w:sub(1, 2) == DEG then return true end
  return UNITS[w:match("^(%a+)[%.,;:!%)]*$") or ""] == true
end

-- Words of s for wrapping; a unit is joined to the number before it ("0 | % Empfindlichkeit", sim pass 7).
function M.words(s)
  local list, n = {}, 0
  for w in tostring(s or ""):gmatch("%S+") do
    if n > 0 and isUnit(w) and list[n]:find("%d$") then
      list[n] = list[n] .. " " .. w
    else
      n = n + 1
      list[n] = w
    end
  end
  return list
end

-- Greedy word wrap into lines of at most maxWidth (Ethos static text never wraps); a longer single word is cut.
-- Line widths are summed from word widths, one measure per word, because build runs under the instruction limit.
function M.wrap(s, maxWidth, measure)
  s = tostring(s or "")
  if width(measure, s) <= maxWidth then return { s } end
  local lines, cur, curW = {}, nil, 0
  local spaceW = width(measure, " ")
  for _, word in ipairs(M.words(s)) do
    local ww = width(measure, word)
    if cur and curW + spaceW + ww <= maxWidth then
      cur, curW = cur .. " " .. word, curW + spaceW + ww
    else
      if cur then lines[#lines + 1] = cur end
      cur, curW = word, ww
      if ww > maxWidth then
        lines[#lines + 1] = (cut(word, maxWidth, measure, ".."))
        cur, curW = nil, 0
      end
    end
  end
  if cur then lines[#lines + 1] = cur end
  if #lines == 0 then lines[1] = "" end
  return lines
end

-- Replaces the glyphs Ethos 26.1 fonts cannot draw with ASCII.
function M.clean(s)
  s = tostring(s or "")
  if not s:find(C(0xC2), 1, true) and not s:find(C(0xE2), 1, true) then return s end
  -- gsub(" *" .. DOT .. " *") retried from every blank of a run without a dot: quadratic in one C call that no
  -- instruction hook cuts off (a backup header with 40 000 blanks: 4.5 s). Cut at each dot, trim the pieces anchored.
  if s:find(M.DOT, 1, true) then
    local parts, pos = {}, 1
    while true do
      local a, b = s:find(M.DOT, pos, true)
      if not a then
        parts[#parts + 1] = s:sub(pos)
        break
      end
      parts[#parts + 1] = s:sub(pos, a - 1)
      pos = b + 1
    end
    for i = 1, #parts do
      local p = parts[i]
      if i > 1 then p = p:match("^ *(.*)") end
      if i < #parts then p = p:match("^(.*[^ ])") or "" end
      parts[i] = p
    end
    s = table.concat(parts, M.SEP)
  end
  s = s:gsub(M.MINUS, "-")
  s = s:gsub(M.ELLIPSIS, "...")
  s = s:gsub(M.CHECK, "OK")
  return s
end

-- First missing glyph in s, or nil.
function M.missing(s)
  s = tostring(s or "")
  for _, g in ipairs(M.MISSING) do
    if s:find(g, 1, true) then return g end
  end
  return nil
end

return M
