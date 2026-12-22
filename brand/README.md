# Clav Quiz – Logo

Clav Quiz ist ein Produkt von Clav und folgt dem Clav-Brand-Guide (Farben, Stimme, Schriften). Hier steht nur, was für dieses Logo zusätzlich gilt.

## Idee

Das Clav-Zeichen ist ein C mit Schlüsselloch. Für das Quiz wird daraus ein **Q**: dieselbe Scheibe, dasselbe Schlüsselloch, und der Schlitz des C ist zum Strich des Q geworden. «clav» ist das unveränderte Original-Wortbild, «quiz» ist in derselben Bauweise dazugezeichnet (Pfade, keine Schrift).

## Dateien

| Datei (`svg/`, PNG in `png/`) | Wofür |
| --- | --- |
| `clavquiz-horizontal` | Standard auf hellem Grund: Zeichen und «clav» in Tinte, «quiz» in Schiefer |
| `clavquiz-reversed-horizontal` | Auf dunklem Grund: Zeichen und «quiz» in Messing, «clav» in Kalk |
| `clavquiz-black-horizontal`, `clavquiz-white-horizontal` | Einfarbig, z. B. für Stempel oder Druck |
| `clavquiz-symbol`, `clavquiz-reversed-symbol` | Nur das Zeichen, wenn der Name schon daneben steht |
| `clavquiz-symbol-small` | Unter 32 px: grösseres Schlüsselloch, dickerer Strich |
| `clavquiz-wordmark` | Nur der Schriftzug |
| `clavquiz-app-icon` | App-Icon: Messing auf Tinte |
| `favicon` | Favicon der Website: Kleingrössen-Schnitt auf gerundeter Kachel |

## Regeln

- Farben nur wie oben: Tinte `#15191C`, Schiefer `#33434A`, Messing `#C29A3E`, Kalk `#F4F0E8`. Messing nie für das ganze Logo auf hellem Grund.
- Schutzzone: rundum mindestens der Durchmesser des Schlüssellochs frei lassen.
- Mindestgrösse: Zeichen 16 px (bis 32 px den Small-Schnitt), horizontales Logo 140 px breit.
- Nicht verzerren, drehen, mit Schatten oder Verlauf versehen, das Schlüsselloch füllen oder «quiz» in einer Schrift nachsetzen.

## Ändern

Die Geometrie steht nur in `build.py`. Nach einer Änderung `python3 brand/build.py` ausführen und die PNG-Dateien, das App-Icon (`ios/ClavQuiz/Assets.xcassets`) und die Web-Icons (`server/public`) neu erzeugen.

Markenrechte sind nicht geprüft.
