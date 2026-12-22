#!/usr/bin/env python3
"""Erzeugt alle Logo-Dateien von Clav Quiz in svg/. Die Geometrie steht nur hier; nach Änderungen neu ausführen."""
import pathlib
import xml.etree.ElementTree as ET

INK, BRASS, SLATE, KALK = "#15191C", "#C29A3E", "#33434A", "#F4F0E8"
OUT = pathlib.Path(__file__).parent / "svg"


def svg(w, h, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}"><title>Clav Quiz</title>{body}</svg>\n'


def symbol(color, small=False):
    """Scheibe und Schlüsselloch wie beim Clav-C (Radius 104 und 36); der Schlitz ist zum Q-Strich geworden.
    small: grösseres Schlüsselloch und dickerer Strich für Grössen unter 32 px."""
    r, neck, base, half = (42, 153.6, 176, 20) if small else (36, 149.17, 172, 16)
    foot = (108, 148) if small else (107.88, 148.12)
    o = half * 0.7071
    a, b = (184, 232) if small else (182, 234)
    tail = f"M{a-o:.2f} {a+o:.2f} L{a+o:.2f} {a-o:.2f} L{b+o:.2f} {b-o:.2f} L{b-o:.2f} {b+o:.2f} Z"
    return (
        f'<g transform="translate(-6,-6)" fill="{color}">'
        f'<path fill-rule="evenodd" d="M24 128 A104 104 0 1 0 232 128 A104 104 0 1 0 24 128 Z '
        f'M114 {neck} A{r} {r} 0 1 1 142 {neck} L{foot[1]} {base} L{foot[0]} {base} Z"/>'
        f'<path d="{tail}"/></g>'
    )


# Original-Wortbild aus dem Clav-Logo-Kit, unverändert.
CLAV = "M129.03 118.86 A64 64 0 1 0 129.03 201.14 L104.51 180.57 A32 32 0 1 1 104.51 139.43 Z M168 40 L200 40 L200 224 L168 224 Z M232.00 160.00 A64 64 0 1 1 360.00 160.00 A64 64 0 1 1 232.00 160.00 Z M264.00 160.00 A32 32 0 1 0 328.00 160.00 A32 32 0 1 0 264.00 160.00 Z M328 96 L360 96 L360 224 L328 224 Z M392 96 L426 96 L456 180 L486 96 L520 96 L474 224 L438 224 Z"
# «quiz» in derselben Bauweise: Strichstärke 32, Kreise mit Radius 64. Jeder Buchstabe ein Umriss, damit keine Nähte entstehen.
QUIZ = (
    '<path d="M560 160 A64 64 0 1 1 688 160 A64 64 0 1 1 560 160 Z M592 160 A32 32 0 1 0 656 160 A32 32 0 1 0 592 160 Z M656 96 H688 V288 H656 Z"/>'
    '<path d="M720 96 H752 V160 A32 32 0 0 0 816 160 V96 H848 V224 H816 V215.43 A64 64 0 0 1 720 160 Z"/>'
    '<path d="M880 96 H912 V224 H880 Z M880 40 H912 V72 H880 Z"/>'
    '<path d="M944 96 H1056 V126 L988 194 H1056 V224 H944 V194 L1012 126 H944 Z"/>'
)


def word(clav, quiz, x=287):
    return f'<g transform="translate({x},0) scale(0.8)"><path fill="{clav}" d="{CLAV}"/><g fill="{quiz}" transform="translate(32,0)">{QUIZ}</g></g>'


def lockup(mark, clav, quiz):
    return svg(1172, 256, symbol(mark) + word(clav, quiz))


FILES = {
    "clavquiz-symbol": svg(256, 256, symbol(INK)),
    "clavquiz-symbol-small": svg(256, 256, symbol(INK, True)),
    "clavquiz-reversed-symbol": svg(256, 256, symbol(BRASS)),
    "clavquiz-horizontal": lockup(INK, INK, SLATE),
    "clavquiz-reversed-horizontal": lockup(BRASS, KALK, BRASS),
    "clavquiz-white-horizontal": lockup("#FFFFFF", "#FFFFFF", "#FFFFFF"),
    "clavquiz-black-horizontal": lockup("#000000", "#000000", "#000000"),
    "clavquiz-wordmark": svg(886, 256, word(INK, SLATE, 0)),
    # App-Icon: Messing auf Tinte, vollflächig; die Ecken rundet das System.
    "clavquiz-app-icon": svg(1024, 1024, f'<rect width="1024" height="1024" fill="{INK}"/><g transform="translate(152,152) scale(2.8125)">{symbol(BRASS)}</g>'),
    # Favicon: Kleingrössen-Schnitt auf gerundeter Kachel, wie das Favicon von Clav.
    "favicon": svg(256, 256, f'<rect width="256" height="256" rx="56" fill="{INK}"/><g transform="translate(35,35) scale(0.727)">{symbol(BRASS, True)}</g>'),
}

if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for name, content in FILES.items():
        ET.fromstring(content)  # Selbstprüfung: jede Datei muss gültiges XML sein
        (OUT / f"{name}.svg").write_text(content)
    print(f"{len(FILES)} Dateien in {OUT}")
