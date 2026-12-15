-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Auto-Level-Trimm widget: steps the receiver's auto-level offsets (slot 10) from touch buttons or trim/switch sources.
local M = {}

local shared = use("widget/shared.lua")
local i18n = use("ui/i18n.lua")

M.LIMIT = 20
M.STEP_MAX = 5
M.POLL_DT = 5
-- A gap between two wakeups this long counts as a pause (start value taken again)
M.GAP_S = 2
M.RETRY_DT = 3
M.MODE_DT = 0.1
-- A switch or pot resting on a band edge flipped the mode every sample (a rebuild each time); a new mode counts once
-- it held this long. Leaving Auto-Level counts at once, so no step is written outside it.
M.MODE_HOLD = 0.3
M.SRC_DT = 0.25
M.HOLD_S = 1.0
M.SLOP = 10
M.BACKLIGHT_DT = 1
-- Review E: the backlight stayed on for good; only this long after the widget was shown or used
M.BACKLIGHT_KEEP_S = 60
M.LOCALE_DT = 1
M.FULL_SCALE = 1024
M.OFS_SLOT = 10

-- Measured 26.1.2 (probe): TOUCH_* are nil on the X14 (no touch); numbers kept for radios that lack a constant.
local T_START, T_END, T_MOVE, T_LONG = 16640, 16641, 16642, 16643
local ROT_LEFT, ROT_RIGHT, ENTER_LONG = 4099, 4100, 129

-- Modules only (no instance data), loaded one per wakeup so create stays cheap; no tool module (layout, radio).
local LIBS = {
  { "addr", "core/addr.lua" }, { "regs", "core/regs.lua" }, { "link", "core/link.lua" },
  { "engine", "core/engine.lua" }, { "device", "core/device.lua" },
  { "fmode", "core/fmode.lua" }, { "view", "widget/trimview.lua" },
}
local lib = {}
M.lib = lib

-- Register defs of the four offsets and the engine's address rules; numbers only, built once.
local DEFS, MINI, ADDR = nil, nil, nil
local function buildDefs()
  local A = lib.addr
  DEFS = {}
  for g = 1, 2 do
    local a = A.slotAddr(g, M.OFS_SLOT)
    DEFS[g] = {
      ail = { kind = "num", addr = a, byte = 1, bias = 0x80, min = -M.LIMIT, max = M.LIMIT },
      ele = { kind = "num", addr = a, byte = 2, bias = 0x80, min = -M.LIMIT, max = M.LIMIT },
    }
  end
  ADDR = { quick = A.slotAddr(1, 1), ofs1 = DEFS[1].ail.addr, g2on = A.slotAddr(2, 0), ofs2 = DEFS[2].ail.addr }
  MINI = { keepMask = A.keepMask, isConfig = A.isConfig }
end

-- Supported receivers (family -> ids) of core/products.lua, every one with group 2; the full product table (names,
-- pins, calibration pictures) is tool data. test_widget_trim checks that both lists agree.
M.RX = { [2] = { 36, 37, 38, 39, 50, 58, 59, 64, 68, 76, 79, 80, 81, 82 }, [3] = { 22, 23 } }
local RXP = {
  find = function(family, id)
    for _, x in ipairs(M.RX[family] or {}) do
      if x == id then return { family = family, id = id } end
    end
    return nil
  end,
  caps = function() return { g2 = true } end,
}
M.RXP = RXP

local function loadNext()
  for _, e in ipairs(LIBS) do
    if lib[e[1]] == nil then
      lib[e[1]] = use(e[2])
      if e[1] == "addr" then buildDefs() end
      return false
    end
  end
  return true
end
M.loadNext = loadNext

local function clock() return os.clock() end

function M.hasTouch()
  return TOUCH_START ~= nil
end

local function bump(w) w.rev = w.rev + 1 end

local function invalidate()
  if lcd and lcd.invalidate then lcd.invalidate() end
end

local function call(fn, ...)
  if fn == nil then return false end
  local ok, v = pcall(fn, ...)
  if ok then return true, v end
  return false
end

local function defaults(touch)
  return { srcAil = nil, srcEle = nil, revAil = false, revEle = false, step = 1, touch = touch, tone = true,
    haptic = true, module = 0 }
