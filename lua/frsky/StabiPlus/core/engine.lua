-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Single request queue towards the receiver: one frame in flight, priorities, retries, verify after write
local M = {}

M.HIGH = 1
M.VISIBLE = 2
M.BACKGROUND = 3
M.TIMEOUT = 1
M.TRIES = 3
M.OFFLINE_AFTER = 3
M.FULL = 0xFFFFFF
M.DEVICE_ADDR = 0xFE
-- Two receivers: a second answer to most of the last DUP_WINDOW requests, or a differing 0xFE within FOREIGN_HOLD s.
M.DUP_WINDOW = 6
M.DUP_MIN = 5
M.FOREIGN_HOLD = 10
M.TWO_RX = "twoRx"
M.REFUSED_MAX = 10

local MAX_FRAMES = 8
local MAX_STEPS = 8

local Engine = {}
Engine.__index = Engine
Engine.HIGH = M.HIGH
Engine.VISIBLE = M.VISIBLE
Engine.BACKGROUND = M.BACKGROUND
Engine.DEVICE_ADDR = M.DEVICE_ADDR

function M.new(link, regs, layout, clock)
  local E = setmetatable({}, Engine)
  E.link = link
  E.regs = regs
  E.layout = layout
  E.clock = clock or os.clock
  E.queue = {}
  E.cur = nil
  E.seq = 0
  E.fails = 0
  E.offline = false
  E.errCount = 0
  E.errAddr = nil
  E.done = 0
  E.total = 0
  E.reads = {}
  E.edits = {}
  E.rmwFor = {}
  E.strays = 0
  E.refused = {}
  E.jobName = nil
  E.jobDone = 0
  E.jobTotal = 0
  E:resetLinkCheck()
  return E
end

function Engine:setLayout(layout)
  self.layout = layout
end

-- Forgets the two-receiver evidence; app.lua calls it when the search starts again (module switch).
function Engine:resetLinkCheck()
  self.dupRing = {}
  self.dupPos = 0
  self.lastAddr, self.lastAt, self.lastDup = nil, nil, false
  self.lastFE = nil
  self.foreignAt = nil
end

function Engine:noteDone(addr)
  self.dupPos = self.dupPos % M.DUP_WINDOW + 1
  self.dupRing[self.dupPos] = false
  self.lastAddr, self.lastAt, self.lastDup = addr, self.clock(), false
end

-- A second receiver answers every request as well, so its frame comes in as a stray right after the matched one.
function Engine:checkStray(addr, word)
  local now = self.clock()
  if addr == M.DEVICE_ADDR and self.lastFE ~= nil and word ~= self.lastFE then self.foreignAt = now end
  if self.lastAddr == addr and not self.lastDup and now - (self.lastAt or now) <= M.TIMEOUT then
    self.lastDup = true
    self.dupRing[self.dupPos] = true
  end
end

function Engine:twoRx()
  if self.foreignAt and self.clock() - self.foreignAt < M.FOREIGN_HOLD then return true end
  local n = 0
  for i = 1, M.DUP_WINDOW do
    if self.dupRing[i] then n = n + 1 end
  end
  return n >= M.DUP_MIN
end

-- Nothing in flight and nothing sendable queued (background reads wait while offline).
function Engine:quiet()
  if self.cur or self.jobName then return false end
  for _, r in ipairs(self.queue) do
    if not (self.offline and r.prio >= M.BACKGROUND) then return false end
  end
  return true
end

