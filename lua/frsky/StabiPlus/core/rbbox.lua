-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Redundancy box RB-35(S) / RB-25(S) on its own S.Port address (0x0F00 / 0x0F10): basic settings, outputs, failsafe and
-- gyro memory.
-- Registers, byte positions and codings 1:1 as in FrSky's Ethos tools RB35_S 2.1.6 and RB25_S (basic/basic.lua,
-- group/group.lua). A value word is the frame without its register byte: D1 = bits 0-7, D2 = 8-15, D3 = 16-23.
-- Loaded only by pages/rbbox.lua, never when the tool opens.
local M = {}

M.SPECS = {
  -- power: Vbec and battery mode (RB35 only). Both set the gyro (IMU) mode on the box as FrSky's basic.lua does
  -- (FrSky's RB tools give the RB no 0xA4 on 0x0C30: SupportFields 2, 3).
  -- short and cal: box name in the position texts and folder of FrSky's position pictures (RB35S_Calibration /
  -- RB25S_Calibration ship their own, the RB25 ones are 301 x 250).
  [22] = { name = "RB35(S)", short = "RB35", cal = "gfx/rbcal/", base = 0x0F00, channels = 24, gmemSwitch = true,
    power = true },
  [23] = { name = "RB25(S)", short = "RB25", cal = "gfx/rbcal25/", base = 0x0F10, channels = 18, gmemSwitch = false,
    power = false },
}

M.OUT_BASE = 0x83   -- 0x83..0x8A, three outputs per register (D1, D2, D3)
M.FS_BASE = 0x8B    -- 0x8B..0xA2, one register per output, value in D2/D3
M.GMEM = 0xFD       -- D1 current bank, D2 switch channel, D3 gyro memory on/off (RB35 only)
M.GMEM_BANKS = 0xFB -- D1/D2/D3 bank at switch -100 % / 0 % / +100 %
M.GMEM_COPY = 0xFC
M.BANKS = 16        -- 0..14 = bank 1..15, 15 = preset bank
M.FS_MIN, M.FS_MAX = 890, 2110
M.FS_HOLD, M.FS_REC = 1, 0       -- 16-bit failsafe value meaning "hold" / "recorded value"
M.WORD_HOLD, M.WORD_REC = 0x0100, 0x0001
M.PARTS = { "box", "out", "fs", "gmem", "cali" }
-- 6-axis calibration on the box as FrSky's RB35S_Calibration / RB25S_Calibration 1.5.19: write step 0-5 to 0x60, the
-- reply means done. (The older cali/cali.lua inside RB35_S 2.1.6 / RB25_S used 0xB2 and wrote again after 3 s.)
M.CALI, M.CALI_STEPS = 0x60, 6
M.SIGNAL, M.IMU, M.POWER, M.BATTERY = 0x82, 0xA4, 0x80, 0x81
-- Command bytes sent as 0 with every write: 0xA4 D2 "calibrate horizontal", 0x80 D3 "current sensor calibrate".
M.CLEAR = { [0xA4] = 0x00FF00, [0x80] = 0xFF0000 }

