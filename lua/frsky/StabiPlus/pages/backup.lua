-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Save receiver settings to CSV files and load them back through a diff preview; only changed values are written.
local M = {}

local textLib = use("ui/text.lua")
local widgets = use("ui/widgets.lua")

M.DIR = "data/backups"
M.MAX_FILES = 20
M.MAX_SUFFIX = 99
-- Loading saves the whole receiver first (concept 1.0: back up before every write): <model>_pre-load.csv, _02 ...
M.PRE_LOAD = { token = "pre-load", dated = true }
-- Preview rows added per wakeup
M.ROWS_PER_STEP = 8

-- File name tokens stay the same in every language, so a file keeps its name when the radio language changes
M.SCOPES = {
  { id = "all", token = "all", labelKey = "bak.scope.all" },
  { id = "g1", token = "g1", labelKey = "bak.scope.g1", group = 1 },
  { id = "g2", token = "g2", labelKey = "bak.scope.g2", group = 2 },
}

-- Header codes that need a confirmation before writing: the file may come from another receiver type or model
local TYPE_WARN = { otherFamily = "type", otherProduct = "type", noHeader = "type", typeMissing = "type",
  otherModel = "model" }
-- Warning texts of this page; the other codes keep the shared backup.warn.* texts
local WARN_KEY = { otherModel = "bak.warn.otherModel" }
local MARK = { run = "...", ok = "OK", err = "!" }

