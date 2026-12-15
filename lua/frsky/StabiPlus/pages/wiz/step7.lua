-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Wizard summary (last step): skipped and next steps, what changed, optional sender channel names and final backup.
local kit = use("pages/wiz/stepkit.lua")
local backup = use("core/backup.lua")
local store = use("core/store.lua")

-- The frame's "Weiter" on this last step is "Sichern & fertig"; "Ohne Sichern beenden" is a button of the step.
local M = { titleKey = "wizb.s7.title", nextLabel = "wizb.s7.save" }

M.BACKUP_DIR = "data/backups/"
local NL = string.char(10)
local MAX_DIALOG_ROWS = 10

-- Sender channel names; Ethos channels are 0-based and every call is guarded because a model may lack the channel.
M.SAVE_MAX_S = 60
M.names = {}

function M.names.get(ch)
  local ok, c = pcall(model.getChannel, ch - 1)
  if not ok or c == nil then return nil end
  local okName, name = pcall(function() return c:name() end)
  if okName then return name end
  return nil
end

function M.names.set(ch, name)
  local ok, c = pcall(model.getChannel, ch - 1)
  if not ok or c == nil then return false end
  local okSet = pcall(function() c:name(name) end)
  return okSet
end

function M.title(ctx, st)
  return ctx.tr("wizb.s7.title")
end

