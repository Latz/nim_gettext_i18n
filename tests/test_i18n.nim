import std/[unittest, os, tables, strutils, algorithm]
import gettext_i18n, gettext_i18n/po

let directory = getTempDir() / "nim_i18n_test"
createDir directory

# The files are created here, so the tests do not depend on other programs.
proc mofile(fileName, entries: string) =
  ## Writes a `.mo` file with a header and the given `.po` entries.
  writeFile(directory / fileName, compilePo(
    "msgid \"\"\nmsgstr \"Plural-Forms: nplurals=2; plural=n != 1;\\n\"\n\n" & entries))

mofile "de_DE.mo", """
msgid "Hello"
msgstr "Hallo"

msgctxt "verb"
msgid "Post"
msgstr "Senden"

msgid "%d file"
msgid_plural "%d files"
msgstr[0] "%d Datei"
msgstr[1] "%d Dateien"
"""
mofile "shop-de_DE.mo", "msgid \"Cart\"\nmsgstr \"Warenkorb\"\n"
mofile "fr_FR.mo", "msgid \"Hello\"\nmsgstr \"Bonjour\"\n"
mofile "extra.mo", "msgid \"Hello\"\nmsgstr \"Moin\"\n\nmsgid \"Bye\"\nmsgstr \"Tschuess\"\n"
# A file with the right name and the wrong content.
writeFile(directory / "broken-de_DE.mo", "garbage garbage garbage garbage")

# From here on the tests share this state and build on each other.
setLocale "de_DE"
registerTextDomain "default", directory
registerTextDomain "shop", directory
registerTextDomain "broken", directory

test "translate, context, plural":
  # Unknown texts come back unchanged.
  check tr"Hello" == "Hallo"
  check tr"Unknown" == "Unknown"
  # The translation exists only with the context.
  check trx("Post", "verb") == "Senden"
  check tr"Post" == "Post"
  # The plural rule of the file selects the form.
  check trn("%d file", "%d files", 1) == "%d Datei"
  check trn("%d file", "%d files", 3) == "%d Dateien"
  # Without a translation the English rule applies.
  check trn("%d cat", "%d cats", 3) == "%d cats"
  check trNooped(trNoop("%d file", "%d files"), 2) == "%d Dateien"
  check hasTranslation("Hello") and not hasTranslation("Unknown")
  check translationHeaders()["Plural-Forms"] == "nplurals=2; plural=n != 1;"

test "domains":
  check tr("shop", "Cart") == "Warenkorb"
  # A damaged file and an unknown domain behave like missing translations.
  check tr("broken", "Cart") == "Cart"
  check tr("nowhere", "Cart") == "Cart"
  check isTextDomainLoaded("shop")
  check unloadTextDomain("shop")
  check tr("shop", "Cart") == "Cart"       # stays unloaded
  registerTextDomain "shop", directory
  check tr("shop", "Cart") == "Warenkorb"

test "several files: first one wins":
  # `extra.mo` contains "Hello" as well, but comes second.
  check loadTextDomain("default", directory / "extra.mo")
  check tr"Hello" == "Hallo"
  check tr"Bye" == "Tschuess"
  check not loadTextDomain("default", directory / "missing.mo")

test "registered file is loaded despite an earlier loadTextDomain":
  mofile "early-de_DE.mo", "msgid \"Hello\"\nmsgstr \"Servus\"\n"
  registerTextDomain "early", directory
  check loadTextDomain("early", directory / "extra.mo")
  check tr("early", "Hello") == "Servus"
  check tr("early", "Bye") == "Tschuess"
  # registering afterwards works as well
  check loadTextDomain("late", directory / "extra.mo")
  check tr("late", "Hello") == "Moin"
  # The registered file takes precedence even though it comes later.
  mofile "late-de_DE.mo", "msgid \"Hello\"\nmsgstr \"Gruezi\"\n"
  registerTextDomain "late", directory
  check tr("late", "Hello") == "Gruezi"

test "reloadable domains come back":
  check unloadTextDomain("early", reloadable = true)
  check tr("early", "Hello") == "Servus"

test "lower-case header names":
  writeFile(directory / "lower.mo", compilePo(
    "msgid \"\"\nmsgstr \"plural-forms: nplurals=2; plural=(n > 1);\\n\"\n\n" &
    "msgid \"a\"\nmsgid_plural \"b\"\nmsgstr[0] \"A\"\nmsgstr[1] \"B\"\n"))
  check loadTextDomain("lower", directory / "lower.mo")
  # With the English rule this would be "B".
  check trPlural("lower", "a", "b", 0) == "A"