end
M.defaults = defaults

local function newAxis(key)
  return { key = key, value = nil, g2 = nil, start = nil, phase = "ok", pend = nil, readBack = nil, wrote = false }
end

local function locale()
  if system and system.getLocale then
    local ok, l = pcall(system.getLocale)
    if ok and type(l) == "string" then return l end
  end
  return "en"
end

function M.create()
  local touch = M.hasTouch()
  local w = { cfg = defaults(touch), hasTouch = touch, sel = "ail", conn = "init", rev = 1, viewRev = 0, cfgRev = 1,
    ax = { ail = newAxis("ail"), ele = newAxis("ele") }, src = { ail = {}, ele = {} }, chSrc = {}, chMiss = {},
    pollAt = 0, retryAt = 0, modeAt = 0, blAt = 0, locAt = 0, lastSrcStep = -math.huge, run = 0, visible = false,
    fit = {}, cuts = 0, fitScale = 1 }
  w.locale = locale()
  w.tr = i18n.load(w.locale)
  return w
end

---------------------------------------------------------------------------------------------------------------------
-- Receiver

local function setLost(w)
  w.conn = w.dev and "lost" or "none"
  w.retryAt = clock() + M.RETRY_DT
  w.reading, w.detecting = false, false
  bump(w)
end

local function decode(def, word)
  if word == nil then return nil end
  return lib.addr.decode(def, word)
end

local function applyRegs(w)
  local R = w.regs
  w.quickRaw = R:byte(ADDR.quick, 1)
  w.g2On = w.g2cap and R:byte(ADDR.g2on, 1) == 1 or false
  local busyAxis = w.busy and w.busy.axis
  for _, key in ipairs({ "ail", "ele" }) do
    local ax = w.ax[key]
    local v = decode(DEFS[1][key], R:word(ADDR.ofs1))
    if key ~= busyAxis and v ~= nil then ax.value = v end
    ax.g2 = w.g2cap and decode(DEFS[2][key], R:word(ADDR.ofs2)) or nil
    -- Review E: groups found equal stay linked; after a step that reached only G1 the next one pulls G2 along again
    if ax.start == nil then ax.wasLinked = ax.g2 ~= nil and ax.g2 == ax.value end
    if ax.start == nil then ax.start = ax.value end
  end
end

local function readDone(w, run, err)
  if run ~= w.run or not w.reading then return end
  w.reading = w.reading - 1
  if err then w.readFail = err end
  if w.reading > 0 then return end
  w.reading = false
  if w.readFail then
    setLost(w)
    return
  end
  local before = M.regSig(w)
  applyRegs(w)
  w.pollAt = clock() + M.POLL_DT
  -- A poll that changed nothing rebuilds nothing (the view model is compiled per change).
  if w.conn == "ok" and M.regSig(w) == before then return end
  if w.conn ~= "ok" then
    w.conn = "ok"
    if not w.foot then w.foot = { key = "read" } end
  end
  bump(w)
end

function M.regSig(w)
  local a, e = w.ax.ail, w.ax.ele
  return string.format("%s %s %s %s %s %s %s %s", w.quickRaw, w.g2On, a.value, a.g2, a.start, e.value, e.g2, e.start)
end

local function readAll(w)
  local E = w.engine
  local addrs = { ADDR.quick, ADDR.ofs1 }
  if w.g2cap then
    addrs[3] = ADDR.g2on
    addrs[4] = ADDR.ofs2
  end
  w.run = w.run + 1
  local run = w.run
  w.reading, w.readFail = #addrs, nil
  w.regs:invalidate(addrs)
  for _, a in ipairs(addrs) do
    E:push({ op = "read", addr = a,
      onDone = function() readDone(w, run, nil) end,
      onError = function(reason) readDone(w, run, reason or "error") end }, E.VISIBLE)
  end
end

local function resetStarts(w)
  for _, key in ipairs({ "ail", "ele" }) do
    local ax = w.ax[key]
    ax.start, ax.value, ax.g2, ax.phase, ax.pend, ax.wrote = nil, nil, nil, "ok", nil, false
  end
  w.foot = nil
