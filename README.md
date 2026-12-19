# i18n

gettext-Übersetzungen für Nim, nach dem Vorbild der WordPress-l10n-API. Nur Stdlib.

```nim
import std/[strutils, times]
import i18n, i18n/locale

registerTextDomain "default", "lang"    # lädt lang/<locale>.mo bei Bedarf
# setLocale "de_DE"                     # sonst: Umgebung bzw. Betriebssystem

# translators: a greeting
echo tr"Hello world"
echo trx("Post", "verb")
echo trn("%d file", "%d files", 3).replace("%d", "3")
echo formatDate("l, j. F Y", now()), " ", formatNumber(1234.5, 2)
```

| WordPress | hier |
|---|---|
| `__`, `_e` | `tr` |
| `_x` | `trx` |
| `_n`, `_nx` | `trn`, `trnx` |
| `_n_noop`, `_nx_noop`, `translate_nooped_plural` | `trNoop`, `trnxNoop`, `trNooped` |
| `load_textdomain`, `unload_textdomain` | `loadTextDomain`, `unloadTextDomain`, `registerTextDomain` |
| `switch_to_locale` | `switchToLocale`, `restorePreviousLocale`, `restoreCurrentLocale` |
| `date_i18n`/`wp_date`, `number_format_i18n` | `formatDate`, `formatNumber` |

## Arbeitsablauf

```
nimble build
./i18n_tool makepot src lang/app.pot        # --domain=name für andere Textdomains
# app.pot mit Poedit o. ä. nach lang/de_DE.po übersetzen
./i18n_tool compile lang/de_DE.po           # -> lang/de_DE.mo
```

Andere Domains als `default` heißen `<domain>-<locale>.mo`.

## Gut zu wissen

- `tr"..."` ist ein Raw-String: `\n` bleibt wörtlich. Mit Escapes `tr("a\n")` schreiben.
- Platzhalter ersetzt die Bibliothek nicht; dafür z. B. `strutils.replace` oder `%`.
- `loadTextDomain` gilt nur für die beim Laden aktive Locale, `registerTextDomain` für jede.
- Die mit `registerTextDomain` registrierte Datei hat Vorrang vor zusätzlich geladenen.
- `loadErrors()` nennt beschädigte `.mo`-Dateien samt Ursache; fehlende Dateien gelten nicht als Fehler.
- Fehlt ein Text in `de_AT`, sucht die Bibliothek in `de`. Mit `setFallbackLocales "de_DE"` danach auch in
  `de_DE`. Das gilt nur innerhalb derselben Sprache.
- `compile` warnt, wenn Platzhalter wie `%d`, `%1$s`, `$1`, `$name` oder `{name}` in der Übersetzung fehlen
  oder nicht zum Original passen. Die `.mo`-Datei wird trotzdem geschrieben.
- Monats- und Wochentagsnamen nutzen die msgids von WordPress, dessen `.mo`-Dateien funktionieren also.
  Eigene Übersetzungen: `makepot` zusätzlich über `src/i18n/locale.nim` laufen lassen.
- `e` und `T` in Datumsformaten liefern den UTC-Offset (kein Zeitzonenname), `B` fehlt.
- Globaler Zustand, nicht thread-sicher.
