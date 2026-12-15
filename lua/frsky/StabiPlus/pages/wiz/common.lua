-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Helpers for the wizard frame and steps 1-3: shared plan input, paint area, colours, tiles and text.
local widgets = use("ui/widgets.lua")
local textLib = use("ui/text.lua")
local radioLib = use("core/radio.lua")

local M = {}

-- Ethos keeps every callback for the Lua lifetime: steps reach page data only through this droppable handle.
M.handle = widgets.handle
M.slot, M.dismiss, M.dialogHandle = widgets.slot, widgets.dismiss, widgets.dialogHandle

local theme = use("ui/theme.lua")

local ALLOWED = {
  modelType = { "plane", "glider" }, ail = { 0, 1, 2, 4 }, flaps = { 0, 2, 4 }, tail = { "cross", "v", "none" },
  ele = { 1, 2, 4 }, rud = { 1, 2 },
}
M.ALLOWED = ALLOWED
-- Rudder counts of a delta; plan input version 2 is the first whose rud counts on a delta.
local DELTA_RUD = { 0, 1, 2 }
M.DELTA_RUD = DELTA_RUD
M.INPUT_VERSION = 2

-- Sender channel names that already describe a surface or a receiver function; anything else is an extra.
-- Matched at the start of a word ("Beleuchtung" holds "ele", "Anthrazit" holds "thr"); SHORT and WHOLE only as whole
-- words ("Modelllicht" starts with "mode").
local KNOWN = { "quer", "ail", "höhe", "hoehe", "ele", "seite", "rud", "gas", "thr", "motor", "gain", "empf",
  "gyro", "modus", "flug", "klappe", "flap", "wölb", "woelb", "elevon", "vator", "stabi", "leitwerk" }
local SHORT = { "qr", "hr", "sr", "wk", "v", "mode" }

function M.colors() return theme.get() end

function M.color(hex)
  lcd.color(lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF))
end

local function oneOf(v, list)
  for _, a in ipairs(list) do
    if v == a then return true end
  end
  return false
end
M.oneOf = oneOf

function M.indexOf(list, v)
  for i, a in ipairs(list) do
    if a == v then return i end
  end
  return nil
end

function M.modelInfo(ctx)
  local ok, info = pcall(function() return ctx.modelInfo and ctx.modelInfo() end)
  if ok and type(info) == "table" then return info end
  return {}
end

function M.modelPath(ctx)
  local info = M.modelInfo(ctx)
  return info.path or info.name or "default"
end

-- Model name as a flat file name part, e.g. "Extra 330" -> "Extra_330".
function M.fileBase(ctx)
  return ctx.store.fileName(M.modelInfo(ctx).name)
end

function M.regValue(ctx, key)
  local def = ctx.layout and ctx.layout.defs and ctx.layout.defs[key]
  if not def then return nil end
  return widgets.read(ctx.regs, def)
end

function M.isFunctionName(name)
  local l = tostring(name or ""):lower()
  if l:match("^%s*$") or l:match("^ch%s*%d+$") then return true end
  for _, k in ipairs(KNOWN) do
    local at = 1
    while true do
      local i = l:find(k, at, true)
      if not i then break end
      -- Word start: the first letter of the name or after a character that is no ASCII letter or digit
      if i == 1 or not l:sub(i - 1, i - 1):match("[%w]") then return true end
      at = i + 1
    end
  end
  for _, k in ipairs(SHORT) do
    if l:find("%f[%w]" .. k .. "%d*%f[%W]") then return true end
  end
  return false
end