end

local function onDetected(w, res)
  w.detecting = false
  -- Classic devices (RB-30/40, SxR) have other registers at 0xA6/0xAF/0xC0: the widget must never write there
  if res.ok and res.caps and res.caps.classic then res = { ok = false, reason = "unsupported" } end
  if res.ok then
    if w.dev and (w.dev.family ~= res.family or w.dev.id ~= res.id) then resetStarts(w) end
    w.dev = { family = res.family, id = res.id }
    w.g2cap = res.caps and res.caps.g2 == true or false
    readAll(w)
    return
  end
  if res.reason == "unsupported" or res.reason == "fw" then
    w.conn = "unsupported"
    w.retryAt = clock() + M.RETRY_DT
    bump(w)
    return
  end
  setLost(w)
end

local function startDetect(w)
  local E = w.engine
  w.run = w.run + 1
  local run = w.run
  w.detecting = true
  E:retry()
  lib.device.detect(E, RXP, function(res)
    if run ~= w.run then return end
    onDetected(w, res)
  end)
end

local function ensureEngine(w)
  if w.engine then return end
  w.link = lib.link.new({ module = w.cfg.module })
  if w.link.setModule then w.link:setModule(w.cfg.module or 0) end
  w.linkModule = w.cfg.module
  w.regs = lib.regs.new({ isConfig = lib.addr.isConfig })
  w.engine = lib.engine.new(w.link, w.regs, MINI, clock)
end

-- Tool open (or another instance talking): drop everything in flight, read again when allowed.
-- Review E: "Zurück auf Start" kept the value of the first read; after the tool (or a pause) changed the receiver it
-- undid that change unasked. The start is taken again from the next read.
local function forgetStart(w)
  for _, ax in pairs(w.ax) do ax.start = nil end
  w.pollAt = 0
end

local function pause(w, why)
  if w.conn == "paused" and w.pauseWhy == why then return end
  w.pauseWhy = why
  if w.conn ~= "paused" then
    forgetStart(w)
    w.conn = "paused"
    w.run = w.run + 1
    w.reading, w.detecting, w.queued = false, false, nil
    if w.engine then w.engine:clear("paused") end
  end
  bump(w)
end

local function connect(w, now, vis)
  local E = w.engine
  if w.conn == "init" or w.conn == "paused" then
    w.conn = "search"
    bump(w)
    startDetect(w)
    return
  end
  if w.detecting or w.reading or w.busy then return end
  if w.conn == "ok" then
    if E.offline then
      setLost(w)
    elseif vis and now >= w.pollAt and E:quiet() then
      readAll(w)
    end
  elseif vis and now >= w.retryAt and E:quiet() then
    startDetect(w)
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Steps

local TONES = { up = { 1600, 60 }, down = { 900, 60 }, limit = { 2400, 150 }, error = { 300, 300 } }

local function feedback(w, kind)
  local t = TONES[kind]
  if w.cfg.tone and t and system then call(system.playTone, t[1], t[2], 0) end
  if w.cfg.haptic and (kind == "up" or kind == "down") and system then call(system.playHaptic, 30, 0) end
end

function M.active(w)
  return w.mode == "level"
end

local function finishWrite(w, B)
  w.busy = nil
  local ax = w.ax[B.axis]
  ax.pend = nil
  -- Cleared by a pause: nothing was confirmed or refused, the next read shows the receiver's value.
  if B.fail == "paused" or B.fail == "cleared" then
    ax.phase = "ok"
    bump(w)
    return
  end
  if not B.fail then
    ax.value, ax.wrote = B.target, true
    if B.linked then ax.g2 = B.target end
    if math.abs(B.target) >= M.LIMIT then
      ax.phase = "limit"
      w.foot = { key = "limit", axis = B.axis, value = B.target }
    else
      ax.phase = "ok"
      w.foot = { key = "written", axis = B.axis, value = B.target, linked = B.linked }
    end
    feedback(w, B.dir > 0 and "up" or "down")
  else
    ax.phase = "err"
    if B.read1 ~= nil then ax.value = B.read1 end
    if B.read2 ~= nil then ax.g2 = B.read2 end
    -- Name the group whose read-back failed; with G1 fine and G2 not, G1's value alone says nothing.
    local g = (B.fail1 or not B.linked) and 1 or 2
    ax.failTarget = B.target
    ax.readBack = B["read" .. g]
    w.foot = { key = "err", axis = B.axis, value = ax.readBack, target = B.target, group = g }
    feedback(w, "error")
    w.pollAt = 0
    if B.fail == "timeout" then setLost(w) end
  end
  bump(w)
