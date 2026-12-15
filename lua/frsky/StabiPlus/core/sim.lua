-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Fake SR stabilizer receiver with the same methods as core/link.lua (pure Lua, no Ethos globals); cfg.classic
-- turns it into a classic device (RB-30/40, SxR) that only knows the flat 0x80..0xAA set
local M = {}

local ADDR_DEVICE = 0xFE
local ADDR_FW = 0xFF
local ADDR_BASIC = 0xA4
local ADDR_CALI6 = 0xB2
local PRECALI_PAGE = { [1] = 0xB9, [2] = 0xD3 }
local SLOTS = 19

-- FrSky factory values per slot, identical for both groups (contract section 3)
local DEFAULTS = {
  [0] = 1,
  [1] = 1,
  [2] = 0,
  [3] = 0,
  [4] = 0,
  [5] = 0,
  [6] = 50 | (80 << 8) | (100 << 16),
  [7] = 50 | (80 << 8),
  [8] = (100 << 8) | (100 << 16),
  [9] = 50 | (100 << 16),
  [10] = 0x80 | (0x80 << 8),
  [11] = (0x80 << 8) | (0x80 << 16),
  [12] = 0x80 | (0x80 << 16),
  [13] = 0,
}
for s = 14, 18 do DEFAULTS[s] = 67 | (67 << 8) end
M.DEFAULTS = DEFAULTS

-- Classic set: assumed factory values (directions Normal = 0xFF, offsets 0 = 0x80); calibration command 0x9D.
local CLASSIC_CALI = 0x9D
local CLASSIC = { [0x80] = 0, [0x81] = 0, [0x82] = 0xFF, [0x83] = 0xFF, [0x84] = 0xFF, [0x85] = 50, [0x86] = 80,
  [0x87] = 100, [0x88] = 50, [0x89] = 80, [0x8C] = 100, [0x8D] = 100, [0x8E] = 50, [0x90] = 100, [0x91] = 0x80,
  [0x92] = 0x80, [0x95] = 0x80, [0x96] = 0x80, [0x97] = 0x80, [0x99] = 0x80, [0x9A] = 0xFF, [0x9B] = 0xFF,
  [0x9C] = 1, [0x9E] = 0, [0x9F] = 0, [0xA0] = 0, [0xA8] = 0, [0xA9] = 0, [0xAA] = 1 }
M.CLASSIC = CLASSIC

function M.slotAddr(g, s)
  if g == 1 then
    if s >= 13 then return 0xA5 + s + 1 end
    return 0xA5 + s
  end
  return 0xC0 + s
end

-- Deterministic generator so tests do not depend on math.random state
local function xorshift(seed)
  local x = (seed * 0x9E3779B97F4A7C15) | 1
  return function()
    x = x ~ (x << 13)
    x = x ~ (x >> 7)
    x = x ~ (x << 17)
    return ((x >> 11) & 0x1FFFFFFFFFFFFF) / 9007199254740992.0
  end
end

local Sim = {}
Sim.__index = Sim

