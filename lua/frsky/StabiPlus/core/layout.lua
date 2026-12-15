-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Parameter layout of the FrSky SR stabilizer receivers (S.Port parameter pages 0xA4, group 1 and group 2).
local M = {}

-- Addresses and byte coding live in core/addr.lua (shared with the trim widget, which never loads this module).
local A = use("core/addr.lua")

local BASIC_ADDR = 0xA4
local SLOTS = 19
local CMD_ADDRS = { [0xB2] = true, [0xB9] = true, [0xD3] = true }

local ONOFF = { { labelKey = "opt.off", value = 0 }, { labelKey = "opt.on", value = 1 } }
local DIR = { { labelKey = "opt.normal", value = 0 }, { labelKey = "opt.reverse", value = 0xFF } }
local WING = { { labelKey = "opt.wing.normal", value = 0 }, { labelKey = "opt.wing.delta", value = 1 },
  { labelKey = "opt.wing.vtail", value = 2 } }
local MOUNT = { { labelKey = "opt.mount.hor", value = 0 }, { labelKey = "opt.mount.horRev", value = 1 },
  { labelKey = "opt.mount.vert", value = 2 }, { labelKey = "opt.mount.vertRev", value = 3 } }
local GYRO = { { labelKey = "opt.gyro.off", value = 0 }, { labelKey = "opt.gyro.basic", value = 1 },
  { labelKey = "opt.gyro.adv", value = 2 } }

-- Per-group names; group 2 mirrors group 1 on CH7..CH11 (outputs AIL3/ELE3/RUD2/AIL4/ELE4).
local GROUPS = {
  [1] = {
    channels = { 1, 2, 4, 5, 6 },
    names = { "AIL1", "ELE1", "RUD", "AIL2", "ELE2" },
    dirNames = { "AIL", "ELE", "RUD", "AIL2", "ELE2" },
    axis = { ail = "AIL", ele = "ELE", rud = "RUD" },
  },
  [2] = {
    channels = { 7, 8, 9, 10, 11 },
    names = { "AIL3", "ELE3", "RUD2", "AIL4", "ELE4" },
    dirNames = { "AIL3", "ELE3", "RUD2", "AIL4", "ELE4" },
    axis = { ail = "AIL3-4", ele = "ELE3-4", rud = "RUD2" },
  },
}
M.GROUPS = GROUPS

local GAIN_DEFAULT = {
  stab = { ail = 50, ele = 80, rud = 100 },
  level = { ail = 50, ele = 80 },
  hover = { ele = 100, rud = 100 },
  knife = { ail = 50, rud = 100 },
}

