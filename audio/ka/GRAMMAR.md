# Georgian (ka) – how ETHOS should play numbers and durations

Executable reference: [`ka_grammar.py`](ka_grammar.py) (`python3 ka_grammar.py` prints all examples below).
All files are in `audio/ka/default/system/`.

## Files

| File | Georgian | Used for |
|---|---|---|
| `0` … `99` | ნული … ოთხმოცდაცხრამეტი | one file per number (Georgian 20–99 are single vigesimal words) |
| `100` … `900` | ასი, ორასი … ცხრაასი | hundreds when **nothing follows** (100, 200…) |
| `100c` … `900c` | ას, ორას … ცხრაას | hundreds when **more digits follow** (125 = ას ოცდახუთი) |
| `thousand` | ათასი | thousand when nothing follows (1000, 2000, 100 000) |
| `thousandc` | ათას | thousand when more digits follow (1250 = ათას ორას ორმოცდაათი) |
| `million` / `millionc` | მილიონი / მილიონ | same rule for millions |
| `point` | მთელი | decimal separator ("whole") |
| `minus` | მინუს | negative values |
| `and-duration` | და | "and" before the last part of a duration |
| `and` | *(120 ms silence)* | Georgian numbers never use "and" |

## Rules

1. **Integers.** Split into millions / thousands / hundreds / 1–99.
   Each group uses its *combining* file (`…c`) when anything non-zero follows it, otherwise its *full* file.
   - "one thousand" is just `thousand` (ათასი), never `1 + thousand`.
   - "one million" is `1 + million` (ერთი მილიონი).
   - The number in front of thousand/million follows the same rules (125 000 = `100c 25 thousand`, 125 300 = `100c 25 thousandc 300`).
2. **Units stay singular** after any number (1 მეტრი, 5 მეტრი, 125 მეტრი), so the singular unit file is always used. The plural files in the pack contain the singular word.
3. **Decimals.** `integer` + `point` + fractional digits read as a number, trailing zeros dropped, leading zeros read as `0`:
   3.5 V = `3 point 5 volt` (სამი მთელი ხუთი ვოლტი), 3.05 = `3 point 0 5`.
   A zero fractional part is not spoken (3.0 = `3`).
4. **Negative.** `minus` first.
5. **Durations / timers.** Only non-zero parts, each followed by its singular unit (`hour`, `minute`, `second`).
   `and-duration` (და) goes **only before the last part**, and only if there are at least two parts:
   90 s = `1 minute and-duration 30 second` (ერთი წუთი და ოცდაათი წამი),
   1:02:05 = `1 hour 2 minute and-duration 5 second`.
   Zero = `0 second`. Negative timers start with `minus`.

## Examples

```
        0  0
       21  21
      100  100
      125  100c + 25
      250  200c + 50
     1000  thousand
     1250  thousandc + 200c + 50
     2000  2 + thousand
     2500  2 + thousandc + 500
   100000  100 + thousand
   125300  100c + 25 + thousandc + 300
  1000000  1 + million
  2500000  2 + millionc + 500 + thousand

    (-125, 0, 'meter')  minus + 100c + 25 + meter
       (35, 1, 'volt')  3 + point + 5 + volt
      (305, 2, 'volt')  3 + point + 0 + 5 + volt
    (1250, 0, 'meter')  thousandc + 200c + 50 + meter
       (1, 0, 'meter')  1 + meter

     0s  0 + second
     5s  5 + second
    60s  1 + minute
    90s  1 + minute + and-duration + 30 + second
  3600s  1 + hour
  3725s  1 + hour + 2 + minute + and-duration + 5 + second
  7200s  2 + hour
  3605s  1 + hour + and-duration + 5 + second
   -30s  minus + 30 + second
```
