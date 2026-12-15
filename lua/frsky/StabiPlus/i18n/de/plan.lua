-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- German strings, group "plan" (keys shared with the other language).
return {
  ["plan.conflict.badCount"] = "{{n}} {{what}} ({{channels}}), möglich sind {{allowed}}. Kanalnamen im Sender anpassen.",
  ["plan.conflict.badInput"] = "Die Modellbeschreibung ist unvollständig oder ungültig.",
  ["plan.conflict.deltaNeedsTwo"] = "Ein Delta braucht genau 2 Elevons ({{count}} gewählt).",
  ["plan.conflict.extraMoved"] = "{{name}} liegt auf {{from}}, den braucht der Stabi. Im Sender auf {{to}} legen.",
  ["plan.conflict.noFreeChannel"] = "Kein freier Kanal mehr für {{name}}.",
  ["plan.conflict.noGroup1"] = "Dieser Empfänger hat keine Stabi-Gruppe 1.",
  ["plan.conflict.noGroup2"] = "Der Plan braucht Gruppe 2 (CH7-CH11), dieser Empfänger hat keine.",
  ["plan.conflict.tooManyOutputs"] = "Der Plan braucht {{need}} Servo-Ausgänge, der Empfänger hat nur {{pins}}.",
  ["plan.hint.benchTest"] = "{{name}} auf {{ch}} ohne Stabi. Test: Modell kippen, {{name}} muss stillstehen.",
  ["plan.hint.ch12Emergency"] = "CH12 ist bei dieser Empfänger-Firmware der Notfall-Kanal und bleibt frei.",
  ["plan.hint.ch16Emergency"] = "Archer+ bis FW 1.0.6 (TD/TW 1.0.5): CH16 löst im Quick-Modus Notfall-Auto-Level aus.",
  ["plan.hint.pinMapping"] = "{{channels}} haben keinen der {{pins}} Ausgänge: unter RF-System > RX > Optionen einem freien Pin zuweisen.",
  ["plan.hint.range24"] = "{{channels}} brauchen im RF-System den Kanalbereich 1-24.",
  ["plan.hint.sr10pOldFw"] = "SR10+: Empfänger-Firmware ab 1.0.5 nötig. StabiPlus kann sie nicht lesen, bitte selbst prüfen.",
}
