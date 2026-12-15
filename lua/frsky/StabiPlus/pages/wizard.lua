-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Setup wizard frame: safety check with backup and snapshot, the steps of one flow plus the summary, exit with keep or reset.
local common = use("pages/wiz/common.lua")
local widgets = use("ui/widgets.lua")
local i18n = use("ui/i18n.lua")

local M = {}

-- Reading the snapshot gives up after this long (a slow receiver with 1.2 s latency took 48 s).
M.READ_MAX_S = 60
-- Lua RAM a step needs before it loads (step 3 took about 150 KB at once, X18RS 26.1.2); below it the step stays.
M.MEM_STEP = 200 * 1024

local function roomForNext(ctx, st)
  if st.wiz.step + 1 > #st.wiz.flow.files or not ctx.enoughMemory then return true end
  return ctx.enoughMemory(M.MEM_STEP)
end

-- One question per page like the Ethos model wizard: the tail (with the Ethos tail pictures) comes first.
M.STEP_FILES = { "pages/wiz/step1.lua", "pages/wiz/step2.lua", "pages/wiz/step3.lua", "pages/wiz/step_sender.lua",
  "pages/wiz/step4.lua", "pages/wiz/step5.lua", "pages/wiz/step6.lua", "pages/wiz/step7.lua" }
-- Step numbers by name, for pages that jump into the wizard (nav param step = number or one of these names).
M.STEP_IDS = { wing = 1, mount = 2, plan = 3, radio = 4, dir = 5, cali = 6, gain = 7, finish = 8 }
-- Modules a step file pulls in; compiling one counts against the radio's budget, so each gets a wakeup of its own.
M.STEP_DEPS = { [3] = { "pages/wiz/apply.lua" }, [4] = { "pages/wiz/stepkit.lua", "core/mixlink.lua" }, [5] = { "pages/wiz/stepkit.lua" },
  [6] = { "pages/wiz/stepkit.lua" }, [7] = { "pages/wiz/stepkit.lua" }, [8] = { "pages/wiz/stepkit.lua" } }
M.NUMBERED = 7
-- Einrichten (start page, nav param flow = "setup"): Modellart with the servo plan from the sender's channel names,
-- Einbaulage (Weiter writes the plan), Schalter, Ruder-Richtung, Knueppelweg, summary. Gain stays at the FrSky
-- default and is tuned in flight (decision 6.12.2026); the full flow stays for Experte.
M.SETUP_FILES = { "pages/wiz/step_type.lua", "pages/wiz/step2.lua", "pages/wiz/step_sender.lua", "pages/wiz/step4.lua",
  "pages/wiz/step5.lua", "pages/wiz/step7.lua" }
M.FLOWS = {
  full = { files = M.STEP_FILES, ids = M.STEP_IDS, deps = M.STEP_DEPS, numbered = M.NUMBERED },
  setup = { files = M.SETUP_FILES, ids = { type = 1, mount = 2, radio = 3, dir = 4, cali = 5, finish = 6 },
    deps = { [2] = { "pages/wiz/apply.lua" }, [3] = { "pages/wiz/stepkit.lua", "core/mixlink.lua" },
      [4] = { "pages/wiz/stepkit.lua" }, [5] = { "pages/wiz/stepkit.lua" }, [6] = { "pages/wiz/stepkit.lua" } },
    numbered = 5, write = 2 },
}
-- Text groups (ui/i18n.lua) of the wizard and its steps, one compile per wakeup: ahead in the idle wakeups of the
-- safety page and the snapshot read, else with the step's modules.
M.TEXT_GROUPS = { "wiz", "wizb", "opt", "role", "lbl", "check", "fm" }
M.BACKUP_DIR = "data/backups/"
M.BACKUP_SUFFIX = "_pre-wizard"

-- Never overwrites an older pre-wizard backup: <model>_pre-wizard_<date>.csv, then _02, _03 ...; only the newest
-- KEEP_AUTO of these stay (pruned after a successful write). nil when all 99 names are taken: nothing is written.
function M.backupPath(ctx)
  local base = M.BACKUP_DIR .. common.fileBase(ctx) .. M.BACKUP_SUFFIX
  if ctx.dateText then base = base .. "_" .. ctx.dateText() end
  if not (ctx.fs and ctx.fs.exists) then return base .. ".csv" end
  return ctx.backup.freePath(ctx.fs, base)
end

-- Placeholder so the wizard stays usable while a step file is missing or broken.
local function missingStep(n, path)
  local S = { missing = true }
  function S.title(ctx) return ctx.tr("wiz.missing", { n = n }) end
  function S.build(ctx)
    form.addLine(ctx.tr("wiz.missing", { n = n }))
    form.addLine(ctx.tr("wiz.missingFile", { file = path }))
    return 2
  end
  return S