-- One descriptor generates both groups so their slot layout can never drift apart.
local function descriptor()
  local d = {
    { slot = 0, byte = 3, name = "reset", kind = "cmd", value = 0x81, default = 0, panel = "general", row = 0 },
    { slot = 0, byte = 1, name = "stab", kind = "choice", options = ONOFF, default = 1, panel = "general", row = 1 },
    { slot = 1, byte = 1, name = "quick", kind = "choice", options = ONOFF, default = 1, panel = "general", row = 2 },
    { slot = 1, byte = 2, name = "wing", kind = "choice", options = WING, default = 0, panel = "general", row = 3 },
    { slot = 1, byte = 3, name = "mount", kind = "choice", options = MOUNT, default = 0, panel = "general", row = 4 },
  }
  local fnPos = { { 2, 1 }, { 2, 2 }, { 2, 3 }, { 3, 1 }, { 3, 2 } }
  local dirPos = { { 4, 1 }, { 4, 2 }, { 4, 3 }, { 5, 1 }, { 5, 2 } }
  for c = 1, 5 do
    d[#d + 1] = { slot = fnPos[c][1], byte = fnPos[c][2], chIndex = c, part = "fn", kind = "choice", default = 0,
      panel = "channels", row = c, col = 1 }
    d[#d + 1] = { slot = dirPos[c][1], byte = dirPos[c][2], chIndex = c, part = "dir", kind = "choice", options = DIR,
      default = 0, panel = "channels", row = c, col = 2 }
  end
  local modes = {
    { "stab", 6, { ail = 1, ele = 2, rud = 3 }, 1 },
    { "level", 7, { ail = 1, ele = 2 }, 2 },
    { "hover", 8, { ele = 2, rud = 3 }, 3 },
    { "knife", 9, { ail = 1, rud = 3 }, 4 },
  }
  local axisCol = { ail = 1, ele = 2, rud = 3 }
  for _, m in ipairs(modes) do
    for _, ax in ipairs({ "ail", "ele", "rud" }) do
      local b = m[3][ax]
      if b then
        d[#d + 1] = { slot = m[2], byte = b, name = "gain." .. m[1] .. "." .. ax, kind = "num", min = 0, max = 200,
          unit = "%", default = GAIN_DEFAULT[m[1]][ax], panel = "gain", row = m[4], col = axisCol[ax],
          labelKey = "lbl.gain." .. m[1], axis = ax }
        if m[1] ~= "stab" then
          d[#d + 1] = { slot = m[2] + 3, byte = b, name = "ofs." .. m[1] .. "." .. ax, kind = "num", min = -20,
            max = 20, bias = 0x80, default = 0, panel = "offset", row = m[4] - 1, col = axisCol[ax],
            labelKey = "lbl.ofs." .. m[1], axis = ax }
        end
      end
    end
  end
  d[#d + 1] = { slot = 13, byte = 1, name = "angle.roll", kind = "num", min = 0, max = 80, unit = "°", default = 0,
    panel = "angle", row = 1, col = 1 }
  d[#d + 1] = { slot = 13, byte = 2, name = "angle.pitch", kind = "num", min = 0, max = 80, unit = "°", default = 0,
    panel = "angle", row = 1, col = 2 }
  for c = 1, 5 do
    d[#d + 1] = { slot = 13 + c, byte = 1, chIndex = c, part = "prio.pos", kind = "num", min = 0, max = 100,
      unit = "%", default = 67, panel = "prio", row = c, col = 1 }
    d[#d + 1] = { slot = 13 + c, byte = 2, chIndex = c, part = "prio.neg", kind = "num", min = 0, max = 100,
      unit = "%", default = 67, panel = "prio", row = c, col = 2 }
  end
  return d
end

M.slotAddr = A.slotAddr

