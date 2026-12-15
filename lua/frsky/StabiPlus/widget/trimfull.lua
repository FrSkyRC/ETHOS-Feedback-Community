-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Auto-Level-Trimm widget, full screen (design variant B, Trimm-800/640/480), painting only (layout: trimlay.lua):
-- header with title and chips, two axis cards (value, scale with start mark, status line, touch buttons:
-- left/right for aileron, up/down for elevator), footer with status and the hold button.
local M = {}

---------------------------------------------------------------------------------------------------------------------
-- Painting

local function paintHeader(w, L, v, K)
  local P, col = L.P, K.col
  local headH = L.headH
  if L.show.title then
    K.text(w, "title", v.titleV[L.show.title], P.fTitle, L.titleRoom, L.titleX,
      (headH - K.fontH(P.fTitle)) // 2, "left", col("text"))
  end
  local x = L.W - P.pad
  local cy = (headH - L.chipH) // 2
  if L.show.grp and v.showGroups then
    x = x - K.chip(w, "grp", v.groups, P.fChip, x, cy, L.chipH, L.chipRoom.grp, P.chipPadX, col("greyBg"),
      col("text1")) - 8
  elseif L.show.grp then
    x = x - L.chipRoom.grp - 2 * P.chipPadX - 8
  end
  local lk = v.linkKind
  local lfill = (lk == "ok" and col("accentBg")) or (lk == "warn" and col("warnBg")) or col("greyBg")
  local lfg = (lk == "ok" and col("accentFg")) or (lk == "warn" and col("warn")) or col("text2")
  local lead = (lk == "ok" and "check") or (lk == "warn" and "warn") or "dot"
  x = x - K.chip(w, "link", v.link, P.fChip, x, cy, L.chipH, L.chipRoom.link, P.chipPadX, lfill, lfg, lead,
    lead == "dot" and col("muted") or lfg, lk == "warn" and col("warnLine") or nil) - 8
  local on = v.modeOn
  K.chip(w, "mode", v.mode, P.fChip, x, cy, L.chipH, L.chipRoom.mode, P.chipPadX, col(on and "accentBg" or "greyBg"),
    col(on and "accentFg" or "text2"), "dot", col(on and "accent" or "muted"))
end

-- Constant variant lists (the fit cache compares them by identity).
local SCALE = { { { "-20" } }, { { "0" } }, { { "+20" } } }
local SUB_COLOR = { ok = "accentFg", busy = "warn", warn = "warn", err = "errText" }

local function scalePos(c, value)
  return c.cx + math.floor((value + 20) * (c.cw - 1) / 40 + 0.5)
end

-- Track with the fill from 0 to the value, zero tick below, start mark as a triangle above, value as a round knob.
local function paintScale(w, L, c, cv, a, fillName, i, K)
  local P, col = L.P, K.col
  local ty = c.scaleY + P.tri + 2 + P.knob
  local t = P.track
  K.fillRound(c.cx, ty - t // 2, c.cw, t, t // 2, col("trackHi", a))
  local zero = scalePos(c, 0)
  local mark = col(cv.mark, a)
  if cv.value ~= nil then
    local pos = scalePos(c, cv.value)
    K.fill(math.min(pos, zero), ty - t // 2, math.abs(pos - zero) + 1, t, mark)
  end
  K.fill(zero - 1, ty + t // 2 + 1, 2, P.knob - 1, col("tick", a))
  if cv.start ~= nil then
    local sx = scalePos(c, cv.start)
    K.tri(sx - P.tri, c.scaleY, sx + P.tri, c.scaleY, sx, c.scaleY + P.tri, col("text2", a))
  end
  if cv.value ~= nil then
    local pos = scalePos(c, cv.value)
    K.disc(pos, ty, P.knob + 2, col(fillName, a))
    K.disc(pos, ty, P.knob, mark)
  end
  local ly = ty + P.knob + 2
  local room, c2 = c.cw // 3, col("text2", a)
  K.text(w, "sl" .. i, SCALE[1], P.fSmall, room, c.cx, ly, "left", c2)
  K.text(w, "sz" .. i, SCALE[2], P.fSmall, room, zero, ly, "center", c2)
  K.text(w, "sr" .. i, SCALE[3], P.fSmall, room, c.cxr, ly, "right", c2)
end

-- dir: "up" | "down" | "left" | "right".
local function button(r, dir, on, pressed, fill, K)
  local col = K.col
  if on then
    K.boxRound(r.x, r.y, r.w, r.h, 8, col(pressed and "pressed" or "greyBg"), col("btnLine"), 1)
  else
    -- Locked: outline only, dark arrow; clearly not a button you can use right now.
    K.boxRound(r.x, r.y, r.w, r.h, 8, col(fill), col("btnOff"), 1)
  end
  local s = math.max(10, math.min(r.w, r.h) * 42 // 100)
  local cx, cy, hh = r.x + r.w // 2, r.y + r.h // 2, s * 6 // 10
  local c = col(on and "white" or "btnLine")
  local hw = s // 2 + 2
  if dir == "up" then
    K.tri(cx, cy - hh, cx + hw, cy + hh, cx - hw, cy + hh, c)
  elseif dir == "down" then
    K.tri(cx, cy + hh, cx - hw, cy - hh, cx + hw, cy - hh, c)
  elseif dir == "left" then
    K.tri(cx - hh, cy, cx + hh, cy - hw, cx + hh, cy + hw, c)
  else
    K.tri(cx + hh, cy, cx - hh, cy + hw, cx - hh, cy - hw, c)
  end
end

local function paintCard(w, L, v, key, i, K)
  local P, col = L.P, K.col
  local c, cv = L.cards[key], v.cards[key]
  local a = cv.dim and 0.5 or 1
  local fill, border = "panel", "line"
  if cv.selected then fill, border = cv.err and "errBg" or "selBg", cv.err and "errLine" or "accent" end
  K.boxRound(c.x, c.y, c.w, c.h, P.radius, col(fill, a), col(border, a), 2)
  K.text(w, "lbl" .. i, cv.labelV, P.fLabel, c.labelRoom, c.fx, c.ly + (c.lh - K.fontH(P.fLabel)) // 2, "left",
    col("text", a))
  if c.srcChip and cv.srcV then
    local r = c.srcChip
    K.chip(w, "src" .. i, cv.srcVV[c.srcVar], P.fChip, r.x + r.w, r.y, r.h, r.w - 2 * P.chipPadX, P.chipPadX,
      col("greyBg", a), col("text1", a))
  end
  if c.selChip and cv.selected then
    local r = c.selChip
    K.chip(w, "sel" .. i, v.selText, P.fChip, r.x + r.w, r.y, r.h, r.w - 2 * P.chipPadX, P.chipPadX,
      col(cv.err and "errBg" or "accentBg"), col(cv.err and "errText" or "accentFg"))
  end
  local mid = c.cx + c.cw // 2
  K.drawDigits(w, c.dig, cv.bigText, mid, c.bigY, col(cv.big, a))
  K.text(w, "unit" .. i, cv.unit, P.fSmall, c.cw, mid, c.unitY, "center", col("text2", a))
  paintScale(w, L, c, cv, a, fill, i, K)
  local s = math.min(P.iconS - 4, c.sh)
  K.kindIcon(w, cv.subKind, c.fx, c.sy + (c.sh - s) // 2, s, a)
  local tx = c.fx + s + 6
  K.text(w, "sub" .. i, cv.sub, P.fSub, c.fxr - tx, tx, c.sy + (c.sh - K.fontH(P.fSub)) // 2, "left",
    col(SUB_COLOR[cv.subKind] or "text2", a))
  if c.up then
    button(c.up, c.horiz and "right" or "up", cv.btnOn, w.pressed == "up" .. i, fill, K)
    button(c.dn, c.horiz and "left" or "down", cv.btnOn, w.pressed == "dn" .. i, fill, K)
  end
end

local FOOT_STYLE = {
  ok = { "footBg", "line", "text1" }, busy = { "footBg", "line", "warn" }, warn = { "footWarn", "warnLine", "warn" },
  err = { "errBg", "footErrLine", "errText" }, idle = { "footBg", "line", "text2" },
}

local function paintFooter(w, L, v, K)
  local P, col = L.P, K.col
  local f = v.foot
  local st = FOOT_STYLE[f.kind] or FOOT_STYLE.idle
  K.fill(0, L.footY, L.W, L.footH, col(st[1]))
  K.fill(0, L.footY, L.W, 1, col(st[2]))
  local s = P.iconS
  local cy = L.footY + L.footH // 2
  K.footIcon(w, f.kind, P.pad, cy - s // 2, s)
  K.text(w, "foot", f, P.fFoot, L.footRoom, L.footTextX, cy - K.fontH(P.fFoot) // 2, "left", col(st[3]))
  if L.rev then
    local r = L.rev
    local on = v.revOn
    if on then
      K.boxRound(r.x, r.y, r.w, r.h, 6, col(w.pressed == "rev2" and "pressed" or "greyBg"), col("btnLine"), 1)
    else
      K.boxRound(r.x, r.y, r.w, r.h, 6, col(st[1]), col("btnOff"), 1)
    end
    local c = col(on and "text1" or "muted")
    K.icon(w, "revert", r.x + 14, r.y + (r.h - 16) // 2, 16, c)
    K.text(w, "rev", v.revertV[L.revVar], P.fFoot, L.revRoom, r.x + 14 + 16 + 8,
      r.y + (r.h - K.fontH(P.fFoot)) // 2, "left", c)
  elseif L.hint then
    local c = col(v.revOn and "text2" or "muted")
    local hs = L.hintIcon
    K.icon(w, "revert", L.W - P.pad - L.hintRoom - hs - 6, cy - hs // 2, hs, c)
    K.text(w, "hint", v.revKeyV[L.hint], P.fSmall, L.hintRoom, L.W - P.pad, cy - K.fontH(P.fSmall) // 2, "right", c)
  end
end

function M.paint(w, L, v, K)
  paintHeader(w, L, v, K)
  for i, key in ipairs(K.AXES) do paintCard(w, L, v, key, i, K) end
  paintFooter(w, L, v, K)
end

return M
