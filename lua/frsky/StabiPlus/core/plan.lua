-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Servo plan: maps a model description (surfaces per axis, flaps, extras) to receiver channels and register values.
local M = {}

local G1_CH = { 1, 2, 4, 5, 6 }
local G2_CH = { 7, 8, 9, 10, 11 }
local RESERVED = { [13] = "gain", [14] = "mode", [15] = "mode" }
local SR10P_ID = 64
local OUTPUT_FUNCS = { ail = true, ele = true, rud = true, elevon = true, ruddervator = true, thr = true, flap = true,
  extra = true }
-- First plan input version whose rud counts on a delta (pages/wiz/common.lua writes it with every wizard input).
M.INPUT_VERSION = 2

local function groupOf(ch)
  if ch == 1 or ch == 2 or ch == 4 or ch == 5 or ch == 6 then return 1 end
  if ch >= 7 and ch <= 11 then return 2 end
  return nil
end
M.groupOf = groupOf

-- 0xFF reports the stabilizer version (3.x), not the RX firmware, so only an explicit flag can block CH12, and the
-- SR10+ hint (RX firmware 1.0.5 or newer) can only ask the user to check (X18RS test 19.11.2026: 0xFF = 3.0.3).
function M.ch12Blocked(caps)
  return caps ~= nil and caps.ch12Blocked == true
end

function M.isSr10p(caps)
  return caps ~= nil and (caps.id or caps.productId) == SR10P_ID
end