function M.new(cfg)
  cfg = cfg or {}
  local S = setmetatable({}, Sim)
  S.cfg = cfg
  S.clock = cfg.clock or os.clock
  S.rand = cfg.rand or xorshift(cfg.seed or 12345)
  S.family = cfg.family or 2
  S.id = cfg.id or 37
  S.fw = cfg.fw or { 3, 1, 0 }
  S.basic = cfg.basic ~= false
  S.groups = { [1] = cfg.g1 ~= false, [2] = cfg.g2 ~= false }
  S.hasCali6 = cfg.cali6 ~= false
  S.latency = cfg.latency or 0.05
  S.drop = cfg.drop or 0
  S.stray = cfg.stray or 0
  S.busy = cfg.busy or 0
  S.caliTime = cfg.caliTime or 3
  S.cali6Time = cfg.cali6Time or 1
  S.precaliStuck = cfg.precaliStuck
  S.ignoreWrites = cfg.ignoreWrites or {}
  S.rxModule = cfg.rxModule or 0
  S.mod = 0
  S.regs = {}
  S.slotOf = {}
  S.events = {}
  S.ready = {}
  S.lastDue = 0
  S.log = {}
  S.reqLog = {}
  S.resets = { [1] = 0, [2] = 0 }
  S.a4cmds = {}
  S.precali = {}
  S.six = { state = "idle", history = {} }
  S.writeCount = 0
  for g = 1, 2 do
    for s = 0, SLOTS - 1 do S.slotOf[M.slotAddr(g, s)] = { g = g, s = s } end
  end
  S.classic = cfg.classic == true
  if S.classic then
    S.basic, S.groups = false, { [1] = false, [2] = false }
    for addr, v in pairs(CLASSIC) do S.regs[addr] = v end
  else
    S.regs[ADDR_BASIC] = cfg.a4 or 1
    S:resetGroup(1)
    S:resetGroup(2)
  end
  -- Registers given by the test beyond the SR layout (RB-35(S) extras 0xBA-0xBC/0xD4-0xD6) keep what is written.
  S.extra = {}
  for addr, word in pairs(cfg.regs or {}) do
    S.regs[addr] = word & 0xFFFFFF
    if not S.slotOf[addr] and addr ~= ADDR_BASIC then S.extra[addr] = true end
  end
  return S
end

function Sim:chance(p)
  if p <= 0 then return false end
  if p >= 1 then return true end
  return self.rand() < p
end

function Sim:resetGroup(g)
  for s = 0, SLOTS - 1 do self.regs[M.slotAddr(g, s)] = DEFAULTS[s] end
end

function Sim:reg(addr) return self.regs[addr] end
function Sim:setReg(addr, word) self.regs[addr] = word & 0xFFFFFF end
function Sim:byte(addr, b) return ((self.regs[addr] or 0) >> (8 * (b - 1))) & 0xFF end
function Sim:slotAddr(g, s) return M.slotAddr(g, s) end

function Sim:setModule(m)
  self.mod = m
  -- A module switch loses everything still in flight on the old link
  self.events = {}
  self.ready = {}
  self.six.waiting = false
end

function Sim:module() return self.mod end

