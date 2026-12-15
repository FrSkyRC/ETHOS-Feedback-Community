-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Backup files v2: header line plus "address,word[,hint]" lines; also reads FrSky 3.0.x files without header.
local M = {}

local NL = string.char(10)
local BOM = string.char(0xEF, 0xBB, 0xBF)
M.VERSION = 2
M.HEADER_TAG = "#StabiPlus"
M.HEADER_VALUE_MAX = 64
local HEADER_KEYS = { "script", "family", "product", "name", "fw", "scope", "model" }
-- Entry count and checksum at the end of the header: a file cut off while writing is refused instead of half loaded.
local SUM_MOD = 0x1000000

local function addSum(sum, addr, word)
  return (sum + addr * 0x10000 + word) % SUM_MOD
end

-- gsub("%s+$") retried from every blank of a run: quadratic, and one C call no instruction hook cuts off. Instead the
-- first non-blank by a single class scan, then one greedy run back from the end: linear in the length.
local NONBLANK = "[^" .. string.char(32, 9, 13, 11, 12) .. "]"
local TO_LAST = "^.*" .. NONBLANK

local function trim(s)
  local first = string.find(s, NONBLANK)
  if not first then return "" end
  return string.match(s, TO_LAST, first)
end
M.trim = trim

-- Header values must not contain separators, otherwise the header cannot be split again.
local function clean(v)
  return (tostring(v == nil and "" or v):gsub("[%c,;=]", "_"))
end

