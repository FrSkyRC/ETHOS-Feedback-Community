-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Channel probe: live bars of CH1..CH16 while the pilot moves one stick or switch per step; results feed the model check.
local M = {}

local radioLib = use("core/radio.lua")
local check = use("pages/modelcheck.lua")
local textLib = use("ui/text.lua")

M.STEPS = radioLib.STEPS
M.CHANNELS = 16
M.PER_COLUMN = 8
M.NAME_TICKS = 20

local function stepIndex(name)
  for i, s in ipairs(M.STEPS) do
    if s == name then return i end
  end
  return nil
end

local function chList(list, sep)
  local parts = {}
  for _, ch in ipairs(list) do parts[#parts + 1] = "CH" .. ch end
  return table.concat(parts, sep or ", ")
end

local function toSet(list)
  local s = {}
  for _, v in ipairs(list or {}) do s[v] = true end
  return s
end

local function stepName(st)
  return M.STEPS[st.step]
end

local function start(ctx, st)
  local step = stepName(st)
  ctx.radio:probeStart(step, st.planResult)
  st.active, st.res = step, nil
  st.expected, st.tolerated = radioLib.expected(step, st.planResult)
end

local function saveResult(ctx, res)
  local pr = ctx.probeResults or {}
  ctx.probeResults = pr
  pr[res.step] = res
  pr.rev = (pr.rev or 0) + 1
end

-- Verdict of the running step: kind ok|warn|wait|info and the text shown in the result line.
function M.verdict(ctx, st, res)
  local tr = ctx.tr
  if not res or #res.moved == 0 then return "wait", tr("probe.result.noSamples") end
  if res.step == "ele" and st.planResult then
    local dm = radioLib.doubleMixing(res, st.planResult)
    if dm.detected then return "warn", tr("check.doubleMixing", { channels = chList(dm.channels) }) end
  end
  -- Only other channels moved: most likely the wrong stick, so say which one to move instead of blaming a mix.
  if res.wrongStick then
    return "warn", tr("probe.result.wrongStick", { channels = chList(res.unexpected), expected = chList(res.expected) })
      .. " " .. tr("probe.do." .. res.step)
  end
  if #res.unexpected > 0 then return "warn", tr("probe.result.unexpected", { channels = chList(res.unexpected) }) end
  if #res.expected == 0 then return "info", tr("pr.noPlan") end
  if #res.missing > 0 then return "wait", tr("probe.result.missing", { channels = chList(res.missing) }) end
  if res.step == "switch" and res.switch and not res.switch[14].stable then
    if res.switch[14].positions < 2 then return "wait", tr("probe.do.switch") end
    return "warn", tr("check.switchUnstable", { ch = "CH14" })
  end
  if res.ok then return "ok", tr("probe.result.ok") end
  return "wait", tr("probe.result.noSamples")
end

-- Only the shown channels (M.CHANNELS): all 64 cost over 10000 instructions in one wakeup (review F)
local function refreshNames(ctx, st)
  st.names = ctx.radio:names(M.CHANNELS)
  st.namesKey = table.concat(st.names, "|")
end

local function finish(ctx, st)
  if st.res and #st.res.moved > 0 then saveResult(ctx, st.res) end
  if st.from == "modelcheck" then ctx.nav.back() else ctx.nav.replace("modelcheck") end
end

function M.title(ctx)
  return ctx.tr("pr.title")
end

-- Buttons over the whole line (not the {0} value half, where German labels overlapped on X14); long labels while they fit.
-- labels: back, again = {long, short}, page (optional), next = {long, short}; returns rects and the texts used.
function M.buttonRow(ctx, line, labels)
  local p = ctx.profile
  local pad, gap = p.pad, p.gap
  local ref = ctx.W:slot(line)
  local y, h = ref.y, ref.h
  local function width(text) return ctx.W:buttonW(text, p.touch) end
  local order = { "back", "again" }
  if labels.page then order[#order + 1] = "page" end
  order[#order + 1] = "next"
  local avail = p.w - 2 * pad - gap * (#order - 1)
  local tries = { { again = 1, next = 1 }, { again = 1, next = 2 }, { again = 2, next = 2 } }
  for _, pickIdx in ipairs(tries) do
    local text, widths, total = {}, {}, 0
    for _, k in ipairs(order) do
      local l = labels[k]
      text[k] = type(l) == "table" and l[pickIdx[k]] or l
      widths[k] = width(text[k])
      total = total + widths[k]
    end
    if total <= avail then
      local rects, x = {}, pad
      for i, k in ipairs(order) do
        if i == #order then x = p.w - pad - widths[k] end
        rects[k] = { x = x, y = y, w = widths[k], h = h }
        x = x + widths[k] + gap
      end
      return rects, text
    end
  end
  local text, rects = {}, {}
  local w = math.floor(avail / #order)
  for i, k in ipairs(order) do
    local l = labels[k]
    text[k] = type(l) == "table" and l[2] or l
    rects[k] = { x = pad + (i - 1) * (w + gap), y = y, w = w, h = h }
  end
  return rects, text
end

-- Ethos keeps every callback for good, so these exist once and reach the page only via CUR.h (emptied on leave).
local CUR = {}
local NONE = {}
local PRESS = {}

function PRESS.back()
  local h = CUR.h or NONE
  local c, s = h.ctx, h.st
  if s and s.step > 1 then
    s.step = s.step - 1
    s.focusKey = s.step > 1 and "back" or "next"
    c.rebuild()
  end
end

function PRESS.again()
  local s = (CUR.h or NONE).st
  if s then s.restart = true end
end

function PRESS.page()
  local h = CUR.h or NONE
  local c, s = h.ctx, h.st
  if s == nil then return end
  s.page = 3 - s.page
  s.focusKey = "page"
  c.rebuild()
end

function PRESS.next()
  local h = CUR.h or NONE
  local c, s = h.ctx, h.st
  if s == nil then return end
  if h.last then
    finish(c, s)
  else
    if s.res and #s.res.moved > 0 then saveResult(c, s.res) end
    s.step = s.step + 1
    s.focusKey = "next"
    c.rebuild()
  end
end

function M.build(ctx, st)
  local tr, p = ctx.tr, ctx.profile
  if st.step == nil then
    local params = st.params or {}
    st.step = stepIndex(params.step) or 1
    st.from = params.from
    st.page = 1
  end
  if st.record == nil then st.record = check.loadRecord(ctx) or false end
  st.planResult = check.resolvePlan(ctx, st.record or nil).result
  -- The probe itself starts in the next wakeup (a snapshot of every channel); paint needs only the expected list
  if st.active ~= stepName(st) then
    st.expected, st.tolerated = radioLib.expected(stepName(st), st.planResult)
  end
  if not st.names then refreshNames(ctx, st) end
  local small = p.size == "S"
  local last = st.step == #M.STEPS
  if ctx.status then ctx.status(tr("pr.stepOf", { n = st.step, total = #M.STEPS })) end

  local nextLong, nextShort
  if last then
    nextLong, nextShort = tr("pr.btn.done"), tr("pr.btn.doneS")
  else
    nextLong, nextShort = tr("pr.btn.next", { step = tr("probe.step." .. M.STEPS[st.step + 1]) }), tr("pr.btn.nextS")
  end
  local labels = { back = tr("pr.btn.back"), again = { tr("pr.btn.again"), tr("pr.btn.againS") },
    next = { nextLong, nextShort } }
  if small then
    local other = 3 - st.page
    labels.page = tr("pr.page", { a = (other - 1) * M.PER_COLUMN + 1, b = other * M.PER_COLUMN })
  end
  local line = form.addLine("")
  local rects, text = M.buttonRow(ctx, line, labels)
  local fields = {}
  local W = use("ui/widgets.lua")
  W.dropHandles(st)
  CUR.h = W.handle(st, { ctx = ctx, st = st, last = last })
  fields.back = form.addButton(line, rects.back, { text = text.back, press = PRESS.back })
  if fields.back and fields.back.enable then fields.back:enable(st.step > 1) end
  fields.again = form.addButton(line, rects.again, { text = text.again, press = PRESS.again })
  if rects.page then
    fields.page = form.addButton(line, rects.page, { text = text.page, press = PRESS.page })
  end
  fields.next = form.addButton(line, rects.next, { text = text.next, press = PRESS.next })
  -- Rotary-only radios would otherwise start at the first button after every step.
  local f = fields[st.focusKey or "next"]
  if f and f.focus then f:focus() end
  st.painted = nil
end

function M.wakeup(ctx, st)
  if not st.step then return end
  -- Start, names and a probe tick each take their own wakeup: together over 10000 with 64 channels (review F)
  if st.restart or ctx.radio.probe == nil or st.active ~= stepName(st) then
    st.restart = false
    start(ctx, st)
    return
  end
  st.ticks = (st.ticks or 0) + 1
  if st.ticks % M.NAME_TICKS == 0 then
    refreshNames(ctx, st)
    return
  end
  local res = ctx.radio:probeTick()
  st.res = res
  if res and #res.moved > 0 then saveResult(ctx, res) end
  local count = ctx.radio:count()
  local vals, key = {}, {}
  for i = 1, M.CHANNELS do
    if i <= count then vals[i] = ctx.radio:value(i) end
    key[#key + 1] = tostring(vals[i])
  end
  st.vals = vals
  local kind, text = M.verdict(ctx, st, res)
  st.kind, st.text = kind, text
  local stamp = table.concat(key, ",") .. kind .. text
  if stamp ~= st.painted then
    st.painted = stamp
    lcd.invalidate()
  end
end

function M.leave(ctx, st)
  if ctx.radio.probe then
    local res = ctx.radio:probeStop()
    if res and #res.moved > 0 then saveResult(ctx, res) end
  end
  st.active = nil
  use("ui/widgets.lua").dropHandles(st)
end

---------------------------------------------------------------------------------------------------------------------
-- Painting

-- Review F: paint took 13160 instructions; colors and the line height are worked out once, not per bar.
-- The current color is not set again (paint draws most rows in the same few colors); M.paint clears it first.
local COLORS = {}
local curColor
local function setColor(hex)
  if hex == curColor then return end
  curColor = hex
  local c = COLORS[hex]
  if c == nil then
    c = lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF)
    COLORS[hex] = c
  end
  lcd.color(c)
end

-- Height of the current font, measured once after each font change (setFont)
local fontH
local function setFont(f)
  lcd.font(f)
  fontH = nil
end

local function textW(text)
  local w = lcd.getTextSize(text)
  return w or 0
end

local function textH(text)
  local _, h = lcd.getTextSize(text)
  return h or 0
end

-- font must be the current lcd font; text.fit caches per font because paint cuts the same 16 names every refresh.
local function fit(text, w, font)
  if w <= 0 then return "" end
  return (textLib.fit(text, w, textW, nil, font))
end

local function drawText(x, y, h, text, color, flags)
  setColor(color)
  local th = fontH
  if th == nil then
    th = textH("Ag")
    fontH = th
  end
  local ty = y + math.floor((h - th) / 2)
  if flags then lcd.drawText(x, ty, text, flags) else lcd.drawText(x, ty, text) end
end

local function pctText(v, fullScale)
  local pct = math.floor(math.abs(v) * 100 / fullScale + 0.5)
  if v < 0 then pct = -pct end
  if pct > 0 then return "+" .. pct .. " %" end
  if pct < 0 then return "-" .. (-pct) .. " %" end
  return "0 %"
end

local function drawChips(ctx, st, x, y, h, pal)
  local tr = ctx.tr
  local r = math.floor(h / 2) - 4
  for i, s in ipairs(M.STEPS) do
    local label = tr("probe.step." .. s)
    local w = textW(label) + 2 * r + 20
    local cur, done = i == st.step, i < st.step
    setColor(cur and pal.accent or pal.line)
    lcd.drawRectangle(x, y, w, h)
    local cx, cy = x + 6 + r, y + math.floor(h / 2)
    setColor(cur and pal.accent or (done and pal.accent or pal.muted))
    if cur or done then lcd.drawFilledCircle(cx, cy, r) else lcd.drawCircle(cx, cy, r) end
    drawText(cx + r + 6, y, h, label, cur and pal.text or (done and pal.text2 or pal.muted))
    x = x + w + 8
  end
end

local CH_LABEL = {}
for i = 1, 32 do CH_LABEL[i] = "CH" .. i end

-- Names as drawn (unnamed channels empty, cut to the name column); st keeps them until names, width or font change.
local function fittedNames(st, nameW, font)
  local key = (st.namesKey or "") .. "|" .. nameW .. "|" .. tostring(font)
  local F = st.fitted
  if F and F.key == key then return F.names end
  local names = {}
  for ch, name in pairs(st.names or {}) do
    names[ch] = check.named(name) and fit(name, nameW, font) or ""
  end
  st.fitted = { key = key, names = names }
  return names
end

local function drawBar(ctx, st, x, y, w, h, ch, sets, geo, pal)
  local v = st.vals and st.vals[ch]
  local exp = sets.expected[ch]
  local moved = sets.moved[ch]
  local unexpected = moved and not exp and not sets.tolerated[ch]
  local chColor = exp and pal.text or pal.text2
  drawText(x, y, h, CH_LABEL[ch] or ("CH" .. ch), chColor)
  local nx = x + geo.chW
  local bx = nx + geo.nameW + geo.gap
  drawText(nx, y, h, v == nil and "-" or geo.fitted[ch] or "", exp and pal.text2 or pal.muted)
  local th = geo.trackH
  local ty = y + math.floor((h - th) / 2)
  setColor(pal.line)
  lcd.drawFilledRectangle(bx, ty, geo.barW, th)
  local mid = bx + math.floor(geo.barW / 2)
  if v ~= nil then
    local fs = ctx.radio.fullScale or radioLib.FULL_SCALE
    local frac = math.max(-1, math.min(1, v / fs))
    local len = math.floor(math.abs(frac) * geo.barW / 2 + 0.5)
    local fill = pal.muted
    if moved then fill = unexpected and pal.warn or pal.accent end
    setColor(fill)
    if len > 0 then
      if frac < 0 then lcd.drawFilledRectangle(mid - len, ty, len, th) else lcd.drawFilledRectangle(mid, ty, len, th) end
    end
  end
  setColor(pal.muted)
  lcd.drawFilledRectangle(mid - 1, ty - 2, 2, th + 4)
  if exp then
    setColor(moved and pal.accent or pal.warn)
    lcd.drawRectangle(bx - 1, ty - 1, geo.barW + 2, th + 2)
  end
  local valText = "-"
  if v ~= nil then
    -- The same value gives the same text: most bars stand still between two paints
    local pv, ps = st.pctV, st.pctS
    if not pv then
      pv, ps = {}, {}
      st.pctV, st.pctS = pv, ps
    end
    if pv[ch] == v then
      valText = ps[ch]
    else
      valText = pctText(v, ctx.radio.fullScale or radioLib.FULL_SCALE)
      pv[ch], ps[ch] = v, valText
    end
  end
  local valColor = pal.text2
  if moved then valColor = unexpected and pal.warn or pal.text end
  drawText(x + w, y, h, valText, valColor, RIGHT)
end

-- Widest sender name in the current font; st keeps it until the names or the font change.
local function namesWidth(st, font)
  local key = (st.namesKey or "") .. "|" .. tostring(font)
  local N = st.nameWidth
  if N and N.key == key then return N.w end
  local w = 0
  for _, name in pairs(st.names or {}) do
    if check.named(name) then w = math.max(w, textW(name)) end
  end
  st.nameWidth = { key = key, w = w }
  return w
end

-- Bar and name share a column: a long name takes room from the bar ("Aileron le.." on X14) down to minBar.
function M.barGeometry(colW, fixedW, nameNeed, small)
  local room = colW - fixedW
  local barW = math.floor(colW * (small and 0.40 or 0.36))
  local minBar = math.floor(colW * 0.15)
  if room - barW < nameNeed then barW = math.max(minBar, room - nameNeed) end
  return barW, room - barW
end

local LEGEND = { "pr.leg.exp", "pr.leg.miss", "pr.leg.unexp", "pr.leg.rest" }

-- Width drawLegend uses left of x1 (current font), so the result text can be wrapped before anything is drawn.
local function legendW(ctx)
  local w = 0
  for _, key in ipairs(LEGEND) do w = w + textW(ctx.tr(key)) + 34 end
  return w
end

-- The result wraps in the current font ("Remo.." cut on X20S, sim pass 7); st keeps the lines for the next paints.
local function resultLayout(st, text, width, font)
  local key = text .. "|" .. width .. "|" .. tostring(font)
  local R = st.result
  if R and R.key == key then return R end
  R = { key = key, lines = textLib.wrap(text, width, textW), lh = textH("Ag") }
  st.result = R
  return R
end

local function drawLegend(ctx, x1, y, h, pal)
  local tr = ctx.tr
  local items = { { LEGEND[1], pal.accent, true }, { LEGEND[2], pal.warn, false },
    { LEGEND[3], pal.warn, true }, { LEGEND[4], pal.muted, true } }
  local x = x1
  for i = #items, 1, -1 do
    local it = items[i]
    local label = tr(it[1])
    x = x - textW(label)
    drawText(x, y, h, label, pal.text2)
    x = x - 22
    local sy = y + math.floor(h / 2) - 3
    setColor(it[2])
    if it[3] then lcd.drawFilledRectangle(x, sy, 16, 6) else lcd.drawRectangle(x, sy, 16, 6) end
    x = x - 12
  end
  return x
end

-- Instruction wrapped ("bis zu beiden Ans.." cut on X14), channels after its last line or below; st keeps it for paint.
local function bannerLayout(st, instr, expText, width, font, expFont)
  local key = table.concat({ instr, expText, width, tostring(font), tostring(expFont) }, "|")
  local B = st.banner
  if B and B.key == key then return B end
  setFont(expFont)
  local expW = expText ~= "" and textW(expText) + 16 or 0
  setFont(font)
  local lh = textH("Ag")
  local lines = { instr }
  if textW(instr) + expW > width then lines = textLib.wrap(instr, width, textW) end
  local n = #lines
  local expY = (n - 1) * lh
  if expW > 0 and n > 1 and textW(lines[n]) + expW > width then expY = n * lh end
  B = { key = key, lines = lines, lh = lh, expY = expY, h = math.max(n * lh, expY + lh) }
  st.banner = B
  return B
end

function M.paint(ctx, st)
  if not st.step then return end
  curColor = nil
  local p = ctx.profile
  local pal = p.palette
  local tr = ctx.tr
  local W, H = lcd.getWindowSize()
  local size = p.size
  local small, large = size == "S", size == "L"
  local pad, gap = p.pad, math.floor(p.gap / 2)
  local top = form.height() + gap
  local bottom = H - gap
  local x0, x1 = pad, W - pad
  local fontSmall, fontLabel = p.fonts.small, p.fonts.label
  local y = top

  setFont(fontSmall)
  if large then
    drawChips(ctx, st, x0, y, 24, pal)
    y = y + 24 + gap
  end

  local step = stepName(st)
  local expected = st.expected or {}
  local expText = ""
  if #expected > 0 then
    local list = chList(expected, ", ")
    expText = small and list or tr("pr.expect", { channels = list })
  end
  local instr = small and tr("probe.step." .. step) or tr("probe.do." .. step)
  local B = bannerLayout(st, instr, expText, x1 - x0 - 18, small and fontSmall or fontLabel, fontSmall)
  local bannerH = math.max(small and 24 or (large and 40 or 30), B.h + 6)
  setColor(pal.card)
  lcd.drawFilledRectangle(x0, y, x1 - x0, bannerH)
  setColor(pal.accent)
  lcd.drawFilledRectangle(x0, y, 3, bannerH)
  local by = y + math.floor((bannerH - B.h) / 2)
  setFont(small and fontSmall or fontLabel)
  for i, s in ipairs(B.lines) do
    drawText(x0 + 10, by + (i - 1) * B.lh, B.lh, s, pal.text)
  end
  setFont(fontSmall)
  drawText(x1 - 8, by + B.expY, B.lh, expText, pal.accent, RIGHT)
  y = y + bannerH + gap

  setFont(fontSmall)
  local baseH = small and 22 or (large and 30 or 26)
  local cr = math.floor(baseH / 2) - 5
  local textX = x0 + 16 + 2 * cr
  local textEnd = (large and x1 - 8 - legendW(ctx) or x1) - 8
  local R = resultLayout(st, st.text or tr("probe.result.noSamples"), textEnd - textX, fontSmall)
  local resultH = math.max(baseH, #R.lines * R.lh + 6)
  local resultY = bottom - resultH
  st.resultBox = { x = textX, y = resultY, w = textEnd - textX, h = resultH }
  local rowH = math.floor((resultY - gap - y) / M.PER_COLUMN)
  if rowH >= 8 then
    local res = st.res
    local sets = { expected = toSet(expected), tolerated = toSet(st.tolerated), moved = toSet(res and res.moved) }
    local cols = small and 1 or 2
    local colGap = 16
    local colW = math.floor((x1 - x0 - (cols - 1) * colGap) / cols)
    local geo = { gap = 6, chW = textW("CH16") + 6, trackH = small and 6 or 8, font = fontSmall }
    local valW = textW("-100 %") + 4
    geo.barW, geo.nameW = M.barGeometry(colW, geo.chW + valW + 2 * geo.gap, namesWidth(st, fontSmall), small)
    geo.fitted = fittedNames(st, geo.nameW, fontSmall)
    local first = small and (st.page - 1) * M.PER_COLUMN or 0
    for c = 1, cols do
      local cx = x0 + (c - 1) * (colW + colGap)
      for r = 1, M.PER_COLUMN do
        local ch = first + (c - 1) * M.PER_COLUMN + r
        drawBar(ctx, st, cx, y + (r - 1) * rowH, colW, rowH, ch, sets, geo, pal)
      end
    end
  end

  setColor(pal.card)
  lcd.drawFilledRectangle(x0, resultY, x1 - x0, resultH)
  local kind = st.kind or "wait"
  local ty = resultY + math.floor((resultH - #R.lines * R.lh) / 2)
  local cx, cy = x0 + 8 + cr, ty + math.floor(R.lh / 2)
  if kind == "ok" then
    setColor(pal.accent)
    lcd.drawFilledCircle(cx, cy, cr)
  elseif kind == "warn" then
    setColor(pal.warn)
    lcd.drawFilledCircle(cx, cy, cr)
  else
    setColor(pal.muted)
    lcd.drawCircle(cx, cy, cr)
  end
  if large then drawLegend(ctx, x1 - 8, resultY, resultH, pal) end
  local color = pal.text2
  if kind == "ok" then color = pal.text elseif kind == "warn" then color = pal.warn end
  for i, s in ipairs(R.lines) do drawText(textX, ty + (i - 1) * R.lh, R.lh, s, color) end
end

return M