test "damaged files are reported, missing ones are not":
  check tr("broken", "x") == "x"
  check not loadTextDomain("default", directory / "missing.mo")
  check loadErrors().len == 1
  check "magic" in loadErrors()[directory / "broken-de_DE.mo"]

test "switching locales":
  check switchToLocale("fr_FR")
  check tr"Hello" == "Bonjour"
  # There is no Italian file, so the original text appears.
  check switchToLocale("it_IT")
  check tr"Hello" == "Hello"
  check restorePreviousLocale()
  check getLocale() == "fr_FR"
  check restoreCurrentLocale()
  check tr"Hello" == "Hallo"
  check not isLocaleSwitched()

test "fallback within the same language":
  mofile "region-de.mo", "msgid \"Hello\"\nmsgstr \"Hallo\"\n\nmsgid \"Bye\"\nmsgstr \"Tschuess\"\n"
  mofile "region-de_AT.mo", "msgid \"Hello\"\nmsgstr \"Servus\"\n"
  mofile "region-de_DE.mo", "msgid \"Only here\"\nmsgstr \"Nur hier\"\n"
  registerTextDomain "region", directory
  setLocale "de_AT"
  # The best locale wins, the language without region fills the gaps.
  check tr("region", "Hello") == "Servus"
  check tr("region", "Bye") == "Tschuess"
  check tr("region", "Only here") == "Only here"
  setFallbackLocales "de_DE", "fr_FR"
  check tr("region", "Only here") == "Nur hier"
  check isTextDomainLoaded("region")
  # Additions such as the formal address are dropped step by step.
  setLocale "de_DE_formal"
  check tr("region", "Only here") == "Nur hier"
  check tr("region", "Bye") == "Tschuess"
  # Another language never gets German, not even English without its own file.
  for locale in ["en_US", "fr_FR", "den"]:
    setLocale locale
    check tr("region", "Bye") == "Bye"
  setFallbackLocales()
  setLocale "de_CH"
  check tr("region", "Only here") == "Only here"
  setLocale "de_DE"

test "locales with a hyphen":
  # Browsers and many settings write `de-DE`.
  setLocale "de-DE"
  check getLocale() == "de_DE"
  check tr"Hello" == "Hallo"
  check switchToLocale("fr-FR")
  check tr"Hello" == "Bonjour"
  check restorePreviousLocale()
  setLocale "de_DE"

test "unknown locales do not fill the memory":
  let before = getOccupiedMem()
  for number in 1 .. 5000:
    check switchToLocale("xx_" & $number)
    check tr"Hello" == "Hello"
    check restorePreviousLocale()
  # Remembering all of them would take about 700 KB.
  check getOccupiedMem() - before < 300_000
  # Loaded files are still there.
  check tr"Hello" == "Hallo"
  check tr"Bye" == "Tschuess"

test "locale names are harmless and detected":
  # Must not lead out of the language directory.
  check sanitizeLocale("../../etc/pass wd") == "etcpasswd"
  # The encoding is cut off.
  putEnv("LC_ALL", "pt_BR.UTF-8")
  check determineLocale() == "pt_BR"
  putEnv("LC_ALL", "C")
  check determineLocale() == "en_US"

test "operating system locale without environment variables":
  # The result depends on the computer, so check only that it is plausible.
  for variableName in ["LC_ALL", "LC_MESSAGES", "LANG"]: delEnv variableName
  let detectedLocale = determineLocale()
  check detectedLocale.len in 2 .. 84
  check detectedLocale == sanitizeLocale(detectedLocale)

test "available languages":
  let languages = availableLanguages(directory)
  check "de_DE" in languages and "fr_FR" in languages
  # Files of other domains are no languages.
  for language in languages: check '-' notin language
  # `admin` is an ordinary domain, and `admin-extra` another one.
  mofile "admin-de_DE.mo", "msgid \"a\"\nmsgstr \"b\"\n"
  mofile "admin-extra-fr_FR.mo", "msgid \"a\"\nmsgstr \"b\"\n"
  check availableLanguages(directory, "admin") == @["de_DE"]
  # Embedded languages count as well, but only once.
  for locale in ["de_DE", "pl_PL"]: embedCatalog("admin", locale, "not parsed here")
  check availableLanguages(directory, "admin").sorted == @["de_DE", "pl_PL"]
  check availableLanguages(directory / "missing", "shop").len == 0