function Sim:schedule(ev)
  local due = self.clock() + self.latency
  -- S.Port keeps frame order, so a later frame is never due before an earlier one
  if due < self.lastDue then due = self.lastDue end
  self.lastDue = due
  ev.due = due
  self.events[#self.events + 1] = ev
end

function Sim:request(word)
  if self:chance(self.busy) then return false end
  self.reqLog[#self.reqLog + 1] = word
  if self.mod ~= self.rxModule then return true end
  if self:chance(self.drop) then return true end
  self:schedule({ kind = "req", word = word })
  return true
end

function Sim:write(addr, value)
  if self:chance(self.busy) then return false end
  local entry = { t = self.clock(), addr = addr, value = value, module = self.mod }
  self.log[#self.log + 1] = entry
  self.writeCount = self.writeCount + 1
  if self.mod ~= self.rxModule then return true end
  if self:chance(self.drop) then
    entry.dropped = true
    return true
  end
  self:schedule({ kind = "write", addr = addr, value = value })
  return true
end

function Sim:startSix(step, now)
  local six = self.six
  -- Repeating the running step must not restart it, otherwise retries would never finish
  if six.state == "running" and six.step == step then return end
  six.step = step
  six.state = "running"
  six.doneAt = now + self.cali6Time
  six.history[#six.history + 1] = step
end

function Sim:caliAddr() return self.classic and CLASSIC_CALI or ADDR_CALI6 end

function Sim:groupPresent(addr)
  local slot = self.slotOf[addr]
  return slot ~= nil and self.groups[slot.g]
end

function Sim:applyWrite(addr, value)
  value = value & 0xFFFFFF
  if self.ignoreWrites[addr] then return end
  local d1, d2, d3 = value & 0xFF, (value >> 8) & 0xFF, (value >> 16) & 0xFF
  local now = self.clock()
  if self.classic then
    if addr == CLASSIC_CALI then
      self:startSix(d1, now)
    elseif CLASSIC[addr] ~= nil and (addr < 0x9E or addr > 0xA0) then
      self.regs[addr] = d1
    end
    return
  end
  if addr == ADDR_BASIC then
    if not self.basic then return end
    if d2 ~= 0 then self.a4cmds[#self.a4cmds + 1] = d2 end
    self.regs[ADDR_BASIC] = d1 | (d3 << 16)
    return
  end
  if addr == ADDR_CALI6 then
    if not self.hasCali6 then return end
    self:startSix(d1, now)
    return
  end
  for g = 1, 2 do
    if addr == PRECALI_PAGE[g] then
      if self.groups[g] and d2 == 1 and self.precaliStuck ~= "ready" then
        self.precali[g] = { step = d1, doneAt = now + self.caliTime }
      end
      return
    end
  end
  if self.extra[addr] then
    self.regs[addr] = value
    return
  end
  local slot = self.slotOf[addr]
  if slot and self.groups[slot.g] then
    if slot.s == 0 then
      if d3 == 0x81 then
        self.resets[slot.g] = self.resets[slot.g] + 1
        self:resetGroup(slot.g)
        return
      end
      self.regs[addr] = value & 0x00FFFF
      return
    end
    self.regs[addr] = value
  end
end

function Sim:sixReply(now)
  local six = self.six
  if six.state == "idle" then return nil end
  if now >= six.doneAt then return six.step end
  six.waiting = true
  return nil
end

-- Returns the reply word for a request, or nil when the receiver stays silent
function Sim:answer(word)
  local addr, arg = word & 0xFF, (word >> 8) & 0xFF
  local now = self.clock()
  if self.classic then
    if addr == CLASSIC_CALI then return self:sixReply(now) end
    return self.regs[addr]
  end
  if addr == ADDR_DEVICE then return self.family | (self.id << 8) end
  if addr == ADDR_FW then return self.fw[1] | (self.fw[2] << 8) | (self.fw[3] << 16) end
  if addr == ADDR_BASIC then
    if self.basic then return self.regs[ADDR_BASIC] end
    return nil
  end
  if addr == ADDR_CALI6 then
    if not self.hasCali6 then return nil end
    return self:sixReply(now)
  end
  for g = 1, 2 do
    if addr == PRECALI_PAGE[g] then
      if not self.groups[g] then return nil end
      local p = self.precali[g]
      local state = 0
      if p and p.step == arg then
        if self.precaliStuck == "running" or now < p.doneAt then state = 1 else state = 2 end
      end
      return arg | (state << 8)
    end
  end
  if self:groupPresent(addr) or self.extra[addr] then return self.regs[addr] end
  return nil
end

function Sim:process()
  local now = self.clock()
  local keep = {}
  for _, ev in ipairs(self.events) do
    if ev.due <= now then
      if ev.kind == "write" then
        self:applyWrite(ev.addr, ev.value)
      else
        local w = self:answer(ev.word)
        if w ~= nil then self.ready[#self.ready + 1] = (ev.word & 0xFF) | ((w & 0xFFFFFF) << 8) end
      end
    else
      keep[#keep + 1] = ev
    end
  end
  self.events = keep
  local six = self.six
  if six.waiting and six.state == "running" and now >= six.doneAt then
    six.waiting = false
    self.ready[#self.ready + 1] = self:caliAddr() | ((six.step & 0xFF) << 8)
  end
end

local STRAY_ADDRS = { ADDR_DEVICE, ADDR_FW, 0xA5, 0xA6, 0xAB, 0xB3, 0xB4, 0xC0, 0xC6, 0xCD, 0xD2 }

function Sim:poll()
  if self:chance(self.stray) then
    local addr = STRAY_ADDRS[1 + math.floor(self.rand() * #STRAY_ADDRS) % #STRAY_ADDRS]
    local w = self:answer(addr)
    if w ~= nil then return addr | ((w & 0xFFFFFF) << 8) end
  end
  self:process()
  if #self.ready == 0 then return nil end
  return table.remove(self.ready, 1)
end

return M
