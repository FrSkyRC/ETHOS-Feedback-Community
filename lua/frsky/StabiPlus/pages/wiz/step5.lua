-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard step 5: receiver pre-calibration (Nulllage, Knueppelmitte, Knueppelweg) for every active group.
local kit = use("pages/wiz/stepkit.lua")
local widgets = use("ui/widgets.lua")

-- Skipping leaves the receiver uncalibrated, so it asks first like the direction test (skipConfirm).
local M = { titleKey = "wizb.s5.title", skippable = true, skipConfirm = "wizb.s5.skipWarn" }
-- Wakeups between the travel step's end and the question: the step's rebuild must not take the dialog's focus.
M.ASK_DELAY = 2
-- Below this share of full travel on a stabilized channel the stick travel was learned on small rates: the receiver
-- then never moves further, also on high rates (user 6.12.2026). Asked after the travel step, never blocking.
M.TRAVEL_MIN = 0.95
-- The travel step (3) of STEPS.
local TRAVEL = 3

local STEPS = 3
-- Display estimate for one group run; the receiver reports only "running" and "done" (duration unverified)
local EST = 5

local levelBox

function M.title(ctx, st)
  return ctx.tr("wizb.s5.title")
end

local function state(st)
  local s = kit.state(st, "s5")
  -- A plan changed after Zurück (other groups, other channels) makes earlier results void, as in step 4.
  if s.steps and s.planRev ~= st.planRev and not s.run then s.steps = nil end
  if not s.steps then
    s.steps = {}
    for n = 1, STEPS do s.steps[n] = { state = "open" } end
    s.peak, s.peakChecked, s.askIn = nil, nil, nil
  end
  s.planRev = st.planRev
  return s
end

local function running(s)
  for n = 1, STEPS do
    if s.steps[n].state == "running" then return n end
  end
  return nil
end

-- First step not done yet; steps run in order because the stick steps assume the model in flight attitude.
local function current(s)
  for n = 1, STEPS do
    if s.steps[n].state ~= "done" then return n end
  end
  return nil
end

local function statusText(ctx, s, n)
  local tr = ctx.tr
  local step = s.steps[n]
  if step.state == "running" then
    local sec = math.floor(kit.now(ctx) - (step.t0 or kit.now(ctx)))
    return tr("wizb.s5.st.running", { g = step.gi or 1, n = step.n or 1, sec = sec })
  end
  if step.state == "fail" then
    local reason = tostring(step.reason or "timeout")
    local text = tr("wizb.reason." .. reason)
    if text == "wizb.reason." .. reason then text = reason end
    return tr("wizb.s5.st.fail", { reason = text })
  end
  if step.state == "open" and current(s) == n then return tr("wizb.s5.st.ready") end
  if step.state == "done" and step.small then return tr("wizb.s5.st.doneSmall") end
  return tr("wizb.s5.st." .. step.state)
end

-- Step name, status and button in explicit columns: the {0} value half left the status too little room.
-- btnW: widest button text plus margin (Start, Erneut, Abbrechen), at least the profile's column width.
function M.columns(p, btnW)
  btnW = math.max(p.colW, btnW or 0)
  local statusX = p.pad + p.labelW + p.gap
  local btnX = p.w - p.pad - btnW
  return { { x = p.pad, w = p.labelW }, { x = statusX, w = btnX - p.gap - statusX }, { x = btnX, w = btnW } }
end

-- Ethos keeps every callback for good: these module-level functions reach the step only through a slot's handle.
local function cancelPress(h)
  if h.s then h.s.cancelReq = true end
end

local function startPress(h, n)
  if not h.s or running(h.s) then return end
  h.s.startReq = n
end

