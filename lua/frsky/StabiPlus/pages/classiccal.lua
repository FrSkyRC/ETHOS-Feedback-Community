-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- 6-axis calibration of classic devices: six positions from the RB-30/40 manual, one jobs.cali6 step each on 0x9D.
local M = {}

local widgets = use("ui/widgets.lua")
local classic = use("core/classic.lua")

local function goPress(h)
  local st, ctx = h.st, h.ctx
  if not (st and ctx) or st.run then return end
  if st.step >= classic.CALI_STEPS then
    st.step, st.state = 0, "ready"
    ctx.rebuild()
    return
  end
  st.state = "busy"
  local step = st.step
  st.run = ctx.jobs.cali6(ctx.engine, step, function(res)
    st.run = nil
    if res.ok then
      st.step, st.state = step + 1, "ready"
    else
      st.state = "fail"
    end
    st.rebuildReq = true
  end, classic.CALI)
  st.rebuildReq = true
end

function M.title(ctx) return ctx.tr("cl.cali") end

function M.build(ctx, st)
  local tr, W = ctx.tr, ctx.W
  st.step = st.step or 0
  st.state = st.state or "ready"
  widgets.dropHandles(st)
  local h = widgets.handle(st, { ctx = ctx, st = st })
  local done = st.step >= classic.CALI_STEPS
  if done then
    W:para(tr("cl.cal.done"))
  else
    local n = st.step + 1
    W:para(tr("cl.cal.step", { n = n, total = classic.CALI_STEPS, pos = tr("cl.cal.pos" .. n) }))
    local key = st.state == "busy" and "cl.cal.busy" or st.state == "fail" and "cl.cal.fail"
    if key then W:para(tr(key)) end
  end
  local line, slots = W:row("", W:spread(1))
  st.go = form.addButton(line, slots[1], { text = tr(done and "cl.cal.again" or "cl.cal.go"),
    press = widgets.slot("cl.cal.go", h, goPress) })
  if st.go and st.go.enable then st.go:enable(st.state ~= "busy") end
end

function M.wakeup(ctx, st)
  if st.rebuildReq then
    st.rebuildReq = nil
    ctx.rebuild()
  end
end

function M.leave(ctx, st)
  if st.run then st.run.cancel() end
  st.run, st.go = nil, nil
  widgets.dropHandles(st)
end

return M