-- Pages read write/error/pending marks through this instead of the queue internals
function Engine:addrState(addr)
  local c = self.regs:get(addr)
  local list = self.edits[addr]
  local writing = c.dirty or self.rmwFor[addr] ~= nil or (list ~= nil and #list > 0)
  local err = c.err
  if err == false then err = nil end
  if err ~= nil then err = tostring(err) end
  return { writing = writing and true or false, error = err, pending = (c.pending or self.reads[addr] ~= nil) and true or false }
end

function Engine:keepMask(addr)
  local L = self.layout
  if L and L.keepMask then
    local m = L.keepMask(addr)
    if m then return m end
  end
  return M.FULL
end

local function call(fn, ...)
  if fn then fn(...) end
end

function Engine:idle()
  return self.cur == nil and #self.queue == 0
end

function Engine:push(req, prio)
  if self:idle() then
    self.done = 0
    self.total = 0
  end
  self.seq = self.seq + 1
  req.seq = self.seq
  req.prio = prio or req.prio or M.VISIBLE
  req.timeout = req.timeout or M.TIMEOUT
  req.maxTries = req.maxTries or M.TRIES
  self.queue[#self.queue + 1] = req
  self.total = self.total + 1
  return req
end

function Engine:pick()
  local best, bi = nil, nil
  for i, r in ipairs(self.queue) do
    -- Background work waits while the receiver looks gone, so the link is free for what the user sees
    if not (self.offline and r.prio >= M.BACKGROUND) then
      if best == nil or r.prio < best.prio or (r.prio == best.prio and r.seq < best.seq) then
        best, bi = r, i
      end
    end
  end
  if bi then table.remove(self.queue, bi) end
  return best
end

-- A page wants 50 and more addresses at once: the cells are marked pending directly and rev moves once at the end
-- (every call under 10000 instructions, user rule 30.11.2026). max: at most this many new reads, then the second
-- result is true and the caller asks again later (the link reads one address after the other anyway).
function Engine:want(addrs, prio, max)
  prio = prio or M.VISIBLE
  local n, more = 0, false
  local regs, reads, rmw = self.regs, self.reads, self.rmwFor
  for _, addr in ipairs(addrs) do
    local queued = reads[addr]
    if queued then
      if prio < queued.prio then queued.prio = prio end
    else
      local c = regs:get(addr)
      if not (c.valid or c.dirty or c.err or rmw[addr]) then
        if max and n >= max then
          more = true
          break
        end
        reads[addr] = self:push({ op = "read", addr = addr }, prio)
        c.pending = true
        n = n + 1
      end
    end
  end
  if n > 0 then regs:bump() end
  return n, more
end

function Engine:command(addr, value, opts)
  opts = opts or {}
  return self:push({ op = "write", addr = addr, value = value & M.FULL, timeout = opts.timeout,
    maxTries = opts.maxTries, onDone = opts.onDone, onError = opts.onError }, opts.prio or M.HIGH)
end

-- Queue a byte-level edit; edits on one address merge into a single Read-Modify-Write
-- Refused edits still answer through cb so batch jobs counting callbacks never hang
function Engine:refuse(addr, reason, cb)
  -- Kept for diagnosis only, so the list stays short (the trim widget may be refused on every press).
  if #self.refused >= M.REFUSED_MAX then table.remove(self.refused, 1) end
  self.refused[#self.refused + 1] = { addr = addr, reason = reason }
  call(cb, false, reason)
  return false, reason
end

function Engine:edit(addr, mask, bits, cb, prio)
  local L = self.layout
  -- Only configuration registers may be written as data; command pages go through E:command
  if L and L.isConfig and not L.isConfig(addr) then return self:refuse(addr, "notconfig", cb) end
  -- With two receivers answering, a read-back cannot tell which one took the write
  if self:twoRx() then return self:refuse(addr, M.TWO_RX, cb) end
  if self:keepMask(addr) == 0 then
    print(string.format("StabiPlus: layout keepMask 0 for 0x%X, write refused", addr))
    return self:refuse(addr, "layout", cb)
  end
  local list = self.edits[addr]
  if not list then
    list = {}
    self.edits[addr] = list
  end
  list[#list + 1] = { mask = mask, bits = bits & mask, cb = cb }
  local c = self.regs:get(addr)
  if c.valid then
    self.regs:set(addr, (c.word & ~mask) | (bits & mask), true)
  end
  if not self.rmwFor[addr] then
    self.rmwFor[addr] = self:push({ op = "rmw", addr = addr, cbs = {} }, prio or M.HIGH)
  end
  return true
end

function Engine:set(def, value, cb)
  -- Answered through cb like every refusal, so a batch counting its callbacks never waits for it.
  if def.kind == "cmd" then return self:refuse(def.addr, "cmd", cb) end
  if def.min and value < def.min then value = def.min end
  if def.max and value > def.max then value = def.max end
  local raw = math.floor(value + (def.bias or 0) + 0.5)
  if raw < 0 then raw = 0 end
  if raw > 255 then raw = 255 end
  local shift = 8 * ((def.byte or 1) - 1)
  return self:edit(def.addr, 0xFF << shift, raw << shift, cb)
end

function Engine:setWord(addr, word, cb)
  return self:edit(addr, M.FULL, word, cb)
end

function Engine:beginJob(name, total)
  self.jobName = name
  self.jobDone = 0
  self.jobTotal = total or 0
end

function Engine:jobProgress(done, total)
  self.jobDone = done
  if total then self.jobTotal = total end
end

function Engine:endJob()
  self.jobName = nil
end

function Engine:status()
  local mode = "idle"
  local r = self.cur
  if self.offline then
    mode = "offline"
  elseif self.jobName then
    mode = "job"
  elseif r and (r.op == "rmw" or r.op == "write") then
    mode = "write"
  elseif r or #self.queue > 0 then
    mode = "read"
  end
  local done, total = self.done, self.total
  if self.jobName then done, total = self.jobDone, self.jobTotal end
  return { mode = mode, done = done, total = total, errAddr = self.errAddr, errCount = self.errCount,
    twoRx = self:twoRx() }
end

function Engine:begin(r, now)
  r.tries = 0
  r.state = "send"
  r.deadline = now + r.timeout
  if r.op == "rmw" then
    if self.regs:get(r.addr).valid then r.phase = "write" else r.phase = "base" end
  end
end

function Engine:compose(r)
  local addr = r.addr
  local word = self.regs:get(addr).word
  for _, e in ipairs(self.edits[addr] or {}) do
    word = (word & ~e.mask) | e.bits
    r.cbs[#r.cbs + 1] = e.cb
  end
  self.edits[addr] = nil
  if self.rmwFor[addr] == r then self.rmwFor[addr] = nil end
  r.target = word & self:keepMask(addr) & M.FULL
  self.regs:set(addr, r.target, true)
end

function Engine:send(r, now)
  local link = self.link
  -- Commands and edits queued before the second receiver showed up are stopped here
  if (r.op == "write" or (r.op == "rmw" and r.phase == "write")) and self:twoRx() then
    self:fail(r, M.TWO_RX)
    return true
  end
  if r.op == "write" then
    if not link:write(r.addr, r.value) then return false end
    self:finish(r, nil)
    return true
  end
  if r.op == "rmw" and r.phase == "write" then
    if not r.target then self:compose(r) end
    if not link:write(r.addr, r.target) then return false end
    r.lastWord = nil
    r.phase = "verify"
    r.state = "send"
    r.deadline = now + r.timeout
    return true
  end
  if not link:request(r.req or r.addr) then return false end
  r.state = "wait"
  r.deadline = now + r.timeout
  return true
end

function Engine:onFrame(addr, word)
  local r = self.cur
  if not (r and r.state == "wait" and r.addr == addr and (r.match == nil or r.match(word))) then
    self.strays = self.strays + 1
    self:checkStray(addr, word)
    return
  end
  if addr == M.DEVICE_ADDR then self.lastFE = word end
  if r.op ~= "rmw" then
    self:finish(r, word)
    return
  end
  if r.phase == "base" then
    local now = self.clock()
    self.regs:set(r.addr, word, false)
    r.phase = "write"
    -- The write gets its own tries: a base read that needed two must not leave the write a single one.
    r.tries = 0
    r.state = "send"
    r.deadline = now + r.timeout
    return
  end
  local km = self:keepMask(r.addr)
  if (word & km) == (r.target & km) then
    self:finish(r, word)
    return
  end
  -- A late frame from an older request can carry the pre-write value, so keep waiting until the deadline
  r.lastWord = word
end

function Engine:onTimeout(r, now)
  r.tries = r.tries + 1
  if r.tries >= r.maxTries then
    if r.lastWord ~= nil then self:fail(r, "verify") else self:fail(r, "timeout") end
    return
  end
  r.state = "send"
  r.deadline = now + r.timeout
  -- A lost verify frame says nothing about the write, so write again before reading back
  if r.op == "rmw" and r.phase == "verify" then r.phase = "write" end
end

function Engine:applyPending(addr, word)
  local list = self.edits[addr]
  if list and #list > 0 then
    for _, e in ipairs(list) do word = (word & ~e.mask) | e.bits end
    self.regs:set(addr, word, true)
  else
    self.regs:set(addr, word, false)
  end
end

function Engine:finish(r, word)
  if self.cur == r then self.cur = nil end
  self.done = self.done + 1
  if r.op ~= "poll" then
    self.fails = 0
    self.offline = false
  end
  if word ~= nil then self:noteDone(r.addr) end
  if r.op == "read" then
    if self.reads[r.addr] == r then self.reads[r.addr] = nil end
    self.regs:absorb(r.addr, word)
    self.regs:mark(r.addr, { pending = false })
    call(r.onDone, word)
  elseif r.op == "rmw" then
    self:applyPending(r.addr, word)
    for _, cb in ipairs(r.cbs) do call(cb, true, word) end
  else
    call(r.onDone, word)
  end
end

function Engine:fail(r, reason)
  if self.cur == r then self.cur = nil end
  self.done = self.done + 1
  self.errCount = self.errCount + 1
  self.errAddr = r.addr
  -- Status polls may legitimately stay silent (delayed calibration replies), they do not mark the receiver offline
  -- A write stopped for two receivers says nothing about the link either
  if r.op ~= "poll" and reason ~= M.TWO_RX then
    self.fails = self.fails + 1
    if self.fails >= M.OFFLINE_AFTER then self.offline = true end
  end
  if r.op == "read" then
    if self.reads[r.addr] == r then self.reads[r.addr] = nil end
    local c = self.regs:get(r.addr)
    self.regs:mark(r.addr, { pending = false, err = reason,
      misses = reason == "timeout" and (c.misses or 0) + 1 or c.misses })
    call(r.onError, reason)
  elseif r.op == "rmw" then
    -- Failed before compose (base read timed out, second receiver): the queued edits still hold their callbacks
    if not r.target then
      for _, e in ipairs(self.edits[r.addr] or {}) do r.cbs[#r.cbs + 1] = e.cb end
      self.edits[r.addr] = nil
      if self.rmwFor[r.addr] == r then self.rmwFor[r.addr] = nil end
    end
    if r.lastWord ~= nil and reason == "verify" then
      self:applyPending(r.addr, r.lastWord)
    else
      self.regs:invalidate({ r.addr })
    end
    self.regs:mark(r.addr, { err = reason })
    for _, cb in ipairs(r.cbs) do call(cb, false, reason) end
  else
    call(r.onError, reason)
  end
end

function Engine:tick()
  local now = self.clock()
  for _ = 1, MAX_FRAMES do
    local v = self.link:poll()
    if v == nil then break end
    -- A value without an integer form made every tick throw ("number has no integer representation")
    v = math.tointeger(v)
    if v then self:onFrame(v & 0xFF, (v >> 8) & M.FULL) end
  end
  for _ = 1, MAX_STEPS do
    local r = self.cur
    if not r then
      r = self:pick()
      if not r then return end
      self.cur = r
      self:begin(r, now)
    end
    if r.state == "send" then
      if not self:send(r, now) then
        if now >= r.deadline then self:onTimeout(r, now) else return end
      elseif r.state == "wait" then
        return
      end
    elseif now >= r.deadline then
      self:onTimeout(r, now)
    else
      return
    end
  end
end

function Engine:clear(reason)
  reason = reason or "cleared"
  local list = {}
  if self.cur then list[#list + 1] = self.cur end
  for _, r in ipairs(self.queue) do list[#list + 1] = r end
  local orphan = {}
  for addr, edits in pairs(self.edits) do
    for _, e in ipairs(edits) do orphan[#orphan + 1] = e.cb end
    self.regs:invalidate({ addr })
  end
  self.cur = nil
  self.queue = {}
  self.reads = {}
  self.edits = {}
  self.rmwFor = {}
  self.jobName = nil
  self.done = 0
  self.total = 0
  -- Jobs read this flag so they stop instead of retrying into the fresh queue
  self.clearing = reason
  for _, r in ipairs(list) do
    if r.op == "read" or r.op == "rmw" then self.regs:mark(r.addr, { pending = false }) end
    if r.op == "rmw" then
      if r.target then self.regs:invalidate({ r.addr }) end
      for _, cb in ipairs(r.cbs) do call(cb, false, reason) end
    else
      call(r.onError, reason)
    end
  end
  for _, cb in ipairs(orphan) do call(cb, false, reason) end
  self.clearing = nil
end

function Engine:retry()
  self.offline = false
  self.fails = 0
  self.errCount = 0
  self.errAddr = nil
  self.regs:clearErr()
end

return M
