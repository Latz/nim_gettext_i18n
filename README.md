# nim-i18n

[![tests](https://github.com/Latz/nim-i18n/actions/workflows/test.yml/badge.svg)](https://github.com/Latz/nim-i18n/actions/workflows/test.yml)

Translations for Nim programs, modelled on the l10n API of WordPress. It uses the
standard gettext formats, so translators can work with Poedit or any other
gettext editor.

```nim
initI18n("app", "de_DE")

echo tr("app", "Hello world")                             # -> Hallo Welt
echo trPlural("app", "$1 file", "$1 files", 3, 3)         # -> 3 Dateien
```

- **Translate** with contexts, plural forms and separate text domains
- **All plural rules** of gettext, not only singular and plural
- **Load on demand** from files next to the program, or **embed** them in it
- **Placeholders** such as `$1` that translators can reorder
- **Switch languages** while the program runs, with fallbacks such as `de_AT` → `de`
- **Localized names, numbers and dates**, including genitive month names
- **Command line tool** that collects the strings of your sources and compiles
  `.po` files, with a check for wrong placeholders
- **No dependencies** besides Nim itself; GNU gettext is not needed

## Contents

- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Translating texts](#translating-texts)
- [Text domains and files](#text-domains-and-files)
- [Choosing the language](#choosing-the-language)
- [Names, numbers and dates](#names-numbers-and-dates)
- [Threads](#threads)
- [The command line tool](#the-command-line-tool)
- [Troubleshooting](#troubleshooting)
- [Coming from WordPress](#coming-from-wordpress)
- [Limitations](#limitations)
- [API overview](#api-overview)
- [Development](#development)
- [License](#license)

## Requirements

Nim 2.0.0 or newer. The tests run on Linux with Nim 2.0.0, 2.2.8 and 2.4.4, and the
library is developed on Windows. macOS is untested.

`i18n_tool` uses the parser of the Nim compiler. Its sources are part of the
official Nim downloads.

## Installation

```
nimble install https://github.com/Latz/nim-i18n
```

This installs the library, which is called `i18n`, and the program `i18n_tool`.
In your own `.nimble` file:

```
requires "https://github.com/Latz/nim-i18n"
```

## Quick start

**1. Mark the texts** in `src/app.nim`. The original texts are English:

```nim
import i18n

const Domain = "app"
initI18n(Domain, "de_DE")    # leave out "de_DE" to detect the language

# translators: shown when the program starts
echo tr(Domain, "Hello world")                            # -> Hallo Welt
for count in [1, 3]:
  echo trPlural(Domain, "$1 file", "$1 files", count, count)
# -> 1 Datei
# -> 3 Dateien
```

**2. Collect them** in a template. The directory `lang` must exist:

```
i18n_tool makepot src lang/app.pot --domain=app
```

**3. Translate.** Create `lang/app-de_DE.po` from the template with Poedit, or copy
the file and edit it:

```po
msgid ""
msgstr ""
"Content-Type: text/plain; charset=UTF-8\n"
"Plural-Forms: nplurals=2; plural=n != 1;\n"

#. translators: shown when the program starts
#: app.nim:7
msgid "Hello world"
msgstr "Hallo Welt"

#: app.nim:9
msgid "$1 file"
msgid_plural "$1 files"
msgstr[0] "$1 Datei"
msgstr[1] "$1 Dateien"
```

**4. Compile** the translation. This writes `lang/app-de_DE.mo`:

```
i18n_tool compile lang/app-de_DE.po
```

**5. Run** the program. It looks for the `.mo` files in the directory `lang` next to
itself, not in the current directory. Ship them with it, or
[embed them](#embedding-translations). The `.po` and `.pot` files are not needed at
run time.

## Translating texts

There is a long form that names the domain, and a short form without it:

| Long form | Short form |
|---|---|
| `tr(domain, msgid, args...)` | `tr(msgid)`, `tr(msgid, [args])` |
| `trCtx(domain, ctx, msgid, args...)` | `trx(msgid, ctx)`, `trx(msgid, ctx, [args])` |
| `trPlural(domain, singular, plural, count, args...)` | `trn(singular, plural, count, args...)` |
| `trPluralCtx(domain, ctx, singular, plural, count, args...)` | `trnx(singular, plural, count, ctx, args...)` |
| `hasTranslation(domain, msgid, ctx = "")` | `hasTranslation(msgid)` |

If there is no translation, you get the original text, so a program always works
without any language files.

### Short forms

`useDomain` sets the domain of the short forms, from that line to the end of the
module:

```nim
useDomain "app"

echo tr"Hello world"                                      # -> Hallo Welt
echo tr("Hello $1", ["Ada"])                              # -> Hallo Ada
echo trn("$1 file", "$1 files", 3, 3)                     # -> 3 Dateien
```

Other modules are not affected, so every module that uses short forms needs its own
`useDomain`. Without it they belong to the domain `default`.

To check a text with a context, use the long form of `hasTranslation`: the call
`hasTranslation("Post", "verb")` means the domain "Post" and the text "verb".

`tr` and `trx` take the arguments as a list in `[]`, because `tr("a", "b")` is the long
form with domain and text. The WordPress names `_`, `_x` and `_n` are not possible: Nim
does not accept them as identifiers.

### Context

One English word can need several translations. The context tells them apart, and
translators see it. Note that it comes before the text in the long form and after it
in the short one:

```nim
useDomain "app"

echo trCtx("app", "verb", "Post")                         # -> Senden
echo trx("Post", "noun")                                  # -> Beitrag
```

### Plural forms

Languages have between one and six plural forms. `count` selects the right one. It is
not inserted by itself, so pass it again as an argument:

```nim
echo trPlural("app", "$1 file", "$1 files", 1, 1)         # -> 1 Datei
echo trPlural("app", "$1 file", "$1 files", 5, 5)         # -> 5 Dateien
```

The rule comes from the header `Plural-Forms` of the file. If it is missing or invalid,
the library uses its own rule for the locale, and the English one for languages that it
does not know.

Do not build plurals yourself with `if count == 1`: that is wrong in Russian, Polish,
Arabic and many other languages.

### Placeholders

`$1`, `$2` and so on stand for the arguments, so translators can change the order. `$#`
is the next argument and `$$` a dollar sign. Arguments of the long forms and of `trn` can
have any type with a `$` operator; lists in `[]` contain strings.

```nim
echo tr("app", "$1 of $2", 3, "ten")                      # -> 3 von ten
```

A placeholder without an argument stays in the text. A mistake in a translation never
raises an exception. Without any arguments the text is returned unchanged, also with
`$$`, so you can format it yourself:

```nim
import std/strutils

echo tr("app", "Hello $name") % ["name", "Ada"]           # -> Hallo Ada
```

`fmt` and `&` from `strformat` do not work here, because they need the text at
compile time.

### Marking texts for later

Use this for texts in constants or tables, where the number is not known yet:

```nim
let message = trNoop("app", "$1 file", "$1 files")
echo trNooped(message, 3, 3)                              # -> 3 Dateien
```

`trnxNoop(domain, singular, plural, ctx)` adds a context. The short forms leave out the
domain.

### Hints for translators

A comment that starts with `translators:` directly above the call, or inside the
same line, ends up in the template:

```nim
# translators: the button that sends a message
echo trCtx("app", "verb", "Post")                         # -> Senden
echo #[translators: greeting]# tr("app", "Hello world")   # -> Hallo Welt
```

### Rules for texts

- `makepot` reads the source without running it, so texts and contexts must be string
  literals. Literals joined with `&` are fine, variables are not.
- A domain can also be a constant of the same file, such as `const Domain = "app"`.
  Constants of other modules are reported as a warning.
- `tr"..."` is a raw string: `\n` stays a backslash and an n. Write `tr("...\n")` if
  you need escapes.
- Translate whole sentences instead of joining fragments. The order of words differs
  between languages.

## Text domains and files

A text domain is a named set of translations, for example one per program or library.
Call `initI18n` once for each:

```nim
initI18n("app", "de_DE")
initI18n("shop")                                          # keeps the language
echo tr("shop", "Cart")                                   # -> Warenkorb
```

| Domain | File for `de_DE` |
|---|---|
| `app` | `lang/app-de_DE.mo` |
| `shop` | `lang/shop-de_DE.mo` |
| `default` | `lang/de_DE.mo` |

The third parameter is another directory, for example for Linux packages:

```nim
initI18n("app", "de_DE", "/usr/share/myprogram/lang")
```

A file is loaded with the first translation that needs it, also after switching the
language.

### Embedding translations

A program can contain its translations, so that it is a single file:

```nim
const German = staticRead("../lang/app-de_DE.mo")    # relative to this source file

initI18n("app", "de_DE")
embedCatalog("app", "de_DE", German)
echo tr("app", "Hello world")                             # -> Hallo Welt
```

Files on disk win over embedded ones, so you can still correct a translation without
a new build. Compile the `.po` files before the program.

### Finer control

- `registerTextDomain(domain, directory)` sets the directory of a domain without
  touching the language. `initI18n` uses it. Files that are already loaded stay, so call
  `unloadTextDomain(domain)` before you change the directory.
- `loadTextDomain(domain, moFilePath, locale = "")` loads one certain file at once and
  returns whether it worked. The file belongs to the given locale, by default the
  active one. Use it for additional files.
- `unloadTextDomain(domain)` removes the translations and the registration. With
  `reloadable = true` the registration stays, and the file is read again when it is
  needed, for example because it has changed.

If several files of a domain contain the same text, the registered file wins, then the
others in the order in which they were loaded, then embedded ones.

## Choosing the language

`initI18n` and `setLocale` set the language. Without them it is detected once, in this
order:

1. the environment variables `LC_ALL`, `LC_MESSAGES` and `LANG`
2. on Windows, the language of the user
3. `en_US`

```nim
setLocale "fr_FR"                # from your settings; "" detects again
echo getLocale()                 # -> fr_FR
```

`fr-FR` works as well and becomes `fr_FR`. The names of the files need the underscore.

If the language comes from outside, for example from a web request, accept only those of
your [language menu](#language-menu). Every unknown one costs a search on the disk.

### Switching temporarily

This is useful to write an e-mail in the language of its recipient, for example:

```nim
setLocale "fr_FR"
discard switchToLocale("de_DE")
echo tr("app", "Hello world")    # -> Hallo Welt
discard restorePreviousLocale()
echo getLocale()                 # -> fr_FR
```

`switchToLocale` can be nested. It returns `false` if the language is already active;
then do not restore it either. `restoreCurrentLocale` undoes all switches at once.

### Fallbacks

If a text is missing, the search goes on without the last part of the locale:
`de_DE_formal` → `de_DE` → `de`. You can add regions for the languages you support:

```nim
setFallbackLocales "de_DE", "pt_BR"
setLocale "de_AT"
echo tr("app", "Hello world")    # -> Hallo Welt
```

Fallbacks only apply within the same language. Somebody with `de_AT` gets the German
of `de_DE`, but somebody with `fr_FR` sees the original text and not German.

### Language menu

`availableLanguages` lists the languages of a domain, from the `.mo` files in a
directory and from embedded catalogs:

```nim
import std/os

echo availableLanguages(getAppDir() / "lang", "app")      # -> @["de_DE"]
```

## Names, numbers and dates

```nim
import std/times
import i18n/locale

let date = dateTime(2026, mMar, 5, 14, 7)

echo formatNumber(1234567)                                # -> 1.234.567
echo formatNumber(1234.5, 2)                              # -> 1.234,50
echo formatDate("l, j. F Y", date)                        # -> Donnerstag, 5. März 2026
echo monthName(3), " ", weekdayAbbrev(4)                  # -> März Do.
echo isRtl()                                              # -> false
```

Weekdays count from 0 (Sunday) to 6, months from 1 to 12.

### Where the names come from

Month names, separators and so on are ordinary texts of the `default` domain, so they
have to be translated as well. Without translations they are English. You have two
options:

- **Translate them yourself.** Collect the 67 texts of the library, translate the
  template and compile it to `lang/de_DE.mo`:

  ```
  git clone https://github.com/Latz/nim-i18n
  i18n_tool makepot nim-i18n/src/i18n lang/default.pot
  ```

- **Use the translations of WordPress.** The texts and contexts are the same, so its
  `de_DE.mo` works here. Mind its license (GPL) if you distribute the files.

Then prepare the domain `default` in addition to your own:

```nim
import i18n/locale

initI18n("app", "de_DE")
initI18n("default")
echo monthName(3)                                         # -> März
```

### Date formats

`formatDate` takes the format characters of PHP:

| | Characters |
|---|---|
| Day | `d` 05, `j` 5, `D` Thu, `l` Thursday, `N` 1–7 from Monday, `w` 0–6 from Sunday, `S` st/nd/rd/th, `z` day of the year |
| Week | `W` ISO week, `o` year of the ISO week |
| Month | `m` 03, `n` 3, `M` Mar, `F` March, `t` days in the month |
| Year | `Y` 2026, `y` 26, `L` leap year |
| Time | `H` 14, `G` 14, `h` 02, `g` 2, `i` minutes, `s` seconds, `v` milliseconds, `u` microseconds, `a` pm, `A` PM |
| Time zone | `P` +01:00, `p` like `P` but Z for UTC, `O` +0100, `Z` seconds, `e` and `T` like `P`, `I` daylight saving time |
| Complete | `c` ISO 8601, `r` RFC 2822, `U` Unix time |

A backslash shows the next character literally. The order of day and month differs
between languages, so let translators change the format too:

```nim
import std/times
import i18n/locale

let date = dateTime(2026, mMar, 5)

echo formatDate(tr("app", "F j, Y"), date)                # -> 5. März 2026
echo formatDate("\\Y\\e\\a\\r Y", date)                   # -> Year 2026
```

Some languages use the genitive for a month next to a day, for example Polish
*marzec*, but *5 marca*. Translators switch this on by translating the text `off` with
the context `decline months names: on or off` as `on`.

### Other properties

- `isRtl()`: whether the language is written from right to left
- `listItemSeparator()`: the text between list items, `", "` in English
- `wordCountType()`: whether a language counts words or characters

## Threads

All functions can be called from any thread. Before Nim 2.4.4 the program has to be
compiled with `-d:useMalloc`, because the allocator of older versions can crash when
memory of a thread that has ended is freed. Put this into the `config.nims` of your
program:

```
switch("define", "useMalloc")
```

Without it, older versions reject such calls with "not GC-safe". The memory managers `orc` (the default), `arc` and `atomicArc` work, `refc` does not.
On Windows use a current Nim for threads: with 2.0.0, programs with threads rarely crash
when they end, even without this library.

Threads share the translations and the language of `setLocale`. `switchToLocale` affects
only the thread that calls it, so every thread can use its own language:

```nim
proc greet(locale: string) {.thread.} =
  let switched = switchToLocale(locale)
  echo tr("app", "Hello world")                           # -> Hallo Welt
  if switched: discard restorePreviousLocale()

setLocale "en_US"
var thread: Thread[string]
createThread(thread, greet, "de_DE")
joinThread thread
```

Restore the language at the end, because a thread pool uses its threads again.

## The command line tool

```
i18n_tool makepot <source dir> <out.pot> [--domain=name]
i18n_tool compile <in.po> [out.mo]
```

The exit code is 0 on success, 1 on errors and 2 on wrong usage. Warnings go to stderr
and do not change the exit code.

### makepot

Searches all `.nim` files below a directory and writes a template. It finds every way
to write a call, such as `tr"x"`, `"x".tr` and `i18n.tr("x")`, and it follows `useDomain`.
Each run collects one domain, `default` unless you pass `--domain`:

```
i18n_tool makepot src lang/app.pot --domain=app
i18n_tool makepot src lang/shop.pot --domain=shop
```

Read the warnings: they name calls without string literals and files that could not be
parsed. These texts are missing in the template.

To update existing translations with a new template, use *Translation → Update from POT
file* in Poedit, or `msgmerge`.

### compile

Turns a `.po` file into a `.mo` file, by default next to it. Fuzzy and untranslated
entries are left out, so these texts appear in English.

Mistakes in the file are errors with a line number, such as duplicate entries or plural
forms in the wrong order. An existing `.mo` file is not touched then.

Placeholders that do not match the original are reported as warnings:

```
warning: "$1 files": missing $1, unexpected $2
```

The check knows `%d`, `%1$s`, `$1`, `$name`, `$#` and `{name}`. Numbered and named
placeholders may change their order. The number may be missing in plural forms that
stand for only a few counts, as in "one file".

## Troubleshooting

**A text stays English.** Look at these values:

```nim
import std/tables                         # to print the errors

echo getLocale()                          # the expected language?
echo hasTranslation("app", "Hello world")
echo isTextDomainLoaded("app")            # only after the first translation
echo loadErrors()                         # damaged files with the reason
```

- Is the name of the file right? `app-de_DE.mo` for the domain `app`, `de_DE.mo` for
  `default`.
- Is the directory right? The default is `lang` next to the program. A relative path
  passed to `initI18n` refers to the current directory.
- Does the module have a `useDomain`? Without it, short forms search in `default`.
- Has the `.po` file been compiled since the last change, and is the entry not fuzzy?
- Was the text changed in the source? Then it is a new text for gettext.

A missing file is not an error, because not every language needs one. A damaged file is
ignored as well, but it appears in `loadErrors()`.

**The wrong plural form appears.** Check the line `Plural-Forms` in the header of the
file. It wins over the rule of the library.

**The compiler says "not GC-safe".** Translating in threads needs Nim 2.4.4 or
`-d:useMalloc`, and does not work with `--mm:refc`, see [Threads](#threads).

**Month names stay English.** They need translations of their own, see
[Where the names come from](#where-the-names-come-from).

## Coming from WordPress

| WordPress | nim-i18n |
|---|---|
| `__`, `_e` | `tr`, with `echo` |
| `_x`, `_ex` | `trx`, `trCtx` |
| `_n`, `_nx` | `trn`, `trnx`, `trPlural`, `trPluralCtx` |
| `_n_noop`, `_nx_noop` | `trNoop`, `trnxNoop` |
| `translate_nooped_plural` | `trNooped` |
| `has_translation` | `hasTranslation` |
| `load_textdomain`, `unload_textdomain` | `loadTextDomain`, `unloadTextDomain` |
| `load_plugin_textdomain` | `initI18n`, `registerTextDomain` |
| `is_textdomain_loaded` | `isTextDomainLoaded` |
| `get_locale`, `determine_locale` | `getLocale`, `determineLocale` |
| `switch_to_locale`, `restore_previous_locale`, `restore_current_locale` | `switchToLocale`, `restorePreviousLocale`, `restoreCurrentLocale` |
| `get_available_languages` | `availableLanguages` |
| `wp_date`, `date_i18n` | `formatDate` |
| `number_format_i18n` | `formatNumber` |
| `WP_Locale` | module `i18n/locale` |
| `wp i18n make-pot`, `make-mo` | `i18n_tool makepot`, `compile` |

The names differ because Nim does not allow identifiers such as `__` and `_x`.

Not included are the parts that only make sense in WordPress: filters and actions,
locales per user or site, the `esc_*` variants, translations for JavaScript and the
`.l10n.php` format. Fallbacks between locales are an addition of this library.

## Limitations

- Threads take turns when they translate, so more threads do not translate faster.
  Before Nim 2.4.4 they need `-d:useMalloc`, see [Threads](#threads).
- Time zones have no names: `e` and `T` show the offset. The PHP character `B` is
  missing.
- `formatNumber` always groups by three digits, which is not right for Indian
  languages, for example.
- Language files must be in UTF-8. The `charset` in the header is ignored.
- Random damage to `.mo` files never crashed the library in fuzz tests, but a
  manipulated file can use much more memory than its size. Keep that in mind if you
  load files from strangers.

## API overview

All functions have documentation comments. Generate the reference with:

```
nim doc --project --outdir:htmldocs src/i18n.nim
nim doc --outdir:htmldocs/i18n src/i18n/locale.nim
```

| Module | Content |
|---|---|
| `i18n` | translation, text domains, choosing the language |
| `i18n/locale` | names, numbers, dates, properties of the language |
| `i18n/po` | parse, write, compile and check `.po` files |
| `i18n/mo` | read and write `.mo` files |
| `i18n/plural` | evaluate plural rules |
| `i18n/extract` | collect texts from Nim sources |

Most programs only need the first two. The others are the building blocks of the tool
and can be used in build scripts.

## Development

```
nimble test      # run all tests
nimble build     # build i18n_tool
```

Every push and pull request is tested on Linux with the oldest supported and a current
Nim version, see `.github/workflows/test.yml`.

## License

[MIT](LICENSE)
