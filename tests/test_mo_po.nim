import std/[unittest, tables, strutils, os]
import gettext_i18n/[mo, po]

# Covers header, escapes, context, plural, fuzzy, untranslated and obsolete.
const Source = """
msgid ""
msgstr ""
"Plural-Forms: nplurals=2; plural=n != 1;\n"

#. translators: a greeting
#: a.nim:1
msgid "Hello \"you\"\n"
msgstr ""
"Hallo \"du\"\n"

msgctxt "verb"
msgid "Post"
msgstr "Senden"

msgid "%d file"
msgid_plural "%d files"
msgstr[0] "%d Datei"
msgstr[1] "%d Dateien"

#, fuzzy
msgid "maybe"
msgstr "vielleicht"

msgid "untranslated"
msgstr ""
#~ msgid "old"
"""

test "parse, write, parse again":
  # Five messages and the header; the obsolete one is ignored.
  let entries = parsePo(Source)
  check entries.len == 6
  check entries[1].singular == "Hello \"you\"\n"
  check entries[1].extractedComments == @["translators: a greeting"]
  check entries[3].translations == @["%d Datei", "%d Dateien"]
  # Nothing may get lost in either direction.
  check parsePo(writePo(entries)) == entries

test "obsolete entries do not pass on flags and comments":
  # Otherwise the next message would be fuzzy and missing in the `.mo` file.
  let entries = parsePo("# old\n#, fuzzy\n#~ msgid \"x\"\n#~ msgstr \"y\"\n\n" &
    "msgid \"b\"\nmsgstr \"B\"\n")
  check entries == @[PoEntry(singular: "b", translations: @["B"])]

test "syntax errors name the line":
  try:
    discard parsePo("msgid \"a\"\nmsgstr oops\n")
    fail()
  except PoError as error:
    check "line 2" in error.msg

proc errorOf(text: string): string =
  ## Message of the `PoError` that parsing raises; empty if there is none.
  try: discard parsePo(text)
  except PoError as error: result = error.msg

test "plural forms must be numbered in order":
  # Lines 1 and 2 of the first examples; the mistake follows in line 3.
  const PluralHead = "msgid \"a\"\nmsgid_plural \"b\"\n"
  check errorOf(PluralHead & "msgstr[1] \"x\"\nmsgstr[0] \"y\"\n") ==
    "line 3: expected msgstr[0], got msgstr[1]"
  check "line 3" in errorOf(PluralHead & "msgstr[xy \"x\"\n")
  check "line 3" in errorOf(PluralHead & "msgstr \"x\"\n")
  check "line 2" in errorOf("msgid \"a\"\nmsgstr[0] \"x\"\n")
  check "second" in errorOf("msgid \"a\"\nmsgstr \"x\"\nmsgstr \"y\"\n")

test "duplicate and incomplete entries are errors":
  const EntryA = "msgid \"a\"\nmsgstr \"1\"\n\n"
  check errorOf(EntryA & EntryA) == "line 4: duplicate msgid"
  # The same text with a context is a different message.
  check errorOf(EntryA & "msgctxt \"c\"\n" & EntryA) == ""
  check errorOf("msgid \"a\"\nmsgid \"b\"\nmsgstr \"B\"\n") ==
    "line 1: msgid without msgstr"
  check errorOf("msgid \"a\"\n") == "line 1: msgid without msgstr"
  # A blank line inside an entry is unusual but allowed.
  check errorOf("msgid \"a\"\n\nmsgstr \"1\"\n") == ""

proc warningsOf(body: string, pluralForms = "nplurals=2; plural=n != 1;"): seq[string] =
  ## Placeholder warnings for `.po` entries in a language with the given rule.
  placeholderWarnings("msgid \"\"\nmsgstr \"Plural-Forms: " & pluralForms &
    "\\n\"\n\n" & body)