end

local function loadStep(wz, n)
  local path = wz.flow.files[n]
  local ok, mod = pcall(use, path)
  if ok and type(mod) == "table" and type(mod.build) == "function" then return mod end
  print("StabiPlus: wizard step " .. tostring(n) .. " unavailable: " .. tostring(mod))
  return missingStep(n, path)
end

local function init(ctx, st)
  local flow = M.FLOWS[st.params and st.params.flow] or M.FLOWS.full
  local wz = st.wiz
  if wz then
    -- A state handed in from outside (tests, older state) runs the flow of the params
    wz.flow = wz.flow or flow
    return wz
  end
  wz = { phase = "safety", step = 1, safe = false, nav = {}, skipped = {}, flow = flow }
  -- The model check jumps straight to a step (params.step); the safety check and snapshot still come first
  local p = st.params and st.params.step
  local want = flow.ids[p] or tonumber(p)
  if want and want >= 1 and want <= #flow.files then wz.startStep = math.floor(want) end
  st.wiz = wz
  -- The app wakes ctx.dialogs; without it the frame keeps and wakes its own queue.
  wz.ownDlg = ctx.dialogs == nil
  st.dlg = ctx.dialogs or widgets.dialogs()
  wz.backupPath = M.backupPath(ctx)
  return wz
end

local function stepTitle(ctx, st, mod)
  local t = mod and mod.title
  if type(t) == "function" then
    local ok, s = pcall(t, ctx, st)
    if ok and s then return tostring(s) end
    return ""
  end
  return t and tostring(t) or ""
end

