-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Diagnose (read only): receiver registers, sender channels and 3 s of live values into data/diagnose/*.txt.
local M = {}

local widgets = use("ui/widgets.lua")

M.LIVE_S = 3
M.DIR = "data/diagnose/"
M.KEEP = 10
M.PREVIEW = 6
M.CHUNK = 8
local NL = string.char(10)
local DEVICE, FIRMWARE, BASIC = 0xFE, 0xFF, 0xA4

-- Every address the receiver may hold: device, firmware, 0xA4 and all group slots of this layout.
function M.addrList(ctx)
  local L = ctx.layout
  local list = { DEVICE, FIRMWARE }
  if L.basic then list[#list + 1] = BASIC end
  for g = 1, 2 do
    for _, a in ipairs(L.groupAddrs(g)) do list[#list + 1] = a end
  end
  return list
end

local function hex3(w)
  if w == nil then return "-- -- --" end
  return string.format("%02X %02X %02X", w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF)
end

-- Short human note for a register line (option labels and numbers of all defs at that address).
function M.note(ctx, addr, w)
  local tr = ctx.tr
  if w == nil then return tr("diag.notRead") end
  if addr == DEVICE then
    local p = ctx.products.find(w & 0xFF, (w >> 8) & 0xFF)
    return p and p.name or tr("diag.unknownDevice")
  end
  if addr == FIRMWARE then
    return tr("diag.fwNote", { fw = string.format("%d.%d.%d", w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF) })
  end
  local parts = {}
  for _, def in ipairs(ctx.layout.byAddr[addr] or {}) do
    if def.kind ~= "cmd" then
      local v = ctx.layout.decode(def, w)
      local text = tostring(v)
      if def.kind == "choice" then
        for _, c in ipairs(widgets.choices(def, tr)) do
          if c[2] == v then text = c[1] end
        end
      end
      parts[#parts + 1] = text
    end
  end
  return table.concat(parts, "/")
end

local function word(st, ctx, addr)
  if st.phase == nil then return nil end
  if addr == DEVICE or addr == FIRMWARE then return st.words[addr] end
  return ctx.regs:word(addr)
end

local function rxProgress(ctx, st)
  local done = 0
  for _, a in ipairs(st.addrs) do
    if a == DEVICE or a == FIRMWARE then
      if st.words[a] ~= nil or st.errs[a] then done = done + 1 end
    else
      local c = ctx.regs:get(a)
      if c.valid or c.err then done = done + 1 end
    end
  end
  return done
end

local function start(ctx, st)
  st.run = (st.run or 0) + 1
  local run = st.run
  st.phase = "rx"
  st.addrs = M.addrList(ctx)
  st.words, st.errs = {}, {}
  st.fixedDone, st.cfgDone = 0, false
  st.channels, st.live, st.samples = nil, {}, 0
  st.file, st.saveErr, st.saving, st.notes = nil, nil, nil, {}
  local E = ctx.engine
  for _, a in ipairs({ DEVICE, FIRMWARE }) do
    E:push({ op = "read", addr = a,
      onDone = function(w)
        if run ~= st.run then return end
        st.words[a] = w
        st.fixedDone = st.fixedDone + 1
      end,
      onError = function(reason)
        if run ~= st.run then return end
        st.errs[a] = reason
        st.fixedDone = st.fixedDone + 1
      end }, E.HIGH)
  end
  st.cfgQueue, st.cfgNext, st.cfgOpen = {}, 1, 0
  for _, a in ipairs(st.addrs) do
    if a ~= DEVICE and a ~= FIRMWARE then st.cfgQueue[#st.cfgQueue + 1] = a end
  end
end

-- Queues the next chunk of register reads; queueing all 39 at once costs too many instructions for one wakeup.
local function queueReads(ctx, st)
  local q = st.cfgQueue
  if not q then return end
  if #q == 0 then st.cfgDone = true end
  if st.cfgNext > #q then return end
  local chunk = {}
  for i = st.cfgNext, math.min(#q, st.cfgNext + M.CHUNK - 1) do chunk[#chunk + 1] = q[i] end
  st.cfgNext = st.cfgNext + #chunk
  st.cfgOpen = st.cfgOpen + 1
  local run = st.run
  ctx.jobs.readAll(ctx.engine, chunk, function(failed)
    if run ~= st.run then return end
    for _, f in ipairs(failed) do st.errs[f.addr] = f.reason end
    st.cfgOpen = st.cfgOpen - 1
    if st.cfgOpen == 0 and st.cfgNext > #st.cfgQueue then st.cfgDone = true end
  end)
end

function M.fileName(ctx)
  local info = ctx.modelInfo()
  return "diag_" .. ctx.store.fileName(info.name ~= "" and info.name or "model") .. "_" .. ctx.dateText() .. ".txt"
end

-- Notes decode every option label, so each (address, word) pair is decoded once per pass.
local function noteOf(ctx, st, addr, w)
  st.notes = st.notes or {}
  local key = addr .. ":" .. tostring(w)
  local n = st.notes[key]
  if n == nil then
    n = M.note(ctx, addr, w)
    st.notes[key] = n
  end
  return n
end

local function regLine(ctx, st, a)
  local w = word(st, ctx, a)
  local line = string.format("0x%02X %s %s", a, hex3(w), noteOf(ctx, st, a, w))
  if w == nil and st.errs[a] then line = line .. " (" .. tostring(st.errs[a]) .. ")" end
  return line
end

local function headLines(ctx)
  local info = ctx.modelInfo()
  local v = {}
  local okV, ver = pcall(system.getVersion)
  if okV and type(ver) == "table" then v = ver end
  local dev = ctx.device or {}
  local out = {
    "StabiPlus " .. tostring(APP_VERSION) .. " diagnose (read only)",
    "date=" .. ctx.dateText(),
    "ethos=" .. tostring(v.version or "") .. " board=" .. tostring(v.board or "") .. " simulation=" ..
      tostring(v.simulation == true),
    "model=" .. tostring(info.name) .. " path=" .. tostring(info.path),
    "module=" .. tostring(ctx.module),
    "device family=" .. tostring(dev.family) .. " id=" .. tostring(dev.id) .. " product=" ..
      tostring(dev.product and dev.product.name or "") .. " fw=" .. tostring(dev.fwText or ""),
  }
  -- Errors the tool caught this session (newest last, at most 20): the error dialog points here
  for _, e in ipairs(ctx.errors or {}) do out[#out + 1] = "error=" .. tostring(e) end
  out[#out + 1] = ""
  out[#out + 1] = "[registers] addr D1 D2 D3 note"
  return out
end

-- Report sections in order; each part is small enough for one wakeup on a radio.
local function reportParts(st)
  local parts = { { "head" } }
  local addrs = st.addrs or {}
  for i = 1, #addrs, M.CHUNK do parts[#parts + 1] = { "regs", i, math.min(#addrs, i + M.CHUNK - 1) } end
  parts[#parts + 1] = { "channels" }
  parts[#parts + 1] = { "live" }
  return parts
end

local function addPart(ctx, st, part, out)
  local kind = part[1]
  if kind == "head" then
    for _, l in ipairs(headLines(ctx)) do out[#out + 1] = l end
  elseif kind == "regs" then
    for i = part[2], part[3] do out[#out + 1] = regLine(ctx, st, st.addrs[i]) end
  elseif kind == "channels" then
    out[#out + 1] = ""
    out[#out + 1] = "[channels] index name direction min max center"
    for _, c in ipairs(st.channels or {}) do
      out[#out + 1] = string.format("CH%d %s %s %s %s %s", c.index, tostring(c.name), tostring(c.direction),
        tostring(c.min), tostring(c.max), tostring(c.center))
    end
  else
    out[#out + 1] = ""
    out[#out + 1] = string.format("[live] %d samples over %.1f s: index min max last", st.samples or 0, M.LIVE_S)
    local idx = {}
    for i in pairs(st.live or {}) do idx[#idx + 1] = i end
    table.sort(idx)
    for _, i in ipairs(idx) do
      local l = st.live[i]
      out[#out + 1] = string.format("CH%d %s %s %s", i, tostring(l.min), tostring(l.max), tostring(l.last))
    end
    out[#out + 1] = ""
  end
end

function M.report(ctx, st)
  local out = {}
  for _, part in ipairs(reportParts(st)) do addPart(ctx, st, part, out) end
  return table.concat(out, NL)
end

-- One report part per call; the file is written after the last part.
local function saveStep(ctx, st)
  local sv = st.saving
  if not sv then
    sv = { parts = reportParts(st), i = 1, out = {} }
    st.saving = sv
  end
  local part = sv.parts[sv.i]
  if part then
    addPart(ctx, st, part, sv.out)
    sv.i = sv.i + 1
    return false
  end
  st.saving = nil
  local name = M.fileName(ctx)
  local ok, err = ctx.fs.write(M.DIR .. name, table.concat(sv.out, NL))
  if ok == false then
    st.saveErr = tostring(err)
  else
    st.file = name
    -- Review D: the files were never removed; the newest M.KEEP of this model stay
    if ctx.fs.list and ctx.fs.remove then
      local prefix = name:match("^(.*_)%d%d%d%d%-") or name
      ctx.backup.prune(ctx.fs, M.DIR, prefix, M.KEEP, ".txt")
    end
  end
  return true
end

local function stepTexts(ctx, st)
  local tr = ctx.tr
  local total = #(st.addrs or M.addrList(ctx))
  local rx
  if st.phase == "rx" or st.phase == nil then
    rx = tr("diag.rx", { done = st.phase and rxProgress(ctx, st) or 0, total = total })
  else
    local failed = 0
    for _ in pairs(st.errs or {}) do failed = failed + 1 end
    if failed > 0 then
      rx = tr("diag.rxFail", { done = total - failed, total = total, failed = failed })
    else
      rx = tr("diag.rx", { done = total, total = total })
    end
  end
  local radio, live = tr("diag.radioWait"), tr("diag.liveWait")
  if st.channels then radio = tr("diag.radio", { n = #st.channels }) end
  if st.phase == "live" then
    local sec = math.min(M.LIVE_S, ctx.clock() - (st.liveStart or ctx.clock()))
    live = tr("diag.live", { sec = string.format("%.1f", sec) })
  elseif st.phase == "done" then
    live = tr("diag.live", { sec = string.format("%.1f", M.LIVE_S) })
  end
  return rx, radio, live
end

-- Folder and file name get a row each; in one row the folder was cut on 480 and 640 (sim).
local function resultText(ctx, st)
  local tr = ctx.tr
  if st.phase ~= "done" then return tr("diag.running"), "" end
  if st.file then return tr("diag.saved", { dir = M.DIR }), st.file end
  return tr("diag.saveFailed", { err = st.saveErr or "?" }), ""
end

local function previewLine(ctx, st, addr)
  local w = word(st, ctx, addr)
  if w == nil and (st.phase == "rx" or st.phase == nil) then return string.format("0x%02X  .. .. ..", addr) end
  return string.format("0x%02X  %s  %s", addr, hex3(w), noteOf(ctx, st, addr, w))
end

function M.previewAddrs(ctx)
  local L = ctx.layout
  local list = { DEVICE, FIRMWARE }
  if L.basic then list[#list + 1] = BASIC end
  if L.groups and L.groups[1] then
    for _, s in ipairs({ 0, 1, 6 }) do list[#list + 1] = L.slotAddr(1, s) end
  end
  while #list > M.PREVIEW do list[#list] = nil end
  return list
end

function M.title(ctx)
  return ctx.tr("page.diagnose")
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}

local function pressAgain()
  local s = CUR.h and CUR.h.st
  if s and s.phase == "done" then s.wantStart = true end
end

local function pressDone()
  local c = CUR.h and CUR.h.ctx
  if c then c.nav.back() end
end

function M.build(ctx, st)
  local tr = ctx.tr
  ctx.status(tr("diag.readOnly"))
  st.shownKey, st.previewKey = nil, nil
  local function full(text)
    return (ctx.W:text(nil, text))
  end
  st.f = {}
  local rx, radio, live = stepTexts(ctx, st)
  st.f.rx, st.f.radio, st.f.live = full(rx), full(radio), full(live)
  local total = #M.addrList(ctx)
  st.pAddrs = M.previewAddrs(ctx)
  local head = form.addLine(tr("diag.preview"))
  form.addStaticText(head, nil, tr("diag.excerpt", { n = #st.pAddrs, total = total }))
  st.f.preview = {}
  for i, a in ipairs(st.pAddrs) do st.f.preview[i] = full(previewLine(ctx, st, a)) end
  local result, file = resultText(ctx, st)
  st.f.result, st.f.file = full(result), full(file)
  local line, slots = ctx.W:row("", ctx.W:spread(2))
  widgets.dropHandles(st)
  CUR.h = widgets.handle(st, { st = st, ctx = ctx })
  st.f.again = form.addButton(line, slots[1], { text = tr("diag.again"), press = pressAgain })
  st.f.done = form.addButton(line, slots[2], { text = tr("diag.done"), press = pressDone })
  st.f.again:enable(st.phase == "done")
  if st.phase == nil then st.wantStart = true end
end

function M.wakeup(ctx, st)
  if st.wantStart then
    st.wantStart = false
    start(ctx, st)
    if st.f and st.f.again then st.f.again:enable(false) end
    -- Review F: start comes in the wakeup that built the page; the texts and the preview follow in the next one
    -- (all in one call: 10716 instructions at S en)
    return
  elseif st.phase == "rx" then
    queueReads(ctx, st)
  end
  if st.phase == "rx" then
    -- A silent receiver would cost 3 s per address; once the engine gives up, the rest is marked unread
    if ctx.engine:status().mode == "offline" and st.fixedDone >= 2 then ctx.engine:clear("diagnose") end
    if st.fixedDone >= 2 and st.cfgDone then
      -- Review F: the sender channels, the first snapshot and the texts in one wakeup took 10716 instructions;
      -- the channels take this wakeup alone, the live phase starts in the next
      st.channels = ctx.radio:channels()
      st.phase = "live"
      st.liveStart = ctx.clock()
      return
    end
  end
  if st.phase == "live" then
    local snap = ctx.radio:snapshot()
    for i, v in pairs(snap) do
      local l = st.live[i]
      if not l then
        st.live[i] = { min = v, max = v, last = v }
      else
        if v < l.min then l.min = v end
        if v > l.max then l.max = v end
        l.last = v
      end
    end
    st.samples = st.samples + 1
    if ctx.clock() - st.liveStart >= M.LIVE_S then st.phase = "save" end
  elseif st.phase == "save" then
    if saveStep(ctx, st) then
      st.phase = "done"
      if st.f and st.f.again then st.f.again:enable(true) end
    end
  end
  if not st.f then return end
  local W = ctx.W
  local sec = st.phase == "live" and math.floor((ctx.clock() - st.liveStart) * 10) or 0
  local key = tostring(st.phase) .. ":" .. tostring(ctx.regs.rev) .. ":" .. tostring(st.fixedDone) .. ":" .. sec
  if key == st.shownKey then return end
  st.shownKey = key
  local rx, radio, live = stepTexts(ctx, st)
  W:setText(st.f.rx, rx)
  W:setText(st.f.radio, radio)
  W:setText(st.f.live, live)
  local pkey = tostring(ctx.regs.rev) .. ":" .. tostring(st.fixedDone) .. ":" .. tostring(st.phase == "rx")
  if pkey ~= st.previewKey then
    st.previewKey = pkey
    for i, a in ipairs(st.pAddrs or {}) do W:setText(st.f.preview[i], previewLine(ctx, st, a)) end
  end
  local result, file = resultText(ctx, st)
  W:setText(st.f.result, result)
  W:setText(st.f.file, file)
end

function M.leave(ctx, st)
  ctx.status(nil)
  widgets.dropHandles(st)
end

return M