proc messageWarnings(original, translation: string): seq[string] =
  ## Placeholder warnings for a single message without plural.
  warningsOf("msgid \"" & original & "\"\nmsgstr \"" & translation & "\"\n")

test "wrong placeholders are reported":
  check messageWarnings("%d files", "%s Dateien") ==
    @["\"%d files\": missing %d, unexpected %s"]
  check messageWarnings("Hello $name", "Hallo") == @["\"Hello $name\": missing $name"]
  check messageWarnings("{count} left", "{anzahl} frei").len == 1
  check messageWarnings("$# of $#", "$#").len == 1
  check messageWarnings("%1$s by %2$s", "%1$s").len == 1

test "correct placeholders are not reported":
  # Numbered, reordered, repeated, formatted and escaped.
  check messageWarnings("%s of %s", "%2$s: %1$s, %1$s").len == 0
  check messageWarnings("%d: %.2f", "%d: %5.1f").len == 0
  check messageWarnings("$1 and ${name}", "$name und $1").len == 0
  check messageWarnings("100% sure, 50%% off", "zu 100 % sicher, 50%% billiger").len == 0
  check messageWarnings("plain text", "nur Text").len == 0
  check messageWarnings("%", "%").len == 0
  check messageWarnings("$ { %1$", "$ { %1$").len == 0

test "the number may be missing only in rare plural forms":
  const Files = "msgid \"one file\"\nmsgid_plural \"%d files\"\n"
  check warningsOf(Files & "msgstr[0] \"eine Datei\"\nmsgstr[1] \"%d Dateien\"\n").len == 0
  check warningsOf(Files & "msgstr[0] \"%d Datei\"\nmsgstr[1] \"Dateien\"\n") ==
    @["\"one file\" msgstr[1]: missing %d"]
  # In Russian the first form also stands for 21, 31 and so on.
  check warningsOf(Files & "msgstr[0] \"файл\"\nmsgstr[1] \"%d файла\"\nmsgstr[2] \"%d файлов\"\n",
    "nplurals=3; plural=(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2);").len == 1

test "messages that are left out are not checked":
  check warningsOf("#, fuzzy\nmsgid \"%d\"\nmsgstr \"x\"\n").len == 0
  check messageWarnings("%d", "").len == 0

test "compiling never overwrites the source":
  let directory = getTempDir() / "nim_i18n_po_test"
  createDir directory
  let sourcePath = directory / "a.po"
  writeFile(sourcePath, Source)
  # The same file, but the path is written differently.
  expect PoError: compilePoFile(sourcePath, directory / "." / "a.po")
  check readFile(sourcePath) == Source
  compilePoFile(sourcePath, directory / "a.mo")
  compilePoFile(sourcePath, directory / "a.mo")   # replacing an old .mo is fine
  check readFile(directory / "a.mo") == compilePo(Source)

test "compile and read":
  let catalog = parseMo(compilePo(Source))
  check catalog.headers["Plural-Forms"] == "nplurals=2; plural=n != 1;"
  # Context and plural forms are stored with their separators.
  check catalog.entries["verb\4Post"] == "Senden"
  check catalog.entries["%d file"] == "%d Datei\0%d Dateien"
  # Fuzzy and untranslated messages are left out.
  check "maybe" notin catalog.entries
  check "untranslated" notin catalog.entries

test "damaged files raise ValueError":
  let intactFile = compilePo(Source)
  # Cut off at every possible position: any result is fine except a crash.
  for truncatedLength in 0 ..< intactFile.len - 1:
    try: discard parseMo(intactFile[0 ..< truncatedLength])
    except ValueError: discard
  # Long enough, but not a `.mo` file.
  expect ValueError: discard parseMo("x".repeat(64))
  # A correct header with an impossible length behind it.
  var damagedFile = intactFile
  for byteIndex in 28 .. 31: damagedFile[byteIndex] = '\xff'   # length of the first string
  expect ValueError: discard parseMo(damagedFile)