local function hintFor(layout, addr)
  local keys = {}
  for _, def in ipairs(layout.byAddr[addr] or {}) do
    if def.kind ~= "cmd" then keys[#keys + 1] = def.key end
  end
  return table.concat(keys, " ")
end

function M.header(meta, scope)
  meta = meta or {}
  local parts = { M.HEADER_TAG, "v=" .. M.VERSION }
  for _, k in ipairs(HEADER_KEYS) do
    local v = k == "scope" and scope or meta[k]
    if type(v) == "table" then v = table.concat(v, ".") end
    parts[#parts + 1] = k .. "=" .. clean(v)
  end
  return table.concat(parts, ",")
end

-- Writes all readable whitelisted registers; command bytes are masked so a restore never triggers a command.
function M.serialize(layout, regs, scope, meta)
  scope = scope or layout.scope()
  local list = layout.whitelist(scope)
  local lines = { "" }
  local missing = {}
  local sum = 0
  for _, addr in ipairs(list) do
    local w = regs:word(addr)
    if w == nil then
      missing[#missing + 1] = addr
    else
      local word = w & layout.keepMask(addr)
      sum = addSum(sum, addr, word)
      lines[#lines + 1] = addr .. "," .. word .. "," .. hintFor(layout, addr)
    end
  end
  lines[1] = M.header(meta, scope) .. ",n=" .. (#lines - 1) .. ",sum=" .. sum
  return table.concat(lines, NL) .. NL, { count = #lines - 1, missing = missing }
end

local function parseHeader(line)
  local h = {}
  local first = true
  for field in (line .. ","):gmatch("([^,]*),") do
    if first then
      first = false
    else
      local k, v = field:match("^%s*([%w_]+)%s*=(.*)$")
      -- Values only name things (receiver, model, firmware); a damaged file must not hand screen code 256 KB
      if k then h[k] = trim(v):sub(1, M.HEADER_VALUE_MAX) end
    end
  end
  h.v = tonumber(h.v)
  return h
end

-- Line content without surrounding blanks (CR included); NL is excluded so empty lines still count.
-- Lines are cut first and trimmed apart: a lazy capture between two blank runs is quadratic in the blanks, and so is
-- a blank run before a greedy one on an all-blank line. These run as one C call that no instruction hook cuts off.
local RAW_LINE = "([^" .. NL .. "]*)" .. NL
-- Applied to line .. ",": every field then ends in a separator, as in "address,word[,hint][,...]".
local DATA_HINT = "^([^,;]*)[,;]([^,;]*)[,;]([^,;]*)[,;]"
local DATA = "^([^,;]*)[,;]([^,;]*)[,;]$"
local HASH = string.byte("#")

-- One pattern match per line: parse runs in a single callback and a backup has about 40 lines.
-- headerOnly: text is just the first line (file list), the count and checksum are not checked then.
function M.parse(text, headerOnly)
  local entries, ignored = {}, {}
  local res = { entries = entries, ignored = ignored, warnings = {}, stats = { lines = 0, blank = 0, comments = 0 } }
  text = text or ""
  if text:sub(1, 3) == BOM then text = text:sub(4) end
  if text:sub(-1) ~= NL then text = text .. NL end
  local match, find, byte, tonum, mtype = string.match, string.find, string.byte, tonumber, math.type
  local seen = {}
  local n, blank, comments, ne, ni = 0, 0, 0, 0, 0
  for raw in text:gmatch(RAW_LINE) do
    -- trim() written out: a call per line cost about 10 % of parse's instruction budget
    local first = find(raw, NONBLANK)
    local line = first and match(raw, TO_LAST, first) or ""
    n = n + 1
    local reason
    if line == "" then
      blank = blank + 1
    elseif byte(line) == HASH then
      if line:find(M.HEADER_TAG, 1, true) ~= 1 then
        comments = comments + 1
      elseif res.header then
        reason = "duplicateHeader"
      else
        res.header = parseHeader(line)
      end
    else
      local s = line .. ","
      local a, w, hint = match(s, DATA_HINT)
      if a then
        local h = find(hint, NONBLANK)
        hint = h and match(hint, TO_LAST, h) or ""
      else
        a, w = match(s, DATA)
      end
      local addr, word
      if a then addr, word = tonum(a), tonum(w) end
      if mtype(addr) ~= "integer" or mtype(word) ~= "integer" then
        reason = "syntax"
      elseif addr < 0 or addr > 0xFF then
        reason = "address"
      elseif word < 0 or word > 0xFFFFFF then
        reason = "range"
      elseif seen[addr] then
        reason = "duplicate"
      else
        seen[addr] = true
        ne = ne + 1
        entries[ne] = { addr = addr, word = word, hint = hint, line = n }
      end
    end
    if reason then
      ni = ni + 1
      ignored[ni] = { line = n, reason = reason, text = line }
    end
  end
  res.stats.lines, res.stats.blank, res.stats.comments = n, blank, comments
  local h = res.header
  if h and (h.n or h.sum) and not headerOnly then
    local sum = 0
    for i = 1, ne do sum = addSum(sum, entries[i].addr, entries[i].word) end
    -- Values only taken when present: hand-made files without the keys still load
    if tonumber(h.n) ~= ne or tonumber(h.sum) ~= sum then
      res.damaged = true
      res.warnings[#res.warnings + 1] = { code = "damaged" }
    end
  end
  if res.header then
    res.version = res.header.v or 0
    if res.version > M.VERSION then res.warnings[#res.warnings + 1] = { code = "newerVersion" } end
  else
    res.version = 1
    res.warnings[#res.warnings + 1] = { code = "noHeader" }
  end
  return res
end

-- Accepts a parse result or a bare entry list; returns only entries safe to write to this receiver.
function M.validate(layout, entries, caps)
  local parsed = entries.entries and entries or nil
  local list = parsed and parsed.entries or entries
  local header = parsed and parsed.header
  caps = caps or {}
  local res = { entries = {}, rejected = {}, warnings = {} }
  local _, allowed = layout.whitelist(layout.scope())
  local inScope
  if header and header.scope and header.scope ~= "" then
    local _, s = layout.whitelist(header.scope)
    inScope = s
  end
  if header and caps.family and tonumber(header.family) and tonumber(header.family) ~= caps.family then
    res.warnings[#res.warnings + 1] = { code = "otherFamily" }
  end
  if header and caps.id and tonumber(header.product) and tonumber(header.product) ~= caps.id then
    res.warnings[#res.warnings + 1] = { code = "otherProduct" }
  end
  -- A header without family or product cannot vouch for the type: asked like a file without header
  if header and (caps.family or caps.id) and not (tonumber(header.family) and tonumber(header.product)) then
    res.warnings[#res.warnings + 1] = { code = "typeMissing" }
  end
  -- Another firmware major version may give the same address another meaning: shown, the type check stays
  local fileMajor = header and tonumber((header.fw or ""):match("^(%d+)"))
  if fileMajor and type(caps.fw) == "table" and caps.fw[1] and fileMajor ~= caps.fw[1] then
    res.warnings[#res.warnings + 1] = { code = "otherFw", fw = header.fw }
  end
  -- Same receiver type is not enough: gains, directions and channel modes of another model do not fit this one.
  local fileModel = header and header.model or ""
  -- Cut like parseHeader cuts the file's value, else a long model name never matches itself
  if fileModel ~= "" and caps.model ~= nil and fileModel ~= trim(clean(caps.model)):sub(1, M.HEADER_VALUE_MAX) then
    res.warnings[#res.warnings + 1] = { code = "otherModel", model = fileModel }
  end
  local function reject(e, reason, params)
    res.rejected[#res.rejected + 1] = { addr = e.addr, word = e.word, line = e.line, reason = reason, params = params }
  end
  for _, e in ipairs(list) do
    if not allowed[e.addr] then
      reject(e, (layout.isKnown and layout.isKnown(e.addr)) and "notSupported" or "notAllowed")
    elseif inScope and not inScope[e.addr] then
      reject(e, "outOfScope")
    else
      local mask = layout.keepMask(e.addr)
      local word = e.word & mask
      local bad
      for _, def in ipairs(layout.byAddr[e.addr] or {}) do
        if def.kind ~= "cmd" and not bad then
          local v = layout.decode(def, word)
          if not layout.valid(def, v) then bad = { key = def.key, value = v } end
        end
      end
      if bad then
        reject(e, "range", bad)
      else
        if word ~= e.word then
          res.warnings[#res.warnings + 1] = { code = "cmdMasked", addr = e.addr, line = e.line }
        end
        res.entries[#res.entries + 1] = { addr = e.addr, word = word, line = e.line }
      end
    end
  end
  res.ignoredCount = #res.rejected + (parsed and #parsed.ignored or 0)
  res.ok = #res.rejected == 0
  return res
end

-- By addr, then byte: a Lua comparator would run inside table.sort, which the radio counts even in wakeup.
local function sortChanges(changes)
  local n = #changes + 1
  local keys, byKey = {}, {}
  for i, c in ipairs(changes) do
    local k = (c.addr * 256 + c.byte) * n + i
    keys[i], byKey[k] = k, c
  end
  table.sort(keys)
  for i, k in ipairs(keys) do changes[i] = byKey[k] end
end

local NONE = {}

-- One register of a diff: appends its changed parameters, returns how many stayed the same. The same word means the
-- same values, so most registers after a setup need no decoding (the setup summary ran over 15000 instructions).
local function diffWord(layout, regs, changes, addr, word)
  local cur = regs:word(addr)
  local defs = layout.byAddr[addr] or NONE
  local same = 0
  if cur == word then
    for _, def in ipairs(defs) do
      if def.kind ~= "cmd" then same = same + 1 end
    end
    return same
  end
  local decode = layout.decode
  for _, def in ipairs(defs) do
    if def.kind ~= "cmd" then
      local new = decode(def, word)
      local old = cur and decode(def, cur) or nil
      if old ~= new then
        changes[#changes + 1] = { key = def.key, addr = addr, byte = def.byte, def = def, old = old, new = new }
      else
        same = same + 1
      end
    end
  end
  return same
end

-- Per-parameter differences between the receiver cache and backup entries (old = nil when not read yet).
function M.diff(layout, regs, entries)
  local list = entries.entries or entries
  local changes, same = {}, 0
  for _, e in ipairs(list) do same = same + diffWord(layout, regs, changes, e.addr, e.word) end
  sortChanges(changes)
  return changes, same
end

-- The same from a map addr -> word (the setup's snapshot): no sorted entry list needed, the changes get sorted anyway.
function M.diffMap(layout, regs, map)
  local changes, same = {}, 0
  for addr, word in pairs(map) do
    if type(addr) == "number" and type(word) == "number" then
      same = same + diffWord(layout, regs, changes, addr, word)
    end
  end
  sortChanges(changes)
  return changes, same
end

-- Automatic backups (before loading, before the wizard) are named <base>_<date>.csv and only the newest KEEP_AUTO
-- of one base stay: a date sorts by time, so the oldest go first and the folder does not fill up over a season.
M.KEEP_AUTO = 5
M.MAX_SUFFIX = 99

-- First free name of base .. ".csv", base .. "_02.csv" ...; nil when all MAX_SUFFIX are taken.
function M.freePath(fs, base)
  local path = base .. ".csv"
  local i = 1
  while fs.exists(path) do
    if i >= M.MAX_SUFFIX then return nil end
    i = i + 1
    path = string.format("%s_%02d.csv", base, i)
  end
  return path
end

-- Removes the oldest automatic files of prefix (dir .. name prefix) beyond keep; returns the removed names.
-- ext: file ending, ".csv" when not given (the diagnosis passes ".txt").
function M.prune(fs, dir, prefix, keep, ext)
  ext = ext or ".csv"
  local list = {}
  for _, e in ipairs(fs.list(dir) or {}) do
    local name = type(e) == "table" and e.name or e
    -- Only dated names (<prefix><yyyy-mm-dd>...): a model named "Extra 330 1" is not one of "Extra 330"
    if type(name) == "string" and name:sub(1, #prefix) == prefix and name:sub(-#ext):lower() == ext
      and name:find("^%d%d%d%d%-%d%d%-%d%d", #prefix + 1) then
      list[#list + 1] = name
    end
  end
  table.sort(list)
  local removed = {}
  for i = 1, #list - keep do
    if fs.remove(dir .. list[i]) then removed[#removed + 1] = list[i] end
  end
  return removed
end

return M