-- Function a sender channel name stands for (ail, ele, rud, thr, flap, elevon, vtail), nil when unknown or mixed.
function M.nameCategory(name)
  local l = tostring(name or ""):lower()
  if l:match("^%s*$") or l:match("^ch%s*%d+$") then return nil end
  local hit, n = nil, 0
  local function add(cat)
    if hit ~= cat then hit, n = cat, n + 1 end
  end
  -- V-tail as Ethos and the usual names write it: Ruddervator, V-Tail, V Tail, V-Leitwerk, V1/V2, "V links".
  local vtail = l:find("rvator", 1, true) or l:find("v[%s%-_]?tail") or l:find("v[%s%-_]?leitwerk")
    or l:find("%f[%w]v%d*%f[%W]")
  local flaperon = l:find("flaperon", 1, true)
  if l:find("elevon", 1, true) then add("elevon") end
  if vtail then add("vtail") end
  if l:find("quer", 1, true) or l:find("%f[%w]ail") or l:find("%f[%w]qr%d*%f[%W]") or flaperon then add("ail") end
  if l:find("höhe", 1, true) or l:find("hÖhe", 1, true) or l:find("hoehe", 1, true) or l:find("%f[%w]hr%d*%f[%W]")
    or l:find("%f[%w]ele%f[%A]") or l:find("%f[%w]elevat") then add("ele") end
  if l:find("seite", 1, true) or (l:find("%f[%w]rud") and not vtail) or l:find("%f[%w]sr%d*%f[%W]") then add("rud") end
  if l:find("%f[%w]gas") or l:find("%f[%w]thr") or l:find("%f[%w]motor") then add("thr") end
  if not flaperon and radioLib.looksLikeFlap(l) then add("flap") end
  if n == 1 then return hit end
  return nil
end

-- Name categories that fit a planned channel; elevons and V-tail halves serve two axes.
local FITS = { ail = { ail = true }, ele = { ele = true }, rud = { rud = true }, thr = { thr = true },
  elevon = { ail = true, ele = true, elevon = true }, ruddervator = { ele = true, rud = true, vtail = true } }

-- Sender channel names by channel number (1-based), empty when the radio cannot be read.
function M.channelNames(ctx)
  local out = {}
  if not (ctx.radio and ctx.radio.channels) then return out end
  local ok, chans = pcall(ctx.radio.channels, ctx.radio)
  if not ok or type(chans) ~= "table" then return out end
  for _, c in ipairs(chans) do
    if c.index then out[c.index] = c.name end
  end
  return out
end