-- Stabilized channels whose sender name differs from the plan name.
function M.nameList(ctx, st)
  local p = kit.plan(ctx, st)
  local list = {}
  if not p then return list end
  for ch = 1, 24 do
    local c = p.channels[ch]
    if c and c.stab then
      local new = kit.shortName(ctx.tr, c)
      local old = M.names.get(ch)
      if old ~= nil and new ~= "" and old ~= new then list[#list + 1] = { ch = ch, old = old, new = new } end
    end
  end
  return list
end

-- Snapshot from the frame: backup text, list of {addr, word} or a map addr -> word.
local function snapshotEntries(snap)
  if type(snap) == "string" then return backup.parse(snap).entries end
  if type(snap) ~= "table" then return nil end
  if snap.entries then return snap.entries end
  local list = {}
  if snap[1] and type(snap[1]) == "table" then
    for _, e in ipairs(snap) do list[#list + 1] = { addr = e.addr or e[1], word = e.word or e[2] } end
    return list
  end
  -- Plain sort of the keys: a Lua comparator inside table.sort counts on the radio even in wakeup.
  local addrs = {}
  for addr, word in pairs(snap) do
    if type(addr) == "number" and type(word) == "number" then addrs[#addrs + 1] = addr end
  end
  table.sort(addrs)
  for i, addr in ipairs(addrs) do list[i] = { addr = addr, word = snap[addr] } end
  return list
end

local function valueText(tr, def, v)
  if v == nil then return "?" end
  if def.kind == "choice" then
    for _, o in ipairs(def.options or {}) do
      if o.value == v then return tr(o.labelKey, o.params) end
    end
  end
  return tostring(v) .. (def.unit and (" " .. def.unit) or "")
end

-- Changes from the pre-wizard snapshot to the receiver now, plus the calibration and names done in this run.
function M.changes(ctx, st)
  local tr = ctx.tr
  local out = {}
  local snap = st.snapshot or (st.wiz and st.wiz.snapshot)
  -- The setup's snapshot is a map addr -> word: compared as it is, without a sorted copy
  local plain = type(snap) == "table" and snap.entries == nil and type(snap[1]) ~= "table"
  local entries = not plain and snapshotEntries(snap) or nil
  if (plain or entries) and ctx.layout then
    local diff = plain and backup.diffMap(ctx.layout, ctx.regs, snap) or backup.diff(ctx.layout, ctx.regs, entries)
    for _, c in ipairs(diff) do
      -- diff compares against the backup, so "new" is the snapshot and "old" is the receiver now
      if c.old ~= nil then
        local def = c.def
        local label = tr(def.labelKey, def.labelParams)
        -- Stabilizer, quick mode, wing, mount and angles read the same in both groups without the group number
        if (def.group == 1 or def.group == 2) and def.labelParams == nil then
          label = tr("wizb.s7.inGroup", { label = label, g = def.group })
        end
        out[#out + 1] = tr("wizb.s7.change", { label = label,
          old = valueText(tr, def, c.new), new = valueText(tr, def, c.old) })
      end
    end
  end
  local s5 = st.s5
  if s5 and s5.steps then
    local done = {}
    for n = 1, 3 do
      if s5.steps[n].state == "done" then
        local name = tr("wizb.s5.step" .. n)
        if s5.steps[n].small then name = name .. " (" .. tr("wizb.s5.st.small") .. ")" end
        done[#done + 1] = name
      end
    end
    if #done > 0 then out[#out + 1] = tr("wizb.s7.cali", { list = table.concat(done, ", ") }) end
  end
  local s7 = st.s7
  if s7 and s7.namesDone and s7.namesDone > 0 then out[#out + 1] = tr("wizb.s7.names.done", { n = s7.namesDone }) end
  return out
end

M.NEXT_STEPS = { "failsafe", "gain", "cali6", "trim" }
local NOTE_ICON = { warn = "warn", todo = "open" }

-- Skipped steps as warnings, then what is left to do before the first flight (the mixes only if their step was skipped).
function M.notes(ctx, st)
  local tr = ctx.tr
  local out = {}
  local skipped = st.wiz and st.wiz.skipped or {}
  local radioSkipped = false
  for n = 1, 16 do
    local sk = skipped[n]
    if sk then
      out[#out + 1] = { kind = "warn", text = tr("wizb.s7.skipped", { name = sk.title or tostring(n) }) }
      if sk.id == "radio" then radioSkipped = true end
    end
  end
  out[#out + 1] = { kind = "head", text = tr("wizb.s7.next") }
  if radioSkipped then out[#out + 1] = { kind = "todo", text = tr("wizb.s7.next.mixes") } end
  for _, k in ipairs(M.NEXT_STEPS) do out[#out + 1] = { kind = "todo", text = tr("wizb.s7.next." .. k) } end
  return out
end

-- Text column beside the model picture; wakeup (layout) and paint must agree on it.
local function columns(ctx, st, a)
  local p = kit.plan(ctx, st)
  local picW = 0
  if p and p.image and ctx.plane and a.h >= 60 then picW = math.floor(a.w * 0.4) end
  return picW, a.w - picW - (picW > 0 and 10 or 0), p
end

-- Notes wrap (texts about flying are never cut); measured here in wakeup, paint only draws the stored lines.
local function noteLayout(ctx, st, s)
  local a = kit.area(ctx, st)
  local _, textW = columns(ctx, st, a)
  local notes = M.notes(ctx, st)
  local texts = { a.x, a.y, a.w, a.h, textW }
  for _, n in ipairs(notes) do texts[#texts + 1] = n.kind .. ":" .. n.text end
  local key = table.concat(texts, "|")
  local L = s.noteLay
  if L and L.key == key and L.tr == ctx.tr and L.profile == ctx.profile then return false end
  kit.font(ctx, "small")
  local icon = math.max(8, kit.lineH() - 4)
  local items = {}
  for i, n in ipairs(notes) do
    local font = n.kind == "head" and "label" or "small"
    local inset = NOTE_ICON[n.kind] and (icon + 4) or 0
    kit.font(ctx, font)
    -- 4 px slack: summed word widths round below the measured line
    items[i] = { font = font, inset = inset, icon = NOTE_ICON[n.kind],
      lines = kit.breakLines(kit.words(n.text), textW - inset - 4) }
  end
  s.noteLay = { key = key, tr = ctx.tr, profile = ctx.profile, icon = icon, items = items, textW = textW }
  return true
end

-- Built once per layout (the whitelist costs over a thousand instructions); in ctx.cache, which app.close empties.
local function watchAddrs(ctx)
  local L = ctx.layout
  if not (L and L.whitelist) then return {} end
  local c = ctx.cache
  if not c then
    c = {}
    ctx.cache = c
  end
  local w = c.s7watch
  if not (w and w.layout == L) then
    w = { layout = L, list = (L.whitelist(L.scope())) }
    c.s7watch = w
    return w.list, true
  end
  return w.list
end

-- Ethos keeps every callback for good: these module-level functions reach the step only through a slot's handle.
local function namesGet(h)
  return h.s and h.s.namesOn and 1 or 0
end

-- A press on the form means the modal names dialog is gone; RTN closes it without a button action (sim pass 4).
local function dialogGone(s)
  if not s.dialogOpen then return end
  s.dialogOpen, s.namesOn, s.namesList = false, false, nil
end

local function namesSet(h, _, v)
  local s = h.s
  if not s then return end
  dialogGone(s)
  s.focusKey = "toggle"
  if v == 1 and not s.namesOn then
    s.askNames = true
  elseif v == 0 then
    s.namesOn = false
  end
end

local function finishPress(h)
  if not h.s then return end
  dialogGone(h.s)
  h.s.action = "finish"
end

-- The summary paints only what fits ("... and 8 more", sim pass 10 X14): the whole list gets a paged view of its own.
local function allPress(h)
  if not h.s then return end
  dialogGone(h.s)
  h.s.viewReq = "all"
end

local function summaryPress(h)
  if h.s then h.s.viewReq = "summary" end
end

local function pagePress(h, d)
  local s = h.s
  if not (s and s.allLay) then return end
  s.page = math.max(1, math.min(#s.allLay.pages, (s.page or 1) + d))
  s.pageFocus = d < 0 and "prev" or "next"
  if lcd.invalidate then lcd.invalidate() end
end

-- Coming back from an earlier step starts on the summary, not on the list view left open before.
function M.enter(ctx, st)
  local s = st.s7
  if s then s.view, s.viewReq, s.allLay = nil, nil, nil end
end

-- Back to the summary instead of the wizard's leave question while the list view is open.
function M.back(ctx, st)
  local s = st.s7
  if not (s and s.view == "all") then return false end
  s.viewReq = "summary"
  return true
end

local function buildAll(ctx, st, s, h)
  local tr, p = ctx.tr, ctx.profile
  local backText = tr("wizb.s7.summary")
  local bw = kit.buttonW(ctx, backText)
  local aw = math.max(p.touch, kit.buttonW(ctx, ">"))
  local cols = { { x = p.pad, w = bw }, { x = p.w - p.pad - 2 * aw - p.gap, w = aw }, { x = p.w - p.pad - aw, w = aw } }
  local line, rects = ctx.W:row("", cols)
  s.fields.summary = kit.button(line, rects[1], backText, kit.slot("wiz.s7.summary", h, summaryPress))
  s.fields.prev = kit.button(line, rects[2], "<", kit.slot("wiz.s7.prev", h, pagePress, -1))
  s.fields.next = kit.button(line, rects[3], ">", kit.slot("wiz.s7.next", h, pagePress, 1))
  local f = s.fields[s.pageFocus or "summary"] or s.fields.summary
  kit.focus(st, f)
  return 1
end

-- The dialog outlives rebuilds, so its handle comes from kit.dialogHandle and is emptied on leave.
local function namesAction(h, apply)
  local s = h.s
  if not s then return true end
  s.dialogOpen = false
  if apply then s.applyNames = s.namesList else s.namesOn = false end
  s.namesList = nil
  return true
end

function M.build(ctx, st, W)
  local tr = ctx.tr
  local s = kit.state(st, "s7")
  s.fields = {}
  s.cache = {}
  if s.namesOn == nil then s.namesOn = false end
  local h = kit.handle(st, { s = s })
  if s.view == "all" then return buildAll(ctx, st, s, h) end
  local line = form.addLine(tr("wizb.s7.names"))
  -- A width from the "Aus" text left Ethos no room for the value next to the arrow ("...")
  local slots = form.getFieldSlots(line, { 0, math.floor(ctx.profile.fieldW * 0.6) })
  s.fields.names = form.addStaticText(line, slots[1], "")
  s.onOff = s.onOff or { { tr("opt.off"), 0 }, { tr("opt.on"), 1 } }
  s.fields.toggle = form.addChoiceField(line, slots[2], s.onOff, kit.slot("wiz.s7.names.get", h, namesGet),
    kit.slot("wiz.s7.names.set", h, namesSet))
  local p = ctx.profile
  local finishText, allText = tr("wizb.s7.finish"), tr("wizb.s7.all")
  local fw, aw = kit.buttonW(ctx, finishText), kit.buttonW(ctx, allText)
  local room = p.w - 2 * p.pad - p.gap
  if fw + aw > room then fw, aw = math.floor(room * fw / (fw + aw)), math.floor(room * aw / (fw + aw)) end
  local l2, sl = ctx.W:row("", { { x = p.pad, w = fw }, { x = p.w - p.pad - aw, w = aw } })
  s.fields.finish = kit.button(l2, sl[1], finishText, kit.slot("wiz.s7.finish", h, finishPress))
  s.fields.all = kit.button(l2, sl[2], allText, kit.slot("wiz.s7.all", h, allPress))
  kit.setEnabled(s.fields.all, s.cache, "all", s.list ~= nil and #s.list > 0)
  if s.focusKey == "toggle" then kit.focus(st, s.fields.toggle) end
  if s.focusKey == "all" and s.list and #s.list > 0 then kit.focus(st, s.fields.all) end
  return 2
end

local function askNames(ctx, st, s)
  local tr = ctx.tr
  local list = M.nameList(ctx, st)
  if #list == 0 then
    s.namesOn = false
    s.msg = { kind = "info", text = tr("wizb.s7.names.none") }
    return
  end
  local rows = { tr("wizb.s7.names.model", { name = (ctx.modelInfo and ctx.modelInfo().name) or "" }) }
  for i, r in ipairs(list) do
    if i > MAX_DIALOG_ROWS then
      rows[#rows + 1] = tr("wizb.s7.names.more", { n = #list - MAX_DIALOG_ROWS })
      break
    end
    rows[#rows + 1] = tr("wizb.s7.names.row", { ch = r.ch, old = r.old, new = r.new })
  end
  s.dialogOpen = true
  s.namesList = list
  local h = kit.dialogHandle(st, { s = s })
  ctx.dialog({
    title = tr("wizb.s7.names.title"),
    message = table.concat(rows, NL),
    buttons = {
      { label = tr("wizb.cancel"), action = kit.slot("wiz.s7.dlg.cancel", h, namesAction, false) },
      { label = tr("wizb.s7.names.apply", { n = #list }), action = kit.slot("wiz.s7.dlg.apply", h, namesAction, true) },
    },
  })
end

-- Stores plan and sender channels so the model check can later tell whether the setup changed. Over several
-- wakeups (store.saveJob, s.recordJob): true when done; a 64-channel record took about 28000 instructions in one.
local function saveRecord(ctx, st, s)
  if not s.recordJob then
    local p = kit.plan(ctx, st)
    if not (p and p.input and ctx.fs and ctx.modelInfo and ctx.radio) then return true end
    local lib = ctx.store or store
    local tested = st.wiz and st.wiz.dirTested
    local ok, job = pcall(function()
      local info = ctx.modelInfo()
      local rec = lib.record(p.input, ctx.radio:channels(), tested)
      -- A run that never reached the direction test keeps the stored answer (store.saveJob merges)
      if tested == nil then rec.dirTested = nil end
      return lib.saveJob(ctx.fs, info.path or info.name, rec, { date = ctx.dateText })
    end)
    if not ok then
      print("StabiPlus: plan record not saved: " .. tostring(job))
      return true
    end
    s.recordJob = job
    return false
  end
  local done, err = s.recordJob.step()
  if done == nil then return false end
  s.recordJob = nil
  if not done then print("StabiPlus: plan record not saved: " .. tostring(err)) end
  return true
end

local function applyNames(ctx, st, s, list)
  local okCount, failed = 0, 0
  -- The frame's reset puts the old names back too (wz.renamed: first name before the wizard, per channel).
  local wz = st.wiz
  for _, r in ipairs(list) do
    if M.names.set(r.ch, r.new) then
      okCount = okCount + 1
      if wz then
        wz.renamed = wz.renamed or {}
        if wz.renamed[r.ch] == nil then wz.renamed[r.ch] = r.old end
      end
    else
      failed = failed + 1
    end
  end
  s.namesDone = (s.namesDone or 0) + okCount
  s.namesOn = okCount > 0
  if failed > 0 then
    s.msg = { kind = "warn", text = ctx.tr("wizb.s7.names.failed", { n = failed }) }
  end
  -- The record of step 3 holds the old names; without a new one the model check reports a changed assignment
  if okCount > 0 and not s.stage then s.stage = "record" end
end

-- Leaves through the frame (it owns the exit), or through nav when the step runs without the frame.
local function complete(ctx, st, s)
  s.finished = true
  local done = s.doneCb
  s.doneCb = nil
  if done then
    done(true)
  elseif st.wiz then
    st.wiz.leaveReq = true
  elseif ctx.nav and ctx.nav.back then
    ctx.nav.back()
  end
end

local function saveFailed(s, text)
  s.msg = { kind = "warn", text = text }
  s.stage, s.thenFinish = nil, nil
  local done = s.doneCb
  s.doneCb = nil
  if done then done(false) end
end

-- Never overwrites an older backup: <model>_wizard.csv, then _02, _03 ...
function M.backupPath(ctx)
  local name = "model"
  if ctx.modelInfo then
    local ok, info = pcall(ctx.modelInfo)
    if ok and info and info.name and info.name ~= "" then name = info.name end
  end
  local base = M.BACKUP_DIR .. store.fileName(name) .. "_wizard"
  local path = base .. ".csv"
  local exists = ctx.fs and ctx.fs.exists
  local i = 1
  while exists and exists(path) do
    if i >= 99 then return nil end -- all names taken: never overwrite an older backup
    i = i + 1
    path = string.format("%s_%02d.csv", base, i)
  end
  return path
end

local function writeBackup(ctx, s)
  local tr = ctx.tr
  local dev = ctx.device or {}
  local info = (ctx.modelInfo and ctx.modelInfo()) or {}
  local text, res = backup.serialize(ctx.layout, ctx.regs, nil, { script = APP_VERSION, family = dev.family,
    product = dev.id, name = dev.product and dev.product.name, fw = dev.fwText, model = info.name })
  if res and #res.missing > 0 then
    saveFailed(s, tr("wizb.s7.saveFailed", { reason = tr("wizb.reason.timeout") }))
    return false
  end
  local path = M.backupPath(ctx)
  if not path then
    saveFailed(s, tr("wizb.s7.saveFailed", { reason = M.BACKUP_DIR }))
    return false
  end
  local ok, err = ctx.fs.write(path, text)
  if ok == false then
    saveFailed(s, tr("wizb.s7.saveFailed", { reason = tostring(err or "") }))
    return false
  end
  s.savedPath = path
  s.msg = { kind = "ok", text = tr("wizb.s7.saved", { file = path }) }
  return true
end

-- One heavy part per wakeup (backup file, plan record, plan reload): together they exceed the instruction budget.
local function saveStep(ctx, st, s)
  local stage = s.stage
  if stage == "queued" then
    s.stage = "backup"
  elseif stage == "backup" then
    if writeBackup(ctx, s) then s.stage = "record" end
  elseif stage == "record" then
    if saveRecord(ctx, st, s) then s.stage = "reload" end
  else
    s.stage = nil
    if ctx.reloadPlan then pcall(ctx.reloadPlan) end
    if s.thenFinish then
      s.thenFinish = nil
      complete(ctx, st, s)
    end
  end
end

-- Re-reads every register first, so the backup holds what the receiver has now and not a stale cache.
local function startSave(ctx, st, s)
  local tr = ctx.tr
  s.saving, s.saveStart = true, ctx.clock and ctx.clock() or 0
  s.msg = { kind = "info", text = tr("wizb.s7.saving") }
  local addrs = watchAddrs(ctx)
  ctx.jobs.readAll(ctx.engine, addrs, function(failed)
    s.saving = false
    if #failed > 0 then
      saveFailed(s, tr("wizb.s7.saveFailed", { reason = tr("wizb.reason.timeout") }))
      return
    end
    -- The read callback runs inside the engine tick, so the file is written from the next wakeup on
    s.stage, s.thenFinish = "queued", true
  end)
end

local function allKey(a, list)
  return table.concat({ a.x, a.y, a.w, a.h, #list }, "|")
end

-- Pages of the whole change list for the area below the view's one form line; wrapped here, paint only draws.
local function allLayout(ctx, st, s)
  local a = kit.area(ctx, st)
  local list = s.list or {}
  local key = allKey(a, list)
  local L = s.allLay
  if L and L.key == key and L.list == list and L.tr == ctx.tr then return false end
  kit.font(ctx, "label")
  local room = a.h - kit.lineH() - 2
  kit.font(ctx, "small")
  local lh = kit.lineH()
  local pages, cur, used = {}, {}, 0
  for _, text in ipairs(list) do
    local lines = kit.breakLines(kit.words(text), a.w - lh - 4)
    local h = #lines * lh
    if #cur > 0 and used + h > room then
      pages[#pages + 1] = cur
      cur, used = {}, 0
    end
    cur[#cur + 1] = lines
    used = used + h
  end
  pages[#pages + 1] = cur
  s.allLay = { key = key, list = list, tr = ctx.tr, pages = pages, lh = lh }
  s.page = math.max(1, math.min(#pages, s.page or 1))
  return true
end

-- An arrow that locks under the wheel would pass the focus on, so it moves to the other arrow or the summary button.
local function allWakeup(ctx, st, s)
  if allLayout(ctx, st, s) and lcd.invalidate then lcd.invalidate() end
  local f = s.fields
  if not (f and f.prev) then return end
  local n = #s.allLay.pages
  local canPrev, canNext = s.page > 1, s.page < n
  kit.setEnabled(f.prev, s.cache, "prev", canPrev)
  kit.setEnabled(f.next, s.cache, "next", canNext)
  if s.pageFocus == "next" and not canNext then
    s.pageFocus = canPrev and "prev" or "summary"
    kit.focus(st, f[s.pageFocus])
  elseif s.pageFocus == "prev" and not canPrev then
    s.pageFocus = canNext and "next" or "summary"
    kit.focus(st, f[s.pageFocus])
  end
end

function M.wakeup(ctx, st)
  local s = kit.state(st, "s7")
  -- One expensive part per wakeup (every call under 10000 instructions, user rule 30.11.2026): the address list, the
  -- change list and the note layout cost a few thousand each; together they took over 15000
  local busy = false
  -- A receiver that stopped answering must not lock the wizard: the read gives up like the first read (60 s).
  if s.saving and ctx.clock and ctx.engine and ctx.clock() - (s.saveStart or 0) > M.SAVE_MAX_S then
    ctx.engine:clear("offline")
  end
  if ctx.engine then
    local list, built = watchAddrs(ctx)
    ctx.engine:want(list)
    busy = built == true
  end
  if s.viewReq then
    local v = s.viewReq
    s.viewReq = nil
    if v == "all" then
      s.list = s.list or M.changes(ctx, st)
      s.view, s.page, s.pageFocus = "all", 1, nil
    else
      s.view, s.focusKey = nil, "all"
    end
    s.allLay = nil
    if ctx.rebuild then ctx.rebuild() end
    return
  end
  if s.view == "all" then allWakeup(ctx, st, s) end
  if s.askNames then
    s.askNames = false
    askNames(ctx, st, s)
  end
  if s.applyNames then
    local list = s.applyNames
    s.applyNames = nil
    applyNames(ctx, st, s, list)
  elseif s.stage then
    saveStep(ctx, st, s)
  elseif s.action and not s.saving and not s.dialogOpen then
    local action = s.action
    s.action = nil
    if action == "save" then
      startSave(ctx, st, s)
    else
      s.stage, s.thenFinish = "record", true
    end
  elseif not busy and not s.saving and kit.now(ctx) >= (s.listAt or 0) then
    local rev = ctx.regs and ctx.regs.rev
    if rev ~= s.rev or s.namesDone ~= s.namesSeen then
      -- The diff over all registers is expensive and rev moves with every read, so it runs at most twice a second
      s.listAt = kit.now(ctx) + 0.5
      s.rev = rev
      s.namesSeen = s.namesDone
      s.list = M.changes(ctx, st)
      busy = true
      if lcd.invalidate then lcd.invalidate() end
    end
  end
  if s.fields and s.view ~= "all" then
    local text = ""
    -- Short form: the long one ran into the line label on 480
    if s.namesDone and s.namesDone > 0 then text = ctx.tr("wizb.s7.names.set", { n = s.namesDone }) end
    kit.setText(s.fields.names, s.cache, "names", text)
    kit.setEnabled(s.fields.finish, s.cache, "finish", not (s.saving or s.stage))
    kit.setEnabled(s.fields.all, s.cache, "all", s.list ~= nil and #s.list > 0)
    if not busy and noteLayout(ctx, st, s) and lcd.invalidate then lcd.invalidate() end
  end
end

local function badges(ctx, p)
  local channels = p.channels or {}
  -- Plain sort of the channel numbers: a Lua comparator inside table.sort counts on the radio.
  local chs = {}
  for ch, c in pairs(channels) do
    if c.surface and (c.stab or c.aux or c.func == "flap") then chs[#chs + 1] = ch end
  end
  table.sort(chs)
  local list = {}
  for i, ch in ipairs(chs) do
    local c = channels[ch]
    local reversed = false
    if c.stab and c.group then
      reversed = kit.value(ctx, "g" .. c.group .. ".ch" .. ch .. ".dir") == 0xFF
    end
    list[i] = { ch = ch, surface = c.surface, status = c.stab and "stab" or "aux", reversed = reversed }
  end
  return list
end

local function paintAll(ctx, s, a)
  local L = s.allLay
  if not (L and L.key == allKey(a, s.list or {})) then return end
  local pal = kit.pal(ctx)
  local maxY = a.y + a.h
  kit.font(ctx, "label")
  kit.color(pal.text)
  local head = ctx.tr("wizb.s7.allHead", { n = #(s.list or {}), page = s.page or 1, pages = #L.pages })
  local y = a.y + kit.text(a.x, a.y, head, a.w, maxY) + 2
  kit.font(ctx, "small")
  for _, lines in ipairs(L.pages[s.page or 1] or {}) do
    kit.icon(ctx, "ok", a.x, y + 2, L.lh - 4)
    kit.color(pal.text)
    y = y + kit.drawLines(a.x + L.lh + 4, y, lines, maxY)
  end
end

function M.paint(ctx, st)
  local s = kit.state(st, "s7")
  local a = kit.area(ctx, st)
  kit.font(ctx, "small")
  local lh = kit.lineH()
  if a.h < lh or a.w < 40 then return end
  if s.view == "all" then
    paintAll(ctx, s, a)
    return
  end
  local tr = ctx.tr
  local pal = kit.pal(ctx)
  local picW, textW, p = columns(ctx, st, a)
  local maxY = a.y + a.h
  local y = a.y
  if s.msg then
    kit.font(ctx, "small")
    kit.icon(ctx, s.msg.kind == "ok" and "ok" or (s.msg.kind == "warn" and "warn" or "open"), a.x, y + 2, lh - 4)
    kit.color(pal.text)
    y = y + kit.text(a.x + lh, y, s.msg.text, textW - lh, maxY)
  end
  -- Skipped steps and next steps come before the change list: they are what the pilot still has to act on
  local N = s.noteLay
  if N and N.textW == textW then
    for _, it in ipairs(N.items) do
      kit.font(ctx, it.font)
      local ih = kit.lineH()
      if y + ih > maxY then break end
      if it.icon then kit.icon(ctx, it.icon, a.x, y + 2, N.icon) end
      kit.color(pal.text)
      y = y + kit.drawLines(a.x + it.inset, y, it.lines, maxY)
    end
    y = y + 4
  end
  local list = s.list or {}
  kit.font(ctx, "label")
  kit.color(pal.text)
  local head = #list > 0 and tr("wizb.s7.changes", { n = #list }) or tr("wizb.s7.none")
  y = y + kit.text(a.x, y, head, textW, maxY)
  kit.font(ctx, "small")
  local rowH = kit.lineH()
  for i, text in ipairs(list) do
    local rest = #list - i
    if y + 2 * rowH > maxY and rest > 0 then
      kit.color(pal.text2)
      kit.text(a.x, y, tr("wizb.s7.more", { n = rest + 1 }), textW, maxY)
      break
    end
    if y + rowH > maxY then break end
    kit.icon(ctx, "ok", a.x, y + 2, rowH - 4)
    kit.color(pal.text)
    y = y + kit.text(a.x + rowH, y, text, textW - rowH, maxY)
  end
  if picW > 0 then
    ctx.plane:draw(p.image, a.x + a.w - picW, a.y, badges(ctx, p), picW, a.h)
  end
end

function M.canNext(ctx, st)
  local s = kit.state(st, "s7")
  return not (s.saving or s.stage)
end

-- "Sichern & fertig": the frame waits until the backup is written, then leaves the wizard.
function M.onNext(ctx, st, done)
  local s = kit.state(st, "s7")
  if s.finished then return true end
  dialogGone(s)
  s.doneCb = done
  s.action = "save"
  return "wait"
end

function M.event(ctx, st, category, value, x, y)
  return nil
end

return M
