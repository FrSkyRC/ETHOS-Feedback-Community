-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Per-model plan storage as plain Lua data files under data/models/.
local M = {}

-- Ethos models have at most 64 channels
M.MAX_CHANNELS = 64

M.DIR = "data/models/"
M.MAX_SIZE = 65536
M.COMPARE_FIELDS = { "name", "direction", "min", "max" }

local KEYWORDS = {}
for w in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while")
  :gmatch("%a+") do
  KEYWORDS[w] = true
end

-- File name part from a model name for every file the tool writes (backups, diagnosis): umlauts spelled out, dots
-- kept as "_" (a name like "F3A 2.5" is no path, nothing is cut off as an extension), at most 40 characters.
M.NAME_MAX = 40
local UMLAUT = { ["\195\164"] = "ae", ["\195\182"] = "oe", ["\195\188"] = "ue", ["\195\132"] = "Ae",
  ["\195\150"] = "Oe", ["\195\156"] = "Ue", ["\195\159"] = "ss" }

function M.fileName(name)
  local s = tostring(name or ""):gsub("\195[\132\150\156\159\164\182\188]", UMLAUT)
  s = s:gsub("[^%w_%-]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if s == "" then s = "Modell" end
  return s:sub(1, M.NAME_MAX)
end

-- Plan files keep this older rule (their names already exist on radios); new names come from fileName.
-- Model paths contain drive prefixes, folders and spaces; only a flat, portable file name is safe on the radio.
function M.sanitize(modelPath)
  local s = tostring(modelPath or "")
  s = s:gsub("^%a+:/*", ""):gsub("%.%w+$", "")
  s = s:gsub("[^%w_%-]+", "_"):gsub("^_+", ""):gsub("_+$", "")
  if s == "" then s = "default" end
  return s:sub(1, 60)
end

function M.path(modelPath)
  return M.DIR .. M.sanitize(modelPath) .. ".lua"
end

local NL = string.char(10)
local COMMA_NL = "," .. NL
local fmt, find, mtype, sort, concat = string.format, string.find, math.type, table.sort, table.concat
local HUGE = math.huge

local function scalar(v, t)
  if t == "string" then return fmt("%q", v) end
  if t == "number" then
    if mtype(v) == "integer" then return fmt("%d", v) end
    if v ~= v or v == HUGE or v == -HUGE then error("number not storable") end
    return fmt("%.17g", v)
  end
  if t == "boolean" then return v and "true" or "false" end
  error("value type " .. t)
end

-- Record field names repeat in every channel entry, so their "name = " text is built once.
local KEY_TEXT, keyCount = {}, 0
local function keyText(k)
  if keyCount >= 256 then KEY_TEXT, keyCount = {}, 0 end
  local s
  if not KEYWORDS[k] and find(k, "^[%a_][%w_]*$") then s = k .. " = " else s = "[" .. fmt("%q", k) .. "] = " end
  KEY_TEXT[k] = s
  keyCount = keyCount + 1
  return s
end

-- Resumable writer: the record of a 64-channel model took about 22000 instructions in one go, more than one
-- callback may use (user rule 30.11.2026: every call under 10000). saveJob writes M.STEP_FIELDS fields per call.
-- The sequence part is written without keys and the other keys are sorted natively (no Lua comparator).
M.STEP_FIELDS = 40

-- One table being written: its keys in output order (sequence, sorted numbers, sorted names) and the next index.
local function openFrame(tbl, indent, seen)
  if seen[tbl] then error("cycle") end
  seen[tbl] = true
  local seq = 0
  while tbl[seq + 1] ~= nil do seq = seq + 1 end
  local nums, strs, nn, ns = {}, {}, 0, 0
  for k in pairs(tbl) do
    local kt = type(k)
    if kt == "string" then
      ns = ns + 1
      strs[ns] = k
    elseif kt == "number" then
      if k < 1 or k > seq or mtype(k) ~= "integer" then
        nn = nn + 1
        nums[nn] = k
      end
    else
      error("key type " .. kt)
    end
  end
  if nn > 1 then sort(nums) end
  if ns > 1 then sort(strs) end
  return { tbl = tbl, indent = indent, pad = indent .. "  ", seq = seq, nums = nums, strs = strs, numEnd = seq + nn,
    total = seq + nn + ns, i = 0 }
end

-- Starts a table at out[n + 1]: "{}" when empty, else "{" and its frame goes on the stack. Returns the new n.
local function startTable(w, tbl, indent, n)
  local f = openFrame(tbl, indent, w.seen)
  n = n + 1
  if f.total == 0 then
    w.out[n] = "{}"
    w.seen[tbl] = nil
    return n, false
  end
  w.out[n] = "{" .. NL
  w.stack[#w.stack + 1] = f
  return n, true
end

local function newWriter(tbl)
  local w = { out = { "return " }, n = 1, seen = {}, stack = {} }
  w.n = startTable(w, tbl, "", 1)
  return w
end

-- Writes up to budget fields; true when the text is complete. The fields of one table run in an inner loop on
-- locals: the frame is read once per table, not once per field.
local function writeSome(w, budget)
  local out, stack, n = w.out, w.stack, w.n
  while budget > 0 do
    local f = stack[#stack]
    if not f then break end
    local tbl, seq, numEnd, total, pad = f.tbl, f.seq, f.numEnd, f.total, f.pad
    local i, nested = f.i, false
    while i < total and budget > 0 do
      i = i + 1
      budget = budget - 1
      local k, key
      if i <= seq then
        k, key = i, pad
      elseif i <= numEnd then
        k = f.nums[i - seq]
        key = pad .. "[" .. scalar(k, "number") .. "] = "
      else
        k = f.strs[i - numEnd]
        key = pad .. (KEY_TEXT[k] or keyText(k))
      end
      local v = tbl[k]
      local t = type(v)
      n = n + 1
      if t == "string" then
        out[n] = key .. fmt("%q", v) .. COMMA_NL
      elseif t == "number" and mtype(v) == "integer" then
        out[n] = key .. fmt("%d", v) .. COMMA_NL
      elseif t == "table" then
        out[n] = key
        f.i = i
        n, nested = startTable(w, v, pad, n)
        if nested then break end
        n = n + 1
        out[n] = COMMA_NL
      else
        out[n] = key .. scalar(v, t) .. COMMA_NL
      end
    end
    if not nested then
      f.i = i
      if i >= total then
        n = n + 1
        out[n] = f.indent .. "}"
        w.seen[tbl] = nil
        stack[#stack] = nil
        -- A nested table ends its parent's line
        if stack[1] then
          n = n + 1
          out[n] = COMMA_NL
        end
      end
    end
  end
  w.n = n
  return stack[1] == nil
end

local function finish(w)
  w.out[w.n + 1] = NL
  return concat(w.out)
end

local function serializeAll(tbl)
  local w = newWriter(tbl)
  writeSome(w, HUGE)
  return finish(w)
end

function M.serialize(tbl)
  if type(tbl) ~= "table" then return nil, "not a table" end
  local ok, res = pcall(serializeAll, tbl)
  if not ok then return nil, tostring(res) end
  return res
end

-- Loads data only: empty environment and text mode, so a stored file cannot call anything.
-- Review B11: load() with an empty environment still runs loops; a "while true do end" in a damaged or foreign file
-- would hang the tool until Ethos kills it. Without its strings a data file has no loop or function keyword.
-- Single C calls (gsub, find) only: no per-character Lua loop over up to 64 KB.
local CODE_WORDS = { "function", "while", "repeat", "until", "goto", "for", "do" }

function M.isData(text)
  local bare = text:gsub("\\.", ""):gsub('%b""', "")
  -- long strings and comments are never written by this module
  if bare:find("[[", 1, true) or bare:find("--", 1, true) then return false end
  for _, w in ipairs(CODE_WORDS) do
    if bare:find("%f[%w_]" .. w .. "%f[^%w_]") then return false end
  end
  return true
end

function M.deserialize(text, name)
  if type(text) ~= "string" then return nil, "no text" end
  if #text > M.MAX_SIZE then return nil, "too large" end
  if not M.isData(text) then return nil, "not data" end
  local chunk, err = load(text, "=" .. (name or "store"), "t", {})
  if not chunk then return nil, err end
  local ok, res = pcall(chunk)
  if not ok then return nil, tostring(res) end
  if type(res) ~= "table" then return nil, "not a table" end
  return res
end

function M.load(fs, modelPath)
  local path = M.path(modelPath)
  local text = fs.read(path)
  if text == nil then return nil, "missing" end
  return M.deserialize(text, path)
end

local function dateOf(opts)
  local d = opts and opts.date
  if type(d) == "function" then
    local ok, s = pcall(d)
    d = ok and s or nil
  end
  if type(d) == "string" and d ~= "" then return d end
  return nil
end

-- Merges over the stored record so fields other pages own (g2Sync, g2Links, ...) survive a plan save.
-- opts.date (text or function returning text, e.g. ctx.dateText) stamps savedAt.
-- saveJob does it over several calls: job.step() returns nil while busy, then true or false, err (and again after).
-- The first step reads and merges, the next ones write M.STEP_FIELDS fields each, the last one writes the file.
function M.saveJob(fs, modelPath, planTable, opts)
  local job = {}
  local stage, w, path = "read", nil, nil
  local function run(budget)
    if stage == "read" then
      if type(planTable) ~= "table" then return false, "not a table" end
      path = M.path(modelPath)
      local merged = {}
      local old = fs.read and fs.read(path)
      if old ~= nil then
        local rec = M.deserialize(old, path)
        if type(rec) == "table" then
          for k, v in pairs(rec) do merged[k] = v end
        elseif fs.write then
          -- Review B12: an unreadable record was overwritten without a trace; it stays beside as <name>.bad
          fs.write(path .. ".bad", old)
          job.keptBad = path .. ".bad"
        end
      end
      for k, v in pairs(planTable) do merged[k] = v end
      merged.savedAt = dateOf(opts) or planTable.savedAt
      w = newWriter(merged)
      stage = "encode"
      if budget ~= HUGE then return nil end
    end
    if stage == "encode" then
      if not writeSome(w, budget) then return nil end
      stage = "write"
      if budget ~= HUGE then return nil end
    end
    local text = finish(w)
    w = nil
    local ok, werr = fs.write(path, text)
    if ok == false then return false, werr end
    return true
  end
  -- budget: fields per call (default M.STEP_FIELDS); math.huge does everything in one call.
  function job.step(budget)
    if job.done ~= nil then return job.done, job.err end
    local ok, done, err = pcall(run, budget or M.STEP_FIELDS)
    if not ok then done, err = false, tostring(done) end
    if done == nil then return nil end
    job.done, job.err = done, err
    return done, err
  end
  return job
end

-- All in one call: for small records and tests; pages use saveJob (ctx.saveLater) to stay within the budget.
function M.save(fs, modelPath, planTable, opts)
  return M.saveJob(fs, modelPath, planTable, opts).step(HUGE)
end

-- Stored record: plan input, the sender channels it was made for and dirTested (a new plan starts untested).
function M.record(planInput, channels, dirTested)
  local list = {}
  for _, c in ipairs(channels or {}) do
    list[#list + 1] = { index = c.index, name = c.name, direction = c.direction, min = c.min, max = c.max,
      center = c.center }
  end
  return { version = 1, plan = planInput, channels = list, dirTested = dirTested == true }
end

-- Differences between stored and current sender channels; any entry means "Belegung geaendert".
function M.channelChanges(stored, current, fields)
  fields = fields or M.COMPARE_FIELDS
  local old, new = {}, {}
  -- A damaged record with index 1e300 made the loop below run for good (start page, every 3 s)
  for _, c in ipairs(stored or {}) do
    if math.type(c.index) == "integer" and c.index >= 1 and c.index <= M.MAX_CHANNELS then old[c.index] = c end
  end
  for _, c in ipairs(current or {}) do
    if math.type(c.index) == "integer" and c.index >= 1 and c.index <= M.MAX_CHANNELS then new[c.index] = c end
  end
  local changes = {}
  local maxIndex = 0
  for i in pairs(old) do if i > maxIndex then maxIndex = i end end
  for i in pairs(new) do if i > maxIndex then maxIndex = i end end
  for i = 1, maxIndex do
    local o, n = old[i], new[i]
    if o and not n then
      changes[#changes + 1] = { index = i, field = "removed" }
    elseif n and not o then
      changes[#changes + 1] = { index = i, field = "added" }
    elseif o and n then
      for _, f in ipairs(fields) do
        if o[f] ~= nil and o[f] ~= n[f] then
          changes[#changes + 1] = { index = i, field = f, old = o[f], new = n[f] }
        end
      end
    end
  end
  return changes
end

return M