local function scopesFor(ctx)
  local list = {}
  for _, sc in ipairs(M.SCOPES) do
    if not sc.group or ctx.layout.groups[sc.group] then list[#list + 1] = sc end
  end
  return list
end

local function scopeString(ctx, sc)
  if sc.group then return "g" .. sc.group end
  return ctx.layout.scope()
end

local function currentScope(ctx, st)
  local list = scopesFor(ctx)
  if not list[st.scopeIdx or 0] then st.scopeIdx = 1 end
  return list[st.scopeIdx]
end

local function modelBase(ctx)
  local info = ctx.modelInfo and ctx.modelInfo() or {}
  local name = info.name
  if name == nil or name == "" then name = ctx.store.sanitize(info.path) end
  return ctx.store.fileName(name), info.name
end

-- Never overwrites: the first free name of <model>_<scope>.csv, <model>_<scope>_02.csv, ...
-- The automatic backup before loading carries the date: <model>_pre-load_<date>.csv.
function M.fileName(ctx, sc)
  local base = modelBase(ctx) .. "_" .. sc.token
  if sc.dated and ctx.dateText then base = base .. "_" .. ctx.dateText() end
  local path = ctx.backup.freePath(ctx.fs, M.DIR .. "/" .. base)
  return path and path:sub(#M.DIR + 2)
end

local function devCaps(ctx)
  local dev = ctx.device or {}
  local _, modelName = modelBase(ctx)
  return { family = dev.family, id = dev.id, fw = dev.fw, model = modelName }
end

-- An undo holds values read from one receiver; after a module switch it would write them into another one.
function M.undoOf(ctx)
  local u, dev = ctx.backupUndo, ctx.device
  if not (u and dev) then return nil end
  if u.module ~= ctx.module or u.family ~= dev.family or u.id ~= dev.id then return nil end
  return u
end

local function productName(ctx)
  local dev = ctx.device or {}
  return dev.product and dev.product.name or "?"
end

local function chipText(ctx)
  local _, modelName = modelBase(ctx)
  -- Model only: with the receiver the title was cut ("TD S..", sim review H); the start page names the receiver
  return ctx.tr("bak.chip", { model = modelName or "?" })
end

local function meta(ctx)
  local dev = ctx.device or {}
  local _, modelName = modelBase(ctx)
  return { script = APP_VERSION, family = dev.family, product = dev.id, name = productName(ctx), fw = dev.fw,
    model = modelName }
end

-- Idle text for the app header; the app itself shows engine activity and offline state
local function showStatus(ctx, st, text)
  if text ~= st.statusShown then
    st.statusShown = text
    ctx.status(text)
  end
end

-- count defaults to the parsed entries; the file list passes a cheap line count instead.
local function fileMeta(ctx, parsed, count)
  local tr = ctx.tr
  if not parsed then return tr("bak.fileBad") end
  count = count or #parsed.entries
  local h = parsed.header
  if not h then return tr("bak.fileOld", { count = count }) end
  return tr("bak.fileMeta", { name = h.name ~= "" and h.name or "?", fw = h.fw ~= "" and h.fw or "?",
    count = count })
end

-- Name parts this tool puts after <model>_: a file of model "Extra" is not one of model "Extra_330"
local OWN_TOKENS = { all = true, g1 = true, g2 = true, ["pre-load"] = true, ["pre-wizard"] = true, wizard = true }

-- File names only, own model first, each group newest first (higher _NN and later dates sort last by name);
-- reading and parsing happens later, one file per wakeup. Returns the names shown and the number of all files.
function M.listNames(ctx)
  local prefix = modelBase(ctx) .. "_"
  -- Two plain sorts: a Lua comparator runs inside table.sort, which the radio counts even in wakeup (build).
  local own, other = {}, {}
  for _, e in ipairs(ctx.fs.list(M.DIR .. "/") or {}) do
    local name = type(e) == "table" and e.name or e
    if type(name) == "string" and name:lower():match("%.csv$") then
      local mine = name:sub(1, #prefix) == prefix and OWN_TOKENS[name:sub(#prefix + 1):match("^[%w%-]+")]
      local list = mine and own or other
      list[#list + 1] = name
    end
  end
  table.sort(own)
  table.sort(other)
  local out = {}
  for _, list in ipairs({ own, other }) do
    for i = #list, 1, -1 do
      if #out < M.MAX_FILES then out[#out + 1] = list[i] end
    end
  end
  return out, #own + #other
end

local NL = string.char(10)

-- Header and a line count of one backup file for the list: {name, path, parsed, meta}. A full parse costs
-- hundreds of instructions per line, so only the first line is parsed and data lines are just counted.
function M.fileInfo(ctx, name)
  local path = M.DIR .. "/" .. name
  local text = ctx.fs.read(path)
  local ok, parsed = false, nil
  if text then ok, parsed = pcall(ctx.backup.parse, text:match("^[^" .. NL .. "]*"), true) end
  if not ok or not parsed then return { name = name, path = path, meta = fileMeta(ctx, nil) } end
  -- %s would match line ends too: thousands of empty lines made this one C call run for seconds (no instruction hook)
  local _, n = (NL .. text):gsub(NL .. "[ \t\r]*%d", "")
  return { name = name, path = path, parsed = parsed, meta = fileMeta(ctx, parsed, n) }
end

function M.defLabel(ctx, def)
  local label = ctx.tr(def.labelKey, def.labelParams)
  if (def.group or 0) > 0 then return ctx.tr("bak.defLabel", { g = def.group, label = label }) end
  return label
end

function M.formatValue(ctx, def, v)
  if v == nil then return "?" end
  if def.kind == "choice" then
    for _, o in ipairs(def.options or {}) do
      if o.value == v then return ctx.tr(o.labelKey, o.params) end
    end
    return tostring(v)
  end
  local s = tostring(v)
  if (def.bias or 0) ~= 0 and v > 0 then s = "+" .. s end
  if def.unit then s = s .. " " .. def.unit end
  return s
end

-- Writes each item through engine:set (read-modify-write plus read-back); cbs report per item and once at the end
local function writeItems(ctx, items, onEach, onDone)
  local E = ctx.engine
  local total = #items
  if total == 0 then
    onDone(0, 0)
    return
  end
  local left, errs = total, 0
  E:beginJob("restore", total)
  local function finish(i, ok)
    if not ok then errs = errs + 1 end
    left = left - 1
    E:jobProgress(total - left, total)
    onEach(i, ok)
    if left == 0 then
      if E.jobName == "restore" then E:endJob() end
      onDone(total - errs, errs)
    end
  end
  for i, it in ipairs(items) do
    local called = false
    local res = E:set(it.def, it.value, function(ok)
      called = true
      finish(i, ok)
    end)
    if res == false and not called then finish(i, false) end
  end
end

local function startUndo(ctx, st)
  local undo = M.undoOf(ctx)
  if not undo or st.undoing then return end
  st.undoing = true
  st.undoText = ctx.tr("bak.undoRunning")
  writeItems(ctx, undo.items, function() end, function(ok, err)
    st.undoing = false
    if err == 0 then
      ctx.backupUndo = nil
      st.undoText = ctx.tr("bak.undoDone", { n = ok })
    else
      st.undoText = ctx.tr("bak.writeErr", { ok = ok, err = err })
    end
    st.wantRebuild = true
  end)
end

local function confirmUndo(dh)
  local s = dh.st
  if s then s.wantUndo = true end
  return true
end

local function askUndo(ctx, st)
  local undo = M.undoOf(ctx)
  if not undo or st.undoing then return end
  local tr = ctx.tr
  -- Ethos keeps dialog tables; own owner so a rebuild while it is open does not empty it, M.leave does.
  st.dlgOwner = st.dlgOwner or {}
  local dh = widgets.handle(st.dlgOwner, { st = st })
  ctx.dialog({ title = tr("bak.undoTitle"), message = tr("bak.undoAsk", { n = #undo.items, file = undo.file }),
    buttons = { { label = tr("bak.undo"), action = widgets.slot("bak.undo", dh, confirmUndo) },
      { label = tr("bak.cancel"), action = widgets.dismiss } } })
end

---------------------------------------------------------------------------------------------------------------------
-- Layout: explicit rects, since a {0} slot only covers the right half of a line and Ethos cuts instead of wrapping.

-- A text on the left and a control of width w at the right window edge, on one new line.
local function textAndControl(ctx, w)
  local p = ctx.profile
  local right = p.w - p.pad
  return ctx.W:row("", { { x = p.pad, w = right - w - p.gap - p.pad }, { x = right - w, w = w } })
end

-- A text on the left and a button sized to its label at the right window edge, on one new line.
local function textAndButton(ctx, btnText)
  local p, W = ctx.profile, ctx.W
  local line = form.addLine("")
  local ref = W:slot(line)
  local bw = W:buttonW(btnText, p.touch)
  local bx = p.w - p.pad - bw
  return line, { x = p.pad, y = ref.y, w = math.max(0, bx - p.gap - p.pad), h = ref.h },
    { x = bx, y = ref.y, w = bw, h = ref.h }
end

-- Two buttons of equal width over the full line.
local function twoButtons(ctx)
  local p = ctx.profile
  local half = math.floor((p.w - 2 * p.pad - p.gap) / 2)
  return ctx.W:row("", { { x = p.pad, w = half }, { x = p.pad + half + p.gap, w = half } })
end

local function static(ctx, line, rect, text)
  local f = form.addStaticText(line, rect, "")
  if f then ctx.W:setText(f, text) end
  return f
end

local function focusable(st, key, field)
  st.focusable[key] = field
  return field
end

-- Focus survives rebuilds, since radios without touch otherwise start again at the first line.
local function restoreFocus(st, default)
  local f = st.focusable[st.focusKey or ""] or st.focusable[default]
  if f and f.focus then pcall(f.focus, f) end
end

-- The preview ignores st.focusKey, which still names the main view field that opened it.
local function focusKey(st, key)
  local f = st.focusable[key]
  if f and f.focus then pcall(f.focus, f) end
end

---------------------------------------------------------------------------------------------------------------------
-- Main view: save with scope choice, list of files, undo of the last load

local function targetText(ctx, st)
  local sc = currentScope(ctx, st)
  local name = M.fileName(ctx, sc) or "?"
  local count = #ctx.layout.whitelist(scopeString(ctx, sc))
  return ctx.tr("bak.target", { file = name, count = count })
end

local function metaText(ctx, st, f)
  if not f.meta then return ctx.tr("bak.fileReading") end
  if f.name == st.lastSaved then return ctx.tr("bak.new") .. ", " .. f.meta end
  return f.meta
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local CB = {}
local function live() return CUR.h and CUR.h.st end

function CB.scopeGet()
  local s = live()
  return s and s.scopeIdx
end

function CB.scopeSet(v)
  local s = live()
  if s == nil then return end
  s.focusKey = "scope"
  s.scopeIdx = v
  s.targetDirty = true
end

local function flags(focus, a, b)
  return function()
    local s = live()
    if s == nil then return end
    s.focusKey = focus
    s[a] = true
    if b then s[b] = true end
  end
end
CB.save = flags("save", "wantSave")
-- Undo writes into the receiver: asked first like every other write (simulator 13.12.: it wrote at once).
CB.undo = flags("undo", "askUndo")
CB.pvUndo = flags("undo", "askUndo", "wantMain")
CB.pvBack = flags("save", "wantMain")

function CB.other()
  local s = live()
  if s == nil then return end
  if s.pv then s.focusKey = "load:" .. s.pv.name end
  s.wantMain = true
end

function CB.write()
  local s = live()
  if s == nil or s.pv == nil then return end
  s.pv.focus = "write"
  s.pv.wantWrite = true
end

local LOAD = {}
local function loadPress(i)
  local f = LOAD[i]
  if not f then
    f = function()
      local s = live()
      local file = s and s.files and s.files[i]
      if file == nil or s.fileCache == nil then return end
      s.focusKey = "load:" .. file.name
      s.wantOpen = s.fileCache[file.name]
    end
    LOAD[i] = f
  end
  return f
end

-- Ethos keeps every option table it gets, so the scope list is built once per session and layout.
local function scopeChoices(ctx)
  local cache = ctx.cache or {}
  local c = cache.backupScopes
  if not c or c.layout ~= ctx.layout then
    c = { layout = ctx.layout, list = {} }
    for i, sc in ipairs(scopesFor(ctx)) do c.list[i] = { ctx.tr(sc.labelKey), i } end
    cache.backupScopes = c
  end
  return c.list
end

local function buildMain(ctx, st)
  local tr, p, W = ctx.tr, ctx.profile, ctx.W
  st.statusShown = nil
  showStatus(ctx, st, chipText(ctx))
  -- Undo and its result at the top: after the undo the focus goes back up and the result was out of sight below the
  -- file list (simulator 13.12.). The file name gets its own wrapped line, beside the button it was cut.
  local undo = M.undoOf(ctx)
  if undo or st.undoText then
    W:para(st.undoText or tr("bak.undoInfo", { file = undo.file }))
    if undo then
      local ul, _, ur = textAndButton(ctx, tr("bak.undo"))
      local b = focusable(st, "undo", form.addButton(ul, ur, { text = tr("bak.undo"), press = CB.undo }))
      b:enable(not st.undoing)
    end
  end
  form.addLine(tr("bak.save"))
  currentScope(ctx, st)
  local line = form.addLine(tr("bak.scope"))
  st.scopeField = focusable(st, "scope", form.addChoiceField(line, nil, scopeChoices(ctx), CB.scopeGet, CB.scopeSet))
  st.scopeField:enable(not st.saving)
  st.targetField = W:text(nil, targetText(ctx, st))
  local sl, sr = textAndControl(ctx, p.fieldW)
  st.saveMsg = static(ctx, sl, sr[1], st.saveText or "")
  st.saveBtn = focusable(st, "save", form.addButton(sl, sr[2], { text = tr("bak.saveNow"), press = CB.save }))
  st.saveBtn:enable(not st.saving)

  form.addLine(tr("bak.load"))
  st.fileCache = st.fileCache or {}
  st.files, st.fileRows = {}, {}
  local names, allFiles = M.listNames(ctx)
  if #names == 0 then W:text(nil, tr("bak.noFiles")) end
  for i, name in ipairs(names) do
    local f = st.fileCache[name] or { name = name, path = M.DIR .. "/" .. name }
    st.fileCache[name] = f
    st.files[i] = f
    local fl, fr = textAndControl(ctx, p.chW)
    static(ctx, fl, fr[1], name)
    local b = focusable(st, "load:" .. name, form.addButton(fl, fr[2], { text = tr("bak.loadBtn"), press = loadPress(i) }))
    b:enable(f.parsed ~= nil and not st.saving)
    st.fileRows[i] = { file = f, button = b, meta = W:text(nil, metaText(ctx, st, f)) }
  end
  if allFiles > #names then W:text(nil, tr("bak.moreFiles", { n = allFiles - #names, dir = M.DIR })) end
  W:text(nil, tr("bak.folder", { dir = M.DIR }))
  restoreFocus(st, "save")
end

-- Reads the metadata of one listed file per call; returns true when it did some work.
local function loadNextMeta(ctx, st)
  for _, row in ipairs(st.fileRows or {}) do
    local f = row.file
    if not f.meta then
      local info = M.fileInfo(ctx, f.name)
      f.parsed, f.meta = info.parsed, info.meta
      ctx.W:setText(row.meta, metaText(ctx, st, f))
      row.button:enable(f.parsed ~= nil and not st.saving)
      return true
    end
  end
  return false
end

local function startSave(ctx, st)
  local sc = currentScope(ctx, st)
  local scope = scopeString(ctx, sc)
  st.saving = { sc = sc, scope = scope }
  st.saveText = ctx.tr("bak.saving")
  ctx.W:setText(st.saveMsg, st.saveText)
  st.saveBtn:enable(false)
  st.scopeField:enable(false)
  local saving = st.saving
  -- Fresh read of every address in scope: a file must never contain stale or missing values
  ctx.jobs.readAll(ctx.engine, ctx.layout.whitelist(scope), function(failed)
    saving.failed = failed
    saving.readDone = true
  end)
end

local function finishSave(ctx, st)
  local s = st.saving
  st.saving = nil
  local tr = ctx.tr
  if #s.failed > 0 then
    st.saveText = tr("bak.saveFailRead", { count = #s.failed })
    return
  end
  local text, info = ctx.backup.serialize(ctx.layout, ctx.regs, s.scope, meta(ctx))
  if #info.missing > 0 then
    st.saveText = tr("bak.saveFailRead", { count = #info.missing })
    return
  end
  local name = M.fileName(ctx, s.sc)
  if not name then
    st.saveText = tr("bak.saveFailName")
    return
  end
  local ok = ctx.fs.write(M.DIR .. "/" .. name, text)
  if ok == false or ok == nil then
    st.saveText = tr("bak.saveFailWrite")
    return
  end
  st.lastSaved = name
  if st.fileCache then st.fileCache[name] = nil end
  st.saveText = tr("bak.saved", { file = name, count = info.count })
end

---------------------------------------------------------------------------------------------------------------------
-- Preview view: file -> parse -> validate -> fresh read -> diff -> write only the changes

-- Phases: parse -> validate -> read -> ready (or failed) -> writing -> done; bad = unreadable file.
-- Parse, validate, diff and the rows each get their own wakeup, a full file in one callback exceeds the limit.
local function openPreview(ctx, st, f)
  st.pv = { name = f.name, path = f.path, rowState = {}, phase = "parse" }
end

local function parseStep(ctx, pv)
  local text = ctx.fs.read(pv.path)
  local ok, parsed = false, nil
  if text ~= nil then ok, parsed = pcall(ctx.backup.parse, text) end
  if ok and parsed and parsed.damaged then
    pv.phase, pv.badKey = "bad", "bak.fileDamaged"
  elseif ok and parsed then
    pv.parsed, pv.phase = parsed, "validate"
  else
    pv.phase = "bad"
  end
end

local function validateStep(ctx, pv)
  pv.valid = ctx.backup.validate(ctx.layout, pv.parsed, devCaps(ctx))
  pv.phase = "read"
  pv.warnings = {}
  for _, w in ipairs(pv.parsed.warnings) do pv.warnings[#pv.warnings + 1] = w end
  for _, w in ipairs(pv.valid.warnings) do pv.warnings[#pv.warnings + 1] = w end
  for _, w in ipairs(pv.warnings) do
    local kind = TYPE_WARN[w.code]
    if kind == "type" then pv.otherType = true end
    if w.code == "typeMissing" then pv.typeMissing = true end
    if kind == "model" then pv.otherModel = w.model end
  end
  local all = {}
  for _, r in ipairs(pv.parsed.ignored) do all[#all + 1] = r end
  for _, r in ipairs(pv.valid.rejected) do all[#all + 1] = r end
  -- By line with numeric keys: a Lua comparator inside table.sort counts on the radio even in wakeup.
  local n = #all + 1
  local keys, byKey = {}, {}
  for i, r in ipairs(all) do
    local k = (r.line or 0) * n + i
    keys[i], byKey[k] = k, r
  end
  table.sort(keys)
  pv.ignored = {}
  for i, k in ipairs(keys) do pv.ignored[i] = byKey[k] end
end

local function summaryText(ctx, pv)
  local tr = ctx.tr
  local changes = pv.changes and #pv.changes or 0
  local ignored = pv.ignored and #pv.ignored or 0
  if pv.phase == "presave" or pv.phase == "recheck" then return tr("bak.preSaving") end
  if pv.preErr and pv.phase == "ready" then return pv.preErr end
  if pv.phase == "writing" then
    local done = 0
    for _, s in pairs(pv.rowState) do if s ~= "run" then done = done + 1 end end
    return tr("bak.writing", { done = done, total = changes })
  end
  if pv.phase == "done" then
    local text
    if pv.errors > 0 then
      text = tr("bak.writeErr", { ok = pv.okCount, err = pv.errors })
    elseif pv.okCount == 1 then
      text = tr("bak.written1", { ignored = ignored })
    else
      text = tr("bak.written", { n = pv.okCount, ignored = ignored })
    end
    if pv.preSaved then text = text .. " | " .. tr("bak.preSaved", { file = pv.preSaved }) end
    return text
  end
  if changes == 1 then return tr("bak.summary1", { ignored = ignored }) end
  return tr("bak.summary", { changes = changes, ignored = ignored })
end

local function canWrite(pv)
  return pv.phase == "ready" and pv.changes ~= nil and #pv.changes > 0 and #pv.fill == 0
end

-- Change rows and ignored lines go into panels and are filled a few per wakeup (positive index = change).
local function fillStep(ctx, pv)
  local tr, p, W = ctx.tr, ctx.profile, ctx.W
  for _ = 1, M.ROWS_PER_STEP do
    local i = table.remove(pv.fill, 1)
    if not i then break end
    if i > 0 then
      local c = pv.changes[i]
      local line, s = W:row(M.defLabel(ctx, c.def), { 0, p.touch }, pv.diffPanel)
      static(ctx, line, s[1], tr("bak.change", { old = M.formatValue(ctx, c.def, c.old),
        new = M.formatValue(ctx, c.def, c.new) }))
      pv.shownState[i] = pv.rowState[i]
      pv.rowFields[i] = static(ctx, line, s[2], MARK[pv.rowState[i]] or "")
    else
      local r = pv.ignored[-i]
      W:text(form.addLine("", pv.ignoredPanel), tr("backup.ignoredLine", { line = r.line or "?",
        reason = tr("backup.reason." .. r.reason) }))
    end
  end
  if #pv.fill == 0 and pv.writeBtn then pv.writeBtn:enable(canWrite(pv)) end
end

local function buildPreview(ctx, st)
  local tr, W = ctx.tr, ctx.W
  local pv = st.pv
  st.statusShown = nil
  pv.fill, pv.rowFields, pv.shownState = {}, {}, {}
  -- Key-only radios never scroll above the first focusable field, so the file name line carries one
  local nl, nr, nb = textAndButton(ctx, tr("bak.otherFile"))
  static(ctx, nl, nr, pv.name)
  local other = focusable(st, "other", form.addButton(nl, nb, { text = tr("bak.otherFile"), press = CB.other }))
  other:enable(pv.phase ~= "writing")
  if pv.phase == "bad" then
    W:text(nil, tr(pv.badKey or "bak.fileBad"))
  elseif pv.phase == "parse" or pv.phase == "validate" then
    W:text(nil, tr("bak.fileReading"))
  else
    W:text(nil, fileMeta(ctx, pv.parsed))
    local h = pv.parsed.header
    local typeKey = "bak.sameType"
    if not h or pv.typeMissing then typeKey = "bak.unknownType" elseif pv.otherType then typeKey = "bak.otherType" end
    W:text(nil, tr(typeKey))
    W:text(nil, tr("bak.typeInfo", { file = h and h.name ~= "" and h.name or "?", rx = productName(ctx) }))
    local _, modelName = modelBase(ctx)
    for _, w in ipairs(pv.warnings) do
      W:text(nil, tr(WARN_KEY[w.code] or ("backup.warn." .. w.code), { line = w.line, file = w.model,
        model = modelName or "?", fw = w.fw, rx = (ctx.device or {}).fwText or "?" }))
    end
    pv.diffPanel = form.addExpansionPanel(tr("bak.diffHead"))
    if pv.phase == "read" then
      W:text(form.addLine("", pv.diffPanel), tr("bak.reading"))
    elseif pv.phase == "failed" then
      W:text(form.addLine("", pv.diffPanel), tr("bak.readFail", { count = #pv.readFailed }))
    elseif #pv.changes == 0 then
      W:text(form.addLine("", pv.diffPanel), tr("bak.noDiff"))
    else
      for i = 1, #pv.changes do pv.fill[#pv.fill + 1] = i end
    end
    if pv.diffPanel.open then pv.diffPanel:open(true) end
    if #pv.ignored > 0 then
      pv.ignoredPanel = form.addExpansionPanel(tr("bak.ignoredHead", { n = #pv.ignored }))
      for i = 1, #pv.ignored do pv.fill[#pv.fill + 1] = -i end
      if pv.ignoredPanel.open then pv.ignoredPanel:open(true) end
    end
  end
  pv.summaryField = W:text(nil, (pv.phase == "bad" or pv.phase == "parse" or pv.phase == "validate") and ""
    or summaryText(ctx, pv))
  pv.summaryShown = nil
  local line, bs = twoButtons(ctx)
  pv.writeBtn = nil
  if pv.phase == "done" then
    local u = focusable(st, "undo", form.addButton(line, bs[1], { text = tr("bak.undo"), press = CB.pvUndo }))
    u:enable(M.undoOf(ctx) ~= nil)
    focusable(st, "finish", form.addButton(line, bs[2], { text = tr("bak.finish"), press = CB.pvBack }))
    focusKey(st, "finish")
  else
    local c = focusable(st, "cancel", form.addButton(line, bs[1], { text = tr("bak.cancel"), press = CB.pvBack }))
    c:enable(pv.phase ~= "writing")
    local n = pv.changes and #pv.changes or 0
    local label = n == 1 and tr("bak.write1") or tr("bak.write", { n = n })
    pv.writeBtn = focusable(st, "write", form.addButton(line, bs[2], { text = label, press = CB.write }))
    pv.writeBtn:enable(canWrite(pv))
    -- Automatic rebuilds (read, diff) keep the top line; only a pressed Write keeps the focus down there
    focusKey(st, pv.focus or "other")
  end
end

local function startWrite(ctx, st, pv)
  local items = {}
  local undo = {}
  for i, c in ipairs(pv.changes) do
    items[i] = { def = c.def, value = c.new }
    undo[i] = { def = c.def, value = c.old }
    pv.rowState[i] = "run"
  end
  -- Undo keeps the receiver values from the fresh read, for this session and this receiver only
  local dev = ctx.device or {}
  ctx.backupUndo = { file = pv.name, items = undo, module = ctx.module, family = dev.family, id = dev.id }
  st.undoText = nil
  pv.phase = "writing"
  st.wantRebuild = true
  writeItems(ctx, items, function(i, ok)
    pv.rowState[i] = ok and "ok" or "err"
  end, function(ok, err)
    pv.okCount, pv.errors = ok, err
    pv.phase = "done"
    st.wantRebuild = true
  end)
end

-- Fresh read of the whole receiver, then the file; only a saved receiver is written (else the preview stays ready).
local function startPreSave(ctx, st, pv)
  pv.phase, pv.preErr = "presave", nil
  pv.preScope = scopeString(ctx, scopesFor(ctx)[1])
  st.wantRebuild = true
  ctx.jobs.readAll(ctx.engine, ctx.layout.whitelist(pv.preScope), function(failed)
    pv.preFailed = failed
  end)
end

local function finishPreSave(ctx, st, pv)
  local failed = pv.preFailed
  pv.preFailed = nil
  local text, info, name, ok
  if #failed == 0 then
    text, info = ctx.backup.serialize(ctx.layout, ctx.regs, pv.preScope, meta(ctx))
    if #info.missing == 0 then
      name = M.fileName(ctx, M.PRE_LOAD)
      if not name then
        pv.phase, pv.preErr = "ready", ctx.tr("bak.saveFailName")
        st.wantRebuild = true
        return
      end
      ok = ctx.fs.write(M.DIR .. "/" .. name, text)
    end
  end
  if not ok then
    pv.phase, pv.preErr = "ready", ctx.tr("bak.preFail")
    st.wantRebuild = true
    return
  end
  pv.preSaved = name
  if st.fileCache then st.fileCache[name] = nil end
  for _, old in ipairs(ctx.backup.prune(ctx.fs, M.DIR .. "/", modelBase(ctx) .. "_" .. M.PRE_LOAD.token .. "_",
    ctx.backup.KEEP_AUTO)) do
    if st.fileCache then st.fileCache[old] = nil end
  end
  -- The diff is compared again in the next wakeup: the save read the receiver anew, serialize and diff in one
  -- callback would come close to the instruction limit
  pv.phase = "recheck"
end

-- Review B10: the confirmed changes came from the first read; when the receiver changed since (another radio, the
-- RB box), the preview is shown again instead of writing values and an undo nobody looked at.
local function recheck(ctx, st, pv)
  local fresh = ctx.backup.diff(ctx.layout, ctx.regs, pv.valid.entries)
  local same = #fresh == #pv.changes
  for i = 1, same and #fresh or 0 do
    local a, b = fresh[i], pv.changes[i]
    if a.key ~= b.key or a.old ~= b.old or a.new ~= b.new then same = false end
  end
  if same then
    startWrite(ctx, st, pv)
    return
  end
  pv.changes, pv.confirmed = fresh, nil
  pv.phase, pv.preErr = "ready", ctx.tr("bak.diffChanged")
  st.wantRebuild = true
end

local function confirmWrite(dh)
  local p = dh.pv
  if p then
    p.confirmed = true
    p.wantWrite = true
  end
  return true
end

local function wakeupPreview(ctx, st, pv)
  local tr = ctx.tr
  local idle = tr("bak.preview")
  if pv.phase == "done" then idle = tr(pv.errors == 0 and "bak.chipWritten" or "bak.chipError") end
  showStatus(ctx, st, idle)
  if st.justBuilt then
    st.justBuilt = false
    return
  end
  if pv.phase == "parse" then
    parseStep(ctx, pv)
    if pv.phase == "bad" then st.wantRebuild = true end
    return
  end
  if pv.phase == "validate" then
    validateStep(ctx, pv)
    st.wantRebuild = true
    return
  end
  if #(pv.fill or {}) > 0 then
    fillStep(ctx, pv)
    return
  end
  if pv.phase == "read" and not pv.reading then
    pv.reading = true
    local addrs = {}
    for _, e in ipairs(pv.valid.entries) do addrs[#addrs + 1] = e.addr end
    ctx.jobs.readAll(ctx.engine, addrs, function(failed)
      pv.readFailed = failed
    end)
  end
  if pv.phase == "read" and pv.readFailed then
    if #pv.readFailed > 0 then
      pv.phase = "failed"
    else
      pv.changes = ctx.backup.diff(ctx.layout, ctx.regs, pv.valid.entries)
      pv.phase = "ready"
    end
    st.wantRebuild = true
  end
  if pv.phase == "presave" and pv.preFailed then
    finishPreSave(ctx, st, pv)
    return
  end
  if pv.phase == "recheck" then
    recheck(ctx, st, pv)
    return
  end
  if pv.wantWrite then
    pv.wantWrite = nil
    if pv.phase == "ready" and #pv.changes > 0 then
      if (pv.otherType or pv.otherModel) and not pv.confirmed then
        -- Ethos keeps dialog tables; own owner so a rebuild while it is open does not empty it, M.leave does.
        st.dlgOwner = st.dlgOwner or {}
        local dh = widgets.handle(st.dlgOwner, { pv = pv })
        local title, msg = tr("bak.confirmTitle"), tr("bak.confirmMsg")
        if not pv.otherType then
          title, msg = tr("bak.confirmModelTitle"), tr("bak.confirmModelMsg", { file = pv.otherModel })
        end
        ctx.dialog({ title = title, message = msg, buttons = {
          { label = tr("bak.confirmYes"), action = widgets.slot("bak.confirm", dh, confirmWrite) },
          { label = tr("bak.cancel"), action = widgets.dismiss } } })
      else
        startPreSave(ctx, st, pv)
      end
    end
  end
  for i, f in pairs(pv.rowFields or {}) do
    local s = pv.rowState[i]
    if s ~= pv.shownState[i] then
      pv.shownState[i] = s
      ctx.W:setText(f, MARK[s] or "")
    end
  end
  if pv.summaryField and pv.phase ~= "bad" then
    local text = summaryText(ctx, pv)
    if text ~= pv.summaryShown then
      pv.summaryShown = text
      ctx.W:setText(pv.summaryField, text)
    end
  end
end

---------------------------------------------------------------------------------------------------------------------

function M.title(ctx, st)
  if st and st.view == "preview" then return ctx.tr("bak.previewTitle") end
  return ctx.tr("bak.title")
end

function M.build(ctx, st)
  st.focusable = {}
  st.justBuilt = true
  local Wm = use("ui/widgets.lua")
  Wm.dropHandles(st)
  st.hd = Wm.handle(st, { st = st })
  CUR.h = st.hd
  if st.view == "preview" and st.pv then
    buildPreview(ctx, st)
  else
    st.view = "main"
    buildMain(ctx, st)
  end
end

function M.wakeup(ctx, st)
  if st.wantMain then
    st.wantMain = nil
    st.view = "main"
    st.pv = nil
    st.wantRebuild = true
  end
  if st.askUndo then
    st.askUndo = nil
    askUndo(ctx, st)
  end
  if st.wantUndo then
    st.wantUndo = nil
    startUndo(ctx, st)
    st.wantRebuild = true
  end
  if st.view == "preview" and st.pv then
    wakeupPreview(ctx, st, st.pv)
  else
    if st.wantOpen then
      local f = st.wantOpen
      st.wantOpen = nil
      openPreview(ctx, st, f)
      st.view = "preview"
      st.wantRebuild = true
    end
    if st.wantSave then
      st.wantSave = nil
      if not st.saving then startSave(ctx, st) end
    end
    if st.saving and st.saving.readDone then
      finishSave(ctx, st)
      st.wantRebuild = true
    end
    if st.targetDirty and st.targetField then
      st.targetDirty = nil
      ctx.W:setText(st.targetField, targetText(ctx, st))
    end
    -- The build already used this callback, so file metadata starts one wakeup later
    if st.justBuilt then
      st.justBuilt = false
    elseif not st.wantRebuild then
      loadNextMeta(ctx, st)
    end
    showStatus(ctx, st, chipText(ctx))
  end
  if st.wantRebuild then
    st.wantRebuild = nil
    ctx.rebuild()
  end
end

-- RTN in the preview goes back to the list like Cancel (not while writing); left to the app it left the page (pass 7).
function M.event(ctx, st, category, value)
  if category ~= EVT_KEY or st.view ~= "preview" or not st.pv then return nil end
  if value ~= KEY_EXIT_BREAK and value ~= KEY_RTN_BREAK then return nil end
  if st.pv.phase ~= "writing" then
    st.focusKey = "load:" .. st.pv.name
    st.wantMain = true
  end
  return true
end

function M.leave(ctx, st)
  local W = use("ui/widgets.lua")
  W.dropHandles(st.dlgOwner)
  W.dropHandles(st)
end

return M
