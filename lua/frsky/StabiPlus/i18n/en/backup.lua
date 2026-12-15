-- SPDX-License-Identifier: MIT
-- Copyright (C) 2026 Raffi1202
-- English strings, group "backup" (keys shared with the other language).
return {
  ["backup.ignoredLine"] = "Line {{line}}: {{reason}}",
  ["backup.reason.address"] = "invalid address",
  ["backup.reason.duplicate"] = "address listed twice",
  ["backup.reason.duplicateHeader"] = "second header",
  ["backup.reason.notAllowed"] = "not a setting (never written)",
  ["backup.reason.notSupported"] = "not available on this receiver",
  ["backup.reason.outOfScope"] = "outside the saved scope",
  ["backup.reason.range"] = "value out of range",
  ["backup.reason.syntax"] = "not a number pair",
  ["backup.warn.cmdMasked"] = "Line {{line}}: command bytes were ignored.",
  ["backup.warn.newerVersion"] = "Backup was written by a newer script version.",
  ["backup.warn.noHeader"] = "Old backup: the receiver type is not checked.",
  ["backup.warn.otherFamily"] = "Backup belongs to another device family.",
  ["backup.warn.otherFw"] = "Saved with firmware {{fw}}, receiver has {{rx}}. Check the values before writing.",
  ["backup.warn.otherProduct"] = "Backup belongs to another receiver type.",
  ["backup.warn.typeMissing"] = "Receiver type missing in the file, not checked.",
}
