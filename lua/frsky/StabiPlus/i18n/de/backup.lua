-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- German strings, group "backup" (keys shared with the other language).
return {
  ["backup.ignoredLine"] = "Zeile {{line}}: {{reason}}",
  ["backup.reason.address"] = "ungültige Adresse",
  ["backup.reason.duplicate"] = "Adresse doppelt",
  ["backup.reason.duplicateHeader"] = "zweite Kopfzeile",
  ["backup.reason.notAllowed"] = "keine Einstellung (wird nie geschrieben)",
  ["backup.reason.notSupported"] = "auf diesem Empfänger nicht vorhanden",
  ["backup.reason.outOfScope"] = "ausserhalb des gesicherten Umfangs",
  ["backup.reason.range"] = "Wert ausserhalb des Bereichs",
  ["backup.reason.syntax"] = "kein Zahlenpaar",
  ["backup.warn.cmdMasked"] = "Zeile {{line}}: Befehlsbytes wurden ignoriert.",
  ["backup.warn.newerVersion"] = "Die Sicherung stammt von einer neueren Skript-Version.",
  ["backup.warn.noHeader"] = "Alte Sicherung: Empfängertyp wird nicht geprüft.",
  ["backup.warn.otherFamily"] = "Die Sicherung gehört zu einer anderen Gerätefamilie.",
  ["backup.warn.otherFw"] = "Gesichert mit Firmware {{fw}}, Empfänger hat {{rx}}. Werte vor dem Schreiben prüfen.",
  ["backup.warn.otherProduct"] = "Die Sicherung gehört zu einem anderen Empfängertyp.",
  ["backup.warn.typeMissing"] = "Empfängertyp fehlt in der Datei, wird nicht geprüft.",
}