-- Stabilized channels whose largest output during the travel step stayed under TRAVEL_MIN: {ch, pct}, by channel.
function M.lowTravel(peak, channels, fullScale)
  local list = {}
  fullScale = fullScale or 1024
  for ch = 1, 24 do
    local c = channels and channels[ch]
    if c and c.stab then
      local frac = (peak[ch] or 0) / fullScale
      if frac < M.TRAVEL_MIN then list[#list + 1] = { ch = ch, pct = math.floor(frac * 100 + 0.5) } end
    end
  end
  return list
end

local function sampleTravel(ctx, st, s)
  local res = kit.plan(ctx, st)
  if not (res and res.channels and ctx.radio and ctx.radio.value) then return end
  local peak = s.peak
  for ch = 1, 24 do
    local c = res.channels[ch]
    if c and c.stab then
      local v = math.abs(ctx.radio:value(ch) or 0)
      if v > (peak[ch] or 0) then peak[ch] = v end
    end
  end
end

local function againAction(h)
  local s = h.s
  if s and not running(s) then
    s.steps[TRAVEL].state, s.steps[TRAVEL].small = "open", nil
    s.startReq = TRAVEL
  end
  return true
end

-- "Trotzdem weiter": the step stays done, but status, hint and summary say it was learned on small travel.
local function keepAction(h)
  local s = h.s
  if s and s.steps then
    s.steps[TRAVEL].small = true
    s.needRebuild = true
  end
  return true
end

local function checkTravel(ctx, st, s)
  s.peakChecked = true
  local res = kit.plan(ctx, st)
  local low = M.lowTravel(s.peak, res and res.channels, ctx.radio and ctx.radio.fullScale)
  if #low == 0 then return end
  local parts = {}
  for i, l in ipairs(low) do parts[i] = "CH" .. l.ch .. " " .. l.pct .. " %" end
  local tr = ctx.tr
  local h = widgets.dialogHandle(st, { s = s })
  st.dlg:ask({ title = tr("wizb.s5.small.title"), message = tr("wizb.s5.small.msg", { list = table.concat(parts, ", ") }),
    -- Ethos focuses the last button: the safe "Teach again" goes there, as Cancel does elsewhere (simulator 13.12.).
    buttons = { { label = tr("wizb.s5.small.keep"), action = widgets.slot("wiz.s5.small.keep", h, keepAction) },
      { label = tr("wizb.s5.small.again"), action = widgets.slot("wiz.s5.small.again", h, againAction) } } })
end

function M.build(ctx, st, W)
  local tr = ctx.tr
  local s = state(st)
  W = W or ctx.W
  s.fields = {}
  s.cache = {}
  -- Other steps may have pushed the drawing out of the shared cache meanwhile
  s.drawnKey = nil
  local run = running(s)
  local cur = current(s)
  local btnW = 0
  for _, key in ipairs({ "wizb.s5.start", "wizb.s5.again", "wizb.cancel" }) do
    btnW = math.max(btnW, kit.buttonW(ctx, tr(key)))
  end
  local cols = M.columns(ctx.profile, btnW)
  local h = kit.handle(st, { s = s })
  for n = 1, STEPS do
    local line, rects = W:row("", cols)
    form.addStaticText(line, rects[1], tr("wizb.s5.step" .. n))
    local step = s.steps[n]
    local text, press
    if step.state == "running" then
      text = tr("wizb.cancel")
      press = kit.slot("wiz.s5.btn" .. n, h, cancelPress, n)
    else
      text = tr(step.state == "done" and "wizb.s5.again" or "wizb.s5.start")
      press = kit.slot("wiz.s5.btn" .. n, h, startPress, n)
    end
    local f = { status = form.addStaticText(line, rects[2], statusText(ctx, s, n)) }
    f.button = kit.button(line, rects[3], text, press)
    local allowed = step.state == "running" or (run == nil and (step.state == "done" or n == cur))
    kit.setEnabled(f.button, s.cache, "btn" .. n, allowed)
    s.fields[n] = f
  end
  -- Each start/finish rebuilds the form; the wheel must stay on the next action, never fall back to Zurueck
  local target = run or cur
  if target then kit.focus(st, s.fields[target].button) end
  return STEPS
end

local function rebuild(ctx, s)
  s.needRebuild = true
end

-- Runs the step on each active group one after the other; a failed group stops the step.
local function start(ctx, st, n)
  local s = state(st)
  local groups = kit.groups(ctx, st)
  local step = s.steps[n]
  if #groups == 0 then
    step.state, step.reason = "fail", "nogroup"
    rebuild(ctx, s)
    return
  end
  step.state, step.reason, step.n, step.t0 = "running", nil, #groups, kit.now(ctx)
  if n == TRAVEL then s.peak, s.peakChecked = {}, nil end
  step.groups = groups
  local function runGroup(i)
    step.gi = i
    step.tg = kit.now(ctx)
    s.run = ctx.jobs.precali(ctx.engine, groups[i], n, function(r)
      s.run = nil
      if r.ok then
        if i < #groups then
          runGroup(i + 1)
          return
        end
        step.state = "done"
      else
        step.state = r.reason == "cancelled" and "cancelled" or "fail"
        step.reason = r.reason
      end
      rebuild(ctx, s)
    end)
  end
  runGroup(1)
  rebuild(ctx, s)
end

function M.wakeup(ctx, st)
  local s = state(st)
  -- The level drawing is built here in a wakeup of its own: built in paint after the 4 -> 5 rebuild it hit the limit
  local bx, by, bw, bh = levelBox(ctx, st)
  local dkey = bx and table.concat({ bx, by, bw, bh }, ",")
  if dkey and (running(s) or current(s)) == 1 and s.drawnKey ~= dkey then
    kit.drawing(ctx, "level", bx, by, bw, bh)
    s.drawnKey = dkey
    if lcd.invalidate then lcd.invalidate() end
    return
  end
  if s.startReq then
    local n = s.startReq
    s.startReq = nil
    if not running(s) then start(ctx, st, n) end
  end
  if s.cancelReq then
    s.cancelReq = nil
    if s.run and s.run.cancel then s.run.cancel() end
  end
  if s.needRebuild then
    s.needRebuild = false
    if ctx.rebuild then ctx.rebuild() end
  end
  if s.fields then
    for n = 1, STEPS do
      local f = s.fields[n]
      if f then kit.setText(f.status, s.cache, "st" .. n, statusText(ctx, s, n)) end
    end
  end
  if running(s) == TRAVEL then sampleTravel(ctx, st, s) end
  -- Asked a few wakeups after the step's rebuild: opened together with it, the dialog had no focus and ENTER went to
  -- the page behind (simulator 12.12.2026).
  if s.peak and not s.peakChecked and s.steps[TRAVEL].state == "done" and st.dlg and not s.needRebuild then
    s.askIn = (s.askIn or M.ASK_DELAY) - 1
    if s.askIn <= 0 then
      s.askIn = nil
      checkTravel(ctx, st, s)
    end
  end
  if running(s) and lcd.invalidate then lcd.invalidate() end
end

-- Box of the level drawing (step 1); wakeup and paint must agree so paint finds the prebuilt drawing.
levelBox = function(ctx, st)
  local a = kit.area(ctx, st)
  kit.font(ctx, "small")
  local lh = kit.lineH()
  if a.h < 40 or a.w < 40 then return nil end
  local drawW = math.min(math.floor(a.w * 0.45), math.floor(a.h * 2.4))
  if drawW <= 0 then return nil end
  return math.floor(a.x + a.w - drawW), math.floor(a.y), drawW, math.floor(a.h - lh)
end

-- Progress of the running step: finished groups plus an estimate for the group in work.
function M.progress(ctx, st)
  local s = state(st)
  local n = running(s)
  if not n then return nil end
  local step = s.steps[n]
  local part = math.min(0.9, (kit.now(ctx) - (step.tg or step.t0 or 0)) / EST)
  return ((step.gi or 1) - 1 + part) / (step.n or 1), n
end

function M.paint(ctx, st)
  local s = state(st)
  local a = kit.area(ctx, st)
  kit.font(ctx, "small")
  local lh = kit.lineH()
  if a.h < lh or a.w < 40 then return end
  local tr = ctx.tr
  local pal = kit.pal(ctx)
  local maxY = a.y + a.h
  local run = running(s)
  local n = run or current(s)
  local drawW = 0
  if a.h >= 40 then drawW = math.min(math.floor(a.w * 0.45), math.floor(a.h * 2.4)) end
  local textW = a.w - drawW - (drawW > 0 and 10 or 0)
  local head, hint
  if not n then
    head = tr("wizb.s5.head.done")
    hint = tr(s.steps[TRAVEL].small and "wizb.s5.hint.doneSmall" or "wizb.s5.hint.done")
  else
    local suffix = run and ".run" or ""
    head, hint = tr("wizb.s5.head." .. n .. suffix), tr("wizb.s5.hint." .. n .. suffix)
  end
  -- Throttle goes to full until stick travel is done, running included; full width (beside the sticks it hid the hint)
  local top = a.y
  if n == 3 and kit.motorWarning then top = top + kit.motorWarning(ctx, a.x, top, a.w, maxY) end
  local y = top
  -- Head and hint wrap beside the drawing ("... nicht b.." on X14); there is room below for a second line
  kit.font(ctx, "label")
  kit.color(pal.text)
  y = y + kit.para(a.x, y, head, textW, maxY)
  kit.font(ctx, "small")
  kit.color(pal.text2)
  y = y + kit.para(a.x, y, hint, textW, maxY)
  local frac = M.progress(ctx, st)
  if frac and y + 8 <= maxY then
    kit.bar(ctx, a.x, y + 2, math.max(10, textW), 6, frac)
    y = y + 10
    kit.color(pal.text2)
    kit.text(a.x, y, tr("wizb.s5.pct", { pct = math.floor(frac * 100 + 0.5) }), textW, maxY)
  end
  if drawW <= 0 or not n then return end
  local capH = lh
  local boxH = a.h - capH
  if n == 1 then
    local bx, by, bw, bh = levelBox(ctx, st)
    if bx then kit.drawIfBuilt(ctx, "level", bx, by, bw, bh) end
    kit.color(pal.text2)
    kit.text(a.x + a.w - drawW, a.y + boxH, tr("wizb.s5.cap.level"), drawW, maxY)
    return
  end
  local x0 = a.x + a.w - drawW
  local way = n == 3
  -- Captions wrap in their column ("Rudder centre,.." cut on every radio, sim pass 7); the sticks shrink for them
  local colW = math.floor((drawW - 10) / 2)
  local capL = kit.wrap(tr(way and "wizb.s5.cap.leftWay" or "wizb.s5.cap.leftMid"), colW)
  local capR = kit.wrap(tr(way and "wizb.s5.cap.rightWay" or "wizb.s5.cap.rightMid"), colW)
  local size = math.max(12, math.min(maxY - top - math.max(#capL, #capR) * lh, colW))
  -- Mode 2: left stick = rudder + throttle (throttle stays low for the centre step), right = aileron + elevator
  kit.drawStick(ctx, x0, top, size, 0, way and 0 or 1, way)
  kit.drawStick(ctx, x0 + colW + 10, top, size, 0, 0, way)
  kit.color(pal.text2)
  local capY = top + size
  kit.drawLines(x0, capY, capL, maxY)
  kit.drawLines(x0 + colW + 10, capY, capR, maxY)
end

function M.canNext(ctx, st)
  local s = state(st)
  for n = 1, STEPS do
    if s.steps[n].state ~= "done" then return false end
  end
  return true
end

-- Leaving the step stops a running calibration so the receiver is not left mid-step unnoticed.
function M.leave(ctx, st)
  local s = state(st)
  if s.run and s.run.cancel then s.run.cancel() end
end

function M.onNext(ctx, st)
  return M.canNext(ctx, st)
end

function M.event(ctx, st, category, value, x, y)
  return nil
end

return M