function M.groupAddrs(g)
  local list = {}
  for s = 0, SLOTS - 1 do list[#list + 1] = M.slotAddr(g, s) end
  return list
end

-- Returns group and slot of a group address, or nil.
function M.addrSlot(addr)
  for g = 1, 2 do
    for s = 0, SLOTS - 1 do
      if M.slotAddr(g, s) == addr then return g, s end
    end
  end
  return nil
end

M.isConfig = A.isConfig
M.keepMask = A.keepMask

function M.isCommand(addr)
  return CMD_ADDRS[addr] == true
end

local function parseScope(scope)
  if type(scope) == "table" then return scope end
  local set = {}
  for part in tostring(scope or "basic+g1+g2"):gmatch("[^+%s]+") do set[part] = true end
  return set
end
M.parseScope = parseScope

-- What both groups share of one descriptor entry; it is also the metatable of their two defs (__index), so a def
-- holds only its own fields (address, group, key, channel, label parameters). 86 full defs took 92 KB (64 bit).
local AUX = { labelKey = "opt.aux", value = 1 }
local function protoOf(e)
  local p = { byte = e.byte, bias = e.bias or 0, kind = e.kind, min = e.min, max = e.max,
    step = e.kind == "num" and 1 or nil, unit = e.unit, default = e.default, options = e.options,
    panel = e.panel, row = e.row, col = e.col, slot = e.slot, value = e.value, axis = e.axis }
  if e.part == "fn" then
    p.labelKey, p.min, p.max = "lbl.chMode", 0, 1
  elseif e.part == "dir" then
    p.labelKey = "lbl.chDir"
  elseif e.part then
    p.labelKey = "lbl.prio." .. e.part:match("%.(%a+)$")
  else
    p.labelKey = e.labelKey or ("lbl." .. e.name)
  end
  if p.kind == "cmd" then p.min, p.max = 0, 0xFF end
  if p.kind == "choice" and p.options then p.min, p.max = p.options[1].value, p.options[#p.options].value end
  p.__index = p
  return p
end

local function makeDef(g, e, proto)
  local grp = GROUPS[g]
  local def = setmetatable({ addr = M.slotAddr(g, e.slot), group = g }, proto)
  if e.chIndex then
    local ch = grp.channels[e.chIndex]
    def.ch = ch
    def.chName = grp.names[e.chIndex]
    if e.part == "fn" then
      def.key = "g" .. g .. ".ch" .. ch .. ".fn"
      def.labelParams = { ch = "CH" .. ch }
      def.options = { { labelKey = "opt.axisName", params = { name = grp.names[e.chIndex] }, value = 0 }, AUX }
    elseif e.part == "dir" then
      def.key = "g" .. g .. ".ch" .. ch .. ".dir"
      def.labelParams = { ch = "CH" .. ch, name = grp.dirNames[e.chIndex] }
    else
      def.key = "g" .. g .. ".prio." .. grp.names[e.chIndex]:lower() .. "." .. e.part:match("%.(%a+)$")
      def.labelParams = { name = grp.names[e.chIndex] }
    end
  else
    def.key = "g" .. g .. "." .. e.name
    if e.axis then def.labelParams = { axis = grp.axis[e.axis] } end
  end
  return def
end

-- RB-35(S)/RB-25(S) only (caps.rbx): extra registers after each group, 1:1 as in FrSky's RB35_S/RB25_S stab tools
-- (group1/stab1.lua, group2/stab2.lua). D1 gain adjust channel and D2 gyro mode switch channel (0..22 = CH1..CH23:
-- FrSky's field shows raw + 1 within 0..23, so raw 23 is never written and "CH 0" would write -1),
-- heading hold gains roll/pitch/yaw, gyro mode at switch -100 % / 0 % / +100 %.
local RBX_BASE = { [1] = 0xBA, [2] = 0xD4 }
local RB_MODES = { { labelKey = "opt.rbm.stab", value = 0 }, { labelKey = "opt.rbm.level", value = 1 },
  { labelKey = "opt.rbm.hover", value = 2 }, { labelKey = "opt.rbm.knife", value = 3 },
  { labelKey = "opt.rbm.off", value = 4 }, { labelKey = "opt.rbm.hh", value = 5 } }
M.RBX_BASE = RBX_BASE

local function rbxDefs(g)
  local a = RBX_BASE[g]
  local d = {
    { key = "rb.modeCh", addr = a, byte = 2, kind = "num", min = 0, max = 22, labelKey = "lbl.rb.modeCh", ch = true },
  }
  for i, pos in ipairs({ "-100", "0", "+100" }) do
    d[#d + 1] = { key = "rb.mode" .. i, addr = a + 2, byte = i, kind = "choice", options = RB_MODES, min = 0, max = 5,
      labelKey = "lbl.rb.mode", labelParams = { pos = pos } }
  end
  d[#d + 1] = { key = "rb.gainCh", addr = a, byte = 1, kind = "num", min = 0, max = 22, labelKey = "lbl.rb.gainCh",
    ch = true }
  for i, ax in ipairs({ "roll", "pitch", "yaw" }) do
    d[#d + 1] = { key = "rb.hh." .. ax, addr = a + 1, byte = i, kind = "num", min = 0, max = 255, unit = "%",
      labelKey = "lbl.rb.hh." .. ax }
  end
  for _, def in ipairs(d) do
    def.key, def.group, def.bias, def.step = "g" .. g .. "." .. def.key, g, 0, def.kind == "num" and 1 or nil
  end
  return d
end

local function basicDefs()
  return {
    { key = "basic.gyro", addr = BASIC_ADDR, byte = 1, bias = 0, kind = "choice", options = GYRO, min = 0, max = 2,
      default = 1, group = 0, panel = "basic", row = 1, labelKey = "lbl.gyroMode" },
    { key = "basic.adv", addr = BASIC_ADDR, byte = 3, bias = 0, kind = "choice", options = ONOFF, min = 0, max = 1,
      default = 0, group = 0, panel = "basic", row = 2, labelKey = "lbl.advConfig" },
  }
end

M.decode, M.encode = A.decode, A.encode

-- True when value is allowed for def (range for numbers, listed option for choices).
function M.valid(def, value)
  if type(value) ~= "number" or math.type(value) ~= "integer" then return false end
  if def.kind == "choice" then
    for _, o in ipairs(def.options) do
      if o.value == value then return true end
    end
    return false
  end
  return value >= def.min and value <= def.max
end

-- Builds the layout over several calls: builder(caps).step() returns nil while busy, then the layout. All 88 defs in
-- one call took about 14000 instructions, more than a callback may use (user rule 30.11.2026: every call under
-- 10000); the first call (descriptor and shared parts) and each call of M.CHUNK defs stay under about 4000.
M.CHUNK = 30

function M.builder(caps)
  caps = caps or {}
  local want = { basic = caps.basic ~= false, g1 = caps.g1 ~= false, g2 = caps.g2 ~= false }
  local L = { defs = {}, list = {}, groups = {}, byAddr = {}, caps = caps, has = want }
  local function add(def)
    L.defs[def.key] = def
    L.list[#L.list + 1] = def
    local b = L.byAddr[def.addr]
    if not b then b = {}; L.byAddr[def.addr] = b end
    b[#b + 1] = def
  end
  local desc, protos = nil, nil
  local g, i = 1, 1
  local stage = "start"
  local B = {}

  local function finish()
    -- Box extras stay out of L.list and L.groups: group pages, reset and backup keep the SR receiver layout.
    if caps.rbx then
      L.rbx = {}
      for gg = 1, 2 do
        if L.groups[gg] then
          L.rbx[gg] = {}
          for _, def in ipairs(rbxDefs(gg)) do
            L.defs[def.key] = def
            local b = L.byAddr[def.addr]
            if not b then b = {}; L.byAddr[def.addr] = b end
            b[#b + 1] = def
            L.rbx[gg][#L.rbx[gg] + 1] = def
          end
        end
      end
    end
    L.slotAddr = M.slotAddr
    L.keepMask = M.keepMask
    L.isKnown = M.isConfig
    L.decode, L.encode, L.valid = M.decode, M.encode, M.valid
    function L.groupAddrs(gg)
      if not L.groups[gg] then return {} end
      return M.groupAddrs(gg)
    end
    function L.isConfig(addr)
      return L.byAddr[addr] ~= nil
    end
    -- Addresses a backup of this scope may contain; returns sorted list and set.
    function L.whitelist(scope)
      local sc = parseScope(scope)
      local list, set = {}, {}
      local function put(a)
        if not set[a] then set[a] = true; list[#list + 1] = a end
      end
      if sc.basic and L.basic then put(BASIC_ADDR) end
      for gg = 1, 2 do
        if sc["g" .. gg] and L.groups[gg] then
          for _, a in ipairs(M.groupAddrs(gg)) do put(a) end
        end
      end
      table.sort(list)
      return list, set
    end
    function L.scope()
      local parts = {}
      if L.basic then parts[#parts + 1] = "basic" end
      for gg = 1, 2 do
        if L.groups[gg] then parts[#parts + 1] = "g" .. gg end
      end
      return table.concat(parts, "+")
    end
  end

  -- chunk: defs per call (default M.CHUNK, math.huge for all at once). Returns L when complete.
  function B.step(chunk)
    chunk = chunk or M.CHUNK
    if stage == "done" then return L end
    if stage == "start" then
      if want.basic then
        L.basic = {}
        for _, def in ipairs(basicDefs()) do add(def); L.basic[#L.basic + 1] = def end
      end
      desc = descriptor()
      protos = {}
      for k, e in ipairs(desc) do protos[k] = protoOf(e) end
      stage = "defs"
      if chunk ~= math.huge then return nil end
    end
    while g <= 2 and chunk > 0 do
      if not want["g" .. g] then
        g, i = g + 1, 1
      else
        if i == 1 then L.groups[g] = {} end
        local e = desc[i]
        local def = makeDef(g, e, protos[i])
        add(def)
        L.groups[g][#L.groups[g] + 1] = def
        chunk = chunk - 1
        i = i + 1
        if i > #desc then g, i = g + 1, 1 end
      end
    end
    if g <= 2 then return nil end
    finish()
    desc, protos, stage = nil, nil, "done"
    return L
  end
  return B
end

function M.build(caps)
  return M.builder(caps).step(math.huge)
end

return M
