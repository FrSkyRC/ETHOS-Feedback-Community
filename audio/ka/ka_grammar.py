"""Reference implementation: which Georgian audio files ETHOS should play.

Each function returns the list of file stems (under audio/ka/default/system/)
in playback order. Intended as an executable spec for the firmware port.
"""

# 0..99 have one file each ("0".."99"); hundreds/thousand/million have a full form
# (used when nothing follows) and a combining form "...c" (used when more digits follow).


def integer(n: int) -> list[str]:
    """Cardinal number n >= 0."""
    if n == 0:
        return ["0"]
    out: list[str] = []
    millions, rest = divmod(n, 1_000_000)
    if millions:
        out += integer(millions)               # 1000000 = ერთი მილიონი (unlike ათასი)
        out.append("millionc" if rest else "million")
    thousands, rest = divmod(rest, 1000)
    if thousands:
        if thousands > 1:                      # 1000 = ათასი, not "ერთი ათასი"
            out += integer(thousands)
        out.append("thousandc" if rest else "thousand")
    hundreds, rest = divmod(rest, 100)
    if hundreds:
        out.append(f"{hundreds * 100}c" if rest else f"{hundreds * 100}")
    if rest:
        out.append(str(rest))                  # 1..99: single file (vigesimal words)
    return out


def number(value: int, decimals: int = 0, unit: str | None = None) -> list[str]:
    """Value as stored by ETHOS (scaled integer) with `decimals` digits after the point.
    Georgian nouns stay singular after any numeral, so the unit is always the singular file."""
    out: list[str] = []
    if value < 0:
        out.append("minus")
        value = -value
    whole, frac = divmod(value, 10 ** decimals) if decimals else (value, 0)
    out += integer(whole)
    if decimals and frac:
        digits = str(frac).rjust(decimals, "0").rstrip("0")   # 3.50 -> "5", 3.05 -> "05"
        out.append("point")                                  # მთელი
        lead = len(digits) - len(digits.lstrip("0"))
        out += ["0"] * lead + integer(int(digits))
    if unit:
        out.append(unit)                                     # singular: meter, volt, second...
    return out


def duration(seconds: int, show_hours: bool = True) -> list[str]:
    """Timer / duration. Non-zero parts only; 'და' (and-duration) before the last part."""
    out: list[str] = []
    if seconds < 0:
        out.append("minus")
        seconds = -seconds
    h, rem = divmod(seconds, 3600)
    m, s = divmod(rem, 60)
    if not show_hours:
        m, h = m + 60 * h, 0
    parts = [(v, u) for v, u in ((h, "hour"), (m, "minute"), (s, "second")) if v]
    if not parts:
        return out + ["0", "second"]
    for i, (v, u) in enumerate(parts):
        if i == len(parts) - 1 and i > 0:
            out.append("and-duration")
        out += integer(v) + [u]
    return out


if __name__ == "__main__":
    cases = [
        ("integer", 0), ("integer", 21), ("integer", 100), ("integer", 125), ("integer", 250),
        ("integer", 1000), ("integer", 1250), ("integer", 2000), ("integer", 2500),
        ("integer", 100_000), ("integer", 125_300), ("integer", 1_000_000), ("integer", 2_500_000),
    ]
    for f, v in cases:
        print(f"{v:>9}  {' + '.join(integer(v))}")
    print()
    for args in [(-125, 0, "meter"), (35, 1, "volt"), (305, 2, "volt"), (1250, 0, "meter"), (1, 0, "meter")]:
        print(f"{str(args):>22}  {' + '.join(number(*args))}")
    print()
    for s in (0, 5, 60, 90, 3600, 3725, 7200, 3605, -30):
        print(f"{s:>6}s  {' + '.join(duration(s))}")