end

local function writeDone(w, B, g, ok, x)
  if w.busy ~= B then return end
  B.left = B.left - 1
  local def = DEFS[g][B.axis]
  if ok then
    local v = decode(def, x)
    B["read" .. g] = v
    if v ~= B.target then
      B.fail = B.fail or "verify"
      B["fail" .. g] = true
    end
  else
    B.fail = B.fail or tostring(x or "error")
    B["fail" .. g] = true
    B["read" .. g] = decode(def, w.regs:word(def.addr))
  end
  if B.left > 0 then return end
  finishWrite(w, B)
end

local function write(w, key, target, dir)
  local ax = w.ax[key]
  local linked = (w.g2cap and w.g2On and ax.g2 ~= nil and (ax.g2 == ax.value or ax.wasLinked)) and true or false
  local B = { axis = key, target = target, dir = dir, linked = linked, left = linked and 2 or 1 }
  w.busy = B
  ax.phase, ax.pend = "busy", target
  w.foot = { key = "busy", axis = key, value = target, linked = linked }
  bump(w)
  local E = w.engine
  E:set(DEFS[1][key], target, function(ok, x) writeDone(w, B, 1, ok, x) end)
  if linked then
    if B.fail then
      writeDone(w, B, 2, false, B.fail)
    else
      E:set(DEFS[2][key], target, function(ok, x) writeDone(w, B, 2, ok, x) end)
    end
  end
end

local function ready(w, key)
  return M.active(w) and w.conn == "ok" and w.ax[key].value ~= nil
end

-- dir +1/-1 as pressed; the per-axis reverse setting and step size apply here.
function M.step(w, key, dir)
  w.lastInput = clock()
  if w.busy or w.reading or w.detecting then
    if M.active(w) and w.conn == "ok" then w.queued = { axis = key, dir = dir } end
    return false
  end
  if not M.active(w) then
    w.foot = { key = "idle" }
    bump(w)
    return false
  end
  if not ready(w, key) then return false end
  local ax = w.ax[key]
  w.sel = key
  local rev = w.cfg[key == "ail" and "revAil" or "revEle"] == true and -1 or 1
  local d = dir * rev * math.max(1, math.min(M.STEP_MAX, math.floor(w.cfg.step or 1)))
  -- Review E: a receiver value beyond the limit (set elsewhere) was clamped first, so "+" at +30 wrote +20; a step
  -- further out is refused, one towards the range moves by the step (the engine keeps it inside the layout range)
  local target = ax.value + d
  if (d > 0 and ax.value >= M.LIMIT) or (d < 0 and ax.value <= -M.LIMIT) then
    target = ax.value
  elseif math.abs(ax.value) <= M.LIMIT then
    target = math.max(-M.LIMIT, math.min(M.LIMIT, target))
  end
  if target == ax.value then
    ax.phase = "limit"
    w.foot = { key = "limit", axis = key, value = ax.value }
    feedback(w, "limit")
    bump(w)
    return false
  end
  write(w, key, target, d)
  return true
end

function M.revert(w)
  local key = w.sel
  local ax = w.ax[key]
  if w.busy or w.reading or w.detecting or not ready(w, key) or ax.start == nil then return false end
  if ax.value == ax.start then
    w.foot = { key = "atStart", axis = key }
    bump(w)
    return false
  end
  write(w, key, ax.start, ax.start > ax.value and 1 or -1)
  return true
end

function M.select(w, key)
  if w.sel == key or w.busy then return end
  w.sel = key
  bump(w)
end

---------------------------------------------------------------------------------------------------------------------
-- Inputs

-- A miss is asked again after SOURCE_RETRY_S: one nil kept for good left the widget on "no mode" (review F).
M.SOURCE_RETRY_S = 2

