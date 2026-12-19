import std/[unittest, strutils, tables, os]
import gettext_i18n/[extract, po]

# One line per way to write a call, plus things that must not be found.
const Code = """
import gettext_i18n
# translators: %s is a name
echo tr"Hello %s"
echo trx("Post", "verb")
echo gettext_i18n.trn("%d file", "%d files", count)
echo gettextI18n.tr("Qualified")
echo "Method".tr
echo tr("Long " &
  "text")
echo tr(variable)
echo tr("shop", "Cart")
echo tr(msgid = "Cart2", domain = "shop")
let x = tr_Noop("%d day", "%d days")
echo #[translators: inline]# tr("Inline")
echo "tr(\"not a call\")"  # tr("comment")
"""

test "finds all calls of the domain":
  var extractor = Extractor(domain: "default")
  extractor.extractSource(Code, "a.nim")
  # Reading the `.pot` back also checks that it is valid. The first entry is the
  # header.
  let entries = parsePo(extractor.toPot)[1 .. ^1]
  var singulars: seq[string]
  for entry in entries: singulars.add entry.singular
  # In the order of the source, without variable, other domain, text and comment.
  check singulars == @["Hello %s", "Post", "%d file", "Qualified", "Method",
                 "Long text",
                 "%d day", "Inline"]
  check entries[0].extractedComments == @["translators: %s is a name"]
  check entries[0].references == @["a.nim:3"]
  check entries[1].context == "verb"
  check entries[2].plural == "%d files"
  check entries[7].extractedComments == @["translators: inline"]
  # The only warning is about `tr(variable)`.
  check extractor.warnings.len == 1 and "a.nim:10" in extractor.warnings[0]

test "method calls are counted once, in their own domain":
  var extractor = Extractor(domain: "default")
  extractor.extractSource("echo \"shop\".tr(\"Cart\")\necho \"%d file\".trn(\"%d files\", 3)\n" &
    "echo \"A\".tr.len()\n", "c.nim")
  check extractor.warnings.len == 0
  check extractor.entries.len == 2
  # Counted twice, a message would have two references.
  for entry in extractor.entries.values: check entry.references.len == 1

test "a broken file does not stop the others":
  let directory = getTempDir() / "nim_i18n_makepot_test"
  createDir directory
  # An unfinished character literal crashes the parser of the compiler.
  writeFile(directory / "a.nim", "let c = '\\")
  writeFile(directory / "b.nim", "echo tr\"good\"\n")
  var extractor = Extractor(domain: "default")
  extractor.extractDir(directory)
  check extractor.entries.len == 1
  check "a.nim" in extractor.warnings.join("\n")

test "other domain":
  var extractor = Extractor(domain: "shop")
  extractor.extractSource("echo tr(\"shop\", \"Cart\")\necho tr\"no\"\n", "b.nim")
  check extractor.entries.len == 1

const DomainCode = """
import gettext_i18n
const Domain* = "app"
echo tr("before")
let early = trNoop("$1 month", "$1 months")
echo tr(Domain, "Long $1", name)
echo trCtx(Domain, "verb", "Post")
echo trPlural("app", "$1 file", "$1 files", count, count)
echo trPluralCtx(Domain, "disk", "$1 error", "$1 errors", count, count)
useDomain Domain
echo tr"Short"
echo tr("Short $1", [name])
echo tr("Seq $1", @[name])
echo trx("Open", "menu")
echo trn("$1 day", "$1 days", count, count)
echo trnx("$1 bit", "$1 bits", count, "unit", count)
let a = trNoop("$1 hour", "$1 hours")
let b = trNoop("other", "$1 week", "$1 weeks")
echo tr("other", "Elsewhere")
"""

test "long and short forms with useDomain":
  proc found(domain: string): seq[string] =
    ## Texts of `domain` as `context|singular|plural`.
    var extractor = Extractor(domain: domain)
    extractor.extractSource(DomainCode, "d.nim")
    # `useDomain` must not leak into the next file.
    extractor.extractSource("echo tr\"next file\"\n", "e.nim")
    check extractor.warnings.len == 0
    for entry in extractor.entries.values:
      result.add entry.context & "|" & entry.singular & "|" & entry.plural
  check found("app") == @["|Long $1|", "verb|Post|", "|$1 file|$1 files",
    "disk|$1 error|$1 errors", "|Short|", "|Short $1|", "|Seq $1|", "menu|Open|",
    "|$1 day|$1 days", "unit|$1 bit|$1 bits", "|$1 hour|$1 hours"]
  check found("other") == @["|$1 week|$1 weeks", "|Elsewhere|"]
  # Without `useDomain`, `trNooped` searches in `default`.
  check found("default") == @["|before|", "|$1 month|$1 months", "|next file|"]

test "unrelated code with the same names":
  # A function of the program called `tr`, and a constant that is not the domain.
  var extractor = Extractor(domain: "app")
  extractor.extractSource("const Size {.used.} = \"app\"\necho tr()\n" &
    "echo tr(config.domain, \"a\")\necho tr(domain = \"x\")\n", "g.nim")
  check extractor.entries.len == 0
  check extractor.warnings.len == 1 and "g.nim:3" in extractor.warnings[0]
  # A constant with a pragma still counts under its own name.
  extractor.extractSource("const Name* {.used.} = \"app\"\necho tr(Name, \"b\")\n", "h.nim")
  check extractor.entries.len == 1

test "unreadable domains are reported":
  var extractor = Extractor(domain: "app")
  extractor.extractSource("useDomain config.Domain\necho tr\"a\"\necho tr(other, \"b\")\n" &
    "echo tr(\"c $1\", values)\n", "f.nim")
  check extractor.entries.len == 0
  check extractor.warnings.len == 3
  for lineNumber in [1, 3, 4]:
    check ("f.nim:" & $lineNumber & ":") in extractor.warnings.join("\n")