local function msg(list, kind, code, params)
  list[#list + 1] = { code = code, key = "plan." .. kind .. "." .. code, params = params or {} }
end

local function oneOf(v, allowed)
  for _, a in ipairs(allowed) do
    if v == a then return true end
  end
  return false
end

local function chList(list)
  local parts = {}
  for _, ch in ipairs(list) do parts[#parts + 1] = "CH" .. ch end
  return table.concat(parts, ", ")
end

function M.normalize(input)
  input = input or {}
  local n = {
    modelType = input.modelType or "plane",
    ail = input.ail or 2,
    flaps = input.flaps or 0,
    tail = input.tail or "cross",
    ele = input.ele or 1,
    extras = input.extras or {},
    mount = input.mount,
    allowCh16 = input.allowCh16 == true,
    v = input.v,
  }
  -- nil keeps the receiver's quick mode (see toRegisters); false would be lost in an and/or
  if type(input.quick) == "boolean" then n.quick = input.quick end
  -- A delta has no rudder unless the wizard says so; tailed models always have at least one.
  n.rud = input.rud or (n.tail == "none" and 0 or 1)
  -- Inputs before version 2 stored rud = 1 on a delta while the plan ignored it, so they never meant a rudder.
  if n.tail == "none" and (math.tointeger(input.v) or 1) < M.INPUT_VERSION then n.rud = 0 end
  if input.motor == nil then n.motor = n.modelType ~= "glider" else n.motor = input.motor end
  return n
end

function M.solve(input, caps)
  caps = caps or {}
  local inp = M.normalize(input)
  local channels, conflicts, hints = {}, {}, {}
  local r = { channels = channels, conflicts = conflicts, hints = hints, wingType = 0,
    group2On = false, auxChannels = {}, input = inp, mount = inp.mount }

  -- A surface count the receiver cannot take says which one and what is possible (doubled channel names).
  local counts = { { "ail", { 0, 1, 2, 4 } }, { "ele", { 1, 2, 4 } },
    { "rud", inp.tail == "none" and { 0, 1, 2 } or { 1, 2 } } }
  for _, c in ipairs(counts) do
    local v = inp[c[1]]
    if type(v) == "number" and not oneOf(v, c[2]) then
      msg(conflicts, "conflict", "badCount", { what = c[1], n = v, allowed = table.concat(c[2], ", ") })
      r.ok = false
      return r
    end
  end
  if not oneOf(inp.modelType, { "plane", "glider" }) or not oneOf(inp.ail, { 0, 1, 2, 4 })
    or not oneOf(inp.flaps, { 0, 2, 4 }) or not oneOf(inp.tail, { "cross", "v", "none" })
    or not oneOf(inp.ele, { 1, 2, 4 }) or not oneOf(inp.rud, inp.tail == "none" and { 0, 1, 2 } or { 1, 2 })
    or (inp.mount ~= nil and not oneOf(inp.mount, { 0, 1, 2, 3 })) then
    msg(conflicts, "conflict", "badInput")
    r.ok = false
    return r
  end

  -- surface names match the badge positions of the Ethos wizard pictures in ui/plane.lua
  local function stab(ch, func, role, axis, surface)
    channels[ch] = { func = func, role = role, axis = axis, surface = surface, group = groupOf(ch), stab = true,
      aux = false }
  end

  if inp.tail == "none" then
    if inp.ail == 2 then
      stab(1, "elevon", "elevon_l", "ail", "ail_l")
      stab(2, "elevon", "elevon_r", "ele", "ail_r")
      r.wingType = 1
    elseif inp.ail ~= 0 then
      msg(conflicts, "conflict", "deltaNeedsTwo", { count = inp.ail })
    end
    -- The receiver mixes only CH1 + CH2 for a delta, so fin rudders stay plain RUD inputs.
    if inp.rud == 1 then
      stab(4, "rud", "rud", "rud", "rud")
    elseif inp.rud == 2 then
      stab(4, "rud", "rud_1", "rud", "rud_top")
      stab(9, "rud", "rud_2", "rud", "rud_bot")
    end
  else
    if inp.ail == 1 then
      stab(1, "ail", "ail", "ail", "ail_l")
    elseif inp.ail == 2 then
      stab(1, "ail", "ail_l", "ail", "ail_l")
      stab(5, "ail", "ail_r", "ail", "ail_r")
    elseif inp.ail == 4 then
      stab(7, "ail", "ail_l_out", "ail", "ail_lo")
      stab(1, "ail", "ail_l_in", "ail", "ail_li")
      stab(5, "ail", "ail_r_in", "ail", "ail_ri")
      stab(10, "ail", "ail_r_out", "ail", "ail_ro")
    end
    if inp.tail == "v" then
      stab(2, "ruddervator", "vtail_l", "ele", "v_l")
      stab(4, "ruddervator", "vtail_r", "rud", "v_r")
      r.wingType = 2
    else
      if inp.ele == 1 then
        stab(2, "ele", "ele", "ele", "ele_r")
      elseif inp.ele == 2 then
        stab(2, "ele", "ele_l", "ele", "ele_l")
        stab(6, "ele", "ele_r", "ele", "ele_r")
      else
        stab(2, "ele", "ele_l_in", "ele", "ele_li")
        stab(6, "ele", "ele_r_in", "ele", "ele_ri")
        stab(8, "ele", "ele_l_out", "ele", "ele_lo")
        stab(11, "ele", "ele_r_out", "ele", "ele_ro")
      end
      if inp.rud == 2 then
        stab(4, "rud", "rud_1", "rud", "rud_top")
        stab(9, "rud", "rud_2", "rud", "rud_bot")
      else
        stab(4, "rud", "rud", "rud", "rud")
      end
    end
  end

  if inp.motor then channels[3] = { func = "thr", role = "thr", stab = false, aux = false } end
  for ch, f in pairs(RESERVED) do channels[ch] = { func = f, role = f, stab = false, aux = false, reserved = true } end

  for _, ch in ipairs(G2_CH) do
    if channels[ch] and channels[ch].stab then r.group2On = true end
  end
  if caps.g1 == false then msg(conflicts, "conflict", "noGroup1") end
  if r.group2On and caps.g2 == false then msg(conflicts, "conflict", "noGroup2") end

  -- Unused stabilizer inputs of an active group must be AUX, otherwise the gyro would move them.
  local function markAux(list, g)
    for _, ch in ipairs(list) do
      if not channels[ch] then
        channels[ch] = { func = "free", group = g, stab = false, aux = true }
        r.auxChannels[#r.auxChannels + 1] = ch
      end
    end
  end
  markAux(G1_CH, 1)
  if r.group2On then markAux(G2_CH, 2) end
  table.sort(r.auxChannels)
  -- Inputs that never move with the gyro: AUX inputs of active groups and every input of a switched-off group 2.
  local auxIn = {}
  for ch = 1, 11 do
    local c = channels[ch]
    if (c and c.func == "free") or (c == nil and groupOf(ch) == 2) then auxIn[#auxIn + 1] = ch end
  end

  local blocked12 = M.ch12Blocked(caps)
  if blocked12 then
    msg(hints, "hint", "ch12Emergency")
  elseif M.isSr10p(caps) then
    msg(hints, "hint", "sr10pOldFw")
  end

  -- Real output pins first (no pin mapping needed), CH16 only on request: quick mode emergency on old firmware.
  local function hasPin(ch) return caps.pins == nil or ch <= caps.pins end
  local preferPin, preferMapped = {}, {}
  if not inp.motor then preferPin[#preferPin + 1] = 3 end
  for _, ch in ipairs(auxIn) do preferPin[#preferPin + 1] = ch end
  local tail = {}
  if not blocked12 then tail[#tail + 1] = 12 end
  if inp.allowCh16 then tail[#tail + 1] = 16 end
  for ch = 17, 24 do tail[#tail + 1] = ch end
  for _, ch in ipairs(tail) do
    preferPin[#preferPin + 1] = ch
    preferMapped[#preferMapped + 1] = ch
  end
  for _, ch in ipairs(auxIn) do preferMapped[#preferMapped + 1] = ch end
  local order = {}
  for _, ch in ipairs(preferPin) do
    if hasPin(ch) then order[#order + 1] = ch end
  end
  for _, ch in ipairs(preferMapped) do
    if not hasPin(ch) then order[#order + 1] = ch end
  end

  local function isFree(ch)
    local c = channels[ch]
    return c == nil or (c.func == "free")
  end

  local benchUsed = {}
  local function place(ch, func, role, name, surface)
    local c = channels[ch]
    if c and c.func == "free" then
      c.func, c.role, c.name, c.surface = func, role, name, surface
      benchUsed[#benchUsed + 1] = { ch = ch, name = name or role }
    else
      channels[ch] = { func = func, role = role, name = name, surface = surface, stab = false, aux = false }
    end
  end

  local function nextFree()
    for _, ch in ipairs(order) do
      if isFree(ch) then return ch end
    end
    return nil
  end

  local function allowedPinned(ch)
    if type(ch) ~= "number" or ch < 1 or ch > 24 or math.type(ch) ~= "integer" then return false end
    if ch == 3 and inp.motor then return false end
    if RESERVED[ch] or (ch == 12 and blocked12) or (ch == 16 and not inp.allowCh16) then return false end
    return isFree(ch)
  end

  local pending, from16 = {}, false
  for _, ex in ipairs(inp.extras) do
    if ex.ch ~= nil and allowedPinned(ex.ch) then
      place(ex.ch, "extra", "extra", ex.name)
    else
      if ex.ch == 16 then from16 = true end
      pending[#pending + 1] = ex
    end
  end

  local flaps = inp.flaps == 2 and { { "flap_l", "flap_l" }, { "flap_r", "flap_r" } }
    or inp.flaps == 4 and { { "flap_l_in", "flap_li" }, { "flap_r_in", "flap_ri" }, { "flap_l_out", "flap_lo" },
      { "flap_r_out", "flap_ro" } } or {}
  for _, f in ipairs(flaps) do
    local ch = nextFree()
    if ch then place(ch, "flap", f[1], nil, f[2]) else msg(conflicts, "conflict", "noFreeChannel", { name = f[1] }) end
  end
  for _, ex in ipairs(pending) do
    local ch = nextFree()
    if not ch then
      msg(conflicts, "conflict", "noFreeChannel", { name = ex.name or "" })
    else
      place(ch, "extra", "extra", ex.name)
      if ex.ch ~= nil then
        msg(conflicts, "conflict", "extraMoved", { name = ex.name or "", from = "CH" .. tostring(ex.ch), to = "CH" .. ch })
      end
    end
  end

  for _, b in ipairs(benchUsed) do
    msg(hints, "hint", "benchTest", { ch = "CH" .. b.ch, name = b.name or "" })
  end
  if from16 or channels[16] then msg(hints, "hint", "ch16Emergency") end

  local high, outputs, used = {}, 0, {}
  for ch = 1, 24 do
    local c = channels[ch]
    if c and OUTPUT_FUNCS[c.func] then
      outputs = outputs + 1
      used[#used + 1] = ch
      if ch >= 17 then high[#high + 1] = ch end
    end
  end
  r.outputs = outputs
  if #high > 0 then msg(hints, "hint", "range24", { channels = chList(high) }) end
  if caps.pins then
    if outputs > caps.pins then
      msg(conflicts, "conflict", "tooManyOutputs", { need = outputs, pins = caps.pins })
    else
      local over = {}
      for _, ch in ipairs(used) do
        if ch > caps.pins then over[#over + 1] = ch end
      end
      if #over > 0 then msg(hints, "hint", "pinMapping", { channels = chList(over), pins = caps.pins }) end
    end
  end

  local prefix = inp.modelType == "glider" and "glider" or "airplane"
  local tailImg
  if inp.tail == "v" then tailImg = "tail_v"
  elseif inp.tail == "none" then tailImg = "tail_none"
  else tailImg = string.format("tail_%02dR%02dE", inp.rud, inp.ele) end
  r.image = { wing = string.format("%s_%02dA%02dF", prefix, inp.ail, inp.flaps), tail = tailImg }

  r.ok = #conflicts == 0
  return r
end

M.OUTPUT_FUNCS = OUTPUT_FUNCS

-- The one count behind "n channels in use" on start tile and servos page; CH13-CH15 and AUX inputs drive no output.
function M.outputCount(result)
  local n = 0
  for ch = 1, 24 do
    local c = type(result) == "table" and type(result.channels) == "table" and result.channels[ch]
    if c and OUTPUT_FUNCS[c.func] then n = n + 1 end
  end
  return n
end

-- Single source for plan -> register writes; mount only when the plan sets it, quick mode only when the input says it
-- (Modellart of the setup flow: Kunstflug/3D = 5 modes over CH14+CH15, else quick = 3 modes over CH14).
-- Keys unknown to the layout are returned anyway so jobs.applyPlan refuses before the first write.
function M.toRegisters(result, layout)
  local writes = {}
  local function put(key, value)
    writes[#writes + 1] = { key = key, value = value }
  end
  local hasG2 = (layout.groups and layout.groups[2] ~= nil) or (layout.defs and layout.defs["g2.stab"] ~= nil)
  local mount = result.mount
  if mount == nil and result.input then mount = result.input.mount end
  local quick = result.input and result.input.quick
  local groups = { { list = G1_CH, on = false }, { list = G2_CH, on = result.group2On == true } }
  for _, ch in ipairs(G1_CH) do
    local c = result.channels[ch]
    if c and c.stab then groups[1].on = true end
  end
  for g, grp in ipairs(groups) do
    -- A receiver without group 2 needs no group 2 writes unless the plan stabilizes CH7..CH11.
    if g == 1 or hasG2 or grp.on then
      put("g" .. g .. ".stab", grp.on and 1 or 0)
      put("g" .. g .. ".wing", result.wingType or 0)
      if mount ~= nil then put("g" .. g .. ".mount", mount) end
      if type(quick) == "boolean" then put("g" .. g .. ".quick", quick and 1 or 0) end
      for _, ch in ipairs(grp.list) do
        local c = result.channels[ch]
        put("g" .. g .. ".ch" .. ch .. ".fn", (c and c.stab) and 0 or 1)
      end
    end
  end
  return writes
end

return M
