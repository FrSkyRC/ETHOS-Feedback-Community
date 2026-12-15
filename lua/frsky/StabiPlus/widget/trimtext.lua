-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Auto-Level-Trimm widget view model: every text the paint draws, already split into parts (wakeup only). Runs only
-- when the state changes, so widget/trimview.lua compiles it for that call and drops it again.
local M = {}

local split

local function fmt(v)
  if v == nil then return "--" end
  if v > 0 then return "+" .. tostring(v) end
  return tostring(v)
end

-- Long and short text; a key without its own short text uses SHORT_OF or the long one (fewer keys in the tables
-- the tool loads in its create, which runs close to the radio's instruction limit).
local SHORT_OF = { ["trim.sub.lostR"] = "trim.sub.lost.s" }
local function variants(tr, key, params)
  local sk = SHORT_OF[key] or key .. ".s"
  local short = tr(sk, params)
  if short == sk then short = tr(key, params) end
  return { split(tr(key, params)), split(short) }
end

local FOOT_KIND = {
  written = "ok", read = "ok", busy = "busy", limit = "warn", err = "err", idle = "idle", idleN = "idle",
  lost = "warn", tool = "idle", other = "idle", search = "idle", none = "warn", unsupported = "warn", hold = "idle",
  noMode = "warn", atStart = "idle",
}

-- Ethos source names shortened for the cards ("Trimmung Querruder" -> "Trim Quer"); text replacements only.
local SHORT = {
  { "Trimmung ", "Trim " }, { "Querruder", "Quer" }, { "Höhenruder", "Höhe" }, { "Seitenruder", "Seite" },
  { "Aileron", "Ail" }, { "Elevator", "Ele" }, { "Rudder", "Rud" }, { "Throttle", "Thr" },
}
local function shortName(n)
  for _, r in ipairs(SHORT) do
    local a, b = n:find(r[1], 1, true)
    if a then n = n:sub(1, a - 1) .. r[2] .. n:sub(b + 1) end
  end
  return n
end
M.shortName = shortName

local function sourceName(src)
  if not src then return nil end
  local ok, n = pcall(src.name, src)
  if ok and type(n) == "string" and n ~= "" and n ~= "---" then return n end
  return nil
end

-- Trims also as "T<member + 1>" for the narrowest cards (the numbering of Ethos' trim members is unverified).
local function trimTag(src)
  if CATEGORY_TRIM == nil or type(src.category) ~= "function" or type(src.member) ~= "function" then return nil end
  local ok, c = pcall(src.category, src)
  local ok2, m = pcall(src.member, src)
  if ok and ok2 and c == CATEGORY_TRIM and type(m) == "number" then return "T" .. math.floor(m + 1) end
  return nil
end

local function cardOf(w, key, tr)
  local ax = w.ax[key]
  local active = w.mode == "level"
  local usable = active and w.conn == "ok"
  local c = { label = tr("trim.axis." .. key), selected = usable and w.sel == key }
  c.labelV = { { c.label } }
  local shown, kind, sub = ax.value, "ok", "ok"
  local p = { v = fmt(ax.value), t = fmt(ax.pend) }
  c.big = "white"
  local waiting = w.conn == "search" or w.conn == "init" or w.conn == "paused"
  if ax.value == nil then
    kind, sub, c.big = "idle", "unread", "text2"
  elseif not active then
    kind, sub, c.big = "idle", "idle", "text2"
  elseif waiting then
    kind, sub, c.big = "idle", "wait", "text2"
  elseif w.conn ~= "ok" then
    kind, sub, c.big = "warn", ax.wrote and "lost" or "lostR", "text2"
  elseif ax.phase == "busy" then
    kind, sub, shown, c.big = "busy", "busy", ax.pend, "warn"
  elseif ax.phase == "limit" then
    kind, sub = "warn", "limit"
  elseif ax.phase == "err" then
    kind, sub, c.big = "err", "err", "errText"
    p.v, p.t = fmt(ax.readBack), fmt(ax.failTarget)
  elseif not ax.wrote then
    sub = "read"
  end
  c.err = c.selected and kind == "err"
  c.dim = not active
  c.mark = (kind == "busy" and "warn") or ((c.big == "text2") and "muted") or "accent"
  c.value, c.start = shown, ax.start
  c.bigText = fmt(shown)
  c.unit = variants(tr, "trim.unit", { start = fmt(ax.start) })
  c.sub = variants(tr, "trim.sub." .. sub, p)
  c.subKind = kind
  c.btnOn = usable and not w.busy
  local src = w.cfg[key == "ail" and "srcAil" or "srcEle"]
  local name = sourceName(src)
  if name then
    local s = shortName(name)
    c.src = s
    c.srcV = { { s }, { (s:gsub(" ", "")) } }
    local tag = trimTag(src)
    if tag and tag ~= c.srcV[2][1] then c.srcV[3] = { tag } end
    c.srcVV = {}
    for i, vv in ipairs(c.srcV) do c.srcVV[i] = { vv } end
  end
  return c
end

local function footOf(w, tr)
  local f = w.foot
  local key = f and f.key or "read"
  if w.conn == "paused" then
    key = w.pauseWhy == "other" and "other" or "tool"
  elseif w.conn == "init" or w.conn == "search" then
    key = "search"
  elseif w.conn == "none" or w.conn == "unsupported" or w.conn == "lost" then
    key = w.conn
  elseif w.mode == nil then
    key = "noMode"
  elseif w.mode ~= "level" then
    key = (w.quickRaw == nil or w.quickRaw == 1) and "idle" or "idleN"
  elseif key == "idle" or key == "idleN" then
    key = "read"
  end
  local axisKey = f and f.axis or w.sel
  local linked = f and f.linked
  if linked == nil then linked = w.g2On and w.ax[axisKey].g2 == w.ax[axisKey].value end
  local params = { axis = tr("trim.axis." .. axisKey), value = fmt(f and f.value), target = fmt(f and f.target),
    groups = tr(linked and "trim.groups.both" or "trim.groups.one"), group = "G" .. tostring(f and f.group or 1),
    ail = fmt(w.ax.ail.value), ele = fmt(w.ax.ele.value) }
  local out = variants(tr, "trim.foot." .. key, params)
  out[3] = { out[2][1] }
  out.kind = FOOT_KIND[key] or "idle"
  out.key = key
  return out
end

function M.build(w, K)
  split = K.split
  local tr = w.tr
  local v = {}
  local active = w.mode == "level"
  v.touch = w.cfg.touch and w.hasTouch
  v.title = { { tr("trim.name") }, { tr("trim.title.short") } }
  v.titleV = { { v.title[1] }, { v.title[2] } }
  v.titleV2 = { v.title[1], v.title[2] }
  v.needFull = { split(tr("trim.needFull")), split(tr("trim.needFull.s")) }
  v.selText = { { tr("trim.selected") } }
  local mk = w.mode or "unknown"
  local quick = w.quickRaw == nil or w.quickRaw == 1
  local short = split(tr("trim.mode." .. mk))
  v.mode = (quick and K.MODE_LONG[mk]) and { split(tr("trim.mode." .. mk .. ".l")), short } or { short }
  v.modeOn = active
  local lk = w.conn
  if lk == "init" then lk = "search" end
  v.link = { { tr("trim.link." .. lk) } }
  v.linkKind = (lk == "ok" and "ok") or ((lk == "search" or lk == "paused") and "idle") or "warn"
  local sax = w.ax[w.sel]
  local both = w.g2On and sax.g2 ~= nil and sax.g2 == sax.value
  v.groups = { { tr(both and "trim.groups.both" or "trim.groups.one") } }
  v.showGroups = w.conn == "ok"
  v.cards = { ail = cardOf(w, "ail", tr), ele = cardOf(w, "ele", tr) }
  v.foot = footOf(w, tr)
  v.revert = { { tr("trim.revert", { axis = tr("trim.axis." .. w.sel) }) }, { tr("trim.revert.s") } }
  v.revOn = active and w.conn == "ok" and not w.busy and sax.value ~= nil and sax.start ~= nil
    and sax.value ~= sax.start
  v.revertV = { { v.revert[1] }, { v.revert[2] } }
  v.revKey = { split(tr("trim.revertKey")), split(tr("trim.revertKey.s")) }
  v.revKeyV = { { v.revKey[1] }, { v.revKey[2] } }
  return v
end

return M