-- Stabilized channels (and CH3 with a motor) whose sender name says another function: a different channel order (TAER).
function M.nameIssues(res, names)
  local list = {}
  for ch = 1, 24 do
    local c = res and res.channels and res.channels[ch]
    local fits = c and ((c.stab and FITS[c.func]) or (ch == 3 and c.func == "thr" and FITS.thr))
    local cat = fits and M.nameCategory(names[ch])
    if cat and not fits[cat] then list[#list + 1] = { ch = ch, name = names[ch], role = c.role or c.func } end
  end
  return list
end

-- Surfaces named in the sender on a channel the plan does not stabilize as such (the other way round of nameIssues):
-- an aileron on CH6 while the plan stabilizes CH5 would fly without gyro on that side.
local SURFACE = { ail = true, ele = true, rud = true, elevon = true, vtail = true }
function M.nameMisses(res, names)
  local list = {}
  for ch = 1, 24 do
    local cat = M.nameCategory(names[ch])
    if cat and SURFACE[cat] then
      local c = res and res.channels and res.channels[ch]
      local fits = c and c.stab and FITS[c.func]
      if not (fits and fits[cat]) then
        list[#list + 1] = { ch = ch, name = names[ch], role = (c and (c.role or c.func)) or "free" }
      end
    end
  end
  return list
end

-- Both checks in channel order, each channel once: what Modellart shows and what blocks Weiter there.
function M.nameProblems(res, names)
  local byCh = {}
  for _, i in ipairs(M.nameIssues(res, names)) do byCh[i.ch] = i end
  for _, i in ipairs(M.nameMisses(res, names)) do byCh[i.ch] = byCh[i.ch] or i end
  local list = {}
  for ch = 1, 24 do
    if byCh[ch] then list[#list + 1] = byCh[ch] end
  end
  return list
end

-- Plan counts from the sender's channel names (the Ethos model the user flies); nil when no surface is named, then
-- the plan comes from the store, the receiver or the defaults (initInput). Counts the plan cannot take stay as they
-- are, so the step shows the plan's own conflict instead of a guess. Second result: the names per category.
function M.countsFromNames(names)
  local n = { ail = 0, ele = 0, rud = 0, flap = 0, elevon = 0, vtail = 0, thr = 0 }
  local any = false
  for ch = 1, 24 do
    if ch < 13 or ch > 15 then
      local cat = M.nameCategory(names[ch])
      if cat and n[cat] then
        n[cat] = n[cat] + 1
        if cat ~= "thr" then any = true end
      end
    end
  end
  if not any then return nil, n end
  local out = { motor = n.thr > 0, flaps = n.flap == 0 and 0 or (n.flap <= 2 and 2 or 4) }
  if n.elevon > 0 then
    out.tail, out.ail, out.ele, out.rud = "none", 2, 1, n.rud
  elseif n.vtail > 0 then
    out.tail, out.ail, out.ele, out.rud = "v", n.ail, 1, 1
  else
    out.tail, out.ail, out.ele, out.rud = "cross", n.ail, math.max(1, n.ele), math.max(1, n.rud)
  end
  return out, n
end

local G1_IN, G2_IN = { 1, 2, 4, 5, 6 }, { 7, 8, 9, 10, 11 }

-- Plan input from the receiver's channel modes (a model set up with the FrSky tool); nil while unread or at factory state.
function M.fromReceiver(ctx)
  local wing = M.regValue(ctx, "g1.wing")
  if wing == nil then return nil end
  local axis, factory = {}, wing == 0
  for _, ch in ipairs(G1_IN) do
    local v = M.regValue(ctx, "g1.ch" .. ch .. ".fn")
    if v == nil then return nil end
    axis[ch] = v == 0
    if v ~= 0 then factory = false end
  end
  if ctx.layout and ctx.layout.defs and ctx.layout.defs["g2.stab"] then
    local on = M.regValue(ctx, "g2.stab")
    if on == nil then return nil end
    if on ~= 1 then factory = false end
    for _, ch in ipairs(G2_IN) do
      local v = M.regValue(ctx, "g2.ch" .. ch .. ".fn")
      if v == nil then return nil end
      if v ~= 0 then factory = false end
      -- A switched-off group 2 stabilizes nothing, whatever its channel modes say
      axis[ch] = on == 1 and v == 0
    end
  end
  if factory then return nil end
  local function all(list)
    for _, ch in ipairs(list) do
      if not axis[ch] then return false end
    end
    return true
  end
  local input = { modelType = "plane", flaps = 0, ele = 1, rud = 1 }
  -- A count is taken only when all its inputs are axes, so the plan never turns an AUX input into a stabilized one
  if wing == 1 then
    input.tail, input.ail = "none", 2
    if all({ 4, 9 }) then input.rud = 2 elseif axis[4] then input.rud = 1 else input.rud = 0 end
    return input
  end
  input.tail = wing == 2 and "v" or "cross"
  if all({ 1, 5, 7, 10 }) then input.ail = 4 elseif all({ 1, 5 }) then input.ail = 2
  elseif axis[1] then input.ail = 1 else input.ail = 0 end
  if all({ 2, 6, 8, 11 }) then input.ele = 4 elseif all({ 2, 6 }) then input.ele = 2 end
  if all({ 4, 9 }) then input.rud = 2 end
  return input
end

-- Extras (smoke, lights, retracts ...) keep the sender channel they already use.
function M.extrasFromModel(ctx)
  local list = {}
  if not (ctx.radio and ctx.radio.channels) then return list end
  local ok, chans = pcall(ctx.radio.channels, ctx.radio)
  if not ok or type(chans) ~= "table" then return list end
  for _, c in ipairs(chans) do
    local idx = c.index
    if idx and (idx < 13 or idx > 15) and not M.isFunctionName(c.name) then
      list[#list + 1] = { name = c.name, ch = idx, from = idx }
    end
  end
  return list
end

local function copyExtras(src)
  local out = {}
  for _, e in ipairs(src or {}) do
    if type(e) == "table" and e.name then out[#out + 1] = { name = e.name, ch = e.ch, from = e.from or e.ch } end
  end
  return out
end
M.copyExtras = copyExtras

-- Start values: the stored plan of this model, else what the receiver holds now; returns input and origin
-- ("store", "receiver" or "default").
function M.initInput(ctx)
  local src, origin
  local ps = ctx.planState
  if type(ps) == "table" then
    if type(ps.input) == "table" then src = ps.input elseif type(ps.plan) == "table" then src = ps.plan end
  end
  if not src and ctx.store and ctx.fs then
    local ok, rec = pcall(ctx.store.load, ctx.fs, M.modelPath(ctx))
    if ok and type(rec) == "table" and type(rec.plan) == "table" then src = rec.plan end
  end
  if src then
    origin = "store"
  else
    -- Without a plan of this script a receiver set up elsewhere keeps its channel modes when the user clicks through
    src = M.fromReceiver(ctx)
    origin = src and "receiver" or "default"
  end
  local input = {}
  if src then
    for _, k in ipairs({ "modelType", "ail", "flaps", "tail", "ele", "rud", "mount", "motor" }) do input[k] = src[k] end
    input.extras = copyExtras(src.extras)
  else
    local wing = M.regValue(ctx, "g1.wing")
    if wing == 1 then
      input.tail, input.ail = "none", 2
    elseif wing == 2 then
      input.tail = "v"
    end
  end
  if not oneOf(input.mount, { 0, 1, 2, 3 }) then input.mount = M.regValue(ctx, "g1.mount") or 0 end
  if not oneOf(input.mount, { 0, 1, 2, 3 }) then input.mount = 0 end
  if not input.extras or #input.extras == 0 then input.extras = M.extrasFromModel(ctx) end
  local rud = input.rud
  -- Plans stored before INPUT_VERSION never had a delta rudder (the plan ignored rud there), whatever rud they hold
  if origin == "store" and src.v ~= M.INPUT_VERSION then rud = nil end
  local n = ctx.plan.normalize(input)
  for k, list in pairs(ALLOWED) do
    input[k] = oneOf(n[k], list) and n[k] or ctx.plan.normalize({})[k]
  end
  -- A delta has 0..2 rudder servos (CH4, CH9); ALLOWED holds the counts of a tailed model
  if input.tail == "none" then input.rud = oneOf(rud, DELTA_RUD) and rud or 0 end
  -- Saved with the plan (step 3 stores every plain input field), so a chosen delta rudder survives a reload
  input.v = M.INPUT_VERSION
  return input, origin
end

-- Tail change shared by steps 1 and 3: a delta flies on two elevons and has no rudder until one is chosen.
function M.setTail(input, tail)
  input.tail = tail
  if tail == "none" then
    input.ail, input.rud = 2, 0
  elseif not oneOf(input.rud, ALLOWED.rud) then
    input.rud = 1
  end
end

function M.input(ctx, st)
  if st.planInput == nil then
    st.planInput, st.planOrigin = M.initInput(ctx)
    st.planRev = (st.planRev or 0) + 1
    st.planOriginRev = st.planRev
  end
  return st.planInput
end

-- True while the plan input is still the one taken over from the receiver (no change in steps 1-3 yet).
function M.fromRx(st)
  return st.planOrigin == "receiver" and st.planRev == st.planOriginRev
end

-- Marks the plan input as changed; the next result() call solves again.
function M.touch(st)
  st.planRev = (st.planRev or 0) + 1
end

function M.caps(ctx)
  local c = ctx.caps or (ctx.device and ctx.device.caps) or {}
  local out = {}
  for k, v in pairs(c) do out[k] = v end
  if out.id == nil and ctx.device then out.id = ctx.device.id end
  return out
end

-- Solved plan for the current input; steps 4-7 read st.planResult.
function M.result(ctx, st)
  local input = M.input(ctx, st)
  if st.planResult == nil or st.solvedRev ~= st.planRev then
    st.planResult = ctx.plan.solve(input, M.caps(ctx))
    st.solvedRev = st.planRev
  end
  return st.planResult
end

-- Last solved plan without solving again: paint may run before the wakeup that solves a changed input.
function M.lastResult(ctx, st)
  if st.planResult ~= nil then return st.planResult end
  return M.result(ctx, st)
end

-- True while the input changed and the next result() call would solve the plan again.
function M.stale(st)
  return st.planInput ~= nil and (st.planResult == nil or st.solvedRev ~= st.planRev)
end

-- Width of a text in the form font (FONT_STD); form fields cut or overflow text wider than their rect.
function M.textW(text)
  if FONT_STD ~= nil then lcd.font(FONT_STD) end
  return (lcd.getTextSize(textLib.clean(tostring(text or ""))))
end

-- getFieldSlots sizes a text slot without any margin on 640/800 radios, so buttons get the text plus a pad each side.
function M.buttonW(ctx, text)
  return M.textW(text) + 2 * ctx.profile.pad
end

-- Free region below the real form lines; Ethos hides or crosses drawings above form.height().
function M.area(ctx, inset)
  inset = inset or 4
  local p = ctx.profile
  local w, h = p.w, p.h
  if (not w or w <= 0) and lcd.getWindowSize then w, h = lcd.getWindowSize() end
  local top = 0
  if form.height then
    local ok, fh = pcall(form.height)
    if ok and type(fh) == "number" then top = fh end
  end
  return { x = p.pad, y = top + inset, w = w - 2 * p.pad, h = h - top - 2 * inset }
end

-- Focus survives a rebuild only when set again; the frame falls back to Weiter when a step sets none.
function M.focus(st, field)
  if not (field and field.focus) then return false end
  field:focus()
  st.focusSet = true
  return true
end

function M.status(ctx)
  local tr = ctx.tr
  local s = ctx.engine:status()
  if s.mode == "offline" then return tr("wiz.st.offline") end
  if s.mode == "job" and (s.total or 0) == 0 then return tr("wiz.st.jobBusy") end
  if s.mode == "job" or s.mode == "read" then return tr("wiz.st." .. s.mode, { done = s.done, total = s.total }) end
  if s.mode == "write" then return tr("wiz.st.write") end
  return tr("wiz.st.idle")
end

function M.setEnabled(field, cache, key, on)
  on = on and true or false
  if cache[key] == on then return end
  cache[key] = on
  if field and field.enable then field:enable(on) end
end

function M.setText(field, cache, key, text)
  text = tostring(text or "")
  if cache[key] == text then return end
  cache[key] = text
  if field and field.value then field:value(textLib.clean(text)) end
end

local function measure(s)
  return (lcd.getTextSize(s))
end

function M.fit(text, maxW)
  text = textLib.clean(text)
  if maxW <= 0 then return "" end
  return (textLib.fit(text, maxW, measure))
end

-- Word-wrapped text in the current font; stops before maxY and returns the next free y.
function M.wrapped(x, y, w, maxY, text)
  local lines, cur = {}, ""
  -- textLib.words keeps "0 %" together: "CH13 über" / "0 %" put the unit alone on a line (simulator 13.12.).
  for _, word in ipairs(textLib.words(text)) do
    local try = cur == "" and word or (cur .. " " .. word)
    if cur ~= "" and lcd.getTextSize(try) > w then
      lines[#lines + 1] = cur
      cur = word
    else
      cur = try
    end
  end
  if cur ~= "" then lines[#lines + 1] = cur end
  local _, lh = lcd.getTextSize("Ag")
  for _, l in ipairs(lines) do
    if y + lh > maxY then break end
    local s = M.fit(l, w)
    if s ~= "" then lcd.drawText(x, y, s) end
    y = y + lh
  end
  return y
end

function M.textH(font)
  if font then lcd.font(font) end
  local _, h = lcd.getTextSize("Ag")
  return h or 14
end

-- Paint repeats the same tile texts on every refresh; bounded, keyed by font, width and text only.
local linesCache, linesCount = {}, 0
local MAX_LINES = 32

-- One line if it fits, else the word break with the narrowest two lines, else one line cut with "..".
function M.twoLines(text, maxW, font)
  text = textLib.clean(tostring(text or ""))
  if maxW <= 0 then return { "" } end
  local key = tostring(font) .. "|" .. maxW .. "|" .. text
  local hit = linesCache[key]
  if hit then return hit end
  if font then lcd.font(font) end
  local out
  if (lcd.getTextSize(text)) <= maxW then
    out = { text }
  else
    local words = textLib.words(text)
    local bestW
    for i = 1, #words - 1 do
      local a, b = table.concat(words, " ", 1, i), table.concat(words, " ", i + 1)
      local w = math.max((lcd.getTextSize(a)), (lcd.getTextSize(b)))
      if w <= maxW and (bestW == nil or w < bestW) then out, bestW = { a, b }, w end
    end
    out = out or { M.fit(text, maxW) }
  end
  if linesCount >= MAX_LINES then linesCache, linesCount = {}, 0 end
  linesCache[key] = out
  linesCount = linesCount + 1
  return out
end

-- One row of equal tiles (title + subtitle, optional icon above); returns the tile rects for touch hits.
-- The Ethos model wizard's own tail pictures (rear view): normal, V-tail; Ethos has no flying wing picture, so that
-- one is ours in the same style (tools/gen_wingpics.py).
M.TAIL_PICS = { "SYSTEM:/bitmaps/system/tail_traditional.png", "SYSTEM:/bitmaps/system/tail_v.png",
  "gfx/flyingwing.png" }

-- A picture scaled into the box and centred; loaded once, a missing file draws nothing.
local bitmaps = {}
function M.picture(name, x, y, w, h)
  if bitmaps[name] == nil then
    -- A missing SYSTEM: file would put "Bitmap::load(...) failed" into the Ethos log (see ui/plane.lua).
    local okOpen, f = true, true
    if name:sub(1, 7) == "SYSTEM:" and io and io.open then okOpen, f = pcall(io.open, name, "rb") end
    if okOpen and not f then
      bitmaps[name] = false
    else
      if okOpen and type(f) ~= "boolean" then pcall(f.close, f) end
      local ok, b = pcall(lcd.loadBitmap, name)
      bitmaps[name] = ok and b or false
    end
  end
  local b = bitmaps[name]
  if not b then return end
  local bw, bh = b:width(), b:height()
  if bw <= 0 or bh <= 0 then return end
  local s = math.min(w / bw, h / bh)
  local dw, dh = math.floor(bw * s), math.floor(bh * s)
  lcd.drawBitmap(x + math.floor((w - dw) / 2), y + math.floor((h - dh) / 2), b, dw, dh)
end

function M.tiles(ctx, box, items, selected, drawIcon)
  local p = ctx.profile
  local C = M.colors()
  local n = #items
  local th = M.textH(p.fonts.label)
  local sh = M.textH(p.fonts.small)
  if n == 0 or box.w < n * 20 then return {} end
  local gap = p.gap
  local tw = math.floor((box.w - gap * (n - 1)) / n)
  -- A text too wide for its tile ("Horizontal u.." on X14) gets a second line in every tile, the icon shrinks
  local titles, subs, tl, sl = {}, {}, 1, 1
  for i, it in ipairs(items) do
    titles[i] = M.twoLines(it.title, tw - 8, p.fonts.label)
    subs[i] = M.twoLines(it.sub, tw - 8, p.fonts.small)
    tl, sl = math.max(tl, #titles[i]), math.max(sl, #subs[i])
  end
  local textH = tl * th + sl * sh + 6
  if box.h < textH + 4 then return {} end
  local rects = {}
  for i = 1, n do
    local x = box.x + (i - 1) * (tw + gap)
    rects[i] = { x = x, y = box.y, w = tw, h = box.h }
    local sel = i == selected
    M.color(sel and C.cardSel or C.card)
    lcd.drawFilledRectangle(x, box.y, tw, box.h)
    M.color(sel and C.accent or C.line)
    lcd.drawRectangle(x, box.y, tw, box.h)
    if sel then lcd.drawRectangle(x + 1, box.y + 1, tw - 2, box.h - 2) end
    local iconH = box.h - textH - 10
    if drawIcon and iconH >= 14 then drawIcon(i, x + 6, box.y + 5, tw - 12, iconH, C, sel) end
    local cx = x + math.floor(tw / 2)
    local ty = box.y + box.h - textH - 2
    lcd.font(p.fonts.label)
    M.color(C.text)
    -- A one-line title sits right above its subtitle, level with the other tiles' last title line
    local y = ty + (tl - #titles[i]) * th
    for _, s in ipairs(titles[i]) do
      if s ~= "" then lcd.drawText(cx, y, s, CENTERED) end
      y = y + th
    end
    lcd.font(p.fonts.small)
    M.color(C.text2)
    y = ty + tl * th + 2
    for _, s in ipairs(subs[i]) do
      if s ~= "" then lcd.drawText(cx, y, s, CENTERED) end
      y = y + sh
    end
  end
  return rects
end

function M.hit(rects, x, y)
  if not (rects and x and y) then return nil end
  for i, r in ipairs(rects) do
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return i end
  end
  return nil
end

function M.isTouch(category, value)
  return EVT_TOUCH ~= nil and category == EVT_TOUCH and value == TOUCH_END
end

return M
