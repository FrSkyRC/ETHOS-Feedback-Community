-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- RB-35(S) / RB-25(S) box on its own address: basic settings, outputs, failsafe, gyro memory (one part at a time to
-- save memory).
-- Values go to the box at once, as in FrSky's RB35_S/RB25_S tools; fields stay disabled until their register is read.
local M = {}

local rb = use("core/rbbox.lua")
local widgets = use("ui/widgets.lua")
local textLib = use("ui/text.lua")
local theme = use("ui/theme.lua")

M.PARTS = { { key = "box", label = "rb.part.box" }, { key = "out", label = "rb.part.out" },
  { key = "fs", label = "rb.part.fs" }, { key = "gmem", label = "rb.part.gmem" },
  { key = "cali", label = "rb.part.cali" } }
M.CALI_PART = 5
M.TICKS = 2

-- Ethos keeps every callback for good: one closure per key, reaching the page only via CUR.h (emptied on leave).
local CUR = {}
local GET, SET, PRESS = {}, {}, {}

local function state() local h = CUR.h return h and h.st end
local function defOf(key) local st = state() return st and st.byKey and st.byKey[key] end

local function getter(key)
  GET[key] = GET[key] or function()
    local st, def = state(), defOf(key)
    local v = st and def and st.sess and st.sess:value(def)
    if v == nil then return def and def.min or 0 end
    return v
  end
  return GET[key]
end

local function setter(key)
  SET[key] = SET[key] or function(v)
    local st, def = state(), defOf(key)
    if st and def and st.sess and st.sess:known(def) then st.sess:set(def, v) end
  end
  return SET[key]
end

