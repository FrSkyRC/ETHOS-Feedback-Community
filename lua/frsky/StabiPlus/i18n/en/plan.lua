-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- English strings, group "plan" (keys shared with the other language).
return {
  ["plan.conflict.badCount"] = "{{n}} {{what}} ({{channels}}), possible are {{allowed}}. Rename the channels in the radio.",
  ["plan.conflict.badInput"] = "The model description is incomplete or invalid.",
  ["plan.conflict.deltaNeedsTwo"] = "A delta wing needs exactly 2 elevons ({{count}} selected).",
  ["plan.conflict.extraMoved"] = "{{name}} is on {{from}}, which the stabilizer needs. Move it to {{to}} in the radio.",
  ["plan.conflict.noFreeChannel"] = "No free channel left for {{name}}.",
  ["plan.conflict.noGroup1"] = "This receiver has no stabilizer group 1.",
  ["plan.conflict.noGroup2"] = "The plan needs group 2 (CH7-CH11), but this receiver has none.",
  ["plan.conflict.tooManyOutputs"] = "The plan needs {{need}} servo outputs, the receiver has only {{pins}}.",
  ["plan.hint.benchTest"] = "{{name}} on {{ch}} without stabilization. Test: tilt the model, {{name}} must not move.",
  ["plan.hint.ch12Emergency"] = "CH12 is the emergency channel on this receiver firmware and stays free.",
  ["plan.hint.ch16Emergency"] = "Archer+ up to FW 1.0.6 (TD/TW 1.0.5): CH16 triggers emergency auto-level in Quick mode.",
  ["plan.hint.pinMapping"] = "{{channels}} have none of the {{pins}} outputs: assign a free pin under RF system > RX > Options.",
  ["plan.hint.range24"] = "{{channels}} need the channel range 1-24 in the RF system.",
  ["plan.hint.sr10pOldFw"] = "SR10+: receiver firmware 1.0.5 or newer needed. StabiPlus cannot read it, please check it yourself.",
}