local function chValue(w, i)
  local s = w.chSrc[i]
  if not s then
    local now = clock()
    if s == false and now - (w.chMiss[i] or 0) < M.SOURCE_RETRY_S then return nil end
    s = false
    if system and system.getSource and CATEGORY_CHANNEL ~= nil then
      local ok, src = pcall(system.getSource, { category = CATEGORY_CHANNEL, member = i - 1,
        options = OPTION_CHANNEL_OUTPUT })
      if ok and src then s = src end
    end
    w.chSrc[i] = s
    if not s then w.chMiss[i] = now end
  end
  if not s then return nil end
  local ok, v = pcall(s.value, s)
  if ok then return tonumber(v) end
  return nil
end

local function updateMode(w, now)
  if now < w.modeAt then return end
  w.modeAt = now + M.MODE_DT
  local v14 = chValue(w, 14)
  local m = nil
  if v14 ~= nil then
    local quick = w.quickRaw == nil or w.quickRaw == 1
    m = lib.fmode.flightMode(v14, chValue(w, 15) or 0, quick, M.FULL_SCALE)
  end
  if m == w.mode then
    w.modeNext = nil
    return
  end
  if w.mode ~= "level" then
    if w.modeNext ~= m then
      w.modeNext, w.modeSince = m, now
      return
    end
    if now - w.modeSince < M.MODE_HOLD then return end
  end
  w.modeNext = nil
  w.mode = m
  if m ~= "level" then w.queued = nil end
  -- A note about a press in the old mode ("not active") must not outlive the mode.
  w.foot = nil
  bump(w)
end

-- "trim": every change is one step in its direction. "switch" (any other source): only the move away from the centre
-- counts, measured against the largest value seen so far, so the source's scale (+-100 or +-1024) does not matter.
local function sourceKind(src)
  if CATEGORY_TRIM == nil or type(src.category) ~= "function" then return "trim" end
  local ok, c = pcall(src.category, src)
  if ok and c == CATEGORY_TRIM then return "trim" end
  if ok and c ~= nil then return "switch" end
  return "trim"
end
M.sourceKind = sourceKind

local function sourceStep(w, key, now, allow)
  local src = w.cfg[key == "ail" and "srcAil" or "srcEle"]
  local s = w.src[key]
  if not src then
    s.last, s.zone, s.kind, s.max = nil, nil, nil, nil
    return
  end
  local ok, v = pcall(src.value, src)
  if not ok or type(v) ~= "number" then return end
  s.kind = s.kind or sourceKind(src)
  local last = s.last
  s.last = v
  local dir = 0
  if s.kind == "trim" then
    if last ~= nil and v ~= last then dir = v > last and 1 or -1 end
  else
    local m = math.max(s.max or 0, math.abs(v))
    s.max = m
    local thr = m * 0.5
    local z = (m > 0 and v > thr and 1) or (m > 0 and v < -thr and -1) or 0
    if s.zone ~= nil and z ~= s.zone and z ~= 0 then dir = z end
    s.zone = z
  end
  if dir == 0 or not allow then return end
  if now - w.lastSrcStep < M.SRC_DT then return end
  w.lastSrcStep = now
  M.step(w, key, dir)
end

local function swiping()
  if lcd and lcd.isSwiping then
    local ok, v = pcall(lcd.isSwiping)
    return ok and v == true
  end
  return false
end

local function isVisible()
  if lcd and lcd.isVisible then
    local ok, v = pcall(lcd.isVisible)
    if ok then return v ~= false end
  end
  return true
end

function M.focused()
  if lcd and lcd.hasFocus then
    local ok, v = pcall(lcd.hasFocus)
    return ok and v == true
  end
  return false
end

local function act(w, id, held, done)
  local key = (id:sub(-1) == "1") and "ail" or "ele"
  local kind = id:sub(1, -2)
  if kind == "up" or kind == "dn" then
    -- One page, four buttons: each trims its own axis at once (the step makes it the axis the hold button reverts).
    M.step(w, key, kind == "up" and 1 or -1)
  elseif kind == "card" then
    M.select(w, key)
  elseif kind == "rev" then
    if done then return end
    if held >= M.HOLD_S then
      M.revert(w)
    else
      w.foot = { key = "hold", axis = w.sel }
      bump(w)
    end
  end
