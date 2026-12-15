-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- Writes the plan (incl. mount) through jobs.applyPlan, then stores and reloads it; shared by the servo plan step and
-- the setup flow (pages/wizard.lua FLOWS). State in st.apply: applying while the job runs, post for the stages after.
local common = use("pages/wiz/common.lua")

local M = {}

function M.busy(st)
  local a = st.apply
  return a ~= nil and (a.applying == true or a.post ~= nil)
end

-- The save runs over several wakeups (store.saveJob): a 64-channel record took about 28000 instructions in one.
local function savePlanJob(ctx, st)
  local src = common.input(ctx, st)
  local input = {}
  for k, v in pairs(src) do
    if type(v) ~= "table" then input[k] = v end
  end
  input.extras = common.copyExtras(src.extras)
  local channels = {}
  local ok, list = pcall(ctx.radio.channels, ctx.radio)
  if ok and type(list) == "table" then channels = list end
  local rec = ctx.store.record(input, channels)
  -- store.save merges into the old record, so g2Sync/g2Links of the settings page survive; savedAt dates the setup
  return ctx.store.saveJob(ctx.fs, common.modelPath(ctx), rec, { date = ctx.dateText })
end

-- Saving and reloading run in separate wakeups after the write: together they exceed one callback's instruction budget.
local function afterApply(ctx, st, a)
  local post = a.post
  -- The write callback runs inside the engine tick of this same wakeup
  if post.stage == "queued" then
    post.stage = "save"
    return
  end
  if post.stage == "save" then
    post.job = post.job or savePlanJob(ctx, st)
    local saved, err = post.job.step()
    if saved == nil then return end
    post.job = nil
    if st.wiz then st.wiz.planSaved = saved end
    post.saved, post.err = saved, err
    post.stage = "reload"
    return
  end
  a.post = nil
  -- The start page reads planState as {input, result, channels}; only reloadPlan builds that shape from the store
  if ctx.reloadPlan then ctx.reloadPlan() end
  if not post.saved then
    local tr = ctx.tr
    st.dlg:ask({ title = tr("wiz.s3.saveFail"), message = tostring(post.err or ""),
      buttons = { { label = tr("wiz.ok"), action = common.dismiss } } })
  end
  post.done(true)
end

-- The step's wakeup calls this first; true while writing or storing runs (the step then does nothing else).
function M.wakeup(ctx, st)
  local a = st.apply
  if not a then return false end
  if a.applying then
    local es = ctx.engine:status()
    if es.mode == "job" and es.total > 0 then
      st.dlg:value(math.floor(100 * es.done / es.total))
      st.dlg:message(ctx.tr("wiz.s3.applyMsg", { done = es.done, total = es.total }))
    end
    return true
  end
  if a.post then
    afterApply(ctx, st, a)
    return true
  end
  return false
end

-- Frame onNext: false when the plan does not solve, else "wait" until done(ok) arrives.
function M.run(ctx, st, done)
  local res = common.result(ctx, st)
  if not res.ok then return false end
  local tr = ctx.tr
  local a = { applying = true }
  st.apply = a
  st.dlg:progress({ title = tr("wiz.s3.applyTitle"), message = tr("wiz.s3.applyMsg", { done = 0, total = 0 }) })
  ctx.jobs.applyPlan(ctx.engine, ctx.layout, res, function(r)
    a.applying = false
    st.dlg:close()
    if not r.ok then
      local count = (r.errors and #r.errors) or (r.missing and #r.missing) or 0
      -- Some values may already be in the receiver: the message says how many, Weiter writes all again.
      local key = (r.written or 0) > 0 and "wiz.s3.applyPartMsg" or "wiz.s3.applyFailMsg"
      st.dlg:ask({ title = tr("wiz.s3.applyFail"),
        message = tr(key, { count = count, written = r.written or 0, total = r.total or count }),
        buttons = { { label = tr("wiz.ok"), action = common.dismiss } } })
      done(false)
      return
    end
    a.post = { stage = "queued", done = done }
  end)
  return "wait"
end

return M
