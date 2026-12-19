import std/[unittest, os, atomics, tables]
import gettext_i18n, gettext_i18n/[po, locale]

const
  Domain = "app"
  ThreadCount = 8
  Rounds = 1000
  Languages = ["de_DE", "fr_FR", "pl_PL", "xx_XX"]

let directory = getTempDir() / "nim_i18n_thread_test_" & $getCurrentProcessId()
removeDir directory
createDir directory
for language in Languages[0 .. 2]:
  # Without a header, so the rules of the library are used as well.
  let content = compilePo("msgid \"Hello $1\"\nmsgstr \"" & language & " $1\"\n\n" &
    "msgid \"file\"\nmsgid_plural \"files\"\n" &
    "msgstr[0] \"" & language & "0\"\nmsgstr[1] \"" & language & "1\"\nmsgstr[2] \"" & language & "2\"\n")
  writeFile(directory / "app-" & language & ".mo", content)
  embedCatalog("inside", language, content)

initI18n(Domain, "de_DE", directory)

var failures, finished: Atomic[int]

proc expectEqual(actual, expected: string) {.gcsafe.} =
  ## `check` is not made for threads, so count the failures instead.
  if actual != expected: failures.atomicInc

proc translateInOwnLanguage(number: int) {.thread.} =
  ## Every thread uses another language, so none may see the one of its neighbours.
  let language = Languages[number mod Languages.len]
  let known = language != "xx_XX"
  let switched = switchToLocale(language)
  for round in 1 .. Rounds:
    let argument = $number & "-" & $round
    for domain in [Domain, "inside"]:
      expectEqual tr(domain, "Hello $1", argument),
        (if known: language else: "Hello") & " " & argument
      # 5 is the third form in Polish and the second one in German and French.
      expectEqual trPlural(domain, "file", "files", 5),
        (if known: language & (if language == "pl_PL": "2" else: "1") else: "files")
    expectEqual getLocale(), language
    expectEqual formatNumber(1234), "1,234"
  if switched: discard restorePreviousLocale()
  expectEqual getLocale(), "de_DE"
  finished.atomicInc

proc changeEverything(directory: string) {.thread.} =
  ## Loads, unloads and reads the state while the others translate.
  var round = 0
  while finished.load < ThreadCount:
    inc round
    discard unloadTextDomain(Domain, reloadable = true)
    discard unloadTextDomain("inside", reloadable = true)
    registerTextDomain "other" & $(round mod 5), directory
    setFallbackLocales "de_DE", "fr_FR"
    setLocale "de_DE"
    discard loadErrors().len + translationHeaders(Domain).len
    discard isTextDomainLoaded(Domain) or hasTranslation(Domain, "file")

test "every thread has its own language while others change the state":
  var translators: array[ThreadCount, Thread[int]]
  var changer: Thread[string]
  createThread(changer, changeEverything, directory)
  for number in 0 ..< ThreadCount:
    createThread(translators[number], translateInOwnLanguage, number)
  joinThreads translators
  joinThread changer
  check finished.load == ThreadCount
  check failures.load == 0

test "switching stays in its thread, setLocale reaches all":
  discard switchToLocale("pl_PL")
  proc look() {.thread.} =
    expectEqual getLocale(), "fr_FR"
    expectEqual tr(Domain, "Hello $1", 1), "fr_FR 1"
  setLocale "fr_FR"
  var thread: Thread[void]
  createThread(thread, look)
  joinThread thread
  check failures.load == 0
  check getLocale() == "pl_PL"
  check restoreCurrentLocale()
  removeDir directory
