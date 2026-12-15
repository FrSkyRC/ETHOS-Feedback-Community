-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Model check: sender model, servo plan and receiver channel modes side by side, with fixes and "Belegung geaendert".
local M = {}

local radioLib = use("core/radio.lua")
local checks = use("core/checks.lua")
local icons = use("ui/icons.lua")
local textLib = use("ui/text.lua")

M.STAB_CH = checks.STAB_CH
M.REFRESH_TICKS = 10
local TAG = { ok = "mc.tag.ok", warn = "mc.tag.warn", open = "mc.tag.open", busy = "mc.tag.busy", info = "mc.tag.info" }
local RANK = { warn = 1, open = 2, busy = 2, ok = 3, info = 4 }
-- Wizard steps by name (wizard.STEP_IDS): a step inserted later must not send the user to another screen.
local WIZ_PLAN, WIZ_DIR, WIZ_CALI = "plan", "dir", "cali"

local function chList(list)
  local parts = {}
  for _, ch in ipairs(list) do parts[#parts + 1] = "CH" .. ch end
  return table.concat(parts, ", ")
end
M.chList = chList

M.named = checks.named
M.nonStabName = checks.nonStabName
M.rxMode = checks.rxMode

-- Stored record of this model (plan input + sender channels at setup), or nil.
function M.loadRecord(ctx)
  if not (ctx.store and ctx.fs and ctx.modelInfo) then return nil end
  local okInfo, info = pcall(ctx.modelInfo)
  if not okInfo or type(info) ~= "table" then return nil end
  local ok, rec = pcall(ctx.store.load, ctx.fs, info.path)
  if ok and type(rec) == "table" then return rec end
  return nil
end

-- ctx.planState may be a store record, a plan input or a solved plan; returns {input, result, stored}.
function M.resolvePlan(ctx, record)
  local ps = ctx.planState
  if ps == nil then ps = record end
  local out = {}
  if type(ps) ~= "table" then return out end
  if type(ps.plan) == "table" then
    out.input, out.stored = ps.plan, ps.channels
  elseif ps.wingType ~= nil and type(ps.channels) == "table" then
    out.result, out.input = ps, ps.input
  elseif type(ps.input) == "table" then
    -- app.lua keeps {input, result, channels}; the input alone would solve to a default plan
    out.input, out.result, out.stored = ps.input, ps.result, ps.channels
  else
    out.input = ps
  end
  if out.stored == nil and record then out.stored = record.channels end
  out.dirTested = ps.dirTested
  if out.dirTested == nil and record then out.dirTested = record.dirTested end
  if out.result == nil and out.input then
    local ok, res = pcall(ctx.plan.solve, out.input, ctx.caps or {})
    if ok then out.result = res end
  end
  return out
end

function M.addrs(ctx)
  local addrCache = checks.layoutCache(ctx, "checkAddrs")
  local cached = addrCache[ctx.layout]
  if cached then return cached end
  local list, seen = {}, {}
  for _, ch in ipairs(M.STAB_CH) do
    local g = ctx.plan.groupOf(ch)
    -- Wing type and mounting tell which directions a plan fix can reverse (M.dirAffected)
    for _, key in ipairs({ "g" .. g .. ".stab", "g" .. g .. ".wing", "g" .. g .. ".ch" .. ch .. ".fn" }) do
      local def = ctx.layout.defs[key]
      if def and not seen[def.addr] then
        seen[def.addr] = true
        list[#list + 1] = def.addr
      end
    end
  end
  local basic = ctx.layout.defs["basic.gyro"]
  if basic then list[#list + 1] = basic.addr end
  addrCache[ctx.layout] = list
  return list
end

local function stabIn(ctx, res, ch)
  if res then
    local c = res.channels[ch]
    return c ~= nil and c.stab == true
  end
  return ctx.plan.groupOf(ch) ~= nil
end

local function axisOf(res, ch)
  local c = res and res.channels[ch]
  return c and c.stab and c.axis or nil
end

---------------------------------------------------------------------------------------------------------------------
-- Writes

local function confirm(ctx, st, what, fn, msgKey)
  local tr = ctx.tr
  -- Ethos keeps dialog tables, so the actions reach ctx and fn only through the dropped handle.
  -- Own owner table: a rebuild while the dialog is open must not empty it, M.leave does.
  st.dlgOwner = st.dlgOwner or {}
  local hd = use("ui/widgets.lua").handle(st.dlgOwner, { ctx = ctx, fn = fn })
  ctx.dialog({ title = tr("mc.dlg.title"), message = tr(msgKey or "mc.dlg.msg", { what = what }),
    -- Review D: with three buttons Ethos could drop one on small screens and preselect "Jetzt beheben"; two buttons,
    -- Cancel last (preselected); the message names Sichern & Laden for a backup first
    buttons = {
      { label = tr("mc.btn.fixNow"), action = function()
        if hd.fn then hd.fn() end
        return true
      end },
      { label = tr("mc.btn.cancel"), action = function() return true end },
    } })
end

local function runSets(ctx, st, id, sets, doneText)
  if st.busy[id] then return end
  st.busy[id], st.errors[id] = true, nil
  local left, failed = #sets, nil
  for _, s in ipairs(sets) do
    ctx.engine:set(s.def, s.value, function(ok, info)
      if not ok then failed = info or "error" end
      left = left - 1
      if left == 0 then
        st.busy[id] = nil
        if failed then st.errors[id] = tostring(failed) elseif doneText then st.fixed[id] = doneText end
        st.dirty = true
      end
    end)
  end
end

-- A plan write can reverse a gyro direction: newly stabilized channels, a whole group when on, wing or mount change.
function M.dirAffected(ctx, result)
  local L = ctx.layout
  local list, seen, whole = {}, {}, {}
  local function add(ch)
    if not seen[ch] then
      seen[ch] = true
      list[#list + 1] = ch
    end
  end
  for _, w in ipairs(ctx.plan.toRegisters(result, L)) do
    local def = L.defs[w.key]
    if def and L.decode(def, ctx.regs:word(def.addr)) ~= w.value then
      local g, rest = w.key:match("^g(%d)%.(.+)$")
      local ch = tonumber((rest or ""):match("^ch(%d+)%.fn$"))
      if ch then
        if w.value == 0 then add(ch) end
      elseif g and not (rest == "stab" and w.value == 0) then
        whole[tonumber(g)] = true
      end
    end
  end
  for ch = 1, 24 do
    local c = result.channels[ch]
    if c and c.stab and whole[ctx.plan.groupOf(ch)] then add(ch) end
  end
  table.sort(list)
  return list
end

local function runPlan(ctx, st, id, result)
  if st.busy[id] then return end
  st.busy[id], st.errors[id], st.dirTodo[id] = true, nil, nil
  local affected = M.dirAffected(ctx, result)
  ctx.jobs.applyPlan(ctx.engine, ctx.layout, result, function(res)
    st.busy[id] = nil
    if not res.ok then
      local e = res.errors and res.errors[1]
      st.errors[id] = tostring(res.reason or (e and e.reason) or "error")
    elseif #affected > 0 then
      st.dirTodo[id] = affected
    end
    st.dirty = true
  end)
end

local function pushProbe(ctx, step)
  return function() ctx.nav.push("probe", { step = step, from = "modelcheck" }) end
end

local function pushWizard(ctx, step)
  return function() ctx.nav.push("wizard", { step = step }) end
end

-- Number shown on the button ("Schritt 5"), as the wizard counts its steps.
function M.wizardStepNo(name)
  local ok, wiz = pcall(use, "pages/wizard.lua")
  local ids = ok and type(wiz) == "table" and type(wiz.STEP_IDS) == "table" and wiz.STEP_IDS
  return ids and ids[name] or name
end

---------------------------------------------------------------------------------------------------------------------
-- Check rows: {id, kind = ok|warn|open|busy|info, text, short, action = {label, press}}

local function rowList()
  local R = { list = {} }
  function R.add(id, kind, text, short, action)
    R.list[#R.list + 1] = { id = id, kind = kind, text = text, short = short, action = action }
  end
  return R
end

local function errorRow(ctx, st, R, id, what)
  if st.errors[id] then
    R.add(id .. ".err", "warn", ctx.tr("mc.fix.failed", { what = what, reason = st.errors[id] }))
  end
end

local function axisRows(ctx, st, R, res, byIndex)
  local tr = ctx.tr
  for _, a in ipairs(checks.axisChecks(ctx, res, byIndex)) do
    local id, axis = "axis." .. a.axis, tr("mc.axis." .. a.axis)
    local okText = tr("mc.axis.ok", { axis = axis, channels = chList(a.list) })
    if st.busy[id] then
      R.add(id, "busy", tr("mc.writing", { what = axis }))
    elseif #a.missing > 0 then
      R.add(id, "warn", tr("mc.axis.missing", { axis = axis, channels = chList(a.missing) }))
    elseif #a.wrong > 0 then
      local what = tr("mc.axis.rxAux", { axis = axis, channels = chList(a.wrong) })
      -- The fix writes the whole plan, so the dialog names everything it changes, not just this axis
      R.add(id, "warn", what, nil, { label = tr("mc.btn.fix"), press = function()
        confirm(ctx, st, what, function() runPlan(ctx, st, id, res) end, "mc.dlg.planMsg")
      end })
    elseif a.unknown then
      R.add(id, "busy", okText)
    else
      R.add(id, "ok", okText)
    end
    errorRow(ctx, st, R, id, axis)
    local todo = st.dirTodo[id]
    if todo then
      R.add(id .. ".dir", "warn", tr("mc.todo.dir", { channels = chList(todo) }), nil,
        { label = tr("mc.todo.step", { n = M.wizardStepNo(WIZ_DIR) }), press = pushWizard(ctx, WIZ_DIR) })
    end
  end
end

-- Bench-only gyro settings and a skipped direction test: flying like this can move the controls the wrong way.
local function safetyRows(ctx, R, plan)
  local tr, L = ctx.tr, ctx.layout
  local rx = { label = tr("mc.btn.receiver"), press = function() ctx.nav.push("receiver") end }
  local adv, gyro = L.defs["basic.adv"], L.defs["basic.gyro"]
  if adv and L.decode(adv, ctx.regs:word(adv.addr)) == 1 then R.add("adv", "warn", tr("mc.adv.on"), nil, rx) end
  if gyro and L.decode(gyro, ctx.regs:word(gyro.addr)) == 2 then R.add("gyroAdv", "warn", tr("mc.gyro.adv"), nil, rx) end
  if plan.result and plan.dirTested == false then
    R.add("dirTest", "warn", tr("mc.dir.open"), nil,
      { label = tr("mc.todo.step", { n = M.wizardStepNo(WIZ_DIR) }), press = pushWizard(ctx, WIZ_DIR) })
  end
end

local function nonStabRows(ctx, st, R, res, chans)
  local tr = ctx.tr
  local found, reading, shown = 0, false, 0
  for _, c in ipairs(chans) do
    local ch = c.index
    if ctx.plan.groupOf(ch) then
      local id = "nonstab." .. ch
      local kind, fnDef = checks.inputCheck(ctx, res, ch, c.name)
      local p = { ch = "CH" .. ch, name = c.name, rx = fnDef and fnDef.chName or "" }
      -- An unnamed input has no name to quote ("CH6 «»")
      local sfx = M.named(c.name) and "" or ".plain"
      if st.busy[id] then
        R.add(id, "busy", tr("mc.nonstab.busy", p))
        shown = shown + 1
      elseif kind == "reading" then
        reading = true
      elseif kind == "planned" then
        found = found + 1
        R.add(id, "warn", tr("mc.nonstab.planned", p), tr("mc.nonstab.short", p))
      elseif kind == "rx" then
        found = found + 1
        local what = tr("mc.nonstab.ask" .. sfx, p)
        local done = tr("mc.nonstab.fixed", p)
        local fix = { label = tr("mc.btn.fix"), press = function()
          confirm(ctx, st, what, function() runSets(ctx, st, id, { { def = fnDef, value = 1 } }, done) end)
        end }
        R.add(id, "warn", tr("mc.nonstab.long" .. sfx, p), tr("mc.nonstab.short" .. sfx, p), fix)
      end
      if st.fixed[id] then
        R.add(id .. ".done", "ok", st.fixed[id])
        shown = shown + 1
      end
      errorRow(ctx, st, R, id, p.ch)
    end
  end
  if reading then
    R.add("nonstab", "busy", tr("mc.rx.reading"))
  elseif found == 0 and shown == 0 then
    R.add("nonstab", "ok", tr("mc.nonstab.none"))
  end
end

local function nameOf(byIndex, ch)
  local c = byIndex[ch]
  if c and M.named(c.name) then return c.name end
  return nil
end

local function probeRows(ctx, R, res, byIndex)
  local tr = ctx.tr
  local pr = ctx.probeResults or {}
  if res then
    local ele = pr.ele
    local check = { label = tr("mc.btn.check"), press = pushProbe(ctx, "ele") }
    -- An elevator step where no elevator channel moved (wrong stick) says nothing about a sender mix.
    if ele == nil or not radioLib.expectedMoved(ele) then
      R.add("mix", "open", tr("mc.mix.open"), nil, check)
    else
      local dm = radioLib.doubleMixing(ele, res)
      if dm.detected then
        R.add("mix", "warn", tr("check.doubleMixing", { channels = chList(dm.channels) }),
          tr("mc.mix.short", { channels = chList(dm.channels) }), check)
      else
        R.add("mix", "ok", tr("mc.mix.ok"))
      end
    end
  end

  local gain = ctx.radio:gainCheck()
  if gain.code == "missing" then
    R.add("gain", "warn", tr("check.gain.missing"))
  elseif gain.code == "zero" then
    -- A centred gain pot is a normal ground state, not a setup fault
    R.add("gain", "info", tr("check.gain.zero"))
  else
    local name = nameOf(byIndex, 13)
    -- Without a sender name the fallback "CH13" read "Gain on CH13 (CH13)"
    R.add("gain", "ok", name and tr("mc.gain.ok", { name = name }) or tr("mc.gain.okPlain"))
  end

  local sw = pr.switch
  local check = { label = tr("mc.btn.check"), press = pushProbe(ctx, "switch") }
  if sw == nil then
    R.add("switch", "open", tr("mc.switch.open"), nil, check)
  elseif sw.ok then
    local parts = {}
    for _, ch in ipairs(sw.moved) do
      if ch == 14 or ch == 15 then
        local n = nameOf(byIndex, ch)
        parts[#parts + 1] = n and ("CH" .. ch .. " (" .. n .. ")") or ("CH" .. ch)
      end
    end
    R.add("switch", "ok", tr("mc.switch.ok", { channels = table.concat(parts, ", ") }))
  else
    local text
    local s14 = sw.switch and sw.switch[14]
    if s14 and s14.positions >= 2 and not s14.stable then
      text = tr("check.switchUnstable", { ch = "CH14" })
    elseif #sw.missing > 0 then
      text = tr("probe.result.missing", { channels = chList(sw.missing) })
    elseif #sw.unexpected > 0 then
      text = tr("probe.result.unexpected", { channels = chList(sw.unexpected) })
    else
      -- Review D: a switch step left after one position showed "Unerwartet bewegt:" with an empty list
      text = tr("mc.switch.incomplete")
    end
    R.add("switch", "warn", text, nil, check)
  end
end

local function pinRows(ctx, R, res)
  local tr = ctx.tr
  local caps = ctx.caps or {}
  if res and caps.pins then
    local msg = checks.pinIssue(res, caps)
    if msg then
      R.add("pins", "warn", tr(msg.key, msg.params))
    else
      local rx = ctx.device and ctx.device.product and ctx.device.product.name or tr("mc.rx")
      R.add("pins", "ok", tr("mc.pins.ok", { n = res.outputs or 0, rx = rx }))
    end
  end
  if res then
    for i, h in ipairs(res.hints) do
      if h.code ~= "pinMapping" then R.add("hint." .. i, "info", tr(h.key, h.params)) end
    end
  elseif ctx.plan.ch12Blocked(caps) then
    R.add("hint.ch12", "info", tr("plan.hint.ch12Emergency"))
  elseif ctx.plan.isSr10p(caps) then
    R.add("hint.sr10p", "info", tr("plan.hint.sr10pOldFw"))
  end
end

local function checkRows(ctx, st)
  local tr = ctx.tr
  local R = rowList()
  local res = st.plan.result
  local byIndex = {}
  for _, c in ipairs(st.channels) do byIndex[c.index] = c end
  if #st.changes > 0 then
    local text = #st.changes == 1 and tr("mc.chg.row1") or tr("mc.chg.row", { n = #st.changes })
    R.add("changes", "warn", text, nil, { label = tr("mc.btn.show"),
      press = function()
        st.later = false
        ctx.rebuild()
      end })
  end
  if not res then
    R.add("plan", "open", tr("mc.plan.none"), nil, { label = tr("mc.btn.wizard"),
      press = function() ctx.nav.push("wizard") end })
  else
    for i, c in ipairs(res.conflicts) do
      if c.code ~= "tooManyOutputs" then R.add("conflict." .. i, "warn", tr(c.key, c.params)) end
    end
    axisRows(ctx, st, R, res, byIndex)
  end
  safetyRows(ctx, R, st.plan)
  nonStabRows(ctx, st, R, res, st.channels)
  probeRows(ctx, R, res, byIndex)
  pinRows(ctx, R, res)
  local list = R.list
  if ctx.profile.size == "S" then
    -- Warnings first on small screens; one pass per rank keeps the order and is cheaper than table.sort
    local sorted = {}
    for rank = 1, 4 do
      for _, r in ipairs(list) do
        if RANK[r.kind] == rank then sorted[#sorted + 1] = r end
      end
    end
    list = sorted
  end
  return list
end

---------------------------------------------------------------------------------------------------------------------
-- "Belegung geaendert": stored sender channels vs the current ones, and what has to be redone

local KIND_KEY = { name = "mc.kind.name", direction = "mc.kind.direction", min = "mc.kind.limit",
  max = "mc.kind.limit", added = "mc.kind.channel", removed = "mc.kind.channel" }

local function addUnique(list, seen, v)
  if not seen[v] then
    seen[v] = true
    list[#list + 1] = v
  end
end

function M.changeView(ctx, res, changes)
  local tr = ctx.tr
  local diffs, todos = {}, {}
  local planChs, dirChs, groups = {}, {}, {}
  local seenPlan, seenDir, seenG = {}, {}, {}
  for i, c in ipairs(changes) do
    local ch = c.index
    local text = tr("store.change." .. c.field, { ch = ch, old = tostring(c.old or ""), new = tostring(c.new or "") })
    local rest = ""
    local axis = axisOf(res, ch)
    if c.field == "name" and axis and M.nonStabName(c.new) then
      rest = tr("mc.chg.wouldStab", { axis = tr("mc.axis." .. axis) })
    end
    diffs[#diffs + 1] = { id = "diff." .. i, text = text, rest = rest, kind = tr(KIND_KEY[c.field] or "mc.kind.channel") }
    if c.field == "name" or c.field == "added" or c.field == "removed" then addUnique(planChs, seenPlan, ch) end
    if stabIn(ctx, res, ch) then
      if c.field == "direction" then addUnique(dirChs, seenDir, ch) end
      if c.field ~= "name" then addUnique(groups, seenG, ctx.plan.groupOf(ch)) end
    end
  end
  table.sort(planChs)
  table.sort(dirChs)
  table.sort(groups)
  local function todo(text, step)
    todos[#todos + 1] = { id = "todo." .. (#todos + 1), n = #todos + 1, text = text, step = step }
  end
  if #planChs > 0 then todo(tr("mc.todo.plan", { channels = chList(planChs) }), WIZ_PLAN) end
  if #dirChs > 0 then todo(tr("mc.todo.dir", { channels = chList(dirChs) }), WIZ_DIR) end
  for _, g in ipairs(groups) do todo(tr("mc.todo.cali", { g = g }), WIZ_CALI) end
  return { mode = "changes", diffs = diffs, todos = todos }
end

---------------------------------------------------------------------------------------------------------------------

local function refreshSender(ctx, st)
  st.channels = ctx.radio:channels()
  st.changes = {}
  if st.plan.stored then st.changes = ctx.store.channelChanges(st.plan.stored, st.channels) end
end

-- "Later" holds for these differences of this plan record: a new plan (savedAt) or other differences ask again.
function M.changesSig(st)
  local rec = st.record
  local parts = { tostring(type(rec) == "table" and rec.savedAt or "") }
  for _, c in ipairs(st.changes or {}) do
    parts[#parts + 1] = c.index .. ":" .. c.field .. ":" .. tostring(c.old) .. ":" .. tostring(c.new)
  end
  return table.concat(parts, "|")
end

function M.laterStored(st)
  local rec = st.record
  return type(rec) == "table" and #(st.changes or {}) > 0 and rec.changesLater == M.changesSig(st)
end

-- Written into the plan record (store.save merges); savedAt passed on, a save without it would drop the date.
function M.storeLater(ctx, st)
  local rec = st.record
  if type(rec) ~= "table" or not (ctx.store and ctx.fs and ctx.modelInfo) then return false end
  local okInfo, info = pcall(ctx.modelInfo)
  if not okInfo or type(info) ~= "table" then return false end
  local sig = M.changesSig(st)
  -- From a press: the app writes it in the next wakeups (ctx.saveLater), a whole record in one call is too much
  if ctx.saveLater then
    rec.changesLater = sig
    ctx.saveLater(info.path, { changesLater = sig, savedAt = rec.savedAt })
    return true
  end
  local ok, saved = pcall(ctx.store.save, ctx.fs, info.path, { changesLater = sig, savedAt = rec.savedAt })
  if ok and saved then rec.changesLater = sig end
  return ok and saved == true
end

function M.view(ctx, st)
  if #st.changes > 0 and not st.later then
    local v = M.changeView(ctx, st.plan.result, st.changes)
    local parts = { "changes" }
    for _, d in ipairs(v.diffs) do parts[#parts + 1] = d.id end
    for _, t in ipairs(v.todos) do parts[#parts + 1] = t.id end
    v.shape = table.concat(parts, "|")
    return v
  end
  local rows = checkRows(ctx, st)
  local parts = { "checks" }
  -- An icon cannot be swapped in place, so with icons a changed status rebuilds the row
  for _, r in ipairs(rows) do
    parts[#parts + 1] = r.id .. ":" .. (st.useIcons and r.kind or "") .. ":" .. (r.action and r.action.label or "")
  end
  return { mode = "checks", rows = rows, shape = table.concat(parts, "|") }
end

local function statusText(ctx, st)
  local es = ctx.engine:status()
  local tr = ctx.tr
  if es.mode == "offline" then return tr("mc.st.offline") end
  if es.mode == "write" then return tr("mc.st.write") end
  -- A job without a step count yet (factory reset) would read "0/0"
  if es.mode == "job" and (es.total or 0) == 0 then return tr("mc.st.job") end
  if es.mode == "read" or es.mode == "job" then return tr("mc.st.read", { done = es.done, total = es.total }) end
  return st.idleText or ""
end

local function setStatus(ctx, st)
  local text = statusText(ctx, st)
  if text ~= st.statusShown then
    st.statusShown = text
    if ctx.status then ctx.status(text) end
  end
end

local function summary(ctx, rows)
  local n, ok, warn, open = 0, 0, 0, 0
  for _, r in ipairs(rows) do
    if r.kind ~= "info" then
      n = n + 1
      if r.kind == "ok" then ok = ok + 1 elseif r.kind == "warn" then warn = warn + 1 else open = open + 1 end
    end
  end
  local tr = ctx.tr
  local w = warn == 1 and tr("mc.sum.warn1") or tr("mc.sum.warnN", { n = warn })
  return tr("mc.sum", { n = n, ok = ok, warn = w, open = open })
end

local function rowText(ctx, r)
  if ctx.profile.size == "S" and r.short then return r.short end
  return r.text
end

---------------------------------------------------------------------------------------------------------------------
-- Rows in explicit rects over the full width: a {0} slot only covers the right half and Ethos cuts, never wraps.

M.MAX_LINES = 3

local function tagW(p)
  return math.floor(p.touch * 0.8)
end

local function noop() end

local function measure(s)
  if lcd and lcd.getTextSize then
    local ok, w = pcall(lcd.getTextSize, s)
    if ok and type(w) == "number" then return w end
  end
  return #s * 9
end

local wrapCache, wrapCount = {}, 0

-- Greedy word wrap into at most maxLines lines of width w; the last line is shortened with "..".
function M.wrap(s, w, maxLines)
  s = textLib.clean(s)
  local key = w .. "|" .. (maxLines or M.MAX_LINES) .. "|" .. s
  local hit = wrapCache[key]
  if hit then return hit end
  maxLines = maxLines or M.MAX_LINES
  local lines, cur = {}, ""
  if measure(s) <= w then
    lines[1] = s
    wrapCache[key] = lines
    return lines
  end
  for _, word in ipairs(textLib.words(s)) do
    local cand = cur == "" and word or (cur .. " " .. word)
    if cur ~= "" and measure(cand) > w then
      lines[#lines + 1] = cur
      cur = word
    else
      cur = cand
    end
  end
  lines[#lines + 1] = cur
  if #lines > maxLines then
    local rest = table.concat(lines, " ", maxLines)
    local out = {}
    for i = 1, maxLines - 1 do out[i] = lines[i] end
    out[maxLines] = textLib.fit(rest, w, measure)
    lines = out
  end
  -- Row texts repeat on every refresh, so a small cache keeps the wakeups cheap
  if wrapCount >= 200 then wrapCache, wrapCount = {}, 0 end
  wrapCount = wrapCount + 1
  wrapCache[key] = lines
  return lines
end

local function controlW(p, label)
  local w = measure(label) + 2 * p.pad
  return math.max(p.touch, math.min(w, math.floor(p.w / 3)))
end

-- Status mark of a row: a disabled icon button (rotary skips it, the action stays on the row button) or a text tag.
local function addTag(ctx, st, line, rect, kind)
  local mask = st.useIcons and icons.status(kind)
  if mask then
    local b = form.addButton(line, rect, { text = "", icon = mask, press = noop })
    if b and b.enable then b:enable(false) end
    return b, true
  end
  local f = form.addStaticText(line, rect, "")
  ctx.W:setText(f, ctx.tr(TAG[kind]))
  return f, false
end

-- Ethos keeps every callback for good, so one press per row index reaches its row only via CUR.h (emptied on leave).
local CUR = {}
local ROW_PRESS = {}
local function rowPress(idx)
  local f = ROW_PRESS[idx]
  if not f then
    f = function()
      local hd = CUR.h
      local ro, s = hd and hd.rows and hd.rows[idx], hd and hd.st
      if ro == nil or s == nil then return end
      if ro.id then s.focusKey = ro.id end
      ro.action.press()
    end
    ROW_PRESS[idx] = f
  end
  return f
end

-- o = {kind | tagText | noTag, text, action = {label, press}, right = text for a right column, id}
-- Returns {tag, icon, fields = {one per text line}, textW}.
local function addRow(ctx, st, o)
  local p, W = ctx.profile, ctx.W
  local tw = tagW(p)
  local x = o.noTag and p.pad or (p.pad + tw + p.gap)
  local right = p.w - p.pad
  local cols = { { x = p.pad, w = tw } }
  local ctl
  if o.action or o.right then
    local cw = controlW(p, o.action and o.action.label or o.right)
    ctl = { x = right - cw, w = cw }
    right = ctl.x - p.gap
  end
  cols[2] = { x = x, w = right - x }
  cols[3] = ctl
  local lines = M.wrap(o.text or "", cols[2].w)
  local line, r = W:row("", cols, nil, #lines > 1)
  local row = { fields = {}, textW = cols[2].w, kind = o.kind }
  if o.kind then
    row.tag, row.icon = addTag(ctx, st, line, r[1], o.kind)
  elseif o.tagText then
    row.tag = form.addStaticText(line, r[1], "")
    W:setText(row.tag, o.tagText)
  end
  row.fields[1] = form.addStaticText(line, r[2], "")
  W:setText(row.fields[1], lines[1])
  if o.action then
    local rows = st.rowHandle.rows
    local idx = #rows + 1
    rows[idx] = o
    local b = form.addButton(line, r[3], { text = o.action.label, press = rowPress(idx) })
    if o.id then st.focusable[o.id] = b end
    st.firstButton = st.firstButton or b
  elseif o.right then
    W:setText(form.addStaticText(line, r[3], ""), o.right)
  end
  for i = 2, #lines do
    local l2, r2 = W:row("", { { x = x, w = p.w - p.pad - x } }, nil, i < #lines)
    row.fields[i] = form.addStaticText(l2, r2[1], "")
    W:setText(row.fields[i], lines[i])
  end
  return row
end

-- Record dates as the store writes them (os.time number or "YYYY-MM-DD..." text) shown as dd.mm.yyyy.
function M.dateText(v)
  if type(v) == "number" then
    local ok, s = pcall(os.date, "%d.%m.%Y", math.floor(v))
    if ok and type(s) == "string" then return s end
    return nil
  end
  if type(v) == "string" then
    local y, m, d = v:match("^(%d%d%d%d)-(%d%d)-(%d%d)")
    if y then return d .. "." .. m .. "." .. y end
    return v:match("^%d%d?%.%d%d?%.%d%d%d%d")
  end
  return nil
end

function M.savedAt(ctx, st)
  local ps = ctx.planState
  if type(ps) == "table" and ps.savedAt ~= nil then return ps.savedAt end
  return type(st.record) == "table" and st.record.savedAt or nil
end

-- Key-only radios never scroll above the first focusable field, so the top line carries a compact button.
local function recheckAction(ctx, st)
  return { label = ctx.tr("mc.btn.recheck"), press = function() st.recheck = true end }
end

-- The rows wait in st.queue and are added a few per call (addQueued): 20 checks in one build took about 9000
-- instructions, the user's rule is under 10000 per call (30.11.2026). Entries: addRow options, or {head, count}.
M.ROWS_PER_CALL = 6

local function buildChecks(ctx, st, view)
  st.sumText = summary(ctx, view.rows)
  local q = { { noTag = true, text = st.sumText, id = "recheck", action = recheckAction(ctx, st), sum = true } }
  for i, r in ipairs(view.rows) do
    q[#q + 1] = { kind = r.kind, text = rowText(ctx, r), action = r.action, id = r.id, slot = i }
  end
  q[#q + 1] = { noTag = true, text = "", id = "probe", action = { label = ctx.tr("mc.btn.probe"),
    press = function() ctx.nav.push("probe", { from = "modelcheck" }) end } }
  return q
end

local function buildChanges(ctx, st, view)
  local tr, p = ctx.tr, ctx.profile
  local small = p.size == "S"
  local n = #view.diffs
  local date = M.dateText(M.savedAt(ctx, st))
  local q = { { kind = "warn", text = date and tr("mc.chg.bannerDate", { date = date }) or tr("mc.chg.banner"),
    id = "recheck", action = recheckAction(ctx, st) } }
  q[#q + 1] = { head = tr("mc.chg.diffs"), count = n == 1 and tr("mc.chg.count1") or tr("mc.chg.count", { n = n }) }
  for _, d in ipairs(view.diffs) do
    q[#q + 1] = { kind = "warn", text = d.text, right = p.size == "L" and d.kind or nil }
    if d.rest ~= "" and not small then q[#q + 1] = { text = d.rest } end
  end
  q[#q + 1] = { head = tr("mc.chg.todo") }
  if #view.todos == 0 then q[#q + 1] = { noTag = true, text = tr("mc.todo.none") } end
  for _, t in ipairs(view.todos) do
    local label = tr("mc.todo.step", { n = M.wizardStepNo(t.step) })
    q[#q + 1] = { tagText = tostring(t.n), text = t.text, id = t.id,
      action = { label = label, press = function() ctx.nav.push("wizard", { step = t.step }) end } }
  end
  q[#q + 1] = { noTag = true, text = "", id = "later", action = { label = tr("mc.btn.later"), press = function()
    st.later, st.saveLater = true, true
    ctx.rebuild()
  end } }
  return q
end

local function restoreFocus(st)
  local f = (st.focusKey and st.focusable[st.focusKey]) or st.firstButton
  if f and f.focus then pcall(f.focus, f) end
end

-- Adds up to n queued rows; the focus comes back once the last one is there.
local function addQueued(ctx, st, n)
  local q, i = st.queue, st.queuePos
  while i <= #q and n > 0 do
    local o = q[i]
    i = i + 1
    if o.head then
      local line = form.addLine(o.head)
      if o.count then ctx.W:setText(form.addStaticText(line, nil, ""), o.count) end
    else
      local row = addRow(ctx, st, o)
      if o.sum then st.sumRow, st.sumField = row, row.fields[1] end
      if o.slot then
        row.text = o.text
        st.rowFields[o.slot] = row
      end
      n = n - 1
    end
  end
  st.queuePos = i
  if i > #q then
    st.queue, st.queuePos = nil, nil
    restoreFocus(st)
  end
end

function M.title(ctx)
  return ctx.tr("mc.title")
end

function M.build(ctx, st)
  st.busy, st.errors, st.fixed = st.busy or {}, st.errors or {}, st.fixed or {}
  st.dirTodo = st.dirTodo or {}
  st.useIcons = icons.status("ok") ~= nil
  st.focusable, st.firstButton = {}, nil
  local Wm = use("ui/widgets.lua")
  Wm.dropHandles(st)
  st.rowHandle = Wm.handle(st, { st = st, rows = {} })
  CUR.h = st.rowHandle
  local view = st.nextView
  st.nextView = nil
  local info = ctx.modelInfo and ctx.modelInfo() or {}
  local rx = ctx.device and ctx.device.product and ctx.device.product.name
  st.idleText = (info.name and rx) and (info.name .. textLib.SEP .. rx) or (info.name or rx or "")
  st.statusShown = nil
  setStatus(ctx, st)
  ctx.engine:want(M.addrs(ctx), ctx.engine.VISIBLE)
  st.rebuildPending, st.justBuilt = false, true
  if not view then
    -- Plan and sender model now, the checks in the next wakeup and their rows in the build after it
    if st.record == nil then st.record = M.loadRecord(ctx) or false end
    st.plan = M.resolvePlan(ctx, st.record or nil)
    refreshSender(ctx, st)
    if st.later == nil then st.later = M.laterStored(st) end
    st.view, st.shape, st.dirty = nil, nil, true
    st.rowFields, st.sumField, st.sumRow = {}, nil, nil
    ctx.W:text(nil, ctx.tr("mc.checking"))
    return
  end
  st.view, st.shape, st.rev = view, view.shape, ctx.regs.rev
  st.rowFields, st.sumField, st.sumRow = {}, nil, nil
  st.queue = view.mode == "changes" and buildChanges(ctx, st, view) or buildChecks(ctx, st, view)
  st.queuePos = 1
  addQueued(ctx, st, M.ROWS_PER_CALL)
end

-- Updates texts in place; returns false when a text needs another number of lines (the caller rebuilds).
local function applyTexts(ctx, st, view)
  local tr, W = ctx.tr, ctx.W
  if view.mode ~= "checks" then return true end
  if st.sumRow then
    local s = summary(ctx, view.rows)
    if s ~= st.sumText then
      local lines = M.wrap(s, st.sumRow.textW)
      if #lines ~= #st.sumRow.fields then return false end
      st.sumText = s
      for k, l in ipairs(lines) do W:setText(st.sumRow.fields[k], l) end
    end
  end
  for i, r in ipairs(view.rows) do
    local f = st.rowFields[i]
    if f then
      if f.kind ~= r.kind and not f.icon then
        f.kind = r.kind
        W:setText(f.tag, tr(TAG[r.kind]))
      end
      local text = rowText(ctx, r)
      if f.text ~= text then
        local lines = M.wrap(text, f.textW)
        if #lines ~= #f.fields then return false end
        f.text = text
        for k, l in ipairs(lines) do W:setText(f.fields[k], l) end
      end
    end
  end
  return true
end

-- Work is spread: one wakeup reads the sender model, a later one rebuilds the view, so none hits the limit.
function M.wakeup(ctx, st)
  if st.rebuildPending or not st.plan then return end
  if st.justBuilt then
    st.justBuilt = false
    return
  end
  -- The rest of the rows first; texts and checks wait until all of them are there
  if st.queue then
    addQueued(ctx, st, M.ROWS_PER_CALL)
    return
  end
  if st.saveLater then
    st.saveLater = false
    M.storeLater(ctx, st)
    return
  end
  st.ticks = (st.ticks or 0) + 1
  setStatus(ctx, st)
  if st.recheck or st.ticks % M.REFRESH_TICKS == 0 then
    st.recheck = false
    refreshSender(ctx, st)
    st.dirty = true
    return
  end
  local stamp = ctx.probeResults and ctx.probeResults.rev or 0
  if not (st.dirty or st.rev ~= ctx.regs.rev or st.probeStamp ~= stamp) then return end
  st.dirty, st.rev, st.probeStamp = false, ctx.regs.rev, stamp
  local view = M.view(ctx, st)
  st.view = view
  if view.shape ~= st.shape or not applyTexts(ctx, st, view) then
    st.nextView = view
    st.rebuildPending = true
    ctx.rebuild()
  end
end

function M.leave(ctx, st)
  local W = use("ui/widgets.lua")
  W.dropHandles(st.dlgOwner)
  W.dropHandles(st)
end

return M