-- Failsafe buttons: hold, or take over the current stick position (FrSky's "Record current value").
local function presser(key, word)
  PRESS[key] = PRESS[key] or function()
    local st, def = state(), defOf(key:match("^%a+:(.+)$"))
    if st and def and st.sess and st.sess:known(def) then st.sess:command(def.addr, word) end
  end
  return PRESS[key]
end

PRESS.part = function() local st = state() return st and st.part or 1 end
local function setPart(v)
  local h = CUR.h
  if not h or h.st.part == v then return end
  h.st.part = v
  h.ctx.rebuild()
end

local copy = { from = 0, to = 0 }
local function bankName(tr, v)
  local kind, n = rb.bankLabel(v)
  if kind == "preset" then return tr("rb.bank.preset") end
  return tr("rb.bank", { n = n })
end

local function copyDo()
  local st = state()
  if st and st.sess and st.sess:known({ addr = rb.GMEM }) then
    st.sess:command(rb.GMEM_COPY, rb.copyWord(copy.from, copy.to))
  end
  return true
end

-- Copying overwrites the target bank for good: ask first, refuse a copy onto itself.
local function copyPress()
  local h = CUR.h
  if not h then return end
  local tr = h.ctx.tr
  if copy.from == copy.to then
    h.ctx.dialog({ title = tr("rb.copy"), message = tr("rb.copy.same"),
      buttons = { { label = tr("app.ok"), action = widgets.dismiss } } })
    return
  end
  h.ctx.dialog({ title = tr("rb.copy"),
    message = tr("rb.copy.ask", { from = bankName(tr, copy.from), to = bankName(tr, copy.to) }),
    buttons = { { label = tr("rb.copy.go"), action = copyDo }, { label = tr("app.cancel"), action = widgets.dismiss } },
  })
end

-- 6-axis calibration on the box (FrSky's RB35S_Calibration / RB25S_Calibration, register 0x60): one step per press, the
-- box answers when the step is done.
local function caliPress()
  local st = state()
  if st and st.sess and st.calStep < rb.CALI_STEPS then st.sess:calibrate(st.calStep) end
end

local function caliRestart()
  local h = CUR.h
  if not h then return end
  h.st.calStep = 0
  if h.st.sess then h.st.sess.cal = nil end
  h.ctx.rebuild()
end

-- FrSky's own position pictures (cali_0..5 and cali_ok of RB35S_Calibration, 301 x 200, in gfx/rbcal/, and of
-- RB25S_Calibration, 301 x 250, in gfx/rbcal25/): one in memory at a time, loaded when its step is shown, dropped on the
-- next step and on leaving.
M.CAL_DIR = "gfx/rbcal/"

local function calDir(st)
  local spec = st.sess and st.sess.spec
  return spec and spec.cal or M.CAL_DIR
end
M.CAL_MIN_H = 60
M.PANEL = 0xF2F4F7

function M.caliPicture(st)
  return st.calStep >= rb.CALI_STEPS and "cali_ok" or ("cali_" .. st.calStep)
end

local function caliBitmap(st)
  local want = M.caliPicture(st)
  if st.calName ~= want then
    st.calBmp, st.calName = false, want
    local ok, b = false, nil
    if lcd and lcd.loadBitmap then ok, b = pcall(lcd.loadBitmap, calDir(st) .. want .. ".png") end
    -- Ethos returns a 0x0 bitmap for a missing file instead of nil.
    if ok and b then
      local okW, w = pcall(b.width, b)
      if okW and (tonumber(w) or 0) > 0 then st.calBmp = b end
    end
  end
  return st.calBmp or nil
end

local function dropBitmap(st)
  st.calBmp, st.calName = nil, nil
end

-- Only the buttons go into the form; step text and picture are painted below it, so the picture gets the room.
local function caliPart(ctx, st)
  local tr = ctx.tr
  local p = ctx.profile
  local n = st.calStep + 1
  -- Whole-line buttons as on the calib6 page: in the value half the button text was cut (sim).
  local line = form.addLine("")
  local ref = ctx.W:slot(line)
  local again = tr("rb.cal.again")
  if st.calStep >= rb.CALI_STEPS then
    local full = { x = p.pad, y = ref.y, w = p.w - 2 * p.pad, h = ref.h }
    form.addButton(line, full, { text = again, press = caliRestart })
    return
  end
  local rw = ctx.W:buttonW(again, p.touch)
  local gw = p.w - 2 * p.pad - p.gap - rw
  local b = form.addButton(line, { x = p.pad, y = ref.y, w = gw, h = ref.h },
    { text = tr("rb.cal.go", { n = n }), press = caliPress })
  form.addButton(line, { x = p.w - p.pad - rw, y = ref.y, w = rw, h = ref.h }, { text = again, press = caliRestart })
  st.fields[#st.fields + 1] = { field = b, def = { cal = true } }
end

local function bankText(tr)
  return function(v) return bankName(tr, v) end
end

local function trySet(field, method, ...)
  if field and field[method] then pcall(field[method], field, ...) end
end

function M.title(ctx)
  local p = ctx.device and ctx.device.product
  return ctx.tr("page.rbbox", { name = p and p.name or "RB" })
end

-- The tool's own engine stays quiet here: the box has its own sensor.
function M.addrs() return {} end

local function addField(ctx, st, def)
  local tr = ctx.tr
  local f
  if def.kind == "choice" then
    local opts = {}
    for i, o in ipairs(def.options) do opts[i] = { o[1]:find("^%a+%.") and tr(o[1]) or o[1], o[2] } end
    f = form.addChoiceField(form.addLine(tr(def.labelKey, def.labelParams)), nil, opts, getter(def.key), setter(def.key))
  elseif def.kind == "volt" then
    -- Tenths of a volt as in FrSky's tool (Vbec 5.0-8.4 V, slave switch 7.4-25.5 V).
    f = form.addNumberField(form.addLine(tr(def.labelKey, def.labelParams)), nil, def.min, def.max, getter(def.key),
      setter(def.key))
    trySet(f, "enableInstantChange", false)
    trySet(f, "decimals", 1)
    trySet(f, "suffix", " V")
  elseif def.kind == "source" then
    local line = form.addLine(tr("rb.out", { ch = def.ch }))
    -- One list for all outputs: 24 copies of 27 entries cost about 70 KB.
    st.sources = st.sources or rb.sources()
    f = form.addChoiceField(line, nil, st.sources, getter(def.key), setter(def.key))
  elseif def.kind == "failsafe" then
    local line = form.addLine(tr("rb.out", { ch = def.ch }))
    -- Dashes pad the measured width for the button frame, as in FrSky's tool ("-Hold-").
    local slots = form.getFieldSlots(line, { "-" .. tr("rb.fs.hold") .. "-", "-" .. tr("rb.fs.rec") .. "-", "-2110 us-" })
    local b1 = form.addTextButton(line, slots[1], tr("rb.fs.hold"), presser("hold:" .. def.key, rb.WORD_HOLD))
    local b2 = form.addTextButton(line, slots[2], tr("rb.fs.rec"), presser("rec:" .. def.key, rb.WORD_REC))
    f = form.addNumberField(line, slots[3], def.min, def.max, getter(def.key), setter(def.key))
    trySet(f, "enableInstantChange", false)
    trySet(f, "text", function(v)
      if v == rb.FS_HOLD then return tr("rb.fs.hold") end
      if v == rb.FS_REC then return tr("rb.fs.recd") end
      return tostring(v) .. " us"
    end)
    st.fields[#st.fields + 1] = { field = b1, def = def }
    st.fields[#st.fields + 1] = { field = b2, def = def }
  elseif def.kind == "onoff" then
    local line = form.addLine(tr("rb.gm.on"))
    f = form.addChoiceField(line, nil, { { tr("opt.off"), 0 }, { tr("opt.on"), 1 } }, getter(def.key), setter(def.key))
  else
    local label = def.key == "gm.cur" and tr("rb.gm.cur") or def.kind == "channel" and tr("rb.gm.ch")
      or tr("rb.gm.at", { pos = def.pos })
    local line = form.addLine(label)
    f = form.addNumberField(line, nil, def.min, def.max, getter(def.key), setter(def.key))
    trySet(f, "enableInstantChange", false)
    if def.kind == "channel" then
      trySet(f, "text", function(v) return "CH" .. (v + 1) end)
    else
      trySet(f, "text", bankText(tr))
    end
  end
  st.fields[#st.fields + 1] = { field = f, def = def }
end

local function openSession(ctx, st, spec)
  if st.sess then return end
  local sp, ok, sensor = sport, false, nil
  if type(sp) == "table" and sp.getSensor then
    ok, sensor = pcall(sp.getSensor, { appIdStart = spec.base, appIdEnd = spec.base + 0x0F })
  end
  st.sess = rb.session(ok and sensor or nil, spec, ctx.clock)
end

function M.build(ctx, st)
  local tr = ctx.tr
  local p = ctx.device and ctx.device.product
  local spec = p and p.family == 3 and rb.spec(p.id)
  CUR.h = { ctx = ctx, st = st }
  st.fields, st.byKey = {}, {}
  if not spec then
    form.addStaticText(form.addLine(tr("rb.none")), nil, "")
    return
  end
  if st.part == nil then st.part = st.params and st.params.part == "cali" and M.CALI_PART or 1 end
  openSession(ctx, st, spec)
  local parts = {}
  for i, pt in ipairs(M.PARTS) do parts[i] = { tr(pt.label), i } end
  form.addChoiceField(form.addLine(tr("rb.part")), nil, parts, PRESS.part, setPart)
  st.status = form.addStaticText(form.addLine(tr("rb.state")), nil, tr("rb.search"))
  local part = M.PARTS[st.part].key
  st.calStep = st.calStep or 0
  if part == "cali" then
    caliPart(ctx, st)
  else
    dropBitmap(st)
    ctx.W:para(tr("rb.hint"))
  end
  local defs = rb.defs(spec, part)
  for _, def in ipairs(defs) do
    st.byKey[def.key] = def
    addField(ctx, st, def)
  end
  if part == "gmem" then
    local panel = form.addExpansionPanel(tr("rb.copy"))
    local l1 = panel:addLine(tr("rb.copy.from"))
    local nf = form.addNumberField(l1, nil, 0, rb.BANKS - 1, function() return copy.from end,
      function(v) copy.from = v end)
    trySet(nf, "text", bankText(tr))
    local l2 = panel:addLine(tr("rb.copy.to"))
    nf = form.addNumberField(l2, nil, 0, rb.BANKS - 1, function() return copy.to end, function(v) copy.to = v end)
    trySet(nf, "text", bankText(tr))
    local b = form.addTextButton(panel:addLine(""), nil, tr("rb.copy.go"), copyPress)
    st.fields[#st.fields + 1] = { field = b, def = { addr = rb.GMEM, copy = true } }
  end
  st.sess:watch(rb.addrs(defs))
  st.shown = {}
  for i, f in ipairs(st.fields) do
    st.shown[i] = false
    trySet(f.field, "enable", false)
  end
  st.rev, st.found, st.statusText = nil, nil, nil
end

-- Bank fields of the RB35 follow the gyro memory switch (FrSky's tool enables them only when it is on).
local function wanted(st, f)
  local s = st.sess
  if f.def.cal then return s.found and not s:calBusy() end
  if not s:known(f.def) then return false end
  local k = f.def.key
  if k == "gm.ch" or (k and k:match("^gm%.at")) then return rb.gmemOn(s.spec, s:word(rb.GMEM)) end
  return true
end

-- Status line: searching, writing/reading, a calibration step without reply, failed writes, unreadable registers.
local function statusText(ctx, s)
  local tr = ctx.tr
  if not s.found then return tr(s:searchSlow() and "rb.notFound" or "rb.search") end
  if s:calSlow() then return tr("rb.calSlow") end
  local n = s:failedCount()
  if n > 0 then return tr("rb.writeFail", { n = n }) end
  if not s:ready() then return tr("rb.busy") end
  local bad = 0
  for _, a in ipairs(s.list) do if s:unreadable(a) then bad = bad + 1 end end
  if bad > 0 then return tr("rb.unread", { n = bad }) end
  return tr("rb.found")
end

local function isBreak(value)
  return value ~= nil and (value == KEY_EXIT_BREAK or value == KEY_RTN_BREAK)
end

-- RTN while values are still queued: the page stays until they are sent (holding RTN still closes the tool).
function M.event(ctx, st, category, value)
  local s = st.sess
  if category == EVT_KEY and isBreak(value) and s and s:busy() then
    st.leaveReq = true
    return true
  end
  return false
end

function M.wakeup(ctx, st)
  local s = st.sess
  if not s then return end
  for _ = 1, M.TICKS do s:tick() end
  if st.leaveReq and not s:busy() then
    st.leaveReq = nil
    ctx.nav.back()
    return
  end
  local text = statusText(ctx, s)
  if text ~= st.statusText then
    st.statusText = text
    if st.status then trySet(st.status, "value", text) end
  end
  if st.rev == s.rev then return end
  st.rev = s.rev
  local done = s:calDone()
  if done then
    s.cal = nil
    st.calStep = done + 1
    ctx.rebuild()
    return
  end
  for i, f in ipairs(st.fields) do
    local on = wanted(st, f) and s:ready()
    if on ~= st.shown[i] then
      st.shown[i] = on
      trySet(f.field, "enable", on)
    end
  end
  if lcd and lcd.invalidate then lcd.invalidate() end
end

local function color(hex)
  lcd.color(lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF))
end

local function measure(t)
  local w = lcd.getTextSize(t)
  return w or 0
end

-- Heading and wrapped position text; the small font when the label font needs more lines than fit.
local function caption(ctx, st, w, h)
  local tr, fonts = ctx.tr, ctx.profile.fonts
  local n = st.calStep + 1
  local head = st.calStep >= rb.CALI_STEPS and tr("rb.cal.done") or tr("rb.cal.step", { n = n })
  local spec = st.sess and st.sess.spec
  local body = st.calStep < rb.CALI_STEPS and tr("rb.cal.pos" .. n, { box = spec and spec.short or "RB" }) or nil
  local lines
  for _, f in ipairs({ fonts.label, fonts.small or fonts.label }) do
    lcd.font(f)
    local _, lh = lcd.getTextSize("Ag")
    lines = { { text = head, font = f, h = lh, head = true } }
    for _, l in ipairs(body and textLib.wrap(body, w, measure) or {}) do
      lines[#lines + 1] = { text = l, font = f, h = lh }
    end
    if #lines * lh <= h then break end
  end
  return lines
end

-- Picture on the left (on a light panel: FrSky's line drawings are black), text beside it; text only without room.
function M.paint(ctx, st)
  local part = st.part and M.PARTS[st.part]
  if not (part and part.key == "cali" and st.calStep) then return end
  local p = ctx.profile
  local pal = theme.get()
  local top = form.height() + p.gap
  local x0, avW, avH = p.pad, p.w - 2 * p.pad, p.h - p.pad - top
  if avH < 20 then return end
  local b = avH >= M.CAL_MIN_H and caliBitmap(st) or nil
  local tx, tw = x0, avW
  if b then
    local bw, bh = b:width(), b:height()
    local s = math.min(1, (avH - 8) / bh, (avW * 0.55 - 8) / bw)
    local w, h = math.floor(bw * s), math.floor(bh * s)
    if h >= M.CAL_MIN_H - 8 then
      color(M.PANEL)
      lcd.drawFilledRectangle(x0, top, w + 8, h + 8)
      lcd.drawBitmap(x0 + 4, top + 4, b, w, h)
      tx = x0 + w + 8 + p.gap
      tw = avW - w - 8 - p.gap
    end
  end
  local lines = caption(ctx, st, tw, avH)
  local y = top
  for _, l in ipairs(lines) do
    if y + l.h > top + avH then break end
    color(l.head and pal.accent or pal.text)
    lcd.font(l.font)
    lcd.drawText(tx, y, l.text)
    y = y + l.h
  end
end

function M.leave(ctx, st)
  dropBitmap(st)
  if st.sess then st.sess:close() end
  st.sess, st.fields, st.byKey, st.status, st.shown, st.sources = nil, nil, nil, nil, nil, nil
  st.statusText, st.leaveReq = nil, nil
  CUR.h = nil
end

return M
