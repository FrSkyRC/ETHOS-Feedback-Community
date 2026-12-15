-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Start page for classic devices (RB-30/40, SxR): every setting of the flat register set, grouped in four panels.
local M = {}

local widgets = use("ui/widgets.lua")
local classic = use("core/classic.lua")

M.PANEL_TITLES = { general = "set.panel.general", channels = "cl.panel.channels", gain = "set.panel.gain",
  offset = "set.panel.ofs" }

local function calPress(h)
  if h.ctx then h.ctx.nav.push("classiccal") end
end

function M.title(ctx)
  return ctx.device and ctx.device.product and ctx.device.product.name or ctx.tr("page.classic")
end

function M.addrs(ctx)
  local L = ctx.layout
  return L and L.addrs and L.addrs() or {}
end

function M.build(ctx, st)
  local tr, W, L = ctx.tr, ctx.W, ctx.layout
  widgets.dropHandles(st)
  local h = widgets.handle(st, { ctx = ctx })
  W:para(tr("cl.channels", { gain = classic.CH.gain, m1 = classic.CH.mode1, m2 = classic.CH.mode2,
    check = classic.CH.selfCheck }))
  local line, slots = W:row("", W:spread(1))
  st.calButton = form.addButton(line, slots[1], { text = tr("cl.cali"), press = widgets.slot("cl.cal", h, calPress) })
  st.panels = {}
  st.open = st.open or { general = true }
  for _, key in ipairs(classic.PANELS) do
    local panel = form.addExpansionPanel(tr(M.PANEL_TITLES[key]))
    st.panels[key] = panel
    if panel and panel.open then panel:open(st.open[key] == true) end
    for _, def in ipairs(L.list or {}) do
      if def.panel == key then
        W:field(form.addLine(tr(def.labelKey, def.labelParams), panel), nil, def)
      end
    end
  end
end

function M.leave(ctx, st)
  st.panels, st.calButton = nil, nil
  widgets.dropHandles(st)
end

return M