end

local function touchEvent(w, value, x, y)
  if not (w.cfg.touch and w.lay and lib.view) then return false end
  local now = clock()
  if value == T_START then
    local id = lib.view.hit(w, x, y)
    if not id then
      w.touch = nil
      return false
    end
    w.touch = { id = id, t = now, x = x, y = y }
    w.pressed = id
    invalidate()
    return true
  end
  local t = w.touch
  if value == T_MOVE then
    if t and (swiping() or math.abs(x - t.x) > M.SLOP or math.abs(y - t.y) > M.SLOP) then
      w.touch, w.pressed = nil, nil
      invalidate()
    end
    return false
  end
  if value == T_LONG then
    if t and t.id == "rev2" and not t.done then
      t.done = true
      M.revert(w)
    end
    return t ~= nil
  end
  if value == T_END then
    w.touch, w.pressed = nil, nil
    if not t then return false end
    invalidate()
    if swiping() then return true end
    if lib.view.hit(w, x, y) == t.id then act(w, t.id, now - t.t, t.done) end
    return true
  end
  return false
end

-- Measured (sim, X14): returning true for a long Enter did not stop Ethos from opening its screen menu as well.
-- LuaDoc 26.1.2: killEvents "after a LONG PRESS event, a KEY RELEASE event may be skipped"; killing the release of
-- this press is what FrSky's and Rotorflight's scripts do (effect on the menu unverified in the simulator).
local function keyEvent(w, value)
  local enterLong = KEY_ENTER_LONG or ENTER_LONG
  if value == (KEY_ROTARY_RIGHT or ROT_RIGHT) or value == (KEY_ROTARY_LEFT or ROT_LEFT) then
    M.select(w, w.sel == "ail" and "ele" or "ail")
    if lcd and lcd.resetFocusTimeout then call(lcd.resetFocusTimeout) end
    return true
  end
  if value == enterLong then
    if system and system.killEvents then call(system.killEvents, KEY_ENTER_BREAK or value) end
    M.revert(w)
    return true
  end
  return false
end

function M.event(w, category, value, x, y)
  if type(w) == "table" then w.lastInput = clock() end
  if type(w) ~= "table" or not w.cfg then return false end
  local res = false
  if category == EVT_TOUCH then
    res = touchEvent(w, value, x, y)
  elseif category == EVT_KEY and not (w.lay and w.lay.compact) then
    res = keyEvent(w, value)
  end
  return res
end

---------------------------------------------------------------------------------------------------------------------
-- Ethos callbacks

-- The radio language can change while the widget runs; the texts follow within LOCALE_DT.
local function checkLocale(w, now)
  if now < w.locAt then return end
  w.locAt = now + M.LOCALE_DT
  local l = locale()
  if l == w.locale then return end
  w.locale = l
  w.tr = i18n.load(l)
  w.cfgRev = w.cfgRev + 1
  bump(w)
end

