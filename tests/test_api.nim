import std/[unittest, os, strutils, tables]
import gettext_i18n, gettext_i18n/po
import ./domain_module

const
  Domain = "app"
  Header = "msgid \"\"\nmsgstr \"Plural-Forms: nplurals=2; plural=n != 1;\\n\"\n\n"
  German = Header & """
msgid "Hello"
msgstr "Hallo"

msgid "Hello $1"
msgstr "Hallo $1"

msgid "$1 of $2"
msgstr "von $2 sind es $1"

msgid "broken $1"
msgstr "kaputt $2 $x $ $0 $1"

msgctxt "verb"
msgid "Post"
msgstr "Senden"

msgctxt "noun"
msgid "Post"
msgstr "Beitrag"

msgid "$1 file"
msgid_plural "$1 files"
msgstr[0] "$1 Datei"
msgstr[1] "$1 Dateien"

msgctxt "disk"
msgid "$1 error"
msgid_plural "$1 errors"
msgstr[0] "$1 Fehler (einer)"
msgstr[1] "$1 Fehler (viele)"
"""

let directory = getTempDir() / "nim_i18n_api_test"
removeDir directory
createDir directory
writeFile(directory / "app-de_DE.mo", compilePo(German))
writeFile(directory / "library-de_DE.mo", compilePo("msgid \"Hello\"\nmsgstr \"Servus\"\n"))
# No header, so the locale has to provide the plural rule.
writeFile(directory / "app-pl_PL.mo", compilePo(
  "msgid \"$1 file\"\nmsgid_plural \"$1 files\"\n" &
  "msgstr[0] \"$1 plik\"\nmsgstr[1] \"$1 pliki\"\nmsgstr[2] \"$1 plikow\"\n"))

# Before `useDomain` further down, the short forms belong to `default`.
proc defaultText(): string = tr"Hello"

test "initI18n":
  # A locale that was set or detected before stays active without a new one.
  setLocale "fr_FR"
  initI18n(Domain, directory = directory)
  check getLocale() == "fr_FR"
  check tr(Domain, "Hello") == "Hello"
  initI18n(Domain, "de_DE", directory)
  initI18n("library", directory = directory)
  check getLocale() == "de_DE"
  check tr(Domain, "Hello") == "Hallo"
  check tr("library", "Hello") == "Servus"
  check tr("unknown", "Hello") == "Hello"

test "initI18n looks next to the program by default":
  let standardDirectory = getAppDir() / "lang"
  let existed = dirExists(standardDirectory)
  createDir standardDirectory
  let path = standardDirectory / "nimi18ntest-de_DE.mo"
  writeFile(path, compilePo("msgid \"Hello\"\nmsgstr \"Moin\"\n"))
  initI18n("nimi18ntest", "de_DE")
  check tr("nimi18ntest", "Hello") == "Moin"
  removeFile path
  if not existed: removeDir standardDirectory

test "long forms":
  check trCtx(Domain, "verb", "Post") == "Senden"
  check trCtx(Domain, "noun", "Post") == "Beitrag"
  check trCtx(Domain, "other", "Post") == "Post"
  check tr(Domain, "Post") == "Post"
  check trPlural(Domain, "$1 file", "$1 files", 1, 1) == "1 Datei"
  check trPlural(Domain, "$1 file", "$1 files", 3, 3) == "3 Dateien"
  check trPluralCtx(Domain, "disk", "$1 error", "$1 errors", 1, 1) == "1 Fehler (einer)"
  check trPluralCtx(Domain, "disk", "$1 error", "$1 errors", 2, 2) == "2 Fehler (viele)"
  # Without a translation the English rule applies.
  check trPlural(Domain, "$1 cat", "$1 cats", 1, 1) == "1 cat"
  check trPlural(Domain, "$1 cat", "$1 cats", 0, 0) == "0 cats"
  check hasTranslation(Domain, "Hello") and not hasTranslation(Domain, "Post")
  check hasTranslation(Domain, "Post", "verb")
  check trNooped(trNoop(Domain, "$1 file", "$1 files"), 2, 2) == "2 Dateien"
  check trNooped(trnxNoop(Domain, "$1 error", "$1 errors", "disk"), 1, 1) == "1 Fehler (einer)"

