-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Multi-step receiver operations built on the engine queue; every job reports once through cb(result)
local M = {}

M.PRECALI_PAGE = { [1] = 0xB9, [2] = 0xD3 }
M.PRECALI_IDLE = 16
M.PRECALI_MAX = 120
M.PRECALI_FRAME = 2
M.CALI6_ADDR = 0xB2
M.CALI6_TIMEOUT = 3
M.CALI6_TRIES = 5
M.SLOTS = 19
M.PRECALI_STEPS = 3
-- Slots 0, 2, 3 belong to the servo plan; directions (4, 5) differ when outer servos are mounted mirrored
M.COPY_SLOTS = { 1, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }

local function newRun(E, name, cb)
  local run = { finished = false }
  E:beginJob(name)
  function run.done(res)
    if run.finished then return end
    run.finished = true
    if E.jobName == name then E:endJob() end
    cb(res)
  end
  function run.cancel() run.cancelled = true end
  return run
end

-- Invalidates and re-reads addrs so the job works on what the receiver holds now
local function readAll(E, addrs, cb)
  local left, failed = #addrs, {}
  if left == 0 then
    cb(failed)
    return
  end
  E.regs:invalidate(addrs)
  for _, addr in ipairs(addrs) do
    local req = E:push({ op = "read", addr = addr,
      onDone = function()
        left = left - 1
        if left == 0 then cb(failed) end
      end,
      onError = function(reason)
        failed[#failed + 1] = { addr = addr, reason = reason }
        left = left - 1
        if left == 0 then cb(failed) end
      end }, E.HIGH)
    -- Registered like E:want reads so the page's want() does not queue the same address again
    E.reads[addr] = req
    E.regs:mark(addr, { pending = true })
  end
end
M.readAll = readAll

function M.precali(E, group, step, cb)
  local page = M.PRECALI_PAGE[group]
  local clock = E.clock
  local run = newRun(E, "precali", cb)
  -- The receiver reports no percentage, so the header counts the three calibration steps
  E:jobProgress(step - 1, M.PRECALI_STEPS)
  local t0 = clock()
  local lastRunning = t0
  local start, status

  local function stopped()
    if run.finished then return true end
    if run.cancelled then
      run.done({ ok = false, reason = "cancelled" })
      return true
    end
    local now = clock()
    if now - lastRunning > M.PRECALI_IDLE or now - t0 > M.PRECALI_MAX then
      run.done({ ok = false, reason = "timeout" })
      return true
    end
    return false
  end

  local function onError(retry)
    return function(reason)
      if E.clearing then
        run.done({ ok = false, reason = E.clearing })
      elseif not stopped() then
        retry()
      end
    end
  end

  start = function()
    if stopped() then return end
    E:command(page, step | (1 << 8), { onDone = function() status() end, onError = onError(function() start() end) })
  end

  status = function()
    if stopped() then return end
    E:push({ op = "poll", addr = page, req = page | (step << 8), timeout = M.PRECALI_FRAME, maxTries = 1,
      match = function(w) return (w & 0xFF) == step end,
      onDone = function(w)
        local st = (w >> 8) & 0xFF
        if st == 2 then
          E:jobProgress(step, M.PRECALI_STEPS)
          run.done({ ok = true, group = group, step = step })
          return
        end
        if st == 1 then lastRunning = clock() end
        if stopped() then return end
        if st == 1 then status() else start() end
      end,
      onError = onError(function() status() end) }, E.HIGH)
  end

  start()
  return run
end

-- addr: the receiver's 6-axis command page, 0xB2 on SR receivers (default), 0x9D on classic devices.
function M.cali6(E, step, cb, addr)
  addr = addr or M.CALI6_ADDR
  local run = newRun(E, "cali6", cb)
  local tries = 0
  local attempt

  local function onError(reason)
    if E.clearing then
      run.done({ ok = false, reason = E.clearing })
    else
      attempt()
    end
  end

  attempt = function()
    if run.finished then return end
    if run.cancelled then
      run.done({ ok = false, reason = "cancelled" })
      return
    end
    tries = tries + 1
    if tries > M.CALI6_TRIES then
      run.done({ ok = false, reason = "timeout", step = step })
      return
    end
    E:jobProgress(tries - 1, M.CALI6_TRIES)
    E:command(addr, step, {
      onDone = function()
        E:push({ op = "poll", addr = addr, timeout = M.CALI6_TIMEOUT, maxTries = 1,
          onDone = function() run.done({ ok = true, step = step, tries = tries }) end,
          onError = onError }, E.HIGH)
      end,
      onError = onError })
  end

  attempt()
  return run
end

local function groupDefs(layout, group)
  local out = {}
  for _, def in ipairs(layout.list or {}) do
    if def.group == group and def.kind ~= "cmd" then out[#out + 1] = def end
  end
  return out
end

function M.reset(E, layout, group, cb)
  local run = newRun(E, "reset", cb)
  local a0 = layout.slotAddr(group, 0)
  local addrs = layout.groupAddrs(group)
  E:push({ op = "read", addr = a0,
    onError = function(reason) run.done({ ok = false, reason = reason }) end,
    onDone = function(w)
      -- Only the on/off byte goes back: D2 is the self-test command and must never be written as read
      E:command(a0, (w & 0x0000FF) | (0x81 << 16), {
        onError = function(reason) run.done({ ok = false, reason = reason }) end,
        onDone = function()
          -- The receiver may still be resetting at the first read-back: a mismatch is read once more before it counts.
          local function check(again)
            readAll(E, addrs, function(failed)
              if #failed > 0 then
                run.done({ ok = false, reason = "timeout", failed = failed })
                return
              end
              local mismatch = {}
              for _, def in ipairs(groupDefs(layout, group)) do
                if def.default ~= nil then
                  local raw = E.regs:byte(def.addr, def.byte or 1)
                  if raw == nil or raw - (def.bias or 0) ~= def.default then mismatch[#mismatch + 1] = def.key end
                end
              end
              if #mismatch > 0 and again and not E.clearing then
                check(false)
              elseif #mismatch > 0 then
                run.done({ ok = false, reason = "verify", mismatch = mismatch })
              else
                run.done({ ok = true })
              end
            end)
          end
          check(true)
        end })
    end }, E.HIGH)
  return run
end

function M.copyGroup(E, layout, from, to, cb)
  local run = newRun(E, "copy", cb)
  local src = {}
  for i, s in ipairs(M.COPY_SLOTS) do src[i] = layout.slotAddr(from, s) end
  readAll(E, src, function(failed)
    if #failed > 0 then
      run.done({ ok = false, reason = "timeout", failed = failed })
      return
    end
    local left, errors, total = #M.COPY_SLOTS, {}, #M.COPY_SLOTS
    E:jobProgress(0, total)
    for i, s in ipairs(M.COPY_SLOTS) do
      local dst = layout.slotAddr(to, s)
      E:setWord(dst, E.regs:word(src[i]), function(ok, info)
        if not ok then errors[#errors + 1] = { addr = dst, reason = info } end
        left = left - 1
        E:jobProgress(total - left, total)
        if left == 0 then run.done({ ok = #errors == 0, errors = errors }) end
      end)
    end
  end)
  return run
end

-- Register values come only from plan.toRegisters so the plan rules live in one place
function M.applyPlan(E, layout, result, cb, opts)
  local planLib = (opts and opts.plan) or use("core/plan.lua")
  local defs = layout.defs or {}
  local sets, missing = {}, {}
  for _, w in ipairs(planLib.toRegisters(result, layout)) do
    local def = defs[w.key]
    if def == nil then
      missing[#missing + 1] = w.key
    else
      sets[#sets + 1] = { def = def, value = w.value }
    end
  end
  if #missing > 0 or #sets == 0 then
    -- Refuse before the first write so a layout mismatch never leaves a half-applied plan
    cb({ ok = false, reason = "layout", missing = missing })
    return nil
  end
  -- Switching a group off goes first, switching it on last: a write cut short never leaves stabilization on with
  -- half the channel functions of the new plan.
  local first, middle, last = {}, {}, {}
  for _, item in ipairs(sets) do
    local isStab = item.def.key and item.def.key:match("^g%d+%.stab$")
    if isStab and item.value == 0 then first[#first + 1] = item
    elseif isStab then last[#last + 1] = item
    else middle[#middle + 1] = item end
  end
  local ordered = {}
  for _, list in ipairs({ first, middle, last }) do
    for _, item in ipairs(list) do ordered[#ordered + 1] = item end
  end
  local run = newRun(E, "plan", cb)
  local left, errors, total, ok = #ordered, {}, #ordered, 0
  E:jobProgress(0, total)
  for _, item in ipairs(ordered) do
    E:set(item.def, item.value, function(good, info)
      if good then
        ok = ok + 1
      else
        errors[#errors + 1] = { key = item.def.key, reason = info }
        -- The receiver stopped answering: the rest is dropped at once instead of 3 tries per value.
        if info == "timeout" and not run.stopping and not E.clearing then
          run.stopping = true
          E:clear("offline")
        end
      end
      left = left - 1
      E:jobProgress(total - left, total)
      if left == 0 then run.done({ ok = #errors == 0, errors = errors, written = ok, total = total }) end
    end)
  end
  return run
end

return M
