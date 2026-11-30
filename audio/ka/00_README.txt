DroneHub Georgia - FrSky ETHOS Georgian Audio Pack (ka)
=====================================================

Georgian (ქართული) voice prompts for FrSky ETHOS radios: numbers, units,
system messages (telemetry, RSSI, battery, failsafe, trainer...) and the
standard set of user phrases (flight modes, on/off, timers, gear, flaps...).

Contents
- default/          593 WAV files, same file names as the English pack (en/default)
- ka.csv            path -> Georgian text for every file

Format
- WAV, A-law, 16 kHz, mono (same as the stock ETHOS packs)
- Leading/trailing silence trimmed so numbers and units chain without gaps

Language notes
- Numbers 0-99 use the Georgian vigesimal system (37 = ოცდაჩვიდმეტი), one file each.
- Georgian keeps nouns singular after numerals ("5 მეტრი"), so plural unit
  files contain the singular form.
- English "and" (system/and.wav) is a 120 ms silence; Georgian numbers need no "and".

How the audio was made
- Synthetic speech generated with ElevenLabs text-to-speech (model eleven_v3,
  Voice Library voice "Luka - Social Media") on a paid plan that grants
  commercial use of the output.
- This pack contains AI-generated audio.

Tested on: FrSky Tandem X20S, ETHOS 26.2.0 (installed as audio/en/ka voice).

Project: DroneHub Georgia - https://dronehub.ge
Feature request for full Georgian support: FrSkyRC/ETHOS-Feedback-Community#6458

License: CC BY 4.0 - see 00_LICENSE.txt