test "placeholders":
  # Translations may change the order, values need not be strings.
  check tr(Domain, "$1 of $2", 3, "ten") == "von ten sind es 3"
  check tr(Domain, "$# and $#, $$5 $1", "a", "b") == "a and b, $5 a"
  # Wrong ones stay visible and never raise.
  check tr(Domain, "broken $1", "X") == "kaputt $2 $x $ $0 X"
  check tr(Domain, "$99999999999999999999 $12 $# $#$", "X") == "$99999999999999999999 $12 X $#$"
  # Values are inserted as they are, not searched for placeholders again.
  check tr(Domain, "$1 $2", "$2", "b") == "$2 b"
  # Without arguments nothing changes, so `%` of strutils still works.
  check tr(Domain, "$1 costs $$5") == "$1 costs $$5"
  check tr(Domain, "Hello $1") % ["Ada"] == "Hallo Ada"

test "plural rule of the locale":
  discard switchToLocale("pl_PL")
  var texts: seq[string]
  for count in [1, 2, 5, 22]:
    texts.add trPlural(Domain, "$1 file", "$1 files", count, count)
  check texts == @["1 plik", "2 pliki", "5 plikow", "22 pliki"]
  discard restorePreviousLocale()

test "fallback to the region and to the original":
  setFallbackLocales "de_DE"
  check switchToLocale("de_AT")
  check tr(Domain, "Hello") == "Hallo"
  check switchToLocale("it_IT")
  check tr(Domain, "Hello $1", "Ada") == "Hello Ada"
  check restoreCurrentLocale()
  setFallbackLocales()
  # The short form of `default` follows every change of the locale as well.
  check defaultText() == "Hello"

test "embedded catalogs":
  let content = compilePo("msgid \"Hello\"\nmsgstr \"Eingebettet\"\n\nmsgid \"Bye\"\nmsgstr \"Tschuess\"\n")
  embedCatalog("inside", "de_DE", content)
  embedCatalog("inside", "de_DE", content)
  # Works without `initI18n`, and is not parsed before it is needed.
  check not isTextDomainLoaded("inside")
  check tr("inside", "Hello") == "Eingebettet"
  check isTextDomainLoaded("inside")
  # A file on disk wins, the embedded catalog fills the gaps.
  writeFile(directory / "inside-de_DE.mo", compilePo("msgid \"Hello\"\nmsgstr \"Datei\"\n"))
  initI18n("inside", directory = directory)
  check tr("inside", "Hello") == "Datei"
  check tr("inside", "Bye") == "Tschuess"
  check unloadTextDomain("inside", reloadable = true)
  check tr("inside", "Bye") == "Tschuess"
  check unloadTextDomain("inside")
  check tr("inside", "Bye") == "Bye"

test "damaged embedded catalog":
  embedCatalog("damaged", "de_DE", "garbage")
  check tr("damaged", "Hello") == "Hello"
  check "too short" in loadErrors()["embedded:damaged-de_DE"]
  # Nothing is left of it when it is removed.
  discard unloadTextDomain("damaged")
  check "embedded:damaged-de_DE" notin loadErrors()

# From here on the short forms belong to this domain.
useDomain Domain

test "short forms":
  check tr"Hello" == "Hallo"
  check "Hello".tr == "Hallo"
  check tr("Hello $1", ["Ada"]) == "Hallo Ada"
  check tr("Hello $1", @["Ada"]) == "Hallo Ada"
  check trx("Post", "verb") == "Senden"
  check trn("$1 file", "$1 files", 3, 3) == "3 Dateien"
  check trnx("$1 error", "$1 errors", 1, "disk", 1) == "1 Fehler (einer)"
  check trNooped(trNoop("$1 file", "$1 files"), 1, 1) == "1 Datei"
  check hasTranslation("Hello")
  # The long form still reaches other domains.
  check tr("library", "Hello") == "Servus"

test "useDomain affects only its module":
  check libraryText() == "Servus"
  check defaultText() == "Hello"