local function headTitle(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  if wz.phase ~= "steps" or not wz.mod then return tr("wiz.title") end
  local name = stepTitle(ctx, st, wz.mod)
  local total = wz.flow.numbered
  if wz.step > total then return tr("wiz.headDone", { total = total, name = name }) end
  return tr("wiz.head", { n = wz.step, total = total, name = name })
end

function M.title(ctx, st)
  init(ctx, st)
  return headTitle(ctx, st)
end

-- The app owns the window title (title and status); the frame only puts the step name into it.
local function header(ctx, st)
  local wz = st.wiz
  wz.header = ctx.header
  if wz.header and wz.header.title then wz.header:title(headTitle(ctx, st)) end
end

---------------------------------------------------------------------------------------------------------------------
-- Safety check before the first write

-- Ethos keeps every callback for good: these module-level functions reach the wizard only through a slot's handle.
local function safeGet(h)
  return h.wz and h.wz.safe and 1 or 0
end

local function safeSet(h, _, v)
  if h.wz then h.wz.safe = v == 1 end
end

-- Taken only on the page that shows the button: a press queued while reading must not start a second run later.
local function startPress(h, req)
  if h.wz and h.wz.safe and h.wz.phase == "safety" then h.wz.startReq = req end
end

local function retryPress(h)
  local w = h.wz
  if w and w.phase == "failed" then w.startReq = "backup" end
end

local function navPress(h, req)
  if h.wz then h.wz.navReq = req end
end

-- Dialog actions: the handle outlives rebuilds (widgets.dialogHandle) and is emptied on leave.
local function exitAction(h, what)
  if not h.wz then return true end
  if what == "reset" then h.wz.restoreReq = true elseif what == "keep" then h.wz.leaveReq = true end
  return true
end

-- The skip question belongs to the step it was asked on (h.step); the wakeup checks that it is still shown.
local function skipAction(h)
  if h.wz then h.wz.skipReq = h.step end
  return true
end

local function buildSafety(ctx, st)
  local wz, tr, p, W = st.wiz, ctx.tr, ctx.profile, ctx.W
  -- Line labels are cut at the value column without wrapping, so sentences get full-width text rows
  W:text(nil, tr("wiz.safe.title"))
  -- The full condition ("... or motor locked") wraps over its own lines; the switch sits on a short line below it
  W:para(tr("wiz.safe.confirm"))
  local line = form.addLine(tr("wiz.safe.confirmed"))
  local slots = form.getFieldSlots(line, { p.chW })
  local h = widgets.handle(st, { wz = wz })
  wz.onOff = wz.onOff or { { tr("opt.off"), 0 }, { tr("opt.on"), 1 } }
  wz.confirmField = form.addChoiceField(line, slots[1], wz.onOff, widgets.slot("wiz.safe.get", h, safeGet),
    widgets.slot("wiz.safe.set", h, safeSet))
  W:text(nil, tr("wiz.safe.file") .. ": " .. (wz.backupPath and wz.backupPath:match("([^/]+)$") or "-"))
  -- Every run saves the receiver first (concept 1.0: back up before every write), so there is one start button
  local bl, bs = W:row("", { { x = p.pad, w = p.w - 2 * p.pad } })
  local backup = form.addButton(bl, bs[1], { text = tr("wiz.safe.withBackup"),
    press = widgets.slot("wiz.safe.backup", h, startPress, "backup") })
  wz.startButtons = { backup }
  wz.btnOn = wz.safe
  for _, b in ipairs(wz.startButtons) do b:enable(wz.safe) end
  -- Never focus a disabled field: the switch until it is on, then "Sichern und starten"
  common.focus(st, wz.safe and backup or wz.confirmField)
end

local function writeBackup(ctx, st)
  local wz = st.wiz
  local dev = ctx.device or {}
  local meta = { script = APP_VERSION, family = dev.family, product = dev.id,
    name = dev.product and dev.product.name, fw = dev.fw, model = common.modelInfo(ctx).name }
  local text = ctx.backup.serialize(ctx.layout, ctx.regs, ctx.layout.scope(), meta)
  -- The name shown on the safety screen may have been taken since (another run, the backup page)
  if not wz.backupPath or (ctx.fs.exists and ctx.fs.exists(wz.backupPath)) then wz.backupPath = M.backupPath(ctx) end
  if not wz.backupPath then return false, "name" end
  local ok, err = ctx.fs.write(wz.backupPath, text)
  if ok ~= false and ctx.fs.list and ctx.fs.remove then
    ctx.backup.prune(ctx.fs, M.BACKUP_DIR, common.fileBase(ctx) .. M.BACKUP_SUFFIX .. "_", ctx.backup.KEEP_AUTO)
  end
  return ok ~= false, err
end

local enterStep, navLayout

-- One text group per idle wakeup; a group already loaded costs nothing, the next one follows in the same wakeup.
local function warmOne(ctx, wz)
  local i = wz.warmed or 1
  while i <= #M.TEXT_GROUPS do
    local g = M.TEXT_GROUPS[i]
    i = i + 1
    if i18n.warm(ctx.tr, g) then break end
  end
  wz.warmed = i
end

local function startReading(ctx, st, withBackup)
  local wz, tr = st.wiz, ctx.tr
  wz.phase = "reading"
  wz.withBackup = withBackup
  wz.snapList = ctx.layout.whitelist(ctx.layout.scope())
  wz.readResult, wz.readStart, wz.readAbort = nil, ctx.clock(), nil
  st.dlg:progress({ title = tr("wiz.read.title"), message = tr("wiz.read.msg") })
  wz.rebuild = true
  ctx.jobs.readAll(ctx.engine, wz.snapList, function(failed) wz.readResult = failed end)
end

local function finishReading(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  local failed = wz.readResult
  wz.readResult = nil
  st.dlg:close()
  local snap, missing = {}, #failed
  for _, a in ipairs(wz.snapList) do
    snap[a] = ctx.regs:word(a)
    if snap[a] == nil and missing == 0 then missing = 1 end
  end
  if missing > 0 then
    wz.phase = "failed"
    wz.failed = math.max(#failed, missing)
    wz.rebuild = true
    return
  end
  wz.snapshot = snap
  -- A full reset also puts back the plan file and plan state the wizard replaces in step 3
  wz.prevPlanState = ctx.planState
  local okRead, text = pcall(ctx.fs.read, ctx.store.path(common.modelPath(ctx)))
  wz.prevPlanText = okRead and text or nil
  wz.prevPlanMissing = okRead and text == nil
  if wz.withBackup then
    local ok = writeBackup(ctx, st)
    wz.backupOk = ok
    if not ok then
      -- Concept 1.0: back up before every write. Without a backup the wizard stays on the safety page.
      st.dlg:ask({ title = tr("wiz.backup.failTitle"),
        message = tr("wiz.backup.failed", { path = wz.backupPath or M.BACKUP_DIR }),
        buttons = { { label = tr("wiz.ok"), action = widgets.dismiss } } })
      wz.phase = "safety"
      wz.rebuild = true
      return
    end
  end
  wz.phase = "steps"
  enterStep(ctx, st, wz.startStep or 1)
end

local function buildWait(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  wz.startButtons = nil
  if wz.phase == "failed" then
    ctx.W:text(nil, tr("wiz.read.failed", { count = wz.failed or 0 }))
    local line = form.addLine("")
    local slots = form.getFieldSlots(line, { 0 })
    local h = widgets.handle(st, { wz = wz })
    common.focus(st, form.addButton(line, slots[1], { text = tr("wiz.read.retry"),
      press = widgets.slot("wiz.read.retry", h, retryPress) }))
  elseif wz.phase ~= "steps" then
    ctx.W:text(nil, tr("wiz.read.msg"))
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Steps

local function skippable(ctx, st, mod)
  local s = mod.skippable
  if type(s) == "function" then return s(ctx, st) and true or false end
  return s == true or mod.missing == true
end

-- Only the current step stays loaded (concept 1.0: one page at a time): the old step's file, the deps the new step
-- does not share and the step slots go back (main.lua unuse, Ethos 26.2 or newer; nil without main.lua).
M.STEP_SLOTS = { "wiz.t.", "wiz.s1.", "wiz.s2.", "wiz.s3.", "wiz.s4.", "wiz.s5.", "wiz.s6.", "wiz.s7.", "wiz.sender." }
local function releaseStep(wz, old, n)
  if not unuse then return end
  widgets.clearSlots(M.STEP_SLOTS)
  local keep = {}
  for _, dep in ipairs(wz.flow.deps[n] or {}) do keep[dep] = true end
  if wz.flow.files[old] then unuse(wz.flow.files[old]) end
  for _, dep in ipairs(wz.flow.deps[old] or {}) do
    if not keep[dep] then unuse(dep) end
  end
end

-- Loading step4 and stepkit in one wakeup hit the radio's limit: the step's modules load in the following wakeups.
enterStep = function(ctx, st, n)
  local wz = st.wiz
  local old = wz.mod
  if old and old.leave then old.leave(ctx, st) end
  if old and wz.step and wz.step ~= n then releaseStep(wz, wz.step, n) end
  wz.mod = nil
  wz.prepareReq = nil
  local flow = wz.flow
  if n > #flow.files then
    wz.loading = nil
    wz.leaveReq = true
    return
  end
  wz.step = math.max(1, n)
  wz.nav = {}
  local queue = {}
  for _, g in ipairs(M.TEXT_GROUPS) do queue[#queue + 1] = { text = g } end
  for _, dep in ipairs(flow.deps[wz.step] or {}) do queue[#queue + 1] = dep end
  queue[#queue + 1] = flow.files[wz.step]
  wz.loading = { queue = queue, next = 1 }
end

-- One module per wakeup (use() memoises), then enter and layout, then the step's measuring, then the rebuild.
-- A text group already loaded costs nothing: the next entry follows in the same wakeup.
local function loadWakeup(ctx, st)
  local wz = st.wiz
  local L = wz.loading
  while L.next <= #L.queue do
    local i = L.next
    local entry = L.queue[i]
    L.next = i + 1
    if type(entry) == "table" then
      if i18n.warm(ctx.tr, entry.text) then return end
    else
      if i == #L.queue then L.mod = loadStep(wz, wz.step) else pcall(use, entry) end
      return
    end
  end
  wz.loading = nil
  wz.mod = L.mod or loadStep(wz, wz.step)
  if wz.mod.enter then
    local ok, err = pcall(wz.mod.enter, ctx, st)
    if not ok then
      print("StabiPlus: wizard step " .. tostring(wz.step) .. " enter failed: " .. tostring(err))
      wz.mod = missingStep(wz.step, wz.flow.files[wz.step])
    end
  end
  navLayout(ctx, st, wz.mod)
  if wz.mod.prepare then wz.prepareReq = true else wz.rebuild = true end
end

-- Explicit rects: {0} slots span only the value half and cut "Sichern & fertig"; navLeft saves step 3 a line.
-- Each button is as wide as its text plus margin, at least the common width and at most a third of the region.
function M.navCols(ctx, texts, withLeft)
  local p = ctx.profile
  local left = nil
  local x0 = p.pad
  if withLeft then
    local vw = p.size == "L" and 170 or (p.size == "M" and 130 or 104)
    left = { x = p.pad, w = vw }
    x0 = p.pad + vw + p.gap
  end
  local region = p.w - p.pad - x0
  local maxW = math.floor((region - 2 * p.gap) / 3)
  local bw = maxW
  if p.size ~= "S" then bw = math.min(bw, math.floor(p.w * 0.25)) end
  local cols = {}
  local x = p.w - p.pad
  for i = 3, 1, -1 do
    local w = math.min(maxW, math.max(bw, common.buttonW(ctx, texts[i])))
    x = x - w
    cols[i] = { x = x, w = w }
    x = x - p.gap
  end
  return cols, left
end

-- Measuring costs instructions, so enterStep measures once per step (light wakeup) and every rebuild reuses it.
navLayout = function(ctx, st, mod)
  local wz, tr = st.wiz, ctx.tr
  local C = wz.navCache
  if C and C.mod == mod and C.step == wz.step and C.profile == ctx.profile and C.tr == tr then return C end
  local nextText = tr(wz.step >= #wz.flow.files and "wiz.finish" or "wiz.next")
  if mod.nextLabel then nextText = tr(mod.nextLabel) end
  local texts = { tr("wiz.back"), tr("wiz.skip"), nextText }
  local cols, left = M.navCols(ctx, texts, mod.navLeft ~= nil)
  C = { mod = mod, step = wz.step, profile = ctx.profile, tr = tr, cols = cols, left = left, texts = texts }
  wz.navCache = C
  return C
end

local function navRow(ctx, st, mod)
  local C = navLayout(ctx, st, mod)
  local cols = {}
  for i, c in ipairs(C.cols) do cols[i] = c end
  local left = C.left
  if left then table.insert(cols, 1, left) end
  local line, rects = ctx.W:row("", cols)
  local leftRect = nil
  if left then leftRect = table.remove(rects, 1) end
  return line, rects, leftRect, C.texts
end

local function updateNav(ctx, st)
  local wz = st.wiz
  local mod = wz.mod
  if not mod then return end
  local busy = wz.busy or wz.restoring ~= nil
  local can = not busy
  if can and mod.canNext then can = mod.canNext(ctx, st) ~= false end
  common.setEnabled(wz.btnBack, wz.nav, "back", not busy)
  common.setEnabled(wz.btnSkip, wz.nav, "skip", not busy and skippable(ctx, st, mod))
  common.setEnabled(wz.btnNext, wz.nav, "next", can)
  -- A step that just became complete (st.focusNextReq) hands the wheel to Weiter once it is enabled
  if st.focusNextReq and can then
    st.focusNextReq = nil
    common.focus(st, wz.btnNext)
  end
end

local function buildSteps(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  local mod = wz.mod
  local line, slots, leftRect, texts = navRow(ctx, st, mod)
  wz.nav = {}
  st.focusSet = false
  st.focusNextReq = nil
  -- Ethos moves the wheel in creation order, so the step's own field goes in before Zurueck/Weiter
  if leftRect then
    local okLeft, err = pcall(mod.navLeft, ctx, st, line, leftRect)
    if not okLeft then print("StabiPlus: wizard step " .. tostring(wz.step) .. " nav failed: " .. tostring(err)) end
  end
  local h = widgets.handle(st, { wz = wz })
  wz.btnBack = form.addButton(line, slots[1], { text = texts[1], press = widgets.slot("wiz.nav.back", h, navPress, "back") })
  wz.btnSkip = form.addButton(line, slots[2], { text = texts[2], press = widgets.slot("wiz.nav.skip", h, navPress, "skip") })
  wz.btnNext = form.addButton(line, slots[3], { text = texts[3], press = widgets.slot("wiz.nav.next", h, navPress, "next") })
  local ok, err = pcall(mod.build, ctx, st, ctx.W)
  if not ok then
    print("StabiPlus: wizard step " .. tostring(wz.step) .. " build failed: " .. tostring(err))
    form.addLine(tr("wiz.missing", { n = wz.step }))
  end
  -- Without touch the first wheel step must not land on Zurueck: a step without own focus starts on Weiter
  if not st.focusSet then common.focus(st, wz.btnNext) end
  updateNav(ctx, st)
  wz.built = true
end

-- A step left through Weiter counts as done again, even if an earlier pass skipped it.
local function advance(ctx, st)
  local wz = st.wiz
  if not roomForNext(ctx, st) then return end
  if wz.skipped then wz.skipped[wz.step] = nil end
  enterStep(ctx, st, wz.step + 1)
end

-- Leaves the step unfinished: the summary lists it, and the step may record that (step4: dirTested = false).
local function skipStep(ctx, st)
  local wz = st.wiz
  if not roomForNext(ctx, st) then return end
  local mod = wz.mod
  wz.skipped = wz.skipped or {}
  wz.skipped[wz.step] = { title = stepTitle(ctx, st, mod), id = mod.id }
  if mod.onSkip then
    local ok, err = pcall(mod.onSkip, ctx, st)
    if not ok then print("StabiPlus: wizard step " .. tostring(wz.step) .. " skip failed: " .. tostring(err)) end
  end
  enterStep(ctx, st, wz.step + 1)
end

-- Ethos keeps every dialog table for good: one per text (bounded, text keys), holding only texts and the stable slot.
local skipDialogs, skipDialogCount = {}, 0

-- Ethos preselects the last button, so the harmless Cancel comes last; the message says what skipping costs.
local function askSkip(ctx, st, key)
  local wz, tr = st.wiz, ctx.tr
  local h = widgets.dialogHandle(st, { wz = wz, step = wz.step })
  local action = widgets.slot("wiz.skip.confirm", h, skipAction)
  local title, message, skip, cancel = tr("wiz.skipAsk.title"), tr(key), tr("wiz.skip"), tr("wizb.cancel")
  local id = table.concat({ title, message, skip, cancel }, "|")
  local spec = skipDialogs[id]
  if not spec then
    if skipDialogCount >= 8 then skipDialogs, skipDialogCount = {}, 0 end
    spec = { title = title, message = message, buttons = { { label = skip, action = action },
      { label = cancel, action = widgets.dismiss } } }
    skipDialogs[id] = spec
    skipDialogCount = skipDialogCount + 1
  end
  st.dlg:ask(spec)
end

local function doNav(ctx, st, req)
  local wz = st.wiz
  local mod = wz.mod
  if req == "back" then
    if wz.step <= 1 then
      wz.exitReq = true
    elseif not ctx.enoughMemory or ctx.enoughMemory(M.MEM_STEP) then
      enterStep(ctx, st, wz.step - 1)
    end
  elseif req == "skip" then
    if not skippable(ctx, st, mod) then return end
    local key = mod.skipConfirm
    if type(key) == "function" then key = key(ctx, st) end
    if key then askSkip(ctx, st, key) else skipStep(ctx, st) end
  elseif req == "next" then
    if mod.canNext and mod.canNext(ctx, st) == false then return end
    -- Memory first: a step that writes (Einbaulage) must not write and then stay for lack of room.
    if not roomForNext(ctx, st) then return end
    local onNext = mod.onNext
    -- The setup flow writes the plan when the mounting is chosen; the step itself knows nothing of it
    if not onNext and wz.flow.write == wz.step then onNext = use("pages/wiz/apply.lua").run end
    if not onNext then
      advance(ctx, st)
      return
    end
    local token = {}
    wz.wait, wz.waitDone = token, nil
    local res = onNext(ctx, st, function(ok)
      if wz.wait == token then wz.waitDone = ok ~= false end
    end)
    if res == "wait" then
      wz.busy = true
    else
      wz.wait = nil
      if res ~= false then advance(ctx, st) end
    end
  end
end

local function stepsWakeup(ctx, st)
  local wz = st.wiz
  if wz.loading then
    -- A press on the old form while the next step loads belongs to a step that has already left
    wz.navReq = nil
    loadWakeup(ctx, st)
    return
  end
  -- Measuring the new step's screen gets its own wakeup; the old form is still shown, so its presses are dropped
  if wz.prepareReq then
    wz.prepareReq, wz.navReq = nil, nil
    local ok, err = pcall(wz.mod.prepare, ctx, st)
    if not ok then print("StabiPlus: wizard step " .. tostring(wz.step) .. " prepare failed: " .. tostring(err)) end
    wz.rebuild = true
    return
  end
  if wz.navReq then
    local req = wz.navReq
    wz.navReq = nil
    if not (wz.busy or wz.restoring) then doNav(ctx, st, req) end
  end
  if wz.skipReq then
    local n = wz.skipReq
    wz.skipReq = nil
    if n == wz.step and wz.mod and not (wz.busy or wz.restoring) then skipStep(ctx, st) end
  end
  if wz.wait and wz.waitDone ~= nil then
    local ok = wz.waitDone
    wz.wait, wz.waitDone, wz.busy = nil, nil, false
    if ok then advance(ctx, st) end
  end
  -- A new step has no fields until the rebuild, so its wakeup waits for that
  if wz.rebuild or not wz.mod then return end
  -- The app builds and wakes in one callback; the step's wakeup waits one tick so both never share the budget
  if wz.built then
    wz.built = false
    return
  end
  -- Writing for the flow's write step (stages in their own wakeups, pages/wiz/apply.lua)
  if wz.flow.write == wz.step and use("pages/wiz/apply.lua").wakeup(ctx, st) then return end
  if wz.mod.wakeup then
    local ok, err = pcall(wz.mod.wakeup, ctx, st)
    if not ok then
      -- A step that fails every tick would freeze the frame: it is replaced by the placeholder, nav stays usable.
      print("StabiPlus: wizard step " .. tostring(wz.step) .. " failed: " .. tostring(err))
      wz.mod = missingStep(wz.step, wz.flow.files[wz.step])
      wz.rebuild = true
      return
    end
  end
  updateNav(ctx, st)
end

---------------------------------------------------------------------------------------------------------------------
-- Exit: keep the changes or write the snapshot back

local function changedSinceSnapshot(ctx, st)
  local wz = st.wiz
  if not wz.snapshot then return false end
  for _, a in ipairs(wz.snapList) do
    local want, cur = wz.snapshot[a], ctx.regs:word(a)
    local km = ctx.layout.keepMask(a)
    if want ~= nil and (cur == nil or (cur & km) ~= (want & km)) then return true end
  end
  return false
end
M.changedSinceSnapshot = changedSinceSnapshot

local function requestExit(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  if wz.busy or wz.restoring then return end
  if wz.phase ~= "steps" or not changedSinceSnapshot(ctx, st) then
    wz.leaveReq = true
    return
  end
  -- Ethos lays buttons out from the right and preselects the leftmost (sim pass 4), so harmless Continue comes last
  local h = widgets.dialogHandle(st, { wz = wz })
  st.dlg:ask({ title = tr("wiz.exit.title"), message = tr("wiz.exit.msg"), buttons = {
    { label = tr("wiz.exit.reset"), action = widgets.slot("wiz.exit.reset", h, exitAction, "reset") },
    { label = tr("wiz.exit.keep"), action = widgets.slot("wiz.exit.keep", h, exitAction, "keep") },
    { label = tr("wiz.exit.continue"), action = widgets.dismiss },
  } })
end

local function restorePlan(ctx, st)
  local wz = st.wiz
  ctx.planState = wz.prevPlanState
  if not wz.planSaved then return end
  local path = ctx.store.path(common.modelPath(ctx))
  if wz.prevPlanText then
    pcall(ctx.fs.write, path, wz.prevPlanText)
  elseif wz.prevPlanMissing and ctx.fs.remove then
    -- No plan before the wizard: a plan file left behind would make home and model check trust the reset receiver
    pcall(ctx.fs.remove, path)
  end
  wz.planSaved = false
end

local function startRestore(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  if wz.restoring or not wz.snapshot then return end
  local list = {}
  for _, a in ipairs(wz.snapList) do
    local want, cur = wz.snapshot[a], ctx.regs:word(a)
    local km = ctx.layout.keepMask(a)
    if want ~= nil and (cur == nil or (cur & km) ~= (want & km)) then list[#list + 1] = a end
  end
  -- Sender channel names the summary changed go back as well.
  for ch, old in pairs(wz.renamed or {}) do
    local ok, c = pcall(model.getChannel, ch - 1)
    if ok and c then pcall(function() c:name(old) end) end
  end
  wz.renamed = nil
  -- A calibration or a direction flip of the open step stops first, so nothing writes after the reset.
  if wz.mod and wz.mod.leave then
    local ok, err = pcall(wz.mod.leave, ctx, st)
    if not ok then print("StabiPlus: wizard step leave failed: " .. tostring(err)) end
    wz.leftForRestore = true
  end
  if #list == 0 then
    restorePlan(ctx, st)
    wz.leaveReq = true
    return
  end
  local r = { total = #list, left = #list, failed = {} }
  wz.restoring = r
  st.dlg:progress({ title = tr("wiz.restore.title"), message = tr("wiz.restore.msg", { done = 0, total = r.total }) })
  for _, a in ipairs(list) do
    ctx.engine:setWord(a, wz.snapshot[a], function(ok)
      if not ok then r.failed[#r.failed + 1] = a end
      r.left = r.left - 1
    end)
  end
end

local function restoreWakeup(ctx, st)
  local wz, tr = st.wiz, ctx.tr
  local r = wz.restoring
  local done = r.total - r.left
  st.dlg:value(math.floor(100 * done / r.total))
  st.dlg:message(tr("wiz.restore.msg", { done = done, total = r.total }))
  if r.left > 0 then return end
  wz.restoring = nil
  st.dlg:close()
  if #r.failed > 0 then
    local h = widgets.dialogHandle(st, { wz = wz })
    -- Ethos preselects the last button: "Nochmal" keeps trying to undo, leaving half reset is the explicit choice
    st.dlg:ask({ title = tr("wiz.restore.title"), message = tr("wiz.restore.failed", { count = #r.failed }),
      buttons = {
        { label = tr("wiz.restore.leave"), action = widgets.slot("wiz.restore.leave", h, exitAction, "keep") },
        { label = tr("wiz.restore.retry"), action = widgets.slot("wiz.restore.retry", h, exitAction, "reset") },
      } })
  else
    -- The plan file goes back only once the receiver is back too, so both always match.
    restorePlan(ctx, st)
    wz.leaveReq = true
  end
end

---------------------------------------------------------------------------------------------------------------------
-- Page interface

function M.build(ctx, st)
  -- Every rebuild (step, view, step-4 page) replaces the form; Ethos keeps the old callbacks, so empty their handles
  widgets.dropHandles(st)
  local wz = init(ctx, st)
  header(ctx, st)
  if wz.phase == "safety" then
    buildSafety(ctx, st)
  elseif wz.phase == "steps" and wz.mod then
    buildSteps(ctx, st)
  else
    buildWait(ctx, st)
  end
  st.area = common.area(ctx)
end

function M.wakeup(ctx, st)
  local wz = init(ctx, st)
  if wz.ownDlg then st.dlg:wakeup() end
  if wz.phase == "safety" or wz.phase == "failed" then
    if wz.startButtons and wz.btnOn ~= wz.safe then
      wz.btnOn = wz.safe
      for _, b in ipairs(wz.startButtons) do b:enable(wz.safe) end
      -- Confirmed: the wheel goes to "Sichern und starten"; switched off again: back to the switch, never a locked button
      common.focus(st, wz.safe and wz.startButtons[1] or wz.confirmField)
    end
    if wz.startReq then
      local req = wz.startReq
      wz.startReq = nil
      if wz.safe then startReading(ctx, st, req == "backup") end
    elseif not wz.rebuild then
      warmOne(ctx, wz)
    end
  elseif wz.phase == "reading" then
    local s = ctx.engine:status()
    if s.total and s.total > 0 then st.dlg:value(math.floor(100 * s.done / s.total)) end
    if wz.readResult then
      finishReading(ctx, st)
    elseif not wz.readAbort and (s.mode == "offline" or ctx.clock() - (wz.readStart or 0) > M.READ_MAX_S) then
      -- Receiver gone or busy: HIGH reads go on while offline, so the modal dialog stood up to two minutes
      wz.readAbort = true
      ctx.engine:clear("offline")
    elseif not wz.rebuild then
      warmOne(ctx, wz)
    end
  elseif wz.phase == "steps" then
    stepsWakeup(ctx, st)
  end
  if wz.restoring then restoreWakeup(ctx, st) end
  if wz.exitReq then
    wz.exitReq = false
    requestExit(ctx, st)
  end
  if wz.restoreReq then
    wz.restoreReq = false
    startRestore(ctx, st)
  end
  if wz.leaveReq then
    wz.leaveReq = false
    wz.left = true
    ctx.nav.back()
    return
  end
  if wz.paintedRev ~= st.planRev then
    wz.paintedRev = st.planRev
    lcd.invalidate()
  end
  if wz.rebuild then
    wz.rebuild = false
    ctx.rebuild()
    lcd.invalidate()
  end
end

function M.paint(ctx, st)
  local wz = st.wiz
  if not wz or wz.phase ~= "steps" or wz.rebuild or wz.prepareReq then return end
  st.area = common.area(ctx)
  local mod = wz.mod
  if mod and mod.paint then mod.paint(ctx, st) end
end

function M.event(ctx, st, category, value, x, y)
  local wz = st.wiz
  if not wz then return nil end
  if EVT_KEY ~= nil and category == EVT_KEY and (value == KEY_EXIT_BREAK or value == KEY_RTN_BREAK) then
    if wz.phase == "steps" then
      -- A sub-view of the step (summary change list) goes back one level like its own back button
      local mod = wz.mod
      if mod and mod.back and not (wz.rebuild or wz.prepareReq) and mod.back(ctx, st) then return true end
      wz.exitReq = true
      return true
    end
    return nil
  end
  if wz.phase == "steps" and not (wz.rebuild or wz.prepareReq) and wz.mod and wz.mod.event then
    return wz.mod.event(ctx, st, category, value, x, y)
  end
  return nil
end

-- Reading and restoring push their own requests, so the app must not queue the same addresses twice.
function M.addrs(ctx, st)
  local wz = st.wiz
  if wz and (wz.phase == "reading" or wz.restoring) then return {} end
  -- The app asks every wakeup; building the whitelist each time cost over a thousand instructions
  if not wz or wz.addrLayout ~= ctx.layout then
    local list = (ctx.layout.whitelist(ctx.layout.scope()))
    if not wz then return list end
    wz.addrLayout, wz.addrList = ctx.layout, list
  end
  return wz.addrList
end

-- The mixes step pushes the curves page and comes back to the same step: keep wz, the snapshot and the step state.
function M.suspend(ctx, st) end

-- Form and dialog callbacks capture wz and the step states, and Ethos may keep them after close: empty them all.
function M.leave(ctx, st)
  local wz = st.wiz
  -- A reading or restore dialog would outlive the page: Ethos shows it until someone closes it
  if wz and (wz.phase == "reading" or wz.restoring) and st.dlg then st.dlg:close() end
  if wz and wz.mod and wz.mod.leave and not wz.leftForRestore then wz.mod.leave(ctx, st) end
  widgets.dropHandles(st, true)
  for key, v in pairs(st) do
    if type(v) == "table" and (key == "wiz" or key == "sSender" or key:match("^s%d$")) then
      for k in pairs(v) do v[k] = nil end
    end
  end
end

return M