function M.wakeup(w)
  if type(w) ~= "table" or not w.cfg then return end
  if not loadNext() then return end
  local now = clock()
  -- No wakeup for a while (Ethos stops widgets behind a tool or another page): the receiver may have changed
  if w.lastWake and now - w.lastWake > M.GAP_S then forgetStart(w) end
  w.lastWake = now
  local vis = isVisible()
  if vis ~= w.visible then
    w.visible = vis
    if vis then
      w.lastInput = now
      bump(w)
    else
      w.touch, w.pressed = nil, nil
    end
  end
  if vis and now >= w.blAt and now - (w.lastInput or now) < M.BACKLIGHT_KEEP_S and system
    and system.resetBacklightTimeout then
    w.blAt = now + M.BACKLIGHT_DT
    call(system.resetBacklightTimeout)
  end
  checkLocale(w, now)
  updateMode(w, now)
  local working = w.busy or w.reading or w.detecting
  if shared.toolActive(now) then
    shared.release(w)
    pause(w, "tool")
  elseif vis or working then
    if shared.claim(w, now) then
      ensureEngine(w)
      w.engine:tick()
      connect(w, now, vis)
      if w.queued and not (w.busy or w.reading or w.detecting) then
        local q = w.queued
        w.queued = nil
        M.step(w, q.axis, q.dir)
      end
    else
      pause(w, "other")
    end
  else
    shared.release(w)
  end
  -- Steps only while the full screen shows them; a smaller zone shows no value.
  local shown = vis and w.lay ~= nil and not w.lay.compact
  sourceStep(w, "ail", now, shown)
  sourceStep(w, "ele", now, shown)
  local t = w.touch
  if t and t.id == "rev2" and not t.done and now - t.t >= M.HOLD_S and not swiping() then
    t.done = true
    M.revert(w)
  end
  local changed = false
  local foc = vis and M.focused()
  if foc ~= w.focus then
    w.focus = foc
    changed = true
  end
  -- Layout and prefit in one wakeup took over 11000 instructions (user rule 30.11.2026: every call under 10000), so a
  -- relayout fits its texts in the next wakeup; a new view is fitted at once (paint shows only fitted texts).
  local fit = false
  if w.unfitted and w.visible then
    fit = true
  elseif w.wantW and lib.view.relayout(w) then
    changed = true
  elseif w.rev ~= w.viewRev then
    lib.view.build(w)
    w.viewRev = w.rev
    fit = true
  end
  if changed or fit then
    -- Invalidate first: a prefit stopped by the instruction limit left the old texts on screen until the next change
    invalidate()
    if fit and w.visible then lib.view.prefit(w) end
  end
end

function M.paint(w)
  if type(w) ~= "table" or not w.cfg then return end
  if lib.view and w.view then
    lib.view.paint(w)
  elseif lcd then
    local W, H = lcd.getWindowSize()
    if W and H then
      lcd.color(lcd.RGB(14, 16, 19))
      lcd.drawFilledRectangle(0, 0, W, H)
    end
  end
end

-- registerWidget "destroy" (LuaDoc 26.1.2, widget deleted): nothing of the instance may stay reachable.
function M.destroy(w)
  if type(w) ~= "table" or not w.cfg then return end
  if w.cfgHandle then use("widget/trimcfg.lua").drop(w) end
  if w.engine then w.engine:clear("paused") end
  shared.release(w)
  w.engine, w.link, w.regs, w.view, w.lay, w.dg, w.fit = nil, nil, nil, nil, nil, nil, {}
  w.run = w.run + 1
  -- Every callback checks w.cfg first, so a late wakeup or paint does nothing.
  w.cfg = nil
end

---------------------------------------------------------------------------------------------------------------------
-- Settings: the form lives in widget/trimcfg.lua (loaded on the first configure); storage here.

function M.configure(w)
  if type(w) ~= "table" or not w.cfg then return end
  use("widget/trimcfg.lua").configure(w, M)
end

-- A module change needs a new link; the next wakeup searches again.
function M.applyModule(w)
  if not w.engine or w.cfg.module == w.linkModule then return end
  w.engine:clear("paused")
  w.engine, w.link, w.regs = nil, nil, nil
  w.run = w.run + 1
  w.conn, w.reading, w.detecting, w.busy, w.queued = "init", false, false, nil, nil
  resetStarts(w)
  w.dev = nil
  bump(w)
end

-- Storage runs at model load and after settings changes only: widget/trimstore.lua is compiled for the call and
-- dropped again, so its code never stays on the heap.
local function store()
  local chunk = loadfile("widget/trimstore.lua")
  return chunk and chunk()
end

function M.read(w)
  if type(w) ~= "table" or not w.cfg then return end
  local S = store()
  w.cfg = S and S.read(w, M) or defaults(w.hasTouch)
  w.src.ail, w.src.ele = {}, {}
  w.cfgRev = w.cfgRev + 1
  M.applyModule(w)
  bump(w)
end

-- Ethos calls write about 1 s after every change while the settings form is still open (measured 26.1.2): the form
-- handle stays, only a new configure replaces it.
function M.write(w)
  if type(w) ~= "table" or not w.cfg then return end
  local S = store()
  if S then S.write(w, M) end
  M.applyModule(w)
  bump(w)
end

return M
