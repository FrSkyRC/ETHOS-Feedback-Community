-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Channel checks shared by the start page and the model check; small so the start page need not load the whole check.
local M = {}

local radioLib = use("core/radio.lua")

M.STAB_CH = { 1, 2, 4, 5, 6, 7, 8, 9, 10, 11 }
-- Word starts of sender functions the gyro must never move; flaps are recognised by core/radio.
local EXTRA_WORDS = { "rauch", "smoke", "licht", "fahrwerk", "schlepp", "bremse", "brake", "spoiler", "butterfly",
  "haube", "canopy", "abwurf", "motor", "winde", "winch", "throttle" }
-- Short words only as whole words: as prefixes they hit "Three", "Thrust vector", "Tower", "Lightning", "Gasparini".
local EXTRA_WHOLE = { gas = true, thr = true, tow = true, light = true, lights = true, gear = true, drop = true,
  bomb = true, bombs = true }
local EXTRA_SET, EXTRA_LENS = {}, {}
for _, w in ipairs(EXTRA_WORDS) do
  EXTRA_SET[w] = true
  EXTRA_LENS[#w] = true
end

function M.named(name)
  local n = (name or ""):lower()
  return n ~= "" and not n:match("^ch%s*%d+$")
end

-- The word scan runs for every channel on every refresh, so results are kept per name.
local nameCache, nameCount = {}, 0

function M.nonStabName(name)
  name = name or ""
  local hit = nameCache[name]
  if hit ~= nil then return hit end
  local res = radioLib.looksLikeFlap(name) and true or false
  if not res then
    -- A listed word must start a word of the name, so only word prefixes of the listed lengths are looked up
    for word in name:lower():gmatch("%w+") do
      -- "Gas1", "THR2": a trailing number still counts as the whole word
      if EXTRA_WHOLE[word] or EXTRA_WHOLE[word:gsub("%d+$", "")] then res = true end
      for n in pairs(EXTRA_LENS) do
        if #word >= n and EXTRA_SET[word:sub(1, n)] then res = true end
      end
    end
  end
  if nameCount >= 100 then nameCache, nameCount = {}, 0 end
  nameCount = nameCount + 1
  nameCache[name] = res
  return res
end

-- Per-layout caches live in ctx.cache, which app.close empties, so no module table keeps a closed session's layout.
local WEAK_KEYS = { __mode = "k" }
function M.layoutCache(ctx, name)
  local c = ctx.cache
  if not c then
    c = {}
    ctx.cache = c
  end
  local t = c[name]
  if not t then
    t = setmetatable({}, WEAK_KEYS)
    c[name] = t
  end
  return t
end

local function defsOf(ctx, ch)
  local L = ctx.layout
  local modeDefs = M.layoutCache(ctx, "checkModeDefs")
  local byCh = modeDefs[L]
  if not byCh then
    byCh = {}
    modeDefs[L] = byCh
  end
  local d = byCh[ch]
  if d == nil then
    local g = ctx.plan.groupOf(ch)
    d = false
    if g then
      local fnDef, stabDef = L.defs["g" .. g .. ".ch" .. ch .. ".fn"], L.defs["g" .. g .. ".stab"]
      if fnDef and stabDef then d = { fnDef, stabDef } end
    end
    byCh[ch] = d
  end
  return d
end

-- Receiver mode of a stabilizer input: "axis", "aux", "off" (group off), "unknown" (not read yet) or "none".
function M.rxMode(ctx, ch)
  local d = defsOf(ctx, ch)
  if not d then return "none" end
  local L = ctx.layout
  local fnDef, stabDef = d[1], d[2]
  local fn = L.decode(fnDef, ctx.regs:word(fnDef.addr))
  local on = L.decode(stabDef, ctx.regs:word(stabDef.addr))
  if fn == nil or on == nil then return "unknown", fnDef, stabDef end
  if on == 0 then return "off", fnDef, stabDef end
  return fn == 0 and "axis" or "aux", fnDef, stabDef
end

-- V-tail and elevon channels each serve two axes: one row for the pair, "Elevator on CH2 / Rudder on CH4" read as if
-- the tail were a cross tail (simulator 13.12.).
local AXES = { "ail", "ele", "rud", "elevon", "vtail" }
local PAIRED = { ruddervator = "vtail", elevon = "elevon" }

-- One row per axis: a planned stabilized input missing in the sender or not stabilized in the receiver.
function M.axisChecks(ctx, res, byIndex)
  local out = {}
  if type(res) ~= "table" or type(res.channels) ~= "table" then return out end
  local lists = { ail = {}, ele = {}, rud = {}, elevon = {}, vtail = {} }
  for ch = 1, 24 do
    local c = res.channels[ch]
    local key = c and (PAIRED[c.func] or c.axis)
    if c and c.stab and lists[key] then lists[key][#lists[key] + 1] = ch end
  end
  for _, ax in ipairs(AXES) do
    local list = lists[ax]
    if #list > 0 then
      local a = { axis = ax, list = list, missing = {}, wrong = {}, unknown = false }
      for _, ch in ipairs(list) do
        if not byIndex[ch] then a.missing[#a.missing + 1] = ch end
        local mode = M.rxMode(ctx, ch)
        if mode == "aux" or mode == "off" then a.wrong[#a.wrong + 1] = ch end
        if mode == "unknown" then a.unknown = true end
      end
      a.warn = #a.missing > 0 or #a.wrong > 0
      out[#out + 1] = a
    end
  end
  return out
end

-- planned/rx/reading/nil: the gyro moves (or will move with the plan) what it must not, a free AUX input included.
function M.inputCheck(ctx, res, ch, name)
  local planned = res and res.channels and res.channels[ch]
  local mode, fnDef = M.rxMode(ctx, ch)
  if planned and planned.stab then
    if M.nonStabName(name) then return "planned", fnDef end
    return nil, fnDef
  end
  if planned == nil and not M.nonStabName(name) then return nil, fnDef end
  if mode == "unknown" then return "reading", fnDef end
  if mode == "axis" then return "rx", fnDef end
  return nil, fnDef
end

-- Counted per model check row, so the start page number and the model check summary cannot drift apart.
function M.channelWarnings(ctx, res, current)
  local byIndex = {}
  for _, c in ipairs(current) do byIndex[c.index] = c end
  local n = 0
  for _, a in ipairs(M.axisChecks(ctx, res, byIndex)) do
    if a.warn then n = n + 1 end
  end
  for _, c in ipairs(current) do
    if ctx.plan.groupOf(c.index) then
      local kind = M.inputCheck(ctx, res, c.index, c.name)
      if kind == "planned" or kind == "rx" then n = n + 1 end
    end
  end
  return n
end

-- The conflict wins over the hint: too many outputs cannot be solved by a pin mapping.
function M.pinIssue(res, caps)
  if not (res and caps and caps.pins) then return nil end
  local msg
  for _, c in ipairs(res.conflicts or {}) do
    if c.code == "tooManyOutputs" then msg = c end
  end
  for _, h in ipairs(res.hints or {}) do
    if h.code == "pinMapping" and not msg then msg = h end
  end
  return msg
end

-- tooManyOutputs is shown in the pins row, so it must not count twice.
function M.planWarnings(res, caps)
  if type(res) ~= "table" then return 0 end
  local n = 0
  for _, c in ipairs(res.conflicts or {}) do
    if c.code ~= "tooManyOutputs" then n = n + 1 end
  end
  if M.pinIssue(res, caps) then n = n + 1 end
  return n
end

-- A wrong-stick elevator probe says nothing about a sender mix, so only a probe with an elevator move counts.
function M.probeWarnings(probeResults, res)
  local pr = probeResults or {}
  local n = 0
  local ele = pr.ele
  if res and ele ~= nil and radioLib.expectedMoved(ele) and radioLib.doubleMixing(ele, res).detected then n = n + 1 end
  if pr.switch ~= nil and not pr.switch.ok then n = n + 1 end
  return n
end

return M
