-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Auto-Level-Trimm widget layout for one window size (full screen classes L/M/S; a smaller zone only shows a hint).
-- It runs only when the size, the settings or the language change, so widget/trimview.lua compiles it for that call
-- and drops it again:
-- its code never stays on the heap. Returns numbers and rectangles only.
local M = {}

-- Widest text over a list of keys (chips reserve their widest state so a change never pushes into the title).
local function widest(w, font, tr, prefix, keys, suffix, K)
  local m = 0
  for _, k in ipairs(keys) do m = math.max(m, K.widthOf(w, font, K.split(tr(prefix .. k .. (suffix or ""))))) end
  return m
end

-- Largest digit size whose widest value (-20 / +20) fits maxW x maxH, at most cap px font size; nil if none.
local function digitSize(maxW, maxH, cap, K)
  for _, e in ipairs(K.DIGITS) do
    if e.s <= cap and e.h <= maxH and K.digitsW(e, "+20") <= maxW then return e end
  end
  return nil
end

local function rect(x, y, wd, h) return { x = x, y = y, w = wd, h = h } end

-- Per size class from the Trimm-* boards (800 = L, 640 = M, 480 = S); fonts with a bold variant fall back.
local function params(cls, K)
  local F = K.font
  local xsB, sB = F(FONT_XS_BOLD, FONT_XS, FONT_S), F(FONT_S_BOLD, FONT_S, FONT_STD)
  local xs = F(FONT_XS, FONT_S)
  if cls == "L" then
    return { pad = 16, gap = 16, headH = 56, footH = 60, cardBot = 12, padL = 14, padR = 10, padV = 10, btnW = 76,
      btnGap = 8, colGap = 12, chipH = 26, chipPadX = 10, iconS = 20, revH = 44, radius = 10,
      track = 6, knob = 8, tri = 7, cap = 96, fTitle = F(FONT_M_BOLD, FONT_STD), fChip = xsB,
      fLabel = F(FONT_M_BOLD, FONT_STD), fSmall = xs, fSub = sB, fFoot = sB }
  elseif cls == "M" then
    return { pad = 12, gap = 12, headH = 44, footH = 46, cardBot = 10, padL = 12, padR = 8, padV = 8, btnW = 60,
      btnGap = 8, colGap = 10, chipH = 24, chipPadX = 8, iconS = 18, revH = 34, radius = 8,
      track = 5, knob = 7, tri = 6, cap = 80, fTitle = sB, fChip = xsB, fLabel = sB, fSmall = xs,
      fSub = xsB, fFoot = sB }
  end
  return { pad = 8, gap = 8, headH = 36, footH = 36, cardBot = 6, padL = 8, padR = 6, padV = 6, btnW = 48,
    btnGap = 6, colGap = 8, chipH = 22, chipPadX = 7, iconS = 16, revH = 28, radius = 8,
    track = 4, knob = 6, tri = 5, cap = 64, fTitle = sB, fChip = xsB, fLabel = sB, fSmall = xs,
    fSub = xsB, fFoot = xsB }
end

local function header(w, W, v, P, L, K)
  local tr = w.tr
  local fH = K.fontH
  local chipH = math.max(P.chipH, fH(P.fChip) + 6)
  local headH = math.max(P.headH, chipH + 10, fH(P.fTitle) + 10)
  L.headH, L.chipH = headH, chipH
  local cp = P.chipPadX
  local lead = chipH * 55 // 100 + 6
  -- Each chip reserves its widest short text; the long mode text ("Auto-Level | CH14 oben") only where it fits.
  local modeS = widest(w, P.fChip, tr, "trim.mode.", K.MODE_KEYS, nil, K) + 2 * cp + 14
  local modeL = 0
  for k in pairs(K.MODE_LONG) do modeL = math.max(modeL, widest(w, P.fChip, tr, "trim.mode.", { k }, ".l", K)) end
  modeL = modeL + 2 * cp + 14
  local linkW = widest(w, P.fChip, tr, "trim.link.", K.LINK_KEYS, nil, K) + 2 * cp + lead
  local grpW = math.max(K.textW(w, P.fChip, tr("trim.groups.both")), K.textW(w, P.fChip, tr("trim.groups.one")))
    + 2 * cp
  local titleW = { K.widthOf(w, P.fTitle, v.title[1]), K.widthOf(w, P.fTitle, v.title[2]) }
  -- Dropped in this order when the row is too narrow: long mode text, group chip, long title, title.
  local show = { title = 1, grp = true, modeW = modeL }
  local function need()
    local n = show.modeW + 8 + linkW
    if show.grp then n = n + 8 + grpW end
    if show.title then n = n + titleW[show.title] + 16 end
    return n
  end
  local avail = W - 2 * P.pad
  for _, step in ipairs({ "modeW", "grp", "title", "title0" }) do
    if need() <= avail then break end
    if step == "modeW" then show.modeW = modeS
    elseif step == "title" then show.title = 2
    elseif step == "grp" then show.grp = false
    else show.title = nil end
  end
  L.show = show
  L.chipRoom = { mode = show.modeW - 2 * cp - 14, link = linkW - 2 * cp - lead, grp = grpW - 2 * cp }
  if show.title then L.titleX, L.titleRoom = P.pad, titleW[show.title] end