-- Output sources: CH1..CH24 = 0..23, S.Port, S.Bus, F.Bus.
function M.sources()
  local list = {}
  for i = 1, 24 do list[#list + 1] = { "CH" .. i, i - 1 } end
  list[#list + 1] = { "S.Port", 0x40 }
  list[#list + 1] = { "S.Bus", 0x80 }
  list[#list + 1] = { "F.Bus", 0xC0 }
  return list
end

function M.spec(productId) return M.SPECS[productId] end

-- Field descriptions of one part; byte 0 = 16-bit value in D2/D3 (failsafe).
function M.defs(spec, part)
  local list = {}
  if not spec then return list end
  if part == "box" then
    list[#list + 1] = { key = "box.sig", kind = "choice", addr = M.SIGNAL, byte = 1, labelKey = "rb.sig",
      options = { { "8 ms", 0xFF }, { "20 ms", 0x00 } } }
    do
      list[#list + 1] = { key = "box.imu", kind = "choice", addr = M.IMU, byte = 1, labelKey = "rb.imu",
        options = { { "opt.gyro.off", 0 }, { "opt.gyro.basic", 1 }, { "opt.gyro.adv", 2 } } }
    end
    if spec.power then
      for n = 1, 2 do
        list[#list + 1] = { key = "box.vbec" .. n, kind = "volt", addr = M.POWER, byte = n, min = 50, max = 84,
          labelKey = "rb.vbec", labelParams = { n = n } }
      end
      list[#list + 1] = { key = "box.bat", kind = "choice", addr = M.BATTERY, byte = 1, labelKey = "rb.bat",
        options = { { "rb.bat.bal", 0 }, { "rb.bat.slave", 1 } } }
      list[#list + 1] = { key = "box.slaveV", kind = "volt", addr = M.BATTERY, byte = 2, min = 74, max = 255,
        labelKey = "rb.slaveV" }
    end
    for _, d in ipairs(list) do d.clear = M.CLEAR[d.addr] end
  elseif part == "out" then
    for k = 1, spec.channels do
      list[#list + 1] = { key = "out" .. k, ch = k, kind = "source", addr = M.OUT_BASE + (k - 1) // 3,
        byte = (k - 1) % 3 + 1 }
    end
  elseif part == "fs" then
    for k = 1, spec.channels do
      list[#list + 1] = { key = "fs" .. k, ch = k, kind = "failsafe", addr = M.FS_BASE + k - 1, byte = 0,
        min = M.FS_MIN, max = M.FS_MAX }
    end
  elseif part == "gmem" then
    list[#list + 1] = { key = "gm.cur", kind = "bank", addr = M.GMEM, byte = 1, min = 0, max = M.BANKS - 1 }
    if spec.gmemSwitch then
      list[#list + 1] = { key = "gm.on", kind = "onoff", addr = M.GMEM, byte = 3, min = 0, max = 1 }
    end
    list[#list + 1] = { key = "gm.ch", kind = "channel", addr = M.GMEM, byte = 2, min = 0, max = 23 }
    for i, pos in ipairs({ "-100", "0", "100" }) do
      list[#list + 1] = { key = "gm.at" .. i, pos = pos, kind = "bank", addr = M.GMEM_BANKS, byte = i, min = 0,
        max = M.BANKS - 1 }
    end
  end
  return list
end

-- Distinct registers of a def list, in order.
function M.addrs(defs)
  local seen, list = {}, {}
  for _, d in ipairs(defs) do
    if not seen[d.addr] then
      seen[d.addr] = true
      list[#list + 1] = d.addr
    end
  end
  return list
end

function M.decode(def, data)
  if data == nil then return nil end
  if def.byte == 0 then return (data >> 8) & 0xFFFF end
  return (data >> (8 * (def.byte - 1))) & 0xFF
end

-- New value word; a 16-bit value is written as value * 256 like FrSky's tool (D1 = 0).
function M.encode(def, data, value)
  if def.byte == 0 then return (value & 0xFFFF) << 8 end
  local shift = 8 * (def.byte - 1)
  return ((data or 0) & ~(0xFF << shift) & 0xFFFFFF) | ((value & 0xFF) << shift)
end

-- Gyro memory on/off sits in D3 of 0xFD; the RB25 has no switch and always uses the banks.
function M.gmemOn(spec, data)
  if not spec or not spec.gmemSwitch then return true end
  if data == nil then return false end
  return (data >> 16) & 0xFF == 1
end

function M.copyWord(from, to)
  return 0x81 + (to & 0xFF) * 256 + (from & 0xFF) * 65536
end

-- Bank number 0..15 as text parts: bank n (1-based) or the preset bank.
function M.bankLabel(v)
  if v >= M.BANKS - 1 then return "preset" end
  return "bank", v + 1
end

-- ---------------------------------------------------------------------------------------------------------------
-- Session: finds the box (first frame of the address range), reads the registers one by one, writes queued values.
local S = {}
S.__index = S

M.TIMEOUT = 0.6
M.IDLE_TRIES = 3
M.READ_TRIES = 3     -- a register that never answers is skipped after this many requests (marked unreadable)
M.WRITE_TRIES = 3    -- a written value that does not read back is sent again, then reported as failed
M.CAL_WAIT_S = 15
M.SEARCH_S = 5       -- no frame of the box after this many seconds: the page says "not found" (it keeps listening)    -- calibration step without reply: the page says so (the step itself keeps waiting, as FrSky's)

-- sensor: sport sensor of the range (appId 0xFFFF until the first frame); clock: seconds.
function M.session(sensor, spec, clock)
  return setmetatable({ sensor = sensor, spec = spec, clock = clock or os.clock, data = {}, queue = {}, list = {},
    index = 1, rev = 0, found = false, idleSet = false, writes = 0, expect = {}, tries = {}, failed = {},
    bad = {}, misses = 0, started = (clock or os.clock)() }, S)
end

-- Registers to keep current; reading starts again from the first one.
function S:watch(addrs)
  self.list = addrs or {}
  self.index, self.pending, self.misses = 1, nil, 0
end

function S:value(def) return M.decode(def, self.data[def.addr]) end
function S:word(addr) return self.data[addr] end
function S:known(def) return self.data[def.addr] ~= nil end
function S:busy() return #self.queue > 0 end
function S:complete() return self.index > #self.list end
-- Fields may change only when nothing is queued and every register is read back (FrSky's tool does the same).
function S:ready() return #self.queue == 0 and self.index > #self.list end
function S:unreadable(addr) return self.bad[addr] == true end
-- Registers whose value did not read back after M.WRITE_TRIES writes; cleared by the next successful write.
function S:failedCount()
  local n = 0
  for _ in pairs(self.failed) do n = n + 1 end
  return n
end
function S:searchSlow() return not self.found and self.clock() - self.started > M.SEARCH_S end
function S:calSlow()
  local c = self.cal
  return c ~= nil and c.state == "wait" and c.since ~= nil and self.clock() - c.since > M.CAL_WAIT_S
end

-- Newest word for addr: a queued write wins over the last read, so two quick edits of the same register both stay.
local function base(self, addr)
  for i = #self.queue, 1, -1 do
    local w = self.queue[i]
    if w.addr == addr and not w.cmd then return w.word end
  end
  return self.data[addr]
end

-- Every queued write bumps rev, so the page disables its fields until everything is read back (as FrSky's tool).
function S:set(def, value)
  local old = base(self, def.addr)
  if def.byte ~= 0 and old == nil then return false end
  self.failed[def.addr], self.tries[def.addr] = nil, nil
  -- mask: the bytes this edit owns; only those are compared when the register is read back.
  local mask = def.byte == 0 and 0xFFFF00 or (0xFF << (8 * (def.byte - 1)))
  self.queue[#self.queue + 1] = { addr = def.addr, word = M.encode(def, old, value) & ~(def.clear or 0) & 0xFFFFFF,
    mask = mask }
  self.rev = self.rev + 1
  return true
end

-- Commands (failsafe hold/record, bank copy) are no register contents and never serve as base for set().
function S:command(addr, word)
  self.queue[#self.queue + 1] = { addr = addr, word = word, cmd = true }
  self.rev = self.rev + 1
  return true
end

local function discover(self)
  local s = self.sensor
  if not s.appId or s:appId() ~= 0xFFFF then return true end
  local frame = s.popFrame and s:popFrame()
  if frame == nil then return false end
  s:module(frame:module())
  if s.band then s:band(frame:band()) end
  if s.rx then s:rx(frame:rx()) end
  s:appId(frame:appId())
  return true
end

function S:tick()
  local s = self.sensor
  if not s then return end
  if not self.found then
    if not discover(self) then return end
    self.found = true
    self.rev = self.rev + 1
  end
  if not self.idleSet then
    if s.idle then s:idle() end
    self.idleSet = true
  end
  local now = self.clock()
  if self.pending then
    local v = s:getParameter()
    if v then
      local addr = v & 0xFF
      if addr == self.pending then
        local word = (v >> 8) & 0xFFFFFF
        self.data[addr] = word
        self.bad[addr] = nil
        self:verify(addr, word)
        self.rev = self.rev + 1
        self.pending, self.misses = nil, 0
        self.index = self.index + 1
      end
    elseif now - self.sent > M.TIMEOUT then
      self.pending = nil
      self.misses = self.misses + 1
      if self.misses >= M.READ_TRIES then
        -- A register that never answers must not block every register after it.
        self.bad[self.list[self.index]] = true
        self.misses = 0
        self.index = self.index + 1
        self.rev = self.rev + 1
      end
    end
    return
  end
  -- Calibration step as FrSky's RB35S_Calibration: write the step, ask for 0x60 once, then wait for its answer (no
  -- timeout, no second write; "Start over" on the page ends a step that never answers).
  local c = self.cal
  if c and c.state ~= "done" then
    if c.state == "write" then
      if s:writeParameter(M.CALI, c.step) == true then c.state = "read" end
    elseif c.state == "read" then
      if s:requestParameter(M.CALI) == true then c.state, c.since = "wait", now end
    else
      local v = s:getParameter()
      if v and v & 0xFF == M.CALI then
        c.state = "done"
        self.rev = self.rev + 1
      end
    end
    return
  end
  local w = self.queue[1]
  if w then
    if s:writeParameter(w.addr, w.word) == true then
      table.remove(self.queue, 1)
      self.writes = self.writes + 1
      if not w.cmd then
        -- The next edit of another byte of this register builds on what was just written, not on the old read.
        self.data[w.addr] = w.word
        local e = self.expect[w.addr]
        self.expect[w.addr] = { word = w.word, mask = (w.mask or 0xFFFFFF) | (e and e.mask or 0) }
      end
      self.rev = self.rev + 1
      -- Read everything back, as FrSky's tool does: a command or copy can change other registers.
      self.index = 1
    end
    return
  end
  local addr = self.list[self.index]
  if addr and s:requestParameter(addr) then
    self.pending, self.sent = addr, now
  end
end

-- Compares a read-back register with the value written last: sent again up to M.WRITE_TRIES times, then failed.
function S:verify(addr, word)
  local want = self.expect[addr]
  if want == nil then return end
  if word & want.mask == want.word & want.mask then
    self.expect[addr], self.tries[addr], self.failed[addr] = nil, nil, nil
    return
  end
  -- A newer write of this register is still queued: that one is checked when it is read back.
  for _, w in ipairs(self.queue) do
    if w.addr == addr and not w.cmd then return end
  end
  local n = (self.tries[addr] or 1) + 1
  if n > M.WRITE_TRIES then
    self.expect[addr], self.tries[addr] = nil, nil
    self.failed[addr] = true
    return
  end
  self.tries[addr] = n
  -- Sent again on top of what the box holds now: only the owned bytes are forced.
  self.queue[#self.queue + 1] = { addr = addr, word = (word & ~want.mask | want.word & want.mask) & 0xFFFFFF,
    mask = want.mask }
end

-- Starts one calibration step 0-5; false while the box is not found or a step still runs.
function S:calibrate(step)
  if not self.found or self:calBusy() then return false end
  self.cal = { step = step, state = "write" }
  self.rev = self.rev + 1
  return true
end

function S:calBusy() return self.cal ~= nil and self.cal.state ~= "done" end
function S:calDone() return self.cal ~= nil and self.cal.state == "done" and self.cal.step end

-- FrSky's RB25 tool sends idle(false) three times before it leaves; the RB35 tool once. Three times covers both.
function S:close()
  local s = self.sensor
  if s and s.idle and self.idleSet then
    for _ = 1, M.IDLE_TRIES do s:idle(false) end
  end
  self.idleSet = false
end

return M
