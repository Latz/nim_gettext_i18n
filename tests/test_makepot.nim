import std/[unittest, strutils, tables, os]
import i18n/[extract, po]

# One line per way to write a call, plus things that must not be found.
const Code = """
import i18n
# translators: %s is a name
echo tr"Hello %s"
echo trx("Post", "verb")
echo i18n.trn("%d file", "%d files", count)
echo "Method".tr
echo tr("Long " &
  "text")
echo tr(variable)
echo tr("Cart", "shop")
echo tr("Cart2", domain = "shop")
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
  check singulars == @["Hello %s", "Post", "%d file", "Method", "Long text",
                 "%d day", "Inline"]
  check entries[0].extractedComments == @["translators: %s is a name"]
  check entries[0].references == @["a.nim:3"]
  check entries[1].context == "verb"
  check entries[2].plural == "%d files"
  check entries[6].extractedComments == @["translators: inline"]
  # The only warning is about `tr(variable)`.
  check extractor.warnings.len == 1 and "a.nim:9" in extractor.warnings[0]

test "method calls are counted once, in their own domain":
  var extractor = Extractor(domain: "default")
  extractor.extractSource("echo \"Cart\".tr(\"shop\")\necho \"%d file\".trn(\"%d files\", 3)\n" &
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
  extractor.extractSource("echo tr(\"Cart\", \"shop\")\necho tr\"no\"\n", "b.nim")
  check extractor.entries.len == 1