end

local function footer(w, W, H, v, P, L, K)
  local tr = w.tr
  local footH = math.max(P.footH, K.fontH(P.fFoot) + 16)
  L.footY, L.footH = H - footH, footH
  L.footTextX = P.pad + P.iconS + 10
  local rightX = W - 8
  if v.touch then
    local rh = math.min(P.revH, footH - 10)
    local longW = 0
    for _, key in ipairs(K.AXES) do
      longW = math.max(longW, K.textW(w, P.fFoot, tr("trim.revert", { axis = tr("trim.axis." .. key) })))
    end
    local inner = 14 + 16 + 8
    local rw = longW + inner + 14
    L.revVar = 1
    if W - 8 - rw - L.footTextX < W * 0.55 then
      rw = K.textW(w, P.fFoot, tr("trim.revert.s")) + inner + 14
      L.revVar = 2
    end
    L.rev = rect(W - 8 - rw, L.footY + (footH - rh) // 2, rw, rh)
    L.revRoom = rw - inner - 14
    L.hits[#L.hits + 1] = { id = "rev2", r = L.rev }
    rightX = L.rev.x
  else
    local icon = K.fontH(P.fSmall)
    for i = 1, 2 do
      local hw = K.widthOf(w, P.fSmall, v.revKey[i])
      if hw + icon + 6 <= W * 0.32 then
        L.hint, L.hintRoom, L.hintIcon = i, hw, icon
        rightX = W - P.pad - hw - icon - 6
        break
      end
    end
  end
  L.footRoom = rightX - 12 - L.footTextX
end

-- Card: label row, value digits, unit line, scale and status line spread evenly (design: space-between).
local function card(w, i, key, top, ch, cw, v, P, L, K, cap)
  local fH = K.fontH
  local x = P.pad + (i - 1) * (cw + P.gap)
  local c = rect(x, top, cw, ch)
  local cx, cxr = x + P.padL, x + cw - P.padR
  local cv = v.cards[key]
  -- Label row and status line span fx..fxr; value, unit and scale span cx..cxr.
  local fx, fxr = cx, cxr
  local sideW = math.max(36, P.btnW * 4 // 5)
  if v.touch and key == "ail" then
    -- Aileron like the radio's aileron trim: minus on the left, plus on the right, the scale between them.
    c.horiz = true
    cx, cxr = x + P.padR + sideW + P.colGap, x + cw - P.padR - sideW - P.colGap
  elseif v.touch then
    local bx = cxr - P.btnW
    local bh = (ch - 2 * P.padV - P.btnGap) // 2
    c.up = rect(bx, top + P.padV, P.btnW, bh)
    c.dn = rect(bx, top + P.padV + bh + P.btnGap, P.btnW, bh)
    cxr = bx - P.colGap
    fxr = cxr
  end
  c.fx, c.fxr = fx, fxr
  c.cx, c.cxr, c.cw = cx, cxr, cxr - cx
  local pillH = L.chipH - 2
  local lh = math.max(fH(P.fLabel), pillH)
  c.ly, c.lh = top + P.padV, lh
  local labelW = K.textW(w, P.fLabel, cv.label)
  c.labelRoom = math.min(labelW, fxr - fx)
  -- Right of the label: the source pill, then "gewählt" as an accent pill, each only when it fits.
  local room, chipX, cp = fxr - fx - labelW - 8, fxr, P.chipPadX
  local py = c.ly + (lh - pillH) // 2
  if cv.srcV then
    for vi = 1, #cv.srcV do
      local sw = K.widthOf(w, P.fChip, cv.srcV[vi]) + 2 * cp
      if sw <= room then
        c.srcChip, c.srcVar = rect(chipX - sw, py, sw, pillH), vi
        chipX, room = chipX - sw - 6, room - sw - 6
        break
      end
    end
  end
  -- With touch every button trims its own axis; "gewählt" only matters for the keys (wheel picks the axis).
  local selW = K.textW(w, P.fChip, v.selText[1][1]) + 2 * cp
  if not v.touch and selW <= room then c.selChip = rect(chipX - selW, py, selW, pillH) end
  local smallH = fH(P.fSmall)
  local subH = math.max(fH(P.fSub), P.iconS - 2)
  c.sh = subH
  c.sy = top + ch - P.padV - subH
  local scaleH = P.tri + 2 + 2 * P.knob + 2 + smallH
  local unitH = smallH + 2
  local free = c.sy - (c.ly + lh) - scaleH - unitH
  cap = cap or P.cap
  local e = digitSize(c.cw, free - 12, cap, K) or digitSize(c.cw, free, cap, K) or K.DIGITS[#K.DIGITS]
  c.dig = e
  local gap = math.max(2, (free - e.h) // 3)
  c.bigY = c.ly + lh + gap
  local bw = K.digitsW(e, "+20")
  c.bigBox = rect(cx + (c.cw - bw) // 2, c.bigY, bw, e.h)
  c.unitY = c.bigY + e.h + 2
  c.scaleY, c.scaleH = c.sy - gap - scaleH, scaleH
  c.scale, c.unit = true, true
  if c.horiz then
    local by = c.ly + lh + 6
    local bh = c.sy - 6 - by
    c.dn = rect(x + P.padR, by, sideW, bh)
    c.up = rect(x + cw - P.padR - sideW, by, sideW, bh)
  end
  if c.up then
    L.hits[#L.hits + 1] = { id = "up" .. i, r = c.up }
    L.hits[#L.hits + 1] = { id = "dn" .. i, r = c.dn }
  end
  L.smallH = smallH
  L.cards[key] = c
  L.digits[#L.digits + 1] = e
  local hx = c.horiz and (cx - P.colGap // 2) or x
  local hw = (c.horiz and (cxr - cx + P.colGap)) or (v.touch and (cxr - x + P.colGap // 2)) or cw
  L.hits[#L.hits + 1] = { id = "card" .. i, r = rect(hx, top, hw, ch) }
end

function M.full(w, W, H, v, K)
  local cls = (W >= 700 and H >= 400) and "L" or ((W >= 560 and H >= 300) and "M" or "S")
  local P = params(cls, K)
  local L = { compact = false, P = P, cls = cls, hits = {}, cards = {}, digits = {} }
  header(w, W, v, P, L, K)
  footer(w, W, H, v, P, L, K)
  local top = L.headH
  local ch = L.footY - P.cardBot - top
  local cw = (W - 2 * P.pad - P.gap) // 2
  local base = #L.hits
  for i, key in ipairs(K.AXES) do card(w, i, key, top, ch, cw, v, P, L, K) end
  -- The aileron card is narrower with its side buttons; both values use the same digit size.
  local a, b = L.cards.ail.dig, L.cards.ele.dig
  if a.s ~= b.s then
    for n = #L.hits, base + 1, -1 do L.hits[n] = nil end
    L.digits = {}
    local cap = math.min(a.s, b.s)
    for i, key in ipairs(K.AXES) do card(w, i, key, top, ch, cw, v, P, L, K, cap) end
  end
  return L
end

---------------------------------------------------------------------------------------------------------------------
-- Smaller zone: no trimming, only the title and the hint to use a full-screen layout.

function M.small(w, W, H, v, K)
  local F, fH = K.font, K.fontH
  local L = { compact = true, hits = {}, digits = {} }
  L.pad = (W >= 240) and 10 or 6
  L.fT = F(FONT_S_BOLD, FONT_S, FONT_STD)
  L.fHint = F(FONT_XS, FONT_S)
  local th, hh = fH(L.fT), fH(L.fHint)
  L.titleY = (H - th - 6 - hh) // 2
  L.hintY = L.titleY + th + 6
  L.room = W - 2 * L.pad
  return L
end

return M
