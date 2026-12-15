-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Start page: which receiver, then Setup, Expert and Save. Reads no register and loads no plan, store or picture.
local M = {}
-- Reads no register: the app does not build the register description for it (app.lua layoutStep)
M.NO_LAYOUT = true

local textLib = use("ui/text.lua")
local widgets = use("ui/widgets.lua")

-- Setup first and full width; Expert (the tiles of 0.2.3) and Save below. In-flight tuning and the gain plan
-- follow with stage 3.
M.BUTTONS = { "wizard", "expert", "backup" }
-- Einrichten opens the short setup flow (pages/wizard.lua FLOWS); the full wizard stays a tile of Experte.
M.PARAMS = { wizard = { flow = "setup" } }
M.CARD_H = { L = 104, M = 88, S = 76 }

local function color(hex)
  lcd.color(lcd.RGB((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF))
end

local function textW(text)
  local w = lcd.getTextSize(text)
  return w or 0
end

local function fit(text, maxW)
  if maxW <= 0 then return "" end
  return (textLib.fit(text, maxW, textW))
end

function M.title(ctx)
  return ctx.tr("ScriptName")
end

-- Line 1: receiver and firmware; line 2: model and the number of stabilizer groups the receiver has (not which are on).
function M.lines(ctx)
  local caps = ctx.caps or {}
  local dev = ctx.device or {}
  local name = caps.name or "?"
  local first = name
  if dev.fwText then first = ctx.tr("start.device", { name = name, fw = dev.fwText }) end
  local info = ctx.modelInfo and ctx.modelInfo() or { name = "" }
  local parts = {}
  if info.name ~= "" then parts[#parts + 1] = info.name end
  if caps.g2 then parts[#parts + 1] = ctx.tr("start.groups.2") elseif caps.g1 then
    parts[#parts + 1] = ctx.tr("start.groups.1")
  end
  return first, table.concat(parts, " | ")
end

-- Rects of the card and the buttons: Setup over the full width, the others share the row below.
function M.layout(p, top)
  local cardH = M.CARD_H[p.size] or M.CARD_H.S
  local card = { x = p.pad, y = top, w = p.w - 2 * p.pad, h = cardH }
  local y = card.y + card.h + p.gap
  local bh = math.max(p.btnH, math.floor((p.h - y - p.pad - p.gap) / 2))
  local rects = { { x = p.pad, y = y, w = card.w, h = bh } }
  local n = #M.BUTTONS - 1
  local w = math.floor((card.w - (n - 1) * p.gap) / n)
  for i = 1, n do
    rects[#rects + 1] = { x = p.pad + (i - 1) * (w + p.gap), y = y + bh + p.gap, w = w, h = bh }
  end
  return card, rects
end

local function press(h, i)
  if h.st == nil then return end
  h.st.focus = i
  local name = M.BUTTONS[i]
  h.ctx.nav.push(name, M.PARAMS[name])
end

function M.build(ctx, st)
  local p = ctx.profile
  local top = (form.height and form.height() or p.titleH) + p.gap
  local card, rects = M.layout(p, top)
  st.card = card
  st.buttons = {}
  widgets.dropHandles(st)
  -- Ethos keeps every press function for good: one per button for the whole runtime, pointed at this build's handle.
  local h = widgets.handle(st, { st = st, ctx = ctx })
  -- Without an icon Ethos sets the text left (sim 5.12.); TEXT_CENTERED is one of the text flags of addButton.
  local center = TEXT_CENTERED or 0
  for i, name in ipairs(M.BUTTONS) do
    local font = i == 1 and p.fonts.title or p.fonts.label
    st.buttons[i] = form.addButton(nil, rects[i], { text = ctx.tr("page." .. name), options = (font or 0) | center,
      press = widgets.slot("start.btn" .. i, h, press, i) })
  end
  -- Rotary-only radios would start again at the first button after every rebuild.
  local f = st.focus and st.buttons[st.focus]
  if f and f.focus then f:focus() end
end

function M.paint(ctx, st)
  local card = st.card
  if not card then return end
  local p = ctx.profile
  local pal = p.palette
  color(pal.card)
  lcd.drawFilledRectangle(card.x, card.y, card.w, card.h)
  color(pal.line)
  lcd.drawRectangle(card.x, card.y, card.w, card.h)
  local first, second = M.lines(ctx)
  local x, maxW = card.x + p.pad, card.w - 2 * p.pad
  lcd.font(p.fonts.title or FONT_STD)
  local line1 = fit(first, maxW)
  local _, h1 = lcd.getTextSize(line1)
  lcd.font(p.fonts.small or FONT_S)
  local line2 = fit(second, maxW)
  local _, h2 = lcd.getTextSize(line2)
  local gap = 4
  local y = card.y + math.floor((card.h - (h1 or 0) - gap - (h2 or 0)) / 2)
  lcd.font(p.fonts.title or FONT_STD)
  color(pal.text)
  lcd.drawText(x, y, line1)
  lcd.font(p.fonts.small or FONT_S)
  color(pal.text2)
  lcd.drawText(x, y + (h1 or 0) + gap, line2)
end

return M
